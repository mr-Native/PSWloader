/* SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
 * Linux-loader transport -> PI HOB preparation, with no Linux OS execution.
 * Fixed placement is accepted only when the actual boot map covers the full
 * producer + DXE workspace with RAM and no overlapping firmware reservation.
 */
#include "handoff.h"

struct region { uint64_t start, end; uint32_t type; };
struct writer { uint8_t *bytes; size_t used, capacity; };

static uint16_t u16(const uint8_t *p) { return (uint16_t)(p[0] | p[1] << 8); }
static uint32_t u32(const uint8_t *p) {
    return (uint32_t)u16(p) | (uint32_t)u16(p + 2) << 16;
}
static uint64_t u64(const uint8_t *p) { return (uint64_t)u32(p) | (uint64_t)u32(p + 4) << 32; }
static void w16(uint8_t *p, uint16_t v) { p[0] = (uint8_t)v; p[1] = (uint8_t)(v >> 8); }
static void w32(uint8_t *p, uint32_t v) { w16(p, (uint16_t)v); w16(p + 2, (uint16_t)(v >> 16)); }
static void w64(uint8_t *p, uint64_t v) { w32(p, (uint32_t)v); w32(p + 4, (uint32_t)(v >> 32)); }
static void copy(uint8_t *to, const uint8_t *from, size_t n) { while (n--) *to++ = *from++; }
static int equal(const uint8_t *a, const uint8_t *b, size_t n) {
    while (n--) if (*a++ != *b++) return 0;
    return 1;
}
static uint32_t crc32(const uint8_t *p, size_t n) {
    uint32_t crc = UINT32_MAX;
    while (n--) {
        crc ^= *p++;
        for (unsigned k = 0; k < 8; k++) crc = (crc >> 1) ^ (UINT32_C(0xedb88320) & (0U - (crc & 1U)));
    }
    return ~crc;
}
static uint8_t *hob(struct writer *w, uint16_t type, size_t bytes) {
    bytes = (bytes + 7U) & ~(size_t)7;
    if (bytes > UINT16_MAX || bytes > w->capacity - w->used) return 0;
    uint8_t *p = w->bytes + w->used;
    for (size_t i = 0; i < bytes; i++) p[i] = 0;
    w16(p, type); w16(p + 2, (uint16_t)bytes);
    w->used += bytes;
    return p;
}
static int allocation(struct writer *w, uint64_t start, uint64_t end, uint32_t type) {
    if (start >= end || (start & 4095) || (end & 4095)) return -1;
    uint8_t *p = hob(w, 2, 48);
    if (!p) return -1;
    w64(p + 24, start); w64(p + 32, end - start); w32(p + 40, type);
    return 0;
}
static unsigned priority(uint32_t type) {
    // A reservation/TMR always wins over usable RAM. Unknown E820 types are
    // conservatively reserved; they must never silently become usable RAM.
    if (type == 1) return 1;
    if (type == 3) return 2;
    if (type == 4) return 3;
    return 4;
}

static int ranges_overlap(uint64_t a, uint64_t b, uint64_t c, uint64_t d) {
    return a < d && c < b;
}

static int e820_mapped_all(const struct region *in, unsigned n, uint64_t lo, uint64_t hi, uint32_t type) {
    if (lo >= hi) return 0;
    uint64_t cur = lo;
    for (;;) {
        uint64_t best_end = cur;
        for (unsigned i = 0; i < n; i++) {
            if (in[i].type == type && in[i].start <= cur && in[i].end > best_end)
                best_end = in[i].end;
        }
        if (best_end <= cur) return 0;
        if (best_end >= hi) return 1;
        cur = best_end;
    }
}

static int e820_mapped_any(const struct region *in, unsigned n, uint64_t lo, uint64_t hi) {
    for (unsigned i = 0; i < n; i++) {
        if (ranges_overlap(in[i].start, in[i].end, lo, hi)) return 1;
    }
    return 0;
}

static int tmr_has_anchor(const struct ps5_tmr_plan *p, uint64_t start, uint64_t size) {
    for (uint32_t i = 0; i < p->count; i++) {
        if (p->ranges[i].start == start && p->ranges[i].end == start + size) return 1;
    }
    return 0;
}

static int tmr_is_moving(uint64_t addr, uint64_t end, int pro) {
    if (pro)
        return ranges_overlap(addr, end, UINT64_C(0x880000000), UINT64_C(0x900000000))
               && !ranges_overlap(addr, end, UINT64_C(0x8e0000000), UINT64_C(0x8e2000000));
    return ranges_overlap(addr, end, UINT64_C(0x00100000), UINT64_C(0x40000000));
}

static int tmr_decode_page(const uint8_t *page, int pro, struct ps5_tmr_plan *plan, uint32_t *err_out) {
    if (u32(page) != UINT32_C(0x4d535048)) return 0; /* "HPSM" */
    if (u32(page + 4) != 0) { *err_out = 2; return 0; }
    uint32_t cnt = 0;
    for (uint32_t i = 0; i < PS5_TMR_MAX; i++) {
        const uint8_t *s = page + 0x288 + (size_t)i * 24;
        if (!(u64(s) & 1ULL)) continue;
        uint64_t addr = u64(s + 8);
        uint64_t size = u64(s + 16);
        if (!size || ((addr | size) & 0xFFFFULL) || addr >= UINT64_C(0x1000000000)
                || size > UINT64_C(0x1000000000) - addr) {
            *err_out = 3;
            return 0;
        }
        plan->ranges[cnt].start = addr;
        plan->ranges[cnt].end = addr + size;
        cnt++;
    }
    plan->count = cnt;
    if (cnt < 4) { *err_out = 4; return 0; }
    uint64_t hv_anchor = pro ? UINT64_C(0x8e0800000) : UINT64_C(0x62800000);
    if (!tmr_has_anchor(plan, UINT64_C(0x60800000), UINT64_C(0x400000))
            || !tmr_has_anchor(plan, UINT64_C(0x64000000), UINT64_C(0x800000))
            || !tmr_has_anchor(plan, hv_anchor, UINT64_C(0x1800000))) {
        *err_out = 5;
        return 0;
    }
    return 1;
}

int ps5_tmr_discover(const uint8_t *bp, size_t bp_size,
                     ps5_phys_read_fn read_phys, void *ctx,
                     struct ps5_tmr_plan *plan) {
    if (!plan) return -1;
    for (size_t i = 0; i < sizeof(*plan); i++) ((uint8_t *)plan)[i] = 0;
    if (!bp || bp_size < 4096 || !read_phys) { plan->status = 1; return 0; }
    unsigned entries = bp[0x1e8];
    if (!entries || entries > 128) { plan->status = 1; return 0; }
    struct region raw[128];
    for (unsigned i = 0; i < entries; i++) {
        const uint8_t *e = bp + 0x2d0 + i * 20;
        uint64_t start = u64(e), size = u64(e + 8);
        if (!size || start + size < start) { plan->status = 1; return 0; }
        raw[i] = (struct region){start, start + size, u32(e + 16)};
    }
    int pro = 0;
    if (e820_mapped_all(raw, entries, UINT64_C(0x62800000), UINT64_C(0x64000000), 1)
            && e820_mapped_all(raw, entries, UINT64_C(0x8e0000000), UINT64_C(0x8e2000000), 2)) {
        plan->layout = 2; pro = 1;
    } else if (e820_mapped_all(raw, entries, UINT64_C(0x62800000), UINT64_C(0x64000000), 2)
            && e820_mapped_all(raw, entries, UINT64_C(0x47f300000), UINT64_C(0x480000000), 2)
            && !e820_mapped_any(raw, entries, UINT64_C(0x880000000), UINT64_C(0x900000000))) {
        plan->layout = 1; pro = 0;
    } else {
        plan->status = 10; /* unknown layout */
        return 0;
    }

    uint64_t hv_start = pro ? UINT64_C(0x8e0000000) : UINT64_C(0x62800000);
    uint64_t hv_end   = pro ? UINT64_C(0x8e2000000) : UINT64_C(0x64000000);
    static const uint64_t base_fast[3] = {
        UINT64_C(0x62a21000), UINT64_C(0x62a22000), UINT64_C(0x62a01000)
    };
    uint8_t page[4096];
    uint32_t err = 0;
    uint64_t found_pa = 0;
    if (pro) {
        uint64_t cand = UINT64_C(0x8e0a21000);
        if (e820_mapped_all(raw, entries, cand, cand + 4096, 2)
                && read_phys(cand, page, 4096, ctx) == 0
                && tmr_decode_page(page, 1, plan, &err))
            found_pa = cand;
    } else {
        for (unsigned k = 0; k < 3; k++) {
            uint64_t cand = base_fast[k];
            if (e820_mapped_all(raw, entries, cand, cand + 4096, 2)
                    && read_phys(cand, page, 4096, ctx) == 0
                    && tmr_decode_page(page, 0, plan, &err)) {
                found_pa = cand; break;
            }
        }
    }
    if (!found_pa) {
        for (uint64_t pa = hv_start; pa < hv_end; pa += 4096) {
            if (!e820_mapped_all(raw, entries, pa, pa + 4096, 2)) continue;
            if (read_phys(pa, page, 4096, ctx) != 0) continue;
            if (tmr_decode_page(page, pro, plan, &err)) { found_pa = pa; break; }
        }
    }
    if (!found_pa) {
        plan->count = 0;
        plan->status = err ? err : 11; /* HPSM not found */
        return 0;
    }
    plan->table_pa = found_pa;

    /* Validate moving TMRs and total overlap <= 256 MiB inside the release window. */
    uint64_t w_lo = pro ? UINT64_C(0x880000000) : UINT64_C(0x01000000);
    uint64_t w_hi = pro ? UINT64_C(0x900000000) : UINT64_C(0x40000000);
    uint64_t total_ov = 0;
    unsigned moving = 0;
    for (uint32_t i = 0; i < plan->count; i++) {
        uint64_t a = plan->ranges[i].start, b = plan->ranges[i].end;
        if (tmr_is_moving(a, b, pro)) moving++;
        if (ranges_overlap(a, b, w_lo, w_hi)) {
            uint64_t x = a > w_lo ? a : w_lo;
            uint64_t y = b < w_hi ? b : w_hi;
            total_ov += y - x;
        }
        /* Refuse release if any TMR collides with bootstrap or DXE workspace. */
        if (ranges_overlap(a, b, UINT64_C(0x100000), UINT64_C(0x1000000))
                || ranges_overlap(a, b, PS5_HOB_BASE, PS5_WORK_TOP)) {
            plan->status = 14;
            return 0;
        }
    }
    if (moving < 4) { plan->status = 12; return 0; }
    if (!total_ov || total_ov > UINT64_C(256) * 1024 * 1024) { plan->status = 13; return 0; }

    /* Compute release windows matching Bazzite tmr.c (requiring wholly-reserved source ranges). */
    if (pro) {
        if (!e820_mapped_all(raw, entries, UINT64_C(0x880000000), UINT64_C(0x8e0000000), 2)
                || !e820_mapped_all(raw, entries, UINT64_C(0x8e2000000), UINT64_C(0x900000000), 2)) {
            plan->status = 15;
            return 0;
        }
        plan->release_lo  = UINT64_C(0x880000000);
        plan->release_hi  = UINT64_C(0x8e0000000);
        plan->release2_lo = UINT64_C(0x8e2000000);
        plan->release2_hi = UINT64_C(0x900000000);
    } else {
        if (!e820_mapped_all(raw, entries, UINT64_C(0x01000000), UINT64_C(0x3fffc000), 2)) {
            plan->status = 15;
            return 0;
        }
        plan->release_lo  = UINT64_C(0x01000000);
        plan->release_hi  = UINT64_C(0x3fffc000);
        plan->release2_lo = 0;
        plan->release2_hi = 0;
    }

    uint64_t rel_ov = 0;
    for (uint32_t i = 0; i < plan->count; i++) {
        uint64_t a = plan->ranges[i].start, b = plan->ranges[i].end;
        if (ranges_overlap(a, b, plan->release_lo, plan->release_hi)) {
            uint64_t x = a > plan->release_lo ? a : plan->release_lo;
            uint64_t y = b < plan->release_hi ? b : plan->release_hi;
            rel_ov += y - x;
        }
        if (plan->release2_hi > plan->release2_lo
                && ranges_overlap(a, b, plan->release2_lo, plan->release2_hi)) {
            uint64_t x = a > plan->release2_lo ? a : plan->release2_lo;
            uint64_t y = b < plan->release2_hi ? b : plan->release2_hi;
            rel_ov += y - x;
        }
    }
    uint64_t rel_span = (plan->release_hi - plan->release_lo) + (plan->release2_hi - plan->release2_lo);
    plan->reclaimed_bytes = rel_span > rel_ov ? (rel_span - rel_ov) : 0;
    plan->valid = 1;
    plan->status = 0;
    return 1;
}

static void add_input_region(struct region *input, unsigned *entries, unsigned max_entries,
                             uint64_t start, uint64_t end, uint32_t type) {
    if (start >= end || *entries >= max_entries) return;
    input[(*entries)++] = (struct region){start, end, type};
}

int ps5_prepare_handoff(const uint8_t *bp, size_t bp_size,
                        const uint8_t *image, size_t image_size,
                        uint8_t *out, size_t capacity, unsigned physical_bits,
                        struct ps5_handoff_result *result) {
    return ps5_prepare_handoff_tmr(bp, bp_size, image, image_size, out, capacity, physical_bits, 0, result);
}

int ps5_prepare_handoff_tmr(const uint8_t *bp, size_t bp_size,
                            const uint8_t *image, size_t image_size,
                            uint8_t *out, size_t capacity, unsigned physical_bits,
                            const struct ps5_tmr_plan *tmr_plan,
                            struct ps5_handoff_result *result) {
    static const uint8_t extra_guid[16] = {0xf6,0xba,0xa5,0x15,0x91,0x1c,0x7d,0x46,0x9d,0xfb,0x31,0x9d,0x17,0x8d,0x4b,0xb4};
    static const uint8_t acpi_guid[16] = {0x06,0x95,0x9a,0x9f,0x97,0x55,0x15,0x45,0xba,0xb6,0x8b,0xcd,0xe7,0x84,0xba,0x87};
    if (!bp || !image || !out || !result || bp_size < 4096 || image_size < 4096
            || capacity < 1024 || physical_bits < 36 || physical_bits > 52) return -1;
    if (!equal(image, (const uint8_t *)"PS5UPL01", 8) || u32(image + 8) != 1
            || u32(image + 12) != 4096 || u64(image + 16) != PS5_IMAGE_BASE
            || crc32(image, 4092) != u32(image + 4092)) return -2;
    uint64_t bytes = u64(image + 24), entry = u64(image + 32);
    uint32_t count = u32(image + 40);
    if (!bytes || bytes > 32 * UINT64_C(1024) * 1024 || (bytes & 4095)
            || bytes > image_size - 4096 || entry < PS5_IMAGE_BASE || entry >= PS5_IMAGE_BASE + bytes
            || !count || count > 8 || crc32(image + 4096, (size_t)bytes) != u32(image + 44)) return -3;
    uint64_t fv_starts[8], fv_ends[8];
    for (unsigned i = 0; i < count; i++) {
        const uint8_t *rec = image + 48 + i * 32;
        uint64_t base = u64(rec + 16), size = u64(rec + 24);
        if (base < PS5_IMAGE_BASE || base - PS5_IMAGE_BASE > bytes || size < 56
                || size > bytes - (base - PS5_IMAGE_BASE) || (base & 4095)
                || !rec[0] || rec[15] != 0) return -4;
        if (i == 0 && !equal(rec, (const uint8_t *)"uefi_fv\0", 8)) return -4;
        const uint8_t *fv = image + 4096 + (base - PS5_IMAGE_BASE);
        if (!equal(fv + 40, (const uint8_t *)"_FVH", 4) || u64(fv + 32) != size) return -4;
        unsigned length = u16(fv + 48), sum = 0;
        if (length < 56 || length > size || (length & 1)) return -4;
        for (unsigned k = 0; k < length; k += 2) sum += u16(fv + k);
        if (sum & 0xffff) return -4;
        fv_starts[i] = base; fv_ends[i] = base + size;
        if (entry >= base && entry < base + size) return -4;
        for (unsigned j = 0; j < i; j++) {
            if (base < fv_ends[j] && fv_starts[j] < base + size) return -4;
            if (equal(rec, image + 48 + j * 32, 16)) return -4;
        }
    }
    struct region input[208], regions[416];
    uint64_t bounds[416];
    unsigned entries = bp[0x1e8], nb = 0, nr = 0;
    if (!entries || entries > 128) return -5;
    for (unsigned i = 0; i < entries; i++) {
        const uint8_t *e = bp + 0x2d0 + i * 20;
        uint64_t start = u64(e), size = u64(e + 8);
        if (!size || start + size < start || start + size > (UINT64_C(1) << physical_bits)) return -5;
        input[i] = (struct region){start, start + size, u32(e + 16)};
    }
    int tmr_base_reclaimed = (tmr_plan && tmr_plan->valid && tmr_plan->layout == 1
                              && tmr_plan->release_lo == UINT64_C(0x01000000)
                              && tmr_plan->release_hi == UINT64_C(0x3fffc000));
    int tmr_pro_reclaimed = (tmr_plan && tmr_plan->valid && tmr_plan->layout == 2
                             && tmr_plan->release_lo == UINT64_C(0x880000000)
                             && tmr_plan->release_hi == UINT64_C(0x8e0000000)
                             && tmr_plan->release2_lo == UINT64_C(0x8e2000000)
                             && tmr_plan->release2_hi == UINT64_C(0x900000000));
    /* If TMR discovery validated the HPSM table, rewrite only the matching stock reserved
     * window to RAM first, then re-reserve every active TMR below with priority(2) winning. */
    if (tmr_base_reclaimed || tmr_pro_reclaimed) {
        uint64_t r1_lo = tmr_plan->release_lo, r1_hi = tmr_plan->release_hi;
        uint64_t r2_lo = tmr_plan->release2_lo, r2_hi = tmr_plan->release2_hi;
        unsigned orig1 = entries;
        for (unsigned i = 0; i < orig1; i++) {
            if (input[i].type != 2) continue;
            uint64_t a = input[i].start, b = input[i].end;
            if (ranges_overlap(a, b, r1_lo, r1_hi)) {
                uint64_t x = a > r1_lo ? a : r1_lo;
                uint64_t y = b < r1_hi ? b : r1_hi;
                if (a < x && b > y) {
                    input[i] = (struct region){a, x, 2};
                    add_input_region(input, &entries, 208, x, y, 1);
                    add_input_region(input, &entries, 208, y, b, 2);
                } else if (a < x) {
                    input[i] = (struct region){a, x, 2};
                    add_input_region(input, &entries, 208, x, y, 1);
                } else if (b > y) {
                    input[i] = (struct region){y, b, 2};
                    add_input_region(input, &entries, 208, x, y, 1);
                } else {
                    input[i].type = 1;
                }
            }
        }
        if (r2_hi > r2_lo) {
            unsigned orig2 = entries;
            for (unsigned i = 0; i < orig2; i++) {
                if (input[i].type != 2) continue;
                uint64_t a = input[i].start, b = input[i].end;
                if (ranges_overlap(a, b, r2_lo, r2_hi)) {
                    uint64_t x = a > r2_lo ? a : r2_lo;
                    uint64_t y = b < r2_hi ? b : r2_hi;
                    if (a < x && b > y) {
                        input[i] = (struct region){a, x, 2};
                        add_input_region(input, &entries, 208, x, y, 1);
                        add_input_region(input, &entries, 208, y, b, 2);
                    } else if (a < x) {
                        input[i] = (struct region){a, x, 2};
                        add_input_region(input, &entries, 208, x, y, 1);
                    } else if (b > y) {
                        input[i] = (struct region){y, b, 2};
                        add_input_region(input, &entries, 208, x, y, 1);
                    } else {
                        input[i].type = 1;
                    }
                }
            }
        }
    }
    // The retained PS5 loader/AP code and stacks occupy this firmware handoff
    // arena. Keep it unavailable even when the transport map labels it RAM.
    add_input_region(input, &entries, 208, UINT64_C(0x100000000), UINT64_C(0x112000000), 2);
    add_input_region(input, &entries, 208, UINT64_C(0x60000), UINT64_C(0x70000), 2);
    // r6.2.22: enforce the PS5 low-1 GiB DMA exclusion (16 MiB..1 GiB) and the
    // 8 MiB MP4 guard (0x60000000..0x60800000). On Base/Slim with a validated
    // HPSM TMR plan, only the tail (0x3fffc000..0x40000000) and every discovered
    // active TMR are reserved; otherwise keep the full conservative 16 MiB..1 GiB.
    if (tmr_base_reclaimed) {
        add_input_region(input, &entries, 208, UINT64_C(0x3fffc000), UINT64_C(0x40000000), 2);
    } else {
        add_input_region(input, &entries, 208, UINT64_C(0x1000000), UINT64_C(0x40000000), 2);
    }
    if (tmr_pro_reclaimed) {
        add_input_region(input, &entries, 208, UINT64_C(0x8e0000000), UINT64_C(0x8e2000000), 2);
    }
    if (tmr_base_reclaimed || tmr_pro_reclaimed) {
        for (uint32_t i = 0; i < tmr_plan->count && i < PS5_TMR_MAX; i++) {
            add_input_region(input, &entries, 208, tmr_plan->ranges[i].start, tmr_plan->ranges[i].end, 2);
        }
    }
    add_input_region(input, &entries, 208, UINT64_C(0x60000000), UINT64_C(0x60800000), 2);
    for (unsigned i = 0; i < entries; i++) {
        bounds[nb++] = input[i].start; bounds[nb++] = input[i].end;
    }
    for (unsigned i = 1; i < nb; i++) {
        uint64_t v = bounds[i]; unsigned j = i;
        while (j && bounds[j - 1] > v) { bounds[j] = bounds[j - 1]; j--; }
        bounds[j] = v;
    }
    for (unsigned i = 0; i + 1 < nb; i++) {
        uint64_t start = bounds[i], end = bounds[i + 1];
        unsigned rank = 0; uint32_t type = 0;
        if (start == end) continue;
        for (unsigned j = 0; j < entries; j++) {
            if (input[j].start <= start && input[j].end >= end && priority(input[j].type) > rank) {
                rank = priority(input[j].type); type = input[j].type;
            }
        }
        if (!rank) continue; // A map gap is not RAM.
        if (nr && regions[nr - 1].type == type && regions[nr - 1].end == start)
            regions[nr - 1].end = end;
        else regions[nr++] = (struct region){start, end, type};
    }
    int workspace_ram = 0;
    for (unsigned i = 0; i < nr; i++)
        if (regions[i].type == 1 && regions[i].start <= PS5_HOB_BASE && regions[i].end >= PS5_DXE_TOP) workspace_ram = 1;
    if (!workspace_ram) return -6;
    struct writer w = {out, 0, capacity};
    uint8_t *phit = hob(&w, 1, 56);
    if (!phit) return -7;
    w32(phit + 8, 9); // PI HOB version; BOOT_WITH_FULL_CONFIGURATION = 0.
    w64(phit + 16, PS5_WORK_TOP); w64(phit + 24, PS5_HOB_BASE);
    w64(phit + 32, PS5_HOB_BASE + UINT64_C(0x100000));
    for (unsigned i = 0; i < nr; i++) {
        struct region r = regions[i];
        uint8_t *p = hob(&w, 3, 48);
        if (!p) return -7;
        w32(p + 24, r.type == 1 ? 0 : 5);
        // Reserved is not untested initialized RAM. DXE PromoteMemoryResource
        // may turn PRESENT|INITIALIZED without TESTED into conventional RAM.
        // Preserve the reservation by omitting INITIALIZED, not by inventing
        // a successful memory test for firmware/MMIO/TMR/unknown ranges.
        w32(p + 28, r.type == 1 ? 0x3c07 : 0x401);
        w64(p + 32, r.start); w64(p + 40, r.end - r.start);
        if (r.type == 3 || r.type == 4) {
            // Exact ACPI/NVS ranges; reject rather than round across a TMR.
            if (allocation(&w, r.start, r.end, r.type == 3 ? 9 : 10)) return -8;
        }
    }
    // Protect producer HOBs, packed image, bootstrap and page tables from DXE.
    if (allocation(&w, PS5_HOB_BASE, PS5_WORK_TOP, 4)
            || allocation(&w, 0x100000, 0x1000000, 4)) return -7;
    uint8_t *cpu = hob(&w, 6, 16);
    if (!cpu) return -7;
    cpu[8] = (uint8_t)physical_bits; cpu[9] = 16;
    uint8_t *extra = hob(&w, 4, 24 + 8 + count * 32);
    if (!extra) return -7;
    copy(extra + 8, extra_guid, 16); extra[24] = 1;
    w16(extra + 26, (uint16_t)(8 + count * 32)); w32(extra + 28, count);
    copy(extra + 32, image + 48, count * 32);
    uint64_t rsdp = u64(bp + 0x70);
    if (rsdp) {
        uint8_t *acpi = hob(&w, 4, 36);
        if (!acpi) return -7;
        copy(acpi + 8, acpi_guid, 16); acpi[24] = 1;
        w16(acpi + 26, 12); w64(acpi + 28, rsdp);
    }
    size_t last = w.used;
    if (!hob(&w, 0xffff, 8)) return -7;
    w64(phit + 40, PS5_HOB_BASE + w.used);
    w64(phit + 48, PS5_HOB_BASE + last);
    *result = (struct ps5_handoff_result){entry, bytes, w.used, nr, count};
    return 0;
}
