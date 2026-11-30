# C for the core68008

GCC 16 (m68k-elf) and newlib-nano for C programs that run in RAM under
MON68K: build a `.s28`, `LO` it, `GO`.

## Setup (once)

    brew install m68k-elf-gcc          # gcc + binutils, includes a 68000 libgcc
    sh tools/build-newlib.sh           # newlib 4.5 for -mcpu=68000, ~2 min,
                                       # installs in ~/opt/m68k-newlib (PREFIX=... to change)

## Build and run

    make                 # examples/*.c -> examples/NAME.s28 (+ .elf, .map, .lst)
    make test            # LO + GO examples/hello.s28 in the board emulator, compare with test/hello.out

On the board: `LO`, send `examples/hello.s28` (with term.py), `GO`.
LO sets the PC to the entry point ($01000), so no address is needed.

Your own program in another folder:

    make -f ~/projects/core-68008/c/prog.mk PROG=game SRCS="game.c util.c"

`PRINTF_FLOAT=1` adds `%f`/`%e`/`%g` to printf/scanf (newlib-nano leaves them
out; costs about 20K). Floating point itself is software (libgcc), and libm works.

## What is here

| File | |
|---|---|
| `lib/ram.ld` | Linker script: code, data, bss from $01000; heap after `_end`; stack top $7F000 (below the monitor's USP/SSP areas), heap stops 16K below it |
| `lib/crt0.S` | `_start`: sets SP, clears .bss, runs constructors, `exit(main(0, NULL))`; `_exit` does the monitor EXIT call (D1 = exit code, `R` shows it) |
| `lib/syscalls.c` | newlib stubs: `write` to the console (`\n` -> CR LF), `read` from stdin by line through the monitor's GETLINE (echo and editing; Ctrl-C = EOF), `sbrk` for malloc, no files |
| `include/mon.h` | Every TRAP #15 call as an inline function: `mon_putc`, `mon_getc`, `mon_getc_nb`, `mon_kbhit`, `mon_getline`, `mon_puthex`, `mon_led`, `mon_setvec`, `mon_info`, ... |
| `prog.mk` | Compile/link rules (`-mcpu=68000 -Os`, `--gc-sections`) |
| `tools/srec28.py` | objcopy S-records -> S2/S8 records (the `.s28` format) |
| `tools/build-newlib.sh` | Builds and installs newlib-nano |

## Notes

- Programs run in supervisor mode, like assembler programs started with GO.
  After the EXIT, `GO` again restarts the program from `_start`.
- hello.s28 is 7K of code (printf, malloc, fgets); a load takes a few
  seconds at 38400 baud.
- Don't add `-msoft-float`: with it gcc picks the 68020 soft-float libgcc,
  whose calls (`bsr.l`) give an address error on the 68008. The 68000
  multilib is soft-float already.
- Use `mon_putc`/`mon_puts` for raw output (no CR added); stdio adds CR to
  every `\n`.
