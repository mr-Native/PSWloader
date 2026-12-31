/* SPDX-License-Identifier: GPL-2.0-only
 * Host unit tests for drivers/ps5pwr/ps5pwr-umc.c (read-only GDDR6 memory clock sensor).
 */
#include <stdio.h>
#include <string.h>
#include "ps5pwr-umc.h"

static int fails = 0;
#define CHECK(c) do { if (!(c)) { fprintf(stderr, "FAIL %s:%d: %s\n", __FILE__, __LINE__, #c); fails++; } } while (0)

struct fake_smu {
    uint32_t ctl;
    uint64_t clk;
    uint64_t now;
    uint64_t step_ns;
    int bump_hi_once;
    int smn_err;
};

static int fake_rd(void *ctx, uint32_t addr, uint32_t *val)
{
    struct fake_smu *f = ctx;
    if (f->smn_err) return -1;
    if (addr == PS5_SMN_UMC(0u, 0u, PS5_UMC_PERFMON_CTL)) {
        *val = f->ctl;
        return 0;
    }
    if (addr == PS5_SMN_UMC(0u, 0u, PS5_UMC_PERFMON_CLK_LO) ||
        addr == PS5_SMN_UMC(0u, 0u, PS5PRO_UMC_PERFMON_CLK_LO)) {
        *val = (uint32_t)(f->clk & 0xFFFFFFFFu);
        return 0;
    }
    if (addr == PS5_SMN_UMC(0u, 0u, PS5_UMC_PERFMON_CLK_HI) ||
        addr == PS5_SMN_UMC(0u, 0u, PS5PRO_UMC_PERFMON_CLK_HI)) {
        *val = (uint32_t)(f->clk >> 32);
        if (f->bump_hi_once) {
            f->bump_hi_once = 0;
            f->clk += (1ULL << 32);
        }
        return 0;
    }
    return -1;
}

static uint64_t fake_now(void *ctx)
{
    struct fake_smu *f = ctx;
    uint64_t t = f->now;
    f->now += f->step_ns;
    return t;
}

int main(void)
{
    /* 1. Layout selection matches Oberon/Viola/Slim/unknown */
    CHECK(ps5_umc_layout_for_cpuid(0x00840f61u) != NULL);
    CHECK(strcmp(ps5_umc_layout_for_cpuid(0x00840f61u)->name, "oberon") == 0);
    CHECK(ps5_umc_layout_for_cpuid(0x00840fd0u) != NULL);
    CHECK(strcmp(ps5_umc_layout_for_cpuid(0x00840fd0u)->name, "viola") == 0);
    CHECK(ps5_umc_layout_for_cpuid(0x00840f80u) == NULL); /* Slim */
    CHECK(ps5_umc_layout_for_cpuid(0x00000000u) == NULL);
    CHECK(ps5_umc_layout_for_cpuid(0x00840fe0u) == NULL);

    /* 2. Exact upstream Oberon 1743.73 MHz & 850 MHz cases */
    uint32_t khz = 0;
    struct ps5_umc_sample a = { 0x9f56428e10ULL, 400000000000ULL };
    struct ps5_umc_sample b = { a.clocks + 1743730000ULL, 401000000000ULL };
    CHECK(ps5_umc_clock_khz(&a, &b, &khz) == 0 && khz == 1743730u);

    b.clocks = a.clocks + 42500000ULL;
    b.ns = a.ns + PS5_UMC_WINDOW_MIN_NS;
    CHECK(ps5_umc_clock_khz(&a, &b, &khz) == 0 && khz == 850000u);

    /* 3. Exact upstream PS5 Pro Viola harvest sample (2241.562 MHz) */
    a.clocks = 0x73c198f25cULL; a.ns = 220480476794ULL;
    b.clocks = 0x74cd427af6ULL; b.ns = 222483823658ULL;
    CHECK(ps5_umc_clock_khz(&a, &b, &khz) == 0 && khz == 2241562u);

    /* 4. Boundary & error rejections */
    b = a;
    CHECK(ps5_umc_clock_khz(&a, &b, &khz) == -1);
    b.ns = a.ns + PS5_UMC_WINDOW_MAX_NS + 1ULL;
    b.clocks = a.clocks + 1000000000ULL;
    CHECK(ps5_umc_clock_khz(&a, &b, &khz) == -1);
    b.ns = a.ns + 1000000000ULL;
    b.clocks = a.clocks + 50000000ULL; /* 50 MHz < 100 MHz */
    CHECK(ps5_umc_clock_khz(&a, &b, &khz) == -2);
    b.clocks = a.clocks + 3500000000ULL; /* 3500 MHz > 3000 MHz */
    CHECK(ps5_umc_clock_khz(&a, &b, &khz) == -2);

    /* 5. Sampling: hi/lo rollover retry succeeds cleanly */
    struct fake_smu fs = { PS5_UMC_PERFMON_CTL_RUNNING, 0x1234567890ULL, 1000000ULL, 1000ULL, 1, 0 };
    struct ps5_umc_sample s;
    uint32_t ctl = 0;
    CHECK(ps5_umc_sample_clock(0x00840f61u, fake_rd, fake_now, &fs, &s, &ctl) == 0);
    CHECK(ctl == PS5_UMC_PERFMON_CTL_RUNNING);
    CHECK(s.clocks == 0x1334567890ULL);

    /* 6. Stopped counter, SMN error, slow stamp, and unsupported Slim */
    fs.ctl = 0;
    CHECK(ps5_umc_sample_clock(0x00840f61u, fake_rd, fake_now, &fs, &s, &ctl) == -3);
    fs.ctl = PS5_UMC_PERFMON_CTL_RUNNING;
    fs.step_ns = PS5_UMC_STAMP_SLACK_NS + 1000ULL;
    CHECK(ps5_umc_sample_clock(0x00840f61u, fake_rd, fake_now, &fs, &s, &ctl) == -4);
    fs.step_ns = 1000ULL;
    fs.smn_err = 1;
    CHECK(ps5_umc_sample_clock(0x00840f61u, fake_rd, fake_now, &fs, &s, &ctl) == -2);
    CHECK(ps5_umc_sample_clock(0x00840f80u, fake_rd, fake_now, &fs, &s, &ctl) == -1);

    /* 7. Exact upstream SMN addresses */
    CHECK(PS5_SMN_UMC(0u, 0u, PS5_UMC_PERFMON_CLK_LO) == 0x50d20u);
    CHECK(PS5_SMN_UMC(7u, 0u, PS5PRO_UMC_PERFMON_CLK_LO) == 0x750d04u);

    if (fails) { fprintf(stderr, "ps5pwr_umc: %d FAIL\n", fails); return 1; }
    printf("ps5pwr_umc: ALL PASS\n");
    return 0;
}
