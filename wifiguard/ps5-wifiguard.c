/* ps5-wifiguard.exe v1.0 - PSWloader MediaTek Wi-Fi Warm-Reboot Guard Service.
 *
 * Coordinates with ps5nvmsi.sys (v0.9.12+):
 *  1. On clean reboot/shutdown (SERVICE_CONTROL_PRESHUTDOWN / SHUTDOWN): clears volatile
 *     Parameters\Volatile\MtkWifiAllowStart, sets SOFTWARE\PSWloader\WifiGuard\DisabledForReboot=1,
 *     and disables present MediaTek PCIe Wi-Fi (VEN_14C3&DEV_7961/7921/7922/7925/0608/0616) so
 *     mtkwl6ex.sys / mtkwecx.sys executes MiniportHaltEx cleanly before warm re-entry.
 *  2. During Windows boot loader (Ladeschnecke): ps5nvmsi holds MediaTek Wi-Fi quiet (BME=0, MSI=0,
 *     STATUS_DEVICE_NOT_READY) while MtkWifiAllowStart==0, even after a hard crash or power cut.
 *  3. ~12 s after Windows service startup (past boot loader, ps5btx, and bc250kmd init): sets volatile
 *     Parameters\Volatile\MtkWifiAllowStart=1 and automatically enables (if DisabledForReboot==1) or
 *     restarts (if deferred Code 10) MediaTek Wi-Fi so WLAN comes up cleanly without user action.
 *  4. On PS5 consoles without MediaTek PCIe Wi-Fi (e.g. Marvell 1B4B:2B56), exits cleanly with 0 RAM usage.
 *
 * Log: C:\ps5-work\wifiguard.log
 */
#define _WIN32_WINNT 0x0A00
#ifndef UNICODE
#define UNICODE
#endif
#ifndef _UNICODE
#define _UNICODE
#endif

#include <windows.h>
#include <initguid.h>
#include <devguid.h>
#include <setupapi.h>
#include <cfgmgr32.h>
#include <stdio.h>
#include <stdarg.h>
#include <wchar.h>

#ifndef DN_STARTED
#define DN_STARTED 0x00000008UL
#endif
#ifndef CM_PROB_FAILED_START
#define CM_PROB_FAILED_START 0x0000000AUL
#endif
#ifndef CM_PROB_DISABLED
#define CM_PROB_DISABLED 0x00000016UL
#endif

#define SVC_NAME        L"PSW-WifiGuard"
#define SVC_DISPLAY     L"PSWloader MediaTek Wi-Fi Warm-Reboot Guard"
#define NVMSI_VOL_KEY   L"SYSTEM\\CurrentControlSet\\Services\\ps5nvmsi\\Parameters\\Volatile"
#define GUARD_STATE_KEY L"SOFTWARE\\PSWloader\\WifiGuard"
#define BOOT_DELAY_MS   12000

static SERVICE_STATUS_HANDLE g_SvcHandle = NULL;
static SERVICE_STATUS        g_SvcStatus;
static HANDLE                g_StopEvent = NULL;
static volatile LONG         g_ShutdownHandled = 0;

static void logf_(const char *fmt, ...)
{
    CreateDirectoryW(L"C:\\ps5-work", NULL);
    FILE *f = _wfopen(L"C:\\ps5-work\\wifiguard.log", L"a");
    if (!f) return;
    SYSTEMTIME t;
    GetLocalTime(&t);
    fprintf(f, "%04u-%02u-%02u %02u:%02u:%02u.%03u ",
            t.wYear, t.wMonth, t.wDay, t.wHour, t.wMinute, t.wSecond, t.wMilliseconds);
    va_list a;
    va_start(a, fmt);
    vfprintf(f, fmt, a);
    va_end(a);
    fputc('\n', f);
    fclose(f);
}

static DWORD reg_get_dword(LPCWSTR subkey, LPCWSTR name, DWORD defVal)
{
    HKEY k = NULL;
    DWORD val = defVal, ty = 0, cb = sizeof(val);
    if (RegOpenKeyExW(HKEY_LOCAL_MACHINE, subkey, 0, KEY_QUERY_VALUE, &k) != ERROR_SUCCESS)
        return defVal;
    if (RegQueryValueExW(k, name, NULL, &ty, (LPBYTE)&val, &cb) != ERROR_SUCCESS || ty != REG_DWORD)
        val = defVal;
    RegCloseKey(k);
    return val;
}

static void reg_set_dword(LPCWSTR subkey, LPCWSTR name, DWORD val, DWORD options)
{
    HKEY k = NULL;
    if (RegCreateKeyExW(HKEY_LOCAL_MACHINE, subkey, 0, NULL, options, KEY_SET_VALUE, NULL, &k, NULL) == ERROR_SUCCESS) {
        RegSetValueExW(k, name, 0, REG_DWORD, (const BYTE *)&val, sizeof(val));
        RegCloseKey(k);
    }
}

static void set_allow_start(int allow)
{
    if (allow) {
        reg_set_dword(NVMSI_VOL_KEY, L"MtkWifiAllowStart", 1, REG_OPTION_VOLATILE);
    } else {
        HKEY k = NULL;
        if (RegOpenKeyExW(HKEY_LOCAL_MACHINE, NVMSI_VOL_KEY, 0, KEY_SET_VALUE, &k) == ERROR_SUCCESS) {
            RegDeleteValueW(k, L"MtkWifiAllowStart");
            RegCloseKey(k);
        }
    }
}

static int match_mtk_hwid(LPCWSTR multiSz, DWORD cchMax)
{
    static const LPCWSTR needles[] = {
        L"VEN_14C3&DEV_7961",
        L"VEN_14C3&DEV_7921",
        L"VEN_14C3&DEV_7922",
        L"VEN_14C3&DEV_7925",
        L"VEN_14C3&DEV_0608",
        L"VEN_14C3&DEV_0616"
    };
    LPCWSTR p = multiSz;
    while (p < multiSz + cchMax && *p) {
        WCHAR up[256];
        size_t len = wcslen(p);
        size_t i;
        for (i = 0; i < len && i < 255; i++)
            up[i] = (WCHAR)towupper(p[i]);
        up[i] = 0;
        for (size_t k = 0; k < sizeof(needles) / sizeof(needles[0]); k++) {
            if (wcsstr(up, needles[k]) != NULL) return 1;
        }
        p += len + 1;
    }
    return 0;
}

static int run_pnputil(LPCWSTR verb, LPCWSTR instanceId, DWORD timeoutMs)
{
    WCHAR sysDir[MAX_PATH];
    WCHAR cmd[1024];
    UINT n = GetSystemDirectoryW(sysDir, MAX_PATH);
    if (!n || n >= MAX_PATH) wcscpy(sysDir, L"C:\\Windows\\System32");
    _snwprintf(cmd, 1023, L"\"%ls\\pnputil.exe\" %ls \"%ls\"", sysDir, verb, instanceId);
    cmd[1023] = 0;

    STARTUPINFOW si;
    PROCESS_INFORMATION pi;
    ZeroMemory(&si, sizeof(si));
    ZeroMemory(&pi, sizeof(pi));
    si.cb = sizeof(si);
    si.dwFlags = STARTF_USESHOWWINDOW;
    si.wShowWindow = SW_HIDE;

    if (!CreateProcessW(NULL, cmd, NULL, NULL, FALSE, CREATE_NO_WINDOW, NULL, NULL, &si, &pi)) {
        logf_("pnputil %ls CreateProcess failed err=%lu", verb, GetLastError());
        return 0;
    }
    DWORD w = WaitForSingleObject(pi.hProcess, timeoutMs);
    DWORD exitCode = 999;
    if (w == WAIT_TIMEOUT) {
        TerminateProcess(pi.hProcess, 1);
        logf_("pnputil %ls timed out after %lu ms", verb, timeoutMs);
    } else {
        GetExitCodeProcess(pi.hProcess, &exitCode);
    }
    CloseHandle(pi.hThread);
    CloseHandle(pi.hProcess);
    logf_("pnputil %ls exit=%lu", verb, exitCode);
    return (w == WAIT_OBJECT_0 && exitCode == 0);
}

static BOOL setupdi_propchange(HDEVINFO hDevInfo, PSP_DEVINFO_DATA devInfo, DWORD stateChange, DWORD scope)
{
    SP_PROPCHANGE_PARAMS pcp;
    ZeroMemory(&pcp, sizeof(pcp));
    pcp.ClassInstallHeader.cbSize = sizeof(SP_CLASSINSTALL_HEADER);
    pcp.ClassInstallHeader.InstallFunction = DIF_PROPERTYCHANGE;
    pcp.StateChange = stateChange;
    pcp.Scope = scope;
    pcp.HwProfile = 0;
    if (!SetupDiSetClassInstallParamsW(hDevInfo, devInfo, &pcp.ClassInstallHeader, sizeof(pcp)))
        return FALSE;
    return SetupDiCallClassInstaller(DIF_PROPERTYCHANGE, hDevInfo, devInfo);
}

/* Returns number of matching present MediaTek PCIe Wi-Fi devices found. */
static int activate_mtk_wifi_postboot(void)
{
    set_allow_start(1);
    HDEVINFO h = SetupDiGetClassDevsW(&GUID_DEVCLASS_NET, L"PCI", NULL, DIGCF_PRESENT);
    if (h == INVALID_HANDLE_VALUE) {
        logf_("activate: SetupDiGetClassDevsW failed err=%lu", GetLastError());
        return 0;
    }

    int found = 0;
    SP_DEVINFO_DATA di;
    di.cbSize = sizeof(di);
    for (DWORD idx = 0; SetupDiEnumDeviceInfo(h, idx, &di); idx++) {
        WCHAR hwids[1024];
        ZeroMemory(hwids, sizeof(hwids));
        if (!SetupDiGetDeviceRegistryPropertyW(h, &di, SPDRP_HARDWAREID, NULL, (PBYTE)hwids, sizeof(hwids) - 4, NULL))
            continue;
        if (!match_mtk_hwid(hwids, 1020))
            continue;

        found++;
        WCHAR instId[256] = {0};
        SetupDiGetDeviceInstanceIdW(h, &di, instId, 255, NULL);

        ULONG dnSt = 0, dnProb = 0;
        CM_Get_DevNode_Status(&dnSt, &dnProb, di.DevInst, 0);
        DWORD disForReboot = reg_get_dword(GUARD_STATE_KEY, L"DisabledForReboot", 0);
        logf_("activate: found %ls st=0x%lx prob=%lu disForReboot=%lu", instId, dnSt, dnProb, disForReboot);

        if (dnProb == CM_PROB_DISABLED) {
            if (disForReboot == 0) {
                logf_("activate: device disabled manually by user (DisabledForReboot=0) - leaving disabled");
                continue;
            }
            ULONGLONG t0 = GetTickCount64();
            BOOL ok1 = setupdi_propchange(h, &di, DICS_ENABLE, DICS_FLAG_GLOBAL);
            BOOL ok2 = setupdi_propchange(h, &di, DICS_ENABLE, DICS_FLAG_CONFIGSPECIFIC);
            CM_Get_DevNode_Status(&dnSt, &dnProb, di.DevInst, 0);
            logf_("activate: SetupDi DICS_ENABLE ok=%d/%d -> st=0x%lx prob=%lu (%llu ms)",
                  (int)ok1, (int)ok2, dnSt, dnProb, GetTickCount64() - t0);
            if (dnProb == CM_PROB_DISABLED) {
                run_pnputil(L"/enable-device", instId, 10000);
                CM_Get_DevNode_Status(&dnSt, &dnProb, di.DevInst, 0);
            }
            if (dnProb != CM_PROB_DISABLED) {
                reg_set_dword(GUARD_STATE_KEY, L"DisabledForReboot", 0, REG_OPTION_NON_VOLATILE);
            }
        }

        CM_Get_DevNode_Status(&dnSt, &dnProb, di.DevInst, 0);
        if (!(dnSt & DN_STARTED) && dnProb != CM_PROB_DISABLED) {
            ULONGLONG t0 = GetTickCount64();
            BOOL ok = setupdi_propchange(h, &di, DICS_PROPCHANGE, DICS_FLAG_GLOBAL);
            Sleep(1500);
            CM_Get_DevNode_Status(&dnSt, &dnProb, di.DevInst, 0);
            logf_("activate: SetupDi DICS_PROPCHANGE ok=%d -> st=0x%lx prob=%lu (%llu ms)",
                  (int)ok, dnSt, dnProb, GetTickCount64() - t0);
            if (!(dnSt & DN_STARTED)) {
                run_pnputil(L"/restart-device", instId, 12000);
                Sleep(1500);
                CM_Get_DevNode_Status(&dnSt, &dnProb, di.DevInst, 0);
            }
        }

        for (int w = 0; w < 10 && !(dnSt & DN_STARTED) && dnProb != CM_PROB_DISABLED; w++) {
            Sleep(500);
            CM_Get_DevNode_Status(&dnSt, &dnProb, di.DevInst, 0);
        }
        logf_("activate: final %ls st=0x%lx prob=%lu started=%d",
              instId, dnSt, dnProb, (dnSt & DN_STARTED) ? 1 : 0);
    }

    SetupDiDestroyDeviceInfoList(h);
    return found;
}

static void deactivate_mtk_wifi_for_shutdown(const char *stage)
{
    ULONGLONG t0 = GetTickCount64();
    set_allow_start(0);

    HDEVINFO h = SetupDiGetClassDevsW(&GUID_DEVCLASS_NET, L"PCI", NULL, DIGCF_PRESENT);
    if (h == INVALID_HANDLE_VALUE) {
        logf_("%s: SetupDiGetClassDevsW failed err=%lu", stage, GetLastError());
        return;
    }

    SP_DEVINFO_DATA di;
    di.cbSize = sizeof(di);
    for (DWORD idx = 0; SetupDiEnumDeviceInfo(h, idx, &di); idx++) {
        WCHAR hwids[1024];
        ZeroMemory(hwids, sizeof(hwids));
        if (!SetupDiGetDeviceRegistryPropertyW(h, &di, SPDRP_HARDWAREID, NULL, (PBYTE)hwids, sizeof(hwids) - 4, NULL))
            continue;
        if (!match_mtk_hwid(hwids, 1020))
            continue;

        WCHAR instId[256] = {0};
        SetupDiGetDeviceInstanceIdW(h, &di, instId, 255, NULL);

        ULONG dnSt = 0, dnProb = 0;
        CM_Get_DevNode_Status(&dnSt, &dnProb, di.DevInst, 0);
        if (dnProb == CM_PROB_DISABLED) {
            logf_("%s: %ls already disabled (prob=22)", stage, instId);
            continue;
        }

        reg_set_dword(GUARD_STATE_KEY, L"DisabledForReboot", 1, REG_OPTION_NON_VOLATILE);
        BOOL ok = setupdi_propchange(h, &di, DICS_DISABLE, DICS_FLAG_GLOBAL);
        DWORD err = ok ? 0 : GetLastError();
        CM_Get_DevNode_Status(&dnSt, &dnProb, di.DevInst, 0);
        logf_("%s: SetupDi DICS_DISABLE %ls ok=%d err=%lu -> st=0x%lx prob=%lu (%llu ms)",
              stage, instId, (int)ok, err, dnSt, dnProb, GetTickCount64() - t0);

        if (dnProb != CM_PROB_DISABLED) {
            run_pnputil(L"/disable-device", instId, 6000);
            CM_Get_DevNode_Status(&dnSt, &dnProb, di.DevInst, 0);
            logf_("%s: after pnputil /disable-device -> st=0x%lx prob=%lu (%llu ms)",
                  stage, dnSt, dnProb, GetTickCount64() - t0);
        }
    }

    SetupDiDestroyDeviceInfoList(h);
}

static void report_svc_status(DWORD state, DWORD exitCode, DWORD waitHint)
{
    static DWORD checkPoint = 1;
    g_SvcStatus.dwCurrentState = state;
    g_SvcStatus.dwWin32ExitCode = exitCode;
    g_SvcStatus.dwWaitHint = waitHint;
    if (state == SERVICE_START_PENDING)
        g_SvcStatus.dwControlsAccepted = 0;
    else
        g_SvcStatus.dwControlsAccepted = SERVICE_ACCEPT_STOP | SERVICE_ACCEPT_PRESHUTDOWN | SERVICE_ACCEPT_SHUTDOWN;
    if (state == SERVICE_RUNNING || state == SERVICE_STOPPED)
        g_SvcStatus.dwCheckPoint = 0;
    else
        g_SvcStatus.dwCheckPoint = checkPoint++;
    if (g_SvcHandle)
        SetServiceStatus(g_SvcHandle, &g_SvcStatus);
}

static DWORD WINAPI SvcCtrlHandler(DWORD dwControl, DWORD dwEventType, LPVOID lpEventData, LPVOID lpContext)
{
    (void)dwEventType;
    (void)lpEventData;
    (void)lpContext;

    switch (dwControl) {
    case SERVICE_CONTROL_PRESHUTDOWN:
    case SERVICE_CONTROL_SHUTDOWN:
        report_svc_status(SERVICE_STOP_PENDING, NO_ERROR, 15000);
        if (InterlockedCompareExchange(&g_ShutdownHandled, 1, 0) == 0) {
            deactivate_mtk_wifi_for_shutdown(dwControl == SERVICE_CONTROL_PRESHUTDOWN ? "preshutdown" : "shutdown");
        }
        if (g_StopEvent) SetEvent(g_StopEvent);
        return NO_ERROR;

    case SERVICE_CONTROL_STOP:
        report_svc_status(SERVICE_STOP_PENDING, NO_ERROR, 5000);
        if (g_StopEvent) SetEvent(g_StopEvent);
        return NO_ERROR;

    case SERVICE_CONTROL_INTERROGATE:
        return NO_ERROR;

    default:
        return ERROR_CALL_NOT_IMPLEMENTED;
    }
}

static DWORD WINAPI WorkerThread(LPVOID param)
{
    (void)param;
    DWORD setup = reg_get_dword(L"SYSTEM\\Setup", L"SystemSetupInProgress", 0);
    DWORD oobe  = reg_get_dword(L"SYSTEM\\Setup", L"OOBEInProgress", 0);
    logf_("worker: waiting %d ms post-boot settle before enabling MediaTek Wi-Fi (setup=%lu oobe=%lu)",
          BOOT_DELAY_MS, (unsigned long)setup, (unsigned long)oobe);
    if (WaitForSingleObject(g_StopEvent, BOOT_DELAY_MS) == WAIT_OBJECT_0) {
        logf_("worker: stop signalled during boot delay");
        return 0;
    }

    int found = activate_mtk_wifi_postboot();
    if (found == 0) {
        logf_("worker: no MediaTek PCIe Wi-Fi present on this console - exiting cleanly");
        if (g_StopEvent) SetEvent(g_StopEvent);
        return 0;
    }

    WaitForSingleObject(g_StopEvent, INFINITE);
    return 0;
}

static VOID WINAPI SvcMain(DWORD dwArgc, LPWSTR *lpszArgv)
{
    (void)dwArgc;
    (void)lpszArgv;

    ZeroMemory(&g_SvcStatus, sizeof(g_SvcStatus));
    g_SvcStatus.dwServiceType = SERVICE_WIN32_OWN_PROCESS;
    g_ShutdownHandled = 0;

    g_SvcHandle = RegisterServiceCtrlHandlerExW(SVC_NAME, SvcCtrlHandler, NULL);
    if (!g_SvcHandle) return;

    report_svc_status(SERVICE_START_PENDING, NO_ERROR, 3000);
    g_StopEvent = CreateEventW(NULL, TRUE, FALSE, NULL);
    if (!g_StopEvent) {
        report_svc_status(SERVICE_STOPPED, GetLastError(), 0);
        return;
    }

    report_svc_status(SERVICE_RUNNING, NO_ERROR, 0);
    HANDLE hThread = CreateThread(NULL, 0, WorkerThread, NULL, 0, NULL);
    if (hThread) {
        WaitForSingleObject(hThread, INFINITE);
        CloseHandle(hThread);
    } else {
        WaitForSingleObject(g_StopEvent, INFINITE);
    }

    CloseHandle(g_StopEvent);
    g_StopEvent = NULL;
    report_svc_status(SERVICE_STOPPED, NO_ERROR, 0);
}

static int install_service(void)
{
    WCHAR exePath[MAX_PATH];
    WCHAR quoted[MAX_PATH + 8];
    DWORD n = GetModuleFileNameW(NULL, exePath, MAX_PATH);
    if (!n || n >= MAX_PATH) return 1;
    _snwprintf(quoted, MAX_PATH + 7, L"\"%ls\"", exePath);
    quoted[MAX_PATH + 7] = 0;

    SC_HANDLE scm = OpenSCManagerW(NULL, NULL, SC_MANAGER_ALL_ACCESS);
    if (!scm) {
        logf_("install: OpenSCManagerW failed err=%lu", GetLastError());
        return 1;
    }

    SC_HANDLE svc = OpenServiceW(scm, SVC_NAME, SERVICE_ALL_ACCESS);
    if (svc) {
        ChangeServiceConfigW(svc, SERVICE_WIN32_OWN_PROCESS, SERVICE_AUTO_START, SERVICE_ERROR_NORMAL,
                             quoted, NULL, NULL, NULL, NULL, NULL, SVC_DISPLAY);
    } else {
        svc = CreateServiceW(scm, SVC_NAME, SVC_DISPLAY, SERVICE_ALL_ACCESS,
                             SERVICE_WIN32_OWN_PROCESS, SERVICE_AUTO_START, SERVICE_ERROR_NORMAL,
                             quoted, NULL, NULL, NULL, NULL, NULL);
        if (!svc) {
            logf_("install: CreateServiceW failed err=%lu", GetLastError());
            CloseServiceHandle(scm);
            return 1;
        }
    }

    SERVICE_PRESHUTDOWN_INFO psi;
    psi.dwPreshutdownTimeout = 15000;
    ChangeServiceConfig2W(svc, SERVICE_CONFIG_PRESHUTDOWN_INFO, &psi);

    SERVICE_DESCRIPTIONW desc;
    desc.lpDescription = (LPWSTR)L"Cleanly unloads PS5 MediaTek PCIe Wi-Fi before warm reboots and activates it post-boot.";
    ChangeServiceConfig2W(svc, SERVICE_CONFIG_DESCRIPTION, &desc);

    SERVICE_STATUS_PROCESS ssp;
    DWORD bytesNeeded = 0;
    if (QueryServiceStatusEx(svc, SC_STATUS_PROCESS_INFO, (LPBYTE)&ssp, sizeof(ssp), &bytesNeeded)) {
        if (ssp.dwCurrentState == SERVICE_STOPPED) {
            StartServiceW(svc, 0, NULL);
        }
    }

    CloseServiceHandle(svc);
    CloseServiceHandle(scm);
    logf_("install: %ls installed and configured (%ls)", SVC_NAME, quoted);
    return 0;
}

int wmain(int argc, wchar_t **argv)
{
    if (argc >= 2) {
        if (_wcsicmp(argv[1], L"--install") == 0)
            return install_service();
        if (_wcsicmp(argv[1], L"--once") == 0) {
            logf_("--once: post-boot fallback invoked");
            activate_mtk_wifi_postboot();
            return 0;
        }
        if (_wcsicmp(argv[1], L"--pre-reboot") == 0) {
            logf_("--pre-reboot: manual pre-reboot unload invoked");
            deactivate_mtk_wifi_for_shutdown("pre-reboot");
            return 0;
        }
    }

    SERVICE_TABLE_ENTRYW dispatchTable[] = {
        { (LPWSTR)SVC_NAME, SvcMain },
        { NULL, NULL }
    };
    if (!StartServiceCtrlDispatcherW(dispatchTable)) {
        DWORD err = GetLastError();
        if (err == ERROR_FAILED_SERVICE_CONTROLLER_CONNECT) {
            wprintf(L"PSW-WifiGuard v1.0 (use --install, --once, or --pre-reboot)\n");
            return 0;
        }
        return (int)err;
    }
    return 0;
}
