# a64.sh — эмиттер машинного кода aarch64 (порт a64.ps1 1:1 по GEN-BASH.md).
# Инструкции копятся в C (массив байт). Фиксапы: FIX_POS/FIX_NAME/FIX_KIND.
# Всё 32-битные слова little-endian; ветвления — PC-rel (позиция = байт-оффсет).
#
# Карта регистров ВМ (см. gen_a64vm.sh):
#   x19=data-sp, x20=ip, x21=data-base, x22=fp, x23=code-base, x25=heap-bump
#   x9..x12 temps, x13..x15 sys-args, x16,x17 dispatch, x8=syscall-nr

declare -a C=()
declare -A LABELS
declare -a FIX_POS FIX_NAME FIX_KIND   # kinds: b26 c19 cbz19 abs64 mov64
declare -A BSS
BSS_TOTAL=0

pos()  { echo -n "${#C[@]}"; }
L()    { LABELS[$1]=${#C[@]}; }
B()    { local x; for x in "$@"; do C+=($((x & 0xFF))); done; }
W32()  { local v=$1 i; for i in 0 1 2 3; do C+=($(( (v >> (8*i)) & 0xFF ))); done; }
U64()  { local v=$1 i; for i in 0 1 2 3 4 5 6 7; do C+=($(( (v >> (8*i)) & 0xFF ))); done; }
Bss_Label() { BSS[$1]=$BSS_TOTAL; BSS_TOTAL=$((BSS_TOTAL + $2)); }

getw() { local p=$1; echo $(( C[p] | (C[p+1] << 8) | (C[p+2] << 16) | (C[p+3] << 24) )); }
putw() { local p=$1 v=$2 i; for i in 0 1 2 3; do C[$((p+i))]=$(( (v >> (8*i)) & 0xFF )); done; }

# ---------- регистры ----------
X0=0; X1=1; X2=2; X3=3; X4=4; X5=5; X6=6; X7=7
X8=8; X9=9; X10=10; X11=11; X12=12; X13=13; X14=14; X15=15
X16=16; X17=17; X19=19; X20=20; X21=21; X22=22; X23=23; X24=24; X25=25
X26=26; X27=27; X28=28
XSP=31; XZR=31; XLR=30

CC_EQ=0; CC_NE=1; CC_CS=2; CC_CC=3; CC_MI=4; CC_PL=5; CC_VS=6; CC_VC=7
CC_HI=8; CC_LS=9; CC_GE=10; CC_LT=11; CC_GT=12; CC_LE=13; CC_AL=14

# ---------- moves / константы ----------
Movz64() { local rd=$1 imm16=$2 hw=${3:-0}
    W32 $(( 0xD2800000 | (hw << 21) | ((imm16 & 0xFFFF) << 5) | rd )); }
Movk64() { local rd=$1 imm16=$2 hw=$3
    W32 $(( 0xF2800000 | (hw << 21) | ((imm16 & 0xFFFF) << 5) | rd )); }
# rd = 64-битная константа (int64: отрицательные — двойное дополнение)
Mov_Imm64() { local rd=$1 v=$2 i h
    Movz64 $rd $(( v & 0xFFFF )) 0
    for i in 1 2 3; do
        h=$(( (v >> (16*i)) & 0xFFFF ))
        if (( h != 0 )); then Movk64 $rd $h $i; fi
    done; }
# rd = адрес метки — PIC: adrp rd,label_page + add rd,label_lo12.
# Две инструкции, полностью PC-relative — годится и для exec, и для ET_DYN .so.
Mov_Label() { local rd=$1 n=$2
    FIX_POS+=(${#C[@]}); FIX_NAME+=("$n"); FIX_KIND+=(adrp)
    W32 $(( 0x90000000 | rd ))
    FIX_POS+=(${#C[@]}); FIX_NAME+=("$n"); FIX_KIND+=(addlo12)
    W32 $(( 0x91000000 | (rd << 5) | rd )); }
# старый вариант (абсолютный адрес, только для exec) — оставлен для совместимости
Mov_LabelAbs() { local rd=$1 n=$2
    FIX_POS+=(${#C[@]}); FIX_NAME+=("$n"); FIX_KIND+=(mov64)
    W32 $(( 0xD2800000 | rd ))
    W32 $(( 0xF2800000 | (1 << 21) | rd ))
    W32 $(( 0xF2800000 | (2 << 21) | rd ))
    W32 $(( 0xF2800000 | (3 << 21) | rd )); }
Mov_Reg() { local rd=$1 rm=$2;  W32 $(( 0xAA0003E0 | (rm << 16) | rd )); }
Neg()     { local rd=$1 rm=$2;  W32 $(( 0xCB0003E0 | (rm << 16) | rd )); }
Mvn()     { local rd=$1 rm=$2;  W32 $(( 0xAA2003E0 | (rm << 16) | rd )); }
Sxtw()    { local rd=$1 rn=$2;  W32 $(( 0x93407C00 | (rn << 5) | rd )); }
Sxtb()    { local rd=$1 rn=$2;  W32 $(( 0x93401C00 | (rn << 5) | rd )); }
Cmpw()    { local rn=$1 rm=$2;  W32 $(( 0x6B00001F | (rm << 16) | (rn << 5) )); }

# ---------- add/sub и логика ----------
Add_Imm() { local rd=$1 rn=$2 i12=$3
    W32 $(( 0x91000000 | ((i12 & 0xFFF) << 10) | (rn << 5) | rd )); }
Sub_Imm() { local rd=$1 rn=$2 i12=$3
    W32 $(( 0xD1000000 | ((i12 & 0xFFF) << 10) | (rn << 5) | rd )); }
Add_Reg() { local rd=$1 rn=$2 rm=$3
    W32 $(( 0x8B000000 | (rm << 16) | (rn << 5) | rd )); }
Sub_Reg() { local rd=$1 rn=$2 rm=$3
    W32 $(( 0xCB000000 | (rm << 16) | (rn << 5) | rd )); }
Add_Shl() { local rd=$1 rn=$2 rm=$3 sh=$4
    W32 $(( 0x8B000000 | (rm << 16) | ((sh & 63) << 10) | (rn << 5) | rd )); }
And_Reg() { local rd=$1 rn=$2 rm=$3
    W32 $(( 0x8A000000 | (rm << 16) | (rn << 5) | rd )); }
Orr_Reg() { local rd=$1 rn=$2 rm=$3
    W32 $(( 0xAA000000 | (rm << 16) | (rn << 5) | rd )); }
Eor_Reg() { local rd=$1 rn=$2 rm=$3
    W32 $(( 0xCA000000 | (rm << 16) | (rn << 5) | rd )); }
Cmp()     { local rn=$1 rm=$2
    W32 $(( 0xEB00001F | (rm << 16) | (rn << 5) )); }
Cmp_Imm() { local rn=$1 i12=$2
    W32 $(( 0xF100001F | ((i12 & 0xFFF) << 10) | (rn << 5) )); }
Tst_Reg() { local rn=$1 rm=$2
    W32 $(( 0xEA00001F | (rm << 16) | (rn << 5) )); }

# ---------- mul/div/shifts ----------
Mul()  { local rd=$1 rn=$2 rm=$3; W32 $(( 0x9B007C00 | (rm << 16) | (rn << 5) | rd )); }
Sdiv() { local rd=$1 rn=$2 rm=$3; W32 $(( 0x9AC00C00 | (rm << 16) | (rn << 5) | rd )); }
Udiv() { local rd=$1 rn=$2 rm=$3; W32 $(( 0x9AC00800 | (rm << 16) | (rn << 5) | rd )); }
Msub() { local rd=$1 rn=$2 rm=$3 ra=$4
    W32 $(( 0x9B008000 | (rm << 16) | (ra << 10) | (rn << 5) | rd )); }
Lsl_Reg() { local rd=$1 rn=$2 rm=$3; W32 $(( 0x9AC02000 | (rm << 16) | (rn << 5) | rd )); }
Lsr_Reg() { local rd=$1 rn=$2 rm=$3; W32 $(( 0x9AC02400 | (rm << 16) | (rn << 5) | rd )); }
Lsr_Imm() { local rd=$1 rn=$2 sh=$3
    W32 $(( 0xD3400000 | ((sh & 63) << 16) | (63 << 10) | (rn << 5) | rd )); }
Lsl_Imm() { local rd=$1 rn=$2 sh=$3
    W32 $(( 0xD3400000 | (((64-sh) & 63) << 16) | ((63-sh) << 10) | (rn << 5) | rd )); }

# ---------- память ----------
Ldr_Off()  { local rt=$1 rn=$2 off=${3:-0}; W32 $(( 0xF9400000 | ((off/8) << 10) | (rn << 5) | rt )); }
Str_Off()  { local rt=$1 rn=$2 off=${3:-0}; W32 $(( 0xF9000000 | ((off/8) << 10) | (rn << 5) | rt )); }
Ldrw_Off() { local rt=$1 rn=$2 off=${3:-0}; W32 $(( 0xB9400000 | ((off/4) << 10) | (rn << 5) | rt )); }
Strw_Off() { local rt=$1 rn=$2 off=${3:-0}; W32 $(( 0xB9000000 | ((off/4) << 10) | (rn << 5) | rt )); }
Ldrb_Off() { local rt=$1 rn=$2 off=${3:-0}; W32 $(( 0x39400000 | ((off & 0xFFF) << 10) | (rn << 5) | rt )); }
Strb_Off() { local rt=$1 rn=$2 off=${3:-0}; W32 $(( 0x39000000 | ((off & 0xFFF) << 10) | (rn << 5) | rt )); }
Ldrh_Off() { local rt=$1 rn=$2 off=${3:-0}; W32 $(( 0x79400000 | ((off/2) << 10) | (rn << 5) | rt )); }
Strh_Off() { local rt=$1 rn=$2 off=${3:-0}; W32 $(( 0x79000000 | ((off/2) << 10) | (rn << 5) | rt )); }
Ldr_RegOff() { local rt=$1 rn=$2 rm=$3; W32 $(( 0xF8606800 | (rm << 16) | (rn << 5) | rt )); }
Str_RegOff() { local rt=$1 rn=$2 rm=$3; W32 $(( 0xF8206800 | (rm << 16) | (rn << 5) | rt )); }
Ldr_Post()  { local rt=$1 rn=$2 imm=$3; W32 $(( 0xF8400400 | ((imm & 0x1FF) << 12) | (rn << 5) | rt )); }
Str_Post()  { local rt=$1 rn=$2 imm=$3; W32 $(( 0xF8000400 | ((imm & 0x1FF) << 12) | (rn << 5) | rt )); }
Ldr_Pre()   { local rt=$1 rn=$2 imm=$3; W32 $(( 0xF8400C00 | ((imm & 0x1FF) << 12) | (rn << 5) | rt )); }
Str_Pre()   { local rt=$1 rn=$2 imm=$3; W32 $(( 0xF8000E00 | ((imm & 0x1FF) << 12) | (rn << 5) | rt )); }
Ldrb_Post() { local rt=$1 rn=$2 imm=$3; W32 $(( 0x38400400 | ((imm & 0x1FF) << 12) | (rn << 5) | rt )); }
Ldrw_Post() { local rt=$1 rn=$2 imm=$3; W32 $(( 0xB8400400 | ((imm & 0x1FF) << 12) | (rn << 5) | rt )); }

# ---------- ветвления ----------
Jmp()  { FIX_POS+=(${#C[@]}); FIX_NAME+=("$1"); FIX_KIND+=(b26);   W32 0x14000000; }
Bl()   { FIX_POS+=(${#C[@]}); FIX_NAME+=("$1"); FIX_KIND+=(b26);   W32 0x94000000; }
Bcc()  { FIX_POS+=(${#C[@]}); FIX_NAME+=("$2"); FIX_KIND+=(c19);   W32 $(( 0x54000000 | $1 )); }
Cbz()  { FIX_POS+=(${#C[@]}); FIX_NAME+=("$2"); FIX_KIND+=(cbz19); W32 $(( 0xB4000000 | $1 )); }
Cbnz() { FIX_POS+=(${#C[@]}); FIX_NAME+=("$2"); FIX_KIND+=(cbz19); W32 $(( 0xB5000000 | $1 )); }
Br()     { local rn=$1; W32 $(( 0xD61F0000 | (rn << 5) )); }
Ret()    { W32 0xD65F03C0; }
Svc()    { W32 0xD4000001; }
Rev16()  { local rd=$1 rm=$2; W32 $(( 0xDAC00400 | (rm << 5) | rd )); }
Rev32()  { local rd=$1 rm=$2; W32 $(( 0xDAC00800 | (rm << 5) | rd )); }
Cset()   { local rd=$1 cc=$2; W32 $(( 0x9A9F07E0 | (((cc ^ 1) & 15) << 12) | rd )); }
Abs64() { FIX_POS+=(${#C[@]}); FIX_NAME+=("$1"); FIX_KIND+=(abs64); U64 0; }

# ---------- fp64 ----------
FaddD()    { local rd=$1 rn=$2 rm=$3; W32 $(( 0x1E602800 | (rm << 16) | (rn << 5) | rd )); }
FsubD()    { local rd=$1 rn=$2 rm=$3; W32 $(( 0x1E603800 | (rm << 16) | (rn << 5) | rd )); }
FmulD()    { local rd=$1 rn=$2 rm=$3; W32 $(( 0x1E600800 | (rm << 16) | (rn << 5) | rd )); }
FdivD()    { local rd=$1 rn=$2 rm=$3; W32 $(( 0x1E601800 | (rm << 16) | (rn << 5) | rd )); }
Fcmp()     { local rn=$1 rm=$2;        W32 $(( 0x1E602000 | (rm << 16) | (rn << 5) )); }
Fmov_X2D() { local rd=$1 rn=$2;        W32 $(( 0x9E670000 | (rn << 5) | rd )); }
Fmov_D2X() { local rd=$1 rn=$2;        W32 $(( 0x9E660000 | (rn << 5) | rd )); }
Scvtf()    { local rd=$1 rn=$2;        W32 $(( 0x9E620000 | (rn << 5) | rd )); }
Fcvtzs()   { local rd=$1 rn=$2;        W32 $(( 0x9E780000 | (rn << 5) | rd )); }

# ---------- резолв фиксапов ----------
resolve_code() { local text_vaddr=$1 i t d p n k a h w rel
    for i in "${!FIX_POS[@]}"; do
        p=${FIX_POS[$i]}; n=${FIX_NAME[$i]}; k=${FIX_KIND[$i]}
        if [ -z "${LABELS[$n]+x}" ] && [ -z "${BSS[$n]+x}" ] && [ "$k" != "abs64" ] && [ "$k" != "mov64" ]; then echo "MISSING:$k:$n:at=$p"; fi
        case $k in
            b26)
                t=${LABELS[$n]}; rel=$(( (t - p) / 4 ))
                w=$(( $(getw $p) & 0xFC000000 ))
                putw $p $(( w | (rel & 0x3FFFFFF) ));;
            c19|cbz19)
                t=${LABELS[$n]}; rel=$(( (t - p) / 4 ))
                w=$(( $(getw $p) & 0xFF00001F ))
                putw $p $(( w | ((rel & 0x7FFFF) << 5) ));;
            abs64)
                if [ -n "${LABELS[$n]+x}" ]; then t=${LABELS[$n]}; else t=$(( ${#C[@]} + ${BSS[$n]:-0} )); fi
                for i2 in 0 1 2 3 4 5 6 7; do
                    C[$((p+i2))]=$(( ((text_vaddr + t) >> (8*i2)) & 0xFF ))
                done;;
            mov64)
                if [ -n "${LABELS[$n]+x}" ]; then
                    a=$(( text_vaddr + ${LABELS[$n]} ))
                else
                    a=$(( text_vaddr + ${#C[@]} + ${BSS[$n]:-0} ))
                fi
                for i2 in 0 1 2 3; do
                    h=$(( (a >> (16*i2)) & 0xFFFF ))
                    w=$(( $(getw $((p + 4*i2))) & 0xFFE0001F ))
                    putw $((p + 4*i2)) $(( w | (h << 5) ))
                done;;
            adrp|addlo12|ldrlo12)
                if [ -n "${LABELS[$n]+x}" ]; then t=${LABELS[$n]}; else t=$(( ${#C[@]} + ${BSS[$n]:-0} )); fi
                a=$(( text_vaddr + t ))
                if [ "$k" = adrp ]; then
                    rel=$(( ((a & ~4095) - ((text_vaddr + p) & ~4095)) >> 12 ))
                    w=$(( $(getw $p) & 0x9F00001F ))
                    putw $p $(( w | ((rel & 3) << 29) | (((rel >> 2) & 0x7FFFF) << 5) ))
                elif [ "$k" = ldrlo12 ]; then
                    putw $p $(( $(getw $p) | ((a & 4095) / 8 << 10) ))
                else
                    putw $p $(( $(getw $p) | ((a & 4095) << 10) ))
                fi;;
        esac
    done; }
