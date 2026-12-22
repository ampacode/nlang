# gen_vm.ps1 — пишет nbyte.exe: интерпретатор .nlb байткода.
# Машинный код напрямую, без ассемблера: только байты.
# Запуск:  powershell -File gen_vm.ps1
param([string]$Out = "nbyte.exe")

. $PSScriptRoot\x64.ps1

# ================= PE константы =================
$IMG     = 0x400000   # image base (фиксированный — abs-адреса в таблицах честные)
$TEXT    = 0x1000     # RVA секции кода
$IDAT    = 0x3000     # RVA секции импортов — строго вплотную к .text
                      # (секции обязаны быть континуальными по страницам)
$HDRSZ   = 0x200
$FILEAL  = 0x200
$SECTAL  = 0x1000

# ================= импорты (kernel32 + ws2_32) =================
$IMPORT_NAMES = @(
  'GetCommandLineA','CreateFileA','GetFileSize','ReadFile','CloseHandle',
  'GetProcessHeap','HeapAlloc','GetStdHandle','WriteFile','ExitProcess'
)
# ws2_32.dll — сокеты; sys 6-9/14/15 совместимы с aarch64-ВМ по ABI
$WS_NAMES = @(
  'WSAStartup','socket','connect','bind','listen','accept',
  'send','recv','closesocket','setsockopt','WSAGetLastError'
)
# IAT: kernel32 (n1+1 слот) | ws2_32 (n2+1 слот)
$IATRVA = @{}
for($i=0;$i -lt $IMPORT_NAMES.Count;$i++){ $IATRVA[$IMPORT_NAMES[$i]] = $IDAT + 8*$i }
for($i=0;$i -lt $WS_NAMES.Count;$i++){
    $IATRVA[$WS_NAMES[$i]] = $IDAT + 8*($IMPORT_NAMES.Count + 1) + 8*$i }

# вызов импорта: call qword [rip + disp32]
function Call-Api { param([string]$name)
    U8 0xFF,0x15
    $disp = $IATRVA[$name] - ($TEXT + (Pos) + 4)
    I32 $disp }

# рамка вызова WinAPI: выравнивает rsp под 16 независимо от глубины
# байткод-стека (call кладёт qword на rsp и ломает выравнивание).
#   push rbp; mov rbp,rsp; and rsp,-16; sub rsp,N
#   ... call ...
#   mov rsp,rbp; pop rbp
function Api-Begin { param([int]$extra = 0x40)
    Push-R64 $RBP; Mov-Rr64 $RBP $RSP; And-Ri64 $RSP -16; Sub-Ri64 $RSP $extra }
function Api-End { Mov-Rr64 $RSP $RBP; Pop-R64 $RBP }

# winsock-утилиты: bswap (htons/htonl руками) и sign-extend eax->rax
# (ws2-функции возвращают int в eax — старшие биты rax мусор)
function Bswap-R32 { param([int]$r) if($r -ge 8){ REX -b 1 }; U8 0x0F,(0xC8 + ($r -band 7)) }
function Movsxd-Rr { param([int]$d,[int]$s)
    REX -w 1 -r ($d -shr 3) -b ($s -shr 3); U8 0x63; MODRM 3 ($d -band 7) ($s -band 7) }

# ============================================================
#  _start — вход процесса (offset 0)
# ============================================================
L "_start"
    And-Ri64 $RSP -16                     # rsp ≡ 0 навсегда дальше
    Api-Begin 0x40; Call-Api 'GetCommandLineA'; Api-End
    # rax = cmdline. пропуск argv0 -> копия argv1 в pathbuf
    L "a_sp1"   # пропуск ведущих пробелов
        Movzx-Rm8 $RDX $RAX 0
        Cmp-Ri64 $RDX 0x20
        Jcc-S $CC_NE "a_q"
        Inc-R64 $RAX; Jmp-Rel "a_sp1"
    L "a_q"
        Cmp-Ri64 $RDX 0x22                 # '"'
        Jcc-S $CC_NE "a_unq"
        Inc-R64 $RAX
    L "a_qscan"                            # внутри кавычек до '"'
        Movzx-Rm8 $RDX $RAX 0
        Cmp-Ri64 $RDX 0;    Jcc-Rel $CC_E "fail1"
        Cmp-Ri64 $RDX 0x22; Jcc-S $CC_E "a_qdone"
        Inc-R64 $RAX; Jmp-Rel "a_qscan"
    L "a_qdone"
        Inc-R64 $RAX; Jmp-Rel "a_sp2"
    L "a_unq"                              # до пробела или NUL
    L "a_uscan"
        Movzx-Rm8 $RDX $RAX 0
        Cmp-Ri64 $RDX 0;    Jcc-Rel $CC_E "fail1"
        Cmp-Ri64 $RDX 0x20; Jcc-S $CC_E "a_sp2"
        Inc-R64 $RAX; Jmp-Rel "a_uscan"
    L "a_sp2"                              # пробелы перед argv1
        Movzx-Rm8 $RDX $RAX 0
        Cmp-Ri64 $RDX 0x20
        Jcc-S $CC_NE "a_tok2"
        Inc-R64 $RAX; Jmp-Rel "a_sp2"
    L "a_tok2"
        Cmp-Ri64 $RDX 0; Jcc-Rel $CC_E "fail1"
        Lea-Rip $RCX; Rip32 "pathbuf"
    L "a_cpy"                              # копия до ' '/'"'/NUL
        Movzx-Rm8 $RDX $RAX 0
        Cmp-Ri64 $RDX 0;    Jcc-S $CC_E "a_cpyd"
        Cmp-Ri64 $RDX 0x20; Jcc-S $CC_E "a_cpyd"
        Cmp-Ri64 $RDX 0x22; Jcc-S $CC_E "a_cpyd"
        Mov-Mr8 $RCX 0 $RDX
        Inc-R64 $RAX; Inc-R64 $RCX; Jmp-Rel "a_cpy"
    L "a_cpyd"
        Mov-Mi8 $RCX 0 0

    # CreateFileA(pathbuf, GENERIC_READ, SHARE_READ, 0, OPEN_EXISTING, NORMAL, 0)
    Lea-Rip $RCX; Rip32 "pathbuf"
    Mov-Ri64 $RDX 0x80000000
    Mov-Ri32 $R8 1
    Xor-Rr32 $R9 $R9
    Api-Begin 0x40
        Mov-Mr64Imm $RSP 0x20 3            # OPEN_EXISTING
        Mov-Mr64Imm $RSP 0x28 0x80         # FILE_ATTRIBUTE_NORMAL
        Mov-Mr64Imm $RSP 0x30 0            # hTemplateFile
        Call-Api 'CreateFileA'
    Api-End
    Cmp-Ri64 $RAX -1; Jcc-Rel $CC_E "fail2"
    Mov-Rr64 $R14 $RAX                     # r14 = hFile

    # GetFileSize(h, 0)
    Mov-Rr64 $RCX $RAX; Xor-Rr32 $RDX $RDX
    Api-Begin 0x40; Call-Api 'GetFileSize'; Api-End
    Mov-Rr64 $R12 $RAX                     # r12 = размер файла

    # buf = HeapAlloc(GetProcessHeap(), 0, size+16)
    Api-Begin 0x40; Call-Api 'GetProcessHeap'; Api-End
    Mov-Rr64 $RCX $RAX; Xor-Rr32 $RDX $RDX
    Mov-Rr64 $R8 $R12; Add-Ri64 $R8 16
    Api-Begin 0x40; Call-Api 'HeapAlloc'; Api-End
    Mov-Rr64 $R15 $RAX                     # r15 = buf

    # ReadFile(h, buf, size, &g_w, 0)
    Mov-Rr64 $RCX $R14; Mov-Rr64 $RDX $R15; Mov-Rr64 $R8 $R12
    Lea-Rip $R9; Rip32 "g_w"
    Api-Begin 0x40
        Mov-Mr64Imm $RSP 0x20 0
        Call-Api 'ReadFile'
    Api-End
    Mov-Rr64 $RCX $R14
    Api-Begin 0x40; Call-Api 'CloseHandle'; Api-End

    # ============ hex-декодер: текст -> байты на месте ============
    # файл .nb — текст: каждый байт = два hex-символа,
    # пробельные символы игнорируются, ';' = комментарий до конца строки.
    # r10 = src, r11 = dst, r12 = конец src. r15 = buf.
    Mov-Rr64 $R10 $R15
    Add-Rr64 $R12 $R15                         # r12 = buf + filesize
    Mov-Rr64 $R11 $R15

    # hexval: rdx=символ -> rdx=значение (0..15), иначе fail5
    function Emit-Hexval { param([string]$s)
        Cmp-Ri64 $RDX 0x30
        Jcc-Rel $CC_B "fail5"
        Cmp-Ri64 $RDX 0x39
        Jcc-Rel 6 "hv_dig$s"                   # <= '9'
        Or-Ri64 $RDX 0x20                      # в нижний регистр
        Cmp-Ri64 $RDX 0x61
        Jcc-Rel $CC_B "fail5"
        Cmp-Ri64 $RDX 0x66
        Jcc-Rel $CC_A "fail5"
        Sub-Ri64 $RDX 0x57                     # 'a'->10
        Jmp-Rel "hv_ok$s"
        L "hv_dig$s"; Sub-Ri64 $RDX 0x30
        L "hv_ok$s" }

    L "dc_n1"                                  # старший нибл
        Cmp-Rr64 $R10 $R12
        Jcc-Rel $CC_AE "dc_done"
        Movzx-Rm8 $RDX $R10 0
        Inc-R64 $R10
        Cmp-Ri64 $RDX 0x20
        Jcc-Rel 6 "dc_n1"                      # <= пробел — скип
        Cmp-Ri64 $RDX 0x3B                       # ';'
        Jcc-Rel $CC_E "dc_com1"
        Emit-Hexval "1"
        Mov-Rr64 $R8 $RDX
    L "dc_n2"                                  # младший нибл
        Cmp-Rr64 $R10 $R12
        Jcc-Rel $CC_AE "dc_done"
        Movzx-Rm8 $RDX $R10 0
        Inc-R64 $R10
        Cmp-Ri64 $RDX 0x20
        Jcc-Rel 6 "dc_n2"
        Cmp-Ri64 $RDX 0x3B
        Jcc-Rel $CC_E "dc_com2"
        Emit-Hexval "2"
        Shl-Ri64 $R8 4
        Or-Rr64 $R8 $RDX
        Mov-Mr8 $R11 0 $R8
        Inc-R64 $R11
        Jmp-Rel "dc_n1"
    L "dc_com1"                                # комментарий до \n
        Cmp-Rr64 $R10 $R12
        Jcc-Rel $CC_AE "dc_done"
        Movzx-Rm8 $RDX $R10 0
        Inc-R64 $R10
        Cmp-Ri64 $RDX 0x0A
        Jcc-Rel $CC_NE "dc_com1"
        Jmp-Rel "dc_n1"
    L "dc_com2"
        Cmp-Rr64 $R10 $R12
        Jcc-Rel $CC_AE "dc_done"
        Movzx-Rm8 $RDX $R10 0
        Inc-R64 $R10
        Cmp-Ri64 $RDX 0x0A
        Jcc-Rel $CC_NE "dc_com2"
        Jmp-Rel "dc_n2"
    L "dc_done"
    # r11 - r15 = размер декодированных байт (нам нужен только заголовок)

    # магия 'N','B',0x01,0x00
    Cmp-Mi32 $R15 0 0x0001424E
    Jcc-Rel $CC_NE "fail3"

    Mov-Rr64 $R13 $R15; Add-Ri64 $R13 12        # r13 = code base (buf+12)
    Mov-Rm32 $RAX $R15 4                        # rax = code_size
    Mov-Rr64 $R15 $R13                          # r15 = code base + code_size
    Add-Rr64 $R15 $RAX                          #        = data base

    # стек VM: 1MB — компиляторы на больших исходниках переполняли 64KB
    Api-Begin 0x40; Call-Api 'GetProcessHeap'; Api-End
    Mov-Rr64 $RCX $RAX; Xor-Rr32 $RDX $RDX; Mov-Ri64 $R8 0x100000
    Api-Begin 0x40; Call-Api 'HeapAlloc'; Api-End
    Mov-Rr64 $RDI $RAX; Add-Ri64 $RDI 0x100000   # rdi = вершина стека

    # stdout
    Mov-Ri32 $RCX -11
    Api-Begin 0x40; Call-Api 'GetStdHandle'; Api-End
    Mov-Mr64Rip $RAX; Rip32 "g_stdout"

    Lea-Rip $RBX; Rip32 "dispatch"              # rbx = таблица
    Mov-Rr64 $RSI $R13                          # ip = code
    Jmp-Rel "vm_loop"

# ============================================================
#  выходы с кодом ошибки
# ============================================================
L "fail1"; Mov-Ri32 $RCX 1; Jmp-Rel "api_exit"
L "fail2"; Mov-Ri32 $RCX 2; Jmp-Rel "api_exit"
L "fail3"; Mov-Ri32 $RCX 3; Jmp-Rel "api_exit"
L "op_bad"; Mov-Ri32 $RCX 4; Jmp-Rel "api_exit"
L "fail5"; Mov-Ri32 $RCX 5; Jmp-Rel "api_exit"
L "fail6"; Mov-Ri32 $RCX 6; Jmp-Rel "api_exit"

# ============================================================
#  цикл диспетчеризации
# ============================================================
L "vm_loop"
    Movzx-Rm8 $RAX $RSI 0                      # op = [ip]
    Inc-R64 $RSI
    Jmp-Mem $RBX $RAX 3                        # jmp [rbx + rax*8]

# ============================================================
#  обработчики опкодов — каждый кончается Jmp-Rel "vm_loop"
# ============================================================

# -- 0x00 halt --
L "op_halt"
    Xor-Rr32 $RCX $RCX
    Jmp-Rel "api_exit"

# -- 0x01 pushi imm64 --
L "op_pushi"
    Mov-Rm64 $RAX $RSI 0
    Add-Ri64 $RSI 8
    Sub-Ri64 $RDI 8; Mov-Mr64 $RDI 0 $RAX
    Jmp-Rel "vm_loop"

# -- 0x02 pushb imm8 --
L "op_pushb"
    Movsx-Rm8 $RAX $RSI 0
    Inc-R64 $RSI
    Sub-Ri64 $RDI 8; Mov-Mr64 $RDI 0 $RAX
    Jmp-Rel "vm_loop"

# -- 0x03 pushd u32 -> data base + off --
L "op_pushd"
    Mov-Rm32 $RAX $RSI 0
    Add-Ri64 $RSI 4
    Add-Rr64 $RAX $R15
    Sub-Ri64 $RDI 8; Mov-Mr64 $RDI 0 $RAX
    Jmp-Rel "vm_loop"

# -- 0x04 pop --
L "op_pop"; Add-Ri64 $RDI 8; Jmp-Rel "vm_loop"

# -- 0x05 dup --
L "op_dup"
    Mov-Rm64 $RAX $RDI 0
    Sub-Ri64 $RDI 8; Mov-Mr64 $RDI 0 $RAX
    Jmp-Rel "vm_loop"

# -- 0x06 swap --
L "op_swap"
    Mov-Rm64 $RAX $RDI 0
    Mov-Rm64 $RCX $RDI 8
    Mov-Mr64 $RDI 0 $RCX
    Mov-Mr64 $RDI 8 $RAX
    Jmp-Rel "vm_loop"

# -- 0x07 over --
L "op_over"
    Mov-Rm64 $RAX $RDI 8
    Sub-Ri64 $RDI 8; Mov-Mr64 $RDI 0 $RAX
    Jmp-Rel "vm_loop"

# -- бинарные: b=[rdi], a=[rdi+8] -> push (a op b) --
# -- 0x10 add --
L "op_add"
    Mov-Rm64 $RDX $RDI 0; Mov-Rm64 $RAX $RDI 8; Add-Ri64 $RDI 16
    Add-Rr64 $RAX $RDX
    Sub-Ri64 $RDI 8; Mov-Mr64 $RDI 0 $RAX
    Jmp-Rel "vm_loop"
# -- 0x11 sub --
L "op_sub"
    Mov-Rm64 $RDX $RDI 0; Mov-Rm64 $RAX $RDI 8; Add-Ri64 $RDI 16
    Sub-Rr64 $RAX $RDX
    Sub-Ri64 $RDI 8; Mov-Mr64 $RDI 0 $RAX
    Jmp-Rel "vm_loop"
# -- 0x12 mul --
L "op_mul"
    Mov-Rm64 $RDX $RDI 0; Mov-Rm64 $RAX $RDI 8; Add-Ri64 $RDI 16
    Imul-Rr64 $RAX $RDX
    Sub-Ri64 $RDI 8; Mov-Mr64 $RDI 0 $RAX
    Jmp-Rel "vm_loop"
# -- 0x13 div --
L "op_div"
    Mov-Rm64 $RDX $RDI 0; Mov-Rm64 $RAX $RDI 8; Add-Ri64 $RDI 16
    Mov-Rr64 $RCX $RDX                          # делитель в rcx
    Cqo; Idiv-R64 $RCX                          # rax = частное
    Sub-Ri64 $RDI 8; Mov-Mr64 $RDI 0 $RAX
    Jmp-Rel "vm_loop"
# -- 0x14 mod --
L "op_mod"
    Mov-Rm64 $RDX $RDI 0; Mov-Rm64 $RAX $RDI 8; Add-Ri64 $RDI 16
    Mov-Rr64 $RCX $RDX
    Cqo; Idiv-R64 $RCX                          # rdx = остаток
    Sub-Ri64 $RDI 8; Mov-Mr64 $RDI 0 $RDX
    Jmp-Rel "vm_loop"
# -- 0x15 neg --
L "op_neg"
    Mov-Rm64 $RAX $RDI 0; Neg-R64 $RAX; Mov-Mr64 $RDI 0 $RAX
    Jmp-Rel "vm_loop"
# -- 0x16 and --
L "op_and"
    Mov-Rm64 $RDX $RDI 0; Mov-Rm64 $RAX $RDI 8; Add-Ri64 $RDI 16
    And-Rr64 $RAX $RDX
    Sub-Ri64 $RDI 8; Mov-Mr64 $RDI 0 $RAX
    Jmp-Rel "vm_loop"
# -- 0x17 or --
L "op_or"
    Mov-Rm64 $RDX $RDI 0; Mov-Rm64 $RAX $RDI 8; Add-Ri64 $RDI 16
    Or-Rr64 $RAX $RDX
    Sub-Ri64 $RDI 8; Mov-Mr64 $RDI 0 $RAX
    Jmp-Rel "vm_loop"
# -- 0x18 xor --
L "op_xor"
    Mov-Rm64 $RDX $RDI 0; Mov-Rm64 $RAX $RDI 8; Add-Ri64 $RDI 16
    Xor-Rr64 $RAX $RDX
    Sub-Ri64 $RDI 8; Mov-Mr64 $RDI 0 $RAX
    Jmp-Rel "vm_loop"
# -- 0x19 not --
L "op_not"
    Mov-Rm64 $RAX $RDI 0; Not-R64 $RAX; Mov-Mr64 $RDI 0 $RAX
    Jmp-Rel "vm_loop"

# -- сравнения (a op b -> 0/1) --
function Emit-CmpOp { param([string]$name,[int]$cc)
    L $name
    Mov-Rm64 $RDX $RDI 0; Mov-Rm64 $RAX $RDI 8; Add-Ri64 $RDI 16
    Cmp-Rr64 $RAX $RDX
    Setcc $cc; Movzx-Rr8 $RAX $RAX
    Sub-Ri64 $RDI 8; Mov-Mr64 $RDI 0 $RAX
    Jmp-Rel "vm_loop" }
Emit-CmpOp "op_eq" $CC_E
Emit-CmpOp "op_ne" $CC_NE
Emit-CmpOp "op_lt" $CC_L
Emit-CmpOp "op_le" $CC_LE
Emit-CmpOp "op_gt" $CC_G
Emit-CmpOp "op_ge" $CC_GE

# -- 0x20 jmp rel32 --
L "op_jmp"
    Movsxd-Rm32 $RAX $RSI 0
    Add-Ri64 $RSI 4
    Add-Rr64 $RSI $RAX
    Jmp-Rel "vm_loop"
# -- 0x21 jz rel32 --
L "op_jz"
    Mov-Rm64 $RAX $RDI 0; Add-Ri64 $RDI 8
    Movsxd-Rm32 $RDX $RSI 0; Add-Ri64 $RSI 4
    Test-Rr64 $RAX $RAX
    Jcc-S $CC_NE "jz_no"
    Add-Rr64 $RSI $RDX
L "jz_no"; Jmp-Rel "vm_loop"
# -- 0x22 jnz rel32 --
L "op_jnz"
    Mov-Rm64 $RAX $RDI 0; Add-Ri64 $RDI 8
    Movsxd-Rm32 $RDX $RSI 0; Add-Ri64 $RSI 4
    Test-Rr64 $RAX $RAX
    Jcc-S $CC_E "jnz_no"
    Add-Rr64 $RSI $RDX
L "jnz_no"; Jmp-Rel "vm_loop"
# -- 0x23 call rel32 --
L "op_call"
    Movsxd-Rm32 $RDX $RSI 0
    Add-Ri64 $RSI 4
    Push-R64 $RSI
    Add-Rr64 $RSI $RDX
    Jmp-Rel "vm_loop"
# -- 0x24 ret --
L "op_ret"; Pop-R64 $RSI; Jmp-Rel "vm_loop"

# -- 0x28 ld8 --
L "op_ld8"
    Mov-Rm64 $RAX $RDI 0
    Movzx-Rm8 $RCX $RAX 0
    Mov-Mr64 $RDI 0 $RCX
    Jmp-Rel "vm_loop"
# -- 0x29 ld64 --
L "op_ld64"
    Mov-Rm64 $RAX $RDI 0
    Mov-Rm64 $RCX $RAX 0
    Mov-Mr64 $RDI 0 $RCX
    Jmp-Rel "vm_loop"
# -- 0x2A st8 --  стек: val addr
L "op_st8"
    Mov-Rm64 $RAX $RDI 0        # addr
    Mov-Rm64 $RDX $RDI 8        # val
    Mov-Mr8 $RAX 0 $RDX
    Add-Ri64 $RDI 16
    Jmp-Rel "vm_loop"
# -- 0x2B st64 --
L "op_st64"
    Mov-Rm64 $RAX $RDI 0
    Mov-Rm64 $RDX $RDI 8
    Mov-Mr64 $RAX 0 $RDX
    Add-Ri64 $RDI 16
    Jmp-Rel "vm_loop"
# -- 0x2C ld32 --
L "op_ld32"
    Mov-Rm64 $RAX $RDI 0
    Mov-Rm32 $RCX $RAX 0
    Mov-Mr64 $RDI 0 $RCX
    Jmp-Rel "vm_loop"
# -- 0x2D st32 --  стек: val addr
L "op_st32"
    Mov-Rm64 $RAX $RDI 0
    Mov-Rm64 $RDX $RDI 8
    U8 0x89,0x10                                   # mov [rax],edx
    Add-Ri64 $RDI 16
    Jmp-Rel "vm_loop"
# -- 0x2E ld16 --
L "op_ld16"
    Mov-Rm64 $RAX $RDI 0
    U8 0x0F,0xB7,0x08                              # movzx ecx,word [rax]
    Mov-Mr64 $RDI 0 $RCX
    Jmp-Rel "vm_loop"
# -- 0x2F st16 --  стек: val addr
L "op_st16"
    Mov-Rm64 $RAX $RDI 0
    Mov-Rm64 $RDX $RDI 8
    U8 0x66,0x89,0x10                              # mov [rax],dx
    Add-Ri64 $RDI 16
    Jmp-Rel "vm_loop"

# -- 0x31 shl --  a b -> a<<b
L "op_shl"
    Mov-Rm64 $RCX $RDI 0; Mov-Rm64 $RAX $RDI 8; Add-Ri64 $RDI 16
    Shl-Rc64 $RAX
    Sub-Ri64 $RDI 8; Mov-Mr64 $RDI 0 $RAX
    Jmp-Rel "vm_loop"
# -- 0x32 shr --
L "op_shr"
    Mov-Rm64 $RCX $RDI 0; Mov-Rm64 $RAX $RDI 8; Add-Ri64 $RDI 16
    Shr-Rc64 $RAX
    Sub-Ri64 $RDI 8; Mov-Mr64 $RDI 0 $RAX
    Jmp-Rel "vm_loop"

# -- 0x33 enter imm32(bytes) -- frame: push r13; r13=sp; sp -= imm
L "op_enter"
    Movsxd-Rm32 $RDX $RSI 0
    Add-Ri64 $RSI 4
    Push-R64 $R13
    Mov-Rr64 $R13 $RDI
    Sub-Rr64 $RDI $RDX
    Jmp-Rel "vm_loop"
# -- 0x34 ldf imm32 -- push [r13+imm]
L "op_ldf"
    Movsxd-Rm32 $RDX $RSI 0
    Add-Ri64 $RSI 4
    U8 0x49,0x8B,0x44,0x15,0x00                # mov rax,[r13+rdx]
    Sub-Ri64 $RDI 8
    Mov-Mr64 $RDI 0 $RAX
    Jmp-Rel "vm_loop"
# -- 0x35 stf imm32 -- [r13+imm] = pop
L "op_stf"
    Movsxd-Rm32 $RDX $RSI 0
    Add-Ri64 $RSI 4
    Mov-Rm64 $RAX $RDI 0
    Add-Ri64 $RDI 8
    U8 0x49,0x89,0x44,0x15,0x00                # mov [r13+rdx],rax
    Jmp-Rel "vm_loop"
# -- 0x36 leave imm32 -- rdi = r13+imm; pop r13
L "op_leave"
    Movsxd-Rm32 $RDX $RSI 0
    Add-Ri64 $RSI 4
    Mov-Rr64 $RDI $R13
    Add-Rr64 $RDI $RDX
    Pop-R64 $R13
    Jmp-Rel "vm_loop"
# -- 0x37 lea imm32 -- push r13+imm (адрес слота кадра)
L "op_lea"
    Movsxd-Rm32 $RDX $RSI 0
    Add-Ri64 $RSI 4
    U8 0x49,0x8D,0x44,0x15,0x00                    # lea rax,[r13+rdx]
    Sub-Ri64 $RDI 8
    Mov-Mr64 $RDI 0 $RAX
    Jmp-Rel "vm_loop"

# -- 0x38 pusha u32 -- адрес кода (на хосте — сырой off)
L "op_pusha"
    Movsxd-Rm32 $RAX $RSI 0
    Add-Ri64 $RSI 4
    Sub-Ri64 $RDI 8
    Mov-Mr64 $RDI 0 $RAX
    Jmp-Rel "vm_loop"

# -- 0x50-0x5B fp: f64-биты в qword-слотах, SSE2 (scalar double) --
# бинарные: b=[rdi] a=[rdi+8] -> push(a fop b)
function Emit-Fop { param([string]$name,[int]$sop)
    L $name
    Mov-Rm64 $RAX $RDI 8; Mov-Rm64 $RDX $RDI 0
    Movq-XmmR 0 $RAX; Movq-XmmR 1 $RDX
    Sd2 $sop 0 1
    Movq-RXmm $RAX 0
    Add-Ri64 $RDI 8; Mov-Mr64 $RDI 0 $RAX
    Jmp-Rel "vm_loop" }
Emit-Fop "op_fadd" 0x58
Emit-Fop "op_fsub" 0x5C
Emit-Fop "op_fmul" 0x59
Emit-Fop "op_fdiv" 0x5E

# сравнения: ucomisd a,b -> ZF PF CF (unordered: все три). 0/1 на стек.
# mode 0: setcc(al) AND setnp(cl);  mode 1: setcc(al) OR setp(cl)
function Emit-Fcmp { param([string]$name,[int]$cc,[int]$mode)
    L $name
    Mov-Rm64 $RAX $RDI 8; Mov-Rm64 $RDX $RDI 0
    Movq-XmmR 0 $RAX; Movq-XmmR 1 $RDX
    Ucomisd 0 1
    U8 0x0F,(0x90 + $cc); MODRM 3 0 0                    # setcc al
    U8 0x0F,0x9B; MODRM 3 0 1                            # setnp cl
    if($mode -eq 0){ U8 0x20,0xC8 } else { U8 0x08,0xC8 }  # and/or al,cl
    Movzx-Rr8 $RAX $RAX
    Add-Ri64 $RDI 8; Mov-Mr64 $RDI 0 $RAX
    Jmp-Rel "vm_loop" }
Emit-Fcmp "op_feq" $CC_E  0        # ZF && !PF
Emit-Fcmp "op_fne" $CC_NE 1        # !ZF || PF
Emit-Fcmp "op_flt" $CC_B  0        # CF && !PF
Emit-Fcmp "op_fle" 6 0             # BE && !PF
Emit-Fcmp "op_fgt" 7 0             # A  && !PF
Emit-Fcmp "op_fge" 3 0             # AE && !PF

# -- 0x5A i2f: [i64] -> [f64 bits] --
L "op_i2f"
    Mov-Rm64 $RAX $RDI 0
    Cvtsi2sd 0 $RAX
    Movq-RXmm $RAX 0
    Mov-Mr64 $RDI 0 $RAX
    Jmp-Rel "vm_loop"
# -- 0x5B f2i: [f64 bits] -> [i64] (truncate) --
L "op_f2i"
    Mov-Rm64 $RAX $RDI 0
    Movq-XmmR 0 $RAX
    Cvttsd2si $RAX 0
    Mov-Mr64 $RDI 0 $RAX
    Jmp-Rel "vm_loop"

# -- 0x40-0x4A hw-опкоды: outb outd inb ind cli sti hlt lidt lgdt int iret --
# на хосте привилегированные инструкции недоступны — ловушка с кодом 10;
# бэкенд без ОС развернёт их в реальные инструкции
L "op_hw"; Mov-Ri32 $RCX 10; Jmp-Rel "api_exit"

# -- 0x30 sys u8 --
L "op_sys"
    Movzx-Rm8 $RAX $RSI 0
    Inc-R64 $RSI
    Lea-Rip $RDX; Rip32 "sys_tab"
    Mov-Rm64Idx $RDX $RDX $RAX 3                # rdx = sys_tab[rax]
    Jmp-Reg $RDX

# ============================================================
#  host API
# ============================================================

# sys 0: exit(code)
L "sys_exit"
    Mov-Rm64 $RCX $RDI 0                        # код с вершины стека
# api_exit: голый выход, ecx уже готов (halt, fail*)
L "api_exit"
    Api-Begin 0x40; Call-Api 'ExitProcess'; Api-End
    Ret

# sys 1: print(ptr len)
L "api_print"
    Mov-Rm64 $RDX $RDI 8                        # ptr
    Mov-Rm64 $R8  $RDI 0                        # len
    Mov-Rm64Rip $RCX; Rip32 "g_stdout"
    Lea-Rip $R9; Rip32 "g_w"
    Api-Begin 0x40
        Mov-Mr64Imm $RSP 0x20 0
        Call-Api 'WriteFile'
    Api-End
    Add-Ri64 $RDI 16
    Jmp-Rel "vm_loop"

# sys 2: pint(val) — знаковое число в stdout
L "api_pint"
    Mov-Rm64 $RAX $RDI 0; Add-Ri64 $RDI 8
    Xor-Rr32 $R8 $R8
    Test-Rr64 $RAX $RAX
    Jcc-S 9 "pn_pos"                            # jns
    Neg-R64 $RAX; Mov-Ri32 $R8 1
L "pn_pos"
    Lea-Rip $RCX; Rip32 "itobuf_end"            # пишем с конца
    Mov-Ri64 $R10 10
L "pn_loop"
    Xor-Rr32 $RDX $RDX
    Div-R64 $R10                                # rax=q rdx=rem
    Add-Ri64 $RDX 48
    Dec-R64 $RCX
    Mov-Mr8 $RCX 0 $RDX
    Test-Rr64 $RAX $RAX
    Jcc-S $CC_NE "pn_loop"
    Test-Rr64 $R8 $R8
    Jcc-S $CC_E "pn_nosign"
    Dec-R64 $RCX
    Mov-Mi8 $RCX 0 45                           # '-'
L "pn_nosign"
    Lea-Rip $R8; Rip32 "itobuf_end"
    Sub-Rr64 $R8 $RCX                           # len = end - ptr
    Mov-Rr64 $RDX $RCX
    Mov-Rm64Rip $RCX; Rip32 "g_stdout"
    Lea-Rip $R9; Rip32 "g_w"
    Api-Begin 0x40
        Mov-Mr64Imm $RSP 0x20 0
        Call-Api 'WriteFile'
    Api-End
    Jmp-Rel "vm_loop"

# sys 3: alloc(size) -> ptr
L "api_alloc"
    Mov-Rm64 $R12 $RDI 0; Add-Ri64 $RDI 8       # r12 = size (переживёт API)
    Api-Begin 0x40; Call-Api 'GetProcessHeap'; Api-End
    Mov-Rr64 $RCX $RAX; Xor-Rr32 $RDX $RDX; Mov-Rr64 $R8 $R12
    Api-Begin 0x40; Call-Api 'HeapAlloc'; Api-End
    Sub-Ri64 $RDI 8; Mov-Mr64 $RDI 0 $RAX
    Jmp-Rel "vm_loop"

# sys 4: fwrite(path, ptr, len) — создать/перезаписать файл
L "api_fwrite"
    Mov-Rm64 $R14 $RDI 8                        # ptr
    Mov-Rm64 $R12 $RDI 0                        # len
    Mov-Rm64 $RCX $RDI 16                       # path
    Mov-Ri64 $RDX 0x40000000                    # GENERIC_WRITE
    Xor-Rr32 $R8 $R8; Xor-Rr32 $R9 $R9
    Api-Begin 0x40
        Mov-Mr64Imm $RSP 0x20 2                 # CREATE_ALWAYS
        Mov-Mr64Imm $RSP 0x28 0x80              # NORMAL
        Mov-Mr64Imm $RSP 0x30 0
        Call-Api 'CreateFileA'
    Api-End
    Cmp-Ri64 $RAX -1; Jcc-Rel $CC_E "fail6"
    Mov-Mr64Rip $RAX; Rip32 "g_fh"
    Mov-Rr64 $RCX $RAX; Mov-Rr64 $RDX $R14; Mov-Rr64 $R8 $R12
    Lea-Rip $R9; Rip32 "g_w"
    Api-Begin 0x40
        Mov-Mr64Imm $RSP 0x20 0
        Call-Api 'WriteFile'
    Api-End
    Mov-Rm64Rip $RCX; Rip32 "g_fh"
    Api-Begin 0x40; Call-Api 'CloseHandle'; Api-End
    Add-Ri64 $RDI 24
    Jmp-Rel "vm_loop"

# sys 5: fread(path) -> ptr size
L "api_fread"
    Mov-Rm64 $RCX $RDI 0                        # path
    Mov-Ri64 $RDX 0x80000000                    # GENERIC_READ
    Mov-Ri32 $R8 1; Xor-Rr32 $R9 $R9            # FILE_SHARE_READ
    Api-Begin 0x40
        Mov-Mr64Imm $RSP 0x20 3                 # OPEN_EXISTING
        Mov-Mr64Imm $RSP 0x28 0x80
        Mov-Mr64Imm $RSP 0x30 0
        Call-Api 'CreateFileA'
    Api-End
    Cmp-Ri64 $RAX -1; Jcc-Rel $CC_E "fr_fail"   # нет файла -> [0,0]
    Mov-Mr64Rip $RAX; Rip32 "g_fh"
    Mov-Rr64 $RCX $RAX; Xor-Rr32 $RDX $RDX
    Api-Begin 0x40; Call-Api 'GetFileSize'; Api-End
    Mov-Rr64 $R12 $RAX                          # r12 = size
    Api-Begin 0x40; Call-Api 'GetProcessHeap'; Api-End
    Mov-Rr64 $RCX $RAX; Xor-Rr32 $RDX $RDX
    Mov-Rr64 $R8 $R12; Add-Ri64 $R8 16
    Api-Begin 0x40; Call-Api 'HeapAlloc'; Api-End
    Mov-Rr64 $R14 $RAX                          # r14 = buf
    Mov-Rm64Rip $RCX; Rip32 "g_fh"
    Mov-Rr64 $RDX $R14; Mov-Rr64 $R8 $R12
    Lea-Rip $R9; Rip32 "g_w"
    Api-Begin 0x40
        Mov-Mr64Imm $RSP 0x20 0
        Call-Api 'ReadFile'
    Api-End
    Mov-Rm64Rip $RCX; Rip32 "g_fh"
    Api-Begin 0x40; Call-Api 'CloseHandle'; Api-End
    Sub-Ri64 $RDI 8                             # [path] -> [ptr, size]
    Mov-Mr64 $RDI 8 $R14
    Mov-Mr64 $RDI 0 $R12
    Jmp-Rel "vm_loop"
L "fr_fail"                                    # fread: файла нет -> [0,0]
    Sub-Ri64 $RDI 8
    Xor-Rr32 $RAX $RAX
    Mov-Mr64 $RDI 8 $RAX
    Mov-Mr64 $RDI 0 $RAX
    Jmp-Rel "vm_loop"

# ============================================================
#  winsock (ws2_32) — sys 6-9, 14, 15. Гостевой ABI как у aarch64-ВМ:
#  args на стеке [rdi+N], отрицательный результат = -WSAGetLastError.
#  Константы Windows: SOL_SOCKET=0xFFFF, SO_REUSEADDR=4,
#  SO_RCVTIMEO=0x1006 (DWORD ms).
# ============================================================

# lazy WSAStartup: g_wsainit 0=нет,1=ok,-1=не встал (socket-вызовы упадут сами)
L "ws_init"
    Mov-Rm64Rip $RAX; Rip32 "g_wsainit"
    Test-Rr64 $RAX $RAX
    Jcc-S $CC_NE "ws_done"
    Mov-Ri64 $RCX 0x202                         # MAKEWORD(2,2)
    Lea-Rip $RDX; Rip32 "g_wsadata"
    Api-Begin 0x40; Call-Api 'WSAStartup'; Api-End
    Test-Rr64 $RAX $RAX
    Jcc-S $CC_E "ws_ok"
    Mov-Ri64 $RAX -1
    Jmp-Rel "ws_flag"
L "ws_ok"
    Mov-Ri64 $RAX 1
L "ws_flag"
    Mov-Mr64Rip $RAX; Rip32 "g_wsainit"
L "ws_done"
    Ret

# rax = -WSAGetLastError()
L "ws_err"
    Api-Begin 0x40; Call-Api 'WSAGetLastError'; Api-End
    Neg-R64 $RAX
    Ret

# sys 6: nsocket(proto,ipBE,port) -> fd | -wsaerr
L "api_nsocket"
    Call-Rel "ws_init"
    # sockaddr_in в wsa_addr: family=2, port htons, addr bswap
    Lea-Rip $R14; Rip32 "wsa_addr"
    Mov-Mr64Imm $R14 0 0
    Mov-Mr64Imm $R14 8 0
    Mov-Mi8 $R14 0 2                            # sin_family = AF_INET
    Mov-Rm64 $RAX $RDI 0                        # port
    Bswap-R32 $RAX
    Shr-Ri64 $RAX 16                            # ax = htons(port)
    Mov-Mr8 $R14 2 $RAX
    Shr-Ri64 $RAX 8
    Mov-Mr8 $R14 3 $RAX
    Mov-Rm64 $RAX $RDI 8                        # ip a.b.c.d
    Bswap-R32 $RAX                              # -> network byte order
    Mov-Mr8 $R14 4 $RAX
    Shr-Ri64 $RAX 8; Mov-Mr8 $R14 5 $RAX
    Shr-Ri64 $RAX 8; Mov-Mr8 $R14 6 $RAX
    Shr-Ri64 $RAX 8; Mov-Mr8 $R14 7 $RAX
    # socket(AF_INET, type=proto, 0); proto 1=tcp/2=udp совпадает
    Mov-Ri32 $RCX 2
    Mov-Rm64 $RDX $RDI 16
    Xor-Rr32 $R8 $R8
    Api-Begin 0x40; Call-Api 'socket'; Api-End
    Cmp-Ri64 $RAX -1                            # INVALID_SOCKET = ~0
    Jcc-Rel $CC_E "ns_fail"
    Mov-Rr64 $R14 $RAX                          # r14 = fd
    Mov-Rr64 $RCX $RAX
    Lea-Rip $RDX; Rip32 "wsa_addr"
    Mov-Ri32 $R8 16
    Api-Begin 0x40; Call-Api 'connect'; Api-End
    Movsxd-Rr $RAX $RAX                         # SOCKET_ERROR = -1 (int)
    Cmp-Ri64 $RAX -1
    Jcc-Rel $CC_E "ns_conn_fail"
    # SO_RCVTIMEO 60000 ms — recv() на мёртвом сокете -> -err, не вечный вис
    # setsockopt(s, level, optname, optval, optlen): rcx,rdx,r8,r9,[rsp+0x20]
    Lea-Rip $R9; Rip32 "wsa_opt"
    Mov-Mr64Imm $R9 0 60000
    Mov-Rr64 $RCX $R14
    Mov-Ri64 $RDX 0xFFFF                        # SOL_SOCKET
    Mov-Ri32 $R8 0x1006                         # SO_RCVTIMEO
    Api-Begin 0x40
        Mov-Mr64Imm $RSP 0x20 4                 # optlen (5-й аргумент)
        Call-Api 'setsockopt'
    Api-End
    Add-Ri64 $RDI 16                            # [proto,ip,port] -> [fd]
    Mov-Mr64 $RDI 0 $R14
    Jmp-Rel "vm_loop"
L "ns_conn_fail"
    Mov-Rr64 $RCX $R14
    Api-Begin 0x40; Call-Api 'closesocket'; Api-End
L "ns_fail"
    Call-Rel "ws_err"
    Add-Ri64 $RDI 16
    Mov-Mr64 $RDI 0 $RAX
    Jmp-Rel "vm_loop"

# sys 7: nsend(fd,buf,len) -> sent | -wsaerr
L "api_nsend"
    Mov-Rm64 $RCX $RDI 16
    Mov-Rm64 $RDX $RDI 8
    Mov-Rm64 $R8 $RDI 0
    Xor-Rr32 $R9 $R9
    Api-Begin 0x40; Call-Api 'send'; Api-End
    Movsxd-Rr $RAX $RAX
    Cmp-Ri64 $RAX -1
    Jcc-S $CC_NE "nsend_ok"
    Call-Rel "ws_err"
L "nsend_ok"
    Add-Ri64 $RDI 16
    Mov-Mr64 $RDI 0 $RAX
    Jmp-Rel "vm_loop"

# sys 8: nrecv(fd,buf,max) -> got | -wsaerr (0 = закрыто)
L "api_nrecv"
    Mov-Rm64 $RCX $RDI 16
    Mov-Rm64 $RDX $RDI 8
    Mov-Rm64 $R8 $RDI 0
    Xor-Rr32 $R9 $R9
    Api-Begin 0x40; Call-Api 'recv'; Api-End
    Movsxd-Rr $RAX $RAX
    Cmp-Ri64 $RAX -1
    Jcc-S $CC_NE "nrecv_ok"
    Call-Rel "ws_err"
L "nrecv_ok"
    Add-Ri64 $RDI 16
    Mov-Mr64 $RDI 0 $RAX
    Jmp-Rel "vm_loop"

# sys 9: nclose(fd) -> 0
L "api_nclose"
    Mov-Rm64 $RCX $RDI 0
    Api-Begin 0x40; Call-Api 'closesocket'; Api-End
    Xor-Rr32 $RAX $RAX
    Mov-Mr64 $RDI 0 $RAX
    Jmp-Rel "vm_loop"

# sys 14: nlisten(port,backlog) -> fd | -wsaerr
#   socket+bind(0.0.0.0:port)+listen; SO_REUSEADDR как на linux-ВМ
L "api_nlisten"
    Call-Rel "ws_init"
    Lea-Rip $R14; Rip32 "wsa_addr"
    Mov-Mr64Imm $R14 0 0
    Mov-Mr64Imm $R14 8 0
    Mov-Mi8 $R14 0 2                            # AF_INET
    Mov-Rm64 $RAX $RDI 8                        # port
    Bswap-R32 $RAX
    Shr-Ri64 $RAX 16
    Mov-Mr8 $R14 2 $RAX
    Shr-Ri64 $RAX 8
    Mov-Mr8 $R14 3 $RAX                         # sin_addr = INADDR_ANY (0)
    Mov-Ri32 $RCX 2
    Mov-Ri32 $RDX 1                             # SOCK_STREAM
    Xor-Rr32 $R8 $R8
    Api-Begin 0x40; Call-Api 'socket'; Api-End
    Cmp-Ri64 $RAX -1
    Jcc-Rel $CC_E "nl_fail"
    Mov-Rr64 $R14 $RAX
    Lea-Rip $R9; Rip32 "wsa_opt"
    Mov-Mr64Imm $R9 0 1                         # optval = 1
    Mov-Rr64 $RCX $R14
    Mov-Ri64 $RDX 0xFFFF                        # SOL_SOCKET
    Mov-Ri32 $R8 4                              # SO_REUSEADDR
    Api-Begin 0x40
        Mov-Mr64Imm $RSP 0x20 4                 # optlen (5-й аргумент)
        Call-Api 'setsockopt'
    Api-End
    # bind(fd, wsa_addr, 16)
    Mov-Rr64 $RCX $R14
    Lea-Rip $RDX; Rip32 "wsa_addr"
    Mov-Ri32 $R8 16
    Api-Begin 0x40; Call-Api 'bind'; Api-End
    Movsxd-Rr $RAX $RAX
    Cmp-Ri64 $RAX -1
    Jcc-Rel $CC_E "nl_failfd"
    Mov-Rr64 $RCX $R14
    Mov-Rm64 $RDX $RDI 0                        # backlog
    Api-Begin 0x40; Call-Api 'listen'; Api-End
    Movsxd-Rr $RAX $RAX
    Cmp-Ri64 $RAX -1
    Jcc-Rel $CC_E "nl_failfd"
    Add-Ri64 $RDI 8                             # [port,backlog] -> [fd]
    Mov-Mr64 $RDI 0 $R14
    Jmp-Rel "vm_loop"
L "nl_failfd"
    Mov-Rr64 $RCX $R14
    Api-Begin 0x40; Call-Api 'closesocket'; Api-End
L "nl_fail"
    Call-Rel "ws_err"
    Add-Ri64 $RDI 8
    Mov-Mr64 $RDI 0 $RAX
    Jmp-Rel "vm_loop"

# sys 15: naccept(listenfd) -> connfd | -wsaerr
L "api_naccept"
    Mov-Rm64 $RCX $RDI 0
    Xor-Rr32 $RDX $RDX                          # addr=NULL
    Xor-Rr32 $R8 $R8                            # addrlen=NULL
    Api-Begin 0x40; Call-Api 'accept'; Api-End
    Cmp-Ri64 $RAX -1                            # INVALID_SOCKET
    Jcc-Rel $CC_E "na_fail"
    Mov-Rr64 $R14 $RAX
    Lea-Rip $R9; Rip32 "wsa_opt"
    Mov-Mr64Imm $R9 0 60000                     # RCVTIMEO 60s как на linux
    Mov-Rr64 $RCX $R14
    Mov-Ri64 $RDX 0xFFFF                        # SOL_SOCKET
    Mov-Ri32 $R8 0x1006                         # SO_RCVTIMEO
    Api-Begin 0x40
        Mov-Mr64Imm $RSP 0x20 4                 # optlen
        Call-Api 'setsockopt'
    Api-End
    Mov-Mr64 $RDI 0 $R14
    Jmp-Rel "vm_loop"
L "na_fail"
    Call-Rel "ws_err"
    Mov-Mr64 $RDI 0 $RAX
    Jmp-Rel "vm_loop"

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
B 0,0,0,0,0,0,0,0                                # выравнивание таблицы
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
        14 { Abs64 'api_nlisten' }
        15 { Abs64 'api_naccept' }
        default { Abs64 'op_bad' }
    }
}

# ============================================================
#  данные (секция .text — RWX, здесь мUTABLE)
# ============================================================
L "g_stdout"; U64 0
L "g_w";      U64 0
L "g_fh";     U64 0
L "g_wsainit"; U64 0
L "wsa_addr"; B (@(0) * 16)                    # sockaddr_in
L "wsa_opt";  B (@(0) * 8)                     # optval setsockopt
L "g_wsadata"; B (@(0) * 512)                  # WSADATA (~408 байт)
L "pathbuf";  B (@(0) * 520)
L "itobuf";   B (@(0) * 32)
L "itobuf_end"

# ============================================================
#  резолв фиксапов
# ============================================================
# abs64-фиксапы = виртуальные адреса (image_base + rva), таблицы прыжков
# берут отсюда реальные указатели в памяти
Resolve-Code -text_rva ($IMG + $TEXT)
$CODE = $script:C.ToArray()
if($CODE.Count -gt ($IDAT - $TEXT)){ throw ".text переполнена: $($CODE.Count) > $($IDAT - $TEXT)" }

# ============================================================
#  .idata — импорты (две dll: kernel32 + ws2_32)
# ============================================================
$IDATA = [System.Collections.Generic.List[byte]]::new()
function IB { param([int[]]$v) foreach($x in $v){ $IDATA.Add([byte]($x -band 0xFF)) } }
function I32B { param([int64]$v) for($i=0;$i -lt 4;$i++){ IB ([int64]$v -shr (8*$i)) } }
function I64B { param([int64]$v) for($i=0;$i -lt 8;$i++){ IB ([int64]$v -shr (8*$i)) } }

# layout: IAT1|IAT2 | INT1|INT2 | descriptors | строки
$n1 = $IMPORT_NAMES.Count
$n2 = $WS_NAMES.Count
$iat1 = $IDAT
$iat2 = $iat1 + ($n1 + 1) * 8
$int1 = $iat2 + ($n2 + 1) * 8
$int2 = $int1 + ($n1 + 1) * 8
$dirRva = $int2 + ($n2 + 1) * 8
$strBase = $dirRva + 20 * 3          # kernel32 + ws2_32 + нулевой дескриптор

# строки: "kernel32.dll\0" "ws2_32.dll\0" + "XXName\0" (с выравниванием)
$strs = [System.Collections.Generic.List[byte]]::new()
$strRva = @{}
$strRva['kernel32.dll'] = $strBase
$dllBytes = [System.Text.Encoding]::ASCII.GetBytes("kernel32.dll")
foreach($b in $dllBytes){ $strs.Add($b) }; $strs.Add(0)
while($strs.Count -band 1){ $strs.Add(0) }
$strRva['ws2_32.dll'] = $strBase + $strs.Count
$wsBytes = [System.Text.Encoding]::ASCII.GetBytes("ws2_32.dll")
foreach($b in $wsBytes){ $strs.Add($b) }; $strs.Add(0)
while($strs.Count -band 1){ $strs.Add(0) }
$off = $strs.Count
foreach($name in ($IMPORT_NAMES + $WS_NAMES)){
    $strRva[$name] = $strBase + $off
    $before = $strs.Count
    $strs.Add(0); $strs.Add(0)                     # hint=0
    $bts = [System.Text.Encoding]::ASCII.GetBytes($name)
    foreach($b in $bts){ $strs.Add($b) }; $strs.Add(0)
    while($strs.Count -band 1){ $strs.Add(0) }
    $off += $strs.Count - $before
}

# IAT1 | IAT2
foreach($name in $IMPORT_NAMES){ I64B $strRva[$name] }
I64B 0
foreach($name in $WS_NAMES){ I64B $strRva[$name] }
I64B 0
# INT1 | INT2
foreach($name in $IMPORT_NAMES){ I64B $strRva[$name] }
I64B 0
foreach($name in $WS_NAMES){ I64B $strRva[$name] }
I64B 0
# descriptors: {INT, 0, 0, dllname, IAT}
I32B $int1; I32B 0; I32B 0; I32B $strRva['kernel32.dll']; I32B $iat1
I32B $int2; I32B 0; I32B 0; I32B $strRva['ws2_32.dll']; I32B $iat2
I32B 0; I32B 0; I32B 0; I32B 0; I32B 0
# strings
foreach($b in $strs){ $IDATA.Add($b) }

# ============================================================
#  сборка PE
# ============================================================
$textRaw  = (($CODE.Count + $FILEAL - 1) -band (-bnot ($FILEAL - 1)))
$idatRaw  = (($IDATA.Count + $FILEAL - 1) -band (-bnot ($FILEAL - 1)))
$sizeImg  = (($IDAT + $IDATA.Count + $SECTAL - 1) -band (-bnot ($SECTAL - 1)))

$pe = [System.Collections.Generic.List[byte]]::new()
function PB { param([int[]]$v) foreach($x in $v){ $pe.Add([byte]($x -band 0xFF)) } }
function P16 { param([int64]$v) for($i=0;$i -lt 2;$i++){ PB ([int64]$v -shr (8*$i)) } }
function P32 { param([int64]$v) for($i=0;$i -lt 4;$i++){ PB ([int64]$v -shr (8*$i)) } }
function P64 { param([int64]$v) for($i=0;$i -lt 8;$i++){ PB ([int64]$v -shr (8*$i)) } }

# DOS-заголовок
PB 0x4D,0x5A; PB (@(0) * 58); P32 0x40         # MZ, e_lfanew=0x40
# PE sig + COFF
PB 0x50,0x45,0,0                               # "PE\0\0"
P16 0x8664                                     # machine x64
P16 2                                          # 2 секции
P32 0                                          # timestamp
P32 0; P32 0                                   # символы
P16 0xF0                                       # размер опц.заголовка
P16 0x22                                       # EXECUTABLE | LARGE_ADDRESS_AWARE

# Optional header (0xF0)
P16 0x20B                                      # PE32+
PB 1,0                                         # linker ver
P32 $textRaw                                   # SizeOfCode
P32 $idatRaw                                   # SizeOfInitializedData
P32 0                                          # SizeOfUninitializedData
P32 $TEXT                                      # AddressOfEntryPoint
P32 $TEXT                                      # BaseOfCode
P64 $IMG                                       # ImageBase
P32 $SECTAL                                    # SectionAlignment
P32 $FILEAL                                    # FileAlignment
P16 6; P16 0; P16 0; P16 0; P16 6; P16 0       # версии
P32 0                                          # Win32VersionValue
P32 $sizeImg                                   # SizeOfImage
P32 $HDRSZ                                     # SizeOfHeaders
P32 0                                          # CheckSum
P16 3                                          # Subsystem CONSOLE
P16 0                                          # DllCharacteristics
P64 0x100000; P64 0x1000; P64 0x100000; P64 0x1000   # stack/heap
P32 0                                          # LoaderFlags
P32 16                                         # NumberOfRvaAndSizes
# data directories (16 × 8)
P32 0; P32 0                                   # 0 export
P32 $dirRva; P32 60                            # 1 import (3 дескриптора)
for($i=2;$i -lt 12;$i++){ P32 0; P32 0 }
P32 $iat1; P32 (($n1+1+$n2+1)*8)               # 12 IAT
for($i=13;$i -lt 16;$i++){ P32 0; P32 0 }

# заголовки секций
function Section { param([string]$nm,[int64]$vsz,[int64]$rva,[int64]$raw,[int64]$ptr,[int64]$ch)
    $nb = [System.Text.Encoding]::ASCII.GetBytes($nm)
    for($i=0;$i -lt 8;$i++){ if($i -lt $nb.Count){ PB $nb[$i] } else { PB 0 } }
    P32 $vsz; P32 $rva; P32 $raw; P32 $ptr; P32 0; P32 0; P16 0; P16 0; P32 $ch }
Section ".text"  $CODE.Count  $TEXT $textRaw $HDRSZ 0xE0000020
Section ".idata" $IDATA.Count $IDAT $idatRaw ($HDRSZ + $textRaw) 0xC0000040

while($pe.Count -lt $HDRSZ){ PB 0 }
foreach($b in $CODE){ $pe.Add($b) }
while($pe.Count -lt ($HDRSZ + $textRaw)){ PB 0 }
foreach($b in $IDATA){ $pe.Add($b) }
while($pe.Count -lt ($HDRSZ + $textRaw + $idatRaw)){ PB 0 }

[System.IO.File]::WriteAllBytes("$PSScriptRoot\$Out", $pe.ToArray())
Write-Output ("nbyte.exe: " + $pe.Count + " байт, код=" + $CODE.Count)
