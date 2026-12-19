/* pswcks.c v1.3 - PSWloader v1.3 WinPE helper
 * v1.3 (#108): checks the installed Windows target on the same disk (or via --deploy <src> <W:> <S:>)
 *    before activating PS5-CKS-2026 on the target ESP. Microsoft Custom Kernel Signers (CKS) requires
 *    Windows 11 24H2/25H2 with the April 2026 non-security update (KB5083631, build 26100.8328 /
 *    26200.8328) or later (e.g. 26H2 26300+), and excludes Windows 11 Home (Core*).
 *    When an older pre-April-2026 ISO or Home edition is installed, deploying the active .cip onto
 *    the ESP makes UEFI enable Secure Boot ON with testsigning OFF while Windows reports
 *    CodeIntegrity-AllowConfigurablePolicy-CustomKernelSigners=0 -> 0xc0000428 on ps5m2flt.sys on
 *    every boot. Instead, pswcks stages the .cip in \PSWloader\cks-pending\ and writes
 *    \PSWloader\cks-deferred.txt so UEFI automatically boots in safe legacy compatibility mode
 *    (Secure Boot OFF + testsigning) without bricking boot until Windows is updated.
 * v1.1 (otherwise Windows Setup lists no PS5 disk): Windows PE has no Custom Kernel Signers licence (its
 *    ProductPolicy has no CodeIntegrity-AllowConfigurablePolicy-CustomKernelSigners), so Windows Setup runs with test
 *    signing like v1.2 and the stick must not carry the .cip on its ESP (the firmware would switch Secure Boot on for
 *    the stick). The source is PSW\cks\<policy>.cip now (old place still read). Only ESPs that Windows Setup creates or
 *    whose BCD it rewrites in this session get the policy - an existing Windows on another disk (v1.2 or older, test
 *    signing) is left alone, it would start with Secure Boot and without its drivers otherwise.
 * 1. Hides empty 0-byte removable USB disks (e.g. empty SD/MicroSD card reader LUNs)
 *    for the WinPE session via CM_Disable_DevNode so Windows Setup doesn't list 0 KB drives.
 *    Drives with media (> 0 bytes) or non-USB disks (NVMe/SATA) are never touched.
 * 2. Polls all volumes (including unmounted GPT EFI System Partitions on NVMe & USB)
 *    via Win32 FindFirstVolumeW/FindNextVolumeW (no drive letters, no mountvol, no VDS).
 *    The instant Windows Setup creates \EFI\Microsoft\Boot\bootmgfw.efi on a target ESP,
 *    writes the signed PS5-CKS-2026 .cip policy (or defers it to PSWloader\cks-pending\ for
 *    ineligible builds/editions), \PSWloader\version.txt ("v1.3"), and \PSWloader\installing.flag ("1")
 *    with FlushFileBuffers before Phase-1 reboot.
 */
#ifndef UNICODE
#define UNICODE
#define _UNICODE
#endif
#include <windows.h>
#include <initguid.h>
#include <winioctl.h>
#include <setupapi.h>
#include <cfgmgr32.h>
#include <winver.h>
#include <stdio.h>
#include <string.h>

#ifndef PSW_RELEASE_VER
#define PSW_RELEASE_VER "v1.3"
#endif

static const wchar_t kCipName[] = L"{C8424424-16CB-4E5F-A0D9-4B7DDF387BFE}.cip";

static void log_line(const wchar_t *logPath, const char *msg)
{
    if (!logPath || !logPath[0]) return;
    HANDLE h = CreateFileW(logPath, FILE_APPEND_DATA, FILE_SHARE_READ | FILE_SHARE_WRITE,
                           NULL, OPEN_ALWAYS, FILE_ATTRIBUTE_NORMAL, NULL);
    if (h == INVALID_HANDLE_VALUE) return;
    DWORD wr = 0;
    WriteFile(h, msg, (DWORD)lstrlenA(msg), &wr, NULL);
    FlushFileBuffers(h);
    CloseHandle(h);
}

static void enable_hive_privileges(void)
{
    HANDLE hTok = NULL;
    if (!OpenProcessToken(GetCurrentProcess(), TOKEN_ADJUST_PRIVILEGES | TOKEN_QUERY, &hTok)) return;
    const wchar_t *privs[2] = { SE_BACKUP_NAME, SE_RESTORE_NAME };
    for (int i = 0; i < 2; i++) {
        TOKEN_PRIVILEGES tp;
        ZeroMemory(&tp, sizeof(tp));
        if (LookupPrivilegeValueW(NULL, privs[i], &tp.Privileges[0].Luid)) {
            tp.PrivilegeCount = 1;
            tp.Privileges[0].Attributes = SE_PRIVILEGE_ENABLED;
            AdjustTokenPrivileges(hTok, FALSE, &tp, sizeof(tp), NULL, NULL);
        }
    }
    CloseHandle(hTok);
}

static int get_pe_version(const wchar_t *path, WORD *major, WORD *minor, WORD *build, WORD *ubr)
{
    DWORD dummy = 0;
    DWORD sz = GetFileVersionInfoSizeW(path, &dummy);
    if (sz == 0 || sz > 2 * 1024 * 1024) return 0;
    BYTE *buf = (BYTE *)HeapAlloc(GetProcessHeap(), 0, sz);
    if (!buf) return 0;
    int ok = 0;
    if (GetFileVersionInfoW(path, 0, sz, buf)) {
        VS_FIXEDFILEINFO *ffi = NULL;
        UINT len = 0;
        if (VerQueryValueW(buf, L"\\", (LPVOID *)&ffi, &len) && ffi && len >= sizeof(VS_FIXEDFILEINFO)) {
            *major = HIWORD(ffi->dwFileVersionMS);
            *minor = LOWORD(ffi->dwFileVersionMS);
            *build = HIWORD(ffi->dwFileVersionLS);
            *ubr   = LOWORD(ffi->dwFileVersionLS);
            ok = 1;
        }
    }
    HeapFree(GetProcessHeap(), 0, buf);
    return ok;
}

static int read_offline_edition_id(const wchar_t *winRoot, char *edBuf, size_t edCap,
                                   int maxAttempts, DWORD delayMs, LONG *lastErrOut)
{
    if (lastErrOut) *lastErrOut = ERROR_SUCCESS;
    wchar_t hivePath[MAX_PATH + 96];
    _snwprintf(hivePath, MAX_PATH + 96, L"%sWindows\\System32\\config\\SOFTWARE", winRoot);
    if (GetFileAttributesW(hivePath) == INVALID_FILE_ATTRIBUTES) {
        if (lastErrOut) *lastErrOut = (LONG)GetLastError();
        return 0;
    }

    static const wchar_t kSubKey[] = L"PSWCKS_OFFLINE_SW";
    LONG rc = ERROR_SHARING_VIOLATION;
    for (int attempt = 0; attempt < maxAttempts; attempt++) {
        RegUnLoadKeyW(HKEY_LOCAL_MACHINE, kSubKey);
        rc = RegLoadKeyW(HKEY_LOCAL_MACHINE, kSubKey, hivePath);
        if (rc == ERROR_SUCCESS) break;
        if (attempt + 1 < maxAttempts) Sleep(delayMs);
    }
    if (lastErrOut) *lastErrOut = rc;
    if (rc != ERROR_SUCCESS) return 0;

    int ok = 0;
    HKEY hk = NULL;
    if (RegOpenKeyExW(HKEY_LOCAL_MACHINE, L"PSWCKS_OFFLINE_SW\\Microsoft\\Windows NT\\CurrentVersion",
                      0, KEY_READ, &hk) == ERROR_SUCCESS) {
        wchar_t val[128] = L"";
        DWORD type = 0, cb = sizeof(val) - sizeof(wchar_t);
        if (RegQueryValueExW(hk, L"EditionID", NULL, &type, (LPBYTE)val, &cb) == ERROR_SUCCESS &&
            type == REG_SZ && val[0]) {
            WideCharToMultiByte(CP_ACP, 0, val, -1, edBuf, (int)edCap - 1, NULL, NULL);
            edBuf[edCap - 1] = 0;
            ok = 1;
        }
        RegCloseKey(hk);
    }
    RegUnLoadKeyW(HKEY_LOCAL_MACHINE, kSubKey);
    return ok;
}

/* Lock-free Edition detection via read-only servicing package filenames (zero registry hive contention). */
static int read_offline_edition_from_packages(const wchar_t *winRoot, char *edBuf, size_t edCap)
{
    wchar_t pattern[MAX_PATH + 128];
    _snwprintf(pattern, MAX_PATH + 128, L"%sWindows\\servicing\\Packages\\Microsoft-Windows-*Edition~*.mum", winRoot);
    WIN32_FIND_DATAW fd;
    HANDLE hFind = FindFirstFileW(pattern, &fd);
    if (hFind == INVALID_HANDLE_VALUE) return 0;

    int hasCore = 0, hasEligible = 0;
    char coreTok[64] = "", eligTok[64] = "";
    do {
        if (fd.dwFileAttributes & FILE_ATTRIBUTE_DIRECTORY) continue;
        char fn[MAX_PATH] = "";
        WideCharToMultiByte(CP_ACP, 0, fd.cFileName, -1, fn, sizeof(fn) - 1, NULL, NULL);
        if (_strnicmp(fn, "Microsoft-Windows-", 18) != 0) continue;
        const char *start = fn + 18;
        const char *end = NULL;
        for (const char *p = start; *p; p++) {
            if (_strnicmp(p, "Edition~", 8) == 0) { end = p; break; }
        }
        if (!end || end <= start) continue;
        size_t tlen = (size_t)(end - start);
        if (tlen >= sizeof(coreTok)) tlen = sizeof(coreTok) - 1;
        char tok[64];
        memcpy(tok, start, tlen);
        tok[tlen] = 0;
        if (_strnicmp(tok, "Core", 4) == 0) {
            hasCore = 1;
            if (!coreTok[0]) lstrcpynA(coreTok, tok, sizeof(coreTok));
        } else if (_strnicmp(tok, "Professional", 12) == 0 ||
                   _strnicmp(tok, "Enterprise", 10) == 0 ||
                   _strnicmp(tok, "Education", 9) == 0 ||
                   _strnicmp(tok, "IoTEnterprise", 13) == 0 ||
                   _strnicmp(tok, "ServerRdsh", 10) == 0) {
            hasEligible = 1;
            if (!eligTok[0]) lstrcpynA(eligTok, tok, sizeof(eligTok));
        }
    } while (FindNextFileW(hFind, &fd));
    FindClose(hFind);

    if (hasCore && !hasEligible) {
        lstrcpynA(edBuf, coreTok, (int)edCap);
        return 1;
    }
    if (hasEligible && !hasCore) {
        lstrcpynA(edBuf, eligTok, (int)edCap);
        return 1;
    }
    return 0;
}

/* Returns: 1 = eligible for CKS 2026, 0 = ineligible (reason written to reasonBuf), -1 = target OS not readable yet */
static int check_windows_cks_eligible(const wchar_t *winRoot, char *reasonBuf, size_t reasonCap, int preferPackages)
{
    reasonBuf[0] = 0;
    if (!winRoot || !winRoot[0]) return -1;

    wchar_t pKrnl[MAX_PATH + 96], pCi[MAX_PATH + 96];
    _snwprintf(pKrnl, MAX_PATH + 96, L"%sWindows\\System32\\ntoskrnl.exe", winRoot);
    _snwprintf(pCi,   MAX_PATH + 96, L"%sWindows\\System32\\ci.dll", winRoot);

    WORD maj1 = 0, min1 = 0, bld1 = 0, ubr1 = 0;
    WORD maj2 = 0, min2 = 0, bld2 = 0, ubr2 = 0;
    int ok1 = get_pe_version(pKrnl, &maj1, &min1, &bld1, &ubr1);
    int ok2 = get_pe_version(pCi,   &maj2, &min2, &bld2, &ubr2);
    if (!ok1 && !ok2) return -1;

    WORD build = ok1 ? bld1 : bld2;
    if (ok2 && bld2 > build) build = bld2;
    WORD maxUbr = 0;
    if (ok1 && ubr1 > maxUbr) maxUbr = ubr1;
    if (ok2 && ubr2 > maxUbr) maxUbr = ubr2;

    /* Microsoft Learn Custom Kernel Signers (AMD64):
     * Requires Windows 11 24H2/25H2 with the April 2026 non-security update (KB5083631, 26100.8328 / 26200.8328)
     * or later (e.g. 26H2 26300+). Threshold 8300 cleanly excludes March 2026 (8037), March preview (8116),
     * and April 14 Patch Tuesday (8246), while tolerating minor per-binary UBR skew in KB5083631 (8328+). */
    if (build < 26100 || (build < 26300 && maxUbr < 8300)) {
        _snprintf(reasonBuf, reasonCap,
                  "Windows build 10.0.%u.%u predates Microsoft April 2026 CKS update (KB5083631, 26100.8328 / 26200.8328)",
                  (unsigned)build, (unsigned)maxUbr);
        return 0;
    }

    char edition[128] = "";
    LONG regErr = ERROR_SUCCESS;
    int gotEd = 0;
    if (preferPackages) {
        gotEd = read_offline_edition_from_packages(winRoot, edition, sizeof(edition));
        if (!gotEd) gotEd = read_offline_edition_id(winRoot, edition, sizeof(edition), 3, 50, &regErr);
    } else {
        gotEd = read_offline_edition_id(winRoot, edition, sizeof(edition), 12, 150, &regErr);
        if (!gotEd) gotEd = read_offline_edition_from_packages(winRoot, edition, sizeof(edition));
    }
    if (!gotEd) {
        wchar_t osCip[MAX_PATH + 96];
        WIN32_FILE_ATTRIBUTE_DATA fad;
        _snwprintf(osCip, MAX_PATH + 96,
                   L"%sWindows\\System32\\CodeIntegrity\\CiPolicies\\Active\\%s", winRoot, kCipName);
        if (GetFileAttributesExW(osCip, GetFileExInfoStandard, &fad) &&
            !(fad.dwFileAttributes & FILE_ATTRIBUTE_DIRECTORY) &&
            (fad.nFileSizeHigh > 0 || fad.nFileSizeLow > 0)) {
            _snprintf(reasonBuf, reasonCap,
                      "eligible (staged OS CKS policy, build 10.0.%u.%u)",
                      (unsigned)build, (unsigned)maxUbr);
            return 1;
        }
        _snprintf(reasonBuf, reasonCap,
                  "SOFTWARE hive unreadable/locked (rc=%ld) - deferring CKS decision (build 10.0.%u.%u)",
                  (long)regErr, (unsigned)build, (unsigned)maxUbr);
        return -1;
    }
    if (_strnicmp(edition, "Core", 4) == 0) {
        _snprintf(reasonBuf, reasonCap,
                  "Windows 11 Home (%s, build %u.%u) does not support Custom Kernel Signers (Pro/Enterprise/Education required)",
                  edition, (unsigned)build, (unsigned)maxUbr);
        return 0;
    }

    _snprintf(reasonBuf, reasonCap, "eligible (%s 10.0.%u.%u)", edition, (unsigned)build, (unsigned)maxUbr);
    return 1;
}

static int get_volume_disk_number(const wchar_t *volPath, DWORD *outDiskNum)
{
    wchar_t dev[MAX_PATH];
    lstrcpynW(dev, volPath, MAX_PATH);
    size_t n = lstrlenW(dev);
    while (n > 0 && dev[n - 1] == L'\\') dev[--n] = 0;

    HANDLE h = CreateFileW(dev, 0, FILE_SHARE_READ | FILE_SHARE_WRITE,
                           NULL, OPEN_EXISTING, 0, NULL);
    if (h == INVALID_HANDLE_VALUE) return 0;

    STORAGE_DEVICE_NUMBER sdn;
    ZeroMemory(&sdn, sizeof(sdn));
    DWORD ret = 0;
    BOOL ok = DeviceIoControl(h, IOCTL_STORAGE_GET_DEVICE_NUMBER, NULL, 0,
                              &sdn, sizeof(sdn), &ret, NULL);
    CloseHandle(h);
    if (!ok) return 0;
    *outDiskNum = sdn.DeviceNumber;
    return 1;
}

static int find_windows_root_on_same_disk(const wchar_t *espVol, wchar_t *outRoot, size_t outCap)
{
    outRoot[0] = 0;
    DWORD espDisk = (DWORD)-1;
    if (!get_volume_disk_number(espVol, &espDisk)) return 0;

    wchar_t vol[MAX_PATH];
    HANDLE hv = FindFirstVolumeW(vol, MAX_PATH);
    if (hv == INVALID_HANDLE_VALUE) return 0;

    int found = 0;
    do {
        if (lstrcmpiW(vol, espVol) == 0) continue;
        DWORD d = (DWORD)-1;
        if (!get_volume_disk_number(vol, &d) || d != espDisk) continue;
        wchar_t pKrnl[MAX_PATH + 96];
        _snwprintf(pKrnl, MAX_PATH + 96, L"%sWindows\\System32\\ntoskrnl.exe", vol);
        if (GetFileAttributesW(pKrnl) != INVALID_FILE_ATTRIBUTES) {
            lstrcpynW(outRoot, vol, (int)outCap);
            found = 1;
            break;
        }
    } while (FindNextVolumeW(hv, vol, MAX_PATH));
    FindVolumeClose(hv);
    return found;
}

static void hide_empty_usb_disks(const wchar_t *logPath)
{
    HDEVINFO hDev = SetupDiGetClassDevsW(&GUID_DEVINTERFACE_DISK, NULL, NULL,
                                         DIGCF_PRESENT | DIGCF_DEVICEINTERFACE);
    if (hDev == INVALID_HANDLE_VALUE) return;

    SP_DEVICE_INTERFACE_DATA ifData;
    ifData.cbSize = sizeof(ifData);
    for (DWORD idx = 0; SetupDiEnumDeviceInterfaces(hDev, NULL, &GUID_DEVINTERFACE_DISK, idx, &ifData); idx++) {
        DWORD req = 0;
        SetupDiGetDeviceInterfaceDetailW(hDev, &ifData, NULL, 0, &req, NULL);
        if (req == 0 || req > 4096) continue;

        BYTE buf[4096];
        SP_DEVICE_INTERFACE_DETAIL_DATA_W *det = (SP_DEVICE_INTERFACE_DETAIL_DATA_W *)buf;
        det->cbSize = sizeof(*det);
        SP_DEVINFO_DATA devInfo;
        devInfo.cbSize = sizeof(devInfo);
        if (!SetupDiGetDeviceInterfaceDetailW(hDev, &ifData, det, req, NULL, &devInfo)) continue;

        HANDLE hd = CreateFileW(det->DevicePath, 0, FILE_SHARE_READ | FILE_SHARE_WRITE,
                                NULL, OPEN_EXISTING, 0, NULL);
        if (hd == INVALID_HANDLE_VALUE) continue;

        /* Check disk length (works even when pswdisk rewrites USB card readers to SATA/non-removable):
         * any disk reporting 0 bytes or no media (ERROR_NOT_READY / ERROR_NO_MEDIA_IN_DRIVE) is an empty slot. */
        GET_LENGTH_INFORMATION li;
        ZeroMemory(&li, sizeof(li));
        DWORD ret = 0;
        BOOL gotLen = DeviceIoControl(hd, IOCTL_DISK_GET_LENGTH_INFO, NULL, 0,
                                      &li, sizeof(li), &ret, NULL);
        DWORD err = gotLen ? 0 : GetLastError();
        CloseHandle(hd);

        int isEmpty = (gotLen && li.Length.QuadPart == 0) ||
                      (!gotLen && (err == ERROR_NOT_READY ||
                                   err == ERROR_NO_MEDIA_IN_DRIVE ||
                                   err == ERROR_MEDIA_CHANGED));
        if (isEmpty) {
            CONFIGRET cr = CM_Disable_DevNode(devInfo.DevInst, CM_DISABLE_UI_NOT_OK);
            char pathA[256] = "", msg[512];
            WideCharToMultiByte(CP_ACP, 0, det->DevicePath, -1, pathA, sizeof(pathA) - 1, NULL, NULL);
            _snprintf(msg, sizeof(msg), "[pswcks] Hidden 0-byte empty disk (err=%lu cr=0x%lX): %s\r\n",
                      (unsigned long)err, (unsigned long)cr, pathA);
            log_line(logPath, msg);
        }
    }
    SetupDiDestroyDeviceInfoList(hDev);
}

static int file_exists_size(const wchar_t *path, DWORD expectedSize)
{
    WIN32_FILE_ATTRIBUTE_DATA fad;
    if (!GetFileAttributesExW(path, GetFileExInfoStandard, &fad)) return 0;
    if (fad.dwFileAttributes & FILE_ATTRIBUTE_DIRECTORY) return 0;
    if (expectedSize == (DWORD)-1) return 1;
    return (fad.nFileSizeHigh == 0 && fad.nFileSizeLow == expectedSize);
}

/* v1.1: last write time of <vol>EFI\Microsoft\Boot\BCD, 0 if there is none */
static ULONGLONG bcd_time(const wchar_t *vol)
{
    wchar_t p[MAX_PATH + 96];
    WIN32_FILE_ATTRIBUTE_DATA a;
    _snwprintf(p, MAX_PATH + 96, L"%sEFI\\Microsoft\\Boot\\BCD", vol);
    if (!GetFileAttributesExW(p, GetFileExInfoStandard, &a)) return 0;
    return ((ULONGLONG)a.ftLastWriteTime.dwHighDateTime << 32) | a.ftLastWriteTime.dwLowDateTime;
}

#define PSW_MAX_OLD 32
static wchar_t g_oldVol[PSW_MAX_OLD][MAX_PATH];
static ULONGLONG g_oldBcd[PSW_MAX_OLD];
static int g_oldN;
/* r6.2.25: remember already-deployed target ESPs so pswcks never repeatedly calls RegLoadKeyW(SOFTWARE)
 * every 3 seconds while Windows Setup is copying/servicing files on the target USB/NVMe SSD. */
static wchar_t g_doneVol[PSW_MAX_OLD][MAX_PATH];
static int g_doneElig[PSW_MAX_OLD];
static int g_doneN;

static int write_file_flush(const wchar_t *path, const void *data, DWORD len)
{
    HANDLE h = CreateFileW(path, GENERIC_WRITE, FILE_SHARE_READ,
                           NULL, CREATE_ALWAYS, FILE_ATTRIBUTE_NORMAL | FILE_FLAG_WRITE_THROUGH, NULL);
    if (h == INVALID_HANDLE_VALUE) return 0;
    DWORD wr = 0;
    BOOL ok = WriteFile(h, data, len, &wr, NULL);
    FlushFileBuffers(h);
    CloseHandle(h);
    return (ok && wr == len);
}

static void ensure_dir_tree(const wchar_t *path)
{
    wchar_t tmp[MAX_PATH + 128];
    lstrcpynW(tmp, path, (int)(sizeof(tmp) / sizeof(tmp[0])));
    wchar_t *p = tmp;
    if (wcsncmp(p, L"\\\\?\\", 4) == 0 || wcsncmp(p, L"\\\\.\\", 4) == 0) {
        p += 4;
        while (*p && *p != L'\\') p++;
        if (*p == L'\\') p++;
    } else if (p[0] && p[1] == L':' && (p[2] == L'\\' || p[2] == L'/')) {
        p += 3;
    }
    for (; *p; p++) {
        if (*p == L'\\' || *p == L'/') {
            wchar_t save = *p;
            *p = 0;
            CreateDirectoryW(tmp, NULL);
            *p = save;
        }
    }
    CreateDirectoryW(tmp, NULL);
}

static int is_windows_setup_completed(const wchar_t *winRoot)
{
    if (!winRoot || !winRoot[0]) return 0;
    wchar_t statePath[MAX_PATH + 96];
    _snwprintf(statePath, MAX_PATH + 96, L"%sWindows\\Setup\\State\\State.ini", winRoot);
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

    /* Handle both UTF-16LE (BOM or NUL-interleaved) and ASCII/UTF-8 State.ini lock-free. */
    if ((rd >= 2 && buf[0] == 0xFF && buf[1] == 0xFE) || (rd >= 4 && buf[1] == 0 && buf[3] == 0)) {
        const wchar_t *ws = (const wchar_t *)buf;
        if (rd >= 2 && buf[0] == 0xFF && buf[1] == 0xFE) ws++;
        wchar_t lower[512];
        size_t i = 0;
        for (; ws[i] && i < 511; i++) {
            lower[i] = (ws[i] >= L'A' && ws[i] <= L'Z') ? (wchar_t)(ws[i] + (L'a' - L'A')) : ws[i];
        }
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

static int deploy_to_esp(const wchar_t *espVol, const wchar_t *winRoot,
                         const BYTE *cipBuf, DWORD cipLen, const wchar_t *logPath, int probeHive, int preferPackages)
{
    wchar_t dCi2[MAX_PATH + 96], fCip[MAX_PATH + 128];
    wchar_t dPsw[MAX_PATH + 96], dPend[MAX_PATH + 96], fPend[MAX_PATH + 128];
    wchar_t fVer[MAX_PATH + 96], fFlg[MAX_PATH + 96], fDef[MAX_PATH + 96];
    wchar_t fDone[MAX_PATH + 96], fTry[MAX_PATH + 96], fTries[MAX_PATH + 96];

    _snwprintf(dCi2,  MAX_PATH + 96,  L"%sEFI\\Microsoft\\Boot\\CiPolicies\\Active", espVol);
    _snwprintf(fCip,  MAX_PATH + 128, L"%sEFI\\Microsoft\\Boot\\CiPolicies\\Active\\%s", espVol, kCipName);
    _snwprintf(dPsw,  MAX_PATH + 96,  L"%sPSWloader", espVol);
    _snwprintf(dPend, MAX_PATH + 96,  L"%sPSWloader\\cks-pending", espVol);
    _snwprintf(fPend, MAX_PATH + 128, L"%sPSWloader\\cks-pending\\%s", espVol, kCipName);
    _snwprintf(fVer,  MAX_PATH + 96,  L"%sPSWloader\\version.txt", espVol);
    _snwprintf(fFlg,  MAX_PATH + 96,  L"%sPSWloader\\installing.flag", espVol);
    _snwprintf(fDef,  MAX_PATH + 96,  L"%sPSWloader\\cks-deferred.txt", espVol);
    _snwprintf(fDone, MAX_PATH + 96,  L"%sPSWloader\\stage2-done.flag", espVol);
    _snwprintf(fTry,  MAX_PATH + 96,  L"%sPSWloader\\stage2-cks-try.flag", espVol);
    _snwprintf(fTries,MAX_PATH + 96,  L"%sPSWloader\\stage2-1cpu-tries.txt", espVol);

    int setupDone = (winRoot && winRoot[0] && is_windows_setup_completed(winRoot) == 1);

    char reason[256] = "target OS not probed yet";
    int elig = probeHive ? check_windows_cks_eligible(winRoot, reason, sizeof(reason), preferPackages) : -1;

    int didWork = 0;
    int okCip = 1, okVer = 1, okFlg = 1;

    if (elig == 1) {
        if (!file_exists_size(fCip, cipLen)) {
            ensure_dir_tree(dCi2);
            okCip = write_file_flush(fCip, cipBuf, cipLen);
            didWork = 1;
        }
        if (GetFileAttributesW(fDef) != INVALID_FILE_ATTRIBUTES) {
            DeleteFileW(fDef);
        }
    } else if (elig == 0) {
        /* Target OS cannot authorize CKS -> stage .cip in PSWloader\cks-pending\ and keep active ESP clean
         * so UEFI boots in safe legacy compatibility mode (Secure Boot OFF + testsigning) instead of 0xc0000428. */
        if (GetFileAttributesW(fCip) != INVALID_FILE_ATTRIBUTES) {
            DeleteFileW(fCip);
            didWork = 1;
        }
        if (!file_exists_size(fPend, cipLen)) {
            CreateDirectoryW(dPsw, NULL);
            CreateDirectoryW(dPend, NULL);
            okCip = write_file_flush(fPend, cipBuf, cipLen);
            didWork = 1;
        }
        if (!file_exists_size(fDef, (DWORD)-1)) {
            CreateDirectoryW(dPsw, NULL);
            write_file_flush(fDef, reason, (DWORD)lstrlenA(reason));
            didWork = 1;
        }
    } else {
        /* elig == -1: do NOT deploy active .cip yet until build AND SOFTWARE\EditionID positively confirm CKS eligibility */
        if (GetFileAttributesW(fCip) != INVALID_FILE_ATTRIBUTES) {
            DeleteFileW(fCip);
            didWork = 1;
        }
    }

    DWORD verLen = (DWORD)strlen(PSW_RELEASE_VER);
    if (!file_exists_size(fVer, verLen)) {
        CreateDirectoryW(dPsw, NULL);
        okVer = write_file_flush(fVer, PSW_RELEASE_VER, verLen);
        didWork = 1;
    }
    if (!setupDone && !file_exists_size(fFlg, 1)) {
        CreateDirectoryW(dPsw, NULL);
        okFlg = write_file_flush(fFlg, "1", 1);
        if (GetFileAttributesW(fDone)  != INVALID_FILE_ATTRIBUTES) DeleteFileW(fDone);
        if (GetFileAttributesW(fTry)   != INVALID_FILE_ATTRIBUTES) DeleteFileW(fTry);
        if (GetFileAttributesW(fTries) != INVALID_FILE_ATTRIBUTES) DeleteFileW(fTries);
        didWork = 1;
    }

    if (didWork) {
        char volA[128] = "", msg[768];
        WideCharToMultiByte(CP_ACP, 0, espVol, -1, volA, sizeof(volA) - 1, NULL, NULL);
        if (elig == 0) {
            _snprintf(msg, sizeof(msg),
                      "[pswcks] DEFERRED CKS on %s -> staged in PSWloader\\cks-pending (compat boot): %s (ok=%d ver=%d flag=%d)\r\n",
                      volA, reason, okCip, okVer, okFlg);
        } else if (elig == 1) {
            _snprintf(msg, sizeof(msg),
                      "[pswcks] Synced target ESP %s -> cip=%d ver=%d flag=%d (%s, err=%lu)\r\n",
                      volA, okCip, okVer, okFlg, reason, (unsigned long)GetLastError());
        } else {
            _snprintf(msg, sizeof(msg),
                      "[pswcks] CKS pending on target ESP %s (active .cip withheld: %s) -> ver=%d flag=%d\r\n",
                      volA, reason, okVer, okFlg);
        }
        log_line(logPath, msg);
    }
    return elig;
}

static void normalize_root_slash(const wchar_t *in, wchar_t *out, size_t cap)
{
    lstrcpynW(out, in, (int)cap - 1);
    size_t n = lstrlenW(out);
    while (n > 0 && out[n - 1] == L'\\') out[--n] = 0;
    if (n + 1 < cap) {
        out[n] = L'\\';
        out[n + 1] = 0;
    }
}

static int parse_args(const wchar_t *cmd, wchar_t argv[][MAX_PATH], int maxArgs)
{
    int argc = 0;
    const wchar_t *p = cmd;
    while (*p && argc < maxArgs) {
        while (*p == L' ' || *p == L'\t') p++;
        if (!*p) break;
        int quoted = 0;
        if (*p == L'"') { quoted = 1; p++; }
        int i = 0;
        while (*p && i < MAX_PATH - 1) {
            if (quoted && *p == L'"') { p++; break; }
            if (!quoted && (*p == L' ' || *p == L'\t')) break;
            argv[argc][i++] = *p++;
        }
        argv[argc][i] = 0;
        argc++;
    }
    return argc;
}

static void emit_activate_msg(const wchar_t *logPath, const char *line)
{
    HANDLE hOut = GetStdHandle(STD_OUTPUT_HANDLE);
    if (hOut && hOut != INVALID_HANDLE_VALUE) {
        DWORD wr = 0;
        WriteFile(hOut, line, (DWORD)lstrlenA(line), &wr, NULL);
        WriteFile(hOut, "\r\n", 2, &wr, NULL);
    }
    if (logPath && logPath[0]) {
        log_line(logPath, "[pswcks --activate] ");
        log_line(logPath, line);
        log_line(logPath, "\r\n");
    }
}

static int run_cmd_capture(const wchar_t *cmdLine, char *outBuf, size_t outCap, DWORD *exitCode)
{
    if (outBuf && outCap > 0) outBuf[0] = 0;
    if (exitCode) *exitCode = (DWORD)-1;

    SECURITY_ATTRIBUTES sa = { sizeof(sa), NULL, TRUE };
    HANDLE rp = NULL, wp = NULL;
    if (!CreatePipe(&rp, &wp, &sa, 0)) return 0;
    SetHandleInformation(rp, HANDLE_FLAG_INHERIT, 0);

    wchar_t cmdMut[MAX_PATH * 2 + 128];
    lstrcpynW(cmdMut, cmdLine, (int)(sizeof(cmdMut) / sizeof(cmdMut[0])));

    STARTUPINFOW si;
    PROCESS_INFORMATION pi;
    ZeroMemory(&si, sizeof(si));
    ZeroMemory(&pi, sizeof(pi));
    si.cb = sizeof(si);
    si.dwFlags = STARTF_USESTDHANDLES | STARTF_USESHOWWINDOW;
    si.hStdOutput = wp;
    si.hStdError = wp;
    si.wShowWindow = SW_HIDE;

    BOOL started = CreateProcessW(NULL, cmdMut, NULL, NULL, TRUE, CREATE_NO_WINDOW, NULL, NULL, &si, &pi);
    CloseHandle(wp);
    if (!started) {
        CloseHandle(rp);
        return 0;
    }

    size_t got = 0;
    DWORD rd = 0;
    while (outBuf && got + 1 < outCap &&
           ReadFile(rp, outBuf + got, (DWORD)(outCap - 1 - got), &rd, NULL) && rd > 0) {
        got += rd;
    }
    if (outBuf && outCap > 0) outBuf[got] = 0;
    CloseHandle(rp);

    WaitForSingleObject(pi.hProcess, 15000);
    DWORD rc = (DWORD)-1;
    GetExitCodeProcess(pi.hProcess, &rc);
    if (exitCode) *exitCode = rc;
    CloseHandle(pi.hThread);
    CloseHandle(pi.hProcess);
    return 1;
}

static void get_activate_sync_paths(wchar_t *lockPath, wchar_t *donePath, size_t cap)
{
    if (GetFileAttributesW(L"X:\\PSW") != INVALID_FILE_ATTRIBUTES) {
        _snwprintf(lockPath, cap, L"X:\\PSW\\pswcks-activate.lock");
        _snwprintf(donePath, cap, L"X:\\PSW\\pswcks-activate.done");
    } else {
        wchar_t td[MAX_PATH] = L"";
        DWORD n = GetTempPathW(MAX_PATH, td);
        if (n == 0 || n >= MAX_PATH) lstrcpynW(td, L"C:\\Windows\\Temp\\", MAX_PATH);
        _snwprintf(lockPath, cap, L"%spswcks-activate.lock", td);
        _snwprintf(donePath, cap, L"%spswcks-activate.done", td);
    }
}

static int set_offline_system_cks_locked(const wchar_t *winRoot)
{
    wchar_t hivePath[MAX_PATH + 96];
    _snwprintf(hivePath, MAX_PATH + 96, L"%sWindows\\System32\\config\\SYSTEM", winRoot);
    if (GetFileAttributesW(hivePath) == INVALID_FILE_ATTRIBUTES) return 0;

    static const wchar_t kSubKey[] = L"PSWCKS_ACT_SYS";
    LONG rc = ERROR_SHARING_VIOLATION;
    for (int attempt = 0; attempt < 15; attempt++) {
        RegUnLoadKeyW(HKEY_LOCAL_MACHINE, kSubKey);
        rc = RegLoadKeyW(HKEY_LOCAL_MACHINE, kSubKey, hivePath);
        if (rc == ERROR_SUCCESS) break;
        Sleep(200);
    }
    if (rc != ERROR_SUCCESS) return 0;

    DWORD curCs = 1;
    HKEY hkSel = NULL;
    if (RegOpenKeyExW(HKEY_LOCAL_MACHINE, L"PSWCKS_ACT_SYS\\Select", 0, KEY_READ, &hkSel) == ERROR_SUCCESS) {
        DWORD type = 0, val = 0, cb = sizeof(val);
        if (RegQueryValueExW(hkSel, L"Current", NULL, &type, (LPBYTE)&val, &cb) == ERROR_SUCCESS &&
            type == REG_DWORD && val >= 1 && val <= 999) {
            curCs = val;
        }
        RegCloseKey(hkSel);
    }

    DWORD targets[3] = { curCs, 1, 2 };
    int primaryOk = 0;
    DWORD one = 1;
    for (int i = 0; i < 3; i++) {
        DWORD cs = targets[i];
        int seen = 0;
        for (int j = 0; j < i; j++) if (targets[j] == cs) { seen = 1; break; }
        if (seen) continue;

        wchar_t csKey[96], protKey[160];
        _snwprintf(csKey, 96, L"PSWCKS_ACT_SYS\\ControlSet%03lu", (unsigned long)cs);
        HKEY hkCs = NULL;
        if (RegOpenKeyExW(HKEY_LOCAL_MACHINE, csKey, 0, KEY_READ, &hkCs) != ERROR_SUCCESS) {
            continue;
        }
        RegCloseKey(hkCs);

        _snwprintf(protKey, 160, L"PSWCKS_ACT_SYS\\ControlSet%03lu\\Control\\CI\\Protected", (unsigned long)cs);
        HKEY hkProt = NULL;
        if (RegCreateKeyExW(HKEY_LOCAL_MACHINE, protKey, 0, NULL, 0, KEY_SET_VALUE | KEY_READ, NULL, &hkProt, NULL) == ERROR_SUCCESS) {
            LONG wr = RegSetValueExW(hkProt, L"CustomKernelSignerLockedEnabled", 0, REG_DWORD, (const BYTE *)&one, sizeof(one));
            RegFlushKey(hkProt);
            RegCloseKey(hkProt);
            if (wr == ERROR_SUCCESS && cs == curCs) primaryOk = 1;
        }
    }

    HKEY hkRoot = NULL;
    if (RegOpenKeyExW(HKEY_LOCAL_MACHINE, kSubKey, 0, KEY_READ, &hkRoot) == ERROR_SUCCESS) {
        RegFlushKey(hkRoot);
        RegCloseKey(hkRoot);
    }
    RegUnLoadKeyW(HKEY_LOCAL_MACHINE, kSubKey);
    return primaryOk;
}

static void find_stick_root(wchar_t *outStick, size_t cap)
{
    outStick[0] = 0;
    for (wchar_t d = L'C'; d <= L'Z'; d++) {
        if (d == L'X') continue;
        wchar_t pCip[64], pDrv[64];
        _snwprintf(pCip, 64, L"%lc:\\PSW\\cks\\%s", d, kCipName);
        _snwprintf(pDrv, 64, L"%lc:\\PSW\\psw-drivers.cmd", d);
        if (GetFileAttributesW(pCip) != INVALID_FILE_ATTRIBUTES ||
            GetFileAttributesW(pDrv) != INVALID_FILE_ATTRIBUTES) {
            _snwprintf(outStick, cap, L"%lc:", d);
            break;
        }
    }
}

static int find_offline_windows_root(wchar_t *outWin, size_t cap)
{
    outWin[0] = 0;
    for (wchar_t d = L'C'; d <= L'Z'; d++) {
        if (d == L'X') continue;
        wchar_t pSys[64], pSw[64], pKrn[64];
        _snwprintf(pSys, 64, L"%lc:\\Windows\\System32\\config\\SYSTEM", d);
        _snwprintf(pSw,  64, L"%lc:\\Windows\\System32\\config\\SOFTWARE", d);
        _snwprintf(pKrn, 64, L"%lc:\\Windows\\System32\\ntoskrnl.exe", d);
        if (GetFileAttributesW(pSys) != INVALID_FILE_ATTRIBUTES &&
            GetFileAttributesW(pSw)  != INVALID_FILE_ATTRIBUTES &&
            GetFileAttributesW(pKrn) != INVALID_FILE_ATTRIBUTES) {
            _snwprintf(outWin, cap, L"%lc:\\", d);
            return 1;
        }
    }
    return 0;
}

static int find_target_esp_volume(const wchar_t *winRoot, wchar_t *outEsp, size_t cap)
{
    outEsp[0] = 0;
    DWORD winDisk = (DWORD)-1;
    int hasWinDisk = get_volume_disk_number(winRoot, &winDisk);

    wchar_t fallbackEsp[MAX_PATH] = L"";
    wchar_t vol[MAX_PATH];
    HANDLE hv = FindFirstVolumeW(vol, MAX_PATH);
    if (hv == INVALID_HANDLE_VALUE) return 0;

    int found = 0;
    do {
        size_t vl = lstrlenW(vol);
        if (vl == 0 || vl > MAX_PATH - 96) continue;
        wchar_t pBcd[MAX_PATH + 96], pWim[MAX_PATH + 96], pDrv[MAX_PATH + 96];
        _snwprintf(pBcd, MAX_PATH + 96, L"%sEFI\\Microsoft\\Boot\\BCD", vol);
        _snwprintf(pWim, MAX_PATH + 96, L"%ssources\\boot.wim", vol);
        _snwprintf(pDrv, MAX_PATH + 96, L"%sPSW\\psw-drivers.cmd", vol);
        if (GetFileAttributesW(pBcd) == INVALID_FILE_ATTRIBUTES) continue;
        if (GetFileAttributesW(pWim) != INVALID_FILE_ATTRIBUTES) continue;
        if (GetFileAttributesW(pDrv) != INVALID_FILE_ATTRIBUTES) continue;

        DWORD d = (DWORD)-1;
        if (hasWinDisk && get_volume_disk_number(vol, &d) && d == winDisk) {
            lstrcpynW(outEsp, vol, (int)cap);
            found = 1;
            break;
        }
        if (!fallbackEsp[0]) lstrcpynW(fallbackEsp, vol, MAX_PATH);
    } while (FindNextVolumeW(hv, vol, MAX_PATH));
    FindVolumeClose(hv);

    if (!found && fallbackEsp[0]) {
        lstrcpynW(outEsp, fallbackEsp, (int)cap);
        found = 1;
    }
    return found;
}

static int run_activate_cks(int argc, wchar_t args[][MAX_PATH])
{
    wchar_t srcRoot[MAX_PATH] = L"";
    if (argc >= 2 && args[1][0]) {
        lstrcpynW(srcRoot, args[1], MAX_PATH);
        size_t sl = lstrlenW(srcRoot);
        while (sl > 0 && srcRoot[sl - 1] == L'\\') srcRoot[--sl] = 0;
    }
    if (!srcRoot[0]) find_stick_root(srcRoot, MAX_PATH);

    wchar_t logPath[MAX_PATH] = L"";
    if (GetFileAttributesW(L"X:\\PSW") != INVALID_FILE_ATTRIBUTES) {
        lstrcpynW(logPath, L"X:\\PSW\\pswcks.log", MAX_PATH);
    } else if (srcRoot[0]) {
        _snwprintf(logPath, MAX_PATH, L"%s\\PSWLOGS\\pswcks-activate.log", srcRoot);
    }

    wchar_t winRoot[MAX_PATH] = L"";
    if (argc >= 3 && args[2][0]) normalize_root_slash(args[2], winRoot, MAX_PATH);
    else if (!find_offline_windows_root(winRoot, MAX_PATH)) {
        emit_activate_msg(logPath, "ERR:No offline Windows installation found");
        return 10;
    }

    /* Step 0: Check OS eligibility before altering anything */
    char reason[256] = "";
    int elig = check_windows_cks_eligible(winRoot, reason, sizeof(reason), 0);
    if (elig != 1) {
        char err[320];
        _snprintf(err, sizeof(err), "ERR:%s", reason[0] ? reason : "Installed Windows is not CKS-eligible");
        emit_activate_msg(logPath, err);
        return 11;
    }

    /* Step 0b: Locate ESP (auto-detect on target disk or explicit arg) */
    wchar_t espRoot[MAX_PATH] = L"";
    if (argc >= 4 && args[3][0]) normalize_root_slash(args[3], espRoot, MAX_PATH);
    else if (!find_target_esp_volume(winRoot, espRoot, MAX_PATH)) {
        emit_activate_msg(logPath, "ERR:Target EFI System Partition (BCD) not found");
        return 12;
    }

    /* Step 0c: Locate .cip policy */
    wchar_t cipCand[3][MAX_PATH + 128];
    int nCand = 0;
    _snwprintf(cipCand[nCand++], MAX_PATH + 128, L"%sPSWloader\\cks-pending\\%s", espRoot, kCipName);
    if (srcRoot[0]) {
        _snwprintf(cipCand[nCand++], MAX_PATH + 128, L"%s\\PSW\\cks\\%s", srcRoot, kCipName);
        _snwprintf(cipCand[nCand++], MAX_PATH + 128, L"%s\\sources\\$OEM$\\$1\\PSWSetup\\payload\\cks\\%s", srcRoot, kCipName);
    }

    BYTE *cipBuf = NULL;
    DWORD cipLen = 0;
    for (int i = 0; i < nCand; i++) {
        HANDLE hf = CreateFileW(cipCand[i], GENERIC_READ, FILE_SHARE_READ, NULL, OPEN_EXISTING, 0, NULL);
        if (hf == INVALID_HANDLE_VALUE) continue;
        DWORD sz = GetFileSize(hf, NULL);
        if (sz != INVALID_FILE_SIZE && sz >= 512 && sz <= 1024 * 1024) {
            cipBuf = (BYTE *)HeapAlloc(GetProcessHeap(), 0, sz);
            DWORD rd = 0;
            if (cipBuf && ReadFile(hf, cipBuf, sz, &rd, NULL) && rd == sz) {
                cipLen = sz;
                CloseHandle(hf);
                break;
            }
            if (cipBuf) { HeapFree(GetProcessHeap(), 0, cipBuf); cipBuf = NULL; }
        }
        CloseHandle(hf);
    }
    if (!cipBuf || cipLen == 0) {
        emit_activate_msg(logPath, "ERR:PS5-CKS policy file not found");
        return 2;
    }

    /* Step 1 FIRST (atomic prerequisite): copy .cip onto ESP\EFI\Microsoft\Boot\CiPolicies\Active\ */
    wchar_t lockPath[MAX_PATH] = L"", donePath[MAX_PATH] = L"";
    get_activate_sync_paths(lockPath, donePath, MAX_PATH);
    (void)write_file_flush(lockPath, "1", 1);

    wchar_t dCi[MAX_PATH + 96], fCi[MAX_PATH + 128], fMac[MAX_PATH + 128];
    wchar_t fDef[MAX_PATH + 96], fPend[MAX_PATH + 128];
    _snwprintf(dCi,  MAX_PATH + 96,  L"%sEFI\\Microsoft\\Boot\\CiPolicies\\Active", espRoot);
    _snwprintf(fCi,  MAX_PATH + 128, L"%sEFI\\Microsoft\\Boot\\CiPolicies\\Active\\%s", espRoot, kCipName);
    _snwprintf(fMac, MAX_PATH + 128, L"%sEFI\\Microsoft\\Boot\\CiPolicies\\Active\\._%s", espRoot, kCipName);
    _snwprintf(fDef, MAX_PATH + 96,  L"%sPSWloader\\cks-deferred.txt", espRoot);
    _snwprintf(fPend,MAX_PATH + 128, L"%sPSWloader\\cks-pending\\%s", espRoot, kCipName);

    ensure_dir_tree(dCi);
    int okCip = write_file_flush(fCi, cipBuf, cipLen);
    HeapFree(GetProcessHeap(), 0, cipBuf);
    if (!okCip || !file_exists_size(fCi, cipLen)) {
        DeleteFileW(lockPath);
        emit_activate_msg(logPath, "ERR:Failed to write CKS policy to ESP (SYSTEM/BCD untouched)");
        return 13;
    }
    if (GetFileAttributesW(fMac)  != INVALID_FILE_ATTRIBUTES) DeleteFileW(fMac);
    if (GetFileAttributesW(fDef)  != INVALID_FILE_ATTRIBUTES) DeleteFileW(fDef);
    if (GetFileAttributesW(fPend) != INVALID_FILE_ATTRIBUTES) DeleteFileW(fPend);

    /* Step 2: Set CustomKernelSignerLockedEnabled = 1 in offline SYSTEM hive */
    if (!set_offline_system_cks_locked(winRoot)) {
        DeleteFileW(lockPath);
        emit_activate_msg(logPath, "ERR:Failed to write CustomKernelSignerLockedEnabled to offline SYSTEM hive");
        return 14;
    }

    /* Step 3: Disable testsigning on {default} and WinRE recovery entry in target BCD */
    wchar_t espDrive[8] = L"";
    wchar_t tempMount[8] = L"";
    if (((espRoot[0] >= L'A' && espRoot[0] <= L'Z') || (espRoot[0] >= L'a' && espRoot[0] <= L'z')) &&
        espRoot[1] == L':' && espRoot[2] == L'\\') {
        _snwprintf(espDrive, 8, L"%lc:\\", espRoot[0]);
    } else {
        DWORD mask = GetLogicalDrives();
        for (wchar_t d = L'T'; d <= L'Z'; d++) {
            if (d == L'X') continue;
            if ((mask & (1u << (d - L'A'))) == 0) {
                wchar_t mp[8];
                _snwprintf(mp, 8, L"%lc:\\", d);
                if (SetVolumeMountPointW(mp, espRoot)) {
                    lstrcpynW(espDrive, mp, 8);
                    lstrcpynW(tempMount, mp, 8);
                    break;
                }
            }
        }
    }
    if (!espDrive[0]) {
        DeleteFileW(lockPath);
        emit_activate_msg(logPath, "ERR:Could not mount target ESP to update BCD");
        return 15;
    }

    wchar_t bcdCmd[MAX_PATH + 128];
    char bcdOut[2048] = "";
    DWORD bcdRc = (DWORD)-1;
    _snwprintf(bcdCmd, MAX_PATH + 128,
               L"bcdedit.exe /store \"%sEFI\\Microsoft\\Boot\\BCD\" /set {default} testsigning off", espDrive);
    int ran = run_cmd_capture(bcdCmd, bcdOut, sizeof(bcdOut), &bcdRc);
    if (!ran || bcdRc != 0) {
        if (tempMount[0]) DeleteVolumeMountPointW(tempMount);
        DeleteFileW(lockPath);
        emit_activate_msg(logPath, "ERR:bcdedit failed to set testsigning off");
        return 15;
    }

    /* Best-effort: disable testsigning on WinRE loader (recoverysequence GUID) as well */
    _snwprintf(bcdCmd, MAX_PATH + 128,
               L"bcdedit.exe /store \"%sEFI\\Microsoft\\Boot\\BCD\" /enum {default}", espDrive);
    if (run_cmd_capture(bcdCmd, bcdOut, sizeof(bcdOut), &bcdRc) && bcdRc == 0) {
        const char *rs = strstr(bcdOut, "recoverysequence");
        if (rs) {
            const char *ob = strchr(rs, '{');
            const char *cb = ob ? strchr(ob, '}') : NULL;
            if (ob && cb && (size_t)(cb - ob + 1) < 64) {
                char gA[64];
                size_t gl = (size_t)(cb - ob + 1);
                memcpy(gA, ob, gl);
                gA[gl] = 0;
                wchar_t gW[64];
                MultiByteToWideChar(CP_ACP, 0, gA, -1, gW, 64);
                _snwprintf(bcdCmd, MAX_PATH + 128,
                           L"bcdedit.exe /store \"%sEFI\\Microsoft\\Boot\\BCD\" /set %s testsigning off",
                           espDrive, gW);
                run_cmd_capture(bcdCmd, NULL, 0, NULL);
            }
        }
    }

    if (tempMount[0]) DeleteVolumeMountPointW(tempMount);

    /* Ensure no stale Stage-2 flags remain on the target ESP (prevents 1-CPU clamp / fallback loop, #140) */
    {
        static const wchar_t * const kStale[] = {
            L"installing.flag", L"stage2-done.flag", L"stage2-cks-try.flag", L"stage2-1cpu-tries.txt"
        };
        for (int si = 0; si < 4; si++) {
            wchar_t sf[MAX_PATH + 128];
            _snwprintf(sf, MAX_PATH + 128, L"%sPSWloader\\%s", espRoot, kStale[si]);
            if (GetFileAttributesW(sf) != INVALID_FILE_ATTRIBUTES) DeleteFileW(sf);
        }
    }
    (void)write_file_flush(donePath, "1", 1);
    DeleteFileW(lockPath);
    emit_activate_msg(logPath, "OK:Secure Boot + CKS activated - restart without USB stick");
    return 0;
}

static const BYTE *g_watchCipBuf = NULL;
static DWORD g_watchCipLen = 0;
static const wchar_t *g_watchLogPath = NULL;
static volatile LONG g_stopWatch = 0;

static int scan_volumes_once(const BYTE *cipBuf, DWORD cipLen, const wchar_t *logPath)
{
    wchar_t lockPath[MAX_PATH] = L"", donePath[MAX_PATH] = L"";
    get_activate_sync_paths(lockPath, donePath, MAX_PATH);
    if (GetFileAttributesW(lockPath) != INVALID_FILE_ATTRIBUTES) {
        return 0;
    }
    if (GetFileAttributesW(donePath) != INVALID_FILE_ATTRIBUTES) {
        for (int k = 0; k < g_oldN; k++) g_oldBcd[k] = bcd_time(g_oldVol[k]);
        DeleteFileW(donePath);
        log_line(logPath, "[pswcks] refreshed existing ESP BCD timestamps after --activate\r\n");
    }

    int anyPending = 0;
    wchar_t vol[MAX_PATH];
    HANDLE hv = FindFirstVolumeW(vol, MAX_PATH);
    if (hv != INVALID_HANDLE_VALUE) {
        do {
            size_t vl = lstrlenW(vol);
            if (vl == 0 || vl > MAX_PATH - 96) continue;

            wchar_t pBoot[MAX_PATH + 96], pWim[MAX_PATH + 96];
            _snwprintf(pBoot, MAX_PATH + 96, L"%sEFI\\Microsoft\\Boot\\bootmgfw.efi", vol);
            _snwprintf(pWim,  MAX_PATH + 96, L"%ssources\\boot.wim", vol);

            /* Target ESP: has bootmgfw.efi and is NOT the Windows Setup USB stick */
            if (GetFileAttributesW(pBoot) != INVALID_FILE_ATTRIBUTES &&
                GetFileAttributesW(pWim)  == INVALID_FILE_ATTRIBUTES) {
                int oldIdx = -1;
                int skip = 0;
                for (int k = 0; k < g_oldN; k++) {
                    if (!lstrcmpiW(g_oldVol[k], vol)) { oldIdx = k; skip = (bcd_time(vol) == g_oldBcd[k]); break; }
                }
                if (skip) continue;   /* v1.1: an existing Windows that this Setup has not touched */

                int doneIdx = -1;
                for (int k = 0; k < g_doneN; k++)
                    if (!lstrcmpiW(g_doneVol[k], vol)) { doneIdx = k; break; }
                if (doneIdx >= 0 && g_doneElig[doneIdx] >= 0) continue;   /* already evaluated & synced */

                wchar_t winRoot[MAX_PATH] = L"";
                int probeHive = find_windows_root_on_same_disk(vol, winRoot, MAX_PATH) ? 1 : 0;
                if (probeHive && is_windows_setup_completed(winRoot) == 1) {
                    ULONGLONG bt = bcd_time(vol);
                    if (oldIdx >= 0) {
                        g_oldBcd[oldIdx] = bt;
                    } else if (g_oldN < PSW_MAX_OLD) {
                        lstrcpynW(g_oldVol[g_oldN], vol, MAX_PATH);
                        g_oldBcd[g_oldN] = bt;
                        g_oldN++;
                    }
                    char volA[128] = "", msg[320];
                    WideCharToMultiByte(CP_ACP, 0, vol, -1, volA, sizeof(volA) - 1, NULL, NULL);
                    _snprintf(msg, sizeof(msg), "[pswcks] skipping already-installed Windows ESP %s (State.ini=IMAGE_STATE_COMPLETE)\r\n", volA);
                    log_line(logPath, msg);
                    continue;
                }
                int elig = deploy_to_esp(vol, winRoot, cipBuf, cipLen, logPath, probeHive, 1);
                if (elig < 0) anyPending = 1;
                if (doneIdx >= 0) {
                    g_doneElig[doneIdx] = elig;
                } else if (g_doneN < PSW_MAX_OLD) {
                    lstrcpynW(g_doneVol[g_doneN], vol, MAX_PATH);
                    g_doneElig[g_doneN] = elig;
                    g_doneN++;
                }
            }
        } while (FindNextVolumeW(hv, vol, MAX_PATH));
        FindVolumeClose(hv);
    }
    return anyPending;
}

static LRESULT CALLBACK pswcks_watch_wndproc(HWND hwnd, UINT msg, WPARAM wp, LPARAM lp)
{
    if (msg == WM_QUERYENDSESSION) {
        if (g_watchCipBuf && g_watchCipLen > 0) {
            (void)scan_volumes_once(g_watchCipBuf, g_watchCipLen, g_watchLogPath);
            log_line(g_watchLogPath, "[pswcks] WM_QUERYENDSESSION flush complete\r\n");
        }
        return TRUE;
    }
    if (msg == WM_ENDSESSION) {
        if (wp && g_watchCipBuf && g_watchCipLen > 0) {
            (void)scan_volumes_once(g_watchCipBuf, g_watchCipLen, g_watchLogPath);
            log_line(g_watchLogPath, "[pswcks] WM_ENDSESSION flush complete\r\n");
        }
        InterlockedExchange(&g_stopWatch, 1);
        return 0;
    }
    return DefWindowProcW(hwnd, msg, wp, lp);
}

int WINAPI wWinMain(HINSTANCE hInst, HINSTANCE hPrev, LPWSTR lpCmdLine, int nShow)
{
    (void)hPrev; (void)nShow;
    enable_hive_privileges();

    wchar_t args[4][MAX_PATH];
    int argc = parse_args(lpCmdLine ? lpCmdLine : L"", args, 4);
    if (argc < 1) return 1;

    if (lstrcmpiW(args[0], L"--activate") == 0) {
        return run_activate_cks(argc, args);
    }

    int deployMode = (argc >= 4 && lstrcmpiW(args[0], L"--deploy") == 0);
    wchar_t srcRoot[MAX_PATH] = L"";
    lstrcpynW(srcRoot, deployMode ? args[1] : args[0], MAX_PATH);
    size_t srLen = lstrlenW(srcRoot);
    while (srLen > 0 && srcRoot[srLen - 1] == L'\\') srcRoot[--srLen] = 0;
    if (!srcRoot[0]) return 1;

    wchar_t logPath[MAX_PATH], cipSrc[MAX_PATH], runDir[MAX_PATH] = L"";
    /* v1.3.4: log into centralized PSWLOGS\run-N (X:\PSW\run-dir.txt) or <srcRoot>\PSWLOGS\ */
    HANDLE hRun = CreateFileW(L"X:\\PSW\\run-dir.txt", GENERIC_READ, FILE_SHARE_READ | FILE_SHARE_WRITE, NULL, OPEN_EXISTING, 0, NULL);
    if (hRun != INVALID_HANDLE_VALUE) {
        char rb[MAX_PATH] = ""; DWORD rr = 0;
        if (ReadFile(hRun, rb, sizeof(rb) - 1, &rr, NULL) && rr > 0) {
            rb[rr] = 0;
            while (rr > 0 && (rb[rr - 1] == '\r' || rb[rr - 1] == '\n' || rb[rr - 1] == ' ')) rb[--rr] = 0;
            MultiByteToWideChar(CP_ACP, 0, rb, -1, runDir, MAX_PATH);
        }
        CloseHandle(hRun);
    }
    if (!runDir[0]) _snwprintf(runDir, MAX_PATH, L"%s\\PSWLOGS", srcRoot);
    CreateDirectoryW(runDir, NULL);
    _snwprintf(logPath, MAX_PATH, L"%s\\psw-cks-sync.log", runDir);
    _snwprintf(cipSrc, MAX_PATH, L"%s\\PSW\\cks\\%s", srcRoot, kCipName);
    if (GetFileAttributesW(cipSrc) == INVALID_FILE_ATTRIBUTES)   /* v1.1: stick layout of v1.3-beta */
        _snwprintf(cipSrc, MAX_PATH, L"%s\\EFI\\Microsoft\\Boot\\CiPolicies\\Active\\%s", srcRoot, kCipName);

    /* Read signed .cip into RAM once at startup */
    HANDLE hf = CreateFileW(cipSrc, GENERIC_READ, FILE_SHARE_READ, NULL, OPEN_EXISTING, 0, NULL);
    if (hf == INVALID_HANDLE_VALUE) {
        log_line(logPath, "[pswcks] ERROR: source .cip not found\r\n");
        return 2;
    }
    DWORD cipLen = GetFileSize(hf, NULL);
    if (cipLen == INVALID_FILE_SIZE || cipLen == 0 || cipLen > 1024 * 1024) {
        CloseHandle(hf);
        log_line(logPath, "[pswcks] ERROR: invalid source .cip size\r\n");
        return 3;
    }
    BYTE *cipBuf = (BYTE *)HeapAlloc(GetProcessHeap(), 0, cipLen);
    DWORD rd = 0;
    if (!cipBuf || !ReadFile(hf, cipBuf, cipLen, &rd, NULL) || rd != cipLen) {
        CloseHandle(hf);
        log_line(logPath, "[pswcks] ERROR: failed reading source .cip\r\n");
        return 4;
    }
    CloseHandle(hf);

    if (deployMode) {
        wchar_t winRoot[MAX_PATH], espRoot[MAX_PATH];
        normalize_root_slash(args[2], winRoot, MAX_PATH);
        normalize_root_slash(args[3], espRoot, MAX_PATH);
        (void)deploy_to_esp(espRoot, winRoot, cipBuf, cipLen, logPath, 1, 0);
        return 0;
    }

    /* Hide empty 0-byte removable USB disks (e.g. empty card readers) for this WinPE session */
    hide_empty_usb_disks(logPath);

    char msg[512];
    _snprintf(msg, sizeof(msg), "[pswcks] %s started (cip=%lu bytes), watching volumes (250/500ms + shutdown flush)\r\n",
              PSW_RELEASE_VER, (unsigned long)cipLen);
    log_line(logPath, msg);

    /* v1.1: Windows installations that exist before Windows Setup writes anything - their ESP is only touched when
     * Setup rewrites its BCD (Setup reuses an existing ESP on the target disk) */
    {
        wchar_t vol[MAX_PATH];
        HANDLE hv = FindFirstVolumeW(vol, MAX_PATH);
        if (hv != INVALID_HANDLE_VALUE) {
            do {
                wchar_t pBoot[MAX_PATH + 96];
                size_t vl = lstrlenW(vol);
                if (vl == 0 || vl > MAX_PATH - 96 || g_oldN >= PSW_MAX_OLD) continue;
                _snwprintf(pBoot, MAX_PATH + 96, L"%sEFI\\Microsoft\\Boot\\bootmgfw.efi", vol);
                if (GetFileAttributesW(pBoot) == INVALID_FILE_ATTRIBUTES) continue;
                lstrcpynW(g_oldVol[g_oldN], vol, MAX_PATH);
                g_oldBcd[g_oldN] = bcd_time(vol);
                g_oldN++;
                char volA[128] = "";
                WideCharToMultiByte(CP_ACP, 0, vol, -1, volA, sizeof(volA) - 1, NULL, NULL);
                _snprintf(msg, sizeof(msg), "[pswcks] existing Windows ESP %s - left alone unless Setup rewrites its BCD\r\n", volA);
                log_line(logPath, msg);
            } while (FindNextVolumeW(hv, vol, MAX_PATH));
            FindVolumeClose(hv);
        }
    }

    g_watchCipBuf = cipBuf;
    g_watchCipLen = cipLen;
    g_watchLogPath = logPath;
    SetProcessShutdownParameters(0x3FF, SHUTDOWN_NORETRY);
    WNDCLASSW wc;
    ZeroMemory(&wc, sizeof(wc));
    wc.lpfnWndProc = pswcks_watch_wndproc;
    wc.hInstance = hInst;
    wc.lpszClassName = L"PSWCKS_WATCH_WND";
    RegisterClassW(&wc);
    HWND hWnd = CreateWindowExW(0, L"PSWCKS_WATCH_WND", L"", 0, 0, 0, 0, 0, NULL, NULL, hInst, NULL);

    while (!InterlockedCompareExchange(&g_stopWatch, 0, 0)) {
        int anyPending = scan_volumes_once(cipBuf, cipLen, logPath);
        DWORD waitMs = anyPending ? 250 : 500;
        if (hWnd) {
            DWORD wr = MsgWaitForMultipleObjects(0, NULL, FALSE, waitMs, QS_ALLINPUT);
            if (wr == WAIT_OBJECT_0) {
                MSG m;
                while (PeekMessageW(&m, NULL, 0, 0, PM_REMOVE)) {
                    if (m.message == WM_QUIT) { InterlockedExchange(&g_stopWatch, 1); break; }
                    TranslateMessage(&m);
                    DispatchMessageW(&m);
                }
            }
        } else {
            Sleep(waitMs);
        }
    }
    if (hWnd) DestroyWindow(hWnd);
    return 0;
}
