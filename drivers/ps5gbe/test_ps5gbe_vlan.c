/* SPDX-License-Identifier: GPL-2.0-only
 * Host unit tests for ps5gbe-vlan.h (Salina GBE 802.1Q VLAN RX handling).
 */
#include <stdio.h>
#include "ps5gbe-vlan.h"

static int fails = 0;
#define CHECK(c) do { if (!(c)) { fprintf(stderr, "FAIL %s:%d: %s\n", __FILE__, __LINE__, #c); fails++; } } while (0)

int main(void)
{
    struct ps5gbe_rx_vlan v;

    /* 1. Untagged frame: min_len == 60, 56..59 rejected */
    ps5gbe_decode_rx_vlan(0x00000000u, &v);
    CHECK(!v.is_vlan && v.min_len == 60);
    CHECK(ps5gbe_rx_len_valid(60, 0, 0x600) == 1);
    CHECK(ps5gbe_rx_len_valid(59, 0, 0x600) == 0);
    CHECK(ps5gbe_rx_len_valid(56, 0, 0x600) == 0);

    /* 2. VLAN-tagged frame (TPID 0x8100, PCP=5, CFI=1, VID=100): min_len == 56 */
    unsigned int w2 = (0x8100u << 16) | (5u << 13) | (1u << 12) | 100u;
    ps5gbe_decode_rx_vlan(w2, &v);
    CHECK(v.is_vlan == 1 && v.min_len == 56);
    CHECK(v.user_priority == 5 && v.cfi == 1 && v.vlan_id == 100);
    CHECK(ps5gbe_rx_len_valid(56, w2, 0x600) == 1);
    CHECK(ps5gbe_rx_len_valid(59, w2, 0x600) == 1);
    CHECK(ps5gbe_rx_len_valid(55, w2, 0x600) == 0);
    CHECK(ps5gbe_rx_len_valid(0x601, w2, 0x600) == 0);

    /* 3. Priority-tagged frame (802.1p, VID=0, PCP=3): still VLAN-stripped */
    unsigned int w2_prio = (0x8100u << 16) | (3u << 13);
    ps5gbe_decode_rx_vlan(w2_prio, &v);
    CHECK(v.is_vlan == 1 && v.vlan_id == 0 && v.user_priority == 3 && v.cfi == 0);
    CHECK(ps5gbe_rx_len_valid(56, w2_prio, 0x600) == 1);

    /* 4. Non-802.1Q EtherType in w2 (e.g. 0x0800) treated as untagged */
    ps5gbe_decode_rx_vlan(0x08000000u, &v);
    CHECK(!v.is_vlan && v.min_len == 60);
    CHECK(ps5gbe_rx_len_valid(56, 0x08000000u, 0x600) == 0);

    /* 5. Multicast hash (mts_main.c gbe_mc_hash): verify range 0..255 and deterministic IEEE vectors */
    {
        const unsigned char mdns[6]  = { 0x01, 0x00, 0x5E, 0x00, 0x00, 0xFB };
        const unsigned char ipv6[6]  = { 0x33, 0x33, 0x00, 0x00, 0x00, 0x01 };
        const unsigned char bcast[6] = { 0xFF, 0xFF, 0xFF, 0xFF, 0xFF, 0xFF };
        unsigned int h1 = ps5gbe_mc_hash(mdns);
        unsigned int h2 = ps5gbe_mc_hash(ipv6);
        unsigned int h3 = ps5gbe_mc_hash(bcast);
        CHECK(h1 < 256u && h2 < 256u && h3 < 256u);
        CHECK(h1 != h2 || h2 != h3);
        /* Verify exact match against Linux bitrev8 + crc32_be(~0, rev, 6) */
        CHECK(h1 == 57u);  /* mDNS 01005E0000FB -> crc=0x3F7B3B21 -> 57 */
        CHECK(h2 == 250u); /* IPv6 333300000001 -> crc=0xF99BAABA -> 250 */
        CHECK(h3 == 253u); /* Bcast FFFFFFFFFFFF -> crc=0xFF48647D -> 253 */
    }

    if (fails) { fprintf(stderr, "ps5gbe_vlan: %d FAIL\n", fails); return 1; }
    printf("ps5gbe_vlan: ALL PASS\n");
    return 0;
}
