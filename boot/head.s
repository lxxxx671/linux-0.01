[BITS 32]

; Внешние символы из C-кода ядра (kernel/sched.c и init/main.c)
extern stack_start
extern main

; Экспортируем таблицы для остального ядра
global _start, startup_32, idt, gdt, pg_dir, tmp_floppy_area

section .text

; Точка входа (адрес 0x00000000, куда прыгает boot.asm)
_start:
startup_32:
    ; 1. Настраиваем сегменты данных и стек ядра
    mov eax, 0x10              ; Селектор данных из временной GDT (0x10)
    mov ds, ax
    mov es, ax
    mov fs, ax
    mov gs, ax
    lss esp, [stack_start]     ; Загружаем SS:ESP из структуры stack_start (в sched.c)

    ; 2. Инициализируем постоянные IDT и GDT
    call setup_idt
    call setup_gdt

    ; Перезагружаем сегментные регистры после смены GDT
    mov eax, 0x10
    mov ds, ax
    mov es, ax
    mov fs, ax
    mov gs, ax
    lss esp, [stack_start]

    ; 3. Проверяем, включена ли линия A20 (нет ли заворота памяти на 1 МБ)
    xor eax, eax
check_a20:
    inc eax
    mov [0x000000], eax
    cmp eax, [0x100000]
    je check_a20               ; Если значения совпали — A20 не включилась, висим здесь

    ; 4. Проверка наличия математического сопроцессора (x87 FPU)
    mov eax, cr0
    and eax, 0x80000011        ; Оставляем только биты PG, ET, PE
    test al, 0x10              ; Проверяем бит ET (Extension Type)
    jne fpu_ok
    or eax, 0x04               ; Если сопроцессора нет — ставим бит EM (эмуляция)
fpu_ok:
    mov cr0, eax

    ; 5. Настройка страничной адресации (Paging) и прыжок в main()
    jmp setup_paging

; --- Заполнение таблицы прерываний (256 заглушек ignore_int) ---
setup_idt:
    lea edx, [ignore_int]
    mov eax, 0x00080000        ; Селектор кода 0x08 в старших 16 битах
    mov ax, dx                 ; Младшие 16 бит адреса обработчика
    mov dx, 0x8E00             ; Флаги: Interrupt Gate, DPL=0, Present

    lea edi, [idt]
    mov ecx, 256
rp_sidt:
    mov [edi], eax
    mov [edi + 4], edx
    add edi, 8
    loop rp_sidt

    lidt [idt_descr]
    ret

; --- Загрузка постоянной GDT ---
setup_gdt:
    lgdt [gdt_descr]
    ret

; --- Разметка памяти под таблицы страниц (ровно по границам 4 КБ!) ---
; Важно: pg_dir находится по адресу 0x00000, поэтому при включении
; страничной адресации код выше будет перезаписан каталогом страниц!
align 4096
pg_dir:

align 4096
pg0:
    times 4096 db 0

align 4096
pg1:
    times 4096 db 0

align 4096
pg2:
    times 4096 db 0

align 4096
pg3:
    times 4096 db 0

align 4096
; Буфер для DMA флоппи-дисковода (нужен драйверу floppy.c, чтобы не пересекать границу 64 КБ)
tmp_floppy_area:
    times 1024 db 0

; --- Заглушка для необработанных прерываний ---
align 4
ignore_int:
    push eax
    push ecx
    push edx
    push ds
    push es
    push fs
    mov eax, 0x10
    mov ds, ax
    mov es, ax
    mov fs, ax
    ; В оригинале здесь вызывается printk("Unknown interrupt\n\r")
    pop fs
    pop es
    pop ds
    pop edx
    pop ecx
    pop eax
    iret

; --- Включение страничной адресации (16 МБ физической памяти 1-в-1) ---
align 4
setup_paging:
    ; Очищаем 5 страниц памяти (pg_dir + pg0..pg3 = 5 * 1024 двойных слов)
    mov ecx, 1024 * 5
    xor eax, eax
    xor edi, edi               ; Начинаем прямо с адреса 0x00000 (pg_dir)
    cld
    rep stosd

    ; Прописываем 4 таблицы страниц в каталог pg_dir (флаги: Present + R/W + User = 7)
    mov dword [pg_dir + 0],  pg0 + 7
    mov dword [pg_dir + 4],  pg1 + 7
    mov dword [pg_dir + 8],  pg2 + 7
    mov dword [pg_dir + 12], pg3 + 7

    ; Заполняем все 4 таблицы страниц (от конца pg3 к началу pg0)
    mov edi, pg3 + 4092        ; Последняя запись в 4-й таблице
    mov eax, 0x00FFF007        ; Физический адрес 16 МБ - 4 КБ + флаги (7)
    std                        ; Идем в обратном направлении (DF = 1)
fill_pages:
    stosd
    sub eax, 0x1000            ; Шаг 4 КБ вниз
    jge fill_pages
    cld                        ; Возвращаем направление вперед (DF = 0)

    ; Указываем процессору адрес каталога страниц (0x00000)
    xor eax, eax
    mov cr3, eax

    ; Включаем страничную адресацию (бит PG = 0x80000000 в CR0)
    mov eax, cr0
    or eax, 0x80000000
    mov cr0, eax

    ; Передаем управление в C-функцию main()!
    push 0                     ; envp = NULL
    push 0                     ; argv = NULL
    push 0                     ; argc = 0
    call main

    ; Если main() вдруг вернется — уходим в бесконечный цикл
halt_loop:
    hlt
    jmp halt_loop

; --- Дескрипторы и таблицы ---
align 4
    dw 0
idt_descr:
    dw 256 * 8 - 1             ; Лимит IDT (2048 байт)
    dd idt                     ; Линейный адрес IDT

align 4
    dw 0
gdt_descr:
    dw 256 * 8 - 1             ; Лимит GDT (2048 байт)
    dd gdt                     ; Линейный адрес GDT

align 8
idt:
    times 256 dq 0             ; 256 пустых дескрипторов прерываний

gdt:
    dq 0x0000000000000000      ; 0x00: Нулевой дескриптор
    dq 0x00c09a00000007ff      ; 0x08: Код ядра (8 МБ, база 0x0, R/X)
    dq 0x00c09200000007ff      ; 0x10: Данные ядра (8 МБ, база 0x0, R/W)
    dq 0x0000000000000000      ; 0x18: Временный (не используется)
    times 252 dq 0             ; Место под дескрипторы TSS и LDT для задач (процессов)
