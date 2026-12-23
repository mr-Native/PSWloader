# PSWBluetoothSync.ps1 - Import GameOS Bluetooth BR/EDR pairings into Windows BTHPORT.
# Ports GameOS Bluetooth pairing sync (ps5-linux-loader source/bluetooth.c + ps5-linux-patches
# bluetooth/ps5-bt-sync) to native Windows 11.
#
# Sources (checked in order):
#   1. Volatile UEFI Runtime Variable "PswBtPairings" (GUID {5efc5ae0-b753-4f7a-a662-e34d15a6d8e5}),
#      staged by PSWloader.elf into the reserved arena and published by UEFI before RAM wipe.
#   2. Optional JSON v2 export at C:\PSWloader\ps5-bt-sync.json (compatible with ps5-bt-sync;
#      deleted after import so plaintext link keys do not linger on disk).
#
# Must run as NT AUTHORITY\SYSTEM (e.g. via ps5-postboot.ps1) to write BTHPORT\Parameters\Keys.
# Classic BR/EDR link keys use identical byte order in GameOS, BlueZ, and Windows (no reversal).
# Link key bytes are never written to console or log files.

param(
  [string]$JsonPath = 'C:\PSWloader\ps5-bt-sync.json',
  [string]$TestBlobPath = '',
  [string]$AdapterMacOverride = '',
  [switch]$DryRun,
  [switch]$KeepUefiVar,
  [string]$LogPath = 'C:\ps5-work\ps5-bt-sync.log'
)

$ErrorActionPreference = 'Stop'
$PswGuid = '{5efc5ae0-b753-4f7a-a662-e34d15a6d8e5}'
$UefiVarName = 'PswBtPairings'
$StatusKey = 'HKLM:\SOFTWARE\PSWloader\BluetoothSync'

function Write-BtLog([string]$msg) {
  $line = "[{0}] {1}" -f (Get-Date -Format 'yyyy-MM-dd HH:mm:ss'), $msg
  try {
    $dir = Split-Path -Parent $LogPath
    if ($dir -and -not (Test-Path -LiteralPath $dir)) { New-Item -ItemType Directory -Force -Path $dir | Out-Null }
    Add-Content -LiteralPath $LogPath -Value $line -Encoding UTF8 -ErrorAction SilentlyContinue
  } catch { }
  Write-Output $line
}

function Set-BtSyncStatus([string]$status, [string]$source, [string]$adapter, [int]$found, [int]$updated, [int]$skipped) {
  if ($DryRun) { return }
  try {
    New-Item -Path $StatusKey -Force | Out-Null
    New-ItemProperty -Path $StatusKey -Name 'LastSyncUtc' -Value (Get-Date).ToUniversalTime().ToString('o') -PropertyType String -Force | Out-Null
    New-ItemProperty -Path $StatusKey -Name 'Status'      -Value $status  -PropertyType String -Force | Out-Null
    New-ItemProperty -Path $StatusKey -Name 'Source'      -Value $source  -PropertyType String -Force | Out-Null
    New-ItemProperty -Path $StatusKey -Name 'AdapterMac'  -Value $adapter -PropertyType String -Force | Out-Null
    New-ItemProperty -Path $StatusKey -Name 'FoundCount'  -Value $found   -PropertyType DWord  -Force | Out-Null
    New-ItemProperty -Path $StatusKey -Name 'UpdatedCount'-Value $updated -PropertyType DWord  -Force | Out-Null
    New-ItemProperty -Path $StatusKey -Name 'SkippedCount'-Value $skipped -PropertyType DWord  -Force | Out-Null
  } catch { }
}

if (-not ('PswBtNative' -as [type])) {
  Add-Type -TypeDefinition @'
using System;
using System.Runtime.InteropServices;

public static class PswBtNative {
    [StructLayout(LayoutKind.Sequential)]
    public struct LUID { public uint LowPart; public int HighPart; }
    [StructLayout(LayoutKind.Sequential)]
    public struct TOKEN_PRIVILEGES {
        public uint PrivilegeCount;
        public LUID Luid;
        public uint Attributes;
    }
    [StructLayout(LayoutKind.Sequential)]
    public struct BLUETOOTH_FIND_RADIO_PARAMS { public uint dwSize; }
    [StructLayout(LayoutKind.Sequential, CharSet = CharSet.Unicode)]
    public struct BLUETOOTH_RADIO_INFO {
        public uint dwSize;
        public ulong address;
        [MarshalAs(UnmanagedType.ByValTStr, SizeConst = 248)]
        public string szName;
        public uint ulClassofDevice;
        public ushort lmpSubversion;
        public ushort manufacturer;
    }

    [StructLayout(LayoutKind.Sequential)]
    public struct SYSTEMTIME {
        public ushort wYear, wMonth, wDayOfWeek, wDay, wHour, wMinute, wSecond, wMilliseconds;
    }
    [StructLayout(LayoutKind.Sequential, CharSet = CharSet.Unicode)]
    public struct BLUETOOTH_DEVICE_INFO {
        public uint dwSize;
        public ulong Address;
        public uint ulClassofDevice;
        [MarshalAs(UnmanagedType.Bool)] public bool fConnected;
        [MarshalAs(UnmanagedType.Bool)] public bool fRemembered;
        [MarshalAs(UnmanagedType.Bool)] public bool fAuthenticated;
        public SYSTEMTIME stLastSeen;
        public SYSTEMTIME stLastUsed;
        [MarshalAs(UnmanagedType.ByValTStr, SizeConst = 248)]
        public string szName;
    }
    [StructLayout(LayoutKind.Sequential)]
    public struct BLUETOOTH_DEVICE_SEARCH_PARAMS {
        public uint dwSize;
        [MarshalAs(UnmanagedType.Bool)] public bool fReturnAuthenticated;
        [MarshalAs(UnmanagedType.Bool)] public bool fReturnRemembered;
        [MarshalAs(UnmanagedType.Bool)] public bool fReturnUnknown;
        [MarshalAs(UnmanagedType.Bool)] public bool fReturnConnected;
        [MarshalAs(UnmanagedType.Bool)] public bool fIssueInquiry;
        public byte cTimeoutMultiplier;
        public IntPtr hRadio;
    }

    [DllImport("advapi32.dll", SetLastError = true)]
    static extern bool OpenProcessToken(IntPtr hProc, uint access, out IntPtr hTok);
    [DllImport("advapi32.dll", SetLastError = true, CharSet = CharSet.Unicode)]
    static extern bool LookupPrivilegeValue(string sys, string name, out LUID luid);
    [DllImport("advapi32.dll", SetLastError = true)]
    static extern bool AdjustTokenPrivileges(IntPtr hTok, bool disableAll, ref TOKEN_PRIVILEGES tp, uint len, IntPtr prev, IntPtr retLen);
    [DllImport("kernel32.dll", SetLastError = true)]
    static extern IntPtr GetCurrentProcess();
    [DllImport("kernel32.dll", SetLastError = true)]
    static extern bool CloseHandle(IntPtr h);
    [DllImport("kernel32.dll", SetLastError = true, CharSet = CharSet.Unicode)]
    static extern uint GetFirmwareEnvironmentVariableW(string name, string guid, byte[] buf, uint size);
    [DllImport("kernel32.dll", SetLastError = true, CharSet = CharSet.Unicode)]
    static extern bool SetFirmwareEnvironmentVariableW(string name, string guid, byte[] buf, uint size);
    [DllImport("BluetoothAPIs.dll", SetLastError = true)]
    static extern IntPtr BluetoothFindFirstRadio(ref BLUETOOTH_FIND_RADIO_PARAMS p, out IntPtr hRadio);
    [DllImport("BluetoothAPIs.dll", SetLastError = true)]
    static extern uint BluetoothGetRadioInfo(IntPtr hRadio, ref BLUETOOTH_RADIO_INFO info);
    [DllImport("BluetoothAPIs.dll", SetLastError = true)]
    static extern bool BluetoothFindRadioClose(IntPtr hFind);
    [DllImport("BluetoothAPIs.dll", SetLastError = true)]
    static extern bool BluetoothEnableIncomingConnections(IntPtr hRadio, bool fEnabled);
    [DllImport("BluetoothAPIs.dll", SetLastError = true)]
    static extern uint BluetoothSetServiceState(IntPtr hRadio, ref BLUETOOTH_DEVICE_INFO pbtdi, ref Guid pGuidService, uint dwServiceFlags);
    [DllImport("BluetoothAPIs.dll", SetLastError = true)]
    static extern IntPtr BluetoothFindFirstDevice(ref BLUETOOTH_DEVICE_SEARCH_PARAMS pbtsp, ref BLUETOOTH_DEVICE_INFO pbtdi);
    [DllImport("BluetoothAPIs.dll", SetLastError = true)]
    static extern bool BluetoothFindNextDevice(IntPtr hFind, ref BLUETOOTH_DEVICE_INFO pbtdi);
    [DllImport("BluetoothAPIs.dll", SetLastError = true)]
    static extern bool BluetoothFindDeviceClose(IntPtr hFind);

    public static bool EnableSystemEnvPrivilege() {
        IntPtr tok;
        if (!OpenProcessToken(GetCurrentProcess(), 0x0028u, out tok)) return false;
        try {
            LUID luid;
            if (!LookupPrivilegeValue(null, "SeSystemEnvironmentPrivilege", out luid)) return false;
            var tp = new TOKEN_PRIVILEGES { PrivilegeCount = 1, Luid = luid, Attributes = 2u };
            return AdjustTokenPrivileges(tok, false, ref tp, 0, IntPtr.Zero, IntPtr.Zero) && Marshal.GetLastWin32Error() == 0;
        } finally { CloseHandle(tok); }
    }

    public static byte[] ReadUefiVariable(string name, string guid) {
        EnableSystemEnvPrivilege();
        var buf = new byte[4096];
        uint n = GetFirmwareEnvironmentVariableW(name, guid, buf, (uint)buf.Length);
        if (n == 0) return null;
        var ret = new byte[n];
        Buffer.BlockCopy(buf, 0, ret, 0, (int)n);
        Array.Clear(buf, 0, buf.Length);
        return ret;
    }

    public static bool ClearUefiVariable(string name, string guid) {
        EnableSystemEnvPrivilege();
        return SetFirmwareEnvironmentVariableW(name, guid, new byte[0], 0);
    }

    public static string GetFirstRadioMac() {
        var p = new BLUETOOTH_FIND_RADIO_PARAMS { dwSize = (uint)Marshal.SizeOf<BLUETOOTH_FIND_RADIO_PARAMS>() };
        IntPtr hRadio;
        IntPtr hFind = BluetoothFindFirstRadio(ref p, out hRadio);
        if (hFind == IntPtr.Zero) return "";
        try {
            var info = new BLUETOOTH_RADIO_INFO { dwSize = (uint)Marshal.SizeOf<BLUETOOTH_RADIO_INFO>() };
            if (BluetoothGetRadioInfo(hRadio, ref info) != 0) return "";
            ulong a = info.address;
            return string.Format("{0:x2}{1:x2}{2:x2}{3:x2}{4:x2}{5:x2}",
                (a >> 40) & 0xff, (a >> 32) & 0xff, (a >> 24) & 0xff,
                (a >> 16) & 0xff, (a >> 8) & 0xff, a & 0xff);
        } finally {
            if (hRadio != IntPtr.Zero) {
                try { BluetoothEnableIncomingConnections(hRadio, true); } catch { }
                CloseHandle(hRadio);
            }
            BluetoothFindRadioClose(hFind);
        }
    }

    public static bool EnableIncomingConnections() {
        var p = new BLUETOOTH_FIND_RADIO_PARAMS { dwSize = (uint)Marshal.SizeOf<BLUETOOTH_FIND_RADIO_PARAMS>() };
        IntPtr hRadio;
        IntPtr hFind = BluetoothFindFirstRadio(ref p, out hRadio);
        if (hFind == IntPtr.Zero) return false;
        try {
            if (hRadio == IntPtr.Zero) return false;
            return BluetoothEnableIncomingConnections(hRadio, true);
        } finally {
            if (hRadio != IntPtr.Zero) CloseHandle(hRadio);
            BluetoothFindRadioClose(hFind);
        }
    }

    public static uint EnableHidService(string peerMacHex) {
        if (string.IsNullOrEmpty(peerMacHex) || peerMacHex.Length != 12) return 87u;
        ulong addr = Convert.ToUInt64(peerMacHex, 16);
        var p = new BLUETOOTH_FIND_RADIO_PARAMS { dwSize = (uint)Marshal.SizeOf<BLUETOOTH_FIND_RADIO_PARAMS>() };
        IntPtr hRadio;
        IntPtr hFind = BluetoothFindFirstRadio(ref p, out hRadio);
        if (hFind == IntPtr.Zero) return 1167u;
        try {
            if (hRadio == IntPtr.Zero) return 1167u;
            var di = new BLUETOOTH_DEVICE_INFO {
                dwSize = (uint)Marshal.SizeOf<BLUETOOTH_DEVICE_INFO>(),
                Address = addr,
                fRemembered = true,
                fAuthenticated = true
            };
            Guid hidGuid = new Guid("00001124-0000-1000-8000-00805f9b34fb");
            return BluetoothSetServiceState(hRadio, ref di, ref hidGuid, 1u);
        } finally {
            if (hRadio != IntPtr.Zero) CloseHandle(hRadio);
            BluetoothFindRadioClose(hFind);
        }
    }

    public static bool IsPeerAuthenticated(string peerMacHex) {
        if (string.IsNullOrEmpty(peerMacHex) || peerMacHex.Length != 12) return false;
        ulong target = Convert.ToUInt64(peerMacHex, 16);
        var sp = new BLUETOOTH_DEVICE_SEARCH_PARAMS {
            dwSize = (uint)Marshal.SizeOf<BLUETOOTH_DEVICE_SEARCH_PARAMS>(),
            fReturnAuthenticated = true,
            fReturnRemembered = true,
            fReturnUnknown = false,
            fReturnConnected = true,
            fIssueInquiry = false
        };
        var di = new BLUETOOTH_DEVICE_INFO { dwSize = (uint)Marshal.SizeOf<BLUETOOTH_DEVICE_INFO>() };
        IntPtr hFind = BluetoothFindFirstDevice(ref sp, ref di);
        if (hFind == IntPtr.Zero) return false;
        try {
            do {
                if (di.Address == target) return di.fAuthenticated;
            } while (BluetoothFindNextDevice(hFind, ref di));
        } finally {
            BluetoothFindDeviceClose(hFind);
        }
        return false;
    }

    public static uint Crc32(byte[] data, int offset, int count) {
        uint crc = 0xFFFFFFFFu;
        for (int i = 0; i < count; i++) {
            crc ^= data[offset + i];
            for (int b = 0; b < 8; b++)
                crc = (crc >> 1) ^ ((crc & 1u) != 0 ? 0xEDB88320u : 0u);
        }
        return ~crc;
    }
}
'@
}

function Test-ValidMac([string]$mac) {
  return ($mac -match '^[0-9a-f]{12}$') -and ($mac -ne '000000000000') -and ($mac -ne 'ffffffffffff')
}

function Test-ValidKey([byte[]]$key) {
  if (-not $key -or $key.Length -ne 16) { return $false }
  $orAll = 0; $nonFf = 0
  foreach ($b in $key) { $orAll = $orAll -bor $b; $nonFf = $nonFf -bor ($b -bxor 0xFF) }
  return ($orAll -ne 0) -and ($nonFf -ne 0)
}

function ConvertFrom-HexString([string]$hex) {
  $n = $hex.Length / 2
  $out = New-Object byte[] $n
  for ($i = 0; $i -lt $n; $i++) {
    $out[$i] = [Convert]::ToByte($hex.Substring($i * 2, 2), 16)
  }
  return $out
}

function Test-IsHidClass([uint32]$cod) {
  return ((($cod -shr 8) -band 0x1F) -eq 5)
}

function Test-IsDualSenseName([string]$name, [uint32]$cod) {
  if (-not $name) { return $null }
  if ($name -imatch 'DualSense\s+Edge') { return 'DualSenseEdge' }
  if ($name -imatch 'DualSense') { return 'DualSense' }
  return $null
}

function Get-DualSenseSdpBlobs([uint16]$pidVal) {
  # Exact DualSense BR/EDR SDP records captured from a real Sony DualSense Wireless Controller (054C:0CE6).
  $hidHex =
    '36024a0900000a000100010900013503191124090004350d3506190100090011' +
    '3503190011090006350909656e09006a09010009000935083506191124090100' +
    '09000d350f350d35061901000900133503190011090100251d4475616c53656e' +
    '736520576972656c65737320436f6e74726f6c6c6572090101250f47616d6520' +
    '436f6e74726f6c6c6572090102251e536f6e7920496e74657261637469766520' +
    '456e7465727461696e6d656e7409020009010009020109011109020208080902' +
    '03080009020428010902052801090206360148360145082226014005010905a1' +
    '0185010930093109320935150026ff007508950481020939150025073500463b' +
    '016514750495018142650005091901290e150025017501950e81027506950181' +
    '01050109330934150026ff007508950281020600ff150026ff007508954d8531' +
    '09319102093b810285320932958d91028533093395cd910285340934960d0191' +
    '0285350935964d01910285360936968d0191028537093796cd01910285380938' +
    '960d0291028539093996220291020680ff850509339528b10285080934952fb1' +
    '02850909249513b102850b09419529b10285200926953fb10285220940953fb1' +
    '0285800928953fb10285810929953fb1028582092a9509b1028583092b953fb1' +
    '0285f10931953fb10285f20932950fb10285f00930953fb10285f4092c953fb1' +
    '0285f5092d9507b10285f6092e962202b10285f7092f9507b102c00902073508' +
    '35060904090901000902082800090209280109020a280109020b09010009020c' +
    '091f4009020d280009020e2800'
  $pnpCachedHex =
    '35520900000a000100020900013503191200090004350d350619010009000135' +
    '031900010900093508350619120009010309020009010309020109054c090202' +
    '090ce60902030901000902042801090205090002'
  $pnpDynHex =
    '3600520900000a000100020900013503191200090004350d3506190100090001' +
    '35031900010900093508350619120009010309020009010309020109054c0902' +
    '02090ce60902030901000902042801090205090002'

  $hid = ConvertFrom-HexString $hidHex
  $pnpCached = ConvertFrom-HexString $pnpCachedHex
  $pnpDyn = ConvertFrom-HexString $pnpDynHex

  # Patch attribute 0x0202 (ProductID) when provisioning DualSense Edge (0x0DF2) vs DualSense (0x0CE6)
  $pidHi = [byte](($pidVal -shr 8) -band 0xFF)
  $pidLo = [byte]($pidVal -band 0xFF)
  $pnpCached[65] = $pidHi; $pnpCached[66] = $pidLo
  $pnpDyn[66] = $pidHi;    $pnpDyn[67] = $pidLo

  return [pscustomobject]@{
    Hid = $hid
    PnpCached = $pnpCached
    PnpDynamic = $pnpDyn
  }
}

function Set-HidBthVirtuallyCabled {
  param(
    [Parameter(Mandatory)][string]$AdapterMac,
    [Parameter(Mandatory)][string]$PeerMac,
    [switch]$DryRun
  )
  $aMac = $AdapterMac.ToLowerInvariant()
  $pMac = $PeerMac.ToLowerInvariant()
  if (-not (Test-ValidMac $aMac) -or -not (Test-ValidMac $pMac)) { return $false }

  # 1. Exact fallback key read by hidbth.sys (0x1400075d0):
  #    \Registry\Machine\System\CurrentControlSet\Services\HIDBTH\Parameters\Devices\%04x%08x
  #    = 24-char lowercase hex concatenation of local adapter MAC + remote peer MAC.
  $hidBthDevKey = "HKLM:\SYSTEM\CurrentControlSet\Services\HIDBTH\Parameters\Devices\$aMac$pMac"
  if ($DryRun) {
    Write-BtLog ("bt-sync [dry-run]: would set VirtuallyCabled=1 ConnectionAuthenticated=1 at {0}" -f $hidBthDevKey)
  } else {
    try {
      New-Item -Path $hidBthDevKey -Force | Out-Null
      New-ItemProperty -LiteralPath $hidBthDevKey -Name 'ConnectionAuthenticated' -Value 1 -PropertyType DWord -Force | Out-Null
      New-ItemProperty -LiteralPath $hidBthDevKey -Name 'VirtuallyCabled' -Value 1 -PropertyType DWord -Force | Out-Null
    } catch {
      Write-BtLog ("bt-sync: warn failed to write HIDBTH key for {0}: {1}" -f $pMac, $_.Exception.Message)
    }
  }

  # 2. Primary key read by hidbth.sys (0x140007734): Enum\BTHENUM\{00001124-*}\<inst>\Device Parameters
  $bthEnumRoot = 'HKLM:\SYSTEM\CurrentControlSet\Enum\BTHENUM'
  $restartedAny = $false
  if (Test-Path -LiteralPath $bthEnumRoot) {
    foreach ($lvl1 in @(Get-ChildItem -LiteralPath $bthEnumRoot -ErrorAction SilentlyContinue | Where-Object { $_.PSChildName -like '{00001124-*' })) {
      foreach ($inst in @(Get-ChildItem -LiteralPath $lvl1.PSPath -ErrorAction SilentlyContinue | Where-Object { $_.PSChildName -imatch $pMac })) {
        $dp = Join-Path $inst.PSPath 'Device Parameters'
        $instanceId = "BTHENUM\$($lvl1.PSChildName)\$($inst.PSChildName)"
        $vc = $null; $ca = $null
        if (Test-Path -LiteralPath $dp) {
          $props = Get-ItemProperty -LiteralPath $dp -ErrorAction SilentlyContinue
          if ($props) {
            $vc = $props.VirtuallyCabled
            $ca = $props.ConnectionAuthenticated
          }
        }
        if ($vc -ne 1 -or $ca -ne 1) {
          if ($DryRun) {
            Write-BtLog ("bt-sync [dry-run]: would set VirtuallyCabled=1 ConnectionAuthenticated=1 and restart {0}" -f $instanceId)
          } else {
            try {
              if (-not (Test-Path -LiteralPath $dp)) { New-Item -Path $dp -Force | Out-Null }
              New-ItemProperty -LiteralPath $dp -Name 'ConnectionAuthenticated' -Value 1 -PropertyType DWord -Force | Out-Null
              New-ItemProperty -LiteralPath $dp -Name 'VirtuallyCabled' -Value 1 -PropertyType DWord -Force | Out-Null
              # Restart ONLY this single HID child devnode (never bthserv!).
              $pnOut = & pnputil.exe /restart-device "$instanceId" 2>&1
              $pnExit = $LASTEXITCODE
              $pnMsg = (($pnOut | Out-String) -replace '\s+', ' ').Trim()
              Write-BtLog ("bt-sync: applied VirtuallyCabled=1 and restarted {0} (rc={1}: {2})" -f $instanceId, $pnExit, $pnMsg)
              $restartedAny = $true
            } catch {
              Write-BtLog ("bt-sync: warn failed to update/restart {0}: {1}" -f $instanceId, $_.Exception.Message)
            }
          }
        }
      }
    }
  }
  return $restartedAny
}

function Repair-AllHidBthVirtuallyCabled {
  param(
    [Parameter(Mandatory)][string]$AdapterMac,
    [switch]$DryRun
  )
  $bthEnumRoot = 'HKLM:\SYSTEM\CurrentControlSet\Enum\BTHENUM'
  $devsRoot = 'HKLM:\SYSTEM\CurrentControlSet\Services\BTHPORT\Parameters\Devices'
  if (-not (Test-Path -LiteralPath $bthEnumRoot)) { return }
  $checked = @{}
  foreach ($lvl1 in @(Get-ChildItem -LiteralPath $bthEnumRoot -ErrorAction SilentlyContinue | Where-Object { $_.PSChildName -like '{00001124-*' })) {
    foreach ($inst in @(Get-ChildItem -LiteralPath $lvl1.PSPath -ErrorAction SilentlyContinue)) {
      if ($inst.PSChildName -notmatch '&([0-9A-Fa-f]{12})_') { continue }
      $peer = $Matches[1].ToLowerInvariant()
      if ($checked.ContainsKey($peer)) { continue }
      $checked[$peer] = $true

      $isTarget = ($lvl1.PSChildName -imatch 'VID&0002054c')
      if (-not $isTarget) {
        $devPath = Join-Path $devsRoot $peer
        if (Test-Path -LiteralPath $devPath) {
          try {
            $props = Get-ItemProperty -LiteralPath $devPath -ErrorAction SilentlyContinue
            if ($props -and $null -ne $props.COD -and (Test-IsHidClass ([uint32]$props.COD))) {
              $isTarget = $true
            }
          } catch { }
        }
      }
      if ($isTarget) {
        [void](Set-HidBthVirtuallyCabled -AdapterMac $AdapterMac -PeerMac $peer -DryRun:$DryRun)
      }
    }
  }

  # Clean stale duplicate BTHENUM\{00001124-*} devnodes in Error state when an OK devnode exists for the same peer.
  if (-not $DryRun) {
    try {
      $hidDevs = @(Get-PnpDevice -ErrorAction SilentlyContinue | Where-Object { $_.InstanceId -like 'BTHENUM\{00001124-*' })
      $byPeer = @{}
      foreach ($hd in $hidDevs) {
        if ($hd.InstanceId -match '&([0-9A-Fa-f]{12})_') {
          $pm = $Matches[1].ToLowerInvariant()
          if (-not $byPeer.ContainsKey($pm)) { $byPeer[$pm] = @() }
          $byPeer[$pm] += $hd
        }
      }
      foreach ($pm in $byPeer.Keys) {
        $list = @($byPeer[$pm])
        $hasOk = (@($list | Where-Object { $_.Status -eq 'OK' }).Count -gt 0)
        if ($hasOk) {
          foreach ($errDev in @($list | Where-Object { $_.Status -eq 'Error' })) {
            $pnOut = & pnputil.exe /remove-device "$($errDev.InstanceId)" 2>&1
            $pnExit = $LASTEXITCODE
            $pnMsg = (($pnOut | Out-String) -replace '\s+', ' ').Trim()
            Write-BtLog ("bt-sync: removed stale duplicate BT HID {0} (rc={1}: {2})" -f $errDev.InstanceId, $pnExit, $pnMsg)
          }
        }
      }
    } catch {
      Write-BtLog ("bt-sync: warn duplicate BT HID cleanup failed: {0}" -f $_.Exception.Message)
    }
  }
}

function Restart-BthMiniRadio {
  param([switch]$DryRun)
  if ($DryRun) {
    Write-BtLog 'bt-sync [dry-run]: would restart PS5BT\BTHX\0 (BthMini) to reload link keys into bthport.sys'
    return $false
  }
  $restarted = $false
  try {
    $targets = @(Get-PnpDevice -ErrorAction SilentlyContinue | Where-Object {
      $_.InstanceId -like 'PS5BT\BTHX\*' -or ($_.Class -eq 'Bluetooth' -and $_.Service -eq 'BthMini')
    })
    foreach ($t in $targets) {
      $pnOut = & pnputil.exe /restart-device "$($t.InstanceId)" 2>&1
      $pnExit = $LASTEXITCODE
      $pnMsg = (($pnOut | Out-String) -replace '\s+', ' ').Trim()
      if ($pnExit -eq 3010) {
        Write-BtLog ("bt-sync: BthMini reload requires reboot (rc=3010); ps5btx.sys will apply synced keys before bthport.sys on next boot")
        return $false
      }
      Write-BtLog ("bt-sync: restarted {0} to reload bthport.sys keys (rc={1}: {2})" -f $t.InstanceId, $pnExit, $pnMsg)
      if ($pnExit -eq 0) { $restarted = $true }
    }
  } catch {
    Write-BtLog ("bt-sync: warn failed restarting BthMini radio: {0}" -f $_.Exception.Message)
  }
  if ($restarted) {
    $ready = $false
    for ($i = 0; $i -lt 16; $i++) {
      Start-Sleep -Milliseconds 500
      $m = ''
      try { $m = [PswBtNative]::GetFirstRadioMac() } catch { $m = '' }
      if (Test-ValidMac $m) {
        $ready = $true
        break
      }
    }
    try { [void][PswBtNative]::EnableIncomingConnections() } catch { }
    Write-BtLog ("bt-sync: BthMini reload complete (radioReady={0})" -f $ready)
  }
  return $restarted
}

function Provision-ZeroTouchDualSense {
  param(
    [Parameter(Mandatory)][string]$AdapterMac,
    [Parameter(Mandatory)]$Device,
    [Parameter(Mandatory)][string]$DsKind,
    [switch]$DryRun
  )
  $peer = $Device.Peer.ToLowerInvariant()
  $pidVal = if ($DsKind -eq 'DualSenseEdge') { [uint16]0x0DF2 } else { [uint16]0x0CE6 }
  $keysPath = "HKLM:\SYSTEM\CurrentControlSet\Services\BTHPORT\Parameters\Keys\$AdapterMac"
  $devPath  = "HKLM:\SYSTEM\CurrentControlSet\Services\BTHPORT\Parameters\Devices\$peer"

  if ($DryRun) {
    Write-BtLog ("bt-sync [dry-run]: would zero-touch provision {0} (054C:{1:X4}) peer={2} name='{3}' class=0x{4:x6}" -f $DsKind, $pidVal, $peer, $Device.Name, $Device.Class)
    [void](Set-HidBthVirtuallyCabled -AdapterMac $AdapterMac -PeerMac $peer -DryRun)
    return
  }

  # 1. Pre-seed HIDBTH VirtuallyCabled=1 FIRST so HidBth starts in LISTENING state (ControlChannel.State=3)
  #    on the very first enumeration and never fires the 26s Event 4 auto-unpair timer.
  [void](Set-HidBthVirtuallyCabled -AdapterMac $AdapterMac -PeerMac $peer)

  # 2. Write GameOS BR/EDR link key directly into BTHPORT\Parameters\Keys (identical byte order).
  if (-not (Test-Path -LiteralPath $keysPath)) { New-Item -Path $keysPath -Force | Out-Null }
  $existing = (Get-ItemProperty -LiteralPath $keysPath -Name $peer -ErrorAction SilentlyContinue).$peer
  if ($existing -is [byte[]] -and $existing.Length -eq 16) {
    New-ItemProperty -LiteralPath $keysPath -Name ("BeforePswSync_$peer") -Value $existing -PropertyType Binary -Force | Out-Null
  }
  New-ItemProperty -LiteralPath $keysPath -Name $peer -Value $Device.Key -PropertyType Binary -Force | Out-Null

  # 3. Seed BTHPORT\Parameters\Devices\<peer> metadata & exact SDP records.
  New-Item -Path $devPath -Force | Out-Null
  $nameBytes = New-Object byte[] ([Text.Encoding]::UTF8.GetByteCount($Device.Name) + 1)
  [void][Text.Encoding]::UTF8.GetBytes($Device.Name, 0, $Device.Name.Length, $nameBytes, 0)
  $friendlyZero = New-Object byte[] 1

  New-ItemProperty -LiteralPath $devPath -Name 'Name' -Value $nameBytes -PropertyType Binary -Force | Out-Null
  New-ItemProperty -LiteralPath $devPath -Name 'FriendlyName' -Value $friendlyZero -PropertyType Binary -Force | Out-Null
  New-ItemProperty -LiteralPath $devPath -Name 'COD' -Value ([uint32]$Device.Class) -PropertyType DWord -Force | Out-Null
  New-ItemProperty -LiteralPath $devPath -Name 'VID' -Value 0x054C -PropertyType DWord -Force | Out-Null
  New-ItemProperty -LiteralPath $devPath -Name 'PID' -Value ([int]$pidVal) -PropertyType DWord -Force | Out-Null
  New-ItemProperty -LiteralPath $devPath -Name 'VIDType' -Value 2 -PropertyType DWord -Force | Out-Null
  New-ItemProperty -LiteralPath $devPath -Name 'Version' -Value 0 -PropertyType DWord -Force | Out-Null
  New-ItemProperty -LiteralPath $devPath -Name 'ManufacturerId' -Value 70 -PropertyType DWord -Force | Out-Null
  New-ItemProperty -LiteralPath $devPath -Name 'LmpVersion' -Value 10 -PropertyType DWord -Force | Out-Null
  New-ItemProperty -LiteralPath $devPath -Name 'LmpSubversion' -Value 0 -PropertyType DWord -Force | Out-Null
  New-ItemProperty -LiteralPath $devPath -Name 'LocalEvaldIoCap' -Value 1 -PropertyType DWord -Force | Out-Null
  New-ItemProperty -LiteralPath $devPath -Name 'DibServiceVersion' -Value 131072 -PropertyType DWord -Force | Out-Null
  New-ItemProperty -LiteralPath $devPath -Name 'HostSupportedFeaturesMap' -Value ([int64]1) -PropertyType QWord -Force | Out-Null

  $sdp = Get-DualSenseSdpBlobs -pidVal $pidVal
  $csPath = Join-Path $devPath 'CachedServices'
  $dsPath = Join-Path $devPath 'DynamicCachedServices'
  New-Item -Path $csPath -Force | Out-Null
  New-ItemProperty -LiteralPath $csPath -Name '00010001' -Value $sdp.Hid -PropertyType Binary -Force | Out-Null
  New-ItemProperty -LiteralPath $csPath -Name '00010002' -Value $sdp.PnpCached -PropertyType Binary -Force | Out-Null
  New-Item -Path $dsPath -Force | Out-Null
  New-ItemProperty -LiteralPath $dsPath -Name '00010001' -Value $sdp.Hid -PropertyType Binary -Force | Out-Null
  New-ItemProperty -LiteralPath $dsPath -Name '00010002' -Value $sdp.PnpDynamic -PropertyType Binary -Force | Out-Null

  # 4. Seed ServicesFor<adapterMac> + HID (0x1124) & PnP (0x1200) service entries.
  $sfPath = Join-Path $devPath ("ServicesFor$AdapterMac")
  New-Item -Path $sfPath -Force | Out-Null
  New-ItemProperty -LiteralPath $sfPath -Name 'SSP Paired' -Value 1 -PropertyType DWord -Force | Out-Null
  New-ItemProperty -LiteralPath $sfPath -Name 'SSP MITM Protected' -Value 0 -PropertyType DWord -Force | Out-Null
  New-ItemProperty -LiteralPath $sfPath -Name 'SSP Supported' -Value 1 -PropertyType DWord -Force | Out-Null
  New-ItemProperty -LiteralPath $sfPath -Name 'AuthenticationRequirements' -Value 0 -PropertyType DWord -Force | Out-Null
  New-ItemProperty -LiteralPath $sfPath -Name 'RemoteAuthenticationRequirements' -Value 4 -PropertyType DWord -Force | Out-Null
  New-ItemProperty -LiteralPath $sfPath -Name 'IoCapability' -Value 3 -PropertyType DWord -Force | Out-Null
  New-ItemProperty -LiteralPath $sfPath -Name 'BasebandSupport' -Value 16384 -PropertyType DWord -Force | Out-Null
  New-ItemProperty -LiteralPath $sfPath -Name 'BRFlags' -Value 0 -PropertyType DWord -Force | Out-Null
  New-ItemProperty -LiteralPath $sfPath -Name 'BRExtendedDeviceInfoFlags' -Value 0 -PropertyType DWord -Force | Out-Null

  $hidName256 = New-Object byte[] 256
  $rawName = [Text.Encoding]::UTF8.GetBytes($Device.Name)
  $copyLen = [Math]::Min($rawName.Length, 255)
  [Buffer]::BlockCopy($rawName, 0, $hidName256, 0, $copyLen)
  $zero256 = New-Object byte[] 256

  $hidSvcPath = Join-Path $sfPath '{00001124-0000-1000-8000-00805f9b34fb}'
  $hidInstPath = Join-Path $hidSvcPath 'C00000000'
  New-Item -Path $hidInstPath -Force | Out-Null
  New-ItemProperty -LiteralPath $hidSvcPath -Name 'Instance' -Value 1 -PropertyType DWord -Force | Out-Null
  New-ItemProperty -LiteralPath $hidInstPath -Name 'PriLangServiceName' -Value $hidName256 -PropertyType Binary -Force | Out-Null
  New-ItemProperty -LiteralPath $hidInstPath -Name 'DeviceString' -Value '' -PropertyType String -Force | Out-Null
  New-ItemProperty -LiteralPath $hidInstPath -Name 'CounterInstanceId' -Value 0 -PropertyType DWord -Force | Out-Null
  New-ItemProperty -LiteralPath $hidInstPath -Name 'Enabled' -Value 1 -PropertyType DWord -Force | Out-Null

  $pnpSvcPath = Join-Path $sfPath '{00001200-0000-1000-8000-00805f9b34fb}'
  $pnpInstPath = Join-Path $pnpSvcPath 'C00000000'
  New-Item -Path $pnpInstPath -Force | Out-Null
  New-ItemProperty -LiteralPath $pnpSvcPath -Name 'Instance' -Value 1 -PropertyType DWord -Force | Out-Null
  New-ItemProperty -LiteralPath $pnpInstPath -Name 'PriLangServiceName' -Value $zero256 -PropertyType Binary -Force | Out-Null
  New-ItemProperty -LiteralPath $pnpInstPath -Name 'DeviceString' -Value '' -PropertyType String -Force | Out-Null
  New-ItemProperty -LiteralPath $pnpInstPath -Name 'CounterInstanceId' -Value 0 -PropertyType DWord -Force | Out-Null
  New-ItemProperty -LiteralPath $pnpInstPath -Name 'Enabled' -Value 1 -PropertyType DWord -Force | Out-Null

  Write-BtLog ("bt-sync: zero-touch provisioned {0} (054C:{1:X4}) peer={2} name='{3}' class=0x{4:x6}" -f $DsKind, $pidVal, $peer, $Device.Name, $Device.Class)
}

function Test-BtDeviceWindowsPaired {
  param(
    [Parameter(Mandatory)][string]$MacHex,
    [string]$DevicesRoot = 'HKLM:\SYSTEM\CurrentControlSet\Services\BTHPORT\Parameters\Devices',
    [string]$BthEnumRoot = 'HKLM:\SYSTEM\CurrentControlSet\Enum\BTHENUM'
  )
  $devPath = Join-Path $DevicesRoot $MacHex
  if (Test-Path -LiteralPath $devPath) {
    # Windows 10/11 stores paired services under 'Services' or 'ServicesFor<adapterMac>' (with child GUID keys).
    # Do NOT treat 'DynamicCachedServices', 'FingerprintString', or 'VID'/'PID' as paired — Windows leaves those
    # behind after failed pairing / HidBth auto-removal, and pre-seeding a link key onto an unpaired cache entry
    # causes Authentication Failure (0x05) and breaks fresh Windows pairing.
    foreach ($sub in @(Get-ChildItem -LiteralPath $devPath -ErrorAction SilentlyContinue)) {
      $sn = $sub.PSChildName
      if ($sn -like 'Services*') {
        $svcKids = @(Get-ChildItem -LiteralPath $sub.PSPath -ErrorAction SilentlyContinue)
        if ($svcKids.Count -gt 0) { return $true }
      }
    }
    try {
      $props = Get-ItemProperty -LiteralPath $devPath -ErrorAction SilentlyContinue
      if ($props -and $null -ne $props.CachedServices -and @($props.CachedServices).Count -gt 0) {
        return $true
      }
    } catch { }
  }
  if (Test-Path -LiteralPath $BthEnumRoot) {
    foreach ($lvl1 in @(Get-ChildItem -LiteralPath $BthEnumRoot -ErrorAction SilentlyContinue)) {
      if ($lvl1.PSChildName -imatch $MacHex) { return $true }
      foreach ($lvl2 in @(Get-ChildItem -LiteralPath $lvl1.PSPath -ErrorAction SilentlyContinue)) {
        if ($lvl2.PSChildName -imatch $MacHex) { return $true }
      }
    }
  }
  return $false
}

function Parse-HandoffBlob([byte[]]$blob) {
  if (-not $blob -or $blob.Length -lt 24) { throw 'handoff blob too small' }
  $magic = [BitConverter]::ToUInt64($blob, 0)
  if ($magic -ne ([uint64]'0x0031305442575350')) { throw 'invalid handoff magic' }
  $ver = [BitConverter]::ToUInt32($blob, 8)
  $cnt = [BitConverter]::ToUInt32($blob, 12)
  $skp = [BitConverter]::ToUInt32($blob, 16)
  $crc = [BitConverter]::ToUInt32($blob, 20)
  if ($ver -ne 1 -or $cnt -gt 32 -or $skp -gt 32 -or ($cnt + $skp) -gt 32) { throw 'invalid handoff header' }
  $need = 24 + ([int]$cnt * 92)
  if ($blob.Length -lt $need) { throw 'truncated handoff blob' }
  # CRC covers version(4) + count(4) + skipped(4) + entries[0..cnt-1]
  $crcBuf = New-Object byte[] (12 + [int]$cnt * 92)
  [Buffer]::BlockCopy($blob, 8, $crcBuf, 0, 12)
  if ($cnt -gt 0) { [Buffer]::BlockCopy($blob, 24, $crcBuf, 12, [int]$cnt * 92) }
  $calc = [PswBtNative]::Crc32($crcBuf, 0, $crcBuf.Length)
  [Array]::Clear($crcBuf, 0, $crcBuf.Length)
  if ($calc -ne $crc) { throw 'handoff CRC32 mismatch' }

  $devs = @()
  for ($i = 0; $i -lt $cnt; $i++) {
    $off = 24 + ($i * 92)
    $peer = ('{0:x2}{1:x2}{2:x2}{3:x2}{4:x2}{5:x2}' -f $blob[$off], $blob[$off+1], $blob[$off+2], $blob[$off+3], $blob[$off+4], $blob[$off+5])
    $ktype = $blob[$off + 6]
    $nlen  = $blob[$off + 7]
    $cod   = [BitConverter]::ToUInt32($blob, $off + 8)
    $key   = New-Object byte[] 16
    [Buffer]::BlockCopy($blob, $off + 12, $key, 0, 16)
    if ($nlen -gt 63) { $nlen = 63 }
    $name  = [Text.Encoding]::UTF8.GetString($blob, $off + 28, $nlen).Trim([char]0)
    $devs += [pscustomobject]@{ Peer = $peer; KeyType = $ktype; Class = $cod; Key = $key; Name = $name }
  }
  return [pscustomobject]@{ Adapter = $null; Devices = $devs; Skipped = [int]$skp }
}

function Parse-JsonExport([string]$path) {
  $fi = Get-Item -LiteralPath $path -ErrorAction Stop
  if ($fi.Length -gt 32768) { throw 'JSON pairing export too large' }
  $obj = Get-Content -LiteralPath $path -Raw -Encoding UTF8 | ConvertFrom-Json
  if ([int]$obj.version -ne 2) { throw 'unsupported JSON export version' }
  $skp = [int]$obj.skipped
  $rawDevs = @($obj.devices)
  if ($skp -lt 0 -or $skp -gt 32 -or ($rawDevs.Count + $skp) -gt 32) { throw 'invalid JSON counts' }
  $adapter = $null
  if ($obj.adapter) {
    $a = ($obj.adapter -replace ':', '').ToLowerInvariant()
    if (-not (Test-ValidMac $a)) { throw 'invalid adapter MAC in JSON' }
    $adapter = $a
  }
  $devs = @()
  foreach ($d in $rawDevs) {
    $peer = ($d.peer -replace ':', '').ToLowerInvariant()
    $hex  = [string]$d.key
    if ($hex -notmatch '^[0-9A-Fa-f]{32}$') { throw 'invalid key format in JSON' }
    $key = New-Object byte[] 16
    for ($b = 0; $b -lt 16; $b++) { $key[$b] = [Convert]::ToByte($hex.Substring($b * 2, 2), 16) }
    $devs += [pscustomobject]@{
      Peer = $peer; KeyType = [int]$d.type; Class = [uint32]$d.class; Key = $key; Name = [string]$d.name
    }
  }
  return [pscustomobject]@{ Adapter = $adapter; Devices = $devs; Skipped = $skp }
}

function Get-LocalAdapterMac {
  if ($AdapterMacOverride) {
    $ov = ($AdapterMacOverride -replace ':', '').ToLowerInvariant()
    if (Test-ValidMac $ov) { return $ov }
    throw 'invalid AdapterMacOverride'
  }
  for ($attempt = 0; $attempt -lt 10; $attempt++) {
    $mac = [PswBtNative]::GetFirstRadioMac()
    if (Test-ValidMac $mac) { return $mac }
    # Fallback: single adapter key already present under BTHPORT\Parameters\Keys
    $keysRoot = 'HKLM:\SYSTEM\CurrentControlSet\Services\BTHPORT\Parameters\Keys'
    if (Test-Path -LiteralPath $keysRoot) {
      $subs = @(Get-ChildItem -LiteralPath $keysRoot -ErrorAction SilentlyContinue | Where-Object { Test-ValidMac $_.PSChildName.ToLowerInvariant() })
      if ($subs.Count -eq 1) { return $subs[0].PSChildName.ToLowerInvariant() }
    }
    if ($attempt -lt 9) { Start-Sleep -Seconds 1 }
  }
  return ''
}

$source = ''
$bundle = $null
$usedJson = $false
$usedUefi = $false

try {
  if (-not $DryRun -and -not $TestBlobPath -and [Security.Principal.WindowsIdentity]::GetCurrent().User.Value -ne 'S-1-5-18') {
    if (Get-ScheduledTask -TaskName 'PSW-BluetoothSync' -ErrorAction SilentlyContinue) {
      Write-BtLog 'bt-sync: invoked outside SYSTEM token; delegating to PSW-BluetoothSync SYSTEM task'
      Start-ScheduledTask -TaskName 'PSW-BluetoothSync' -ErrorAction SilentlyContinue
      exit 0
    }
  }
  if (-not $DryRun) {
    # Ensure Bluetooth Support Service starts automatically at Windows boot so pressing the
    # DualSense PS button reconnects immediately without opening Windows Settings first.
    try {
      $bthSvc = Get-Service -Name 'bthserv' -ErrorAction SilentlyContinue
      if ($bthSvc) {
        if ($bthSvc.StartType -ne 'Automatic') {
          Set-Service -Name 'bthserv' -StartupType Automatic -ErrorAction SilentlyContinue
        }
        if ($bthSvc.Status -ne 'Running') {
          Start-Service -Name 'bthserv' -ErrorAction SilentlyContinue
        }
      }
      [void][PswBtNative]::EnableIncomingConnections()
    } catch { }
  }

  # Always repair VirtuallyCabled=1 on existing Sony/HID BTHENUM devices, even if no PswBtPairings
  # export is present (e.g. already consumed earlier in boot or after a manual Windows pairing).
  $earlyAdapter = ''
  try { $earlyAdapter = Get-LocalAdapterMac } catch { $earlyAdapter = '' }
  if ($earlyAdapter) {
    Repair-AllHidBthVirtuallyCabled -AdapterMac $earlyAdapter -DryRun:$DryRun
  }

  if ($TestBlobPath) {
    $source = 'test-blob'
    $bytes = [IO.File]::ReadAllBytes($TestBlobPath)
    $bundle = Parse-HandoffBlob $bytes
    [Array]::Clear($bytes, 0, $bytes.Length)
  } else {
    $uefiBytes = $null
    try { $uefiBytes = [PswBtNative]::ReadUefiVariable($UefiVarName, $PswGuid) } catch { $uefiBytes = $null }
    if ($uefiBytes -and $uefiBytes.Length -ge 24) {
      $source = 'uefi'
      $usedUefi = $true
      $bundle = Parse-HandoffBlob $uefiBytes
      [Array]::Clear($uefiBytes, 0, $uefiBytes.Length)
    } elseif ($JsonPath -and (Test-Path -LiteralPath $JsonPath)) {
      $source = 'json'
      $usedJson = $true
      $bundle = Parse-JsonExport $JsonPath
    } else {
      if (-not $DryRun -and $earlyAdapter) {
        $prevSt = (Get-ItemProperty -LiteralPath $StatusKey -Name 'Status' -ErrorAction SilentlyContinue).Status
        if ($prevSt -eq 'error' -or $prevSt -eq 'adapter-not-ready') {
          Set-BtSyncStatus 'ok' 'cached' $earlyAdapter 0 0 0
        }
      }
      Write-BtLog 'bt-sync: no GameOS pairing export present'
      exit 0
    }
  }

  $adapterMac = if ($earlyAdapter) { $earlyAdapter } else { Get-LocalAdapterMac }
  if (-not $adapterMac) {
    Write-BtLog 'bt-sync: local Bluetooth adapter not ready (will retry next boot)'
    Set-BtSyncStatus 'adapter-not-ready' $source '' $bundle.Devices.Count 0 $bundle.Skipped
    exit 0
  }
  if ($bundle.Adapter -and $bundle.Adapter -ne $adapterMac) {
    throw "adapter mismatch (export=$($bundle.Adapter), local=$adapterMac)"
  }

  $keysPath = "HKLM:\SYSTEM\CurrentControlSet\Services\BTHPORT\Parameters\Keys\$adapterMac"
  $devsRoot = 'HKLM:\SYSTEM\CurrentControlSet\Services\BTHPORT\Parameters\Devices'
  $bthEnumRoot = 'HKLM:\SYSTEM\CurrentControlSet\Enum\BTHENUM'
  $seen = @{}
  $provisionedPeers = @()
  $syncedHidPeers = @()
  $syncedPeers = @()
  $needBthReload = $false
  $validCount = 0
  $updatedCount = 0
  $cleanedCount = 0
  $skipped = $bundle.Skipped

  if (-not $DryRun -and -not (Test-Path -LiteralPath $keysPath)) {
    New-Item -Path $keysPath -Force | Out-Null
  }

  foreach ($d in $bundle.Devices) {
    $peer = $d.Peer
    if (-not (Test-ValidMac $peer) -or $peer -eq $adapterMac -or $seen.ContainsKey($peer) -or
        -not (Test-ValidKey $d.Key) -or $d.KeyType -ne 4 -or $d.Class -eq 0 -or $d.Class -gt 0xFFFFFF -or
        -not $d.Name -or $d.Name.Length -gt 127) {
      $skipped++
      continue
    }
    $seen[$peer] = $true
    $validCount++

    $existing = $null
    if (Test-Path -LiteralPath $keysPath) {
      $existing = (Get-ItemProperty -LiteralPath $keysPath -Name $peer -ErrorAction SilentlyContinue).$peer
    }
    $devPath = Join-Path $devsRoot $peer
    $isHid = Test-IsHidClass ([uint32]$d.Class)

    # Zero-touch GameOS -> Windows provisioning for DualSense / DualSense Edge controllers;
    # for already-paired Windows devices, rotate/sync link key and enforce VirtuallyCabled=1.
    if (-not (Test-BtDeviceWindowsPaired -MacHex $peer -DevicesRoot $devsRoot -BthEnumRoot $bthEnumRoot)) {
      $dsKind = Test-IsDualSenseName $d.Name ([uint32]$d.Class)
      if ($dsKind) {
        Provision-ZeroTouchDualSense -AdapterMac $adapterMac -Device $d -DsKind $dsKind -DryRun:$DryRun
        $provisionedPeers += $peer
        $syncedPeers += $peer
        if ($isHid) { $syncedHidPeers += $peer }
        $updatedCount++
        [Array]::Clear($d.Key, 0, $d.Key.Length)
        continue
      }

      if ($isHid) {
        # Pre-seed HIDBTH VirtuallyCabled=1 so manual Windows pairing never hits the 26s Event 4 deadlock.
        [void](Set-HidBthVirtuallyCabled -AdapterMac $adapterMac -PeerMac $peer -DryRun:$DryRun)
      }

      $hadStub = ($null -ne $existing) -or (Test-Path -LiteralPath $devPath)
      if ($DryRun) {
        if ($hadStub) {
          Write-BtLog ("bt-sync [dry-run]: would clean orphaned stub for unpaired peer={0} name='{1}'" -f $peer, $d.Name)
        } else {
          Write-BtLog ("bt-sync [dry-run]: would skip unpaired peer={0} name='{1}' (pair in Windows first)" -f $peer, $d.Name)
        }
      } else {
        if ($hadStub) {
          if ($null -ne $existing) {
            Remove-ItemProperty -LiteralPath $keysPath -Name $peer -Force -ErrorAction SilentlyContinue
          }
          Remove-ItemProperty -LiteralPath $keysPath -Name ("BeforePswSync_$peer") -Force -ErrorAction SilentlyContinue
          if (Test-Path -LiteralPath $devPath) {
            Remove-Item -LiteralPath $devPath -Recurse -Force -ErrorAction SilentlyContinue
          }
          $cleanedCount++
          Write-BtLog ("bt-sync: cleaned orphaned unpaired stub for peer={0} name='{1}'" -f $peer, $d.Name)
        } else {
          Write-BtLog ("bt-sync: skipped unpaired peer={0} name='{1}' (pair in Windows first)" -f $peer, $d.Name)
        }
      }
      $skipped++
      [Array]::Clear($d.Key, 0, $d.Key.Length)
      continue
    }

    if ($isHid) {
      [void](Set-HidBthVirtuallyCabled -AdapterMac $adapterMac -PeerMac $peer -DryRun:$DryRun)
      $syncedHidPeers += $peer
    }
    $syncedPeers += $peer

    $sameKey = ($existing -is [byte[]]) -and ($existing.Length -eq 16)
    if ($sameKey) {
      for ($k = 0; $k -lt 16; $k++) { if ($existing[$k] -ne $d.Key[$k]) { $sameKey = $false; break } }
    }

    if (-not $sameKey) {
      if ($DryRun) {
        Write-BtLog ("bt-sync [dry-run]: would rotate link key for paired peer={0} name='{1}' class=0x{2:x6}" -f $peer, $d.Name, $d.Class)
      } else {
        if ($existing -is [byte[]] -and $existing.Length -eq 16) {
          New-ItemProperty -LiteralPath $keysPath -Name ("BeforePswSync_$peer") -Value $existing -PropertyType Binary -Force | Out-Null
        }
        New-ItemProperty -LiteralPath $keysPath -Name $peer -Value $d.Key -PropertyType Binary -Force | Out-Null
        Write-BtLog ("bt-sync: updated link key for paired peer={0} name='{1}' class=0x{2:x6}" -f $peer, $d.Name, $d.Class)
      }
      $updatedCount++
    } elseif (-not $DryRun) {
      $liveAuth = $false
      try { $liveAuth = [PswBtNative]::IsPeerAuthenticated($peer) } catch { $liveAuth = $false }
      if (-not $liveAuth) {
        $needBthReload = $true
        Write-BtLog ("bt-sync: peer={0} key matches registry but bthport Auth=False; scheduling BthMini reload" -f $peer)
      }
    }
    [Array]::Clear($d.Key, 0, $d.Key.Length)
  }

  if (-not $DryRun -and $provisionedPeers.Count -gt 0) {
    foreach ($pp in $provisionedPeers) {
      try {
        $svcRc = [PswBtNative]::EnableHidService($pp)
        Write-BtLog ("bt-sync: BluetoothSetServiceState HID peer={0} rc={1}" -f $pp, $svcRc)
        # Re-assert SSP Paired=1 after BluetoothSetServiceState because bthport.sys resets it when Auth=0 in RAM.
        $sfFix = "HKLM:\SYSTEM\CurrentControlSet\Services\BTHPORT\Parameters\Devices\$pp\ServicesFor$adapterMac"
        if (Test-Path -LiteralPath $sfFix) {
          New-ItemProperty -LiteralPath $sfFix -Name 'SSP Paired' -Value 1 -PropertyType DWord -Force | Out-Null
        }
      } catch {
        Write-BtLog ("bt-sync: warn BluetoothSetServiceState HID peer={0}: {1}" -f $pp, $_.Exception.Message)
      }
    }
    Start-Sleep -Milliseconds 1500
    $missingEnum = $false
    foreach ($pp in $provisionedPeers) {
      $foundNode = $false
      if (Test-Path -LiteralPath $bthEnumRoot) {
        foreach ($lvl1 in @(Get-ChildItem -LiteralPath $bthEnumRoot -ErrorAction SilentlyContinue | Where-Object { $_.PSChildName -like '{00001124-*' })) {
          if (@(Get-ChildItem -LiteralPath $lvl1.PSPath -ErrorAction SilentlyContinue | Where-Object { $_.PSChildName -imatch $pp }).Count -gt 0) {
            $foundNode = $true; break
          }
        }
      }
      if (-not $foundNode) { $missingEnum = $true }
    }
    if ($missingEnum) {
      # Restart ONLY Microsoft Bluetooth Enumerator (BTH\MS_BTHBRB) — safe, never touches bthserv or WinRM.
      try {
        $brbDevs = @(Get-PnpDevice -ErrorAction SilentlyContinue | Where-Object { $_.InstanceId -like 'BTH\MS_BTHBRB\*' })
        foreach ($bd in $brbDevs) {
          $pnOut = & pnputil.exe /restart-device "$($bd.InstanceId)" 2>&1
          $pnExit = $LASTEXITCODE
          $pnMsg = (($pnOut | Out-String) -replace '\s+', ' ').Trim()
          Write-BtLog ("bt-sync: restarted {0} for zero-touch HID enum (rc={1}: {2})" -f $bd.InstanceId, $pnExit, $pnMsg)
        }
      } catch {
        Write-BtLog ("bt-sync: warn failed restarting BTH\MS_BTHBRB: {0}" -f $_.Exception.Message)
      }
      Start-Sleep -Seconds 2
    }
    foreach ($pp in $provisionedPeers) {
      [void](Set-HidBthVirtuallyCabled -AdapterMac $adapterMac -PeerMac $pp)
    }
  }

  if (-not $DryRun -and ($updatedCount -gt 0 -or $cleanedCount -gt 0 -or $provisionedPeers.Count -gt 0 -or $needBthReload)) {
    try {
      $svc = Get-Service -Name 'bthserv' -ErrorAction SilentlyContinue
      if ($svc -and $svc.Status -eq 'Stopped') {
        Start-Service -Name 'bthserv' -ErrorAction SilentlyContinue
        Write-BtLog 'bt-sync: started bthserv after link key update'
      }
      # Do NOT force-restart a running bthserv: on Windows 11 it shares svchost and can hang in StopPending.
      # bthport.sys caches BTHPORT\Parameters\Keys in RAM at BthMini start, so restart ONLY PS5BT\BTHX\0
      # (the stateless child PDO bound to BthMini/bthport.sys) to reload keys live without touching XHCI or WinRM.
      [void](Restart-BthMiniRadio)
      foreach ($hp in ($syncedHidPeers | Select-Object -Unique)) {
        [void](Set-HidBthVirtuallyCabled -AdapterMac $adapterMac -PeerMac $hp)
      }
      [void][PswBtNative]::EnableIncomingConnections()
      foreach ($sp in ($syncedPeers | Select-Object -Unique)) {
        $liveAuth = $false
        try { $liveAuth = [PswBtNative]::IsPeerAuthenticated($sp) } catch { $liveAuth = $false }
        Write-BtLog ("bt-sync: post-reload peer={0} Auth={1}" -f $sp, $liveAuth)
      }
    } catch {
      Write-BtLog ("bt-sync: warn post-update reload error: {0}" -f $_.Exception.Message)
    }
  }

  if (-not $DryRun -and $usedUefi -and -not $KeepUefiVar) {
    [void][PswBtNative]::ClearUefiVariable($UefiVarName, $PswGuid)
  }

  Set-BtSyncStatus 'ok' $source $adapterMac $validCount $updatedCount $skipped
  Write-BtLog ("bt-sync: complete source={0} adapter={1} pairings={2} updated={3} skipped={4}" -f $source, $adapterMac, $validCount, $updatedCount, $skipped)
} catch {
  Write-BtLog ("bt-sync: ERROR {0}" -f $_.Exception.Message)
  Set-BtSyncStatus 'error' $source '' 0 0 0
  exit 1
} finally {
  if ($usedJson -and -not $DryRun -and $JsonPath -and (Test-Path -LiteralPath $JsonPath)) {
    try { Remove-Item -LiteralPath $JsonPath -Force -ErrorAction SilentlyContinue } catch { }
  }
}
