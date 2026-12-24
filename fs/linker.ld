OUTPUT_FORMAT(elf64-x86-64)
OUTPUT_ARCH(i386:x86-64)
ENTRY(kmain)

PHDRS
{
    text    PT_LOAD    FLAGS((1 << 0) | (1 << 2)) ; /* Execute + Read */
    rodata  PT_LOAD    FLAGS((1 << 2)) ;            /* Read only */
    data    PT_LOAD    FLAGS((1 << 1) | (1 << 2)) ; /* Write + Read */
}

SECTIONS
{
    /* Размещаем ядро в верхней половине 64-битной памяти (Higher Half) */
    . = 0xffffffff80000000;

    /* Исполняемый код ядра */
    .text : {
        *(.text .text.*)
    } :text

    . = ALIGN(CONSTANT(MAXPAGESIZE));

    /* Константы и запросы для загрузчика Limine */
    .rodata : {
        *(.rodata .rodata.*)
        KEEP(*(.requests_start_marker))
        KEEP(*(.requests))
        KEEP(*(.requests_end_marker))
    } :rodata

    . = ALIGN(CONSTANT(MAXPAGESIZE));

    /* Инициализированные глобальные переменные */
    .data : {
        *(.data .data.*)
    } :data

    /* Неинициализированные переменные (обнуляются при загрузке) */
    .bss : {
        *(.bss .bss.*)
        *(COMMON)
    } :data

    /* Выкидываем лишнюю отладочную шелуху, мешающую загрузчику */
    /DISCARD/ : {
        *(.eh_frame*)
        *(.note .note.*)
    }
}
