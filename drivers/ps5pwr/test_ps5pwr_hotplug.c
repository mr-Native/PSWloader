/* SPDX-License-Identifier: GPL-2.0-only
 * Host test for the ps5pwr v1.4 hotplug core with a mocked ICC mailbox (EMC side simulated at the
 * register level used by icc-power.c: doorbell status 0x14, length 0x808, body 0x800, EMW/EMR, ACK).
 * Build: see run-hotplug-tests.sh (icc-power.c with -DPS5_ICC_LINUX_NOTIFY like ps5pwr.sys). */
#include <stdarg.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include "ps5pwr-hotplug.h"
#include "../../firmware/flava3-prepare.h"
#include "../../firmware/flava3-video.h"
#include "../../firmware/verde-video.h"
#include "../../firmware/verde-frl.h"
#include "../../firmware/ps5-display-mode.h"
#include "../../firmware/ps5-hdmi-mode-var.h"

static int failures, checks;
#define CHECK(c) do { checks++; if (!(c)) { failures++; fprintf(stderr, "%s:%d: CHECK(%s) failed\n", __FILE__, __LINE__, #c); } } while (0)

static int verbose;
static char last_log[256];
static unsigned log_lines;
void ps5_hp_log(void *ctx, const char *fmt, ...)
{
    va_list ap; (void)ctx;
    va_start(ap, fmt); vsnprintf(last_log, sizeof(last_log), fmt, ap); va_end(ap);
    log_lines++;
    if (verbose) printf("  log: %s\n", last_log);
}

/* ------------------------------------------------------------------ mocked mailbox */
#define MAXQ 64
struct mock {
    uint8_t mbox[0x1000];
    uint32_t status;                     /* doorbell region offset 0x14: bit0 inbound, bit1 transport ACK */
    uint8_t in[MAXQ][0x7f0]; unsigned in_len[MAXQ], in_head, in_count;
    int presenting, endless;
    uint64_t ticks;
    uint8_t regs[0x10000];               /* FLAVA3 register file for register reads */
    uint8_t sub[64][0x7e4]; unsigned sub_len[64], submits;   /* HDMI command packets as received */
    unsigned stop_hdcp, config_reads, reg_reads;
    int fail_submit_from, fail_submit_to;     /* service error for submits with index in [from, to) */
    int unplug_at_submit;                     /* inject an unplug notification with this submit (1-based) */
    unsigned acks;
} M;

static uint16_t le16(const uint8_t *p) { return (uint16_t)(p[0] | p[1] << 8); }
static void put16(uint8_t *p, unsigned v) { p[0] = (uint8_t)v; p[1] = (uint8_t)(v >> 8); }
static void checksum(uint8_t *m, unsigned n)
{
    uint16_t s = 0;
    for (unsigned i = 0; i < n; i++) if (i != 10 && i != 11) s = (uint16_t)(s + m[i]);
    put16(m + 10, s);
}
static void present(void)
{
    if (M.presenting) return;
    if (!M.in_count && M.endless) {   /* endless stream of HDMI status notifications (EMC style, magic 0x24) */
        uint8_t *m = M.in[(M.in_head + M.in_count) % MAXQ]; unsigned n = 32;
        memset(m, 0, n); m[0] = 0x24; m[1] = 0x10; put16(m + 2, 0x8001); put16(m + 8, n); m[12] = 0x10; m[13] = 0x07;
        checksum(m, n); M.in_len[(M.in_head + M.in_count++) % MAXQ] = n;
    }
    if (!M.in_count) return;
    unsigned n = M.in_len[M.in_head];
    memset(M.mbox + 0x800, 0, 0x7f0);
    memcpy(M.mbox + 0x800, M.in[M.in_head], n < 0x7f0 ? n : 0x7f0);
    if (n < 12 || n > 0x7f0) put16(M.mbox + 0x808, n);   /* wrong wire length announced */
    M.status |= 1; M.presenting = 1;
}
static void queue_raw(const uint8_t *m, unsigned n, unsigned declared)
{
    uint8_t *d = M.in[(M.in_head + M.in_count) % MAXQ];
    memset(d, 0, 0x7f0); memcpy(d, m, n);
    M.in_len[(M.in_head + M.in_count++) % MAXQ] = declared;
    present();
}
/* notification: magic 0x24 like the EMC (header 24 10 01 80), payload as given */
static void queue_note(uint8_t svc, uint16_t type, const uint8_t *payload, unsigned n)
{
    uint8_t m[0x7f0] = { 0 };
    m[0] = 0x24; m[1] = svc; put16(m + 2, type); put16(m + 8, 12 + n);
    memcpy(m + 12, payload, n); checksum(m, 12 + n);
    queue_raw(m, 12 + n, 12 + n);
}
/* the EMC hotplug notifications: svc 10 type 8001, rx 1 len 32 data 10 01 00 00 (20 B payload),
 * rx 2 len 272 data 10 02 00 01 + 256 B EDID with byte 0 = 01 */
static void queue_unplug(void) { uint8_t p[20] = { 0x10, 0x01, 0, 0 }; queue_note(0x10, 0x8001, p, 20); }
static void queue_edid(const uint8_t *edid, unsigned size, unsigned declared)
{
    uint8_t p[4 + 512] = { 0x10, 0x02, (uint8_t)declared, (uint8_t)(declared >> 8) };
    memcpy(p + 4, edid, size); queue_note(0x10, 0x8001, p, 4 + size);
}
static void reply(const uint8_t *req, const uint8_t *payload, unsigned n)
{
    uint8_t m[0x7f0] = { 0 };
    unsigned len = 12 + n; if (len < 32) len = 32;
    m[0] = 0x42; m[1] = req[1]; put16(m + 2, le16(req + 2) | 0x4000); put16(m + 4, 3); put16(m + 6, le16(req + 6));
    put16(m + 8, len); memcpy(m + 12, payload, n); checksum(m, len);
    uint8_t *d = M.in[(M.in_head + M.in_count) % MAXQ];
    memcpy(d, m, len); M.in_len[(M.in_head + M.in_count++) % MAXQ] = len;
}
static void emc_consume(void)
{
    uint8_t req[0x7f0]; unsigned len = le16(M.mbox + 8);
    memcpy(req, M.mbox, len);
    put16(M.mbox + 0x7f0, 0); put16(M.mbox + 0x7f4, 1);      /* idle again: SOW=0, SOR=1 */
    const uint8_t *body = req + 12;
    uint8_t out[64] = { 0 };
    if (req[1] == 2 && le16(req + 2) == 0x1f) { M.stop_hdcp++; reply(req, out, 2); }
    else if (req[1] == 2 && le16(req + 2) == 0x16) {
        M.config_reads++;
        uint8_t cfg[8] = { 0x10, 0, 0, 0 /* FLAVA3 */, 0, 0, 0xff, 0xff };
        reply(req, cfg, 8);
    } else if (req[1] == 0x10 && le16(req + 2) == 0 && body[0] == 4 && body[4] == 1 && body[5] == 8) {
        unsigned count = body[8], reg = (unsigned)body[9] << 8 | body[10];
        M.reg_reads++;
        out[4] = 1; out[5] = (uint8_t)count; out[6] = (uint8_t)(reg >> 8); out[7] = (uint8_t)reg;   /* echo like the EMC */
        memcpy(out + 8, M.regs + reg, count); reply(req, out, 28 + count);                         /* padded to 28+count */
    } else if (req[1] == 0x10 && le16(req + 2) == 0) {
        unsigned used = le16(body + 1), i = M.submits++;
        if (i < 64) { memcpy(M.sub[i], body, used); M.sub_len[i] = used; }
        if (M.unplug_at_submit && (int)M.submits == M.unplug_at_submit) {
            uint8_t p[4] = { 0x10, 0x01, 0, 0 }, m[16] = { 0x24, 0x10, 0x00, 0x80, 0, 0, 0, 0, 16, 0 };
            memcpy(m + 12, p, 4); checksum(m, 16);
            uint8_t *d = M.in[(M.in_head + M.in_count) % MAXQ]; memcpy(d, m, 16);
            M.in_len[(M.in_head + M.in_count++) % MAXQ] = 16;
        }
        if ((int)i >= M.fail_submit_from && (int)i < M.fail_submit_to) out[0] = 1;   /* service rejection */
        reply(req, out, 2);
    } else reply(req, out, 2);
    present();
}
static uint32_t mread(void *c, unsigned region, unsigned off, unsigned width)
{
    (void)c;
    if (region) return off == 0x14 ? M.status : 0;
    uint32_t v = 0;
    for (unsigned i = 0; i < width; i++) v |= (uint32_t)M.mbox[off + i] << (8 * i);
    return v;
}
static void mwrite(void *c, unsigned region, unsigned off, unsigned width, uint32_t v)
{
    (void)c;
    if (region) {
        if (off == 0x14) M.status &= ~v;
        else if (off == 4 && v == 1) emc_consume();
        else if (off == 4 && v == 2) {                          /* host consumed the inbound message */
            M.acks++;
            if (M.presenting) { M.presenting = 0; M.in_head = (M.in_head + 1) % MAXQ; M.in_count--; }
            present();
        }
        return;
    }
    for (unsigned i = 0; i < width; i++) M.mbox[off + i] = (uint8_t)(v >> (8 * i));
}
static uint64_t mticks(void *c) { (void)c; return ++M.ticks; }
static void mrelax(void *c) { (void)c; }
static const struct ps5_icc_io IO = { 0, mread, mwrite, mticks, mrelax, 1000000 };

static void mock_reset(void)
{
    memset(&M, 0, sizeof(M));
    put16(M.mbox + 0x7f4, 1);       /* idle */
    M.fail_submit_from = M.fail_submit_to = -1;
}

/* ------------------------------------------------------------------ fixtures */
static uint8_t EDID_A[256], EDID_B[256];
static void make_edid(uint8_t *e, uint16_t product)
{
    static const uint8_t hdr[8] = { 0, 0xff, 0xff, 0xff, 0xff, 0xff, 0xff, 0 };
    memset(e, 0, 256); memcpy(e, hdr, 8);
    e[8] = 0x55; e[9] = 0x52;  /* "UGR" */
    e[10] = (uint8_t)product; e[11] = (uint8_t)(product >> 8); e[126] = 1;
    for (unsigned i = 128; i < 256; i++) e[i] = (uint8_t)(i * 7);
    ps5_hp_edid_fix(e);
}
static struct ps5_hp HP;
static struct ps5_hdmi_commands PKT;
static void hp_setup(unsigned mode, int ugreen)
{
    memset(&HP, 0, sizeof(HP));
    HP.mode = mode;
    HP.cfg.converter = 2; HP.cfg.dp_polarity = 0xff; HP.cfg.dp_swap = 0xff;
    if (ugreen) { ps5_flava3_mode_for(PS5_MODE_UGREEN1440P60, &HP.bridge); HP.bridge_null = 0; HP.source = PS5_HP_SRC_BRIDGE; }
    else ps5_hp_mode_default(&HP);
    memcpy(HP.boot_edid, EDID_A, 256); HP.boot_edid_bytes = 256;
    ps5_hp_arm_reset(&HP, 1000);
}
/* raw EDID as the EMC sends it: byte 0 = 0x01 (PS5 quirk), checksum of the raw block */
static void raw_edid(const uint8_t *fixed, uint8_t *raw)
{
    memcpy(raw, fixed, 256); raw[0] = 0x01; raw[127] = (uint8_t)(fixed[127] - 1);
}
/* driver-like tick: poll + process (ICC "lock" is implicit) */
static void tick(uint64_t now) { ps5_hp_poll(&HP, &IO, now); ps5_hp_process(&HP, now); }
static int run_due(uint64_t now)
{
    if (!ps5_hp_due(&HP, now)) return 0;
    int r = ps5_hp_replay(&HP, &IO, &PKT, 0, 0);
    ps5_hp_replay_done(&HP, r, now);
    ps5_hp_process(&HP, now);
    return 1;
}

/* ------------------------------------------------------------------ tests */
static void test_wire_filtering(void)
{
    mock_reset(); hp_setup(PS5_HP_REPLAY_BOOT, 0);
    uint32_t dropped0 = ps5_icc_dropped.count;
    uint8_t junk[16] = { 0x24, 0x10, 0x00, 0x80 };
    queue_raw(junk, 16, 8);          /* wire length 8  < 12: dropped without reading the body */
    queue_raw(junk, 16, 0x900);      /* wire length 0x900 > 0x7f0: dropped */
    uint8_t short_payload[2] = { 0x10, 0x02 };
    queue_note(0x10, 0x8000, short_payload, 2);        /* HDMI payload < 4 bytes: Linux ignores it */
    uint8_t raw[256]; raw_edid(EDID_A, raw);
    queue_edid(raw, 256, 300);                         /* EDID size larger than the payload: bad size */
    queue_edid(raw, 256, 100);                         /* EDID size < 128: bad size */
    queue_unplug();
    uint8_t other[4] = { 0x00, 0x01, 0, 0 };
    queue_note(0x08, 0x8000, other, 4);                /* power button service: not HDMI */
    for (unsigned t = 0; t < 10; t++) tick(2000 + 250 * t);
    CHECK(ps5_icc_dropped.count - dropped0 == 2);
    CHECK(HP.c.short_note == 1);
    CHECK(HP.c.edid_bad == 2);
    CHECK(HP.c.edid == 0);
    CHECK(HP.c.unplug == 1);
    CHECK(HP.c.other_service == 1);
    CHECK(!HP.pending && HP.c.replays == 0);
    CHECK(M.in_count == 0 && M.acks == 7);             /* every message acknowledged exactly once */
}

static void test_endless_stream_terminates(void)
{
    mock_reset(); hp_setup(PS5_HP_REPLAY_BOOT, 0);
    M.endless = 1; present();
    unsigned total = 0, max = 0, ticks = 0, paused_ticks = 0;
    for (uint64_t now = 2000; now < 2000 + 30000; now += 250, ticks++) {
        int n = ps5_hp_poll(&HP, &IO, now);
        ps5_hp_process(&HP, now);
        CHECK(n >= 0 && n <= (int)PS5_HP_POLL_MAX_MSGS);
        if ((unsigned)n > max) max = (unsigned)n;
        if (n == 0) paused_ticks++;
        total += (unsigned)n;
    }
    CHECK(max == PS5_HP_POLL_MAX_MSGS);
    CHECK(HP.c.storms >= 2);                           /* pause, resume, pause again */
    CHECK(paused_ticks >= 40);                         /* 10 s pauses = 40 ticks each */
    CHECK(total <= (PS5_HP_STORM_MSGS + PS5_HP_POLL_MAX_MSGS) * 3);
    CHECK(HP.c.other_event == total);                  /* status event 07 counted, never acted on */
    CHECK(HP.c.replays == 0);
    /* a query in the middle of the stream still completes: <= 256 inbound per query (PS5_ICC_MAX_INBOUND_PER_QUERY) */
    struct ps5_hdmi_config cfg;
    CHECK(ps5_hdmi_read_config_events(&IO, &cfg, ps5_hp_note, &HP) == 0 && cfg.converter == 2);
}

/* the packets the firmware sends for this mode, in the firmware's order */
static unsigned expected_packets(unsigned mode, const struct ps5_flava3_mode *bridge, int geometry,
                                 struct ps5_hdmi_commands *exp, unsigned *stages)
{
    static const unsigned boot[] = { 6, 7, 8, 9, 10, 0, 1, 2, 3, 4, 5 }, shrt[] = { 0, 1, 2, 3, 4, 5 };
    struct ps5_hdmi_config cfg = { { 0 }, 2, 0, 0, 0xff, 0xff };
    unsigned n = 0, list[16], k = 0;
    const unsigned *b = mode == PS5_HP_REPLAY_SHORT ? shrt : boot;
    unsigned bn = mode == PS5_HP_REPLAY_SHORT ? 6 : 11;
    for (unsigned i = 0; i < bn; i++) list[k++] = b[i];
    if (geometry) list[k++] = 14;
    list[k++] = 11; list[k++] = 12; list[k++] = 13;
    for (unsigned i = 0; i < k; i++) {
        int r = (list[i] >= 8 && list[i] <= 10) ? ps5_flava3_prepare_stage(&cfg, list[i] - 8, &exp[n])
              : ps5_flava3_video_stage_mode(&cfg, list[i], bridge, &exp[n]);
        CHECK(r == 0);
        stages[n++] = list[i];
    }
    return n;
}

static void test_replay_once_per_event(void)
{
    static struct ps5_hdmi_commands exp[16];
    unsigned stages[16];
    mock_reset(); hp_setup(PS5_HP_REPLAY_BOOT, 1);
    uint8_t raw[256]; raw_edid(EDID_A, raw);
    queue_unplug(); queue_edid(raw, 256, 256);
    tick(10000);
    CHECK(HP.c.unplug == 1 && HP.c.edid == 1 && HP.c.edid_same == 1);
    CHECK(HP.pending && HP.pub_new && HP.pub_same && memcmp(HP.pub_edid, EDID_A, 256) == 0);
    CHECK(!run_due(10499));                            /* 500 ms debounce */
    CHECK(run_due(10500));
    CHECK(HP.last_result == 0 && HP.c.replay_ok == 1 && !HP.pending);
    unsigned n = expected_packets(PS5_HP_REPLAY_BOOT, &HP.bridge, 0, exp, stages);
    CHECK(n == 14 && M.submits == n && M.stop_hdcp == 1);
    for (unsigned i = 0; i < n && i < M.submits; i++)
        CHECK(M.sub_len[i] == exp[i].used && memcmp(M.sub[i], exp[i].data, exp[i].used) == 0);
    /* the 1440 profile really is in stage 2 (0x7227 = 04, 0x7070[5] = fb) */
    CHECK(HP.bridge.reg7227[0] == 4 && HP.bridge.reg7070[5] == 0xfb && !HP.bridge.high_tmds);
    for (uint64_t t = 10500; t < 30000; t += 250) CHECK(!run_due(t));   /* exactly once */
    /* the replay itself may cause an EDID notification: ignored inside the guard window */
    queue_edid(raw, 256, 256); tick(11000);
    CHECK(!HP.pending && HP.c.guard_ignored == 1);
    /* a later EDID (e.g. monitor input switched back) re-applies like Linux: once */
    queue_edid(raw, 256, 256); tick(20000);
    CHECK(HP.pending && run_due(20500) && HP.c.replay_ok == 2 && M.submits == 28);
}

static void test_short_list_and_geometry(void)
{
    static struct ps5_hdmi_commands exp[16];
    unsigned stages[16], list[16];
    mock_reset(); hp_setup(PS5_HP_REPLAY_SHORT, 0);
    ps5_flava3_mode_for(PS5_MODE_3440P100, &HP.bridge); HP.bridge_null = 0;
    unsigned n = ps5_hp_stage_list(&HP, list);
    unsigned want[] = { 0, 1, 2, 3, 4, 5, 14, 11, 12, 13 };
    CHECK(n == 10 && memcmp(list, want, sizeof(want)) == 0);
    CHECK(ps5_hp_replay(&HP, &IO, &PKT, 0, 0) == 0 && M.stop_hdcp == 0);
    unsigned e = expected_packets(PS5_HP_REPLAY_SHORT, &HP.bridge, 1, exp, stages);
    CHECK(e == 10 && M.submits == 10);
    for (unsigned i = 0; i < e && i < M.submits; i++)
        CHECK(M.sub_len[i] == exp[i].used && memcmp(M.sub[i], exp[i].data, exp[i].used) == 0);
    /* VIC16 boot list = today's firmware 1080p packets (mode NULL) */
    hp_setup(PS5_HP_REPLAY_BOOT, 0);
    unsigned b[] = { 6, 7, 8, 9, 10, 0, 1, 2, 3, 4, 5, 11, 12, 13 };
    n = ps5_hp_stage_list(&HP, list);
    CHECK(n == 14 && memcmp(list, b, sizeof(b)) == 0 && HP.bridge_null);
}

static void test_retry_with_backoff(void)
{
    mock_reset(); hp_setup(PS5_HP_REPLAY_BOOT, 0);
    M.fail_submit_from = 0; M.fail_submit_to = 1000;   /* every HDMI packet rejected by the service */
    uint8_t raw[256]; raw_edid(EDID_A, raw);
    queue_unplug(); queue_edid(raw, 256, 256); tick(10000);
    CHECK(run_due(10500) && HP.last_result == -6 && HP.last_stage == 6 && HP.pending);
    CHECK(!run_due(11499) && run_due(11500));          /* retry 2 after 1 s */
    CHECK(!run_due(13499) && run_due(13500));          /* retry 3 after 2 s */
    CHECK(!HP.pending && HP.c.replays == 3 && HP.c.retries == 2 && HP.c.replay_fail == 1);
    for (uint64_t t = 13500; t < 40000; t += 250) CHECK(!run_due(t));   /* bounded: no 4th attempt */
    CHECK(M.submits == 3);                             /* each attempt stopped at its first failing stage */
    /* the next event starts again with a fresh budget */
    M.fail_submit_from = M.fail_submit_to = -1;
    queue_unplug(); queue_edid(raw, 256, 256); tick(41000);
    CHECK(run_due(41500) && HP.last_result == 0 && HP.c.replay_ok == 1);
}

static void test_unplug_cancels_and_aborts(void)
{
    mock_reset(); hp_setup(PS5_HP_REPLAY_BOOT, 0);
    uint8_t raw[256]; raw_edid(EDID_A, raw);
    queue_unplug(); queue_edid(raw, 256, 256); tick(10000);
    CHECK(HP.pending);
    queue_unplug(); tick(10250);                       /* sink gone again before the debounce ended */
    CHECK(!HP.pending && !run_due(10500) && M.submits == 0);
    queue_edid(raw, 256, 256); tick(12000);
    M.unplug_at_submit = 3;                            /* unplug arrives during the third packet */
    CHECK(run_due(12500) && HP.last_result == PS5_HP_ABORT_UNPLUG && HP.last_stage == 8);
    CHECK(!HP.pending && HP.c.replay_abort == 1 && M.submits == 3 && HP.unplugged);
    queue_edid(raw, 256, 256); tick(12600);            /* replug right after: not blocked by any guard */
    CHECK(HP.pending && run_due(13100) && HP.last_result == 0);
}

static void test_baseline_and_other_sink(void)
{
    mock_reset(); hp_setup(PS5_HP_REPLAY_BOOT, 0);
    uint8_t raw[256]; raw_edid(EDID_A, raw);
    queue_edid(raw, 256, 256); tick(1200);             /* initial report right after events-on */
    CHECK(!HP.pending && HP.c.baseline == 1);
    raw_edid(EDID_B, raw);
    queue_edid(raw, 256, 256); tick(1500);             /* a different sink: logged, current mode replayed */
    CHECK(HP.pending && HP.c.edid_diff == 1 && !HP.pub_same && memcmp(HP.pub_edid, EDID_B, 256) == 0);
    CHECK(run_due(2000) && HP.last_result == 0);
    /* identical EDID inside the arm window but after an unplug: a real replug */
    mock_reset(); hp_setup(PS5_HP_REPLAY_BOOT, 0);
    raw_edid(EDID_A, raw);
    queue_unplug(); queue_edid(raw, 256, 256); tick(1200);
    CHECK(HP.pending && HP.c.baseline == 0);
}

/* the EMC answers the firmware's events-on with 01 then 02. If it does the same when ps5pwr switches
 * the events on, that is treated like a replug: exactly one replay right after arming (documented in BUILD.md). */
static void test_arm_sequence_like_edid5(void)
{
    mock_reset(); hp_setup(PS5_HP_REPLAY_BOOT, 1);
    CHECK(ps5_hp_events(&HP, &IO, &PKT, 1) == 0);
    uint8_t raw[256]; raw_edid(EDID_A, raw);
    queue_unplug(); tick(1250);
    queue_edid(raw, 256, 256); tick(1500);
    CHECK(HP.c.unplug == 1 && HP.c.edid_same == 1 && HP.c.baseline == 0 && HP.pending);
    CHECK(run_due(2000) && HP.c.replay_ok == 1);
    for (uint64_t t = 2000; t < 20000; t += 250) { tick(t); CHECK(!run_due(t)); }
    CHECK(HP.c.replays == 1 && M.submits == 1 + 14);
}

static void test_log_only_and_unknown_mode(void)
{
    mock_reset(); hp_setup(PS5_HP_LOG, 0);
    uint8_t raw[256]; raw_edid(EDID_A, raw);
    queue_unplug(); queue_edid(raw, 256, 256); tick(10000);
    CHECK(!HP.pending && HP.c.log_only == 1 && HP.c.edid == 1);
    for (uint64_t t = 10000; t < 20000; t += 250) CHECK(!run_due(t));
    mock_reset(); hp_setup(PS5_HP_REPLAY_BOOT, 0); HP.source = PS5_HP_SRC_NONE;
    queue_unplug(); queue_edid(raw, 256, 256); tick(10000);
    CHECK(!HP.pending && M.submits == 0);
    CHECK(ps5_hp_replay(&HP, &IO, &PKT, 0, 0) == PS5_HP_NO_MODE && M.submits == 0);
}

static void test_rate_hold(void)
{
    mock_reset(); hp_setup(PS5_HP_REPLAY_BOOT, 0);
    uint8_t raw[256]; raw_edid(EDID_A, raw);
    uint64_t t = 10000;
    for (unsigned i = 0; i < 3; i++, t += 5000) { queue_edid(raw, 256, 256); tick(t); CHECK(run_due(t + 500)); }
    CHECK(HP.held && HP.c.replay_ok == 3);
    queue_edid(raw, 256, 256); tick(t);                /* 4th EDID without unplug within 60 s: hold */
    CHECK(!HP.pending && HP.c.held == 1);
    queue_unplug(); queue_edid(raw, 256, 256); tick(t + 1000);
    CHECK(!HP.held && HP.pending && run_due(t + 1500));
}

static unsigned gate_calls, gate_stop_at = 99;
static int gate(void *ctx, unsigned index, unsigned stage, int after)
{
    (void)ctx; (void)stage;
    gate_calls++;
    return !after && index == gate_stop_at;
}
static void test_gate_stop(void)
{
    mock_reset(); hp_setup(PS5_HP_REPLAY_BOOT, 0);
    gate_calls = 0; gate_stop_at = 4;
    CHECK(ps5_hp_replay(&HP, &IO, &PKT, gate, 0) == PS5_HP_ABORT_STOP);
    CHECK(M.submits == 4 && gate_calls == 9);          /* 4 pairs + the refused 5th "before" */
    gate_calls = 0; gate_stop_at = 99;
    CHECK(ps5_hp_replay(&HP, &IO, &PKT, gate, 0) == 0 && gate_calls == 28);
}

static void test_events_packet(void)
{
    mock_reset(); hp_setup(PS5_HP_REPLAY_BOOT, 0);
    CHECK(ps5_hp_events(&HP, &IO, &PKT, 1) == 0 && M.submits == 1);
    static const uint8_t on[9] = { 4, 9, 0, 1, 5, 5, 4, 1, 1 };
    CHECK(M.sub_len[0] == 9 && memcmp(M.sub[0], on, 9) == 0);
    CHECK(ps5_hp_events(&HP, &IO, &PKT, 0) == 0 && M.sub[1][8] == 0);
}

static void test_mode_sources(void)
{
    struct ps5_hdmi_mode_var v; struct ps5_flava3_mode f;
    hp_setup(PS5_HP_REPLAY_BOOT, 0);
    ps5_flava3_mode_for(PS5_MODE_3440P60, &f);
    ps5_hdmi_mode_pack(&v, PS5_MODE_3440P60, &f, 3440, 1440, 60, 319750);
    CHECK(ps5_hp_mode_from_var(&HP, (const uint8_t *)&v, sizeof(v)) == 0);
    CHECK(HP.source == PS5_HP_SRC_VAR && !HP.bridge_null && memcmp(&HP.bridge, &f, sizeof(f)) == 0);
    ps5_hdmi_mode_pack(&v, PS5_MODE_1080P60, 0, 1920, 1080, 60, 148500);
    CHECK(ps5_hp_mode_from_var(&HP, (const uint8_t *)&v, sizeof(v)) == 0 && HP.bridge_null);
    ((uint8_t *)&v)[20] ^= 1;
    CHECK(ps5_hp_mode_from_var(&HP, (const uint8_t *)&v, sizeof(v)) == -2);
    CHECK(ps5_hp_mode_from_var(&HP, (const uint8_t *)&v, 63) == -1);
    hp_setup(PS5_HP_REPLAY_BOOT, 0); HP.source = PS5_HP_SRC_NONE;          /* v1.18: manual-timing mode is replayed (modex) */
    ps5_flava3_mode_for(PS5_MODE_720P144, &f);
    ps5_hdmi_mode_pack(&v, PS5_MODE_720P144, &f, 1280, 720, 144, 178200);
    CHECK(ps5_hp_mode_from_var(&HP, (const uint8_t *)&v, sizeof(v)) == 0 && HP.source == PS5_HP_SRC_VAR && HP.mode_id == PS5_MODE_720P144);

    static const struct { uint8_t r7227, v0, v1; int want; int id; } cases[] = {
        { 16, 0, 0, 0, PS5_MODE_1080P60 }, { 63, 0, 0, 0, PS5_MODE_1080P120 }, { 4, 0, 0, 0, PS5_MODE_1440P60 },
        { 97, 0, 0, 0, PS5_MODE_2160P60 }, { 5, 0xc9, 0x05, 0, PS5_MODE_3440P60 }, { 5, 0xe6, 0x05, 0, PS5_MODE_3440P100 },
        { 5, 0x00, 0x00, 1, -1 }, { 0x33, 0, 0, 1, -1 },
        { 5, 0x00, 0x00, 0, PS5_MODE_720P144 },   /* v1.10.1: 0x7063 identifies 720p144 (manual timing); v1.18: replayed */
    };
    for (unsigned i = 0; i < sizeof(cases) / sizeof(cases[0]); i++) {
        mock_reset(); hp_setup(PS5_HP_REPLAY_BOOT, 0); HP.source = PS5_HP_SRC_NONE;
        M.regs[0x7227] = cases[i].r7227; M.regs[0x7056] = cases[i].v0; M.regs[0x7057] = cases[i].v1;
        if (cases[i].id == PS5_MODE_720P144) { struct ps5_flava3_mode_x mx; ps5_flava3_modex_for(PS5_MODE_720P144, &mx);
            memcpy(&M.regs[0x7063], mx.m7063, sizeof(mx.m7063)); }
        int r = ps5_hp_mode_from_bridge(&HP, &IO);
        CHECK(r == cases[i].want);
        if (cases[i].want == 0) {
            ps5_flava3_mode_for((enum ps5_mode_id)cases[i].id, &f);   /* bridge = the base recipe (manual bytes come from modex) */
            CHECK(HP.source == PS5_HP_SRC_BRIDGE && HP.mode_id == (uint32_t)cases[i].id);
            CHECK(cases[i].id == PS5_MODE_1080P60 ? HP.bridge_null : memcmp(&HP.bridge, &f, sizeof(f)) == 0);
        } else CHECK(HP.source == PS5_HP_SRC_NONE);
        CHECK(M.reg_reads == (cases[i].r7227 == 5 ? 4u : 2u));   /* v1.10.1: 7227, 7070, 7063 (manual), 7056 (ultrawide) */
    }
}

/* ------------------------------------------------------------------ v1.13 pick + program */
#ifndef PS5_TESTDATA
#define PS5_TESTDATA "../../firmware/testdata"
#endif
static unsigned load(const char *name, uint8_t *buf, unsigned cap)
{
    char path[512]; snprintf(path, sizeof path, "%s/%s", PS5_TESTDATA, name);
    FILE *f = fopen(path, "rb"); if (!f) { printf("missing %s\n", path); return 0; }
    unsigned n = (unsigned)fread(buf, 1, cap, f); fclose(f); return n;
}
static void test_pick_real_edids(void)
{
    uint8_t e[512]; unsigned n; struct ps5_hp_pick p;
    memset(&p, 0, sizeof p);
    CHECK((n = load("dell-s3422dwg-edid.bin", e, sizeof e)) >= 128);
    ps5_hp_pick_from_edid(e, n, PS5_HP_PICK_MASK, &p);
    CHECK(p.edid_ok == 1 && p.mode_id == PS5_MODE_3440P100 && p.refresh_hz == 100 && p.t.h == 3440 && p.t.v == 1440);
    CHECK((p.offered_mask & (1u << PS5_MODE_3440P60)) && (p.offered_mask & (1u << PS5_MODE_3440P100)) &&
          !(p.offered_mask & (1u << PS5_MODE_720P144)) && p.edid_bytes == n && memcmp(p.edid, e, n) == 0);
    CHECK((n = load("ugreen-uhd-edid.bin", e, sizeof e)) >= 128);
    ps5_hp_pick_from_edid(e, n, PS5_HP_PICK_MASK, &p);
    CHECK(p.edid_ok == 1 && p.mode_id == PS5_MODE_1080P60 && p.refresh_hz == 60 && p.t.h == 1920);   /* v1.18.2: = firmware refresh=native (UGREEN EDID: 1080p60) */
    CHECK((p.offered_mask & (1u << PS5_MODE_UGREEN1440P60)) && (p.offered_mask & (1u << PS5_MODE_720P144)) &&
          !(p.offered_mask & (1u << PS5_MODE_3440P100)));
    ps5_hp_pick_from_edid(e, n, 1u << PS5_MODE_1080P60, &p); CHECK(p.mode_id == PS5_MODE_1080P60);   /* mask honoured */
    memset(e, 0x5a, 256);                                              /* garbage: 1080p60 fallback */
    ps5_hp_pick_from_edid(e, 256, PS5_HP_PICK_MASK, &p);
    CHECK(p.edid_ok == 0 && p.mode_id == PS5_MODE_1080P60 && p.offered_mask == 0 && p.t.h == 1920);
    p.seq = 7; ps5_hp_pick_from_edid(e, 256, PS5_HP_PICK_MASK, &p); CHECK(p.seq == 7);   /* seq is the caller's */
}
static void test_pick_on_other_sink(void)
{
    uint8_t dell[256], raw[256];
    CHECK(load("dell-s3422dwg-edid.bin", dell, 256) == 256);
    /* REPLAY_BOOT: other sink -> no pick (unchanged behaviour) */
    mock_reset(); hp_setup(PS5_HP_REPLAY_BOOT, 1);
    raw_edid(EDID_A, raw); queue_edid(raw, 256, 256); tick(1200);
    raw_edid(dell, raw); queue_edid(raw, 256, 256); tick(1500);
    CHECK(HP.c.edid_diff == 1 && !HP.pick_new && HP.pick.seq == 0);
    /* PICK: other sink -> pick 3440p100, seq 1, and the current mode is still replayed */
    mock_reset(); hp_setup(PS5_HP_PICK, 1);
    raw_edid(EDID_A, raw); queue_edid(raw, 256, 256); tick(1200);
    CHECK(!HP.pick_new);                                                /* the boot sink itself: nothing to pick */
    raw_edid(dell, raw); queue_edid(raw, 256, 256); tick(1500);
    CHECK(HP.pick_new && HP.pick.seq == 1 && HP.pick.mode_id == PS5_MODE_3440P100 && HP.pick.edid_ok == 1);
    /* v1.18.1: a fresh pick gives the KMD PS5_HP_PICK_GRACE_MS before the old mode is replayed (no replay at 2000) */
    CHECK(HP.pending && !run_due(2000) && !run_due(1500 + PS5_HP_PICK_GRACE_MS - 1));
    CHECK(run_due(1500 + PS5_HP_PICK_GRACE_MS) && HP.last_result == 0);   /* without a KMD program the old mode comes back */
    unsigned st[PS5_HP_MAX_STAGES]; CHECK(ps5_hp_stage_list(&HP, st) == 14);   /* boot list (UGREEN: no geometry stage) */
    /* v1.13.1: back to the boot sink after a pick -> pick 2 with the boot sink's EDID */
    HP.pick_new = 0;
    raw_edid(EDID_A, raw); queue_edid(raw, 256, 256); tick(1500 + PS5_HP_PICK_GRACE_MS + 4000);
    CHECK(HP.c.edid_same == 2 && HP.pick_new && HP.pick.seq == 2 && HP.pick.edid_bytes >= 128 &&
          memcmp(HP.pick.edid + 8, EDID_A + 8, 10) == 0);
}
static void test_program_mode(void)
{
    unsigned st[PS5_HP_MAX_STAGES], n = 99, ref_n; int res[PS5_HP_MAX_STAGES];
    static uint8_t ref[64][0x7e4]; static unsigned ref_len[64];
    /* UGREEN 1440p60 through program_mode == the replay with the UGREEN bridge, packet by packet */
    mock_reset(); hp_setup(PS5_HP_REPLAY_BOOT, 1);
    CHECK(ps5_hp_replay(&HP, &IO, &PKT, 0, 0) == 0);
    ref_n = M.submits; memcpy(ref, M.sub, sizeof ref); memcpy(ref_len, M.sub_len, sizeof ref_len);
    mock_reset(); hp_setup(PS5_HP_REPLAY_BOOT, 0);                       /* current mode 1080p60: the id decides */
    CHECK(ps5_hp_program_mode(&HP, &IO, &PKT, PS5_MODE_UGREEN1440P60, 0, 0, st, res, &n) == 0 && n == 14);
    CHECK(M.submits == ref_n && M.stop_hdcp == 1);
    int same = 1; for (unsigned i = 0; i < ref_n; i++) same &= M.sub_len[i] == ref_len[i] && !memcmp(M.sub[i], ref[i], ref_len[i]);
    CHECK(same);
    for (unsigned i = 0; i < n; i++) CHECK(res[i] == 0);
    /* every mode of the mask builds and submits; 3440 adds the geometry stage 14 */
    for (unsigned id = 0; id < PS5_MODE_COUNT; id++) {
        if (!(PS5_HP_PICK_MASK & (1u << id))) continue;
        mock_reset(); hp_setup(PS5_HP_REPLAY_BOOT, 0);
        int r = ps5_hp_program_mode(&HP, &IO, &PKT, id, 0, 0, st, res, &n);
        struct ps5_flava3_mode_x mx; CHECK(ps5_flava3_modex_for((enum ps5_mode_id)id, &mx) == 0);
        unsigned want = mx.m.uw_geometry ? 15 : 14;
        if (!(r == 0 && n == want && st[0] == 6 && st[n - 1] == 13)) printf("  mode %u: r %d n %u want %u\n", id, r, n, want);
        CHECK(r == 0 && n == want && st[0] == 6 && st[n - 1] == 13);
        if (want == 15) CHECK(st[11] == 14);
        if (id == PS5_MODE_3440P60 || id == PS5_MODE_3440P100) CHECK(want == 15);   /* ultrawide geometry */
    }
    /* 720p144: stage 2 carries the manual timing (packet differs from the base recipe) */
    {
        struct ps5_flava3_mode_x mx; struct ps5_hdmi_commands a, b;
        CHECK(ps5_flava3_modex_for(PS5_MODE_720P144, &mx) == 0 && mx.manual == 1);
        CHECK(ps5_flava3_video_stage_modex(&HP.cfg, 2, &mx, &a) == 0);
        mx.manual = 0; CHECK(ps5_flava3_video_stage_modex(&HP.cfg, 2, &mx, &b) == 0);
        CHECK(a.used != b.used || memcmp(a.data, b.data, a.used) != 0);
    }
    /* refused ids: not in the mask, out of range -> nothing sent */
    mock_reset(); hp_setup(PS5_HP_REPLAY_BOOT, 0);
    CHECK(ps5_hp_program_mode(&HP, &IO, &PKT, PS5_MODE_1080P120, 0, 0, st, res, &n) == PS5_HP_NO_MODE && n == 0 && M.submits == 0);
    CHECK(ps5_hp_program_mode(&HP, &IO, &PKT, PS5_MODE_COUNT, 0, 0, st, res, &n) == PS5_HP_NO_MODE && M.submits == 0);
    /* service rejection, unplug, gate stop */
    mock_reset(); hp_setup(PS5_HP_REPLAY_BOOT, 0); M.fail_submit_from = 2; M.fail_submit_to = 3;
    CHECK(ps5_hp_program_mode(&HP, &IO, &PKT, PS5_MODE_3440P60, 0, 0, st, res, &n) != 0 && n == 3 && res[0] == 0 && res[2] != 0);
    mock_reset(); hp_setup(PS5_HP_REPLAY_BOOT, 0); M.unplug_at_submit = 3;
    CHECK(ps5_hp_program_mode(&HP, &IO, &PKT, PS5_MODE_3440P60, 0, 0, st, res, &n) == PS5_HP_ABORT_UNPLUG && n == 3);
    mock_reset(); hp_setup(PS5_HP_REPLAY_BOOT, 0); gate_calls = 0; gate_stop_at = 4;
    CHECK(ps5_hp_program_mode(&HP, &IO, &PKT, PS5_MODE_3440P60, gate, 0, st, res, &n) == PS5_HP_ABORT_STOP && n == 4 && M.submits == 4);
    gate_stop_at = 99;
    /* v1.13.2: a failed program leaves the current mode alone */
    CHECK(HP.mode_id != PS5_MODE_3440P60 || HP.source != PS5_HP_SRC_PROGRAM);
    /* v1.13.2: success -> current mode for later replays, scheduled replay cancelled; the replay then sends the program's packets */
    {
        static uint8_t prog[64][0x7e4]; static unsigned prog_len[64]; unsigned pn;
        mock_reset(); hp_setup(PS5_HP_REPLAY_BOOT, 0); HP.pending = 1;
        CHECK(ps5_hp_program_mode(&HP, &IO, &PKT, PS5_MODE_3440P100, 0, 0, st, res, &n) == 0 && n == 15);
        CHECK(HP.pending == 0 && HP.mode_id == PS5_MODE_3440P100 && HP.source == PS5_HP_SRC_PROGRAM && HP.bridge_null == 0 &&
              HP.bridge.uw_geometry != 0);
        pn = M.submits; memcpy(prog, M.sub, sizeof prog); memcpy(prog_len, M.sub_len, sizeof prog_len);
        M.submits = 0;
        CHECK(ps5_hp_replay(&HP, &IO, &PKT, 0, 0) == 0 && M.submits == pn);
        for (unsigned i = 0; i < pn && i < 64; i++) CHECK(M.sub_len[i] == prog_len[i] && memcmp(M.sub[i], prog[i], prog_len[i]) == 0);
        /* 1080p60 -> VIC16 packets (bridge_null); v1.18: 720p144 (manual timing) -> later replay = the programmed packets */
        CHECK(ps5_hp_program_mode(&HP, &IO, &PKT, PS5_MODE_1080P60, 0, 0, st, res, &n) == 0 && HP.bridge_null == 1 &&
              HP.source == PS5_HP_SRC_PROGRAM && HP.mode_id == PS5_MODE_1080P60);
        M.submits = 0;
        CHECK(ps5_hp_program_mode(&HP, &IO, &PKT, PS5_MODE_720P144, 0, 0, st, res, &n) == 0 && HP.source == PS5_HP_SRC_PROGRAM &&
              HP.mode_id == PS5_MODE_720P144);
        pn = M.submits; memcpy(prog, M.sub, sizeof prog); memcpy(prog_len, M.sub_len, sizeof prog_len);
        M.submits = 0;
        CHECK(ps5_hp_replay(&HP, &IO, &PKT, 0, 0) == 0 && M.submits == pn);
        for (unsigned i = 0; i < pn && i < 64; i++) CHECK(M.sub_len[i] == prog_len[i] && memcmp(M.sub[i], prog[i], prog_len[i]) == 0);
    }
}

/* ------------------------------------------------------------------ v1.18 VERDE (PS5 Slim) */
static void verde_setup(unsigned mode)
{
    hp_setup(mode, 0);
    HP.cfg.converter = PS5_HP_CONVERTER_VERDE;
}
/* the packets of verde-video.c for a stage list and a descriptor, empty no-op stages skipped */
static unsigned verde_expected(const unsigned *list, unsigned k, const struct ps5_flava3_mode *d, struct ps5_hdmi_commands *exp)
{
    struct ps5_hdmi_config cfg = { { 0 }, 3, 0, 0, 0xff, 0xff };
    unsigned n = 0;
    for (unsigned i = 0; i < k; i++) { int r = ps5_verde_video_stage_mode(&cfg, list[i], d, &exp[n]); CHECK(r == 0); n++; }
    return n;
}
static int packet_has_write1(const uint8_t *pk, unsigned used, unsigned reg, uint8_t val)   /* 2/1 single write entry */
{
    for (unsigned o = 4; o + 8 <= used; o++)
        if (pk[o] == 2 && pk[o + 1] == 8 && pk[o + 2] == 1 && pk[o + 5] == (uint8_t)(reg >> 8) && pk[o + 6] == (uint8_t)reg && pk[o + 7] == val) return 1;
    return 0;
}
static void test_verde_replay(void)
{
    static struct ps5_hdmi_commands exp[16];
    static const unsigned boot[] = { 6, 7, 0, 1, 2, 3, 11, 12, 13 };
    unsigned st[PS5_HP_MAX_STAGES];
    mock_reset(); verde_setup(PS5_HP_REPLAY_BOOT);
    CHECK(ps5_hp_converter_ok(2) && ps5_hp_converter_ok(3) && !ps5_hp_converter_ok(0) && !ps5_hp_converter_ok(1));
    CHECK(ps5_hp_stage_list(&HP, st) == 9 && memcmp(st, boot, sizeof boot) == 0);   /* no FLAVA3 prepare / no-op stages */
    uint8_t raw[256]; raw_edid(EDID_A, raw);
    queue_unplug(); queue_edid(raw, 256, 256);   /* TV off and on again: same EDID after an unplug */
    tick(10000);
    CHECK(HP.pending && run_due(10500));
    CHECK(HP.last_result == 0 && HP.c.replay_ok == 1);
    unsigned n = verde_expected(boot, 9, 0, exp);                  /* 1080p60 boot mode = VIC16 descriptor (NULL) */
    CHECK(M.submits == n && M.stop_hdcp == 1);
    for (unsigned i = 0; i < n && i < M.submits; i++) CHECK(M.sub_len[i] == exp[i].used && memcmp(M.sub[i], exp[i].data, exp[i].used) == 0);
    /* short list: 0..3 and 11..13 */
    verde_setup(PS5_HP_REPLAY_SHORT);
    CHECK(ps5_hp_stage_list(&HP, st) == 7 && st[0] == 0 && st[3] == 3 && st[4] == 11);
    /* VERDE video/audio mute + audio config reply status is not checked (Linux, firmware): -6 on 11..13 is ok, elsewhere not */
    mock_reset(); verde_setup(PS5_HP_REPLAY_BOOT); HP.pending = 1;
    M.fail_submit_from = 6; M.fail_submit_to = 9;                  /* submits 7..9 = stages 11, 12, 13 */
    CHECK(ps5_hp_replay(&HP, &IO, &PKT, 0, 0) == 0 && M.submits == 9);
    mock_reset(); verde_setup(PS5_HP_REPLAY_BOOT);
    M.fail_submit_from = 2; M.fail_submit_to = 3;                  /* stage 0 (link config) rejected */
    CHECK(ps5_hp_replay(&HP, &IO, &PKT, 0, 0) == -6 && HP.last_stage == 0);
}
static void test_verde_modes(void)
{
    unsigned st[PS5_HP_MAX_STAGES], n; int res[PS5_HP_MAX_STAGES];
    struct ps5_hdmi_mode_var v; struct ps5_flava3_mode f;
    /* stock 2560x1440@60 (241.7 MHz): linkConfigVerde 0x400 = 03 (Linux tests hdisplay/vdisplay); the replay repeats it */
    mock_reset(); verde_setup(PS5_HP_PICK);
    CHECK(ps5_hp_program_mode(&HP, &IO, &PKT, PS5_MODE_UGREEN1440P60, 0, 0, st, res, &n) == 0 && n == 9);
    CHECK(HP.source == PS5_HP_SRC_PROGRAM && HP.mode_id == PS5_MODE_UGREEN1440P60);
    CHECK(packet_has_write1(M.sub[2], M.sub_len[2], 0x400, 0x03));            /* stage 0 */
    unsigned pn = M.submits; static uint8_t prog[16][0x7e4]; unsigned plen[16];
    for (unsigned i = 0; i < pn && i < 16; i++) { memcpy(prog[i], M.sub[i], M.sub_len[i]); plen[i] = M.sub_len[i]; }
    M.submits = 0;
    CHECK(ps5_hp_replay(&HP, &IO, &PKT, 0, 0) == 0 && M.submits == pn);
    for (unsigned i = 0; i < pn && i < 16; i++) CHECK(M.sub_len[i] == plen[i] && memcmp(M.sub[i], prog[i], plen[i]) == 0);
    /* v1.32: 2560x1440@120 and 3440x1440@100 (below 600 MHz) program on VERDE - it passes the DP timing through */
    mock_reset(); verde_setup(PS5_HP_PICK);
    CHECK(ps5_hp_program_mode(&HP, &IO, &PKT, PS5_MODE_2560P120, 0, 0, st, res, &n) == 0 && M.submits > 0);
    CHECK(HP.source == PS5_HP_SRC_PROGRAM && HP.mode_id == PS5_MODE_2560P120);
    mock_reset(); verde_setup(PS5_HP_PICK);
    CHECK(ps5_hp_program_mode(&HP, &IO, &PKT, PS5_MODE_3440P100, 0, 0, st, res, &n) == 0 && M.submits > 0);
    /* a manual-timing boot mode (720p144) from Ps5HdmiMode is replayed on VERDE */
    mock_reset(); verde_setup(PS5_HP_REPLAY_BOOT); HP.source = PS5_HP_SRC_NONE;
    ps5_flava3_mode_for(PS5_MODE_720P144, &f);
    ps5_hdmi_mode_pack(&v, PS5_MODE_720P144, &f, 1280, 720, 144, 178200);
    CHECK(ps5_hp_mode_from_var(&HP, (const uint8_t *)&v, sizeof(v)) == 0 && HP.source == PS5_HP_SRC_VAR);
    CHECK(ps5_hp_replay(&HP, &IO, &PKT, 0, 0) == 0 && M.submits == 9);
    /* modes outside the pick mask stay refused on both converters */
    CHECK(ps5_hp_program_mode(&HP, &IO, &PKT, PS5_MODE_COUNT, 0, 0, st, res, &n) == PS5_HP_NO_MODE);
}

/* v1.28: a timing programs exactly the packets of its whitelist mode (FLAVA3), the replay repeats them; a timing outside
 * the recipes is refused on FLAVA3; a new non-whitelist timing (2560x1440@50, manual) programs and replays */
static void test_program_timing(void)
{
    unsigned st[PS5_HP_MAX_STAGES], n, ref_n, n2; int res[PS5_HP_MAX_STAGES];
    static uint8_t ref[64][0x7e4]; static unsigned ref_len[64];
    for (unsigned id = 0; id < PS5_MODE_COUNT; id++) {
        if (!(PS5_HP_PICK_MASK & (1u << id))) continue;
        mock_reset(); hp_setup(PS5_HP_REPLAY_BOOT, 0);
        CHECK(ps5_hp_program_mode(&HP, &IO, &PKT, id, 0, 0, st, res, &n) == 0);
        ref_n = M.submits; memcpy(ref, M.sub, sizeof ref); memcpy(ref_len, M.sub_len, sizeof ref_len);
        mock_reset(); hp_setup(PS5_HP_REPLAY_BOOT, 0);
        CHECK(ps5_hp_program_timing(&HP, &IO, &PKT, &ps5_display_modes[id].t, 0, 0, st, res, &n2) == 0 && n2 == n);
        int same = M.submits == ref_n;
        for (unsigned i = 0; same && i < ref_n; i++) same = M.sub_len[i] == ref_len[i] && !memcmp(M.sub[i], ref[i], ref_len[i]);
        if (!same) printf("  mode %u: timing packets differ from the mode-id packets\n", id);
        CHECK(same && HP.generic == 1 && HP.source == PS5_HP_SRC_PROGRAM);
    }
    {   /* 2560x1440@50 (256.25 MHz, manual timing): programs, then the replay sends the same packets */
        struct ps5_timing t = { 256250, 2560, 2608, 2640, 2720, 1440, 1443, 1448, 1884, 1, 0 };
        mock_reset(); hp_setup(PS5_HP_REPLAY_BOOT, 0);
        CHECK(ps5_hp_program_timing(&HP, &IO, &PKT, &t, 0, 0, st, res, &n) == 0 && n == 14 && HP.gen_x.manual == 1);
        unsigned pn = M.submits; static uint8_t prog[24][0x7e4]; unsigned plen[24];
        for (unsigned i = 0; i < pn && i < 24; i++) { memcpy(prog[i], M.sub[i], M.sub_len[i]); plen[i] = M.sub_len[i]; }
        M.submits = 0;
        CHECK(ps5_hp_replay(&HP, &IO, &PKT, 0, 0) == 0 && M.submits == pn);
        for (unsigned i = 0; i < pn && i < 24; i++) CHECK(M.sub_len[i] == plen[i] && memcmp(M.sub[i], prog[i], plen[i]) == 0);
    }
    {   /* v1.35: non-stock CEA timings <=600 MHz (e.g. 720p60 VIC 4, 1080p100 VIC 64, 4K50 VIC 96) program via FLAVA3 manual timing AND VERDE; unsupported >600 MHz non-FRL is refused */
        struct ps5_timing t = { 74250, 1280, 1390, 1430, 1650, 720, 725, 730, 750, 1, 1 };
        struct ps5_timing over = { 1440000, 3840, 3888, 3920, 4000, 2160, 2163, 2168, 2500, 1, 0 };
        mock_reset(); hp_setup(PS5_HP_REPLAY_BOOT, 0);
        CHECK(ps5_hp_program_timing(&HP, &IO, &PKT, &t, 0, 0, st, res, &n) == 0 && M.submits > 0 && HP.gen_x.manual == 1);
        mock_reset(); hp_setup(PS5_HP_REPLAY_BOOT, 0);
        CHECK(ps5_hp_program_timing(&HP, &IO, &PKT, &over, 0, 0, st, res, &n) == PS5_HP_NO_MODE && M.submits == 0);
        mock_reset(); verde_setup(PS5_HP_PICK);
        CHECK(ps5_hp_program_timing(&HP, &IO, &PKT, &t, 0, 0, st, res, &n) == 0 && M.submits > 0 && HP.generic == 1);
    }
    {   /* v1.36.4 (#90): FLAVA3 native HDMI 2.1 FRL 4K@120Hz (VIC 118) & 4K@100Hz (VIC 117) must pass all 27 steps incl. step 21 msg_frl_start (event 5/3 val=2) */
        struct ps5_timing k120 = { 1188000, 3840, 4016, 4104, 4400, 2160, 2168, 2178, 2250, 1, 1 };  /* VIC 118, sel 11 */
        struct ps5_timing k100 = { 1188000, 3840, 4896, 4984, 5280, 2160, 2168, 2178, 2250, 1, 1 };  /* VIC 117, sel 10 */
        struct ps5_timing k60  = {  594000, 3840, 4016, 4104, 4400, 2160, 2168, 2178, 2250, 1, 1 };  /* VIC 97 TMDS */
        mock_reset(); hp_setup(PS5_HP_REPLAY_BOOT, 0);
        M.regs[0x7c00] = 0x03; M.regs[0x7019] = 0x40; M.regs[0x705f] = 0x00;
        CHECK(ps5_hp_program_timing(&HP, &IO, &PKT, &k120, 0, 0, st, res, &n) == 0 && HP.frl_active == 1 && M.submits >= 22);
        /* Verify step 21 msg_frl_start (0x05,0x05,0x03,0x01,0x02) actually reached the EMC */
        int saw_frl_start = 0;
        for (unsigned i = 0; i < M.submits && i < 64; i++) {
            if (M.sub_len[i] == 0x3d && M.sub[i][0x38] == 0x05 && M.sub[i][0x3a] == 0x03 && M.sub[i][0x3c] == 0x02)
                saw_frl_start = 1;
        }
        CHECK(saw_frl_start == 1);
        /* 4K@100Hz FRL also passes end-to-end; v1.4.16 (#132): direct FRL->FRL switch runs SCDC 0x31=0x00 cleanup first */
        static const uint8_t scdc_frl_clr_sw[6] = { 0x7a, 0x80, 0xa8, 0x31, 0x00, 0x80 };
        unsigned subs_before_k100 = M.submits;
        M.regs[0x7c00] = 0x00; M.regs[0x7019] = 0x40; M.regs[0x705f] = 0x00;
        CHECK(ps5_hp_program_timing(&HP, &IO, &PKT, &k100, 0, 0, st, res, &n) == 0 && HP.frl_active == 1);
        int saw_frl_clr_sw = 0;
        for (unsigned i = subs_before_k100; i < M.submits && i < 64; i++) {
            for (unsigned j = 0; j + sizeof scdc_frl_clr_sw <= M.sub_len[i]; j++)
                if (!memcmp(M.sub[i] + j, scdc_frl_clr_sw, sizeof scdc_frl_clr_sw)) saw_frl_clr_sw = 1;
        }
        CHECK(saw_frl_clr_sw == 1);
        /* Switching back from FRL to TMDS 4K@60Hz runs FRL cleanup and clears frl_active */
        CHECK(ps5_hp_program_timing(&HP, &IO, &PKT, &k60, 0, 0, st, res, &n) == 0 && HP.frl_active == 0);
    }
    {   /* v1.32 VERDE (PS5 Slim): every timing up to 600 MHz programs (4K30, 1080p240 594.27 MHz of PS5 Linux), 4K120 not */
        struct ps5_timing k30 = { 297000, 3840, 4016, 4104, 4400, 2160, 2168, 2178, 2250, 1, 1 };   /* VIC 95 */
        struct ps5_timing f240 = { 594270, 1920, 1948, 1980, 2040, 1080, 1137, 1145, 1215, 1, 0 };
        struct ps5_timing k120 = { 1188000, 3840, 4016, 4104, 4400, 2160, 2168, 2178, 2250, 1, 1 };  /* VIC 117, FRL only */
        mock_reset(); verde_setup(PS5_HP_PICK);
        CHECK(ps5_hp_program_timing(&HP, &IO, &PKT, &k30, 0, 0, st, res, &n) == 0 && M.submits > 0);
        mock_reset(); verde_setup(PS5_HP_PICK);
        CHECK(ps5_hp_program_timing(&HP, &IO, &PKT, &f240, 0, 0, st, res, &n) == 0 && M.submits > 0);
        mock_reset(); verde_setup(PS5_HP_PICK);
        CHECK(ps5_hp_program_timing(&HP, &IO, &PKT, &k120, 0, 0, st, res, &n) == PS5_HP_NO_MODE && M.submits == 0);
        for (unsigned id = 0; id < PS5_MODE_COUNT; id++) {
            if (!(PS5_HP_PICK_MASK & (1u << id))) continue;
            int ok = ps5_display_modes[id].t.clock_khz <= 600000u;
            mock_reset(); verde_setup(PS5_HP_PICK);
            int r1 = ps5_hp_program_timing(&HP, &IO, &PKT, &ps5_display_modes[id].t, 0, 0, st, res, &n);
            mock_reset(); verde_setup(PS5_HP_PICK);
            int r2 = ps5_hp_program_mode(&HP, &IO, &PKT, id, 0, 0, st, res, &n2);
            CHECK(ok ? (r1 == 0 && r2 == 0) : (r1 == PS5_HP_NO_MODE && r2 == PS5_HP_NO_MODE));
        }
    }
}

/* v1.30 echo, since v1.33 for a converter that does not re-detect (FLAVA3): a sink that answers every bridge start with 01 +
 * the same EDID gets the short list (no HDCP-off/prepare), the 3rd echo in a row holds until a real replug; events stay on.
 * (The trace this came from - selfcheck 2026-12-01, Slim/VERDE - was the converter's own report: test_verde_redetect.) */
static void echo(uint64_t t, const uint8_t *raw) { queue_unplug(); queue_edid(raw, 256, 256); tick(t); }
static void test_echo_loop(void)
{
    uint8_t raw[256]; raw_edid(EDID_A, raw);
    unsigned st[PS5_HP_MAX_STAGES];
    mock_reset(); hp_setup(PS5_HP_PICK, 0);
    echo(10000, raw);                                           /* a real replug: the full boot list */
    CHECK(HP.pending && ps5_hp_stage_list(&HP, st) == 14 && st[0] == 6 && st[1] == 7);
    CHECK(run_due(10500) && HP.c.replay_ok == 1 && HP.c.short_replays == 0);
    echo(10750, raw);                                           /* echo 1: short list */
    CHECK(HP.echo_n == 1 && HP.pending && ps5_hp_stage_list(&HP, st) == 9 && st[0] == 0 && st[5] == 5 && st[6] == 11);
    unsigned before = M.submits;
    CHECK(run_due(11250) && HP.c.short_replays == 1 && M.submits == before + 9 && !HP.short_next);
    echo(11500, raw);                                           /* echo 2: short again */
    CHECK(HP.echo_n == 2 && HP.pending && run_due(12000) && HP.c.short_replays == 2);
    echo(12250, raw);                                           /* echo 3: held, nothing scheduled */
    CHECK(HP.echo_n == 3 && HP.held && !HP.pending && HP.c.echoes == 3);
    for (uint64_t t = 12250; t < 40000; t += 250) { tick(t); CHECK(!run_due(t)); }
    CHECK(HP.c.replays == 3);
    echo(60000, raw);                                           /* a real replug later: full list again */
    CHECK(!HP.held && HP.echo_n == 0 && HP.pending && ps5_hp_stage_list(&HP, st) == 14 && run_due(60500) && HP.c.replays == 4);
    /* a GPU driver mode change (program) opens the echo window too */
    mock_reset(); hp_setup(PS5_HP_PICK, 0);
    unsigned n; int res[PS5_HP_MAX_STAGES];
    CHECK(ps5_hp_program_mode(&HP, &IO, &PKT, PS5_MODE_1080P60, 0, 0, st, res, &n) == 0);
    ps5_hp_program_done(&HP, 0, 20000);
    echo(20250, raw); CHECK(HP.echo_n == 1 && HP.short_next && HP.pending);
    /* a sink that answers late (> PS5_HP_ECHO_MS) is no echo */
    mock_reset(); hp_setup(PS5_HP_PICK, 0);
    echo(10000, raw); CHECK(run_due(10500));
    echo(10500 + PS5_HP_ECHO_MS + 1, raw); CHECK(HP.echo_n == 0 && HP.c.echoes == 0 && HP.pending && !HP.short_next);
    CHECK(HP.c.redetect == 0 && !HP.redetect_until_ms);         /* FLAVA3 has no re-detection window */
}
/* v1.31: the verdict on a GPU-driver program - prog_seq counts successful programs, prog_echoes the sink's answers since the
 * last one. Since v1.33 on a converter that does not re-detect (FLAVA3); behind VERDE the report after a start counts nothing. */
static void test_program_verdict(void)
{
    uint8_t raw[256]; raw_edid(EDID_A, raw);
    unsigned st[PS5_HP_MAX_STAGES], n; int res[PS5_HP_MAX_STAGES];
    mock_reset(); hp_setup(PS5_HP_PICK, 0);
    CHECK(HP.prog_seq == 0 && HP.prog_echoes == 0);
    CHECK(ps5_hp_program_timing(&HP, &IO, &PKT, &ps5_display_modes[PS5_MODE_2160P60].t, 0, 0, st, res, &n) == 0);
    ps5_hp_program_done(&HP, 0, 12390);
    CHECK(HP.prog_seq == 1 && HP.prog_echoes == 0);
    echo(12640, raw); CHECK(HP.prog_echoes == 1 && run_due(13140));    /* echo 1, short replay (the mock bridge answers at once) */
    echo(13390, raw); CHECK(HP.prog_echoes == 2 && run_due(13890));    /* echo 2: the replay opened the window again */
    echo(14140, raw); CHECK(HP.prog_echoes == 3 && HP.held);            /* echo 3: hold - the KMD reverts */
    /* the way back: a new program resets the count; a sink that takes it sends no echo */
    CHECK(ps5_hp_program_mode(&HP, &IO, &PKT, PS5_MODE_1080P60, 0, 0, st, res, &n) == 0);
    ps5_hp_program_done(&HP, 0, 25000);
    CHECK(HP.prog_seq == 2 && HP.prog_echoes == 0);
    for (uint64_t t = 25000; t < 40000; t += 250) tick(t);
    CHECK(HP.prog_echoes == 0);
    /* one HDMI handshake blip after a mode change is no rejection (many TVs do it once) */
    mock_reset(); hp_setup(PS5_HP_PICK, 0);
    CHECK(ps5_hp_program_timing(&HP, &IO, &PKT, &ps5_display_modes[PS5_MODE_2160P60].t, 0, 0, st, res, &n) == 0);
    ps5_hp_program_done(&HP, 0, 20000);
    echo(20250, raw); CHECK(HP.prog_echoes == 1 && run_due(20750));
    for (uint64_t t = 20750; t < 40000; t += 250) tick(t);
    CHECK(HP.prog_echoes == 1 && !HP.held);
    /* a failed program counts nothing */
    ps5_hp_program_done(&HP, -3, 41000); CHECK(HP.prog_seq == 1 && HP.prog_echoes == 1);
}
/* v1.29: the sink of the last pick sending its EDID again is not picked again (each pick = a KMD replug + mode change) */
static void test_pick_not_repeated(void)
{
    uint8_t dell[256], raw[256];
    CHECK(load("dell-s3422dwg-edid.bin", dell, 256) == 256);
    mock_reset(); hp_setup(PS5_HP_PICK, 1);
    raw_edid(EDID_A, raw); queue_edid(raw, 256, 256); tick(1200);
    raw_edid(dell, raw); queue_edid(raw, 256, 256); tick(1500);
    CHECK(HP.pick_new && HP.pick.seq == 1); HP.pick_new = 0;
    queue_unplug(); queue_edid(raw, 256, 256); tick(20000);
    CHECK(!HP.pick_new && HP.pick.seq == 1);
    raw_edid(EDID_A, raw); queue_unplug(); queue_edid(raw, 256, 256); tick(40000);
    CHECK(HP.pick_new && HP.pick.seq == 2); HP.pick_new = 0;
    for (unsigned i = 0; i < 5; i++) { queue_unplug(); queue_edid(raw, 256, 256); tick(60000 + i * 20000); }
    CHECK(!HP.pick_new && HP.pick.seq == 2);
    /* v1.30: behind VERDE the Dell ultrawide gets a stock mode (FLAVA3 picks 3440x1440@100) */
    mock_reset(); verde_setup(PS5_HP_PICK);
    raw_edid(EDID_A, raw); queue_edid(raw, 256, 256); tick(1200);
    raw_edid(dell, raw); queue_edid(raw, 256, 256); tick(1500);
    CHECK(HP.pick_new && HP.pick.mode_id != PS5_MODE_3440P100 && ps5_hdmi_mode_stock(&ps5_display_modes[HP.pick.mode_id].t));
}

/* v1.33: VERDE re-detects the sink after every output start and after events-on (status 03, unplug 01, EDID 02 of the same
 * sink). Times and order of the first block are the driver log of selfcheck 2026-12-01 21:46 (PS5 Slim, ps5pwr 1.30, GPU driver
 * 0.7.216.1238): events-on 7110, unplug 7376, EDID 7626; the GPU driver's 3840x2160 program done 12390, unplug 12641, EDID
 * 12892. There: a boot replay, an abort at stage 13, two short replays and the hold. Now: nothing is replayed. */
static void verde_arm(unsigned mode, uint64_t now)
{
    hp_setup(mode, 0);
    HP.cfg.converter = PS5_HP_CONVERTER_VERDE;
    ps5_hp_arm_reset(&HP, now);                                  /* events-on with the converter known, as hp_arm() */
}
static unsigned rd_gate_stage = 99;
static int rd_gate(void *ctx, unsigned index, unsigned stage, int after)
{
    (void)ctx; (void)index;
    if (!after && stage == rd_gate_stage) queue_unplug();        /* the report of stage 3's start arrives while this stage runs */
    return 0;
}
static void test_verde_redetect(void)
{
    uint8_t raw[256], other[256]; raw_edid(EDID_A, raw); raw_edid(EDID_B, other);
    unsigned st[PS5_HP_MAX_STAGES], n; int res[PS5_HP_MAX_STAGES];
    /* 1. v1.36.40: events-on(1) on VERDE with boot EDID runs one clean boot restore replay (no false KMD unplug),
     *    absorbs its own post-replay report via redetect_open, and then handles the GPU driver's 4K60 program */
    mock_reset(); verde_arm(PS5_HP_PICK, 7110);
    queue_unplug(); tick(7376);
    CHECK(!ps5_hp_unplug_notify_due(&HP, 8200) && !HP.kmd_disconnected);   /* boot arm_probe must not disconnect KMD */
    queue_edid(raw, 256, 256); tick(7626);
    CHECK(HP.pending && HP.c.unplug == 1 && HP.c.edid == 1 && HP.c.scheduled == 1);
    CHECK(run_due(8126) && HP.c.replays == 1 && HP.c.replay_ok == 1);
    queue_unplug(); tick(8376); queue_edid(raw, 256, 256); tick(8626);     /* post-replay report absorbed */
    for (uint64_t t = 8876; t < 10000; t += 250) { tick(t); CHECK(!run_due(t)); }
    CHECK(HP.c.replays == 1 && HP.c.redetect == 2);
    rd_gate_stage = 12;                                          /* the report comes in while the audio stage runs */
    CHECK(ps5_hp_program_timing(&HP, &IO, &PKT, &ps5_display_modes[PS5_MODE_2160P60].t, rd_gate, 0, st, res, &n) == 0);
    rd_gate_stage = 99;
    CHECK(n == 9 && st[8] == 13 && res[8] == 0);                 /* all stages ran: unmute and audio were not cut off */
    ps5_hp_program_done(&HP, 0, 12390);
    tick(12641);                                                 /* the queued unplug */
    queue_edid(raw, 256, 256); tick(12892);
    CHECK(!HP.pending && !HP.held && HP.echo_n == 0 && HP.c.echoes == 0 && HP.prog_echoes == 0 && HP.c.redetect == 4);
    for (uint64_t t = 13142; t < 60000; t += 250) { tick(t); CHECK(!run_due(t)); }
    CHECK(HP.c.replays == 1 && HP.prog_seq == 1 && HP.prog_echoes == 0 && HP.source == PS5_HP_SRC_PROGRAM);
    /* 2. a real cable unplug >= 800 ms notifies KMD (EdidBytes=0); replugging the same sink queues an immediate reconnect
     *    pick (so KMD runs a full synchronized DCN DP0 + VERDE HpProgram) and arms the 6000 ms fallback replay */
    queue_unplug(); tick(60000);
    CHECK(HP.unplugged && HP.c.redetect == 4 && !ps5_hp_unplug_notify_due(&HP, 60500));
    CHECK(ps5_hp_unplug_notify_due(&HP, 60800) == 1 && HP.kmd_disconnected == 1 && HP.pick_new == 1 && HP.pick.edid_bytes == 0);
    HP.pick_new = 0;
    queue_edid(raw, 256, 256); tick(63000);
    CHECK(HP.pending && HP.pick_new == 1 && HP.pick.edid_bytes == 256 && !HP.kmd_disconnected && !HP.reconnect_pick_pending);
    CHECK(HP.due_ms == 63000 + PS5_HP_PICK_GRACE_MS && !ps5_hp_due(&HP, 63500));
    HP.pick_new = 0;
    /* KMD takes ownership via ps5_hp_program_timing (cancelling the fallback replay) and clears unplugged/kmd_disconnected */
    rd_gate_stage = 12;
    CHECK(ps5_hp_program_timing(&HP, &IO, &PKT, &ps5_display_modes[PS5_MODE_2160P60].t, rd_gate, 0, st, res, &n) == 0);
    rd_gate_stage = 99;
    ps5_hp_program_done(&HP, 0, 63600);
    CHECK(!HP.pending && !HP.unplugged && !HP.kmd_disconnected && !HP.reconnect_pick_pending);
    tick(63750); queue_edid(raw, 256, 256); tick(64000);
    CHECK(!HP.pending && !HP.held && HP.c.redetect == 6);
    rd_gate_stage = 12;
    CHECK(ps5_hp_audio_refresh(&HP, &IO, &PKT, rd_gate, 0) == 0);
    rd_gate_stage = 99;
    ps5_hp_program_done(&HP, 0, 64100);
    tick(64150);
    for (uint64_t t = 64250; t < 120000; t += 250) { tick(t); CHECK(!run_due(t)); }
    CHECK(HP.c.replays == 1 && HP.c.echoes == 0);
    /* 3. the report during a replay does not abort it (v1.30 log: "replay aborted (-21) at stage 13") */
    mock_reset(); verde_arm(PS5_HP_REPLAY_BOOT, 1000);
    queue_unplug(); queue_edid(raw, 256, 256); tick(20000);      /* real replug, long after events-on */
    CHECK(HP.pending);
    rd_gate_stage = 11;
    { int r = ps5_hp_replay(&HP, &IO, &PKT, rd_gate, 0); rd_gate_stage = 99; CHECK(r == 0); ps5_hp_replay_done(&HP, r, 22500); }
    tick(22750); queue_edid(raw, 256, 256); tick(23000);
    CHECK(HP.c.replay_ok == 1 && HP.c.replay_abort == 0 && !HP.pending && HP.c.redetect == 2);
    /* ... but an unplug before the start stage is a real one and stops the replay */
    queue_unplug(); queue_edid(raw, 256, 256); tick(40000);
    rd_gate_stage = 1;
    { int r = ps5_hp_replay(&HP, &IO, &PKT, rd_gate, 0); rd_gate_stage = 99; CHECK(r == PS5_HP_ABORT_UNPLUG); ps5_hp_replay_done(&HP, r, 40600); }
    CHECK(HP.c.replay_abort == 1);
    /* 4. a second unplug inside the window is a real one: the sink's next EDID is answered */
    mock_reset(); verde_arm(PS5_HP_PICK, 1000);
    CHECK(ps5_hp_program_mode(&HP, &IO, &PKT, PS5_MODE_1080P60, 0, 0, st, res, &n) == 0);
    ps5_hp_program_done(&HP, 0, 20000);
    queue_unplug(); tick(20250); queue_edid(raw, 256, 256); tick(20500);
    CHECK(!HP.pending && HP.c.redetect == 2);
    queue_unplug(); tick(21000);                                 /* the user pulls the cable 1 s after the mode change */
    CHECK(HP.unplugged && HP.c.redetect == 2);
    queue_edid(raw, 256, 256); tick(22000);
    CHECK(HP.pending && HP.pick_new == 1 && HP.due_ms == 22000 + PS5_HP_PICK_GRACE_MS);
    CHECK(run_due(22000 + PS5_HP_PICK_GRACE_MS) && HP.c.replays == 1);
    /* 5. another sink's EDID inside the window is a change of sink, not the report */
    mock_reset(); verde_arm(PS5_HP_PICK, 1000);
    CHECK(ps5_hp_program_mode(&HP, &IO, &PKT, PS5_MODE_1080P60, 0, 0, st, res, &n) == 0);
    ps5_hp_program_done(&HP, 0, 20000);
    queue_unplug(); tick(20250); queue_edid(other, 256, 256); tick(20500);
    CHECK(HP.pick_new && HP.pick.seq == 1 && HP.pending && HP.c.redetect == 1);
    /* 6. the window closes: an unplug 3 s after the start is a plain one, no echo */
    mock_reset(); verde_arm(PS5_HP_PICK, 1000);
    CHECK(ps5_hp_program_mode(&HP, &IO, &PKT, PS5_MODE_1080P60, 0, 0, st, res, &n) == 0);
    ps5_hp_program_done(&HP, 0, 20000);
    queue_unplug(); tick(20000 + PS5_HP_GUARD_MS);
    CHECK(HP.unplugged && HP.c.redetect == 0 && HP.c.echoes == 0);
    /* 7. which converter does what */
    CHECK(ps5_hp_converter_redetects(PS5_HP_CONVERTER_VERDE) && !ps5_hp_converter_redetects(PS5_HP_CONVERTER_FLAVA3));
    CHECK(ps5_hp_converter_confirmed(PS5_HP_CONVERTER_FLAVA3) && ps5_hp_converter_confirmed(PS5_HP_CONVERTER_VERDE));
}

static void test_flava3_scdc_clear(void)
{
    /* v1.33 (GitHub #42): on an SCDC-capable HDMI 2.0 sink, programming a mode <= 340 MHz on FLAVA3 must write
     * SCDC TMDS_Config 0x20 = 0x00 (0x7c00=0x00 + 0x7a80={a8,20,00,80}) so TVs with HDMI Deep Color ON leave 1/40
     * scrambling cleanly; an HDMI 1.4 sink without SCDC must not receive that SCDC I2C write. */
    uint8_t edid_scdc[256];
    memset(edid_scdc, 0, sizeof edid_scdc);
    memcpy(edid_scdc, EDID_A, 128);
    edid_scdc[126] = 1;
    uint8_t s = 0; for (int i = 0; i < 127; i++) s += edid_scdc[i]; edid_scdc[127] = (uint8_t)-s;
    /* CTA-861 block with HF-VSDB (OUI C4-5D-D8, ver 1, max TMDS 600 MHz = 120*5, flags 0x80 = SCDC_Present) */
    edid_scdc[128] = 0x02; edid_scdc[129] = 0x03; edid_scdc[130] = 4 + 8; edid_scdc[131] = 0x00;
    edid_scdc[132] = 0x67; edid_scdc[133] = 0xd8; edid_scdc[134] = 0x5d; edid_scdc[135] = 0xc4;
    edid_scdc[136] = 0x01; edid_scdc[137] = 120;  edid_scdc[138] = 0x80; edid_scdc[139] = 0x00;
    s = 0; for (int i = 128; i < 255; i++) s += edid_scdc[i]; edid_scdc[255] = (uint8_t)-s;

    unsigned st[PS5_HP_MAX_STAGES], n; int res[PS5_HP_MAX_STAGES];
    static const uint8_t scdc_clr[6] = { 0x7a, 0x80, 0xa8, 0x20, 0x00, 0x80 };
    int found_scdc = 0, found_no_scdc = 0;

    /* 1) SCDC sink + 1080p60 (<= 340 MHz) -> stage 5 must contain SCDC clear */
    mock_reset(); hp_setup(PS5_HP_REPLAY_BOOT, 0);
    memcpy(HP.boot_edid, edid_scdc, sizeof edid_scdc); HP.boot_edid_bytes = sizeof edid_scdc;
    CHECK(ps5_hp_program_mode(&HP, &IO, &PKT, PS5_MODE_1080P60, 0, 0, st, res, &n) == 0);
    for (unsigned i = 0; i < M.submits; i++)
        for (unsigned j = 0; j + sizeof scdc_clr <= M.sub_len[i]; j++)
            if (!memcmp(M.sub[i] + j, scdc_clr, sizeof scdc_clr)) found_scdc = 1;
    CHECK(found_scdc == 1);

    /* 2) Non-SCDC sink (EDID_A, HDMI 1.4) + 1080p60 -> stage 5 must NOT touch SCDC */
    mock_reset(); hp_setup(PS5_HP_REPLAY_BOOT, 0);
    memcpy(HP.boot_edid, EDID_A, 128); HP.boot_edid_bytes = 128;
    CHECK(ps5_hp_program_mode(&HP, &IO, &PKT, PS5_MODE_1080P60, 0, 0, st, res, &n) == 0);
    for (unsigned i = 0; i < M.submits; i++)
        for (unsigned j = 0; j + sizeof scdc_clr <= M.sub_len[i]; j++)
            if (!memcmp(M.sub[i] + j, scdc_clr, sizeof scdc_clr)) found_no_scdc = 1;
    CHECK(found_no_scdc == 0);
}

static void test_verde_hdr_and_linkup(void)
{
    uint8_t dell[256], raw[256];
    CHECK(load("dell-s3422dwg-edid.bin", dell, 256) == 256);

    /* 1. VERDE with verde_hide_hdr = 1 strips CTA HDR static metadata block & counts event 3 */
    mock_reset(); verde_setup(PS5_HP_PICK);
    HP.verde_hide_hdr = 1;
    uint8_t ev3[4] = { 0, PS5_HP_EV_LINK_UP, 0, 0 };
    ps5_hp_note(&HP, PS5_HP_SERVICE_HDMI, 0x8000, ev3, sizeof(ev3));
    CHECK(HP.verde_link_up == 1);
    raw_edid(dell, raw); queue_edid(raw, 256, 256); tick(1200);
    /* Dell S3422DWG EDID has CTA HDR static metadata block (tag 7 ext 6): must be stripped & valid checksum */
    CHECK(HP.verde_hdr_stripped == 1);
    uint8_t sum = 0; for (unsigned i = 0; i < 128; i++) sum = (uint8_t)(sum + HP.pub_edid[128 + i]);
    CHECK(sum == 0);

    /* 2. FLAVA3 never strips HDR even if verde_hide_hdr = 1, and never increments verde_link_up */
    mock_reset(); hp_setup(PS5_HP_PICK, 0);
    HP.verde_hide_hdr = 1;
    ps5_hp_note(&HP, PS5_HP_SERVICE_HDMI, 0x8000, ev3, sizeof(ev3));
    CHECK(HP.verde_link_up == 0);
    raw_edid(dell, raw); queue_edid(raw, 256, 256); tick(1200);
    CHECK(HP.verde_hdr_stripped == 0);
}

static void test_verde_hotplug_storm_guard(void)
{
    uint8_t raw[256], other[256];
    raw_edid(EDID_A, raw); raw_edid(EDID_B, other);

    /* 1. VERDE with verde_hotplug_guard = 1: 4 identical-EDID hotplugs in 120 s allowed (spaced >30 s so 60 s rate hold does not trip),
     * 5th and 6th suppressed even after 120 s until a physical unplug or a different sink's EDID arrives */
    mock_reset(); verde_arm(PS5_HP_PICK, 1000);
    HP.verde_hotplug_guard = 1;
    uint64_t t = 20000;
    for (unsigned i = 0; i < 4; i++, t += 32000) {
        queue_edid(raw, 256, 256); tick(t);
        CHECK(HP.pending && run_due(t + 500));
        CHECK(HP.verde_hp_suppressed == 0);
    }
    CHECK(HP.c.replay_ok == 4 && HP.verde_same_edids == 4 && !HP.held);
    /* 5th identical EDID at 20000 + 4*32000 - 10000 = 138000 (118 s <= 120 s from 20000): suppressed */
    queue_edid(raw, 256, 256); tick(138000);
    CHECK(!HP.pending && HP.verde_hp_suppressed == 1 && HP.verde_same_edids == 5);
    /* 6th identical EDID even much later (still latched until real replug or EDID change) */
    queue_edid(raw, 256, 256); tick(300000);
    CHECK(!HP.pending && HP.verde_hp_suppressed == 2);
    /* Real unplug resets latch -> next EDID schedules replay normally */
    queue_unplug(); tick(310000);
    CHECK(HP.verde_same_edids == 0);
    queue_edid(raw, 256, 256); tick(311000);
    CHECK(HP.pending && HP.pick_new == 1 && run_due(311000 + PS5_HP_PICK_GRACE_MS) && HP.c.replay_ok == 5);

    /* 2. Different sink EDID resets latch too */
    mock_reset(); verde_arm(PS5_HP_PICK, 1000);
    HP.verde_hotplug_guard = 1;
    t = 20000;
    for (unsigned i = 0; i < 4; i++, t += 32000) { queue_edid(raw, 256, 256); tick(t); CHECK(run_due(t + 500)); }
    queue_edid(raw, 256, 256); tick(138000);
    CHECK(!HP.pending && HP.verde_hp_suppressed == 1);
    queue_edid(other, 256, 256); tick(145000);
    CHECK(HP.pending && HP.verde_same_edids == 0 && HP.pick.seq == 1);

    /* 3. After >120 s without hitting 5, the window resets and the 5th is allowed */
    mock_reset(); verde_arm(PS5_HP_PICK, 1000);
    HP.verde_hotplug_guard = 1;
    t = 20000;
    for (unsigned i = 0; i < 4; i++, t += 32000) { queue_edid(raw, 256, 256); tick(t); CHECK(run_due(t + 500)); }
    queue_edid(raw, 256, 256); tick(20000 + PS5_HP_VERDE_STORM_WINDOW_MS + 1000);
    CHECK(HP.pending && HP.verde_hp_suppressed == 0 && HP.verde_same_edids == 1);

    /* 4. FLAVA3 is never gated by VERDE storm guard even when verde_hotplug_guard = 1 */
    mock_reset(); hp_setup(PS5_HP_PICK, 0);
    HP.verde_hotplug_guard = 1;
    t = 20000;
    for (unsigned i = 0; i < 4; i++, t += 32000) { queue_edid(raw, 256, 256); tick(t); CHECK(run_due(t + 500)); }
    queue_edid(raw, 256, 256); tick(138000);
    CHECK(HP.pending && HP.verde_hp_suppressed == 0);
}

struct frl_settle_cap {
    unsigned sleeps[8];
    unsigned sleep_at_submit[8];
    unsigned nsleep;
    int in_gate;
    int slept_in_gate;
};
static void frl_settle_sleep(void *ctx, unsigned ms) {
    struct frl_settle_cap *c = (struct frl_settle_cap *)ctx;
    if (c->in_gate) c->slept_in_gate = 1;
    if (c->nsleep < 8) {
        c->sleeps[c->nsleep] = ms;
        c->sleep_at_submit[c->nsleep] = M.submits;
        c->nsleep++;
    }
}
static int frl_settle_gate(void *ctx, unsigned idx, unsigned stage, int after) {
    struct frl_settle_cap *c = (struct frl_settle_cap *)ctx;
    (void)idx; (void)stage;
    c->in_gate = !after;
    return 0;
}

static void test_flava3_frl_to_tmds_settle(void)
{
    /* #132: switching FLAVA3 from active FRL (4K@120Hz) -> TMDS (4K@60Hz) must send
     * msg_disable_encode + SCDC 0x31=0x00, wait 50 ms OUTSIDE the ICC gate before TMDS
     * stages begin, and clear HP.frl_active == 0. */
    struct ps5_timing t4k60 = { 594000, 3840, 3840 + 176, 3840 + 264, 4400, 2160, 2160 + 8, 2160 + 18, 2250, 1, 1 };
    static const uint8_t scdc_frl_clr[6] = { 0x7a, 0x80, 0xa8, 0x31, 0x00, 0x80 };
    struct frl_settle_cap cap;
    unsigned st[PS5_HP_MAX_STAGES], n = 0;
    int res[PS5_HP_MAX_STAGES];
    int scdc_idx = -1;

    memset(&cap, 0, sizeof cap);
    mock_reset(); hp_setup(PS5_HP_PICK, 0);
    HP.frl_active = 1;
    HP.sleep_ms = frl_settle_sleep;
    HP.sleep_ctx = &cap;

    int rc = ps5_hp_program_timing(&HP, &IO, &PKT, &t4k60, frl_settle_gate, &cap, st, res, &n);
    CHECK(rc == 0 && !HP.frl_active && !cap.in_gate);
    CHECK(cap.nsleep == 1 && cap.sleeps[0] == 50 && !cap.slept_in_gate);
    for (unsigned i = 0; i < M.submits; i++)
        for (unsigned j = 0; j + sizeof scdc_frl_clr <= M.sub_len[i]; j++)
            if (!memcmp(M.sub[i] + j, scdc_frl_clr, sizeof scdc_frl_clr)) { scdc_idx = (int)i; break; }
    CHECK(scdc_idx >= 0 && cap.sleep_at_submit[0] == (unsigned)(scdc_idx + 1));
    CHECK(M.submits > cap.sleep_at_submit[0]); /* TMDS stages followed the 50 ms settle */
}

static void test_flava3_frl_failure_cleanup(void)
{
    /* v1.36.10 (GitHub #122): if FLAVA3 FRL training times out at step 23 (-110, 0x7019 bit 6 = 0),
     * ps5_hp_program_timing must run ps5_flava3_frl_cleanup (disable_encode + SCDC 0x31=0x00)
     * before returning to TMDS so the sink/bridge is not left in broken FRL state. */
    struct ps5_timing t4k120 = { 1188000, 3840, 3840 + 176, 3840 + 264, 4400, 2160, 2160 + 8, 2160 + 18, 2250, 1, 1 };
    unsigned st[PS5_HP_MAX_STAGES], n = 0;
    int res[PS5_HP_MAX_STAGES];
    static const uint8_t scdc_frl_clr[6] = { 0x7a, 0x80, 0xa8, 0x31, 0x00, 0x80 };
    int found_scdc_clr = 0;

    mock_reset(); hp_setup(PS5_HP_PICK, 0);
    M.regs[0x7019] = 0x00;                                  /* bit 6 never rises -> step 22 (with 0x7c00=0) returns -110 */
    int rc = ps5_hp_program_timing(&HP, &IO, &PKT, &t4k120, 0, 0, st, res, &n);
    CHECK(rc == -110 && n == 1 && st[0] == 22 && res[0] == -110);
    CHECK(!HP.frl_active && HP.last_stage == 22);
    for (unsigned i = 0; i < M.submits; i++)
        for (unsigned j = 0; j + sizeof scdc_frl_clr <= M.sub_len[i]; j++)
            if (!memcmp(M.sub[i] + j, scdc_frl_clr, sizeof scdc_frl_clr)) found_scdc_clr = 1;
    CHECK(found_scdc_clr == 1);
}

struct audio_cap { unsigned st[4]; unsigned n; };
static int audio_cap_gate(void *ctx, unsigned idx, unsigned stage, int after) {
    struct audio_cap *cap = (struct audio_cap *)ctx;
    (void)idx;
    if (!after && cap && cap->n < 4) cap->st[cap->n++] = stage;
    return 0;
}

static void test_hp_audio_refresh(void)
{
    struct audio_cap cap;
    memset(&cap, 0, sizeof cap);
    mock_reset(); hp_setup(PS5_HP_PICK, 0);
    CHECK(ps5_hp_audio_refresh(&HP, &IO, &PKT, audio_cap_gate, &cap) == 0);
    /* v1.36.22 (#145): quiesce (mute 0x70a8[2]=1, clear 0x7203[4]) + stage 12 + stage 13 */
    CHECK(cap.n == 3 && cap.st[0] == 12 && cap.st[1] == 12 && cap.st[2] == 13);
    CHECK(M.submits == 3);
    static const uint8_t mute_70a8[4] = { 0x70, 0xa8, 0x04, 0x04 };
    static const uint8_t clr_7203[4]  = { 0x72, 0x03, 0x00, 0x10 };
    int saw_mute = 0, saw_clr = 0;
    for (unsigned j = 0; j + 4 <= M.sub_len[0]; j++) {
        if (!memcmp(M.sub[0] + j, mute_70a8, 4)) saw_mute = 1;
        if (!memcmp(M.sub[0] + j, clr_7203, 4)) saw_clr = 1;
    }
    CHECK(saw_mute && saw_clr);
    /* v1.36.24: VERDE audio refresh sends mute (EV 5,1) + stage 12 + stage 13 */
    mock_reset(); hp_setup(PS5_HP_PICK, 0);
    HP.cfg.converter = PS5_HP_CONVERTER_VERDE;
    memset(&cap, 0, sizeof cap);
    CHECK(ps5_hp_audio_refresh(&HP, &IO, &PKT, audio_cap_gate, &cap) == 0);
    CHECK(cap.n == 3 && cap.st[0] == 12 && cap.st[1] == 12 && cap.st[2] == 13);
    CHECK(M.submits == 3);
    /* VERDE mute quiesce is event minor 5 val 1 (packet code 4) */
    static const uint8_t verde_mute[5] = { 0x05, 0x05, 0x05, 0x01, 0x01 };
    int saw_vmute = 0;
    for (unsigned j = 0; j + 5 <= M.sub_len[0]; j++)
        if (!memcmp(M.sub[0] + j, verde_mute, 5)) saw_vmute = 1;
    CHECK(saw_vmute);
    /* v1.36.24: deferred +600 ms audio refresh schedules, fires at deadline, and cancels on real unplug (past 3 s arm redetect) */
    ps5_hp_schedule_audio_refresh(&HP, 4000, 600);
    CHECK(!ps5_hp_audio_refresh_due(&HP, 4599));
    CHECK(ps5_hp_audio_refresh_due(&HP, 4600));
    uint8_t u01[4] = { 0x00, PS5_HP_EV_UNPLUG, 0x00, 0x00 };
    ps5_hp_note(&HP, PS5_HP_SERVICE_HDMI, 0x8001, u01, sizeof(u01));
    ps5_hp_process(&HP, 4600);
    CHECK(!ps5_hp_audio_refresh_due(&HP, 5000));
    /* v1.36.24: FLAVA3 HDCP abort (event 04) within 5 s window schedules stages 11+13 unmute */
    mock_reset(); hp_setup(PS5_HP_PICK, 0);
    ps5_hp_program_done(&HP, 0, 5000);
    uint8_t e04[4] = { 0x00, 0x04, 0x00, 0x00 };
    ps5_hp_note(&HP, PS5_HP_SERVICE_HDMI, 0x8001, e04, sizeof(e04));
    ps5_hp_process(&HP, 6000);
    CHECK(ps5_hp_hdcp_unmute_due(&HP));
    memset(&cap, 0, sizeof cap);
    CHECK(ps5_hp_hdcp_unmute(&HP, &IO, &PKT, audio_cap_gate, &cap) == 0);
    CHECK(cap.n == 2 && cap.st[0] == 11 && cap.st[1] == 13);
    CHECK(!ps5_hp_hdcp_unmute_due(&HP));
}

static void test_rapid_sink_swap_inside_guard(void)
{
    uint8_t raw_a[256], raw_b[256];
    raw_edid(EDID_A, raw_a);
    raw_edid(EDID_B, raw_b);

    /* Plugging a DIFFERENT sink's EDID inside the 3000 ms guard window (even when unplugged == 0)
     * must clear guard/redetect and immediately schedule a fresh pick/replay. */
    mock_reset(); verde_arm(PS5_HP_PICK, 1000);
    unsigned st[PS5_HP_MAX_STAGES], n; int res[PS5_HP_MAX_STAGES];
    CHECK(ps5_hp_program_mode(&HP, &IO, &PKT, PS5_MODE_1080P60, 0, 0, st, res, &n) == 0);
    ps5_hp_program_done(&HP, 0, 20000);
    CHECK(HP.guard_until_ms == 0 || HP.redetect_until_ms > 20000);
    /* Establish active sink A cleanly first (normalizes pub_edid through edid_event). */
    HP.unplugged = 0;
    HP.baseline_done = 1;
    queue_edid(raw_a, 256, 256);
    tick(20100);
    HP.pending = 0; HP.pick_new = 0;
    uint32_t seq_a = HP.pick.seq;
    /* Simulate replay_ok setting guard_until_ms = 23000 while unplugged == 0. */
    HP.guard_until_ms = 23000;
    HP.redetect_until_ms = 23000;
    HP.redetect_edid = 0;
    HP.unplugged = 0;
    /* Same sink inside guard window MUST still be ignored. */
    unsigned gi0 = HP.c.guard_ignored, rd0 = HP.c.redetect;
    queue_edid(raw_a, 256, 256);
    tick(20500);
    CHECK(HP.c.guard_ignored == gi0 + 1 || HP.c.redetect == rd0 + 1);
    CHECK(!HP.pending && !HP.pick_new);
    /* Different sink inside guard window MUST NOT be ignored -> fresh pick & replay scheduled immediately. */
    HP.guard_until_ms = 23000;
    HP.redetect_until_ms = 23000;
    HP.redetect_edid = 0;
    HP.unplugged = 0;
    queue_edid(raw_b, 256, 256);
    tick(20800);
    CHECK(HP.pick_new == 1 && HP.pick.seq == seq_a + 1 && HP.pending == 1);
    CHECK(HP.guard_until_ms == 0 && HP.redetect_until_ms == 0);
    CHECK(HP.due_ms == 20800 + PS5_HP_PICK_GRACE_MS);
}


/* ------------------------------------------------------------------ v1.37 VERDE (PS5 Slim) native HDMI 2.1 FRL */
static void verde_put_dtd(uint8_t *b, const struct ps5_timing *t)
{
    unsigned p = t->clock_khz / 10, hb = t->ht - t->h, vb = t->vt - t->v;
    unsigned hf = t->hs - t->h, hw = t->he - t->hs, vf = t->vs - t->v, vw = t->ve - t->vs;
    b[0] = p & 255; b[1] = p >> 8; b[2] = t->h & 255; b[3] = hb & 255; b[4] = ((t->h >> 8) << 4) | (hb >> 8);
    b[5] = t->v & 255; b[6] = vb & 255; b[7] = ((t->v >> 8) << 4) | (vb >> 8);
    b[8] = hf & 255; b[9] = hw & 255; b[10] = ((vf & 15) << 4) | (vw & 15);
    b[11] = ((hf >> 8) << 6) | ((hw >> 8) << 4) | ((vf >> 4) << 2) | (vw >> 4);
    b[17] = 0x18 | (t->hpos << 1) | (t->vpos << 2);
}
static void verde_finish_blk(uint8_t *blk) { unsigned s = 0; for (int i = 0; i < 127; i++) s += blk[i]; blk[127] = (uint8_t)(-(int)s); }
static void make_verde_tv(uint8_t e[256], uint8_t max_frl, int y422)
{
    static const uint8_t hdr[8] = { 0, 0xff, 0xff, 0xff, 0xff, 0xff, 0xff, 0 };
    const struct ps5_timing t4k60 = { 594000, 3840, 4016, 4104, 4400, 2160, 2168, 2178, 2250, 1, 1 };
    memset(e, 0, 256);
    memcpy(e, hdr, 8); e[18] = 1; e[19] = 4; e[126] = 1;
    verde_put_dtd(e + 54, &t4k60);
    verde_finish_blk(e);
    uint8_t *x = e + 128; unsigned i = 4;
    x[0] = 2; x[1] = 3; x[3] = y422 ? 0x70 : 0x40;
    x[i++] = (2 << 5) | 5; x[i++] = 16; x[i++] = 63; x[i++] = 97; x[i++] = 117; x[i++] = 118;
    { uint8_t v[] = { (3 << 5) | 7, 0x03, 0x0c, 0x00, 0x10, 0x00, 0x00, 60 }; memcpy(x + i, v, 8); i += 8; }
    { uint8_t v[] = { (3 << 5) | 7, 0xd8, 0x5d, 0xc4, 0x01, 120, 0x88, (uint8_t)(max_frl << 4) }; memcpy(x + i, v, 8); i += 8; }
    x[2] = (uint8_t)i;
    verde_finish_blk(x);
}
static unsigned vfl_sleeps, vfl_link_after;
static void vfl_sleep(void *ctx, unsigned ms)
{
    (void)ctx; (void)ms;
    vfl_sleeps++;
    if (vfl_link_after && vfl_sleeps == vfl_link_after) {
        uint8_t p[4] = { 0, PS5_HP_EV_LINK_UP, 0, 0 };
        queue_note(PS5_HP_SERVICE_HDMI, 0x8000, p, sizeof(p));
        (void)ps5_hp_poll(&HP, &IO, 10000);
    }
}
static unsigned vfl_gate_abort_at, vfl_gate_open, vfl_gate_calls;
static int vfl_gate(void *ctx, unsigned idx, unsigned stage, int after)
{
    (void)ctx; (void)stage;
    vfl_gate_calls++;
    if (!after) {
        if (idx == vfl_gate_abort_at) return 1;
        CHECK(vfl_gate_open == 0); vfl_gate_open = 1;
    } else { CHECK(vfl_gate_open == 1); vfl_gate_open = 0; }
    return 0;
}
static int pkt_eq(int idx, const struct ps5_hdmi_commands *exp)
{
    return idx < 64 && M.sub_len[idx] == exp->used && memcmp(M.sub[idx], exp->data, exp->used) == 0;
}
static int buf_has(const uint8_t *hay, unsigned hlen, const uint8_t *ndl, unsigned nlen)
{
    for (unsigned i = 0; i + nlen <= hlen; i++) if (!memcmp(hay + i, ndl, nlen)) return 1;
    return 0;
}
static void test_verde_frl(void)
{
    struct ps5_timing k120 = { 1188000, 3840, 4016, 4104, 4400, 2160, 2168, 2178, 2250, 1, 1 };  /* VIC 118 */
    struct ps5_timing k60  = {  594000, 3840, 4016, 4104, 4400, 2160, 2168, 2178, 2250, 1, 1 };  /* VIC 97 */
    unsigned st[PS5_HP_MAX_STAGES], n = 0; int res[PS5_HP_MAX_STAGES];
    struct ps5_hdmi_commands exp;
    uint8_t tv[256], raw[256];

    /* 1. ps5_hp_verde_frl_rate: needs VerdeFrl=1, sink FRL >= 4 and YCbCr 4:2:2. */
    mock_reset(); verde_arm(PS5_HP_REPLAY_BOOT, 1000);
    HP.verde_frl = 1; HP.pub_bytes = 0;
    make_verde_tv(tv, 4, 1); memcpy(HP.boot_edid, tv, 256); HP.boot_edid_bytes = 256;
    CHECK(ps5_hp_verde_frl_rate(&HP) == 4);
    HP.verde_frl = 0; CHECK(ps5_hp_verde_frl_rate(&HP) == 0); HP.verde_frl = 1;
    make_verde_tv(tv, 3, 1); memcpy(HP.boot_edid, tv, 256); CHECK(ps5_hp_verde_frl_rate(&HP) == 0);
    make_verde_tv(tv, 4, 0); memcpy(HP.boot_edid, tv, 256); CHECK(ps5_hp_verde_frl_rate(&HP) == 0);
    make_verde_tv(tv, 4, 1);

    /* 2. EDID event publishes rate 4 on VERDE when enabled; 0 when disabled or sink loses FRL. */
    mock_reset(); verde_arm(PS5_HP_PICK, 1000); HP.verde_frl = 1;
    raw_edid(tv, raw); queue_edid(raw, 256, 256); tick(20000);
    CHECK(HP.frl_rate == 4 && HP.pub_bytes == 256);
    HP.verde_frl = 0; queue_unplug(); tick(30000);
    queue_edid(raw, 256, 256); tick(31200);
    CHECK(HP.frl_rate == 0);
    HP.verde_frl = 1;
    raw_edid(tv, raw); queue_unplug(); tick(40000); queue_edid(raw, 256, 256); tick(41200);
    CHECK(HP.frl_rate == 4);
    make_verde_tv(tv, 3, 1); raw_edid(tv, raw); queue_unplug(); tick(50000); queue_edid(raw, 256, 256); tick(51200);
    CHECK(HP.frl_rate == 0);
    make_verde_tv(tv, 4, 1);

    /* 3. program_timing: VERDE FRL refused unless VerdeFrl=1. */
    mock_reset(); verde_arm(PS5_HP_REPLAY_BOOT, 1000); HP.sleep_ms = vfl_sleep; HP.verde_frl = 0;
    CHECK(ps5_hp_program_timing(&HP, &IO, &PKT, &k120, 0, 0, st, res, &n) == PS5_HP_NO_MODE);
    CHECK(M.submits == 0 && !HP.frl_active);

    /* 4. program_timing: VERDE FRL 4K120 full sequence, link-up event seen on the first wait tick. */
    mock_reset(); verde_arm(PS5_HP_REPLAY_BOOT, 1000);
    HP.sleep_ms = vfl_sleep; HP.sleep_ctx = 0; HP.verde_frl = 1; vfl_sleeps = 0; vfl_link_after = 1;
    CHECK(ps5_hp_program_timing(&HP, &IO, &PKT, &k120, 0, 0, st, res, &n) == 0);
    CHECK(n == 1 && HP.frl_active == 1 && HP.generic == 1 && HP.source == PS5_HP_SRC_PROGRAM && HP.mode_id == PS5_MODE_COUNT);
    CHECK(HP.gen_t.clock_khz == 1188000 && HP.gen_t.h == 3840 && HP.gen_t.v == 2160 && HP.frl_rate == 4);
    CHECK(M.submits == 9 && M.reg_reads == 1 && vfl_sleeps == 1 && HP.verde_link_up == 1);
    CHECK(ps5_verde_frl_init_pkt(0, &exp) == 0 && pkt_eq(0, &exp));
    CHECK(M.sub_len[1] == 9 && M.sub[1][0] == 4 && buf_has(M.sub[1], M.sub_len[1], (const uint8_t[]){ 5, 5, 5, 1, 1 }, 5));
    CHECK(M.sub[2][0] == 0 && M.sub_len[2] == 31 && buf_has(M.sub[2], M.sub_len[2], (const uint8_t[]){ 7, 0x90, 0x03, 0x1e, 0x04, 0x01, 0x01, 0, 0, 0 }, 10));
    CHECK(ps5_verde_frl_output_sequence_pkt(&exp) == 0 && pkt_eq(3, &exp));
    CHECK(ps5_verde_frl_packet_sequence_pkt(118, &exp) == 0 && pkt_eq(4, &exp));
    CHECK(M.sub_len[5] == 28 && buf_has(M.sub[5], M.sub_len[5], (const uint8_t[]){ 3, 8, 2, 1, 0, 0x40, 0x01, 0x02 }, 8));
    CHECK(M.sub[6][0] == 0 && M.sub_len[6] == 18 && buf_has(M.sub[6], M.sub_len[6], (const uint8_t[]){ 5, 5, 3, 1, 2 }, 5));
    CHECK(ps5_verde_video_stage_mode(&HP.cfg, 12, 0, &exp) == 0 && pkt_eq(7, &exp));
    CHECK(ps5_verde_video_stage_mode(&HP.cfg, 13, 0, &exp) == 0 && pkt_eq(8, &exp));

    /* 5. hotplug replay of the active VERDE FRL mode resends the same 9 packets and waits for event 3 again. */
    static uint8_t prog_pkt[9][0x7e4]; static unsigned prog_len[9];
    for (unsigned i = 0; i < 9; i++) { memcpy(prog_pkt[i], M.sub[i], M.sub_len[i]); prog_len[i] = M.sub_len[i]; }
    M.submits = 0; M.reg_reads = 0; vfl_sleeps = 0; vfl_link_after = 1;
    CHECK(ps5_hp_replay(&HP, &IO, &PKT, 0, 0) == 0 && HP.frl_active == 1 && M.submits == 9 && vfl_sleeps == 1);
    for (unsigned i = 0; i < 9 && i < M.submits; i++)
        CHECK(M.sub_len[i] == prog_len[i] && memcmp(M.sub[i], prog_pkt[i], prog_len[i]) == 0);
    CHECK(buf_has((const uint8_t *)last_log, (unsigned)strlen(last_log), (const uint8_t *)"VERDE FRL", 9));

    /* 6. back to TMDS: cleanup initVerde is submitted first, frl_active clears, capability rate stays 4. */
    M.submits = 0; M.reg_reads = 0;
    CHECK(ps5_hp_program_timing(&HP, &IO, &PKT, &k60, 0, 0, st, res, &n) == 0);
    CHECK(HP.frl_active == 0 && HP.frl_rate == 4 && HP.generic == 1 && HP.gen_t.clock_khz == 594000);
    CHECK(M.submits >= 10 && ps5_verde_frl_init_pkt(0, &exp) == 0 && pkt_eq(0, &exp));
    CHECK(M.sub_len[0] == 70);

    /* 7. no link-up event: 3.5 s wait (35 ticks) is accepted because HDCP is off (Linux verde_wait_link). */
    mock_reset(); verde_arm(PS5_HP_REPLAY_BOOT, 1000);
    HP.sleep_ms = vfl_sleep; HP.verde_frl = 1; vfl_sleeps = 0; vfl_link_after = 0;
    CHECK(ps5_hp_program_timing(&HP, &IO, &PKT, &k120, 0, 0, st, res, &n) == 0);
    CHECK(HP.frl_active == 1 && vfl_sleeps == 35 && HP.verde_link_up == 0 && M.submits == 9);

    /* 8. gate stop in the second transaction (initVerde): ABORT_STOP, no further submits and no cleanup. */
    mock_reset(); verde_arm(PS5_HP_REPLAY_BOOT, 1000);
    HP.sleep_ms = vfl_sleep; HP.verde_frl = 1; vfl_sleeps = 0; vfl_link_after = 1;
    vfl_gate_abort_at = 1; vfl_gate_calls = vfl_gate_open = 0;
    CHECK(ps5_hp_program_timing(&HP, &IO, &PKT, &k120, vfl_gate, 0, st, res, &n) == PS5_HP_ABORT_STOP);
    CHECK(M.submits == 0 && !HP.frl_active && HP.last_stage == 2 && vfl_gate_open == 0);
    vfl_gate_abort_at = 0xffffffffu;

    /* 9. gate covers every transaction (read + 9 submits = 10 tx, 20 callbacks) and balances acquire/release. */
    mock_reset(); verde_arm(PS5_HP_REPLAY_BOOT, 1000);
    HP.sleep_ms = vfl_sleep; HP.verde_frl = 1; vfl_sleeps = 0; vfl_link_after = 1;
    vfl_gate_calls = vfl_gate_open = 0;
    CHECK(ps5_hp_program_timing(&HP, &IO, &PKT, &k120, vfl_gate, 0, st, res, &n) == 0);
    CHECK(vfl_gate_calls == 20 && vfl_gate_open == 0 && HP.frl_active == 1);
}

int main(int argc, char **argv)
{
    verbose = argc > 1 && !strcmp(argv[1], "-v");
    make_edid(EDID_A, 0x1234); make_edid(EDID_B, 0x4321);
    struct { const char *name; void (*fn)(void); } t[] = {
        { "wire filtering (0x24 accepted, wrong lengths dropped)", test_wire_filtering },
        { "endless notification stream terminates", test_endless_stream_terminates },
        { "replay once per event, byte-identical firmware packets", test_replay_once_per_event },
        { "short list and 3440 geometry stage", test_short_list_and_geometry },
        { "bounded retries with backoff", test_retry_with_backoff },
        { "unplug cancels / aborts", test_unplug_cancels_and_aborts },
        { "baseline report and other sink", test_baseline_and_other_sink },
        { "events-on answered with 01+02 (edid5) = one replay", test_arm_sequence_like_edid5 },
        { "log-only and unknown mode", test_log_only_and_unknown_mode },
        { "rate hold", test_rate_hold },
        { "gate stop", test_gate_stop },
        { "HDMI events packet", test_events_packet },
        { "mode sources (variable, bridge readback)", test_mode_sources },
        { "v1.13 pick from the Dell and UGREEN EDIDs", test_pick_real_edids },
        { "v1.13 pick on another sink (HotplugMode 4)", test_pick_on_other_sink },
        { "v1.13 program bridge for a mode id", test_program_mode },
        { "v1.18 VERDE replay (TV off/on, replug)", test_verde_replay },
        { "v1.18/v1.32 VERDE modes (stock 1440p, 1440p120/ultrawide up to 600 MHz, manual boot mode)", test_verde_modes },
        { "v1.28 program bridge for a timing (generic modes)", test_program_timing },
        { "v1.30 echo: short list, hold after 3, program opens the window", test_echo_loop },
        { "v1.29 same sink is not picked again", test_pick_not_repeated },
        { "v1.31 verdict: echoes since the last program (4K60 the sink drops)", test_program_verdict },
        { "v1.33 VERDE re-detection after our own start: no replay, no echo, no verdict (field trace)", test_verde_redetect },
        { "v1.33 FLAVA3 SCDC clear on <=340 MHz for SCDC sinks only (#42)", test_flava3_scdc_clear },
        { "v1.36 VERDE CTA HDR EDID strip and event 3 link-up tracking (c8fe83a4)", test_verde_hdr_and_linkup },
        { "v1.36 VERDE identical-EDID hotplug storm guard (ps5-linux)", test_verde_hotplug_storm_guard },
        { "v1.36.10 FLAVA3 FRL failure SCDC/encode cleanup (#122)", test_flava3_frl_failure_cleanup },
        { "v1.36.49 FLAVA3 FRL->TMDS 50 ms sink settle outside ICC gate (#132)", test_flava3_frl_to_tmds_settle },
        { "v1.36.24 FLAVA3+VERDE audio refresh, +600 ms defer, and HDCP event 04 unmute", test_hp_audio_refresh },
        { "v1.36.44 rapid sink swap inside guard window picks immediately", test_rapid_sink_swap_inside_guard },
        { "v1.37 VERDE native HDMI 2.1 FRL (VerdeFrl=1) program/replay/TMDS cleanup", test_verde_frl },
    };
    for (unsigned i = 0; i < sizeof(t) / sizeof(t[0]); i++) {
        int before = failures;
        t[i].fn();
        printf("%s %s\n", failures == before ? "ok  " : "FAIL", t[i].name);
    }
    printf("%d checks, %d failures, %u log lines\n", checks, failures, log_lines);
    return failures != 0;
}
