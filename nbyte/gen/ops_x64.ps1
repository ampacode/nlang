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

