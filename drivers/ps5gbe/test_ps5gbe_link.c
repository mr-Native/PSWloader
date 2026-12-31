/* SPDX-License-Identifier: GPL-2.0-only
 * Host unit tests for drivers/ps5gbe/ps5gbe-link.h.
 */
#include <stdio.h>
#include "ps5gbe-link.h"

static int fails = 0;
#define CHECK(c) do { if (!(c)) { fprintf(stderr, "FAIL %s:%d: %s\n", __FILE__, __LINE__, #c); fails++; } } while (0)

int main(void)
{
    struct ps5gbe_link_info li;

    /* Down */
    ps5gbe_decode_link(0x00u, &li);
    CHECK(!li.bus_fault && !li.up && !li.full_duplex && li.speed_bps == 0ULL);

    /* Bus fault */
    ps5gbe_decode_link(0xFFFFFFFFu, &li);
    CHECK(li.bus_fault && !li.up && li.speed_bps == 0ULL);

    /* 10 Mbps half */
    ps5gbe_decode_link(0x01u, &li);
    CHECK(!li.bus_fault && li.up && !li.full_duplex && li.speed_bps == 10000000ULL);

    /* 100 Mbps full */
    ps5gbe_decode_link(0x01u | (1u << 2) | 0x10u, &li);
    CHECK(li.up && li.full_duplex && li.speed_bps == 100000000ULL);

    /* 1000 Mbps full */
    ps5gbe_decode_link(0x01u | (2u << 2) | 0x10u, &li);
    CHECK(li.up && li.full_duplex && li.speed_bps == 1000000000ULL);

    /* Unknown speed encoding falls back safely to 1G when link up */
    ps5gbe_decode_link(0x01u | (3u << 2) | 0x10u, &li);
    CHECK(li.up && li.full_duplex && li.speed_bps == 1000000000ULL);

    /* Bounded recovery backoff: 0 / 5 s / 30 s, max 3, reset after 60 s healthy */
    struct ps5gbe_recovery r;
    ps5gbe_recovery_init(&r);
    CHECK(ps5gbe_recovery_allow(&r, 1000ULL) == 1 && r.tries == 1 && r.total_recovered == 1);
    CHECK(ps5gbe_recovery_allow(&r, 2000ULL) == 0);   /* within 5 s backoff */
    CHECK(ps5gbe_recovery_allow(&r, 6000ULL) == 1 && r.tries == 2);
    CHECK(ps5gbe_recovery_allow(&r, 20000ULL) == 0);  /* within 30 s backoff */
    CHECK(ps5gbe_recovery_allow(&r, 36000ULL) == 1 && r.tries == 3);
    CHECK(ps5gbe_recovery_allow(&r, 999999ULL) == 0); /* exhausted until healthy */

    ps5gbe_recovery_note_healthy(&r, 100000ULL);
    CHECK(r.tries == 3);
    ps5gbe_recovery_note_healthy(&r, 159999ULL);
    CHECK(r.tries == 3);
    ps5gbe_recovery_note_healthy(&r, 160000ULL);
    CHECK(r.tries == 0 && r.total_recovered == 3);
    CHECK(ps5gbe_recovery_allow(&r, 161000ULL) == 1 && r.total_recovered == 4);

    if (fails) { fprintf(stderr, "ps5gbe_link: %d FAIL\n", fails); return 1; }
    printf("ps5gbe_link: ALL PASS\n");
    return 0;
}
