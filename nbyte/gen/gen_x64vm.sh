#!/usr/bin/env bash
# gen_x64vm.sh — пишет nbyte_x64lin: ELF64 (x86_64-linux) интерпретатор .nb.
# Порт gen_x64vm.ps1 1:1. Запуск: ./gen_x64vm.sh [out]
#
set -u
cd "$(dirname "$0")"
OUT="${1:-../nbyte_x64lin.new}"

. ./x64.sh

# ================= ELF константы =================
BASE=0x400000       # vaddr загрузки
HDRSZ=0x78          # ehdr(64) + 1 phdr(56)
TVA=$((BASE + HDRSZ)) # виртуальный адрес начала кода

# linux x86_64 syscall numbers. В sealed-варианте инструкция syscall
# не эмитится: «вызов» возвращает -1.
NR_read=0; NR_write=1; NR_open=2; NR_close=3; NR_lseek=8
NR_mmap=9; NR_nanosleep=35; NR_socket=41; NR_connect=42
NR_accept=43; NR_sendto=44; NR_bind=49; NR_listen=50
NR_setsockopt=54; NR_fork=57; NR_execve=59; NR_exit=60
NR_wait4=61; NR_clock_gettime=228

# ================= помощники =================
# NBYTE_SEALED=1 — вариант без syscall (mov rax,-1 вместо 0F 05);
# 0/пусто — обычный io-вариант.
if [ "${NBYTE_SEALED:-0}" = "1" ]; then SysCall() { Mov_Ri64 $RAX -1; }
else SysCall() { U8 0x0F 0x05; }
fi
# syscall: args rdi rsi rdx r10 r8 r9, nr=rax; clobber rcx,r11.
# rdi = гостевой стек, rsi = ip — сохраняем вокруг syscall.
# rdi -> r12 (свободен), rsi -> host-стек: r13 занят под fp гостя
# (op_enter/op_leave), clobber r13 ломал стек после возврата.
Sys_Begin() { Mov_Rr64 $R12 $RDI; Push_R64 $RSI; Nop; Nop; }
Sys_End()   { Mov_Rr64 $RDI $R12; Pop_R64 $RSI; Nop; Nop; }
# ^ Nop-пары подгоняют layout под пропатченный эталонный бинарь:
# там mov r13,rsi (3б) был заменён на push rsi+2nop и mov rsi,r13 на pop rsi+2nop.
Bswap_R32() { local r=$1; if ((r >= 8)); then REX 0 0 0 1; fi; U8 0x0F $(( 0xC8 + (r & 7) )); }
Movsxd_Rr() { local d=$1 s=$2
    REX 1 $(( d >> 3 )) 0 $(( s >> 3 )); U8 0x63; MODRM 3 $(( d & 7 )) $(( s & 7 )); }

# bss: большие буферы за концом кода (memsz > filesz)
declare -A BSS
BSS_TOTAL=0
Bss_Label() { BSS[$1]=$BSS_TOTAL; BSS_TOTAL=$((BSS_TOTAL + $2)); }

# ============================================================
#  _start — Linux ABI: [rsp]=argc, [rsp+8]=argv0, [rsp+16]=argv1
#  EMBED=/path/file.nb — гость встроен в ELF: файл не читается,
#  hex-декодер идёт сразу по встроенному payload.
# ============================================================
L "_start"
    Lea_Rip $R10; Rip32 "g_abirsp"
    Mov_Mr64 $R10 0 $RSP                      # ABI-стек: argc/argv для sys16
if [ -n "${EMBED:-}" ]; then
    Lea_Rip $R15; Rip32 "payload"               # r15 = buf (декод на месте)
    Mov_Rr64 $R10 $R15
    Lea_Rip $R12; Rip32 "payload_end"           # r12 = конец src
    Mov_Rr64 $R11 $R15
    Jmp_Rel "dc_n1"
else
    # --- хвост ELF: сплавленный бинарь = VM + .nb + 'NBLD'+off32 ---
    # если свой exe кончается трейлером — грузим payload из него, argv игнорим
    Lea_Rip $RDI; Rip32 "s_selfexe"           # "/proc/self/exe"
    Xor_Rr32 $RSI $RSI
    Xor_Rr32 $RDX $RDX
    Mov_Ri64 $RAX $NR_open
    SysCall
    Test_Rr64 $RAX $RAX
    Jcc_Rel $CC_L "arg_path"
    Mov_Rr64 $R14 $RAX                        # fd
    Mov_Rr64 $RDI $R14
    Xor_Rr32 $RSI $RSI
    Mov_Ri64 $RDX 2                           # SEEK_END
    Mov_Ri64 $RAX $NR_lseek
    SysCall
    Mov_Rr64 $R12 $RAX                        # size
    Cmp_Ri64 $R12 16
    Jcc_Rel $CC_L "self_no"
    Mov_Rr64 $RDI $R14
    Mov_Rr64 $RSI $R12
    Sub_Ri64 $RSI 8
    Xor_Rr32 $RDX $RDX
    Mov_Ri64 $RAX $NR_lseek
    SysCall
    Mov_Rr64 $RDI $R14
    Lea_Rip $RSI; Rip32 "trailer"
    Mov_Ri64 $RDX 8
    Mov_Ri64 $RAX $NR_read
    SysCall
    Lea_Rip $R10; Rip32 "trailer"
    Mov_Rm32 $RAX $R10 0
    Cmp_Ri64 $RAX 0x444C424E                  # 'NBLD'
    Jcc_Rel $CC_NE "self_no"
    Mov_Rm32 $R13 $R10 4                       # payload offset
    Mov_Rr64 $RDI $R14
    Mov_Rr64 $RSI $R13
    Xor_Rr32 $RDX $RDX
    Mov_Ri64 $RAX $NR_lseek
    SysCall
    Lea_Rip $R15; Rip32 "filebuf"
    Mov_Rr64 $RDI $R14
    Mov_Rr64 $RSI $R15
    Mov_Rr64 $RDX $R12
    Sub_Rr64 $RDX $R13
    Sub_Ri64 $RDX 8                           # paylen = size-8-off
    Mov_Ri64 $RAX $NR_read
    SysCall
    Mov_Rr64 $RDI $R14
    Mov_Ri64 $RAX $NR_close
    SysCall
    Mov_Rr64 $R12 $RDX                         # r12 = paylen (был в rdx)
    Jmp_Rel "dc_setup"
L "self_no"
    Mov_Rr64 $RDI $R14
    Mov_Ri64 $RAX $NR_close
    SysCall
L "arg_path"
    Mov_Rm64 $RAX $RSP 0                      # argc
    Cmp_Ri64 $RAX 2
    Jcc_S $CC_GE "have_arg"
    Lea_Rip $RDI; Rip32 "s_initnb"            # argc<2 -> "init.nb" (PID1-путь)
    Jmp_Rel "arg_done"
L "have_arg"
    Mov_Rm64 $RDI $RSP 16                     # argv[1]
L "arg_done"
    Xor_Rr32 $RSI $RSI                        # O_RDONLY
    Xor_Rr32 $RDX $RDX
    Mov_Ri64 $RAX $NR_open
    SysCall
    Test_Rr64 $RAX $RAX
    Jcc_Rel $CC_L "fail2"
    Mov_Rr64 $R14 $RAX                        # r14 = fd
    # размер через lseek(fd,0,SEEK_END=2)
    Mov_Rr64 $RDI $R14
    Xor_Rr32 $RSI $RSI
    Mov_Ri64 $RDX 2
    Mov_Ri64 $RAX $NR_lseek
    SysCall
    Mov_Rr64 $R12 $RAX                        # r12 = size
    Mov_Rr64 $RDI $R14
    Xor_Rr32 $RSI $RSI
    Xor_Rr32 $RDX $RDX                        # SEEK_SET
    Mov_Ri64 $RAX $NR_lseek
    SysCall
    # read(fd, filebuf, size) — одним куском; filebuf = bss 16MB
    Lea_Rip $R15; Rip32 "filebuf"
    Mov_Rr64 $RDI $R14
    Mov_Rr64 $RSI $R15
    Mov_Rr64 $RDX $R12
    Mov_Ri64 $RAX $NR_read
    SysCall
    Mov_Rr64 $RDI $R14
    Mov_Ri64 $RAX $NR_close
    SysCall

    # ============ hex-декодер: текст -> байты на месте ==========
    # файл .nb — текст: каждый байт = два hex-символа,
    # пробельные символы игнорируются, ';' = комментарий до конца строки.
    # r10 = src, r11 = dst, r12 = конец src. r15 = buf.
    Mov_Rr64 $R10 $R15
    Add_Rr64 $R12 $R15                         # r12 = buf + filesize
    Mov_Rr64 $R11 $R15
fi

    # hexval: rdx=символ -> rdx=значение (0..15), иначе fail5
    Emit_Hexval() { local s=$1
        Cmp_Ri64 $RDX 0x30
        Jcc_Rel $CC_B "fail5"
        Cmp_Ri64 $RDX 0x39
        Jcc_Rel 6 "hv_dig$s"                   # <= '9'
        Or_Ri64 $RDX 0x20                      # в нижний регистр
        Cmp_Ri64 $RDX 0x61
        Jcc_Rel $CC_B "fail5"
        Cmp_Ri64 $RDX 0x66
        Jcc_Rel $CC_A "fail5"
        Sub_Ri64 $RDX 0x57                     # 'a'->10
        Jmp_Rel "hv_ok$s"
        L "hv_dig$s"; Sub_Ri64 $RDX 0x30
        L "hv_ok$s"; }

    L "dc_n1"                                  # старший нибл
        Cmp_Rr64 $R10 $R12
        Jcc_Rel $CC_AE "dc_done"
        Movzx_Rm8 $RDX $R10 0
        Inc_R64 $R10
        Cmp_Ri64 $RDX 0x20
        Jcc_Rel 6 "dc_n1"                      # <= пробел — скип
        Cmp_Ri64 $RDX 0x3B                       # ';'
        Jcc_Rel $CC_E "dc_com1"
        Cmp_Ri64 $RDX 0x23                       # '#' — shebang/комментарий
        Jcc_Rel $CC_E "dc_com1"
        Emit_Hexval "1"
        Mov_Rr64 $R8 $RDX
    L "dc_n2"                                  # младший нибл
        Cmp_Rr64 $R10 $R12
        Jcc_Rel $CC_AE "dc_done"
        Movzx_Rm8 $RDX $R10 0
        Inc_R64 $R10
        Cmp_Ri64 $RDX 0x20
        Jcc_Rel 6 "dc_n2"
        Cmp_Ri64 $RDX 0x3B
        Jcc_Rel $CC_E "dc_com2"
        Cmp_Ri64 $RDX 0x23
        Jcc_Rel $CC_E "dc_com2"
        Emit_Hexval "2"
        Shl_Ri64 $R8 4
        Or_Rr64 $R8 $RDX
        Mov_Mr8 $R11 0 $R8
        Inc_R64 $R11
        Jmp_Rel "dc_n1"
    L "dc_com1"                                # комментарий до \n
        Cmp_Rr64 $R10 $R12
        Jcc_Rel $CC_AE "dc_done"
        Movzx_Rm8 $RDX $R10 0
        Inc_R64 $R10
        Cmp_Ri64 $RDX 0x0A
        Jcc_Rel $CC_NE "dc_com1"
        Jmp_Rel "dc_n1"
    L "dc_com2"
        Cmp_Rr64 $R10 $R12
        Jcc_Rel $CC_AE "dc_done"
        Movzx_Rm8 $RDX $R10 0
        Inc_R64 $R10
        Cmp_Ri64 $RDX 0x0A
        Jcc_Rel $CC_NE "dc_com2"
        Jmp_Rel "dc_n2"
    L "dc_done"

    # магия 'N','B',0x01,0x00
    Cmp_Mi32 $R15 0 0x0001424E
    Jcc_Rel $CC_NE "fail3"

    Mov_Rr64 $R13 $R15; Add_Ri64 $R13 12        # r13 = code base (buf+12)
    Mov_Rm32 $RAX $R15 4                        # rax = code_size
    Mov_Rr64 $R15 $R13                          # r15 = code base + code_size
    Add_Rr64 $R15 $RAX                          #        = data base

    # стек VM: bss vstack (1MB)
    Lea_Rip $RDI; Rip32 "vstack"
    Mov_Ri64 $RAX 0x100000
    Add_Rr64 $RDI $RAX                          # rdi = вершина стека (вниз)

    Lea_Rip $RBX; Rip32 "dispatch"              # rbx = таблица
    Mov_Rr64 $RSI $R13                          # ip = code
    Jmp_Rel "vm_loop"

# ============================================================
#  выходы с кодом ошибки
# ============================================================
L "fail1"; Mov_Ri32 $RCX 1; Jmp_Rel "api_exit"
L "fail2"; Mov_Ri32 $RCX 2; Jmp_Rel "api_exit"
L "fail3"; Mov_Ri32 $RCX 3; Jmp_Rel "api_exit"
L "op_bad"; Mov_Ri32 $RCX 4; Jmp_Rel "api_exit"
L "fail5"; Mov_Ri32 $RCX 5; Jmp_Rel "api_exit"
L "fail6"; Mov_Ri32 $RCX 6; Jmp_Rel "api_exit"

# ============================================================
#  опкод-интерпретатор (host-независимый, общий с gen_vm.ps1)
# ============================================================
. ./ops_x64.sh

# ============================================================
#  host API — linux syscalls
# ============================================================

# sys 0: exit(code)
L "sys_exit"
    Mov_Rm64 $RDI $RDI 0                        # код с вершины стека
    Mov_Ri64 $RAX $NR_exit
    SysCall
# api_exit: rcx уже готов (fail*)
L "api_exit"
    Mov_Rr64 $RDI $RCX
    Mov_Ri64 $RAX $NR_exit
    SysCall
    Ret                                          # недостижимо

# sys 1: print(ptr len)
L "api_print"
    Sys_Begin
    Mov_Ri64 $RDI 1                             # stdout
    Mov_Rm64 $RSI $R12 8                        # ptr
    Mov_Rm64 $RDX $R12 0                        # len
    Mov_Ri64 $RAX $NR_write
    SysCall
    Sys_End
    Add_Ri64 $RDI 16
    Jmp_Rel "vm_loop"

# sys 2: pint(val) — знаковое число в stdout
L "api_pint"
    Mov_Rm64 $RAX $RDI 0; Add_Ri64 $RDI 8
    Xor_Rr32 $R8 $R8
    Test_Rr64 $RAX $RAX
    Jcc_S 9 "pn_pos"                            # jns
    Neg_R64 $RAX; Mov_Ri32 $R8 1
L "pn_pos"
    Lea_Rip $RCX; Rip32 "itobuf_end"            # пишем с конца
    Mov_Ri64 $R10 10
L "pn_loop"
    Xor_Rr32 $RDX $RDX
    Div_R64 $R10                                # rax=q rdx=rem
    Add_Ri64 $RDX 48
    Dec_R64 $RCX
    Mov_Mr8 $RCX 0 $RDX
    Test_Rr64 $RAX $RAX
    Jcc_S $CC_NE "pn_loop"
    Test_Rr64 $R8 $R8
    Jcc_S $CC_E "pn_nosign"
    Dec_R64 $RCX
    Mov_Mi8 $RCX 0 45                           # '-'
L "pn_nosign"
    Lea_Rip $R8; Rip32 "itobuf_end"
    Sub_Rr64 $R8 $RCX                           # len = end - ptr
    Sys_Begin
    Mov_Ri64 $RDI 1
    Mov_Rr64 $RSI $RCX
    Mov_Rr64 $RDX $R8
    Mov_Ri64 $RAX $NR_write
    SysCall
    Sys_End
    Jmp_Rel "vm_loop"

# sys 3: alloc(size) -> ptr — bump-heap в bss 'heap' (как aarch64-ВМ)
L "api_alloc"
    Mov_Rm64 $RAX $RDI 0                        # size
    Add_Ri64 $RAX 15
    And_Ri64 $RAX -16                           # выравнивание 16
    Lea_Rip $R10; Rip32 "g_heapp"
    Mov_Rm64 $RCX $R10 0
    Test_Rr64 $RCX $RCX
    Jcc_S $CC_NE "al_have"
    Lea_Rip $RCX; Rip32 "heap"                  # первый вызов: init
L "al_have"
    Mov_Rr64 $RDX $RCX
    Add_Rr64 $RDX $RAX
    Mov_Mr64 $R10 0 $RDX                        # g_heapp += size
    Mov_Mr64 $RDI 0 $RCX                        # -> [size] заменяется ptr
    Jmp_Rel "vm_loop"

# sys 19: gok() -> 0 — на x64-VM GL нет: честный «не готов»,
# чтобы гостевой код шёл по софт-пути (sys21/17/18 игнорируются).
L "api_gok"
    Xor_Rr64 $RAX $RAX
    Sub_Ri64 $RDI 8
    Mov_Mr64 $RDI 0 $RAX
    Jmp_Rel "vm_loop"

# sys 20: gtexp() -> 0 на VM (встроенных текстур нет)
L "api_gtexp0"
    Xor_Rr64 $RAX $RAX
    Sub_Ri64 $RDI 8
    Mov_Mr64 $RDI 0 $RAX
    Jmp_Rel "vm_loop"

# sys 21: gmesh — на VM проглотить 8 аргументов, ничего не рисовать
L "api_gmesh0"
    Add_Ri64 $RDI 64
    Jmp_Rel "vm_loop"

# sys 4: fwrite(path, ptr, len) — создать/перезаписать файл
L "api_fwrite"
    Sys_Begin
    Mov_Rm64 $RDI $R12 16                       # path
    Mov_Ri64 $RSI 0x241                         # O_WRONLY|O_CREAT|O_TRUNC
    Mov_Ri64 $RDX 420                           # 0644
    Mov_Ri64 $RAX $NR_open
    SysCall
    Mov_Rr64 $R14 $RAX                          # fd
    Mov_Rm64 $RSI $R12 8                        # ptr
    Mov_Rm64 $RDX $R12 0                        # len
    Mov_Rr64 $RDI $R14
    Mov_Ri64 $RAX $NR_write
    SysCall
    Mov_Rr64 $RDI $R14
    Mov_Ri64 $RAX $NR_close
    SysCall
    Sys_End
    Add_Ri64 $RDI 24
    Jmp_Rel "vm_loop"

# sys 5: fread(path) -> ptr size  (buf из bump-heap)
L "api_fread"
    Sys_Begin
    Mov_Rm64 $RDI $R12 0                        # path
    Xor_Rr32 $RSI $RSI                          # O_RDONLY
    Xor_Rr32 $RDX $RDX
    Mov_Ri64 $RAX $NR_open
    SysCall
    Test_Rr64 $RAX $RAX
    Jcc_Rel $CC_L "fr_fail"                     # нет файла -> [0,0]
    Mov_Rr64 $R14 $RAX                          # fd
    Mov_Rr64 $RDI $R14
    Xor_Rr32 $RSI $RSI
    Mov_Ri64 $RDX 2                             # SEEK_END
    Mov_Ri64 $RAX $NR_lseek
    SysCall
    Mov_Rr64 $RBP $RAX                          # rbp = size (r15 = data base!)
    Mov_Rr64 $RDI $R14
    Xor_Rr32 $RSI $RSI
    Xor_Rr32 $RDX $RDX
    Mov_Ri64 $RAX $NR_lseek
    SysCall
    # buf = bump(size+24)
    Lea_Rip $R10; Rip32 "g_heapp"
    Mov_Rm64 $R9 $R10 0
    Test_Rr64 $R9 $R9
    Jcc_S $CC_NE "fr_hp"
    Lea_Rip $R9; Rip32 "heap"
    Mov_Mr64 $R10 0 $R9
L "fr_hp"
    Mov_Rr64 $RCX $R9
    Add_Rr64 $RCX $RBP
    Add_Ri64 $RCX 24
    Mov_Mr64 $R10 0 $RCX
    Mov_Rr64 $RDI $R14
    Mov_Rr64 $RSI $R9                           # buf
    Mov_Rr64 $RDX $RBP                          # size
    Mov_Ri64 $RAX $NR_read
    SysCall
    Mov_Rr64 $RDI $R14
    Mov_Ri64 $RAX $NR_close
    SysCall
    Sys_End
    Sub_Ri64 $RDI 8                             # [path] -> [ptr, size]
    Mov_Mr64 $RDI 8 $R9
    Mov_Mr64 $RDI 0 $RBP
    Jmp_Rel "vm_loop"
L "fr_fail"
    Sys_End
    Sub_Ri64 $RDI 8
    Xor_Rr32 $RAX $RAX
    Mov_Mr64 $RDI 8 $RAX
    Mov_Mr64 $RDI 0 $RAX
    Jmp_Rel "vm_loop"

# sys 6: nsocket(proto,ipBE,port) -> fd | -errno
L "api_nsocket"
    Lea_Rip $R14; Rip32 "wsa_addr"              # sockaddr_in
    Mov_Mr64Imm $R14 0 0
    Mov_Mr64Imm $R14 8 0
    Mov_Mi8 $R14 0 2                            # AF_INET
    Mov_Rm64 $RAX $RDI 0                        # port
    Bswap_R32 $RAX
    Shr_Ri64 $RAX 16                            # htons
    Mov_Mr8 $R14 2 $RAX
    Shr_Ri64 $RAX 8
    Mov_Mr8 $R14 3 $RAX
    Mov_Rm64 $RAX $RDI 8                        # ip a.b.c.d
    Bswap_R32 $RAX
    Mov_Mr8 $R14 4 $RAX
    Shr_Ri64 $RAX 8; Mov_Mr8 $R14 5 $RAX
    Shr_Ri64 $RAX 8; Mov_Mr8 $R14 6 $RAX
    Shr_Ri64 $RAX 8; Mov_Mr8 $R14 7 $RAX
    Sys_Begin
    Mov_Ri64 $RDI 2                             # AF_INET
    Mov_Rm64 $RSI $R12 16                       # type: proto 1=tcp/2=udp
    Xor_Rr32 $RDX $RDX
    Mov_Ri64 $RAX $NR_socket
    SysCall
    Test_Rr64 $RAX $RAX
    Jcc_Rel $CC_L "ns_fail"                     # rax = -errno
    Mov_Rr64 $R14 $RAX                          # fd
    Mov_Rr64 $RDI $R14
    Lea_Rip $RSI; Rip32 "wsa_addr"
    Mov_Ri64 $RDX 16
    Mov_Ri64 $RAX $NR_connect
    SysCall
    Test_Rr64 $RAX $RAX
    Jcc_Rel $CC_L "ns_conn_fail"
    # SO_RCVTIMEO {60s,0}: read() на мёртвом сокете -> -EAGAIN
    Lea_Rip $R10; Rip32 "wsa_opt"
    Mov_Mr64Imm $R10 0 60                       # tv_sec
    Mov_Mr64Imm $R10 8 0                        # tv_usec
    Mov_Rr64 $RDI $R14
    Mov_Ri64 $RSI 1                             # SOL_SOCKET
    Mov_Ri64 $RDX 20                            # SO_RCVTIMEO
    Mov_Ri64 $R8 16
    Mov_Ri64 $RAX $NR_setsockopt
    SysCall
    Sys_End
    Add_Ri64 $RDI 16                            # [proto,ip,port] -> [fd]
    Mov_Mr64 $RDI 0 $R14
    Jmp_Rel "vm_loop"
L "ns_conn_fail"
    Mov_Rr64 $RBP $RAX                          # спасти -errno
    Mov_Rr64 $RDI $R14
    Mov_Ri64 $RAX $NR_close
    SysCall
    Mov_Rr64 $RAX $RBP
L "ns_fail"
    Sys_End
    Add_Ri64 $RDI 16
    Mov_Mr64 $RDI 0 $RAX                        # -errno
    Jmp_Rel "vm_loop"

# sys 7: nsend(fd,buf,len) -> sent | -errno
L "api_nsend"
    Sys_Begin
    Mov_Rm64 $RDI $R12 16
    Mov_Rm64 $RSI $R12 8
    Mov_Rm64 $RDX $R12 0
    Xor_Rr32 $R10 $R10                          # flags=0
    Xor_Rr32 $R8 $R8                            # addr=NULL
    Xor_Rr32 $R9 $R9
    Mov_Ri64 $RAX $NR_sendto
    SysCall
    Sys_End
    Add_Ri64 $RDI 16
    Mov_Mr64 $RDI 0 $RAX
    Jmp_Rel "vm_loop"

# sys 8: nrecv(fd,buf,max) -> got | -errno (0 = закрыто)
L "api_nrecv"
    Sys_Begin
    Mov_Rm64 $RDI $R12 16
    Mov_Rm64 $RSI $R12 8
    Mov_Rm64 $RDX $R12 0
    Mov_Ri64 $RAX $NR_read                      # read == recv без флагов
    SysCall
    Sys_End
    Add_Ri64 $RDI 16
    Mov_Mr64 $RDI 0 $RAX
    Jmp_Rel "vm_loop"

# sys 9: nclose(fd) -> 0 | -errno
L "api_nclose"
    Sys_Begin
    Mov_Rm64 $RDI $R12 0
    Mov_Ri64 $RAX $NR_close
    SysCall
    Sys_End
    Mov_Mr64 $RDI 0 $RAX
    Jmp_Rel "vm_loop"

# sys 10: nexec(cmd asciiz) -> exitcode  (fork+execve+wait4)
L "api_nexec"
    Sys_Begin
    Mov_Ri64 $RAX $NR_fork
    SysCall
    Test_Rr64 $RAX $RAX
    Jcc_Rel $CC_E "nx_child"
    Mov_Rr64 $RDI $RAX                          # pid
    Lea_Rip $RSI; Rip32 "nx_status"
    Xor_Rr32 $RDX $RDX
    Xor_Rr32 $R10 $R10
    Mov_Ri64 $RAX $NR_wait4
    SysCall
    Lea_Rip $R10; Rip32 "nx_status"
    Mov_Rm32 $RAX $R10 0                        # status
    Shr_Ri64 $RAX 8
    And_Ri64 $RAX 255
    Sys_End
    Mov_Mr64 $RDI 0 $RAX                        # exitcode -> [cmd]
    Jmp_Rel "vm_loop"
L "nx_child"
    Mov_Rm64 $RDI $R12 0                        # cmd
    Lea_Rip $R10; Rip32 "nx_argv"
    Lea_Rip $RAX; Rip32 "nx_sh"
    Mov_Mr64 $R10 0 $RAX
    Lea_Rip $RAX; Rip32 "nx_c"
    Mov_Mr64 $R10 8 $RAX
    Mov_Mr64 $R10 16 $RDI
    Mov_Mr64Imm $R10 24 0
    Lea_Rip $RDI; Rip32 "nx_sh"                 # "/bin/sh"
    Mov_Rr64 $RSI $R10                          # argv
    Xor_Rr32 $RDX $RDX                          # envp = NULL
    Mov_Ri64 $RAX $NR_execve
    SysCall
    Mov_Ri64 $RDI 127                           # execve failed
    Mov_Ri64 $RAX $NR_exit
    SysCall

# sys 11: nsleep(ms)
L "api_nsleep"
    Sys_Begin
    Mov_Rm64 $RAX $R12 0                        # ms
    Mov_Ri64 $RCX 1000
    Xor_Rr32 $RDX $RDX
    Div_R64 $RCX                                # rax=sec rdx=ms
    Lea_Rip $R10; Rip32 "tspec"
    Mov_Mr64 $R10 0 $RAX
    Mov_Ri64 $R8 1000000
    Imul_Rr64 $RDX $R8                          # ms -> ns
    Mov_Mr64 $R10 8 $RDX
    Mov_Rr64 $RDI $R10
    Xor_Rr32 $RSI $RSI
    Mov_Ri64 $RAX $NR_nanosleep
    SysCall
    Sys_End
    Add_Ri64 $RDI 8
    Jmp_Rel "vm_loop"

# sys 12: ntime() -> ms (CLOCK_MONOTONIC)
L "api_ntime"
    Sys_Begin
    Mov_Ri64 $RDI 1                             # CLOCK_MONOTONIC
    Lea_Rip $RSI; Rip32 "tspec"
    Mov_Ri64 $RAX $NR_clock_gettime
    SysCall
    Sys_End
    Lea_Rip $R10; Rip32 "tspec"
    Mov_Rm64 $RAX $R10 0                        # sec
    Mov_Ri64 $RCX 1000
    Imul_Rr64 $RAX $RCX
    Mov_Rr64 $R8 $RAX
    Mov_Rm64 $RAX $R10 8                        # nsec
    Xor_Rr32 $RDX $RDX
    Mov_Ri64 $RCX 1000000
    Div_R64 $RCX                                # nsec/1e6 -> ms
    Add_Rr64 $RAX $R8
    Sub_Ri64 $RDI 8                             # push result
    Mov_Mr64 $RDI 0 $RAX
    Jmp_Rel "vm_loop"

# sys 13: fappend(path, ptr, len)
L "api_fappend"
    Sys_Begin
    Mov_Rm64 $RDI $R12 16                       # path
    Mov_Ri64 $RSI 0x441                         # O_WRONLY|O_CREAT|O_APPEND
    Mov_Ri64 $RDX 420                           # 0644
    Mov_Ri64 $RAX $NR_open
    SysCall
    Mov_Rr64 $R14 $RAX
    Mov_Rm64 $RSI $R12 8
    Mov_Rm64 $RDX $R12 0
    Mov_Rr64 $RDI $R14
    Mov_Ri64 $RAX $NR_write
    SysCall
    Mov_Rr64 $RDI $R14
    Mov_Ri64 $RAX $NR_close
    SysCall
    Sys_End
    Add_Ri64 $RDI 24
    Jmp_Rel "vm_loop"

# sys 14: nlisten(port,backlog) -> fd | -errno
#   socket+bind(0.0.0.0:port)+listen; SO_REUSEADDR для рестарта сервера
L "api_nlisten"
    Lea_Rip $R14; Rip32 "wsa_addr"
    Mov_Mr64Imm $R14 0 0
    Mov_Mr64Imm $R14 8 0
    Mov_Mi8 $R14 0 2                            # AF_INET
    Mov_Rm64 $RAX $RDI 8                        # port
    Bswap_R32 $RAX
    Shr_Ri64 $RAX 16
    Mov_Mr8 $R14 2 $RAX
    Shr_Ri64 $RAX 8
    Mov_Mr8 $R14 3 $RAX                         # INADDR_ANY = 0
    Sys_Begin
    Mov_Ri64 $RDI 2
    Mov_Ri64 $RSI 1                             # SOCK_STREAM
    Xor_Rr32 $RDX $RDX
    Mov_Ri64 $RAX $NR_socket
    SysCall
    Test_Rr64 $RAX $RAX
    Jcc_Rel $CC_L "nl_fail"
    Mov_Rr64 $R14 $RAX                          # fd
    Lea_Rip $R10; Rip32 "wsa_opt"
    Mov_Mr64Imm $R10 0 1                        # int optval = 1
    Mov_Rr64 $RDI $R14
    Mov_Ri64 $RSI 1                             # SOL_SOCKET
    Mov_Ri64 $RDX 2                             # SO_REUSEADDR
    Mov_Ri64 $R8 4
    Mov_Ri64 $RAX $NR_setsockopt
    SysCall
    Mov_Rr64 $RDI $R14
    Lea_Rip $RSI; Rip32 "wsa_addr"
    Mov_Ri64 $RDX 16
    Mov_Ri64 $RAX $NR_bind
    SysCall
    Test_Rr64 $RAX $RAX
    Jcc_Rel $CC_L "nl_failfd"
    Mov_Rr64 $RDI $R14
    Mov_Rm64 $RSI $R12 0                        # backlog
    Mov_Ri64 $RAX $NR_listen
    SysCall
    Test_Rr64 $RAX $RAX
    Jcc_Rel $CC_L "nl_failfd"
    Sys_End
    Add_Ri64 $RDI 8                             # [port,backlog] -> [fd]
    Mov_Mr64 $RDI 0 $R14
    Jmp_Rel "vm_loop"
L "nl_failfd"
    Mov_Rr64 $RBP $RAX                          # -errno
    Mov_Rr64 $RDI $R14
    Mov_Ri64 $RAX $NR_close
    SysCall
    Mov_Rr64 $RAX $RBP
L "nl_fail"
    Sys_End
    Add_Ri64 $RDI 8
    Mov_Mr64 $RDI 0 $RAX
    Jmp_Rel "vm_loop"

# sys 15: naccept(listenfd) -> connfd | -errno
#   блокирующий accept; на connfd — SO_RCVTIMEO 60s
L "api_naccept"
    Sys_Begin
    Mov_Rm64 $RDI $R12 0                        # listen fd
    Xor_Rr32 $RSI $RSI                          # addr = NULL
    Xor_Rr32 $RDX $RDX                          # addrlen = NULL
    Mov_Ri64 $RAX $NR_accept
    SysCall
    Test_Rr64 $RAX $RAX
    Jcc_Rel $CC_L "na_fail"
    Mov_Rr64 $R14 $RAX
    Lea_Rip $R10; Rip32 "wsa_opt"
    Mov_Mr64Imm $R10 0 60                       # tv_sec = 60
    Mov_Mr64Imm $R10 8 0
    Mov_Rr64 $RDI $R14
    Mov_Ri64 $RSI 1                             # SOL_SOCKET
    Mov_Ri64 $RDX 20                            # SO_RCVTIMEO
    Mov_Ri64 $R8 16
    Mov_Ri64 $RAX $NR_setsockopt
    SysCall
    Sys_End
    Mov_Mr64 $RDI 0 $R14
    Jmp_Rel "vm_loop"
L "na_fail"
    Sys_End
    Mov_Mr64 $RDI 0 $RAX                        # -errno
    Jmp_Rel "vm_loop"

# sys 40: httpd_req(port) -> rr | 0
#   один вызов = один запрос. Lazy-listen по порту,
#   accept -> recv в s40_iobuf; rr = [buf,len] в s40_rr. -errno при сбое.
L "api_s40"
    Lea_Rip $R14; Rip32 "g_lfd"
    Mov_Rm64 $R14 $R14 0
    Test_Rr64 $R14 $R14
    Jcc_Rel $CC_NE "s40_acc"
    # --- первый вызов: socket+bind+listen, lfd -> g_lfd ---
    Lea_Rip $R14; Rip32 "wsa_addr"
    Mov_Mr64Imm $R14 0 0
    Mov_Mr64Imm $R14 8 0
    Mov_Mi8 $R14 0 2                            # AF_INET
    Mov_Rm64 $RAX $RDI 0                        # port (единственный аргумент)
    Bswap_R32 $RAX
    Shr_Ri64 $RAX 16
    Mov_Mr8 $R14 2 $RAX
    Shr_Ri64 $RAX 8
    Mov_Mr8 $R14 3 $RAX                         # INADDR_ANY
    Sys_Begin
    Mov_Ri64 $RDI 2                             # AF_INET
    Mov_Ri64 $RSI 1                             # SOCK_STREAM
    Xor_Rr32 $RDX $RDX
    Mov_Ri64 $RAX $NR_socket
    SysCall
    Test_Rr64 $RAX $RAX
    Jcc_Rel $CC_L "s40_fail"
    Mov_Rr64 $R14 $RAX                          # lfd
    Lea_Rip $R10; Rip32 "wsa_opt"
    Mov_Mr64Imm $R10 0 1                        # SO_REUSEADDR
    Mov_Rr64 $RDI $R14
    Mov_Ri64 $RSI 1
    Mov_Ri64 $RDX 2
    Mov_Ri64 $R8 4
    Mov_Ri64 $RAX $NR_setsockopt
    SysCall
    Mov_Rr64 $RDI $R14
    Lea_Rip $RSI; Rip32 "wsa_addr"
    Mov_Ri64 $RDX 16
    Mov_Ri64 $RAX $NR_bind
    SysCall
    Test_Rr64 $RAX $RAX
    Jcc_Rel $CC_L "s40_failfd"
    Mov_Rr64 $RDI $R14
    Mov_Ri64 $RSI 16                            # backlog
    Mov_Ri64 $RAX $NR_listen
    SysCall
    Test_Rr64 $RAX $RAX
    Jcc_Rel $CC_L "s40_failfd"
    Lea_Rip $R10; Rip32 "g_lfd"
    Mov_Mr64 $R10 0 $R14
    Sys_End                                # баланс первого Sys_Begin: rdi=guest-sp
    Jmp_Rel "s40_acc"
L "s40_failfd"
    Mov_Rr64 $RBP $RAX
    Mov_Rr64 $RDI $R14
    Mov_Ri64 $RAX $NR_close
    SysCall
    Mov_Rr64 $RAX $RBP
L "s40_fail"
    Sys_End
    Mov_Mr64 $RDI 0 $RAX                        # -errno (аргумент один)
    Jmp_Rel "vm_loop"
L "s40_acc"
    # --- accept(listenfd) -> connfd ---
    Sys_Begin
    Lea_Rip $RAX; Rip32 "g_lfd"
    Mov_Rm64 $RDI $RAX 0
    Xor_Rr32 $RSI $RSI
    Xor_Rr32 $RDX $RDX
    Mov_Ri64 $RAX $NR_accept
    SysCall
    Test_Rr64 $RAX $RAX
    Jcc_Rel $CC_L "s40_fail"
    Mov_Rr64 $R14 $RAX                          # connfd
    Lea_Rip $R10; Rip32 "g_cfd"
    Mov_Mr64 $R10 0 $R14
    Lea_Rip $R10; Rip32 "wsa_opt"
    Mov_Mr64Imm $R10 0 60                       # SO_RCVTIMEO 60s
    Mov_Mr64Imm $R10 8 0
    Mov_Rr64 $RDI $R14
    Mov_Ri64 $RSI 1
    Mov_Ri64 $RDX 20
    Mov_Ri64 $R8 16
    Mov_Ri64 $RAX $NR_setsockopt
    SysCall
    # --- recv(connfd, s40_iobuf, 64K) ---
    Mov_Rr64 $RDI $R14
    Lea_Rip $RSI; Rip32 "s40_iobuf"
    Mov_Ri64 $RDX 65536
    Mov_Ri64 $RAX $NR_read
    SysCall
    Test_Rr64 $RAX $RAX
    Jcc_Rel $CC_L "s40_fail"
    Lea_Rip $R10; Rip32 "s40_rr"
    Lea_Rip $R8; Rip32 "s40_iobuf"
    Mov_Mr64 $R10 0 $R8                         # rr[0] = buf
    Mov_Mr64 $R10 8 $RAX                        # rr[8] = len
    Sys_End
    Lea_Rip $RAX; Rip32 "s40_rr"
    Mov_Mr64 $RDI 0 $RAX                        # -> [port] (на месте аргумента)
    Jmp_Rel "vm_loop"

# sys 16: nargv() -> ptr — исходный Linux-стек: [argc][argv0][argv1]...
L "api_nargv"
    Lea_Rip $RAX; Rip32 "g_abirsp"
    Mov_Rm64 $RAX $RAX 0
    Sub_Ri64 $RDI 8
    Mov_Mr64 $RDI 0 $RAX
    Jmp_Rel "vm_loop"

# sys 41: httpd_resp(ptr,len) -> sent | -errno
#   отправить ответ на последнее соединение и закрыть его.
L "api_s41"
    Sys_Begin
    Lea_Rip $R14; Rip32 "g_cfd"
    Mov_Rm64 $R14 $R14 0                        # connfd
    Mov_Rr64 $RDI $R14
    Mov_Rm64 $RSI $R12 8                        # ptr
    Mov_Rm64 $RDX $R12 0                        # len
    Xor_Rr32 $R10 $R10
    Xor_Rr32 $R8 $R8
    Xor_Rr32 $R9 $R9
    Mov_Ri64 $RAX $NR_sendto
    SysCall
    Mov_Rr64 $RBP $RAX                          # sent
    Mov_Rr64 $RDI $R14
    Mov_Ri64 $RAX $NR_close
    SysCall
    Mov_Rr64 $RAX $RBP
    Sys_End
    Add_Ri64 $RDI 16                            # [ptr,len] -> [sent]
    Mov_Mr64 $RDI 0 $RAX
    Jmp_Rel "vm_loop"

# ============================================================
#  таблицы
# ============================================================
declare -A OPS=(
    [0x00]=op_halt  [0x01]=op_pushi [0x02]=op_pushb [0x03]=op_pushd
    [0x04]=op_pop   [0x05]=op_dup   [0x06]=op_swap  [0x07]=op_over
    [0x10]=op_add   [0x11]=op_sub   [0x12]=op_mul   [0x13]=op_div
    [0x14]=op_mod   [0x15]=op_neg   [0x16]=op_and   [0x17]=op_or
    [0x18]=op_xor   [0x19]=op_not
    [0x1A]=op_eq    [0x1B]=op_ne    [0x1C]=op_lt    [0x1D]=op_le
    [0x1E]=op_gt    [0x1F]=op_ge
    [0x20]=op_jmp   [0x21]=op_jz    [0x22]=op_jnz
    [0x23]=op_call  [0x24]=op_ret
    [0x28]=op_ld8   [0x29]=op_ld64  [0x2A]=op_st8   [0x2B]=op_st64
    [0x2C]=op_ld32  [0x2D]=op_st32  [0x2E]=op_ld16  [0x2F]=op_st16
    [0x30]=op_sys   [0x31]=op_shl   [0x32]=op_shr
    [0x33]=op_enter [0x34]=op_ldf   [0x35]=op_stf   [0x36]=op_leave
    [0x37]=op_lea   [0x38]=op_pusha
    [0x40]=op_hw    [0x41]=op_hw    [0x42]=op_hw    [0x43]=op_hw
    [0x44]=op_hw    [0x45]=op_hw    [0x46]=op_hw
    [0x47]=op_hw    [0x48]=op_hw    [0x49]=op_hw    [0x4A]=op_hw
    [0x50]=op_fadd  [0x51]=op_fsub  [0x52]=op_fmul  [0x53]=op_fdiv
    [0x54]=op_feq   [0x55]=op_fne   [0x56]=op_flt   [0x57]=op_fle
    [0x58]=op_fgt   [0x59]=op_fge   [0x5A]=op_i2f   [0x5B]=op_f2i
)
B 0 0 0 0 0 0 0 0                                # выравнивание таблицы
while (( ${#C[@]} & 7 )); do B 0; done
L "dispatch"
for i in $(seq 0 255); do
    k=$(printf '0x%02X' "$i")
    if [ -n "${OPS[$k]+x}" ]; then Abs64 "${OPS[$k]}"; else Abs64 "op_bad"; fi
done
L "sys_tab"
for i in $(seq 0 41); do
    case $i in
        0)  Abs64 'sys_exit';;
        1)  Abs64 'api_print';;
        2)  Abs64 'api_pint';;
        3)  Abs64 'api_alloc';;
        4)  Abs64 'api_fwrite';;
        5)  Abs64 'api_fread';;
        6)  Abs64 'api_nsocket';;
        7)  Abs64 'api_nsend';;
        8)  Abs64 'api_nrecv';;
        9)  Abs64 'api_nclose';;
        10) Abs64 'api_nexec';;
        11) Abs64 'api_nsleep';;
        12) Abs64 'api_ntime';;
        13) Abs64 'api_fappend';;
        14) Abs64 'api_nlisten';;
        15) Abs64 'api_naccept';;
        16) Abs64 'api_nargv';;
        19) Abs64 'api_gok';;
        20) Abs64 'api_gtexp0';;
        21) Abs64 'api_gmesh0';;
        40) Abs64 'api_s40';;
        41) Abs64 'api_s41';;
        *)  Abs64 'op_bad';;
    esac
done

# ============================================================
#  данные (секция кода — RWX, здесь mutable)
# ============================================================
L "g_heapp";   U64 0
L "wsa_addr";  B 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0     # sockaddr_in
L "wsa_opt";   B 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0     # optval/timeval
L "tspec";     B 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0     # timespec
L "nx_status"; B 0 0 0 0 0 0 0 0
L "nx_argv";   B 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0
L "s_initnb";  B 0x69 0x6E 0x69 0x74 0x2E 0x6E 0x62 0x00   # "init.nb"
L "nx_sh";     B 0x2F 0x62 0x69 0x6E 0x2F 0x73 0x68 0x00   # "/bin/sh"
L "nx_c";      B 0x2D 0x63 0x00                            # "-c"
while (( ${#C[@]} & 3 )); do B 0; done
L "pathbuf";   for i in $(seq 520); do B 0; done
L "itobuf";    B 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0
L "itobuf_end"
L "g_lfd";     U64 0
L "g_cfd";     U64 0
L "s40_rr";    B 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0
L "g_abirsp";  U64 0
if [ -n "${EMBED:-}" ]; then
    L "payload"
    B $(od -An -v -tu1 "$EMBED")
    L "payload_end"
fi

# ============================================================
#  bss (memsz > filesz — нулевая память ядра)
# ============================================================
Bss_Label 'filebuf'   $((16 * 1024 * 1024))
Bss_Label 'vstack'    0x100000
Bss_Label 'heap'      $((336 * 1024 * 1024))
Bss_Label 's40_iobuf' 65536

# ============================================================
#  резолв фиксапов (bss-метки = за концом кода) — resolve_code в x64.sh
# ============================================================
resolve_code $TVA
CODE_N=${#C[@]}

# ============================================================
#  сборка ELF64 (x86_64)
# ============================================================
filesz=$((HDRSZ + CODE_N))
memsz=$((filesz + BSS_TOTAL))
entry=$TVA                        # _start — первый байт кода

declare -a ELF=()
EB()  { local x; for x in "$@"; do ELF+=($((x & 0xFF))); done; }
E16() { local v=$1 i; for i in 0 1; do EB $(( (v >> (8*i)) & 0xFF )); done; }
E32() { local v=$1 i; for i in 0 1 2 3; do EB $(( (v >> (8*i)) & 0xFF )); done; }
E64() { local v=$1 i; for i in 0 1 2 3 4 5 6 7; do EB $(( (v >> (8*i)) & 0xFF )); done; }

# e_ident
EB 0x7F 0x45 0x4C 0x46                # \x7fELF
EB 2 1 1 0                            # 64-bit, LE, ver1, sysv
EB 0 0 0 0 0 0 0 0
E16 2                                 # ET_EXEC
E16 0x3E                              # EM_X86_64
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

while (( ${#ELF[@]} < HDRSZ )); do EB 0; done
ELF+=("${C[@]}")

# запись: собираем \xNN-строку и пишем одним printf %b
printf -v hexout '\\x%02x' "${ELF[@]}"
printf '%b' "$hexout" > "$OUT"
chmod +x "$OUT"
echo "nbyte_x64lin: ${#ELF[@]} байт, код=$CODE_N, bss=$BSS_TOTAL -> $OUT"
