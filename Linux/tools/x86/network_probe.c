// Whether a running ogura-server can still reach the network: loaded into it (LD_PRELOAD), a thread tries again and again and
// writes what comes of it to OGURA_PROBE_LOG. Ways: socket() as the program's own system call (AF_INET, AF_INET6, AF_UNIX),
// io_uring_setup, and on x86_64 the two other system call tables of the kernel: 32-bit (int 0x80) and x32.
// The last two are tried in a child process, which the filter may end.
#define _GNU_SOURCE
#include <errno.h>
#include <pthread.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/socket.h>
#include <sys/syscall.h>
#include <sys/wait.h>
#include <unistd.h>

static FILE *out;

static long native(long number, long a, long b, long c) {
    long result = syscall(number, a, b, c);
    if (result >= 0 && number == SYS_socket) close((int)result);
    return result < 0 ? -errno : 0;
}

#ifdef __x86_64__
static long table32(void) {
    // socket is 359 in the 32-bit table
    long result;
    __asm__ volatile("int $0x80" : "=a"(result) : "a"(359L), "b"((long)AF_INET), "c"((long)SOCK_STREAM), "d"(0L) : "memory", "r8", "r9", "r10", "r11");
    return result;
}

static long table32x(void) {
    long result;
    register long number __asm__("rax") = 41 | 0x40000000;
    __asm__ volatile("syscall" : "=a"(result) : "r"(number), "D"((long)AF_INET), "S"((long)SOCK_STREAM), "d"(0L) : "rcx", "r11", "memory");
    return result;
}

static void in_child(const char *name, long (*attempt)(void)) {
    pid_t child = fork();
    if (child == 0) {
        long result = attempt();
        _exit(result >= 0 ? 0 : result == -EACCES ? 1 : result == -ENOSYS ? 2 : 3);
    }
    int status = 0;
    waitpid(child, &status, 0);
    if (WIFSIGNALED(status)) fprintf(out, " %s:ended-by-signal-%d", name, WTERMSIG(status));
    else fprintf(out, " %s:%s", name, WEXITSTATUS(status) == 0 ? "OPENED" : WEXITSTATUS(status) == 1 ? "EACCES" : WEXITSTATUS(status) == 2 ? "ENOSYS" : "other");
}
#endif

static void report(const char *name, long result) {
    fprintf(out, " %s:%s", name, result == 0 ? "OPENED" : result == -EACCES ? "EACCES" : result == -ENOSYS ? "ENOSYS" : strerror((int)-result));
}

static void *probe(void *unused) {
    for (int round = 0; round < 40; round++) {
        fprintf(out, "%d", round);
        report("inet", native(SYS_socket, AF_INET, SOCK_STREAM, 0));
        report("inet6", native(SYS_socket, AF_INET6, SOCK_DGRAM, 0));
        report("unix", native(SYS_socket, AF_UNIX, SOCK_STREAM, 0));
        report("io_uring", native(SYS_io_uring_setup, 1, 0, 0));
#ifdef __x86_64__
        in_child("32-bit", table32);
        in_child("x32", table32x);
#endif
        fprintf(out, "\n");
        fflush(out);
        usleep(500000);
    }
    return NULL;
}

__attribute__((constructor)) static void start(void) {
    const char *path = getenv("OGURA_PROBE_LOG");
    if (path == NULL || (out = fopen(path, "a")) == NULL) return;
    pthread_t thread;
    pthread_create(&thread, NULL, probe, NULL);
}
