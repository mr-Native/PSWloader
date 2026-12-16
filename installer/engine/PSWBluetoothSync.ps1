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
            if (hRadio != IntPtr.Zero) CloseHandle(hRadio);
            BluetoothFindRadioClose(hFind);
        }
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

function Test-BtDeviceWindowsPaired {
  param(
    [Parameter(Mandatory)][string]$MacHex,
    [string]$DevicesRoot = 'HKLM:\SYSTEM\CurrentControlSet\Services\BTHPORT\Parameters\Devices',
    [string]$BthEnumRoot = 'HKLM:\SYSTEM\CurrentControlSet\Enum\BTHENUM'
  )
  $devPath = Join-Path $DevicesRoot $MacHex
  $servicesPath = Join-Path $devPath 'Services'
  if (Test-Path -LiteralPath $servicesPath) {
    $svcKids = @(Get-ChildItem -LiteralPath $servicesPath -ErrorAction SilentlyContinue)
    if ($svcKids.Count -gt 0) { return $true }
  }
  if (Test-Path -LiteralPath $devPath) {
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
      Write-BtLog 'bt-sync: no GameOS pairing export present'
      exit 0
    }
  }

  $adapterMac = Get-LocalAdapterMac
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

    # Only import/rotate link keys for devices that have already completed Windows pairing
    # (have BTHPORT\Devices\<peer>\Services, CachedServices, or a BTHENUM PnP child devnode).
    # Pre-seeding keys/stubs for never-paired devices breaks first-time Windows pairing (15s L2CAP timeout).
    if (-not (Test-BtDeviceWindowsPaired -MacHex $peer -DevicesRoot $devsRoot -BthEnumRoot $bthEnumRoot)) {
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
    }
    [Array]::Clear($d.Key, 0, $d.Key.Length)
  }

  if (-not $DryRun -and ($updatedCount -gt 0 -or $cleanedCount -gt 0)) {
    try {
      $svc = Get-Service -Name 'bthserv' -ErrorAction SilentlyContinue
      if ($svc -and $svc.Status -eq 'Running') {
        Restart-Service -Name 'bthserv' -Force -ErrorAction SilentlyContinue
        Write-BtLog 'bt-sync: restarted bthserv to apply link key changes'
      }
    } catch { }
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
