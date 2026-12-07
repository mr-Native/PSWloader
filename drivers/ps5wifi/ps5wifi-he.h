/* SPDX-License-Identifier: GPL-2.0-only
 * ps5wifi-he.h - PS5 IW620 5 GHz / 2.4 GHz HE capability profile correction.
 *
 * Ports ps5-iw620-he.patch from ps5-linux-mwifiex (targeting burst stalls / AP HE drops):
 *   The IW620 firmware's GET_HW_SPEC returns a 26-byte HE Capabilities TLV that sets
 *   B55 "PPE Thresholds Present" without supplying the 4 PPE bytes (and advertises
 *   inconsistent MAC/PHY capability bits). Recognizing that exact firmware TLV, we replace
 *   the 5 GHz copy with the corrected 30-byte STA profile (including its 4 PPE bytes)
 *   and configure it in firmware via CMD_11AX_CFG (0x0266) so firmware and association
 *   stay consistent. On 2.4 GHz we clear the unsupported PPE flag (B55). Unknown TLVs
 *   are left unchanged.
 *
 * Freestanding pure C: compiled identically in kernel mode (ps5wifi.c) and host unit tests.
 */
#ifndef PS5WIFI_HE_H
#define PS5WIFI_HE_H

#define PS5_IW620_HE_RAW_TOTAL      26u
#define PS5_IW620_HE_FIXED_5G_TOTAL 30u
#define PS5_IW620_ADMA_MIN_TX_LEN   128u

/* Ports ps5-iw620-tx-min128.patch: IW620 ADMA requires >= 128-byte TX DMA transfers;
 * keep real packet length in interface header and TxPD, and never round larger packets. */
static __inline unsigned int
ps5_iw620_tx_dma_len(unsigned int pkt_total)
{
    return (pkt_total < PS5_IW620_ADMA_MIN_TX_LEN) ? PS5_IW620_ADMA_MIN_TX_LEN : pkt_total;
}

/* Returns new total TLV length (30 for fixed 5 GHz, 26 for fixed 2.4 GHz) if the exact
 * known IW620 firmware HE TLV was matched and corrected; returns 0 if left untouched. */
static __inline unsigned short
ps5_iw620_fix_he_profile(unsigned char *tlv, unsigned short total, unsigned short capacity)
{
    static const unsigned char fw_5g[22] = {
        0x23, 0x01, 0x00, 0x00, 0x82, 0x00, 0x08,
        0x04, 0x70, 0x7e, 0xc9, 0xfd, 0x01, 0xa0, 0x0e,
        0x01, 0x3d, 0x00, 0xfa, 0xff, 0xfa, 0xff
    };
    /* Corrected 5 GHz STA profile, including its four PPE threshold bytes. */
    static const unsigned char fixed_5g[26] = {
        0x23, 0x00, 0x00, 0x00, 0x82, 0x00, 0x08,
        0x04, 0x70, 0x7e, 0xc9, 0xfd, 0x01, 0xa0, 0x0a,
        0x03, 0x3d, 0x00, 0xfa, 0xff, 0xfa, 0xff,
        0xe1, 0xff, 0xc7, 0x71
    };
    int is_2g;

    if (!tlv || total != PS5_IW620_HE_RAW_TOTAL || capacity < total ||
        tlv[0] != 0xffu || tlv[1] != 0u || tlv[2] != 22u || tlv[3] != 0u)
        return 0;

    is_2g = (tlv[11] == 0x02u);
    /* Raw IW620 GET_HW_SPEC reports he_mac_cap[3]=0x02, he_mac_cap[5]=0x00; mlan ORs
     * BSR (0x80) and OM Control (0x08) before checking, yielding 0x82 and 0x08. Accept
     * both raw PS5 firmware TLVs and mlan-normalized TLVs while rejecting unknown profiles. */
    for (unsigned int i = 0; i < sizeof(fw_5g); i++) {
        unsigned char expected = fw_5g[i];
        unsigned char got = tlv[4u + i];
        if (is_2g && i == 7u) expected = 0x02u;
        if (is_2g && i == 15u) expected = 0x03u;
        if (i == 4u && (got == 0x02u || got == 0x82u)) continue;
        if (i == 6u && (got == 0x00u || got == 0x08u)) continue;
        if (got != expected)
            return 0;
    }

    if (!is_2g) {
        if (capacity < PS5_IW620_HE_FIXED_5G_TOTAL)
            return 0;
        for (unsigned int i = 0; i < sizeof(fixed_5g); i++)
            tlv[4u + i] = fixed_5g[i];
        tlv[2] = (unsigned char)sizeof(fixed_5g);
        tlv[3] = 0u;
        return PS5_IW620_HE_FIXED_5G_TOTAL;
    }

    /* No 2.4 GHz PPE bytes exist: clear B55 ("PPE Thresholds Present") consistently. */
    tlv[17] &= (unsigned char)~0x80u;
    return PS5_IW620_HE_RAW_TOTAL;
}

static __inline int
ps5_iw620_he_needs_fw_cfg(const unsigned char *tlv, unsigned short total)
{
    return (tlv && total == PS5_IW620_HE_FIXED_5G_TOTAL &&
            tlv[0] == 0xffu && tlv[1] == 0u && tlv[2] == 26u && tlv[3] == 0u &&
            tlv[4] == 0x23u && tlv[5] == 0x00u && tlv[26] == 0xe1u) ? 1 : 0;
}

#endif /* PS5WIFI_HE_H */
