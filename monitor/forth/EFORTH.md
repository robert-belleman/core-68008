# eForth 1.0 for MON68K

A Forth for the core68008 board, in the flash at $B0000 next to the monitor and EhBASIC. It follows the eForth model of Bill Muench and C. H. Ting: a set of machine code primitives, with the interpreter, compiler and tools written in Forth on top. This version was written for the 68000 and the MON68K monitor; it is not a copy of an existing 68000 eForth listing.

* 32-bit cells, direct threaded code, names up to 31 characters, **case-insensitive** (`dup` finds `DUP`).
* Console I/O goes through the monitor's TRAP #15 API, so the receive buffer and RTS/CTS flow control work. Pasting source files is safe.
* The whole system is in the flash. Your definitions go in RAM.

## Starting and leaving

| Monitor | |
|---|---|
| `FO [start]` (or `FORTH`) | cold start: eForth gets RAM start to $7FFFF (default $01000), empty user dictionary |
| `FW [start]` | warm start: back to the `ok` prompt, definitions kept (cold start if no session is there) |
| `GO` | continue after `BYE`, Ctrl-C, BREAK or NMI |

In eForth: `BYE` returns to the monitor, `COLD` starts over with an empty dictionary.

**Ctrl-C, BREAK and NMI** stop eForth in the monitor at once, even in `BEGIN AGAIN`, and show the registers. This is done by the monitor: its receive interrupt now treats code at $B0000 and up as a user program. Then `FW` gives you the prompt back, with your words still there.

Errors print the word and `?`, reset the data stack and go back to interpreting:

```
foo foo ?
DROP stack underflow ?
IF compile only ?
```

A machine exception (e.g. `1 @`, a long read at an odd address, or an access to $D0000-$EFFFF) is reported by the monitor; `FW` to continue.

## RAM layout (from start)

| Offset | |
|---|---|
| $000 | user area (BASE, >IN, HERE, CONTEXT, ...) |
| $100 | terminal input buffer (250 characters per line) |
| $200-$5FF | data stack (256 cells) |
| $600-$9FF | return stack (256 cells), also used by the monitor's interrupts and TRAP calls |
| $A00 | dictionary (HERE), up to $7FFFF; `UNUSED` gives the free bytes |

## Words

Stack and memory: `DUP DROP SWAP OVER ROT -ROT NIP TUCK ?DUP PICK DEPTH 2DUP 2DROP 2SWAP 2OVER >R R> R@ SP@ SP! RP@ RP! ! @ C! C@ W! W@ +! 2! 2@ COUNT CMOVE CMOVE> MOVE FILL HERE PAD ALLOT , C, W, ALIGN ALIGNED CELL CELL+ CELL- CELLS CHAR+ UNUSED`

Arithmetic and logic: `+ - * / MOD /MOD */ */MOD M* UM* UM/MOD M/MOD UM+ D+ DNEGATE NEGATE ABS 1+ 1- 2* 2/ MAX MIN AND OR XOR INVERT NOT LSHIFT RSHIFT = <> < > U< U> 0= 0< 0> 0<> WITHIN TRUE FALSE BL`
(division is floored, as in eForth: `-7 2 /` is -4)

Control (in definitions): `IF ELSE THEN BEGIN UNTIL AGAIN WHILE REPEAT FOR NEXT AFT DO ?DO LOOP +LOOP I J LEAVE UNLOOP EXIT RECURSE`
(`n FOR ... NEXT` runs n+1 times with the count in `R@`, eForth style)

Defining: `: ; CREATE DOES> VARIABLE CONSTANT IMMEDIATE COMPILE-ONLY ' ['] [COMPILE] COMPILE POSTPONE LITERAL [ ] >BODY FORGET`

I/O and numbers: `KEY ?KEY EMIT CR SPACE SPACES TYPE . U. .R U.R ? <# # #S HOLD SIGN #> HEX DECIMAL BASE ." S" .( ( \ CHAR [CHAR] ACCEPT QUERY`

Tools: `WORDS SEE DUMP .S LED BYE COLD CATCH THROW ABORT ABORT" SAVE LOAD`

Numbers: `123`, `-5`, `$FF` (hex), `#99` (decimal), `%1010` (binary), `'A'` (character), whatever `BASE` is. `.` prints signed in decimal, unsigned in other bases (eForth).

Not there (yet): floating point, `VALUE`/`TO`, `MARKER`, `ENVIRONMENT?`, files and blocks.

Floppy: `track SAVE ( n -- )` writes the dictionary from $A00 above the start of eForth's RAM up to `HERE`, plus a 16-byte trailer (magic 'eFdc', CONTEXT, LAST, CP), with the monitor's FDSAVE (TRAP #15 function 16), name `FORTH`. `track LOAD ( n -- )` reads it back with FDLOAD to the same place and restores CONTEXT, LAST and HERE from the trailer. It refuses (`not a dictionary saved from this address`) a file saved from another address or without the trailer; on any error the dictionary is reset to the ROM words. `(SAVE)` and `(LOAD)` do the same and leave an error code (0 = done) instead of aborting. `LOAD` is not the block-loading word of standard Forth. `#` works on single cells, as in eForth.

Board extras: `LED ( f -- )` switches the user LED D5. `C@ C! W@ W! @ !` reach any address: the Junior bus at $C0000, the 68681 at $F0000.

## Files and build

| File | |
|---|---|
| `kernel.fs` | the dictionary: code words in assembler, the rest in Forth |
| `mkforth.py` | turns `kernel.fs` into `kernel.inc` (labels, headers, threaded code; see its header comment) |
| `eforth.asm` | registers, RAM layout, entry points, `doLIST`/`doVAR`/`doCON`/`doUSER`/`doDOES`; includes `kernel.inc` |
| `eforth.bin` | the image at $B0000, included by `../monitor.asm` |

`make` in `monitor/` does all of it. Test: `cd test/emu && ./emu -r ../../monitor.bin -s ../forth/f1.txt`.

Internals: A5 = IP, A6 = data stack pointer, A7 = return stack, A4 = user area. A header is a link cell, a count byte (bit 7 IMMEDIATE, bit 6 COMPILE-ONLY) with the name, padded to even, then the code field: machine code, or `JSR (doLIST).l` (6 bytes) followed by the list of cell addresses.

To flash only eForth after `make s28` and `LO`: `FL 40000 4FFFF B0000`.
