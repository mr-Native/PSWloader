/* SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
 * pswsvc_logic.h - Platform-independent pure C decision logic for pswsvc.
 * Compiles cleanly under both MinGW-w64 (Windows Unicode) and Linux host gcc (for unit tests).
 */
#ifndef PSWSVC_LOGIC_H
#define PSWSVC_LOGIC_H

#include <wchar.h>
#include <wctype.h>

static inline int psw_wcscasecmp_prefix(const wchar_t *s, const wchar_t *prefix, size_t n)
{
    if (!s || !prefix) return -1;
    for (size_t i = 0; i < n; i++) {
        wint_t a = towlower((wint_t)s[i]);
        wint_t b = towlower((wint_t)prefix[i]);
        if (a != b) return (int)a - (int)b;
        if (a == 0) return 0;
    }
    return 0;
}

static inline int psw_wcscasecmp_full(const wchar_t *a, const wchar_t *b)
{
    if (!a || !b) return (a == b) ? 0 : (a ? 1 : -1);
    while (*a && *b) {
        wint_t ca = towlower((wint_t)*a++);
        wint_t cb = towlower((wint_t)*b++);
        if (ca != cb) return (int)ca - (int)cb;
    }
    return (int)towlower((wint_t)*a) - (int)towlower((wint_t)*b);
}

static inline int psw_wcs_has_ci(const wchar_t *haystack, const wchar_t *needle)
{
    if (!haystack || !needle || !needle[0]) return 0;
    size_t nlen = wcslen(needle);
    for (const wchar_t *p = haystack; *p; p++) {
        if (psw_wcscasecmp_prefix(p, needle, nlen) == 0) return 1;
    }
    return 0;
}

/* Returns 1 if a disk device instance ID already runs under USBSTOR\ (BOT / pswbot.sys). */
static inline int psw_is_usbstor_id_w(const wchar_t *id)
{
    if (!id || !id[0]) return 0;
    return (psw_wcscasecmp_prefix(id, L"USBSTOR\\", 8) == 0) ? 1 : 0;
}

/* Empty card-reader slots are not stuck USB SSD bridges. */
static inline int psw_is_card_reader_w(const wchar_t *id)
{
    if (!id || !id[0]) return 0;
    return (psw_wcs_has_ci(id, L"SD/MMC") ||
            psw_wcs_has_ci(id, L"MICRO_SD") ||
            psw_wcs_has_ci(id, L"_SD&") ||
            psw_wcs_has_ci(id, L"CARD") ||
            psw_wcs_has_ci(id, L"READER") ||
            psw_wcs_has_ci(id, L"_CF&") ||
            psw_wcs_has_ci(id, L"MMC")) ? 1 : 0;
}

/* Never cycle the install stick's root-hub port or its USB 2/3 companion port. */
static inline int psw_is_port_excluded(const wchar_t *hub_id, unsigned long port, unsigned long nports,
                                       const wchar_t *stick_hub, unsigned long stick_port)
{
    if (!hub_id || !stick_hub || !stick_hub[0] || !stick_port) return 0;
    if (psw_wcscasecmp_full(hub_id, stick_hub) != 0) return 0;
    if (port == stick_port) return 1;
    if (nports == 4) {
        unsigned long comp = ((stick_port - 1u) ^ 2u) + 1u;
        if (port == comp) return 1;
    } else if (nports == 3) {
        if ((stick_port == 2u && port == 3u) || (stick_port == 3u && port == 2u)) return 1;
    }
    return 0;
}

/* Returns 1 only when usbwatch is allowed to port-cycle a newly appeared USB disk:
 * - MUST NOT be already on USBSTOR\
 * - MUST have just switched from native UASPStor -> USBSTOR
 * - MUST NOT run while Windows Setup is active (copying, launched flag, or SetupHost/SetupPrep alive). */
static inline int psw_usbwatch_should_cycle(int is_usbstor, int setup_copying, int setup_launched,
                                            int setup_proc_running, int uas_switched)
{
    if (is_usbstor) return 0;
    if (setup_copying || setup_launched || setup_proc_running) return 0;
    return uas_switched ? 1 : 0;
}

/* Canonical Microsoft Custom Kernel Signers (CKS) eligibility check:
 * Requires Windows 11 24H2/25H2 April 2026+ (KB5083631, 26100.8300+ / 26200.8300+) or 26H2+ (26300+),
 * and excludes Windows 11 Home (Core*). */
static inline int psw_is_cks_eligible_build(unsigned short build, unsigned short ubr, const wchar_t *edition_id)
{
    if (build < 26100u) return 0;
    if (build < 26300u && ubr < 8300u) return 0;
    if (!edition_id || !edition_id[0]) return -1;
    if (psw_wcscasecmp_prefix(edition_id, L"Core", 4) == 0) return 0;
    return 1;
}

/* Canonical Windows 11 edition filter for install.wim/install.esd.
 * Returns 1 if supported, 0 if unsupported (Home/Core, N editions, Windows 10 < 22000). */
static inline int psw_is_supported_win11_edition_w(const wchar_t *ed, const wchar_t *fl,
                                                   const wchar_t *name, const wchar_t *desc,
                                                   unsigned long build)
{
    const wchar_t *e = ed ? ed : L"";
    const wchar_t *f = fl ? fl : L"";
    const wchar_t *n = name ? name : L"";
    const wchar_t *d = desc ? desc : L"";

    if (build > 0 && build < 22000ul) return 0;
    if (psw_wcscasecmp_prefix(e, L"Core", 4) == 0 ||
        psw_wcscasecmp_prefix(f, L"Core", 4) == 0) return 0;
    if (psw_wcscasecmp_full(e, L"ProfessionalN") == 0 ||
        psw_wcscasecmp_full(e, L"EnterpriseN") == 0 ||
        psw_wcscasecmp_full(e, L"EducationN") == 0 ||
        psw_wcscasecmp_full(e, L"IoTEnterpriseN") == 0 ||
        psw_wcscasecmp_full(e, L"ProfessionalEducationN") == 0 ||
        psw_wcscasecmp_full(e, L"ProfessionalWorkstationN") == 0 ||
        psw_wcscasecmp_full(f, L"ProfessionalN") == 0 ||
        psw_wcscasecmp_full(f, L"EnterpriseN") == 0 ||
        psw_wcscasecmp_full(f, L"EducationN") == 0 ||
        psw_wcscasecmp_full(f, L"ProfessionalEducationN") == 0 ||
        psw_wcscasecmp_full(f, L"ProfessionalWorkstationN") == 0) return 0;
    if (psw_wcs_has_ci(n, L"Windows 10") || psw_wcs_has_ci(d, L"Windows 10")) return 0;
    if (psw_wcs_has_ci(n, L"Home") || psw_wcs_has_ci(d, L"Home")) return 0;
    if (e[0] == 0 && (psw_wcs_has_ci(n, L"Pro N") || psw_wcs_has_ci(n, L"Enterprise N") || psw_wcs_has_ci(n, L"Education N")))
        return 0;
    if (psw_wcscasecmp_full(e, L"Professional") == 0 ||
        psw_wcscasecmp_full(e, L"ProfessionalWorkstation") == 0 ||
        psw_wcscasecmp_full(e, L"ProfessionalEducation") == 0 ||
        psw_wcscasecmp_full(e, L"Enterprise") == 0 ||
        psw_wcscasecmp_full(e, L"EnterpriseS") == 0 ||
        psw_wcscasecmp_full(e, L"IoTEnterprise") == 0 ||
        psw_wcscasecmp_full(e, L"IoTEnterpriseS") == 0 ||
        psw_wcscasecmp_full(e, L"IoTEnterpriseSEval") == 0 ||
        psw_wcscasecmp_full(e, L"Education") == 0 ||
        psw_wcscasecmp_full(f, L"IoTEnterpriseS") == 0 ||
        psw_wcscasecmp_full(f, L"EnterpriseS") == 0) return 1;
    if (e[0] == 0 && (psw_wcs_has_ci(n, L"Pro") || psw_wcs_has_ci(n, L"Enterprise") ||
                      psw_wcs_has_ci(n, L"Education") || psw_wcs_has_ci(n, L"LTSC"))) return 1;
    return 1;
}

/* What nvmewatch writes into a freshly copied Windows. The USB boot settings do not depend on the M.2 drivers: a stick
 * without them (or a console whose M.2 never came up) still has to produce a bootable USB target. */
#define PSW_OFFLINE_M2_FILTERS 1u
#define PSW_OFFLINE_USB_BOOT   2u
static inline unsigned int psw_offline_plan(int have_m2_drivers, int target_is_nvme)
{
    return (have_m2_drivers ? PSW_OFFLINE_M2_FILTERS : 0u) | (target_is_nvme ? 0u : PSW_OFFLINE_USB_BOOT);
}

/* Reformat-safe nvmewatch state machine (v2.6.1). */
typedef struct {
    unsigned int done_mask;
    unsigned int preexisting_mask;
    unsigned int first_seen[26];
} PSW_NVMEWATCH_STATE;

typedef enum {
    PSW_NW_ACT_NONE = 0,
    PSW_NW_ACT_CLEARED = 1,
    PSW_NW_ACT_SKIP_PREEXISTING_LOG = 2,
    PSW_NW_ACT_SKIP_PREEXISTING_QUIET = 3,
    PSW_NW_ACT_WAIT_SETTLE = 4,
    PSW_NW_ACT_INJECT = 5,
    PSW_NW_ACT_FRESH_AFTER_PREEXISTING_WAIT = 6,
    PSW_NW_ACT_FRESH_AFTER_PREEXISTING_INJECT = 7
} PSW_NW_ACTION;

static inline PSW_NW_ACTION psw_nvmewatch_decide(PSW_NVMEWATCH_STATE *st, int drive_idx,
                                                 int has_both, int state_completed,
                                                 int force_flush, unsigned int now_ms)
{
    if (!st || drive_idx < 0 || drive_idx >= 26) return PSW_NW_ACT_NONE;
    unsigned int bit = 1u << (unsigned int)drive_idx;

    if (!has_both) {
        if ((st->preexisting_mask & bit) || (st->done_mask & bit)) {
            st->preexisting_mask &= ~bit;
            st->done_mask &= ~bit;
            st->first_seen[drive_idx] = 0;
            return PSW_NW_ACT_CLEARED;
        }
        st->first_seen[drive_idx] = 0;
        return PSW_NW_ACT_NONE;
    }
    if (st->done_mask & bit) return PSW_NW_ACT_NONE;

    if (state_completed) {
        st->first_seen[drive_idx] = 0;
        if (!(st->preexisting_mask & bit)) {
            st->preexisting_mask |= bit;
            return PSW_NW_ACT_SKIP_PREEXISTING_LOG;
        }
        return PSW_NW_ACT_SKIP_PREEXISTING_QUIET;
    }

    int was_preexisting = (st->preexisting_mask & bit) ? 1 : 0;
    if (was_preexisting) st->preexisting_mask &= ~bit;

    if (!force_flush) {
        unsigned int ts = now_ms | 1u;
        if (st->first_seen[drive_idx] == 0) {
            st->first_seen[drive_idx] = ts;
            return was_preexisting ? PSW_NW_ACT_FRESH_AFTER_PREEXISTING_WAIT : PSW_NW_ACT_WAIT_SETTLE;
        }
        if ((unsigned int)(ts - st->first_seen[drive_idx]) < 3000u) {
            return was_preexisting ? PSW_NW_ACT_FRESH_AFTER_PREEXISTING_WAIT : PSW_NW_ACT_WAIT_SETTLE;
        }
    }
    return was_preexisting ? PSW_NW_ACT_FRESH_AFTER_PREEXISTING_INJECT : PSW_NW_ACT_INJECT;
}

#endif /* PSWSVC_LOGIC_H */
