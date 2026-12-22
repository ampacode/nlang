# x64.sh — эмиттер машинного кода байтами (порт x64.ps1 1:1).
# Каждая функция дописывает байты в массив C.
# Метки и фиксапы разрешаются в конце через resolve_code.
#
# Регистры (номера для modrm):
#   rax=0 rcx=1 rdx=2 rbx=3 rsp=4 rbp=5 rsi=6 rdi=7 r8..r15=8..15

declare -a C=()
declare -A LABELS
declare -a FIX_POS FIX_NAME FIX_KIND   # kinds: rel32 rel8 abs64 rip32

RAX=0; RCX=1; RDX=2; RBX=3; RSP=4; RBP=5; RSI=6; RDI=7
R8=8; R9=9; R10=10; R11=11; R12=12; R13=13; R14=14; R15=15

pos() { echo -n "${#C[@]}"; }
posv() { POSV=${#C[@]}; }              # то же через глобал (быстрее)

# ---------- сырые байты ----------
B()  { local x; for x in "$@"; do C+=($((x & 0xFF))); done; }
U8() { B "$@"; }
U32() { local v=$1 i; for i in 0 1 2 3; do C+=($(( (v >> (8*i)) & 0xFF ))); done; }
U64() { local v=$1 i; for i in 0 1 2 3 4 5 6 7; do C+=($(( (v >> (8*i)) & 0xFF ))); done; }
I32() { U32 "$1"; }                    # знак разворачивается маской
I8()  { C+=($(( $1 & 0xFF ))); }

# ---------- метки/фиксапы ----------
L() { LABELS[$1]=${#C[@]}; }
Rel32() { FIX_POS+=(${#C[@]}); FIX_NAME+=("$1"); FIX_KIND+=(rel32); U32 0; }
Rip32() { FIX_POS+=(${#C[@]}); FIX_NAME+=("$1"); FIX_KIND+=(rip32); U32 0; }
Abs64() { FIX_POS+=(${#C[@]}); FIX_NAME+=("$1"); FIX_KIND+=(abs64); U64 0; }
Rel8()  { FIX_POS+=(${#C[@]}); FIX_NAME+=("$1"); FIX_KIND+=(rel8);  U8 0; }

write_u32() { local pos=$1 v=$2 i; for i in 0 1 2 3; do C[$((pos+i))]=$(( (v >> (8*i)) & 0xFF )); done; }
write_u64() { local pos=$1 v=$2 i; for i in 0 1 2 3 4 5 6 7; do C[$((pos+i))]=$(( (v >> (8*i)) & 0xFF )); done; }

resolve_code() { local text_rva=${1:-0x1000} i t d p n k
    for i in "${!FIX_POS[@]}"; do
        p=${FIX_POS[$i]}; n=${FIX_NAME[$i]}; k=${FIX_KIND[$i]}
        if [ -n "${LABELS[$n]+x}" ]; then t=${LABELS[$n]}; else t=$(( ${#C[@]} + ${BSS[$n]:-0} )); fi
        case $k in
            rel32|rip32) write_u32 $p $(( t - (p + 4) ));;
            rel8) d=$(( t - (p + 1) ))
                  if ((d < -128)) || ((d > 127)); then echo "rel8 overflow $n" >&2; exit 1; fi
                  C[$p]=$(( d & 0xFF ));;
            abs64) write_u64 $p $(( text_rva + t ));;
        esac
    done; }

# ---------- общие куски кодирования ----------
REX() { local w=${1:-0} r=${2:-0} x=${3:-0} b=${4:-0}
    C+=($(( 0x40 + (w & 1)*8 + (r & 1)*4 + (x & 1)*2 + (b & 1) ))); }
MODRM() { C+=($(( $1*64 + ($2 & 7)*8 + ($3 & 7) ))); }
SIB()   { C+=($(( $1*64 + ($2 & 7)*8 + ($3 & 7) ))); }

disp_mode() { local off=$1 base=$2
    if (( off == 0 && (base & 7) != 5 )); then DM=0
    elif ((off >= -128)) && ((off <= 127)); then DM=1; else DM=2; fi; }
emit_disp() { local mod=$1 off=$2 base=$3
    if ((mod == 1)); then I8 $off
    elif (( mod == 2 || (mod == 0 && (base & 7) == 5) )); then I32 $off; fi; }

# ---------- mov ----------
Mov_Ri64() { local r=$1 imm=$2                         # mov r64, imm64
    REX 1 0 0 $(( r >> 3 )); U8 $(( 0xB8 + (r & 7) )); U64 $imm; }
Mov_Ri32() { local r=$1 imm=$2                         # mov r32, imm32
    if ((r >= 8)); then REX 0 0 0 1; fi; U8 $(( 0xB8 + (r & 7) )); U32 $imm; }
Mov_Rr64() { local d=$1 s=$2                           # mov r64d, r64s
    REX 1 $(( s >> 3 )) 0 $(( d >> 3 )); U8 0x89; MODRM 3 $(( s & 7 )) $(( d & 7 )); }
Mov_Rm64() { local d=$1 base=$2 off=${3:-0}              # mov d, [base+off]
    disp_mode $off $base; local m=$DM
    REX 1 $(( d >> 3 )) 0 $(( base >> 3 )); U8 0x8B
    MODRM $m $(( d & 7 )) $(( base & 7 ))
    if (( (base & 7) == 4 )); then SIB 0 4 $(( base & 7 )); fi
    emit_disp $m $off $base; }
Mov_Mr64() { local base=$1 off=$2 s=$3                   # mov [base+off], s
    disp_mode $off $base; local m=$DM
    REX 1 $(( s >> 3 )) 0 $(( base >> 3 )); U8 0x89
    MODRM $m $(( s & 7 )) $(( base & 7 ))
    if (( (base & 7) == 4 )); then SIB 0 4 $(( base & 7 )); fi
    emit_disp $m $off $base; }
Mov_Rm8() { local d=$1 base=$2 off=${3:-0}               # mov r8d, [base+off]
    disp_mode $off $base; local m=$DM
    if ((d >= 8)) || ((base >= 8)); then REX 0 $(( d >> 3 )) 0 $(( base >> 3 )); fi
    U8 0x8A; MODRM $m $(( d & 7 )) $(( base & 7 ))
    if (( (base & 7) == 4 )); then SIB 0 4 $(( base & 7 )); fi
    emit_disp $m $off $base; }
Mov_Mr8() { local base=$1 off=$2 s=$3                    # mov [base+off], r8s
    disp_mode $off $base; local m=$DM
    if ((s >= 8)) || ((base >= 8)); then REX 0 $(( s >> 3 )) 0 $(( base >> 3 )); fi
    U8 0x88; MODRM $m $(( s & 7 )) $(( base & 7 ))
    if (( (base & 7) == 4 )); then SIB 0 4 $(( base & 7 )); fi
    emit_disp $m $off $base; }
Movzx_Rm8() { local d=$1 base=$2 off=${3:-0}             # movzx r32d, byte [base+off]
    disp_mode $off $base; local m=$DM
    if ((d >= 8)) || ((base >= 8)); then REX 0 $(( d >> 3 )) 0 $(( base >> 3 )); fi
    U8 0x0F 0xB6; MODRM $m $(( d & 7 )) $(( base & 7 ))
    if (( (base & 7) == 4 )); then SIB 0 4 $(( base & 7 )); fi
    emit_disp $m $off $base; }
Movsx_Rm8() { local d=$1 base=$2 off=${3:-0}             # movsx r64d, byte [base+off]
    disp_mode $off $base; local m=$DM
    REX 1 $(( d >> 3 )) 0 $(( base >> 3 ))
    U8 0x0F 0xBE; MODRM $m $(( d & 7 )) $(( base & 7 ))
    if (( (base & 7) == 4 )); then SIB 0 4 $(( base & 7 )); fi
    emit_disp $m $off $base; }
Movsxd_Rm32() { local d=$1 base=$2 off=${3:-0}           # movsxd r64d, dword [base+off]
    disp_mode $off $base; local m=$DM
    REX 1 $(( d >> 3 )) 0 $(( base >> 3 ))
    U8 0x63; MODRM $m $(( d & 7 )) $(( base & 7 ))
    if (( (base & 7) == 4 )); then SIB 0 4 $(( base & 7 )); fi
    emit_disp $m $off $base; }
Mov_Rm64Rip() { local d=$1    # mov d, [rip+disp] — disp через Rip32-фиксап дальше
    REX 1 $(( d >> 3 )) 0 0; U8 0x8B; MODRM 0 $(( d & 7 )) 5; }
Mov_Mr64Rip() { local s=$1    # mov [rip+disp], s
    REX 1 $(( s >> 3 )) 0 0; U8 0x89; MODRM 0 $(( s & 7 )) 5; }
Lea_Rip() { local d=$1        # lea d, [rip+disp]
    REX 1 $(( d >> 3 )) 0 0; U8 0x8D; MODRM 0 $(( d & 7 )) 5; }
Mov_Mr64Imm() { local base=$1 off=$2 imm=$3              # mov qword [base+off], imm32
    disp_mode $off $base; local m=$DM
    REX 1 0 0 $(( base >> 3 )); U8 0xC7
    MODRM $m 0 $(( base & 7 ))
    if (( (base & 7) == 4 )); then SIB 0 4 $(( base & 7 )); fi
    emit_disp $m $off $base; I32 $imm; }
Mov_Mi8() { local base=$1 off=$2 imm=$3                  # mov byte [base+off], imm8
    disp_mode $off $base; local m=$DM
    if ((base >= 8)); then REX 0 0 0 1; fi
    U8 0xC6; MODRM $m 0 $(( base & 7 ))
    if (( (base & 7) == 4 )); then SIB 0 4 $(( base & 7 )); fi
    emit_disp $m $off $base; I8 $imm; }
Mov_Rm32() { local d=$1 base=$2 off=${3:-0}              # mov r32d, [base+off]
    disp_mode $off $base; local m=$DM
    if ((d >= 8)) || ((base >= 8)); then REX 0 $(( d >> 3 )) 0 $(( base >> 3 )); fi
    U8 0x8B; MODRM $m $(( d & 7 )) $(( base & 7 ))
    if (( (base & 7) == 4 )); then SIB 0 4 $(( base & 7 )); fi
    emit_disp $m $off $base; }
Mov_Rm64Idx() { local d=$1 base=$2 idx=$3 scale=$4       # mov d,[base+idx*scale]
    REX 1 $(( d >> 3 )) $(( idx >> 3 )) $(( base >> 3 ))
    U8 0x8B; MODRM 0 $(( d & 7 )) 4; SIB $scale $(( idx & 7 )) $(( base & 7 )); }
Cmp_Mi32() { local base=$1 off=$2 imm=$3                 # cmp dword [base+off], imm32
    disp_mode $off $base; local m=$DM
    if ((base >= 8)); then REX 0 0 0 1; fi
    U8 0x81; MODRM $m 7 $(( base & 7 ))
    if (( (base & 7) == 4 )); then SIB 0 4 $(( base & 7 )); fi
    emit_disp $m $off $base; I32 $imm; }
And_Ri64() { local r=$1 imm=$2
    REX 1 0 0 $(( r >> 3 ))
    if ((imm >= -128)) && ((imm <= 127)); then U8 0x83; MODRM 3 4 $(( r & 7 )); I8 $imm
    else U8 0x81; MODRM 3 4 $(( r & 7 )); I32 $imm; fi; }
Or_Ri64() { local r=$1 imm=$2
    REX 1 0 0 $(( r >> 3 ))
    if ((imm >= -128)) && ((imm <= 127)); then U8 0x83; MODRM 3 1 $(( r & 7 )); I8 $imm
    else U8 0x81; MODRM 3 1 $(( r & 7 )); I32 $imm; fi; }
Shl_Rc64() { local r=$1    # shl r, cl
    REX 1 0 0 $(( r >> 3 )); U8 0xD3; MODRM 3 4 $(( r & 7 )); }
Shr_Rc64() { local r=$1    # shr r, cl (логический)
    REX 1 0 0 $(( r >> 3 )); U8 0xD3; MODRM 3 5 $(( r & 7 )); }
Div_R64() { local s=$1
    REX 1 0 0 $(( s >> 3 )); U8 0xF7; MODRM 3 6 $(( s & 7 )); }
Jmp_Reg() { local r=$1; if ((r >= 8)); then REX 0 0 0 1; fi; U8 0xFF; MODRM 3 4 $(( r & 7 )); }

# ---------- арифметика/логика ----------
Add_Ri64() { local r=$1 imm=$2
    REX 1 0 0 $(( r >> 3 ))
    if ((imm >= -128)) && ((imm <= 127)); then U8 0x83; MODRM 3 0 $(( r & 7 )); I8 $imm
    else U8 0x81; MODRM 3 0 $(( r & 7 )); I32 $imm; fi; }
Sub_Ri64() { local r=$1 imm=$2
    REX 1 0 0 $(( r >> 3 ))
    if ((imm >= -128)) && ((imm <= 127)); then U8 0x83; MODRM 3 5 $(( r & 7 )); I8 $imm
    else U8 0x81; MODRM 3 5 $(( r & 7 )); I32 $imm; fi; }
Cmp_Ri64() { local r=$1 imm=$2
    REX 1 0 0 $(( r >> 3 ))
    if ((imm >= -128)) && ((imm <= 127)); then U8 0x83; MODRM 3 7 $(( r & 7 )); I8 $imm
    else U8 0x81; MODRM 3 7 $(( r & 7 )); I32 $imm; fi; }
Add_Rr64() { local d=$1 s=$2    # add d, s
    REX 1 $(( s >> 3 )) 0 $(( d >> 3 )); U8 0x01; MODRM 3 $(( s & 7 )) $(( d & 7 )); }
Sub_Rr64() { local d=$1 s=$2
    REX 1 $(( s >> 3 )) 0 $(( d >> 3 )); U8 0x29; MODRM 3 $(( s & 7 )) $(( d & 7 )); }
And_Rr64() { local d=$1 s=$2
    REX 1 $(( s >> 3 )) 0 $(( d >> 3 )); U8 0x21; MODRM 3 $(( s & 7 )) $(( d & 7 )); }
Or_Rr64() { local d=$1 s=$2
    REX 1 $(( s >> 3 )) 0 $(( d >> 3 )); U8 0x09; MODRM 3 $(( s & 7 )) $(( d & 7 )); }
Xor_Rr64() { local d=$1 s=$2
    REX 1 $(( s >> 3 )) 0 $(( d >> 3 )); U8 0x31; MODRM 3 $(( s & 7 )) $(( d & 7 )); }
Xor_Rr32() { local d=$1 s=$2
    if ((d >= 8)) || ((s >= 8)); then REX 0 $(( s >> 3 )) 0 $(( d >> 3 )); fi
    U8 0x31; MODRM 3 $(( s & 7 )) $(( d & 7 )); }
Cmp_Rr64() { local d=$1 s=$2    # флаги d - s
    REX 1 $(( s >> 3 )) 0 $(( d >> 3 )); U8 0x39; MODRM 3 $(( s & 7 )) $(( d & 7 )); }
Test_Rr64() { local d=$1 s=$2
    REX 1 $(( s >> 3 )) 0 $(( d >> 3 )); U8 0x85; MODRM 3 $(( s & 7 )) $(( d & 7 )); }
Imul_Rr64() { local d=$1 s=$2
    REX 1 $(( d >> 3 )) 0 $(( s >> 3 )); U8 0x0F 0xAF; MODRM 3 $(( d & 7 )) $(( s & 7 )); }
Idiv_R64() { local s=$1
    REX 1 0 0 $(( s >> 3 )); U8 0xF7; MODRM 3 7 $(( s & 7 )); }
Cqo() { U8 0x48 0x99; }
Neg_R64() { local r=$1; REX 1 0 0 $(( r >> 3 )); U8 0xF7; MODRM 3 3 $(( r & 7 )); }
Not_R64() { local r=$1; REX 1 0 0 $(( r >> 3 )); U8 0xF7; MODRM 3 2 $(( r & 7 )); }
Inc_R64() { local r=$1; REX 1 0 0 $(( r >> 3 )); U8 0xFF; MODRM 3 0 $(( r & 7 )); }
Dec_R64() { local r=$1; REX 1 0 0 $(( r >> 3 )); U8 0xFF; MODRM 3 1 $(( r & 7 )); }
Shl_Ri64() { local r=$1 n=$2    # shl r, imm8
    REX 1 0 0 $(( r >> 3 )); U8 0xC1; MODRM 3 4 $(( r & 7 )); I8 $n; }
Shr_Ri64() { local r=$1 n=$2
    REX 1 0 0 $(( r >> 3 )); U8 0xC1; MODRM 3 5 $(( r & 7 )); I8 $n; }

# ---------- setcc ----------
Setcc() { local cc=$1; U8 0x0F $(( 0x90 + cc )); MODRM 3 0 0; }   # setcc al
Movzx_Rr8() { local d=$1 s=$2   # movzx r32d, r8s
    if ((d >= 8)) || ((s >= 8)); then REX 0 $(( d >> 3 )) 0 $(( s >> 3 )); fi
    U8 0x0F 0xB6; MODRM 3 $(( d & 7 )) $(( s & 7 )); }

# ---------- SSE2: скалярный f64 ----------
Movq_XmmR() { local x=$1 r=$2   # movq xmmX, r/m64
    U8 0x66; REX 1 $(( x >> 3 )) 0 $(( r >> 3 )); U8 0x0F 0x6E; MODRM 3 $(( x & 7 )) $(( r & 7 )); }
Movq_RXmm() { local r=$1 x=$2   # movq r/m64, xmmX
    U8 0x66; REX 1 $(( x >> 3 )) 0 $(( r >> 3 )); U8 0x0F 0x7E; MODRM 3 $(( x & 7 )) $(( r & 7 )); }
Sd2() { local op=$1 d=$2 s=$3   # f2 0f <op> xmmd, xmms
    U8 0xF2 0x0F $op; MODRM 3 $(( d & 7 )) $(( s & 7 )); }
Ucomisd() { local d=$1 s=$2     # ucomisd xmmd, xmms
    U8 0x66 0x0F 0x2E; MODRM 3 $(( d & 7 )) $(( s & 7 )); }
Cvtsi2sd() { local x=$1 r=$2    # cvtsi2sd xmmX, r64
    U8 0xF2; REX 1 $(( x >> 3 )) 0 $(( r >> 3 )); U8 0x0F 0x2A; MODRM 3 $(( x & 7 )) $(( r & 7 )); }
Cvttsd2si() { local r=$1 x=$2   # cvttsd2si r64, xmmX
    U8 0xF2; REX 1 $(( r >> 3 )) 0 $(( x >> 3 )); U8 0x0F 0x2C; MODRM 3 $(( r & 7 )) $(( x & 7 )); }

# ---------- стек/переходы ----------
Push_R64() { local r=$1; if ((r >= 8)); then REX 0 0 0 1; fi; U8 $(( 0x50 + (r & 7) )); }
Pop_R64()  { local r=$1; if ((r >= 8)); then REX 0 0 0 1; fi; U8 $(( 0x58 + (r & 7) )); }
Ret() { U8 0xC3; }
Nop() { U8 0x90; }
Call_Rel() { U8 0xE8; Rel32 "$1"; }
Jmp_Rel()  { U8 0xE9; Rel32 "$1"; }
Jcc_Rel()  { U8 0x0F $(( 0x80 + $1 )); Rel32 "$2"; }
Jcc_S()    { U8 $(( 0x70 + $1 )); Rel8 "$2"; }
Call_Rip() { U8 0xFF 0x15; }    # call [rip+disp] — дальше Rip32/I32
Call_Reg() { local r=$1; U8 0xFF; MODRM 3 2 $(( r & 7 )); }
Jmp_Mem() { local base=$1 idx=$2 scale=$3   # jmp [base+idx*scale]
    U8 0xFF; MODRM 0 4 4; SIB $scale $idx $base; }

# cc коды: o=0 no=1 b/c=2 ae=3 e/z=4 ne=5 be=6 a=7 s=8 ns=9
#          p=a np=b l=c ge=d le=e g=f
CC_E=4; CC_NE=5; CC_L=12; CC_GE=13; CC_LE=14; CC_G=15; CC_B=2; CC_AE=3; CC_A=0
