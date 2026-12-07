/* SPDX-License-Identifier: GPL-2.0-only
 * Host unit tests for ps5btx-quirks.h (PS5 IW620 Bluetooth HCI fixes).
 */
#include <stdio.h>
#include <string.h>
#include "ps5btx-quirks.h"

static int fails = 0;
#define CHECK(c) do { if (!(c)) { fprintf(stderr, "FAIL %s:%d: %s\n", __FILE__, __LINE__, #c); fails++; } } while (0)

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

    if (fails) { fprintf(stderr, "ps5btx_quirks: %d FAIL\n", fails); return 1; }
    printf("ps5btx_quirks: ALL PASS\n");
    return 0;
}
