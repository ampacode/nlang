#!/usr/bin/env bash
# gen_nla64so.sh — .nb -> нативный aarch64 ET_DYN .so для Android NativeActivity.
# Запуск:  FBW=360 FBH=640 bash gen_nla64so.sh in.nb out.so  [HEAP_MB=336]
#
# Трансляция .nb->aarch64, но:
#  - e_type=ET_DYN, база 0, вся адресация PC-relative (adrp/add) — без релокаций
#  - экспортирует ANativeActivity_onCreate: заполняет activity->callbacks и
#    поднимает игровой поток через clone()
#  - sys(1,fb,W*H*4) -> blit в ANativeWindow (lock/memcpy/unlockAndPost)
#  - sys(8,fd=0,buf,max) -> drain AInputQueue -> 16-байт записи протокола игры
#  - импорты libandroid.so через PLT/GOT (R_AARCH64_JUMP_SLOT)
set -u
cd "$(dirname "$0")"
IN="${1:?usage: gen_nla64so.sh in.nb out.so}"
OUT="${2:?usage: gen_nla64so.sh in.nb out.so}"
HEAP_MB="${HEAP_MB:-336}"
FBW="${FBW:-360}"
FBH="${FBH:-640}"

. ./a64.sh

BASE=0
NPH=4
HDRSZ=$((64 + NPH * 56))
TVA=$((BASE + HDRSZ))

# arm64 linux syscall numbers
NR_read=63; NR_write=64; NR_openat=56; NR_close=57; NR_lseek=62
NR_nanosleep=101; NR_socket=198; NR_bind=200; NR_listen=201
NR_accept=202; NR_connect=203; NR_sendto=206; NR_setsockopt=208
NR_clock_gettime=113; NR_clone=220; NR_execve=221; NR_wait4=260
NR_exit_group=94

SysNr() { Movz64 $X8 "$1" 0; Svc; }

AddI64() { local rd=$1 v=$2
    if ((v >= 0 && v <= 4095)); then Add_Imm $rd $rd $v
    elif ((v < 0 && v >= -4095)); then Sub_Imm $rd $rd $((0 - v))
    else Mov_Imm64 $X11 $v; Add_Reg $rd $rd $X11; fi; }

# fcvtzs xd, sn  (float32 -> int64)
FcvtzsS() { local rd=$1 rn=$2; W32 $(( 0x9E380000 | (rn << 5) | rd )); }
# scvtf s_d, x_n   (int64 -> float32)
ScvtfS()  { local rd=$1 rn=$2;        W32 $(( 0x9E220000 | (rn << 5) | rd )); }
# fmul s_d, s_n, s_m (float32)
FmulS()   { local rd=$1 rn=$2 rm=$3;  W32 $(( 0x1E200800 | (rm << 16) | (rn << 5) | rd )); }
# fmov s_d, w_n    (битовый)
FmovWS()  { local rd=$1 rn=$2;        W32 $(( 0x1E270000 | (rn << 5) | rd )); }
# str s_t, [x_n, #off]
Strs_Off() { local rt=$1 rn=$2 off=${3:-0}; W32 $(( 0xBD000000 | ((off/4) << 10) | (rn << 5) | rt )); }

# PLT-заглушка: bl plt_<name> -> adrp x16,got | ldr x16,[x16] | br x16
IMPORTS=(ANativeWindow_setBuffersGeometry ANativeWindow_lock \
         ANativeWindow_unlockAndPost AInputQueue_hasEvents \
         AInputQueue_getEvent AInputQueue_finishEvent \
         AInputQueue_attachLooper AInputQueue_detachLooper \
         ALooper_prepare ALooper_pollOnce \
         AInputEvent_getType AMotionEvent_getAction \
         AMotionEvent_getX AMotionEvent_getY pthread_create \
         eglGetDisplay eglInitialize eglChooseConfig eglCreateWindowSurface \
         eglCreateContext eglMakeCurrent eglSwapBuffers eglDestroySurface \
         glViewport glEnable glDisable glBlendFunc \
         glCreateShader glShaderSource glCompileShader \
         glCreateProgram glAttachShader glLinkProgram glUseProgram \
         glGetAttribLocation glGetUniformLocation glUniform1i \
         glEnableVertexAttribArray glVertexAttribPointer glDrawArrays \
         glDrawElements glUniformMatrix4fv glUniform4fv glUniform1f glDepthFunc \
         glGenTextures glBindTexture glTexImage2D glTexSubImage2D glTexParameteri \
         glGetShaderiv glGetProgramiv glGetError glGetShaderInfoLog \
         glGetString glClearColor glClear eglGetError \
         glReadPixels glCheckFramebufferStatus)

# EmStr: ascii-строка -> байты в C[]
EmStr() { local s=$1 i x; for ((i=0; i<${#s}; i++)); do printf -v x '%d' "'${s:i:1}"; B $x; done; B 0; }
# W32A: массив dword'ов
W32A() { local v; for v in "$@"; do W32 $v; done; }
NIMP=${#IMPORTS[@]}
PLT() { local n=$1
    FIX_POS+=(${#C[@]}); FIX_NAME+=("got_$n"); FIX_KIND+=(adrp)
    W32 $(( 0x90000000 | X16 ))
    FIX_POS+=(${#C[@]}); FIX_NAME+=("got_$n"); FIX_KIND+=(ldrlo12)
    W32 $(( 0xF9400000 | (X16 << 5) | X16 ))
    W32 $(( 0xD61F0000 | (X16 << 5) )); }

# ============ декод .nb: hex-текст -> байты ============
HEX="$(sed 's/;.*//; s/#.*//' "$IN" | tr -d ' \t\r\n')"
declare -a BIN=()
for ((i=0; i<${#HEX}; i+=2)); do BIN+=($((16#${HEX:i:2}))); done
N=${#BIN[@]}
b32() { echo $(( BIN[$1] | (BIN[$1+1]<<8) | (BIN[$1+2]<<16) | (BIN[$1+3]<<24) )); }
b64() { local v=0 i; for i in 0 1 2 3 4 5 6 7; do v=$(( v | (BIN[$1+i]<<(8*i)) )); done; echo $v; }
s32() { local v; v=$(b32 "$1"); if ((v >= 2147483648)); then v=$((v - 4294967296)); fi; echo $v; }

((${BIN[0]} == 0x4E && ${BIN[1]} == 0x42)) || { echo "nla64so: не .nb файл"; exit 1; }
CSZ=$(b32 4); DSZ=$(b32 8)
CODE0=12; DATA0=$((12 + CSZ))

# ============================================================
#  dynmeta: dynamic + dynsym + dynstr + dthash + rela.plt
#  (vaddr-поля патчатся после резолва — позиции записаны)
# ============================================================
putb64() { local p=$1 v=$2 i; for i in 0 1 2 3 4 5 6 7; do C[$((p+i))]=$(( (v >> (8*i)) & 0xFF )); done; }
putb32() { local p=$1 v=$2 i; for i in 0 1 2 3; do C[$((p+i))]=$(( (v >> (8*i)) & 0xFF )); done; }

# --- dynstr ---
declare -a STRB=(0)
str_add() { local s=$1 i; STRPOS[$s]=${#STRB[@]}
    for ((i=0; i<${#s}; i++)); do printf -v x '%02x' "'${s:i:1}"; STRB+=($((16#$x))); done
    STRB+=(0); }
declare -A STRPOS
str_add "libandroid.so"
str_add "libc.so"
str_add "libEGL.so"
str_add "libGLESv2.so"
str_add "ANativeActivity_onCreate"
for nm in "${IMPORTS[@]}"; do str_add "$nm"; done

DYN_N=13
L "dynsec"; DYNPOS=${#C[@]}
for ((i=0; i<DYN_N*2; i++)); do U64 0; done

L "dynsym"; SYMPOS=${#C[@]}
W32 0; B 0 0; E16H() { local v=$1 i; for i in 0 1; do B $(( (v >> (8*i)) & 0xFF )); done; }
E16H 0; U64 0; U64 0                          # sym0 null
for nm in "${IMPORTS[@]}"; do                  # UNDEF-импорты
    W32 ${STRPOS[$nm]}; B 0x12 0; E16H 0; U64 0; U64 0; done
W32 ${STRPOS[ANativeActivity_onCreate]}        # экспорт
B 0x12 0; E16H 1; SYMPVAL=${#C[@]}; U64 0; U64 0

L "dthash"
W32 1                                          # nbucket
W32 $((NIMP + 2))                              # nchain
W32 1                                          # bucket[0] -> sym1
W32 0                                          # chain[0] = null
for ((i=1; i<=NIMP; i++)); do W32 $((i+1)); done # chain[i] -> i+1
W32 0                                          # chain[NIMP+1] = end

L "relaplt"; RELAPOS=${#C[@]}
for ((i=0; i<NIMP; i++)); do U64 0; U64 $(( ((1+i) << 32) | 1026 )); U64 0; done

L "dynstr"; for b in "${STRB[@]}"; do B $b; done
while (( ${#C[@]} & 3 )); do B 0; done

# ============================================================
#  ANativeActivity_onCreate + callbacks + worker
# ============================================================
L "ANativeActivity_onCreate"
    Str_Pre $XLR $XSP -16
    Mov_Label $X9 'g_activity'
    Str_Off $X0 $X9 0
    Ldr_Off $X10 $X0 0                          # activity->callbacks
    Mov_Label $X11 'cb_destroy'
    Str_Off $X11 $X10 40                        # onDestroy
    Mov_Label $X11 'cb_wincreate'
    Str_Off $X11 $X10 56                        # onNativeWindowCreated
    Mov_Label $X11 'cb_windestroy'
    Str_Off $X11 $X10 80                        # onNativeWindowDestroyed
    Mov_Label $X11 'cb_iqcreate'
    Str_Off $X11 $X10 88                        # onInputQueueCreated
    Mov_Label $X11 'cb_iqdestroy'
    Str_Off $X11 $X10 96                        # onInputQueueDestroyed
    # pthread_create(&g_tid, NULL, worker_entry, NULL) — полноценный TLS/binder
    Mov_Label $X0 'g_tid'
    Movz64 $X1 0 0
    Mov_Label $X2 'worker_entry'
    Movz64 $X3 0 0
    Bl "plt_pthread_create"
    Ldr_Post $XLR $XSP 16
    Ret

# --- callbacks (x0=activity, x1=arg; сохраняем только caller-saved) ---
L "cb_wincreate"
    Str_Pre $XLR $XSP -16
    Mov_Label $X9 'g_window'
    Str_Off $X1 $X9 0
    Mov_Imm64 $X0 0xFFFFFFFFFFFFFF9C
    Mov_Label $X1 'dbg_win'
    Mov_Imm64 $X2 0x241
    Mov_Imm64 $X3 420
    SysNr $NR_openat
    Cmp_Imm $X0 0
    Bcc $CC_LT "cw_nofile"
    Mov_Reg $X14 $X0
    Movz64 $X1 119 0
    Mov_Label $X9 'dbg_win'
    Mov_Reg $X1 $X9
    Movz64 $X2 1 0
    SysNr $NR_write
    Mov_Reg $X0 $X14
    SysNr $NR_close
L "cw_nofile"
    Mov_Label $X9 'g_window'
    Ldr_Off $X1 $X9 0
    Mov_Reg $X0 $X1
    Mov_Imm64 $X1 $FBW
    Mov_Imm64 $X2 $FBH
    Movz64 $X3 5 0                              # AHARDWAREBUFFER_FORMAT_BGRA_8888 (наш LE dword = B,G,R,A)
    Bl "plt_ANativeWindow_setBuffersGeometry"
    Movz64 $X10 67 0
    Bl "ev_write"                               # 'C'
    Ldr_Post $XLR $XSP 16
    Ret
L "cb_windestroy"
    Mov_Label $X9 'g_window'; Str_Off $XZR $X9 0
    Movz64 $X10 68 0; Jmp "ev_write"            # 'D'
L "cb_iqcreate"
    Mov_Label $X9 'g_iq'; Str_Off $X1 $X9 0
    Movz64 $X10 73 0; Jmp "ev_write"            # 'I'
L "cb_iqdestroy"
    Mov_Label $X9 'g_iq'; Str_Off $XZR $X9 0
    Movz64 $X10 105 0; Jmp "ev_write"           # 'i'
L "ev_write"
    # x10 = байт для записи в events.bin (O_APPEND)
    Str_Pre $XLR $XSP -16
    Mov_Label $X9 'dbg_evbuf'
    Str_Off $X10 $X9 0
    Mov_Imm64 $X0 0xFFFFFFFFFFFFFF9C
    Mov_Label $X1 'dbg_events'
    Mov_Imm64 $X2 0x441                         # O_WRONLY|O_CREAT|O_APPEND
    Mov_Imm64 $X3 420
    SysNr $NR_openat
    Cmp_Imm $X0 0
    Bcc $CC_LT "ev_no"
    Mov_Reg $X14 $X0
    Mov_Label $X1 'dbg_evbuf'
    Movz64 $X2 1 0
    SysNr $NR_write
    Mov_Reg $X0 $X14
    SysNr $NR_close
L "ev_no"
    Ldr_Post $XLR $XSP 16
    Ret
L "cb_destroy"
    Movz64 $X10 88 0; Bl "ev_write"             # 'X'
    Movz64 $X0 0 0; SysNr $NR_exit_group

# --- игровой поток: инициализация и прыжок в байткод ---
L "worker_entry"
    Mov_Label $X19 'vstack'
    Mov_Imm64 $X9 0x100000
    Add_Reg $X19 $X19 $X9
    Mov_Imm64 $X22 0
    Movz64 $X0 1 0                              # ALOOPER_PREPARE_ALLOW_NON_CALLBACKS
    Bl "plt_ALooper_prepare"
    Mov_Label $X9 'g_looper'
    Str_Off $X0 $X9 0
    Movz64 $X10 114 0
    Bl "ev_write"                               # 'r' = worker looper prepared
    # chdir в files-dir: относительные пути (ассеты/логи) — оттуда
    Mov_Label $X0 'files_dir'
    SysNr 49                                    # NR_chdir
    Jmp "pc_0"

# ============================================================
#  api_* — sys-примитивы (вариант .so)
# ============================================================
L "api_exit0"; Movz64 $X0 0 0
L "api_exit"
    SysNr $NR_exit_group
L "op_bad"; Movz64 $X0 4 0; Jmp "api_exit"
L "op_hw";  Movz64 $X0 10 0; Jmp "api_exit"

# sys 0: exit(code)
L "sys_exit"
    Ldr_Off $X0 $X19 0
    Jmp "api_exit"

# sys 1: print(ptr,len) — len==FBW*FBH*4 -> present в ANativeWindow
L "api_print"
    Movz64 $X10 121 0; Str_Pre $XLR $XSP -16; Bl "ev_write"; Ldr_Post $XLR $XSP 16  # 'y' api_print
    Ldr_Off $X1 $X19 8
    Ldr_Off $X2 $X19 0
    Mov_Imm64 $X9 $((FBW * FBH * 4))
    Cmp $X2 $X9
    Bcc $CC_NE "ap_skip"
    Mov_Label $X9 'g_window'
    Ldr_Off $X11 $X9 0
    Cbnz $X11 "ap_have"
    # debug3: окна нет — nowin.bin
    Mov_Label $X9 'g_dbg3'
    Ldr_Off $X10 $X9 0
    Cbnz $X10 "ap_skip"
    Mov_Imm64 $X10 1
    Str_Off $X10 $X9 0
    Mov_Imm64 $X0 0xFFFFFFFFFFFFFF9C
    Mov_Label $X1 'dbg_nowin'
    Mov_Imm64 $X2 0x241
    Mov_Imm64 $X3 420
    SysNr $NR_openat
    Cmp_Imm $X0 0
    Bcc $CC_LT "ap_skip"
    Mov_Reg $X14 $X0
    SysNr $NR_close
    Jmp "ap_skip"
L "ap_have"
    # --- GPU-ветка: egl готов → gl_present; 0 → ленивый init; -1 → blit ---
    Mov_Label $X9 'g_eglok'
    Ldr_Off $X10 $X9 0
    Cmp_Imm $X10 1
    Bcc $CC_EQ "ap_gl"
    Cmp_Imm $X10 0
    Bcc $CC_NE "ap_blit"
    Str_Pre $XLR $XSP -16
    Str_Pre $X1 $XSP -16
    Bl "egl_init"
    Ldr_Post $X1 $XSP 16
    Ldr_Post $XLR $XSP 16
    Mov_Label $X9 'g_eglok'
    Ldr_Off $X10 $X9 0
    Cmp_Imm $X10 1
    Bcc $CC_EQ "ap_gl"
    Jmp "ap_blit"
L "ap_gl"
    # окно сменилось? -> пересоздать EGLSurface на новом ANativeWindow
    Mov_Label $X9 'g_window'; Ldr_Off $X10 $X9 0
    Mov_Label $X9 'g_eglwin'; Ldr_Off $X11 $X9 0
    Cmp $X10 $X11
    Bcc $CC_EQ "ap_gl_ok"
    Str_Pre $X1 $XSP -16                          # fb
    Mov_Label $X9 'g_dpy'; Ldr_Off $X0 $X9 0
    Mov_Label $X9 'g_surf'; Ldr_Off $X1 $X9 0
    Bl "plt_eglDestroySurface"
    Mov_Label $X9 'g_dpy'; Ldr_Off $X0 $X9 0
    Mov_Label $X9 'g_cfg'; Ldr_Off $X1 $X9 0
    Mov_Label $X9 'g_window'; Ldr_Off $X2 $X9 0
    Movz64 $X3 0 0
    Bl "plt_eglCreateWindowSurface"
    Cbz $X0 "ap_rs_fail"
    Mov_Label $X9 'g_surf'; Str_Off $X0 $X9 0
    Mov_Label $X9 'g_dpy'; Ldr_Off $X0 $X9 0
    Mov_Label $X9 'g_surf'; Ldr_Off $X1 $X9 0
    Mov_Reg $X2 $X1
    Mov_Label $X9 'g_ctx'; Ldr_Off $X3 $X9 0
    Bl "plt_eglMakeCurrent"
    Mov_Label $X9 'g_window'; Ldr_Off $X10 $X9 0
    Mov_Label $X9 'g_eglwin'; Str_Off $X10 $X9 0
    Movz64 $X10 82 0; Bl "ev_write"               # 'R' = surface recreated
    Ldr_Post $X1 $XSP 16
    Jmp "ap_gl_ok"
L "ap_rs_fail"
    Movz64 $X10 122 0; Bl "ev_write"              # 'z' = recreate fail
    Ldr_Post $X1 $XSP 16
L "ap_gl_ok"
    Mov_Reg $X0 $X1                             # fb
    Str_Pre $XLR $XSP -16
    Bl "gl_present"
    Ldr_Post $XLR $XSP 16
    Add_Imm $X19 $X19 8
    Ret
L "ap_blit"
    Mov_Label $X9 'g_window'
    Ldr_Off $X11 $X9 0                          # x11 мог быть затёрт egl_init
    Str_Pre $XLR $XSP -16
    Str_Pre $X1 $XSP -16                        # fb ptr
    Mov_Reg $X0 $X11
    Mov_Label $X1 'wbuf'
    Movz64 $X2 0 0
    Bl "plt_ANativeWindow_lock"
    Cmp_Imm $X0 0
    Bcc $CC_EQ "ap_lockok"
    Movz64 $X10 76 0; Bl "ev_write"             # 'L' = lock failed
    Jmp "ap_pop"
L "ap_lockok"
    # debug: однократный дамп wbuf+rc в /data/local/tmp/wbuf.bin
    Mov_Label $X9 'g_dbg'
    Ldr_Off $X10 $X9 0
    Cbnz $X10 "ap_nodbg"
    Movz64 $X10 1 0
    Str_Off $X10 $X9 0
    Mov_Label $X9 'wbuf'
    Str_Off $X0 $X9 56                        # lock rc в хвост структуры
    Mov_Imm64 $X0 0xFFFFFFFFFFFFFF9C
    Mov_Label $X1 'dbg_path'
    Mov_Imm64 $X2 0x241
    Mov_Imm64 $X3 420
    SysNr $NR_openat
    Cmp_Imm $X0 0
    Bcc $CC_LT "ap_nodbg"
    Mov_Reg $X14 $X0
    Mov_Label $X1 'wbuf'
    Movz64 $X2 64 0
    SysNr $NR_write
    Mov_Reg $X0 $X14
    SysNr $NR_close
L "ap_nodbg"
    # debug: счётчик present-ов в frames.bin (до блита)
    Mov_Label $X9 'g_frames'
    Ldr_Off $X10 $X9 0
    Add_Imm $X10 $X10 1
    Str_Off $X10 $X9 0
    Mov_Imm64 $X0 0xFFFFFFFFFFFFFF9C
    Mov_Label $X1 'dbg_frames'
    Mov_Imm64 $X2 0x241
    Mov_Imm64 $X3 420
    SysNr $NR_openat
    Cmp_Imm $X0 0
    Bcc $CC_LT "ap_b"
    Mov_Reg $X14 $X0
    Mov_Label $X1 'g_frames'
    Movz64 $X2 16 0
    SysNr $NR_write
    Mov_Reg $X0 $X14
    SysNr $NR_close
L "ap_b"
    Mov_Label $X9 'wbuf'
    Ldr_Off $X11 $X9 16                         # bits (оффсет 16 в ANativeWindow_Buffer!)
    Cbz $X11 "ap_pop"                           # bits=null -> skip
    Ldrw_Off $X12 $X9 8                         # stride (px)
    Lsl_Imm $X12 $X12 2                         # stride bytes
    Ldr_Off $X10 $XSP 0                         # fb
    Mov_Imm64 $X13 $FBH
L "ap_row"
    Mov_Reg $X14 $X11
    Mov_Reg $X15 $X10
    Mov_Imm64 $X9 $((FBW / 2))                  # qword'ов на строку
L "ap_px"
    Ldr_Post $X16 $X15 8
    Str_Post $X16 $X14 8
    Sub_Imm $X9 $X9 1
    Cbnz $X9 "ap_px"
    Add_Imm $X10 $X10 $((FBW * 4))
    Add_Reg $X11 $X11 $X12
    Sub_Imm $X13 $X13 1
    Cbnz $X13 "ap_row"
    Movz64 $X10 66 0; Bl "ev_write"             # 'B' = blit done
    # debug2: первые 64 байта fb (что реально рисует игра)
    Mov_Label $X9 'g_dbg2'
    Ldr_Off $X10 $X9 0
    Cbnz $X10 "ap_nodbg2"
    Mov_Imm64 $X10 1
    Str_Off $X10 $X9 0
    Mov_Imm64 $X0 0xFFFFFFFFFFFFFF9C
    Mov_Label $X1 'dbg_fb'
    Mov_Imm64 $X2 0x241
    Mov_Imm64 $X3 420
    SysNr $NR_openat
    Cmp_Imm $X0 0
    Bcc $CC_LT "ap_nodbg2"
    Mov_Reg $X14 $X0
    Mov_Label $X1 'wbuf'
    Ldr_Off $X1 $X1 16                          # bits
    Movz64 $X2 64 0
    SysNr $NR_write
    Mov_Reg $X0 $X14
    Ldr_Off $X1 $XSP 0                          # сам fb
    Movz64 $X2 64 0
    SysNr $NR_write
    Mov_Reg $X0 $X14
    SysNr $NR_close
L "ap_nodbg2"
    Mov_Label $X9 'g_window'
    Ldr_Off $X0 $X9 0
    Bl "plt_ANativeWindow_unlockAndPost"
    Mov_Reg $X17 $X0
    Movz64 $X10 80 0; Bl "ev_write"             # 'P' = posted
    Mov_Reg $X0 $X17
    # debug: {counter, rc} в frames.bin
    Mov_Label $X9 'g_frames'
    Str_Off $X0 $X9 8                           # rc unlockAndPost
    Ldr_Off $X10 $X9 0
    Add_Imm $X10 $X10 1
    Str_Off $X10 $X9 0
    Mov_Imm64 $X0 0xFFFFFFFFFFFFFF9C
    Mov_Label $X1 'dbg_frames'
    Mov_Imm64 $X2 0x241
    Mov_Imm64 $X3 420
    SysNr $NR_openat
    Cmp_Imm $X0 0
    Bcc $CC_LT "ap_pop"
    Mov_Reg $X14 $X0
    Mov_Label $X1 'g_frames'
    Movz64 $X2 16 0
    SysNr $NR_write
    Mov_Reg $X0 $X14
    SysNr $NR_close
L "ap_pop"
    Ldr_Post $X9 $XSP 16
    Ldr_Post $XLR $XSP 16
L "ap_skip"
    Add_Imm $X19 $X19 8
    Ret

# ============================================================
#  GLES2: ленивый egl_init + gl_present (вызываются из api_print)
#  формат quad-записи (10 dword): x0,y0,x1,y1,x2,y2,x3,y3 px, tex, sh
#  вершины BL,BR,TR,TL; tex = индекс в g_texh (0=fb-оверлей); sh 0..256
# ============================================================
L "egl_init"
    Str_Pre $XLR $XSP -16
    Movz64 $X10 120 0; Bl "ev_write"              # 'x' = egl_init вошёл
    Mov_Label $X9 'g_window'; Ldr_Off $X10 $X9 0
    Cbz $X10 "ei_fail"
    Movz64 $X0 0 0
    Bl "plt_eglGetDisplay"
    Cbz $X0 "ei_fail"
    Mov_Label $X9 'g_dpy'; Str_Off $X0 $X9 0
    Movz64 $X10 49 0; Bl "ev_write"               # '1'
    Mov_Label $X9 'g_dpy'; Ldr_Off $X0 $X9 0      # ev_write затирает x0
    Movz64 $X1 0 0; Movz64 $X2 0 0
    Bl "plt_eglInitialize"
    Cmp_Imm $X0 0; Bcc $CC_EQ "ei_fail"
    Movz64 $X10 50 0; Bl "ev_write"               # '2'
    Mov_Label $X9 'g_dpy'; Ldr_Off $X0 $X9 0
    Mov_Label $X1 'egl_at'
    Mov_Label $X2 'g_cfg'
    Movz64 $X3 1 0
    Mov_Label $X4 'g_ncfg'
    Bl "plt_eglChooseConfig"
    Cmp_Imm $X0 0; Bcc $CC_EQ "ei_fail"
    Movz64 $X10 51 0; Bl "ev_write"               # '3'
    Mov_Label $X9 'g_dpy'; Ldr_Off $X0 $X9 0
    Mov_Label $X9 'g_cfg'; Ldr_Off $X1 $X9 0
    Mov_Label $X9 'g_window'; Ldr_Off $X2 $X9 0
    Movz64 $X3 0 0
    Bl "plt_eglCreateWindowSurface"
    Cbz $X0 "ei_fail"
    Mov_Label $X9 'g_surf'; Str_Off $X0 $X9 0
    Mov_Label $X9 'g_window'; Ldr_Off $X10 $X9 0
    Mov_Label $X9 'g_eglwin'; Str_Off $X10 $X9 0
    Movz64 $X10 52 0; Bl "ev_write"               # '4'
    Mov_Label $X9 'g_dpy'; Ldr_Off $X0 $X9 0
    Mov_Label $X9 'g_cfg'; Ldr_Off $X1 $X9 0
    Movz64 $X2 0 0
    Mov_Label $X3 'ctx_at'
    Bl "plt_eglCreateContext"
    Cbz $X0 "ei_fail"
    Mov_Label $X9 'g_ctx'; Str_Off $X0 $X9 0
    Movz64 $X10 53 0; Bl "ev_write"               # '5'
    Mov_Label $X9 'g_dpy'; Ldr_Off $X0 $X9 0
    Mov_Label $X9 'g_surf'; Ldr_Off $X1 $X9 0
    Mov_Reg $X2 $X1
    Mov_Label $X9 'g_ctx'; Ldr_Off $X3 $X9 0
    Bl "plt_eglMakeCurrent"
    Cmp_Imm $X0 0; Bcc $CC_EQ "ei_fail"
    Movz64 $X10 54 0; Bl "ev_write"               # '6' = context current
    # diag: GL_VERSION -> glver.bin, GL_EXTENSIONS -> glext.bin
    Mov_Imm64 $X0 0x1F02
    Bl "plt_glGetString"
    Mov_Reg $X15 $X0
    Mov_Imm64 $X0 0xFFFFFFFFFFFFFF9C
    Mov_Label $X1 'dbg_path3'
    Mov_Imm64 $X2 0x241; Mov_Imm64 $X3 420
    SysNr $NR_openat
    Cmp_Imm $X0 0; Bcc $CC_LT "ei_gv_done"
    Mov_Reg $X14 $X0
    Mov_Reg $X1 $X15; Mov_Imm64 $X2 128
    SysNr $NR_write
    Mov_Reg $X0 $X14; SysNr $NR_close
L "ei_gv_done"
    Mov_Imm64 $X0 0x1F03
    Bl "plt_glGetString"
    Mov_Reg $X15 $X0
    Mov_Imm64 $X0 0xFFFFFFFFFFFFFF9C
    Mov_Label $X1 'dbg_path4'
    Mov_Imm64 $X2 0x241; Mov_Imm64 $X3 420
    SysNr $NR_openat
    Cmp_Imm $X0 0; Bcc $CC_LT "ei_ge_done"
    Mov_Reg $X14 $X0
    Mov_Reg $X1 $X15; Mov_Imm64 $X2 2048
    SysNr $NR_write
    Mov_Reg $X0 $X14; SysNr $NR_close
L "ei_ge_done"
    Movz64 $X0 0 0; Movz64 $X1 0 0
    Mov_Imm64 $X2 $FBW; Mov_Imm64 $X3 $FBH
    Bl "plt_glViewport"
    Mov_Imm64 $X0 3042; Bl "plt_glEnable"           # GL_BLEND
    Mov_Imm64 $X0 770; Mov_Imm64 $X1 771            # SRC_ALPHA, 1-SRC_ALPHA
    Bl "plt_glBlendFunc"
    # 2D-программа удалена: один шейдерный путь — gmesh (sys21).
    # дефолтная текстура (индекс 0) — fallback для gmesh tex==0
    Movz64 $X0 1 0; Mov_Label $X1 'g_tex0'
    Bl "plt_glGenTextures"
    Mov_Imm64 $X0 3553                              # GL_TEXTURE_2D
    Mov_Label $X9 'g_tex0'; Ldr_Off $X1 $X9 0
    Bl "plt_glBindTexture"
    Bl "gl_texparam"
    Str_Pre $XZR $XSP -16                           # pixels=NULL (arg9)
    Mov_Imm64 $X0 3553; Movz64 $X1 0 0; Mov_Imm64 $X2 0x80E1
    Mov_Imm64 $X3 $FBW; Mov_Imm64 $X4 $FBH; Movz64 $X5 0 0
    Mov_Imm64 $X6 0x80E1; Mov_Imm64 $X7 0x1401
    Bl "plt_glTexImage2D"
    Add_Imm $XSP $XSP 16
    # diag: glGetError после fb-tex -> 'E'+'0'+(err-0x500)
    Bl "plt_glGetError"
    Cmp_Imm $X0 0; Bcc $CC_EQ "ei_ge0ok"
    Movz64 $X10 69 0; Bl "ev_write"             # 'E'
    Sub_Imm $X10 $X0 1232                       # '0'+(err-0x500)
    Bl "ev_write"
L "ei_ge0ok"
    # ============ 3D-программа: gmesh (sys21) ============
    # vs3: a_p vec3 * u_mvp ; fs3: mix(u_col, tex, u_htx)
    Mov_Imm64 $X0 0x8B31; Bl "plt_glCreateShader"   # GL_VERTEX_SHADER
    Mov_Label $X9 'g_shv3'; Str_Off $X0 $X9 0
    Mov_Label $X9 'vs3_src'; Mov_Label $X10 'sh_pptr'; Str_Off $X9 $X10 0
    Movz64 $X1 1 0; Mov_Label $X2 'sh_pptr'; Movz64 $X3 0 0
    Bl "plt_glShaderSource"
    Mov_Label $X9 'g_shv3'; Ldr_Off $X0 $X9 0
    Bl "plt_glCompileShader"
    Mov_Label $X9 'g_shv3'; Ldr_Off $X0 $X9 0
    Mov_Imm64 $X1 0x8B82; Mov_Label $X2 'itobuf'
    Bl "plt_glGetShaderiv"
    Mov_Label $X9 'itobuf'; Ldrw_Off $X10 $X9 0
    Cmp_Imm $X10 0
    Bcc $CC_NE "ei_v3ok"
    Movz64 $X10 86 0; Bl "ev_write"               # 'V' = vs3 FAIL
L "ei_v3ok"
    Mov_Imm64 $X0 0x8B30; Bl "plt_glCreateShader"   # GL_FRAGMENT_SHADER
    Mov_Label $X9 'g_shf3'; Str_Off $X0 $X9 0
    Mov_Label $X9 'fs3_src'; Mov_Label $X10 'sh_pptr'; Str_Off $X9 $X10 0
    Movz64 $X1 1 0; Mov_Label $X2 'sh_pptr'; Movz64 $X3 0 0
    Bl "plt_glShaderSource"
    Mov_Label $X9 'g_shf3'; Ldr_Off $X0 $X9 0
    Bl "plt_glCompileShader"
    Mov_Label $X9 'g_shf3'; Ldr_Off $X0 $X9 0
    Mov_Imm64 $X1 0x8B82; Mov_Label $X2 'itobuf'
    Bl "plt_glGetShaderiv"
    Mov_Label $X9 'itobuf'; Ldrw_Off $X10 $X9 0
    Cmp_Imm $X10 0
    Bcc $CC_NE "ei_f3ok"
    Movz64 $X10 88 0; Bl "ev_write"               # 'X' = fs3 FAIL
L "ei_f3ok"
    Bl "plt_glCreateProgram"
    Mov_Label $X9 'g_prog3'; Str_Off $X0 $X9 0
    Mov_Label $X9 'g_shv3'; Ldr_Off $X1 $X9 0
    Bl "plt_glAttachShader"
    Mov_Label $X9 'g_prog3'; Ldr_Off $X0 $X9 0
    Mov_Label $X9 'g_shf3'; Ldr_Off $X1 $X9 0
    Bl "plt_glAttachShader"
    Mov_Label $X9 'g_prog3'; Ldr_Off $X0 $X9 0
    Bl "plt_glLinkProgram"
    Mov_Label $X9 'g_prog3'; Ldr_Off $X0 $X9 0
    Mov_Imm64 $X1 0x8B82; Mov_Label $X2 'itobuf'
    Bl "plt_glGetProgramiv"
    Mov_Label $X9 'itobuf'; Ldrw_Off $X10 $X9 0
    Cmp_Imm $X10 0
    Bcc $CC_NE "ei_l3ok"
    Movz64 $X10 89 0; Bl "ev_write"               # 'Y' = link3 FAIL
L "ei_l3ok"
    # локации атрибутов/юниформов prog3
    Mov_Label $X9 'g_prog3'; Ldr_Off $X0 $X9 0
    Mov_Label $X1 'nm_ap'; Bl "plt_glGetAttribLocation"
    Mov_Label $X9 'g_locp3'; Str_Off $X0 $X9 0
    Mov_Label $X9 'g_prog3'; Ldr_Off $X0 $X9 0
    Mov_Label $X1 'nm_at'; Bl "plt_glGetAttribLocation"
    Mov_Label $X9 'g_loct3'; Str_Off $X0 $X9 0
    Mov_Label $X9 'g_prog3'; Ldr_Off $X0 $X9 0
    Mov_Label $X1 'nm_mvp'; Bl "plt_glGetUniformLocation"
    Mov_Label $X9 'g_locmvp'; Str_Off $X0 $X9 0
    Mov_Label $X9 'g_prog3'; Ldr_Off $X0 $X9 0
    Mov_Label $X1 'nm_col'; Bl "plt_glGetUniformLocation"
    Mov_Label $X9 'g_loccol'; Str_Off $X0 $X9 0
    Mov_Label $X9 'g_prog3'; Ldr_Off $X0 $X9 0
    Mov_Label $X1 'nm_htx'; Bl "plt_glGetUniformLocation"
    Mov_Label $X9 'g_lochtx'; Str_Off $X0 $X9 0
    Mov_Label $X9 'g_prog3'; Ldr_Off $X0 $X9 0
    Mov_Label $X1 'nm_utx'; Bl "plt_glGetUniformLocation"
    Mov_Label $X9 'g_loctx3'; Str_Off $X0 $X9 0
    Mov_Label $X9 'g_prog3'; Ldr_Off $X0 $X9 0
    Mov_Label $X1 'nm_an'; Bl "plt_glGetAttribLocation"
    Mov_Label $X9 'g_locn3'; Str_Off $X0 $X9 0
    # глубина: тест + LEQUAL (очистка в gl_present после swap)
    Mov_Imm64 $X0 0x0B71; Bl "plt_glEnable"         # GL_DEPTH_TEST
    Mov_Imm64 $X0 0x0201; Bl "plt_glDepthFunc"      # GL_LEQUAL

    # отложенные текстуры
    Str_Pre $X20 $XSP -16
    Movz64 $X20 1 0
L "ei_tupl"
    Cmp_Imm $X20 16
    Bcc $CC_GE "ei_tupd"
    Mov_Label $X9 'g_texp'
    Lsl_Imm $X10 $X20 3; Add_Reg $X9 $X9 $X10
    Ldr_Off $X10 $X9 0
    Cbz $X10 "ei_tupn"
    Mov_Reg $X0 $X20; Bl "tex_upload"
L "ei_tupn"
    Add_Imm $X20 $X20 1
    Jmp "ei_tupl"
L "ei_tupd"
    Ldr_Post $X20 $XSP 16
    Mov_Label $X9 'g_eglok'; Mov_Imm64 $X10 1; Str_Off $X10 $X9 0
    Movz64 $X10 101 0; Bl "ev_write"                # 'e' = egl ok
    Ldr_Post $XLR $XSP 16
    Ret
L "ei_fail"
    Mov_Label $X9 'g_eglok'; Mov_Imm64 $X10 -1; Str_Off $X10 $X9 0
    Movz64 $X10 70 0; Bl "ev_write"                 # 'F' = egl fail
    Ldr_Post $XLR $XSP 16
    Ret

# gl_texparam: LINEAR + CLAMP_TO_EDGE для bound-текстуры
L "gl_texparam"
    Str_Pre $XLR $XSP -16
    Mov_Imm64 $X0 3553; Mov_Imm64 $X1 10241; Mov_Imm64 $X2 9729
    Bl "plt_glTexParameteri"
    Mov_Imm64 $X0 3553; Mov_Imm64 $X1 10240; Mov_Imm64 $X2 9729
    Bl "plt_glTexParameteri"
    Mov_Imm64 $X0 3553; Mov_Imm64 $X1 10242; Mov_Imm64 $X2 33071
    Bl "plt_glTexParameteri"
    Mov_Imm64 $X0 3553; Mov_Imm64 $X1 10243; Mov_Imm64 $X2 33071
    Bl "plt_glTexParameteri"
    Ldr_Post $XLR $XSP 16
    Ret

# tex_upload(x0=индекс): gen+bind+params+teximage из g_texp/g_texwh
L "tex_upload"
    Str_Pre $XLR $XSP -16
    Str_Pre $X20 $XSP -16
    Str_Pre $X21 $XSP -16
    Str_Pre $XZR $XSP -16
    Mov_Reg $X20 $X0
    Lsl_Imm $X20 $X20 3
    Mov_Label $X21 'g_texh'
    Add_Reg $X21 $X21 $X20
    Movz64 $X0 1 0; Mov_Reg $X1 $X21
    Bl "plt_glGenTextures"
    Mov_Imm64 $X0 3553; Ldr_Off $X1 $X21 0
    Bl "plt_glBindTexture"
    Bl "gl_texparam"
    Mov_Label $X9 'g_texwh'; Add_Reg $X9 $X9 $X20
    Ldr_Off $X10 $X9 0
    Lsl_Imm $X3 $X10 32; Lsr_Imm $X3 $X3 32         # w
    Lsr_Imm $X4 $X10 32                             # h
    Mov_Label $X9 'g_texp'; Add_Reg $X9 $X9 $X20
    Ldr_Off $X10 $X9 0                              # pixels
    Str_Pre $X10 $XSP -16                           # arg9
    Mov_Imm64 $X0 3553; Movz64 $X1 0 0; Mov_Imm64 $X2 0x80E1
    Movz64 $X5 0 0; Mov_Imm64 $X6 0x80E1; Mov_Imm64 $X7 0x1401
    Bl "plt_glTexImage2D"
    Add_Imm $XSP $XSP 16
    Ldr_Post $XZR $XSP 16
    Ldr_Post $X21 $XSP 16
    Ldr_Post $X20 $XSP 16
    Ldr_Post $XLR $XSP 16
    Ret

# gl_present(x0=fb): залить fb в tex0, квады из g_qptr/g_qn, оверлей, swap
L "gl_present"
    Str_Pre $XLR $XSP -16
    Str_Pre $X20 $XSP -16
    Str_Pre $X21 $XSP -16
    Str_Pre $X23 $XSP -16
    Str_Pre $X24 $XSP -16
    Str_Pre $X25 $XSP -16
    Str_Pre $X26 $XSP -16
    Str_Pre $X27 $XSP -16
    Str_Pre $X28 $XSP -16
    Mov_Reg $X25 $X0
    Mov_Label $X9 'g_m1'; Ldr_Off $X10 $X9 0
    Cbnz $X10 "gp_m1"
    Mov_Imm64 $X10 1; Str_Off $X10 $X9 0
    Movz64 $X10 103 0; Bl "ev_write"              # 'g' = gl_present вошёл
L "gp_m1"
    Mov_Label $X9 'g_dpy'; Ldr_Off $X0 $X9 0
    Mov_Label $X9 'g_surf'; Ldr_Off $X1 $X9 0
    Bl "plt_eglSwapBuffers"
    Cmp_Imm $X0 0
    Bcc $CC_NE "gp_swok"
    Movz64 $X10 87 0; Bl "ev_write"               # 'W' = swap fail
    Bl "plt_eglGetError"
    Mov_Label $X9 'itobuf'; Str_Off $X0 $X9 0
    Mov_Label $X9 'itobuf'; Ldr_Off $X10 $X9 0
    Mov_Label $X9 'itobuf'; Ldrw_Off $X10 $X9 0
    Sub_Imm $X10 $X10 0x3000
    Add_Imm $X10 $X10 97
    Bl "ev_write"                                 # 'a'+err-0x3000
L "gp_swok"
    Mov_Label $X9 'g_m4'; Ldr_Off $X10 $X9 0
    Cbnz $X10 "gp_m4"
    Mov_Imm64 $X10 1; Str_Off $X10 $X9 0
    Movz64 $X10 115 0; Bl "ev_write"              # 's' = swap done
L "gp_m4"
    # очистка СВЕЖЕГО backbuffer для следующего кадра — после swap,
    # иначе стираем только что нарисованное (чёрный кадр)
    Mov_Imm64 $X0 0x3F800000; W32 $(( 0x1E270000 | (X0 << 5) | 0 ))  # s0 = 1.0
    Mov_Imm64 $X1 0x3F800000; W32 $(( 0x1E270000 | (X1 << 5) | 1 ))  # s1 = 1.0
    Mov_Imm64 $X2 0x3F800000; W32 $(( 0x1E270000 | (X2 << 5) | 2 ))  # s2 = 1.0
    Mov_Imm64 $X3 0x3F800000; W32 $(( 0x1E270000 | (X3 << 5) | 3 ))  # s3 = 1.0
    Bl "plt_glClearColor"
    Mov_Imm64 $X0 0x4100                          # COLOR|DEPTH
    Bl "plt_glClear"
    Ldr_Post $X28 $XSP 16
    Ldr_Post $X27 $XSP 16
    Ldr_Post $X26 $XSP 16
    Ldr_Post $X25 $XSP 16
    Ldr_Post $X24 $XSP 16
    Ldr_Post $X23 $XSP 16
    Ldr_Post $X21 $XSP 16
    Ldr_Post $X20 $XSP 16
    Ldr_Post $XLR $XSP 16
    Ret

# sys 17: gquads(ptr, n) — удалено вместе с 2D-программой; no-op, только снять аргументы
L "api_gquads"
    Add_Imm $X19 $X19 8
    Ret

# sys 18: gtex(ptr, w, h, id) — регистрация/заливка текстуры
L "api_gtex"
    Str_Pre $XLR $XSP -16; Movz64 $X10 102 0; Bl "ev_write"; Ldr_Post $XLR $XSP 16  # 'f'
    Ldr_Off $X10 $X19 0                           # id
    Lsl_Imm $X10 $X10 3
    Mov_Label $X11 'g_texp'
    Add_Reg $X11 $X11 $X10
    Ldr_Off $X9 $X19 24                           # ptr
    Str_Off $X9 $X11 0
    Mov_Label $X11 'g_texwh'
    Add_Reg $X11 $X11 $X10
    Ldr_Off $X9 $X19 16                           # w
    Ldr_Off $X12 $X19 8                           # h
    Lsl_Imm $X12 $X12 32
    Add_Reg $X9 $X9 $X12                          # w | h<<32
    Str_Off $X9 $X11 0
    Mov_Label $X9 'g_eglok'; Ldr_Off $X10 $X9 0
    Cmp_Imm $X10 1
    Bcc $CC_NE "gt_done"
    Str_Pre $XLR $XSP -16
    Ldr_Off $X0 $X19 0
    Bl "tex_upload"
    Ldr_Post $XLR $XSP 16
L "gt_done"
    Add_Imm $X19 $X19 24
    Ret

# sys 19: gok() -> 1 если GL готов
L "api_gok"
    Str_Pre $XLR $XSP -16; Movz64 $X10 117 0; Bl "ev_write"; Ldr_Post $XLR $XSP 16  # 'u'
    Mov_Label $X9 'g_eglok'; Ldr_Off $X9 $X9 0
    Cmp_Imm $X9 1
    Bcc $CC_NE "gok0"
    Movz64 $X9 1 0
    Jmp "gokd"
L "gok0"
    Movz64 $X9 0 0
L "gokd"
    Str_Pre $X9 $X19 -8
    Ret

# sys 20: gtexp() -> указатель на встроенный texblob
L "api_gtexp"
    Mov_Label $X9 'texblob'
    Str_Pre $X9 $X19 -8
    Ret
    Add_Imm $X19 $X19 8
    Ret

# sys 2: pint(n) — пишем 'p'+u64 в events.bin для отладки
L "api_pint"
    Str_Pre $XLR $XSP -16
    Mov_Label $X9 'dbg_evbuf'
    Mov_Imm64 $X10 0x70                         # 'p'
    Str_Off $X10 $X9 0
    Ldr_Off $X10 $X19 0                         # arg
    Str_Off $X10 $X9 8                          # 'p' + 7 pad + u64 = 16 байт
    Mov_Imm64 $X0 0xFFFFFFFFFFFFFF9C
    Mov_Label $X1 'dbg_events'
    Mov_Imm64 $X2 0x441
    Mov_Imm64 $X3 420
    SysNr $NR_openat
    Cmp_Imm $X0 0
    Bcc $CC_LT "pi_no"
    Mov_Reg $X14 $X0
    Mov_Label $X1 'dbg_evbuf'
    Movz64 $X2 16 0
    SysNr $NR_write
    Mov_Reg $X0 $X14
    SysNr $NR_close
L "pi_no"
    Ldr_Post $XLR $XSP 16
    Ret

# sys 21: gmesh(vp, nv, ip, ni, uvp, mvp, tex, col) — 3D-меш в кадр.
# vp: nv x [x,y,z] Q20 (8b); ip: ni qword-индексов; uvp: nv x [u,v] Q20
# (0 = без UV); mvp: 16 qword Q20; tex: id текстуры (0 = плоский col ARGB).
# Всё конвертится Q20->f32 в статические скретчи — клиентские массивы.
L "api_gmesh"
    Mov_Label $X9 'g_eglok'; Ldr_Off $X10 $X9 0
    Cmp_Imm $X10 1
    Bcc $CC_NE "gm_skip"
    Str_Pre $XLR $XSP -16
    Str_Pre $X20 $XSP -16; Str_Pre $X21 $XSP -16
    Str_Pre $X22 $XSP -16; Str_Pre $X23 $XSP -16
    Str_Pre $X24 $XSP -16; Str_Pre $X25 $XSP -16
    Str_Pre $X26 $XSP -16; Str_Pre $X27 $XSP -16; Str_Pre $X28 $XSP -16
    Movz64 $X10 77 0; Bl "ev_write"               # 'M' = gmesh
    # раскладка аргументов (последний параметр — на вершине стека):
    #   X19+0=col +8=tex +16=mvp +24=uvp +32=ni +40=ip +48=nv +56=vp +64=np
    Ldr_Off $X20 $X19 56                          # vp
    Ldr_Off $X21 $X19 48                          # nv
    Ldr_Off $X22 $X19 40                          # ip
    Ldr_Off $X23 $X19 32                          # ni
    Mov_Imm64 $X10 87381                          # cap verts = vbuf/3
    Cmp $X21 $X10; Bcc $CC_LE "gm_nvok"; Mov_Reg $X21 $X10
L "gm_nvok"
    Mov_Imm64 $X10 65536                          # cap idx = ibuf
    Cmp $X23 $X10; Bcc $CC_LE "gm_niok"; Mov_Reg $X23 $X10
L "gm_niok"
    # f-константы: s31 = 2^-20, s30 = 1/255
    Mov_Imm64 $X10 0x35800000; FmovWS 31 $X10
    Mov_Imm64 $X10 0x3B808081; FmovWS 30 $X10
    # --- вершины: nv*3 Q20 -> float в g_vbuf
    Mov_Imm64 $X24 3; Mul $X24 $X21 $X24          # nv*3
    Mov_Label $X25 'g_vbuf'
    Movz64 $X26 0 0
L "gm_vl"
    Cmp $X26 $X24
    Bcc $CC_GE "gm_vd"
    Lsl_Imm $X10 $X26 3; Add_Reg $X10 $X10 $X20
    Ldr_Off $X11 $X10 0                           # Q20 int
    ScvtfS 0 11                                   # s0 = float(v)
    FmulS 0 0 31                                  # s0 *= 2^-20
    Lsl_Imm $X10 $X26 2; Add_Reg $X10 $X25 $X10
    Strs_Off 0 $X10 0
    Add_Imm $X26 $X26 1; Jmp "gm_vl"
L "gm_vd"
    # --- UV: nv*2 Q20 -> float в g_ubuf (uvp==0 -> оставить нули)
    Ldr_Off $X20 $X19 24                          # uvp
    Cbz $X20 "gm_ud"
    Mov_Imm64 $X24 2; Mul $X24 $X21 $X24          # nv*2
    Mov_Label $X25 'g_ubuf'
    Movz64 $X26 0 0
L "gm_ul"
    Cmp $X26 $X24
    Bcc $CC_GE "gm_ud"
    Lsl_Imm $X10 $X26 3; Add_Reg $X10 $X10 $X20
    Ldr_Off $X11 $X10 0
    ScvtfS 0 11
    FmulS 0 0 31
    Lsl_Imm $X10 $X26 2; Add_Reg $X10 $X25 $X10
    Strs_Off 0 $X10 0
    Add_Imm $X26 $X26 1; Jmp "gm_ul"
L "gm_ud"
    # --- нормали: nv*3 Q20 -> float в g_nbuf (np==0 -> (0,0,1) константа)
    Ldr_Off $X20 $X19 64                          # np
    Mov_Imm64 $X24 3; Mul $X24 $X21 $X24          # nv*3
    Mov_Label $X25 'g_nbuf'
    Movz64 $X26 0 0
    Cbz $X20 "gm_nl0"
L "gm_nl"
    Cmp $X26 $X24
    Bcc $CC_GE "gm_nd"
    Lsl_Imm $X10 $X26 3; Add_Reg $X10 $X10 $X20
    Ldr_Off $X11 $X10 0                           # Q20 int
    ScvtfS 0 11
    FmulS 0 0 31
    Lsl_Imm $X10 $X26 2; Add_Reg $X10 $X25 $X10
    Strs_Off 0 $X10 0
    Add_Imm $X26 $X26 1; Jmp "gm_nl"
L "gm_nl0"
    # np нет: нормаль (0,0,1) — лицевая освещённость
    Cmp $X26 $X24
    Bcc $CC_GE "gm_nd"
    Mov_Imm64 $X10 0x3F800000; FmovWS 0 $X10      # s0 = 1.0
    Lsl_Imm $X10 $X26 2; Add_Reg $X10 $X25 $X10
    Mov_Imm64 $X11 0; Str_Off $X11 $X10 0         # x,y = 0
    Strs_Off 0 $X10 8                             # z = 1.0
    Add_Imm $X26 $X26 3; Jmp "gm_nl0"
L "gm_nd"
    # --- MVP: 16 Q20 -> float в g_mvpf
    Ldr_Off $X20 $X19 16                          # mvp (16 qwords Q20)
    Mov_Label $X25 'g_mvpf'
    Movz64 $X26 0 0
L "gm_ml"
    Cmp_Imm $X26 16
    Bcc $CC_GE "gm_md"
    Lsl_Imm $X10 $X26 3; Add_Reg $X10 $X10 $X20
    Ldr_Off $X11 $X10 0
    ScvtfS 0 11
    FmulS 0 0 31
    Lsl_Imm $X10 $X26 2; Add_Reg $X10 $X25 $X10
    Strs_Off 0 $X10 0
    Add_Imm $X26 $X26 1; Jmp "gm_ml"
L "gm_md"
    # --- индексы: ni qwords -> dwords в g_ibuf
    Mov_Label $X25 'g_ibuf'
    Movz64 $X26 0 0
L "gm_il"
    Cmp $X26 $X23
    Bcc $CC_GE "gm_id"
    Lsl_Imm $X10 $X26 3; Add_Reg $X10 $X10 $X22
    Ldrw_Off $X11 $X10 0                          # low dword индекса
    Lsl_Imm $X10 $X26 2; Add_Reg $X10 $X25 $X10
    Strw_Off $X11 $X10 0
    Add_Imm $X26 $X26 1; Jmp "gm_il"
L "gm_id"
    # --- u_col: ARGB int -> vec4(r,g,b,a) /255 в g_colf
    Ldr_Off $X10 $X19 0                           # col
    Mov_Label $X24 'g_colf'
    Lsr_Imm $X11 $X10 16
    Lsl_Imm $X11 $X11 56; Lsr_Imm $X11 $X11 56
    ScvtfS 0 11; FmulS 0 0 30; Strs_Off 0 $X24 0   # r
    Lsr_Imm $X11 $X10 8
    Lsl_Imm $X11 $X11 56; Lsr_Imm $X11 $X11 56
    ScvtfS 0 11; FmulS 0 0 30; Strs_Off 0 $X24 4   # g
    Lsl_Imm $X11 $X10 56; Lsr_Imm $X11 $X11 56
    ScvtfS 0 11; FmulS 0 0 30; Strs_Off 0 $X24 8   # b
    Lsr_Imm $X11 $X10 24
    Lsl_Imm $X11 $X11 56; Lsr_Imm $X11 $X11 56
    ScvtfS 0 11; FmulS 0 0 30; Strs_Off 0 $X24 12  # a
    # --- программа + юниформы
    Mov_Label $X9 'g_prog3'; Ldr_Off $X0 $X9 0
    Bl "plt_glUseProgram"
    Mov_Label $X9 'g_locmvp'; Ldr_Off $X0 $X9 0
    Movz64 $X1 1 0; Movz64 $X2 1 0; Mov_Label $X3 'g_mvpf'
    Bl "plt_glUniformMatrix4fv"
    Mov_Label $X9 'g_loccol'; Ldr_Off $X0 $X9 0
    Movz64 $X1 1 0; Mov_Label $X2 'g_colf'
    Bl "plt_glUniform4fv"
    # u_htx = tex ? 1.0 : 0.0
    Ldr_Off $X10 $X19 8
    Cbz $X10 "gm_h0"
    Mov_Imm64 $X10 0x3F800000; Jmp "gm_hs"
L "gm_h0"
    Movz64 $X10 0 0
L "gm_hs"
    FmovWS 0 $X10
    Mov_Label $X9 'g_lochtx'; Ldr_Off $X0 $X9 0
    Bl "plt_glUniform1f"
    # текстура: g_texh[tex] или g_tex0 при tex==0
    Ldr_Off $X10 $X19 8
    Cbz $X10 "gm_t0"
    Lsl_Imm $X10 $X10 3
    Mov_Label $X9 'g_texh'; Add_Reg $X9 $X9 $X10
    Ldr_Off $X1 $X9 0
    Jmp "gm_tb"
L "gm_t0"
    Mov_Label $X9 'g_tex0'; Ldr_Off $X1 $X9 0
L "gm_tb"
    Mov_Imm64 $X0 3553; Bl "plt_glBindTexture"    # GL_TEXTURE_2D
    Mov_Label $X9 'g_loctx3'; Ldr_Off $X0 $X9 0
    Movz64 $X1 0 0
    Bl "plt_glUniform1i"
    # атрибуты: a_p (vec3), a_t (vec2) из скретчей
    Mov_Label $X9 'g_locp3'; Ldr_Off $X0 $X9 0
    Mov_Imm64 $X1 3; Mov_Imm64 $X2 0x1406         # GL_FLOAT
    Movz64 $X3 0 0; Movz64 $X4 0 0
    Mov_Label $X5 'g_vbuf'
    Bl "plt_glVertexAttribPointer"
    Mov_Label $X9 'g_loct3'; Ldr_Off $X0 $X9 0
    Mov_Imm64 $X1 2; Mov_Imm64 $X2 0x1406
    Movz64 $X3 0 0; Movz64 $X4 0 0
    Mov_Label $X5 'g_ubuf'
    Bl "plt_glVertexAttribPointer"
    Mov_Label $X9 'g_locn3'; Ldr_Off $X0 $X9 0
    Mov_Imm64 $X1 3; Mov_Imm64 $X2 0x1406
    Movz64 $X3 0 0; Movz64 $X4 0 0
    Mov_Label $X5 'g_nbuf'
    Bl "plt_glVertexAttribPointer"
    Mov_Label $X9 'g_locp3'; Ldr_Off $X0 $X9 0
    Bl "plt_glEnableVertexAttribArray"
    Mov_Label $X9 'g_loct3'; Ldr_Off $X0 $X9 0
    Bl "plt_glEnableVertexAttribArray"
    Mov_Label $X9 'g_locn3'; Ldr_Off $X0 $X9 0
    Bl "plt_glEnableVertexAttribArray"
    # drawElements(TRIANGLES, ni, UNSIGNED_INT, g_ibuf)
    Mov_Imm64 $X0 4
    Mov_Reg $X1 $X23
    Mov_Imm64 $X2 0x1405
    Mov_Label $X3 'g_ibuf'
    Bl "plt_glDrawElements"
    # одноразовый дамп gmesh: prog3/locs/nv/ni/verts/mvp/idx/col -> gmeshlog.bin
    Mov_Label $X9 'g_dbg5'; Ldr_Off $X10 $X9 0
    Cbnz $X10 "gm_nodbg"
    Mov_Imm64 $X10 1; Str_Off $X10 $X9 0
    Mov_Label $X14 'gmeshlog'
    Mov_Label $X9 'g_prog3'; Ldr_Off $X10 $X9 0; Str_Off $X10 $X14 0
    Mov_Label $X9 'g_locp3'; Ldr_Off $X10 $X9 0; Str_Off $X10 $X14 8
    Mov_Label $X9 'g_loct3'; Ldr_Off $X10 $X9 0; Str_Off $X10 $X14 16
    Mov_Label $X9 'g_locmvp'; Ldr_Off $X10 $X9 0; Str_Off $X10 $X14 24
    Mov_Label $X9 'g_loccol'; Ldr_Off $X10 $X9 0; Str_Off $X10 $X14 32
    Str_Off $X21 $X14 40                          # nv
    Str_Off $X23 $X14 48                          # ni
    Ldr_Off $X10 $X19 56; Str_Off $X10 $X14 56    # vp raw
    Ldr_Off $X10 $X19 16; Str_Off $X10 $X14 64    # mvp raw
    Ldr_Off $X10 $X19 0;  Str_Off $X10 $X14 72    # col raw
    Mov_Label $X9 'g_vbuf';  Ldr_Off $X10 $X9 0;  Str_Off $X10 $X14 80   # v0.xy
    Ldr_Off $X10 $X9 8;  Str_Off $X10 $X14 88                          # v0.zw
    Ldr_Off $X10 $X9 16; Str_Off $X10 $X14 96                          # v1.x
    Mov_Label $X9 'g_mvpf';  Ldr_Off $X10 $X9 0;  Str_Off $X10 $X14 104  # mvp[0,1]
    Ldr_Off $X10 $X9 16; Str_Off $X10 $X14 112                         # mvp[4,5]
    Mov_Label $X9 'g_ibuf';  Ldr_Off $X10 $X9 0;  Str_Off $X10 $X14 120  # idx0,1
    Mov_Label $X9 'g_colf';  Ldr_Off $X10 $X9 0;  Str_Off $X10 $X14 128
    Bl "plt_glGetError"; Str_Off $X0 $X14 136                          # glerr
    # framebuffer status + readback центра: рисуем ли вообще
    Mov_Imm64 $X0 0x8D40; Bl "plt_glCheckFramebufferStatus"
    Mov_Label $X14 'gmeshlog'; Str_Off $X0 $X14 144                   # fbstatus
    Mov_Imm64 $X0 180; Mov_Imm64 $X1 410; Mov_Imm64 $X2 1; Mov_Imm64 $X3 1
    Mov_Imm64 $X4 0x1908; Mov_Imm64 $X5 0x1401
    Mov_Label $X6 'g_pixbuf'
    Bl "plt_glReadPixels"
    Mov_Label $X9 'g_pixbuf'; Ldr_Off $X10 $X9 0
    Mov_Label $X14 'gmeshlog'; Str_Off $X10 $X14 152                  # px
    Bl "plt_glGetError"; Mov_Label $X14 'gmeshlog'; Str_Off $X0 $X14 160  # glerr2
    # полная mvp[8..15] (z/w-строки)
    Mov_Label $X9 'g_mvpf';  Ldr_Off $X10 $X9 32; Str_Off $X10 $X14 168
    Ldr_Off $X10 $X9 40; Str_Off $X10 $X14 176
    Ldr_Off $X10 $X9 48; Str_Off $X10 $X14 184
    Ldr_Off $X10 $X9 56; Str_Off $X10 $X14 192
    Ldr_Off $X10 $X24 0; Str_Off $X10 $X14 200                        # colf повторно
    Mov_Imm64 $X0 0xFFFFFFFFFFFFFF9C
    Mov_Label $X1 'dbg_path5'
    Mov_Imm64 $X2 0x241; Mov_Imm64 $X3 420
    SysNr $NR_openat
    Cmp_Imm $X0 0; Bcc $CC_LT "gm_nodbg"
    Mov_Reg $X15 $X0
    Mov_Label $X1 'gmeshlog'; Mov_Imm64 $X2 208
    SysNr $NR_write
    Mov_Reg $X0 $X15; SysNr $NR_close
L "gm_nodbg"
    Ldr_Post $X28 $XSP 16; Ldr_Post $X27 $XSP 16; Ldr_Post $X26 $XSP 16
    Ldr_Post $X25 $XSP 16; Ldr_Post $X24 $XSP 16
    Ldr_Post $X23 $XSP 16; Ldr_Post $X22 $XSP 16
    Ldr_Post $X21 $XSP 16; Ldr_Post $X20 $XSP 16
    Ldr_Post $XLR $XSP 16
L "gm_skip"
    Add_Imm $X19 $X19 64
    Ret

# sys 3: alloc(size) -> ptr
L "api_alloc"
    Ldr_Off $X9 $X19 0
    Add_Imm $X9 $X9 15
    Lsr_Imm $X9 $X9 4
    Lsl_Imm $X9 $X9 4
    Mov_Label $X10 'g_heapp'
    Ldr_Off $X11 $X10 0
    Cbnz $X11 "al_have"
    Mov_Label $X11 'heap'
    Str_Off $X11 $X10 0
L "al_have"
    Add_Reg $X12 $X11 $X9
    Str_Off $X12 $X10 0
    Str_Off $X11 $X19 0
    Ret

# sys 4: fwrite(path,ptr,len)
L "api_fwrite"
    Ldr_Off $X9  $X19 16
    Ldr_Off $X10 $X19 8
    Ldr_Off $X11 $X19 0
    Mov_Imm64 $X0 0xFFFFFFFFFFFFFF9C
    Mov_Reg $X1 $X9
    Mov_Imm64 $X2 0x241
    Mov_Imm64 $X3 420
    SysNr $NR_openat
    Cmp_Imm $X0 0
    Bcc $CC_LT "fw_fail"
    Mov_Reg $X14 $X0
    Mov_Reg $X1 $X10
    Mov_Reg $X2 $X11
    SysNr $NR_write
    Mov_Reg $X0 $X14
    SysNr $NR_close
L "fw_fail"
    Add_Imm $X19 $X19 16
    Ret

# sys 5: fread(path) -> ptr size
L "api_fread"
    Ldr_Off $X9 $X19 0
    Mov_Imm64 $X0 0xFFFFFFFFFFFFFF9C
    Mov_Reg $X1 $X9
    Movz64 $X2 0 0; Movz64 $X3 0 0
    SysNr $NR_openat
    Cmp_Imm $X0 0
    Bcc $CC_LT "fr_fail"
    Mov_Reg $X14 $X0
    Mov_Reg $X0 $X14; Movz64 $X1 0 0; Movz64 $X2 2 0
    SysNr $NR_lseek
    Mov_Reg $X15 $X0
    Mov_Reg $X0 $X14; Movz64 $X1 0 0; Movz64 $X2 0 0
    SysNr $NR_lseek
    Mov_Label $X10 'g_heapp'
    Ldr_Off $X11 $X10 0
    Cbnz $X11 "fr_hp"
    Mov_Label $X11 'heap'
    Str_Off $X11 $X10 0
L "fr_hp"
    Mov_Reg $X0 $X14; Mov_Reg $X1 $X11; Mov_Reg $X2 $X15
    SysNr $NR_read
    Add_Reg $X12 $X11 $X15
    Add_Imm $X12 $X12 16
    Str_Off $X12 $X10 0
    Mov_Reg $X0 $X14
    SysNr $NR_close
    Add_Imm $X19 $X19 8
    Str_Pre $X11 $X19 -8
    Str_Pre $X15 $X19 -8
    Ret
L "fr_fail"
    Add_Imm $X19 $X19 8
    Movz64 $X9 0
    Str_Pre $X9 $X19 -8
    Str_Pre $X9 $X19 -8
    Ret

# sys 6: nsocket(proto,ipBE,port) -> fd
L "api_nsocket"
    Ldr_Off $X9  $X19 16
    Ldr_Off $X10 $X19 8
    Rev32 $X10 $X10
    Ldr_Off $X11 $X19 0
    Mov_Label $X12 'wsa_addr'
    Movz64 $X13 2 0
    Strh_Off $X13 $X12 0
    Rev16 $X11 $X11
    Strh_Off $X11 $X12 2
    Strw_Off $X10 $X12 4
    Str_Off $XZR $X12 8
    Movz64 $X0 2 0; Mov_Reg $X1 $X9; Movz64 $X2 0 0
    SysNr $NR_socket
    Cmp_Imm $X0 0
    Bcc $CC_LT "ns_fail"
    Mov_Reg $X14 $X0
    Mov_Reg $X0 $X14
    Mov_Label $X1 'wsa_addr'
    Movz64 $X2 16 0
    SysNr $NR_connect
    Cmp_Imm $X0 0
    Bcc $CC_LT "ns_fail"
    Mov_Label $X3 'wsa_opt'
    Movz64 $X5 60 0
    Str_Off $X5 $X3 0
    Mov_Reg $X0 $X14
    Movz64 $X1 1 0
    Movz64 $X2 20 0
    Movz64 $X4 16 0
    SysNr $NR_setsockopt
    Add_Imm $X19 $X19 16
    Str_Off $X14 $X19 0
    Ret
L "ns_fail"
    Add_Imm $X19 $X19 16
    Str_Off $X0 $X19 0
    Ret

# sys 7: nsend(fd,buf,len) -> sent | -errno
L "api_nsend"
    Ldr_Off $X0 $X19 16
    Ldr_Off $X1 $X19 8
    Ldr_Off $X2 $X19 0
    Movz64 $X3 0 0; Movz64 $X4 0 0; Movz64 $X5 0 0
    SysNr $NR_sendto
    Add_Imm $X19 $X19 16
    Str_Off $X0 $X19 0
    Ret

# sys 8: nrecv(fd,buf,max) — fd0 -> drain AInputQueue -> записи протокола
# запись: [u32 type=1][u32 0][u64 x | y<<32]
L "api_nrecv"
    Str_Pre $XLR $XSP -16
    Movz64 $X10 110 0; Bl "ev_write"              # 'n' = nrecv
    Mov_Label $X9 'nr_state'
    Ldr_Off $X10 $X19 8                         # buf
    Str_Off $X10 $X9 0
    Ldr_Off $X10 $X19 0                         # max
    Str_Off $X10 $X9 8
    Str_Off $XZR $X9 16                         # n=0
    Mov_Label $X9 'g_iq'
    Ldr_Off $X11 $X9 0
    Mov_Label $X9 'g_iq_attached'
    Ldr_Off $X10 $X9 0
    Cmp $X10 $X11
    Bcc $CC_EQ "ar_queue_attached"
    Cbz $X10 "ar_attach"
    Mov_Reg $X0 $X10
    Bl "plt_AInputQueue_detachLooper"
    Mov_Label $X9 'g_iq_attached'
    Str_Off $XZR $X9 0
    Mov_Label $X9 'g_iq'
    Ldr_Off $X11 $X9 0
L "ar_attach"
    Cbz $X11 "ar_fin"
    Mov_Reg $X0 $X11
    Mov_Label $X9 'g_looper'
    Ldr_Off $X1 $X9 0
    Cbz $X1 "ar_fin"
    Movz64 $X2 1 0
    Movz64 $X3 0 0
    Movz64 $X4 0 0
    Bl "plt_AInputQueue_attachLooper"
    Mov_Label $X9 'g_iq'
    Ldr_Off $X10 $X9 0
    Mov_Label $X9 'g_iq_attached'
    Str_Off $X10 $X9 0
    Movz64 $X10 97 0
    Bl "ev_write"                               # 'a' = input queue attached
L "ar_queue_attached"
    Movz64 $X0 0 0
    Movz64 $X1 0 0
    Movz64 $X2 0 0
    Movz64 $X3 0 0
    Bl "plt_ALooper_pollOnce"
    Mov_Label $X9 'g_iq'
    Ldr_Off $X11 $X9 0
    Cbz $X11 "ar_fin"
L "ar_loop"
    Mov_Label $X9 'nr_state'
    Ldr_Off $X10 $X9 16                         # n
    Add_Imm $X10 $X10 16
    Ldr_Off $X11 $X9 8                          # max
    Cmp $X10 $X11
    Bcc $CC_GT "ar_fin"
    Mov_Label $X9 'g_iq'
    Ldr_Off $X0 $X9 0
    Cbz $X0 "ar_fin"
    Mov_Label $X1 'ev_slot'
    Bl "plt_AInputQueue_getEvent"
    Cmp_Imm $X0 0
    Bcc $CC_NE "ar_fin"
    Mov_Label $X9 'ev_slot'
    Ldr_Off $X0 $X9 0
    Bl "plt_AInputEvent_getType"
    # debug: тип события в events.bin
    Mov_Reg $X17 $X0
    Add_Imm $X10 $X0 48                         # '0'+type
    Bl "ev_write"
    Mov_Reg $X0 $X17
    Cmp_Imm $X0 2
    Bcc $CC_NE "ar_finev"
    Mov_Label $X9 'ev_slot'
    Ldr_Off $X0 $X9 0
    Bl "plt_AMotionEvent_getAction"
    Movz64 $X9 0xFF 0
    And_Reg $X0 $X0 $X9
    Cmp_Imm $X0 2
    Bcc $CC_GT "ar_finev"                       # только DOWN(0)/UP(1)/MOVE(2)
    Add_Imm $X15 $X0 1                          # type = action+1
    Mov_Label $X9 'nr_state'
    Str_Off $X15 $X9 24                         # keep across NDK calls
    Mov_Label $X9 'ev_slot'
    Ldr_Off $X0 $X9 0
    Movz64 $X1 0 0
    Bl "plt_AMotionEvent_getX"
    FcvtzsS $X14 0                              # x (dword->qword ok)
    Mov_Label $X9 'nr_state'
    Str_Off $X14 $X9 32                         # x0-x18 are caller-saved
    Mov_Label $X9 'ev_slot'
    Ldr_Off $X0 $X9 0
    Movz64 $X1 0 0
    Bl "plt_AMotionEvent_getY"
    FcvtzsS $X9 0
    Lsl_Imm $X9 $X9 32                          # y<<32
    Mov_Label $X10 'nr_state'
    Ldr_Off $X14 $X10 32
    Orr_Reg $X9 $X9 $X14                        # x | y<<32
    Ldr_Off $X15 $X10 24
    Ldr_Off $X11 $X10 16                        # n
    Ldr_Off $X12 $X10 0                         # buf
    Add_Reg $X12 $X12 $X11                      # buf+n
    Strw_Off $X15 $X12 0
    Strw_Off $XZR $X12 4
    Str_Off $X9 $X12 8
    Add_Imm $X11 $X11 16
    Str_Off $X11 $X10 16                        # n += 16
L "ar_finev"
    Mov_Label $X9 'g_iq'
    Ldr_Off $X0 $X9 0
    Mov_Label $X9 'ev_slot'
    Ldr_Off $X1 $X9 0
    Movz64 $X2 1 0
    Bl "plt_AInputQueue_finishEvent"
    Jmp "ar_loop"
L "ar_fin"
    Mov_Label $X9 'nr_state'
    Ldr_Off $X13 $X9 16
    Ldr_Post $XLR $XSP 16
    Add_Imm $X19 $X19 16
    Str_Off $X13 $X19 0
    Ret

# sys 9: nclose(fd) -> 0|-errno
L "api_nclose"
    Ldr_Off $X0 $X19 0
    SysNr $NR_close
    Str_Off $X0 $X19 0
    Ret

# sys 10: nexec(cmd asciiz) -> exitcode
L "api_nexec"
    Ldr_Off $X9 $X19 0
    Mov_Label $X10 'nx_argv'
    Mov_Label $X11 'nx_sh'
    Str_Off $X11 $X10 0
    Mov_Label $X11 'nx_c'
    Str_Off $X11 $X10 8
    Str_Off $X9 $X10 16
    Str_Off $XZR $X10 24
    Movz64 $X0 17 0
    Movz64 $X1 0 0
    Movz64 $X2 0 0
    Movz64 $X3 0 0
    Movz64 $X4 0 0
    SysNr $NR_clone
    Cmp_Imm $X0 0
    Bcc $CC_EQ "nx_child"
    Mov_Label $X1 'nx_status'
    Movz64 $X2 0 0
    Movz64 $X3 0 0
    SysNr $NR_wait4
    Mov_Label $X10 'nx_status'
    Ldr_Off $X11 $X10 0
    Lsr_Imm $X11 $X11 8
    Movz64 $X12 255 0
    And_Reg $X11 $X11 $X12
    Str_Off $X11 $X19 0
    Ret
L "nx_child"
    Mov_Label $X0 'nx_sh'
    Mov_Label $X1 'nx_argv'
    Movz64 $X2 0 0
    SysNr $NR_execve
    Neg $X0 $X0
    SysNr $NR_exit_group

# sys 11: nsleep(ms)
L "api_nsleep"
    Str_Pre $XLR $XSP -16; Movz64 $X10 98 0; Bl "ev_write"; Ldr_Post $XLR $XSP 16  # 'b'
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
    SysNr $NR_nanosleep
    Ret

# sys 12: ntime() -> ms (CLOCK_MONOTONIC)
L "api_ntime"
    Movz64 $X0 1 0
    Mov_Label $X1 'tspec'
    SysNr $NR_clock_gettime
    Mov_Label $X10 'tspec'
    Ldr_Off $X11 $X10 0
    Ldr_Off $X12 $X10 8
    Mov_Imm64 $X13 1000
    Mul $X11 $X11 $X13
    Mov_Imm64 $X13 1000000
    Udiv $X12 $X12 $X13
    Add_Reg $X11 $X11 $X12
    Str_Pre $X11 $X19 -8
    Ret

# sys 13: fappend(path,ptr,len)
L "api_fappend"
    Ldr_Off $X9  $X19 16
    Ldr_Off $X10 $X19 8
    Ldr_Off $X11 $X19 0
    Mov_Imm64 $X0 0xFFFFFFFFFFFFFF9C
    Mov_Reg $X1 $X9
    Mov_Imm64 $X2 0x441
    Mov_Imm64 $X3 420
    SysNr $NR_openat
    Cmp_Imm $X0 0
    Bcc $CC_LT "fa_fail"
    Mov_Reg $X14 $X0
    Mov_Reg $X1 $X10
    Mov_Reg $X2 $X11
    SysNr $NR_write
    Mov_Reg $X0 $X14
    SysNr $NR_close
L "fa_fail"
    Add_Imm $X19 $X19 16
    Ret

# sys 14: nlisten(port,backlog) -> fd | -errno
L "api_nlisten"
    Ldr_Off $X9  $X19 8
    Ldr_Off $X10 $X19 0
    Mov_Label $X12 'wsa_addr'
    Movz64 $X13 2 0
    Strh_Off $X13 $X12 0
    Rev16 $X9 $X9
    Strh_Off $X9 $X12 2
    Strw_Off $XZR $X12 4
    Str_Off $XZR $X12 8
    Movz64 $X0 2 0; Movz64 $X1 1 0; Movz64 $X2 0 0
    SysNr $NR_socket
    Cmp_Imm $X0 0
    Bcc $CC_LT "nl_fail"
    Mov_Reg $X14 $X0
    Mov_Label $X3 'wsa_opt'
    Movz64 $X5 1 0
    Strw_Off $X5 $X3 0
    Mov_Reg $X0 $X14
    Movz64 $X1 1 0
    Movz64 $X2 2 0
    Movz64 $X4 4 0
    SysNr $NR_setsockopt
    Mov_Reg $X0 $X14
    Mov_Label $X1 'wsa_addr'
    Movz64 $X2 16 0
    SysNr $NR_bind
    Cmp_Imm $X0 0
    Bcc $CC_LT "nl_fail"
    Mov_Reg $X0 $X14
    Mov_Reg $X1 $X10
    SysNr $NR_listen
    Cmp_Imm $X0 0
    Bcc $CC_LT "nl_fail"
    Add_Imm $X19 $X19 8
    Str_Off $X14 $X19 0
    Ret
L "nl_fail"
    Add_Imm $X19 $X19 8
    Str_Off $X0 $X19 0
    Ret

# sys 15: naccept(listenfd) -> connfd | -errno
L "api_naccept"
    Ldr_Off $X0 $X19 0
    Movz64 $X1 0 0
    Movz64 $X2 0 0
    SysNr $NR_accept
    Cmp_Imm $X0 0
    Bcc $CC_LT "na_fail"
    Mov_Reg $X14 $X0
    Mov_Label $X3 'wsa_opt'
    Movz64 $X5 60 0
    Str_Off $X5 $X3 0
    Mov_Reg $X0 $X14
    Movz64 $X1 1 0
    Movz64 $X2 20 0
    Movz64 $X4 16 0
    SysNr $NR_setsockopt
    Str_Off $X14 $X19 0
    Ret
L "na_fail"
    Str_Off $X0 $X19 0
    Ret

# sys 16: nargv() -> 0 (в .so argv нет)
L "api_nargv"
    Movz64 $X9 0 0
    Str_Pre $X9 $X19 -8
    Ret

# ============================================================
#  трансляция .nb -> aarch64
# ============================================================
SYSNAME() { case $1 in
    0) echo sys_exit;; 1) echo api_print;; 2) echo api_pint;;
    3) echo api_alloc;; 4) echo api_fwrite;; 5) echo api_fread;;
    6) echo api_nsocket;; 7) echo api_nsend;; 8) echo api_nrecv;;
    9) echo api_nclose;; 10) echo api_nexec;; 11) echo api_nsleep;;
    12) echo api_ntime;; 13) echo api_fappend;; 14) echo api_nlisten;;
    15) echo api_naccept;; 16) echo api_nargv;;
    17) echo api_gquads;; 18) echo api_gtex;; 19) echo api_gok;;
    20) echo api_gtexp;; 21) echo api_gmesh;;
    *) echo op_bad;; esac; }

. ./v2emit.sh

# ============================================================
#  PLT-заглушки
# ============================================================
for nm in "${IMPORTS[@]}"; do L "plt_$nm"; PLT "$nm"; done

# ============================================================
#  конец кода — паддинг до страницы, затем RW-данные
# ============================================================
CODE_END=${#C[@]}
DATA_PAD_END=$(( (HDRSZ + CODE_END + 4095) / 4096 * 4096 - HDRSZ ))
while (( ${#C[@]} < DATA_PAD_END )); do B 0; done

L "got"; for nm in "${IMPORTS[@]}"; do L "got_$nm"; U64 0; done

L "gdata"
if ((DSZ > 0)); then B "${BIN[@]:$DATA0:$DSZ}"; fi

L "g_heapp";   U64 0
L "gsz";       U64 0
L "g_activity"; U64 0
L "g_tid";     U64 0
L "g_window";  U64 0
L "g_iq";      U64 0
L "g_looper";  U64 0
L "g_iq_attached"; U64 0
L "ev_slot";   U64 0
L "nr_state";  U64 0; U64 0; U64 0; U64 0; U64 0 # buf, max, n, type, x
L "wbuf";      U64 0; U64 0; U64 0; U64 0; U64 0; U64 0; U64 0; U64 0
L "wsa_addr";  B 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0
L "wsa_opt";   B 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0
L "tspec";     B 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0
L "nx_status"; B 0 0 0 0 0 0 0 0
L "nx_argv";   B 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0
L "nx_sh";     B 0x2F 0x62 0x69 0x6E 0x2F 0x73 0x68 0x00   # "/bin/sh"
L "nx_c";      B 0x2D 0x63 0x00                          # "-c"
L "g_abirsp";  U64 0
L "g_dbg";     U64 0
L "g_dbg2";    U64 0
L "g_dbg3";    U64 0
L "g_dbg4";    U64 0
L "g_dbg5";    U64 0
L "dbg_nowin"; B 0x2F 0x64 0x61 0x74 0x61 0x2F 0x64 0x61 0x74 0x61 0x2F 0x63 0x6F 0x6D 0x2E 0x6E 0x73 0x2E 0x63 0x72 0x6F 0x77 0x2F 0x66 0x69 0x6C 0x65 0x73 0x2F 0x6E 0x6F 0x77 0x69 0x6E 0x2E 0x62 0x69 0x6E 0  # ".../nowin.bin"
L "dbg_events"; B 0x2F 0x64 0x61 0x74 0x61 0x2F 0x64 0x61 0x74 0x61 0x2F 0x63 0x6F 0x6D 0x2E 0x6E 0x73 0x2E 0x63 0x72 0x6F 0x77 0x2F 0x66 0x69 0x6C 0x65 0x73 0x2F 0x65 0x76 0x65 0x6E 0x74 0x73 0x2E 0x62 0x69 0x6E 0  # ".../events.bin"
L "dbg_evbuf"; B 0 0 0 0 0 0 0 0
L "g_frames";  U64 0; U64 0
L "dbg_fb";    B 0x2F 0x64 0x61 0x74 0x61 0x2F 0x64 0x61 0x74 0x61 0x2F 0x63 0x6F 0x6D 0x2E 0x6E 0x73 0x2E 0x63 0x72 0x6F 0x77 0x2F 0x66 0x69 0x6C 0x65 0x73 0x2F 0x66 0x62 0x2E 0x62 0x69 0x6E 0  # "/data/data/com.nlang.app/files/fb.bin"

# ============ GLES2 данные ============
L "g_eglok"
# NOGL=1 forces the ANativeWindow software-blit path for device diagnosis.
if (( ${NOGL:-0} != 0 )); then U64 -1; else U64 0; fi
L "g_m1";     U64 0
L "g_m2";     U64 0
L "g_m3";     U64 0
L "g_m4";     U64 0
L "g_dpy";    U64 0
L "g_cfg";    U64 0
L "g_surf";   U64 0
L "g_eglwin"; U64 0
L "g_ctx";    U64 0
L "g_ncfg";   U64 0
L "g_prog";   U64 0
L "g_shv";    U64 0
L "g_shf";    U64 0
L "g_locp";   U64 0
L "g_loct";   U64 0
L "g_locs";   U64 0
L "g_tex0";   U64 0
L "g_qptr";   U64 0
L "g_qn";     U64 0
L "sh_pptr";  U64 0
L "g_texp";   for _ in {1..16}; do U64 0; done
L "g_texwh";  for _ in {1..16}; do U64 0; done
L "g_texh";   for _ in {1..16}; do U64 0; done
L "vpos";     for _ in {1..32}; do B 0; done
L "vpos2";    for _ in {1..32}; do B 0; done
L "vuv";      for _ in {1..32}; do B 0; done
L "vsh";      for _ in {1..16}; do B 0; done
L "vsh2";     for _ in {1..16}; do B 0; done
# egl атрибуты (dword'ы): RGBA8 + ES2 + WINDOW + NONE
L "egl_at";   W32A 0x3024 8 0x3023 8 0x3022 8 0x3021 8 0x3025 16 0x3040 4 0x3033 4 0x3038
L "ctx_at";   W32A 0x3098 2 0x3038
# шейдеры: pos/uv/shade как normalized int-атрибуты
L "vs_src";   EmStr '#version 100
attribute vec2 a_p;attribute vec2 a_t;attribute float a_s;varying vec2 v_t;varying float v_s;void main(){v_t=a_t;v_s=a_s;gl_Position=vec4(a_p,0.0,1.0);}'
L "fs_src";   EmStr '#version 100
precision mediump float;varying vec2 v_t;varying float v_s;uniform sampler2D u_tx;void main(){gl_FragColor=texture2D(u_tx,v_t)*v_s;}'
L "nm_ap";    EmStr 'a_p'
L "nm_at";    EmStr 'a_t'
L "nm_as";    EmStr 'a_s'
L "nm_an";    EmStr 'a_n'
L "nm_utx";   EmStr 'u_tx'
# ---- gmesh (sys21): 3D-программа, локации, скретчи Q20->f32 ----
L "g_prog3";  U64 0
L "g_shv3";   U64 0
L "g_shf3";   U64 0
L "g_locp3";  U64 0
L "g_loct3";  U64 0
L "g_locn3";  U64 0
L "g_locmvp"; U64 0
L "g_loccol"; U64 0
L "g_lochtx"; U64 0
L "g_loctx3"; U64 0
L "g_vbuf";   for _ in {1..1048576}; do B 0; done  # до 87381 вершин float3
L "g_ubuf";   for _ in {1..524288}; do B 0; done   # до 87381 пар float2
L "g_nbuf";   for _ in {1..1048576}; do B 0; done  # до 87381 нормалей float3
L "g_ibuf";   for _ in {1..262144}; do B 0; done   # до 65536 индексов u32
L "g_pixbuf"; for _ in {1..8}; do B 0; done        # glReadPixels скретч
L "g_mvpf";   for _ in {1..256}; do B 0; done      # 64 float = mat4
L "g_colf";   for _ in {1..16}; do B 0; done       # vec4 цвет
L "vs3_src";  EmStr 'attribute vec3 a_p;attribute vec2 a_t;attribute vec3 a_n;uniform mat4 u_mvp;varying vec2 v_t;varying float v_l;void main(){v_t=a_t;vec3 n=normalize(mat3(u_mvp)*a_n);vec3 l=normalize(vec3(0.35,0.7,0.55));v_l=max(dot(n,l),0.0)*0.75+0.25;gl_Position=u_mvp*vec4(a_p,1.0);}'
L "fs3_src";  EmStr 'precision mediump float;varying vec2 v_t;varying float v_l;uniform vec4 u_col;uniform float u_htx;uniform sampler2D u_tx;void main(){vec4 c=mix(u_col,texture2D(u_tx,v_t),u_htx);gl_FragColor=vec4(c.rgb*v_l,c.a);}'
L "nm_mvp";   EmStr 'u_mvp'
L "nm_col";   EmStr 'u_col'
L "nm_htx";   EmStr 'u_htx'
# встроенный набор текстур (sys20): [NTEX][w:dword h:dword off:qword]*NTEX + пиксели
L "texblob"
if [ -f tex.bin ]; then
    mapfile -t _tb < <(od -An -v -tu1 tex.bin | tr ' ' '\n' | grep -v '^$')
    B "${_tb[@]}"
    unset _tb
    echo "texblob: встроено $(stat -c%s tex.bin) байт"
else
    U64 0                                           # NTEX=0
fi
L "dbg_frames"; B 0x2F 0x64 0x61 0x74 0x61 0x2F 0x64 0x61 0x74 0x61 0x2F 0x63 0x6F 0x6D 0x2E 0x6E 0x73 0x2E 0x63 0x72 0x6F 0x77 0x2F 0x66 0x69 0x6C 0x65 0x73 0x2F 0x66 0x72 0x61 0x6D 0x65 0x73 0x2E 0x62 0x69 0x6E 0  # "/data/data/com.nlang.app/files/frames.bin"
L "dbg_path";  B 0x2F 0x64 0x61 0x74 0x61 0x2F 0x64 0x61 0x74 0x61 0x2F 0x63 0x6F 0x6D 0x2E 0x6E 0x73 0x2E 0x63 0x72 0x6F 0x77 0x2F 0x66 0x69 0x6C 0x65 0x73 0x2F 0x77 0x62 0x75 0x66 0x2E 0x62 0x69 0x6E 0  # "/data/data/com.nlang.app/files/wbuf.bin"
L "dbg_win";   B 0x2F 0x64 0x61 0x74 0x61 0x2F 0x64 0x61 0x74 0x61 0x2F 0x63 0x6F 0x6D 0x2E 0x6E 0x73 0x2E 0x63 0x72 0x6F 0x77 0x2F 0x66 0x69 0x6C 0x65 0x73 0x2F 0x77 0x69 0x6E 0x2E 0x62 0x69 0x6E 0 # "/data/data/com.nlang.app/files/win.bin"
L "dbg_path2"; EmStr '/data/data/com.nlang.app/files/vslog.bin'
L "dbg_path3"; EmStr '/data/data/com.nlang.app/files/glver.bin'
L "dbg_path4"; EmStr '/data/data/com.nlang.app/files/glext.bin'
L "dbg_path5"; EmStr '/data/data/com.nlang.app/files/gmeshlog.bin'
L "files_dir"; EmStr '/data/data/com.nlang.app/files'
L "gmeshlog";  for _ in {1..256}; do B 0; done
L "vslog";     for _ in {1..1024}; do B 0; done
while (( ${#C[@]} & 3 )); do B 0; done
L "itobuf";    B 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0
L "itobuf_end"
while (( ${#C[@]} & 15 )); do B 0; done  # bss на 16-границе (sp клона -> 16-align)

Bss_Label 'vstack'    0x100000
Bss_Label 'thrstack'  0x80000
Bss_Label 'heap'      $((HEAP_MB * 1024 * 1024))

# ============================================================
#  резолв + патч dynmeta + ELF64 ET_DYN
# ============================================================
resolve_code $TVA
CODE_N=${#C[@]}

vaddr_of() { local n=$1
    if [ -n "${LABELS[$n]+x}" ]; then echo $(( TVA + ${LABELS[$n]} ));
    else echo $(( TVA + ${#C[@]} + ${BSS[$n]:-0} )); fi; }

# dynsym: st_value экспорта
putb64 $SYMPVAL $(vaddr_of ANativeActivity_onCreate)
# rela.plt: r_offset = got slot vaddr
for ((i=0; i<NIMP; i++)); do
    putb64 $((RELAPOS + i*24)) $(vaddr_of "got_${IMPORTS[$i]}")
done
# dynamic entries
dynde() { local i=$1 tag=$2 val=$3
    putb64 $((DYNPOS + i*16)) $tag; putb64 $((DYNPOS + i*16 + 8)) $val; }
dynde 0 1 ${STRPOS[libandroid.so]}
dynde 1 1 ${STRPOS[libc.so]}
dynde 2 4 $(vaddr_of dthash)
dynde 3 5 $(vaddr_of dynstr)
dynde 4 6 $(vaddr_of dynsym)
dynde 5 23 $(vaddr_of relaplt)
dynde 6 2 $((NIMP * 24))
dynde 7 20 7
dynde 8 10 ${#STRB[@]}
dynde 9 11 24
dynde 10 1 ${STRPOS[libEGL.so]}
dynde 11 1 ${STRPOS[libGLESv2.so]}
dynde 12 0 0

filesz=$((HDRSZ + CODE_N))
DATA_OFF=$((HDRSZ + DATA_PAD_END))
memsz2=$((filesz - DATA_OFF + BSS_TOTAL))

declare -a ELF=()
EB()  { local x; for x in "$@"; do ELF+=($((x & 0xFF))); done; }
E16() { local v=$1 i; for i in 0 1; do EB $(( (v >> (8*i)) & 0xFF )); done; }
E32() { local v=$1 i; for i in 0 1 2 3; do EB $(( (v >> (8*i)) & 0xFF )); done; }
E64() { local v=$1 i; for i in 0 1 2 3 4 5 6 7; do EB $(( (v >> (8*i)) & 0xFF )); done; }

EB 0x7F 0x45 0x4C 0x46
EB 2 1 1 0
EB 0 0 0 0 0 0 0 0
E16 3; E16 0xB7; E32 1                        # ET_DYN, aarch64
# shstrtab после файлового конца, shent-таблица за ним
SHSTR_OFF=$filesz
SHSTRBYTES=(0 0x2E 0x73 0x68 0x73 0x74 0x72 0x74 0x61 0x62 0 0x2E 0x74 0x65 0x78 0x74 0 0x2E 0x64 0x79 0x6E 0x61 0x6D 0x69 0x63 0 0x2E 0x64 0x79 0x6E 0x73 0x79 0x6D 0 0x2E 0x64 0x79 0x6E 0x73 0x74 0x72 0 0x2E 0x68 0x61 0x73 0x68 0 0x2E 0x72 0x65 0x6C 0x61 0x2E 0x70 0x6C 0x74 0 0x2E 0x64 0x61 0x74 0x61 0 0x2E 0x62 0x73 0x73 0)
# имена: .shstrtab=1 .text=11 .dynamic=16 .dynsym=25 .dynstr=33 .hash=41 .rela.plt=47 .data=57 .bss=63
SHENT_OFF=$(( (SHSTR_OFF + ${#SHSTRBYTES[@]} + 7) / 8 * 8 ))
E64 $(vaddr_of ANativeActivity_onCreate); E64 64; E64 $SHENT_OFF; E32 0
E16 64; E16 56; E16 $NPH; E16 64; E16 10; E16 1
# PT_LOAD RX: [0 .. DATA_OFF)
E32 1; E32 5
E64 0; E64 $BASE; E64 $BASE; E64 $DATA_OFF; E64 $DATA_OFF; E64 0x1000
# PT_LOAD RW: [DATA_OFF .. filesz) + bss
E32 1; E32 6
E64 $DATA_OFF; E64 $((BASE + DATA_OFF)); E64 $((BASE + DATA_OFF))
E64 $((filesz - DATA_OFF)); E64 $memsz2; E64 0x1000
# PT_DYNAMIC
E32 2; E32 4
E64 $HDRSZ; E64 $((BASE + HDRSZ)); E64 $((BASE + HDRSZ))
E64 $((DYN_N * 16)); E64 $((DYN_N * 16)); E64 8
# PT_GNU_STACK (не-исполняемый стек)
E32 0x6474E551; E32 6
E64 0; E64 0; E64 0; E64 0; E64 0; E64 16
while (( ${#ELF[@]} < HDRSZ )); do EB 0; done
ELF+=("${C[@]}")
# shstrtab + shent-таблица (bionic требует секцию .dynamic)
EB "${SHSTRBYTES[@]}"
while (( ${#ELF[@]} < SHENT_OFF )); do EB 0; done
SH() { local name=$1 type=$2 flags=$3 addr=$4 off=$5 sz=$6 link=$7 info=$8 al=$9 es=${10}
    E32 $name; E32 $type; E64 $flags; E64 $addr; E64 $off; E64 $sz
    E32 $link; E32 $info; E64 $al; E64 $es; }
SH 0    0  0 0 0 0 0 0 0 0                                        # null
SH 1    3  0 0 $SHSTR_OFF ${#SHSTRBYTES[@]} 0 0 1 0               # .shstrtab
SH 11   1  6 $(vaddr_of dynsec) $HDRSZ $DATA_PAD_END 0 0 16 0     # .text (код+мета)
SH 16   6  3 $((BASE + HDRSZ)) $HDRSZ $((DYN_N * 16)) 5 0 8 16    # .dynamic
SH 25   11 2 $((BASE + HDRSZ + SYMPOS)) $((HDRSZ + SYMPOS)) $(((NIMP + 2) * 24)) 5 1 8 24  # .dynsym
SH 33   3  2 $((BASE + HDRSZ + ${LABELS[dynstr]})) $((HDRSZ + ${LABELS[dynstr]})) ${#STRB[@]} 0 0 1 0  # .dynstr
SH 41   5  2 $((BASE + HDRSZ + ${LABELS[dthash]})) $((HDRSZ + ${LABELS[dthash]})) $(((4 + 1 + NIMP + 2) * 4)) 4 0 8 4  # .hash
SH 47   4  2 $((BASE + HDRSZ + RELAPOS)) $((HDRSZ + RELAPOS)) $((NIMP * 24)) 4 0 8 24  # .rela.plt
SH 57   1  3 $((BASE + DATA_OFF)) $DATA_OFF $((filesz - DATA_OFF)) 0 0 8 0           # .data
SH 63   8  3 $((BASE + filesz)) $filesz $BSS_TOTAL 0 0 8 0                          # .bss
printf -v hexout '\\x%02x' "${ELF[@]}"
printf '%b' "$hexout" > "$OUT"
chmod +x "$OUT"
echo "nla64so: code=$CODE_END data@$DATA_OFF bss=$BSS_TOTAL -> $OUT"
{ for n in "${!LABELS[@]}"; do printf '%s %x\n' "$n" "${LABELS[$n]}"; done; } | sort -k2 > /tmp/lblmap.txt
