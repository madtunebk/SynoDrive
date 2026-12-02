// SPDX-License-Identifier: GPL-2.0
/*
 * hddboot [--check] DISK FAT-IMAGE GRUB-BOOT-IMG GRUB-CORE-IMG
 * hddboot --extract DISK DIR
 *
 * --extract saves DISK's existing boot partition as DIR/hdd-boot.img,
 * DIR/boot.img and DIR/core.img (the inputs above), so an installer started
 * from the disks can put it back after the install repartitions them.
 *
 * --check only reports: exit 0 if DISK already has this boot partition entry,
 * boot code, GRUB core and FAT image, 3 if it needs (re)writing, 1 for
 * non-DSM disks or read errors.
 * DSM rewrites the partition table when it creates or repairs storage pools,
 * dropping slot 4; the boot-guard service uses --check to restore it.
 *
 * Make a DSM data disk bootable without the USB stick. DSM partitions disks
 * with an MBR (dos) label: p1 system (md0), p2 swap (md1), p3 data, and leaves
 * a gap between p2 and p3 plus primary slot 4 unused. This tool:
 *   - checks that layout (or an earlier hddboot p4) and the gap size,
 *   - writes FAT-IMAGE (GRUB, kernel, ramdisk) into the gap,
 *   - adds/refreshes MBR slot 4 as type 0xEF (EFI system partition),
 *   - installs GRUB's BIOS boot code: boot.img in the MBR code area (first
 *     440 bytes; the disk signature and partition table are kept) and
 *     core.img in sectors 1..N, which must stay below sector 500 because
 *     Synology keeps data at sectors 500, 512 and 1000+.
 * Refuses anything else, so a disk with an unexpected layout is left alone.
 */
#include <errno.h>
#include <fcntl.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/stat.h>
#include <unistd.h>

/* Messages inside GRUB's diskboot.img, the first sector of every GRUB core. */
static const char diskboot_msg[] = "loading\0.\0\r\n\0Geom\0Read\0 Error";

/* The toolkit sysroot lacks the kernel UAPI ioctl headers. */
#define BLKRRPART 0x125f	/* _IO(0x12, 95): re-read partition table */
extern int ioctl(int fd, unsigned long request, ...);

#define SECTOR 512
#define CORE_LIMIT 500		/* first sector Synology uses after the MBR */
#define PART_TABLE 446
#define KERNEL_SECTOR 0x5c	/* GRUB_BOOT_MACHINE_KERNEL_SECTOR in boot.img */
/* DSM starts the data partition (p3) this far after swap (p2); a freshly
 * installed disk has no p3 until the first storage pool is created. */
#define DSM_GAP_SECTORS 262144

struct part {
	uint8_t boot, chs1[3], type, chs2[3];
	uint32_t start, size;
} __attribute__((packed));

static unsigned char *slurp(const char *path, size_t *len)
{
	struct stat st;
	unsigned char *buf;
	int fd = open(path, O_RDONLY);

	if (fd < 0 || fstat(fd, &st) < 0 || !(buf = malloc(st.st_size + SECTOR)) ||
	    read(fd, buf, st.st_size) != st.st_size) {
		perror(path);
		exit(1);
	}
	close(fd);
	*len = st.st_size;
	return buf;
}

static void pwrite_all(int fd, const void *buf, size_t len, off_t off, const char *what)
{
	if (pwrite(fd, buf, len, off) != (ssize_t)len) {
		fprintf(stderr, "hddboot: writing %s: %s\n", what, strerror(errno));
		exit(1);
	}
}

static int has_diskboot(const unsigned char *p, size_t len)
{
	for (size_t i = 0; i + sizeof diskboot_msg <= len; i++)
		if (!memcmp(p + i, diskboot_msg, sizeof diskboot_msg))
			return 1;
	return 0;
}

static void save(const char *dir, const char *name, const void *buf, size_t len)
{
	char path[4096];
	int fd;

	snprintf(path, sizeof(path), "%s/%s", dir, name);
	fd = open(path, O_WRONLY | O_CREAT | O_TRUNC, 0644);
	if (fd < 0 || write(fd, buf, len) != (ssize_t)len || close(fd) < 0) {
		perror(path);
		exit(1);
	}
}

static int extract(const char *disk, const char *dir)
{
	unsigned char mbr[SECTOR], first[SECTOR], *buf;
	struct part table[4];
	size_t core_sectors, fat_len;
	int fd = open(disk, O_RDONLY);

	if (fd < 0 || pread(fd, mbr, SECTOR, 0) != SECTOR || pread(fd, first, SECTOR, SECTOR) != SECTOR) {
		perror(disk);
		return 1;
	}
	memcpy(table, mbr + PART_TABLE, sizeof(table));
	/* The GRUB core's first sector (diskboot.img) ends with its blocklist:
	 * start sector (8 bytes), sector count (2), segment (2). */
	core_sectors = 1 + (first[SECTOR - 4] | first[SECTOR - 3] << 8);
	if (mbr[510] != 0x55 || mbr[511] != 0xaa || table[3].type != 0xef || !table[3].size ||
	    !has_diskboot(first, SECTOR) || core_sectors < 2 || 1 + core_sectors > CORE_LIMIT) {
		fprintf(stderr, "hddboot: %s has no hddboot boot partition\n", disk);
		return 1;
	}
	fat_len = (size_t)table[3].size * SECTOR;
	buf = malloc(fat_len > core_sectors * SECTOR ? fat_len : core_sectors * SECTOR);
	if (!buf || pread(fd, buf, core_sectors * SECTOR, SECTOR) != (ssize_t)(core_sectors * SECTOR)) {
		perror(disk);
		return 1;
	}
	save(dir, "core.img", buf, core_sectors * SECTOR);
	if (pread(fd, buf, fat_len, (off_t)table[3].start * SECTOR) != (ssize_t)fat_len) {
		perror(disk);
		return 1;
	}
	save(dir, "hdd-boot.img", buf, fat_len);
	save(dir, "boot.img", mbr, SECTOR);
	printf("hddboot: saved the boot partition of %s in %s\n", disk, dir);
	return 0;
}

static int zero(const unsigned char *p, size_t len)
{
	while (len--)
		if (*p++)
			return 0;
	return 1;
}

/* A matching partition table and GRUB core do not prove that the kernel and
 * ramdisk inside the FAT boot image are current. Compare the entire image. */
static int image_matches(int fd, const unsigned char *image, size_t len, off_t off)
{
	unsigned char buf[64 * 1024];
	size_t done = 0;

	while (done < len) {
		size_t count = len - done < sizeof(buf) ? len - done : sizeof(buf);
		ssize_t got = pread(fd, buf, count, off + done);

		if (got != (ssize_t)count) {
			if (got >= 0)
				errno = EIO;
			return -1;
		}
		if (memcmp(buf, image + done, count))
			return 0;
		done += count;
	}
	return 1;
}

int main(int argc, char **argv)
{
	unsigned char mbr[SECTOR], *fat, *boot, *core, *old;
	size_t fat_len, boot_len, core_len, core_sectors;
	struct part table[4];
	uint32_t gap_start, gap_end, fat_sectors;
	int fd, refresh, check = 0, ours;

	if (argc == 4 && !strcmp(argv[1], "--extract"))
		return extract(argv[2], argv[3]);
	if (argc == 6 && !strcmp(argv[1], "--check")) {
		check = 1;
		argv++;
		argc--;
	}
	if (argc != 5) {
		fprintf(stderr, "usage: %s [--check] DISK FAT-IMAGE GRUB-BOOT-IMG GRUB-CORE-IMG\n"
			"       %s --extract DISK DIR\n", argv[0], argv[0]);
		return 2;
	}
	fat = slurp(argv[2], &fat_len);
	boot = slurp(argv[3], &boot_len);
	core = slurp(argv[4], &core_len);
	core_sectors = (core_len + SECTOR - 1) / SECTOR;
	memset(core + core_len, 0, core_sectors * SECTOR - core_len);
	fat_sectors = (fat_len + SECTOR - 1) / SECTOR;
	if (boot_len != SECTOR || core_sectors < 2 || 1 + core_sectors > CORE_LIMIT) {
		fprintf(stderr, "hddboot: unexpected GRUB image sizes (boot %zu, core %zu sectors)\n",
			boot_len, core_sectors);
		return 1;
	}

	fd = open(argv[1], check ? O_RDONLY : O_RDWR | O_SYNC);
	if (fd < 0 || pread(fd, mbr, SECTOR, 0) != SECTOR) {
		perror(argv[1]);
		return 1;
	}
	memcpy(table, mbr + PART_TABLE, sizeof(table));
	if (mbr[510] != 0x55 || mbr[511] != 0xaa || table[0].type != 0xfd ||
	    table[1].type != 0xfd || (table[2].type != 0xfd && table[2].type != 0)) {
		fprintf(stderr, "hddboot: %s: not a DSM disk (MBR with DSM RAID partitions)\n", argv[1]);
		return 1;
	}
	gap_start = table[1].start + table[1].size;
	if (table[2].type) {
		gap_end = table[2].start;
	} else {
		/* No data partition yet: use the gap DSM reserves before it,
		 * if the disk is that large. */
		off_t disk_end = lseek(fd, 0, SEEK_END) / SECTOR;

		gap_end = gap_start + DSM_GAP_SECTORS;
		if (disk_end < (off_t)gap_end)
			gap_end = gap_start;
	}
	gap_start = (gap_start + 2047) & ~2047u;	/* 1 MiB alignment */
	refresh = table[3].type == 0xef && table[3].start == gap_start;
	if (table[3].type && !refresh) {
		fprintf(stderr, "hddboot: %s: partition slot 4 is in use\n", argv[1]);
		return 1;
	}
	if (gap_end < gap_start || gap_end - gap_start < fat_sectors) {
		fprintf(stderr, "hddboot: %s: gap between p2 and p3 is too small (%u sectors, need %u)\n",
			argv[1], gap_end > gap_start ? gap_end - gap_start : 0, fat_sectors);
		return 1;
	}
	/* Sectors 1..core end must be free, or hold an earlier GRUB core. */
	old = malloc(core_sectors * SECTOR);
	if (!old || pread(fd, old, core_sectors * SECTOR, SECTOR) != (ssize_t)(core_sectors * SECTOR)) {
		perror(argv[1]);
		return 1;
	}
	/* A GRUB core starts with diskboot.img; only its blocklist (last 12
	 * bytes of the first sector) depends on where it was installed. */
	ours = !memcmp(old, core, SECTOR - 12);
	/* A disk reused from another Linux install may still carry its old
	 * GRUB core (e.g. a GPT BIOS boot partition at sector 34). DSM's MBR
	 * no longer points at it, so it may be overwritten. */
	if (!ours)
		ours = has_diskboot(old, core_sectors * SECTOR);
	if (check) {
		unsigned char want[440];
		int same_image;

		memcpy(want, boot, 440);
		*(uint64_t *)(want + KERNEL_SECTOR) = 1;
		if (refresh && table[3].size == fat_sectors && !memcmp(mbr, want, 440) &&
		    !memcmp(old, core, core_sectors * SECTOR)) {
			same_image = image_matches(fd, fat, fat_len, (off_t)gap_start * SECTOR);
			if (same_image < 0) {
				fprintf(stderr, "hddboot: %s: cannot read boot image: %s\n",
					argv[1], strerror(errno));
				return 1;
			}
			if (same_image)
				return 0;
		}
		printf("hddboot: %s needs its boot partition restored\n", argv[1]);
		return 3;
	}
	if (!zero(old, core_sectors * SECTOR) && !refresh && !ours) {
		fprintf(stderr, "hddboot: %s: sectors 1-%zu are not empty\n", argv[1], core_sectors);
		return 1;
	}

	pwrite_all(fd, fat, fat_len, (off_t)gap_start * SECTOR, "boot partition");
	pwrite_all(fd, core, core_sectors * SECTOR, SECTOR, "GRUB core");

	memcpy(mbr, boot, 440);					/* code area only */
	*(uint64_t *)(mbr + KERNEL_SECTOR) = 1;			/* core.img at sector 1 */
	memset(&table[3], 0, sizeof(table[3]));
	table[3].type = 0xef;
	table[3].chs1[0] = table[3].chs1[1] = table[3].chs1[2] = 0xff;
	table[3].chs2[0] = table[3].chs2[1] = table[3].chs2[2] = 0xff;
	table[3].start = gap_start;
	table[3].size = fat_sectors;
	memcpy(mbr + PART_TABLE, table, sizeof(table));
	pwrite_all(fd, mbr, SECTOR, 0, "MBR");
	fsync(fd);
	ioctl(fd, BLKRRPART);	/* best effort; the kernel may keep the old table until reboot */
	close(fd);
	printf("hddboot: %s: boot partition %u+%u sectors, GRUB core %zu sectors\n",
	       argv[1], gap_start, fat_sectors, core_sectors);
	return 0;
}
