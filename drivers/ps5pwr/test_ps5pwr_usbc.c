/* Host unit test for ps5pwr-usbc.c & firmware/ps5-usbc.h with a mocked ICC mailbox. */
#include <assert.h>
#include <stdint.h>
#include <stdio.h>
#include <string.h>
#include "ps5pwr-usbc.h"

static uint16_t rd16(const uint8_t *p) { return (uint16_t)(p[0] | (p[1] << 8)); }
static uint32_t rd32(const uint8_t *p) { return (uint32_t)p[0] | ((uint32_t)p[1] << 8) | ((uint32_t)p[2] << 16) | ((uint32_t)p[3] << 24); }
static void wr16(uint8_t *p, uint16_t v) { p[0] = (uint8_t)v; p[1] = (uint8_t)(v >> 8); }

static uint16_t icc_sum(const uint8_t *m, unsigned n)
{
    uint16_t s = 0;
    for (unsigned i = 0; i < n; i++)
        if (i != 10u && i != 11u) s = (uint16_t)(s + m[i]);
    return s;
}

struct mock_emc {
    uint8_t mbox[0x1000];
    uint32_t bell_stat, bell_mask;
    uint64_t ticks;
    uint8_t cur_mode, target_mode;
    unsigned mode_polls_left;
    unsigned max_table_slots; /* simulate EMC rejecting > N rows */
    unsigned table_calls;
    unsigned last_table_count;
    uint8_t last_table_bytes[PS5_USBC_MAX_TABLE_BYTES];
    unsigned last_table_len;
    unsigned vbus_on, working_notified;
    unsigned mode_history[16], mode_hist_len;
    uint8_t conn_state[9];
    int queue_notify_on_next;
    unsigned notify_count;
    unsigned total_delay_ms;
    int reject_all_tables;
    uint8_t reply_pending[0x800];
    unsigned reply_pending_len;
};

static struct mock_emc g_emc;
static uint16_t g_match_vid = 0u;

static void build_reply(const uint8_t *req, const uint8_t *payload, unsigned plen)
{
    uint8_t *m = g_emc.reply_pending;
    unsigned total = 12u + plen;
    if (total < 32u) total = 32u;
    memset(m, 0, total);
    m[0] = 0x42;
    m[1] = req[1];
    wr16(m + 2, (uint16_t)(rd16(req + 2) | 0x4000u));
    m[4] = 3;
    wr16(m + 6, rd16(req + 6));
    wr16(m + 8, (uint16_t)total);
    if (payload && plen) memcpy(m + 12, payload, plen);
    wr16(m + 10, icc_sum(m, total));
    g_emc.reply_pending_len = total;
}

static void handle_request(void)
{
    const uint8_t *req = g_emc.mbox;
    uint8_t svc = req[1];
    uint16_t cmd = rd16(req + 2);
    uint16_t len = rd16(req + 8);
    const uint8_t *body = req + 12;
    unsigned blen = len > 12u ? (unsigned)(len - 12u) : 0u;

    if (svc == PS5_USBC_SERVICE && cmd == PS5_USBC_SET_SUPPORTED_DEVS) {
        g_emc.table_calls++;
        uint8_t count = body[1];
        g_emc.last_table_count = count;
        g_emc.last_table_len = 2u + count * 10u;
        assert(g_emc.last_table_len <= blen);
        memcpy(g_emc.last_table_bytes, body, g_emc.last_table_len);
        uint8_t st[2] = { 0, 0 };
        if (g_emc.reject_all_tables || count > g_emc.max_table_slots) {
            wr16(st, 0x0001u); /* EMC rejects */
        } else if (g_match_vid != 0u) {
            int matched = 0;
            for (unsigned i = 0u; i < count; i++) {
                if (rd16(body + 2u + i * 10u) == g_match_vid) { matched = 1; break; }
            }
            g_emc.conn_state[6] = matched ? 2u : 1u;
            g_emc.conn_state[8] = matched ? 2u : 1u;
        }
        build_reply(req, st, 2u);
    } else if (svc == PS5_DEV_SERVICE && cmd == PS5_DEV_CMD_SET_POWER) {
        assert(body[0] == PS5_DEV_ID_VBUS && body[1] == 1u);
        g_emc.vbus_on = 1u;
        uint8_t st[2] = { 0, 0 };
        build_reply(req, st, 2u);
    } else if (svc == PS5_USBC_SERVICE && cmd == PS5_USBC_NOTIFY_SOC_WORKING) {
        assert(body[0] == 0u && body[1] == 0u);
        g_emc.working_notified = 1u;
        uint8_t st[2] = { 0, 0 };
        build_reply(req, st, 2u);
    } else if (svc == PS5_USBC_SERVICE && cmd == PS5_USBC_SET_PDCON_OP_MODE) {
        assert(body[0] == 0u);
        g_emc.target_mode = body[1];
        g_emc.mode_polls_left = 2u; /* take 2 polls to settle */
        if (g_emc.mode_hist_len < 16u) g_emc.mode_history[g_emc.mode_hist_len++] = body[1];
        uint8_t st[2] = { 0, 0 };
        build_reply(req, st, 2u);
    } else if (svc == PS5_USBC_SERVICE && cmd == PS5_USBC_GET_PDCON_OP_MODE) {
        if (g_emc.mode_polls_left > 0u) {
            g_emc.mode_polls_left--;
            if (g_emc.mode_polls_left == 0u) g_emc.cur_mode = g_emc.target_mode;
        }
        uint8_t rep[3] = { 0, 0, g_emc.cur_mode };
        build_reply(req, rep, 3u);
    } else if (svc == PS5_USBC_SERVICE && cmd == PS5_USBC_GET_DEV_CONN_STATE) {
        uint8_t rep[11] = { 0, 0 };
        memcpy(rep + 2, g_emc.conn_state, 9u);
        build_reply(req, rep, 11u);
    } else {
        assert(0 && "unexpected ICC request");
    }
    wr16(g_emc.mbox + 0x7f0, 0u);
    wr16(g_emc.mbox + 0x7f4, 1u);
    memcpy(g_emc.mbox + 0x800, g_emc.reply_pending, g_emc.reply_pending_len);
    g_emc.bell_stat |= 1u;
}

static uint32_t m_read(void *c, unsigned reg, unsigned off, unsigned w)
{
    (void)c;
    if (reg == 0u) {
        uint32_t v = 0u;
        for (unsigned i = 0u; i < w; i++) v |= (uint32_t)g_emc.mbox[off + i] << (8u * i);
        return v;
    }
    if (off == 0x14u) return g_emc.bell_stat;
    return 0u;
}

static void m_write(void *c, unsigned reg, unsigned off, unsigned w, uint32_t v)
{
    (void)c;
    if (reg == 0u) {
        for (unsigned i = 0u; i < w; i++) g_emc.mbox[off + i] = (uint8_t)(v >> (8u * i));
        return;
    }
    if (off == 0x14u) g_emc.bell_stat &= ~v;
    else if (off == 4u && v == 1u) handle_request();
    else if (off == 4u && v == 2u) g_emc.bell_stat &= ~1u;
}

static uint64_t m_ticks(void *c) { (void)c; return ++g_emc.ticks; }
static void m_relax(void *c) { (void)c; }
static void m_delay(void *c, unsigned ms) { (void)c; g_emc.total_delay_ms += ms; }
static void m_note(void *c, uint8_t svc, uint16_t type, const uint8_t *p, unsigned n)
{
    (void)c; (void)type; (void)p; (void)n;
    if (svc == PS5_USBC_SERVICE) g_emc.notify_count++;
}

static void test_parser(void)
{
    struct ps5_usbc_dev_entry e[6];
    unsigned n = ps5_usbc_parse_device_list(NULL, e, 6u);
    assert(n == 6u && e[0].vid == 0x05e3u && e[5].vid == 0x0451u);

    n = ps5_usbc_parse_device_list("  ", e, 6u);
    assert(n == 6u && e[0].vid == 0x05e3u);

    n = ps5_usbc_parse_device_list("05E3, 0x0BDA:1234, 2109:0100-01ff, zzzz, 0:1111, 1da0:0005-0002, 04b4", e, 6u);
    assert(n == 4u);
    assert(e[0].vid == 0x05e3u && e[0].pid_min == 0x0000u && e[0].pid_max == 0xffffu);
    assert(e[1].vid == 0x0bdau && e[1].pid_min == 0x1234u && e[1].pid_max == 0x1234u);
    assert(e[2].vid == 0x2109u && e[2].pid_min == 0x0100u && e[2].pid_max == 0x01ffu);
    assert(e[3].vid == 0x04b4u && e[3].pid_min == 0x0000u && e[3].pid_max == 0xffffu);
}

static void test_wire_format_and_apply(void)
{
    struct ps5_icc_io io = { NULL, m_read, m_write, m_ticks, m_relax, 10000 };
    struct ps5_usbc_policy_ctx ctx;
    memset(&g_emc, 0, sizeof(g_emc));
    memset(&ctx, 0, sizeof(ctx));
    wr16(g_emc.mbox + 0x7f4, 1u);
    g_emc.cur_mode = 4u;
    g_emc.max_table_slots = 8u;
    g_emc.conn_state[0] = 1; /* connected */
    g_emc.conn_state[5] = 1; /* orientation */
    g_emc.conn_state[6] = 1; /* dp_alt */
    g_emc.conn_state[7] = 0x04; /* pin C */
    g_emc.conn_state[8] = 1; /* hpd */

    ctx.enabled = 1u;
    ctx.delay_ms = m_delay;
    ctx.note_cb = m_note;
    {
        int ar = ps5_usbc_apply_policy(&io, &ctx);
        if (ar != 0) fprintf(stderr, "apply failed r=%d last_error=%d\n", ar, ctx.last_error);
        assert(ar == 0);
    }
    assert(ctx.policy_ok == 1u);
    assert(ctx.saved_mode_valid == 1u && ctx.saved_mode == 4u);
    assert(ctx.table_count == 8u);
    assert(g_emc.last_table_len == 82u);
    assert(g_emc.last_table_bytes[0] == 0u && g_emc.last_table_bytes[1] == 8u);
    /* Verify Sony row 0 & 1 retained verbatim */
    assert(rd16(g_emc.last_table_bytes + 2) == 0x054cu);
    assert(rd16(g_emc.last_table_bytes + 4) == 0x0cdeu);
    assert(rd16(g_emc.last_table_bytes + 6) == 0x0cdeu);
    assert(rd32(g_emc.last_table_bytes + 8) == 2u);
    assert(rd16(g_emc.last_table_bytes + 12) == 0x054cu);
    assert(rd16(g_emc.last_table_bytes + 14) == 0x0d6bu);
    assert(rd16(g_emc.last_table_bytes + 16) == 0x0d75u);
    assert(rd32(g_emc.last_table_bytes + 18) == 0u);
    /* Verify Genesys slot 2 */
    assert(rd16(g_emc.last_table_bytes + 22) == 0x05e3u);
    assert(g_emc.vbus_on == 1u && g_emc.working_notified == 1u);
    assert(ctx.pdcon_mode == 5u && g_emc.cur_mode == 5u);
    assert(g_emc.total_delay_ms >= 200u);
    assert(ctx.state_valid == 1u && ctx.state.connected == 1 && ctx.state.dp_alt == 1 && ctx.state.hpd == 1);
    assert(ctx.active_vids[0] == 0x054cu && ctx.active_vids[2] == 0x05e3u && ctx.active_vids[7] == 0x0451u);

    /* Reconnect delegates to proven 5-step allowlist + VBUS=1 + SOC_WORKING + NORMAL (5);
     * NEVER sends DETECT_ONLY (3) and NEVER powers off VBUS (2). */
    g_emc.mode_hist_len = 0;
    g_emc.table_calls = 0;
    assert(ps5_usbc_reconnect(&io, &ctx) == 0);
    assert(g_emc.vbus_on == 1u && g_emc.table_calls == 1u);
    assert(g_emc.mode_hist_len == 1u && g_emc.mode_history[0] == 5u);
    assert(ctx.pdcon_mode == 5u && ctx.policy_ok == 1u);

    /* Restore */
    assert(ps5_usbc_restore_mode(&io, &ctx) == 0);
    assert(ctx.saved_mode_valid == 0u);
    assert(g_emc.target_mode == 4u);
}

static void test_stepdown_fallback(void)
{
    struct ps5_icc_io io = { NULL, m_read, m_write, m_ticks, m_relax, 10000 };
    struct ps5_usbc_policy_ctx ctx;
    memset(&g_emc, 0, sizeof(g_emc));
    memset(&ctx, 0, sizeof(ctx));
    wr16(g_emc.mbox + 0x7f4, 1u);
    g_emc.cur_mode = 5u;
    g_emc.max_table_slots = 3u; /* EMC accepts max 3 rows */
    ctx.enabled = 1u;
    ctx.delay_ms = m_delay;
    {
        int ar = ps5_usbc_apply_policy(&io, &ctx);
        if (ar != 0) fprintf(stderr, "apply failed r=%d last_error=%d\n", ar, ctx.last_error);
        assert(ar == 0);
    }
    assert(g_emc.table_calls == 4u); /* tried 8, 6, 4, 3 */
    assert(ctx.table_count == 3u);
    assert(ctx.active_vids[2] == 0x05e3u && ctx.active_vids[3] == 0u);
}

static void test_auto_probe(void)
{
    struct ps5_icc_io io = { NULL, m_read, m_write, m_ticks, m_relax, 10000 };
    struct ps5_usbc_policy_ctx ctx;
    static const uint16_t cands[] = {
        0x1111u, 0x2222u, 0x3333u, 0x4444u, 0x5555u, 0x6666u,
        0x7777u, 0x8888u, 0x9999u, 0xaaaau, 0xbbbbu, 0xccccu
    };
    uint16_t found = 0u;
    int r;

    /* Helper: simulate EMC entering dp_alt=2 when g_match_vid is present in last_table_bytes */
    memset(&g_emc, 0, sizeof(g_emc));
    memset(&ctx, 0, sizeof(ctx));
    wr16(g_emc.mbox + 0x7f4, 1u);
    g_emc.cur_mode = 5u;
    g_emc.max_table_slots = 8u;
    g_emc.conn_state[0] = 3u;
    g_emc.conn_state[6] = 1u;
    ctx.enabled = 1u;
    ctx.state_valid = 1u;
    ctx.state.connected = 3u;
    ctx.state.dp_alt = 1u;
    ctx.extra_count = (uint8_t)ps5_usbc_parse_device_list(NULL, ctx.extra, PS5_USBC_MAX_EXTRA_DEVICES);

    /* Case 1: skip when already dp_alt == 2 */
    ctx.state.dp_alt = 2u;
    assert(ps5_usbc_auto_probe(&io, &ctx, cands, 12u, &found) == 0 && found == 0u);

    /* Case 2: skip when connected != 3 */
    ctx.state.connected = 1u; ctx.state.dp_alt = 1u;
    assert(ps5_usbc_auto_probe(&io, &ctx, cands, 12u, &found) == 0 && found == 0u);

    /* Case 3: no candidate matches -> restores defaults and returns 0 */
    ctx.state.connected = 3u; ctx.state.dp_alt = 1u;
    g_match_vid = 0xdeadu;
    r = ps5_usbc_auto_probe(&io, &ctx, cands, 12u, &found);
    assert(r == 0 && found == 0u);
    assert(ctx.extra[0].vid == 0x05e3u && ctx.extra[3].vid == 0x0b05u);

    /* Case 4: match in batch 2 (0x9999) -> binary-searched and pinned at slot 0 */
    g_match_vid = 0x9999u;
    ctx.state.connected = 3u; ctx.state.dp_alt = 1u;
    r = ps5_usbc_auto_probe(&io, &ctx, cands, 12u, &found);
    assert(r == 1 && found == 0x9999u);
    assert(ctx.extra[0].vid == 0x9999u && ctx.extra[1].vid == 0x05e3u && ctx.state.dp_alt == 2u);
    g_match_vid = 0u;
}

static void test_boot_init_non_destructive(void)
{
    struct ps5_icc_io io = { NULL, m_read, m_write, m_ticks, m_relax, 10000 };
    struct ps5_usbc_policy_ctx ctx;

    /* Case 1: UEFI r6.2.63+ already set allowlist (tbl=8) + NORMAL (mode=5) with front USB-C SSD connected -> ZERO writes! */
    memset(&g_emc, 0, sizeof(g_emc));
    memset(&ctx, 0, sizeof(ctx));
    wr16(g_emc.mbox + 0x7f4, 1u);
    g_emc.cur_mode = 5u;
    g_emc.max_table_slots = 8u;
    g_emc.conn_state[0] = 3u; g_emc.conn_state[1] = 1u; g_emc.conn_state[6] = 1u; g_emc.conn_state[8] = 1u;
    ctx.enabled = 1u;
    ctx.delay_ms = m_delay;
    ctx.extra_count = (uint8_t)ps5_usbc_parse_device_list(NULL, ctx.extra, PS5_USBC_MAX_EXTRA_DEVICES);
    assert(ps5_usbc_boot_init(&io, &ctx, 8u, 0, 0) == 1);
    assert(ctx.policy_ok == 1u && ctx.table_count == 8u && ctx.pdcon_mode == 5u);
    assert(g_emc.table_calls == 0u && g_emc.mode_hist_len == 0u && g_emc.vbus_on == 0u && g_emc.working_notified == 0u);

    /* Case 2: Older UEFI (uefi_tbl=0) + occupied front USB-C SSD + defer_if_occupied=1 -> deferred with ZERO writes! */
    memset(&g_emc, 0, sizeof(g_emc));
    memset(&ctx, 0, sizeof(ctx));
    wr16(g_emc.mbox + 0x7f4, 1u);
    g_emc.cur_mode = 5u;
    g_emc.max_table_slots = 8u;
    g_emc.conn_state[0] = 3u; g_emc.conn_state[1] = 1u; g_emc.conn_state[6] = 1u; g_emc.conn_state[8] = 1u;
    ctx.enabled = 1u;
    ctx.delay_ms = m_delay;
    assert(ps5_usbc_boot_init(&io, &ctx, 0u, 0, 1) == 2);
    assert(g_emc.table_calls == 0u && g_emc.mode_hist_len == 0u);

    /* Case 3: Older UEFI (uefi_tbl=0) + empty port (connected=1) -> safely applies full allowlist + mode 5! */
    memset(&g_emc, 0, sizeof(g_emc));
    memset(&ctx, 0, sizeof(ctx));
    wr16(g_emc.mbox + 0x7f4, 1u);
    g_emc.cur_mode = 4u;
    g_emc.max_table_slots = 8u;
    g_emc.conn_state[0] = 1u; g_emc.conn_state[6] = 1u; g_emc.conn_state[8] = 1u;
    ctx.enabled = 1u;
    ctx.delay_ms = m_delay;
    assert(ps5_usbc_boot_init(&io, &ctx, 0u, 0, 1) == 0);
    assert(ctx.policy_ok == 1u && ctx.table_count == 8u && ctx.pdcon_mode == 5u);
    assert(g_emc.table_calls == 1u && g_emc.mode_hist_len == 1u && g_emc.mode_history[0] == 5u);

    /* Case 4: DP Alt-Mode already active (connected=3, dp_alt=2, mode=5) even on older UEFI -> adopt with ZERO writes! */
    memset(&g_emc, 0, sizeof(g_emc));
    memset(&ctx, 0, sizeof(ctx));
    wr16(g_emc.mbox + 0x7f4, 1u);
    g_emc.cur_mode = 5u;
    g_emc.conn_state[0] = 3u; g_emc.conn_state[6] = 2u; g_emc.conn_state[8] = 2u;
    ctx.enabled = 1u;
    ctx.delay_ms = m_delay;
    ctx.extra_count = (uint8_t)ps5_usbc_parse_device_list(NULL, ctx.extra, PS5_USBC_MAX_EXTRA_DEVICES);
    assert(ps5_usbc_boot_init(&io, &ctx, 0u, 0, 1) == 1);
    assert(ctx.policy_ok == 1u && g_emc.table_calls == 0u && g_emc.mode_hist_len == 0u);
}

static void test_apply_policy_no_detect_only_on_connected_non_alt(void)
{
    struct ps5_icc_io io = { NULL, m_read, m_write, m_ticks, m_relax, 10000 };
    struct ps5_usbc_policy_ctx ctx;
    memset(&g_emc, 0, sizeof(g_emc));
    memset(&ctx, 0, sizeof(ctx));
    wr16(g_emc.mbox + 0x7f4, 1u);
    g_emc.cur_mode = 5u;
    g_emc.max_table_slots = 8u;
    g_emc.conn_state[0] = 3u; g_emc.conn_state[6] = 1u; g_emc.conn_state[8] = 1u;
    ctx.enabled = 1u;
    ctx.pdcon_mode = 5u;
    ctx.state_valid = 1u;
    ctx.state.connected = 3u;
    ctx.state.dp_alt = 1u;
    ctx.delay_ms = m_delay;
    assert(ps5_usbc_apply_policy(&io, &ctx) == 0);
    assert(g_emc.vbus_on == 1u);
    /* Must NEVER emit DETECT_ONLY (3); only NORMAL (5). */
    assert(g_emc.mode_hist_len == 1u && g_emc.mode_history[0] == 5u);
    assert(g_emc.table_calls == 1u && ctx.pdcon_mode == 5u && ctx.policy_ok == 1u);
}

static void test_fleet_vids_in_batch1(void)
{
    struct ps5_icc_io io = { NULL, m_read, m_write, m_ticks, m_relax, 10000 };
    struct ps5_usbc_policy_ctx ctx;
    const uint16_t fleet_vids[2] = { 0x057eu, 0x25a4u };
    unsigned v;

    /* Ensure fleet-verified VIDs (Nintendo/HJW 0x057E, 0x25A4) sit inside batch 1 (first 6 entries). */
    assert(PS5_USBC_PROBE_VID_COUNT >= PS5_USBC_MAX_EXTRA_DEVICES);
    for (v = 0u; v < 2u; v++) {
        int in_batch1 = 0;
        for (unsigned i = 0u; i < PS5_USBC_MAX_EXTRA_DEVICES; i++) {
            if (g_ps5_usbc_probe_vids[i] == fleet_vids[v]) { in_batch1 = 1; break; }
        }
        assert(in_batch1);

        memset(&g_emc, 0, sizeof(g_emc));
        memset(&ctx, 0, sizeof(ctx));
        wr16(g_emc.mbox + 0x7f4, 1u);
        g_emc.cur_mode = 5u;
        g_emc.max_table_slots = 8u;
        g_emc.conn_state[0] = 3u; /* connected */
        g_emc.conn_state[2] = 2u; /* active PD vconn */
        g_emc.conn_state[4] = 2u; /* mux */
        g_emc.conn_state[6] = 1u; /* dp_alt not yet negotiated */
        g_emc.conn_state[8] = 1u; /* hpd */
        g_match_vid = fleet_vids[v];

        ctx.enabled = 1u;
        ctx.delay_ms = m_delay;
        ctx.state_valid = 1u;
        ctx.state.connected = 3u;
        ctx.state.vconn = 2u;
        ctx.state.mux = 2u;
        ctx.state.dp_alt = 1u;
        ctx.extra_count = (uint8_t)ps5_usbc_parse_device_list(NULL, ctx.extra, PS5_USBC_MAX_EXTRA_DEVICES);

        uint16_t found = 0u;
        int r = ps5_usbc_auto_probe(&io, &ctx, g_ps5_usbc_probe_vids, PS5_USBC_PROBE_VID_COUNT, &found);
        assert(r == 1 && found == fleet_vids[v]);
        assert(ctx.extra[0].vid == fleet_vids[v]);
        assert(ctx.state.dp_alt == 2u && ctx.state.hpd == 2u);
        /* Must have found in batch 1 + binary search (at most 5 table writes). */
        assert(g_emc.table_calls <= 5u);
    }
    g_match_vid = 0u;
}

int main(void)
{
    test_parser();
    test_wire_format_and_apply();
    test_stepdown_fallback();
    test_auto_probe();
    test_fleet_vids_in_batch1();
    test_boot_init_non_destructive();
    test_apply_policy_no_detect_only_on_connected_non_alt();
    printf("ps5pwr-usbc host tests: ALL PASSED\n");
    return 0;
}
