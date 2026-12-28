/* pswui_data.h - Hardware, Drive, Support-ZIP, and Live Install Monitor data model for pswui */
#ifndef PSWUI_DATA_H
#define PSWUI_DATA_H

#include <windows.h>
#include <tlhelp32.h>
#include <wchar.h>
#include <stdio.h>
#include <stdlib.h>
#include "pswui_i18n.h"

#define MAX_PROBED_DISKS 8
#define MAX_VOLS 16
#define MON_HIST 120

typedef struct {
    long num;
    int size_gb;
    wchar_t role[16];     /* install, target, other */
    wchar_t model[128];
    wchar_t bus[24];
    wchar_t pkey[32];
    wchar_t plabel[64];
    int is_hdd;
    int port_fast;
    int read_mbs;
    int write_mbs;
    int verdict_lvl;      /* 0=ok, 1=warn, 2=bad */
    wchar_t vcode[32];
} PswDriveInfo;

typedef struct {
    wchar_t model[64];
    int is_pro;
    wchar_t cpu[128];
    wchar_t gpu[128];
    wchar_t bios[128];
    wchar_t win_build[32];
    unsigned long long ram_tot;
    unsigned long long ram_free;
    int testsigning;
    int secureboot;
    wchar_t xhci[128];
    int xhci_1msi;
    wchar_t nvme[96];
    int nvme_present;
    int nvme_flt;
    wchar_t net[96];
    int cks;
    int loaded;
} PswSysInfo;

typedef struct {
    wchar_t letter;
    wchar_t fs[32];
    wchar_t label[64];
    unsigned long long free_mb;
    unsigned long long total_mb;
} PswVolInfo;

typedef struct {
    int active;
    int finalizing;
    wchar_t target_letter;
    DWORD start_tick;
    DWORD last_growth_tick;
    DWORD last_poll_tick;
    ULONGLONG base_used_bytes;
    ULONGLONG last_used_bytes;
    ULONGLONG written_bytes;
    double inst_mbs;
    double avg_mbs;
    int idle_sec;
    int elapsed_sec;
    int state;              /* 0=waiting, 1=copying, 2=finalizing, 3=slow, 4=stalled */
    int hist_mbs[MON_HIST];
    int hist_pos;
    int hist_count;
    wchar_t active_procs[128];
    wchar_t log_lines[7][160];
    int log_count;
    ULONGLONG last_setup_io;
    DWORD last_log_beat_tick;
    DWORD last_json_tick;
    DWORD last_proc_tick;
    int preview_mode;
} PswMonState;

static wchar_t gStickLetter = 0;
static PswDriveInfo gDrives[MAX_PROBED_DISKS];
static int gDriveCount = 0;
static int gStickDisk = -1;
static PswSysInfo gSys;
static PswVolInfo gVols[MAX_VOLS];
static int gVolCount = 0;
static int gZipVolIdx = 0;
static volatile int gZipBusy = 0;
static wchar_t gZipStatus[180] = L"";
static int gZipOk = -1;     /* -1=idle, 0=err, 1=ok */
static volatile int gCksBusy = 0;
static wchar_t gCksStatus[180] = L"";
static int gCksOk = -1;     /* -1=idle, 0=err, 1=ok */
static volatile int gBotBusy = 0;
static wchar_t gBotStatus[180] = L"";
static int gBotOk = -1;     /* -1=idle, 0=err, 1=ok */
static int gShareDiag = 1;  /* default active (1 = enabled, 0 = disabled) */
static int gEnableSmooth = 0;  /* optional fursonek/smooth lightweight shell (0 = stock taskbar, 1 = enable Smooth) */
static PswMonState gMon;

static int parse_lang_str(const wchar_t *s)
{
    if (!s || !s[0]) return -1;
    if (!_wcsnicmp(s, L"de", 2)) return LANG_DE;
    if (!_wcsnicmp(s, L"es", 2)) return LANG_ES;
    if (!_wcsnicmp(s, L"fr", 2)) return LANG_FR;
    if (!_wcsnicmp(s, L"pt", 2)) return LANG_PT;
    if (!_wcsnicmp(s, L"zh", 2)) return LANG_ZH;
    if (!_wcsnicmp(s, L"en", 2)) return LANG_EN;
    return -1;
}

static void save_lang_choice(PswLang lang)
{
    gLang = lang;
    CreateDirectoryW(L"X:\\PSW", NULL);
    const wchar_t *code = kLangCodes[(int)lang];
    char u8[16] = "";
    WideCharToMultiByte(CP_UTF8, 0, code, -1, u8, sizeof u8, NULL, NULL);
    FILE *f = fopen("X:\\PSW\\language.txt", "wb");
    if (f) { fwrite(u8, 1, strlen(u8), f); fclose(f); }
    if (gStickLetter >= L'C' && gStickLetter <= L'Z' && gStickLetter != L'X') {
        wchar_t sp[MAX_PATH];
        swprintf(sp, MAX_PATH, L"%lc:\\PSW", gStickLetter);
        CreateDirectoryW(sp, NULL);
        swprintf(sp, MAX_PATH, L"%lc:\\PSW\\winpe-language.txt", gStickLetter);
        FILE *f2 = _wfopen(sp, L"wb");
        if (f2) { fwrite(u8, 1, strlen(u8), f2); fclose(f2); }
    }
}

static int load_saved_lang(void)
{
    wchar_t paths[2][MAX_PATH];
    wcscpy(paths[0], L"X:\\PSW\\language.txt");
    paths[1][0] = 0;
    if (gStickLetter >= L'C' && gStickLetter <= L'Z' && gStickLetter != L'X') {
        swprintf(paths[1], MAX_PATH, L"%lc:\\PSW\\winpe-language.txt", gStickLetter);
    }
    for (int i = 0; i < 2; i++) {
        if (!paths[i][0]) continue;
        FILE *f = _wfopen(paths[i], L"rb");
        if (!f) continue;
        char b[32] = "";
        size_t n = fread(b, 1, sizeof b - 1, f);
        fclose(f);
        if (n > 0) {
            wchar_t w[32] = L"";
            MultiByteToWideChar(CP_UTF8, 0, b, (int)n, w, 32);
            int l = parse_lang_str(w);
            if (l >= 0) { gLang = (PswLang)l; return 1; }
        }
    }
    return 0;
}

static void save_diag_choice(int on)
{
    gShareDiag = on ? 1 : 0;
    CreateDirectoryW(L"X:\\PSW", NULL);
    const char *u8 = gShareDiag ? "1\n" : "0\n";
    FILE *f = fopen("X:\\PSW\\diagnostics.txt", "wb");
    if (f) { fwrite(u8, 1, strlen(u8), f); fclose(f); }
    if (gStickLetter >= L'C' && gStickLetter <= L'Z' && gStickLetter != L'X') {
        wchar_t sp[MAX_PATH];
        swprintf(sp, MAX_PATH, L"%lc:\\PSW", gStickLetter);
        CreateDirectoryW(sp, NULL);
        swprintf(sp, MAX_PATH, L"%lc:\\PSW\\winpe-diagnostics.txt", gStickLetter);
        FILE *f2 = _wfopen(sp, L"wb");
        if (f2) { fwrite(u8, 1, strlen(u8), f2); fclose(f2); }
    }
}

static int load_saved_diag(void)
{
    wchar_t paths[2][MAX_PATH];
    wcscpy(paths[0], L"X:\\PSW\\diagnostics.txt");
    paths[1][0] = 0;
    if (gStickLetter >= L'C' && gStickLetter <= L'Z' && gStickLetter != L'X') {
        swprintf(paths[1], MAX_PATH, L"%lc:\\PSW\\winpe-diagnostics.txt", gStickLetter);
    }
    for (int i = 0; i < 2; i++) {
        if (!paths[i][0]) continue;
        FILE *f = _wfopen(paths[i], L"rb");
        if (!f) continue;
        char b[16] = "";
        size_t n = fread(b, 1, sizeof b - 1, f);
        fclose(f);
        if (n > 0) {
            for (size_t k = 0; k < n; k++) {
                if (b[k] == '0') { gShareDiag = 0; return 1; }
                if (b[k] == '1') { gShareDiag = 1; return 1; }
            }
        }
    }
    return 0;
}

static void save_smooth_choice(int on)
{
    gEnableSmooth = on ? 1 : 0;
    CreateDirectoryW(L"X:\\PSW", NULL);
    const char *u8 = gEnableSmooth ? "1\n" : "0\n";
    FILE *f = fopen("X:\\PSW\\smooth.txt", "wb");
    if (f) { fwrite(u8, 1, strlen(u8), f); fclose(f); }
    if (gStickLetter >= L'C' && gStickLetter <= L'Z' && gStickLetter != L'X') {
        wchar_t sp[MAX_PATH];
        swprintf(sp, MAX_PATH, L"%lc:\\PSW", gStickLetter);
        CreateDirectoryW(sp, NULL);
        swprintf(sp, MAX_PATH, L"%lc:\\PSW\\winpe-smooth.txt", gStickLetter);
        FILE *f2 = _wfopen(sp, L"wb");
        if (f2) { fwrite(u8, 1, strlen(u8), f2); fclose(f2); }
    }
}

static int load_saved_smooth(void)
{
    wchar_t paths[2][MAX_PATH];
    wcscpy(paths[0], L"X:\\PSW\\smooth.txt");
    paths[1][0] = 0;
    if (gStickLetter >= L'C' && gStickLetter <= L'Z' && gStickLetter != L'X') {
        swprintf(paths[1], MAX_PATH, L"%lc:\\PSW\\winpe-smooth.txt", gStickLetter);
    }
    for (int i = 0; i < 2; i++) {
        if (!paths[i][0]) continue;
        FILE *f = _wfopen(paths[i], L"rb");
        if (!f) continue;
        char b[16] = "";
        size_t n = fread(b, 1, sizeof b - 1, f);
        fclose(f);
        if (n > 0) {
            for (size_t k = 0; k < n; k++) {
                if (b[k] == '0') { gEnableSmooth = 0; return 1; }
                if (b[k] == '1') { gEnableSmooth = 1; return 1; }
            }
        }
    }
    return 0;
}

static int read_kv_file(const wchar_t *path, void (*cb)(const wchar_t *k, const wchar_t *v, void *ctx), void *ctx)
{
    FILE *f = _wfopen(path, L"rb");
    if (!f) return 0;
    BYTE *raw = (BYTE *)HeapAlloc(GetProcessHeap(), 0, 65536);
    if (!raw) { fclose(f); return 0; }
    size_t rd = fread(raw, 1, 65535, f);
    fclose(f);
    raw[rd] = 0; raw[rd + 1] = 0;

    static wchar_t wbuf[32768];
    if (rd >= 2 && raw[0] == 0xFF && raw[1] == 0xFE) {
        size_t wc = (rd - 2) / 2; if (wc > 32767) wc = 32767;
        memcpy(wbuf, raw + 2, wc * 2); wbuf[wc] = 0;
    } else {
        const char *p = (const char *)raw;
        size_t len = rd;
        if (len >= 3 && raw[0] == 0xEF && raw[1] == 0xBB && raw[2] == 0xBF) { p += 3; len -= 3; }
        int wn = MultiByteToWideChar(CP_UTF8, 0, p, (int)len, wbuf, 32767);
        wbuf[wn > 0 ? wn : 0] = 0;
    }
    HeapFree(GetProcessHeap(), 0, raw);

    for (wchar_t *p = wbuf; *p;) {
        wchar_t *e = p;
        while (*e && *e != L'\r' && *e != L'\n') e++;
        if (*e) *e++ = 0;
        wchar_t *eq = wcschr(p, L'=');
        if (eq) {
            *eq = 0;
            cb(p, eq + 1, ctx);
        }
        p = e;
        while (*p == L'\r' || *p == L'\n') p++;
    }
    return 1;
}

static void on_drive_kv(const wchar_t *k, const wchar_t *v, void *ctx)
{
    (void)ctx;
    if (!wcscmp(k, L"count")) { gDriveCount = _wtoi(v); if (gDriveCount > MAX_PROBED_DISKS) gDriveCount = MAX_PROBED_DISKS; return; }
    if (!wcscmp(k, L"stick_disk")) { gStickDisk = _wtoi(v); return; }
    if (k[0] == L'd' && k[1] >= L'0' && k[1] <= L'9') {
        int idx = _wtoi(k + 1);
        if (idx < 0 || idx >= MAX_PROBED_DISKS) return;
        const wchar_t *us = wcschr(k, L'_');
        if (!us) return;
        const wchar_t *f = us + 1;
        PswDriveInfo *d = &gDrives[idx];
        if (!wcscmp(f, L"num"))         d->num = _wtol(v);
        else if (!wcscmp(f, L"size"))   d->size_gb = _wtoi(v);
        else if (!wcscmp(f, L"role"))   lstrcpynW(d->role, v, 16);
        else if (!wcscmp(f, L"model"))  lstrcpynW(d->model, v, 128);
        else if (!wcscmp(f, L"bus"))    lstrcpynW(d->bus, v, 24);
        else if (!wcscmp(f, L"pkey"))   lstrcpynW(d->pkey, v, 32);
        else if (!wcscmp(f, L"plabel")) lstrcpynW(d->plabel, v, 64);
        else if (!wcscmp(f, L"hdd"))    d->is_hdd = _wtoi(v);
        else if (!wcscmp(f, L"fast"))   d->port_fast = _wtoi(v);
        else if (!wcscmp(f, L"rmbs"))   d->read_mbs = _wtoi(v);
        else if (!wcscmp(f, L"wmbs"))   d->write_mbs = _wtoi(v);
        else if (!wcscmp(f, L"vlvl"))   d->verdict_lvl = _wtoi(v);
        else if (!wcscmp(f, L"vcode"))  lstrcpynW(d->vcode, v, 32);
    }
}

static void on_sys_kv(const wchar_t *k, const wchar_t *v, void *ctx)
{
    (void)ctx;
    if (!wcscmp(k, L"model"))           lstrcpynW(gSys.model, v, 64);
    else if (!wcscmp(k, L"is_pro"))     gSys.is_pro = _wtoi(v);
    else if (!wcscmp(k, L"cpu"))        lstrcpynW(gSys.cpu, v, 128);
    else if (!wcscmp(k, L"gpu"))        lstrcpynW(gSys.gpu, v, 128);
    else if (!wcscmp(k, L"bios"))       lstrcpynW(gSys.bios, v, 128);
    else if (!wcscmp(k, L"win_build"))  lstrcpynW(gSys.win_build, v, 32);
    else if (!wcscmp(k, L"ram_tot"))    gSys.ram_tot = _wcstoui64(v, NULL, 10);
    else if (!wcscmp(k, L"ram_free"))   gSys.ram_free = _wcstoui64(v, NULL, 10);
    else if (!wcscmp(k, L"testsigning"))gSys.testsigning = _wtoi(v);
    else if (!wcscmp(k, L"secureboot")) gSys.secureboot = _wtoi(v);
    else if (!wcscmp(k, L"xhci"))       lstrcpynW(gSys.xhci, v, 128);
    else if (!wcscmp(k, L"xhci_1msi"))  gSys.xhci_1msi = _wtoi(v);
    else if (!wcscmp(k, L"nvme"))       lstrcpynW(gSys.nvme, v, 96);
    else if (!wcscmp(k, L"nvme_present")) gSys.nvme_present = _wtoi(v);
    else if (!wcscmp(k, L"nvme_flt"))   gSys.nvme_flt = _wtoi(v);
    else if (!wcscmp(k, L"net"))        lstrcpynW(gSys.net, v, 96);
    else if (!wcscmp(k, L"cks"))        gSys.cks = _wtoi(v);
}

static void reload_diag_files(void)
{
    if (gMon.preview_mode) return;
    static FILETIME last_d_ft = { 0, 0 }, last_s_ft = { 0, 0 };
    static DWORD last_d_sz = 0, last_s_sz = 0;
    WIN32_FILE_ATTRIBUTE_DATA a;
    if (GetFileAttributesExW(L"X:\\PSW\\drives.txt", GetFileExInfoStandard, &a) &&
        (a.nFileSizeLow != last_d_sz || CompareFileTime(&a.ftLastWriteTime, &last_d_ft) != 0)) {
        ZeroMemory(gDrives, sizeof gDrives); gDriveCount = 0;
        if (read_kv_file(L"X:\\PSW\\drives.txt", on_drive_kv, NULL)) {
            last_d_sz = a.nFileSizeLow; last_d_ft = a.ftLastWriteTime;
        }
    }
    if (GetFileAttributesExW(L"X:\\PSW\\sysinfo.txt", GetFileExInfoStandard, &a) &&
        (a.nFileSizeLow != last_s_sz || CompareFileTime(&a.ftLastWriteTime, &last_s_ft) != 0)) {
        ZeroMemory(&gSys, sizeof gSys);
        if (read_kv_file(L"X:\\PSW\\sysinfo.txt", on_sys_kv, NULL)) {
            gSys.loaded = 1; last_s_sz = a.nFileSizeLow; last_s_ft = a.ftLastWriteTime;
        }
    }
}

static void scan_writable_vols(void)
{
    if (gMon.preview_mode) return;
    wchar_t prev = (gZipVolIdx < gVolCount) ? gVols[gZipVolIdx].letter : 0;
    gVolCount = 0;
    DWORD mask = GetLogicalDrives();
    for (wchar_t d = L'C'; d <= L'Z' && gVolCount < MAX_VOLS; d++) {
        if (d == L'X' || !(mask & (1u << (d - L'A')))) continue;
        wchar_t root[4] = { d, L':', L'\\', 0 }, fs[32] = L"", lab[64] = L"";
        UINT dt = GetDriveTypeW(root);
        if (dt != DRIVE_FIXED && dt != DRIVE_REMOVABLE) continue;
        DWORD flags = 0;
        if (!GetVolumeInformationW(root, lab, 64, NULL, NULL, &flags, fs, 32)) continue;
        if (flags & FILE_READ_ONLY_VOLUME) continue;
        ULARGE_INTEGER av = {0}, tot = {0}, fr = {0};
        if (!GetDiskFreeSpaceExW(root, &av, &tot, &fr) || fr.QuadPart < 10ULL * 1024 * 1024) continue;
        PswVolInfo *v = &gVols[gVolCount++];
        v->letter = d;
        lstrcpynW(v->fs, fs[0] ? fs : L"FS", 32);
        lstrcpynW(v->label, lab, 64);
        v->free_mb = fr.QuadPart / (1024ULL * 1024);
        v->total_mb = tot.QuadPart / (1024ULL * 1024);
    }
    if (gVolCount > 0) {
        gZipVolIdx = 0;
        for (int i = 0; i < gVolCount; i++) {
            if (prev && gVols[i].letter == prev) { gZipVolIdx = i; break; }
            if (!prev && gStickLetter && gVols[i].letter == gStickLetter) { gZipVolIdx = i; break; }
        }
    } else {
        gZipVolIdx = 0;
    }
}

static void ui_get_rundir(wchar_t *out, size_t cap)
{
    out[0] = 0;
    HANDLE h = CreateFileW(L"X:\\PSW\\run-dir.txt", GENERIC_READ, FILE_SHARE_READ | FILE_SHARE_WRITE, NULL, OPEN_EXISTING, 0, NULL);
    if (h != INVALID_HANDLE_VALUE) {
        char buf[MAX_PATH] = ""; DWORD rd = 0;
        if (ReadFile(h, buf, sizeof(buf) - 1, &rd, NULL) && rd > 0) {
            buf[rd] = 0;
            while (rd > 0 && (buf[rd - 1] == '\r' || buf[rd - 1] == '\n' || buf[rd - 1] == ' ')) buf[--rd] = 0;
            MultiByteToWideChar(CP_ACP, 0, buf, -1, out, (int)cap);
        }
        CloseHandle(h);
    }
    if (!out[0] && gStickLetter) {
        swprintf(out, cap, L"%lc:\\PSWLOGS", gStickLetter);
        CreateDirectoryW(out, NULL);
    } else if (out[0]) {
        CreateDirectoryW(out, NULL);
    }
}

static void mon_push_log(const wchar_t *msg)
{
    if (!msg || !msg[0]) return;
    SYSTEMTIME st; GetLocalTime(&st);
    wchar_t line[160];
    swprintf(line, 160, L"%02u:%02u:%02u  %ls", st.wHour, st.wMinute, st.wSecond, msg);
    if (gMon.log_count < 7) {
        lstrcpynW(gMon.log_lines[gMon.log_count++], line, 160);
    } else {
        for (int i = 0; i < 6; i++) lstrcpynW(gMon.log_lines[i], gMon.log_lines[i + 1], 160);
        lstrcpynW(gMon.log_lines[6], line, 160);
    }
    if (!gMon.preview_mode) {
        CreateDirectoryW(L"X:\\PSW", NULL);
        FILE *f = _wfopen(L"X:\\PSW\\install-monitor.log", L"a, ccs=UTF-8");
        if (f) { fwprintf(f, L"%ls\n", line); fclose(f); }
        wchar_t rd[MAX_PATH]; ui_get_rundir(rd, MAX_PATH);
        if (rd[0]) {
            wchar_t rf[MAX_PATH]; swprintf(rf, MAX_PATH, L"%ls\\install-monitor.log", rd);
            FILE *sf = _wfopen(rf, L"a, ccs=UTF-8");
            if (sf) { fwprintf(sf, L"%ls\n", line); fclose(sf); }
        }
    }
}

static void write_winpe_telemetry_json(const wchar_t *dst_path)
{
    if (!gSys.loaded || gDriveCount == 0) reload_diag_files();
    FILE *f = _wfopen(dst_path, L"w");
    if (!f) return;
    char mdl[128] = "PlayStation 5", pkey[64] = "", plabel[128] = "", lcode[16] = "en", procs[160] = "";
    WideCharToMultiByte(CP_UTF8, 0, gSys.model[0] ? gSys.model : L"PlayStation 5", -1, mdl, 128, NULL, NULL);
    WideCharToMultiByte(CP_UTF8, 0, kLangCodes[(int)gLang], -1, lcode, 16, NULL, NULL);
    WideCharToMultiByte(CP_UTF8, 0, gMon.active_procs, -1, procs, 160, NULL, NULL);

    int t_read = 0; wchar_t t_model[128] = L"";
    for (int i = 0; i < gDriveCount; i++) {
        if (!_wcsicmp(gDrives[i].role, L"target") || (gMon.target_letter && gDrives[i].size_gb >= 16)) {
            WideCharToMultiByte(CP_UTF8, 0, gDrives[i].pkey, -1, pkey, 64, NULL, NULL);
            WideCharToMultiByte(CP_UTF8, 0, gDrives[i].plabel, -1, plabel, 128, NULL, NULL);
            lstrcpynW(t_model, gDrives[i].model, 128);
            t_read = gDrives[i].read_mbs;
            if (!_wcsicmp(gDrives[i].role, L"target")) break;
        }
    }
    char tm8[128] = ""; WideCharToMultiByte(CP_UTF8, 0, t_model, -1, tm8, 128, NULL, NULL);
    fprintf(f,
            "{\n"
            "  \"language\": \"%s\",\n"
            "  \"consoleModel\": \"%s\",\n"
            "  \"isPro\": %s,\n"
            "  \"targetDrive\": \"%c:\",\n"
            "  \"targetModel\": \"%s\",\n"
            "  \"targetPortKey\": \"%s\",\n"
            "  \"targetPortLabel\": \"%s\",\n"
            "  \"targetReadMBs\": %d,\n"
            "  \"installActive\": %s,\n"
            "  \"installState\": %d,\n"
            "  \"writtenMB\": %llu,\n"
            "  \"avgMBs\": %.1f,\n"
            "  \"instMBs\": %.1f,\n"
            "  \"elapsedSec\": %d,\n"
            "  \"idleSec\": %d,\n"
            "  \"procs\": \"%s\"\n"
            "}\n",
            lcode, mdl, gSys.is_pro ? "true" : "false",
            gMon.target_letter ? (char)gMon.target_letter : '?',
            tm8, pkey, plabel, t_read,
            gMon.active ? "true" : "false", gMon.state,
            (unsigned long long)(gMon.written_bytes / (1024ULL * 1024)),
            gMon.avg_mbs, gMon.inst_mbs, gMon.elapsed_sec, gMon.idle_sec, procs);
    fclose(f);
}

static void monitor_begin_target(wchar_t letter)
{
    if (gMon.active && gMon.target_letter == letter) return;
    gMon.active = 1;
    gMon.target_letter = letter;
    gMon.start_tick = GetTickCount();
    gMon.last_growth_tick = gMon.start_tick;
    gMon.last_poll_tick = gMon.start_tick;
    gMon.last_log_beat_tick = gMon.start_tick;
    gMon.last_proc_tick = gMon.start_tick - 3000u;
    gMon.state = 1;
    gMon.written_bytes = 0;

    wchar_t root[4] = { letter, L':', L'\\', 0 };
    ULARGE_INTEGER av = {0}, tot = {0}, fr = {0};
    if (GetDiskFreeSpaceExW(root, &av, &tot, &fr) && tot.QuadPart >= fr.QuadPart) {
        gMon.base_used_bytes = tot.QuadPart - fr.QuadPart;
        gMon.last_used_bytes = gMon.base_used_bytes;
    }
    CreateDirectoryW(L"X:\\PSW", NULL);
    FILE *cf = fopen("X:\\PSW\\install-timeline.csv", "w");
    if (cf) { fprintf(cf, "elapsed_s,written_mb,inst_mbs,avg_mbs,state\n"); fclose(cf); }
    wchar_t msg[128];
    swprintf(msg, 128, tr(STR_MON_LOG_START), letter);
    mon_push_log(msg);
    write_winpe_telemetry_json(L"X:\\PSW\\winpe-telemetry.json");
}

static int monitor_poll(void)
{
    if (gMon.preview_mode || !gMon.active || !gMon.target_letter) return 0;
    DWORD now = GetTickCount();
    int new_elapsed = (int)((now - gMon.start_tick) / 1000u);
    int changed = (new_elapsed != gMon.elapsed_sec);
    gMon.elapsed_sec = new_elapsed;
    DWORD dt_ms = now - gMon.last_poll_tick;
    if (dt_ms < 1000) return changed;
    gMon.last_poll_tick = now;

    wchar_t root[4] = { gMon.target_letter, L':', L'\\', 0 };
    ULARGE_INTEGER av = {0}, tot = {0}, fr = {0};
    ULONGLONG used = gMon.last_used_bytes;
    if (GetDiskFreeSpaceExW(root, &av, &tot, &fr) && tot.QuadPart >= fr.QuadPart) used = tot.QuadPart - fr.QuadPart;
    if (used < gMon.base_used_bytes) gMon.base_used_bytes = used;
    gMon.written_bytes = used - gMon.base_used_bytes;

    LONGLONG delta = (LONGLONG)used - (LONGLONG)gMon.last_used_bytes;
    gMon.last_used_bytes = used;
    double cur_mbs = (delta > 0 && dt_ms > 0) ? (((double)delta / (1024.0 * 1024.0)) / ((double)dt_ms / 1000.0)) : 0.0;
    if (delta > 64 * 1024) gMon.last_growth_tick = now;

    /* Check Setup/DISM process I/O every 3s so snapshots never stall the 1s UI loop */
    if (now - gMon.last_proc_tick >= 3000u) {
        gMon.last_proc_tick = now;
        ULONGLONG proc_io = 0;
        gMon.active_procs[0] = 0;
        HANDLE snap = CreateToolhelp32Snapshot(TH32CS_SNAPPROCESS, 0);
        if (snap != INVALID_HANDLE_VALUE) {
            PROCESSENTRY32W pe; ZeroMemory(&pe, sizeof pe); pe.dwSize = sizeof pe;
            if (Process32FirstW(snap, &pe)) {
                do {
                    if (!_wcsicmp(pe.szExeFile, L"setup.exe") || !_wcsicmp(pe.szExeFile, L"SetupHost.exe") ||
                        !_wcsicmp(pe.szExeFile, L"SetupPrep.exe") || !_wcsicmp(pe.szExeFile, L"dism.exe") ||
                        !_wcsicmp(pe.szExeFile, L"dismhost.exe") || !_wcsicmp(pe.szExeFile, L"TiWorker.exe")) {
                        if (wcslen(gMon.active_procs) + wcslen(pe.szExeFile) + 4 < 128) {
                            if (gMon.active_procs[0]) wcscat(gMon.active_procs, L", ");
                            wcscat(gMon.active_procs, pe.szExeFile);
                        }
                        HANDLE ph = OpenProcess(PROCESS_QUERY_LIMITED_INFORMATION, FALSE, pe.th32ProcessID);
                        if (ph) {
                            IO_COUNTERS ioc; ZeroMemory(&ioc, sizeof ioc);
                            if (GetProcessIoCounters(ph, &ioc)) proc_io += ioc.ReadTransferCount + ioc.WriteTransferCount;
                            CloseHandle(ph);
                        }
                    }
                } while (Process32NextW(snap, &pe));
            }
            CloseHandle(snap);
        }
        if (proc_io > gMon.last_setup_io + 256 * 1024ULL && gMon.last_setup_io > 0) {
            /* Setup/DISM itself moved data */
            if (cur_mbs <= 0.1) gMon.last_growth_tick = now;
        }
        gMon.last_setup_io = proc_io;
    }

    /* Check finalizing phase (<target>:\Windows\System32\drivers\ps5nvmsi.sys or SetupComplete exists) */
    wchar_t drv[MAX_PATH], wsys[MAX_PATH];
    swprintf(drv, MAX_PATH, L"%lc:\\Windows\\System32\\drivers\\ps5nvmsi.sys", gMon.target_letter);
    swprintf(wsys, MAX_PATH, L"%lc:\\Windows\\System32\\config\\SYSTEM", gMon.target_letter);
    if (GetFileAttributesW(drv) != INVALID_FILE_ATTRIBUTES) gMon.finalizing = 1;

    if (cur_mbs > 0.05) {
        gMon.inst_mbs = (gMon.inst_mbs > 0.5) ? (cur_mbs * 0.65 + gMon.inst_mbs * 0.35) : cur_mbs;
    } else {
        gMon.inst_mbs *= 0.5;
        if (gMon.inst_mbs < 0.3) gMon.inst_mbs = 0.0;
    }
    gMon.avg_mbs = (gMon.elapsed_sec > 0) ? (((double)gMon.written_bytes / (1024.0 * 1024.0)) / (double)gMon.elapsed_sec) : 0.0;
    gMon.idle_sec = (int)((now - gMon.last_growth_tick) / 1000u);

    int prev_state = gMon.state;
    if (gMon.idle_sec >= 90) gMon.state = 4;
    else if (gMon.finalizing) gMon.state = 2;
    else if (gMon.idle_sec >= 15 || (cur_mbs < 5.0 && gMon.written_bytes > 0 && gMon.idle_sec >= 6)) gMon.state = 3;
    else gMon.state = 1;

    int sample_val = (int)(gMon.inst_mbs + 0.5);
    if (sample_val > 999) sample_val = 999;
    gMon.hist_mbs[gMon.hist_pos] = sample_val;
    gMon.hist_pos = (gMon.hist_pos + 1) % MON_HIST;
    if (gMon.hist_count < MON_HIST) gMon.hist_count++;

    if (prev_state != gMon.state) {
        if (gMon.state == 2) mon_push_log(tr(STR_MON_LOG_FINAL));
        else if (gMon.state == 4) mon_push_log(tr(STR_MON_LOG_STALL));
    }
    if (now - gMon.last_log_beat_tick >= 30000u) {
        gMon.last_log_beat_tick = now;
        wchar_t msg[128];
        swprintf(msg, 128, tr(STR_MON_LOG_PROG),
                 (double)gMon.written_bytes / (1024.0 * 1024.0 * 1024.0), gMon.avg_mbs, gMon.inst_mbs);
        mon_push_log(msg);
        FILE *cf = fopen("X:\\PSW\\install-timeline.csv", "a");
        if (cf) { fprintf(cf, "%d,%llu,%.1f,%.1f,%d\n", gMon.elapsed_sec, (unsigned long long)(gMon.written_bytes / (1024ULL * 1024)), cur_mbs, gMon.avg_mbs, gMon.state); fclose(cf); }
    }
    if (now - gMon.last_json_tick >= 6000u) {
        gMon.last_json_tick = now;
        write_winpe_telemetry_json(L"X:\\PSW\\winpe-telemetry.json");
        {
            wchar_t rd[MAX_PATH]; ui_get_rundir(rd, MAX_PATH);
            if (rd[0]) {
                wchar_t dst[MAX_PATH];
                swprintf(dst, MAX_PATH, L"%ls\\winpe-telemetry.json", rd);
                write_winpe_telemetry_json(dst);
                swprintf(dst, MAX_PATH, L"%ls\\install-timeline.csv", rd);
                CopyFileW(L"X:\\PSW\\install-timeline.csv", dst, FALSE);
            }
        }
        if (GetFileAttributesW(wsys) != INVALID_FILE_ATTRIBUTES) {
            wchar_t dst[MAX_PATH];
            swprintf(dst, MAX_PATH, L"%lc:\\ProgramData", gMon.target_letter); CreateDirectoryW(dst, NULL);
            swprintf(dst, MAX_PATH, L"%lc:\\ProgramData\\PSWloader", gMon.target_letter); CreateDirectoryW(dst, NULL);
            swprintf(dst, MAX_PATH, L"%lc:\\ProgramData\\PSWloader\\install", gMon.target_letter); CreateDirectoryW(dst, NULL);
            swprintf(dst, MAX_PATH, L"%lc:\\ProgramData\\PSWloader\\install\\winpe-telemetry.json", gMon.target_letter);
            write_winpe_telemetry_json(dst);
        }
    }
    return 1;
}

static DWORD WINAPI supportzip_worker(LPVOID arg)
{
    wchar_t dest = (wchar_t)(ULONG_PTR)arg;
    wchar_t cmd[MAX_PATH + 64];
    wchar_t svc[MAX_PATH] = L"X:\\PSW\\pswsvc.exe";
    if (GetFileAttributesW(svc) == INVALID_FILE_ATTRIBUTES && gStickLetter) {
        swprintf(svc, MAX_PATH, L"%lc:\\PSW\\pswsvc.exe", gStickLetter);
    }
    if (gStickLetter) swprintf(cmd, MAX_PATH + 64, L"\"%ls\" supportzip %lc %lc", svc, dest, gStickLetter);
    else swprintf(cmd, MAX_PATH + 64, L"\"%ls\" supportzip %lc", svc, dest);

    SECURITY_ATTRIBUTES sa = { sizeof sa, NULL, TRUE };
    HANDLE rp = NULL, wp = NULL;
    CreatePipe(&rp, &wp, &sa, 0);
    SetHandleInformation(rp, HANDLE_FLAG_INHERIT, 0);

    STARTUPINFOW si; PROCESS_INFORMATION pi;
    ZeroMemory(&si, sizeof si); ZeroMemory(&pi, sizeof pi);
    si.cb = sizeof si; si.dwFlags = STARTF_USESTDHANDLES | STARTF_USESHOWWINDOW;
    si.hStdOutput = wp; si.hStdError = wp; si.wShowWindow = SW_HIDE;

    DWORD erc = 1;
    char out[512] = "";
    if (CreateProcessW(NULL, cmd, NULL, NULL, TRUE, CREATE_NO_WINDOW, NULL, NULL, &si, &pi)) {
        CloseHandle(wp); wp = NULL;
        DWORD rd = 0, got = 0;
        while (got + 1 < sizeof out && ReadFile(rp, out + got, (DWORD)(sizeof out - 1 - got), &rd, NULL) && rd > 0) got += rd;
        out[got] = 0;
        WaitForSingleObject(pi.hProcess, 60000);
        GetExitCodeProcess(pi.hProcess, &erc);
        CloseHandle(pi.hThread); CloseHandle(pi.hProcess);
    } else {
        if (wp) CloseHandle(wp);
    }
    if (rp) CloseHandle(rp);

    wchar_t wout[512] = L"";
    MultiByteToWideChar(CP_UTF8, 0, out, -1, wout, 512);
    wchar_t *okp = wcsstr(wout, L"OK:");
    if (erc == 0 && okp) {
        wchar_t *e = okp + 3;
        while (*e && *e != L'\r' && *e != L'\n') e++;
        *e = 0;
        lstrcpynW(gZipStatus, okp + 3, 180);
        gZipOk = 1;
    } else {
        swprintf(gZipStatus, 180, tr(STR_ZIP_ERR), (unsigned long)erc);
        gZipOk = 0;
    }
    gZipBusy = 0;
    return 0;
}

static void start_supportzip_async(void)
{
    if (gZipBusy || gVolCount == 0) return;
    wchar_t dest = gVols[gZipVolIdx].letter;
    gZipBusy = 1;
    gZipOk = -1;
    lstrcpynW(gZipStatus, tr(STR_ZIP_WORKING), 180);
    HANDLE ht = CreateThread(NULL, 0, supportzip_worker, (LPVOID)(ULONG_PTR)dest, 0, NULL);
    if (ht) CloseHandle(ht);
    else { gZipBusy = 0; gZipOk = 0; lstrcpynW(gZipStatus, tr(STR_ZIP_THREAD_ERR), 180); }
}

static DWORD WINAPI activatecks_worker(LPVOID arg)
{
    (void)arg;
    wchar_t cmd[MAX_PATH + 64];
    wchar_t cks[MAX_PATH] = L"X:\\PSW\\pswcks.exe";
    if (GetFileAttributesW(cks) == INVALID_FILE_ATTRIBUTES && gStickLetter) {
        swprintf(cks, MAX_PATH, L"%lc:\\PSW\\pswcks.exe", gStickLetter);
    }
    if (gStickLetter) swprintf(cmd, MAX_PATH + 64, L"\"%ls\" --activate %lc:", cks, gStickLetter);
    else swprintf(cmd, MAX_PATH + 64, L"\"%ls\" --activate", cks);

    SECURITY_ATTRIBUTES sa = { sizeof sa, NULL, TRUE };
    HANDLE rp = NULL, wp = NULL;
    CreatePipe(&rp, &wp, &sa, 0);
    SetHandleInformation(rp, HANDLE_FLAG_INHERIT, 0);

    STARTUPINFOW si; PROCESS_INFORMATION pi;
    ZeroMemory(&si, sizeof si); ZeroMemory(&pi, sizeof pi);
    si.cb = sizeof si; si.dwFlags = STARTF_USESTDHANDLES | STARTF_USESHOWWINDOW;
    si.hStdOutput = wp; si.hStdError = wp; si.wShowWindow = SW_HIDE;

    DWORD erc = 1;
    char out[512] = "";
    if (CreateProcessW(NULL, cmd, NULL, NULL, TRUE, CREATE_NO_WINDOW, NULL, NULL, &si, &pi)) {
        CloseHandle(wp); wp = NULL;
        DWORD rd = 0, got = 0;
        while (got + 1 < sizeof out && ReadFile(rp, out + got, (DWORD)(sizeof out - 1 - got), &rd, NULL) && rd > 0) got += rd;
        out[got] = 0;
        WaitForSingleObject(pi.hProcess, 60000);
        GetExitCodeProcess(pi.hProcess, &erc);
        CloseHandle(pi.hThread); CloseHandle(pi.hProcess);
    } else {
        if (wp) CloseHandle(wp);
    }
    if (rp) CloseHandle(rp);

    wchar_t wout[512] = L"";
    MultiByteToWideChar(CP_UTF8, 0, out, -1, wout, 512);
    wchar_t *okp = wcsstr(wout, L"OK:");
    wchar_t *errp = wcsstr(wout, L"ERR:");
    if (erc == 0 && okp) {
        lstrcpynW(gCksStatus, tr(STR_TOOLS_CKS_OK), 180);
        gCksOk = 1;
    } else if (errp) {
        wchar_t *e = errp + 4;
        while (*e && *e != L'\r' && *e != L'\n') e++;
        *e = 0;
        lstrcpynW(gCksStatus, errp + 4, 180);
        gCksOk = 0;
    } else {
        swprintf(gCksStatus, 180, tr(STR_TOOLS_CKS_FAIL), (unsigned long)erc);
        gCksOk = 0;
    }
    gCksBusy = 0;
    return 0;
}

static void start_activatecks_async(void)
{
    if (gCksBusy) return;
    gCksBusy = 1;
    gCksOk = -1;
    lstrcpynW(gCksStatus, tr(STR_TOOLS_CKS_RUNNING), 180);
    HANDLE ht = CreateThread(NULL, 0, activatecks_worker, NULL, 0, NULL);
    if (ht) CloseHandle(ht);
    else { gCksBusy = 0; gCksOk = 0; lstrcpynW(gCksStatus, tr(STR_ZIP_THREAD_ERR), 180); }
}

static DWORD WINAPI usbbot_worker(LPVOID arg)
{
    (void)arg;
    wchar_t cmd[MAX_PATH + 64];
    wchar_t svc[MAX_PATH] = L"X:\\PSW\\pswsvc.exe";
    if (GetFileAttributesW(svc) == INVALID_FILE_ATTRIBUTES && gStickLetter) {
        swprintf(svc, MAX_PATH, L"%lc:\\PSW\\pswsvc.exe", gStickLetter);
    }
    swprintf(cmd, MAX_PATH + 64, L"\"%ls\" usbbot toggle", svc);

    SECURITY_ATTRIBUTES sa = { sizeof sa, NULL, TRUE };
    HANDLE rp = NULL, wp = NULL;
    CreatePipe(&rp, &wp, &sa, 0);
    SetHandleInformation(rp, HANDLE_FLAG_INHERIT, 0);

    STARTUPINFOW si; PROCESS_INFORMATION pi;
    ZeroMemory(&si, sizeof si); ZeroMemory(&pi, sizeof pi);
    si.cb = sizeof si; si.dwFlags = STARTF_USESTDHANDLES | STARTF_USESHOWWINDOW;
    si.hStdOutput = wp; si.hStdError = wp; si.wShowWindow = SW_HIDE;

    DWORD erc = 1;
    char out[512] = "";
    if (CreateProcessW(NULL, cmd, NULL, NULL, TRUE, CREATE_NO_WINDOW, NULL, NULL, &si, &pi)) {
        CloseHandle(wp); wp = NULL;
        DWORD rd = 0, got = 0;
        while (got + 1 < sizeof out && ReadFile(rp, out + got, (DWORD)(sizeof out - 1 - got), &rd, NULL) && rd > 0) got += rd;
        out[got] = 0;
        WaitForSingleObject(pi.hProcess, 30000);
        GetExitCodeProcess(pi.hProcess, &erc);
        CloseHandle(pi.hThread); CloseHandle(pi.hProcess);
    } else {
        if (wp) CloseHandle(wp);
    }
    if (rp) CloseHandle(rp);

    wchar_t wout[512] = L"";
    MultiByteToWideChar(CP_UTF8, 0, out, -1, wout, 512);
    wchar_t *botp = wcsstr(wout, L"OK:BOT:");
    wchar_t *uasp = wcsstr(wout, L"OK:UASP:");
    wchar_t *errp = wcsstr(wout, L"ERR:");
    if (erc == 0 && (botp || uasp)) {
        wchar_t *drv = botp ? (botp + 7) : (uasp + 8);
        wchar_t dstr[16] = L"C:";
        if (drv[0] >= L'C' && drv[0] <= L'Z') { dstr[0] = drv[0]; dstr[1] = L':'; dstr[2] = 0; }
        swprintf(gBotStatus, 180, tr(botp ? STR_TOOLS_BOT_OK_BOT : STR_TOOLS_BOT_OK_UASP), dstr);
        gBotOk = 1;
    } else if (errp) {
        wchar_t *e = errp + 4;
        while (*e && *e != L'\r' && *e != L'\n') e++;
        *e = 0;
        lstrcpynW(gBotStatus, errp + 4, 180);
        gBotOk = 0;
    } else {
        swprintf(gBotStatus, 180, tr(STR_TOOLS_BOT_FAIL), (unsigned long)erc);
        gBotOk = 0;
    }
    gBotBusy = 0;
    return 0;
}

static void start_usbbot_async(void)
{
    if (gBotBusy) return;
    gBotBusy = 1;
    gBotOk = -1;
    lstrcpynW(gBotStatus, tr(STR_TOOLS_BOT_RUNNING), 180);
    HANDLE ht = CreateThread(NULL, 0, usbbot_worker, NULL, 0, NULL);
    if (ht) CloseHandle(ht);
    else { gBotBusy = 0; gBotOk = 0; lstrcpynW(gBotStatus, tr(STR_ZIP_THREAD_ERR), 180); }
}

static void load_preview_samples(void)
{
    gMon.preview_mode = 1;
    gStickLetter = L'D';
    gDriveCount = 3;
    ZeroMemory(gDrives, sizeof gDrives);

    gDrives[0].num = 0; gDrives[0].size_gb = 931; wcscpy(gDrives[0].role, L"target");
    wcscpy(gDrives[0].model, L"WD_BLACK SN850P 1TB"); wcscpy(gDrives[0].bus, L"NVMe");
    wcscpy(gDrives[0].plabel, L"Internal M.2 NVMe"); gDrives[0].port_fast = 1;
    gDrives[0].read_mbs = 2140; gDrives[0].write_mbs = -1; gDrives[0].verdict_lvl = 0; wcscpy(gDrives[0].vcode, L"nvme_ok");

    gDrives[1].num = 1; gDrives[1].size_gb = 465; wcscpy(gDrives[1].role, L"install");
    wcscpy(gDrives[1].model, L"Seagate Mobile HDD 500GB"); wcscpy(gDrives[1].bus, L"USB");
    wcscpy(gDrives[1].plabel, L"Type-C Front (10G)"); gDrives[1].is_hdd = 1; gDrives[1].port_fast = 1;
    gDrives[1].read_mbs = 94; gDrives[1].write_mbs = 62; gDrives[1].verdict_lvl = 1; wcscpy(gDrives[1].vcode, L"fast_port_hdd");

    gDrives[2].num = 2; gDrives[2].size_gb = 29; wcscpy(gDrives[2].role, L"target");
    wcscpy(gDrives[2].model, L"SanDisk Ultra USB 3.0"); wcscpy(gDrives[2].bus, L"USB");
    wcscpy(gDrives[2].plabel, L"USB 2.0 Front"); gDrives[2].port_fast = 0;
    gDrives[2].read_mbs = 38; gDrives[2].write_mbs = -1; gDrives[2].verdict_lvl = 2; wcscpy(gDrives[2].vcode, L"usb3_on_usb2_port");

    ZeroMemory(&gSys, sizeof gSys);
    gSys.loaded = 1; gSys.is_pro = 1;
    wcscpy(gSys.model, L"PlayStation 5 Pro");
    wcscpy(gSys.cpu, L"AMD Zen 2 (PS5 Pro Custom CPU)");
    wcscpy(gSys.gpu, L"PCI\\VEN_1002&DEV_13DA (Viola)");
    wcscpy(gSys.bios, L"PSWloader r6.2.61");
    wcscpy(gSys.win_build, L"26100");
    gSys.ram_tot = 10240; gSys.ram_free = 8640; gSys.testsigning = 1; gSys.secureboot = 0;
    wcscpy(gSys.xhci, L"13DE(1 MSI), 13DD(1 MSI)"); gSys.xhci_1msi = 1;
    wcscpy(gSys.nvme, L"Present (ps5nvmsi active)"); gSys.nvme_present = 1; gSys.nvme_flt = 1;
    wcscpy(gSys.net, L"MT7925 Wi-Fi 7, GbE LAN"); gSys.cks = 1;

    gVolCount = 2; gZipVolIdx = 0;
    gVols[0].letter = L'D'; wcscpy(gVols[0].fs, L"FAT32"); wcscpy(gVols[0].label, L"PSWLOADER"); gVols[0].free_mb = 28410; gVols[0].total_mb = 32768;
    gVols[1].letter = L'C'; wcscpy(gVols[1].fs, L"NTFS");  wcscpy(gVols[1].label, L"Windows");   gVols[1].free_mb = 420100; gVols[1].total_mb = 476900;
    wcscpy(gZipStatus, L"D:\\PSW-WinPE-Support-20261222-061500.zip"); gZipOk = 1;

    gMon.active = 1; gMon.state = 1; gMon.target_letter = L'C';
    gMon.written_bytes = 6420ULL * 1024 * 1024;
    gMon.inst_mbs = 184.0; gMon.avg_mbs = 162.0; gMon.elapsed_sec = 41; gMon.idle_sec = 0;
    wcscpy(gMon.active_procs, L"setuphost.exe, dismhost.exe");
    const int s[] = { 12,45,98,142,168,195,210,185,176,164,190,205,188,172,155,168,180,192,204,198,176,165,184 };
    int sc = (int)(sizeof s / sizeof s[0]);
    for (int i = 0; i < sc; i++) gMon.hist_mbs[i] = s[i];
    gMon.hist_pos = sc % MON_HIST; gMon.hist_count = sc;
    gMon.log_count = 4;
    wcscpy(gMon.log_lines[0], L"06:14:20  Target C:\\ active - monitoring copy & DISM activity");
    wcscpy(gMon.log_lines[1], L"06:14:42  nvmewatch: ps5nvmsi + ps5m2flt ready for offline handoff");
    wcscpy(gMon.log_lines[2], L"06:14:50  Progress: 4.18 GB written (avg 158 MB/s, now 192 MB/s)");
    wcscpy(gMon.log_lines[3], L"06:15:01  Progress: 6.42 GB written (avg 162 MB/s, now 184 MB/s)");
}

#endif
