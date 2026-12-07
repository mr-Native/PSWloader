/* SPDX-License-Identifier: GPL-2.0-only
 * edid-hdr-strip.h - Strip CTA-861 HDR Static Metadata Data Block from EDID on VERDE.
 *
 * Ports verde_edid_without_hdr() from ps5-linux commit c8fe83a4 ("ps5: hdmi: verde hdcp,
 * hotplug guard, hdr edid, frl link check and msa"):
 *   VERDE without HDR infoframe signalling cannot signal HDR to the sink; leaving the
 *   CTA-861 HDR Static Metadata block (extended tag 7 / 6) in the EDID causes Windows to
 *   expose a broken HDR mode. Stripping it and recomputing the CEA extension checksum
 *   prevents washed-out or black-screen HDR toggles on PS5 Slim (VERDE) consoles.
 */
#ifndef PS5_EDID_HDR_STRIP_H
#define PS5_EDID_HDR_STRIP_H

#include <stdint.h>

/* Strip CTA-861 HDR/Dolby Vision/HDR10+ extended data blocks in-place across all 128-byte
 * CEA extension blocks (starting at offset 128):
 *   - Extended Tag 0x06: HDR Static Metadata Data Block
 *   - Extended Tag 0x07: HDR Dynamic Metadata Data Block
 *   - Extended Tag 0x01: Vendor-Specific Video Data Block for Dolby Vision (OUI 46 D0 00)
 *                        or HDR10+ (OUI 8B 84 90) (GitHub #82 Philips/Samsung 4K TVs)
 * Recomputes each modified block's checksum. Returns the number of HDR blocks removed. */
static __inline unsigned ps5_edid_strip_cta_hdr(uint8_t *edid, unsigned bytes)
{
    unsigned removed = 0;
    if (!edid || bytes < 256u) return 0;
    for (unsigned ext = 128u; ext + 128u <= bytes; ext += 128u) {
        uint8_t *b = edid + ext;
        uint8_t dtd = b[2];
        unsigned i = 4u;
        int stripped = 0;

        if (b[0] != 0x02u || dtd < 4u || dtd > 127u)
            continue;

        while (i < dtd) {
            unsigned len = (unsigned)(b[i] & 0x1Fu) + 1u;
            int is_hdr = 0;
            if (i + len > dtd)
                break;
            if ((b[i] >> 5) == 7u && len > 1u) {
                uint8_t etag = b[i + 1u];
                if (etag == 6u || etag == 7u) {
                    is_hdr = 1;
                } else if (etag == 1u && len >= 5u) {
                    /* Dolby Vision VSVDB (00-D0-46 little-endian: 46 D0 00) or HDR10+ (90-84-8B: 8B 84 90) */
                    if ((b[i + 2u] == 0x46u && b[i + 3u] == 0xD0u && b[i + 4u] == 0x00u) ||
                        (b[i + 2u] == 0x8Bu && b[i + 3u] == 0x84u && b[i + 4u] == 0x90u))
                        is_hdr = 1;
                }
            }
            if (is_hdr) {
                /* Shift bytes [i+len .. 126] down by len, zero trailing freed bytes before checksum */
                unsigned move_n = 127u - i - len;
                for (unsigned k = 0; k < move_n; k++)
                    b[i + k] = b[i + len + k];
                for (unsigned k = 0; k < len; k++)
                    b[127u - len + k] = 0u;
                dtd = (uint8_t)(dtd - len);
                stripped = 1;
                removed++;
                continue;
            }
            i += len;
        }

        if (stripped) {
            uint8_t sum = 0;
            b[2] = dtd;
            for (unsigned k = 0; k < 127u; k++)
                sum = (uint8_t)(sum + b[k]);
            b[127] = (uint8_t)(0u - sum);
        }
    }
    return removed;
}

#endif /* PS5_EDID_HDR_STRIP_H */
