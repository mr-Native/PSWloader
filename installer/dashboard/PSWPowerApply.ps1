# PSWPowerApply.ps1 v1.6 (PSWloader v1.3.2; v1.6: CuMode goes to the GPU driver's settings store (SharedState\StateV2, active generation\Data) - it reads Parameters\CuMode only once, at its first start, so the 40-unit switch never reached it; v1.5: Efficiency sets CuMode 40 back to 24 (36 base units from the next start); v1.4: cuUnlock true|false (+ cuOnly) -> bc250kmd\Parameters\CuMode 40|24, all 40 GPU compute units of the base PS5 from the next start (GPU driver 0.7.216.1236); v1.3.1: the live GPU clock of Performance is 2350 MHz on a PS5 Pro (was 2230); v1.3: ledColor mix + ledMix [blue, white, amber] 0..100 -> Led\Mix (ps5pwr 1.24); v1.2: console LED colour + brightness (ledColor blue|white|amber, ledBrightness 0..100 -> ps5pwr Parameters\Led Color/Brightness - the fallback; the Dashboard writes that user-writable key itself); a request with ledOnly changes nothing else; v1.1: the ThermalManager restart waits until the task has stopped; v1.0 PSWloader v1.2.1): SYSTEM helper invoked by the Dashboard's "Power & Fan" tab.
# Reads a strictly whitelisted request JSON (powerPreset, fanPreset, customCurve) and applies it live:
#   - powerPreset (efficiency|standard|oc): persists via ps5-thermal-manager.ps1 -SetPreset and updates GPU clock immediately
#   - fanPreset (0=Default, 3=Custom; legacy 1/2 normalized to 0): writes ps5pwr\Parameters\FanPreset (picked up within 1 s)
#   - customCurve (16 ints: 8 temps C + 8 duties %): writes ps5pwr\Parameters\FanCustomCurve (REG_BINARY, safety-clamped)
# SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
param([string]$RequestFile = 'C:\ProgramData\PSWloader\power-req\request.json')
$ErrorActionPreference = 'Stop'
if (-not (Test-Path -LiteralPath $RequestFile)) { exit 0 }
$req = Get-Content -LiteralPath $RequestFile -Raw -Encoding UTF8 | ConvertFrom-Json
if ([bool]$req.restartOnly) {
  Start-Process -FilePath "$env:SystemRoot\System32\shutdown.exe" -ArgumentList '/r /t 0' -WindowStyle Hidden
  exit 0
}
if ([bool]$req.shutdownOnly) {
  Start-Process -FilePath "$env:SystemRoot\System32\shutdown.exe" -ArgumentList '/s /t 0' -WindowStyle Hidden
  exit 0
}
if ([bool]$req.rebootGameOS) {
  $resFile = 'C:\ProgramData\PSWloader\dashboard\reboot-gameos-result.json'
  New-Item -ItemType Directory -Force -Path (Split-Path $resFile -Parent) -ErrorAction SilentlyContinue | Out-Null
  $armed = $false
  try {
    if (-not ('PswRebootGameOsNative' -as [type])) {
      Add-Type -TypeDefinition @"
using System; using System.Runtime.InteropServices;
public static class PswRebootGameOsNative {
  [DllImport("kernel32.dll", SetLastError=true, CharSet=CharSet.Unicode)]
  static extern IntPtr CreateFileW(string n, uint a, uint s, IntPtr sa, uint c, uint f, IntPtr t);
  [DllImport("kernel32.dll", SetLastError=true)]
  static extern bool DeviceIoControl(IntPtr h, uint code, byte[] i, int il, byte[] o, int ol, out int ret, IntPtr ov);
  [DllImport("kernel32.dll")] static extern bool CloseHandle(IntPtr h);
  public const uint IOCTL_REBOOT_GAMEOS = 0x8002a464;
  public static int Set(uint val) {
    IntPtr h = CreateFileW("\\\\.\\Ps5Pwr", 0xC0000000, 0, IntPtr.Zero, 3, 0, IntPtr.Zero);
    if (h == new IntPtr(-1)) return Marshal.GetLastWin32Error();
    try {
      byte[] i = BitConverter.GetBytes(val); byte[] o = new byte[4]; int r;
      if (!DeviceIoControl(h, IOCTL_REBOOT_GAMEOS, i, 4, o, 4, out r, IntPtr.Zero))
        return Marshal.GetLastWin32Error();
      return 0;
    } finally { CloseHandle(h); }
  }
}
"@
    }
    $rc = [PswRebootGameOsNative]::Set(1)
    if ($rc -ne 0) {
      ([ordered]@{ ok = $false; error = "driver_error_$rc"; at = (Get-Date).ToString('o') } | ConvertTo-Json -Compress) | Set-Content -LiteralPath $resFile -Encoding UTF8
      exit 0
    }
    $armed = $true
    ([ordered]@{ ok = $true; at = (Get-Date).ToString('o') } | ConvertTo-Json -Compress) | Set-Content -LiteralPath $resFile -Encoding UTF8
    Start-Process -FilePath "$env:SystemRoot\System32\shutdown.exe" -ArgumentList '/r /t 0' -WindowStyle Hidden | Out-Null
  } catch {
    if ($armed) { try { [void][PswRebootGameOsNative]::Set(0) } catch { } }
    ([ordered]@{ ok = $false; error = $_.Exception.Message; at = (Get-Date).ToString('o') } | ConvertTo-Json -Compress) | Set-Content -LiteralPath $resFile -Encoding UTF8
  }
  exit 0
}
# 0a. Selective clearing of transient historical Health notes (strictly allowlisted: never live-state notes or problems!)
if ([bool]$req.clearNoteOnly -and $req.clearNote) {
  $target = [string]$req.clearNote
  if ($target -notin @('crashes', 'starthistory', 'servicecrashes', 'all')) { exit 0 }
  $dataDir = 'C:\ProgramData\PSWloader'
  New-Item -ItemType Directory -Force -Path $dataDir | Out-Null
  $nowUtc = (Get-Date).ToUniversalTime().ToString('o')
  $clearedNames = @{}
  if ($target -in @('crashes', 'all')) {
    $arch = Join-Path $dataDir 'logs\minidump-archive'
    try { New-Item -ItemType Directory -Force -Path $arch | Out-Null } catch { }
    foreach ($dmp in @(Get-ChildItem "$env:SystemRoot\Minidump" -Filter *.dmp -ErrorAction SilentlyContinue)) {
      try { Move-Item -LiteralPath $dmp.FullName -Destination (Join-Path $arch $dmp.Name) -Force -ErrorAction Stop }
      catch { try { Remove-Item -LiteralPath $dmp.FullName -Force -ErrorAction Stop } catch { } }
    }
    Set-Content -LiteralPath (Join-Path $dataDir 'crashes-cleared-at.txt') -Value $nowUtc -Encoding UTF8 -Force
    $clearedNames['Crashes'] = 'No crash in the last 7 days.'
  }
  if ($target -in @('starthistory', 'all')) {
    Set-Content -LiteralPath (Join-Path $dataDir 'starthistory-cleared-at.txt') -Value $nowUtc -Encoding UTF8 -Force
    $clearedNames['Start history'] = 'Start history cleared.'
  }
  if ($target -in @('servicecrashes', 'all')) {
    Set-Content -LiteralPath (Join-Path $dataDir 'services-cleared-at.txt') -Value $nowUtc -Encoding UTF8 -Force
    $clearedNames['Services'] = 'No service stopped unexpectedly in the last 24 hours.'
  }
  $checksPath = Join-Path $dataDir 'dashboard\checks.json'
  if (Test-Path -LiteralPath $checksPath) {
    try {
      $cj = Get-Content -LiteralPath $checksPath -Raw -Encoding UTF8 -ErrorAction Stop | ConvertFrom-Json
      if ($cj -and $cj.checks) {
        $changed = $false
        foreach ($ck in @($cj.checks)) {
          $cn = [string]$ck.name
          if ([int]$ck.state -eq 1 -and $clearedNames.ContainsKey($cn)) {
            $ck.state = 0
            $ck.detail = $clearedNames[$cn]
            $ck.fix = ''
            $changed = $true
          }
        }
        if ($changed) {
          $tmpCj = "$checksPath.$PID.tmp"
          Set-Content -LiteralPath $tmpCj -Value ($cj | ConvertTo-Json -Depth 5) -Encoding UTF8 -ErrorAction Stop
          Move-Item -LiteralPath $tmpCj -Destination $checksPath -Force -ErrorAction Stop
        }
      }
    } catch { }
  }
  exit 0
}
$pwrKey = 'HKLM:\SYSTEM\CurrentControlSet\Services\ps5pwr\Parameters'
$stateOut = 'C:\ProgramData\PSWloader\dashboard\power-state.json'

# 0. Console LED (v1.2): colour + brightness for ps5pwr 1.23+ (it re-reads them within 1 s and keeps the LED that way)
$ledColors = @{ blue = 0; white = 1; amber = 2; ice = 3; mix = 4 }
if ($null -ne $req.ledColor -and $ledColors.ContainsKey([string]$req.ledColor) -and $null -ne $req.ledBrightness -and (Test-Path $pwrKey)) {
  $ledKey = "$pwrKey\Led"; if (-not (Test-Path $ledKey)) { New-Item -Path $ledKey | Out-Null }   # ps5pwr 1.23 makes it user-writable at its next start
  $lm = @($req.ledMix)
  if ($lm.Count -eq 3) { $lm = @($lm | ForEach-Object { [Math]::Max(0, [Math]::Min(100, [int]$_)) }); New-ItemProperty -Path $ledKey -Name 'Mix' -PropertyType DWord -Value ($lm[0] -bor ($lm[1] -shl 8) -bor ($lm[2] -shl 16)) -Force | Out-Null }
  New-ItemProperty -Path $ledKey -Name 'Color' -PropertyType DWord -Value $ledColors[[string]$req.ledColor] -Force | Out-Null
  New-ItemProperty -Path $ledKey -Name 'Brightness' -PropertyType DWord -Value ([Math]::Max(0, [Math]::Min(100, [int]$req.ledBrightness))) -Force | Out-Null
  if ($req.ledOnly) {   # only the LED - profile, fan and the ThermalManager stay as they are
    try { $st = Get-Content -LiteralPath $stateOut -Raw -ErrorAction Stop | ConvertFrom-Json } catch { $st = [pscustomobject]@{} }
    $st | Add-Member -NotePropertyName ledColor -NotePropertyValue ([string]$req.ledColor) -Force
    $st | Add-Member -NotePropertyName ledBrightness -NotePropertyValue ([Math]::Max(0, [Math]::Min(100, [int]$req.ledBrightness))) -Force
    try { Set-Content -LiteralPath $stateOut -Value ($st | ConvertTo-Json -Compress) -Encoding UTF8 } catch { }
    exit 0 }
}

# 0b. All 40 GPU compute units (v1.4): the GPU driver reads CuMode at its next start (40 = all units, 24 = as shipped).
# v1.6: from its settings store (active StateV2 generation\Data); Parameters only counts before its first start.
function Ensure-ControllerSharedKey {
  try {
    $ck = 'HKLM:\SOFTWARE\PSWloader\Controller'
    if (-not (Test-Path -LiteralPath $ck)) { New-Item -Path $ck -Force | Out-Null }
    $rk = [Microsoft.Win32.Registry]::LocalMachine.OpenSubKey('SOFTWARE\PSWloader\Controller', [Microsoft.Win32.RegistryKeyPermissionCheck]::ReadWriteSubTree, [System.Security.AccessControl.RegistryRights]::ChangePermissions -bor [System.Security.AccessControl.RegistryRights]::ReadPermissions)
    if ($rk) {
      $acl = $rk.GetAccessControl()
      $sidUsers = New-Object System.Security.Principal.SecurityIdentifier('S-1-5-32-545')
      $rule = New-Object System.Security.AccessControl.RegistryAccessRule($sidUsers, ([System.Security.AccessControl.RegistryRights]::ReadKey -bor [System.Security.AccessControl.RegistryRights]::SetValue), [System.Security.AccessControl.InheritanceFlags]::ContainerInherit, [System.Security.AccessControl.PropagationFlags]::None, [System.Security.AccessControl.AccessControlType]::Allow)
      $acl.SetAccessRule($rule)
      $rk.SetAccessControl($acl)
      $rk.Close()
    }
  } catch { }
}
if (-not [bool]$req.vramOnly -or -not (Test-Path -LiteralPath 'HKLM:\SOFTWARE\PSWloader\Controller')) {
  Ensure-ControllerSharedKey
}

function Set-GpuCuMode([int]$Mode) {
  $pswKey = 'HKLM:\SOFTWARE\PSWloader'
  try {
    if (-not (Test-Path $pswKey)) { New-Item -Path $pswKey -Force | Out-Null }
    New-ItemProperty -Path $pswKey -Name 'CuUnlock' -PropertyType DWord -Value $(if ($Mode -eq 40) { 1 } else { 0 }) -Force | Out-Null
  } catch { }
  $sv2 = 'HKLM:\SYSTEM\CurrentControlSet\Services\bc250kmd\SharedState\StateV2'
  $act = [string](Get-ItemProperty -Path $sv2 -Name Active -ErrorAction SilentlyContinue).Active
  if ($act -and (Test-Path "$sv2\Generations\$act\Data")) {
    $gd = "$sv2\Generations\$act\Data"
    if ($Mode -eq 40) {
      Remove-ItemProperty -Path $gd -Name 'CuModeClosedReason' -ErrorAction SilentlyContinue
      New-ItemProperty -Path $gd -Name 'UnconfirmedStarts' -PropertyType DWord -Value 0 -Force -ErrorAction SilentlyContinue | Out-Null
    }
    New-ItemProperty -Path $gd -Name 'CuMode' -PropertyType DWord -Value $Mode -Force | Out-Null
  }
}
function Get-GpuCuMode {
  $sv2 = 'HKLM:\SYSTEM\CurrentControlSet\Services\bc250kmd\SharedState\StateV2'
  $act = [string](Get-ItemProperty -Path $sv2 -Name Active -ErrorAction SilentlyContinue).Active
  $k = $(if ($act -and (Test-Path "$sv2\Generations\$act\Data")) { "$sv2\Generations\$act\Data" } else { 'HKLM:\SYSTEM\CurrentControlSet\Services\bc250kmd\Parameters' })
  (Get-ItemProperty -Path $k -Name CuMode -ErrorAction SilentlyContinue).CuMode
}
function Confirm-HealthyGpuCuMode([switch]$Fast) {
  try {
    $sv2 = 'HKLM:\SYSTEM\CurrentControlSet\Services\bc250kmd\SharedState\StateV2'
    $act = [string](Get-ItemProperty -Path $sv2 -Name Active -ErrorAction SilentlyContinue).Active
    if (-not $act) { return }
    $d = "$sv2\Generations\$act\Data"
    if (-not (Test-Path -LiteralPath $d)) { return }
    if (-not $Fast) {
      $gpu = @(Get-PnpDevice -PresentOnly -ErrorAction SilentlyContinue | Where-Object {
        ($_.Class -eq 'Display' -and $_.InstanceId -match 'VEN_1002&DEV_13[0-9A-F]{2}') -or
        ($_.InstanceId -match 'VEN_1002&DEV_13(F[0-9A-F]|D[0-9A-F])')
      })
      if (-not $gpu.Count -or $gpu[0].Status -ne 'OK') { return }
    }
    $srRes = [string](Get-ItemProperty -Path "$d\StartRecord" -Name Result -ErrorAction SilentlyContinue).Result
    if ($srRes -in 'failed', 'guard') { return }
    $p = Get-ItemProperty -Path $d -ErrorAction SilentlyContinue
    if (-not $p) { return }
    if ($null -ne $p.UnconfirmedStarts -and [int]$p.UnconfirmedStarts -gt 0) {
      New-ItemProperty -Path $d -Name 'UnconfirmedStarts' -PropertyType DWord -Value 0 -Force | Out-Null
    }
    if ($p.CuMode -eq 40 -and $p.CuModeLastApplied -eq 40 -and $null -ne $p.CuModePending -and [int]$p.CuModePending -gt 0) {
      $pend = [int]$p.CuModePending
      Remove-ItemProperty -Path $d -Name 'CuModePending' -ErrorAction SilentlyContinue
      New-ItemProperty -Path $d -Name 'CuModeConfirmed' -PropertyType DWord -Value $pend -Force | Out-Null
    }
  } catch { }
}
if ($null -ne $req.cuUnlock) {
  Set-GpuCuMode $(if ([bool]$req.cuUnlock) { 40 } else { 24 })
  if ($req.cuOnly) { exit 0 }
}

# 0b1. Share anonymous diagnostics setting, one-time consent prompt & one-time E2EE upload (v1.4)
if ([bool]$req.oneTimeDiag) {
  $dashDir = 'C:\ProgramData\PSWloader\dashboard'
  New-Item -ItemType Directory -Force -Path $dashDir | Out-Null
  $otProg = Join-Path $dashDir 'onetime-progress.txt'
  $otRes = Join-Path $dashDir 'onetime-result.json'
  Remove-Item -LiteralPath $otRes -Force -ErrorAction SilentlyContinue
  [IO.File]::WriteAllText($otProg, "1`tStarting diagnostics`r`n", [Text.UTF8Encoding]::new($false))
  $scPath = @("$env:ProgramFiles\PSWloader\PSWSelfCheck.ps1", 'C:\PSWloader\selfcheck\PSWSelfCheck.ps1') | Where-Object { Test-Path -LiteralPath $_ } | Select-Object -First 1
  if ($scPath) {
    try {
      Start-Process -FilePath "$env:SystemRoot\System32\WindowsPowerShell\v1.0\powershell.exe" -WindowStyle Hidden `
        -ArgumentList @('-NoProfile', '-NonInteractive', '-ExecutionPolicy', 'Bypass', '-WindowStyle', 'Hidden', '-File', "`"$scPath`"", '-NoExplorer', '-SilentDiag', '-OneTimeDiag', '-SkipDriveBench', '-DiagTrigger', 'one_time', '-ProgressFile', "`"$otProg`"", '-DiagResultFile', "`"$otRes`"") | Out-Null
    } catch {
      ([ordered]@{ status = 'failed'; encrypted = $true; deviceId = ''; error = $_.Exception.Message; timeUtc = (Get-Date).ToUniversalTime().ToString('yyyy-MM-ddTHH:mm:ssZ') } | ConvertTo-Json) | Set-Content -LiteralPath $otRes -Encoding UTF8
    }
  } else {
    ([ordered]@{ status = 'failed'; encrypted = $true; deviceId = ''; error = 'PSWSelfCheck.ps1 not found'; timeUtc = (Get-Date).ToUniversalTime().ToString('yyyy-MM-ddTHH:mm:ssZ') } | ConvertTo-Json) | Set-Content -LiteralPath $otRes -Encoding UTF8
  }
  if ($req.diagOnly) { exit 0 }
}
if ($null -ne $req.shareDiagnostics -or [bool]$req.diagOnly) {
  $enVal = if ([bool]$req.shareDiagnostics) { 1 } else { 0 }
  $prVal = if ($null -ne $req.diagPrompted) { $(if ([bool]$req.diagPrompted) { 1 } else { 0 }) } else { 1 }
  $pd = 'C:\ProgramData\PSWloader'
  New-Item -ItemType Directory -Force -Path $pd | Out-Null
  [IO.File]::WriteAllText((Join-Path $pd 'diagnostics.txt'), "$enVal`n", [Text.Encoding]::ASCII)
  $diagScript = @("$env:ProgramFiles\PSWloader\PSWDiagUpload.ps1", 'C:\PSWloader\selfcheck\PSWDiagUpload.ps1') | Where-Object { Test-Path -LiteralPath $_ } | Select-Object -First 1
  if ($diagScript) {
    try { & "$env:SystemRoot\System32\WindowsPowerShell\v1.0\powershell.exe" -NoProfile -NonInteractive -ExecutionPolicy Bypass -File $diagScript -InitIdOnly -SetEnabled $enVal -SetPrompted $prVal | Out-Null } catch { }
  } else {
    $rk = 'HKLM:\SOFTWARE\PSWloader'
    if (-not (Test-Path $rk)) { New-Item -Path $rk -Force | Out-Null }
    New-ItemProperty -Path $rk -Name 'ShareDiagnostics' -PropertyType DWord -Value $enVal -Force | Out-Null
    New-ItemProperty -Path $rk -Name 'DiagnosticsPrompted' -PropertyType DWord -Value $prVal -Force | Out-Null
  }
  if ($enVal -eq 1 -and $prVal -eq 1 -and [bool]$req.runPeriodicOnce) {
    try { Start-ScheduledTask -TaskName 'PSWloader Diagnostics' -ErrorAction SilentlyContinue } catch { }
  }
  if ($req.diagOnly) { exit 0 }
}

# 0b2. Dedicated GPU memory (VRAM) selector (v1.3.4-r7): persists vram=<MiB> (1024..8192 in 512 MiB steps,
# i.e. 1.0..8.0 GB in 0.5 GB steps) directly into \PS5UEFI.CFG on the Windows ESP (no FAT32 USB drive required!).
# UEFI reads vram= on the next warm restart (or cold boot), reprograms the GPU VRAM/whitelist registers with
# readback verification, patches the HOB RAM/VRAM boundary in place, and warm-reenters cleanly.
if ($null -ne $req.vramMb -or $null -ne $req.vramGb) {
  $mb = if ($null -ne $req.vramMb) { [int]$req.vramMb } else { [int][Math]::Round([double]$req.vramGb * 1024.0) }
  if ($mb -ge 1024 -and $mb -le 8192 -and ($mb % 512) -eq 0) {
    $gbVal = [Math]::Round($mb / 1024.0, 1)
    $stDir = 'C:\ProgramData\PSWloader\dashboard'
    if (-not (Test-Path -LiteralPath $stDir)) { New-Item -ItemType Directory -Force -Path $stDir | Out-Null }
    $stFile = Join-Path $stDir 'vram-status.json'
    $ok = $false; $msg = ''; $tm = 'C:\ps5-work\ps5-thermal-manager.ps1'; $syncedTxt = @()
    try {
      if (Test-Path -LiteralPath $tm) {
        $out = (& $tm -SetSetting "vram=$mb" 2>&1 | Out-String)
        $ok = $true; $msg = ($out.Trim())
      } else {
        $msg = 'thermal-manager missing'
      }
    } catch { $ok = $false; $msg = $_.Exception.Message }
    # Bidirectional sync: if any mounted FAT32/exFAT drive already has PSW\vram.txt or vram.txt, update it too
    # so a plugged-in USB stick never overrides the Dashboard choice with a stale value on a later cold boot.
    if ($ok) {
      $gbStr = if (($mb % 1024) -eq 0) { [string]([int]($mb / 1024)) } else { $gbVal.ToString('0.0', [System.Globalization.CultureInfo]::InvariantCulture) }
      try {
        $sysRoot = "$($env:SystemDrive)\"
        $drvs = @([System.IO.DriveInfo]::GetDrives() | Where-Object {
          $_.IsReady -and $_.DriveType -in 'Removable', 'Fixed' -and $_.Name -ne $sysRoot -and $_.DriveFormat -in 'FAT32', 'FAT', 'exFAT'
        })
        foreach ($drv in $drvs) {
          foreach ($rel in 'PSW\vram.txt', 'vram.txt') {
            $vf = Join-Path $drv.Name $rel
            if ([System.IO.File]::Exists($vf)) {
              try {
                [System.IO.File]::WriteAllText($vf, "$gbStr`n", [System.Text.Encoding]::ASCII)
                $syncedTxt += $vf
              } catch { }
            }
          }
        }
      } catch { }
    }
    if ($ok) { Confirm-HealthyGpuCuMode -Fast:([bool]$req.vramOnly) }
    Set-Content -LiteralPath $stFile -Value (@{ ok = $ok; mb = $mb; gb = $gbVal; path = '\PS5UEFI.CFG'; syncedTxt = $syncedTxt; reason = $(if ($ok) { 'ok' } else { $msg }); appliedAt = (Get-Date).ToString('o') } | ConvertTo-Json -Compress) -Encoding UTF8
    if ($ok -and [bool]$req.vramRestart) {
      Start-Process -FilePath "$env:SystemRoot\System32\shutdown.exe" -ArgumentList '/r /t 0' -WindowStyle Hidden
    } elseif ($ok -and [bool]$req.vramShutdown) {
      Start-Process -FilePath "$env:SystemRoot\System32\shutdown.exe" -ArgumentList '/s /t 0' -WindowStyle Hidden
    }
  }
  if ($req.vramOnly) { exit 0 }
}

# 0c. Global game settings + driver/stability tuning (v1.3.4: Control App parity, strictly whitelisted)
if ($null -ne $req.gfxSettings -or $null -ne $req.driverTuning -or $req.PSObject.Properties['overlayCollector'] -or [bool]$req.gfxOnly) {
  $stDir = 'C:\ProgramData\PSWloader\dashboard'
  if (-not (Test-Path -LiteralPath $stDir)) { New-Item -ItemType Directory -Force -Path $stDir | Out-Null }
  $stFile = Join-Path $stDir 'gfx-status.json'
  $ok = $true; $reason = 'ok'; $restartNeeded = $false
  try {
    function Set-OptDword([string]$Path, [string]$Name, $Val) {
      if ($null -eq $Val) {
        if (Test-Path -LiteralPath $Path) { Remove-ItemProperty -Path $Path -Name $Name -ErrorAction SilentlyContinue }
      } else {
        if (-not (Test-Path -LiteralPath $Path)) { New-Item -Path $Path -Force | Out-Null }
        New-ItemProperty -Path $Path -Name $Name -PropertyType DWord -Value ([int]$Val) -Force | Out-Null
      }
    }
    $sv2 = 'HKLM:\SYSTEM\CurrentControlSet\Services\bc250kmd\SharedState\StateV2'
    $actGen = [string](Get-ItemProperty -Path $sv2 -Name Active -ErrorAction SilentlyContinue).Active
    $svData = if ($actGen -and (Test-Path -LiteralPath "$sv2\Generations\$actGen\Data")) { "$sv2\Generations\$actGen\Data" } else { $null }

    if ($null -ne $req.gfxSettings) {
      $g = $req.gfxSettings
      $gfxPath = 'HKLM:\SOFTWARE\amdgpu-wddm\Graphics'
      $vkPath  = 'HKLM:\SOFTWARE\amdgpu-wddm\Vulkan'
      if ([bool]$g.resetDefaults) {
        foreach ($n in 'FrameRateLimit','VSync','Anisotropy','MaxFrameLatency','PerformanceOverlay','FsrUpgrade') {
          if (Test-Path -LiteralPath $gfxPath) { Remove-ItemProperty -Path $gfxPath -Name $n -ErrorAction SilentlyContinue }
        }
        if (Test-Path -LiteralPath $vkPath) { Remove-ItemProperty -Path $vkPath -Name 'WsiRoute' -ErrorAction SilentlyContinue }
      } else {
        if ($g.PSObject.Properties['FrameRateLimit']) {
          $v = $g.FrameRateLimit
          if ($null -ne $v) {
            $iv = [int]$v
            if ($iv -ne 0 -and ($iv -lt 20 -or $iv -gt 300)) { throw "invalid FrameRateLimit=$iv" }
            if ($iv -eq 0) { $v = $null } else { $v = $iv }
          }
          Set-OptDword $gfxPath 'FrameRateLimit' $v
        }
        if ($g.PSObject.Properties['VSync']) {
          $v = $g.VSync
          if ($null -ne $v -and ([int]$v -notin 0, 1)) { throw "invalid VSync=$v" }
          Set-OptDword $gfxPath 'VSync' $v
        }
        if ($g.PSObject.Properties['Anisotropy']) {
          $v = $g.Anisotropy
          if ($null -ne $v -and ([int]$v -notin 1, 2, 4, 8, 16)) { throw "invalid Anisotropy=$v" }
          Set-OptDword $gfxPath 'Anisotropy' $v
        }
        if ($g.PSObject.Properties['MaxFrameLatency']) {
          $v = $g.MaxFrameLatency
          if ($null -ne $v -and ([int]$v -notin 1, 2, 3)) { throw "invalid MaxFrameLatency=$v" }
          Set-OptDword $gfxPath 'MaxFrameLatency' $v
        }
        if ($g.PSObject.Properties['PerformanceOverlay']) {
          $v = $g.PerformanceOverlay
          if ($null -ne $v -and ([int]$v -notin 0, 1)) { throw "invalid PerformanceOverlay=$v" }
          if ($null -ne $v -and [int]$v -eq 0) { $v = $null }
          Set-OptDword $gfxPath 'PerformanceOverlay' $v
        }
        if ($g.PSObject.Properties['FsrUpgrade']) {
          $v = $g.FsrUpgrade
          if ($null -ne $v -and ([int]$v -notin 0, 1)) { throw "invalid FsrUpgrade=$v" }
          if ($null -ne $v -and [int]$v -eq 1) { $v = $null }
          Set-OptDword $gfxPath 'FsrUpgrade' $v
        }
        if ($g.PSObject.Properties['WsiRoute']) {
          $wr = if ($null -eq $g.WsiRoute) { '' } else { ([string]$g.WsiRoute).Trim().ToLowerInvariant() }
          if ($wr -eq '' -or $wr -eq 'dxgi') {
            if (Test-Path -LiteralPath $vkPath) { Remove-ItemProperty -Path $vkPath -Name 'WsiRoute' -ErrorAction SilentlyContinue }
          } elseif ($wr -eq 'gdi') {
            if (-not (Test-Path -LiteralPath $vkPath)) { New-Item -Path $vkPath -Force | Out-Null }
            New-ItemProperty -Path $vkPath -Name 'WsiRoute' -PropertyType String -Value 'gdi' -Force | Out-Null
          } else {
            throw "invalid WsiRoute=$wr"
          }
        }
      }
    }

    if ($null -ne $req.driverTuning) {
      $dt = $req.driverTuning
      $kmdParams = 'HKLM:\SYSTEM\CurrentControlSet\Services\bc250kmd\Parameters'
      $routerPath = 'HKLM:\SOFTWARE\amdgpu-wddm\DesktopRouter'
      if ($dt.PSObject.Properties['TdrDelay'] -and $null -ne $dt.TdrDelay) {
        $tdr = [int]$dt.TdrDelay
        if ($tdr -lt 2 -or $tdr -gt 60) { throw "invalid TdrDelay=$tdr" }
        Set-OptDword 'HKLM:\SYSTEM\CurrentControlSet\Control\GraphicsDrivers' 'TdrDelay' $tdr
        $restartNeeded = $true
      }
      if ($dt.PSObject.Properties['EnableHardwarePointer']) {
        $hpVal = if ($null -eq $dt.EnableHardwarePointer -or [int]$dt.EnableHardwarePointer -ne 0) { $null } else { 0 }
        Set-OptDword $kmdParams 'EnableHardwarePointer' $hpVal
        $restartNeeded = $true
      }
      if ($dt.PSObject.Properties['DwmUseDxvk']) {
        $dxVal = if ($null -eq $dt.DwmUseDxvk -or [int]$dt.DwmUseDxvk -ne 0) { $null } else { 0 }
        Set-OptDword $routerPath 'DwmUseDxvk' $dxVal
        Set-OptDword $kmdParams  'DwmUseDxvk' $dxVal
        $restartNeeded = $true
      }
      if ($dt.PSObject.Properties['EnableComputeQueue']) {
        $cqVal = if ($null -eq $dt.EnableComputeQueue -or [int]$dt.EnableComputeQueue -ne 0) { $null } else { 0 }
        if ($svData) { Set-OptDword $svData 'EnableComputeQueue' $cqVal }
        $restartNeeded = $true
      }
      if ($dt.PSObject.Properties['EnableGdiHwAccel']) {
        $gdVal = if ($null -eq $dt.EnableGdiHwAccel -or [int]$dt.EnableGdiHwAccel -ne 0) { $null } else { 0 }
        if ($svData) { Set-OptDword $svData 'EnableGdiHwAccel' $gdVal }
        $restartNeeded = $true
      }
    }

    if ($req.PSObject.Properties['overlayCollector']) {
      $on = [bool]$req.overlayCollector
      $ovExe = "$env:ProgramFiles\PSWloader\PSWOverlay.exe"
      $gfxLegacyPath = 'HKLM:\SOFTWARE\amdgpu-wddm\Graphics'
      if ($on) {
        if (Test-Path -LiteralPath $gfxLegacyPath) { Remove-ItemProperty -Path $gfxLegacyPath -Name 'PerformanceOverlay' -ErrorAction SilentlyContinue }
        if (Test-Path -LiteralPath $ovExe) {
          Start-ScheduledTask -TaskName 'PSWloader Overlay Collector' -ErrorAction SilentlyContinue
        }
      } else {
        if (Test-Path -LiteralPath $ovExe) {
          try { & $ovExe --stop-collector 2>$null | Out-Null } catch { }
        }
        Stop-ScheduledTask -TaskName 'PSWloader Overlay Collector' -ErrorAction SilentlyContinue
      }
    }
  } catch {
    $ok = $false; $reason = $_.Exception.Message
  }
  if ($ok) { Confirm-HealthyGpuCuMode }
  Set-Content -LiteralPath $stFile -Value (@{ ok = $ok; restartRequired = $restartNeeded; reason = $reason; appliedAt = (Get-Date).ToString('o') } | ConvertTo-Json -Compress) -Encoding UTF8
  if ($req.gfxOnly) { exit $(if ($ok) { 0 } else { 1 }) }
}

# 0c. Display mode (v1.7, PSWloader v1.3.2 r5): normal | keep | basic | test | confirm | revert through PSWDisplay.ps1
if ([bool]$req.displayConfirmOk) {
  $disp = Join-Path $PSScriptRoot 'PSWDisplay.ps1'
  if (Test-Path -LiteralPath $disp) { & powershell.exe -NoProfile -ExecutionPolicy Bypass -File $disp -Mode Confirm -By 'dashboard' | Out-Null }
  if ($req.displayOnly) { exit 0 }
}
if ([bool]$req.displayConfirmRevert) {
  $disp = Join-Path $PSScriptRoot 'PSWDisplay.ps1'
  if (Test-Path -LiteralPath $disp) { & powershell.exe -NoProfile -ExecutionPolicy Bypass -File $disp -Mode Revert -By 'dashboard' | Out-Null }
  if ($req.displayOnly) { exit 0 }
}
if ($null -ne $req.displayState -and [string]$req.displayState -in 'normal', 'keep', 'basic', 'test') {
  Confirm-HealthyGpuCuMode
  $disp = Join-Path $PSScriptRoot 'PSWDisplay.ps1'
  if (Test-Path -LiteralPath $disp) {
    $dArgs = @('-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', $disp, '-Mode', 'Set', '-State', [string]$req.displayState, '-By', 'dashboard')
    if ([bool]$req.displayConfirm) { $dArgs += '-Confirm' }
    if ([bool]$req.displayResetRes) { $dArgs += '-ResetResolution' }
    if ([bool]$req.displayRestart) { $dArgs += '-Restart' }
    & powershell.exe @dArgs | Out-Null
  }
  if ($req.displayOnly) { exit 0 }
}

# 0e. USB Mode (Safe Bulk-Only BOT default, experimental Native UASP opt-in, v1.4-PRE1.4)
if ($req.PSObject.Properties['usbNativeUasp'] -or $req.PSObject.Properties['usbForceBot']) {
  $stDir = 'C:\ProgramData\PSWloader\dashboard'
  if (-not (Test-Path -LiteralPath $stDir)) { New-Item -ItemType Directory -Force -Path $stDir | Out-Null }
  $stFile = Join-Path $stDir 'usbbot-status.json'
  $wantUasp = if ($req.PSObject.Properties['usbNativeUasp']) { [bool]$req.usbNativeUasp } else { -not [bool]$req.usbForceBot }
  $on = -not $wantUasp
  $ok = $true; $reason = 'ok'
  try {
    $pswKey = 'HKLM:\SOFTWARE\PSWloader'
    if (-not (Test-Path -LiteralPath $pswKey)) { New-Item -Path $pswKey -Force | Out-Null }
    New-ItemProperty -Path $pswKey -Name 'UsbNativeUasp' -PropertyType DWord -Value $(if ($wantUasp) { 1 } else { 0 }) -Force | Out-Null
    New-ItemProperty -Path $pswKey -Name 'UsbForceBot' -PropertyType DWord -Value $(if ($on) { 1 } else { 0 }) -Force | Out-Null
    $csUasp = 'HKLM:\SYSTEM\CurrentControlSet\Services\UASPStor'
    $csUsb  = 'HKLM:\SYSTEM\CurrentControlSet\Services\USB'
    $drv    = "$env:SystemRoot\System32\drivers"
    if ($on) {
      if ((Test-Path -LiteralPath "$drv\USBSTOR.SYS") -and -not (Test-Path -LiteralPath "$drv\pswbot.sys")) {
        Copy-Item "$drv\USBSTOR.SYS" "$drv\pswbot.sys" -Force
      }
      if (Test-Path -LiteralPath $csUasp) {
        New-ItemProperty -Path $csUasp -Name 'ImagePath' -PropertyType ExpandString -Value '\SystemRoot\System32\drivers\pswbot.sys' -Force | Out-Null
        Remove-Item -LiteralPath "$csUasp\StartOverride" -Recurse -Force -ErrorAction SilentlyContinue
      }
      $reason = 'BOT safe default'
    } else {
      Remove-ItemProperty -Path $pswKey -Name 'UsbUaspFallback' -ErrorAction SilentlyContinue
      if (-not (Test-Path -LiteralPath $csUsb)) { New-Item -Path $csUsb -Force | Out-Null }
      New-ItemProperty -Path $csUsb -Name 'DisableSelectiveSuspend' -PropertyType DWord -Value 1 -Force | Out-Null
      if (Test-Path -LiteralPath $csUasp) {
        if (-not (Test-Path -LiteralPath "$csUasp\Parameters")) { New-Item -Path "$csUasp\Parameters" -Force | Out-Null }
        New-ItemProperty -Path "$csUasp\Parameters" -Name 'EnableIdlePowerManagement' -PropertyType DWord -Value 0 -Force | Out-Null
        if (Test-Path -LiteralPath "$drv\uaspstor.sys") {
          New-ItemProperty -Path $csUasp -Name 'ImagePath' -PropertyType ExpandString -Value '\SystemRoot\System32\drivers\uaspstor.sys' -Force | Out-Null
          Remove-Item -LiteralPath "$csUasp\StartOverride" -Recurse -Force -ErrorAction SilentlyContinue
        }
      }
      $reason = 'Native UASP opt-in'
    }
  } catch {
    $ok = $false; $reason = $_.Exception.Message
  }
  Set-Content -LiteralPath $stFile -Value (@{ ok = $ok; usbNativeUasp = $wantUasp; usbForceBot = $on; restartNeeded = $true; reason = $reason; appliedAt = (Get-Date).ToString('o') } | ConvertTo-Json -Compress) -Encoding UTF8
  if ($req.usbBotOnly) { exit $(if ($ok) { 0 } else { 1 }) }
}
# v1.5: Efficiency runs the 36 base units - a stored CuMode 40 goes back to 24 (from the next start), whoever asks for Efficiency
if ([string]$req.powerPreset -eq 'efficiency' -and (Get-GpuCuMode) -eq 40) { Set-GpuCuMode 24 }
elseif (-not ($null -ne $req.cuUnlock -and -not [bool]$req.cuUnlock) -and [string]$req.powerPreset -ne 'efficiency') { Confirm-HealthyGpuCuMode }

# 1. Custom fan curve (16 bytes: 8x temp_C [40..95], 8x duty_pct [10..100], last point always 100%)
function Get-FanBackupParams([int]$FanPreset, [int[]]$Temps, [int[]]$Duties) {
  if ($FanPreset -ne 3 -or -not $Temps -or -not $Duties -or $Temps.Count -lt 2 -or $Duties.Count -lt 2) {
    return @{ targetC = 80; minPct = 10 }
  }
  $n = [Math]::Min($Temps.Count, $Duties.Count)
  $minPct = [Math]::Max(10, [Math]::Min(60, [int]$Duties[0]))
  $tc = [int]$Temps[0]
  if ([double]$Duties[0] -lt 32.0) {
    $found = $false
    for ($i = 0; $i -lt ($n - 1); $i++) {
      $d0 = [double]$Duties[$i]; $d1 = [double]$Duties[$i + 1]
      if ($d1 -ge 32.0) {
        $t0 = [double]$Temps[$i]; $t1 = [double]$Temps[$i + 1]
        $f = if ($d1 -gt $d0) { [Math]::Max(0.0, [Math]::Min(1.0, (32.0 - $d0) / ($d1 - $d0))) } else { 0.0 }
        $tc = [int][Math]::Round($t0 + $f * ($t1 - $t0))
        $found = $true; break
      }
    }
    if (-not $found) { $tc = [int]$Temps[$n - 1] }
  }
  return @{ targetC = [Math]::Max(50, [Math]::Min(85, $tc)); minPct = $minPct }
}

function ConvertTo-SanitizedFanCurve([int[]]$Temps, [int[]]$Duties) {
  $n = [Math]::Min(8, [Math]::Min($Temps.Count, $Duties.Count))
  if ($n -lt 2) { return $null }
  $tOut = New-Object System.Collections.Generic.List[int]
  $dOut = New-Object System.Collections.Generic.List[int]
  $prevT = 35; $prevD = 10
  for ($i = 0; $i -lt $n; $i++) {
    $tc = [Math]::Max($prevT, [Math]::Min(95, [int]$Temps[$i])); $prevT = $tc
    $dc = [Math]::Max($prevD, [Math]::Min(100, [int]$Duties[$i])); $prevD = $dc
    [void]$tOut.Add($tc); [void]$dOut.Add($dc)
  }
  $dOut[$dOut.Count - 1] = 100
  return @{ temps = @($tOut.ToArray()); duties = @($dOut.ToArray()) }
}

$effTemps = $null; $effDuties = $null
if ($null -ne $req.customTemps -and @($req.customTemps).Count -ge 2 -and $null -ne $req.customDuties -and @($req.customDuties).Count -ge 2) {
  $san = ConvertTo-SanitizedFanCurve @($req.customTemps | ForEach-Object { [int]$_ }) @($req.customDuties | ForEach-Object { [int]$_ })
  if ($san) { $effTemps = $san.temps; $effDuties = $san.duties }
}

if ($null -ne $req.customCurve -and @($req.customCurve).Count -eq 16) {
  $bytes = New-Object byte[] 16
  $prevT = 40; $prevD = 10
  for ($i = 0; $i -lt 8; $i++) {
    $tc = [Math]::Max($prevT, [Math]::Min(95, [int]$req.customCurve[$i])); $prevT = $tc
    $dc = [Math]::Max($prevD, [Math]::Min(100, [int]$req.customCurve[$i + 8])); $prevD = $dc
    $bytes[$i] = [byte]$tc; $bytes[$i + 8] = [byte]$dc
  }
  $bytes[15] = 100
  if (Test-Path $pwrKey) { New-ItemProperty -Path $pwrKey -Name 'FanCustomCurve' -PropertyType Binary -Value $bytes -Force | Out-Null }
  if (-not $effTemps) {
    $effTemps = @(0..7 | ForEach-Object { [int]$bytes[$_] })
    $effDuties = @(8..15 | ForEach-Object { [int]$bytes[$_] })
  }
}

# 2. Fan preset (0=Default, 3=Custom; legacy 1/2 normalized to 0) + system-wide UEFI/Reboot backup curve
$fanApplied = $null
$bkApplied = $null
if ($null -ne $req.fanPreset) {
  $fp = if ([int]$req.fanPreset -eq 3) { 3 } else { 0 }
  if (Test-Path $pwrKey) {
    New-ItemProperty -Path $pwrKey -Name 'FanPreset' -PropertyType DWord -Value $fp -Force | Out-Null
    $fanApplied = $fp
  }
  if ($fp -eq 3 -and -not $effTemps -and (Test-Path $pwrKey)) {
    $curBin0 = (Get-ItemProperty -Path $pwrKey -Name 'FanCustomCurve' -EA SilentlyContinue).FanCustomCurve
    if ($curBin0 -and $curBin0.Length -eq 16) {
      $effTemps = @(0..7 | ForEach-Object { [int]$curBin0[$_] })
      $effDuties = @(8..15 | ForEach-Object { [int]$curBin0[$_] })
    }
  }
  $bkApplied = Get-FanBackupParams $fp $effTemps $effDuties
  if (Test-Path $pwrKey) {
    New-ItemProperty -Path $pwrKey -Name 'FanBackupTargetC' -PropertyType DWord -Value ([int]$bkApplied.targetC) -Force | Out-Null
    New-ItemProperty -Path $pwrKey -Name 'FanBackupMinPct'  -PropertyType DWord -Value ([int]$bkApplied.minPct)  -Force | Out-Null
  }
  $uefiT = if ($fp -eq 3) { [int]$bkApplied.targetC } else { 0 }
  $uefiM = if ($fp -eq 3) { [int]$bkApplied.minPct } else { 0 }
  $tm = 'C:\ps5-work\ps5-thermal-manager.ps1'
  if (Test-Path -LiteralPath $tm) {
    try { & powershell.exe -NoProfile -ExecutionPolicy Bypass -File $tm -SetSetting "fantarget=$uefiT,fanmin=$uefiM" | Out-Null } catch { }
  }
}

# 3. Power preset (efficiency | standard | oc)
$pwrApplied = $null
if ($req.powerPreset -in 'efficiency', 'standard', 'oc') {
  $p = [string]$req.powerPreset
  $tm = 'C:\ps5-work\ps5-thermal-manager.ps1'
  if (Test-Path -LiteralPath $tm) {
    # Save preset to PS5UEFI.CFG + guard file (preserve an explicitly chosen fanPreset: Custom or a different fan preset)
    & powershell.exe -NoProfile -ExecutionPolicy Bypass -File $tm -SetPreset $p | Out-Null
    if ($null -ne $fanApplied -and (Test-Path $pwrKey)) {
      New-ItemProperty -Path $pwrKey -Name 'FanPreset' -PropertyType DWord -Value $fanApplied -Force | Out-Null
    }
    # Apply GPU + CPU bridge ceilings immediately so the change is felt live without waiting for reboot (#157)
    $pro = $false; try { $pro = @(Get-CimInstance Win32_VideoController -ErrorAction SilentlyContinue | Where-Object { $_.PNPDeviceID -match 'DEV_13D[AC]' }).Count -gt 0 } catch { }   # same test as the ThermalManager
    $clk = if ($p -eq 'efficiency') { 1600 } elseif ($pro) { 2350 } else { 2230 }
    $cpuBridgeMax = if ($p -eq 'efficiency') { 2400 } else { 3500 }
    if (Test-Path $pwrKey) {
      try {
        New-ItemProperty -Path $pwrKey -Name 'BridgeCpuMaxMhz' -PropertyType DWord -Value $cpuBridgeMax -Force | Out-Null
        New-ItemProperty -Path $pwrKey -Name 'BridgeGpuMaxMhz' -PropertyType DWord -Value $clk -Force | Out-Null
        New-ItemProperty -Path $pwrKey -Name 'CpuBridgePause'  -PropertyType DWord -Value 0 -Force | Out-Null
      } catch { }
    }
    if ($p -in 'standard', 'oc') {
      # Clear stale efficiency/throttled CPU plan caps and Windows 'Best power efficiency' overlay (which would re-clamp CPU to 2400 MHz)
      try {
        $pswSoftKey = 'HKLM:\SOFTWARE\PSWloader'
        if (-not (Test-Path $pswSoftKey)) { New-Item -Path $pswSoftKey -Force | Out-Null }
        Set-ItemProperty -LiteralPath $pswSoftKey -Name UserCpuMaxPercent -Value 100 -Type DWord -ErrorAction SilentlyContinue
        Set-ItemProperty -LiteralPath $pswSoftKey -Name PlanCpuWritten -Value 100 -Type DWord -ErrorAction SilentlyContinue
        foreach ($ac in '/setacvalueindex', '/setdcvalueindex') {
          & powercfg.exe $ac scheme_current sub_processor PROCTHROTTLEMAX 100 2>$null | Out-Null
          & powercfg.exe $ac scheme_current sub_processor PERFBOOSTMODE 4 2>$null | Out-Null
        }
        & powercfg.exe /setactive scheme_current 2>$null | Out-Null
      } catch { }
      try {
        if (-not ('PswOverlayReset' -as [type])) {
          Add-Type -ErrorAction Stop -TypeDefinition @'
using System; using System.Runtime.InteropServices;
public static class PswOverlayReset {
  [DllImport("powrprof.dll")] public static extern uint PowerGetEffectiveOverlayScheme(out Guid g);
  [DllImport("powrprof.dll")] public static extern uint PowerSetActiveOverlayScheme(Guid g);
}
'@
        }
        $ov = [Guid]::Empty
        if ([PswOverlayReset]::PowerGetEffectiveOverlayScheme([ref]$ov) -eq 0 -and $ov -eq [Guid]'961cc777-2547-4f9d-8174-7d86181b8a7a') {
          [void][PswOverlayReset]::PowerSetActiveOverlayScheme([Guid]::Empty)
        }
      } catch { }
    }
    $drv = @('C:\BC250\drivers\ps5pwr\v1.10\ps5pwr.ps1', 'C:\ProgramData\PSWloader\tools\ps5pwr\ps5pwr.ps1') | Where-Object { Test-Path -LiteralPath $_ } | Select-Object -First 1
    if ($drv) {
      try { & powershell.exe -NoProfile -ExecutionPolicy Bypass -File $drv -SetGfxClk $clk | Out-Null } catch { }
    }
    # Restart ThermalManager task so its TargetC / MaxMhz / GuardC adopt the new preset live
    # v1.1: stop the TASK first and wait until it is no longer running - after only killing the process the
    # task still showed "Running" for a moment, Start-ScheduledTask was ignored and the manager stayed off
    try {
      Stop-ScheduledTask -TaskName 'PSW-ThermalManager' -EA SilentlyContinue
      Get-CimInstance Win32_Process -Filter "Name='powershell.exe'" -EA SilentlyContinue |
        Where-Object { $_.CommandLine -match 'ps5-thermal-manager\.ps1' -and $_.CommandLine -notmatch '-SetPreset' } |
        ForEach-Object { Stop-Process -Id $_.ProcessId -Force -EA SilentlyContinue }
      for ($i = 0; $i -lt 20 -and (Get-ScheduledTask -TaskName 'PSW-ThermalManager' -EA SilentlyContinue).State -eq 'Running'; $i++) { Start-Sleep -Milliseconds 250 }
      Start-ScheduledTask -TaskName 'PSW-ThermalManager' -EA SilentlyContinue
    } catch { }
  }
  $pwrApplied = $p
}

# Write confirmed state for Dashboard
try {
  $prevSt = $null; try { if (Test-Path -LiteralPath $stateOut) { $prevSt = Get-Content -LiteralPath $stateOut -Raw -EA Stop | ConvertFrom-Json } } catch { }
  $profsOut = New-Object System.Collections.Generic.List[object]
  $srcProfs = if ($req.PSObject.Properties['fanProfiles']) { @($req.fanProfiles) } elseif ($prevSt -and $prevSt.fanProfiles) { @($prevSt.fanProfiles) } else { @() }
  foreach ($pr in $srcProfs) {
    if ($profsOut.Count -ge 5) { break }
    if (-not $pr -or -not $pr.id -or -not $pr.temps -or -not $pr.duties) { continue }
    $pid0 = ([string]$pr.id).Trim()
    if (-not $pid0 -or $pid0 -eq 'default') { continue }
    $pnm = ([string]$pr.name).Trim(); if (-not $pnm) { $pnm = "Profile $($profsOut.Count + 1)" }; if ($pnm.Length -gt 20) { $pnm = $pnm.Substring(0, 20).Trim() }
    $sanP = ConvertTo-SanitizedFanCurve @($pr.temps | ForEach-Object { [int]$_ }) @($pr.duties | ForEach-Object { [int]$_ })
    if (-not $sanP) { continue }
    [void]$profsOut.Add([ordered]@{ id = $pid0; name = $pnm; temps = $sanP.temps; duties = $sanP.duties })
  }
  $curFan = if (Test-Path $pwrKey) { (Get-ItemProperty $pwrKey -Name 'FanPreset' -EA SilentlyContinue).FanPreset } else { 0 }
  $normFan = if ($null -ne $curFan -and [int]$curFan -eq 3) { 3 } else { 0 }
  $curBin = if (Test-Path $pwrKey) { (Get-ItemProperty $pwrKey -Name 'FanCustomCurve' -EA SilentlyContinue).FanCustomCurve } else { $null }
  $actId = if ($req.PSObject.Properties['activeFanProfileId'] -and [string]$req.activeFanProfileId) { [string]$req.activeFanProfileId } elseif ($prevSt -and $prevSt.activeFanProfileId) { [string]$prevSt.activeFanProfileId } else { 'default' }
  if ($normFan -ne 3) { $actId = 'default' }
  elseif (-not @($profsOut | Where-Object { $_.id -eq $actId }).Count -and $profsOut.Count -gt 0) { $actId = $profsOut[0].id }
  if (-not $bkApplied) {
    $btReg = if (Test-Path $pwrKey) { (Get-ItemProperty -Path $pwrKey -Name 'FanBackupTargetC' -EA SilentlyContinue).FanBackupTargetC } else { 80 }
    $bmReg = if (Test-Path $pwrKey) { (Get-ItemProperty -Path $pwrKey -Name 'FanBackupMinPct'  -EA SilentlyContinue).FanBackupMinPct  } else { 10 }
    $bkApplied = @{ targetC = $(if ($null -ne $btReg) { [int]$btReg } else { 80 }); minPct = $(if ($null -ne $bmReg) { [int]$bmReg } else { 10 }) }
  }
  $st = [ordered]@{
    powerPreset        = $(if ($pwrApplied) { $pwrApplied } else { [string]$req.powerPreset })
    fanPreset          = $normFan
    activeFanProfileId = $actId
    fanProfiles        = @($profsOut.ToArray())
    fanBackupTargetC   = [int]$bkApplied.targetC
    fanBackupMinPct    = [int]$bkApplied.minPct
    customCurve        = $(if ($curBin -and $curBin.Length -eq 16) { @($curBin | ForEach-Object { [int]$_ }) } else { $null })
    customTemps        = $(if ($effTemps) { @($effTemps) } elseif ($prevSt -and $prevSt.customTemps) { @($prevSt.customTemps | ForEach-Object { [int]$_ }) } else { $null })
    customDuties       = $(if ($effDuties) { @($effDuties) } elseif ($prevSt -and $prevSt.customDuties) { @($prevSt.customDuties | ForEach-Object { [int]$_ }) } else { $null })
    ledColor           = $(try { @('blue', 'white', 'amber', 'ice', 'mix')[[int](Get-ItemProperty "$pwrKey\Led" -Name Color -ErrorAction Stop).Color] } catch { $null })
    ledBrightness      = $(try { [int](Get-ItemProperty "$pwrKey\Led" -Name Brightness -ErrorAction Stop).Brightness } catch { $null })
    appliedAt          = (Get-Date).ToString('o')
  }
  $dir = Split-Path -Parent $stateOut; if (-not (Test-Path $dir)) { New-Item -ItemType Directory -Force $dir | Out-Null }
  Set-Content -LiteralPath $stateOut -Value ($st | ConvertTo-Json -Depth 5 -Compress) -Encoding UTF8
} catch { }
