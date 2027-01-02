/* SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
 * VERDE (PS5 Slim) native HDMI 2.1 FRL startup sequence from PS5 Linux
 * drivers/ps5/frl-verde.inc (verde_apply_plan/verde_frl_output_sequence/
 * verde_frl_packet_sequence) and drivers/ps5/hdmi.c VERDE helpers.
 * Scope: FRL rate 4 (4 lanes x 8 Gbps), YCbCr 4:2:2 8 bpc, SDR, no VRR/ALLM/HDR.
 * Build-only module; all ICC access goes through the caller's io/callbacks. */
#include "verde-frl.h"
#include "verde-video.h"

#define VERDE_FRL_SEQ_OUTPUT 0x84u
#define VERDE_FRL_SEQ_PACKET 0x8au

/* Linux verde_register_sequence(): prefix the inner message body with a 4-byte
 * registered-sequence header and submit it through i2c_cmd_4_16. */
static int register_sequence(uint8_t id, const struct ps5_hdmi_commands *inner,
                             struct ps5_hdmi_commands *out) {
    if (!inner || !out || inner->used < 8u || inner->used > 251u || inner->data[3] == 0u) return -1;
    uint8_t seq[251];
    seq[0] = id;
    seq[1] = (uint8_t)inner->used; /* full inner length, header included (Linux len) */
    seq[2] = inner->data[3];       /* command count */
    seq[3] = 0;
    for (unsigned i = 4; i < inner->used; i++) seq[i] = inner->data[i];
    if (ps5_hdmi_commands_init(out, 0)) return -1;
    return ps5_hdmi_commands_sequence(out, seq, inner->used);
}

/* AVI InfoFrame for YCbCr 4:2:2 8 bpc SDR, matching verde_avi() on Linux
 * (default broadcast range: avi[3] = 0x20, avi[5] = 0, avi[7] = 0x40). */
static void build_avi(uint8_t avi[18], uint8_t vic) {
    for (unsigned i = 0; i < 18; i++) avi[i] = 0;
    avi[0] = 0x02;
    avi[1] = 0x0d; /* HDMI_AVI_INFOFRAME_SIZE */
    avi[3] = 0x20; /* YCbCr 4:2:2 */
    avi[4] = 0x28; /* 16:9, Rec.709 */
    avi[5] = 0x00; /* no RGB range qualifier */
    avi[6] = vic;
    avi[7] = 0x40; /* full range, as verde-video.c and Linux default */
    uint8_t sum = 0x82; /* HDMI_INFOFRAME_TYPE_AVI */
    for (unsigned i = 0; i < 16; i++) sum = (uint8_t)(sum + avi[i]);
    avi[2] = (uint8_t)(0u - sum);
}

/* Linux queueVerdeAudio(): audio format registers + three 0x9830 handshakes. */
static int queue_audio(struct ps5_hdmi_commands *p) {
    static const uint8_t audio_cfg[7] = {0x00, 0x79, 0x00, 0x02, 0x0b, 0x00, 0x00};
    static const uint8_t b_9800 = 0x00, b_33b3 = 0x1a, b_9831 = 0x80;
    const struct ps5_hdmi_register_write writes[4] = {
        {0x9800, &b_9800, 1},
        {0x33b3, &b_33b3, 1},
        {0x9831, &b_9831, 1},
        {0x9810, audio_cfg, sizeof(audio_cfg)},
    };
    if (ps5_hdmi_commands_write_block(p, writes, 4)) return -1;
    if (ps5_hdmi_commands_wait(p, 0x9830, 0x80, 0) || ps5_hdmi_commands_write_single(p, 0x9830, 0x80) ||
        ps5_hdmi_commands_wait(p, 0x9830, 0x80, 0) || ps5_hdmi_commands_write_single(p, 0x9830, 0x81) ||
        ps5_hdmi_commands_wait(p, 0x9830, 0x80, 0)) return -1;
    return 0;
}

int ps5_verde_frl_init_pkt(uint8_t status, struct ps5_hdmi_commands *out) {
    if (!out) return -1;
    static const uint8_t b_11 = 0x03, b_13 = 0xff, b_108 = 0x80, b_9000 = 0x01;
    static const uint8_t b_8000[4] = {0x00, 0x01, 0x07, 0x00};
    if (ps5_hdmi_commands_init(out, 0)) return -1;
    if (ps5_hdmi_commands_mask(out, 0x105, 0x00, 0x03) || ps5_hdmi_commands_mask(out, 0x104, 0x00, 0x02) ||
        ps5_hdmi_commands_write_single(out, 0x400, 0x00)) return -1;
    for (unsigned bit = 0; bit < 2; bit++) {
        uint8_t mask = bit ? 0x40 : 0x10;
        if (!(status & mask)) continue;
        if (ps5_hdmi_commands_write_single(out, 0xf1, mask) ||
            ps5_hdmi_commands_wait(out, 0xf2, mask, 1) ||
            ps5_hdmi_commands_wait(out, 0x16, 0x08, 1) ||
            ps5_hdmi_commands_write_single(out, 0x16, 0x08)) return -1;
    }
    if (ps5_hdmi_commands_write_single(out, 0x3261, 0x02)) return -1;
    const struct ps5_hdmi_register_write writes[5] = {
        {0x11, &b_11, 1}, {0x13, &b_13, 1}, {0x8000, b_8000, sizeof(b_8000)},
        {0x108, &b_108, 1}, {0x9000, &b_9000, 1},
    };
    if (ps5_hdmi_commands_write_block(out, writes, 5)) return -1;
    return ps5_hdmi_commands_event(out, 3, 0x00); /* output stop */
}

int ps5_verde_frl_output_sequence_pkt(struct ps5_hdmi_commands *out) {
    if (!out) return -1;
    struct ps5_hdmi_commands inner = {0};
    if (ps5_hdmi_commands_init(&inner, 0) ||
        ps5_hdmi_commands_wait(&inner, 0x102, 0x01, 1) ||
        ps5_hdmi_commands_write_single(&inner, 0x13, 0x10) ||
        queue_audio(&inner) ||
        ps5_hdmi_commands_write_single(&inner, 0x9200, 0x00) || /* VRR off */
        ps5_hdmi_commands_write_single(&inner, 0x109, 0x04) ||
        ps5_hdmi_commands_wait(&inner, 0x108, 0x10, 0) ||
        ps5_hdmi_commands_mask(&inner, 0x108, 0x11, 0x17) ||
        ps5_hdmi_commands_wait(&inner, 0x13, 0x40, 1) ||
        ps5_hdmi_commands_write_single(&inner, 0x13, 0x40) ||
        ps5_hdmi_commands_wait_eq(&inner, 0x4001, 0x03) ||
        ps5_hdmi_commands_write_single(&inner, 0x11, 0x01)) return -1;
    return register_sequence(VERDE_FRL_SEQ_OUTPUT, &inner, out);
}

int ps5_verde_frl_packet_sequence_pkt(uint8_t vic, struct ps5_hdmi_commands *out) {
    if (!out || !vic) return -1;
    static const uint8_t spd[28] = { /* linux verde_spd[] "PS5" */ 
        0x01, 0x19, 0x5f, 0x53, 0x43, 0x45, 0x49, 0x00, 0x00, 0x00, 0x00, 0x50, 0x53, 0x35,
        0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x08,
    };
    /* vendor-specific packet enables: ALLM/HDR/VRR off, content type off, QMS/HDR10+/DSC off. */
    static const uint8_t packets[10] = {0x56, 0xaa, 0x00, 0x24, 0x00, 0xa8, 0x00, 0x00, 0x08, 0x80};
    static const uint8_t depth[9] = {0}; /* 4:2:2 output: no deep-colour packet */
    static const uint8_t reg307a[8] = {0x01, 0x0a, 0x70, 0x01, 0x00, 0x00, 0x00, 0x00};
    uint8_t avi[18];
    build_avi(avi, vic);

    struct ps5_hdmi_commands inner = {0};
    if (ps5_hdmi_commands_init(&inner, 0)) return -1;
    const struct ps5_hdmi_register_write infoframes[2] = {
        {0x3058, avi, sizeof(avi)},
        {0x31d0, spd, sizeof(spd)},
    };
    const struct ps5_hdmi_register_write packets_cfg[3] = {
        {0x3033, depth, sizeof(depth)},
        {0x307a, reg307a, sizeof(reg307a)},
        {0x3000, packets, sizeof(packets)},
    };
    if (ps5_hdmi_commands_write_block(&inner, infoframes, 2) ||
        ps5_hdmi_commands_write_block(&inner, packets_cfg, 3) ||
        ps5_hdmi_commands_write_single(&inner, 0x300a, 0x01) ||
        ps5_hdmi_commands_wait(&inner, 0x13, 0x80, 1) ||
        ps5_hdmi_commands_write_single(&inner, 0x13, 0x80) ||
        ps5_hdmi_commands_mask(&inner, 0x105, 0x01, 0x03)) return -1;
    return register_sequence(VERDE_FRL_SEQ_PACKET, &inner, out);
}

/* Linux linkConfigVerde(): enable the FRL link path up to 0x4002 == 3. */
static int link_config_pkt(const struct ps5_timing *t, struct ps5_hdmi_commands *out) {
    static const uint8_t cfg[7] = {0x1e, 0x04, 0x01, 0x01, 0x00, 0x00, 0x00};
    static const uint8_t b_4002 = 0x03;
    if (ps5_hdmi_commands_init(out, 0) || ps5_hdmi_commands_mask(out, 0x105, 0x00, 0x40)) return -1;
    if (t->h == 2560u && t->v == 1440u && ps5_hdmi_commands_write_single(out, 0x400, 0x03)) return -1;
    const struct ps5_hdmi_register_write writes[2] = {
        {0x9003, cfg, sizeof(cfg)},
        {0x4002, &b_4002, 1},
    };
    return ps5_hdmi_commands_write_block(out, writes, 2);
}

/* Linux configDpLinkTrainingVerde(). */
static int dp_link_training_pkt(struct ps5_hdmi_commands *out) {
    if (ps5_hdmi_commands_init(out, 0)) return -1;
    if (ps5_hdmi_commands_write_single(out, 0x9002, 0x01) ||
        ps5_hdmi_commands_wait(out, 0x4001, 0x02, 1) ||
        ps5_hdmi_commands_write_single(out, 0x11, 0x01)) return -1;
    return 0;
}

/* Linux sceHdmiSetAudioMute(1) on VERDE: init code 4, event minor 5 value 1. */
static int audio_mute_pkt(struct ps5_hdmi_commands *out) {
    if (ps5_hdmi_commands_init(out, 4)) return -1;
    return ps5_hdmi_commands_event(out, 5, 1);
}

/* Linux verde_apply_plan(): mask 0x104 |= 2, event minor 3 value 2 (start output). */
static int start_output_pkt(struct ps5_hdmi_commands *out) {
    if (ps5_hdmi_commands_init(out, 0)) return -1;
    if (ps5_hdmi_commands_mask(out, 0x104, 0x02, 0x02)) return -1;
    return ps5_hdmi_commands_event(out, 3, 0x02);
}

int ps5_verde_frl_cleanup_gated(const struct ps5_hdmi_config *c, const struct ps5_icc_io *io,
                                struct ps5_hdmi_commands *pkt, ps5_icc_notification note, void *note_ctx,
                                ps5_verde_frl_gate gate, void *gate_ctx) {
    (void)c;
    if (!io || !pkt) return -1;
    if (ps5_verde_frl_init_pkt(0, pkt)) return -1;
    if (gate && gate(gate_ctx, 0, 0, 0)) return -125; /* PS5_HP_ABORT_STOP */
    int r = ps5_hdmi_commands_submit(io, pkt, note, note_ctx);
    if (gate) gate(gate_ctx, 0, 0, 1);
    return r;
}

int ps5_verde_frl_program_gated(const struct ps5_hdmi_config *c, const struct ps5_icc_io *io,
                                struct ps5_hdmi_commands *pkt, const struct ps5_timing *t,
                                ps5_icc_notification note, void *note_ctx,
                                ps5_verde_frl_sleep_ms sleep_fn, void *sleep_ctx,
                                ps5_verde_frl_link_up link_up_fn, void *link_ctx,
                                ps5_verde_frl_gate gate, void *gate_ctx,
                                unsigned *last_step, int *link_seen) {
    if (last_step) *last_step = 0;
    if (link_seen) *link_seen = 0;
    if (!c || !io || !pkt || !t || c->converter != 3) return -1;
    uint8_t vic = ps5_cea_vic_of(t);
    uint8_t sel = ps5_hdmi_frl_selector(t);
    if (!vic || !sel) return -1;

    int r = 0;
    unsigned step = 0, tx = 0;
    uint8_t status = 0;
    const unsigned link_base = link_up_fn ? link_up_fn(link_ctx) : 0u;
#define STEP_TX(expr) do { \
    step++; \
    if (gate && gate(gate_ctx, tx, step, 0)) { r = -125; goto fail; } \
    r = (expr); \
    if (gate) gate(gate_ctx, tx, step, 1); \
    tx++; \
    if (r) goto fail; \
} while (0)

    STEP_TX(ps5_hdmi_register_read(io, 0xf3, 1, &status, note, note_ctx));                                  /* 1 */
    STEP_TX(ps5_verde_frl_init_pkt(status, pkt) ? -1 : ps5_hdmi_commands_submit(io, pkt, note, note_ctx));  /* 2 */
    STEP_TX(audio_mute_pkt(pkt) ? -1 : ps5_hdmi_commands_submit(io, pkt, note, note_ctx));                  /* 3 */
    STEP_TX(link_config_pkt(t, pkt) ? -1 : ps5_hdmi_commands_submit(io, pkt, note, note_ctx));              /* 4 */
    STEP_TX(ps5_verde_frl_output_sequence_pkt(pkt) ? -1 : ps5_hdmi_commands_submit(io, pkt, note, note_ctx)); /* 5 */
    STEP_TX(ps5_verde_frl_packet_sequence_pkt(vic, pkt) ? -1 : ps5_hdmi_commands_submit(io, pkt, note, note_ctx)); /* 6 */
    STEP_TX(dp_link_training_pkt(pkt) ? -1 : ps5_hdmi_commands_submit(io, pkt, note, note_ctx));            /* 7 */
    STEP_TX(start_output_pkt(pkt) ? -1 : ps5_hdmi_commands_submit(io, pkt, note, note_ctx));                /* 8 */

    /* 9: wait for the converter's link-up event (event 3). With HDCP off (VERDE stage 6 sends
     * HDCP mode 1) the event may never arrive; Linux verde_wait_link() accepts the timeout. */
    step++;
    if (link_up_fn) {
        int seen = link_up_fn(link_ctx) != link_base;
        for (unsigned waited = 0; !seen && sleep_fn && waited < PS5_VERDE_FRL_LINK_TIMEOUT_MS;
             waited += PS5_VERDE_FRL_LINK_POLL_MS) {
            sleep_fn(sleep_ctx, PS5_VERDE_FRL_LINK_POLL_MS);
            if (link_up_fn(link_ctx) != link_base) seen = 1;
        }
        if (link_seen) *link_seen = seen;
    }

    /* 10/11: VERDE audio config (init code 2) + unmute (init code 4, event 5 = 0), same as the
     * native VERDE stage list and the FLAVA3 FRL path. */
    STEP_TX(ps5_verde_video_stage_mode(c, 12, 0, pkt) ? -1 : ps5_hdmi_commands_submit(io, pkt, note, note_ctx)); /* 10 */
    STEP_TX(ps5_verde_video_stage_mode(c, 13, 0, pkt) ? -1 : ps5_hdmi_commands_submit(io, pkt, note, note_ctx)); /* 11 */
#undef STEP_TX
    return 0;

fail:
    if (last_step) *last_step = step;
    if (r != -125) (void)ps5_verde_frl_cleanup_gated(c, io, pkt, note, note_ctx, gate, gate_ctx);
    return r;
}
