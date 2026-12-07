/* SPDX-License-Identifier: GPL-2.0-only
 * Host unit tests for firmware/edid-hdr-strip.h (VERDE CTA HDR metadata block removal).
 */
#include <stdio.h>
#include <string.h>
#include "edid-hdr-strip.h"

static int fails = 0;
#define CHECK(c) do { if (!(c)) { fprintf(stderr, "FAIL %s:%d: %s\n", __FILE__, __LINE__, #c); fails++; } } while (0)

static uint8_t sum128(const uint8_t b[128])
{
    uint8_t s = 0;
    for (int i = 0; i < 128; i++) s = (uint8_t)(s + b[i]);
    return s;
}

int main(void)
{
    uint8_t edid[256];
    memset(edid, 0, sizeof(edid));
    /* Block 0 valid header */
    edid[1] = edid[2] = edid[3] = edid[4] = edid[5] = edid[6] = 0xFF;
    edid[126] = 1;
    { uint8_t s = 0; for (int i = 0; i < 127; i++) s = (uint8_t)(s + edid[i]); edid[127] = (uint8_t)(0u - s); }

    /* Block 1: CEA-861 with Video DB (3B), HDR Static Metadata DB (tag 7, len 6 -> 7B total, ext=6), Colorimetry DB (tag 7, len 3 -> 4B, ext=5), + 18B DTD */
    uint8_t *c = edid + 128;
    c[0] = 0x02; c[1] = 0x03; c[2] = 4 + 3 + 7 + 4; c[3] = 0xF1;
    /* Video DB: tag 2, len 2 -> 3 bytes */
    c[4] = (2u << 5) | 2u; c[5] = 16; c[6] = 97;
    /* HDR Static Metadata DB: tag 7, len 6 -> 7 bytes, ext tag 6 */
    c[7] = (7u << 5) | 6u; c[8] = 6; c[9] = 0x05; c[10] = 0x01; c[11] = 0x6C; c[12] = 0x6C; c[13] = 0x2C;
    /* Colorimetry DB: tag 7, len 3 -> 4 bytes, ext tag 5 (MUST BE PRESERVED) */
    c[14] = (7u << 5) | 3u; c[15] = 5; c[16] = 0xC0; c[17] = 0x00;
    /* Marker DTD right after data blocks */
    c[18] = 0xAA; c[19] = 0xBB; c[20] = 0xCC;
    { uint8_t s = 0; for (int i = 0; i < 127; i++) s = (uint8_t)(s + c[i]); c[127] = (uint8_t)(0u - s); }

    CHECK(sum128(c) == 0);
    unsigned n = ps5_edid_strip_cta_hdr(edid, sizeof(edid));
    CHECK(n == 1);
    CHECK(sum128(c) == 0);
    CHECK(c[2] == 4 + 3 + 4);
    /* Video DB intact */
    CHECK(c[4] == ((2u << 5) | 2u) && c[5] == 16 && c[6] == 97);
    /* Colorimetry DB shifted cleanly into offset 7 */
    CHECK(c[7] == ((7u << 5) | 3u) && c[8] == 5 && c[9] == 0xC0 && c[10] == 0x00);
    /* DTD shifted cleanly into offset 11 */
    CHECK(c[11] == 0xAA && c[12] == 0xBB && c[13] == 0xCC);

    /* Second pass is a no-op */
    CHECK(ps5_edid_strip_cta_hdr(edid, sizeof(edid)) == 0);
    CHECK(sum128(c) == 0);

    if (fails) { fprintf(stderr, "edid_hdr_strip: %d FAIL\n", fails); return 1; }
    printf("edid_hdr_strip: ALL PASS\n");
    return 0;
}
