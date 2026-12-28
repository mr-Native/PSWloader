/* Unit test for PS5 Pro (Viola) SMU/BAPM/WGP extensions in smu-mbox.c */
#include <stdio.h>
#include <assert.h>
#include <string.h>
#include "smu-mbox.h"

static uint32_t g_last_msg = 0, g_last_arg = 0, g_last_extra = 0;
static int g_saw_query_wgp = 0, g_saw_req_wgp = 0;
static uint32_t g_req_wgp_arg = 0;
static uint32_t g_mock_resp = 1u;
static int g_mock_wake_answers = 0;
static int g_saw_get_version = 0;
static uint32_t g_mock_wgp_val = 0x12u;

static int mock_rd(void *ctx, uint32_t addr, uint32_t *val)
{
    (void)ctx;
    if (addr == PS5_SMU_RESP) { *val = g_mock_resp; return 0; }
    if (addr == PS5_SMU_ARG) {
        if (g_last_msg == PS5_SMU_MSG_QUERY_ACTIVE_WGP) *val = g_mock_wgp_val;
        else if (g_last_msg == PS5_SMU_MSG_GET_VERSION) *val = 0x004a1400u;
        else *val = g_last_arg;
        return 0;
    }
    *val = 0;
    return 0;
}

static int mock_wr(void *ctx, uint32_t addr, uint32_t val)
{
    (void)ctx;
    if (addr == PS5_SMU_RESP) { g_mock_resp = val; }
    else if (addr == PS5_SMU_ARG) g_last_arg = val;
    else if (addr == PS5_SMU_ARG2) g_last_extra = val;
    else if (addr == PS5_SMU_MSG) {
        g_last_msg = val;
        if (val == PS5_SMU_MSG_GET_VERSION) {
            g_saw_get_version++;
            if (g_mock_wake_answers) g_mock_resp = 1u;
        } else if (g_mock_resp == 0u) {
            g_mock_resp = 1u;
        }
        if (val == PS5_SMU_MSG_QUERY_ACTIVE_WGP) g_saw_query_wgp++;
        if (val == PS5_SMU_MSG_REQUEST_ACTIVE_WGP) { g_saw_req_wgp++; g_req_wgp_arg = g_last_arg; }
    }
    return 0;
}

static void mock_stall(void *ctx, uint32_t us) { (void)ctx; (void)us; }

int main(void)
{
    struct ps5_smn_ops ops = { 0, mock_rd, mock_wr, mock_stall };
    struct ps5_smu_state st;
    struct ps5_bapm_report rep;

    /* 1) Base PS5 (Oberon): 2230 MHz max, no WGP unlock */
    ps5_smu_set_viola(0);
    assert(ps5_smu_allowed(PS5_SMU_MSG_REQUEST_GFXCLK, 2230u) == 1);
    assert(ps5_smu_allowed(PS5_SMU_MSG_REQUEST_GFXCLK, 2231u) == 0);
    memset(&st, 0, sizeof(st));
    memset(&rep, 0, sizeof(rep));
    assert(ps5_smu_bapm_weights(&ops, &st, &rep) == 0);
    assert(g_saw_query_wgp == 0 && g_saw_req_wgp == 0);

    /* 2) PS5 Pro (Viola): 2350 MHz max, BAPM Set 3, enables 30 WGPs (60 CUs) */
    ps5_smu_set_viola(1);
    assert(ps5_smu_allowed(PS5_SMU_MSG_REQUEST_GFXCLK, 2350u) == 1);
    assert(ps5_smu_allowed(PS5_SMU_MSG_REQUEST_GFXCLK, 2351u) == 0);
    memset(&st, 0, sizeof(st));
    memset(&rep, 0, sizeof(rep));
    assert(ps5_smu_bapm_weights(&ops, &st, &rep) == 0);
    assert(g_saw_query_wgp == 1);
    assert(g_saw_req_wgp == 1);
    assert(g_req_wgp_arg == PS5PRO_ACTIVE_WGP_COUNT);
    assert(rep.l3_sent == 80u && rep.gfx_sent > 0u && rep.param_sent > 0u);

    puts("viola smu/bapm/wgp: all ok");
        /* 3) v0.9: WGP enable on its own (GPU driver reports the Viola firmware) */
    {
        uint32_t before = 0, after = 0; int nmsg0;
        ps5_smu_set_viola(1); memset(&st, 0, sizeof(st));
        g_saw_query_wgp = g_saw_req_wgp = 0;
        int rc = ps5_smu_viola_enable_wgps(&ops, &st, &before, &after);
        /* the mock answers 18 to every query: requested, but the SMU "kept" 18 -> 1 */
        assert(rc == 1 && before == 0x12u && after == 0x12u && g_saw_query_wgp == 2 && g_saw_req_wgp == 1 && g_req_wgp_arg == PS5PRO_ACTIVE_WGP_COUNT);
        /* 4) blocked (a Pro without the Viola firmware): nothing touches the mailbox */
        ps5_smu_set_blocked(1);
        nmsg0 = g_saw_query_wgp;
        assert(ps5_smu_viola_enable_wgps(&ops, &st, &before, &after) == -7 && g_saw_query_wgp == nmsg0);
        uint32_t r2 = 0, v2 = 0;
        g_last_msg = 0;
        assert(ps5_smu_send(&ops, &st, PS5_SMU_MSG_QUERY_GFXCLK, 0, &r2, &v2) == -7 && g_last_msg == 0);
        memset(&rep, 0, sizeof(rep));
        assert(ps5_smu_bapm_weights(&ops, &st, &rep) != 0 && g_last_msg == 0);
        assert(ps5_smu_boost_enter_window(&ops, &st, (2000u << 16) | 3200u, (2350u << 16) | 3500u, &r2) == -7);
        assert(ps5_smu_blocked() == 1);
        ps5_smu_set_blocked(0);
        assert(ps5_smu_send(&ops, &st, PS5_SMU_MSG_QUERY_GFXCLK, 0, &r2, &v2) == 0);
    }
    printf("viola v0.9: wgp enable + block ok\n");

    /* 5) ps5_smu_wake_if_zero: already primed, unprimed->woken, wedged (-4), blocked (-7) */
    {
        uint32_t ver = 0xdeadbeefu, before = 0, after = 0;
        ps5_smu_set_blocked(0);
        ps5_smu_set_viola(1);

        /* Case 1: RESP == 1 already -> returns 0 without sending GET_VERSION */
        memset(&st, 0, sizeof(st));
        g_mock_resp = 1u; g_saw_get_version = 0; g_last_msg = 0;
        assert(ps5_smu_wake_if_zero(&ops, &st, &ver) == 0);
        assert(ver == 0u && g_saw_get_version == 0 && st.poisoned == 0);

        /* Case 2: RESP == 0 initially, GET_VERSION wakes it -> returns 0, ver == 0x004a1400, WGP enable works */
        memset(&st, 0, sizeof(st));
        st.poisoned = 1;
        g_mock_resp = 0u; g_mock_wake_answers = 1; g_saw_get_version = 0; g_last_msg = 0;
        g_mock_wgp_val = PS5PRO_ACTIVE_WGP_COUNT;
        assert(ps5_smu_wake_if_zero(&ops, &st, &ver) == 0);
        assert(ver == 0x004a1400u && g_saw_get_version == 1 && st.poisoned == 0);
        assert(ps5_smu_viola_enable_wgps(&ops, &st, &before, &after) == 0);
        assert(before == PS5PRO_ACTIVE_WGP_COUNT && after == PS5PRO_ACTIVE_WGP_COUNT);

        /* Case 3: RESP == 0 stays 0 even after GET_VERSION (wedged MP1) -> returns -4, st.poisoned == 1 */
        memset(&st, 0, sizeof(st));
        g_mock_resp = 0u; g_mock_wake_answers = 0; g_saw_get_version = 0; g_last_msg = 0;
        assert(ps5_smu_wake_if_zero(&ops, &st, &ver) == -4);
        assert(ver == 0u && g_saw_get_version == 1 && st.poisoned == 1);

        /* Case 4: blocked -> returns -7 without touching RESP/MSG */
        ps5_smu_set_blocked(1);
        g_saw_get_version = 0; g_last_msg = 0; ver = 123u;
        assert(ps5_smu_wake_if_zero(&ops, &st, &ver) == -7);
        assert(ver == 0u && g_saw_get_version == 0 && g_last_msg == 0);
        ps5_smu_set_blocked(0);
    }
    printf("viola wake_if_zero: all ok\n");
    return 0;
}
