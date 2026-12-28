/* SPDX-License-Identifier: GPL-2.0-only
 * ps5gbe-vlan.h - Hardware-stripped 802.1Q VLAN RX frame decoding for Salina GBE.
 *
 * Ports ps5-linux commit 53232466 ("ps5: mts: handle vlan tagged rx frames"):
 *   The Salina GBE MAC strips incoming 4-byte 802.1Q VLAN tags into RX descriptor
 *   word2 (upper 16 bits == 0x8100, lower 16 bits == TCI). A minimum-size 64-byte
 *   wire frame (60 bytes without FCS) therefore arrives with len == 56 instead of 60.
 *   Accept len >= 56 when word2 carries an 802.1Q TPID so small ARP/DHCP/TCP ACK
 *   frames on VLAN/priority-tagged switch ports are not dropped as rx_err.
 */
#ifndef PS5GBE_VLAN_H
#define PS5GBE_VLAN_H

#define PS5GBE_ETH_ZLEN        60u
#define PS5GBE_VLAN_HLEN        4u
#define PS5GBE_ETH_P_8021Q 0x8100u

struct ps5gbe_rx_vlan {
    int          is_vlan;
    unsigned int min_len;
    unsigned int vlan_id;
    unsigned int user_priority;
    unsigned int cfi;
};

static __inline void ps5gbe_decode_rx_vlan(unsigned int w2, struct ps5gbe_rx_vlan *out)
{
    if ((w2 >> 16) == PS5GBE_ETH_P_8021Q) {
        out->is_vlan = 1;
        out->min_len = PS5GBE_ETH_ZLEN - PS5GBE_VLAN_HLEN;   /* 56 */
        out->vlan_id = w2 & 0x0FFFu;
        out->cfi = (w2 >> 12) & 1u;
        out->user_priority = (w2 >> 13) & 7u;
    } else {
        out->is_vlan = 0;
        out->min_len = PS5GBE_ETH_ZLEN;                      /* 60 */
        out->vlan_id = 0;
        out->cfi = 0;
        out->user_priority = 0;
    }
}

static __inline int ps5gbe_rx_len_valid(unsigned int len, unsigned int w2, unsigned int max_len)
{
    struct ps5gbe_rx_vlan v;
    ps5gbe_decode_rx_vlan(w2, &v);
    return (len >= v.min_len && len <= max_len) ? 1 : 0;
}

/* Ports ps5-linux drivers/net/phy/mts/mts_main.c gbe_mc_hash():
 * bit-reverse each MAC octet, compute big-endian Ethernet CRC32 (poly 0x04C11DB7, init ~0),
 * and fold into the 256-bit Salina MAC multicast hash index (0..255). */
static __inline unsigned int ps5gbe_mc_hash(const unsigned char addr[6])
{
    unsigned int crc = 0xFFFFFFFFu;
    for (unsigned int i = 0; i < 6u; i++) {
        unsigned char x = addr[i];
        unsigned char rev = 0;
        for (int b = 0; b < 8; b++)
            rev = (unsigned char)((rev << 1) | ((x >> b) & 1u));
        crc ^= ((unsigned int)rev << 24);
        for (int b = 0; b < 8; b++)
            crc = (crc & 0x80000000u) ? ((crc << 1) ^ 0x04C11DB7u) : (crc << 1);
    }
    return (crc & 7u) + ((crc >> 27) * 8u);
}

#endif /* PS5GBE_VLAN_H */
