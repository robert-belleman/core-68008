\ kernel.fs - the eForth dictionary in the ROM (MON68K / core68008)
\
\ Source for mkforth.py, which turns it into kernel.inc for vasm (see the
\ comment at the top of mkforth.py for the notation). eforth.asm has the
\ registers, the RAM layout, the inner interpreter and the entry points.
\
\ Registers: A5 = IP, A6 = data stack (grows down, A6 -> top item),
\ A7 = return stack, A4 = UP (user area = start of eForth's RAM).
\ Code words may use D0-D7 and A0-A3 freely and end with NXT.
\ Cells are 32 bits; addresses of cells must be even (68000 rule).

\ ===================================================== inner interpreter

CODE EXIT
        movea.l (sp)+,a5
        NXT
END-CODE

CODE EXECUTE
        movea.l (a6)+,a0
        jmp     (a0)
END-CODE

CODE doLIT COMPILE-ONLY
        move.l  (a5)+,-(a6)
        NXT
END-CODE

CODE branch COMPILE-ONLY
        movea.l (a5),a5
        NXT
END-CODE

CODE ?branch COMPILE-ONLY
        tst.l   (a6)+
        beq   .b
        addq.l  #4,a5
        NXT
.b      movea.l (a5),a5
        NXT
END-CODE

\ FOR ... NEXT: the count is on the return stack; NEXT counts it down and
\ loops while it did not go below zero (n FOR runs n+1 times).
CODE (next) COMPILE-ONLY
        subq.l  #1,(sp)
        bcs   .d
        movea.l (a5),a5
        NXT
.d      addq.l  #4,sp
        addq.l  #4,a5
        NXT
END-CODE

\ DO ... LOOP: return stack = leave address, limit', index' with
\ limit' = $80000000-limit and index' = index+limit', so the loop ends
\ when index' overflows (the V flag), for LOOP and +LOOP alike.
CODE (do) COMPILE-ONLY
        move.l  (a5)+,-(sp)
        move.l  (a6)+,d1
        move.l  (a6)+,d0
        move.l  #$80000000,d2
        sub.l   d0,d2
        move.l  d2,-(sp)
        add.l   d2,d1
        move.l  d1,-(sp)
        NXT
END-CODE

CODE (?do) COMPILE-ONLY
        move.l  (a6)+,d1
        move.l  (a6)+,d0
        cmp.l   d0,d1
        bne   .go
        movea.l (a5),a5
        NXT
.go     move.l  (a5)+,-(sp)
        move.l  #$80000000,d2
        sub.l   d0,d2
        move.l  d2,-(sp)
        add.l   d2,d1
        move.l  d1,-(sp)
        NXT
END-CODE

CODE (loop) COMPILE-ONLY
        addq.l  #1,(sp)
        bvs   .x
        movea.l (a5),a5
        NXT
.x      lea     12(sp),sp
        addq.l  #4,a5
        NXT
END-CODE

CODE (+loop) COMPILE-ONLY
        move.l  (a6)+,d0
        add.l   d0,(sp)
        bvs   .x
        movea.l (a5),a5
        NXT
.x      lea     12(sp),sp
        addq.l  #4,a5
        NXT
END-CODE

CODE I COMPILE-ONLY
        move.l  (sp),d0
        sub.l   4(sp),d0
        move.l  d0,-(a6)
        NXT
END-CODE

CODE J COMPILE-ONLY
        move.l  12(sp),d0
        sub.l   16(sp),d0
        move.l  d0,-(a6)
        NXT
END-CODE

CODE LEAVE COMPILE-ONLY
        movea.l 8(sp),a5
        lea     12(sp),sp
        NXT
END-CODE

CODE UNLOOP COMPILE-ONLY
        lea     12(sp),sp
        NXT
END-CODE

\ ============================================================ memory

CODE !
        movea.l (a6)+,a0
        move.l  (a6)+,(a0)
        NXT
END-CODE

CODE @
        movea.l (a6),a0
        move.l  (a0),(a6)
        NXT
END-CODE

CODE C!
        movea.l (a6)+,a0
        move.l  (a6)+,d0
        move.b  d0,(a0)
        NXT
END-CODE

CODE C@
        movea.l (a6),a0
        moveq   #0,d0
        move.b  (a0),d0
        move.l  d0,(a6)
        NXT
END-CODE

CODE W!
        movea.l (a6)+,a0
        move.l  (a6)+,d0
        move.w  d0,(a0)
        NXT
END-CODE

CODE W@
        movea.l (a6),a0
        moveq   #0,d0
        move.w  (a0),d0
        move.l  d0,(a6)
        NXT
END-CODE

CODE +!
        movea.l (a6)+,a0
        move.l  (a6)+,d0
        add.l   d0,(a0)
        NXT
END-CODE

CODE 2!
        movea.l (a6)+,a0
        move.l  (a6)+,(a0)+
        move.l  (a6)+,(a0)
        NXT
END-CODE

CODE 2@
        movea.l (a6)+,a0
        move.l  4(a0),-(a6)
        move.l  (a0),-(a6)
        NXT
END-CODE

CODE COUNT
        movea.l (a6),a0
        moveq   #0,d0
        move.b  (a0)+,d0
        move.l  a0,(a6)
        move.l  d0,-(a6)
        NXT
END-CODE

CODE CMOVE
        move.l  (a6)+,d0
        movea.l (a6)+,a1
        movea.l (a6)+,a0
        bra   .t
.l      move.b  (a0)+,(a1)+
.t      subq.l  #1,d0
        bcc   .l
        NXT
END-CODE

CODE CMOVE>
        move.l  (a6)+,d0
        movea.l (a6)+,a1
        movea.l (a6)+,a0
        adda.l  d0,a0
        adda.l  d0,a1
        bra   .t
.l      move.b  -(a0),-(a1)
.t      subq.l  #1,d0
        bcc   .l
        NXT
END-CODE

CODE FILL
        move.l  (a6)+,d1
        move.l  (a6)+,d0
        movea.l (a6)+,a0
        bra   .t
.l      move.b  d1,(a0)+
.t      subq.l  #1,d0
        bcc   .l
        NXT
END-CODE

\ ============================================================ stacks

CODE RP@
        move.l  sp,-(a6)
        NXT
END-CODE

CODE RP! COMPILE-ONLY
        movea.l (a6)+,sp
        NXT
END-CODE

CODE R> COMPILE-ONLY
        move.l  (sp)+,-(a6)
        NXT
END-CODE

CODE R@
        move.l  (sp),-(a6)
        NXT
END-CODE

CODE >R COMPILE-ONLY
        move.l  (a6)+,-(sp)
        NXT
END-CODE

CODE SP@
        move.l  a6,d0
        move.l  d0,-(a6)
        NXT
END-CODE

CODE SP!
        movea.l (a6),a6
        NXT
END-CODE

CODE DROP
        addq.l  #4,a6
        NXT
END-CODE

CODE DUP
        move.l  (a6),-(a6)
        NXT
END-CODE

CODE SWAP
        move.l  (a6)+,d0
        move.l  (a6),d1
        move.l  d0,(a6)
        move.l  d1,-(a6)
        NXT
END-CODE

CODE OVER
        move.l  4(a6),-(a6)
        NXT
END-CODE

CODE ROT
        move.l  8(a6),d0
        move.l  4(a6),8(a6)
        move.l  (a6),4(a6)
        move.l  d0,(a6)
        NXT
END-CODE

CODE -ROT
        move.l  (a6),d0
        move.l  4(a6),(a6)
        move.l  8(a6),4(a6)
        move.l  d0,8(a6)
        NXT
END-CODE

CODE NIP
        move.l  (a6)+,(a6)
        NXT
END-CODE

CODE TUCK
        move.l  (a6)+,d0
        move.l  (a6),d1
        move.l  d0,(a6)
        move.l  d1,-(a6)
        move.l  d0,-(a6)
        NXT
END-CODE

CODE ?DUP
        move.l  (a6),d0
        beq   .x
        move.l  d0,-(a6)
.x      NXT
END-CODE

CODE 2DROP
        addq.l  #8,a6
        NXT
END-CODE

CODE 2DUP
        move.l  4(a6),-(a6)
        move.l  4(a6),-(a6)
        NXT
END-CODE

CODE 2SWAP
        movem.l (a6),d0-d3
        move.l  d2,(a6)
        move.l  d3,4(a6)
        move.l  d0,8(a6)
        move.l  d1,12(a6)
        NXT
END-CODE

CODE 2OVER
        move.l  12(a6),-(a6)
        move.l  12(a6),-(a6)
        NXT
END-CODE

CODE PICK
        move.l  (a6),d0
        lsl.l   #2,d0
        move.l  4(a6,d0.l),(a6)
        NXT
END-CODE

CODE DEPTH
        move.l  U_SP0(a4),d0
        sub.l   a6,d0
        asr.l   #2,d0
        move.l  d0,-(a6)
        NXT
END-CODE

\ ====================================================== logic, compare

CODE 0<
        tst.l   (a6)
        smi     d0
        ext.w   d0
        ext.l   d0
        move.l  d0,(a6)
        NXT
END-CODE

CODE 0=
        tst.l   (a6)
        seq     d0
        ext.w   d0
        ext.l   d0
        move.l  d0,(a6)
        NXT
END-CODE

CODE 0<>
        tst.l   (a6)
        sne     d0
        ext.w   d0
        ext.l   d0
        move.l  d0,(a6)
        NXT
END-CODE

CODE 0>
        tst.l   (a6)
        sgt     d0
        ext.w   d0
        ext.l   d0
        move.l  d0,(a6)
        NXT
END-CODE

\ for ( a b -- f ): D0 = b, CMP computes b-a
CODE =
        move.l  (a6)+,d0
        cmp.l   (a6),d0
        seq     d0
        ext.w   d0
        ext.l   d0
        move.l  d0,(a6)
        NXT
END-CODE

CODE <>
        move.l  (a6)+,d0
        cmp.l   (a6),d0
        sne     d0
        ext.w   d0
        ext.l   d0
        move.l  d0,(a6)
        NXT
END-CODE

CODE <
        move.l  (a6)+,d0
        cmp.l   (a6),d0
        sgt     d0
        ext.w   d0
        ext.l   d0
        move.l  d0,(a6)
        NXT
END-CODE

CODE >
        move.l  (a6)+,d0
        cmp.l   (a6),d0
        slt     d0
        ext.w   d0
        ext.l   d0
        move.l  d0,(a6)
        NXT
END-CODE

CODE U<
        move.l  (a6)+,d0
        cmp.l   (a6),d0
        shi     d0
        ext.w   d0
        ext.l   d0
        move.l  d0,(a6)
        NXT
END-CODE

CODE U>
        move.l  (a6)+,d0
        cmp.l   (a6),d0
        scs     d0
        ext.w   d0
        ext.l   d0
        move.l  d0,(a6)
        NXT
END-CODE

CODE MAX
        move.l  (a6)+,d0
        cmp.l   (a6),d0
        ble   .x
        move.l  d0,(a6)
.x      NXT
END-CODE

CODE MIN
        move.l  (a6)+,d0
        cmp.l   (a6),d0
        bge   .x
        move.l  d0,(a6)
.x      NXT
END-CODE

CODE AND
        move.l  (a6)+,d0
        and.l   d0,(a6)
        NXT
END-CODE

CODE OR
        move.l  (a6)+,d0
        or.l    d0,(a6)
        NXT
END-CODE

CODE XOR
        move.l  (a6)+,d0
        eor.l   d0,(a6)
        NXT
END-CODE

CODE INVERT
        not.l   (a6)
        NXT
END-CODE

CODE NOT
        not.l   (a6)
        NXT
END-CODE

CODE LSHIFT
        move.l  (a6)+,d1
        move.l  (a6),d0
        lsl.l   d1,d0
        move.l  d0,(a6)
        NXT
END-CODE

CODE RSHIFT
        move.l  (a6)+,d1
        move.l  (a6),d0
        lsr.l   d1,d0
        move.l  d0,(a6)
        NXT
END-CODE

\ ========================================================= arithmetic

CODE +
        move.l  (a6)+,d0
        add.l   d0,(a6)
        NXT
END-CODE

CODE -
        move.l  (a6)+,d0
        sub.l   d0,(a6)
        NXT
END-CODE

CODE 1+
        addq.l  #1,(a6)
        NXT
END-CODE

CODE 1-
        subq.l  #1,(a6)
        NXT
END-CODE

CODE 2*
        move.l  (a6),d0
        add.l   d0,d0
        move.l  d0,(a6)
        NXT
END-CODE

CODE 2/
        move.l  (a6),d0
        asr.l   #1,d0
        move.l  d0,(a6)
        NXT
END-CODE

CODE CELL+
        addq.l  #4,(a6)
        NXT
END-CODE

CODE CELL-
        subq.l  #4,(a6)
        NXT
END-CODE

CODE CELLS
        move.l  (a6),d0
        lsl.l   #2,d0
        move.l  d0,(a6)
        NXT
END-CODE

CODE CHAR+
        addq.l  #1,(a6)
        NXT
END-CODE

CODE ALIGNED
        move.l  (a6),d0
        addq.l  #1,d0
        andi.l  #-2,d0
        move.l  d0,(a6)
        NXT
END-CODE

CODE NEGATE
        neg.l   (a6)
        NXT
END-CODE

CODE ABS
        tst.l   (a6)
        bpl   .x
        neg.l   (a6)
.x      NXT
END-CODE

\ UM+ ( u1 u2 -- sum carry )
CODE UM+
        move.l  (a6)+,d0
        moveq   #0,d1
        add.l   d0,(a6)
        addx.l  d1,d1
        move.l  d1,-(a6)
        NXT
END-CODE

\ D+ ( d1 d2 -- d ) doubles are ( low high ), high on top
CODE D+
        movem.l (a6)+,d0-d1
        add.l   d1,4(a6)
        move.l  (a6),d2
        addx.l  d0,d2
        move.l  d2,(a6)
        NXT
END-CODE

CODE DNEGATE
        neg.l   4(a6)
        negx.l  (a6)
        NXT
END-CODE

\ UM* ( u1 u2 -- ud ) 32 x 32 -> 64 from four 16 x 16 MULUs
CODE UM*
        move.l  (a6)+,d0
        move.l  (a6),d1
        move.w  d1,d2
        mulu.w  d0,d2           ; al*bl
        move.l  d1,d3
        swap    d3
        mulu.w  d0,d3           ; ah*bl
        move.l  d0,d4
        swap    d4
        move.w  d1,d5
        mulu.w  d4,d5           ; al*bh
        swap    d1
        mulu.w  d1,d4           ; ah*bh
        moveq   #0,d6
        add.l   d5,d3           ; middle sum
        addx.l  d6,d6
        swap    d6              ; its carry, weight 2^48
        move.l  d3,d5
        swap    d5
        clr.w   d5              ; middle low half << 16
        clr.w   d3
        swap    d3              ; middle high half
        add.l   d5,d2
        addx.l  d3,d4
        add.l   d6,d4
        move.l  d2,(a6)
        move.l  d4,-(a6)
        NXT
END-CODE

\ UM/MOD ( udl udh u -- ur uq ) 64 / 32, unsigned, by shift and subtract.
\ Overflow (udh >= u, also u = 0): -1 -1.
CODE UM/MOD
        move.l  (a6)+,d0
        move.l  (a6)+,d1
        move.l  (a6),d2
        cmp.l   d0,d1
        bhs   .ovf
        moveq   #31,d3
.l      add.l   d2,d2
        addx.l  d1,d1
        bcs   .sub
        cmp.l   d0,d1
        blo   .n
.sub    sub.l   d0,d1
        addq.l  #1,d2
.n      dbra    d3,.l
        move.l  d1,(a6)
        move.l  d2,-(a6)
        NXT
.ovf    moveq   #-1,d0
        move.l  d0,(a6)
        move.l  d0,-(a6)
        NXT
END-CODE

: M/MOD ( d n -- r q ) \ floored
  DUP 0< DUP >R IF NEGATE >R DNEGATE R> THEN
  >R DUP 0< IF R@ + THEN R> UM/MOD R> IF SWAP NEGATE SWAP THEN ;
: /MOD ( n n -- r q ) OVER 0< SWAP M/MOD ;
: MOD ( n n -- r ) /MOD DROP ;
: / ( n n -- q ) /MOD NIP ;
: M* ( n n -- d ) 2DUP XOR 0< >R ABS SWAP ABS UM* R> IF DNEGATE THEN ;
: * ( n n -- n ) UM* DROP ;
: */MOD ( n1 n2 n3 -- r q ) >R M* R> M/MOD ;
: */ ( n1 n2 n3 -- q ) */MOD NIP ;
: WITHIN ( u ul uh -- f ) OVER - >R - R> U< ;

CONSTANT BL 32
CONSTANT CELL 4
CONSTANT TRUE -1
CONSTANT FALSE 0

\ ============================================================ user area

USER SP0 U_SP0
USER RP0 U_RP0
USER '?KEY U_QKEY
USER 'EMIT U_EMIT
USER 'PROMPT U_PROMPT
USER BASE U_BASE
USER tmp U_TMP
USER >IN U_IN
USER #TIB U_NTIB
USER CSP U_CSP
USER 'EVAL U_EVAL
USER HLD U_HLD
USER HANDLER U_HANDLER
USER CONTEXT U_CONTEXT
USER CP U_CP
USER LAST U_LAST

: TIB ( -- a ) #TIB CELL+ @ ;
: HERE ( -- a ) CP @ ;
: PAD ( -- a ) HERE 80 + ;
: ALLOT ( n -- ) CP +! ;
: , ( w -- ) HERE ! 4 CP +! ;
: W, ( w -- ) HERE W! 2 CP +! ;
: C, ( c -- ) HERE C! 1 CP +! ;
: ALIGN ( -- ) HERE ALIGNED CP ! ;
: @EXECUTE ( a -- ) @ ?DUP IF EXECUTE THEN ;
: HEX ( -- ) 16 BASE ! ;
: DECIMAL ( -- ) 10 BASE ! ;
: MOVE ( a1 a2 u -- ) >R 2DUP U< IF R> CMOVE> ELSE R> CMOVE THEN ;

CODE UNUSED
        move.l  U_TOP(a4),d0
        sub.l   U_CP(a4),d0
        move.l  d0,-(a6)
        NXT
END-CODE

\ ==================================================== serial I/O (MON68K)

\ ?RX ( -- c T | F ) TRAP #15 GETCNB. CR LF becomes CR, a lone LF too, so
\ files with either line end can be pasted.
CODE ?RX
.again  moveq   #API_GETCNB,d0
        trap    #15
        tst.l   d0
        bmi   .none
        move.b  U_LASTK(a4),d1
        move.b  d0,U_LASTK(a4)
        cmpi.b  #10,d0
        bne   .ok
        cmpi.b  #13,d1
        beq   .again
        moveq   #13,d0
.ok     move.l  d0,-(a6)
        moveq   #-1,d0
        move.l  d0,-(a6)
        NXT
.none   clr.l   -(a6)
        NXT
END-CODE

CODE TX!
        move.l  (a6)+,d1
        moveq   #API_PUTC,d0
        trap    #15
        NXT
END-CODE

\ BYE: back to the monitor. GO there continues here, FW restarts eForth.
CODE BYE
        moveq   #0,d1
        moveq   #API_EXIT,d0
        trap    #15
        NXT
END-CODE

\ LED ( f -- ) the user LED D5 (OP6)
CODE LED
        move.l  (a6)+,d1
        moveq   #API_LED,d0
        trap    #15
        NXT
END-CODE

\ Floppy: the dictionary (O_DICT up to HERE) plus a 16-byte trailer
\ (magic, CONTEXT, LAST, CP) at the next even address go to disk with the
\ monitor's DS format, named FORTH. The words hold absolute addresses, so a
\ dictionary loads only into an eForth started at the same RAM address.
\ (SAVE) ( track -- ior )  0 = done, else the monitor's error code
CODE (SAVE)
        move.l  (a6)+,d1
        move.l  U_CP(a4),d0
        addq.l  #1,d0
        andi.w  #$FFFE,d0
        movea.l d0,a1
        move.l  #DICT_MAGIC,(a1)
        move.l  U_CONTEXT(a4),4(a1)
        move.l  U_LAST(a4),8(a1)
        move.l  U_CP(a4),12(a1)
        lea     15(a1),a1               ; last byte
        lea     O_DICT(a4),a0
        lea     .nm(pc),a2
        move.l  a2,d2
        moveq   #API_FDSAVE,d0
        trap    #15
        move.l  d0,-(a6)
        NXT
.nm     dc.b    "FORTH   "
END-CODE

\ (LOAD) ( track -- ior )  0 = done, -20 = not a dictionary saved from this
\ address, else the monitor's error code. On any error the dictionary is
\ reset to the ROM words (as after COLD): the RAM may hold part of the file.
CODE (LOAD)
        move.l  (a6)+,d1
        lea     O_DICT(a4),a0
        movea.l U_TOP(a4),a1
        subq.l  #1,a1
        moveq   #API_FDLOAD,d0
        trap    #15
        tst.l   d0
        bne   .bad
        moveq   #-20,d0
        cmpa.l  d2,a0                   ; saved from this O_DICT?
        bne   .bad
        cmpi.l  #16,d1
        blo   .bad
        lea     -16(a0,d1.l),a1         ; the trailer
        move.l  a1,d3
        btst    #0,d3
        bne   .bad
        cmpi.l  #DICT_MAGIC,(a1)
        bne   .bad
        move.l  12(a1),d3               ; CP
        cmp.l   a1,d3
        bhi   .bad
        cmp.l   a0,d3
        blo   .bad
        move.l  4(a1),U_CONTEXT(a4)
        move.l  8(a1),U_LAST(a4)
        move.l  d3,U_CP(a4)
        clr.l   -(a6)
        NXT
.bad    move.l  #FORTH_LAST,U_CONTEXT(a4)
        move.l  #FORTH_LAST,U_LAST(a4)
        lea     O_DICT(a4),a0
        move.l  a0,U_CP(a4)
        move.l  d0,-(a6)
        NXT
END-CODE

\ COLD: start eForth again with an empty dictionary
CODE COLD
        movea.l a4,a0
        move.l  U_TOP(a4),d0
        sub.l   a4,d0
        jmp     fth_cold
END-CODE

: ?KEY ( -- c T | F ) '?KEY @EXECUTE ;
: KEY ( -- c ) BEGIN ?KEY UNTIL ;
: EMIT ( c -- ) 'EMIT @EXECUTE ;
: NUF? ( -- f ) ?KEY DUP IF 2DROP KEY 13 = THEN ;
: SPACE ( -- ) BL EMIT ;
: SPACES ( n -- ) 0 MAX 0 ?DO SPACE LOOP ;
: TYPE ( b u -- ) 0 ?DO DUP C@ EMIT 1+ LOOP DROP ;
: CR ( -- ) 13 EMIT 10 EMIT ;

\ inline strings: IP points at the counted string, skip it
CODE $"| COMPILE-ONLY
        move.l  a5,-(a6)
        moveq   #0,d0
        move.b  (a5),d0
        lea     2(a5,d0.w),a0
        move.l  a0,d0
        andi.l  #-2,d0
        movea.l d0,a5
        NXT
END-CODE

CODE S"| COMPILE-ONLY
        moveq   #0,d0
        move.b  (a5)+,d0
        move.l  a5,-(a6)
        move.l  d0,-(a6)
        lea     1(a5,d0.w),a0
        move.l  a0,d0
        andi.l  #-2,d0
        movea.l d0,a5
        NXT
END-CODE

CODE ."| COMPILE-ONLY
        moveq   #0,d0
        move.b  (a5)+,d0
        move.l  a5,-(a6)
        move.l  d0,-(a6)
        lea     1(a5,d0.w),a0
        move.l  a0,d0
        andi.l  #-2,d0
        movea.l d0,a5
        jmp     f_TYPE
END-CODE

CODE abort"| COMPILE-ONLY
        move.l  a5,d1
        moveq   #0,d0
        move.b  (a5),d0
        lea     2(a5,d0.w),a0
        move.l  a0,d0
        andi.l  #-2,d0
        movea.l d0,a5
        tst.l   (a6)+
        bne   .t
        NXT
.t      move.l  d1,-(a6)
        jmp     f_THROW
END-CODE

\ ======================================================= number output

: DIGIT ( u -- c ) 9 OVER < 7 AND + 48 + ;
: EXTRACT ( n base -- n c ) 0 SWAP UM/MOD SWAP DIGIT ;
: <# ( -- ) PAD HLD ! ;
: HOLD ( c -- ) HLD @ 1- DUP HLD ! C! ;
: # ( u -- u ) BASE @ EXTRACT HOLD ;
: #S ( u -- 0 ) BEGIN # DUP WHILE REPEAT ;
: SIGN ( n -- ) 0< IF 45 HOLD THEN ;
: #> ( w -- b u ) DROP HLD @ PAD OVER - ;
: str ( n -- b u ) DUP >R ABS <# #S R> SIGN #> ;
: .R ( n +n -- ) >R str R> OVER - SPACES TYPE ;
: U.R ( u +n -- ) >R <# #S #> R> OVER - SPACES TYPE ;
: U. ( u -- ) <# #S #> SPACE TYPE ;
: . ( n -- ) BASE @ 10 XOR IF U. EXIT THEN str SPACE TYPE ;
: ? ( a -- ) @ . ;

\ ======================================================== number input

\ NUMBER? ( a -- n T | a F ) counted string -> number.
\ [-][$|#|%]digits or [$|#|%]-digits ($ hex, # decimal, % binary, else
\ BASE), or 'c' for a character. Letters may be lower case.
CODE NUMBER?
        movea.l (a6),a0
        moveq   #0,d1
        move.b  (a0)+,d1
        beq     .fail
        move.l  U_BASE(a4),d4
        moveq   #0,d7
        cmpi.b  #3,d1
        bne   .pfx
        cmpi.b  #39,(a0)
        bne   .pfx
        cmpi.b  #39,2(a0)
        bne   .pfx
        moveq   #0,d5
        move.b  1(a0),d5
        bra   .ok
.pfx    cmpi.b  #'-',(a0)
        bne   .p1
        moveq   #-1,d7
        addq.l  #1,a0
        subq.w  #1,d1
        beq   .fail
.p1     move.b  (a0),d0
        cmpi.b  #'$',d0
        bne   .p2
        moveq   #16,d4
        bra   .padv
.p2     cmpi.b  #'#',d0
        bne   .p3
        moveq   #10,d4
        bra   .padv
.p3     cmpi.b  #'%',d0
        bne   .p4
        moveq   #2,d4
.padv   addq.l  #1,a0
        subq.w  #1,d1
        beq   .fail
.p4     tst.l   d7
        bne   .digits
        cmpi.b  #'-',(a0)
        bne   .digits
        moveq   #-1,d7
        addq.l  #1,a0
        subq.w  #1,d1
        beq   .fail
.digits moveq   #0,d5
        subq.w  #1,d1
.dl     moveq   #0,d0
        move.b  (a0)+,d0
        cmpi.b  #'a',d0
        blo   .u
        cmpi.b  #'z',d0
        bhi   .u
        subi.b  #32,d0
.u      subi.b  #'0',d0
        blo   .fail
        cmpi.b  #9,d0
        bls   .dig
        subq.b  #7,d0
        cmpi.b  #10,d0
        blo   .fail
.dig    cmp.l   d4,d0
        bhs   .fail
        move.l  d5,d6
        swap    d6
        mulu.w  d4,d6
        swap    d6
        clr.w   d6
        mulu.w  d4,d5
        add.l   d6,d5
        add.l   d0,d5
        dbra    d1,.dl
        tst.l   d7
        beq   .ok
        neg.l   d5
.ok     move.l  d5,(a6)
        moveq   #-1,d0
        move.l  d0,-(a6)
        NXT
.fail   clr.l   -(a6)
        NXT
END-CODE

\ ============================================================ parsing

\ PARSE ( c -- b u ) the next string in TIB up to the delimiter c. With
\ c = BL, leading white space is skipped and any character <= BL ends it.
CODE PARSE
        move.l  (a6),d1
        movea.l U_TIB(a4),a0
        move.l  U_NTIB(a4),d2
        lea     0(a0,d2.l),a1
        adda.l  U_IN(a4),a0
        cmpi.b  #32,d1
        bne   .scan
.skip   cmpa.l  a1,a0
        bhs   .scan
        cmpi.b  #32,(a0)
        bhi   .scan
        addq.l  #1,a0
        bra   .skip
.scan   movea.l a0,a2
.s1     cmpa.l  a1,a0
        bhs   .end
        move.b  (a0)+,d0
        cmpi.b  #32,d1
        bne   .exact
        cmpi.b  #32,d0
        bls   .found
        bra   .s1
.exact  cmp.b   d1,d0
        bne   .s1
.found  move.l  a0,d0
        subq.l  #1,d0
        sub.l   a2,d0
        bra   .ret
.end    move.l  a0,d0
        sub.l   a2,d0
.ret    move.l  a2,(a6)
        move.l  d0,-(a6)
        suba.l  U_TIB(a4),a0
        move.l  a0,U_IN(a4)
        NXT
END-CODE

\ PACK$ ( b u a -- a ) store b u at a as a counted string
CODE PACK$
        movea.l (a6)+,a1
        move.l  (a6)+,d0
        movea.l (a6),a0
        move.l  a1,(a6)
        move.b  d0,(a1)+
        bra   .t
.l      move.b  (a0)+,(a1)+
.t      subq.l  #1,d0
        bcc   .l
        NXT
END-CODE

\ the word buffer is where the next header's name will go: a cell above
\ the aligned HERE (see (head))
: WORD ( c -- a ) PARSE HERE ALIGNED CELL+ PACK$ ;
: TOKEN ( -- a ) BL PARSE 31 MIN HERE ALIGNED CELL+ PACK$ ;
: CHAR ( -- c ) BL PARSE DROP C@ ;
: ( ( -- ) [CHAR] ) PARSE 2DROP ; IMMEDIATE
: \ ( -- ) #TIB @ >IN ! ; IMMEDIATE
: .( ( -- ) [CHAR] ) PARSE TYPE ; IMMEDIATE

\ ====================================================== dictionary search

\ header: link (cell, -> previous name field), name field = count byte
\ (bit 7 IMMEDIATE, bit 6 COMPILE-ONLY, bits 4-0 length) and the name,
\ padded to even, then the code field (xt).

\ NAME? ( a -- xt nfa | a F ) look a counted string up, ignoring case
CODE NAME?
        movea.l (a6),a1
        moveq   #0,d1
        move.b  (a1)+,d1
        beq   .nf
        movea.l U_CONTEXT(a4),a0
.next   move.l  a0,d0
        beq   .nf
        move.b  (a0),d0
        andi.b  #$1F,d0
        cmp.b   d1,d0
        bne   .link
        lea     1(a0),a2
        movea.l a1,a3
        move.w  d1,d2
        subq.w  #1,d2
.cmp    move.b  (a2)+,d3
        cmpi.b  #'a',d3
        blo   .u1
        cmpi.b  #'z',d3
        bhi   .u1
        subi.b  #32,d3
.u1     move.b  (a3)+,d4
        cmpi.b  #'a',d4
        blo   .u2
        cmpi.b  #'z',d4
        bhi   .u2
        subi.b  #32,d4
.u2     cmp.b   d3,d4
        bne   .link
        dbra    d2,.cmp
        lea     2(a0,d1.w),a1
        move.l  a1,d0
        andi.l  #-2,d0
        move.l  d0,(a6)
        move.l  a0,-(a6)
        NXT
.link   movea.l -4(a0),a0
        bra   .next
.nf     clr.l   -(a6)
        NXT
END-CODE

\ NAME> ( nfa -- xt )
CODE NAME>
        movea.l (a6),a0
        moveq   #0,d0
        move.b  (a0),d0
        andi.b  #$1F,d0
        lea     2(a0,d0.w),a0
        move.l  a0,d0
        andi.l  #-2,d0
        move.l  d0,(a6)
        NXT
END-CODE

\ >NAME ( xt -- nfa | F )
CODE >NAME
        move.l  (a6),d2
        movea.l U_CONTEXT(a4),a0
.l      move.l  a0,d0
        beq   .x
        moveq   #0,d1
        move.b  (a0),d1
        andi.b  #$1F,d1
        lea     2(a0,d1.w),a1
        move.l  a1,d0
        andi.l  #-2,d0
        cmp.l   d2,d0
        beq   .f
        movea.l -4(a0),a0
        bra   .l
.f      move.l  a0,d0
.x      move.l  d0,(a6)
        NXT
END-CODE

\ (head) ( -- ) make a header from the name TOKEN left above the aligned
\ HERE; LAST = its name field. It is linked into the dictionary by OVERT.
CODE (head) COMPILE-ONLY
        move.l  U_CP(a4),d0
        addq.l  #1,d0
        andi.l  #-2,d0
        movea.l d0,a0
        move.l  U_CONTEXT(a4),(a0)+
        move.l  a0,U_LAST(a4)
        moveq   #0,d1
        move.b  (a0),d1
        lea     2(a0,d1.w),a1
        move.l  a1,d0
        andi.l  #-2,d0
        move.l  d0,U_CP(a4)
        NXT
END-CODE

\ ==================================================== errors, interpreter

: CATCH ( xt -- 0 | err )
  SP@ >R HANDLER @ >R RP@ HANDLER ! EXECUTE R> HANDLER ! R> DROP 0 ;
: THROW ( err -- err )
  HANDLER @ RP! R> HANDLER ! R> SWAP >R SP! DROP R> ;
: ABORT ( -- ) -1 THROW ;
: PRESET ( -- ) SP0 @ SP! ;
: ?STACK ( -- ) DEPTH 0< ABORT" stack underflow" ;

: $INTERPRET ( a -- )
  NAME? ?DUP IF C@ $40 AND ABORT" compile only" EXECUTE EXIT THEN
  NUMBER? IF EXIT THEN THROW ;
: [ ( -- ) ['] $INTERPRET 'EVAL ! ; IMMEDIATE
: LITERAL ( w -- ) COMPILE doLIT , ; IMMEDIATE
: $COMPILE ( a -- )
  NAME? ?DUP IF C@ $80 AND IF EXECUTE ELSE , THEN EXIT THEN
  NUMBER? IF [COMPILE] LITERAL EXIT THEN THROW ;
: ] ( -- ) ['] $COMPILE 'EVAL ! ;
: .OK ( -- ) 'EVAL @ ['] $INTERPRET = IF ."  ok" THEN CR ;
: EVAL ( -- ) BEGIN TOKEN DUP C@ WHILE 'EVAL @EXECUTE ?STACK REPEAT
  DROP 'PROMPT @EXECUTE ;

\ line input
: ^H ( bot eot cur -- bot eot cur )
  >R OVER R> SWAP OVER XOR IF 8 EMIT 1- BL EMIT 8 EMIT THEN ;
: TAP ( bot eot cur c -- bot eot cur ) DUP EMIT OVER C! 1+ ;
: kTAP ( bot eot cur c -- bot eot cur )
  DUP 13 = IF DROP NIP DUP EXIT THEN
  DUP 8 = OVER 127 = OR IF DROP ^H EXIT THEN
  DUP 9 = IF DROP BL TAP EXIT THEN DROP ;
: ACCEPT ( b u -- b u )
  OVER + OVER BEGIN 2DUP XOR WHILE
    KEY DUP BL - 95 U< IF TAP ELSE kTAP THEN
  REPEAT DROP OVER - ;
: QUERY ( -- ) TIB 250 ACCEPT #TIB ! DROP 0 >IN ! ;

:H ERROR ( err -- )
  DUP -1 = IF DROP ELSE
    SPACE DUP 1 $C0000 WITHIN IF COUNT TYPE ELSE ." error " . THEN
    ."  ?" CR
  THEN PRESET ;
: QUIT ( -- ) RP0 @ RP!
  BEGIN [ BEGIN QUERY ['] EVAL CATCH ?DUP UNTIL ERROR AGAIN ;

\ ============================================================== compiler

: ' ( -- xt ) TOKEN NAME? IF EXIT THEN THROW ;
: ['] ( -- ) ' [COMPILE] LITERAL ; IMMEDIATE COMPILE-ONLY
: [COMPILE] ( -- ) ' , ; IMMEDIATE COMPILE-ONLY
: COMPILE ( -- ) R> DUP @ , CELL+ >R ; COMPILE-ONLY
: POSTPONE ( -- ) TOKEN NAME? ?DUP 0= IF THROW THEN
  C@ $80 AND IF , ELSE COMPILE COMPILE , THEN ; IMMEDIATE COMPILE-ONLY
: [CHAR] ( -- ) CHAR [COMPILE] LITERAL ; IMMEDIATE COMPILE-ONLY
: RECURSE ( -- ) LAST @ NAME> , ; IMMEDIATE COMPILE-ONLY

: <MARK ( -- a ) HERE ;
: <RESOLVE ( a -- ) , ;
: >MARK ( -- a ) HERE 0 , ;
: >RESOLVE ( a -- ) <MARK SWAP ! ;
: FOR ( -- a ) COMPILE >R <MARK ; IMMEDIATE COMPILE-ONLY
: BEGIN ( -- a ) <MARK ; IMMEDIATE COMPILE-ONLY
: NEXT ( a -- ) COMPILE (next) <RESOLVE ; IMMEDIATE COMPILE-ONLY
: UNTIL ( a -- ) COMPILE ?branch <RESOLVE ; IMMEDIATE COMPILE-ONLY
: AGAIN ( a -- ) COMPILE branch <RESOLVE ; IMMEDIATE COMPILE-ONLY
: IF ( -- a ) COMPILE ?branch >MARK ; IMMEDIATE COMPILE-ONLY
: AHEAD ( -- a ) COMPILE branch >MARK ; IMMEDIATE COMPILE-ONLY
: THEN ( a -- ) >RESOLVE ; IMMEDIATE COMPILE-ONLY
: REPEAT ( a a -- ) [COMPILE] AGAIN [COMPILE] THEN ; IMMEDIATE COMPILE-ONLY
: AFT ( a -- a a ) DROP [COMPILE] AHEAD [COMPILE] BEGIN SWAP ; IMMEDIATE COMPILE-ONLY
: ELSE ( a -- a ) [COMPILE] AHEAD SWAP [COMPILE] THEN ; IMMEDIATE COMPILE-ONLY
: WHILE ( a -- a a ) [COMPILE] IF SWAP ; IMMEDIATE COMPILE-ONLY
: DO ( -- a ) COMPILE (do) >MARK ; IMMEDIATE COMPILE-ONLY
: ?DO ( -- a ) COMPILE (?do) >MARK ; IMMEDIATE COMPILE-ONLY
: LOOP ( a -- ) COMPILE (loop) DUP CELL+ , HERE SWAP ! ; IMMEDIATE COMPILE-ONLY
: +LOOP ( a -- ) COMPILE (+loop) DUP CELL+ , HERE SWAP ! ; IMMEDIATE COMPILE-ONLY

: $," ( -- ) [CHAR] " PARSE DUP C, HERE SWAP DUP ALLOT CMOVE ALIGN ;
: ." ( -- ) COMPILE ."| $," ; IMMEDIATE COMPILE-ONLY
: S" ( -- ) COMPILE S"| $," ; IMMEDIATE COMPILE-ONLY
: $" ( -- ) COMPILE $"| $," ; IMMEDIATE COMPILE-ONLY
: ABORT" ( -- ) COMPILE abort"| $," ; IMMEDIATE COMPILE-ONLY

: .ID ( nfa -- ) COUNT 31 AND TYPE ;
: ?UNIQUE ( a -- a ) DUP NAME? IF ."  redefined " OVER .ID SPACE THEN DROP ;
:H HEADER ( -- ) TOKEN DUP C@ 0= ABORT" name" ?UNIQUE DROP (head) ;
: OVERT ( -- ) LAST @ CONTEXT ! ;
: call, ( a -- ) $4EB9 W, , ;
: : ( -- ) HEADER #{doLIST} call, ] ;
: ; ( -- ) COMPILE EXIT [ OVERT ; IMMEDIATE COMPILE-ONLY
: IMMEDIATE ( -- ) $80 LAST @ C@ OR LAST @ C! ;
: COMPILE-ONLY ( -- ) $40 LAST @ C@ OR LAST @ C! ;
: CREATE ( -- ) HEADER #{doVAR} call, OVERT ;
: VARIABLE ( -- ) CREATE 0 , ;
: CONSTANT ( w -- ) HEADER #{doCON} call, , OVERT ;
: (does>) ( -- ) R> LAST @ NAME> 2 + ! ; COMPILE-ONLY
: DOES> ( -- ) COMPILE (does>) #{doDOES} call, ; IMMEDIATE COMPILE-ONLY
: >BODY ( xt -- a ) 6 + ;
: FORGET ( -- ) TOKEN NAME? ?DUP 0= IF THROW THEN NIP
  DUP $80000 U< 0= ABORT" in ROM"
  CELL- DUP CP ! @ DUP CONTEXT ! LAST ! ;

: SAVE ( track -- ) CR (SAVE) ABORT" disk error" ;
: LOAD ( track -- ) CR (LOAD) ?DUP IF -20 = ABORT" not a dictionary saved from this address"
  1 ABORT" disk error" THEN ;

\ ================================================================ tools

: .S ( -- ) CR DEPTH ?DUP IF 1- 0 SWAP DO I PICK . -1 +LOOP THEN ."  <sp" ;
: WORDS ( -- ) CR 0 CONTEXT @ BEGIN ?DUP WHILE
    DUP C@ 31 AND ROT + 1+ DUP 72 > IF CR DROP DUP C@ 31 AND 1+ THEN SWAP
    DUP .ID SPACE CELL- @ NUF? IF DROP 0 THEN
  REPEAT DROP ;
:H .HEX ( u n -- ) >R <# R> 0 ?DO # LOOP #> TYPE ;
: DUMP ( a u -- ) BASE @ >R HEX OVER + SWAP
  BEGIN 2DUP U> WHILE
    CR DUP 5 .HEX ." :"
    16 0 DO SPACE DUP I + C@ 2 .HEX LOOP
    2 SPACES 16 0 DO DUP I + C@ DUP 32 127 WITHIN 0= IF DROP 46 THEN EMIT LOOP
    16 + NUF? IF NIP DUP THEN
  REPEAT 2DROP R> BASE ! ;
: SEE ( -- ) ' DUP 2 + @ #{doLIST} = 0= IF DROP ."  not a colon definition" EXIT THEN
  CR ." : " DUP >NAME ?DUP IF .ID THEN 6 +
  BEGIN DUP @ DUP ['] EXIT = 0= WHILE
    SPACE DUP >NAME ?DUP IF .ID ELSE DUP U. THEN
    DUP ['] doLIT = OVER ['] branch = OR OVER ['] ?branch = OR
    OVER ['] (next) = OR OVER ['] (do) = OR OVER ['] (?do) = OR
    OVER ['] (loop) = OR OVER ['] (+loop) = OR
    IF DROP CELL+ DUP @ U. ELSE
      DUP ['] ."| = OVER ['] S"| = OR OVER ['] $"| = OR OVER ['] abort"| = OR
      IF DROP CELL+ DUP COUNT SPACE [CHAR] " EMIT TYPE [CHAR] " EMIT
        COUNT + ALIGNED CELL- ELSE DROP THEN
    THEN CELL+
  REPEAT 2DROP ."  ;" ;

: VER ( -- n ) $100 ;
: hi ( -- ) CR ." eForth 1.0 for MON68K (68008, 32-bit cells),"
  UNUSED U. ."  bytes free" CR
  ." BYE returns to the monitor; FW there comes back to this session." CR ;
:H WARM-HI ( -- ) CR ." eForth warm start" CR ;
