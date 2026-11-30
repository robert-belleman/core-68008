/* syscalls.c - newlib system calls on top of the MON68K API.
 *
 * stdout/stderr: '\n' is sent as CR LF.
 * stdin: a whole line is read with the monitor's GETLINE (echo, backspace)
 * and handed to newlib with a '\n' at the end; Ctrl-C gives EOF.
 * No files: open() fails with ENOENT.
 */
#include <errno.h>
#include <sys/stat.h>
#include <sys/times.h>
#include <unistd.h>
#include "mon.h"

#undef errno
extern int errno;

ssize_t write(int fd, const void *buf, size_t len)
{
    const char *p = buf;
    if (fd != 1 && fd != 2) { errno = EBADF; return -1; }
    for (size_t i = 0; i < len; i++) {
        if (p[i] == '\n') mon_putc('\r');
        mon_putc(p[i]);
    }
    return len;
}

static char line[256];
static int  line_len, line_pos;

ssize_t read(int fd, void *buf, size_t len)
{
    char *p = buf;
    size_t n = 0;
    if (fd != 0) { errno = EBADF; return -1; }
    if (line_pos >= line_len) {
        int r = mon_getline(line, sizeof line - 1);
        mon_crlf();
        if (r < 0) return 0;                    /* Ctrl-C: EOF */
        line[r] = '\n';
        line_len = r + 1;
        line_pos = 0;
    }
    while (n < len && line_pos < line_len) p[n++] = line[line_pos++];
    return n;
}

extern char __heap_start[], __heap_end[];
static char *heap_ptr = __heap_start;

void *sbrk(ptrdiff_t incr)
{
    char *old = heap_ptr;
    if (heap_ptr + incr > __heap_end || heap_ptr + incr < __heap_start) {
        errno = ENOMEM;
        return (void *)-1;
    }
    heap_ptr += incr;
    return old;
}

int close(int fd)                    { (void)fd; return 0; }
int isatty(int fd)                   { return fd <= 2; }
int fstat(int fd, struct stat *st)   { (void)fd; st->st_mode = S_IFCHR; return 0; }
off_t lseek(int fd, off_t o, int w)  { (void)fd; (void)o; (void)w; errno = ESPIPE; return -1; }
int open(const char *n, int f, ...)  { (void)n; (void)f; errno = ENOENT; return -1; }
int getpid(void)                     { return 1; }
int kill(int pid, int sig)           { (void)pid; (void)sig; errno = EINVAL; return -1; }
int unlink(const char *n)            { (void)n; errno = ENOENT; return -1; }
int link(const char *a, const char *b) { (void)a; (void)b; errno = EMLINK; return -1; }
clock_t times(struct tms *t)         { (void)t; return (clock_t)-1; }
int gettimeofday(void *tv, void *tz) { (void)tv; (void)tz; errno = ENOSYS; return -1; }
