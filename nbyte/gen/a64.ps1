# a64.ps1 — эмиттер машинного кода aarch64 (аналог x64.ps1).
# Инструкции копятся в $C (List[byte]). Фиксапы в $FIX, метки в $LABELS.
# Всё 32-битные слова little-endian; ветвления — PC-rel (позиция = байт-оффсет).
#
# Карта регистров ВМ (см. gen_a64vm.ps1):
#   x19=data-sp, x20=ip, x21=data-base, x22=fp, x23=code-base, x25=heap-bump
#   x9..x12 temps, x13..x15 sys-args, x16,x17 dispatch, x8=syscall-nr

$script:C      = [System.Collections.Generic.List[byte]]::new()
$script:LABELS = @{}
$script:FIX    = [System.Collections.Generic.List[object]]::new()

function Pos { $script:C.Count }
function L   { param([string]$n) $script:LABELS[$n] = Pos }
function W32 { param([int64]$v)
    for($i=0;$i -lt 4;$i++){ $script:C.Add([byte](($v -shr (8*$i)) -band 0xFF)) } }
function B   { param([int[]]$v) foreach($x in $v){ $script:C.Add([byte]($x -band 0xFF)) } }
function U64 { param([int64]$v) for($i=0;$i -lt 8;$i++){ B ([int64]$v -shr (8*$i)) } }
function Bytes { ,($script:C.ToArray()) }

# ---------- регистры ----------
$X0=0;$X1=1;$X2=2;$X3=3;$X4=4;$X5=5;$X6=6;$X7=7
$X8=8;$X9=9;$X10=10;$X11=11;$X12=12;$X13=13;$X14=14;$X15=15
$X16=16;$X17=17;$X19=19;$X20=20;$X21=21;$X22=22;$X23=23;$X24=24;$X25=25
$XSP=31;$XZR=31;$XLR=30

$CC_EQ=0;$CC_NE=1;$CC_CS=2;$CC_CC=3;$CC_MI=4;$CC_PL=5;$CC_VS=6;$CC_VC=7
$CC_HI=8;$CC_LS=9;$CC_GE=10;$CC_LT=11;$CC_GT=12;$CC_LE=13;$CC_AL=14

# ---------- moves / константы ----------
function Movz64 { param([int]$rd,[int]$imm16,[int]$hw=0)
    W32 (0xD2800000 -bor ($hw -shl 21) -bor (($imm16 -band 0xFFFF) -shl 5) -bor $rd) }
function Movk64 { param([int]$rd,[int]$imm16,[int]$hw)
    W32 (0xF2800000 -bor ($hw -shl 21) -bor (($imm16 -band 0xFFFF) -shl 5) -bor $rd) }
# rd = 64-битная константа (int64: отрицательные — двойное дополнение)
function Mov-Imm64 { param([int]$rd,[int64]$v)
    Movz64 $rd ([int]($v -band 0xFFFF)) 0
    for($i=1;$i -lt 4;$i++){
        $h = [int](($v -shr (16*$i)) -band 0xFFFF)
        if($h){ Movk64 $rd $h $i } } }
# rd = адрес метки (base+hdr+off) — фиксап 'mov64'; эмитим movz+movk*3,
# резолвер подставит imm16 в каждое слово (опкод/hw/rd уже на месте)
function Mov-Label { param([int]$rd,[string]$name)
    $script:FIX.Add(@{ pos=Pos; name=$name; kind='mov64' })
    W32 (0xD2800000 -bor $rd)
    W32 (0xF2800000 -bor (1 -shl 21) -bor $rd)
    W32 (0xF2800000 -bor (2 -shl 21) -bor $rd)
    W32 (0xF2800000 -bor (3 -shl 21) -bor $rd) }
# rd = rm
function Mov-Reg { param([int]$rd,[int]$rm)  W32 (0xAA0003E0 -bor ($rm -shl 16) -bor $rd) }
function Neg     { param([int]$rd,[int]$rm)  W32 (0xCB0003E0 -bor ($rm -shl 16) -bor $rd) }
function Mvn     { param([int]$rd,[int]$rm)  W32 (0xAA2003E0 -bor ($rm -shl 16) -bor $rd) }
function Sxtw    { param([int]$rd,[int]$rn)  W32 (0x93407C00 -bor ($rn -shl 5) -bor $rd) }
function Sxtb    { param([int]$rd,[int]$rn)  W32 (0x93401C00 -bor ($rn -shl 5) -bor $rd) }
function Cmpw    { param([int]$rn,[int]$rm)   # cmp wn,wm
    W32 (0x6B00001F -bor ($rm -shl 16) -bor ($rn -shl 5)) }

# ---------- add/sub и логика (reg/shifted) ----------
function Add-Imm { param([int]$rd,[int]$rn,[int]$i12)
    W32 (0x91000000 -bor (($i12 -band 0xFFF) -shl 10) -bor ($rn -shl 5) -bor $rd) }
function Sub-Imm { param([int]$rd,[int]$rn,[int]$i12)
    W32 (0xD1000000 -bor (($i12 -band 0xFFF) -shl 10) -bor ($rn -shl 5) -bor $rd) }
function Add-Reg { param([int]$rd,[int]$rn,[int]$rm)
    W32 (0x8B000000 -bor ($rm -shl 16) -bor ($rn -shl 5) -bor $rd) }
function Sub-Reg { param([int]$rd,[int]$rn,[int]$rm)
    W32 (0xCB000000 -bor ($rm -shl 16) -bor ($rn -shl 5) -bor $rd) }
# add rd,rn,rm,lsl #sh
function Add-Shl { param([int]$rd,[int]$rn,[int]$rm,[int]$sh)
    W32 (0x8B000000 -bor ($rm -shl 16) -bor (($sh -band 63) -shl 10) -bor ($rn -shl 5) -bor $rd) }
function And-Reg { param([int]$rd,[int]$rn,[int]$rm)
    W32 (0x8A000000 -bor ($rm -shl 16) -bor ($rn -shl 5) -bor $rd) }
function Orr-Reg { param([int]$rd,[int]$rn,[int]$rm)
    W32 (0xAA000000 -bor ($rm -shl 16) -bor ($rn -shl 5) -bor $rd) }
function Eor-Reg { param([int]$rd,[int]$rn,[int]$rm)
    W32 (0xCA000000 -bor ($rm -shl 16) -bor ($rn -shl 5) -bor $rd) }
function Cmp     { param([int]$rn,[int]$rm)   # cmp xn,xm
    W32 (0xEB00001F -bor ($rm -shl 16) -bor ($rn -shl 5)) }
function Cmp-Imm { param([int]$rn,[int]$i12)  # subs xzr,xn,#imm
    W32 (0xF100001F -bor (($i12 -band 0xFFF) -shl 10) -bor ($rn -shl 5)) }
function Tst-Reg { param([int]$rn,[int]$rm)   # tst xn,xm
    W32 (0xEA00001F -bor ($rm -shl 16) -bor ($rn -shl 5)) }

# ---------- mul/div/shifts ----------
function Mul  { param([int]$rd,[int]$rn,[int]$rm)   W32 (0x9B007C00 -bor ($rm -shl 16) -bor ($rn -shl 5) -bor $rd) }
function Sdiv { param([int]$rd,[int]$rn,[int]$rm)   W32 (0x9AC00C00 -bor ($rm -shl 16) -bor ($rn -shl 5) -bor $rd) }
function Udiv { param([int]$rd,[int]$rn,[int]$rm)   W32 (0x9AC00800 -bor ($rm -shl 16) -bor ($rn -shl 5) -bor $rd) }
function Msub { param([int]$rd,[int]$rn,[int]$rm,[int]$ra)  # rd = ra - rn*rm
    W32 (0x9B008000 -bor ($rm -shl 16) -bor ($ra -shl 10) -bor ($rn -shl 5) -bor $rd) }
function Lsl-Reg { param([int]$rd,[int]$rn,[int]$rm) W32 (0x9AC02000 -bor ($rm -shl 16) -bor ($rn -shl 5) -bor $rd) }
function Lsr-Reg { param([int]$rd,[int]$rn,[int]$rm) W32 (0x9AC02400 -bor ($rm -shl 16) -bor ($rn -shl 5) -bor $rd) }
# lsr xd,xn,#sh = ubfm #sh,#63
function Lsr-Imm { param([int]$rd,[int]$rn,[int]$sh)
    W32 (0xD3400000 -bor (($sh -band 63) -shl 16) -bor (63 -shl 10) -bor ($rn -shl 5) -bor $rd) }
# lsl xd,xn,#sh = ubfm #(64-sh),#(63-sh)
function Lsl-Imm { param([int]$rd,[int]$rn,[int]$sh)
    W32 (0xD3400000 -bor (((64-$sh) -band 63) -shl 16) -bor ((63-$sh) -shl 10) -bor ($rn -shl 5) -bor $rd) }

# ---------- память ----------
# offset-формы: byte-оффсет передаётся, внутри масштабируется
function Ldr-Off  { param([int]$rt,[int]$rn,[int]$off=0) W32 (0xF9400000 -bor ([int]($off/8) -shl 10) -bor ($rn -shl 5) -bor $rt) }
function Str-Off  { param([int]$rt,[int]$rn,[int]$off=0) W32 (0xF9000000 -bor ([int]($off/8) -shl 10) -bor ($rn -shl 5) -bor $rt) }
function Ldrw-Off { param([int]$rt,[int]$rn,[int]$off=0) W32 (0xB9400000 -bor ([int]($off/4) -shl 10) -bor ($rn -shl 5) -bor $rt) }
function Strw-Off { param([int]$rt,[int]$rn,[int]$off=0) W32 (0xB9000000 -bor ([int]($off/4) -shl 10) -bor ($rn -shl 5) -bor $rt) }
function Ldrb-Off { param([int]$rt,[int]$rn,[int]$off=0) W32 (0x39400000 -bor (($off -band 0xFFF) -shl 10) -bor ($rn -shl 5) -bor $rt) }
function Strb-Off { param([int]$rt,[int]$rn,[int]$off=0) W32 (0x39000000 -bor (($off -band 0xFFF) -shl 10) -bor ($rn -shl 5) -bor $rt) }
function Ldrh-Off { param([int]$rt,[int]$rn,[int]$off=0) W32 (0x79400000 -bor ([int]($off/2) -shl 10) -bor ($rn -shl 5) -bor $rt) }
function Strh-Off { param([int]$rt,[int]$rn,[int]$off=0) W32 (0x79000000 -bor ([int]($off/2) -shl 10) -bor ($rn -shl 5) -bor $rt) }
# регистровое смещение (UXTX): ldr/str x,[xn, xm]
function Ldr-RegOff { param([int]$rt,[int]$rn,[int]$rm) W32 (0xF8606800 -bor ($rm -shl 16) -bor ($rn -shl 5) -bor $rt) }
function Str-RegOff { param([int]$rt,[int]$rn,[int]$rm) W32 (0xF8206800 -bor ($rm -shl 16) -bor ($rn -shl 5) -bor $rt) }
# post/pre-index, imm9
function Ldr-Post  { param([int]$rt,[int]$rn,[int]$imm) W32 (0xF8400400 -bor (([int]($imm -band 0x1FF)) -shl 12) -bor ($rn -shl 5) -bor $rt) }
function Str-Post  { param([int]$rt,[int]$rn,[int]$imm) W32 (0xF8000400 -bor (([int]($imm -band 0x1FF)) -shl 12) -bor ($rn -shl 5) -bor $rt) }
function Ldr-Pre   { param([int]$rt,[int]$rn,[int]$imm) W32 (0xF8400C00 -bor (([int]($imm -band 0x1FF)) -shl 12) -bor ($rn -shl 5) -bor $rt) }
function Str-Pre   { param([int]$rt,[int]$rn,[int]$imm) W32 (0xF8000E00 -bor (([int]($imm -band 0x1FF)) -shl 12) -bor ($rn -shl 5) -bor $rt) }
function Ldrb-Post { param([int]$rt,[int]$rn,[int]$imm) W32 (0x38400400 -bor (([int]($imm -band 0x1FF)) -shl 12) -bor ($rn -shl 5) -bor $rt) }
function Ldrw-Post { param([int]$rt,[int]$rn,[int]$imm) W32 (0xB8400400 -bor (([int]($imm -band 0x1FF)) -shl 12) -bor ($rn -shl 5) -bor $rt) }

# ---------- ветвления ----------
# метки как у x64: фиксапы запоминают позицию; rel считается от начала инструкции
function Jmp    { param([string]$n) $script:FIX.Add(@{ pos=Pos; name=$n; kind='b26' }); W32 0x14000000 }
function Bl     { param([string]$n) $script:FIX.Add(@{ pos=Pos; name=$n; kind='b26' }); W32 0x94000000 }
function Bcc    { param([int]$cc,[string]$n) $script:FIX.Add(@{ pos=Pos; name=$n; kind='c19' }); W32 (0x54000000 -bor $cc) }
function Cbz    { param([int]$rt,[string]$n) $script:FIX.Add(@{ pos=Pos; name=$n; kind='cbz19' }); W32 (0xB4000000 -bor $rt) }
function Cbnz   { param([int]$rt,[string]$n) $script:FIX.Add(@{ pos=Pos; name=$n; kind='cbz19' }); W32 (0xB5000000 -bor $rt) }
function Br     { param([int]$rn) W32 (0xD61F0000 -bor ($rn -shl 5)) }
function Ret    { W32 0xD65F03C0 }
function Svc    { W32 0xD4000001 }
function Rev16  { param([int]$rd,[int]$rm) W32 (0xDAC00400 -bor ($rm -shl 5) -bor $rd) }
function Rev32  { param([int]$rd,[int]$rm) W32 (0xDAC00800 -bor ($rm -shl 5) -bor $rd) }
# cset xd,cond -> 1/0
function Cset   { param([int]$rd,[int]$cc) W32 (0x9A9F07E0 -bor ((($cc -bxor 1) -band 15) -shl 12) -bor $rd) }
# abs64 метка -> 8-байтный слот данных (таблицы)
function Abs64  { param([string]$n) $script:FIX.Add(@{ pos=Pos; name=$n; kind='abs64' }); U64 0 }

# ---------- fp64 ----------
function FaddD { param([int]$rd,[int]$rn,[int]$rm) W32 (0x1E602800 -bor ($rm -shl 16) -bor ($rn -shl 5) -bor $rd) }
function FsubD { param([int]$rd,[int]$rn,[int]$rm) W32 (0x1E603800 -bor ($rm -shl 16) -bor ($rn -shl 5) -bor $rd) }
function FmulD { param([int]$rd,[int]$rn,[int]$rm) W32 (0x1E600800 -bor ($rm -shl 16) -bor ($rn -shl 5) -bor $rd) }
function FdivD { param([int]$rd,[int]$rn,[int]$rm) W32 (0x1E601800 -bor ($rm -shl 16) -bor ($rn -shl 5) -bor $rd) }
function Fcmp  { param([int]$rn,[int]$rm)          W32 (0x1E602000 -bor ($rm -shl 16) -bor ($rn -shl 5)) }
function Fmov-X2D { param([int]$rd,[int]$rn)       W32 (0x9E670000 -bor ($rn -shl 5) -bor $rd) }
function Fmov-D2X { param([int]$rd,[int]$rn)       W32 (0x9E660000 -bor ($rn -shl 5) -bor $rd) }
function Scvtf { param([int]$rd,[int]$rn)          W32 (0x9E620000 -bor ($rn -shl 5) -bor $rd) }   # d,i64
function Fcvtzs { param([int]$rd,[int]$rn)         W32 (0x9E780000 -bor ($rn -shl 5) -bor $rd) }   # i64,d

# ---------- резолв фиксапов ----------
# $BASE_ADDR + $HDR — задаются генерирующим скриптом до вызова
$script:BSS = @{}            # имя -> смещение в bss (после filedata)
function Bss-Label { param([string]$n,[int]$size)
    $script:BSS[$n] = $script:BSS_TOTAL; $script:BSS_TOTAL += $size }
$script:BSS_TOTAL = 0

# байты из List[byte] нужно кастовать в int ДО -shl, иначе сдвиг обрежется до байта
function GetW { param([int]$p)
    [int64]([int]$script:C[$p] -bor ([int]$script:C[$p+1] -shl 8) -bor ([int]$script:C[$p+2] -shl 16) -bor ([int]$script:C[$p+3] -shl 24)) }
function PutW { param([int]$p,[int64]$w)
    for($i=0;$i -lt 4;$i++){ $script:C[$p+$i] = [byte](($w -shr (8*$i)) -band 0xFF) } }

function Resolve-Code { param([int64]$text_vaddr)
    foreach($fx in $script:FIX){
        $pos = $fx.pos; $k = $fx.kind; $n = $fx.name
        switch($k){
            'b26' {
                $t = $script:LABELS[$n]
                $rel = [int](($t - $pos) / 4)
                $w = (GetW $pos) -band 0xFC000000
                PutW $pos ($w -bor ($rel -band 0x3FFFFFF)) }
            'c19' {
                $t = $script:LABELS[$n]
                $rel = [int](($t - $pos) / 4)
                $w = (GetW $pos) -band 0xFF00001F
                PutW $pos ($w -bor (($rel -band 0x7FFFF) -shl 5)) }
            'cbz19' {
                $t = $script:LABELS[$n]
                $rel = [int](($t - $pos) / 4)
                $w = (GetW $pos) -band 0xFF00001F
                PutW $pos ($w -bor (($rel -band 0x7FFFF) -shl 5)) }
            'abs64' {
                $t = $script:LABELS[$n]
                $a = [uint64]($text_vaddr + $t)
                for($i=0;$i -lt 8;$i++){ $script:C[$pos+$i] = [byte](($a -shr (8*$i)) -band 0xFF) } }
            'mov64' {
                # адрес = text_vaddr + label_off (метка в $C) ИЛИ bss-метка
                if($script:LABELS.ContainsKey($n)){ $t = $script:LABELS[$n]; $a = [uint64]($text_vaddr + $t) }
                else { $a = [uint64]($text_vaddr + $script:C.Count + $script:BSS[$n]) }
                for($i=0;$i -lt 4;$i++){
                    $h = [int64](($a -shr (16*$i)) -band 0xFFFF)
                    $w = (GetW ($pos + 4*$i)) -band 0xFFE0001F
                    PutW ($pos + 4*$i) ($w -bor ($h -shl 5)) } }
        }
    }
}
