#define _GNU_SOURCE
#ifndef SHOTWELL_CRASH_HANDLER_H
#define SHOTWELL_CRASH_HANDLER_H

#include <execinfo.h>
#include <fcntl.h>
#include <signal.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <unistd.h>

static void shotbetter_crash_handler(int sig) {
    void *frames[64];
    int count = backtrace(frames, 64);

    const char *path = getenv("SHOTBETTER_CRASH_LOG");
    int fd = STDERR_FILENO;
    if (path != NULL && path[0] != '\0')
        fd = open(path, O_CREAT | O_WRONLY | O_APPEND, 0644);

    if (fd >= 0) {
        char buffer[128];
        int length = snprintf(buffer, sizeof(buffer),
            "\nShotbetter crashed with signal %d\n", sig);
        if (length > 0)
            write(fd, buffer, (size_t) length);
        backtrace_symbols_fd(frames, count, fd);
        write(fd, "\n", 1);
    }

    _exit(128 + sig);
}

static inline void shotbetter_install_crash_handlers(void) {
    signal(SIGSEGV, shotbetter_crash_handler);
    signal(SIGABRT, shotbetter_crash_handler);
    signal(SIGBUS, shotbetter_crash_handler);
    signal(SIGILL, shotbetter_crash_handler);
    signal(SIGFPE, shotbetter_crash_handler);
}

#endif
