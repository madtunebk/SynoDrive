// SPDX-License-Identifier: GPL-2.0
/*
 * dtbmap [--nvme] DTB: map the model's internal drive slots to the SATA ports
 * that exist on this machine, so DSM detects drives on any PC.
 *
 * --nvme also adds an nvme_slot@N node (pcie_root, port_type "ssdcache", as on
 * Synology models with M.2 slots) for every NVMe controller. Only for the
 * NVMe-system mode (jim3ma / RR nvmesystem): DSM then sees NVMe drives, and
 * with support_ssd_cache="no" plus two binary patches it installs on them.
 *
 * Every AHCI/SATA controller is found in sysfs (PCI class 0x0106xx), sorted by
 * PCI address; its ports (ataN, in order) fill internal_slot@1, @2, ... The
 * slot's ahci/pcie_root becomes Synology's PCI path notation (root device,
 * then ",dev.fn" for each hop behind bridges, e.g. "0000:00:08.1,00.0") and
 * ahci/ata_port the port index on that controller. Slots without a port keep
 * their original values. Runs in the installer ramdisk before synobios loads;
 * the BusyBox there cannot edit a DTB.
 */
#include <dirent.h>
#include <glob.h>
#include <limits.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

#define FDT_BEGIN_NODE 1
#define FDT_END_NODE 2
#define FDT_PROP 3
#define FDT_NOP 4
#define FDT_END 9
#define MAX_PORTS 64
#define MAX_DEPTH 32

struct port {
	char root[128];
	unsigned int index;
	int has_disk;
};

static struct port ports[MAX_PORTS];
static int nports;
static char nvme_roots[MAX_PORTS][128];
static int nnvme;

static int port_has_disk(const char *pci_dev, const char *ata_name)
{
	char pattern[PATH_MAX];
	glob_t g;
	int found = 0;

	snprintf(pattern, sizeof(pattern), "/sys/bus/pci/devices/%s/%s/host*/target*", pci_dev, ata_name);
	if (glob(pattern, 0, NULL, &g) == 0) {
		if (g.gl_pathc > 0)
			found = 1;
		globfree(&g);
	}
	return found;
}

static int compare_ports(const void *a, const void *b)
{
	const struct port *pa = a;
	const struct port *pb = b;

	/* Connected disks come first so they are assigned to slot 1, slot 2... */
	if (pa->has_disk != pb->has_disk)
		return pb->has_disk - pa->has_disk;
	int c = strcmp(pa->root, pb->root);
	if (c)
		return c;
	return (pa->index > pb->index) - (pa->index < pb->index);
}

static uint32_t be32(const unsigned char *p)
{
	return (uint32_t)p[0] << 24 | p[1] << 16 | p[2] << 8 | p[3];
}

static void put32(unsigned char *p, uint32_t v)
{
	p[0] = v >> 24; p[1] = v >> 16; p[2] = v >> 8; p[3] = v;
}

static int by_name(const struct dirent **a, const struct dirent **b)
{
	return strcmp((*a)->d_name, (*b)->d_name);
}

static int ata_number(const char *name)
{
	return strncmp(name, "ata", 3) ? -1 : atoi(name + 3);
}

static int ata_only(const struct dirent *d)
{
	const char *n = d->d_name;

	if (strncmp(n, "ata", 3) || !n[3])
		return 0;
	for (n += 3; *n; n++)
		if (*n < '0' || *n > '9')
			return 0;
	return 1;
}

static int by_ata(const struct dirent **a, const struct dirent **b)
{
	return ata_number((*a)->d_name) - ata_number((*b)->d_name);
}

/* "/sys/devices/pci0000:00/0000:00:08.1/0000:05:00.0" -> "0000:00:08.1,00.0" */
static int synology_path(const char *real, char *out, size_t size)
{
	const char *p = strstr(real, "/pci");
	size_t used = 0;
	int first = 1;

	if (!p)
		return -1;
	p = strchr(p + 1, '/');
	while (p && *p == '/') {
		const char *seg = p + 1, *end = strchr(seg, '/');
		size_t len = end ? (size_t)(end - seg) : strlen(seg);

		/* PCI devices look like dddd:bb:dd.f (12 characters). */
		if (len != 12 || seg[4] != ':' || seg[7] != ':' || seg[10] != '.')
			break;
		if (first) {
			used += snprintf(out + used, size - used, "%.*s", 12, seg);
		} else {
			used += snprintf(out + used, size - used, ",%.4s", seg + 8);
		}
		if (used >= size)
			return -1;
		first = 0;
		p = end;
	}
	return first ? -1 : 0;
}


/* internal_slot@1's own ata_port gives the model's numbering base:
 * DS923+ starts at 0 (the property is empty), DS920+ starts at 1.
 * Writing 0-based ports into a 1-based DTB makes every synodiskport
 * lookup miss by one, so every disk comes back UNKNOWN. */
static unsigned port_base;

static void discover(void)
{
	struct dirent **pci;
	int n, i;

	n = scandir("/sys/bus/pci/devices", &pci, NULL, by_name);
	for (i = 0; i < n; i++) {
		char path[PATH_MAX], real[PATH_MAX], root[128], buf[32];
		struct dirent **ata;
		FILE *f;
		int m, j;

		snprintf(path, sizeof(path), "/sys/bus/pci/devices/%s/class", pci[i]->d_name);
		f = fopen(path, "r");
		if (!f)
			continue;
		if (!fgets(buf, sizeof(buf), f) ||
		    (strncmp(buf, "0x0106", 6) && strncmp(buf, "0x0108", 6))) {
			fclose(f);
			continue;
		}
		fclose(f);
		snprintf(path, sizeof(path), "/sys/bus/pci/devices/%s", pci[i]->d_name);
		if (!realpath(path, real) || synology_path(real, root, sizeof(root)))
			continue;
		if (!strncmp(buf, "0x0108", 6)) {
			/* NVMe: nvme_slot notation has no PCI domain prefix. */
			if (nnvme < MAX_PORTS) {
				snprintf(nvme_roots[nnvme], sizeof(nvme_roots[0]), "%s",
					 strncmp(root, "0000:", 5) ? root : root + 5);
				nnvme++;
			}
			continue;
		}
		m = scandir(path, &ata, ata_only, by_ata);
		for (j = 0; j < m; j++) {
			if (nports < MAX_PORTS) {
				int num = ata_number(ata[j]->d_name);
				snprintf(ports[nports].root, sizeof(ports[nports].root), "%s", root);
				ports[nports].index = (num > 0) ? (unsigned int)(num - 1) : (unsigned int)j;
				ports[nports].has_disk = port_has_disk(pci[i]->d_name, ata[j]->d_name);
				nports++;
			}
			free(ata[j]);
		}
		if (m > 0)
			free(ata);
	}
	for (i = 0; i < n; i++)
		free(pci[i]);
	if (n > 0)
		free(pci);
	qsort(ports, nports, sizeof(ports[0]), compare_ports);
}

/* Offset of NAME in the strings block, or -1. */
static long find_string(const unsigned char *dtb, uint32_t off, uint32_t len, const char *name)
{
	uint32_t i = 0;

	while (i < len) {
		const char *s = (const char *)dtb + off + i;

		if (!strcmp(s, name))
			return i;
		i += strlen(s) + 1;
	}
	return -1;
}

/* Append a property to the output struct block. */
static size_t put_prop(unsigned char *out, size_t at, uint32_t nameoff,
		       const void *value, uint32_t len)
{
	put32(out + at, FDT_PROP);
	put32(out + at + 4, len);
	put32(out + at + 8, nameoff);
	memcpy(out + at + 12, value, len);
	at += 12 + len;
	while (at % 4)
		out[at++] = 0;
	return at;
}

/* Slot number for ".../internal_slot@N/ahci", else 0. */
static int ahci_slot(char path[][64], int depth)
{
	if (depth != 3 || strcmp(path[2], "ahci") ||
	    strncmp(path[1], "internal_slot@", 14))
		return 0;
	return atoi(path[1] + 14);
}

static int is_internal_slot(char path[][64], int depth)
{
	return (depth >= 2 && !strncmp(path[1], "internal_slot@", 14));
}

int main(int argc, char **argv)
{
	unsigned char *dtb, *out;
	uint32_t off_struct, off_strings, size_struct, pos, end;
	char path[MAX_DEPTH][64];
	size_t outlen = 0, cap;
	int depth = 0, changed = 0, want_nvme = 0, added = 0, i;
	int pci_domain_style = -1;
	const char *force_root = NULL;
	long size, pcie_root_off = -1, port_type_off = -1;
	FILE *f;

	while (argc >= 3 && argv[1][0] == '-') {
		if (!strcmp(argv[1], "--nvme")) {
			want_nvme = 1;
		} else if (!strncmp(argv[1], "--root=", 7)) {
			/* Testing aid: force every mapped slot's pcie_root to this
			 * string instead of the path derived from sysfs. */
			force_root = argv[1] + 7;
		} else {
			break;
		}
		argv++;
		argc--;
	}
	if (argc != 2) {
		fprintf(stderr, "usage: %s [--nvme] [--root=PATH] model.dtb\n", argv[0]);
		return 2;
	}
	discover();
	/* Read internal_slot@1's ata_port from the untouched DTB first. */
	{
		FILE *pf = fopen(argv[1], "rb");
		if (pf) {
			long psz;
			unsigned char *pd;
			if (!fseek(pf, 0, SEEK_END) && (psz = ftell(pf)) > 40 && !fseek(pf, 0, SEEK_SET)
			    && (pd = malloc(psz)) != NULL) {
				if (fread(pd, 1, psz, pf) == (size_t)psz) {
					uint32_t so = be32(pd + 8), tro = be32(pd + 12);
					uint32_t sz = be32(pd + 36), q = so, d2 = 0, slot1 = 0;
					char pp[MAX_DEPTH][64];
					while (q < so + sz && q + 4 <= (uint32_t)psz) {
						uint32_t t = be32(pd + q); q += 4;
						if (t == FDT_BEGIN_NODE) {
							const char *nm = (const char *)pd + q;
							if (d2 < MAX_DEPTH)
								snprintf(pp[d2], 64, "%s", nm);
							d2++;
							q += (strlen(nm) + 4) & ~3u;
						} else if (t == FDT_END_NODE) {
							if (d2) d2--;
						} else if (t == FDT_PROP) {
							uint32_t l2 = be32(pd + q), n2 = be32(pd + q + 4);
							const char *pn2 = (const char *)pd + tro + n2;
							if (d2 >= 2 && !strcmp(pp[1], "internal_slot@1")
							    && !strcmp(pn2, "ata_port")) {
								slot1 = l2 >= 4 ? be32(pd + q + 8) : 0;
								port_base = slot1;
								break;
							}
							q = (q + 8 + l2 + 3) & ~3u;
						} else if (t == FDT_END) break;
					}
				}
				free(pd);
			}
			fclose(pf);
		}
		for (i = 0; i < nports; i++)
			ports[i].index += port_base;
	}
	if (force_root)
		for (i = 0; i < nports; i++)
			snprintf(ports[i].root, sizeof(ports[i].root), "%s", force_root);
	if (!want_nvme)
		nnvme = 0;
	for (i = 0; i < nnvme; i++)
		printf("dtbmap: nvme_slot@%d -> %s\n", i + 1, nvme_roots[i]);
	if (!nports && !nnvme) {
		printf("dtbmap: no SATA ports found; %s unchanged\n", argv[1]);
		return 0;
	}
	f = fopen(argv[1], "rb");
	if (!f || fseek(f, 0, SEEK_END) || (size = ftell(f)) < 40 || fseek(f, 0, SEEK_SET))
		goto io_error;
	dtb = malloc(size);
	if (!dtb || fread(dtb, 1, size, f) != (size_t)size)
		goto io_error;
	fclose(f);
	if (be32(dtb) != 0xd00dfeed) {
		fprintf(stderr, "dtbmap: %s is not a DTB\n", argv[1]);
		return 1;
	}
	off_struct = be32(dtb + 8);
	off_strings = be32(dtb + 12);
	size_struct = be32(dtb + 36);
	end = off_struct + size_struct;
	if (end > (uint32_t)size || off_strings > (uint32_t)size) {
		fprintf(stderr, "dtbmap: corrupt header\n");
		return 1;
	}
	if (nnvme) {
		pcie_root_off = find_string(dtb, off_strings, be32(dtb + 32), "pcie_root");
		port_type_off = find_string(dtb, off_strings, be32(dtb + 32), "port_type");
		if (pcie_root_off < 0 || port_type_off < 0) {
			fprintf(stderr, "dtbmap: DTB lacks pcie_root/port_type names; NVMe not mapped\n");
			nnvme = 0;
		}
	}
	cap = size_struct + 64 * (size_t)nports + 256 * (size_t)nnvme;
	out = malloc(cap);
	if (!out)
		goto io_error;

	for (pos = off_struct; pos < end;) {
		uint32_t start = pos, token = be32(dtb + pos);

		pos += 4;
		if (token == FDT_BEGIN_NODE) {
			const char *name = (const char *)dtb + pos;

			if (depth >= MAX_DEPTH)
				goto corrupt;
			snprintf(path[depth++], 64, "%s", name);
			pos = (pos + strlen(name) + 1 + 3) & ~3u;
		} else if (token == FDT_END_NODE) {
			if (!depth--)
				goto corrupt;
			if (depth == 0 && nnvme && !added) {
				/* End of the root node: add the NVMe slots before it. */
				for (i = 0; i < nnvme; i++) {
					char name[32];
					size_t len = (size_t)snprintf(name, sizeof(name), "nvme_slot@%d", i + 1) + 1;

					put32(out + outlen, FDT_BEGIN_NODE);
					memcpy(out + outlen + 4, name, len);
					outlen += 4 + len;
					while (outlen % 4)
						out[outlen++] = 0;
					outlen = put_prop(out, outlen, pcie_root_off, nvme_roots[i],
							  strlen(nvme_roots[i]) + 1);
					outlen = put_prop(out, outlen, port_type_off, "ssdcache", 9);
					put32(out + outlen, FDT_END_NODE);
					outlen += 4;
				}
				added = nnvme;
				changed++;
			}
		} else if (token == FDT_PROP) {
			uint32_t len = be32(dtb + pos), nameoff = be32(dtb + pos + 4);
			const char *pname = (const char *)dtb + off_strings + nameoff;
			int slot = ahci_slot(path, depth);

			if (slot > 0 && !strcmp(pname, "pcie_root") && pci_domain_style < 0) {
				const char *original = (const char *)dtb + pos + 8;

				/* RS6426 uses "0000:00:12.0"; DS923 uses "00:12.0". */
				pci_domain_style = len > 5 && original[4] == ':';
				if (!pci_domain_style && !force_root) {
					for (i = 0; i < nports; i++) {
						if (ports[i].root[4] == ':')
							memmove(ports[i].root, ports[i].root + 5,
								strlen(ports[i].root + 5) + 1);
						}
				}
				for (i = 0; i < nports; i++)
					printf("dtbmap: slot %d -> %s port %u\n",
					       i + 1, ports[i].root, ports[i].index);
			}
			pos = (pos + 8 + len + 3) & ~3u;
			if (is_internal_slot(path, depth) &&
			    (!strcmp(pname, "detect_pin_gpio") || !strcmp(pname, "power_pin_gpio"))) {
				changed++;
				continue;
			}
			if (slot > 0 && slot <= nports &&
			    (!strcmp(pname, "pcie_root") || !strcmp(pname, "ata_port"))) {
				unsigned char value[128];
				uint32_t vlen;

				if (!strcmp(pname, "pcie_root")) {
					vlen = strlen(ports[slot - 1].root) + 1;
					memcpy(value, ports[slot - 1].root, vlen);
				} else {
					vlen = 4;
					put32(value, ports[slot - 1].index);
				}
				put32(out + outlen, FDT_PROP);
				put32(out + outlen + 4, vlen);
				put32(out + outlen + 8, nameoff);
				memcpy(out + outlen + 12, value, vlen);
				outlen += 12 + vlen;
				while (outlen % 4)
					out[outlen++] = 0;
				changed++;
				continue;
			}
		} else if (token == FDT_END) {
			pos = end;
		} else if (token != FDT_NOP) {
			goto corrupt;
		}
		if (outlen + (pos - start) > cap)
			goto corrupt;
		memcpy(out + outlen, dtb + start, pos - start);
		outlen += pos - start;
	}
	if (!changed) {
		printf("dtbmap: no internal_slot ahci entries; %s unchanged\n", argv[1]);
		return 0;
	}

	{
		/* Reassemble: header + reserve map, new struct block, rest. */
		long delta = (long)outlen - size_struct;
		unsigned char *result = malloc(size + delta + 4);
		char tmp[PATH_MAX];
		uint32_t field;
		int i;

		if (!result)
			goto io_error;
		memcpy(result, dtb, off_struct);
		memcpy(result + off_struct, out, outlen);
		memcpy(result + off_struct + outlen, dtb + end, size - end);
		put32(result + 4, size + delta);
		put32(result + 36, outlen);
		for (i = 3; i <= 4; i++) {	/* off_dt_strings, off_mem_rsvmap */
			field = be32(dtb + 4 * (i - 1) + 4);
			if (field >= end)
				put32(result + 4 * (i - 1) + 4, field + delta);
		}
		snprintf(tmp, sizeof(tmp), "%s.dtbmap", argv[1]);
		f = fopen(tmp, "wb");
		if (!f || fwrite(result, 1, size + delta, f) != (size_t)(size + delta) || fclose(f) ||
		    rename(tmp, argv[1]))
			goto io_error;
	}
	printf("dtbmap: %d SATA port(s) and %d NVMe slot(s) mapped into %s\n", nports, added, argv[1]);
	return 0;

corrupt:
	fprintf(stderr, "dtbmap: unexpected DTB structure; %s unchanged\n", argv[1]);
	return 1;
io_error:
	perror(argv[1]);
	return 1;
}
