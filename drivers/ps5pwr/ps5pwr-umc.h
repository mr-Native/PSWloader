/* SPDX-License-Identifier: GPL-2.0-only
 * ps5pwr-umc.h - Read-only PS5 GDDR6 memory clock (UMC perfmon) sensor.
 *
 * Ports drivers/ps5/umc.c from VivaLaVent/ps5-bazzite-deck (Delta / hexadecimal-2048):
 *   - Oberon (Fat, CPUID 0x840f40..0x840f7f): CTL=0xd00 (0x82000000), CLK=0xd20/0xd24.
 *   - Viola  (Pro, CPUID 0x840fc0..0x840fdf): CTL=0xd00 (0xa2000000), CLK=0xd04/0xd08.
 *   - Slim (0x840f80..0x840fbf) and unknown CPUs: unsupported (never accessed).
 *
 * Strictly read-only: never writes any UMC register.
 */
#ifndef PS5PWR_UMC_H
#define PS5PWR_UMC_H

#include <stdint.h>

#define PS5_CPUID_OBERON_FIRST          0x840f40u
#define PS5_CPUID_UMC_SPLIT             0x840f80u
#define PS5_CPUID_VIOLA_FIRST           0x840fc0u
#define PS5_CPUID_VIOLA_LAST            0x840fdfu

#define PS5_SMN_UMC(umc, ch, off)       (((umc) << 20) | 0x50000u | ((ch) * 0x2000u) | (off))
#define PS5_UMC_PERFMON_CTL             0xd00u
#define PS5_UMC_PERFMON_CTL_RUNNING     0x82000000u
#define PS5_UMC_PERFMON_CLK_LO          0xd20u
#define PS5_UMC_PERFMON_CLK_HI          0xd24u

#define PS5PRO_UMC_PERFMON_CTL_RUNNING  0xa2000000u
#define PS5PRO_UMC_PERFMON_CLK_LO       0xd04u
#define PS5PRO_UMC_PERFMON_CLK_HI       0xd08u

#define PS5_UMC_WINDOW_MIN_NS           50000000ULL     /* 50 ms */
#define PS5_UMC_WINDOW_MAX_NS           5000000000ULL   /* 5 s */
#define PS5_UMC_STAMP_SLACK_NS          50000ULL        /* 50 us */
#define PS5_UMC_STAMP_TRIES             5u
#define PS5_UMC_CLOCK_MIN_KHZ           100000u         /* 100 MHz */
#define PS5_UMC_CLOCK_MAX_KHZ           3000000u        /* 3000 MHz */

struct ps5_umc_layout {
    const char *name;
    uint32_t running;
    uint32_t clk_lo;
    uint32_t clk_hi;
};

struct ps5_umc_sample {
    uint64_t clocks;
    uint64_t ns;
};

typedef int (*ps5_umc_smn_read_fn)(void *ctx, uint32_t addr, uint32_t *val);
typedef uint64_t (*ps5_umc_now_ns_fn)(void *ctx);

/* Return the UMC perfmon register layout for a CPUID signature (stepping masked off), or NULL. */
const struct ps5_umc_layout *ps5_umc_layout_for_cpuid(uint32_t cpuid);

/* Compute memory clock in kHz from two samples.
 * Returns 0 on success, -1 if window/order invalid (retry), -2 if out of [100..3000 MHz]. */
int ps5_umc_clock_khz(const struct ps5_umc_sample *a, const struct ps5_umc_sample *b, uint32_t *khz_out);

/* Take one atomic counter sample from UMC 0 channel 0 (strictly read-only).
 * Returns 0 on success, -1 unsupported, -2 SMN read error, -3 counter not running, -4 unstable stamp. */
int ps5_umc_sample_clock(uint32_t cpuid, ps5_umc_smn_read_fn smn_read, ps5_umc_now_ns_fn now_ns,
                         void *ctx, struct ps5_umc_sample *out, uint32_t *ctl_raw_out);

#endif /* PS5PWR_UMC_H */
