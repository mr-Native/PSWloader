/* SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
 * UNTESTED ON HARDWARE - host unit test only (test_display_mode.c). See ps5-display-mode.h.
 * Pure C, no allocation, no hardware access: usable from HdmiProbeDxe, the platform BDS
 * library and a host test alike.
 */
#include "ps5-display-mode.h"
#include "flava3-manual.h"   /* stage F */

/* ---- the whitelist ----------------------------------------------------------------------
 * Every timing below is one PS5 Linux drove through FLAVA3 with a verified picture:
 *  1080p60/1080p120/2160p60/1440p60(241.5 MHz): isHdmiModeValid stock set
 *    (linux-vcn4/drivers/ps5/hdmi.c:1317-1327; ref linux.patch:12312-12329 isHdmiModeStock)
 *  3440x1440@60/@100: is_native_ultrawide_mode (hdmi.c:808-818), verified picture
 *    (ultrawide kernel evidence, NATIVE-SUCCESS.md).
 * Geometry of 1440p60 from the kprobe trace of the 3440 native mode,
 * of 2160p60 / 1080p from CTA-861 VIC 97 / 16 / 63 (cross-checked by the MSA captures). */
const struct ps5_mode_entry ps5_display_modes[PS5_MODE_COUNT] = {
    [PS5_MODE_1080P60]  = {{148500, 1920, 2008, 2052, 2200, 1080, 1084, 1089, 1125, 1, 1}, 16, PS5_BRIDGE_VIC,        60, "1920x1080@60 (VIC16)"},
    [PS5_MODE_1080P120] = {{297000, 1920, 2008, 2052, 2200, 1080, 1084, 1089, 1125, 1, 1}, 63, PS5_BRIDGE_VIC,       120, "1920x1080@120 (VIC63)"},
    [PS5_MODE_1440P60]  = {{241500, 2560, 2608, 2640, 2720, 1440, 1443, 1448, 1481, 1, 0},  0, PS5_BRIDGE_1440_STOCK, 60, "2560x1440@60 (241.5 MHz)"},
    [PS5_MODE_2160P60]  = {{594000, 3840, 4016, 4104, 4400, 2160, 2168, 2178, 2250, 1, 1}, 97, PS5_BRIDGE_VIC97,      60, "3840x2160@60 (VIC97)"},
    [PS5_MODE_3440P60]  = {{319750, 3440, 3488, 3520, 3600, 1440, 1443, 1453, 1481, 1, 0},  0, PS5_BRIDGE_UW3440,     60, "3440x1440@60 (319.75 MHz)"},
    [PS5_MODE_3440P100] = {{543500, 3440, 3488, 3520, 3600, 1440, 1443, 1453, 1510, 1, 0},  0, PS5_BRIDGE_UW3440,    100, "3440x1440@100 (543.5 MHz)"},
    /* Stage B: the 2560x1440@60 DTD of the UGREEN-UHD (from its EDID,
     * CTA block DTD 6a 5e 00 a0 a0 a0 29 50 30 20 25 00 b0 13 32 00 00 00): H 2560/2608/2640/2720,
     * V 1440/1442/1447/1481, 241.7 MHz, sync byte 0x00 -> -H/-V. PS5 Linux drove exactly this timing on that sink
     * (video=DP-1:2560x1440R@60 picks the EDID mode; linux-display-baseline-v171-full.json:
     * OTG_H_TOTAL 0xa9f, OTG_H_BLANK_START_END 0x700a70, OTG_V_TOTAL 0x5c8, OTG_V_BLANK_START_END 0x2705c7, all
     * reproduced by ps5_dcn201_otg_sync below). isHdmiModeValid accepts 241700 and the bridge recipe is the
     * 1440 stock one (hdmi.c:1318-1319, 893-896: 0x7227=04, 0x7070[5]=fb). */
    [PS5_MODE_2560P120] = {{497750, 2560, 2608, 2640, 2720, 1440, 1443, 1448, 1525, 1, 0}, 0, PS5_BRIDGE_MANUAL, 120, "2560x1440@120 (manual 497.75 MHz)"},   /* #59: PS5 Linux isManualMode (>340 MHz 1440p) */
    /* r5.13: UGREEN-UHD base-block DTD 2 (from its EDID): 178.2 MHz, H 1280/1390/1430/1650,
     * V 720/725/730/750, sync byte 0x1e -> +H/+V; the only mode above 60 Hz this sink offers. */
    [PS5_MODE_720P144]  = {{178200, 1280, 1390, 1430, 1650,  720,  725,  730,  750, 1, 1},  0, PS5_BRIDGE_MANUAL,   144, "1280x720@144 (manual 178.2 MHz)"},
    [PS5_MODE_1366P60]  = {{ 85500, 1366, 1436, 1579, 1792,  768,  771,  774,  798, 1, 1},  0, PS5_BRIDGE_MANUAL,    60, "1366x768@60 (manual 85.5 MHz)"},
    [PS5_MODE_UGREEN1440P60] = {{241700, 2560, 2608, 2640, 2720, 1440, 1442, 1447, 1481, 0, 0}, 0, PS5_BRIDGE_1440_STOCK, 60, "2560x1440@60 (UGREEN 241.7 MHz)"},
};

/* ---- EDID ---------------------------------------------------------------------------- */
/* The sink's sync polarity is not compared: the firmware drives the entry's own, PS5-Linux-proven timing and polarity,
 * and HDMI sinks lock to either polarity (e.g. a 2560x1440 monitor that lists the CVT-RB timings as -H/+V). */
/* r6.2.10: the clock may differ by one EDID step - a DTD stores it in 10 kHz units, some table entries were measured at
 * 1 kHz (e.g. a monitor's 2560x1440@120 at 497.76 MHz against the table's 497.75 MHz). */
static int same_timing(const struct ps5_timing *a, const struct ps5_timing *b) {
    uint32_t d = a->clock_khz > b->clock_khz ? a->clock_khz - b->clock_khz : b->clock_khz - a->clock_khz;
    return d <= 10u && a->h == b->h && a->hs == b->hs && a->he == b->he &&
           a->ht == b->ht && a->v == b->v && a->vs == b->vs && a->ve == b->ve && a->vt == b->vt;
}

/* ref linux.patch isHdmiModeStock: 2560x1440 at 241.5 or 241.7 MHz with CVT-RB horizontal timing (hstart 110) uses
 * FLAVA3's stock 1440p profile (0x7227=04); a 1440p60 DTD with different horizontal sync/blanking falls through to
 * setManualTimingFlava3 so the active image is not shifted horizontally on TVs (GitHub #42). */
static int stock_1440(const struct ps5_timing *t) {
    return t->h == 2560 && t->v == 1440 && (t->clock_khz == 241500 || t->clock_khz == 241700) &&
           t->ht == 2720 && t->hs == 2608 && t->he == 2640;
}

/* 18-byte detailed timing descriptor (VESA E-EDID 1.4 section 3.10.2). 0 = not a usable
 * progressive digital-separate-sync timing. */
static int decode_dtd(const uint8_t *b, struct ps5_timing *t) {
    unsigned clk = (unsigned)b[0] | ((unsigned)b[1] << 8);
    if (!clk) return 0;
    unsigned h = b[2] | ((b[4] >> 4) << 8), hb = b[3] | ((b[4] & 15) << 8);
    unsigned v = b[5] | ((b[7] >> 4) << 8), vb = b[6] | ((b[7] & 15) << 8);
    unsigned hf = b[8] | ((b[11] >> 6) << 8), hw = b[9] | (((b[11] >> 4) & 3) << 8);
    unsigned vf = (b[10] >> 4) | (((b[11] >> 2) & 3) << 4), vw = (b[10] & 15) | ((b[11] & 3) << 4);
    if (b[17] & 0x80) return 0;                 /* interlaced */
    /* Stage B: any sync type is accepted like Linux (drm_edid.c:3555-3558 only logs "composite sync not
     * supported"); polarity from bits 1/2 as Linux does (0x00 = -H/-V, e.g. the UGREEN 1440p DTDs). */
    if (!h || !v || !hb || !vb || !hw || !vw) return 0;
    t->clock_khz = clk * 10u;
    t->h = (uint16_t)h; t->hs = (uint16_t)(h + hf); t->he = (uint16_t)(h + hf + hw); t->ht = (uint16_t)(h + hb);
    t->v = (uint16_t)v; t->vs = (uint16_t)(v + vf); t->ve = (uint16_t)(v + vf + vw); t->vt = (uint16_t)(v + vb);
    t->hpos = (b[17] >> 1) & 1; t->vpos = (b[17] >> 2) & 1;
    return 1;
}

static void add_dtd(struct ps5_edid_info *o, const uint8_t *b) {
    struct ps5_timing t;
    if (o->dtd_count < PS5_EDID_INFO_MAX_DTD && decode_dtd(b, &t)) o->dtd[o->dtd_count++] = t;
}

static void parse_cta(struct ps5_edid_info *o, const uint8_t *x) {
    unsigned d = x[2];                         /* 0: neither DTDs nor data blocks */
    if (x[3] & 0x10) o->cta_ycbcr422 = 1;      /* CTA-861 byte 3 bit 4: YCbCr 4:2:2 support */
    if (d < 4 || d > 127) return;
    unsigned blocks_end = x[1] >= 3 ? d : 4;   /* data blocks exist from CTA revision 3 */
    for (unsigned i = 4; i < blocks_end;) {
        unsigned tag = x[i] >> 5, len = x[i] & 31;
        const uint8_t *p = x + i + 1;
        if (i + 1 + len > blocks_end) break;
        if (tag == 2) {                                   /* Video Data Block: SVDs */
            for (unsigned k = 0; k < len && o->vic_count < PS5_EDID_INFO_MAX_VIC; k++) {
                uint8_t s = p[k];
                o->vic[o->vic_count++] = (s >= 129 && s <= 192) ? (uint8_t)(s & 0x7f) : s;
            }
        } else if (tag == 3 && len >= 3) {                /* Vendor Specific Data Block */
            if (p[0] == 0x03 && p[1] == 0x0c && p[2] == 0x00) {
                o->hdmi_vsdb = 1;
                if (len >= 7 && p[6]) o->max_tmds_khz = (uint32_t)p[6] * 5000u;
            } else if (p[0] == 0xd8 && p[1] == 0x5d && p[2] == 0xc4 && len >= 6) {
                o->hf_vsdb = 1;
                o->hf_max_tmds_khz = (uint32_t)p[4] * 5000u;
                o->scdc = (p[5] >> 7) & 1;
                if (len >= 7 && (p[6] >> 4) > o->hf_max_frl) o->hf_max_frl = p[6] >> 4;
            }
        } else if (tag == 7 && len >= 7 && p[0] == 0x79) { /* HF-SCDB (HDMI 2.1 Sink Cap Data Block) */
            o->hf_vsdb = 1;
            if ((uint32_t)p[4] * 5000u > o->hf_max_tmds_khz) o->hf_max_tmds_khz = (uint32_t)p[4] * 5000u;
            if ((p[5] >> 7) & 1) o->scdc = 1;
            if ((p[6] >> 4) > o->hf_max_frl) o->hf_max_frl = p[6] >> 4;
        }
        i += 1 + len;
    }
    for (unsigned off = d; off + 18 <= 127; off += 18) {
        if (!(x[off] | x[off + 1])) break;
        add_dtd(o, x + off);
    }
}

static void parse_displayid(struct ps5_edid_info *o, const uint8_t *x) {
    /* VESA DisplayID 1.3 (Type I = 0x03, 10 kHz clock) & 2.0 (Type VII = 0x22, 1 kHz clock) extension block (x[0] == 0x70). */
    unsigned sec_len = x[2];
    if (sec_len < 3 || 5 + sec_len > 127) return;
    unsigned sum = 0;
    for (unsigned i = 1; i < 6 + sec_len; i++) sum += x[i];
    if (sum & 255) return;
    unsigned end = 5 + sec_len;
    for (unsigned i = 5; i + 3 <= end;) {
        unsigned tag = x[i], len = x[i + 2];
        const uint8_t *p = x + i + 3;
        if (i + 3 + len > end) break;
        if (tag == 0x03 || tag == 0x22) {
            for (unsigned off = 0; off + 20 <= len && o->dtd_count < PS5_EDID_INFO_MAX_DTD; off += 20) {
                const uint8_t *d = p + off;
                if (d[3] & 0x10) continue; /* interlaced */
                uint32_t raw_clk = (uint32_t)d[0] | ((uint32_t)d[1] << 8) | ((uint32_t)d[2] << 16);
                uint32_t clk_khz = (tag == 0x03) ? (raw_clk + 1u) * 10u : (raw_clk + 1u);
                unsigned h  = 1u + ((unsigned)d[4]  | ((unsigned)d[5]  << 8));
                unsigned hb = 1u + ((unsigned)d[6]  | ((unsigned)d[7]  << 8));
                unsigned hf = 1u + ((unsigned)d[8]  | (((unsigned)d[9] & 0x7fu) << 8));
                unsigned hw = 1u + ((unsigned)d[10] | ((unsigned)d[11] << 8));
                unsigned v  = 1u + ((unsigned)d[12] | ((unsigned)d[13] << 8));
                unsigned vb = 1u + ((unsigned)d[14] | ((unsigned)d[15] << 8));
                unsigned vf = 1u + ((unsigned)d[16] | (((unsigned)d[17] & 0x7fu) << 8));
                unsigned vw = 1u + ((unsigned)d[18] | ((unsigned)d[19] << 8));
                if (!h || !v || !hb || !vb || !hw || !vw || h + hb > 65535 || v + vb > 65535) continue;
                struct ps5_timing t;
                t.clock_khz = clk_khz;
                t.h = (uint16_t)h; t.hs = (uint16_t)(h + hf); t.he = (uint16_t)(h + hf + hw); t.ht = (uint16_t)(h + hb);
                t.v = (uint16_t)v; t.vs = (uint16_t)(v + vf); t.ve = (uint16_t)(v + vf + vw); t.vt = (uint16_t)(v + vb);
                t.hpos = (d[9] >> 7) & 1; t.vpos = (d[17] >> 7) & 1;
                o->dtd[o->dtd_count++] = t;
            }
        }
        i += 3 + len;
    }
}

unsigned ps5_edid_ext_blocks(const uint8_t *edid, unsigned bytes) {
    if (!edid || bytes < 128u) return 0u;
    if (edid[126] && bytes >= 256u) {
        const uint8_t *cta = edid + 128u;
        /* HDMI 2.1 §10.3.6 HF-EEODB: first CTA block data collection tag 7, length >= 2, ext tag 0x78. */
        if (cta[0] == 0x02u && cta[1] >= 3u && cta[2] >= 7u &&
            (cta[4] >> 5) == 7u && (cta[4] & 0x1fu) >= 2u &&
            cta[5] == 0x78u && cta[6]) {
            return cta[6];
        }
    }
    return edid[126];
}

int ps5_edid_parse(const uint8_t *edid, unsigned bytes, struct ps5_edid_info *out) {
    static const uint8_t header[8] = {0, 0xff, 0xff, 0xff, 0xff, 0xff, 0xff, 0};
    uint8_t b0[128];
    for (unsigned i = 0; i < sizeof(*out); i++) ((uint8_t *)out)[i] = 0;
    if (!edid || bytes < 128 || bytes % 128) return -1;
    for (unsigned i = 0; i < 128; i++) b0[i] = edid[i];
    out->raw_byte0 = b0[0];
    /* PS5 quirk (hdmi.c:1341-1351 fix_edid; ref linux.patch:12712 "byte 0: HDCP 2.2 in bit 0,
     * trained FRL rate in bits 3:1"): byte 0 is not the header, so clear it and recompute. */
    if (b0[0] != 0) {
        unsigned sum = 0;
        b0[0] = 0;
        for (unsigned i = 0; i < 127; i++) sum += b0[i];
        b0[127] = (uint8_t)(-(int)sum);
    }
    for (unsigned i = 0; i < 8; i++) if (b0[i] != header[i]) return -1;
    unsigned sum = 0;
    for (unsigned i = 0; i < 128; i++) sum += b0[i];
    if (sum & 255) return -1;
    out->valid = 1;
    out->blocks = 1u + ps5_edid_ext_blocks(edid, bytes);
    if (out->blocks > bytes / 128) out->blocks = bytes / 128;
    for (unsigned i = 0; i < 3; i++) out->est_timings[i] = b0[35 + i];
    for (unsigned i = 0; i < 16; i++) out->std_timings[i] = b0[38 + i];
    for (unsigned off = 54; off <= 108; off += 18) {
        const uint8_t *d = b0 + off;
        if (!d[0] && !d[1] && !d[2] && d[3] == 0xfdu) {
            /* EDID Monitor Range Limits descriptor (0xFD): max vertical rate + max pixel clock (10 MHz steps) */
            unsigned vmax = (unsigned)d[6] + ((d[4] & 0x02u) ? 255u : 0u);
            if (vmax > out->range_max_vrate) out->range_max_vrate = (uint16_t)vmax;
            if (d[9] && d[9] != 0xffu) {
                uint32_t pclk = (uint32_t)d[9] * 10000u;
                if (pclk > out->range_max_pclk_khz) out->range_max_pclk_khz = pclk;
            }
            continue;
        }
        unsigned before = out->dtd_count;
        add_dtd(out, d);
        if (off == 54 && out->dtd_count > before) out->has_preferred = 1;
    }
    for (unsigned blk = 1; blk < out->blocks; blk++) {
        const uint8_t *x = edid + 128 * blk;
        unsigned s = 0;
        for (unsigned i = 0; i < 128; i++) s += x[i];
        if (s & 255) continue;                     /* skip a corrupt extension, keep the base */
        if (x[0] == 0x02) parse_cta(out, x);
        else if (x[0] == 0x70) parse_displayid(out, x);
    }
    return 0;
}

/* ---- selection ----------------------------------------------------------------------- */
static uint32_t sink_tmds_limit(const struct ps5_edid_info *e) {
    /* ref linux.patch:12521-12526: 165 MHz without HDMI VSDB; above 340 MHz SCDC + scrambling.
     * HDMI 1.4b §8.3.2: an HDMI VSDB that omits optional Max_TMDS_Clock (0, e.g. LG 27MR400-B #84)
     * must not cap the sink's own explicit DTDs or Monitor Range Limits (0xFD) below 340 MHz. */
    uint32_t limit = e->hdmi_vsdb && e->max_tmds_khz ? e->max_tmds_khz : 165000u;
    if (e->hdmi_vsdb && !e->max_tmds_khz) {
        uint32_t adv = e->range_max_pclk_khz;
        for (unsigned i = 0; i < e->dtd_count; i++)
            if (e->dtd[i].clock_khz > adv) adv = e->dtd[i].clock_khz;
        if (adv > 340000u) adv = 340000u;
        if (adv > limit) limit = adv;
    }
    if (e->hf_vsdb && e->hf_max_tmds_khz > limit) limit = e->hf_max_tmds_khz;
    return limit;
}

int ps5_display_offered(const struct ps5_edid_info *e, enum ps5_mode_id id) {
    if (!e || !e->valid || (unsigned)id >= PS5_MODE_COUNT) return 0;
    const struct ps5_mode_entry *m = &ps5_display_modes[id];
    int offered = 0;
    for (unsigned i = 0; i < e->dtd_count && !offered; i++)
        offered = same_timing(&e->dtd[i], &m->t) ||
                  (id == PS5_MODE_1440P60 && stock_1440(&e->dtd[i]) && e->dtd[i].clock_khz == 241500u);
    for (unsigned i = 0; i < e->vic_count && !offered && m->vic; i++) offered = e->vic[i] == m->vic;
    if (!offered) return 0;
    if (m->t.clock_khz > sink_tmds_limit(e)) return 0;
    if (m->t.clock_khz > 340000u && !(e->hf_vsdb && e->scdc)) return 0;
    return 1;
}

static enum ps5_mode_id select_mode(const struct ps5_edid_info *e, unsigned max_hz, uint32_t replay_mask,
                                    int native_first) {
    int best = -1;
    replay_mask |= 1u << PS5_MODE_1080P60;
    if (!e || !e->valid) return PS5_MODE_1080P60;
    for (int pass = native_first ? 0 : 2; pass < 3 && best < 0; pass++) {
        for (int id = 0; id < PS5_MODE_COUNT; id++) {
            const struct ps5_mode_entry *m = &ps5_display_modes[id];
            if (!(replay_mask & (1u << id)) || (max_hz && m->refresh_hz > max_hz)) continue;
            if (!ps5_display_offered(e, (enum ps5_mode_id)id)) continue;
            if (pass == 0) {      /* the panel's exact native resolution first */
                if (!e->has_preferred || m->t.h != e->dtd[0].h || m->t.v != e->dtd[0].v) continue;
                if (best < 0 || m->refresh_hz > ps5_display_modes[best].refresh_hz) best = id;
            } else {              /* pass 1: largest mode fitting inside native size (ps5-linux b33e7c53); pass 2: any */
                if (pass == 1 && (!e->has_preferred || m->t.h > e->dtd[0].h || m->t.v > e->dtd[0].v)) continue;
                if (best < 0) { best = id; continue; }
                const struct ps5_mode_entry *b = &ps5_display_modes[best];
                uint32_t am = (uint32_t)m->t.h * m->t.v, ab = (uint32_t)b->t.h * b->t.v;
                if (am > ab || (am == ab && m->refresh_hz > b->refresh_hz)) best = id;
            }
        }
    }
    return best < 0 ? PS5_MODE_1080P60 : (enum ps5_mode_id)best;
}

enum ps5_mode_id ps5_display_select(const struct ps5_edid_info *e, unsigned max_hz, uint32_t replay_mask) {
    return select_mode(e, max_hz, replay_mask, 1);
}

enum ps5_mode_id ps5_display_select_largest(const struct ps5_edid_info *e, unsigned max_hz, uint32_t replay_mask) {
    return select_mode(e, max_hz, replay_mask, 0);
}

enum ps5_mode_id ps5_display_select_fastest(const struct ps5_edid_info *e, unsigned max_hz, uint32_t replay_mask) {
    int best = -1;
    replay_mask |= 1u << PS5_MODE_1080P60;
    if (!e || !e->valid) return PS5_MODE_1080P60;
    for (int id = 0; id < PS5_MODE_COUNT; id++) {
        const struct ps5_mode_entry *m = &ps5_display_modes[id];
        if (!(replay_mask & (1u << id)) || (max_hz && m->refresh_hz > max_hz)) continue;
        if (!ps5_display_offered(e, (enum ps5_mode_id)id)) continue;
        if (best < 0) { best = id; continue; }
        const struct ps5_mode_entry *b = &ps5_display_modes[best];
        if (m->refresh_hz != b->refresh_hz) { if (m->refresh_hz > b->refresh_hz) best = id; continue; }
        int mn = e->has_preferred && m->t.h == e->dtd[0].h && m->t.v == e->dtd[0].v;
        int bn = e->has_preferred && b->t.h == e->dtd[0].h && b->t.v == e->dtd[0].v;
        if (mn != bn) { if (mn) best = id; continue; }
        if ((uint32_t)m->t.h * m->t.v > (uint32_t)b->t.h * b->t.v) best = id;
    }
    return best < 0 ? PS5_MODE_1080P60 : (enum ps5_mode_id)best;
}

/* r5.21 (refresh=max, policy 2): the highest refresh at the NATIVE resolution (ps5_display_select without a limit);
 * only if that is not above 60 Hz, the highest refresh offered at all (ps5_display_select_fastest). Dell S3422DWG:
 * 3440x1440@100 (native) instead of 2560x1440@120; UGREEN (native 1080p only at 60): 720p144 as before. */
enum ps5_mode_id ps5_display_select_refresh_max(const struct ps5_edid_info *e, uint32_t replay_mask) {
    enum ps5_mode_id id = ps5_display_select(e, 0, replay_mask);
    if (ps5_display_modes[id].refresh_hz > 60) return id;
    return ps5_display_select_fastest(e, 0, replay_mask);
}

/* r5.27 (setting resolution=, ps5-settings.h v1.10): the settings choice of a mode, 1..PS5_DISPLAY_CHOICES (the order
 * of ps5_set_res), 0 = the mode is not a selectable choice. Two entries can share a choice (2560x1440@60 stock VIC timing and
 * the UGREEN DTD); then the first offered one with a replay wins. */
static const struct { uint16_t h, v, hz; } ps5_choices[PS5_DISPLAY_CHOICES + 1] = {
    {0, 0, 0}, {1920, 1080, 60}, {1920, 1080, 120}, {2560, 1440, 60}, {2560, 1440, 120},
    {3440, 1440, 60}, {3440, 1440, 100}, {3840, 2160, 60}, {1280, 720, 144}, {1366, 768, 60} };

unsigned ps5_display_choice_of(enum ps5_mode_id id) {
    if ((unsigned)id >= PS5_MODE_COUNT) return 0;
    const struct ps5_mode_entry *m = &ps5_display_modes[id];
    for (unsigned c = 1; c <= PS5_DISPLAY_CHOICES; c++)
        if (ps5_choices[c].h == m->t.h && ps5_choices[c].v == m->t.v && ps5_choices[c].hz == m->refresh_hz) return c;
    return 0;
}

int ps5_display_select_choice(const struct ps5_edid_info *e, unsigned choice, uint32_t replay_mask, enum ps5_mode_id *out) {
    replay_mask |= 1u << PS5_MODE_1080P60;
    if (!e || !e->valid || choice < 1 || choice > PS5_DISPLAY_CHOICES) return 0;
    for (int id = 0; id < PS5_MODE_COUNT; id++) {
        if (!(replay_mask & (1u << id)) || ps5_display_choice_of((enum ps5_mode_id)id) != choice) continue;
        if (!ps5_display_offered(e, (enum ps5_mode_id)id)) continue;
        if (out) *out = (enum ps5_mode_id)id;
        return 1;
    }
    return 0;
}

uint32_t ps5_display_choice_mask(const struct ps5_edid_info *e, uint32_t replay_mask) {
    uint32_t mask = 0;
    for (unsigned c = 1; c <= PS5_DISPLAY_CHOICES; c++) if (ps5_display_select_choice(e, c, replay_mask, 0)) mask |= 1u << c;
    return mask;
}

/* ---- DCN values ---------------------------------------------------------------------- */
int ps5_dcn201_otg_sync(const struct ps5_timing *t, struct ps5_dcn201_register_write out[10]) {
    if (!t || !out || t->hs <= t->h || t->he <= t->hs || t->ht <= t->he ||
        t->vs <= t->v || t->ve <= t->vs || t->vt <= t->ve || t->ht > 0x8000 || t->vt > 0x8000) return -1;
    /* optc1_program_timing: blank_start = total - front porch, blank_end = blank_start - active,
     * sync A from 0 to sync width, polarity bit = 1 for negative. */
    uint32_t hbs = t->ht - (t->hs - t->h), hbe = hbs - t->h;
    uint32_t vbs = t->vt - (t->vs - t->v), vbe = vbs - t->v;
    const struct ps5_dcn201_register_write w[10] = {
        {0x13fa8, 0x7fff, (uint32_t)t->ht - 1},                      /* OTG_H_TOTAL */
        {0x13fb0, 0x7fff7fff, (uint32_t)(t->he - t->hs) << 16},      /* OTG_H_SYNC_A */
        {0x13fac, 0x7fff7fff, (hbe << 16) | hbs},                    /* OTG_H_BLANK_START_END */
        {0x13fb4, 0x1, t->hpos ? 0u : 1u},                           /* OTG_H_SYNC_A_CNTL.POL */
        {0x13fbc, 0x7fff, (uint32_t)t->vt - 1},                      /* OTG_V_TOTAL */
        {0x13fc4, 0x7fff, (uint32_t)t->vt - 1},                      /* OTG_V_TOTAL_MAX */
        {0x13fc0, 0x7fff, (uint32_t)t->vt - 1},                      /* OTG_V_TOTAL_MIN */
        {0x13fdc, 0x7fff7fff, (uint32_t)(t->ve - t->vs) << 16},      /* OTG_V_SYNC_A */
        {0x13fd8, 0x7fff7fff, (vbe << 16) | vbs},                    /* OTG_V_BLANK_START_END */
        {0x13fe0, 0x1, t->vpos ? 0u : 1u},                           /* OTG_V_SYNC_A_CNTL.POL */
    };
    for (unsigned i = 0; i < 10; i++) out[i] = w[i];
    return 0;
}

void ps5_dp_msa(const struct ps5_timing *t, uint32_t out[4]) {
    out[0] = ((uint32_t)t->ht << 16) | t->vt;
    out[1] = ((uint32_t)(t->ht - t->hs) << 16) | (uint32_t)(t->vt - t->vs);
    out[2] = ((uint32_t)((t->he - t->hs) | (t->hpos ? 0 : 0x8000)) << 16) |
             (uint32_t)((t->ve - t->vs) | (t->vpos ? 0 : 0x8000));
    out[3] = ((uint32_t)t->h << 16) | t->v;
}

uint32_t ps5_dp_vid_m(uint32_t clock_khz) {
    return (uint32_t)((32768ull * clock_khz + 405000ull) / 810000ull);
}

uint32_t ps5_vtg0_vcount_init(const struct ps5_timing *t) {
    return (uint32_t)(t->vt - (t->vs - t->v));                  /* vertical blank start */
}

uint32_t ps5_vtg0_fp2(const struct ps5_timing *t, unsigned vstartup) {
    /* optc1_program_timing: asic_blank_end = vtotal - vsync_start; line_start = blank_end -
     * vstartup + 1; fp2 = -line_start if negative. 1080p: 43 - 41 - 1 = 1 (= dcn201-timing.c:101). */
    unsigned blank_end = (unsigned)(t->vt - t->vs);
    return vstartup > blank_end + 1 ? vstartup - blank_end - 1 : 0;
}

/* ---- FLAVA3 values (verbatim from hdmi.c / ultrawide patch) --------------------------- */
int ps5_flava3_mode_for(enum ps5_mode_id id, struct ps5_flava3_mode *o) {
    if (!o || (unsigned)id >= PS5_MODE_COUNT) return -1;
    const struct ps5_mode_entry *m = &ps5_display_modes[id];
    for (unsigned i = 0; i < sizeof(*o); i++) ((uint8_t *)o)[i] = 0;
    o->high_tmds = m->t.clock_khz > 340000u;                    /* is_high_tmds_rate, hdmi.c:861-864 */
    switch (m->recipe) {
    case PS5_BRIDGE_VIC:                                        /* hdmi.c:884-887 */
        o->reg7227[0] = m->vic; o->reg7070[0] = m->vic; o->reg7070[1] = m->vic;
        break;
    case PS5_BRIDGE_1440_STOCK:                                 /* hdmi.c:893-896 */
        o->reg7227[0] = 0x04; o->reg7070[5] = 0xfb;
        break;
    case PS5_BRIDGE_VIC97:                                      /* hdmi.c:897-900, 938-941 */
        o->reg7227[0] = 0x06; o->vic97_mask = 1;
        break;
    case PS5_BRIDGE_UW3440: {                                   /* hdmi.c:117-125, 820-858 */
        /* stage F: the stage-14 geometry is computed from the timing with PS5 Linux
         * setManualTimingFlava3 (flava3-manual.h); for 3440x1440@60/@100 this yields exactly the former constants
         * (host test), so any +H/-V timing that keeps hstart 110 and 1440 lines can use this proven path. */
        struct flava3_manual mt;
        if (flava3_manual_build(m->t.h, m->t.hs, m->t.he, m->t.ht, m->t.v, m->t.vs, m->t.ve, m->t.vt, m->t.clock_khz,
                                m->t.hpos, m->t.vpos, &mt) || mt.r7042[0] != 0x6e || mt.r7042[1] != 0x00 ||
            mt.r7042[6] != 0x9f || mt.r7042[7] != 0x05) return -1;   /* hstart/height must match the profile */
        o->reg7227[0] = 0x05; o->reg7070[5] = 0xfb;
        o->uw_geometry = 1;
        o->uw_vstart[0] = mt.r7042[2]; o->uw_vstart[1] = mt.r7042[3];
        o->uw_vtotal[0] = (uint8_t)m->t.vt; o->uw_vtotal[1] = (uint8_t)(m->t.vt >> 8);
        for (unsigned i = 0; i < 11; i++) o->uw_counters[i] = mt.r7063[i];
        o->uw_counters[11] = (uint8_t)m->t.vt; o->uw_counters[12] = (uint8_t)(m->t.vt >> 8);
        o->uw_width[0] = mt.r7042[4]; o->uw_width[1] = mt.r7042[5];
        break;
    }
    case PS5_BRIDGE_MANUAL:                                     /* hdmi.c setHdmiBasicVideoConfigFlava3 "manual" */
        o->reg7227[0] = 0x05;
        break;
    default:
        return -1;
    }
    return 0;
}

int ps5_flava3_modex_for(enum ps5_mode_id id, struct ps5_flava3_mode_x *o) {
    if (!o || ps5_flava3_mode_for(id, &o->m)) return -1;
    const struct ps5_mode_entry *m = &ps5_display_modes[id];
    struct flava3_manual mt;
    o->manual = 0;
    o->clear_scdc = 0;
    for (unsigned i = 0; i < 8; i++) o->m7042[i] = 0;
    for (unsigned i = 0; i < 11; i++) o->m7063[i] = 0;
    o->m7078[0] = o->m7078[1] = 0;
    if (m->recipe != PS5_BRIDGE_MANUAL) return 0;
    /* PS5 Linux takes the manual path only for +H/-V (isManualTiming); the written bytes do not depend on the
     * polarity. r5.13 deliberately builds them for this +H/+V DTD (test variant); DCN OTG and DP MSA carry the real
     * +H/+V. Whether the bridge output then has the sink's polarity is one of the things the test shows. */
    if (flava3_manual_build(m->t.h, m->t.hs, m->t.he, m->t.ht, m->t.v, m->t.vs, m->t.ve, m->t.vt, m->t.clock_khz,
                            1, 0, &mt)) return -1;
    o->manual = 1;
    for (unsigned i = 0; i < 8; i++) o->m7042[i] = mt.r7042[i];
    for (unsigned i = 0; i < 11; i++) o->m7063[i] = mt.r7063[i];
    o->m7078[0] = mt.r7078[0]; o->m7078[1] = mt.r7078[1];
    return 0;
}

/* ---- any timing (see ps5-display-mode.h) ------------------------------------------------- */
/* CTA-861 progressive video formats (full timing geometry so every progressive VIC advertised in an EDID
 * CTA Video Data Block can be expanded directly, matching Linux drm_edid.c edid_cea_modes_1[]). */
static const struct { uint8_t vic; struct ps5_timing t; } ps5_cea[] = {
    {  1, {  25175,  640,  656,  752,  800,  480,  490,  492,  525, 0, 0} },
    {  2, {  27000,  720,  736,  798,  858,  480,  489,  495,  525, 0, 0} },
    {  3, {  27000,  720,  736,  798,  858,  480,  489,  495,  525, 0, 0} },
    {  4, {  74250, 1280, 1390, 1430, 1650,  720,  725,  730,  750, 1, 1} },
    { 16, { 148500, 1920, 2008, 2052, 2200, 1080, 1084, 1089, 1125, 1, 1} },
    { 17, {  27000,  720,  732,  796,  864,  576,  581,  586,  625, 0, 0} },
    { 18, {  27000,  720,  732,  796,  864,  576,  581,  586,  625, 0, 0} },
    { 19, {  74250, 1280, 1720, 1760, 1980,  720,  725,  730,  750, 1, 1} },
    { 31, { 148500, 1920, 2448, 2492, 2640, 1080, 1084, 1089, 1125, 1, 1} },
    { 32, {  74250, 1920, 2558, 2602, 2750, 1080, 1084, 1089, 1125, 1, 1} },
    { 33, {  74250, 1920, 2448, 2492, 2640, 1080, 1084, 1089, 1125, 1, 1} },
    { 34, {  74250, 1920, 2008, 2052, 2200, 1080, 1084, 1089, 1125, 1, 1} },
    { 41, { 148500, 1280, 1720, 1760, 1980,  720,  725,  730,  750, 1, 1} },
    { 47, { 148500, 1280, 1390, 1430, 1650,  720,  725,  730,  750, 1, 1} },
    { 60, {  59400, 1280, 3040, 3080, 3300,  720,  725,  730,  750, 1, 1} },
    { 61, {  74250, 1280, 3700, 3740, 3960,  720,  725,  730,  750, 1, 1} },
    { 62, {  74250, 1280, 3040, 3080, 3300,  720,  725,  730,  750, 1, 1} },
    { 63, { 297000, 1920, 2008, 2052, 2200, 1080, 1084, 1089, 1125, 1, 1} },
    { 64, { 297000, 1920, 2448, 2492, 2640, 1080, 1084, 1089, 1125, 1, 1} },
    { 93, { 297000, 3840, 5116, 5204, 5500, 2160, 2168, 2178, 2250, 1, 1} },
    { 94, { 297000, 3840, 4896, 4984, 5280, 2160, 2168, 2178, 2250, 1, 1} },
    { 95, { 297000, 3840, 4016, 4104, 4400, 2160, 2168, 2178, 2250, 1, 1} },
    { 96, { 594000, 3840, 4896, 4984, 5280, 2160, 2168, 2178, 2250, 1, 1} },
    { 97, { 594000, 3840, 4016, 4104, 4400, 2160, 2168, 2178, 2250, 1, 1} },
    {117, {1188000, 3840, 4896, 4984, 5280, 2160, 2168, 2178, 2250, 1, 1} },
    {118, {1188000, 3840, 4016, 4104, 4400, 2160, 2168, 2178, 2250, 1, 1} },
    {119, {1188000, 3840, 4896, 4984, 5280, 2160, 2168, 2178, 2250, 1, 1} },
    {120, {1188000, 3840, 4016, 4104, 4400, 2160, 2168, 2178, 2250, 1, 1} },
};
uint8_t ps5_cea_vic_of(const struct ps5_timing *t) {
    if (!t) return 0;
    for (unsigned i = 0; i < sizeof(ps5_cea) / sizeof(ps5_cea[0]); i++) {
        uint32_t k = ps5_cea[i].t.clock_khz, d = t->clock_khz > k ? t->clock_khz - k : k - t->clock_khz;
        if (t->h == ps5_cea[i].t.h && t->v == ps5_cea[i].t.v && t->ht == ps5_cea[i].t.ht && t->vt == ps5_cea[i].t.vt &&
            d * 500u <= k) return ps5_cea[i].vic;       /* within 0.2 %: the 1000/1001 rates count as the same VIC */
    }
    return 0;
}

static const struct ps5_timing *cea_timing_for_vic(uint8_t vic) {
    for (unsigned i = 0; i < sizeof(ps5_cea) / sizeof(ps5_cea[0]); i++)
        if (ps5_cea[i].vic == vic) return &ps5_cea[i].t;
    return 0;
}

/* Pure-integer VESA CVT-RB v1 timing generator (matching Linux drm_cvt_mode(..., reduced=true)) for EDID Base
 * Standard Timings (bytes 38..53). Produces +H/-V reduced-blanking timings accepted directly by FLAVA3 manual mode. */
static int cvt_rb_timing(uint16_t h, uint16_t v, uint16_t hz, struct ps5_timing *t) {
    if (h < 640u || h > 3840u || (h & 7u) || v < 480u || v > 2160u || hz < 50u || hz > 240u) return 0;
    unsigned vsync = 10u;
    if ((uint32_t)v * 4u == (uint32_t)h * 3u) vsync = 4u;          /* 4:3  */
    else if ((uint32_t)v * 16u == (uint32_t)h * 9u) vsync = 5u;    /* 16:9 */
    else if ((uint32_t)v * 16u == (uint32_t)h * 10u) vsync = 6u;   /* 16:10 */
    else if ((uint32_t)v * 5u == (uint32_t)h * 4u) vsync = 7u;     /* 5:4  */
    else if ((uint32_t)v * 15u == (uint32_t)h * 9u) vsync = 7u;    /* 15:9 */
    /* Min vertical blank >= 460 us: hperiod_est_ns = (1e9 / hz - 460000) / v; vbi = ceil(460000 / hperiod_est_ns) */
    uint64_t frame_ns = 1000000000ull / hz;
    if (frame_ns <= 460000ull) return 0;
    uint64_t hperiod_ns = (frame_ns - 460000ull) / v;
    if (!hperiod_ns) return 0;
    unsigned vbi = (unsigned)((460000ull + hperiod_ns - 1ull) / hperiod_ns);
    if (vbi < vsync + 9u) vbi = vsync + 9u;                        /* 3 front porch + vsync + >=6 back porch */
    unsigned vt = (unsigned)v + vbi;
    unsigned ht = (unsigned)h + 160u;                              /* CVT-RB fixed 160 px HBlank (48 FP, 32 sync, 80 BP) */
    /* Pixel clock rounded down to 250 kHz step as specified by VESA CVT 1.1 */
    uint64_t clk_khz = ((uint64_t)ht * vt * hz) / 1000ull;
    clk_khz = (clk_khz / 250ull) * 250ull;
    if (clk_khz < 25000ull || clk_khz > 600000ull || ht > 0x8000u || vt > 0x8000u) return 0;
    t->clock_khz = (uint32_t)clk_khz;
    t->h = h; t->hs = (uint16_t)(h + 48u); t->he = (uint16_t)(h + 80u); t->ht = (uint16_t)ht;
    t->v = v; t->vs = (uint16_t)(v + 3u); t->ve = (uint16_t)(v + 3u + vsync); t->vt = (uint16_t)vt;
    t->hpos = 1; t->vpos = 0;
    return 1;
}

uint8_t ps5_hdmi_frl_selector(const struct ps5_timing *t) {
    uint8_t vic = ps5_cea_vic_of(t);
    if (vic == 117 || vic == 119) return 10;           /* 3840x2160@100 (990 MHz) */
    if (vic == 118 || vic == 120) return 11;           /* 3840x2160@120 (1188 MHz) */
    return 0;
}

int ps5_hdmi_frl_supported(const struct ps5_edid_info *e, uint8_t trained_frl_rate) {
    if (!e || !e->valid) return 0;
    uint8_t rate = trained_frl_rate ? trained_frl_rate : (uint8_t)((e->raw_byte0 >> 1) & 0x07u);
    return e->hf_max_frl >= 4 && e->cta_ycbcr422 && rate >= 4;
}

static int stock_recipe(const struct ps5_timing *t) {
    uint8_t vic = ps5_cea_vic_of(t);
    return vic == 16 || vic == 63 || vic == 97 || stock_1440(t);
}

int ps5_hdmi_mode_stock(const struct ps5_timing *t) { return t && stock_recipe(t); }

uint32_t ps5_display_stock_mask(void) {
    uint32_t m = 1u << PS5_MODE_1080P60;
    for (unsigned id = 0; id < PS5_MODE_COUNT; id++)
        if (stock_recipe(&ps5_display_modes[id].t)) m |= 1u << id;
    return m;
}

void ps5_drive_timing(const struct ps5_timing *t, struct ps5_timing *d) {
    *d = *t;
    if (!stock_recipe(t) && !ps5_hdmi_frl_selector(t)) { d->hpos = 1; d->vpos = 0; }
}

int ps5_flava3_modex_for_timing(const struct ps5_timing *t, struct ps5_flava3_mode_x *o) {
    struct flava3_manual mt;
    uint8_t vic;
    if (!t || !o) return -1;
    for (unsigned i = 0; i < sizeof(*o); i++) ((uint8_t *)o)[i] = 0;
    vic = ps5_cea_vic_of(t);
    o->m.high_tmds = t->clock_khz > 340000u;
    if (vic == 16 || vic == 63) { o->m.reg7227[0] = vic; o->m.reg7070[0] = vic; o->m.reg7070[1] = vic; return 0; }
    if (vic == 97) { o->m.reg7227[0] = 0x06; o->m.vic97_mask = 1; return 0; }
    if (stock_1440(t)) { o->m.reg7227[0] = 0x04; o->m.reg7070[5] = 0xfb; return 0; }
    if (ps5_hdmi_frl_selector(t)) return -1;            /* FRL modes (>600 MHz) use flava3-frl.c */
    if (flava3_manual_build(t->h, t->hs, t->he, t->ht, t->v, t->vs, t->ve, t->vt, t->clock_khz, 1, 0, &mt)) return -1;
    /* Keep the hardware-proven stage-14 geometry path for ultrawide 1440-line CVT-RB timings > 297 MHz (h > 2560,
     * hstart 110, 1440 lines), e.g. 3440x1440@60/@100. Standard 2560x1440@120/144 uses setManualTimingFlava3 in
     * stage 2 (matching PS5 Linux isManualMode, avoiding the 44-line vertical shift on TVs, GitHub #59). */
    if (t->h > 2560u && t->clock_khz > 297000u && mt.r7042[0] == 0x6e && mt.r7042[1] == 0x00 &&
        mt.r7042[6] == 0x9f && mt.r7042[7] == 0x05) {
        o->m.reg7227[0] = 0x05; o->m.reg7070[5] = 0xfb;
        o->m.uw_geometry = 1;
        o->m.uw_vstart[0] = mt.r7042[2]; o->m.uw_vstart[1] = mt.r7042[3];
        o->m.uw_vtotal[0] = (uint8_t)t->vt; o->m.uw_vtotal[1] = (uint8_t)(t->vt >> 8);
        for (unsigned i = 0; i < 11; i++) o->m.uw_counters[i] = mt.r7063[i];
        o->m.uw_counters[11] = (uint8_t)t->vt; o->m.uw_counters[12] = (uint8_t)(t->vt >> 8);
        o->m.uw_width[0] = mt.r7042[4]; o->m.uw_width[1] = mt.r7042[5];
        return 0;
    }
    /* Generic FLAVA3 manual timing up to 600 MHz TMDS (setManualTimingFlava3 in stage 2, with high_tmds + SCDC > 340 MHz):
     * unlocks 2560x1440@120/144, 1920x1080@100/144/165/240, 3840x2160@50, etc. */
    o->m.reg7227[0] = 0x05;
    o->manual = 1;
    for (unsigned i = 0; i < 8; i++) o->m7042[i] = mt.r7042[i];
    for (unsigned i = 0; i < 11; i++) o->m7063[i] = mt.r7063[i];
    o->m7078[0] = mt.r7078[0]; o->m7078[1] = mt.r7078[1];
    return 0;
}

static int sink_allows(const struct ps5_edid_info *e, uint32_t khz) {   /* the TMDS rule of ps5_display_offered */
    return khz <= sink_tmds_limit(e) && (khz <= 340000u || (e->hf_vsdb && e->scdc));
}

unsigned ps5_edid_candidates_ex(const struct ps5_edid_info *e, struct ps5_mode_candidate *out, unsigned max,
                                unsigned bridge, uint8_t trained_frl_rate) {
    /* VESA DMT Established Timings I/II (EDID base bytes 35..36) matching Linux drm_edid.c edid_est_modes[]. */
    static const struct { uint8_t byte, mask; struct ps5_timing t; } est_dmt[] = {
        {1, 0x01, {135000, 1280, 1296, 1440, 1688, 1024, 1025, 1028, 1066, 1, 1}}, /* 1280x1024@75 */
        {1, 0x02, { 78750, 1024, 1040, 1136, 1312,  768,  769,  772,  800, 1, 1}}, /* 1024x768@75  */
        {1, 0x04, { 75000, 1024, 1048, 1184, 1328,  768,  771,  777,  806, 0, 0}}, /* 1024x768@70  */
        {1, 0x08, { 65000, 1024, 1048, 1184, 1344,  768,  771,  777,  806, 0, 0}}, /* 1024x768@60  */
        {1, 0x40, { 49500,  800,  816,  896, 1056,  600,  601,  604,  625, 1, 1}}, /* 800x600@75   */
        {1, 0x80, { 50000,  800,  856,  976, 1040,  600,  637,  643,  666, 1, 1}}, /* 800x600@72   */
        {0, 0x01, { 40000,  800,  840,  968, 1056,  600,  601,  605,  628, 1, 1}}, /* 800x600@60   */
        {0, 0x04, { 31500,  640,  656,  720,  840,  480,  481,  484,  500, 0, 0}}, /* 640x480@75   */
        {0, 0x08, { 31500,  640,  664,  704,  832,  480,  489,  492,  520, 0, 0}}, /* 640x480@72   */
        {0, 0x20, { 25175,  640,  656,  752,  800,  480,  490,  492,  525, 0, 0}}, /* 640x480@60   */
    };
    struct ps5_timing src[64];
    uint8_t src_synth[64];
    unsigned ns = 0, n = 0, best = 0;
    /* FLAVA3: trained rate may come from the PS5 EDID byte 0 quirk. VERDE (PS5 Slim): the
     * bridge is booted in TMDS, so FRL modes are offered only once ps5pwr reports an explicit
     * trained/assumed rate >= 4 (VerdeFrl enabled and the sink advertises FRL + YCbCr 4:2:2). */
    int frl_ok = (bridge == PS5_BRIDGE_VERDE)
                     ? (trained_frl_rate >= 4 && ps5_hdmi_frl_supported(e, trained_frl_rate))
                     : ps5_hdmi_frl_supported(e, trained_frl_rate);
    if (!e || !e->valid || !out) return 0;
    /* 1) EDID Base/CTA DTDs + DisplayID 1.3/2.0 timings (highest fidelity: panel's exact timings) */
    for (unsigned i = 0; i < e->dtd_count && ns < 64u; i++) { src[ns] = e->dtd[i]; src_synth[ns] = 0; ns++; }
    /* 2) All progressive CTA-861 VICs from Video Data Blocks (stock, TMDS, and FRL 4K100/4K120) */
    for (unsigned i = 0; i < e->vic_count && ns < 64u; i++) {
        uint8_t vic = e->vic[i];
        const struct ps5_timing *ct;
        if ((vic == 117 || vic == 118 || vic == 119 || vic == 120) && !frl_ok) continue;
        ct = cea_timing_for_vic(vic);
        if (ct) {
            /* Enforce EDID Monitor Range Limits V-max on synthetic CTA VICs (e.g. 60 Hz Philips 4K TV
             * with 0xFD max_vrate=62 Hz listing bogus CTA VIC 63 1080p120 -> black screen, GitHub #82). */
            if (e->range_max_vrate >= 50u) {
                uint64_t pixels = (uint64_t)ct->ht * ct->vt;
                uint32_t hz = pixels ? (uint32_t)(((uint64_t)ct->clock_khz * 1000ull + pixels / 2ull) / pixels) : 0u;
                if (hz > (uint32_t)e->range_max_vrate + 2u) continue;
            }
            src[ns] = *ct; src_synth[ns] = 0; ns++;
        }
    }
    /* Standard VESA DMT table matching Linux drm_edid.c drm_dmt_modes[] so EDID Standard Timings (bytes 38..53)
     * resolve to standard VESA DMT timings before falling back to CVT-RB (prevents non-standard 56 MHz 1024x768 etc.). */
    static const struct { uint16_t hz; struct ps5_timing t; } std_dmt[] = {
        {60, { 25175,  640,  656,  752,  800,  480,  490,  492,  525, 0, 0}},
        {72, { 31500,  640,  664,  704,  832,  480,  489,  492,  520, 0, 0}},
        {75, { 31500,  640,  656,  720,  840,  480,  481,  484,  500, 0, 0}},
        {85, { 36000,  640,  696,  752,  832,  480,  481,  484,  509, 0, 0}},
        {60, { 40000,  800,  840,  968, 1056,  600,  601,  605,  628, 1, 1}},
        {72, { 50000,  800,  856,  976, 1040,  600,  637,  643,  666, 1, 1}},
        {75, { 49500,  800,  816,  896, 1056,  600,  601,  604,  625, 1, 1}},
        {85, { 56250,  800,  832,  896, 1048,  600,  601,  604,  631, 1, 1}},
        {60, { 65000, 1024, 1048, 1184, 1344,  768,  771,  777,  806, 0, 0}},
        {70, { 75000, 1024, 1048, 1184, 1328,  768,  771,  777,  806, 0, 0}},
        {75, { 78750, 1024, 1040, 1136, 1312,  768,  769,  772,  800, 1, 1}},
        {85, { 94500, 1024, 1072, 1168, 1376,  768,  769,  772,  808, 1, 1}},
        {75, {108000, 1152, 1216, 1344, 1600,  864,  865,  868,  900, 1, 1}},
        {60, { 74250, 1280, 1390, 1430, 1650,  720,  725,  730,  750, 1, 1}},
        {60, { 83500, 1280, 1352, 1480, 1680,  800,  803,  809,  831, 0, 1}},
        {60, {108000, 1280, 1376, 1488, 1800,  960,  961,  964, 1000, 1, 1}},
        {60, {108000, 1280, 1328, 1440, 1688, 1024, 1025, 1028, 1066, 1, 1}},
        {75, {135000, 1280, 1296, 1440, 1688, 1024, 1025, 1028, 1066, 1, 1}},
        {60, { 85500, 1360, 1424, 1536, 1792,  768,  771,  777,  795, 1, 1}},
        {60, { 85500, 1366, 1436, 1579, 1792,  768,  771,  774,  798, 1, 1}},
        {60, {121750, 1400, 1488, 1632, 1864, 1050, 1053, 1057, 1089, 0, 1}},
        {60, {106500, 1440, 1520, 1672, 1904,  900,  903,  909,  934, 0, 1}},
        {60, {108000, 1600, 1624, 1704, 1800,  900,  901,  904, 1000, 1, 1}},
        {60, {162000, 1600, 1664, 1856, 2160, 1200, 1201, 1204, 1250, 1, 1}},
        {60, {146250, 1680, 1784, 1960, 2240, 1050, 1053, 1059, 1089, 0, 1}},
        {60, {148500, 1920, 2008, 2052, 2200, 1080, 1084, 1089, 1125, 1, 1}},
        {60, {154000, 1920, 1968, 2000, 2080, 1200, 1203, 1209, 1235, 1, 0}},
    };
    /* 3) EDID Base Standard Timings (bytes 38..53 -> VESA DMT first, then CVT-RB, matching Linux drm_edid.c) */
    for (unsigned i = 0; i < 8u && ns < 64u; i++) {
        uint8_t b0 = e->std_timings[i * 2u], b1 = e->std_timings[i * 2u + 1u];
        uint16_t h, v, hz;
        struct ps5_timing st;
        int found_dmt = 0;
        if ((b0 == 0x01 && b1 == 0x01) || (b0 == 0x00 && b1 == 0x00) || (b0 == 0x20 && b1 == 0x20)) continue;
        h = (uint16_t)(((unsigned)b0 + 31u) * 8u);
        hz = (uint16_t)((b1 & 0x3fu) + 60u);
        switch (b1 >> 6) {
        case 0: v = (uint16_t)((h * 10u) / 16u); break;            /* 16:10 (EDID 1.3+) */
        case 1: v = (uint16_t)((h * 3u) / 4u); break;              /* 4:3 */
        case 2: v = (uint16_t)((h * 4u) / 5u); break;              /* 5:4 */
        default: v = (uint16_t)((h * 9u) / 16u); break;            /* 16:9 */
        }
        for (unsigned d = 0; d < sizeof(std_dmt) / sizeof(std_dmt[0]); d++) {
            if (std_dmt[d].t.h == h && std_dmt[d].t.v == v && std_dmt[d].hz == hz) {
                src[ns] = std_dmt[d].t; src_synth[ns] = 1; ns++; found_dmt = 1; break;
            }
        }
        if (!found_dmt && cvt_rb_timing(h, v, hz, &st)) { src[ns] = st; src_synth[ns] = 1; ns++; }
    }
    /* 4) EDID Base Established Timings (bytes 35..36 -> standard VESA DMT) */
    for (unsigned i = 0; i < sizeof(est_dmt) / sizeof(est_dmt[0]) && ns < 64u; i++) {
        if (e->est_timings[est_dmt[i].byte] & est_dmt[i].mask) { src[ns] = est_dmt[i].t; src_synth[ns] = 1; ns++; }
    }
    for (unsigned i = 0; i < ns && n < max; i++) {
        struct ps5_timing d; struct ps5_flava3_mode_x fx; int dup = 0;
        const struct ps5_timing *t = &src[i];
        int is_frl = frl_ok && ps5_hdmi_frl_selector(t) != 0;
        uint16_t hz;
        if ((t->h & 1u) || t->clock_khz == 0 || t->ht > 0x8000u || t->vt > 0x8000u) continue;
        if (!is_frl && t->clock_khz > 600000u) continue;
        if (is_frl && t->clock_khz > 1200000u) continue;
        if ((unsigned long long)((t->h + 63u) / 64u * 64u) * 4ull * t->v > 0x2000000ull) continue;
        if (!is_frl) {
            if (!sink_allows(e, t->clock_khz) || (bridge != PS5_BRIDGE_VERDE && ps5_flava3_modex_for_timing(t, &fx))) continue;
        }
        ps5_drive_timing(t, &d);
        hz = (uint16_t)(((unsigned long long)t->clock_khz * 1000ull + (unsigned long long)t->ht * t->vt / 2u) /
                        ((unsigned long long)t->ht * t->vt));
        for (unsigned k = 0; k < n && !dup; k++) {
            if (same_timing(&out[k].t, &d) && out[k].t.hpos == d.hpos && out[k].t.vpos == d.vpos) dup = 1;
            else if (src_synth[i] && out[k].t.h == d.h && out[k].t.v == d.v &&
                     (unsigned)(out[k].refresh_hz > hz ? out[k].refresh_hz - hz : hz - out[k].refresh_hz) <= 1u) dup = 1;
        }
        if (dup) continue;
        out[n].t = d; out[n].vic = ps5_cea_vic_of(t); out[n].preferred = 0;
        out[n].refresh_hz = hz;
        n++;
    }
    /* Sort descending by: native resolution first, then area, then refresh_hz so the highest-refresh
     * native and FRL modes are never truncated by PS5_GEN_MAX / PS5_REAL_MODE_MAX. */
    for (unsigned i = 0; i < n; i++) {
        for (unsigned j = i + 1; j < n; j++) {
            int ni = e->has_preferred && out[i].t.h == e->dtd[0].h && out[i].t.v == e->dtd[0].v;
            int nj = e->has_preferred && out[j].t.h == e->dtd[0].h && out[j].t.v == e->dtd[0].v;
            uint32_t ai = (uint32_t)out[i].t.h * out[i].t.v, aj = (uint32_t)out[j].t.h * out[j].t.v;
            int swap = 0;
            if (nj != ni) swap = nj > ni;
            else if (aj != ai) swap = aj > ai;
            else if (out[j].refresh_hz != out[i].refresh_hz) swap = out[j].refresh_hz > out[i].refresh_hz;
            if (swap) { struct ps5_mode_candidate tmp = out[i]; out[i] = out[j]; out[j] = tmp; }
        }
    }
    /* Drop sub-60 Hz TV broadcast/cinema modes (50/30/25/24 Hz) when the same resolution already has
     * a >= 59 Hz mode: prevents Windows Display Settings from dropping to 50 Hz PAL overscan when
     * switching from a 59.95 Hz CVT-RB mode like 1440p60 to 1080p (GitHub #78) and frees generic
     * mode slots, while still preserving 4K@30Hz / 50Hz-only displays that lack a >= 59 Hz sibling. */
    {
        unsigned w = 0;
        for (unsigned i = 0; i < n; i++) {
            int drop = 0;
            if (out[i].refresh_hz < 59u) {
                for (unsigned j = 0; j < w; j++) {
                    if (out[j].t.h == out[i].t.h && out[j].t.v == out[i].t.v && out[j].refresh_hz >= 59u) {
                        drop = 1;
                        break;
                    }
                }
            }
            if (!drop) out[w++] = out[i];
        }
        n = w;
    }
    if (n) out[best].preferred = 1;
    return n;
}

unsigned ps5_edid_candidates_for(const struct ps5_edid_info *e, struct ps5_mode_candidate *out, unsigned max, unsigned bridge) {
    return ps5_edid_candidates_ex(e, out, max, bridge, 0);
}

unsigned ps5_edid_candidates(const struct ps5_edid_info *e, struct ps5_mode_candidate *out, unsigned max) {
    return ps5_edid_candidates_ex(e, out, max, 0, 0);
}
