#!/usr/bin/env bash
# gen_a64vm.sh — пишет nbyte_a64: ELF64 (aarch64-linux) интерпретатор .nb.
# Порт gen_a64vm.ps1 1:1 (рецепт GEN-BASH.md).
# Никаких библиотек: только svc — openat/lseek/read/write/close/exit_group.
# Запуск:  bash gen_a64vm.sh [Out] [debug]
set -e
cd "$(dirname "$0")"

OUT="${1:-nbyte_a64}"
DEBUG=""
if [ "${2:-}" = "debug" ] || [ "${2:-}" = "-Debug" ]; then DEBUG=1; fi

. ./a64.sh

# ================= ELF константы =================
BASE=0x400000
HDRSZ=0x78
TVA=$((BASE + HDRSZ))

SYS_openat=56; SYS_close=57; SYS_lseek=62
SYS_read=63; SYS_write=64; SYS_exit_group=94

# ================= помощники ВМ-уровня =================
VmPush()  { Str_Pre "$1" $X19 -8; }
VmPop()   { Ldr_Post "$1" $X19 8; }
VmPeek()  { Ldr_Off "$1" $X19 0; }
VmStore() { Str_Off "$1" $X19 0; }
# CUT_CABLE=1 — svc-заглушка (mvn x0,xzr -> x0=-1 вместо svc).
SysNr()  { Movz64 $X8 "$1" 0
    if [ -n "${CUT_CABLE:-}" ]; then Mvn 0 31; else Svc; fi; }
Rd_Rel32() { Ldrw_Post "$1" $X20 4; Sxtw "$1" "$1"; }
PopB_PeekA() { Ldr_Post $X10 $X19 8; Ldr_Off $X9 $X19 0; }

# ============================================================
#  _start — вход процесса
# ============================================================
L "_start"
    Mov_Label $X23 'filebuf'            # x23 = буфер файла (bss)
    Ldr_Off $X9 $XSP 0                  # argc
    Cmp_Imm $X9 2
    Bcc $CC_LT "fail1"
    Ldr_Off $X1 $XSP 16                 # argv[1]

    # openat(AT_FDCWD, path, O_RDONLY, 0)
    Mov_Imm64 $X0 0xFFFFFFFFFFFFFF9C
    Movz64 $X2 0 0; Movz64 $X3 0 0
    SysNr $SYS_openat
    Cmp_Imm $X0 0
    Bcc $CC_LT "fail2"
    Mov_Reg $X24 $X0                    # x24 = fd

    # size = lseek(fd, 0, SEEK_END)
    Mov_Reg $X0 $X24; Movz64 $X1 0 0; Movz64 $X2 2 0
    SysNr $SYS_lseek
    Mov_Reg $X14 $X0                    # x14 = filesize
    # lseek(fd, 0, SEEK_SET)
    Mov_Reg $X0 $X24; Movz64 $X1 0 0; Movz64 $X2 0 0
    SysNr $SYS_lseek
    # read(fd, filebuf, size)
    Mov_Reg $X0 $X24; Mov_Reg $X1 $X23; Mov_Reg $X2 $X14
    SysNr $SYS_read
    # close(fd)
    Mov_Reg $X0 $X24
    SysNr $SYS_close

    # ============ hex-декодер ============
    Mov_Reg $X9 $X23
    Add_Reg $X11 $X23 $X14              # end = buf+size
    Mov_Reg $X10 $X23

L "dc_n1"
    Cmp $X9 $X11
    Bcc $CC_CS "dc_done"
    Ldrb_Post $X12 $X9 1
    Cmp_Imm $X12 0x20
    Bcc $CC_LS "dc_n1"
    Cmp_Imm $X12 0x3B
    Bcc $CC_EQ "dc_com1"
    # Emit-Hexval "1"
    Cmp_Imm $X12 0x30
    Bcc $CC_CC "fail5"
    Cmp_Imm $X12 0x39
    Bcc $CC_LS "hv_dig1"
    Movz64 $X14 0x20 0
    Orr_Reg $X12 $X12 $X14
    Cmp_Imm $X12 0x61
    Bcc $CC_CC "fail5"
    Cmp_Imm $X12 0x66
    Bcc $CC_HI "fail5"
    Sub_Imm $X12 $X12 0x57
    Jmp "hv_ok1"
L "hv_dig1"; Sub_Imm $X12 $X12 0x30
L "hv_ok1"
    Mov_Reg $X13 $X12
L "dc_n2"
    Cmp $X9 $X11
    Bcc $CC_CS "dc_done"
    Ldrb_Post $X12 $X9 1
    Cmp_Imm $X12 0x20
    Bcc $CC_LS "dc_n2"
    Cmp_Imm $X12 0x3B
    Bcc $CC_EQ "dc_com2"
    # Emit-Hexval "2"
    Cmp_Imm $X12 0x30
    Bcc $CC_CC "fail5"
    Cmp_Imm $X12 0x39
    Bcc $CC_LS "hv_dig2"
    Movz64 $X14 0x20 0
    Orr_Reg $X12 $X12 $X14
    Cmp_Imm $X12 0x61
    Bcc $CC_CC "fail5"
    Cmp_Imm $X12 0x66
    Bcc $CC_HI "fail5"
    Sub_Imm $X12 $X12 0x57
    Jmp "hv_ok2"
L "hv_dig2"; Sub_Imm $X12 $X12 0x30
L "hv_ok2"
    Lsl_Imm $X13 $X13 4
    Orr_Reg $X13 $X13 $X12
    Strb_Off $X13 $X10 0
    Add_Imm $X10 $X10 1
    Jmp "dc_n1"
L "dc_com1"
    Cmp $X9 $X11
    Bcc $CC_CS "dc_done"
    Ldrb_Post $X12 $X9 1
    Cmp_Imm $X12 0x0A
    Bcc $CC_NE "dc_com1"
    Jmp "dc_n1"
L "dc_com2"
    Cmp $X9 $X11
    Bcc $CC_CS "dc_done"
    Ldrb_Post $X12 $X9 1
    Cmp_Imm $X12 0x0A
    Bcc $CC_NE "dc_com2"
    Jmp "dc_n2"
L "dc_done"

    # магия 'N','B',0x01,0x00 = u32 0x0001424E
    Ldrw_Off $X9 $X23 0
    Mov_Imm64 $X10 0x1424E
    Cmpw $X9 $X10
    Bcc $CC_NE "fail3"

    Add_Imm $X20 $X23 12                # ip = code base
    Ldrw_Off $X9 $X23 4                 # code_size
    Add_Reg $X21 $X20 $X9               # data base = code + code_size
    Mov_Reg $X22 $X20                   # fp = code base

    Mov_Label $X19 'vstack'
    Mov_Imm64 $X9 0x100000
    Add_Reg $X19 $X19 $X9               # вершина 1MB стека
    Mov_Label $X25 'heap'
    # fd0 (stdin) -> O_NONBLOCK: тапы/события из оболочки не блокируют цикл.
    # fcntl(0, F_SETFL=4, O_NONBLOCK=2048)
    Movz64 $X0 0 0; Movz64 $X1 4 0; Movz64 $X2 0x800 0
    SysNr 25

    Mov_Label $X16 'dispatch'
    Mov_Label $X9 'vm_done'
    Str_Pre $X9 $XSP -16
    if [ -n "$DEBUG" ]; then
        Mov_Label $X1 'sigact'
        Mov_Label $X9 'segv_handler'
        Str_Off $X9 $X1 0
        Movz64 $X0 11 0
        Movz64 $X2 0 0
        Movz64 $X3 8 0
        SysNr 134
    fi
    Jmp "vm_loop"

if [ -n "$DEBUG" ]; then
    L "segv_handler"
        Ldr_Off $X9 $X1 16
        Mov_Label $X10 'g_faultaddr'
        Str_Off $X9 $X10 0
        Mov_Label $X1 'g_faultaddr'
        Movz64 $X2 8 0
        Movz64 $X0 2 0
        SysNr $SYS_write
        Mov_Label $X1 'g_ring'
        Movz64 $X2 128 0
        Movz64 $X0 2 0
        SysNr $SYS_write
        Movz64 $X0 99 0
        SysNr $SYS_exit_group
fi

# ============================================================
#  выходы с кодом ошибки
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
    Ldrb_Post $X9 $X20 1
    if [ -n "$DEBUG" ]; then
        Mov_Label $X17 'g_idx'
        Ldr_Off $X11 $X17 0
        And_Reg $X12 $X11 $X11
        Movz64 $X12 15 0
        And_Reg $X12 $X11 $X12
        Mov_Label $X13 'g_ring'
        Lsl_Imm $X12 $X12 3
        Add_Reg $X13 $X13 $X12
        Str_Off $X20 $X13 0
        Add_Imm $X11 $X11 1
        Str_Off $X11 $X17 0
    fi
    Add_Shl $X17 $X16 $X9 3
    Ldr_Off $X17 $X17 0
    Br $X17

# ============================================================
#  обработчики опкодов
# ============================================================
L "op_halt"
    Movz64 $X0 0 0
    Jmp "api_exit"
L "vm_done"
    Movz64 $X0 0 0
    Jmp "api_exit"

# -- 0x01 pushi imm64 --
L "op_pushi"
    Ldr_Off $X9 $X20 0
    Add_Imm $X20 $X20 8
    VmPush $X9
    Jmp "vm_loop"

# -- 0x02 pushb imm8 --
L "op_pushb"
    Ldrb_Post $X9 $X20 1
    Sxtb $X9 $X9
    VmPush $X9
    Jmp "vm_loop"

# -- 0x03 pushd u32 -> data + off --
L "op_pushd"
    Ldrw_Post $X9 $X20 4
    Add_Reg $X9 $X21 $X9
    VmPush $X9
    Jmp "vm_loop"

# -- pop/dup/swap/over --
L "op_pop";  Add_Imm $X19 $X19 8; Jmp "vm_loop"
L "op_dup"
    Ldr_Off $X9 $X19 0
    VmPush $X9
    Jmp "vm_loop"
L "op_swap"
    Ldr_Off $X9 $X19 0
    Ldr_Off $X10 $X19 8
    Str_Off $X10 $X19 0
    Str_Off $X9  $X19 8
    Jmp "vm_loop"
L "op_over"
    Ldr_Off $X9 $X19 8
    VmPush $X9
    Jmp "vm_loop"

# -- бинарные int --
L "op_add";    PopB_PeekA; Add_Reg $X9 $X9 $X10; VmStore $X9; Jmp "vm_loop"
L "op_sub";    PopB_PeekA; Sub_Reg $X9 $X9 $X10; VmStore $X9; Jmp "vm_loop"
L "op_mul";    PopB_PeekA; Mul $X9 $X9 $X10;     VmStore $X9; Jmp "vm_loop"
L "op_div"
    PopB_PeekA
    Sdiv $X9 $X9 $X10
    VmStore $X9
    Jmp "vm_loop"
L "op_mod"
    PopB_PeekA
    Sdiv $X12 $X9 $X10
    Msub $X9 $X12 $X10 $X9
    VmStore $X9
    Jmp "vm_loop"
L "op_neg"
    VmPeek $X9; Neg $X9 $X9; VmStore $X9
    Jmp "vm_loop"
L "op_and";    PopB_PeekA; And_Reg $X9 $X9 $X10; VmStore $X9; Jmp "vm_loop"
L "op_or";     PopB_PeekA; Orr_Reg $X9 $X9 $X10; VmStore $X9; Jmp "vm_loop"
L "op_xor";    PopB_PeekA; Eor_Reg $X9 $X9 $X10; VmStore $X9; Jmp "vm_loop"
L "op_not"
    VmPeek $X9; Mvn $X9 $X9; VmStore $X9
    Jmp "vm_loop"

# -- сравнения --
L "op_eq";     PopB_PeekA; Cmp $X9 $X10; Cset $X9 $CC_EQ; VmStore $X9; Jmp "vm_loop"
L "op_ne";     PopB_PeekA; Cmp $X9 $X10; Cset $X9 $CC_NE; VmStore $X9; Jmp "vm_loop"
L "op_lt";     PopB_PeekA; Cmp $X9 $X10; Cset $X9 $CC_LT; VmStore $X9; Jmp "vm_loop"
L "op_le";     PopB_PeekA; Cmp $X9 $X10; Cset $X9 $CC_LE; VmStore $X9; Jmp "vm_loop"
L "op_gt";     PopB_PeekA; Cmp $X9 $X10; Cset $X9 $CC_GT; VmStore $X9; Jmp "vm_loop"
L "op_ge";     PopB_PeekA; Cmp $X9 $X10; Cset $X9 $CC_GE; VmStore $X9; Jmp "vm_loop"

# -- jmp/jz/jnz rel32 --
L "op_jmp"
    Rd_Rel32 $X11
    Add_Reg $X20 $X20 $X11
    Jmp "vm_loop"
L "op_jz"
    VmPop $X9
    Rd_Rel32 $X11
    Cbnz $X9 "jz_no"
    Add_Reg $X20 $X20 $X11
L "jz_no"; Jmp "vm_loop"
L "op_jnz"
    VmPop $X9
    Rd_Rel32 $X11
    Cbz $X9 "jnz_no"
    Add_Reg $X20 $X20 $X11
L "jnz_no"; Jmp "vm_loop"

# -- call/ret — нативный sp --
L "op_call"
    Rd_Rel32 $X11
    Str_Pre $X20 $XSP -16
    Add_Reg $X20 $X20 $X11
    Jmp "vm_loop"
L "op_ret"
    Ldr_Post $X20 $XSP 16
    Jmp "vm_loop"

# -- память --
L "op_ld8"
    VmPeek $X9
    Ldrb_Off $X10 $X9 0
    VmStore $X10
    Jmp "vm_loop"
L "op_ld64"
    VmPeek $X9
    Ldr_Off $X10 $X9 0
    VmStore $X10
    Jmp "vm_loop"
L "op_st8"
    VmPop $X9
    VmPop $X10
    Strb_Off $X10 $X9 0
    Jmp "vm_loop"
L "op_st64"
    VmPop $X9
    VmPop $X10
    Str_Off $X10 $X9 0
    Jmp "vm_loop"
L "op_ld32"
    VmPeek $X9
    Ldrw_Off $X10 $X9 0
    VmStore $X10
    Jmp "vm_loop"
L "op_st32"
    VmPop $X9
    VmPop $X10
    Strw_Off $X10 $X9 0
    Jmp "vm_loop"
L "op_ld16"
    VmPeek $X9
    Ldrh_Off $X10 $X9 0
    VmStore $X10
    Jmp "vm_loop"
L "op_st16"
    VmPop $X9
    VmPop $X10
    Strh_Off $X10 $X9 0
    Jmp "vm_loop"

# -- 0x30 sys u8 --
L "op_sys"
    Ldrb_Post $X9 $X20 1
    Mov_Label $X17 'sys_tab'
    Add_Shl $X17 $X17 $X9 3
    Ldr_Off $X17 $X17 0
    Br $X17

# -- shl/shr --
L "op_shl"
    PopB_PeekA
    Lsl_Reg $X9 $X9 $X10
    VmStore $X9
    Jmp "vm_loop"
L "op_shr"
    PopB_PeekA
    Lsr_Reg $X9 $X9 $X10
    VmStore $X9
    Jmp "vm_loop"

# -- кадр: enter/ldf/stf/leave/lea (fp = x22) --
L "op_enter"
    Rd_Rel32 $X11
    Str_Pre $X22 $XSP -16
    Mov_Reg $X22 $X19
    Sub_Reg $X19 $X19 $X11
    Jmp "vm_loop"
L "op_ldf"
    Rd_Rel32 $X11
    Ldr_RegOff $X9 $X22 $X11
    VmPush $X9
    Jmp "vm_loop"
L "op_stf"
    Rd_Rel32 $X11
    VmPop $X9
    Str_RegOff $X9 $X22 $X11
    Jmp "vm_loop"
L "op_leave"
    Rd_Rel32 $X11
    Add_Reg $X19 $X22 $X11
    Ldr_Post $X22 $XSP 16
    Jmp "vm_loop"
L "op_lea"
    Rd_Rel32 $X11
    Add_Reg $X9 $X22 $X11
    VmPush $X9
    Jmp "vm_loop"

# -- 0x38 pusha --
L "op_pusha"
    Rd_Rel32 $X11
    VmPush $X11
    Jmp "vm_loop"

# -- fp64 --
L "op_fadd";   PopB_PeekA; Fmov_X2D 0 $X9; Fmov_X2D 1 $X10; FaddD 0 0 1; Fmov_D2X $X9 0; VmStore $X9; Jmp "vm_loop"
L "op_fsub";   PopB_PeekA; Fmov_X2D 0 $X9; Fmov_X2D 1 $X10; FsubD 0 0 1; Fmov_D2X $X9 0; VmStore $X9; Jmp "vm_loop"
L "op_fmul";   PopB_PeekA; Fmov_X2D 0 $X9; Fmov_X2D 1 $X10; FmulD 0 0 1; Fmov_D2X $X9 0; VmStore $X9; Jmp "vm_loop"
L "op_fdiv";   PopB_PeekA; Fmov_X2D 0 $X9; Fmov_X2D 1 $X10; FdivD 0 0 1; Fmov_D2X $X9 0; VmStore $X9; Jmp "vm_loop"
L "op_feq"
    PopB_PeekA; Fmov_X2D 0 $X9; Fmov_X2D 1 $X10; Fcmp 0 1
    Cset $X9 $CC_EQ
    VmStore $X9; Jmp "vm_loop"
L "op_fne"
    PopB_PeekA; Fmov_X2D 0 $X9; Fmov_X2D 1 $X10; Fcmp 0 1
    Cset $X9 $CC_NE
    VmStore $X9; Jmp "vm_loop"
L "op_flt"
    PopB_PeekA; Fmov_X2D 0 $X9; Fmov_X2D 1 $X10; Fcmp 0 1
    Cset $X9 $CC_MI
    VmStore $X9; Jmp "vm_loop"
L "op_fle"
    PopB_PeekA; Fmov_X2D 0 $X9; Fmov_X2D 1 $X10; Fcmp 0 1
    Cset $X9 $CC_MI
    Cset $X10 $CC_EQ
    Orr_Reg $X9 $X9 $X10
    VmStore $X9; Jmp "vm_loop"
L "op_fgt"
    PopB_PeekA; Fmov_X2D 0 $X9; Fmov_X2D 1 $X10; Fcmp 0 1
    Cset $X9 $CC_GT
    VmStore $X9; Jmp "vm_loop"
L "op_fge"
    PopB_PeekA; Fmov_X2D 0 $X9; Fmov_X2D 1 $X10; Fcmp 0 1
    Cset $X9 $CC_GE
    VmStore $X9; Jmp "vm_loop"
L "op_i2f"
    VmPeek $X9
    Scvtf 0 $X9
    Fmov_D2X $X9 0
    VmStore $X9
    Jmp "vm_loop"
L "op_f2i"
    VmPeek $X9
    Fmov_X2D 0 $X9
    Fcvtzs $X9 0
    VmStore $X9
    Jmp "vm_loop"

# -- hw-опкоды — ловушка exit(10) --
L "op_hw"; Movz64 $X0 10 0; Jmp "api_exit"

# ============================================================
#  host API (sys N)
# ============================================================
# sys 0: exit(code)
L "sys_exit"
    Ldr_Off $X0 $X19 0
L "api_exit"
    if [ -n "$DEBUG" ]; then
        Mov_Reg $X14 $X0
        Mov_Label $X1 'g_ring'
        Movz64 $X2 128 0
        Movz64 $X0 2 0
        SysNr $SYS_write
        Mov_Reg $X0 $X14
    fi
    SysNr $SYS_exit_group

# sys 1: print(ptr len)
L "api_print"
    Ldr_Off $X1 $X19 8
    Ldr_Off $X2 $X19 0
    Movz64 $X0 1 0
    SysNr $SYS_write
    Add_Imm $X19 $X19 16
    Jmp "vm_loop"

# sys 2: pint(val)
L "api_pint"
    VmPop $X9
    Movz64 $X14 0 0
    Cmp_Imm $X9 0
    Bcc $CC_GE "pn_pos"
    Neg $X9 $X9
    Movz64 $X14 1 0
L "pn_pos"
    Mov_Label $X10 'itobuf_end'
    Movz64 $X12 10 0
L "pn_loop"
    Udiv $X11 $X9 $X12
    Msub $X13 $X11 $X12 $X9
    Add_Imm $X13 $X13 48
    Sub_Imm $X10 $X10 1
    Strb_Off $X13 $X10 0
    Mov_Reg $X9 $X11
    Cmp_Imm $X9 0
    Bcc $CC_NE "pn_loop"
    Cbz $X14 "pn_nosign"
    Sub_Imm $X10 $X10 1
    Movz64 $X13 45 0
    Strb_Off $X13 $X10 0
L "pn_nosign"
    Mov_Label $X11 'itobuf_end'
    Sub_Reg $X2 $X11 $X10
    Mov_Reg $X1 $X10
    Movz64 $X0 1 0
    SysNr $SYS_write
    Jmp "vm_loop"

# sys 3: alloc(size) -> ptr
L "api_alloc"
    Ldr_Off $X9 $X19 0
    Add_Imm $X9 $X9 15
    Lsr_Imm $X9 $X9 4
    Lsl_Imm $X9 $X9 4
    Mov_Reg $X10 $X25
    Add_Reg $X25 $X25 $X9
    Str_Off $X10 $X19 0
    Jmp "vm_loop"

# sys 4: fwrite(path, ptr, len)
L "api_fwrite"
    Ldr_Off $X9  $X19 16
    Ldr_Off $X10 $X19 8
    Ldr_Off $X11 $X19 0
    Mov_Imm64 $X0 0xFFFFFFFFFFFFFF9C
    Mov_Reg $X1 $X9
    Mov_Imm64 $X2 0x241
    Mov_Imm64 $X3 420
    SysNr $SYS_openat
    Cmp_Imm $X0 0
    Bcc $CC_LT "fail6"
    Mov_Reg $X14 $X0
    Mov_Reg $X1 $X10
    Mov_Reg $X2 $X11
    SysNr $SYS_write
    Mov_Reg $X0 $X14
    SysNr $SYS_close
    Add_Imm $X19 $X19 24
    Jmp "vm_loop"

# sys 5: fread(path) -> ptr size
L "api_fread"
    Ldr_Off $X9 $X19 0
    Mov_Imm64 $X0 0xFFFFFFFFFFFFFF9C
    Mov_Reg $X1 $X9
    Movz64 $X2 0 0; Movz64 $X3 0 0
    SysNr $SYS_openat
    Cmp_Imm $X0 0
    Bcc $CC_LT "fr_fail"
    Mov_Reg $X14 $X0
    Mov_Reg $X0 $X14; Movz64 $X1 0 0; Movz64 $X2 2 0
    SysNr $SYS_lseek
    Mov_Reg $X15 $X0
    Mov_Reg $X0 $X14; Movz64 $X1 0 0; Movz64 $X2 0 0
    SysNr $SYS_lseek
    Mov_Reg $X0 $X14; Mov_Reg $X1 $X25; Mov_Reg $X2 $X15
    SysNr $SYS_read
    Mov_Reg $X0 $X14
    SysNr $SYS_close
    Add_Imm $X12 $X15 15
    Lsr_Imm $X12 $X12 4
    Lsl_Imm $X12 $X12 4
    Mov_Reg $X10 $X25
    Add_Reg $X25 $X25 $X12
    Add_Imm $X19 $X19 8
    VmPush $X10
    VmPush $X15
    Jmp "vm_loop"
L "fr_fail"
    Add_Imm $X19 $X19 8
    Movz64 $X9 0 0
    VmPush $X9
    VmPush $X9
    Jmp "vm_loop"

# sys 6: nsocket(proto,ipBE,port) -> fd
L "api_nsocket"
    Ldr_Off $X9  $X19 16
    Ldr_Off $X10 $X19 8
    Rev32 $X10 $X10
    Ldr_Off $X11 $X19 0
    Mov_Label $X12 'sockaddr'
    Movz64 $X13 2 0
    Strh_Off $X13 $X12 0
    Rev16 $X11 $X11
    Strh_Off $X11 $X12 2
    Strw_Off $X10 $X12 4
    Str_Off $XZR $X12 8
    Movz64 $X0 2 0; Mov_Reg $X1 $X9; Movz64 $X2 0 0
    SysNr 198
    Cmp_Imm $X0 0
    Bcc $CC_LT "ns_fail"
    Mov_Reg $X14 $X0
    Mov_Reg $X0 $X14
    Mov_Label $X1 'sockaddr'
    Movz64 $X2 16 0
    SysNr 203
    Cmp_Imm $X0 0
    Bcc $CC_LT "ns_fail"
    Mov_Label $X3 'tv_rto'
    Movz64 $X5 60 0
    Str_Off $X5 $X3 0
    Mov_Reg $X0 $X14
    Movz64 $X1 1 0
    Movz64 $X2 20 0
    Movz64 $X4 16 0
    SysNr 208
    Add_Imm $X19 $X19 16
    Str_Off $X14 $X19 0
    Jmp "vm_loop"
L "ns_fail"
    Add_Imm $X19 $X19 16
    Str_Off $X0 $X19 0
    Jmp "vm_loop"

# sys 7: nsend(fd,buf,len) -> sent | -errno
L "api_nsend"
    Ldr_Off $X0 $X19 16
    Ldr_Off $X1 $X19 8
    Ldr_Off $X2 $X19 0
    Movz64 $X3 0 0; Movz64 $X4 0 0; Movz64 $X5 0 0
    SysNr 206
    Add_Imm $X19 $X19 16
    Str_Off $X0 $X19 0
    Jmp "vm_loop"

# sys 8: nrecv(fd,buf,max) -> got | -errno
L "api_nrecv"
    Ldr_Off $X0 $X19 16
    Ldr_Off $X1 $X19 8
    Ldr_Off $X2 $X19 0
    SysNr $SYS_read
    Add_Imm $X19 $X19 16
    Str_Off $X0 $X19 0
    Jmp "vm_loop"

# sys 14: nlisten(port,backlog) -> fd | -errno
L "api_nlisten"
    Ldr_Off $X9  $X19 8
    Ldr_Off $X10 $X19 0
    Mov_Label $X12 'sockaddr'
    Movz64 $X13 2 0
    Strh_Off $X13 $X12 0
    Rev16 $X9 $X9
    Strh_Off $X9 $X12 2
    Strw_Off $XZR $X12 4
    Str_Off $XZR $X12 8
    Movz64 $X0 2 0; Movz64 $X1 1 0; Movz64 $X2 0 0
    SysNr 198
    Cmp_Imm $X0 0
    Bcc $CC_LT "nl_fail"
    Mov_Reg $X14 $X0
    Mov_Label $X3 'tv_rto'
    Movz64 $X5 1 0
    Strw_Off $X5 $X3 0
    Mov_Reg $X0 $X14
    Movz64 $X1 1 0
    Movz64 $X2 2 0
    Movz64 $X4 4 0
    SysNr 208
    Mov_Reg $X0 $X14
    Mov_Label $X1 'sockaddr'
    Movz64 $X2 16 0
    SysNr 200
    Cmp_Imm $X0 0
    Bcc $CC_LT "nl_fail"
    Mov_Reg $X0 $X14
    Mov_Reg $X1 $X10
    SysNr 201
    Cmp_Imm $X0 0
    Bcc $CC_LT "nl_fail"
    Add_Imm $X19 $X19 8
    Str_Off $X14 $X19 0
    Jmp "vm_loop"
L "nl_fail"
    Add_Imm $X19 $X19 8
    Str_Off $X0 $X19 0
    Jmp "vm_loop"

# sys 15: naccept(listenfd) -> connfd | -errno
L "api_naccept"
    Ldr_Off $X0 $X19 0
    Movz64 $X1 0 0
    Movz64 $X2 0 0
    SysNr 202
    Cmp_Imm $X0 0
    Bcc $CC_LT "na_fail"
    Mov_Reg $X14 $X0
    Mov_Label $X3 'tv_rto'
    Movz64 $X5 60 0
    Str_Off $X5 $X3 0
    Mov_Reg $X0 $X14
    Movz64 $X1 1 0
    Movz64 $X2 20 0
    Movz64 $X4 16 0
    SysNr 208
    Str_Off $X14 $X19 0
    Jmp "vm_loop"
L "na_fail"
    Str_Off $X0 $X19 0
    Jmp "vm_loop"

# sys 12: ntime() -> ms (CLOCK_MONOTONIC)
L "api_ntime"
    Movz64 $X0 1 0
    Mov_Label $X1 'tspec'
    SysNr 113
    Mov_Label $X10 'tspec'
    Ldr_Off $X11 $X10 0
    Ldr_Off $X12 $X10 8
    Mov_Imm64 $X13 1000
    Mul $X11 $X11 $X13
    Mov_Imm64 $X13 1000000
    Udiv $X12 $X12 $X13
    Add_Reg $X11 $X11 $X12
    VmPush $X11
    Jmp "vm_loop"

# sys 13: fappend(path, ptr, len)
L "api_fappend"
    Ldr_Off $X9  $X19 16
    Ldr_Off $X10 $X19 8
    Ldr_Off $X11 $X19 0
    Mov_Imm64 $X0 0xFFFFFFFFFFFFFF9C
    Mov_Reg $X1 $X9
    Mov_Imm64 $X2 0x441
    Mov_Imm64 $X3 420
    SysNr $SYS_openat
    Cmp_Imm $X0 0
    Bcc $CC_LT "fail6"
    Mov_Reg $X14 $X0
    Mov_Reg $X1 $X10
    Mov_Reg $X2 $X11
    SysNr $SYS_write
    Mov_Reg $X0 $X14
    SysNr $SYS_close
    Add_Imm $X19 $X19 24
    Jmp "vm_loop"

# sys 10: nexec(cmdptr) -> exitcode
L "api_nexec"
    if [ -n "$DEBUG" ]; then
        Movz64 $X9 0x4E 0; Str_Pre $X9 $XSP -16
        Movz64 $X0 2 0; Mov_Reg $X1 $XSP; Movz64 $X2 1 0
        SysNr $SYS_write; Add_Imm $XSP $XSP 16
    fi
    Ldr_Off $X9 $X19 0
    Mov_Label $X10 'exec_argv'
    Mov_Label $X11 'str_sh'
    Str_Off $X11 $X10 0
    Mov_Label $X11 'str_dashc'
    Str_Off $X11 $X10 8
    Str_Off $X9 $X10 16
    Str_Off $XZR $X10 24
    Movz64 $X0 17 0
    Movz64 $X1 0 0
    Movz64 $X2 0 0
    Movz64 $X3 0 0
    Movz64 $X4 0 0
    SysNr 220
    Cmp_Imm $X0 0
    Bcc $CC_EQ "nexec_child"
    if [ -n "$DEBUG" ]; then
        Movz64 $X9 0x50 0; Str_Pre $X9 $XSP -16
        Movz64 $X0 2 0; Mov_Reg $X1 $XSP; Movz64 $X2 1 0
        SysNr $SYS_write; Add_Imm $XSP $XSP 16
    fi
    Mov_Label $X1 'exec_status'
    Movz64 $X2 0 0
    Movz64 $X3 0 0
    SysNr 260
    if [ -n "$DEBUG" ]; then
        Movz64 $X9 0x57 0; Str_Pre $X9 $XSP -16
        Movz64 $X0 2 0; Mov_Reg $X1 $XSP; Movz64 $X2 1 0
        SysNr $SYS_write; Add_Imm $XSP $XSP 16
    fi
    Mov_Label $X10 'exec_status'
    Ldr_Off $X11 $X10 0
    Lsr_Imm $X11 $X11 8
    Movz64 $X12 255 0
    And_Reg $X11 $X11 $X12
    Str_Off $X11 $X19 0
    Jmp "vm_loop"
L "nexec_child"
    if [ -n "$DEBUG" ]; then
        Movz64 $X9 0x4B 0; Str_Pre $X9 $XSP -16
        Movz64 $X0 2 0; Mov_Reg $X1 $XSP; Movz64 $X2 1 0
        SysNr $SYS_write; Add_Imm $XSP $XSP 16
    fi
    Mov_Label $X0 'str_sh'
    Mov_Label $X1 'exec_argv'
    Movz64 $X2 0 0
    SysNr 221
    if [ -n "$DEBUG" ]; then
        Neg $X9 $X0; Str_Pre $X9 $XSP -16
        Movz64 $X0 2 0; Mov_Reg $X1 $XSP; Movz64 $X2 1 0
        SysNr $SYS_write; Add_Imm $XSP $XSP 16
    fi
    Neg $X0 $X0
    SysNr $SYS_exit_group

# sys 11: nsleep(ms)
L "api_nsleep"
    Ldr_Off $X9 $X19 0
    Movz64 $X12 1000 0
    Udiv $X10 $X9 $X12
    Msub $X11 $X10 $X12 $X9
    Mov_Label $X13 'tspec'
    Str_Off $X10 $X13 0
    Mov_Imm64 $X14 1000000
    Mul $X11 $X11 $X14
    Str_Off $X11 $X13 8
    Mov_Reg $X0 $X13
    Movz64 $X1 0 0
    SysNr 101
    Add_Imm $X19 $X19 8
    Jmp "vm_loop"

# строки для exec
L "str_sh"
B 0x2F 0x73 0x79 0x73 0x74 0x65 0x6D 0x2F 0x62 0x69 0x6E 0x2F 0x73 0x68 0x00
L "str_dashc"
B 0x2D 0x63 0x00
while (( ${#C[@]} & 3 )); do B 0; done

# sys 9: nclose(fd) -> 0|-errno
L "api_nclose"
    Ldr_Off $X0 $X19 0
    SysNr $SYS_close
    Str_Off $X0 $X19 0
    Jmp "vm_loop"

# ============================================================
#  таблицы
# ============================================================
declare -A OPS=(
    [0x00]='op_halt'  [0x01]='op_pushi' [0x02]='op_pushb' [0x03]='op_pushd'
    [0x04]='op_pop'   [0x05]='op_dup'   [0x06]='op_swap'  [0x07]='op_over'
    [0x10]='op_add'   [0x11]='op_sub'   [0x12]='op_mul'   [0x13]='op_div'
    [0x14]='op_mod'   [0x15]='op_neg'   [0x16]='op_and'   [0x17]='op_or'
    [0x18]='op_xor'   [0x19]='op_not'
    [0x1A]='op_eq'    [0x1B]='op_ne'    [0x1C]='op_lt'    [0x1D]='op_le'
    [0x1E]='op_gt'    [0x1F]='op_ge'
    [0x20]='op_jmp'   [0x21]='op_jz'    [0x22]='op_jnz'
    [0x23]='op_call'  [0x24]='op_ret'
    [0x28]='op_ld8'   [0x29]='op_ld64'  [0x2A]='op_st8'   [0x2B]='op_st64'
    [0x2C]='op_ld32'  [0x2D]='op_st32'  [0x2E]='op_ld16'  [0x2F]='op_st16'
    [0x30]='op_sys'   [0x31]='op_shl'   [0x32]='op_shr'
    [0x33]='op_enter' [0x34]='op_ldf'   [0x35]='op_stf'   [0x36]='op_leave'
    [0x37]='op_lea'   [0x38]='op_pusha'
    [0x40]='op_hw'    [0x41]='op_hw'    [0x42]='op_hw'    [0x43]='op_hw'
    [0x44]='op_hw'    [0x45]='op_hw'    [0x46]='op_hw'
    [0x47]='op_hw'    [0x48]='op_hw'    [0x49]='op_hw'    [0x4A]='op_hw'
    [0x50]='op_fadd'  [0x51]='op_fsub'  [0x52]='op_fmul'  [0x53]='op_fdiv'
    [0x54]='op_feq'   [0x55]='op_fne'   [0x56]='op_flt'   [0x57]='op_fle'
    [0x58]='op_fgt'   [0x59]='op_fge'   [0x5A]='op_i2f'   [0x5B]='op_f2i'
)
while (( ${#C[@]} & 7 )); do B 0; done
L "dispatch"
for i in $(seq 0 255); do
    k=$(printf '0x%02X' $i)
    if [ -n "${OPS[$k]+x}" ]; then Abs64 "${OPS[$k]}"; else Abs64 'op_bad'; fi
done
L "sys_tab"
for i in $(seq 0 15); do
    case $i in
        0) Abs64 'sys_exit' ;;
        1) Abs64 'api_print' ;;
        2) Abs64 'api_pint' ;;
        3) Abs64 'api_alloc' ;;
        4) Abs64 'api_fwrite' ;;
        5) Abs64 'api_fread' ;;
        6) Abs64 'api_nsocket' ;;
        7) Abs64 'api_nsend' ;;
        8) Abs64 'api_nrecv' ;;
        9) Abs64 'api_nclose' ;;
        10) Abs64 'api_nexec' ;;
        11) Abs64 'api_nsleep' ;;
        12) Abs64 'api_ntime' ;;
        13) Abs64 'api_fappend' ;;
        14) Abs64 'api_nlisten' ;;
        15) Abs64 'api_naccept' ;;
        *) Abs64 'op_bad' ;;
    esac
done

# ============================================================
#  bss
# ============================================================
Bss_Label 'filebuf'    $((16 * 1024 * 1024))
Bss_Label 'vstack'     0x100000
Bss_Label 'itobuf'     32
Bss_Label 'itobuf_end' 0
Bss_Label 'sockaddr'   16
Bss_Label 'exec_argv'  32
Bss_Label 'exec_status' 8
Bss_Label 'tspec'      16
Bss_Label 'tv_rto'     16
Bss_Label 'g_lastip'   8
Bss_Label 'g_faultaddr' 8
Bss_Label 'g_idx'      8
Bss_Label 'g_ring'     128
Bss_Label 'sigact'     32
Bss_Label 'heap'       $(( ${HEAP_MB:-336} * 1024 * 1024 ))

# ============================================================
#  резолв + сборка ELF
# ============================================================
resolve_code $TVA
CODE_N=${#C[@]}

filesz=$((HDRSZ + CODE_N))
memsz=$((filesz + BSS_TOTAL))
entry=$TVA

declare -a ELF=()
EB()  { local x; for x in "$@"; do ELF+=($((x & 0xFF))); done; }
E16() { local v=$1 i; for i in 0 1; do EB $(( (v >> (8*i)) & 0xFF )); done; }
E32() { local v=$1 i; for i in 0 1 2 3; do EB $(( (v >> (8*i)) & 0xFF )); done; }
E64() { local v=$1 i; for i in 0 1 2 3 4 5 6 7; do EB $(( (v >> (8*i)) & 0xFF )); done; }

EB 0x7F 0x45 0x4C 0x46                # \x7fELF
EB 2 1 1 0                            # 64-bit, LE, ver1, sysv
EB 0 0 0 0 0 0 0 0
E16 2                                 # ET_EXEC
E16 0xB7                              # EM_AARCH64
E32 1
E64 $entry
E64 64
E64 0
E32 0
E16 64
E16 56
E16 1
E16 0; E16 0; E16 0

E32 1                                 # PT_LOAD
E32 7                                 # PF_R|W|X
E64 0
E64 $BASE
E64 $BASE
E64 $filesz
E64 $memsz
E64 0x1000

while (( ${#ELF[@]} < HDRSZ )); do EB 0; done
ELF+=("${C[@]}")

printf -v hexout '\\x%02x' "${ELF[@]}"
printf '%b' "$hexout" > "$OUT"
chmod +x "$OUT"
echo "nbyte_a64: ${#ELF[@]} байт, код=$CODE_N, bss=$BSS_TOTAL -> $OUT"
