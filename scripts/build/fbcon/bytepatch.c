// SPDX-License-Identifier: GPL-2.0
/*
 * bytepatch FILE ORIGINAL-HEX PATCHED-HEX
 * Replace a byte sequence that occurs exactly once. Exits 0 when the file is
 * patched or already was; 1 when neither form is found exactly once (e.g. a
 * DSM update changed the code), leaving the file untouched. The ramdisk's
 * BusyBox has no dd/od/sed, so the boot hook uses this instead.
 */
#include <fcntl.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/stat.h>
#include <unistd.h>

static size_t unhex(const char *hex, unsigned char *out, size_t max)
{
	size_t n = strlen(hex) / 2, i;
	unsigned int byte;

	if (strlen(hex) % 2 || n == 0 || n > max)
		return 0;
	for (i = 0; i < n; i++) {
		if (sscanf(hex + 2 * i, "%2x", &byte) != 1)
			return 0;
		out[i] = byte;
	}
	return n;
}

static long find_once(const unsigned char *data, size_t size,
		      const unsigned char *pat, size_t len)
{
	long found = -1;
	size_t i;

	for (i = 0; i + len <= size; i++) {
		if (memcmp(data + i, pat, len))
			continue;
		if (found >= 0)
			return -2;
		found = i;
	}
	return found;
}

int main(int argc, char **argv)
{
	unsigned char orig[256], patched[256], *data;
	size_t len, len2;
	struct stat st;
	long at;
	int fd;

	if (argc != 4) {
		fprintf(stderr, "usage: %s FILE ORIGINAL-HEX PATCHED-HEX\n", argv[0]);
		return 2;
	}
	len = unhex(argv[2], orig, sizeof(orig));
	len2 = unhex(argv[3], patched, sizeof(patched));
	if (!len || len != len2) {
		fprintf(stderr, "bytepatch: bad hex arguments\n");
		return 2;
	}
	fd = open(argv[1], O_RDWR);
	if (fd < 0 || fstat(fd, &st) < 0 || !(data = malloc(st.st_size)) ||
	    read(fd, data, st.st_size) != st.st_size) {
		perror(argv[1]);
		return 1;
	}
	if (find_once(data, st.st_size, patched, len) >= 0)
		return 0;
	at = find_once(data, st.st_size, orig, len);
	if (at < 0) {
		fprintf(stderr, "bytepatch: %s: original bytes not found exactly once\n", argv[1]);
		return 1;
	}
	if (pwrite(fd, patched, len, at) != (ssize_t)len || fsync(fd) < 0) {
		perror(argv[1]);
		return 1;
	}
	printf("bytepatch: %s patched at 0x%lx\n", argv[1], at);
	return 0;
}
