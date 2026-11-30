/* crt0.S - start-up code for C programs under MON68K.
 *
 * LO sets PC to the S-record entry address (_start), GO runs it in
 * supervisor mode. crt0 sets its own stack, clears .bss, runs the
 * constructors, calls main(0, NULL) and passes main's return value to
 * exit(), which ends in the monitor's EXIT call (D1 = exit code).
 */
        .section .text.start,"ax"
        .globl  _start
_start:
        lea     __stack_top,%sp
        lea     __bss_start,%a0
        lea     __bss_end,%a1
1:      cmpa.l  %a1,%a0
        bcc.s   2f
        clr.l   (%a0)+
        bra.s   1b
2:      jsr     __libc_init_array
        clr.l   -(%sp)                  /* argv = NULL */
        clr.l   -(%sp)                  /* argc = 0 */
        jsr     main
        addq.l  #8,%sp
        move.l  %d0,-(%sp)
        jsr     exit                    /* does not return */

/* _exit(code): back to the monitor. GO again restarts the program. */
        .text
        .globl  _exit
_exit:
        move.l  4(%sp),%d1
        moveq   #0,%d0                  /* MON_EXIT */
        trap    #15
        bra.s   _start

/* No crti/crtn: empty _init/_fini for __libc_init_array/__libc_fini_array. */
        .globl  _init, _fini
_init:
_fini:
        rts
