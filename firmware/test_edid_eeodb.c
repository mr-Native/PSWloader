/* SPDX-License-Identifier: GPL-2.0-only
 * Host unit tests for HDMI 2.1 HF-EEODB extension block count in ps5_edid_parse().
 */
#include <stdio.h>
#include <string.h>
#include "ps5-display-mode.h"

static int fails = 0;
#define CHECK(c) do { if (!(c)) { fprintf(stderr, "FAIL %s:%d: %s\n", __FILE__, __LINE__, #c); fails++; } } while (0)

static void fix_checksum(uint8_t blk[128])
{
    unsigned sum = 0;
    for (unsigned i = 0; i < 127; i++) sum += blk[i];
    blk[127] = (uint8_t)(-(int)sum);
}

static void init_base(uint8_t blk[128], uint8_t ext_count)
{
    memset(blk, 0, 128);
    blk[1] = blk[2] = blk[3] = blk[4] = blk[5] = blk[6] = 0xff;
    blk[126] = ext_count;
    fix_checksum(blk);
}

int main(void)
{
    uint8_t edid[384];
    struct ps5_edid_info info;

    /* 1. Standard 2-block (1 extension) EDID */
    memset(edid, 0, sizeof(edid));
    init_base(edid, 1);
    edid[128 + 0] = 0x02;
    edid[128 + 1] = 0x03;
    edid[128 + 2] = 0x04;
    fix_checksum(edid + 128);
    CHECK(ps5_edid_ext_blocks(edid, 256) == 1u);
    CHECK(ps5_edid_parse(edid, 256, &info) == 0);
    CHECK(info.blocks == 2u);
    CHECK(info.hf_vsdb == 0u);

    /* 2. HDMI 2.1 HF-EEODB: base byte 126 = 1, CTA1 reports 2 extensions, CTA2 has HF-VSDB + DTD */
    memset(edid, 0, sizeof(edid));
    init_base(edid, 1);
    /* CTA block 1: HF-EEODB tag 7, len 2 -> byte 4 = (7<<5)|2 = 0xE2, ext tag 0x78, count = 2 */
    edid[128 + 0] = 0x02;
    edid[128 + 1] = 0x03;
    edid[128 + 2] = 0x07;
    edid[128 + 4] = 0xE2;
    edid[128 + 5] = 0x78;
    edid[128 + 6] = 0x02;
    fix_checksum(edid + 128);

    /* CTA block 2: HF-VSDB (OUI D8 5D C4, ver 1, max TMDS 120*5=600 MHz, SCDC=1, Max_FRL=4) + 1 DTD */
    uint8_t *b2 = edid + 256;
    b2[0] = 0x02;
    b2[1] = 0x03;
    b2[2] = 12; /* 4 header + 1 tag + 7 payload */
    b2[4] = (3u << 5) | 7u;
    b2[5] = 0xD8; b2[6] = 0x5D; b2[7] = 0xC4;
    b2[8] = 1;       /* version */
    b2[9] = 120;     /* 600 MHz */
    b2[10] = 0x80;   /* SCDC present */
    b2[11] = 0x40;   /* Max_FRL_Rate = 4 (4x8 Gbps) */
    /* DTD at offset 12: 1920x1080@60 (148.5 MHz = 14850 * 10 kHz) */
    uint8_t *d = b2 + 12;
    d[0] = 0x02; d[1] = 0x3A; /* 14850 */
    d[2] = 0x80; d[3] = 0x18; d[4] = 0x71; /* 1920 + 280 */
    d[5] = 0x38; d[6] = 0x2D; d[7] = 0x40; /* 1080 + 45 */
    d[8] = 0x58; d[9] = 0x2C; d[10] = 0x45; d[11] = 0x00;
    d[17] = 0x1E;
    fix_checksum(b2);

    CHECK(ps5_edid_ext_blocks(edid, 384) == 2u);
    CHECK(ps5_edid_parse(edid, 384, &info) == 0);
    CHECK(info.blocks == 3u);
    CHECK(info.hf_vsdb == 1u);
    CHECK(info.scdc == 1u);
    CHECK(info.hf_max_tmds_khz == 600000u);
    CHECK(info.hf_max_frl == 4u);
    CHECK(info.dtd_count == 1u);
    CHECK(info.dtd[0].h == 1920u && info.dtd[0].v == 1080u);

    /* 3. Truncated buffer (256 B) still clamps blocks to 2 cleanly */
    CHECK(ps5_edid_parse(edid, 256, &info) == 0);
    CHECK(info.blocks == 2u);
    CHECK(info.hf_vsdb == 0u);

    /* 4. Short buffer guard */
    CHECK(ps5_edid_ext_blocks(edid, 64) == 0u);

    /* 5. Base ext_count == 0 ignores CTA garbage */
    init_base(edid, 0);
    CHECK(ps5_edid_ext_blocks(edid, 384) == 0u);

    if (fails) { fprintf(stderr, "edid_eeodb: %d FAIL\n", fails); return 1; }
    printf("edid_eeodb: ALL PASS\n");
    return 0;
}
