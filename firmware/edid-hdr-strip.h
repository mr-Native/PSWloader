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

/* Strip CTA-861 Extended Tag 6 (HDR Static Metadata) blocks in-place across all 128-byte
 * CEA extension blocks (starting at offset 128). Recomputes each modified block's checksum.
 * Returns the number of HDR blocks removed (0 if none or invalid). */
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
            if (i + len > dtd)
                break;
            if ((b[i] >> 5) == 7u && len > 1u && b[i + 1u] == 6u) {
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
