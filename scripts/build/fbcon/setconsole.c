// SPDX-License-Identifier: GPL-2.0
/* setconsole TTY: redirect /dev/console output to TTY (TIOCCONS). The
 * ramdisk's BusyBox lacks this applet; used when no screen is available. */
#include <fcntl.h>
#include <stdio.h>
#include <unistd.h>

/* The toolkit sysroot lacks asm/ioctls.h; x86 value from asm-generic. */
#define TIOCCONS 0x541D
extern int ioctl(int fd, unsigned long request, ...);

int main(int argc, char **argv)
{
	int fd;

	if (argc != 2) {
		fprintf(stderr, "usage: %s /dev/ttyS0\n", argv[0]);
		return 2;
	}
	fd = open(argv[1], O_RDWR | O_NOCTTY);
	if (fd < 0 || ioctl(fd, TIOCCONS) < 0) {
		perror(argv[1]);
		return 1;
	}
	close(fd);
	return 0;
}
