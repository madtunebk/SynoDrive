// SPDX-License-Identifier: GPL-2.0
/*
 * Module glue for efifb.c, which upstream is built-in only. The DSM kernel
 * does not export these three helpers to modules; provide safe fallbacks.
 */
#include <linux/module.h>
#include <linux/efi.h>
#include <linux/screen_info.h>

/* No memory-map entry: efifb falls back to its default write-combined map. */
int efi_mem_desc_lookup(u64 phys_addr, efi_memory_desc_t *out_md)
{
	return -ENOENT;
}

/* No DRM in this kernel; assume normally mounted panels. */
int drm_get_panel_orientation_quirk(int width, int height)
{
	return -ENODEV;
}

/* Apple-only efifb= presets; the firmware already filled in screen_info. */
void efifb_setup_from_dmi(struct screen_info *si, const char *opt)
{
}

MODULE_LICENSE("GPL");
MODULE_DESCRIPTION("EFI framebuffer driver (module build)");
