/* SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
 * pswsvc.c - Entry point & reboot watchdog for the modular WinPE helper.
 * Modules: pswsvc_usb.c, pswsvc_nvme.c, pswsvc_wim.c, pswsvc_diag.c, pswsvc_logic.h
 */
#include "pswsvc_common.h"

/* GUID_DEVINTERFACE_USB_HUB {F18A0E88-C30C-11D0-8815-00A0C906BED8} */
const GUID PswHubIf = { 0xf18a0e88, 0xc30c, 0x11d0, { 0x88, 0x15, 0x00, 0xa0, 0xc9, 0x06, 0xbe, 0xd8 } };
const GUID PswDiskIf = { 0x53f56307, 0xb6bf, 0x11d0, { 0x94, 0xf2, 0x00, 0xa0, 0xc9, 0x1e, 0xfb, 0x8b } };

BOOL WINAPI reboot_ctrl_ignore(DWORD ctrlType)
{
    (void)ctrlType;
    return TRUE;
}


static void reboot_log(FILE *rf, const wchar_t *fmt, ...)
{
    if (!rf) return;
    SYSTEMTIME st; GetLocalTime(&st);
    fwprintf(rf, L"%02u:%02u:%02u.%03u ", st.wHour, st.wMinute, st.wSecond, st.wMilliseconds);
    va_list ap; va_start(ap, fmt);
    vfwprintf(rf, fmt, ap);
    va_end(ap);
    fputwc(L'\n', rf);
    fflush(rf);
}

static void kill_winpe_setup_procs(FILE *rf)
{
    HANDLE snap = CreateToolhelp32Snapshot(TH32CS_SNAPPROCESS, 0);
    if (snap == INVALID_HANDLE_VALUE) { reboot_log(rf, L"snapshot failed err=%lu", GetLastError()); return; }
    PROCESSENTRY32W pe; ZeroMemory(&pe, sizeof pe); pe.dwSize = sizeof pe;
    if (Process32FirstW(snap, &pe)) {
        do {
            if (!_wcsicmp(pe.szExeFile, L"SetupHost.exe") ||
                !_wcsicmp(pe.szExeFile, L"SetupPrep.exe") ||
                !_wcsicmp(pe.szExeFile, L"setup.exe")) {
                HANDLE hp = OpenProcess(PROCESS_TERMINATE, FALSE, pe.th32ProcessID);
                if (hp) {
                    BOOL ok = TerminateProcess(hp, 0);
                    reboot_log(rf, L"terminate %ls pid=%lu ok=%d err=%lu", pe.szExeFile, pe.th32ProcessID, (int)ok, ok ? 0UL : GetLastError());
                    CloseHandle(hp);
                }
            }
        } while (Process32NextW(snap, &pe));
    }
    CloseHandle(snap);
}

int wmain(int argc, wchar_t **argv)
{
    if ((argc == 2 || argc == 3) && !_wcsicmp(argv[1], L"probedrives")) return probedrives(argc == 3 ? argv[2][0] : 0);
    if ((argc == 2 || argc == 3) && !_wcsicmp(argv[1], L"sysinfo")) return sysinfo(argc == 3 ? argv[2][0] : 0);
    if ((argc == 3 || argc == 4) && !_wcsicmp(argv[1], L"supportzip")) return supportzip(argv[2][0], argc == 4 ? argv[3][0] : 0);
    if (argc == 5 && !_wcsicmp(argv[1], L"nvmewatch")) return nvmewatch(argv[2], argv[3], argv[4]);   /* v2.1 */
    if ((argc >= 2 && argc <= 4) && !_wcsicmp(argv[1], L"xhcimsi")) {   /* v1.15 / v1.4-beta-r3 */
        wchar_t letter = 0;
        int bot_only = 0;
        for (int a = 2; a < argc; a++) {
            if (!_wcsicmp(argv[a], L"--bot-only")) bot_only = 1;
            else if (argv[a][0] && !argv[a][1]) letter = argv[a][0];
        }
        return xhcimsi(letter, bot_only);
    }
    if (argc == 3 && !_wcsicmp(argv[1], L"usb2lpm")) return usb2lpm(argv[2][0]);   /* v1.15 */
    if (argc == 3 && !_wcsicmp(argv[1], L"filterwim")) return filterwim(argv[2][0]);   /* v1.16 */
    if (argc == 3 && !_wcsicmp(argv[1], L"checkcks")) return checkcks(argv[2][0]);   /* v1.4-PRE1-rev1 */
    if ((argc == 3 || argc == 4) && !_wcsicmp(argv[1], L"usbbot")) return usbbot_offline(argv[2], argc == 4 ? argv[3][0] : 0);   /* v1.4-PRE1.2 */
    if (argc == 2 && !_wcsicmp(argv[1], L"shutdown")) return do_shutdown();   /* v1.4-PRE1-rev1 */
    if (argc == 3 && !_wcsicmp(argv[1], L"addcert")) return addcert(argv[2]);   /* v2.0 */
    if (argc == 4 && !_wcsicmp(argv[1], L"nvmeinit")) return nvmeinit(argv[2], argv[3]);   /* v2.0 */
    if (argc == 2 && !_wcsicmp(argv[1], L"checkts")) return is_testsigning_on() ? 0 : 577;   /* r6.2.25: instant testsigning gate */
    if (argc == 3 && !_wcsicmp(argv[1], L"switchstick")) return switchstick(argv[2][0]);   /* r6.2.25: UAS installer stick -> BOT */
    if (argc == 2 && !_wcsicmp(argv[1], L"hidetestmode")) return hidetestmode();   /* v1.8 */
    if (argc == 4 && !_wcsicmp(argv[1], L"patchmui")) return patchmui(argv[2], argv[3]);   /* v1.9 */
    if (argc == 3 && !_wcsicmp(argv[1], L"stickdisk")) {   /* r6.2.23: resolve PhysicalDrive number without starting vds.exe */
        wchar_t vol[16]; swprintf(vol, 16, L"\\\\.\\%lc:", towupper(argv[2][0]));
        long n = disk_number(vol);
        if (n < 0) return 1;
        wprintf(L"%ld\n", n);
        return 0;
    }
    if (argc == 3 && !_wcsicmp(argv[1], L"counttargets")) return counttargets(argv[2][0]);
    if (argc >= 2 && !_wcsicmp(argv[1], L"usbreset")) {
        int deep = 0; wchar_t sl = 0;
        for (int a = 2; a < argc; a++) {
            if (!_wcsicmp(argv[a], L"--deep")) deep = 1;
            else if (!sl && argv[a][0]) sl = argv[a][0];
        }
        return usbreset(deep, sl);
    }
    if (argc == 3 && !_wcsicmp(argv[1], L"keepawake")) {   /* v1.7 */
        wchar_t *e = NULL; long n = wcstol(argv[2], &e, 10);
        if (!e || *e || n < 0) { fwprintf(stderr, L"pswsvc keepawake: <disk> must be a disk number\n"); return 87; }
        return keepawake(n);
    }
    if ((argc == 2 || argc == 3) && !_wcsicmp(argv[1], L"spawnreboot")) {   /* r6.2.25: truly detached reboot process (0 inherited handles -> RunSynchronous never deadlocks) */
        wchar_t self[MAX_PATH] = L"";
        if (!GetModuleFileNameW(NULL, self, MAX_PATH)) return 1;
        wchar_t cmd[MAX_PATH + 64];
        if (argc == 3 && argv[2][0]) swprintf(cmd, MAX_PATH + 64, L"\"%ls\" reboot %lc", self, towupper(argv[2][0]));
        else swprintf(cmd, MAX_PATH + 64, L"\"%ls\" reboot", self);
        STARTUPINFOW si; PROCESS_INFORMATION pi;
        ZeroMemory(&si, sizeof si); ZeroMemory(&pi, sizeof pi);
        si.cb = sizeof si;
        BOOL ok = CreateProcessW(self, cmd, NULL, NULL, FALSE,
                                 DETACHED_PROCESS | CREATE_NEW_PROCESS_GROUP | CREATE_NO_WINDOW,
                                 NULL, L"X:\\", &si, &pi);
        if (ok) { CloseHandle(pi.hThread); CloseHandle(pi.hProcess); }
        wprintf(L"pswsvc spawnreboot: %ls (err=%lu)\n", ok ? L"ok" : L"FAILED", ok ? 0UL : GetLastError());
        return ok ? 0 : 1;
    }
    if ((argc == 2 || argc == 3) && !_wcsicmp(argv[1], L"reboot")) {   /* v1.4-beta-r2: persistent psw-reboot.log + SetupHost kill + flush stick only + direct NtShutdownSystem(Reboot) */
        wchar_t drv = (argc == 3 && argv[2][0]) ? towupper(argv[2][0]) : 0;
        wchar_t rlog_path[MAX_PATH] = L"X:\\PSW\\psw-reboot.log";
        {
            FILE *rdf = _wfopen(L"X:\\PSW\\run-dir.txt", L"rb");
            if (rdf) {
                char line[MAX_PATH] = "";
                if (fgets(line, MAX_PATH, rdf)) {
                    size_t l = strlen(line);
                    while (l > 0 && (line[l - 1] == '\r' || line[l - 1] == '\n' || line[l - 1] == ' ')) line[--l] = 0;
                    if (line[0]) {
                        wchar_t wd[MAX_PATH] = L"";
                        MultiByteToWideChar(CP_ACP, 0, line, -1, wd, MAX_PATH);
                        if (wd[0]) swprintf(rlog_path, MAX_PATH, L"%ls\\psw-reboot.log", wd);
                    }
                }
                fclose(rdf);
            }
        }
        FILE *rf = _wfopen(rlog_path, L"a");
        if (!rf) rf = _wfopen(L"X:\\PSW\\psw-reboot.log", L"a");
        reboot_log(rf, L"reboot helper start drv=%lc", drv ? drv : L'-');

        SetConsoleCtrlHandler(reboot_ctrl_ignore, TRUE);
        SetProcessShutdownParameters(0x100, SHUTDOWN_NORETRY);
        HANDLE tok = NULL;
        DWORD priv_err = 0;
        if (OpenProcessToken(GetCurrentProcess(), TOKEN_ADJUST_PRIVILEGES | TOKEN_QUERY, &tok)) {
            TOKEN_PRIVILEGES tp; ZeroMemory(&tp, sizeof tp);
            if (LookupPrivilegeValueW(NULL, SE_SHUTDOWN_NAME, &tp.Privileges[0].Luid)) {
                tp.PrivilegeCount = 1;
                tp.Privileges[0].Attributes = SE_PRIVILEGE_ENABLED;
                AdjustTokenPrivileges(tok, FALSE, &tp, 0, NULL, NULL);
                priv_err = GetLastError();
            } else priv_err = GetLastError();
            CloseHandle(tok);
        } else priv_err = GetLastError();
        reboot_log(rf, L"SeShutdownPrivilege err=%lu", priv_err);

        Sleep(1000);   /* allow psw-drivers.cmd (RunSynchronous) to flush logs and exit cleanly */
        kill_winpe_setup_procs(rf);
        if (drv) flush_volume_letter(drv);
        reboot_log(rf, L"calling NtShutdownSystem(ShutdownReboot) directly");
        if (rf) { fclose(rf); rf = NULL; }
        if (drv) flush_volume_letter(drv);

        typedef LONG (NTAPI *PFN_NtShutdownSystem)(ULONG Action);
        HMODULE ntdll = GetModuleHandleW(L"ntdll.dll");
        PFN_NtShutdownSystem fn = ntdll ? (PFN_NtShutdownSystem)GetProcAddress(ntdll, "NtShutdownSystem") : NULL;
        LONG st = fn ? fn(1 /* ShutdownReboot */) : -1;

        rf = _wfopen(rlog_path, L"a");
        reboot_log(rf, L"NtShutdownSystem(Reboot) returned 0x%08lX -> running Win32 fallbacks", (unsigned long)st);
        if (rf) { fclose(rf); rf = NULL; }
        if (drv) flush_volume_letter(drv);

        BOOL ok = InitiateSystemShutdownExW(NULL, NULL, 0, TRUE, TRUE, 0);
        if (!ok) ok = ExitWindowsEx(EWX_REBOOT | EWX_FORCE | EWX_FORCEIFHUNG, 0);
        if (!ok) {
            wchar_t wpe[] = L"X:\\Windows\\System32\\wpeutil.exe reboot";
            STARTUPINFOW si; PROCESS_INFORMATION pi;
            ZeroMemory(&si, sizeof si); ZeroMemory(&pi, sizeof pi);
            si.cb = sizeof si;
            if (CreateProcessW(L"X:\\Windows\\System32\\wpeutil.exe", wpe, NULL, NULL, FALSE,
                               DETACHED_PROCESS | CREATE_NEW_PROCESS_GROUP | CREATE_NO_WINDOW,
                               NULL, L"X:\\", &si, &pi)) {
                CloseHandle(pi.hThread); CloseHandle(pi.hProcess);
                ok = TRUE;
            }
        }
        Sleep(2000);
        if (fn) fn(1 /* ShutdownReboot */);
        return ok ? 0 : 1;
    }
    if (argc == 3 && !_wcsicmp(argv[1], L"prepusb")) {   /* v1.4 */
        wchar_t *e = NULL; long n = wcstol(argv[2], &e, 10);
        if (!e || *e) n = -1;
        return prepusb(n);
    }
    if (argc == 3 && !_wcsicmp(argv[1], L"usbwatch")) {   /* v1.12 */
        wchar_t *e = NULL; long n = wcstol(argv[2], &e, 10);
        if (!e || *e) n = -1;
        return usbwatch(n);
    }
    if (argc == 3 && !_wcsicmp(argv[1], L"usbcycle")) {   /* v1.5 */
        wchar_t *e = NULL; long n = wcstol(argv[2], &e, 10);
        if (!e || *e || n < 0) { fwprintf(stderr, L"pswsvc usbcycle: <stick> must be a disk number\n"); return 87; }
        return usbcycle(n);
    }
    if (argc == 4 && !_wcsicmp(argv[1], L"diskcheck")) {   /* v1.4 */
        wchar_t path[64]; swprintf(path, 64, L"\\\\.\\PhysicalDrive%ls", argv[2]);
        HANDLE h = CreateFileW(path, GENERIC_READ, FILE_SHARE_READ | FILE_SHARE_WRITE, NULL, OPEN_EXISTING, 0, NULL);   /* read access for GET_LENGTH_INFO; no data is read */
        if (h == INVALID_HANDLE_VALUE) h = CreateFileW(path, 0, FILE_SHARE_READ | FILE_SHARE_WRITE, NULL, OPEN_EXISTING, 0, NULL);
        if (h == INVALID_HANDLE_VALUE) { wprintf(L"pswsvc diskcheck: %ls open error %lu\n", path, GetLastError()); return 2; }
        STORAGE_PROPERTY_QUERY q; ZeroMemory(&q, sizeof q); q.PropertyId = StorageDeviceProperty; q.QueryType = PropertyStandardQuery;
        BYTE buf[1024]; DWORD n = 0; char model[300] = ""; int nvme = 1;   /* v1.10: unknown bus = refused like the internal disk */
        if (DeviceIoControl(h, IOCTL_STORAGE_QUERY_PROPERTY, &q, sizeof q, buf, sizeof buf, &n, NULL) && n >= sizeof(STORAGE_DEVICE_DESCRIPTOR)) {
            STORAGE_DEVICE_DESCRIPTOR *d = (STORAGE_DEVICE_DESCRIPTOR *)buf;
            nvme = d->BusType == BusTypeNvme;   /* v1.10: the internal M.2 is the only NVMe-bus disk (USB NVMe reports BusTypeUsb), any vendor */
            if (d->VendorIdOffset && d->VendorIdOffset < n) { strncat(model, (char *)buf + d->VendorIdOffset, 120); strcat(model, " "); }
            if (d->ProductIdOffset && d->ProductIdOffset < n) strncat(model, (char *)buf + d->ProductIdOffset, 120);
        }
        GET_LENGTH_INFORMATION li; ZeroMemory(&li, sizeof li);
        BOOL lok = DeviceIoControl(h, IOCTL_DISK_GET_LENGTH_INFO, NULL, 0, &li, sizeof li, &n, NULL);
        CloseHandle(h);
        char want[200]; WideCharToMultiByte(CP_ACP, 0, argv[3], -1, want, sizeof want, NULL, NULL);
        char um[300], uw[200]; strcpy(um, model); strcpy(uw, want); CharUpperA(um); CharUpperA(uw);
        int has = strstr(um, uw) != NULL, sd = nvme || strstr(um, "SANDISK") || strstr(um, "OPTIMUS");
        unsigned long long sz = lok ? (unsigned long long)li.Length.QuadPart : 0;
        int ok = has && !sd && sz > 0;
        wprintf(L"pswsvc diskcheck: disk %ls model '%hs' size %llu -> %s\n", argv[2], model, sz, ok ? "OK" : "REFUSED");
        return ok ? 0 : 1;
    }
    if (argc == 3 && !_wcsicmp(argv[1], L"stop")) {   /* v1.3 */
        SC_HANDLE m = OpenSCManagerW(NULL, NULL, SC_MANAGER_CONNECT);
        SC_HANDLE s = m ? OpenServiceW(m, argv[2], SERVICE_STOP | SERVICE_QUERY_STATUS) : NULL;
        if (!s) { DWORD e = GetLastError(); wprintf(L"pswsvc: stop %ls: open error %lu\n", argv[2], e); if (m) CloseServiceHandle(m); return (int)e; }
        SERVICE_STATUS st = {0}; DWORD rc = 0;
        if (!ControlService(s, SERVICE_CONTROL_STOP, &st)) { rc = GetLastError(); if (rc == ERROR_SERVICE_NOT_ACTIVE) rc = 0; }
        for (int i = 0; i < 40 && QueryServiceStatus(s, &st) && st.dwCurrentState != SERVICE_STOPPED; i++) Sleep(250);
        wprintf(L"pswsvc: stop %ls: %s (error %lu, state %lu)\n", argv[2], rc ? "FAILED" : "ok", rc, st.dwCurrentState);
        CloseServiceHandle(s); CloseServiceHandle(m); return (int)rc;
    }
    if (argc != 4 || _wcsicmp(argv[1], L"start")) { fwprintf(stderr, L"usage: pswsvc start <name> <path.sys> | pswsvc usbreset | pswsvc usbcycle <stick> | pswsvc keepawake <disk> | pswsvc stop <name> | pswsvc diskcheck <n> <text> | pswsvc hidetestmode | pswsvc patchmui <in> <out>\n"); return 87; }
    SC_HANDLE scm = OpenSCManagerW(NULL, NULL, SC_MANAGER_ALL_ACCESS);
    if (!scm) { DWORD e = GetLastError(); wprintf(L"pswsvc: OpenSCManager error %lu\n", e); return (int)e; }
    SC_HANDLE s = CreateServiceW(scm, argv[2], argv[2], SERVICE_ALL_ACCESS, SERVICE_KERNEL_DRIVER, SERVICE_DEMAND_START,
                                 SERVICE_ERROR_NORMAL, argv[3], NULL, NULL, NULL, NULL, NULL);
    if (!s && GetLastError() == ERROR_SERVICE_EXISTS) {
        s = OpenServiceW(scm, argv[2], SERVICE_ALL_ACCESS);
        if (s && !ChangeServiceConfigW(s, SERVICE_KERNEL_DRIVER, SERVICE_DEMAND_START, SERVICE_ERROR_NORMAL, argv[3],
                                       NULL, NULL, NULL, NULL, NULL, NULL))
            wprintf(L"pswsvc: ChangeServiceConfig error %lu (continuing)\n", GetLastError());
    }
    if (!s) { DWORD e = GetLastError(); wprintf(L"pswsvc: create/open %ls error %lu\n", argv[2], e); CloseServiceHandle(scm); return (int)e; }
    DWORD rc = 0;
    if (!StartServiceW(s, 0, NULL)) { rc = GetLastError(); if (rc == ERROR_SERVICE_ALREADY_RUNNING) rc = 0; }
    SERVICE_STATUS st = {0};
    QueryServiceStatus(s, &st);
    wprintf(L"pswsvc: %ls start %s (error %lu, state %lu)\n", argv[2], rc ? "FAILED" : "ok", rc, st.dwCurrentState);
    CloseServiceHandle(s); CloseServiceHandle(scm);
    return (int)rc;
}
