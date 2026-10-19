#ifndef SHOTWELL_SINGLE_INSTANCE_H
#define SHOTWELL_SINGLE_INSTANCE_H

#include <fcntl.h>
#include <stdio.h>
#include <string.h>
#include <sys/file.h>
#include <unistd.h>

static int shotbetter_instance_fd = -1;

/* Take an exclusive, non-blocking lock on path.  The descriptor is kept open
 * for the lifetime of the process, so the kernel releases the lock on exit. */
static inline int shotbetter_acquire_instance_lock(const char *path) {
    int fd = open(path, O_CREAT | O_RDWR, 0600);
    if (fd < 0)
        return 1; /* if the lock file cannot be created, do not block startup */

    if (flock(fd, LOCK_EX | LOCK_NB) != 0) {
        close(fd);
        return 0;
    }

    char buffer[32];
    int length = snprintf(buffer, sizeof(buffer), "%d\n", (int) getpid());
    if (length > 0) {
        if (ftruncate(fd, 0) == 0)
            (void) write(fd, buffer, (size_t) length);
    }

    shotbetter_instance_fd = fd;
    return 1;
}

static inline void shotbetter_release_instance_lock(void) {
    if (shotbetter_instance_fd >= 0) {
        flock(shotbetter_instance_fd, LOCK_UN);
        close(shotbetter_instance_fd);
        shotbetter_instance_fd = -1;
    }
}

#endif
