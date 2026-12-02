/* SPDX-License-Identifier: GPL-2.0 */
/* asm/tlbflush.h hides this prototype from modules; efifb only reaches it
 * through an unused static inline in asm/tlb.h, so declaring it is enough. */
#include <linux/types.h>
struct mm_struct;
void flush_tlb_mm_range(struct mm_struct *mm, unsigned long start,
			unsigned long end, unsigned int stride_shift,
			bool freed_tables);
