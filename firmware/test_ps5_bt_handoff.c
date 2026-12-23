/* SPDX-License-Identifier: GPL-2.0-only
 * Host unit tests for firmware/ps5-bt-handoff.h.
 */
#include <stdint.h>
#include <stdio.h>
#include <string.h>
#include "ps5-bt-handoff.h"

static int fails = 0;
#define CHECK(c) do { if (!(c)) { fprintf(stderr, "FAIL %s:%d: %s\n", __FILE__, __LINE__, #c); fails++; } } while (0)

static void make_slot(uint8_t slot[PS5_BT_SLOT_SIZE], const uint8_t mac_msb[6],
                      const uint8_t key[16], uint32_t cod, const char *name, uint8_t flags)
{
    memset(slot, 0, PS5_BT_SLOT_SIZE);
    for (int i = 0; i < 6; i++) slot[i] = mac_msb[5 - i]; /* GameOS stores MAC reversed */
    slot[8]  = (uint8_t)(cod & 0xFFu);
    slot[9]  = (uint8_t)((cod >> 8) & 0xFFu);
    slot[10] = (uint8_t)((cod >> 16) & 0xFFu);
    memcpy(slot + 16, key, 16);
    slot[32] = flags;
    if (name) {
        size_t n = strlen(name);
        if (n > 127) n = 127;
        memcpy(slot + 128, name, n);
    }
}

int main(void)
{
    struct ps5_bt_handoff h;
    uint8_t slot[PS5_BT_SLOT_SIZE];
    const uint8_t mac1[6] = { 0xA0, 0xAB, 0x51, 0x12, 0x34, 0x56 };
    const uint8_t key1[16] = { 0x01,0x23,0x45,0x67,0x89,0xAB,0xCD,0xEF,0xFE,0xDC,0xBA,0x98,0x76,0x54,0x32,0x10 };
    const uint8_t mac2[6] = { 0xBC, 0xC7, 0x46, 0xAA, 0xBB, 0xCC };
    const uint8_t key2[16] = { 0x11,0x22,0x33,0x44,0x55,0x66,0x77,0x88,0x99,0xAA,0xBB,0xCC,0xDD,0xEE,0xFF,0x01 };

    ps5_bt_handoff_init(&h);

    /* 1. Active DualSense slot */
    make_slot(slot, mac1, key1, 0x002508u, "DualSense Wireless Controller", 0x40u);
    CHECK(ps5_bt_handoff_add_gameos_slot(&h, slot) == 1);

    /* 2. Removed bond (bit 6 clear) must be silently ignored (not counted as skipped) */
    make_slot(slot, mac2, key2, 0x002508u, "Removed Pad", 0x00u);
    CHECK(ps5_bt_handoff_add_gameos_slot(&h, slot) == 0);
    CHECK(h.count == 1 && h.skipped == 0);

    /* 3. Duplicate MAC must be rejected and counted as skipped */
    make_slot(slot, mac1, key2, 0x002508u, "Duplicate", 0x40u);
    CHECK(ps5_bt_handoff_add_gameos_slot(&h, slot) == -1);
    CHECK(h.count == 1 && h.skipped == 1);

    /* 4. Zero link key must be skipped */
    uint8_t zero_key[16] = { 0 };
    make_slot(slot, mac2, zero_key, 0x002508u, "Bad Key", 0x40u);
    CHECK(ps5_bt_handoff_add_gameos_slot(&h, slot) == -1);
    CHECK(h.count == 1 && h.skipped == 2);

    /* 5. Control char in name must be skipped */
    make_slot(slot, mac2, key2, 0x002508u, "Bad\x07Name", 0x40u);
    CHECK(ps5_bt_handoff_add_gameos_slot(&h, slot) == -1);
    CHECK(h.count == 1 && h.skipped == 3);

    /* 6. Second valid device */
    make_slot(slot, mac2, key2, 0x002540u, "PS5 Keyboard", 0x40u);
    CHECK(ps5_bt_handoff_add_gameos_slot(&h, slot) == 1);
    CHECK(h.count == 2 && h.skipped == 3);

    uint32_t total = ps5_bt_handoff_finalize(&h);
    CHECK(total == PS5_BT_HDR_SIZE + 2 * PS5_BT_ENTRY_SIZE);
    CHECK(ps5_bt_handoff_validate(&h, total) == total);
    CHECK(ps5_bt_handoff_validate(&h, total - 1) == 0);

    /* Check decoded fields */
    CHECK(memcmp(h.entries[0].peer, mac1, 6) == 0);
    CHECK(memcmp(h.entries[0].key, key1, 16) == 0);
    CHECK(h.entries[0].dev_class == 0x002508u);
    CHECK(strcmp(h.entries[0].name, "DualSense Wireless Controller") == 0);

    /* Tamper check */
    h.entries[0].key[0] ^= 0x01u;
    CHECK(ps5_bt_handoff_validate(&h, total) == 0);
    h.entries[0].key[0] ^= 0x01u;
    CHECK(ps5_bt_handoff_validate(&h, total) == total);

    /* Zeroing */
    ps5_bt_memzero(&h, sizeof(h));
    CHECK(ps5_bt_handoff_validate(&h, sizeof(h)) == 0);

    if (fails) { fprintf(stderr, "ps5_bt_handoff: %d FAIL\n", fails); return 1; }
    printf("ps5_bt_handoff: ALL PASS (entry=%zu handoff=%zu)\n", sizeof(struct ps5_bt_entry), sizeof(struct ps5_bt_handoff));
    return 0;
}
