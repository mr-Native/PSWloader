#!/usr/bin/env python3
"""Host tests for the VERDE (PS5 Slim) HDMI 2.1 FRL packet builders and startup sequence."""
import pathlib
import subprocess
import tempfile
import unittest

HERE = pathlib.Path(__file__).resolve().parent

HARNESS = r"""
#include <assert.h>
#include <stdint.h>
#include <stdio.h>
#include <string.h>
#include "verde-frl.h"

/* ---- fake ICC transport: records every submitted packet, answers register reads ---- */
static uint8_t req_log[16][0x800];
static unsigned req_used[16];
static unsigned submits;
static uint8_t read_status;
static int fail_read;
static int fail_submit_at = -1; /* fails once, on this submit index */

static int buf_contains(const uint8_t *hay, unsigned used, const uint8_t *ndl, unsigned nlen) {
    if (nlen > used) return 0;
    for (unsigned i = 0; i <= used - nlen; i++) if (memcmp(hay + i, ndl, nlen) == 0) return 1;
    return 0;
}

static int last_contains(const uint8_t *ndl, unsigned nlen, unsigned idx) {
    unsigned used = idx == 0xffffu ? (submits ? req_used[submits - 1] : 0) : req_used[idx];
    const uint8_t *hay = idx == 0xffffu ? (submits ? req_log[submits - 1] : 0) : req_log[idx];
    if (nlen > used) return 0;
    for (unsigned i = 0; i <= used - nlen; i++) if (memcmp(hay + i, ndl, nlen) == 0) return 1;
    return 0;
}

int ps5_icc_query_events(const struct ps5_icc_io *io, uint8_t svc, uint16_t type,
                         const uint8_t *req, unsigned req_bytes,
                         uint8_t *reply, unsigned reply_cap, unsigned *reply_bytes,
                         ps5_icc_notification cb, void *ctx) {
    (void)io; (void)cb; (void)ctx;
    assert(svc == 0x10 && type == 0);
    assert(req && req_bytes > 0 && req_bytes <= sizeof(req_log[0]));
    if (req[0] == 4 && req_bytes == 12 && req[1] == 12 && req[3] == 1 && req[4] == 1 && req[5] == 8) { /* ps5_hdmi_register_read */
        if (fail_read) return -5;
        assert(reply_cap >= 8u + req[8]);
        memset(reply, 0, 8u + req[8]);
        reply[4] = 1; reply[5] = req[8]; reply[6] = req[9]; reply[7] = req[10];
        reply[8] = read_status;
        *reply_bytes = 8u + req[8];
        return 0;
    }
    if (fail_submit_at >= 0 && (int)submits == fail_submit_at) {
        fail_submit_at = -1;
        submits++;
        return -3;
    }
    assert(submits < 16);
    memcpy(req_log[submits], req, req_bytes);
    req_used[submits] = req_bytes;
    submits++;
    reply[0] = 0; reply[1] = 0;
    *reply_bytes = 2;
    return 0;
}

/* Timing helpers from ps5-display-mode.c, stubbed to keep this test focused on the wire protocol. */
uint8_t ps5_cea_vic_of(const struct ps5_timing *t) {
    if (t && t->h == 3840 && t->v == 2160 && t->clock_khz == 1188000) return 118;
    if (t && t->h == 3840 && t->v == 2160 && t->clock_khz == 594000) return 97;
    return 0;
}
uint8_t ps5_hdmi_frl_selector(const struct ps5_timing *t) {
    uint8_t vic = ps5_cea_vic_of(t);
    return (vic == 118 || vic == 117) ? 11 : 0;
}

/* ---- helpers for the program() test ---- */
static unsigned link_count;
static unsigned sleep_calls;
static int link_after_sleeps = -1; /* -1: never */
static void fake_sleep(void *ctx, unsigned ms) {
    (void)ctx; (void)ms;
    sleep_calls++;
    if (link_after_sleeps >= 0 && (int)sleep_calls == link_after_sleeps) link_count++;
}
static unsigned fake_link(void *ctx) { (void)ctx; return link_count; }

static unsigned gate_calls, gate_open;
static int gate_abort_index = -1;
static int fake_gate(void *ctx, unsigned index, unsigned stage, int after) {
    (void)ctx; (void)stage;
    gate_calls++;
    if (!after) {
        if ((int)index == gate_abort_index) return 1;
        assert(gate_open == 0);
        gate_open = 1;
    } else {
        assert(gate_open == 1);
        gate_open = 0;
    }
    return 0;
}

static void reset_fake(void) {
    memset(req_log, 0, sizeof(req_log));
    memset(req_used, 0, sizeof(req_used));
    submits = 0; read_status = 0; fail_read = 0; fail_submit_at = -1;
    link_count = 0; sleep_calls = 0; link_after_sleeps = -1;
    gate_calls = 0; gate_open = 0; gate_abort_index = -1;
}

int main(void) {
    static const struct ps5_timing t4k120 = {1188000, 3840, 4016, 4104, 4400, 2160, 2168, 2178, 2250, 1, 1};
    static const struct ps5_timing t4k60  = {594000,  3840, 4016, 4104, 4400, 2160, 2168, 2178, 2250, 1, 1};
    struct ps5_hdmi_config cfg = {0};
    cfg.converter = 3;
    struct ps5_hdmi_config f3 = {0};
    f3.converter = 2;
    struct ps5_icc_io io = {0};
    struct ps5_hdmi_commands p;

    /* 1. output sequence 0x84: exact size, header, and key commands from Linux frl-verde.inc. */
    assert(ps5_verde_frl_output_sequence_pkt(&p) == 0);
    assert(p.used == 159);
    assert(p.data[0] == 0 && p.data[3] == 1);
    assert(p.data[8] == 0x84 && p.data[9] == 151 && p.data[10] == 16 && p.data[11] == 0);
    {
        const uint8_t wait_102[] = {3, 8, 2, 1, 0, 0x01, 0x02, 0x01};
        const uint8_t audio_block[] = {
            2, 26, 2, 4,
            1, 0x98, 0x00, 0x00,
            1, 0x33, 0xb3, 0x1a,
            1, 0x98, 0x31, 0x80,
            7, 0x98, 0x10, 0x00, 0x79, 0x00, 0x02, 0x0b, 0x00, 0x00,
        };
        const uint8_t w_9200[] = {2, 8, 1, 1, 1, 0x92, 0x00, 0x00};
        const uint8_t mask_108[] = {2, 9, 3, 1, 1, 0x01, 0x08, 0x11, 0x17};
        const uint8_t wait_eq_4001[] = {3, 8, 5, 1, 0, 0x40, 0x01, 0x03};
        const uint8_t last_ws11[] = {2, 8, 1, 1, 1, 0x00, 0x11, 0x01};
        assert(buf_contains(p.data, p.used, wait_102, sizeof(wait_102)));
        assert(buf_contains(p.data, p.used, audio_block, sizeof(audio_block)));
        assert(buf_contains(p.data, p.used, w_9200, sizeof(w_9200)));
        assert(buf_contains(p.data, p.used, mask_108, sizeof(mask_108)));
        assert(buf_contains(p.data, p.used, wait_eq_4001, sizeof(wait_eq_4001)));
        assert(buf_contains(p.data, p.used, last_ws11, sizeof(last_ws11)));
    }
    assert(ps5_hdmi_commands_submit(&io, &p, 0, 0) == 0);

    /* 2. packet sequence 0x8a: AVI is YCbCr 4:2:2 with a valid checksum, SPD, depth, packets, unmute. */
    assert(ps5_verde_frl_packet_sequence_pkt(118, &p) == 0);
    assert(p.used == 141);
    assert(p.data[8] == 0x8a && p.data[9] == 133 && p.data[10] == 6 && p.data[11] == 0);
    {
        const uint8_t *avi = p.data + 4 + 4 + 4 + 4 + 3; /* outer hdr, cmd hdr, seq hdr, block hdr, write hdr */
        assert(avi[0] == 0x02 && avi[1] == 0x0d && avi[3] == 0x20 && avi[4] == 0x28);
        assert(avi[5] == 0x00 && avi[6] == 118 && avi[7] == 0x40);
        unsigned sum = 0x82;
        for (unsigned i = 0; i < 16; i++) sum += avi[i];
        assert((sum & 0xffu) == 0);
        const uint8_t spd_head[] = {28, 0x31, 0xd0, 0x01, 0x19, 0x5f, 0x53, 0x43, 0x45, 0x49, 0x00, 0x00, 0x00, 0x00, 0x50, 0x53, 0x35};
        const uint8_t pkt_block[] = {
            2, 40, 2, 3,
            9, 0x30, 0x33, 0, 0, 0, 0, 0, 0, 0, 0, 0,
            8, 0x30, 0x7a, 0x01, 0x0a, 0x70, 0x01, 0, 0, 0, 0,
            10, 0x30, 0x00, 0x56, 0xaa, 0x00, 0x24, 0x00, 0xa8, 0x00, 0x00, 0x08, 0x80,
        };
        const uint8_t trig[] = {2, 8, 1, 1, 1, 0x30, 0x0a, 0x01};
        const uint8_t mask_105[] = {2, 9, 3, 1, 1, 0x01, 0x05, 0x01, 0x03};
        assert(buf_contains(p.data, p.used, spd_head, sizeof(spd_head)));
        assert(buf_contains(p.data, p.used, pkt_block, sizeof(pkt_block)));
        assert(buf_contains(p.data, p.used, trig, sizeof(trig)));
        assert(buf_contains(p.data, p.used, mask_105, sizeof(mask_105)));
    }
    assert(ps5_hdmi_commands_submit(&io, &p, 0, 0) == 0);
    assert(ps5_verde_frl_packet_sequence_pkt(0, &p) == -1);
    assert(ps5_verde_frl_packet_sequence_pkt(118, 0) == -1);

    /* 3. initVerdeStatus(status): bit 0x10/0x40 add their register handshakes. */
    assert(ps5_verde_frl_init_pkt(0, &p) == 0);
    assert(p.used == 70 && p.data[3] == 6);
    {
        const uint8_t event_stop[] = {5, 5, 3, 1, 0};
        const uint8_t reset_8000[] = {4, 0x80, 0x00, 0x00, 0x01, 0x07, 0x00};
        assert(buf_contains(p.data, p.used, event_stop, sizeof(event_stop)));
        assert(buf_contains(p.data, p.used, reset_8000, sizeof(reset_8000)));
    }
    assert(ps5_verde_frl_init_pkt(0x10, &p) == 0);
    assert(p.used == 102 && p.data[3] == 10);
    {
        const uint8_t wait_f2_10[] = {3, 8, 2, 1, 0, 0x00, 0xf2, 0x10};
        const uint8_t ws_f1_40[] = {2, 8, 1, 1, 1, 0x00, 0xf1, 0x40};
        assert(buf_contains(p.data, p.used, wait_f2_10, sizeof(wait_f2_10)));
        assert(!buf_contains(p.data, p.used, ws_f1_40, sizeof(ws_f1_40)));
    }
    assert(ps5_verde_frl_init_pkt(0x50, &p) == 0);
    assert(p.used == 134 && p.data[3] == 14);
    {
        const uint8_t ws_f1_10[] = {2, 8, 1, 1, 1, 0x00, 0xf1, 0x10};
        const uint8_t ws_f1_40[] = {2, 8, 1, 1, 1, 0x00, 0xf1, 0x40};
        assert(buf_contains(p.data, p.used, ws_f1_10, sizeof(ws_f1_10)));
        assert(buf_contains(p.data, p.used, ws_f1_40, sizeof(ws_f1_40)));
    }
    assert(ps5_verde_frl_init_pkt(0, 0) == -1);

    /* 4. program: rejects wrong converter / non-FRL timing before touching ICC. */
    {
        unsigned step = 99; int seen = 99;
        reset_fake();
        assert(ps5_verde_frl_program_gated(&f3, &io, &p, &t4k120, 0, 0, fake_sleep, 0, fake_link, 0, 0, 0, &step, &seen) == -1);
        assert(ps5_verde_frl_program_gated(&cfg, &io, &p, &t4k60, 0, 0, fake_sleep, 0, fake_link, 0, 0, 0, &step, &seen) == -1);
        assert(submits == 0 && sleep_calls == 0);
    }

    /* 5. program: full success, link-up event observed after one sleep; 9 submissions in order. */
    {
        unsigned step = 99; int seen = 0;
        reset_fake();
        link_after_sleeps = 1;
        assert(ps5_verde_frl_program_gated(&cfg, &io, &p, &t4k120, 0, 0, fake_sleep, 0, fake_link, 0, 0, 0, &step, &seen) == 0);
        assert(step == 0 && seen == 1 && sleep_calls == 1);
        assert(submits == 9);
        assert(req_used[0] == 70);                              /* 1 initVerdeStatus(0) */
        assert(req_log[1][0] == 4 && req_used[1] == 9);          /* 2 audio mute: code 4 + event 5/1 */
        assert(last_contains((const uint8_t[]){5, 5, 5, 1, 1}, 5, 1));
        assert(req_log[2][0] == 0 && req_used[2] == 4 + 9 + 18); /* 3 link config: mask + block */
        assert(last_contains((const uint8_t[]){7, 0x90, 0x03, 0x1e, 0x04, 0x01, 0x01, 0, 0, 0}, 10, 2));
        assert(req_log[3][8] == 0x84 && req_log[3][9] == 151);   /* 4 output sequence 0x84 */
        assert(req_log[4][8] == 0x8a && req_log[4][9] == 133);   /* 5 packet sequence 0x8a (VIC 118) */
        assert(last_contains((const uint8_t[]){3, 8, 2, 1, 0, 0x40, 0x01, 0x02}, 8, 5)); /* 6 DP link training */
        assert(last_contains((const uint8_t[]){5, 5, 3, 1, 2}, 5, 6));                   /* 7 start output */
        assert(req_log[7][0] == 2 && req_log[8][0] == 4);       /* 8/9 audio config + unmute */
        assert(last_contains((const uint8_t[]){5, 5, 5, 1, 0}, 5, 8));
    }

    /* 6. program: no link-up event at all - timeout is accepted (HDCP off), 3500/100 sleeps. */
    {
        unsigned step = 99; int seen = 1;
        reset_fake();
        assert(ps5_verde_frl_program_gated(&cfg, &io, &p, &t4k120, 0, 0, fake_sleep, 0, fake_link, 0, 0, 0, &step, &seen) == 0);
        assert(step == 0 && seen == 0 && sleep_calls == 35 && submits == 9);
    }

    /* 7. program: gate is held only across each transaction, and an abort at tx 2 stops cleanly. */
    {
        unsigned step = 99; int seen = 0;
        reset_fake();
        gate_abort_index = 2;
        assert(ps5_verde_frl_program_gated(&cfg, &io, &p, &t4k120, 0, 0, fake_sleep, 0, fake_link, 0, fake_gate, 0, &step, &seen) == -125);
        assert(step == 3 && gate_open == 0);
        assert(gate_calls == 5); /* acquire/release for tx 0 (read) and 1 (init), then failed acquire for tx 2 */
        assert(submits == 1);    /* init submitted; no cleanup after abort */
    }

    /* 8. program: transport failure on submit 4 -> cleanup initVerdeStatus(0) is sent, step recorded. */
    {
        unsigned step = 0; int seen = 0;
        reset_fake();
        fail_submit_at = 4;
        int r = ps5_verde_frl_program_gated(&cfg, &io, &p, &t4k120, 0, 0, fake_sleep, 0, fake_link, 0, 0, 0, &step, &seen);
        assert(r == -3 && step == 6); /* 5th transaction is step 6 (packet sequence) */
        assert(submits == 6);
        assert(req_log[5][0] == 0 && req_log[5][3] == 6); /* cleanup = initVerdeStatus(0) (6 commands, 70 bytes) */
        assert(last_contains((const uint8_t[]){5, 5, 3, 1, 0}, 5, 0xffffu));
    }

    /* 9. program: register read failure propagates, cleanup still runs. */
    {
        unsigned step = 0; int seen = 0;
        reset_fake();
        fail_read = 1;
        assert(ps5_verde_frl_program_gated(&cfg, &io, &p, &t4k120, 0, 0, fake_sleep, 0, fake_link, 0, 0, 0, &step, &seen) == -5);
        assert(step == 1 && submits == 1);
        assert(last_contains((const uint8_t[]){5, 5, 3, 1, 0}, 5, 0xffffu));
    }

    /* 10. cleanup packet alone: initVerde (+ status 0) builds and submits. */
    {
        reset_fake();
        assert(ps5_verde_frl_cleanup_gated(&cfg, &io, &p, 0, 0, 0, 0) == 0);
        assert(submits == 1 && req_used[0] == 70);
    }

    puts("VERDE_FRL_OK");
    return 0;
}
"""


class VerdeFrlTest(unittest.TestCase):
    def test_verde_frl_packets_and_program(self):
        with tempfile.TemporaryDirectory() as td:
            src = pathlib.Path(td) / "harness.c"
            exe = pathlib.Path(td) / "harness"
            src.write_text(HARNESS)
            subprocess.run(
                [
                    "gcc", "-std=c11", "-Wall", "-Wextra", "-Werror",
                    f"-I{HERE}",
                    str(src),
                    str(HERE / "verde-frl.c"),
                    str(HERE / "verde-video.c"),
                    str(HERE / "hdmi-commands.c"),
                    "-o", str(exe),
                ],
                check=True,
            )
            out = subprocess.check_output([str(exe)], text=True)
            self.assertIn("VERDE_FRL_OK", out)


if __name__ == "__main__":
    unittest.main()
