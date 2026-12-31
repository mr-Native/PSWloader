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

/* ------------------------------------------------------------------------------------------------
 * Generic BR/EDR Encryption-before-L2CAP-Service gate
 *
 * Dual-endpoint USB Bluetooth transports (Interrupt IN for HCI Events, Bulk IN for ACL) can
 * deliver an incoming L2CAP Connection Request (e.g. HID Control PSM 0x0011 or HID Interrupt
 * PSM 0x0013) to Windows BthMini/bthport.sys before HCI_EV_ENCRYPTION_CHANGE (0x08) arrives or
 * finishes being processed on the separate event worker path. When that race hits, bthport.sys
 * logs BthMini Event ID 24 ("no encryption before service-level connection"), refuses the L2CAP
 * channel with Result=0x0003 (Security Block), and disconnects with reason 0x05.
 *
 * Holding non-SDP L2CAP Connection Requests (never SDP PSM 0x0001) until Encryption Change=1
 * plus a short settle window eliminates the race with zero latency impact on active HID streams.
 */
#define PS5_HCI_EV_CONN_COMPLETE        0x03u
#define PS5_HCI_EV_DISCONN_COMPLETE     0x05u
#define PS5_HCI_EV_ENC_CHANGE           0x08u

#define PS5_HCI_OP_AUTH_REQUESTED       0x0411u
#define PS5_HCI_OP_SET_CONN_ENCRYPT     0x0413u

#define PS5_L2CAP_CID_SIGNALING         0x0001u
#define PS5_L2CAP_CODE_CONN_REQ         0x02u
#define PS5_L2CAP_PSM_SDP               0x0001u
#define PS5_L2CAP_PSM_HID_CTRL          0x0011u
#define PS5_L2CAP_PSM_HID_INTR          0x0013u

#define PS5_ENC_MAX_HANDLES             8u
#define PS5_ENC_WAIT_TIMEOUT_MS         600ULL
#define PS5_ENC_SETTLE_MS               60ULL

struct ps5_enc_slot {
    int in_use;
    unsigned short handle;
    unsigned char bdaddr[6];
    int auth_seen;
    int enc;
    unsigned long long conn_ms;
    unsigned long long enc_ms;
};

struct ps5_enc_gate {
    struct ps5_enc_slot slots[PS5_ENC_MAX_HANDLES];
    unsigned int held_count;
    unsigned int released_count;
    unsigned int timeout_count;
};

static __inline void ps5_enc_gate_init(struct ps5_enc_gate *g)
{
    ps5_bt_wipe(g, (unsigned int)sizeof(*g));
}

static __inline struct ps5_enc_slot *
ps5_enc_find_handle(struct ps5_enc_gate *g, unsigned short handle, int create)
{
    struct ps5_enc_slot *empty = (struct ps5_enc_slot *)0;
    for (unsigned int i = 0; i < PS5_ENC_MAX_HANDLES; i++) {
        if (g->slots[i].in_use && g->slots[i].handle == handle)
            return &g->slots[i];
        if (!g->slots[i].in_use && !empty)
            empty = &g->slots[i];
    }
    if (!create) return (struct ps5_enc_slot *)0;
    if (!empty) empty = &g->slots[0];
    ps5_bt_wipe(empty, (unsigned int)sizeof(*empty));
    empty->in_use = 1;
    empty->handle = handle;
    return empty;
}

static __inline struct ps5_enc_slot *
ps5_enc_find_bdaddr(struct ps5_enc_gate *g, const unsigned char bdaddr[6])
{
    for (unsigned int i = 0; i < PS5_ENC_MAX_HANDLES; i++) {
        if (!g->slots[i].in_use) continue;
        int eq = 1;
        for (unsigned int b = 0; b < 6u; b++) {
            if (g->slots[i].bdaddr[b] != bdaddr[b]) { eq = 0; break; }
        }
        if (eq) return &g->slots[i];
    }
    return (struct ps5_enc_slot *)0;
}

static __inline int ps5_enc_is_handle_active(const struct ps5_enc_gate *g, unsigned short handle)
{
    if (!g) return 0;
    for (unsigned int i = 0; i < PS5_ENC_MAX_HANDLES; i++) {
        if (g->slots[i].in_use && g->slots[i].handle == handle) return 1;
    }
    return 0;
}

static __inline void ps5_enc_gate_on_event(struct ps5_enc_gate *g,
                                           const unsigned char *ev, unsigned int len,
                                           unsigned long long now_ms)
{
    if (!g || !ev || len < 2u) return;
    unsigned char evt = ev[0];
    unsigned int plen = len - 2u;

    if (evt == PS5_HCI_EV_CONN_COMPLETE && plen >= 11u) {
        if (ev[2] == 0u && ev[11] == 0x01u) { /* status OK, ACL link */
            unsigned short h = (unsigned short)((ev[3] | ((unsigned short)ev[4] << 8)) & 0x0FFFu);
            struct ps5_enc_slot *s = ps5_enc_find_handle(g, h, 1);
            s->in_use = 1;
            s->handle = h;
            for (unsigned int i = 0; i < 6u; i++) s->bdaddr[i] = ev[5u + i];
            s->auth_seen = 0;
            s->enc = 0;
            s->conn_ms = now_ms;
            s->enc_ms = 0;
        }
        return;
    }

    if (evt == PS5_HCI_EV_DISCONN_COMPLETE && plen >= 4u) {
        if (ev[2] == 0u) {
            unsigned short h = (unsigned short)((ev[3] | ((unsigned short)ev[4] << 8)) & 0x0FFFu);
            struct ps5_enc_slot *s = ps5_enc_find_handle(g, h, 0);
            if (s) ps5_bt_wipe(s, (unsigned int)sizeof(*s));
        }
        return;
    }

    if (evt == PS5_HCI_EV_LINK_KEY_REQ && plen >= 6u) {
        struct ps5_enc_slot *s = ps5_enc_find_bdaddr(g, &ev[2]);
        if (s) s->auth_seen = 1;
        return;
    }

    if (evt == PS5_HCI_EV_ENC_CHANGE && plen >= 4u) {
        if (ev[2] == 0u) {
            unsigned short h = (unsigned short)((ev[3] | ((unsigned short)ev[4] << 8)) & 0x0FFFu);
            struct ps5_enc_slot *s = ps5_enc_find_handle(g, h, 1);
            if (ev[5] != 0u) {
                s->enc = 1;
                s->enc_ms = now_ms;
            } else {
                s->enc = 0;
                s->enc_ms = 0;
            }
        }
        return;
    }
}

static __inline void ps5_enc_gate_on_cmd(struct ps5_enc_gate *g,
                                         const unsigned char *cmd, unsigned int len)
{
    if (!g || !cmd || len < 5u) return;
    unsigned short op = (unsigned short)(cmd[0] | ((unsigned short)cmd[1] << 8));
    if (op == PS5_HCI_OP_AUTH_REQUESTED ||
        (op == PS5_HCI_OP_SET_CONN_ENCRYPT && len >= 6u && cmd[5] != 0u)) {
        unsigned short h = (unsigned short)((cmd[3] | ((unsigned short)cmd[4] << 8)) & 0x0FFFu);
        struct ps5_enc_slot *s = ps5_enc_find_handle(g, h, 1);
        s->auth_seen = 1;
    }
}

/* Returns 1 if acl is a non-SDP BR/EDR L2CAP Connection Request and writes its PSM to *out_psm. */
static __inline int ps5_enc_parse_l2cap_conn_req(const unsigned char *acl, unsigned int len,
                                                 unsigned short *out_handle,
                                                 unsigned short *out_psm)
{
    if (!acl || len < 16u) return 0;
    unsigned short hf = (unsigned short)(acl[0] | ((unsigned short)acl[1] << 8));
    unsigned short pb = (unsigned short)((hf >> 12) & 0x03u);
    if (pb != 0u && pb != 2u) return 0;
    unsigned short acl_len = (unsigned short)(acl[2] | ((unsigned short)acl[3] << 8));
    if (acl_len < 12u || 4u + (unsigned int)acl_len > len) return 0;
    unsigned short l2_len = (unsigned short)(acl[4] | ((unsigned short)acl[5] << 8));
    unsigned short cid = (unsigned short)(acl[6] | ((unsigned short)acl[7] << 8));
    if (l2_len < 8u || cid != PS5_L2CAP_CID_SIGNALING) return 0;
    if (acl[8] != PS5_L2CAP_CODE_CONN_REQ) return 0;
    unsigned short cmd_len = (unsigned short)(acl[10] | ((unsigned short)acl[11] << 8));
    if (cmd_len != 4u) return 0;
    unsigned short psm = (unsigned short)(acl[12] | ((unsigned short)acl[13] << 8));
    if (psm == PS5_L2CAP_PSM_SDP) return 0;
    if (out_handle) *out_handle = (unsigned short)(hf & 0x0FFFu);
    if (out_psm) *out_psm = psm;
    return 1;
}

/* Decide whether an incoming ACL packet must be held pending HCI_EV_ENCRYPTION_CHANGE + settle.
 * Pass has_deferred_for_handle != 0 if an earlier packet for the same handle is already held. */
static __inline int ps5_enc_gate_should_hold(struct ps5_enc_gate *g,
                                             const unsigned char *acl, unsigned int len,
                                             unsigned long long now_ms,
                                             int has_deferred_for_handle,
                                             unsigned short *out_handle,
                                             unsigned short *out_psm)
{
    if (!g || !acl || len < 4u) return 0;
    unsigned short hf = (unsigned short)(acl[0] | ((unsigned short)acl[1] << 8));
    unsigned short h = (unsigned short)(hf & 0x0FFFu);
    if (out_handle) *out_handle = h;
    if (out_psm) *out_psm = 0;
    if (has_deferred_for_handle) return 1;

    unsigned short psm = 0;
    if (!ps5_enc_parse_l2cap_conn_req(acl, len, &h, &psm)) return 0;
    if (out_handle) *out_handle = h;
    if (out_psm) *out_psm = psm;

    struct ps5_enc_slot *s = ps5_enc_find_handle(g, h, 0);
    int is_hid = (psm == PS5_L2CAP_PSM_HID_CTRL || psm == PS5_L2CAP_PSM_HID_INTR);
    if (!is_hid && (!s || !s->auth_seen)) return 0;

    if (!s || !s->enc) return 1;
    if (now_ms >= s->enc_ms && (now_ms - s->enc_ms) < PS5_ENC_SETTLE_MS) return 1;
    return 0;
}

/* Check if a held ACL packet for handle h can now be released.
 * Returns: 0 = keep waiting, 1 = release (encrypted & settled), 2 = release (timeout), 3 = drop (disconnected). */
static __inline int ps5_enc_gate_poll_release(struct ps5_enc_gate *g,
                                              unsigned short handle,
                                              unsigned long long hold_ms,
                                              unsigned long long now_ms)
{
    if (!g) return 1;
    struct ps5_enc_slot *s = ps5_enc_find_handle(g, handle, 0);
    if (!s) {
        if (now_ms >= hold_ms && (now_ms - hold_ms) >= PS5_ENC_WAIT_TIMEOUT_MS) return 2;
        return 0;
    }
    if (s->enc && now_ms >= s->enc_ms && (now_ms - s->enc_ms) >= PS5_ENC_SETTLE_MS)
        return 1;
    if (now_ms >= hold_ms && (now_ms - hold_ms) >= PS5_ENC_WAIT_TIMEOUT_MS)
        return 2;
    return 0;
}

/* ------------------------------------------------------------------------------------------------
 * DualSense Bluetooth Output Report (0x31) Lightbar Policy Filter
 *
 * Outgoing HCI ACL layout for a full 78-byte DualSense BT output report (87 bytes total):
 *   acl[0..3]   HCI handle/flags (2) + acl_len (2, >= 83)
 *   acl[4..7]   L2CAP payload_len (2, >= 79) + dest CID (2)
 *   acl[8]      HIDP DATA Output header (0xA2)
 *   acl[9..86]  DualSense report 0x31 (p = &acl[9], 78 bytes):
 *     p[0]      0x31 (report ID)
 *     p[1]      seq (high nibble)
 *     p[2]      tag (0x10 required)
 *     p[3]      valid_flag0 (rumble / triggers / haptics)
 *     p[4]      valid_flag1 (0x04 = LIGHTBAR, 0x10 = PLAYER_LEDS)
 *     p[41]     valid_flag2 (0x02 = LIGHTBAR_SETUP)
 *     p[44]     lightbar_setup (0x02 = LIGHT_OUT)
 *     p[47..49] lightbar R, G, B
 *     p[74..77] IEEE CRC32 (little-endian), seeded with 0xA2 over p[0..73]
 *
 * Modes (when owner_active != 0):
 *   allow_game_led == 0 (default, PSWloader overrides):
 *     Overwrites any game lightbar RGB with target_rgb and clears game LIGHTBAR_SETUP fade-outs
 *     (outside the 3s post-connect grace window) while leaving rumble/triggers/haptics/player LEDs
 *     100% untouched. Recomputes the BT CRC32 in-place -> zero flicker/glitches in games.
 *   allow_game_led == 1 ("Let game decide"):
 *     Never modifies packets. Detects game LED writes (valid_flag0 != 0, RGB mismatch vs
 *     target_rgb/prev_rgb, or fade-out outside connect grace) and increments game_led_count.
 */
#define PS5_DS_BT_HIDP_OUT              0xA2u
#define PS5_DS_BT_REPORT_OUT            0x31u
#define PS5_DS_BT_REPORT_TAG            0x10u
#define PS5_DS_BT_ACL_MIN_LEN           87u
#define PS5_DS_VALID1_LIGHTBAR          0x04u
#define PS5_DS_VALID2_LIGHTBAR_SETUP    0x02u
#define PS5_DS_CONNECT_GRACE_MS         3000ULL

struct ps5_ds_led_policy {
    int owner_active;
    int allow_game_led;
    unsigned int target_rgb;
    unsigned int prev_rgb;
    unsigned int game_led_count;
    unsigned int game_led_rgb;
    unsigned int overridden_count;
};

static __inline void ps5_ds_led_policy_init(struct ps5_ds_led_policy *pol)
{
    ps5_bt_wipe(pol, (unsigned int)sizeof(*pol));
    pol->target_rgb = 0x0032C3FFu;
    pol->prev_rgb = 0x0032C3FFu;
}

static __inline unsigned int ps5_ds_bt_crc32(const unsigned char *data, unsigned int len)
{
    unsigned int crc = 0xFFFFFFFFu;
    /* Seed byte 0xA2 (HIDP DATA Output) */
    crc ^= PS5_DS_BT_HIDP_OUT;
    for (int b = 0; b < 8; b++)
        crc = (crc >> 1) ^ ((crc & 1u) ? 0xEDB88320u : 0u);
    for (unsigned int i = 0; i < len; i++) {
        crc ^= (unsigned int)data[i];
        for (int b = 0; b < 8; b++)
            crc = (crc >> 1) ^ ((crc & 1u) ? 0xEDB88320u : 0u);
    }
    return ~crc;
}

/* Return value:
 *   0 = untouched / unrelated / owner inactive
 *   1 = game LED write detected (allow_game_led == 1, packet untouched)
 *   2 = packet modified in-place to enforce PSWloader RGB (CRC32 updated) */
static __inline int ps5_ds_led_filter_acl(struct ps5_ds_led_policy *pol,
                                          unsigned char *acl, unsigned int len,
                                          int in_connect_grace,
                                          unsigned int *out_pkt_rgb)
{
    if (!pol || !acl || len < PS5_DS_BT_ACL_MIN_LEN) return 0;
    if (!pol->owner_active) return 0;

    unsigned short acl_len = (unsigned short)(acl[2] | ((unsigned short)acl[3] << 8));
    unsigned short l2_len  = (unsigned short)(acl[4] | ((unsigned short)acl[5] << 8));
    if (acl_len < 83u || l2_len < 79u || 4u + (unsigned int)acl_len > len) return 0;
    if (acl[8] != PS5_DS_BT_HIDP_OUT) return 0;

    unsigned char *p = &acl[9];
    if (p[0] != PS5_DS_BT_REPORT_OUT || p[2] != PS5_DS_BT_REPORT_TAG) return 0;

    unsigned char vf0 = p[3];
    unsigned char vf1 = p[4];
    unsigned char vf2 = p[41];
    int has_color = ((vf1 & PS5_DS_VALID1_LIGHTBAR) != 0u);
    int has_setup = ((vf2 & PS5_DS_VALID2_LIGHTBAR_SETUP) != 0u);
    if (!has_color && !has_setup) return 0;

    unsigned int pkt_rgb = ((unsigned int)p[47] << 16) |
                           ((unsigned int)p[48] << 8) |
                           ((unsigned int)p[49]);
    if (out_pkt_rgb) *out_pkt_rgb = pkt_rgb;

    int is_fade_only = (has_setup && !has_color);
    int target_match = (pkt_rgb == (pol->target_rgb & 0xFFFFFFu));
    int prev_match   = (pkt_rgb == (pol->prev_rgb & 0xFFFFFFu));

    if (pol->allow_game_led) {
        int is_game = 0;
        if (vf0 != 0u && (has_color || has_setup)) is_game = 1;
        else if (has_color && !target_match && !prev_match) is_game = 1;
        else if (is_fade_only && !in_connect_grace) is_game = 1;
        if (is_game) {
            pol->game_led_count++;
            if (has_color) pol->game_led_rgb = pkt_rgb;
            return 1;
        }
        return 0;
    }

    /* allow_game_led == 0 (default): enforce PSWloader RGB cleanly without touching rumble/triggers */
    int modified = 0;
    if (has_setup && !in_connect_grace) {
        p[41] = (unsigned char)(vf2 & ~PS5_DS_VALID2_LIGHTBAR_SETUP);
        modified = 1;
    }
    if (has_color && !target_match) {
        unsigned int tr = pol->target_rgb & 0xFFFFFFu;
        p[47] = (unsigned char)((tr >> 16) & 0xFFu);
        p[48] = (unsigned char)((tr >> 8) & 0xFFu);
        p[49] = (unsigned char)(tr & 0xFFu);
        modified = 1;
    }
    if (modified) {
        unsigned int crc = ps5_ds_bt_crc32(p, 74u);
        p[74] = (unsigned char)(crc & 0xFFu);
        p[75] = (unsigned char)((crc >> 8) & 0xFFu);
        p[76] = (unsigned char)((crc >> 16) & 0xFFu);
        p[77] = (unsigned char)((crc >> 24) & 0xFFu);
        pol->overridden_count++;
        return 2;
    }
    return 0;
}

static __inline int ps5_ds_bt_is_led_acl(const unsigned char *acl, unsigned int len)
{
    if (!acl || len < PS5_DS_BT_ACL_MIN_LEN) return 0;
    if (acl[8] != PS5_DS_BT_HIDP_OUT) return 0;
    const unsigned char *p = &acl[9];
    if (p[0] != PS5_DS_BT_REPORT_OUT || p[2] != PS5_DS_BT_REPORT_TAG) return 0;
    return ((p[4] & PS5_DS_VALID1_LIGHTBAR) != 0u) ||
           ((p[41] & PS5_DS_VALID2_LIGHTBAR_SETUP) != 0u);
}

/* MediaTek (0E8D:3603/3605) discovery/LE-scan coexistence guard (VivaLaVent #265 / PSWloader #167):
 * The PS5 MediaTek Bluetooth controllers hardly serve connected DualSense/PSVR2/BLE devices during
 * BR/EDR inquiry (5.12 s default > 5 s DualSense timeout) or continuous LE active scans. When at least
 * one ACL/LE connection is active, cap inquiry length to 3 (3.84 s) and double LE scan interval when
 * interval < 2 * window so at least half the airtime stays available for active connections. */
#define PS5_MTK_USB_VID                 0x0E8Du
#define PS5_MTK_MAX_CONNS               16u
#define PS5_MTK_INQUIRY_LEN_MAX         3u      /* 3 * 1.28 s = 3.84 s */
#define PS5_MTK_LE_SCAN_INT_MAX         0x4000u /* Core Spec max scan interval */

#define PS5_HCI_OP_INQUIRY              0x0401u
#define PS5_HCI_OP_RESET                0x0C03u
#define PS5_HCI_OP_LE_SET_SCAN_PARAM    0x200Bu
#define PS5_HCI_OP_LE_SET_EXT_SCAN_PRM  0x2041u
#define PS5_HCI_EV_CONN_COMPLETE_MTK    0x03u
#define PS5_HCI_EV_DISCONN_COMPLETE_MTK 0x05u
#define PS5_HCI_EV_LE_META_MTK          0x3Eu

struct ps5_mtk_bt_quirks {
    int enabled;
    unsigned short handles[PS5_MTK_MAX_CONNS];
    unsigned char valid[PS5_MTK_MAX_CONNS];
    unsigned int active_conns;
    unsigned int clamped_inquiries;
    unsigned int throttled_le_scans;
};

static __inline void ps5_mtk_bt_clear_conns(struct ps5_mtk_bt_quirks *m)
{
    if (!m) return;
    for (unsigned int i = 0; i < PS5_MTK_MAX_CONNS; i++) {
        m->handles[i] = 0;
        m->valid[i] = 0;
    }
    m->active_conns = 0;
}

static __inline void ps5_mtk_bt_init(struct ps5_mtk_bt_quirks *m, unsigned short vid, int enable)
{
    ps5_bt_wipe(m, (unsigned int)sizeof(*m));
    if (vid == PS5_MTK_USB_VID && enable) m->enabled = 1;
}

static __inline void ps5_mtk_bt_add_conn(struct ps5_mtk_bt_quirks *m, unsigned short h)
{
    h &= 0x0FFFu;
    for (unsigned int i = 0; i < PS5_MTK_MAX_CONNS; i++)
        if (m->valid[i] && m->handles[i] == h) return;
    for (unsigned int i = 0; i < PS5_MTK_MAX_CONNS; i++) {
        if (!m->valid[i]) {
            m->valid[i] = 1;
            m->handles[i] = h;
            m->active_conns++;
            return;
        }
    }
}

static __inline void ps5_mtk_bt_del_conn(struct ps5_mtk_bt_quirks *m, unsigned short h)
{
    h &= 0x0FFFu;
    for (unsigned int i = 0; i < PS5_MTK_MAX_CONNS; i++) {
        if (m->valid[i] && m->handles[i] == h) {
            m->valid[i] = 0;
            m->handles[i] = 0;
            if (m->active_conns > 0) m->active_conns--;
            return;
        }
    }
}

static __inline void ps5_mtk_bt_on_event(struct ps5_mtk_bt_quirks *m, const unsigned char *ev, unsigned int len)
{
    if (!m || !m->enabled || !ev || len < 2u) return;
    unsigned char evt = ev[0];
    if (evt == PS5_HCI_EV_CONN_COMPLETE_MTK && len >= 13u && ev[2] == 0u) {
        ps5_mtk_bt_add_conn(m, (unsigned short)(ev[3] | ((unsigned short)ev[4] << 8)));
    } else if (evt == PS5_HCI_EV_DISCONN_COMPLETE_MTK && len >= 6u && ev[2] == 0u) {
        ps5_mtk_bt_del_conn(m, (unsigned short)(ev[3] | ((unsigned short)ev[4] << 8)));
    } else if (evt == PS5_HCI_EV_LE_META_MTK && len >= 4u) {
        unsigned char sub = ev[2];
        if ((sub == 0x01u && len >= 21u && ev[3] == 0u) ||
            (sub == 0x0Au && len >= 33u && ev[3] == 0u)) {
            ps5_mtk_bt_add_conn(m, (unsigned short)(ev[4] | ((unsigned short)ev[5] << 8)));
        }
    } else if (evt == PS5_HCI_EV_CMD_COMPLETE && len >= 6u) {
        unsigned short op = (unsigned short)(ev[3] | ((unsigned short)ev[4] << 8));
        if (op == PS5_HCI_OP_RESET) ps5_mtk_bt_clear_conns(m);
    }
}

static __inline void ps5_mtk_bt_clamp_le_pair(struct ps5_mtk_bt_quirks *m, unsigned char *entry, int *changed)
{
    unsigned int interval = (unsigned int)(entry[0] | ((unsigned int)entry[1] << 8));
    unsigned int window   = (unsigned int)(entry[2] | ((unsigned int)entry[3] << 8));
    if (window > 0u && interval < window * 2u) {
        unsigned int ni = window * 2u;
        if (ni > PS5_MTK_LE_SCAN_INT_MAX) ni = PS5_MTK_LE_SCAN_INT_MAX;
        entry[0] = (unsigned char)(ni & 0xFFu);
        entry[1] = (unsigned char)((ni >> 8) & 0xFFu);
        *changed = 1;
        m->throttled_le_scans++;
    }
}

/* Filter an outgoing HCI command copy in place. Returns 1 if modified, 0 otherwise. */
static __inline int ps5_mtk_bt_filter_cmd(struct ps5_mtk_bt_quirks *m, unsigned char *cmd, unsigned int len)
{
    if (!m || !m->enabled || m->active_conns == 0u || !cmd || len < 3u) return 0;
    unsigned short op = (unsigned short)(cmd[0] | ((unsigned short)cmd[1] << 8));
    if (op == PS5_HCI_OP_INQUIRY && len >= 8u && cmd[6] > PS5_MTK_INQUIRY_LEN_MAX) {
        cmd[6] = PS5_MTK_INQUIRY_LEN_MAX;
        m->clamped_inquiries++;
        return 1;
    }
    if (op == PS5_HCI_OP_LE_SET_SCAN_PARAM && len >= 10u) {
        int changed = 0;
        ps5_mtk_bt_clamp_le_pair(m, &cmd[4], &changed);
        return changed;
    }
    if (op == PS5_HCI_OP_LE_SET_EXT_SCAN_PRM && len >= 6u) {
        unsigned char phys = cmd[5];
        unsigned int off = 6u;
        int changed = 0;
        for (unsigned int bit = 0; bit < 8u; bit++) {
            if ((phys & (1u << bit)) == 0u) continue;
            if (off + 5u > len) break;
            if (bit == 0u || bit == 2u)
                ps5_mtk_bt_clamp_le_pair(m, &cmd[off + 1u], &changed);
            off += 5u;
        }
        return changed;
    }
    return 0;
}

#endif /* PS5BTX_QUIRKS_H */
