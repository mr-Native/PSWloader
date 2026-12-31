/* pswui.c v2.5 (PSWloader v1.4) - Calm, Minimal Native Win32 WinPE Dashboard
 * Simple compact bar by default (expandable on demand via Details / Alt+P),
 * quiet monochrome layout, and advanced/troubleshooting tools collapsed by default.
 *
 * Usage:
 *   pswui.exe <status file> [console title prefix] [stick_drive_letter]
 *   pswui.exe <status file> --bmp <out.bmp> [lang|overview|health|monitor|installing|tools|tools_adv|compact] [en|de|es|fr|pt|zh-CN]
 */
#ifndef UNICODE
#define UNICODE
#define _UNICODE
#endif
#include <windows.h>
#include <windowsx.h>
#include <stdio.h>
#include <wchar.h>
#include "pswui_i18n.h"
#include "pswui_data.h"
#include "pswui_cjk_font.h"

#ifndef PSW_UI_VERSION
#define PSW_UI_VERSION L"PSWloader v1.4"
#endif

#define W0 840
#define H0 540
#define SIDE_W 188
#define WC 444
#define HC 58
#define MAXL 24

/* PSWloader Corporate Design tokens (matching PSWDashboard & standalone Windows UIs) */
#define C_SHELL      RGB(0x14, 0x15, 0x18)
#define C_BG         RGB(0x1A, 0x1C, 0x20)
#define C_SIDE       RGB(0x14, 0x15, 0x18)
#define C_SIDE_CARD  RGB(0x14, 0x15, 0x18)
#define C_CARD       RGB(0x21, 0x23, 0x28)
#define C_CARD_IN    RGB(0x16, 0x18, 0x1C)
#define C_FOOT_BG    RGB(0x14, 0x15, 0x18)
#define C_SUBCARD    RGB(0x1C, 0x1E, 0x23)
#define C_EDGE       RGB(0x2B, 0x2E, 0x35)
#define C_SHELL_EDGE RGB(0x25, 0x28, 0x30)
#define C_DIV        RGB(0x28, 0x2B, 0x33)
#define C_GRID       RGB(0x23, 0x26, 0x2D)
#define C_BTN        RGB(0x27, 0x2A, 0x31)
#define C_BTN_HOV    RGB(0x30, 0x34, 0x3D)
#define C_BTN_BDR    RGB(0x34, 0x38, 0x42)
#define C_NAV_ACT    RGB(0x1F, 0x24, 0x2E)
#define C_NAV_ACT_BD RGB(0x2A, 0x30, 0x3B)
#define C_NAV_HOV    RGB(0x1B, 0x1E, 0x24)
#define C_NAV_TXT    RGB(0xB4, 0xBA, 0xC5)
#define C_NAV_GRP    RGB(0x76, 0x7D, 0x89)
#define C_TEXT       RGB(0xF2, 0xF4, 0xF7)
#define C_BODY       RGB(0xB4, 0xBA, 0xC5)
#define C_SUB        RGB(0x7E, 0x85, 0x91)
#define C_CAP        RGB(0x86, 0x8D, 0x9A)
#define C_MUTED      RGB(0x76, 0x7D, 0x89)
#define C_BLUE       RGB(0x34, 0x78, 0xD6)
#define C_BLUE_H     RGB(0x42, 0x86, 0xE4)
#define C_BLUE_LIGHT RGB(0x74, 0xAD, 0xF0)
#define C_BADGE_BG   RGB(0x1C, 0x1E, 0x23)
#define C_BADGE_BD   RGB(0x2B, 0x2E, 0x35)
#define C_SEL_BG     RGB(0x1F, 0x2D, 0x42)
#define C_GRAPH_A    RGB(0x1C, 0x27, 0x38)
#define C_PILL_RD_BG RGB(0x1F, 0x2D, 0x42)
#define C_PILL_RD_FG RGB(0x74, 0xAD, 0xF0)
#define C_PILL_WR_BG RGB(0x16, 0x21, 0x1B)
#define C_PILL_WR_FG RGB(0x4C, 0xC3, 0x7A)
#define C_OK         RGB(0x4C, 0xC3, 0x7A)
#define C_WARN       RGB(0xDF, 0xA3, 0x4A)
#define C_BAD        RGB(0xE0, 0x5D, 0x56)

typedef enum { TAB_OVERVIEW = 0, TAB_HEALTH = 1, TAB_MON = 2, TAB_TOOLS = 3, TAB_COUNT = 4 } PswTab;

static wchar_t gFile[MAX_PATH], gTitle[128], gHead[160] = L"PSWloader";
static struct { wchar_t kind; wchar_t text[200]; } gLine[MAXL];
static int gLines = 0, gDone = 0, gClose = 0, gWarn = 0, gEnded = 0;
static int gFull = 0, gRestart = 0, gLangScreen = 0, gLangRequested = 0, gLangConfirmed = 0;
static int gCompatRequired = 0, gCompatScreen = 0, gCompatConfirmed = 0, gCompatShuttingDown = 0;
static int gCompatReason = 0, gCompatBtn = 1;
static DWORD gCompatShownTick = 0;
static wchar_t gCompatDetail[96] = L"";
static int gDiagScreen = 0, gDiagConfirmed = 0, gDiagBtn = 0;
static DWORD gDiagShownTick = 0;
static int gSmoothScreen = 0, gSmoothConfirmed = 0, gSmoothBtn = 1;
static DWORD gSmoothShownTick = 0;
static int gNoTargetRequired = 0, gNoTargetScreen = 0, gNoTargetBtn = 0;
static DWORD gNoTargetShownTick = 0;
static int gInstalling = 0, gCompact = 1, gToolsAdv = 0, gScale = 96;
static int gPendingFocusSetup = 0;
static PswTab gTab = TAB_OVERVIEW;
static int gTabAutoSwitched = 0;
static DWORD gLastSize = (DWORD)-1, gPoll = 0;
static FILETIME gStartFt;
static HWND gConsole = NULL, gHwnd = NULL;
static int gHoverId = 0;

/* Interactive hit rectangles (in client pixels) */
static RECT gRcTabs[TAB_COUNT];
static RECT gRcCompactBtn, gRcStatusLink, gRcOverviewMon;
static RECT gRcLangCards[LANG_COUNT], gRcLangContinue;
static RECT gRcCompatCont, gRcCompatCancel;
static RECT gRcDiagKeep, gRcDiagOff;
static RECT gRcSmoothOn, gRcSmoothOff;
static RECT gRcNoTgtRescan, gRcNoTgtShut, gRcNoTgtCont;
static RECT gRcHealthAct;
static RECT gRcToolsVol, gRcToolsZip, gRcToolsCks, gRcToolsBot, gRcToolsDiag, gRcToolsAdv, gRcToolsLang[LANG_COUNT];
static RECT gRcMonZip, gRcExpand;
static int  gHasStatusLink = 0, gHasOverviewMon = 0;
static int  gHasHealthAct = 0, gHasMonZip = 0;
static int  gHasToolsVol = 0, gHasToolsZip = 0, gHasToolsCks = 0, gHasToolsBot = 0, gHasToolsDiag = 0, gHasToolsAdv = 0, gHasToolsLang = 0;

static int S(int v) { return MulDiv(v, gScale, 96); }

static void draw_round_rect_thick(HDC dc, RECT r, int rad, COLORREF fill_col, COLORREF border_col, int bpx)
{
    HBRUSH br = CreateSolidBrush(fill_col);
    HPEN pn = (border_col == fill_col || bpx <= 0) ? CreatePen(PS_NULL, 0, 0) : CreatePen(PS_SOLID, bpx, border_col);
    HGDIOBJ ob = SelectObject(dc, br);
    HGDIOBJ op = SelectObject(dc, pn);
    RoundRect(dc, r.left, r.top, r.right, r.bottom, S(rad), S(rad));
    SelectObject(dc, op); SelectObject(dc, ob);
    DeleteObject(pn); DeleteObject(br);
}

static void draw_round_rect(HDC dc, RECT r, int rad, COLORREF fill_col, COLORREF border_col)
{
    draw_round_rect_thick(dc, r, rad, fill_col, border_col, 1);
}

static void draw_card_footer(HDC dc, RECT rCard, int rad, int footY)
{
    int sr = S(rad);
    HRGN rgn = CreateRoundRectRgn(rCard.left + 1, rCard.top + 1, rCard.right, rCard.bottom, sr, sr);
    int saved = SaveDC(dc);
    if (rgn) SelectClipRgn(dc, rgn);
    RECT rf = { rCard.left, footY + 1, rCard.right, rCard.bottom };
    HBRUSH br = CreateSolidBrush(C_FOOT_BG);
    FillRect(dc, &rf, br);
    DeleteObject(br);
    RECT rdiv = { rCard.left, footY, rCard.right, footY + 1 };
    HBRUSH bd = CreateSolidBrush(C_DIV);
    FillRect(dc, &rdiv, bd);
    DeleteObject(bd);
    RestoreDC(dc, saved);
    if (rgn) DeleteObject(rgn);
}

static void fill_r(HDC dc, RECT r, COLORREF c)
{
    HBRUSH b = CreateSolidBrush(c); FillRect(dc, &r, b); DeleteObject(b);
}

static void fill(HDC dc, int x, int y, int w, int h, COLORREF c)
{
    RECT r = { x, y, x + w, y + h }; fill_r(dc, r, c);
}

static HFONT try_font(int px, int weight, const wchar_t *face)
{
    HFONT f = CreateFontW(-S(px), 0, 0, 0, weight, 0, 0, 0, DEFAULT_CHARSET, 0, 0, CLEARTYPE_QUALITY, 0, face);
    if (!f) return NULL;
    HDC dc = GetDC(NULL); HGDIOBJ o = SelectObject(dc, f); TEXTMETRICW tm; wchar_t real[64] = L"";
    GetTextMetricsW(dc, &tm); GetTextFaceW(dc, 64, real); SelectObject(dc, o); ReleaseDC(NULL, dc);
    if (tm.tmItalic || lstrcmpiW(real, face)) { DeleteObject(f); return NULL; }
    return f;
}

static HANDLE gCjkFontHandle = NULL;

static void load_embedded_cjk_font(void)
{
    if (gCjkFontHandle != NULL) return;
    DWORD nFonts = 0;
    gCjkFontHandle = AddFontMemResourceEx((PVOID)kPswCjkFontData, (DWORD)sizeof(kPswCjkFontData), NULL, &nFonts);
}

static HFONT font(int px, int weight)
{
    static const wchar_t * const reg[] = { L"Segoe UI", L"Segoe UI Semilight", L"Microsoft YaHei UI", L"Noto Sans SC", L"Tahoma" };
    static const wchar_t * const bld[] = { L"Segoe UI Semibold", L"Segoe UI", L"Microsoft YaHei UI", L"Noto Sans SC", L"Tahoma" };
    if (gLang == LANG_ZH) {
        HFONT z = try_font(px, weight >= 600 ? 700 : 400, L"Microsoft YaHei UI");
        if (!z) z = try_font(px, weight >= 600 ? 700 : 400, L"Noto Sans SC");
        if (z) return z;
    }
    HFONT f;
    if (weight >= 600) { for (int i = 0; i < 5; i++) if ((f = try_font(px, i == 0 ? 600 : 700, bld[i])) != NULL) return f; }
    else               { for (int i = 0; i < 5; i++) if ((f = try_font(px, 400, reg[i])) != NULL) return f; }
    return CreateFontW(-S(px), 0, 0, 0, weight, 0, 0, 0, DEFAULT_CHARSET, 0, 0, CLEARTYPE_QUALITY, 0, L"Tahoma");
}

#ifndef GGI_MARK_NONEXISTING_GLYPHS
#define GGI_MARK_NONEXISTING_GLYPHS 0x0001
#endif
static void detect_cjk_glyphs(void)
{
    PswLang prev = gLang;
    gLang = LANG_ZH;
    HFONT f = font(14, 600);
    gLang = prev;
    int has = 0;
    if (f) {
        HDC dc = GetDC(NULL);
        if (dc) {
            HGDIOBJ o = SelectObject(dc, f);
            WORD gi = 0xFFFF;
            DWORD r = GetGlyphIndicesW(dc, L"\x4E2D", 1, &gi, GGI_MARK_NONEXISTING_GLYPHS);
            if (r != GDI_ERROR && gi != 0xFFFF && gi != 0) has = 1;
            SelectObject(dc, o);
            ReleaseDC(NULL, dc);
        }
        DeleteObject(f);
    }
    gHasCjkGlyphs = has;
}

static void text_box(HDC dc, HFONT f, COLORREF c, RECT r, UINT fmt, const wchar_t *t)
{
    HGDIOBJ o = SelectObject(dc, f);
    SetTextColor(dc, c); SetBkMode(dc, TRANSPARENT);
    DrawTextW(dc, t ? t : L"", -1, &r, fmt | DT_NOPREFIX);
    SelectObject(dc, o);
}

static void text_xy(HDC dc, HFONT f, COLORREF c, int x, int y, int w, const wchar_t *t)
{
    HGDIOBJ o = SelectObject(dc, f); TEXTMETRICW tm;
    int lh = S(32);
    if (GetTextMetricsW(dc, &tm) && tm.tmHeight + S(4) > lh) lh = tm.tmHeight + S(4);
    SelectObject(dc, o);
    RECT r = { x, y, x + w, y + lh };
    text_box(dc, f, c, r, DT_LEFT | DT_SINGLELINE | DT_END_ELLIPSIS, t);
}

static void text_right(HDC dc, HFONT f, COLORREF c, int x, int y, int w, const wchar_t *t)
{
    RECT r = { x, y, x + w, y + S(28) };
    text_box(dc, f, c, r, DT_RIGHT | DT_SINGLELINE | DT_END_ELLIPSIS, t);
}

/* 4x supersampled icons: 0=modern rounded-square logo, 1=dot, 2=check, 3=warn exclamation */
static void smooth(HDC dc, int x, int y, int size, int kind, COLORREF c, COLORREF bg)
{
    int n = size * 4;
    HDC m = CreateCompatibleDC(dc); HBITMAP b = CreateCompatibleBitmap(dc, n, n); HGDIOBJ ob = SelectObject(m, b);
    fill(m, 0, 0, n, n, bg);
    HBRUSH br = CreateSolidBrush(c); HGDIOBJ obr = SelectObject(m, br);
    HPEN np = (HPEN)GetStockObject(NULL_PEN); HGDIOBJ op = SelectObject(m, np);
    if (kind == 0 || kind == 1) {
        Ellipse(m, 0, 0, n + 1, n + 1);
    }
    LOGBRUSH lb = { BS_SOLID, kind == 0 ? bg : c, 0 };
    HPEN pen = ExtCreatePen(PS_GEOMETRIC | PS_SOLID | PS_ENDCAP_ROUND | PS_JOIN_ROUND,
                            (kind == 0 ? n * 28 / 300 : n * 14 / 100), &lb, 0, NULL);
    SelectObject(m, pen);
    if (kind == 0) {
        POINT a[3] = { { n*98/300, n*92/300 }, { n*153/300, n*150/300 }, { n*98/300, n*208/300 } };
        POINT d[3] = { { n*158/300, n*92/300 }, { n*213/300, n*150/300 }, { n*158/300, n*208/300 } };
        Polyline(m, a, 3); Polyline(m, d, 3);
    } else if (kind == 2) {
        POINT a[3] = { { n*18/100, n*52/100 }, { n*42/100, n*76/100 }, { n*84/100, n*26/100 } };
        Polyline(m, a, 3);
    } else if (kind == 3) {
        POINT a[2] = { { n/2, n*18/100 }, { n/2, n*58/100 } }; Polyline(m, a, 2);
        POINT d[2] = { { n/2, n*82/100 }, { n/2, n*84/100 } }; Polyline(m, d, 2);
    }
    SelectObject(m, op); SelectObject(m, obr); DeleteObject(pen); DeleteObject(br);
    SetStretchBltMode(dc, HALFTONE); SetBrushOrgEx(dc, 0, 0, NULL);
    StretchBlt(dc, x, y, size, size, m, 0, 0, n, n, SRCCOPY);
    SelectObject(m, ob); DeleteObject(b); DeleteDC(m);
}

/* 4x supersampled monochrome vector tab icons matching PSWDashboard.ps1 Modern Nav */
static void draw_nav_icon(HDC dc, int x, int y, int size, int tab, COLORREF stroke, COLORREF bg)
{
    int n = size * 4;
    HDC m = CreateCompatibleDC(dc); HBITMAP b = CreateCompatibleBitmap(dc, n, n); HGDIOBJ ob = SelectObject(m, b);
    fill(m, 0, 0, n, n, bg);
    LOGBRUSH lb = { BS_SOLID, stroke, 0 };
    HPEN pen = ExtCreatePen(PS_GEOMETRIC | PS_SOLID | PS_ENDCAP_ROUND | PS_JOIN_ROUND, n * 10 / 100, &lb, 0, NULL);
    HBRUSH nbr = (HBRUSH)GetStockObject(NULL_BRUSH);
    HGDIOBJ op = SelectObject(m, pen), obr = SelectObject(m, nbr);
    if (tab == TAB_OVERVIEW) {
        int a1 = n*14/100, a2 = n*44/100, b1 = n*56/100, b2 = n*86/100, r = n*14/100;
        RoundRect(m, a1, a1, a2, a2, r, r); RoundRect(m, b1, a1, b2, a2, r, r);
        RoundRect(m, a1, b1, a2, b2, r, r); RoundRect(m, b1, b1, b2, b2, r, r);
    } else if (tab == TAB_HEALTH) {
        POINT p[6] = {
            { n*10/100, n*53/100 }, { n*28/100, n*53/100 }, { n*40/100, n*24/100 },
            { n*60/100, n*78/100 }, { n*73/100, n*53/100 }, { n*90/100, n*53/100 }
        };
        Polyline(m, p, 6);
    } else if (tab == TAB_MON) {
        POINT ax[3] = { { n*14/100, n*18/100 }, { n*14/100, n*84/100 }, { n*88/100, n*84/100 } };
        POINT ln[4] = { { n*24/100, n*68/100 }, { n*44/100, n*46/100 }, { n*62/100, n*56/100 }, { n*84/100, n*28/100 } };
        Polyline(m, ax, 3); Polyline(m, ln, 4);
    } else {
        int y1 = n*28/100, y2 = n*52/100, y3 = n*76/100, l = n*14/100, r = n*86/100;
        POINT h1[2] = {{l,y1},{r,y1}}, k1[2] = {{n*36/100,y1-n*11/100},{n*36/100,y1+n*11/100}};
        POINT h2[2] = {{l,y2},{r,y2}}, k2[2] = {{n*68/100,y2-n*11/100},{n*68/100,y2+n*11/100}};
        POINT h3[2] = {{l,y3},{r,y3}}, k3[2] = {{n*44/100,y3-n*11/100},{n*44/100,y3+n*11/100}};
        Polyline(m, h1, 2); Polyline(m, k1, 2);
        Polyline(m, h2, 2); Polyline(m, k2, 2);
        Polyline(m, h3, 2); Polyline(m, k3, 2);
    }
    SelectObject(m, obr); SelectObject(m, op); DeleteObject(pen);
    SetStretchBltMode(dc, HALFTONE); SetBrushOrgEx(dc, 0, 0, NULL);
    StretchBlt(dc, x, y, size, size, m, 0, 0, n, n, SRCCOPY);
    SelectObject(m, ob); DeleteObject(b); DeleteDC(m);
}

static int load_status_file(void)
{
    HANDLE h = CreateFileW(gFile, GENERIC_READ, FILE_SHARE_READ | FILE_SHARE_WRITE | FILE_SHARE_DELETE, NULL, OPEN_EXISTING, 0, NULL);
    if (h == INVALID_HANDLE_VALUE) return 0;
    DWORD sz = GetFileSize(h, NULL), rd = 0;
    if (sz == gLastSize || sz > 65536) { CloseHandle(h); return 0; }
    static char raw[65537]; static wchar_t w[65537];
    if (!ReadFile(h, raw, sz, &rd, NULL)) { CloseHandle(h); return 0; }
    CloseHandle(h); gLastSize = sz; raw[rd] = 0;
    int n = MultiByteToWideChar(CP_OEMCP, 0, raw, (int)rd, w, 65536); w[n] = 0;

    gLines = 0; gDone = 0; gWarn = 0;
    int next_full = 0, next_restart = 0, want_lang = 0;
    for (wchar_t *p = w; *p;) {
        wchar_t *e = p; while (*e && *e != L'\r' && *e != L'\n') e++;
        wchar_t k = *p; int len = (int)(e - p) - 1;
        while (len > 0 && p[len] == L' ') len--;
        if (len > 199) len = 199;
        if (k == L'X') gClose = 1;
        else if (k == L'E') gEnded = 1;
        else if (k == L'F') { next_full = 1; next_restart = 0; }
        else if (k == L'N') { next_full = 0; next_restart = 0; }
        else if (k == L'R') { next_full = 1; next_restart = 1; }
        else if (k == L'L') { want_lang = 1; }
        else if (k == L'T') { gNoTargetRequired = 1; }
        else if (k == L't') { gNoTargetRequired = 0; gNoTargetScreen = 0; }
        else if (k == L'K' && len > 0) {
            wchar_t tmp[200];
            lstrcpynW(tmp, p + 1, len + 1);
            wchar_t *sep = wcschr(tmp, L'|');
            if (sep) {
                *sep = 0;
                lstrcpynW(gCompatDetail, sep + 1, 96);
            } else {
                lstrcpynW(gCompatDetail, L"unknown", 96);
            }
            if (!lstrcmpiW(tmp, L"EDITION")) gCompatReason = 2;
            else if (!lstrcmpiW(tmp, L"NOCIP")) gCompatReason = 3;
            else gCompatReason = 1;
            gCompatRequired = 1;
        }
        else if (k == L'I' && len >= 1 && p[1] >= L'C' && p[1] <= L'Z') { gStickLetter = towupper(p[1]); }
        else if (k == L'H' && len > 0) { if (len > 159) len = 159; lstrcpynW(gHead, p + 1, len + 1); }
        else if ((k == L'S' || k == L'W' || k == L'D') && len > 0 && gLines < MAXL) {
            if (k == L'W' && (wcsstr(p + 1, L"the drive it starts from.") ||
                              wcsstr(p + 1, L"or the internal M.2; no partitions") ||
                              wcsstr(p + 1, L"off and start PSWloader again"))) {
                /* Multi-line continuation of STR_WARN_NO_TARGET already summarized cleanly */
            } else {
                gLine[gLines].kind = k; lstrcpynW(gLine[gLines].text, p + 1, len + 1); gLines++;
                if (k == L'D') gDone = 1;
                if (k == L'W') gWarn = 1;
            }
        }
        p = e; while (*p == L'\r' || *p == L'\n') p++;
    }
    if (want_lang && !gLangRequested) {
        gLangRequested = 1;
        reload_diag_files();
        if (!gLangConfirmed && !next_restart && !gCompatShuttingDown) gLangScreen = 1;
    }
    if (gCompatRequired && gLangConfirmed && !gLangScreen && !gCompatConfirmed && !gCompatScreen && !next_restart && !gCompatShuttingDown) {
        gCompatScreen = 1; gCompatBtn = 1; gCompatShownTick = GetTickCount();
    }
    if (gLangConfirmed && !gLangScreen && (!gCompatRequired || gCompatConfirmed) && !gCompatScreen && !gDiagConfirmed && !gDiagScreen && !next_restart && !gCompatShuttingDown) {
        gDiagScreen = 1; gDiagBtn = 0; gDiagShownTick = GetTickCount();
    }
    if (gLangConfirmed && !gLangScreen && (!gCompatRequired || gCompatConfirmed) && !gCompatScreen && gDiagConfirmed && !gDiagScreen && !gSmoothConfirmed && !gSmoothScreen && !next_restart && !gCompatShuttingDown) {
        gSmoothScreen = 1; gSmoothBtn = 1; gSmoothShownTick = GetTickCount();
    }
    if (gLangConfirmed && !gLangScreen && (!gCompatRequired || gCompatConfirmed) && !gCompatScreen && gDiagConfirmed && !gDiagScreen && gSmoothConfirmed && !gSmoothScreen && gNoTargetRequired && !gNoTargetScreen && !next_restart && !gCompatShuttingDown) {
        gNoTargetScreen = 1; gNoTargetBtn = 0; gNoTargetShownTick = GetTickCount();
    }
    if (next_full == 0 && !next_restart) reload_diag_files();
    if (next_restart) {
        gLangScreen = 0; gCompatScreen = 0; gDiagScreen = 0; gSmoothScreen = 0; gNoTargetScreen = 0; gFull = 1; gRestart = 1;
    } else if (gCompatShuttingDown) {
        gLangScreen = 0; gCompatScreen = 0; gDiagScreen = 0; gSmoothScreen = 0; gNoTargetScreen = 0; gFull = 1; gRestart = 0;
    } else if (gLangScreen || gCompatScreen || gDiagScreen || gSmoothScreen || gNoTargetScreen) {
        gFull = 1; gRestart = 0;
    } else {
        gFull = next_full; gRestart = 0;
    }
    return 1;
}

static wchar_t detect_setup_installing(void)
{
    DWORD m = GetLogicalDrives();
    for (wchar_t c = L'C'; c <= L'Z'; c++) {
        if (!(m & (1u << (c - L'A'))) || c == L'X' || c == gStickLetter) continue;
        wchar_t root[4] = { c, L':', L'\\', 0 }, dir[36];
        UINT t = GetDriveTypeW(root); if (t != DRIVE_FIXED && t != DRIVE_REMOVABLE) continue;
        for (int v = 0; v < 2; v++) {
            wsprintfW(dir, v ? L"%c:\\Windows\\System32" : L"%c:\\$WINDOWS.~BT", c);
            WIN32_FILE_ATTRIBUTE_DATA a;
            if (GetFileAttributesExW(dir, GetFileExInfoStandard, &a) &&
                (a.dwFileAttributes & FILE_ATTRIBUTE_DIRECTORY) &&
                CompareFileTime(&a.ftCreationTime, &gStartFt) > 0) {
                return c;
            }
        }
    }
    return 0;
}

static void compute_overall_health(COLORREF *out_col, const wchar_t **out_txt)
{
    int worst = gWarn ? 1 : 0;
    for (int i = 0; i < gDriveCount; i++) if (gDrives[i].verdict_lvl > worst) worst = gDrives[i].verdict_lvl;
    if (gSys.loaded && (!gSys.xhci_1msi || !gSys.testsigning || !gSys.cks) && worst < 1) worst = 1;
    if (gMon.active && gMon.state == 4) worst = 2;
    else if (gMon.active && gMon.state == 3 && worst < 1) worst = 1;
    if (worst >= 2) { *out_col = C_BAD;  *out_txt = tr(STR_SIDE_PROB); }
    else if (worst == 1) { *out_col = C_WARN; *out_txt = tr(STR_SIDE_NOTE); }
    else { *out_col = C_OK; *out_txt = tr(STR_SIDE_OK); }
}

static void extract_fw_short(const wchar_t *bios, wchar_t *out, size_t cap)
{
    const wchar_t *r = wcsstr(bios, L"r6.");
    if (r) {
        lstrcpynW(out, r, (int)cap);
        wchar_t *p = wcschr(out, L')'); if (p) *p = 0;
        return;
    }
    lstrcpynW(out, bios && bios[0] ? bios : L"-", (int)cap);
}

static void extract_short_ver(const wchar_t *full, wchar_t *out, size_t cap)
{
    const wchar_t *sp = wcschr(full, L' ');
    if (sp && sp[1]) { lstrcpynW(out, sp + 1, (int)cap); return; }
    lstrcpynW(out, full && full[0] ? full : L"v1.4", (int)cap);
}

static void format_gpu_clean(wchar_t *out, size_t cap)
{
    if (!gSys.loaded && !gSys.gpu[0]) { lstrcpynW(out, L"...", (int)cap); return; }
    if (gSys.is_pro || wcsstr(gSys.gpu, L"Viola") || wcsstr(gSys.gpu, L"13DA") || wcsstr(gSys.gpu, L"13DC"))
        lstrcpynW(out, L"AMD Viola (PS5 Pro)", (int)cap);
    else
        lstrcpynW(out, L"AMD Oberon (PS5)", (int)cap);
}

/* ==== Fullscreen F (Checking), R (Restart), and L (Language Picker) ==== */
static void paint_full_status(HDC dc, int w, int h)
{
    HFONT fBrand = font(22, 600), fBadge = font(12, 400), fHead = font(26, 600), fLine = font(14, 400), fStep = font(13, 400);
    fill(dc, 0, 0, w, h, C_SHELL);

    int cw = S(580);
    if (cw > w - S(64)) cw = w - S(64);
    int ix = (w - cw) / 2, iy = h / 2 - S(104);
    if (iy < S(40)) iy = S(40);

    smooth(dc, ix, iy, S(32), 0, C_BLUE, C_SHELL);
    SIZE sP, sL; HGDIOBJ o = SelectObject(dc, fBrand);
    GetTextExtentPoint32W(dc, L"PSW", 3, &sP); GetTextExtentPoint32W(dc, L"loader", 6, &sL); SelectObject(dc, o);
    int ty = iy + (S(32) - sP.cy) / 2;
    text_xy(dc, fBrand, C_TEXT, ix + S(44), ty, sP.cx + S(6), L"PSW");
    text_xy(dc, fBrand, C_BLUE, ix + S(44) + sP.cx, ty, sL.cx + S(10), L"loader");

    wchar_t sver[48]; extract_short_ver(PSW_UI_VERSION, sver, 48);
    text_xy(dc, fBadge, C_MUTED, ix + S(54) + sP.cx + sL.cx, ty + S(7), S(80), sver);

    int cy = iy + S(60);
    if (gCompatShuttingDown) {
        text_xy(dc, fHead, C_TEXT, ix, cy, cw, tr(STR_SHUTDOWN_HEAD));
        RECT rs = { ix, cy + S(42), ix + cw, cy + S(98) };
        text_box(dc, fLine, C_SUB, rs, DT_LEFT | DT_WORDBREAK, tr(STR_SHUTDOWN_SUB));
    } else {
        text_xy(dc, fHead, C_TEXT, ix, cy, cw, tr(gRestart ? STR_RESTART_HEAD : STR_CHECKING_HEAD));
        text_xy(dc, fLine, C_SUB, ix, cy + S(42), cw, tr(gRestart ? STR_RESTART_SUB1 : STR_CHECKING_SUB));
        if (gRestart) text_xy(dc, fLine, C_MUTED, ix, cy + S(66), cw, tr(STR_RESTART_SUB2));
    }

    int py = cy + S(108);
    fill(dc, ix, py, cw, 1, C_DIV);
    int dots = (int)((GetTickCount() / 360) % 4);
    for (int i = 0; i < 3; i++) {
        smooth(dc, ix + i * S(14), py + S(21), S(7), 1, i < dots ? C_BLUE : C_EDGE, C_SHELL);
    }
    const wchar_t *curStep = NULL;
    if (!gRestart && !gCompatShuttingDown) {
        for (int k = gLines - 1; k >= 0; k--) {
            if (gLine[k].kind == L'S' && gLine[k].text[0]) { curStep = tr_step(gLine[k].text); break; }
        }
    } else if (gRestart) {
        curStep = tr(STR_RESTART_HEAD);
    }
    if (curStep) text_xy(dc, fStep, C_SUB, ix + S(52), py + S(15), cw - S(52), curStep);

    DeleteObject(fBrand); DeleteObject(fBadge); DeleteObject(fHead); DeleteObject(fLine); DeleteObject(fStep);
}

static void paint_lang_picker(HDC dc, int w, int h)
{
    HFONT fBrand = font(24, 600), fBadge = font(12, 400), fHead = font(25, 600), fSub = font(13, 400);
    HFONT fCard = font(14, 600), fHint = font(11, 400), fBtn = font(13, 600);
    fill(dc, 0, 0, w, h, C_SHELL);

    int cw = S(122), ch = S(134), gap = S(10);
    int total_w = LANG_COUNT * cw + (LANG_COUNT - 1) * gap;
    int x0 = (w - total_w) / 2;
    int cy = h / 2 - S(172);
    if (cy < S(32)) cy = S(32);

    wchar_t sver[48]; extract_short_ver(PSW_UI_VERSION, sver, 48);
    SIZE sP, sL, sV; HGDIOBJ o = SelectObject(dc, fBrand);
    GetTextExtentPoint32W(dc, L"PSW", 3, &sP); GetTextExtentPoint32W(dc, L"loader", 6, &sL);
    SelectObject(dc, fBadge); GetTextExtentPoint32W(dc, sver, (int)wcslen(sver), &sV); SelectObject(dc, o);
    int bw = S(32) + S(10) + sP.cx + sL.cx + S(10) + sV.cx, bx = (w - bw) / 2;
    int ty = cy + (S(32) - sP.cy) / 2;
    smooth(dc, bx, cy, S(32), 0, C_BLUE, C_SHELL);
    text_xy(dc, fBrand, C_TEXT, bx + S(42), ty, sP.cx + S(6), L"PSW");
    text_xy(dc, fBrand, C_BLUE, bx + S(42) + sP.cx, ty, sL.cx + S(8), L"loader");
    text_xy(dc, fBadge, C_MUTED, bx + S(52) + sP.cx + sL.cx, ty + S(8), sV.cx + S(12), sver);

    RECT rH = { S(40), cy + S(56), w - S(40), cy + S(96) };
    text_box(dc, fHead, C_TEXT, rH, DT_CENTER | DT_SINGLELINE, tr(STR_WELCOME_HEAD));
    RECT rSub = { S(40), cy + S(96), w - S(40), cy + S(122) };
    text_box(dc, fSub, C_SUB, rSub, DT_CENTER | DT_SINGLELINE, tr(STR_CHOOSE_LANG));

    int cards_y = cy + S(142);
    HFONT fCardZh = try_font(14, 700, L"Microsoft YaHei UI");
    if (!fCardZh) fCardZh = try_font(14, 700, L"Noto Sans SC");
    for (int i = 0; i < LANG_COUNT; i++) {
        int cx = x0 + i * (cw + gap);
        RECT rc = { cx, cards_y, cx + cw, cards_y + ch };
        gRcLangCards[i] = rc;
        int sel = ((int)gLang == i), hov = (gHoverId == (100 + i));
        COLORREF bg = sel ? C_SEL_BG : (hov ? C_BTN : C_CARD);
        COLORREF bd = sel ? C_BLUE : (hov ? C_BTN_BDR : C_EDGE);
        draw_round_rect_thick(dc, rc, 14, bg, bd, sel ? 2 : 1);
        int fw = S(74), fh = S(46);
        draw_flag(dc, i, cx + (cw - fw) / 2, cards_y + S(24), fw, fh, bg);
        RECT rn = { cx + S(6), cards_y + S(84), cx + cw - S(6), cards_y + S(114) };
        const wchar_t *lbl = (i == LANG_ZH && gHasCjkGlyphs <= 0) ? L"Chinese (ZH)" : kLangNames[i];
        HFONT cf = (i == LANG_ZH && fCardZh != NULL) ? fCardZh : fCard;
        text_box(dc, cf, sel ? RGB(0xFF, 0xFF, 0xFF) : C_BODY, rn, DT_CENTER | DT_SINGLELINE, lbl);
    }
    if (fCardZh) DeleteObject(fCardZh);

    int btnW = S(200), btnH = S(38), btnY = cards_y + ch + S(28);
    RECT rBtn = { (w - btnW) / 2, btnY, (w + btnW) / 2, btnY + btnH };
    gRcLangContinue = rBtn;
    draw_round_rect_thick(dc, rBtn, 12, gHoverId == 200 ? C_BLUE_H : C_BLUE, gHoverId == 200 ? C_BLUE_H : C_BLUE, 1);
    text_box(dc, fBtn, RGB(0xFF, 0xFF, 0xFF), rBtn, DT_CENTER | DT_VCENTER | DT_SINGLELINE, tr(STR_CONTINUE));

    RECT rHint = { S(40), btnY + btnH + S(16), w - S(40), btnY + btnH + S(36) };
    text_box(dc, fHint, C_MUTED, rHint, DT_CENTER | DT_SINGLELINE, tr(STR_LANG_HINT));
    RECT rKeys = { S(40), btnY + btnH + S(38), w - S(40), btnY + btnH + S(58) };
    text_box(dc, fHint, C_MUTED, rKeys, DT_CENTER | DT_SINGLELINE, tr(STR_LANG_KEYS));

    DeleteObject(fBrand); DeleteObject(fBadge); DeleteObject(fHead); DeleteObject(fSub); DeleteObject(fCard); DeleteObject(fHint); DeleteObject(fBtn);
}

static void paint_compat_warning(HDC dc, int w, int h)
{
    HFONT fHead = font(22, 600), fSub = font(13, 600);
    HFONT fReason = font(13, 600), fBody = font(13, 400), fBtn = font(13, 600), fHint = font(11, 400);
    fill(dc, 0, 0, w, h, C_SHELL);

    int cw = S(700), ch = S(400);
    if (cw > w - S(48)) cw = w - S(48);
    int x0 = (w - cw) / 2, y0 = (h - ch) / 2;
    if (y0 < S(28)) y0 = S(28);

    RECT rCard = { x0, y0, x0 + cw, y0 + ch };
    draw_round_rect_thick(dc, rCard, 18, C_CARD, C_EDGE, 1);

    int pad = S(32), ix = x0 + pad, iy = y0 + S(26), iw = cw - pad * 2;
    smooth(dc, ix, iy, S(34), 3, C_WARN, C_CARD);
    text_xy(dc, fHead, C_TEXT, ix + S(46), iy, iw - S(46), tr(STR_COMPAT_HEAD));
    RECT rSub = { ix + S(46), iy + S(33), ix + iw, iy + S(56) };
    text_box(dc, fSub, C_WARN, rSub, DT_LEFT | DT_SINGLELINE | DT_END_ELLIPSIS, tr(STR_COMPAT_SUB));

    int ry = iy + S(68);
    wchar_t reasonBuf[256] = L"";
    const wchar_t *det = gCompatDetail[0] ? gCompatDetail : L"unknown";
    if (gCompatReason == 2)      swprintf(reasonBuf, 256, tr(STR_COMPAT_REASON_ED), det);
    else if (gCompatReason == 3) swprintf(reasonBuf, 256, tr(STR_COMPAT_REASON_CIP), det);
    else                         swprintf(reasonBuf, 256, tr(STR_COMPAT_REASON_OLD), det);
    RECT rReasonTxt = { ix, ry, ix + iw, ry + S(54) };
    text_box(dc, fReason, C_TEXT, rReasonTxt, DT_LEFT | DT_WORDBREAK, reasonBuf);

    RECT rBody = { ix, ry + S(64), ix + iw, ry + S(166) };
    text_box(dc, fBody, C_BODY, rBody, DT_LEFT | DT_WORDBREAK, tr(STR_COMPAT_BODY));

    int footY = y0 + ch - S(96);
    draw_card_footer(dc, rCard, 18, footY);

    int btnW = (iw - S(16)) / 2, btnH = S(40), btnY = footY + S(16);
    RECT rCont = { ix, btnY, ix + btnW, btnY + btnH };
    RECT rCanc = { ix + btnW + S(16), btnY, ix + iw, btnY + btnH };
    gRcCompatCont = rCont;
    gRcCompatCancel = rCanc;

    int selCont = (gCompatBtn == 0), hovCont = (gHoverId == 210);
    int selCanc = (gCompatBtn == 1), hovCanc = (gHoverId == 211);
    draw_round_rect_thick(dc, rCont, 12,
                          hovCont ? C_BTN_HOV : (selCont ? C_SEL_BG : C_BTN),
                          selCont ? C_WARN : (hovCont ? RGB(0x42, 0x47, 0x54) : C_BTN_BDR), selCont ? 2 : 1);
    text_box(dc, fBtn, C_TEXT, rCont, DT_CENTER | DT_VCENTER | DT_SINGLELINE, tr(STR_COMPAT_CONTINUE));

    draw_round_rect_thick(dc, rCanc, 12,
                          hovCanc ? C_BLUE_H : C_BLUE,
                          selCanc ? C_BLUE_LIGHT : C_BLUE_H, selCanc ? 2 : 1);
    text_box(dc, fBtn, RGB(0xFF, 0xFF, 0xFF), rCanc, DT_CENTER | DT_VCENTER | DT_SINGLELINE, tr(STR_COMPAT_CANCEL));

    RECT rHint = { ix, btnY + btnH + S(12), ix + iw, btnY + btnH + S(34) };
    text_box(dc, fHint, C_SUB, rHint, DT_CENTER | DT_SINGLELINE, tr(STR_COMPAT_KEYS));

    DeleteObject(fHead); DeleteObject(fSub);
    DeleteObject(fReason); DeleteObject(fBody); DeleteObject(fBtn); DeleteObject(fHint);
}

static void paint_diag_prompt(HDC dc, int w, int h)
{
    HFONT fHead = font(22, 600), fSub = font(13, 400);
    HFONT fReason = font(13, 600), fBody = font(13, 400), fBtn = font(13, 600), fHint = font(11, 400);
    fill(dc, 0, 0, w, h, C_SHELL);

    int cw = S(700), ch = S(452);
    if (cw > w - S(48)) cw = w - S(48);
    int x0 = (w - cw) / 2, y0 = (h - ch) / 2;
    if (y0 < S(28)) y0 = S(28);

    RECT rCard = { x0, y0, x0 + cw, y0 + ch };
    draw_round_rect_thick(dc, rCard, 18, C_CARD, C_EDGE, 1);

    int pad = S(32), ix = x0 + pad, iy = y0 + S(26), iw = cw - pad * 2;
    smooth(dc, ix, iy, S(34), 0, C_BLUE, C_CARD);
    text_xy(dc, fHead, C_TEXT, ix + S(46), iy, iw - S(46), tr(STR_DIAG_HEAD));
    RECT rSub = { ix + S(46), iy + S(33), ix + iw, iy + S(56) };
    text_box(dc, fSub, C_BLUE_LIGHT, rSub, DT_LEFT | DT_SINGLELINE | DT_END_ELLIPSIS, tr(STR_DIAG_SUB));

    int ry = iy + S(68);
    RECT rHiTxt = { ix, ry, ix + iw, ry + S(78) };
    text_box(dc, fReason, C_TEXT, rHiTxt, DT_LEFT | DT_WORDBREAK, tr(STR_DIAG_HIGHLIGHT));

    RECT rBody = { ix, ry + S(86), ix + iw, ry + S(214) };
    text_box(dc, fBody, C_BODY, rBody, DT_LEFT | DT_WORDBREAK, tr(STR_DIAG_BODY));

    int footY = y0 + ch - S(96);
    draw_card_footer(dc, rCard, 18, footY);

    int btnW = (iw - S(16)) / 2, btnH = S(40), btnY = footY + S(16);
    RECT rKeep = { ix, btnY, ix + btnW, btnY + btnH };
    RECT rOff  = { ix + btnW + S(16), btnY, ix + iw, btnY + btnH };
    gRcDiagKeep = rKeep;
    gRcDiagOff  = rOff;

    int selKeep = (gDiagBtn == 0), hovKeep = (gHoverId == 220);
    int selOff  = (gDiagBtn == 1), hovOff  = (gHoverId == 221);
    draw_round_rect_thick(dc, rKeep, 12,
                          hovKeep ? C_BLUE_H : C_BLUE,
                          selKeep ? C_BLUE_LIGHT : C_BLUE_H, selKeep ? 2 : 1);
    text_box(dc, fBtn, RGB(0xFF, 0xFF, 0xFF), rKeep, DT_CENTER | DT_VCENTER | DT_SINGLELINE, tr(STR_DIAG_KEEP));

    draw_round_rect_thick(dc, rOff, 12,
                          hovOff ? C_BTN_HOV : (selOff ? C_SEL_BG : C_BTN),
                          selOff ? C_BLUE : (hovOff ? RGB(0x42, 0x47, 0x54) : C_BTN_BDR), selOff ? 2 : 1);
    text_box(dc, fBtn, C_TEXT, rOff, DT_CENTER | DT_VCENTER | DT_SINGLELINE, tr(STR_DIAG_OFF));

    RECT rHint = { ix, btnY + btnH + S(12), ix + iw, btnY + btnH + S(34) };
    text_box(dc, fHint, C_SUB, rHint, DT_CENTER | DT_SINGLELINE, tr(STR_DIAG_KEYS));

    DeleteObject(fHead); DeleteObject(fSub);
    DeleteObject(fReason); DeleteObject(fBody); DeleteObject(fBtn); DeleteObject(fHint);
}

static void paint_smooth_prompt(HDC dc, int w, int h)
{
    HFONT fHead = font(22, 600), fSub = font(13, 400);
    HFONT fReason = font(13, 600), fBody = font(13, 400), fBtn = font(13, 600), fHint = font(11, 400);
    fill(dc, 0, 0, w, h, C_SHELL);

    int cw = S(720), ch = S(396);
    if (cw > w - S(48)) cw = w - S(48);
    int x0 = (w - cw) / 2, y0 = (h - ch) / 2;
    if (y0 < S(28)) y0 = S(28);

    RECT rCard = { x0, y0, x0 + cw, y0 + ch };
    draw_round_rect_thick(dc, rCard, 18, C_CARD, C_EDGE, 1);

    int pad = S(32), ix = x0 + pad, iy = y0 + S(26), iw = cw - pad * 2;
    smooth(dc, ix, iy, S(34), 0, C_BLUE, C_CARD);
    text_xy(dc, fHead, C_TEXT, ix + S(46), iy, iw - S(46), tr(STR_SMOOTH_HEAD));
    RECT rSub = { ix + S(46), iy + S(33), ix + iw, iy + S(56) };
    text_box(dc, fSub, C_BLUE_LIGHT, rSub, DT_LEFT | DT_SINGLELINE | DT_END_ELLIPSIS, tr(STR_SMOOTH_SUB));

    int ry = iy + S(68);
    RECT rHiTxt = { ix, ry, ix + iw, ry + S(52) };
    text_box(dc, fReason, C_TEXT, rHiTxt, DT_LEFT | DT_WORDBREAK, tr(STR_SMOOTH_HIGHLIGHT));

    RECT rBody = { ix, ry + S(60), ix + iw, ry + S(162) };
    text_box(dc, fBody, C_BODY, rBody, DT_LEFT | DT_WORDBREAK, tr(STR_SMOOTH_BODY));

    int footY = y0 + ch - S(96);
    draw_card_footer(dc, rCard, 18, footY);

    int btnW = (iw - S(16)) / 2, btnH = S(40), btnY = footY + S(16);
    RECT rOn  = { ix, btnY, ix + btnW, btnY + btnH };
    RECT rOff = { ix + btnW + S(16), btnY, ix + iw, btnY + btnH };
    gRcSmoothOn  = rOn;
    gRcSmoothOff = rOff;

    int selOn  = (gSmoothBtn == 0), hovOn  = (gHoverId == 240);
    int selOff = (gSmoothBtn == 1), hovOff = (gHoverId == 241);
    draw_round_rect_thick(dc, rOn, 12,
                          hovOn ? C_BLUE_H : C_BLUE,
                          selOn ? C_BLUE_LIGHT : C_BLUE_H, selOn ? 2 : 1);
    text_box(dc, fBtn, RGB(0xFF, 0xFF, 0xFF), rOn, DT_CENTER | DT_VCENTER | DT_SINGLELINE, tr(STR_SMOOTH_ON));

    draw_round_rect_thick(dc, rOff, 12,
                          hovOff ? C_BTN_HOV : (selOff ? C_SEL_BG : C_BTN),
                          selOff ? C_BLUE : (hovOff ? RGB(0x42, 0x47, 0x54) : C_BTN_BDR), selOff ? 2 : 1);
    text_box(dc, fBtn, C_TEXT, rOff, DT_CENTER | DT_VCENTER | DT_SINGLELINE, tr(STR_SMOOTH_OFF));

    RECT rHint = { ix, btnY + btnH + S(12), ix + iw, btnY + btnH + S(34) };
    text_box(dc, fHint, C_SUB, rHint, DT_CENTER | DT_SINGLELINE, tr(STR_SMOOTH_KEYS));

    DeleteObject(fHead); DeleteObject(fSub);
    DeleteObject(fReason); DeleteObject(fBody); DeleteObject(fBtn); DeleteObject(fHint);
}

static int is_notarget_scanning(void)
{
    DWORD attr = GetFileAttributesW(L"X:\\PSW\\notarget-busy.flag");
    return (attr != INVALID_FILE_ATTRIBUTES);
}

static void write_notarget_action(const char *act)
{
    CreateDirectoryW(L"X:\\PSW", NULL);
    HANDLE h = CreateFileW(L"X:\\PSW\\notarget-action.txt", GENERIC_WRITE, 0, NULL, CREATE_ALWAYS, 0, NULL);
    if (h != INVALID_HANDLE_VALUE) {
        DWORD wr = 0;
        WriteFile(h, act, (DWORD)strlen(act), &wr, NULL);
        CloseHandle(h);
    }
}

static void paint_notarget_screen(HDC dc, int w, int h)
{
    HFONT fHead = font(22, 600), fSub = font(13, 600);
    HFONT fBody = font(13, 400), fBtn = font(13, 600), fHint = font(11, 400);
    fill(dc, 0, 0, w, h, C_SHELL);

    int cw = S(700), ch = S(390);
    if (cw > w - S(48)) cw = w - S(48);
    int x0 = (w - cw) / 2, y0 = (h - ch) / 2;
    if (y0 < S(28)) y0 = S(28);

    RECT rCard = { x0, y0, x0 + cw, y0 + ch };
    draw_round_rect_thick(dc, rCard, 18, C_CARD, C_EDGE, 1);

    int pad = S(32), ix = x0 + pad, iy = y0 + S(26), iw = cw - pad * 2;
    smooth(dc, ix, iy, S(34), 3, C_WARN, C_CARD);
    text_xy(dc, fHead, C_TEXT, ix + S(46), iy, iw - S(46), tr(STR_NOTGT_HEAD));
    RECT rSub = { ix + S(46), iy + S(33), ix + iw, iy + S(56) };
    text_box(dc, fSub, C_WARN, rSub, DT_LEFT | DT_SINGLELINE | DT_END_ELLIPSIS, tr(STR_NOTGT_SUB));

    RECT rBody = { ix, iy + S(74), ix + iw, iy + S(178) };
    text_box(dc, fBody, C_BODY, rBody, DT_LEFT | DT_WORDBREAK, tr(STR_NOTGT_BODY));

    int scanning = is_notarget_scanning();
    if (scanning) {
        int dots = (int)((GetTickCount() / 360) % 4);
        for (int i = 0; i < 3; i++) {
            smooth(dc, ix + i * S(13), iy + S(198), S(7), 1, i < dots ? C_BLUE : C_EDGE, C_CARD);
        }
        text_xy(dc, fBody, C_BLUE_LIGHT, ix + S(48), iy + S(192), iw - S(48), tr(STR_NOTGT_SCANNING));
    }

    int footY = y0 + ch - S(96);
    draw_card_footer(dc, rCard, 18, footY);

    int gap = S(12), btnW = (iw - gap * 2) / 3, btnH = S(40), btnY = footY + S(16);
    RECT rRes = { ix, btnY, ix + btnW, btnY + btnH };
    RECT rShu = { ix + btnW + gap, btnY, ix + btnW * 2 + gap, btnY + btnH };
    RECT rCon = { ix + (btnW + gap) * 2, btnY, ix + iw, btnY + btnH };
    gRcNoTgtRescan = rRes;
    gRcNoTgtShut = rShu;
    gRcNoTgtCont = rCon;

    int selRes = (gNoTargetBtn == 0), hovRes = (gHoverId == 230);
    int selShu = (gNoTargetBtn == 1), hovShu = (gHoverId == 231);
    int selCon = (gNoTargetBtn == 2), hovCon = (gHoverId == 232);

    draw_round_rect_thick(dc, rRes, 12,
                          scanning ? C_BTN : (hovRes ? C_BLUE_H : C_BLUE),
                          selRes ? C_BLUE_LIGHT : (scanning ? C_BTN_BDR : C_BLUE_H), selRes ? 2 : 1);
    text_box(dc, fBtn, RGB(0xFF, 0xFF, 0xFF), rRes, DT_CENTER | DT_VCENTER | DT_SINGLELINE,
             scanning ? L"..." : tr(STR_NOTGT_RESCAN));

    draw_round_rect_thick(dc, rShu, 12,
                          hovShu ? C_BTN_HOV : (selShu ? C_SEL_BG : C_BTN),
                          selShu ? C_BLUE : (hovShu ? RGB(0x42, 0x47, 0x54) : C_BTN_BDR), selShu ? 2 : 1);
    text_box(dc, fBtn, C_TEXT, rShu, DT_CENTER | DT_VCENTER | DT_SINGLELINE, tr(STR_NOTGT_SHUTDOWN));

    draw_round_rect_thick(dc, rCon, 12,
                          hovCon ? C_BTN_HOV : (selCon ? C_SEL_BG : C_BTN),
                          selCon ? C_WARN : (hovCon ? RGB(0x42, 0x47, 0x54) : C_BTN_BDR), selCon ? 2 : 1);
    text_box(dc, fBtn, C_BODY, rCon, DT_CENTER | DT_VCENTER | DT_SINGLELINE, tr(STR_NOTGT_CONT));

    RECT rHint = { ix, btnY + btnH + S(12), ix + iw, btnY + btnH + S(34) };
    text_box(dc, fHint, C_SUB, rHint, DT_CENTER | DT_SINGLELINE, tr(STR_NOTGT_KEYS));

    DeleteObject(fHead); DeleteObject(fSub);
    DeleteObject(fBody); DeleteObject(fBtn); DeleteObject(fHint);
}

/* ==== Calm Left Navigation Rail + Quiet Workspace ==== */
static void paint_sidebar_and_canvas(HDC dc, int w, int h)
{
    HFONT fBrand = font(17, 600), fNav = font(13, 400), fNavAct = font(13, 600);
    HFONT fBtn = font(12, 400), fState = font(12, 600), fFoot = font(11, 400);
    int sw = S(SIDE_W);

    fill(dc, 0, 0, sw, h, C_SIDE);
    fill(dc, sw, 0, w - sw, h, C_BG);
    fill(dc, sw, 0, 1, h, C_SHELL_EDGE);

    /* Top Brand */
    smooth(dc, S(16), S(20), S(24), 0, C_BLUE, C_SIDE);
    SIZE sP; HGDIOBJ o = SelectObject(dc, fBrand);
    GetTextExtentPoint32W(dc, L"PSW", 3, &sP); SelectObject(dc, o);
    int bty = S(20) + (S(24) - sP.cy) / 2;
    text_xy(dc, fBrand, C_TEXT, S(48), bty, S(80), L"PSW");
    text_xy(dc, fBrand, C_BLUE, S(48) + sP.cx, bty, S(80), L"loader");

    /* Minimal nav rail */
    const PswStrId tnames[TAB_COUNT] = { STR_TAB_OVERVIEW, STR_TAB_HEALTH, STR_TAB_MON, STR_TAB_TOOLS };
    int ny = S(68), nh = S(34);
    for (int i = 0; i < TAB_COUNT; i++) {
        if (i == 3) {
            fill(dc, S(16), ny + S(6), sw - S(32), 1, C_DIV);
            ny += S(15);
        }
        RECT rn = { S(10), ny, sw - S(10), ny + nh };
        gRcTabs[i] = rn;
        int act = ((int)gTab == i), hov = (gHoverId == (400 + i));
        COLORREF rbg = act ? C_NAV_ACT : (hov ? C_NAV_HOV : C_SIDE);
        if (act || hov) draw_round_rect_thick(dc, rn, 6, rbg, rbg, 0);
        if (act) {
            RECT rInd = { rn.left + S(2), rn.top + S(9), rn.left + S(5), rn.bottom - S(9) };
            draw_round_rect_thick(dc, rInd, 2, C_BLUE, C_BLUE, 0);
        }
        COLORREF ic = act ? C_TEXT : (hov ? C_BODY : C_CAP);
        draw_nav_icon(dc, rn.left + S(13), rn.top + S(10), S(14), i, ic, rbg);
        text_xy(dc, act ? fNavAct : fNav, act ? C_TEXT : C_NAV_TXT,
                rn.left + S(35), rn.top + S(8), (rn.right - rn.left) - S(46), tr(tnames[i]));
        if (i == TAB_MON && gMon.active) {
            COLORREF mc = (gMon.state == 4) ? C_BAD : (gMon.state == 3) ? C_WARN : C_OK;
            smooth(dc, rn.right - S(16), rn.top + S(14), S(6), 1, mc, rbg);
        }
        ny += nh + S(4);
    }

    /* Quiet footer */
    fill(dc, S(16), h - S(102), sw - S(32), 1, C_DIV);
    int fy = h - S(89);
    COLORREF scol; const wchar_t *stxt;
    compute_overall_health(&scol, &stxt);
    smooth(dc, S(16), fy + S(5), S(7), 1, scol, C_SIDE);
    text_xy(dc, fState, C_BODY, S(29), fy + S(1), sw - S(42), stxt);

    wchar_t fw[32] = L"", fsub[64];
    extract_fw_short(gSys.bios, fw, 32);
    if (fw[0] && wcscmp(fw, L"-")) swprintf(fsub, 64, L"%ls  \x00B7  %ls", PSW_UI_VERSION, fw);
    else lstrcpynW(fsub, PSW_UI_VERSION, 64);
    text_xy(dc, fFoot, C_MUTED, S(16), fy + S(21), sw - S(28), fsub);

    gRcCompactBtn.left = S(14); gRcCompactBtn.right = sw - S(14);
    gRcCompactBtn.top = h - S(42); gRcCompactBtn.bottom = h - S(14);
    draw_round_rect(dc, gRcCompactBtn, 6, gHoverId == 301 ? C_BTN_HOV : C_BTN, C_BTN_BDR);
    text_box(dc, fBtn, C_BODY, gRcCompactBtn, DT_CENTER | DT_VCENTER | DT_SINGLELINE, tr(STR_COMPACT_BTN));

    DeleteObject(fBrand); DeleteObject(fNav); DeleteObject(fNavAct);
    DeleteObject(fBtn); DeleteObject(fState); DeleteObject(fFoot);
}

static void paint_tab_overview(HDC dc, int w, int h)
{
    HFONT fHead = font(21, 600), fSec = font(13, 600), fBld = font(13, 600);
    HFONT fTxt = font(13, 400), fSub = font(12, 400), fMin = font(11, 400);
    int x = S(SIDE_W) + S(26), cw = w - x - S(26);
    gHasStatusLink = 1;

    /* Quiet header */
    text_xy(dc, fHead, C_TEXT, x, S(20), S(240), tr(STR_TAB_OVERVIEW));
    COLORREF scol; const wchar_t *stxt;
    compute_overall_health(&scol, &stxt);
    int rx = w - S(26);
    gRcStatusLink.left = rx - S(130); gRcStatusLink.right = rx;
    gRcStatusLink.top = S(20); gRcStatusLink.bottom = S(46);
    text_right(dc, fSub, gHoverId == (400 + TAB_HEALTH) ? C_TEXT : C_BODY, rx - S(118), S(25), S(118), stxt);
    smooth(dc, rx - S(128), S(30), S(7), 1, scol, C_BG);

    /* Single calm status banner */
    RECT rSt = { x, S(60), x + cw, S(114) };
    draw_round_rect(dc, rSt, 8, C_CARD, C_EDGE);
    wchar_t mainMsg[200] = L"";
    int msgKind = 2; /* 1=dot, 2=check, 3=warn */
    COLORREF msgCol = C_OK;
    if (gInstalling || gMon.active) {
        swprintf(mainMsg, 200, L"%ls  \x00B7  %.2f GB  \x00B7  %.0f MB/s  \x00B7  %02d:%02d",
                 tr(STR_INSTALL_HEAD),
                 (double)gMon.written_bytes / (1024.0 * 1024.0 * 1024.0),
                 gMon.inst_mbs > 0.5 ? gMon.inst_mbs : gMon.avg_mbs,
                 gMon.elapsed_sec / 60, gMon.elapsed_sec % 60);
        msgKind = gMon.state == 4 ? 3 : 1;
        msgCol = gMon.state == 4 ? C_BAD : (gMon.state == 3 ? C_WARN : C_BLUE);
    } else if (gWarn) {
        const wchar_t *wm = NULL;
        for (int i = gLines - 1; i >= 0; i--) {
            if (gLine[i].kind == L'W' && gLine[i].text[0]) { wm = tr_step(gLine[i].text); break; }
        }
        lstrcpynW(mainMsg, wm ? wm : tr(STR_FOOT_WARN), 200);
        msgKind = 3; msgCol = C_WARN;
    } else if (gDone || gEnded) {
        lstrcpynW(mainMsg, tr(STR_FOOT_READY), 200);
        msgKind = 2; msgCol = C_OK;
    } else {
        const wchar_t *sm = NULL;
        for (int i = gLines - 1; i >= 0; i--) {
            if (gLine[i].text[0]) { sm = tr_step(gLine[i].text); break; }
        }
        lstrcpynW(mainMsg, sm ? sm : tr(STR_FOOT_WAIT), 200);
        msgKind = 1; msgCol = C_BLUE;
    }
    smooth(dc, x + S(16), rSt.top + S(21), msgKind == 1 ? S(8) : S(12), msgKind, msgCol, C_CARD);
    if (gInstalling || gMon.active) {
        text_xy(dc, fBld, C_TEXT, x + S(36), rSt.top + S(17), cw - S(170), mainMsg);
        gRcOverviewMon.right = x + cw - S(16); gRcOverviewMon.left = gRcOverviewMon.right - S(120);
        gRcOverviewMon.top = rSt.top + S(14); gRcOverviewMon.bottom = rSt.bottom - S(14);
        gHasOverviewMon = 1;
        text_right(dc, fSub, C_BLUE_LIGHT, gRcOverviewMon.left, rSt.top + S(18), S(120), tr(STR_ZIP_OPEN_MON));
    } else {
        text_xy(dc, fTxt, C_TEXT, x + S(36), rSt.top + S(17), cw - S(52), mainMsg);
    }

    /* Drives card (clean list, no colorful pills) */
    RECT rD = { x, S(126), x + cw, S(364) };
    draw_round_rect(dc, rD, 8, C_CARD, C_EDGE);
    text_xy(dc, fSec, C_BODY, rD.left + S(18), rD.top + S(12), cw - S(36), tr(STR_STORAGE_CAP));

    if (gDriveCount <= 0) {
        text_xy(dc, fSub, C_SUB, rD.left + S(18), rD.top + S(44), cw - S(36), tr(STR_NO_DRIVES));
    } else {
        int shown = gDriveCount > 3 ? 3 : gDriveCount;
        int dStep = (rD.bottom - rD.top - S(42)) / 3;
        for (int i = 0; i < shown; i++) {
            int dy = rD.top + S(40) + i * dStep;
            PswDriveInfo *d = &gDrives[i];
            if (i > 0) fill(dc, rD.left + S(18), dy - S(8), cw - S(36), 1, C_DIV);
            COLORREF vc = (d->verdict_lvl == 2) ? C_BAD : (d->verdict_lvl == 1) ? C_WARN : C_OK;
            smooth(dc, rD.left + S(18), dy + S(5), S(7), 1, vc, C_CARD);

            wchar_t szStr[24], ploc[64], subInfo[128], spd[48], wmsg[180];
            swprintf(szStr, 24, L"%d GB", d->size_gb);
            tr_port_label(d->plabel, ploc, 64);
            const wchar_t *rlbl = !_wcsicmp(d->role, L"install") ? tr(STR_ROLE_INSTALL)
                                : !_wcsicmp(d->role, L"target")  ? tr(STR_ROLE_TARGET) : tr(STR_ROLE_OTHER);
            swprintf(subInfo, 128, L"%ls  \x00B7  %ls", ploc, rlbl);
            if (d->write_mbs > 0) swprintf(spd, 48, L"%d / %d MB/s", d->read_mbs, d->write_mbs);
            else swprintf(spd, 48, L"%d MB/s", d->read_mbs);

            text_xy(dc, fBld, C_TEXT, rD.left + S(33), dy, cw - S(130), d->model);
            text_right(dc, fSub, C_SUB, rD.right - S(96), dy + S(1), S(78), szStr);
            text_xy(dc, fMin, C_SUB, rD.left + S(33), dy + S(19), cw - S(160), subInfo);
            text_right(dc, fMin, C_MUTED, rD.right - S(138), dy + S(19), S(120), spd);

            if (d->verdict_lvl > 0) {
                format_drive_verdict(d->role, ploc, d->vcode, d->read_mbs, d->write_mbs, wmsg, 180);
                text_xy(dc, fMin, d->verdict_lvl == 2 ? C_BAD : C_WARN, rD.left + S(33), dy + S(36), cw - S(52), wmsg);
            }
        }
    }

    /* Compact System card */
    RECT rH = { x, S(376), x + cw, h - S(20) };
    draw_round_rect(dc, rH, 8, C_CARD, C_EDGE);
    text_xy(dc, fSec, C_BODY, rH.left + S(18), rH.top + S(12), cw - S(36), tr(STR_HW_CAP));

    wchar_t gpuClean[48], fw[32], ramStr[48], usbm2[96];
    format_gpu_clean(gpuClean, 48);
    extract_fw_short(gSys.bios, fw, 32);
    if (gSys.ram_tot > 0) swprintf(ramStr, 48, L"%.1f GB (%.1f GB %ls)", (double)gSys.ram_tot / 1024.0, (double)gSys.ram_free / 1024.0, tr(STR_SUB_FREE));
    else wcscpy(ramStr, L"-");
    const wchar_t *xhciLbl = gSys.loaded ? (gSys.xhci_1msi ? L"xHCI OK" : tr(STR_VAL_CHECK_MSI)) : L"...";
    if (gSys.nvme_present) swprintf(usbm2, 96, L"%ls  \x00B7  M.2 NVMe", xhciLbl);
    else lstrcpynW(usbm2, xhciLbl, 96);

    const wchar_t *conVal = gSys.model[0] ? gSys.model : (gSys.loaded ? (gSys.is_pro ? L"PlayStation 5 Pro" : L"PlayStation 5") : L"...");
    int half = (cw - S(48)) / 2;
    int lx = rH.left + S(18), rx2 = lx + half + S(16);
    int r1 = rH.top + S(40), r2 = rH.top + S(71), r3 = rH.top + S(102);

    text_xy(dc, fMin, C_SUB, lx, r1, S(74), tr(STR_FACT_CONSOLE));
    text_xy(dc, fSub, C_TEXT, lx + S(78), r1, half - S(78), conVal);
    text_xy(dc, fMin, C_SUB, rx2, r1, S(74), tr(STR_FACT_RAM));
    text_xy(dc, fSub, C_BODY, rx2 + S(78), r1, half - S(78), ramStr);

    fill(dc, rH.left + S(18), r2 - S(7), cw - S(36), 1, C_DIV);
    text_xy(dc, fMin, C_SUB, lx, r2, S(74), tr(STR_LBL_GPU));
    text_xy(dc, fSub, C_BODY, lx + S(78), r2, half - S(78), gpuClean);
    text_xy(dc, fMin, C_SUB, rx2, r2, S(74), tr(STR_LBL_USBM2));
    text_xy(dc, fSub, C_BODY, rx2 + S(78), r2, half - S(78), usbm2);

    fill(dc, rH.left + S(18), r3 - S(7), cw - S(36), 1, C_DIV);
    text_xy(dc, fMin, C_SUB, lx, r3, S(74), tr(STR_LBL_NET));
    text_xy(dc, fSub, C_BODY, lx + S(78), r3, half - S(78), gSys.net[0] ? gSys.net : L"-");
    text_xy(dc, fMin, C_SUB, rx2, r3, S(74), tr(STR_LBL_SECURITY));
    smooth(dc, rx2 + S(78), r3 + S(4), S(7), 1, gSys.cks ? C_OK : C_WARN, C_CARD);
    text_xy(dc, fSub, C_BODY, rx2 + S(90), r3, half - S(92), gSys.cks ? L"CKS 2026" : tr(STR_VAL_MISSING));

    DeleteObject(fHead); DeleteObject(fSec); DeleteObject(fBld);
    DeleteObject(fTxt); DeleteObject(fSub); DeleteObject(fMin);
}

static void paint_tab_health(HDC dc, int w, int h)
{
    HFONT fHead = font(21, 600), fSec = font(13, 600), fBld = font(13, 600), fTxt = font(12, 400);
    int x = S(SIDE_W) + S(26), cw = w - x - S(26);

    text_xy(dc, fHead, C_TEXT, x, S(20), S(240), tr(STR_TAB_HEALTH));

    int inst_lvl = 0, tgt_lvl = 0, has_tgt = 0;
    wchar_t inst_det[96] = L"OK", tgt_det[96];
    lstrcpynW(tgt_det, tr(STR_VAL_PENDING), 96);
    for (int i = 0; i < gDriveCount; i++) {
        PswDriveInfo *d = &gDrives[i];
        wchar_t ploc[64]; tr_port_label(d->plabel, ploc, 64);
        if (!_wcsicmp(d->role, L"install")) {
            inst_lvl = d->verdict_lvl;
            swprintf(inst_det, 96, L"%ls (%d MB/s)", ploc, d->read_mbs);
        } else if (!_wcsicmp(d->role, L"target") && (!has_tgt || d->verdict_lvl > tgt_lvl)) {
            has_tgt = 1; tgt_lvl = d->verdict_lvl;
            swprintf(tgt_det, 96, L"%ls (%d MB/s)", ploc, d->read_mbs);
        }
    }
    if (!has_tgt) { tgt_lvl = 1; lstrcpynW(tgt_det, tr(STR_VAL_NOT_CONN), 96); }

    int any_warn = (inst_lvl > 0 || tgt_lvl > 0 || !gSys.xhci_1msi || !gSys.cks || (gMon.active && gMon.state == 4));
    text_xy(dc, fTxt, C_SUB, x, S(52), cw, tr(any_warn ? STR_HEALTH_SUB_WARN : STR_HEALTH_SUB_READY));

    RECT cMain = { x, S(82), x + cw, h - S(22) };
    draw_round_rect(dc, cMain, 8, C_CARD, C_EDGE);

    int cy = cMain.top + S(16);
    if (any_warn) {
        text_xy(dc, fSec, C_BODY, x + S(18), cy, cw - S(36), tr(STR_NEEDS_ATT));
        cy += S(26);
        int shown_bad = 0;
        for (int i = 0; i < gDriveCount && shown_bad < 2; i++) {
            PswDriveInfo *d = &gDrives[i];
            if (d->verdict_lvl <= 0) continue;
            if (shown_bad > 0) fill(dc, x + S(18), cy - S(5), cw - S(36), 1, C_DIV);
            COLORREF dc_col = (d->verdict_lvl == 2) ? C_BAD : C_WARN;
            smooth(dc, x + S(18), cy + S(4), S(8), 1, dc_col, C_CARD);
            wchar_t msg[180], ploc[64];
            tr_port_label(d->plabel, ploc, 64);
            format_drive_verdict(d->role, ploc, d->vcode, d->read_mbs, d->write_mbs, msg, 180);
            text_xy(dc, fBld, C_TEXT, x + S(34), cy, S(145), !_wcsicmp(d->role, L"install") ? tr(STR_CHK_INST_DRV) : tr(STR_CHK_TGT_DRV));
            text_xy(dc, fTxt, C_BODY, x + S(184), cy, cw - S(202), msg);
            cy += S(28); shown_bad++;
        }
        cy += S(10);
    }

    int cardW = (cw - S(48)) / 2, cardH = S(196);
    if (cy + cardH > cMain.bottom - S(18)) cardH = cMain.bottom - cy - S(18);
    RECT gL = { x + S(18), cy, x + S(18) + cardW, cy + cardH };
    RECT gR = { gL.right + S(12), cy, gL.right + S(12) + cardW, cy + cardH };
    draw_round_rect(dc, gL, 8, C_SUBCARD, C_EDGE);
    draw_round_rect(dc, gR, 8, C_SUBCARD, C_EDGE);

    int sysOk = 1 + (gSys.xhci_1msi ? 1 : 0) + (gSys.cks ? 1 : 0);
    wchar_t sysCnt[24]; swprintf(sysCnt, 24, L"%d/3 OK", sysOk);
    text_xy(dc, fSec, C_BODY, gL.left + S(14), gL.top + S(12), S(140), tr(STR_GRP_SYSBOOT));
    text_right(dc, fTxt, sysOk == 3 ? C_OK : C_WARN, gL.right - S(84), gL.top + S(13), S(70), sysCnt);
    wchar_t fwShort[32]; extract_fw_short(gSys.bios, fwShort, 32);
    struct { const wchar_t *n; const wchar_t *d; int lvl; } lrows[3] = {
        { tr(STR_CHK_FW),   fwShort[0] ? fwShort : L"PSWloader UEFI", 0 },
        { tr(STR_CHK_XHCI), gSys.xhci_1msi ? L"OK (1 MSI)" : tr(STR_VAL_CHECK_MSI), gSys.xhci_1msi ? 0 : 1 },
        { tr(STR_CHK_CKS),  gSys.cks ? L"CKS 2026" : tr(STR_VAL_MISSING), gSys.cks ? 0 : 1 }
    };
    for (int i = 0, ry = gL.top + S(44); i < 3; i++, ry += S(48)) {
        COLORREF cc = (lrows[i].lvl == 2) ? C_BAD : (lrows[i].lvl == 1) ? C_WARN : C_OK;
        smooth(dc, gL.left + S(14), ry + S(5), S(7), 1, cc, C_SUBCARD);
        text_xy(dc, fBld, C_TEXT, gL.left + S(29), ry, cardW - S(42), lrows[i].n);
        text_xy(dc, fTxt, C_SUB,  gL.left + S(29), ry + S(19), cardW - S(42), lrows[i].d);
    }

    int drvOk = (inst_lvl == 0 ? 1 : 0) + (tgt_lvl == 0 ? 1 : 0) + ((gMon.active && gMon.state == 4) ? 0 : 1);
    wchar_t drvCnt[24]; swprintf(drvCnt, 24, L"%d/3 OK", drvOk);
    text_xy(dc, fSec, C_BODY, gR.left + S(14), gR.top + S(12), S(140), tr(STR_GRP_STORAGE));
    text_right(dc, fTxt, drvOk == 3 ? C_OK : (inst_lvl == 2 || tgt_lvl == 2 ? C_BAD : C_WARN), gR.right - S(84), gR.top + S(13), S(70), drvCnt);
    struct { const wchar_t *n; const wchar_t *d; int lvl; } rrows[3] = {
        { tr(STR_CHK_INST_DRV), inst_det, inst_lvl },
        { tr(STR_CHK_TGT_DRV),  tgt_det,  tgt_lvl },
        { tr(STR_CHK_MON_ACT),  gMon.active ? tr(STR_MON_ACTIVE) : tr(STR_MON_WAIT_LOG), gMon.active && gMon.state == 4 ? 2 : 0 }
    };
    for (int i = 0, ry = gR.top + S(44); i < 3; i++, ry += S(48)) {
        COLORREF cc = (rrows[i].lvl == 2) ? C_BAD : (rrows[i].lvl == 1) ? C_WARN : C_OK;
        smooth(dc, gR.left + S(14), ry + S(5), S(7), 1, cc, C_SUBCARD);
        text_xy(dc, fBld, i == 2 ? C_BLUE_LIGHT : C_TEXT, gR.left + S(29), ry, cardW - S(42), rrows[i].n);
        text_xy(dc, fTxt, C_SUB,  gR.left + S(29), ry + S(19), cardW - S(42), rrows[i].d);
        if (i == 2) {
            gRcHealthAct.left = gR.left + S(14); gRcHealthAct.top = ry;
            gRcHealthAct.right = gR.right - S(14); gRcHealthAct.bottom = ry + S(38);
            gHasHealthAct = 1;
        }
    }

    DeleteObject(fHead); DeleteObject(fSec); DeleteObject(fBld); DeleteObject(fTxt);
}

static void paint_tab_monitor(HDC dc, int w, int h)
{
    HFONT fHead = font(21, 600), fSec = font(13, 600), fFVal = font(16, 600), fBld = font(13, 600), fTxt = font(12, 400), fMin = font(11, 400);
    int x = S(SIDE_W) + S(26), cw = w - x - S(26);
    gHasMonZip = 0;

    text_xy(dc, fHead, C_TEXT, x, S(20), S(240), tr(STR_TAB_MON));

    if (!gMon.active) {
        RECT c1 = { x, S(64), x + cw, S(162) };
        draw_round_rect(dc, c1, 8, C_CARD, C_EDGE);
        smooth(dc, x + S(18), c1.top + S(21), S(8), 1, C_BLUE, C_CARD);
        text_xy(dc, fBld, C_TEXT, x + S(34), c1.top + S(16), cw - S(52), tr(STR_MON_WAIT_HEAD));
        RECT rs = { x + S(34), c1.top + S(42), x + cw - S(20), c1.bottom - S(14) };
        text_box(dc, fTxt, C_SUB, rs, DT_LEFT | DT_WORDBREAK, tr(STR_MON_WAIT_SUB));
    } else {
        COLORREF stc = (gMon.state == 4) ? C_BAD : (gMon.state == 3) ? C_WARN : (gMon.state == 2) ? C_BLUE : C_OK;
        PswStrId sid = (gMon.state == 4) ? STR_MON_STALL : (gMon.state == 3) ? STR_MON_SLOW : (gMon.state == 2) ? STR_MON_FINAL : STR_MON_ACTIVE;
        text_right(dc, fTxt, C_BODY, w - S(26) - S(290), S(26), S(290), tr(sid));
        smooth(dc, w - S(26) - S(302), S(31), S(7), 1, stc, C_BG);
        if (gMon.state == 4 && gVolCount > 0 && !gZipBusy) {
            gRcMonZip.left = w - S(26) - S(156); gRcMonZip.top = S(62);
            gRcMonZip.right = w - S(26); gRcMonZip.bottom = S(92);
            gHasMonZip = 1;
            draw_round_rect(dc, gRcMonZip, 6, C_BTN, C_BTN_BDR);
            text_box(dc, fTxt, C_TEXT, gRcMonZip, DT_CENTER | DT_VCENTER | DT_SINGLELINE, tr(STR_ZIP_CREATE));
        }

        RECT rF = { x, S(62), x + cw, S(126) };
        draw_round_rect(dc, rF, 8, C_CARD, C_EDGE);
        wchar_t kv[4][48];
        swprintf(kv[0], 48, L"%.2f GB", (double)gMon.written_bytes / (1024.0 * 1024.0 * 1024.0));
        swprintf(kv[1], 48, L"%.0f MB/s", gMon.inst_mbs > 0.5 ? gMon.inst_mbs : gMon.avg_mbs);
        lstrcpynW(kv[2], tr(gMon.finalizing ? STR_PHASE_FINAL : STR_PHASE_COPY), 48);
        swprintf(kv[3], 48, L"%02d:%02d", gMon.elapsed_sec / 60, gMon.elapsed_sec % 60);
        const PswStrId kl[4] = { STR_MON_WRITTEN, STR_MON_SPEED, STR_MON_PHASE, STR_MON_ELAPSED };
        int fwcol = cw / 4;
        for (int i = 0; i < 4; i++) {
            int fx = x + i * fwcol;
            if (i > 0) fill(dc, fx, rF.top + S(12), 1, S(40), C_DIV);
            text_xy(dc, fMin, C_SUB, fx + S(14), rF.top + S(10), fwcol - S(20), tr(kl[i]));
            text_xy(dc, i == 2 ? fBld : fFVal, C_TEXT, fx + S(14), rF.top + S(29), fwcol - S(20), kv[i]);
        }

        RECT cG = { x, S(138), x + cw, S(316) };
        draw_round_rect(dc, cG, 8, C_CARD, C_EDGE);
        text_xy(dc, fSec, C_BODY, cG.left + S(16), cG.top + S(12), S(280), tr(STR_MON_GRAPH_CAP));

        RECT gIn = { cG.left + S(16), cG.top + S(36), cG.right - S(16), cG.bottom - S(28) };
        draw_round_rect(dc, gIn, 6, C_CARD_IN, C_EDGE);
        int gx = gIn.left + S(8), gy = gIn.top + S(10), gw = (gIn.right - gIn.left) - S(16), gh = (gIn.bottom - gIn.top) - S(20);
        fill(dc, gx, gy + gh / 2, gw, 1, C_GRID);
        fill(dc, gx, gy + gh, gw, 1, C_GRID);

        int maxv = 100;
        for (int i = 0; i < MON_HIST; i++) if (gMon.hist_mbs[i] > maxv) maxv = gMon.hist_mbs[i];
        POINT pts[MON_HIST + 2]; int npts = 0;
        for (int i = 0; i < MON_HIST; i++) {
            int idx = (gMon.hist_pos + i) % MON_HIST;
            int v = gMon.hist_mbs[idx];
            if (v <= 0 && npts == 0) continue;
            int px = gx + (i * gw) / (MON_HIST - 1);
            int py = gy + gh - (int)((double)v / (double)maxv * (double)gh);
            if (py < gy) py = gy;
            if (py > gy + gh) py = gy + gh;
            pts[npts].x = px; pts[npts].y = py; npts++;
        }
        if (npts >= 2) {
            POINT poly[MON_HIST + 4];
            poly[0].x = pts[0].x; poly[0].y = gy + gh;
            for (int i = 0; i < npts; i++) poly[i + 1] = pts[i];
            poly[npts + 1].x = pts[npts - 1].x; poly[npts + 1].y = gy + gh;
            HBRUSH fa = CreateSolidBrush(C_GRAPH_A);
            HPEN np = (HPEN)GetStockObject(NULL_PEN);
            HGDIOBJ ob = SelectObject(dc, fa), op = SelectObject(dc, np);
            Polygon(dc, poly, npts + 2);
            SelectObject(dc, ob); SelectObject(dc, op); DeleteObject(fa);

            HPEN lp = CreatePen(PS_SOLID, S(2), C_BLUE);
            op = SelectObject(dc, lp);
            Polyline(dc, pts, npts);
            SelectObject(dc, op); DeleteObject(lp);
        }
        wchar_t gscale[48]; swprintf(gscale, 48, tr(STR_MON_GRAPH_AXIS), maxv);
        text_right(dc, fMin, C_MUTED, cG.right - S(180), cG.bottom - S(21), S(164), gscale);

        RECT cL = { x, S(328), x + cw, h - S(22) };
        draw_round_rect(dc, cL, 8, C_CARD, C_EDGE);
        text_xy(dc, fSec, C_BODY, cL.left + S(16), cL.top + S(12), cw - S(32), tr(STR_MON_LOG_CARD));
        int ly = cL.top + S(38);
        int start = gMon.log_count > 4 ? gMon.log_count - 4 : 0;
        for (int i = start; i < gMon.log_count; i++, ly += S(30)) {
            if (i > start) fill(dc, cL.left + S(16), ly - S(7), cw - S(32), 1, C_DIV);
            text_xy(dc, fTxt, i == gMon.log_count - 1 ? C_TEXT : C_SUB, cL.left + S(16), ly, cw - S(32), gMon.log_lines[i]);
        }
    }

    DeleteObject(fHead); DeleteObject(fSec); DeleteObject(fFVal); DeleteObject(fBld); DeleteObject(fTxt); DeleteObject(fMin);
}

static void paint_tab_tools(HDC dc, int w, int h)
{
    (void)h;
    HFONT fHead = font(21, 600), fBld = font(13, 600), fSub = font(12, 400), fBtn = font(12, 600), fPill = font(11, 600), fMin = font(11, 400);
    int x = S(SIDE_W) + S(26), cw = w - x - S(26);

    text_xy(dc, fHead, C_TEXT, x, S(20), S(240), tr(STR_TAB_TOOLS));

    /* Primary settings card: ONLY everyday safe settings (Language + Anonymous Diagnostics) */
    RECT cGen = { x, S(60), x + cw, S(204) };
    draw_round_rect(dc, cGen, 8, C_CARD, C_EDGE);
    gHasToolsLang = 1;
    gHasToolsDiag = 1;
    gHasToolsAdv = 1;

    /* Row 1: Language */
    int ry = cGen.top;
    int pw = S(54), ph = S(30), pgap = S(4);
    int px0 = (x + cw - S(18)) - (LANG_COUNT * pw + (LANG_COUNT - 1) * pgap);
    text_xy(dc, fBld, C_TEXT, x + S(18), ry + S(15), S(180), tr(STR_TOOLS_LANG_TITLE));
    text_xy(dc, fSub, C_SUB,  x + S(18), ry + S(36), px0 - x - S(28), tr(STR_TOOLS_LANG_DESC));
    for (int i = 0; i < LANG_COUNT; i++) {
        int px = px0 + i * (pw + pgap);
        RECT rp = { px, ry + S(21), px + pw, ry + S(21) + ph };
        gRcToolsLang[i] = rp;
        int sel = ((int)gLang == i), hov = (gHoverId == (610 + i));
        COLORREF pbg = sel ? C_SEL_BG : (hov ? C_BTN_HOV : C_SUBCARD);
        COLORREF pbd = sel ? C_BLUE : C_BTN_BDR;
        draw_round_rect_thick(dc, rp, 6, pbg, pbd, sel ? 2 : 1);
        draw_flag(dc, i, px + S(7), rp.top + S(8), S(19), S(13), pbg);
        RECT rt = { px + S(30), rp.top, rp.right - S(2), rp.bottom };
        const wchar_t *code = (i == LANG_ZH && gHasCjkGlyphs > 0) ? L"\x4E2D\x6587" : kLangBadges[i];
        text_box(dc, fPill, C_TEXT, rt, DT_LEFT | DT_VCENTER | DT_SINGLELINE, code);
    }

    /* Row 2: Share anonymous diagnostics */
    ry += S(72);
    fill(dc, x + S(18), ry, cw - S(36), 1, C_DIV);
    text_xy(dc, fBld, C_TEXT, x + S(18), ry + S(15), S(360), tr(STR_TOOLS_DIAG_TITLE));
    text_xy(dc, fSub, C_SUB,  x + S(18), ry + S(36), cw - S(150), tr(STR_TOOLS_DIAG_DESC));

    gRcToolsDiag.right = x + cw - S(18); gRcToolsDiag.left = gRcToolsDiag.right - S(96);
    gRcToolsDiag.top = ry + S(20); gRcToolsDiag.bottom = ry + S(50);
    draw_round_rect(dc, gRcToolsDiag, 6,
                    gShareDiag ? (gHoverId == 604 ? C_BLUE_H : C_BLUE) : (gHoverId == 604 ? C_BTN_HOV : C_BTN),
                    gShareDiag ? C_BLUE : C_BTN_BDR);
    text_box(dc, fBtn, gShareDiag ? RGB(0xFF, 0xFF, 0xFF) : C_TEXT, gRcToolsDiag,
             DT_CENTER | DT_VCENTER | DT_SINGLELINE, tr(gShareDiag ? STR_TOOLS_DIAG_ON : STR_TOOLS_DIAG_OFF));

    /* Collapsible Advanced section (tucked away by default so casual users aren't tempted) */
    int advY = S(222);
    RECT rAdvHdr = { x, advY, x + cw, advY + S(38) };
    gRcToolsAdv = rAdvHdr;
    draw_round_rect(dc, rAdvHdr, 6, gHoverId == 605 ? C_CARD : C_SUBCARD, C_EDGE);
    wchar_t advLbl[64];
    swprintf(advLbl, 64, L"%ls  %ls", gToolsAdv ? L"\x25BE" : L"\x25B8", tr(STR_TOOLS_ADV_TITLE));
    text_xy(dc, fSub, gToolsAdv ? C_TEXT : C_BODY, rAdvHdr.left + S(14), rAdvHdr.top + S(10), S(180), advLbl);
    text_right(dc, fMin, C_MUTED, rAdvHdr.right - S(260), rAdvHdr.top + S(11), S(246), tr(STR_TOOLS_ADV_HINT));

    if (gToolsAdv) {
        gHasToolsVol = (gVolCount > 0);
        gHasToolsZip = (gVolCount > 0 && !gZipBusy);
        gHasToolsBot = (!gBotBusy);
        gHasToolsCks = (!gCksBusy);

        RECT cAdv = { x, advY + S(44), x + cw, advY + S(44) + S(246) };
        draw_round_rect(dc, cAdv, 8, C_SUBCARD, C_EDGE);
        int ay = cAdv.top;
        int aRow = S(82);

        /* Adv Row 1: Support ZIP (quiet secondary buttons) */
        text_xy(dc, fBld, C_BODY, x + S(18), ay + S(11), S(240), tr(STR_TOOLS_ZIP_TITLE));
        RECT rzd = { x + S(18), ay + S(31), x + cw - S(288), ay + S(59) };
        text_box(dc, fMin, C_SUB, rzd, DT_LEFT | DT_WORDBREAK, tr(STR_TOOLS_ZIP_DESC));
        if (gZipStatus[0]) text_xy(dc, fMin, gZipOk == 0 ? C_BAD : C_BODY, x + S(18), ay + S(60), cw - S(288), gZipStatus);

        gRcToolsZip.right = x + cw - S(16); gRcToolsZip.left = gRcToolsZip.right - S(138);
        gRcToolsZip.top = ay + S(24); gRcToolsZip.bottom = ay + S(54);
        draw_round_rect(dc, gRcToolsZip, 6, gZipBusy ? C_SUBCARD : (gHoverId == 601 ? C_BTN_HOV : C_BTN), C_BTN_BDR);
        text_box(dc, fSub, C_TEXT, gRcToolsZip, DT_CENTER | DT_VCENTER | DT_SINGLELINE,
                 gZipBusy ? L"..." : tr(STR_ZIP_BTN_SHORT));

        gRcToolsVol.right = gRcToolsZip.left - S(8); gRcToolsVol.left = gRcToolsVol.right - S(112);
        gRcToolsVol.top = ay + S(24); gRcToolsVol.bottom = ay + S(54);
        wchar_t vl[48];
        lstrcpynW(vl, tr(STR_VAL_NO_DRIVE), 48);
        if (gVolCount > 0) {
            PswVolInfo *v = &gVols[gZipVolIdx % gVolCount];
            swprintf(vl, 48, L"%lc: %ls (%.0fG)", v->letter, v->fs, (double)v->free_mb / 1024.0);
        }
        draw_round_rect(dc, gRcToolsVol, 6, gHoverId == 600 ? C_BTN_HOV : C_BTN, C_BTN_BDR);
        text_box(dc, fMin, C_BODY, gRcToolsVol, DT_CENTER | DT_VCENTER | DT_SINGLELINE, vl);

        /* Adv Row 2: Safe USB BOT / Native UASP toggle */
        ay += aRow;
        fill(dc, x + S(18), ay, cw - S(36), 1, C_DIV);
        text_xy(dc, fBld, C_BODY, x + S(18), ay + S(11), S(320), tr(STR_TOOLS_BOT_TITLE));
        RECT rbd = { x + S(18), ay + S(31), x + cw - S(140), ay + S(59) };
        text_box(dc, fMin, C_SUB, rbd, DT_LEFT | DT_WORDBREAK, tr(STR_TOOLS_BOT_DESC));
        if (gBotStatus[0]) text_xy(dc, fMin, gBotOk == 0 ? C_BAD : (gBotOk == 1 ? C_OK : C_BODY), x + S(18), ay + S(60), cw - S(156), gBotStatus);

        gRcToolsBot.right = x + cw - S(16); gRcToolsBot.left = gRcToolsBot.right - S(110);
        gRcToolsBot.top = ay + S(24); gRcToolsBot.bottom = ay + S(54);
        draw_round_rect(dc, gRcToolsBot, 6, gBotBusy ? C_SUBCARD : (gHoverId == 603 ? C_BTN_HOV : C_BTN), C_BTN_BDR);
        text_box(dc, fSub, C_TEXT, gRcToolsBot, DT_CENTER | DT_VCENTER | DT_SINGLELINE,
                 gBotBusy ? L"..." : tr(STR_TOOLS_BOT_BTN));

        /* Adv Row 3: Offline Secure Boot + CKS activation */
        ay += aRow;
        fill(dc, x + S(18), ay, cw - S(36), 1, C_DIV);
        text_xy(dc, fBld, C_BODY, x + S(18), ay + S(11), S(320), tr(STR_TOOLS_CKS_TITLE));
        RECT rcd = { x + S(18), ay + S(31), x + cw - S(140), ay + S(59) };
        text_box(dc, fMin, C_SUB, rcd, DT_LEFT | DT_WORDBREAK, tr(STR_TOOLS_CKS_DESC));
        if (gCksStatus[0]) text_xy(dc, fMin, gCksOk == 0 ? C_BAD : (gCksOk == 1 ? C_OK : C_BODY), x + S(18), ay + S(60), cw - S(156), gCksStatus);

        gRcToolsCks.right = x + cw - S(16); gRcToolsCks.left = gRcToolsCks.right - S(110);
        gRcToolsCks.top = ay + S(24); gRcToolsCks.bottom = ay + S(54);
        draw_round_rect(dc, gRcToolsCks, 6, gCksBusy ? C_SUBCARD : (gHoverId == 602 ? C_BTN_HOV : C_BTN), C_BTN_BDR);
        text_box(dc, fSub, C_TEXT, gRcToolsCks, DT_CENTER | DT_VCENTER | DT_SINGLELINE,
                 gCksBusy ? L"..." : tr(STR_TOOLS_CKS_BTN));
    }

    DeleteObject(fHead); DeleteObject(fBld); DeleteObject(fSub); DeleteObject(fBtn); DeleteObject(fPill); DeleteObject(fMin);
}

static void paint_compact(HDC dc, int w, int h)
{
    HFONT fBld = font(13, 600), fSub = font(11, 400), fBtn = font(12, 400);
    fill(dc, 0, 0, w, h, C_SIDE);
    smooth(dc, S(14), (h - S(24)) / 2, S(24), 0, C_BLUE, C_SIDE);

    COLORREF scol; const wchar_t *stxt;
    compute_overall_health(&scol, &stxt);

    wchar_t line1[96], line2[96];
    COLORREF dotCol = scol;
    COLORREF line2Col = (scol == C_OK ? C_SUB : C_BODY);
    if (gMon.active) {
        lstrcpynW(line1, tr(STR_INSTALL_HEAD), 96);
        swprintf(line2, 96, L"%.2f GB  \x00B7  %.0f MB/s  \x00B7  %02d:%02d",
                 (double)gMon.written_bytes / (1024.0 * 1024.0 * 1024.0),
                 gMon.inst_mbs > 0.5 ? gMon.inst_mbs : gMon.avg_mbs,
                 gMon.elapsed_sec / 60, gMon.elapsed_sec % 60);
        dotCol = (gMon.state == 4) ? C_BAD : (gMon.state == 3) ? C_WARN : C_BLUE;
    } else {
        lstrcpynW(line1, tr(STR_WELCOME_HEAD), 96);
        if (scol == C_BAD) {
            lstrcpynW(line2, tr(STR_COMPACT_PROB), 96);
        } else if (scol == C_WARN) {
            lstrcpynW(line2, tr(STR_COMPACT_WARN), 96);
        } else if (gDone || gEnded) {
            lstrcpynW(line2, tr(STR_WELCOME_SUB), 96);
        } else {
            lstrcpynW(line2, tr(STR_FOOT_WAIT), 96);
            dotCol = C_BLUE;
        }
    }

    int tx = S(48), tw = w - S(156);
    text_xy(dc, fBld, C_TEXT, tx, S(10), tw, line1);
    smooth(dc, tx, S(34), S(6), 1, dotCol, C_SIDE);
    text_xy(dc, fSub, line2Col, tx + S(11), S(29), tw - S(11), line2);

    gRcExpand.right = w - S(12); gRcExpand.left = gRcExpand.right - S(86);
    gRcExpand.top = S(13); gRcExpand.bottom = h - S(13);
    draw_round_rect(dc, gRcExpand, 6, gHoverId == 302 ? C_BTN_HOV : C_BTN, C_BTN_BDR);
    text_box(dc, fBtn, C_TEXT, gRcExpand, DT_CENTER | DT_VCENTER | DT_SINGLELINE, tr(STR_EXPAND_BTN));

    if (gMon.active) {
        int barH = S(3);
        fill(dc, 1, h - barH - 1, w - 2, barH, C_DIV);
        double pct = gMon.finalizing ? 1.0 : ((double)gMon.written_bytes / (18.0 * 1024.0 * 1024.0 * 1024.0));
        if (pct < 0.03) pct = 0.03;
        if (!gMon.finalizing && pct > 0.96) pct = 0.96;
        int fw = (int)((double)(w - 2) * pct);
        if (fw > 0) fill(dc, 1, h - barH - 1, fw, barH, (gMon.state == 4) ? C_BAD : (gMon.state == 3 ? C_WARN : C_BLUE));
    }

    HBRUSH eb = CreateSolidBrush(C_EDGE); RECT rf = { 0, 0, w, h }; FrameRect(dc, &rf, eb); DeleteObject(eb);
    DeleteObject(fBld); DeleteObject(fSub); DeleteObject(fBtn);
}

static void paint(HDC dc, int w, int h)
{
    gHasStatusLink = gHasOverviewMon = gHasHealthAct = gHasMonZip = 0;
    gHasToolsVol = gHasToolsZip = gHasToolsCks = gHasToolsBot = gHasToolsDiag = gHasToolsAdv = gHasToolsLang = 0;
    if (gFull) {
        if (gLangScreen)          paint_lang_picker(dc, w, h);
        else if (gCompatScreen)   paint_compat_warning(dc, w, h);
        else if (gDiagScreen)     paint_diag_prompt(dc, w, h);
        else if (gSmoothScreen)   paint_smooth_prompt(dc, w, h);
        else if (gNoTargetScreen) paint_notarget_screen(dc, w, h);
        else                      paint_full_status(dc, w, h);
        return;
    }
    if (gCompact) {
        paint_compact(dc, w, h);
        return;
    }
    paint_sidebar_and_canvas(dc, w, h);
    if (gTab == TAB_OVERVIEW)    paint_tab_overview(dc, w, h);
    else if (gTab == TAB_HEALTH) paint_tab_health(dc, w, h);
    else if (gTab == TAB_MON)    paint_tab_monitor(dc, w, h);
    else if (gTab == TAB_TOOLS)  paint_tab_tools(dc, w, h);

    HBRUSH eb = CreateSolidBrush(C_SHELL_EDGE); RECT r = { 0, 0, w, h }; FrameRect(dc, &r, eb); DeleteObject(eb);
}

#ifndef ASFW_ANY
#define ASFW_ANY ((DWORD)-1)
#endif

static void force_foreground(HWND target)
{
    if (!target || !IsWindow(target)) return;
    AllowSetForegroundWindow(ASFW_ANY);
    HWND fg = GetForegroundWindow();
    DWORD curTid = GetCurrentThreadId();
    DWORD fgTid = fg ? GetWindowThreadProcessId(fg, NULL) : 0;
    DWORD tgtTid = GetWindowThreadProcessId(target, NULL);
    int attFg = (fgTid && fgTid != curTid) ? AttachThreadInput(curTid, fgTid, TRUE) : 0;
    int attTg = (tgtTid && tgtTid != curTid && tgtTid != fgTid) ? AttachThreadInput(curTid, tgtTid, TRUE) : 0;

    ShowWindow(target, IsIconic(target) ? SW_RESTORE : SW_SHOW);
    BringWindowToTop(target);
    SetForegroundWindow(target);
    if (tgtTid == curTid) { SetActiveWindow(target); SetFocus(target); }

    if (attTg) AttachThreadInput(curTid, tgtTid, FALSE);
    if (attFg) AttachThreadInput(curTid, fgTid, FALSE);

    if (GetForegroundWindow() != target) {
        keybd_event(VK_MENU, 0, KEYEVENTF_EXTENDEDKEY, 0);
        keybd_event(VK_MENU, 0, KEYEVENTF_EXTENDEDKEY | KEYEVENTF_KEYUP, 0);
        SetForegroundWindow(target);
        BringWindowToTop(target);
        if (tgtTid == curTid) { SetActiveWindow(target); SetFocus(target); }
    }
}

typedef struct {
    HWND  self;
    HWND  best;
    int   bestScore;
    DWORD selfPid;
} SetupFindCtx;

static BOOL CALLBACK enum_setup_win_cb(HWND hw, LPARAM lp)
{
    SetupFindCtx *ctx = (SetupFindCtx *)lp;
    if (!hw || hw == ctx->self || !IsWindowVisible(hw)) return TRUE;
    DWORD pid = 0; GetWindowThreadProcessId(hw, &pid);
    if (pid == ctx->selfPid) return TRUE;
    RECT rc; if (!GetWindowRect(hw, &rc)) return TRUE;
    if ((rc.right - rc.left) < 100 || (rc.bottom - rc.top) < 60) return TRUE;

    wchar_t cls[64] = L""; GetClassNameW(hw, cls, 64);
    if (!lstrcmpiW(cls, L"ConsoleWindowClass") || !lstrcmpiW(cls, L"Shell_TrayWnd") ||
        !lstrcmpiW(cls, L"Progman") || !lstrcmpiW(cls, L"WorkerW") ||
        !lstrcmpiW(cls, L"tooltips_class32") || !lstrcmpiW(cls, L"IME") ||
        !lstrcmpiW(cls, L"MSCTFIME UI")) {
        return TRUE;
    }

    wchar_t title[160] = L"", low[160] = L"";
    GetWindowTextW(hw, title, 160);
    for (int i = 0; title[i] && i < 159; i++) { low[i] = (wchar_t)towlower(title[i]); low[i + 1] = 0; }

    int score = 1;
    if (wcsstr(low, L"setup") || wcsstr(low, L"windows") || (!lstrcmpW(cls, L"#32770") && title[0])) score = 3;
    if (score > ctx->bestScore) { ctx->bestScore = score; ctx->best = hw; }
    return TRUE;
}

static int focus_windows_setup(HWND self)
{
    SetupFindCtx ctx = { self, NULL, 0, GetCurrentProcessId() };
    EnumWindows(enum_setup_win_cb, (LPARAM)&ctx);
    if (!ctx.best) return 0;
    force_foreground(ctx.best);
    return 1;
}

static int gWasMode = -1;
static void fit(HWND hw)
{
    int wantMode = gFull ? (gLangScreen ? 3 : (gCompatScreen ? 4 : (gDiagScreen ? 5 : (gSmoothScreen ? 7 : (gNoTargetScreen ? 6 : 1))))) : (gCompact ? 2 : 0);
    if (gWasMode == wantMode) return;
    gWasMode = wantMode;
    if (gFull) {
        int interactive = (gLangScreen || gCompatScreen || gDiagScreen || gSmoothScreen || gNoTargetScreen);
        SetWindowPos(hw, HWND_TOPMOST, 0, 0, GetSystemMetrics(SM_CXSCREEN), GetSystemMetrics(SM_CYSCREEN),
                     interactive ? SWP_SHOWWINDOW : SWP_NOACTIVATE);
        if (interactive) force_foreground(hw);
        return;
    }
    RECT wa; SystemParametersInfoW(SPI_GETWORKAREA, 0, &wa, 0);
    int ww = gCompact ? S(WC) : S(W0);
    int hh = gCompact ? S(HC) : S(H0);
    if (ww > (wa.right - wa.left) - S(20)) ww = (wa.right - wa.left) - S(20);
    if (hh > (wa.bottom - wa.top) - S(20)) hh = (wa.bottom - wa.top) - S(20);
    SetWindowPos(hw, HWND_TOPMOST, wa.left + S(20), wa.bottom - hh - S(20), ww, hh, SWP_NOACTIVATE);
}

static void confirm_smooth_choice(HWND hw, int enable)
{
    save_smooth_choice(enable);
    gSmoothConfirmed = 1;
    gSmoothScreen = 0;
    if (gNoTargetRequired) {
        gNoTargetScreen = 1;
        gNoTargetBtn = 0;
        gNoTargetShownTick = GetTickCount();
        gFull = 1;
        fit(hw);
        InvalidateRect(hw, NULL, FALSE);
        return;
    }
    gFull = 0;
    fit(hw);
    InvalidateRect(hw, NULL, FALSE);
    gPendingFocusSetup = focus_windows_setup(hw) ? 0 : 20;
}

static void confirm_diag_choice(HWND hw, int keep_on)
{
    save_diag_choice(keep_on);
    gDiagConfirmed = 1;
    gDiagScreen = 0;
    if (!gSmoothConfirmed) {
        gSmoothScreen = 1;
        gSmoothBtn = 1;
        gSmoothShownTick = GetTickCount();
        gFull = 1;
        fit(hw);
        InvalidateRect(hw, NULL, FALSE);
        return;
    }
    if (gNoTargetRequired) {
        gNoTargetScreen = 1;
        gNoTargetBtn = 0;
        gNoTargetShownTick = GetTickCount();
        gFull = 1;
        fit(hw);
        InvalidateRect(hw, NULL, FALSE);
        return;
    }
    gFull = 0;
    fit(hw);
    InvalidateRect(hw, NULL, FALSE);
    gPendingFocusSetup = focus_windows_setup(hw) ? 0 : 20;
}

static void confirm_lang_picker(HWND hw)
{
    save_lang_choice(gLang);
    gLangConfirmed = 1; gLangScreen = 0;
    if (gCompatRequired && !gCompatConfirmed) {
        gCompatScreen = 1;
        gCompatBtn = 1;
        gCompatShownTick = GetTickCount();
        gFull = 1;
        fit(hw);
        InvalidateRect(hw, NULL, FALSE);
        return;
    }
    if (!gDiagConfirmed) {
        gDiagScreen = 1;
        gDiagBtn = 0;
        gDiagShownTick = GetTickCount();
        gFull = 1;
        fit(hw);
        InvalidateRect(hw, NULL, FALSE);
        return;
    }
    if (gNoTargetRequired) {
        gNoTargetScreen = 1;
        gNoTargetBtn = 0;
        gNoTargetShownTick = GetTickCount();
        gFull = 1;
        fit(hw);
        InvalidateRect(hw, NULL, FALSE);
        return;
    }
    gFull = 0;
    fit(hw);
    InvalidateRect(hw, NULL, FALSE);
    gPendingFocusSetup = focus_windows_setup(hw) ? 0 : 20;
}

static void confirm_compat_continue(HWND hw)
{
    gCompatConfirmed = 1;
    gCompatScreen = 0;
    gWarn = 1;
    if (!gDiagConfirmed) {
        gDiagScreen = 1;
        gDiagBtn = 0;
        gDiagShownTick = GetTickCount();
        gFull = 1;
        fit(hw);
        InvalidateRect(hw, NULL, FALSE);
        return;
    }
    if (gNoTargetRequired) {
        gNoTargetScreen = 1;
        gNoTargetBtn = 0;
        gNoTargetShownTick = GetTickCount();
        gFull = 1;
        fit(hw);
        InvalidateRect(hw, NULL, FALSE);
        return;
    }
    gFull = 0;
    fit(hw);
    InvalidateRect(hw, NULL, FALSE);
    gPendingFocusSetup = focus_windows_setup(hw) ? 0 : 20;
}

static void trigger_compat_shutdown(HWND hw)
{
    gCompatScreen = 0;
    gCompatShuttingDown = 1;
    gFull = 1;
    fit(hw);
    InvalidateRect(hw, NULL, FALSE);
    STARTUPINFOW si; PROCESS_INFORMATION pi;
    ZeroMemory(&si, sizeof si); ZeroMemory(&pi, sizeof pi);
    si.cb = sizeof si;
    wchar_t cmd[MAX_PATH] = L"\"X:\\PSW\\pswsvc.exe\" shutdown";
    if (CreateProcessW(L"X:\\PSW\\pswsvc.exe", cmd, NULL, NULL, FALSE,
                       DETACHED_PROCESS | CREATE_NEW_PROCESS_GROUP | CREATE_NO_WINDOW,
                       NULL, L"X:\\", &si, &pi)) {
        CloseHandle(pi.hThread); CloseHandle(pi.hProcess);
        return;
    }
    if (gStickLetter >= L'C' && gStickLetter <= L'Z') {
        wchar_t exe[MAX_PATH], scmd[MAX_PATH + 32];
        swprintf(exe, MAX_PATH, L"%lc:\\PSW\\pswsvc.exe", gStickLetter);
        swprintf(scmd, MAX_PATH + 32, L"\"%ls\" shutdown", exe);
        if (CreateProcessW(exe, scmd, NULL, NULL, FALSE,
                           DETACHED_PROCESS | CREATE_NEW_PROCESS_GROUP | CREATE_NO_WINDOW,
                           NULL, L"X:\\", &si, &pi)) {
            CloseHandle(pi.hThread); CloseHandle(pi.hProcess);
            return;
        }
    }
    wchar_t wpe[] = L"X:\\Windows\\System32\\wpeutil.exe shutdown";
    if (CreateProcessW(L"X:\\Windows\\System32\\wpeutil.exe", wpe, NULL, NULL, FALSE,
                       DETACHED_PROCESS | CREATE_NEW_PROCESS_GROUP | CREATE_NO_WINDOW,
                       NULL, L"X:\\", &si, &pi)) {
        CloseHandle(pi.hThread); CloseHandle(pi.hProcess);
    }
}

static int pt_in(RECT r, int x, int y) { POINT p = { x, y }; return PtInRect(&r, p); }

static int hit_test_id(int x, int y)
{
    if (gFull && gLangScreen) {
        for (int i = 0; i < LANG_COUNT; i++) if (pt_in(gRcLangCards[i], x, y)) return 100 + i;
        if (pt_in(gRcLangContinue, x, y)) return 200;
        return 0;
    }
    if (gFull && gCompatScreen) {
        if (pt_in(gRcCompatCont, x, y)) return 210;
        if (pt_in(gRcCompatCancel, x, y)) return 211;
        return 0;
    }
    if (gFull && gDiagScreen) {
        if (pt_in(gRcDiagKeep, x, y)) return 220;
        if (pt_in(gRcDiagOff, x, y)) return 221;
        return 0;
    }
    if (gFull && gSmoothScreen) {
        if (pt_in(gRcSmoothOn, x, y)) return 240;
        if (pt_in(gRcSmoothOff, x, y)) return 241;
        return 0;
    }
    if (gFull && gNoTargetScreen) {
        if (!is_notarget_scanning() && pt_in(gRcNoTgtRescan, x, y)) return 230;
        if (pt_in(gRcNoTgtShut, x, y)) return 231;
        if (pt_in(gRcNoTgtCont, x, y)) return 232;
        return 0;
    }
    if (gFull) return 0;
    if (gCompact) return pt_in(gRcExpand, x, y) ? 302 : 0;
    if (pt_in(gRcCompactBtn, x, y)) return 301;
    for (int i = 0; i < TAB_COUNT; i++) if (pt_in(gRcTabs[i], x, y)) return 400 + i;
    if (gTab == TAB_OVERVIEW) {
        if (gHasStatusLink && pt_in(gRcStatusLink, x, y)) return 400 + TAB_HEALTH;
        if (gHasOverviewMon && pt_in(gRcOverviewMon, x, y)) return 400 + TAB_MON;
    }
    if (gTab == TAB_HEALTH) {
        if (gHasHealthAct && pt_in(gRcHealthAct, x, y)) return 400 + TAB_MON;
    }
    if (gTab == TAB_MON && gHasMonZip && pt_in(gRcMonZip, x, y)) return 503;
    if (gTab == TAB_TOOLS) {
        if (gHasToolsAdv && pt_in(gRcToolsAdv, x, y)) return 605;
        if (gHasToolsVol && pt_in(gRcToolsVol, x, y)) return 600;
        if (gHasToolsZip && pt_in(gRcToolsZip, x, y)) return 601;
        if (gHasToolsCks && pt_in(gRcToolsCks, x, y)) return 602;
        if (gHasToolsBot && pt_in(gRcToolsBot, x, y)) return 603;
        if (gHasToolsDiag && pt_in(gRcToolsDiag, x, y)) return 604;
        if (gHasToolsLang) for (int i = 0; i < LANG_COUNT; i++) if (pt_in(gRcToolsLang[i], x, y)) return 610 + i;
    }
    return 0;
}

static LRESULT CALLBACK proc(HWND hw, UINT msg, WPARAM wp, LPARAM lp)
{
    switch (msg) {
    case WM_TIMER: {
        int dirty = 0;
        if (load_status_file()) { fit(hw); dirty = 1; }
        else if (gFull && !gLangScreen) dirty = 1;

        if (gFull && (gLangScreen || gCompatScreen || gDiagScreen || gSmoothScreen || gNoTargetScreen) && GetForegroundWindow() != hw) force_foreground(hw);
        if (!gFull && gPendingFocusSetup > 0) {
            gPendingFocusSetup--;
            if (focus_windows_setup(hw)) gPendingFocusSetup = 0;
        }

        if (++gPoll % (gMon.active ? 20 : 8) == 0) {
            reload_diag_files();
            scan_writable_vols();
            if (!gMon.active) {
                wchar_t tgt = detect_setup_installing();
                if (tgt) {
                    gInstalling = 1;
                    monitor_begin_target(tgt);
                    if (!gTabAutoSwitched) { gTab = TAB_MON; gTabAutoSwitched = 1; }
                    if (gLangScreen) { save_lang_choice(gLang); gLangConfirmed = 1; gLangScreen = 0; }
                    if (gDiagScreen || !gDiagConfirmed) { save_diag_choice(gShareDiag); gDiagConfirmed = 1; gDiagScreen = 0; }
                    if (gSmoothScreen || !gSmoothConfirmed) confirm_smooth_choice(hw, gEnableSmooth);
                    else fit(hw);
                }
            }
            dirty = 1;
        }
        if (gMon.active) {
            if (monitor_poll() && (gTab == TAB_MON || gTab == TAB_OVERVIEW || gCompact)) dirty = 1;
        }
        if (gZipBusy || gZipOk >= 0 || gCksBusy || gCksOk >= 0 || gBotBusy || gBotOk >= 0) dirty = 1;

        if (gConsole == NULL && gTitle[0]) {
            for (HWND c = FindWindowW(L"ConsoleWindowClass", NULL); c; c = FindWindowExW(NULL, c, L"ConsoleWindowClass", NULL)) {
                wchar_t t[160]; GetWindowTextW(c, t, 160);
                if (wcsstr(t, gTitle)) { gConsole = c; ShowWindow(c, SW_HIDE); break; }
            }
        }
        if (dirty) InvalidateRect(hw, NULL, FALSE);
        if (gClose) DestroyWindow(hw);
        return 0;
    }
    case WM_MOUSEMOVE: {
        int nh = hit_test_id(GET_X_LPARAM(lp), GET_Y_LPARAM(lp));
        if (nh != gHoverId) { gHoverId = nh; InvalidateRect(hw, NULL, FALSE); }
        return 0;
    }
    case WM_LBUTTONUP: {
        gPendingFocusSetup = 0;
        int id = hit_test_id(GET_X_LPARAM(lp), GET_Y_LPARAM(lp));
        if (id >= 100 && id < 100 + LANG_COUNT) {
            gLang = (PswLang)(id - 100); InvalidateRect(hw, NULL, FALSE);
        } else if (id == 200) {
            confirm_lang_picker(hw);
        } else if (id == 210) {
            confirm_compat_continue(hw);
        } else if (id == 211) {
            trigger_compat_shutdown(hw);
        } else if (id == 220) {
            confirm_diag_choice(hw, 1);
        } else if (id == 221) {
            confirm_diag_choice(hw, 0);
        } else if (id == 240) {
            confirm_smooth_choice(hw, 1);
        } else if (id == 241) {
            confirm_smooth_choice(hw, 0);
        } else if (id == 230) {
            write_notarget_action("rescan"); InvalidateRect(hw, NULL, FALSE);
        } else if (id == 231) {
            write_notarget_action("shutdown"); gNoTargetScreen = 0; gNoTargetRequired = 0; trigger_compat_shutdown(hw);
        } else if (id == 232) {
            write_notarget_action("continue"); gNoTargetScreen = 0; gNoTargetRequired = 0; gFull = 0; fit(hw); InvalidateRect(hw, NULL, FALSE); gPendingFocusSetup = focus_windows_setup(hw) ? 0 : 20;
        } else if (id == 301) {
            gCompact = 1; fit(hw); InvalidateRect(hw, NULL, FALSE); focus_windows_setup(hw);
        } else if (id == 302) {
            gCompact = 0; fit(hw); InvalidateRect(hw, NULL, FALSE);
        } else if (id >= 400 && id < 400 + TAB_COUNT) {
            gTab = (PswTab)(id - 400); InvalidateRect(hw, NULL, FALSE);
        } else if (id == 600 && gVolCount > 0) {
            gZipVolIdx = (gZipVolIdx + 1) % gVolCount; InvalidateRect(hw, NULL, FALSE);
        } else if (id == 501 || id == 503 || id == 601) {
            start_supportzip_async(); InvalidateRect(hw, NULL, FALSE);
        } else if (id == 602) {
            start_activatecks_async(); InvalidateRect(hw, NULL, FALSE);
        } else if (id == 603) {
            start_usbbot_async(); InvalidateRect(hw, NULL, FALSE);
        } else if (id == 604) {
            save_diag_choice(!gShareDiag); gDiagConfirmed = 1; InvalidateRect(hw, NULL, FALSE);
        } else if (id == 605) {
            gToolsAdv = !gToolsAdv; InvalidateRect(hw, NULL, FALSE);
        } else if (id >= 610 && id < 610 + LANG_COUNT) {
            gLang = (PswLang)(id - 610); save_lang_choice(gLang); InvalidateRect(hw, NULL, FALSE);
        }
        return 0;
    }
    case WM_LBUTTONDBLCLK: {
        gPendingFocusSetup = 0;
        int id = hit_test_id(GET_X_LPARAM(lp), GET_Y_LPARAM(lp));
        if (id >= 100 && id < 100 + LANG_COUNT) {
            gLang = (PswLang)(id - 100);
            confirm_lang_picker(hw);
        }
        return 0;
    }
    case WM_KEYDOWN: {
        if (gFull && gLangScreen) {
            if (wp == VK_LEFT || wp == VK_UP) {
                gLang = (PswLang)((gLang + LANG_COUNT - 1) % LANG_COUNT); InvalidateRect(hw, NULL, FALSE);
            } else if (wp == VK_RIGHT || wp == VK_DOWN) {
                gLang = (PswLang)((gLang + 1) % LANG_COUNT); InvalidateRect(hw, NULL, FALSE);
            } else if (wp == VK_TAB) {
                int back = (GetKeyState(VK_SHIFT) & 0x8000) != 0;
                gLang = (PswLang)((gLang + (back ? LANG_COUNT - 1 : 1)) % LANG_COUNT);
                InvalidateRect(hw, NULL, FALSE);
            } else if (wp >= '1' && wp <= '5') {
                gLang = (PswLang)(wp - '1'); InvalidateRect(hw, NULL, FALSE);
            } else if (wp >= VK_NUMPAD1 && wp <= VK_NUMPAD5) {
                gLang = (PswLang)(wp - VK_NUMPAD1); InvalidateRect(hw, NULL, FALSE);
            } else if (wp == VK_RETURN || wp == VK_SPACE || wp == VK_ESCAPE) {
                confirm_lang_picker(hw);
            }
        } else if (gFull && gCompatScreen) {
            if (wp == VK_LEFT || wp == VK_UP || wp == VK_RIGHT || wp == VK_DOWN || wp == VK_TAB) {
                gCompatBtn = gCompatBtn ? 0 : 1;
                InvalidateRect(hw, NULL, FALSE);
            } else if (wp == VK_ESCAPE) {
                gCompatBtn = 1;
                InvalidateRect(hw, NULL, FALSE);
                if (GetTickCount() - gCompatShownTick >= 400) trigger_compat_shutdown(hw);
            } else if (wp == VK_RETURN || wp == VK_SPACE) {
                if (GetTickCount() - gCompatShownTick >= 400) {
                    if (gCompatBtn == 0) confirm_compat_continue(hw);
                    else trigger_compat_shutdown(hw);
                }
            }
        } else if (gFull && gDiagScreen) {
            if (wp == VK_LEFT || wp == VK_UP || wp == VK_RIGHT || wp == VK_DOWN || wp == VK_TAB) {
                gDiagBtn = gDiagBtn ? 0 : 1;
                InvalidateRect(hw, NULL, FALSE);
            } else if (wp == VK_ESCAPE) {
                if (GetTickCount() - gDiagShownTick >= 250) confirm_diag_choice(hw, 1);
            } else if (wp == VK_RETURN || wp == VK_SPACE) {
                if (GetTickCount() - gDiagShownTick >= 250) {
                    confirm_diag_choice(hw, gDiagBtn == 0 ? 1 : 0);
                }
            }
        } else if (gFull && gSmoothScreen) {
            if (wp == VK_LEFT || wp == VK_UP || wp == VK_RIGHT || wp == VK_DOWN || wp == VK_TAB) {
                gSmoothBtn = gSmoothBtn ? 0 : 1;
                InvalidateRect(hw, NULL, FALSE);
            } else if (wp == VK_ESCAPE) {
                if (GetTickCount() - gSmoothShownTick >= 250) confirm_smooth_choice(hw, 0);
            } else if (wp == VK_RETURN || wp == VK_SPACE) {
                if (GetTickCount() - gSmoothShownTick >= 250) {
                    confirm_smooth_choice(hw, gSmoothBtn == 0 ? 1 : 0);
                }
            }
        } else if (gFull && gNoTargetScreen) {
            if (wp == VK_LEFT || wp == VK_UP) {
                gNoTargetBtn = (gNoTargetBtn + 2) % 3; InvalidateRect(hw, NULL, FALSE);
            } else if (wp == VK_RIGHT || wp == VK_DOWN || wp == VK_TAB) {
                int back = (wp == VK_TAB && (GetKeyState(VK_SHIFT) & 0x8000) != 0);
                gNoTargetBtn = (gNoTargetBtn + (back ? 2 : 1)) % 3; InvalidateRect(hw, NULL, FALSE);
            } else if (wp == VK_RETURN || wp == VK_SPACE) {
                if (GetTickCount() - gNoTargetShownTick >= 250) {
                    if (gNoTargetBtn == 0 && !is_notarget_scanning()) { write_notarget_action("rescan"); InvalidateRect(hw, NULL, FALSE); }
                    else if (gNoTargetBtn == 1) { write_notarget_action("shutdown"); gNoTargetScreen = 0; gNoTargetRequired = 0; trigger_compat_shutdown(hw); }
                    else if (gNoTargetBtn == 2) { write_notarget_action("continue"); gNoTargetScreen = 0; gNoTargetRequired = 0; gFull = 0; fit(hw); InvalidateRect(hw, NULL, FALSE); gPendingFocusSetup = focus_windows_setup(hw) ? 0 : 20; }
                }
            } else if (wp == VK_ESCAPE) {
                if (GetTickCount() - gNoTargetShownTick >= 250 && !is_notarget_scanning()) {
                    write_notarget_action("rescan"); InvalidateRect(hw, NULL, FALSE);
                }
            }
        } else if (!gFull && gCompact) {
            if (wp == VK_RETURN || wp == VK_SPACE || wp == 'M') {
                gCompact = 0; fit(hw); force_foreground(hw); InvalidateRect(hw, NULL, FALSE);
            } else if (wp == VK_ESCAPE) {
                focus_windows_setup(hw);
            }
        } else if (!gFull && !gCompact) {
            if (wp >= '1' && wp <= '4') {
                gTab = (PswTab)(wp - '1'); InvalidateRect(hw, NULL, FALSE);
            } else if (wp >= VK_F1 && wp <= VK_F4) {
                gTab = (PswTab)(wp - VK_F1); InvalidateRect(hw, NULL, FALSE);
            } else if (wp == VK_UP) {
                gTab = (PswTab)((gTab + TAB_COUNT - 1) % TAB_COUNT); InvalidateRect(hw, NULL, FALSE);
            } else if (wp == VK_DOWN) {
                gTab = (PswTab)((gTab + 1) % TAB_COUNT); InvalidateRect(hw, NULL, FALSE);
            } else if (wp == VK_LEFT || wp == VK_RIGHT) {
                int step = (wp == VK_LEFT) ? (LANG_COUNT - 1) : 1;
                if (gTab == TAB_TOOLS) {
                    gLang = (PswLang)((gLang + step) % LANG_COUNT); save_lang_choice(gLang);
                } else {
                    gTab = (PswTab)((gTab + (wp == VK_LEFT ? TAB_COUNT - 1 : 1)) % TAB_COUNT);
                }
                InvalidateRect(hw, NULL, FALSE);
            } else if (wp == 'M' || wp == VK_ESCAPE) {
                gCompact = 1; fit(hw); InvalidateRect(hw, NULL, FALSE); focus_windows_setup(hw);
            } else if (wp == 'Z') {
                start_supportzip_async(); InvalidateRect(hw, NULL, FALSE);
            } else if (wp == 'C' && gTab == TAB_TOOLS) {
                start_activatecks_async(); InvalidateRect(hw, NULL, FALSE);
            } else if (wp == 'B' && gTab == TAB_TOOLS) {
                start_usbbot_async(); InvalidateRect(hw, NULL, FALSE);
            } else if (wp == 'D' && gTab == TAB_TOOLS) {
                save_diag_choice(!gShareDiag); gDiagConfirmed = 1; InvalidateRect(hw, NULL, FALSE);
            } else if (wp == 'A' && gTab == TAB_TOOLS) {
                gToolsAdv = !gToolsAdv; InvalidateRect(hw, NULL, FALSE);
            } else if (wp == 'V' && gVolCount > 0) {
                gZipVolIdx = (gZipVolIdx + 1) % gVolCount; InvalidateRect(hw, NULL, FALSE);
            } else if (wp == 'L') {
                gLang = (PswLang)((gLang + 1) % LANG_COUNT); save_lang_choice(gLang); InvalidateRect(hw, NULL, FALSE);
            }
        }
        return 0;
    }
    case WM_HOTKEY: {
        if (wp == 1 && !gFull) {
            if (GetForegroundWindow() == hw) {
                focus_windows_setup(hw);
            } else {
                if (gCompact) { gCompact = 0; fit(hw); InvalidateRect(hw, NULL, FALSE); }
                force_foreground(hw);
            }
        }
        return 0;
    }
    case WM_NCHITTEST: {
        if (gFull) return HTCLIENT;
        POINT pt = { GET_X_LPARAM(lp), GET_Y_LPARAM(lp) };
        ScreenToClient(hw, &pt);
        if (hit_test_id(pt.x, pt.y) != 0) return HTCLIENT;
        if (gCompact || pt.y <= S(54)) return HTCAPTION;
        return HTCLIENT;
    }
    case WM_PAINT: {
        PAINTSTRUCT ps; HDC dc = BeginPaint(hw, &ps); RECT r; GetClientRect(hw, &r);
        HDC m = CreateCompatibleDC(dc); HBITMAP b = CreateCompatibleBitmap(dc, r.right, r.bottom); HGDIOBJ o = SelectObject(m, b);
        paint(m, r.right, r.bottom); BitBlt(dc, 0, 0, r.right, r.bottom, m, 0, 0, SRCCOPY);
        SelectObject(m, o); DeleteObject(b); DeleteDC(m); EndPaint(hw, &ps); return 0;
    }
    case WM_ERASEBKGND: return 1;
    case WM_QUERYENDSESSION: return TRUE;
    case WM_ENDSESSION:
        if (wp) DestroyWindow(hw);
        return 0;
    case WM_DESTROY:
        UnregisterHotKey(hw, 1);
        if (gConsole && IsWindow(gConsole)) ShowWindow(gConsole, SW_SHOWNOACTIVATE);
        PostQuitMessage(0); return 0;
    }
    return DefWindowProcW(hw, msg, wp, lp);
}

static int save_bmp(const wchar_t *path)
{
    HDC sdc = GetDC(NULL);
    int w = gFull ? 1280 : (gCompact ? S(WC) : S(W0));
    int h = gFull ? 720  : (gCompact ? S(HC) : S(H0));
    BITMAPINFO bi = { { sizeof(BITMAPINFOHEADER), w, -h, 1, 32, BI_RGB, 0, 0, 0, 0, 0 }, { { 0, 0, 0, 0 } } };
    void *bits = NULL; HDC m = CreateCompatibleDC(sdc); HBITMAP b = CreateDIBSection(sdc, &bi, DIB_RGB_COLORS, &bits, NULL, 0);
    if (!b) return 3;
    HGDIOBJ o = SelectObject(m, b); paint(m, w, h); GdiFlush();
    BITMAPFILEHEADER fh = { 0x4D42, (DWORD)(sizeof(fh) + sizeof(BITMAPINFOHEADER) + w * h * 4), 0, 0, sizeof(fh) + sizeof(BITMAPINFOHEADER) };
    HANDLE f = CreateFileW(path, GENERIC_WRITE, 0, NULL, CREATE_ALWAYS, 0, NULL); DWORD wr = 0;
    if (f == INVALID_HANDLE_VALUE) return 4;
    WriteFile(f, &fh, sizeof(fh), &wr, NULL); WriteFile(f, &bi.bmiHeader, sizeof(BITMAPINFOHEADER), &wr, NULL); WriteFile(f, bits, (DWORD)(w * h * 4), &wr, NULL);
    CloseHandle(f); SelectObject(m, o); DeleteObject(b); DeleteDC(m); ReleaseDC(NULL, sdc); return 0;
}

int WINAPI wWinMain(HINSTANCE hi, HINSTANCE hp, LPWSTR cmd, int show)
{
    (void)hp; (void)cmd; (void)show;
    int argc; LPWSTR *argv = CommandLineToArgvW(GetCommandLineW(), &argc);
    if (argc < 2) return 2;
    lstrcpynW(gFile, argv[1], MAX_PATH);
    HDC sdc = GetDC(NULL); gScale = GetDeviceCaps(sdc, LOGPIXELSY); ReleaseDC(NULL, sdc); if (gScale < 96) gScale = 96;
    GetSystemTimeAsFileTime(&gStartFt);
    SetErrorMode(SEM_FAILCRITICALERRORS | SEM_NOOPENFILEERRORBOX);

    if (argc >= 4 && lstrcmpW(argv[2], L"--bmp") && wcslen(argv[3]) >= 1) {
        wchar_t sl = towupper(argv[3][0]);
        if (sl >= L'C' && sl <= L'Z' && sl != L'X') gStickLetter = sl;
    }
    load_embedded_cjk_font();
    detect_cjk_glyphs();
    load_saved_lang();
    if (load_saved_diag()) gDiagConfirmed = 1;
    if (load_saved_smooth()) gSmoothConfirmed = 1;
    load_status_file();

    if (argc >= 4 && !lstrcmpW(argv[2], L"--bmp")) {
        load_preview_samples();
        if (argc >= 6) { int l = parse_lang_str(argv[5]); if (l >= 0) gLang = (PswLang)l; }
        gFull = 0; gLangScreen = 0; gCompatScreen = 0; gDiagScreen = 0; gSmoothScreen = 0; gRestart = 0; gCompact = 0; gToolsAdv = 0; gTab = TAB_OVERVIEW;
        if (argc >= 5) {
            if (!lstrcmpiW(argv[4], L"lang"))            { gFull = 1; gLangScreen = 1; }
            else if (!lstrcmpiW(argv[4], L"compat"))     { gFull = 1; gCompatScreen = 1; gCompatReason = 1; lstrcpynW(gCompatDetail, L"10.0.26100.1742", 96); }
            else if (!lstrcmpiW(argv[4], L"diag"))       { gFull = 1; gDiagScreen = 1; gDiagBtn = 0; }
            else if (!lstrcmpiW(argv[4], L"smooth"))     { gFull = 1; gSmoothScreen = 1; gSmoothBtn = 0; }
            else if (!lstrcmpiW(argv[4], L"notarget"))   { gFull = 1; gNoTargetScreen = 1; gNoTargetBtn = 0; }
            else if (!lstrcmpiW(argv[4], L"checking"))   { gFull = 1; gLangScreen = 0; gRestart = 0; }
            else if (!lstrcmpiW(argv[4], L"installing")) { gInstalling = 1; gTab = TAB_MON; }
            else if (!lstrcmpiW(argv[4], L"hardware"))   { gTab = TAB_OVERVIEW; }
            else if (!lstrcmpiW(argv[4], L"health"))     { gTab = TAB_HEALTH; }
            else if (!lstrcmpiW(argv[4], L"monitor"))    { gTab = TAB_MON; }
            else if (!lstrcmpiW(argv[4], L"tools"))      { gTab = TAB_TOOLS; gToolsAdv = 0; }
            else if (!lstrcmpiW(argv[4], L"tools_adv"))  { gTab = TAB_TOOLS; gToolsAdv = 1; }
            else if (!lstrcmpiW(argv[4], L"compact"))         { gCompact = 1; }
            else if (!lstrcmpiW(argv[4], L"compact_welcome")) { gCompact = 1; }
        }
        return save_bmp(argv[3]);
    }

    if (argc >= 3) lstrcpynW(gTitle, argv[2], 128);
    reload_diag_files();
    scan_writable_vols();

    WNDCLASSW wc = { 0 };
    wc.style = CS_DBLCLKS;
    wc.lpfnWndProc = proc; wc.hInstance = hi; wc.lpszClassName = L"PswUi";
    wc.hCursor = LoadCursorW(NULL, (LPCWSTR)IDC_ARROW);
    if (!RegisterClassW(&wc)) return 3;

    gHwnd = CreateWindowExW(WS_EX_TOPMOST | WS_EX_TOOLWINDOW, L"PswUi", L"PSWloader", WS_POPUP,
                            0, 0, S(W0), S(H0), NULL, NULL, hi, NULL);
    if (!gHwnd) return 3;
    RegisterHotKey(gHwnd, 1, MOD_ALT, 'P');
    fit(gHwnd);
    if (gFull && (gLangScreen || gCompatScreen || gDiagScreen || gSmoothScreen || gNoTargetScreen)) {
        ShowWindow(gHwnd, SW_SHOW);
        force_foreground(gHwnd);
    } else {
        ShowWindow(gHwnd, SW_SHOWNOACTIVATE);
    }
    UpdateWindow(gHwnd); SetTimer(gHwnd, 1, 250, NULL);
    MSG m; while (GetMessageW(&m, NULL, 0, 0) > 0) { TranslateMessage(&m); DispatchMessage(&m); }
    return 0;
}
