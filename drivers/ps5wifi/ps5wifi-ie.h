/* SPDX-License-Identifier: GPL-2.0-only
 * ps5wifi-ie.h - Pure-C IEEE 802.11 IE, channel, capability, and RSN/WPA helpers.
 *
 * Freestanding header compiled identically in kernel mode (ps5wifi.c) and host unit tests:
 *   1. ps5_wifi_sta_cap_info(): mask AP beacon cap_info down to valid STA association bits
 *      (clears AP-only / 802.11h Spectrum Management bit 8 that causes strict EU 5 GHz routers
 *      such as Orange Livebox / Sagemcom / OrneTHD to reject association when Power Cap +
 *      Supported Channels IEs are not sent).
 *   2. ps5_wifi_parse_channel(): extract authoritative BSS primary channel from DS Parameter
 *      Set (IE 3), HT Operation (IE 61 — required for 5 GHz APs that omit IE 3), firmware
 *      TLV_TYPE_CHANNELBANDLIST (0x012A), or scanned fallback channel.
 *   3. ps5_wifi_build_sec_ie(): parse AP RSN (WPA2 / WPA2-WPA3 Transition) or WPA1 vendor IE,
 *      verify matching cipher/AKM compatibility (including TKIP group cipher in WPA/WPA2 mixed
 *      mode and WPA2/WPA3 Transition APs with MFPC=1/MFPR=0), and emit the exact STA IE.
 */
#ifndef PS5WIFI_IE_H
#define PS5WIFI_IE_H

#define PS5_SEC_AUTH_OPEN      0u
#define PS5_SEC_AUTH_RSNA_PSK  1u
#define PS5_SEC_AUTH_RSNA      2u
#define PS5_SEC_AUTH_WPA_PSK   3u
#define PS5_SEC_AUTH_WPA       4u

#define PS5_SEC_CIPHER_NONE    0u
#define PS5_SEC_CIPHER_CCMP    4u
#define PS5_SEC_CIPHER_TKIP    2u

/* Mask AP beacon cap_info down to STA association capability bits (IEEE 802.11 / mwifiex):
 * Keep ESS (0x0001) | Privacy (0x0010), plus ShortPreamble (0x0020) | ShortSlotTime (0x0400)
 * on 2.4 GHz. Always clear Spectrum Management (0x0100, 802.11h), QoS (0x0200), APSD (0x0800),
 * Radio Measurement (0x1000), and Delayed/Immediate Block Ack (0x4000/0x8000). */
static __inline unsigned short
ps5_wifi_sta_cap_info(unsigned short ap_cap, unsigned int channel)
{
    unsigned short mask = (channel > 14u) ? 0x0011u : 0x0431u;
    return (unsigned short)(ap_cap & mask);
}

/* Extract the authoritative primary channel of a scanned BSS.
 * Priority:
 *   1. IE 3  (DS Parameter Set, 2.4 GHz & some 5 GHz APs)
 *   2. IE 61 (HT Operation primary channel, byte 0 — present on 802.11n/ac/ax 5 GHz APs that omit IE 3)
 *   3. tlv_ch (from IW620 CMD_802_11_SCAN trailing TLV_TYPE_CHANNELBANDLIST 0x012A)
 *   4. fallback_ch (the scanned channel batch)
 *   5. 1 (last resort) */
static __inline unsigned int
ps5_wifi_parse_channel(const unsigned char *ies, unsigned int ie_len,
                       unsigned int tlv_ch, unsigned int fallback_ch)
{
    unsigned int ds_ch = 0u;
    unsigned int ht_ch = 0u;
    unsigned int pos = 0u;

    while (ies && pos + 2u <= ie_len) {
        unsigned char id = ies[pos];
        unsigned char ilen = ies[pos + 1u];
        if (pos + 2u + ilen > ie_len) break;
        if (id == 3u && ilen >= 1u && ies[pos + 2u] != 0u) {
            ds_ch = ies[pos + 2u];
        } else if (id == 61u && ilen >= 1u && ies[pos + 2u] != 0u) {
            ht_ch = ies[pos + 2u];
        }
        pos += 2u + ilen;
    }

    if (ds_ch) return ds_ch;
    if (ht_ch) return ht_ch;
    if (tlv_ch) return tlv_ch;
    if (fallback_ch) return fallback_ch;
    return 1u;
}

/* Locate the trailing TLV_TYPE_CHANNELBANDLIST (0x012A) in a CMD_802_11_SCAN response.
 * Returns pointer to the packed {band_config, chan_number} pairs and sets *out_pairs. */
static __inline const unsigned char *
ps5_wifi_find_scan_chanband_tlv(const unsigned char *rsp, unsigned int rsp_len,
                                unsigned int hdr_len, unsigned int bss_desc_size,
                                unsigned int *out_pairs)
{
    unsigned int pos = hdr_len + bss_desc_size;
    if (out_pairs) *out_pairs = 0u;
    if (!rsp || pos > rsp_len) return 0;

    while (pos + 4u <= rsp_len) {
        unsigned short ttype = (unsigned short)(rsp[pos] | ((unsigned short)rsp[pos + 1u] << 8));
        unsigned short tlen  = (unsigned short)(rsp[pos + 2u] | ((unsigned short)rsp[pos + 3u] << 8));
        if (pos + 4u + tlen > rsp_len) break;
        if (ttype == 0x012Au && tlen >= 2u) {
            if (out_pairs) *out_pairs = tlen / 2u;
            return rsp + pos + 4u;
        }
        pos += 4u + tlen;
    }
    return 0;
}

/* Build STA RSN (IE 0x30, 22 bytes) or WPA1 (IE 0xDD, 24 bytes) for association.
 *
 * auth_mode:    PS5_SEC_AUTH_RSNA_PSK / RSNA / WPA_PSK / WPA
 * ucast_pref:   PS5_SEC_CIPHER_CCMP or PS5_SEC_CIPHER_TKIP
 * allow_tkip_mcast: 1 if TKIP group cipher is enabled by Windows
 * out:          buffer of at least 24 bytes
 * out_mcast:    negotiated group cipher (PS5_SEC_CIPHER_CCMP or PS5_SEC_CIPHER_TKIP)
 * out_ucast:    negotiated pairwise cipher (PS5_SEC_CIPHER_CCMP or PS5_SEC_CIPHER_TKIP)
 *
 * Returns IE length in bytes (22 for RSN, 24 for WPA1) or 0 if the AP does not offer a
 * compatible suite (e.g. WPA3-only SAE with no WPA2-PSK AKM, or PMF-Required MFPR=1). */
static __inline unsigned int
ps5_wifi_build_sec_ie(const unsigned char *ies, unsigned int ie_len,
                      unsigned int auth_mode, unsigned int ucast_pref,
                      unsigned int allow_tkip_mcast,
                      unsigned char *out,
                      unsigned int *out_mcast, unsigned int *out_ucast)
{
    static const unsigned char rsn_oui[3] = { 0x00u, 0x0Fu, 0xACu };
    static const unsigned char wpa_oui[3] = { 0x00u, 0x50u, 0xF2u };
    unsigned int pos = 0u;
    int is_rsn = (auth_mode == PS5_SEC_AUTH_RSNA_PSK || auth_mode == PS5_SEC_AUTH_RSNA);
    int is_wpa = (auth_mode == PS5_SEC_AUTH_WPA_PSK  || auth_mode == PS5_SEC_AUTH_WPA);
    unsigned char want_akm = (auth_mode == PS5_SEC_AUTH_RSNA_PSK || auth_mode == PS5_SEC_AUTH_WPA_PSK) ? 2u : 1u;

    if (out_mcast) *out_mcast = PS5_SEC_CIPHER_NONE;
    if (out_ucast) *out_ucast = PS5_SEC_CIPHER_NONE;
    if (!ies || !out || (!is_rsn && !is_wpa)) return 0u;

    while (pos + 2u <= ie_len) {
        unsigned char id = ies[pos];
        unsigned char ilen = ies[pos + 1u];
        if (pos + 2u + ilen > ie_len) break;

        if (is_rsn && id == 0x30u && ilen >= 8u) {
            const unsigned char *b = ies + pos + 2u;
            const unsigned char *e = b + ilen;
            const unsigned char *group;
            const unsigned char *q;
            unsigned short npair, nakm, i;
            unsigned int mcast_c = PS5_SEC_CIPHER_NONE;
            int has_ccmp = 0, has_tkip = 0, has_akm = 0;
            unsigned short rsn_cap = 0u;
            unsigned char chosen_ucast;

            if (b[0] != 1u || b[1] != 0u) { pos += 2u + ilen; continue; }
            group = b + 2u;
            if (group[0] == rsn_oui[0] && group[1] == rsn_oui[1] && group[2] == rsn_oui[2]) {
                if (group[3] == 4u) mcast_c = PS5_SEC_CIPHER_CCMP;
                else if (group[3] == 2u && allow_tkip_mcast) mcast_c = PS5_SEC_CIPHER_TKIP;
            }
            if (mcast_c == PS5_SEC_CIPHER_NONE) { pos += 2u + ilen; continue; }

            q = b + 6u;
            if (q + 2u > e) { pos += 2u + ilen; continue; }
            npair = (unsigned short)(q[0] | ((unsigned short)q[1] << 8));
            q += 2u;
            if (q + (unsigned int)npair * 4u > e) { pos += 2u + ilen; continue; }
            for (i = 0u; i < npair; i++, q += 4u) {
                if (q[0] == rsn_oui[0] && q[1] == rsn_oui[1] && q[2] == rsn_oui[2]) {
                    if (q[3] == 4u) has_ccmp = 1;
                    else if (q[3] == 2u) has_tkip = 1;
                }
            }
            if (ucast_pref == PS5_SEC_CIPHER_TKIP && has_tkip) chosen_ucast = 2u;
            else if (has_ccmp) chosen_ucast = 4u;
            else if (has_tkip && allow_tkip_mcast) chosen_ucast = 2u;
            else { pos += 2u + ilen; continue; }

            /* Parse AKM list (if present; IEEE 802.11 allows omitting AKM count -> defaults to 802.1X) */
            if (q + 2u <= e) {
                nakm = (unsigned short)(q[0] | ((unsigned short)q[1] << 8));
                q += 2u;
                if (q + (unsigned int)nakm * 4u > e) { pos += 2u + ilen; continue; }
                for (i = 0u; i < nakm; i++, q += 4u) {
                    if (q[0] == rsn_oui[0] && q[1] == rsn_oui[1] && q[2] == rsn_oui[2] && q[3] == want_akm) {
                        has_akm = 1;
                    }
                }
                if (q + 2u <= e) {
                    rsn_cap = (unsigned short)(q[0] | ((unsigned short)q[1] << 8));
                }
            } else {
                has_akm = (want_akm == 1u) ? 1 : 0;
            }

            /* Reject WPA3-only (no PSK AKM) or PMF-Required (MFPR bit 6 = 0x0040) since
             * this NDIS 6.20 miniport does not advertise 802.11w BIP/PMF.
             * WPA2/WPA3-Personal Transition Mode has AKM 2 + AKM 8 and MFPC=1/MFPR=0 -> ACCEPTED! */
            if (!has_akm || (rsn_cap & 0x0040u)) { pos += 2u + ilen; continue; }

            out[0] = 0x30u; out[1] = 20u;
            out[2] = 1u; out[3] = 0u;
            out[4] = group[0]; out[5] = group[1]; out[6] = group[2]; out[7] = group[3];
            out[8] = 1u; out[9] = 0u;
            out[10] = rsn_oui[0]; out[11] = rsn_oui[1]; out[12] = rsn_oui[2]; out[13] = chosen_ucast;
            out[14] = 1u; out[15] = 0u;
            out[16] = rsn_oui[0]; out[17] = rsn_oui[1]; out[18] = rsn_oui[2]; out[19] = want_akm;
            out[20] = 0u; out[21] = 0u;
            if (out_mcast) *out_mcast = mcast_c;
            if (out_ucast) *out_ucast = (chosen_ucast == 4u) ? PS5_SEC_CIPHER_CCMP : PS5_SEC_CIPHER_TKIP;
            return 22u;
        }

        if (is_wpa && id == 0xDDu && ilen >= 12u) {
            const unsigned char *b = ies + pos + 2u;
            const unsigned char *e = b + ilen;
            if (b[0] == wpa_oui[0] && b[1] == wpa_oui[1] && b[2] == wpa_oui[2] &&
                b[3] == 1u && b[4] == 1u && b[5] == 0u) {
                const unsigned char *group = b + 6u;
                const unsigned char *q = b + 10u;
                unsigned short npair, nakm, i;
                unsigned int mcast_c = PS5_SEC_CIPHER_NONE;
                int has_ccmp = 0, has_tkip = 0, has_akm = 0;
                unsigned char chosen_ucast;

                if (group[0] == wpa_oui[0] && group[1] == wpa_oui[1] && group[2] == wpa_oui[2]) {
                    if (group[3] == 4u) mcast_c = PS5_SEC_CIPHER_CCMP;
                    else if (group[3] == 2u && allow_tkip_mcast) mcast_c = PS5_SEC_CIPHER_TKIP;
                }
                if (mcast_c == PS5_SEC_CIPHER_NONE || q + 2u > e) { pos += 2u + ilen; continue; }
                npair = (unsigned short)(q[0] | ((unsigned short)q[1] << 8));
                q += 2u;
                if (q + (unsigned int)npair * 4u > e) { pos += 2u + ilen; continue; }
                for (i = 0u; i < npair; i++, q += 4u) {
                    if (q[0] == wpa_oui[0] && q[1] == wpa_oui[1] && q[2] == wpa_oui[2]) {
                        if (q[3] == 4u) has_ccmp = 1;
                        else if (q[3] == 2u) has_tkip = 1;
                    }
                }
                if (ucast_pref == PS5_SEC_CIPHER_TKIP && has_tkip) chosen_ucast = 2u;
                else if (has_ccmp) chosen_ucast = 4u;
                else if (has_tkip && allow_tkip_mcast) chosen_ucast = 2u;
                else { pos += 2u + ilen; continue; }

                if (q + 2u <= e) {
                    nakm = (unsigned short)(q[0] | ((unsigned short)q[1] << 8));
                    q += 2u;
                    if (q + (unsigned int)nakm * 4u > e) { pos += 2u + ilen; continue; }
                    for (i = 0u; i < nakm; i++, q += 4u) {
                        if (q[0] == wpa_oui[0] && q[1] == wpa_oui[1] && q[2] == wpa_oui[2] && q[3] == want_akm) {
                            has_akm = 1;
                        }
                    }
                }
                if (!has_akm) { pos += 2u + ilen; continue; }

                out[0] = 0xDDu; out[1] = 22u;
                out[2] = wpa_oui[0]; out[3] = wpa_oui[1]; out[4] = wpa_oui[2]; out[5] = 1u;
                out[6] = 1u; out[7] = 0u;
                out[8] = group[0]; out[9] = group[1]; out[10] = group[2]; out[11] = group[3];
                out[12] = 1u; out[13] = 0u;
                out[14] = wpa_oui[0]; out[15] = wpa_oui[1]; out[16] = wpa_oui[2]; out[17] = chosen_ucast;
                out[18] = 1u; out[19] = 0u;
                out[20] = wpa_oui[0]; out[21] = wpa_oui[1]; out[22] = wpa_oui[2]; out[23] = want_akm;
                if (out_mcast) *out_mcast = mcast_c;
                if (out_ucast) *out_ucast = (chosen_ucast == 4u) ? PS5_SEC_CIPHER_CCMP : PS5_SEC_CIPHER_TKIP;
                return 24u;
            }
        }

        pos += 2u + ilen;
    }

    return 0u;
}

#endif /* PS5WIFI_IE_H */
