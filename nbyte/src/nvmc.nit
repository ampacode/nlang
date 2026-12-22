// nvmc.nit - компилятор nvm -> .nbt (написан на NIT, собирается nitc)
// pipeline: in.nvm -> nvmc -> outx.nbt -> asm.nb -> out.nb -> nbyte
// nvm = NIT + obj{поля;fn} + this.f/v.m() + p->f + else if + += -= *= /= %= ++ -- ->

var obuf;
var dobuf;
var sbufb;
var ebuf;
var op;
var dop;
var gsz;
var src;
var se;
var tbuf;                   // heap qwords {ty,off,len}
var ntok;
var tc;
var loca;
var locb;
var lop;
var argt;
var argb;
var aop;
var gtab;
var gop;
var ctab;
var cop;
var stab;
var sep_;
var otab;                   // объекты {noff,nlen,fbase,nfld,mbase,nmth}
var oop;
var ftab;                   // поля   {obase,off,len,idx}
var fop;
var mtab;                   // методы {obase,off,len}  (call = Obj$M)
var mop;
var brks[64];               // {wx,wc,wl,slen}*16
var nl_;
var nlbl;
var nargs;
var ismain;
var ismain_;
var sav_o;
var entp_;
var wl_;
var wx_;
var wc_;
var slen_;
var sbase;
var sidx;
var sbm_;
var brkd;
var swl_;
var swn_;
var swk_;
var lvd_;
var asd_;
var asm_;
var agt_;
var pid_;
var narg_;
var sarg_;
var sysn_;
var lidp_;
var lidl_;
var lkw_;
var lart_;
var gtyp_;
var gfl_;                     // gtab-флаги %16: 0 скаляр, 1 qword-массив, 2 byte-массив, 3 str
var ocur;                   // индекс текущего obj в otab (6*idx) или -1
var thisq;                  // смещение this в кадре: (nargs-1-0)*8
var styp_;                   // obj-idx lvalue при a.f / a->f / this->f (-1 = не obj)
var t;
var ewl_;
var ewp_;
var ewi_;
var ev_;
var ehi_;
var eol_;
var eop_;
var ejn_;
var ebi_;
var etv_;
var p2_;
var kl_;
var k_;
var c_;
var sc_;
var ts_;
var sqn_;
var sqb_;
var sqp_;
var sqa_;
var np_;
var nl2_;
var pcv_;
var pgf_;
var pgv_;
var impbuf;
var implen;
var impcap;
var imptab;
var impcount;
var impspecstart;
var impspeclen;

var kw2 = "fnifdo";
var kw3 = "varfornewobjprnsys";
var kw4 = "elsemainbytecasepintexitret2type";
var kw5 = "whileconstbreakfreadallocirqfn";
var kw6 = "switchreturnfwrite";
var kw7 = "default";
var kw8 = "continue";
var w_class = "class";
var w_i64 = "i64"; var w_i32 = "i32"; var w_bool = "bool";
var w_true = "true"; var w_false = "false";
var w_init = "init";
var kw3b = "ldbldwlddstbstwstdinbindclistihlt";
var kw4b = "outboutdlidtlgdtiretintroutw";

// типы токенов и id ключевых слов — чтобы код читался без таблицы
const T_ID = 1;
const T_NUM = 2;
const T_STR = 3;
const T_KW = 4;
const F_OBJ = 1099511627776;
const F_ARRAY = 549755813888;
const F_BYTE = 274877906944;
const F_BPTR = 137438953472;
const K_FN = 1;
const K_VAR = 2;
const K_CONST = 3;
const K_IF = 4;
const K_ELSE = 5;
const K_WHILE = 6;
const K_FOR = 7;
const K_DO = 8;
const K_SWITCH = 9;
const K_CASE = 10;
const K_DEFAULT = 11;
const K_RETURN = 12;
const K_BREAK = 13;
const K_CONTINUE = 14;
const K_BYTE = 15;
const K_PRN = 16;
const K_PINT = 17;
const K_ALLOC = 18;
const K_FREAD = 19;
const K_FWRITE = 20;
const K_EXIT = 21;
const K_SYS = 22;
const K_MAIN = 23;
const K_NEW = 24;
const K_OBJ = 25;
const K_LDB = 26;
const K_LDW = 27;
const K_LDD = 28;
const K_STB = 29;
const K_STW = 30;
const K_STD = 31;
const K_INB = 32;
const K_IND = 33;
const K_CLI = 34;
const K_STI = 35;
const K_HLT = 36;
const K_OUTB = 37;
const K_OUTD = 38;
const K_LIDT = 39;
const K_LGDT = 40;
const K_IRET = 41;
const K_INTR = 42;
const K_IRQFN = 43;
const K_RET2 = 44;
const K_OUTW = 45;
const K_TYPE = 46;

var w_pushd = "pushd";
var w_pushi = "pushi";
var w_pushb = "pushb";
var w_pop = "pop";
var w_dup = "dup";
var w_swap = "swap";
var w_ld8 = "ld8";
var w_ld64 = "ld64";
var w_st8 = "st8";
var w_st64 = "st64";
var w_add = "add";
var w_sub = "sub";
var w_mul = "mul";
var w_div = "div";
var w_mod = "mod";
var w_neg = "neg";
var w_not = "not";
var w_and = "and";
var w_or = "or";
var w_xor = "xor";
var w_shl = "shl";
var w_shr = "shr";
var w_lt = "lt";
var w_gt = "gt";
var w_le = "le";
var w_ge = "ge";
var w_eq = "eq";
var w_ne = "ne";
var w_jmp = "jmp";
var w_jz = "jz";
var w_jnz = "jnz";
var w_call = "call";
var w_ret = "ret";
var w_enter = "enter";
var w_enter0 = "enter 00000000";
var w_leave = "leave";
var w_halt = "halt";
var w_main = "main";
var w_entry = "__entry";
var w_sys = "sys";
var w_ldf = "ldf";
var w_stf = "stf";
var w_sys0 = "sys 00";
var w_db = "db";
var w_dq = "dq";
var w_zln = " 0";
var spc = "        ";
var w_gsz = "gsz";
var w_dod = ":";
var w_dlr = "$";
var w_ths = "this";
var w_lea = "lea";
var w_ld16 = "ld16";
var w_ld32 = "ld32";
var w_st16 = "st16";
var w_st32 = "st32";
var w_inb = "inb";
var w_ind = "ind";
var w_outb = "outb";
var w_outd = "outd";
var w_outw = "outw";
var w_cli = "cli";
var w_sti = "sti";
var w_hlt = "hlt";
var w_lidt = "lidt";
var w_lgdt = "lgdt";
var w_int = "int";
var w_iret = "iret";
var w_pusha = "pusha";
var isirq_;
var fntab; var nfn_;          // реестр имён функций для &f -> pusha
// типы языка n: примитивы и модификаторы — как строки для seq_tok
var w_int3 = "int"; var w_void4 = "void"; var w_char4 = "char";
var w_str6 = "string"; var w_argi = "__arginit"; var w_args = "__args"; var w_kws = "__kws";
var margc_; var entry_na_; var entry_wait_;
var w_pub6 = "public"; var w_priv7 = "private"; var w_prot9 = "protected"; var w_stat6 = "static";
var tyoi_;                    // тип текущего токена: -1 нет, -2 примитив, >=0 obj-idx
var tyby_;                    // примитив — byte?
var typtr_;                   // число '*' после типа (Type* — указатель)
var reqty_;                   // типизированная форма fn — типы параметров обязательны
var entry_oi; var entry_st_; var entry_np_;   // точка входа: type X { [static] void main() }
var pm_static_;               // последний модификатор static из pmods_
var isctor_;
var castby_;
var ctortab;
var gv_ty_;                   // тип текущего глобала (pgvar2): -1 примитив, >=0 obj
var sftab; var sfop;          // static-поля Type$f: {oi, noff, nlen, ty+1}

// байт из heap-указателя по байтовому индексу
fn bget(p,i){ var q; q=p[i>>3]; return (q >> ((i&7)*8)) & 255; }
fn impAppendByte(c){
    if implen>=impcap { prn("nvmc: expanded source too large"); exit(1); }
    poke8(impbuf+implen,c); implen=implen+1;
}
fn impAppend(data,start,count){
    var i;
    if implen+count>impcap { prn("nvmc: expanded source too large"); exit(1); }
    i=0; while i<count { poke8(impbuf+implen,bget(data,start+i)); implen=implen+1; i=i+1; }
}
fn impDirective(data,start,end){
    var i; var j; var c;
    i=start;
    while i<end { c=bget(data,i); if c==32 { i=i+1; } else { if c==9 { i=i+1; } else { if c==13 { i=i+1; } else { break; } } } }
    if i>=end { return 0; }
    if bget(data,i)=='/' { if i+1<end { if bget(data,i+1)=='/' { return 0; } } }
    if i+6>end { return 0; }
    if bget(data,i)!='i' { return 0; }
    if bget(data,i+1)!='m' { return 0; }
    if bget(data,i+2)!='p' { return 0; }
    if bget(data,i+3)!='o' { return 0; }
    if bget(data,i+4)!='r' { return 0; }
    if bget(data,i+5)!='t' { return 0; }
    i=i+6;
    if i<end { c=bget(data,i); if c!=32 { if c!=9 { if c!=34 { return 0; } } } }
    while i<end { c=bget(data,i); if c==32 { i=i+1; } else { if c==9 { i=i+1; } else { if c==13 { i=i+1; } else { break; } } } }
    if i>=end { return 0; }
    if bget(data,i)==34 {
        i=i+1; impspecstart=i;
        while i<end { if bget(data,i)==34 { break; } i=i+1; }
        if i>=end { return 0; }
        impspeclen=i-impspecstart; i=i+1;
    } else {
        impspecstart=i;
        while i<end { c=bget(data,i); if c==59 { break; } if c==32 { break; } if c==9 { break; } if c==13 { break; } i=i+1; }
        impspeclen=i-impspecstart;
        if impspeclen==0 { return 0; }
    }
    while i<end { c=bget(data,i); if c==32 { i=i+1; } else { if c==9 { i=i+1; } else { if c==13 { i=i+1; } else { break; } } } }
    if i>=end { return 0; }
    if bget(data,i)!=59 { return 0; }
    i=i+1;
    while i<end { c=bget(data,i); if c==32 { i=i+1; } else { if c==9 { i=i+1; } else { if c==13 { i=i+1; } else { break; } } } }
    if i<end { if bget(data,i)!='/' { return 0; } if i+1>=end { return 0; } if bget(data,i+1)!='/' { return 0; } }
    return 1;
}
fn impModule(path,pathlen,data,size){
    var q; var i; var j; var same; var pathcopy; var moduleindex; var header; var line; var end; var first; var c;
    var specstart; var speclen; var dir; var hasext; var full; var fulllen; var loaded; var loadsize;
    q=0;
    while q<impcount {
        if imptab[q*3+1]==pathlen {
            pathcopy=imptab[q*3]; same=1; j=0;
            while j<pathlen { if bget(pathcopy,j)!=bget(path,j) { same=0; break; } j=j+1; }
            if same { if imptab[q*3+2]==1 { prn("nvmc: import cycle"); exit(1); } return; }
        }
        q=q+1;
    }
    if impcount>=256 { prn("nvmc: too many imported modules"); exit(1); }
    pathcopy=alloc(pathlen+1); i=0;
    while i<pathlen { poke8(pathcopy+i,bget(path,i)); i=i+1; }
    poke8(pathcopy+pathlen,0);
    moduleindex=impcount; imptab[moduleindex*3]=pathcopy; imptab[moduleindex*3+1]=pathlen;
    imptab[moduleindex*3+2]=1; impcount=impcount+1;
    header=1; line=0;
    while line<size {
        end=line;
        while end<size { if bget(data,end)==10 { break; } end=end+1; }
        first=line;
        while first<end { c=bget(data,first); if c==32 { first=first+1; } else { if c==9 { first=first+1; } else { if c==13 { first=first+1; } else { break; } } } }
        if header {
            if impDirective(data,line,end) {
                specstart=impspecstart; speclen=impspeclen;
                dir=0; i=0;
                while i<pathlen { if bget(pathcopy,i)=='/' { dir=i+1; } i=i+1; }
                hasext=0;
                if speclen>=2 { if bget(data,specstart+speclen-2)=='.' { if bget(data,specstart+speclen-1)=='n' { hasext=1; } } }
                fulllen=dir+speclen; if hasext==0 { fulllen=fulllen+2; }
                full=alloc(fulllen+1); i=0;
                while i<dir { poke8(full+i,bget(pathcopy,i)); i=i+1; }
                j=0; while j<speclen { poke8(full+dir+j,bget(data,specstart+j)); j=j+1; }
                if hasext==0 { poke8(full+dir+speclen,'.'); poke8(full+dir+speclen+1,'n'); }
                poke8(full+fulllen,0);
                loaded=fread(full); loadsize=gsz;
                if loaded==0 { prn("nvmc: missing import"); exit(1); }
                impModule(full,fulllen,loaded,loadsize);
                if implen>0 { if bget(impbuf,implen-1)!=10 { impAppendByte(10); } }
                line=end+1; continue;
            }
            if first<end { if bget(data,first)!='/' { header=0; } else { if first+1<end { if bget(data,first+1)!='/' { header=0; } } else { header=0; } } }
        }
        impAppend(data,line,end-line);
        if end<size { impAppendByte(10); }
        line=end+1;
    }
    if implen>0 { if bget(impbuf,implen-1)!=10 { impAppendByte(10); } }
    imptab[moduleindex*3+2]=2;
}

fn deo(c){ poke8(dobuf+dop,c); dop=dop+1; }
fn dew(p,l){ var i; i=0; while i<l { deo(bget(p,i)); i=i+1; } }
fn dsrc(p,l){ var i; i=0; while i<l { deo(bget(src,p+i)); i=i+1; } }
fn eo(c){ if sbm_ { poke8(sbufb+sidx,c); sidx=sidx+1; } else { poke8(obuf+op,c); op=op+1; } }
fn ew(p,l){ var i; i=0; while i<l { eo(bget(p,i)); i=i+1; } }
fn esrc(p,l){ var i; i=0; while i<l { eo(bget(src,p+i)); i=i+1; } }
fn epushsrc(p,l){ eins(w_pushd,5); eo(32); esrc(p,l); eo(10); }
fn epushasrc(p,l){ eins(w_pusha,5); eo(32); esrc(p,l); eo(10); }
fn ecallsrc(p,l){ eins(w_call,4); eo(32); esrc(p,l); eo(10); }
// &f -> pusha f (адрес кода); иначе &x -> pushd/lea
fn fnfind(){ var i; i=0; while i<nfn_ { if fntab[i*2+1]==cL_() { if seq2_(fntab[i*2],cL_(),cP_(),cL_()) { return 1; } } i=i+1; } return 0; }
// конец функции: irqfn -> iretq, обычная -> ret
fn efin(){ if isirq_ { eopc(w_iret,4); return; } eopc(w_ret,3); }

fn cT_(){ return tbuf[tc*3]; }
fn cP_(){ return tbuf[tc*3+1]; }
fn cL_(){ return tbuf[tc*3+2]; }
fn adv(){ tc=tc+1; }
fn pk_(){ return tbuf[(tc+1)*3]; }
fn pk2_(){ return tbuf[(tc+2)*3]; }
// ============ именованные ошибки компилятора ============
const E_UNTERM_STRING = 1;
const E_UNTERM_CHAR = 2;
const E_BAD_BINOP = 3;
const E_ADDR_NOID = 4;
const E_UNDECLARED = 5;
const E_NEW_UNKT = 6;
const E_CTOR_ARGC = 7;
const E_CTOR_NONE = 8;
const E_CTOR_REQ = 9;
const E_KW_EXPR = 10;
const E_EXPR_REQ = 11;
const E_NO_SMEMBER = 12;
const E_MEMBER_NOTYPE = 13;
const E_NO_FIELD_AS = 14;
const E_NO_FIELD_CH = 15;
const E_BAD_INTRINSIC = 16;
const E_MEMBER_NAME = 17;
const E_NO_FIELD = 18;
const E_UNEXPECTED = 19;
const E_COLON_UNKT = 20;
const E_BAD_LVALUE = 21;
const E_ARROW_NOTYPE = 22;
const E_BAD_INCD = 23;
const E_ARR_NOCLASS = 24;
const E_NOT_ARRAY = 25;
const E_KW_STMT = 26;
const E_EOF_BLOCK = 27;
const E_BREAK_OUT = 28;
const E_CONT_OUT = 29;
const E_DO_WHILE = 30;
const E_BAD_SWITCH = 31;
const E_OBJ_MEMBER = 32;
const E_MEMBER_REQ = 33;
const E_FIELD_COMMA = 34;
const E_MEMBER_DECL = 35;
const E_CTOR_ON_PTR = 36;
const E_VAR_NAME = 37;
const E_DECL_NAME = 38;
const E_TOP_DECL = 39;
const E_ARG_NOTYPE = 40;
fn errname(c){
    if c==E_UNTERM_STRING { prn("unterminated string literal"); return; }
    if c==E_UNTERM_CHAR { prn("unterminated character literal"); return; }
    if c==E_BAD_BINOP { prn("unsupported binary operator"); return; }
    if c==E_ADDR_NOID { prn("expected identifier after '&'"); return; }
    if c==E_UNDECLARED { prn("undeclared identifier"); return; }
    if c==E_NEW_UNKT { prn("unknown type after 'new'"); return; }
    if c==E_CTOR_ARGC { prn("wrong constructor argument count"); return; }
    if c==E_CTOR_NONE { prn("type has no constructor with arguments"); return; }
    if c==E_CTOR_REQ { prn("constructor requires arguments"); return; }
    if c==E_KW_EXPR { prn("unexpected keyword in expression"); return; }
    if c==E_EXPR_REQ { prn("expected an expression"); return; }
    if c==E_NO_SMEMBER { prn("no such static member"); return; }
    if c==E_MEMBER_NOTYPE { prn("member access on a non-object value"); return; }
    if c==E_NO_FIELD_AS { prn("no such field in assignment chain"); return; }
    if c==E_NO_FIELD_CH { prn("no such field in access chain"); return; }
    if c==E_BAD_INTRINSIC { prn("unknown intrinsic or keyword call"); return; }
    if c==E_MEMBER_NAME { prn("expected member name after '.'"); return; }
    if c==E_NO_FIELD { prn("no such field"); return; }
    if c==E_UNEXPECTED { prn("unexpected token"); return; }
    if c==E_COLON_UNKT { prn("unknown type after ':'"); return; }
    if c==E_BAD_LVALUE { prn("invalid assignment target"); return; }
    if c==E_ARROW_NOTYPE { prn("'->' on a value of unknown type"); return; }
    if c==E_BAD_INCD { prn("invalid '++'/'--' target"); return; }
    if c==E_ARR_NOCLASS { prn("array field access outside a class"); return; }
    if c==E_NOT_ARRAY { prn("not an array field"); return; }
    if c==E_KW_STMT { prn("unexpected keyword in statement"); return; }
    if c==E_EOF_BLOCK { prn("unexpected end of file inside a block"); return; }
    if c==E_BREAK_OUT { prn("'break' outside a loop or switch"); return; }
    if c==E_CONT_OUT { prn("'continue' outside a loop"); return; }
    if c==E_DO_WHILE { prn("expected 'while' after a do-block"); return; }
    if c==E_BAD_SWITCH { prn("unexpected token in switch"); return; }
    if c==E_OBJ_MEMBER { prn("expected a member declaration in obj"); return; }
    if c==E_MEMBER_REQ { prn("expected a member name"); return; }
    if c==E_FIELD_COMMA { prn("expected a field name after ','"); return; }
    if c==E_MEMBER_DECL { prn("expected a member declaration"); return; }
    if c==E_CTOR_ON_PTR { prn("constructor call on a pointer declaration"); return; }
    if c==E_VAR_NAME { prn("expected a variable name"); return; }
    if c==E_DECL_NAME { prn("expected a function or variable name"); return; }
    if c==E_TOP_DECL { prn("unexpected top-level declaration"); return; }
    if c==E_ARG_NOTYPE { prn("parameter must have a type"); return; }
    prn("unknown error");
}
fn srcline_(off){ var i; var n; i=0; n=1; while i<off { if bget(src,i)==10 { n=n+1; } i=i+1; } return n; }
fn pnl(){ prn("
"); }
fn err(c){ prn("error: "); errname(c); prn(" at line "); pint(srcline_(tbuf[tc*3+1])); prn(" (token "); pint(tc); prn(")"); pnl(); exit(1); }
fn isK(k){ if cT_()==T_KW { if cL_()==k { return 1; } } return 0; }

// ============ типы языка n ============
// istyp_: текущий токен — начало типа? ставит tyoi_: -2 примитив, >=0 obj-idx
fn istyp_(){ var o; tyoi_=0-1; tyby_=0;
    if cT_()==T_KW { if cL_()==K_BYTE { tyoi_=0-2; tyby_=1; return 1; } return 0; }
    if cT_()!=T_ID { return 0; }
    if cL_()==3 { if seq_tok(w_int3,3) { tyoi_=0-2; return 1; } if seq_tok(w_i64,3) { tyoi_=0-2; return 1; } if seq_tok(w_i32,3) { tyoi_=0-2; return 1; } }
    if cL_()==4 {
        if seq_tok(w_void4,4) { tyoi_=0-2; return 1; }
        if seq_tok(w_bool,4) { tyoi_=0-2; return 1; }
        if seq_tok(w_char4,4) { tyoi_=0-2; tyby_=1; return 1; }
    }
    if cL_()==6 { if seq_tok(w_str6,6) { tyoi_=0-2; tyby_=1; return 1; } }
    o=ofind(); if o>=0 { tyoi_=o; return 1; }
    return 0;
}
fn skipstars_(){ typtr_=0; while cT_()==42 { typtr_=typtr_+1; adv(); } }   // '*'
// kwln(k) — исходная длина ключевого слова по id (для kw-имён членов: alloc, exit...)
fn kwln(k){
    if k>=26 { if k<=36 { return 3; } }           // ldb ldw ldd stb stw std inb ind cli sti hlt
    if k>=37 { if k<=41 { return 4; } }           // outb outd lidt lgdt iret
    if k==42 { return 3; }                        // int
    if k==43 { return 5; }                        // irqfn
    if k==44 { return 4; }                        // ret2
    if k==45 { return 4; }                        // outw
    if k==46 { return 4; }                        // type
    if k==1 { return 2; } if k==2 { return 3; } if k==3 { return 5; } if k==4 { return 2; }
    if k==5 { return 4; } if k==6 { return 5; } if k==7 { return 3; } if k==8 { return 2; }
    if k==9 { return 6; } if k==10 { return 4; } if k==11 { return 7; } if k==12 { return 6; }
    if k==13 { return 5; } if k==14 { return 8; } if k==15 { return 4; } if k==16 { return 3; }
    if k==17 { return 4; } if k==18 { return 5; } if k==19 { return 5; } if k==20 { return 6; }
    if k==21 { return 4; } if k==22 { return 3; } if k==23 { return 4; } if k==24 { return 3; }
    if k==25 { return 3; }
    return 0;
}
// mlen_() — длина имени члена: у T_KW токена len-поле это id кейворда
fn mlen_(){ if cT_()==T_KW { return kwln(cL_()); } return cL_(); }
// модификаторы члена: public/private/protected/static — принимаем, семантика позже
// pm_static_=1 если был static (для entry Type$main)
fn pmods_(){ pm_static_=0; while 1 {
    if seq_tok(w_pub6,6) { adv(); continue; }
    if seq_tok(w_priv7,7) { adv(); continue; }
    if seq_tok(w_prot9,9) { adv(); continue; }
    if seq_tok(w_stat6,6) { pm_static_=1; adv(); continue; }
    return; } }
fn pfield_(ob,moi){
    var sz; var fl; var ofs; ofs=otab[ob+3];
    ftab[fop]=ob; ftab[fop+1]=cP_(); ftab[fop+2]=mlen_();
    if pk_()=='[' {
        adv(); adv(); sz=nval(); adv(); adv();
        fl=F_ARRAY; if tyby_ { fl=fl+F_BYTE; }
        ftab[fop+3]=ofs+fl;
        if tyby_ { otab[ob+3]=otab[ob+3]+(sz+7)/8; } else { otab[ob+3]=otab[ob+3]+sz; }
    } else {
        if moi>=0 { ftab[fop+3]=ofs+(moi+1)*F_OBJ; } else { if tyby_ && typtr_>0 { ftab[fop+3]=ofs+F_BPTR; } else { ftab[fop+3]=ofs; } }
        otab[ob+3]=otab[ob+3]+1;
        adv();
    }
    fop=fop+4;
}

// ============ токенизатор ============
fn tput(ty,off,len){ tbuf[ntok*3]=ty; tbuf[ntok*3+1]=off; tbuf[ntok*3+2]=len; ntok=ntok+1; }
fn ws_(){ var c; while sc_<se { c=bget(src,sc_); if c==32 { sc_=sc_+1; } else { if c==10 { sc_=sc_+1; } else { if c==13 { sc_=sc_+1; } else { if c==9 { sc_=sc_+1; } else { return 1; } } } } } return 0; }
fn isa_(c){ if c>='a' { if c<='z' { return 1; } } if c>='A' { if c<='Z' { return 1; } } if c=='_' { return 1; } return 0; }
fn isd_(c){ if c>='0' { if c<='9' { return 1; } } return 0; }
fn isan_(c){ if isd_(c) { return 1; } return isa_(c); }
fn isxn_(c){ if isan_(c) { return 1; } if c=='x' { return 1; } return 0; }
fn isop2_(v){
    if v=='==' { return 1; }
    if v=='!=' { return 1; }
    if v=='>=' { return 1; }
    if v=='<=' { return 1; }
    if v=='<<' { return 1; }
    if v=='>>' { return 1; }
    if v=='&&' { return 1; }
    if v=='||' { return 1; }
    if v=='++' { return 1; }
    if v=='--' { return 1; }
    if v=='->' { return 1; }
    if v=='+=' { return 1; }
    if v=='-=' { return 1; }
    if v=='*=' { return 1; }
    if v=='/=' { return 1; }
    if v=='%=' { return 1; }
    if v=='&=' { return 1; }
    if v=='|=' { return 1; }
    if v=='^=' { return 1; }
    return 0;
}
fn seq_(s,l){ var i; i=0; while i<l { if bget(src,ts_+i)!=bget(s,i) { return 0; } i=i+1; } return 1; }
fn kwid_(){ var L; L=sc_-ts_;
    if L==2 { if seq_(kw2,2) { return K_FN; } if seq_(kw2+2,2) { return K_IF; } if seq_(kw2+4,2) { return K_DO; } return 0; }
    if L==3 { if seq_(kw3,3) { return K_VAR; } if seq_(kw3+3,3) { return K_FOR; } if seq_(kw3+6,3) { return K_NEW; } if seq_(kw3+9,3) { return K_OBJ; } if seq_(kw3+12,3) { return K_PRN; } if seq_(kw3+15,3) { return K_SYS; }
        if seq_(kw3b,3) { return K_LDB; } if seq_(kw3b+3,3) { return K_LDW; } if seq_(kw3b+6,3) { return K_LDD; } if seq_(kw3b+9,3) { return K_STB; } if seq_(kw3b+12,3) { return K_STW; } if seq_(kw3b+15,3) { return K_STD; }
        if seq_(kw3b+18,3) { return K_INB; } if seq_(kw3b+21,3) { return K_IND; } if seq_(kw3b+24,3) { return K_CLI; } if seq_(kw3b+27,3) { return K_STI; } if seq_(kw3b+30,3) { return K_HLT; } return 0; }
    if L==4 { if seq_(kw4,4) { return K_ELSE; } if seq_(kw4+4,4) { return K_MAIN; } if seq_(kw4+8,4) { return K_BYTE; } if seq_(kw4+12,4) { return K_CASE; } if seq_(kw4+16,4) { return K_PINT; } if seq_(kw4+20,4) { return K_EXIT; }
        if seq_(kw4b,4) { return K_OUTB; } if seq_(kw4b+4,4) { return K_OUTD; } if seq_(kw4b+8,4) { return K_LIDT; } if seq_(kw4b+12,4) { return K_LGDT; } if seq_(kw4b+16,4) { return K_IRET; } if seq_(kw4b+20,4) { return K_INTR; } if seq_(kw4+24,4) { return K_RET2; } if seq_(kw4b+24,4) { return K_OUTW; } if seq_(kw4+28,4) { return K_TYPE; } return 0; }
    if L==5 { if seq_(kw5,5) { return K_WHILE; } if seq_(kw5+5,5) { return K_CONST; } if seq_(kw5+10,5) { return K_BREAK; } if seq_(kw5+15,5) { return K_FREAD; } if seq_(kw5+20,5) { return K_ALLOC; } if seq_(kw5+25,5) { return K_IRQFN; } if seq_(w_class,5) { return K_TYPE; } return 0; }
    if L==6 { if seq_(kw6,6) { return K_SWITCH; } if seq_(kw6+6,6) { return K_RETURN; } if seq_(kw6+12,6) { return K_FWRITE; } return 0; }
    if L==7 { if seq_(kw7,7) { return K_DEFAULT; } return 0; }
    if L==8 { if seq_(kw8,8) { return 14; } return 0; }
    return 0;
}
// ids: 1fn 2var 3const 4if 5else 6while 7for 8do 9switch 10case
//      11default 12return 13break 14continue 15byte 16prn 17pint
//      18alloc 19fread 20fwrite 21exit 22sys 23main 24new 25obj

fn tknz(){
    var ty; var c; var v;
    sc_=0; ntok=0;
    while 1 {
        if ws_()==0 { break; }
        c=bget(src,sc_);
        if c=='/' { if bget(src,sc_+1)=='/' { while sc_<se { if bget(src,sc_)!=10 { sc_=sc_+1; } else { break; } } continue; } }
        if isa_(c) { ts_=sc_; sc_=sc_+1;
            while sc_<se { if isan_(bget(src,sc_)) { sc_=sc_+1; } else { break; } }
            k_=kwid_();
            if k_ { tput(4,ts_,k_); } else { tput(1,ts_,sc_-ts_); }
            continue;
        }
        if isd_(c) { ts_=sc_; sc_=sc_+1;
            while sc_<se { if isxn_(bget(src,sc_)) { sc_=sc_+1; } else { break; } }
            tput(2,ts_,sc_-ts_); continue;
        }
        if c=='"' { ts_=sc_+1; sc_=sc_+1;
            while 1 {
                if sc_>=se { err(E_UNTERM_STRING); }
                if bget(src,sc_)==92 { sc_=sc_+2; }
                else { if bget(src,sc_)=='"' { break; } sc_=sc_+1; }
            }
            tput(T_STR,ts_,sc_-ts_); sc_=sc_+1; continue;
        }
        if c==39 {
            ts_=sc_; sc_=sc_+1;
            while 1 {
                if sc_>=se { err(E_UNTERM_CHAR); }
                if bget(src,sc_)==92 { sc_=sc_+2; }
                else { if bget(src,sc_)==39 { break; } sc_=sc_+1; }
            }
            tput(T_NUM,ts_,sc_-ts_+1); sc_=sc_+1; continue;
        }
        ts_=sc_; ty=0;
        if sc_+2<se {
            v=bget(src,sc_)*65536+bget(src,sc_+1)*256+bget(src,sc_+2);
            if v=='<<=' { tput(v,ts_,3); sc_=sc_+3; ty=1; }
            if v=='>>=' { tput(v,ts_,3); sc_=sc_+3; ty=1; }
        }
        if ty==0 { if sc_+1<se {
            v=bget(src,sc_)*256+bget(src,sc_+1);
            if isop2_(v) { tput(v,ts_,2); sc_=sc_+2; ty=1; }
        } }
        if ty==0 { tput(c,ts_,1); sc_=sc_+1; }
    }
    tput(0,sc_,0);
}

fn escval(c){
    if c=='n' { return 10; }
    if c=='t' { return 9; }
    if c=='r' { return 13; }
    if c=='0' { return 0; }
    if c==92 { return 92; }
    if c==39 { return 39; }
    if c==34 { return 34; }
    return c;
}
fn nval(){ var p; var l; var v; var c; var d;
    p=cP_(); l=cL_(); v=0;
    if bget(src,p)==39 {
        p=p+1; l=l-2;
        while l {
            c=bget(src,p); p=p+1; l=l-1;
            if c==92 { c=escval(bget(src,p)); p=p+1; l=l-1; }
            v=v*256+c;
        }
        return v;
    }
    if l>2 { if bget(src,p)=='0' { if bget(src,p+1)=='x' { p=p+2; l=l-2;
        while l { c=bget(src,p); if c>='a' { d=c-87; } else { if c>='A' { d=c-55; } else { d=c-'0'; } } v=v*16+d; p=p+1; l=l-1; }
        return v;
    } } }
    while l { v=v*10+(bget(src,p)-'0'); p=p+1; l=l-1; }
    return v;
}

// ============ таблицы ============
// base[q]={off,len,val}
fn sadd(base,opv,val){ var q; q=*opv; base[q]=cP_(); base[q+1]=cL_(); base[q+2]=val; *opv=q+3; }
fn seq2_(so,sl,to,tl){ var i; if sl!=tl { return 0; } i=0; while i<sl { if bget(src,so+i)!=bget(src,to+i) { return 0; } i=i+1; } return 1; }
// sfind(base,opv): вернуть q (индекс в base) или -1
fn sfind(base,opv){ var q; var p; var l; p=cP_(); l=cL_(); q=0;
    while q<*opv { if base[q+1]==l { if seq2_(base[q],base[q+1],p,l) { return q; } } q=q+3; }
    return 0-1;
}
fn lfind(){ return sfind(loca,&lop); }
fn afind(){ return sfind(argt,&aop); }
fn gfind(){ return sfind(gtab,&gop); }
fn cfind(){ return sfind(ctab,&cop); }
// объект по имени токена
fn ofind(){ var q; var p; var l; p=cP_(); l=cL_(); q=0;
    while q<oop { if otab[q+1]==l { if seq2_(otab[q],l,p,l) { return q; } } q=q+6; }
    return 0-1;
}
// поле fBase..fBase+nf по имени токена -> (idx) или -1
fn ffind(fb,nf){ var q; var p; var l; p=cP_(); l=mlen_(); q=fb;
    while q<fb+nf*4 { if ftab[q+2]==l { if seq2_(ftab[q+1],l,p,l) { return ftab[q+3]; } } q=q+4; }
    return 0-1;
}
fn fofs_(fi){ if fi>=F_OBJ { return fi%F_OBJ; } if fi>=F_ARRAY { return fi%F_BYTE; } if fi>=F_BPTR { return fi%F_BPTR; } return fi; }
// метод (obase) по имени токена -> 1/0
fn mfind(ob){ var q; var p; var l; p=cP_(); l=mlen_(); q=otab[ob+4];
    while q<otab[ob+4]+otab[ob+5]*3 { if mtab[q+2]==l { if seq2_(mtab[q+1],l,p,l) { return 1; } } q=q+3; }
    return 0;
}
// var x : Obj — найти obj для типа-имени токена? (тип записан после ':'—токен)
// упрощение: тип смотрим в таблице локалов? нет — тип храним в val? Отдельная таблица:
// локал-запись val = смещение; для obj-локалов кладём val = смещение + тип*1e12? —
// проще: локал obj хранит val = -ofs, а obj-тип в отдельной таблице otv параллельно

// ============ эмит ============
fn ei(v){ var b; var n; var m;
    if v==0 { eo(48); return; }
    if v<0 { eo(45); v=0-v; }
    n=0; m=v; b=ebuf;
    while m { b[n]=48+(m%10); m=m/10; n=n+1; }
    while n { n=n-1; eo(b[n]); }
}
fn ehexn(v,sh){ var d; while sh>=0 { d=(v>>sh)&15; if d<10 { eo(48+d); } else { eo(87+d); } sh=sh-4; } }
fn eopc(p,l){ var i; i=0; while i<8 { eo(32); i=i+1; } ew(p,l); eo(10); }
fn eins(p,l){ var i; i=0; while i<8 { eo(32); i=i+1; } ew(p,l); }
fn ejmp(p,l,n){ eins(p,l); eo(32); eo(76); ei(n); eo(10); }
fn elab(n){ eo(10); eo(76); ei(n); eo(58); eo(10); }
fn epushi(v){ eins(w_pushi,5); eo(32); ehexn(v,60); eo(10); }
fn epushb(v){ eins(w_pushb,5); eo(32); ehexn(v,4); eo(10); }
fn epushd(p,l){ eins(w_pushd,5); eo(32); ew(p,l); eo(10); }
fn ecall(p,l){ eins(w_call,4); eo(32); ew(p,l); eo(10); }
fn eldf(o){ eins(w_ldf,3); eo(32); ehexn(o,28); eo(10); }
fn estf(o){ eins(w_stf,3); eo(32); ehexn(o,28); eo(10); }
fn elea(o){ eins(w_lea,3); eo(32); ehexn(o,28); eo(10); }
fn eint(n){ eins(w_int,3); eo(32); ehexn(n,4); eo(10); }
fn eleave(o){ eins(w_leave,5); eo(32); ehexn(o,28); eo(10); }
fn esys(n){ eins(w_sys,3); eo(32); ehexn(n,4); eo(10); }
fn ejz(n){ ejmp(w_jz,2,n); }
fn ejjmp(n){ ejmp(w_jmp,3,n); }
fn esd(id){ eins(w_pushd,5); eo(32); eo(115); ei(id); eo(10); }

fn sintern(){ var p; var l; var q; var i; var c;
    p=cP_(); l=cL_(); q=0;
    while q<sep_ { if stab[q+1]==l { if seq2_(stab[q],l,p,l) { return stab[q+2]; } } q=q+3; }
    stab[sep_]=p; stab[sep_+1]=l; stab[sep_+2]=sep_/3; q=sep_/3; sep_=sep_+3;
    deo(115); dei(q); dew(w_dod,1); dew(spc,1); dew(w_db,2); dew(spc,1);
    i=0; while i<l { c=bget(src,p+i); i=i+1; if c==92 { c=escval(bget(src,p+i)); i=i+1; } dhe(c); }
    deo(48); deo(48); deo(10);
    return q;
}
fn dei(v){ var n; var m; var b;
    if v==0 { deo(48); return; }
    if v<0 { deo(45); v=0-v; }
    n=0; m=v; b=ebuf;
    while m { b[n]=48+(m%10); m=m/10; n=n+1; }
    while n { n=n-1; deo(b[n]); }
}
fn dhe(b){ var h; h=(b>>4)&15; if h<10 { deo(48+h); } else { deo(55+h); } h=b&15; if h<10 { deo(48+h); } else { deo(55+h); } deo(32); }
fn dhexc(v){ var sh; var d; sh=60; while sh>=0 { d=(v>>sh)&15; if d<10 { deo(48+d); } else { deo(87+d); } sh=sh-4; } }
fn dstr(p,l){ var i; var c; i=0; while i<l { c=bget(src,p+i); i=i+1; if c==92 { c=escval(bget(src,p+i)); i=i+1; } dhe(c); } }

// ============ выражения ============
fn ebin(op){
    if op=='+' { eopc(w_add,3); return; }
    if op=='-' { eopc(w_sub,3); return; }
    if op=='*' { eopc(w_mul,3); return; }
    if op=='/' { eopc(w_div,3); return; }
    if op=='%' { eopc(w_mod,3); return; }
    if op=='<' { eopc(w_lt,2); return; }
    if op=='>' { eopc(w_gt,2); return; }
    if op=='==' { eopc(w_eq,2); return; }
    if op=='!=' { eopc(w_ne,2); return; }
    if op=='>=' { eopc(w_ge,2); return; }
    if op=='<=' { eopc(w_le,2); return; }
    if op=='<<' { eopc(w_shl,3); return; }
    if op=='>>' { eopc(w_shr,3); return; }
    if op=='&&' { eopc(w_and,3); return; }
    if op=='||' { eopc(w_or,2); return; }
    if op=='&' { eopc(w_and,3); return; }
    if op=='|' { eopc(w_or,2); return; }
    if op=='^' { eopc(w_xor,3); return; }
    err(E_BAD_BINOP);
}
fn plor(){ pland(); while cT_()=='||' { adv(); epushi(0); eopc(w_ne,2); pland(); epushi(0); eopc(w_ne,2); eopc(w_or,2); } }
fn pland(){ plbor(); while cT_()=='&&' { adv(); epushi(0); eopc(w_ne,2); plbor(); epushi(0); eopc(w_ne,2); eopc(w_and,3); } }
fn plbor(){ plbxor(); while cT_()=='|' { adv(); plbxor(); eopc(w_or,2); } }
fn plbxor(){ plband(); while cT_()=='^' { adv(); plband(); eopc(w_xor,3); } }
fn plband(){ pleq(); while cT_()=='&' { adv(); pleq(); eopc(w_and,3); } }
fn pleq(){ var opv; plrel(); while 1 { opv=cT_(); if opv!='==' { if opv!='!=' { return; } } adv(); plrel(); ebin(opv); } }
fn plrel(){ var opv; plsh(); while 1 { opv=cT_(); if opv!='<' { if opv!='>' { if opv!='>=' { if opv!='<=' { return; } } } } adv(); plsh(); ebin(opv); } }
fn plsh(){ var opv; pladd(); while 1 { opv=cT_(); if opv!='<<' { if opv!='>>' { return; } } adv(); pladd(); ebin(opv); } }
fn pladd(){ var opv; plmul(); while 1 { opv=cT_(); if opv!=43 { if opv!=45 { return; } } adv(); plmul(); ebin(opv); } }
fn plmul(){ var opv; lunary(); while 1 { opv=cT_(); if opv!=42 { if opv!=47 { if opv!=37 { return; } } } adv(); lunary(); ebin(opv); } }
fn pexpr(){ styp_=0-1; castby_=0; plor(); }
fn pcast_(){ var save; var cw; save=tc; adv();
    if istyp_()==0 { tc=save; tyoi_=0-1; tyby_=0; typtr_=0; return 0; }
    cw=8; if tyby_ { cw=1; } else { if seq_tok(w_i32,3) { cw=4; } }
    adv(); skipstars_();
    if cT_()!=')' { tc=save; tyoi_=0-1; tyby_=0; typtr_=0; return 0; }
    adv(); lunary(); castby_=cw; return 1;
}

fn lunary(){
    t=cT_();
    if t=='-' { adv(); lunary(); eopc(w_neg,3); return; }
    if t=='!' { adv(); lunary(); epushi(0); eopc(w_eq,2); return; }
    if t=='~' { adv(); lunary(); eopc(w_not,3); return; }
    if t=='(' { if pcast_() { return; } }
    if t=='*' { adv(); castby_=0; lunary(); if castby_==1 { eopc(w_ld8,3); } else { if castby_==4 { eopc(w_ld32,4); } else { eopc(w_ld64,4); } } castby_=0; lart_=1; return; }
    if t=='&' { adv(); // &x — адрес: локал/аргумент через lea, глобал через pushd
        if cT_()!=T_ID { err(E_ADDR_NOID); }
        if pk_()=='.' { if ofind()>=0 { var ob3; ob3=ofind(); adv(); adv(); epusham(ob3,cP_(),mlen_()); lart_=1; adv(); return; } }  // &Type.m
        if cL_()==4 { if seq_tok(w_ths,4) { elea(thisq); lart_=1; adv(); return; } }
        if lfind()>=0 { t=lfind(); asd_=loca[t+2];
            if asd_>0 { asd_=0-(asd_%1099511627776); }
            elea(asd_); lart_=1; styp_=0-1; adv(); return;
        }
        if afind()>=0 { t=afind(); elea((nargs-1-(argt[t+2]%1099511627776))*8); lart_=1; adv(); return; }
        if fnfind() { epushasrc(cP_(),cL_()); lart_=1; adv(); return; }  // &fn -> адрес кода
        epushsrc(cP_(),cL_()); lart_=4; adv(); return;
    }
    lpost();
}

// prim
fn lprim(){ var oi; var fi; var cn; var na; var np; var nl;
    t=cT_();
    if t==T_NUM { epushi(nval()); adv(); return; }
    if t==T_STR { esd(sintern()); adv(); return; }
    if t=='(' { adv(); pexpr(); expect(')'); return; }
    if t==T_ID {
        if cL_()==4 { if seq_tok(w_true,4) { epushi(1); lart_=1; adv(); return; } }
        if cL_()==5 { if seq_tok(w_false,5) { epushi(0); lart_=1; adv(); return; } }
        // this
        if cL_()==4 { if seq_tok(w_ths,4) { eldf(thisq); lart_=4; styp_=ocur; adv(); return; } }
        if lfind()>=0 { t=lfind(); asd_=loca[t+2];
            if loca[t+2]>0 { styp_=loca[t+2]/F_OBJ; asd_=0-(loca[t+2]%F_OBJ); lart_=4; } else { if locb[t/3] { lart_=2; } else { lart_=1; } }
            eldf(asd_); adv(); return; }
        if afind()>=0 { t=afind(); asd_=(nargs-1-(argt[t+2]%F_OBJ))*8;
            if argt[t+2]>=F_OBJ { styp_=argt[t+2]/F_OBJ-1; lart_=4; } else { if argb[t/3] { lart_=2; } else { lart_=1; } }
            eldf(asd_); adv(); return; }
        if cfind()>=0 { t=cfind(); epushi(ctab[t+2]); lart_=1; adv(); return; }
        if gfind()>=0 { t=gfind(); gtyp_=gtab[t+2]; gfl_=gtyp_%16;
            if pk_()=='[' { epushsrc(cP_(),cL_());
                if gfl_==0 { lart_=4; } else { if gfl_==1 { lart_=1; } else { lart_=2; } }
                adv(); return;
            }
            if gfl_==1 { epushsrc(cP_(),cL_()); lart_=1; adv(); return; }   // qword-массив — имя = адрес
            if gfl_>=2 { epushsrc(cP_(),cL_()); lart_=2; adv(); return; }
            epushsrc(cP_(),cL_()); eopc(w_ld64,4);
            if gtyp_>=16 { styp_=gtyp_/16-1; lart_=4; } else { lart_=1; }
            adv(); return;
        }
        if ocur>=0 {
            fi=ffind(otab[ocur+2],otab[ocur+3]);
            if fi>=0 {
                eldf(thisq);
                if fi>=F_OBJ { styp_=fi/F_OBJ-1; lart_=4; epushi(fofs_(fi)*8); eopc(w_add,3); eopc(w_ld64,4); }
                else { if fi>=F_ARRAY { styp_=0-1; if fi%F_ARRAY>=F_BYTE { lart_=2; } else { lart_=1; } epushi(fofs_(fi)*8); eopc(w_add,3); }
                    else { if fi>=F_BPTR { styp_=0-1; lart_=2; epushi(fofs_(fi)*8); eopc(w_add,3); eopc(w_ld64,4); }
                        else { styp_=0-1; lart_=1; epushi(fi*8); eopc(w_add,3); eopc(w_ld64,4); } } }
                adv(); return;
            }
            if pk_()=='(' { if mfind(ocur) { np=cP_(); nl=mlen_(); eldf(thisq); adv(); callargs2(); ecall3(ocur,np,nl); lart_=1; return; } }
        }
        if pk_()=='(' { lidp_=cP_(); lidl_=cL_(); lkw_=0; adv(); callargs(); return; }
        // Obj.new / Obj$m прямой вызов?
        if pk_()=='.' { if ofind()>=0 { ocall_or_field(); return; } }
        err(E_UNDECLARED);
    }
    if t==T_KW { lkw_=cL_();
        if lkw_==K_NEW { adv();
            oi=ofind(); if oi<0 { err(E_NEW_UNKT); }
            epushi(otab[oi+3]*8); esys(3);
            cn=ctortab[oi]; adv();
            if cT_()=='(' { na=callargs2(); if cn>0 { if na!=cn-1 { err(E_CTOR_ARGC); } ecallinit(oi); } else { if na!=0 { err(E_CTOR_NONE); } } }
            else { if cn>1 { err(E_CTOR_REQ); } if cn==1 { ecallinit(oi); } }
            lart_=4; styp_=oi; return;
        }
        if pk_()=='(' { adv(); callkw(); return; }
        err(E_KW_EXPR);
    }
    err(E_EXPR_REQ);
}
// текущий токен = строке s
fn seq_tok(s,l){ var i; var p; if cL_()!=l { return 0; } p=cP_(); i=0; while i<l { if bget(src,p+i)!=bget(s,i) { return 0; } i=i+1; } return 1; }

// Type.m(args); | Type.f = e; | Type.f.m(...); — статика как оператор
fn pstatic_(){
    var ob; var np; var nl; var si; var fi2; var oi2;
    ob=ofind();
    adv(); adv();           // Type '.' -> cur = имя члена
    np=cP_(); nl=mlen_();
    if pk_()=='(' { adv(); callargs2(); ecall3(ob,np,nl); eopc(w_pop,3); return; }
    si=sffind(ob); if si<0 { err(E_NO_SMEMBER); }
    epushdm(ob,np,nl);
    if pk_()=='.' {        // Type.f.f = e | Type.f.m(...) | Type.f.f — цепочка через поле-объект
        eopc(w_ld64,4);
        if sftab[si+3]>0 { styp_=sftab[si+3]-1; } else { styp_=0-1; }
        adv();
        while cT_()=='.' {
            if styp_<0 { err(E_MEMBER_NOTYPE); }
            adv();                     // '.'
            np=cP_(); nl=mlen_();
            if pk_()=='=' {            // Type.f.f = e — адрес поля, значение на стеке
                fi2=ffind(otab[styp_+2],otab[styp_+3]); if fi2<0 { err(E_NO_FIELD_AS); }
                epushi((fofs_(fi2))*8); eopc(w_add,3);
                adv(); expect('='); pexpr(); eopc(w_swap,4); eopc(w_st64,4);
                return;
            }
            if pk_()=='(' {            // Type.f.m(args) — метод объекта-поля
                oi2=styp_;
                adv(); callargs2(); ecall3(oi2,np,nl); eopc(w_pop,3);
                return;
            }
            fi2=ffind(otab[styp_+2],otab[styp_+3]); if fi2<0 { err(E_NO_FIELD_CH); }
            if fi2>=F_OBJ { styp_=fi2/F_OBJ-1; } else { styp_=0-1; }
            epushi((fofs_(fi2))*8); eopc(w_add,3); eopc(w_ld64,4);
            adv();
        }
        eopc(w_pop,3); return;
    }
    // Type.f = e
    adv(); expect('='); pexpr(); eopc(w_swap,4); eopc(w_st64,4);
}
// Obj.m(args) | Obj.f — вызов метода или чтение static-поля в выражении
fn ocall_or_field(){
    var ob; var np; var nl; var si;
    ob=ofind();
    adv();                // '.'
    adv();                // cur = имя члена
    np=cP_(); nl=mlen_();
    if pk_()=='(' { adv(); callargs2(); ecall3(ob,np,nl); return; }
    si=sffind(ob); if si<0 { err(E_NO_SMEMBER); }
    epushdm(ob,np,nl); eopc(w_ld64,4);
    if sftab[si+3]>0 { styp_=sftab[si+3]-1; lart_=4; } else { lart_=1; }
    adv();
}
// метод Obj$m: эмит "        call Obj$m\n"
fn ecall2(ob,p,l){
    eins(w_call,4); eo(32);
    esrc(otab[ob],otab[ob+1]);
    eo(36); // '$'
    esrc(p,l);
    eo(10);
}
fn srcsub(p,l){ return srcq(p); }
// heap-копия байтов src[p..p+l) — нужна для ew; вернём указатель
var srcb;
fn srcq(p){ return srcadd(p); }
fn srcadd(p){ return srcb+p; }
// ew для байтов src — нужен ew-src вариант; ew(p,l) читает bget(p,i) — p это адрес
// src — адрес буфера; srcb = src; bget(src+off,i) = src[off+i] байт — верно
fn callargs(){ var n; var np; var nl; np=lidp_; nl=lidl_; adv(); // cur='('
    n=0;
    while 1 { if cT_()==')' { break; } pexpr(); n=n+1; if cT_()==',' { adv(); } else { break; } }
    adv();
    ecallsrc(np,nl);   // lidp_/lidl_ могли перезатереть вложенные вызовы
}
fn callargs2(){ var n; adv();
    n=0;
    while 1 { if cT_()==')' { break; } pexpr(); n=n+1; if cT_()==',' { adv(); } else { break; } }
    adv();
    return n;
}
// интринсики-ключи с аргументами: prn(..) pint(..) fread(..) fwrite(..) exit(..) sys(..) alloc(..)
fn callkw(){
    var n; var kw; kw=lkw_; adv(); // '(' ; kw — id интринсика: вложенные вызовы перезаписывают lkw_
    narg_=0; sarg_=0; sysn_=0;
    while 1 {
        if cT_()==')' { break; }
        if cT_()==T_STR { sarg_=cL_(); }
        if kw==K_SYS { if narg_==0 { if cT_()==T_NUM { sysn_=nval(); adv(); goto ck_c; } } }
        if kw==K_INTR { if narg_==0 { if cT_()==T_NUM { sysn_=nval(); adv(); goto ck_c; } } }
        pexpr();
        ck_c: narg_=narg_+1;
        if cT_()==',' { adv(); } else { break; }
    }
    adv();
    if kw==K_PRN { if sarg_ { epushi(sarg_); } esys(1); epushi(0); return; }
    if kw==K_PINT { esys(2); epushi(0); return; }
    if kw==K_ALLOC { esys(3); return; }
    if kw==K_FREAD { esys(5);
        eins(w_pushd,5); eo(32); ew(w_gsz,3); eo(10); eopc(w_st64,4); return; }
    if kw==K_FWRITE { esys(4); epushi(0); return; }
    if kw==K_EXIT { esys(0); return; }
    if kw==K_SYS { esys(sysn_); return; }
    // точный размер: загрузка/запись 8/16/32 бит (MMIO, структуры железа)
    if kw==K_LDB { eopc(w_ld8,3); return; }
    if kw==K_LDW { eopc(w_ld16,4); return; }
    if kw==K_LDD { eopc(w_ld32,4); return; }
    if kw==K_STB { eopc(w_swap,4); eopc(w_st8,3); epushi(0); return; }
    if kw==K_STW { eopc(w_swap,4); eopc(w_st16,4); epushi(0); return; }
    if kw==K_STD { eopc(w_swap,4); eopc(w_st32,4); epushi(0); return; }
    // порты и привилегированные инструкции — только на железе, на хосте ловушка
    if kw==K_INB { eopc(w_inb,3); return; }
    if kw==K_IND { eopc(w_ind,3); return; }
    if kw==K_OUTB { eopc(w_outb,4); epushi(0); return; }
    if kw==K_OUTD { eopc(w_outd,4); epushi(0); return; }
    if kw==K_OUTW { eopc(w_outw,4); epushi(0); return; }
    if kw==K_CLI { eopc(w_cli,3); epushi(0); return; }
    if kw==K_STI { eopc(w_sti,3); epushi(0); return; }
    if kw==K_HLT { eopc(w_hlt,3); epushi(0); return; }
    if kw==K_LIDT { eopc(w_lidt,4); epushi(0); return; }
    if kw==K_LGDT { eopc(w_lgdt,4); epushi(0); return; }
    if kw==K_IRET { eopc(w_iret,4); epushi(0); return; }
    if kw==K_INTR { eint(sysn_); epushi(0); return; }
    err(E_BAD_INTRINSIC);
}

fn lpost(){
    var ia;
    lprim();
    while 1 {
        t=cT_();
        if t=='[' {
            if lart_==4 { eopc(w_ld64,4); lart_=1; }
            ia=lart_; adv(); pexpr(); expect(']');
            if ia==2 { eopc(w_add,3); eopc(w_ld8,3); lart_=2; }
            else { epushi(8); eopc(w_mul,3); eopc(w_add,3); eopc(w_ld64,4); lart_=1; }
            continue;
        }
        if t=='(' { lidp_=0; callargs_x(); continue; }
        if t=='.' { pfd(); continue; }
        if t=='->' { parr(); continue; }
        break;
    }
}
// вызов после lprim (метод через имя) — упростим: не поддерживаем id() здесь,
// id() обрабатывается в lprim
fn callargs_x(){ var n; adv(); n=0;
    while 1 { if cT_()==')' { break; } pexpr(); n=n+1; if cT_()==',' { adv(); } else { break; } }
    adv();
}
// .f : значение поля — styp_ = obj-idx lvalue (уже стек: либо this-ptr, либо local-obj адрес)
// семантика: стек содержит АДРЕСС объекта (ldf это для obj-локала адрес поля-0?)
// obj-локал хранит первое поле по asd_; адрес объекта = rbp+asd_ — но ldf даёт ЗНАЧЕНИЕ.
// Поэтому obj-локалы объявляем как БЛОК памяти: nl_ += nfields; первое поле по базовому
// смещению. Адрес объекта = получаем через "this" в методе или через &v?
// Упрощение: obj-значение = УКАЗАТЕЛЬ (heap/stack). var v: Vec = 0; -> v хранит адрес.
// v.f -> * (v + fidx*8)  =>  ld v; pushi idx*8; add; ld64
fn pfd(){
    var oi; var fi; var np; var nl;
    oi=styp_;
    if oi<0 { err(E_MEMBER_NOTYPE); }
    adv();
    if cT_()==T_ID { } else { if cT_()!=T_KW { err(E_MEMBER_NAME); } }   // .name | .kw (alloc, exit...)
    if pk_()=='(' { // метод: this на стеке + args -> call Obj$m
        np=cP_(); nl=mlen_();
        adv(); callargs2();
        ecall3(oi,np,nl);
        lart_=1;
        return;
    }
    fi=ffind(otab[oi+2],otab[oi+3]);
    if fi<0 { err(E_NO_FIELD); }
    if fi>=F_OBJ { styp_=fi/F_OBJ-1; lart_=4; epushi((fi%F_OBJ)*8); eopc(w_add,3); eopc(w_ld64,4); }
    else { if fi>=F_ARRAY { styp_=0-1; if fi%F_ARRAY>=F_BYTE { lart_=2; } else { lart_=1; } epushi((fi%F_BYTE)*8); eopc(w_add,3); }
        else { if fi>=F_BPTR { styp_=0-1; lart_=2; epushi((fi%F_BPTR)*8); eopc(w_add,3); eopc(w_ld64,4); }
            else { styp_=0-1; lart_=1; epushi(fi*8); eopc(w_add,3); eopc(w_ld64,4); } } }
    adv();
}
// x->f : x - указатель на объект; стек: x (ptr). (*x).f = *(x + fidx*8)
fn parr(){ pfd(); }
fn ecall2m(oi){ var np; var nl;
    np=otab[oi]; nl=otab[oi+1];
    eins(w_call,4); eo(32);
    esrc(np,nl); eo(36); esrc(cP_(),cL_()); eo(10);
}
fn ecall3(oi,np,nl){
    eins(w_call,4); eo(32);
    esrc(otab[oi],otab[oi+1]); eo(36); esrc(np,nl); eo(10);
}
fn ecallinit(oi){
    eins(w_call,4); eo(32);
    esrc(otab[oi],otab[oi+1]); eo(36); ew(w_init,4); eo(10);
}
// pushd Type$f — адрес static-поля
fn epushdm(oi,np,nl){
    eins(w_pushd,5); eo(32);
    esrc(otab[oi],otab[oi+1]); eo(36); esrc(np,nl); eo(10);
}
// pusha Type$m — адрес метода (&Type.m)
fn epusham(oi,np,nl){
    eins(w_pusha,5); eo(32);
    esrc(otab[oi],otab[oi+1]); eo(36); esrc(np,nl); eo(10);
}
// sffind(ob) — статическое поле ob по имени cur -> idx в sftab | -1
fn sffind(ob){ var q; var p; var l; p=cP_(); l=mlen_(); q=0;
    while q<sfop { if sftab[q]==ob { if sftab[q+2]==l { if seq2_(sftab[q+1],l,p,l) { return q; } } } q=q+4; }
    return 0-1;
}
fn expect(ty){ if cT_()!=ty { err(E_UNEXPECTED); } adv(); }

// ============ инструкции ============
fn plvar(){
    var sz2; var oi;
    adv();
    oi=0-1;
    np_=cP_(); nl2_=cL_();   // имя переменной — до ухода с токена
    // var v: Obj  — после имени идёт ':'?
    if pk_()==':' { adv(); adv(); // cur = имя типа
        oi=ofind();
        if oi<0 { err(E_COLON_UNKT); }
    }
    lvd_=0;
    if oi>=0 {
        // obj-локал: резервируем nf слотов; val = -ofs + oi*2^32 (тип в старших битах)
        sz2=otab[oi+3];
        loca[lop]=np_; loca[lop+1]=nl2_; loca[lop+2]=((nl_+1)*8) + oi*F_OBJ; lop=lop+3; locb[lop/3-1]=0;
        nl_=nl_+sz2;
        adv();
        if cT_()=='=' { adv(); pexpr(); lvd_=1; }
        expect(';');
        if lvd_==0 { epushi(0); }
        // obj-локал хранит указатель (alloc/new); пишем его в первый резерв-слот
        estf(0-((nl_-sz2+1)*8));
        return;
    }
    sadd(loca,&lop,0-((nl_+1)*8)); locb[lop/3-1]=0;
    nl_=nl_+1;
    adv();
    if cT_()=='=' { adv(); pexpr(); lvd_=1; }
    expect(';');
    if lvd_==0 { epushi(0); }
    estf(0-((nl_)*8));
}

fn lhs(){
    // this.f / x.f / *p / a[i] / x — вернуть lvalue-инфо в asd_/asm_/styp_
    styp_=0-1;
    if cT_()!=T_ID { return 0; }
    if cL_()==4 { if seq_tok(w_ths,4) { asm_=4; asd_=thisq; styp_=ocur; return 1; } }   // this (имя из 4 букв)
    if lfind()>=0 { t=lfind(); asd_=loca[t+2]; asm_=1;
        // obj-тип? val = oi*2^40 + ofs (всегда >0)
        if loca[t+2]>0 { styp_=loca[t+2]/1099511627776; asd_=0-(loca[t+2]%1099511627776); }
        return 1; }
    if afind()>=0 { t=afind(); asd_=(nargs-1-(argt[t+2]%1099511627776))*8; asm_=1;
        if argt[t+2]>=1099511627776 { styp_=argt[t+2]/1099511627776-1; }
        return 1; }
    if gfind()>=0 { t=gfind(); gtyp_=gtab[t+2]; asm_=2;
        if gtyp_>=16 { styp_=gtyp_/16-1; }     // Type* g — obj-глобал
        return 1; }
    if ocur>=0 { t=ffind(otab[ocur+2],otab[ocur+3]); if t>=0 { asd_=fofs_(t); asm_=3; styp_=0-1; if t>=F_OBJ { styp_=t/F_OBJ-1; } return 1; } }
    return 0;
}

// эмит значения-ресивера: локал/аргумент/this — ldf; глобал — &g уже на стеке, ld64
fn erecv_(){ if asm_==2 { eopc(w_ld64,4); return; } if asm_==3 { eldf(thisq); epushi(asd_*8); eopc(w_add,3); eopc(w_ld64,4); return; } eldf(asd_); }

fn passign(){ var sa; var sm;
    if lhs()==0 { err(E_BAD_LVALUE); }
    sa=asd_; sm=asm_;
    if sm==2 { epushsrc(cP_(),cL_()); }
    if sm==3 { eldf(thisq); epushi(sa*8); eopc(w_add,3); }
    if pk_()=='.' { pfld_as(); return; }
    if pk_()=='->' { parr_as2(); return; }
    adv(); adv();
    pexpr();
    if sm==1 { estf(sa); return; }
    eopc(w_swap,4); eopc(w_st64,4);
}
fn pfld_as(){ // x.f = e | x.m(args) ; x — указатель на obj
    var fi; var oi; var np; var nl; var bo;
    oi=styp_; if oi<0 { err(E_MEMBER_NOTYPE); }
    adv(); adv();            // x '.' -> cur = имя члена
    if pk_()=='(' {          // x.m(args) — вызов метода как оператор
        np=cP_(); nl=mlen_();
        erecv_();            // this (x)
        adv(); callargs2();
        ecall3(oi,np,nl);
        eopc(w_pop,3);
        return;
    }
    if pk_()=='.' {          // x.f.m(...) — поле + цепочка: эмит x, поле, дальше pfd
        fi=ffind(otab[oi+2],otab[oi+3]); if fi<0 { err(E_NO_FIELD); }
        erecv_();
        epushi((fofs_(fi))*8); eopc(w_add,3); eopc(w_ld64,4);
        if fi>=F_OBJ { styp_=fi/F_OBJ-1; } else { styp_=0-1; }
        adv();                       // cur='.'
        while cT_()=='.' { pfd(); }
        eopc(w_pop,3);
        return;
    }
    fi=ffind(otab[oi+2],otab[oi+3]); if fi<0 { err(E_NO_FIELD); }
    erecv_();
    epushi((fofs_(fi))*8); eopc(w_add,3);
    adv();                       // cur = '=' | op=
    bo=asop_(cT_());
    if bo { adv(); eopc(w_dup,3); eopc(w_ld64,4); pexpr(); ebin(bo); }
    else { expect('='); pexpr(); }
    eopc(w_swap,4); eopc(w_st64,4);
}
fn asop_(t){
    if t=='+=' { return '+'; }
    if t=='-=' { return '-'; }
    if t=='*=' { return '*'; }
    if t=='/=' { return '/'; }
    if t=='%=' { return '%'; }
    if t=='&=' { return '&'; }
    if t=='^=' { return '^'; }
    if t=='|=' { return '|'; }
    if t=='<<=' { return '<<'; }
    if t=='>>=' { return '>>'; }
    return 0;
}
fn parr_as2(){ // x->f op= e ; x - указатель на obj
    var fi; var oi; var bo;
    oi=styp_;
    if oi<0 { // тип неизвестен — считаем x указателем на obj текущего контекста? err
        err(E_ARROW_NOTYPE);
    }
    adv(); adv();            // x '->' -> cur = имя поля
    fi=ffind(otab[oi+2],otab[oi+3]); if fi<0 { err(E_NO_FIELD); }
    // стек: ldf x -> ptr; +fi*8; expr; st64
    erecv_();
    epushi((fofs_(fi))*8); eopc(w_add,3);
    adv();
    bo=asop_(cT_());
    if bo { adv(); eopc(w_dup,3); eopc(w_ld64,4); pexpr(); ebin(bo); }
    else { expect('='); pexpr(); }
    eopc(w_swap,4); eopc(w_st64,4);
}

fn passign_op(bo){ var sa; var sm;
    if lhs()==0 { err(E_BAD_LVALUE); }
    sa=asd_; sm=asm_;
    if sm==1 { eldf(sa); } else { if sm==3 { eldf(thisq); epushi(sa*8); eopc(w_add,3); } else { epushsrc(cP_(),cL_()); } eopc(w_dup,3); eopc(w_ld64,4); }
    adv(); adv();
    pexpr();
    ebin(bo);
    if sm==1 { estf(sa); return; }
    eopc(w_swap,4); eopc(w_st64,4);
}
fn pincd(d){
    if lhs()==0 { err(E_BAD_INCD); }
    if asm_==1 { eldf(asd_); } else { if asm_==3 { eldf(thisq); epushi(asd_*8); eopc(w_add,3); } else { epushsrc(cP_(),cL_()); } eopc(w_dup,3); eopc(w_ld64,4); }
    epushi(1);
    if d>0 { eopc(w_add,3); } else { eopc(w_sub,3); }
    if asm_==1 { estf(asd_); } else { eopc(w_swap,4); eopc(w_st64,4); }
    adv(); adv();
}
fn pdref(){ var bw;
    adv(); castby_=0; lunary(); bw=castby_; castby_=0; expect('='); pexpr(); eopc(w_swap,4);
    if bw==1 { eopc(w_st8,3); } else { if bw==4 { eopc(w_st32,4); } else { eopc(w_st64,4); } }
}
fn parr_as(){ var fi; var ty; var bw; var sa;
    if gfind()>=0 {
        t=gfind(); agt_=gtab[t+2]%16;
        epushsrc(cP_(),cL_());
        if agt_==0 { eopc(w_ld64,4); agt_=1; }
        adv(); adv();
        pexpr(); expect(']');
        if agt_==1 { epushi(8); eopc(w_mul,3); }
        eopc(w_add,3);
        expect('=');
        pexpr();
        eopc(w_swap,4);
        if agt_==1 { eopc(w_st64,4); } else { eopc(w_st8,3); }
        return;
    }
    if lfind()>=0 {                                        // local ptr p[i]=e -> *(p+i*8)=e
        t=lfind(); bw=locb[t/3]; sa=loca[t+2];
        if sa>0 { sa=0-(sa%1099511627776); }
        eldf(sa);
        adv(); adv(); pexpr(); expect(']');
        if bw==0 { epushi(8); eopc(w_mul,3); }
        eopc(w_add,3); expect('='); pexpr(); eopc(w_swap,4);
        if bw==0 { eopc(w_st64,4); } else { eopc(w_st8,3); }
        return;
    }
    if afind()>=0 {                                        // arg ptr p[i]=e -> *(p+i*8)=e
        t=afind(); bw=argb[t/3];
        eldf((nargs-1-(argt[t+2]%1099511627776))*8);
        adv(); adv(); pexpr(); expect(']');
        if bw==0 { epushi(8); eopc(w_mul,3); }
        eopc(w_add,3); expect('='); pexpr(); eopc(w_swap,4);
        if bw==0 { eopc(w_st64,4); } else { eopc(w_st8,3); }
        return;
    }
    if ocur<0 { err(E_ARR_NOCLASS); }
    fi=ffind(otab[ocur+2],otab[ocur+3]); if fi<549755813888 { err(E_NOT_ARRAY); }
    ty=0; if fi%549755813888>=274877906944 { ty=1; }
    eldf(thisq); epushi((fi%274877906944)*8); eopc(w_add,3);
    adv(); adv(); pexpr(); expect(']');
    if ty==0 { epushi(8); eopc(w_mul,3); }
    eopc(w_add,3); expect('='); pexpr(); eopc(w_swap,4);
    if ty==1 { eopc(w_st8,3); } else { eopc(w_st64,4); }
}

fn pestx(){
    // sys(N,..) как оператор: sys сам решает, сколько ячеек оставить (0 для void) —
    // общий `pop` ниже снял бы чужую ячейку и уполз бы стеком в локалы кадра.
    if cT_()==T_KW { if cL_()==K_SYS { if pk_()=='(' { lkw_=K_SYS; adv(); callkw(); return; } } }
    if cT_()==T_ID {
        if pk_()=='=' { passign(); return; }
        if pk_()=='.' { if ofind()>=0 { pstatic_(); return; } passign(); return; }
        if pk_()=='->' { passign(); return; }
        if pk_()=='+=' { passign_op('+'); return; }
        if pk_()=='-=' { passign_op('-'); return; }
        if pk_()=='*=' { passign_op('*'); return; }
        if pk_()=='/=' { passign_op('/'); return; }
        if pk_()=='%=' { passign_op('%'); return; }
        if pk_()=='&=' { passign_op('&'); return; }
        if pk_()=='^=' { passign_op('^'); return; }
        if pk_()=='|=' { passign_op('|'); return; }
        if pk_()=='<<=' { passign_op('<<'); return; }
        if pk_()=='>>=' { passign_op('>>'); return; }
        if pk_()=='[' { parr_as(); return; }
        if pk_()=='++' { pincd(1); return; }
        if pk_()=='--' { pincd(0-1); return; }
    }
    if cT_()=='*' { pdref(); return; }
    pexpr(); eopc(w_pop,3);
}
fn pstmt(){
    t=cT_();
    if isdecl_() { ptdecl(); return; }      // Type name [=e] ; — типизированный локал
    if t==T_KW {
        t=cL_();
        if t==K_VAR { plvar(); return; }
        if t==K_IF { pif(0); return; }
        if t==K_WHILE { pwhile(); return; }
        if t==K_FOR { pfor(); return; }
        if t==K_DO { pdo(); return; }
        if t==K_SWITCH { pswitch(); return; }
        if t==K_RETURN { preturn(); return; }
        if t==K_RET2 { adv(); expect('('); pexpr(); estf(0-8); expect(','); pexpr(); estf(0-16); expect(')'); expect(';'); eleave(0-16); efin(); return; }
        if t==K_BREAK { pbrk(); return; }
        if t==K_CONTINUE { pcont(); return; }
        if t>=K_PRN { pestx(); expect(';'); return; }
        err(E_KW_STMT);
    }
    if t=='{' { pblock(); return; }
    if t==';' { adv(); return; }
    pestx();
    expect(';');
}
fn pblock(){ expect('{'); while 1 { if cT_()=='}' { adv(); return; } if cT_()==0 { err(E_EOF_BLOCK); } pstmt(); } }

fn preturn(){ var ro;
    adv();
    if cT_()==';' { if ismain { eopc(w_halt,4); } else { if ocur>=0 { if pm_static_ { if nargs==0 { ro=0-8; } else { ro=(nargs-1)*8; } epushi(0); estf(ro); eleave(ro); } else { eleave(nargs*8); } } else { if nargs==0 { epushi(0); eleave(0-8); } else { eleave((nargs-1)*8); } } efin(); } adv(); return; }
    pexpr(); expect(';');
    if ismain { eopc(w_sys0,6); eopc(w_halt,4); return; }
    if ocur>=0 { if pm_static_ { if nargs==0 { ro=0-8; } else { ro=(nargs-1)*8; } } else { ro=nargs*8; } } else { if nargs==0 { ro=0-8; } else { ro=(nargs-1)*8; } }
    estf(ro); eleave(ro); efin();
}
fn pbrk(){ adv(); expect(';'); if brkd==0 { err(E_BREAK_OUT); } ejjmp(brks[(brkd-1)*4]); }
fn pcont(){ adv(); expect(';'); if brkd==0 { err(E_CONT_OUT); } ejjmp(brks[(brkd-1)*4+1]); }

fn pif(deep){ var if1_; var if2_;
    adv();
    pexpr();
    if1_=nlbl; nlbl=nlbl+1;
    if2_=nlbl; nlbl=nlbl+1;
    ejz(if1_);
    pstmt();
    if cT_()==T_KW { if cL_()==K_ELSE {
        adv();
        ejjmp(if2_);
        elab(if1_);
        if isK(K_IF) { pif(1); } else { pstmt(); }
        elab(if2_);
        return;
    } }
    elab(if1_);
}
fn lbpush(){ var b; b=brkd*4; brks[b]=wx_; brks[b+1]=wc_; brks[b+2]=wl_; brks[b+3]=slen_; brkd=brkd+1; }
fn lbrst(){ var b; b=(brkd-1)*4; wx_=brks[b]; wc_=brks[b+1]; wl_=brks[b+2]; slen_=brks[b+3]; }
fn pwhile(){
    adv();
    wl_=nlbl; nlbl=nlbl+1; wx_=nlbl; nlbl=nlbl+1; wc_=wl_;
    elab(wl_);
    pexpr();
    ejz(wx_);
    lbpush(); pblock(); lbrst();
    ejjmp(wl_);
    elab(wx_);
    brkd=brkd-1;
}
fn pdo(){
    adv();
    wl_=nlbl; nlbl=nlbl+1; wx_=nlbl; nlbl=nlbl+1; wc_=nlbl; nlbl=nlbl+1;
    elab(wl_);
    lbpush(); pblock(); lbrst();
    elab(wc_);
    if isK(K_WHILE)==0 { err(E_DO_WHILE); }
    adv();
    pexpr();
    ejmp(w_jnz,3,wl_);
    expect(';');
    elab(wx_);
    brkd=brkd-1;
}
// for: шаг копим в sbufb[brkd*128..]
fn pfor(){
    adv(); expect('(');
    if cT_()==';' { adv(); } else { pstmt(); }
    wl_=nlbl; nlbl=nlbl+1; wx_=nlbl; nlbl=nlbl+1; wc_=nlbl; nlbl=nlbl+1;
    elab(wl_);
    if cT_()==';' { } else { pexpr(); ejz(wx_); }
    expect(';');
    sbase=brkd*128;
    if cT_()==')' { } else {
        sbm_=1; sidx=sbase;
        pestx();
        slen_=sidx-sbase;
        sbm_=0;
    }
    expect(')');
    lbpush(); pblock(); lbrst();
    elab(wc_);
    scop_(sbase,slen_);
    ejjmp(wl_);
    elab(wx_);
    brkd=brkd-1;
}
fn scop_(b,l){ var i; i=0; while i<l { poke8(obuf+op,peek8(sbufb+b+i)); op=op+1; i=i+1; } }

fn pswitch(){
    adv(); pexpr();
    nl_=nl_+1; swl_=0-(nl_*8);
    estf(swl_);
    expect('{');
    wx_=nlbl; nlbl=nlbl+1;
    if brkd { wc_=brks[(brkd-1)*4+1]; } else { wc_=0; }
    lbpush();
    while 1 {
        if cT_()=='}' { adv(); break; }
        if isK(K_CASE) { // case K:
            adv(); swk_=nval(); adv(); expect(':');
            eldf(swl_); epushi(swk_); eopc(w_eq,2);
            swn_=nlbl; nlbl=nlbl+1;
            ejz(swn_);
            while 1 {
                if cT_()=='}' { break; }
                if isK(K_CASE) { break; }
                if isK(K_DEFAULT) { break; }
                pstmt();
            }
            elab(swn_);
            continue;
        }
        if isK(K_DEFAULT) { adv(); expect(':'); swn_=nlbl; nlbl=nlbl+1;
            while 1 {
                if cT_()=='}' { break; }
                if isK(K_CASE) { break; }
                if isK(K_DEFAULT) { break; }
                pstmt();
            }
            elab(swn_);
            continue;
        }
        err(E_BAD_SWITCH);
    }
    lbrst();
    elab(wx_);
    brkd=brkd-1;
}

// ============ const/var/fn/obj верхнего уровня ============
fn pconst(){ var neg; adv(); if istyp_() { adv(); skipstars_(); } sadd(ctab,&cop,0); adv(); expect('=');
    neg=0; if cT_()=='-' { adv(); neg=1; }
    ctab[cop-1]=nval(); if neg { ctab[cop-1]=0-ctab[cop-1]; }
    adv(); expect(';'); }
fn pgvar(){
    adv();
    np_=cP_(); nl2_=cL_();
    pgf_=0;
    dsrc(np_,nl2_); deo(58); deo(32);
    adv();
    if cT_()=='=' { // var x = v / "s"
        adv();
        if cT_()==T_STR { pgf_=3;
            dew(w_db,2); deo(32);
            dstr(cP_(),cL_()); deo(48); deo(10);
            adv(); goto pge;
        }
        pcv_=nval();
        dew(w_dq,2); deo(32); dhexc(pcv_); deo(10);
        adv(); goto pge;
    }
    if cT_()=='[' { // var a[N] | var a[N] byte
        adv(); pcv_=nval(); adv(); expect(']');
        if isK(K_BYTE) { pgf_=2; dew(w_db,2); deo(32);
            while pcv_ { deo(48); deo(32); pcv_=pcv_-1; }
            deo(10); adv(); goto pge;
        }
        pgf_=1; dew(w_dq,2); deo(32);
        while pcv_ { deo(48); deo(32); pcv_=pcv_-1; }
        deo(10); goto pge;
    }
    // var x;
    dew(w_dq,2); dew(w_zln,2); deo(10);
    pge:
    expect(';');
    gtab[gop]=np_; gtab[gop+1]=nl2_; gtab[gop+2]=pgf_; gop=gop+3;
}
fn saddp(){ }

// fn name(a,b,...) { ... }
fn pfn(){ var fnlen; var fnro;
    isirq_=isK(K_IRQFN);
    if isK(K_FN) { adv(); } else { if isK(K_IRQFN) { adv(); } }
    fnlen=cL_();
    if isctor_ { fnlen=4; } else { if cT_()==T_KW { fnlen=kwln(cL_()); } }   // kw-имя члена: alloc, exit, main...
    // имя метки fn:
    if ocur>=0 { // метод: метка Obj$m
        // нет — метка = Obj$m: печатаем имя obj + $ + имя
        // выводим "Obj$m:\n"
        esrc(otab[ocur],otab[ocur+1]); eo(36);
        if isctor_ { ew(w_init,4); } else { esrc(cP_(),fnlen); }
        eo(58); eo(10);
        if isctor_==0 {
            // регистрация метода
            mtab[mop]=otab[ocur+4]+otab[ocur+5]*3;
            mtab[mop+1]=cP_()-cP_(); // placeholder
            // имя метода в mtab: {obase,off,len}
            mtab[mop]=ocur;
            mtab[mop+1]=cP_(); mtab[mop+2]=fnlen;
            mop=mop+3; otab[ocur+5]=otab[ocur+5]+1;
        }
    } else {
        fntab[nfn_*2]=cP_(); fntab[nfn_*2+1]=fnlen; nfn_=nfn_+1;   // &f -> pusha
        esrc(cP_(),fnlen); eo(58); eo(10);
    }
    ismain=0;
    if cT_()==T_KW { if cL_()==K_MAIN { if ocur<0 { ismain=1; } } }
    adv();
    // параметры
    nargs=0; aop=0;
    expect('(');
    while cT_()!=')' {
        var aoi; var ab; aoi=0-1; ab=0;
        if istyp_() { aoi=tyoi_; adv(); skipstars_(); if tyby_ && typtr_>0 { ab=1; } }
        else { if reqty_ { err(E_ARG_NOTYPE); } }
        if aoi<0 { sadd(argt,&aop,nargs); } else { sadd(argt,&aop, nargs + (aoi+1)*F_OBJ); }
        argb[aop/3-1]=ab;
        nargs=nargs+1; adv();
        if cT_()==',' { adv(); }
    }
    adv();
    nl_=0; lop=0; ismain_=ismain; thisq=nargs*8;
    if ismain { margc_=nargs; }
    sav_o=op; // позиция для патча enter
    eopc(w_enter0,14);
    pblock();
    // конец: main -> halt, else leave
    if ismain==0 { if ocur>=0 { if pm_static_ { if nargs==0 { fnro=0-8; } else { fnro=(nargs-1)*8; } epushi(0); estf(fnro); eleave(fnro); } else { eleave(nargs*8); } } else { if nargs==0 { epushi(0); eleave(0-8); } else { eleave((nargs-1)*8); } } efin(); }
    else { eopc(w_halt,4); }
    // патч enter: enter + 8hex
    entp_=nl_*8;
    // перезапишем через ehex8 в temp — проще: запишем заново
    // перезапись байтов enter: "        enter " = 14 байт, потом 8 hex
    ehex8_at(sav_o+14,nl_*8);
}
fn ehex8_at(pos,v){ var s; var d; s=28; while s>=0 { d=(v>>s)&15; if d<10 { poke8(obuf+pos,48+d); } else { poke8(obuf+pos,87+d); } pos=pos+1; s=s-4; } }

// obj Name { поля; fn методы }
fn pobj(){
    var ob;
    adv(); // 'obj'
    // регистрация: {noff,nlen,fbase,nfld,mbase,nmth}
    otab[oop]=cP_(); otab[oop+1]=cL_(); otab[oop+2]=fop; otab[oop+3]=0; otab[oop+4]=mop; otab[oop+5]=0;
    ob=oop; oop=oop+6; ocur=ob;
    adv(); expect('{');
    while cT_()!='}' {
        if cT_()==T_KW { if cL_()==K_FN { // fn метод
            pfn(); continue;
        } }
        if cT_()==T_ID { // поле: имя ';'
            ftab[fop]=ob; ftab[fop+1]=cP_(); ftab[fop+2]=cL_(); ftab[fop+3]=otab[ob+3]; fop=fop+4;
            otab[ob+3]=otab[ob+3]+1;
            adv(); expect(';'); continue;
        }
        err(E_OBJ_MEMBER);
    }
    adv();
    ocur=0-1;
}

// ===== n-язык: type + статическая типизация =====
// type Name { [mods] Type field; [mods] RetType method(typed args) {} }
fn ptype(){
    var ob; var moi;
    adv(); // 'type'
    otab[oop]=cP_(); otab[oop+1]=cL_(); otab[oop+2]=fop; otab[oop+3]=0; otab[oop+4]=mop; otab[oop+5]=0;
    ob=oop; oop=oop+6; ocur=ob; ctortab[ob]=0;
    adv(); expect('{');
    while cT_()!='}' {
        if isK(K_FN) { pm_static_=0; pfn(); continue; }
        if isK(K_IRQFN) { pm_static_=0; pfn(); continue; }        // irqfn-метод: метка Type$h + iret
        pmods_();
        if isK(K_IRQFN) { pfn(); continue; }        // public irqfn h()
        if cT_()==T_ID { if ofind()==ob { if pk_()=='(' { isctor_=1; reqty_=1; pfn(); reqty_=0; isctor_=0; ctortab[ob]=nargs+1; continue; } } }
        if istyp_() { moi=tyoi_; adv(); skipstars_();
            if cT_()==T_ID { }
            else { if cT_()==T_KW { if cL_()==K_MAIN { entry_oi=ob; entry_st_=pm_static_; entry_np_=cP_(); entry_wait_=1; } }
                else { err(E_MEMBER_REQ); } }
            if pk_()=='(' { reqty_=1; pfn(); reqty_=0; if entry_wait_ { entry_na_=nargs; entry_wait_=0; } continue; }
            if pm_static_ { // static T f; -> глобал Type$f: dq 0 (модульный синглтон/состояние)
                sftab[sfop]=ob; sftab[sfop+1]=cP_(); sftab[sfop+2]=mlen_(); sftab[sfop+3]=moi+1; sfop=sfop+4;
                dsrc(otab[ob],otab[ob+1]); deo(36); dsrc(cP_(),cL_()); deo(58); deo(32); dew(w_dq,2); dew(w_zln,2); deo(10);
                adv(); expect(';'); continue;
            }
            // поле: obj-тип в старших битах ftab (idx + (oi+1)*2^40); примитив — только idx
            pfield_(ob,moi);
            while cT_()==',' { adv(); if cT_()!=T_ID { err(E_FIELD_COMMA); } pfield_(ob,moi); }
            expect(';'); continue;
        }
        if cT_()==T_ID { // bare-поле (легаси): имя ';' — int-подобное
            ftab[fop]=ob; ftab[fop+1]=cP_(); ftab[fop+2]=cL_(); ftab[fop+3]=otab[ob+3]; fop=fop+4;
            otab[ob+3]=otab[ob+3]+1;
            adv(); expect(';'); continue;
        }
        err(E_MEMBER_DECL);
    }
    adv();
    ocur=0-1;
}

// Type name [= e] ; — типизированный локал (oi>=0 obj)
fn plvar2(oi,ptr){
    var sz2; var cn2; var na2;
    np_=cP_(); nl2_=cL_();
    if oi>=0 {
        sz2=otab[oi+3];
        loca[lop]=np_; loca[lop+1]=nl2_; loca[lop+2]=((nl_+1)*8) + oi*F_OBJ; lop=lop+3; locb[lop/3-1]=0;
        nl_=nl_+sz2;
        adv();
        lvd_=0;
        if cT_()=='=' { adv(); pexpr(); lvd_=1; }
        else { if cT_()=='(' {
            if ptr>0 { err(E_CTOR_ON_PTR); }
            epushi(sz2*8); esys(3); cn2=ctortab[oi]; na2=callargs2();
            if cn2>0 { if na2!=cn2-1 { err(E_CTOR_ARGC); } ecallinit(oi); } else { if na2!=0 { err(E_CTOR_NONE); } }
            lvd_=1;
        } else { if ptr==0 { epushi(sz2*8); esys(3); cn2=ctortab[oi]; if cn2>1 { err(E_CTOR_REQ); } if cn2==1 { ecallinit(oi); } lvd_=1; } } }
        expect(';');
        if lvd_==0 { epushi(0); }
        estf(0-((nl_-sz2+1)*8));
        return;
    }
    sadd(loca,&lop,0-((nl_+1)*8)); locb[lop/3-1]=0; if tyby_ && ptr>0 { locb[lop/3-1]=1; } nl_=nl_+1;
    adv();
    lvd_=0; if cT_()=='=' { adv(); pexpr(); lvd_=1; }
    expect(';');
    if lvd_==0 { epushi(0); }
    estf(0-(nl_*8));
}
// Type name [;|=v|[N]] ; — типизированный глобал (cur = имя)
fn pgvar2(){
    np_=cP_(); nl2_=cL_();
    pgf_=0;
    dsrc(np_,nl2_); deo(58); deo(32);
    adv();
    if cT_()=='=' {
        adv();
        if cT_()==T_STR { pgf_=3; dew(w_db,2); deo(32); dstr(cP_(),cL_()); deo(48); deo(10); adv(); goto pg2e; }
        pcv_=nval(); dew(w_dq,2); deo(32); dhexc(pcv_); deo(10); adv(); goto pg2e;
    }
    if cT_()=='[' {
        adv(); pcv_=nval(); adv(); expect(']');
        if tyby_ { if typtr_==0 { pgf_=2; dew(w_db,2); deo(32); while pcv_ { deo(48); deo(32); pcv_=pcv_-1; } deo(10); goto pg2e; } }
        pgf_=1; dew(w_dq,2); deo(32); while pcv_ { deo(48); deo(32); pcv_=pcv_-1; } deo(10); goto pg2e;
    }
    dew(w_dq,2); dew(w_zln,2); deo(10);
    pg2e:
    expect(';');
    if gv_ty_>=0 { pgf_=pgf_+(gv_ty_+1)*16; }   // Type* g — тип в старших битах
    gtab[gop]=np_; gtab[gop+1]=nl2_; gtab[gop+2]=pgf_; gop=gop+3;
}
// stmt: Type name — декларация локала?
fn isdecl_(){ if istyp_()==0 { return 0; }
    if pk_()==T_ID { return 1; }
    if pk_()==42 { return 1; }   // Type* name
    return 0;
}
fn ptdecl(){ var oi3; var ptr3;
    oi3=tyoi_; adv(); skipstars_(); ptr3=typtr_;
    if cT_()!=T_ID { err(E_VAR_NAME); }
    plvar2(oi3,ptr3);
}

fn parse(){
    while cT_() {
        if isK(K_IRQFN) { reqty_=0; pfn(); continue; }
        if isK(K_FN) { reqty_=0; pfn(); continue; }
        if isK(K_VAR) { pgvar(); continue; }
        if isK(K_CONST) { pconst(); continue; }
        if isK(K_OBJ) { pobj(); continue; }
        if isK(K_TYPE) { ptype(); continue; }
        if istyp_() { // RetType name(...) | Type name ;|=|[N]
            gv_ty_=tyoi_;
            adv(); skipstars_();
            if cT_()==T_ID { }
            else { if cT_()==T_KW { if cL_()==K_MAIN { } else { err(E_DECL_NAME); } } else { err(E_DECL_NAME); } }
            if pk_()=='(' { reqty_=1; pfn(); reqty_=0; continue; }
            pgvar2(); continue;
        }
        err(E_TOP_DECL);
    }
}

fn main(){
    var rootsrc; var rootsize; var rootpath; var rootlen;
    rootsrc=fread("in.n"); rootpath="in.n"; rootlen=4;
    if rootsrc==0 { rootsrc=fread("in.nvm"); rootpath="in.nvm"; rootlen=6; }
    rootsize=gsz;
    impbuf=alloc(33554432); implen=0; impcap=33554432;
    imptab=alloc(6144); impcount=0;
    impModule(rootpath,rootlen,rootsrc,rootsize);
    src=impbuf; se=implen;
    obuf=alloc(8388608);
    dobuf=alloc(2097152);
    sbufb=alloc(1048576);
    tbuf=alloc(4194304);
    loca=alloc(1048576); locb=alloc(262144);
    argt=alloc(65536); argb=alloc(65536);
    gtab=alloc(65536);
    ctab=alloc(65536);
    stab=alloc(262144);
    otab=alloc(65536);
    ftab=alloc(262144); fntab=alloc(16384); nfn_=0;
    mtab=alloc(262144); sftab=alloc(65536); sfop=0; ctortab=alloc(65536);
    brks=alloc(2048);
    ebuf=alloc(512);
    srcb=src;
    ocur=0-1; op=0; dop=0; brkd=0; nlbl=0; sep_=0; sbm_=0; oop=0; fop=0; mop=0;
    entry_oi=0-1; entry_st_=0; entry_np_=0; gv_ty_=0-1; margc_=0; entry_na_=0; entry_wait_=0;
    ecall(w_entry,7); eopc(w_halt,4);
    tknz(); tc=0;
    parse();
    // __entry — пролог точки входа: type X { [static] void main() } | легаси main()
    ew(w_entry,7); eo(58); eo(10);
    eopc(w_enter0,14);
    if entry_oi>=0 {
        if entry_st_==0 { epushi(otab[entry_oi+3]*8); esys(3); }   // new X
        if entry_na_==2 { ecall(w_argi,9); epushd(w_args,6); eopc(w_ld64,4); epushd(w_kws,5); eopc(w_ld64,4); }
        eins(w_call,4); eo(32); esrc(otab[entry_oi],otab[entry_oi+1]); eo(36); esrc(entry_np_,4); eo(10);
    } else {
        if margc_==2 { ecall(w_argi,9); epushd(w_args,6); eopc(w_ld64,4); epushd(w_kws,5); eopc(w_ld64,4); }
        ecall(w_main,4);
    }
    epushi(0); esys(0); eopc(w_halt,4);
    // data секция
    eo(10); eo(46); eo(100); eo(97); eo(116); eo(97); eo(10);
    // dobuf -> обычный вывод
    var i; i=0;
    while i<dop { poke8(obuf+op,peek8(dobuf+i)); op=op+1; i=i+1; }
    ew(w_gsz,3); eo(58); eo(32); ew(w_dq,2); eo(32); eo(48); eo(10);
    fwrite("outx.nbt",obuf,op);
    exit(0);
}

