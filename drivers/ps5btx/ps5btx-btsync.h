/* SPDX-License-Identifier: GPL-2.0-only
 * ps5btx-btsync.h - Pre-BTHPORT GameOS -> Windows Bluetooth pairing sync helpers.
 *
 * Pure freestanding C: compiles identically in kernel mode (ps5btx.c) and host unit tests.
 * Uses firmware/ps5-bt-handoff.h as the single source of truth for the PswBtPairings wire format.
 */
#ifndef PS5BTX_BTSYNC_H
#define PS5BTX_BTSYNC_H

#include "../../firmware/ps5-bt-handoff.h"

#define PS5_DUALSENSE_VID            0x054Cu
#define PS5_DUALSENSE_PID            0x0CE6u
#define PS5_DUALSENSE_EDGE_PID       0x0DF2u

#define PS5_DUALSENSE_SDP_HID_LEN    589u
#define PS5_DUALSENSE_SDP_PNPC_LEN   84u
#define PS5_DUALSENSE_SDP_PNPD_LEN   85u

/* Exact BR/EDR SDP records captured from a real Sony DualSense Wireless Controller (054C:0CE6). */
static const unsigned char PS5_DUALSENSE_SDP_HID[589] = {
    0x36u, 0x02u, 0x4Au, 0x09u, 0x00u, 0x00u, 0x0Au, 0x00u, 0x01u, 0x00u, 0x01u, 0x09u, 0x00u, 0x01u, 0x35u, 0x03u,
    0x19u, 0x11u, 0x24u, 0x09u, 0x00u, 0x04u, 0x35u, 0x0Du, 0x35u, 0x06u, 0x19u, 0x01u, 0x00u, 0x09u, 0x00u, 0x11u,
    0x35u, 0x03u, 0x19u, 0x00u, 0x11u, 0x09u, 0x00u, 0x06u, 0x35u, 0x09u, 0x09u, 0x65u, 0x6Eu, 0x09u, 0x00u, 0x6Au,
    0x09u, 0x01u, 0x00u, 0x09u, 0x00u, 0x09u, 0x35u, 0x08u, 0x35u, 0x06u, 0x19u, 0x11u, 0x24u, 0x09u, 0x01u, 0x00u,
    0x09u, 0x00u, 0x0Du, 0x35u, 0x0Fu, 0x35u, 0x0Du, 0x35u, 0x06u, 0x19u, 0x01u, 0x00u, 0x09u, 0x00u, 0x13u, 0x35u,
    0x03u, 0x19u, 0x00u, 0x11u, 0x09u, 0x01u, 0x00u, 0x25u, 0x1Du, 0x44u, 0x75u, 0x61u, 0x6Cu, 0x53u, 0x65u, 0x6Eu,
    0x73u, 0x65u, 0x20u, 0x57u, 0x69u, 0x72u, 0x65u, 0x6Cu, 0x65u, 0x73u, 0x73u, 0x20u, 0x43u, 0x6Fu, 0x6Eu, 0x74u,
    0x72u, 0x6Fu, 0x6Cu, 0x6Cu, 0x65u, 0x72u, 0x09u, 0x01u, 0x01u, 0x25u, 0x0Fu, 0x47u, 0x61u, 0x6Du, 0x65u, 0x20u,
    0x43u, 0x6Fu, 0x6Eu, 0x74u, 0x72u, 0x6Fu, 0x6Cu, 0x6Cu, 0x65u, 0x72u, 0x09u, 0x01u, 0x02u, 0x25u, 0x1Eu, 0x53u,
    0x6Fu, 0x6Eu, 0x79u, 0x20u, 0x49u, 0x6Eu, 0x74u, 0x65u, 0x72u, 0x61u, 0x63u, 0x74u, 0x69u, 0x76u, 0x65u, 0x20u,
    0x45u, 0x6Eu, 0x74u, 0x65u, 0x72u, 0x74u, 0x61u, 0x69u, 0x6Eu, 0x6Du, 0x65u, 0x6Eu, 0x74u, 0x09u, 0x02u, 0x00u,
    0x09u, 0x01u, 0x00u, 0x09u, 0x02u, 0x01u, 0x09u, 0x01u, 0x11u, 0x09u, 0x02u, 0x02u, 0x08u, 0x08u, 0x09u, 0x02u,
    0x03u, 0x08u, 0x00u, 0x09u, 0x02u, 0x04u, 0x28u, 0x01u, 0x09u, 0x02u, 0x05u, 0x28u, 0x01u, 0x09u, 0x02u, 0x06u,
    0x36u, 0x01u, 0x48u, 0x36u, 0x01u, 0x45u, 0x08u, 0x22u, 0x26u, 0x01u, 0x40u, 0x05u, 0x01u, 0x09u, 0x05u, 0xA1u,
    0x01u, 0x85u, 0x01u, 0x09u, 0x30u, 0x09u, 0x31u, 0x09u, 0x32u, 0x09u, 0x35u, 0x15u, 0x00u, 0x26u, 0xFFu, 0x00u,
    0x75u, 0x08u, 0x95u, 0x04u, 0x81u, 0x02u, 0x09u, 0x39u, 0x15u, 0x00u, 0x25u, 0x07u, 0x35u, 0x00u, 0x46u, 0x3Bu,
    0x01u, 0x65u, 0x14u, 0x75u, 0x04u, 0x95u, 0x01u, 0x81u, 0x42u, 0x65u, 0x00u, 0x05u, 0x09u, 0x19u, 0x01u, 0x29u,
    0x0Eu, 0x15u, 0x00u, 0x25u, 0x01u, 0x75u, 0x01u, 0x95u, 0x0Eu, 0x81u, 0x02u, 0x75u, 0x06u, 0x95u, 0x01u, 0x81u,
    0x01u, 0x05u, 0x01u, 0x09u, 0x33u, 0x09u, 0x34u, 0x15u, 0x00u, 0x26u, 0xFFu, 0x00u, 0x75u, 0x08u, 0x95u, 0x02u,
    0x81u, 0x02u, 0x06u, 0x00u, 0xFFu, 0x15u, 0x00u, 0x26u, 0xFFu, 0x00u, 0x75u, 0x08u, 0x95u, 0x4Du, 0x85u, 0x31u,
    0x09u, 0x31u, 0x91u, 0x02u, 0x09u, 0x3Bu, 0x81u, 0x02u, 0x85u, 0x32u, 0x09u, 0x32u, 0x95u, 0x8Du, 0x91u, 0x02u,
    0x85u, 0x33u, 0x09u, 0x33u, 0x95u, 0xCDu, 0x91u, 0x02u, 0x85u, 0x34u, 0x09u, 0x34u, 0x96u, 0x0Du, 0x01u, 0x91u,
    0x02u, 0x85u, 0x35u, 0x09u, 0x35u, 0x96u, 0x4Du, 0x01u, 0x91u, 0x02u, 0x85u, 0x36u, 0x09u, 0x36u, 0x96u, 0x8Du,
    0x01u, 0x91u, 0x02u, 0x85u, 0x37u, 0x09u, 0x37u, 0x96u, 0xCDu, 0x01u, 0x91u, 0x02u, 0x85u, 0x38u, 0x09u, 0x38u,
    0x96u, 0x0Du, 0x02u, 0x91u, 0x02u, 0x85u, 0x39u, 0x09u, 0x39u, 0x96u, 0x22u, 0x02u, 0x91u, 0x02u, 0x06u, 0x80u,
    0xFFu, 0x85u, 0x05u, 0x09u, 0x33u, 0x95u, 0x28u, 0xB1u, 0x02u, 0x85u, 0x08u, 0x09u, 0x34u, 0x95u, 0x2Fu, 0xB1u,
    0x02u, 0x85u, 0x09u, 0x09u, 0x24u, 0x95u, 0x13u, 0xB1u, 0x02u, 0x85u, 0x0Bu, 0x09u, 0x41u, 0x95u, 0x29u, 0xB1u,
    0x02u, 0x85u, 0x20u, 0x09u, 0x26u, 0x95u, 0x3Fu, 0xB1u, 0x02u, 0x85u, 0x22u, 0x09u, 0x40u, 0x95u, 0x3Fu, 0xB1u,
    0x02u, 0x85u, 0x80u, 0x09u, 0x28u, 0x95u, 0x3Fu, 0xB1u, 0x02u, 0x85u, 0x81u, 0x09u, 0x29u, 0x95u, 0x3Fu, 0xB1u,
    0x02u, 0x85u, 0x82u, 0x09u, 0x2Au, 0x95u, 0x09u, 0xB1u, 0x02u, 0x85u, 0x83u, 0x09u, 0x2Bu, 0x95u, 0x3Fu, 0xB1u,
    0x02u, 0x85u, 0xF1u, 0x09u, 0x31u, 0x95u, 0x3Fu, 0xB1u, 0x02u, 0x85u, 0xF2u, 0x09u, 0x32u, 0x95u, 0x0Fu, 0xB1u,
    0x02u, 0x85u, 0xF0u, 0x09u, 0x30u, 0x95u, 0x3Fu, 0xB1u, 0x02u, 0x85u, 0xF4u, 0x09u, 0x2Cu, 0x95u, 0x3Fu, 0xB1u,
    0x02u, 0x85u, 0xF5u, 0x09u, 0x2Du, 0x95u, 0x07u, 0xB1u, 0x02u, 0x85u, 0xF6u, 0x09u, 0x2Eu, 0x96u, 0x22u, 0x02u,
    0xB1u, 0x02u, 0x85u, 0xF7u, 0x09u, 0x2Fu, 0x95u, 0x07u, 0xB1u, 0x02u, 0xC0u, 0x09u, 0x02u, 0x07u, 0x35u, 0x08u,
    0x35u, 0x06u, 0x09u, 0x04u, 0x09u, 0x09u, 0x01u, 0x00u, 0x09u, 0x02u, 0x08u, 0x28u, 0x00u, 0x09u, 0x02u, 0x09u,
    0x28u, 0x01u, 0x09u, 0x02u, 0x0Au, 0x28u, 0x01u, 0x09u, 0x02u, 0x0Bu, 0x09u, 0x01u, 0x00u, 0x09u, 0x02u, 0x0Cu,
    0x09u, 0x1Fu, 0x40u, 0x09u, 0x02u, 0x0Du, 0x28u, 0x00u, 0x09u, 0x02u, 0x0Eu, 0x28u, 0x00u,
};

static const unsigned char PS5_DUALSENSE_SDP_PNP_CACHED[84] = {
    0x35u, 0x52u, 0x09u, 0x00u, 0x00u, 0x0Au, 0x00u, 0x01u, 0x00u, 0x02u, 0x09u, 0x00u, 0x01u, 0x35u, 0x03u, 0x19u,
    0x12u, 0x00u, 0x09u, 0x00u, 0x04u, 0x35u, 0x0Du, 0x35u, 0x06u, 0x19u, 0x01u, 0x00u, 0x09u, 0x00u, 0x01u, 0x35u,
    0x03u, 0x19u, 0x00u, 0x01u, 0x09u, 0x00u, 0x09u, 0x35u, 0x08u, 0x35u, 0x06u, 0x19u, 0x12u, 0x00u, 0x09u, 0x01u,
    0x03u, 0x09u, 0x02u, 0x00u, 0x09u, 0x01u, 0x03u, 0x09u, 0x02u, 0x01u, 0x09u, 0x05u, 0x4Cu, 0x09u, 0x02u, 0x02u,
    0x09u, 0x0Cu, 0xE6u, 0x09u, 0x02u, 0x03u, 0x09u, 0x01u, 0x00u, 0x09u, 0x02u, 0x04u, 0x28u, 0x01u, 0x09u, 0x02u,
    0x05u, 0x09u, 0x00u, 0x02u,
};

static const unsigned char PS5_DUALSENSE_SDP_PNP_DYN[85] = {
    0x36u, 0x00u, 0x52u, 0x09u, 0x00u, 0x00u, 0x0Au, 0x00u, 0x01u, 0x00u, 0x02u, 0x09u, 0x00u, 0x01u, 0x35u, 0x03u,
    0x19u, 0x12u, 0x00u, 0x09u, 0x00u, 0x04u, 0x35u, 0x0Du, 0x35u, 0x06u, 0x19u, 0x01u, 0x00u, 0x09u, 0x00u, 0x01u,
    0x35u, 0x03u, 0x19u, 0x00u, 0x01u, 0x09u, 0x00u, 0x09u, 0x35u, 0x08u, 0x35u, 0x06u, 0x19u, 0x12u, 0x00u, 0x09u,
    0x01u, 0x03u, 0x09u, 0x02u, 0x00u, 0x09u, 0x01u, 0x03u, 0x09u, 0x02u, 0x01u, 0x09u, 0x05u, 0x4Cu, 0x09u, 0x02u,
    0x02u, 0x09u, 0x0Cu, 0xE6u, 0x09u, 0x02u, 0x03u, 0x09u, 0x01u, 0x00u, 0x09u, 0x02u, 0x04u, 0x28u, 0x01u, 0x09u,
    0x02u, 0x05u, 0x09u, 0x00u, 0x02u,
};

static __inline int ps5_bt_is_hid_class(unsigned int cod)
{
    return (((cod >> 8) & 0x1Fu) == 5u) ? 1 : 0;
}

static __inline char ps5_bt_ascii_lower(char c)
{
    return (c >= 'A' && c <= 'Z') ? (char)(c + ('a' - 'A')) : c;
}

static __inline int ps5_bt_contains_ci(const char *hay, const char *needle)
{
    if (!hay || !needle) return 0;
    for (unsigned int i = 0; hay[i] != '\0'; i++) {
        unsigned int j = 0;
        while (needle[j] != '\0' && hay[i + j] != '\0' &&
               ps5_bt_ascii_lower(hay[i + j]) == ps5_bt_ascii_lower(needle[j])) {
            j++;
        }
        if (needle[j] == '\0') return 1;
    }
    return 0;
}

static __inline unsigned short ps5_bt_detect_dualsense_pid(const char *name)
{
    if (!name) return 0u;
    if (ps5_bt_contains_ci(name, "dualsense edge")) return PS5_DUALSENSE_EDGE_PID;
    if (ps5_bt_contains_ci(name, "dualsense")) return PS5_DUALSENSE_PID;
    return 0u;
}

static __inline void ps5_bt_patch_pnp_sdp(unsigned char cached84[PS5_DUALSENSE_SDP_PNPC_LEN],
                                          unsigned char dyn85[PS5_DUALSENSE_SDP_PNPD_LEN],
                                          unsigned short pid)
{
    unsigned char hi = (unsigned char)((pid >> 8) & 0xFFu);
    unsigned char lo = (unsigned char)(pid & 0xFFu);
    for (unsigned int i = 0; i < PS5_DUALSENSE_SDP_PNPC_LEN; i++)
        cached84[i] = PS5_DUALSENSE_SDP_PNP_CACHED[i];
    for (unsigned int i = 0; i < PS5_DUALSENSE_SDP_PNPD_LEN; i++)
        dyn85[i] = PS5_DUALSENSE_SDP_PNP_DYN[i];
    /* Attribute 0x0202 (ProductID) uint16 bytes */
    cached84[65] = hi; cached84[66] = lo;
    dyn85[66] = hi;    dyn85[67] = lo;
}

static __inline int ps5_bt_mac_valid(const unsigned char mac[6])
{
    if (!mac) return 0;
    unsigned int or_all = 0u, non_ff = 0u;
    for (int i = 0; i < 6; i++) {
        or_all |= (unsigned int)mac[i];
        non_ff |= (unsigned int)(mac[i] ^ 0xFFu);
    }
    return (or_all != 0u && non_ff != 0u) ? 1 : 0;
}

static __inline int ps5_bt_mac_equal(const unsigned char a[6], const unsigned char b[6])
{
    if (!a || !b) return 0;
    for (int i = 0; i < 6; i++) {
        if (a[i] != b[i]) return 0;
    }
    return 1;
}

static __inline int ps5_bt_key_valid(const unsigned char key[16])
{
    if (!key) return 0;
    unsigned int or_all = 0u, non_ff = 0u;
    for (int i = 0; i < 16; i++) {
        or_all |= (unsigned int)key[i];
        non_ff |= (unsigned int)(key[i] ^ 0xFFu);
    }
    return (or_all != 0u && non_ff != 0u) ? 1 : 0;
}

static __inline void ps5_bt_format_mac_w(const unsigned char mac[6], wchar_t out[13])
{
    static const wchar_t hex[16] = {
        L'0', L'1', L'2', L'3', L'4', L'5', L'6', L'7',
        L'8', L'9', L'a', L'b', L'c', L'd', L'e', L'f'
    };
    for (int i = 0; i < 6; i++) {
        out[i * 2]     = hex[(mac[i] >> 4) & 0x0Fu];
        out[i * 2 + 1] = hex[mac[i] & 0x0Fu];
    }
    out[12] = L'\0';
}

static __inline int ps5_bt_hex_nibble_w(wchar_t c)
{
    if (c >= L'0' && c <= L'9') return (int)(c - L'0');
    if (c >= L'a' && c <= L'f') return 10 + (int)(c - L'a');
    if (c >= L'A' && c <= L'F') return 10 + (int)(c - L'A');
    return -1;
}

static __inline int ps5_bt_parse_mac_w(const wchar_t *s, unsigned int len_chars, unsigned char out[6])
{
    if (!s || !out || len_chars != 12u) return 0;
    for (int i = 0; i < 6; i++) {
        int hi = ps5_bt_hex_nibble_w(s[i * 2]);
        int lo = ps5_bt_hex_nibble_w(s[i * 2 + 1]);
        if (hi < 0 || lo < 0) return 0;
        out[i] = (unsigned char)((hi << 4) | lo);
    }
    return ps5_bt_mac_valid(out);
}

static __inline int ps5_bt_parse_read_bd_addr_ev(const unsigned char *buf,
                                                 unsigned int len,
                                                 unsigned char out_mac6[6])
{
    unsigned char mac[6];
    if (!buf || !out_mac6 || len < 12u) return 0;
    if (buf[0] != 0x0Eu || buf[3] != 0x09u || buf[4] != 0x10u || buf[5] != 0x00u) return 0;
    /* HCI BD_ADDR is LSB-first; convert to MSB-first to match Windows/BlueZ registry key names. */
    mac[0] = buf[11]; mac[1] = buf[10]; mac[2] = buf[9];
    mac[3] = buf[8];  mac[4] = buf[7];  mac[5] = buf[6];
    if (!ps5_bt_mac_valid(mac)) return 0;
    for (int i = 0; i < 6; i++) out_mac6[i] = mac[i];
    return 1;
}

#define PS5_BT_HID_CACHE_MAX         16u

struct ps5_bt_hid_cache {
    unsigned char valid[PS5_BT_HID_CACHE_MAX];
    unsigned char mac_msb[PS5_BT_HID_CACHE_MAX][6];
    unsigned int  next_slot;
};

static __inline void ps5_bt_hid_cache_init(struct ps5_bt_hid_cache *c)
{
    if (!c) return;
    for (unsigned int i = 0; i < PS5_BT_HID_CACHE_MAX; i++) {
        c->valid[i] = 0u;
        for (int k = 0; k < 6; k++) c->mac_msb[i][k] = 0u;
    }
    c->next_slot = 0u;
}

static __inline void ps5_bt_hid_cache_add_lsb(struct ps5_bt_hid_cache *c, const unsigned char bdaddr_lsb[6])
{
    unsigned char msb[6];
    if (!c || !bdaddr_lsb) return;
    msb[0] = bdaddr_lsb[5]; msb[1] = bdaddr_lsb[4]; msb[2] = bdaddr_lsb[3];
    msb[3] = bdaddr_lsb[2]; msb[4] = bdaddr_lsb[1]; msb[5] = bdaddr_lsb[0];
    if (!ps5_bt_mac_valid(msb)) return;
    for (unsigned int i = 0; i < PS5_BT_HID_CACHE_MAX; i++) {
        if (c->valid[i] && ps5_bt_mac_equal(c->mac_msb[i], msb)) return;
    }
    unsigned int slot = c->next_slot % PS5_BT_HID_CACHE_MAX;
    c->valid[slot] = 1u;
    for (int k = 0; k < 6; k++) c->mac_msb[slot][k] = msb[k];
    c->next_slot = (slot + 1u) % PS5_BT_HID_CACHE_MAX;
}

static __inline int ps5_bt_hid_cache_has_lsb(const struct ps5_bt_hid_cache *c,
                                             const unsigned char bdaddr_lsb[6],
                                             unsigned char out_msb[6])
{
    unsigned char msb[6];
    if (!c || !bdaddr_lsb) return 0;
    msb[0] = bdaddr_lsb[5]; msb[1] = bdaddr_lsb[4]; msb[2] = bdaddr_lsb[3];
    msb[3] = bdaddr_lsb[2]; msb[4] = bdaddr_lsb[1]; msb[5] = bdaddr_lsb[0];
    if (!ps5_bt_mac_valid(msb)) return 0;
    for (unsigned int i = 0; i < PS5_BT_HID_CACHE_MAX; i++) {
        if (c->valid[i] && ps5_bt_mac_equal(c->mac_msb[i], msb)) {
            if (out_msb) {
                for (int k = 0; k < 6; k++) out_msb[k] = msb[k];
            }
            return 1;
        }
    }
    return 0;
}

/* Observe an incoming HCI event before delivery to BthMini.
 * Tracks HID-class peers (and DualSense / Wireless Controller names).
 * Returns 1 and writes MSB-first peer MAC to out_paired_msb when HCI_EV_LINK_KEY_NOTIFY (0x18)
 * fires for a tracked HID peer, so the caller can pre-seed HIDBTH VirtuallyCabled=1 BEFORE
 * BthMini/hidbth.sys enumerates the device (preventing the 26s HidBth Event 4 auto-unpair loop). */
static __inline int ps5_bt_hid_cache_observe_event(struct ps5_bt_hid_cache *c,
                                                   const unsigned char *ev,
                                                   unsigned int len,
                                                   unsigned char out_paired_msb[6])
{
    if (!c || !ev || len < 2u) return 0;
    unsigned char evt = ev[0];

    if (evt == 0x04u && len >= 12u) { /* HCI_EV_CONN_REQUEST */
        unsigned int cod = (unsigned int)ev[8] | ((unsigned int)ev[9] << 8) | ((unsigned int)ev[10] << 16);
        if (ps5_bt_is_hid_class(cod)) ps5_bt_hid_cache_add_lsb(c, &ev[2]);
        return 0;
    }

    if (evt == 0x02u && len >= 3u) { /* HCI_EV_INQUIRY_RESULT (Core Spec parallel arrays) */
        unsigned int n = ev[2];
        if (n > 0u && len >= 3u + n * 14u) {
            unsigned int cod_base = 3u + n * 9u;
            for (unsigned int i = 0; i < n; i++) {
                unsigned int co = cod_base + i * 3u;
                unsigned int cod = (unsigned int)ev[co] | ((unsigned int)ev[co + 1u] << 8) | ((unsigned int)ev[co + 2u] << 16);
                if (ps5_bt_is_hid_class(cod)) ps5_bt_hid_cache_add_lsb(c, &ev[3u + i * 6u]);
            }
        }
        return 0;
    }

    if (evt == 0x22u && len >= 3u) { /* HCI_EV_INQUIRY_RESULT_WITH_RSSI (Core Spec parallel arrays) */
        unsigned int n = ev[2];
        if (n > 0u && len >= 3u + n * 14u) {
            unsigned int cod_base = 3u + n * 8u;
            for (unsigned int i = 0; i < n; i++) {
                unsigned int co = cod_base + i * 3u;
                unsigned int cod = (unsigned int)ev[co] | ((unsigned int)ev[co + 1u] << 8) | ((unsigned int)ev[co + 2u] << 16);
                if (ps5_bt_is_hid_class(cod)) ps5_bt_hid_cache_add_lsb(c, &ev[3u + i * 6u]);
            }
        }
        return 0;
    }

    if (evt == 0x2Fu && len >= 17u) { /* HCI_EV_EXT_INQUIRY_RESULT */
        if (ev[2] >= 1u) {
            unsigned int cod = (unsigned int)ev[12] | ((unsigned int)ev[13] << 8) | ((unsigned int)ev[14] << 16);
            if (ps5_bt_is_hid_class(cod)) ps5_bt_hid_cache_add_lsb(c, &ev[3]);
        }
        return 0;
    }

    if (evt == 0x07u && len >= 10u && ev[2] == 0u) { /* HCI_EV_REMOTE_NAME_REQ_COMPLETE */
        char name[64];
        unsigned int avail = len - 9u;
        unsigned int max_c = avail < 63u ? avail : 63u;
        unsigned int i;
        for (i = 0; i < max_c && ev[9u + i] != 0u; i++) name[i] = (char)ev[9u + i];
        name[i] = '\0';
        if (ps5_bt_detect_dualsense_pid(name) != 0u || ps5_bt_contains_ci(name, "wireless controller")) {
            ps5_bt_hid_cache_add_lsb(c, &ev[3]);
        }
        return 0;
    }

    if (evt == 0x18u && len >= 25u) { /* HCI_EV_LINK_KEY_NOTIFY */
        return ps5_bt_hid_cache_has_lsb(c, &ev[2], out_paired_msb);
    }

    return 0;
}

#endif /* PS5BTX_BTSYNC_H */
