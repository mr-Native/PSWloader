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
#include <sddl.h>
#include <dbt.h>
#include <hidsdi.h>
#include <hidpi.h>
#include <setupapi.h>
#include <shellapi.h>
#include <shobjidl.h>
#include <objbase.h>
#include <psapi.h>
#include <tlhelp32.h>

#include <algorithm>
#include <atomic>
#include <cmath>
#include <cstdint>
#include <cstdio>
#include <cstring>
#include <cwchar>
#include <cwctype>
#include <memory>
#include <mutex>
#include <string>
#include <thread>
#include <vector>

namespace {

// ---------------------------------------------------------------------------
// Constants & Shared IPC
// ---------------------------------------------------------------------------
constexpr uint16_t SONY_VID            = 0x054Cu;
constexpr uint16_t PID_DUALSENSE       = 0x0CE6u;
constexpr uint16_t PID_DUALSENSE_EDGE  = 0x0DF2u;

constexpr wchar_t MUTEX_NAME[]         = L"Local\\PSWloaderController";
constexpr wchar_t EVENT_STOP_NAME[]    = L"Local\\PSWloaderControllerStop";
constexpr wchar_t EVENT_DISCONNECT_NAME[] = L"Local\\PSWloaderControllerDisconnect";
constexpr DWORD   IOCTL_BTH_DISCONNECT_DEVICE_CODE = 0x0041000Cu;
constexpr wchar_t REG_CTRL_KEY[]       = L"Software\\PSWloader\\Controller";
constexpr wchar_t REG_CTRL_KEY_LM[]    = L"SOFTWARE\\PSWloader\\Controller";
constexpr wchar_t REG_CTRL_STATUS[]    = L"Software\\PSWloader\\Controller\\Status";
constexpr wchar_t REG_CONSOLE_LED[]    = L"SYSTEM\\CurrentControlSet\\Services\\ps5pwr\\Parameters\\Led";
constexpr wchar_t REG_DS_LED[]         = L"SYSTEM\\CurrentControlSet\\Services\\ps5btx\\Parameters\\DualSenseLed";

// Overlay shared memory structs (matching PSWOverlay.cpp exactly)
constexpr uint32_t SHM_MAGIC           = 0x5053574Fu; // 'PSWO'
constexpr uint32_t SHM_VERSION         = 1u;
constexpr uint32_t SHM_MAX_PROCS       = 32u;
constexpr uint32_t SHM_RING_SIZE       = 256u;
constexpr wchar_t  SHM_NAME[]          = L"Global\\PSWloaderOverlayShm";

constexpr uint32_t HUD_SHM_MAGIC       = 0x48575350u; // 'PSWH'
constexpr uint32_t HUD_SHM_VERSION     = 1u;
constexpr wchar_t  HUD_SHM_NAME[]      = L"Local\\PSWloaderOverlayHud";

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

struct PswHudShmHeader {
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
};

// DualSense constants (from Linux drivers/hid/hid-playstation.c)
constexpr uint8_t DS_INPUT_REPORT_USB               = 0x01u;
constexpr uint8_t DS_INPUT_REPORT_BT                = 0x31u;
constexpr uint8_t DS_OUTPUT_REPORT_USB              = 0x02u;
constexpr uint8_t DS_OUTPUT_REPORT_BT               = 0x31u;
constexpr uint8_t DS_FEATURE_REPORT_CALIBRATION_BT  = 0x05u;
constexpr uint8_t DS_OUTPUT_TAG                     = 0x10u;

constexpr uint8_t DS_VALID_FLAG1_LIGHTBAR           = 0x04u;
constexpr uint8_t DS_VALID_FLAG1_PLAYER_LEDS        = 0x10u;
constexpr uint8_t DS_VALID_FLAG2_LIGHTBAR_SETUP     = 0x02u;
constexpr uint8_t DS_LIGHTBAR_SETUP_LIGHT_OUT       = 0x02u;
constexpr uint8_t DS_PLAYER_LED_1                   = 0x04u; // Center white dot (PS5 Player 1)

// Button bitmasks
constexpr uint8_t BTN0_SQUARE    = 1u << 4;
constexpr uint8_t BTN0_CROSS     = 1u << 5;
constexpr uint8_t BTN0_CIRCLE    = 1u << 6;
constexpr uint8_t BTN0_TRIANGLE  = 1u << 7;

constexpr uint8_t BTN1_L1        = 1u << 0;
constexpr uint8_t BTN1_R1        = 1u << 1;
constexpr uint8_t BTN1_L2        = 1u << 2;
constexpr uint8_t BTN1_R2        = 1u << 3;
constexpr uint8_t BTN1_CREATE    = 1u << 4;
constexpr uint8_t BTN1_OPTIONS   = 1u << 5;
constexpr uint8_t BTN1_L3        = 1u << 6;
constexpr uint8_t BTN1_R3        = 1u << 7;

constexpr uint8_t BTN2_PS        = 1u << 0;
constexpr uint8_t BTN2_TOUCHPAD  = 1u << 1;
constexpr uint8_t BTN2_MUTE      = 1u << 2;

// ---------------------------------------------------------------------------
// Configuration & RGB helpers
// ---------------------------------------------------------------------------
struct ControllerConfig {
  uint32_t ledMode        = 0;          // 0=Default (Console LED sync), 1=Static, 2=RGB Flow
  uint32_t staticColor    = 0x0032C3FF; // 0x00RRGGBB (Iceblue default)
  uint32_t brightness     = 100;        // 0..100
  uint32_t flowSpeed      = 40;         // 1..100 %
  uint32_t desktopControl = 1;          // 0/1
  uint32_t muteButton     = 1;          // 0/1 (Mute button maps to VK_VOLUME_MUTE in Desktop mode)
  uint32_t cursorSpeed    = 100;        // 20..200 % (Left Stick cursor speed)
  uint32_t touchpadSpeed  = 100;        // 20..200 % (Touchpad cursor speed)
  uint32_t allowGameLed   = 0;          // 0=PSWloader overrides (default), 1=Let game control LED
  uint32_t btEnhancedMode = 0;          // 0=Standard BT HID (0x01, max game/joy.cpl compat), 1=Sony extended (0x31, RGB/touchpad/battery)

  // Console LED state (HKLM\SYSTEM\CurrentControlSet\Services\ps5pwr\Parameters\Led)
  uint32_t consoleColor      = 3;       // 0=blue, 1=white, 2=amber, 3=ice (default), 4=mix
  uint32_t consoleBrightness = 50;      // 0..100
  uint32_t consoleMix        = 0x00006464; // blue | (white<<8) | (amber<<16)
};

struct RgbColor {
  uint8_t r = 0, g = 0, b = 0;
  bool operator==(const RgbColor& o) const { return r == o.r && g == o.g && b == o.b; }
  bool operator!=(const RgbColor& o) const { return !(*this == o); }
  uint32_t toDword() const { return (uint32_t(r) << 16) | (uint32_t(g) << 8) | uint32_t(b); }
};

uint32_t g_crc32Table[256];
void InitCrc32Table() {
  for (uint32_t i = 0; i < 256; ++i) {
    uint32_t c = i;
    for (int b = 0; b < 8; ++b)
      c = (c >> 1) ^ ((c & 1u) ? 0xEDB88320u : 0u);
    g_crc32Table[i] = c;
  }
}

uint32_t ComputeBtCrc32(const uint8_t* data, size_t len) {
  uint32_t crc = 0xFFFFFFFFu;
  // DualSense Bluetooth output report CRC seed byte is 0xA2
  uint8_t seed = 0xA2u;
  crc = g_crc32Table[(crc ^ seed) & 0xFFu] ^ (crc >> 8);
  for (size_t i = 0; i < len; ++i) {
    crc = g_crc32Table[(crc ^ data[i]) & 0xFFu] ^ (crc >> 8);
  }
  return ~crc;
}

RgbColor HsvToRgb(double hDeg, double s, double v) {
  double h = std::fmod(hDeg, 360.0);
  if (h < 0.0) h += 360.0;
  double c = v * s;
  double x = c * (1.0 - std::fabs(std::fmod(h / 60.0, 2.0) - 1.0));
  double m = v - c;
  double r = 0, g = 0, b = 0;
  if (h < 60.0)       { r = c; g = x; b = 0; }
  else if (h < 120.0) { r = x; g = c; b = 0; }
  else if (h < 180.0) { r = 0; g = c; b = x; }
  else if (h < 240.0) { r = 0; g = x; b = c; }
  else if (h < 300.0) { r = x; g = 0; b = c; }
  else                { r = c; g = 0; b = x; }
  auto clampByte = [](double val) -> uint8_t {
    int iv = static_cast<int>(std::lround(val * 255.0));
    return static_cast<uint8_t>(std::clamp(iv, 0, 255));
  };
  return { clampByte(r + m), clampByte(g + m), clampByte(b + m) };
}

RgbColor ScaleRgb(RgbColor c, double factor) {
  auto sc = [&](uint8_t v) -> uint8_t {
    int iv = static_cast<int>(std::lround(v * factor));
    return static_cast<uint8_t>(std::clamp(iv, 0, 255));
  };
  return { sc(c.r), sc(c.g), sc(c.b) };
}

RgbColor ComputeConsoleSyncRgb(const ControllerConfig& cfg) {
  if (cfg.consoleBrightness == 0) {
    return { 0, 0, 0 };
  }
  RgbColor base{ 50, 195, 255 }; // Iceblue default (color == 3)
  switch (cfg.consoleColor) {
    case 0: base = { 0, 85, 255 };   break; // Blue
    case 1: base = { 225, 232, 248 }; break; // White
    case 2: base = { 255, 115, 0 };   break; // Amber
    case 3: base = { 50, 195, 255 };  break; // Ice blue (PSWloader default)
    case 4: {
      // Check PSWloader Purple preset: blue=26, white=15, amber=100 -> 0x640F1A
      constexpr uint32_t kPurpleMix = 26u | (15u << 8) | (100u << 16);
      if (cfg.consoleMix == kPurpleMix) {
        base = { 165, 50, 255 };
      } else {
        double m[3] = {
          double(cfg.consoleMix & 0xFFu),
          double((cfg.consoleMix >> 8) & 0xFFu),
          double((cfg.consoleMix >> 16) & 0xFFu)
        };
        // Same visual mix formula as PSWDashboard.ps1 Get-LedMixHex
        const double led[3][3] = {
          { 40.0, 90.0, 255.0 },
          { 255.0, 248.0, 240.0 },
          { 255.0, 80.0, 0.0 }
        };
        const double gain[3] = { 1.0, 0.7, 0.6 };
        double acc[3] = { 0.0, 0.0, 0.0 };
        for (int i = 0; i < 3; ++i) {
          double s = std::pow(std::max(0.0, m[i] / 100.0), 0.6) * gain[i];
          for (int k = 0; k < 3; ++k) acc[k] += s * led[i][k];
        }
        double mx = std::max(acc[0], std::max(acc[1], acc[2]));
        if (mx > 0.0) {
          base.r = static_cast<uint8_t>(std::clamp(int(255.0 * acc[0] / mx), 0, 255));
          base.g = static_cast<uint8_t>(std::clamp(int(255.0 * acc[1] / mx), 0, 255));
          base.b = static_cast<uint8_t>(std::clamp(int(255.0 * acc[2] / mx), 0, 255));
        }
      }
      break;
    }
    default:
      base = { 50, 195, 255 };
      break;
  }
  // Keep DualSense diffuser vivid even at 50% console brightness (0.28..1.00)
  double bNorm = std::clamp(double(cfg.consoleBrightness) / 100.0, 0.0, 1.0);
  double factor = 0.28 + 0.72 * bNorm;
  return ScaleRgb(base, factor);
}

bool ReadRegDword(HKEY root, const wchar_t* subkey, const wchar_t* name, uint32_t& out) {
  HKEY hk = nullptr;
  if (RegOpenKeyExW(root, subkey, 0, KEY_QUERY_VALUE, &hk) != ERROR_SUCCESS)
    return false;
  DWORD type = 0, val = 0, cb = sizeof(val);
  LONG rc = RegQueryValueExW(hk, name, nullptr, &type, reinterpret_cast<LPBYTE>(&val), &cb);
  RegCloseKey(hk);
  if (rc == ERROR_SUCCESS && type == REG_DWORD) {
    out = val;
    return true;
  }
  return false;
}

void WriteStatusToRegistry(bool connected, uint32_t count, const wchar_t* transport,
                           uint32_t batteryPct, bool charging, bool gameMode,
                           const std::wstring& gameExe, uint32_t currentRgb, bool manualEnabled,
                           const std::wstring& yieldedTo, bool gameOwnsLed = false,
                           uint32_t gameLedRgb = 0, bool batteryKnown = false,
                           bool btStandardMode = false) {
  HKEY hk = nullptr;
  if (RegCreateKeyExW(HKEY_CURRENT_USER, REG_CTRL_STATUS, 0, nullptr,
                      REG_OPTION_VOLATILE, KEY_SET_VALUE, nullptr, &hk, nullptr) != ERROR_SUCCESS) {
    return;
  }
  auto setDw = [&](const wchar_t* n, DWORD v) {
    RegSetValueExW(hk, n, 0, REG_DWORD, reinterpret_cast<const BYTE*>(&v), sizeof(v));
  };
  auto setSz = [&](const wchar_t* n, const wchar_t* s) {
    DWORD cb = static_cast<DWORD>((wcslen(s) + 1) * sizeof(wchar_t));
    RegSetValueExW(hk, n, 0, REG_SZ, reinterpret_cast<const BYTE*>(s), cb);
  };
  setDw(L"Connected", connected ? 1u : 0u);
  setDw(L"Count", count);
  setSz(L"Transport", transport ? transport : L"");
  setDw(L"BatteryPct", batteryPct);
  setDw(L"BatteryKnown", (connected && batteryKnown) ? 1u : 0u);
  setDw(L"Charging", charging ? 1u : 0u);
  setDw(L"GameModeActive", gameMode ? 1u : 0u);
  setSz(L"ActiveGameExe", gameExe.c_str());
  setSz(L"YieldedTo", yieldedTo.c_str());
  setDw(L"CurrentRgb", currentRgb);
  setDw(L"GameOwnsLed", gameOwnsLed ? 1u : 0u);
  setDw(L"GameLedRgb", gameLedRgb & 0xFFFFFFu);
  setDw(L"DesktopActive", (manualEnabled && !gameMode && yieldedTo.empty()) ? 1u : 0u);
  setDw(L"ManualDesktopPaused", (!manualEnabled && yieldedTo.empty()) ? 1u : 0u);
  setDw(L"BtStandardMode", btStandardMode ? 1u : 0u);
  setDw(L"Pid", GetCurrentProcessId());
  RegCloseKey(hk);
}

// Kernel bridge to ps5btx Parameters\DualSenseLed (Users read/set value ACL created by ps5btx v0.10.13+)
class DsLedBridge {
public:
  DsLedBridge() = default;
  ~DsLedBridge() { Close(); }

  void SyncPolicy(uint32_t allowGameLed, bool ownerActive, ULONGLONG nowMs) {
    if (!EnsureOpen(nowMs)) return;
    if (!syncedOnce_ || lastAllow_ != allowGameLed) {
      SetDw(L"AllowGameLed", allowGameLed ? 1u : 0u);
      lastAllow_ = allowGameLed;
    }
    uint32_t actDw = ownerActive ? 1u : 0u;
    if (!syncedOnce_ || lastActive_ != actDw) {
      SetDw(L"OwnerActive", actDw);
      lastActive_ = actDw;
    }
    if (!syncedOnce_ || (nowMs - lastBeatMs_) >= 2000ULL) {
      lastBeatMs_ = nowMs;
      beatSeq_++;
      if (beatSeq_ == 0u) beatSeq_ = 1u;
      SetDw(L"OwnerBeat", beatSeq_);
    }
    syncedOnce_ = true;
  }

  void SyncTargetRgb(uint32_t rgb, ULONGLONG nowMs) {
    rgb &= 0xFFFFFFu;
    if (!EnsureOpen(nowMs)) return;
    if (!hasRgb_ || lastRgb_ != rgb) {
      uint32_t prev = hasRgb_ ? lastRgb_ : rgb;
      SetDw(L"PrevRgb", prev);
      SetDw(L"TargetRgb", rgb);
      lastRgb_ = rgb;
      hasRgb_ = true;
    }
  }

  bool PollGameLed(uint32_t& outCount, uint32_t& outRgb, ULONGLONG nowMs) {
    if (!EnsureOpen(nowMs)) return false;
    uint32_t cnt = 0, rgb = 0;
    if (!GetDw(L"GameLedCount", cnt)) return false;
    (void)GetDw(L"GameLedRgb", rgb);
    outCount = cnt;
    outRgb = rgb & 0xFFFFFFu;
    return true;
  }

  void ReleaseOwner() {
    if (hk_) {
      SetDw(L"OwnerActive", 0u);
      lastActive_ = 0u;
    }
  }

  bool IsKernelAvailable() const { return hk_ != nullptr; }

private:
  bool EnsureOpen(ULONGLONG nowMs) {
    if (hk_) return true;
    if (lastOpenTryMs_ > 0ULL && (nowMs - lastOpenTryMs_) < 2000ULL) return false;
    lastOpenTryMs_ = nowMs;
    if (RegOpenKeyExW(HKEY_LOCAL_MACHINE, REG_DS_LED, 0, KEY_QUERY_VALUE | KEY_SET_VALUE, &hk_) != ERROR_SUCCESS) {
      hk_ = nullptr;
      return false;
    }
    syncedOnce_ = false;
    hasRgb_ = false;
    return true;
  }
  void Close() {
    if (hk_) { RegCloseKey(hk_); hk_ = nullptr; }
  }
  void SetDw(const wchar_t* name, DWORD v) {
    if (hk_) RegSetValueExW(hk_, name, 0, REG_DWORD, reinterpret_cast<const BYTE*>(&v), sizeof(v));
  }
  bool GetDw(const wchar_t* name, uint32_t& out) {
    if (!hk_) return false;
    DWORD type = 0, val = 0, cb = sizeof(val);
    if (RegQueryValueExW(hk_, name, nullptr, &type, reinterpret_cast<LPBYTE>(&val), &cb) == ERROR_SUCCESS &&
        type == REG_DWORD) {
      out = val;
      return true;
    }
    return false;
  }

  HKEY hk_ = nullptr;
  ULONGLONG lastOpenTryMs_ = 0;
  ULONGLONG lastBeatMs_ = 0;
  uint32_t beatSeq_ = 0;
  uint32_t lastAllow_ = 0;
  uint32_t lastActive_ = 0;
  uint32_t lastRgb_ = 0;
  bool syncedOnce_ = false;
  bool hasRgb_ = false;
};

ControllerConfig LoadConfig() {
  ControllerConfig c;
  auto readCtrl = [](const wchar_t* name, uint32_t& out) {
    if (!ReadRegDword(HKEY_CURRENT_USER, REG_CTRL_KEY, name, out)) {
      ReadRegDword(HKEY_LOCAL_MACHINE, REG_CTRL_KEY_LM, name, out);
    }
  };
  readCtrl(L"LedMode", c.ledMode);
  if (c.ledMode > 2u) c.ledMode = 0u;
  readCtrl(L"StaticColor", c.staticColor);
  readCtrl(L"Brightness", c.brightness);
  c.brightness = std::min<uint32_t>(c.brightness, 100u);
  readCtrl(L"FlowSpeed", c.flowSpeed);
  c.flowSpeed = std::clamp<uint32_t>(c.flowSpeed, 1u, 100u);
  readCtrl(L"DesktopControl", c.desktopControl);
  readCtrl(L"MuteButton", c.muteButton);
  c.muteButton = c.muteButton ? 1u : 0u;
  readCtrl(L"CursorSpeed", c.cursorSpeed);
  c.cursorSpeed = std::clamp<uint32_t>(c.cursorSpeed, 20u, 200u);
  readCtrl(L"TouchpadSpeed", c.touchpadSpeed);
  c.touchpadSpeed = std::clamp<uint32_t>(c.touchpadSpeed, 20u, 200u);
  readCtrl(L"AllowGameLed", c.allowGameLed);
  c.allowGameLed = c.allowGameLed ? 1u : 0u;
  readCtrl(L"BtEnhancedMode", c.btEnhancedMode);
  c.btEnhancedMode = c.btEnhancedMode ? 1u : 0u;

  ReadRegDword(HKEY_LOCAL_MACHINE, REG_CONSOLE_LED, L"Color", c.consoleColor);
  if (c.consoleColor > 4u) c.consoleColor = 3u;
  ReadRegDword(HKEY_LOCAL_MACHINE, REG_CONSOLE_LED, L"Brightness", c.consoleBrightness);
  c.consoleBrightness = std::min<uint32_t>(c.consoleBrightness, 100u);
  ReadRegDword(HKEY_LOCAL_MACHINE, REG_CONSOLE_LED, L"Mix", c.consoleMix);
  return c;
}

// ---------------------------------------------------------------------------
// Game Mode Detection (Auto Pass-Through)
// ---------------------------------------------------------------------------
std::wstring ToLowerW(const std::wstring& s) {
  std::wstring r = s;
  for (auto& ch : r) ch = static_cast<wchar_t>(towlower(ch));
  return r;
}

void GetProcessExeInfo(DWORD pid, std::wstring& outBase, std::wstring& outFullPath) {
  outBase.clear();
  outFullPath.clear();
  if (pid <= 4) return;
  HANDLE h = OpenProcess(PROCESS_QUERY_LIMITED_INFORMATION, FALSE, pid);
  if (h) {
    wchar_t buf[MAX_PATH] = {};
    DWORD sz = MAX_PATH;
    if (QueryFullProcessImageNameW(h, 0, buf, &sz)) {
      outFullPath = buf;
      const wchar_t* slash = wcsrchr(buf, L'\\');
      outBase = slash ? (slash + 1) : buf;
    }
    CloseHandle(h);
    if (!outBase.empty()) return;
  }
  // Primary Medium-IL fallback for elevated/Admin/anti-cheat processes:
  // NtQuerySystemInformation(SystemProcessIdInformation = 88) returns full NT image path without OpenProcess.
  struct PswUnicodeString {
    USHORT Length;
    USHORT MaximumLength;
    PWSTR  Buffer;
  };
  struct PswSystemProcessIdInfo {
    HANDLE           ProcessId;
    PswUnicodeString ImageName;
  };
  using FnNtQuerySysInfo = LONG (WINAPI*)(ULONG, PVOID, ULONG, PULONG);
  static FnNtQuerySysInfo pNtQuery = nullptr;
  static bool ntResolved = false;
  if (!ntResolved) {
    ntResolved = true;
    HMODULE nt = GetModuleHandleW(L"ntdll.dll");
    if (nt) {
      pNtQuery = reinterpret_cast<FnNtQuerySysInfo>(reinterpret_cast<void*>(GetProcAddress(nt, "NtQuerySystemInformation")));
    }
  }
  if (pNtQuery) {
    wchar_t ntBuf[512] = {};
    PswSystemProcessIdInfo info{};
    info.ProcessId = reinterpret_cast<HANDLE>(static_cast<uintptr_t>(pid));
    info.ImageName.Length = 0;
    info.ImageName.MaximumLength = sizeof(ntBuf);
    info.ImageName.Buffer = ntBuf;
    ULONG retLen = 0;
    if (pNtQuery(88u, &info, sizeof(info), &retLen) == 0 && info.ImageName.Buffer && info.ImageName.Length > 0) {
      size_t chars = info.ImageName.Length / sizeof(wchar_t);
      if (chars < 512) {
        outFullPath.assign(info.ImageName.Buffer, chars);
        size_t pos = outFullPath.rfind(L'\\');
        outBase = (pos != std::wstring::npos) ? outFullPath.substr(pos + 1) : outFullPath;
        if (!outBase.empty()) return;
      }
    }
  }
  // Secondary fallback when NtQuerySystemInformation is unavailable
  HANDLE snap = CreateToolhelp32Snapshot(TH32CS_SNAPPROCESS, 0);
  if (snap != INVALID_HANDLE_VALUE) {
    PROCESSENTRY32W pe{};
    pe.dwSize = sizeof(pe);
    if (Process32FirstW(snap, &pe)) {
      do {
        if (pe.th32ProcessID == pid) {
          outBase = pe.szExeFile;
          break;
        }
      } while (Process32NextW(snap, &pe));
    }
    CloseHandle(snap);
  }
}

bool IsGameInstallPath(const std::wstring& fullPathLower) {
  if (fullPathLower.empty()) return false;
  static const wchar_t* const kGameDirs[] = {
    L"\\steamapps\\common\\",
    L"\\epic games\\",
    L"\\gog galaxy\\games\\",
    L"\\xboxgames\\",
    L"\\ea games\\",
    L"\\origin games\\",
    L"\\ubisoft game launcher\\games\\",
    L"\\riot games\\",
    L"\\battle.net\\",
    L"\\rockstar games\\",
    L"\\games\\",
    L"\\lunar client\\",
    L"\\minecraft",
    L"\\prism launcher\\"
  };
  for (const auto* d : kGameDirs) {
    if (fullPathLower.find(d) != std::wstring::npos) return true;
  }
  return false;
}

bool IsDesktopNonGameApp(const std::wstring& exeLower) {
  static const wchar_t* const kNonGames[] = {
    L"explorer.exe", L"shellexperiencehost.exe", L"startmenuexperiencehost.exe",
    L"searchhost.exe", L"searchapp.exe", L"applicationframehost.exe", L"lockapp.exe",
    L"dwm.exe", L"taskmgr.exe", L"mmc.exe", L"systemsettings.exe", L"control.exe",
    L"powershell.exe", L"pwsh.exe", L"cmd.exe", L"windowsterminal.exe", L"conhost.exe",
    L"chrome.exe", L"msedge.exe", L"firefox.exe", L"brave.exe", L"opera.exe", L"vivaldi.exe",
    L"discord.exe", L"spotify.exe", L"code.exe", L"notepad.exe", L"notepad++.exe",
    L"utorrent.exe", L"qbittorrent.exe", L"vlc.exe", L"mpv.exe", L"mstsc.exe",
    L"obs64.exe", L"obs32.exe", L"streamlabs obs.exe", L"sharex.exe",
    L"anydesk.exe", L"rustdesk.exe", L"teamviewer.exe", L"parsec.exe",
    L"epicgameslauncher.exe", L"battle.net.exe", L"eadesktop.exe", L"upc.exe",
    L"galaxyclients.exe", L"xboxpcapp.exe", L"telegram.exe", L"slack.exe",
    L"ms-teams.exe", L"photos.exe", L"microsoft.photos.exe",
    L"hwinfo64.exe", L"rtss.exe", L"msiafterburner.exe", L"cpuz.exe", L"gpuz.exe",
    L"pswoverlay.exe", L"pswcontroller.exe", L"pswupdater.exe", L"tabtip.exe", L"osk.exe",
    L"textinputhost.exe", L"snippingtool.exe", L"screenclippinghost.exe",
    L"picasaphotoviewer.exe", L"potplayermini64.exe", L"potplayermini.exe",
    L"samsunginternet.exe", L"mpc-hc64.exe", L"mpc-hc.exe", L"mpc-be64.exe", L"mpc-be.exe",
    L"wmplayer.exe", L"video.ui.exe", L"i_view64.exe", L"i_view32.exe",
    L"xnviewmp.exe", L"nomacs.exe", L"imageglass.exe",
    L"zen.exe", L"arc.exe", L"librewolf.exe", L"waterfox.exe", L"floorp.exe", L"thorium.exe",
    L"stremio.exe", L"plex.exe", L"jellyfinmediaplayer.exe"
  };
  for (const auto* n : kNonGames) {
    if (exeLower == n) return true;
  }
  return false;
}

bool IsKnownBigPictureOrGameLauncher(const std::wstring& exeLower) {
  return exeLower == L"retroarch.exe" || exeLower == L"rpcs3.exe" ||
         exeLower == L"pcsx2.exe" || exeLower == L"pcsx2-qt.exe" ||
         exeLower == L"dolphin.exe" || exeLower == L"cemu.exe" ||
         exeLower == L"ryujinx.exe" || exeLower == L"yuzu.exe" ||
         exeLower == L"playnite.fullscreenapp.exe" || exeLower == L"bigbox.exe" ||
         exeLower == L"kodi.exe";
}

// Detect third-party controller mapping/LED suites (DS4Windows, DS5Windows, DSX, DualSenseX,
// reWASD, etc.). When any of these run, PSWController yields completely (closes HID handles,
// stops all LED writes and synthetic mouse/keyboard inputs) so third-party tools always win.
std::wstring DetectExternalControllerSoftware() {
  static const struct { const wchar_t* exe; const wchar_t* label; } kExternalApps[] = {
    { L"ds4windows.exe",          L"DS4Windows" },
    { L"ds5windows.exe",          L"DS5Windows" },
    { L"dsx.exe",                 L"DSX" },
    { L"dualsensex.exe",          L"DualSenseX" },
    { L"dualsensey.exe",          L"DualSenseY" },
    { L"rewasd.exe",              L"reWASD" },
    { L"rewasdengine.exe",        L"reWASD" },
    { L"joytokey.exe",            L"JoyToKey" },
    { L"antimicrox.exe",          L"AntiMicroX" },
    { L"controllercompanion.exe", L"Controller Companion" },
    { L"inputmapper.exe",         L"InputMapper" },
    { L"glossi.exe",              L"GlosSI" },
    { L"betterjoy.exe",           L"BetterJoy" },
    { L"xoutput.exe",             L"XOutput" },
    { L"ds4tool.exe",             L"DS4Tool" }
  };
  HANDLE snap = CreateToolhelp32Snapshot(TH32CS_SNAPPROCESS, 0);
  if (snap == INVALID_HANDLE_VALUE) return L"";
  PROCESSENTRY32W pe{};
  pe.dwSize = sizeof(pe);
  std::wstring found;
  if (Process32FirstW(snap, &pe)) {
    do {
      std::wstring nameLow = ToLowerW(pe.szExeFile);
      for (const auto& app : kExternalApps) {
        if (nameLow == app.exe) {
          found = app.label;
          break;
        }
      }
      if (!found.empty()) break;
    } while (Process32NextW(snap, &pe));
  }
  CloseHandle(snap);
  return found;
}

// ---------------------------------------------------------------------------
// External Controller Whitelist Config (%APPDATA% + ProgramData, live reload)
// ---------------------------------------------------------------------------
void ParseWhitelistText(const std::string& utf8,
                        std::vector<std::wstring>& outDesktopApps,
                        std::vector<std::wstring>& outForceGames) {
  size_t pos = 0;
  // Strip UTF-8 BOM if present
  if (utf8.size() >= 3 &&
      static_cast<uint8_t>(utf8[0]) == 0xEF &&
      static_cast<uint8_t>(utf8[1]) == 0xBB &&
      static_cast<uint8_t>(utf8[2]) == 0xBF) {
    pos = 3;
  }
  while (pos < utf8.size()) {
    size_t nl = utf8.find('\n', pos);
    std::string line = (nl == std::string::npos) ? utf8.substr(pos) : utf8.substr(pos, nl - pos);
    pos = (nl == std::string::npos) ? utf8.size() : nl + 1;
    // Strip inline '#' comment and whitespace
    size_t hash = line.find('#');
    if (hash != std::string::npos) line.resize(hash);
    auto trim = [](std::string& s) {
      size_t a = 0;
      while (a < s.size() && (s[a] == ' ' || s[a] == '\t' || s[a] == '\r')) ++a;
      size_t b = s.size();
      while (b > a && (s[b - 1] == ' ' || s[b - 1] == '\t' || s[b - 1] == '\r')) --b;
      s = s.substr(a, b - a);
    };
    trim(line);
    if (line.empty() || line[0] == ';') continue;
    bool forceGame = false;
    if (line[0] == '!') {
      forceGame = true;
      line.erase(0, 1);
      trim(line);
      if (line.empty()) continue;
    }
    int wlen = MultiByteToWideChar(CP_UTF8, 0, line.c_str(), static_cast<int>(line.size()), nullptr, 0);
    if (wlen <= 0) continue;
    std::wstring wline(static_cast<size_t>(wlen), L'\0');
    MultiByteToWideChar(CP_UTF8, 0, line.c_str(), static_cast<int>(line.size()), &wline[0], wlen);
    wline = ToLowerW(wline);
    // Keep only basename if user pasted a full path
    size_t slash = wline.find_last_of(L"\\/");
    if (slash != std::wstring::npos) wline = wline.substr(slash + 1);
    if (wline.empty()) continue;
    if (wline.size() < 4 || wline.compare(wline.size() - 4, 4, L".exe") != 0) {
      wline += L".exe";
    }
    auto& target = forceGame ? outForceGames : outDesktopApps;
    if (std::find(target.begin(), target.end(), wline) == target.end()) {
      target.push_back(std::move(wline));
    }
  }
}

class WhitelistConfig {
public:
  WhitelistConfig() {
    wchar_t appData[MAX_PATH] = {};
    DWORD n = GetEnvironmentVariableW(L"APPDATA", appData, MAX_PATH);
    if (n > 0 && n < MAX_PATH) {
      userDir_ = std::wstring(appData) + L"\\PSWloader";
      userPath_ = userDir_ + L"\\controller-whitelist.txt";
    }
    sysPath_ = L"C:\\ProgramData\\PSWloader\\controller-whitelist.txt";
    EnsureUserTemplate();
    ReloadIfNeeded(GetTickCount64(), true);
  }

  void ReloadIfNeeded(ULONGLONG nowMs, bool force = false) {
    if (!force && lastCheckMs_ > 0 && (nowMs - lastCheckMs_) < 2000ULL) return;
    lastCheckMs_ = nowMs;
    FILETIME userFt{}, sysFt{};
    bool userOk = QueryWriteTime(userPath_, userFt);
    bool sysOk  = QueryWriteTime(sysPath_, sysFt);
    if (!force &&
        userOk == hasUser_ && sysOk == hasSys_ &&
        CompareFileTime(&userFt, &lastUserFt_) == 0 &&
        CompareFileTime(&sysFt, &lastSysFt_) == 0) {
      return;
    }
    hasUser_ = userOk; lastUserFt_ = userFt;
    hasSys_ = sysOk;   lastSysFt_ = sysFt;
    std::vector<std::wstring> desk, forceG;
    if (sysOk)  ParseFileInto(sysPath_, desk, forceG);
    if (userOk) ParseFileInto(userPath_, desk, forceG);
    desktopApps_.swap(desk);
    forceGames_.swap(forceG);
  }

  bool IsWhitelistedDesktop(const std::wstring& exeLower) const {
    return std::find(desktopApps_.begin(), desktopApps_.end(), exeLower) != desktopApps_.end();
  }

  bool IsForcedGame(const std::wstring& exeLower) const {
    return std::find(forceGames_.begin(), forceGames_.end(), exeLower) != forceGames_.end();
  }

private:
  void EnsureUserTemplate() const {
    if (userPath_.empty()) return;
    if (GetFileAttributesW(userPath_.c_str()) != INVALID_FILE_ATTRIBUTES) return;
    CreateDirectoryW(userDir_.c_str(), nullptr);
    static const char kTemplate[] =
      "# PSWloader Controller Whitelist (live-reloaded every 2 seconds)\r\n"
      "# One executable name per line (.exe optional, case-insensitive).\r\n"
      "# Plain entry = keep Desktop Control active even in fullscreen.\r\n"
      "# Prefix with '!' = force Game Mode (pass controller directly to app).\r\n"
      "#\r\n"
      "# Examples:\r\n"
      "# potplayermini64.exe\r\n"
      "# picasaphotoviewer\r\n"
      "# !mygame.exe\r\n";
    HANDLE h = CreateFileW(userPath_.c_str(), GENERIC_WRITE, FILE_SHARE_READ, nullptr,
                           CREATE_NEW, FILE_ATTRIBUTE_NORMAL, nullptr);
    if (h != INVALID_HANDLE_VALUE) {
      DWORD wr = 0;
      WriteFile(h, kTemplate, static_cast<DWORD>(sizeof(kTemplate) - 1), &wr, nullptr);
      CloseHandle(h);
    }
  }

  static bool QueryWriteTime(const std::wstring& path, FILETIME& outFt) {
    outFt = {};
    if (path.empty()) return false;
    WIN32_FILE_ATTRIBUTE_DATA fad{};
    if (!GetFileAttributesExW(path.c_str(), GetFileExInfoStandard, &fad)) return false;
    outFt = fad.ftLastWriteTime;
    return true;
  }

  static void ParseFileInto(const std::wstring& path,
                            std::vector<std::wstring>& desk,
                            std::vector<std::wstring>& forceG) {
    HANDLE h = CreateFileW(path.c_str(), GENERIC_READ,
                           FILE_SHARE_READ | FILE_SHARE_WRITE | FILE_SHARE_DELETE,
                           nullptr, OPEN_EXISTING, FILE_ATTRIBUTE_NORMAL, nullptr);
    if (h == INVALID_HANDLE_VALUE) return;
    LARGE_INTEGER sz{};
    if (GetFileSizeEx(h, &sz) && sz.QuadPart > 0 && sz.QuadPart <= 262144LL) {
      std::string buf(static_cast<size_t>(sz.QuadPart), '\0');
      DWORD rd = 0;
      if (ReadFile(h, &buf[0], static_cast<DWORD>(buf.size()), &rd, nullptr)) {
        buf.resize(rd);
        ParseWhitelistText(buf, desk, forceG);
      }
    }
    CloseHandle(h);
  }

  std::wstring userDir_, userPath_, sysPath_;
  bool hasUser_ = false, hasSys_ = false;
  FILETIME lastUserFt_{}, lastSysFt_{};
  ULONGLONG lastCheckMs_ = 0;
  std::vector<std::wstring> desktopApps_;
  std::vector<std::wstring> forceGames_;
};

class GameDetector {
public:
  GameDetector() = default;
  ~GameDetector() { CloseShm(); }

  bool IsGameActive(std::wstring& outExe) {
    outExe.clear();
    HWND fg = GetForegroundWindow();
    if (!fg) return false;
    HWND rootFg = GetAncestor(fg, GA_ROOTOWNER);
    if (rootFg && rootFg != fg) fg = rootFg;

    DWORD fgPid = 0;
    GetWindowThreadProcessId(fg, &fgPid);
    if (fgPid <= 4) return false;

    if (fgPid != lastPid_) {
      lastPid_ = fgPid;
      GetProcessExeInfo(fgPid, lastBase_, lastFullPath_);
    }
    std::wstring exe = lastBase_;
    std::wstring exeLower = ToLowerW(exe);
    std::wstring fullLower = ToLowerW(lastFullPath_);
    const std::wstring label = exe.empty() ? L"Game (elevated)" : exe;

    // Check exclusive fullscreen DirectX/Vulkan state regardless of privilege level
    QUERY_USER_NOTIFICATION_STATE quns = QUNS_ACCEPTS_NOTIFICATIONS;
    bool qunsOk = SUCCEEDED(SHQueryUserNotificationState(&quns));
    bool isD3dExclusive = (qunsOk && quns == QUNS_RUNNING_D3D_FULL_SCREEN);
    bool isQunsBusy = (qunsOk && quns == QUNS_BUSY);

    // Check fullscreen / borderless-maximized geometry of foreground window
    bool isFullscreen = false;
    RECT wr{};
    if (GetWindowRect(fg, &wr)) {
      HMONITOR mon = MonitorFromWindow(fg, MONITOR_DEFAULTTONEAREST);
      MONITORINFO mi{};
      mi.cbSize = sizeof(mi);
      if (mon && GetMonitorInfoW(mon, &mi)) {
        int mw = mi.rcMonitor.right - mi.rcMonitor.left;
        int mh = mi.rcMonitor.bottom - mi.rcMonitor.top;
        int ww = wr.right - wr.left;
        int wh = wr.bottom - wr.top;
        int workW = mi.rcWork.right - mi.rcWork.left;
        int workH = mi.rcWork.bottom - mi.rcWork.top;
        LONG_PTR style = GetWindowLongPtrW(fg, GWL_STYLE);
        bool borderlessOrPopup = ((style & WS_CAPTION) != WS_CAPTION) || ((style & WS_POPUP) != 0);
        if (borderlessOrPopup && ((ww >= mw - 8 && wh >= mh - 8) ||
                                  (workW > 0 && workH > 0 && ww >= (workW * 98) / 100 && wh >= (workH * 98) / 100))) {
          isFullscreen = true;
        }
      }
    }

    // Steam Big Picture mode (fullscreen steamwebhelper / steam window with Big Picture class/title)
    if (exeLower == L"steamwebhelper.exe" || exeLower == L"steam.exe") {
      wchar_t title[128] = {};
      GetWindowTextW(fg, title, 128);
      if (isFullscreen || isD3dExclusive || wcsstr(title, L"Big Picture") != nullptr) {
        outExe = label;
        return true;
      }
      return false;
    }

    ULONGLONG now = GetTickCount64();
    whitelist_.ReloadIfNeeded(now);

    if (!exeLower.empty() && whitelist_.IsForcedGame(exeLower)) {
      outExe = label;
      return true;
    }

    if (!exeLower.empty() && (IsDesktopNonGameApp(exeLower) || whitelist_.IsWhitelistedDesktop(exeLower))) {
      return false;
    }

    if (isD3dExclusive || (isQunsBusy && isFullscreen)) {
      outExe = label;
      return true;
    }

    if (IsKnownBigPictureOrGameLauncher(exeLower) || IsGameInstallPath(fullLower)) {
      outExe = label;
      return true;
    }

    // Check well-known game engine window classes (exact + case-insensitive substring tokens)
    wchar_t cls[96] = {};
    if (GetClassNameW(fg, cls, 96) > 0) {
      std::wstring clsLow = ToLowerW(cls);
      static const wchar_t* const kGameClassTokens[] = {
        L"sdl_app", L"valve001", L"unreal", L"unity", L"grcwindow", L"glfw", L"lwjgl",
        L"riotwindowclass", L"cryengine", L"foxengine", L"egowindowclass", L"source2",
        L"direct3d", L"gamewindow", L"d3dwindow", L"dxwindow", L"d3d12window",
        L"creationengine", L"renderwindow", L"vkwindow", L"vulkan",
        L"frostbite", L"reengine", L"godot", L"redengine", L"mtframework",
        L"anvil", L"snowdrop", L"idtech"
      };
      for (const auto* tok : kGameClassTokens) {
        if (clsLow.find(tok) != std::wstring::npos) {
          outExe = label;
          return true;
        }
      }
    }

    // Check PSWOverlay ETW + UMD shared memory for live 3D rendering in foreground PID
    EnsureShm();
    if (hudShm_ && hudShm_->magic == HUD_SHM_MAGIC && hudShm_->version == HUD_SHM_VERSION) {
      DWORD umdPid = hudShm_->umdActivePid;
      ULONGLONG umdMs = hudShm_->umdActiveMs;
      if (umdPid == fgPid && umdMs > 0 && now >= umdMs && (now - umdMs) <= 2500ULL) {
        outExe = label;
        return true;
      }
    }
    if (etwShm_ && etwShm_->magic == SHM_MAGIC && etwShm_->version == SHM_VERSION) {
      LONGLONG alive = etwShm_->collectorAliveMs;
      if (alive > 0 && static_cast<LONGLONG>(now) - alive <= 10000LL) {
        for (uint32_t i = 0; i < SHM_MAX_PROCS; ++i) {
          if (static_cast<DWORD>(etwShm_->slots[i].pid) == fgPid && etwShm_->slots[i].active) {
            LONGLONG lp = etwShm_->slots[i].lastPresentTickMs;
            if (lp > 0 && static_cast<LONGLONG>(now) - lp <= 2500LL && etwShm_->slots[i].totalPresents >= 5) {
              outExe = label;
              return true;
            }
          }
        }
      }
    }

    // Fallback: any other non-desktop borderless/exclusive fullscreen window (e.g. game when Overlay is off)
    if (isFullscreen) {
      outExe = label;
      return true;
    }

    return false;
  }

private:
  void EnsureShm() {
    ULONGLONG now = GetTickCount64();
    if (now - lastOpenTryMs_ < 2000ULL) return;
    lastOpenTryMs_ = now;
    if (!etwMap_) {
      etwMap_ = OpenFileMappingW(FILE_MAP_READ, FALSE, SHM_NAME);
      if (etwMap_) {
        etwShm_ = static_cast<const ShmOverlayData*>(
          MapViewOfFile(etwMap_, FILE_MAP_READ, 0, 0, sizeof(ShmOverlayData)));
      }
    }
    if (!hudMap_) {
      hudMap_ = OpenFileMappingW(FILE_MAP_READ, FALSE, HUD_SHM_NAME);
      if (hudMap_) {
        hudShm_ = static_cast<const PswHudShmHeader*>(
          MapViewOfFile(hudMap_, FILE_MAP_READ, 0, 0, sizeof(PswHudShmHeader)));
      }
    }
  }

  void CloseShm() {
    if (etwShm_) { UnmapViewOfFile(etwShm_); etwShm_ = nullptr; }
    if (etwMap_) { CloseHandle(etwMap_); etwMap_ = nullptr; }
    if (hudShm_) { UnmapViewOfFile(hudShm_); hudShm_ = nullptr; }
    if (hudMap_) { CloseHandle(hudMap_); hudMap_ = nullptr; }
  }

  HANDLE etwMap_ = nullptr;
  const ShmOverlayData* etwShm_ = nullptr;
  HANDLE hudMap_ = nullptr;
  const PswHudShmHeader* hudShm_ = nullptr;
  ULONGLONG lastOpenTryMs_ = 0;
  DWORD lastPid_ = 0;
  std::wstring lastBase_;
  std::wstring lastFullPath_;
  WhitelistConfig whitelist_;
};

// ---------------------------------------------------------------------------
// Synthetic Mouse & Keyboard Injector (Windows Desktop Mode)
// ---------------------------------------------------------------------------
void SendMouseMoveRel(int dx, int dy) {
  if (dx == 0 && dy == 0) return;
  INPUT in{};
  in.type = INPUT_MOUSE;
  in.mi.dx = dx;
  in.mi.dy = dy;
  in.mi.dwFlags = MOUSEEVENTF_MOVE;
  SendInput(1, &in, sizeof(in));
}

void SendMouseButton(DWORD flag) {
  INPUT in{};
  in.type = INPUT_MOUSE;
  in.mi.dwFlags = flag;
  SendInput(1, &in, sizeof(in));
}

void SendMouseWheel(int delta, bool horizontal = false) {
  if (delta == 0) return;
  INPUT in{};
  in.type = INPUT_MOUSE;
  in.mi.mouseData = static_cast<DWORD>(delta);
  in.mi.dwFlags = horizontal ? MOUSEEVENTF_HWHEEL : MOUSEEVENTF_WHEEL;
  SendInput(1, &in, sizeof(in));
}

void SendKey(WORD vk, bool down) {
  INPUT in{};
  in.type = INPUT_KEYBOARD;
  in.ki.wVk = vk;
  in.ki.wScan = static_cast<WORD>(MapVirtualKeyW(vk, MAPVK_VK_TO_VSC));
  in.ki.dwFlags = down ? 0u : KEYEVENTF_KEYUP;
  if (vk == VK_UP || vk == VK_DOWN || vk == VK_LEFT || vk == VK_RIGHT ||
      vk == VK_LWIN || vk == VK_BROWSER_BACK || vk == VK_BROWSER_FORWARD ||
      vk == VK_VOLUME_MUTE) {
    in.ki.dwFlags |= KEYEVENTF_EXTENDEDKEY;
  }
  SendInput(1, &in, sizeof(in));
}

void SendKeyTap(WORD vk) {
  SendKey(vk, true);
  SendKey(vk, false);
}

// COM ITipInvocation (Windows 10/11 Touch Keyboard toggle)
struct ITipInvocation : public IUnknown {
  virtual HRESULT STDMETHODCALLTYPE Toggle(HWND wnd) = 0;
};

constexpr CLSID kClsidUIHostNoLaunch = {
  0x4ce576fa, 0x83dc, 0x4f88, { 0x95, 0x1c, 0x9d, 0x07, 0x82, 0xb4, 0xe3, 0x76 }
};
constexpr IID kIidITipInvocation = {
  0x37c994e7, 0x432b, 0x4834, { 0xa2, 0xf7, 0xdc, 0xe1, 0xf1, 0x3b, 0x83, 0x4b }
};

bool TryToggleTouchKeyboardCom() {
  HRESULT coHr = CoInitializeEx(nullptr, COINIT_APARTMENTTHREADED);
  bool needUninit = SUCCEEDED(coHr);
  bool ok = false;
  ITipInvocation* tip = nullptr;
  HRESULT hr = CoCreateInstance(kClsidUIHostNoLaunch, nullptr,
                                CLSCTX_INPROC_HANDLER | CLSCTX_LOCAL_SERVER,
                                kIidITipInvocation, reinterpret_cast<void**>(&tip));
  if (SUCCEEDED(hr) && tip) {
    HWND desktop = GetDesktopWindow();
    if (SUCCEEDED(tip->Toggle(desktop))) {
      ok = true;
    }
    tip->Release();
  }
  if (needUninit) CoUninitialize();
  return ok;
}

void ToggleOnScreenKeyboard() {
  // Prefer Windows 11 ITipInvocation COM toggle (TabTip.exe alone stays hidden in tray on Win11 24H2/26H2)
  if (TryToggleTouchKeyboardCom()) {
    return;
  }
  const wchar_t* tabTip = L"C:\\Program Files\\Common Files\\microsoft shared\\ink\\TabTip.exe";
  if (GetFileAttributesW(tabTip) != INVALID_FILE_ATTRIBUTES) {
    ShellExecuteW(nullptr, L"open", tabTip, nullptr, nullptr, SW_SHOWNORMAL);
    Sleep(250);
    if (TryToggleTouchKeyboardCom()) {
      return;
    }
  }
  // Fallback: classic osk.exe / Win+Ctrl+O
  HINSTANCE res = ShellExecuteW(nullptr, L"open", L"osk.exe", nullptr, nullptr, SW_SHOWNORMAL);
  if (reinterpret_cast<INT_PTR>(res) <= 32) {
    SendKey(VK_LWIN, true);
    SendKey(VK_CONTROL, true);
    SendKey('O', true);
    SendKey('O', false);
    SendKey(VK_CONTROL, false);
    SendKey(VK_LWIN, false);
  }
}

// Keep the native Windows cursor visible when no physical mouse / 2.4G dongle is attached (#147)
struct VirtualMouseCursorGuard {
  bool modified = false;
  MOUSEKEYS saved{};
  ULONGLONG lastCheckMs = 0;

  void Check() {
    ULONGLONG now = GetTickCount64();
    if (lastCheckMs != 0 && (now - lastCheckMs) < 2000ULL) return;
    lastCheckMs = now;
    bool mousePresent = (GetSystemMetrics(SM_MOUSEPRESENT) != 0);
    if (!mousePresent && !modified) {
      MOUSEKEYS mk{};
      mk.cbSize = sizeof(mk);
      if (SystemParametersInfoW(SPI_GETMOUSEKEYS, sizeof(mk), &mk, 0)) {
        saved = mk;
        if ((mk.dwFlags & MKF_MOUSEKEYSON) == 0) {
          MOUSEKEYS want = mk;
          want.dwFlags = (mk.dwFlags | MKF_AVAILABLE | MKF_MOUSEKEYSON) &
                         ~(MKF_CONFIRMHOTKEY | MKF_HOTKEYSOUND | MKF_MODIFIERS);
          if (SystemParametersInfoW(SPI_SETMOUSEKEYS, sizeof(want), &want, 0)) {
            modified = true;
          }
        }
      }
    } else if (mousePresent && modified) {
      Restore();
    }
  }

  void Restore() {
    if (!modified) return;
    saved.cbSize = sizeof(saved);
    SystemParametersInfoW(SPI_SETMOUSEKEYS, sizeof(saved), &saved, 0);
    modified = false;
  }
};

VirtualMouseCursorGuard g_virtualMouseCursorGuard;

// ---------------------------------------------------------------------------
// Parsed DualSense Input State
// ---------------------------------------------------------------------------
struct TouchFinger {
  bool active = false;
  uint8_t id = 0;
  int x = 0; // 0..1919
  int y = 0; // 0..1079
};

struct DualSenseState {
  uint8_t lx = 128, ly = 128;
  uint8_t rx = 128, ry = 128;
  uint8_t l2 = 0, r2 = 0;
  uint8_t dpad = 8; // 0..7 directions, 8 = neutral
  bool cross = false, circle = false, square = false, triangle = false;
  bool l1 = false, r1 = false, l2Btn = false, r2Btn = false;
  bool create = false, options = false, l3 = false, r3 = false;
  bool ps = false, touchpadBtn = false, mute = false;
  TouchFinger touch[2];
  bool hasTouch = false;
  uint32_t batteryPct = 0;
  bool hasBattery = false;
  bool charging = false;
  bool valid = false;
};

bool ParseDualSenseInput(const uint8_t* buf, size_t len, bool isBt, DualSenseState& st) {
  if (len < 10) return false;
  const uint8_t reportId = buf[0];

  // Full report: USB 0x01 (>=64 bytes, payload at +1) OR BT 0x31 (>=78 bytes, payload at +2)
  if ((!isBt && reportId == DS_INPUT_REPORT_USB && len >= 64) ||
      (isBt && reportId == DS_INPUT_REPORT_BT && len >= 65)) {
    const uint8_t* p = buf + (isBt ? 2 : 1);
    st.lx = p[0];
    st.ly = p[1];
    st.rx = p[2];
    st.ry = p[3];
    st.l2 = p[4];
    st.r2 = p[5];
    uint8_t b0 = p[7];
    uint8_t b1 = p[8];
    uint8_t b2 = p[9];
    st.dpad = b0 & 0x0Fu;
    st.square   = (b0 & BTN0_SQUARE) != 0;
    st.cross    = (b0 & BTN0_CROSS) != 0;
    st.circle   = (b0 & BTN0_CIRCLE) != 0;
    st.triangle = (b0 & BTN0_TRIANGLE) != 0;
    st.l1       = (b1 & BTN1_L1) != 0;
    st.r1       = (b1 & BTN1_R1) != 0;
    st.l2Btn    = (b1 & BTN1_L2) != 0 || st.l2 > 140;
    st.r2Btn    = (b1 & BTN1_R2) != 0 || st.r2 > 140;
    st.create   = (b1 & BTN1_CREATE) != 0;
    st.options  = (b1 & BTN1_OPTIONS) != 0;
    st.l3       = (b1 & BTN1_L3) != 0;
    st.r3       = (b1 & BTN1_R3) != 0;
    st.ps       = (b2 & BTN2_PS) != 0;
    st.touchpadBtn = (b2 & BTN2_TOUCHPAD) != 0;
    st.mute     = (b2 & BTN2_MUTE) != 0;

    // 2-point capacitive touchpad (p[32..39])
    for (int i = 0; i < 2; ++i) {
      const uint8_t* tp = p + 32 + i * 4;
      st.touch[i].active = (tp[0] & 0x80u) == 0;
      st.touch[i].id = tp[0] & 0x7Fu;
      st.touch[i].x = int(tp[1]) | (int(tp[2] & 0x0Fu) << 8);
      st.touch[i].y = int(tp[2] >> 4) | (int(tp[3]) << 4);
    }
    st.hasTouch = true;

    // Battery status (p[52])
    uint8_t batByte = p[52];
    uint8_t batLvl = batByte & 0x0Fu;
    uint8_t chgState = (batByte >> 4) & 0x0Fu;
    if (chgState == 2u) {
      st.charging = false;
      st.batteryPct = 100u;
    } else {
      st.charging = (chgState == 1u);
      st.batteryPct = (batLvl >= 10u) ? 100u : std::min<uint32_t>(100u, uint32_t(batLvl) * 10u + 5u);
    }
    st.hasBattery = true;
    st.valid = true;
    return true;
  }

  // Fallback minimal BT report 0x01 (10 bytes before feature 0x05 switches to 0x31)
  if (isBt && reportId == 0x01u && len >= 10) {
    st.lx = buf[1];
    st.ly = buf[2];
    st.rx = buf[3];
    st.ry = buf[4];
    uint8_t b0 = buf[5];
    uint8_t b1 = buf[6];
    uint8_t b2 = buf[7];
    st.l2 = buf[8];
    st.r2 = buf[9];
    st.dpad = b0 & 0x0Fu;
    st.square   = (b0 & BTN0_SQUARE) != 0;
    st.cross    = (b0 & BTN0_CROSS) != 0;
    st.circle   = (b0 & BTN0_CIRCLE) != 0;
    st.triangle = (b0 & BTN0_TRIANGLE) != 0;
    st.l1       = (b1 & BTN1_L1) != 0;
    st.r1       = (b1 & BTN1_R1) != 0;
    st.l2Btn    = (b1 & BTN1_L2) != 0 || st.l2 > 140;
    st.r2Btn    = (b1 & BTN1_R2) != 0 || st.r2 > 140;
    st.create   = (b1 & BTN1_CREATE) != 0;
    st.options  = (b1 & BTN1_OPTIONS) != 0;
    st.l3       = (b1 & BTN1_L3) != 0;
    st.r3       = (b1 & BTN1_R3) != 0;
    st.ps       = (b2 & BTN2_PS) != 0;
    st.touchpadBtn = (b2 & BTN2_TOUCHPAD) != 0;
    // In DualSense BT 10-byte report 0x01, buf[7] bits 2..7 are the rolling 6-bit packet counter,
    // NOT the Mute button; reading BTN2_MUTE here caused rapid VK_VOLUME_MUTE spam.
    st.mute     = false;
    st.hasTouch = false;
    st.hasBattery = false;
    st.valid = true;
    return true;
  }

  return false;
}

// ---------------------------------------------------------------------------
// Desktop Control Mapper (Touchpad + Sticks + D-Pad + Buttons)
// ---------------------------------------------------------------------------
class DesktopMapper {
public:
  void ReleaseAll() {
    if (leftHeld_)   { SendMouseButton(MOUSEEVENTF_LEFTUP); leftHeld_ = false; }
    if (rightHeld_)  { SendMouseButton(MOUSEEVENTF_RIGHTUP); rightHeld_ = false; }
    if (middleHeld_) { SendMouseButton(MOUSEEVENTF_MIDDLEUP); middleHeld_ = false; }
    if (altTabHeld_) { SendKey(VK_MENU, false); altTabHeld_ = false; }
    for (int i = 0; i < 4; ++i) dpadHeld_[i] = false;
    touchPrevActive_[0] = touchPrevActive_[1] = false;
    prev_ = DualSenseState{};
  }

  // Returns nothing; PS+Options toggle edge is handled exclusively in ControllerWorker
  // so toggling never double-flips or races with ReleaseAll().
  void Process(const DualSenseState& cur, ULONGLONG nowMs, uint32_t cursorSpeedPct, uint32_t touchpadSpeedPct, bool desktopActive, bool comboHeld, bool allowMute = true) {
    if (comboHeld) {
      comboTriggered_ = true;
      prev_ = cur;
      return;
    }
    if (!cur.ps && !cur.options) {
      comboTriggered_ = false;
    }

    if (!desktopActive) {
      if (leftHeld_ || rightHeld_ || middleHeld_ || altTabHeld_) ReleaseAll();
      prev_ = cur;
      return;
    }

    double speedScale = std::clamp(double(cursorSpeedPct) / 100.0, 0.2, 2.0);
    double tpScale    = std::clamp(double(touchpadSpeedPct) / 100.0, 0.2, 2.0);
    double dtSec = (lastTickMs_ > 0 && nowMs > lastTickMs_)
      ? std::min(0.05, double(nowMs - lastTickMs_) / 1000.0)
      : 0.008;
    lastTickMs_ = nowMs;

    // 1. Touchpad 1-finger relative mouse & 2-finger smooth scroll
    if (cur.hasTouch) {
      bool f0 = cur.touch[0].active;
      bool f1 = cur.touch[1].active;
      if (f0 && f1) {
        // 2-finger scroll
        if (touchPrevActive_[0] && touchPrevActive_[1] &&
            cur.touch[0].id == touchPrevId_[0] && cur.touch[1].id == touchPrevId_[1]) {
          int dy = ((cur.touch[0].y - touchPrevY_[0]) + (cur.touch[1].y - touchPrevY_[1])) / 2;
          if (std::abs(dy) < 200) {
            scrollAccumY_ += -dy * 1.15;
            int step = static_cast<int>(scrollAccumY_);
            if (std::abs(step) >= 12) {
              SendMouseWheel(step, false);
              scrollAccumY_ -= step;
            }
          }
        }
        touchMoved_ = true;
      } else if (f0 && !f1) {
        // 1-finger cursor move
        if (!touchPrevActive_[0]) {
          touchDownMs_ = nowMs;
          touchStartX_ = cur.touch[0].x;
          touchStartY_ = cur.touch[0].y;
          touchMoved_ = false;
        } else if (cur.touch[0].id == touchPrevId_[0]) {
          int dx = cur.touch[0].x - touchPrevX_[0];
          int dy = cur.touch[0].y - touchPrevY_[0];
          if (std::abs(dx) < 220 && std::abs(dy) < 220) {
            if (std::abs(cur.touch[0].x - touchStartX_) > 18 ||
                std::abs(cur.touch[0].y - touchStartY_) > 18) {
              touchMoved_ = true;
            }
            double mag = std::hypot(double(dx), double(dy));
            double accel = (0.22 + std::min(0.45, mag * 0.012)) * tpScale;
            cursorAccumX_ += dx * accel;
            cursorAccumY_ += dy * accel;
          }
        }
      } else if (!f0 && !f1 && touchPrevActive_[0] && !touchPrevActive_[1]) {
        // Quick 1-finger tap -> Left Click
        if (!touchMoved_ && (nowMs - touchDownMs_) < 210ULL && !cur.touchpadBtn) {
          SendMouseButton(MOUSEEVENTF_LEFTDOWN);
          SendMouseButton(MOUSEEVENTF_LEFTUP);
        }
      }
      for (int i = 0; i < 2; ++i) {
        touchPrevActive_[i] = cur.touch[i].active;
        touchPrevId_[i] = cur.touch[i].id;
        touchPrevX_[i] = cur.touch[i].x;
        touchPrevY_[i] = cur.touch[i].y;
      }
    }

    // 2. Left Stick analog mouse (14% deadzone + smooth quadratic curve)
    {
      double nx = (double(cur.lx) - 128.0) / 128.0;
      double ny = (double(cur.ly) - 128.0) / 128.0;
      double mag = std::hypot(nx, ny);
      constexpr double kDeadzone = 0.14;
      if (mag > kDeadzone) {
        double norm = std::min(1.0, (mag - kDeadzone) / (1.0 - kDeadzone));
        double curved = norm * norm * 0.75 + norm * 0.25;
        double maxPxPerSec = 1050.0 * speedScale;
        double vx = (nx / mag) * curved * maxPxPerSec;
        double vy = (ny / mag) * curved * maxPxPerSec;
        cursorAccumX_ += vx * dtSec;
        cursorAccumY_ += vy * dtSec;
      }
    }

    int moveX = static_cast<int>(cursorAccumX_);
    int moveY = static_cast<int>(cursorAccumY_);
    if (moveX != 0 || moveY != 0) {
      g_virtualMouseCursorGuard.Check();
      SendMouseMoveRel(moveX, moveY);
      cursorAccumX_ -= moveX;
      cursorAccumY_ -= moveY;
    }

    // 3. Right Stick smooth vertical & horizontal scroll
    {
      double rx = (double(cur.rx) - 128.0) / 128.0;
      double ry = (double(cur.ry) - 128.0) / 128.0;
      constexpr double kScrollDz = 0.20;
      if (std::fabs(ry) > kScrollDz) {
        double norm = (std::fabs(ry) - kScrollDz) / (1.0 - kScrollDz);
        double dir = (ry > 0) ? -1.0 : 1.0; // stick down -> scroll down (negative wheel)
        scrollAccumY_ += dir * (norm * norm) * 1400.0 * dtSec;
        int step = static_cast<int>(scrollAccumY_);
        if (std::abs(step) >= 18) {
          SendMouseWheel(step, false);
          scrollAccumY_ -= step;
        }
      }
      if (std::fabs(rx) > kScrollDz) {
        double norm = (std::fabs(rx) - kScrollDz) / (1.0 - kScrollDz);
        double dir = (rx > 0) ? 1.0 : -1.0;
        scrollAccumX_ += dir * (norm * norm) * 1100.0 * dtSec;
        int step = static_cast<int>(scrollAccumX_);
        if (std::abs(step) >= 24) {
          SendMouseWheel(step, true);
          scrollAccumX_ -= step;
        }
      }
    }

    // 4. Mouse Clicks:
    //    Left Click  = Cross OR R2 OR Touchpad click (left/center area)
    //    Right Click = Square OR L2 OR Touchpad click (right 35% area)
    //    Middle Click = L3
    bool tpRightClick = cur.touchpadBtn && cur.hasTouch && cur.touch[0].active && cur.touch[0].x >= 1250;
    bool tpLeftClick  = cur.touchpadBtn && !tpRightClick;
    bool wantLeft   = cur.cross || cur.r2Btn || tpLeftClick;
    bool wantRight  = cur.square || cur.l2Btn || tpRightClick;
    bool wantMiddle = cur.l3;

    if (wantLeft != leftHeld_) {
      SendMouseButton(wantLeft ? MOUSEEVENTF_LEFTDOWN : MOUSEEVENTF_LEFTUP);
      leftHeld_ = wantLeft;
    }
    if (wantRight != rightHeld_) {
      SendMouseButton(wantRight ? MOUSEEVENTF_RIGHTDOWN : MOUSEEVENTF_RIGHTUP);
      rightHeld_ = wantRight;
    }
    if (wantMiddle != middleHeld_) {
      SendMouseButton(wantMiddle ? MOUSEEVENTF_MIDDLEDOWN : MOUSEEVENTF_MIDDLEUP);
      middleHeld_ = wantMiddle;
    }

    // 5. D-Pad -> Arrow keys with natural repeat (380ms initial, 65ms repeat)
    bool dirs[4] = {
      (cur.dpad == 0 || cur.dpad == 1 || cur.dpad == 7), // Up
      (cur.dpad == 3 || cur.dpad == 4 || cur.dpad == 5), // Down
      (cur.dpad == 5 || cur.dpad == 6 || cur.dpad == 7), // Left
      (cur.dpad == 1 || cur.dpad == 2 || cur.dpad == 3)  // Right
    };
    static const WORD kDirVk[4] = { VK_UP, VK_DOWN, VK_LEFT, VK_RIGHT };
    for (int i = 0; i < 4; ++i) {
      if (dirs[i] && !dpadHeld_[i]) {
        SendKeyTap(kDirVk[i]);
        dpadHeld_[i] = true;
        dpadNextRepMs_[i] = nowMs + 380ULL;
      } else if (dirs[i] && dpadHeld_[i] && nowMs >= dpadNextRepMs_[i]) {
        SendKeyTap(kDirVk[i]);
        dpadNextRepMs_[i] = nowMs + 65ULL;
      } else if (!dirs[i] && dpadHeld_[i]) {
        dpadHeld_[i] = false;
      }
    }

    // 6. Action & Navigation Buttons (edge-triggered)
    if (cur.circle && !prev_.circle)     SendKeyTap(VK_ESCAPE);
    if ((cur.triangle && !prev_.triangle) || (cur.r3 && !prev_.r3)) ToggleOnScreenKeyboard();
    if (cur.l1 && !prev_.l1)             SendKeyTap(VK_BROWSER_BACK);
    if (cur.r1 && !prev_.r1)             SendKeyTap(VK_BROWSER_FORWARD);
    if (cur.options && !prev_.options && !cur.ps) SendKeyTap(VK_RETURN);
    if (allowMute && cur.mute && !prev_.mute) SendKeyTap(VK_VOLUME_MUTE);

    // Create button -> Alt+Tab (short tap switches app cleanly)
    if (cur.create && !prev_.create) {
      SendKey(VK_MENU, true);
      SendKeyTap(VK_TAB);
      altTabHeld_ = true;
      altTabReleaseMs_ = nowMs + 900ULL;
    }
    if (altTabHeld_ && !cur.create && nowMs >= altTabReleaseMs_) {
      SendKey(VK_MENU, false);
      altTabHeld_ = false;
    }

    // PS button short tap -> Start Menu (Win key) when released without Options combo
    if (cur.ps && !prev_.ps) {
      psDownMs_ = nowMs;
    } else if (!cur.ps && prev_.ps && !comboTriggered_) {
      if (nowMs - psDownMs_ < 450ULL) {
        SendKeyTap(VK_LWIN);
      }
    }

    prev_ = cur;
  }

private:
  DualSenseState prev_;
  ULONGLONG lastTickMs_ = 0;
  double cursorAccumX_ = 0.0, cursorAccumY_ = 0.0;
  double scrollAccumX_ = 0.0, scrollAccumY_ = 0.0;
  bool leftHeld_ = false, rightHeld_ = false, middleHeld_ = false;
  bool altTabHeld_ = false;
  ULONGLONG altTabReleaseMs_ = 0;
  bool dpadHeld_[4] = {};
  ULONGLONG dpadNextRepMs_[4] = {};
  bool touchPrevActive_[2] = {};
  uint8_t touchPrevId_[2] = {};
  int touchPrevX_[2] = {}, touchPrevY_[2] = {};
  ULONGLONG touchDownMs_ = 0;
  int touchStartX_ = 0, touchStartY_ = 0;
  bool touchMoved_ = false;
  ULONGLONG psDownMs_ = 0;
  bool comboTriggered_ = false;
};

// ---------------------------------------------------------------------------
// DualSense HID Device Connection
// ---------------------------------------------------------------------------
class DualSenseDevice {
public:
  DualSenseDevice(const std::wstring& path, HANDLE h, bool isBt, USHORT inLen, USHORT outLen, USHORT featLen, bool btEnhanced)
    : path_(path), handle_(h), isBt_(isBt), inLen_(inLen), outLen_(outLen), featLen_(featLen), btEnhanced_(btEnhanced) {
    readEv_ = CreateEventW(nullptr, TRUE, FALSE, nullptr);
    writeEv_ = CreateEventW(nullptr, TRUE, FALSE, nullptr);
    if (isBt_ && btEnhanced_) {
      ActivateBluetoothExtendedMode();
    }
  }

  void SetBtEnhanced(bool enabled) {
    if (!isBt_) return;
    if (enabled && !btEnhanced_) {
      btEnhanced_ = true;
      initStage_ = 0;
      hasSentColor_ = false;
      ActivateBluetoothExtendedMode();
    } else if (!enabled && btEnhanced_) {
      btEnhanced_ = false;
      hasSentColor_ = false;
    }
  }
  bool AllowsLedWrites() const { return !isBt_ || btEnhanced_; }

  ~DualSenseDevice() {
    if (readPending_) {
      CancelIoEx(handle_, &readOv_);
    }
    if (readEv_) CloseHandle(readEv_);
    if (writeEv_) CloseHandle(writeEv_);
    if (handle_ != INVALID_HANDLE_VALUE) CloseHandle(handle_);
  }

  const std::wstring& Path() const { return path_; }
  bool IsBluetooth() const { return isBt_; }
  bool IsDead() const { return dead_; }

  bool ActivateBluetoothExtendedMode() {
    // Reading Feature Report 0x05 (Calibration, 41 bytes) switches DualSense BT from
    // minimal 10-byte 0x01 mode into full 78-byte 0x31 mode (touchpad + RGB lightbar).
    std::vector<uint8_t> feat(std::max<size_t>(41, featLen_), 0);
    feat[0] = DS_FEATURE_REPORT_CALIBRATION_BT;
    BOOL ok = HidD_GetFeature(handle_, feat.data(), static_cast<ULONG>(feat.size()));
    return ok != FALSE;
  }

  bool SendLightbarFadeOut() {
    std::vector<uint8_t> buf(isBt_ ? std::max<size_t>(78, outLen_) : std::max<size_t>(48, outLen_), 0);
    if (isBt_) {
      buf[0] = DS_OUTPUT_REPORT_BT;
      buf[1] = static_cast<uint8_t>((btSeq_++ & 0x0Fu) << 4);
      buf[2] = DS_OUTPUT_TAG;
      // common starts at buf[3]; valid_flag2 = +38 -> buf[41], lightbar_setup = +41 -> buf[44]
      buf[41] = DS_VALID_FLAG2_LIGHTBAR_SETUP;
      buf[44] = DS_LIGHTBAR_SETUP_LIGHT_OUT;
      uint32_t crc = ComputeBtCrc32(buf.data(), 74);
      buf[74] = static_cast<uint8_t>(crc & 0xFFu);
      buf[75] = static_cast<uint8_t>((crc >> 8) & 0xFFu);
      buf[76] = static_cast<uint8_t>((crc >> 16) & 0xFFu);
      buf[77] = static_cast<uint8_t>((crc >> 24) & 0xFFu);
    } else {
      buf[0] = DS_OUTPUT_REPORT_USB;
      // common starts at buf[1]; valid_flag2 = +38 -> buf[39], lightbar_setup = +41 -> buf[42]
      buf[39] = DS_VALID_FLAG2_LIGHTBAR_SETUP;
      buf[42] = DS_LIGHTBAR_SETUP_LIGHT_OUT;
    }
    return WriteReport(buf);
  }

  bool SendLightbarColor(RgbColor c, bool setPlayerLed = false) {
    std::vector<uint8_t> buf(isBt_ ? std::max<size_t>(78, outLen_) : std::max<size_t>(48, outLen_), 0);
    if (isBt_) {
      buf[0] = DS_OUTPUT_REPORT_BT;
      buf[1] = static_cast<uint8_t>((btSeq_++ & 0x0Fu) << 4);
      buf[2] = DS_OUTPUT_TAG;
      // common at buf[3]: valid_flag1 = buf[4], player_leds = buf[46], R/G/B = buf[47..49]
      buf[4] = DS_VALID_FLAG1_LIGHTBAR | (setPlayerLed ? DS_VALID_FLAG1_PLAYER_LEDS : 0u);
      if (setPlayerLed) buf[46] = DS_PLAYER_LED_1;
      buf[47] = c.r;
      buf[48] = c.g;
      buf[49] = c.b;
      uint32_t crc = ComputeBtCrc32(buf.data(), 74);
      buf[74] = static_cast<uint8_t>(crc & 0xFFu);
      buf[75] = static_cast<uint8_t>((crc >> 8) & 0xFFu);
      buf[76] = static_cast<uint8_t>((crc >> 16) & 0xFFu);
      buf[77] = static_cast<uint8_t>((crc >> 24) & 0xFFu);
    } else {
      buf[0] = DS_OUTPUT_REPORT_USB;
      // common at buf[1]: valid_flag1 = buf[2], player_leds = buf[44], R/G/B = buf[45..47]
      buf[2] = DS_VALID_FLAG1_LIGHTBAR | (setPlayerLed ? DS_VALID_FLAG1_PLAYER_LEDS : 0u);
      if (setPlayerLed) buf[44] = DS_PLAYER_LED_1;
      buf[45] = c.r;
      buf[46] = c.g;
      buf[47] = c.b;
    }
    bool ok = WriteReport(buf);
    if (ok) {
      lastSentColor_ = c;
      hasSentColor_ = true;
    }
    return ok;
  }

  void InitLedIfNeeded(RgbColor target, ULONGLONG nowMs) {
    if (initStage_ == 0) {
      SendLightbarFadeOut();
      initStage_ = 1;
      initFadeMs_ = nowMs;
    } else if (initStage_ == 1 && (nowMs - initFadeMs_) >= 90ULL) {
      SendLightbarColor(target, true);
      initStage_ = 2;
    }
  }

  bool ReadyForLedUpdates() const { return initStage_ >= 2; }
  bool NeedsColor(RgbColor target) const { return !hasSentColor_ || lastSentColor_ != target; }
  void InvalidateColor() { hasSentColor_ = false; }
  ULONGLONG LastColorSentMs() const { return lastSentColorMs_; }
  void MarkColorSentNow(ULONGLONG nowMs) { lastSentColorMs_ = nowMs; }
  bool CheckToggleComboEdge(bool comboNow) {
    bool triggered = comboNow && !prevToggleCombo_;
    prevToggleCombo_ = comboNow;
    return triggered;
  }

  // Non-blocking overlapped HID read; returns true if a fresh input report was parsed
  bool PollInput(DualSenseState& outState, ULONGLONG nowMs) {
    if (dead_) return false;
    if (readBuf_.size() < inLen_) readBuf_.resize(inLen_, 0);

    bool gotAny = false;
    for (int drain = 0; drain < 6; ++drain) {
      if (!readPending_) {
        ResetEvent(readEv_);
        memset(&readOv_, 0, sizeof(readOv_));
        readOv_.hEvent = readEv_;
        DWORD got = 0;
        BOOL ok = ReadFile(handle_, readBuf_.data(), static_cast<DWORD>(readBuf_.size()), &got, &readOv_);
        if (ok) {
          if (ParseDualSenseInput(readBuf_.data(), got, isBt_, outState)) {
            gotAny = true;
            if (isBt_ && btEnhanced_ && readBuf_[0] == 0x01u && (nowMs - lastBtFeatureRetryMs_) > 1500ULL) {
              lastBtFeatureRetryMs_ = nowMs;
              ActivateBluetoothExtendedMode();
            }
          }
          continue;
        }
        DWORD err = GetLastError();
        if (err == ERROR_IO_PENDING) {
          readPending_ = true;
          break;
        }
        dead_ = true;
        break;
      } else {
        DWORD got = 0;
        if (GetOverlappedResult(handle_, &readOv_, &got, FALSE)) {
          readPending_ = false;
          if (ParseDualSenseInput(readBuf_.data(), got, isBt_, outState)) {
            gotAny = true;
            if (isBt_ && btEnhanced_ && readBuf_[0] == 0x01u && (nowMs - lastBtFeatureRetryMs_) > 1500ULL) {
              lastBtFeatureRetryMs_ = nowMs;
              ActivateBluetoothExtendedMode();
            }
          }
          continue;
        }
        DWORD err = GetLastError();
        if (err == ERROR_IO_INCOMPLETE) {
          break;
        }
        readPending_ = false;
        dead_ = true;
        break;
      }
    }
    return gotAny;
  }

private:
  bool WriteReport(const std::vector<uint8_t>& buf) {
    if (dead_) return false;
    ResetEvent(writeEv_);
    OVERLAPPED ov{};
    ov.hEvent = writeEv_;
    DWORD written = 0;
    BOOL ok = WriteFile(handle_, buf.data(), static_cast<DWORD>(buf.size()), &written, &ov);
    if (!ok) {
      DWORD err = GetLastError();
      if (err == ERROR_IO_PENDING) {
        if (WaitForSingleObject(writeEv_, 120) == WAIT_OBJECT_0) {
          ok = GetOverlappedResult(handle_, &ov, &written, FALSE);
        } else {
          CancelIoEx(handle_, &ov);
          return false;
        }
      } else {
        if (err == ERROR_DEVICE_NOT_CONNECTED || err == ERROR_GEN_FAILURE || err == ERROR_INVALID_HANDLE) {
          dead_ = true;
        }
        return false;
      }
    }
    return ok != FALSE;
  }

  std::wstring path_;
  HANDLE handle_ = INVALID_HANDLE_VALUE;
  bool isBt_ = false;
  USHORT inLen_ = 64, outLen_ = 48, featLen_ = 64;
  HANDLE readEv_ = nullptr, writeEv_ = nullptr;
  OVERLAPPED readOv_{};
  bool readPending_ = false;
  std::vector<uint8_t> readBuf_;
  uint8_t btSeq_ = 0;
  int initStage_ = 0;
  ULONGLONG initFadeMs_ = 0;
  ULONGLONG lastBtFeatureRetryMs_ = 0;
  RgbColor lastSentColor_{};
  ULONGLONG lastSentColorMs_ = 0;
  bool hasSentColor_ = false;
  bool prevToggleCombo_ = false;
  bool btEnhanced_ = false;
  bool dead_ = false;
};

// Enumerate all connected Sony DualSense / DualSense Edge HID paths
struct DiscoveredHid {
  std::wstring path;
  bool isBt = false;
  USHORT inLen = 64, outLen = 48, featLen = 64;
};

std::vector<DiscoveredHid> EnumerateDualSense() {
  std::vector<DiscoveredHid> out;
  GUID hidGuid{};
  HidD_GetHidGuid(&hidGuid);
  HDEVINFO info = SetupDiGetClassDevsW(&hidGuid, nullptr, nullptr, DIGCF_PRESENT | DIGCF_DEVICEINTERFACE);
  if (info == INVALID_HANDLE_VALUE) return out;

  SP_DEVICE_INTERFACE_DATA ifData{};
  ifData.cbSize = sizeof(ifData);
  for (DWORD idx = 0; SetupDiEnumDeviceInterfaces(info, nullptr, &hidGuid, idx, &ifData); ++idx) {
    DWORD reqSize = 0;
    SetupDiGetDeviceInterfaceDetailW(info, &ifData, nullptr, 0, &reqSize, nullptr);
    if (reqSize == 0) continue;
    std::vector<uint8_t> mem(reqSize, 0);
    auto* det = reinterpret_cast<PSP_DEVICE_INTERFACE_DETAIL_DATA_W>(mem.data());
    det->cbSize = sizeof(SP_DEVICE_INTERFACE_DETAIL_DATA_W);
    if (!SetupDiGetDeviceInterfaceDetailW(info, &ifData, det, reqSize, nullptr, nullptr))
      continue;

    HANDLE h = CreateFileW(det->DevicePath, GENERIC_READ | GENERIC_WRITE,
                           FILE_SHARE_READ | FILE_SHARE_WRITE, nullptr,
                           OPEN_EXISTING, FILE_FLAG_OVERLAPPED, nullptr);
    if (h == INVALID_HANDLE_VALUE) continue;

    HIDD_ATTRIBUTES attr{};
    attr.Size = sizeof(attr);
    if (HidD_GetAttributes(h, &attr) &&
        attr.VendorID == SONY_VID &&
        (attr.ProductID == PID_DUALSENSE || attr.ProductID == PID_DUALSENSE_EDGE)) {
      PHIDP_PREPARSED_DATA ppd = nullptr;
      if (HidD_GetPreparsedData(h, &ppd) && ppd) {
        HIDP_CAPS caps{};
        if (HidP_GetCaps(ppd, &caps) == HIDP_STATUS_SUCCESS) {
          // Gamepad top-level collection only (UsagePage 0x01, Usage 0x05)
          if (caps.UsagePage == 0x01 && caps.Usage == 0x05) {
            DiscoveredHid d;
            d.path = det->DevicePath;
            d.inLen = caps.InputReportByteLength;
            d.outLen = caps.OutputReportByteLength;
            d.featLen = caps.FeatureReportByteLength;
            // Bluetooth DualSense has 78-byte reports (or path contains "bthenum")
            std::wstring pLow = ToLowerW(d.path);
            d.isBt = (d.inLen >= 78) || (d.outLen >= 78) ||
                     (pLow.find(L"bthenum") != std::wstring::npos) ||
                     (pLow.find(L"00001124") != std::wstring::npos);
            out.push_back(std::move(d));
          }
        }
        HidD_FreePreparsedData(ppd);
      }
    }
    CloseHandle(h);
  }
  SetupDiDestroyDeviceInfoList(info);
  return out;
}

// ---------------------------------------------------------------------------
// Bluetooth Disconnect Helper (dynamic BluetoothAPIs.dll / bthprops.cpl)
// ---------------------------------------------------------------------------
uint64_t ExtractBtMacFromHidPath(const std::wstring& path) {
  std::wstring low = ToLowerW(path);
  size_t pos = 0;
  while ((pos = low.find(L'&', pos)) != std::wstring::npos) {
    size_t start = pos + 1;
    if (start + 12 <= low.size()) {
      wchar_t endCh = (start + 12 < low.size()) ? low[start + 12] : L'\0';
      if (endCh == L'_' || endCh == L'#' || endCh == L'&' || endCh == L'\0') {
        bool allHex = true;
        uint64_t val = 0;
        for (size_t i = 0; i < 12; ++i) {
          wchar_t ch = low[start + i];
          uint64_t digit = 0;
          if (ch >= L'0' && ch <= L'9') digit = uint64_t(ch - L'0');
          else if (ch >= L'a' && ch <= L'f') digit = uint64_t(ch - L'a' + 10);
          else { allHex = false; break; }
          val = (val << 4) | digit;
        }
        if (allHex && val != 0) return val;
      }
    }
    pos = start;
  }
  return 0;
}

void DisconnectDualSenseBluetooth(const std::vector<uint64_t>& knownAddrs) {
  HMODULE mod = LoadLibraryW(L"BluetoothAPIs.dll");
  if (!mod) mod = LoadLibraryW(L"bthprops.cpl");
  if (!mod) return;

  struct PswBtFindRadioParams {
    DWORD dwSize;
  };
  struct PswBtDeviceSearchParams {
    DWORD dwSize;
    BOOL fReturnAuthenticated;
    BOOL fReturnRemembered;
    BOOL fReturnUnknown;
    BOOL fReturnConnected;
    BOOL fIssueInquiry;
    UCHAR cTimeoutMultiplier;
    HANDLE hRadio;
  };
  struct PswBtAddress {
    union {
      uint64_t ullLong;
      BYTE rgBytes[6];
    };
  };
  struct PswBtDeviceInfo {
    DWORD dwSize;
    PswBtAddress Address;
    ULONG ulClassofDevice;
    BOOL fConnected;
    BOOL fRemembered;
    BOOL fAuthenticated;
    SYSTEMTIME stLastSeen;
    SYSTEMTIME stLastUsed;
    WCHAR szName[248];
  };

  using FnFindFirstRadio = HANDLE (WINAPI*)(const PswBtFindRadioParams*, HANDLE*);
  using FnFindNextRadio  = BOOL (WINAPI*)(HANDLE, HANDLE*);
  using FnFindRadioClose = BOOL (WINAPI*)(HANDLE);
  using FnFindFirstDev   = HANDLE (WINAPI*)(const PswBtDeviceSearchParams*, PswBtDeviceInfo*);
  using FnFindNextDev    = BOOL (WINAPI*)(HANDLE, PswBtDeviceInfo*);
  using FnFindDevClose   = BOOL (WINAPI*)(HANDLE);

  auto pFindFirstRadio = reinterpret_cast<FnFindFirstRadio>(reinterpret_cast<void*>(GetProcAddress(mod, "BluetoothFindFirstRadio")));
  auto pFindNextRadio  = reinterpret_cast<FnFindNextRadio>(reinterpret_cast<void*>(GetProcAddress(mod, "BluetoothFindNextRadio")));
  auto pFindRadioClose = reinterpret_cast<FnFindRadioClose>(reinterpret_cast<void*>(GetProcAddress(mod, "BluetoothFindRadioClose")));
  auto pFindFirstDev   = reinterpret_cast<FnFindFirstDev>(reinterpret_cast<void*>(GetProcAddress(mod, "BluetoothFindFirstDevice")));
  auto pFindNextDev    = reinterpret_cast<FnFindNextDev>(reinterpret_cast<void*>(GetProcAddress(mod, "BluetoothFindNextDevice")));
  auto pFindDevClose   = reinterpret_cast<FnFindDevClose>(reinterpret_cast<void*>(GetProcAddress(mod, "BluetoothFindDeviceClose")));

  if (pFindFirstRadio && pFindRadioClose) {
    PswBtFindRadioParams rp{};
    rp.dwSize = sizeof(rp);
    HANDLE hRadio = nullptr;
    HANDLE hRadioFind = pFindFirstRadio(&rp, &hRadio);
    if (hRadioFind) {
      do {
        std::vector<uint64_t> toDisconnect = knownAddrs;
        if (pFindFirstDev && pFindNextDev && pFindDevClose) {
          PswBtDeviceSearchParams sp{};
          sp.dwSize = sizeof(sp);
          sp.fReturnAuthenticated = TRUE;
          sp.fReturnRemembered = TRUE;
          sp.fReturnUnknown = FALSE;
          sp.fReturnConnected = TRUE;
          sp.fIssueInquiry = FALSE;
          sp.cTimeoutMultiplier = 0;
          sp.hRadio = hRadio;
          PswBtDeviceInfo di{};
          di.dwSize = sizeof(di);
          HANDLE hDevFind = pFindFirstDev(&sp, &di);
          if (hDevFind) {
            do {
              if (!di.fConnected || di.Address.ullLong == 0) continue;
              std::wstring nm = ToLowerW(di.szName);
              bool match = (nm.find(L"wireless controller") != std::wstring::npos) ||
                           (nm.find(L"dualsense") != std::wstring::npos);
              if (!match) {
                for (uint64_t ka : knownAddrs) {
                  if (ka == di.Address.ullLong) { match = true; break; }
                }
              }
              if (match) {
                bool exists = false;
                for (uint64_t x : toDisconnect) if (x == di.Address.ullLong) { exists = true; break; }
                if (!exists) toDisconnect.push_back(di.Address.ullLong);
              }
            } while (pFindNextDev(hDevFind, &di));
            pFindDevClose(hDevFind);
          }
        }
        for (uint64_t addr : toDisconnect) {
          if (addr == 0) continue;
          DWORD bytesRet = 0;
          DeviceIoControl(hRadio, IOCTL_BTH_DISCONNECT_DEVICE_CODE, &addr, sizeof(addr),
                          nullptr, 0, &bytesRet, nullptr);
        }
        CloseHandle(hRadio);
        hRadio = nullptr;
      } while (pFindNextRadio && pFindNextRadio(hRadioFind, &hRadio));
      pFindRadioClose(hRadioFind);
    }
  }
  FreeLibrary(mod);
}

// ---------------------------------------------------------------------------
// Software Cursor Overlay (for headless / no-physical-mouse Windows 11 setups)
// ---------------------------------------------------------------------------
constexpr UINT_PTR TIMER_SOFT_CURSOR = 1u;
constexpr UINT     WM_APP_CURSOR_STATE = WM_APP + 1u;

std::atomic<bool> g_running{ true };
std::atomic<bool> g_rescanNeeded{ true };
std::atomic<bool> g_softCursorActive{ false };
std::atomic<HWND> g_hostHwnd{ nullptr };

class SoftCursorOverlay {
public:
  bool Init(HINSTANCE hInst) {
    WNDCLASSEXW wc{};
    wc.cbSize = sizeof(wc);
    wc.lpfnWndProc = DefWindowProcW;
    wc.hInstance = hInst;
    wc.lpszClassName = L"PSWControllerCursorOverlay";
    RegisterClassExW(&wc);

    size_ = std::max(48, std::max(GetSystemMetrics(SM_CXCURSOR), GetSystemMetrics(SM_CYCURSOR)));
    hwnd_ = CreateWindowExW(
      WS_EX_LAYERED | WS_EX_TRANSPARENT | WS_EX_TOOLWINDOW | WS_EX_NOACTIVATE | WS_EX_TOPMOST,
      wc.lpszClassName, L"", WS_POPUP,
      0, 0, size_, size_, nullptr, nullptr, hInst, nullptr);
    if (!hwnd_) return false;

    HDC screenDc = GetDC(nullptr);
    memDc_ = CreateCompatibleDC(screenDc);
    altDc_ = CreateCompatibleDC(screenDc);
    BITMAPINFO bmi{};
    bmi.bmiHeader.biSize = sizeof(BITMAPINFOHEADER);
    bmi.bmiHeader.biWidth = size_;
    bmi.bmiHeader.biHeight = -size_;
    bmi.bmiHeader.biPlanes = 1;
    bmi.bmiHeader.biBitCount = 32;
    bmi.bmiHeader.biCompression = BI_RGB;
    dib_ = CreateDIBSection(screenDc, &bmi, DIB_RGB_COLORS, reinterpret_cast<void**>(&bits_), nullptr, 0);
    altDib_ = CreateDIBSection(screenDc, &bmi, DIB_RGB_COLORS, reinterpret_cast<void**>(&altBits_), nullptr, 0);
    ReleaseDC(nullptr, screenDc);
    if (!memDc_ || !altDc_ || !dib_ || !altDib_ || !bits_ || !altBits_) {
      Destroy();
      return false;
    }
    oldBmp_ = SelectObject(memDc_, dib_);
    oldAltBmp_ = SelectObject(altDc_, altDib_);
    return true;
  }

  void Destroy() {
    if (memDc_ && oldBmp_) { SelectObject(memDc_, oldBmp_); oldBmp_ = nullptr; }
    if (altDc_ && oldAltBmp_) { SelectObject(altDc_, oldAltBmp_); oldAltBmp_ = nullptr; }
    if (dib_) { DeleteObject(dib_); dib_ = nullptr; bits_ = nullptr; }
    if (altDib_) { DeleteObject(altDib_); altDib_ = nullptr; altBits_ = nullptr; }
    if (memDc_) { DeleteDC(memDc_); memDc_ = nullptr; }
    if (altDc_) { DeleteDC(altDc_); altDc_ = nullptr; }
    if (hwnd_) { DestroyWindow(hwnd_); hwnd_ = nullptr; }
    visible_ = false;
    lastCursor_ = nullptr;
  }

  void Hide() {
    if (hwnd_ && visible_) {
      ShowWindow(hwnd_, SW_HIDE);
      visible_ = false;
    }
  }

  void Update(bool active) {
    if (!hwnd_ || !active) {
      Hide();
      return;
    }
    CURSORINFO ci{};
    ci.cbSize = sizeof(ci);
    BOOL hasCi = GetCursorInfo(&ci);
    bool mousePresent = (GetSystemMetrics(SM_MOUSEPRESENT) != 0);
    if (mousePresent && hasCi && (ci.flags & CURSOR_SHOWING)) {
      Hide();
      return;
    }

    POINT pt{};
    if (!GetCursorPos(&pt)) {
      Hide();
      return;
    }
    HCURSOR hcur = (hasCi && ci.hCursor) ? ci.hCursor : LoadCursorW(nullptr, IDC_ARROW);
    if (!hcur) {
      Hide();
      return;
    }

    bool needRedraw = !visible_ || (hcur != lastCursor_);
    if (needRedraw) {
      ICONINFO ii{};
      if (GetIconInfo(hcur, &ii)) {
        hotX_ = static_cast<int>(ii.xHotspot);
        hotY_ = static_cast<int>(ii.yHotspot);
        if (ii.hbmMask) DeleteObject(ii.hbmMask);
        if (ii.hbmColor) DeleteObject(ii.hbmColor);
      } else {
        hotX_ = 0;
        hotY_ = 0;
      }

      const size_t pxCount = static_cast<size_t>(size_) * static_cast<size_t>(size_);
      std::memset(bits_, 0, pxCount * 4);
      std::memset(altBits_, 0xFF, pxCount * 4);
      DrawIconEx(memDc_, 0, 0, hcur, 0, 0, 0, nullptr, DI_NORMAL);
      DrawIconEx(altDc_, 0, 0, hcur, 0, 0, 0, nullptr, DI_NORMAL);

      bool hasAlpha = false;
      for (size_t i = 0; i < pxCount; ++i) {
        if ((bits_[i] >> 24) != 0u) { hasAlpha = true; break; }
      }
      if (!hasAlpha) {
        for (size_t i = 0; i < pxCount; ++i) {
          uint32_t pb = bits_[i];
          uint32_t pw = altBits_[i];
          int rB = int((pb >> 16) & 0xFFu);
          int gB = int((pb >> 8) & 0xFFu);
          int bB = int(pb & 0xFFu);
          int dR = int((pw >> 16) & 0xFFu) - rB;
          int dG = int((pw >> 8) & 0xFFu) - gB;
          int dB = int(pw & 0xFFu) - bB;
          int dAvg = (dR + dG + dB) / 3;
          if (dAvg >= 250) {
            bits_[i] = 0u;
          } else if (dAvg <= -180) {
            // Inverted/XOR cursor (e.g. monochrome I-beam): crisp neutral light glyph
            bits_[i] = 0xFFDCDCDCu;
          } else {
            int a = std::clamp(255 - dAvg, 0, 255);
            int r = std::clamp(rB, 0, a);
            int g = std::clamp(gB, 0, a);
            int b = std::clamp(bB, 0, a);
            bits_[i] = (uint32_t(a) << 24) | (uint32_t(r) << 16) | (uint32_t(g) << 8) | uint32_t(b);
          }
        }
      }

      POINT dst{ pt.x - hotX_, pt.y - hotY_ };
      POINT src{ 0, 0 };
      SIZE sz{ size_, size_ };
      BLENDFUNCTION bf{};
      bf.BlendOp = AC_SRC_OVER;
      bf.SourceConstantAlpha = 255;
      bf.AlphaFormat = AC_SRC_ALPHA;
      UpdateLayeredWindow(hwnd_, nullptr, &dst, &sz, memDc_, &src, 0, &bf, ULW_ALPHA);
      SetWindowPos(hwnd_, HWND_TOPMOST, dst.x, dst.y, 0, 0, SWP_NOSIZE | SWP_NOACTIVATE | SWP_SHOWWINDOW);
      visible_ = true;
      lastCursor_ = hcur;
      lastPt_ = pt;
    } else if (pt.x != lastPt_.x || pt.y != lastPt_.y) {
      SetWindowPos(hwnd_, HWND_TOPMOST, pt.x - hotX_, pt.y - hotY_, 0, 0, SWP_NOSIZE | SWP_NOACTIVATE | SWP_SHOWWINDOW);
      lastPt_ = pt;
    }
  }

private:
  HWND hwnd_ = nullptr;
  HDC memDc_ = nullptr;
  HDC altDc_ = nullptr;
  HBITMAP dib_ = nullptr;
  HBITMAP altDib_ = nullptr;
  HGDIOBJ oldBmp_ = nullptr;
  HGDIOBJ oldAltBmp_ = nullptr;
  uint32_t* bits_ = nullptr;
  uint32_t* altBits_ = nullptr;
  int size_ = 48;
  int hotX_ = 0;
  int hotY_ = 0;
  bool visible_ = false;
  HCURSOR lastCursor_ = nullptr;
  POINT lastPt_{};
};

SoftCursorOverlay g_softCursor;
bool g_softCursorTimerOn = false;

LRESULT CALLBACK HotplugWndProc(HWND hwnd, UINT msg, WPARAM wp, LPARAM lp) {
  if (msg == WM_DEVICECHANGE) {
    if (wp == DBT_DEVICEARRIVAL || wp == DBT_DEVICEREMOVECOMPLETE || wp == DBT_DEVNODES_CHANGED) {
      g_rescanNeeded.store(true);
    }
  } else if (msg == WM_APP_CURSOR_STATE) {
    bool want = (wp != 0);
    if (want && !g_softCursorTimerOn) {
      SetTimer(hwnd, TIMER_SOFT_CURSOR, 16, nullptr);
      g_softCursorTimerOn = true;
    } else if (!want && g_softCursorTimerOn) {
      KillTimer(hwnd, TIMER_SOFT_CURSOR);
      g_softCursorTimerOn = false;
    }
    g_softCursor.Update(want);
    return 0;
  } else if (msg == WM_TIMER && wp == TIMER_SOFT_CURSOR) {
    bool want = g_softCursorActive.load();
    g_softCursor.Update(want);
    if (!want && g_softCursorTimerOn) {
      KillTimer(hwnd, TIMER_SOFT_CURSOR);
      g_softCursorTimerOn = false;
    }
    return 0;
  } else if (msg == WM_QUERYENDSESSION || msg == WM_ENDSESSION || msg == WM_CLOSE) {
    g_running.store(false);
    return TRUE;
  }
  return DefWindowProcW(hwnd, msg, wp, lp);
}

// ---------------------------------------------------------------------------
// Worker Loop: Manages DualSense devices, RGB engine, and Desktop Control
// ---------------------------------------------------------------------------
struct ScopedCrossIlSa {
  SECURITY_ATTRIBUTES sa{};
  PSECURITY_DESCRIPTOR psd = nullptr;
  bool valid = false;

  ScopedCrossIlSa() {
    // Allow Medium-IL Dashboard (same interactive user) to signal High-IL elevated PSWController events/mutex.
    if (ConvertStringSecurityDescriptorToSecurityDescriptorW(
          L"D:(A;;GA;;;SY)(A;;GA;;;BA)(A;;GA;;;IU)S:(ML;;NW;;;ME)",
          SDDL_REVISION_1, &psd, nullptr)) {
      sa.nLength = sizeof(sa);
      sa.lpSecurityDescriptor = psd;
      sa.bInheritHandle = FALSE;
      valid = true;
    }
  }
  ~ScopedCrossIlSa() {
    if (psd) LocalFree(psd);
  }
  LPSECURITY_ATTRIBUTES get() { return valid ? &sa : nullptr; }
};

void ControllerWorker(HANDLE stopEvent) {
  GameDetector gameDetector;
  DesktopMapper mapper;
  DsLedBridge dsLed;
  std::vector<std::unique_ptr<DualSenseDevice>> devices;
  ScopedCrossIlSa ipcSa;
  HANDLE disconnectEvent = CreateEventW(ipcSa.get(), FALSE, FALSE, EVENT_DISCONNECT_NAME);
  ULONGLONG disconnectSuppressUntilMs = 0;

  ControllerConfig cfg = LoadConfig();
  bool manualDesktopOverride = (cfg.desktopControl != 0);
  ULONGLONG lastCfgLoadMs = GetTickCount64();
  ULONGLONG lastScanMs = 0;
  ULONGLONG lastGameCheckMs = 0;
  ULONGLONG lastExtCheckMs = 0;
  ULONGLONG lastLedTickMs = 0;
  ULONGLONG lastGameLedPollMs = 0;
  ULONGLONG lastStatusWriteMs = 0;
  ULONGLONG flashUntilMs = 0;
  ULONGLONG lastToggleMs = 0;
  bool gameModeActive = false;
  bool gameOwnsLed = false;
  uint32_t baselineGameLedCount = 0;
  uint32_t gameLedRgb = 0;
  std::wstring activeGameExe;
  std::wstring yieldedToApp;
  double flowHueDeg = 195.0; // Start on Iceblue hue!
  ULONGLONG lastFlowMs = GetTickCount64();
  RgbColor currentTargetRgb = ComputeConsoleSyncRgb(cfg);
  uint32_t lastBatPct = 0;
  bool hasValidBat = false;
  bool lastCharging = false;
  bool lastSoftCursorWant = false;

  while (g_running.load()) {
    if (WaitForSingleObject(stopEvent, 0) == WAIT_OBJECT_0) {
      g_running.store(false);
      break;
    }

    ULONGLONG now = GetTickCount64();

    // Handle explicit Bluetooth disconnect request from Dashboard
    if (disconnectEvent && WaitForSingleObject(disconnectEvent, 0) == WAIT_OBJECT_0) {
      std::vector<uint64_t> btAddrs;
      for (const auto& d : devices) {
        if (d->IsBluetooth()) {
          uint64_t mac = ExtractBtMacFromHidPath(d->Path());
          if (mac != 0) btAddrs.push_back(mac);
        }
      }
      mapper.ReleaseAll();
      devices.erase(std::remove_if(devices.begin(), devices.end(),
        [](const std::unique_ptr<DualSenseDevice>& d) { return d->IsBluetooth(); }), devices.end());
      if (devices.empty()) {
        hasValidBat = false;
        lastBatPct = 0;
        lastCharging = false;
      }
      disconnectSuppressUntilMs = now + 4500ULL;
      DisconnectDualSenseBluetooth(btAddrs);
      lastStatusWriteMs = 0;
    }

    // 0. Yield completely to any third-party controller software (DS4Windows, DualSenseX, DSX, reWASD, etc.)
    if (now - lastExtCheckMs >= 1200ULL) {
      lastExtCheckMs = now;
      std::wstring ext = DetectExternalControllerSoftware();
      if (!ext.empty() && yieldedToApp.empty()) {
        // Release all synthetic keys and close all HID handles immediately so external app has exclusive control
        dsLed.ReleaseOwner();
        mapper.ReleaseAll();
        devices.clear();
        gameOwnsLed = false;
      }
      if (ext.empty() && !yieldedToApp.empty()) {
        g_rescanNeeded.store(true);
      }
      yieldedToApp = ext;
    }

    if (!yieldedToApp.empty()) {
      if (lastSoftCursorWant) {
        lastSoftCursorWant = false;
        g_softCursorActive.store(false);
        if (HWND h = g_hostHwnd.load()) PostMessageW(h, WM_APP_CURSOR_STATE, 0, 0);
      }
      if (now - lastStatusWriteMs >= 500ULL) {
        lastStatusWriteMs = now;
        WriteStatusToRegistry(false, 0, L"", 0, false, false, L"", 0, false, yieldedToApp);
      }
      Sleep(120);
      continue;
    }

    // 1. Reload config & Console LED every 80ms when connected (instant live response), 1000ms when idle
    if (now - lastCfgLoadMs >= (devices.empty() ? 1000ULL : 80ULL)) {
      lastCfgLoadMs = now;
      ControllerConfig nc = LoadConfig();
      if (nc.desktopControl != cfg.desktopControl) {
        manualDesktopOverride = (nc.desktopControl != 0);
      }
      if (nc.allowGameLed != cfg.allowGameLed) {
        uint32_t cnt = 0, grgb = 0;
        if (dsLed.PollGameLed(cnt, grgb, now)) baselineGameLedCount = cnt;
        gameOwnsLed = false;
        gameLedRgb = 0;
        for (auto& d : devices) d->InvalidateColor();
      }
      if (nc.btEnhancedMode != cfg.btEnhancedMode) {
        for (auto& d : devices) d->SetBtEnhanced(nc.btEnhancedMode != 0u);
        lastStatusWriteMs = 0;
      }
      cfg = nc;
    }

    // 2. Rescan DualSense HID devices immediately on WM_DEVICECHANGE hotplug event, or safety poll (5s idle / 1.5s active)
    if (g_rescanNeeded.exchange(false) || (now - lastScanMs >= (devices.empty() ? 5000ULL : 1500ULL))) {
      lastScanMs = now;
      // Remove disconnected devices
      devices.erase(std::remove_if(devices.begin(), devices.end(),
        [](const std::unique_ptr<DualSenseDevice>& d) { return d->IsDead(); }), devices.end());

      auto found = EnumerateDualSense();
      for (const auto& f : found) {
        if (f.isBt && now < disconnectSuppressUntilMs) continue;
        bool exists = false;
        for (const auto& d : devices) {
          if (_wcsicmp(d->Path().c_str(), f.path.c_str()) == 0) { exists = true; break; }
        }
        if (!exists) {
          HANDLE h = CreateFileW(f.path.c_str(), GENERIC_READ | GENERIC_WRITE,
                                 FILE_SHARE_READ | FILE_SHARE_WRITE, nullptr,
                                 OPEN_EXISTING, FILE_FLAG_OVERLAPPED, nullptr);
          if (h != INVALID_HANDLE_VALUE) {
            devices.push_back(std::make_unique<DualSenseDevice>(
              f.path, h, f.isBt, f.inLen, f.outLen, f.featLen, cfg.btEnhancedMode != 0u));
          }
        }
      }
      if (devices.empty()) {
        mapper.ReleaseAll();
        hasValidBat = false;
        lastBatPct = 0;
        lastCharging = false;
      }
    }

    // 3. Check Game Mode Pass-Through every 200ms (only while a controller is connected)
    if (!devices.empty() && (now - lastGameCheckMs >= 200ULL)) {
      lastGameCheckMs = now;
      bool prevGame = gameModeActive;
      gameModeActive = gameDetector.IsGameActive(activeGameExe);
      if (gameModeActive && !prevGame) {
        mapper.ReleaseAll();
        uint32_t cnt = 0, grgb = 0;
        if (dsLed.PollGameLed(cnt, grgb, now)) baselineGameLedCount = cnt;
        gameOwnsLed = false;
        gameLedRgb = 0;
      } else if (!gameModeActive && prevGame) {
        if (gameOwnsLed) {
          gameOwnsLed = false;
          gameLedRgb = 0;
          for (auto& d : devices) d->InvalidateColor();
        }
      }
    }

    // 4. Compute Target RGB Color
    if (now < flashUntilMs) {
      // Visual pulse feedback when toggling PS+Options
      bool onPhase = (((flashUntilMs - now) / 110ULL) % 2ULL) == 0ULL;
      currentTargetRgb = onPhase ? RgbColor{ 255, 255, 255 } : RgbColor{ 0, 0, 0 };
    } else if (cfg.ledMode == 0u) {
      // Default: Live synchronized to PS5 Console LED (Iceblue default!)
      currentTargetRgb = ComputeConsoleSyncRgb(cfg);
    } else if (cfg.ledMode == 1u) {
      // Static: Full RGB Spectrum color from Dashboard
      RgbColor raw{
        static_cast<uint8_t>((cfg.staticColor >> 16) & 0xFFu),
        static_cast<uint8_t>((cfg.staticColor >> 8) & 0xFFu),
        static_cast<uint8_t>(cfg.staticColor & 0xFFu)
      };
      double bNorm = std::clamp(double(cfg.brightness) / 100.0, 0.0, 1.0);
      currentTargetRgb = ScaleRgb(raw, bNorm);
    } else {
      // RGB Flow: Silky smooth 360-degree full spectrum HSV glide
      double dt = std::min(0.1, double(now - lastFlowMs) / 1000.0);
      lastFlowMs = now;
      // Speed 1% = 14 deg/s (~25s full cycle), 50% = 95 deg/s (~3.8s), 100% = 260 deg/s (~1.4s)
      double sp = double(cfg.flowSpeed) / 100.0;
      double degPerSec = 14.0 + (sp * sp * 186.0) + (sp * 60.0);
      flowHueDeg = std::fmod(flowHueDeg + degPerSec * dt, 360.0);
      double v = std::clamp(double(cfg.brightness) / 100.0, 0.0, 1.0);
      currentTargetRgb = HsvToRgb(flowHueDeg, 1.0, v);
    }
    if (cfg.ledMode != 2u) {
      lastFlowMs = now;
    }

    // 5. Sync kernel LED policy & detect game LED writes when "Let game decide" is enabled
    //    Skip kernel LED ownership when all connected devices are BT in Standard (0x01) mode.
    bool anyLedDevice = false;
    for (const auto& d : devices) {
      if (!d->IsDead() && d->AllowsLedWrites()) { anyLedDevice = true; break; }
    }
    if (anyLedDevice) {
      dsLed.SyncPolicy(cfg.allowGameLed, true, now);
    } else {
      dsLed.ReleaseOwner();
      if (gameOwnsLed) { gameOwnsLed = false; gameLedRgb = 0; }
    }
    if (anyLedDevice && cfg.allowGameLed != 0u && gameModeActive && (now - lastGameLedPollMs >= 120ULL)) {
      lastGameLedPollMs = now;
      uint32_t cnt = 0, grgb = 0;
      if (dsLed.PollGameLed(cnt, grgb, now)) {
        if (cnt != baselineGameLedCount) {
          gameOwnsLed = true;
          gameLedRgb = grgb;
        }
      }
    }

    // 5b. Drive Lightbar RGB (throttled to ~28 Hz in RGB Flow so BT HID stays crisp & lag-free)
    //     NEVER send 0x05/0x31 packets to Bluetooth DualSense in Standard (0x01) compatibility mode!
    ULONGLONG ledMinInterval = (cfg.ledMode == 2u) ? 35ULL : 45ULL;
    bool ledTickDue = (now - lastLedTickMs >= ledMinInterval);
    if (anyLedDevice && !gameOwnsLed) {
      bool anySent = false;
      for (auto& d : devices) {
        if (d->IsDead() || !d->AllowsLedWrites()) continue;
        if (!d->ReadyForLedUpdates()) {
          dsLed.SyncTargetRgb(currentTargetRgb.toDword(), now);
          d->InitLedIfNeeded(currentTargetRgb, now);
          d->MarkColorSentNow(now);
          anySent = true;
        } else if (ledTickDue) {
          bool needReassert = (cfg.allowGameLed == 0u) && gameModeActive &&
                              (!d->IsBluetooth() || !dsLed.IsKernelAvailable()) &&
                              ((now - d->LastColorSentMs()) >= 350ULL);
          if (d->NeedsColor(currentTargetRgb) || needReassert) {
            dsLed.SyncTargetRgb(currentTargetRgb.toDword(), now);
            if (d->SendLightbarColor(currentTargetRgb)) {
              d->MarkColorSentNow(now);
              anySent = true;
            }
          }
        }
      }
      if (ledTickDue || anySent) lastLedTickMs = now;
    } else if (ledTickDue) {
      lastLedTickMs = now;
    }

    // 6. Poll DualSense Input & Run Desktop Control (only when enabled AND not in a game)
    bool desktopActive = (cfg.desktopControl != 0) && manualDesktopOverride && !gameModeActive;
    bool anyInput = false;
    for (size_t i = 0; i < devices.size(); ++i) {
      DualSenseState st{};
      if (devices[i]->PollInput(st, now) && st.valid) {
        anyInput = true;
        bool comboHeld = st.ps && st.options;
        bool comboEdge = devices[i]->CheckToggleComboEdge(comboHeld);
        if (i == 0) {
          if (st.hasBattery) {
            lastBatPct = st.batteryPct;
            lastCharging = st.charging;
            hasValidBat = true;
          }
          mapper.Process(st, now, cfg.cursorSpeed, cfg.touchpadSpeed, desktopActive, comboHeld, cfg.muteButton != 0u);
        }
        if (comboEdge && cfg.desktopControl != 0 && (now - lastToggleMs >= 450ULL)) {
          lastToggleMs = now;
          manualDesktopOverride = !manualDesktopOverride;
          if (!manualDesktopOverride) mapper.ReleaseAll();
          if (anyLedDevice) flashUntilMs = now + 440ULL;
          lastStatusWriteMs = 0;
        }
      }
    }

    // 6b. Drive software cursor overlay timer only while Desktop Mode + controller are active
    {
      bool wantSoftCursor = desktopActive && !devices.empty();
      if (wantSoftCursor != lastSoftCursorWant) {
        lastSoftCursorWant = wantSoftCursor;
        g_softCursorActive.store(wantSoftCursor);
        if (HWND h = g_hostHwnd.load()) PostMessageW(h, WM_APP_CURSOR_STATE, wantSoftCursor ? 1 : 0, 0);
      }
    }

    // 7. Publish live status for Dashboard every 350ms when connected (2s when idle, or immediately on disconnect)
    if (now - lastStatusWriteMs >= (devices.empty() ? 2000ULL : 350ULL)) {
      lastStatusWriteMs = now;
      bool conn = !devices.empty();
      const wchar_t* tr = conn ? (devices[0]->IsBluetooth() ? L"Bluetooth" : L"USB") : L"";
      bool btStd = conn && devices[0]->IsBluetooth() && (cfg.btEnhancedMode == 0u);
      WriteStatusToRegistry(conn, static_cast<uint32_t>(devices.size()), tr,
                            (conn && hasValidBat) ? lastBatPct : 0u, conn && hasValidBat && lastCharging,
                            gameModeActive, activeGameExe,
                            gameOwnsLed ? gameLedRgb : currentTargetRgb.toDword(),
                            (cfg.desktopControl != 0) && manualDesktopOverride, yieldedToApp,
                            gameOwnsLed, gameLedRgb, conn && hasValidBat, btStd);
    }

    // Sleep 4/8ms (~125-250Hz poll) when connected, 250ms when waiting for a controller (WM_DEVICECHANGE wakes on hotplug)
    Sleep(devices.empty() ? 250 : (anyInput ? 4 : 8));
  }

  g_softCursorActive.store(false);
  if (HWND h = g_hostHwnd.load()) PostMessageW(h, WM_APP_CURSOR_STATE, 0, 0);
  dsLed.ReleaseOwner();
  mapper.ReleaseAll();
  WriteStatusToRegistry(false, 0, L"", 0, false, false, L"", 0, false, L"", false, 0, false);
  if (disconnectEvent) CloseHandle(disconnectEvent);
}

} // namespace

int WINAPI wWinMain(HINSTANCE hInst, HINSTANCE, LPWSTR lpCmdLine, int) {
  // Handle --stop cleanly
  if (lpCmdLine && wcsstr(lpCmdLine, L"--stop")) {
    HANDLE ev = OpenEventW(EVENT_MODIFY_STATE, FALSE, EVENT_STOP_NAME);
    if (ev) {
      SetEvent(ev);
      CloseHandle(ev);
    }
    return 0;
  }

  // Handle --disconnect cleanly (signal running daemon or disconnect directly)
  if (lpCmdLine && wcsstr(lpCmdLine, L"--disconnect")) {
    HANDLE ev = OpenEventW(EVENT_MODIFY_STATE, FALSE, EVENT_DISCONNECT_NAME);
    if (ev) {
      SetEvent(ev);
      CloseHandle(ev);
      Sleep(150);
      return 0;
    }
    DisconnectDualSenseBluetooth({});
    return 0;
  }

  // Single-instance guard per user session (cross-IL SA allows Medium-IL Dashboard IPC)
  ScopedCrossIlSa ipcSa;
  HANDLE mutex = CreateMutexW(ipcSa.get(), TRUE, MUTEX_NAME);
  if (!mutex || GetLastError() == ERROR_ALREADY_EXISTS) {
    if (mutex) CloseHandle(mutex);
    return 0;
  }

  HANDLE stopEvent = CreateEventW(ipcSa.get(), TRUE, FALSE, EVENT_STOP_NAME);
  if (!stopEvent) {
    CloseHandle(mutex);
    return 1;
  }
  ResetEvent(stopEvent);

  SetProcessDPIAware();
  InitCrc32Table();

  // Register hidden window for instant WM_DEVICECHANGE HID hotplug notifications
  WNDCLASSEXW wc{};
  wc.cbSize = sizeof(wc);
  wc.lpfnWndProc = HotplugWndProc;
  wc.hInstance = hInst;
  wc.lpszClassName = L"PSWloaderControllerHost";
  RegisterClassExW(&wc);

  HWND hwnd = CreateWindowExW(0, wc.lpszClassName, L"PSWController", 0,
                              0, 0, 0, 0, HWND_MESSAGE, nullptr, hInst, nullptr);
  g_hostHwnd.store(hwnd);
  g_softCursor.Init(hInst);
  HDEVNOTIFY hNotify = nullptr;
  if (hwnd) {
    GUID hidGuid{};
    HidD_GetHidGuid(&hidGuid);
    DEV_BROADCAST_DEVICEINTERFACE_W filter{};
    filter.dbcc_size = sizeof(filter);
    filter.dbcc_devicetype = DBT_DEVTYP_DEVICEINTERFACE;
    filter.dbcc_classguid = hidGuid;
    hNotify = RegisterDeviceNotificationW(hwnd, &filter, DEVICE_NOTIFY_WINDOW_HANDLE);
  }

  std::thread worker(ControllerWorker, stopEvent);

  MSG msg{};
  while (g_running.load()) {
    DWORD wr = MsgWaitForMultipleObjects(1, &stopEvent, FALSE, 250, QS_ALLINPUT);
    if (wr == WAIT_OBJECT_0) {
      g_running.store(false);
      break;
    }
    while (PeekMessageW(&msg, nullptr, 0, 0, PM_REMOVE)) {
      if (msg.message == WM_QUIT) {
        g_running.store(false);
        break;
      }
      TranslateMessage(&msg);
      DispatchMessageW(&msg);
    }
  }

  g_running.store(false);
  SetEvent(stopEvent);
  if (worker.joinable()) worker.join();

  if (hwnd && g_softCursorTimerOn) { KillTimer(hwnd, TIMER_SOFT_CURSOR); g_softCursorTimerOn = false; }
  g_softCursor.Destroy();
  g_virtualMouseCursorGuard.Restore();
  g_hostHwnd.store(nullptr);
  if (hNotify) UnregisterDeviceNotification(hNotify);
  if (hwnd) DestroyWindow(hwnd);
  CloseHandle(stopEvent);
  CloseHandle(mutex);
  return 0;
}
