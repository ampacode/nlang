# ops_x64.sh — обработчики опкодов VM (порт ops_x64.ps1 1:1).
# Требует: x64.sh (эмиттер). Host-независимая часть.

# ============================================================
#  цикл диспетчеризации
# ============================================================
L "vm_loop"
    Movzx_Rm8 $RAX $RSI 0                      # op = [ip]
    Inc_R64 $RSI
    Jmp_Mem $RBX $RAX 3                        # jmp [rbx + rax*8]

# ============================================================
#  обработчики опкодов — каждый кончается Jmp_Rel "vm_loop"
# ============================================================

# -- 0x00 halt --
L "op_halt"
    Xor_Rr32 $RCX $RCX
    Jmp_Rel "api_exit"

# -- 0x01 pushi imm64 --
L "op_pushi"
    Mov_Rm64 $RAX $RSI 0
    Add_Ri64 $RSI 8
    Sub_Ri64 $RDI 8; Mov_Mr64 $RDI 0 $RAX
    Jmp_Rel "vm_loop"

# -- 0x02 pushb imm8 --
L "op_pushb"
    Movsx_Rm8 $RAX $RSI 0
    Inc_R64 $RSI
    Sub_Ri64 $RDI 8; Mov_Mr64 $RDI 0 $RAX
    Jmp_Rel "vm_loop"

# -- 0x03 pushd u32 -> data base + off --
L "op_pushd"
    Mov_Rm32 $RAX $RSI 0
    Add_Ri64 $RSI 4
    Add_Rr64 $RAX $R15
    Sub_Ri64 $RDI 8; Mov_Mr64 $RDI 0 $RAX
    Jmp_Rel "vm_loop"

# -- 0x04 pop --
L "op_pop"; Add_Ri64 $RDI 8; Jmp_Rel "vm_loop"

# -- 0x05 dup --
L "op_dup"
    Mov_Rm64 $RAX $RDI 0
    Sub_Ri64 $RDI 8; Mov_Mr64 $RDI 0 $RAX
    Jmp_Rel "vm_loop"

# -- 0x06 swap --
L "op_swap"
    Mov_Rm64 $RAX $RDI 0
    Mov_Rm64 $RCX $RDI 8
    Mov_Mr64 $RDI 0 $RCX
    Mov_Mr64 $RDI 8 $RAX
    Jmp_Rel "vm_loop"

# -- 0x07 over --
L "op_over"
    Mov_Rm64 $RAX $RDI 8
    Sub_Ri64 $RDI 8; Mov_Mr64 $RDI 0 $RAX
    Jmp_Rel "vm_loop"

# -- бинарные: b=[rdi], a=[rdi+8] -> push (a op b) --
# -- 0x10 add --
L "op_add"
    Mov_Rm64 $RDX $RDI 0; Mov_Rm64 $RAX $RDI 8; Add_Ri64 $RDI 16
    Add_Rr64 $RAX $RDX
    Sub_Ri64 $RDI 8; Mov_Mr64 $RDI 0 $RAX
    Jmp_Rel "vm_loop"
# -- 0x11 sub --
L "op_sub"
    Mov_Rm64 $RDX $RDI 0; Mov_Rm64 $RAX $RDI 8; Add_Ri64 $RDI 16
    Sub_Rr64 $RAX $RDX
    Sub_Ri64 $RDI 8; Mov_Mr64 $RDI 0 $RAX
    Jmp_Rel "vm_loop"
# -- 0x12 mul --
L "op_mul"
    Mov_Rm64 $RDX $RDI 0; Mov_Rm64 $RAX $RDI 8; Add_Ri64 $RDI 16
    Imul_Rr64 $RAX $RDX
    Sub_Ri64 $RDI 8; Mov_Mr64 $RDI 0 $RAX
    Jmp_Rel "vm_loop"
# -- 0x13 div --
L "op_div"
    Mov_Rm64 $RDX $RDI 0; Mov_Rm64 $RAX $RDI 8; Add_Ri64 $RDI 16
    Mov_Rr64 $RCX $RDX                          # делитель в rcx
    Cqo; Idiv_R64 $RCX                          # rax = частное
    Sub_Ri64 $RDI 8; Mov_Mr64 $RDI 0 $RAX
    Jmp_Rel "vm_loop"
# -- 0x14 mod --
L "op_mod"
    Mov_Rm64 $RDX $RDI 0; Mov_Rm64 $RAX $RDI 8; Add_Ri64 $RDI 16
    Mov_Rr64 $RCX $RDX
    Cqo; Idiv_R64 $RCX                          # rdx = остаток
    Sub_Ri64 $RDI 8; Mov_Mr64 $RDI 0 $RDX
    Jmp_Rel "vm_loop"
# -- 0x15 neg --
L "op_neg"
    Mov_Rm64 $RAX $RDI 0; Neg_R64 $RAX; Mov_Mr64 $RDI 0 $RAX
    Jmp_Rel "vm_loop"
# -- 0x16 and --
L "op_and"
    Mov_Rm64 $RDX $RDI 0; Mov_Rm64 $RAX $RDI 8; Add_Ri64 $RDI 16
    And_Rr64 $RAX $RDX
    Sub_Ri64 $RDI 8; Mov_Mr64 $RDI 0 $RAX
    Jmp_Rel "vm_loop"
# -- 0x17 or --
L "op_or"
    Mov_Rm64 $RDX $RDI 0; Mov_Rm64 $RAX $RDI 8; Add_Ri64 $RDI 16
    Or_Rr64 $RAX $RDX
    Sub_Ri64 $RDI 8; Mov_Mr64 $RDI 0 $RAX
    Jmp_Rel "vm_loop"
# -- 0x18 xor --
L "op_xor"
    Mov_Rm64 $RDX $RDI 0; Mov_Rm64 $RAX $RDI 8; Add_Ri64 $RDI 16
    Xor_Rr64 $RAX $RDX
    Sub_Ri64 $RDI 8; Mov_Mr64 $RDI 0 $RAX
    Jmp_Rel "vm_loop"
# -- 0x19 not --
L "op_not"
    Mov_Rm64 $RAX $RDI 0; Not_R64 $RAX; Mov_Mr64 $RDI 0 $RAX
    Jmp_Rel "vm_loop"

# -- сравнения (a op b -> 0/1) --
Emit_CmpOp() { local name=$1 cc=$2
    L $name
    Mov_Rm64 $RDX $RDI 0; Mov_Rm64 $RAX $RDI 8; Add_Ri64 $RDI 16
    Cmp_Rr64 $RAX $RDX
    Setcc $cc; Movzx_Rr8 $RAX $RAX
    Sub_Ri64 $RDI 8; Mov_Mr64 $RDI 0 $RAX
    Jmp_Rel "vm_loop"; }
Emit_CmpOp "op_eq" $CC_E
Emit_CmpOp "op_ne" $CC_NE
Emit_CmpOp "op_lt" $CC_L
Emit_CmpOp "op_le" $CC_LE
Emit_CmpOp "op_gt" $CC_G
Emit_CmpOp "op_ge" $CC_GE

# -- 0x20 jmp rel32 --
L "op_jmp"
    Movsxd_Rm32 $RAX $RSI 0
    Add_Ri64 $RSI 4
    Add_Rr64 $RSI $RAX
    Jmp_Rel "vm_loop"
# -- 0x21 jz rel32 --
L "op_jz"
    Mov_Rm64 $RAX $RDI 0; Add_Ri64 $RDI 8
    Movsxd_Rm32 $RDX $RSI 0; Add_Ri64 $RSI 4
    Test_Rr64 $RAX $RAX
    Jcc_S $CC_NE "jz_no"
    Add_Rr64 $RSI $RDX
L "jz_no"; Jmp_Rel "vm_loop"
# -- 0x22 jnz rel32 --
L "op_jnz"
    Mov_Rm64 $RAX $RDI 0; Add_Ri64 $RDI 8
    Movsxd_Rm32 $RDX $RSI 0; Add_Ri64 $RSI 4
    Test_Rr64 $RAX $RAX
    Jcc_S $CC_E "jnz_no"
    Add_Rr64 $RSI $RDX
L "jnz_no"; Jmp_Rel "vm_loop"
# -- 0x23 call rel32 --
L "op_call"
    Movsxd_Rm32 $RDX $RSI 0
    Add_Ri64 $RSI 4
    Push_R64 $RSI
    Add_Rr64 $RSI $RDX
    Jmp_Rel "vm_loop"
# -- 0x24 ret --
L "op_ret"; Pop_R64 $RSI; Jmp_Rel "vm_loop"

# -- 0x28 ld8 --
L "op_ld8"
    Mov_Rm64 $RAX $RDI 0
    Movzx_Rm8 $RCX $RAX 0
    Mov_Mr64 $RDI 0 $RCX
    Jmp_Rel "vm_loop"
# -- 0x29 ld64 --
L "op_ld64"
    Mov_Rm64 $RAX $RDI 0
    Mov_Rm64 $RCX $RAX 0
    Mov_Mr64 $RDI 0 $RCX
    Jmp_Rel "vm_loop"
# -- 0x2A st8 --  стек: val addr
L "op_st8"
    Mov_Rm64 $RAX $RDI 0        # addr
    Mov_Rm64 $RDX $RDI 8        # val
    Mov_Mr8 $RAX 0 $RDX
    Add_Ri64 $RDI 16
    Jmp_Rel "vm_loop"
# -- 0x2B st64 --
L "op_st64"
    Mov_Rm64 $RAX $RDI 0
    Mov_Rm64 $RDX $RDI 8
    Mov_Mr64 $RAX 0 $RDX
    Add_Ri64 $RDI 16
    Jmp_Rel "vm_loop"
# -- 0x2C ld32 --
L "op_ld32"
    Mov_Rm64 $RAX $RDI 0
    Mov_Rm32 $RCX $RAX 0
    Mov_Mr64 $RDI 0 $RCX
    Jmp_Rel "vm_loop"
# -- 0x2D st32 --  стек: val addr
L "op_st32"
    Mov_Rm64 $RAX $RDI 0
    Mov_Rm64 $RDX $RDI 8
    U8 0x89 0x10                                   # mov [rax],edx
    Add_Ri64 $RDI 16
    Jmp_Rel "vm_loop"
# -- 0x2E ld16 --
L "op_ld16"
    Mov_Rm64 $RAX $RDI 0
    U8 0x0F 0xB7 0x08                              # movzx ecx,word [rax]
    Mov_Mr64 $RDI 0 $RCX
    Jmp_Rel "vm_loop"
# -- 0x2F st16 --  стек: val addr
L "op_st16"
    Mov_Rm64 $RAX $RDI 0
    Mov_Rm64 $RDX $RDI 8
    U8 0x66 0x89 0x10                              # mov [rax],dx
    Add_Ri64 $RDI 16
    Jmp_Rel "vm_loop"

# -- 0x31 shl --  a b -> a<<b
L "op_shl"
    Mov_Rm64 $RCX $RDI 0; Mov_Rm64 $RAX $RDI 8; Add_Ri64 $RDI 16
    Shl_Rc64 $RAX
    Sub_Ri64 $RDI 8; Mov_Mr64 $RDI 0 $RAX
    Jmp_Rel "vm_loop"
# -- 0x32 shr --
L "op_shr"
    Mov_Rm64 $RCX $RDI 0; Mov_Rm64 $RAX $RDI 8; Add_Ri64 $RDI 16
    Shr_Rc64 $RAX
    Sub_Ri64 $RDI 8; Mov_Mr64 $RDI 0 $RAX
    Jmp_Rel "vm_loop"

# -- 0x33 enter imm32(bytes) -- frame: push r13; r13=sp; sp -= imm
L "op_enter"
    Movsxd_Rm32 $RDX $RSI 0
    Add_Ri64 $RSI 4
    Push_R64 $R13
    Mov_Rr64 $R13 $RDI
    Sub_Rr64 $RDI $RDX
    Jmp_Rel "vm_loop"
# -- 0x34 ldf imm32 -- push [r13+imm]
L "op_ldf"
    Movsxd_Rm32 $RDX $RSI 0
    Add_Ri64 $RSI 4
    U8 0x49 0x8B 0x44 0x15 0x00                # mov rax,[r13+rdx]
    Sub_Ri64 $RDI 8
    Mov_Mr64 $RDI 0 $RAX
    Jmp_Rel "vm_loop"
# -- 0x35 stf imm32 -- [r13+imm] = pop
L "op_stf"
    Movsxd_Rm32 $RDX $RSI 0
    Add_Ri64 $RSI 4
    Mov_Rm64 $RAX $RDI 0
    Add_Ri64 $RDI 8
    U8 0x49 0x89 0x44 0x15 0x00                # mov [r13+rdx],rax
    Jmp_Rel "vm_loop"
# -- 0x36 leave imm32 -- rdi = r13+imm; pop r13
L "op_leave"
    Movsxd_Rm32 $RDX $RSI 0
    Add_Ri64 $RSI 4
    Mov_Rr64 $RDI $R13
    Add_Rr64 $RDI $RDX
    Pop_R64 $R13
    Jmp_Rel "vm_loop"
# -- 0x37 lea imm32 -- push r13+imm (адрес слота кадра)
L "op_lea"
    Movsxd_Rm32 $RDX $RSI 0
    Add_Ri64 $RSI 4
    U8 0x49 0x8D 0x44 0x15 0x00                    # lea rax,[r13+rdx]
    Sub_Ri64 $RDI 8
    Mov_Mr64 $RDI 0 $RAX
    Jmp_Rel "vm_loop"

# -- 0x38 pusha u32 -- адрес кода (на хосте — сырой off)
L "op_pusha"
    Movsxd_Rm32 $RAX $RSI 0
    Add_Ri64 $RSI 4
    Sub_Ri64 $RDI 8
    Mov_Mr64 $RDI 0 $RAX
    Jmp_Rel "vm_loop"

# -- 0x50-0x5B fp: f64-биты в qword-слотах, SSE2 (scalar double) --
# бинарные: b=[rdi] a=[rdi+8] -> push(a fop b)
Emit_Fop() { local name=$1 sop=$2
    L $name
    Mov_Rm64 $RAX $RDI 8; Mov_Rm64 $RDX $RDI 0
    Movq_XmmR 0 $RAX; Movq_XmmR 1 $RDX
    Sd2 $sop 0 1
    Movq_RXmm $RAX 0
    Add_Ri64 $RDI 8; Mov_Mr64 $RDI 0 $RAX
    Jmp_Rel "vm_loop"; }
Emit_Fop "op_fadd" 0x58
Emit_Fop "op_fsub" 0x5C
Emit_Fop "op_fmul" 0x59
Emit_Fop "op_fdiv" 0x5E

# сравнения: ucomisd a,b -> ZF PF CF (unordered: все три). 0/1 на стек.
# mode 0: setcc(al) AND setnp(cl);  mode 1: setcc(al) OR setp(cl)
Emit_Fcmp() { local name=$1 cc=$2 mode=$3
    L $name
    Mov_Rm64 $RAX $RDI 8; Mov_Rm64 $RDX $RDI 0
    Movq_XmmR 0 $RAX; Movq_XmmR 1 $RDX
    Ucomisd 0 1
    U8 0x0F $(( 0x90 + cc )); MODRM 3 0 0                    # setcc al
    U8 0x0F 0x9B; MODRM 3 0 1                              # setnp cl
    if ((mode == 0)); then U8 0x20 0xC8; else U8 0x08 0xC8; fi  # and/or al,cl
    Movzx_Rr8 $RAX $RAX
    Add_Ri64 $RDI 8; Mov_Mr64 $RDI 0 $RAX
    Jmp_Rel "vm_loop"; }
Emit_Fcmp "op_feq" $CC_E  0        # ZF && !PF
Emit_Fcmp "op_fne" $CC_NE 1        # !ZF || PF
Emit_Fcmp "op_flt" $CC_B  0        # CF && !PF
Emit_Fcmp "op_fle" 6 0             # BE && !PF
Emit_Fcmp "op_fgt" 7 0             # A  && !PF
Emit_Fcmp "op_fge" 3 0             # AE && !PF

# -- 0x5A i2f: [i64] -> [f64 bits] --
L "op_i2f"
    Mov_Rm64 $RAX $RDI 0
    Cvtsi2sd 0 $RAX
    Movq_RXmm $RAX 0
    Mov_Mr64 $RDI 0 $RAX
    Jmp_Rel "vm_loop"
# -- 0x5B f2i: [f64 bits] -> [i64] (truncate) --
L "op_f2i"
    Mov_Rm64 $RAX $RDI 0
    Movq_XmmR 0 $RAX
    Cvttsd2si $RAX 0
    Mov_Mr64 $RDI 0 $RAX
    Jmp_Rel "vm_loop"

# -- 0x40-0x4A hw-опкоды: outb outd inb ind cli sti hlt lidt lgdt int iret --
# на хосте привилегированные инструкции недоступны — ловушка с кодом 10;
# бэкенд без ОС развернёт их в реальные инструкции
L "op_hw"; Mov_Ri32 $RCX 10; Jmp_Rel "api_exit"

# -- 0x30 sys u8 --
L "op_sys"
    Movzx_Rm8 $RAX $RSI 0
    Inc_R64 $RSI
    Lea_Rip $RDX; Rip32 "sys_tab"
    Mov_Rm64Idx $RDX $RDX $RAX 3                # rdx = sys_tab[rax]
    Jmp_Reg $RDX
