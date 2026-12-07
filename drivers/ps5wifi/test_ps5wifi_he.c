/* SPDX-License-Identifier: GPL-2.0-only
 * Host unit tests for ps5wifi-he.h (IW620 5 GHz / 2.4 GHz HE capability profile fix).
 */
#include <stdio.h>
#include <string.h>
#include "ps5wifi-he.h"

static int fails = 0;
#define CHECK(c) do { if (!(c)) { fprintf(stderr, "FAIL %s:%d: %s\n", __FILE__, __LINE__, #c); fails++; } } while (0)

int main(void)
{
    /* 1. Known IW620 5 GHz raw TLV -> upgraded to 30-byte profile with 4 PPE bytes */
    {
        unsigned char buf[64] = {
            0xff, 0x00, 22, 0x00,
            0x23, 0x01, 0x00, 0x00, 0x82, 0x00, 0x08,
            0x04, 0x70, 0x7e, 0xc9, 0xfd, 0x01, 0xa0, 0x0e,
            0x01, 0x3d, 0x00, 0xfa, 0xff, 0xfa, 0xff
        };
        unsigned short n = ps5_iw620_fix_he_profile(buf, 26, sizeof(buf));
        CHECK(n == 30);
        CHECK(buf[2] == 26 && buf[3] == 0);
        CHECK(buf[5] == 0x00);
        CHECK(buf[18] == 0x0a && buf[19] == 0x03);
        CHECK(buf[26] == 0xe1 && buf[27] == 0xff && buf[28] == 0xc7 && buf[29] == 0x71);
        CHECK(ps5_iw620_he_needs_fw_cfg(buf, n) == 1);
    }

    /* 2. Known IW620 2.4 GHz raw TLV -> keeps 26 bytes and clears B55 (tlv[17] bit 7) */
    {
        unsigned char buf[64] = {
            0xff, 0x00, 22, 0x00,
            0x23, 0x01, 0x00, 0x00, 0x82, 0x00, 0x08,
            0x02, 0x70, 0x7e, 0xc9, 0xfd, 0x01, 0xa0, 0x0e,
            0x03, 0x3d, 0x00, 0xfa, 0xff, 0xfa, 0xff
        };
        unsigned short n = ps5_iw620_fix_he_profile(buf, 26, sizeof(buf));
        CHECK(n == 26);
        CHECK((buf[17] & 0x80u) == 0u);
        CHECK(buf[17] == 0x20u);
        CHECK(ps5_iw620_he_needs_fw_cfg(buf, n) == 0);
    }

    /* 3. Unknown TLV must NOT be modified */
    {
        unsigned char buf[64] = {
            0xff, 0x00, 22, 0x00,
            0x23, 0x99, 0x00, 0x00, 0x82, 0x00, 0x08,
            0x04, 0x70, 0x7e, 0xc9, 0xfd, 0x01, 0xa0, 0x0e,
            0x01, 0x3d, 0x00, 0xfa, 0xff, 0xfa, 0xff
        };
        unsigned char orig[64];
        memcpy(orig, buf, sizeof(orig));
        CHECK(ps5_iw620_fix_he_profile(buf, 26, sizeof(buf)) == 0);
        CHECK(memcmp(buf, orig, sizeof(orig)) == 0);
        CHECK(ps5_iw620_he_needs_fw_cfg(buf, 26) == 0);
    }

    /* 4. Insufficient capacity for 5 GHz expansion returns 0 and leaves buffer untouched */
    {
        unsigned char buf[26] = {
            0xff, 0x00, 22, 0x00,
            0x23, 0x01, 0x00, 0x00, 0x82, 0x00, 0x08,
            0x04, 0x70, 0x7e, 0xc9, 0xfd, 0x01, 0xa0, 0x0e,
            0x01, 0x3d, 0x00, 0xfa, 0xff, 0xfa, 0xff
        };
        CHECK(ps5_iw620_fix_he_profile(buf, 26, 26) == 0);
        CHECK(buf[2] == 22 && buf[5] == 0x01);
    }

    /* 5. Exact raw PS5 IW620 GET_HW_SPEC 5 GHz TLV (he_mac_cap[3]=0x02, [5]=0x00) */
    {
        unsigned char buf[64] = {
            0xff, 0x00, 22, 0x00,
            0x23, 0x01, 0x00, 0x00, 0x02, 0x00, 0x00,
            0x04, 0x70, 0x7e, 0xc9, 0xfd, 0x01, 0xa0, 0x0e,
            0x01, 0x3d, 0x00, 0xfa, 0xff, 0xfa, 0xff
        };
        unsigned short n = ps5_iw620_fix_he_profile(buf, 26, sizeof(buf));
        CHECK(n == 30);
        CHECK(buf[2] == 26 && buf[3] == 0);
        CHECK(buf[26] == 0xe1 && buf[27] == 0xff && buf[28] == 0xc7 && buf[29] == 0x71);
        CHECK(ps5_iw620_he_needs_fw_cfg(buf, n) == 1);
    }

    /* 6. Exact raw PS5 IW620 GET_HW_SPEC 2.4 GHz TLV (he_mac_cap[3]=0x02, [5]=0x00) */
    {
        unsigned char buf[64] = {
            0xff, 0x00, 22, 0x00,
            0x23, 0x01, 0x00, 0x00, 0x02, 0x00, 0x00,
            0x02, 0x70, 0x7e, 0xc9, 0xfd, 0x01, 0xa0, 0x0e,
            0x03, 0x3d, 0x00, 0xfa, 0xff, 0xfa, 0xff
        };
        unsigned short n = ps5_iw620_fix_he_profile(buf, 26, sizeof(buf));
        CHECK(n == 26);
        CHECK(buf[17] == 0x20u);
        CHECK(ps5_iw620_he_needs_fw_cfg(buf, n) == 0);
    }

    /* 7. ps5-iw620-tx-min128: pad < 128 B to 128 B, never round >= 128 B */
    CHECK(ps5_iw620_tx_dma_len(64) == 128);
    CHECK(ps5_iw620_tx_dma_len(127) == 128);
    CHECK(ps5_iw620_tx_dma_len(128) == 128);
    CHECK(ps5_iw620_tx_dma_len(129) == 129);
    CHECK(ps5_iw620_tx_dma_len(1538) == 1538);

    if (fails) { fprintf(stderr, "ps5wifi_he: %d FAIL\n", fails); return 1; }
    printf("ps5wifi_he: ALL PASS\n");
    return 0;
}
