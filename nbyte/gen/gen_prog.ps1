# gen_prog.ps1 — пишет start.nb: программа на байткоде, ТЕКСТОМ.
# Файл = hex-пары байт. Пробелы/переводы строк игнорируются,
# ';' — комментарий. Читается в любом текстовом редакторе.
# Печатает "10! = 3628800" циклом через кучу и call/ret.
param([string]$Out = "start.nb")

. $PSScriptRoot\x64.ps1

# ---------- данные ----------
$DATA = [System.Collections.Generic.List[byte]]::new()
function DB { param([int[]]$v) foreach($x in $v){ $DATA.Add([byte]($x -band 0xFF)) } }
$off_slot = $DATA.Count; DB (@(0)*8)                    # переменная: адрес mem
$str = [System.Text.Encoding]::ASCII.GetBytes("10! = ")
$off_str = $DATA.Count; DB $str
$off_nl  = $DATA.Count; DB 0x0A

# ---------- код: каждая инструкция = строка с комментарием ----------
$lines = [System.Collections.Generic.List[object]]::new()
function I { param([string]$note,[scriptblock]$emit)
    $s = Pos
    & $emit
    $script:lines.Add(@{p=$s; n=$note}) }

I "pushb 16"      { U8 0x02,16 }
I "sys alloc"     { U8 0x30,3 }                       # -> mem
I "pushd slot"    { U8 0x03; U32 $off_slot }
I "st64"          { U8 0x2B }                         # slot = mem
I "pushi 1"       { U8 0x01; U64 1 }
I "pushd slot"    { U8 0x03; U32 $off_slot }
I "ld64"          { U8 0x29 }                         # -> mem
I "st64"          { U8 0x2B }                         # mem[0] = 1 (acc)
I "pushb 10"      { U8 0x02,10 }
I "pushd slot"    { U8 0x03; U32 $off_slot }
I "ld64"          { U8 0x29 }
I "pushb 8"       { U8 0x02,8 }
I "add"           { U8 0x10 }                         # -> mem+8
I "st64"          { U8 0x2B }                         # mem[8] = 10 (i)

L "loop"
I "loop:"         { U8 0x03; U32 $off_slot }
I "  ld64"        { U8 0x29 }
I "  pushb 8"     { U8 0x02,8 }
I "  add"         { U8 0x10 }
I "  ld64"        { U8 0x29 }                         # -> i
I "  pushb 1"     { U8 0x02,1 }
I "  gt"          { U8 0x1E }                         # i>1
I "  jz end"      { U8 0x21; Rel32 "end" }
I "  pushd slot"  { U8 0x03; U32 $off_slot }
I "  ld64"        { U8 0x29 }                         # -> mem
I "  ld64"        { U8 0x29 }                         # -> acc
I "  pushd slot"  { U8 0x03; U32 $off_slot }
I "  ld64"        { U8 0x29 }
I "  pushb 8"     { U8 0x02,8 }
I "  add"         { U8 0x10 }
I "  ld64"        { U8 0x29 }                         # -> i
I "  mul"         { U8 0x12 }                         # -> acc*i
I "  pushd slot"  { U8 0x03; U32 $off_slot }
I "  ld64"        { U8 0x29 }                         # -> mem
I "  st64"        { U8 0x2B }                         # mem[0] = acc*i
I "  pushd slot"  { U8 0x03; U32 $off_slot }
I "  ld64"        { U8 0x29 }
I "  pushb 8"     { U8 0x02,8 }
I "  add"         { U8 0x10 }
I "  ld64"        { U8 0x29 }                         # -> i
I "  pushb 1"     { U8 0x02,1 }
I "  sub"         { U8 0x11 }                         # -> i-1
I "  pushd slot"  { U8 0x03; U32 $off_slot }
I "  ld64"        { U8 0x29 }
I "  pushb 8"     { U8 0x02,8 }
I "  add"         { U8 0x10 }
I "  st64"        { U8 0x2B }                         # mem[8] = i-1
I "  jmp loop"    { U8 0x20; Rel32 "loop" }
L "end"
I "end:"          { U8 0x03; U32 $off_str }
I "  pushb 6"     { U8 0x02,6 }
I "  sys print"   { U8 0x30,1 }                       # "10! = "
I "  pushd slot"  { U8 0x03; U32 $off_slot }
I "  ld64"        { U8 0x29 }
I "  ld64"        { U8 0x29 }                         # -> acc
I "  sys pint"    { U8 0x30,2 }
I "  call nl"     { U8 0x23; Rel32 "print_nl" }
I "  halt"        { U8 0x00 }

L "print_nl"
I "print_nl:"     { U8 0x03; U32 $off_nl }
I "  pushb 1"     { U8 0x02,1 }
I "  sys print"   { U8 0x30,1 }
I "  ret"         { U8 0x24 }

Resolve-Code -text_rva 0
$CODE = $script:C.ToArray()

# ---------- собираем текст ----------
function HexLine { param([int[]]$bytes,[string]$note)
    $h = ($bytes | ForEach-Object { $_.ToString("X2") }) -join ' '
    return ($h.PadRight(32) + "; " + $note) }

$TXT = [System.Collections.Generic.List[string]]::new()
$TXT.Add("; start.nb — факториал 10 на байткоде")
$TXT.Add("; каждая строка = байты hex + комментарий")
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
$TXT.Add((HexLine @($DATA[0..7]) "slot (mem ptr)"))
$TXT.Add((HexLine @($DATA[$off_str..($off_nl-1)]) "`"10! = `""))
$TXT.Add((HexLine @($DATA[$off_nl]) "`"\n`""))

[System.IO.File]::WriteAllText("$PSScriptRoot\$Out", ($TXT -join "`r`n") + "`r`n")
Write-Output ("start.nb: текст, " + $TXT.Count + " строк (код=" + $CODE.Count + " данные=" + $DATA.Count + ")")
