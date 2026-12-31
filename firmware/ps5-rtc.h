/* SPDX-License-Identifier: GPL-2.0-only
 * ps5-rtc.h - Read-only PlayStation 5 hardware Real-Time Clock decoder.
 *
 * Ports drivers/ps5/ps5_rtc.c (ps5-linux commit b33e7c53, read-only subset):
 *   - Salina BAR4 0x80cc (status, valid when (v & 0x300) == 0x300) and
 *     0x80d0 (32-bit monotonic seconds counter since 2012-01-01 UTC = 1325376000).
 *   - Sony per-console clock correction stored in ICC NVS partition 4
 *     (4 x 0x300-byte chunks at offsets 0x1000, 0x1300, 0x1620, 0x1920 -> 3072-byte
 *     registry container, validated by Sony's dual-half checksum and layout ID 0x01320001;
 *     signed 64-bit correction at offset 0x6c).
 *   - UTC epoch = counter + 1325376000 + correction.
 *
 * Strictly read-only: never writes to Sony NVS flash.
 */
#ifndef PS5_RTC_H
#define PS5_RTC_H

#include <stdint.h>

#define PS5_RTC_BAR4_PAGE       0x8000u
#define PS5_RTC_STATUS_OFF      0x00CCu   /* BAR4 + 0x80CC */
#define PS5_RTC_COUNTER_OFF     0x00D0u   /* BAR4 + 0x80D0 */
#define PS5_RTC_VALID_MASK      0x0300u
#define PS5_RTC_EPOCH           1325376000LL /* 2012-01-01 00:00:00 UTC */
#define PS5_RTC_MIN_UTC         946684800LL  /* 2000-01-01 */
#define PS5_RTC_MAX_UTC         4102444799LL /* 2099-12-31 */
#define PS5_RTC_SANE_UTC        1735689600LL /* 2025-01-01 */
#define PS5_RTC_MAX_CORRECTION  (10LL * 366LL * 86400LL)
#define PS5_RTC_UNTESTED_MAX    (2LL * 366LL * 86400LL) /* FW 10.01/12.20 untested layouts (e.g. -365d 45m) */

#define PS5_RTC_ICC_SERVICE_NVS 0x03u
#define PS5_RTC_ICC_NVS_READ    0x0001u
#define PS5_RTC_NVS_PART        4u
#define PS5_RTC_NVS_CHUNKS      4u
#define PS5_RTC_NVS_CHUNK_SIZE  0x300u
#define PS5_RTC_REG_IMAGE_SIZE  (PS5_RTC_NVS_CHUNKS * PS5_RTC_NVS_CHUNK_SIZE) /* 0xC00 = 3072 */
#define PS5_RTC_REG_SUM1        0x10u
#define PS5_RTC_REG_LAYOUT      0x24u
#define PS5_RTC_REG_CORRECTION  0x6Cu
#define PS5_RTC_REG_HALF        0x600u
#define PS5_RTC_REG_SUM2        0x620u
#define PS5_RTC_REG_USED2       0x624u
#define PS5_RTC_REG_MAGIC1      0x19680228u
#define PS5_RTC_REG_MAGIC2      0x19990816u
#define PS5_RTC_REG_LAYOUT_ID   0x01320001u

static __inline uint16_t ps5_rtc_nvs_offset(unsigned chunk_index)
{
    static const uint16_t offsets[PS5_RTC_NVS_CHUNKS] = { 0x1000u, 0x1300u, 0x1620u, 0x1920u };
    return chunk_index < PS5_RTC_NVS_CHUNKS ? offsets[chunk_index] : 0u;
}

static __inline void ps5_rtc_build_nvs_read_req(unsigned chunk_index, uint8_t req[6])
{
    uint16_t off = ps5_rtc_nvs_offset(chunk_index);
    req[0] = 0u;
    req[1] = PS5_RTC_NVS_PART;
    req[2] = (uint8_t)(off & 0xFFu);
    req[3] = (uint8_t)(off >> 8);
    req[4] = (uint8_t)(PS5_RTC_NVS_CHUNK_SIZE & 0xFFu);
    req[5] = (uint8_t)(PS5_RTC_NVS_CHUNK_SIZE >> 8);
}

static __inline uint16_t ps5_rtc_le16(const uint8_t *p)
{
    return (uint16_t)p[0] | ((uint16_t)p[1] << 8);
}

static __inline uint32_t ps5_rtc_le32(const uint8_t *p)
{
    return (uint32_t)p[0] | ((uint32_t)p[1] << 8) | ((uint32_t)p[2] << 16) | ((uint32_t)p[3] << 24);
}

static __inline uint32_t ps5_rtc_be32(const uint8_t *p)
{
    return ((uint32_t)p[0] << 24) | ((uint32_t)p[1] << 16) | ((uint32_t)p[2] << 8) | (uint32_t)p[3];
}

static __inline int64_t ps5_rtc_le64(const uint8_t *p)
{
    uint64_t lo = ps5_rtc_le32(p);
    uint64_t hi = ps5_rtc_le32(p + 4);
    return (int64_t)(lo | (hi << 32));
}

/* Sony's registry container checksum over one 0x600-byte half, with magic substituted in [slot..slot+3]. */
static __inline uint32_t ps5_rtc_reg_checksum(const uint8_t *data, unsigned slot, uint32_t magic)
{
    static const uint8_t seed[8] = { 0x72, 0x02, 0x85, 0x61, 0xe0, 0x1c, 0xbb, 0x89 };
    uint64_t state = 0x89bb1ce061850272ULL;
    for (unsigned i = 0; i < PS5_RTC_REG_HALF; i++) {
        uint8_t x = (i >= slot && i < slot + 4u)
                    ? (uint8_t)((magic >> ((i - slot) * 8u)) & 0xFFu)
                    : data[i];
        state = (uint64_t)(x ? x : 3u) * (state + ((uint64_t)(seed[i & 7u] ^ x) << ((i & 7u) * 8u)));
    }
    return (uint32_t)(state >> 32);
}

/* Validate assembled 3072-byte NVS partition 4 registry container and extract signed correction.
 * Returns 0 on tested layout, 1 on valid untested layout (e.g. FW 10.01/12.20, |corr| <= 2 years),
 * -1 invalid checksum, -2 invalid container (used2 out of range), -3 out-of-range correction. */
static __inline int ps5_rtc_parse_nvs_image(const uint8_t image[PS5_RTC_REG_IMAGE_SIZE], int64_t *correction_out)
{
    static const uint8_t head1[4] = { 0x01, 0x00, 0x30, 0x01 };
    static const uint8_t head2[4] = { 0x31, 0x00, 0x70, 0x01 };
    int tested_layout = 1;

    if (!image || !correction_out) return -1;
    uint32_t sum1 = ps5_rtc_reg_checksum(image, PS5_RTC_REG_SUM1, PS5_RTC_REG_MAGIC1);
    uint32_t sum2 = ps5_rtc_reg_checksum(image + PS5_RTC_REG_HALF,
                                         PS5_RTC_REG_SUM2 - PS5_RTC_REG_HALF,
                                         PS5_RTC_REG_MAGIC2);
    if (ps5_rtc_be32(image + PS5_RTC_REG_SUM1) != sum1 ||
        ps5_rtc_be32(image + PS5_RTC_REG_SUM2) != sum2)
        return -1;

    if (ps5_rtc_le16(image + PS5_RTC_REG_USED2) >= 0xBC1u)
        return -2;

    for (unsigned i = 0; i < 4u; i++) {
        if (image[i] != head1[i] || image[6u + i] != head2[i])
            tested_layout = 0;
    }
    if (ps5_rtc_le32(image + PS5_RTC_REG_LAYOUT) != PS5_RTC_REG_LAYOUT_ID)
        tested_layout = 0;

    int64_t corr = ps5_rtc_le64(image + PS5_RTC_REG_CORRECTION);
    if (tested_layout) {
        if (corr <= -PS5_RTC_MAX_CORRECTION || corr >= PS5_RTC_MAX_CORRECTION)
            return -3;
        *correction_out = corr;
        return 0;
    }
    if (corr < -PS5_RTC_UNTESTED_MAX || corr > PS5_RTC_UNTESTED_MAX)
        return -3;
    *correction_out = corr;
    return 1;
}

/* Compute UTC Unix epoch from raw Salina counter + correction. Returns 0 if in valid [2000..2099] range. */
static __inline int ps5_rtc_compute_utc(uint32_t counter, int64_t correction, int64_t *utc_out)
{
    if (!utc_out) return -1;
    if (correction <= -PS5_RTC_MAX_CORRECTION || correction >= PS5_RTC_MAX_CORRECTION)
        return -1;
    int64_t base = (int64_t)counter + PS5_RTC_EPOCH;
    int64_t utc = base + correction;
    if (utc < PS5_RTC_MIN_UTC || utc > PS5_RTC_MAX_UTC)
        return -1;
    *utc_out = utc;
    return 0;
}

/* Checked UTC conversion: for untested NVS layouts, also require UTC >= 2025-01-01. */
static __inline int ps5_rtc_compute_utc_checked(uint32_t counter, int64_t correction, int untested, int64_t *utc_out)
{
    if (ps5_rtc_compute_utc(counter, correction, utc_out) != 0)
        return -1;
    if (untested && *utc_out < PS5_RTC_SANE_UTC)
        return -1;
    return 0;
}

static __inline int ps5_rtc_status_valid(uint32_t status)
{
    return (status != 0xFFFFFFFFu && (status & PS5_RTC_VALID_MASK) == PS5_RTC_VALID_MASK) ? 1 : 0;
}

#endif /* PS5_RTC_H */
