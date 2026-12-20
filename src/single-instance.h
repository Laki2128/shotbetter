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
