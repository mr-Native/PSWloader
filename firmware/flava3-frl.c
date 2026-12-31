/* SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
 * Native HDMI 2.1 FRL (4x8 Gbps, YCbCr 4:2:2 8 bpc SDR) for FLAVA3 (MN864739),
 * ported 1:1 from PS5 Linux drivers/ps5/frl-native.inc & frl-native-msgs.h. */
#include "flava3-frl.h"
#include "flava3-prepare.h"
#include "flava3-video.h"

static void copy_bytes(uint8_t *d, const uint8_t *s, unsigned n) {
    for (unsigned i = 0; i < n; i++) d[i] = s[i];
}

static int submit_raw(const struct ps5_icc_io *io, struct ps5_hdmi_commands *pkt,
                      const uint8_t *raw, unsigned len,
                      ps5_icc_notification note, void *note_ctx) {
    if (!io || !pkt || !raw || len > sizeof(pkt->data)) return -1;
    copy_bytes(pkt->data, raw, len);
    pkt->used = len;
    return ps5_hdmi_commands_submit(io, pkt, note, note_ctx);
}

/* Verbatim FLAVA3 FRL messages from PS5 Linux drivers/ps5/frl-native-msgs.h */
static const uint8_t msg_audio_mute[] = {
    0x04, 0x0d, 0x00, 0x01, 0x02, 0x09, 0x03, 0x01, 0x01, 0x70, 0xa8, 0x04, 0x04,
};
static const uint8_t msg_hdcp_mode_3[] = {
    0x04, 0x12, 0x00, 0x02, 0x05, 0x05, 0x01, 0x01, 0x03, 0x02, 0x09, 0x03,
    0x01, 0x01, 0x70, 0x21, 0x00, 0xf0,
};
static const uint8_t msg_disable_encode[] = {
    0x04, 0x55, 0x00, 0x0a, 0x02, 0x09, 0x03, 0x01, 0x01, 0x70, 0x5f, 0x80,
    0x80, 0x05, 0x05, 0x03, 0x01, 0x00, 0x02, 0x09, 0x03, 0x01, 0x01, 0x70,
    0x21, 0x00, 0xf0, 0x02, 0x08, 0x01, 0x01, 0x01, 0x7a, 0x88, 0xff, 0x03,
    0x08, 0x03, 0x01, 0x00, 0x7a, 0x84, 0x01, 0x02, 0x08, 0x01, 0x01, 0x01,
    0x74, 0x0a, 0xff, 0x03, 0x08, 0x03, 0x01, 0x00, 0x74, 0x0a, 0xff, 0x02,
    0x09, 0x03, 0x01, 0x01, 0x74, 0x19, 0x05, 0x07, 0x02, 0x09, 0x03, 0x01,
    0x01, 0x7a, 0x8b, 0x00, 0x07, 0x03, 0x08, 0x01, 0x01, 0x00, 0x64, 0x00, 0x00,
};
static const uint8_t msg_vsync[] = {
    0x01, 0x1e, 0x00, 0x01, 0x02, 0x1a, 0x02, 0x05, 0x01, 0x10, 0x47, 0x00,
    0x01, 0x60, 0x64, 0x01, 0x02, 0x60, 0x0c, 0x01, 0x00, 0x01, 0x6c, 0x07,
    0x00, 0x02, 0x72, 0x14, 0x00, 0x00,
};
static const uint8_t msg_scdc_read_prep[] = {
    0x04, 0x57, 0x00, 0x09, 0x02, 0x0c, 0x02, 0x02, 0x01, 0x74, 0x19, 0x05,
    0x01, 0x74, 0x0a, 0xff, 0x03, 0x08, 0x03, 0x01, 0x00, 0x74, 0x0a, 0xff,
    0x02, 0x0c, 0x02, 0x02, 0x01, 0x74, 0x04, 0x00, 0x01, 0x7a, 0x88, 0xff,
    0x03, 0x08, 0x03, 0x01, 0x00, 0x7a, 0x84, 0x01, 0x02, 0x08, 0x02, 0x01,
    0x01, 0x7a, 0x8b, 0x05, 0x03, 0x08, 0x01, 0x01, 0x00, 0x14, 0x00, 0x00,
    0x02, 0x0b, 0x02, 0x01, 0x04, 0x7a, 0x80, 0xa9, 0x20, 0x00, 0x81, 0x03,
    0x08, 0x02, 0x01, 0x00, 0x7a, 0x84, 0xa0, 0x03, 0x08, 0x03, 0x01, 0x00,
    0x7a, 0x84, 0x01,
};
static const uint8_t msg_pre[] = {
    0x01, 0x24, 0x00, 0x01, 0x02, 0x20, 0x02, 0x06, 0x02, 0x62, 0x24, 0x00,
    0x01, 0x01, 0x10, 0x47, 0x00, 0x04, 0x10, 0x50, 0x00, 0x00, 0x00, 0x00,
    0x01, 0x72, 0x15, 0x00, 0x01, 0x70, 0x77, 0x00, 0x01, 0x70, 0x79, 0x80,
};
static const uint8_t msg_link_training[] = {
    0x01, 0x6d, 0x00, 0x0c, 0x02, 0x0f, 0x02, 0x02, 0x02, 0x60, 0x0c, 0x01,
    0x00, 0x03, 0x6c, 0x00, 0x1e, 0x84, 0x00, 0x02, 0x09, 0x03, 0x01, 0x01,
    0x60, 0x05, 0x01, 0x01, 0x03, 0x08, 0x01, 0x01, 0x00, 0x02, 0x00, 0x00,
    0x02, 0x09, 0x03, 0x01, 0x01, 0x60, 0x06, 0x04, 0x04, 0x03, 0x08, 0x01,
    0x01, 0x00, 0x02, 0x00, 0x00, 0x02, 0x08, 0x02, 0x01, 0x01, 0x6a, 0x03,
    0x47, 0x03, 0x08, 0x01, 0x01, 0x00, 0x0a, 0x00, 0x00, 0x03, 0x08, 0x02,
    0x01, 0x00, 0x60, 0xf8, 0xff, 0x03, 0x08, 0x02, 0x01, 0x00, 0x60, 0xf9,
    0x01, 0x02, 0x08, 0x02, 0x01, 0x01, 0x6a, 0x01, 0x4d, 0x03, 0x08, 0x02,
    0x01, 0x00, 0x60, 0xf9, 0x1a, 0x03, 0x08, 0x02, 0x01, 0x00, 0x60, 0x83, 0x02,
};
static const uint8_t msg_phy_1st[] = {
    0x00, 0x98, 0x00, 0x02, 0x02, 0x8f, 0x02, 0x21, 0x01, 0x70, 0x22, 0x03,
    0x01, 0x70, 0x30, 0x40, 0x02, 0x70, 0x24, 0x04, 0x54, 0x01, 0x70, 0x30,
    0x41, 0x02, 0x70, 0x24, 0x04, 0x54, 0x01, 0x70, 0x30, 0x42, 0x02, 0x70,
    0x24, 0x04, 0x34, 0x01, 0x70, 0x30, 0x43, 0x02, 0x70, 0x24, 0x04, 0x34,
    0x01, 0x70, 0x30, 0x04, 0x02, 0x70, 0x24, 0x04, 0x71, 0x01, 0x70, 0x30,
    0x14, 0x01, 0x70, 0x25, 0x71, 0x01, 0x70, 0x30, 0x24, 0x01, 0x70, 0x25,
    0x70, 0x01, 0x70, 0x30, 0x34, 0x01, 0x70, 0x25, 0x77, 0x01, 0x70, 0x30,
    0x05, 0x02, 0x70, 0x24, 0x04, 0x71, 0x01, 0x70, 0x30, 0x15, 0x01, 0x70,
    0x25, 0x71, 0x01, 0x70, 0x30, 0x25, 0x01, 0x70, 0x25, 0x70, 0x01, 0x70,
    0x30, 0x35, 0x01, 0x70, 0x25, 0x77, 0x01, 0x70, 0x30, 0x06, 0x02, 0x70,
    0x24, 0x04, 0x71, 0x01, 0x70, 0x30, 0x16, 0x01, 0x70, 0x25, 0x70, 0x01,
    0x70, 0x30, 0x26, 0x01, 0x70, 0x25, 0x70, 0x01, 0x70, 0x30, 0x36, 0x01,
    0x70, 0x25, 0x77, 0x05, 0x05, 0x03, 0x01, 0x00,
};
static const uint8_t msg_phy_2nd[] = {
    0x00, 0xa0, 0x00, 0x01, 0x02, 0x9c, 0x02, 0x26, 0x01, 0x70, 0x30, 0x47,
    0x01, 0x70, 0x24, 0x04, 0x01, 0x70, 0x25, 0x37, 0x01, 0x70, 0x27, 0x17,
    0x01, 0x70, 0x30, 0x37, 0x01, 0x70, 0x25, 0x71, 0x01, 0x70, 0x27, 0x14,
    0x01, 0x70, 0x30, 0x48, 0x01, 0x70, 0x24, 0x04, 0x01, 0x70, 0x25, 0x37,
    0x01, 0x70, 0x27, 0x17, 0x01, 0x70, 0x30, 0x38, 0x01, 0x70, 0x25, 0x77,
    0x01, 0x70, 0x27, 0x14, 0x01, 0x70, 0x30, 0x49, 0x01, 0x70, 0x24, 0x01,
    0x01, 0x70, 0x30, 0x19, 0x01, 0x70, 0x26, 0xcc, 0x01, 0x70, 0x30, 0x29,
    0x01, 0x70, 0x26, 0xdd, 0x01, 0x70, 0x30, 0x39, 0x01, 0x70, 0x26, 0xef,
    0x01, 0x70, 0x30, 0x4a, 0x01, 0x70, 0x24, 0x01, 0x01, 0x70, 0x30, 0x1a,
    0x01, 0x70, 0x26, 0xcc, 0x01, 0x70, 0x30, 0x2a, 0x01, 0x70, 0x26, 0xdd,
    0x01, 0x70, 0x30, 0x3a, 0x01, 0x70, 0x26, 0xef, 0x01, 0x70, 0x30, 0x4b,
    0x01, 0x70, 0x24, 0x01, 0x01, 0x70, 0x30, 0x1b, 0x01, 0x70, 0x26, 0xcc,
    0x01, 0x70, 0x30, 0x2b, 0x01, 0x70, 0x26, 0xdd, 0x01, 0x70, 0x30, 0x3b,
    0x01, 0x70, 0x26, 0xef,
};
static const uint8_t msg_spd[] = {
    0x01, 0x27, 0x00, 0x02, 0x02, 0x1b, 0x02, 0x04, 0x04, 0x72, 0x44, 0x53,
    0x43, 0x45, 0x49, 0x05, 0x72, 0x4c, 0x50, 0x53, 0x35, 0x00, 0x00, 0x01,
    0x72, 0x5c, 0x08, 0x01, 0x72, 0x04, 0x20, 0x03, 0x08, 0x03, 0x01, 0x00,
    0x72, 0x04, 0x80,
};
static const uint8_t msg_mask_7203[] = {
    0x01, 0x0d, 0x00, 0x01, 0x02, 0x09, 0x03, 0x01, 0x01, 0x72, 0x03, 0x00, 0x80,
};
static const uint8_t msg_frl_start[] = {
    0x01, 0x3d, 0x00, 0x06, 0x02, 0x10, 0x02, 0x03, 0x01, 0x70, 0x5f, 0x80,
    0x01, 0x74, 0x19, 0x05, 0x01, 0x74, 0x0a, 0xff, 0x03, 0x08, 0x03, 0x01,
    0x00, 0x74, 0x0a, 0xff, 0x02, 0x0c, 0x02, 0x02, 0x01, 0x74, 0x04, 0x00,
    0x01, 0x7a, 0x88, 0xff, 0x03, 0x08, 0x03, 0x01, 0x00, 0x7a, 0x84, 0x01,
    0x02, 0x08, 0x02, 0x01, 0x01, 0x7a, 0x8b, 0x05, 0x05, 0x05, 0x03, 0x01, 0x02,
};

int ps5_flava3_frl_scdc_write_stopped_pkt(uint8_t offset, uint8_t value, struct ps5_hdmi_commands *out) {
    if (!out) return -1;
    const uint8_t body[] = {
        0x04, 0x53, 0x00, 0x08,
        0x02, 0x0c, 0x02, 0x02, 0x01, 0x74, 0x19, 0x05, 0x01, 0x74, 0x0a, 0xff,
        0x03, 0x08, 0x03, 0x01, 0x00, 0x74, 0x0a, 0xff,
        0x02, 0x0c, 0x02, 0x02, 0x01, 0x74, 0x04, 0x00, 0x01, 0x7a, 0x88, 0xff,
        0x03, 0x08, 0x03, 0x01, 0x00, 0x7a, 0x84, 0x01,
        0x02, 0x08, 0x02, 0x01, 0x01, 0x7a, 0x8b, 0x05,
        0x03, 0x08, 0x01, 0x01, 0x00, 0x14, 0x00, 0x00,
        0x02, 0x0f, 0x02, 0x02, 0x01, 0x7c, 0x00, value,
        0x04, 0x7a, 0x80, 0xa8, offset, 0x00, 0x80,
        0x03, 0x08, 0x03, 0x01, 0x00, 0x7a, 0x84, 0x01,
    };
    copy_bytes(out->data, body, sizeof(body));
    out->used = sizeof(body);
    return 0;
}

int ps5_flava3_frl_basic_video_pkt(const struct ps5_hdmi_config *c, uint8_t vic, uint8_t selector,
                                   struct ps5_hdmi_commands *out) {
    if (!c || !out || c->converter != 2 || !vic || !selector) return -1;
    struct ps5_hdmi_commands p = {0};
    if (ps5_flava3_prepare_stage(c, 0, &p)) return -1;
    if (ps5_hdmi_commands_init(&p, 1)) return -1;
    struct ps5_hdmi_register_write writes[32];
    uint8_t values[32][8];
    unsigned count = 0;
    int grouping = 0;
#define BEGIN() do { grouping = 1; count = 0; } while (0)
#define END() do { if (count && ps5_hdmi_commands_write_block(&p, writes, count)) return -1; grouping = 0; count = 0; } while (0)
#define W(addr, ...) do { const uint8_t d[] = {__VA_ARGS__}; \
    if (grouping) { if (count >= 32 || sizeof(d) > 8) return -1; \
      for (unsigned n = 0; n < sizeof(d); n++) values[count][n] = d[n]; \
      writes[count].reg = addr; writes[count].data = values[count]; writes[count].bytes = sizeof(d); count++; \
    } else if (ps5_hdmi_commands_write(&p, addr, d, sizeof(d))) return -1; } while (0)
#define M(a, v, m) do { if (ps5_hdmi_commands_mask(&p, a, v, m)) return -1; } while (0)
#define D(ms) do { if (ps5_hdmi_commands_delay(&p, ms)) return -1; } while (0)
#define WAIT(a, m, s) do { if (ps5_hdmi_commands_wait(&p, a, m, s)) return -1; } while (0)

    M(0x7021, 0x00, 0xf0);
    D(300);
    BEGIN();
    W(0x100c, 0x01); W(0x68a0, 0x96, 0x04); W(0x7005, 0x80); W(0x7019, 0x00);
    W(0x100c, 0x01); W(0x7005, 0x80); W(0x7009, 0x00); W(0x7040, 0x42); W(0x7225, 0x28);
    W(0x7227, selector, 0x00);
    W(0x7070, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00);
    W(0x70c0, 0xdc); W(0x621b, 0x00); W(0x629a, 0x00);
    W(0x70c4, 0x04, 0x04); /* YCbCr 4:2:2 */
    W(0x70c2, 0x00); W(0x70fe, 0x02); W(0x70c3, 0x00); /* 8 bpc */
    W(0x7018, (uint8_t)(c->tmds_polarity << 1));
    if (c->tmds_swap) { END(); M(0x701a, 0xb1, 0xff); BEGIN(); }
    W(0x10e7, 0xff); W(0x7202, 0x20);
    W(0x7070, vic, vic);
    W(0x7072, 0x00); W(0x7074, 0x00); W(0x7206, 0x80); W(0x7203, 0x61); W(0x7011, 0xff);
    END();
    WAIT(0x7011, 0xff, 0);
    *out = p;
    return 0;
#undef WAIT
#undef D
#undef M
#undef W
#undef END
#undef BEGIN
}

int ps5_flava3_frl_video_sequence_pkt(uint8_t vic, struct ps5_hdmi_commands *out) {
    if (!out || !vic) return -1;
    struct ps5_hdmi_commands inner = {0};
    if (ps5_hdmi_commands_init(&inner, 0)) return -1;
    struct ps5_hdmi_register_write writes[4];
    uint8_t vals[4][2];
    const uint8_t d07 = 0x07, d60 = 0x60, d41 = 0x41;
    if (ps5_hdmi_commands_write(&inner, 0x7011, &d07, 1)) return -1;
    if (ps5_hdmi_commands_wait(&inner, 0x7011, 0xff, 0)) return -1;
    vals[0][0] = d60; writes[0].reg = 0x7204; writes[0].data = vals[0]; writes[0].bytes = 1;
    vals[1][0] = d07; writes[1].reg = 0x7011; writes[1].data = vals[1]; writes[1].bytes = 1;
    if (ps5_hdmi_commands_write_block(&inner, writes, 2)) return -1;
    if (ps5_hdmi_commands_wait(&inner, 0x7011, 0xff, 0)) return -1;
    vals[0][0] = d60; writes[0].reg = 0x7204; writes[0].data = vals[0]; writes[0].bytes = 1;
    vals[1][0] = 0x00; vals[1][1] = 0x00; writes[1].reg = 0x7231; writes[1].data = vals[1]; writes[1].bytes = 2;
    vals[2][0] = vic; writes[2].reg = 0x7227; writes[2].data = vals[2]; writes[2].bytes = 1;
    if (ps5_hdmi_commands_write_block(&inner, writes, 3)) return -1;
    if (ps5_hdmi_commands_mask(&inner, 0x7226, 0x00, 0x80)) return -1; /* ITC=0; YCbCr 4:2:2 keeps RGB Q=00 */
    if (ps5_hdmi_commands_mask(&inner, 0x7228, 0x00, 0x30)) return -1;
    if (ps5_hdmi_commands_mask(&inner, 0x7225, 0x80, 0xc0)) return -1; /* YCbCr BT.709 */
    if (ps5_hdmi_commands_mask(&inner, 0x7226, 0x00, 0x70)) return -1; /* SDR colorimetry */
    if (ps5_hdmi_commands_write(&inner, 0x7204, &d41, 1)) return -1;
    if (ps5_hdmi_commands_wait(&inner, 0x7204, 0x41, 0)) return -1;
    if (inner.used > 128) return -1;
    /* Registered sequence header: [0x30, len, cmd_count, 0x00, payload...] */
    uint8_t seq[128];
    seq[0] = 0x30;
    seq[1] = (uint8_t)inner.used;
    seq[2] = inner.data[3];
    seq[3] = 0x00;
    copy_bytes(seq + 4, inner.data + 4, inner.used - 4);
    struct ps5_hdmi_commands p = {0};
    if (ps5_hdmi_commands_init(&p, 0)) return -1;
    if (ps5_hdmi_commands_sequence(&p, seq, inner.used)) return -1;
    *out = p;
    return 0;
}

static int upload_sdr_drm(const struct ps5_icc_io *io, struct ps5_hdmi_commands *pkt,
                          ps5_icc_notification note, void *note_ctx) {
    /* Standard HDMI DRM InfoFrame for Traditional Gamma - SDR Luminance Range (EOTF = 0, descriptor = 0) */
    uint8_t drm[30] = { 0x87, 0x01, 0x1a, 0x00 };
    uint8_t sum = 0;
    for (unsigned i = 0; i < sizeof(drm); i++) sum = (uint8_t)(sum + drm[i]);
    drm[3] = (uint8_t)(0u - sum);
    if (ps5_hdmi_commands_init(pkt, 1)) return -1;
    if (ps5_hdmi_commands_write(pkt, 0x7e40, drm, sizeof(drm))) return -1;
    return ps5_hdmi_commands_submit(io, pkt, note, note_ctx);
}

int ps5_flava3_frl_cleanup_sleep_gated(const struct ps5_hdmi_config *c, const struct ps5_icc_io *io,
                                       struct ps5_hdmi_commands *pkt, ps5_icc_notification note, void *note_ctx,
                                       ps5_frl_sleep_ms sleep_fn, void *sleep_ctx,
                                       ps5_frl_gate gate, void *gate_ctx) {
    (void)c;
    if (!io || !pkt) return -1;
    unsigned tx = 0;
    int first = 0, r = 0, scdc_sent = 0;
#define GATED_TX(st, expr) do { \
    if (gate && gate(gate_ctx, tx, (st), 0)) { r = -125; } \
    else { r = (expr); if (gate) gate(gate_ctx, tx, (st), 1); tx++; } \
} while (0)
    GATED_TX(7, ps5_icc_query_events(io, 2, 0x1f, 0, 0, 0, 0, 0, note, note_ctx));
    first = r;
    GATED_TX(7, submit_raw(io, pkt, msg_disable_encode, sizeof(msg_disable_encode), note, note_ctx));
    if (!first) first = r;
    if (!r) {
        if (!ps5_flava3_frl_scdc_write_stopped_pkt(0x31, 0x00, pkt)) {
            GATED_TX(7, ps5_hdmi_commands_submit(io, pkt, note, note_ctx));
            if (r != -125) scdc_sent = 1;
            if (!first) first = r;
        }
    }
#undef GATED_TX
    /* Allow HDMI 2.1 sink to cleanly exit FRL before TMDS writes SCDC 0x20=0x03 (outside ICC lock). */
    if (scdc_sent && sleep_fn) sleep_fn(sleep_ctx, 50);
    return first;
}

int ps5_flava3_frl_cleanup_gated(const struct ps5_hdmi_config *c, const struct ps5_icc_io *io,
                                 struct ps5_hdmi_commands *pkt, ps5_icc_notification note, void *note_ctx,
                                 ps5_frl_gate gate, void *gate_ctx) {
    return ps5_flava3_frl_cleanup_sleep_gated(c, io, pkt, note, note_ctx, 0, 0, gate, gate_ctx);
}

int ps5_flava3_frl_cleanup(const struct ps5_hdmi_config *c, const struct ps5_icc_io *io,
                           struct ps5_hdmi_commands *pkt, ps5_icc_notification note, void *note_ctx) {
    return ps5_flava3_frl_cleanup_sleep_gated(c, io, pkt, note, note_ctx, 0, 0, 0, 0);
}

int ps5_flava3_frl_program_gated(const struct ps5_hdmi_config *c, const struct ps5_icc_io *io,
                                 struct ps5_hdmi_commands *pkt, const struct ps5_timing *t,
                                 ps5_icc_notification note, void *note_ctx,
                                 ps5_frl_sleep_ms sleep_fn, void *sleep_ctx,
                                 ps5_frl_gate gate, void *gate_ctx,
                                 unsigned *last_step) {
    if (last_step) *last_step = 0;
    if (!c || !io || !pkt || !t || c->converter != 2) return -1;
    uint8_t vic = ps5_cea_vic_of(t);
    uint8_t sel = ps5_hdmi_frl_selector(t);
    if (!vic || !sel) return -1;

    int r = 0;
    unsigned step = 0, tx = 0;
#define STEP_TX(expr) do { \
    step++; \
    if (gate && gate(gate_ctx, tx, step, 0)) { r = -125; goto fail; } \
    r = (expr); \
    if (gate) gate(gate_ctx, tx, step, 1); \
    tx++; \
    if (r) goto fail; \
} while (0)

    STEP_TX(submit_raw(io, pkt, msg_audio_mute, sizeof(msg_audio_mute), note, note_ctx));          /* 1 */
    STEP_TX(submit_raw(io, pkt, msg_hdcp_mode_3, sizeof(msg_hdcp_mode_3), note, note_ctx));        /* 2 */
    STEP_TX(ps5_icc_query_events(io, 2, 0x1f, 0, 0, 0, 0, 0, note, note_ctx));                     /* 3 */
    STEP_TX(submit_raw(io, pkt, msg_disable_encode, sizeof(msg_disable_encode), note, note_ctx));  /* 4 */
    STEP_TX(ps5_flava3_prepare_stage(c, 0, pkt) ? -1 : ps5_hdmi_commands_submit(io, pkt, note, note_ctx)); /* 5: ISR */
    STEP_TX(ps5_flava3_prepare_stage(c, 1, pkt) ? -1 : ps5_hdmi_commands_submit(io, pkt, note, note_ctx)); /* 6: DP */
    STEP_TX(submit_raw(io, pkt, msg_vsync, sizeof(msg_vsync), note, note_ctx));                    /* 7 */
    STEP_TX(submit_raw(io, pkt, msg_audio_mute, sizeof(msg_audio_mute), note, note_ctx));          /* 8 */
    STEP_TX(submit_raw(io, pkt, msg_scdc_read_prep, sizeof(msg_scdc_read_prep), note, note_ctx));  /* 9 */
    {
        uint8_t tmds_cfg = 0;
        STEP_TX(ps5_hdmi_register_read(io, 0x7c00, 1, &tmds_cfg, note, note_ctx));                 /* 10 */
        if (tmds_cfg) {
            STEP_TX(ps5_flava3_frl_scdc_write_stopped_pkt(0x20, 0x00, pkt) ? -1 :
                    ps5_hdmi_commands_submit(io, pkt, note, note_ctx));                            /* 11 */
        }
    }
    STEP_TX(submit_raw(io, pkt, msg_pre, sizeof(msg_pre), note, note_ctx));                        /* 12 */
    STEP_TX(submit_raw(io, pkt, msg_link_training, sizeof(msg_link_training), note, note_ctx));    /* 13 */
    STEP_TX(ps5_flava3_frl_basic_video_pkt(c, vic, sel, pkt) ? -1 :
            ps5_hdmi_commands_submit(io, pkt, note, note_ctx));                                    /* 14 */
    STEP_TX(submit_raw(io, pkt, msg_phy_1st, sizeof(msg_phy_1st), note, note_ctx));                /* 15 */
    STEP_TX(submit_raw(io, pkt, msg_phy_2nd, sizeof(msg_phy_2nd), note, note_ctx));                /* 16 */
    STEP_TX(upload_sdr_drm(io, pkt, note, note_ctx));                                              /* 17 */
    STEP_TX(submit_raw(io, pkt, msg_spd, sizeof(msg_spd), note, note_ctx));                        /* 18 */
    STEP_TX(ps5_flava3_frl_video_sequence_pkt(vic, pkt) ? -1 :
            ps5_hdmi_commands_submit(io, pkt, note, note_ctx));                                    /* 19 */
    STEP_TX(submit_raw(io, pkt, msg_mask_7203, sizeof(msg_mask_7203), note, note_ctx));            /* 20 */
    STEP_TX(submit_raw(io, pkt, msg_frl_start, sizeof(msg_frl_start), note, note_ctx));            /* 21 */
    STEP_TX(submit_raw(io, pkt, msg_spd, sizeof(msg_spd), note, note_ctx));                        /* 22 */

    /* Release-friendly settle: icc_lock is NOT held during the 1000 ms post-start wait or 0x7019 polls. */
    if (sleep_fn) sleep_fn(sleep_ctx, 1000);
    /* Wait up to 3000 ms for 0x7019 bit 6 (FRL trained & active) */
    {
        uint8_t link = 0;
        int up = 0;
        step++; /* 23 */
        for (unsigned w = 0; w <= 3000; w += 100) {
            if (gate && gate(gate_ctx, tx, step, 0)) { r = -125; goto fail; }
            r = ps5_hdmi_register_read(io, 0x7019, 1, &link, note, note_ctx);
            if (gate) gate(gate_ctx, tx, step, 1);
            tx++;
            if (r) goto fail;
            if (link & 0x40) { up = 1; break; }
            if (w < 3000 && sleep_fn) sleep_fn(sleep_ctx, 100);
        }
        if (!up) { r = -110; goto fail; }
    }
    /* Video unmute (stage 11: 0x705f = 0) */
    STEP_TX(ps5_flava3_video_stage(c, 11, pkt) ? -1 : ps5_hdmi_commands_submit(io, pkt, note, note_ctx)); /* 24 */
    /* Verify FRL link active and video unmuted */
    {
        uint8_t link = 0, mute = 0;
        step++; /* 25 */
        if (gate && gate(gate_ctx, tx, step, 0)) { r = -125; goto fail; }
        r = ps5_hdmi_register_read(io, 0x7019, 1, &link, note, note_ctx);
        if (!r) r = ps5_hdmi_register_read(io, 0x705f, 1, &mute, note, note_ctx);
        if (gate) gate(gate_ctx, tx, step, 1);
        tx++;
        if (r) goto fail;
        if (!(link & 0x40) || (mute & 0x80)) { r = -5; goto fail; }
    }
    /* Audio config + audio unmute (stages 12 & 13) */
    STEP_TX(ps5_flava3_video_stage(c, 12, pkt) ? -1 : ps5_hdmi_commands_submit(io, pkt, note, note_ctx)); /* 26 */
    STEP_TX(ps5_flava3_video_stage(c, 13, pkt) ? -1 : ps5_hdmi_commands_submit(io, pkt, note, note_ctx)); /* 27 */
    return 0;

fail:
    if (last_step) *last_step = step;
    if (r != -125) (void)ps5_flava3_frl_cleanup_sleep_gated(c, io, pkt, note, note_ctx, sleep_fn, sleep_ctx, gate, gate_ctx);
    return r;
#undef STEP_TX
}

int ps5_flava3_frl_program(const struct ps5_hdmi_config *c, const struct ps5_icc_io *io,
                           struct ps5_hdmi_commands *pkt, const struct ps5_timing *t,
                           ps5_icc_notification note, void *note_ctx,
                           ps5_frl_sleep_ms sleep_fn, void *sleep_ctx,
                           unsigned *last_step) {
    return ps5_flava3_frl_program_gated(c, io, pkt, t, note, note_ctx, sleep_fn, sleep_ctx, 0, 0, last_step);
}
