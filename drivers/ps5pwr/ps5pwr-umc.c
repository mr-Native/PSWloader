/* SPDX-License-Identifier: GPL-2.0-only
 * ps5pwr-umc.c - Read-only PS5 GDDR6 memory clock (UMC perfmon) sensor.
 * Freestanding pure C: compiled identically into ps5pwr.sys and host unit tests.
 */
#include "ps5pwr-umc.h"

static const struct ps5_umc_layout g_umc_oberon = {
    "oberon",
    PS5_UMC_PERFMON_CTL_RUNNING,
    PS5_UMC_PERFMON_CLK_LO,
    PS5_UMC_PERFMON_CLK_HI
};

static const struct ps5_umc_layout g_umc_viola = {
    "viola",
    PS5PRO_UMC_PERFMON_CTL_RUNNING,
    PS5PRO_UMC_PERFMON_CLK_LO,
    PS5PRO_UMC_PERFMON_CLK_HI
};

const struct ps5_umc_layout *ps5_umc_layout_for_cpuid(uint32_t cpuid)
{
    uint32_t sig = cpuid & 0x0FFFFFF0u;
    if (sig >= PS5_CPUID_OBERON_FIRST && sig < PS5_CPUID_UMC_SPLIT)
        return &g_umc_oberon;
    if (sig >= PS5_CPUID_VIOLA_FIRST && sig <= PS5_CPUID_VIOLA_LAST)
        return &g_umc_viola;
    return (const struct ps5_umc_layout *)0;
}

int ps5_umc_clock_khz(const struct ps5_umc_sample *a, const struct ps5_umc_sample *b, uint32_t *khz_out)
{
    if (!a || !b || !khz_out)
        return -1;
    if (b->ns <= a->ns || b->clocks < a->clocks)
        return -1;
    uint64_t ns = b->ns - a->ns;
    if (ns < PS5_UMC_WINDOW_MIN_NS || ns > PS5_UMC_WINDOW_MAX_NS)
        return -1;
    uint64_t dc = b->clocks - a->clocks;
    /* Exact overflow-free floor(dc * 1e6 / ns) since ns <= 5e9 => (dc % ns) * 1e6 <= 5e15 < UINT64_MAX. */
    uint64_t q = dc / ns;
    uint64_t r = dc % ns;
    if (q > (uint64_t)PS5_UMC_CLOCK_MAX_KHZ / 1000000ULL + 1ULL)
        return -2;
    uint64_t rate = q * 1000000ULL + (r * 1000000ULL) / ns;
    if (rate < PS5_UMC_CLOCK_MIN_KHZ || rate > PS5_UMC_CLOCK_MAX_KHZ)
        return -2;
    *khz_out = (uint32_t)rate;
    return 0;
}

int ps5_umc_sample_clock(uint32_t cpuid, ps5_umc_smn_read_fn smn_read, ps5_umc_now_ns_fn now_ns,
                         void *ctx, struct ps5_umc_sample *out, uint32_t *ctl_raw_out)
{
    const struct ps5_umc_layout *l = ps5_umc_layout_for_cpuid(cpuid);
    uint32_t ctl = 0;

    if (ctl_raw_out) *ctl_raw_out = 0;
    if (!l) return -1;
    if (!smn_read || !now_ns || !out) return -2;

    if (smn_read(ctx, PS5_SMN_UMC(0u, 0u, PS5_UMC_PERFMON_CTL), &ctl) != 0)
        return -2;
    if (ctl_raw_out) *ctl_raw_out = ctl;
    if (ctl != l->running)
        return -3;

    for (unsigned i = 0; i < PS5_UMC_STAMP_TRIES; i++) {
        uint32_t hi = 0, lo = 0, again = 0;
        if (smn_read(ctx, PS5_SMN_UMC(0u, 0u, l->clk_hi), &hi) != 0)
            return -2;
        uint64_t start = now_ns(ctx);
        if (smn_read(ctx, PS5_SMN_UMC(0u, 0u, l->clk_lo), &lo) != 0)
            return -2;
        uint64_t end = now_ns(ctx);
        if (smn_read(ctx, PS5_SMN_UMC(0u, 0u, l->clk_hi), &again) != 0)
            return -2;
        if (hi == again && end >= start && (end - start) <= PS5_UMC_STAMP_SLACK_NS) {
            out->clocks = ((uint64_t)hi << 32) | (uint64_t)lo;
            out->ns = start + (end - start) / 2ULL;
            return 0;
        }
    }
    return -4;
}
