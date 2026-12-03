/* ps5-powerbutton.exe v1.2 - user-mode listener for the PS5 power button (ps5pwr v1.33+).
 * Gestures:
 *   - 1x short press (<2 s)              -> clean Windows reboot (Global\Ps5PowerButton)
 *   - hold >= 2 s (auto, without release)-> clean Windows shutdown (Global\Ps5PowerButtonHold)
 *   - 3x short press within 5 s          -> blind display rescue (Global\Ps5PowerButtonLong -> PSWDisplay.ps1 -Mode Rescue)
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

static void run_cmd(const char *label, char *cmd)
{
    STARTUPINFOA si = { sizeof si }; PROCESS_INFORMATION pi;
    si.dwFlags = STARTF_USESHOWWINDOW; si.wShowWindow = SW_HIDE;
    if (CreateProcessA(NULL, cmd, NULL, NULL, FALSE, CREATE_NO_WINDOW, NULL, NULL, &si, &pi)) {
        CloseHandle(pi.hProcess); CloseHandle(pi.hThread);
        logf_("%s started", label);
    } else {
        logf_("%s failed %lu", label, GetLastError());
    }
}

static int do_rescue(void)
{
    char pf[MAX_PATH], script[MAX_PATH + 64], cmd[2 * MAX_PATH + 160];
    DWORD n = GetEnvironmentVariableA("ProgramFiles", pf, sizeof pf);
    if (!n || n >= sizeof pf) lstrcpyA(pf, "C:\\Program Files");
    snprintf(script, sizeof script, "%s\\PSWloader\\PSWDisplay.ps1", pf);
    if (GetFileAttributesA(script) == INVALID_FILE_ATTRIBUTES) {
        logf_("3x press: %s is missing - run the PSWloader updater once", script);
        return 0;
    }
    snprintf(cmd, sizeof cmd, "powershell.exe -NoProfile -NonInteractive -ExecutionPolicy Bypass -File \"%s\" -Mode Rescue", script);
    run_cmd("3x press: display rescue", cmd);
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
    logf_("listener v1.2 start, shutdown privilege=%d", enable_shutdown_privilege());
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
            if (rescue_at && now - rescue_at < 60000) { logf_("press ignored (display rescue started %llu ms ago)", now - rescue_at); continue; }
            if (action_at && now - action_at < 10000) { logf_("press ignored (power action started %llu ms ago)", now - action_at); continue; }
            switch (kind[w - WAIT_OBJECT_0]) {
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
