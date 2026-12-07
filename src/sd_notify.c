/*
 * screenguard-sd-notify — send one WATCHDOG=1 ping to systemd.
 *
 * The Dart daemon has no datagram-socket API, so it shells out to this
 * helper every 30s. With WatchdogSec=90 in the unit file, a dead daemon
 * (killed, OOM, wedged) is restarted by systemd within ~90s even though
 * Restart=only-on-failure would not catch SIGKILL.
 *
 * Silent no-op (exit 0) when NOTIFY_SOCKET is unset: dev runs without
 * systemd must not break.
 *
 * Build:
 *   cc -O2 -Wall -Wextra -std=c99 -o screenguard-sd-notify src/sd_notify.c
 */
#define _POSIX_C_SOURCE 200809L
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <unistd.h>
#include <sys/socket.h>
#include <sys/un.h>

int main(void) {
    const char *path = getenv("NOTIFY_SOCKET");
    if (path == NULL || path[0] == '\0') return 0;

    int fd = socket(AF_UNIX, SOCK_DGRAM | SOCK_CLOEXEC, 0);
    if (fd < 0) return 0; /* never fatal */

    struct sockaddr_un addr;
    memset(&addr, 0, sizeof addr);
    addr.sun_family = AF_UNIX;

    if (path[0] == '@') {
        /* Abstract namespace: replace the leading @ with NUL. */
        strncpy(addr.sun_path + 1, path + 1, sizeof addr.sun_path - 2);
        addr.sun_path[0] = '\0';
    } else {
        strncpy(addr.sun_path, path, sizeof addr.sun_path - 1);
    }

    ssize_t r = sendto(fd, "WATCHDOG=1", 10, 0,
                       (const struct sockaddr *)&addr, sizeof addr);
    (void)r;
    close(fd);
    return 0;
}
