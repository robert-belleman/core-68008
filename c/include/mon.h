/* mon.h - MON68K TRAP #15 calls from C (see monitor/MONITOR.md, "API").
 * Every call is inline: D0 = function, arguments in D1/D2/A0/A1,
 * result in D0. The monitor preserves all other registers. */
#ifndef MON_H
#define MON_H

enum {
    MON_EXIT, MON_GETC, MON_PUTC, MON_PUTS, MON_KBHIT, MON_GETLINE,
    MON_PUTHEX, MON_PUTDEC, MON_CRLF, MON_SETVEC, MON_GETVEC,
    MON_ABORTCTL, MON_LED, MON_DISASM, MON_INFO, MON_GETCNB
};

/* MON_INFO block */
struct mon_info {
    unsigned long user_ram, ram_top, ssp, usp, window, duart, duart_isr;
    unsigned short duart_vec, version;
};

#define MON_CALL(fn, d1, d2, a0, a1) ({                                  \
    register long _d0 __asm__("d0") = (fn);                              \
    register long _d1 __asm__("d1") = (long)(d1);                        \
    register long _d2 __asm__("d2") = (long)(d2);                        \
    register long _a0 __asm__("a0") = (long)(a0);                        \
    register long _a1 __asm__("a1") = (long)(a1);                        \
    __asm__ volatile ("trap #15" : "+d"(_d0)                             \
                      : "d"(_d1), "d"(_d2), "a"(_a0), "a"(_a1) : "cc", "memory"); \
    _d0; })

static inline void mon_exit(int code)        { MON_CALL(MON_EXIT, code, 0, 0, 0); }
static inline int  mon_getc(void)            { return MON_CALL(MON_GETC, 0, 0, 0, 0); }   /* -1: Ctrl-C */
static inline int  mon_getc_nb(void)         { return MON_CALL(MON_GETCNB, 0, 0, 0, 0); } /* -1: none */
static inline void mon_putc(int c)           { MON_CALL(MON_PUTC, c, 0, 0, 0); }
static inline void mon_puts(const char *s)   { MON_CALL(MON_PUTS, 0, 0, s, 0); }  /* no newline added */
static inline int  mon_kbhit(void)           { return MON_CALL(MON_KBHIT, 0, 0, 0, 0); }
static inline int  mon_getline(char *buf, int size)                     /* -1: aborted */
                                             { return MON_CALL(MON_GETLINE, size, 0, buf, 0); }
static inline void mon_puthex(unsigned long v, int digits)
                                             { MON_CALL(MON_PUTHEX, v, digits, 0, 0); }
static inline void mon_putdec(unsigned long v) { MON_CALL(MON_PUTDEC, v, 0, 0, 0); }
static inline void mon_crlf(void)            { MON_CALL(MON_CRLF, 0, 0, 0, 0); }
static inline void *mon_setvec(int vec, void (*handler)(void))
                                             { return (void *)MON_CALL(MON_SETVEC, vec, 0, handler, 0); }
static inline void *mon_getvec(int vec)      { return (void *)MON_CALL(MON_GETVEC, vec, 0, 0, 0); }
static inline int  mon_abortctl(int on)      { return MON_CALL(MON_ABORTCTL, on, 0, 0, 0); }
static inline void mon_led(int on)           { MON_CALL(MON_LED, on, 0, 0, 0); }
static inline int  mon_disasm(const void *addr, char buf[64])
                                             { return MON_CALL(MON_DISASM, 0, 0, addr, buf); }
static inline const struct mon_info *mon_info(void) {
    register long _d0 __asm__("d0") = MON_INFO;
    register const struct mon_info *_a0 __asm__("a0");
    __asm__ volatile ("trap #15" : "+d"(_d0), "=a"(_a0) : : "cc", "memory");
    return _a0;
}

#endif
