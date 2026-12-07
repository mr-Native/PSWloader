/* SPDX-License-Identifier: GPL-2.0-only
 * Host unit tests for MP1 core P-state messages 0x0B / 0x0C in smu-mbox.c.
 */
#include <stdio.h>
#include <string.h>
#include "smu-mbox.h"

static int fails = 0;
#define CHECK(c) do { if (!(c)) { fprintf(stderr, "FAIL %s:%d: %s\n", __FILE__, __LINE__, #c); fails++; } } while (0)

struct mock_smu {
    uint32_t msg, arg, arg2, resp;
    uint32_t core_pstate[8];
    uint32_t sends;
};

static int m_rd(void *ctx, uint32_t addr, uint32_t *val)
{
    struct mock_smu *m = (struct mock_smu *)ctx;
    if (addr == PS5_SMU_RESP) *val = m->resp;
    else if (addr == PS5_SMU_ARG) *val = m->arg;
    else *val = 0;
    return 0;
}

static int m_wr(void *ctx, uint32_t addr, uint32_t val)
{
    struct mock_smu *m = (struct mock_smu *)ctx;
    if (addr == PS5_SMU_RESP) m->resp = val;
    else if (addr == PS5_SMU_ARG) m->arg = val;
    else if (addr == PS5_SMU_ARG2) m->arg2 = val;
    else if (addr == PS5_SMU_MSG) {
        m->msg = val;
        m->sends++;
        if (val == PS5_SMU_MSG_REQUEST_CORE_PSTATE) {
            uint8_t mask = (uint8_t)(m->arg & 0xffu);
            uint8_t ps = (uint8_t)((m->arg >> 16) & 0xfu);
            for (int c = 0; c < 8; c++)
                if (mask & (1u << c)) m->core_pstate[c] = ps;
            m->resp = 1u;
        } else if (val == PS5_SMU_MSG_QUERY_CORE_PSTATE) {
            m->arg = m->core_pstate[m->arg & 7u];
            m->resp = 1u;
        } else {
            m->resp = 0xFEu;
        }
    }
    return 0;
}

static void m_stall(void *ctx, uint32_t us) { (void)ctx; (void)us; }

int main(void)
{
    struct mock_smu m;
    struct ps5_smn_ops ops = { &m, m_rd, m_wr, m_stall };
    struct ps5_smu_state st;
    uint32_t resp = 0, val = 0;

    memset(&m, 0, sizeof(m));
    memset(&st, 0, sizeof(st));
    m.resp = 1u;

    /* 1. Validation boundary checks */
    CHECK(!ps5_smu_allowed(PS5_SMU_MSG_REQUEST_CORE_PSTATE, 0x00000000u));       /* empty mask */
    CHECK(!ps5_smu_allowed(PS5_SMU_MSG_REQUEST_CORE_PSTATE, 0x00080001u));       /* pstate 8 invalid */
    CHECK(!ps5_smu_allowed(PS5_SMU_MSG_REQUEST_CORE_PSTATE, 0x00000101u));       /* reserved bits 15:8 */
    CHECK(!ps5_smu_allowed(PS5_SMU_MSG_REQUEST_CORE_PSTATE, 0x00100001u));       /* reserved bits 31:20 */
    CHECK(ps5_smu_allowed(PS5_SMU_MSG_REQUEST_CORE_PSTATE, 0x000700FFu));        /* all cores P7 */
    CHECK(ps5_smu_allowed(PS5_SMU_MSG_QUERY_CORE_PSTATE, 0u));
    CHECK(ps5_smu_allowed(PS5_SMU_MSG_QUERY_CORE_PSTATE, 7u));
    CHECK(!ps5_smu_allowed(PS5_SMU_MSG_QUERY_CORE_PSTATE, 8u));

    /* 2. Per-core request + query readback */
    CHECK(ps5_smu_request_core_pstate(&ops, &st, 0x01u, 7u, &resp) == 0 && resp == 1u);
    CHECK(ps5_smu_request_core_pstate(&ops, &st, 0x08u, 3u, &resp) == 0 && resp == 1u);
    CHECK(ps5_smu_query_core_pstate(&ops, &st, 0u, &resp, &val) == 0 && val == 7u);
    CHECK(ps5_smu_query_core_pstate(&ops, &st, 3u, &resp, &val) == 0 && val == 3u);
    CHECK(ps5_smu_query_core_pstate(&ops, &st, 1u, &resp, &val) == 0 && val == 0u);

    /* 3. All-cores P0 reset before boost */
    CHECK(ps5_smu_request_core_pstate(&ops, &st, 0xFFu, 0u, &resp) == 0);
    for (uint8_t c = 0; c < 8u; c++) {
        CHECK(ps5_smu_query_core_pstate(&ops, &st, c, &resp, &val) == 0 && val == 0u);
    }

    /* 4. Invalid helper calls never touch SMU */
    uint32_t before = m.sends;
    CHECK(ps5_smu_request_core_pstate(&ops, &st, 0u, 0u, &resp) == -1);
    CHECK(ps5_smu_request_core_pstate(&ops, &st, 1u, 8u, &resp) == -1);
    CHECK(ps5_smu_query_core_pstate(&ops, &st, 8u, &resp, &val) == -1);
    CHECK(m.sends == before);

    /* 5. Blocked SMU returns -7 */
    ps5_smu_set_blocked(1);
    CHECK(ps5_smu_request_core_pstate(&ops, &st, 0xFFu, 0u, &resp) == -7);
    ps5_smu_set_blocked(0);

    if (fails) { fprintf(stderr, "smu_mbox_cpupstate: %d FAIL\n", fails); return 1; }
    printf("smu_mbox_cpupstate: ALL PASS\n");
    return 0;
}
