/* SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0 */
/* Shared PS5 front USB-C DisplayPort Alt-Mode ICC protocol definitions & allowlist builder.
 * Plain C, usable in both EDK2 UEFI (PS5_EDK2) and Windows kernel / host unit tests.
 * Performs volatile RAM-only ICC 0x12/0x19 policy updates; never writes NVS. */
#ifndef PS5_USBC_H
#define PS5_USBC_H

#ifdef PS5_EDK2
#include <Base.h>
typedef UINT8 uint8_t;
typedef UINT16 uint16_t;
typedef UINT32 uint32_t;
#else
#include <stdint.h>
#endif

#define PS5_USBC_PORT               0u
#define PS5_USBC_SERVICE            0x12u
#define PS5_DEV_SERVICE             0x05u

#define PS5_DEV_CMD_SET_POWER       0x00u
#define PS5_DEV_ID_VBUS             2u

#define PS5_USBC_GET_DEV_CONN_STATE 0x0cu
#define PS5_USBC_SET_PDCON_OP_MODE  0x10u
#define PS5_USBC_GET_PDCON_OP_MODE  0x11u
#define PS5_USBC_NOTIFY_SOC_WORKING 0x15u
#define PS5_USBC_SET_SUPPORTED_DEVS 0x19u

#define PS5_USBC_MODE_DETECT_ONLY   3u
#define PS5_USBC_MODE_USB_CHARGING  4u
#define PS5_USBC_MODE_NORMAL        5u

#define PS5_USBC_MAX_DEVICES        8u
#define PS5_USBC_SONY_DEVICES       2u
#define PS5_USBC_MAX_EXTRA_DEVICES  (PS5_USBC_MAX_DEVICES - PS5_USBC_SONY_DEVICES)
#define PS5_USBC_DEVICE_REC_BYTES   10u
#define PS5_USBC_MAX_TABLE_BYTES    (2u + PS5_USBC_MAX_DEVICES * PS5_USBC_DEVICE_REC_BYTES)

#define PS5_USBC_FLAG_PD_ONLY       0x01u
#define PS5_USBC_FLAG_CAESAR        0x02u

struct ps5_usbc_dev_entry {
    uint16_t vid;
    uint16_t pid_min;
    uint16_t pid_max;
    uint32_t flags;
};

/* Candidate GET_DEV_CONN_STATE reply layout after the 2-byte controller status. */
struct ps5_usbc_conn_state {
    uint8_t connected;
    uint8_t device_type;
    uint8_t vconn;
    uint8_t power;
    uint8_t mux;
    uint8_t orientation;
    uint8_t dp_alt;
    uint8_t pin_assignment;
    uint8_t hpd;
};

/* Always retain both stock Sony rows at slots 0..1 when replacing the RAM table. */
static const struct ps5_usbc_dev_entry g_ps5_usbc_sony_defaults[PS5_USBC_SONY_DEVICES] = {
    { 0x054cu, 0x0cdeu, 0x0cdeu, PS5_USBC_FLAG_CAESAR }, /* PSVR2 / Caesar */
    { 0x054cu, 0x0d6bu, 0x0d75u, 0u }                    /* Sony accessory range */
};

/* Default generic third-party USB-C PD / DP Alt-Mode controller vendors (slots 2..7). */
static const struct ps5_usbc_dev_entry g_ps5_usbc_generic_defaults[PS5_USBC_MAX_EXTRA_DEVICES] = {
    { 0x05e3u, 0x0000u, 0xffffu, 0u }, /* Genesys Logic */
    { 0x0bdau, 0x0000u, 0xffffu, 0u }, /* Realtek */
    { 0x2109u, 0x0000u, 0xffffu, 0u }, /* VIA Labs */
    { 0x0b05u, 0x0000u, 0xffffu, 0u }, /* ASUS / ASMedia USB-C DP/HDMI */
    { 0x04b4u, 0x0000u, 0xffffu, 0u }, /* Cypress / Infineon */
    { 0x0451u, 0x0000u, 0xffffu, 0u }  /* Texas Instruments */
};

/* Curated auto-probe candidate pool for USB-C PD / DP Alt-Mode adapters not in defaults.
 * Scanned in batches of PS5_USBC_MAX_EXTRA_DEVICES only when connected==3 && dp_alt==1. */
static const uint16_t g_ps5_usbc_probe_vids[] = {
    0x1da0u, 0x048du, 0x0424u, 0x1fc9u, 0x1f29u, 0x057eu,
    0x2b0eu, 0x25c7u, 0x343cu, 0x1f9cu, 0x25a4u, 0x31b2u,
    0x2c4eu, 0x291au, 0x06cbu, 0x1af1u, 0x2b89u, 0x05acu,
    0x413cu, 0x17efu, 0x1d5cu, 0x090cu, 0x174cu, 0x04e8u,
    0x0639u, 0x050du, 0x2230u, 0x17e9u, 0x25fbu, 0x0483u,
    0x0e8du, 0x0781u, 0x0b95u, 0x2188u, 0x17a0u, 0x1a40u
};
#define PS5_USBC_PROBE_VID_COUNT ((unsigned)(sizeof(g_ps5_usbc_probe_vids) / sizeof(g_ps5_usbc_probe_vids[0])))

static inline void ps5_usbc_put_le16(uint8_t *p, uint16_t v)
{
    p[0] = (uint8_t)(v & 0xffu);
    p[1] = (uint8_t)((v >> 8) & 0xffu);
}

static inline void ps5_usbc_put_le32(uint8_t *p, uint32_t v)
{
    p[0] = (uint8_t)(v & 0xffu);
    p[1] = (uint8_t)((v >> 8) & 0xffu);
    p[2] = (uint8_t)((v >> 16) & 0xffu);
    p[3] = (uint8_t)((v >> 24) & 0xffu);
}

/* Encode ICC 0x12/0x19 payload: [port, count, count * 10-byte LE record].
 * extra may be NULL when extra_count == 0 (defaults to g_ps5_usbc_generic_defaults if desired by caller).
 * Returns exact wire byte count written to out (2 + total * 10), or 0 on bad args. */
static inline unsigned ps5_usbc_build_supported_devices(uint8_t *out, unsigned out_cap,
                                                        const struct ps5_usbc_dev_entry *extra,
                                                        unsigned extra_count,
                                                        unsigned *total_count_out,
                                                        uint16_t *vids_out)
{
    unsigned i, total, bytes;
    if (!out) return 0u;
    if (extra_count > PS5_USBC_MAX_EXTRA_DEVICES) extra_count = PS5_USBC_MAX_EXTRA_DEVICES;
    if (extra_count > 0u && !extra) return 0u;
    total = PS5_USBC_SONY_DEVICES + extra_count;
    bytes = 2u + total * PS5_USBC_DEVICE_REC_BYTES;
    if (out_cap < bytes) return 0u;
    out[0] = (uint8_t)PS5_USBC_PORT;
    out[1] = (uint8_t)total;
    for (i = 0u; i < PS5_USBC_SONY_DEVICES; i++) {
        uint8_t *rec = out + 2u + i * PS5_USBC_DEVICE_REC_BYTES;
        ps5_usbc_put_le16(rec + 0u, g_ps5_usbc_sony_defaults[i].vid);
        ps5_usbc_put_le16(rec + 2u, g_ps5_usbc_sony_defaults[i].pid_min);
        ps5_usbc_put_le16(rec + 4u, g_ps5_usbc_sony_defaults[i].pid_max);
        ps5_usbc_put_le32(rec + 6u, g_ps5_usbc_sony_defaults[i].flags);
        if (vids_out) vids_out[i] = g_ps5_usbc_sony_defaults[i].vid;
    }
    for (i = 0u; i < extra_count; i++) {
        unsigned slot = PS5_USBC_SONY_DEVICES + i;
        uint8_t *rec = out + 2u + slot * PS5_USBC_DEVICE_REC_BYTES;
        ps5_usbc_put_le16(rec + 0u, extra[i].vid);
        ps5_usbc_put_le16(rec + 2u, extra[i].pid_min);
        ps5_usbc_put_le16(rec + 4u, extra[i].pid_max);
        ps5_usbc_put_le32(rec + 6u, extra[i].flags);
        if (vids_out) vids_out[slot] = extra[i].vid;
    }
    if (vids_out) {
        for (i = total; i < PS5_USBC_MAX_DEVICES; i++) vids_out[i] = 0u;
    }
    if (total_count_out) *total_count_out = total;
    return bytes;
}

#endif /* PS5_USBC_H */
