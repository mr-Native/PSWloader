/* SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0 */
/* Pure-C, WDK-free PS5 front USB-C DisplayPort Alt-Mode policy core for ps5pwr.
 * Host-testable with a mocked ps5_icc_io (analog ps5pwr-hotplug.c). */
#ifndef PS5PWR_USBC_H
#define PS5PWR_USBC_H

#include "../../firmware/icc-power.h"
#include "../../firmware/ps5-usbc.h"

struct ps5_usbc_policy_ctx {
    uint8_t enabled;
    uint8_t policy_ok;
    uint8_t saved_mode_valid;
    uint8_t saved_mode;
    uint8_t pdcon_mode;
    uint8_t table_count;
    uint8_t extra_count;
    uint8_t state_valid;
    struct ps5_usbc_conn_state state;
    struct ps5_usbc_dev_entry extra[PS5_USBC_MAX_EXTRA_DEVICES];
    uint16_t active_vids[PS5_USBC_MAX_DEVICES];
    uint32_t seq;
    int32_t last_error;
    void (*delay_ms)(void *ctx, unsigned ms);
    void *delay_ctx;
    ps5_icc_notification note_cb;
    void *note_ctx;
};

/* Parse comma-separated hex entries: "VID", "VID:PID", or "VID:PIDMIN-PIDMAX".
 * Empty/NULL csv loads g_ps5_usbc_generic_defaults (6 entries).
 * Returns number of parsed extra entries (0..max_extra). Invalid tokens are skipped safely. */
unsigned ps5_usbc_parse_device_list(const char *csv,
                                    struct ps5_usbc_dev_entry *out,
                                    unsigned max_extra);

/* Read current PDCON op mode (ICC 0x12/0x11). Returns 0 on success, negative on transport/EMC error. */
int ps5_usbc_query_mode(const struct ps5_icc_io *io,
                        struct ps5_usbc_policy_ctx *ctx,
                        uint8_t *mode_out);

/* Read current USB-C port connection state (ICC 0x12/0x0c, 9 bytes) and op mode (0x12/0x11).
 * Returns 0 on success, negative on transport/EMC error. */
int ps5_usbc_query_state(const struct ps5_icc_io *io,
                         struct ps5_usbc_policy_ctx *ctx);

/* Install volatile RAM-only partner allowlist (ICC 0x12/0x19 with automatic step-down
 * 8->6->4->3), enable VBUS (0x05/0x00 {2,1}), notify SoC working (0x12/0x15 {0,0}),
 * wait 200 ms, switch PDCON to NORMAL (0x12/0x10 {0,5}), poll 0x12/0x11 up to 40x50 ms,
 * and refresh connection state (0x12/0x0c). */
int ps5_usbc_apply_policy(const struct ps5_icc_io *io,
                          struct ps5_usbc_policy_ctx *ctx);

/* Non-destructive boot-time USB-C policy initialization (v1.36.26):
 * Always queries PDCON mode + connection state read-only first.
 *  - If UEFI (r6.2.63+) already installed the allowlist (uefi_table_count >= 3) and PDCON is in NORMAL (5)
 *    with no custom user list, adopts the live state with ZERO mutating ICC writes (returns 1).
 *  - If DP Alt-Mode is already active (connected==3 && dp_alt==2 && mode==5), adopts without writes (returns 1).
 *  - If an unknown/storage USB-C device is already plugged in at boot (connected==3) and defer_if_occupied!=0
 *    (e.g. older UEFI without early init where a front USB-C boot SSD could suffer a 0x7B link reset),
 *    leaves the port untouched and returns 2.
 *  - Otherwise (port empty or safe to program), calls ps5_usbc_apply_policy() and returns 0 on success (<0 on error). */
int ps5_usbc_boot_init(const struct ps5_icc_io *io,
                       struct ps5_usbc_policy_ctx *ctx,
                       unsigned uefi_table_count,
                       int has_custom_list,
                       int defer_if_occupied);

/* Safe software reconnect cycle: DETECT_ONLY (3) -> 1000 ms -> NORMAL (5) -> poll -> state query. */
int ps5_usbc_reconnect(const struct ps5_icc_io *io,
                       struct ps5_usbc_policy_ctx *ctx);

/* Automatic bounded PD-VID discovery (modeled on ps5-linux@3c4b1b22).
 * Only runs when enabled && state_valid && state.connected == 3 && state.dp_alt != 2.
 * Scans candidates in batches of PS5_USBC_MAX_EXTRA_DEVICES, binary-searches a matching batch
 * to the single winning VID, places it at ctx->extra[0] (retaining top 5 defaults in slots 1..5),
 * and re-applies cleanly. Restores original ctx->extra on no match.
 * Returns 1 if a VID was discovered (written to *found_vid_out), 0 if skipped/no match, <0 on I/O error. */
int ps5_usbc_auto_probe(const struct ps5_icc_io *io,
                        struct ps5_usbc_policy_ctx *ctx,
                        const uint16_t *candidates,
                        unsigned candidate_count,
                        uint16_t *found_vid_out);

/* Restore saved PDCON op mode on stop/unload (best-effort, no NVS write). */
int ps5_usbc_restore_mode(const struct ps5_icc_io *io,
                          struct ps5_usbc_policy_ctx *ctx);

#endif /* PS5PWR_USBC_H */
