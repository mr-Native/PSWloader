/* SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
 * ps5-pro-madt.h v1.0 (r6.2.38) - host-testable ACPI MADT (APIC) 1-CPU clamp/restore.
 *
 * When Windows Setup (stock WinPE boot.wim) cold-boots on PS5 Pro, ntoskrnl starts usbxhci.sys with
 * 16 CPUs before autounattend.xml or pswsvc can pin 1022:13DE/13DD (9 MSI-X) to 1 MSI on CPU 0.
 * Under load (e.g. dual 10G UASP drives on 1022:13DE), secondary interrupters / multi-CPU cluster
 * MSI routing stall uaspstor PnP enumeration for ~15 min -> DRIVER_PNP_WATCHDOG (0x1D5) or boot
 * stick unmount. Clamping the live UEFI MADT to the BSP only for USB installer boots makes WinPE
 * boot with ActiveProcessorCount == 1 (Primary Interrupter 0 on CPU 0 only), while installed
 * Windows and Ps5ResetSystemLib's warm snapshot always keep all 16 CPUs.
 */
#ifndef PS5_PRO_MADT_H_
#define PS5_PRO_MADT_H_
#include <stdint.h>
#include <stddef.h>

#define PS5_MADT_MAX_CPUS 64U

struct ps5_madt_saved {
    uint8_t *madt;
    uint32_t len;
    uint8_t  count;
    uint32_t orig_flags[PS5_MADT_MAX_CPUS];
};

static inline uint16_t ps5_madt_r16(const uint8_t *p)
{
    return (uint16_t)p[0] | ((uint16_t)p[1] << 8);
}

static inline uint32_t ps5_madt_r32(const uint8_t *p)
{
    return (uint32_t)p[0] | ((uint32_t)p[1] << 8) | ((uint32_t)p[2] << 16) | ((uint32_t)p[3] << 24);
}

static inline void ps5_madt_w32(uint8_t *p, uint32_t v)
{
    p[0] = (uint8_t)(v & 0xFFu);
    p[1] = (uint8_t)((v >> 8) & 0xFFu);
    p[2] = (uint8_t)((v >> 16) & 0xFFu);
    p[3] = (uint8_t)((v >> 24) & 0xFFu);
}

static inline uint8_t ps5_madt_sum(const uint8_t *p, uint32_t len)
{
    uint32_t s = 0;
    for (uint32_t i = 0; i < len; i++) {
        s += p[i];
    }
    return (uint8_t)(s & 0xFFu);
}

static inline void ps5_madt_checksum_fix(uint8_t *madt, uint32_t len)
{
    if (!madt || len < 44u) {
        return;
    }
    madt[9] = 0;
    madt[9] = (uint8_t)((0x100u - (uint32_t)ps5_madt_sum(madt, len)) & 0xFFu);
}

/* Clamp all Type-0 (Processor Local APIC, len 8) entries except bsp_apic_id by clearing Enabled (bit 0)
 * and Online Capable (bit 1). Returns 0 on success (-1/-2/-3 on invalid/fail-safe refusal) without
 * modifying any byte on failure. */
static inline int ps5_madt_clamp_1cpu(uint8_t *madt, uint8_t bsp_apic_id,
                                        struct ps5_madt_saved *saved, unsigned *out_disabled)
{
    if (out_disabled) {
        *out_disabled = 0;
    }
    if (!madt || !saved) {
        return -1;
    }
    if (madt[0] != 'A' || madt[1] != 'P' || madt[2] != 'I' || madt[3] != 'C') {
        return -1;
    }
    uint32_t len = ps5_madt_r32(madt + 4);
    if (len < 44u || len > 65536u || ps5_madt_sum(madt, len) != 0) {
        return -1;
    }

    uint32_t off = 44u;
    uint8_t count = 0;
    int bsp_enabled = 0;
    while (off < len) {
        if (off + 2u > len) {
            return -2;
        }
        uint8_t etype = madt[off];
        uint8_t elen  = madt[off + 1u];
        if (elen < 2u || off + (uint32_t)elen > len) {
            return -2;
        }
        if (etype == 0u) {
            if (elen != 8u || count >= PS5_MADT_MAX_CPUS) {
                return -2;
            }
            uint8_t apic_id = madt[off + 3u];
            uint32_t flags  = ps5_madt_r32(madt + off + 4u);
            if (apic_id == bsp_apic_id && (flags & 1u) != 0u) {
                bsp_enabled = 1;
            }
            count++;
        }
        off += (uint32_t)elen;
    }
    if (off != len || count == 0u || !bsp_enabled) {
        return -3;
    }

    saved->madt  = madt;
    saved->len   = len;
    saved->count = count;

    off = 44u;
    uint8_t idx = 0;
    unsigned disabled = 0;
    while (off < len) {
        uint8_t etype = madt[off];
        uint8_t elen  = madt[off + 1u];
        if (etype == 0u) {
            uint8_t apic_id = madt[off + 3u];
            uint32_t flags  = ps5_madt_r32(madt + off + 4u);
            saved->orig_flags[idx++] = flags;
            if (apic_id != bsp_apic_id && (flags & 3u) != 0u) {
                ps5_madt_w32(madt + off + 4u, flags & ~3u);
                disabled++;
            }
        }
        off += (uint32_t)elen;
    }

    ps5_madt_checksum_fix(madt, len);
    if (out_disabled) {
        *out_disabled = disabled;
    }
    return 0;
}

static inline int ps5_madt_restore(struct ps5_madt_saved *saved)
{
    if (!saved || !saved->madt || saved->count == 0u) {
        return 0;
    }
    uint8_t *madt = saved->madt;
    uint32_t len  = saved->len;
    if (len < 44u || madt[0] != 'A' || madt[1] != 'P' || madt[2] != 'I' || madt[3] != 'C') {
        return -1;
    }
    uint32_t off = 44u;
    uint8_t idx = 0;
    while (off < len) {
        if (off + 2u > len) {
            return -2;
        }
        uint8_t etype = madt[off];
        uint8_t elen  = madt[off + 1u];
        if (elen < 2u || off + (uint32_t)elen > len) {
            return -2;
        }
        if (etype == 0u && idx < saved->count) {
            ps5_madt_w32(madt + off + 4u, saved->orig_flags[idx++]);
        }
        off += (uint32_t)elen;
    }
    ps5_madt_checksum_fix(madt, len);
    saved->madt  = (uint8_t *)0;
    saved->len   = 0u;
    saved->count = 0u;
    return 0;
}

#endif
