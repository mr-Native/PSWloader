/* SPDX-License-Identifier: GPL-2.0-only
 * ps5btx-quirks.h - PS5 IW620 (USB 1286:2059) HCI event filter & workarounds.
 *
 * Ports the two PS5 IW620 Bluetooth firmware fixes from ps5-linux drivers/bluetooth/btusb.c
 * (commits c5f999d7 and 14728289):
 *   1. Legacy LE & host address resolution: mask broken LL Privacy (0x40) and Extended
 *      Advertising (0x10) in LE_Read_Local_Supported_Features (0x2003), plus LE Set Default
 *      PHY (octet 35 bit 5 = 0x20) and LE Set Extended Scan Parameters / LE Extended Create
 *      Connection (octet 37 bits 5 & 7) in Read_Local_Supported_Commands (0x1002). Extended LE
 *      never complete on IW620 and LL Privacy hides bonded BLE devices.
 *   2. Repeated Link Key Request after Just Works pairing: IW620 firmware sends a spurious
 *      HCI_EV_LINK_KEY_REQ (0x17) within 2 s of HCI_EV_LINK_KEY_NOTIFY (0x18) for Just Works
 *      keys (type 4 = Unauth P-192, type 7 = Unauth P-256). Answer with HCI_OP_LINK_KEY_REPLY
 *      (0x040B), securely wipe the key, and absorb the single matching Command Complete so the
 *      Windows BthMini command-credit counter stays exact.
 *
 * Freestanding pure C: compiled identically in kernel mode (ps5btx.c) and host unit tests.
 */
#ifndef PS5BTX_QUIRKS_H
#define PS5BTX_QUIRKS_H

#define PS5_IW620_USB_VID               0x1286u
#define PS5_IW620_USB_PID               0x2059u

#define PS5_HCI_EV_CMD_COMPLETE         0x0Eu
#define PS5_HCI_EV_LINK_KEY_REQ         0x17u
#define PS5_HCI_EV_LINK_KEY_NOTIFY      0x18u

#define PS5_HCI_OP_LINK_KEY_REPLY       0x040Bu
#define PS5_HCI_OP_READ_LOCAL_COMMANDS  0x1002u
#define PS5_HCI_OP_LE_READ_LOCAL_FEAT   0x2003u

#define PS5_HCI_LE_LL_PRIVACY           0x40u
#define PS5_HCI_LE_EXT_ADV              0x10u
#define PS5_HCI_CMD35_LE_SET_DEF_PHY    0x20u /* Core Spec Vol 2 Part E 6.27: Octet 35 bit 5 */
#define PS5_HCI_CMD37_LE_EXT_SCAN_CONN  (0x20u | 0x80u)

#define PS5_HCI_LK_UNAUTH_P192          0x04u
#define PS5_HCI_LK_UNAUTH_P256          0x07u

#define PS5_IW620_LK_WINDOW_MS          2000ULL
#define PS5_IW620_LK_REPLY_CMD_LEN      25u   /* opcode(2) + plen(1) + bdaddr(6) + key(16) */

enum ps5_iw620_bt_action {
    PS5_BT_PASS = 0,
    PS5_BT_DROP = 1,
    PS5_BT_INJECT_LK_REPLY = 2
};

struct ps5_iw620_bt_quirks {
    int enabled_le;
    int enabled_lk;
    unsigned char lk_bdaddr[6];
    unsigned char lk_key[16];
    unsigned long long lk_time_ms;
    int lk_valid;
    int pending_reply_cc;
    unsigned int masked_le_features;
    unsigned int masked_le_cmds;
    unsigned int lk_replied;
    unsigned int lk_cc_absorbed;
};

static __inline void ps5_bt_wipe(void *p, unsigned int n)
{
    volatile unsigned char *b = (volatile unsigned char *)p;
    for (unsigned int i = 0; i < n; i++) b[i] = 0;
}

static __inline void ps5_iw620_bt_init(struct ps5_iw620_bt_quirks *q,
                                       unsigned short vid, unsigned short pid,
                                       int enable_le, int enable_lk)
{
    ps5_bt_wipe(q, (unsigned int)sizeof(*q));
    if (vid == PS5_IW620_USB_VID && pid == PS5_IW620_USB_PID) {
        q->enabled_le = enable_le ? 1 : 0;
        q->enabled_lk = enable_lk ? 1 : 0;
    }
}

static __inline void ps5_iw620_bt_clear_key(struct ps5_iw620_bt_quirks *q)
{
    ps5_bt_wipe(q->lk_key, sizeof(q->lk_key));
    ps5_bt_wipe(q->lk_bdaddr, sizeof(q->lk_bdaddr));
    q->lk_valid = 0;
    q->lk_time_ms = 0;
}

/* Filter one complete HCI event buffer (ev[0]=evt_code, ev[1]=param_len, len == 2 + ev[1]).
 * May patch ev in-place for CMD_COMPLETE capability masking.
 * Returns PS5_BT_INJECT_LK_REPLY and populates out_cmd[25] when the caller must transmit
 * HCI_OP_LINK_KEY_REPLY directly to the controller and drop the event. */
static __inline enum ps5_iw620_bt_action
ps5_iw620_bt_filter_event(struct ps5_iw620_bt_quirks *q,
                          unsigned char *ev, unsigned int len,
                          unsigned long long now_ms,
                          unsigned char out_cmd[PS5_IW620_LK_REPLY_CMD_LEN])
{
    if (!q || !ev || len < 2u) return PS5_BT_PASS;
    if (!q->enabled_le && !q->enabled_lk) return PS5_BT_PASS;

    unsigned char evt = ev[0];
    unsigned int plen = len - 2u;

    if (evt == PS5_HCI_EV_CMD_COMPLETE && plen >= 4u) {
        unsigned short opcode = (unsigned short)(ev[3] | ((unsigned short)ev[4] << 8));
        unsigned char status = ev[5];
        if (opcode == PS5_HCI_OP_LINK_KEY_REPLY && q->pending_reply_cc) {
            q->pending_reply_cc = 0;
            q->lk_cc_absorbed++;
            return PS5_BT_DROP;
        }
        if (q->enabled_le && status == 0u) {
            if (opcode == PS5_HCI_OP_LE_READ_LOCAL_FEAT && plen >= 4u + 8u) {
                ev[6] &= (unsigned char)~PS5_HCI_LE_LL_PRIVACY;
                ev[7] &= (unsigned char)~PS5_HCI_LE_EXT_ADV;
                q->masked_le_features++;
            } else if (opcode == PS5_HCI_OP_READ_LOCAL_COMMANDS && plen >= 4u + 38u) {
                ev[6 + 35] &= (unsigned char)~PS5_HCI_CMD35_LE_SET_DEF_PHY;
                ev[6 + 37] &= (unsigned char)~PS5_HCI_CMD37_LE_EXT_SCAN_CONN;
                q->masked_le_cmds++;
            }
        }
        return PS5_BT_PASS;
    }

    if (evt == PS5_HCI_EV_LINK_KEY_NOTIFY && q->enabled_lk && plen >= 23u) {
        unsigned char key_type = ev[2 + 6 + 16];
        if (key_type == PS5_HCI_LK_UNAUTH_P192 || key_type == PS5_HCI_LK_UNAUTH_P256) {
            for (unsigned int i = 0; i < 6u; i++) q->lk_bdaddr[i] = ev[2u + i];
            for (unsigned int i = 0; i < 16u; i++) q->lk_key[i] = ev[8u + i];
            q->lk_time_ms = now_ms;
            q->lk_valid = 1;
        } else {
            ps5_iw620_bt_clear_key(q);
        }
        return PS5_BT_PASS;
    }

    if (evt == PS5_HCI_EV_LINK_KEY_REQ && q->enabled_lk && q->lk_valid && plen >= 6u) {
        int same = 1;
        for (unsigned int i = 0; i < 6u; i++) {
            if (ev[2u + i] != q->lk_bdaddr[i]) { same = 0; break; }
        }
        int fresh = (now_ms >= q->lk_time_ms) && ((now_ms - q->lk_time_ms) <= PS5_IW620_LK_WINDOW_MS);
        if (same && fresh && out_cmd) {
            out_cmd[0] = (unsigned char)(PS5_HCI_OP_LINK_KEY_REPLY & 0xFFu);
            out_cmd[1] = (unsigned char)(PS5_HCI_OP_LINK_KEY_REPLY >> 8);
            out_cmd[2] = 22u;
            for (unsigned int i = 0; i < 6u; i++) out_cmd[3u + i] = q->lk_bdaddr[i];
            for (unsigned int i = 0; i < 16u; i++) out_cmd[9u + i] = q->lk_key[i];
            ps5_iw620_bt_clear_key(q);
            q->pending_reply_cc = 1;
            q->lk_replied++;
            return PS5_BT_INJECT_LK_REPLY;
        }
        ps5_iw620_bt_clear_key(q);
        return PS5_BT_PASS;
    }

    return PS5_BT_PASS;
}

#endif /* PS5BTX_QUIRKS_H */
