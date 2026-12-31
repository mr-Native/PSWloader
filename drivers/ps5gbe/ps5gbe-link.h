/* SPDX-License-Identifier: GPL-2.0-only
 * ps5gbe-link.h - Sony Salina GbE link register decode & bounded fault recovery policy.
 *
 * Ports the link-state decode (GBE_LINK_UP / GBE_LINK_SPEED / GBE_LINK_FULL) and
 * bounded retry backoff (0 / 5 s / 30 s, reset after 60 s healthy) from
 * VivaLaVent/ps5-bazzite-deck drivers/net/ethernet/sony/mts.h (Delta / hexadecimal-2048, #247).
 *
 * Freestanding pure C: compiled identically in kernel mode (ps5gbe.c) and host unit tests.
 */
#ifndef PS5GBE_LINK_H
#define PS5GBE_LINK_H

#include <stdint.h>

#define PS5GBE_LINK_UP_MASK     0x01u
#define PS5GBE_LINK_SPEED_SHIFT 2u
#define PS5GBE_LINK_SPEED_MASK  0x03u
#define PS5GBE_LINK_FULL_MASK   0x10u

#define PS5GBE_RECOVERY_MAX_TRIES   3u
#define PS5GBE_RECOVERY_HEALTHY_MS  60000ULL

struct ps5gbe_link_info {
    uint32_t up;
    uint32_t full_duplex;
    uint32_t bus_fault;
    uint64_t speed_bps;
};

struct ps5gbe_recovery {
    uint32_t tries;
    uint64_t last_attempt_ms;
    uint64_t healthy_since_ms;
    uint32_t total_recovered;
};

static __inline void ps5gbe_decode_link(uint32_t reg, struct ps5gbe_link_info *out)
{
    if (!out) return;
    if (reg == 0xFFFFFFFFu) {
        out->up = 0u;
        out->full_duplex = 0u;
        out->bus_fault = 1u;
        out->speed_bps = 0ULL;
        return;
    }
    out->bus_fault = 0u;
    out->up = (reg & PS5GBE_LINK_UP_MASK) ? 1u : 0u;
    if (!out->up) {
        out->full_duplex = 0u;
        out->speed_bps = 0ULL;
        return;
    }
    out->full_duplex = (reg & PS5GBE_LINK_FULL_MASK) ? 1u : 0u;
    switch ((reg >> PS5GBE_LINK_SPEED_SHIFT) & PS5GBE_LINK_SPEED_MASK) {
    case 0u: out->speed_bps = 10000000ULL; break;
    case 1u: out->speed_bps = 100000000ULL; break;
    case 2u: out->speed_bps = 1000000000ULL; break;
    default: out->speed_bps = 1000000000ULL; break;
    }
}

static __inline void ps5gbe_recovery_init(struct ps5gbe_recovery *r)
{
    if (!r) return;
    r->tries = 0u;
    r->last_attempt_ms = 0ULL;
    r->healthy_since_ms = 0ULL;
    r->total_recovered = 0u;
}

static __inline void ps5gbe_recovery_note_healthy(struct ps5gbe_recovery *r, uint64_t now_ms)
{
    if (!r) return;
    if (r->tries == 0u) return;
    if (r->healthy_since_ms == 0ULL) {
        r->healthy_since_ms = now_ms;
    } else if (now_ms >= r->healthy_since_ms && (now_ms - r->healthy_since_ms) >= PS5GBE_RECOVERY_HEALTHY_MS) {
        r->tries = 0u;
        r->healthy_since_ms = 0ULL;
    }
}

static __inline int ps5gbe_recovery_allow(struct ps5gbe_recovery *r, uint64_t now_ms)
{
    static const uint64_t backoff_ms[PS5GBE_RECOVERY_MAX_TRIES] = { 0ULL, 5000ULL, 30000ULL };
    if (!r) return 0;
    r->healthy_since_ms = 0ULL;
    if (r->tries >= PS5GBE_RECOVERY_MAX_TRIES) return 0;
    if (r->tries > 0u && now_ms >= r->last_attempt_ms &&
        (now_ms - r->last_attempt_ms) < backoff_ms[r->tries]) {
        return 0;
    }
    r->last_attempt_ms = now_ms;
    r->tries++;
    r->total_recovered++;
    return 1;
}

#endif /* PS5GBE_LINK_H */
