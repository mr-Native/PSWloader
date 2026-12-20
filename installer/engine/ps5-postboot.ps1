# ps5-postboot.ps1 v1.0.4 (v1.0.4: the hotplug settings are written only when missing - a value a user set stays; v1.0.3: USB hubs and input devices are never switched off to save power; v1.0.2: the hotplug settings of GPU driver 1228+ once the state exists; v1.0.1: every PS5 GPU id, not only 13FC/13FE) - installed by PS5 Windows Setup as task "PS5-BootConfirm" (SYSTEM,
# at logon +90 s and at startup +4 min). Replaces the two old tasks PS5ConfirmStart (T1) and PS5NagiStartConfirm (T2).
#  1. Boot-loop guard of bc250kmd: UnconfirmedStarts=0 in the active StateV2 generation, once the desktop runs
#     (explorer present) or the GPU reports Status OK. At >= 2 unconfirmed starts the KMD refuses to start (Code 43).
#  2. A1 once per generation (only with exactly one generation): EnableGpuPresentBlit=1, EnableCddDwmInterop=0
#     in the active generation's Data, only when exactly one generation exists. Takes effect with the next driver start.
#  3. EnableDisplayModes=0 in the active generation's Data (the release KMD runs with mode 0).
#  4. v1.0.2: Parameters\EnableHotplugModeSet=7 and Ps5EdidDescriptor=1 (monitor change, real resolutions) - only once StateV2
#     exists: the KMD creates its state only while Parameters holds nothing but DefaultsV2 (fresh installs failed with
#     0xC0000182), so the INF no longer writes them. Takes effect with the next driver start.
#  5. v1.0.3 (the USB hub dropped out completely or partly, sporadically; input devices came back, a keyboard's lighting
#     only after replugging): Windows put the front hub and the HID devices to sleep
#     (DeviceSelectiveSuspended 1 although selective suspend is off in the power plan - that setting does not cover the
#     "allow the computer to turn off this device" switch of hubs and HID devices). After waking, the keyboard lost its
#     lighting or failed enumeration (port status FailedEnumeration, a port cycle did not help, only power). Every boot:
#     Services\USB\DisableSelectiveSuspend = 1 and, for every present USB hub / composite / HID device, the power-management
#     switch off (MSPower_DeviceEnable) and EnhancedPowerManagementEnabled/AllowIdleIrpInD3 = 0. Runs before the GPU part.
# Log: C:\ps5-work\ps5-postboot.log
$ErrorActionPreference = 'Stop'
$log = 'C:\ps5-work\ps5-postboot.log'; New-Item -ItemType Directory -Force C:\ps5-work | Out-Null
function L($m) { Add-Content $log ('{0:o} {1}' -f (Get-Date), $m) }
# v1.4-PRE1.4 (#140): clear stale Stage-2 flags on ESP immediately on normal desktop boot BEFORE any slow PnP/CIM work
# (so a stale installing.flag from WinPE can never survive a 1-CPU boot timeout).
try {
  $stp = Get-ItemProperty 'HKLM:\SYSTEM\Setup' -ErrorAction SilentlyContinue
  if ($stp -and [int]$stp.SystemSetupInProgress -eq 0 -and [int]$stp.OOBEInProgress -eq 0) {
    $sysDisk = try { (Get-Partition -DriveLetter $env:SystemDrive[0] -ErrorAction Stop).DiskNumber } catch { -1 }
    $esps = @(Get-Partition -ErrorAction SilentlyContinue | Where-Object { [string]$_.GptType -eq '{c12a7328-f81f-11d2-ba4b-00a0c93ec93b}' -or $_.IsSystem })
    $mounted = @()
    try {
      foreach ($p in $esps) {
        $root = $null; $temp = $false
        if ($p.DriveLetter -and $p.DriveLetter -ne [char]0 -and (Test-Path -LiteralPath "$($p.DriveLetter):\")) { $root = "$($p.DriveLetter):" }
        else {
          foreach ($c in [char[]]'SRQPONMLKJIHGT') {
            if (Test-Path -LiteralPath "${c}:\") { continue }
            try { Add-PartitionAccessPath -DiskNumber $p.DiskNumber -PartitionNumber $p.PartitionNumber -AccessPath "${c}:\" -ErrorAction Stop; Start-Sleep -Milliseconds 150 } catch { break }
            if (Test-Path -LiteralPath "${c}:\") { $root = "${c}:"; $temp = $true }
            break
          }
        }
        if (-not $root) { continue }
        if ($temp) { $mounted += @{ Disk = $p.DiskNumber; Part = $p.PartitionNumber; Root = $root } }
        $mine = (Test-Path -LiteralPath "$root\PS5UEFI.CFG") -or (Test-Path -LiteralPath "$root\PSWloader") -or
                (($p.DiskNumber -eq $sysDisk) -and (Test-Path -LiteralPath "$root\EFI\Microsoft\Boot\bootmgfw.efi"))
        if (-not $mine) { continue }
        foreach ($sf in @('installing.flag', 'stage2-done.flag', 'stage2-cks-try.flag', 'stage2-1cpu-tries.txt')) {
          $sfp = "$root\PSWloader\$sf"
          if (Test-Path -LiteralPath $sfp) {
            Remove-Item -LiteralPath $sfp -Force -ErrorAction SilentlyContinue
            L "stage2-cleanup: removed stale \PSWloader\$sf on disk $($p.DiskNumber) part $($p.PartitionNumber)"
          }
        }
      }
      if (-not $esps.Count) {
        $mvChar = $null
        foreach ($c in [char[]]'SRQPO') {
          if (-not (Test-Path -LiteralPath "${c}:\")) {
            & mountvol.exe "${c}:" /S 2>&1 | Out-Null
            if (Test-Path -LiteralPath "${c}:\") { $mvChar = "${c}:"; break }
          }
        }
        if ($mvChar) {
          foreach ($sf in @('installing.flag', 'stage2-done.flag', 'stage2-cks-try.flag', 'stage2-1cpu-tries.txt')) {
            $sfp = "$mvChar\PSWloader\$sf"
            if (Test-Path -LiteralPath $sfp) {
              Remove-Item -LiteralPath $sfp -Force -ErrorAction SilentlyContinue
              L "stage2-cleanup: removed stale \PSWloader\$sf via mountvol $mvChar"
            }
          }
          & mountvol.exe $mvChar /D 2>&1 | Out-Null
        }
      }
    } finally {
      foreach ($m in $mounted) {
        try { Remove-PartitionAccessPath -DiskNumber $m.Disk -PartitionNumber $m.Part -AccessPath "$($m.Root)\" -ErrorAction SilentlyContinue } catch { }
      }
    }
  }
} catch { L "stage2-cleanup: $($_.Exception.Message)" }
try {   # 5. v1.0.3: USB hubs and input devices stay powered
  $uk = 'HKLM:\SYSTEM\CurrentControlSet\Services\USB'
  if (-not (Test-Path $uk)) { New-Item $uk -Force | Out-Null }
  if ((Get-ItemProperty $uk -Name DisableSelectiveSuspend -ErrorAction SilentlyContinue).DisableSelectiveSuspend -ne 1) {
    New-ItemProperty $uk -Name DisableSelectiveSuspend -PropertyType DWord -Value 1 -Force | Out-Null; L 'usb: DisableSelectiveSuspend=1' }
  $usbDev = @(Get-PnpDevice -PresentOnly -ErrorAction SilentlyContinue | Where-Object { $_.InstanceId -match '^USB\\' -and
             ($_.Service -in 'USBHUB3', 'usbhub', 'usbccgp', 'HidUsb' -or $_.Class -in 'USB', 'HIDClass') })
  $mspower = @(Get-CimInstance -Namespace root\wmi -ClassName MSPower_DeviceEnable -ErrorAction SilentlyContinue)
  $nOff = 0
  foreach ($dv in $usbDev) {
    $dp = "HKLM:\SYSTEM\CurrentControlSet\Enum\$($dv.InstanceId)\Device Parameters"
    if (Test-Path $dp) { foreach ($v in 'EnhancedPowerManagementEnabled', 'AllowIdleIrpInD3') {
      if ((Get-ItemProperty $dp -Name $v -ErrorAction SilentlyContinue).$v -ne 0) { New-ItemProperty $dp -Name $v -PropertyType DWord -Value 0 -Force | Out-Null } } }
    foreach ($x in @($mspower | Where-Object { $_.InstanceName -like "$($dv.InstanceId)*" -and $_.Enable })) {
      $x.Enable = $false; Set-CimInstance -InputObject $x -ErrorAction SilentlyContinue; $nOff++ }
  }
  if ($nOff) { L "usb: power-management switch off for $nOff device(s) of $($usbDev.Count)" }
} catch { L "usb: ERROR $($_.Exception.Message)" }
try {
  $b = 'HKLM:\SYSTEM\CurrentControlSet\Services\bc250kmd\SharedState\StateV2'
  if (-not (Test-Path $b)) { L 'no StateV2 (bc250kmd never started yet)'; exit 0 }
  $pk = 'HKLM:\SYSTEM\CurrentControlSet\Services\bc250kmd\Parameters'   # v1.0.2
  $hotplugChanged = $false
  foreach ($kv in @(@('EnableHotplugModeSet', 7), @('Ps5EdidDescriptor', 1))) {
    # r4: only a missing value is set - a value a user (or a repair) wrote stays as it is
    if ($null -eq (Get-ItemProperty $pk -Name $kv[0] -ErrorAction SilentlyContinue).($kv[0])) { New-ItemProperty $pk -Name $kv[0] -PropertyType DWord -Value $kv[1] -Force | Out-Null; $hotplugChanged = $true; L "hotplug setting $($kv[0])=$($kv[1]) set (active from the next start)" } }
  $a = (Get-ItemProperty $b).Active; $d = "$b\Generations\$a\Data"
  $gens = @(Get-ChildItem "$b\Generations" -ErrorAction SilentlyContinue)
  # v1.3.4-r7 (#107): match ONLY the PS5 GPU (Display class / DEV_13F* or DEV_13D*), never HDMI Audio DEV_13EA/13EB!
  $gpu = @(Get-PnpDevice -PresentOnly | Where-Object {
    ($_.Class -eq 'Display' -and $_.InstanceId -match 'VEN_1002&DEV_13[0-9A-F]{2}') -or
    ($_.InstanceId -match 'VEN_1002&DEV_13(F[0-9A-F]|D[0-9A-F])')
  })
  $desk = @(Get-Process explorer -ErrorAction SilentlyContinue).Count -gt 0
  $old = (Get-ItemProperty $d -ErrorAction SilentlyContinue).UnconfirmedStarts
  # v1.4-PRE1.4 (#99): keep user's 40 CU opt-in across GPU driver updates (new StateV2 generation starts without CuMode)
  # unless the driver fell back via CuModeClosedReason or the user is in Efficiency preset.
  try {
    $cuP0 = Get-ItemProperty $d -ErrorAction SilentlyContinue
    $pswK = 'HKLM:\SOFTWARE\PSWloader'
    if ($cuP0 -and $null -ne $cuP0.CuModeClosedReason) {
      if (Test-Path $pswK) { New-ItemProperty -Path $pswK -Name 'CuUnlock' -PropertyType DWord -Value 0 -Force | Out-Null }
    } elseif ($cuP0 -and $cuP0.CuMode -eq 40) {
      if (-not (Test-Path $pswK)) { New-Item -Path $pswK -Force | Out-Null }
      if ((Get-ItemProperty -Path $pswK -Name 'CuUnlock' -ErrorAction SilentlyContinue).CuUnlock -ne 1) {
        New-ItemProperty -Path $pswK -Name 'CuUnlock' -PropertyType DWord -Value 1 -Force | Out-Null
      }
    } elseif ($cuP0 -and $null -eq $cuP0.CuMode) {
      $cuOpt = (Get-ItemProperty -Path $pswK -Name 'CuUnlock' -ErrorAction SilentlyContinue).CuUnlock
      if ($cuOpt -eq 1) {
        $pwrPr = ''
        try { $pwrPr = [string](Get-Content 'C:\ProgramData\PSWloader\dashboard\power-state.json' -Raw -ErrorAction Stop | ConvertFrom-Json).powerPreset } catch { }
        if ($pwrPr -ne 'efficiency') {
          New-ItemProperty -Path $d -Name 'CuMode' -PropertyType DWord -Value 40 -Force | Out-Null
          L "cumode: restored 40 CU opt-in on new StateV2 generation $a (active at next start)"
        }
      }
    }
  } catch { }
  if ($gpu.Count -and $gpu[0].Status -eq 'OK') {
    New-ItemProperty $d -Name UnconfirmedStarts -PropertyType DWord -Value 0 -Force | Out-Null
    New-ItemProperty $d -Name BootGuardAutoRetry -PropertyType DWord -Value 0 -Force | Out-Null
    try {
      $srRes = [string](Get-ItemProperty "$d\StartRecord" -Name Result -ErrorAction SilentlyContinue).Result
      $cuP = Get-ItemProperty $d -ErrorAction SilentlyContinue
      if ($srRes -notin 'failed', 'guard' -and $cuP -and $cuP.CuMode -eq 40 -and $cuP.CuModeLastApplied -eq 40 -and $null -ne $cuP.CuModePending -and [int]$cuP.CuModePending -gt 0) {
        $pend = [int]$cuP.CuModePending
        Remove-ItemProperty -Path $d -Name 'CuModePending' -ErrorAction SilentlyContinue
        New-ItemProperty -Path $d -Name 'CuModeConfirmed' -PropertyType DWord -Value $pend -Force | Out-Null
        L "cumode: confirmed pending 40 CU request ($pend) on healthy GPU"
      }
    } catch { }
  }
  elseif ($desk -and -not $gpu.Count) {
    New-ItemProperty $d -Name UnconfirmedStarts -PropertyType DWord -Value 0 -Force | Out-Null
    New-ItemProperty $d -Name BootGuardAutoRetry -PropertyType DWord -Value 0 -Force | Out-Null
  }
  # v1.3.31 (GitHub #58) / v1.4-PRE1.4: if bc250kmd was stopped by BootLoopGuard (Code 43 after quick reboots
  # or driver updates before boot-confirm ran), allow at most ONE persistent auto-retry ONLY once on desktop ($desk).
  # Never clear UnconfirmedStarts / restart the GPU on the login screen ($desk=$false), and never retry repeatedly
  # across crashes (prevents infinite crash/reboot loops while keeping Microsoft Basic Display Adapter usable).
  if ($desk -and $gpu.Count -and $gpu[0].Status -ne 'OK') {
    $srStep = [string](Get-ItemProperty "$d\StartRecord" -Name Step -ErrorAction SilentlyContinue).Step
    if ($srStep -eq 'BootLoopGuard' -or $old -ge 2) {
      $bgRetries = [int]((Get-ItemProperty $d -Name BootGuardAutoRetry -ErrorAction SilentlyContinue).BootGuardAutoRetry)
      $vPath = 'SOFTWARE\PSWloader\VolatileBootGuardRecovery'
      $already = $false
      try { $rk = [Microsoft.Win32.Registry]::LocalMachine.OpenSubKey($vPath); if ($rk) { $already = $true; $rk.Close() } } catch { }
      if ($bgRetries -lt 1 -and -not $already) {
        try {
          $bk = [Microsoft.Win32.Registry]::LocalMachine.CreateSubKey('SOFTWARE\PSWloader')
          if ($bk) { $vk = $bk.CreateSubKey('VolatileBootGuardRecovery', $true, [Microsoft.Win32.RegistryOptions]::Volatile); if ($vk) { $vk.Close() }; $bk.Close() }
          New-ItemProperty $d -Name BootGuardAutoRetry -PropertyType DWord -Value ($bgRetries + 1) -Force | Out-Null
          New-ItemProperty $d -Name UnconfirmedStarts -PropertyType DWord -Value 0 -Force | Out-Null
          & pnputil.exe /restart-device "$($gpu[0].InstanceId)" 2>&1 | Out-Null
          L "gpu-bootguard: cleared BootLoopGuard (unconfirmed $old->0, retry=$($bgRetries + 1), step=$srStep, desktop=$desk) and restarted $($gpu[0].InstanceId) (exit $LASTEXITCODE)"
        } catch { L "gpu-bootguard: ERROR $($_.Exception.Message)" }
      } else {
        L "gpu-bootguard: keeping Basic Display Adapter (BootGuardAutoRetry=$bgRetries exhausted, step=$srStep) - run PSWloader Troubleshooting or update driver"
      }
    }
  }
  $changed = @()
  if ($gens.Count -eq 1 -and $gens[0].PSChildName -eq $a) {
    foreach ($kv in @(@('EnableGpuPresentBlit', 1), @('EnableCddDwmInterop', 0), @('EnableDisplayModes', 0))) {
      $cur = (Get-ItemProperty $d -Name $kv[0] -ErrorAction SilentlyContinue).($kv[0])
      if ($cur -ne $kv[1]) { New-ItemProperty $d -Name $kv[0] -PropertyType DWord -Value $kv[1] -Force | Out-Null; $changed += "$($kv[0])=$($kv[1]) (was $cur)" }
    }
  } else { $changed += "A1 skipped: generations=$($gens.Count) active=$a" }
  L ('gen={0} unconfirmed {1}->{2} desktop={3} gpu={4} {5}' -f $a, $old, (Get-ItemProperty $d).UnconfirmedStarts, $desk, ($gpu | Select-Object -First 1).Status, ($changed -join '; '))

  # v1.2.2: HDMI audio phantom-endpoint recovery. After a GPU driver swap or warm restart + FLAVA3 replay,
  # HDAUDIO\VEN_1002&DEV_AA01 can report OK while its AudioEndpoint stays CM_PROB_PHANTOM (0 sound devices).
  # If the HDMI codec is OK but no AudioEndpoint is OK, gently restart the codec once so Windows re-enumerates ELD.
  try {
    $hda = @(Get-PnpDevice -PresentOnly -ErrorAction SilentlyContinue | Where-Object { $_.InstanceId -like 'HDAUDIO\FUNC_01&VEN_1002&DEV_AA01*' -and $_.Status -eq 'OK' })
    if ($hda.Count) {
      $epOk = @(Get-PnpDevice -Class AudioEndpoint -PresentOnly -ErrorAction SilentlyContinue | Where-Object { $_.FriendlyName -match 'HDMI|High Definition Audio' -and $_.Status -eq 'OK' })
      if (-not $epOk.Count) {
        & pnputil.exe /restart-device "$($hda[0].InstanceId)" 2>&1 | Out-Null
        L "hdmi-audio: no active HDMI AudioEndpoint -> restarted $($hda[0].InstanceId) (exit $LASTEXITCODE)"
      }
    }
  } catch { L "hdmi-audio check: $($_.Exception.Message)" }

  # v1.3.4: Generic GPU hardware acceleration & High-Performance GPU preference for ALL installed browsers
  try {
    $wvArgs = [Environment]::GetEnvironmentVariable('WEBVIEW2_ADDITIONAL_BROWSER_ARGUMENTS', 'Machine')
    if ($wvArgs -and $wvArgs -match '--disable-gpu') {
      [Environment]::SetEnvironmentVariable('WEBVIEW2_ADDITIONAL_BROWSER_ARGUMENTS', $null, 'Machine')
      L 'browser-gpu: cleared --disable-gpu WebView2 machine override'
    }
    foreach ($bp in @(
      @('HKLM:\SOFTWARE\Policies\Microsoft\Edge', 'HardwareAccelerationModeEnabled', 1),
      @('HKLM:\SOFTWARE\Policies\Google\Chrome', 'HardwareAccelerationModeEnabled', 1),
      @('HKLM:\SOFTWARE\Policies\BraveSoftware\Brave', 'HardwareAccelerationModeEnabled', 1),
      @('HKLM:\SOFTWARE\Policies\Chromium', 'HardwareAccelerationModeEnabled', 1),
      @('HKLM:\SOFTWARE\Policies\Vivaldi', 'HardwareAccelerationModeEnabled', 1),
      @('HKLM:\SOFTWARE\Policies\Opera Software', 'HardwareAccelerationModeEnabled', 1),
      @('HKLM:\SOFTWARE\Policies\YandexBrowser', 'HardwareAccelerationModeEnabled', 1),
      @('HKLM:\SOFTWARE\Policies\Mozilla\Firefox', 'HardwareAcceleration', 1)
    )) {
      if ((Get-ItemProperty -Path $bp[0] -Name $bp[1] -ErrorAction SilentlyContinue).($bp[1]) -ne $bp[2]) {
        if (-not (Test-Path $bp[0])) { New-Item -Path $bp[0] -Force -ErrorAction SilentlyContinue | Out-Null }
        Set-ItemProperty -Path $bp[0] -Name $bp[1] -Value $bp[2] -Type DWord -ErrorAction SilentlyContinue
      }
    }
    $bExes = New-Object 'System.Collections.Generic.HashSet[string]' ([StringComparer]::OrdinalIgnoreCase)
    foreach ($smiRoot in @('HKLM:\SOFTWARE\Clients\StartMenuInternet', 'HKLM:\SOFTWARE\WOW6432Node\Clients\StartMenuInternet')) {
      Get-ChildItem $smiRoot -ErrorAction SilentlyContinue | ForEach-Object {
        $raw = [string](Get-ItemProperty "$($_.PSPath)\shell\open\command" -ErrorAction SilentlyContinue).'(default)'
        if ($raw -match '^\s*"([^"]+\.exe)"' -or $raw -match '^\s*([^\s"]+\.exe)') {
          if (Test-Path -LiteralPath $Matches[1]) { [void]$bExes.Add($Matches[1]) }
        }
      }
    }
    foreach ($exeNm in @('msedge.exe','chrome.exe','firefox.exe','brave.exe','opera.exe','vivaldi.exe','chromium.exe','waterfox.exe','librewolf.exe','floorp.exe','zen.exe','browser.exe','arc.exe')) {
      $ap = [string](Get-ItemProperty "HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\App Paths\$exeNm" -ErrorAction SilentlyContinue).'(default)'
      if ($ap) { $ap = $ap.Trim('"'); if (Test-Path -LiteralPath $ap) { [void]$bExes.Add($ap) } }
    }
    Get-ChildItem "$env:SystemDrive\Users" -Directory -ErrorAction SilentlyContinue | Where-Object { $_.Name -notin @('Public','Default','Default User','All Users') } | ForEach-Object {
      $la = Join-Path $_.FullName 'AppData\Local'
      foreach ($rel in @('Programs\Opera\opera.exe','Programs\Opera GX\opera.exe','Programs\BraveSoftware\Brave-Browser\Application\brave.exe','Vivaldi\Application\vivaldi.exe','Google\Chrome\Application\chrome.exe','Mozilla Firefox\firefox.exe','Chromium\Application\chrome.exe','Programs\Yandex\YandexBrowser\Application\browser.exe')) {
        $fp = Join-Path $la $rel
        if (Test-Path -LiteralPath $fp) { [void]$bExes.Add($fp) }
      }
    }
    if ($bExes.Count -gt 0) {
      Get-ChildItem 'Registry::HKEY_USERS' -ErrorAction SilentlyContinue | Where-Object { $_.PSChildName -match '^S-1-5-21-' -and $_.PSChildName -notlike '*_Classes' } | ForEach-Object {
        $gk = "Registry::$($_.Name)\Software\Microsoft\DirectX\UserGpuPreferences"
        if (-not (Test-Path $gk)) { New-Item -Path $gk -Force -ErrorAction SilentlyContinue | Out-Null }
        foreach ($bx in $bExes) {
          if ((Get-ItemProperty -Path $gk -Name $bx -ErrorAction SilentlyContinue).$bx -ne 'GpuPreference=2;') {
            Set-ItemProperty -Path $gk -Name $bx -Value 'GpuPreference=2;' -Type String -ErrorAction SilentlyContinue
          }
        }
      }
    }
  } catch { L "browser-gpu: $($_.Exception.Message)" }

  # v1.3.4-pre1: Guard against S4 hibernation / Fast Startup (Hiberboot) re-enablement (PS5 has no S3/S4 support)
  try {
    $hbVal = (Get-ItemProperty 'HKLM:\SYSTEM\CurrentControlSet\Control\Session Manager\Power' -Name HiberbootEnabled -ErrorAction SilentlyContinue).HiberbootEnabled
    $heVal = (Get-ItemProperty 'HKLM:\SYSTEM\CurrentControlSet\Control\Power' -Name HibernateEnabled -ErrorAction SilentlyContinue).HibernateEnabled
    if ([IO.File]::Exists("$env:SystemDrive\hiberfil.sys") -or ($hbVal -ne 0) -or ($heVal -ne 0)) {
      & powercfg.exe /hibernate off 2>$null | Out-Null
      Set-ItemProperty -Path 'HKLM:\SYSTEM\CurrentControlSet\Control\Session Manager\Power' -Name HiberbootEnabled -Value 0 -Type DWord -Force -ErrorAction SilentlyContinue
      Set-ItemProperty -Path 'HKLM:\SYSTEM\CurrentControlSet\Control\Power' -Name HibernateEnabled -Value 0 -Type DWord -Force -ErrorAction SilentlyContinue
      Set-ItemProperty -Path 'HKLM:\SYSTEM\CurrentControlSet\Control\Power' -Name HibernateEnabledDefault -Value 0 -Type DWord -Force -ErrorAction SilentlyContinue
      L 'power: disabled unsupported hibernation / Fast Startup (S4)'
    }
  } catch { L "hiber-guard: $($_.Exception.Message)" }

  # v1.4-PRE2.2: Ensure connected EDID monitors/TVs carry their real VESA EDID display name instead of "Generic PnP Monitor"
  try {
    $hwNames = 'C:\ps5-work\set-hw-names.ps1'
    if (Test-Path -LiteralPath $hwNames) {
      $needMonName = $false
      foreach ($hw in @(Get-ChildItem -LiteralPath 'HKLM:\SYSTEM\CurrentControlSet\Enum\DISPLAY' -ErrorAction SilentlyContinue)) {
        foreach ($inst in @(Get-ChildItem -LiteralPath $hw.PSPath -ErrorAction SilentlyContinue)) {
          $ed = (Get-ItemProperty -LiteralPath "$($inst.PSPath)\Device Parameters" -Name EDID -ErrorAction SilentlyContinue).EDID
          if ($ed -isnot [byte[]] -or $ed.Length -lt 128) { continue }
          $md = (Get-ItemProperty -LiteralPath $inst.PSPath -Name Driver -ErrorAction SilentlyContinue).Driver
          $mc = if ($md) { "HKLM:\SYSTEM\CurrentControlSet\Control\Class\$md" } else { '' }
          $ip = if ($mc -and (Test-Path -LiteralPath $mc)) { [string](Get-ItemProperty -LiteralPath $mc -Name InfPath -ErrorAction SilentlyContinue).InfPath } else { '' }
          if ($ip -and $ip -ine 'monitor.inf' -and -not (Test-Path 'HKLM:\SOFTWARE\PS5Names\OrigMonitors')) { continue }
          $fn = [string](Get-ItemProperty -LiteralPath $inst.PSPath -Name FriendlyName -ErrorAction SilentlyContinue).FriendlyName
          $dd = if ($mc -and (Test-Path -LiteralPath $mc)) { [string](Get-ItemProperty -LiteralPath $mc -Name DriverDesc -ErrorAction SilentlyContinue).DriverDesc } else { $fn }
          if ([string]::IsNullOrWhiteSpace($fn) -or $fn -match '^(?i)(@monitor\.inf|Generic\b)' -or $dd -ne $fn) { $needMonName = $true; break }
        }
        if ($needMonName) { break }
      }
      if ($needMonName) {
        & $hwNames -Mode apply *>$null
        L 'display: applied EDID monitor display name(s) via set-hw-names.ps1'
      }
    }
  } catch { L "display-name: $($_.Exception.Message)" }

  # v1.3.4-pre1: Log detected GPU architecture (Non-Pro Oberon vs PS5 Pro Viola firmware/CU state)
  # v1.4-beta-r7: Auto-stage PS5 Pro viola_*.bin from ESP (\PSWloader\viola) or USB (\PSW\lib\firmware\amdgpu) into System32\drivers\
  $violaStagedCount = 0
  try {
    $gpLog = Get-CimInstance Win32_VideoController -ErrorAction SilentlyContinue | Where-Object { $_.PNPDeviceID -match 'VEN_1002' } | Select-Object -First 1
    if ($gpLog) {
      $isProGpu = ($gpLog.PNPDeviceID -match 'DEV_13D[AC]')
      $arch = if ($isProGpu) { 'Viola (PS5 Pro)' } else { 'Oberon (PS5)' }
      L "gpu: $arch name='$($gpLog.Name)' drv=$($gpLog.DriverVersion) id=$($gpLog.PNPDeviceID)"
      if ($isProGpu) {
        $vFiles = @('viola_ce.bin','viola_me.bin','viola_mec.bin','viola_mec2.bin','viola_pfp.bin','viola_rlc.bin','viola_sdma.bin','viola_sdma1.bin')
        $drvDir = Join-Path $env:SystemRoot 'System32\drivers'
        $haveAll = (@($vFiles | Where-Object { (Test-Path -LiteralPath (Join-Path $drvDir $_)) -and (Get-Item -LiteralPath (Join-Path $drvDir $_)).Length -gt 0 }).Count -eq 8)
        if (-not $haveAll) {
          $mountedEsp = @()
          try {
            $cands = New-Object System.Collections.Generic.List[string]
            foreach ($d in (Get-PSDrive -PSProvider FileSystem -ErrorAction SilentlyContinue)) {
              $r = $d.Root.TrimEnd('\')
              $cands.Add((Join-Path $r 'PSWloader\viola'))
              $cands.Add((Join-Path $r 'PSW\lib\firmware\amdgpu'))
            }
            if (Get-Command Get-Partition -ErrorAction SilentlyContinue) {
              $espParts = @(Get-Partition -ErrorAction SilentlyContinue | Where-Object { $_.GptType -eq '{c12a7328-f81f-11d2-ba4b-00a0c93ec93b}' })
              foreach ($ep in $espParts) {
                if ($ep.DriveLetter) {
                  $cands.Add("$($ep.DriveLetter):\PSWloader\viola")
                  continue
                }
                $freeL = [char[]](83..90) | Where-Object { -not (Test-Path "$($_):\") } | Select-Object -First 1
                if ($freeL) {
                  try {
                    Set-Partition -DiskNumber $ep.DiskNumber -PartitionNumber $ep.PartitionNumber -NewDriveLetter $freeL -ErrorAction Stop
                    $mountedEsp += [pscustomobject]@{ Disk = $ep.DiskNumber; Part = $ep.PartitionNumber; Letter = $freeL }
                    $cands.Add("$($freeL):\PSWloader\viola")
                  } catch { }
                }
              }
            }
            $sFree = [char[]](70..82) | Where-Object { -not (Test-Path "$($_):\") } | Select-Object -Last 1
            if ($sFree) {
              $null = & mountvol.exe "$($sFree):" /S 2>&1
              if ($LASTEXITCODE -eq 0 -and (Test-Path "$($sFree):\")) {
                $mountedEsp += [pscustomobject]@{ Mountvol = "$($sFree):" }
                $cands.Add("$($sFree):\PSWloader\viola")
              }
            }
            foreach ($vSrc in $cands) {
              if (@($vFiles | Where-Object { (Test-Path -LiteralPath (Join-Path $vSrc $_)) -and (Get-Item -LiteralPath (Join-Path $vSrc $_)).Length -gt 0 }).Count -ne 8) { continue }
              foreach ($vf in $vFiles) {
                $s = Join-Path $vSrc $vf; $t = Join-Path $drvDir $vf; $h = (Get-FileHash -LiteralPath $s -Algorithm SHA256).Hash
                if ((Test-Path -LiteralPath $t) -and (Get-FileHash -LiteralPath $t -Algorithm SHA256).Hash -eq $h) { continue }
                Copy-Item -LiteralPath $s -Destination "$t.new" -Force -ErrorAction Stop
                if ((Get-FileHash -LiteralPath "$t.new" -Algorithm SHA256).Hash -ne $h) { throw "hash mismatch on $vf" }
                Move-Item -LiteralPath "$t.new" -Destination $t -Force -ErrorAction Stop
                $violaStagedCount++
              }
              L "viola-sync: staged $violaStagedCount new file(s) from $vSrc into $drvDir"
              break
            }
          } finally {
            foreach ($m in $mountedEsp) {
              if ($m.Mountvol) { $null = & mountvol.exe $m.Mountvol /D 2>&1 }
              elseif ($m.Letter) { try { Remove-PartitionAccessPath -DiskNumber $m.Disk -PartitionNumber $m.Part -AccessPath "$($m.Letter):\" -ErrorAction SilentlyContinue } catch { } }
            }
          }
        }
        $vp = Get-ItemProperty 'HKLM:\SYSTEM\CurrentControlSet\Services\ps5pwr\Parameters' -ErrorAction SilentlyContinue
        if ($vp) { $vRes = if ($null -ne $vp.ViolaWgpResult) { $v64 = [int64]$vp.ViolaWgpResult; if ($v64 -gt 2147483647) { [int]($v64 - 4294967296) } else { [int]$v64 } } else { '' }; L "viola: fw=$($vp.ViolaFirmware) state=$($vp.ViolaState) wgp=$($vp.ViolaWgpBefore)->$($vp.ViolaWgpAfter) ($([int]$vp.ViolaWgpAfter * 2) CU) result=$vRes" }
      }
    }
  } catch { L "viola-sync: $($_.Exception.Message)" }

  # Idempotent unified RAM / SysMain convergence (in case Windows Update or first-boot OOBE re-enabled SysMain/Prefetch)
  try {
    $smPath = 'HKLM:\SYSTEM\CurrentControlSet\Services\SysMain'
    $pfPath = 'HKLM:\SYSTEM\CurrentControlSet\Control\Session Manager\Memory Management\PrefetchParameters'
    $smStart = (Get-ItemProperty -LiteralPath $smPath -Name 'Start' -ErrorAction SilentlyContinue).Start
    $sfVal = (Get-ItemProperty -LiteralPath $pfPath -Name 'EnableSuperfetch' -ErrorAction SilentlyContinue).EnableSuperfetch
    $maDirty = $false
    try {
      $ma = Get-MMAgent -ErrorAction Stop
      if ($ma.MemoryCompression -or $ma.PageCombining -or $ma.ApplicationLaunchPrefetching -or $ma.ApplicationPreLaunch -or $ma.OperationAPI) { $maDirty = $true }
    } catch { }
    if ($maDirty -or $smStart -ne 4 -or $sfVal -ne 0) {
      foreach ($mmSw in @('MemoryCompression','PageCombining','ApplicationLaunchPrefetching','ApplicationPreLaunch','OperationAPI')) {
        try { $mmP = @{ $mmSw = $true; ErrorAction = 'SilentlyContinue' }; Disable-MMAgent @mmP } catch { }
      }
      if (-not (Test-Path -LiteralPath $pfPath)) { New-Item -Path $pfPath -Force -ErrorAction SilentlyContinue | Out-Null }
      Set-ItemProperty -LiteralPath $pfPath -Name 'EnableSuperfetch' -Value 0 -Type DWord -Force -ErrorAction SilentlyContinue
      Set-Service -Name 'SysMain' -StartupType Disabled -ErrorAction SilentlyContinue
      if (Test-Path -LiteralPath $smPath) { Set-ItemProperty -LiteralPath $smPath -Name 'Start' -Value 4 -Type DWord -Force -ErrorAction SilentlyContinue }
      & sc.exe stop SysMain 2>$null | Out-Null
      L "ram-opt: converged MMAgent/EnableSuperfetch=0/SysMain=Disabled"
    }
  } catch { L "ram-opt: $($_.Exception.Message)" }

  # Persist highest confirmed native PSWloader.elf boot revision across future ESP-chainloaded reboots
  try {
    $oems = @((Get-CimInstance Win32_ComputerSystem -ErrorAction SilentlyContinue).OEMStringArray)
    foreach ($o in $oems) {
      if ([string]$o -match '^PSW_BOOT=elf:(r(\d+)\.(\d+)\.(\d+))$') {
        $newRev = $Matches[1]
        $newVal = [int64]$Matches[2] * 1000000 + [int64]$Matches[3] * 1000 + [int64]$Matches[4]
        $curRev = [string](Get-ItemProperty 'HKLM:\SOFTWARE\PSWloader' -Name 'ConfirmedElfRev' -ErrorAction SilentlyContinue).ConfirmedElfRev
        $curVal = 0
        if ($curRev -match '^r(\d+)\.(\d+)\.(\d+)$') { $curVal = [int64]$Matches[1] * 1000000 + [int64]$Matches[2] * 1000 + [int64]$Matches[3] }
        if ($newVal -gt $curVal) {
          if (-not (Test-Path 'HKLM:\SOFTWARE\PSWloader')) { New-Item -Path 'HKLM:\SOFTWARE\PSWloader' -Force -ErrorAction SilentlyContinue | Out-Null }
          Set-ItemProperty -Path 'HKLM:\SOFTWARE\PSWloader' -Name 'ConfirmedElfRev' -Value $newRev -Type String -Force -ErrorAction SilentlyContinue
          L "elf-rev: persisted ConfirmedElfRev=$newRev"
        }
        break
      }
    }
  } catch { L "elf-rev: $($_.Exception.Message)" }

  # v1.2.2: post-update verification + reboot-cover lifecycle with strict loop guard (max 1 automatic restart).
  # Verifies all PS5 drivers (GPU, power/fan, Ethernet, Wi-Fi IW620/MediaTek, Bluetooth) and checks whether
  # another restart is still needed (GPU real-mode settings, CM_PROB_NEED_RESTART=14, CONFIGFLAG_REINSTALL=0x20).
  # Stage cap: stage < 2 -> at most ONE automatic restart; stage >= 2 -> ALWAYS clear cover & show desktop (never loops).
  $marker = 'C:\PSWSetup\Update\reboot-pending.txt'
  $violaRebootFlag = 'C:\ProgramData\PSWloader\viola-rebooted.flag'
  $vpStateNow = -1
  try { $vpS = Get-ItemProperty 'HKLM:\SYSTEM\CurrentControlSet\Services\ps5pwr\Parameters' -ErrorAction SilentlyContinue; if ($vpS -and $null -ne $vpS.ViolaState) { $vpStateNow = [int]$vpS.ViolaState } } catch { }
  if (Test-Path $marker) {
    $mk = @{}; foreach ($ln in (Get-Content $marker -ErrorAction SilentlyContinue)) { if ($ln -match '^\s*([^=]+)=(.*)$') { $mk[$Matches[1].Trim()] = $Matches[2].Trim() } }
    $stage = 0; [void][int]::TryParse([string]$mk['stage'], [ref]$stage)
    $deskNow = @(Get-Process explorer -ErrorAction SilentlyContinue).Count -gt 0

    $reasons = New-Object System.Collections.Generic.List[string]
    if ($hotplugChanged) { $reasons.Add('gpu-realmode') }
    if ($violaStagedCount -gt 0 -and $vpStateNow -ne 1 -and -not (Test-Path $violaRebootFlag)) {
      New-Item -ItemType Directory -Force 'C:\ProgramData\PSWloader' -ErrorAction SilentlyContinue | Out-Null
      Set-Content -LiteralPath $violaRebootFlag -Value (Get-Date).ToString('o') -Encoding ASCII -ErrorAction SilentlyContinue
      $reasons.Add('viola-fw-staged')
    }
    $drvReport = New-Object System.Collections.Generic.List[object]
    foreach ($svc in 'bc250kmd', 'ps5pwr', 'ps5gbe', 'ps5wifi', 'mtkwlex', 'mtkwecx', 'ps5btx') {
      $devs = @(Get-CimInstance Win32_PnPEntity -Filter "Service='$svc'" -ErrorAction SilentlyContinue)
      foreach ($dv in $devs) {
        $ver = (Get-PnpDeviceProperty -InstanceId $dv.PNPDeviceID -KeyName DEVPKEY_Device_DriverVersion -ErrorAction SilentlyContinue).Data
        $cf = (Get-ItemProperty "HKLM:\SYSTEM\CurrentControlSet\Enum\$($dv.PNPDeviceID)" -Name ConfigFlags -ErrorAction SilentlyContinue).ConfigFlags
        $drvReport.Add([ordered]@{ service = $svc; status = $dv.Status; code = [int]$dv.ConfigManagerErrorCode; version = [string]$ver })
        if ([int]$dv.ConfigManagerErrorCode -eq 14) { $reasons.Add("${svc}:need-restart") }
        if ($null -ne $cf -and (([int]$cf) -band 0x20) -ne 0) { $reasons.Add("${svc}:reinstall-flag") }
      }
    }
    $drvSummary = ($drvReport | ForEach-Object { "$($_.service)=$($_.status)(c$($_.code),$($_.version))" }) -join ' '
    L "post-update verify (stage=$stage desktop=$deskNow): $drvSummary | reasons=$($reasons -join ',')"

    if ($reasons.Count -gt 0 -and $stage -lt 2 -and $deskNow) {
      Set-Content $marker "phase=applying`r`nstage=2`r`nstep=Finishing driver setup and restarting once more" -Encoding UTF8
      L "reboot-cover: restart needed ($($reasons -join ', ')) -> one automatic restart (stage $stage->2), loop-guarded"
      Start-Process -FilePath "$env:SystemRoot\System32\shutdown.exe" -ArgumentList '/r', '/t', '6', '/f', '/c', '"PSWloader finishes driver updates"' -WindowStyle Hidden
    } elseif ($reasons.Count -eq 0 -or $deskNow -or $stage -ge 2) {
      try {
        [ordered]@{
          verifiedAt  = (Get-Date).ToString('o')
          stage       = $stage
          needRestart = ($reasons.Count -gt 0)
          reasons     = $reasons.ToArray()
          drivers     = $drvReport.ToArray()
          ok          = (@($drvReport | Where-Object { $_.code -ne 0 }).Count -eq 0)
        } | ConvertTo-Json -Depth 4 | Set-Content -LiteralPath 'C:\PSWSetup\Update\verify-result.json' -Encoding UTF8
      } catch { }
      # v1.2.3: always remove reboot-pending.txt BEFORE running PSWSelfCheck so "Restart pending" clears immediately on reboot
      Remove-Item $marker -Force -ErrorAction SilentlyContinue
      Unregister-ScheduledTask -TaskName 'PSWloader Reboot Cover' -Confirm:$false -ErrorAction SilentlyContinue
      try {
        $sc = @('C:\PSWloader\selfcheck\PSWSelfCheck.ps1', "$env:ProgramFiles\PSWloader\PSWSelfCheck.ps1") | Where-Object { Test-Path -LiteralPath $_ } | Select-Object -First 1
        if ($sc) { & powershell.exe -NoProfile -ExecutionPolicy Bypass -File $sc -ChecksOnly 2>&1 | Out-Null }
      } catch { }
      L "reboot-cover: verification complete (stage=$stage desktop=$deskNow) -> marker removed + cover task unregistered + checks refreshed"
    } else {
      L "reboot-cover: waiting for desktop (stage=$stage reasons=$($reasons -join ','))"
    }
  } elseif ($violaStagedCount -gt 0) {
    try {
      $sc = @('C:\PSWloader\selfcheck\PSWSelfCheck.ps1', "$env:ProgramFiles\PSWloader\PSWSelfCheck.ps1") | Where-Object { Test-Path -LiteralPath $_ } | Select-Object -First 1
      if ($sc) { & powershell.exe -NoProfile -ExecutionPolicy Bypass -File $sc -ChecksOnly 2>&1 | Out-Null }
    } catch { }
    if ($vpStateNow -ne 1 -and -not (Test-Path $violaRebootFlag) -and $desk) {
      New-Item -ItemType Directory -Force 'C:\ProgramData\PSWloader' -ErrorAction SilentlyContinue | Out-Null
      Set-Content -LiteralPath $violaRebootFlag -Value (Get-Date).ToString('o') -Encoding ASCII -ErrorAction SilentlyContinue
      L "viola-sync: staged $violaStagedCount file(s), ViolaState=$vpStateNow -> one automatic restart to activate 60-CU Viola firmware"
      Start-Process -FilePath "$env:SystemRoot\System32\shutdown.exe" -ArgumentList '/r', '/t', '6', '/f', '/c', '"PSWloader activates PS5 Pro 60-CU GPU firmware"' -WindowStyle Hidden
    }
  }
} catch { L "ERROR $($_.Exception.Message)"; exit 1 }
