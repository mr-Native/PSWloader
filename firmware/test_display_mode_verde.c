/* SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
 * Host test (no hardware), r6.2.10: (1) a monitor listing 2560x1440@120 at 497.76 MHz (EDID 10 kHz units) offers the
 * table's 497.75 MHz mode; (2) behind VERDE the candidates include timings without a FLAVA3 recipe (1080p240 at
 * 594.27 MHz), behind FLAVA3 they do not; the sink's TMDS limit still applies to both.
 * Build: gcc -std=c11 -Wall -Wextra -Werror -I. test_display_mode_verde.c ps5-display-mode.c dcn201-timing.c
 *        dcn201-test-pattern.c -o t && ./t */
#include "ps5-display-mode.h"
#include <stdio.h>
#include <string.h>

static int failures;
#define CHECK(c) do { if (!(c)) { printf("FAIL %s:%d %s\n", __FILE__, __LINE__, #c); failures++; } } while (0)

static void put_dtd(uint8_t *b, const struct ps5_timing *t) {
    unsigned p = t->clock_khz / 10, hb = t->ht - t->h, vb = t->vt - t->v;
    unsigned hf = t->hs - t->h, hw = t->he - t->hs, vf = t->vs - t->v, vw = t->ve - t->vs;
    b[0] = p & 255; b[1] = p >> 8; b[2] = t->h & 255; b[3] = hb & 255; b[4] = ((t->h >> 8) << 4) | (hb >> 8);
    b[5] = t->v & 255; b[6] = vb & 255; b[7] = ((t->v >> 8) << 4) | (vb >> 8);
    b[8] = hf & 255; b[9] = hw & 255; b[10] = ((vf & 15) << 4) | (vw & 15);
    b[11] = ((hf >> 8) << 6) | ((hw >> 8) << 4) | ((vf >> 4) << 2) | (vw >> 4);
    b[17] = 0x18 | (t->hpos << 1) | (t->vpos << 2);
}
static void finish(uint8_t *blk) { unsigned s = 0; for (int i = 0; i < 127; i++) s += blk[i]; blk[127] = (uint8_t)(-(int)s); }

/* base block with two DTDs + CTA extension (VIC 16, HDMI VSDB 340 MHz, HF-VSDB hf_5mhz * 5 MHz with SCDC) */
static void make_monitor(uint8_t e[256], const struct ps5_timing *d1, const struct ps5_timing *d2, unsigned hf_5mhz) {
    static const uint8_t hdr[8] = {0, 0xff, 0xff, 0xff, 0xff, 0xff, 0xff, 0};
    memset(e, 0, 256);
    memcpy(e, hdr, 8); e[18] = 1; e[19] = 4; e[126] = 1;
    put_dtd(e + 54, d1); put_dtd(e + 72, d2);
    finish(e);
    uint8_t *x = e + 128; unsigned i = 4;
    x[0] = 2; x[1] = 3;
    x[i++] = (2 << 5) | 1; x[i++] = 16;
    { uint8_t v[] = {(3 << 5) | 7, 0x03, 0x0c, 0x00, 0x10, 0x00, 0x00, 68}; memcpy(x + i, v, 8); i += 8; }
    { uint8_t v[] = {(3 << 5) | 6, 0xd8, 0x5d, 0xc4, 0x01, (uint8_t)hf_5mhz, 0x88}; memcpy(x + i, v, 7); i += 7; }
    x[2] = (uint8_t)i;
    finish(x);
}
static int has(const struct ps5_mode_candidate *c, unsigned n, unsigned h, unsigned v, unsigned hz) {
    for (unsigned i = 0; i < n; i++) if (c[i].t.h == h && c[i].t.v == v && c[i].refresh_hz == hz) return 1;
    return 0;
}

int main(void) {
    const struct ps5_timing q120 = {497760, 2560, 2608, 2640, 2720, 1440, 1443, 1448, 1525, 1, 0};   /* 10 kHz above the table */
    const struct ps5_timing f240 = {594270, 1920, 1948, 1980, 2040, 1080, 1137, 1145, 1215, 1, 0};
    uint8_t raw[256];
    struct ps5_edid_info e;
    struct ps5_mode_candidate c[32];

    make_monitor(raw, &q120, &f240, 120);                                         /* HF-VSDB 600 MHz + SCDC */
    CHECK(ps5_edid_parse(raw, sizeof(raw), &e) == 0);
    CHECK(e.dtd[0].clock_khz == 497760 && e.hf_max_tmds_khz == 600000 && e.scdc);
    CHECK(ps5_display_offered(&e, PS5_MODE_2560P120) == 1);                       /* (1) one EDID step apart */
    {   struct ps5_edid_info far = e; far.dtd[0].clock_khz = 497780;              /* two steps: not the same timing */
        CHECK(ps5_display_offered(&far, PS5_MODE_2560P120) != 1); }

    unsigned nf = ps5_edid_candidates(&e, c, 32);                                 /* (2) FLAVA3 v1.3.3: manual up to 600 MHz includes 1080p240 */
    CHECK(has(c, nf, 2560, 1440, 120) && has(c, nf, 1920, 1080, 240));
    unsigned nv = ps5_edid_candidates_for(&e, c, 32, PS5_BRIDGE_VERDE);
    CHECK(has(c, nv, 2560, 1440, 120) && has(c, nv, 1920, 1080, 240) && nv == nf);
    printf("FLAVA3 %u candidate(s), VERDE %u\n", nf, nv);

    make_monitor(raw, &q120, &f240, 100);                                         /* sink limit 500 MHz: 1080p240 out */
    CHECK(ps5_edid_parse(raw, sizeof(raw), &e) == 0);
    nv = ps5_edid_candidates_for(&e, c, 32, PS5_BRIDGE_VERDE);
    CHECK(has(c, nv, 2560, 1440, 120) && !has(c, nv, 1920, 1080, 240));

    printf("%s (%d failures)\n", failures ? "FAIL" : "PASS", failures);
    return failures != 0;
}
