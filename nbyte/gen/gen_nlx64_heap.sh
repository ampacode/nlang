#!/usr/bin/env bash
# gen_nlx64_heap.sh — .nb -> нативный x64 ELF (nlx64: байткод
# транслируется в машинный код, VM не нужна).
# Запуск: ./gen_nlx64_heap.sh in.nb out  [HEAP_MB=336]
#
# Семантика: rdi = стек данных, r13 = fp кадра, rsp = стек вызовов.
# sys N -> call api_N. Переходы rel32 -> нативные jmp на метки pc_<off>.
set -u
cd "$(dirname "$0")"
IN="${1:?usage: gen_nlx64.sh in.nb out}"
OUT="${2:?usage: gen_nlx64.sh in.nb out}"

. ./x64.sh

# ============ декод .nb: hex-текст -> байты ============
HEX="$(sed 's/;.*//; s/#.*//' "$IN" | tr -d ' \t\r\n')"
declare -a BIN=()
for ((i=0; i<${#HEX}; i+=2)); do BIN+=($((16#${HEX:i:2}))); done
N=${#BIN[@]}
b32() { echo $(( BIN[$1] | (BIN[$1+1]<<8) | (BIN[$1+2]<<16) | (BIN[$1+3]<<24) )); }
b64() { local v=0 i; for i in 0 1 2 3 4 5 6 7; do v=$(( v | (BIN[$1+i]<<(8*i)) )); done; echo $v; }
s32() { local v; v=$(b32 "$1"); if ((v >= 2147483648)); then v=$((v - 4294967296)); fi; echo $v; }

((${BIN[0]} == 0x4E && ${BIN[1]} == 0x42)) || { echo "nlx64: не .nb файл"; exit 1; }
CSZ=$(b32 4); DSZ=$(b32 8)
CODE0=12; DATA0=$((12 + CSZ))

# linux x86_64 syscall numbers
NR_read=0; NR_write=1; NR_open=2; NR_close=3; NR_lseek=8
NR_mmap=9; NR_nanosleep=35; NR_socket=41; NR_connect=42
NR_accept=43; NR_sendto=44; NR_bind=49; NR_listen=50
NR_setsockopt=54; NR_fork=57; NR_execve=59; NR_exit=60
NR_wait4=61; NR_clock_gettime=228

SysCall() { U8 0x0F 0x05; }
Sys_Begin() { Mov_Rr64 $R12 $RDI; Push_R64 $RSI; }
Sys_End()   { Mov_Rr64 $RDI $R12; Pop_R64 $RSI; }
Bswap_R32() { local r=$1; if ((r >= 8)); then REX 0 0 0 1; fi; U8 0x0F $(( 0xC8 + (r & 7) )); }
declare -A BSS

BASE=0x400000; HDRSZ=0x78; TVA=$((BASE + HDRSZ))
BSS_TOTAL=0
Bss_Label() { BSS[$1]=$BSS_TOTAL; BSS_TOTAL=$((BSS_TOTAL + $2)); }

# ============================================================
#  _start — rdi = вершина стека, прыжок на pc_0
# ============================================================
L "_start"
    Lea_Rip $R10; Rip32 "g_abirsp"
    Mov_Mr64 $R10 0 $RSP
    Lea_Rip $RDI; Rip32 "vstack"
    Mov_Ri64 $RAX 0x100000
    Add_Rr64 $RDI $RAX
    Xor_Rr32 $RSI $RSI
    Xor_Rr32 $R13 $R13
    Jmp_Rel "pc_0"

# ============================================================
#  api_* — sys-примитивы (порт gen_x64vm.sh, vm_loop -> ret)
# ============================================================
L "api_exit0"; Xor_Rr32 $RCX $RCX
L "api_exit"
    Mov_Rr64 $RDI $RCX
    Mov_Ri64 $RAX $NR_exit
    SysCall
L "op_bad"; Mov_Ri32 $RCX 4; Jmp_Rel "api_exit"
L "op_hw";  Mov_Ri32 $RCX 10; Jmp_Rel "api_exit"

# sys 0: exit(code)
L "sys_exit"
    Mov_Rm64 $RDI $RDI 0
    Mov_Ri64 $RAX $NR_exit
    SysCall

# sys 1: print(ptr,len)
L "api_print"
    Sys_Begin
    Mov_Rm64 $RSI $R12 8
    Mov_Rm64 $RDX $R12 0
    Mov_Ri64 $RDI 1
    Mov_Ri64 $RAX $NR_write
    SysCall
    Sys_End
    Add_Ri64 $RDI 16
    Ret

# sys 2: pint(val) — десятичное в stdout (itoa в itobuf)
L "api_pint"
    Mov_Rm64 $RAX $RDI 0; Add_Ri64 $RDI 8
    Xor_Rr32 $R8 $R8
    Test_Rr64 $RAX $RAX
    Jcc_S 9 "pn_pos"                           # jns
    Neg_R64 $RAX; Mov_Ri32 $R8 1
L "pn_pos"
    Lea_Rip $RCX; Rip32 "itobuf_end"           # пишем с конца
    Mov_Ri64 $R10 10
L "pn_loop"
    Xor_Rr32 $RDX $RDX
    Div_R64 $R10                               # rax=q rdx=rem
    Add_Ri64 $RDX 48
    Dec_R64 $RCX
    Mov_Mr8 $RCX 0 $RDX
    Test_Rr64 $RAX $RAX
    Jcc_S $CC_NE "pn_loop"
    Test_Rr64 $R8 $R8
    Jcc_S $CC_E "pn_nosign"
    Dec_R64 $RCX
    Mov_Mi8 $RCX 0 45                          # '-'
L "pn_nosign"
    Lea_Rip $R8; Rip32 "itobuf_end"
    Sub_Rr64 $R8 $RCX                          # len = end - ptr
    Sys_Begin
    Mov_Ri64 $RDI 1
    Mov_Rr64 $RSI $RCX
    Mov_Rr64 $RDX $R8
    Mov_Ri64 $RAX $NR_write
    SysCall
    Sys_End
    Ret

# sys 3: alloc(size) -> ptr — bump-heap в bss 'heap'
L "api_alloc"
    Mov_Rm64 $RAX $RDI 0                       # size
    Add_Ri64 $RAX 15
    And_Ri64 $RAX -16                          # выравнивание 16
    Lea_Rip $R10; Rip32 "g_heapp"
    Mov_Rm64 $RCX $R10 0
    Test_Rr64 $RCX $RCX
    Jcc_Rel $CC_NE "al_have"
    Lea_Rip $RCX; Rip32 "heap"
L "al_have"
    Add_Rr64 $RCX $RAX                         # new heapp
    Mov_Mr64 $R10 0 $RCX
    Sub_Rr64 $RCX $RAX                         # old = result
    Mov_Mr64 $RDI 0 $RCX                       # на месте аргумента
    Ret

# sys 4: fwrite(path,ptr,len)
L "api_fwrite"
    Sys_Begin
    Mov_Rm64 $RDI $R12 16                      # path
    Mov_Ri64 $RSI 0x241                        # O_WRONLY|O_CREAT|O_TRUNC
    Mov_Ri64 $RDX 420                          # 0644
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
    Ret

# sys 5: fread(path) -> ptr size  (buf из bump-heap)
L "api_fread"
    Sys_Begin
    Mov_Rm64 $RDI $R12 0                       # path
    Xor_Rr32 $RSI $RSI                         # O_RDONLY
    Xor_Rr32 $RDX $RDX
    Mov_Ri64 $RAX $NR_open
    SysCall
    Test_Rr64 $RAX $RAX
    Jcc_Rel $CC_L "fr_fail"                    # нет файла -> [0,0]
    Mov_Rr64 $R14 $RAX                         # fd
    Mov_Rr64 $RDI $R14
    Xor_Rr32 $RSI $RSI
    Mov_Ri64 $RDX 2                            # SEEK_END
    Mov_Ri64 $RAX $NR_lseek
    SysCall
    Mov_Rr64 $RBP $RAX                         # rbp = size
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
    Mov_Rr64 $RSI $R9                          # buf
    Mov_Rr64 $RDX $RBP                         # size
    Mov_Ri64 $RAX $NR_read
    SysCall
    Mov_Rr64 $RDI $R14
    Mov_Ri64 $RAX $NR_close
    SysCall
    Sys_End
    Sub_Ri64 $RDI 8                            # [path] -> [ptr, size]
    Mov_Mr64 $RDI 8 $R9
    Mov_Mr64 $RDI 0 $RBP
    Ret
L "fr_fail"
    Sys_End
    Sub_Ri64 $RDI 8
    Xor_Rr32 $RAX $RAX
    Mov_Mr64 $RDI 8 $RAX
    Mov_Mr64 $RDI 0 $RAX
    Ret

# sys 6: nsock(proto,ip,port) -> fd | -errno
L "api_nsocket"
    Lea_Rip $R14; Rip32 "wsa_addr"
    Mov_Mr64Imm $R14 0 0
    Mov_Mr64Imm $R14 8 0
    Mov_Mi8 $R14 0 2
    Mov_Rm64 $RAX $RDI 0                       # port
    Bswap_R32 $RAX
    Shr_Ri64 $RAX 16                           # htons
    Mov_Mr8 $R14 2 $RAX
    Shr_Ri64 $RAX 8
    Mov_Mr8 $R14 3 $RAX
    Mov_Rm64 $RAX $RDI 8                       # ip a.b.c.d
    Bswap_R32 $RAX
    Mov_Mr8 $R14 4 $RAX
    Shr_Ri64 $RAX 8; Mov_Mr8 $R14 5 $RAX
    Shr_Ri64 $RAX 8; Mov_Mr8 $R14 6 $RAX
    Shr_Ri64 $RAX 8; Mov_Mr8 $R14 7 $RAX
    Sys_Begin
    Mov_Ri64 $RDI 2                            # AF_INET
    Mov_Rm64 $RSI $R12 16                      # type: proto 1=tcp/2=udp
    Xor_Rr32 $RDX $RDX
    Mov_Ri64 $RAX $NR_socket
    SysCall
    Test_Rr64 $RAX $RAX
    Jcc_Rel $CC_L "ns_fail"
    Mov_Rr64 $R14 $RAX
    Mov_Rr64 $RDI $R14
    Lea_Rip $RSI; Rip32 "wsa_addr"
    Mov_Ri64 $RDX 16
    Mov_Ri64 $RAX $NR_connect
    SysCall
    Test_Rr64 $RAX $RAX
    Jcc_Rel $CC_L "ns_conn_fail"
    Lea_Rip $R10; Rip32 "wsa_opt"
    Mov_Mr64Imm $R10 0 60
    Mov_Mr64Imm $R10 8 0
    Mov_Rr64 $RDI $R14
    Mov_Ri64 $RSI 1
    Mov_Ri64 $RDX 20
    Mov_Ri64 $R8 16
    Mov_Ri64 $RAX $NR_setsockopt
    SysCall
    Sys_End
    Add_Ri64 $RDI 16
    Mov_Mr64 $RDI 0 $R14
    Ret
L "ns_conn_fail"
    Mov_Rr64 $RBP $RAX
    Mov_Rr64 $RDI $R14
    Mov_Ri64 $RAX $NR_close
    SysCall
    Mov_Rr64 $RAX $RBP
L "ns_fail"
    Sys_End
    Add_Ri64 $RDI 16
    Mov_Mr64 $RDI 0 $RAX
    Ret

# sys 7: nsend(fd,buf,len) -> sent | -errno
L "api_nsend"
    Sys_Begin
    Mov_Rm64 $RDI $R12 16
    Mov_Rm64 $RSI $R12 8
    Mov_Rm64 $RDX $R12 0
    Xor_Rr32 $R10 $R10
    Xor_Rr32 $R8 $R8
    Xor_Rr32 $R9 $R9
    Mov_Ri64 $RAX $NR_sendto
    SysCall
    Sys_End
    Add_Ri64 $RDI 16
    Mov_Mr64 $RDI 0 $RAX
    Ret

# sys 8: nrecv(fd,buf,max) -> got | -errno (0 = закрыто)
L "api_nrecv"
    Sys_Begin
    Mov_Rm64 $RDI $R12 16
    Mov_Rm64 $RSI $R12 8
    Mov_Rm64 $RDX $R12 0
    Mov_Ri64 $RAX $NR_read
    SysCall
    Sys_End
    Add_Ri64 $RDI 16
    Mov_Mr64 $RDI 0 $RAX
    Ret

# sys 9: nclose(fd) -> 0 | -errno
L "api_nclose"
    Sys_Begin
    Mov_Rm64 $RDI $R12 0
    Mov_Ri64 $RAX $NR_close
    SysCall
    Sys_End
    Mov_Mr64 $RDI 0 $RAX
    Ret

# sys 10: nexec(cmd asciiz) -> exitcode  (fork+execve+wait4)
L "api_nexec"
    Sys_Begin
    Mov_Ri64 $RAX $NR_fork
    SysCall
    Test_Rr64 $RAX $RAX
    Jcc_Rel $CC_E "nx_child"
    Mov_Rr64 $RDI $RAX
    Lea_Rip $RSI; Rip32 "nx_status"
    Xor_Rr32 $RDX $RDX
    Xor_Rr32 $R10 $R10
    Mov_Ri64 $RAX $NR_wait4
    SysCall
    Lea_Rip $R10; Rip32 "nx_status"
    Mov_Rm32 $RAX $R10 0
    Shr_Ri64 $RAX 8
    And_Ri64 $RAX 255
    Sys_End
    Mov_Mr64 $RDI 0 $RAX
    Ret
L "nx_child"
    Mov_Rm64 $RDI $R12 0
    Lea_Rip $R10; Rip32 "nx_argv"
    Lea_Rip $RAX; Rip32 "nx_sh"
    Mov_Mr64 $R10 0 $RAX
    Lea_Rip $RAX; Rip32 "nx_c"
    Mov_Mr64 $R10 8 $RAX
    Mov_Mr64 $R10 16 $RDI
    Mov_Mr64Imm $R10 24 0
    Lea_Rip $RDI; Rip32 "nx_sh"
    Mov_Rr64 $RSI $R10
    Xor_Rr32 $RDX $RDX
    Mov_Ri64 $RAX $NR_execve
    SysCall
    Mov_Ri64 $RDI 127
    Mov_Ri64 $RAX $NR_exit
    SysCall

# sys 11: nsleep(ms)
L "api_nsleep"
    Sys_Begin
    Mov_Rm64 $RAX $R12 0
    Mov_Ri64 $RCX 1000
    Xor_Rr32 $RDX $RDX
    Div_R64 $RCX
    Lea_Rip $R10; Rip32 "tspec"
    Mov_Mr64 $R10 0 $RAX
    Mov_Ri64 $R8 1000000
    Imul_Rr64 $RDX $R8
    Mov_Mr64 $R10 8 $RDX
    Mov_Rr64 $RDI $R10
    Xor_Rr32 $RSI $RSI
    Mov_Ri64 $RAX $NR_nanosleep
    SysCall
    Sys_End
    Add_Ri64 $RDI 8
    Ret

# sys 12: ntime() -> ms (CLOCK_MONOTONIC)
L "api_ntime"
    Sys_Begin
    Mov_Ri64 $RDI 1
    Lea_Rip $RSI; Rip32 "tspec"
    Mov_Ri64 $RAX $NR_clock_gettime
    SysCall
    Sys_End
    Lea_Rip $R10; Rip32 "tspec"
    Mov_Rm64 $RAX $R10 0
    Mov_Ri64 $RCX 1000
    Imul_Rr64 $RAX $RCX
    Mov_Rr64 $R8 $RAX
    Mov_Rm64 $RAX $R10 8
    Xor_Rr32 $RDX $RDX
    Mov_Ri64 $RCX 1000000
    Div_R64 $RCX
    Add_Rr64 $RAX $R8
    Sub_Ri64 $RDI 8
    Mov_Mr64 $RDI 0 $RAX
    Ret

# sys 13: fappend(path, ptr, len)
L "api_fappend"
    Sys_Begin
    Mov_Rm64 $RDI $R12 16
    Mov_Ri64 $RSI 0x441                        # O_WRONLY|O_CREAT|O_APPEND
    Mov_Ri64 $RDX 420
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
    Ret

# sys 14: nlisten(port,backlog) -> fd | -errno
L "api_nlisten"
    Lea_Rip $R14; Rip32 "wsa_addr"
    Mov_Mr64Imm $R14 0 0
    Mov_Mr64Imm $R14 8 0
    Mov_Mi8 $R14 0 2
    Mov_Rm64 $RAX $RDI 8                       # port
    Bswap_R32 $RAX
    Shr_Ri64 $RAX 16
    Mov_Mr8 $R14 2 $RAX
    Shr_Ri64 $RAX 8
    Mov_Mr8 $R14 3 $RAX
    Sys_Begin
    Mov_Ri64 $RDI 2
    Mov_Ri64 $RSI 1
    Xor_Rr32 $RDX $RDX
    Mov_Ri64 $RAX $NR_socket
    SysCall
    Test_Rr64 $RAX $RAX
    Jcc_Rel $CC_L "nl_fail"
    Mov_Rr64 $R14 $RAX
    Lea_Rip $R10; Rip32 "wsa_opt"
    Mov_Mr64Imm $R10 0 1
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
    Jcc_Rel $CC_L "nl_failfd"
    Mov_Rr64 $RDI $R14
    Mov_Rm64 $RSI $R12 0                       # backlog
    Mov_Ri64 $RAX $NR_listen
    SysCall
    Test_Rr64 $RAX $RAX
    Jcc_Rel $CC_L "nl_failfd"
    Sys_End
    Add_Ri64 $RDI 8
    Mov_Mr64 $RDI 0 $R14
    Ret
L "nl_failfd"
    Mov_Rr64 $RBP $RAX
    Mov_Rr64 $RDI $R14
    Mov_Ri64 $RAX $NR_close
    SysCall
    Mov_Rr64 $RAX $RBP
L "nl_fail"
    Sys_End
    Add_Ri64 $RDI 8
    Mov_Mr64 $RDI 0 $RAX
    Ret

# sys 15: naccept(listenfd) -> connfd | -errno
L "api_naccept"
    Sys_Begin
    Mov_Rm64 $RDI $R12 0
    Xor_Rr32 $RSI $RSI
    Xor_Rr32 $RDX $RDX
    Mov_Ri64 $RAX $NR_accept
    SysCall
    Test_Rr64 $RAX $RAX
    Jcc_Rel $CC_L "na_fail"
    Mov_Rr64 $R14 $RAX
    Lea_Rip $R10; Rip32 "wsa_opt"
    Mov_Mr64Imm $R10 0 60
    Mov_Mr64Imm $R10 8 0
    Mov_Rr64 $RDI $R14
    Mov_Ri64 $RSI 1
    Mov_Ri64 $RDX 20
    Mov_Ri64 $R8 16
    Mov_Ri64 $RAX $NR_setsockopt
    SysCall
    Sys_End
    Mov_Mr64 $RDI 0 $R14
    Ret
L "na_fail"
    Sys_End
    Mov_Mr64 $RDI 0 $RAX
    Ret

# sys 16: nargv() -> ptr  ([argc][argv0][argv1]... исходный ABI-стек)
L "api_nargv"
    Lea_Rip $RAX; Rip32 "g_abirsp"
    Mov_Rm64 $RAX $RAX 0
    Sub_Ri64 $RDI 8
    Mov_Mr64 $RDI 0 $RAX
    Ret

# sys 40: httpd_req(port) -> rr | -errno   (lazy listen+accept+recv)
L "api_s40"
    Lea_Rip $R14; Rip32 "g_lfd"
    Mov_Rm64 $R14 $R14 0
    Test_Rr64 $R14 $R14
    Jcc_Rel $CC_NE "s40_acc"
    Lea_Rip $R14; Rip32 "wsa_addr"
    Mov_Mr64Imm $R14 0 0
    Mov_Mr64Imm $R14 8 0
    Mov_Mi8 $R14 0 2
    Mov_Rm64 $RAX $RDI 0                       # port
    Bswap_R32 $RAX
    Shr_Ri64 $RAX 16
    Mov_Mr8 $R14 2 $RAX
    Shr_Ri64 $RAX 8
    Mov_Mr8 $R14 3 $RAX
    Sys_Begin
    Mov_Ri64 $RDI 2
    Mov_Ri64 $RSI 1
    Xor_Rr32 $RDX $RDX
    Mov_Ri64 $RAX $NR_socket
    SysCall
    Test_Rr64 $RAX $RAX
    Jcc_Rel $CC_L "s40_fail"
    Mov_Rr64 $R14 $RAX
    Lea_Rip $R10; Rip32 "wsa_opt"
    Mov_Mr64Imm $R10 0 1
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
    Mov_Ri64 $RSI 16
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
    Mov_Mr64 $RDI 0 $RAX
    Ret
L "s40_acc"
    Sys_Begin
    Lea_Rip $RAX; Rip32 "g_lfd"
    Mov_Rm64 $RDI $RAX 0
    Xor_Rr32 $RSI $RSI
    Xor_Rr32 $RDX $RDX
    Mov_Ri64 $RAX $NR_accept
    SysCall
    Test_Rr64 $RAX $RAX
    Jcc_Rel $CC_L "s40_fail"
    Mov_Rr64 $R14 $RAX
    Lea_Rip $R10; Rip32 "g_cfd"
    Mov_Mr64 $R10 0 $R14
    Lea_Rip $R10; Rip32 "wsa_opt"
    Mov_Mr64Imm $R10 0 60
    Mov_Mr64Imm $R10 8 0
    Mov_Rr64 $RDI $R14
    Mov_Ri64 $RSI 1
    Mov_Ri64 $RDX 20
    Mov_Ri64 $R8 16
    Mov_Ri64 $RAX $NR_setsockopt
    SysCall
    Mov_Rr64 $RDI $R14
    Lea_Rip $RSI; Rip32 "s40_iobuf"
    Mov_Ri64 $RDX 65536
    Mov_Ri64 $RAX $NR_read
    SysCall
    Test_Rr64 $RAX $RAX
    Jcc_Rel $CC_L "s40_fail"
    Lea_Rip $R10; Rip32 "s40_rr"
    Lea_Rip $R8; Rip32 "s40_iobuf"
    Mov_Mr64 $R10 0 $R8
    Mov_Mr64 $R10 8 $RAX
    Sys_End
    Lea_Rip $RAX; Rip32 "s40_rr"
    Mov_Mr64 $RDI 0 $RAX
    Ret

# sys 41: httpd_resp(ptr,len) -> sent | -errno   (send + close)
L "api_s41"
    Sys_Begin
    Lea_Rip $R14; Rip32 "g_cfd"
    Mov_Rm64 $R14 $R14 0
    Mov_Rr64 $RDI $R14
    Mov_Rm64 $RSI $R12 8
    Mov_Rm64 $RDX $R12 0
    Xor_Rr32 $R10 $R10
    Xor_Rr32 $R8 $R8
    Xor_Rr32 $R9 $R9
    Mov_Ri64 $RAX $NR_sendto
    SysCall
    Mov_Rr64 $RBP $RAX
    Mov_Rr64 $RDI $R14
    Mov_Ri64 $RAX $NR_close
    SysCall
    Mov_Rr64 $RAX $RBP
    Sys_End
    Add_Ri64 $RDI 16
    Mov_Mr64 $RDI 0 $RAX
    Ret

# ============================================================
#  трансляция .nb -> x64: метки pc_<off> на каждую инструкцию
# ============================================================
SYSNAME() { case $1 in
    0) echo sys_exit;; 1) echo api_print;; 2) echo api_pint;;
    3) echo api_alloc;; 4) echo api_fwrite;; 5) echo api_fread;;
    6) echo api_nsocket;; 7) echo api_nsend;; 8) echo api_nrecv;;
    9) echo api_nclose;; 10) echo api_nexec;; 11) echo api_nsleep;;
    12) echo api_ntime;; 13) echo api_fappend;; 14) echo api_nlisten;;
    15) echo api_naccept;; 16) echo api_nargv;;
    40) echo api_s40;; 41) echo api_s41;;
    *) echo op_bad;; esac; }

# push rax на стек данных
PUSH() { Sub_Ri64 $RDI 8; Mov_Mr64 $RDI 0 $RAX; }
# два операнда: rdx=b(top) rax=a -> rdi освобожден (top=a-ячейка)
BIN() { Mov_Rm64 $RDX $RDI 0; Mov_Rm64 $RAX $RDI 8; Add_Ri64 $RDI 16; }
BINP() { Sub_Ri64 $RDI 8; Mov_Mr64 $RDI 0 $RAX; }        # положить a-результат

pc=0
while ((pc < CSZ)); do
    L "pc_$pc"
    printf -v op '0x%02X' "${BIN[$((CODE0+pc))]}"
    case $op in
        0x00) Xor_Rr32 $RCX $RCX; Jmp_Rel "api_exit"; pc=$((pc+1));;
        0x01) v=$(b64 $((CODE0+pc+1))); Mov_Ri64 $RAX $v; PUSH; pc=$((pc+9));;
        0x02) v=${BIN[$((CODE0+pc+1))]}; ((v>=128)) && v=$((v-256))
              Mov_Ri64 $RAX $v; PUSH; pc=$((pc+2));;
        0x03) off=$(b32 $((CODE0+pc+1)))
              Lea_Rip $RAX; Rip32 "gdata"; ((off!=0)) && Add_Ri64 $RAX $off
              PUSH; pc=$((pc+5));;
        0x04) Add_Ri64 $RDI 8; pc=$((pc+1));;
        0x05) Mov_Rm64 $RAX $RDI 0; PUSH; pc=$((pc+1));;
        0x06) Mov_Rm64 $RAX $RDI 0; Mov_Rm64 $RCX $RDI 8
              Mov_Mr64 $RDI 0 $RCX; Mov_Mr64 $RDI 8 $RAX; pc=$((pc+1));;
        0x07) Mov_Rm64 $RAX $RDI 8; PUSH; pc=$((pc+1));;
        0x10) BIN; Add_Rr64 $RAX $RDX; BINP; pc=$((pc+1));;
        0x11) BIN; Sub_Rr64 $RAX $RDX; BINP; pc=$((pc+1));;
        0x12) BIN; Imul_Rr64 $RAX $RDX; BINP; pc=$((pc+1));;
        0x13) BIN; Mov_Rr64 $RCX $RDX; Cqo; Idiv_R64 $RCX; BINP; pc=$((pc+1));;
        0x14) BIN; Mov_Rr64 $RCX $RDX; Cqo; Idiv_R64 $RCX
              Mov_Rr64 $RAX $RDX; BINP; pc=$((pc+1));;
        0x15) Mov_Rm64 $RAX $RDI 0; Neg_R64 $RAX; Mov_Mr64 $RDI 0 $RAX; pc=$((pc+1));;
        0x16) BIN; And_Rr64 $RAX $RDX; BINP; pc=$((pc+1));;
        0x17) BIN; Or_Rr64 $RAX $RDX; BINP; pc=$((pc+1));;
        0x18) BIN; Xor_Rr64 $RAX $RDX; BINP; pc=$((pc+1));;
        0x19) Mov_Rm64 $RAX $RDI 0; Not_R64 $RAX; Mov_Mr64 $RDI 0 $RAX; pc=$((pc+1));;
        0x1A) BIN; Cmp_Rr64 $RAX $RDX; Setcc $CC_E;  Movzx_Rr8 $RAX $RAX; BINP; pc=$((pc+1));;
        0x1B) BIN; Cmp_Rr64 $RAX $RDX; Setcc $CC_NE; Movzx_Rr8 $RAX $RAX; BINP; pc=$((pc+1));;
        0x1C) BIN; Cmp_Rr64 $RAX $RDX; Setcc $CC_L;  Movzx_Rr8 $RAX $RAX; BINP; pc=$((pc+1));;
        0x1D) BIN; Cmp_Rr64 $RAX $RDX; Setcc $CC_LE; Movzx_Rr8 $RAX $RAX; BINP; pc=$((pc+1));;
        0x1E) BIN; Cmp_Rr64 $RAX $RDX; Setcc $CC_G;  Movzx_Rr8 $RAX $RAX; BINP; pc=$((pc+1));;
        0x1F) BIN; Cmp_Rr64 $RAX $RDX; Setcc $CC_GE; Movzx_Rr8 $RAX $RAX; BINP; pc=$((pc+1));;
        0x20) t=$((pc+5 + $(s32 $((CODE0+pc+1))))); Jmp_Rel "pc_$t"; pc=$((pc+5));;
        0x21) t=$((pc+5 + $(s32 $((CODE0+pc+1)))))
              Mov_Rm64 $RAX $RDI 0; Add_Ri64 $RDI 8
              Test_Rr64 $RAX $RAX; Jcc_Rel $CC_E "pc_$t"; pc=$((pc+5));;
        0x22) t=$((pc+5 + $(s32 $((CODE0+pc+1)))))
              Mov_Rm64 $RAX $RDI 0; Add_Ri64 $RDI 8
              Test_Rr64 $RAX $RAX; Jcc_Rel $CC_NE "pc_$t"; pc=$((pc+5));;
        0x23) t=$((pc+5 + $(s32 $((CODE0+pc+1))))); Call_Rel "pc_$t"; pc=$((pc+5));;
        0x24) Ret; pc=$((pc+1));;
        0x28) Mov_Rm64 $RAX $RDI 0; Movzx_Rm8 $RCX $RAX 0; Mov_Mr64 $RDI 0 $RCX; pc=$((pc+1));;
        0x29) Mov_Rm64 $RAX $RDI 0; Mov_Rm64 $RCX $RAX 0; Mov_Mr64 $RDI 0 $RCX; pc=$((pc+1));;
        0x2A) Mov_Rm64 $RAX $RDI 0; Mov_Rm64 $RDX $RDI 8
              Mov_Mr8 $RAX 0 $RDX; Add_Ri64 $RDI 16; pc=$((pc+1));;
        0x2B) Mov_Rm64 $RAX $RDI 0; Mov_Rm64 $RDX $RDI 8
              Mov_Mr64 $RAX 0 $RDX; Add_Ri64 $RDI 16; pc=$((pc+1));;
        0x2C) Mov_Rm64 $RAX $RDI 0; Mov_Rm32 $RCX $RAX 0; Mov_Mr64 $RDI 0 $RCX; pc=$((pc+1));;
        0x2D) Mov_Rm64 $RAX $RDI 0; Mov_Rm64 $RDX $RDI 8
              U8 0x89 0x10; Add_Ri64 $RDI 16; pc=$((pc+1));;         # mov [rax],edx
        0x2E) Mov_Rm64 $RAX $RDI 0; U8 0x0F 0xB7 0x08; Mov_Mr64 $RDI 0 $RCX; pc=$((pc+1));;
        0x2F) Mov_Rm64 $RAX $RDI 0; Mov_Rm64 $RDX $RDI 8
              U8 0x66 0x89 0x10; Add_Ri64 $RDI 16; pc=$((pc+1));;    # mov [rax],dx
        0x30) n=${BIN[$((CODE0+pc+1))]}; Call_Rel "$(SYSNAME $n)"; pc=$((pc+2));;
        0x31) BIN; Mov_Rr64 $RCX $RDX; Shl_Rc64 $RAX; BINP; pc=$((pc+1));;
        0x32) BIN; Mov_Rr64 $RCX $RDX; Shr_Rc64 $RAX; BINP; pc=$((pc+1));;
        0x33) imm=$(s32 $((CODE0+pc+1)))
              Push_R64 $R13; Mov_Rr64 $R13 $RDI; Sub_Ri64 $RDI $imm; pc=$((pc+5));;
        0x34) imm=$(s32 $((CODE0+pc+1)))
              Mov_Rm64 $RAX $R13 $imm; PUSH; pc=$((pc+5));;
        0x35) imm=$(s32 $((CODE0+pc+1)))
              Mov_Rm64 $RAX $RDI 0; Add_Ri64 $RDI 8
              Mov_Mr64 $R13 $imm $RAX; pc=$((pc+5));;
        0x36) imm=$(s32 $((CODE0+pc+1)))
              Mov_Rr64 $RDI $R13; Add_Ri64 $RDI $imm; Pop_R64 $R13; pc=$((pc+5));;
        0x37) imm=$(s32 $((CODE0+pc+1)))
              disp_mode $imm $R13; m=$DM
              U8 0x49 0x8D; MODRM $m 0 5; emit_disp $m $imm $R13; PUSH; pc=$((pc+5));;
        0x38) v=$(b32 $((CODE0+pc+1))); Mov_Ri64 $RAX $v; PUSH; pc=$((pc+5));;
        0x40|0x41|0x42|0x43|0x44|0x45|0x46|0x47|0x48|0x49|0x4A)
              Mov_Ri32 $RCX 10; Jmp_Rel "api_exit"; pc=$((pc+1));;
        0x50|0x51|0x52|0x53)
              Mov_Rm64 $RAX $RDI 8; Mov_Rm64 $RDX $RDI 0
              Movq_XmmR 0 $RAX; Movq_XmmR 1 $RDX
              case $op in
                0x50) Sd2 0x58 0 1;; 0x51) Sd2 0x5C 0 1;;
                0x52) Sd2 0x59 0 1;; 0x53) Sd2 0x5E 0 1;; esac
              Movq_RXmm $RAX 0
              Add_Ri64 $RDI 8; Mov_Mr64 $RDI 0 $RAX; pc=$((pc+1));;
        0x54|0x55|0x56|0x57|0x58|0x59)
              Mov_Rm64 $RAX $RDI 8; Mov_Rm64 $RDX $RDI 0
              Movq_XmmR 0 $RAX; Movq_XmmR 1 $RDX
              Ucomisd 0 1
              case $op in
                0x54) cc=$CC_E; mode=0;; 0x55) cc=$CC_NE; mode=1;;
                0x56) cc=$CC_B; mode=0;; 0x57) cc=6; mode=0;;
                0x58) cc=7; mode=0;; 0x59) cc=3; mode=0;; esac
              U8 0x0F $((0x90+cc)); MODRM 3 0 0
              U8 0x0F 0x9B; MODRM 3 0 1
              if ((mode == 0)); then U8 0x20 0xC8; else U8 0x08 0xC8; fi
              Movzx_Rr8 $RAX $RAX
              Add_Ri64 $RDI 8; Mov_Mr64 $RDI 0 $RAX; pc=$((pc+1));;
        0x5A) Mov_Rm64 $RAX $RDI 0; Cvtsi2sd 0 $RAX; Movq_RXmm $RAX 0
              Mov_Mr64 $RDI 0 $RAX; pc=$((pc+1));;
        0x5B) Mov_Rm64 $RAX $RDI 0; Movq_XmmR 0 $RAX; Cvttsd2si $RAX 0
              Mov_Mr64 $RDI 0 $RAX; pc=$((pc+1));;
        *)    echo "nlx64: unknown op $op @pc=$pc" >&2
              Mov_Ri32 $RCX 4; Jmp_Rel "api_exit"; pc=$((pc+1));;
    esac
done
# безопасность: если код упал за последнюю инструкцию — exit
L "pc_$CSZ"; Xor_Rr32 $RCX $RCX; Jmp_Rel "api_exit"

# ============================================================
#  данные: guest-data + runtime-метки
# ============================================================
L "gdata"
if ((DSZ > 0)); then B "${BIN[@]:$DATA0:$DSZ}"; fi

L "g_heapp";   U64 0
L "gsz";       U64 0
L "wsa_addr";  B 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0
L "wsa_opt";   B 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0
L "tspec";     B 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0
L "nx_status"; B 0 0 0 0 0 0 0 0
L "nx_argv";   B 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0
L "nx_sh";     B 0x2F 0x62 0x69 0x6E 0x2F 0x73 0x68 0x00   # "/bin/sh"
L "nx_c";      B 0x2D 0x63 0x00                          # "-c"
L "g_lfd";     U64 0
L "g_cfd";     U64 0
L "s40_rr";    B 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0
L "g_abirsp";  U64 0
while (( ${#C[@]} & 3 )); do B 0; done
L "itobuf";    B 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0
L "itobuf_end"

# ============================================================
#  bss
# ============================================================
Bss_Label 'vstack'    0x100000
Bss_Label 'heap'      $((HEAP_MB * 1024 * 1024))
Bss_Label 's40_iobuf' 65536

# ============================================================
#  резолв + ELF64
# ============================================================
resolve_code $TVA
CODE_N=${#C[@]}
if [ "${NLX64_MAP:-0}" = 1 ]; then
    for k in "${!LABELS[@]}"; do printf '0x%x %s\n' "$((TVA + LABELS[$k]))" "$k"; done | sort > "$OUT.map"
fi
filesz=$((HDRSZ + CODE_N))
memsz=$((filesz + BSS_TOTAL))
entry=$TVA

declare -a ELF=()
EB()  { local x; for x in "$@"; do ELF+=($((x & 0xFF))); done; }
E16() { local v=$1 i; for i in 0 1; do EB $(( (v >> (8*i)) & 0xFF )); done; }
E32() { local v=$1 i; for i in 0 1 2 3; do EB $(( (v >> (8*i)) & 0xFF )); done; }
E64() { local v=$1 i; for i in 0 1 2 3 4 5 6 7; do EB $(( (v >> (8*i)) & 0xFF )); done; }
EB 0x7F 0x45 0x4C 0x46
EB 2 1 1 0
EB 0 0 0 0 0 0 0 0
E16 2; E16 0x3E; E32 1
E64 $entry; E64 64; E64 0; E32 0
E16 64; E16 56; E16 1; E16 0; E16 0; E16 0
E32 1; E32 7
E64 0; E64 $BASE; E64 $BASE; E64 $filesz; E64 $memsz; E64 0x1000
while (( ${#ELF[@]} < HDRSZ )); do EB 0; done
ELF+=("${C[@]}")
printf -v hexout '\\x%02x' "${ELF[@]}"
printf '%b' "$hexout" > "$OUT"
chmod +x "$OUT"
echo "nlx64: code=$CODE_N bss=$BSS_TOTAL -> $OUT"
