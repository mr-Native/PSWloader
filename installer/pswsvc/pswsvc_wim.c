/* SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0 */
#include "pswsvc_common.h"

static int xml_tag_w(const wchar_t *start, const wchar_t *end, const wchar_t *tag, wchar_t *out, size_t cap)
{
    out[0] = 0;
    wchar_t open_t[64], close_t[64];
    swprintf(open_t, 64, L"<%ls>", tag);
    swprintf(close_t, 64, L"</%ls>", tag);
    size_t olen = wcslen(open_t);
    const wchar_t *p = wcsstr(start, open_t);
    if (!p || p >= end) return 0;
    p += olen;
    const wchar_t *q = wcsstr(p, close_t);
    if (!q || q > end) return 0;
    while (p < q && (*p == L' ' || *p == L'\t' || *p == L'\r' || *p == L'\n')) p++;
    while (q > p && (q[-1] == L' ' || q[-1] == L'\t' || q[-1] == L'\r' || q[-1] == L'\n')) q--;
    size_t len = (size_t)(q - p);
    if (len >= cap) len = cap - 1;
    memcpy(out, p, len * sizeof(wchar_t));
    out[len] = 0;
    return 1;
}

/* v1.16 (PSWloader v1.3.4 / v1.4-beta-r4): hide unsupported Windows editions — allow only Windows 11
 * (build >= 22000) Pro, Enterprise, and IoT Enterprise / LTSC (non-N) in sources\install.wim using fast
 * metadata-only DISM /Delete-Image before Windows Setup lists editions.
 * Returns: 0 = ok / all supported / hid unsupported in WIM; 2 = read-only ESD/SWM still contains unsupported + supported;
 *          3 = ONLY unsupported editions present (not deleted); 1 = DISM/I/O error. */
static int is_supported_win11_edition(const wchar_t *ed, const wchar_t *fl,
                                        const wchar_t *name, const wchar_t *desc)
{
    return psw_is_supported_win11_edition_w(ed, fl, name, desc, 0);
}

int filterwim(wchar_t letter)
{
    letter = towupper(letter);
    if (letter < L'C' || letter > L'Z' || letter == L'X') return 87;

    wchar_t wim_path[MAX_PATH];
    int can_delete = 1;
    swprintf(wim_path, MAX_PATH, L"%lc:\\sources\\install.wim", letter);
    if (GetFileAttributesW(wim_path) == INVALID_FILE_ATTRIBUTES) {
        can_delete = 0;
        swprintf(wim_path, MAX_PATH, L"%lc:\\sources\\install.esd", letter);
        if (GetFileAttributesW(wim_path) == INVALID_FILE_ATTRIBUTES) {
            swprintf(wim_path, MAX_PATH, L"%lc:\\sources\\install.swm", letter);
            if (GetFileAttributesW(wim_path) == INVALID_FILE_ATTRIBUTES) {
                wprintf(L"pswsvc filterwim: no install.wim/.esd/.swm on %lc:\n", letter); fflush(stdout);
                return 0;
            }
        }
    }

    HANDLE hf = CreateFileW(wim_path, GENERIC_READ, FILE_SHARE_READ | FILE_SHARE_WRITE, NULL, OPEN_EXISTING, 0, NULL);
    if (hf == INVALID_HANDLE_VALUE) {
        wprintf(L"pswsvc filterwim: cannot open %ls (err=%lu)\n", wim_path, GetLastError()); fflush(stdout);
        return 1;
    }
    BYTE hdr[208]; DWORD rd = 0;
    if (!ReadFile(hf, hdr, sizeof hdr, &rd, NULL) || rd < 0x60 || memcmp(hdr, "MSWIM\0\0\0", 8) != 0) {
        CloseHandle(hf);
        wprintf(L"pswsvc filterwim: %ls: invalid WIM header\n", wim_path); fflush(stdout);
        return 1;
    }
    ULONGLONG xml_sz = (*(const ULONGLONG *)(hdr + 0x48)) & 0x00FFFFFFFFFFFFFFULL;
    ULONGLONG xml_off = *(const ULONGLONG *)(hdr + 0x50);
    if (xml_sz < 32 || xml_sz > (4ULL << 20)) {
        CloseHandle(hf);
        wprintf(L"pswsvc filterwim: %ls: invalid XML size %llu\n", wim_path, xml_sz); fflush(stdout);
        return 1;
    }
    LARGE_INTEGER pos; pos.QuadPart = (LONGLONG)xml_off;
    BYTE *raw = (BYTE *)HeapAlloc(GetProcessHeap(), HEAP_ZERO_MEMORY, (SIZE_T)xml_sz + 4);
    if (!raw || !SetFilePointerEx(hf, pos, NULL, FILE_BEGIN) ||
        !ReadFile(hf, raw, (DWORD)xml_sz, &rd, NULL) || rd != (DWORD)xml_sz) {
        if (raw) HeapFree(GetProcessHeap(), 0, raw);
        CloseHandle(hf);
        wprintf(L"pswsvc filterwim: %ls: failed reading XML metadata\n", wim_path); fflush(stdout);
        return 1;
    }
    CloseHandle(hf);

    const wchar_t *xml = (const wchar_t *)raw;
    if (*xml == 0xFEFF) xml++;
    int unsup[64], n_unsup = 0, n_sup = 0;
    wchar_t best_ed[128] = L"";
    const wchar_t *cur = xml;
    while ((cur = wcsstr(cur, L"<IMAGE ")) != NULL) {
        const wchar_t *gt = wcschr(cur, L'>');
        const wchar_t *end = wcsstr(cur, L"</IMAGE>");
        if (!gt || !end || gt > end) break;
        int idx = 0;
        const wchar_t *ix = wcsstr(cur, L"INDEX=\"");
        if (ix && ix < gt) idx = (int)wcstol(ix + 7, NULL, 10);

        wchar_t ed[128], fl[128], dn[256], nm[256], bld_s[32], sp_s[32];
        xml_tag_w(cur, end, L"EDITIONID", ed, 128);
        xml_tag_w(cur, end, L"FLAGS", fl, 128);
        xml_tag_w(cur, end, L"DISPLAYNAME", dn, 256);
        xml_tag_w(cur, end, L"NAME", nm, 256);
        xml_tag_w(cur, end, L"BUILD", bld_s, 32);
        xml_tag_w(cur, end, L"SPBUILD", sp_s, 32);
        long bld = wcstol(bld_s, NULL, 10);

        int sup_ed = is_supported_win11_edition(ed, fl, dn, nm);
        int is_old_win = (bld > 0 && bld < 22000);
        int bad = (idx > 0) && (!sup_ed || is_old_win);
        wprintf(L"pswsvc filterwim:   index %d: edition=%ls build=%ls.%ls '%ls' -> %ls\n",
                idx, ed[0] ? ed : L"-", bld_s[0] ? bld_s : L"?", sp_s[0] ? sp_s : L"?",
                dn[0] ? dn : nm, bad ? L"UNSUPPORTED (hide)" : L"SUPPORTED"); fflush(stdout);
        if (idx > 0) {
            if (bad) { if (n_unsup < 64) unsup[n_unsup++] = idx; }
            else {
                n_sup++;
                const wchar_t *cid = ed[0] ? ed : fl;
                if (cid[0] && (!_wcsicmp(cid, L"Professional") || !best_ed[0])) {
                    lstrcpynW(best_ed, cid, 128);
                }
            }
        }
        cur = end + 8;
    }
    HeapFree(GetProcessHeap(), 0, raw);

    if (n_unsup == 0) {
        wprintf(L"pswsvc filterwim: all %d edition(s) supported - nothing to hide\n", n_sup); fflush(stdout);
        return 0;
    }
    if (n_sup == 0) {
        wprintf(L"pswsvc filterwim: WARNING only unsupported edition(s) (%d) found in %ls - keeping intact\n", n_unsup, wim_path); fflush(stdout);
        return 3;
    }
    if (!can_delete) {
        if (best_ed[0]) {
            wchar_t ei_path[MAX_PATH];
            swprintf(ei_path, MAX_PATH, L"%lc:\\sources\\ei.cfg", letter);
            if (GetFileAttributesW(ei_path) == INVALID_FILE_ATTRIBUTES) {
                FILE *ef = _wfopen(ei_path, L"wb");
                if (ef) {
                    char ed8[160] = "";
                    WideCharToMultiByte(CP_UTF8, 0, best_ed, -1, ed8, sizeof ed8, NULL, NULL);
                    fprintf(ef, "[EditionID]\r\n%s\r\n[Channel]\r\n_Default\r\n[VL]\r\n0\r\n", ed8);
                    fclose(ef);
                    wprintf(L"pswsvc filterwim: wrote %ls (EditionID=%ls) for read-only SWM/ESD -> hiding %d unsupported edition(s)\n",
                            ei_path, best_ed, n_unsup); fflush(stdout);
                    return 0;
                }
            } else {
                wprintf(L"pswsvc filterwim: %ls already exists for read-only SWM/ESD -> keeping\n", ei_path); fflush(stdout);
                return 0;
            }
        }
        wprintf(L"pswsvc filterwim: %ls is read-only ESD/SWM (%d unsupported, %d supported) - cannot strip indexes\n",
                wim_path, n_unsup, n_sup); fflush(stdout);
        return 2;
    }

    /* Delete highest index first so remaining lower indexes never renumber under us */
    for (int i = 0; i < n_unsup; i++) {
        for (int j = i + 1; j < n_unsup; j++) {
            if (unsup[j] > unsup[i]) { int tmp = unsup[i]; unsup[i] = unsup[j]; unsup[j] = tmp; }
        }
    }
    DWORD wim_attr = GetFileAttributesW(wim_path);
    if (wim_attr != INVALID_FILE_ATTRIBUTES && (wim_attr & FILE_ATTRIBUTE_READONLY)) {
        if (SetFileAttributesW(wim_path, wim_attr & ~FILE_ATTRIBUTE_READONLY)) {
            wprintf(L"pswsvc filterwim: cleared READONLY attribute on %ls\n", wim_path); fflush(stdout);
        } else {
            wprintf(L"pswsvc filterwim: WARNING failed clearing READONLY on %ls (err=%lu)\n", wim_path, GetLastError()); fflush(stdout);
        }
    }
    DWORD t0 = GetTickCount();
    int fail = 0;
    int used_wimgapi = 0;

    typedef HANDLE (WINAPI *PFN_WIMCreateFile)(LPCWSTR, DWORD, DWORD, DWORD, DWORD, LPDWORD);
    typedef BOOL   (WINAPI *PFN_WIMSetTemporaryPath)(HANDLE, LPCWSTR);
    typedef BOOL   (WINAPI *PFN_WIMDeleteImage)(HANDLE, DWORD);
    typedef BOOL   (WINAPI *PFN_WIMCloseHandle)(HANDLE);

    HMODULE hWimDll = LoadLibraryW(L"X:\\Windows\\System32\\wimgapi.dll");
    if (!hWimDll) hWimDll = LoadLibraryW(L"wimgapi.dll");
    if (hWimDll) {
        PFN_WIMCreateFile pWIMCreateFile = (PFN_WIMCreateFile)GetProcAddress(hWimDll, "WIMCreateFile");
        PFN_WIMSetTemporaryPath pWIMSetTemp = (PFN_WIMSetTemporaryPath)GetProcAddress(hWimDll, "WIMSetTemporaryPath");
        PFN_WIMDeleteImage pWIMDeleteImage = (PFN_WIMDeleteImage)GetProcAddress(hWimDll, "WIMDeleteImage");
        PFN_WIMCloseHandle pWIMCloseHandle = (PFN_WIMCloseHandle)GetProcAddress(hWimDll, "WIMCloseHandle");
        if (pWIMCreateFile && pWIMSetTemp && pWIMDeleteImage && pWIMCloseHandle) {
            wchar_t tmpdir[MAX_PATH] = L"X:\\Windows\\Temp";
            if (GetFileAttributesW(L"X:\\Windows") != INVALID_FILE_ATTRIBUTES) {
                CreateDirectoryW(tmpdir, NULL);
            } else {
                DWORD tn = GetTempPathW(MAX_PATH, tmpdir);
                if (tn == 0 || tn >= MAX_PATH) wcscpy(tmpdir, L".");
            }
            DWORD cr = 0;
            HANDLE hw = pWIMCreateFile(wim_path, GENERIC_READ | GENERIC_WRITE, OPEN_EXISTING, 0, 0, &cr);
            if (hw && hw != INVALID_HANDLE_VALUE) {
                if (pWIMSetTemp(hw, tmpdir)) {
                    used_wimgapi = 1;
                    for (int i = 0; i < n_unsup; i++) {
                        BOOL ok = pWIMDeleteImage(hw, (DWORD)unsup[i]);
                        DWORD err = ok ? 0 : GetLastError();
                        wprintf(L"pswsvc filterwim:   wimgapi DeleteImage index %d -> %ls (err=%lu)\n",
                                unsup[i], ok ? L"ok" : L"FAIL", err); fflush(stdout);
                        if (!ok) fail++;
                    }
                } else {
                    wprintf(L"pswsvc filterwim:   WIMSetTemporaryPath('%ls') failed (%lu) -> falling back to dism\n",
                            tmpdir, GetLastError()); fflush(stdout);
                }
                pWIMCloseHandle(hw);
            } else {
                wprintf(L"pswsvc filterwim:   WIMCreateFile failed (%lu) -> falling back to dism\n",
                        GetLastError()); fflush(stdout);
            }
        }
        FreeLibrary(hWimDll);
    }

    if (!used_wimgapi) {
        wchar_t dism[MAX_PATH];
        if (GetFileAttributesW(L"X:\\Windows\\System32\\dism.exe") != INVALID_FILE_ATTRIBUTES) {
            wcscpy(dism, L"X:\\Windows\\System32\\dism.exe");
        } else {
            wchar_t sysdir[MAX_PATH] = L"";
            if (GetSystemDirectoryW(sysdir, MAX_PATH)) swprintf(dism, MAX_PATH, L"%ls\\dism.exe", sysdir);
            else wcscpy(dism, L"dism.exe");
        }
        for (int i = 0; i < n_unsup; i++) {
            if (GetTickCount() - t0 > 90000U) {
                wprintf(L"pswsvc filterwim:   dism budget (90s) exceeded with %d index(es) remaining - aborting fallback cleanly\n",
                        n_unsup - i); fflush(stdout);
                fail += (n_unsup - i);
                break;
            }
            wchar_t cmd[MAX_PATH + 128];
            swprintf(cmd, MAX_PATH + 128, L"\"%ls\" /English /Delete-Image /ImageFile:\"%ls\" /Index:%d", dism, wim_path, unsup[i]);
            STARTUPINFOW si; PROCESS_INFORMATION pi; ZeroMemory(&si, sizeof si); ZeroMemory(&pi, sizeof pi); si.cb = sizeof si;
            DWORD erc = (DWORD)-1;
            if (CreateProcessW(NULL, cmd, NULL, NULL, FALSE, CREATE_NO_WINDOW, NULL, NULL, &si, &pi)) {
                DWORD wr = WaitForSingleObject(pi.hProcess, 45000);
                if (wr == WAIT_TIMEOUT) {
                    TerminateProcess(pi.hProcess, ERROR_TIMEOUT);
                    WaitForSingleObject(pi.hProcess, 5000);
                    erc = ERROR_TIMEOUT;
                    wprintf(L"pswsvc filterwim:   Delete-Image index %d -> TIMEOUT (terminated)\n", unsup[i]); fflush(stdout);
                    CloseHandle(pi.hThread); CloseHandle(pi.hProcess);
                    fail += (n_unsup - i);
                    break;
                }
                GetExitCodeProcess(pi.hProcess, &erc);
                CloseHandle(pi.hThread); CloseHandle(pi.hProcess);
            } else {
                erc = GetLastError();
            }
            wprintf(L"pswsvc filterwim:   Delete-Image index %d -> exit %lu\n", unsup[i], erc); fflush(stdout);
            if (erc != 0) fail++;
        }
    }
    flush_volume_letter(letter);
    if (fail == n_unsup && best_ed[0]) {
        wchar_t ei_path[MAX_PATH];
        swprintf(ei_path, MAX_PATH, L"%lc:\\sources\\ei.cfg", letter);
        if (GetFileAttributesW(ei_path) == INVALID_FILE_ATTRIBUTES) {
            FILE *ef = _wfopen(ei_path, L"wb");
            if (ef) {
                char ed8[160] = "";
                WideCharToMultiByte(CP_UTF8, 0, best_ed, -1, ed8, sizeof ed8, NULL, NULL);
                fprintf(ef, "[EditionID]\r\n%s\r\n[Channel]\r\n_Default\r\n[VL]\r\n0\r\n", ed8);
                fclose(ef);
                flush_volume_letter(letter);
                wprintf(L"pswsvc filterwim: deletion failed (%d/%d) -> wrote fallback %ls (EditionID=%ls)\n",
                        fail, n_unsup, ei_path, best_ed); fflush(stdout);
                return 0;
            }
        } else {
            wprintf(L"pswsvc filterwim: deletion failed (%d/%d) -> %ls already exists, keeping\n",
                    fail, n_unsup, ei_path); fflush(stdout);
            return 0;
        }
    }
    wprintf(L"pswsvc filterwim: hid %d unsupported edition(s), %d supported edition(s) remain (fail=%d, done via %ls in %.1fs)\n",
            n_unsup - fail, n_sup, fail, used_wimgapi ? L"wimgapi" : L"dism",
            (double)(GetTickCount() - t0) / 1000.0); fflush(stdout);
    return fail ? 1 : 0;
}

static int write_cks_fallback_file(wchar_t letter, const char *code, const wchar_t *detail)
{
    char detA[96] = "unknown", line[160] = "";
    if (detail && detail[0]) {
        WideCharToMultiByte(CP_ACP, 0, detail, -1, detA, sizeof(detA) - 1, NULL, NULL);
        detA[sizeof(detA) - 1] = 0;
    }
    snprintf(line, sizeof(line), "%s|%s\r\n", code, detA);
    CreateDirectoryW(L"X:\\PSW", NULL);
    HANDLE hf = CreateFileW(L"X:\\PSW\\cks-fallback.txt", GENERIC_WRITE, FILE_SHARE_READ,
                            NULL, CREATE_ALWAYS, FILE_ATTRIBUTE_NORMAL, NULL);
    if (hf != INVALID_HANDLE_VALUE) {
        DWORD wr = 0;
        WriteFile(hf, line, (DWORD)strlen(line), &wr, NULL);
        FlushFileBuffers(hf);
        CloseHandle(hf);
    }
    if (letter) {
        wchar_t rd[MAX_PATH] = L"";
        get_pswlogs_rundir(letter, rd, MAX_PATH);
        if (rd[0]) {
            wchar_t dst[MAX_PATH];
            swprintf(dst, MAX_PATH, L"%ls\\cks-fallback.txt", rd);
            CopyFileW(L"X:\\PSW\\cks-fallback.txt", dst, FALSE);
        }
    }
    return 0;
}

/* Pre-install compatibility warning check:
 * Returns: 0 = CKS 2026 eligible (or WIM absent/unreadable),
 *         10 = supported Windows 11 edition found, but build < April 2026 CKS (26100.8328 / 26300+),
 *         11 = no supported Win11 Pro/Enterprise/LTSC (non-N) edition found,
 *         12 = source PS5-CKS-2026 .cip missing on installer drive. */
int checkcks(wchar_t letter)
{
    letter = towupper(letter);
    if (letter < L'C' || letter > L'Z' || letter == L'X') return 87;

    DeleteFileW(L"X:\\PSW\\cks-fallback.txt");

    static const wchar_t kCipName[] = L"{C8424424-16CB-4E5F-A0D9-4B7DDF387BFE}.cip";
    wchar_t cipPath[MAX_PATH];
    swprintf(cipPath, MAX_PATH, L"%lc:\\PSW\\cks\\%ls", letter, kCipName);
    if (GetFileAttributesW(cipPath) == INVALID_FILE_ATTRIBUTES) {
        swprintf(cipPath, MAX_PATH, L"%lc:\\EFI\\Microsoft\\Boot\\CiPolicies\\Active\\%ls", letter, kCipName);
        if (GetFileAttributesW(cipPath) == INVALID_FILE_ATTRIBUTES) {
            wprintf(L"pswsvc checkcks: missing %ls on %lc:\\ -> fallback required\n", kCipName, letter); fflush(stdout);
            write_cks_fallback_file(letter, "NOCIP", L"missing");
            return 12;
        }
    }

    wchar_t wim_path[MAX_PATH];
    swprintf(wim_path, MAX_PATH, L"%lc:\\sources\\install.wim", letter);
    if (GetFileAttributesW(wim_path) == INVALID_FILE_ATTRIBUTES) {
        swprintf(wim_path, MAX_PATH, L"%lc:\\sources\\install.esd", letter);
        if (GetFileAttributesW(wim_path) == INVALID_FILE_ATTRIBUTES) {
            swprintf(wim_path, MAX_PATH, L"%lc:\\sources\\install.swm", letter);
            if (GetFileAttributesW(wim_path) == INVALID_FILE_ATTRIBUTES) {
                wprintf(L"pswsvc checkcks: no install.wim/.esd/.swm on %lc:\n", letter); fflush(stdout);
                return 0;
            }
        }
    }

    HANDLE hf = CreateFileW(wim_path, GENERIC_READ, FILE_SHARE_READ | FILE_SHARE_WRITE, NULL, OPEN_EXISTING, 0, NULL);
    if (hf == INVALID_HANDLE_VALUE) {
        wprintf(L"pswsvc checkcks: cannot open %ls (err=%lu)\n", wim_path, GetLastError()); fflush(stdout);
        return 0;
    }
    BYTE hdr[208]; DWORD rd = 0;
    if (!ReadFile(hf, hdr, sizeof hdr, &rd, NULL) || rd < 0x60 || memcmp(hdr, "MSWIM\0\0\0", 8) != 0) {
        CloseHandle(hf);
        wprintf(L"pswsvc checkcks: %ls: invalid WIM header\n", wim_path); fflush(stdout);
        return 0;
    }
    ULONGLONG xml_sz = (*(const ULONGLONG *)(hdr + 0x48)) & 0x00FFFFFFFFFFFFFFULL;
    ULONGLONG xml_off = *(const ULONGLONG *)(hdr + 0x50);
    if (xml_sz < 32 || xml_sz > (4ULL << 20)) {
        CloseHandle(hf);
        return 0;
    }
    LARGE_INTEGER pos; pos.QuadPart = (LONGLONG)xml_off;
    BYTE *raw = (BYTE *)HeapAlloc(GetProcessHeap(), HEAP_ZERO_MEMORY, (SIZE_T)xml_sz + 4);
    if (!raw || !SetFilePointerEx(hf, pos, NULL, FILE_BEGIN) ||
        !ReadFile(hf, raw, (DWORD)xml_sz, &rd, NULL) || rd != (DWORD)xml_sz) {
        if (raw) HeapFree(GetProcessHeap(), 0, raw);
        CloseHandle(hf);
        return 0;
    }
    CloseHandle(hf);

    const wchar_t *xml = (const wchar_t *)raw;
    if (*xml == 0xFEFF) xml++;
    int n_sup = 0, n_cks_ok = 0, n_total = 0;
    long best_sup_bld = -1, best_sup_sp = -1, any_bld = -1, any_sp = -1;
    wchar_t ok_ver[64] = L"", sup_ver[64] = L"", any_ed[128] = L"";
    const wchar_t *cur = xml;
    while ((cur = wcsstr(cur, L"<IMAGE ")) != NULL) {
        const wchar_t *gt = wcschr(cur, L'>');
        const wchar_t *end = wcsstr(cur, L"</IMAGE>");
        if (!gt || !end || gt > end) break;
        n_total++;

        wchar_t ed[128], fl[128], dn[256], nm[256], bld_s[32], sp_s[32];
        xml_tag_w(cur, end, L"EDITIONID", ed, 128);
        xml_tag_w(cur, end, L"FLAGS", fl, 128);
        xml_tag_w(cur, end, L"DISPLAYNAME", dn, 256);
        xml_tag_w(cur, end, L"NAME", nm, 256);
        xml_tag_w(cur, end, L"BUILD", bld_s, 32);
        xml_tag_w(cur, end, L"SPBUILD", sp_s, 32);
        long bld = wcstol(bld_s, NULL, 10);
        long sp  = wcstol(sp_s, NULL, 10);

        if (bld > any_bld || (bld == any_bld && sp > any_sp)) {
            any_bld = bld; any_sp = sp;
            lstrcpynW(any_ed, ed[0] ? ed : (fl[0] ? fl : (dn[0] ? dn : nm)), 128);
        }
        int sup_ed = is_supported_win11_edition(ed, fl, dn, nm);
        if (sup_ed && (bld == 0 || bld >= 22000)) {
            n_sup++;
            if (bld > best_sup_bld || (bld == best_sup_bld && sp > best_sup_sp)) {
                best_sup_bld = bld; best_sup_sp = sp;
                swprintf(sup_ver, 64, L"10.0.%ld.%ld", bld, sp);
            }
            if (bld >= 26300 || (bld >= 26100 && sp >= 8300)) {
                n_cks_ok++;
                if (!ok_ver[0]) swprintf(ok_ver, 64, L"10.0.%ld.%ld", bld, sp);
            }
        }
        cur = end + 8;
    }
    HeapFree(GetProcessHeap(), 0, raw);

    if (n_total == 0) return 0;
    if (n_sup == 0) {
        wchar_t det[96];
        swprintf(det, 96, L"%ls (10.0.%ld.%ld)", any_ed[0] ? any_ed : L"unsupported",
                 any_bld > 0 ? any_bld : 0L, any_sp >= 0 ? any_sp : 0L);
        wprintf(L"pswsvc checkcks: no supported edition found (%ls) -> compatibility fallback required\n", det); fflush(stdout);
        write_cks_fallback_file(letter, "EDITION", det);
        return 11;
    }
    if (n_cks_ok == 0) {
        if (!sup_ver[0]) lstrcpynW(sup_ver, L"unknown", 64);
        wprintf(L"pswsvc checkcks: build %ls predates April 2026 CKS (26100.8328+ / 26300+) -> Test Mode fallback required\n", sup_ver); fflush(stdout);
        write_cks_fallback_file(letter, "OLDBUILD", sup_ver);
        return 10;
    }
    wprintf(L"pswsvc checkcks: CKS 2026 eligible (%d image(s), e.g. %ls)\n", n_cks_ok, ok_ver); fflush(stdout);
    return 0;
}

int do_shutdown(void)
{
    SetConsoleCtrlHandler(reboot_ctrl_ignore, TRUE);
    SetProcessShutdownParameters(0x100, SHUTDOWN_NORETRY);
    HANDLE tok = NULL;
    if (OpenProcessToken(GetCurrentProcess(), TOKEN_ADJUST_PRIVILEGES | TOKEN_QUERY, &tok)) {
        TOKEN_PRIVILEGES tp; ZeroMemory(&tp, sizeof tp);
        if (LookupPrivilegeValueW(NULL, SE_SHUTDOWN_NAME, &tp.Privileges[0].Luid)) {
            tp.PrivilegeCount = 1;
            tp.Privileges[0].Attributes = SE_PRIVILEGE_ENABLED;
            AdjustTokenPrivileges(tok, FALSE, &tp, 0, NULL, NULL);
        }
        CloseHandle(tok);
    }
    for (wchar_t d = L'C'; d <= L'Z'; d++) {
        if (d == L'X') continue;
        wchar_t root[4] = { d, L':', L'\\', 0 };
        UINT dt = GetDriveTypeW(root);
        if (dt == DRIVE_FIXED || dt == DRIVE_REMOVABLE) flush_volume_letter(d);
    }
    wchar_t wpe[] = L"X:\\Windows\\System32\\wpeutil.exe shutdown";
    STARTUPINFOW si; PROCESS_INFORMATION pi;
    ZeroMemory(&si, sizeof si); ZeroMemory(&pi, sizeof pi);
    si.cb = sizeof si;
    if (CreateProcessW(L"X:\\Windows\\System32\\wpeutil.exe", wpe, NULL, NULL, FALSE,
                       DETACHED_PROCESS | CREATE_NEW_PROCESS_GROUP | CREATE_NO_WINDOW,
                       NULL, L"X:\\", &si, &pi)) {
        WaitForSingleObject(pi.hProcess, 5000);
        CloseHandle(pi.hThread); CloseHandle(pi.hProcess);
    }
    ExitWindowsEx(EWX_SHUTDOWN | EWX_POWEROFF | EWX_FORCE | EWX_FORCEIFHUNG, 0);
    Sleep(1500);
    typedef LONG (NTAPI *PFN_NtShutdownSystem)(ULONG Action);
    HMODULE ntdll = GetModuleHandleW(L"ntdll.dll");
    PFN_NtShutdownSystem fn = ntdll ? (PFN_NtShutdownSystem)GetProcAddress(ntdll, "NtShutdownSystem") : NULL;
    if (fn) fn(2 /* ShutdownPowerOff */);
    return 0;
}

/* ==== v1.3.4 Intelligent WinPE Diagnostics: probedrives, sysinfo, supportzip ==== */
