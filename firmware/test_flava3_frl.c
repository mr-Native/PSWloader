/* SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
 * Host unit test for v1.3.3 high-refresh TMDS (<=600 MHz) and native HDMI 2.1 FRL (4K100/4K120) on FLAVA3.
 * Build: gcc -std=c11 -Wall -Wextra -Werror -I. test_flava3_frl.c ps5-display-mode.c flava3-frl.c
 *        flava3-prepare.c flava3-video.c hdmi-commands.c icc-hdmi.c icc-power.c dcn201-timing.c
 *        dcn201-test-pattern.c -o t && ./t */
#include "ps5-display-mode.h"
#include "flava3-frl.h"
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

static void make_4k120_tv(uint8_t e[256], uint8_t raw0, uint8_t max_frl, int y422) {
    static const uint8_t hdr[8] = {0, 0xff, 0xff, 0xff, 0xff, 0xff, 0xff, 0};
    const struct ps5_timing t4k60 = {594000, 3840, 4016, 4104, 4400, 2160, 2168, 2178, 2250, 1, 1};
    memset(e, 0, 256);
    memcpy(e, hdr, 8); e[18] = 1; e[19] = 4; e[126] = 1;
    put_dtd(e + 54, &t4k60);
    finish(e);
    e[0] = raw0; /* simulate PS5 ICC byte-0 quirk */
    uint8_t *x = e + 128; unsigned i = 4;
    x[0] = 2; x[1] = 3; x[3] = y422 ? 0x70 : 0x40;
    /* VDB: VIC 16, 63, 97, 117, 118 */
    x[i++] = (2 << 5) | 5; x[i++] = 16; x[i++] = 63; x[i++] = 97; x[i++] = 117; x[i++] = 118;
    /* HDMI VSDB: 300 MHz */
    { uint8_t v[] = {(3 << 5) | 7, 0x03, 0x0c, 0x00, 0x10, 0x00, 0x00, 60}; memcpy(x + i, v, 8); i += 8; }
    /* HF-VSDB: 600 MHz TMDS, SCDC, Max_FRL_Rate in byte 6[7:4] */
    { uint8_t v[] = {(3 << 5) | 7, 0xd8, 0x5d, 0xc4, 0x01, 120, 0x88, (uint8_t)(max_frl << 4)}; memcpy(x + i, v, 8); i += 8; }
    x[2] = (uint8_t)i;
    finish(x);
}

static int has_mode(const struct ps5_mode_candidate *c, unsigned n, unsigned h, unsigned v, unsigned hz, int *pref) {
    for (unsigned i = 0; i < n; i++) {
        if (c[i].t.h == h && c[i].t.v == v && c[i].refresh_hz == hz) {
            if (pref) *pref = c[i].preferred;
            return 1;
        }
    }
    return 0;
}

int main(void) {
    uint8_t raw[256];
    struct ps5_edid_info e;
    struct ps5_mode_candidate c[32];
    int pref = 0;

    /* 1. HDMI 2.1 4K120 TV with FRL rate 4 + YCbCr 4:2:2 + trained rate 4 in byte0 (0x09 = HDCP2.2 | rate 4<<1) */
    make_4k120_tv(raw, 0x09, 4, 1);
    CHECK(ps5_edid_parse(raw, sizeof(raw), &e) == 0);
    CHECK(e.raw_byte0 == 0x09 && e.hf_max_frl == 4 && e.cta_ycbcr422 == 1);
    CHECK(ps5_hdmi_frl_supported(&e, 0) == 1);
    unsigned n = ps5_edid_candidates_ex(&e, c, 32, 0, 0);
    CHECK(has_mode(c, n, 3840, 2160, 120, &pref) && pref == 1);
    CHECK(has_mode(c, n, 3840, 2160, 100, 0));
    CHECK(has_mode(c, n, 3840, 2160, 60, 0));

    /* 2. Fixed EDID (raw0=0) + explicit trained_frl_rate=4 from ps5pwr */
    make_4k120_tv(raw, 0x00, 4, 1);
    CHECK(ps5_edid_parse(raw, sizeof(raw), &e) == 0);
    CHECK(ps5_hdmi_frl_supported(&e, 0) == 0);
    CHECK(ps5_hdmi_frl_supported(&e, 4) == 1);
    n = ps5_edid_candidates_ex(&e, c, 32, 0, 4);
    CHECK(has_mode(c, n, 3840, 2160, 120, &pref) && pref == 1);

    /* 3. VERDE (PS5 Slim): FRL modes are offered when ps5pwr reports a trained rate >= 4, and withheld
     *    while it reports 0 (VerdeFrl disabled / not yet capable). */
    n = ps5_edid_candidates_ex(&e, c, 32, PS5_BRIDGE_VERDE, 4);
    CHECK(has_mode(c, n, 3840, 2160, 120, &pref) && pref == 1);
    CHECK(has_mode(c, n, 3840, 2160, 100, 0));
    n = ps5_edid_candidates_ex(&e, c, 32, PS5_BRIDGE_VERDE, 0);
    CHECK(!has_mode(c, n, 3840, 2160, 120, 0) && has_mode(c, n, 3840, 2160, 60, &pref) && pref == 1);

    /* 4. Missing YCbCr 4:2:2 or low FRL rate -> FRL withheld, 4K60 preferred */
    make_4k120_tv(raw, 0x09, 4, 0);
    CHECK(ps5_edid_parse(raw, sizeof(raw), &e) == 0 && !ps5_hdmi_frl_supported(&e, 0));
    make_4k120_tv(raw, 0x09, 3, 1);
    CHECK(ps5_edid_parse(raw, sizeof(raw), &e) == 0 && !ps5_hdmi_frl_supported(&e, 0));

    /* 5. High-refresh TMDS manual timing on FLAVA3 (2560x1440@144 CVT-RB v2, hstart != 110) */
    {
        struct ps5_timing q144 = {586000, 2560, 2568, 2600, 2640, 1440, 1480, 1488, 1542, 1, 0};
        struct ps5_flava3_mode_x fx;
        CHECK(ps5_flava3_modex_for_timing(&q144, &fx) == 0);
        CHECK(fx.manual == 1 && fx.m.high_tmds == 1 && fx.m.reg7227[0] == 0x05);
    }

    /* 6. Issue #59: 2560x1440@120 must use PS5_BRIDGE_MANUAL (stage 2, vstart=83), NOT PS5_BRIDGE_UW3440 (vstart=39 -> 44-line shift) */
    {
        struct ps5_flava3_mode_x fx_id, fx_t;
        CHECK(ps5_display_modes[PS5_MODE_2560P120].recipe == PS5_BRIDGE_MANUAL);
        CHECK(ps5_flava3_modex_for(PS5_MODE_2560P120, &fx_id) == 0);
        CHECK(ps5_flava3_modex_for_timing(&ps5_display_modes[PS5_MODE_2560P120].t, &fx_t) == 0);
        CHECK(fx_id.manual == 1 && fx_id.m.uw_geometry == 0);
        CHECK(fx_id.m7042[2] == 83 && fx_id.m7042[3] == 0);
        CHECK(fx_id.m7078[0] == (uint8_t)(497u & 0xffu) && fx_id.m7078[1] == (uint8_t)(((497u >> 8) & 0xffu) | 0x80u));
        CHECK(memcmp(&fx_id, &fx_t, sizeof(fx_id)) == 0);
        /* Ultrawide 3440x1440 still uses uw_geometry (stage 14) */
        CHECK(ps5_flava3_modex_for(PS5_MODE_3440P60, &fx_id) == 0 && fx_id.m.uw_geometry == 1);
    }

    /* 7. DisplayID 1.3 Type I (0x03) and DisplayID 2.0 Type VII (0x22) high-refresh DTD parsing (3-block EDID: Base + CTA HF-VSDB 600MHz + DisplayID) */
    {
        uint8_t d13[384], d20[384];
        static const uint8_t hdr[8] = {0, 0xff, 0xff, 0xff, 0xff, 0xff, 0xff, 0};
        const struct ps5_timing t1440p60 = {241500, 2560, 2608, 2640, 2720, 1440, 1443, 1448, 1481, 1, 0};
        /* Build 2560x1440@144 (586000 kHz, hb=80, hf=8, hw=32, vb=102, vf=40, vw=8) in DisplayID 1.3 (10 kHz units) & 2.0 (1 kHz units) */
        memset(d13, 0, sizeof(d13));
        memcpy(d13, hdr, 8); d13[18] = 1; d13[19] = 4; d13[126] = 2;
        put_dtd(d13 + 54, &t1440p60);
        finish(d13);
        /* Block 1: CTA-861 with HDMI 2.0 HF-VSDB (600 MHz TMDS) */
        uint8_t *cta = d13 + 128; unsigned ci = 4;
        cta[0] = 2; cta[1] = 3; cta[3] = 0x40;
        { uint8_t v[] = {(3 << 5) | 7, 0x03, 0x0c, 0x00, 0x10, 0x00, 0x00, 60}; memcpy(cta + ci, v, 8); ci += 8; }
        { uint8_t v[] = {(3 << 5) | 7, 0xd8, 0x5d, 0xc4, 0x01, 120, 0x88, 0x00}; memcpy(cta + ci, v, 8); ci += 8; }
        cta[2] = (uint8_t)ci;
        finish(cta);
        /* Block 2: DisplayID 1.3 Type I (0x03) */
        uint8_t *x = d13 + 256;
        x[0] = 0x70; x[1] = 0x12; x[2] = 23; x[3] = 0x03; x[4] = 0; /* DisplayID 1.2/1.3 header */
        x[5] = 0x03; x[6] = 0x00; x[7] = 20; /* Type I Detailed Timing block, 1 descriptor */
        uint8_t *d = x + 8;
        unsigned p13 = 58600u - 1u; /* 10 kHz units, -1 */
        d[0] = p13 & 255; d[1] = (p13 >> 8) & 255; d[2] = (p13 >> 16) & 255; d[3] = 0;
        unsigned ha = 2560 - 1, hb = 80 - 1, hf = 8 - 1, hw = 32 - 1;
        unsigned va = 1440 - 1, vb = 102 - 1, vf = 40 - 1, vw = 8 - 1;
        d[4] = ha & 255; d[5] = ha >> 8; d[6] = hb & 255; d[7] = hb >> 8;
        d[8] = hf & 255; d[9] = (hf >> 8) | 0x80; d[10] = hw & 255; d[11] = hw >> 8;
        d[12] = va & 255; d[13] = va >> 8; d[14] = vb & 255; d[15] = vb >> 8;
        d[16] = vf & 255; d[17] = (vf >> 8); d[18] = vw & 255; d[19] = vw >> 8;
        { unsigned s = 0; for (int i = 1; i < 5 + 23; i++) s += x[i]; x[5 + 23] = (uint8_t)(-(int)s); }
        finish(x);
        CHECK(ps5_edid_parse(d13, sizeof(d13), &e) == 0);
        n = ps5_edid_candidates_ex(&e, c, 32, 0, 0);
        CHECK(has_mode(c, n, 2560, 1440, 144, &pref) && pref == 1 && c[0].t.h == 2560 && c[0].refresh_hz == 144);

        memcpy(d20, d13, sizeof(d20));
        x = d20 + 256;
        x[1] = 0x20; x[5] = 0x22; /* DisplayID 2.0 Type VII */
        d = x + 8;
        unsigned p20 = 586000u - 1u; /* 1 kHz units, -1 */
        d[0] = p20 & 255; d[1] = (p20 >> 8) & 255; d[2] = (p20 >> 16) & 255;
        { unsigned s = 0; for (int i = 1; i < 5 + 23; i++) s += x[i]; x[5 + 23] = (uint8_t)(-(int)s); }
        finish(x);
        CHECK(ps5_edid_parse(d20, sizeof(d20), &e) == 0);
        n = ps5_edid_candidates_ex(&e, c, 32, 0, 0);
        CHECK(has_mode(c, n, 2560, 1440, 144, &pref) && pref == 1 && c[0].t.h == 2560 && c[0].refresh_hz == 144);
    }

    /* 8. FRL packet builders */
    {
        struct ps5_hdmi_config cfg = { .converter = 2, .tmds_polarity = 0, .tmds_swap = 0, .dp_polarity = 0, .dp_swap = 0xe4 };
        struct ps5_hdmi_commands pkt;
        CHECK(ps5_flava3_frl_scdc_write_stopped_pkt(0x31, 0x00, &pkt) == 0 && pkt.used == 0x53);
        CHECK(ps5_flava3_frl_basic_video_pkt(&cfg, 118, 11, &pkt) == 0 && pkt.used > 40);
        CHECK(ps5_flava3_frl_video_sequence_pkt(118, &pkt) == 0 && pkt.used > 40);
    }

    printf("%s (%d failures)\n", failures ? "FAIL" : "PASS", failures);
    return failures != 0;
}
