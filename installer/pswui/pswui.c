/* pswui.c v2.2 (PSWloader v1.4-beta-r7) - Unified Native Win32 WinPE Dashboard matching Desktop PSWloader Dashboard
 * Exact design language of PSWDashboard.ps1 (#151515 sidebar, #1B1B1B canvas, #1F1F1F cards, #303030 edges,
 * #2A2A2A hairline dividers, #3A86E0 primary accent, Segoe UI Semibold/Regular typography, calm monochrome restraint).
 * Windows PE has no PowerShell or .NET, so this stays pure Win32 + GDI + static mingw-w64 (zero runtime DLLs).
 *
 * Usage:
 *   pswui.exe <status file> [console title prefix] [stick_drive_letter]
 *   pswui.exe <status file> --bmp <out.bmp> [lang|overview|health|monitor|installing|tools|compact] [en|de|es|fr|zh-CN]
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

#ifndef PSW_UI_VERSION
#define PSW_UI_VERSION L"PSWloader v1.4-beta-r7"
#endif

#define W0 920
#define H0 580
#define SIDE_W 192
#define WC 420
#define HC 54
#define MAXL 24

/* Exact PSWDashboard.ps1 color tokens */
#define C_BG       RGB(0x1B, 0x1B, 0x1B)
#define C_SIDE     RGB(0x15, 0x15, 0x15)
#define C_CARD     RGB(0x1F, 0x1F, 0x1F)
#define C_CARD_IN  RGB(0x16, 0x16, 0x16)
#define C_SUBCARD  RGB(0x24, 0x24, 0x24)
#define C_EDGE     RGB(0x30, 0x30, 0x30)
#define C_DIV      RGB(0x2A, 0x2A, 0x2A)
#define C_GRID     RGB(0x24, 0x24, 0x24)
#define C_BTN      RGB(0x2A, 0x2A, 0x2A)
#define C_BTN_HOV  RGB(0x32, 0x32, 0x32)
#define C_BTN_BDR  RGB(0x3E, 0x3E, 0x3E)
#define C_NAV_ACT  RGB(0x20, 0x20, 0x20)
#define C_NAV_HOV  RGB(0x1C, 0x1C, 0x1C)
#define C_NAV_TXT  RGB(0xA9, 0xA9, 0xA4)
#define C_TEXT     RGB(0xF2, 0xF2, 0xF0)
#define C_BODY     RGB(0xDA, 0xDA, 0xD5)
#define C_SUB      RGB(0x9A, 0x9A, 0x95)
#define C_CAP      RGB(0x8A, 0x8A, 0x85)
#define C_MUTED    RGB(0x7A, 0x7A, 0x75)
#define C_BLUE     RGB(0x3A, 0x86, 0xE0)
#define C_BLUE_H   RGB(0x46, 0x90, 0xE6)
#define C_SEL_BG   RGB(0x1D, 0x2B, 0x3D)
#define C_GRAPH_A  RGB(0x1E, 0x2C, 0x3E)
#define C_PILL_RD_BG RGB(0x1E, 0x25, 0x30)
#define C_PILL_RD_FG RGB(0x89, 0xB8, 0xF0)
#define C_PILL_WR_BG RGB(0x1D, 0x27, 0x22)
#define C_PILL_WR_FG RGB(0x7B, 0xC6, 0x7E)
#define C_OK       RGB(0x7B, 0xC6, 0x7E)
#define C_WARN     RGB(0xE8, 0xA3, 0x3D)
#define C_BAD      RGB(0xE5, 0x53, 0x4B)

typedef enum { TAB_OVERVIEW = 0, TAB_HEALTH = 1, TAB_MON = 2, TAB_TOOLS = 3, TAB_COUNT = 4 } PswTab;

static wchar_t gFile[MAX_PATH], gTitle[128], gHead[160] = L"PSWloader";
static struct { wchar_t kind; wchar_t text[200]; } gLine[MAXL];
static int gLines = 0, gDone = 0, gClose = 0, gWarn = 0, gEnded = 0;
static int gFull = 0, gRestart = 0, gLangScreen = 0, gLangRequested = 0, gLangConfirmed = 0;
static int gCompatRequired = 0, gCompatScreen = 0, gCompatConfirmed = 0, gCompatShuttingDown = 0;
static int gCompatReason = 0, gCompatBtn = 1;
static DWORD gCompatShownTick = 0;
static wchar_t gCompatDetail[96] = L"";
static int gInstalling = 0, gCompact = 0, gScale = 96;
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
static RECT gRcHealthMon, gRcHealthZip, gRcHealthAct;
static RECT gRcToolsVol, gRcToolsZip, gRcToolsCks, gRcToolsBot, gRcToolsLang[LANG_COUNT];
static RECT gRcMonZip, gRcExpand;
static int  gHasStatusLink = 0, gHasOverviewMon = 0;
static int  gHasHealthMon = 0, gHasHealthZip = 0, gHasHealthAct = 0, gHasMonZip = 0;
static int  gHasToolsVol = 0, gHasToolsZip = 0, gHasToolsCks = 0, gHasToolsBot = 0, gHasToolsLang = 0;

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

static HFONT font(int px, int weight)
{
    static const wchar_t * const reg[] = { L"Segoe UI", L"Segoe UI Semilight", L"Microsoft YaHei UI", L"Tahoma" };
    static const wchar_t * const bld[] = { L"Segoe UI Semibold", L"Segoe UI", L"Microsoft YaHei UI", L"Tahoma" };
    if (gLang == LANG_ZH) {
        HFONT z = try_font(px, weight >= 600 ? 700 : 400, L"Microsoft YaHei UI");
        if (z) return z;
    }
    HFONT f;
    if (weight >= 600) { for (int i = 0; i < 4; i++) if ((f = try_font(px, i == 0 ? 600 : 700, bld[i])) != NULL) return f; }
    else               { for (int i = 0; i < 4; i++) if ((f = try_font(px, 400, reg[i])) != NULL) return f; }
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

/* 4x supersampled icons: 0=logo circle, 1=dot, 2=check, 3=warn exclamation */
static void smooth(HDC dc, int x, int y, int size, int kind, COLORREF c, COLORREF bg)
{
    int n = size * 4;
    HDC m = CreateCompatibleDC(dc); HBITMAP b = CreateCompatibleBitmap(dc, n, n); HGDIOBJ ob = SelectObject(m, b);
    fill(m, 0, 0, n, n, bg);
    HBRUSH br = CreateSolidBrush(c); HGDIOBJ obr = SelectObject(m, br);
    HPEN np = (HPEN)GetStockObject(NULL_PEN); HGDIOBJ op = SelectObject(m, np);
    if (kind == 0 || kind == 1) Ellipse(m, 0, 0, n + 1, n + 1);
    LOGBRUSH lb = { BS_SOLID, kind == 0 ? bg : c, 0 };
    HPEN pen = ExtCreatePen(PS_GEOMETRIC | PS_SOLID | PS_ENDCAP_ROUND | PS_JOIN_ROUND,
                            (kind == 0 ? n * 32 / 300 : n * 14 / 100), &lb, 0, NULL);
    SelectObject(m, pen);
    if (kind == 0) {
        POINT a[3] = { { n*100/300, n*90/300 }, { n*155/300, n*150/300 }, { n*100/300, n*210/300 } };
        POINT d[3] = { { n*160/300, n*90/300 }, { n*215/300, n*150/300 }, { n*160/300, n*210/300 } };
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
    if (next_full == 0 && !next_restart) reload_diag_files();
    if (next_restart) {
        gLangScreen = 0; gCompatScreen = 0; gFull = 1; gRestart = 1;
    } else if (gCompatShuttingDown) {
        gLangScreen = 0; gCompatScreen = 0; gFull = 1; gRestart = 0;
    } else if (gLangScreen || gCompatScreen) {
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

static int draw_speed_pill(HDC dc, HFONT f, int right_x, int y, const wchar_t *txt, COLORREF bg, COLORREF fg)
{
    SIZE sz = { 0, 0 };
    HGDIOBJ o = SelectObject(dc, f);
    GetTextExtentPoint32W(dc, txt, (int)wcslen(txt), &sz);
    SelectObject(dc, o);
    int pw = sz.cx + S(14);
    RECT rp = { right_x - pw, y, right_x, y + S(19) };
    draw_round_rect_thick(dc, rp, 8, bg, bg, 0);
    text_box(dc, f, fg, rp, DT_CENTER | DT_VCENTER | DT_SINGLELINE, txt);
    return rp.left - S(6);
}

/* ==== Fullscreen F (Checking), R (Restart), and L (Language Picker) ==== */
static void paint_full_status(HDC dc, int w, int h)
{
    HFONT fBrand = font(32, 700), fHead = font(26, 600), fLine = font(15, 400), fStep = font(13, 400);
    fill(dc, 0, 0, w, h, C_BG);
    int bw = S(620), x = (w - bw) / 2, y = h / 2 - S(124);
    if (x < S(40)) x = S(40);
    smooth(dc, x, y, S(44), 0, C_BLUE, C_BG);
    SIZE sz; HGDIOBJ o = SelectObject(dc, fBrand); GetTextExtentPoint32W(dc, L"PSW", 3, &sz); SelectObject(dc, o);
    int ty = y + (S(44) - sz.cy) / 2;
    text_xy(dc, fBrand, C_TEXT, x + S(58), ty, S(280), L"PSW");
    text_xy(dc, fBrand, C_BLUE, x + S(58) + sz.cx, ty, S(280), L"loader");
    y += S(78);
    if (gCompatShuttingDown) {
        text_xy(dc, fHead, C_TEXT, x, y, bw + S(120), tr(STR_SHUTDOWN_HEAD));
        y += S(46);
        RECT rs = { x, y, x + bw + S(120), y + S(70) };
        text_box(dc, fLine, C_BODY, rs, DT_LEFT | DT_WORDBREAK, tr(STR_SHUTDOWN_SUB));
        y += S(72);
    } else {
        text_xy(dc, fHead, C_TEXT, x, y, bw + S(120), tr(gRestart ? STR_RESTART_HEAD : STR_CHECKING_HEAD));
        y += S(46);
        text_xy(dc, fLine, C_BODY, x, y, bw + S(160), tr(gRestart ? STR_RESTART_SUB1 : STR_CHECKING_SUB));
        if (gRestart) { y += S(26); text_xy(dc, fLine, C_BODY, x, y, bw + S(160), tr(STR_RESTART_SUB2)); }
        y += S(44);
    }
    int dots = (int)((GetTickCount() / 400) % 4);
    for (int i = 0; i < 3; i++) fill(dc, x + i * S(18), y + S(4), S(8), S(8), i < dots ? C_BLUE : C_EDGE);
    if (!gRestart && !gCompatShuttingDown) {
        const wchar_t *curStep = NULL;
        for (int k = gLines - 1; k >= 0; k--) {
            if (gLine[k].kind == L'S' && gLine[k].text[0]) { curStep = gLine[k].text; break; }
        }
        if (curStep) text_xy(dc, fStep, C_SUB, x + S(62), y - S(1), bw - S(62), curStep);
    }
    DeleteObject(fBrand); DeleteObject(fHead); DeleteObject(fLine); DeleteObject(fStep);
}

static void paint_lang_picker(HDC dc, int w, int h)
{
    HFONT fBrand = font(28, 700), fHead = font(26, 600), fSub = font(13, 400);
    HFONT fCard = font(14, 600), fHint = font(11, 400), fBtn = font(13, 600);
    fill(dc, 0, 0, w, h, C_BG);

    int cw = S(150), ch = S(136), gap = S(12);
    int total_w = LANG_COUNT * cw + (LANG_COUNT - 1) * gap;
    int x0 = (w - total_w) / 2;
    int cy = h / 2 - S(168);
    if (cy < S(36)) cy = S(36);

    SIZE sP, sL; HGDIOBJ o = SelectObject(dc, fBrand);
    GetTextExtentPoint32W(dc, L"PSW", 3, &sP); GetTextExtentPoint32W(dc, L"loader", 6, &sL); SelectObject(dc, o);
    int bw = S(38) + S(10) + sP.cx + sL.cx, bx = (w - bw) / 2;
    int ty = cy + (S(38) - sP.cy) / 2;
    smooth(dc, bx, cy, S(38), 0, C_BLUE, C_BG);
    text_xy(dc, fBrand, C_TEXT, bx + S(48), ty, sP.cx + S(8), L"PSW");
    text_xy(dc, fBrand, C_BLUE, bx + S(48) + sP.cx, ty, sL.cx + S(12), L"loader");

    RECT rH = { S(40), cy + S(60), w - S(40), cy + S(100) };
    text_box(dc, fHead, C_TEXT, rH, DT_CENTER | DT_SINGLELINE, tr(STR_CHOOSE_LANG));
    RECT rSub = { S(40), cy + S(102), w - S(40), cy + S(128) };
    text_box(dc, fSub, C_SUB, rSub, DT_CENTER | DT_SINGLELINE,
             gHasCjkGlyphs > 0
                 ? L"Select language  \x00B7  Sprache w\x00E4hlen  \x00B7  Elige tu idioma  \x00B7  Choisissez votre langue  \x00B7  \x9009\x62E9\x8BED\x8A00"
                 : L"Select language  \x00B7  Sprache w\x00E4hlen  \x00B7  Elige tu idioma  \x00B7  Choisissez votre langue  \x00B7  Chinese");

    int cards_y = cy + S(150);
    for (int i = 0; i < LANG_COUNT; i++) {
        int cx = x0 + i * (cw + gap);
        RECT rc = { cx, cards_y, cx + cw, cards_y + ch };
        gRcLangCards[i] = rc;
        int sel = ((int)gLang == i), hov = (gHoverId == (100 + i));
        COLORREF bg = sel ? C_SEL_BG : (hov ? C_SUBCARD : C_CARD);
        COLORREF bd = sel ? C_BLUE : (hov ? C_BTN_BDR : C_EDGE);
        draw_round_rect_thick(dc, rc, 12, bg, bd, sel ? 2 : 1);
        int fw = S(76), fh = S(48);
        draw_flag(dc, i, cx + (cw - fw) / 2, cards_y + S(24), fw, fh, bg);
        RECT rn = { cx + S(6), cards_y + S(86), cx + cw - S(6), cards_y + S(116) };
        const wchar_t *lbl = (i == LANG_ZH && gHasCjkGlyphs <= 0) ? L"Chinese (ZH)" : kLangNames[i];
        text_box(dc, fCard, C_TEXT, rn, DT_CENTER | DT_SINGLELINE, lbl);
    }

    int btnW = S(210), btnH = S(38), btnY = cards_y + ch + S(28);
    RECT rBtn = { (w - btnW) / 2, btnY, (w + btnW) / 2, btnY + btnH };
    gRcLangContinue = rBtn;
    draw_round_rect_thick(dc, rBtn, 10, gHoverId == 200 ? C_BLUE_H : C_BLUE, C_BLUE, 1);
    text_box(dc, fBtn, RGB(0xFF, 0xFF, 0xFF), rBtn, DT_CENTER | DT_VCENTER | DT_SINGLELINE, tr(STR_CONTINUE));

    RECT rHint = { S(40), btnY + btnH + S(14), w - S(40), btnY + btnH + S(36) };
    text_box(dc, fHint, C_MUTED, rHint, DT_CENTER | DT_SINGLELINE, tr(STR_LANG_HINT));
    RECT rKeyHint = { S(40), btnY + btnH + S(38), w - S(40), btnY + btnH + S(58) };
    text_box(dc, fHint, C_SUB, rKeyHint, DT_CENTER | DT_SINGLELINE, tr(STR_LANG_KEYS));

    DeleteObject(fBrand); DeleteObject(fHead); DeleteObject(fSub); DeleteObject(fCard); DeleteObject(fHint); DeleteObject(fBtn);
}

static void paint_compat_warning(HDC dc, int w, int h)
{
    HFONT fBrand = font(26, 700), fHead = font(23, 600), fSub = font(14, 400);
    HFONT fReason = font(14, 600), fBody = font(13, 400), fBtn = font(13, 600), fHint = font(11, 400);
    fill(dc, 0, 0, w, h, C_BG);

    int cw = S(700), ch = S(390);
    if (cw > w - S(48)) cw = w - S(48);
    int x0 = (w - cw) / 2, y0 = (h - ch) / 2;
    if (y0 < S(28)) y0 = S(28);

    RECT rCard = { x0, y0, x0 + cw, y0 + ch };
    draw_round_rect_thick(dc, rCard, 14, C_CARD, C_WARN, 1);

    int pad = S(32), ix = x0 + pad, iy = y0 + S(28), iw = cw - pad * 2;
    smooth(dc, ix, iy, S(34), 3, C_WARN, C_CARD);
    text_xy(dc, fHead, C_TEXT, ix + S(46), iy + S(1), iw - S(46), tr(STR_COMPAT_HEAD));
    RECT rSub = { ix + S(46), iy + S(36), ix + iw, iy + S(62) };
    text_box(dc, fSub, C_WARN, rSub, DT_LEFT | DT_SINGLELINE | DT_END_ELLIPSIS, tr(STR_COMPAT_SUB));

    int ry = iy + S(74);
    RECT rBox = { ix, ry, ix + iw, ry + S(72) };
    draw_round_rect(dc, rBox, 10, C_CARD_IN, C_EDGE);
    wchar_t reasonBuf[256] = L"";
    const wchar_t *det = gCompatDetail[0] ? gCompatDetail : L"unknown";
    if (gCompatReason == 2)      swprintf(reasonBuf, 256, tr(STR_COMPAT_REASON_ED), det);
    else if (gCompatReason == 3) swprintf(reasonBuf, 256, tr(STR_COMPAT_REASON_CIP), det);
    else                         swprintf(reasonBuf, 256, tr(STR_COMPAT_REASON_OLD), det);
    RECT rReasonTxt = { ix + S(16), ry + S(14), ix + iw - S(16), ry + S(60) };
    text_box(dc, fReason, C_TEXT, rReasonTxt, DT_LEFT | DT_WORDBREAK, reasonBuf);

    RECT rBody = { ix, ry + S(90), ix + iw, ry + S(188) };
    text_box(dc, fBody, C_BODY, rBody, DT_LEFT | DT_WORDBREAK, tr(STR_COMPAT_BODY));

    int btnW = (iw - S(16)) / 2, btnH = S(42), btnY = y0 + ch - S(94);
    RECT rCont = { ix, btnY, ix + btnW, btnY + btnH };
    RECT rCanc = { ix + btnW + S(16), btnY, ix + iw, btnY + btnH };
    gRcCompatCont = rCont;
    gRcCompatCancel = rCanc;

    int selCont = (gCompatBtn == 0), hovCont = (gHoverId == 210);
    int selCanc = (gCompatBtn == 1), hovCanc = (gHoverId == 211);
    draw_round_rect_thick(dc, rCont, 10,
                          hovCont ? C_BTN_HOV : (selCont ? C_SEL_BG : C_BTN),
                          selCont ? C_WARN : (hovCont ? C_TEXT : C_BTN_BDR), selCont ? 2 : 1);
    text_box(dc, fBtn, C_TEXT, rCont, DT_CENTER | DT_VCENTER | DT_SINGLELINE, tr(STR_COMPAT_CONTINUE));

    draw_round_rect_thick(dc, rCanc, 10,
                          hovCanc ? C_BLUE_H : C_BLUE,
                          selCanc ? C_TEXT : C_BLUE, selCanc ? 2 : 1);
    text_box(dc, fBtn, RGB(0xFF, 0xFF, 0xFF), rCanc, DT_CENTER | DT_VCENTER | DT_SINGLELINE, tr(STR_COMPAT_CANCEL));

    RECT rHint = { ix, btnY + btnH + S(16), ix + iw, btnY + btnH + S(38) };
    text_box(dc, fHint, C_SUB, rHint, DT_CENTER | DT_SINGLELINE, tr(STR_COMPAT_KEYS));

    DeleteObject(fBrand); DeleteObject(fHead); DeleteObject(fSub);
    DeleteObject(fReason); DeleteObject(fBody); DeleteObject(fBtn); DeleteObject(fHint);
}

/* ==== Exact PSWDashboard.ps1 Left Sidebar + Content Canvas ==== */
static void paint_sidebar_and_canvas(HDC dc, int w, int h)
{
    HFONT fBrand = font(20, 700), fNav = font(14, 400), fNavAct = font(14, 600);
    HFONT fBtn = font(12, 600), fState = font(12, 400), fFoot = font(11, 400);
    int sw = S(SIDE_W);

    /* Right content canvas background (#1B1B1B) and left sidebar (#151515) */
    fill(dc, sw, 0, w - sw, h, C_BG);
    fill(dc, 0, 0, sw, h, C_SIDE);
    fill(dc, sw - 1, 0, 1, h, C_DIV);

    /* Top Brand matching PSWDashboard.ps1 */
    smooth(dc, S(18), S(20), S(30), 0, C_BLUE, C_SIDE);
    SIZE sP; HGDIOBJ o = SelectObject(dc, fBrand); GetTextExtentPoint32W(dc, L"PSW", 3, &sP); SelectObject(dc, o);
    text_xy(dc, fBrand, C_TEXT, S(56), S(22), S(120), L"PSW");
    text_xy(dc, fBrand, C_BLUE, S(56) + sP.cx, S(22), S(120), L"loader");

    /* 4 clean Sidebar Navigation Items (Overview, Health, Monitor, Tools/Optionen) */
    const PswStrId tnames[TAB_COUNT] = { STR_TAB_OVERVIEW, STR_TAB_HEALTH, STR_TAB_MON, STR_TAB_TOOLS };
    int ny = S(76), nh = S(38);
    for (int i = 0; i < TAB_COUNT; i++, ny += nh) {
        RECT rn = { 0, ny, sw - 1, ny + nh };
        gRcTabs[i] = rn;
        int act = ((int)gTab == i), hov = (gHoverId == (400 + i));
        COLORREF rbg = act ? C_NAV_ACT : (hov ? C_NAV_HOV : C_SIDE);
        if (act || hov) fill_r(dc, rn, rbg);
        if (act) fill(dc, 0, ny, S(3), nh, C_BLUE);
        text_xy(dc, act ? fNavAct : fNav, act ? RGB(0xFF, 0xFF, 0xFF) : C_NAV_TXT,
                S(18), ny + S(9), sw - S(36), tr(tnames[i]));
        if (i == TAB_MON && gMon.active) {
            COLORREF mc = (gMon.state == 4) ? C_BAD : (gMon.state == 3) ? C_WARN : C_OK;
            smooth(dc, sw - S(26), ny + S(15), S(7), 1, mc, rbg);
        }
    }

    /* Bottom controls matching PSWDashboard.ps1: Compact view button + 8x8 status square + 2-line version */
    gRcCompactBtn.left = S(18); gRcCompactBtn.right = sw - S(18);
    gRcCompactBtn.top = h - S(104); gRcCompactBtn.bottom = h - S(74);
    draw_round_rect(dc, gRcCompactBtn, 10, gHoverId == 301 ? C_BTN_HOV : C_BTN, C_BTN_BDR);
    text_box(dc, fBtn, C_TEXT, gRcCompactBtn, DT_CENTER | DT_VCENTER | DT_SINGLELINE, tr(STR_COMPACT_BTN));

    COLORREF scol; const wchar_t *stxt;
    compute_overall_health(&scol, &stxt);
    fill(dc, S(18), h - S(58), S(8), S(8), scol);
    text_xy(dc, fState, RGB(0xC9, 0xC9, 0xC4), S(34), h - S(62), sw - S(42), stxt);

    wchar_t fw[48] = L"WinPE", fsub[64];
    extract_fw_short(gSys.bios, fw, 48);
    swprintf(fsub, 64, L"Firmware %ls", fw);
    text_xy(dc, fFoot, C_MUTED, S(18), h - S(40), sw - S(26), PSW_UI_VERSION);
    text_xy(dc, fFoot, C_MUTED, S(18), h - S(24), sw - S(26), fsub);

    DeleteObject(fBrand); DeleteObject(fNav); DeleteObject(fNavAct);
    DeleteObject(fBtn); DeleteObject(fState); DeleteObject(fFoot);
}

static void paint_tab_overview(HDC dc, int w, int h)
{
    HFONT fHead = font(24, 600), fCap = font(11, 600), fFVal = font(15, 600);
    HFONT fBld = font(13, 600), fTxt = font(13, 400), fSub = font(12, 400), fMin = font(11, 400);
    int x = S(SIDE_W) + S(26), cw = w - x - S(26);
    gHasStatusLink = 1;

    /* Header row: Overview + right-aligned StatusBanner */
    text_xy(dc, fHead, C_TEXT, x, S(22), S(240), tr(STR_TAB_OVERVIEW));
    COLORREF scol; const wchar_t *stxt;
    compute_overall_health(&scol, &stxt);
    int sx = w - S(26) - S(220);
    fill(dc, sx, S(34), S(8), S(8), scol);
    text_xy(dc, fTxt, C_TEXT, sx + S(16), S(29), S(130), stxt);
    gRcStatusLink.left = w - S(26) - S(68); gRcStatusLink.right = w - S(26);
    gRcStatusLink.top = S(26); gRcStatusLink.bottom = S(50);
    text_right(dc, fTxt, C_BLUE, gRcStatusLink.left, S(29), S(68), tr(STR_TAB_HEALTH));

    /* Unified 4-column Facts strip matching PageOverview (3-line hierarchy: cap / value / muted sub) */
    RECT rF = { x, S(68), x + cw, S(138) };
    draw_round_rect(dc, rF, 10, C_CARD, C_EDGE);
    wchar_t fw[32], fwSub[48], sver[48], gpuClean[48], conSub[48], setVal[48], setSub[64], rm[48], rmSub[48];
    extract_fw_short(gSys.bios, fw, 32);
    swprintf(fwSub, 48, L"%ls %ls", tr(STR_LBL_FIRMWARE), fw);
    extract_short_ver(PSW_UI_VERSION, sver, 48);
    format_gpu_clean(gpuClean, 48);
    if (!gSys.loaded && !gSys.gpu[0]) lstrcpynW(conSub, L"AMD Zen 2", 48);
    else swprintf(conSub, 48, L"AMD Zen 2  \x00B7  %ls", (gSys.is_pro || wcsstr(gSys.gpu, L"Viola") || wcsstr(gSys.gpu, L"13DA") || wcsstr(gSys.gpu, L"13DC")) ? L"Viola" : L"Oberon");
    if (gInstalling || gMon.active) {
        lstrcpynW(setVal, tr(STR_STATUS_INST), 48);
        swprintf(setSub, 64, L"%.1f GB  \x00B7  %.0f MB/s", (double)gMon.written_bytes / (1024.0 * 1024.0 * 1024.0), gMon.inst_mbs > 0.5 ? gMon.inst_mbs : gMon.avg_mbs);
    } else if (gDone || gEnded) {
        lstrcpynW(setVal, tr(STR_STATUS_READY), 48);
        lstrcpynW(setSub, tr(STR_SUB_SETUP), 64);
    } else {
        lstrcpynW(setVal, tr(STR_STATUS_PREP), 48);
        lstrcpynW(setSub, L"WinPE", 64);
    }
    if (gSys.ram_tot > 0) {
        swprintf(rm, 48, L"%.1f GB", (double)gSys.ram_tot / 1024.0);
        swprintf(rmSub, 48, L"%.1f GB %ls", (double)gSys.ram_free / 1024.0, tr(STR_SUB_FREE));
    } else {
        wcscpy(rm, L"-"); wcscpy(rmSub, L"WinPE");
    }

    const PswStrId fcaps[4] = { STR_FACT_CONSOLE, STR_FACT_PSWLOADER, STR_FACT_SETUP, STR_FACT_RAM };
    const wchar_t *conVal = gSys.model[0] ? gSys.model : (gSys.loaded ? (gSys.is_pro ? L"PlayStation 5 Pro" : L"PlayStation 5") : L"...");
    const wchar_t *fvals[4] = { conVal, sver, setVal, rm };
    const wchar_t *fsubs[4] = { conSub, fwSub, setSub, rmSub };
    int fwcol = cw / 4;
    for (int i = 0; i < 4; i++) {
        int fx = x + i * fwcol;
        if (i > 0) fill(dc, fx, rF.top + S(12), 1, S(44), C_DIV);
        text_xy(dc, fCap,  C_CAP,  fx + S(14), rF.top + S(10), fwcol - S(20), tr(fcaps[i]));
        text_xy(dc, fFVal, C_TEXT, fx + S(14), rF.top + S(27), fwcol - S(20), fvals[i]);
        text_xy(dc, fMin,  C_MUTED,fx + S(14), rF.top + S(47), fwcol - S(20), fsubs[i]);
    }

    /* Slim Setup Preparation Strip (compact 2x2 step grid or single install banner with Monitor › link) */
    RECT rP = { x, S(150), x + cw, S(226) };
    draw_round_rect(dc, rP, 10, C_CARD, C_EDGE);
    text_xy(dc, fCap, C_CAP, x + S(16), rP.top + S(10), cw - S(140), tr(STR_PREP_CARD));
    if (gInstalling || gMon.active) {
        int sy = rP.top + S(36);
        smooth(dc, x + S(16), sy + S(3), S(12), gWarn ? 3 : 2, gWarn ? C_WARN : C_OK, C_CARD);
        text_xy(dc, fBld, C_TEXT, x + S(35), sy, cw - S(220), tr(STR_INSTALL_HEAD));
        gRcOverviewMon.right = x + cw - S(16); gRcOverviewMon.left = gRcOverviewMon.right - S(170);
        gRcOverviewMon.top = rP.top + S(32); gRcOverviewMon.bottom = rP.top + S(58);
        gHasOverviewMon = 1;
        text_right(dc, fTxt, C_BLUE, gRcOverviewMon.left, sy, S(170), tr(STR_CHK_MON_ACT));
    } else {
        int start_idx = gLines > 4 ? gLines - 4 : 0;
        int half_w = (cw - S(40)) / 2;
        for (int n = 0; start_idx + n < gLines && n < 4; n++) {
            int i = start_idx + n;
            int col = n / 2, row = n % 2;
            int sxp = x + S(16) + col * (half_w + S(16));
            int syp = rP.top + S(30) + row * S(21);
            int last = (i == gLines - 1), k = gLine[i].kind;
            const wchar_t *msg = tr_step(gLine[i].text);
            if (k == L'W') {
                smooth(dc, sxp, syp + S(3), S(11), 3, C_WARN, C_CARD);
                text_xy(dc, fMin, C_BODY, sxp + S(18), syp, half_w - S(20), msg);
            } else if (k == L'D' || !last || gDone || gEnded) {
                smooth(dc, sxp, syp + S(3), S(11), 2, C_OK, C_CARD);
                text_xy(dc, fMin, k == L'D' ? C_TEXT : C_SUB, sxp + S(18), syp, half_w - S(20), msg);
            } else {
                smooth(dc, sxp + S(2), syp + S(5), S(7), 1, C_BLUE, C_CARD);
                text_xy(dc, fMin, C_TEXT, sxp + S(18), syp, half_w - S(20), msg);
            }
        }
    }

    /* Bottom 2-Column Split matching PageOverview (Left: HARDWARE, Right: SPEICHER) */
    int botY = S(238), botB = h - S(22);
    int hwW = (cw - S(12)) * 46 / 100;
    RECT rH = { x, botY, x + hwW, botB };
    RECT rS = { x + hwW + S(12), botY, x + cw, botB };
    draw_round_rect(dc, rH, 10, C_CARD, C_EDGE);
    draw_round_rect(dc, rS, 10, C_CARD, C_EDGE);

    /* Left Card: HARDWARE */
    text_xy(dc, fCap, C_CAP, rH.left + S(16), rH.top + S(12), hwW - S(32), tr(STR_HW_CAP));
    wchar_t usbm2[96];
    const wchar_t *xhciLbl = gSys.loaded ? (gSys.xhci_1msi ? L"xHCI 1 MSI" : (gSys.xhci[0] ? gSys.xhci : L"xHCI")) : L"xHCI ...";
    if (gSys.nvme_present) swprintf(usbm2, 96, L"%ls  \x00B7  M.2", xhciLbl);
    else lstrcpynW(usbm2, xhciLbl, 96);
    const wchar_t *cpuVal = gSys.cpu[0] ? gSys.cpu : (gSys.is_pro ? L"AMD Zen 2 (PS5 Pro Custom)" : L"AMD Zen 2 (PS5 Custom)");
    const wchar_t *h_keys[5] = { tr(STR_LBL_CPU), tr(STR_LBL_GPU), tr(STR_LBL_USBM2), tr(STR_LBL_NET), tr(STR_LBL_SECURITY) };
    const wchar_t *h_vals[4] = {
        cpuVal,
        gpuClean,
        usbm2,
        gSys.net[0] ? gSys.net : L"-"
    };
    int rowStep = (botB - rH.top - S(46)) / 5;
    for (int i = 0; i < 5; i++) {
        int ry = rH.top + S(42) + i * rowStep;
        if (i > 0) fill(dc, rH.left + S(16), ry - S(11), hwW - S(32), 1, C_DIV);
        text_xy(dc, fSub, C_CAP, rH.left + S(16), ry, S(86), h_keys[i]);
        if (i < 4) {
            text_xy(dc, fSub, C_BODY, rH.left + S(104), ry, hwW - S(120), h_vals[i]);
        } else {
            int dx = rH.left + S(104);
            smooth(dc, dx, ry + S(4), S(8), 1, gSys.cks ? C_OK : C_WARN, C_CARD);
            text_xy(dc, fSub, C_BODY, dx + S(14), ry, S(78), L"CKS 2026");
            smooth(dc, dx + S(88), ry + S(4), S(8), 1, gSys.testsigning ? C_OK : C_WARN, C_CARD);
            text_xy(dc, fSub, C_BODY, dx + S(102), ry, S(68), L"WinPE");
        }
    }

    /* Right Card: STORAGE (clean monochrome rows + speed pills matching dash_overview_de.png) */
    text_xy(dc, fCap, C_CAP, rS.left + S(16), rS.top + S(12), (rS.right - rS.left) - S(32), tr(STR_STORAGE_CAP));
    int swCard = rS.right - rS.left;
    if (gDriveCount <= 0) {
        text_xy(dc, fTxt, C_SUB, rS.left + S(16), rS.top + S(48), swCard - S(32), tr(STR_NO_DRIVES));
    } else {
        int shown = gDriveCount > 3 ? 3 : gDriveCount;
        int dStep = (botB - rS.top - S(44)) / 3;
        for (int i = 0; i < shown; i++) {
            int dy = rS.top + S(42) + i * dStep;
            PswDriveInfo *d = &gDrives[i];
            if (i > 0) fill(dc, rS.left + S(16), dy - S(10), swCard - S(32), 1, C_DIV);
            COLORREF vc = (d->verdict_lvl == 2) ? C_BAD : (d->verdict_lvl == 1) ? C_WARN : C_OK;
            smooth(dc, rS.left + S(16), dy + S(4), S(8), 1, vc, C_CARD);

            wchar_t szStr[24], ploc[64], subInfo[96], rpill[24], wpill[24], wmsg[180];
            swprintf(szStr, 24, L"%d GB", d->size_gb);
            tr_port_label(d->plabel, ploc, 64);
            const wchar_t *rlbl = !_wcsicmp(d->role, L"install") ? tr(STR_ROLE_INSTALL)
                                : !_wcsicmp(d->role, L"target")  ? tr(STR_ROLE_TARGET) : tr(STR_ROLE_OTHER);
            swprintf(subInfo, 96, L"%ls  \x00B7  %ls", ploc, rlbl);
            text_xy(dc, fBld, C_TEXT, rS.left + S(32), dy, swCard - S(112), d->model);
            text_right(dc, fMin, C_SUB, rS.right - S(78), dy + S(1), S(62), szStr);

            int pr = rS.right - S(16);
            if (d->write_mbs > 0) {
                swprintf(wpill, 24, L"\x2191 %d MB/s", d->write_mbs);
                pr = draw_speed_pill(dc, fMin, pr, dy + S(23), wpill, C_PILL_WR_BG, C_PILL_WR_FG);
            }
            swprintf(rpill, 24, L"\x2193 %d MB/s", d->read_mbs);
            pr = draw_speed_pill(dc, fMin, pr, dy + S(23), rpill, C_PILL_RD_BG, C_PILL_RD_FG);
            text_xy(dc, fMin, C_SUB, rS.left + S(32), dy + S(25), pr - (rS.left + S(32)) - S(4), subInfo);

            if (d->verdict_lvl > 0) {
                format_drive_verdict(d->role, ploc, d->vcode, d->read_mbs, d->write_mbs, wmsg, 180);
                text_xy(dc, fMin, d->verdict_lvl == 2 ? C_BAD : C_WARN, rS.left + S(32), dy + S(47), swCard - S(48), wmsg);
            }
        }
    }

    DeleteObject(fHead); DeleteObject(fCap); DeleteObject(fFVal);
    DeleteObject(fBld); DeleteObject(fTxt); DeleteObject(fSub); DeleteObject(fMin);
}

static void paint_tab_health(HDC dc, int w, int h)
{
    HFONT fHead = font(24, 600), fCap = font(11, 600), fBld = font(13, 600), fTxt = font(12, 400), fBtn = font(13, 600);
    int x = S(SIDE_W) + S(26), cw = w - x - S(26);

    text_xy(dc, fHead, C_TEXT, x, S(22), S(240), tr(STR_TAB_HEALTH));

    /* Top-right buttons matching PageHealth (Monitor secondary + Create zip primary) */
    gHasHealthZip = (gVolCount > 0 && !gZipBusy);
    gRcHealthZip.right = x + cw; gRcHealthZip.left = gRcHealthZip.right - S(140);
    gRcHealthZip.top = S(22); gRcHealthZip.bottom = S(54);
    draw_round_rect(dc, gRcHealthZip, 10, gZipBusy ? C_BTN : (gHoverId == 501 ? C_BLUE_H : C_BLUE), C_BLUE);
    text_box(dc, fBtn, RGB(0xFF, 0xFF, 0xFF), gRcHealthZip, DT_CENTER | DT_VCENTER | DT_SINGLELINE,
             gZipBusy ? L"..." : tr(STR_ZIP_BTN_SHORT));

    RECT rMonBtn = { gRcHealthZip.left - S(116), S(22), gRcHealthZip.left - S(10), S(54) };
    gRcHealthMon = rMonBtn; gHasHealthMon = 1;
    draw_round_rect(dc, rMonBtn, 10, gHoverId == 502 ? C_BTN_HOV : C_BTN, C_BTN_BDR);
    text_box(dc, fBtn, C_TEXT, rMonBtn, DT_CENTER | DT_VCENTER | DT_SINGLELINE, tr(STR_TAB_MON));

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
    text_xy(dc, fTxt, C_SUB, x, S(60), cw, tr(any_warn ? STR_HEALTH_SUB_WARN : STR_HEALTH_SUB_READY));

    RECT cMain = { x, S(90), x + cw, h - S(22) };
    draw_round_rect(dc, cMain, 10, C_CARD, C_EDGE);

    int cy = cMain.top + S(16);
    if (any_warn) {
        text_xy(dc, fCap, C_CAP, x + S(18), cy, cw - S(36), tr(STR_NEEDS_ATT));
        cy += S(24);
        int shown_bad = 0;
        for (int i = 0; i < gDriveCount && shown_bad < 2; i++) {
            PswDriveInfo *d = &gDrives[i];
            if (d->verdict_lvl <= 0) continue;
            if (shown_bad > 0) fill(dc, x + S(18), cy - S(5), cw - S(36), 1, C_DIV);
            COLORREF dc_col = (d->verdict_lvl == 2) ? C_BAD : C_WARN;
            smooth(dc, x + S(18), cy + S(4), S(9), 1, dc_col, C_CARD);
            wchar_t msg[180], ploc[64];
            tr_port_label(d->plabel, ploc, 64);
            format_drive_verdict(d->role, ploc, d->vcode, d->read_mbs, d->write_mbs, msg, 180);
            text_xy(dc, fBld, C_TEXT, x + S(36), cy, S(165), !_wcsicmp(d->role, L"install") ? tr(STR_CHK_INST_DRV) : tr(STR_CHK_TGT_DRV));
            text_xy(dc, fTxt, C_BODY, x + S(204), cy, cw - S(222), msg);
            cy += S(30); shown_bad++;
        }
        cy += S(10);
    }

    int cardW = (cw - S(48)) / 2, cardH = S(196);
    if (cy + cardH > cMain.bottom - S(34)) cardH = cMain.bottom - cy - S(34);
    RECT gL = { x + S(18), cy, x + S(18) + cardW, cy + cardH };
    RECT gR = { gL.right + S(12), cy, gL.right + S(12) + cardW, cy + cardH };
    draw_round_rect(dc, gL, 10, C_SUBCARD, C_EDGE);
    draw_round_rect(dc, gR, 10, C_SUBCARD, C_EDGE);

    int sysOk = 1 + (gSys.xhci_1msi ? 1 : 0) + (gSys.cks ? 1 : 0);
    wchar_t sysCnt[24]; swprintf(sysCnt, 24, L"%d/3 OK", sysOk);
    text_xy(dc, fCap, C_CAP, gL.left + S(14), gL.top + S(12), S(160), tr(STR_GRP_SYSBOOT));
    text_right(dc, fCap, sysOk == 3 ? C_OK : C_WARN, gL.right - S(94), gL.top + S(12), S(80), sysCnt);
    wchar_t fwShort[32]; extract_fw_short(gSys.bios, fwShort, 32);
    struct { const wchar_t *n; const wchar_t *d; int lvl; } lrows[3] = {
        { tr(STR_CHK_FW),   fwShort[0] ? fwShort : L"PSWloader UEFI", 0 },
        { tr(STR_CHK_XHCI), gSys.xhci_1msi ? L"1 MSI / CPU 0" : tr(STR_VAL_CHECK_MSI), gSys.xhci_1msi ? 0 : 1 },
        { tr(STR_CHK_CKS),  gSys.cks ? L"PS5-CKS-2026" : tr(STR_VAL_MISSING), gSys.cks ? 0 : 1 }
    };
    for (int i = 0, ry = gL.top + S(42); i < 3; i++, ry += S(48)) {
        COLORREF cc = (lrows[i].lvl == 2) ? C_BAD : (lrows[i].lvl == 1) ? C_WARN : C_OK;
        smooth(dc, gL.left + S(14), ry + S(5), S(8), 1, cc, C_SUBCARD);
        text_xy(dc, fBld, C_BODY, gL.left + S(30), ry, cardW - S(44), lrows[i].n);
        text_xy(dc, fTxt, C_SUB,  gL.left + S(30), ry + S(19), cardW - S(44), lrows[i].d);
    }

    int drvOk = (inst_lvl == 0 ? 1 : 0) + (tgt_lvl == 0 ? 1 : 0) + ((gMon.active && gMon.state == 4) ? 0 : 1);
    wchar_t drvCnt[24]; swprintf(drvCnt, 24, L"%d/3 OK", drvOk);
    text_xy(dc, fCap, C_CAP, gR.left + S(14), gR.top + S(12), S(160), tr(STR_GRP_STORAGE));
    text_right(dc, fCap, drvOk == 3 ? C_OK : (inst_lvl == 2 || tgt_lvl == 2 ? C_BAD : C_WARN), gR.right - S(94), gR.top + S(12), S(80), drvCnt);
    struct { const wchar_t *n; const wchar_t *d; int lvl; } rrows[3] = {
        { tr(STR_CHK_INST_DRV), inst_det, inst_lvl },
        { tr(STR_CHK_TGT_DRV),  tgt_det,  tgt_lvl },
        { tr(STR_CHK_MON_ACT),  gMon.active ? tr(STR_MON_ACTIVE) : tr(STR_TAB_MON), gMon.active && gMon.state == 4 ? 2 : 0 }
    };
    for (int i = 0, ry = gR.top + S(42); i < 3; i++, ry += S(48)) {
        COLORREF cc = (rrows[i].lvl == 2) ? C_BAD : (rrows[i].lvl == 1) ? C_WARN : C_OK;
        smooth(dc, gR.left + S(14), ry + S(5), S(8), 1, cc, C_SUBCARD);
        text_xy(dc, fBld, i == 2 ? C_BLUE : C_BODY, gR.left + S(30), ry, cardW - S(44), rrows[i].n);
        text_xy(dc, fTxt, C_SUB,  gR.left + S(30), ry + S(19), cardW - S(44), rrows[i].d);
        if (i == 2) {
            gRcHealthAct.left = gR.left + S(14); gRcHealthAct.top = ry;
            gRcHealthAct.right = gR.right - S(14); gRcHealthAct.bottom = ry + S(38);
            gHasHealthAct = 1;
        }
    }

    if (gZipStatus[0]) {
        text_xy(dc, fTxt, gZipOk == 0 ? C_BAD : C_SUB, x + S(18), cMain.bottom - S(28), cw - S(36), gZipStatus);
    }

    DeleteObject(fHead); DeleteObject(fCap); DeleteObject(fBld); DeleteObject(fTxt); DeleteObject(fBtn);
}

static void paint_tab_monitor(HDC dc, int w, int h)
{
    HFONT fHead = font(24, 600), fCap = font(11, 600), fFVal = font(17, 600), fBld = font(13, 600), fTxt = font(12, 400), fMin = font(11, 400);
    int x = S(SIDE_W) + S(26), cw = w - x - S(26);
    gHasMonZip = 0;

    text_xy(dc, fHead, C_TEXT, x, S(22), S(200), tr(STR_TAB_MON));

    if (!gMon.active) {
        RECT c1 = { x, S(68), x + cw, S(168) };
        draw_round_rect(dc, c1, 10, C_CARD, C_EDGE);
        fill(dc, x + S(18), c1.top + S(22), S(8), S(8), C_BLUE);
        text_xy(dc, fBld, C_TEXT, x + S(34), c1.top + S(17), cw - S(52), tr(STR_MON_WAIT_HEAD));
        RECT rs = { x + S(34), c1.top + S(44), x + cw - S(20), c1.bottom - S(16) };
        text_box(dc, fTxt, C_SUB, rs, DT_LEFT | DT_WORDBREAK, tr(STR_MON_WAIT_SUB));

        RECT cL = { x, S(180), x + cw, h - S(22) };
        draw_round_rect(dc, cL, 10, C_CARD, C_EDGE);
        text_xy(dc, fCap, C_CAP, x + S(18), cL.top + S(14), cw - S(36), tr(STR_MON_LOG_CARD));
        text_xy(dc, fTxt, C_MUTED, x + S(18), cL.top + S(44), cw - S(36), tr(STR_MON_WAIT_LOG));
    } else {
        /* Calm right-aligned StatusBanner matching Overview (NO neon border around box!) */
        COLORREF stc = (gMon.state == 4) ? C_BAD : (gMon.state == 3) ? C_WARN : (gMon.state == 2) ? C_BLUE : C_OK;
        PswStrId sid = (gMon.state == 4) ? STR_MON_STALL : (gMon.state == 3) ? STR_MON_SLOW : (gMon.state == 2) ? STR_MON_FINAL : STR_MON_ACTIVE;
        fill(dc, w - S(26) - S(320), S(34), S(8), S(8), stc);
        text_xy(dc, fTxt, C_BODY, w - S(26) - S(304), S(29), S(304), tr(sid));
        if (gMon.state == 4 && gVolCount > 0 && !gZipBusy) {
            gRcMonZip.left = w - S(26) - S(160); gRcMonZip.top = S(68);
            gRcMonZip.right = w - S(26); gRcMonZip.bottom = S(98);
            gHasMonZip = 1;
            draw_round_rect(dc, gRcMonZip, 10, C_BTN, C_BTN_BDR);
            text_box(dc, fTxt, C_TEXT, gRcMonZip, DT_CENTER | DT_VCENTER | DT_SINGLELINE, tr(STR_ZIP_CREATE));
        }

        /* Unified 4-column Facts strip matching PageOverview (clean Phase string, no raw .exe list) */
        RECT rF = { x, S(68), x + cw, S(136) };
        draw_round_rect(dc, rF, 10, C_CARD, C_EDGE);
        wchar_t kv[4][48];
        swprintf(kv[0], 48, L"%.2f GB", (double)gMon.written_bytes / (1024.0 * 1024.0 * 1024.0));
        swprintf(kv[1], 48, L"%.0f MB/s", gMon.inst_mbs > 0.5 ? gMon.inst_mbs : gMon.avg_mbs);
        lstrcpynW(kv[2], tr(gMon.finalizing ? STR_PHASE_FINAL : STR_PHASE_COPY), 48);
        swprintf(kv[3], 48, L"%02d:%02d", gMon.elapsed_sec / 60, gMon.elapsed_sec % 60);
        const PswStrId kl[4] = { STR_MON_WRITTEN, STR_MON_SPEED, STR_MON_PHASE, STR_MON_ELAPSED };
        int fwcol = cw / 4;
        for (int i = 0; i < 4; i++) {
            int fx = x + i * fwcol;
            if (i > 0) fill(dc, fx, rF.top + S(12), 1, S(44), C_DIV);
            text_xy(dc, fCap, C_CAP, fx + S(14), rF.top + S(11), fwcol - S(20), tr(kl[i]));
            text_xy(dc, i == 2 ? fBld : fFVal, C_TEXT, fx + S(14), rF.top + S(31), fwcol - S(20), kv[i]);
        }

        /* Smooth Line-Graph Card matching PSWDashboard.ps1 Draw-Spark (#161616 inset + #3A86E0 stroke) */
        RECT cG = { x, S(148), x + cw, S(334) };
        draw_round_rect(dc, cG, 10, C_CARD, C_EDGE);
        text_xy(dc, fCap, C_CAP, cG.left + S(16), cG.top + S(12), S(320), tr(STR_MON_GRAPH_CAP));

        RECT gIn = { cG.left + S(16), cG.top + S(36), cG.right - S(16), cG.bottom - S(30) };
        draw_round_rect(dc, gIn, 8, C_CARD_IN, C_EDGE);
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
        text_right(dc, fMin, C_MUTED, cG.right - S(220), cG.bottom - S(22), S(204), gscale);

        /* Live Activity Card */
        RECT cL = { x, S(346), x + cw, h - S(22) };
        draw_round_rect(dc, cL, 10, C_CARD, C_EDGE);
        text_xy(dc, fCap, C_CAP, cL.left + S(16), cL.top + S(12), cw - S(32), tr(STR_MON_LOG_CARD));
        int ly = cL.top + S(38);
        int start = gMon.log_count > 5 ? gMon.log_count - 5 : 0;
        for (int i = start; i < gMon.log_count; i++, ly += S(31)) {
            if (i > start) fill(dc, cL.left + S(16), ly - S(7), cw - S(32), 1, C_DIV);
            text_xy(dc, fTxt, i == gMon.log_count - 1 ? C_TEXT : C_SUB, cL.left + S(16), ly, cw - S(32), gMon.log_lines[i]);
        }
    }

    DeleteObject(fHead); DeleteObject(fCap); DeleteObject(fFVal); DeleteObject(fBld); DeleteObject(fTxt); DeleteObject(fMin);
}

static void paint_tab_tools(HDC dc, int w, int h)
{
    (void)h;
    HFONT fHead = font(24, 600), fBld = font(14, 600), fSub = font(12, 400), fBtn = font(13, 600), fPill = font(12, 600);
    int x = S(SIDE_W) + S(26), cw = w - x - S(26);

    text_xy(dc, fHead, C_TEXT, x, S(22), S(240), tr(STR_TAB_TOOLS));

    /* Exact mirror of Desktop PageTools: ONE clean card with 4 essential rows (Support-ZIP, Secure Boot + CKS, USB BOT fallback, Sprache) */
    RECT cT = { x, S(68), x + cw, S(452) };
    draw_round_rect(dc, cT, 10, C_CARD, C_EDGE);

    int rowH = S(96), ry = cT.top;
    gHasToolsVol = (gVolCount > 0);
    gHasToolsZip = (gVolCount > 0 && !gZipBusy);
    gHasToolsCks = (!gCksBusy);
    gHasToolsBot = (!gBotBusy);
    gHasToolsLang = 1;

    /* Row 1: Support zip */
    text_xy(dc, fBld, C_TEXT, x + S(20), ry + S(16), S(260), tr(STR_TOOLS_ZIP_TITLE));
    RECT rzd = { x + S(20), ry + S(40), x + cw - S(290), ry + S(74) };
    text_box(dc, fSub, C_SUB, rzd, DT_LEFT | DT_WORDBREAK, tr(STR_TOOLS_ZIP_DESC));
    if (gZipStatus[0]) text_xy(dc, fSub, gZipOk == 0 ? C_BAD : C_BODY, x + S(20), ry + S(73), cw - S(290), gZipStatus);

    gRcToolsZip.right = x + cw - S(20); gRcToolsZip.left = gRcToolsZip.right - S(124);
    gRcToolsZip.top = ry + S(30); gRcToolsZip.bottom = ry + S(64);
    draw_round_rect(dc, gRcToolsZip, 10, gZipBusy ? C_BTN : (gHoverId == 601 ? C_BLUE_H : C_BLUE), C_BLUE);
    text_box(dc, fBtn, RGB(0xFF, 0xFF, 0xFF), gRcToolsZip, DT_CENTER | DT_VCENTER | DT_SINGLELINE,
             gZipBusy ? L"..." : tr(STR_ZIP_BTN_SHORT));

    gRcToolsVol.right = gRcToolsZip.left - S(10); gRcToolsVol.left = gRcToolsVol.right - S(128);
    gRcToolsVol.top = ry + S(30); gRcToolsVol.bottom = ry + S(64);
    wchar_t vl[48];
    lstrcpynW(vl, tr(STR_VAL_NO_DRIVE), 48);
    if (gVolCount > 0) {
        PswVolInfo *v = &gVols[gZipVolIdx % gVolCount];
        swprintf(vl, 48, L"%lc: %ls (%.0f GB)", v->letter, v->fs, (double)v->free_mb / 1024.0);
    }
    draw_round_rect(dc, gRcToolsVol, 10, gHoverId == 600 ? C_BTN_HOV : C_BTN, C_BTN_BDR);
    text_box(dc, fSub, C_TEXT, gRcToolsVol, DT_CENTER | DT_VCENTER | DT_SINGLELINE, vl);

    /* Row 2: Activate Secure Boot + CKS (offline for pre-CKS Windows installs) */
    ry += rowH;
    fill(dc, x + S(20), ry, cw - S(40), 1, C_DIV);
    text_xy(dc, fBld, C_TEXT, x + S(20), ry + S(16), S(320), tr(STR_TOOLS_CKS_TITLE));
    RECT rcd = { x + S(20), ry + S(40), x + cw - S(160), ry + S(74) };
    text_box(dc, fSub, C_SUB, rcd, DT_LEFT | DT_WORDBREAK, tr(STR_TOOLS_CKS_DESC));
    if (gCksStatus[0]) text_xy(dc, fSub, gCksOk == 0 ? C_BAD : (gCksOk == 1 ? C_OK : C_BODY), x + S(20), ry + S(73), cw - S(160), gCksStatus);

    gRcToolsCks.right = x + cw - S(20); gRcToolsCks.left = gRcToolsCks.right - S(124);
    gRcToolsCks.top = ry + S(30); gRcToolsCks.bottom = ry + S(64);
    draw_round_rect(dc, gRcToolsCks, 10, gCksBusy ? C_BTN : (gHoverId == 602 ? C_BLUE_H : C_BLUE), C_BLUE);
    text_box(dc, fBtn, RGB(0xFF, 0xFF, 0xFF), gRcToolsCks, DT_CENTER | DT_VCENTER | DT_SINGLELINE,
             gCksBusy ? L"..." : tr(STR_TOOLS_CKS_BTN));

    /* Row 3: Offline USB compatibility mode (BOT fallback toggle for external USB OS drives) */
    ry += rowH;
    fill(dc, x + S(20), ry, cw - S(40), 1, C_DIV);
    text_xy(dc, fBld, C_TEXT, x + S(20), ry + S(16), S(340), tr(STR_TOOLS_BOT_TITLE));
    RECT rbd = { x + S(20), ry + S(40), x + cw - S(160), ry + S(74) };
    text_box(dc, fSub, C_SUB, rbd, DT_LEFT | DT_WORDBREAK, tr(STR_TOOLS_BOT_DESC));
    if (gBotStatus[0]) text_xy(dc, fSub, gBotOk == 0 ? C_BAD : (gBotOk == 1 ? C_OK : C_BODY), x + S(20), ry + S(73), cw - S(160), gBotStatus);

    gRcToolsBot.right = x + cw - S(20); gRcToolsBot.left = gRcToolsBot.right - S(124);
    gRcToolsBot.top = ry + S(30); gRcToolsBot.bottom = ry + S(64);
    draw_round_rect(dc, gRcToolsBot, 10, gBotBusy ? C_BTN : (gHoverId == 603 ? C_BTN_HOV : C_BTN), C_BTN_BDR);
    text_box(dc, fBtn, C_TEXT, gRcToolsBot, DT_CENTER | DT_VCENTER | DT_SINGLELINE,
             gBotBusy ? L"..." : tr(STR_TOOLS_BOT_BTN));

    /* Row 4: Language with exact 5 flag+code pill buttons matching dash_tools_de.png */
    ry += rowH;
    fill(dc, x + S(20), ry, cw - S(40), 1, C_DIV);
    int pw = S(62), ph = S(32), pgap = S(5);
    int px0 = (x + cw - S(20)) - (LANG_COUNT * pw + (LANG_COUNT - 1) * pgap);
    text_xy(dc, fBld, C_TEXT, x + S(20), ry + S(18), S(220), tr(STR_TOOLS_LANG_TITLE));
    RECT rld = { x + S(20), ry + S(42), px0 - S(14), ry + S(82) };
    text_box(dc, fSub, C_SUB, rld, DT_LEFT | DT_WORDBREAK, tr(STR_TOOLS_LANG_DESC));
    for (int i = 0; i < LANG_COUNT; i++) {
        int px = px0 + i * (pw + pgap);
        RECT rp = { px, ry + S(32), px + pw, ry + S(32) + ph };
        gRcToolsLang[i] = rp;
        int sel = ((int)gLang == i), hov = (gHoverId == (610 + i));
        COLORREF pbg = sel ? C_SEL_BG : (hov ? C_BTN_HOV : C_SUBCARD);
        COLORREF pbd = sel ? C_BLUE : C_BTN_BDR;
        draw_round_rect_thick(dc, rp, 10, pbg, pbd, sel ? 2 : 1);
        draw_flag(dc, i, px + S(7), rp.top + S(8), S(21), S(15), pbg);
        RECT rt = { px + S(32), rp.top, rp.right - S(3), rp.bottom };
        const wchar_t *code = (i == LANG_ZH && gHasCjkGlyphs > 0) ? L"\x4E2D\x6587" : kLangBadges[i];
        text_box(dc, fPill, C_TEXT, rt, DT_LEFT | DT_VCENTER | DT_SINGLELINE, code);
    }

    DeleteObject(fHead); DeleteObject(fBld); DeleteObject(fSub); DeleteObject(fBtn); DeleteObject(fPill);
}

static void paint_compact(HDC dc, int w, int h)
{
    HFONT fBld = font(13, 600), fSub = font(11, 400), fBtn = font(12, 600);
    fill(dc, 0, 0, w, h, C_SIDE);
    smooth(dc, S(14), S(13), S(28), 0, C_BLUE, C_SIDE);

    COLORREF scol; const wchar_t *stxt;
    compute_overall_health(&scol, &stxt);
    fill(dc, S(50), S(14), S(7), S(7), scol);

    wchar_t line1[96], line2[96];
    if (gMon.active) {
        swprintf(line1, 96, L"%ls  \x00B7  %.2f GB", tr(STR_INSTALL_HEAD), (double)gMon.written_bytes / (1024.0 * 1024.0 * 1024.0));
        swprintf(line2, 96, L"%.0f MB/s  \x00B7  %02d:%02d", gMon.inst_mbs > 0.5 ? gMon.inst_mbs : gMon.avg_mbs, gMon.elapsed_sec / 60, gMon.elapsed_sec % 60);
    } else {
        swprintf(line1, 96, L"PSWloader WinPE");
        swprintf(line2, 96, L"%ls", stxt);
    }
    text_xy(dc, fBld, C_TEXT, S(64), S(9),  w - S(204), line1);
    text_xy(dc, fSub, C_SUB,  S(64), S(29), w - S(204), line2);

    gRcExpand.right = w - S(14); gRcExpand.left = gRcExpand.right - S(124);
    gRcExpand.top = S(11); gRcExpand.bottom = h - S(11);
    draw_round_rect(dc, gRcExpand, 10, gHoverId == 302 ? C_BTN_HOV : C_BTN, C_BTN_BDR);
    text_box(dc, fBtn, C_TEXT, gRcExpand, DT_CENTER | DT_VCENTER | DT_SINGLELINE, tr(STR_EXPAND_BTN));

    HBRUSH eb = CreateSolidBrush(C_EDGE); RECT rf = { 0, 0, w, h }; FrameRect(dc, &rf, eb); DeleteObject(eb);
    DeleteObject(fBld); DeleteObject(fSub); DeleteObject(fBtn);
}

static void paint(HDC dc, int w, int h)
{
    gHasStatusLink = gHasOverviewMon = gHasHealthMon = gHasHealthZip = gHasHealthAct = gHasMonZip = 0;
    gHasToolsVol = gHasToolsZip = gHasToolsCks = gHasToolsBot = gHasToolsLang = 0;
    if (gFull) {
        if (gLangScreen)        paint_lang_picker(dc, w, h);
        else if (gCompatScreen) paint_compat_warning(dc, w, h);
        else                    paint_full_status(dc, w, h);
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

    HBRUSH eb = CreateSolidBrush(C_EDGE); RECT r = { 0, 0, w, h }; FrameRect(dc, &r, eb); DeleteObject(eb);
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
    int wantMode = gFull ? (gLangScreen ? 3 : (gCompatScreen ? 4 : 1)) : (gCompact ? 2 : 0);
    if (gWasMode == wantMode) return;
    gWasMode = wantMode;
    if (gFull) {
        int interactive = (gLangScreen || gCompatScreen);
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
    gFull = 0;
    fit(hw);
    InvalidateRect(hw, NULL, FALSE);
    gPendingFocusSetup = focus_windows_setup(hw) ? 0 : 20;
}

static void confirm_compat_continue(HWND hw)
{
    gCompatConfirmed = 1;
    gCompatScreen = 0;
    gFull = 0;
    gWarn = 1;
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
    if (gFull) return 0;
    if (gCompact) return pt_in(gRcExpand, x, y) ? 302 : 0;
    if (pt_in(gRcCompactBtn, x, y)) return 301;
    for (int i = 0; i < TAB_COUNT; i++) if (pt_in(gRcTabs[i], x, y)) return 400 + i;
    if (gTab == TAB_OVERVIEW) {
        if (gHasStatusLink && pt_in(gRcStatusLink, x, y)) return 400 + TAB_HEALTH;
        if (gHasOverviewMon && pt_in(gRcOverviewMon, x, y)) return 400 + TAB_MON;
    }
    if (gTab == TAB_HEALTH) {
        if (gHasHealthZip && pt_in(gRcHealthZip, x, y)) return 501;
        if (gHasHealthMon && pt_in(gRcHealthMon, x, y)) return 502;
        if (gHasHealthAct && pt_in(gRcHealthAct, x, y)) return 400 + TAB_MON;
    }
    if (gTab == TAB_MON && gHasMonZip && pt_in(gRcMonZip, x, y)) return 503;
    if (gTab == TAB_TOOLS) {
        if (gHasToolsVol && pt_in(gRcToolsVol, x, y)) return 600;
        if (gHasToolsZip && pt_in(gRcToolsZip, x, y)) return 601;
        if (gHasToolsCks && pt_in(gRcToolsCks, x, y)) return 602;
        if (gHasToolsBot && pt_in(gRcToolsBot, x, y)) return 603;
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

        if (gFull && (gLangScreen || gCompatScreen) && GetForegroundWindow() != hw) force_foreground(hw);
        if (!gFull && gPendingFocusSetup > 0) {
            gPendingFocusSetup--;
            if (focus_windows_setup(hw)) gPendingFocusSetup = 0;
        }

        if (++gPoll % 8 == 0) {
            reload_diag_files();
            scan_writable_vols();
            if (!gMon.active) {
                wchar_t tgt = detect_setup_installing();
                if (tgt) {
                    gInstalling = 1;
                    monitor_begin_target(tgt);
                    if (!gTabAutoSwitched) { gTab = TAB_MON; gTabAutoSwitched = 1; gCompact = 0; }
                    if (gLangScreen) confirm_lang_picker(hw);
                    else fit(hw);
                }
            }
            dirty = 1;
        }
        if (gMon.active) { monitor_poll(); if (gTab == TAB_MON || gCompact) dirty = 1; }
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
        } else if (id == 502) {
            gTab = TAB_MON; InvalidateRect(hw, NULL, FALSE);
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
    detect_cjk_glyphs();
    load_saved_lang();
    load_status_file();

    if (argc >= 4 && !lstrcmpW(argv[2], L"--bmp")) {
        load_preview_samples();
        if (argc >= 6) { int l = parse_lang_str(argv[5]); if (l >= 0) gLang = (PswLang)l; }
        gFull = 0; gLangScreen = 0; gRestart = 0; gCompact = 0; gTab = TAB_OVERVIEW;
        if (argc >= 5) {
            if (!lstrcmpiW(argv[4], L"lang"))            { gFull = 1; gLangScreen = 1; }
            else if (!lstrcmpiW(argv[4], L"compat"))     { gFull = 1; gCompatScreen = 1; gCompatReason = 1; lstrcpynW(gCompatDetail, L"10.0.26100.1742", 96); }
            else if (!lstrcmpiW(argv[4], L"checking"))   { gFull = 1; gLangScreen = 0; gRestart = 0; }
            else if (!lstrcmpiW(argv[4], L"installing")) { gInstalling = 1; gTab = TAB_MON; }
            else if (!lstrcmpiW(argv[4], L"hardware"))   { gTab = TAB_OVERVIEW; }
            else if (!lstrcmpiW(argv[4], L"health"))     { gTab = TAB_HEALTH; }
            else if (!lstrcmpiW(argv[4], L"monitor"))    { gTab = TAB_MON; }
            else if (!lstrcmpiW(argv[4], L"tools"))      { gTab = TAB_TOOLS; }
            else if (!lstrcmpiW(argv[4], L"compact"))    { gCompact = 1; }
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
    if (gFull && (gLangScreen || gCompatScreen)) {
        ShowWindow(gHwnd, SW_SHOW);
        force_foreground(gHwnd);
    } else {
        ShowWindow(gHwnd, SW_SHOWNOACTIVATE);
    }
    UpdateWindow(gHwnd); SetTimer(gHwnd, 1, 250, NULL);
    MSG m; while (GetMessageW(&m, NULL, 0, 0) > 0) { TranslateMessage(&m); DispatchMessage(&m); }
    return 0;
}
