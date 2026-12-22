# v2emit.sh — общий v2-диспетчер: .nb -> aarch64 (см. ../NOPT.md)
# Требует окружение: a64.sh-эмиттеры, BIN/CODE0/CSZ/b32/b64/s32, SYSNAME,
# метки api_exit/op_bad/gdata, регистровая дисциплина x19=стек x22=кадр.
# ============================================================
#  v2: виртуальный стек в регистрах (см. ../NOPT.md)
#  Слоты: R<reg> | C<int> | A<gdata+off> | L<frame+off> | F<cc>
#  Инвариант: x19 = материализованный верх; VD=0 на каждой
#  метке-мишени (JT). Сброс: ветвления/вызовы/sys/enter/leave/float.
# ============================================================
X26=26; X27=27; X28=28
VPOOL=(9 10 14 15 16 17 20 21)
LPOOL=(26 27 28)     # v3: промоушн локалов (callee-save)
GPOOL=(23 24 25)     # v3: промоушн gdata-глобалов
declare -A RFREE=(); for r in "${VPOOL[@]}"; do RFREE[$r]=1; done
VD=0; declare -a VS=()
# v3: слоты дополнительно: P<reg>=borrowed, Q<reg>=borrowed-heap, H<reg>=owned-heap
declare -A GMAP=() GCLEAN=() GDIRTY=() GHOLD=()   # gdata off -> reg / флаги
declare -A PLOC=()                       # "func:off" -> reg (промоушн локалов)
declare -A FPROMO=()                     # func -> "reg1 reg2 reg3"
CURF=-1

# записать dirty G-слоты в gdata и инвалидировать все G-регистры
gsync() { local off
    for off in "${!GMAP[@]}"; do
        [[ -z $off ]] && continue
        (( ${GDIRTY[$off]:-0} )) || continue
        Mov_Label $X13 'gdata'; AddI64 $X13 $off
        Str_Off ${GMAP[$off]} $X13 0
    done
    GCLEAN=(); GDIRTY=(); }

# аллокатор для производителей новых слотов: при пустом пуле спилит
# нижний слот (вызывающий ещё не держит индексов — сдвиг безопасен)
valloc() { local r
    while true; do
        for r in "${VPOOL[@]}"; do
            if ((RFREE[$r])); then RFREE[$r]=0; RVR=$r; return; fi
        done
        ((VD == 0)) && { RVR=-1; return; }
        vspill_bottom                 # пул пуст: коммитим нижний слот
    done; }
# аллокатор для потребителей (vget/vpop): НИКОГДА не спилит —
# вызывающий держит индекс в VS, сдвиг недопустим
valloc_ns() { local r
    for r in "${VPOOL[@]}"; do
        if ((RFREE[$r])); then RFREE[$r]=0; RVR=$r; return; fi
    done
    RVR=-1; }
# RVR<0 возможен только при VD==0 (in-flight регистры) — запас x13
vfree() { case " ${VPOOL[*]} " in *" $1 "*) RFREE[$1]=1;; esac; }
vpush() { ((VD >= ${#VPOOL[@]})) && vspill_bottom
          VS[$VD]="$1"; VD=$((VD+1)); }

# слот i -> регистр (материализация); результат в VGR.
# vget НЕ спилит (сдвиг массива сломал бы индекс у вызывающего).
# Если пул пуст — материализуем в x13-скретч без записи в слот:
# вызывающий (vpop/vflush) потребляет значение немедленно.
vget() { local i=$1 s
    s=${VS[$i]:-}
    if [[ -z $s ]]; then
        echo "VGET-OOB i=$i VD=$VD pc=$pc op=$op VS=${VS[*]}" >&2
        VGR=$X13; return
    fi
    case $s in
        R*|H*) VGR=${s:1}; return;;
    esac
    valloc_ns
    if ((RVR < 0)); then
        case $s in
            C*) Mov_Imm64 $X13 ${s:1};;
            A*) Mov_Label $X13 'gdata'; AddI64 $X13 ${s:1};;
            L*) Mov_Imm64 $X11 ${s:1}; Add_Reg $X13 $X22 $X11;;
            F*) Cset $X13 ${s:1};;
            P*|Q*) Mov_Reg $X13 ${s:1};;
        esac
        VGR=$X13; return
    fi
    case $s in
        C*) Mov_Imm64 $RVR ${s:1};;
        A*) Mov_Label $RVR 'gdata'; AddI64 $RVR ${s:1};;
        L*) Mov_Imm64 $X11 ${s:1}; Add_Reg $RVR $X22 $X11;;
        F*) Cset $RVR ${s:1};;
        P*|Q*) Mov_Reg $RVR ${s:1};;
    esac
    VS[$i]="R$RVR"; VGR=$RVR; }

# синк одной ячейки gdata, если регистр dirty (для частичных чтений)
gsync1() { local off=$1
    (( ${GDIRTY[$off]:-0} )) || return
    Mov_Label $X13 'gdata'; AddI64 $X13 $off
    Str_Off ${GMAP[$off]} $X13 0; GDIRTY[$off]=0; GCLEAN[$off]=1; }

# сбросить нижний слот в память-стек (освобождает регистр)
vspill_bottom() { local s=${VS[0]}
    case $s in
        R*|H*) Str_Pre ${s:1} $X19 -8; vfree ${s:1};;
        P*|Q*) Mov_Reg $X13 ${s:1}; Str_Pre $X13 $X19 -8;;
        C*) Mov_Imm64 $X13 ${s:1}; Str_Pre $X13 $X19 -8;;
        A*) Mov_Label $X13 'gdata'; AddI64 $X13 ${s:1}; Str_Pre $X13 $X19 -8;;
        L*) Mov_Imm64 $X11 ${s:1}; Add_Reg $X13 $X22 $X11; Str_Pre $X13 $X19 -8;;
        F*) Cset $X13 ${s:1}; Str_Pre $X13 $X19 -8;;
    esac
    VS=("${VS[@]:1}"); VD=$((VD-1)); }

# слот top -> регистр, слот снят (регистр остаётся занятым);
# при VD==0 значение лежит на память-стеке — попаем оттуда
vpop() { if ((VD==0)); then
        valloc_ns; ((RVR<0)) && RVR=$X13
        Ldr_Post $RVR $X19 8; VPR=$RVR; return
    fi
    vget $((VD-1)); VD=$((VD-1)); unset 'VS[VD]'; VPR=$VGR; }

# все слоты -> память-стек (каноническое состояние)
vflush() { local i
    for ((i=0;i<VD;i++)); do
        vget $i; Str_Pre $VGR $X19 -8; vfree $VGR
    done
    VD=0; VS=(); }

# верхний R-слот -> H, если операнд был heap-региона (H*/Q*)
vres() { local s=${VS[$((VD-1))]:-}
    case $s in R*) [[ ${1:-}${2:-} == *H* || ${1:-}${2:-} == *Q* ]] && VS[$((VD-1))]="H${s:1}";; esac; }

# материализовать все F-слоты до установки новых флагов
vflag_protect() { local i
    for ((i=0;i<VD;i++)); do
        case ${VS[$i]} in F*) vget $i;; esac
    done; }

# общий биноп: $1 = эмиттер (rd,ra,rb); результат в ra
vbin2() { local rb ra
    vpop; rb=$VPR; vpop; ra=$VPR
    $1 $ra $ra $rb; vfree $rb; vpush "R$ra"; }

# снять верхний слот без материализации (для C/A/F)
vdiscard() { local s=; ((VD>0)) && s=${VS[$((VD-1))]}
    case $s in R*|H*) vfree ${s:1};; esac
    VD=$((VD-1)); unset 'VS[VD]'; }

# сравнение -> F<cc> слот; $1 = CC_*
vcmp() { local cc=$1 sa= sb= r ra rb
    ((VD>1)) && sa=${VS[$((VD-2))]}; ((VD>0)) && sb=${VS[$((VD-1))]}
    if [[ $sa == C* && $sb == C* ]]; then
        r=0
        case $cc in
            $CC_EQ) (( ${sa:1} == ${sb:1} )) && r=1;;
            $CC_NE) (( ${sa:1} != ${sb:1} )) && r=1;;
            $CC_LT) (( ${sa:1} <  ${sb:1} )) && r=1;;
            $CC_LE) (( ${sa:1} <= ${sb:1} )) && r=1;;
            $CC_GT) (( ${sa:1} >  ${sb:1} )) && r=1;;
            $CC_GE) (( ${sa:1} >= ${sb:1} )) && r=1;;
        esac
        VD=$((VD-2)); unset 'VS[VD]' 'VS[VD+1]'; vpush "C$r"; return
    fi
    vflag_protect                     # новый Cmp затрёт флаги
    if [[ $sb == C* && ${sb:1} -ge 0 && ${sb:1} -le 4095 ]]; then
        vdiscard                      # константа справа -> cmp imm
        vpop; ra=$VPR
        Cmp_Imm $ra ${sb:1}; vfree $ra; vpush "F$cc"; return
    fi
    vpop; rb=$VPR; vpop; ra=$VPR
    Cmp $ra $rb; vfree $ra; vfree $rb
    vpush "F$cc"; }

# ---- предвычисление JT + статистика для v3-промоушна ----
declare -A JT=() LOCUSE LOCADDR GUSE
fstack=()
pc=0
while ((pc < CSZ)); do
    op=${BIN[$((CODE0+pc))]}
    case $op in
        $((0x20))|$((0x21))|$((0x22))|$((0x23)))
            t=$((pc+5 + $(s32 $((CODE0+pc+1))))); JT[$t]=1
            ((op == 0x23)) && JT[$((pc+5))]=1; pc=$((pc+5));;
        $((0x01))) pc=$((pc+9));;
        $((0x02))|$((0x30))) pc=$((pc+2));;
        $((0x03))) off=$(b32 $((CODE0+pc+1))); GUSE[$off]=$(( ${GUSE[$off]:-0} + 1 ))
            pc=$((pc+5));;
        $((0x33))) fstack+=($pc); pc=$((pc+5));;
        $((0x36))) ((${#fstack[@]})) && unset 'fstack[-1]'; pc=$((pc+5));;
        $((0x34))|$((0x35)))
            ((${#fstack[@]})) && { off=$(s32 $((CODE0+pc+1)))
                LOCUSE["${fstack[-1]}:$off"]=$(( ${LOCUSE["${fstack[-1]}:$off"]:-0} + 1 )); }
            pc=$((pc+5));;
        $((0x37)))
            ((${#fstack[@]})) && { off=$(s32 $((CODE0+pc+1)))
                LOCADDR["${fstack[-1]}:$off"]=1; }
            pc=$((pc+5));;
        $((0x38))) pc=$((pc+5));;
        *) pc=$((pc+1));;
    esac
done
# назначение: топ-3 локала функции -> LPOOL, топ-3 gdata -> GPOOL
LASTF=-1; i=0
DBGV="${DBGV:-0}"
if (( ${NOV3:-0} || ${NOLOC:-0} )); then
    :
else
while read -r f cnt off; do
    [[ -z $off ]] && continue
    key="$f:$off"; [[ -n ${LONLY:-} && " $LONLY " != *" $f "* ]] && continue; [[ $LASTF == $f ]] || i=0
    ((i>=${#LPOOL[@]})) && { LASTF=$f; continue; }
    PLOC[$key]=${LPOOL[$i]}
    FPROMO[$f]="${FPROMO[$f]:-} ${LPOOL[$i]}"
    LASTF=$f; i=$((i+1))
done < <(for k in "${!LOCUSE[@]}"; do
    [[ -n ${LOCADDR[$k]:-} ]] && continue
    (( ${k#*:} < 0 )) || continue    # args/this (off>=0) не промоутим: write-back в 0x36 затирает слот возврата (+0)
    echo "${k%%:*} ${LOCUSE[$k]} ${k#*:}"
done | sort -k1,1n -k2,2nr)
fi
if (( ${NOV3:-0} || ${NOGLOB:-0} )); then
    :
else
i=0
while read -r cnt off; do
    [[ -z $off ]] && continue
    [[ -n ${GONLY:-} && " $GONLY " != *" $off "* ]] && continue
    ((i>=${#GPOOL[@]})) && break
    GMAP[$off]=${GPOOL[$i]}; i=$((i+1))
done < <(for k in "${!GUSE[@]}"; do echo "${GUSE[$k]} $k"; done | sort -rn)
fi
echo "v3: locals=${#PLOC[@]} globals=${#GMAP[@]} GMAP=[$(for k in "${!GMAP[@]}"; do echo -n "$k->x${GMAP[$k]} "; done)]" >&2

pc=0
while ((pc < CSZ)); do
    [[ -n "${JT[$pc]:-}" ]] && { gsync; vflush; }
    L "pc_$pc"
    printf -v op '0x%02X' "${BIN[$((CODE0+pc))]}"
    ((DBGV>0 && pc<DBGV)) && echo "PRE pc=$pc op=$op VD=$VD VS=[${VS[*]}] 0='${VS[0]:-}' 1='${VS[1]:-}'" >&2
    case $op in
        0x00) Movz64 $X0 0 0; Jmp "api_exit"; pc=$((pc+1));;
        0x01) v=$(b64 $((CODE0+pc+1))); vpush "C$v"; pc=$((pc+9));;
        0x02) v=${BIN[$((CODE0+pc+1))]}; ((v>=128)) && v=$((v-256))
              vpush "C$v"; pc=$((pc+2));;
        0x03) off=$(b32 $((CODE0+pc+1))); vpush "A$off"; pc=$((pc+5));;
        0x04) if ((VD==0)); then Add_Imm $X19 $X19 8; else
              s=${VS[$((VD-1))]}; case $s in R*|H*) vfree ${s:1};; esac
              VD=$((VD-1)); unset 'VS[VD]'; fi; pc=$((pc+1));;
        0x05) if ((VD==0)); then
                  valloc; ((RVR<0)) && RVR=$X13
                  Ldr_Off $RVR $X19 0; vpush "R$RVR"
              else s=${VS[$((VD-1))]}
              case $s in
                R*|H*) valloc; ((RVR<0)) && RVR=$X13
                    Mov_Reg $RVR ${s:1}; vpush "${s:0:1}$RVR";;
                *) vpush "$s";; esac; fi; pc=$((pc+1));;
        0x06) if ((VD<2)); then
                  vflush
                  Ldr_Off $X9 $X19 0; Ldr_Off $X10 $X19 8
                  Str_Off $X10 $X19 0; Str_Off $X9 $X19 8
              else s=${VS[$((VD-1))]}; VS[$((VD-1))]=${VS[$((VD-2))]}
              VS[$((VD-2))]=$s; fi; pc=$((pc+1));;
        0x07) if ((VD<2)); then
                  valloc; ((RVR<0)) && RVR=$X13
                  Ldr_Off $RVR $X19 $(((1-VD)*8)); vpush "R$RVR"
              else s=${VS[$((VD-2))]}
              case $s in
                R*|H*) valloc; ((RVR<0)) && RVR=$X13
                    Mov_Reg $RVR ${s:1}; vpush "${s:0:1}$RVR";;
                *) vpush "$s";; esac; fi; pc=$((pc+1));;
        0x10) sa=; sb=; ((VD>1)) && sa=${VS[$((VD-2))]}; ((VD>0)) && sb=${VS[$((VD-1))]}
              if [[ $sa == C* && $sb == C* ]]; then
                  VD=$((VD-2)); vpush "C$(( ${sa:1} + ${sb:1} ))"
              elif [[ $sa == A* && $sb == C* ]]; then
                  VD=$((VD-2)); vpush "A$(( ${sa:1} + ${sb:1} ))"
              elif [[ $sa == C* && $sb == A* ]]; then
                  VD=$((VD-2)); vpush "A$(( ${sa:1} + ${sb:1} ))"
              elif [[ $sb == C* ]]; then
                  VD=$((VD-1)); unset 'VS[VD]'
                  vpop; AddI64 $VPR ${sb:1}; vpush "R$VPR"
              elif [[ $sa == C* ]]; then
                  vpop; rb=$VPR; AddI64 $rb ${sa:1}
                  VD=$((VD-1)); unset 'VS[VD]'; vpush "R$rb"
              else vbin2 Add_Reg; fi; vres "$sa" "$sb"; pc=$((pc+1));;
        0x11) sa=; sb=; ((VD>1)) && sa=${VS[$((VD-2))]}; ((VD>0)) && sb=${VS[$((VD-1))]}
              if [[ $sa == C* && $sb == C* ]]; then
                  VD=$((VD-2)); vpush "C$(( ${sa:1} - ${sb:1} ))"
              elif [[ $sa == A* && $sb == C* ]]; then
                  VD=$((VD-2)); vpush "A$(( ${sa:1} - ${sb:1} ))"
              elif [[ $sb == C* ]]; then
                  VD=$((VD-1)); unset 'VS[VD]'
                  vpop; AddI64 $VPR $((0 - ${sb:1})); vpush "R$VPR"
              else vbin2 Sub_Reg; fi; vres "$sa" "$sb"; pc=$((pc+1));;
        0x12) sa=; sb=; ((VD>1)) && sa=${VS[$((VD-2))]}; ((VD>0)) && sb=${VS[$((VD-1))]}
              if [[ $sa == C* && $sb == C* ]]; then
                  VD=$((VD-2)); vpush "C$(( ${sa:1} * ${sb:1} ))"
              elif [[ $sb == C* && ${sb:1} -gt 0 ]] && (( (${sb:1} & (${sb:1}-1)) == 0 )); then
                  sh=0; vv=${sb:1}; while ((vv>1)); do vv=$((vv>>1)); sh=$((sh+1)); done
                  VD=$((VD-1)); unset 'VS[VD]'
                  vpop; Lsl_Imm $VPR $VPR $sh; vpush "R$VPR"
              else vbin2 Mul; fi; vres "$sa" "$sb"; pc=$((pc+1));;
        0x13) sa=; sb=; ((VD>1)) && sa=${VS[$((VD-2))]}; ((VD>0)) && sb=${VS[$((VD-1))]}
              if [[ $sa == C* && $sb == C* && ${sb:1} -ne 0 ]]; then
                  VD=$((VD-2)); vpush "C$(( ${sa:1} / ${sb:1} ))"
              else vbin2 Sdiv; fi; vres "$sa" "$sb"; pc=$((pc+1));;
        0x14) sa=; sb=; ((VD>1)) && sa=${VS[$((VD-2))]}; ((VD>0)) && sb=${VS[$((VD-1))]}
              if [[ $sa == C* && $sb == C* && ${sb:1} -ne 0 ]]; then
                  VD=$((VD-2)); vpush "C$(( ${sa:1} % ${sb:1} ))"
              else
                  vpop; rb=$VPR; vpop; ra=$VPR
                  Sdiv $X12 $ra $rb; Msub $ra $X12 $rb $ra
                  vfree $rb; vpush "R$ra"
              fi; vres "$sa" "$sb"; pc=$((pc+1));;
        0x15) s=; ((VD>0)) && s=${VS[$((VD-1))]}
              if [[ $s == C* ]]; then VS[$((VD-1))]="C$((0 - ${s:1}))"
              else vpop; Neg $VPR $VPR; vpush "R$VPR"; fi; pc=$((pc+1));;
        0x16) sa=; sb=; ((VD>1)) && sa=${VS[$((VD-2))]}; ((VD>0)) && sb=${VS[$((VD-1))]}
              if [[ $sa == C* && $sb == C* ]]; then
                  VD=$((VD-2)); vpush "C$(( ${sa:1} & ${sb:1} ))"
              else vbin2 And_Reg; fi; vres "$sa" "$sb"; pc=$((pc+1));;
        0x17) sa=; sb=; ((VD>1)) && sa=${VS[$((VD-2))]}; ((VD>0)) && sb=${VS[$((VD-1))]}
              if [[ $sa == C* && $sb == C* ]]; then
                  VD=$((VD-2)); vpush "C$(( ${sa:1} | ${sb:1} ))"
              else vbin2 Orr_Reg; fi; vres "$sa" "$sb"; pc=$((pc+1));;
        0x18) sa=; sb=; ((VD>1)) && sa=${VS[$((VD-2))]}; ((VD>0)) && sb=${VS[$((VD-1))]}
              if [[ $sa == C* && $sb == C* ]]; then
                  VD=$((VD-2)); vpush "C$(( ${sa:1} ^ ${sb:1} ))"
              else vbin2 Eor_Reg; fi; vres "$sa" "$sb"; pc=$((pc+1));;
        0x19) s=; ((VD>0)) && s=${VS[$((VD-1))]}
              if [[ $s == C* ]]; then VS[$((VD-1))]="C$((~${s:1}))"
              else vpop; Mvn $VPR $VPR; vpush "R$VPR"; fi; pc=$((pc+1));;
        0x1A) vcmp $CC_EQ; pc=$((pc+1));;  0x1B) vcmp $CC_NE; pc=$((pc+1));;
        0x1C) vcmp $CC_LT; pc=$((pc+1));;  0x1D) vcmp $CC_LE; pc=$((pc+1));;
        0x1E) vcmp $CC_GT; pc=$((pc+1));;  0x1F) vcmp $CC_GE; pc=$((pc+1));;
        0x20) t=$((pc+5 + $(s32 $((CODE0+pc+1)))))
              if ((t < 0)); then echo "BADJMP pc=$pc t=$t fn=${FN:-?}"; fi
              gsync; vflush; Jmp "pc_$t"; pc=$((pc+5));;
        0x21) t=$((pc+5 + $(s32 $((CODE0+pc+1)))))
              if ((t < 0)); then echo "BADJMP 0x21) pc=$pc t=$t"; fi
              if ((VD==0)); then
                  gsync; Ldr_Post $X9 $X19 8; Cbz $X9 "pc_$t"
              else
              s=${VS[$((VD-1))]}; VD=$((VD-1)); unset 'VS[VD]'
              case $s in
                C*) if ((${s:1} == 0)); then gsync; vflush; Jmp "pc_$t"; fi;;
                F*) gsync; vflush; Bcc $(( ${s:1} ^ 1 )) "pc_$t";;
                R*|H*|P*|Q*) gsync; vflush; Cbz ${s:1} "pc_$t"; vfree ${s:1};;
              esac; fi; pc=$((pc+5));;
        0x22) t=$((pc+5 + $(s32 $((CODE0+pc+1)))))
              if ((t < 0)); then echo "BADJMP 0x22) pc=$pc t=$t"; fi
              if ((VD==0)); then
                  gsync; Ldr_Post $X9 $X19 8; Cbnz $X9 "pc_$t"
              else
              s=${VS[$((VD-1))]}; VD=$((VD-1)); unset 'VS[VD]'
              case $s in
                C*) if ((${s:1} != 0)); then gsync; vflush; Jmp "pc_$t"; fi;;
                F*) gsync; vflush; Bcc ${s:1} "pc_$t";;
                R*|H*|P*|Q*) gsync; vflush; Cbnz ${s:1} "pc_$t"; vfree ${s:1};;
              esac; fi; pc=$((pc+5));;
        0x23) t=$((pc+5 + $(s32 $((CODE0+pc+1)))))
              if ((t < 0)); then echo "BADJMP 0x23) pc=$pc t=$t"; fi
              gsync; vflush
              Mov_Label $X9 "pc_$((pc+5))"; Str_Pre $X9 $XSP -16
              Jmp "pc_$t"; pc=$((pc+5));;
        0x24) gsync; vflush; Ldr_Post $X9 $XSP 16; Br $X9; pc=$((pc+1));;
        0x28) sa=; ((VD>0)) && sa=${VS[$((VD-1))]}
              if [[ $sa == A* && -n ${GMAP[${sa:1}]:-} ]]; then gsync1 ${sa:1}
              elif [[ $sa != H* && $sa != Q* ]]; then gsync; fi
              vpop; Ldrb_Off $VPR $VPR 0; vpush "R$VPR"; pc=$((pc+1));;
        0x29) sa=; ((VD>0)) && sa=${VS[$((VD-1))]}
              if [[ $sa == A* ]] && [[ -n ${GMAP[${sa:1}]:-} ]]; then
                  off=${sa:1}; VD=$((VD-1)); unset 'VS[VD]'
                  (( ${GCLEAN[$off]:-0} )) || {
                      Mov_Label $X13 'gdata'; AddI64 $X13 $off
                      Ldr_Off ${GMAP[$off]} $X13 0
                      GCLEAN[$off]=1; GDIRTY[$off]=0; }
                  if ((${GHOLD[$off]:-0})); then vpush "Q${GMAP[$off]}"
                  else vpush "P${GMAP[$off]}"; fi
              elif [[ $sa == A* ]] && ((${GHOLD[${sa:1}]:-0})); then
                  vpop; Ldr_Off $VPR $VPR 0; vpush "H$VPR"
              else
                  [[ $sa != H* && $sa != Q* ]] && gsync
                  vpop; Ldr_Off $VPR $VPR 0; vpush "R$VPR"
              fi; pc=$((pc+1));;
        0x2A) sb=; ((VD>0)) && sb=${VS[$((VD-1))]}
              if [[ $sb == A* ]] && [[ -n ${GMAP[${sb:1}]:-} ]]; then
                  off=${sb:1}
                  if ((${GDIRTY[$off]:-0})); then
                      Mov_Label $X13 'gdata'; AddI64 $X13 $off
                      Str_Off ${GMAP[$off]} $X13 0; GDIRTY[$off]=0
                  fi
                  GCLEAN[$off]=0
                  vpop; ra=$VPR; vpop; rv=$VPR
                  Strb_Off $rv $ra 0; vfree $rv; vfree $ra
              elif [[ $sb == H* || $sb == Q* ]]; then
                  vpop; ra=$VPR; vpop; rv=$VPR
                  Strb_Off $rv $ra 0; vfree $rv; vfree $ra
              else
                  vpop; ra=$VPR; vpop; rv=$VPR
                  Strb_Off $rv $ra 0; vfree $rv; vfree $ra
                  gsync
              fi; pc=$((pc+1));;
        0x2B) sb=; ((VD>0)) && sb=${VS[$((VD-1))]}
              if [[ $sb == A* ]] && [[ -n ${GMAP[${sb:1}]:-} ]]; then
                  off=${sb:1}; VD=$((VD-1)); unset 'VS[VD]'
                  ((VD>0)) && sa=${VS[$((VD-1))]} || sa=
                  vpop; rv=$VPR
                  ((rv != ${GMAP[$off]})) && Mov_Reg ${GMAP[$off]} $rv
                  GDIRTY[$off]=1
                  [[ $sa == H* || $sa == Q* ]] && GHOLD[$off]=1 || GHOLD[$off]=0
                  vfree $rv
              elif [[ $sb == H* || $sb == Q* ]]; then
                  vpop; ra=$VPR; vpop; rv=$VPR
                  Str_Off $rv $ra 0; vfree $rv; vfree $ra
              else
                  vpop; ra=$VPR; vpop; rv=$VPR
                  Str_Off $rv $ra 0; vfree $rv; vfree $ra
                  gsync
              fi; pc=$((pc+1));;
        0x2C) sa=; ((VD>0)) && sa=${VS[$((VD-1))]}
              if [[ $sa == A* && -n ${GMAP[${sa:1}]:-} ]]; then gsync1 ${sa:1}
              elif [[ $sa != H* && $sa != Q* ]]; then gsync; fi
              vpop; Ldrw_Off $VPR $VPR 0; vpush "R$VPR"; pc=$((pc+1));;
        0x2D) sb=; ((VD>0)) && sb=${VS[$((VD-1))]}
              if [[ $sb == A* ]] && [[ -n ${GMAP[${sb:1}]:-} ]]; then
                  off=${sb:1}
                  if ((${GDIRTY[$off]:-0})); then
                      Mov_Label $X13 'gdata'; AddI64 $X13 $off
                      Str_Off ${GMAP[$off]} $X13 0; GDIRTY[$off]=0
                  fi
                  GCLEAN[$off]=0
                  vpop; ra=$VPR; vpop; rv=$VPR
                  Strw_Off $rv $ra 0; vfree $rv; vfree $ra
              elif [[ $sb == H* || $sb == Q* ]]; then
                  vpop; ra=$VPR; vpop; rv=$VPR
                  Strw_Off $rv $ra 0; vfree $rv; vfree $ra
              else
                  vpop; ra=$VPR; vpop; rv=$VPR
                  Strw_Off $rv $ra 0; vfree $rv; vfree $ra
                  gsync
              fi; pc=$((pc+1));;
        0x2E) sa=; ((VD>0)) && sa=${VS[$((VD-1))]}
              if [[ $sa == A* && -n ${GMAP[${sa:1}]:-} ]]; then gsync1 ${sa:1}
              elif [[ $sa != H* && $sa != Q* ]]; then gsync; fi
              vpop; Ldrh_Off $VPR $VPR 0; vpush "R$VPR"; pc=$((pc+1));;
        0x2F) sb=; ((VD>0)) && sb=${VS[$((VD-1))]}
              if [[ $sb == A* ]] && [[ -n ${GMAP[${sb:1}]:-} ]]; then
                  off=${sb:1}
                  if ((${GDIRTY[$off]:-0})); then
                      Mov_Label $X13 'gdata'; AddI64 $X13 $off
                      Str_Off ${GMAP[$off]} $X13 0; GDIRTY[$off]=0
                  fi
                  GCLEAN[$off]=0
                  vpop; ra=$VPR; vpop; rv=$VPR
                  Strh_Off $rv $ra 0; vfree $rv; vfree $ra
              elif [[ $sb == H* || $sb == Q* ]]; then
                  vpop; ra=$VPR; vpop; rv=$VPR
                  Strh_Off $rv $ra 0; vfree $rv; vfree $ra
              else
                  vpop; ra=$VPR; vpop; rv=$VPR
                  Strh_Off $rv $ra 0; vfree $rv; vfree $ra
                  gsync
              fi; pc=$((pc+1));;
        0x30) n=${BIN[$((CODE0+pc+1))]}; gsync; vflush; Bl "$(SYSNAME $n)"
              ((n==3)) && { vpop; vpush "H$VPR"; }
              pc=$((pc+2));;
        0x31) sa=; sb=; ((VD>1)) && sa=${VS[$((VD-2))]}; ((VD>0)) && sb=${VS[$((VD-1))]}
              if [[ $sa == C* && $sb == C* ]]; then
                  VD=$((VD-2)); vpush "C$(( ${sa:1} << (${sb:1} & 63) ))"
              elif [[ $sb == C* ]]; then
                  VD=$((VD-1)); unset 'VS[VD]'
                  vpop; Lsl_Imm $VPR $VPR $(( ${sb:1} & 63 )); vpush "R$VPR"
              else vbin2 Lsl_Reg; fi; vres "$sa" "$sb"; pc=$((pc+1));;
        0x32) sa=; sb=; ((VD>1)) && sa=${VS[$((VD-2))]}; ((VD>0)) && sb=${VS[$((VD-1))]}
              if [[ $sa == C* && $sb == C* ]]; then
                  VD=$((VD-2)); vpush "C$(( (${sa:1} >> (${sb:1} & 63)) & -1 ))"
              elif [[ $sb == C* ]]; then
                  VD=$((VD-1)); unset 'VS[VD]'
                  vpop; Lsr_Imm $VPR $VPR $(( ${sb:1} & 63 )); vpush "R$VPR"
              else vbin2 Lsr_Reg; fi; vres "$sa" "$sb"; pc=$((pc+1));;
        0x33) vflush; imm=$(s32 $((CODE0+pc+1))); CURF=$pc
              Str_Pre $X22 $XSP -16
              for r in ${FPROMO[$pc]:-}; do Str_Pre $r $XSP -16; done
              Mov_Reg $X22 $X19
              AddI64 $X19 $((0 - imm))
              for k in "${!PLOC[@]}"; do
                  [[ $k == "$pc:"* ]] && { Mov_Imm64 $X11 ${k#*:}
                      Ldr_RegOff ${PLOC[$k]} $X22 $X11; }
              done; pc=$((pc+5));;
        0x34) imm=$(s32 $((CODE0+pc+1)))
              if [[ -n ${PLOC[$CURF:$imm]:-} ]]; then
                  vpush "P${PLOC[$CURF:$imm]}"
              else
                  valloc; ((RVR<0)) && RVR=$X13
                  Mov_Imm64 $X11 $imm; Ldr_RegOff $RVR $X22 $X11
                  vpush "R$RVR"
              fi; pc=$((pc+5));;
        0x35) imm=$(s32 $((CODE0+pc+1)))
              if [[ -n ${PLOC[$CURF:$imm]:-} ]]; then
                  vpop
                  ((VPR != ${PLOC[$CURF:$imm]})) && Mov_Reg ${PLOC[$CURF:$imm]} $VPR
                  vfree $VPR
              else
                  vpop; Mov_Imm64 $X11 $imm; Str_RegOff $VPR $X22 $X11
                  vfree $VPR
              fi; pc=$((pc+5));;
        0x36) gsync; vflush; imm=$(s32 $((CODE0+pc+1)))
              for k in "${!PLOC[@]}"; do
                  [[ $k == "$CURF:"* ]] && { Mov_Imm64 $X11 "${k#*:}"
                      Str_RegOff ${PLOC[$k]} $X22 $X11; }
              done
              Mov_Imm64 $X11 $imm; Add_Reg $X19 $X22 $X11
              rr=(); for r in ${FPROMO[$CURF]:-}; do rr=($r "${rr[@]}"); done
              for r in "${rr[@]}"; do Ldr_Post $r $XSP 16; done
              # Keep CURF for alternate return blocks in the same function.
              Ldr_Post $X22 $XSP 16; pc=$((pc+5));;
        0x37) imm=$(s32 $((CODE0+pc+1))); vpush "L$imm"; pc=$((pc+5));;
        0x38) v=$(b32 $((CODE0+pc+1))); vpush "C$v"; pc=$((pc+5));;
        0x40|0x41|0x42|0x43|0x44|0x45|0x46|0x47|0x48|0x49|0x4A)
              Movz64 $X0 10 0; Jmp "api_exit"; pc=$((pc+1));;
        0x50|0x51|0x52|0x53)
              vflush
              Ldr_Post $X10 $X19 8; Ldr_Off $X9 $X19 0
              Fmov_X2D 0 $X9; Fmov_X2D 1 $X10
              case $op in
                0x50) FaddD 0 0 1;; 0x51) FsubD 0 0 1;;
                0x52) FmulD 0 0 1;; 0x53) FdivD 0 0 1;; esac
              Fmov_D2X $X9 0
              Str_Off $X9 $X19 0; pc=$((pc+1));;
        0x54|0x55|0x56|0x57|0x58|0x59)
              vflush
              Ldr_Post $X10 $X19 8; Ldr_Off $X9 $X19 0
              Fmov_X2D 0 $X9; Fmov_X2D 1 $X10
              Fcmp 0 1
              case $op in
                0x54) Cset $X9 $CC_EQ;;
                0x55) Cset $X9 $CC_NE;;
                0x56) Cset $X9 $CC_MI;;
                0x57) Cset $X9 $CC_MI; Cset $X10 $CC_EQ; Orr_Reg $X9 $X9 $X10;;
                0x58) Cset $X9 $CC_GT;;
                0x59) Cset $X9 $CC_GE;; esac
              Str_Off $X9 $X19 0; pc=$((pc+1));;
        0x5A) vflush
              Ldr_Off $X9 $X19 0; Scvtf 0 $X9; Fmov_D2X $X9 0
              Str_Off $X9 $X19 0; pc=$((pc+1));;
        0x5B) vflush
              Ldr_Off $X9 $X19 0; Fmov_X2D 0 $X9; Fcvtzs $X9 0
              Str_Off $X9 $X19 0; pc=$((pc+1));;
        *)    echo "nla64so: unknown op $op @pc=$pc" >&2
              Movz64 $X0 4 0; Jmp "api_exit"; pc=$((pc+1));;
    esac
    # инвариант: VS[0..VD) все установлены
    for ((vi=0;vi<VD;vi++)); do
        [[ -z ${VS[$vi]:-} ]] && { echo "HOLE@$vi VD=$VD pc=$pc VS=${VS[*]}" >&2; break; }
    done
done
vflush; L "pc_$CSZ"; Movz64 $X0 0 0; Jmp "api_exit"
