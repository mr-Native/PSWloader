/* SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0 */
#ifndef PS5_HANDOFF_H
#define PS5_HANDOFF_H
#include <stddef.h>
#include <stdint.h>

#define PS5_HOB_BASE UINT64_C(0x40000000)
#define PS5_IMAGE_BASE UINT64_C(0x41000000)
#define PS5_WORK_TOP UINT64_C(0x44000000)
#define PS5_DXE_TOP UINT64_C(0x48000000)
#define PS5_HOB_CAPACITY 32768
#define PS5_TMR_MAX 64
#define PS5_TMR_CELL_ADDR UINT64_C(0x111000900)
#define PS5_TMR_CELL_MAGIC UINT64_C(0x31524D5435535050) /* "PPS5TMR1" */

struct ps5_tmr_range {
    uint64_t start;
    uint64_t end;
};

struct ps5_tmr_plan {
    uint32_t valid;            /* 1 = validated HPSM found & reclaim allowed */
    uint32_t layout;           /* 0 = unknown, 1 = base/slim, 2 = pro */
    uint32_t status;           /* 0 = ok, nonzero = fallback reason code */
    uint32_t count;            /* active TMR entries in ranges[] */
    uint64_t table_pa;         /* physical address of HPSM table (or 0) */
    uint64_t release_lo;       /* first release window (exclusive of tail/HV) */
    uint64_t release_hi;
    uint64_t release2_lo;      /* second release window (Pro DDR5 upper half) */
    uint64_t release2_hi;
    uint64_t reclaimed_bytes;  /* candidate bytes released minus overlapping TMRs */
    struct ps5_tmr_range ranges[PS5_TMR_MAX];
};

typedef int (*ps5_phys_read_fn)(uint64_t pa, uint8_t *out, size_t len, void *ctx);

/* Discover and validate GameOS's SceSblHvShm ("HPSM") TMR table from reserved HV RAM.
 * Pure with respect to protection registers (read-only). On any error or unknown layout,
 * returns valid=0 with a diagnostic status code so handoff keeps the conservative map. */
int ps5_tmr_discover(const uint8_t *boot_params, size_t boot_size,
                     ps5_phys_read_fn read_phys, void *ctx,
                     struct ps5_tmr_plan *plan);

struct ps5_handoff_result {
    uint64_t entry;
    uint64_t image_bytes;
    uint64_t hob_bytes;
    uint32_t resource_count;
    uint32_t fv_count;
};

/* Pure preparation: no MMIO, MSRs, allocation, copy to physical RAM or jump.
 * Caller must place generated HOBs at PS5_HOB_BASE and container+4096 at
 * PS5_IMAGE_BASE, then establish paging/CPU state before calling entry (MS ABI).
 * ACPI contents and PCI/graphics HOBs still require platform integration.
 */
int ps5_prepare_handoff(const uint8_t *boot_params, size_t boot_size,
                        const uint8_t *container, size_t container_size,
                        uint8_t *hobs, size_t capacity, unsigned physical_bits,
                        struct ps5_handoff_result *result);

int ps5_prepare_handoff_tmr(const uint8_t *boot_params, size_t boot_size,
                            const uint8_t *container, size_t container_size,
                            uint8_t *hobs, size_t capacity, unsigned physical_bits,
                            const struct ps5_tmr_plan *tmr_plan,
                            struct ps5_handoff_result *result);
#endif
