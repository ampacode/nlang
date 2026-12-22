nlang

n и n++ — компилируемые языки и самособирающийся тулчейн.

Ядро — nbyte: интерпретатор байткода .nb в несколько килобайт.
.nb — текстовый файл с hex-байтами, открывается в любом редакторе.
Компиляторы написаны на самом n: nvmc (n -> .nbt), npp (n++ -> .nbt),
трансляторы .nb в машинный код x64 и aarch64.

Структура:

  nbyte/src    исходники тулчейна на n (компиляторы и трансляторы)
  nbyte/lib    стандартная библиотека .npp
  nbyte/seed   байткод-гости .nb (nvmc, nitc, asm)
  nbyte/gen    генераторы VM и .nb-файлов — bootstrap-слой


Пайплайн:

  program.n   -> nvmc -> .nbt -> asm -> .nb -> nbyte
  program.npp -> npp  -> .nbt -> asm -> .nb -> nbyte

  .nb дальше транслируется в нативный ELF без интерпретатора:
  nlx64 (x64 ELF), nelf (linux ELF), nla64so (android .so).

Запуск гостя (VM-бинарь порождается генераторами из nbyte/gen):

  nbyte_x64lin seed/nvmc.nb      # читает in.n, пишет outx.nbt
  nbyte_x64lin seed/asm.nb       # читает in.nbt, пишет out.nb

Документы: nbyte/README.txt — карта файлов и форматы.

Лицензия: MIT (LICENSE).
