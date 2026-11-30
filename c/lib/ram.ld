/* ram.ld - C programs loaded into user RAM by the MON68K LO command.
 *
 *   $01000          .text (crt0 first; LO sets PC here, so GO starts it)
 *                   .rodata, .data, .bss
 *   _end ..         heap (malloc/sbrk), grows up
 *   .. __stack_top  stack, grows down from below the monitor's USP area
 *
 * The program runs in supervisor mode on the stack crt0 sets (__stack_top).
 * The monitor's own default SSP ($80000) and USP ($7F000) are left alone.
 */
OUTPUT_FORMAT("elf32-m68k")
OUTPUT_ARCH(m68k)
ENTRY(_start)

MEMORY
{
    ram (rwx) : ORIGIN = 0x01000, LENGTH = 0x7E000   /* $01000-$7EFFF */
}

__stack_top  = ORIGIN(ram) + LENGTH(ram);            /* $7F000 */
__stack_size = 0x4000;                               /* heap stops 16K below */

SECTIONS
{
    .text : {
        KEEP(*(.text.start))
        *(.text .text.* .gnu.linkonce.t.*)
        . = ALIGN(4);
        KEEP(*(.init)) KEEP(*(.fini))
        __preinit_array_start = .; KEEP(*(.preinit_array)) __preinit_array_end = .;
        __init_array_start = .;
        KEEP(*(SORT(.init_array.*))) KEEP(*(.init_array))
        KEEP(*(SORT(.ctors.*))) KEEP(*(.ctors))
        __init_array_end = .;
        __fini_array_start = .;
        KEEP(*(SORT(.fini_array.*))) KEEP(*(.fini_array))
        KEEP(*(SORT(.dtors.*))) KEEP(*(.dtors))
        __fini_array_end = .;
        *(.rodata .rodata.* .gnu.linkonce.r.*)
        . = ALIGN(4);
    } > ram

    .data : {
        *(.data .data.* .gnu.linkonce.d.*)
        *(.sdata .sdata.*)
        . = ALIGN(4);
    } > ram

    .bss (NOLOAD) : {
        __bss_start = .;
        *(.sbss .sbss.*) *(.bss .bss.* .gnu.linkonce.b.*) *(COMMON)
        . = ALIGN(4);
        __bss_end = .;
    } > ram

    _end = .;
    end = .;
    __heap_start = .;
    __heap_end = __stack_top - __stack_size;
    ASSERT(__heap_start <= __heap_end, "program too big for RAM")

    /DISCARD/ : { *(.note.*) *(.comment) *(.eh_frame) }
}
