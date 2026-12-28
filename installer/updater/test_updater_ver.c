/* SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
 * test_updater_ver.c - Host Linux unit tests for PSWUpdater.c's exact parse_ver / ver_cmp logic
 * across the complete v1.2.2 .. v1.5 upgrade matrix.
 * Build & run: gcc -O2 -Wall -Wextra -Werror test_updater_ver.c -o /tmp/test_updater_ver && /tmp/test_updater_ver
 */
#include <stdio.h>
#include <wchar.h>
#include <wctype.h>

static int g_pass = 0;
#define CHECK(cond) do { \
    if (!(cond)) { \
        fprintf(stderr, "FAIL [%s:%d]: %s\n", __FILE__, __LINE__, #cond); \
        return 1; \
    } \
    g_pass++; \
} while (0)

/* Extracted verbatim semantics from PSWUpdater.c */
static int parse_ver(const wchar_t *s, long n[4], const wchar_t **pre)
{
    int i = 0;
    n[0] = n[1] = n[2] = n[3] = 0; *pre = NULL;
    while (*s == L' ') s++;
    if (*s == L'v' || *s == L'V') s++;
    if (*s < L'0' || *s > L'9') return 0;
    for (;;) {
        long v = 0;
        if (*s < L'0' || *s > L'9') return 0;
        while (*s >= L'0' && *s <= L'9') v = v * 10 + (*s++ - L'0');
        if (i < 4) n[i++] = v;
        if (*s == L'.') { s++; continue; }
        break;
    }
    if (i == 3 && n[0] == 1 && n[1] == 3 && n[2] == 31) { n[2] = 3; n[3] = 1; }
    if (i == 3 && n[0] == 1 && n[1] == 4 && n[2] >= 11 && n[2] <= 19) { long h = n[2] - 10; n[2] = 1; n[3] = h; }
    if (i == 3 && n[0] == 1 && n[1] == 4 && n[2] >= 21 && n[2] <= 29) { long h = n[2] - 20; n[2] = 2; n[3] = h; }
    if (*s == L'-' && s[1]) { *pre = s + 1; return 1; }
    while (*s == L' ') s++;
    return *s == 0;
}

static int nat_wcscmp(const wchar_t *a, const wchar_t *b)
{
    while (*a || *b) {
        if (*a >= L'0' && *a <= L'9' && *b >= L'0' && *b <= L'9') {
            unsigned long long va = 0, vb = 0;
            while (*a >= L'0' && *a <= L'9') { va = va * 10 + (unsigned long long)(*a - L'0'); a++; }
            while (*b >= L'0' && *b <= L'9') { vb = vb * 10 + (unsigned long long)(*b - L'0'); b++; }
            if (va != vb) return va < vb ? -1 : 1;
        } else {
            wint_t ca = towlower((wint_t)*a), cb = towlower((wint_t)*b);
            if (ca != cb) return ca < cb ? -1 : 1;
            a++; b++;
        }
    }
    return 0;
}

static int is_pre1_rev(const wchar_t *p)
{
    if (!p || wcsncasecmp(p, L"PRE1-rev", 8) != 0) return 0;
    p += 8;
    if (*p < L'0' || *p > L'9') return 0;
    while (*p) {
        if (*p < L'0' || *p > L'9') return 0;
        p++;
    }
    return 1;
}

static int ver_cmp(const wchar_t *a, const wchar_t *b)
{
    long x[4], y[4]; const wchar_t *pa, *pb;
    if (!parse_ver(a, x, &pa) || !parse_ver(b, y, &pb)) return 2;
    for (int i = 0; i < 4; i++) if (x[i] != y[i]) return x[i] < y[i] ? -1 : 1;
    if (!pa && !pb) return 0;
    if (pa && pb && x[0] == 1 && x[1] == 4 && x[2] == 0 && x[3] == 0) {
        if (wcscasecmp(pa, L"PRE1") == 0 && is_pre1_rev(pb)) return 1;
        if (wcscasecmp(pb, L"PRE1") == 0 && is_pre1_rev(pa)) return -1;
    }
    if (!pa) return 1;
    if (!pb) return -1;
    return nat_wcscmp(pa, pb);
}

int main(void)
{
    const wchar_t *blocked[] = { L"v1.0.5", L"v1.2.2", L"v1.3-beta" };
    const wchar_t *ladder[] = {
        L"v1.3", L"v1.3.1", L"v1.3.2", L"v1.3.3", L"v1.3.31",
        L"v1.3.4-beta-r1", L"v1.3.4-beta-r9", L"v1.3.4-beta-r10", L"v1.3.4-beta-r11",
        L"v1.4-beta-r1", L"v1.4-beta-r8",
        L"v1.4-PRE1-rev1", L"v1.4-PRE1", L"v1.4-PRE1.1", L"v1.4-PRE1.5",
        L"v1.4-PRE2", L"v1.4-PRE3", L"v1.4-PRE3.1", L"v1.4-PRE4",
        L"v1.4"
    };
    const wchar_t *newer[] = { L"v1.4.1", L"v1.5" };
    const size_t n_blocked = sizeof(blocked) / sizeof(blocked[0]);
    const size_t n_ladder  = sizeof(ladder) / sizeof(ladder[0]);
    const size_t n_newer   = sizeof(newer) / sizeof(newer[0]);

    for (size_t i = 0; i < n_blocked; i++) {
        CHECK(ver_cmp(blocked[i], L"v1.3") == -1);
    }
    for (size_t i = 0; i + 1 < n_ladder; i++) {
        CHECK(ver_cmp(ladder[i], ladder[i + 1]) == -1);
        CHECK(ver_cmp(ladder[i + 1], ladder[i]) == 1);
        CHECK(ver_cmp(ladder[i], L"v1.3") >= 0);
        CHECK(ver_cmp(ladder[i], L"v1.4") <= 0);
    }
    CHECK(ver_cmp(L"v1.4", L"v1.4") == 0);
    for (size_t i = 0; i < n_newer; i++) {
        CHECK(ver_cmp(L"v1.4", newer[i]) == -1); /* downgrade blocked */
    }

    /* old_dash bypass check: pre-PRE1 Dashboards bypass directly to elevated PSWUpdate.ps1 */
    CHECK(ver_cmp(L"v1.3", L"v1.4-PRE1") == -1);
    CHECK(ver_cmp(L"v1.3.31", L"v1.4-PRE1") == -1);
    CHECK(ver_cmp(L"v1.3.4-beta-r11", L"v1.4-PRE1") == -1);
    CHECK(ver_cmp(L"v1.4-beta-r8", L"v1.4-PRE1") == -1);
    CHECK(ver_cmp(L"v1.4-PRE1-rev1", L"v1.4-PRE1") == -1);
    CHECK(ver_cmp(L"v1.4-PRE1", L"v1.4-PRE1") == 0);
    CHECK(ver_cmp(L"v1.4-PRE3.1", L"v1.4-PRE1") == 1);
    CHECK(ver_cmp(L"v1.4", L"v1.4-PRE1") == 1);

    /* Historical 1.4.1x hotfix ordering (v1.4 < v1.4.1 < v1.4.11 .. v1.4.16 < v1.4.2 < v1.4.3 < v1.5) */
    {
        const wchar_t *h14[] = { L"v1.4", L"v1.4.1", L"v1.4.11", L"v1.4.12", L"v1.4.13", L"v1.4.14", L"v1.4.15", L"v1.4.16", L"v1.4.2", L"v1.4.21", L"v1.4.22", L"v1.4.23", L"v1.4.3", L"v1.4.3.1", L"v1.4.3.2", L"v1.4.4-beta.1", L"v1.4.4-beta.2", L"v1.4.4-beta.10", L"v1.4.4", L"v1.5" };
        const size_t n_h14 = sizeof(h14) / sizeof(h14[0]);
        for (size_t i = 0; i + 1 < n_h14; i++) {
            CHECK(ver_cmp(h14[i], h14[i + 1]) == -1);
            CHECK(ver_cmp(h14[i + 1], h14[i]) == 1);
        }
    }

    /* Invalid strings */
    CHECK(ver_cmp(L"unknown", L"v1.3") == 2);
    CHECK(ver_cmp(L"v1.4", L"pre-1.0.3 (untracked)") == 2);

    printf("test_updater_ver: %d/%d checks passed\n", g_pass, g_pass);
    return 0;
}
