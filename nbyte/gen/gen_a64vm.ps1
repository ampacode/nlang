# gen_a64vm.ps1 — пишет nbyte_a64: ELF64 (aarch64-linux) интерпретатор .nb.
# Порт gen_vm.ps1 (x64/PE/kernel32) на ARM64/ELF/Linux-syscalls.
# Никаких библиотек: только svc — openat/lseek/read/write/close/mmap/exit_group.
# Запуск:  powershell -File gen_a64vm.ps1
#
param([string]$Out = "nbyte_a64",
      [switch]$Debug)                 # трассировка ip + SIGSEGV-дамп

. $PSScriptRoot\a64.ps1

# ================= ELF константы =================
$BASE  = 0x400000       # vaddr загрузки (как $IMG у PE)
$HDRSZ = 0x78           # ehdr(64) + 1 phdr(56)
$TVA   = $BASE + $HDRSZ # виртуальный адрес начала кода

$SYS_openat = 56; $SYS_close = 57; $SYS_lseek = 62
$SYS_read = 63; $SYS_write = 64; $SYS_exit_group = 94

# ================= помощники ВМ-уровня =================
function VmPush { param([int]$r) Str-Pre $r $X19 -8 }
function VmPop  { param([int]$r) Ldr-Post $r $X19 8 }
function VmPeek { param([int]$r) Ldr-Off $r $X19 0 }
function VmStore{ param([int]$r) Str-Off $r $X19 0 }
# svc-заглушка: вместо supervisor call — mvn x0,xzr, т.е. x0=-1.
function SysNr  { param([int]$nr) Movz64 $X8 $nr 0; Mvn 0 31 }
# читает знаковый rel32 из кода: rd=sxtw([x20]); x20+=4
function Rd-Rel32 { param([int]$rd) Ldrw-Post $rd $X20 4; Sxtw $rd $rd }
# стек: ... a b -> b=top. pop b в x10, a остаётся в [x19]
function PopB_PeekA { Ldr-Post $X10 $X19 8; Ldr-Off $X9 $X19 0 }

# ============================================================
#  _start — вход процесса
#  Linux ABI: [sp]=argc, [sp+8]=argv0, [sp+16]=argv1
# ============================================================
L "_start"
    Mov-Label $X23 'filebuf'            # x23 = буфер файла (bss)
    Ldr-Off $X9 $XSP 0                  # argc
    Cmp-Imm $X9 2
    Bcc $CC_LT "fail1"
    Ldr-Off $X1 $XSP 16                 # argv[1]

    # openat(AT_FDCWD, path, O_RDONLY, 0)
    Mov-Imm64 $X0 0xFFFFFFFFFFFFFF9C
    Movz64 $X2 0 0; Movz64 $X3 0 0
    SysNr $SYS_openat
    Cmp-Imm $X0 0
    Bcc $CC_LT "fail2"
    Mov-Reg $X24 $X0                    # x24 = fd

    # size = lseek(fd, 0, SEEK_END)
    Mov-Reg $X0 $X24; Movz64 $X1 0 0; Movz64 $X2 2 0
    SysNr $SYS_lseek
    Mov-Reg $X14 $X0                    # x14 = filesize
    # lseek(fd, 0, SEEK_SET)
    Mov-Reg $X0 $X24; Movz64 $X1 0 0; Movz64 $X2 0 0
    SysNr $SYS_lseek
    # read(fd, filebuf, size)
    Mov-Reg $X0 $X24; Mov-Reg $X1 $X23; Mov-Reg $X2 $X14
    SysNr $SYS_read
    # close(fd)
    Mov-Reg $X0 $X24
    SysNr $SYS_close

    # ============ hex-декодер: текст -> байты на месте ============
    # x9=src, x10=dst, x11=srcend, x12=char, x13=nib/byte, x14=tmp
    Mov-Reg $X9 $X23
    Add-Reg $X11 $X23 $X14              # end = buf+size (x14 ещё жив)
    Mov-Reg $X10 $X23

    function Emit-Hexval { param([string]$s)
        Cmp-Imm $X12 0x30
        Bcc $CC_CC "fail5"              # < '0'
        Cmp-Imm $X12 0x39
        Bcc $CC_LS "hv_dig$s"           # <= '9'
        Movz64 $X14 0x20 0
        Orr-Reg $X12 $X12 $X14          # tolower
        Cmp-Imm $X12 0x61
        Bcc $CC_CC "fail5"
        Cmp-Imm $X12 0x66
        Bcc $CC_HI "fail5"
        Sub-Imm $X12 $X12 0x57          # 'a'->10
        Jmp "hv_ok$s"
        L "hv_dig$s"; Sub-Imm $X12 $X12 0x30
        L "hv_ok$s" }

    L "dc_n1"
        Cmp $X9 $X11
        Bcc $CC_CS "dc_done"
        Ldrb-Post $X12 $X9 1
        Cmp-Imm $X12 0x20
        Bcc $CC_LS "dc_n1"              # пробельный — скип
        Cmp-Imm $X12 0x3B               # ';'
        Bcc $CC_EQ "dc_com1"
        Emit-Hexval "1"
        Mov-Reg $X13 $X12
    L "dc_n2"
        Cmp $X9 $X11
        Bcc $CC_CS "dc_done"
        Ldrb-Post $X12 $X9 1
        Cmp-Imm $X12 0x20
        Bcc $CC_LS "dc_n2"
        Cmp-Imm $X12 0x3B
        Bcc $CC_EQ "dc_com2"
        Emit-Hexval "2"
        Lsl-Imm $X13 $X13 4
        Orr-Reg $X13 $X13 $X12
        Strb-Off $X13 $X10 0
        Add-Imm $X10 $X10 1
        Jmp "dc_n1"
    L "dc_com1"
        Cmp $X9 $X11
        Bcc $CC_CS "dc_done"
        Ldrb-Post $X12 $X9 1
        Cmp-Imm $X12 0x0A
        Bcc $CC_NE "dc_com1"
        Jmp "dc_n1"
    L "dc_com2"
        Cmp $X9 $X11
        Bcc $CC_CS "dc_done"
        Ldrb-Post $X12 $X9 1
        Cmp-Imm $X12 0x0A
        Bcc $CC_NE "dc_com2"
        Jmp "dc_n2"
    L "dc_done"

    # магия 'N','B',0x01,0x00 = u32 0x0001424E
    Ldrw-Off $X9 $X23 0
    Mov-Imm64 $X10 0x1424E
    Cmpw $X9 $X10
    Bcc $CC_NE "fail3"

    Add-Imm $X20 $X23 12                # ip = code base
    Ldrw-Off $X9 $X23 4                 # code_size
    Add-Reg $X21 $X20 $X9               # data base = code + code_size
    Mov-Reg $X22 $X20                   # fp = code base (как r13 у win-стаба)

    Mov-Label $X19 'vstack'
    Mov-Imm64 $X9 0x100000              # imm12 не влезает — через регистр
    Add-Reg $X19 $X19 $X9               # вершина 1MB стека
    Mov-Label $X25 'heap'               # heap bump ptr
    Mov-Label $X16 'dispatch'           # таблица опкодов
    # сентинель на нативном стеке: 'ret' с глубины 0 -> выход,
    # как у win-стаба, где [rsp] = возврат в kernel32
    Mov-Label $X9 'vm_done'
    Str-Pre $X9 $XSP -16
    if($Debug){
        # rt_sigaction(SIGSEGV=11, sigact, NULL, 8): печать последнего ip
        Mov-Label $X1 'sigact'
        Mov-Label $X9 'segv_handler'
        Str-Off $X9 $X1 0               # sa_handler
        Movz64 $X0 11 0
        Movz64 $X2 0 0
        Movz64 $X3 8 0
        SysNr 134
    }
    Jmp "vm_loop"

if($Debug){
    # обработчик: дамп si_addr + весь кольцевой лог ip
    L "segv_handler"
        Ldr-Off $X9 $X1 16              # si_addr (siginfo+0x10)
        Mov-Label $X10 'g_faultaddr'
        Str-Off $X9 $X10 0
        Mov-Label $X1 'g_faultaddr'
        Movz64 $X2 8 0
        Movz64 $X0 2 0
        SysNr $SYS_write
        Mov-Label $X1 'g_ring'          # 16 записей x20
        Movz64 $X2 128 0
        Movz64 $X0 2 0
        SysNr $SYS_write
        Movz64 $X0 99 0
        SysNr $SYS_exit_group
}

# ============================================================
#  выходы с кодом ошибки (x0 = код)
# ============================================================
L "fail1";  Movz64 $X0 1 0;  Jmp "api_exit"
L "fail2";  Movz64 $X0 2 0;  Jmp "api_exit"
L "fail3";  Movz64 $X0 3 0;  Jmp "api_exit"
L "op_bad"; Movz64 $X0 4 0;  Jmp "api_exit"
L "fail5";  Movz64 $X0 5 0;  Jmp "api_exit"
L "fail6";  Movz64 $X0 6 0;  Jmp "api_exit"

# ============================================================
#  цикл диспетчеризации
# ============================================================
L "vm_loop"
    Ldrb-Post $X9 $X20 1                # op = *ip++
    if($Debug){
        # кольцевой лог последних 16 ip: g_ring[g_idx&15] = x20; g_idx++
        Mov-Label $X17 'g_idx'
        Ldr-Off $X11 $X17 0
        And-Reg $X12 $X11 $X11          # (placeholder nop)
        Movz64 $X12 15 0
        And-Reg $X12 $X11 $X12
        Mov-Label $X13 'g_ring'
        Lsl-Imm $X12 $X12 3
        Add-Reg $X13 $X13 $X12
        Str-Off $X20 $X13 0
        Add-Imm $X11 $X11 1
        Str-Off $X11 $X17 0
    }
    Add-Shl $X17 $X16 $X9 3
    Ldr-Off $X17 $X17 0
    Br $X17

# ============================================================
#  обработчики опкодов
# ============================================================
L "op_halt"
    Movz64 $X0 0 0
    Jmp "api_exit"
L "vm_done"                              # сентинельный возврат (ret с глубины 0)
    Movz64 $X0 0 0
    Jmp "api_exit"

# -- 0x01 pushi imm64 --
L "op_pushi"
    Ldr-Off $X9 $X20 0
    Add-Imm $X20 $X20 8
    VmPush $X9
    Jmp "vm_loop"

# -- 0x02 pushb imm8 (знак) --
L "op_pushb"
    Ldrb-Post $X9 $X20 1
    Sxtb $X9 $X9
    VmPush $X9
    Jmp "vm_loop"

# -- 0x03 pushd u32 -> data + off --
L "op_pushd"
    Ldrw-Post $X9 $X20 4
    Add-Reg $X9 $X21 $X9
    VmPush $X9
    Jmp "vm_loop"

# -- 0x04 pop / 0x05 dup / 0x06 swap / 0x07 over --
L "op_pop";  Add-Imm $X19 $X19 8; Jmp "vm_loop"
L "op_dup"
    Ldr-Off $X9 $X19 0
    VmPush $X9
    Jmp "vm_loop"
L "op_swap"
    Ldr-Off $X9 $X19 0
    Ldr-Off $X10 $X19 8
    Str-Off $X10 $X19 0
    Str-Off $X9  $X19 8
    Jmp "vm_loop"
L "op_over"
    Ldr-Off $X9 $X19 8
    VmPush $X9
    Jmp "vm_loop"

# -- бинарные int: b=[x19]->x10, a=[x19+8]->x9, итог в [x19] --
function Emit-BinOp { param([string]$name,[scriptblock]$op)
    L $name
    PopB_PeekA
    & $op
    VmStore $X9
    Jmp "vm_loop" }
Emit-BinOp "op_add" { Add-Reg $X9 $X9 $X10 }
Emit-BinOp "op_sub" { Sub-Reg $X9 $X9 $X10 }
Emit-BinOp "op_mul" { Mul $X9 $X9 $X10 }
L "op_div"
    PopB_PeekA
    Sdiv $X9 $X9 $X10
    VmStore $X9
    Jmp "vm_loop"
L "op_mod"
    PopB_PeekA
    Sdiv $X12 $X9 $X10
    Msub $X9 $X12 $X10 $X9              # a - q*b
    VmStore $X9
    Jmp "vm_loop"
L "op_neg"
    VmPeek $X9; Neg $X9 $X9; VmStore $X9
    Jmp "vm_loop"
Emit-BinOp "op_and" { And-Reg $X9 $X9 $X10 }
Emit-BinOp "op_or"  { Orr-Reg $X9 $X9 $X10 }
Emit-BinOp "op_xor" { Eor-Reg $X9 $X9 $X10 }
L "op_not"
    VmPeek $X9; Mvn $X9 $X9; VmStore $X9
    Jmp "vm_loop"

# -- сравнения: a op b -> 0/1 --
function Emit-CmpOp { param([string]$name,[int]$cc)
    L $name
    PopB_PeekA
    Cmp $X9 $X10
    Cset $X9 $cc
    VmStore $X9
    Jmp "vm_loop" }
Emit-CmpOp "op_eq" $CC_EQ
Emit-CmpOp "op_ne" $CC_NE
Emit-CmpOp "op_lt" $CC_LT
Emit-CmpOp "op_le" $CC_LE
Emit-CmpOp "op_gt" $CC_GT
Emit-CmpOp "op_ge" $CC_GE

# -- 0x20 jmp / 0x21 jz / 0x22 jnz rel32 --
L "op_jmp"
    Rd-Rel32 $X11
    Add-Reg $X20 $X20 $X11
    Jmp "vm_loop"
L "op_jz"
    VmPop $X9
    Rd-Rel32 $X11
    Cbnz $X9 "jz_no"
    Add-Reg $X20 $X20 $X11
L "jz_no"; Jmp "vm_loop"
L "op_jnz"
    VmPop $X9
    Rd-Rel32 $X11
    Cbz $X9 "jnz_no"
    Add-Reg $X20 $X20 $X11
L "jnz_no"; Jmp "vm_loop"

# -- 0x23 call / 0x24 ret — нативный sp --
L "op_call"
    Rd-Rel32 $X11
    Str-Pre $X20 $XSP -16
    Add-Reg $X20 $X20 $X11
    Jmp "vm_loop"
L "op_ret"
    Ldr-Post $X20 $XSP 16
    Jmp "vm_loop"

# -- память --
L "op_ld8"
    VmPeek $X9
    Ldrb-Off $X10 $X9 0
    VmStore $X10
    Jmp "vm_loop"
L "op_ld64"
    VmPeek $X9
    Ldr-Off $X10 $X9 0
    VmStore $X10
    Jmp "vm_loop"
L "op_st8"                            # стек: val addr(top)
    VmPop $X9                           # addr
    VmPop $X10                          # val
    Strb-Off $X10 $X9 0
    Jmp "vm_loop"
L "op_st64"
    VmPop $X9
    VmPop $X10
    Str-Off $X10 $X9 0
    Jmp "vm_loop"
L "op_ld32"
    VmPeek $X9
    Ldrw-Off $X10 $X9 0
    VmStore $X10
    Jmp "vm_loop"
L "op_st32"
    VmPop $X9
    VmPop $X10
    Strw-Off $X10 $X9 0
    Jmp "vm_loop"
L "op_ld16"
    VmPeek $X9
    Ldrh-Off $X10 $X9 0
    VmStore $X10
    Jmp "vm_loop"
L "op_st16"
    VmPop $X9
    VmPop $X10
    Strh-Off $X10 $X9 0
    Jmp "vm_loop"

# -- 0x30 sys u8 --
L "op_sys"
    Ldrb-Post $X9 $X20 1
    Mov-Label $X17 'sys_tab'
    Add-Shl $X17 $X17 $X9 3
    Ldr-Off $X17 $X17 0
    Br $X17

# -- 0x31 shl / 0x32 shr (логич.) --
L "op_shl"
    PopB_PeekA
    Lsl-Reg $X9 $X9 $X10
    VmStore $X9
    Jmp "vm_loop"
L "op_shr"
    PopB_PeekA
    Lsr-Reg $X9 $X9 $X10
    VmStore $X9
    Jmp "vm_loop"

# -- кадр: enter/ldf/stf/leave/lea (fp = x22) --
# enter/leave: fp лежит на НАТИВНОМ стеке (как Push-R64/Pop-R64 у x86),
# чередуясь с ret-адресами call — стек данных не трогаем
L "op_enter"                          # imm: push fp; fp=sp; sp-=imm
    Rd-Rel32 $X11
    Str-Pre $X22 $XSP -16
    Mov-Reg $X22 $X19
    Sub-Reg $X19 $X19 $X11
    Jmp "vm_loop"
L "op_ldf"                            # push [fp+imm]
    Rd-Rel32 $X11
    Ldr-RegOff $X9 $X22 $X11
    VmPush $X9
    Jmp "vm_loop"
L "op_stf"                            # [fp+imm] = pop
    Rd-Rel32 $X11
    VmPop $X9
    Str-RegOff $X9 $X22 $X11
    Jmp "vm_loop"
L "op_leave"                          # sp=fp+imm; fp=pop с нативного стека
    Rd-Rel32 $X11
    Add-Reg $X19 $X22 $X11
    Ldr-Post $X22 $XSP 16
    Jmp "vm_loop"
L "op_lea"                            # push fp+imm
    Rd-Rel32 $X11
    Add-Reg $X9 $X22 $X11
    VmPush $X9
    Jmp "vm_loop"

# -- 0x38 pusha — сырой off кода --
L "op_pusha"
    Rd-Rel32 $X11
    VmPush $X11
    Jmp "vm_loop"

# -- fp64: a,b биты в qword-слотах --
function Emit-Fop { param([string]$name,[scriptblock]$op)
    L $name
    PopB_PeekA
    Fmov-X2D 0 $X9                      # d0 = a
    Fmov-X2D 1 $X10                     # d1 = b
    & $op                               # d0 = d0 op d1
    Fmov-D2X $X9 0
    VmStore $X9
    Jmp "vm_loop" }
Emit-Fop "op_fadd" { FaddD 0 0 1 }
Emit-Fop "op_fsub" { FsubD 0 0 1 }
Emit-Fop "op_fmul" { FmulD 0 0 1 }
Emit-Fop "op_fdiv" { FdivD 0 0 1 }

# fcmp: unordered -> N=0,Z=0,C=1,V=1.
# ordered: feq=EQ fne=NE flt=MI fle=(MI|EQ) fgt=GT fge=GE — все исключают NaN корректно
L "op_feq"
    PopB_PeekA; Fmov-X2D 0 $X9; Fmov-X2D 1 $X10; Fcmp 0 1
    Cset $X9 $CC_EQ
    VmStore $X9; Jmp "vm_loop"
L "op_fne"
    PopB_PeekA; Fmov-X2D 0 $X9; Fmov-X2D 1 $X10; Fcmp 0 1
    Cset $X9 $CC_NE
    VmStore $X9; Jmp "vm_loop"
L "op_flt"
    PopB_PeekA; Fmov-X2D 0 $X9; Fmov-X2D 1 $X10; Fcmp 0 1
    Cset $X9 $CC_MI
    VmStore $X9; Jmp "vm_loop"
L "op_fle"
    PopB_PeekA; Fmov-X2D 0 $X9; Fmov-X2D 1 $X10; Fcmp 0 1
    Cset $X9 $CC_MI
    Cset $X10 $CC_EQ
    Orr-Reg $X9 $X9 $X10
    VmStore $X9; Jmp "vm_loop"
L "op_fgt"
    PopB_PeekA; Fmov-X2D 0 $X9; Fmov-X2D 1 $X10; Fcmp 0 1
    Cset $X9 $CC_GT
    VmStore $X9; Jmp "vm_loop"
L "op_fge"
    PopB_PeekA; Fmov-X2D 0 $X9; Fmov-X2D 1 $X10; Fcmp 0 1
    Cset $X9 $CC_GE
    VmStore $X9; Jmp "vm_loop"
L "op_i2f"
    VmPeek $X9
    Scvtf 0 $X9
    Fmov-D2X $X9 0
    VmStore $X9
    Jmp "vm_loop"
L "op_f2i"
    VmPeek $X9
    Fmov-X2D 0 $X9
    Fcvtzs $X9 0
    VmStore $X9
    Jmp "vm_loop"

# -- 0x40..0x4A hw-опкоды — на хосте ловушка exit(10) --
L "op_hw"; Movz64 $X0 10 0; Jmp "api_exit"

# ============================================================
#  host API (sys N)
# ============================================================
# sys 0: exit(code)
L "sys_exit"
    Ldr-Off $X0 $X19 0                  # код с вершины (не снимаем)
L "api_exit"
    if($Debug){
        Mov-Reg $X14 $X0                # сохранить код выхода
        Mov-Label $X1 'g_ring'          # 16 записей x20
        Movz64 $X2 128 0
        Movz64 $X0 2 0
        SysNr $SYS_write
        Mov-Reg $X0 $X14
    }
    SysNr $SYS_exit_group

# sys 1: print(ptr len)
L "api_print"
    Ldr-Off $X1 $X19 8                  # ptr
    Ldr-Off $X2 $X19 0                  # len
    Movz64 $X0 1 0                      # stdout
    SysNr $SYS_write
    Add-Imm $X19 $X19 16
    Jmp "vm_loop"

# sys 2: pint(val) — знаковое
L "api_pint"
    VmPop $X9
    Movz64 $X14 0 0                     # флаг знака
    Cmp-Imm $X9 0
    Bcc $CC_GE "pn_pos"
    Neg $X9 $X9
    Movz64 $X14 1 0
L "pn_pos"
    Mov-Label $X10 'itobuf_end'
    Movz64 $X12 10 0
L "pn_loop"
    Udiv $X11 $X9 $X12                  # q
    Msub $X13 $X11 $X12 $X9             # rem
    Add-Imm $X13 $X13 48
    Sub-Imm $X10 $X10 1
    Strb-Off $X13 $X10 0
    Mov-Reg $X9 $X11
    Cmp-Imm $X9 0
    Bcc $CC_NE "pn_loop"
    Cbz $X14 "pn_nosign"
    Sub-Imm $X10 $X10 1
    Movz64 $X13 45 0                    # '-'
    Strb-Off $X13 $X10 0
L "pn_nosign"
    Mov-Label $X11 'itobuf_end'
    Sub-Reg $X2 $X11 $X10               # len
    Mov-Reg $X1 $X10                    # ptr
    Movz64 $X0 1 0
    SysNr $SYS_write
    Jmp "vm_loop"

# sys 3: alloc(size) -> ptr  (bump-heap x25, выравн. 16)
L "api_alloc"
    Ldr-Off $X9 $X19 0                  # size
    Add-Imm $X9 $X9 15
    Lsr-Imm $X9 $X9 4
    Lsl-Imm $X9 $X9 4
    Mov-Reg $X10 $X25
    Add-Reg $X25 $X25 $X9
    Str-Off $X10 $X19 0                 # [size] -> [ptr]
    Jmp "vm_loop"

# sys 4: fwrite(path, ptr, len)
L "api_fwrite"
    Ldr-Off $X9  $X19 16                # path
    Ldr-Off $X10 $X19 8                 # ptr
    Ldr-Off $X11 $X19 0                 # len
    Mov-Imm64 $X0 0xFFFFFFFFFFFFFF9C
    Mov-Reg $X1 $X9
    Mov-Imm64 $X2 0x241                 # O_WRONLY|O_CREAT|O_TRUNC
    Mov-Imm64 $X3 420                   # 0644
    SysNr $SYS_openat
    Cmp-Imm $X0 0
    Bcc $CC_LT "fail6"
    Mov-Reg $X14 $X0                    # fd
    Mov-Reg $X1 $X10
    Mov-Reg $X2 $X11
    SysNr $SYS_write
    Mov-Reg $X0 $X14
    SysNr $SYS_close
    Add-Imm $X19 $X19 24
    Jmp "vm_loop"

# sys 5: fread(path) -> ptr size   (heap-bump буфер)
L "api_fread"
    Ldr-Off $X9 $X19 0                  # path
    Mov-Imm64 $X0 0xFFFFFFFFFFFFFF9C
    Mov-Reg $X1 $X9
    Movz64 $X2 0 0; Movz64 $X3 0 0
    SysNr $SYS_openat
    Cmp-Imm $X0 0
    Bcc $CC_LT "fr_fail"
    Mov-Reg $X14 $X0                    # fd
    Mov-Reg $X0 $X14; Movz64 $X1 0 0; Movz64 $X2 2 0
    SysNr $SYS_lseek
    Mov-Reg $X15 $X0                    # size
    Mov-Reg $X0 $X14; Movz64 $X1 0 0; Movz64 $X2 0 0
    SysNr $SYS_lseek
    Mov-Reg $X0 $X14; Mov-Reg $X1 $X25; Mov-Reg $X2 $X15
    SysNr $SYS_read
    Mov-Reg $X0 $X14
    SysNr $SYS_close
    # heap bump: x12 = align16(size); x10 = old x25 = ptr
    Add-Imm $X12 $X15 15
    Lsr-Imm $X12 $X12 4
    Lsl-Imm $X12 $X12 4
    Mov-Reg $X10 $X25
    Add-Reg $X25 $X25 $X12
    # [path] -> [ptr, size]
    Add-Imm $X19 $X19 8                 # pop path
    VmPush $X10                         # ptr
    VmPush $X15                         # size
    Jmp "vm_loop"
L "fr_fail"
    Add-Imm $X19 $X19 8
    Movz64 $X9 0 0
    VmPush $X9
    VmPush $X9
    Jmp "vm_loop"

# sys 6: nsocket(proto,ipBE,port) -> fd  (proto:1=tcp/2=udp; udp connected)
L "api_nsocket"
    Ldr-Off $X9  $X19 16                # proto
    Ldr-Off $X10 $X19 8                 # ip a.b.c.d как u32 (a<<24..)
    Rev32 $X10 $X10                     # -> network byte order
    Ldr-Off $X11 $X19 0                 # port (host)
    Mov-Label $X12 'sockaddr'
    Movz64 $X13 2 0
    Strh-Off $X13 $X12 0                # sin_family = AF_INET
    Rev16 $X11 $X11                     # htons
    Strh-Off $X11 $X12 2                # sin_port
    Strw-Off $X10 $X12 4                # sin_addr
    Str-Off $XZR $X12 8
    Movz64 $X0 2 0; Mov-Reg $X1 $X9; Movz64 $X2 0 0
    SysNr 198                           # socket(AF_INET, proto, 0)
    Cmp-Imm $X0 0
    Bcc $CC_LT "ns_fail"
    Mov-Reg $X14 $X0                    # fd
    Mov-Reg $X0 $X14
    Mov-Label $X1 'sockaddr'
    Movz64 $X2 16 0
    SysNr 203                           # connect(fd, sa, 16)
    Cmp-Imm $X0 0
    Bcc $CC_LT "ns_fail"
    Mov-Label $X3 'tv_rto'              # SO_RCVTIMEO 60s: read() на мёртвом
    Movz64 $X5 60 0                     #   сокете -> -EAGAIN, иначе вечный вис
    Str-Off $X5 $X3 0                   #   после обрыва WiFi (tv_usec=0 из bss)
    Mov-Reg $X0 $X14
    Movz64 $X1 1 0                      # SOL_SOCKET=1
    Movz64 $X2 20 0                     # SO_RCVTIMEO=20
    Movz64 $X4 16 0
    SysNr 208                           # setsockopt(fd,1,20,tv,16)
    Add-Imm $X19 $X19 16                # [proto,ip,port] -> [fd]
    Str-Off $X14 $X19 0
    Jmp "vm_loop"
L "ns_fail"
    Add-Imm $X19 $X19 16
    Str-Off $X0 $X19 0                  # -errno из x0
    Jmp "vm_loop"

# sys 7: nsend(fd,buf,len) -> sent | -errno
L "api_nsend"
    Ldr-Off $X0 $X19 16
    Ldr-Off $X1 $X19 8
    Ldr-Off $X2 $X19 0
    Movz64 $X3 0 0; Movz64 $X4 0 0; Movz64 $X5 0 0
    SysNr 206                           # sendto(fd,buf,len,0,NULL,0)
    Add-Imm $X19 $X19 16
    Str-Off $X0 $X19 0
    Jmp "vm_loop"

# sys 8: nrecv(fd,buf,max) -> got | -errno (0=закрыто)
L "api_nrecv"
    Ldr-Off $X0 $X19 16
    Ldr-Off $X1 $X19 8
    Ldr-Off $X2 $X19 0
    SysNr $SYS_read                     # read(fd,buf,max) — то же для сокета
    Add-Imm $X19 $X19 16
    Str-Off $X0 $X19 0
    Jmp "vm_loop"

# sys 14: nlisten(port,backlog) -> fd | -errno
#   socket+bind(0.0.0.0:port)+listen; SO_REUSEADDR чтобы рестарт сервера
#   не упирался в TIME_WAIT; RCVTIMEO ставится на accepted в naccept.
L "api_nlisten"
    Ldr-Off $X9  $X19 8                 # port (host byte order)
    Ldr-Off $X10 $X19 0                 # backlog
    Mov-Label $X12 'sockaddr'
    Movz64 $X13 2 0
    Strh-Off $X13 $X12 0                # sin_family = AF_INET
    Rev16 $X9 $X9
    Strh-Off $X9 $X12 2                 # sin_port = htons(port)
    Strw-Off $XZR $X12 4                # sin_addr = INADDR_ANY
    Str-Off $XZR $X12 8                 # sin_zero
    Movz64 $X0 2 0; Movz64 $X1 1 0; Movz64 $X2 0 0
    SysNr 198                           # socket(AF_INET, SOCK_STREAM, 0)
    Cmp-Imm $X0 0
    Bcc $CC_LT "nl_fail"
    Mov-Reg $X14 $X0                    # fd
    Mov-Label $X3 'tv_rto'              # optval-буфер (переиспользуем)
    Movz64 $X5 1 0
    Strw-Off $X5 $X3 0                  # int optval = 1
    Mov-Reg $X0 $X14
    Movz64 $X1 1 0                      # SOL_SOCKET
    Movz64 $X2 2 0                      # SO_REUSEADDR
    Movz64 $X4 4 0
    SysNr 208                           # setsockopt(fd,1,2,opt,4)
    Mov-Reg $X0 $X14
    Mov-Label $X1 'sockaddr'
    Movz64 $X2 16 0
    SysNr 200                           # bind(fd, sa, 16)
    Cmp-Imm $X0 0
    Bcc $CC_LT "nl_fail"
    Mov-Reg $X0 $X14
    Mov-Reg $X1 $X10
    SysNr 201                           # listen(fd, backlog)
    Cmp-Imm $X0 0
    Bcc $CC_LT "nl_fail"
    Add-Imm $X19 $X19 8                 # [port,backlog] -> [fd]
    Str-Off $X14 $X19 0
    Jmp "vm_loop"
L "nl_fail"
    Add-Imm $X19 $X19 8
    Str-Off $X0 $X19 0                  # -errno
    Jmp "vm_loop"

# sys 15: naccept(listenfd) -> connfd | -errno
#   блокирующий accept; на принятом сокете — SO_RCVTIMEO 60s как у nsocket
L "api_naccept"
    Ldr-Off $X0 $X19 0                  # listen fd
    Movz64 $X1 0 0
    Movz64 $X2 0 0
    SysNr 202                           # accept(fd, NULL, NULL)
    Cmp-Imm $X0 0
    Bcc $CC_LT "na_fail"
    Mov-Reg $X14 $X0
    Mov-Label $X3 'tv_rto'              # SO_RCVTIMEO 60s: read() на мёртвом
    Movz64 $X5 60 0                     #   сокете -> -EAGAIN, иначе вечный вис
    Str-Off $X5 $X3 0
    Mov-Reg $X0 $X14
    Movz64 $X1 1 0                      # SOL_SOCKET
    Movz64 $X2 20 0                     # SO_RCVTIMEO
    Movz64 $X4 16 0
    SysNr 208                           # setsockopt(fd,1,20,tv,16)
    Str-Off $X14 $X19 0
    Jmp "vm_loop"
L "na_fail"
    Str-Off $X0 $X19 0                  # -errno
    Jmp "vm_loop"

# sys 12: ntime() -> ms (CLOCK_MONOTONIC)
L "api_ntime"
    Movz64 $X0 1 0                      # CLOCK_MONOTONIC
    Mov-Label $X1 'tspec'
    SysNr 113                           # clock_gettime
    Mov-Label $X10 'tspec'
    Ldr-Off $X11 $X10 0                 # sec
    Ldr-Off $X12 $X10 8                 # nsec
    Mov-Imm64 $X13 1000
    Mul $X11 $X11 $X13
    Mov-Imm64 $X13 1000000
    Udiv $X12 $X12 $X13
    Add-Reg $X11 $X11 $X12
    VmPush $X11                         # -> push result
    Jmp "vm_loop"

# sys 13: fappend(path, ptr, len)
L "api_fappend"
    Ldr-Off $X9  $X19 16                # path
    Ldr-Off $X10 $X19 8                 # ptr
    Ldr-Off $X11 $X19 0                 # len
    Mov-Imm64 $X0 0xFFFFFFFFFFFFFF9C
    Mov-Reg $X1 $X9
    Mov-Imm64 $X2 0x441                 # O_WRONLY|O_CREAT|O_APPEND
    Mov-Imm64 $X3 420                   # 0644
    SysNr $SYS_openat
    Cmp-Imm $X0 0
    Bcc $CC_LT "fail6"
    Mov-Reg $X14 $X0
    Mov-Reg $X1 $X10
    Mov-Reg $X2 $X11
    SysNr $SYS_write
    Mov-Reg $X0 $X14
    SysNr $SYS_close
    Add-Imm $X19 $X19 24
    Jmp "vm_loop"
# sys 10: nexec(cmdptr) -> exitcode  (blocking: fork+execve+wait4)
L "api_nexec"
    if($Debug){                         # 'N' вход в api_nexec
        Movz64 $X9 0x4E 0; Str-Pre $X9 $XSP -16
        Movz64 $X0 2 0; Mov-Reg $X1 $XSP; Movz64 $X2 1 0
        SysNr $SYS_write; Add-Imm $XSP $XSP 16 }
    Ldr-Off $X9 $X19 0                  # cmd asciiz
    Mov-Label $X10 'exec_argv'
    Mov-Label $X11 'str_sh'
    Str-Off $X11 $X10 0
    Mov-Label $X11 'str_dashc'
    Str-Off $X11 $X10 8
    Str-Off $X9 $X10 16
    Str-Off $XZR $X10 24
    Movz64 $X0 17 0                     # SIGCHLD
    Movz64 $X1 0 0
    Movz64 $X2 0 0
    Movz64 $X3 0 0
    Movz64 $X4 0 0
    SysNr 220                           # clone ~ fork
    Cmp-Imm $X0 0
    Bcc $CC_EQ "nexec_child"
    if($Debug){                         # 'P' parent marker
        Movz64 $X9 0x50 0; Str-Pre $X9 $XSP -16
        Movz64 $X0 2 0; Mov-Reg $X1 $XSP; Movz64 $X2 1 0
        SysNr $SYS_write; Add-Imm $XSP $XSP 16 }
    Mov-Label $X1 'exec_status'
    Movz64 $X2 0 0
    Movz64 $X3 0 0
    SysNr 260                           # wait4(pid=x0)
    if($Debug){                         # 'W' wait4 done
        Movz64 $X9 0x57 0; Str-Pre $X9 $XSP -16
        Movz64 $X0 2 0; Mov-Reg $X1 $XSP; Movz64 $X2 1 0
        SysNr $SYS_write; Add-Imm $XSP $XSP 16 }
    Mov-Label $X10 'exec_status'
    Ldr-Off $X11 $X10 0
    Lsr-Imm $X11 $X11 8
    Movz64 $X12 255 0
    And-Reg $X11 $X11 $X12
    Str-Off $X11 $X19 0                 # exitcode -> [top]
    Jmp "vm_loop"
L "nexec_child"
    if($Debug){                         # 'K' child marker
        Movz64 $X9 0x4B 0; Str-Pre $X9 $XSP -16
        Movz64 $X0 2 0; Mov-Reg $X1 $XSP; Movz64 $X2 1 0
        SysNr $SYS_write; Add-Imm $XSP $XSP 16 }
    Mov-Label $X0 'str_sh'
    Mov-Label $X1 'exec_argv'
    Movz64 $X2 0 0
    SysNr 221                           # execve
    if($Debug){                         # 'E' execve failed + errno
        Neg $X9 $X0; Str-Pre $X9 $XSP -16
        Movz64 $X0 2 0; Mov-Reg $X1 $XSP; Movz64 $X2 1 0
        SysNr $SYS_write; Add-Imm $XSP $XSP 16 }
    Neg $X0 $X0                         # errno (положит.) -> exit code
    SysNr $SYS_exit_group

# sys 11: nsleep(ms)
L "api_nsleep"
    Ldr-Off $X9 $X19 0                  # ms
    Movz64 $X12 1000 0
    Udiv $X10 $X9 $X12                  # sec
    Msub $X11 $X10 $X12 $X9             # rem ms
    Mov-Label $X13 'tspec'
    Str-Off $X10 $X13 0
    Mov-Imm64 $X14 1000000
    Mul $X11 $X11 $X14
    Str-Off $X11 $X13 8
    Mov-Reg $X0 $X13
    Movz64 $X1 0 0
    SysNr 101                           # nanosleep
    Add-Imm $X19 $X19 8
    Jmp "vm_loop"

# строки для exec
L "str_sh"
B (0x2F,0x73,0x79,0x73,0x74,0x65,0x6D,0x2F,0x62,0x69,0x6E,0x2F,0x73,0x68,0x00)
L "str_dashc"
B (0x2D,0x63,0x00)
while((Pos) -band 3){ B 0 }
# sys 9: nclose(fd) -> 0|-errno
L "api_nclose"
    Ldr-Off $X0 $X19 0
    SysNr $SYS_close
    Str-Off $X0 $X19 0
    Jmp "vm_loop"

# ============================================================
#  таблицы
# ============================================================
$OPS = @{
    0x00='op_halt';  0x01='op_pushi'; 0x02='op_pushb'; 0x03='op_pushd'
    0x04='op_pop';   0x05='op_dup';   0x06='op_swap';  0x07='op_over'
    0x10='op_add';   0x11='op_sub';   0x12='op_mul';   0x13='op_div'
    0x14='op_mod';   0x15='op_neg';   0x16='op_and';   0x17='op_or'
    0x18='op_xor';   0x19='op_not'
    0x1A='op_eq';    0x1B='op_ne';    0x1C='op_lt';    0x1D='op_le'
    0x1E='op_gt';    0x1F='op_ge'
    0x20='op_jmp';   0x21='op_jz';    0x22='op_jnz'
    0x23='op_call';  0x24='op_ret'
    0x28='op_ld8';   0x29='op_ld64';  0x2A='op_st8';   0x2B='op_st64'
    0x2C='op_ld32';  0x2D='op_st32';  0x2E='op_ld16';  0x2F='op_st16'
    0x30='op_sys';   0x31='op_shl';   0x32='op_shr'
    0x33='op_enter'; 0x34='op_ldf';   0x35='op_stf';  0x36='op_leave'
    0x37='op_lea';   0x38='op_pusha'
    0x40='op_hw';    0x41='op_hw';    0x42='op_hw';    0x43='op_hw'
    0x44='op_hw';    0x45='op_hw';    0x46='op_hw'
    0x47='op_hw';    0x48='op_hw';    0x49='op_hw';    0x4A='op_hw'
    0x50='op_fadd';  0x51='op_fsub';  0x52='op_fmul';  0x53='op_fdiv'
    0x54='op_feq';   0x55='op_fne';   0x56='op_flt';   0x57='op_fle'
    0x58='op_fgt';   0x59='op_fge';   0x5A='op_i2f';   0x5B='op_f2i'
}
while((Pos) -band 7){ B 0 }
L "dispatch"
foreach($i in 0..255){
    if($OPS.ContainsKey($i)){ Abs64 $OPS[$i] } else { Abs64 'op_bad' }
}
L "sys_tab"
foreach($i in 0..15){
    switch($i){
        0 { Abs64 'sys_exit' }
        1 { Abs64 'api_print' }
        2 { Abs64 'api_pint' }
        3 { Abs64 'api_alloc' }
        4 { Abs64 'api_fwrite' }
        5 { Abs64 'api_fread' }
        6 { Abs64 'api_nsocket' }
        7 { Abs64 'api_nsend' }
        8 { Abs64 'api_nrecv' }
        9 { Abs64 'api_nclose' }
        10 { Abs64 'api_nexec' }
        11 { Abs64 'api_nsleep' }
        12 { Abs64 'api_ntime' }
        13 { Abs64 'api_fappend' }
        14 { Abs64 'api_nlisten' }
        15 { Abs64 'api_naccept' }
        default { Abs64 'op_bad' }
    }
}

# ============================================================
#  bss (memsz > filesz — нулевая память ядра)
# ============================================================
Bss-Label 'filebuf'    (16 * 1024 * 1024)
Bss-Label 'vstack'     0x100000
Bss-Label 'itobuf'     32
Bss-Label 'itobuf_end' 0
Bss-Label 'sockaddr'   16
Bss-Label 'exec_argv'  32
Bss-Label 'exec_status' 8
Bss-Label 'tspec'      16              # sockaddr_in для nsocket
Bss-Label 'tv_rto'     16              # timeval SO_RCVTIMEO {30,0}
Bss-Label 'g_lastip'   8               # debug: последний ip ВМ
Bss-Label 'g_faultaddr' 8              # debug: адрес ошибки
Bss-Label 'g_idx'      8               # debug: счётчик кольца
Bss-Label 'g_ring'     128             # debug: последние 16 ip
Bss-Label 'sigact'     32              # struct sigaction
Bss-Label 'heap'       (336 * 1024 * 1024)

# ============================================================
#  резолв + сборка ELF
# ============================================================
Resolve-Code -text_vaddr $TVA
$CODE = $script:C.ToArray()

$filesz = $HDRSZ + $CODE.Count
$memsz  = $filesz + $script:BSS_TOTAL
$entry  = $TVA                        # _start — первый байт кода

$elf = [System.Collections.Generic.List[byte]]::new()
function EB { param([int[]]$v) foreach($x in $v){ $elf.Add([byte]($x -band 0xFF)) } }
function E16 { param([int64]$v) for($i=0;$i -lt 2;$i++){ EB ([int64]$v -shr (8*$i)) } }
function E32 { param([int64]$v) for($i=0;$i -lt 4;$i++){ EB ([int64]$v -shr (8*$i)) } }
function E64 { param([int64]$v) for($i=0;$i -lt 8;$i++){ EB ([int64]$v -shr (8*$i)) } }

# e_ident
EB 0x7F,0x45,0x4C,0x46                # \x7fELF
EB 2,1,1,0                            # 64-bit, LE, ver1, sysv
EB (@(0) * 8)
E16 2                                 # ET_EXEC
E16 0xB7                              # EM_AARCH64
E32 1                                 # version
E64 $entry
E64 64                                # e_phoff
E64 0                                 # e_shoff
E32 0                                 # e_flags
E16 64                                # e_ehsize
E16 56                                # e_phentsize
E16 1                                 # e_phnum
E16 0; E16 0; E16 0                   # shentsize, shnum, shstrndx

# program header PT_LOAD
E32 1                                 # PT_LOAD
E32 7                                 # PF_R|W|X
E64 0                                 # p_offset
E64 $BASE                             # p_vaddr
E64 $BASE                             # p_paddr
E64 $filesz
E64 $memsz
E64 0x1000                            # p_align

while($elf.Count -lt $HDRSZ){ EB 0 }
foreach($b in $CODE){ $elf.Add($b) }

[System.IO.File]::WriteAllBytes("$PSScriptRoot\..\$Out", $elf.ToArray())
Write-Output ("nbyte_a64: " + $elf.Count + " байт, код=" + $CODE.Count + ", bss=" + $script:BSS_TOTAL)

