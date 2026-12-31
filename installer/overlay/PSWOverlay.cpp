#ifndef UNICODE
#define UNICODE
#endif
#ifndef _UNICODE
#define _UNICODE
#endif
#ifndef WIN32_LEAN_AND_MEAN
#define WIN32_LEAN_AND_MEAN
#endif
#ifndef NOMINMAX
#define NOMINMAX
#endif

#include <windows.h>
#include <objbase.h>
#include <shellapi.h>
#include <gdiplus.h>
#include <evntrace.h>
#include <evntcons.h>
#include <pdh.h>
#include <pdhmsg.h>
#include <psapi.h>
#include <sddl.h>
#include <dxgi1_4.h>

#include <algorithm>
#include <atomic>
#include <cmath>
#include <cstdio>
#include <cstdint>
#include <cstring>
#include <cwchar>
#include <vector>

namespace {

// ---------------------------------------------------------------------------
// Shared memory layout between SYSTEM ETW collector & per-user HUD process
// ---------------------------------------------------------------------------
constexpr uint32_t SHM_MAGIC       = 0x5053574Fu; // 'PSWO'
constexpr uint32_t SHM_VERSION     = 1u;
constexpr uint32_t SHM_MAX_PROCS   = 32u;
constexpr uint32_t SHM_RING_SIZE   = 256u;
constexpr uint32_t SHM_RING_MASK   = SHM_RING_SIZE - 1u;

constexpr wchar_t MUTEX_COLLECTOR[] = L"Global\\PSWloaderOverlayCollector";
constexpr wchar_t EVENT_STOP_COLL[] = L"Global\\PSWloaderOverlayCollectorStop";
constexpr wchar_t SHM_NAME[]        = L"Global\\PSWloaderOverlayShm";
constexpr wchar_t MUTEX_UI[]        = L"Local\\PSWloaderOverlayUI";
constexpr wchar_t EVENT_STOP_UI[]   = L"Local\\PSWloaderOverlayStop";
constexpr wchar_t TRACE_NAME[]      = L"PSWloaderOverlayETW";

constexpr uint32_t HUD_SHM_MAGIC   = 0x48575350u; // 'PSWH'
constexpr uint32_t HUD_SHM_VERSION = 1u;
constexpr uint32_t HUD_SHM_MAX_W   = 672u;
constexpr uint32_t HUD_SHM_MAX_H   = 576u;
constexpr wchar_t HUD_SHM_NAME[]   = L"Local\\PSWloaderOverlayHud";

struct PswHudShm {
  volatile uint32_t magic;
  volatile uint32_t version;
  volatile LONG seq;
  volatile LONG visible;
  volatile DWORD targetPid;
  volatile uint32_t width;
  volatile uint32_t height;
  volatile uint32_t marginPx;
  volatile ULONGLONG updatedMs;
  volatile DWORD umdActivePid;
  volatile ULONGLONG umdActiveMs;
  uint8_t pixels[HUD_SHM_MAX_W * HUD_SHM_MAX_H * 4u];
};

// {CA11C036-0102-4A2D-A6AD-F03CFED5D3C9} Microsoft-Windows-DXGI
const GUID GUID_DXGI_PROVIDER = {
  0xca11c036, 0x0102, 0x4a2d, { 0xa6, 0xad, 0xf0, 0x3c, 0xfe, 0xd5, 0xd3, 0xc9 }
};
// {802EC45A-1E99-4B83-9920-87C98277BA9D} Microsoft-Windows-DxgKrnl
const GUID GUID_DXGKRNL_PROVIDER = {
  0x802ec45a, 0x1e99, 0x4b83, { 0x99, 0x20, 0x87, 0xc9, 0x82, 0x77, 0xba, 0x9d }
};

struct alignas(8) ShmProcSlot {
  volatile LONG pid;
  volatile LONG active;
  volatile LONGLONG lastPresentTickMs;
  volatile LONGLONG lastQpc;
  volatile LONGLONG totalPresents;
  volatile LONG ringHead;
  volatile uint32_t frameUs[SHM_RING_SIZE];
};

struct ShmOverlayData {
  volatile uint32_t magic;
  volatile uint32_t version;
  volatile LONGLONG collectorAliveMs;
  ShmProcSlot slots[SHM_MAX_PROCS];
};

// ---------------------------------------------------------------------------
// Global ETW Collector State (used by --collector or elevated fallback)
// ---------------------------------------------------------------------------
ShmOverlayData* g_collShm = nullptr;
TRACEHANDLE     g_traceHandle = INVALID_PROCESSTRACE_HANDLE;
TRACEHANDLE     g_sessionHandle = 0;
LONGLONG        g_qpcFreq = 10000000LL;
DWORD           g_dwmPid = 0;
DWORD           g_selfPid = 0;

uint64_t GetTickMs64() {
  return static_cast<uint64_t>(GetTickCount64());
}

void RecordPresentForPid(DWORD pid, LONGLONG qpcNow) {
  if (!g_collShm || pid <= 4 || pid == g_selfPid || pid == g_dwmPid)
    return;

  ULONGLONG nowMs = GetTickCount64();

  // Fast find existing slot
  int freeIdx = -1;
  int oldestIdx = -1;
  LONGLONG oldestTick = INT64_MAX;

  for (int i = 0; i < (int)SHM_MAX_PROCS; ++i) {
    LONG slotPid = g_collShm->slots[i].pid;
    if (slotPid == (LONG)pid) {
      LONGLONG prevQpc = g_collShm->slots[i].lastQpc;
      if (prevQpc > 0 && qpcNow > prevQpc) {
        LONGLONG dtUs = ((qpcNow - prevQpc) * 1000000LL) / g_qpcFreq;
        // Deduplicate paired DXGI+DxgKrnl notifications from the same Present (< 0.65 ms)
        if (dtUs < 650LL)
          return;
        if (dtUs > 5000000LL)
          dtUs = 0; // gap after pause/alt-tab
        if (dtUs > 0) {
          LONG head = g_collShm->slots[i].ringHead;
          g_collShm->slots[i].frameUs[head & SHM_RING_MASK] = static_cast<uint32_t>(dtUs);
          MemoryBarrier();
          g_collShm->slots[i].ringHead = head + 1;
        }
      }
      g_collShm->slots[i].lastQpc = qpcNow;
      g_collShm->slots[i].lastPresentTickMs = (LONGLONG)nowMs;
      InterlockedIncrement64(&g_collShm->slots[i].totalPresents);
      return;
    }
    if (slotPid == 0 && freeIdx < 0) {
      freeIdx = i;
    } else if (slotPid != 0) {
      LONGLONG t = g_collShm->slots[i].lastPresentTickMs;
      if (t < oldestTick) {
        oldestTick = t;
        oldestIdx = i;
      }
    }
  }

  int target = (freeIdx >= 0) ? freeIdx : ((oldestIdx >= 0 && (nowMs - (ULONGLONG)oldestTick) > 8000ULL) ? oldestIdx : -1);
  if (target < 0)
    return;

  g_collShm->slots[target].pid = (LONG)pid;
  g_collShm->slots[target].active = 1;
  g_collShm->slots[target].ringHead = 0;
  g_collShm->slots[target].lastQpc = qpcNow;
  g_collShm->slots[target].lastPresentTickMs = (LONGLONG)nowMs;
  g_collShm->slots[target].totalPresents = 1;
}

void WINAPI EtwEventCallback(PEVENT_RECORD ev) {
  if (!ev)
    return;
  const GUID& prov = ev->EventHeader.ProviderId;
  USHORT id = ev->EventHeader.EventDescriptor.Id;
  DWORD pid = ev->EventHeader.ProcessId;
  LONGLONG ts = ev->EventHeader.TimeStamp.QuadPart;

  if (IsEqualGUID(prov, GUID_DXGI_PROVIDER)) {
    // 42 = Present_Start, 55 = PresentMultiplaneOverlay_Start
    if (id == 42 || id == 55) {
      RecordPresentForPid(pid, ts);
    }
  } else if (IsEqualGUID(prov, GUID_DXGKRNL_PROVIDER)) {
    // 184 = Present_Info, 168 = Flip_Info / Blt, 252 = FlipMultiPlaneOverlay_Info
    if (id == 184 || id == 168 || id == 252) {
      RecordPresentForPid(pid, ts);
    }
  }
}

ULONG WINAPI EtwBufferCallback(PEVENT_TRACE_LOGFILEW) {
  if (g_collShm)
    g_collShm->collectorAliveMs = (LONGLONG)GetTickCount64();
  return TRUE;
}

void StopExistingTraceSession() {
  size_t propSize = sizeof(EVENT_TRACE_PROPERTIES) + sizeof(TRACE_NAME) + 64;
  std::vector<uint8_t> buf(propSize, 0);
  auto* props = reinterpret_cast<PEVENT_TRACE_PROPERTIES>(buf.data());
  props->Wnode.BufferSize = (ULONG)propSize;
  props->LoggerNameOffset = sizeof(EVENT_TRACE_PROPERTIES);
  ControlTraceW(0, TRACE_NAME, props, EVENT_TRACE_CONTROL_STOP);
}

HANDLE CreateWorldReadableShm(bool createNew, ShmOverlayData** outView) {
  *outView = nullptr;
  if (createNew) {
    PSECURITY_DESCRIPTOR pSD = nullptr;
    // Allow SYSTEM + Admins full access, Everyone read-only
    if (!ConvertStringSecurityDescriptorToSecurityDescriptorW(
          L"D:(A;;GA;;;SY)(A;;GA;;;BA)(A;;GR;;;WD)", SDDL_REVISION_1, &pSD, nullptr)) {
      return nullptr;
    }
    SECURITY_ATTRIBUTES sa{};
    sa.nLength = sizeof(sa);
    sa.lpSecurityDescriptor = pSD;
    sa.bInheritHandle = FALSE;

    HANDLE hMap = CreateFileMappingW(INVALID_HANDLE_VALUE, &sa, PAGE_READWRITE, 0, sizeof(ShmOverlayData), SHM_NAME);
    LocalFree(pSD);
    if (!hMap)
      return nullptr;

    void* p = MapViewOfFile(hMap, FILE_MAP_ALL_ACCESS, 0, 0, sizeof(ShmOverlayData));
    if (!p) {
      CloseHandle(hMap);
      return nullptr;
    }
    auto* shm = reinterpret_cast<ShmOverlayData*>(p);
    ZeroMemory(shm, sizeof(ShmOverlayData));
    shm->magic = SHM_MAGIC;
    shm->version = SHM_VERSION;
    shm->collectorAliveMs = (LONGLONG)GetTickCount64();
    *outView = shm;
    return hMap;
  } else {
    HANDLE hMap = OpenFileMappingW(FILE_MAP_READ, FALSE, SHM_NAME);
    if (!hMap)
      return nullptr;
    void* p = MapViewOfFile(hMap, FILE_MAP_READ, 0, 0, sizeof(ShmOverlayData));
    if (!p) {
      CloseHandle(hMap);
      return nullptr;
    }
    auto* shm = reinterpret_cast<ShmOverlayData*>(p);
    if (shm->magic != SHM_MAGIC || shm->version != SHM_VERSION) {
      UnmapViewOfFile(p);
      CloseHandle(hMap);
      return nullptr;
    }
    *outView = shm;
    return hMap;
  }
}

bool StartEtwSessionAndProviders() {
  StopExistingTraceSession();

  size_t propSize = sizeof(EVENT_TRACE_PROPERTIES) + sizeof(TRACE_NAME) + 64;
  std::vector<uint8_t> buf(propSize, 0);
  auto* props = reinterpret_cast<PEVENT_TRACE_PROPERTIES>(buf.data());
  props->Wnode.BufferSize = (ULONG)propSize;
  props->Wnode.Flags = WNODE_FLAG_TRACED_GUID;
  props->Wnode.ClientContext = 1; // QPC timestamps
  props->LogFileMode = EVENT_TRACE_REAL_TIME_MODE;
  props->MinimumBuffers = 8;
  props->MaximumBuffers = 64;
  props->BufferSize = 64;
  props->FlushTimer = 1; // flush every 1s if not full (realtime still delivers timely; 250ms buffer below helps)
  props->LoggerNameOffset = sizeof(EVENT_TRACE_PROPERTIES);

  ULONG st = StartTraceW(&g_sessionHandle, TRACE_NAME, props);
  if (st != ERROR_SUCCESS)
    return false;

  // Enable DXGI Present events (Present_Start=42, PresentMPO_Start=55)
  EnableTraceEx2(g_sessionHandle, &GUID_DXGI_PROVIDER, EVENT_CONTROL_CODE_ENABLE_PROVIDER,
                 TRACE_LEVEL_INFORMATION, 0, 0, 0, nullptr);
  // Enable DxgKrnl Base/Flip/Present events (Present_Info=184, Flip_Info=168, MPO=252)
  EnableTraceEx2(g_sessionHandle, &GUID_DXGKRNL_PROVIDER, EVENT_CONTROL_CODE_ENABLE_PROVIDER,
                 TRACE_LEVEL_INFORMATION, 0x1ULL | 0x40ULL, 0, 0, nullptr);
  return true;
}

DWORD WINAPI EtwProcessThread(LPVOID) {
  EVENT_TRACE_LOGFILEW log{};
  wchar_t loggerName[64];
  wcsncpy_s(loggerName, TRACE_NAME, _TRUNCATE);
  log.LoggerName = loggerName;
  log.ProcessTraceMode = PROCESS_TRACE_MODE_REAL_TIME | PROCESS_TRACE_MODE_EVENT_RECORD;
  log.EventRecordCallback = EtwEventCallback;
  log.BufferCallback = EtwBufferCallback;

  g_traceHandle = OpenTraceW(&log);
  if (g_traceHandle == INVALID_PROCESSTRACE_HANDLE)
    return 1;

  ProcessTrace(&g_traceHandle, 1, nullptr, nullptr);
  if (g_traceHandle != INVALID_PROCESSTRACE_HANDLE) {
    CloseTrace(g_traceHandle);
    g_traceHandle = INVALID_PROCESSTRACE_HANDLE;
  }
  return 0;
}

int RunCollectorMode() {
  HANDLE hMutex = CreateMutexW(nullptr, TRUE, MUTEX_COLLECTOR);
  if (!hMutex || GetLastError() == ERROR_ALREADY_EXISTS) {
    if (hMutex) CloseHandle(hMutex);
    return 0;
  }

  LARGE_INTEGER freq{};
  QueryPerformanceFrequency(&freq);
  if (freq.QuadPart > 0) g_qpcFreq = freq.QuadPart;
  g_selfPid = GetCurrentProcessId();
  HWND hProg = FindWindowW(L"Progman", nullptr);
  if (hProg) GetWindowThreadProcessId(hProg, &g_dwmPid);

  HANDLE hMap = CreateWorldReadableShm(true, &g_collShm);
  if (!hMap || !g_collShm) {
    CloseHandle(hMutex);
    return 1;
  }

  // Stop event with world-triggerable signal? Wait: SYSTEM writes & PowerApply (SYSTEM) signals stop.
  // Allow SYSTEM & Administrators to signal Global\PSWloaderOverlayCollectorStop
  PSECURITY_DESCRIPTOR pSD = nullptr;
  HANDLE hStopEvt = nullptr;
  if (ConvertStringSecurityDescriptorToSecurityDescriptorW(
        L"D:(A;;GA;;;SY)(A;;GA;;;BA)", SDDL_REVISION_1, &pSD, nullptr)) {
    SECURITY_ATTRIBUTES sa{ sizeof(sa), pSD, FALSE };
    hStopEvt = CreateEventW(&sa, TRUE, FALSE, EVENT_STOP_COLL);
    LocalFree(pSD);
  }
  if (!hStopEvt)
    hStopEvt = CreateEventW(nullptr, TRUE, FALSE, EVENT_STOP_COLL);

  if (!StartEtwSessionAndProviders()) {
    if (hStopEvt) CloseHandle(hStopEvt);
    UnmapViewOfFile(g_collShm);
    CloseHandle(hMap);
    CloseHandle(hMutex);
    return 2;
  }

  HANDLE hThread = CreateThread(nullptr, 0, EtwProcessThread, nullptr, 0, nullptr);
  for (;;) {
    if (g_collShm)
      g_collShm->collectorAliveMs = (LONGLONG)GetTickCount64();
    if (hStopEvt && WaitForSingleObject(hStopEvt, 500) == WAIT_OBJECT_0)
      break;
    if (hThread && WaitForSingleObject(hThread, 0) == WAIT_OBJECT_0)
      break;
  }

  if (g_traceHandle != INVALID_PROCESSTRACE_HANDLE) {
    CloseTrace(g_traceHandle);
    g_traceHandle = INVALID_PROCESSTRACE_HANDLE;
  }
  StopExistingTraceSession();
  if (hThread) {
    WaitForSingleObject(hThread, 2000);
    CloseHandle(hThread);
  }
  if (hStopEvt) CloseHandle(hStopEvt);
  if (g_collShm) {
    UnmapViewOfFile(g_collShm);
    g_collShm = nullptr;
  }
  CloseHandle(hMap);
  ReleaseMutex(hMutex);
  CloseHandle(hMutex);
  return 0;
}

// ---------------------------------------------------------------------------
// GUI / Telemetry Helpers
// ---------------------------------------------------------------------------
bool IsOverlayRegistryEnabled() {
  HKEY hKey = nullptr;
  if (RegOpenKeyExW(HKEY_CURRENT_USER, L"Software\\PSWloader", 0, KEY_READ, &hKey) != ERROR_SUCCESS)
    return false;
  DWORD val = 0, type = 0, sz = sizeof(val);
  LSTATUS st = RegQueryValueExW(hKey, L"PerformanceOverlay", nullptr, &type, reinterpret_cast<LPBYTE>(&val), &sz);
  RegCloseKey(hKey);
  return (st == ERROR_SUCCESS && type == REG_DWORD && val == 1);
}

bool IsIgnoredProcessName(const wchar_t* nameLower) {
  static const wchar_t* const kIgnored[] = {
    L"explorer.exe", L"dwm.exe", L"shellexperiencehost.exe", L"startmenuexperiencehost.exe",
    L"searchhost.exe", L"textinputhost.exe", L"applicationframehost.exe", L"systemsettings.exe",
    L"shellhost.exe", L"widgets.exe", L"widgetservice.exe", L"phoneexperiencehost.exe",
    L"crossdeviceresume.exe", L"pickerhost.exe", L"smartscreen.exe", L"credentialuibroker.exe",
    L"openwith.exe", L"systemsettingsbroker.exe", L"runtimebroker.exe", L"sihost.exe",
    L"taskhostw.exe", L"dllhost.exe", L"consent.exe", L"snippingtool.exe",
    L"screenclippinghost.exe",
    L"taskmgr.exe", L"powershell.exe", L"pwsh.exe", L"cmd.exe", L"conhost.exe",
    L"windowsterminal.exe", L"notepad.exe", L"msiexec.exe", L"msedge.exe", L"chrome.exe",
    L"firefox.exe", L"brave.exe", L"opera.exe", L"vivaldi.exe",
    L"discord.exe", L"spotify.exe", L"ms-teams.exe", L"utorrent.exe", L"qbittorrent.exe",
    L"code.exe", L"devenv.exe",
    L"steam.exe", L"steamwebhelper.exe", L"epicgameslauncher.exe", L"battle.net.exe",
    L"upc.exe", L"eadesktop.exe", L"gogalaxy.exe", L"playnite.desktopapp.exe",
    L"pswoverlay.exe", L"pswdashboard.exe", L"pswcontroller.exe", L"pswui.exe",
    L"smooth.exe", L"pswedition.exe", L"pswbar.exe",
    L"ds4windows.exe", L"dsx.exe", L"hwinfo64.exe", L"gpu-z.exe", L"cpuz.exe",
    L"vlc.exe", L"mpv.exe", L"obs64.exe",
    L"lockapp.exe", L"logonui.exe", L"control.exe", L"mmc.exe", L"regedit.exe",
    L"gameoverlayui.exe"
  };
  for (const wchar_t* ig : kIgnored) {
    if (wcscmp(nameLower, ig) == 0)
      return true;
  }
  return false;
}

bool IsIgnoredProcessPath(const wchar_t* pathLower) {
  if (!pathLower || !pathLower[0])
    return false;
  if (wcsstr(pathLower, L"\\windows\\") != nullptr)
    return true;
  if (wcsstr(pathLower, L"\\program files\\pswloader\\") != nullptr ||
      wcsstr(pathLower, L"\\programdata\\pswloader\\") != nullptr ||
      wcsstr(pathLower, L"\\programs\\smooth\\") != nullptr) {
    return true;
  }
  if (wcsstr(pathLower, L"\\program files\\windowsapps\\") != nullptr) {
    static const wchar_t* const kSystemUwpPrefixes[] = {
      L"microsoft.windows", L"microsoftwindows.", L"microsoft.desktopappinstaller",
      L"microsoft.gamingapp", L"microsoft.xbox", L"microsoft.store",
      L"microsoft.paint", L"microsoft.screensketch", L"microsoft.media.",
      L"microsoft.bing", L"microsoft.edge", L"microsoft.zune",
      L"microsoft.photos", L"microsoft.sec", L"microsoft.people",
      L"microsoft.todos", L"microsoft.yourphone", L"microsoft.outlook",
      L"microsoft.office", L"microsoft.teams"
    };
    for (const wchar_t* pfx : kSystemUwpPrefixes) {
      if (wcsstr(pathLower, pfx) != nullptr)
        return true;
    }
  }
  return false;
}

bool IsShellWindowClass(HWND hwnd) {
  if (!hwnd)
    return true;
  wchar_t cls[128]{};
  if (GetClassNameW(hwnd, cls, (int)_countof(cls)) <= 0)
    return false;
  static const wchar_t* const kShellClasses[] = {
    L"Windows.UI.Core.CoreWindow",
    L"ApplicationFrameWindow",
    L"Shell_TrayWnd",
    L"Shell_SecondaryTrayWnd",
    L"NotifyIconOverflowWindow",
    L"TopLevelWindowForOverflowXamlIsland",
    L"XamlExplorerHostIslandWindow",
    L"ControlCenterWindow",
    L"WorkerW",
    L"Progman"
  };
  for (const wchar_t* sc : kShellClasses) {
    if (_wcsicmp(cls, sc) == 0)
      return true;
  }
  return false;
}

bool IsGameSizedWindow(HWND hwnd) {
  if (!hwnd)
    return false;
  RECT rc{};
  if (!GetWindowRect(hwnd, &rc))
    return false;
  return (rc.right - rc.left) >= 640 && (rc.bottom - rc.top) >= 480;
}

bool IsTransientOverlayOrShellName(const wchar_t* nameLower) {
  static const wchar_t* const kTransient[] = {
    L"gameoverlayui.exe", L"steamwebhelper.exe", L"steam.exe", L"pswoverlay.exe",
    L"smooth.exe", L"pswedition.exe", L"pswbar.exe",
    L"dwm.exe", L"shellexperiencehost.exe", L"shellhost.exe",
    L"startmenuexperiencehost.exe", L"searchhost.exe",
    L"textinputhost.exe", L"applicationframehost.exe"
  };
  for (const wchar_t* tr : kTransient) {
    if (wcscmp(nameLower, tr) == 0)
      return true;
  }
  return false;
}

bool IsProcessStillAlive(DWORD pid) {
  if (pid <= 4) return false;
  HANDLE h = OpenProcess(PROCESS_QUERY_LIMITED_INFORMATION, FALSE, pid);
  if (!h) {
    // Access denied means the process still exists (e.g. elevated/protected game)
    return GetLastError() == ERROR_ACCESS_DENIED;
  }
  DWORD code = 0;
  bool alive = (GetExitCodeProcess(h, &code) != 0 && code == STILL_ACTIVE);
  CloseHandle(h);
  return alive;
}

bool GetProcessLowerPathAndName(DWORD pid, wchar_t* pathOut, size_t pathCap,
                                wchar_t* nameOut, size_t nameCap) {
  pathOut[0] = L'\0';
  nameOut[0] = L'\0';
  HANDLE h = OpenProcess(PROCESS_QUERY_LIMITED_INFORMATION, FALSE, pid);
  if (!h) return false;
  wchar_t path[MAX_PATH]{};
  DWORD len = MAX_PATH;
  bool ok = QueryFullProcessImageNameW(h, 0, path, &len) != 0;
  CloseHandle(h);
  if (!ok || !len) return false;
  wcsncpy_s(pathOut, pathCap, path, _TRUNCATE);
  _wcslwr_s(pathOut, pathCap);
  const wchar_t* slash = wcsrchr(pathOut, L'\\');
  const wchar_t* base = slash ? (slash + 1) : pathOut;
  wcsncpy_s(nameOut, nameCap, base, _TRUNCATE);
  return true;
}

struct ThermalTelemetry {
  bool validFan = false;
  bool validGfx = false;
  double socTempC = 0.0;
  double fanDutyPct = 0.0;
  double gpuBusyPct = 0.0;
  int gpuMhz = 0;
  uint64_t readAtMs = 0;
};

bool ExtractJsonDouble(const char* line, const char* key, double* out) {
  char pat[64];
  _snprintf_s(pat, sizeof(pat), _TRUNCATE, "\"%s\":", key);
  const char* p = strstr(line, pat);
  if (!p) return false;
  p += strlen(pat);
  while (*p == ' ' || *p == '\t') ++p;
  char* end = nullptr;
  double v = strtod(p, &end);
  if (end == p) return false;
  *out = v;
  return true;
}

void ReadThermalJsonl(ThermalTelemetry& th) {
  HANDLE h = CreateFileW(L"C:\\ps5-work\\thermal-manager.jsonl", GENERIC_READ,
                         FILE_SHARE_READ | FILE_SHARE_WRITE | FILE_SHARE_DELETE,
                         nullptr, OPEN_EXISTING, FILE_ATTRIBUTE_NORMAL, nullptr);
  if (h == INVALID_HANDLE_VALUE) return;

  LARGE_INTEGER fsz{};
  if (!GetFileSizeEx(h, &fsz) || fsz.QuadPart <= 0) {
    CloseHandle(h);
    return;
  }

  LONGLONG toRead = std::min<LONGLONG>(fsz.QuadPart, 16384LL);
  LARGE_INTEGER off{};
  off.QuadPart = fsz.QuadPart - toRead;
  SetFilePointerEx(h, off, nullptr, FILE_BEGIN);

  std::vector<char> buf((size_t)toRead + 1, 0);
  DWORD got = 0;
  if (!ReadFile(h, buf.data(), (DWORD)toRead, &got, nullptr) || got == 0) {
    CloseHandle(h);
    return;
  }
  CloseHandle(h);
  buf[got] = '\0';

  bool gotFan = false, gotGfx = false;
  // Walk backwards line by line
  char* cur = buf.data() + got;
  while (cur > buf.data() && !(gotFan && gotGfx)) {
    while (cur > buf.data() && (cur[-1] == '\n' || cur[-1] == '\r' || cur[-1] == '\0'))
      --cur;
    if (cur <= buf.data()) break;
    char* end = cur;
    *end = '\0';
    while (cur > buf.data() && cur[-1] != '\n')
      --cur;
    char* line = cur;

    if (!gotFan && strstr(line, "\"event\":\"fan_status\"")) {
      double z0 = 0, tc = 0, duty = 0;
      bool hasTemp = ExtractJsonDouble(line, "zone0_mainsoc", &z0) || ExtractJsonDouble(line, "tctl_c", &tc);
      if (hasTemp && ExtractJsonDouble(line, "duty_percent", &duty)) {
        th.socTempC = (z0 > 1.0) ? z0 : tc;
        th.fanDutyPct = duty;
        th.validFan = true;
        gotFan = true;
      }
    } else if (!gotGfx && strstr(line, "\"event\":\"gfx_measured\"")) {
      double permille = 0, mhz = 0;
      if (ExtractJsonDouble(line, "gfx_busy_permille", &permille) &&
          ExtractJsonDouble(line, "gfx_measured_mhz", &mhz)) {
        th.gpuBusyPct = std::clamp(permille / 10.0, 0.0, 100.0);
        th.gpuMhz = (int)std::lround(mhz);
        th.validGfx = true;
        gotGfx = true;
      }
    }
    if (cur > buf.data())
      --cur;
  }
  th.readAtMs = GetTickMs64();
}

bool FindStateV2Subkey(HKEY root, const wchar_t* prefix, int depth, wchar_t* outPath, size_t outCap) {
  if (depth > 8) return false;
  HKEY hKey = nullptr;
  if (RegOpenKeyExW(root, prefix, 0, KEY_READ, &hKey) != ERROR_SUCCESS)
    return false;

  wchar_t activeVal[128]{};
  DWORD type = 0, sz = sizeof(activeVal);
  if (RegQueryValueExW(hKey, L"Active", nullptr, &type, reinterpret_cast<LPBYTE>(activeVal), &sz) == ERROR_SUCCESS &&
      type == REG_SZ && activeVal[0] != L'\0') {
    wcsncpy_s(outPath, outCap, prefix, _TRUNCATE);
    RegCloseKey(hKey);
    return true;
  }

  for (DWORD idx = 0; ; ++idx) {
    wchar_t name[256]{};
    DWORD nLen = _countof(name);
    LSTATUS st = RegEnumKeyExW(hKey, idx, name, &nLen, nullptr, nullptr, nullptr, nullptr);
    if (st == ERROR_NO_MORE_ITEMS) break;
    if (st != ERROR_SUCCESS) continue;
    wchar_t child[512]{};
    _snwprintf_s(child, _TRUNCATE, L"%s\\%s", prefix, name);
    if (FindStateV2Subkey(root, child, depth + 1, outPath, outCap)) {
      RegCloseKey(hKey);
      return true;
    }
  }
  RegCloseKey(hKey);
  return false;
}

void ReadKmdPs5Modes(ThermalTelemetry& th) {
  static wchar_t s_stateV2Path[512]{};
  static uint64_t s_lastScanMs = 0;
  uint64_t nowMs = GetTickMs64();

  if (s_stateV2Path[0] == L'\0' && (s_lastScanMs == 0 || (nowMs - s_lastScanMs) >= 5000ULL)) {
    s_lastScanMs = nowMs;
    if (!FindStateV2Subkey(HKEY_LOCAL_MACHINE, L"SYSTEM\\CurrentControlSet\\Services\\bc250kmd", 0,
                           s_stateV2Path, _countof(s_stateV2Path))) {
      s_stateV2Path[0] = L'\0';
    }
  }
  if (s_stateV2Path[0] == L'\0') return;

  HKEY hState = nullptr;
  if (RegOpenKeyExW(HKEY_LOCAL_MACHINE, s_stateV2Path, 0, KEY_READ, &hState) != ERROR_SUCCESS) {
    s_stateV2Path[0] = L'\0';
    return;
  }
  wchar_t act[128]{};
  DWORD type = 0, sz = sizeof(act);
  LSTATUS st = RegQueryValueExW(hState, L"Active", nullptr, &type, reinterpret_cast<LPBYTE>(act), &sz);
  RegCloseKey(hState);
  if (st != ERROR_SUCCESS || type != REG_SZ || act[0] == L'\0') return;

  wchar_t modesPath[700]{};
  _snwprintf_s(modesPath, _TRUNCATE, L"%s\\Generations\\%s\\Data\\Ps5Modes", s_stateV2Path, act);
  HKEY hModes = nullptr;
  if (RegOpenKeyExW(HKEY_LOCAL_MACHINE, modesPath, 0, KEY_READ, &hModes) != ERROR_SUCCESS)
    return;

  DWORD busyPm = 0, mhz = 0, dwSz = sizeof(DWORD), dwType = 0;
  bool okBusy = (RegQueryValueExW(hModes, L"GfxBusyPermille", nullptr, &dwType, reinterpret_cast<LPBYTE>(&busyPm), &dwSz) == ERROR_SUCCESS && dwType == REG_DWORD);
  dwSz = sizeof(DWORD);
  bool okMhz = (RegQueryValueExW(hModes, L"GfxClkMeasuredMHz", nullptr, &dwType, reinterpret_cast<LPBYTE>(&mhz), &dwSz) == ERROR_SUCCESS && dwType == REG_DWORD);
  RegCloseKey(hModes);

  if (okBusy || okMhz) {
    if (okBusy) th.gpuBusyPct = std::clamp((double)busyPm / 10.0, 0.0, 100.0);
    if (okMhz) th.gpuMhz = (int)mhz;
    th.validGfx = true;
    th.readAtMs = nowMs;
  }
}

uint64_t QueryTotalDedicatedVramBytes() {
  uint64_t best = 0;
  IDXGIFactory4* fac = nullptr;
  if (SUCCEEDED(CreateDXGIFactory1(__uuidof(IDXGIFactory4), reinterpret_cast<void**>(&fac))) && fac) {
    for (UINT i = 0; ; ++i) {
      IDXGIAdapter1* ad = nullptr;
      if (fac->EnumAdapters1(i, &ad) == DXGI_ERROR_NOT_FOUND) break;
      if (ad) {
        DXGI_ADAPTER_DESC1 desc{};
        if (SUCCEEDED(ad->GetDesc1(&desc))) {
          if (!(desc.Flags & DXGI_ADAPTER_FLAG_SOFTWARE) && desc.DedicatedVideoMemory > best)
            best = desc.DedicatedVideoMemory;
        }
        ad->Release();
      }
    }
    fac->Release();
  }
  if (best > 0) return best;

  // Fallback registry lookup
  HKEY hKey = nullptr;
  if (RegOpenKeyExW(HKEY_LOCAL_MACHINE,
        L"SYSTEM\\CurrentControlSet\\Control\\Class\\{4d36e968-e325-11ce-bfc1-08002be10318}\\0000",
        0, KEY_READ, &hKey) == ERROR_SUCCESS) {
    uint64_t qword = 0;
    DWORD type = 0, sz = sizeof(qword);
    if (RegQueryValueExW(hKey, L"HardwareInformation.qwMemorySize", nullptr, &type,
                         reinterpret_cast<LPBYTE>(&qword), &sz) == ERROR_SUCCESS && qword > 0) {
      best = qword;
    }
    RegCloseKey(hKey);
  }
  return best;
}

class PdhSampler {
public:
  void Init() {
    if (PdhOpenQueryW(nullptr, 0, &q_) != ERROR_SUCCESS) {
      q_ = nullptr;
      return;
    }
    if (PdhAddEnglishCounterW(q_, L"\\Processor(_Total)\\% Processor Time", 0, &cpu_) != ERROR_SUCCESS) {
      if (PdhAddEnglishCounterW(q_, L"\\Processor Information(_Total)\\% Processor Time", 0, &cpu_) != ERROR_SUCCESS) {
        if (PdhAddEnglishCounterW(q_, L"\\Processor Information(_Total)\\% Processor Utility", 0, &cpu_) != ERROR_SUCCESS)
          cpu_ = nullptr;
      }
    }
    if (PdhAddEnglishCounterW(q_, L"\\GPU Adapter Memory(*)\\Dedicated Usage", 0, &vram_) != ERROR_SUCCESS)
      vram_ = nullptr;
    PdhCollectQueryData(q_);
    hasInit_ = true;
  }

  void Sample(double& cpuPct, uint64_t& vramUsedBytes) {
    if (!q_) return;
    if (PdhCollectQueryData(q_) != ERROR_SUCCESS) return;

    if (cpu_) {
      PDH_FMT_COUNTERVALUE v{};
      if (PdhGetFormattedCounterValue(cpu_, PDH_FMT_DOUBLE, nullptr, &v) == ERROR_SUCCESS &&
          (v.CStatus == PDH_CSTATUS_VALID_DATA || v.CStatus == PDH_CSTATUS_NEW_DATA)) {
        cpuPct = std::clamp(v.doubleValue, 0.0, 100.0);
      }
    }
    if (vram_) {
      DWORD bufSz = 0, itemCnt = 0;
      if ((ULONG)PdhGetFormattedCounterArrayW(vram_, PDH_FMT_LARGE, &bufSz, &itemCnt, nullptr) == (ULONG)PDH_MORE_DATA && bufSz > 0) {
        std::vector<uint8_t> raw(bufSz);
        auto* items = reinterpret_cast<PDH_FMT_COUNTERVALUE_ITEM_W*>(raw.data());
        if (PdhGetFormattedCounterArrayW(vram_, PDH_FMT_LARGE, &bufSz, &itemCnt, items) == ERROR_SUCCESS) {
          uint64_t best = 0;
          for (DWORD i = 0; i < itemCnt; ++i) {
            if (items[i].FmtValue.CStatus == PDH_CSTATUS_VALID_DATA ||
                items[i].FmtValue.CStatus == PDH_CSTATUS_NEW_DATA) {
              uint64_t u = (uint64_t)std::max<LONGLONG>(0, items[i].FmtValue.largeValue);
              if (u > best) best = u;
            }
          }
          vramUsedBytes = best;
        }
      }
    }
  }

  ~PdhSampler() {
    if (q_) PdhCloseQuery(q_);
  }

private:
  PDH_HQUERY q_ = nullptr;
  PDH_HCOUNTER cpu_ = nullptr;
  PDH_HCOUNTER vram_ = nullptr;
  bool hasInit_ = false;
};

// ---------------------------------------------------------------------------
// FPS / Frametime Statistics & History
// ---------------------------------------------------------------------------
constexpr size_t HIST_LEN = 72;
constexpr size_t FRAME_WINDOW_MAX = 2048;

struct OverlayState {
  bool visible = false;
  bool preview = false;
  bool always = false;

  DWORD activePid = 0;
  wchar_t procLabel[48] = L"PSWloader";
  uint64_t lockStartMs = 0;
  uint64_t lastActiveSeenMs = 0;
  uint64_t lostFocusSinceMs = 0;
  uint64_t lastResetMs = 0;
  LONG lastReadHead = 0;

  double curFps = 0.0;
  double curFrameMs = 0.0;
  double emaFps = 0.0;
  double avgFps = 0.0;
  double minFps = 0.0;
  double maxFps = 0.0;
  double onePctLowFps = 0.0;

  double sessionSumSec = 0.0;
  uint64_t sessionFrames = 0;
  std::vector<double> recentFramesMs;
  std::vector<double> fpsHist;
  std::vector<double> ftHist;
  double axisMinFps = 0.0;
  double axisMaxFps = 120.0;
  double axisMaxFt = 20.0;

  ThermalTelemetry thermal;
  double cpuPct = 0.0;
  uint64_t vramUsedBytes = 0;
  uint64_t vramTotalBytes = 0;
  uint64_t ramUsedBytes = 0;
  uint64_t ramTotalBytes = 0;

  void ResetSession(DWORD newPid, const wchar_t* label) {
    uint64_t nowMs = GetTickMs64();
    activePid = newPid;
    wcsncpy_s(procLabel, label ? label : L"PSWloader", _TRUNCATE);
    lockStartMs = nowMs;
    lastActiveSeenMs = nowMs;
    lostFocusSinceMs = 0;
    lastReadHead = 0;
    curFps = 0.0;
    curFrameMs = 0.0;
    emaFps = 0.0;
    avgFps = 0.0;
    minFps = 0.0;
    maxFps = 0.0;
    onePctLowFps = 0.0;
    sessionSumSec = 0.0;
    sessionFrames = 0;
    recentFramesMs.clear();
    fpsHist.clear();
    ftHist.clear();
    axisMinFps = 0.0;
    axisMaxFps = 120.0;
    axisMaxFt = 20.0;
    lastResetMs = nowMs;
  }

  void FeedFrames(const std::vector<double>& batchMs) {
    if (batchMs.empty()) return;

    double batchSumMs = 0.0;
    int batchCnt = 0;
    for (double fms : batchMs) {
      if (fms < 1.5 || fms > 500.0)
        continue; // ignore pause / load / sub-1.5ms loading-screen blips in stats
      batchSumMs += fms;
      batchCnt++;

      sessionSumSec += fms * 0.001;
      sessionFrames++;

      if (recentFramesMs.size() >= FRAME_WINDOW_MAX)
        recentFramesMs.erase(recentFramesMs.begin());
      recentFramesMs.push_back(fms);
    }

    if (batchCnt == 0) return;
    double meanMs = batchSumMs / batchCnt;
    double instFps = 1000.0 / meanMs;
    if (batchCnt >= 2) {
      if (minFps <= 0.0 || instFps < minFps) minFps = instFps;
      if (instFps > maxFps) maxFps = instFps;
    }
    if (emaFps <= 0.0) emaFps = instFps;
    else emaFps = emaFps * 0.65 + instFps * 0.35;

    curFps = emaFps;
    curFrameMs = 1000.0 / std::max(1.0, curFps);
    if (sessionSumSec > 0.01)
      avgFps = (double)sessionFrames / sessionSumSec;

    if (recentFramesMs.size() >= 10) {
      std::vector<double> sorted = recentFramesMs;
      std::sort(sorted.begin(), sorted.end(), std::greater<double>());
      size_t topCnt = std::max<size_t>(1, sorted.size() / 100);
      double worstSum = 0.0;
      for (size_t i = 0; i < topCnt; ++i) worstSum += sorted[i];
      double avgWorstMs = worstSum / (double)topCnt;
      onePctLowFps = (avgWorstMs > 0.05) ? (1000.0 / avgWorstMs) : minFps;
    } else {
      onePctLowFps = minFps;
    }

    if (fpsHist.size() >= HIST_LEN) fpsHist.erase(fpsHist.begin());
    fpsHist.push_back(curFps);
    if (ftHist.size() >= HIST_LEN) ftHist.erase(ftHist.begin());
    ftHist.push_back(meanMs);

    // Smooth auto-scale FPS bounds
    auto [mnIt, mxIt] = std::minmax_element(fpsHist.begin(), fpsHist.end());
    double lo = *mnIt, hi = *mxIt;
    double pad = std::max(10.0, (hi - lo) * 0.18);
    double targetLo = std::max(0.0, std::floor((lo - pad) / 10.0) * 10.0);
    double targetHi = std::ceil((hi + pad) / 10.0) * 10.0;
    if (targetHi - targetLo < 30.0) {
      double mid = (targetHi + targetLo) * 0.5;
      targetLo = std::max(0.0, std::floor((mid - 15.0) / 10.0) * 10.0);
      targetHi = targetLo + 30.0;
    }
    axisMinFps = (axisMinFps <= 0.0 && fpsHist.size() <= 2) ? targetLo : (axisMinFps * 0.75 + targetLo * 0.25);
    axisMaxFps = (fpsHist.size() <= 2) ? targetHi : (axisMaxFps * 0.75 + targetHi * 0.25);

    double maxFt = *std::max_element(ftHist.begin(), ftHist.end());
    double targetFtHi = std::max(16.7, std::ceil(maxFt * 1.18 / 4.0) * 4.0);
    axisMaxFt = (ftHist.size() <= 2) ? targetFtHi : (axisMaxFt * 0.75 + targetFtHi * 0.25);
  }

  void PopulatePreviewSample(int tick) {
    wcsncpy_s(procLabel, L"Counter-Strike 2", _TRUNCATE);
    visible = true;
    fpsHist.clear();
    ftHist.clear();
    for (int i = 0; i < (int)HIST_LEN; ++i) {
      double ph = (i + tick) * 0.16;
      double fps = 128.0 + 18.0 * std::sin(ph) + 7.0 * std::cos(ph * 2.1);
      if (i == 44) fps = 89.0;
      fpsHist.push_back(fps);
      ftHist.push_back(1000.0 / fps);
    }
    curFps = fpsHist.back();
    curFrameMs = ftHist.back();
    avgFps = 129.4;
    minFps = 88.2;
    maxFps = 156.8;
    onePctLowFps = 96.5;
    axisMinFps = 70.0;
    axisMaxFps = 170.0;
    axisMaxFt = 20.0;
    if (!thermal.validGfx) { thermal.validGfx = true; thermal.gpuBusyPct = 87.0; thermal.gpuMhz = 2230; }
    if (!thermal.validFan) { thermal.validFan = true; thermal.socTempC = 74.0; thermal.fanDutyPct = 42.0; }
    if (cpuPct <= 0.1) cpuPct = 36.0;
    if (vramTotalBytes == 0) vramTotalBytes = 6ULL << 30;
    if (vramUsedBytes == 0) vramUsedBytes = 4350ULL << 20;
    if (ramTotalBytes == 0) ramTotalBytes = 10ULL << 30;
    if (ramUsedBytes == 0) ramUsedBytes = 6400ULL << 20;
  }
};

// ---------------------------------------------------------------------------
// GDI+ Sleek Layered Renderer
// ---------------------------------------------------------------------------
void AddRoundedRectPath(Gdiplus::GraphicsPath& path, float x, float y, float w, float h, float r) {
  float d = r * 2.0f;
  path.Reset();
  path.AddArc(x, y, d, d, 180.0f, 90.0f);
  path.AddArc(x + w - d, y, d, d, 270.0f, 90.0f);
  path.AddArc(x + w - d, y + h - d, d, d, 0.0f, 90.0f);
  path.AddArc(x, y + h - d, d, d, 90.0f, 90.0f);
  path.CloseFigure();
}

Gdiplus::Color FpsColor(double fps) {
  if (fps >= 55.0) return Gdiplus::Color(255, 62, 201, 106);  // green #3EC96A
  if (fps >= 30.0) return Gdiplus::Color(255, 232, 163, 61);  // amber #E8A33D
  return Gdiplus::Color(255, 229, 83, 75);                    // red #E5534B
}

void DrawFlatTrace(Gdiplus::Graphics& g, float x, float y, float w, float h,
                   const std::vector<double>& vals, double yMin, double yMax,
                   const Gdiplus::Color& lineCol, float strokeW) {
  if (vals.size() < 2) return;
  double den = std::max(0.001, yMax - yMin);
  size_t n = vals.size();
  std::vector<Gdiplus::PointF> pts;
  pts.reserve(n);
  for (size_t i = 0; i < n; ++i) {
    double v = std::clamp(vals[i], yMin, yMax);
    float px = x + w * (float)i / (float)(n - 1);
    float norm = (float)((v - yMin) / den);
    float py = y + h - 1.0f - (h - 2.0f) * norm;
    pts.emplace_back(px, py);
  }
  Gdiplus::Pen pen(lineCol, strokeW);
  pen.SetLineJoin(Gdiplus::LineJoinMiter);
  g.DrawLines(&pen, pts.data(), (INT)pts.size());
}

PswHudShm* CreateHudShm(HANDLE& outMap) {
  PSECURITY_DESCRIPTOR pSD = nullptr;
  SECURITY_ATTRIBUTES sa{};
  SECURITY_ATTRIBUTES* pSa = nullptr;
  if (ConvertStringSecurityDescriptorToSecurityDescriptorW(
        L"D:(A;;GA;;;SY)(A;;GA;;;BA)(A;;GRGW;;;AU)(A;;GRGW;;;WD)S:(ML;;NW;;;LW)",
        SDDL_REVISION_1, &pSD, nullptr)) {
    sa.nLength = sizeof(sa);
    sa.lpSecurityDescriptor = pSD;
    sa.bInheritHandle = FALSE;
    pSa = &sa;
  }
  outMap = CreateFileMappingW(INVALID_HANDLE_VALUE, pSa, PAGE_READWRITE, 0, sizeof(PswHudShm), HUD_SHM_NAME);
  if (pSD) LocalFree(pSD);
  if (!outMap) return nullptr;
  void* p = MapViewOfFile(outMap, FILE_MAP_ALL_ACCESS, 0, 0, sizeof(PswHudShm));
  if (!p) {
    CloseHandle(outMap);
    outMap = nullptr;
    return nullptr;
  }
  auto* hud = reinterpret_cast<PswHudShm*>(p);
  ZeroMemory(hud, sizeof(PswHudShm));
  hud->magic = HUD_SHM_MAGIC;
  hud->version = HUD_SHM_VERSION;
  return hud;
}

void RenderOverlayWindow(HWND hwnd, const OverlayState& st, PswHudShm* hudShm, bool forceAlways, bool previewMode) {
  if (!st.visible) {
    if (hudShm) {
      InterlockedExchange(&hudShm->visible, 0);
      hudShm->targetPid = 0;
      MemoryBarrier();
      InterlockedIncrement(&hudShm->seq);
    }
    ShowWindow(hwnd, SW_HIDE);
    return;
  }

  // Pick monitor of foreground window (or primary)
  HWND fg = GetForegroundWindow();
  HMONITOR hMon = MonitorFromWindow(fg ? fg : hwnd, MONITOR_DEFAULTTONEAREST);
  MONITORINFO mi{};
  mi.cbSize = sizeof(mi);
  if (!GetMonitorInfoW(hMon, &mi)) {
    mi.rcMonitor = { 0, 0, GetSystemMetrics(SM_CXSCREEN), GetSystemMetrics(SM_CYSCREEN) };
  }
  int monH = std::max(720, (int)(mi.rcMonitor.bottom - mi.rcMonitor.top));
  float s = std::clamp((float)monH / 1080.0f, 0.85f, 2.25f);

  const int W = (int)std::lround(236.0f * s);
  const int H = (int)std::lround(142.0f * s);
  const int margin = (int)std::lround(14.0f * s);
  const int posX = mi.rcMonitor.right - W - margin;
  const int posY = mi.rcMonitor.top + margin;

  HDC screenDc = GetDC(nullptr);
  HDC memDc = CreateCompatibleDC(screenDc);
  BITMAPINFO bmi{};
  bmi.bmiHeader.biSize = sizeof(BITMAPINFOHEADER);
  bmi.bmiHeader.biWidth = W;
  bmi.bmiHeader.biHeight = -H; // top-down DIB
  bmi.bmiHeader.biPlanes = 1;
  bmi.bmiHeader.biBitCount = 32;
  bmi.bmiHeader.biCompression = BI_RGB;
  void* bits = nullptr;
  HBITMAP bmp = CreateDIBSection(screenDc, &bmi, DIB_RGB_COLORS, &bits, nullptr, 0);
  HGDIOBJ oldBmp = SelectObject(memDc, bmp);
  if (bits) ZeroMemory(bits, (size_t)W * H * 4);

  {
    Gdiplus::Graphics g(memDc);
    g.SetSmoothingMode(Gdiplus::SmoothingModeAntiAlias);
    g.SetTextRenderingHint(Gdiplus::TextRenderingHintAntiAliasGridFit);
    g.SetPixelOffsetMode(Gdiplus::PixelOffsetModeHalf);

    // Clean, minimal flat dark panel (RTSS / Steam / MangoHud style)
    Gdiplus::GraphicsPath panelPath;
    AddRoundedRectPath(panelPath, 0.5f, 0.5f, (float)W - 1.0f, (float)H - 1.0f, 3.0f * s);
    Gdiplus::SolidBrush bgBr(Gdiplus::Color(202, 10, 12, 15));
    g.FillPath(&bgBr, &panelPath);
    Gdiplus::Pen rimPen(Gdiplus::Color(36, 255, 255, 255), 1.0f);
    g.DrawPath(&rimPen, &panelPath);

    Gdiplus::FontFamily ffMono(L"Consolas");
    Gdiplus::FontFamily ffUi(L"Segoe UI");
    const Gdiplus::FontFamily* ff = (ffMono.GetLastStatus() == Gdiplus::Ok) ? &ffMono : &ffUi;

    Gdiplus::Font fFpsBig(ff, 19.5f * s, Gdiplus::FontStyleBold, Gdiplus::UnitPixel);
    Gdiplus::Font fRow(ff, 10.8f * s, Gdiplus::FontStyleRegular, Gdiplus::UnitPixel);
    Gdiplus::Font fRowBold(ff, 10.8f * s, Gdiplus::FontStyleBold, Gdiplus::UnitPixel);
    Gdiplus::Font fMeta(ff, 9.4f * s, Gdiplus::FontStyleRegular, Gdiplus::UnitPixel);

    Gdiplus::SolidBrush brText(Gdiplus::Color(245, 236, 238, 240));
    Gdiplus::SolidBrush brLabel(Gdiplus::Color(220, 146, 152, 160));
    Gdiplus::SolidBrush brDim(Gdiplus::Color(195, 118, 124, 132));
    Gdiplus::SolidBrush brAmber(Gdiplus::Color(255, 232, 163, 61));
    Gdiplus::SolidBrush brRed(Gdiplus::Color(255, 229, 83, 75));

    Gdiplus::StringFormat sfLeft;
    sfLeft.SetFormatFlags(Gdiplus::StringFormatFlagsNoWrap);
    Gdiplus::StringFormat sfRight;
    sfRight.SetAlignment(Gdiplus::StringAlignmentFar);
    sfRight.SetFormatFlags(Gdiplus::StringFormatFlagsNoWrap);

    const float padX = 10.0f * s;
    const float innerW = (float)W - 2.0f * padX;
    wchar_t buf[128]{};

    // --- Row 0: Primary FPS + Frametime (left) | AVG + 1% LOW (right) ---
    bool staleFrame = (!previewMode && !forceAlways && st.lastActiveSeenMs > 0 &&
                       (GetTickMs64() - st.lastActiveSeenMs) > 3000ULL);
    bool hasFps = (!staleFrame && st.curFps > 0.1);
    Gdiplus::Color fpsCol = hasFps ? FpsColor(st.curFps) : Gdiplus::Color(220, 170, 175, 182);
    Gdiplus::SolidBrush brFps(fpsCol);

    if (hasFps) swprintf_s(buf, _countof(buf), L"%.0f", st.curFps);
    else wcscpy_s(buf, L"--");
    Gdiplus::RectF rFpsNum(padX, 6.0f * s, 50.0f * s, 23.0f * s);
    g.DrawString(buf, -1, &fFpsBig, rFpsNum, &sfLeft, &brFps);

    if (hasFps) swprintf_s(buf, _countof(buf), L"FPS  %.1f ms", st.curFrameMs);
    else wcscpy_s(buf, L"FPS  -- ms");
    Gdiplus::RectF rFpsMs(padX + 46.0f * s, 13.5f * s, 86.0f * s, 14.0f * s);
    g.DrawString(buf, -1, &fMeta, rFpsMs, &sfLeft, &brLabel);

    if (st.avgFps > 0.1) swprintf_s(buf, _countof(buf), L"AVG %3.0f", st.avgFps);
    else wcscpy_s(buf, L"AVG  --");
    Gdiplus::RectF rAvg(padX + innerW - 76.0f * s, 7.5f * s, 76.0f * s, 12.0f * s);
    g.DrawString(buf, -1, &fMeta, rAvg, &sfRight, &brDim);

    if (st.onePctLowFps > 0.1) swprintf_s(buf, _countof(buf), L"1%%  %3.0f", st.onePctLowFps);
    else wcscpy_s(buf, L"1%%   --");
    Gdiplus::RectF rLow(padX + innerW - 76.0f * s, 18.5f * s, 76.0f * s, 12.0f * s);
    g.DrawString(buf, -1, &fMeta, rLow, &sfRight, &brLabel);

    // --- Row 1: Minimal flat frametime line (no nested card, no gradient) ---
    float ftY = 33.5f * s;
    float ftH = 19.0f * s;
    Gdiplus::Pen basePen(Gdiplus::Color(22, 255, 255, 255), 1.0f);
    g.DrawLine(&basePen, padX, ftY + ftH * 0.5f, padX + innerW, ftY + ftH * 0.5f);
    DrawFlatTrace(g, padX, ftY, innerW, ftH, st.ftHist, 0.0, st.axisMaxFt,
                  Gdiplus::Color(220, 165, 198, 232), std::max(1.15f, 1.25f * s));

    // Subtle hairline divider
    float divY = 56.5f * s;
    Gdiplus::Pen divPen(Gdiplus::Color(30, 255, 255, 255), 1.0f);
    g.DrawLine(&divPen, padX, divY, padX + innerW, divY);

    // --- Tabular telemetry rows (GPU / VRAM / RAM / CPU+FAN) ---
    float rowY = 62.5f * s;
    const float rowStep = 18.5f * s;
    const float lblW = 42.0f * s;

    // GPU row
    g.DrawString(L"GPU", -1, &fRow, Gdiplus::RectF(padX, rowY, lblW, 15.0f * s), &sfLeft, &brLabel);
    Gdiplus::SolidBrush* gpuValBr = &brText;
    if (st.thermal.validFan && st.thermal.socTempC >= 92.0) gpuValBr = &brRed;
    else if (st.thermal.validFan && st.thermal.socTempC >= 84.0) gpuValBr = &brAmber;
    if (st.thermal.validGfx && st.thermal.validFan)
      swprintf_s(buf, _countof(buf), L"%3.0f%%  %4d MHz  %2.0f C", st.thermal.gpuBusyPct, st.thermal.gpuMhz, st.thermal.socTempC);
    else if (st.thermal.validGfx)
      swprintf_s(buf, _countof(buf), L"%3.0f%%  %4d MHz", st.thermal.gpuBusyPct, st.thermal.gpuMhz);
    else if (st.thermal.validFan)
      swprintf_s(buf, _countof(buf), L"%2.0f C", st.thermal.socTempC);
    else
      wcscpy_s(buf, L"--");
    g.DrawString(buf, -1, &fRow, Gdiplus::RectF(padX + lblW, rowY, innerW - lblW, 15.0f * s), &sfRight, gpuValBr);

    // VRAM row
    rowY += rowStep;
    double vUsedGb = (double)st.vramUsedBytes / (1024.0 * 1024.0 * 1024.0);
    double vTotGb = (double)st.vramTotalBytes / (1024.0 * 1024.0 * 1024.0);
    double vFrac = (st.vramTotalBytes > 0) ? ((double)st.vramUsedBytes / (double)st.vramTotalBytes) : 0.0;
    Gdiplus::SolidBrush* vramBr = (vFrac >= 0.94) ? &brRed : (vFrac >= 0.85) ? &brAmber : &brText;
    g.DrawString(L"VRAM", -1, &fRow, Gdiplus::RectF(padX, rowY, lblW, 15.0f * s), &sfLeft, &brLabel);
    if (st.vramTotalBytes > 0)
      swprintf_s(buf, _countof(buf), L"%4.1f / %4.1f GB  %2.0f%%", vUsedGb, vTotGb, vFrac * 100.0);
    else
      wcscpy_s(buf, L"--");
    g.DrawString(buf, -1, &fRow, Gdiplus::RectF(padX + lblW, rowY, innerW - lblW, 15.0f * s), &sfRight, vramBr);

    // System RAM row (dedicated, clearly visible)
    rowY += rowStep;
    double rUsedGb = (double)st.ramUsedBytes / (1024.0 * 1024.0 * 1024.0);
    double rTotGb = (double)st.ramTotalBytes / (1024.0 * 1024.0 * 1024.0);
    double rFrac = (st.ramTotalBytes > 0) ? ((double)st.ramUsedBytes / (double)st.ramTotalBytes) : 0.0;
    Gdiplus::SolidBrush* ramBr = (rFrac >= 0.93) ? &brRed : (rFrac >= 0.85) ? &brAmber : &brText;
    g.DrawString(L"RAM", -1, &fRow, Gdiplus::RectF(padX, rowY, lblW, 15.0f * s), &sfLeft, &brLabel);
    if (st.ramTotalBytes > 0)
      swprintf_s(buf, _countof(buf), L"%4.1f / %4.1f GB  %2.0f%%", rUsedGb, rTotGb, rFrac * 100.0);
    else
      wcscpy_s(buf, L"--");
    g.DrawString(buf, -1, &fRow, Gdiplus::RectF(padX + lblW, rowY, innerW - lblW, 15.0f * s), &sfRight, ramBr);

    // CPU + FAN row
    rowY += rowStep;
    g.DrawString(L"CPU", -1, &fRow, Gdiplus::RectF(padX, rowY, 34.0f * s, 15.0f * s), &sfLeft, &brLabel);
    swprintf_s(buf, _countof(buf), L"%2.0f%%", st.cpuPct);
    g.DrawString(buf, -1, &fRowBold, Gdiplus::RectF(padX + 34.0f * s, rowY, 44.0f * s, 15.0f * s), &sfLeft, &brText);

    if (st.thermal.validFan)
      swprintf_s(buf, _countof(buf), L"FAN %2.0f%%", st.thermal.fanDutyPct);
    else
      wcscpy_s(buf, L"FAN  --");
    g.DrawString(buf, -1, &fRow, Gdiplus::RectF(padX + innerW - 76.0f * s, rowY, 76.0f * s, 15.0f * s), &sfRight, &brLabel);
  }

  if (hudShm && bits) {
    uint32_t copyW = std::min<uint32_t>((uint32_t)W, HUD_SHM_MAX_W);
    uint32_t copyH = std::min<uint32_t>((uint32_t)H, HUD_SHM_MAX_H);
    const uint8_t* srcRows = reinterpret_cast<const uint8_t*>(bits);
    if (copyW == (uint32_t)W) {
      std::memcpy(hudShm->pixels, srcRows, (size_t)copyW * copyH * 4u);
    } else {
      for (uint32_t y = 0; y < copyH; ++y) {
        std::memcpy(hudShm->pixels + (size_t)y * copyW * 4u, srcRows + (size_t)y * (size_t)W * 4u, (size_t)copyW * 4u);
      }
    }
    hudShm->width = copyW;
    hudShm->height = copyH;
    hudShm->marginPx = (uint32_t)std::max(0, margin);
    hudShm->targetPid = st.activePid;
    hudShm->updatedMs = GetTickCount64();
    MemoryBarrier();
    InterlockedIncrement(&hudShm->seq);
    InterlockedExchange(&hudShm->visible, 1);
  }

  ULONGLONG nowHudMs = GetTickCount64();
  // Hold UMD compositor ownership for 6s across DX11 loading stalls and defer layered fallback
  // for 350ms right after game lock-on so DX11 never flashes GDI+ layered window before UMD takes over.
  bool umdDrawing = (!previewMode && !forceAlways && hudShm && st.activePid != 0 &&
                     hudShm->umdActivePid == st.activePid &&
                     (nowHudMs - hudShm->umdActiveMs) <= 6000ULL);
  bool umdStartupGrace = (!previewMode && !forceAlways && st.activePid != 0 &&
                          st.lockStartMs != 0 && (nowHudMs - st.lockStartMs) < 350ULL);

  if (umdDrawing || umdStartupGrace) {
    if (IsWindowVisible(hwnd))
      ShowWindow(hwnd, SW_HIDE);
  } else {
    POINT srcPt{ 0, 0 };
    POINT dstPt{ posX, posY };
    SIZE  wndSz{ W, H };
    BLENDFUNCTION bf{};
    bf.BlendOp = AC_SRC_OVER;
    bf.SourceConstantAlpha = 255;
    bf.AlphaFormat = AC_SRC_ALPHA;

    if (!IsWindowVisible(hwnd))
      ShowWindow(hwnd, SW_SHOWNOACTIVATE);

    UpdateLayeredWindow(hwnd, screenDc, &dstPt, &wndSz, memDc, &srcPt, 0, &bf, ULW_ALPHA);
  }

  SelectObject(memDc, oldBmp);
  DeleteObject(bmp);
  DeleteDC(memDc);
  ReleaseDC(nullptr, screenDc);
}

LRESULT CALLBACK OverlayWndProc(HWND hwnd, UINT msg, WPARAM wp, LPARAM lp) {
  if (msg == WM_NCHITTEST)
    return HTTRANSPARENT;
  if (msg == WM_MOUSEACTIVATE)
    return MA_NOACTIVATE;
  if (msg == WM_DESTROY) {
    PostQuitMessage(0);
    return 0;
  }
  return DefWindowProcW(hwnd, msg, wp, lp);
}

int RunOverlayGui(bool forceAlways, bool previewMode) {
  HANDLE hUiMutex = CreateMutexW(nullptr, TRUE, MUTEX_UI);
  if (!hUiMutex || GetLastError() == ERROR_ALREADY_EXISTS) {
    if (hUiMutex) CloseHandle(hUiMutex);
    return 0;
  }
  HANDLE hStopEvt = CreateEventW(nullptr, TRUE, FALSE, EVENT_STOP_UI);

  SetProcessDpiAwarenessContext(DPI_AWARENESS_CONTEXT_PER_MONITOR_AWARE_V2);

  Gdiplus::GdiplusStartupInput gdiIn{};
  ULONG_PTR gdiToken = 0;
  Gdiplus::GdiplusStartup(&gdiToken, &gdiIn, nullptr);

  WNDCLASSEXW wc{};
  wc.cbSize = sizeof(wc);
  wc.lpfnWndProc = OverlayWndProc;
  wc.hInstance = GetModuleHandleW(nullptr);
  wc.lpszClassName = L"PSWloaderOverlayWnd";
  RegisterClassExW(&wc);

  HWND hwnd = CreateWindowExW(
    WS_EX_TOPMOST | WS_EX_TRANSPARENT | WS_EX_LAYERED | WS_EX_NOACTIVATE | WS_EX_TOOLWINDOW,
    wc.lpszClassName, L"PSWloader FPS Overlay",
    WS_POPUP, 0, 0, 320, 260,
    nullptr, nullptr, wc.hInstance, nullptr);

  if (!hwnd) {
    Gdiplus::GdiplusShutdown(gdiToken);
    if (hStopEvt) CloseHandle(hStopEvt);
    ReleaseMutex(hUiMutex);
    CloseHandle(hUiMutex);
    return 1;
  }

  OverlayState st{};
  st.always = forceAlways;
  st.preview = previewMode;
  st.vramTotalBytes = QueryTotalDedicatedVramBytes();

  PdhSampler pdh;
  pdh.Init();

  HANDLE hHudShmMap = nullptr;
  PswHudShm* hudShm = CreateHudShm(hHudShmMap);

  ShmOverlayData* shm = nullptr;
  HANDLE hShmMap = nullptr;

  // Fallback in-process ETW if user ran elevated without collector task
  HANDLE hFallbackEtwThread = nullptr;
  HANDLE hFallbackShm = nullptr;

  uint64_t lastSysSampleMs = 0;
  uint64_t lastRegCheckMs = 0;
  uint64_t lastTopmostMs = 0;
  int tickCount = 0;

  MSG msg{};
  for (;;) {
    while (PeekMessageW(&msg, nullptr, 0, 0, PM_REMOVE)) {
      if (msg.message == WM_QUIT)
        goto done;
      TranslateMessage(&msg);
      DispatchMessageW(&msg);
    }

    if (hStopEvt && WaitForSingleObject(hStopEvt, 0) == WAIT_OBJECT_0)
      break;

    uint64_t nowMs = GetTickMs64();

    // Check user toggle every 2s (unless preview/always CLI flags are set)
    if (!previewMode && !forceAlways && (nowMs - lastRegCheckMs >= 2000ULL || lastRegCheckMs == 0)) {
      lastRegCheckMs = nowMs;
      if (!IsOverlayRegistryEnabled())
        break;
    }

    // Try opening SYSTEM collector shared memory if not yet attached
    if (!shm && !previewMode) {
      hShmMap = CreateWorldReadableShm(false, &shm);
      if (!shm && !hFallbackEtwThread) {
        // Check if elevated -> can self-collect if collector task isn't running yet
        HANDLE hTok = nullptr;
        TOKEN_ELEVATION elev{};
        DWORD retSz = 0;
        if (OpenProcessToken(GetCurrentProcess(), TOKEN_QUERY, &hTok)) {
          if (GetTokenInformation(hTok, TokenElevation, &elev, sizeof(elev), &retSz) && elev.TokenIsElevated) {
            LARGE_INTEGER freq{};
            QueryPerformanceFrequency(&freq);
            if (freq.QuadPart > 0) g_qpcFreq = freq.QuadPart;
            g_selfPid = GetCurrentProcessId();
            hFallbackShm = CreateWorldReadableShm(true, &g_collShm);
            if (hFallbackShm && StartEtwSessionAndProviders()) {
              hFallbackEtwThread = CreateThread(nullptr, 0, EtwProcessThread, nullptr, 0, nullptr);
              shm = g_collShm;
            }
          }
          CloseHandle(hTok);
        }
      }
    }

    if (previewMode) {
      if (nowMs - lastSysSampleMs >= 500ULL) {
        lastSysSampleMs = nowMs;
        ReadThermalJsonl(st.thermal);
        ReadKmdPs5Modes(st.thermal);
        MEMORYSTATUSEX msx{};
      msx.dwLength = sizeof(msx);
        if (GlobalMemoryStatusEx(&msx)) {
          st.ramTotalBytes = msx.ullTotalPhys;
          st.ramUsedBytes = msx.ullTotalPhys - msx.ullAvailPhys;
        }
        pdh.Sample(st.cpuPct, st.vramUsedBytes);
      }
      st.PopulatePreviewSample(tickCount++);
      RenderOverlayWindow(hwnd, st, hudShm, forceAlways, previewMode);
      Sleep(250);
      continue;
    }

    // Helper to find ETW slot for a given PID
    auto findSlot = [&] (DWORD pid) -> const ShmProcSlot* {
      if (!shm || pid <= 4) return nullptr;
      for (int i = 0; i < (int)SHM_MAX_PROCS; ++i) {
        if ((DWORD)shm->slots[i].pid == pid)
          return &shm->slots[i];
      }
      return nullptr;
    };

    // Detect foreground window PID & whether it is a candidate 3D game
    DWORD fgPid = 0;
    HWND fgWnd = GetForegroundWindow();
    if (fgWnd) GetWindowThreadProcessId(fgWnd, &fgPid);

    wchar_t fgPathLower[MAX_PATH]{};
    wchar_t fgLower[64]{};
    bool gotFgName = (fgPid > 4 && GetProcessLowerPathAndName(fgPid, fgPathLower, _countof(fgPathLower),
                                                               fgLower, _countof(fgLower)));
    bool isGameCand = (gotFgName && fgPid != GetCurrentProcessId() &&
                       !IsIgnoredProcessName(fgLower) &&
                       !IsIgnoredProcessPath(fgPathLower) &&
                       !IsShellWindowClass(fgWnd));
    bool isTransientFg = (!fgWnd || fgPid <= 4 || fgPid == GetCurrentProcessId() ||
                          (gotFgName && IsTransientOverlayOrShellName(fgLower)));

    const ShmProcSlot* fgSlot = isGameCand ? findSlot(fgPid) : nullptr;
    bool fgPresentingNow = false;
    if (fgSlot && IsGameSizedWindow(fgWnd)) {
      LONGLONG ageMs = (LONGLONG)nowMs - fgSlot->lastPresentTickMs;
      if (ageMs >= 0 && ageMs <= 2500LL && fgSlot->totalPresents >= 15)
        fgPresentingNow = true;
    }

    // Also allow DXVK UMD heartbeat to lock onto a foreground game immediately
    if (!fgPresentingNow && isGameCand && hudShm && hudShm->umdActivePid == fgPid &&
        (nowMs - hudShm->umdActiveMs) <= 2500ULL) {
      fgPresentingNow = true;
    }

    if (fgPresentingNow) {
      if (st.activePid != fgPid) {
        wchar_t disp[48]{};
        wcsncpy_s(disp, fgLower, _TRUNCATE);
        size_t dl = wcslen(disp);
        if (dl > 4 && _wcsicmp(disp + dl - 4, L".exe") == 0)
          disp[dl - 4] = L'\0';
        if (disp[0] >= L'a' && disp[0] <= L'z')
          disp[0] = (wchar_t)(disp[0] - L'a' + L'A');
        st.ResetSession(fgPid, disp);
        if (fgSlot) {
          LONG h = fgSlot->ringHead;
          st.lastReadHead = std::max<LONG>(0, h - 8);
        }
      }
      st.lostFocusSinceMs = 0;
      st.lastActiveSeenMs = nowMs;
      st.visible = true;
    } else if (st.activePid != 0) {
      // Hysteresis lock-on: keep overlay rock-steady across loading screens, shader compiles,
      // swapchain reloads, and transient focus blips without turning off and back on.
      if (!IsProcessStillAlive(st.activePid)) {
        st.activePid = 0;
        st.visible = forceAlways;
      } else {
        const ShmProcSlot* lockedSlot = findSlot(st.activePid);
        bool lockedPresentFresh = false;
        if (lockedSlot) {
          LONGLONG ageMs = (LONGLONG)nowMs - lockedSlot->lastPresentTickMs;
          if (ageMs >= 0 && ageMs <= 2500LL) {
            lockedPresentFresh = true;
            st.lastActiveSeenMs = nowMs;
          }
        }
        if (hudShm && hudShm->umdActivePid == st.activePid && (nowMs - hudShm->umdActiveMs) <= 2500ULL) {
          lockedPresentFresh = true;
          st.lastActiveSeenMs = nowMs;
        }

        if (fgPid == st.activePid) {
          // Game is still foreground and alive (e.g. loading screen / shader compile / swapchain reset):
          // NEVER hide the overlay while the foreground game is loading!
          st.lostFocusSinceMs = 0;
          st.visible = true;
        } else if (isTransientFg) {
          // Transient NULL/shell/Steam overlay window during fullscreen transition or startup
          if (st.lostFocusSinceMs == 0) st.lostFocusSinceMs = nowMs;
          if (lockedPresentFresh || (nowMs - st.lostFocusSinceMs) < 4000ULL) {
            st.visible = true;
          } else {
            st.activePid = 0;
            st.visible = forceAlways;
          }
        } else {
          // User switched focus to another real window (Alt-Tab): hold 1.5s to ignore popups, then hide cleanly
          if (st.lostFocusSinceMs == 0) st.lostFocusSinceMs = nowMs;
          if ((nowMs - st.lostFocusSinceMs) < 1500ULL) {
            st.visible = true;
          } else {
            st.activePid = 0;
            st.visible = forceAlways;
          }
        }
      }
    } else if (forceAlways) {
      st.visible = true;
    } else {
      st.visible = false;
    }

    // Consume newly produced frame delta microseconds for the locked game PID
    if (st.visible && st.activePid != 0) {
      const ShmProcSlot* activeSlot = findSlot(st.activePid);
      if (activeSlot) {
        LONG head = activeSlot->ringHead;
        MemoryBarrier();
        LONG start = st.lastReadHead;
        if (head - start > (LONG)SHM_RING_SIZE)
          start = head - (LONG)SHM_RING_SIZE;

        std::vector<double> batchMs;
        for (LONG k = start; k < head; ++k) {
          uint32_t us = activeSlot->frameUs[k & SHM_RING_MASK];
          if (us > 0) batchMs.push_back((double)us / 1000.0);
        }
        st.lastReadHead = head;
        if (!batchMs.empty()) {
          st.lastActiveSeenMs = nowMs;
          st.FeedFrames(batchMs);
        }
      }
    }

    if (st.visible && (nowMs - lastSysSampleMs >= 500ULL || lastSysSampleMs == 0)) {
      lastSysSampleMs = nowMs;
      ReadThermalJsonl(st.thermal);
      ReadKmdPs5Modes(st.thermal);
      MEMORYSTATUSEX msx{};
      msx.dwLength = sizeof(msx);
      if (GlobalMemoryStatusEx(&msx)) {
        st.ramTotalBytes = msx.ullTotalPhys;
        st.ramUsedBytes = msx.ullTotalPhys - msx.ullAvailPhys;
      }
      pdh.Sample(st.cpuPct, st.vramUsedBytes);
    }

    RenderOverlayWindow(hwnd, st, hudShm, forceAlways, previewMode);

    if (st.visible && (nowMs - lastTopmostMs >= 2000ULL)) {
      lastTopmostMs = nowMs;
      SetWindowPos(hwnd, HWND_TOPMOST, 0, 0, 0, 0,
                   SWP_NOMOVE | SWP_NOSIZE | SWP_NOACTIVATE | SWP_NOOWNERZORDER);
    }

    Sleep(st.visible ? 250 : 400);
  }

done:
  if (hudShm) {
    InterlockedExchange(&hudShm->visible, 0);
    hudShm->targetPid = 0;
    UnmapViewOfFile(hudShm);
    hudShm = nullptr;
  }
  if (hHudShmMap) {
    CloseHandle(hHudShmMap);
    hHudShmMap = nullptr;
  }
  DestroyWindow(hwnd);
  if (hFallbackEtwThread) {
    if (g_traceHandle != INVALID_PROCESSTRACE_HANDLE) CloseTrace(g_traceHandle);
    StopExistingTraceSession();
    WaitForSingleObject(hFallbackEtwThread, 1500);
    CloseHandle(hFallbackEtwThread);
  }
  if (hFallbackShm) {
    if (g_collShm) UnmapViewOfFile(g_collShm);
    CloseHandle(hFallbackShm);
    g_collShm = nullptr;
  } else if (hShmMap) {
    if (shm) UnmapViewOfFile(shm);
    CloseHandle(hShmMap);
  }
  Gdiplus::GdiplusShutdown(gdiToken);
  if (hStopEvt) CloseHandle(hStopEvt);
  ReleaseMutex(hUiMutex);
  CloseHandle(hUiMutex);
  return 0;
}

} // namespace

int WINAPI wWinMain(HINSTANCE, HINSTANCE, PWSTR, int) {
  int argc = 0;
  LPWSTR* argv = CommandLineToArgvW(GetCommandLineW(), &argc);
  bool collector = false, stopCollector = false, stopUi = false, always = false, preview = false;
  if (argv) {
    for (int i = 1; i < argc; ++i) {
      if (_wcsicmp(argv[i], L"--collector") == 0) collector = true;
      else if (_wcsicmp(argv[i], L"--stop-collector") == 0) stopCollector = true;
      else if (_wcsicmp(argv[i], L"--stop") == 0) stopUi = true;
      else if (_wcsicmp(argv[i], L"--always") == 0) always = true;
      else if (_wcsicmp(argv[i], L"--preview") == 0) preview = true;
    }
    LocalFree(argv);
  }

  if (stopCollector) {
    HANDLE e = OpenEventW(EVENT_MODIFY_STATE, FALSE, EVENT_STOP_COLL);
    if (e) { SetEvent(e); CloseHandle(e); }
    return 0;
  }
  if (stopUi) {
    HANDLE e = OpenEventW(EVENT_MODIFY_STATE, FALSE, EVENT_STOP_UI);
    if (e) { SetEvent(e); CloseHandle(e); }
    return 0;
  }
  if (collector)
    return RunCollectorMode();

  return RunOverlayGui(always, preview);
}
