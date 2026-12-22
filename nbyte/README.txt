nbyte

Тулчейн nlang: интерпретатор .nb и байткод-гости, которыми
собирается стек.

Бинарники VM не хранятся в репозитории — они порождаются
генераторами из gen/ (nbyte.exe для Windows, nbyte_x64lin для
Linux x86_64, nbyte_a64 для aarch64).

Формат .nb:

  Текстовый файл: каждый байт записан парой hex-символов,
  пробелы игнорируются, ; — комментарий до конца строки.
  После декодирования:

    0   4    'N','B',01,00   магия и версия
    4   4    u32 code_size
    8   4    u32 data_size
    12  ..   код
    ..  ..   данные (блоб: строки, таблицы)

  VM стековая, ячейки 64 бита. Опкоды и обработчики — gen/ops_x64.sh.
  Хост-сервисы через sys N:

    0 exit, 1 print(ptr,len), 2 pint(v), 3 alloc(n)->ptr,
    4 fwrite(path,ptr,len), 5 fread(path)->[ptr,len], 16 argv

src — тулчейн на n:

  nvmc.nit    компилятор n -> .nbt (написан на NIT, собирается nitc)
  nitc.nbt    компилятор nit -> .nbt (на байткоде)
  npp.n       компилятор n++ -> .nbt (npp.nb — его байткод)
  nlang.n     драйвер: program.n -> нативный ELF + запуск
  nlx64.n     .nb -> нативный x64 ELF
  nla64so.n   .nb -> aarch64 .so для Android NativeActivity
  nelf.nvm    .nb -> x86_64 linux ELF (статический ET_EXEC)
  np.n        патчер файлов (замена текста)

seed/ — байткод-гости (.nb, исполняются VM):

  nvmc.nb   компилятор n
  nitc.nb   компилятор nit
  npp.nb    в src/ — компилятор n++
  asm.nb    .nbt -> .nb (ассемблер, два прохода, метки, .data)


  Гости читают и пишут файлы с фиксированными именами в текущей
  директории: in.n / in.nit / in.npp / in.nbt / in.nb,
  outx.nbt / out.nb / out.bin.

lib — стандартная библиотека .npp:

  str strcat buf          строки и буферы
  list map smap tree      контейнеры
  args fs fm              аргументы, файлы, float-математика

  zipfile axml manifest   сборка ZIP/APK и манифеста
  sha256 rsa bignum sign  крипто и подпись APK

gen — bootstrap-генераторы (ps1 + bash порты):

  gen_vm / gen_x64vm / gen_a64vm   VM (nbyte.exe, nbyte_x64lin, nbyte_a64)
  gen_prog / gen_asm   начальные программы
  gen_nlx64_heap / gen_nla64so   трансляторы в машкод (ELF)
  ops_x64 / x64 / a64 / v2emit     эмиттеры опкодов и инструкций

  Генераторы использовались для первичной сборки. Переносятся на n.

Самосборка:

  asm.nb собирает сам себя через собственный .nbt-формат и
  воспроизводит себя побайтово.
