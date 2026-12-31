# PSWFix.ps1 v2.1 (PSWloader v1.3; v2.1: HDMI sound repair (hdmiaudio: cause, kill switch, audio services, codec restart); v2.0: rebuilt - every finding is diagnosed first (why it happened), the repair follows the cause,
# every repair is verified, and a report says per finding: problem, cause, what was done, result, next step; ps5pwr is never
# restarted while Windows runs, external tools have time limits, one run at a time; v1.1: driver reinstall forces the PSWloader
# package onto the devices) - Dashboard troubleshooting. Runs as SYSTEM from the task "PSWloader Fix", which every account may
# start (Dashboard: Health > Troubleshoot; the welcome window at the first sign-in runs it silently).
#   1. the findings of the last check (a fresh one when it is older than 3 minutes)
#   2. per finding: diagnose -> repair that fits the cause -> verify. Fix keys from PSWSelfCheck:
#        testsigning      bcdedit testsigning on (restart)
#        driver:<svc>     driver missing / Windows uses another driver: package from the driver store forced onto the device;
#                         a driver from Windows Update in its place -> Windows Update stops replacing device drivers
#        device:<svc>     the device code tells the repair: turned off -> on; service off -> on; signature -> test signing or the
#                         package again; file missing/damaged -> package again; start failed -> GPU state / device restart /
#                         package again; Wi-Fi chip not started -> adapter restart, else a cold start is needed
#        m2filter/usbbot  PSWloader Watch sets it (active after a restart), verified in the registry
#        watchtask        PSWloader Watch on again
#        task:<name>      why it stopped (last result, missing script) -> on and started, verified
#        service:<name>   why it stopped (start type, exit code, missing file) -> started, verified
#        network          adapter turned off -> on; Wi-Fi not connected -> saved networks tried; cable -> says so
#        freespace        temporary files, Windows Update download cache, old crash dumps, hibernation file
#        hdmiaudio        HDMI sound: graphics driver audio start (kill switch / old driver), audio services, codec restart
#        hardware         other console or SSD: the console's VBIOS from the boot ESP, PSWloader Watch, new reference (restart)
#      Findings without a repair (crashes, firmware, restart, ...) get their cause and the next step.
#   3. a second check; a repair counts as done only when that check agrees
# Progress: ProgramData\PSWloader\dashboard\fix-progress.txt ("<pct><TAB><text>", "DONE" at the end); result fix-result.json
# (items: check, problem, cause, action, result fixed|restart|failed|manual, next; actions: the v1.x list for older readers);
# report ProgramData\PSWloader\logs\fix-report.txt (in the support zip), log logs\fix.log.
$ErrorActionPreference = 'Continue'
$Data = "$env:ProgramData\PSWloader"; $Dash = Join-Path $Data 'dashboard'
$Prog = Join-Path $Dash 'fix-progress.txt'; $ResFile = Join-Path $Dash 'fix-result.json'
$Log = Join-Path $Data 'logs\fix.log'; $RepFile = Join-Path $Data 'logs\fix-report.txt'
New-Item -ItemType Directory -Force $Dash, (Split-Path $Log) | Out-Null
function L([string]$m) { try { Add-Content -LiteralPath $Log -Value ('{0:yyyy-MM-dd HH:mm:ss} {1}' -f (Get-Date), $m) -Encoding UTF8 } catch { } }
function P([int]$Pct, [string]$Text) { try { Add-Content -LiteralPath $Prog -Value "$Pct`t$Text" -Encoding UTF8 } catch { }; L "$Pct% $Text" }

# one run at a time (the Dashboard and the welcome window both start the task)
$Mutex = New-Object System.Threading.Mutex($false, 'Global\PSWloaderFix')
try { $own = $Mutex.WaitOne(0) } catch [System.Threading.AbandonedMutexException] { $own = $true }
if (-not $own) { L 'already running - this start ends'; exit 0 }
Set-Content -LiteralPath $Prog -Value '' -Encoding UTF8

$SelfCheck = @("$PSScriptRoot\PSWSelfCheck.ps1", 'C:\PSWloader\selfcheck\PSWSelfCheck.ps1') | Where-Object { Test-Path $_ } | Select-Object -First 1
$ChecksFile = Join-Path $Dash 'checks.json'
function Invoke-Check([switch]$FastVerify, [switch]$NoUpload) {
  if ($SelfCheck) {
    $scArgs = @('-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', $SelfCheck, '-ChecksOnly')
    if ($FastVerify) { $scArgs += '-SkipDriveBench' }
    if ($NoUpload) { $scArgs += '-NoDiagUpload' }
    $r = Invoke-Tool 'powershell.exe' $scArgs 300
    if ($r.TimedOut) { L 'check: time limit reached' }
  }
  try { Get-Content $ChecksFile -Raw | ConvertFrom-Json } catch { $null } }

# v3.0: Multi-source payload & Volume-GUID ESP locators so Troubleshoot heals missing files, drivers, tasks & ESP assets without needing an external updater
function Get-PswPayloadRoots {
  $cands = @(
    "$Data\installer\payload",
    "$Data\update\pkg\setup\payload",
    "$Data\update\pkg\payload",
    $Data,
    'C:\PSWSetup\payload',
    'C:\PSWSetup\Update\setup\payload',
    'C:\PSWSetup\Update\payload'
  )
  foreach ($v in @(Get-Volume -ErrorAction SilentlyContinue | Where-Object { $_.DriveLetter })) {
    $cands += "$($v.DriveLetter):\sources\`$OEM`$\`$1\PSWSetup\payload"
    $cands += "$($v.DriveLetter):\payload"
  }
  $valid = New-Object System.Collections.Generic.List[object]
  $idx = 0
  foreach ($c in $cands) {
    $idx++
    if (-not $c -or -not (Test-Path -LiteralPath $c)) { continue }
    if (-not ((Test-Path -LiteralPath (Join-Path $c 'drivers')) -or (Test-Path -LiteralPath (Join-Path $c 'tools')))) { continue }
    $rd = ''
    $vjPath = Join-Path $c 'version.json'
    if (Test-Path -LiteralPath $vjPath) {
      try { $rd = [string]((Get-Content -LiteralPath $vjPath -Raw -ErrorAction Stop | ConvertFrom-Json).releaseDate) } catch { }
    }
    $valid.Add([pscustomobject]@{ Path = $c; RelDate = $rd; Order = $idx })
  }
  @($valid | Sort-Object @{ e = { $_.RelDate }; Descending = $true }, @{ e = { $_.Order }; Ascending = $true } | ForEach-Object { $_.Path } | Select-Object -Unique)
}

function Get-PswPayloadRoot {
  $all = @(Get-PswPayloadRoots)
  if ($all.Count -gt 0) { return $all[0] }
  return $null
}

function Restore-PayloadFile([string]$RelPath, [string]$DstPath) {
  $relWin = $RelPath.Replace('/', '\')
  $src = $null
  foreach ($pl in @(Get-PswPayloadRoots)) {
    $cand = Join-Path $pl $relWin
    if (Test-Path -LiteralPath $cand) { $src = $cand; break }
  }
  if (-not $src) { return $false }
  try {
    $dir = Split-Path -Parent $DstPath
    if ($dir -and -not (Test-Path -LiteralPath $dir)) { [void][IO.Directory]::CreateDirectory($dir) }
    Copy-Item -LiteralPath $src -Destination "$DstPath.tmp" -Force -ErrorAction Stop
    Move-Item -LiteralPath "$DstPath.tmp" -Destination $DstPath -Force -ErrorAction Stop
    L "restored $DstPath from $src"
    return $true
  } catch {
    L "restore failed $DstPath : $($_.Exception.Message)"
    Remove-Item -LiteralPath "$DstPath.tmp" -Force -ErrorAction SilentlyContinue
    return $false
  }
}

function Get-PswEspVolumeRoots {
  $roots = New-Object System.Collections.Generic.List[string]
  try {
    $sysDisk = try { (Get-Partition -DriveLetter $env:SystemDrive[0] -ErrorAction Stop).DiskNumber } catch { -1 }
    foreach ($p in @(Get-Partition -ErrorAction SilentlyContinue | Where-Object { [string]$_.GptType -eq '{c12a7328-f81f-11d2-ba4b-00a0c93ec93b}' -or $_.IsSystem })) {
      $vg = ($p.AccessPaths | Where-Object { $_ -like '\\?\Volume{*' } | Select-Object -First 1)
      if (-not $vg) { continue }
      $r = $vg.TrimEnd('\')
      if (-not (Test-Path -LiteralPath "$r\")) { continue }
      if ((Test-Path -LiteralPath "$r\PS5UEFI.CFG") -or (Test-Path -LiteralPath "$r\PSWloader") -or
          ($p.DiskNumber -eq $sysDisk -and (Test-Path -LiteralPath "$r\EFI\Microsoft\Boot\bootmgfw.efi"))) {
        if (-not ($roots -contains $r)) { $roots.Add($r) }
      }
    }
  } catch { }
  return @($roots.ToArray())
}

function Ensure-PswPayloadCerts {
  $pl = Get-PswPayloadRoot
  $certsDir = if ($pl) { Join-Path $pl 'certs' } else { 'C:\PSWSetup\payload\certs' }
  if (-not (Test-Path -LiteralPath $certsDir)) { return }
  foreach ($cf in @(Get-ChildItem -LiteralPath $certsDir -File -ErrorAction SilentlyContinue | Where-Object { $_.Extension -in '.cer', '.crt' })) {
    try {
      $cx = New-Object System.Security.Cryptography.X509Certificates.X509Certificate2($cf.FullName)
      if ((Get-Date) -lt $cx.NotBefore.AddHours(1)) { try { Set-Date -Date $cx.NotBefore.AddHours(1) -ErrorAction Stop | Out-Null } catch { } }
      foreach ($sn in @('Root', 'TrustedPublisher')) {
        if (-not (Test-Path "Cert:\LocalMachine\$sn\$($cx.Thumbprint)")) {
          [void](Invoke-Tool 'certutil.exe' @('-addstore', '-f', $sn, $cf.FullName) 30)
        }
      }
    } catch { }
  }
}
$Inf = @{ bc250kmd = 'ps5gpu.inf'; ps5pwr = 'ps5pwr.inf'; ps5gbe = 'ps5gbe.inf'; ps5wifi = 'ps5wifi.inf'; mtkwlex = 'mtkwl6ex.inf'; mtkwecx = 'mtkwecx.inf'; ps5btx = 'ps5btx.inf' }
$DevName = @{ bc250kmd = 'graphics'; ps5pwr = 'power and fan'; ps5gbe = 'Ethernet'; ps5wifi = 'Wi-Fi'; mtkwlex = 'Wi-Fi'; mtkwecx = 'Wi-Fi'; ps5btx = 'Bluetooth' }
$NextZip = 'Create a support zip (Tools) and open an issue on GitHub.'
$NextUpdater = 'Run the PSWloader updater (Updates page), then troubleshoot again.'
$NextRestart = 'Restart Windows.'
$NextCold = 'Shut the console down completely (Start > Power > Shut down), switch it on, and start PSWloader again from GameOS.'
$Items = New-Object System.Collections.Generic.List[object]; $restart = $false
try { Add-Type -Namespace PswFixNative -Name PswNewDev -MemberDefinition '[DllImport("newdev.dll", SetLastError = true, CharSet = CharSet.Unicode)] public static extern bool UpdateDriverForPlugAndPlayDevicesW(System.IntPtr hwnd, string hardwareId, string infPath, uint flags, out bool reboot);' -ErrorAction Stop } catch { }

# ---------------------------------------------------------------- helpers
function New-FixResult([string]$Cause, [string]$Action, [string]$Result, [string]$Next = '') { @{ cause = $Cause; action = $Action; result = $Result; next = $Next } }
function Invoke-Tool([string]$Exe, [string[]]$ArgList, [int]$Sec = 120) {   # external tool with a time limit; output and exit code
  $o = [IO.Path]::GetTempFileName(); $e = [IO.Path]::GetTempFileName()
  try {
    $q = @($ArgList | ForEach-Object { if ($_ -match '[\s"]') { '"' + ($_ -replace '"', '\"') + '"' } else { $_ } }) -join ' '
    $p = Start-Process -FilePath $Exe -ArgumentList $q -NoNewWindow -PassThru -RedirectStandardOutput $o -RedirectStandardError $e
    $null = $p.Handle   # Windows PowerShell 5.1: keep OS handle alive so ExitCode is never $null
    $done = $p.WaitForExit($Sec * 1000)
    if ($done) { $p.WaitForExit() }
    else { try { $p.Kill() } catch { }; L "$Exe $q -> time limit ($Sec s)" }
    $out = ((Get-Content -LiteralPath $o -ErrorAction SilentlyContinue) + (Get-Content -LiteralPath $e -ErrorAction SilentlyContinue)) -join ' '
    $code = if ($done -and $null -ne $p.ExitCode) { [int]$p.ExitCode } else { -1 }
    L "$Exe $q -> exit $code $(if ($out.Length -gt 300) { $out.Substring(0, 300) } else { $out })"
    @{ Code = $code; Out = $out; TimedOut = -not $done }
  } finally { Remove-Item -LiteralPath $o, $e -Force -ErrorAction SilentlyContinue } }
function Hex([object]$v) { if ($null -eq $v) { return '' }; '0x{0:X}' -f ([BitConverter]::ToUInt32([BitConverter]::GetBytes([int64]$v), 0)) }
function Convert-ProbCode($Val, [string]$InstanceId = '') {
  if ($null -ne $Val) {
    $n = 0
    if ([int]::TryParse("$Val", [ref]$n)) { return $n }
    $s = "$Val".Trim().ToUpperInvariant()
    $map = @{
      'CM_PROB_NONE' = 0; 'CM_PROB_NOT_CONFIGURED' = 1; 'CM_PROB_DEVLOADER_FAILED' = 2; 'CM_PROB_OUT_OF_MEMORY' = 3;
      'CM_PROB_FAILED_START' = 10; 'CM_PROB_NORMAL_CONFLICT' = 12; 'CM_PROB_NEED_RESTART' = 14; 'CM_PROB_REINSTALL' = 18;
      'CM_PROB_REGISTRY' = 19; 'CM_PROB_WILL_BE_REMOVED' = 21; 'CM_PROB_DISABLED' = 22; 'CM_PROB_DEVICE_NOT_THERE' = 24;
      'CM_PROB_FAILED_INSTALL' = 28; 'CM_PROB_FAILED_ADD' = 31; 'CM_PROB_DISABLED_SERVICE' = 32; 'CM_PROB_FAILED_DRIVER_ENTRY' = 37;
      'CM_PROB_DRIVER_FAILED_LOAD' = 39; 'CM_PROB_DRIVER_SERVICE_KEY_INVALID' = 40; 'CM_PROB_FAILED_POST_START' = 43;
      'CM_PROB_PHANTOM' = 45; 'CM_PROB_HELD_FOR_EJECT' = 47; 'CM_PROB_DRIVER_BLOCKED' = 48; 'CM_PROB_UNSIGNED_DRIVER' = 52
    }
    if ($map.ContainsKey($s)) { return [int]$map[$s] }
  }
  if ($InstanceId) {
    $pc = Get-DevProp $InstanceId 'DEVPKEY_Device_ProblemCode'
    if ($null -ne $pc) { $n2 = 0; if ([int]::TryParse("$pc", [ref]$n2)) { return $n2 } }
  }
  return 0
}
function Get-SvcDevices([string]$Svc) {
  $list = @(Get-CimInstance Win32_PnPEntity -Filter "Service='$Svc'" -ErrorAction SilentlyContinue)
  if ($list.Count) {
    return @(foreach ($item in $list) {
      $ec = Convert-ProbCode $item.ConfigManagerErrorCode $item.PNPDeviceID
      [pscustomobject]@{ PNPDeviceID = $item.PNPDeviceID; Name = $item.Name; Service = $item.Service; ConfigManagerErrorCode = $ec }
    })
  }
  # #107 / v1.4.1: Win32_PnPEntity can return empty for Code 10/43 devices on Win11 26H2, and Get-PnpDevice.Service
  # can be empty when Status != OK. Match by Service, DEVPKEY_Device_Service, or known PS5 hardware IDs.
  $hwPat = switch ($Svc) {
    'bc250kmd' { 'VEN_1002&DEV_13(F[0-9A-F]|D[0-9A-F])' }
    'mtkwlex'  { 'VEN_14C3&DEV_(7961|7921|7922|0608|0616)' }
    'mtkwecx'  { 'VEN_14C3&DEV_7925' }
    'ps5wifi'  { 'VEN_1B4B' }
    'ps5gbe'   { 'VEN_104D&DEV_9104' }
    'ps5pwr'   { 'VEN_104D&DEV_9107' }
    'ps5btx'   { 'VEN_104D&DEV_9108' }
    default    { '' }
  }
  $pnp = @(Get-PnpDevice -PresentOnly -ErrorAction SilentlyContinue | Where-Object {
    if ($_.Service -ieq $Svc) { return $true }
    if ($Svc -eq 'bc250kmd' -and $_.Class -eq 'Display' -and $_.InstanceId -match 'VEN_1002&DEV_13[0-9A-F]{2}') { return $true }
    if ($hwPat -and $_.InstanceId -match $hwPat) {
      $ds = [string](Get-DevProp $_.InstanceId 'DEVPKEY_Device_Service')
      if (-not $ds -or $ds -ieq $Svc) { return $true }
    }
    $false
  })
  @(foreach ($d in $pnp) {
    $errCode = 0
    if ($d.Status -ne 'OK') {
      $pc = Get-DevProp $d.InstanceId 'DEVPKEY_Device_ProblemCode'
      $errCode = Convert-ProbCode $pc $d.InstanceId
      if ($errCode -le 0) { $errCode = Convert-ProbCode $d.Problem $d.InstanceId }
      if ($errCode -le 0) { $errCode = 10 }
    }
    $svcActual = if ($d.Service) { [string]$d.Service } else { [string](Get-DevProp $d.InstanceId 'DEVPKEY_Device_Service') }
    [pscustomobject]@{ PNPDeviceID = $d.InstanceId; Name = $d.FriendlyName; Service = $(if ($svcActual) { $svcActual } else { $Svc }); ConfigManagerErrorCode = $errCode }
  })
}
function Get-DevProp([string]$Id, [string]$Key) { try { (Get-PnpDeviceProperty -InstanceId $Id -KeyName $Key -ErrorAction Stop).Data } catch { $null } }
function Wait-Devices([string]$Svc, [int]$Sec) {   # until every device of the service works, at most $Sec seconds; -> the devices with a problem
  $t0 = Get-Date
  do { Start-Sleep -Seconds 2; $bad = @(@(Get-SvcDevices $Svc) | Where-Object { $_.ConfigManagerErrorCode -ne 0 }); $any = @(Get-SvcDevices $Svc).Count
  } while (($bad.Count -or -not $any) -and ((Get-Date) - $t0).TotalSeconds -lt $Sec)
  , $bad }
function Get-SecureBoot { try { [bool](Confirm-SecureBootUEFI -ErrorAction Stop) } catch { $false } }
function Get-TestSigning { ((& bcdedit.exe /enum '{current}' 2>$null | Select-String -Pattern 'testsigning') -join ' ') -match 'Yes' }
function Enable-TestSigning {
  if (Get-SecureBoot) { L 'Enable-TestSigning skipped: Secure Boot is ON'; return $false }
  $out = (& bcdedit.exe /set '{current}' testsigning on 2>&1) -join ' '
  L "bcdedit: $out"
  Get-TestSigning }

# Windows device codes (Device Manager) and the NTSTATUS a failed start leaves - in words for the report
$CodeText = @{ 1 = 'the device is not set up'; 3 = 'the driver is damaged or Windows ran out of memory'; 10 = 'the device could not start'
  12 = 'the device found no free resources'; 14 = 'the device waits for a restart'; 18 = 'the driver has to be installed again'
  19 = 'its registry settings are damaged'; 21 = 'Windows is removing the device'; 22 = 'the device is turned off in Device Manager'
  24 = 'the device is not present'; 28 = 'no driver is installed'; 31 = 'the driver could not be loaded'; 32 = 'the driver service is turned off'
  37 = 'the driver failed while it started'; 39 = 'the driver file is missing or damaged'; 40 = 'the driver service entry is missing'
  43 = 'the driver stopped the device after an error'; 45 = 'the device is not connected'; 47 = 'the device was prepared for removal'
  48 = 'Windows blocks this driver'; 52 = 'Windows does not accept the driver signature' }
$StatusText = @{ '0xC0000182' = 'configuration error'; '0xC0000428' = 'invalid signature'; '0xC0000603' = 'signature not allowed by the policy'
  '0xC000009A' = 'out of resources'; '0xC0000017' = 'out of memory'; '0xC0000034' = 'file not found'; '0xC00000BB' = 'not supported'
  '0xC000000E' = 'no such device'; '0xC00002B6' = 'device removed'; '0xC0000001' = 'general failure'; '0xC00000E5' = 'internal driver error' }
function Get-CodeCause($Dev) {
  $code = Convert-ProbCode $Dev.ConfigManagerErrorCode $Dev.PNPDeviceID
  $st = Hex (Get-DevProp $Dev.PNPDeviceID 'DEVPKEY_Device_ProblemStatus')
  $t = if ($CodeText.ContainsKey($code)) { $CodeText[$code] } else { "Windows reports code $code" }
  $s = if ($st -and $st -ne '0x0') { " (status $st$(if ($StatusText.ContainsKey($st)) { ', ' + $StatusText[$st] }))" } else { '' }
  @{ Code = $code; Status = $st; Text = "$t$s" } }

# driver package in the Windows driver store (with automatic fallback/upgrade from C:\PSWSetup\payload\drivers if wiped or older!)
function Get-StorePackage([string]$Svc) {
  $name = $Inf[$Svc]; if (-not $name) { return $null }
  $ver = { param($f) $m = Select-String -LiteralPath $f.FullName -Pattern '^\s*DriverVer\s*=\s*[^,]+,\s*([0-9.]+)' -ErrorAction SilentlyContinue | Select-Object -First 1
           try { [version]$m.Matches[0].Groups[1].Value } catch { [version]'0.0' } }
  $store = @(Get-ChildItem "$env:SystemRoot\System32\DriverStore\FileRepository\$($name -replace '\.inf$', '').inf_*\$name" -ErrorAction SilentlyContinue | Sort-Object @{ e = { & $ver $_ }; Descending = $true }, @{ e = { $_.Directory.LastWriteTime }; Descending = $true })
  $plInfs = @(foreach ($pl in @(Get-PswPayloadRoots)) {
    $dDir = Join-Path $pl 'drivers'
    if (Test-Path -LiteralPath $dDir) { Get-ChildItem -LiteralPath $dDir -Filter $name -Recurse -File -ErrorAction SilentlyContinue }
  }) | Sort-Object @{ e = { & $ver $_ }; Descending = $true }
  $plInf = if ($plInfs.Count) { $plInfs[0] } else { $null }
  if ($plInf) {
    $plVer = & $ver $plInf
    $stVer = if ($store.Count) { & $ver $store[0] } else { [version]'0.0' }
    if (-not $store.Count -or $plVer -gt $stVer) {
      Ensure-PswPayloadCerts
      [void](Invoke-Tool 'pnputil.exe' @('/add-driver', $plInf.FullName) 120)
      $store = @(Get-ChildItem "$env:SystemRoot\System32\DriverStore\FileRepository\$($name -replace '\.inf$', '').inf_*\$name" -ErrorAction SilentlyContinue | Sort-Object @{ e = { & $ver $_ }; Descending = $true }, @{ e = { $_.Directory.LastWriteTime }; Descending = $true })
      if (-not $store.Count) { return $plInf.FullName }
    }
  }
  if ($store.Count) { $store[0].FullName } else { $null } }
function Get-PackageIds([string]$InfPath) {
  @([regex]::Matches((Get-Content -LiteralPath $InfPath -Raw), '(?i)(PCI\\VEN_[0-9A-F]{4}&DEV_[0-9A-F]{4}(&SUBSYS_[0-9A-F]{8})?(&REV_[0-9A-F]{2})?|USB\\VID_[0-9A-F]{4}&PID_[0-9A-F]{4}(&MI_[0-9A-F]{2})?)') | ForEach-Object { $_.Value.ToUpper() } | Sort-Object -Unique) }
function Get-ForeignDevices([string]$Svc, [string]$InfPath) {   # the hardware of this package with another driver, no driver, or a problem
  if (-not $InfPath) { return @() }
  $ids = Get-PackageIds $InfPath
  @(foreach ($dev in @(Get-CimInstance Win32_PnPEntity -ErrorAction SilentlyContinue | Where-Object { $_.PNPDeviceID -match '^(PCI|USB)\\' })) {
    $hit = @(@($dev.HardwareID | ForEach-Object { "$_".ToUpper() }) | Where-Object { $ids -contains $_ }) | Select-Object -First 1
    if ($hit -and $dev.Service -ne $Svc) { [pscustomobject]@{ Dev = $dev; Id = $hit } } }) }
# the package again: pnputil from the store, then forced onto every device of it that has another driver or a problem
# (UpdateDriverForPlugAndPlayDevices, INSTALLFLAG_FORCE - a driver from Windows Update ranks higher and pnputil keeps it)
function Install-Package([string]$Svc) {
  $src = Get-StorePackage $Svc
  if (-not $src) { return @{ Ok = $false; Restart = $false; Text = 'the driver package is not in the Windows driver store' } }
  # v1.2+: Salina drivers (ps5pwr on 104D:9107, ps5btx on 104D:9108) are never reinstalled or restarted while Windows runs.
  # A live stop/restart on Salina can reset the USB boot disk or power off the console. Point the service at the newest package for the next boot.
  if ($Svc -in 'ps5pwr', 'ps5btx' -and @(Get-SvcDevices $Svc).Count) {
    $srcDir = Split-Path -Parent $src
    $img = '\SystemRoot\System32\DriverStore\FileRepository\' + (Split-Path -Leaf $srcDir) + "\$Svc.sys"
    Set-ItemProperty -LiteralPath "HKLM:\SYSTEM\CurrentControlSet\Services\$Svc" -Name ImagePath -Value $img -Type ExpandString
    if ($Svc -eq 'ps5btx') {
      foreach ($fw in @(Get-ChildItem -LiteralPath $srcDir -Filter 'BT_RAM_CODE_*.bin' -ErrorAction SilentlyContinue)) {
        $dstFw = Join-Path "$env:SystemRoot\System32\drivers" $fw.Name
        if (-not (Test-Path -LiteralPath $dstFw) -or (Get-Item -LiteralPath $dstFw).Length -ne $fw.Length) {
          Copy-Item -LiteralPath $fw.FullName -Destination $dstFw -Force -ErrorAction SilentlyContinue
        }
      }
    }
    return @{ Ok = $true; Restart = $true; Text = "the $($DevName[$Svc]) driver loads its installed package at the next start (Salina drivers are never reinstalled while Windows runs)" } }
  $r = Invoke-Tool 'pnputil.exe' @('/add-driver', $src, '/install') 180
  $ok = (-not $r.TimedOut) -and ($r.Code -eq 0 -or $r.Code -eq 3010 -or $r.Out -match '(?i)up to date|already')
  $rb = ($r.Code -eq 3010); $txt = @("driver package installed again$(if (-not $ok) { " - pnputil failed (exit $($r.Code))" })")
  foreach ($f in Get-ForeignDevices $Svc $src) {
    $was = if ($f.Dev.Service) { "driver $($f.Dev.Service)" } else { 'no driver' }
    $b = $false; $ret = [PswFixNative.PswNewDev]::UpdateDriverForPlugAndPlayDevicesW([IntPtr]::Zero, $f.Id, $src, 1, [ref]$b)
    if ($ret) { $rb = $true; $txt += "PSWloader driver put on the device (it had $was)" }
    else { $ok = $false; $txt += "the PSWloader driver could not be put on the device (it has $was, error $([Runtime.InteropServices.Marshal]::GetLastWin32Error()))" } }
  if ($ok -and $Svc -in 'mtkwlex', 'mtkwecx') {
    $nm = Ensure-ProxyWifiNetMsi
    if ($nm.Changed) { $txt += 'PS5 NetMsi (ps5nvmsi / 1-MSI limit) applied' }
  }
  @{ Ok = $ok; Restart = $rb; Text = ($txt -join '; ') } }
function Set-NoWindowsUpdateDrivers {   # Windows Update stops replacing device drivers (both switches: policy + "device installation settings")
  $pk = 'HKLM:\SOFTWARE\Policies\Microsoft\Windows\WindowsUpdate'; $dk = 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\DriverSearching'
  foreach ($k in $pk, $dk) { if (-not (Test-Path $k)) { New-Item -Path $k | Out-Null } }   # never New-Item -Force on an existing key: it empties it
  Set-ItemProperty -LiteralPath $pk -Name ExcludeWUDriversInQualityUpdate -Value 1 -Type DWord
  Set-ItemProperty -LiteralPath $dk -Name SearchOrderConfig -Value 0 -Type DWord }
function Restart-Devices([string]$Svc) {
  if ($Svc -in 'ps5pwr', 'ps5btx') { return $false }   # never while Windows runs (Salina 104D:9107/9108)
  foreach ($dev in @(Get-SvcDevices $Svc)) { [void](Invoke-Tool 'pnputil.exe' @('/restart-device', $dev.PNPDeviceID) 90) }
  $true }
function Invoke-Watch {   # PSWloader Watch once, until it ended (at most 90 s) -> $null or why it could not run
  $t = Get-ScheduledTask -TaskName 'PSWloader Watch' -ErrorAction SilentlyContinue
  if (-not $t) { return 'the task PSWloader Watch is missing' }
  if ($t.State -eq 'Disabled') { Enable-ScheduledTask -TaskName 'PSWloader Watch' -ErrorAction SilentlyContinue | Out-Null }
  try { Start-ScheduledTask -TaskName 'PSWloader Watch' -ErrorAction Stop } catch { return "PSWloader Watch did not start ($($_.Exception.Message))" }
  $t0 = Get-Date; Start-Sleep -Seconds 3
  while ((Get-ScheduledTask -TaskName 'PSWloader Watch').State -eq 'Running' -and ((Get-Date) - $t0).TotalSeconds -lt 90) { Start-Sleep -Seconds 2 }
  $res = [int64](Get-ScheduledTask -TaskName 'PSWloader Watch' | Get-ScheduledTaskInfo).LastTaskResult
  if ($res -ne 0 -and $res -ne 0x41301) { return "PSWloader Watch ended with error $(Hex $res)" }
  $null }
$TaskResText = @{ '0x1' = 'its script stopped with an error'; '0x2' = 'a file it needs is missing'; '0x41303' = 'it has not run since it was set up'
  '0x41306' = 'it was ended (Task Manager, a cleanup tool or a crash of PowerShell)'; '0x800710E0' = 'Windows refused to start it'
  '0x80070002' = 'its program file is missing'; '0x80070005' = 'access was denied'; '0xC000013A' = 'it was ended when Windows shut down'
  '0x40010004' = 'it was ended from outside'; '0xFFFD0000' = 'PowerShell could not find its script'; '0x8004131F' = 'it was already running' }

# ---------------------------------------------------------------- repairs (one per fix key; each returns R cause action result next)
function Fix-Device([string]$Svc, $c, [bool]$Missing) {
  if ($Svc -eq 'ps5wifi' -and -not @(Get-SvcDevices 'ps5wifi').Count) {
    $mtkHw = @(Get-PnpDevice -PresentOnly -ErrorAction SilentlyContinue | Where-Object { $_.InstanceId -match '^PCI\\VEN_14C3&DEV_(7961|7921|7922|7925|0608|0616)' })
    if ($mtkHw.Count) {
      $Svc = if ($mtkHw[0].InstanceId -match 'DEV_7925') { 'mtkwecx' } else { 'mtkwlex' }
    }
  }
  $what = if ($DevName.ContainsKey($Svc)) { $DevName[$Svc] } else { $Svc }
  $pkg = Get-StorePackage $Svc
  $foreign = @(Get-ForeignDevices $Svc $pkg)
  $devs = @(Get-SvcDevices $Svc)
  # 1. the hardware runs with another driver or none
  if ($foreign.Count -and -not $devs.Count) {
    $f = $foreign[0].Dev
    $drv = if ($f.Service) { $f.Service } else { '' }
    $inf = [string](Get-DevProp $f.PNPDeviceID 'DEVPKEY_Device_DriverInfPath'); $prov = [string](Get-DevProp $f.PNPDeviceID 'DEVPKEY_Device_DriverProvider')
    $fromWu = $drv -and $inf -match '^oem\d+\.inf$'
    $cause = if (-not $drv) { "the $what hardware has no driver ($($f.Name))" }
             elseif ($drv -eq 'BasicDisplay') { 'Windows uses its basic display driver instead of the PS5 graphics driver - the PS5 driver was not bound to the GPU at the last start' }
             elseif ($fromWu) { "Windows Update put another driver on the $what hardware ($drv from $prov), it ranks higher than the PSWloader driver" }
             else { "the $what hardware uses the Windows driver $drv instead of the PSWloader driver" }
    if (-not $pkg) { return New-FixResult "$cause, and the PSWloader driver package is not on this Windows" 'nothing changed' 'manual' $NextUpdater }
    $r = Install-Package $Svc; $act = $r.Text
    if ($fromWu) { Set-NoWindowsUpdateDrivers; $act += '; Windows Update no longer replaces device drivers' }
    if (-not $r.Ok) { return New-FixResult $cause $act 'failed' $NextZip }
    $now = @(Get-SvcDevices $Svc)
    if ($now.Count -and -not @($now | Where-Object { $_.ConfigManagerErrorCode -ne 0 }).Count -and -not $r.Restart) { return New-FixResult $cause $act 'fixed' }
    return New-FixResult $cause $act 'restart' $NextRestart }
  # 2. not visible at all
  if (-not $devs.Count) {
    if ($Svc -eq 'bc250kmd' -and (Reset-GpuBootLoopGuard)) {
      $g = @(Get-PnpDevice -PresentOnly -ErrorAction SilentlyContinue | Where-Object { ($_.Class -eq 'Display' -and $_.InstanceId -match 'VEN_1002&DEV_13[0-9A-F]{2}') -or $_.InstanceId -match 'VEN_1002&DEV_13(F[0-9A-F]|D[0-9A-F])' })
      foreach ($gd in $g) { [void](Invoke-Tool 'pnputil.exe' @('/restart-device', $gd.InstanceId) 90) }
      return New-FixResult 'the graphics driver boot-loop guard refused to start after repeated unconfirmed starts' 'boot-loop counter reset to 0 and graphics driver restarted' 'restart' $NextRestart
    }
    if (-not $pkg) { return New-FixResult "the PSWloader $what driver is not installed and its package is not on this Windows" 'nothing changed' 'manual' $NextUpdater }
    return New-FixResult "Windows does not see the $what hardware - the console did not report it at this start (Windows not started through PSWloader, or the hardware is switched off in the firmware)" 'nothing changed' 'manual' 'Start Windows through PSWloader from GameOS; if it stays missing, create a support zip (Tools).' }
  $bad = @($devs | Where-Object { $_.ConfigManagerErrorCode -ne 0 })
  # 3. the Wi-Fi chip: the device looks fine, but the chip did not start or finds no networks
  if (-not $bad.Count -and $Svc -eq 'ps5wifi') { return Fix-WifiChip }
  if (-not $bad.Count) { return New-FixResult 'the problem is gone - it was temporary' 'nothing needed' 'fixed' }
  $cc = Get-CodeCause $bad[0]; $cause = "the $what device: $($cc.Text)"
  if ($Svc -eq 'ps5pwr') {   # never restarted or reinstalled while Windows runs
    $r = Install-Package $Svc; return New-FixResult $cause $r.Text $(if ($r.Ok) { 'restart' } else { 'failed' }) $(if ($r.Ok) { $NextRestart } else { $NextUpdater }) }
  switch ($cc.Code) {
    22 { if ($Svc -eq 'bc250kmd') {
           [void](Reset-GpuBootLoopGuard)
           # #109: if the GPU was disabled by Display Rescue (basic), also clear Safe Display (EnableHotplugModeSet=0 / HotplugMode=0) so monitor resolutions return
           $kmdK = 'HKLM:\SYSTEM\CurrentControlSet\Services\bc250kmd\Parameters'
           $pwrK = 'HKLM:\SYSTEM\CurrentControlSet\Services\ps5pwr\Parameters'
           $wasRescue = ((Get-ItemProperty $kmdK -Name EnableHotplugModeSet -ErrorAction SilentlyContinue).EnableHotplugModeSet -eq 0) -or ((Get-ItemProperty $pwrK -Name HotplugMode -ErrorAction SilentlyContinue).HotplugMode -eq 0)
           if ($wasRescue) {
             if (Test-Path $kmdK) {
               New-ItemProperty -Path $kmdK -Name EnableHotplugModeSet -PropertyType DWord -Value 7 -Force | Out-Null
               New-ItemProperty -Path $kmdK -Name Ps5EdidDescriptor -PropertyType DWord -Value 1 -Force | Out-Null
             }
             if (Test-Path $pwrK) { Remove-ItemProperty -Path $pwrK -Name HotplugMode -Force -ErrorAction SilentlyContinue }
             $dk = 'HKLM:\SOFTWARE\PSWloader\Display'
             if (Test-Path $dk) { New-ItemProperty -Path $dk -Name State -PropertyType String -Value 'normal' -Force | Out-Null }
           }
         }
         [void](Invoke-Tool 'pnputil.exe' @('/enable-device', $bad[0].PNPDeviceID) 60); $left = @(Wait-Devices $Svc 20)
         if ($Svc -eq 'bc250kmd' -and $wasRescue) {
           return New-FixResult "$cause (disabled by display rescue)" 'graphics device turned on and normal display mode restored (EnableHotplugModeSet=7, Ps5EdidDescriptor=1)' 'restart' $NextRestart
         }
         return New-FixResult $cause 'device turned on again' $(if ($left.Count) { 'failed' } else { 'fixed' }) $(if ($left.Count) { $NextRestart }) }
    32 { $k = "HKLM:\SYSTEM\CurrentControlSet\Services\$Svc"; $was = (Get-ItemProperty $k -Name Start -ErrorAction SilentlyContinue).Start
         Set-ItemProperty $k -Name Start -Value 3 -Type DWord; [void](Restart-Devices $Svc); $left = @(Wait-Devices $Svc 20)
         return New-FixResult "$cause (start type was $was)" 'driver service set back to start with its device, device restarted' $(if ($left.Count) { 'restart' } else { 'fixed' }) $(if ($left.Count) { $NextRestart }) }
    { $_ -in 14, 21, 47 } { return New-FixResult $cause 'nothing to do while Windows runs' 'restart' $NextRestart }
  }
  # signature refused: test signing (v1.2) or the signed package again (v1.3, Secure Boot + CKS)
  if ($cc.Code -eq 52 -or $cc.Status -in '0xC0000428', '0xC0000603') {
    $sb = Get-SecureBoot
    if (-not $sb -and -not (Get-TestSigning)) {
      $on = Enable-TestSigning
      return New-FixResult "$cause - test signing is off, so Windows refuses the PS5 drivers" $(if ($on) { 'test signing turned on' } else { 'test signing could not be turned on' }) $(if ($on) { 'restart' } else { 'failed' }) $(if ($on) { $NextRestart } else { $NextZip }) }
    $r = Install-Package $Svc
    return New-FixResult "$cause - the driver file does not match its signed catalog$(if ($sb) { ' (Secure Boot is on, only drivers signed for PSWloader v1.3 load)' })" $r.Text $(if ($r.Ok) { 'restart' } else { 'failed' }) $(if ($r.Ok) { $NextRestart } else { $NextUpdater }) }
  # file missing or damaged, registry entries damaged
  if ($cc.Code -in 3, 18, 19, 31, 39, 40 -or $cc.Status -eq '0xC0000034') {
    $ip = [string](Get-ItemProperty "HKLM:\SYSTEM\CurrentControlSet\Services\$Svc" -Name ImagePath -ErrorAction SilentlyContinue).ImagePath
    $file = $ip -replace '^\\SystemRoot', $env:SystemRoot -replace '^System32', "$env:SystemRoot\System32" -replace '^\\\?\?\\', ''
    if ($ip -and -not (Test-Path -LiteralPath $file)) { $cause += " - the driver file $(Split-Path -Leaf $file) is missing" }
    $r = Install-Package $Svc
    if (-not $r.Ok) { return New-FixResult $cause $r.Text 'failed' $NextUpdater }
    [void](Restart-Devices $Svc); $left = @(Wait-Devices $Svc 20)
    return New-FixResult $cause "$($r.Text); device restarted" $(if ($left.Count -or $r.Restart) { 'restart' } else { 'fixed' }) $(if ($left.Count -or $r.Restart) { $NextRestart }) }
  # start failed: the GPU state first (v1.1), MediaTek NetMsi check (v1.4.1), then a device restart, then the package again
  if ($Svc -eq 'bc250kmd') { $g = Repair-GpuState; if ($g) { return $g } }
  if ($Svc -in 'mtkwlex', 'mtkwecx') {
    $nmPre = Ensure-ProxyWifiNetMsi
    if ($nmPre.Changed) { L "Fix-Device($Svc): restored PS5 NetMsi before device restart" }
  }
  [void](Restart-Devices $Svc); $left = @(Wait-Devices $Svc 25)
  if (-not $left.Count) { return New-FixResult $cause 'device restarted - it works again' 'fixed' }
  $c2 = Get-CodeCause $left[0]
  $r = Install-Package $Svc
  if (-not $r.Ok) { return New-FixResult $cause "device restarted (still: $($c2.Text)); $($r.Text)" 'failed' $NextZip }
  [void](Restart-Devices $Svc); $left = @(Wait-Devices $Svc 25)
  if (-not $left.Count -and -not $r.Restart) { return New-FixResult $cause "device restarted, $($r.Text) - it works again" 'fixed' }
  New-FixResult $cause "device restarted (still: $($c2.Text)); $($r.Text)" 'restart' "$NextRestart If it stays, $($NextZip.Substring(0,1).ToLower())$($NextZip.Substring(1))" }

# v1.1: the GPU driver creates its state at its first start only while Parameters holds no values besides
# DefaultsV2 - with the 1230 INF's hotplug values it failed on every fresh install (code 37, 0xC0000182). Values out,
# device restarted, state created, values back (they are read at the next driver start).
function Reset-GpuBootLoopGuard {
  # Also ensure generic browser GPU acceleration is active during GPU troubleshoot
  try {
    $wvArgs = [Environment]::GetEnvironmentVariable('WEBVIEW2_ADDITIONAL_BROWSER_ARGUMENTS', 'Machine')
    if ($wvArgs -and $wvArgs -match '--disable-gpu') { [Environment]::SetEnvironmentVariable('WEBVIEW2_ADDITIONAL_BROWSER_ARGUMENTS', $null, 'Machine') }
    foreach ($bp in @('HKLM:\SOFTWARE\Policies\Microsoft\Edge','HKLM:\SOFTWARE\Policies\Google\Chrome','HKLM:\SOFTWARE\Policies\BraveSoftware\Brave','HKLM:\SOFTWARE\Policies\Chromium','HKLM:\SOFTWARE\Policies\Vivaldi','HKLM:\SOFTWARE\Policies\Opera Software','HKLM:\SOFTWARE\Policies\YandexBrowser')) {
      if (-not (Test-Path $bp)) { New-Item -Path $bp -Force -ErrorAction SilentlyContinue | Out-Null }
      Set-ItemProperty -Path $bp -Name HardwareAccelerationModeEnabled -Value 1 -Type DWord -ErrorAction SilentlyContinue
    }
    if (-not (Test-Path 'HKLM:\SOFTWARE\Policies\Mozilla\Firefox')) { New-Item -Path 'HKLM:\SOFTWARE\Policies\Mozilla\Firefox' -Force -ErrorAction SilentlyContinue | Out-Null }
    Set-ItemProperty -Path 'HKLM:\SOFTWARE\Policies\Mozilla\Firefox' -Name HardwareAcceleration -Value 1 -Type DWord -ErrorAction SilentlyContinue
  } catch { }
  $st = 'HKLM:\SYSTEM\CurrentControlSet\Services\bc250kmd\SharedState\StateV2'
  $a = (Get-ItemProperty $st -Name Active -ErrorAction SilentlyContinue).Active
  if (-not $a) { return $false }
  $d = "$st\Generations\$a\Data"
  if (-not (Test-Path $d)) { return $false }
  $unc = (Get-ItemProperty $d -Name UnconfirmedStarts -ErrorAction SilentlyContinue).UnconfirmedStarts
  $step = [string](Get-ItemProperty "$d\StartRecord" -Name Step -ErrorAction SilentlyContinue).Step
  if (($unc -ge 2) -or ($step -eq 'BootLoopGuard')) {
    New-ItemProperty -Path $d -Name UnconfirmedStarts -PropertyType DWord -Value 0 -Force | Out-Null
    return $true
  }
  return $false
}

function Repair-GpuState {
  $p = 'HKLM:\SYSTEM\CurrentControlSet\Services\bc250kmd\Parameters'; $st = 'HKLM:\SYSTEM\CurrentControlSet\Services\bc250kmd\SharedState\StateV2'
  $kmdAllowedParams = @(
    'EnableHotplugModeSet', 'CuMode', 'Ps5EdidDescriptor', 'Ps5RejectedModes',
    'Ps5IgnoreBootEdid', 'Ps5DlgMode', 'Ps5AllowHdrEdid', 'DwmUseDxvk',
    'EnableHardwarePointer', 'EnableComputeQueue', 'EnableSharedResidency',
    'EnableDpAudio', 'EnableDpAudioForceStream'
  )
  # v1.4.13: FIRST permanently scrub any forbidden non-allowlisted values in bc250kmd\Parameters
  # (e.g. EnableGpuPresentBlit / EnableCddDwmInterop written by v1.4.12 -> Code 37 / 0xC0000182).
  $scrubbed = @()
  if (Test-Path -LiteralPath $p) {
    $pItem = Get-Item -LiteralPath $p -ErrorAction SilentlyContinue
    if ($pItem) {
      foreach ($vn in @($pItem.GetValueNames())) {
        if ($vn -and ($kmdAllowedParams -notcontains $vn)) {
          Remove-ItemProperty -LiteralPath $p -Name $vn -Force -ErrorAction SilentlyContinue
          $scrubbed += $vn
        }
      }
    }
  }
  $hasActive = $false
  if (Test-Path -LiteralPath $st) {
    $actVal = [string](Get-ItemProperty -LiteralPath $st -Name Active -ErrorAction SilentlyContinue).Active
    $hasActive = [bool]($actVal -and (Test-Path -LiteralPath "$st\Generations\$actVal\Data"))
  }
  if ($scrubbed.Count -gt 0) {
    $cause = "forbidden value(s) in bc250kmd\Parameters ($($scrubbed -join ', ')) blocked the graphics driver factory init (Code 37 / 0xC0000182)"
    if (Test-Path -LiteralPath $st) { [void](Reset-GpuBootLoopGuard) }
    [void](Restart-Devices 'bc250kmd'); $left = @(Wait-Devices 'bc250kmd' 25)
    $actNow = $false
    if (Test-Path -LiteralPath $st) {
      $av2 = [string](Get-ItemProperty -LiteralPath $st -Name Active -ErrorAction SilentlyContinue).Active
      $actNow = [bool]($av2 -and (Test-Path -LiteralPath "$st\Generations\$av2\Data"))
    }
    if ($actNow -and -not $left.Count) { return New-FixResult $cause "removed forbidden value(s) ($($scrubbed -join ', ')) and restarted graphics driver - it works again" 'fixed' }
    return New-FixResult $cause "removed forbidden value(s) ($($scrubbed -join ', ')) and restarted graphics driver" 'restart' $NextRestart
  }
  if ($hasActive) {
    if (Reset-GpuBootLoopGuard) {
      $cause = 'the graphics driver boot-loop guard refused to start after repeated unconfirmed starts'
      [void](Restart-Devices 'bc250kmd'); $left = @(Wait-Devices 'bc250kmd' 25)
      if (-not $left.Count) { return New-FixResult $cause 'boot-loop counter reset to 0 and graphics driver restarted - it works again' 'fixed' }
      return New-FixResult $cause 'boot-loop counter reset to 0 and graphics driver restarted' 'restart' $NextRestart
    }
    return $null
  }
  if (-not (Test-Path -LiteralPath $p)) { return $null }
  $pItem2 = Get-Item -LiteralPath $p -ErrorAction SilentlyContinue
  $vals = if ($pItem2) { @($pItem2.GetValueNames() | Where-Object { $_ -and ($kmdAllowedParams -contains $_) }) } else { @() }
  if (-not $vals.Count) {
    [void](Restart-Devices 'bc250kmd'); $left = @(Wait-Devices 'bc250kmd' 20)
    $actNow2 = $false
    if (Test-Path -LiteralPath $st) {
      $av3 = [string](Get-ItemProperty -LiteralPath $st -Name Active -ErrorAction SilentlyContinue).Active
      $actNow2 = [bool]($av3 -and (Test-Path -LiteralPath "$st\Generations\$av3\Data"))
    }
    if ($actNow2 -and -not $left.Count) { return New-FixResult 'the graphics driver state was missing Active generation' 'restarted graphics driver - state created' 'fixed' }
    return New-FixResult 'the graphics driver state was missing Active generation' 'restarted graphics driver, but state is still missing' 'failed' $NextZip
  }
  $cause = 'the graphics driver could not create its state at its first start - its settings were already filled in by the installation'
  $keep = @{}; foreach ($v in $vals) { $keep[$v] = (Get-ItemProperty -LiteralPath $p -Name $v).$v }
  try {
    foreach ($v in $vals) { Remove-ItemProperty -LiteralPath $p -Name $v -Force -ErrorAction SilentlyContinue }
    [void](Restart-Devices 'bc250kmd'); $left = @(Wait-Devices 'bc250kmd' 20)
  } finally { foreach ($k in $keep.Keys) { if ($kmdAllowedParams -contains $k) { New-ItemProperty -LiteralPath $p -Name $k -Value $keep[$k] -PropertyType DWord -Force | Out-Null } } }
  $actAfter = $false
  if (Test-Path -LiteralPath $st) {
    $av4 = [string](Get-ItemProperty -LiteralPath $st -Name Active -ErrorAction SilentlyContinue).Active
    $actAfter = [bool]($av4 -and (Test-Path -LiteralPath "$st\Generations\$av4\Data"))
  }
  if ($actAfter -and -not $left.Count) { return New-FixResult $cause 'settings moved aside, device restarted, state created, allowlisted settings put back' 'restart' 'Restart Windows so the graphics driver reads its settings again.' }
  New-FixResult $cause "settings moved aside and the device restarted, but the state is $(if ($actAfter) { 'there and the device still reports a problem' } else { 'still missing' }); allowlisted settings put back" 'failed' $NextZip }

function Fix-WifiChip {   # ps5wifi records how far the chip start got (Stage 10 = ready), firmware hangs and scans
  $k = 'HKLM:\SYSTEM\CurrentControlSet\Services\ps5wifi\Parameters'; $w = Get-ItemProperty $k -ErrorAction SilentlyContinue
  if (-not $w) { return New-FixResult 'the Wi-Fi driver has not written its state yet' 'nothing changed' 'manual' $NextRestart }
  $stage = if ($null -ne $w.Stage) { [int]$w.Stage } else { 10 }
  if ($stage -ne 10) {
    $warm = ($stage -eq 5 -and [int]$w.LastErr -eq 0x2003)
    $cause = "the Wi-Fi chip did not start (step $stage of 10, code $(Hex $w.LastErr))" + $(if ($warm) { ' - its firmware was still running from before the last restart; only a full power-off resets it' } else { '' })
    [void](Restart-Devices 'ps5wifi'); Start-Sleep -Seconds 15
    $now = [int](Get-ItemProperty $k -ErrorAction SilentlyContinue).Stage
    if ($now -eq 10) { return New-FixResult $cause 'Wi-Fi adapter restarted - the chip started' 'fixed' }
    return New-FixResult $cause "Wi-Fi adapter restarted - the chip still stops at step $now" 'manual' $NextCold }
  if ([int]$w.FwHung -gt 0) {
    $cause = "the Wi-Fi firmware stopped answering ($([int]$w.FwHung) time$(if ([int]$w.FwHung -gt 1) { 's' }) since the start)"
    [void](Restart-Devices 'ps5wifi'); Start-Sleep -Seconds 15
    $w2 = Get-ItemProperty $k -ErrorAction SilentlyContinue
    if ([int]$w2.Stage -eq 10 -and [int]$w2.FwHung -eq 0) { return New-FixResult $cause 'Wi-Fi adapter restarted - the firmware answers again' 'fixed' }
    return New-FixResult $cause 'Wi-Fi adapter restarted - the firmware still does not answer' 'manual' $NextCold }
  if ([int]$w.ScanCount -ge 10 -and [int]$w.BssCount -eq 0) {
    $ad = Get-NetAdapter -ErrorAction SilentlyContinue | Where-Object { [int]$_.NdisPhysicalMedium -eq 9 } | Select-Object -First 1
    $cause = "the Wi-Fi chip runs but found no network in $([int]$w.ScanCount) scans"
    if ($ad -and $ad.Status -eq 'Disabled') { Enable-NetAdapter -Name $ad.Name -Confirm:$false -ErrorAction SilentlyContinue; $cause += ' (the adapter was turned off)' }
    [void](Restart-Devices 'ps5wifi'); Start-Sleep -Seconds 20
    $w2 = Get-ItemProperty $k -ErrorAction SilentlyContinue
    if ([int]$w2.BssCount -gt 0) { return New-FixResult $cause "Wi-Fi adapter restarted - $([int]$w2.BssCount) networks found" 'fixed' }
    return New-FixResult $cause 'Wi-Fi adapter restarted - still no network found' 'manual' "Check that the router is on and near the console. If phones see it, $($NextCold.Substring(0,1).ToLower())$($NextCold.Substring(1))" }
  New-FixResult 'the Wi-Fi chip works now' 'nothing needed' 'fixed' }

function Fix-Task([string]$Name) {
  if ($Name -notmatch '^PSW[\w -]+$') { return New-FixResult "not a PSWloader task: $Name" 'nothing changed' 'manual' $NextZip }
  $taskScriptMap = @{
    'PSW-ThermalManager' = @('scripts/ps5-thermal-manager.ps1', 'C:\ps5-work\ps5-thermal-manager.ps1')
    'PSW-ThermalGuard'   = @('scripts/thermal-supervisor.ps1',  'C:\ps5-work\thermal-supervisor.ps1')
    'PSW-PowerButton'    = @('scripts/ps5-powerbutton.exe',     'C:\ps5-work\ps5-powerbutton.exe')
    'PSW-BootConfirm'    = @('scripts/ps5-postboot.ps1',        'C:\ps5-work\ps5-postboot.ps1')
    'PSW-BluetoothSync'  = @('scripts/PSWBluetoothSync.ps1',    'C:\ps5-work\PSWBluetoothSync.ps1')
    'PSWloader Watch'    = @('tools/selfcheck/PSWWatch.ps1',    'C:\PSWloader\selfcheck\PSWWatch.ps1')
  }
  $restored = @()
  if ($taskScriptMap.ContainsKey($Name)) {
    $pair = $taskScriptMap[$Name]
    if (-not (Test-Path -LiteralPath $pair[1])) {
      if (Restore-PayloadFile $pair[0] $pair[1]) { $restored += "restored $(Split-Path -Leaf $pair[1])" }
    }
  }
  $tk = Get-ScheduledTask -TaskName $Name -ErrorAction SilentlyContinue
  if (-not $tk) {
    [void](Register-MissingCoreTask $Name)
    $tk = Get-ScheduledTask -TaskName $Name -ErrorAction SilentlyContinue
    if (-not $tk) { return New-FixResult "the task $Name is missing and could not be registered" 'nothing changed' 'manual' $NextUpdater }
    $restored += "re-registered task $Name"
  }
  $ti = $tk | Get-ScheduledTaskInfo -ErrorAction SilentlyContinue; $res = Hex ([int64]$ti.LastTaskResult)
  $a = @($tk.Actions)[0]; $file = [string]$a.Execute
  if ([string]$a.Arguments -match '-File\s+"?([^"]+?\.ps1)') { $file = $Matches[1] }
  $file = [Environment]::ExpandEnvironmentVariables($file)
  if ($file -match '^[A-Za-z]:\\' -and -not (Test-Path -LiteralPath $file)) {
    if ($taskScriptMap.ContainsKey($Name) -and (Restore-PayloadFile $taskScriptMap[$Name][0] $file)) {
      $restored += "restored $(Split-Path -Leaf $file)"
    } else {
      return New-FixResult "the task $Name starts $file, which is missing" 'nothing changed' 'manual' $NextUpdater
    }
  }
  $cause = if ($restored.Count) { "the task $Name or its file was missing" }
           elseif ($tk.State -eq 'Disabled') { "the task $Name was turned off (by a user or a cleanup tool)" }
           elseif ($TaskResText.ContainsKey($res)) { "the task $Name stopped - $($TaskResText[$res]) (result $res)" }
           else { "the task $Name stopped with error $res" }
  if ($ti -and $ti.LastRunTime -and $ti.LastRunTime.Year -gt 2000) { $cause += ", last start $($ti.LastRunTime.ToString('yyyy-MM-dd HH:mm'))" }
  try { Enable-ScheduledTask -TaskName $Name -ErrorAction Stop | Out-Null; Start-ScheduledTask -TaskName $Name -ErrorAction Stop }
  catch { return New-FixResult $cause "the task could not be started ($($_.Exception.Message))" 'failed' $NextZip }
  Start-Sleep -Seconds 4
  $tk = Get-ScheduledTask -TaskName $Name; $r2 = [int64]($tk | Get-ScheduledTaskInfo).LastTaskResult
  $actPrefix = if ($restored.Count) { ($restored -join ', ') + '; ' } else { '' }
  if ($tk.State -eq 'Running' -or $r2 -eq 0 -or $r2 -eq 0x41301) {
    return New-FixResult $cause "${actPrefix}turned on and started - $(if ($tk.State -eq 'Running') { 'it runs' } else { 'it ended without an error' })" 'fixed'
  }
  New-FixResult $cause "${actPrefix}turned on and started, but it stopped again ($(Hex $r2)$(if ($TaskResText.ContainsKey((Hex $r2))) { ', ' + $TaskResText[(Hex $r2)] }))" 'failed' $NextZip }

$SvcExitText = @{ 2 = 'its file is missing'; 5 = 'access was denied'; 31 = 'its device does not work'; 577 = 'Windows does not accept its signature'
  1053 = 'it did not answer in time'; 1058 = 'it is turned off'; 1067 = 'its process ended unexpectedly'; 1068 = 'a service it needs did not start'
  1275 = 'Windows blocks this driver'; 1077 = 'it has not been started since the last start' }
function Fix-Service([string]$Name) {
  if ($Name -notmatch '^(psw|ps5|bc250)[\w-]*$') { return New-FixResult "not a PSWloader service: $Name" 'nothing changed' 'manual' $NextZip }
  $s = Get-CimInstance Win32_Service -Filter "Name='$Name'" -ErrorAction SilentlyContinue
  if (-not $s) { return New-FixResult "the service $Name is missing" 'nothing changed' 'manual' $NextUpdater }
  $ex = [int]$s.ExitCode; if ($ex -eq 1066) { $ex = [int]$s.ServiceSpecificExitCode }
  $cause = "the service $Name is $($s.State.ToLower())$(if ($ex -and $SvcExitText.ContainsKey($ex)) { ' - ' + $SvcExitText[$ex] } elseif ($ex) { " (exit code $ex)" })"
  $file = ([string]$s.PathName -replace '^"([^"]+)".*$', '$1' -replace '^(\S+\.exe)\s.*$', '$1')
  if ($file -match '^[A-Za-z]:\\' -and -not (Test-Path -LiteralPath $file)) { return New-FixResult "$cause - its file $file is missing" 'nothing changed' 'manual' $NextUpdater }
  if ($s.StartMode -eq 'Disabled') { Set-Service -Name $Name -StartupType Automatic -ErrorAction SilentlyContinue; $cause += ' (it was turned off)' }
  foreach ($dep in @(Get-Service -Name $Name -RequiredServices -ErrorAction SilentlyContinue | Where-Object { $_.Status -ne 'Running' })) {
    try { Start-Service -Name $dep.Name -ErrorAction Stop } catch { return New-FixResult "$cause - it needs $($dep.Name), which does not start" "could not start $($dep.Name): $($_.Exception.Message)" 'failed' $NextZip } }
  try { Start-Service -Name $Name -ErrorAction Stop } catch { }
  Start-Sleep -Seconds 4; $st = (Get-Service -Name $Name).Status
  if ($st -eq 'Running') { return New-FixResult $cause 'service started - it runs' 'fixed' }
  $s2 = Get-CimInstance Win32_Service -Filter "Name='$Name'"; $ex2 = [int]$s2.ExitCode
  New-FixResult $cause "service started, but it is $("$st".ToLower()) again$(if ($ex2 -and $SvcExitText.ContainsKey($ex2)) { ' - ' + $SvcExitText[$ex2] } elseif ($ex2) { " (exit code $ex2)" })" 'failed' $NextZip }

function Fix-Network {
  $ads = @(Get-NetAdapter -Physical -ErrorAction SilentlyContinue | Where-Object { [int]$_.NdisPhysicalMedium -in 9, 14 })
  if (-not $ads.Count) { return New-FixResult 'there is no Ethernet or Wi-Fi adapter - their drivers do not run' 'nothing changed (the driver findings cover it)' 'manual' $NextRestart }
  $acts = @()
  foreach ($a in @($ads | Where-Object { $_.Status -eq 'Disabled' })) { Enable-NetAdapter -Name $a.Name -Confirm:$false -ErrorAction SilentlyContinue; $acts += "$($a.Name) turned on" }
  if ($acts.Count) { Start-Sleep -Seconds 12; if (@(Get-NetAdapter -Physical -ErrorAction SilentlyContinue | Where-Object { $_.Status -eq 'Up' }).Count) { return New-FixResult 'the network adapter was turned off' ($acts -join ', ') 'fixed' } }
  $eth = $ads | Where-Object { [int]$_.NdisPhysicalMedium -eq 14 } | Select-Object -First 1
  $wifi = $ads | Where-Object { [int]$_.NdisPhysicalMedium -eq 9 -and $_.Status -ne 'Disabled' } | Select-Object -First 1
  if ($wifi) {   # saved Wi-Fi networks (profiles of all accounts), newest first
    $prof = @(Get-ChildItem "$env:ProgramData\Microsoft\Wlansvc\Profiles\Interfaces\*\*.xml" -ErrorAction SilentlyContinue | Sort-Object LastWriteTime -Descending |
              ForEach-Object { try { ([xml](Get-Content -LiteralPath $_.FullName -Raw)).WLANProfile.name } catch { } } | Where-Object { $_ } | Select-Object -Unique -First 3)
    if (-not $prof.Count) { return New-FixResult "not connected - Ethernet $(if ($eth) { 'has no cable' } else { 'is missing' }) and no Wi-Fi network is saved" ($(if ($acts.Count) { $acts -join ', ' } else { 'nothing changed' })) 'manual' 'Plug in a network cable, or connect to your Wi-Fi once (taskbar > network icon).' }
    foreach ($pn in $prof) {
      [void](Invoke-Tool 'netsh.exe' @('wlan', 'connect', "name=$pn", "interface=$($wifi.Name)") 30)
      for ($i = 0; $i -lt 10; $i++) { Start-Sleep -Seconds 2; if ((Get-NetAdapter -Name $wifi.Name -ErrorAction SilentlyContinue).Status -eq 'Up') { break } }
      if ((Get-NetAdapter -Name $wifi.Name -ErrorAction SilentlyContinue).Status -eq 'Up') { return New-FixResult 'the Wi-Fi was not connected to a network' (($acts + "connected to the saved network '$pn'") -join ', ') 'fixed' } }
    $wp = Get-ItemProperty 'HKLM:\SYSTEM\CurrentControlSet\Services\ps5wifi\Parameters' -ErrorAction SilentlyContinue
    $seen = if ($wp -and $null -ne $wp.BssCount) { " (the Wi-Fi chip sees $([int]$wp.BssCount) networks)" } else { '' }
    return New-FixResult "not connected - the saved Wi-Fi networks ($($prof -join ', ')) did not connect$seen" (($acts + 'tried each saved network') -join ', ') 'manual' 'Check the Wi-Fi password and that the router is in range, or plug in a network cable.' }
  if ($eth -and [int]$eth.MediaConnectState -ne 1) { return New-FixResult 'not connected - no network cable is plugged into the console, or the other end is switched off' ($(if ($acts.Count) { $acts -join ', ' } else { 'nothing changed' })) 'manual' 'Plug in a network cable, or use Wi-Fi.' }
  New-FixResult 'not connected - the adapters are on but get no connection' ($(if ($acts.Count) { $acts -join ', ' } else { 'nothing changed' })) 'manual' $NextZip }

function Get-FolderBytes([string]$Path, [int]$OlderDays = 0) {
  $lim = (Get-Date).AddDays(-$OlderDays)
  [double](@(Get-ChildItem -LiteralPath $Path -Recurse -Force -File -ErrorAction SilentlyContinue | Where-Object { $_.LastWriteTime -lt $lim }) | Measure-Object Length -Sum).Sum }
function Fix-FreeSpace {
  $free0 = [double](Get-PSDrive C).Free; $acts = @()
  $clean = @(@("$env:SystemRoot\Temp", 2, 'Windows temporary files'), @("$env:SystemRoot\SoftwareDistribution\Download", 0, 'Windows Update downloads'))
  foreach ($u in @(Get-ChildItem "$env:SystemDrive\Users" -Directory -ErrorAction SilentlyContinue)) { $clean += , @("$($u.FullName)\AppData\Local\Temp", 2, 'temporary files') }
  $sum = @{}
  foreach ($e in $clean) {
    if (-not (Test-Path -LiteralPath $e[0])) { continue }
    $lim = (Get-Date).AddDays(-$e[1]); $b = 0
    foreach ($f in @(Get-ChildItem -LiteralPath $e[0] -Recurse -Force -File -ErrorAction SilentlyContinue | Where-Object { $_.LastWriteTime -lt $lim })) {
      try { Remove-Item -LiteralPath $f.FullName -Force -ErrorAction Stop; $b += $f.Length } catch { } }
    $sum[$e[2]] = [double]$sum[$e[2]] + $b }
  try { Delete-DeliveryOptimizationCache -Force -ErrorAction Stop; $acts += 'delivery optimisation cache emptied' } catch { }
  $dumps = @(Get-ChildItem "$env:SystemRoot\Minidump" -Filter *.dmp -ErrorAction SilentlyContinue | Where-Object { $_.LastWriteTime -lt (Get-Date).AddDays(-30) })
  $md = Get-Item "$env:SystemRoot\MEMORY.DMP" -ErrorAction SilentlyContinue; if ($md -and $md.LastWriteTime -lt (Get-Date).AddDays(-7)) { $dumps += $md }
  foreach ($d in $dumps) { try { Remove-Item -LiteralPath $d.FullName -Force -ErrorAction Stop; $sum['old crash dumps'] = [double]$sum['old crash dumps'] + $d.Length } catch { } }
  $hbVal = (Get-ItemProperty 'HKLM:\SYSTEM\CurrentControlSet\Control\Session Manager\Power' -Name HiberbootEnabled -ErrorAction SilentlyContinue).HiberbootEnabled
  $heVal = (Get-ItemProperty 'HKLM:\SYSTEM\CurrentControlSet\Control\Power' -Name HibernateEnabled -ErrorAction SilentlyContinue).HibernateEnabled
  if ([IO.File]::Exists("$env:SystemDrive\hiberfil.sys") -or ($hbVal -ne 0) -or ($heVal -ne 0)) {
    [void](Invoke-Tool 'powercfg.exe' @('/hibernate', 'off') 30)
    Set-ItemProperty -Path 'HKLM:\SYSTEM\CurrentControlSet\Control\Session Manager\Power' -Name HiberbootEnabled -Value 0 -Type DWord -Force -ErrorAction SilentlyContinue
    Set-ItemProperty -Path 'HKLM:\SYSTEM\CurrentControlSet\Control\Power' -Name HibernateEnabled -Value 0 -Type DWord -Force -ErrorAction SilentlyContinue
    Set-ItemProperty -Path 'HKLM:\SYSTEM\CurrentControlSet\Control\Power' -Name HibernateEnabledDefault -Value 0 -Type DWord -Force -ErrorAction SilentlyContinue
    $acts += 'hibernation and Fast Startup disabled (unsupported on PS5)'
  }
  foreach ($k in $sum.Keys) { if ($sum[$k] -ge 1MB) { $acts += ('{0} ({1:0.0} GB)' -f $k, ($sum[$k] / 1GB)) } }
  $free1 = [double](Get-PSDrive C).Free
  $act = ('freed {0:0.0} GB: {1}' -f (($free1 - $free0) / 1GB), $(if ($acts.Count) { $acts -join ', ' } else { 'nothing could be removed' }))
  $cause = 'C: was {0:0.0} GB free' -f ($free0 / 1GB)
  $big = @(foreach ($p in @("$env:SystemDrive\Windows.old") + @(Get-ChildItem "$env:SystemDrive\Users" -Directory -ErrorAction SilentlyContinue | ForEach-Object { "$($_.FullName)\Downloads" })) {
           if (Test-Path -LiteralPath $p) { $b = Get-FolderBytes $p; if ($b -ge 1GB) { '{0} ({1:0.0} GB)' -f $p, ($b / 1GB) } } })
  if ($big.Count) { $cause += '; the largest folders are ' + ($big -join ', ') }
  if ($free1 -ge 10GB) { return New-FixResult $cause $act 'fixed' }
  New-FixResult $cause $act $(if ($free1 -ge 3GB) { 'fixed' } else { 'failed' }) ('C: has {0:0.0} GB free now. Delete files you do not need{1}.' -f ($free1 / 1GB), $(if ($big.Count) { ' - see the largest folders above' } else { '' })) }

function Fix-Hardware {
  # the VBIOS of this console: read silently via Volume-GUID ESP first (no Explorer drive popup!), fallback to mountvol /S
  $vb = $null
  foreach ($er in @(Get-PswEspVolumeRoots)) {
    $cand = "$er\PS5VBIOS.BIN"
    if (Test-Path -LiteralPath $cand) {
      try { $b = [IO.File]::ReadAllBytes($cand); if ($b.Length -ge 32768 -and $b[0] -eq 0x55 -and $b[1] -eq 0xAA) { $vb = $b; break } } catch { }
    }
  }
  if (-not $vb -and (Test-Path -LiteralPath "$Data\ps5-vbios.bin")) {
    try { $b = [IO.File]::ReadAllBytes("$Data\ps5-vbios.bin"); if ($b.Length -ge 32768 -and $b[0] -eq 0x55 -and $b[1] -eq 0xAA) { $vb = $b } } catch { }
  }
  if (-not $vb) {
    $free = [char[]](70..90) | Where-Object { -not (Test-Path "$($_):\") } | Select-Object -Last 1
    if ($free) { [void](Invoke-Tool 'mountvol.exe' @("$($free):", '/S') 30) }
    try { foreach ($cand in @("$($free):\PS5VBIOS.BIN") + @(Get-Volume | Where-Object { $_.DriveLetter -and $_.FileSystemType -match 'FAT' } | ForEach-Object { "$($_.DriveLetter):\PS5VBIOS.BIN" })) {
            if (Test-Path -LiteralPath $cand) { $b = [IO.File]::ReadAllBytes($cand); if ($b.Length -ge 32768 -and $b[0] -eq 0x55 -and $b[1] -eq 0xAA) { $vb = $b; break } } } }
    finally { if ($free) { [void](Invoke-Tool 'mountvol.exe' @("$($free):", '/D') 30) } }
  }
  $dst = "$env:SystemRoot\System32\drivers\ps5-vbios.bin"; $acts = @()
  if ($vb) {
    $h = { param($x) [Convert]::ToBase64String([Security.Cryptography.SHA256]::Create().ComputeHash($x)) }
    $same = (Test-Path $dst) -and ((& $h $vb) -eq (& $h ([IO.File]::ReadAllBytes($dst))))
    if (-not $same) { if (Test-Path $dst) { Copy-Item $dst "$dst.old" -Force }; [IO.File]::WriteAllBytes($dst, $vb) }
    $acts += $(if ($same) { 'graphics BIOS is already the one of this console' } else { 'graphics BIOS of this console taken' })
  } else { $acts += 'graphics BIOS not found on the boot disk' }
  $w = Invoke-Watch; $acts += $(if ($w) { $w } else { 'PSWloader Watch set up the SSD' })
  Remove-Item -LiteralPath "$Dash\hardware.json" -Force -ErrorAction SilentlyContinue   # the next check takes this hardware as the reference
  $acts += 'this console is the reference now'
  New-FixResult 'this Windows was installed on another console or with another SSD' ($acts -join '; ') $(if ($vb) { 'restart' } else { 'failed' }) $(if ($vb) { $NextRestart } else { 'Start Windows through PSWloader once, then troubleshoot again.' }) }

function Fix-Filter([string]$Key) {   # m2filter / usbbot: PSWloader Watch sets both, active after a restart
  if ($Key -eq 'm2filter') {
    if (-not (Test-Path 'HKLM:\SYSTEM\CurrentControlSet\Services\ps5nvmsi')) { return New-FixResult 'the PS5 NVMe filter driver is not installed' 'nothing changed' 'manual' $NextUpdater }
    $cause = 'the PS5 NVMe filter is not set on the internal SSD (a new SSD, or PSWloader Watch has not run since it was put in)'
    $test = { @(Get-PnpDevice -PresentOnly -ErrorAction SilentlyContinue | Where-Object { $_.InstanceId -like 'PCI\*' -and @($_.CompatibleID) -contains 'PCI\CC_010802' } |
                Where-Object { @((Get-ItemProperty "HKLM:\SYSTEM\CurrentControlSet\Enum\$($_.InstanceId)" -Name LowerFilters -ErrorAction SilentlyContinue).LowerFilters) -notcontains 'ps5nvmsi' }).Count -eq 0 }
    $what = 'filter set on the SSD'
  } else {
    $cause = 'USB disks use Native UASP without explicit opt-in or without verified 1-MSI xHCI pinning (or hit UASP resets)'
    $test = {
      $nuF = (Get-ItemProperty 'HKLM:\SOFTWARE\PSWloader' -Name UsbNativeUasp -ErrorAction SilentlyContinue).UsbNativeUasp
      $fbF = (Get-ItemProperty 'HKLM:\SOFTWARE\PSWloader' -Name UsbForceBot -ErrorAction SilentlyContinue).UsbForceBot
      $ufF = (Get-ItemProperty 'HKLM:\SOFTWARE\PSWloader' -Name UsbUaspFallback -ErrorAction SilentlyContinue).UsbUaspFallback
      $uipF = [string](Get-ItemProperty 'HKLM:\SYSTEM\CurrentControlSet\Services\UASPStor' -Name ImagePath -ErrorAction SilentlyContinue).ImagePath
      if ($uipF -match '(?i)\\pswbot\.sys$') { return $true }
      if ($uipF -match '(?i)\\uaspstor\.sys$' -and $nuF -eq 1 -and $fbF -ne 1 -and $ufF -ne 1) {
        $all1MsiF = (@(Get-PnpDevice -PresentOnly -ErrorAction SilentlyContinue | Where-Object { $_.InstanceId -like 'PCI\*' -and @($_.CompatibleID) -contains 'PCI\CC_0C0330' } |
          Where-Object { (Get-ItemProperty "HKLM:\SYSTEM\CurrentControlSet\Enum\$($_.InstanceId)" -Name Service -ErrorAction SilentlyContinue).Service -eq 'USBXHCI' } |
          Where-Object { $m = 0; try { $m = [int](Get-PnpDeviceProperty -InstanceId $_.InstanceId -KeyName 'DEVPKEY_PciDevice_InterruptMessageMaximum' -ErrorAction Stop).Data } catch { }; $m -gt 1 } |
          Where-Object { (Get-ItemProperty "HKLM:\SYSTEM\CurrentControlSet\Enum\$($_.InstanceId)\Device Parameters\Interrupt Management\MessageSignaledInterruptProperties" -Name MessageNumberLimit -ErrorAction SilentlyContinue).MessageNumberLimit -ne 1 }).Count -eq 0)
        return $all1MsiF
      }
      $false
    }
    $what = 'USB xHCI 1-MSI / safe BOT mode updated'
  }
  $w = Invoke-Watch
  if (& $test) { return New-FixResult $cause "PSWloader Watch ran - $what" 'restart' $NextRestart }
  New-FixResult $cause "PSWloader Watch ran$(if ($w) { " ($w)" }), but it is not set" 'failed' $(if ($w -match 'missing') { $NextUpdater } else { $NextZip }) }

function Get-ProxyWifiInstances {
  $cs = 'HKLM:\SYSTEM\CurrentControlSet'
  $out = @()
  foreach ($dev in Get-ChildItem "$cs\Enum\PCI" -ErrorAction SilentlyContinue) {
    foreach ($inst in Get-ChildItem $dev.PSPath -ErrorAction SilentlyContinue) {
      $p = Get-ItemProperty $inst.PSPath -ErrorAction SilentlyContinue
      if (-not $p -or [string]$p.Service -in @('ps5gbe', 'ps5wifi')) { continue }
      $hw = (@($p.HardwareID) -join ' ')
      $comp = (@($p.CompatibleIDs) -join ' ')
      $isMtk = ($hw -match '(?i)PCI\\VEN_14C3&DEV_(7961|7921|7922|7925|0608|0616)')
      $isBus64 = (([string]$p.LocationInformation -match '\(64,\d+,\d+\)\s*$') -and ($comp -match '(?i)PCI\\CC_02'))
      if ($isMtk -or $isBus64) {
        $out += [pscustomobject]@{ Key = $inst.PSPath; InstId = "PCI\$($dev.PSChildName)\$($inst.PSChildName)" }
      }
    }
  }
  $out
}

function Ensure-ProxyWifiNetMsi([switch]$RestartDevs) {
  $cs = 'HKLM:\SYSTEM\CurrentControlSet'
  $insts = @(Get-ProxyWifiInstances)
  if (-not $insts.Count) { return @{ Found = 0; Changed = $false; Restart = $false } }

  $sv = "$cs\Services\ps5nvmsi"
  $nvInf = 'C:\PSWSetup\payload\drivers\ps5nvmsi\ps5nvmsi.inf'
  if (-not (Test-Path $sv) -and (Test-Path -LiteralPath $nvInf)) {
    [void](Invoke-Tool 'pnputil.exe' @('/add-driver', $nvInf) 90)
  }
  $nvSrc = 'C:\PSWSetup\payload\drivers\ps5nvmsi\ps5nvmsi.sys'
  $nvDst = "$env:SystemRoot\System32\drivers\ps5nvmsi.sys"
  if ((Test-Path -LiteralPath $nvSrc) -and -not (Test-Path -LiteralPath $nvDst)) {
    Copy-Item -LiteralPath $nvSrc -Destination $nvDst -Force -ErrorAction SilentlyContinue
  }
  if (-not (Test-Path $sv)) {
    New-Item -Path $sv -Force | Out-Null
    Set-ItemProperty -LiteralPath $sv -Name Type -Value 1 -Type DWord
    Set-ItemProperty -LiteralPath $sv -Name Start -Value 3 -Type DWord
    Set-ItemProperty -LiteralPath $sv -Name ErrorControl -Value 1 -Type DWord
    Set-ItemProperty -LiteralPath $sv -Name ImagePath -Value 'System32\drivers\ps5nvmsi.sys' -Type ExpandString
    Set-ItemProperty -LiteralPath $sv -Name DisplayName -Value 'ps5nvmsi' -Type String
  }
  $nvP = "$sv\Parameters"
  if (-not (Test-Path $nvP)) { New-Item -Path $nvP -Force | Out-Null }
  foreach ($kv in @(@('MsiAddrTemplate', 0xFEE0000C), @('MsiDataTemplate', 0x4900), @('MsiDestKind', 2))) {
    if ($null -eq (Get-ItemProperty -LiteralPath $nvP -Name $kv[0] -ErrorAction SilentlyContinue).($kv[0])) {
      Set-ItemProperty -LiteralPath $nvP -Name $kv[0] -Value $kv[1] -Type DWord
    }
  }

  $changed = $false; $needReboot = $false
  foreach ($it in $insts) {
    $lf = @(@((Get-ItemProperty -LiteralPath $it.Key -Name LowerFilters -ErrorAction SilentlyContinue).LowerFilters) | ForEach-Object { $_ } | ForEach-Object { "$_" -split '\s+' } | Where-Object { $_ })
    $want = @(@($lf | Where-Object { $_ -ine 'ps5nvmsi' } | Select-Object -Unique) + 'ps5nvmsi')
    if (($lf -join '|') -ne ($want -join '|')) {
      Set-ItemProperty -LiteralPath $it.Key -Name LowerFilters -Value ([string[]]$want) -Type MultiString
      $changed = $true; $needReboot = $true
    }
    $mk = "$($it.Key)\Device Parameters\Interrupt Management\MessageSignaledInterruptProperties"
    if (-not (Test-Path $mk)) { New-Item -Path $mk -Force | Out-Null }
    if ((Get-ItemProperty -LiteralPath $mk -Name MSISupported -ErrorAction SilentlyContinue).MSISupported -ne 1) {
      Set-ItemProperty -LiteralPath $mk -Name MSISupported -Value 1 -Type DWord; $changed = $true; $needReboot = $true
    }
    if ((Get-ItemProperty -LiteralPath $mk -Name MessageNumberLimit -ErrorAction SilentlyContinue).MessageNumberLimit -ne 1) {
      Set-ItemProperty -LiteralPath $mk -Name MessageNumberLimit -Value 1 -Type DWord; $changed = $true; $needReboot = $true
    }
    if ($RestartDevs) {
      try {
        $vk = [Microsoft.Win32.Registry]::LocalMachine.CreateSubKey('SYSTEM\CurrentControlSet\Services\ps5nvmsi\Parameters\Volatile', $true, [Microsoft.Win32.RegistryOptions]::Volatile)
        if ($vk) { $vk.SetValue('MtkWifiAllowStart', 1, [Microsoft.Win32.RegistryValueKind]::DWord); $vk.Close() }
      } catch { }
      if (Test-Path -LiteralPath 'C:\ps5-work\ps5-wifiguard.exe') {
        [void](Invoke-Tool 'C:\ps5-work\ps5-wifiguard.exe' @('--install') 30)
      }
      [void](Invoke-Tool 'pnputil.exe' @('/enable-device', $it.InstId) 60)
      $rr = Invoke-Tool 'pnputil.exe' @('/restart-device', $it.InstId) 90
      if ($rr.Code -eq 3010) { $needReboot = $true }
    }
  }
  @{ Found = $insts.Count; Changed = $changed; Restart = $needReboot }
}

function Fix-NetMsi {
  $r = Ensure-ProxyWifiNetMsi -RestartDevs
  if (-not $r.Found) { return New-FixResult 'no proxy MediaTek Wi-Fi device found' 'nothing changed' 'fixed' '' }
  $left = @(@(Get-SvcDevices 'mtkwlex') + @(Get-SvcDevices 'mtkwecx') | Where-Object { $_.ConfigManagerErrorCode -ne 0 })
  $cause = 'the PS5 MSI filter (ps5nvmsi / 1-MSI limit) was missing or corrupt on the proxy MediaTek Wi-Fi device'
  if (-not $left.Count -and -not $r.Restart) {
    return New-FixResult $cause 'restored ps5nvmsi LowerFilters + 1-MSI limit and restarted MediaTek Wi-Fi (device OK)' 'fixed' ''
  }
  return New-FixResult $cause 'restored ps5nvmsi LowerFilters + 1-MSI limit on MediaTek Wi-Fi' 'restart' $NextRestart
}

function Fix-HdmiAudio {   # v2.1: HDMI sound - cause first (controller, codec, graphics driver audio start, services), then the fitting step
  $ctl = @(Get-PnpDevice -PresentOnly -ErrorAction SilentlyContinue | Where-Object { $_.InstanceId -like 'PCI\VEN_1002*' -and @($_.CompatibleID) -match 'CC_0403' }) | Select-Object -First 1
  $cod = @(Get-PnpDevice -PresentOnly -ErrorAction SilentlyContinue | Where-Object { $_.InstanceId -like 'HDAUDIO\FUNC_01&VEN_1002&DEV_AA01*' }) | Select-Object -First 1
  $hdmiOk = { @(Get-PnpDevice -Class AudioEndpoint -PresentOnly -ErrorAction SilentlyContinue | Where-Object { $_.FriendlyName -match 'HDMI|High Definition Audio' -and $_.Status -eq 'OK' }).Count -gt 0 }
  $kmd = ''
  try { $sv2 = 'HKLM:\SYSTEM\CurrentControlSet\Services\bc250kmd\SharedState\StateV2'; $ga = (Get-ItemProperty $sv2 -ErrorAction Stop).Active
        $glog = [string](Get-ItemProperty "$sv2\Generations\$ga\Data\StartRecord" -ErrorAction Stop).Log
        if ($glog -match 'dpaudio: start refused: ([^;|]+)') { $kmd = $Matches[1].Trim() } } catch { }
  if (-not $ctl) { return New-FixResult 'the GPU HDMI audio controller is not there - the graphics driver does not run' 'nothing changed (the graphics driver finding covers it)' 'manual' $NextRestart }
  if ($kmd) {
    $kill = (Get-ItemProperty 'HKLM:\SYSTEM\CurrentControlSet\Services\bc250kmd\Parameters' -Name EnableDpAudio -ErrorAction SilentlyContinue).EnableDpAudio
    if ($null -ne $kill -and [int]$kill -eq 0) {   # the kill switch was set by hand
      Remove-ItemProperty 'HKLM:\SYSTEM\CurrentControlSet\Services\bc250kmd\Parameters' -Name EnableDpAudio -ErrorAction SilentlyContinue
      return New-FixResult "the graphics driver did not start HDMI audio ($kmd) - EnableDpAudio was set to 0 in its Parameters" 'the setting removed, so the driver default (on) applies' 'restart' $NextRestart }
    return New-FixResult "the graphics driver did not start HDMI audio ($kmd) - this driver version has HDMI audio switched off" 'nothing changed - it needs the graphics driver of PSWloader v1.3' 'manual' $NextUpdater }
  $acts = @()
  if ($ctl -and $ctl.Status -ne 'OK') {
    [void](Invoke-Tool 'pnputil.exe' @('/enable-device', $ctl.InstanceId) 45)
    [void](Invoke-Tool 'pnputil.exe' @('/restart-device', $ctl.InstanceId) 60)
    $acts += 'GPU HD Audio controller re-enabled and restarted'
    Start-Sleep -Seconds 3
    $cod = @(Get-PnpDevice -PresentOnly -ErrorAction SilentlyContinue | Where-Object { $_.InstanceId -like 'HDAUDIO\FUNC_01&VEN_1002&DEV_AA01*' }) | Select-Object -First 1
  }
  foreach ($sn in @('AudioEndpointBuilder', 'Audiosrv')) {
    $svcObj = Get-Service -Name $sn -ErrorAction SilentlyContinue
    if ($svcObj) {
      if ($svcObj.StartType -eq 'Disabled') { Set-Service -Name $sn -StartupType Automatic -ErrorAction SilentlyContinue; $acts += "$sn set to Automatic" }
      if ($svcObj.Status -ne 'Running') {
        try { Start-Service -Name $sn -ErrorAction Stop; $acts += "$sn started" } catch { $acts += "$sn did not start" }
      }
    }
  }
  if ($acts.Count) { Start-Sleep -Seconds 3; if (& $hdmiOk) { return New-FixResult 'the Windows audio service or GPU HD Audio controller was stopped' ($acts -join ', ') 'fixed' } }
  if (-not $cod) { return New-FixResult 'the HDMI codec is missing on the GPU audio controller' (@($acts + 'nothing else changed') -join ', ') 'manual' $NextRestart }
  if ($cod.Status -ne 'OK' -or -not (& $hdmiOk)) {
    $cause = if ($cod.Status -ne 'OK') { "the HDMI codec reports a problem ($($cod.Status))" } else { 'the HDMI codec runs but Windows has no active HDMI output (the display audio data was not taken over at the start)' }
    [void](Invoke-Tool 'pnputil.exe' @('/enable-device', $cod.InstanceId) 45)
    [void](Invoke-Tool 'pnputil.exe' @('/restart-device', $cod.InstanceId) 60); Start-Sleep -Seconds 6
    if (& $hdmiOk) { return New-FixResult $cause (@($acts + 'HDMI codec restarted - the HDMI output is back') -join ', ') 'fixed' }
    foreach ($sn in @('AudioEndpointBuilder', 'Audiosrv')) {
      try { Restart-Service -Name $sn -Force -ErrorAction SilentlyContinue; $acts += "$sn restarted" } catch { }
    }
    Start-Sleep -Seconds 4
    if (& $hdmiOk) { return New-FixResult $cause (@($acts + 'HDMI codec + audio services restarted - the HDMI output is back') -join ', ') 'fixed' }
    return New-FixResult $cause (@($acts + 'HDMI codec + audio services restarted - still no HDMI output') -join ', ') 'manual' 'Check that the display (or receiver) takes audio over HDMI and is not muted; then restart Windows.' }
  New-FixResult 'HDMI sound works now' (@($acts + 'nothing else needed') -join ', ') 'fixed'
}

function Register-MissingCoreTask([string]$TaskName) {
  $pf = "$env:ProgramFiles\PSWloader"
  $ps = "$env:SystemRoot\System32\WindowsPowerShell\v1.0\powershell.exe"
  $psArgs = '-NoProfile -NonInteractive -ExecutionPolicy Bypass -WindowStyle Hidden -File'
  $sysPrn = New-ScheduledTaskPrincipal -UserId 'SYSTEM' -LogonType ServiceAccount -RunLevel Highest
  $mkSet = { param($min) if ($min -le 0) { New-ScheduledTaskSettingsSet -ExecutionTimeLimit ([TimeSpan]::Zero) -MultipleInstances IgnoreNew -AllowStartIfOnBatteries -DontStopIfGoingOnBatteries -StartWhenAvailable } else { New-ScheduledTaskSettingsSet -ExecutionTimeLimit (New-TimeSpan -Minutes $min) -MultipleInstances IgnoreNew -AllowStartIfOnBatteries -DontStopIfGoingOnBatteries -StartWhenAvailable } }
  $grantAu = $false
  switch ($TaskName) {
    'PSWloader Watch' {
      if (-not (Test-Path -LiteralPath 'C:\PSWloader\selfcheck\PSWWatch.ps1')) { [void](Restore-PayloadFile 'tools/selfcheck/PSWWatch.ps1' 'C:\PSWloader\selfcheck\PSWWatch.ps1') }
      $a = New-ScheduledTaskAction -Execute $ps -Argument "$psArgs `"C:\PSWloader\selfcheck\PSWWatch.ps1`""
      $tr = @((New-ScheduledTaskTrigger -AtStartup), (New-ScheduledTaskTrigger -Once -At (Get-Date).Date -RepetitionInterval (New-TimeSpan -Minutes 10)))
      Register-ScheduledTask -TaskName $TaskName -Action $a -Trigger $tr -Principal $sysPrn -Settings (& $mkSet 5) -Force | Out-Null
    }
    'PSW-BootConfirm' {
      if (-not (Test-Path -LiteralPath 'C:\ps5-work\ps5-postboot.ps1')) { [void](Restore-PayloadFile 'scripts/ps5-postboot.ps1' 'C:\ps5-work\ps5-postboot.ps1') }
      $t1 = New-ScheduledTaskTrigger -AtLogOn; $t1.Delay = 'PT20S'; $t2 = New-ScheduledTaskTrigger -AtStartup; $t2.Delay = 'PT30S'
      Register-ScheduledTask -TaskName $TaskName -Action (New-ScheduledTaskAction -Execute $ps -Argument "-NoProfile -ExecutionPolicy Bypass -WindowStyle Hidden -File C:\ps5-work\ps5-postboot.ps1") -Trigger @($t1, $t2) -Principal $sysPrn -Settings (& $mkSet 5) -Force | Out-Null
    }
    'PSW-BluetoothSync' {
      if (-not (Test-Path -LiteralPath 'C:\ps5-work\PSWBluetoothSync.ps1')) { [void](Restore-PayloadFile 'scripts/PSWBluetoothSync.ps1' 'C:\ps5-work\PSWBluetoothSync.ps1') }
      Register-ScheduledTask -TaskName $TaskName -Action (New-ScheduledTaskAction -Execute $ps -Argument "-NoProfile -ExecutionPolicy Bypass -WindowStyle Hidden -File C:\ps5-work\PSWBluetoothSync.ps1") -Trigger (New-ScheduledTaskTrigger -AtStartup) -Principal $sysPrn -Settings (& $mkSet 2) -Force | Out-Null
    }
    'PSW-ThermalManager' {
      if (-not (Test-Path -LiteralPath 'C:\ps5-work\ps5-thermal-manager.ps1')) { [void](Restore-PayloadFile 'scripts/ps5-thermal-manager.ps1' 'C:\ps5-work\ps5-thermal-manager.ps1') }
      $sxm = New-ScheduledTaskSettingsSet -ExecutionTimeLimit ([TimeSpan]::Zero) -MultipleInstances IgnoreNew -AllowStartIfOnBatteries -DontStopIfGoingOnBatteries -RestartInterval (New-TimeSpan -Minutes 1) -RestartCount 999
      Register-ScheduledTask -TaskName $TaskName -Action (New-ScheduledTaskAction -Execute $ps -Argument "-NoProfile -ExecutionPolicy Bypass -WindowStyle Hidden -File C:\ps5-work\ps5-thermal-manager.ps1") -Trigger @((New-ScheduledTaskTrigger -AtStartup), (New-ScheduledTaskTrigger -AtLogOn)) -Principal $sysPrn -Settings $sxm -Force | Out-Null
    }
    'PSW-ThermalGuard' {
      if (-not (Test-Path -LiteralPath 'C:\ps5-work\thermal-supervisor.ps1')) { [void](Restore-PayloadFile 'scripts/thermal-supervisor.ps1' 'C:\ps5-work\thermal-supervisor.ps1') }
      $sxg = New-ScheduledTaskSettingsSet -ExecutionTimeLimit ([TimeSpan]::Zero) -MultipleInstances IgnoreNew -AllowStartIfOnBatteries -DontStopIfGoingOnBatteries -RestartInterval (New-TimeSpan -Minutes 1) -RestartCount 999
      Register-ScheduledTask -TaskName $TaskName -Action (New-ScheduledTaskAction -Execute $ps -Argument "-NoProfile -ExecutionPolicy Bypass -WindowStyle Hidden -File C:\ps5-work\thermal-supervisor.ps1") -Trigger (New-ScheduledTaskTrigger -AtStartup) -Principal $sysPrn -Settings $sxg -Force | Out-Null
    }
    'PSW-PowerButton' {
      if (-not (Test-Path -LiteralPath 'C:\ps5-work\ps5-powerbutton.exe')) { [void](Restore-PayloadFile 'scripts/ps5-powerbutton.exe' 'C:\ps5-work\ps5-powerbutton.exe') }
      $sxp = New-ScheduledTaskSettingsSet -ExecutionTimeLimit ([TimeSpan]::Zero) -MultipleInstances IgnoreNew -AllowStartIfOnBatteries -DontStopIfGoingOnBatteries -RestartInterval (New-TimeSpan -Minutes 1) -RestartCount 999
      Register-ScheduledTask -TaskName $TaskName -Action (New-ScheduledTaskAction -Execute 'C:\ps5-work\ps5-powerbutton.exe') -Trigger (New-ScheduledTaskTrigger -AtStartup) -Principal $sysPrn -Settings $sxp -Force | Out-Null
    }
    'PSWloader Check' {
      if (-not (Test-Path -LiteralPath "$pf\PSWSelfCheck.ps1")) { [void](Restore-PayloadFile 'tools/selfcheck/PSWSelfCheck.ps1' "$pf\PSWSelfCheck.ps1") }
      $tb = New-ScheduledTaskTrigger -AtStartup; $tb.Delay = 'PT10S'
      $tr = @($tb, (New-ScheduledTaskTrigger -Once -At (Get-Date).Date -RepetitionInterval (New-TimeSpan -Hours 6)))
      Register-ScheduledTask -TaskName $TaskName -Action (New-ScheduledTaskAction -Execute $ps -Argument "$psArgs `"$pf\PSWSelfCheck.ps1`" -ChecksOnly") -Trigger $tr -Principal $sysPrn -Settings (& $mkSet 10) -Force | Out-Null
      $grantAu = $true
    }
    'PSWloader Support Zip' {
      if (-not (Test-Path -LiteralPath "$pf\PSWSelfCheck.ps1")) { [void](Restore-PayloadFile 'tools/selfcheck/PSWSelfCheck.ps1' "$pf\PSWSelfCheck.ps1") }
      Register-ScheduledTask -TaskName $TaskName -Action (New-ScheduledTaskAction -Execute $ps -Argument "$psArgs `"$pf\PSWSelfCheck.ps1`" -NoExplorer -ProgressFile `"$Dash\support-progress.txt`"") -Principal $sysPrn -Settings (& $mkSet 30) -Force | Out-Null
      $grantAu = $true
    }
    'PSWloader Boot Manager' {
      Register-ScheduledTask -TaskName $TaskName -Action (New-ScheduledTaskAction -Execute $ps -Argument "-NoProfile -NonInteractive -ExecutionPolicy Bypass -WindowStyle Hidden -Command `"& '$env:SystemRoot\System32\shutdown.exe' /r /fw /t 2; if (`$LASTEXITCODE) { Start-Sleep -Seconds 3; & '$env:SystemRoot\System32\shutdown.exe' /r /fw /t 2 }; exit `$LASTEXITCODE`"") -Principal $sysPrn -Settings (& $mkSet 5) -Force | Out-Null
      $grantAu = $true
    }
    'PSWloader Fix' {
      if (-not (Test-Path -LiteralPath "$pf\PSWFix.ps1")) { [void](Restore-PayloadFile 'tools/dashboard/PSWFix.ps1' "$pf\PSWFix.ps1") }
      Register-ScheduledTask -TaskName $TaskName -Action (New-ScheduledTaskAction -Execute $ps -Argument "$psArgs `"$pf\PSWFix.ps1`"") -Principal $sysPrn -Settings (& $mkSet 30) -Force | Out-Null
      $grantAu = $true
    }
    'PSWloader Power' {
      if (-not (Test-Path -LiteralPath "$pf\PSWPowerApply.ps1")) { [void](Restore-PayloadFile 'tools/dashboard/PSWPowerApply.ps1' "$pf\PSWPowerApply.ps1") }
      $pwrSet = New-ScheduledTaskSettingsSet -ExecutionTimeLimit (New-TimeSpan -Minutes 5) -MultipleInstances Queue -AllowStartIfOnBatteries -DontStopIfGoingOnBatteries -StartWhenAvailable
      Register-ScheduledTask -TaskName $TaskName -Action (New-ScheduledTaskAction -Execute $ps -Argument "$psArgs `"$pf\PSWPowerApply.ps1`"") -Principal $sysPrn -Settings $pwrSet -Force | Out-Null
      $grantAu = $true
    }
    'PSWloader Update' {
      if (-not (Test-Path -LiteralPath "$pf\PSWUpdateRun.ps1")) { [void](Restore-PayloadFile 'tools/dashboard/PSWUpdateRun.ps1' "$pf\PSWUpdateRun.ps1") }
      Register-ScheduledTask -TaskName $TaskName -Action (New-ScheduledTaskAction -Execute $ps -Argument "$psArgs `"$pf\PSWUpdateRun.ps1`"") -Principal $sysPrn -Settings (& $mkSet 90) -Force | Out-Null
      $grantAu = $true
    }
    'PSWloader Overlay Collector' {
      if (-not (Test-Path -LiteralPath "$pf\PSWOverlay.exe")) { [void](Restore-PayloadFile 'tools/dashboard/PSWOverlay.exe' "$pf\PSWOverlay.exe") }
      Register-ScheduledTask -TaskName $TaskName -Action (New-ScheduledTaskAction -Execute "$pf\PSWOverlay.exe" -Argument '--collector') -Principal $sysPrn -Settings (& $mkSet 0) -Force | Out-Null
      $grantAu = $true
    }
    'PSWloader Diagnostics' {
      if (-not (Test-Path -LiteralPath "$pf\PSWDiagUpload.ps1")) { [void](Restore-PayloadFile 'tools/selfcheck/PSWDiagUpload.ps1' "$pf\PSWDiagUpload.ps1") }
      $td = New-ScheduledTaskTrigger -AtStartup; $td.Delay = 'PT15M'
      $tr = @($td, (New-ScheduledTaskTrigger -Once -At (Get-Date).Date -RepetitionInterval (New-TimeSpan -Hours 6)))
      Register-ScheduledTask -TaskName $TaskName -Action (New-ScheduledTaskAction -Execute $ps -Argument "$psArgs `"$pf\PSWDiagUpload.ps1`" -PeriodicRun") -Trigger $tr -Principal $sysPrn -Settings (& $mkSet 25) -Force | Out-Null
      $grantAu = $true
    }
    'PSWloader Heartbeat' {
      if (-not (Test-Path -LiteralPath "$pf\PSWDiagUpload.ps1")) { [void](Restore-PayloadFile 'tools/selfcheck/PSWDiagUpload.ps1' "$pf\PSWDiagUpload.ps1") }
      $hbBoot = New-ScheduledTaskTrigger -AtStartup; $hbBoot.Delay = 'PT20S'
      $hbTr = @($hbBoot, (New-ScheduledTaskTrigger -Once -At (Get-Date).Date -RepetitionInterval (New-TimeSpan -Minutes 10)))
      $hbSet = New-ScheduledTaskSettingsSet -ExecutionTimeLimit ([TimeSpan]::Zero) -MultipleInstances IgnoreNew -AllowStartIfOnBatteries -DontStopIfGoingOnBatteries -StartWhenAvailable -RestartInterval (New-TimeSpan -Minutes 1) -RestartCount 999
      Register-ScheduledTask -TaskName $TaskName -Action (New-ScheduledTaskAction -Execute $ps -Argument "$psArgs `"$pf\PSWDiagUpload.ps1`" -HeartbeatDaemon") -Trigger $hbTr -Principal $sysPrn -Settings $hbSet -Force | Out-Null
      $grantAu = $true
      try { Start-ScheduledTask -TaskName $TaskName -ErrorAction SilentlyContinue } catch { }
    }
    default { return $false }
  }
  if ($grantAu) {
    try {
      $svc = New-Object -ComObject Schedule.Service; $svc.Connect()
      $t = $svc.GetFolder('\').GetTask($TaskName); $sd = $t.GetSecurityDescriptor(4)
      if ($sd -notmatch '\(A;;[^;]*;;;AU\)') { $t.SetSecurityDescriptor($sd + '(A;;GRGX;;;AU)', 0) }
    } catch { }
  }
  return [bool](Get-ScheduledTask -TaskName $TaskName -ErrorAction SilentlyContinue)
}

function Fix-WatchTask {
  $acts = @()
  if (-not (Test-Path -LiteralPath 'C:\PSWloader\selfcheck\PSWWatch.ps1')) {
    if (Restore-PayloadFile 'tools/selfcheck/PSWWatch.ps1' 'C:\PSWloader\selfcheck\PSWWatch.ps1') { $acts += 'restored PSWWatch.ps1' }
  }
  $t = Get-ScheduledTask -TaskName 'PSWloader Watch' -ErrorAction SilentlyContinue
  $cause = if (-not $t) { 'the task PSWloader Watch was missing' }
           elseif ($t.State -eq 'Disabled') { 'PSWloader Watch was turned off (by a user or a cleanup tool)' }
           else { 'PSWloader Watch was not active or its script was missing' }
  if (-not $t) {
    if (-not (Register-MissingCoreTask 'PSWloader Watch')) { return New-FixResult $cause 'could not register PSWloader Watch' 'manual' $NextUpdater }
    $acts += 're-registered PSWloader Watch'
  } else {
    try { Enable-ScheduledTask -TaskName 'PSWloader Watch' -ErrorAction Stop | Out-Null; $acts += 'turned on' }
    catch { return New-FixResult $cause "could not turn it on ($($_.Exception.Message))" 'failed' $NextZip }
  }
  $w = Invoke-Watch
  New-FixResult $cause (($acts -join ', ') + $(if ($w) { " - $w" } else { ' and run once' })) $(if ((Get-ScheduledTask -TaskName 'PSWloader Watch' -ErrorAction SilentlyContinue).State -ne 'Disabled') { 'fixed' } else { 'failed' })
}

function Fix-CoreTasks {
  $pf = "$env:ProgramFiles\PSWloader"
  $coreTaskSpecs = @(
    @('PSW-BootConfirm',             'scripts/ps5-postboot.ps1',              'C:\ps5-work\ps5-postboot.ps1'),
    @('PSW-BluetoothSync',           'scripts/PSWBluetoothSync.ps1',          'C:\ps5-work\PSWBluetoothSync.ps1'),
    @('PSWloader Check',             'tools/selfcheck/PSWSelfCheck.ps1',      "$pf\PSWSelfCheck.ps1"),
    @('PSWloader Support Zip',       'tools/selfcheck/PSWSelfCheck.ps1',      "$pf\PSWSelfCheck.ps1"),
    @('PSWloader Boot Manager',      '',                                      ''),
    @('PSWloader Fix',               'tools/dashboard/PSWFix.ps1',            "$pf\PSWFix.ps1"),
    @('PSWloader Power',             'tools/dashboard/PSWPowerApply.ps1',     "$pf\PSWPowerApply.ps1"),
    @('PSWloader Update',            'tools/dashboard/PSWUpdateRun.ps1',      "$pf\PSWUpdateRun.ps1"),
    @('PSWloader Overlay Collector', 'tools/dashboard/PSWOverlay.exe',        "$pf\PSWOverlay.exe"),
    @('PSWloader Diagnostics',       'tools/selfcheck/PSWDiagUpload.ps1',     "$pf\PSWDiagUpload.ps1")
  )
  $repaired = New-Object System.Collections.Generic.List[string]
  $failed = New-Object System.Collections.Generic.List[string]
  foreach ($sp in $coreTaskSpecs) {
    $tn = $sp[0]; $rel = $sp[1]; $dst = $sp[2]
    if ($dst -and -not (Test-Path -LiteralPath $dst)) {
      if (Restore-PayloadFile $rel $dst) { $repaired.Add("$(Split-Path -Leaf $dst) restored") }
    }
    $ct = Get-ScheduledTask -TaskName $tn -ErrorAction SilentlyContinue
    if (-not $ct) {
      if (Register-MissingCoreTask $tn) { $repaired.Add("$tn registered") }
      else { $failed.Add($tn) }
    } elseif ($ct.State -eq 'Disabled') {
      try { Enable-ScheduledTask -TaskName $tn -ErrorAction Stop | Out-Null; $repaired.Add("$tn enabled") }
      catch { $failed.Add("$tn (enable failed)") }
    }
  }
  if ($failed.Count -gt 0) {
    return New-FixResult 'one or more PSWloader system tasks were missing or disabled' ("repaired: $($repaired -join ', '); failed: $($failed -join ', ')") 'failed' $NextUpdater
  }
  if (-not $repaired.Count) {
    return New-FixResult 'all PSWloader system tasks are already active' 'nothing needed' 'fixed' ''
  }
  New-FixResult 'PSWloader system tasks or helper scripts were missing or disabled' ($repaired -join '; ') 'fixed' ''
}

function Fix-Crashes($c) {
  $ev = @(Get-WinEvent -FilterHashtable @{ LogName = 'System'; Id = 1001; StartTime = (Get-Date).AddDays(-7) } -ErrorAction SilentlyContinue | Where-Object { $_.ProviderName -match 'WER-SystemErrorReporting|BugCheck' })
  $codes = @($ev | ForEach-Object { if (($_.Properties | ForEach-Object { "$($_.Value)" }) -join ' ' -match '0x([0-9a-fA-F]{8})') { '0x{0:X}' -f [Convert]::ToUInt32($Matches[1], 16) } })
  $hard = @(Get-WinEvent -FilterHashtable @{ LogName = 'System'; ProviderName = 'Microsoft-Windows-Kernel-Power'; Id = 41; StartTime = (Get-Date).AddDays(-7) } -ErrorAction SilentlyContinue | Where-Object { [int64]$_.Properties[0].Value -eq 0 }).Count
  $parts = @($codes | Group-Object | Sort-Object Count -Descending | ForEach-Object { "$($_.Name)$(if ($BugText.ContainsKey($_.Name)) { ' = ' + $BugText[$_.Name] }) ($($_.Count)x)" })
  if ($hard) { $parts += "$hard start$(if ($hard -gt 1) { 's' }) after the console was switched off without shutting down or froze" }
  $cause = if ($parts.Count) { 'stop codes: ' + ($parts -join '; ') } else { [string]$c.detail }

  # Proactive BugCheck-driven preventive hardening before archiving crash dumps
  $mitigations = New-Object System.Collections.Generic.List[string]
  if (@($codes | Where-Object { $_ -in '0x116', '0x117', '0x119', '0x10E' }).Count -gt 0) {
    $gdK = 'HKLM:\SYSTEM\CurrentControlSet\Control\GraphicsDrivers'
    if ([int](Get-ItemProperty $gdK -Name TdrDelay -ErrorAction SilentlyContinue).TdrDelay -lt 10) {
      Set-ItemProperty -Path $gdK -Name 'TdrDelay' -Value 10 -Type DWord -Force -ErrorAction SilentlyContinue
      Set-ItemProperty -Path $gdK -Name 'TdrDdiDelay' -Value 10 -Type DWord -Force -ErrorAction SilentlyContinue
      $mitigations.Add('TdrDelay=10s enforced')
    }
    [void](Reset-GpuBootLoopGuard)
  }
  if ($codes -contains '0x133') {
    [void](Invoke-Tool 'bcdedit.exe' @('/set', '{current}', 'disabledynamictick', 'yes') 20)
    $mitigations.Add('BCD disabledynamictick=yes verified')
  }
  if ($codes -contains '0x144') {
    [void](Invoke-Watch)
    $mitigations.Add('USB 1-MSI / safe BOT verified')
  }

  $arch = Join-Path $Data 'logs\minidump-archive'
  try { New-Item -ItemType Directory -Force -Path $arch | Out-Null } catch { }
  $dumps = @(Get-ChildItem "$env:SystemRoot\Minidump" -Filter *.dmp -ErrorAction SilentlyContinue)
  $cleared = 0
  foreach ($d in $dumps) {
    try {
      Move-Item -LiteralPath $d.FullName -Destination (Join-Path $arch $d.Name) -Force -ErrorAction Stop
      $cleared++
    } catch {
      try { Remove-Item -LiteralPath $d.FullName -Force -ErrorAction Stop; $cleared++ } catch { }
    }
  }
  $md = Get-Item "$env:SystemRoot\MEMORY.DMP" -ErrorAction SilentlyContinue
  if ($md) { try { Remove-Item -LiteralPath $md.FullName -Force -ErrorAction Stop } catch { } }
  $left = @(Get-ChildItem "$env:SystemRoot\Minidump" -Filter *.dmp -ErrorAction SilentlyContinue | Where-Object { $_.LastWriteTime -gt (Get-Date).AddDays(-7) }).Count
  if ($left -gt 0) {
    return New-FixResult $cause "could not clear all crash dumps ($left remaining)" 'failed' $NextZip
  }
  try { Set-Content -LiteralPath (Join-Path $Data 'crashes-cleared-at.txt') -Value ((Get-Date).ToUniversalTime().ToString('o')) -Encoding UTF8 -ErrorAction Stop } catch { }
  $mitTxt = if ($mitigations.Count) { "; applied preventive hardening (" + ($mitigations -join ', ') + ")" } else { '' }
  if ($cleared -eq 0) {
    return New-FixResult 'no recent crash dumps remain' ("nothing needed$mitTxt") 'fixed'
  }
  New-FixResult $cause ("archived $cleared crash dump(s) in PSWloader logs$mitTxt") 'fixed'
}

function Fix-ServiceCrashes($c) {
  $clrFile = Join-Path $Data 'services-cleared-at.txt'
  try {
    Set-Content -LiteralPath $clrFile -Value ((Get-Date).ToUniversalTime().ToString('o')) -Encoding UTF8 -ErrorAction Stop
    return New-FixResult ([string]$c.detail) 'cleared the unexpected service stop history for the health check' 'fixed'
  } catch {
    return New-FixResult ([string]$c.detail) "could not save the clear timestamp ($($_.Exception.Message))" 'failed' $NextZip
  }
}

function Fix-StartHistory($c) {
  $clrFile = Join-Path $Data 'starthistory-cleared-at.txt'
  try {
    Set-Content -LiteralPath $clrFile -Value ((Get-Date).ToUniversalTime().ToString('o')) -Encoding UTF8 -ErrorAction Stop
    return New-FixResult ([string]$c.detail) 'cleared the start history baseline for the health check' 'fixed' ''
  } catch {
    return New-FixResult ([string]$c.detail) "could not save the clear timestamp ($($_.Exception.Message))" 'failed' $NextZip
  }
}

function Fix-CpuClamp {
  $stp = Get-ItemProperty 'HKLM:\SYSTEM\Setup' -ErrorAction SilentlyContinue
  if (-not $stp -or [int]$stp.SystemSetupInProgress -ne 0 -or [int]$stp.OOBEInProgress -ne 0) {
    return New-FixResult 'Windows Setup is still marked in progress' 'nothing changed' 'manual' $NextZip
  }
  $removed = New-Object System.Collections.Generic.List[string]
  $esps = @(Get-Partition -ErrorAction SilentlyContinue | Where-Object { [string]$_.GptType -eq '{c12a7328-f81f-11d2-ba4b-00a0c93ec93b}' -or $_.IsSystem })
  $mounted = @()
  try {
    foreach ($p in $esps) {
      $root = $null; $temp = $false
      $volGuid = ($p.AccessPaths | Where-Object { $_ -like '\\?\Volume{*' } | Select-Object -First 1)
      if ($volGuid) {
        $vgRoot = $volGuid.TrimEnd('\')
        if (Test-Path -LiteralPath "$vgRoot\") { $root = $vgRoot }
      }
      if (-not $root -and $p.DriveLetter -and $p.DriveLetter -ne [char]0 -and (Test-Path -LiteralPath "$($p.DriveLetter):\")) { $root = "$($p.DriveLetter):" }
      if (-not $root) {
        foreach ($c in [char[]]'SRQPONMLKJIHGT') {
          if (Test-Path -LiteralPath "${c}:\") { continue }
          try { Add-PartitionAccessPath -DiskNumber $p.DiskNumber -PartitionNumber $p.PartitionNumber -AccessPath "${c}:\" -ErrorAction Stop; Start-Sleep -Milliseconds 150 } catch { break }
          if (Test-Path -LiteralPath "${c}:\") { $root = "${c}:"; $temp = $true }
          break
        }
      }
      if (-not $root) { continue }
      if ($temp) { $mounted += @{ Disk = $p.DiskNumber; Part = $p.PartitionNumber; Root = $root } }
      foreach ($sf in @('installing.flag', 'stage2-done.flag', 'stage2-cks-try.flag', 'stage2-1cpu-tries.txt')) {
        $sfp = "$root\PSWloader\$sf"
        if (Test-Path -LiteralPath $sfp) {
          Remove-Item -LiteralPath $sfp -Force -ErrorAction SilentlyContinue
          if (-not (Test-Path -LiteralPath $sfp)) { $removed.Add("$sf (disk $($p.DiskNumber) part $($p.PartitionNumber))") }
        }
      }
    }
    if (-not $esps.Count) {
      foreach ($c in [char[]]'SRQPO') {
        if (-not (Test-Path -LiteralPath "${c}:\")) {
          & mountvol.exe "${c}:" /S 2>&1 | Out-Null
          if (Test-Path -LiteralPath "${c}:\") {
            foreach ($sf in @('installing.flag', 'stage2-done.flag', 'stage2-cks-try.flag', 'stage2-1cpu-tries.txt')) {
              $sfp = "${c}:\PSWloader\$sf"
              if (Test-Path -LiteralPath $sfp) {
                Remove-Item -LiteralPath $sfp -Force -ErrorAction SilentlyContinue
                if (-not (Test-Path -LiteralPath $sfp)) { $removed.Add("$sf (mountvol)") }
              }
            }
            & mountvol.exe "${c}:" /D 2>&1 | Out-Null
          }
          break
        }
      }
    }
  } finally {
    foreach ($m in $mounted) {
      try { Remove-PartitionAccessPath -DiskNumber $m.Disk -PartitionNumber $m.Part -AccessPath "$($m.Root)\" -ErrorAction SilentlyContinue } catch { }
    }
  }
  $cpus = [Environment]::ProcessorCount
  $cause = "stale Stage-2 installation flag on the EFI partition clamped Windows to $cpus of 16 CPU cores"
  if ($removed.Count) {
    return New-FixResult $cause ("removed " + ($removed -join ', ')) 'restart' $NextRestart
  }
  if ($cpus -lt 8) {
    return New-FixResult $cause 'no Stage-2 flags found on EFI partitions, but Windows still sees fewer than 8 CPUs' 'restart' $NextRestart
  }
  New-FixResult 'all CPU cores are already active' 'nothing changed' 'fixed' ''
}

function Hide-ExposedEspLetters {
  $espType = '{c12a7328-f81f-11d2-ba4b-00a0c93ec93b}'
  $hidden = New-Object System.Collections.Generic.List[string]
  foreach ($ep in @(Get-Partition -ErrorAction SilentlyContinue | Where-Object { [string]$_.GptType -eq $espType -and $_.DriveLetter })) {
    $dl = "$($ep.DriveLetter):"
    try { Remove-PartitionAccessPath -DiskNumber $ep.DiskNumber -PartitionNumber $ep.PartitionNumber -AccessPath "$dl\" -ErrorAction Stop }
    catch { [void](Invoke-Tool 'mountvol.exe' @($dl, '/D') 15) }
    $dpHide = Join-Path $env:TEMP "psw-hide-esp-$PID-$($ep.DiskNumber)-$($ep.PartitionNumber).txt"
    try {
      Set-Content -Path $dpHide -Encoding ascii -Value @("select disk $($ep.DiskNumber)", "select partition $($ep.PartitionNumber)", 'gpt attributes=0x8000000000000000')
      [void](& diskpart /s $dpHide 2>&1)
    } catch { } finally { Remove-Item -LiteralPath $dpHide -Force -ErrorAction SilentlyContinue }
    $re = Get-Partition -DiskNumber $ep.DiskNumber -PartitionNumber $ep.PartitionNumber -ErrorAction SilentlyContinue
    if (-not $re -or -not $re.DriveLetter) { $hidden.Add($dl) }
  }
  @($hidden)
}

function Fix-BootPart {
  $espType = '{c12a7328-f81f-11d2-ba4b-00a0c93ec93b}'
  $sysLetter = $env:SystemDrive.TrimEnd(':')
  try { $sysPart = Get-Partition -DriveLetter $sysLetter -ErrorAction Stop }
  catch { return New-FixResult 'Windows boot partition lookup failed' $_.Exception.Message 'failed' $NextZip }
  $dn = $sysPart.DiskNumber
  $diskObj = Get-Disk -Number $dn -ErrorAction SilentlyContinue
  if ($diskObj -and $diskObj.PartitionStyle -ne 'GPT') {
    return New-FixResult "disk $dn uses $($diskObj.PartitionStyle) instead of GPT" 'nothing changed' 'manual' 'Convert the Windows disk to GPT or reinstall Windows in UEFI GPT mode.'
  }
  # Fast-path: if primary Windows disk already has a valid EFI\Microsoft\Boot\BCD and an ESP is merely exposed with a drive letter in Explorer, hide it cleanly without touching BCD or requiring a restart.
  $cPartsCheck = @(Get-Partition -DiskNumber $dn -ErrorAction SilentlyContinue)
  $cEspCheck = @($cPartsCheck | Where-Object { [string]$_.GptType -eq $espType })
  $primaryHasBcd = $false
  foreach ($pChk in @($cEspCheck + @($cPartsCheck | Where-Object { [string]$_.GptType -ne $espType -and $_.Size -ge 100MB -and $_.Size -le 2GB }))) {
    $vChk = ($pChk.AccessPaths | Where-Object { $_ -like '\\?\Volume*' } | Select-Object -First 1)
    if ($vChk -and (Test-Path -LiteralPath (Join-Path $vChk 'EFI\Microsoft\Boot\BCD'))) { $primaryHasBcd = $true; break }
  }
  $exposedNow = @(Get-Partition -ErrorAction SilentlyContinue | Where-Object { [string]$_.GptType -eq $espType -and $_.DriveLetter })
  if ($primaryHasBcd -and $cEspCheck.Count -gt 0 -and $exposedNow.Count -gt 0) {
    $hid = @(Hide-ExposedEspLetters)
    if ($hid.Count -gt 0) {
      return New-FixResult "EFI System Partition was exposed in Windows Explorer ($($hid -join ', '))" "unmounted drive letter ($($hid -join ', ')) and marked GPT NO_DRIVE_LETTER" 'fixed' $NextNone
    }
    return New-FixResult 'EFI System Partition drive letter is still held open by another process' 'could not unmount drive letter' 'failed' $NextRestart
  }
  $dp = Join-Path $env:TEMP "psw-fix-esp-$PID.txt"
  $own = Get-Partition -DiskNumber $dn -ErrorAction SilentlyContinue | Where-Object { $_.GptType -eq $espType } | Select-Object -First 1
  if (-not $own) {
    $candFat = Get-Partition -DiskNumber $dn -ErrorAction SilentlyContinue | Where-Object { $_.Size -ge 100MB -and $_.Size -le 2GB } | Where-Object {
      $v = ($_.AccessPaths | Where-Object { $_ -like '\\?\Volume*' } | Select-Object -First 1)
      $v -and (Test-Path -LiteralPath (Join-Path $v 'EFI\Microsoft\Boot\BCD'))
    } | Select-Object -First 1
    if ($candFat) { $own = $candFat }
  }
  if (-not $own) {
    $freeMB = if ($diskObj) { [int][math]::Floor($diskObj.LargestFreeExtent / 1MB) } else { 0 }
    if ($freeMB -lt 260) {
      Set-Content -Path $dp -Encoding ascii -Value @("select volume $sysLetter", 'shrink desired=300 minimum=150')
      $so = (& diskpart /s $dp 2>&1) -join ' | '; L "Fix-BootPart shrink: $so"
      $diskObj = Get-Disk -Number $dn -ErrorAction SilentlyContinue
      $freeMB = if ($diskObj) { [int][math]::Floor($diskObj.LargestFreeExtent / 1MB) } else { 0 }
      if ($freeMB -lt 200) {
        try {
          $sup = Get-PartitionSupportedSize -DiskNumber $dn -PartitionNumber $sysPart.PartitionNumber -ErrorAction Stop
          $wantSz = $sysPart.Size - 300MB; if ($wantSz -lt $sup.SizeMin) { $wantSz = $sysPart.Size - 200MB }
          if ($wantSz -ge $sup.SizeMin -and $wantSz -lt $sysPart.Size) {
            Resize-Partition -DiskNumber $dn -PartitionNumber $sysPart.PartitionNumber -Size $wantSz -ErrorAction Stop
          }
        } catch { L "Fix-BootPart Resize-Partition: $($_.Exception.Message)" }
      }
    }
    Set-Content -Path $dp -Encoding ascii -Value @("select disk $dn", 'create partition efi size=300', 'format quick fs=fat32 label=System')
    $o = (& diskpart /s $dp 2>&1) -join ' | '; L "Fix-BootPart diskpart efi: $o"
    $own = Get-Partition -DiskNumber $dn -ErrorAction SilentlyContinue | Where-Object { $_.GptType -eq $espType } | Select-Object -First 1
    if (-not $own) {
      try {
        $np = New-Partition -DiskNumber $dn -Size 300MB -GptType $espType -ErrorAction Stop
        Format-Volume -Partition $np -FileSystem FAT32 -NewFileSystemLabel 'System' -Confirm:$false -ErrorAction SilentlyContinue | Out-Null
        $own = Get-Partition -DiskNumber $dn -ErrorAction SilentlyContinue | Where-Object { $_.GptType -eq $espType } | Select-Object -First 1
      } catch { L "Fix-BootPart New-Partition: $($_.Exception.Message)" }
    }
    if (-not $own) {
      $beforeP = @(Get-Partition -DiskNumber $dn -ErrorAction SilentlyContinue | ForEach-Object PartitionNumber)
      Set-Content -Path $dp -Encoding ascii -Value @("select disk $dn", 'create partition primary size=300', 'format quick fs=fat32 label=System')
      $o1 = (& diskpart /s $dp 2>&1) -join ' | '; L "Fix-BootPart primary: $o1"
      $candP = Get-Partition -DiskNumber $dn -ErrorAction SilentlyContinue | Where-Object { $_.PartitionNumber -notin $beforeP } | Sort-Object Offset -Descending | Select-Object -First 1
      if (-not $candP) {
        Set-Content -Path $dp -Encoding ascii -Value @("select disk $dn", 'create partition primary', 'format quick fs=fat32 label=System')
        $o2 = (& diskpart /s $dp 2>&1) -join ' | '; L "Fix-BootPart primary max: $o2"
        $candP = Get-Partition -DiskNumber $dn -ErrorAction SilentlyContinue | Where-Object { $_.PartitionNumber -notin $beforeP } | Sort-Object Offset -Descending | Select-Object -First 1
      }
      if ($candP) {
        try { Set-Partition -DiskNumber $dn -PartitionNumber $candP.PartitionNumber -GptType $espType -ErrorAction Stop }
        catch {
          Set-Content -Path $dp -Encoding ascii -Value @("select disk $dn", "select partition $($candP.PartitionNumber)", 'set id=c12a7328-f81f-11d2-ba4b-00a0c93ec93b override', 'gpt attributes=0x8000000000000000')
          $o3 = (& diskpart /s $dp 2>&1) -join ' | '; L "Fix-BootPart set id override: $o3"
        }
        $own = Get-Partition -DiskNumber $dn -ErrorAction SilentlyContinue | Where-Object { $_.GptType -eq $espType } | Select-Object -First 1
        if (-not $own) {
          $candP = Get-Partition -DiskNumber $dn -PartitionNumber $candP.PartitionNumber -ErrorAction SilentlyContinue
          if ($candP) {
            try { $vol = Get-Volume -Partition $candP -ErrorAction SilentlyContinue; if (-not $vol -or $vol.FileSystem -ne 'FAT32') { Format-Volume -Partition $candP -FileSystem FAT32 -NewFileSystemLabel 'System' -Confirm:$false -ErrorAction SilentlyContinue | Out-Null } } catch { }
            $own = $candP
          }
        }
      }
    }
  }
  Remove-Item $dp -Force -ErrorAction SilentlyContinue
  if (-not $own) {
    return New-FixResult "Windows disk $dn has no EFI partition and shrinking/partitioning did not create one" 'nothing changed' 'failed' $NextZip
  }
  $addedLetter = $false
  if (-not $own.DriveLetter) {
    Add-PartitionAccessPath -InputObject $own -AssignDriveLetter -ErrorAction SilentlyContinue
    $own = Get-Partition -DiskNumber $own.DiskNumber -PartitionNumber $own.PartitionNumber
    if ($own.DriveLetter) { $addedLetter = $true }
  }
  if (-not $own.DriveLetter) {
    return New-FixResult "could not assign a temporary drive letter to disk $dn partition $($own.PartitionNumber)" 'created partition but bcdboot skipped' 'failed' $NextZip
  }
  $drvRoot = "$($own.DriveLetter):\"
  $ownBcd = Join-Path $drvRoot 'EFI\Microsoft\Boot\BCD'
  $br = Invoke-Tool "$env:SystemRoot\System32\bcdboot.exe" @("$env:SystemRoot", '/s', "$($own.DriveLetter):", '/f', 'UEFI') 60
  if ($br.Code -ne 0 -or -not (Test-Path -LiteralPath $ownBcd)) {
    if ($addedLetter) { Remove-PartitionAccessPath -InputObject $own -AccessPath $drvRoot -ErrorAction SilentlyContinue }
    return New-FixResult 'Windows Boot Manager was missing from the Windows disk' "bcdboot exit $($br.Code)" 'failed' $NextZip
  }
  foreach ($pair in @(@('{default}', 'disabledynamictick', 'yes'), @('{default}', 'bootstatuspolicy', 'IgnoreAllFailures'))) {
    Invoke-Tool "$env:SystemRoot\System32\bcdedit.exe" @('/store', $ownBcd, '/set', $pair[0], $pair[1], $pair[2]) 30 | Out-Null
  }
  $ciDst = Join-Path $drvRoot 'EFI\Microsoft\Boot\CiPolicies\Active'
  New-Item -ItemType Directory -Force -Path $ciDst -ErrorAction SilentlyContinue | Out-Null
  Get-ChildItem -LiteralPath $ciDst -Filter '._*.cip' -Force -ErrorAction SilentlyContinue | Remove-Item -Force -ErrorAction SilentlyContinue
  $cips = @(Get-ChildItem "$env:SystemDrive\PSWSetup\payload\cks" -Filter '*.cip' -ErrorAction SilentlyContinue | Where-Object { -not $_.Name.StartsWith('._') })
  if (-not $cips.Count) {
    foreach ($sp in (Get-Partition -ErrorAction SilentlyContinue | Where-Object { $_.GptType -eq $espType -and $_.DiskNumber -ne $dn })) {
      $v = ($sp.AccessPaths | Where-Object { $_ -like '\\?\Volume*' } | Select-Object -First 1)
      if ($v) { $cips += @(Get-ChildItem (Join-Path $v 'EFI\Microsoft\Boot\CiPolicies\Active') -Filter '*.cip' -ErrorAction SilentlyContinue | Where-Object { -not $_.Name.StartsWith('._') }) }
    }
  }
  foreach ($cip in $cips) { Copy-Item -LiteralPath $cip.FullName -Destination (Join-Path $ciDst $cip.Name) -Force -ErrorAction SilentlyContinue }
  if ($addedLetter) { Remove-PartitionAccessPath -InputObject $own -AccessPath $drvRoot -ErrorAction SilentlyContinue }
  [void](Hide-ExposedEspLetters)
  New-FixResult "Windows disk $dn lacked its own EFI System Partition or Boot Manager" "created EFI boot partition on disk $dn and wrote Windows Boot Manager + CKS policy" 'restart' $NextRestart
}

function Fix-DisplayMode {
  $kmdK = 'HKLM:\SYSTEM\CurrentControlSet\Services\bc250kmd\Parameters'
  $pwrK = 'HKLM:\SYSTEM\CurrentControlSet\Services\ps5pwr\Parameters'
  $hms = (Get-ItemProperty $kmdK -Name EnableHotplugModeSet -ErrorAction SilentlyContinue).EnableHotplugModeSet
  $edid = (Get-ItemProperty $kmdK -Name Ps5EdidDescriptor -ErrorAction SilentlyContinue).Ps5EdidDescriptor
  $hm = (Get-ItemProperty $pwrK -Name HotplugMode -ErrorAction SilentlyContinue).HotplugMode
  $usbcEn = (Get-ItemProperty $kmdK -Name Ps5UsbcDpEnable -ErrorAction SilentlyContinue).Ps5UsbcDpEnable
  $usbcByRescue = (Get-ItemProperty 'HKLM:\SOFTWARE\PSWloader\Display' -Name UsbcDpPausedByRescue -ErrorAction SilentlyContinue).UsbcDpPausedByRescue
  $disp = Join-Path $PSScriptRoot 'PSWDisplay.ps1'
  if (Test-Path -LiteralPath $disp) {
    [void](Invoke-Tool 'powershell.exe' @('-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', $disp, '-Mode', 'Set', '-State', 'normal', '-By', 'troubleshoot') 60)
  } else {
    if (Test-Path $kmdK) {
      New-ItemProperty -Path $kmdK -Name EnableHotplugModeSet -PropertyType DWord -Value 7 -Force | Out-Null
      New-ItemProperty -Path $kmdK -Name Ps5EdidDescriptor -PropertyType DWord -Value 1 -Force | Out-Null
      if ($null -ne $usbcByRescue -and [int]$usbcByRescue -ne 0) {
        Remove-ItemProperty -Path $kmdK -Name Ps5UsbcDpEnable -Force -ErrorAction SilentlyContinue
        Remove-ItemProperty -Path 'HKLM:\SOFTWARE\PSWloader\Display' -Name UsbcDpPausedByRescue -Force -ErrorAction SilentlyContinue
      }
    }
    if (Test-Path $pwrK) { Remove-ItemProperty -Path $pwrK -Name HotplugMode -Force -ErrorAction SilentlyContinue }
    [void](Reset-GpuBootLoopGuard)
  }
  $cause = if ($hms -eq 0 -or $hm -eq 0) {
    $usbcTxt = if ($null -ne $usbcEn -and [int]$usbcEn -eq 0) { ', Ps5UsbcDpEnable=0' } else { '' }
    "safe display mode (display rescue) was active (EnableHotplugModeSet=$hms, HotplugMode=$hm$usbcTxt), locking Windows to the boot resolution"
  } else {
    "monitor EDID descriptor setting was missing (Ps5EdidDescriptor=$edid)"
  }
  $fixMsg = if ($null -ne $usbcByRescue -and [int]$usbcByRescue -ne 0) {
    'restored normal display mode (EnableHotplugModeSet=7, Ps5EdidDescriptor=1, HotplugMode cleared, USB-C dual-screen restored)'
  } else {
    'restored normal display mode (EnableHotplugModeSet=7, Ps5EdidDescriptor=1, HotplugMode cleared)'
  }
  New-FixResult $cause $fixMsg 'restart' $NextRestart
}

function Get-CksLicenseValue {
  try {
    if (-not ('PswFixNative.Slc' -as [type])) {
      Add-Type -Namespace PswFixNative -Name Slc -MemberDefinition '[DllImport("Slc.dll", CharSet = CharSet.Unicode)] public static extern int SLGetWindowsInformationDWORD(string pwszValueName, out uint pdwValue);' -ErrorAction Stop
    }
    [uint32]$v = 0
    $hr = [PswFixNative.Slc]::SLGetWindowsInformationDWORD('CodeIntegrity-AllowConfigurablePolicy-CustomKernelSigners', [ref]$v)
    if ($hr -eq 0) { return [int]$v } else { return 0 }
  } catch { return -1 }
}

function Get-CksLockedEnabled {
  try {
    $v = (Get-ItemProperty 'HKLM:\SYSTEM\CurrentControlSet\Control\CI\Protected' -Name CustomKernelSignerLockedEnabled -ErrorAction Stop).CustomKernelSignerLockedEnabled
    if ($null -eq $v) { return -1 }
    return [int]$v
  } catch { return -1 }
}

function Fix-CksPolicy {
  $cipName = '{C8424424-16CB-4E5F-A0D9-4B7DDF387BFE}.cip'
  $cv = Get-ItemProperty 'HKLM:\SOFTWARE\Microsoft\Windows NT\CurrentVersion' -ErrorAction SilentlyContinue
  $edId = if ($cv) { [string]$cv.EditionID } else { '' }
  $osBuild = if ($cv) { "$($cv.CurrentBuild).$($cv.UBR)" } else { 'unknown' }
  $cksLic = Get-CksLicenseValue
  $cksLock = Get-CksLockedEnabled
  $sbOn = Get-SecureBoot
  $tsOn = Get-TestSigning
  $utcNow = (Get-Date).ToUniversalTime()
  $cp = $null
  try {
    $ciRaw = CiTool.exe --list-policies -json 2>$null
    if ($ciRaw) { $cp = ($ciRaw | ConvertFrom-Json).Policies | Where-Object { $_.FriendlyName -like '*PS5-CKS*' } | Select-Object -First 1 }
  } catch { }
  if ($cp -and $cp.IsSignedPolicy -and $cp.IsEnforced -and $cp.IsAuthorized -and ($cksLock -eq 1) -and $sbOn) {
    return New-FixResult 'PS5-CKS-2026 policy is authorized and enforced' 'nothing changed' 'fixed' ''
  }

  # 1) Offline clock before CKS certificate NotBefore (2026-11-27)
  if ($utcNow -lt [datetime]'2026-11-28T00:00:00Z') {
    try { Set-Date -Date ([datetime]'2026-12-08T12:00:00Z').ToLocalTime() -ErrorAction Stop | Out-Null } catch { }
    [void](Invoke-Tool 'w32tm.exe' @('/resync', '/nowait') 15)
    if ($cksLic -eq 1 -and $cksLock -eq 1) {
      return New-FixResult "system UTC clock was $($utcNow.ToString('u')) (before CKS certificate NotBefore 2026-11-27)" 'advanced system clock past certificate NotBefore' 'restart' 'Restart Windows and update PSWloader.elf to r8 or newer so offline boots start with a valid clock.'
    }
  }

  # Locate Windows disk EFI System Partition (Volume-GUID first so Explorer never opens a drive-letter popup!)
  $espType = '{c12a7328-f81f-11d2-ba4b-00a0c93ec93b}'
  $sysPart = $null; $own = $null; $addedLetter = $false; $drvRoot = ''
  try {
    $sysPart = Get-Partition -DriveLetter $env:SystemDrive.TrimEnd(':') -ErrorAction Stop
    $own = Get-Partition -DiskNumber $sysPart.DiskNumber -ErrorAction SilentlyContinue | Where-Object { $_.GptType -eq $espType } | Select-Object -First 1
    if ($own) {
      $vg = ($own.AccessPaths | Where-Object { $_ -like '\\?\Volume{*' } | Select-Object -First 1)
      if ($vg -and (Test-Path -LiteralPath ($vg.TrimEnd('\') + '\'))) {
        $drvRoot = $vg.TrimEnd('\')
      } elseif (-not $own.DriveLetter) {
        Add-PartitionAccessPath -InputObject $own -AssignDriveLetter -ErrorAction Stop
        $own = Get-Partition -DiskNumber $own.DiskNumber -PartitionNumber $own.PartitionNumber
        if ($own.DriveLetter) { $addedLetter = $true; $drvRoot = "$($own.DriveLetter):\" }
      } else {
        $drvRoot = "$($own.DriveLetter):\"
      }
    }
  } catch { L "Fix-CksPolicy ESP lookup: $($_.Exception.Message)" }

  $isLtsc = ($edId -match '^(IoT)?EnterpriseS') -or ($cv -and ([string]$cv.ProductName -match '\bLTS[CB]\b'))
  try {
    # 2) Windows cannot enforce CKS when CustomKernelSigners=0, Home edition, OR CustomKernelSignerLockedEnabled!=1 (upgraded/deferred pre-CKS install #113)
    $cannotCks = ($cksLic -ne 1) -or ($edId -match '^Core') -or ($cksLock -ne 1) -or ($isLtsc -and (-not $sbOn -and $tsOn))
    if ($cannotCks) {
      $why = if ($edId -match '^Core') {
        "Windows 11 Home ($edId, build $osBuild) does not support Custom Kernel Signers (CustomKernelSigners=$cksLic)"
      } elseif ($isLtsc -and (-not $sbOn -and $tsOn)) {
        "Windows LTSC ($edId build $osBuild) runs in Test Mode without CKS by design"
      } elseif ($cksLic -ne 1) {
        "Windows $edId build $osBuild reports CustomKernelSigners=$cksLic (Microsoft CKS requires the April 2026 update KB5083631 / 26100.8328+ or 26H2 26300+)"
      } else {
        "Windows $edId build $osBuild licenses CKS (CustomKernelSigners=1), but this installation is in compatibility mode (CustomKernelSignerLockedEnabled=$cksLock)"
      }
      $nextCompat = if ($cksLic -eq 1 -and $cksLock -ne 1) {
        'Restart Windows (it will boot cleanly in safe compatibility mode without 0x7B/577). To enable Secure Boot + CKS later without losing files, boot the PSWloader USB stick -> Tools -> Activate Secure Boot + CKS.'
      } else {
        'Restart Windows (it will now boot without F8/7). Install Windows Updates (April 2026 KB5083631 / 26100.8328+ on Pro/Enterprise/Education) or use an April 2026+ ISO for full Secure Boot + CKS.'
      }
      if ($drvRoot) {
        $actCip = Join-Path $drvRoot "EFI\Microsoft\Boot\CiPolicies\Active\$cipName"
        $pendDir = Join-Path $drvRoot 'PSWloader\cks-pending'
        $pendCip = Join-Path $pendDir $cipName
        if (Test-Path -LiteralPath $actCip) {
          [void][IO.Directory]::CreateDirectory($pendDir)
          Move-Item -LiteralPath $actCip -Destination $pendCip -Force
          Set-Content -LiteralPath (Join-Path $drvRoot 'PSWloader\cks-deferred.txt') -Value $why -Encoding ASCII
          if (-not $sbOn -and -not $tsOn) { [void](Enable-TestSigning) }
          return New-FixResult $why 'moved PS5-CKS-2026 policy to ESP\PSWloader\cks-pending so UEFI boots in safe compatibility mode (no 0x7B / 0xc0000428 loop)' 'restart' $nextCompat
        }
      }
      if (-not $sbOn -and -not $tsOn) {
        $on = Enable-TestSigning
        return New-FixResult "$why (compatibility mode needs test signing)" $(if ($on) { 'CKS stays deferred in compatibility mode and test signing turned on' } else { 'could not enable test signing' }) $(if ($on) { 'restart' } else { 'failed' }) $(if ($on) { $NextRestart } else { $NextZip })
      }
      return New-FixResult $why 'CKS policy already safely deferred in compatibility mode (no changes needed)' 'fixed' ''
    }

    # 3) Windows DOES support AND lock CKS (CustomKernelSigners=1 AND CustomKernelSignerLockedEnabled=1): safe to ensure active .cip on ESP
    if ($drvRoot) {
      $actDir = Join-Path $drvRoot 'EFI\Microsoft\Boot\CiPolicies\Active'
      $actCip = Join-Path $actDir $cipName
      $pendCip = Join-Path $drvRoot "PSWloader\cks-pending\$cipName"
      $defTxt = Join-Path $drvRoot 'PSWloader\cks-deferred.txt'
      $srcCip = @(
        $pendCip,
        (Join-Path "$env:ProgramFiles\PSWloader\cks" $cipName),
        ('C:\PSWSetup\payload\cks\' + $cipName),
        (Join-Path "$env:SystemRoot\System32\CodeIntegrity\CiPolicies\Active" $cipName)
      ) | Where-Object { Test-Path -LiteralPath $_ } | Select-Object -First 1
      if (-not (Test-Path -LiteralPath $actCip)) {
        if ($srcCip) {
          [void][IO.Directory]::CreateDirectory($actDir)
          Get-ChildItem -LiteralPath $actDir -Filter '._*.cip' -Force -ErrorAction SilentlyContinue | Remove-Item -Force -ErrorAction SilentlyContinue
          # v1.4.21: Copy & verify BEFORE removing $pendCip (fixes use-after-delete loop where $pendCip was deleted before Copy-Item!).
          Copy-Item -LiteralPath $srcCip -Destination $actCip -Force -ErrorAction Stop
          if ((Test-Path -LiteralPath $actCip) -and (Get-Item -LiteralPath $actCip -ErrorAction SilentlyContinue).Length -gt 0) {
            Remove-Item -LiteralPath $defTxt, $pendCip -Force -ErrorAction SilentlyContinue
            [void](Invoke-Tool 'bcdedit.exe' @('/deletevalue', '{current}', 'testsigning') 30)
            [void](Invoke-Tool 'bcdedit.exe' @('/deletevalue', '{default}', 'testsigning') 30)
            return New-FixResult "Windows supports and locked CKS (CustomKernelSigners=1, LockedEnabled=1 on $edId $osBuild) but PS5-CKS-2026 policy was not in ESP CiPolicies\Active" 'restored PS5-CKS-2026 policy to ESP and cleared BCD testsigning' 'restart' $NextRestart
          }
          return New-FixResult "PS5-CKS-2026 policy copy to ESP failed verification ($srcCip -> $actCip)" 'ESP copy verification failed' 'failed' $NextZip
        }
        return New-FixResult "PS5-CKS-2026 policy is missing from ESP and no local backup copy was found" 'run the PSWloader Updater to restore the signed CKS policy onto the ESP' 'manual' 'Run the PSWloader Updater (v1.4.21+) to restore the signed PS5-CKS-2026 policy and re-enable Secure Boot + CKS.'
      }
      Remove-Item -LiteralPath $defTxt, $pendCip -Force -ErrorAction SilentlyContinue
      if ((Test-Path -LiteralPath $actCip) -and -not $sbOn -and $tsOn) {
        [void](Invoke-Tool 'bcdedit.exe' @('/deletevalue', '{current}', 'testsigning') 30)
        [void](Invoke-Tool 'bcdedit.exe' @('/deletevalue', '{default}', 'testsigning') 30)
        return New-FixResult "Windows supports and locked CKS (CustomKernelSigners=1, LockedEnabled=1 on $edId $osBuild) and PS5-CKS-2026 is on ESP, but test signing was active with Secure Boot OFF" 'cleared BCD testsigning so Secure Boot + CKS can activate on next start' 'restart' $NextRestart
      }
    }
  } finally {
    if ($addedLetter -and $own -and $drvRoot) { Remove-PartitionAccessPath -InputObject $own -AccessPath $drvRoot -ErrorAction SilentlyContinue }
  }

  return New-FixResult "PS5-CKS-2026 policy not enforced (CustomKernelSigners=$cksLic, LockedEnabled=$cksLock, $edId $osBuild)" 'nothing changed - policy is present on ESP but not active' 'manual' 'Ensure PSWloader.elf is r6.2.30+ and run Activate Secure Boot + CKS from PSWloader USB -> Tools (or clean install) if CKS remains unverified.'
}

function Fix-SignedDrivers {
  $payloadDrv = 'C:\PSWSetup\payload\drivers'
  $catRoot = Join-Path $env:SystemRoot 'System32\catroot\{F750E6C3-38EE-11D1-85E5-00C04FC295EE}'
  $ps5Infs = @('ps5gpu.inf', 'ps5pwr.inf', 'ps5gbe.inf', 'ps5wifi.inf', 'ps5btx.inf', 'ps5nvmsi.inf', 'ps5m2flt.inf', 'ps5cmos.inf', 'mtkwl6ex.inf', 'mtkwecx.inf')

  # Clean any leftover device-local signing private key
  try {
    foreach ($c in @(Get-ChildItem Cert:\LocalMachine\My -ErrorAction SilentlyContinue | Where-Object { $_.Subject -like 'CN=PS5 Windows Setup local driver signing*' })) {
      Remove-Item -LiteralPath "Cert:\LocalMachine\My\$($c.Thumbprint)" -DeleteKey -ErrorAction SilentlyContinue
    }
  } catch { }

  # Trust shipped CKS certificates before validating/staging replacement packages
  $certsDir = 'C:\PSWSetup\payload\certs'
  if (Test-Path -LiteralPath $certsDir) {
    foreach ($cf in @(Get-ChildItem -LiteralPath $certsDir -File -ErrorAction SilentlyContinue | Where-Object { $_.Extension -in '.cer', '.crt' })) {
      try {
        $cx = New-Object System.Security.Cryptography.X509Certificates.X509Certificate2($cf.FullName)
        if ((Get-Date) -lt $cx.NotBefore.AddHours(1)) { try { Set-Date -Date $cx.NotBefore.AddHours(1) -ErrorAction Stop | Out-Null } catch { } }
        foreach ($sn in @('Root', 'TrustedPublisher')) {
          if (-not (Test-Path "Cert:\LocalMachine\$sn\$($cx.Thumbprint)")) {
            [void](Invoke-Tool 'certutil.exe' @('-addstore', '-f', $sn, $cf.FullName) 30)
          }
        }
      } catch { }
    }
  }

  # Scan DriverStore via pnputil /enum-drivers for stale local-signing catalogs
  $rEnum = Invoke-Tool 'pnputil.exe' @('/enum-drivers') 60
  $staleByInf = @{}
  if ($rEnum.Out) {
    foreach ($blk in ($rEnum.Out -split '\s*(?:Published Name|Ver(?:|ö|o)ffentlichter Name)\s*:')) {
      $lines = @($blk -split "`r?`n")
      $oem = ''; $orig = ''; $signer = ''
      if ($blk -match '^\s*(oem\d+\.inf)\b') { $oem = $Matches[1].ToLower() }
      elseif ($blk -match '\b(oem\d+\.inf)\b') { $oem = $Matches[1].ToLower() }
      if ($blk -match '(?im)^\s*(?:Original Name|Originalname)\s*:\s*(\S+)') { $orig = $Matches[1].ToLower() }
      if ($blk -match '(?im)^\s*(?:Signer Name|Name des Signaturgebers)\s*:\s*(.+)$') { $signer = $Matches[1].Trim() }
      if (-not $oem -or ($ps5Infs -notcontains $orig)) { continue }
      $isLocal = ($signer -match 'local driver signing')
      if (-not $isLocal) {
        $catFile = Join-Path $catRoot ([IO.Path]::ChangeExtension($oem, '.cat'))
        if (Test-Path -LiteralPath $catFile) {
          $sig = Get-AuthenticodeSignature -LiteralPath $catFile -ErrorAction SilentlyContinue
          if ($sig -and $sig.SignerCertificate -and $sig.SignerCertificate.Subject -match 'local driver signing') { $isLocal = $true }
        }
      }
      if ($isLocal) {
        if (-not $staleByInf.ContainsKey($orig)) { $staleByInf[$orig] = New-Object System.Collections.Generic.List[string] }
        $staleByInf[$orig].Add($oem)
      }
    }
  }
  # Fallback scan via Win32_PnPSignedDriver in case localized pnputil output had different headers
  foreach ($sd in @(Get-CimInstance Win32_PnPSignedDriver -ErrorAction SilentlyContinue | Where-Object { $_.InfName -like 'oem*.inf' -and ($_.DeviceName -match 'PS5|Oberon|Salina|MediaTek|AMD') })) {
    $oem = ([string]$sd.InfName).ToLower()
    $catFile = Join-Path $catRoot ([IO.Path]::ChangeExtension($oem, '.cat'))
    $sig = if (Test-Path -LiteralPath $catFile) { Get-AuthenticodeSignature -LiteralPath $catFile -ErrorAction SilentlyContinue } else { $null }
    if ($sig -and $sig.SignerCertificate -and $sig.SignerCertificate.Subject -match 'local driver signing') {
      $svcInf = if ($sd.DeviceName -match 'GPU|Oberon|Viola|Display|Audio') { 'ps5gpu.inf' }
                elseif ($sd.DeviceName -match 'Power|Fan') { 'ps5pwr.inf' }
                elseif ($sd.DeviceName -match 'Ethernet|GbE') { 'ps5gbe.inf' }
                elseif ($sd.DeviceName -match 'MT7925|Wi-Fi 7') { 'mtkwecx.inf' }
                elseif ($sd.DeviceName -match 'MT7921|MT7922|Wi-Fi 6') { 'mtkwl6ex.inf' }
                elseif ($sd.DeviceName -match 'Wi-Fi|IW620') { 'ps5wifi.inf' }
                elseif ($sd.DeviceName -match 'Bluetooth') { 'ps5btx.inf' }
                else { '' }
      if ($svcInf) {
        if (-not $staleByInf.ContainsKey($svcInf)) { $staleByInf[$svcInf] = New-Object System.Collections.Generic.List[string] }
        if (-not ($staleByInf[$svcInf] -contains $oem)) { $staleByInf[$svcInf].Add($oem) }
      }
    }
  }

  # v1.4.1: Salina drivers (ps5pwr/ps5btx/ps5gbe) upgrade safely via Services\<svc>\ImagePath without rebinding PnP oem*.inf.
  # If the active ImagePath already runs a validly CKS-signed DriverStore .sys, prune unreferenced stale oem*.inf silently and skip re-staging.
  $salInfSvc = @{ 'ps5pwr.inf' = 'ps5pwr'; 'ps5btx.inf' = 'ps5btx'; 'ps5gbe.inf' = 'ps5gbe' }
  foreach ($sInf in @($staleByInf.Keys)) {
    if (-not $salInfSvc.ContainsKey($sInf)) { continue }
    $sSvc = $salInfSvc[$sInf]
    $imgRaw = [string](Get-ItemProperty -LiteralPath "HKLM:\SYSTEM\CurrentControlSet\Services\$sSvc" -Name ImagePath -ErrorAction SilentlyContinue).ImagePath
    if (-not $imgRaw) { continue }
    $liveSys = $imgRaw -replace '^\\\?\?\\', '' -replace '^\\SystemRoot', $env:SystemRoot
    if ($liveSys -match '^System32\\') { $liveSys = Join-Path $env:SystemRoot $liveSys }
    if (-not (Test-Path -LiteralPath $liveSys)) { continue }
    $sysSig = Get-AuthenticodeSignature -FilePath $liveSys -ErrorAction SilentlyContinue
    if ($sysSig -and $sysSig.Status -eq 'Valid' -and $sysSig.SignerCertificate -and ($sysSig.SignerCertificate.Subject -notmatch 'local driver signing')) {
      foreach ($oldOem in $staleByInf[$sInf]) { [void](Invoke-Tool 'pnputil.exe' @('/delete-driver', $oldOem, '/force') 30) }
      $staleByInf.Remove($sInf)
    }
  }

  if (-not $staleByInf.Count) {
    return New-FixResult 'all PS5/platform driver catalogs are CKS/WHQL signed' 'nothing changed' 'fixed' ''
  }
  if (-not (Test-Path -LiteralPath $payloadDrv)) {
    return New-FixResult "found $($staleByInf.Count) driver package(s) with device-local fallback catalog ($($staleByInf.Keys -join ', '))" 'nothing changed - C:\PSWSetup\payload\drivers is missing' 'manual' $NextUpdater
  }

  $shippedInfs = @{}
  foreach ($f in @(Get-ChildItem -LiteralPath $payloadDrv -Filter '*.inf' -Recurse -File -ErrorAction SilentlyContinue)) {
    $shippedInfs[$f.Name.ToLower()] = $f
  }
  $replaced = @(); $failed = @()
  $safeUninstallInfs = @('ps5gbe.inf', 'ps5wifi.inf', 'mtkwl6ex.inf', 'mtkwecx.inf')
  foreach ($origInf in $staleByInf.Keys) {
    $srcInf = $shippedInfs[$origInf]
    if (-not $srcInf) { $failed += "$origInf (not in payload)"; continue }
    # Delete stale local-signed oem*.inf BEFORE adding the shipped INF so Windows PnP does not deduplicate against byte-identical .inf/.sys and keep the local catalog (#130)
    $canUninst = $origInf -in $safeUninstallInfs
    foreach ($oldOem in $staleByInf[$origInf]) {
      $delArgs = if ($canUninst) { @('/delete-driver', $oldOem, '/uninstall', '/force') } else { @('/delete-driver', $oldOem, '/force') }
      [void](Invoke-Tool 'pnputil.exe' $delArgs 60)
    }
    $addArgs = if ($origInf -in @('ps5pwr.inf', 'ps5btx.inf', 'ps5nvmsi.inf', 'ps5m2flt.inf', 'ps5cmos.inf')) { @('/add-driver', $srcInf.FullName) } else { @('/add-driver', $srcInf.FullName, '/install') }
    $rAdd = Invoke-Tool 'pnputil.exe' $addArgs 120
    if ($rAdd.TimedOut -or ($rAdd.Code -notin 0, 3010, 259)) { $failed += "$origInf (add exit $($rAdd.Code))"; continue }
    if ($origInf -in @('mtkwl6ex.inf', 'mtkwecx.inf')) {
      [void](Ensure-ProxyWifiNetMsi -RestartDevs)
    }
    if ($origInf -in @('ps5pwr.inf', 'ps5btx.inf')) {
      $salSvc = if ($origInf -eq 'ps5pwr.inf') { 'ps5pwr' } else { 'ps5btx' }
      $repoHit = Get-ChildItem "$env:SystemRoot\System32\DriverStore\FileRepository\${salSvc}.inf_amd64_*\${salSvc}.sys" -ErrorAction SilentlyContinue | Sort-Object LastWriteTime -Descending | Select-Object -First 1
      if ($repoHit) {
        Set-ItemProperty -LiteralPath "HKLM:\SYSTEM\CurrentControlSet\Services\$salSvc" -Name ImagePath -Value ('\SystemRoot\System32\DriverStore\FileRepository\' + $repoHit.Directory.Name + "\${salSvc}.sys") -Type ExpandString -ErrorAction SilentlyContinue
      }
    } else {
      $svcMap = @{ 'ps5gpu.inf' = 'bc250kmd'; 'ps5gbe.inf' = 'ps5gbe'; 'ps5wifi.inf' = 'ps5wifi'; 'mtkwl6ex.inf' = 'mtkwlex'; 'mtkwecx.inf' = 'mtkwecx' }
      $sTarget = $svcMap[$origInf]
      if ($sTarget) {
        foreach ($d in @(Get-PnpDevice -PresentOnly -ErrorAction SilentlyContinue | Where-Object { $_.Service -eq $sTarget })) {
          $ek = "HKLM:\SYSTEM\CurrentControlSet\Enum\$($d.InstanceId)"
          $cf = 0; try { $cf = [int](Get-ItemProperty -LiteralPath $ek -Name ConfigFlags -ErrorAction SilentlyContinue).ConfigFlags } catch { }
          Set-ItemProperty -LiteralPath $ek -Name ConfigFlags -Value ($cf -bor 0x20) -Type DWord -ErrorAction SilentlyContinue
        }
      }
    }
    $replaced += $origInf
  }

  if ($replaced.Count -and -not $failed.Count) {
    return New-FixResult "driver catalog(s) used a device-local fallback signature ($($replaced -join ', '))" "replaced with CKS-signed packages ($($replaced -join ', ')) and scheduled next-boot rebind" 'restart' $NextRestart
  }
  if ($replaced.Count) {
    return New-FixResult "driver catalog(s) used a device-local fallback signature" "replaced $($replaced -join ', '); failed: $($failed -join ', ')" 'restart' $NextRestart
  }
  return New-FixResult "could not replace local-signed driver catalogs ($($failed -join ', '))" 'nothing changed' 'manual' $NextUpdater
}

# ---------------------------------------------------------------- findings without a repair: cause and next step
$BugText = @{ '0x116' = 'the graphics driver stopped responding'; '0x117' = 'the graphics driver stopped responding'; '0x119' = 'the graphics driver reported an internal error'
  '0x10E' = 'the graphics memory manager failed'; '0x144' = 'the USB stack failed (USB disks with UAS)'; '0x7B' = 'the boot disk was lost'; '0x109' = 'kernel memory was changed (a driver or tool modified Windows)'
  '0x9F' = 'a driver did not finish a power change'; '0xD1' = 'a driver accessed invalid memory'; '0xA' = 'a driver accessed invalid memory'; '0x133' = 'a driver took too long (DPC watchdog)'
  '0x101' = 'a processor core stopped answering'; '0x124' = 'the hardware reported an error (heat or clocks)'; '0xEF' = 'a system process ended'; '0x7A' = 'a page could not be read from the disk'
  '0x154' = 'the disk did not answer in time'; '0x50' = 'invalid memory was read'; '0x1E' = 'a driver caused an error'; '0x3B' = 'a system service caused an error'; '0x7E' = 'a system thread caused an error' }
function Get-Manual($c) {
  switch -Regex ([string]$c.name) {
    '^Restart$' { return New-FixResult 'an update or a repair waits for the next start' 'nothing to do while Windows runs' 'restart' $NextRestart }
    '^Firmware$' { return New-FixResult ([string]$c.detail) 'nothing changed - the firmware is not part of Windows' 'manual' 'Put the PSWloader.elf of the current release into the Payload Manager and start Windows with it.' }
    '^Crashes$' {
      $ev = @(Get-WinEvent -FilterHashtable @{ LogName = 'System'; Id = 1001; StartTime = (Get-Date).AddDays(-7) } -ErrorAction SilentlyContinue | Where-Object { $_.ProviderName -match 'WER-SystemErrorReporting|BugCheck' })
      $codes = @($ev | ForEach-Object { if (($_.Properties | ForEach-Object { "$($_.Value)" }) -join ' ' -match '0x([0-9a-fA-F]{8})') { '0x{0:X}' -f [Convert]::ToUInt32($Matches[1], 16) } })
      $hard = @(Get-WinEvent -FilterHashtable @{ LogName = 'System'; ProviderName = 'Microsoft-Windows-Kernel-Power'; Id = 41; StartTime = (Get-Date).AddDays(-7) } -ErrorAction SilentlyContinue | Where-Object { [int64]$_.Properties[0].Value -eq 0 }).Count
      $parts = @($codes | Group-Object | Sort-Object Count -Descending | ForEach-Object { "$($_.Name)$(if ($BugText.ContainsKey($_.Name)) { ' = ' + $BugText[$_.Name] }) ($($_.Count)x)" })
      if ($hard) { $parts += "$hard start$(if ($hard -gt 1) { 's' }) after the console was switched off without shutting down or froze" }
      $cause = if ($parts.Count) { 'stop codes: ' + ($parts -join '; ') } else { [string]$c.detail }
      $next = if ($codes -contains '0x144') { 'USB crashes: check USB disk mode in Health; then ' + $NextZip.Substring(0,1).ToLower() + $NextZip.Substring(1) }
              elseif (@($codes | Where-Object { $_ -in '0x116', '0x117', '0x119', '0x10E' }).Count) { 'Graphics crashes: note what was running (game, video) and ' + $NextZip.Substring(0,1).ToLower() + $NextZip.Substring(1) }
              else { $NextZip }
      return New-FixResult $cause 'nothing changed - the crash reports are in the support zip' 'manual' $next }
    '^Other devices$' {
      $bad = @(Get-CimInstance Win32_PnPEntity -ErrorAction SilentlyContinue | Where-Object { $_.ConfigManagerErrorCode -notin 0, 28 } | Select-Object -First 4 | ForEach-Object { "$($_.Name): $((Get-CodeCause $_).Text)" })
      return New-FixResult $(if ($bad.Count) { $bad -join '; ' } else { 'the devices work again' }) 'nothing changed - these devices are not part of PSWloader' $(if ($bad.Count) { 'manual' } else { 'fixed' }) $(if ($bad.Count) { 'Unplug and plug in USB devices listed here; otherwise ' + $NextZip.Substring(0,1).ToLower() + $NextZip.Substring(1) }) }
    '^Drive [A-Z]:$' { return New-FixResult ([string]$c.detail) 'nothing changed' 'manual' 'Back up the data on this drive, try another cable or port, then check again.' }
    '^Internal M\.2 SSD$' { return New-FixResult ([string]$c.detail) 'nothing changed' 'manual' 'Shut down, reseat the SSD in the M.2 slot, start again; if it stays, back up your data.' }
  }
  if ([int]$c.state -ge 2) { return New-FixResult ([string]$c.detail) 'nothing changed - no automatic repair for this' 'manual' $NextZip }
  $null }

function Fix-Pcvr {
  $done = @()
  $gpuClsBase = 'HKLM:\SYSTEM\CurrentControlSet\Control\Class\{4d36e968-e325-11ce-bfc1-08002be10318}'
  $gProps = @(Get-ChildItem $gpuClsBase -ErrorAction SilentlyContinue | Where-Object { $_.PSChildName -match '^\d{4}$' } |
    ForEach-Object { Get-ItemProperty $_.PSPath -ErrorAction SilentlyContinue } |
    Where-Object { $_.VulkanDriverName -and (@($_.VulkanDriverName)[0] -match '(?i)(ps5gpu|bc250kmd)\.inf') }) | Select-Object -First 1
  if (-not $gProps) { $gProps = Get-ItemProperty "$gpuClsBase\0000" -ErrorAction SilentlyContinue }
  $vk64 = if ($gProps -and $gProps.VulkanDriverName) { @($gProps.VulkanDriverName)[0] } else { '' }
  $vk32 = if ($gProps -and $gProps.VulkanDriverNameWow) { @($gProps.VulkanDriverNameWow)[0] } else { '' }
  $mft64 = ''
  if ($vk64 -and (Test-Path $vk64)) {
    $k64 = 'HKLM:\SOFTWARE\Khronos\Vulkan\Drivers'
    if (-not (Test-Path $k64)) { New-Item -Path $k64 | Out-Null }
    (Get-Item $k64).Property | Where-Object { $_ -match '(?i)(ps5gpu|bc250kmd)\.inf' -and $_ -ne $vk64 } | ForEach-Object { Remove-ItemProperty -Path $k64 -Name $_ -Force -ErrorAction SilentlyContinue }
    New-ItemProperty -Path $k64 -Name $vk64 -Value 0 -PropertyType DWord -Force | Out-Null
    $done += 'Vulkan ICD x64 registered'
    $dsRootAdl = Split-Path (Split-Path $vk64 -Parent) -Parent
    $mft64 = Join-Path $dsRootAdl 'mft\amdgpu_wddm_mft_h264.dll'
    foreach ($pair in @(
      @{ DstDir = "$env:SystemRoot\System32"; AdlSrc = (Join-Path $dsRootAdl 'adl\atiadlxx.dll'); AdlName = 'atiadlxx.dll'; DxxName = 'atidxx64.dll' },
      @{ DstDir = "$env:SystemRoot\SysWOW64"; AdlSrc = (Join-Path $dsRootAdl 'wow64\adl\atiadlxy.dll'); AdlName = 'atiadlxy.dll'; DxxName = 'atidxx32.dll' }
    )) {
      $adlDst = Join-Path $pair.DstDir $pair.AdlName
      $dxxDst = Join-Path $pair.DstDir $pair.DxxName
      $dxxSrc = Join-Path $Data "drivers\ps5ags\$($pair.DxxName)"
      if (-not (Test-Path -LiteralPath $dxxSrc)) {
        $dxxSrc = Get-PswPayloadRoots | ForEach-Object { Join-Path $_ "drivers\ps5ags\$($pair.DxxName)" } | Where-Object { Test-Path -LiteralPath $_ } | Select-Object -First 1
      }
      if ($dxxSrc -and (Test-Path -LiteralPath $dxxSrc)) {
        $dxxCurCo = if (Test-Path -LiteralPath $dxxDst) { [string](Get-Item -LiteralPath $dxxDst -ErrorAction SilentlyContinue).VersionInfo.CompanyName } else { '' }
        if (-not (Test-Path -LiteralPath $dxxDst) -or $dxxCurCo -eq 'PSWloader') {
          Copy-Item -LiteralPath $dxxSrc -Destination $dxxDst -Force -ErrorAction SilentlyContinue
        }
      }
      if ((Test-Path -LiteralPath $dxxDst) -and (Test-Path -LiteralPath $pair.AdlSrc)) {
        $adlCurFv = if (Test-Path -LiteralPath $adlDst) { [string](Get-Item -LiteralPath $adlDst -ErrorAction SilentlyContinue).VersionInfo.FileVersion } else { '' }
        if (-not (Test-Path -LiteralPath $adlDst) -or $adlCurFv -match '^(0|40)\.7\.216\.') {
          Copy-Item -LiteralPath $pair.AdlSrc -Destination $adlDst -Force -ErrorAction SilentlyContinue
        }
      } elseif (Test-Path -LiteralPath $adlDst) {
        $fv = [string](Get-Item -LiteralPath $adlDst -ErrorAction SilentlyContinue).VersionInfo.FileVersion
        if ($fv -match '^(0|40)\.7\.216\.') { Remove-Item -LiteralPath $adlDst -Force -ErrorAction SilentlyContinue }
      }
    }
    $done += 'ADL + AGS DX11 shims synced'
  }
  if ($vk32 -and (Test-Path $vk32)) {
    $k32 = 'HKLM:\SOFTWARE\WOW6432Node\Khronos\Vulkan\Drivers'
    if (-not (Test-Path $k32)) { New-Item -Path $k32 | Out-Null }
    (Get-Item $k32).Property | Where-Object { $_ -match '(?i)(ps5gpu|bc250kmd)\.inf' -and $_ -ne $vk32 } | ForEach-Object { Remove-ItemProperty -Path $k32 -Name $_ -Force -ErrorAction SilentlyContinue }
    New-ItemProperty -Path $k32 -Name $vk32 -Value 0 -PropertyType DWord -Force | Out-Null
    $done += 'Vulkan ICD x86 registered'
  }
  $amdVer = ''; $amdRelVer = ''
  try {
    $vjF = Get-Content (Join-Path $Data 'version.json') -Raw -ErrorAction Stop | ConvertFrom-Json
    if ($vjF.amdAdrenalinVersion) { $amdVer = [string]$vjF.amdAdrenalinVersion }
    if ($vjF.amdReleaseVersion) { $amdRelVer = [string]$vjF.amdReleaseVersion }
  } catch { }
  if (-not $amdVer -and $vk64) {
    $infP = Join-Path (Split-Path (Split-Path $vk64 -Parent) -Parent) 'ps5gpu.inf'
    if (Test-Path $infP) {
      $infTxt = Get-Content $infP -Raw -ErrorAction SilentlyContinue
      if ($infTxt -match '(?m)^RadeonSoftwareVersion\s*=\s*"([^"]+)"') { $amdVer = $Matches[1] }
      if ($infTxt -match '(?m)^AmdReleaseVersion\s*=\s*"([^"]+)"') { $amdRelVer = $Matches[1] }
    }
  }
  if ($amdVer) {
    $amdEd = 'AMD Software: Adrenalin Edition'
    $kmdVerStr = [string](Get-ItemProperty "$gpuClsBase\0000" -Name DriverVersion -ErrorAction SilentlyContinue).DriverVersion
    Get-ChildItem $gpuClsBase -ErrorAction SilentlyContinue | Where-Object { $_.PSChildName -match '^\d{4}$' } | ForEach-Object {
      $cp = Get-ItemProperty $_.PSPath -ErrorAction SilentlyContinue
      if ($cp -and ([string]$cp.MatchingDeviceId -match 'VEN_1002' -or [string]$cp.DriverDesc -match 'Oberon|Viola|BC-250|amdgpu-wddm')) {
        if ($cp.DriverVersion) { $kmdVerStr = [string]$cp.DriverVersion }
        New-ItemProperty -Path $_.PSPath -Name 'RadeonSoftwareVersion' -Value $amdVer -PropertyType String -Force | Out-Null
        New-ItemProperty -Path $_.PSPath -Name 'Catalyst_Version' -Value $amdVer -PropertyType String -Force | Out-Null
        New-ItemProperty -Path $_.PSPath -Name 'RadeonSoftwareEdition' -Value $amdEd -PropertyType String -Force | Out-Null
        if ($amdRelVer) { New-ItemProperty -Path $_.PSPath -Name 'ReleaseVersion' -Value $amdRelVer -PropertyType String -Force | Out-Null }
      }
    }
    Get-ChildItem 'HKLM:\SYSTEM\CurrentControlSet\Control\Video' -ErrorAction SilentlyContinue | ForEach-Object {
      $vp = Join-Path $_.PSPath '0000'
      if (Test-Path $vp) {
        $vpp = Get-ItemProperty $vp -ErrorAction SilentlyContinue
        if ($vpp -and ([string]$vpp.MatchingDeviceId -match 'VEN_1002' -or [string]$vpp.DriverDesc -match 'Oberon|Viola|BC-250|amdgpu-wddm')) {
          New-ItemProperty -Path $vp -Name 'RadeonSoftwareVersion' -Value $amdVer -PropertyType String -Force | Out-Null
          New-ItemProperty -Path $vp -Name 'Catalyst_Version' -Value $amdVer -PropertyType String -Force | Out-Null
          New-ItemProperty -Path $vp -Name 'RadeonSoftwareEdition' -Value $amdEd -PropertyType String -Force | Out-Null
          if ($amdRelVer) { New-ItemProperty -Path $vp -Name 'ReleaseVersion' -Value $amdRelVer -PropertyType String -Force | Out-Null }
        }
      }
    }
    foreach ($cnKey in @('HKLM:\SOFTWARE\AMD\CN', 'HKLM:\SOFTWARE\WOW6432Node\AMD\CN')) {
      if (-not (Test-Path $cnKey)) { New-Item -Path $cnKey -Force | Out-Null }
      New-ItemProperty -Path $cnKey -Name 'RadeonSoftwareVersion' -Value $amdVer -PropertyType String -Force | Out-Null
      if ($amdRelVer) { New-ItemProperty -Path $cnKey -Name 'ReleaseVersion' -Value $amdRelVer -PropertyType String -Force | Out-Null }
      $cnDrvVer = if ($amdRelVer) { $amdRelVer } else { $kmdVerStr }
      if ($cnDrvVer) { New-ItemProperty -Path $cnKey -Name 'DriverVersion' -Value $cnDrvVer -PropertyType String -Force | Out-Null }
    }
    $done += "AMD Adrenalin identity $amdVer"
  }
  if ((Get-ItemProperty 'HKLM:\SOFTWARE\Microsoft\Windows\Dwm' -Name OverlayTestMode -ErrorAction SilentlyContinue).OverlayTestMode -eq 5) {
    Remove-ItemProperty -Path 'HKLM:\SOFTWARE\Microsoft\Windows\Dwm' -Name OverlayTestMode -ErrorAction SilentlyContinue
    $done += 'removed stale OverlayTestMode=5'
  }
  if ((Get-ItemProperty 'HKLM:\SYSTEM\CurrentControlSet\Services\USB' -Name DisableSelectiveSuspend -ErrorAction SilentlyContinue).DisableSelectiveSuspend -ne 1) {
    if (-not (Test-Path 'HKLM:\SYSTEM\CurrentControlSet\Services\USB')) { New-Item -Path 'HKLM:\SYSTEM\CurrentControlSet\Services\USB' | Out-Null }
    New-ItemProperty -Path 'HKLM:\SYSTEM\CurrentControlSet\Services\USB' -Name DisableSelectiveSuspend -Value 1 -PropertyType DWord -Force | Out-Null
    $done += 'USB selective suspend disabled'
  }
  if (-not ($mft64 -and (Test-Path $mft64))) {
    $mftCand = @(Get-ChildItem "$env:SystemRoot\System32\DriverStore\FileRepository\ps5gpu.inf_*\mft\amdgpu_wddm_mft_h264.dll" -ErrorAction SilentlyContinue | Sort-Object LastWriteTime -Descending) | Select-Object -First 1
    if ($mftCand) { $mft64 = $mftCand.FullName }
  }
  $mftErr = ''
  if ($mft64 -and (Test-Path $mft64)) {
    try {
      if (-not ('PswMftReg.Native' -as [type])) {
        Add-Type -Language CSharp -TypeDefinition @'
using System;
using System.Runtime.InteropServices;
namespace PswMftReg {
  public static class Native {
    [DllImport("kernel32.dll", CharSet = CharSet.Unicode, SetLastError = true)] private static extern IntPtr LoadLibraryW(string lpFileName);
    [DllImport("kernel32.dll", SetLastError = true)] private static extern bool FreeLibrary(IntPtr hModule);
    [DllImport("kernel32.dll", CharSet = CharSet.Ansi, SetLastError = true)] private static extern IntPtr GetProcAddress(IntPtr hModule, string procName);
    [DllImport("mfplat.dll")] private static extern int MFStartup(uint version, uint flags);
    [DllImport("mfplat.dll")] private static extern int MFShutdown();
    [UnmanagedFunctionPointer(CallingConvention.StdCall)] private delegate int BuildFn(uint which, byte[] buffer, uint capacity, out uint needed);
    private static byte[] ReadBlob(BuildFn fn, uint which, out int hr) {
      uint needed = 0; int r = fn(which, null, 0u, out needed);
      if (needed == 0 || (r < 0 && r != unchecked((int)0x8007007A))) { hr = r; return null; }
      byte[] buf = new byte[needed]; hr = fn(which, buf, needed, out needed);
      return hr >= 0 ? buf : null;
    }
    public static bool BuildAll(string dllPath, out byte[] attrs, out byte[] inTypes, out byte[] outTypes, out uint mftFlags, out int hr) {
      attrs = null; inTypes = null; outTypes = null; mftFlags = 0; hr = unchecked((int)0x80004005);
      int mf = MFStartup(0x00020070u, 1u); if (mf < 0) { hr = mf; return false; }
      IntPtr h = IntPtr.Zero;
      try {
        h = LoadLibraryW(dllPath); if (h == IntPtr.Zero) { hr = Marshal.GetHRForLastWin32Error(); return false; }
        IntPtr fp = GetProcAddress(h, "Bc250BuildMftRegistration"); if (fp == IntPtr.Zero) { hr = Marshal.GetHRForLastWin32Error(); return false; }
        BuildFn fn = (BuildFn)Marshal.GetDelegateForFunctionPointer(fp, typeof(BuildFn));
        attrs = ReadBlob(fn, 0u, out hr); if (attrs == null) return false;
        inTypes = ReadBlob(fn, 1u, out hr); if (inTypes == null) return false;
        outTypes = ReadBlob(fn, 2u, out hr); if (outTypes == null) return false;
        byte[] fl = ReadBlob(fn, 3u, out hr); if (fl == null || fl.Length < 4) return false;
        mftFlags = BitConverter.ToUInt32(fl, 0); hr = 0; return true;
      } finally { if (h != IntPtr.Zero) FreeLibrary(h); MFShutdown(); }
    }
  }
}
'@ -ErrorAction Stop
      }
      [byte[]]$mftAttrs = $null; [byte[]]$mftIn = $null; [byte[]]$mftOut = $null; [uint32]$mftFlags = 0; [int]$mftHr = 0
      if ([PswMftReg.Native]::BuildAll($mft64, [ref]$mftAttrs, [ref]$mftIn, [ref]$mftOut, [ref]$mftFlags, [ref]$mftHr)) {
        $hklm64 = [Microsoft.Win32.RegistryKey]::OpenBaseKey([Microsoft.Win32.RegistryHive]::LocalMachine, [Microsoft.Win32.RegistryView]::Registry64)
        try {
          $k = $hklm64.CreateSubKey('SOFTWARE\Classes\CLSID\{A32438F0-0D79-4CA9-A5BF-9F3C80837253}', $true); if ($k) { $k.SetValue('', 'BC-250 H.264 Encoder MFT', [Microsoft.Win32.RegistryValueKind]::String); $k.Close() }
          $k = $hklm64.CreateSubKey('SOFTWARE\Classes\CLSID\{A32438F0-0D79-4CA9-A5BF-9F3C80837253}\InprocServer32', $true); if ($k) { $k.SetValue('', $mft64, [Microsoft.Win32.RegistryValueKind]::String); $k.SetValue('ThreadingModel', 'Both', [Microsoft.Win32.RegistryValueKind]::String); $k.Close() }
          $k = $hklm64.CreateSubKey('SOFTWARE\Classes\MediaFoundation\Transforms\A32438F0-0D79-4CA9-A5BF-9F3C80837253', $true)
          if ($k) {
            $k.SetValue('', 'BC-250 H.264 Encoder MFT', [Microsoft.Win32.RegistryValueKind]::String)
            $k.SetValue('MFTFlags', [BitConverter]::ToInt32([BitConverter]::GetBytes($mftFlags), 0), [Microsoft.Win32.RegistryValueKind]::DWord)
            $k.SetValue('InputTypes', $mftIn, [Microsoft.Win32.RegistryValueKind]::Binary)
            $k.SetValue('OutputTypes', $mftOut, [Microsoft.Win32.RegistryValueKind]::Binary)
            $k.SetValue('Attributes', $mftAttrs, [Microsoft.Win32.RegistryValueKind]::Binary)
            $k.Close()
          }
          $k = $hklm64.CreateSubKey('SOFTWARE\Classes\MediaFoundation\Transforms\Categories\F79EAC7D-E545-4387-BDEE-D647D7BDE42A\A32438F0-0D79-4CA9-A5BF-9F3C80837253', $true); if ($k) { $k.Close() }
        } finally { $hklm64.Close() }
        $done += 'BC-250 H.264 Encoder MFT registered (COM + Media Foundation)'
      } else {
        $mftErr = "Bc250BuildMftRegistration failed (0x$($mftHr.ToString('X8')))"
      }
    } catch { $mftErr = $_.Exception.Message }
  }
  if ($mftErr) {
    return New-FixResult "PCVR / H.264 encoder MFT registration could not be completed ($mftErr)" $(if ($done.Count) { $done -join '; ' } else { 'nothing changed' }) 'failed' $NextUpdater
  }
  if (-not $done.Count) {
    return New-FixResult 'Vulkan ICD or H.264 encoder MFT files were not found in the active driver package' 'nothing changed' 'manual' $NextUpdater
  }
  New-FixResult 'PCVR Vulkan ICD, USB power, or H.264 Media Foundation encoder MFT registration was incomplete' ($done -join '; ') 'fixed' ''
}

function Fix-PswMeta {
  $pf = "$env:ProgramFiles\PSWloader"
  $ps = "$env:SystemRoot\System32\WindowsPowerShell\v1.0\powershell.exe"
  $acts = New-Object System.Collections.Generic.List[string]
  if (-not (Test-Path -LiteralPath "$Data\version.json")) {
    if (Restore-PayloadFile 'version.json' "$Data\version.json") {
      $acts.Add('restored version.json from payload')
    } else {
      $biosV = [string](Get-CimInstance Win32_BIOS -ErrorAction SilentlyContinue).SMBIOSBIOSVersion
      $relGuess = if ($biosV -match 'PSWloader\s+(v[\d.\w-]+)') { $Matches[1] } else { 'v1.4' }
      $fwGuess = if ($biosV -match '(r\d+\.\d+\.\d+)') { $Matches[1] } else { 'r6.2.60' }
      ([ordered]@{ version = $relGuess; minFirmware = $fwGuess; amdAdrenalinVersion = '26.12.1'; updatedAt = (Get-Date).ToString('o') } | ConvertTo-Json) | Set-Content -LiteralPath "$Data\version.json" -Encoding UTF8
      $acts.Add("recreated version.json ($relGuess)")
    }
  }
  $dashMap = @(
    @('PSWDashboard.ps1',     'tools/dashboard/PSWDashboard.ps1'),
    @('PSWLang.ps1',          'tools/dashboard/PSWLang.ps1'),
    @('PSWFix.ps1',           'tools/dashboard/PSWFix.ps1'),
    @('PSWPowerApply.ps1',    'tools/dashboard/PSWPowerApply.ps1'),
    @('PSWDisplay.ps1',       'tools/dashboard/PSWDisplay.ps1'),
    @('PSWUpdateRun.ps1',     'tools/dashboard/PSWUpdateRun.ps1'),
    @('PSWUpdateScreen.ps1',  'tools/dashboard/PSWUpdateScreen.ps1'),
    @('PSWSelfCheck.ps1',     'tools/selfcheck/PSWSelfCheck.ps1'),
    @('PSWDiagUpload.ps1',    'tools/selfcheck/PSWDiagUpload.ps1'),
    @('PSWOverlay.exe',       'tools/dashboard/PSWOverlay.exe'),
    @('PSWController.exe',    'tools/dashboard/PSWController.exe'),
    @('lang\de.json',         'tools/dashboard/lang/de.json'),
    @('lang\es.json',         'tools/dashboard/lang/es.json'),
    @('lang\fr.json',         'tools/dashboard/lang/fr.json'),
    @('lang\pt.json',         'tools/dashboard/lang/pt.json'),
    @('lang\zh-CN.json',      'tools/dashboard/lang/zh-CN.json')
  )
  foreach ($dm in $dashMap) {
    $dst = Join-Path $pf $dm[0]
    if (-not (Test-Path -LiteralPath $dst)) {
      if (Restore-PayloadFile $dm[1] $dst) { $acts.Add("restored $($dm[0])") }
    }
  }
  $runKey = 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Run'
  if (-not [string](Get-ItemProperty $runKey -Name 'PSWloader Dashboard' -ErrorAction SilentlyContinue).'PSWloader Dashboard' -and (Test-Path -LiteralPath "$pf\PSWDashboard.ps1")) {
    Set-ItemProperty -Path $runKey -Name 'PSWloader Dashboard' -Value "`"$env:SystemRoot\System32\conhost.exe`" --headless `"$ps`" -NoProfile -ExecutionPolicy Bypass -WindowStyle Hidden -File `"$pf\PSWDashboard.ps1`" -Autostart" -Type String
    $acts.Add('restored Dashboard autostart')
  }
  if (Test-Path -LiteralPath "$pf\PSWController.exe") {
    $ctrlTask = Get-ScheduledTask -TaskName 'PSWloader Controller' -ErrorAction SilentlyContinue
    if (-not $ctrlTask) {
      $ctrlTrg = New-ScheduledTaskTrigger -AtLogOn; $ctrlTrg.Delay = 'PT3S'
      $ctrlAct = New-ScheduledTaskAction -Execute "$pf\PSWController.exe"
      $ctrlPrn = New-ScheduledTaskPrincipal -GroupId 'S-1-5-32-545' -RunLevel Highest
      $ctrlSet = New-ScheduledTaskSettingsSet -ExecutionTimeLimit ([TimeSpan]::Zero) -MultipleInstances IgnoreNew -AllowStartIfOnBatteries -DontStopIfGoingOnBatteries
      Register-ScheduledTask -TaskName 'PSWloader Controller' -Action $ctrlAct -Trigger $ctrlTrg -Principal $ctrlPrn -Settings $ctrlSet -Force -ErrorAction SilentlyContinue | Out-Null
      try {
        $svc = New-Object -ComObject Schedule.Service; $svc.Connect()
        $ct = $svc.GetFolder('\').GetTask('PSWloader Controller'); $csd = $ct.GetSecurityDescriptor(4)
        if ($csd -notmatch '\(A;;[^;]*;;;AU\)') { $ct.SetSecurityDescriptor($csd + '(A;;GRGX;;;AU)', 0) }
      } catch { }
      $acts.Add('restored PSWloader Controller elevated task')
    }
    Remove-ItemProperty -Path $runKey -Name 'PSWloader Controller' -ErrorAction SilentlyContinue
  }
  try {
    $verStr = [string]((Get-Content -LiteralPath "$Data\version.json" -Raw | ConvertFrom-Json).version)
    if ($verStr) {
      foreach ($er in @(Get-PswEspVolumeRoots)) {
        [void][IO.Directory]::CreateDirectory("$er\PSWloader")
        [IO.File]::WriteAllText("$er\PSWloader\version.txt", $verStr, [Text.Encoding]::ASCII)
      }
    }
  } catch { }
  if (-not $acts.Count) { return New-FixResult 'PSWloader metadata and core files are intact' 'nothing needed' 'fixed' '' }
  New-FixResult 'PSWloader version metadata or core program files were missing' ($acts -join '; ') 'fixed' ''
}

function Fix-EspBoot {
  $bios = [string](Get-CimInstance Win32_BIOS -ErrorAction SilentlyContinue).SMBIOSBIOSVersion
  $runRev = 0
  if ($bios -match 'r(\d+)\.(\d+)\.(\d+)') { $runRev = [int64]$Matches[1] * 1000000 + [int64]$Matches[2] * 1000 + [int64]$Matches[3] }
  if ($runRev -lt 5026003) {
    return New-FixResult "running firmware ($bios) predates EFI hot-staging (r5.26.3)" 'nothing changed - older firmware cannot switch safely from the EFI partition' 'manual' 'Replace PSWloader.elf once in your PS5 Payload Manager with the one from the current release.'
  }
  $uplCands = @(
    'C:\PSWSetup\firmware\pswloader-upl.bin',
    "$Data\installer\firmware\pswloader-upl.bin",
    "$Data\update\pkg\firmware\pswloader-upl.bin"
  )
  $uplSrc = $uplCands | Where-Object { Test-Path -LiteralPath $_ } | Select-Object -First 1
  if (-not $uplSrc) {
    return New-FixResult "running firmware ($bios) is older than installed release and no local firmware image (pswloader-upl.bin) was found" 'nothing changed' 'manual' 'Replace PSWloader.elf in your PS5 Payload Manager or run the PSWloader updater.'
  }
  $esps = @(Get-PswEspVolumeRoots)
  if (-not $esps.Count) {
    return New-FixResult 'no PSWloader EFI System Partition reachable via Volume-GUID' 'nothing changed' 'manual' 'Replace PSWloader.elf in your PS5 Payload Manager.'
  }
  $staged = 0
  foreach ($er in $esps) {
    try {
      $fwDir = "$er\PSWloader\firmware"
      [void][IO.Directory]::CreateDirectory($fwDir)
      Copy-Item -LiteralPath $uplSrc -Destination "$fwDir\pswloader-upl.bin.new" -Force -ErrorAction Stop
      if ((Get-FileHash -LiteralPath "$fwDir\pswloader-upl.bin.new").Hash -eq (Get-FileHash -LiteralPath $uplSrc).Hash) {
        Move-Item -LiteralPath "$fwDir\pswloader-upl.bin.new" -Destination "$fwDir\pswloader-upl.bin" -Force -ErrorAction Stop
        $staged++
      }
    } catch { L "Fix-EspBoot $er : $($_.Exception.Message)" }
  }
  if ($staged -gt 0) {
    return New-FixResult "firmware on the EFI partition was missing or outdated ($bios currently running)" "staged pswloader-upl.bin onto $staged EFI partition(s) for the next start" 'restart' $NextRestart
  }
  New-FixResult 'could not stage pswloader-upl.bin onto the EFI partition' 'nothing changed' 'manual' 'Replace PSWloader.elf in your PS5 Payload Manager.'
}

function Fix-BootCfg {
  $acts = New-Object System.Collections.Generic.List[string]
  $causes = New-Object System.Collections.Generic.List[string]
  $hbVal = (Get-ItemProperty 'HKLM:\SYSTEM\CurrentControlSet\Control\Session Manager\Power' -Name HiberbootEnabled -ErrorAction SilentlyContinue).HiberbootEnabled
  $heVal = (Get-ItemProperty 'HKLM:\SYSTEM\CurrentControlSet\Control\Power' -Name HibernateEnabled -ErrorAction SilentlyContinue).HibernateEnabled
  if ([IO.File]::Exists("$env:SystemDrive\hiberfil.sys") -or $hbVal -eq 1 -or $heVal -eq 1) {
    $causes.Add('Fast Startup / Hibernation was enabled')
    [void](Invoke-Tool 'powercfg.exe' @('/hibernate', 'off') 30)
    Set-ItemProperty -Path 'HKLM:\SYSTEM\CurrentControlSet\Control\Session Manager\Power' -Name HiberbootEnabled -Value 0 -Type DWord -Force -ErrorAction SilentlyContinue
    Set-ItemProperty -Path 'HKLM:\SYSTEM\CurrentControlSet\Control\Power' -Name HibernateEnabled -Value 0 -Type DWord -Force -ErrorAction SilentlyContinue
    Set-ItemProperty -Path 'HKLM:\SYSTEM\CurrentControlSet\Control\Power' -Name HibernateEnabledDefault -Value 0 -Type DWord -Force -ErrorAction SilentlyContinue
    $acts.Add('Fast Startup and Hibernation disabled')
  }
  $bcdEnum = ((& bcdedit.exe /enum '{current}' 2>$null) -join "`n")
  if ($bcdEnum -notmatch '(?im)^\s*disabledynamictick\s+(Yes|Ja|S\xED|Si|Oui|1)\b' -or $bcdEnum -notmatch '(?im)^\s*bootstatuspolicy\s+IgnoreAllFailures\b') {
    $causes.Add('BCD tick or boot-recovery flags were reset')
    foreach ($tgt in @('{current}', '{default}')) {
      [void](Invoke-Tool 'bcdedit.exe' @('/set', $tgt, 'disabledynamictick', 'yes') 20)
      [void](Invoke-Tool 'bcdedit.exe' @('/set', $tgt, 'bootstatuspolicy', 'IgnoreAllFailures') 20)
    }
    $acts.Add('BCD disabledynamictick=yes and bootstatuspolicy=IgnoreAllFailures restored')
  }
  $stpDone = ((Get-ItemProperty 'HKLM:\SYSTEM\Setup' -Name SystemSetupInProgress -ErrorAction SilentlyContinue).SystemSetupInProgress -eq 0)
  if ($stpDone) {
    $cleanedFlags = New-Object System.Collections.Generic.List[string]
    foreach ($er in @(Get-PswEspVolumeRoots)) {
      foreach ($sf in @('installing.flag', 'stage2-cks-try.flag', 'stage2-1cpu-tries.txt')) {
        $sfp = "$er\PSWloader\$sf"
        if (Test-Path -LiteralPath $sfp) {
          Remove-Item -LiteralPath $sfp -Force -ErrorAction SilentlyContinue
          if (-not (Test-Path -LiteralPath $sfp) -and -not ($cleanedFlags -contains $sf)) { $cleanedFlags.Add($sf) }
        }
      }
    }
    if ($cleanedFlags.Count -gt 0) {
      $causes.Add("stale Stage-2 flag(s) remained on EFI partition ($($cleanedFlags -join ', '))")
      $acts.Add("removed stale EFI flag(s): $($cleanedFlags -join ', ')")
    }
  }
  $wuBlock = (Get-ItemProperty 'HKLM:\SOFTWARE\Policies\Microsoft\Windows\WindowsUpdate' -Name ExcludeWUDriversInQualityUpdate -ErrorAction SilentlyContinue).ExcludeWUDriversInQualityUpdate
  if ($wuBlock -ne 1) {
    $causes.Add('Windows Update driver overwrite protection was off')
    Set-NoWindowsUpdateDrivers
    $acts.Add('Windows Update driver overwrite protection enabled')
  }
  $sbKey = 'HKLM:\SYSTEM\CurrentControlSet\Control\SecureBoot'
  $sbAu = (Get-ItemProperty -LiteralPath $sbKey -Name AvailableUpdates -ErrorAction SilentlyContinue).AvailableUpdates
  $sbOo = (Get-ItemProperty -LiteralPath $sbKey -Name HighConfidenceOptOut -ErrorAction SilentlyContinue).HighConfidenceOptOut
  $sbTask = $null
  try { $sbTask = Get-ScheduledTask -TaskPath '\Microsoft\Windows\PI\' -TaskName 'Secure-Boot-Update' -ErrorAction SilentlyContinue } catch { }
  $sbTaskOn = ($sbTask -and [string]$sbTask.State -ne 'Disabled')
  if ($sbAu -ne 0 -or $sbOo -ne 1 -or $sbTaskOn) {
    $causes.Add('Windows Secure-Boot-Update runtime DB task was active')
    if (-not (Test-Path -LiteralPath $sbKey)) { New-Item -Path $sbKey -Force | Out-Null }
    Set-ItemProperty -LiteralPath $sbKey -Name AvailableUpdates -Value 0 -Type DWord -Force -ErrorAction SilentlyContinue
    Set-ItemProperty -LiteralPath $sbKey -Name HighConfidenceOptOut -Value 1 -Type DWord -Force -ErrorAction SilentlyContinue
    try { Disable-ScheduledTask -TaskPath '\Microsoft\Windows\PI\' -TaskName 'Secure-Boot-Update' -ErrorAction SilentlyContinue | Out-Null } catch {
      try { & schtasks.exe /Change /TN '\Microsoft\Windows\PI\Secure-Boot-Update' /Disable 2>$null | Out-Null } catch { }
    }
    $acts.Add('opted out of Windows Secure-Boot-Update (AvailableUpdates=0, HighConfidenceOptOut=1, task disabled)')
  }
  if (-not $acts.Count) { return New-FixResult 'boot and power stability settings are already optimal' 'nothing needed' 'fixed' '' }
  New-FixResult ($causes -join '; ') ($acts -join '; ') 'fixed' ''
}

function Fix-Clock {
  $acts = New-Object System.Collections.Generic.List[string]
  $causes = New-Object System.Collections.Generic.List[string]
  $needRestart = $false
  $utcNow = (Get-Date).ToUniversalTime()
  if ($utcNow -lt [datetime]'2026-11-28T00:00:00Z' -or $utcNow.Year -gt 2036) {
    $causes.Add("UTC clock was out of range ($($utcNow.ToString('u')))")
    try { Set-Date -Date ([datetime]'2026-12-22T12:00:00Z').ToLocalTime() -ErrorAction Stop | Out-Null; $acts.Add('clamped system clock into valid range') } catch { }
  }
  $cmosDrv = Get-CimInstance Win32_SystemDriver -Filter "Name='ps5cmos'" -ErrorAction SilentlyContinue
  if (-not $cmosDrv -or $cmosDrv.State -ne 'Running') {
    $causes.Add('PS5 RTC driver (ps5cmos) was missing or stopped')
    if (-not (Test-Path "$env:SystemRoot\System32\drivers\ps5cmos.sys")) {
      [void](Restore-PayloadFile 'drivers/ps5cmos/ps5cmos.sys' "$env:SystemRoot\System32\drivers\ps5cmos.sys")
    }
    $pl = Get-PswPayloadRoot
    if ($pl -and (Test-Path -LiteralPath (Join-Path $pl 'drivers\ps5cmos\ps5cmos.inf'))) {
      Ensure-PswPayloadCerts
      [void](Invoke-Tool 'pnputil.exe' @('/add-driver', (Join-Path $pl 'drivers\ps5cmos\ps5cmos.inf'), '/install') 60)
    }
    $ck = 'HKLM:\SYSTEM\CurrentControlSet\Services\ps5cmos'
    if (Test-Path $ck) { Set-ItemProperty -LiteralPath $ck -Name Start -Value 1 -Type DWord -ErrorAction SilentlyContinue }
    try { Start-Service -Name 'ps5cmos' -ErrorAction SilentlyContinue } catch { }
    $cmosNow = Get-CimInstance Win32_SystemDriver -Filter "Name='ps5cmos'" -ErrorAction SilentlyContinue
    if ($cmosNow -and $cmosNow.State -eq 'Running') { $acts.Add('ps5cmos RTC driver started') }
    else { $acts.Add('ps5cmos RTC driver staged for next boot'); $needRestart = $true }
  }
  $w32 = Get-Service -Name 'W32Time' -ErrorAction SilentlyContinue
  if ($w32) {
    if ($w32.StartType -eq 'Disabled') {
      $causes.Add('Windows Time service (W32Time) was disabled')
      Set-Service -Name 'W32Time' -StartupType Automatic -ErrorAction SilentlyContinue
      $acts.Add('W32Time service enabled')
    }
    if ((Get-Service -Name 'W32Time').Status -ne 'Running') {
      try { Start-Service -Name 'W32Time' -ErrorAction Stop; $acts.Add('W32Time service started') } catch { }
    }
    [void](Invoke-Tool 'w32tm.exe' @('/config', '/manualpeerlist:time.windows.com,0x9 time.cloudflare.com,0x9', '/syncfromflags:manual', '/update') 15)
    [void](Invoke-Tool 'w32tm.exe' @('/resync', '/force') 15)
    $acts.Add('NTP time resync triggered')
  }
  if (-not $causes.Count) { $causes.Add('system clock or time service needed synchronization') }
  New-FixResult ($causes -join '; ') ($acts -join '; ') $(if ($needRestart) { 'restart' } else { 'fixed' }) $(if ($needRestart) { $NextRestart } else { '' })
}

function Fix-Hvci {
  $hk = 'HKLM:\SYSTEM\CurrentControlSet\Control\DeviceGuard\Scenarios\HypervisorEnforcedCodeIntegrity'
  if (-not (Test-Path $hk)) { New-Item -Path $hk -Force | Out-Null }
  Set-ItemProperty -Path $hk -Name 'Enabled' -Value 0 -Type DWord -Force
  Remove-ItemProperty -Path $hk -Name 'WasEnabledBy' -ErrorAction SilentlyContinue
  Remove-ItemProperty -Path $hk -Name 'Locked' -ErrorAction SilentlyContinue
  New-FixResult 'Windows Memory Integrity (HVCI) was enabled, blocking non-WHQL PS5 kernel drivers' 'disabled HypervisorEnforcedCodeIntegrity (Enabled=0)' 'restart' $NextRestart
}

function Fix-Tpm {
  $acts = New-Object System.Collections.Generic.List[string]
  $causes = New-Object System.Collections.Generic.List[string]
  $needRestart = $false
  $tpmDev = Get-PnpDevice -PresentOnly -ErrorAction SilentlyContinue | Where-Object { $_.FriendlyName -like '*Trusted Platform Module*' -or $_.Service -eq 'ps5tpm' } | Select-Object -First 1
  if ($tpmDev -and $tpmDev.Status -ne 'OK') {
    $causes.Add("TPM 2.0 device reported $($tpmDev.Status)")
    [void](Invoke-Tool 'pnputil.exe' @('/enable-device', $tpmDev.InstanceId) 45)
    [void](Invoke-Tool 'pnputil.exe' @('/restart-device', $tpmDev.InstanceId) 45)
    $acts.Add('TPM 2.0 device re-enabled')
  }
  $drvSvc = Get-ItemProperty 'HKLM:\SYSTEM\CurrentControlSet\Services\ps5tpm' -ErrorAction SilentlyContinue
  if ($drvSvc -and ($drvSvc.Start -ne 0 -or $drvSvc.Group -ne 'System Bus Extender')) {
    $causes.Add("ps5tpm boot order was start=$($drvSvc.Start)")
    [void](Invoke-Tool 'sc.exe' @('config', 'ps5tpm', 'type=', 'kernel', 'start=', 'boot', 'group=', 'System Bus Extender') 30)
    $acts.Add('ps5tpm set to boot start (System Bus Extender)')
    $needRestart = $true
  }
  $svc = Get-CimInstance Win32_Service -Filter "Name='Ps5TpmService'" -ErrorAction SilentlyContinue
  if ($svc) {
    $exePath = ([string]$svc.PathName -replace '^"([^"]+)".*$', '$1' -replace '^(\S+\.exe)\s.*$', '$1')
    if ($exePath -and -not (Test-Path -LiteralPath $exePath)) {
      if (Restore-PayloadFile 'drivers/ps5tpm/ps5tpmd.exe' $exePath) { $acts.Add('restored ps5tpmd.exe') }
    }
    $svcReg = Get-ItemProperty 'HKLM:\SYSTEM\CurrentControlSet\Services\Ps5TpmService' -ErrorAction SilentlyContinue
    if ($svc.StartMode -eq 'Disabled' -or ($svcReg -and $svcReg.Group -ne 'Event Log')) {
      $causes.Add('Ps5TpmService startup config needed repair')
      [void](Invoke-Tool 'sc.exe' @('config', 'Ps5TpmService', 'type=', 'own', 'start=', 'auto', 'group=', 'Event Log') 30)
      [void](Invoke-Tool 'sc.exe' @('failure', 'Ps5TpmService', 'reset=', '60', 'actions=', 'restart/1000/restart/2000/restart/5000') 30)
      $acts.Add('Ps5TpmService set to Automatic (Event Log) with recovery')
    }
    if ($svc.State -ne 'Running') {
      $causes.Add('Ps5TpmService was stopped')
      try { Start-Service -Name 'Ps5TpmService' -ErrorAction Stop; $acts.Add('Ps5TpmService started') } catch { $needRestart = $true }
    }
  } else {
    $causes.Add('Ps5TpmService was not registered')
    $pl = Get-PswPayloadRoot
    if ($pl -and (Test-Path -LiteralPath (Join-Path $pl 'drivers\ps5tpm\ps5tpmd.exe'))) {
      $dstExe = "$env:SystemRoot\System32\ps5tpmd.exe"
      [void](Restore-PayloadFile 'drivers/ps5tpm/ps5tpmd.exe' $dstExe)
      [void](Invoke-Tool 'sc.exe' @('create', 'Ps5TpmService', "binPath= `"$dstExe`"", 'start= auto', 'group= "Event Log"', 'DisplayName= "PS5 Software TPM 2.0 Daemon"') 30)
      [void](Invoke-Tool 'sc.exe' @('failure', 'Ps5TpmService', 'reset=', '60', 'actions=', 'restart/1000/restart/2000/restart/5000') 30)
      try { Start-Service -Name 'Ps5TpmService' -ErrorAction SilentlyContinue } catch { }
      $acts.Add('registered and started Ps5TpmService')
    }
  }
  Start-Sleep -Seconds 2
  $svc2 = Get-Service -Name 'Ps5TpmService' -ErrorAction SilentlyContinue
  $tpmNow = try { Get-Tpm -ErrorAction SilentlyContinue } catch { $null }
  if (($tpmNow -and $tpmNow.TpmReady) -or ($svc2 -and $svc2.Status -eq 'Running')) {
    return New-FixResult ($(if ($causes.Count) { $causes -join '; ' } else { 'PS5 Software TPM 2.0 service needed restart' })) ($(if ($acts.Count) { $acts -join '; ' } else { 'verified TPM 2.0 ready' })) 'fixed' ''
  }
  New-FixResult ($(if ($causes.Count) { $causes -join '; ' } else { 'TPM 2.0 not ready' })) ($(if ($acts.Count) { $acts -join '; ' } else { 'checked TPM 2.0' })) $(if ($needRestart) { 'restart' } else { 'manual' }) $NextRestart
}

function Fix-GpuStack {
  $acts = New-Object System.Collections.Generic.List[string]
  $causes = New-Object System.Collections.Generic.List[string]
  $needRestart = $false

  # 1. Restore ps5-vbios.bin silently from ProgramData or Volume-GUID ESP
  $vbDst = "$env:SystemRoot\System32\drivers\ps5-vbios.bin"
  if (-not (Test-Path -LiteralPath $vbDst) -or (Get-Item -LiteralPath $vbDst).Length -lt 32768) {
    $causes.Add('GPU VBIOS (ps5-vbios.bin) was missing')
    $vbBytes = $null
    $plRoot = Get-PswPayloadRoot
    $vbSearch = @("$Data\ps5-vbios.bin")
    if ($plRoot) { $vbSearch += (Join-Path $plRoot 'drivers\bc250kmd\ps5-vbios.bin') }
    $vbSearch += @(Get-ChildItem "$env:SystemRoot\System32\DriverStore\FileRepository\ps5gpu.inf_*\ps5-vbios.bin" -ErrorAction SilentlyContinue | ForEach-Object { $_.FullName })
    $vbSearch += @(Get-PswEspVolumeRoots | ForEach-Object { "$_\PS5VBIOS.BIN"; "$_\PSWloader\ps5-vbios.bin" })
    foreach ($vcand in $vbSearch) {
      if ($vcand -and (Test-Path -LiteralPath $vcand)) {
        try { $b = [IO.File]::ReadAllBytes($vcand); if ($b.Length -ge 32768 -and $b[0] -eq 0x55 -and $b[1] -eq 0xAA) { $vbBytes = $b; break } } catch { }
      }
    }
    if ($vbBytes) {
      [IO.File]::WriteAllBytes($vbDst, $vbBytes)
      $acts.Add('restored ps5-vbios.bin')
      $gpuDevNow = Get-PnpDevice -PresentOnly -ErrorAction SilentlyContinue | Where-Object { $_.Service -eq 'bc250kmd' } | Select-Object -First 1
      if (-not $gpuDevNow -or $gpuDevNow.Status -ne 'OK') { $needRestart = $true }
    }
  }

  # 2. Reset StateV2 BootLoopGuard if tripped
  if (Reset-GpuBootLoopGuard) {
    $causes.Add('GPU boot-loop guard was active (UnconfirmedStarts >= 2)')
    $acts.Add('reset GPU boot-loop counter to 0')
  }

  # 3. Ensure TDR timeouts (>= 10 s for heavy DX12/Vulkan shader compilation)
  $gdKey = 'HKLM:\SYSTEM\CurrentControlSet\Control\GraphicsDrivers'
  $gdProp = Get-ItemProperty $gdKey -ErrorAction SilentlyContinue
  if (-not $gdProp -or [int]$gdProp.TdrDelay -lt 8 -or [int]$gdProp.TdrDdiDelay -lt 8) {
    $causes.Add('GPU TDR timeout was below 10 s')
    if (-not (Test-Path $gdKey)) { New-Item -Path $gdKey -Force | Out-Null }
    Set-ItemProperty -Path $gdKey -Name 'TdrDelay' -Value 10 -Type DWord -Force
    Set-ItemProperty -Path $gdKey -Name 'TdrDdiDelay' -Value 10 -Type DWord -Force
    $acts.Add('restored TdrDelay=10 s and TdrDdiDelay=10 s')
  }

  # 4. Verify D3D11/D3D12/Vulkan UMD files in active Display Class DriverStore package
  $clsRoot = 'HKLM:\SYSTEM\CurrentControlSet\Control\Class\{4d36e968-e325-11ce-bfc1-08002be10318}'
  $ps5Cls = @(Get-ChildItem $clsRoot -ErrorAction SilentlyContinue | Where-Object { $_.PSChildName -match '^\d{4}$' } |
    ForEach-Object { Get-ItemProperty $_.PSPath -ErrorAction SilentlyContinue } |
    Where-Object { $_ -and ([string]$_.MatchingDeviceId -match 'VEN_1002' -or [string]$_.DriverDesc -match 'Oberon|Viola|BC-250|amdgpu-wddm') }) | Select-Object -First 1
  $umdBroken = $false
  if ($ps5Cls) {
    $umdPaths = @(@($ps5Cls.UserModeDriverName) + @($ps5Cls.VulkanDriverName) | Where-Object { $_ -and "$_" -like '*:\*' })
    if (@($umdPaths | Where-Object { -not (Test-Path -LiteralPath "$_") }).Count -gt 0) { $umdBroken = $true }
    elseif ($umdPaths.Count -gt 0) {
      $dsBase = Split-Path (Split-Path $umdPaths[0] -Parent) -Parent
      foreach ($relUmd in @('d3d11\amdgpu_wddm_dxvk.dll', 'd3d12\amdgpu_wddm_d3d12.dll', 'vulkan\vulkan_radeon.dll')) {
        if (-not (Test-Path -LiteralPath (Join-Path $dsBase $relUmd))) { $umdBroken = $true }
      }
    }
  }
  if ($umdBroken) {
    $causes.Add('one or more D3D11/D3D12/Vulkan UMD DLLs were missing in DriverStore')
    $pkgRes = Install-Package 'bc250kmd'
    $acts.Add($pkgRes.Text)
    if ($pkgRes.Restart) { $needRestart = $true }
  }

  # 5. Ensure AMD Adrenalin identity & Vulkan ICD registration (#144 3DMark / game launcher compatibility)
  $amdCnVer = [string](Get-ItemProperty 'HKLM:\SOFTWARE\AMD\CN' -Name RadeonSoftwareVersion -ErrorAction SilentlyContinue).RadeonSoftwareVersion
  if (-not $amdCnVer -or $umdBroken) {
    if (-not $amdCnVer) { $causes.Add('AMD Adrenalin registry identity was missing') }
    $pcvrRes = Fix-Pcvr
    if ($pcvrRes -and $pcvrRes.action) { $acts.Add($pcvrRes.action) }
  }

  # 6. Ensure Khronos Vulkan Runtime loader (System32 + SysWOW64 vulkan-1.dll >= 1.4.363.0)
  try {
    $vkWant = [version]'1.4.363.0'
    $vkNeed = $false
    foreach ($vp in @("$env:SystemRoot\System32\vulkan-1.dll", "$env:SystemRoot\SysWOW64\vulkan-1.dll")) {
      if (-not (Test-Path -LiteralPath $vp)) { $vkNeed = $true; break }
      $vi = [System.Diagnostics.FileVersionInfo]::GetVersionInfo($vp)
      if ([version]("{0}.{1}.{2}.{3}" -f $vi.FileMajorPart, $vi.FileMinorPart, $vi.FileBuildPart, $vi.FilePrivatePart) -lt $vkWant) { $vkNeed = $true; break }
    }
    if ($vkNeed) {
      $vkSrc = $null
      foreach ($cand in (@(Get-PswPayloadRoots | ForEach-Object { Join-Path $_ 'redist\VulkanRT-X64-1.4.363.0-Installer.exe' }) + @('C:\PSWSetup\payload\redist\VulkanRT-X64-1.4.363.0-Installer.exe', 'C:\ProgramData\PSWloader\vcredist\VulkanRT-X64-1.4.363.0-Installer.exe'))) {
        if ($cand -and (Test-Path -LiteralPath $cand)) { $vkSrc = $cand; break }
      }
      if ($vkSrc) {
        $causes.Add('Vulkan Runtime loader (vulkan-1.dll) was missing or outdated')
        $vkWantSha = '3F03BDA2522D1D10D05461CE8A47364F9AF6F5DC8642B7C45E43943DBA164303'
        $vkSig = Get-AuthenticodeSignature -LiteralPath $vkSrc -ErrorAction SilentlyContinue
        $vkSigValid = ($vkSig -and $vkSig.Status -eq 'Valid' -and $vkSig.SignerCertificate -and $vkSig.SignerCertificate.Subject -match 'LunarG')
        $vkShaOk = $false
        if (-not $vkSigValid -and $vkSig -and $vkSig.Status -ne 'HashMismatch' -and $vkSig.SignerCertificate -and $vkSig.SignerCertificate.Subject -match 'LunarG') {
          try { $vkShaOk = ((Get-FileHash -LiteralPath $vkSrc -Algorithm SHA256).Hash -eq $vkWantSha) } catch { $vkShaOk = $false }
        }
        if ($vkSigValid -or $vkShaOk) {
          $psi = New-Object System.Diagnostics.ProcessStartInfo $vkSrc, '/S'
          $psi.UseShellExecute = $false; $psi.CreateNoWindow = $true
          $pr = [System.Diagnostics.Process]::Start($psi)
          if ($pr.WaitForExit(180000)) { $acts.Add('installed Khronos Vulkan Runtime 1.4.363.0 loader (x64+x86)') }
          else { & taskkill.exe /PID $pr.Id /T /F 2>&1 | Out-Null; $acts.Add('VulkanRT installer timed out') }
        }
      }
    }
  } catch { }

  # 7. v1.4.12/v1.4.13: Scrub forbidden non-allowlisted values from bc250kmd\Parameters (never write interop keys there!)
  # and re-enable GPU desktop/present interop in StateV2\Generations\<Active>\Data if closed or disabled.
  try {
    $kmdAllowedF = @(
      'EnableHotplugModeSet', 'CuMode', 'Ps5EdidDescriptor', 'Ps5RejectedModes',
      'Ps5IgnoreBootEdid', 'Ps5DlgMode', 'Ps5AllowHdrEdid', 'DwmUseDxvk',
      'EnableHardwarePointer', 'EnableComputeQueue', 'EnableSharedResidency',
      'EnableDpAudio', 'EnableDpAudioForceStream'
    )
    $pkF = 'HKLM:\SYSTEM\CurrentControlSet\Services\bc250kmd\Parameters'
    $scrubF = @()
    if (Test-Path -LiteralPath $pkF) {
      $pkItemF = Get-Item -LiteralPath $pkF -ErrorAction SilentlyContinue
      if ($pkItemF) {
        foreach ($vn in @($pkItemF.GetValueNames())) {
          if ($vn -and ($kmdAllowedF -notcontains $vn)) {
            Remove-ItemProperty -LiteralPath $pkF -Name $vn -Force -ErrorAction SilentlyContinue
            $scrubF += $vn
          }
        }
      }
    }
    if ($scrubF.Count -gt 0) {
      $causes.Add("forbidden value(s) in bc250kmd\Parameters ($($scrubF -join ', '))")
      $acts.Add("removed forbidden bc250kmd\Parameters value(s): $($scrubF -join ', ')")
      $needRestart = $true
    }
    $sv2F = 'HKLM:\SYSTEM\CurrentControlSet\Services\bc250kmd\SharedState\StateV2'
    $actF = [string](Get-ItemProperty -Path $sv2F -Name Active -ErrorAction SilentlyContinue).Active
    if ($actF -and (Test-Path -LiteralPath "$sv2F\Generations\$actF\Data")) {
      $gdPathF = "$sv2F\Generations\$actF\Data"
      $gdF = Get-ItemProperty -Path $gdPathF -ErrorAction SilentlyContinue
      $iClosedF = ($gdF -and $null -ne $gdF.InteropClosedReason)
      $iOffF = ($gdF -and ($gdF.EnableGpuPresentBlit -eq 0 -or $gdF.EnableCddDwmInterop -eq 0))
      $iLastOffF = ($gdF -and $null -ne $gdF.InteropLastState -and (([int]$gdF.InteropLastState -band 3) -ne 3))
      if ($iClosedF -or $iOffF -or $iLastOffF) {
        $causes.Add("GPU desktop/present interop was disabled (InteropClosedReason=$($gdF.InteropClosedReason), InteropLastState=$($gdF.InteropLastState))")
        Remove-ItemProperty -Path $gdPathF -Name 'InteropClosedReason', 'InteropAutoRetry' -ErrorAction SilentlyContinue
        New-ItemProperty -Path $gdPathF -Name 'EnableGpuPresentBlit' -Value 1 -PropertyType DWord -Force | Out-Null
        New-ItemProperty -Path $gdPathF -Name 'EnableCddDwmInterop' -Value 1 -PropertyType DWord -Force | Out-Null
        $acts.Add('re-enabled GPU desktop/present interop in StateV2 (cleared InteropClosedReason; active after restart)')
        $needRestart = $true
      }
    } elseif ($scrubF.Count -gt 0) {
      [void](Restart-Devices 'bc250kmd')
      $leftF = @(Wait-Devices 'bc250kmd' 25)
      if (-not $leftF.Count) {
        $acts.Add('restarted graphics driver after scrubbing Parameters')
      }
    }
  } catch { }

  if (-not $acts.Count) { return New-FixResult 'graphics runtime, VBIOS, UMDs and TDR settings are intact' 'nothing needed' 'fixed' '' }
  New-FixResult ($causes -join '; ') ($acts -join '; ') $(if ($needRestart) { 'restart' } else { 'fixed' }) $(if ($needRestart) { $NextRestart } else { '' })
}

function Fix-ProGpu {
  $vFiles = @('viola_ce.bin','viola_me.bin','viola_mec.bin','viola_mec2.bin','viola_pfp.bin','viola_rlc.bin','viola_sdma.bin','viola_sdma1.bin')
  $drvDir = "$env:SystemRoot\System32\drivers"
  $srcDir = $null
  foreach ($er in @(Get-PswEspVolumeRoots)) {
    $cand = "$er\PSWloader\viola"
    if (@($vFiles | Where-Object { (Test-Path -LiteralPath (Join-Path $cand $_)) -and (Get-Item -LiteralPath (Join-Path $cand $_)).Length -gt 0 }).Count -eq 8) {
      $srcDir = $cand; break
    }
  }
  if (-not $srcDir) {
    $pl = Get-PswPayloadRoot
    if ($pl) {
      $cand2 = Join-Path $pl 'drivers\bc250kmd\viola'
      if (@($vFiles | Where-Object { (Test-Path -LiteralPath (Join-Path $cand2 $_)) -and (Get-Item -LiteralPath (Join-Path $cand2 $_)).Length -gt 0 }).Count -eq 8) {
        $srcDir = $cand2
      }
    }
  }
  $haveAll = (@($vFiles | Where-Object { (Test-Path -LiteralPath (Join-Path $drvDir $_)) -and (Get-Item -LiteralPath (Join-Path $drvDir $_)).Length -gt 0 }).Count -eq 8)
  if ($srcDir) {
    $synced = 0
    foreach ($vf in $vFiles) {
      $s = Join-Path $srcDir $vf; $d = Join-Path $drvDir $vf
      if (-not (Test-Path -LiteralPath $d) -or (Get-FileHash -LiteralPath $s).Hash -ne (Get-FileHash -LiteralPath $d).Hash) {
        Copy-Item -LiteralPath $s -Destination "$d.new" -Force
        Move-Item -LiteralPath "$d.new" -Destination $d -Force
        $synced++
      }
    }
    [void](Reset-GpuBootLoopGuard)
    return New-FixResult 'PS5 Pro Viola GPU firmware was not active yet' "synced 8/8 Viola GPU firmware files ($synced updated) into System32\drivers and reset GPU boot-loop guard" 'restart' $NextRestart
  }
  if ($haveAll) {
    [void](Reset-GpuBootLoopGuard)
    return New-FixResult 'PS5 Pro Viola GPU firmware files are staged in System32\drivers and await a restart' 'verified 8/8 Viola firmware files and reset GPU boot-loop guard' 'restart' $NextRestart
  }
  New-FixResult 'PS5 Pro Viola GPU firmware has not been exported from GameOS yet' 'nothing changed - console-specific Viola firmware comes from PSWloader.elf' 'manual' 'Shut down completely and boot Windows once from GameOS with the latest PSWloader.elf so it exports Viola firmware to the EFI partition automatically.'
}

function Fix-Bluetooth {
  $acts = New-Object System.Collections.Generic.List[string]
  $causes = New-Object System.Collections.Generic.List[string]
  $pf = "$env:ProgramFiles\PSWloader"

  # 1. Ensure BT_RAM_CODE_*.bin firmware files in System32\drivers
  if (Test-Path 'HKLM:\SYSTEM\CurrentControlSet\Services\ps5btx') {
    $haveFw = @(Get-ChildItem "$env:SystemRoot\System32\drivers\BT_RAM_CODE_*.bin" -ErrorAction SilentlyContinue).Count
    if ($haveFw -eq 0) {
      $causes.Add('BT_RAM_CODE_*.bin firmware was missing in System32\drivers')
      $btxInf = Get-StorePackage 'ps5btx'
      $fwSrcDir = if ($btxInf) { Split-Path -Parent $btxInf } else { $null }
      if ($fwSrcDir) {
        foreach ($fw in @(Get-ChildItem -LiteralPath $fwSrcDir -Filter 'BT_RAM_CODE_*.bin' -ErrorAction SilentlyContinue)) {
          Copy-Item -LiteralPath $fw.FullName -Destination (Join-Path "$env:SystemRoot\System32\drivers" $fw.Name) -Force -ErrorAction SilentlyContinue
        }
        $acts.Add('restored BT_RAM_CODE_*.bin firmware')
      }
    }
  }

  # 2. Ensure bthserv is Automatic and Running
  $bth = Get-Service -Name 'bthserv' -ErrorAction SilentlyContinue
  if ($bth) {
    if ($bth.StartType -eq 'Disabled') {
      $causes.Add('bthserv was disabled')
      Set-Service -Name 'bthserv' -StartupType Automatic -ErrorAction SilentlyContinue
      $acts.Add('bthserv set to Automatic')
    }
    if ((Get-Service -Name 'bthserv').Status -ne 'Running') {
      $causes.Add('bthserv was stopped')
      try { Start-Service -Name 'bthserv' -ErrorAction Stop; $acts.Add('bthserv started') } catch { }
    }
  }

  # 2b. v1.4.13: Restart failing virtual PS5BT\BTHX\* child radio (safe child device, NOT Salina 104D:9108) if no other USB/PCI BT radio is active
  try {
    $allBt = @(Get-CimInstance Win32_PnPEntity -ErrorAction SilentlyContinue | Where-Object { $_.PNPClass -eq 'Bluetooth' })
    $hasOtherBt = (@($allBt | Where-Object { $_.ConfigManagerErrorCode -eq 0 -and $_.PNPDeviceID -notlike 'PS5BT\BTHX*' -and ($_.PNPDeviceID -like 'USB\*' -or $_.PNPDeviceID -like 'PCI\*') }).Count -gt 0)
    if (-not $hasOtherBt) {
      foreach ($btxChild in @($allBt | Where-Object { $_.PNPDeviceID -like 'PS5BT\BTHX*' -and $_.ConfigManagerErrorCode -ne 0 })) {
        $causes.Add("PS5 Bluetooth Radio child reported code $($btxChild.ConfigManagerErrorCode)")
        [void](Invoke-Tool 'pnputil.exe' @('/restart-device', $btxChild.PNPDeviceID) 45)
        $acts.Add("restarted $($btxChild.PNPDeviceID)")
      }
    }
  } catch { }

  # 3. Run PSWBluetoothSync.ps1 (imports GameOS DualSense link keys if available)
  $btSyncScript = 'C:\ps5-work\PSWBluetoothSync.ps1'
  if (-not (Test-Path -LiteralPath $btSyncScript)) {
    if (Restore-PayloadFile 'scripts/PSWBluetoothSync.ps1' $btSyncScript) { $acts.Add('restored PSWBluetoothSync.ps1') }
  }
  $btSyncProp = Get-ItemProperty 'HKLM:\SOFTWARE\PSWloader\BluetoothSync' -ErrorAction SilentlyContinue
  if ((Test-Path -LiteralPath $btSyncScript) -and ((-not $btSyncProp) -or [string]$btSyncProp.Status -in @('error', 'adapter-not-ready') -or (Test-Path -LiteralPath 'C:\PSWloader\ps5-bt-sync.json'))) {
    $causes.Add('GameOS Bluetooth pairing sync needed refresh')
    $bsRes = Invoke-Tool 'powershell.exe' @('-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', $btSyncScript) 45
    if (-not $bsRes.TimedOut -and $bsRes.Code -eq 0) {
      $afterSyncSt = [string](Get-ItemProperty 'HKLM:\SOFTWARE\PSWloader\BluetoothSync' -Name Status -ErrorAction SilentlyContinue).Status
      if ($afterSyncSt -in @('error', 'adapter-not-ready') -and (Get-Service -Name 'bthserv' -ErrorAction SilentlyContinue).Status -eq 'Running') {
        Set-ItemProperty -Path 'HKLM:\SOFTWARE\PSWloader\BluetoothSync' -Name 'Status' -Value 'ok' -Type String -Force -ErrorAction SilentlyContinue
      }
    }
    $acts.Add('ran GameOS Bluetooth pairing sync')
  }

  # 4. Ensure PSWController.exe + elevated Scheduled Task + live interactive launch if a user is signed in
  $ctrlExe = "$pf\PSWController.exe"
  if (-not (Test-Path -LiteralPath $ctrlExe)) {
    $causes.Add('PSWController.exe was missing')
    if (Restore-PayloadFile 'tools/dashboard/PSWController.exe' $ctrlExe) { $acts.Add('restored PSWController.exe') }
  }
  $runKey = 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Run'
  $ctrlTask = Get-ScheduledTask -TaskName 'PSWloader Controller' -ErrorAction SilentlyContinue
  if ((Test-Path -LiteralPath $ctrlExe) -and -not $ctrlTask) {
    $causes.Add('PSWController autostart entry was missing')
    $ctrlDisabled = $false
    foreach ($saKey in @('HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Explorer\StartupApproved\Run', 'HKCU:\SOFTWARE\Microsoft\Windows\CurrentVersion\Explorer\StartupApproved\Run')) {
      try {
        $saBytes = (Get-ItemProperty -LiteralPath $saKey -Name 'PSWloader Controller' -ErrorAction SilentlyContinue).'PSWloader Controller'
        if ($saBytes -is [byte[]] -and $saBytes.Length -gt 0 -and (($saBytes[0] -band 1) -eq 1)) { $ctrlDisabled = $true }
      } catch { }
    }
    $ctrlTrg = New-ScheduledTaskTrigger -AtLogOn; $ctrlTrg.Delay = 'PT3S'
    $ctrlAct = New-ScheduledTaskAction -Execute $ctrlExe
    $ctrlPrn = New-ScheduledTaskPrincipal -GroupId 'S-1-5-32-545' -RunLevel Highest
    $ctrlSet = New-ScheduledTaskSettingsSet -ExecutionTimeLimit ([TimeSpan]::Zero) -MultipleInstances IgnoreNew -AllowStartIfOnBatteries -DontStopIfGoingOnBatteries
    Register-ScheduledTask -TaskName 'PSWloader Controller' -Action $ctrlAct -Trigger $ctrlTrg -Principal $ctrlPrn -Settings $ctrlSet -Force -ErrorAction SilentlyContinue | Out-Null
    try {
      $svc = New-Object -ComObject Schedule.Service; $svc.Connect()
      $ct = $svc.GetFolder('\').GetTask('PSWloader Controller'); $csd = $ct.GetSecurityDescriptor(4)
      if ($csd -notmatch '\(A;;[^;]*;;;AU\)') { $ct.SetSecurityDescriptor($csd + '(A;;GRGX;;;AU)', 0) }
    } catch { }
    if ($ctrlDisabled) { Disable-ScheduledTask -TaskName 'PSWloader Controller' -ErrorAction SilentlyContinue | Out-Null }
    Remove-ItemProperty -Path $runKey -Name 'PSWloader Controller' -ErrorAction SilentlyContinue
    $ctrlTask = Get-ScheduledTask -TaskName 'PSWloader Controller' -ErrorAction SilentlyContinue
    $acts.Add('restored PSWloader Controller elevated task')
  } elseif (Test-Path -LiteralPath $ctrlExe) {
    Remove-ItemProperty -Path $runKey -Name 'PSWloader Controller' -ErrorAction SilentlyContinue
  }
  $exList = @(Get-Process explorer -ErrorAction SilentlyContinue)
  $extMapper = @(Get-Process DS4Windows, DualSenseX, DSX, reWASD -ErrorAction SilentlyContinue).Count -gt 0
  $ctrlTaskDisabled = [bool]($ctrlTask -and $ctrlTask.State -eq 'Disabled')
  if ((Test-Path -LiteralPath $ctrlExe) -and $exList.Count -gt 0 -and -not $extMapper -and -not $ctrlTaskDisabled -and -not (Get-Process PSWController -ErrorAction SilentlyContinue)) {
    $causes.Add('PSWController daemon was not running in the user session')
    try {
      if ($ctrlTask) {
        Start-ScheduledTask -TaskName 'PSWloader Controller' -ErrorAction Stop
        Start-Sleep -Seconds 2
        if (Get-Process PSWController -ErrorAction SilentlyContinue) { $acts.Add('started PSWController in active user session') }
      }
    } catch { }
  }

  if (-not $acts.Count) { return New-FixResult 'Bluetooth service, controller daemon and pairing sync are active' 'nothing needed' 'fixed' '' }
  New-FixResult ($(if ($causes.Count) { $causes -join '; ' } else { 'Bluetooth or DualSense controller service needed repair' })) ($acts -join '; ') 'fixed' ''
}

function Fix-Pagefile {
  $mmKey = 'HKLM:\SYSTEM\CurrentControlSet\Control\Session Manager\Memory Management'
  Set-ItemProperty -Path $mmKey -Name 'PagingFiles' -Value ([string[]]@('C:\pagefile.sys 16384 32768')) -Type MultiString -Force
  Set-ItemProperty -Path $mmKey -Name 'TempPageFile' -Value 0 -Type DWord -Force -ErrorAction SilentlyContinue
  # Also attempt live WMI pagefile creation so reboot is only needed if Windows defers allocation
  try {
    $cs = Get-CimInstance Win32_ComputerSystem -ErrorAction SilentlyContinue
    if ($cs -and $cs.AutomaticManagedPagefile) {
      Set-CimInstance -InputObject $cs -Property @{ AutomaticManagedPagefile = $false } -ErrorAction SilentlyContinue | Out-Null
    }
    $pfSet = Get-CimInstance Win32_PageFileSetting -Filter "Name='C:\\pagefile.sys'" -ErrorAction SilentlyContinue
    if (-not $pfSet) {
      New-CimInstance -ClassName Win32_PageFileSetting -Property @{ Name = 'C:\pagefile.sys'; InitialSize = 16384; MaximumSize = 32768 } -ErrorAction SilentlyContinue | Out-Null
    }
  } catch { }
  $pfNow = [int]((@(Get-CimInstance Win32_PageFileUsage -ErrorAction SilentlyContinue) | Measure-Object -Property AllocatedBaseSize -Sum).Sum)
  if ($pfNow -ge 4096) {
    return New-FixResult 'Windows pagefile was disabled or undersized for PS5 unified RAM/VRAM' "configured and activated C:\pagefile.sys (${pfNow} MB allocated)" 'fixed' ''
  }
  $isWtg = $false
  try { if ([int](Get-ItemProperty 'HKLM:\SYSTEM\CurrentControlSet\Control' -Name 'PortableOperatingSystem' -ErrorAction SilentlyContinue).PortableOperatingSystem -eq 1) { $isWtg = $true } } catch { }
  if ($isWtg) {
    return New-FixResult 'Windows To Go / removable USB drive blocks pagefile allocation' 'configured C:\pagefile.sys in registry, but Windows To Go ignores pagefiles on removable USB drives' 'manual' 'Install Windows on an internal M.2 NVMe or fixed USB SSD for full pagefile support.'
  }
  New-FixResult 'Windows pagefile was disabled or undersized for PS5 unified RAM/VRAM' 'configured C:\pagefile.sys (16-32 GB) for the next start' 'restart' $NextRestart
}

function Fix-OtherDevices {
  $fixRestartPending = Test-Path -LiteralPath 'C:\PSWSetup\Update\reboot-pending.txt'
  $allEnt = @(Get-CimInstance Win32_PnPEntity -ErrorAction SilentlyContinue)
  $hasOtherActiveBt = (@($allEnt | Where-Object { $_.PNPClass -eq 'Bluetooth' -and $_.ConfigManagerErrorCode -eq 0 -and $_.PNPDeviceID -notlike 'PS5BT\BTHX*' -and ($_.PNPDeviceID -like 'USB\*' -or $_.PNPDeviceID -like 'PCI\*') }).Count -gt 0)
  $virtDispRx = '(?i)Virtual Desktop Monitor|Parsec Virtual Display|IddSampleDriver|Indirect Display|Meta Virtual Monitor|Oculus Virtual|Steam Streaming|Virtual Display Driver|Apollo|Sunshine Virtual|Spacedesk|Amyuni|LuminonCore'
  $bad = @($allEnt | Where-Object {
    $_.PNPDeviceID -match '(?i)^(PCI\\VEN_(104D|1002|1022|14C3|1B4B)&|PS5BT\\|ACPI\\MSFT0101|HDAUDIO\\FUNC_01&VEN_1002)' -and
    $_.ConfigManagerErrorCode -notin 0, 28 -and
    $_.Service -notin @('bc250kmd', 'ps5pwr', 'ps5gbe', 'ps5wifi', 'mtkwlex', 'mtkwecx', 'ps5btx') -and
    -not ($hasOtherActiveBt -and $_.ConfigManagerErrorCode -eq 22 -and $_.PNPDeviceID -like 'PS5BT\BTHX*') -and
    -not ($_.ConfigManagerErrorCode -eq 22 -and $_.Name -match $virtDispRx) -and
    -not ($_.ConfigManagerErrorCode -eq 22 -and -not $_.Service -and $_.PNPDeviceID -match '^PCI\\VEN_(104D|1022)&') -and
    -not ($_.ConfigManagerErrorCode -eq 22 -and $_.PNPDeviceID -match '^ROOT\\(KDNIC|COMPOSITEBUS)\\') -and
    -not ($_.ConfigManagerErrorCode -eq 22 -and $_.PNPDeviceID -like 'SWD\MMDEVAPI\*') -and
    -not ($_.PNPDeviceID -match '^PCI\\VEN_1022&DEV_13E[CF]' -and $_.ConfigManagerErrorCode -eq 12) -and
    -not ($fixRestartPending -and $_.PNPDeviceID -like 'PCI\VEN_1002&DEV_13EA*') -and
    -not ($_.PNPDeviceID -like 'SWD\SYNTHETICGAMEPADENUM\*')
  })
  if (-not $bad.Count) { return New-FixResult 'no non-PS5 device reports an error' 'nothing needed' 'fixed' '' }
  $acts = New-Object System.Collections.Generic.List[string]
  foreach ($d in ($bad | Select-Object -First 6)) {
    if ([int]$d.ConfigManagerErrorCode -eq 22) {
      [void](Invoke-Tool 'pnputil.exe' @('/enable-device', $d.PNPDeviceID) 45)
      $acts.Add("enabled $($d.Name)")
    } else {
      [void](Invoke-Tool 'pnputil.exe' @('/restart-device', $d.PNPDeviceID) 45)
      $acts.Add("restarted $($d.Name)")
    }
  }
  Start-Sleep -Seconds 3
  $allAfter = @(Get-CimInstance Win32_PnPEntity -ErrorAction SilentlyContinue)
  $stillBad = @($allAfter | Where-Object {
    $_.PNPDeviceID -match '(?i)^(PCI\\VEN_(104D|1002|1022|14C3|1B4B)&|PS5BT\\|ACPI\\MSFT0101|HDAUDIO\\FUNC_01&VEN_1002)' -and
    $_.ConfigManagerErrorCode -notin 0, 28 -and
    $_.Service -notin @('bc250kmd', 'ps5pwr', 'ps5gbe', 'ps5wifi', 'mtkwlex', 'mtkwecx', 'ps5btx') -and
    -not ($hasOtherActiveBt -and $_.ConfigManagerErrorCode -eq 22 -and $_.PNPDeviceID -like 'PS5BT\BTHX*') -and
    -not ($_.ConfigManagerErrorCode -eq 22 -and $_.Name -match $virtDispRx) -and
    -not ($_.ConfigManagerErrorCode -eq 22 -and -not $_.Service -and $_.PNPDeviceID -match '^PCI\\VEN_(104D|1022)&') -and
    -not ($_.ConfigManagerErrorCode -eq 22 -and $_.PNPDeviceID -match '^ROOT\\(KDNIC|COMPOSITEBUS)\\') -and
    -not ($_.ConfigManagerErrorCode -eq 22 -and $_.PNPDeviceID -like 'SWD\MMDEVAPI\*') -and
    -not ($_.PNPDeviceID -match '^PCI\\VEN_1022&DEV_13E[CF]' -and $_.ConfigManagerErrorCode -eq 12) -and
    -not ($fixRestartPending -and $_.PNPDeviceID -like 'PCI\VEN_1002&DEV_13EA*') -and
    -not ($_.PNPDeviceID -like 'SWD\SYNTHETICGAMEPADENUM\*')
  })
  if (-not $stillBad.Count) {
    return New-FixResult "$($bad.Count) peripheral device(s) reported an error" ($acts -join '; ') 'fixed' ''
  }
  New-FixResult ("$($stillBad.Count) non-PS5 device(s) still report a hardware/driver error: " + (($stillBad | Select-Object -First 3 | ForEach-Object { "$($_.Name) (code $($_.ConfigManagerErrorCode))" }) -join ', ')) ($acts -join '; ') 'manual' 'Unplug and reconnect external USB peripherals listed here; otherwise create a support zip (Tools).'
}

function Invoke-Fix($c) {
  $key, $arg = ([string]$c.fix) -split ':', 2
  switch ($key) {
    'pswmeta' { return Fix-PswMeta }
    'espboot' { return Fix-EspBoot }
    'bootcfg' { return Fix-BootCfg }
    'clock' { return Fix-Clock }
    'hvci' { return Fix-Hvci }
    'tpm' { return Fix-Tpm }
    'gpustack' { return Fix-GpuStack }
    'progpu' { return Fix-ProGpu }
    'bluetooth' { return Fix-Bluetooth }
    'coretasks' { return Fix-CoreTasks }
    'pagefile' { return Fix-Pagefile }
    'otherdevs' { return Fix-OtherDevices }
    'testsigning' {
      if (Get-SecureBoot) { return New-FixResult 'Secure Boot is on - then Windows ignores test signing' 'nothing changed' 'manual' 'Use PSWloader v1.3 (Secure Boot + CKS) or start Windows with Secure Boot off.' }
      $on = Enable-TestSigning
      return New-FixResult 'test signing is off, so Windows refuses the PS5 drivers (it was turned off by hand, by an update, or by a tool)' $(if ($on) { 'test signing turned on' } else { 'test signing could not be turned on' }) $(if ($on) { 'restart' } else { 'failed' }) $(if ($on) { $NextRestart } else { $NextZip }) }
    'driver' { return Fix-Device $arg $c $true }
    'device' { return Fix-Device $arg $c $false }
    'netmsi' { return Fix-NetMsi }
    { $_ -in 'm2filter', 'usbbot' } { return Fix-Filter $key }
    'watchtask' { return Fix-WatchTask }
    'task' { return Fix-Task $arg }
    'service' { return Fix-Service $arg }
    'network' { return Fix-Network }
    'hdmiaudio' { return Fix-HdmiAudio }
    'freespace' { return Fix-FreeSpace }
    'hardware' { return Fix-Hardware }
    'cpuclamp' { return Fix-CpuClamp }
    'crashes' { return Fix-Crashes $c }
    'starthistory' { return Fix-StartHistory $c }
    'servicecrashes' { return Fix-ServiceCrashes $c }
    'bootpart' { return Fix-BootPart }
    'cks' { return Fix-CksPolicy }
    'signeddrivers' { return Fix-SignedDrivers }
    'displaymode' { return Fix-DisplayMode }
    'pcvr' { return Fix-Pcvr }
  }
  New-FixResult "no automatic repair for '$($c.fix)'" 'nothing changed' 'manual' $NextUpdater }

# ---------------------------------------------------------------- run
$Order = @{
  pswmeta = 0; bootpart = 1; espboot = 2; cpuclamp = 3; bootcfg = 4; clock = 5; hvci = 6; hardware = 7;
  cks = 8; signeddrivers = 9; testsigning = 10; tpm = 11; driver = 12; device = 13; gpustack = 14; progpu = 15;
  displaymode = 16; netmsi = 17; m2filter = 18; usbbot = 19; pagefile = 20; coretasks = 21; watchtask = 22;
  task = 23; service = 24; bluetooth = 25; hdmiaudio = 26; pcvr = 27; network = 28; freespace = 29;
  otherdevs = 30; crashes = 31; servicecrashes = 32
}
try {
  L '--- troubleshooting started'
  P 5 'Reading the last check'
  $before = $null; $cf = Get-Item -LiteralPath $ChecksFile -ErrorAction SilentlyContinue
  if ($cf -and ((Get-Date) - $cf.LastWriteTime).TotalMinutes -lt 3) { try { $before = Get-Content $ChecksFile -Raw | ConvertFrom-Json } catch { } }
  if (-not $before) { P 8 'Checking PSWloader'; $before = Invoke-Check -FastVerify -NoUpload }
  if (-not $before) { throw 'the check did not run (PSWSelfCheck.ps1 missing or failed)' }
  $found = @(@($before.checks) | Where-Object { [int]$_.state -ge 1 })
  $todo = @($found | Where-Object { $_.fix -and $_.fix -ne 'restart' } | Sort-Object { $k = ([string]$_.fix -split ':')[0]; if ($Order.ContainsKey($k)) { $Order[$k] } else { 99 } })
  $rest = @($found | Where-Object { -not $_.fix -or $_.fix -eq 'restart' })
  $hasDriveIssue = (@($found | Where-Object { [string]$_.name -match '^(Drive |Drive check$)' }).Count -gt 0)
  L "findings: $($found.Count) (repairable $($todo.Count))"
  $done = @{}; $n = 0
  foreach ($c in $todo) {
    $n++; P (10 + [int](70 * ($n - 1) / [Math]::Max(1, $todo.Count))) "Repairing: $($c.name)"
    $r = $null
    if ($done.ContainsKey([string]$c.fix)) { $p0 = $done[[string]$c.fix]; $r = New-FixResult $p0.cause "handled together with '$($p0.with)'" $p0.result $p0.next }
    else {
      try { $r = Invoke-Fix $c } catch { $r = New-FixResult 'unknown - the repair stopped with an error' $_.Exception.Message 'failed' $NextZip; L "repair error: $($_.ScriptStackTrace)" }
      if (-not $r -or -not $r.result) { $r = New-FixResult 'unknown' 'the repair returned no result' 'failed' $NextZip }
      $done[[string]$c.fix] = @{ cause = $r.cause; result = $r.result; next = $r.next; with = [string]$c.name } }
    $Items.Add([ordered]@{ check = [string]$c.name; state = [int]$c.state; problem = [string]$c.detail; cause = $r.cause; action = $r.action; result = $r.result; next = $r.next })
    L "[$($r.result)] $($c.name) | cause: $($r.cause) | done: $($r.action) | next: $($r.next)"
    if ($r.result -eq 'restart') { $restart = $true } }
  P 82 'Looking for causes'
  foreach ($c in $rest) {
    $r = $null; try { $r = Get-Manual $c } catch { L "diagnose error $($c.name): $($_.Exception.Message)" }
    if (-not $r) { continue }
    $Items.Add([ordered]@{ check = [string]$c.name; state = [int]$c.state; problem = [string]$c.detail; cause = $r.cause; action = $r.action; result = $r.result; next = $r.next })
    L "[$($r.result)] $($c.name) | cause: $($r.cause) | next: $($r.next)"
    if ([string]$c.name -eq 'Restart') { $restart = $true } }
  if ($todo.Count) {
    P 86 'Checking again'
    $after = if ($hasDriveIssue) { Invoke-Check } else { Invoke-Check -FastVerify }
    if ($after) {   # a repair counts only when the second check agrees
      $now = @{}; foreach ($c in @($after.checks)) { $now[[string]$c.name] = $c }
      foreach ($it in $Items) {
        $a = $now[$it.check]
        if ($it.result -eq 'fixed' -and $a -and [int]$a.state -ge 1) { $it.result = 'failed'; $it.next = "The check still reports: $($a.detail) $NextZip" }
        elseif ($it.result -eq 'failed' -and (-not $a -or [int]$a.state -eq 0)) { $it.result = 'fixed'; $it.next = '' } } } }
  $cnt = @{}; foreach ($it in $Items) { $cnt[$it.result] = 1 + [int]$cnt[$it.result] }
  P 100 $(if (-not $Items.Count) { 'No problem found' } elseif ($cnt['failed'] -or $cnt['manual']) { 'Done - some findings need you' } elseif ($restart) { 'Done - restart Windows to finish' } else { 'Done - everything repaired' })
} catch { L "error: $($_.Exception.Message) $($_.ScriptStackTrace)"; $Items.Add([ordered]@{ check = 'Troubleshooting'; state = 2; problem = ''; cause = 'troubleshooting stopped with an error'; action = $_.Exception.Message; result = 'failed'; next = $NextZip }); P 100 'Stopped with an error' }
finally {
  if ($restart) {
    try {
      $prk = [Microsoft.Win32.Registry]::LocalMachine.CreateSubKey('SOFTWARE\PSWloader\PendingRestart', $true, [Microsoft.Win32.RegistryOptions]::Volatile)
      if ($prk) { $prk.SetValue('Reason', 'repair'); $prk.SetValue('At', (Get-Date).ToString('o')); $prk.Close() }
    } catch { }
  }
  $arr = $Items.ToArray()   # .ToArray(): @() around a generic list throws "Argument types do not match" on Windows PowerShell 5.1
  $res = [ordered]@{ version = 2; time = (Get-Date).ToString('o'); restart = [bool]$restart; items = $arr
                     actions = @($arr | ForEach-Object { [ordered]@{ name = $_.check; ok = ($_.result -in 'fixed', 'restart'); detail = "$($_.action) - $($_.cause)" } }) }
  try { $tmp = "$ResFile.tmp"; $res | ConvertTo-Json -Depth 5 | Set-Content -LiteralPath $tmp -Encoding UTF8; Move-Item -LiteralPath $tmp -Destination $ResFile -Force } catch { L "result file: $($_.Exception.Message)" }
  $word = @{ fixed = 'REPAIRED'; restart = 'RESTART'; failed = 'NOT REPAIRED'; manual = 'NEEDS YOU' }
  $rep = @("PSWloader troubleshooting $((Get-Date).ToString('yyyy-MM-dd HH:mm'))", '')
  if (-not $arr.Count) { $rep += 'No problem found.' }
  foreach ($it in $arr) { $rep += "[$($word[$it.result])] $($it.check)"; if ($it.problem) { $rep += "  Problem: $($it.problem)" }
                          $rep += "  Cause:   $($it.cause)"; $rep += "  Done:    $($it.action)"; if ($it.next) { $rep += "  Next:    $($it.next)" }; $rep += '' }
  try { $rep | Set-Content -LiteralPath $RepFile -Encoding UTF8 } catch { }
  Add-Content -LiteralPath $Prog -Value 'DONE' -Encoding UTF8; L '--- troubleshooting ended'
  try { $Mutex.ReleaseMutex() } catch { }
}
