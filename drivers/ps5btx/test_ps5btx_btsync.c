/* Host unit test for drivers/ps5btx/ps5btx-btsync.h */
#include <assert.h>
#include <stddef.h>
#include <stdio.h>
#include <string.h>
#include "ps5btx-btsync.h"

int main(void)
{
    /* 1. HID class check */
    assert(ps5_bt_is_hid_class(0x002508u) == 1); /* DualSense gamepad */
    assert(ps5_bt_is_hid_class(0x002540u) == 1); /* Keyboard */
    assert(ps5_bt_is_hid_class(0x002404u) == 0); /* Audio headset */
    assert(ps5_bt_is_hid_class(0x000000u) == 0);

    /* 2. DualSense / DualSense Edge detection */
    assert(ps5_bt_detect_dualsense_pid("DualSense Wireless Controller") == PS5_DUALSENSE_PID);
    assert(ps5_bt_detect_dualsense_pid("dualsense wireless controller") == PS5_DUALSENSE_PID);
    assert(ps5_bt_detect_dualsense_pid("DualSense Edge Wireless Controller") == PS5_DUALSENSE_EDGE_PID);
    assert(ps5_bt_detect_dualsense_pid("dualsense edge") == PS5_DUALSENSE_EDGE_PID);
    assert(ps5_bt_detect_dualsense_pid("GLX PS5 Keyboard Mouse") == 0u);
    assert(ps5_bt_detect_dualsense_pid("DualShock 4") == 0u);
    assert(ps5_bt_detect_dualsense_pid(NULL) == 0u);

    /* 3. SDP blob sizes and PID patching */
    assert(sizeof(PS5_DUALSENSE_SDP_HID) == 589u);
    assert(sizeof(PS5_DUALSENSE_SDP_PNP_CACHED) == 84u);
    assert(sizeof(PS5_DUALSENSE_SDP_PNP_DYN) == 85u);
    unsigned char pnp_c[PS5_DUALSENSE_SDP_PNPC_LEN];
    unsigned char pnp_d[PS5_DUALSENSE_SDP_PNPD_LEN];
    ps5_bt_patch_pnp_sdp(pnp_c, pnp_d, PS5_DUALSENSE_PID);
    assert(pnp_c[65] == 0x0Cu && pnp_c[66] == 0xE6u);
    assert(pnp_d[66] == 0x0Cu && pnp_d[67] == 0xE6u);
    ps5_bt_patch_pnp_sdp(pnp_c, pnp_d, PS5_DUALSENSE_EDGE_PID);
    assert(pnp_c[65] == 0x0Du && pnp_c[66] == 0xF2u);
    assert(pnp_d[66] == 0x0Du && pnp_d[67] == 0xF2u);

    /* 4. MAC validation / format / parse */
    const unsigned char mac_zero[6] = { 0, 0, 0, 0, 0, 0 };
    const unsigned char mac_ff[6]   = { 0xFF, 0xFF, 0xFF, 0xFF, 0xFF, 0xFF };
    const unsigned char mac_ok[6]   = { 0x5C, 0x84, 0x3C, 0x68, 0x1C, 0xB6 };
    const unsigned char mac_peer[6] = { 0xBC, 0xC7, 0x46, 0x08, 0xE2, 0x2F };
    assert(ps5_bt_mac_valid(mac_zero) == 0);
    assert(ps5_bt_mac_valid(mac_ff) == 0);
    assert(ps5_bt_mac_valid(mac_ok) == 1);
    assert(ps5_bt_mac_equal(mac_ok, mac_ok) == 1);
    assert(ps5_bt_mac_equal(mac_ok, mac_peer) == 0);

    wchar_t wmac[13];
    ps5_bt_format_mac_w(mac_ok, wmac);
    unsigned char parsed[6] = { 0 };
    assert(ps5_bt_parse_mac_w(wmac, 12u, parsed) == 1);
    assert(ps5_bt_mac_equal(mac_ok, parsed) == 1);
    assert(ps5_bt_parse_mac_w(L"5C843C681CB6", 12u, parsed) == 1);
    assert(ps5_bt_mac_equal(mac_ok, parsed) == 1);
    assert(ps5_bt_parse_mac_w(L"000000000000", 12u, parsed) == 0);
    assert(ps5_bt_parse_mac_w(L"5c843c681cb", 11u, parsed) == 0);

    /* 5. Key validation */
    unsigned char k[16];
    memset(k, 0x00, sizeof(k));
    assert(ps5_bt_key_valid(k) == 0);
    memset(k, 0xFF, sizeof(k));
    assert(ps5_bt_key_valid(k) == 0);
    k[0] = 0x12u;
    assert(ps5_bt_key_valid(k) == 1);

    /* 6. Handoff blob validation */
    struct ps5_bt_handoff h;
    ps5_bt_handoff_init(&h);
    unsigned char slot[PS5_BT_SLOT_SIZE];
    memset(slot, 0, sizeof(slot));
    slot[0] = 0x2Fu; slot[1] = 0xE2u; slot[2] = 0x08u; slot[3] = 0x46u; slot[4] = 0xC7u; slot[5] = 0xBCu;
    slot[8] = 0x08u; slot[9] = 0x25u; slot[10] = 0x00u;
    for (int i = 0; i < 16; i++) slot[16 + i] = (unsigned char)(0xA0 + i);
    slot[32] = 0x40u;
    strcpy((char *)(slot + 128), "DualSense Wireless Controller");
    assert(ps5_bt_handoff_add_gameos_slot(&h, slot) == 1);
    unsigned int total = ps5_bt_handoff_finalize(&h);
    assert(total == PS5_BT_HDR_SIZE + PS5_BT_ENTRY_SIZE);
    assert(ps5_bt_handoff_validate(&h, total) == total);
    assert(ps5_bt_mac_equal(h.entries[0].peer, mac_peer) == 1);
    h.crc32 ^= 1u;
    assert(ps5_bt_handoff_validate(&h, total) == 0u);

    /* 7. HCI_Read_BD_ADDR Command Complete parser (pre-PDO capture) */
    const unsigned char bd_ok[12] = {
        0x0Eu, 0x0Au, 0x01u, 0x09u, 0x10u, 0x00u,
        0xB6u, 0x1Cu, 0x68u, 0x3Cu, 0x84u, 0x5Cu
    };
    unsigned char bd_out[6] = { 0 };
    assert(ps5_bt_parse_read_bd_addr_ev(bd_ok, sizeof(bd_ok), bd_out) == 1);
    assert(ps5_bt_mac_equal(bd_out, mac_ok) == 1);
    assert(ps5_bt_parse_read_bd_addr_ev(bd_ok, 11u, bd_out) == 0);
    assert(ps5_bt_parse_read_bd_addr_ev(NULL, sizeof(bd_ok), bd_out) == 0);
    assert(ps5_bt_parse_read_bd_addr_ev(bd_ok, sizeof(bd_ok), NULL) == 0);
    unsigned char bd_bad[12];
    memcpy(bd_bad, bd_ok, sizeof(bd_bad));
    bd_bad[3] = 0x03u; /* wrong opcode */
    assert(ps5_bt_parse_read_bd_addr_ev(bd_bad, sizeof(bd_bad), bd_out) == 0);
    memcpy(bd_bad, bd_ok, sizeof(bd_bad));
    bd_bad[5] = 0x01u; /* non-zero HCI status */
    assert(ps5_bt_parse_read_bd_addr_ev(bd_bad, sizeof(bd_bad), bd_out) == 0);
    memcpy(bd_bad, bd_ok, sizeof(bd_bad));
    memset(bd_bad + 6, 0x00, 6); /* zero MAC */
    assert(ps5_bt_parse_read_bd_addr_ev(bd_bad, sizeof(bd_bad), bd_out) == 0);
    memset(bd_bad + 6, 0xFF, 6); /* FF MAC */
    assert(ps5_bt_parse_read_bd_addr_ev(bd_bad, sizeof(bd_bad), bd_out) == 0);

    /* 8. HID peer cache + LINK_KEY_NOTIFY pre-seed trigger (LSB -> MSB reversal) */
    struct ps5_bt_hid_cache hc;
    unsigned char out_msb[6] = { 0 };
    ps5_bt_hid_cache_init(&hc);

    /* 8a. HCI_EV_CONN_REQUEST with DualSense COD 0x002508 -> triggers on 0x18 */
    const unsigned char conn_ds[12] = {
        0x04u, 0x0Au,
        0x2Fu, 0xE2u, 0x08u, 0x46u, 0xC7u, 0xBCu, /* bc:c7:46:08:e2:2f LSB-first */
        0x08u, 0x25u, 0x00u, 0x01u
    };
    const unsigned char lk_ds[25] = {
        0x18u, 0x17u,
        0x2Fu, 0xE2u, 0x08u, 0x46u, 0xC7u, 0xBCu,
        1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11, 12, 13, 14, 15, 16,
        0x04u
    };
    assert(ps5_bt_hid_cache_observe_event(&hc, lk_ds, sizeof(lk_ds), out_msb) == 0);
    assert(ps5_bt_hid_cache_observe_event(&hc, conn_ds, sizeof(conn_ds), out_msb) == 0);
    assert(ps5_bt_hid_cache_observe_event(&hc, lk_ds, sizeof(lk_ds), out_msb) == 1);
    assert(ps5_bt_mac_equal(out_msb, mac_peer) == 1);

    /* 8b. Non-HID COD (smartphone 0x5A020C) must NOT trigger */
    ps5_bt_hid_cache_init(&hc);
    const unsigned char conn_phone[12] = {
        0x04u, 0x0Au,
        0x11u, 0x22u, 0x33u, 0x44u, 0x55u, 0x66u,
        0x0Cu, 0x02u, 0x5Au, 0x01u
    };
    unsigned char lk_phone[25];
    memcpy(lk_phone, lk_ds, sizeof(lk_phone));
    memcpy(lk_phone + 2, conn_phone + 2, 6);
    assert(ps5_bt_hid_cache_observe_event(&hc, conn_phone, sizeof(conn_phone), out_msb) == 0);
    assert(ps5_bt_hid_cache_observe_event(&hc, lk_phone, sizeof(lk_phone), out_msb) == 0);

    /* 8c. HCI_EV_EXT_INQUIRY_RESULT (0x2F) with HID COD 0x002508 */
    ps5_bt_hid_cache_init(&hc);
    unsigned char eir[17];
    memset(eir, 0, sizeof(eir));
    eir[0] = 0x2Fu; eir[1] = 0x0Fu; eir[2] = 0x01u;
    memcpy(eir + 3, conn_ds + 2, 6);
    eir[12] = 0x08u; eir[13] = 0x25u; eir[14] = 0x00u;
    memset(out_msb, 0, 6);
    assert(ps5_bt_hid_cache_observe_event(&hc, eir, sizeof(eir), out_msb) == 0);
    assert(ps5_bt_hid_cache_observe_event(&hc, lk_ds, sizeof(lk_ds), out_msb) == 1);
    assert(ps5_bt_mac_equal(out_msb, mac_peer) == 1);

    /* 8d. HCI_EV_INQUIRY_RESULT_WITH_RSSI (0x22), N=2 parallel arrays (slot 1 is HID) */
    ps5_bt_hid_cache_init(&hc);
    unsigned char rssi[3 + 2 * 14];
    memset(rssi, 0, sizeof(rssi));
    rssi[0] = 0x22u; rssi[1] = (unsigned char)(1 + 2 * 14); rssi[2] = 2u;
    memcpy(rssi + 3, conn_phone + 2, 6);       /* idx 0: phone */
    memcpy(rssi + 3 + 6, conn_ds + 2, 6);      /* idx 1: DualSense */
    /* cod base = 3 + 2*8 = 19 */
    rssi[19] = 0x0Cu; rssi[20] = 0x02u; rssi[21] = 0x5Au; /* idx 0: phone */
    rssi[22] = 0x08u; rssi[23] = 0x25u; rssi[24] = 0x00u; /* idx 1: DualSense */
    memset(out_msb, 0, 6);
    assert(ps5_bt_hid_cache_observe_event(&hc, rssi, sizeof(rssi), out_msb) == 0);
    assert(ps5_bt_hid_cache_observe_event(&hc, lk_phone, sizeof(lk_phone), out_msb) == 0);
    assert(ps5_bt_hid_cache_observe_event(&hc, lk_ds, sizeof(lk_ds), out_msb) == 1);
    assert(ps5_bt_mac_equal(out_msb, mac_peer) == 1);

    /* 8e. HCI_EV_INQUIRY_RESULT (0x02), N=2 parallel arrays (slot 1 is HID keyboard 0x002540) */
    ps5_bt_hid_cache_init(&hc);
    unsigned char inq[3 + 2 * 14];
    memset(inq, 0, sizeof(inq));
    inq[0] = 0x02u; inq[1] = (unsigned char)(1 + 2 * 14); inq[2] = 2u;
    memcpy(inq + 3, conn_phone + 2, 6);
    memcpy(inq + 3 + 6, conn_ds + 2, 6);
    /* cod base = 3 + 2*9 = 21 */
    inq[21] = 0x0Cu; inq[22] = 0x02u; inq[23] = 0x5Au;
    inq[24] = 0x40u; inq[25] = 0x25u; inq[26] = 0x00u;
    memset(out_msb, 0, 6);
    assert(ps5_bt_hid_cache_observe_event(&hc, inq, sizeof(inq), out_msb) == 0);
    assert(ps5_bt_hid_cache_observe_event(&hc, lk_phone, sizeof(lk_phone), out_msb) == 0);
    assert(ps5_bt_hid_cache_observe_event(&hc, lk_ds, sizeof(lk_ds), out_msb) == 1);
    assert(ps5_bt_mac_equal(out_msb, mac_peer) == 1);

    /* 8f. HCI_EV_REMOTE_NAME_REQ_COMPLETE (0x07) with "DualSense Wireless Controller" */
    ps5_bt_hid_cache_init(&hc);
    unsigned char rname[9 + 30];
    memset(rname, 0, sizeof(rname));
    rname[0] = 0x07u; rname[1] = (unsigned char)(7 + 30); rname[2] = 0x00u;
    memcpy(rname + 3, conn_ds + 2, 6);
    memcpy(rname + 9, "DualSense Wireless Controller", 30);
    memset(out_msb, 0, 6);
    assert(ps5_bt_hid_cache_observe_event(&hc, rname, sizeof(rname), out_msb) == 0);
    assert(ps5_bt_hid_cache_observe_event(&hc, lk_ds, sizeof(lk_ds), out_msb) == 1);
    assert(ps5_bt_mac_equal(out_msb, mac_peer) == 1);

    puts("test_ps5btx_btsync: ALL PASS");
    return 0;
}
