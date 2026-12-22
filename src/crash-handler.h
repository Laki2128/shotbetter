/* SPDX-License-Identifier: GPL-3.0-or-later
 *
 * This program is free software: you can redistribute it and/or modify
 * it under the terms of the GNU General Public License as published by
 * the Free Software Foundation, either version 3 of the License, or
 * (at your option) any later version.
 *
 * This program is distributed in the hope that it will be useful,
 * but WITHOUT ANY WARRANTY; without even the implied warranty of
 * MERCHANTABILITY or FITNESS FOR A PARTICULAR PURPOSE.  See the
 * GNU General Public License for more details.
 *
 * You should have received a copy of the GNU General Public License
 * along with this program.  If not, see <https://www.gnu.org/licenses/>.
 */

#ifndef SHOTBETTER_CRASH_HANDLER_H
#define SHOTBETTER_CRASH_HANDLER_H

/*
 * Minimal fatal-signal bridge for the temporary crash reporter.
 *
 * The handler writes the support-log trace and, when the reporter is watching,
 * a dedicated trace and a small record to a pre-opened pipe.  It deliberately
 * does not call GTK, GLib, or allocate anything beyond the existing
 * backtrace_symbols() call.  Only CrashReporter.c includes this header through
 * its generated C, so the static state below is shared by every helper call.
 */

#define _GNU_SOURCE
#include <errno.h>
#include <execinfo.h>
#include <fcntl.h>
#include <signal.h>
#include <stdbool.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <unistd.h>

#define SHOTBETTER_CRASH_TRACE_PATH_MAX 4096
#define SHOTBETTER_CRASH_ALT_STACK_SIZE 65536

static volatile sig_atomic_t shotbetter_crash_channel_fd = -1;
static char shotbetter_crash_trace_path[SHOTBETTER_CRASH_TRACE_PATH_MAX] = "";
static char shotbetter_crash_alt_stack[SHOTBETTER_CRASH_ALT_STACK_SIZE];
static bool shotbetter_crash_handlers_installed = false;

static inline void shotbetter_crash_write_all(int fd, const char *data, size_t length) {
    while (length > 0) {
        ssize_t written = write(fd, data, length);
        if (written < 0) {
            if (errno == EINTR)
                continue;
            break;
        }
        data += written;
        length -= (size_t) written;
    }
}

static inline void shotbetter_crash_set_channel(int fd) {
    shotbetter_crash_channel_fd = (sig_atomic_t) fd;
}

static inline void shotbetter_crash_set_trace_path(const char *path) {
    if (path == NULL || path[0] == '\0') {
        shotbetter_crash_trace_path[0] = '\0';
        return;
    }

    snprintf(shotbetter_crash_trace_path, sizeof(shotbetter_crash_trace_path), "%s", path);
}

static inline void shotbetter_crash_send(const char *record) {
    int fd = (int) shotbetter_crash_channel_fd;
    if (fd >= 0 && record != NULL)
        shotbetter_crash_write_all(fd, record, strlen(record));
}

static inline void shotbetter_crash_close_channel(void) {
    int fd = (int) shotbetter_crash_channel_fd;
    shotbetter_crash_channel_fd = -1;
    if (fd >= 0)
        close(fd);
}

static inline void shotbetter_crash_write_trace(int fd, int sig, char **symbols, int count) {
    if (fd < 0)
        return;

    char buffer[128];
    int length = snprintf(buffer, sizeof(buffer),
        "\nShotbetter crashed with signal %d\n", sig);
    if (length > 0)
        shotbetter_crash_write_all(fd, buffer, (size_t) length);

    // Only emit the symbol/offset part of each backtrace line.  The full form
    // starts with the executable or library path, which can contain the
    // user's home directory and is not needed for diagnosis.
    if (symbols != NULL) {
        for (int i = 0; i < count; i++) {
            const char *line = symbols[i];
            const char *symbol = (line != NULL) ? strchr(line, '(') : NULL;
            if (symbol != NULL) {
                shotbetter_crash_write_all(fd, symbol, strlen(symbol));
                shotbetter_crash_write_all(fd, "\n", 1);
            }
        }
    }
    shotbetter_crash_write_all(fd, "\n", 1);
}

static void shotbetter_crash_handler(int sig) {
    void *frames[64];
    int count = backtrace(frames, 64);
    char **symbols = backtrace_symbols(frames, count);

    int log_fd = STDERR_FILENO;
    bool close_log_fd = false;
    const char *log_path = getenv("SHOTBETTER_CRASH_LOG");
    if (log_path != NULL && log_path[0] != '\0') {
        int opened = open(log_path, O_CREAT | O_WRONLY | O_APPEND, 0600);
        if (opened >= 0) {
            log_fd = opened;
            close_log_fd = true;
        }
    }

    int trace_fd = -1;
    if (shotbetter_crash_trace_path[0] != '\0') {
        trace_fd = open(shotbetter_crash_trace_path, O_CREAT | O_WRONLY | O_APPEND, 0600);
        if (trace_fd < 0)
            trace_fd = -1;
    }

    shotbetter_crash_write_trace(log_fd, sig, symbols, count);
    if (trace_fd >= 0 && trace_fd != log_fd)
        shotbetter_crash_write_trace(trace_fd, sig, symbols, count);

    int channel = (int) shotbetter_crash_channel_fd;
    if (channel >= 0) {
        char record[64];
        int length = snprintf(record, sizeof(record), "CRASH %d\n", sig);
        if (length > 0)
            shotbetter_crash_write_all(channel, record, (size_t) length);
    }

    if (close_log_fd)
        close(log_fd);
    if (trace_fd >= 0)
        close(trace_fd);
    if (symbols != NULL)
        free(symbols);

    // Let the system's normal core-dump and crash handling run after our
    // record is safely out of the process.
    signal(sig, SIG_DFL);
    sigset_t unblocked;
    sigemptyset(&unblocked);
    sigaddset(&unblocked, sig);
    sigprocmask(SIG_UNBLOCK, &unblocked, NULL);
    raise(sig);
    _exit(128 + sig);
}

static inline void shotbetter_install_crash_handlers(void) {
    if (shotbetter_crash_handlers_installed)
        return;
    shotbetter_crash_handlers_installed = true;

    stack_t stack;
    memset(&stack, 0, sizeof(stack));
    stack.ss_sp = shotbetter_crash_alt_stack;
    stack.ss_size = sizeof(shotbetter_crash_alt_stack);
    stack.ss_flags = 0;
    sigaltstack(&stack, NULL);

    struct sigaction action;
    memset(&action, 0, sizeof(action));
    action.sa_handler = shotbetter_crash_handler;
    sigemptyset(&action.sa_mask);
    action.sa_flags = SA_ONSTACK | SA_RESETHAND;

    sigaction(SIGSEGV, &action, NULL);
    sigaction(SIGABRT, &action, NULL);
    sigaction(SIGBUS, &action, NULL);
    sigaction(SIGILL, &action, NULL);
    sigaction(SIGFPE, &action, NULL);
    // GLib's fatal log handler breaks into the debugger (SIGTRAP on some
    // builds), so capture it too and leave a support-log trace/report.
    sigaction(SIGTRAP, &action, NULL);
}

#endif
