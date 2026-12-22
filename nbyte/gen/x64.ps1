# x64.ps1 — эмиттер машинного кода байтами.
# Никакой магии: каждая функция дописывает байты в $C.
# Метки и фиксапы разрешаются в конце через Resolve-Code.
#
# Регистры (номера для modrm):
#   rax=0 rcx=1 rdx=2 rbx=3 rsp=4 rbp=5 rsi=6 rdi=7 r8..r15=8..15

$script:C      = [System.Collections.Generic.List[byte]]::new()
$script:LABELS = @{}
$script:FIX    = [System.Collections.Generic.List[object]]::new()
# элемент FIX: @{ pos=int; name=str; kind='rel32'|'rel8'|'abs64'|'rip32' }

$RAX=0; $RCX=1; $RDX=2; $RBX=3; $RSP=4; $RBP=5; $RSI=6; $RDI=7
$R8=8; $R9=9; $R10=10; $R11=11; $R12=12; $R13=13; $R14=14; $R15=15

function Pos { $script:C.Count }

# ---------- сырые байты ----------
function B  { param([int[]]$v) foreach($x in $v){ $script:C.Add([byte]($x -band 0xFF)) } }
function U8 { param([int[]]$v) B $v }
function U32($v){ for($i=0;$i -lt 4;$i++){ U8 ([int64]$v -shr (8*$i)) } }
function U64($v){ for($i=0;$i -lt 8;$i++){ U8 ([int64]$v -shr (8*$i)) } }
function I32($v){ U32 $v }   # знак разворачивается -band'ом
function I8 ($v){ U8 $v }
function Bytes { ,($script:C.ToArray()) }

# ---------- метки/фиксапы ----------
function L { param([string]$n) $script:LABELS[$n] = Pos }
# rel32 от конца imm (стандартный jmp/call)
function Rel32 { param([string]$n)
    $script:FIX.Add(@{ pos=Pos; name=$n; kind='rel32' }); U32 0 }
# rip-относительный lea/mov/call [rip+disp]
function Rip32 { param([string]$n)
    $script:FIX.Add(@{ pos=Pos; name=$n; kind='rip32' }); U32 0 }
# абсолютный адрес метки (таблицы) — резолвится как TEXT_RVA+pos
function Abs64 { param([string]$n)
    $script:FIX.Add(@{ pos=Pos; name=$n; kind='abs64' }); U64 0 }
# короткий переход rel8 (внутри обработчика)
function Rel8 { param([string]$n)
    $script:FIX.Add(@{ pos=Pos; name=$n; kind='rel8' }); U8 0 }

function Resolve-Code { param([int]$text_rva = 0x1000)
    foreach($f in $script:FIX){
        $t = $script:LABELS[$f.name]
        switch($f.kind){
            'rel32' { $d = $t - ($f.pos + 4);  Write-U32 $f.pos $d }
            'rip32' { $d = $t - ($f.pos + 4);  Write-U32 $f.pos $d }
            'rel8'  { $d = $t - ($f.pos + 1);  if($d -lt -128 -or $d -gt 127){ throw "rel8 overflow $($f.name)" }
                      $script:C[$f.pos] = [byte]($d -band 0xFF) }
            'abs64' { $d = $text_rva + $t; Write-U64 $f.pos $d }
        }
    }
}
function Write-U32 { param([int]$pos,[int64]$v)
    for($i=0;$i -lt 4;$i++){ $script:C[$pos+$i] = [byte](($v -shr (8*$i)) -band 0xFF) } }
function Write-U64 { param([int]$pos,[int64]$v)
    for($i=0;$i -lt 8;$i++){ $script:C[$pos+$i] = [byte](($v -shr (8*$i)) -band 0xFF) } }

# ---------- общие куски кодирования ----------
function REX { param([int]$w=0,[int]$r=0,[int]$x=0,[int]$b=0)
    U8 (0x40 + (($w -band 1)*8) + (($r -band 1)*4) + (($x -band 1)*2) + ($b -band 1)) }
function MODRM { param([int]$mod,[int]$reg,[int]$rm)
    U8 (($mod*64) + (($reg -band 7)*8) + ($rm -band 7)) }
function SIB { param([int]$scale,[int]$idx,[int]$base)
    U8 (($scale*64) + (($idx -band 7)*8) + ($base -band 7)) }

# выбор mod по смещению + выдача disp
function Disp-Mode { param([int64]$off,[int]$base)
    if($off -eq 0 -and ($base -band 7) -ne 5){ return 0 }
    if($off -ge -128 -and $off -le 127){ return 1 }
    return 2 }
function Emit-Disp { param([int]$mod,[int64]$off,[int]$base)
    if($mod -eq 1){ I8 $off }
    elseif($mod -eq 2 -or ($mod -eq 0 -and ($base -band 7) -eq 5)){ I32 $off } }

# ---------- mov ----------
function Mov-Ri64 { param([int]$r,[int64]$imm)      # mov r64, imm64
    REX -w 1 -b ($r -shr 3); U8 (0xB8 + ($r -band 7)); U64 $imm }
function Mov-Ri32 { param([int]$r,[int]$imm)        # mov r32, imm32 (обнуляет старшие)
    if($r -ge 8){ REX -b 1 }; U8 (0xB8 + ($r -band 7)); U32 $imm }
function Mov-Rr64 { param([int]$d,[int]$s)          # mov r64d, r64s
    REX -w 1 -r ($s -shr 3) -b ($d -shr 3); U8 0x89; MODRM 3 ($s -band 7) ($d -band 7) }
function Mov-Rm64 { param([int]$d,[int]$base,[int64]$off=0)  # mov d, [base+off]
    $m = Disp-Mode $off $base
    REX -w 1 -r ($d -shr 3) -b ($base -shr 3); U8 0x8B
    MODRM $m ($d -band 7) ($base -band 7)
    if(($base -band 7) -eq 4){ SIB 0 4 ($base -band 7) }
    Emit-Disp $m $off $base }
function Mov-Mr64 { param([int]$base,[int64]$off,[int]$s)    # mov [base+off], s
    $m = Disp-Mode $off $base
    REX -w 1 -r ($s -shr 3) -b ($base -shr 3); U8 0x89
    MODRM $m ($s -band 7) ($base -band 7)
    if(($base -band 7) -eq 4){ SIB 0 4 ($base -band 7) }
    Emit-Disp $m $off $base }
function Mov-Rm8 { param([int]$d,[int]$base,[int64]$off=0)   # mov r8d, [base+off]
    $m = Disp-Mode $off $base
    if(($d -ge 8) -or ($base -ge 8)){ REX -r ($d -shr 3) -b ($base -shr 3) }
    U8 0x8A; MODRM $m ($d -band 7) ($base -band 7)
    if(($base -band 7) -eq 4){ SIB 0 4 ($base -band 7) }
    Emit-Disp $m $off $base }
function Mov-Mr8 { param([int]$base,[int64]$off,[int]$s)     # mov [base+off], r8s
    $m = Disp-Mode $off $base
    if(($s -ge 8) -or ($base -ge 8)){ REX -r ($s -shr 3) -b ($base -shr 3) }
    U8 0x88; MODRM $m ($s -band 7) ($base -band 7)
    if(($base -band 7) -eq 4){ SIB 0 4 ($base -band 7) }
    Emit-Disp $m $off $base }
function Movzx-Rm8 { param([int]$d,[int]$base,[int64]$off=0) # movzx r32d, byte [base+off]
    $m = Disp-Mode $off $base
    if(($d -ge 8) -or ($base -ge 8)){ REX -r ($d -shr 3) -b ($base -shr 3) }
    U8 0x0F,0xB6; MODRM $m ($d -band 7) ($base -band 7)
    if(($base -band 7) -eq 4){ SIB 0 4 ($base -band 7) }
    Emit-Disp $m $off $base }
function Movsx-Rm8 { param([int]$d,[int]$base,[int64]$off=0) # movsx r64d, byte [base+off]
    $m = Disp-Mode $off $base
    REX -w 1 -r ($d -shr 3) -b ($base -shr 3)
    U8 0x0F,0xBE; MODRM $m ($d -band 7) ($base -band 7)
    if(($base -band 7) -eq 4){ SIB 0 4 ($base -band 7) }
    Emit-Disp $m $off $base }
function Movsxd-Rm32 { param([int]$d,[int]$base,[int64]$off=0) # movsxd r64d, dword [base+off]
    $m = Disp-Mode $off $base
    REX -w 1 -r ($d -shr 3) -b ($base -shr 3)
    U8 0x63; MODRM $m ($d -band 7) ($base -band 7)
    if(($base -band 7) -eq 4){ SIB 0 4 ($base -band 7) }
    Emit-Disp $m $off $base }
function Mov-Rm64Rip { param([int]$d)    # mov d, [rip+disp] — disp через Rip32-фиксап дальше
    REX -w 1 -r ($d -shr 3); U8 0x8B; MODRM 0 ($d -band 7) 5 }
function Mov-Mr64Rip { param([int]$s)    # mov [rip+disp], s
    REX -w 1 -r ($s -shr 3); U8 0x89; MODRM 0 ($s -band 7) 5 }
function Lea-Rip { param([int]$d)        # lea d, [rip+disp]
    REX -w 1 -r ($d -shr 3); U8 0x8D; MODRM 0 ($d -band 7) 5 }
function Mov-Mr64Imm { param([int]$base,[int64]$off,[int64]$imm) # mov qword [base+off], imm32
    $m = Disp-Mode $off $base
    REX -w 1 -b ($base -shr 3); U8 0xC7
    MODRM $m 0 ($base -band 7)
    if(($base -band 7) -eq 4){ SIB 0 4 ($base -band 7) }
    Emit-Disp $m $off $base; I32 $imm }
function Mov-Mi8 { param([int]$base,[int64]$off,[int]$imm)        # mov byte [base+off], imm8
    $m = Disp-Mode $off $base
    if($base -ge 8){ REX -b 1 }
    U8 0xC6; MODRM $m 0 ($base -band 7)
    if(($base -band 7) -eq 4){ SIB 0 4 ($base -band 7) }
    Emit-Disp $m $off $base; I8 $imm }
function Mov-Rm32 { param([int]$d,[int]$base,[int64]$off=0)   # mov r32d, [base+off]
    $m = Disp-Mode $off $base
    if(($d -ge 8) -or ($base -ge 8)){ REX -r ($d -shr 3) -b ($base -shr 3) }
    U8 0x8B; MODRM $m ($d -band 7) ($base -band 7)
    if(($base -band 7) -eq 4){ SIB 0 4 ($base -band 7) }
    Emit-Disp $m $off $base }
function Mov-Rm64Idx { param([int]$d,[int]$base,[int]$idx,[int]$scale) # mov d,[base+idx*scale]
    REX -w 1 -r ($d -shr 3) -x ($idx -shr 3) -b ($base -shr 3)
    U8 0x8B; MODRM 0 ($d -band 7) 4; SIB $scale ($idx -band 7) ($base -band 7) }
function Cmp-Mi32 { param([int]$base,[int64]$off,[int64]$imm) # cmp dword [base+off], imm32
    $m = Disp-Mode $off $base
    if($base -ge 8){ REX -b 1 }
    U8 0x81; MODRM $m 7 ($base -band 7)
    if(($base -band 7) -eq 4){ SIB 0 4 ($base -band 7) }
    Emit-Disp $m $off $base; I32 $imm }
function And-Ri64 { param([int]$r,[int64]$imm)
    REX -w 1 -b ($r -shr 3)
    if($imm -ge -128 -and $imm -le 127){ U8 0x83; MODRM 3 4 ($r -band 7); I8 $imm }
    else { U8 0x81; MODRM 3 4 ($r -band 7); I32 $imm } }
function Or-Ri64 { param([int]$r,[int64]$imm)
    REX -w 1 -b ($r -shr 3)
    if($imm -ge -128 -and $imm -le 127){ U8 0x83; MODRM 3 1 ($r -band 7); I8 $imm }
    else { U8 0x81; MODRM 3 1 ($r -band 7); I32 $imm } }
function Shl-Rc64 { param([int]$r)   # shl r, cl
    REX -w 1 -b ($r -shr 3); U8 0xD3; MODRM 3 4 ($r -band 7) }
function Shr-Rc64 { param([int]$r)   # shr r, cl (логический)
    REX -w 1 -b ($r -shr 3); U8 0xD3; MODRM 3 5 ($r -band 7) }
function Div-R64 { param([int]$s)
    REX -w 1 -b ($s -shr 3); U8 0xF7; MODRM 3 6 ($s -band 7) }
function Jmp-Reg { param([int]$r) if($r -ge 8){ REX -b 1 }; U8 0xFF; MODRM 3 4 ($r -band 7) }

# ---------- арифметика/логика ----------
function Add-Ri64 { param([int]$r,[int64]$imm)
    REX -w 1 -b ($r -shr 3)
    if($imm -ge -128 -and $imm -le 127){ U8 0x83; MODRM 3 0 ($r -band 7); I8 $imm }
    else { U8 0x81; MODRM 3 0 ($r -band 7); I32 $imm } }
function Sub-Ri64 { param([int]$r,[int64]$imm)
    REX -w 1 -b ($r -shr 3)
    if($imm -ge -128 -and $imm -le 127){ U8 0x83; MODRM 3 5 ($r -band 7); I8 $imm }
    else { U8 0x81; MODRM 3 5 ($r -band 7); I32 $imm } }
function Cmp-Ri64 { param([int]$r,[int64]$imm)
    REX -w 1 -b ($r -shr 3)
    if($imm -ge -128 -and $imm -le 127){ U8 0x83; MODRM 3 7 ($r -band 7); I8 $imm }
    else { U8 0x81; MODRM 3 7 ($r -band 7); I32 $imm } }
function Add-Rr64 { param([int]$d,[int]$s)   # add d, s
    REX -w 1 -r ($s -shr 3) -b ($d -shr 3); U8 0x01; MODRM 3 ($s -band 7) ($d -band 7) }
function Sub-Rr64 { param([int]$d,[int]$s)
    REX -w 1 -r ($s -shr 3) -b ($d -shr 3); U8 0x29; MODRM 3 ($s -band 7) ($d -band 7) }
function And-Rr64 { param([int]$d,[int]$s)
    REX -w 1 -r ($s -shr 3) -b ($d -shr 3); U8 0x21; MODRM 3 ($s -band 7) ($d -band 7) }
function Or-Rr64  { param([int]$d,[int]$s)
    REX -w 1 -r ($s -shr 3) -b ($d -shr 3); U8 0x09; MODRM 3 ($s -band 7) ($d -band 7) }
function Xor-Rr64 { param([int]$d,[int]$s)
    REX -w 1 -r ($s -shr 3) -b ($d -shr 3); U8 0x31; MODRM 3 ($s -band 7) ($d -band 7) }
function Xor-Rr32 { param([int]$d,[int]$s)
    if(($d -ge 8) -or ($s -ge 8)){ REX -r ($s -shr 3) -b ($d -shr 3) }
    U8 0x31; MODRM 3 ($s -band 7) ($d -band 7) }
function Cmp-Rr64 { param([int]$d,[int]$s)   # флаги d - s
    REX -w 1 -r ($s -shr 3) -b ($d -shr 3); U8 0x39; MODRM 3 ($s -band 7) ($d -band 7) }
function Test-Rr64 { param([int]$d,[int]$s)
    REX -w 1 -r ($s -shr 3) -b ($d -shr 3); U8 0x85; MODRM 3 ($s -band 7) ($d -band 7) }
function Imul-Rr64 { param([int]$d,[int]$s)
    REX -w 1 -r ($d -shr 3) -b ($s -shr 3); U8 0x0F,0xAF; MODRM 3 ($d -band 7) ($s -band 7) }
function Idiv-R64 { param([int]$s)
    REX -w 1 -b ($s -shr 3); U8 0xF7; MODRM 3 7 ($s -band 7) }
function Cqo { U8 0x48,0x99 }
function Neg-R64 { param([int]$r) REX -w 1 -b ($r -shr 3); U8 0xF7; MODRM 3 3 ($r -band 7) }
function Not-R64 { param([int]$r) REX -w 1 -b ($r -shr 3); U8 0xF7; MODRM 3 2 ($r -band 7) }
function Inc-R64 { param([int]$r) REX -w 1 -b ($r -shr 3); U8 0xFF; MODRM 3 0 ($r -band 7) }
function Dec-R64 { param([int]$r) REX -w 1 -b ($r -shr 3); U8 0xFF; MODRM 3 1 ($r -band 7) }
function Shl-Ri64 { param([int]$r,[int]$n)   # shl r, imm8
    REX -w 1 -b ($r -shr 3); U8 0xC1; MODRM 3 4 ($r -band 7); I8 $n }
function Shr-Ri64 { param([int]$r,[int]$n)
    REX -w 1 -b ($r -shr 3); U8 0xC1; MODRM 3 5 ($r -band 7); I8 $n }

# ---------- setcc ----------
function Setcc { param([int]$cc) U8 0x0F,(0x90 + $cc); MODRM 3 0 0 }   # setcc al
function Movzx-Rr8 { param([int]$d,[int]$s)  # movzx r32d, r8s
    if(($d -ge 8) -or ($s -ge 8)){ REX -r ($d -shr 3) -b ($s -shr 3) }
    U8 0x0F,0xB6; MODRM 3 ($d -band 7) ($s -band 7) }

# ---------- SSE2: скалярный f64 (биты живут в r64/qword) ----------
function Movq-XmmR { param([int]$x,[int]$r)     # movq xmmX, r/m64
    U8 0x66; REX -w 1 -r ($x -shr 3) -b ($r -shr 3); U8 0x0F,0x6E; MODRM 3 ($x -band 7) ($r -band 7) }
function Movq-RXmm { param([int]$r,[int]$x)     # movq r/m64, xmmX
    U8 0x66; REX -w 1 -r ($x -shr 3) -b ($r -shr 3); U8 0x0F,0x7E; MODRM 3 ($x -band 7) ($r -band 7) }
function Sd2 { param([int]$op,[int]$d,[int]$s)  # f2 0f <op> xmmd, xmms (58 add 5c sub 59 mul 5e div)
    U8 0xF2,0x0F,$op; MODRM 3 ($d -band 7) ($s -band 7) }
function Ucomisd { param([int]$d,[int]$s)       # ucomisd xmmd, xmms -> ZF/PF/CF
    U8 0x66,0x0F,0x2E; MODRM 3 ($d -band 7) ($s -band 7) }
function Cvtsi2sd { param([int]$x,[int]$r)      # cvtsi2sd xmmX, r64
    U8 0xF2; REX -w 1 -r ($x -shr 3) -b ($r -shr 3); U8 0x0F,0x2A; MODRM 3 ($x -band 7) ($r -band 7) }
function Cvttsd2si { param([int]$r,[int]$x)     # cvttsd2si r64, xmmX (truncate)
    U8 0xF2; REX -w 1 -r ($r -shr 3) -b ($x -shr 3); U8 0x0F,0x2C; MODRM 3 ($r -band 7) ($x -band 7) }

# ---------- стек/переходы ----------
function Push-R64 { param([int]$r) if($r -ge 8){ REX -b 1 }; U8 (0x50 + ($r -band 7)) }
function Pop-R64  { param([int]$r) if($r -ge 8){ REX -b 1 }; U8 (0x58 + ($r -band 7)) }
function Ret { U8 0xC3 }
function Nop { U8 0x90 }
function Call-Rel { param([string]$n) U8 0xE8; Rel32 $n }
function Jmp-Rel  { param([string]$n) U8 0xE9; Rel32 $n }
function Jcc-Rel  { param([int]$cc,[string]$n) U8 0x0F,(0x80 + $cc); Rel32 $n }
function Jcc-S    { param([int]$cc,[string]$n) U8 (0x70 + $cc); Rel8 $n }
function Call-Rip { U8 0xFF,0x15 }  # call [rip+disp] — дальше Rip32/I32
function Call-Reg { param([int]$r) U8 0xFF; MODRM 3 2 ($r -band 7) }
function Jmp-Mem { param([int]$base,[int]$idx,[int]$scale)  # jmp [base+idx*scale]
    U8 0xFF; MODRM 0 4 4; SIB $scale $idx $base }

# cc коды: o=0 no=1 b/c=2 ae=3 e/z=4 ne=5 be=6 a=7 s=8 ns=9
#          p=a np=b l=c ge=d le=e g=f
$CC_E=4; $CC_NE=5; $CC_L=12; $CC_GE=13; $CC_LE=14; $CC_G=15; $CC_B=2; $CC_AE=3
