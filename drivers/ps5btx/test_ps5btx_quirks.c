/* SPDX-License-Identifier: GPL-2.0-only
 * Host unit tests for ps5btx-quirks.h (PS5 IW620 Bluetooth HCI fixes).
 */
#include <stdio.h>
#include <string.h>
#include "ps5btx-quirks.h"

static int fails = 0;
#define CHECK(c) do { if (!(c)) { fprintf(stderr, "FAIL %s:%d: %s\n", __FILE__, __LINE__, #c); fails++; } } while (0)

static void make_ds_acl(unsigned char out[87], unsigned char vf0, unsigned char vf1, unsigned char vf2,
                        unsigned char lb_setup, unsigned char r, unsigned char g, unsigned char b)
{
    memset(out, 0, 87);
    out[0] = 0x02; out[1] = 0x00; out[2] = 83; out[3] = 0;   /* handle 0x0002, acl_len 83 */
    out[4] = 79;   out[5] = 0;    out[6] = 0x42; out[7] = 0; /* l2_len 79, cid 0x0042 */
    out[8] = 0xA2;
    unsigned char *p = &out[9];
    p[0] = 0x31; p[1] = 0x10; p[2] = 0x10;
    p[3] = vf0; p[4] = vf1; p[41] = vf2; p[44] = lb_setup;
    p[47] = r; p[48] = g; p[49] = b;
    unsigned int crc = ps5_ds_bt_crc32(p, 74);
    p[74] = (unsigned char)(crc & 0xFFu);
    p[75] = (unsigned char)((crc >> 8) & 0xFFu);
    p[76] = (unsigned char)((crc >> 16) & 0xFFu);
    p[77] = (unsigned char)((crc >> 24) & 0xFFu);
}

static int check_ds_crc(const unsigned char acl[87])
{
    const unsigned char *p = &acl[9];
    unsigned int got = (unsigned int)p[74] | ((unsigned int)p[75] << 8) |
                       ((unsigned int)p[76] << 16) | ((unsigned int)p[77] << 24);
    return got == ps5_ds_bt_crc32(p, 74);
}

int main(void)
{
    struct ps5_iw620_bt_quirks q;
    unsigned char cmd[PS5_IW620_LK_REPLY_CMD_LEN];

    /* 1. Non-IW620 device (MediaTek 0E8D:3603) must leave all events untouched */
    ps5_iw620_bt_init(&q, 0x0E8Du, 0x3603u, 1, 1);
    {
        unsigned char ev[14] = { 0x0E, 12, 1, 0x03, 0x20, 0x00, 0xFF, 0xFF, 0, 0, 0, 0, 0, 0 };
        CHECK(ps5_iw620_bt_filter_event(&q, ev, sizeof(ev), 100, cmd) == PS5_BT_PASS);
        CHECK(ev[6] == 0xFF && ev[7] == 0xFF);
        CHECK(q.masked_le_features == 0);
    }

    /* 2. IW620 LE features masking (0x2003): clears LL Privacy (0x40) and Ext Adv (0x10) */
    ps5_iw620_bt_init(&q, 0x1286u, 0x2059u, 1, 1);
    {
        unsigned char ev[14] = { 0x0E, 12, 1, 0x03, 0x20, 0x00, 0xFF, 0xFF, 0x55, 0xAA, 0, 0, 0, 0 };
        CHECK(ps5_iw620_bt_filter_event(&q, ev, sizeof(ev), 100, cmd) == PS5_BT_PASS);
        CHECK(ev[6] == (unsigned char)(0xFF & ~0x40));
        CHECK(ev[7] == (unsigned char)(0xFF & ~0x10));
        CHECK(ev[8] == 0x55 && ev[9] == 0xAA);
        CHECK(q.masked_le_features == 1);
    }

    /* 3. IW620 Read Local Supported Commands (0x1002): clears octet 35 bit 5 (0x20) & octet 37 bits 5,7 */
    {
        unsigned char ev[70];
        memset(ev, 0xFF, sizeof(ev));
        ev[0] = 0x0E; ev[1] = 68; ev[2] = 1; ev[3] = 0x02; ev[4] = 0x10; ev[5] = 0x00;
        CHECK(ps5_iw620_bt_filter_event(&q, ev, sizeof(ev), 120, cmd) == PS5_BT_PASS);
        CHECK(ev[6 + 35] == (unsigned char)(0xFF & ~0x20));
        CHECK((ev[6 + 35] & 0x40) != 0); /* bit 6 (LE Set PHY) untouched */
        CHECK(ev[6 + 37] == (unsigned char)(0xFF & ~(0x20 | 0x80)));
        CHECK(ev[6 + 36] == 0xFF && ev[6 + 38] == 0xFF);
        CHECK(q.masked_le_cmds == 1);
    }

    /* 4. Failed Command Complete (status != 0) is NOT modified */
    {
        unsigned char ev[14] = { 0x0E, 12, 1, 0x03, 0x20, 0x01, 0xFF, 0xFF, 0, 0, 0, 0, 0, 0 };
        CHECK(ps5_iw620_bt_filter_event(&q, ev, sizeof(ev), 130, cmd) == PS5_BT_PASS);
        CHECK(ev[6] == 0xFF && ev[7] == 0xFF);
    }

    /* 5. Repeated Link Key Request within 2s of Just Works (P-256 type 7) -> inject reply & absorb CC */
    {
        unsigned char notify[25] = {
            0x18, 23,
            0x11, 0x22, 0x33, 0x44, 0x55, 0x66,
            0xA0, 0xA1, 0xA2, 0xA3, 0xA4, 0xA5, 0xA6, 0xA7,
            0xB0, 0xB1, 0xB2, 0xB3, 0xB4, 0xB5, 0xB6, 0xB7,
            0x07
        };
        CHECK(ps5_iw620_bt_filter_event(&q, notify, sizeof(notify), 1000, cmd) == PS5_BT_PASS);
        CHECK(q.lk_valid == 1);

        unsigned char req[8] = { 0x17, 6, 0x11, 0x22, 0x33, 0x44, 0x55, 0x66 };
        memset(cmd, 0, sizeof(cmd));
        CHECK(ps5_iw620_bt_filter_event(&q, req, sizeof(req), 2500, cmd) == PS5_BT_INJECT_LK_REPLY);
        CHECK(cmd[0] == 0x0B && cmd[1] == 0x04 && cmd[2] == 22);
        CHECK(memcmp(cmd + 3, notify + 2, 6) == 0);
        CHECK(memcmp(cmd + 9, notify + 8, 16) == 0);
        /* Cached key must be wiped immediately */
        unsigned char zeros[16] = { 0 };
        CHECK(q.lk_valid == 0 && memcmp(q.lk_key, zeros, 16) == 0);
        CHECK(q.pending_reply_cc == 1 && q.lk_replied == 1);

        /* First Command Complete(0x040B) is absorbed */
        unsigned char cc[12] = { 0x0E, 10, 1, 0x0B, 0x04, 0x00, 0x11, 0x22, 0x33, 0x44, 0x55, 0x66 };
        CHECK(ps5_iw620_bt_filter_event(&q, cc, sizeof(cc), 2510, cmd) == PS5_BT_DROP);
        CHECK(q.pending_reply_cc == 0 && q.lk_cc_absorbed == 1);

        /* Subsequent host-originated Command Complete(0x040B) passes through */
        CHECK(ps5_iw620_bt_filter_event(&q, cc, sizeof(cc), 2600, cmd) == PS5_BT_PASS);
    }

    /* 6. Expired (> 2s) or wrong bdaddr or Authenticated key type (type 5) -> PASS & wipe */
    {
        unsigned char notify[25] = { 0x18, 23, 1, 2, 3, 4, 5, 6, 9, 9, 9, 9, 9, 9, 9, 9, 9, 9, 9, 9, 9, 9, 9, 9, 0x04 };
        CHECK(ps5_iw620_bt_filter_event(&q, notify, sizeof(notify), 5000, cmd) == PS5_BT_PASS);
        unsigned char req_late[8] = { 0x17, 6, 1, 2, 3, 4, 5, 6 };
        CHECK(ps5_iw620_bt_filter_event(&q, req_late, sizeof(req_late), 7001, cmd) == PS5_BT_PASS);
        CHECK(q.lk_valid == 0);

        CHECK(ps5_iw620_bt_filter_event(&q, notify, sizeof(notify), 8000, cmd) == PS5_BT_PASS);
        unsigned char req_other[8] = { 0x17, 6, 1, 2, 3, 4, 5, 7 };
        CHECK(ps5_iw620_bt_filter_event(&q, req_other, sizeof(req_other), 8100, cmd) == PS5_BT_PASS);
        CHECK(q.lk_valid == 0);

        notify[24] = 0x05; /* Authenticated P-192: do not cache */
        CHECK(ps5_iw620_bt_filter_event(&q, notify, sizeof(notify), 9000, cmd) == PS5_BT_PASS);
        CHECK(q.lk_valid == 0);
    }

    /* 7. Disable toggles work independently */
    ps5_iw620_bt_init(&q, 0x1286u, 0x2059u, 0, 0);
    {
        unsigned char ev[14] = { 0x0E, 12, 1, 0x03, 0x20, 0x00, 0xFF, 0xFF, 0, 0, 0, 0, 0, 0 };
        CHECK(ps5_iw620_bt_filter_event(&q, ev, sizeof(ev), 100, cmd) == PS5_BT_PASS);
        CHECK(ev[6] == 0xFF && ev[7] == 0xFF);
    }

    /* 8. Encryption-before-ACL gate: exact DualSense handle 0x0001 race from PS5 lab */
    {
        struct ps5_enc_gate g;
        unsigned short h = 0, psm = 0;
        ps5_enc_gate_init(&g);

        /* ACL Connection Complete for handle 0x0001, bdaddr 2f:e2:08:46:c7:bc */
        unsigned char conn[13] = { 0x03, 0x0B, 0x00, 0x01, 0x00, 0x2F, 0xE2, 0x08, 0x46, 0xC7, 0xBC, 0x01, 0x00 };
        ps5_enc_gate_on_event(&g, conn, sizeof(conn), 1000);
        CHECK(ps5_enc_is_handle_active(&g, 0x0001));

        /* Unencrypted SDP Conn Req (PSM 0x0001) MUST pass through immediately */
        unsigned char sdp_req[16] = { 0x01, 0x20, 0x0C, 0x00, 0x08, 0x00, 0x01, 0x00, 0x02, 0x01, 0x04, 0x00, 0x01, 0x00, 0x40, 0x00 };
        CHECK(ps5_enc_gate_should_hold(&g, sdp_req, sizeof(sdp_req), 1010, 0, &h, &psm) == 0);

        /* Link Key Request arrives for bdaddr */
        unsigned char lk_req[8] = { 0x17, 0x06, 0x2F, 0xE2, 0x08, 0x46, 0xC7, 0xBC };
        ps5_enc_gate_on_event(&g, lk_req, sizeof(lk_req), 1050);

        /* DualSense sends L2CAP Conn Req PSM 0x0011 (HID Control) BEFORE Encryption Change */
        unsigned char hid_req[16] = { 0x01, 0x20, 0x0C, 0x00, 0x08, 0x00, 0x01, 0x00, 0x02, 0x04, 0x04, 0x00, 0x11, 0x00, 0x41, 0x00 };
        CHECK(ps5_enc_gate_should_hold(&g, hid_req, sizeof(hid_req), 1060, 0, &h, &psm) == 1);
        CHECK(h == 0x0001 && psm == 0x0011);
        CHECK(ps5_enc_gate_poll_release(&g, 0x0001, 1060, 1065) == 0);

        /* Subsequent non-signaling ACL packet on same handle with deferred pkt MUST hold for FIFO order */
        unsigned char data_pkt[10] = { 0x01, 0x20, 0x06, 0x00, 0x02, 0x00, 0x41, 0x00, 0xAA, 0xBB };
        CHECK(ps5_enc_gate_should_hold(&g, data_pkt, sizeof(data_pkt), 1061, 1, &h, &psm) == 1);
        CHECK(ps5_enc_gate_should_hold(&g, data_pkt, sizeof(data_pkt), 1061, 0, &h, &psm) == 0);

        /* Encryption Change (status=0, handle=0x0001, enc=1) arrives at t=1062 */
        unsigned char enc_ev[6] = { 0x08, 0x04, 0x00, 0x01, 0x00, 0x01 };
        ps5_enc_gate_on_event(&g, enc_ev, sizeof(enc_ev), 1062);

        /* Still held during settle window (< 60 ms) */
        CHECK(ps5_enc_gate_poll_release(&g, 0x0001, 1060, 1062) == 0);
        CHECK(ps5_enc_gate_poll_release(&g, 0x0001, 1060, 1121) == 0);
        CHECK(ps5_enc_gate_should_hold(&g, hid_req, sizeof(hid_req), 1121, 0, &h, &psm) == 1);

        /* Released cleanly once settle window passes (>= 60 ms) */
        CHECK(ps5_enc_gate_poll_release(&g, 0x0001, 1060, 1122) == 1);
        CHECK(ps5_enc_gate_should_hold(&g, hid_req, sizeof(hid_req), 1122, 0, &h, &psm) == 0);

        /* Encryption Change=0 resets encrypted state */
        unsigned char enc_off[6] = { 0x08, 0x04, 0x00, 0x01, 0x00, 0x00 };
        ps5_enc_gate_on_event(&g, enc_off, sizeof(enc_off), 1200);
        CHECK(ps5_enc_gate_should_hold(&g, hid_req, sizeof(hid_req), 1205, 0, &h, &psm) == 1);

        /* Timeout fallback releases after PS5_ENC_WAIT_TIMEOUT_MS (600 ms) */
        CHECK(ps5_enc_gate_poll_release(&g, 0x0001, 1205, 1804) == 0);
        CHECK(ps5_enc_gate_poll_release(&g, 0x0001, 1205, 1805) == 2);

        /* Disconnect clears handle slot */
        unsigned char disc[6] = { 0x05, 0x04, 0x00, 0x01, 0x00, 0x16 };
        ps5_enc_gate_on_event(&g, disc, sizeof(disc), 1900);
        CHECK(!ps5_enc_is_handle_active(&g, 0x0001));

        /* HID Interrupt (PSM 0x0013) is held even if ConnComplete/LinkKeyReq wasn't seen yet */
        unsigned char hid_intr[16] = { 0x02, 0x20, 0x0C, 0x00, 0x08, 0x00, 0x01, 0x00, 0x02, 0x05, 0x04, 0x00, 0x13, 0x00, 0x42, 0x00 };
        CHECK(ps5_enc_gate_should_hold(&g, hid_intr, sizeof(hid_intr), 2000, 0, &h, &psm) == 1);
        CHECK(h == 0x0002 && psm == 0x0013);
        CHECK(ps5_enc_gate_poll_release(&g, 0x0002, 2000, 2599) == 0);
        CHECK(ps5_enc_gate_poll_release(&g, 0x0002, 2000, 2600) == 2);

        /* Non-HID PSM (e.g. A2DP 0x0019) passes if no auth seen, holds once HCI_OP_SET_CONN_ENCRYPT sent */
        unsigned char a2dp_req[16] = { 0x03, 0x20, 0x0C, 0x00, 0x08, 0x00, 0x01, 0x00, 0x02, 0x06, 0x04, 0x00, 0x19, 0x00, 0x43, 0x00 };
        CHECK(ps5_enc_gate_should_hold(&g, a2dp_req, sizeof(a2dp_req), 3000, 0, &h, &psm) == 0);
        unsigned char set_enc_cmd[6] = { 0x13, 0x04, 0x03, 0x03, 0x00, 0x01 };
        ps5_enc_gate_on_cmd(&g, set_enc_cmd, sizeof(set_enc_cmd));
        CHECK(ps5_enc_gate_should_hold(&g, a2dp_req, sizeof(a2dp_req), 3001, 0, &h, &psm) == 1);
        CHECK(h == 0x0003 && psm == 0x0019);
    }

    /* 9. DualSense BT Output Report 0x31 lightbar policy filter */
    {
        struct ps5_ds_led_policy pol;
        unsigned char acl[87];
        unsigned int pkt_rgb = 0;
        ps5_ds_led_policy_init(&pol);
        pol.target_rgb = 0x0032C3FFu;
        pol.prev_rgb   = 0x0030B8F0u;

        /* owner_active=0 -> completely transparent (DS4Windows / DSX compatibility) */
        pol.owner_active = 0;
        make_ds_acl(acl, 0x03, 0x04, 0x00, 0x00, 0xFF, 0x00, 0x00);
        CHECK(ps5_ds_led_filter_acl(&pol, acl, sizeof(acl), 0, &pkt_rgb) == 0);
        CHECK(acl[9 + 47] == 0xFF && acl[9 + 48] == 0x00 && acl[9 + 49] == 0x00);

        /* Mode 0 (default: PSWloader overrides): game sends red + rumble -> RGB overwritten, rumble kept, CRC valid */
        pol.owner_active = 1;
        pol.allow_game_led = 0;
        make_ds_acl(acl, 0x03, 0x04 | 0x10, 0x00, 0x00, 0xFF, 0x00, 0x00);
        CHECK(ps5_ds_led_filter_acl(&pol, acl, sizeof(acl), 0, &pkt_rgb) == 2);
        CHECK(pkt_rgb == 0x00FF0000u);
        CHECK(acl[9 + 3] == 0x03); /* rumble untouched */
        CHECK(acl[9 + 4] == 0x14); /* player LED & lightbar flags untouched */
        CHECK(acl[9 + 47] == 0x32 && acl[9 + 48] == 0xC3 && acl[9 + 49] == 0xFF);
        CHECK(check_ds_crc(acl));
        CHECK(pol.overridden_count == 1);

        /* Mode 0: PSWloader's own matching RGB packet is untouched */
        make_ds_acl(acl, 0x00, 0x04, 0x00, 0x00, 0x32, 0xC3, 0xFF);
        CHECK(ps5_ds_led_filter_acl(&pol, acl, sizeof(acl), 0, &pkt_rgb) == 0);

        /* Mode 0: fade-out allowed during 3s connect grace, stripped afterwards */
        make_ds_acl(acl, 0x00, 0x00, 0x02, 0x02, 0x00, 0x00, 0x00);
        CHECK(ps5_ds_led_filter_acl(&pol, acl, sizeof(acl), 1, &pkt_rgb) == 0);
        CHECK(acl[9 + 41] == 0x02);
        CHECK(ps5_ds_led_filter_acl(&pol, acl, sizeof(acl), 0, &pkt_rgb) == 2);
        CHECK(acl[9 + 41] == 0x00 && check_ds_crc(acl));

        /* Mode 0: pure rumble packet without lightbar flags -> untouched */
        make_ds_acl(acl, 0x03, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00);
        CHECK(!ps5_ds_bt_is_led_acl(acl, sizeof(acl)));
        CHECK(ps5_ds_led_filter_acl(&pol, acl, sizeof(acl), 0, &pkt_rgb) == 0);

        /* Mode 1 ("Let game decide"): own target_rgb & prev_rgb pass undetected */
        pol.allow_game_led = 1;
        pol.game_led_count = 0;
        make_ds_acl(acl, 0x00, 0x04, 0x00, 0x00, 0x32, 0xC3, 0xFF);
        CHECK(ps5_ds_led_filter_acl(&pol, acl, sizeof(acl), 0, &pkt_rgb) == 0);
        make_ds_acl(acl, 0x00, 0x04, 0x00, 0x00, 0x30, 0xB8, 0xF0);
        CHECK(ps5_ds_led_filter_acl(&pol, acl, sizeof(acl), 0, &pkt_rgb) == 0);
        CHECK(pol.game_led_count == 0);

        /* Mode 1: connect-grace fade-out does NOT trigger false game detection */
        make_ds_acl(acl, 0x00, 0x00, 0x02, 0x02, 0x00, 0x00, 0x00);
        CHECK(ps5_ds_led_filter_acl(&pol, acl, sizeof(acl), 1, &pkt_rgb) == 0);
        CHECK(pol.game_led_count == 0);

        /* Mode 1: game sends different color -> packet untouched, game_led_count incremented */
        make_ds_acl(acl, 0x00, 0x04, 0x00, 0x00, 0x00, 0xFF, 0x44);
        CHECK(ps5_ds_led_filter_acl(&pol, acl, sizeof(acl), 0, &pkt_rgb) == 1);
        CHECK(acl[9 + 47] == 0x00 && acl[9 + 48] == 0xFF && acl[9 + 49] == 0x44);
        CHECK(pol.game_led_count == 1 && pol.game_led_rgb == 0x0000FF44u);

        /* Mode 1: game sends same RGB alongside rumble (vf0 != 0) -> still detected */
        make_ds_acl(acl, 0x01, 0x04, 0x00, 0x00, 0x32, 0xC3, 0xFF);
        CHECK(ps5_ds_led_filter_acl(&pol, acl, sizeof(acl), 0, &pkt_rgb) == 1);
        CHECK(pol.game_led_count == 2);
    }

    /* MediaTek (0E8D:3603/3605) inquiry & LE scan coexistence guard (#167 / #265) */
    {
        struct ps5_mtk_bt_quirks m;
        ps5_mtk_bt_init(&m, PS5_IW620_USB_VID, 1);
        CHECK(!m.enabled);

        ps5_mtk_bt_init(&m, PS5_MTK_USB_VID, 1);
        CHECK(m.enabled && m.active_conns == 0);

        /* Without active connections, commands pass untouched */
        unsigned char inq[8] = { 0x01, 0x04, 0x05, 0x33, 0x8B, 0x9E, 0x04, 0x00 };
        CHECK(ps5_mtk_bt_filter_cmd(&m, inq, sizeof(inq)) == 0 && inq[6] == 0x04);

        /* BR/EDR Connection Complete (status=0, handle=0x0032) */
        unsigned char cc[13] = { 0x03, 0x0B, 0x00, 0x32, 0x00, 1,2,3,4,5,6, 0x01, 0x00 };
        ps5_mtk_bt_on_event(&m, cc, sizeof(cc));
        CHECK(m.active_conns == 1);

        /* Inquiry clamped 0x04 -> 0x03 (3.84 s) */
        CHECK(ps5_mtk_bt_filter_cmd(&m, inq, sizeof(inq)) == 1 && inq[6] == 0x03);
        CHECK(m.clamped_inquiries == 1);
        CHECK(ps5_mtk_bt_filter_cmd(&m, inq, sizeof(inq)) == 0);

        /* LE Set Scan Parameters: interval=0x0010 == window=0x0010 -> interval doubled to 0x0020 */
        unsigned char lsc[10] = { 0x0B, 0x20, 0x07, 0x01, 0x10, 0x00, 0x10, 0x00, 0x00, 0x00 };
        CHECK(ps5_mtk_bt_filter_cmd(&m, lsc, sizeof(lsc)) == 1);
        CHECK((lsc[4] | ((unsigned int)lsc[5] << 8)) == 0x0020u && m.throttled_le_scans == 1);

        /* LE Set Extended Scan Parameters (1M + Coded PHYs): both throttled */
        unsigned char les[16] = {
            0x41, 0x20, 0x0D, 0x00, 0x00, 0x05,
            0x01, 0x20, 0x00, 0x18, 0x00,   /* 1M: int 0x20 < 2*0x18=0x30 -> 0x30 */
            0x01, 0x40, 0x00, 0x20, 0x00    /* Coded: int 0x40 == 2*0x20 -> untouched */
        };
        CHECK(ps5_mtk_bt_filter_cmd(&m, les, sizeof(les)) == 1);
        CHECK((les[7] | ((unsigned int)les[8] << 8)) == 0x0030u);
        CHECK((les[12] | ((unsigned int)les[13] << 8)) == 0x0040u);

        /* LE Connection Complete adds second handle; Disconn removes both cleanly */
        unsigned char lecc[21];
        memset(lecc, 0, sizeof(lecc));
        lecc[0] = 0x3E; lecc[1] = 19; lecc[2] = 0x01; lecc[3] = 0x00; lecc[4] = 0x41; lecc[5] = 0x00;
        ps5_mtk_bt_on_event(&m, lecc, sizeof(lecc));
        CHECK(m.active_conns == 2);

        unsigned char disc[6] = { 0x05, 0x04, 0x00, 0x32, 0x00, 0x13 };
        ps5_mtk_bt_on_event(&m, disc, sizeof(disc));
        CHECK(m.active_conns == 1);

        /* HCI Reset clears remaining connections */
        unsigned char rst[6] = { 0x0E, 0x04, 0x01, 0x03, 0x0C, 0x00 };
        ps5_mtk_bt_on_event(&m, rst, sizeof(rst));
        CHECK(m.active_conns == 0);
    }

    if (fails) { fprintf(stderr, "ps5btx_quirks: %d FAIL\n", fails); return 1; }
    printf("ps5btx_quirks: ALL PASS\n");
    return 0;
}
