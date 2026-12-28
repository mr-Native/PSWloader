/* SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
 * test_pswsvc.c - Host Linux unit tests for pswsvc_logic.h
 * Build & run: gcc -O2 -Wall -Wextra -Werror -I. test_pswsvc.c -o /tmp/test_pswsvc && /tmp/test_pswsvc
 */
#include <assert.h>
#include <stdio.h>
#include <string.h>
#include "pswsvc_logic.h"

static int g_pass = 0;
#define CHECK(cond) do { \
    if (!(cond)) { \
        fprintf(stderr, "FAIL [%s:%d]: %s\n", __FILE__, __LINE__, #cond); \
        return 1; \
    } \
    g_pass++; \
} while (0)

int main(void)
{
    /* 1. USBSTOR detection */
    CHECK(psw_is_usbstor_id_w(L"USBSTOR\\DISK&VEN_REALTEK&PROD_RTL9210B-CG&REV_1.00\\012345679039&0") == 1);
    CHECK(psw_is_usbstor_id_w(L"usbstor\\disk&ven_sandisk\\1234") == 1);
    CHECK(psw_is_usbstor_id_w(L"SCSI\\DISK&VEN_NVME\\4&1234") == 0);
    CHECK(psw_is_usbstor_id_w(L"USB\\VID_0BDA&PID_9210\\MSFT30012345679039") == 0);
    CHECK(psw_is_usbstor_id_w(L"") == 0);
    CHECK(psw_is_usbstor_id_w(NULL) == 0);

    /* 2. Card reader classifier */
    CHECK(psw_is_card_reader_w(L"USBSTOR\\DISK&VEN_GENERIC&PROD_SD/MMC&REV_1.00") == 1);
    CHECK(psw_is_card_reader_w(L"USB\\VID_05E3&PID_0749\\CARD_READER") == 1);
    CHECK(psw_is_card_reader_w(L"USBSTOR\\DISK&VEN_REALTEK&PROD_MICRO_SD") == 1);
    CHECK(psw_is_card_reader_w(L"USBSTOR\\DISK&VEN_REALTEK&PROD_RTL9210B-CG") == 0);
    CHECK(psw_is_card_reader_w(L"SCSI\\DISK&VEN_SAMSUNG&PROD_990_PRO") == 0);

    /* 3. Root-hub port exclusion (4-port XOR-2 and 3-port 2<->3 companion ports) */
    CHECK(psw_is_port_excluded(L"USB\\ROOT_HUB30\\5&870D6DC&0&0", 1, 4, L"USB\\ROOT_HUB30\\5&870D6DC&0&0", 1) == 1);
    CHECK(psw_is_port_excluded(L"USB\\ROOT_HUB30\\5&870D6DC&0&0", 3, 4, L"USB\\ROOT_HUB30\\5&870D6DC&0&0", 1) == 1);
    CHECK(psw_is_port_excluded(L"USB\\ROOT_HUB30\\5&870D6DC&0&0", 2, 4, L"USB\\ROOT_HUB30\\5&870D6DC&0&0", 1) == 0);
    CHECK(psw_is_port_excluded(L"USB\\ROOT_HUB30\\5&870D6DC&0&0", 4, 4, L"USB\\ROOT_HUB30\\5&870D6DC&0&0", 2) == 1);
    CHECK(psw_is_port_excluded(L"USB\\ROOT_HUB30\\5&870D6DC&0&0", 3, 3, L"USB\\ROOT_HUB30\\5&870D6DC&0&0", 2) == 1);
    CHECK(psw_is_port_excluded(L"USB\\ROOT_HUB30\\5&870D6DC&0&0", 1, 3, L"USB\\ROOT_HUB30\\5&870D6DC&0&0", 2) == 0);
    CHECK(psw_is_port_excluded(L"USB\\ROOT_HUB30\\OTHER", 1, 4, L"USB\\ROOT_HUB30\\5&870D6DC&0&0", 1) == 0);
    CHECK(psw_is_port_excluded(L"USB\\ROOT_HUB30\\5&870D6DC&0&0", 1, 4, L"", 0) == 0);

    /* 4. usbwatch safety guard (never yank disk during Setup or when already on USBSTOR\) */
    CHECK(psw_usbwatch_should_cycle(0, 0, 0, 0, 1) == 1);
    CHECK(psw_usbwatch_should_cycle(0, 0, 0, 0, 0) == 0);
    CHECK(psw_usbwatch_should_cycle(1, 0, 0, 0, 1) == 0);
    CHECK(psw_usbwatch_should_cycle(0, 1, 0, 0, 1) == 0);
    CHECK(psw_usbwatch_should_cycle(0, 0, 1, 0, 1) == 0);
    CHECK(psw_usbwatch_should_cycle(0, 0, 0, 1, 1) == 0);
    CHECK(psw_usbwatch_should_cycle(1, 1, 1, 1, 1) == 0);

    /* 5. CKS build/UBR/edition eligibility matrix */
    CHECK(psw_is_cks_eligible_build(26100, 8328, L"Professional") == 1);
    CHECK(psw_is_cks_eligible_build(26200, 8300, L"Enterprise") == 1);
    CHECK(psw_is_cks_eligible_build(26300, 1000, L"IoTEnterpriseS") == 1);
    CHECK(psw_is_cks_eligible_build(26100, 8246, L"Professional") == 0);
    CHECK(psw_is_cks_eligible_build(26100, 8037, L"Professional") == 0);
    CHECK(psw_is_cks_eligible_build(22631, 9999, L"Professional") == 0);
    CHECK(psw_is_cks_eligible_build(26100, 8328, L"Core") == 0);
    CHECK(psw_is_cks_eligible_build(26200, 9000, L"CoreSingleLanguage") == 0);
    CHECK(psw_is_cks_eligible_build(26200, 8328, L"") == -1);
    CHECK(psw_is_cks_eligible_build(26200, 8328, NULL) == -1);

    /* 6. WIM edition filtering */
    CHECK(psw_is_supported_win11_edition_w(L"Professional", L"Professional", L"Windows 11 Pro", L"", 26100) == 1);
    CHECK(psw_is_supported_win11_edition_w(L"Enterprise", L"", L"Windows 11 Enterprise", L"", 26200) == 1);
    CHECK(psw_is_supported_win11_edition_w(L"IoTEnterpriseS", L"", L"Windows 11 IoT Enterprise LTSC", L"", 26100) == 1);
    CHECK(psw_is_supported_win11_edition_w(L"ProfessionalWorkstation", L"", L"Windows 11 Pro for Workstations", L"", 26100) == 1);
    CHECK(psw_is_supported_win11_edition_w(L"EnterpriseS", L"", L"Windows 11 Enterprise LTSC", L"", 26100) == 1);
    CHECK(psw_is_supported_win11_edition_w(L"Education", L"", L"Windows 11 Education", L"", 26100) == 1);
    CHECK(psw_is_supported_win11_edition_w(L"Core", L"Core", L"Windows 11 Home", L"", 26100) == 0);
    CHECK(psw_is_supported_win11_edition_w(L"CoreSingleLanguage", L"", L"Windows 11 Home Single Language", L"", 26100) == 0);
    CHECK(psw_is_supported_win11_edition_w(L"ProfessionalN", L"", L"Windows 11 Pro N", L"", 26100) == 0);
    CHECK(psw_is_supported_win11_edition_w(L"EnterpriseN", L"", L"Windows 11 Enterprise N", L"", 26100) == 0);
    CHECK(psw_is_supported_win11_edition_w(L"ProfessionalEducationN", L"", L"Windows 11 Pro Education N", L"", 26300) == 0);
    CHECK(psw_is_supported_win11_edition_w(L"ProfessionalWorkstationN", L"", L"Windows 11 Pro N for Workstations", L"", 26300) == 0);
    CHECK(psw_is_supported_win11_edition_w(L"Professional", L"", L"Windows 10 Pro", L"", 19045) == 0);
    CHECK(psw_is_supported_win11_edition_w(L"Professional", L"", L"Windows 10 Pro", L"", 0) == 0);
    CHECK(psw_is_supported_win11_edition_w(L"", L"", L"Windows 11 Pro N", L"", 26100) == 0);

    /* 7. nvmewatch v2.6.1 reformat-safe state machine */
    PSW_NVMEWATCH_STATE st;
    memset(&st, 0, sizeof st);
    int D = 'D' - 'A';

    /* Pre-existing Windows on D: -> skip once with log, then quiet, WITHOUT latching done_mask */
    CHECK(psw_nvmewatch_decide(&st, D, 1, 1, 0, 1000) == PSW_NW_ACT_SKIP_PREEXISTING_LOG);
    CHECK(psw_nvmewatch_decide(&st, D, 1, 1, 0, 2000) == PSW_NW_ACT_SKIP_PREEXISTING_QUIET);
    CHECK((st.done_mask & (1u << D)) == 0u);
    CHECK((st.preexisting_mask & (1u << D)) != 0u);

    /* User formats D: -> volume cleared, masks reset */
    CHECK(psw_nvmewatch_decide(&st, D, 0, 0, 0, 3000) == PSW_NW_ACT_CLEARED);
    CHECK(st.preexisting_mask == 0u);
    CHECK(st.done_mask == 0u);

    /* Fresh install appears on D: -> wait 3s settle, then inject */
    CHECK(psw_nvmewatch_decide(&st, D, 1, 0, 0, 10000) == PSW_NW_ACT_WAIT_SETTLE);
    CHECK(psw_nvmewatch_decide(&st, D, 1, 0, 0, 12500) == PSW_NW_ACT_WAIT_SETTLE);
    CHECK(psw_nvmewatch_decide(&st, D, 1, 0, 0, 13001) == PSW_NW_ACT_INJECT);

    /* Mark D: injected -> stays quiet until formatted again */
    st.done_mask |= (1u << D);
    CHECK(psw_nvmewatch_decide(&st, D, 1, 0, 0, 20000) == PSW_NW_ACT_NONE);

    /* Edge case: D: transitions directly from preexisting completed -> fresh without seeing empty volume */
    memset(&st, 0, sizeof st);
    CHECK(psw_nvmewatch_decide(&st, D, 1, 1, 0, 1000) == PSW_NW_ACT_SKIP_PREEXISTING_LOG);
    CHECK(psw_nvmewatch_decide(&st, D, 1, 0, 0, 5000) == PSW_NW_ACT_FRESH_AFTER_PREEXISTING_WAIT);
    CHECK(psw_nvmewatch_decide(&st, D, 1, 0, 1, 5100) == PSW_NW_ACT_INJECT); /* force_flush bypasses 3s wait */

    /* Edge case: force_flush directly from preexisting -> fresh */
    memset(&st, 0, sizeof st);
    CHECK(psw_nvmewatch_decide(&st, D, 1, 1, 0, 1000) == PSW_NW_ACT_SKIP_PREEXISTING_LOG);
    CHECK(psw_nvmewatch_decide(&st, D, 1, 0, 1, 2000) == PSW_NW_ACT_FRESH_AFTER_PREEXISTING_INJECT);

    /* 8. offline plan: USB boot settings never depend on the M.2 drivers */
    CHECK(psw_offline_plan(1, 0) == (PSW_OFFLINE_M2_FILTERS | PSW_OFFLINE_USB_BOOT));
    CHECK(psw_offline_plan(0, 0) == PSW_OFFLINE_USB_BOOT);
    CHECK(psw_offline_plan(1, 1) == PSW_OFFLINE_M2_FILTERS);
    CHECK(psw_offline_plan(0, 1) == 0u);

    printf("test_pswsvc: %d/%d checks passed\n", g_pass, g_pass);
    return 0;
}
