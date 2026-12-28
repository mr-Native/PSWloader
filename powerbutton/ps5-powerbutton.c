/* ps5-powerbutton.exe v1.3 - user-mode listener for the PS5 power button (ps5pwr v1.33+).
 * Gestures:
 *   - 1x short press (<2 s)              -> clean Windows reboot (Global\Ps5PowerButton)
 *   - hold >= 2 s (auto, without release)-> clean Windows shutdown (Global\Ps5PowerButtonHold)
 *   - 3x short press within 5 s          -> blind display rescue (Global\Ps5PowerButtonLong -> abort pending shutdown, atomic native registry rescue + BootLoopGuard clear, then PSWDisplay.ps1 -Mode Rescue)
 *   - 5x short press within 5 s          -> reboot into UEFI Boot Manager (Global\Ps5PowerButtonBootMgr -> shutdown /r /fw /t 0)
 * Runs as SYSTEM (scheduled task PSW-PowerButton, at startup). Single instance (Global\Ps5PowerButtonListener).
 * Log: C:\ps5-work\powerbutton.log. Kill switch stays in the driver (ps5pwr\Parameters\EnablePowerButton=0). */
#include <windows.h>
#include <stdio.h>

static void logf_(const char *fmt, ...)
{
    CreateDirectoryA("C:\\ps5-work", NULL);
    FILE *f = fopen("C:\\ps5-work\\powerbutton.log", "a"); if (!f) return;
    SYSTEMTIME t; GetLocalTime(&t);
    fprintf(f, "%04u-%02u-%02u %02u:%02u:%02u.%03u ", t.wYear, t.wMonth, t.wDay, t.wHour, t.wMinute, t.wSecond, t.wMilliseconds);
    va_list a; va_start(a, fmt); vfprintf(f, fmt, a); va_end(a); fputc('\n', f); fclose(f);
}

static int enable_shutdown_privilege(void)
{
    HANDLE tok; TOKEN_PRIVILEGES tp = {0};
    if (!OpenProcessToken(GetCurrentProcess(), TOKEN_ADJUST_PRIVILEGES | TOKEN_QUERY, &tok)) return 0;
    LookupPrivilegeValueA(NULL, SE_SHUTDOWN_NAME, &tp.Privileges[0].Luid);
    tp.PrivilegeCount = 1; tp.Privileges[0].Attributes = SE_PRIVILEGE_ENABLED;
    BOOL ok = AdjustTokenPrivileges(tok, FALSE, &tp, 0, NULL, NULL) && GetLastError() == ERROR_SUCCESS;
    CloseHandle(tok); return ok;
}

static void rescue_logf_(const char *fmt, ...)
{
    CreateDirectoryA("C:\\ps5-work", NULL);
    FILE *f = fopen("C:\\ps5-work\\display-rescue.log", "a"); if (!f) return;
    SYSTEMTIME t; GetLocalTime(&t);
    fprintf(f, "%04u-%02u-%02u %02u:%02u:%02u ", t.wYear, t.wMonth, t.wDay, t.wHour, t.wMinute, t.wSecond);
    va_list a; va_start(a, fmt); vfprintf(f, fmt, a); va_end(a); fputc('\n', f); fclose(f);
}

static int reg_get_dword(const char *subkey, const char *name, DWORD *out)
{
    HKEY k; DWORD ty = 0, cb = sizeof(*out);
    if (RegOpenKeyExA(HKEY_LOCAL_MACHINE, subkey, 0, KEY_QUERY_VALUE, &k) != ERROR_SUCCESS) return 0;
    LONG r = RegQueryValueExA(k, name, NULL, &ty, (LPBYTE)out, &cb);
    RegCloseKey(k);
    return (r == ERROR_SUCCESS && ty == REG_DWORD);
}

static void reg_set_dword(const char *subkey, const char *name, DWORD val)
{
    HKEY k;
    if (RegCreateKeyExA(HKEY_LOCAL_MACHINE, subkey, 0, NULL, 0, KEY_SET_VALUE, NULL, &k, NULL) == ERROR_SUCCESS) {
        RegSetValueExA(k, name, 0, REG_DWORD, (const BYTE *)&val, sizeof(val));
        RegCloseKey(k);
    }
}

static void reg_set_sz(const char *subkey, const char *name, const char *val)
{
    HKEY k;
    if (RegCreateKeyExA(HKEY_LOCAL_MACHINE, subkey, 0, NULL, 0, KEY_SET_VALUE, NULL, &k, NULL) == ERROR_SUCCESS) {
        RegSetValueExA(k, name, 0, REG_SZ, (const BYTE *)val, (DWORD)(lstrlenA(val) + 1));
        RegCloseKey(k);
    }
}

static void clear_gpu_bootloop_guard(void)
{
    HKEY k; char active[128] = {0}; DWORD ty = 0, cb = sizeof(active) - 1;
    if (RegOpenKeyExA(HKEY_LOCAL_MACHINE, "SYSTEM\\CurrentControlSet\\Services\\bc250kmd\\SharedState\\StateV2",
                      0, KEY_QUERY_VALUE, &k) != ERROR_SUCCESS) return;
    LONG r = RegQueryValueExA(k, "Active", NULL, &ty, (LPBYTE)active, &cb);
    RegCloseKey(k);
    if (r != ERROR_SUCCESS || !active[0]) return;
    char data_key[320];
    snprintf(data_key, sizeof data_key,
             "SYSTEM\\CurrentControlSet\\Services\\bc250kmd\\SharedState\\StateV2\\Generations\\%s\\Data", active);
    DWORD unc = 0;
    if (reg_get_dword(data_key, "UnconfirmedStarts", &unc) && unc > 0) {
        reg_set_dword(data_key, "UnconfirmedStarts", 0);
        rescue_logf_("gpu (native): cleared BootLoopGuard (UnconfirmedStarts %lu -> 0)", (unsigned long)unc);
    }
}

static int run_cmd(const char *label, char *cmd)
{
    STARTUPINFOA si = { sizeof si }; PROCESS_INFORMATION pi;
    si.dwFlags = STARTF_USESHOWWINDOW; si.wShowWindow = SW_HIDE;
    if (CreateProcessA(NULL, cmd, NULL, NULL, FALSE, CREATE_NO_WINDOW, NULL, NULL, &si, &pi)) {
        CloseHandle(pi.hProcess); CloseHandle(pi.hThread);
        logf_("%s started", label);
        return 1;
    } else {
        logf_("%s failed %lu", label, GetLastError());
        return 0;
    }
}

static void do_reboot(void);

static int do_rescue(void)
{
    /* GitHub #48: if a 1x press started a reboot seconds earlier, abort it so Windows Shutdown does not kill rescue */
    if (AbortSystemShutdownW(NULL)) logf_("3x press: aborted pending shutdown");
    clear_gpu_bootloop_guard();

    /* Atomic native registry rescue (<1 ms, shutdown-proof): if not already in keep (0/0), write keep now.
     * Also pause USB-C dual-screen output (Ps5UsbcDpEnable=0) so a bad adapter or broken 2-display topology
     * never blocks recovery to single-screen HDMI; track UsbcDpPausedByRescue=1 so normal mode restores it
     * without overriding a user who manually turned USB-C DP off in the Dashboard. */
    DWORD hms = 7, hm = 99, usbc = 1;
    int has_hms  = reg_get_dword("SYSTEM\\CurrentControlSet\\Services\\bc250kmd\\Parameters", "EnableHotplugModeSet", &hms);
    int has_hm   = reg_get_dword("SYSTEM\\CurrentControlSet\\Services\\ps5pwr\\Parameters", "HotplugMode", &hm);
    int has_usbc = reg_get_dword("SYSTEM\\CurrentControlSet\\Services\\bc250kmd\\Parameters", "Ps5UsbcDpEnable", &usbc);
    int already_keep = (has_hms && hms == 0 && has_hm && hm == 0);
    if (!has_usbc || usbc != 0) {
        reg_set_dword("SOFTWARE\\PSWloader\\Display", "UsbcDpPausedByRescue", 1);
        reg_set_dword("SYSTEM\\CurrentControlSet\\Services\\bc250kmd\\Parameters", "Ps5UsbcDpEnable", 0);
    }
    if (!already_keep) {
        SYSTEMTIME t; GetLocalTime(&t);
        char iso[64];
        snprintf(iso, sizeof iso, "%04u-%02u-%02uT%02u:%02u:%02u", t.wYear, t.wMonth, t.wDay, t.wHour, t.wMinute, t.wSecond);
        reg_set_dword("SYSTEM\\CurrentControlSet\\Services\\bc250kmd\\Parameters", "EnableHotplugModeSet", 0);
        reg_set_dword("SYSTEM\\CurrentControlSet\\Services\\ps5pwr\\Parameters", "HotplugMode", 0);
        reg_set_sz("SOFTWARE\\PSWloader\\Display", "State", "keep");
        reg_set_sz("SOFTWARE\\PSWloader\\Display", "By", "power button");
        reg_set_sz("SOFTWARE\\PSWloader\\Display", "ChangedAt", iso);
        reg_set_sz("SOFTWARE\\PSWloader\\Display", "RescueAt", iso);
        rescue_logf_("rescue (native): 3x press, state -> keep (EnableHotplugModeSet=0, HotplugMode=0, Ps5UsbcDpEnable=0)");
    } else if (!has_usbc || usbc != 0) {
        rescue_logf_("rescue (native): 3x press, paused USB-C dual-screen output (Ps5UsbcDpEnable=0)");
    }

    char pf[MAX_PATH], script[MAX_PATH + 64], cmd[2 * MAX_PATH + 192];
    DWORD n = GetEnvironmentVariableA("ProgramFiles", pf, sizeof pf);
    if (!n || n >= sizeof pf) lstrcpyA(pf, "C:\\Program Files");
    snprintf(script, sizeof script, "%s\\PSWloader\\PSWDisplay.ps1", pf);
    if (GetFileAttributesA(script) == INVALID_FILE_ATTRIBUTES) {
        logf_("3x press: %s is missing - rebooting directly with native rescue applied", script);
        do_reboot();
        return 1;
    }
    if (!already_keep)
        snprintf(cmd, sizeof cmd, "powershell.exe -NoProfile -NonInteractive -ExecutionPolicy Bypass -File \"%s\" -Mode Rescue -PreApplied keep", script);
    else
        snprintf(cmd, sizeof cmd, "powershell.exe -NoProfile -NonInteractive -ExecutionPolicy Bypass -File \"%s\" -Mode Rescue", script);
    if (!run_cmd("3x press: display rescue", cmd)) do_reboot();
    return 1;
}

static void do_reboot(void)
{
    DWORD rc = InitiateShutdownW(NULL, NULL, 0, SHUTDOWN_RESTART | SHUTDOWN_FORCE_OTHERS,
                                 SHTDN_REASON_MAJOR_OTHER | SHTDN_REASON_MINOR_OTHER | SHTDN_REASON_FLAG_PLANNED);
    logf_("1x short press: reboot requested rc=%lu", rc);
    if (rc != ERROR_SUCCESS && rc != ERROR_SHUTDOWN_IN_PROGRESS) {
        char cmd[] = "shutdown.exe /r /t 0 /d p:0:0";
        run_cmd("fallback reboot shutdown.exe", cmd);
    }
}

static void do_shutdown(void)
{
    DWORD rc = InitiateShutdownW(NULL, NULL, 0, SHUTDOWN_POWEROFF | SHUTDOWN_FORCE_OTHERS,
                                 SHTDN_REASON_MAJOR_OTHER | SHTDN_REASON_MINOR_OTHER | SHTDN_REASON_FLAG_PLANNED);
    logf_("hold >=2 s: clean shutdown requested rc=%lu", rc);
    if (rc != ERROR_SUCCESS && rc != ERROR_SHUTDOWN_IN_PROGRESS) {
        char cmd[] = "shutdown.exe /s /t 0 /d p:0:0";
        run_cmd("fallback shutdown.exe", cmd);
    }
}

static void do_bootmgr(void)
{
    char cmd[] = "shutdown.exe /r /fw /t 0 /d p:0:0";
    run_cmd("5x press: reboot into UEFI Boot Manager", cmd);
}

int main(void)
{
    HANDLE single = CreateMutexW(NULL, TRUE, L"Global\\Ps5PowerButtonListener");
    if (!single || GetLastError() == ERROR_ALREADY_EXISTS) { logf_("another listener runs - exit"); return 0; }
    logf_("listener v1.3 start, shutdown privilege=%d", enable_shutdown_privilege());
    ULONGLONG action_at = 0, rescue_at = 0; int waiting_logged = 0;
    for (;;) {
        HANDLE ev = OpenEventW(SYNCHRONIZE, FALSE, L"Global\\Ps5PowerButton");
        if (!ev) {
            if (!waiting_logged) { logf_("event not available (%lu) - driver not loaded or button off; retry every 5 s", GetLastError()); waiting_logged = 1; }
            Sleep(5000);
            continue;
        }
        logf_("event opened, waiting for gestures (1x=reboot, hold>=2s=shutdown, 3x/5s=rescue, 5x/5s=bootmgr)");
        waiting_logged = 0;
        HANDLE lev = NULL, hev = NULL, bev = NULL;
        for (;;) {
            if (!lev) lev = OpenEventW(SYNCHRONIZE, FALSE, L"Global\\Ps5PowerButtonLong");
            if (!hev) hev = OpenEventW(SYNCHRONIZE, FALSE, L"Global\\Ps5PowerButtonHold");
            if (!bev) bev = OpenEventW(SYNCHRONIZE, FALSE, L"Global\\Ps5PowerButtonBootMgr");
            HANDLE h[4]; int kind[4]; DWORD cnt = 0;
            h[cnt] = ev;  kind[cnt++] = 0; /* 1x short -> reboot */
            if (hev) { h[cnt] = hev; kind[cnt++] = 1; } /* hold >=2 s -> shutdown */
            if (lev) { h[cnt] = lev; kind[cnt++] = 2; } /* 3x in 5 s -> display rescue */
            if (bev) { h[cnt] = bev; kind[cnt++] = 3; } /* 5x in 5 s -> UEFI boot manager */
            DWORD timeout = (lev && hev && bev) ? INFINITE : 30000;
            DWORD w = WaitForMultipleObjects(cnt, h, FALSE, timeout);
            if (w == WAIT_TIMEOUT) continue;
            if (w < WAIT_OBJECT_0 || w >= WAIT_OBJECT_0 + cnt) { logf_("wait failed %lu - reopen", GetLastError()); break; }
            ULONGLONG now = GetTickCount64();
            int k = kind[w - WAIT_OBJECT_0];
            if (rescue_at && now - rescue_at < 60000) { logf_("press ignored (display rescue started %llu ms ago)", now - rescue_at); continue; }
            /* GitHub #48: 3x display rescue (k == 2) always preempts a recent 1x power action so an accidental 1x press cannot block rescue */
            if (k != 2 && action_at && now - action_at < 10000) { logf_("press ignored (power action started %llu ms ago)", now - action_at); continue; }
            switch (k) {
            case 0: action_at = now; do_reboot(); break;
            case 1: action_at = now; do_shutdown(); break;
            case 2: if (do_rescue()) rescue_at = now; break;
            case 3: action_at = now; do_bootmgr(); break;
            }
        }
        if (bev) CloseHandle(bev);
        if (hev) CloseHandle(hev);
        if (lev) CloseHandle(lev);
        CloseHandle(ev);
        Sleep(1000);
    }
}
