# gen_asm.ps1 — пишет asm.nb: АССЕМБЛЕР НА БАЙТКОДЕ.
# prog.nbt (мнемоники, метки, .data, str/dq/db, операторы) -> prog.nb.
# ОДИН проход парсинга, два прогона: pass1 считает и метки, pass2 эмитит.
param([string]$Out = "asm.nb")

. $PSScriptRoot\x64.ps1

# ---------- данные ----------
$DATA = [System.Collections.Generic.List[byte]]::new()
function DB { param([int[]]$v) foreach($x in $v){ $DATA.Add([byte]($x -band 0xFF)) } }
function DS { param([string]$s) DB ([Text.Encoding]::ASCII.GetBytes($s)) }
function SLOT { param([string]$n) $script:OFF[$n] = $DATA.Count; DB (@(0)*8) }
$script:OFF = @{}
function OFF { param([string]$n) $script:OFF[$n] }

$SLOTS = @(
    'SRC','END','FPTR','FSZ',
    'CBU','DBU','OUT','OPO','SYM','NS',
    'CP','DP','CS','DS2','IND','PASS','EH',
    'TP','TL','E','REC','OPB','NX',
    'AP','AL','NP','NL','SP','SL',
    'FN_I','FN_P','FN_L',
    'SQ_A','SQ_AL','SQ_B','SQ_BL','SQ_I',
    'SF_I','SF_R',
    'AH_I','PH_I','PH_V',
    'C32_V','C32_I','C64_V','C64_I',
    'D64_V','D64_I','EM_I','EM_J','EM_L'
)
foreach($s in $SLOTS){ SLOT $s }

$OFF_IN   = $DATA.Count; DS "in.nbt`0"
$OFF_OUTN = $DATA.Count; DS "out.nb`0"
$OFF_DIG  = $DATA.Count; DS "0123456789ABCDEF"
$OFF_DATA = $DATA.Count; DS ".data"
$OFF_STR  = $DATA.Count; DS "str"
$OFF_DQ   = $DATA.Count; DS "dq"
$OFF_DB   = $DATA.Count; DS "db"
$OFF_IF   = $DATA.Count; DS "if"
$OFF_GOTO = $DATA.Count; DS "goto"
$OFF_PRN  = $DATA.Count; DS "prn"
$OFF_PINT = $DATA.Count; DS "pint"
$OFF_GEN  = $DATA.Count; DS "; prog.nb by asm.nb`n"

# таблица мнемоник: {op u8, nameoff u32, namelen u8, opsize u8, macro u8}
$OPS_T = @(
    @(0x00,'halt',0,0), @(0x01,'pushi',8,0), @(0x02,'pushb',1,0), @(0x03,'pushd',4,0),
    @(0x04,'pop',0,0),  @(0x05,'dup',0,0),   @(0x06,'swap',0,0),  @(0x07,'over',0,0),
    @(0x10,'add',0,0),  @(0x11,'sub',0,0),   @(0x12,'mul',0,0),   @(0x13,'div',0,0),
    @(0x14,'mod',0,0),  @(0x15,'neg',0,0),   @(0x16,'and',0,0),   @(0x17,'or',0,0),
    @(0x18,'xor',0,0),  @(0x19,'not',0,0),   @(0x1A,'eq',0,0),    @(0x1B,'ne',0,0),
    @(0x1C,'lt',0,0),   @(0x1D,'le',0,0),    @(0x1E,'gt',0,0),    @(0x1F,'ge',0,0),
    @(0x20,'jmp',4,0),  @(0x21,'jz',4,0),    @(0x22,'jnz',4,0),   @(0x23,'call',4,0),
    @(0x24,'ret',0,0),  @(0x28,'ld8',0,0),   @(0x29,'ld64',0,0),  @(0x2A,'st8',0,0),
    @(0x2B,'st64',0,0), @(0x2C,'ld32',0,0),  @(0x2D,'st32',0,0), @(0x2E,'ld16',0,0),
    @(0x2F,'st16',0,0),
    @(0x30,'sys',1,0),   @(0x31,'shl',0,0),
    @(0x32,'shr',0,0), @(0x33,'enter',4,0), @(0x34,'ldf',4,0),  @(0x35,'stf',4,0),   @(0x36,'leave',4,0),
    @(0x37,'lea',4,0),   @(0x38,'pusha',4,0),
    @(0x40,'outb',0,0), @(0x41,'outd',0,0), @(0x42,'inb',0,0),  @(0x43,'ind',0,0),
    @(0x4B,'outw',0,0),
    @(0x44,'cli',0,0),  @(0x45,'sti',0,0),  @(0x46,'hlt',0,0),
    @(0x47,'lidt',0,0), @(0x48,'lgdt',0,0), @(0x49,'int',1,0),  @(0x4A,'iret',0,0),
    @(0x50,'fadd',0,0), @(0x51,'fsub',0,0), @(0x52,'fmul',0,0), @(0x53,'fdiv',0,0),
    @(0x54,'feq',0,0),  @(0x55,'fne',0,0),  @(0x56,'flt',0,0),  @(0x57,'fle',0,0),
    @(0x58,'fgt',0,0),  @(0x59,'fge',0,0),  @(0x5A,'i2f',0,0),  @(0x5B,'f2i',0,0),
    @(0x00,'ld',5,1),   @(0x00,'st',5,2)
)
$nmoff = @{}
foreach($t in $OPS_T){ $nmoff[$t[1]] = $DATA.Count; DS $t[1] }
$OFF_TAB = $DATA.Count
foreach($t in $OPS_T){
    DB $t[0]
    for($i=0;$i -lt 4;$i++){ DB (($nmoff[$t[1]] -shr (8*$i)) -band 0xFF) }
    DB $t[1].Length; DB $t[2]; DB $t[3]
}
$OFF_TABE = $DATA.Count

# ---------- код ----------
$lines = [System.Collections.Generic.List[object]]::new()
function I { param([string]$note,[scriptblock]$emit)
    $s = Pos; & $emit; $script:lines.Add(@{p=$s; n=$note}) }
function PV { param([string]$n) U8 0x03; U32 (OFF $n) }
function GET { param([string]$n) PV $n; U8 0x29 }
function PUT { param([string]$n) PV $n; U8 0x2B }

# ============================================================
#  MAIN
# ============================================================
I "pushd prog.nbt"    { U8 0x03; U32 $OFF_IN }
I "sys fread"         { U8 0x30,5 }
I "FSZ=size"          { PUT "FSZ" }
I "FPTR=ptr"          { PUT "FPTR" }
I "alloc cbuf"        { U8 0x01; U64 0x80000; U8 0x30,3; PUT "CBU" }
I "alloc dbuf"        { U8 0x01; U64 0x80000; U8 0x30,3; PUT "DBU" }
I "alloc out"         { U8 0x01; U64 0x200000; U8 0x30,3; PUT "OUT" }
I "alloc sym"         { U8 0x01; U64 0x40000; U8 0x30,3; PUT "SYM" }
I "SRC=ptr"           { GET "FPTR"; PUT "SRC" }
I "END=ptr+size"      { GET "FPTR"; GET "FSZ"; U8 0x10; PUT "END" }
I "OPO=0"             { U8 0x02,0; PUT "OPO" }
I "NS=0"              { U8 0x02,0; PUT "NS" }
I "CP=0"              { U8 0x02,0; PUT "CP" }
I "DP=0"              { U8 0x02,0; PUT "DP" }
I "IND=0"             { U8 0x02,0; PUT "IND" }
I "PASS=1"            { U8 0x02,1; PUT "PASS" }
I "call parse"        { U8 0x23; Rel32 "parse" }
I "CS=CP"             { GET "CP"; PUT "CS" }
I "DS2=DP"            { GET "DP"; PUT "DS2" }
I "SRC=FPTR"          { GET "FPTR"; PUT "SRC" }
I "CP=0"              { U8 0x02,0; PUT "CP" }
I "DP=0"              { U8 0x02,0; PUT "DP" }
I "IND=0"             { U8 0x02,0; PUT "IND" }
I "PASS=0"            { U8 0x02,0; PUT "PASS" }
I "call parse"        { U8 0x23; Rel32 "parse" }
I "jmp emit"          { U8 0x20; Rel32 "emit" }

L "badop"
I "badop: exit 9"     { U8 0x02,9; U8 0x30,0 }

# ============================================================
#  parse: пока есть вход — парсим
# ============================================================
L "parse"
L "pl"
I "pl: ntok"          { U8 0x23; Rel32 "ntok" }                # [tp,tl]
I "  TL=tl"           { PUT "TL" }
I "  TP=tp"           { PUT "TP" }
I "  tl==0?"          { GET "TL"; U8 0x21; Rel32 "pret" }      # EOF
I "  tp==0?"          { GET "TP"; U8 0x21; Rel32 "pl" }        # EOL -> пропуск
# .data?
I "  last==':'?"      { GET "TP"; GET "TL"; U8 0x10; U8 0x02,1; U8 0x11; U8 0x28; U8 0x02,58; U8 0x1A; U8 0x21; Rel32 "plnolb" }
I "  PASS?"           { GET "PASS"; U8 0x21; Rel32 "pl" }       # pass2 — пропуск присваиваний
I "  symadd"          { GET "TP"; GET "TL"; U8 0x02,1; U8 0x11; GET "IND"; GET "IND"; U8 0x21; Rel32 "plcp"; GET "DP"; U8 0x20; Rel32 "plof"; L "plcp"; GET "CP"; L "plof"; U8 0x23; Rel32 "symadd" }
I "  jmp pl"          { U8 0x20; Rel32 "pl" }
L "plnolb"
# .data?
I "  tp,tl"           { GET "TP"; GET "TL" }
I "  .data"           { U8 0x03; U32 $OFF_DATA; U8 0x02,5 }
I "  streq"           { U8 0x23; Rel32 "streq" }
I "  jz plnod"        { U8 0x21; Rel32 "plnod" }
I "  IND=1"           { U8 0x02,1; PUT "IND"; U8 0x20; Rel32 "pl" }
L "plnod"
I "  IND?"            { GET "IND"; U8 0x22; Rel32 "pdat" }
# === разбор строк ===
# ключевые слова: if/goto/prn/pint
I "  'if'?"           { GET "TP"; GET "TL"; U8 0x03; U32 $OFF_IF; U8 0x02,2; U8 0x23; Rel32 "streq"; U8 0x22; Rel32 "pif" }
I "  'goto'?"         { GET "TP"; GET "TL"; U8 0x03; U32 $OFF_GOTO; U8 0x02,4; U8 0x23; Rel32 "streq"; U8 0x22; Rel32 "pgoto" }
I "  'prn'?"          { GET "TP"; GET "TL"; U8 0x03; U32 $OFF_PRN; U8 0x02,3; U8 0x23; Rel32 "streq"; U8 0x22; Rel32 "pprn" }
I "  'pint'?"         { GET "TP"; GET "TL"; U8 0x03; U32 $OFF_PINT; U8 0x02,4; U8 0x23; Rel32 "streq"; U8 0x22; Rel32 "ppint" }
# присваивание?
I "  findnm"          { GET "TP"; GET "TL"; U8 0x23; Rel32 "findnm" }
I "  dup;0?"          { U8 0x05; U8 0x21; Rel32 "pasg" }       # не мнемоника — присваивание
I "  E=e"             { PUT "E" }
I "  macro?"          { GET "E"; U8 0x02,7; U8 0x10; U8 0x28; U8 0x22; Rel32 "pmac" }
I "  cput8 op"        { GET "E"; U8 0x28; U8 0x23; Rel32 "cput8" }
I "  opsz=[E+6]"      { GET "E"; U8 0x02,6; U8 0x10; U8 0x28; U8 0x21; Rel32 "pl" }
I "  ntok operand"    { U8 0x23; Rel32 "ntok" }
I "  AL=al"           { PUT "AL" }
I "  AP=ap"           { PUT "AP" }
I "  REC=op"          { GET "E"; U8 0x28; PUT "REC" }
I "  op>0x1F&<0x24?"  { GET "REC"; U8 0x02,0x1F; U8 0x1E; GET "REC"; U8 0x02,0x24; U8 0x1C; U8 0x16 }
I "  jz popd"         { U8 0x21; Rel32 "popd" }
I "  resrel;cput32"   { U8 0x23; Rel32 "resrel"; U8 0x23; Rel32 "cput32" }
I "  jmp pl"          { U8 0x20; Rel32 "pl" }
L "popd"
I "  op==pushd?"      { GET "E"; U8 0x28; U8 0x02,3; U8 0x1A }
I "  jz pf32"         { U8 0x21; Rel32 "pf32" }
I "  respd;cput32"    { U8 0x23; Rel32 "respd"; U8 0x23; Rel32 "cput32" }
I "  jmp pl"          { U8 0x20; Rel32 "pl" }
L "pf32"
I "  op>=0x33&<=0x37?"{ GET "REC"; U8 0x02,0x33; U8 0x1F; GET "REC"; U8 0x02,0x37; U8 0x1D; U8 0x16 }
I "  jz ppa"          { U8 0x21; Rel32 "ppa" }
I "  phex;cput32"     { GET "AP"; GET "AL"; U8 0x23; Rel32 "phex"; U8 0x23; Rel32 "cput32" }
I "  jmp pl"          { U8 0x20; Rel32 "pl" }
L "ppa"
I "  op==pusha?"      { GET "REC"; U8 0x02,0x38; U8 0x1A }
I "  jz poth"         { U8 0x21; Rel32 "poth" }
I "  respd;cput32"    { U8 0x23; Rel32 "respd"; U8 0x23; Rel32 "cput32" }
I "  jmp pl"          { U8 0x20; Rel32 "pl" }
L "poth"
I "  op==pushi?"      { GET "E"; U8 0x28; U8 0x02,1; U8 0x1A }
I "  jz pb8"          { U8 0x21; Rel32 "pb8" }
I "  phex;cput64"     { GET "AP"; GET "AL"; U8 0x23; Rel32 "phex"; U8 0x23; Rel32 "cput64" }
I "  jmp pl"          { U8 0x20; Rel32 "pl" }
L "pb8"
I "  phex;cput8"      { GET "AP"; GET "AL"; U8 0x23; Rel32 "phex"; U8 0x23; Rel32 "cput8" }
I "  jmp pl"          { U8 0x20; Rel32 "pl" }
# алиасы: ld x = pushd x;ld64, st x = pushd x;st64
L "pmac"
I "pmac: ntok arg"    { U8 0x23; Rel32 "ntok" }
I "  AL=al"           { PUT "AL" }
I "  AP=ap"           { PUT "AP" }
I "  cput8 pushd"     { U8 0x02,3; U8 0x23; Rel32 "cput8" }
I "  respd;cput32"    { U8 0x23; Rel32 "respd"; U8 0x23; Rel32 "cput32" }
I "  ld?"             { GET "E"; U8 0x02,7; U8 0x10; U8 0x28; U8 0x02,1; U8 0x1A; U8 0x21; Rel32 "pmst" }
I "  cput8 ld64"      { U8 0x02,0x29; U8 0x23; Rel32 "cput8"; U8 0x20; Rel32 "pl" }
L "pmst"
I "  cput8 st64"      { U8 0x02,0x2B; U8 0x23; Rel32 "cput8"; U8 0x20; Rel32 "pl" }
# присваивание: name = t1 op t2 op t3 ...
L "pasg"
I "pasg: skip '='"    { U8 0x23; Rel32 "ntok"; U8 0x04; U8 0x04 }
I "  first term"      { U8 0x23; Rel32 "ntok"; PUT "AL"; PUT "AP"; U8 0x23; Rel32 "eterm" }
L "aloop"
I "aloop: next"       { U8 0x23; Rel32 "ntok"; PUT "AL"; PUT "AP" }
I "  eol/eof?"        { GET "AL"; U8 0x21; Rel32 "afin"; GET "AP"; U8 0x21; Rel32 "afin" }
I "  op->OPB"         { GET "AP"; GET "AL"; U8 0x23; Rel32 "xop"; PUT "OPB" }
I "  next term"       { U8 0x23; Rel32 "ntok"; PUT "AL"; PUT "AP"; U8 0x23; Rel32 "eterm" }
I "  emit op"         { GET "OPB"; U8 0x23; Rel32 "cput8" }
I "  jmp aloop"       { U8 0x20; Rel32 "aloop" }
L "afin"
I "afin: st name"     { GET "TP"; GET "TL"; U8 0x23; Rel32 "stnam" }
I "  jmp pl"          { U8 0x20; Rel32 "pl" }
# if t1 op t2 goto L
L "pif"
I "pif: term1"        { U8 0x23; Rel32 "ntok"; PUT "AL"; PUT "AP"; U8 0x23; Rel32 "eterm" }
I "  op->OPB"         { U8 0x23; Rel32 "ntok"; U8 0x23; Rel32 "ifop"; PUT "OPB" }
I "  term2"           { U8 0x23; Rel32 "ntok"; PUT "AL"; PUT "AP"; U8 0x23; Rel32 "eterm" }
I "  skip 'goto'"     { U8 0x23; Rel32 "ntok"; U8 0x04; U8 0x04 }
I "  label"           { U8 0x23; Rel32 "ntok"; PUT "AL"; PUT "AP" }
I "  cput8 cmp"       { GET "OPB"; U8 0x23; Rel32 "cput8" }
I "  jnz"             { U8 0x02,0x22; U8 0x23; Rel32 "cput8" }
I "  resrel;cput32"   { U8 0x23; Rel32 "resrel"; U8 0x23; Rel32 "cput32" }
I "  jmp pl"          { U8 0x20; Rel32 "pl" }
# goto L
L "pgoto"
I "pgoto: label"      { U8 0x23; Rel32 "ntok"; PUT "AL"; PUT "AP" }
I "  cput8 jmp"       { U8 0x02,0x20; U8 0x23; Rel32 "cput8" }
I "  resrel;cput32"   { U8 0x23; Rel32 "resrel"; U8 0x23; Rel32 "cput32" }
I "  jmp pl"          { U8 0x20; Rel32 "pl" }
# prn name — запись в str-таблицу (next_off - off - 1)
L "pprn"
I "pprn: name"        { U8 0x23; Rel32 "ntok"; PUT "AL"; PUT "AP" }
I "  symfind"         { GET "AP"; GET "AL"; U8 0x23; Rel32 "symfind" }
I "  dup;0?"          { U8 0x05; U8 0x21; Rel32 "prnf" }
I "  REC=r"           { PUT "REC" }
I "  off=[r+24]"      { GET "REC"; U8 0x02,24; U8 0x10; U8 0x29; PUT "SP" }   # SP=off
I "  nx=r+32"         { GET "REC"; U8 0x02,32; U8 0x10; PUT "NX" }
I "  nx<sym_end?"     { GET "NX"; GET "NS"; U8 0x02,5; U8 0x31; GET "SYM"; U8 0x10; U8 0x1C; U8 0x21; Rel32 "prlast" }
I "  next=[nx+24]"    { GET "NX"; U8 0x02,24; U8 0x10; U8 0x29; U8 0x20; Rel32 "prlen" }
L "prlast"
I "  next=DS2"        { GET "DS2" }
L "prlen"
I "  len=nx-off-k"    { GET "SP"; U8 0x11; GET "REC"; U8 0x02,16; U8 0x10; U8 0x29; U8 0x02,1; U8 0x1A; U8 0x11; PUT "SL" }
I "  pushd off"       { U8 0x02,3; U8 0x23; Rel32 "cput8"; GET "SP"; U8 0x23; Rel32 "cput32" }
I "  pushi len"       { U8 0x02,1; U8 0x23; Rel32 "cput8"; GET "SL"; U8 0x23; Rel32 "cput64" }
I "  sys 1"           { U8 0x02,0x30; U8 0x23; Rel32 "cput8"; U8 0x02,1; U8 0x23; Rel32 "cput8" }
I "  jmp pl"          { U8 0x20; Rel32 "pl" }
L "prnf"
I "prnf: pop;PASS?"   { U8 0x04; GET "PASS"; U8 0x21; Rel32 "badop" }
I "  zeros 16B"       { U8 0x02,3; U8 0x23; Rel32 "cput8"; U8 0x02,0; U8 0x23; Rel32 "cput32"; U8 0x02,1; U8 0x23; Rel32 "cput8"; U8 0x02,0; U8 0x23; Rel32 "cput64"; U8 0x02,0x30; U8 0x23; Rel32 "cput8"; U8 0x02,1; U8 0x23; Rel32 "cput8"; U8 0x20; Rel32 "pl" }
# pint x
L "ppint"
I "ppint: term"       { U8 0x23; Rel32 "ntok"; PUT "AL"; PUT "AP"; U8 0x23; Rel32 "eterm" }
I "  sys 2"           { U8 0x02,0x30; U8 0x23; Rel32 "cput8"; U8 0x02,2; U8 0x23; Rel32 "cput8" }
I "  jmp pl"          { U8 0x20; Rel32 "pl" }
# === данные ===
L "pdat"
I "pdat: 'str'?"      { GET "TP"; GET "TL"; U8 0x03; U32 $OFF_STR; U8 0x02,3; U8 0x23; Rel32 "streq"; U8 0x22; Rel32 "pdstr" }
I "  'dq'?"           { GET "TP"; GET "TL"; U8 0x03; U32 $OFF_DQ; U8 0x02,2; U8 0x23; Rel32 "streq"; U8 0x22; Rel32 "pddq" }
I "  'db'?"           { GET "TP"; GET "TL"; U8 0x03; U32 $OFF_DB; U8 0x02,2; U8 0x23; Rel32 "streq"; U8 0x22; Rel32 "pddb" }
I "  ->bad"           { U8 0x20; Rel32 "badop" }
L "pdstr"
I "pdstr: kind=1"     { GET "PASS"; U8 0x21; Rel32 "pdstr2"; U8 0x02,1; GET "SYM"; GET "NS"; U8 0x02,1; U8 0x11; U8 0x02,5; U8 0x31; U8 0x10; U8 0x02,16; U8 0x10; U8 0x2B; L "pdstr2" }
I "  strlit"          { U8 0x23; Rel32 "strlit" }              # [sp,sl]
I "  SL=sl"           { PUT "SL" }
I "  SP=sp"           { PUT "SP" }
I "  i=0"             { U8 0x02,0; PUT "EM_I" }
L "pds"
I "pds: i<sl?"        { GET "EM_I"; GET "SL"; U8 0x1C; U8 0x21; Rel32 "pdsd" }
I "  dput8(sp[i])"    { GET "SP"; GET "EM_I"; U8 0x10; U8 0x28; U8 0x23; Rel32 "dput8" }
I "  i++"             { GET "EM_I"; U8 0x02,1; U8 0x10; PUT "EM_I"; U8 0x20; Rel32 "pds" }
L "pdsd"
I "  dput8(0)"        { U8 0x02,0; U8 0x23; Rel32 "dput8" }
I "  jmp pl"          { U8 0x20; Rel32 "pl" }
L "pddq"
I "pddq: kind=2"      { GET "PASS"; U8 0x21; Rel32 "pddq2"; U8 0x02,2; GET "SYM"; GET "NS"; U8 0x02,1; U8 0x11; U8 0x02,5; U8 0x31; U8 0x10; U8 0x02,16; U8 0x10; U8 0x2B; L "pddq2" }
L "pdql"
I "  ntok"            { U8 0x23; Rel32 "ntok" }
I "  tp==0?->pl"      { U8 0x07; U8 0x02,0; U8 0x1A; U8 0x22; Rel32 "pl" }
I "  phex;dput64"     { U8 0x23; Rel32 "phex"; U8 0x23; Rel32 "dput64" }
I "  jmp pdql"        { U8 0x20; Rel32 "pdql" }
L "pddb"
I "pddb: kind=3"      { GET "PASS"; U8 0x21; Rel32 "pddb2"; U8 0x02,3; GET "SYM"; GET "NS"; U8 0x02,1; U8 0x11; U8 0x02,5; U8 0x31; U8 0x10; U8 0x02,16; U8 0x10; U8 0x2B; L "pddb2" }
L "pdbl"
I "  ntok"            { U8 0x23; Rel32 "ntok" }
I "  tp==0?->pl"      { U8 0x07; U8 0x02,0; U8 0x1A; U8 0x22; Rel32 "pl" }
I "  phex;dput8"      { U8 0x23; Rel32 "phex"; U8 0x23; Rel32 "dput8" }
I "  jmp pdbl"        { U8 0x20; Rel32 "pdbl" }
L "pret"
I "pret: ret"         { U8 0x24 }

# ============================================================
#  присваивание
# ============================================================

# eterm: [AP,AL] один терм: '#hex' -> pushb/pushi; имя -> ld x (6б).
# pass1: имена не разрешены -> считаем длину, эмит 6б нулей.
L "eterm"
I "eterm: [AP]=='#'?" { GET "AP"; U8 0x28; U8 0x02,35; U8 0x1A; U8 0x22; Rel32 "etnum" }
I "  symfind"         { GET "AP"; GET "AL"; U8 0x23; Rel32 "symfind" }
I "  dup;0?"          { U8 0x05; U8 0x21; Rel32 "etfwd" }
I "  pushd off"       { U8 0x02,24; U8 0x10; U8 0x29; PUT "SP"; U8 0x02,3; U8 0x23; Rel32 "cput8"; GET "SP"; U8 0x23; Rel32 "cput32" }
I "  ld64"            { U8 0x02,0x29; U8 0x23; Rel32 "cput8"; U8 0x24 }
L "etfwd"
I "etfwd: pop;PASS?"  { U8 0x04; GET "PASS"; U8 0x21; Rel32 "badop" }
I "  zeros 6B"        { U8 0x02,3; U8 0x23; Rel32 "cput8"; U8 0x02,0; U8 0x23; Rel32 "cput32"; U8 0x02,0x29; U8 0x23; Rel32 "cput8"; U8 0x24 }
L "etnum"
I "etnum: phex +1"    { GET "AP"; U8 0x02,1; U8 0x10; GET "AL"; U8 0x02,1; U8 0x11; U8 0x23; Rel32 "phex"; PUT "SP" }
I "  <=127?"          { GET "SP"; U8 0x02,0x7F; U8 0x1E; U8 0x22; Rel32 "etbig" }
I "  pushb"           { U8 0x02,2; U8 0x23; Rel32 "cput8"; GET "SP"; U8 0x23; Rel32 "cput8"; U8 0x24 }
L "etbig"
I "etbig: pushi"      { U8 0x02,1; U8 0x23; Rel32 "cput8"; GET "SP"; U8 0x23; Rel32 "cput64"; U8 0x24 }

# stnam: [TP,TL] эмит st name = pushd off + st64
L "stnam"
I "stnam: symfind"    { U8 0x23; Rel32 "symfind" }             # имя [tp,tl] ещё не создано
I "  dup;0?"          { U8 0x05; U8 0x21; Rel32 "stnf" }
I "  pushd off"       { U8 0x02,24; U8 0x10; U8 0x29; PUT "SP"; U8 0x02,3; U8 0x23; Rel32 "cput8"; GET "SP"; U8 0x23; Rel32 "cput32" }
I "  st64"            { U8 0x02,0x2B; U8 0x23; Rel32 "cput8"; U8 0x24 }
L "stnf"
I "stnf: pop;PASS?"   { U8 0x04; GET "PASS"; U8 0x21; Rel32 "badop" }
I "  zeros 6B"        { U8 0x02,3; U8 0x23; Rel32 "cput8"; U8 0x02,0; U8 0x23; Rel32 "cput32"; U8 0x02,0x2B; U8 0x23; Rel32 "cput8"; U8 0x24 }

# xop: [tp,tl] -> opbyte  (операторы: +-*/%&|^<<>>)
L "xop"
I "xop: c=[tp]"       { U8 0x07; U8 0x28; PUT "REC" }           # REC=символ оператора
I "  len==2?"         { U8 0x02,2; U8 0x1A; U8 0x21; Rel32 "xop1" }
I "  c2=[tp+1]"       { U8 0x02,1; U8 0x10; U8 0x28; PUT "SP" } # SP=второй
I "  '<<'?"           { GET "REC"; U8 0x02,60; U8 0x1A; GET "SP"; U8 0x02,60; U8 0x1A; U8 0x16; U8 0x21; Rel32 "xshr" }
I "  shl"             { U8 0x02,0x31; U8 0x24 }
L "xshr"
I "xshr: shr"         { U8 0x02,0x32; U8 0x24 }
L "xop1"
I "xop1: '+'?"        { GET "REC"; U8 0x02,43; U8 0x1A; U8 0x21; Rel32 "xo_s"; U8 0x04; U8 0x02,0x10; U8 0x24 }
L "xo_s"
I "  '-'?"            { GET "REC"; U8 0x02,45; U8 0x1A; U8 0x21; Rel32 "xo_m"; U8 0x04; U8 0x02,0x11; U8 0x24 }
L "xo_m"
I "  '*'?"            { GET "REC"; U8 0x02,42; U8 0x1A; U8 0x21; Rel32 "xo_d"; U8 0x04; U8 0x02,0x12; U8 0x24 }
L "xo_d"
I "  '/'?"            { GET "REC"; U8 0x02,47; U8 0x1A; U8 0x21; Rel32 "xo_md"; U8 0x04; U8 0x02,0x13; U8 0x24 }
L "xo_md"
I "  '%'?"            { GET "REC"; U8 0x02,37; U8 0x1A; U8 0x21; Rel32 "xo_a"; U8 0x04; U8 0x02,0x14; U8 0x24 }
L "xo_a"
I "  '&'?"            { GET "REC"; U8 0x02,38; U8 0x1A; U8 0x21; Rel32 "xo_o"; U8 0x04; U8 0x02,0x16; U8 0x24 }
L "xo_o"
I "  '|'?"            { GET "REC"; U8 0x02,124; U8 0x1A; U8 0x21; Rel32 "xo_x"; U8 0x04; U8 0x02,0x17; U8 0x24 }
L "xo_x"
I "  '^'?"            { GET "REC"; U8 0x02,94; U8 0x1A; U8 0x21; Rel32 "xo_bad"; U8 0x04; U8 0x02,0x18; U8 0x24 }
L "xo_bad"
I "xo_bad: exit 9"    { U8 0x02,9; U8 0x30,0 }

# ifop: [tp,tl] -> opbyte  (< > <= >= == !=)
L "ifop"
I "ifop: c=[tp]"      { U8 0x07; U8 0x28; PUT "REC" }
I "  len==2?"         { U8 0x02,2; U8 0x1A; U8 0x21; Rel32 "if1" }
I "  c2=[tp+1]"       { U8 0x02,1; U8 0x10; U8 0x28; PUT "SP" }
I "  '<='?"           { GET "REC"; U8 0x02,60; U8 0x1A; GET "SP"; U8 0x02,61; U8 0x1A; U8 0x16; U8 0x21; Rel32 "ifge"; U8 0x02,0x1D; U8 0x24 }
L "ifge"
I "  '>='?"           { GET "REC"; U8 0x02,62; U8 0x1A; GET "SP"; U8 0x02,61; U8 0x1A; U8 0x16; U8 0x21; Rel32 "ifeq"; U8 0x02,0x1F; U8 0x24 }
L "ifeq"
I "  '=='?"           { GET "REC"; U8 0x02,61; U8 0x1A; GET "SP"; U8 0x02,61; U8 0x1A; U8 0x16; U8 0x21; Rel32 "ifne"; U8 0x02,0x1A; U8 0x24 }
L "ifne"
I "  '!='?"           { GET "REC"; U8 0x02,33; U8 0x1A; GET "SP"; U8 0x02,61; U8 0x1A; U8 0x16; U8 0x21; Rel32 "xo_bad"; U8 0x02,0x1B; U8 0x24 }
L "if1"
I "if1: '<'?"         { GET "REC"; U8 0x02,60; U8 0x1A; U8 0x21; Rel32 "ifgt"; U8 0x04; U8 0x02,0x1C; U8 0x24 }
L "ifgt"
I "  '>'?"            { GET "REC"; U8 0x02,62; U8 0x1A; U8 0x21; Rel32 "xo_bad"; U8 0x04; U8 0x02,0x1E; U8 0x24 }

# respd: () -> [v]   резолвит: число (off) или hex
L "respd"
I "respd: symfind"    { GET "AP"; GET "AL"; U8 0x23; Rel32 "symfind" }
I "  dup;0?"          { U8 0x05; U8 0x21; Rel32 "rpnum" }
I "  off=[r+24]"      { U8 0x02,24; U8 0x10; U8 0x29; U8 0x24 }
L "rpnum"
I "rpnum: pop;phex"   { U8 0x04; GET "AP"; GET "AL"; U8 0x23; Rel32 "phex"; U8 0x24 }

# resrel: () -> [rel32]   для переходов: off - CP - 4
L "resrel"
I "resrel: respd"     { U8 0x23; Rel32 "respd" }
I "  -CP-4"           { GET "CP"; U8 0x11; U8 0x02,4; U8 0x11; U8 0x24 }

# ntok: () -> [tp,tl]   tl==0 EOF, tp==0 EOL
L "ntok"
I "ntok: EH=0"        { U8 0x02,0; PUT "EH" }
L "ntl"
I "ntl: src<end?"     { GET "SRC"; GET "END"; U8 0x1F; U8 0x22; Rel32 "nteof" }
I "  c=[src];src++"   { GET "SRC"; U8 0x28; GET "SRC"; U8 0x02,1; U8 0x10; PUT "SRC" }
I "  c<=32?"          { U8 0x05; U8 0x02,32; U8 0x1D; U8 0x22; Rel32 "ntw" }
I "  c==';'?"         { U8 0x05; U8 0x02,59; U8 0x1A; U8 0x22; Rel32 "ntc" }
# значащий символ — а был ли перевод строки?
I "  EH?"             { U8 0x04; GET "EH"; U8 0x21; Rel32 "ntgo" }
I "  src--;EOL"       { GET "SRC"; U8 0x02,1; U8 0x11; PUT "SRC"; U8 0x02,0; U8 0x02,1; U8 0x24 }
L "ntgo"
I "ntgo: tp=src-1"    { GET "SRC"; U8 0x02,1; U8 0x11 }              # [tp]
L "nts"
I "nts: src<end?"     { GET "SRC"; GET "END"; U8 0x1F; U8 0x22; Rel32 "ntd" }
I "  c=[src]"         { GET "SRC"; U8 0x28 }
I "  c<=32?"          { U8 0x05; U8 0x02,32; U8 0x1D; U8 0x22; Rel32 "ntd2" }
I "  c==';'?"         { U8 0x02,59; U8 0x1A; U8 0x22; Rel32 "ntd3" }
I "  src++"           { GET "SRC"; U8 0x02,1; U8 0x10; PUT "SRC" }
I "  jmp nts"         { U8 0x20; Rel32 "nts" }
L "ntd2"
I "ntd2: drop c"      { U8 0x04; U8 0x20; Rel32 "ntd" }
L "ntd3"
L "ntd"
I "ntd: len=src-tp"   { GET "SRC"; U8 0x07; U8 0x11 }
I "  ret"             { U8 0x24 }
L "ntw"
I "ntw: c==10?->EH"   { U8 0x04; GET "SRC"; U8 0x02,1; U8 0x11; U8 0x28; U8 0x02,10; U8 0x1A; U8 0x21; Rel32 "ntl"; U8 0x02,1; PUT "EH"; U8 0x20; Rel32 "ntl" }
L "ntc"
I "ntc: drop c"       { U8 0x04; U8 0x02,1; PUT "EH" }
L "ntcl"
I "ntcl: src<end?"    { GET "SRC"; GET "END"; U8 0x1F; U8 0x22; Rel32 "nteof" }
I "  c=[src];src++"   { GET "SRC"; U8 0x28; GET "SRC"; U8 0x02,1; U8 0x10; PUT "SRC" }
I "  c==10?"          { U8 0x02,10; U8 0x1A; U8 0x22; Rel32 "ntl" }
I "  jmp ntcl"        { U8 0x20; Rel32 "ntcl" }
L "nteof"
I "nteof: 0,0"        { U8 0x02,0; U8 0x02,0; U8 0x24 }

# strlit: () -> [sp,sl]
L "strlit"
L "sll"
I "sll: src<end?"     { GET "SRC"; GET "END"; U8 0x1F; U8 0x22; Rel32 "slbad" }
I "  c=[src];src++"   { GET "SRC"; U8 0x28; GET "SRC"; U8 0x02,1; U8 0x10; PUT "SRC" }
I "  c<=32?"          { U8 0x05; U8 0x02,32; U8 0x1D; U8 0x22; Rel32 "slw" }
I "  c==Q?"           { U8 0x02,34; U8 0x1A; U8 0x22; Rel32 "slgo" }
I "  -> bad"          { U8 0x20; Rel32 "slbad" }
L "slw"
I "slw: drop"         { U8 0x04; U8 0x20; Rel32 "sll" }
L "slbad"
I "slbad: exit 8"     { U8 0x02,8; U8 0x30,0 }
L "slgo"
I "slgo: sp=src"      { GET "SRC"; PUT "SL" }
L "slc"
I "slc: src<end?"     { GET "SRC"; GET "END"; U8 0x1F; U8 0x22; Rel32 "slbad" }
I "  c=[src]"         { GET "SRC"; U8 0x28 }
I "  c==Q?"           { U8 0x05; U8 0x02,34; U8 0x1A; U8 0x22; Rel32 "sld" }
I "  src++"           { U8 0x04; GET "SRC"; U8 0x02,1; U8 0x10; PUT "SRC" }
I "  jmp slc"         { U8 0x20; Rel32 "slc" }
L "sld"
I "sld: drop c;src++" { U8 0x04; GET "SRC"; U8 0x02,1; U8 0x10; PUT "SRC" }
I "  sl=src-sp-1"     { GET "SRC"; GET "SL"; U8 0x11; U8 0x02,1; U8 0x11 }
I "  ret [sp,sl]"     { GET "SL"; U8 0x06; U8 0x24 }

# streq: [ap,al,bp,bl] -> [0/1]
L "streq"
I "streq: SBL=bl"     { PUT "SQ_BL" }
I "  SB=bp"           { PUT "SQ_B" }
I "  SAL=al"          { PUT "SQ_AL" }
I "  SA=ap"           { PUT "SQ_A" }
I "  al==bl?"         { GET "SQ_AL"; GET "SQ_BL"; U8 0x1A; U8 0x21; Rel32 "sq0" }
I "  i=0"             { U8 0x02,0; PUT "SQ_I" }
L "sql"
I "sql: i<al?"        { GET "SQ_I"; GET "SQ_AL"; U8 0x1C; U8 0x21; Rel32 "sq1" }
I "  a[i]==b[i]?"     { GET "SQ_A"; GET "SQ_I"; U8 0x10; U8 0x28; GET "SQ_B"; GET "SQ_I"; U8 0x10; U8 0x28; U8 0x1A; U8 0x21; Rel32 "sq0" }
I "  i++"             { GET "SQ_I"; U8 0x02,1; U8 0x10; PUT "SQ_I"; U8 0x20; Rel32 "sql" }
L "sq1"
I "sq1: 1"            { U8 0x02,1; U8 0x24 }
L "sq0"
I "sq0: 0"            { U8 0x02,0; U8 0x24 }

# findnm: [tp,tl] -> [e|0]
L "findnm"
I "findnm: FN_L=tl"   { PUT "FN_L" }
I "  FN_P=tp"         { PUT "FN_P" }
I "  p=TAB"           { U8 0x03; U32 $OFF_TAB }
L "fnl"
I "fnl: p<TABE?"      { U8 0x05; U8 0x03; U32 $OFF_TABE; U8 0x1C; U8 0x21; Rel32 "fn0" }
I "  namelen==tl?"    { U8 0x05; U8 0x02,5; U8 0x10; U8 0x28; GET "FN_L"; U8 0x1A; U8 0x21; Rel32 "fnn" }
I "  E=p"             { U8 0x05; PUT "E" }
I "  nameptr"         { U8 0x02,1; U8 0x10; U8 0x2C; U8 0x03; U32 0; U8 0x10 }
I "  nameptr->NL"     { PUT "NL" }
I "  p back"          { GET "E" }
I "  streq"           { GET "FN_P"; GET "FN_L"; GET "NL"; GET "FN_L"; U8 0x23; Rel32 "streq" }
I "  jz fnn"          { U8 0x21; Rel32 "fnn" }
I "  pop;ret E"       { U8 0x04; GET "E"; U8 0x24 }
L "fnn"
I "fnn: p+=8"         { U8 0x02,8; U8 0x10; U8 0x20; Rel32 "fnl" }
L "fn0"
I "fn0: pop;0"        { U8 0x04; U8 0x02,0; U8 0x24 }

# symadd: [ptr,len,isd,off] -> []
L "symadd"
I "symadd: off->REC"  { PUT "REC" }
I "  isd->SF_R"       { PUT "SF_R" }
I "  len->SL"         { PUT "SL" }
I "  ptr->SP"         { PUT "SP" }
I "  rec=SYM+NS*32"   { GET "NS"; U8 0x02,5; U8 0x31; GET "SYM"; U8 0x10; PUT "SF_I" }
I "  rec[0]=ptr"      { GET "SP"; GET "SF_I"; U8 0x2B }
I "  rec[8]=len"      { GET "SL"; GET "SF_I"; U8 0x02,8; U8 0x10; U8 0x2B }
I "  rec[16]=isd"     { GET "SF_R"; GET "SF_I"; U8 0x02,16; U8 0x10; U8 0x2B }
I "  rec[24]=off"     { GET "REC"; GET "SF_I"; U8 0x02,24; U8 0x10; U8 0x2B }
I "  NS++"            { GET "NS"; U8 0x02,1; U8 0x10; PUT "NS" }
I "  ret"             { U8 0x24 }

# symfind: [ptr,len] -> [rec|0]
L "symfind"
I "symfind: len"      { PUT "SF_R" }
I "  ptr"             { PUT "SP" }
I "  i=0"             { U8 0x02,0; PUT "SF_I" }
L "sfl"
I "sfl: i<NS?"        { GET "SF_I"; GET "NS"; U8 0x1C; U8 0x21; Rel32 "sf0" }
I "  rec"             { GET "SF_I"; U8 0x02,5; U8 0x31; GET "SYM"; U8 0x10; PUT "REC" }
I "  len==?"          { GET "SF_R"; GET "REC"; U8 0x02,8; U8 0x10; U8 0x29; U8 0x1A; U8 0x21; Rel32 "sfn" }
I "  bytes=="         { GET "SP"; GET "SF_R"; GET "REC"; U8 0x29; GET "SF_R"; U8 0x23; Rel32 "streq"; U8 0x21; Rel32 "sfn" }
I "  ret rec"         { GET "REC"; U8 0x24 }
L "sfn"
I "sfn: i++"          { GET "SF_I"; U8 0x02,1; U8 0x10; PUT "SF_I"; U8 0x20; Rel32 "sfl" }
L "sf0"
I "sf0: 0"            { U8 0x02,0; U8 0x24 }

# allhex: [ptr,len] -> [0/1]
L "allhex"
I "allhex: len"       { PUT "SL" }
I "  ptr"             { PUT "SP" }
I "  i=0"             { U8 0x02,0; PUT "AH_I" }
L "ahl"
I "ahl: i<len?"       { GET "AH_I"; GET "SL"; U8 0x1C; U8 0x21; Rel32 "ah1" }
I "  hexval(p[i])"    { GET "SP"; GET "AH_I"; U8 0x10; U8 0x28; U8 0x23; Rel32 "hexval" }
I "  ==-1?"           { U8 0x02,0xFF; U8 0x1A; U8 0x22; Rel32 "ah0" }
I "  i++"             { GET "AH_I"; U8 0x02,1; U8 0x10; PUT "AH_I"; U8 0x20; Rel32 "ahl" }
L "ah1"
I "ah1: 1"            { U8 0x02,1; U8 0x24 }
L "ah0"
I "ah0: 0"            { U8 0x02,0; U8 0x24 }

# phex: [ptr,len] -> [v]
L "phex"
I "phex: len"         { PUT "SL" }
I "  ptr"             { PUT "SP" }
I "  v=0"             { U8 0x02,0; PUT "PH_V" }
I "  i=0"             { U8 0x02,0; PUT "PH_I" }
L "phl"
I "phl: i<len?"       { GET "PH_I"; GET "SL"; U8 0x1C; U8 0x21; Rel32 "phd" }
I "  hexval"          { GET "SP"; GET "PH_I"; U8 0x10; U8 0x28; U8 0x23; Rel32 "hexval" }
I "  v=v*16+d"        { GET "PH_V"; U8 0x02,4; U8 0x31; U8 0x10; PUT "PH_V" }
I "  i++"             { GET "PH_I"; U8 0x02,1; U8 0x10; PUT "PH_I"; U8 0x20; Rel32 "phl" }
L "phd"
I "phd: ret v"        { GET "PH_V"; U8 0x24 }

# cput8: [v] -> []
L "cput8"
I "cput8: cbu[cp]=v"  { GET "CBU"; GET "CP"; U8 0x10; U8 0x2A }
I "  cp++"            { GET "CP"; U8 0x02,1; U8 0x10; PUT "CP"; U8 0x24 }

# cput32: [v] -> []
L "cput32"
I "cput32: V=v"       { PUT "C32_V" }
I "  i=0"             { U8 0x02,0; PUT "C32_I" }
L "c3l"
I "c3l: i<4?"         { GET "C32_I"; U8 0x02,4; U8 0x1C; U8 0x21; Rel32 "c3d" }
I "  b=v>>8i&255"     { GET "C32_V"; GET "C32_I"; U8 0x02,3; U8 0x31; U8 0x32; U8 0x02,0xFF; U8 0x16 }
I "  cput8"           { U8 0x23; Rel32 "cput8" }
I "  i++"             { GET "C32_I"; U8 0x02,1; U8 0x10; PUT "C32_I"; U8 0x20; Rel32 "c3l" }
L "c3d"
I "c3d: ret"          { U8 0x24 }

# cput64: [v] -> []
L "cput64"
I "cput64: V=v"       { PUT "C64_V" }
I "  i=0"             { U8 0x02,0; PUT "C64_I" }
L "c6l"
I "c6l: i<8?"         { GET "C64_I"; U8 0x02,8; U8 0x1C; U8 0x21; Rel32 "c6d" }
I "  b=v>>8i&255"     { GET "C64_V"; GET "C64_I"; U8 0x02,3; U8 0x31; U8 0x32; U8 0x02,0xFF; U8 0x16 }
I "  cput8"           { U8 0x23; Rel32 "cput8" }
I "  i++"             { GET "C64_I"; U8 0x02,1; U8 0x10; PUT "C64_I"; U8 0x20; Rel32 "c6l" }
L "c6d"
I "c6d: ret"          { U8 0x24 }

# dput8: [v] -> []
L "dput8"
I "dput8: dbu[dp]=v"  { GET "DBU"; GET "DP"; U8 0x10; U8 0x2A }
I "  dp++"            { GET "DP"; U8 0x02,1; U8 0x10; PUT "DP"; U8 0x24 }

# dput64: [v] -> []
L "dput64"
I "dput64: V=v"       { PUT "D64_V" }
I "  i=0"             { U8 0x02,0; PUT "D64_I" }
L "d6l"
I "d6l: i<8?"         { GET "D64_I"; U8 0x02,8; U8 0x1C; U8 0x21; Rel32 "d6d" }
I "  b=v>>8i&255"     { GET "D64_V"; GET "D64_I"; U8 0x02,3; U8 0x31; U8 0x32; U8 0x02,0xFF; U8 0x16 }
I "  dput8"           { U8 0x23; Rel32 "dput8" }
I "  i++"             { GET "D64_I"; U8 0x02,1; U8 0x10; PUT "D64_I"; U8 0x20; Rel32 "d6l" }
L "d6d"
I "d6d: ret"          { U8 0x24 }

# oapp: [ptr,len] -> []
L "oapp"
I "oapp: len"         { PUT "EM_L" }
I "  ptr"             { PUT "SP" }
I "  i=0"             { U8 0x02,0; PUT "EM_I" }
L "oal"
I "oal: i<len?"       { GET "EM_I"; GET "EM_L"; U8 0x1C; U8 0x21; Rel32 "oad" }
I "  out[opo]=p[i]"   { GET "SP"; GET "EM_I"; U8 0x10; U8 0x28; GET "OUT"; GET "OPO"; U8 0x10; U8 0x2A }
I "  opo++;i++"       { GET "OPO"; U8 0x02,1; U8 0x10; PUT "OPO"; GET "EM_I"; U8 0x02,1; U8 0x10; PUT "EM_I"; U8 0x20; Rel32 "oal" }
L "oad"
I "oad: ret"          { U8 0x24 }

# ehex: [v] -> []   "XX "
L "ehex"
I "ehex: V=v"         { PUT "PH_V" }
I "  hi"              { GET "PH_V"; U8 0x02,4; U8 0x32; U8 0x02,15; U8 0x16; U8 0x03; U32 $OFF_DIG; U8 0x10; U8 0x28 }
I "  out++"           { GET "OUT"; GET "OPO"; U8 0x10; U8 0x2A; GET "OPO"; U8 0x02,1; U8 0x10; PUT "OPO" }
I "  lo"              { GET "PH_V"; U8 0x02,15; U8 0x16; U8 0x03; U32 $OFF_DIG; U8 0x10; U8 0x28 }
I "  out++"           { GET "OUT"; GET "OPO"; U8 0x10; U8 0x2A; GET "OPO"; U8 0x02,1; U8 0x10; PUT "OPO" }
I "  ' '"             { U8 0x02,32; GET "OUT"; GET "OPO"; U8 0x10; U8 0x2A; GET "OPO"; U8 0x02,1; U8 0x10; PUT "OPO" }
I "  ret"             { U8 0x24 }

# enl
L "enl"
I "enl: 10"           { U8 0x02,10; GET "OUT"; GET "OPO"; U8 0x10; U8 0x2A; GET "OPO"; U8 0x02,1; U8 0x10; PUT "OPO" }
I "  ret"             { U8 0x24 }

# hexval: [c] -> [v|-1]
L "hexval"
I "hexval: c<'0'?"    { U8 0x05; U8 0x02,48; U8 0x1C; U8 0x22; Rel32 "hv_bad" }
I "  c<='9'?"         { U8 0x05; U8 0x02,57; U8 0x1D; U8 0x22; Rel32 "hv_dig" }
I "  c|=32"           { U8 0x02,32; U8 0x17 }
I "  c'<'a'?"         { U8 0x05; U8 0x02,97; U8 0x1C; U8 0x22; Rel32 "hv_bad" }
I "  c'>'f'?"         { U8 0x05; U8 0x02,102; U8 0x1E; U8 0x22; Rel32 "hv_bad" }
I "  c'-87"           { U8 0x02,87; U8 0x11; U8 0x24 }
L "hv_dig"
I "hv_dig: c-48"      { U8 0x02,48; U8 0x11; U8 0x24 }
L "hv_bad"
I "hv_bad: -1"        { U8 0x04; U8 0x02,0xFF; U8 0x24 }

# ============================================================
#  EMIT TEXT: заголовок + hex
# ============================================================
L "emit"
I "comment"           { U8 0x03; U32 $OFF_GEN; U8 0x02,20; U8 0x23; Rel32 "oapp" }
I "ehex 4E 42 01 00"  { U8 0x02,0x4E; U8 0x23; Rel32 "ehex"; U8 0x02,0x42; U8 0x23; Rel32 "ehex"; U8 0x02,1; U8 0x23; Rel32 "ehex"; U8 0x02,0; U8 0x23; Rel32 "ehex" }
I "j=0"               { U8 0x02,0; PUT "EM_J" }
L "ehcs"
I "  j<4?"            { GET "EM_J"; U8 0x02,4; U8 0x1C; U8 0x21; Rel32 "ehds" }
I "  cs>>8j&255"      { GET "CS"; GET "EM_J"; U8 0x02,3; U8 0x31; U8 0x32; U8 0x02,0xFF; U8 0x16; U8 0x23; Rel32 "ehex" }
I "  j++"             { GET "EM_J"; U8 0x02,1; U8 0x10; PUT "EM_J"; U8 0x20; Rel32 "ehcs" }
L "ehds"
I "  j=0"             { U8 0x02,0; PUT "EM_J" }
L "ehds2"
I "  j<4?"            { GET "EM_J"; U8 0x02,4; U8 0x1C; U8 0x21; Rel32 "ehnl" }
I "  ds>>8j&255"      { GET "DS2"; GET "EM_J"; U8 0x02,3; U8 0x31; U8 0x32; U8 0x02,0xFF; U8 0x16; U8 0x23; Rel32 "ehex" }
I "  j++"             { GET "EM_J"; U8 0x02,1; U8 0x10; PUT "EM_J"; U8 0x20; Rel32 "ehds2" }
L "ehnl"
I "  enl"             { U8 0x23; Rel32 "enl" }
I "  i=0"             { U8 0x02,0; PUT "EM_I" }
L "ecd"
I "  i<CS?"           { GET "EM_I"; GET "CS"; U8 0x1C; U8 0x21; Rel32 "ecd2" }
I "  ehex(cbu[i])"    { GET "CBU"; GET "EM_I"; U8 0x10; U8 0x28; U8 0x23; Rel32 "ehex" }
I "  (i+1)%16!=0?"    { GET "EM_I"; U8 0x02,1; U8 0x10; U8 0x02,15; U8 0x16; U8 0x22; Rel32 "ecd3" }
I "  enl"             { U8 0x23; Rel32 "enl" }
L "ecd3"
I "  i++"             { GET "EM_I"; U8 0x02,1; U8 0x10; PUT "EM_I"; U8 0x20; Rel32 "ecd" }
L "ecd2"
I "  enl"             { U8 0x23; Rel32 "enl" }
I "  i=0"             { U8 0x02,0; PUT "EM_I" }
L "edd"
I "  i<DS2?"          { GET "EM_I"; GET "DS2"; U8 0x1C; U8 0x21; Rel32 "edd2" }
I "  ehex(dbu[i])"    { GET "DBU"; GET "EM_I"; U8 0x10; U8 0x28; U8 0x23; Rel32 "ehex" }
I "  (i+1)%16!=0?"    { GET "EM_I"; U8 0x02,1; U8 0x10; U8 0x02,15; U8 0x16; U8 0x22; Rel32 "edd3" }
I "  enl"             { U8 0x23; Rel32 "enl" }
L "edd3"
I "  i++"             { GET "EM_I"; U8 0x02,1; U8 0x10; PUT "EM_I"; U8 0x20; Rel32 "edd" }
L "edd2"
I "  fwrite"          { U8 0x03; U32 $OFF_OUTN; GET "OUT"; GET "OPO"; U8 0x30,4 }
I "  halt"            { U8 0x00 }

Resolve-Code -text_rva 0
$CODE = $script:C.ToArray()

# ---------- текст ----------
function HexLine { param([int[]]$bytes,[string]$note)
    $h = ($bytes | ForEach-Object { $_.ToString("X2") }) -join ' '
    return ($h.PadRight(32) + "; " + $note) }

$TXT = [System.Collections.Generic.List[string]]::new()
$TXT.Add("; asm.nb — ассемблер .nbt -> .nb, на байткоде")
$TXT.Add("")
$TXT.Add((HexLine @(0x4E,0x42,0x01,0x00) "magic 'NB' v1"))
$TXT.Add((HexLine @(for($i=0;$i -lt 4;$i++){($CODE.Count -shr (8*$i)) -band 0xFF}) "code_size = $($CODE.Count)"))
$TXT.Add((HexLine @(for($i=0;$i -lt 4;$i++){($DATA.Count -shr (8*$i)) -band 0xFF}) "data_size = $($DATA.Count)"))
$TXT.Add("")
$TXT.Add("; --- код ---")
for($i=0;$i -lt $lines.Count;$i++){
    $p = $lines[$i].p
    $e = if($i+1 -lt $lines.Count){ $lines[$i+1].p } else { $CODE.Count }
    $TXT.Add((HexLine @($CODE[$p..($e-1)]) $lines[$i].n))
}
$TXT.Add("")
$TXT.Add("; --- данные ---")
for($i=0;$i -lt $DATA.Count;$i+=16){
    $e = [Math]::Min($i+16,$DATA.Count)-1
    $TXT.Add((HexLine @($DATA[$i..$e]) "data[$i..$e]"))
}

[System.IO.File]::WriteAllText("$PSScriptRoot\$Out", ($TXT -join "`r`n") + "`r`n")
Write-Output ("asm.nb: " + $TXT.Count + " строк (код=" + $CODE.Count + " данные=" + $DATA.Count + ")")
