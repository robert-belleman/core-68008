/* hello.c - C on the core68008: newlib printf, malloc, and the monitor API. */
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include "mon.h"

static int squares[10];                 /* .bss, cleared by crt0 */
static const char *greeting = "Hello from C on the 68008!";   /* .data */

int main(void)
{
    const struct mon_info *mi = mon_info();
    long sum = 0;

    printf("%s\n", greeting);
    printf("Monitor version %x.%02x, user RAM $%05lx-$%05lx\n",
           mi->version >> 8, mi->version & 0xff, mi->user_ram, mi->ram_top - 1);

    for (int i = 0; i < 10; i++) {
        squares[i] = i * i;
        sum += squares[i];
    }
    printf("sum of squares 0..9 = %ld, 100000/7 = %ld, 123456789*3 = %ld\n",
           sum, 100000L / 7, 123456789L * 3);

    char *p = malloc(64);
    strcpy(p, "malloc works");
    printf("%s (at $%05lx)\n", p, (unsigned long)p);
    free(p);

    mon_puts("Direct monitor call: PUTHEX $");
    mon_puthex(0xC0FFEE, 6);
    mon_crlf();

    printf("Type your name: ");
    fflush(stdout);
    char name[40];
    if (fgets(name, sizeof name, stdin)) {
        name[strcspn(name, "\n")] = 0;
        printf("Nice to meet you, %s.\n", name);
    }
    return 42;
}
