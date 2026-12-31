/* SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
 * Native HDMI 2.1 FRL (4x8 Gbps, YCbCr 4:2:2 8 bpc SDR) for FLAVA3 (MN864739),
 * ported 1:1 from PS5 Linux drivers/ps5/frl-native.inc & frl-native-msgs.h.
 * Pure C, no allocation. */
#ifndef PS5_FLAVA3_FRL_H
#define PS5_FLAVA3_FRL_H
#include "icc-hdmi.h"
#include "hdmi-commands.h"
#include "ps5-display-mode.h"

/* Optional delay callback in milliseconds (used during the 1000 ms post-start settle and 3000 ms link poll). */
typedef void (*ps5_frl_sleep_ms)(void *ctx, unsigned ms);

/* Optional per-ICC-transaction gate callback (same contract as ps5_hp_gate):
 * after=0 acquires the ICC lock before one transaction (non-zero aborts);
 * after=1 releases the ICC lock immediately after that transaction.
 * Never held across sleep_fn waits so power button / fan / hotplug stay responsive. */
typedef int (*ps5_frl_gate)(void *ctx, unsigned index, unsigned stage, int after);

/* Build-only packet helpers (unit-testable without hardware). */
int ps5_flava3_frl_scdc_write_stopped_pkt(uint8_t offset, uint8_t value, struct ps5_hdmi_commands *out);
int ps5_flava3_frl_basic_video_pkt(const struct ps5_hdmi_config *c, uint8_t vic, uint8_t selector,
                                   struct ps5_hdmi_commands *out);
int ps5_flava3_frl_video_sequence_pkt(uint8_t vic, struct ps5_hdmi_commands *out);

/* Stop FLAVA3 encoder and clear sink SCDC FRL_Rate (0x31 = 0) so the sink cleanly returns to TMDS. */
int ps5_flava3_frl_cleanup(const struct ps5_hdmi_config *c, const struct ps5_icc_io *io,
                           struct ps5_hdmi_commands *pkt, ps5_icc_notification note, void *note_ctx);
int ps5_flava3_frl_cleanup_gated(const struct ps5_hdmi_config *c, const struct ps5_icc_io *io,
                                 struct ps5_hdmi_commands *pkt, ps5_icc_notification note, void *note_ctx,
                                 ps5_frl_gate gate, void *gate_ctx);
/* Same as above, plus optional 50 ms sink settle delay via sleep_fn outside the ICC gate after SCDC 0x31 = 0. */
int ps5_flava3_frl_cleanup_sleep_gated(const struct ps5_hdmi_config *c, const struct ps5_icc_io *io,
                                       struct ps5_hdmi_commands *pkt, ps5_icc_notification note, void *note_ctx,
                                       ps5_frl_sleep_ms sleep_fn, void *sleep_ctx,
                                       ps5_frl_gate gate, void *gate_ctx);

/* Execute the full PS5 Linux native FRL startup sequence for timing t (VIC 117/119 4K100 or 118/120 4K120,
 * YCbCr 4:2:2 8 bpc SDR, FRL rate 4). Verifies 0x7019 bit 6 (FRL active) and 0x705f bit 7 (unmuted).
 * On any error runs ps5_flava3_frl_cleanup_gated() before returning non-zero.
 * *last_step receives the 1-based step index that failed (0 on success). */
int ps5_flava3_frl_program(const struct ps5_hdmi_config *c, const struct ps5_icc_io *io,
                           struct ps5_hdmi_commands *pkt, const struct ps5_timing *t,
                           ps5_icc_notification note, void *note_ctx,
                           ps5_frl_sleep_ms sleep_fn, void *sleep_ctx,
                           unsigned *last_step);
int ps5_flava3_frl_program_gated(const struct ps5_hdmi_config *c, const struct ps5_icc_io *io,
                                 struct ps5_hdmi_commands *pkt, const struct ps5_timing *t,
                                 ps5_icc_notification note, void *note_ctx,
                                 ps5_frl_sleep_ms sleep_fn, void *sleep_ctx,
                                 ps5_frl_gate gate, void *gate_ctx,
                                 unsigned *last_step);
#endif
