/* SPDX-License-Identifier: GPL-2.0-only
 * Host unit tests for ps5wifi-he.h (IW620 5 GHz / 2.4 GHz HE capability profile fix).
 */
#include <stdio.h>
#include <string.h>
#include "ps5wifi-he.h"
#include "ps5wifi-ie.h"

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

    /* 8. v1.0.35: STA cap_info masking clears 802.11h Spectrum Mgmt (0x0100), APSD, RRM, BA */
    CHECK(ps5_wifi_sta_cap_info(0x1511u, 100) == 0x0011u);  /* EU 5 GHz Livebox: ESS+Privacy only */
    CHECK(ps5_wifi_sta_cap_info(0x1531u, 6)   == 0x0431u);  /* 2.4 GHz: ESS+Privacy+ShortPreamble+ShortSlot */
    CHECK((ps5_wifi_sta_cap_info(0xFFFFu, 36) & 0x0100u) == 0u); /* Spectrum Mgmt bit 8 always clear */

    /* 9. v1.0.35: 5 GHz beacon without IE 3 resolves channel from IE 61 (HT Operation) */
    {
        unsigned char ies[] = {
            0x00, 0x07, 'O','r','n','e','T','H','D',   /* SSID */
            61, 22, 100, 0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0 /* HT Op: primary ch = 100 */
        };
        CHECK(ps5_wifi_parse_channel(ies, sizeof(ies), 0, 36) == 100u);
    }

    /* 10. v1.0.35: Beacon with neither IE 3 nor IE 61 resolves from TLV_TYPE_CHANNELBANDLIST (0x012A) */
    {
        unsigned char rsp[24] = {
            0x04, 0x00, 0x02,       /* CMD_SCAN_RSP_HDR: bss_desc_size=4, number_of_sets=2 */
            0x00, 0x00, 0x00, 0x00, /* dummy bss_desc */
            0x2A, 0x01, 0x04, 0x00, /* TLV_TYPE_CHANNELBANDLIST (0x012A), len=4 (2 pairs) */
            0x02, 52,               /* BSS 0: 5 GHz ch 52 */
            0x02, 108               /* BSS 1: 5 GHz ch 108 */
        };
        unsigned int np = 0;
        const unsigned char *cb = ps5_wifi_find_scan_chanband_tlv(rsp, sizeof(rsp), 3, 4, &np);
        CHECK(cb != NULL && np == 2u && cb[1] == 52u && cb[3] == 108u);
        CHECK(ps5_wifi_parse_channel(NULL, 0, cb[3], 36) == 108u);
        CHECK(ps5_wifi_parse_channel(NULL, 0, 0, 36) == 36u);
    }

    /* 11. v1.0.35: WPA2/WPA3-Personal Transition Mode (AKM 2 + AKM 8, MFPC=1/MFPR=0) accepted */
    {
        unsigned char ies[] = {
            0x30, 24,
            0x01, 0x00,                         /* version 1 */
            0x00, 0x0F, 0xAC, 0x04,             /* group: CCMP */
            0x01, 0x00, 0x00, 0x0F, 0xAC, 0x04, /* pairwise: CCMP */
            0x02, 0x00,                         /* 2 AKMs: PSK (2) + SAE (8) */
            0x00, 0x0F, 0xAC, 0x02,
            0x00, 0x0F, 0xAC, 0x08,
            0x80, 0x00                          /* RSN Cap: MFPC=1, MFPR=0 */
        };
        unsigned char out[24];
        unsigned int mc = 0, uc = 0;
        unsigned int n = ps5_wifi_build_sec_ie(ies, sizeof(ies), PS5_SEC_AUTH_RSNA_PSK,
                                               PS5_SEC_CIPHER_CCMP, 1, out, &mc, &uc);
        CHECK(n == 22u && mc == PS5_SEC_CIPHER_CCMP && uc == PS5_SEC_CIPHER_CCMP);
        CHECK(out[0] == 0x30u && out[1] == 20u && out[19] == 2u && out[20] == 0u && out[21] == 0u);
    }

    /* 12. v1.0.35: WPA3-only (SAE AKM 8 only) or PMF-Required (MFPR=1) rejected cleanly */
    {
        unsigned char wpa3_only[] = {
            0x30, 20, 0x01, 0x00,
            0x00, 0x0F, 0xAC, 0x04,
            0x01, 0x00, 0x00, 0x0F, 0xAC, 0x04,
            0x01, 0x00, 0x00, 0x0F, 0xAC, 0x08, /* SAE only */
            0xC0, 0x00                          /* MFPC=1, MFPR=1 */
        };
        unsigned char out[24];
        CHECK(ps5_wifi_build_sec_ie(wpa3_only, sizeof(wpa3_only), PS5_SEC_AUTH_RSNA_PSK,
                                    PS5_SEC_CIPHER_CCMP, 1, out, NULL, NULL) == 0u);
    }

    /* 13. v1.0.35: WPA/WPA2 mixed mode (TKIP group + TKIP/CCMP pairwise) negotiated cleanly */
    {
        unsigned char mixed[] = {
            0x30, 24, 0x01, 0x00,
            0x00, 0x0F, 0xAC, 0x02,             /* group: TKIP */
            0x02, 0x00,
            0x00, 0x0F, 0xAC, 0x02,             /* pairwise: TKIP */
            0x00, 0x0F, 0xAC, 0x04,             /* pairwise: CCMP */
            0x01, 0x00, 0x00, 0x0F, 0xAC, 0x02, /* AKM: PSK */
            0x00, 0x00
        };
        unsigned char out[24];
        unsigned int mc = 0, uc = 0;
        unsigned int n = ps5_wifi_build_sec_ie(mixed, sizeof(mixed), PS5_SEC_AUTH_RSNA_PSK,
                                               PS5_SEC_CIPHER_CCMP, 1, out, &mc, &uc);
        CHECK(n == 22u && mc == PS5_SEC_CIPHER_TKIP && uc == PS5_SEC_CIPHER_CCMP);
        CHECK(out[7] == 2u && out[13] == 4u && out[19] == 2u);
    }

    /* 14. v1.0.35: WPA1 vendor IE (0xDD 00-50-F2-01) supported */
    {
        unsigned char wpa1[] = {
            0xDD, 22, 0x00, 0x50, 0xF2, 0x01, 0x01, 0x00,
            0x00, 0x50, 0xF2, 0x02,             /* group: TKIP */
            0x01, 0x00, 0x00, 0x50, 0xF2, 0x04, /* pairwise: CCMP */
            0x01, 0x00, 0x00, 0x50, 0xF2, 0x02  /* AKM: PSK */
        };
        unsigned char out[24];
        unsigned int mc = 0, uc = 0;
        unsigned int n = ps5_wifi_build_sec_ie(wpa1, sizeof(wpa1), PS5_SEC_AUTH_WPA_PSK,
                                               PS5_SEC_CIPHER_CCMP, 1, out, &mc, &uc);
        CHECK(n == 24u && mc == PS5_SEC_CIPHER_TKIP && uc == PS5_SEC_CIPHER_CCMP);
        CHECK(out[0] == 0xDDu && out[1] == 22u && out[11] == 2u && out[17] == 4u && out[23] == 2u);
    }

    if (fails) { fprintf(stderr, "ps5wifi_he: %d FAIL\n", fails); return 1; }
    printf("ps5wifi_he: ALL PASS\n");
    return 0;
}
