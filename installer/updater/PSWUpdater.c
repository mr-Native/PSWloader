/* PSWUpdater.c - version-independent updater launcher for PSWloader Windows 11 installations.
 * Reads installed version (C:\ProgramData\PSWloader\version.json) and package metadata
 * (<dir>\payload\version.json), confirms the upgrade, warns if PSWloader.elf also needs
 * updating, runs <dir>\engine\PSWUpdate.ps1 elevated, and prompts to restart Windows.
 * v1.1: blocks a downgrade (package older than the installed version) with a notice, exit code 3.
 * v1.2: the dialogs in the look of the PSWloader windows (engine\PSWDialog.ps1, WPF); a plain message box if that fails;
 *         a progress window (engine\PSWProgress.ps1: percentage + one line per step) instead of the console window.
 * v1.3.1: payload version.json "minInstalled" - an older installation is not updated (notice, exit code 3).
 * v1.4 (PSWloader v1.3.2): runs without an administrator prompt (manifest asInvoker). With the PSWloader Dashboard and its
 *         task "PSWloader Update" installed it opens the Dashboard's Updates page and ends - the update runs there (the SYSTEM
 *         task fetches the package of this version from GitHub, progress and restart in the Dashboard). Otherwise (an older
 *         installation, or /legacy) it restarts itself elevated (one prompt) and updates as before.
 * v1.5: an updater older than the installation opens the Dashboard's Updates page too (it shows the installed and the
 *         newest version) instead of the "newer PSWloader is installed" window - with the Dashboard no window of its own.
 * v1.3.1: the result dialog says first that the update is installed and a restart applies it; warnings are listed by their
 *         own text (C:\PSWSetup\Update\last-warnings.txt, first three) instead of a general "could not be updated". */
#ifndef _WIN32_WINNT
#define _WIN32_WINNT 0x0600
#endif
#include <windows.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <wchar.h>
#include <wctype.h>

static char *read_file_utf8(const wchar_t *path)
{
    FILE *f = _wfopen(path, L"rb");
    if (!f) return NULL;
    if (fseek(f, 0, SEEK_END) != 0) { fclose(f); return NULL; }
    long sz = ftell(f);
    if (sz <= 0 || sz > 65536) { fclose(f); return NULL; }
    rewind(f);
    char *buf = (char *)malloc((size_t)sz + 1);
    if (!buf) { fclose(f); return NULL; }
    size_t rd = fread(buf, 1, (size_t)sz, f);
    fclose(f);
    buf[rd] = 0;
    return buf;
}

static int json_get_string(const char *json, const char *key, wchar_t *out, size_t out_cap)
{
    out[0] = 0;
    if (!json || !key) return 0;
    char pat[128];
    snprintf(pat, sizeof(pat), "\"%s\"", key);
    const char *p = strstr(json, pat);
    if (!p) return 0;
    p += strlen(pat);
    while (*p == ' ' || *p == '\t' || *p == '\r' || *p == '\n') p++;
    if (*p != ':') return 0;
    p++;
    while (*p == ' ' || *p == '\t' || *p == '\r' || *p == '\n') p++;
    if (*p != '"') return 0;
    p++;
    const char *end = strchr(p, '"');
    if (!end) return 0;
    size_t len = (size_t)(end - p);
    if (len == 0) return 0;
    int wlen = MultiByteToWideChar(CP_UTF8, 0, p, (int)len, out, (int)(out_cap - 1));
    if (wlen <= 0) { out[0] = 0; return 0; }
    out[wlen] = 0;
    return 1;
}

static int json_get_bool(const char *json, const char *key)
{
    if (!json || !key) return 0;
    char pat[128];
    snprintf(pat, sizeof(pat), "\"%s\"", key);
    const char *p = strstr(json, pat);
    if (!p) return 0;
    p += strlen(pat);
    while (*p == ' ' || *p == '\t' || *p == '\r' || *p == '\n') p++;
    if (*p != ':') return 0;
    p++;
    while (*p == ' ' || *p == '\t' || *p == '\r' || *p == '\n') p++;
    return strncmp(p, "true", 4) == 0;
}

/* v1.1: version order for the downgrade block - "v1.0.4" < "v1.0.5-beta" < "v1.0.5" < "v1.1"; numbers first, a release
 * ranks above its own pre-releases. Returns -1/0/1, or 2 when one side is not a version (then nothing is blocked). */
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
    if (i == 3 && n[0] == 1 && n[1] == 3 && n[2] == 31) { n[2] = 3; n[3] = 1; } /* historical hotfix 1.3.3.1 */
    if (i == 3 && n[0] == 1 && n[1] == 4 && n[2] >= 11 && n[2] <= 19) { long h = n[2] - 10; n[2] = 1; n[3] = h; } /* historical hotfixes 1.4.1.x */
    if (i == 3 && n[0] == 1 && n[1] == 4 && n[2] >= 21 && n[2] <= 29) { long h = n[2] - 20; n[2] = 2; n[3] = h; } /* hotfixes 1.4.2.x (so v1.4.3 > v1.4.23) */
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
    if (!p || _wcsnicmp(p, L"PRE1-rev", 8) != 0) return 0;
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
        if (_wcsicmp(pa, L"PRE1") == 0 && is_pre1_rev(pb)) return 1;
        if (_wcsicmp(pb, L"PRE1") == 0 && is_pre1_rev(pa)) return -1;
    }
    if (!pa) return 1;
    if (!pb) return -1;
    return nat_wcscmp(pa, pb);   /* rev1: natural pre-release ordering (beta-r10 > beta-r9, beta-rev2 > beta-rev1) */
}

static long long parse_fw_rev_w(const wchar_t *s)
{
    if (!s) return -1;
    for (const wchar_t *p = s; *p; p++) {
        if ((*p == L'r' || *p == L'R') && p[1] >= L'0' && p[1] <= L'9') {
            const wchar_t *q = p + 1;
            long long a = 0, b = 0, c = 0;
            while (*q >= L'0' && *q <= L'9') a = a * 10 + (*q++ - L'0');
            if (*q != L'.' || q[1] < L'0' || q[1] > L'9') continue;
            q++;
            while (*q >= L'0' && *q <= L'9') b = b * 10 + (*q++ - L'0');
            if (*q != L'.' || q[1] < L'0' || q[1] > L'9') continue;
            q++;
            while (*q >= L'0' && *q <= L'9') c = c * 10 + (*q++ - L'0');
            return a * 1000000LL + b * 1000LL + c;
        }
    }
    return -1;
}

static long long parse_fw_rev_a(const char *s)
{
    if (!s) return -1;
    wchar_t wbuf[128];
    int n = MultiByteToWideChar(CP_UTF8, 0, s, -1, wbuf, 128);
    if (n <= 0) return -1;
    return parse_fw_rev_w(wbuf);
}

static int reg_read_sz(HKEY root, const wchar_t *subkey, const wchar_t *val, wchar_t *out, size_t cap)
{
    out[0] = 0;
    BYTE raw[1024];
    DWORD type = 0, cb = sizeof(raw) - sizeof(wchar_t);
    if (RegGetValueW(root, subkey, val, RRF_RT_REG_SZ | RRF_RT_REG_EXPAND_SZ | RRF_RT_REG_MULTI_SZ, &type, raw, &cb) != ERROR_SUCCESS)
        return 0;
    wchar_t *ws = (wchar_t *)raw;
    size_t wcnt = cb / sizeof(wchar_t);
    if (wcnt == 0) return 0;
    if (type == REG_MULTI_SZ) {
        size_t j = 0;
        for (size_t i = 0; i < wcnt && j + 1 < cap; i++) {
            if (ws[i] == 0) {
                if (i + 1 < wcnt && ws[i + 1] == 0) break;
                if (j > 0) out[j++] = L' ';
            } else {
                out[j++] = ws[i];
            }
        }
        out[j] = 0;
    } else {
        ws[wcnt - 1] = 0;
        wcsncpy(out, ws, cap - 1);
        out[cap - 1] = 0;
    }
    return out[0] != 0;
}

static int reg_read_dword(HKEY root, const wchar_t *subkey, const wchar_t *val, DWORD *out)
{
    DWORD v = 0, cb = sizeof(v);
    if (RegGetValueW(root, subkey, val, RRF_RT_REG_DWORD, NULL, &v, &cb) != ERROR_SUCCESS)
        return 0;
    *out = v;
    return 1;
}

static int smbios_find_psw_boot(int *is_elf, long long *rev_out)
{
    *is_elf = 0;
    *rev_out = -1;
    UINT sz = GetSystemFirmwareTable(0x52534D42 /* 'RSMB' */, 0, NULL, 0);
    if (sz < 12 || sz > 1048576) return 0;
    BYTE *buf = (BYTE *)malloc(sz);
    if (!buf) return 0;
    UINT got = GetSystemFirmwareTable(0x52534D42, 0, buf, sz);
    if (got < 12) { free(buf); return 0; }
    DWORD tbl_len = *(DWORD *)(buf + 4);
    BYTE *p = buf + 8;
    BYTE *end = buf + ((8 + tbl_len <= got) ? (8 + tbl_len) : got);
    int found = 0;
    while (p + 2 <= end && !found) {
        BYTE type = p[0];
        BYTE len = p[1];
        if (len < 4 || p + len > end) break;
        BYTE *s = p + len;
        if (s + 2 <= end && s[0] == 0 && s[1] == 0) {
            s += 2;
        } else {
            while (s < end && *s) {
                if (type == 11) {
                    const char *cs = (const char *)s;
                    if (_strnicmp(cs, "PSW_BOOT=elf:", 13) == 0) {
                        *is_elf = 1;
                        *rev_out = parse_fw_rev_a(cs + 13);
                        found = 1;
                        break;
                    }
                    if (_strnicmp(cs, "PSW_BOOT=esp:", 13) == 0) {
                        *is_elf = 0;
                        *rev_out = parse_fw_rev_a(cs + 13);
                        found = 1;
                        break;
                    }
                }
                while (s < end && *s) s++;
                if (s < end) s++;
            }
            if (!found && s < end && *s == 0) s++;
        }
        p = s;
        if (type == 127) break;
    }
    free(buf);
    return found;
}

static int is_ps5_pro_pci(void)
{
    HKEY k = NULL;
    if (RegOpenKeyExW(HKEY_LOCAL_MACHINE, L"SYSTEM\\CurrentControlSet\\Enum\\PCI", 0, KEY_ENUMERATE_SUB_KEYS, &k) != ERROR_SUCCESS)
        return 0;
    wchar_t name[256];
    int pro = 0;
    for (DWORD idx = 0; ; idx++) {
        DWORD cap = 256;
        if (RegEnumKeyExW(k, idx, name, &cap, NULL, NULL, NULL, NULL) != ERROR_SUCCESS) break;
        if (_wcsnicmp(name, L"VEN_1002&DEV_13DA", 17) == 0 || _wcsnicmp(name, L"VEN_1002&DEV_13DC", 17) == 0) {
            pro = 1;
            break;
        }
    }
    RegCloseKey(k);
    return pro;
}

static int elf_update_needed(int payload_changed, const wchar_t *elf_req_rev)
{
    if (!payload_changed && (!elf_req_rev || !elf_req_rev[0])) return 0;
    long long need = parse_fw_rev_w(elf_req_rev);

    wchar_t conf_rev[64];
    if (reg_read_sz(HKEY_LOCAL_MACHINE, L"SOFTWARE\\PSWloader", L"ConfirmedElfRev", conf_rev, 64)) {
        long long cval = parse_fw_rev_w(conf_rev);
        if (cval >= 0 && (need < 0 || cval >= need)) return 0;
    }

    int is_elf = 0;
    long long boot_rev = -1;
    if (smbios_find_psw_boot(&is_elf, &boot_rev)) {
        if (boot_rev >= 0 && (need < 0 || boot_rev >= need)) {
            if (is_elf) return 0;
            if (!is_ps5_pro_pci()) return 0;
            DWORD vf = 0;
            if (reg_read_dword(HKEY_LOCAL_MACHINE, L"SYSTEM\\CurrentControlSet\\Services\\ps5pwr\\Parameters", L"ViolaFirmware", &vf) && vf == 1)
                return 0;
        }
    } else {
        wchar_t bios_ver[256];
        if (reg_read_sz(HKEY_LOCAL_MACHINE, L"HARDWARE\\DESCRIPTION\\System\\BIOS", L"BIOSVersion", bios_ver, 256)) {
            long long bval = parse_fw_rev_w(bios_ver);
            if (bval >= 0 && (need < 0 || bval >= need)) return 0;
        }
    }
    return 1;
}

/* v1.3.1: up to three warning lines of the update ("- text\n" each), empty when there were none */
static void read_last_warnings(wchar_t *out, size_t cap)
{
    out[0] = 0;
    FILE *f = _wfopen(L"C:\\PSWSetup\\Update\\last-warnings.txt", L"r, ccs=UTF-8");
    if (!f) return;
    wchar_t line[512];
    for (int n = 0; n < 3 && fgetws(line, 512, f); ) {
        size_t len = wcslen(line);
        while (len > 0 && (line[len - 1] == L'\r' || line[len - 1] == L'\n' || line[len - 1] == L' ')) line[--len] = 0;
        wchar_t *s = line; while (*s == L' ') s++;
        if (!*s) continue;
        if (wcslen(out) + wcslen(s) + 4 >= cap) break;
        wcscat(out, L"- "); wcscat(out, s); wcscat(out, L"\n"); n++;
    }
    fclose(f);
}

static void read_last_result(wchar_t *status, size_t status_cap,
                             wchar_t *version, size_t ver_cap,
                             wchar_t *logpath, size_t log_cap)
{
    status[0] = version[0] = logpath[0] = 0;
    FILE *f = _wfopen(L"C:\\PSWSetup\\Update\\last-result.txt", L"r, ccs=UTF-8");
    if (!f) return;
    wchar_t line[1024] = {0};
    if (fgetws(line, 1024, f)) {
        size_t len = wcslen(line);
        while (len > 0 && (line[len - 1] == L'\r' || line[len - 1] == L'\n')) line[--len] = 0;
        wchar_t *p1 = wcschr(line, L'|');
        if (p1) {
            *p1++ = 0;
            wcsncpy(status, line, status_cap - 1);
            wchar_t *p2 = wcschr(p1, L'|');
            if (p2) {
                *p2++ = 0;
                wcsncpy(version, p1, ver_cap - 1);
                wcsncpy(logpath, p2, log_cap - 1);
            } else {
                wcsncpy(version, p1, ver_cap - 1);
            }
        }
    }
    fclose(f);
}

/* v1.2: dialog through engine\PSWDialog.ps1 (spec file: title bar, heading, button 1, button 2, text - UTF-8);
 * returns 1 = first button, 2 = second button or closed; a plain message box (mb flags) when the WPF dialog cannot run */
static wchar_t g_dir[MAX_PATH];
static int pswdlg(const wchar_t *bar, const wchar_t *head, const wchar_t *text, const wchar_t *b1, const wchar_t *b2, UINT mb)
{
    wchar_t script[MAX_PATH], tmp[MAX_PATH], file[MAX_PATH], ps[MAX_PATH], cmd[2048];
    swprintf(script, MAX_PATH, L"%ls\\engine\\PSWDialog.ps1", g_dir);
    if (GetFileAttributesW(script) != INVALID_FILE_ATTRIBUTES && GetTempPathW(MAX_PATH, tmp)) {
        swprintf(file, MAX_PATH, L"%lspswdlg-%lu.txt", tmp, (unsigned long)GetCurrentProcessId());
        static wchar_t spec[8192];
        swprintf(spec, 8192, L"%ls\n%ls\n%ls\n%ls\n%ls\n", bar, head, b1, b2 ? b2 : L"", text);
        int len = WideCharToMultiByte(CP_UTF8, 0, spec, -1, NULL, 0, NULL, NULL);
        char *u8 = len > 0 ? (char *)malloc((size_t)len) : NULL;
        FILE *f = u8 ? _wfopen(file, L"wb") : NULL;
        if (f) {
            WideCharToMultiByte(CP_UTF8, 0, spec, -1, u8, len, NULL, NULL);
            fwrite(u8, 1, (size_t)(len - 1), f);
            fclose(f);
            GetSystemDirectoryW(ps, MAX_PATH);
            wcscat(ps, L"\\WindowsPowerShell\\v1.0\\powershell.exe");
            swprintf(cmd, 2048, L"\"%ls\" -NoProfile -ExecutionPolicy Bypass -WindowStyle Hidden -File \"%ls\" -Spec \"%ls\"", ps, script, file);
            STARTUPINFOW si = { sizeof(si) };
            PROCESS_INFORMATION pi;
            DWORD rc = 9;
            if (CreateProcessW(ps, cmd, NULL, NULL, FALSE, CREATE_NO_WINDOW, NULL, NULL, &si, &pi)) {
                WaitForSingleObject(pi.hProcess, INFINITE);
                GetExitCodeProcess(pi.hProcess, &rc);
                CloseHandle(pi.hProcess);
                CloseHandle(pi.hThread);
            }
            DeleteFileW(file);
            free(u8);
            if (rc == 1 || rc == 2) return (int)rc;
        } else free(u8);
    }
    static wchar_t m[8192];
    swprintf(m, 8192, L"%ls\n\n%ls", head, text);
    int r = MessageBoxW(NULL, m, bar, mb);
    return (r == IDYES || r == IDOK) ? 1 : 2;
}

static void restart_windows(const wchar_t *why)
{
    /* v1.2.1: a full-screen PSWloader "updates are being processed / restarting" cover during the reboot, so the screen
       shows branded progress instead of a blank desktop. The marker also drives the cover on the following boot(s) via
       the boot task; ps5-postboot removes it once the update is fully applied (at the latest at the welcome popup).
       Best-effort: if anything here fails, the restart still proceeds. */
    CreateDirectoryW(L"C:\\PSWSetup", NULL);
    CreateDirectoryW(L"C:\\PSWSetup\\Update", NULL);
    FILE *mf = _wfopen(L"C:\\PSWSetup\\Update\\reboot-pending.txt", L"w, ccs=UTF-8");
    if (mf) { fputws(L"phase=restarting\nstage=1\nstep=Processing updates\n", mf); fclose(mf); }
    {
        wchar_t psexe[MAX_PATH], pscmd[MAX_PATH * 2];
        GetSystemDirectoryW(psexe, MAX_PATH);
        wcscat(psexe, L"\\WindowsPowerShell\\v1.0\\powershell.exe");
        swprintf(pscmd, MAX_PATH * 2,
                 L"powershell.exe -NoProfile -ExecutionPolicy Bypass -WindowStyle Hidden -File \"%ls\\engine\\PSWRebootScreen.ps1\"", g_dir);
        STARTUPINFOW si = { sizeof(si) };
        PROCESS_INFORMATION pi;
        if (CreateProcessW(psexe, pscmd, NULL, NULL, FALSE, CREATE_NO_WINDOW, NULL, NULL, &si, &pi)) {
            CloseHandle(pi.hProcess);
            CloseHandle(pi.hThread);
        }
        Sleep(1800);   /* let the fullscreen cover paint before triggering immediate reboot */
    }
    (void)why;
    wchar_t sd[MAX_PATH], sc[256];
    GetSystemDirectoryW(sd, MAX_PATH);
    wcscat(sd, L"\\shutdown.exe");
    swprintf(sc, 256, L"\"%ls\" /r /f /t 0", sd);
    STARTUPINFOW s2 = { sizeof(s2) };
    PROCESS_INFORMATION p2;
    DWORD sdc = 1;
    if (CreateProcessW(sd, sc, NULL, NULL, FALSE, CREATE_NO_WINDOW, NULL, NULL, &s2, &p2)) {
        WaitForSingleObject(p2.hProcess, 5000);
        GetExitCodeProcess(p2.hProcess, &sdc);
        CloseHandle(p2.hProcess);
        CloseHandle(p2.hThread);
    }
    if (sdc != 0) {
        HANDLE tok = NULL;
        if (OpenProcessToken(GetCurrentProcess(), TOKEN_ADJUST_PRIVILEGES | TOKEN_QUERY, &tok)) {
            TOKEN_PRIVILEGES tp;
            tp.PrivilegeCount = 1;
            tp.Privileges[0].Attributes = SE_PRIVILEGE_ENABLED;
            if (LookupPrivilegeValueW(NULL, SE_SHUTDOWN_NAME, &tp.Privileges[0].Luid)) {
                AdjustTokenPrivileges(tok, FALSE, &tp, 0, NULL, NULL);
            }
            CloseHandle(tok);
        }
        if (!InitiateSystemShutdownExW(NULL, NULL, 0, TRUE, TRUE,
                SHTDN_REASON_MAJOR_APPLICATION | SHTDN_REASON_MINOR_MAINTENANCE | SHTDN_REASON_FLAG_PLANNED)) {
            ExitWindowsEx(EWX_REBOOT | EWX_FORCE | EWX_FORCEIFHUNG,
                          SHTDN_REASON_MAJOR_APPLICATION | SHTDN_REASON_MINOR_MAINTENANCE);
        }
    }
}

/* v1.4: elevated token? */
static int is_elevated(void)
{
    HANDLE t = NULL; TOKEN_ELEVATION e = {0}; DWORD n = 0; int r = 0;
    if (OpenProcessToken(GetCurrentProcess(), TOKEN_QUERY, &t)) {
        if (GetTokenInformation(t, TokenElevation, &e, sizeof(e), &n)) r = e.TokenIsElevated != 0;
        CloseHandle(t);
    }
    return r;
}
/* v1.6.2: the Dashboard and its update worker are installed (check files in ProgramFiles - readable by every non-elevated user,
 * unlike HKLM\...\TaskCache\Tree which returns ERROR_ACCESS_DENIED for standard users and falsely forced /legacy). */
static int dashboard_ready(wchar_t *dash, size_t cap)
{
    wchar_t pf[MAX_PATH], run[MAX_PATH];
    if (!GetEnvironmentVariableW(L"ProgramFiles", pf, MAX_PATH)) return 0;
    swprintf(dash, cap, L"%ls\\PSWloader\\PSWDashboard.ps1", pf);
    if (GetFileAttributesW(dash) == INVALID_FILE_ATTRIBUTES) return 0;
    swprintf(run, MAX_PATH, L"%ls\\PSWloader\\PSWUpdateRun.ps1", pf);
    if (GetFileAttributesW(run) == INVALID_FILE_ATTRIBUTES) return 0;
    return 1;
}
static void hkcu_set(const wchar_t *name, const wchar_t *value)
{
    RegSetKeyValueW(HKEY_CURRENT_USER, L"Software\\PSWloader", name, REG_SZ, value, (DWORD)((wcslen(value) + 1) * sizeof(wchar_t)));
}
static void hkcu_delete(const wchar_t *name)
{
    HKEY k = NULL;
    if (RegOpenKeyExW(HKEY_CURRENT_USER, L"Software\\PSWloader", 0, KEY_SET_VALUE, &k) == ERROR_SUCCESS) {
        RegDeleteValueW(k, name);
        RegCloseKey(k);
    }
}
/* v1.6.1: open or instantly wake the running Dashboard on its Updates page (HKCU OpenPage + ShowEvt) - 1 when started/woken */
static int open_dashboard_updates(const wchar_t *dash)
{
    wchar_t sys[MAX_PATH], conhost[MAX_PATH], line[2048];
    hkcu_set(L"OpenPage", L"Updates");
    AllowSetForegroundWindow(ASFW_ANY);
    HANDLE ev = OpenEventW(EVENT_MODIFY_STATE, FALSE, L"Local\\PSWloaderDashboardShow");
    if (ev) { SetEvent(ev); CloseHandle(ev); return 1; }
    GetSystemDirectoryW(sys, MAX_PATH);
    swprintf(conhost, MAX_PATH, L"%ls\\conhost.exe", sys);
    swprintf(line, 2048, L"\"%ls\" --headless \"%ls\\WindowsPowerShell\\v1.0\\powershell.exe\" -NoProfile -ExecutionPolicy Bypass -STA -WindowStyle Hidden -File \"%ls\" -Page Updates", conhost, sys, dash);
    STARTUPINFOW si; PROCESS_INFORMATION pi; ZeroMemory(&si, sizeof(si)); si.cb = sizeof(si); ZeroMemory(&pi, sizeof(pi));
    if (!CreateProcessW(conhost, line, NULL, NULL, FALSE, CREATE_NO_WINDOW, NULL, NULL, &si, &pi)) return 0;
    CloseHandle(pi.hThread); CloseHandle(pi.hProcess);
    return 1;
}

static void ps_sq_escape(const wchar_t *in, wchar_t *out, size_t cap)
{
    size_t j = 0;
    for (size_t i = 0; in[i] && j + 2 < cap; i++) {
        out[j++] = in[i];
        if (in[i] == L'\'') out[j++] = L'\'';
    }
    out[j] = 0;
}

/* v1.4 (v1.4 anonymous diagnostics): check if one-time diagnostics prompt was already answered, ask once when interactive,
 * and persist choice when elevated so neither Dashboard nor future updates ask twice. */
static int diag_already_prompted(void)
{
    DWORD prompted = 0;
    if (reg_read_dword(HKEY_LOCAL_MACHINE, L"SOFTWARE\\PSWloader", L"DiagnosticsPrompted", &prompted) && prompted != 0)
        return 1;
    if (GetFileAttributesW(L"C:\\ProgramData\\PSWloader\\diagnostics.txt") != INVALID_FILE_ATTRIBUTES)
        return 1;
    return 0;
}

static int prompt_diag_once(const wchar_t *title)
{
    int rc = pswdlg(
        title,
        L"Share anonymous diagnostics?",
        L"Anonymous diagnostics are needed for support when problems occur, so the developer can see what is wrong on your console and help fix driver, boot or game issues faster.\n\n"
        L"Reports are end-to-end encrypted (RSA-4096 + AES-256-GCM) with all personal details removed. Your 16-character Diagnostics ID is random with no personal meaning (safe to share publicly in a GitHub issue or Discord ticket) and is only created once the server receives your first report.\n\n"
        L"Share anonymous diagnostics is enabled by default. Would you like to keep it enabled or turn it off?\n"
        L"You can change this anytime or send a one-time report in PSWloader Dashboard > Settings > Support.",
        L"Keep enabled",
        L"Turn off",
        MB_YESNO | MB_ICONQUESTION);
    return (rc == 1) ? 1 : 0;
}

static void persist_diag_choice_elevated(int enabled)
{
    if (enabled != 0 && enabled != 1) return;
    CreateDirectoryW(L"C:\\ProgramData\\PSWloader", NULL);
    FILE *f = _wfopen(L"C:\\ProgramData\\PSWloader\\diagnostics.txt", L"wb");
    if (f) {
        const char *s = enabled ? "1\n" : "0\n";
        fwrite(s, 1, strlen(s), f);
        fclose(f);
    }
    DWORD en = (DWORD)(enabled ? 1 : 0), pr = 1;
    RegSetKeyValueW(HKEY_LOCAL_MACHINE, L"SOFTWARE\\PSWloader", L"ShareDiagnostics", REG_DWORD, &en, sizeof(en));
    RegSetKeyValueW(HKEY_LOCAL_MACHINE, L"SOFTWARE\\PSWloader", L"DiagnosticsPrompted", REG_DWORD, &pr, sizeof(pr));
}

/* v1.4.4: optional fursonek/smooth lightweight Windows 11 shell one-time prompt & persistence */
static int smooth_already_prompted(void)
{
    DWORD prompted = 0;
    if (reg_read_dword(HKEY_LOCAL_MACHINE, L"SOFTWARE\\PSWloader", L"SmoothPrompted", &prompted) && prompted != 0)
        return 1;
    if (reg_read_dword(HKEY_CURRENT_USER, L"Software\\PSWloader", L"SmoothPrompted", &prompted) && prompted != 0)
        return 1;
    if (GetFileAttributesW(L"C:\\ProgramData\\PSWloader\\smooth.txt") != INVALID_FILE_ATTRIBUTES)
        return 1;
    return 0;
}

static int prompt_smooth_once(const wchar_t *title)
{
    int rc = pswdlg(
        title,
        L"Try Smooth lightweight desktop shell?",
        L"Smooth (fursonek/smooth, GPL-3.0) is an optional ~25 MB native Rust desktop shell that replaces the heavy Windows 11 taskbar and disables Widgets/Search WebView2 bloat — freeing RAM for games on PS5.\n\n"
        L"100% reversible: you can turn Smooth on or off anytime under PSWloader Dashboard > Tools > Windows Tweaks. Disabling it immediately quits Smooth and restores the standard Windows 11 taskbar and all previous settings.\n\n"
        L"Would you like to enable Smooth after this update, or keep the standard Windows taskbar?",
        L"Enable Smooth (save RAM)",
        L"Keep Windows taskbar",
        MB_YESNO | MB_ICONQUESTION);
    return (rc == 1) ? 1 : 0;
}

static void persist_smooth_choice_elevated(int enabled)
{
    if (enabled != 0 && enabled != 1) return;
    CreateDirectoryW(L"C:\\ProgramData\\PSWloader", NULL);
    FILE *f = _wfopen(L"C:\\ProgramData\\PSWloader\\smooth.txt", L"wb");
    if (f) {
        const char *s = enabled ? "1\n" : "0\n";
        fwrite(s, 1, strlen(s), f);
        fclose(f);
    }
    DWORD en = (DWORD)(enabled ? 1 : 0), pr = 1;
    RegSetKeyValueW(HKEY_LOCAL_MACHINE, L"SOFTWARE\\PSWloader", L"SmoothEnabled", REG_DWORD, &en, sizeof(en));
    RegSetKeyValueW(HKEY_LOCAL_MACHINE, L"SOFTWARE\\PSWloader", L"SmoothPrompted", REG_DWORD, &pr, sizeof(pr));
}

/* v1.6: stage a local/unpublished updater folder into C:\ProgramData\PSWloader\update\pkg + status.json (phase=ready)
 * so the Dashboard runs the exact same native update + full-screen cover flow as a public GitHub release.
 * Requires Administrator rights (enforced by C:\ProgramData\PSWloader\update ACL). Returns 1 on success. */
static int stage_local_for_dashboard(const wchar_t *src_dir, const wchar_t *target_ver, int payload_changed, const wchar_t *elf_req_rev, int diag_choice, int smooth_choice)
{
    if (diag_choice == 0 || diag_choice == 1)
        persist_diag_choice_elevated(diag_choice);
    if (smooth_choice == 0 || smooth_choice == 1)
        persist_smooth_choice_elevated(smooth_choice);
    const wchar_t *upd = L"C:\\ProgramData\\PSWloader\\update";
    const wchar_t *pkg = L"C:\\ProgramData\\PSWloader\\update\\pkg";
    CreateDirectoryW(L"C:\\ProgramData\\PSWloader", NULL);
    CreateDirectoryW(upd, NULL);

    wchar_t esc_dir[MAX_PATH * 2], esc_ver[128], esc_rev[128];
    ps_sq_escape(src_dir, esc_dir, MAX_PATH * 2);
    ps_sq_escape(target_ver, esc_ver, 128);
    ps_sq_escape(elf_req_rev ? elf_req_rev : L"", esc_rev, 128);

    wchar_t ps[MAX_PATH], cmd[4096];
    GetSystemDirectoryW(ps, MAX_PATH);
    wcscat(ps, L"\\WindowsPowerShell\\v1.0\\powershell.exe");
    swprintf(cmd, 4096,
        L"\"%ls\" -NoProfile -NonInteractive -ExecutionPolicy Bypass -Command \""
        L"$ErrorActionPreference='Stop';"
        L"$pkg='%ls'; if(Test-Path -LiteralPath $pkg){Remove-Item -LiteralPath $pkg -Recurse -Force};"
        L"Remove-Item -LiteralPath 'C:\\ProgramData\\PSWloader\\update-req\\request.json' -Force -ErrorAction SilentlyContinue;"
        L"New-Item -ItemType Directory -Force -Path $pkg|Out-Null;"
        L"foreach($s in 'engine','payload','setup'){$sp=Join-Path '%ls' $s; if(Test-Path -LiteralPath $sp){Copy-Item -LiteralPath $sp -Destination (Join-Path $pkg $s) -Recurse -Force}};"
        L"$st=[ordered]@{phase='ready';source='local';text='PSWloader %ls is ready to install.';percent=100;at=(Get-Date).ToString('o');version='%ls';payloadChanged=$%ls;elfRequiredRev='%ls'};"
        L"($st|ConvertTo-Json -Depth 3)|Set-Content -LiteralPath '%ls\\status.json' -Encoding UTF8\"",
        ps, pkg, esc_dir, esc_ver, esc_ver, payload_changed ? L"true" : L"false", esc_rev, upd);

    STARTUPINFOW si; PROCESS_INFORMATION pi; ZeroMemory(&si, sizeof(si)); si.cb = sizeof(si); ZeroMemory(&pi, sizeof(pi));
    if (!CreateProcessW(ps, cmd, NULL, NULL, FALSE, CREATE_NO_WINDOW, NULL, src_dir, &si, &pi)) return 0;
    WaitForSingleObject(pi.hProcess, 120000);
    DWORD rc = 1;
    GetExitCodeProcess(pi.hProcess, &rc);
    CloseHandle(pi.hThread); CloseHandle(pi.hProcess);
    return rc == 0;
}

int wmain(int argc, wchar_t **argv)
{
    wchar_t dir[MAX_PATH], engine[MAX_PATH], pkg_ver_path[MAX_PATH];
    wchar_t ps[MAX_PATH], cmd[8192], extra[4096] = L"";
    int quiet = 0, no_reboot = 0, legacy = 0, stage_only = 0, diag_choice = -1, smooth_choice = -1;

    DWORD n = GetModuleFileNameW(NULL, dir, MAX_PATH);
    if (!n || n >= MAX_PATH) return 1;
    wchar_t *slash = wcsrchr(dir, L'\\');
    if (slash) *slash = 0;
    wcscpy(g_dir, dir);

    swprintf(engine, MAX_PATH, L"%ls\\engine\\PSWUpdate.ps1", dir);
    if (GetFileAttributesW(engine) == INVALID_FILE_ATTRIBUTES) {
        MessageBoxW(NULL,
            L"engine\\PSWUpdate.ps1 was not found next to the updater.\n"
            L"Please extract the entire PSWloader Updater archive before running it.",
            L"PSWloader Updater", MB_ICONERROR);
        return 2;
    }

    for (int i = 1; i < argc; i++) {
        if (!_wcsicmp(argv[i], L"/quiet")) { quiet = 1; wcscat(extra, L" -Quiet"); }
        else if (!_wcsicmp(argv[i], L"/noreboot")) { no_reboot = 1; }
        else if (!_wcsicmp(argv[i], L"/legacy")) { legacy = 1; }
        else if (!_wcsicmp(argv[i], L"/stage-only")) { stage_only = 1; }
        else if (!_wcsicmp(argv[i], L"/diag:1")) { diag_choice = 1; }
        else if (!_wcsicmp(argv[i], L"/diag:0")) { diag_choice = 0; }
        else if (!_wcsicmp(argv[i], L"/smooth:1")) { smooth_choice = 1; }
        else if (!_wcsicmp(argv[i], L"/smooth:0")) { smooth_choice = 0; }
        else if (!_wcsicmp(argv[i], L"/stage-dashboard")) { /* v1.6 compat from older Dashboard */ }
        else if (wcslen(extra) + wcslen(argv[i]) + 4 < 4096) {
            wcscat(extra, L" \""); wcscat(extra, argv[i]); wcscat(extra, L"\"");
        }
    }

    /* Read target & installed versions + payloadChanged flag */
    wchar_t target_ver[64] = L"latest";
    wchar_t payload_ver[64] = L"";
    wchar_t cur_ver[64] = L"";
    wchar_t min_ver[64] = L"";
    wchar_t elf_req_rev[64] = L"";
    wchar_t elf_req_ver[64] = L"";
    int payload_changed = 0;

    swprintf(pkg_ver_path, MAX_PATH, L"%ls\\payload\\version.json", dir);
    char *pkg_json = read_file_utf8(pkg_ver_path);
    if (pkg_json) {
        json_get_string(pkg_json, "version", target_ver, 64);
        if (!target_ver[0]) wcscpy(target_ver, L"latest");
        payload_changed = json_get_bool(pkg_json, "payloadChanged");
        json_get_string(pkg_json, "minInstalled", min_ver, 64);
        json_get_string(pkg_json, "elfRequiredRev", elf_req_rev, 64);
        json_get_string(pkg_json, "elfRequiredVersion", elf_req_ver, 64);
        if (!json_get_string(pkg_json, "payloadVersion", payload_ver, 64))
            wcsncpy(payload_ver, target_ver, 63);
        free(pkg_json);
    }

    char *cur_json = read_file_utf8(L"C:\\ProgramData\\PSWloader\\version.json");
    if (cur_json) {
        json_get_string(cur_json, "version", cur_ver, 64);
        free(cur_json);
    }
    if (!cur_ver[0]) {
        char *setup_json = read_file_utf8(L"C:\\PSWSetup\\payload\\version.json");
        if (setup_json) {
            json_get_string(setup_json, "version", cur_ver, 64);
            free(setup_json);
        }
    }

    wchar_t title[128];
    swprintf(title, 128, L"PSWloader Updater %ls", target_ver);

    /* v1.1: never downgrade - an older updater would put older drivers, scripts and firmware files on a newer install */
    if (cur_ver[0] && ver_cmp(target_ver, cur_ver) == -1) {
        wchar_t dashd[MAX_PATH];
        if (!quiet && !legacy && dashboard_ready(dashd, MAX_PATH) && open_dashboard_updates(dashd)) return 3;   /* v1.5 */
        if (!quiet) {
            wchar_t msg[1024];
            swprintf(msg, 1024,
                L"PSWloader %ls is installed on this PC. This updater is for the older version %ls.\n\n"
                L"A downgrade is not supported, nothing was changed.\n\n"
                L"Download the current updater from:\nhttps://github.com/mr-Native/PSWloader/releases",
                cur_ver, target_ver);
            if (pswdlg(title, L"A newer PSWloader is installed", msg, L"Open releases", L"Close", MB_OK | MB_ICONWARNING) == 1)
                ShellExecuteW(NULL, L"open", L"https://github.com/mr-Native/PSWloader/releases", NULL, NULL, SW_SHOWNORMAL);
        }
        return 3;
    }

    /* v1.3.1: the package updates installations from minInstalled on; older ones need a new installation */
    if (min_ver[0] && (!cur_ver[0] || ver_cmp(cur_ver, min_ver) == -1)) {
        if (!quiet) {
            wchar_t msg[1024];
            swprintf(msg, 1024,
                L"This updater updates PSWloader %ls or newer. Installed on this PC: %ls.\n\n"
                L"Nothing was changed. Install PSWloader %ls anew with the install files from:\n"
                L"https://github.com/mr-Native/PSWloader/releases",
                min_ver, cur_ver[0] ? cur_ver : L"an older version", target_ver);
            if (pswdlg(title, L"A new installation is needed", msg, L"Open releases", L"Close", MB_OK | MB_ICONWARNING) == 1)
                ShellExecuteW(NULL, L"open", L"https://github.com/mr-Native/PSWloader/releases", NULL, NULL, SW_SHOWNORMAL);
        }
        return 3;
    }

    /* v1.6: ALWAYS hand over to the Dashboard (even when started elevated/as admin, and even for unpublished local builds).
     * When already elevated (or via /stage-dashboard), stage the local package directly into ProgramData\PSWloader\update\pkg
     * with status.json phase=ready so the Dashboard runs the exact same native update + full-screen cover flow as a public release.
     * Exception: all pre-v1.4-PRE1 Dashboards (v1.3, v1.3.1, v1.3.2, v1.3.3, v1.3.31, v1.3.4-beta-*, v1.4-beta-*, v1.4-PRE1-rev1)
     * had older version comparison, task, or staging behavior; bypass them cleanly and run the bundled elevated PSWUpdate.ps1 directly. */
    int old_dash = (!cur_ver[0] || ver_cmp(cur_ver, L"v1.4-PRE1") == -1 ||
                    (ver_cmp(cur_ver, L"v1.4.11") >= 0 && ver_cmp(cur_ver, L"v1.4.13") == -1 && ver_cmp(target_ver, L"v1.4.2") >= 0));
    if (!legacy && !quiet && !old_dash) {
        wchar_t dash[MAX_PATH], self[MAX_PATH];
        if (stage_only) {
            if (!is_elevated()) return 5;
            return stage_local_for_dashboard(dir, target_ver, payload_changed, elf_req_rev, diag_choice, smooth_choice) ? 0 : 1;
        }
        if (dashboard_ready(dash, MAX_PATH)) {
            if (diag_choice < 0 && !diag_already_prompted())
                diag_choice = prompt_diag_once(title);
            if (smooth_choice < 0 && !smooth_already_prompted())
                smooth_choice = prompt_smooth_once(title);
            GetModuleFileNameW(NULL, self, MAX_PATH);
            if (!is_elevated()) {
                /* Single UAC prompt upfront to stage the local package into C:\ProgramData\PSWloader\update\pkg,
                 * then immediately open/focus the non-elevated Dashboard Updates page where "Start update" runs cleanly. */
                wchar_t stage_params[128] = L"/stage-only";
                if (diag_choice == 0) wcscat(stage_params, L" /diag:0");
                else if (diag_choice == 1) wcscat(stage_params, L" /diag:1");
                if (smooth_choice == 0) wcscat(stage_params, L" /smooth:0");
                else if (smooth_choice == 1) wcscat(stage_params, L" /smooth:1");
                SHELLEXECUTEINFOW sei; ZeroMemory(&sei, sizeof(sei));
                sei.cbSize = sizeof(sei);
                sei.fMask = SEE_MASK_NOCLOSEPROCESS;
                sei.lpVerb = L"runas";
                sei.lpFile = self;
                sei.lpParameters = stage_params;
                sei.lpDirectory = g_dir;
                sei.nShow = SW_HIDE;
                if (!ShellExecuteExW(&sei)) return 5;
                DWORD rc = 1;
                if (sei.hProcess) {
                    WaitForSingleObject(sei.hProcess, 180000);
                    GetExitCodeProcess(sei.hProcess, &rc);
                    CloseHandle(sei.hProcess);
                }
                if (rc != 0) {
                    pswdlg(title, L"PSWloader update could not be prepared",
                           L"The local update package could not be copied to ProgramData\\PSWloader\\update.",
                           L"Close", NULL, MB_OK | MB_ICONERROR);
                    return (int)rc;
                }
                hkcu_delete(L"UpdLocalVersion");
                hkcu_delete(L"UpdLocalExe");
                if (open_dashboard_updates(dash)) return 0;
            } else {
                if (stage_local_for_dashboard(dir, target_ver, payload_changed, elf_req_rev, diag_choice, smooth_choice)) {
                    hkcu_delete(L"UpdLocalVersion");
                    hkcu_delete(L"UpdLocalExe");
                    if (open_dashboard_updates(dash)) return 0;
                }
            }
        }
    }

    if (!is_elevated()) {
        wchar_t self[MAX_PATH], args[4096] = L"/legacy";
        if (legacy) {   /* already restarted for elevation and still not elevated (UAC off for a standard user): stop, no loop */
            if (!quiet) pswdlg(L"PSWloader Updater", L"Administrator rights are needed",
                               L"The updater could not get administrator rights. Sign in with an administrator account and start it again.",
                               L"Close", NULL, MB_OK | MB_ICONWARNING);
            return 5;
        }
        for (int i = 1; i < argc; i++) {
            if (!_wcsicmp(argv[i], L"/legacy")) continue;
            if (wcslen(args) + wcslen(argv[i]) + 4 < 4096) { wcscat(args, L" \""); wcscat(args, argv[i]); wcscat(args, L"\""); }
        }
        GetModuleFileNameW(NULL, self, MAX_PATH);
        HINSTANCE h = ShellExecuteW(NULL, L"runas", self, args, g_dir, SW_SHOWNORMAL);
        return ((INT_PTR)h > 32) ? 0 : 5;   /* 5: the administrator prompt was declined */
    }

    if (!quiet) {
        wchar_t prompt[1024], head[128];
        int same = cur_ver[0] && _wcsicmp(cur_ver, target_ver) == 0;
        if (same) {
            swprintf(head, 128, L"Reinstall PSWloader %ls", target_ver);
            swprintf(prompt, 1024,
                L"PSWloader %ls is already installed.\n\n"
                L"Reinstall it and check all drivers and tools?",
                target_ver);
        } else if (cur_ver[0]) {
            swprintf(head, 128, L"Update PSWloader to %ls", target_ver);
            swprintf(prompt, 1024,
                L"Update PSWloader from %ls to %ls?\n\n"
                L"Drivers, tools and the firmware for the next start are updated. Windows restarts at the end.",
                cur_ver, target_ver);
        } else {
            swprintf(head, 128, L"Update PSWloader to %ls", target_ver);
            swprintf(prompt, 1024,
                L"Update your PSWloader installation to %ls?\n\n"
                L"Drivers, tools and the firmware for the next start are updated. Windows restarts at the end.",
                target_ver);
        }
        if (pswdlg(title, head, prompt, same ? L"Reinstall" : L"Update", L"Cancel", MB_YESNO | MB_ICONQUESTION) != 1) {
            return 0;
        }

        if (elf_update_needed(payload_changed, elf_req_rev)) {
            const wchar_t *show_elf_ver = elf_req_ver[0] ? elf_req_ver : (payload_ver[0] ? payload_ver : target_ver);
            wchar_t pmsg[1024];
            swprintf(pmsg, 1024,
                L"This update also needs PSWloader.elf %ls or newer on your PS5.\n\n"
                L"Replace PSWloader.elf in your Payload Manager after the restart at the end of this update.",
                show_elf_ver);
            if (pswdlg(title, L"PSWloader.elf needs an update too", pmsg, L"Continue", L"Cancel",
                       MB_YESNO | MB_ICONWARNING) != 1) {
                return 0;
            }
        }

        if (diag_choice < 0 && !diag_already_prompted())
            diag_choice = prompt_diag_once(title);
        if (smooth_choice < 0 && !smooth_already_prompted())
            smooth_choice = prompt_smooth_once(title);
    }

    if (diag_choice == 0 || diag_choice == 1)
        persist_diag_choice_elevated(diag_choice);
    if (smooth_choice == 0 || smooth_choice == 1)
        persist_smooth_choice_elevated(smooth_choice);

    GetSystemDirectoryW(ps, MAX_PATH);
    wcscat(ps, L"\\WindowsPowerShell\\v1.0\\powershell.exe");
    swprintf(cmd, 8192, L"\"%ls\" -NoProfile -ExecutionPolicy Bypass -File \"%ls\" -Root \"%ls\"%ls",
             ps, engine, dir, extra);

    /* v1.2: progress window - PSWUpdate.ps1 appends steps to the progress file, "END" closes the window */
    wchar_t prog_file[] = L"C:\\PSWSetup\\Update\\progress.txt", prog_script[MAX_PATH], prog_cmd[2048];
    PROCESS_INFORMATION ppi = { 0 };
    int prog = 0;
    swprintf(prog_script, MAX_PATH, L"%ls\\engine\\PSWProgress.ps1", dir);
    if (!quiet && GetFileAttributesW(prog_script) != INVALID_FILE_ATTRIBUTES) {
        CreateDirectoryW(L"C:\\PSWSetup", NULL);
        CreateDirectoryW(L"C:\\PSWSetup\\Update", NULL);
        HANDLE h = CreateFileW(prog_file, GENERIC_WRITE, FILE_SHARE_READ | FILE_SHARE_WRITE, NULL, CREATE_ALWAYS, FILE_ATTRIBUTE_NORMAL, NULL);
        if (h != INVALID_HANDLE_VALUE) CloseHandle(h);
        swprintf(prog_cmd, 2048, L"\"%ls\" -NoProfile -ExecutionPolicy Bypass -WindowStyle Hidden -File \"%ls\" -Path \"%ls\" -Version \"%ls\"",
                 ps, prog_script, prog_file, target_ver);
        STARTUPINFOW psi = { sizeof(psi) };
        prog = CreateProcessW(ps, prog_cmd, NULL, NULL, FALSE, CREATE_NO_WINDOW, NULL, dir, &psi, &ppi) ? 1 : 0;
    }
    STARTUPINFOW si = { sizeof(si) };
    PROCESS_INFORMATION pi;
    if (!CreateProcessW(ps, cmd, NULL, NULL, FALSE, prog ? CREATE_NO_WINDOW : 0, NULL, dir, &si, &pi)) {
        if (prog) { TerminateProcess(ppi.hProcess, 0); CloseHandle(ppi.hProcess); CloseHandle(ppi.hThread); }
        if (!quiet) pswdlg(title, L"PSWloader update failed", L"Windows PowerShell could not be started.", L"Close", NULL, MB_ICONERROR);
        return 1;
    }

    WaitForSingleObject(pi.hProcess, INFINITE);
    DWORD rc = 1;
    GetExitCodeProcess(pi.hProcess, &rc);
    CloseHandle(pi.hProcess);
    CloseHandle(pi.hThread);
    if (prog) {   /* the last step stays visible a moment, then "END" closes the progress window */
        Sleep(1500);
        FILE *pf = _wfopen(prog_file, L"ab");
        if (pf) { fputs("END\r\n", pf); fclose(pf); }
        if (WaitForSingleObject(ppi.hProcess, 5000) != WAIT_OBJECT_0) TerminateProcess(ppi.hProcess, 0);
        CloseHandle(ppi.hProcess);
        CloseHandle(ppi.hThread);
    }

    wchar_t st[32], ver[64], logpath[MAX_PATH], text[2048];
    read_last_result(st, 32, ver, 64, logpath, MAX_PATH);
    if (!ver[0]) wcsncpy(ver, target_ver, 63);
    if (!logpath[0]) wcscpy(logpath, L"C:\\PSWSetup\\Update\\");

    if (quiet) return (int)rc;

    if (rc == 0) {
        swprintf(text, 2048,
            L"PSWloader %ls is installed.\n\n"
            L"Restart Windows now to apply the changes.\n\n"
            L"Log: %ls",
            ver, logpath);
        wchar_t hd[128];
        swprintf(hd, 128, L"PSWloader updated to %ls", ver);
        if (!no_reboot && pswdlg(title, hd, text, L"Restart now", L"Later", MB_YESNO | MB_ICONINFORMATION) == 1)
            restart_windows(L"PSWloader update completed");
    } else if (rc == 1) {
        wchar_t warn[1600], hd[128];
        read_last_warnings(warn, 1600);
        swprintf(text, 2048,
            L"PSWloader %ls is installed.\n\n"
            L"Restart Windows now to apply the changes.\n\n"
            L"%ls%ls%ls"
            L"Log: %ls",
            ver, warn[0] ? L"Notes from the update:\n" : L"", warn[0] ? warn : L"", warn[0] ? L"\n" : L"", logpath);
        swprintf(hd, 128, L"PSWloader updated to %ls", ver);
        if (!no_reboot && pswdlg(title, hd, text, L"Restart now", L"Later", MB_YESNO | MB_ICONINFORMATION) == 1)
            restart_windows(L"PSWloader update completed with notes");
    } else if (rc == 4) {
        swprintf(text, 2048,
            L"The update to %ls was cancelled and rolled back.\n\n"
            L"Your previous version is still installed. No restart is needed.\n\n"
            L"Log: %ls",
            ver, logpath);
        pswdlg(title, L"Update cancelled", text, L"Close", NULL, MB_OK | MB_ICONINFORMATION);
    } else {
        swprintf(text, 2048,
            L"The update to %ls failed (exit code %lu). Nothing needs a restart.\n\n"
            L"Log: %ls",
            ver, (unsigned long)rc, logpath);
        if (pswdlg(title, L"PSWloader update failed", text, L"Open log", L"Close", MB_OK | MB_ICONERROR) == 1)
            ShellExecuteW(NULL, L"open", logpath, NULL, NULL, SW_SHOWNORMAL);
    }

    return (int)rc;
}
