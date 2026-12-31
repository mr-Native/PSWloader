/* SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0 */
#include "pswsvc_common.h"

/* v1.9: the corner text of Windows (watermark) is a group of string-table entries in shell32.dll.mui; see
 * tools/psw-hide-watermark.py (same rules). Entries are blanked with spaces of the same length:
 *   - the test-mode entry (Testmodus / Test Mode / ...);
 *   - every entry holding "(Build %ws" in the 16 entries from the test-mode entry, and the entry after the last of them;
 *   - the entry "%ws Build %ws" and the following entries up to the end of its block (empty entry).
 * Language independent apart from the test-mode words. Returns the number of blanked entries. */
static DWORD wm_entry(const BYTE *b, DWORD len, DWORD k) { return (k + 2 <= len) ? (DWORD)(b[k] | (b[k + 1] << 8)) : 0; }
static int wm_has(const BYTE *b, DWORD k, DWORD n, const wchar_t *needle)
{
    DWORD m = (DWORD)wcslen(needle);
    for (DWORD i = 0; i + m <= n; i++) if (!memcmp(b + k + 2 + 2 * i, needle, 2 * m)) return 1;
    return 0;
}
static void wm_blank(BYTE *b, DWORD k, DWORD n) { for (DWORD c = 0; c < n; c++) { b[k + 2 + 2 * c] = ' '; b[k + 3 + 2 * c] = 0; } }
static int wm_patch(BYTE *b, DWORD len)
{
    static const wchar_t *needles[] = { L"Testmodus", L"Test Mode", L"Mode test", L"Modo de prueba", L"Modalit\x00e0 test" };
    BYTE *orig = (BYTE *)HeapAlloc(GetProcessHeap(), 0, len ? len : 1); int hits = 0;
    if (!orig) return 0;
    memcpy(orig, b, len);
    for (size_t q = 0; q < sizeof needles / sizeof needles[0]; q++) {
        DWORD nl = (DWORD)wcslen(needles[q]);
        for (DWORD i = 2; i + 2 * nl <= len; i += 2) {
            if (wm_entry(orig, len, i - 2) != nl || memcmp(orig + i, needles[q], 2 * nl)) continue;
            wm_blank(b, i - 2, nl); hits++;
            DWORD p = i - 2, last = 0; int have = 0;
            for (int e = 0; e < 16 && p + 2 <= len; e++) {
                DWORD n = wm_entry(orig, len, p);
                if (p + 2 + 2 * n > len) break;
                if (n && wm_has(orig, p, n, L"(Build %ws")) { wm_blank(b, p, n); hits++; last = p; have = 1; }
                p += 2 + 2 * n;
            }
            if (have) { DWORD q2 = last + 2 + 2 * wm_entry(orig, len, last), n2 = wm_entry(orig, len, q2); if (n2 && q2 + 2 + 2 * n2 <= len) { wm_blank(b, q2, n2); hits++; } }
        }
    }
    static const wchar_t bw[] = L"%ws Build %ws"; DWORD bl = 13;
    for (DWORD i = 2; i + 2 * bl <= len; i += 2) {
        if (wm_entry(orig, len, i - 2) != bl || memcmp(orig + i, bw, 2 * bl)) continue;
        DWORD p = i - 2;
        for (int e = 0; e < 16 && p + 2 <= len; e++) {
            DWORD n = wm_entry(orig, len, p);
            if (!n || p + 2 + 2 * n > len) break;
            wm_blank(b, p, n); hits++; p += 2 + 2 * n;
        }
    }
    HeapFree(GetProcessHeap(), 0, orig);
    return hits;
}
static BYTE *read_all(const wchar_t *f, DWORD *len)
{
    HANDLE h = CreateFileW(f, GENERIC_READ, FILE_SHARE_READ | FILE_SHARE_DELETE, NULL, OPEN_EXISTING, 0, NULL);
    if (h == INVALID_HANDLE_VALUE) return NULL;
    DWORD n = 0; *len = GetFileSize(h, NULL); BYTE *b = (BYTE *)HeapAlloc(GetProcessHeap(), 0, *len ? *len : 1);
    BOOL ok = b && ReadFile(h, b, *len, &n, NULL) && n == *len; CloseHandle(h);
    if (!ok && b) { HeapFree(GetProcessHeap(), 0, b); b = NULL; }
    return b;
}
static BOOL write_all(const wchar_t *f, const BYTE *b, DWORD len)
{
    HANDLE h = CreateFileW(f, GENERIC_WRITE, 0, NULL, CREATE_ALWAYS, 0, NULL); DWORD n = 0;
    BOOL ok = h != INVALID_HANDLE_VALUE && WriteFile(h, b, len, &n, NULL) && n == len;
    if (h != INVALID_HANDLE_VALUE) CloseHandle(h);
    return ok;
}
/* v1.9: patchmui <in> <out> - write the blanked copy (also when nothing was left to blank) */
int patchmui(const wchar_t *in, const wchar_t *out)
{
    DWORD len = 0; BYTE *b = read_all(in, &len);
    if (!b) { wprintf(L"pswsvc patchmui: %ls: read error\n", in); return 2; }
    int hits = wm_patch(b, len); BOOL ok = write_all(out, b, len);
    wprintf(L"pswsvc patchmui: %ls: %d entries blanked -> %ls %ls\n", in, hits, out, ok ? L"ok" : L"WRITE FAILED");
    HeapFree(GetProcessHeap(), 0, b);
    return ok ? 0 : 3;
}
/* v1.8 (v1.9: full corner text): the RAM copy of Windows PE's shell32.dll.mui, swapped in by rename */
int hidetestmode(void)
{
    wchar_t sys[MAX_PATH], pat[MAX_PATH]; GetSystemDirectoryW(sys, MAX_PATH);
    swprintf(pat, MAX_PATH, L"%ls\\*", sys);
    WIN32_FIND_DATAW fd; HANDLE fh = FindFirstFileW(pat, &fd);
    if (fh == INVALID_HANDLE_VALUE) return 2;
    do {
        if (!(fd.dwFileAttributes & FILE_ATTRIBUTE_DIRECTORY) || wcslen(fd.cFileName) != 5 || fd.cFileName[2] != L'-') continue;
        wchar_t f[MAX_PATH], fnew[MAX_PATH], fold[MAX_PATH]; DWORD len = 0;
        swprintf(f, MAX_PATH, L"%ls\\%ls\\shell32.dll.mui", sys, fd.cFileName);
        BYTE *b = read_all(f, &len);
        if (!b) continue;
        int hit = wm_patch(b, len); BOOL ok = TRUE;
        if (hit) {
            swprintf(fnew, MAX_PATH, L"%ls.psw-new", f); swprintf(fold, MAX_PATH, L"%ls.psw-orig", f);
            ok = write_all(fnew, b, len) && MoveFileExW(f, fold, MOVEFILE_REPLACE_EXISTING) && MoveFileExW(fnew, f, 0);
        }
        wprintf(L"pswsvc hidetestmode: %ls: %d entries %ls\n", f, hit, hit ? (ok ? L"hidden" : L"FAILED") : L"(nothing to hide)");
        HeapFree(GetProcessHeap(), 0, b);
    } while (FindNextFileW(fh, &fd));
    FindClose(fh);
    RedrawWindow(NULL, NULL, NULL, RDW_INVALIDATE | RDW_ERASE | RDW_ALLCHILDREN);
    SendMessageTimeoutW(HWND_BROADCAST, WM_SETTINGCHANGE, 0, (LPARAM)L"Environment", SMTO_ABORTIFHUNG, 2000, NULL);
    return 0;
}

/* v2.0: import a DER certificate into LocalMachine\Root and TrustedPublisher (WinPE has no certutil.exe) */
int addcert(const wchar_t *path)
{
    DWORD len = 0;
    BYTE *der = read_all(path, &len);
    if (!der || !len) { wprintf(L"pswsvc addcert: %ls: read error\n", path); if (der) HeapFree(GetProcessHeap(), 0, der); return 2; }
    static const wchar_t *stores[] = { L"Root", L"TrustedPublisher" };
    int rc = 0;
    for (int i = 0; i < 2; i++) {
        HCERTSTORE st = CertOpenStore(CERT_STORE_PROV_SYSTEM_W, 0, 0,
                                      CERT_SYSTEM_STORE_LOCAL_MACHINE | CERT_STORE_OPEN_EXISTING_FLAG | CERT_STORE_MAXIMUM_ALLOWED_FLAG, stores[i]);
        if (!st) st = CertOpenStore(CERT_STORE_PROV_SYSTEM_W, 0, 0, CERT_SYSTEM_STORE_LOCAL_MACHINE, stores[i]);
        if (!st) { wprintf(L"pswsvc addcert: open %ls failed (%lu)\n", stores[i], GetLastError()); rc = 1; continue; }
        BOOL ok = CertAddEncodedCertificateToStore(st, X509_ASN_ENCODING | PKCS_7_ASN_ENCODING, der, len,
                                                   CERT_STORE_ADD_REPLACE_EXISTING, NULL);
        DWORD err = ok ? 0 : GetLastError();
        CertCloseStore(st, 0);
        if (!ok && (err == ERROR_ACCESS_DENIED || err == CRYPT_E_NOT_FOUND)) {
            /* WinPE 26100 can deny CertAddEncodedCertificateToStore on the system TrustedPublisher store;
               fall back to the registry-backed HKLM store directly (or USE_EXISTING if already present). */
            HKEY hk = NULL;
            wchar_t sub[160];
            swprintf(sub, 160, L"SOFTWARE\\Microsoft\\SystemCertificates\\%ls", stores[i]);
            if (RegCreateKeyExW(HKEY_LOCAL_MACHINE, sub, 0, NULL, 0, KEY_ALL_ACCESS, NULL, &hk, NULL) == ERROR_SUCCESS) {
                HCERTSTORE rst = CertOpenStore(CERT_STORE_PROV_SYSTEM_REGISTRY_W, 0, 0,
                                               CERT_SYSTEM_STORE_LOCAL_MACHINE, stores[i]);
                if (rst) {
                    ok = CertAddEncodedCertificateToStore(rst, X509_ASN_ENCODING | PKCS_7_ASN_ENCODING, der, len,
                                                          CERT_STORE_ADD_USE_EXISTING, NULL);
                    err = ok ? 0 : GetLastError();
                    CertCloseStore(rst, 0);
                }
                RegCloseKey(hk);
            }
            if (!ok && err == CRYPT_E_EXISTS) { ok = TRUE; err = 0; }
            if (!ok && i == 1 && err == ERROR_ACCESS_DENIED) {
                /* Root succeeded; don't fail WinPE setup purely on read-only TrustedPublisher ACL */
                wprintf(L"pswsvc addcert: %ls -> skipped (read-only ACL in WinPE, err=%lu)\n", stores[i], err);
                continue;
            }
        }
        wprintf(L"pswsvc addcert: %ls -> %ls (%lu)\n", stores[i], ok ? L"ok" : L"FAILED", err);
        if (!ok) rc = 1;
    }
    HeapFree(GetProcessHeap(), 0, der);
    return rc;
}

int multi_sz_has_i(const wchar_t *buf, DWORD chars, const wchar_t *needle)
{
    DWORD pos = 0;
    while (pos < chars && buf[pos]) {
        const wchar_t *s = buf + pos;
        size_t sl = wcslen(s);
        if (!_wcsicmp(s, needle)) return 1;
        pos += (DWORD)sl + 1;
    }
    return 0;
}

static int multi_sz_contains_substr_i(const wchar_t *buf, DWORD chars, const wchar_t *sub)
{
    size_t nl = wcslen(sub);
    DWORD pos = 0;
    while (pos < chars && buf[pos]) {
        const wchar_t *s = buf + pos;
        size_t sl = wcslen(s);
        for (size_t i = 0; i + nl <= sl; i++) {
            if (!_wcsnicmp(s + i, sub, nl)) return 1;
        }
        pos += (DWORD)sl + 1;
    }
    return 0;
}

static void reg_set_dw(HKEY k, const wchar_t *name, DWORD val)
{
    RegSetValueExW(k, name, 0, REG_DWORD, (const BYTE *)&val, sizeof val);
}

static void reg_set_str(HKEY k, const wchar_t *name, DWORD type, const wchar_t *val)
{
    RegSetValueExW(k, name, 0, type, (const BYTE *)val, (DWORD)((wcslen(val) + 1) * sizeof(wchar_t)));
}

static void reg_prepend_multisz(HKEY k, const wchar_t *name, const wchar_t *item)
{
    wchar_t cur[2048]; DWORD cb = sizeof cur, type = 0;
    ZeroMemory(cur, sizeof cur);
    if (RegQueryValueExW(k, name, NULL, &type, (BYTE *)cur, &cb) == ERROR_SUCCESS && type == REG_MULTI_SZ) {
        if (multi_sz_has_i(cur, cb / sizeof(wchar_t), item)) return;
    } else {
        cb = 0;
    }
    wchar_t out[2048]; DWORD opos = 0;
    size_t il = wcslen(item);
    if (il + 2 >= 2048) return;
    memcpy(out, item, (il + 1) * sizeof(wchar_t));
    opos = (DWORD)(il + 1);
    DWORD cpos = 0, cchars = cb / sizeof(wchar_t);
    while (cpos < cchars && cur[cpos]) {
        size_t sl = wcslen(cur + cpos);
        if (opos + sl + 2 < 2048) {
            memcpy(out + opos, cur + cpos, (sl + 1) * sizeof(wchar_t));
            opos += (DWORD)(sl + 1);
        }
        cpos += (DWORD)(sl + 1);
    }
    out[opos++] = 0;
    RegSetValueExW(k, name, 0, REG_MULTI_SZ, (const BYTE *)out, opos * sizeof(wchar_t));
}

static void reg_remove_multisz(HKEY k, const wchar_t *name, const wchar_t *item)
{
    wchar_t cur[2048]; DWORD cb = sizeof cur, type = 0;
    ZeroMemory(cur, sizeof cur);
    if (RegQueryValueExW(k, name, NULL, &type, (BYTE *)cur, &cb) != ERROR_SUCCESS || type != REG_MULTI_SZ) return;
    if (!multi_sz_has_i(cur, cb / sizeof(wchar_t), item)) return;
    wchar_t out[2048]; DWORD opos = 0;
    DWORD cpos = 0, cchars = cb / sizeof(wchar_t);
    while (cpos < cchars && cur[cpos]) {
        size_t sl = wcslen(cur + cpos);
        if (_wcsicmp(cur + cpos, item) != 0 && opos + sl + 2 < 2048) {
            memcpy(out + opos, cur + cpos, (sl + 1) * sizeof(wchar_t));
            opos += (DWORD)(sl + 1);
        }
        cpos += (DWORD)(sl + 1);
    }
    if (opos == 0) {
        RegDeleteValueW(k, name);
    } else {
        out[opos++] = 0;
        RegSetValueExW(k, name, 0, REG_MULTI_SZ, (const BYTE *)out, opos * sizeof(wchar_t));
    }
}

/* v2.1: check if custom PSWloader drivers can load (testsigning ON for v1.2, OR UEFI Secure Boot ON for v1.3 CKS) */
typedef struct { ULONG Length; ULONG CodeIntegrityOptions; } PSW_CI_INFO;
typedef LONG (WINAPI *PFN_NtQuerySystemInformation)(ULONG, PVOID, ULONG, PULONG);
int is_secureboot_on(void)
{
    HKEY hk = NULL;
    DWORD val = 0, sz = sizeof val, typ = 0;
    if (RegOpenKeyExW(HKEY_LOCAL_MACHINE, L"SYSTEM\\CurrentControlSet\\Control\\SecureBoot\\State", 0, KEY_READ, &hk) == ERROR_SUCCESS) {
        if (RegQueryValueExW(hk, L"UEFISecureBootEnabled", NULL, &typ, (BYTE *)&val, &sz) == ERROR_SUCCESS && typ == REG_DWORD && val == 1) {
            RegCloseKey(hk);
            return 1;
        }
        RegCloseKey(hk);
    }
    return 0;
}
int is_testsigning_on(void)
{
    /* v1.14 (otherwise Windows Setup lists no PS5 disk): Windows PE's ProductPolicy has no
     * CodeIntegrity-AllowConfigurablePolicy-CustomKernelSigners - under Secure Boot the PSWloader-signed drivers do not
     * load there. Only test signing counts in Windows PE (the installed Windows gets Secure Boot + CKS). */
    if (is_secureboot_on())
        wprintf(L"pswsvc: UEFI Secure Boot is ON - Windows PE cannot use Custom Kernel Signers, test signing is needed here\n");
    HMODULE nt = GetModuleHandleW(L"ntdll.dll");
    if (!nt) return 1;
    PFN_NtQuerySystemInformation fn = (PFN_NtQuerySystemInformation)GetProcAddress(nt, "NtQuerySystemInformation");
    if (!fn) return 1;
    PSW_CI_INFO ci = { sizeof ci, 0 };
    ULONG ret = 0;
    if (fn(103 /* SystemCodeIntegrityInformation */, &ci, sizeof ci, &ret) != 0) return 1;
    wprintf(L"pswsvc: CodeIntegrityOptions=0x%08lx (testsigning=%d)\n", ci.CodeIntegrityOptions, (ci.CodeIntegrityOptions & 0x02) ? 1 : 0);
    return (ci.CodeIntegrityOptions & 0x02) ? 1 : 0;
}

/* v2.0: install ps5nvmsi + ps5m2flt in WinPE for ANY PCI NVMe (PCI\CC_010802) and restart the NVMe controller */
int nvmeinit(const wchar_t *nvmsi_src, const wchar_t *m2flt_src)
{
    if (!is_testsigning_on()) {
        wprintf(L"pswsvc nvmeinit: TESTSIGNING is OFF - skipping filter attach to avoid breaking disks (error 577)\n");
        return 577;
    }
    wchar_t sys[MAX_PATH], dst_nv[MAX_PATH], dst_m2[MAX_PATH];
    GetSystemDirectoryW(sys, MAX_PATH);
    swprintf(dst_nv, MAX_PATH, L"%ls\\drivers\\ps5nvmsi.sys", sys);
    swprintf(dst_m2, MAX_PATH, L"%ls\\drivers\\ps5m2flt.sys", sys);
    BOOL c1 = CopyFileW(nvmsi_src, dst_nv, FALSE);
    BOOL c2 = CopyFileW(m2flt_src, dst_m2, FALSE);
    wprintf(L"pswsvc nvmeinit: copy ps5nvmsi=%ls ps5m2flt=%ls\n", c1 ? L"ok" : L"FAIL", c2 ? L"ok" : L"FAIL");

    HKEY hk = NULL, pk = NULL;
    if (RegCreateKeyExW(HKEY_LOCAL_MACHINE, L"SYSTEM\\CurrentControlSet\\Services\\ps5nvmsi", 0, NULL, 0, KEY_ALL_ACCESS, NULL, &hk, NULL) == ERROR_SUCCESS) {
        reg_set_dw(hk, L"Type", 1); reg_set_dw(hk, L"Start", 0); reg_set_dw(hk, L"ErrorControl", 1);
        reg_set_str(hk, L"Group", REG_SZ, L"SCSI miniport");
        reg_set_str(hk, L"ImagePath", REG_EXPAND_SZ, L"System32\\drivers\\ps5nvmsi.sys");
        reg_set_str(hk, L"DisplayName", REG_SZ, L"PS5 NVMe MSI proxy filter (ps5nvmsi)");
        if (RegCreateKeyExW(hk, L"Parameters", 0, NULL, 0, KEY_ALL_ACCESS, NULL, &pk, NULL) == ERROR_SUCCESS) {
            reg_set_str(pk, L"InstalledBy", REG_SZ, L"pswsvc");
            reg_set_dw(pk, L"MsiAddrTemplate", 0xFEE0000CU);
            reg_set_dw(pk, L"MsiDataTemplate", 0x4900U);
            reg_set_dw(pk, L"MsiDestKind", 2U);
            reg_set_dw(pk, L"OrigLowerFiltersPresent", 0U);
            RegCloseKey(pk);
        }
        RegDeleteKeyW(hk, L"StartOverride");
        RegCloseKey(hk);
    }
    if (RegCreateKeyExW(HKEY_LOCAL_MACHINE, L"SYSTEM\\CurrentControlSet\\Services\\ps5m2flt", 0, NULL, 0, KEY_ALL_ACCESS, NULL, &hk, NULL) == ERROR_SUCCESS) {
        reg_set_dw(hk, L"Type", 1); reg_set_dw(hk, L"Start", 0); reg_set_dw(hk, L"ErrorControl", 1);
        reg_set_str(hk, L"Group", REG_SZ, L"System Bus Extender");
        reg_set_str(hk, L"ImagePath", REG_EXPAND_SZ, L"System32\\drivers\\ps5m2flt.sys");
        reg_set_str(hk, L"DisplayName", REG_SZ, L"PS5 M.2 Nested GPT Overlay Filter");
        RegDeleteKeyW(hk, L"StartOverride");
        RegCloseKey(hk);
    }
    if (RegOpenKeyExW(HKEY_LOCAL_MACHINE, L"SYSTEM\\CurrentControlSet\\Services\\stornvme", 0, KEY_ALL_ACCESS, &hk) == ERROR_SUCCESS) {
        RegDeleteKeyW(hk, L"StartOverride");
        RegCloseKey(hk);
    }
    int disk_had_m2flt = 0;
    if (RegOpenKeyExW(HKEY_LOCAL_MACHINE, L"SYSTEM\\CurrentControlSet\\Control\\Class\\{4d36e967-e325-11ce-bfc1-08002be10318}", 0, KEY_ALL_ACCESS, &hk) == ERROR_SUCCESS) {
        wchar_t uf[1024]; DWORD uf_cb = sizeof uf - 4; ZeroMemory(uf, sizeof uf);
        if (RegQueryValueExW(hk, L"UpperFilters", NULL, NULL, (BYTE *)uf, &uf_cb) == ERROR_SUCCESS &&
            multi_sz_has_i(uf, uf_cb / sizeof(wchar_t), L"ps5m2flt"))
            disk_had_m2flt = 1;
        reg_prepend_multisz(hk, L"UpperFilters", L"ps5m2flt");
        RegCloseKey(hk);
    }

    HDEVINFO set = SetupDiGetClassDevsW(NULL, L"PCI", NULL, DIGCF_PRESENT | DIGCF_ALLCLASSES);
    if (set == INVALID_HANDLE_VALUE) { wprintf(L"pswsvc nvmeinit: SetupDiGetClassDevs error %lu\n", GetLastError()); return 1; }
    SP_DEVINFO_DATA dev; ZeroMemory(&dev, sizeof dev); dev.cbSize = sizeof dev;
    int found = 0, restarted = 0;
    for (DWORD i = 0; SetupDiEnumDeviceInfo(set, i, &dev); i++) {
        wchar_t ids[2048]; DWORD cb = 0; int is_nvme = 0;
        ZeroMemory(ids, sizeof ids);
        if (SetupDiGetDeviceRegistryPropertyW(set, &dev, SPDRP_COMPATIBLEIDS, NULL, (BYTE *)ids, sizeof ids - 2, &cb))
            is_nvme |= multi_sz_contains_substr_i(ids, cb / sizeof(wchar_t), L"PCI\\CC_010802");
        ZeroMemory(ids, sizeof ids);
        if (!is_nvme && SetupDiGetDeviceRegistryPropertyW(set, &dev, SPDRP_HARDWAREID, NULL, (BYTE *)ids, sizeof ids - 2, &cb))
            is_nvme |= multi_sz_contains_substr_i(ids, cb / sizeof(wchar_t), L"PCI\\CC_010802");
        if (!is_nvme) continue;
        found++;
        wchar_t inst[512] = L"";
        SetupDiGetDeviceInstanceIdW(set, &dev, inst, 512, NULL);
        wprintf(L"pswsvc nvmeinit: found NVMe %ls\n", inst);

        /* Set LowerFilters = ps5nvmsi on this PCI NVMe devnode */
        int had_lf = 0, had_msi = 0;
        wchar_t lf[1024]; DWORD lf_cb = 0; ZeroMemory(lf, sizeof lf);
        if (SetupDiGetDeviceRegistryPropertyW(set, &dev, SPDRP_LOWERFILTERS, NULL, (BYTE *)lf, sizeof lf - 4, &lf_cb) &&
            multi_sz_has_i(lf, lf_cb / sizeof(wchar_t), L"ps5nvmsi")) {
            had_lf = 1;
        } else {
            wchar_t nlf[1024]; DWORD pos = 0;
            wcscpy(nlf, L"ps5nvmsi"); pos = 9;
            DWORD cpos = 0, cchars = lf_cb / sizeof(wchar_t);
            while (cpos < cchars && lf[cpos]) {
                size_t sl = wcslen(lf + cpos);
                if (pos + sl + 2 < 1024) { memcpy(nlf + pos, lf + cpos, (sl + 1) * sizeof(wchar_t)); pos += (DWORD)(sl + 1); }
                cpos += (DWORD)(sl + 1);
            }
            nlf[pos++] = 0;
            BOOL ok = SetupDiSetDeviceRegistryPropertyW(set, &dev, SPDRP_LOWERFILTERS, (const BYTE *)nlf, pos * sizeof(wchar_t));
            wprintf(L"pswsvc nvmeinit:   LowerFilters=ps5nvmsi: %ls (%lu)\n", ok ? L"ok" : L"FAIL", ok ? 0 : GetLastError());
        }

        /* Set MSISupported=1 and MessageNumberLimit=1 in hardware Device Parameters */
        HKEY hwk = NULL;
        if (CM_Open_DevNode_Key(dev.DevInst, KEY_ALL_ACCESS, 0, RegDisposition_OpenAlways, &hwk, CM_REGISTRY_HARDWARE) == CR_SUCCESS) {
            HKEY msik = NULL;
            if (RegCreateKeyExW(hwk, L"Interrupt Management\\MessageSignaledInterruptProperties", 0, NULL, 0, KEY_ALL_ACCESS, NULL, &msik, NULL) == ERROR_SUCCESS) {
                DWORD cur_sup = 0, cur_lim = 0, dcb = sizeof(DWORD);
                if (RegQueryValueExW(msik, L"MSISupported", NULL, NULL, (BYTE *)&cur_sup, &dcb) == ERROR_SUCCESS && cur_sup == 1) {
                    dcb = sizeof(DWORD);
                    if (RegQueryValueExW(msik, L"MessageNumberLimit", NULL, NULL, (BYTE *)&cur_lim, &dcb) == ERROR_SUCCESS && cur_lim == 1)
                        had_msi = 1;
                }
                reg_set_dw(msik, L"MSISupported", 1);
                reg_set_dw(msik, L"MessageNumberLimit", 1);
                RegCloseKey(msik);
                wprintf(L"pswsvc nvmeinit:   MSISupported=1 MessageNumberLimit=1 ok\n");
            }
            RegCloseKey(hwk);
        }

        ULONG dn_st = 0, dn_prob = 0;
        if (disk_had_m2flt && had_lf && had_msi &&
            CM_Get_DevNode_Status(&dn_st, &dn_prob, dev.DevInst, 0) == CR_SUCCESS &&
            (dn_st & DN_STARTED) && dn_prob == 0) {
            wprintf(L"pswsvc nvmeinit:   already started cleanly with ps5nvmsi+ps5m2flt - skipping controller cycle\n");
            continue;
        }

        /* Restart the NVMe PCI device so ps5nvmsi attaches and stornvme starts cleanly */
        SP_PROPCHANGE_PARAMS pc; ZeroMemory(&pc, sizeof pc);
        pc.ClassInstallHeader.cbSize = sizeof(SP_CLASSINSTALL_HEADER);
        pc.ClassInstallHeader.InstallFunction = DIF_PROPERTYCHANGE;
        pc.Scope = DICS_FLAG_GLOBAL;
        pc.StateChange = DICS_DISABLE;
        BOOL d_ok = SetupDiSetClassInstallParamsW(set, &dev, &pc.ClassInstallHeader, sizeof pc) &&
                    SetupDiCallClassInstaller(DIF_PROPERTYCHANGE, set, &dev);
        Sleep(500);
        pc.StateChange = DICS_ENABLE;
        BOOL e_ok = SetupDiSetClassInstallParamsW(set, &dev, &pc.ClassInstallHeader, sizeof pc) &&
                    SetupDiCallClassInstaller(DIF_PROPERTYCHANGE, set, &dev);
        if (!e_ok) {
            pc.StateChange = DICS_PROPCHANGE;
            e_ok = SetupDiSetClassInstallParamsW(set, &dev, &pc.ClassInstallHeader, sizeof pc) &&
                   SetupDiCallClassInstaller(DIF_PROPERTYCHANGE, set, &dev);
        }
        restarted++;
        wprintf(L"pswsvc nvmeinit:   restart disable=%d enable=%d (err=%lu)\n", (int)d_ok, (int)e_ok, e_ok ? 0 : GetLastError());
    }
    SetupDiDestroyDeviceInfoList(set);
    if (restarted) {
        DEVINST root = 0;
        if (CM_Locate_DevNodeW(&root, NULL, CM_LOCATE_DEVNODE_NORMAL) == CR_SUCCESS)
            CM_Reenumerate_DevNode(root, CM_REENUMERATE_SYNCHRONOUS);
        Sleep(3000);
    }
    wprintf(L"pswsvc nvmeinit: %d NVMe controller(s) processed\n", found);
    return 0;
}

/* v2.1: enable SeBackupPrivilege + SeRestorePrivilege so RegLoadKeyW / RegUnLoadKeyW work in WinPE */
static void enable_reg_privs(void)
{
    HANDLE tok = NULL;
    if (!OpenProcessToken(GetCurrentProcess(), TOKEN_ADJUST_PRIVILEGES | TOKEN_QUERY, &tok)) return;
    static const wchar_t *privs[] = { SE_RESTORE_NAME, SE_BACKUP_NAME };
    for (int i = 0; i < 2; i++) {
        TOKEN_PRIVILEGES tp; ZeroMemory(&tp, sizeof tp);
        if (LookupPrivilegeValueW(NULL, privs[i], &tp.Privileges[0].Luid)) {
            tp.PrivilegeCount = 1;
            tp.Privileges[0].Attributes = SE_PRIVILEGE_ENABLED;
            AdjustTokenPrivileges(tok, FALSE, &tp, sizeof tp, NULL, NULL);
        }
    }
    CloseHandle(tok);
}

static int offline_pe_version(const wchar_t *path, WORD *build, WORD *ubr)
{
    DWORD dummy = 0, sz = GetFileVersionInfoSizeW(path, &dummy);
    if (!sz || sz > 2 * 1024 * 1024) return 0;
    BYTE *buf = (BYTE *)HeapAlloc(GetProcessHeap(), 0, sz);
    if (!buf) return 0;
    int ok = 0;
    if (GetFileVersionInfoW(path, 0, sz, buf)) {
        VS_FIXEDFILEINFO *ffi = NULL; UINT len = 0;
        if (VerQueryValueW(buf, L"\\", (LPVOID *)&ffi, &len) && ffi && len >= sizeof(VS_FIXEDFILEINFO)) {
            *build = HIWORD(ffi->dwFileVersionLS);
            *ubr   = LOWORD(ffi->dwFileVersionLS);
            ok = 1;
        }
    }
    HeapFree(GetProcessHeap(), 0, buf);
    return ok;
}

/* Returns 1 = eligible (Win 11 Pro/Ent/Edu >= 26100.8300 or >= 26300), 0 = ineligible, -1 = hive locked/unreadable */
static int offline_cks_eligible(wchar_t drive, FILE *logf)
{
    wchar_t pKrnl[MAX_PATH], pCi[MAX_PATH], swHive[MAX_PATH];
    swprintf(pKrnl, MAX_PATH, L"%lc:\\Windows\\System32\\ntoskrnl.exe", drive);
    swprintf(pCi,   MAX_PATH, L"%lc:\\Windows\\System32\\ci.dll", drive);
    WORD b1 = 0, u1 = 0, b2 = 0, u2 = 0;
    int ok1 = offline_pe_version(pKrnl, &b1, &u1);
    int ok2 = offline_pe_version(pCi, &b2, &u2);
    if (!ok1 && !ok2) return -1;
    WORD build = ok1 ? b1 : b2;
    if (ok2 && b2 > build) build = b2;
    WORD ubr = (ok1 && u1 > u2) ? u1 : u2;
    if (ok2 && !ok1) ubr = u2;
    if (psw_is_cks_eligible_build(build, ubr, L"Pro") == 0) {
        if (logf) { fwprintf(logf, L"nvmewatch: %lc:\\ CKS ineligible (build 10.0.%u.%u predates 26100.8300 / 26300)\n", drive, build, ubr); fflush(logf); }
        return 0;
    }

    swprintf(swHive, MAX_PATH, L"%lc:\\Windows\\System32\\config\\SOFTWARE", drive);
    if (GetFileAttributesW(swHive) == INVALID_FILE_ATTRIBUTES) return -1;
    static const wchar_t kSwKey[] = L"PSW_OFFLINE_SW";
    RegUnLoadKeyW(HKEY_LOCAL_MACHINE, kSwKey);
    LONG swrc = RegLoadKeyW(HKEY_LOCAL_MACHINE, kSwKey, swHive);
    if (swrc != ERROR_SUCCESS) {
        if (logf) { fwprintf(logf, L"nvmewatch: %lc:\\ CKS deferred (SOFTWARE hive busy rc=%ld)\n", drive, swrc); fflush(logf); }
        return -1;
    }
    wchar_t ed[128] = L"";
    int gotEd = 0;
    HKEY hk = NULL;
    if (RegOpenKeyExW(HKEY_LOCAL_MACHINE, L"PSW_OFFLINE_SW\\Microsoft\\Windows NT\\CurrentVersion", 0, KEY_READ, &hk) == ERROR_SUCCESS) {
        DWORD tp = 0, cb = sizeof(ed) - sizeof(wchar_t);
        if (RegQueryValueExW(hk, L"EditionID", NULL, &tp, (LPBYTE)ed, &cb) == ERROR_SUCCESS && tp == REG_SZ && ed[0]) gotEd = 1;
        RegCloseKey(hk);
    }
    RegUnLoadKeyW(HKEY_LOCAL_MACHINE, kSwKey);
    if (!gotEd) return -1;
    if (_wcsnicmp(ed, L"Core", 4) == 0) {
        if (logf) { fwprintf(logf, L"nvmewatch: %lc:\\ CKS ineligible (EditionID=%ls, build 10.0.%u.%u)\n", drive, ed, build, ubr); fflush(logf); }
        return 0;
    }
    if (logf) { fwprintf(logf, L"nvmewatch: %lc:\\ CKS eligible (EditionID=%ls, build 10.0.%u.%u)\n", drive, ed, build, ubr); fflush(logf); }
    return 1;
}

/* Find the target ESP volume on targetDisk (has bootmgfw.efi, NOT sources\boot.wim). Returns 1 if found. */
static int find_esp_on_disk(long targetDisk, wchar_t *outVol, size_t outCap)
{
    if (targetDisk < 0 || !outVol || outCap < 16) return 0;
    outVol[0] = 0;
    wchar_t vol[MAX_PATH];
    HANDLE hv = FindFirstVolumeW(vol, MAX_PATH);
    if (hv == INVALID_HANDLE_VALUE) return 0;
    int found = 0;
    do {
        wchar_t vdev[MAX_PATH];
        lstrcpynW(vdev, vol, MAX_PATH);
        size_t n = wcslen(vdev);
        while (n > 0 && vdev[n - 1] == L'\\') vdev[--n] = 0;
        if (disk_number(vdev) != targetDisk) continue;
        wchar_t pBoot[MAX_PATH + 64], pWim[MAX_PATH + 64];
        swprintf(pBoot, MAX_PATH + 64, L"%lsEFI\\Microsoft\\Boot\\bootmgfw.efi", vol);
        swprintf(pWim,  MAX_PATH + 64, L"%lssources\\boot.wim", vol);
        if (GetFileAttributesW(pBoot) != INVALID_FILE_ATTRIBUTES &&
            GetFileAttributesW(pWim)  == INVALID_FILE_ATTRIBUTES) {
            lstrcpynW(outVol, vol, (int)outCap);
            found = 1;
            break;
        }
    } while (FindNextVolumeW(hv, vol, MAX_PATH));
    FindVolumeClose(hv);
    return found;
}

void mirror_to_rundir(wchar_t stick, const wchar_t *src, const wchar_t *name);

/* v2.1: inject ps5nvmsi + ps5m2flt as boot-start drivers into an offline Windows installation on <drive>:\ */
/* v2.4 (PSWloader v1.3.4, LTSC 2024 support): also disable offline VBS/HVCI and stage the CKS .cip policy
 * into System32\CodeIntegrity\CiPolicies\Active so Windows 11 Enterprise/IoT LTSC 2024 boots cleanly on first start. */
static int inject_offline_nvme(wchar_t drive, wchar_t stick_drive, const wchar_t *nvmsi_src, const wchar_t *m2flt_src, FILE *logf)
{
    wchar_t hive[MAX_PATH], dst_nv[MAX_PATH], dst_m2[MAX_PATH];
    swprintf(hive, MAX_PATH, L"%lc:\\Windows\\System32\\config\\SYSTEM", drive);
    swprintf(dst_nv, MAX_PATH, L"%lc:\\Windows\\System32\\drivers\\ps5nvmsi.sys", drive);
    swprintf(dst_m2, MAX_PATH, L"%lc:\\Windows\\System32\\drivers\\ps5m2flt.sys", drive);

    /* v1.11 (USB-NVMe Windows 0x7B): the bus of the target disk decides the SCSIAdapter class filter (4b) and USB boot-critical flags (3c) */
    wchar_t vol[16]; STORAGE_BUS_TYPE bus = BusTypeUnknown; BOOLEAN rem = FALSE;
    swprintf(vol, 16, L"\\\\.\\%lc:", drive); disk_len(vol, &bus, &rem);
    if (bus == BusTypeUnknown) {
        long dn = disk_number(vol);
        if (dn >= 0) {
            wchar_t dpath[64]; swprintf(dpath, 64, L"\\\\.\\PhysicalDrive%ld", dn);
            disk_len(dpath, &bus, &rem);
        }
    }
    /* A filter service without its .sys makes every disk behind it fail (0x7B), so both files must be there. */
    int have_m2 = GetFileAttributesW(nvmsi_src) != INVALID_FILE_ATTRIBUTES &&
                  GetFileAttributesW(m2flt_src) != INVALID_FILE_ATTRIBUTES;
    unsigned int plan = psw_offline_plan(have_m2, bus == BusTypeNvme);
    if (logf) { fwprintf(logf, L"nvmewatch: %lc:\\ target bus %d, M.2 drivers %ls -> plan %u\n", drive, (int)bus, have_m2 ? L"present" : L"MISSING", plan); fflush(logf); }
    if (!plan) return 1;

    enable_reg_privs();
    LONG rc = ERROR_SHARING_VIOLATION;
    int attempt = 0;
    for (attempt = 0; attempt < 60; attempt++) {
        RegUnLoadKeyW(HKEY_LOCAL_MACHINE, L"PSW_OFFLINE_SYS");
        rc = RegLoadKeyW(HKEY_LOCAL_MACHINE, L"PSW_OFFLINE_SYS", hive);
        if (rc == ERROR_SUCCESS) break;
        if (attempt + 1 < 60) Sleep(100);
    }
    if (rc != ERROR_SUCCESS) {
        if (logf) { fwprintf(logf, L"nvmewatch: RegLoadKey %ls failed (%ld) after %d attempts - will retry\n", hive, rc, attempt + 1); fflush(logf); }
        return 0; /* retry later (hive may be locked by Setup) */
    }
    if (attempt > 0 && logf) {
        fwprintf(logf, L"nvmewatch: RegLoadKey %ls succeeded on attempt %d\n", hive, attempt + 1);
        fflush(logf);
    }

    BOOL c1 = TRUE, c2 = TRUE;
    if (plan & PSW_OFFLINE_M2_FILTERS) {
        c1 = CopyFileW(nvmsi_src, dst_nv, FALSE);
        c2 = CopyFileW(m2flt_src, dst_m2, FALSE);
    }
    if (logf && (plan & PSW_OFFLINE_M2_FILTERS)) { fwprintf(logf, L"nvmewatch: %lc:\\ copy ps5nvmsi=%d ps5m2flt=%d\n", drive, (int)c1, (int)c2); fflush(logf); }

    int patched_ok = 0;
    HKEY root = NULL;
    if (RegOpenKeyExW(HKEY_LOCAL_MACHINE, L"PSW_OFFLINE_SYS", 0, KEY_ALL_ACCESS, &root) == ERROR_SUCCESS) {
        DWORD csnum = 1, cb = sizeof csnum;
        HKEY sel = NULL;
        if (RegOpenKeyExW(root, L"Select", 0, KEY_READ, &sel) == ERROR_SUCCESS) {
            RegQueryValueExW(sel, L"Default", NULL, NULL, (BYTE *)&csnum, &cb);
            RegCloseKey(sel);
        }
        wchar_t cs[64]; swprintf(cs, 64, L"ControlSet%03lu", (unsigned long)(csnum ? csnum : 1));
        wchar_t sub[512]; HKEY hk = NULL, pk = NULL;
        int nv_key_ok = 0, m2_key_ok = 0, usb_ok = 0;

        /* 1. Services\ps5nvmsi (boot-start, BootFlags=0x14 for winload USB/Stage-2 boot) */
        swprintf(sub, 512, L"%ls\\Services\\ps5nvmsi", cs);
        if ((plan & PSW_OFFLINE_M2_FILTERS) && RegCreateKeyExW(root, sub, 0, NULL, 0, KEY_ALL_ACCESS, NULL, &hk, NULL) == ERROR_SUCCESS) {
            reg_set_dw(hk, L"Type", 1); reg_set_dw(hk, L"Start", 0); reg_set_dw(hk, L"ErrorControl", 1);
            reg_set_dw(hk, L"BootFlags", 0x14U);
            reg_set_str(hk, L"Group", REG_SZ, L"System Bus Extender");
            reg_set_str(hk, L"ImagePath", REG_EXPAND_SZ, L"System32\\drivers\\ps5nvmsi.sys");
            reg_set_str(hk, L"DisplayName", REG_SZ, L"PS5 NVMe MSI proxy filter (ps5nvmsi)");
            if (RegCreateKeyExW(hk, L"Parameters", 0, NULL, 0, KEY_ALL_ACCESS, NULL, &pk, NULL) == ERROR_SUCCESS) {
                reg_set_str(pk, L"InstalledBy", REG_SZ, L"pswsvc-offline");
                reg_set_dw(pk, L"MsiAddrTemplate", 0xFEE0000CU);
                reg_set_dw(pk, L"MsiDataTemplate", 0x4900U);
                reg_set_dw(pk, L"MsiDestKind", 2U);
                reg_set_dw(pk, L"OrigLowerFiltersPresent", 0U);
                RegCloseKey(pk);
            }
            RegDeleteKeyW(hk, L"StartOverride");
            RegCloseKey(hk);
            nv_key_ok = 1;
        }

        /* 2. Services\ps5m2flt (boot-start) */
        swprintf(sub, 512, L"%ls\\Services\\ps5m2flt", cs);
        if ((plan & PSW_OFFLINE_M2_FILTERS) && RegCreateKeyExW(root, sub, 0, NULL, 0, KEY_ALL_ACCESS, NULL, &hk, NULL) == ERROR_SUCCESS) {
            reg_set_dw(hk, L"Type", 1); reg_set_dw(hk, L"Start", 0); reg_set_dw(hk, L"ErrorControl", 1);
            reg_set_str(hk, L"Group", REG_SZ, L"System Bus Extender");
            reg_set_str(hk, L"ImagePath", REG_EXPAND_SZ, L"System32\\drivers\\ps5m2flt.sys");
            reg_set_str(hk, L"DisplayName", REG_SZ, L"PS5 M.2 Nested GPT Overlay Filter");
            RegDeleteKeyW(hk, L"StartOverride");
            RegCloseKey(hk);
            m2_key_ok = 1;
        }

        /* 3. Services\stornvme (ensure boot-start and remove StartOverride) */
        swprintf(sub, 512, L"%ls\\Services\\stornvme", cs);
        if (RegOpenKeyExW(root, sub, 0, KEY_ALL_ACCESS, &hk) == ERROR_SUCCESS) {
            reg_set_dw(hk, L"Start", 0);
            RegDeleteKeyW(hk, L"StartOverride");
            RegCloseKey(hk);
        }

        /* 3b. v1.4-PRE1.4: restore Bulk-Only Transport (pswbot.sys = USBSTOR.SYS copy) as the safe generic
         * target default with EnableIdlePowerManagement=0 and DisableSelectiveSuspend=1. Native UASP
         * (uaspstor.sys) is now an explicit opt-in via SOFTWARE\PSWloader\UsbNativeUasp = 1. */
        {
            wchar_t us[MAX_PATH], pb[MAX_PATH];
            swprintf(us, MAX_PATH, L"%lc:\\Windows\\System32\\drivers\\USBSTOR.SYS", drive);
            swprintf(pb, MAX_PATH, L"%lc:\\Windows\\System32\\drivers\\pswbot.sys", drive);
            BOOL cb = CopyFileW(us, pb, FALSE);
            swprintf(sub, 512, L"%ls\\Services\\UASPStor", cs);
            if (cb && RegOpenKeyExW(root, sub, 0, KEY_ALL_ACCESS, &hk) == ERROR_SUCCESS) {
                reg_set_str(hk, L"ImagePath", REG_EXPAND_SZ, L"\\SystemRoot\\System32\\drivers\\pswbot.sys");
                RegDeleteKeyW(hk, L"StartOverride");
                RegCloseKey(hk);
            }
            swprintf(sub, 512, L"%ls\\Services\\UASPStor\\Parameters", cs);
            if (RegCreateKeyExW(root, sub, 0, NULL, 0, KEY_ALL_ACCESS, NULL, &hk, NULL) == ERROR_SUCCESS) {
                reg_set_dw(hk, L"EnableIdlePowerManagement", 0U);
                RegCloseKey(hk);
            }
            swprintf(sub, 512, L"%ls\\Services\\USB", cs);
            if (RegCreateKeyExW(root, sub, 0, NULL, 0, KEY_ALL_ACCESS, NULL, &hk, NULL) == ERROR_SUCCESS) {
                reg_set_dw(hk, L"DisableSelectiveSuspend", 1U);
                RegCloseKey(hk);
            }
            if (logf) { fwprintf(logf, L"nvmewatch: %lc:\\ safe USB BOT (pswbot.sys) set (EnableIdlePowerManagement=0, DisableSelectiveSuspend=1, copy %d)\n", drive, (int)cb); fflush(logf); }
        }

        /* 3c. v2.5 (PSWloader v1.3.4, 79% first-reboot 0x7B fix): because pswdisk.sys spoofs USB target drives as SATA
         * during WinPE Setup, Windows Setup leaves Control\BootDriverFlags=0 and the USB storage stack at Start=3
         * (Demand). For any non-NVMe target (USB SSD/HDD), promote USBXHCI/UCX01000/USBHUB3/USBSTOR/UASPStor to boot-start. */
        if (plan & PSW_OFFLINE_USB_BOOT) {
            swprintf(sub, 512, L"%ls\\Control", cs);
            if (RegOpenKeyExW(root, sub, 0, KEY_ALL_ACCESS, &hk) == ERROR_SUCCESS) {
                reg_set_dw(hk, L"BootDriverFlags", 0x14U);
                RegCloseKey(hk);
            }
            static const wchar_t * const usb_svcs[] = { L"USBXHCI", L"UCX01000", L"USBHUB3", L"USBSTOR", L"UASPStor" };
            for (int u = 0; u < 5; u++) {
                swprintf(sub, 512, L"%ls\\Services\\%ls", cs, usb_svcs[u]);
                if (RegOpenKeyExW(root, sub, 0, KEY_ALL_ACCESS, &hk) == ERROR_SUCCESS) {
                    reg_set_dw(hk, L"Start", 0U);
                    reg_set_dw(hk, L"BootFlags", 0x14U);
                    RegDeleteKeyW(hk, L"StartOverride");
                    RegCloseKey(hk);
                    usb_ok++;
                }
            }
            if (logf) { fwprintf(logf, L"nvmewatch: %lc:\\ USB boot-critical flags set (bus=%d, BootDriverFlags=0x14, %d/5 USB services boot-start)\n", drive, (int)bus, usb_ok); fflush(logf); }
        }

        /* 4. DiskDrive class UpperFilters = ps5m2flt before PartMgr */
        swprintf(sub, 512, L"%ls\\Control\\Class\\{4d36e967-e325-11ce-bfc1-08002be10318}", cs);
        if ((plan & PSW_OFFLINE_M2_FILTERS) && RegOpenKeyExW(root, sub, 0, KEY_ALL_ACCESS, &hk) == ERROR_SUCCESS) {
            reg_prepend_multisz(hk, L"UpperFilters", L"ps5m2flt");
            RegCloseKey(hk);
        }

        /* 4b. SCSIAdapter class LowerFilters = ps5nvmsi (works on first boot of a fresh install regardless of ParentIdPrefix!)
         * v1.11: ONLY when the target is the internal M.2 (NVMe bus; unknown = as before). On a USB target the class filter sat
         * under UASPStor of the boot disk too: once Windows demoted ps5nvmsi (StartOverride 0=3) the filter did not
         * load, UASPStor failed and the USB Windows died with 0x7B (P2 C0000034). The INF attaches ps5nvmsi per device. */
        swprintf(sub, 512, L"%ls\\Control\\Class\\{4d36e97b-e325-11ce-bfc1-08002be10318}", cs);
        if (logf) { fwprintf(logf, L"nvmewatch: %lc:\\ target bus %d -> SCSIAdapter class filter %ls\n", drive, (int)bus,
                             ((plan & PSW_OFFLINE_M2_FILTERS) && (bus == BusTypeNvme || bus == BusTypeUnknown)) ? L"set" : L"NOT set (not the internal M.2)"); fflush(logf); }
        if ((plan & PSW_OFFLINE_M2_FILTERS) && (bus == BusTypeNvme || bus == BusTypeUnknown) && RegCreateKeyExW(root, sub, 0, NULL, 0, KEY_ALL_ACCESS, NULL, &hk, NULL) == ERROR_SUCCESS) {
            reg_prepend_multisz(hk, L"LowerFilters", L"ps5nvmsi");
            RegCloseKey(hk);
        }

        /* 4b2. v1.4-PRE1.2: Attach ps5nvmsi temporarily to USB class LowerFilters on ALL PS5 consoles so 1022:13DE/13DD/13ED/13EE
         * are clamped to 1 MSI on CPU 0 ALREADY during Stage 2 ("Getting devices ready") before psw-specialize runs.
         * ps5nvmsi 0.9.7+ attaches ONLY to PS5 xHCI IDs as ClampOnly (no ARI/SFC); psw-specialize strips this class filter. */
        if (plan & PSW_OFFLINE_M2_FILTERS) {
            swprintf(sub, 512, L"%ls\\Control\\Class\\{36fc9e60-c465-11cf-8056-444553540000}", cs);
            if (RegCreateKeyExW(root, sub, 0, NULL, 0, KEY_ALL_ACCESS, NULL, &hk, NULL) == ERROR_SUCCESS) {
                reg_prepend_multisz(hk, L"LowerFilters", L"ps5nvmsi");
                RegCloseKey(hk);
                if (logf) { fwprintf(logf, L"nvmewatch: %lc:\\ PS5 xHCI -> USB class LowerFilters += ps5nvmsi (Stage 2 1-MSI CPU0 clamp)\n", drive); fflush(logf); }
            }
        }

        /* 4c. v2.4 (Windows 11 LTSC 2024 / Enterprise): ensure VBS + HVCI (Memory Integrity) are disabled in the
         * offline SYSTEM hive so CKS/test-signed ps5nvmsi.sys & ps5m2flt.sys can load on the very first boot. */
        swprintf(sub, 512, L"%ls\\Control\\DeviceGuard", cs);
        if (RegCreateKeyExW(root, sub, 0, NULL, 0, KEY_ALL_ACCESS, NULL, &hk, NULL) == ERROR_SUCCESS) {
            reg_set_dw(hk, L"EnableVirtualizationBasedSecurity", 0);
            RegCloseKey(hk);
        }
        swprintf(sub, 512, L"%ls\\Control\\DeviceGuard\\Scenarios\\HypervisorEnforcedCodeIntegrity", cs);
        if (RegCreateKeyExW(root, sub, 0, NULL, 0, KEY_ALL_ACCESS, NULL, &hk, NULL) == ERROR_SUCCESS) {
            reg_set_dw(hk, L"Enabled", 0);
            RegCloseKey(hk);
        }

        /* v2.3: no Enum\PCI\<NVMe instance> key any more. In a fresh install Enum is still empty, so a key created here
         * (only LowerFilters + MSI values, no Service/ClassGUID/ConfigFlags) carries the real instance id of the boot
         * NVMe; PnP then takes it as an already configured device without a driver and the first boot waits forever on
         * the spinner. The SCSIAdapter class filter (4b) attaches ps5nvmsi and ps5nvmsi >= 0.8.6 sets the MSI limit itself. */
        if (logf) { fwprintf(logf, L"nvmewatch: %lc:\\ offline SYSTEM (%ls) patched ok (nv=%d m2=%d)\n", drive, cs, nv_key_ok, m2_key_ok); fflush(logf); }
        RegFlushKey(root);
        RegCloseKey(root);
        patched_ok = (plan & PSW_OFFLINE_M2_FILTERS) ? (nv_key_ok && m2_key_ok) : (usb_ok > 0);
    }

    LONG urc = RegUnLoadKeyW(HKEY_LOCAL_MACHINE, L"PSW_OFFLINE_SYS");
    if (logf) { fwprintf(logf, L"nvmewatch: RegUnLoadKey=%ld patched_ok=%d\n", urc, patched_ok); fflush(logf); }
    if (stick_drive) mirror_to_rundir(stick_drive, L"X:\\psw-nvmewatch.log", L"psw-nvmewatch.log");
    if (!(c1 && c2 && patched_ok && urc == ERROR_SUCCESS)) {
        if (plan & PSW_OFFLINE_M2_FILTERS) DeleteFileW(dst_nv);
        if (logf) { fwprintf(logf, L"nvmewatch: %lc:\\ incomplete injection - will retry\n", drive); fflush(logf); }
        return 0;
    }

    /* 4d. v2.4 / v2.5 / v1.4: stage signed PS5-CKS-2026 policy (.cip) into target CodeIntegrity\CiPolicies\Active
     * AFTER PSW_OFFLINE_SYS is unloaded so SYSTEM and SOFTWARE hives are never locked simultaneously. */
    if (stick_drive) {
        wchar_t cks_src[MAX_PATH], ci_dir[MAX_PATH], cks_dst[MAX_PATH];
        swprintf(cks_src, MAX_PATH, L"%lc:\\PSW\\cks\\{C8424424-16CB-4E5F-A0D9-4B7DDF387BFE}.cip", stick_drive);
        swprintf(cks_dst, MAX_PATH, L"%lc:\\Windows\\System32\\CodeIntegrity\\CiPolicies\\Active\\{C8424424-16CB-4E5F-A0D9-4B7DDF387BFE}.cip", drive);
        if (GetFileAttributesW(cks_src) != INVALID_FILE_ATTRIBUTES) {
            int elig = offline_cks_eligible(drive, logf);
            if (elig == 1) {
                swprintf(ci_dir, MAX_PATH, L"%lc:\\Windows\\System32\\CodeIntegrity", drive);
                CreateDirectoryW(ci_dir, NULL);
                swprintf(ci_dir, MAX_PATH, L"%lc:\\Windows\\System32\\CodeIntegrity\\CiPolicies", drive);
                CreateDirectoryW(ci_dir, NULL);
                swprintf(ci_dir, MAX_PATH, L"%lc:\\Windows\\System32\\CodeIntegrity\\CiPolicies\\Active", drive);
                CreateDirectoryW(ci_dir, NULL);
                BOOL cc = CopyFileW(cks_src, cks_dst, FALSE);
                if (logf) { fwprintf(logf, L"nvmewatch: %lc:\\ CKS policy staged=%d\n", drive, (int)cc); fflush(logf); }
            } else {
                if (elig == 0 && GetFileAttributesW(cks_dst) != INVALID_FILE_ATTRIBUTES) DeleteFileW(cks_dst);
                if (logf) { fwprintf(logf, L"nvmewatch: %lc:\\ CKS policy NOT staged (elig=%d)\n", drive, elig); fflush(logf); }
            }
        }
    }

    /* v1.4-beta-r3: synchronously deploy CKS to the target ESP once hives are unloaded so pswcks/nvmewatch
     * never race on the SOFTWARE hive lock right before the 79% Phase-1 reboot. */
    if (stick_drive && GetFileAttributesW(L"X:\\PSW\\pswcks.exe") != INVALID_FILE_ATTRIBUTES) {
        long td = volume_disk(drive);
        wchar_t espVol[MAX_PATH] = L"";
        if (td >= 0 && find_esp_on_disk(td, espVol, MAX_PATH)) {
            wchar_t cmdLine[MAX_PATH * 4];
            swprintf(cmdLine, MAX_PATH * 4, L"\"X:\\PSW\\pswcks.exe\" --deploy %lc: %lc:\\ \"%ls\"",
                     towupper(stick_drive), towupper(drive), espVol);
            STARTUPINFOW si; ZeroMemory(&si, sizeof si); si.cb = sizeof si;
            PROCESS_INFORMATION pi; ZeroMemory(&pi, sizeof pi);
            if (CreateProcessW(L"X:\\PSW\\pswcks.exe", cmdLine, NULL, NULL, FALSE,
                               CREATE_NO_WINDOW, NULL, L"X:\\PSW", &si, &pi)) {
                DWORD ec = (DWORD)-1;
                WaitForSingleObject(pi.hProcess, 15000);
                GetExitCodeProcess(pi.hProcess, &ec);
                CloseHandle(pi.hThread);
                CloseHandle(pi.hProcess);
                if (logf) { fwprintf(logf, L"nvmewatch: %lc:\\ synchronous pswcks --deploy -> exit %lu (esp=%ls)\n", drive, (unsigned long)ec, espVol); fflush(logf); }
            }
        }
    }

    /* v1.3.4: persist WinPE language choice + hardware/drive/install telemetry onto target Windows volume */
    {
        wchar_t pdDir[MAX_PATH], instDir[MAX_PATH];
        swprintf(pdDir, MAX_PATH, L"%lc:\\ProgramData", drive); CreateDirectoryW(pdDir, NULL);
        swprintf(pdDir, MAX_PATH, L"%lc:\\ProgramData\\PSWloader", drive); CreateDirectoryW(pdDir, NULL);
        swprintf(instDir, MAX_PATH, L"%lc:\\ProgramData\\PSWloader\\install", drive); CreateDirectoryW(instDir, NULL);
        wchar_t langDst[MAX_PATH], langStk[MAX_PATH], diagDst[MAX_PATH], diagStk[MAX_PATH];
        swprintf(langDst, MAX_PATH, L"%ls\\language.txt", pdDir);
        if (GetFileAttributesW(L"X:\\PSW\\language.txt") != INVALID_FILE_ATTRIBUTES) {
            CopyFileW(L"X:\\PSW\\language.txt", langDst, FALSE);
        } else if (stick_drive) {
            swprintf(langStk, MAX_PATH, L"%lc:\\PSW\\winpe-language.txt", stick_drive);
            if (GetFileAttributesW(langStk) != INVALID_FILE_ATTRIBUTES) CopyFileW(langStk, langDst, FALSE);
        }
        swprintf(diagDst, MAX_PATH, L"%ls\\diagnostics.txt", pdDir);
        if (GetFileAttributesW(L"X:\\PSW\\diagnostics.txt") != INVALID_FILE_ATTRIBUTES) {
            CopyFileW(L"X:\\PSW\\diagnostics.txt", diagDst, FALSE);
        } else if (stick_drive) {
            swprintf(diagStk, MAX_PATH, L"%lc:\\PSW\\winpe-diagnostics.txt", stick_drive);
            if (GetFileAttributesW(diagStk) != INVALID_FILE_ATTRIBUTES) CopyFileW(diagStk, diagDst, FALSE);
        }
        {
            wchar_t smoothDst[MAX_PATH], smoothStk[MAX_PATH];
            swprintf(smoothDst, MAX_PATH, L"%ls\\smooth.txt", pdDir);
            if (GetFileAttributesW(L"X:\\PSW\\smooth.txt") != INVALID_FILE_ATTRIBUTES) {
                CopyFileW(L"X:\\PSW\\smooth.txt", smoothDst, FALSE);
            } else if (stick_drive) {
                swprintf(smoothStk, MAX_PATH, L"%lc:\\PSW\\winpe-smooth.txt", stick_drive);
                if (GetFileAttributesW(smoothStk) != INVALID_FILE_ATTRIBUTES) CopyFileW(smoothStk, smoothDst, FALSE);
            }
        }
        static const wchar_t * const tfiles[][2] = {
            { L"X:\\PSW\\winpe-telemetry.json", L"winpe-telemetry.json" },
            { L"X:\\PSW\\drives.json",          L"winpe-drives.json" },
            { L"X:\\PSW\\sysinfo.json",         L"winpe-sysinfo.json" },
            { L"X:\\PSW\\install-timeline.csv", L"install-timeline.csv" },
            { L"X:\\PSW\\install-monitor.log",  L"install-monitor.log" },
            { L"X:\\psw-drivers.log",           L"psw-drivers.log" },
            { L"X:\\psw-nvmewatch.log",         L"psw-nvmewatch.log" }
        };
        for (int tf = 0; tf < 7; tf++) {
            if (GetFileAttributesW(tfiles[tf][0]) != INVALID_FILE_ATTRIBUTES) {
                wchar_t dstf[MAX_PATH];
                swprintf(dstf, MAX_PATH, L"%ls\\%ls", instDir, tfiles[tf][1]);
                CopyFileW(tfiles[tf][0], dstf, FALSE);
            }
        }
        if (logf) { fwprintf(logf, L"nvmewatch: %lc:\\ persisted language + WinPE telemetry to ProgramData\\PSWloader\\install\n", drive); fflush(logf); }
    }
    return (c1 && c2 && patched_ok && urc == ERROR_SUCCESS) ? 1 : 0;
}

/* v1.4-PRE1.2: offline emergency USB BOT / Native UASP toggle for WinPE Tools (`pswsvc usbbot <toggle|on|off|status> [drive]`).
 * Scans C:..Z: (excluding X: and the PSWloader USB stick) for \Windows\System32\config\SYSTEM + USBSTOR.SYS. */
int usbbot_offline(const wchar_t *mode, wchar_t opt_drive)
{
    int is_status = (mode && !_wcsicmp(mode, L"status"));
    int force_on  = (mode && !_wcsicmp(mode, L"on"));
    int force_off = (mode && !_wcsicmp(mode, L"off"));
    if (!mode || (!is_status && !force_on && !force_off && _wcsicmp(mode, L"toggle"))) {
        printf("ERR:Usage: pswsvc usbbot <toggle|on|off|status> [drive]\n");
        fflush(stdout);
        return 87;
    }

    wchar_t target = 0;
    DWORD mask = GetLogicalDrives();
    for (wchar_t d = L'C'; d <= L'Z'; d++) {
        if (opt_drive && towupper(opt_drive) != d) continue;
        if (d == L'X' || !(mask & (1u << (d - L'A')))) continue;
        wchar_t rt[4] = { d, L':', L'\\', 0 };
        UINT dt = GetDriveTypeW(rt);
        if (dt != DRIVE_FIXED && dt != DRIVE_REMOVABLE) continue;
        wchar_t pWim[MAX_PATH], pDrv[MAX_PATH], pSys[MAX_PATH], pUsb[MAX_PATH];
        swprintf(pWim, MAX_PATH, L"%lc:\\sources\\boot.wim", d);
        swprintf(pDrv, MAX_PATH, L"%lc:\\PSW\\psw-drivers.cmd", d);
        swprintf(pSys, MAX_PATH, L"%lc:\\Windows\\System32\\config\\SYSTEM", d);
        swprintf(pUsb, MAX_PATH, L"%lc:\\Windows\\System32\\drivers\\USBSTOR.SYS", d);
        if (GetFileAttributesW(pWim) != INVALID_FILE_ATTRIBUTES) continue;
        if (GetFileAttributesW(pDrv) != INVALID_FILE_ATTRIBUTES) continue;
        if (GetFileAttributesW(pSys) != INVALID_FILE_ATTRIBUTES &&
            GetFileAttributesW(pUsb) != INVALID_FILE_ATTRIBUTES) {
            target = d;
            break;
        }
    }
    if (!target) {
        if (is_status) printf("NONE\n");
        else printf("ERR:No offline Windows installation found\n");
        fflush(stdout);
        return is_status ? 0 : 1;
    }

    enable_reg_privs();
    RegUnLoadKeyW(HKEY_LOCAL_MACHINE, L"PSW_OFFLINE_SYS");
    RegUnLoadKeyW(HKEY_LOCAL_MACHINE, L"PSW_OFFLINE_SW");

    wchar_t sysHive[MAX_PATH], swHive[MAX_PATH];
    swprintf(sysHive, MAX_PATH, L"%lc:\\Windows\\System32\\config\\SYSTEM", target);
    swprintf(swHive,  MAX_PATH, L"%lc:\\Windows\\System32\\config\\SOFTWARE", target);
    LONG rcSys = RegLoadKeyW(HKEY_LOCAL_MACHINE, L"PSW_OFFLINE_SYS", sysHive);
    if (rcSys != ERROR_SUCCESS) {
        printf("ERR:Could not load %c:\\\\ SYSTEM hive (%ld)\n", (char)target, rcSys);
        fflush(stdout);
        return 1;
    }
    LONG rcSw = RegLoadKeyW(HKEY_LOCAL_MACHINE, L"PSW_OFFLINE_SW", swHive);
    if (rcSw != ERROR_SUCCESS) {
        RegUnLoadKeyW(HKEY_LOCAL_MACHINE, L"PSW_OFFLINE_SYS");
        printf("ERR:Could not load %c:\\\\ SOFTWARE hive (%ld)\n", (char)target, rcSw);
        fflush(stdout);
        return 1;
    }

    int exit_rc = 1;
    int currently_bot = 0;
    int want_bot = 0;
    HKEY sysRoot = NULL, swRoot = NULL;
    if (RegOpenKeyExW(HKEY_LOCAL_MACHINE, L"PSW_OFFLINE_SYS", 0, KEY_ALL_ACCESS, &sysRoot) == ERROR_SUCCESS &&
        RegOpenKeyExW(HKEY_LOCAL_MACHINE, L"PSW_OFFLINE_SW",  0, KEY_ALL_ACCESS, &swRoot)  == ERROR_SUCCESS) {
        DWORD csnum = 1, cb = sizeof csnum;
        HKEY sel = NULL;
        if (RegOpenKeyExW(sysRoot, L"Select", 0, KEY_READ, &sel) == ERROR_SUCCESS) {
            RegQueryValueExW(sel, L"Default", NULL, NULL, (BYTE *)&csnum, &cb);
            RegCloseKey(sel);
        }
        wchar_t cs[64], sub[512];
        swprintf(cs, 64, L"ControlSet%03lu", (unsigned long)(csnum ? csnum : 1));

        /* Read current UASPStor ImagePath and SOFTWARE\PSWloader\UsbForceBot */
        HKEY hk = NULL;
        wchar_t uip[512] = L"";
        swprintf(sub, 512, L"%ls\\Services\\UASPStor", cs);
        if (RegOpenKeyExW(sysRoot, sub, 0, KEY_ALL_ACCESS, &hk) == ERROR_SUCCESS) {
            DWORD tp = 0, ucb = sizeof uip - sizeof(wchar_t);
            RegQueryValueExW(hk, L"ImagePath", NULL, &tp, (BYTE *)uip, &ucb);
            RegCloseKey(hk);
        }
        _wcslwr(uip);
        if (wcsstr(uip, L"pswbot.sys")) currently_bot = 1;

        DWORD fb = 0, nu = 0;
        if (RegOpenKeyExW(swRoot, L"PSWloader", 0, KEY_ALL_ACCESS, &hk) == ERROR_SUCCESS) {
            DWORD tp = 0, fcb = sizeof fb;
            if (RegQueryValueExW(hk, L"UsbForceBot", NULL, &tp, (BYTE *)&fb, &fcb) == ERROR_SUCCESS &&
                tp == REG_DWORD && fb == 1) {
                currently_bot = 1;
            }
            tp = 0; fcb = sizeof nu;
            if (RegQueryValueExW(hk, L"UsbNativeUasp", NULL, &tp, (BYTE *)&nu, &fcb) == ERROR_SUCCESS &&
                tp == REG_DWORD && nu == 1) {
                /* Native UASP explicitly opted in */
            } else {
                nu = 0;
            }
            RegCloseKey(hk);
        }
        /* v1.4-PRE1.4: safe BOT is active unless ImagePath is uaspstor.sys AND UsbNativeUasp=1 */
        if (nu == 0) currently_bot = 1;

        if (is_status) {
            printf("%s:%c:\n", currently_bot ? "BOT" : "UASP", (char)target);
            fflush(stdout);
            exit_rc = 0;
        } else {
            want_bot = force_on ? 1 : (force_off ? 0 : !currently_bot);
            if (want_bot) {
                wchar_t us[MAX_PATH], pb[MAX_PATH];
                swprintf(us, MAX_PATH, L"%lc:\\Windows\\System32\\drivers\\USBSTOR.SYS", target);
                swprintf(pb, MAX_PATH, L"%lc:\\Windows\\System32\\drivers\\pswbot.sys", target);
                if (GetFileAttributesW(pb) == INVALID_FILE_ATTRIBUTES) CopyFileW(us, pb, FALSE);
                swprintf(sub, 512, L"%ls\\Services\\UASPStor", cs);
                if (RegOpenKeyExW(sysRoot, sub, 0, KEY_ALL_ACCESS, &hk) == ERROR_SUCCESS) {
                    reg_set_str(hk, L"ImagePath", REG_EXPAND_SZ, L"\\SystemRoot\\System32\\drivers\\pswbot.sys");
                    RegDeleteKeyW(hk, L"StartOverride");
                    RegCloseKey(hk);
                }
                if (RegCreateKeyExW(swRoot, L"PSWloader", 0, NULL, 0, KEY_ALL_ACCESS, NULL, &hk, NULL) == ERROR_SUCCESS) {
                    reg_set_dw(hk, L"UsbForceBot", 1U);
                    reg_set_dw(hk, L"UsbNativeUasp", 0U);
                    RegCloseKey(hk);
                }
            } else {
                swprintf(sub, 512, L"%ls\\Services\\UASPStor", cs);
                if (RegOpenKeyExW(sysRoot, sub, 0, KEY_ALL_ACCESS, &hk) == ERROR_SUCCESS) {
                    reg_set_str(hk, L"ImagePath", REG_EXPAND_SZ, L"\\SystemRoot\\System32\\drivers\\uaspstor.sys");
                    RegDeleteKeyW(hk, L"StartOverride");
                    RegCloseKey(hk);
                }
                if (RegCreateKeyExW(swRoot, L"PSWloader", 0, NULL, 0, KEY_ALL_ACCESS, NULL, &hk, NULL) == ERROR_SUCCESS) {
                    reg_set_dw(hk, L"UsbForceBot", 0U);
                    reg_set_dw(hk, L"UsbNativeUasp", 1U);
                    RegDeleteValueW(hk, L"UsbUaspFallback");
                    RegCloseKey(hk);
                }
                swprintf(sub, 512, L"%ls\\Services\\USB", cs);
                if (RegCreateKeyExW(sysRoot, sub, 0, NULL, 0, KEY_ALL_ACCESS, NULL, &hk, NULL) == ERROR_SUCCESS) {
                    reg_set_dw(hk, L"DisableSelectiveSuspend", 1U);
                    RegCloseKey(hk);
                }
                swprintf(sub, 512, L"%ls\\Services\\UASPStor\\Parameters", cs);
                if (RegCreateKeyExW(sysRoot, sub, 0, NULL, 0, KEY_ALL_ACCESS, NULL, &hk, NULL) == ERROR_SUCCESS) {
                    reg_set_dw(hk, L"EnableIdlePowerManagement", 0U);
                    RegCloseKey(hk);
                }
            }

            /* Strip ps5nvmsi from USB class LowerFilters ONLY if Enum\PCI already contains a PS5 xHCI devnode */
            int has_xhci_enum = 0;
            swprintf(sub, 512, L"%ls\\Enum\\PCI", cs);
            if (RegOpenKeyExW(sysRoot, sub, 0, KEY_READ, &hk) == ERROR_SUCCESS) {
                wchar_t ename[256]; DWORD idx = 0;
                for (;;) {
                    DWORD elen = 256;
                    ZeroMemory(ename, sizeof ename);
                    if (RegEnumKeyExW(hk, idx++, ename, &elen, NULL, NULL, NULL, NULL) != ERROR_SUCCESS) break;
                    _wcsupr(ename);
                    if (wcsstr(ename, L"VEN_1022&DEV_13") &&
                        (wcsstr(ename, L"DEV_13ED") || wcsstr(ename, L"DEV_13EE") ||
                         wcsstr(ename, L"DEV_13DD") || wcsstr(ename, L"DEV_13DE"))) {
                        has_xhci_enum = 1;
                        break;
                    }
                }
                RegCloseKey(hk);
            }
            if (has_xhci_enum) {
                swprintf(sub, 512, L"%ls\\Control\\Class\\{36fc9e60-c465-11cf-8056-444553540000}", cs);
                if (RegOpenKeyExW(sysRoot, sub, 0, KEY_ALL_ACCESS, &hk) == ERROR_SUCCESS) {
                    reg_remove_multisz(hk, L"LowerFilters", L"ps5nvmsi");
                    RegCloseKey(hk);
                }
            }

            RegFlushKey(sysRoot);
            RegFlushKey(swRoot);
            exit_rc = 0;
        }
    }
    if (sysRoot) RegCloseKey(sysRoot);
    if (swRoot)  RegCloseKey(swRoot);
    RegUnLoadKeyW(HKEY_LOCAL_MACHINE, L"PSW_OFFLINE_SYS");
    RegUnLoadKeyW(HKEY_LOCAL_MACHINE, L"PSW_OFFLINE_SW");
    if (!is_status) {
        if (exit_rc == 0) {
            flush_volume_letter(target);
            printf("OK:%s:%c:\n", want_bot ? "BOT" : "UASP", (char)target);
        } else {
            printf("ERR:Failed to update %c:\\\\ registry hives\n", (char)target);
        }
        fflush(stdout);
    }
    return exit_rc;
}

void get_pswlogs_rundir(wchar_t stick, wchar_t *out, size_t cap)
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
    if (!out[0] && stick >= L'C' && stick <= L'Z' && stick != L'X') {
        wchar_t base[MAX_PATH];
        swprintf(base, MAX_PATH, L"%lc:\\PSWLOGS", towupper(stick));
        CreateDirectoryW(base, NULL);
        lstrcpynW(out, base, (int)cap);
    } else if (out[0]) {
        CreateDirectoryW(out, NULL);
    }
}

void mirror_to_rundir(wchar_t stick, const wchar_t *src, const wchar_t *name)
{
    wchar_t rd[MAX_PATH];
    get_pswlogs_rundir(stick, rd, MAX_PATH);
    if (!rd[0] || !src || !name) return;
    wchar_t dst[MAX_PATH];
    swprintf(dst, MAX_PATH, L"%ls\\%ls", rd, name);
    CopyFileW(src, dst, FALSE);
}

/* v2.1 / v2.7: background watcher in WinPE - waits for Windows Setup to finish copying files to any drive and injects
 * ps5nvmsi + ps5m2flt into the offline SYSTEM hive before Setup reboots (prevents 0x7B INACCESSIBLE_BOOT_DEVICE).
 * v2.7: never permanently latches IMAGE_STATE_COMPLETE drives - if the user formats an existing Windows drive in Setup
 * and reinstalls onto the same drive letter, nvmewatch automatically re-arms and injects the fresh installation. */
static volatile LONG g_nvmewatch_stop = 0;
static PSW_NVMEWATCH_STATE g_nw_state;
static wchar_t g_nw_skip = 0;
static const wchar_t *g_nw_nvmsi = NULL;
static const wchar_t *g_nw_m2flt = NULL;
static FILE *g_nw_logf = NULL;
static wchar_t g_nw_stick_log[MAX_PATH] = L"";

static int nw_state_ini_completed(wchar_t drive)
{
    wchar_t statePath[MAX_PATH];
    swprintf(statePath, MAX_PATH, L"%lc:\\Windows\\Setup\\State\\State.ini", drive);
    HANDLE h = CreateFileW(statePath, GENERIC_READ,
                           FILE_SHARE_READ | FILE_SHARE_WRITE | FILE_SHARE_DELETE,
                           NULL, OPEN_EXISTING, FILE_ATTRIBUTE_NORMAL, NULL);
    if (h == INVALID_HANDLE_VALUE) return 0;
    BYTE buf[1024];
    DWORD rd = 0;
    BOOL ok = ReadFile(h, buf, sizeof(buf) - 2, &rd, NULL);
    CloseHandle(h);
    if (!ok || rd == 0) return 0;
    buf[rd] = 0;
    buf[rd + 1] = 0;
    if ((rd >= 2 && buf[0] == 0xFF && buf[1] == 0xFE) || (rd >= 4 && buf[1] == 0 && buf[3] == 0)) {
        const wchar_t *ws = (const wchar_t *)buf;
        if (rd >= 2 && buf[0] == 0xFF && buf[1] == 0xFE) ws++;
        wchar_t lower[512];
        size_t i = 0;
        for (; ws[i] && i < 511; i++)
            lower[i] = (ws[i] >= L'A' && ws[i] <= L'Z') ? (wchar_t)(ws[i] + (L'a' - L'A')) : ws[i];
        lower[i] = 0;
        return wcsstr(lower, L"image_state_complete") != NULL ? 1 : 0;
    }
    char lower[1024];
    DWORD i = 0;
    for (; i < rd && i < 1023; i++) {
        char c = (char)buf[i];
        lower[i] = (c >= 'A' && c <= 'Z') ? (char)(c + ('a' - 'A')) : c;
    }
    lower[i] = 0;
    return strstr(lower, "image_state_complete") != NULL ? 1 : 0;
}

static void nvmewatch_scan_once(int force_flush)
{
    if (!g_nw_nvmsi || !g_nw_m2flt) return;
    for (wchar_t d = L'C'; d <= L'Z'; d++) {
        if (d == L'X' || d == g_nw_skip) continue;
        int idx = (int)(d - L'A');
        DWORD bit = 1u << idx;
        wchar_t sys[MAX_PATH], spec[MAX_PATH];
        swprintf(sys, MAX_PATH, L"%lc:\\Windows\\System32\\config\\SYSTEM", d);
        swprintf(spec, MAX_PATH, L"%lc:\\Windows\\Setup\\Scripts\\psw-specialize.cmd", d);
        int has_both = (GetFileAttributesW(sys) != INVALID_FILE_ATTRIBUTES &&
                        GetFileAttributesW(spec) != INVALID_FILE_ATTRIBUTES);
        int completed = has_both ? nw_state_ini_completed(d) : 0;
        PSW_NW_ACTION act = psw_nvmewatch_decide(&g_nw_state, idx, has_both, completed, force_flush, GetTickCount());
        switch (act) {
        case PSW_NW_ACT_CLEARED:
            if (g_nw_logf) {
                fwprintf(g_nw_logf, L"nvmewatch: %lc:\\ volume cleared/formatted - re-arming watcher\n", d);
                fflush(g_nw_logf);
            }
            if (g_nw_stick_log[0]) CopyFileW(L"X:\\psw-nvmewatch.log", g_nw_stick_log, FALSE);
            break;
        case PSW_NW_ACT_SKIP_PREEXISTING_LOG:
            if (g_nw_logf) {
                fwprintf(g_nw_logf, L"nvmewatch: %lc:\\ already completed (State.ini=IMAGE_STATE_COMPLETE) - skipping unless reformatted\n", d);
                fflush(g_nw_logf);
            }
            if (g_nw_stick_log[0]) CopyFileW(L"X:\\psw-nvmewatch.log", g_nw_stick_log, FALSE);
            break;
        case PSW_NW_ACT_FRESH_AFTER_PREEXISTING_WAIT:
        case PSW_NW_ACT_FRESH_AFTER_PREEXISTING_INJECT:
            if (g_nw_logf) {
                fwprintf(g_nw_logf, L"nvmewatch: %lc:\\ fresh install detected on previously completed drive\n", d);
                fflush(g_nw_logf);
            }
            if (act == PSW_NW_ACT_FRESH_AFTER_PREEXISTING_WAIT) break;
            /* fallthrough */
        case PSW_NW_ACT_INJECT:
            if (inject_offline_nvme(d, g_nw_skip, g_nw_nvmsi, g_nw_m2flt, g_nw_logf) == 1) {
                g_nw_state.done_mask |= bit;
            }
            if (g_nw_logf) fflush(g_nw_logf);
            if (g_nw_stick_log[0]) CopyFileW(L"X:\\psw-nvmewatch.log", g_nw_stick_log, FALSE);
            break;
        default:
            break;
        }
    }
}

static LRESULT CALLBACK nvmewatch_wndproc(HWND hwnd, UINT msg, WPARAM wp, LPARAM lp)
{
    if (msg == WM_QUERYENDSESSION) {
        nvmewatch_scan_once(1);
        if (g_nw_logf) {
            fwprintf(g_nw_logf, L"nvmewatch: WM_QUERYENDSESSION flush complete (done_mask=0x%08lx)\n", (unsigned long)g_nw_state.done_mask);
            fflush(g_nw_logf);
        }
        if (g_nw_stick_log[0]) CopyFileW(L"X:\\psw-nvmewatch.log", g_nw_stick_log, FALSE);
        return TRUE;
    }
    if (msg == WM_ENDSESSION) {
        if (wp) {
            nvmewatch_scan_once(1);
            if (g_nw_logf) {
                fwprintf(g_nw_logf, L"nvmewatch: WM_ENDSESSION flush complete (done_mask=0x%08lx)\n", (unsigned long)g_nw_state.done_mask);
                fflush(g_nw_logf);
            }
            if (g_nw_stick_log[0]) CopyFileW(L"X:\\psw-nvmewatch.log", g_nw_stick_log, FALSE);
        }
        InterlockedExchange(&g_nvmewatch_stop, 1);
        return 0;
    }
    return DefWindowProcW(hwnd, msg, wp, lp);
}

int nvmewatch(const wchar_t *stick_drive, const wchar_t *nvmsi_src, const wchar_t *m2flt_src)
{
    g_nw_skip = (stick_drive && stick_drive[0]) ? towupper(stick_drive[0]) : 0;
    g_nw_nvmsi = nvmsi_src;
    g_nw_m2flt = m2flt_src;
    g_nw_stick_log[0] = 0;
    ZeroMemory(&g_nw_state, sizeof g_nw_state);
    InterlockedExchange(&g_nvmewatch_stop, 0);
    if (g_nw_skip) {
        wchar_t rd[MAX_PATH];
        get_pswlogs_rundir(g_nw_skip, rd, MAX_PATH);
        if (rd[0]) swprintf(g_nw_stick_log, MAX_PATH, L"%ls\\psw-nvmewatch.log", rd);
    }
    g_nw_logf = _wfopen(L"X:\\psw-nvmewatch.log", L"w");
    if (g_nw_logf) { fwprintf(g_nw_logf, L"nvmewatch v2.6.1 started (skip=%lc, poll=400ms, retry=60x100ms, settle=3s, reformat-safe, shutdown-flush)\n", g_nw_skip ? g_nw_skip : L'-'); fflush(g_nw_logf); }

    SetProcessShutdownParameters(0x3FF, SHUTDOWN_NORETRY);
    WNDCLASSW wc;
    ZeroMemory(&wc, sizeof(wc));
    wc.lpfnWndProc = nvmewatch_wndproc;
    wc.hInstance = GetModuleHandleW(NULL);
    wc.lpszClassName = L"PSW_NVMEWATCH_WND";
    RegisterClassW(&wc);
    HWND hWnd = CreateWindowExW(0, L"PSW_NVMEWATCH_WND", L"", 0, 0, 0, 0, 0, NULL, NULL, wc.hInstance, NULL);

    while (!InterlockedCompareExchange(&g_nvmewatch_stop, 0, 0)) {
        nvmewatch_scan_once(0);
        if (hWnd) {
            DWORD wr = MsgWaitForMultipleObjects(0, NULL, FALSE, 400, QS_ALLINPUT);
            if (wr == WAIT_OBJECT_0) {
                MSG m;
                while (PeekMessageW(&m, NULL, 0, 0, PM_REMOVE)) {
                    if (m.message == WM_QUIT) { InterlockedExchange(&g_nvmewatch_stop, 1); break; }
                    TranslateMessage(&m);
                    DispatchMessageW(&m);
                }
            }
        } else {
            Sleep(400);
        }
    }
    if (hWnd) DestroyWindow(hWnd);
    if (g_nw_logf) { fclose(g_nw_logf); g_nw_logf = NULL; }
    return 0;
}

