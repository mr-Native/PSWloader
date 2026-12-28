/* SPDX-License-Identifier: GPL-2.0-only
 * ps5-bt-handoff.h - Compact GameOS -> UEFI -> Windows Bluetooth BR/EDR pairing handoff.
 *
 * Ports GameOS Bluetooth pairing export (ps5-linux-loader source/bluetooth.c, commits
 * 5d3b11e6 / 14276a7b) to PSWloader without requiring a writable FAT32 USB stick:
 *   1. PSWloader.elf reads active GameOS Bluetooth bonds from sceRegMgrGetBin(0x12010100 + i*0x10000),
 *      packs validated entries into struct ps5_bt_handoff (2968 bytes <= 4096) with IEEE CRC32,
 *      and writes it to PS5_BT_HANDOFF_PHYS (0x111020000) inside the reserved loader arena.
 *   2. UEFI (Ps5BootWindows.c) verifies magic + CRC32, publishes volatile runtime variable
 *      "PswBtPairings" (trimmed to 24 + count*92 bytes), and immediately wipes the 4 KiB RAM page.
 *   3. Windows (PSWBluetoothSync.ps1 running as SYSTEM) imports active BR/EDR link keys into
 *      HKLM\SYSTEM\CurrentControlSet\Services\BTHPORT\Parameters\Keys\<AdapterMac>\<PeerMac>
 *      (identical byte order to GameOS/BlueZ; no reversal) and clears the volatile variable.
 *
 * Header-free freestanding pure C: compiles identically in PS5 payload SDK, EDK2 UEFI, and host tests.
 */
#ifndef PS5_BT_HANDOFF_H
#define PS5_BT_HANDOFF_H

#define PS5_BT_HANDOFF_PHYS   0x111020000ULL
#define PS5_BT_HANDOFF_MAGIC  0x0031305442575350ULL /* "PSWBT01\0" LE */
#define PS5_BT_HANDOFF_VER    1u
#define PS5_BT_MAX_DEVICES    32u
#define PS5_BT_NAME_MAX       64u
#define PS5_BT_SLOT_SIZE      1000u
#define PS5_BT_HDR_SIZE       24u
#define PS5_BT_ENTRY_SIZE     92u

struct ps5_bt_entry {
    unsigned char peer[6];               /* MSB-first Bluetooth address (info[5]..info[0]) */
    unsigned char key_type;              /* 4 = Unauth P-192 (GameOS BR/EDR link key) */
    unsigned char name_len;              /* 1..63 */
    unsigned int  dev_class;             /* 24-bit Class of Device */
    unsigned char key[16];               /* 16-byte BR/EDR Link Key (direct BlueZ/Windows order) */
    char          name[PS5_BT_NAME_MAX]; /* NUL-terminated printable name */
};

struct ps5_bt_handoff {
    unsigned long long magic;
    unsigned int       version;
    unsigned int       count;
    unsigned int       skipped;
    unsigned int       crc32;
    struct ps5_bt_entry entries[PS5_BT_MAX_DEVICES];
};

typedef char ps5_bt_entry_size_check[sizeof(struct ps5_bt_entry) == PS5_BT_ENTRY_SIZE ? 1 : -1];
typedef char ps5_bt_handoff_page_check[sizeof(struct ps5_bt_handoff) <= 4096u ? 1 : -1];

static __inline void ps5_bt_memzero(void *p, unsigned int n)
{
    volatile unsigned char *b = (volatile unsigned char *)p;
    for (unsigned int i = 0; i < n; i++) b[i] = 0;
}

static __inline unsigned int ps5_bt_compute_crc(const struct ps5_bt_handoff *h)
{
    unsigned int hdr[3] = { h->version, h->count, h->skipped };
    unsigned int crc = 0xFFFFFFFFu;
    const unsigned char *p = (const unsigned char *)hdr;
    for (unsigned int i = 0; i < (unsigned int)sizeof(hdr); i++) {
        crc ^= (unsigned int)p[i];
        for (int b = 0; b < 8; b++)
            crc = (crc >> 1) ^ ((crc & 1u) ? 0xEDB88320u : 0u);
    }
    if (h->count > 0 && h->count <= PS5_BT_MAX_DEVICES) {
        const unsigned char *ep = (const unsigned char *)h->entries;
        unsigned int elen = h->count * (unsigned int)sizeof(struct ps5_bt_entry);
        for (unsigned int i = 0; i < elen; i++) {
            crc ^= (unsigned int)ep[i];
            for (int b = 0; b < 8; b++)
                crc = (crc >> 1) ^ ((crc & 1u) ? 0xEDB88320u : 0u);
        }
    }
    return ~crc;
}

static __inline void ps5_bt_handoff_init(struct ps5_bt_handoff *h)
{
    ps5_bt_memzero(h, (unsigned int)sizeof(*h));
    h->magic = PS5_BT_HANDOFF_MAGIC;
    h->version = PS5_BT_HANDOFF_VER;
}

/* Parse one 1000-byte GameOS Bluetooth registry slot (exact validation rules from
 * ps5-linux-loader source/bluetooth.c). Returns 1 if added, 0 if inactive/removed, -1 if skipped. */
static __inline int ps5_bt_handoff_add_gameos_slot(struct ps5_bt_handoff *h, const unsigned char slot[PS5_BT_SLOT_SIZE])
{
    if (!h || !slot) return -1;
    /* Removed bonds retain their keys in registry but clear bit 6 of byte 32. */
    if (!(slot[32] & 0x40u)) return 0;

    unsigned int key_or = 0, key_nonff = 0, addr_or = 0, addr_nonff = 0;
    unsigned int dev_class = (unsigned int)slot[8] | ((unsigned int)slot[9] << 8) | ((unsigned int)slot[10] << 16);
    for (int j = 16; j < 32; j++) {
        key_or |= slot[j];
        key_nonff |= (unsigned int)(slot[j] ^ 0xFFu);
    }
    for (int j = 0; j < 6; j++) {
        addr_or |= slot[j];
        addr_nonff |= (unsigned int)(slot[j] ^ 0xFFu);
    }
    unsigned int name_len = 0;
    while (name_len < 128u && slot[128u + name_len] != 0u) name_len++;
    int valid_name = (name_len > 0u && name_len < 128u);
    for (unsigned int j = 0; j < name_len; j++) {
        unsigned char c = slot[128u + j];
        if (c < 32u || c == 127u) { valid_name = 0; break; }
    }
    if (slot[6] || slot[7] || !key_or || !key_nonff || !addr_or || !addr_nonff || !dev_class || !valid_name) {
        if (h->skipped < PS5_BT_MAX_DEVICES) h->skipped++;
        return -1;
    }
    if (h->count >= PS5_BT_MAX_DEVICES) {
        if (h->skipped < PS5_BT_MAX_DEVICES) h->skipped++;
        return -1;
    }

    unsigned char peer[6] = { slot[5], slot[4], slot[3], slot[2], slot[1], slot[0] };
    for (unsigned int i = 0; i < h->count; i++) {
        int dup = 1;
        for (int k = 0; k < 6; k++) if (h->entries[i].peer[k] != peer[k]) { dup = 0; break; }
        if (dup) {
            if (h->skipped < PS5_BT_MAX_DEVICES) h->skipped++;
            return -1;
        }
    }

    struct ps5_bt_entry *e = &h->entries[h->count++];
    ps5_bt_memzero(e, (unsigned int)sizeof(*e));
    for (int k = 0; k < 6; k++) e->peer[k] = peer[k];
    e->key_type = 4u;
    e->dev_class = dev_class;
    for (int k = 0; k < 16; k++) e->key[k] = slot[16 + k];
    unsigned int copy_len = name_len < (PS5_BT_NAME_MAX - 1u) ? name_len : (PS5_BT_NAME_MAX - 1u);
    e->name_len = (unsigned char)copy_len;
    for (unsigned int k = 0; k < copy_len; k++) e->name[k] = (char)slot[128u + k];
    e->name[copy_len] = '\0';
    return 1;
}

static __inline unsigned int ps5_bt_handoff_finalize(struct ps5_bt_handoff *h)
{
    h->magic = PS5_BT_HANDOFF_MAGIC;
    h->version = PS5_BT_HANDOFF_VER;
    h->crc32 = ps5_bt_compute_crc(h);
    return PS5_BT_HDR_SIZE + h->count * PS5_BT_ENTRY_SIZE;
}

/* Validate a raw buffer (from RAM or UEFI variable). Returns total valid byte length (> 0), or 0 if invalid. */
static __inline unsigned int ps5_bt_handoff_validate(const struct ps5_bt_handoff *h, unsigned int avail_bytes)
{
    if (!h || avail_bytes < PS5_BT_HDR_SIZE) return 0;
    if (h->magic != PS5_BT_HANDOFF_MAGIC || h->version != PS5_BT_HANDOFF_VER) return 0;
    if (h->count > PS5_BT_MAX_DEVICES || h->skipped > PS5_BT_MAX_DEVICES) return 0;
    if (h->count + h->skipped > PS5_BT_MAX_DEVICES) return 0;
    unsigned int need = PS5_BT_HDR_SIZE + h->count * PS5_BT_ENTRY_SIZE;
    if (avail_bytes < need) return 0;
    if (ps5_bt_compute_crc(h) != h->crc32) return 0;
    return need;
}

#endif /* PS5_BT_HANDOFF_H */
