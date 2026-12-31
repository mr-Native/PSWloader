/* SPDX-License-Identifier: GPL-2.0-only
 * Host unit tests for firmware/ps5-rtc.h (PS5 Salina RTC + NVS correction parser).
 */
#include <stdio.h>
#include <string.h>
#include "ps5-rtc.h"

static int fails = 0;
#define CHECK(c) do { if (!(c)) { fprintf(stderr, "FAIL %s:%d: %s\n", __FILE__, __LINE__, #c); fails++; } } while (0)

static void put_le16(uint8_t *p, uint16_t v) { p[0] = (uint8_t)v; p[1] = (uint8_t)(v >> 8); }
static void put_le32(uint8_t *p, uint32_t v) { put_le16(p, (uint16_t)v); put_le16(p + 2, (uint16_t)(v >> 16)); }
static void put_be32(uint8_t *p, uint32_t v) { p[0] = (uint8_t)(v >> 24); p[1] = (uint8_t)(v >> 16); p[2] = (uint8_t)(v >> 8); p[3] = (uint8_t)v; }
static void put_le64(uint8_t *p, int64_t v) { uint64_t u = (uint64_t)v; put_le32(p, (uint32_t)u); put_le32(p + 4, (uint32_t)(u >> 32)); }

int main(void)
{
    uint8_t img[PS5_RTC_REG_IMAGE_SIZE];
    memset(img, 0, sizeof(img));

    /* Build a valid Sony NVS partition 4 registry container */
    img[0] = 0x01; img[1] = 0x00; img[2] = 0x30; img[3] = 0x01;
    img[6] = 0x31; img[7] = 0x00; img[8] = 0x70; img[9] = 0x01;
    put_le32(img + PS5_RTC_REG_LAYOUT, PS5_RTC_REG_LAYOUT_ID);
    put_le16(img + PS5_RTC_REG_USED2, 0x120);
    int64_t expected_corr = -123456LL;
    put_le64(img + PS5_RTC_REG_CORRECTION, expected_corr);
    put_be32(img + PS5_RTC_REG_SUM1, ps5_rtc_reg_checksum(img, PS5_RTC_REG_SUM1, PS5_RTC_REG_MAGIC1));
    put_be32(img + PS5_RTC_REG_SUM2, ps5_rtc_reg_checksum(img + PS5_RTC_REG_HALF,
                                                          PS5_RTC_REG_SUM2 - PS5_RTC_REG_HALF,
                                                          PS5_RTC_REG_MAGIC2));

    int64_t corr = 0;
    CHECK(ps5_rtc_parse_nvs_image(img, &corr) == 0);
    CHECK(corr == expected_corr);

    /* UTC calculation: counter = 471200000 -> ~2026-12 */
    int64_t utc = 0;
    CHECK(ps5_rtc_compute_utc(471200000u, corr, &utc) == 0);
    CHECK(utc == 471200000LL + PS5_RTC_EPOCH + expected_corr);
    CHECK(utc >= PS5_RTC_SANE_UTC);

    /* Corrupting 1 byte breaks checksum */
    img[0x100] ^= 0x01;
    CHECK(ps5_rtc_parse_nvs_image(img, &corr) == -1);
    img[0x100] ^= 0x01;
    CHECK(ps5_rtc_parse_nvs_image(img, &corr) == 0);

    /* Untested layout (e.g. FW 10.01/12.20) with valid dual checksum and -365d 45m correction */
    int64_t fw1001_corr = -31538696LL;
    put_le32(img + PS5_RTC_REG_LAYOUT, 0xDEADBEEFu);
    put_le64(img + PS5_RTC_REG_CORRECTION, fw1001_corr);
    put_be32(img + PS5_RTC_REG_SUM1, ps5_rtc_reg_checksum(img, PS5_RTC_REG_SUM1, PS5_RTC_REG_MAGIC1));
    CHECK(ps5_rtc_parse_nvs_image(img, &corr) == 1);
    CHECK(corr == fw1001_corr);
    CHECK(ps5_rtc_compute_utc_checked(502738696u, corr, 1, &utc) == 0);
    CHECK(utc >= PS5_RTC_SANE_UTC);

    /* Untested layout with pre-2025 UTC rejected by checked helper */
    CHECK(ps5_rtc_compute_utc_checked(400000000u, corr, 1, &utc) == -1);
    CHECK(ps5_rtc_compute_utc_checked(400000000u, corr, 0, &utc) == 0);

    /* Untested layout with > 2 year correction rejected */
    put_le64(img + PS5_RTC_REG_CORRECTION, -(PS5_RTC_UNTESTED_MAX + 1LL));
    put_be32(img + PS5_RTC_REG_SUM1, ps5_rtc_reg_checksum(img, PS5_RTC_REG_SUM1, PS5_RTC_REG_MAGIC1));
    CHECK(ps5_rtc_parse_nvs_image(img, &corr) == -3);

    /* Invalid used2 rejected even with valid checksum */
    put_le64(img + PS5_RTC_REG_CORRECTION, fw1001_corr);
    put_le16(img + PS5_RTC_REG_USED2, 0xBC1u);
    put_be32(img + PS5_RTC_REG_SUM1, ps5_rtc_reg_checksum(img, PS5_RTC_REG_SUM1, PS5_RTC_REG_MAGIC1));
    put_be32(img + PS5_RTC_REG_SUM2, ps5_rtc_reg_checksum(img + PS5_RTC_REG_HALF,
                                                          PS5_RTC_REG_SUM2 - PS5_RTC_REG_HALF,
                                                          PS5_RTC_REG_MAGIC2));
    CHECK(ps5_rtc_parse_nvs_image(img, &corr) == -2);

    /* Status bits & NVS request builder */
    CHECK(ps5_rtc_status_valid(0x300u) == 1);
    CHECK(ps5_rtc_status_valid(0x100u) == 0);
    CHECK(ps5_rtc_status_valid(0xFFFFFFFFu) == 0);
    uint8_t req[6];
    ps5_rtc_build_nvs_read_req(2, req);
    CHECK(req[0] == 0 && req[1] == 4 && req[2] == 0x20 && req[3] == 0x16 && req[4] == 0x00 && req[5] == 0x03);

    if (fails) { fprintf(stderr, "ps5_rtc: %d FAIL\n", fails); return 1; }
    printf("ps5_rtc: ALL PASS\n");
    return 0;
}
