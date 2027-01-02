/* SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
 * Native HDMI 2.1 FRL (FRL rate 4, 4x8 Gbps, YCbCr 4:2:2 8 bpc SDR) for VERDE
 * (PS5 Slim, converter == 3), ported 1:1 from PS5 Linux drivers/ps5/frl-verde.inc
 * and the VERDE helpers in drivers/ps5/hdmi.c.
 * Pure C, no allocation. */
#ifndef PS5_VERDE_FRL_H
#define PS5_VERDE_FRL_H
#include "icc-hdmi.h"
#include "hdmi-commands.h"
#include "ps5-display-mode.h"

/* Optional delay callback in milliseconds (used while waiting for the converter's link-up event). */
typedef void (*ps5_verde_frl_sleep_ms)(void *ctx, unsigned ms);

/* Returns the monotonic count of VERDE link-up notifications (ICC HDMI event 3) seen by the driver.
 * Must be safe to call without holding the ICC lock. */
typedef unsigned (*ps5_verde_frl_link_up)(void *ctx);

/* Optional per-ICC-transaction gate callback (same contract as ps5_hp_gate):
 * after=0 acquires the ICC lock before one transaction (non-zero aborts);
 * after=1 releases the ICC lock immediately after that transaction.
 * Never held across sleep_fn waits so power button / fan / hotplug stay responsive. */
typedef int (*ps5_verde_frl_gate)(void *ctx, unsigned index, unsigned stage, int after);

/* Build-only packet helpers (unit-testable without hardware). */
/* ps5_verde_frl_init_pkt: initVerdeStatus(status) - quiesce FRL/HDCP paths and stop output (event 3 = 0).
 * status comes from converter register 0xf3 (0 resets unconditionally; used for cleanup). */
int ps5_verde_frl_init_pkt(uint8_t status, struct ps5_hdmi_commands *out);
/* Register + execute sequence 0x84: output/audio/DSC setup, waits for 0x4001 == 3. */
int ps5_verde_frl_output_sequence_pkt(struct ps5_hdmi_commands *out);
/* Register + execute sequence 0x8a: AVI (YCbCr 4:2:2, VIC) + SPD + generic packet enables + unmute video. */
int ps5_verde_frl_packet_sequence_pkt(uint8_t vic, struct ps5_hdmi_commands *out);

/* Stop the VERDE FRL output and put the bridge back into its reset state (initVerde). */
int ps5_verde_frl_cleanup_gated(const struct ps5_hdmi_config *c, const struct ps5_icc_io *io,
                                struct ps5_hdmi_commands *pkt, ps5_icc_notification note, void *note_ctx,
                                ps5_verde_frl_gate gate, void *gate_ctx);

/* Execute the PS5 Linux VERDE FRL startup sequence for timing t (VIC 117/119 4K100 or 118/120 4K120,
 * YCbCr 4:2:2 8 bpc SDR, FRL rate 4) followed by VERDE video stages 12/13 (audio config + unmute).
 * Waits up to PS5_VERDE_FRL_LINK_TIMEOUT_MS for the link-up event (event 3) using link_up_fn; like
 * Linux verde_wait_link() a timeout is accepted when HDCP is off (VERDE stage 6 sends HDCP mode 1),
 * because event 3 carries the sink's BKSV and may not be delivered then. *link_seen reports whether
 * the event was observed. On any transport/build error runs ps5_verde_frl_cleanup_gated() before
 * returning non-zero. *last_step receives the 1-based step that failed (0 on success). */
#define PS5_VERDE_FRL_LINK_TIMEOUT_MS 3500u
#define PS5_VERDE_FRL_LINK_POLL_MS     100u
int ps5_verde_frl_program_gated(const struct ps5_hdmi_config *c, const struct ps5_icc_io *io,
                                struct ps5_hdmi_commands *pkt, const struct ps5_timing *t,
                                ps5_icc_notification note, void *note_ctx,
                                ps5_verde_frl_sleep_ms sleep_fn, void *sleep_ctx,
                                ps5_verde_frl_link_up link_up_fn, void *link_ctx,
                                ps5_verde_frl_gate gate, void *gate_ctx,
                                unsigned *last_step, int *link_seen);
#endif
