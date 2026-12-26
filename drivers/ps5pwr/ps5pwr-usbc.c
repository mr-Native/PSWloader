/* SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0 */
/* Pure-C, WDK-free PS5 front USB-C DisplayPort Alt-Mode policy core for ps5pwr. */
#include "ps5pwr-usbc.h"

static uint16_t usbc_le16(const uint8_t *p)
{
    return (uint16_t)((uint16_t)p[0] | ((uint16_t)p[1] << 8));
}

static int usbc_hex_val(char c)
{
    if (c >= '0' && c <= '9') return c - '0';
    if (c >= 'a' && c <= 'f') return c - 'a' + 10;
    if (c >= 'A' && c <= 'F') return c - 'A' + 10;
    return -1;
}

static int usbc_is_space(char c)
{
    return c == ' ' || c == '\t' || c == '\r' || c == '\n';
}

static int usbc_parse_hex16(const char **pp, uint16_t *out)
{
    const char *p = *pp;
    uint32_t val = 0u;
    unsigned digits = 0u;
    if (p[0] == '0' && (p[1] == 'x' || p[1] == 'X')) p += 2;
    while (*p) {
        int d = usbc_hex_val(*p);
        if (d < 0) break;
        val = (val << 4) | (uint32_t)d;
        digits++;
        if (digits > 4u || val > 0xffffu) return 0;
        p++;
    }
    if (digits == 0u) return 0;
    *out = (uint16_t)val;
    *pp = p;
    return 1;
}

unsigned ps5_usbc_parse_device_list(const char *csv,
                                    struct ps5_usbc_dev_entry *out,
                                    unsigned max_extra)
{
    unsigned count = 0u, i;
    const char *p;
    if (!out || max_extra == 0u) return 0u;
    if (max_extra > PS5_USBC_MAX_EXTRA_DEVICES) max_extra = PS5_USBC_MAX_EXTRA_DEVICES;

    if (!csv) {
        for (i = 0u; i < max_extra; i++) out[i] = g_ps5_usbc_generic_defaults[i];
        return max_extra;
    }
    p = csv;
    while (*p && usbc_is_space(*p)) p++;
    if (!*p) {
        for (i = 0u; i < max_extra; i++) out[i] = g_ps5_usbc_generic_defaults[i];
        return max_extra;
    }

    while (*p && count < max_extra) {
        uint16_t vid = 0u, pid_min = 0x0000u, pid_max = 0xffffu;
        int ok = 1;
        while (*p && (usbc_is_space(*p) || *p == ',' || *p == ';')) p++;
        if (!*p) break;
        if (!usbc_parse_hex16(&p, &vid) || vid == 0u) {
            ok = 0;
        } else if (*p == ':') {
            p++;
            if (!usbc_parse_hex16(&p, &pid_min)) {
                ok = 0;
            } else if (*p == '-') {
                p++;
                if (!usbc_parse_hex16(&p, &pid_max) || pid_max < pid_min) ok = 0;
            } else {
                pid_max = pid_min;
            }
        }
        while (*p && usbc_is_space(*p)) p++;
        if (*p && *p != ',' && *p != ';') ok = 0;
        while (*p && *p != ',' && *p != ';') p++;
        if (*p == ',' || *p == ';') p++;
        if (ok) {
            out[count].vid = vid;
            out[count].pid_min = pid_min;
            out[count].pid_max = pid_max;
            out[count].flags = 0u;
            count++;
        }
    }
    if (count == 0u) {
        for (i = 0u; i < max_extra; i++) out[i] = g_ps5_usbc_generic_defaults[i];
        return max_extra;
    }
    return count;
}

static void usbc_delay(struct ps5_usbc_policy_ctx *ctx, unsigned ms)
{
    if (ctx && ctx->delay_ms && ms > 0u) ctx->delay_ms(ctx->delay_ctx, ms);
}

static int usbc_checked_query(const struct ps5_icc_io *io,
                              struct ps5_usbc_policy_ctx *ctx,
                              uint8_t service, uint16_t cmd,
                              const uint8_t *payload, unsigned payload_bytes,
                              uint8_t *reply_data, unsigned reply_want)
{
    uint8_t buf[128];
    unsigned got = 0u, i;
    int r;
    if (!io || !ctx) return -1;
    if (2u + reply_want > sizeof(buf)) return -1;
    for (i = 0u; i < sizeof(buf); i++) buf[i] = 0u;
    r = ps5_icc_query_events(io, service, cmd,
                             payload, payload_bytes,
                             buf, (unsigned)sizeof(buf), &got,
                             ctx->note_cb, ctx->note_ctx);
    if (r != 0) return r;
    if (got < 2u + reply_want) return -4;
    if (usbc_le16(buf) != 0u) return -1000 - (int)usbc_le16(buf);
    if (reply_data && reply_want > 0u) {
        for (i = 0u; i < reply_want; i++) reply_data[i] = buf[2u + i];
    }
    return 0;
}

int ps5_usbc_query_mode(const struct ps5_icc_io *io,
                        struct ps5_usbc_policy_ctx *ctx,
                        uint8_t *mode_out)
{
    uint8_t q[2] = { (uint8_t)PS5_USBC_PORT, 0u };
    uint8_t m = 0u;
    int r = usbc_checked_query(io, ctx, PS5_USBC_SERVICE, PS5_USBC_GET_PDCON_OP_MODE, q, 2u, &m, 1u);
    if (r == 0) {
        ctx->pdcon_mode = m;
        if (mode_out) *mode_out = m;
    }
    return r;
}

int ps5_usbc_query_state(const struct ps5_icc_io *io,
                         struct ps5_usbc_policy_ctx *ctx)
{
    uint8_t q[2] = { (uint8_t)PS5_USBC_PORT, 0u };
    uint8_t raw[9];
    uint8_t mode = 0u;
    int r, changed = 0;
    if (!io || !ctx) return -1;
    r = usbc_checked_query(io, ctx, PS5_USBC_SERVICE, PS5_USBC_GET_DEV_CONN_STATE, q, 2u, raw, 9u);
    if (r != 0) {
        ctx->last_error = r;
        return r;
    }
    if (!ctx->state_valid ||
        ctx->state.connected != raw[0] ||
        ctx->state.device_type != raw[1] ||
        ctx->state.vconn != raw[2] ||
        ctx->state.power != raw[3] ||
        ctx->state.mux != raw[4] ||
        ctx->state.orientation != raw[5] ||
        ctx->state.dp_alt != raw[6] ||
        ctx->state.pin_assignment != raw[7] ||
        ctx->state.hpd != raw[8]) {
        changed = 1;
    }
    ctx->state.connected = raw[0];
    ctx->state.device_type = raw[1];
    ctx->state.vconn = raw[2];
    ctx->state.power = raw[3];
    ctx->state.mux = raw[4];
    ctx->state.orientation = raw[5];
    ctx->state.dp_alt = raw[6];
    ctx->state.pin_assignment = raw[7];
    ctx->state.hpd = raw[8];
    ctx->state_valid = 1u;

    (void)ps5_usbc_query_mode(io, ctx, &mode);
    if (changed) ctx->seq++;
    ctx->last_error = 0;
    return 0;
}

static int usbc_set_mode_and_wait(const struct ps5_icc_io *io,
                                  struct ps5_usbc_policy_ctx *ctx,
                                  uint8_t target_mode)
{
    uint8_t q[2] = { (uint8_t)PS5_USBC_PORT, target_mode };
    uint8_t observed = 0u;
    unsigned attempt;
    int r = usbc_checked_query(io, ctx, PS5_USBC_SERVICE, PS5_USBC_SET_PDCON_OP_MODE, q, 2u, 0, 0u);
    if (r != 0) return r;
    for (attempt = 0u; attempt < 40u; attempt++) {
        r = ps5_usbc_query_mode(io, ctx, &observed);
        if (r != 0) return r;
        if (observed == target_mode) return 0;
        usbc_delay(ctx, 50u);
    }
    return -3; /* timeout waiting for PDCON mode transition */
}

static int usbc_install_allowlist(const struct ps5_icc_io *io,
                                  struct ps5_usbc_policy_ctx *ctx)
{
    /* Automatic step-down if controller firmware caps table slots below 8 (8->6->4->3). */
    static const unsigned caps[4] = { 8u, 6u, 4u, 3u };
    unsigned extra_have = ctx->extra_count;
    unsigned c, prev_try = 0u;
    int last_err = -1;

    if (extra_have == 0u) {
        extra_have = ps5_usbc_parse_device_list(0, ctx->extra, PS5_USBC_MAX_EXTRA_DEVICES);
        ctx->extra_count = (uint8_t)extra_have;
    }

    for (c = 0u; c < 4u; c++) {
        unsigned want_total = caps[c];
        unsigned max_total = PS5_USBC_SONY_DEVICES + extra_have;
        unsigned try_total = want_total > max_total ? max_total : want_total;
        unsigned try_extra = try_total - PS5_USBC_SONY_DEVICES;
        uint8_t payload[PS5_USBC_MAX_TABLE_BYTES];
        unsigned bytes, total_out = 0u;
        uint16_t vids[PS5_USBC_MAX_DEVICES];
        int r;

        if (try_total == prev_try) continue;
        prev_try = try_total;
        bytes = ps5_usbc_build_supported_devices(payload, (unsigned)sizeof(payload),
                                                 ctx->extra, try_extra, &total_out, vids);
        if (bytes == 0u) continue;
        r = usbc_checked_query(io, ctx, PS5_USBC_SERVICE, PS5_USBC_SET_SUPPORTED_DEVS,
                               payload, bytes, 0, 0u);
        if (r == 0) {
            unsigned i;
            ctx->table_count = (uint8_t)total_out;
            for (i = 0u; i < PS5_USBC_MAX_DEVICES; i++) ctx->active_vids[i] = vids[i];
            return 0;
        }
        last_err = r;
        /* Stop stepping down on transport failure (-1..-7); only step down on EMC status rejection. */
        if (r > -1000) break;
    }
    return last_err;
}

int ps5_usbc_apply_policy(const struct ps5_icc_io *io,
                          struct ps5_usbc_policy_ctx *ctx)
{
    uint8_t vbus[2] = { (uint8_t)PS5_DEV_ID_VBUS, 1u };
    uint8_t working[2] = { (uint8_t)PS5_USBC_PORT, 0u };
    uint8_t cur = 0u;
    int r;

    if (!io || !ctx) return -1;
    if (!ctx->enabled) {
        ctx->policy_ok = 0u;
        return 0;
    }

    if (!ctx->saved_mode_valid) {
        r = ps5_usbc_query_mode(io, ctx, &cur);
        if (r != 0) {
            ctx->policy_ok = 0u;
            ctx->last_error = r;
            return r;
        }
        ctx->saved_mode = cur;
        ctx->saved_mode_valid = 1u;
    }

    /* Follow upstream PS5 Linux (3c4b1b22) 5-step sequence: NEVER send DETECT_ONLY (3),
     * which knocks PDCON into mode=1 and active adapters (e.g. 0x0b05) into a vconn=1 reset loop. */
    r = usbc_install_allowlist(io, ctx);
    if (r != 0) {
        ctx->policy_ok = 0u;
        ctx->last_error = r;
        return r;
    }

    /* VBUS enable (device 2) + SoC working notification + 200 ms settle (matches 9bad84f9). */
    r = usbc_checked_query(io, ctx, PS5_DEV_SERVICE, PS5_DEV_CMD_SET_POWER, vbus, 2u, 0, 0u);
    if (r != 0) {
        ctx->policy_ok = 0u;
        ctx->last_error = r;
        return r;
    }
    r = usbc_checked_query(io, ctx, PS5_USBC_SERVICE, PS5_USBC_NOTIFY_SOC_WORKING, working, 2u, 0, 0u);
    if (r != 0) {
        ctx->policy_ok = 0u;
        ctx->last_error = r;
        return r;
    }
    usbc_delay(ctx, 200u);

    r = usbc_set_mode_and_wait(io, ctx, PS5_USBC_MODE_NORMAL);
    if (r != 0) {
        ctx->policy_ok = 0u;
        ctx->last_error = r;
        return r;
    }

    ctx->policy_ok = 1u;
    ctx->seq++;
    (void)ps5_usbc_query_state(io, ctx);
    return 0;
}

static void usbc_fill_adopted_vids(struct ps5_usbc_policy_ctx *ctx, unsigned total_count)
{
    unsigned i;
    if (total_count > PS5_USBC_MAX_DEVICES) total_count = PS5_USBC_MAX_DEVICES;
    ctx->table_count = (uint8_t)total_count;
    for (i = 0u; i < PS5_USBC_MAX_DEVICES; i++) ctx->active_vids[i] = 0u;
    for (i = 0u; i < PS5_USBC_SONY_DEVICES && i < total_count; i++)
        ctx->active_vids[i] = g_ps5_usbc_sony_defaults[i].vid;
    for (i = PS5_USBC_SONY_DEVICES; i < total_count; i++) {
        unsigned idx = i - PS5_USBC_SONY_DEVICES;
        if (idx < ctx->extra_count) ctx->active_vids[i] = ctx->extra[idx].vid;
        else if (idx < PS5_USBC_MAX_EXTRA_DEVICES) ctx->active_vids[i] = g_ps5_usbc_generic_defaults[idx].vid;
    }
}

int ps5_usbc_boot_init(const struct ps5_icc_io *io,
                       struct ps5_usbc_policy_ctx *ctx,
                       unsigned uefi_table_count,
                       int has_custom_list,
                       int defer_if_occupied)
{
    int r;
    if (!io || !ctx) return -1;
    if (!ctx->enabled) {
        ctx->policy_ok = 0u;
        return 0;
    }

    r = ps5_usbc_query_state(io, ctx);
    if (r != 0) return r;
    if (!ctx->saved_mode_valid) {
        ctx->saved_mode = ctx->pdcon_mode;
        ctx->saved_mode_valid = 1u;
    }

    /* Path A: UEFI r6.2.63+ already programmed allowlist + NORMAL mode before USB enumeration,
     * OR a DP Alt-Mode monitor is already active -> adopt read-only with ZERO port writes. */
    if ((uefi_table_count >= 3u && ctx->pdcon_mode == PS5_USBC_MODE_NORMAL && !has_custom_list) ||
        (ctx->state_valid && ctx->state.connected == 3u && ctx->state.dp_alt == 2u &&
         ctx->pdcon_mode == PS5_USBC_MODE_NORMAL)) {
        unsigned tc = uefi_table_count >= 3u ? uefi_table_count : (PS5_USBC_SONY_DEVICES + ctx->extra_count);
        usbc_fill_adopted_vids(ctx, tc);
        ctx->policy_ok = 1u;
        ctx->last_error = 0;
        return 1;
    }

    /* Path B: Front USB-C port is already occupied at boot (e.g. USB-C boot SSD on older UEFI) ->
     * never reset/re-program PDCON mid-boot so we can never trigger 0x7B INACCESSIBLE_BOOT_DEVICE. */
    if (defer_if_occupied && ctx->state_valid && ctx->state.connected == 3u) {
        ctx->policy_ok = (ctx->pdcon_mode == PS5_USBC_MODE_NORMAL) ? 1u : 0u;
        ctx->last_error = 0;
        return 2;
    }

    /* Path C: Port is empty (connected != 3) or explicitly safe to program -> apply full policy. */
    return ps5_usbc_apply_policy(io, ctx);
}

int ps5_usbc_reconnect(const struct ps5_icc_io *io,
                       struct ps5_usbc_policy_ctx *ctx)
{
    /* NEVER power off PS5_DEV_ID_VBUS (2) (USB boot SSD 0x7B BSOD) and NEVER send
     * DETECT_ONLY (3) (knocks PDCON into mode=1 and active adapters into vconn=1 loop).
     * Delegate cleanly to the proven 5-step allowlist + VBUS=1 + SOC_WORKING + NORMAL sequence. */
    return ps5_usbc_apply_policy(io, ctx);
}

static int usbc_confirm_dp_alt(const struct ps5_icc_io *io,
                               struct ps5_usbc_policy_ctx *ctx)
{
    /* Guard against transient dp_alt==2 glitches so auto-probe never pins a wrong VID. */
    int r;
    usbc_delay(ctx, 400u);
    r = ps5_usbc_query_state(io, ctx);
    if (r != 0) return r;
    return (ctx->state_valid && ctx->state.connected == 3u && ctx->state.dp_alt == 2u) ? 1 : 0;
}

static int usbc_probe_batch(const struct ps5_icc_io *io,
                            struct ps5_usbc_policy_ctx *ctx,
                            const uint16_t *vids,
                            unsigned count)
{
    unsigned i, poll;
    int r;
    if (count == 0u) return 0;
    if (count > PS5_USBC_MAX_EXTRA_DEVICES) count = PS5_USBC_MAX_EXTRA_DEVICES;
    for (i = 0u; i < count; i++) {
        ctx->extra[i].vid = vids[i];
        ctx->extra[i].pid_min = 0x0000u;
        ctx->extra[i].pid_max = 0xffffu;
        ctx->extra[i].flags = 0u;
    }
    ctx->extra_count = (uint8_t)count;
    r = ps5_usbc_apply_policy(io, ctx);
    if (r != 0) return r;
    if (ctx->state_valid && ctx->state.connected == 3u && ctx->state.dp_alt == 2u) {
        return usbc_confirm_dp_alt(io, ctx);
    }
    for (poll = 0u; poll < 15u; poll++) {
        usbc_delay(ctx, 200u);
        r = ps5_usbc_query_state(io, ctx);
        if (r != 0) return r;
        if (ctx->state_valid && ctx->state.connected != 3u) return 0;
        if (ctx->state_valid && ctx->state.dp_alt == 2u) {
            return usbc_confirm_dp_alt(io, ctx);
        }
    }
    return 0;
}

int ps5_usbc_auto_probe(const struct ps5_icc_io *io,
                        struct ps5_usbc_policy_ctx *ctx,
                        const uint16_t *candidates,
                        unsigned candidate_count,
                        uint16_t *found_vid_out)
{
    struct ps5_usbc_dev_entry saved_extra[PS5_USBC_MAX_EXTRA_DEVICES];
    uint8_t saved_count;
    unsigned start, i;
    if (found_vid_out) *found_vid_out = 0u;
    if (!io || !ctx || !candidates || candidate_count == 0u) return 0;
    if (!ctx->enabled || !ctx->state_valid) return 0;
    if (ctx->state.connected != 3u || ctx->state.dp_alt == 2u) return 0;

    saved_count = ctx->extra_count;
    for (i = 0u; i < PS5_USBC_MAX_EXTRA_DEVICES; i++) saved_extra[i] = ctx->extra[i];

    for (start = 0u; start < candidate_count; start += PS5_USBC_MAX_EXTRA_DEVICES) {
        unsigned k = candidate_count - start;
        int hit;
        if (k > PS5_USBC_MAX_EXTRA_DEVICES) k = PS5_USBC_MAX_EXTRA_DEVICES;
        hit = usbc_probe_batch(io, ctx, candidates + start, k);
        if (hit < 0) goto restore;
        if (hit == 0) continue;

        /* Binary-search within the matching batch to pinpoint the exact winning VID. */
        while (k > 1u) {
            unsigned half = k / 2u;
            int lh = usbc_probe_batch(io, ctx, candidates + start, half);
            if (lh < 0) goto restore;
            if (lh > 0) {
                k = half;
            } else {
                start += half;
                k -= half;
            }
        }
        {
            uint16_t found = candidates[start];
            unsigned slot = 1u;
            ctx->extra[0].vid = found;
            ctx->extra[0].pid_min = 0x0000u;
            ctx->extra[0].pid_max = 0xffffu;
            ctx->extra[0].flags = 0u;
            for (i = 0u; i < saved_count && slot < PS5_USBC_MAX_EXTRA_DEVICES; i++) {
                if (saved_extra[i].vid == found || saved_extra[i].vid == 0u) continue;
                ctx->extra[slot++] = saved_extra[i];
            }
            ctx->extra_count = (uint8_t)slot;
            if (ps5_usbc_apply_policy(io, ctx) != 0) goto restore;
            if (found_vid_out) *found_vid_out = found;
            return 1;
        }
    }

restore:
    for (i = 0u; i < PS5_USBC_MAX_EXTRA_DEVICES; i++) ctx->extra[i] = saved_extra[i];
    ctx->extra_count = saved_count;
    (void)ps5_usbc_apply_policy(io, ctx);
    return 0;
}

int ps5_usbc_restore_mode(const struct ps5_icc_io *io,
                          struct ps5_usbc_policy_ctx *ctx)
{
    uint8_t q[2];
    if (!io || !ctx || !ctx->enabled || !ctx->saved_mode_valid) return 0;
    q[0] = (uint8_t)PS5_USBC_PORT;
    q[1] = ctx->saved_mode;
    {
        int r = usbc_checked_query(io, ctx, PS5_USBC_SERVICE, PS5_USBC_SET_PDCON_OP_MODE, q, 2u, 0, 0u);
        if (r == 0) ctx->saved_mode_valid = 0u;
        return r;
    }
}
