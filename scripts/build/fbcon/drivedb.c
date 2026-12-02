// SPDX-License-Identifier: GPL-2.0
/*
 * drivedb DB...: add every attached SATA/SAS/NVMe drive model to Synology
 * drive-compatibility databases (*_host_v7.db) as supported and installable.
 *
 * The installer checks drives against this database before it installs, and
 * the ramdisk has no jq. Entries are appended at the end of the
 * "disk_compatbility_info" object, so they take precedence over an existing
 * entry for the same model (json-c keeps the last duplicate key). Installed
 * DSM uses syno-drive-db.sh (jq) for the same job.
 */
#include <dirent.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

#define ENTRY_OK "{\"compatibility_interval\":[{\"compatibility\":\"support\"," \
	"\"not_yet_rolling_status\":\"support\",\"fw_dsm_update_status_notify\":false," \
	"\"barebone_installable\":true,\"barebone_installable_v2\":\"auto\"," \
	"\"smart_test_ignore\":false,\"smart_attr_ignore\":false}]"

static char entries[64 * 1024];
static size_t used;
static int count;

static void trim(char *s)
{
	size_t n = strlen(s);
	char *p = s;

	while (n && (s[n - 1] == ' ' || s[n - 1] == '\n' || s[n - 1] == '\t'))
		s[--n] = 0;
	while (*p == ' ' || *p == '\t')
		p++;
	memmove(s, p, strlen(p) + 1);
}

static int read_line(const char *path, char *buf, size_t size)
{
	FILE *f = fopen(path, "r");

	buf[0] = 0;
	if (!f)
		return -1;
	if (!fgets(buf, size, f))
		buf[0] = 0;
	fclose(f);
	trim(buf);
	return buf[0] ? 0 : -1;
}

/* JSON string body; drive models/firmware are printable ASCII. */
static void json_escape(const char *in, char *out, size_t size)
{
	size_t o = 0;

	for (; *in && o + 3 < size; in++) {
		if (*in == '"' || *in == '\\')
			out[o++] = '\\';
		if ((unsigned char)*in >= 0x20)
			out[o++] = *in;
	}
	out[o] = 0;
}

static void collect(void)
{
	DIR *d = opendir("/sys/block");
	struct dirent *e;

	if (!d)
		return;
	while ((e = readdir(d))) {
		char path[512], model[128], fw[64], size[32], m[256], f[128];
		unsigned long long gb;

		if (strncmp(e->d_name, "sata", 4) && strncmp(e->d_name, "sas", 3) &&
		    strncmp(e->d_name, "nvme", 4) && strncmp(e->d_name, "sd", 2))
			continue;
		snprintf(path, sizeof(path), "/sys/block/%s/device/model", e->d_name);
		if (read_line(path, model, sizeof(model)))
			continue;
		snprintf(path, sizeof(path), "/sys/block/%s/device/rev", e->d_name);
		if (read_line(path, fw, sizeof(fw))) {
			snprintf(path, sizeof(path), "/sys/block/%s/device/firmware_rev", e->d_name);
			read_line(path, fw, sizeof(fw));
		}
		snprintf(path, sizeof(path), "/sys/block/%s/size", e->d_name);
		if (read_line(path, size, sizeof(size)))
			continue;
		gb = strtoull(size, NULL, 10) * 512 / 1000000000ULL;
		if (!gb)	/* empty slot or media-less device */
			continue;
		json_escape(model, m, sizeof(m));
		json_escape(fw, f, sizeof(f));
		used += snprintf(entries + used, sizeof(entries) - used,
				 ",\"%s\":{\"default\":{\"size_gb\":%llu,%s}", m, gb, ENTRY_OK + 1);
		if (f[0])
			used += snprintf(entries + used, sizeof(entries) - used,
					 ",\"%s\":%s}", f, ENTRY_OK);
		used += snprintf(entries + used, sizeof(entries) - used, "}");
		if (used >= sizeof(entries)) {
			fprintf(stderr, "drivedb: too many drives\n");
			exit(1);
		}
		printf("drivedb: %s %s %lluGB -> supported\n", model, fw[0] ? fw : "?", gb);
		count++;
	}
	closedir(d);
}

/* Offset of the '}' closing the object that starts at text[open]. */
static long matching_brace(const char *text, long len, long open)
{
	int depth = 0, in_string = 0;
	long i;

	for (i = open; i < len; i++) {
		char c = text[i];

		if (in_string) {
			if (c == '\\')
				i++;
			else if (c == '"')
				in_string = 0;
		} else if (c == '"') {
			in_string = 1;
		} else if (c == '{') {
			depth++;
		} else if (c == '}' && --depth == 0) {
			return i;
		}
	}
	return -1;
}

static int patch(const char *file)
{
	static const char key[] = "\"disk_compatbility_info\"";
	char tmp[512], *text, *k;
	long len, open, close, i;
	int empty = 1;
	FILE *fp = fopen(file, "rb");

	if (!fp || fseek(fp, 0, SEEK_END) || (len = ftell(fp)) <= 0 || fseek(fp, 0, SEEK_SET) ||
	    !(text = malloc(len + 1)) || fread(text, 1, len, fp) != (size_t)len) {
		perror(file);
		return 1;
	}
	fclose(fp);
	text[len] = 0;
	k = strstr(text, key);
	if (!k || !(k = strchr(k + sizeof(key) - 1, '{'))) {
		fprintf(stderr, "drivedb: %s: no disk_compatbility_info object\n", file);
		return 1;
	}
	open = k - text;
	close = matching_brace(text, len, open);
	if (close < 0) {
		fprintf(stderr, "drivedb: %s: unbalanced JSON\n", file);
		return 1;
	}
	for (i = open + 1; i < close; i++)
		if (text[i] != ' ' && text[i] != '\n' && text[i] != '\t' && text[i] != '\r')
			empty = 0;
	snprintf(tmp, sizeof(tmp), "%s.drivedb", file);
	fp = fopen(tmp, "wb");
	if (!fp || fwrite(text, 1, close, fp) != (size_t)close ||
	    fputs(entries + (empty ? 1 : 0), fp) < 0 ||
	    fwrite(text + close, 1, len - close, fp) != (size_t)(len - close) ||
	    fclose(fp) || rename(tmp, file)) {
		perror(tmp);
		return 1;
	}
	return 0;
}

int main(int argc, char **argv)
{
	int i, rc = 0;

	if (argc < 2) {
		fprintf(stderr, "usage: %s DB...\n", argv[0]);
		return 2;
	}
	collect();
	if (!count) {
		printf("drivedb: no drives found\n");
		return 0;
	}
	for (i = 1; i < argc; i++)
		rc |= patch(argv[i]);
	return rc;
}
