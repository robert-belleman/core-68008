;=============================================================================
; eForth for MON68K - core68008 board (MC68008, 8 MHz)
;
; An eForth in the style of Bill Muench and C. H. Ting's eForth model
; (a small set of machine code primitives, the rest of the system written
; in Forth), for the 68000 with 32-bit cells and direct threaded code.
; The dictionary source is kernel.fs; mkforth.py turns it into kernel.inc.
; Assembled on its own into forth/eforth.bin, which monitor.asm includes at
; FORTH_ROM. See EFORTH.md.
;
;  FORTH_ROM+0  cold start: A0 = RAM start, D0 = RAM size (at least 16K)
;  FORTH_ROM+4  warm start: A0 = RAM start, D0 = RAM size. Keeps the
;               dictionary if a session is there, else starts cold.
;
; It runs as a normal program under the monitor (supervisor mode, SR = $2000).
; Console I/O goes through TRAP #15 (GETCNB, PUTC), so the monitor's receive
; buffer and RTS/CTS flow control work (pasting source is safe). Ctrl-C,
; BREAK and NMI stop eForth in the monitor; GO continues, FW warm starts.
;
; Registers: A5 = IP, A6 = data stack pointer (grows down, -> top item),
; A7 = return stack, A4 = UP (user area = start of eForth's RAM).
; D0-D7 and A0-A3 are scratch in code words.
;
; RAM (offsets from the start given by the monitor):
;   $000  user area (U_xxx below)
;   $100  terminal input buffer (250 characters)
;   $200  data stack, 256 cells (empty: A6 = start+$600)
;   $600  return stack, 256 cells (empty: A7 = start+$A00)
;   $A00  dictionary (HERE), up to the end of RAM
;=============================================================================

FORTH_ROM       equ     $B0000          ; must match FORTH_ROM in monitor.asm

API_EXIT        equ     0               ; MON68K TRAP #15 functions
API_PUTC        equ     2
API_ABORTCTL    equ     11
API_LED         equ     12
API_GETCNB      equ     15
API_FDSAVE      equ     16              ; floppy save/load (DS/DL format)
API_FDLOAD      equ     17

FTH_MAGIC       equ     $65466874       ; 'eFth'
DICT_MAGIC      equ     $65466463       ; 'eFdc': trailer of a saved dictionary

; user area
U_MAGIC         equ     0               ; FTH_MAGIC: a session is here
U_SELF          equ     4               ; its own address
U_TOP           equ     8               ; end of RAM (exclusive)
U_SP0           equ     12
U_RP0           equ     16
U_QKEY          equ     20              ; '?KEY
U_EMIT          equ     24              ; 'EMIT
U_PROMPT        equ     28              ; 'PROMPT
U_BASE          equ     32
U_TMP           equ     36
U_IN            equ     40              ; >IN
U_NTIB          equ     44              ; #TIB
U_TIB           equ     48              ; TIB address (must follow #TIB)
U_CSP           equ     52
U_EVAL          equ     56              ; 'EVAL: $INTERPRET or $COMPILE
U_HLD           equ     60
U_HANDLER       equ     64
U_CONTEXT       equ     68              ; name field of the newest word
U_CP            equ     72              ; HERE
U_LAST          equ     76              ; name field of the word being defined
U_LASTK         equ     80              ; (byte) last character received
U_SIZE          equ     128

O_TIB           equ     $100
O_SP0           equ     $600
O_RP0           equ     $A00
O_DICT          equ     $A00

; NXT: the inner interpreter, inline at the end of every code word
NXT             macro
                movea.l (a5)+,a0
                jmp     (a0)
                endm

                org     FORTH_ROM

                bra.w   fth_cold                ; +0
                bra.w   fth_warm                ; +4
                dc.b    "eForth 1.0 MON68K",0   ; +8 for anyone looking at the flash
                even

;---------------------------------------------------------- entry points
fth_cold:       movea.l a0,a4
                moveq   #U_SIZE/4-1,d1
.c              clr.l   (a0)+
                dbra    d1,.c
                move.l  #FTH_MAGIC,U_MAGIC(a4)
                move.l  a4,U_SELF(a4)
                lea     0(a4,d0.l),a0
                move.l  a0,U_TOP(a4)
                moveq   #10,d0
                move.l  d0,U_BASE(a4)
                move.l  #FORTH_LAST,U_CONTEXT(a4)
                move.l  #FORTH_LAST,U_LAST(a4)
                lea     O_DICT(a4),a0
                move.l  a0,U_CP(a4)
                lea     cold_thread(pc),a5
                bra     fth_go

fth_warm:       movea.l a0,a4
                cmpi.l  #FTH_MAGIC,U_MAGIC(a4)
                bne     fth_cold
                cmpa.l  U_SELF(a4),a4
                bne     fth_cold
                lea     warm_thread(pc),a5

fth_go:         lea     O_SP0(a4),a0
                move.l  a0,U_SP0(a4)
                movea.l a0,a6
                lea     O_RP0(a4),a0
                move.l  a0,U_RP0(a4)
                movea.l a0,sp
                lea     O_TIB(a4),a0
                move.l  a0,U_TIB(a4)
                clr.l   U_NTIB(a4)
                clr.l   U_IN(a4)
                clr.l   U_HANDLER(a4)
                move.l  #f_q_RX,U_QKEY(a4)
                move.l  #f_TX_store,U_EMIT(a4)
                move.l  #f_dot_OK,U_PROMPT(a4)
                move.l  #f_str_INTERPRET,U_EVAL(a4)
                moveq   #1,d1                   ; Ctrl-C stops eForth in the monitor
                moveq   #API_ABORTCTL,d0
                trap    #15
                move.w  #$2000,sr               ; supervisor, interrupts on
                NXT

cold_thread:    dc.l    f_hi,f_QUIT
warm_thread:    dc.l    f_WARM_minus_HI,f_QUIT

;------------------------------------------------------- code field routines
; Every word starts with machine code: code words directly, the others
; with JSR to one of these (6 bytes, JSR abs.l), which leaves the address
; after the JSR (the body) on the return stack.
doLIST:         movea.l (sp)+,a0                ; colon word: run the list
                move.l  a5,-(sp)
                movea.l a0,a5
                NXT

doVAR:          move.l  (sp)+,-(a6)             ; CREATE / VARIABLE: body address
                NXT

doCON:          movea.l (sp)+,a0                ; CONSTANT: body contents
                move.l  (a0),-(a6)
                NXT

doUSER:         movea.l (sp)+,a0                ; user variable: UP + offset
                move.l  (a0),d0
                add.l   a4,d0
                move.l  d0,-(a6)
                NXT

; DOES>: the child's code field is JSR to the JSR doDOES in the defining
; word, so the stack has the high level code, then the child's body.
doDOES:         movea.l (sp)+,a0
                move.l  (sp)+,-(a6)
                move.l  a5,-(sp)
                movea.l a0,a5
                NXT

;------------------------------------------------------------- dictionary
                include "kernel.inc"

fth_end:
