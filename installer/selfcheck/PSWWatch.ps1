<#
PSWWatch.ps1 v1.7.2 (v1.7.2: rate-limited recurring HDMI audio self-healing (once per 3 min) when HDMI endpoint drops after lock/resume (#114); v1.7.1: ignore benign Winload 3077 against MS Endpoint Security Policy {60fd87f8} when the driver is Running, and guard against CustomKernelSignerLockedEnabled!=1 under Secure Boot; v1.7: a PS5 driver that Code Integrity refuses is never forced back into the boot chain (#113); v1.6: persistent HDMI audio self-healing; v1.5: Idle process priority so background checks never preempt foreground games; PCI Enum scan runs only on boot or while ps5nvmsi is still a SCSIAdapter class filter; ps5pwr -Hotplug runs in-process without spawning a nested powershell.exe; v1.4: copy of the display state - ps5pwr hotplug log ring and the GPU driver's display trail - per start in ...\watch\display, the last 10 starts kept; v1.3: USB disks run BOT - UASPStor loads pswbot.sys; v1.2: ps5nvmsi off the SCSIAdapter class filters; v1.1: boot guard against INACCESSIBLE_BOOT_DEVICE, see below) - background log for sporadic problems. Runs as SYSTEM from the task "PSWloader Watch"
(at startup and every 10 minutes) and appends to C:\PSWloader\logs\watch\watch.log:
  - every new warning, error and critical event of the System and Application logs (minus known noise),
    plus boot, shutdown and restart events (who asked for a restart, unexpected shutdowns, bug checks)
  - every change of a device problem (for example the GPU going to Code 43, a USB device dropping off)
  - at each start: when this script last ran before (= roughly when the previous session ended) and a copy of the
    firmware logs on the EFI system partition (they are overwritten at the next start) to ...\watch\uefi
Old files are rotated (watch.log at 5 MB, 6 files kept; the newest 30 firmware log copies kept). It also rotates the other
automatic PSWloader logs in C:\ps5-work, C:\PSWSetup\Update and C:\ProgramData\PSWloader\logs (5 MB -> <name>.old).
PSWSelfCheck.ps1 puts the whole folder into its zip.
#>
$ErrorActionPreference = 'SilentlyContinue'
try { [System.Diagnostics.Process]::GetCurrentProcess().PriorityClass = [System.Diagnostics.ProcessPriorityClass]::Idle } catch { }
$Dir = 'C:\PSWloader\logs\watch'
$Log = Join-Path $Dir 'watch.log'
$StateFile = Join-Path $Dir 'state.json'
New-Item -ItemType Directory -Force -Path $Dir | Out-Null

function W([string]$m) { Add-Content -Path $Log -Value $m -Encoding UTF8 }
function T($d) { '{0:yyyy-MM-dd HH:mm:ss}' -f $d }

# ps5m2flt as disk CLASS filter sits on every disk, also on the USB disk Windows runs from: once Windows refuses the driver, no
# disk starts (0x7B, #113). A USB Windows needs it on the internal M.2 only. Without ps5m2flt the M.2 shows its raw GameOS
# areas, so the class filter goes only when no NVMe can start unfiltered.
function Get-M2Controllers([string]$Cs) {
  foreach ($inst in @(Get-ChildItem "$Cs\Enum\PCI\*\*" -ErrorAction SilentlyContinue)) {
    $ip = Get-ItemProperty $inst.PSPath -ErrorAction SilentlyContinue
    if (-not $ip -or ((@($ip.CompatibleIDs) + @($ip.HardwareID)) -join ' ') -notmatch '(?i)CC_010802') { continue }
    $disks = @()
    if ($ip.ParentIdPrefix) {
      $pre = "$($ip.ParentIdPrefix)&"
      $disks = @(Get-ChildItem "$Cs\Enum\SCSI\*\*" -ErrorAction SilentlyContinue |
        Where-Object { ([string]$_.PSChildName).StartsWith($pre, [StringComparison]::OrdinalIgnoreCase) } | ForEach-Object {
          $u = @((Get-ItemProperty $_.PSPath -ErrorAction SilentlyContinue).UpperFilters | Where-Object { $_ })
          [pscustomobject]@{ Path = $_.PSPath; Upper = $u; Filtered = ($u -contains 'ps5m2flt') } })
    }
    $l = @($ip.LowerFilters | Where-Object { $_ })
    [pscustomobject]@{ Path = $inst.PSPath; Lower = $l; Armed = ($l -contains 'ps5nvmsi'); Disks = $disks }
  }
}
# ClassFilter: first = ps5m2flt first in the class list, remove = out of it, leave = unchanged
function Get-M2FilterPlan([string]$SystemBus, [object[]]$Controllers, [bool]$NvmsiStaged, [bool]$M2fltStaged, [bool]$Refused) {
  $plan = [pscustomobject]@{ ClassFilter = 'first'; FilterDisks = @(); Disarm = @(); Reason = '' }
  if (-not $SystemBus -or $SystemBus -eq 'NVMe') {
    if ($Refused) { $plan.ClassFilter = 'leave' }
    $plan.Reason = "system disk bus '$SystemBus'"; return $plan
  }
  $ctl = @($Controllers | Where-Object { $_ })
  $plan.FilterDisks = @($ctl | ForEach-Object { $_.Disks } | Where-Object { $_ -and -not $_.Filtered })
  $blind = @($ctl | ForEach-Object { $_ } | Where-Object { $_.Armed -and -not @($_.Disks | Where-Object { $_ }).Count })
  if ($Refused) {
    $plan.ClassFilter = 'remove'; $plan.Disarm = $blind; $plan.Reason = 'driver refused, Windows runs from USB'
  } elseif ($blind.Count) {
    $plan.Reason = 'an NVMe with ps5nvmsi has not shown its disk yet'
  } elseif ($NvmsiStaged -and (-not $M2fltStaged -or -not $ctl.Count)) {
    $plan.Reason = if (-not $M2fltStaged) { 'ps5nvmsi.inf would start a new M.2, ps5m2flt.inf is not in the driver store' } else { 'ps5nvmsi.inf is staged and M.2 slot is empty (keep class filter for a newly fitted M.2)' }
  } else {
    $plan.ClassFilter = 'remove'; $plan.Reason = 'Windows runs from USB, every M.2 disk carries its own filter'
  }
  $plan
}
function Update-M2Filter([string]$Cs, [string]$SystemBus, [bool]$Refused, [bool]$NvmsiStaged, [bool]$M2fltStaged, [string]$At) {
  $dc = "$Cs\Control\Class\{4d36e967-e325-11ce-bfc1-08002be10318}"
  $plan = Get-M2FilterPlan $SystemBus @(Get-M2Controllers $Cs) $NvmsiStaged $M2fltStaged $Refused
  foreach ($d in $plan.FilterDisks) {
    Set-ItemProperty $d.Path -Name UpperFilters -Value ([string[]](@('ps5m2flt') + $d.Upper)) -Type MultiString
    if (@((Get-ItemProperty $d.Path -ErrorAction SilentlyContinue).UpperFilters) -notcontains 'ps5m2flt') {
      W "$At boot guard: ps5m2flt could not be set on $($d.Path) - disk class filter unchanged"; return 'failed' }
    W "$At boot guard: ps5m2flt device filter on $($d.Path)"
  }
  foreach ($c in $plan.Disarm) {
    $rest = @($c.Lower | Where-Object { $_ -ine 'ps5nvmsi' })
    if ($rest.Count) { Set-ItemProperty $c.Path -Name LowerFilters -Value ([string[]]$rest) -Type MultiString } else { Remove-ItemProperty $c.Path -Name LowerFilters }
    if (@((Get-ItemProperty $c.Path -ErrorAction SilentlyContinue).LowerFilters) -contains 'ps5nvmsi') {
      W "$At boot guard: ps5nvmsi could not be taken off $($c.Path) - disk class filter unchanged"; return 'failed' }
    W "$At boot guard: ps5nvmsi off $($c.Path) until the drivers are accepted again (the M.2 stays off)"
  }
  $uf = @((Get-ItemProperty $dc -Name UpperFilters -ErrorAction SilentlyContinue).UpperFilters | Where-Object { $_ })
  $rest = @($uf | Where-Object { $_ -ine 'ps5m2flt' })
  if ($plan.ClassFilter -eq 'first' -and ($uf.Count -eq 0 -or $uf[0] -ine 'ps5m2flt')) {
    Set-ItemProperty $dc -Name UpperFilters -Value ([string[]](@('ps5m2flt') + $rest)) -Type MultiString
    W "$At boot guard: ps5m2flt first disk upper filter (was: $($uf -join ','); $($plan.Reason))"
  } elseif ($plan.ClassFilter -eq 'remove' -and $uf -contains 'ps5m2flt' -and $rest -contains 'partmgr') {
    Set-ItemProperty $dc -Name UpperFilters -Value ([string[]]$rest) -Type MultiString
    W "$At boot guard: ps5m2flt off the disk class filters ($($plan.Reason))"
  }
  $plan.ClassFilter
}

# one run at a time (the task also says IgnoreNew)
$mutex = New-Object Threading.Mutex($false, 'Global\PSWloaderWatch')
if (-not $mutex.WaitOne(0)) { exit 0 }
try {
  # rotation
  if ((Test-Path $Log) -and (Get-Item $Log).Length -gt 5MB) {
    Move-Item $Log (Join-Path $Dir ('watch-{0:yyyy-MM-dd_HH-mm-ss}.log' -f (Get-Date))) -Force
    Get-ChildItem $Dir -Filter 'watch-*.log' | Sort-Object Name -Descending | Select-Object -Skip 5 | Remove-Item -Force
  }

  # every other automatic PSWloader log (thermal manager/supervisor, power button, boot task, update check, ...): at 5 MB the
  # file becomes <name>.old<ext> (replacing the previous one), so each log needs at most 10 MB. The writers open the file
  # for every line, so the rename happens between two writes; a file in use is simply tried again next minute.
  foreach ($d in 'C:\ps5-work', 'C:\PSWSetup\Update', 'C:\ProgramData\PSWloader\logs') {
    Get-ChildItem -Path "$d\*" -Include *.log, *.jsonl, *.txt -File -ErrorAction SilentlyContinue |
      Where-Object { $_.Length -gt 5MB -and $_.BaseName -notlike '*.old' } | ForEach-Object {
        $old = Join-Path $_.DirectoryName ($_.BaseName + '.old' + $_.Extension)
        Remove-Item -LiteralPath $old -Force -ErrorAction SilentlyContinue
        Move-Item -LiteralPath $_.FullName $old -ErrorAction SilentlyContinue
      }
  }

  # v1.1 boot guard (INACCESSIBLE_BOOT_DEVICE 0x7B): Windows switches boot-start drivers a start did not need to "on demand"
  # (Services\<name>\StartOverride, F10). A disk that later boots another way - internal M.2 <-> USB, a clone, a restart through
  # a different path - then finds its storage chain unloaded and stops with 0x7B (P2 C0000034). Every minute and at startup:
  #  1. the whole boot storage chain starts at boot: NVMe + PS5 filters, disk/partition/volume, USB xHCI/hub/storage
  #  2. BootDriverFlags carries USB and USB3 disk boot (0x14), so a Windows installed internally also boots from USB
  #  3. every NVMe instance (PCI class 01/08/02, any vendor - only the M.2 slot carries one) Windows has seen gets ps5nvmsi as lower filter and the MSI limit 1 (also on a USB Windows,
  #     so it boots once the disk sits in the internal slot); only complete instance keys (with Service) are touched, never created
  #  4. ps5m2flt stays the first upper filter of the disk class (nested GPT of the internal M.2); on a USB Windows it moves to the M.2 disk itself
  $cs = 'HKLM:\SYSTEM\CurrentControlSet'
  # v1.7 (#113): a PS5 driver that Code Integrity refuses (event 3077/3033, e.g. after a Windows update brings a new driver policy)
  # is left out of steps 1, 3 and 4 - a refused boot-start disk filter turns into INACCESSIBLE_BOOT_DEVICE (0x7B) at every start.
  # Counted only when the newest refusal (last 14 days) is newer than the driver file, so an updated driver is guarded again.
  # All PS5 drivers carry the same signer: one refused (often a demand-start one like ps5cmos, as a disabled filter never loads and
  # never logs) means the boot filters would be refused too, so any refusal keeps ps5nvmsi/ps5m2flt out.
  # v1.7.1 (#113): only treat Code Integrity events as real refusals when the driver is NOT running (Winload logs benign
  # event 3077 against {60fd87f8-4593-44a0-91b0-2e0da022f248} on healthy 26H2 CKS systems followed by 3084 Exemption=1).
  # Also keep boot filters out if Secure Boot is ON while CustomKernelSignerLockedEnabled != 1.
  $ciBlocked = @{}
  $drvRunning = @{}
  try {
    Get-CimInstance Win32_SystemDriver -Filter "Name LIKE 'ps5%' OR Name='bc250kmd'" -ErrorAction SilentlyContinue |
      ForEach-Object { $drvRunning[$_.Name.ToLower()] = ($_.State -eq 'Running') }
  } catch { }
  $sbOnW = $false; try { $sbOnW = [bool](Confirm-SecureBootUEFI -ErrorAction Stop) } catch {
    try { $sbOnW = ((Get-ItemProperty "$cs\Control\SecureBoot\State" -Name UEFISecureBootEnabled -ErrorAction Stop).UEFISecureBootEnabled -eq 1) } catch { }
  }
  $cksLockW = (Get-ItemProperty "$cs\Control\CI\Protected" -Name CustomKernelSignerLockedEnabled -ErrorAction SilentlyContinue).CustomKernelSignerLockedEnabled
  $boot = (Get-CimInstance Win32_OperatingSystem -ErrorAction Stop).LastBootUpTime
  $ciStart = $boot.AddMinutes(-2)
  try {
    Get-WinEvent -FilterHashtable @{ LogName = 'Microsoft-Windows-CodeIntegrity/Operational'; Id = 3077, 3033; StartTime = $ciStart } -ErrorAction Stop |
      ForEach-Object {
        if ($_.Message -match '(?i)\\drivers\\(ps5[a-z0-9]+)\.sys') {
          $n = $Matches[1].ToLower(); $f = Get-Item "$env:SystemRoot\System32\drivers\$n.sys" -ErrorAction SilentlyContinue
          if ($_.Id -eq 3077 -and $_.Message -match '60fd87f8-4593-44a0-91b0-2e0da022f248' -and $drvRunning[$n]) { return }
          if ($drvRunning[$n]) { return }
          if ((-not $f -or $_.TimeCreated -gt $f.LastWriteTime) -and (-not $ciBlocked.ContainsKey($n) -or $ciBlocked[$n] -lt $_.TimeCreated)) { $ciBlocked[$n] = $_.TimeCreated }
        }
      }
  } catch { }
  if ($sbOnW -and $cksLockW -ne 1 -and (-not $drvRunning['ps5nvmsi'] -or -not $drvRunning['ps5m2flt'])) {
    $ciBlocked['cks_lock'] = Get-Date
  }
  $ciRefused = $ciBlocked.Count -gt 0
  foreach ($svc in 'stornvme', 'ps5nvmsi', 'ps5m2flt', 'disk', 'partmgr', 'volmgr', 'pci', 'USBXHCI', 'UCX01000', 'usbhub3', 'USBSTOR', 'UASPStor') {
    $k = "$cs\Services\$svc"
    if (-not (Test-Path $k) -or ($ciRefused -and $svc -like 'ps5*')) { continue }
    if (Test-Path "$k\StartOverride") { Remove-Item "$k\StartOverride" -Recurse -Force; W "$(T (Get-Date)) boot guard: removed StartOverride of $svc" }
    $sv = (Get-ItemProperty $k -Name Start -ErrorAction SilentlyContinue).Start
    if ($null -ne $sv -and $sv -ne 0) { Set-ItemProperty $k -Name Start -Value 0 -Type DWord; W "$(T (Get-Date)) boot guard: $svc Start $sv -> 0" }
  }
  # 5. v1.8 (PSWloader v1.4-PRE1.2): Native UASP gated on verified 1-MSI xHCI + auto-BOT fallback.
  #    On PS5 Fat/Pro xHCI controllers (1022:13ED/13EE/13DD/13DE), UASPStor + USB3 streams crash with Event 129 / 0x144 ONLY
  #    when secondary MSI-X interrupters or selective suspend / StorPort D3 are active. Once ALL multi-MSI xHCI controllers
  #    are verified pinned to 1 MSI on CPU 0 with Selective Suspend off and no UASP 129/0x144 faults, native uaspstor.sys
  #    delivers ~3x random QD32 IOPS safely. If 1-MSI is absent or Event 129 / 0x144 occurs, auto-fallback sets pswbot.sys.
  $xhci1MsiOk = $true
  try {
    foreach ($xd in @(Get-PnpDevice -PresentOnly -ErrorAction SilentlyContinue | Where-Object { $_.InstanceId -like 'PCI\*' -and (@($_.CompatibleID) -contains 'PCI\CC_0C0330' -or $_.InstanceId -match 'VEN_1022&DEV_13[DE][DE]') })) {
      $xk = "$cs\Enum\$($xd.InstanceId)"
      if ((Get-ItemProperty $xk -Name Service -ErrorAction SilentlyContinue).Service -ne 'USBXHCI' -and $xd.InstanceId -notmatch 'VEN_1022&DEV_13[DE][DE]') { continue }
      $xmax = 0; try { $xmax = [int](Get-PnpDeviceProperty -InstanceId $xd.InstanceId -KeyName 'DEVPKEY_PciDevice_InterruptMessageMaximum' -ErrorAction Stop).Data } catch { }
      if ($xmax -le 1 -and $xd.InstanceId -notmatch 'VEN_1022&DEV_13[DE][DE]') { continue }
      $xmk = "$xk\Device Parameters\Interrupt Management\MessageSignaledInterruptProperties"
      $xap = "$xk\Device Parameters\Interrupt Management\Affinity Policy"
      $xMsi = (Get-ItemProperty $xmk -Name MSISupported -ErrorAction SilentlyContinue).MSISupported
      $xLimit = (Get-ItemProperty $xmk -Name MessageNumberLimit -ErrorAction SilentlyContinue).MessageNumberLimit
      $xPol = (Get-ItemProperty $xap -Name DevicePolicy -ErrorAction SilentlyContinue).DevicePolicy
      $xAff = @(@((Get-ItemProperty $xap -Name AssignmentSetOverride -ErrorAction SilentlyContinue).AssignmentSetOverride) | ForEach-Object { $_ })
      if ($xMsi -ne 1 -or $xLimit -ne 1 -or $xPol -ne 4 -or $xAff.Count -lt 1 -or $xAff[0] -ne 1) {
        $xhci1MsiOk = $false
        if (-not (Test-Path $xmk)) { New-Item $xmk -Force | Out-Null }
        if (-not (Test-Path $xap)) { New-Item $xap -Force | Out-Null }
        Set-ItemProperty $xmk -Name MSISupported -Value 1 -Type DWord
        Set-ItemProperty $xmk -Name MessageNumberLimit -Value 1 -Type DWord
        Set-ItemProperty $xap -Name DevicePolicy -Value 4 -Type DWord
        Set-ItemProperty $xap -Name AssignmentSetOverride -Value ([byte[]](1, 0, 0, 0, 0, 0, 0, 0)) -Type Binary
        W "$(T (Get-Date)) boot guard: xHCI $($xd.InstanceId) pinned 1-MSI on CPU 0 (active next start)"
      }
    }
  } catch { $xhci1MsiOk = $false }
  $usbKey = "$cs\Services\USB"
  if (-not (Test-Path $usbKey)) { New-Item $usbKey -Force | Out-Null }
  $noSusp = (Get-ItemProperty $usbKey -Name DisableSelectiveSuspend -ErrorAction SilentlyContinue).DisableSelectiveSuspend
  if ($noSusp -ne 1) {
    Set-ItemProperty $usbKey -Name DisableSelectiveSuspend -Value 1 -Type DWord
    $noSusp = 1
    W "$(T (Get-Date)) boot guard: Services\USB DisableSelectiveSuspend -> 1"
  }
  $uaspStorP = "$cs\Services\UASPStor\Parameters"
  if (Test-Path "$cs\Services\UASPStor") {
    if (-not (Test-Path $uaspStorP)) { New-Item $uaspStorP -Force | Out-Null }
    if ((Get-ItemProperty $uaspStorP -Name EnableIdlePowerManagement -ErrorAction SilentlyContinue).EnableIdlePowerManagement -ne 0) {
      Set-ItemProperty $uaspStorP -Name EnableIdlePowerManagement -Value 0 -Type DWord
    }
  }
  $drv = "$env:SystemRoot\System32\drivers"
  $pswKey = 'HKLM:\SOFTWARE\PSWloader'
  if (-not (Test-Path $pswKey)) { New-Item $pswKey -Force | Out-Null }
  if ((Test-Path "$cs\Services\UASPStor") -and (Test-Path "$drv\USBSTOR.SYS")) {
    if (-not (Test-Path "$drv\pswbot.sys")) { Copy-Item "$drv\USBSTOR.SYS" "$drv\pswbot.sys" -Force; W "$(T (Get-Date)) boot guard: pswbot.sys = copy of USBSTOR.SYS" }
    $uip = [string](Get-ItemProperty "$cs\Services\UASPStor" -Name ImagePath -ErrorAction SilentlyContinue).ImagePath
    $nativeUasp = (Get-ItemProperty $pswKey -Name UsbNativeUasp -ErrorAction SilentlyContinue).UsbNativeUasp
    $forceBot = (Get-ItemProperty $pswKey -Name UsbForceBot -ErrorAction SilentlyContinue).UsbForceBot
    $uaspFallback = (Get-ItemProperty $pswKey -Name UsbUaspFallback -ErrorAction SilentlyContinue).UsbUaspFallback
    if ($uip -match '(?i)\\uaspstor\.sys$' -and $uaspFallback -ne 1) {
      try {
        $uasp129 = @(Get-WinEvent -FilterHashtable @{ LogName = 'System'; ProviderName = 'UASPStor'; Id = 129; StartTime = $boot } -MaxEvents 4 -ErrorAction SilentlyContinue).Count
        $usb144 = @(Get-WinEvent -FilterHashtable @{ LogName = 'System'; ProviderName = 'Microsoft-Windows-WER-SystemErrorReporting'; Id = 1001; StartTime = $boot.AddHours(-12) } -MaxEvents 8 -ErrorAction SilentlyContinue |
          Where-Object { $_.Message -match '0x00000144' }).Count
        if ($uasp129 -ge 2 -or $usb144 -ge 1) {
          Set-ItemProperty $pswKey -Name UsbUaspFallback -Value 1 -Type DWord
          Set-ItemProperty $pswKey -Name UsbNativeUasp -Value 0 -Type DWord
          $nativeUasp = 0
          $uaspFallback = 1
          W "$(T (Get-Date)) boot guard: UASP health fallback triggered (Event129=$uasp129, BSOD144=$usb144) -> switching back to safe pswbot.sys"
        }
      } catch { }
    }
    # v1.4-PRE1.4: safe BOT (pswbot.sys) is default; Native UASP only when explicitly opted in via UsbNativeUasp=1
    $useNativeUasp = ($nativeUasp -eq 1) -and $xhci1MsiOk -and ($noSusp -eq 1) -and (Test-Path "$drv\uaspstor.sys") -and ($forceBot -ne 1) -and ($uaspFallback -ne 1)
    if ($useNativeUasp -and $uip -notmatch '(?i)\\uaspstor\.sys$') {
      Set-ItemProperty "$cs\Services\UASPStor" -Name ImagePath -Value '\SystemRoot\System32\drivers\uaspstor.sys' -Type ExpandString
      W "$(T (Get-Date)) boot guard: experimental Native UASP opted in (UsbNativeUasp=1, 1-MSI verified) -> uaspstor.sys from next start (was $uip)"
    } elseif (-not $useNativeUasp -and (Test-Path "$drv\pswbot.sys") -and $uip -notmatch '(?i)\\pswbot\.sys$') {
      Set-ItemProperty "$cs\Services\UASPStor" -Name ImagePath -Value '\SystemRoot\System32\drivers\pswbot.sys' -Type ExpandString
      W "$(T (Get-Date)) boot guard: enforcing safe Bulk-Only Transport (pswbot.sys) from next start (was $uip)"
    }
  }
  $bdf = [int](Get-ItemProperty "$cs\Control" -Name BootDriverFlags -ErrorAction SilentlyContinue).BootDriverFlags
  if (($bdf -band 0x14) -ne 0x14) { Set-ItemProperty "$cs\Control" -Name BootDriverFlags -Value ($bdf -bor 0x14) -Type DWord; W "$(T (Get-Date)) boot guard: BootDriverFlags $bdf -> $($bdf -bor 0x14)" }
  $st = $null
  if (Test-Path $StateFile) { $st = Get-Content $StateFile -Raw | ConvertFrom-Json }
  $bootKey = T $boot
  $now = Get-Date
  $rec = @{ System = 0; Application = 0 }
  $devs = @()
  if ($st) {
    if ($st.rec.System) { $rec.System = [long]$st.rec.System }
    if ($st.rec.Application) { $rec.Application = [long]$st.rec.Application }
    if ($st.devs) { $devs = @($st.devs) }
  }
  $newBoot = -not $st -or $st.boot -ne $bootKey
  $fwlogs = @{}; if ($st -and $st.fwlogs) { foreach ($pr in $st.fwlogs.PSObject.Properties) { $fwlogs[$pr.Name] = $pr.Value } }

  if (Test-Path "$cs\Services\ps5nvmsi") {
    $sc = "$cs\Control\Class\{4d36e97b-e325-11ce-bfc1-08002be10318}"
    $clf = @((Get-ItemProperty $sc -Name LowerFilters -ErrorAction SilentlyContinue).LowerFilters | Where-Object { $_ })
    if ($newBoot -or ($clf -contains 'ps5nvmsi')) {
      $nvmeN = 0
      foreach ($inst in Get-ChildItem "$cs\Enum\PCI\*\*" -ErrorAction SilentlyContinue) {   # any vendor (e.g. Samsung 144D:A80C)
        $ip = Get-ItemProperty $inst.PSPath -ErrorAction SilentlyContinue
        if (-not $ip) { continue }
        $idStr = ((@($ip.CompatibleIDs) + @($ip.HardwareID)) -join ' ')
        $isNvme = ($ip.Service -and ($idStr -match '(?i)CC_010802'))
        $isProxyWifi = (([string]$ip.Service -notin @('ps5gbe', 'ps5wifi')) -and
                        (($idStr -match '(?i)PCI\\VEN_14C3&DEV_(7961|7921|7922|7925|0608|0616)') -or
                         (([string]$ip.LocationInformation -match '\(64,\d+,\d+\)\s*$') -and ($idStr -match '(?i)CC_02'))))
        if (-not $isNvme -and -not $isProxyWifi) { continue }
        if ($isNvme) { $nvmeN++ }
        $lf = @(@($ip.LowerFilters) | ForEach-Object { $_ } | ForEach-Object { "$_" -split '\s+' } | Where-Object { $_ })
        $wantLf = @(@($lf | Where-Object { $_ -ine 'ps5nvmsi' } | Select-Object -Unique) + 'ps5nvmsi')
        $needLf = if ($isNvme) { @($ip.LowerFilters) -notcontains 'ps5nvmsi' } else { ($lf -join '|') -ne ($wantLf -join '|') }
        if ($needLf -and -not $ciRefused) {
          $newLf = if ($isNvme) { [string[]](@('ps5nvmsi') + @($lf | Where-Object { $_ -ine 'ps5nvmsi' })) } else { [string[]]$wantLf }
          Set-ItemProperty $inst.PSPath -Name LowerFilters -Value $newLf -Type MultiString
          W "$(T (Get-Date)) boot guard: ps5nvmsi lower filter on $($inst.PSChildName)$(if ($isProxyWifi) { ' (proxy Wi-Fi)' })" }
        $mk = "$($inst.PSPath)\Device Parameters\Interrupt Management\MessageSignaledInterruptProperties"
        if ($isProxyWifi -and (Get-ItemProperty $mk -Name MSISupported -ErrorAction SilentlyContinue).MSISupported -ne 1) {
          New-Item $mk -Force | Out-Null; Set-ItemProperty $mk -Name MSISupported -Value 1 -Type DWord; W "$(T (Get-Date)) boot guard: MSISupported 1 on $($inst.PSChildName)" }
        if ((Get-ItemProperty $mk -Name MessageNumberLimit -ErrorAction SilentlyContinue).MessageNumberLimit -ne 1) {
          New-Item $mk -Force | Out-Null; Set-ItemProperty $mk -Name MessageNumberLimit -Value 1 -Type DWord; W "$(T (Get-Date)) boot guard: MSI limit 1 on $($inst.PSChildName)" }
      }
      # v1.2 (USB-NVMe Windows 0x7B): ps5nvmsi must not stay a SCSIAdapter CLASS filter (set by the WinPE hive patch for the first
      # boot of a fresh install). It also sits under UASPStor of a USB boot disk - if it does not load, that disk fails (0x7B, P2 C0000034).
      # Off once every NVMe instance carries the device filter (step 3 above), or when Windows does not run from an NVMe-bus disk.
      if ($clf -contains 'ps5nvmsi') {
        $bootBus = try { [string](Get-Partition -DriveLetter $env:SystemDrive[0] -ErrorAction Stop | Get-Disk -ErrorAction Stop).BusType } catch { '' }
        if ($nvmeN -gt 0 -or ($bootBus -and $bootBus -ne 'NVMe')) {
          $rest = @($clf | Where-Object { $_ -ine 'ps5nvmsi' })
          if ($rest.Count) { Set-ItemProperty $sc -Name LowerFilters -Value ([string[]]$rest) -Type MultiString } else { Remove-ItemProperty $sc -Name LowerFilters -ErrorAction SilentlyContinue }
          W "$(T (Get-Date)) boot guard: ps5nvmsi removed from the SCSIAdapter class filters (NVMe instances $nvmeN, system disk bus $bootBus)" }
      }
    }
  }
  $usbCls = "$cs\Control\Class\{36fc9e60-c465-11cf-8056-444553540000}"
  $uclf = @((Get-ItemProperty $usbCls -Name LowerFilters -ErrorAction SilentlyContinue).LowerFilters | Where-Object { $_ })
  if (($uclf -contains 'ps5nvmsi') -and ($xhci1MsiOk -or $ciRefused)) {
    $restUsb = @($uclf | Where-Object { $_ -ine 'ps5nvmsi' })
    if ($restUsb.Count) { Set-ItemProperty $usbCls -Name LowerFilters -Value ([string[]]$restUsb) -Type MultiString } else { Remove-ItemProperty $usbCls -Name LowerFilters -ErrorAction SilentlyContinue }
    W "$(T (Get-Date)) boot guard: ps5nvmsi removed from USB class LowerFilters (xhci1MsiOk=$xhci1MsiOk, ciRefused=$ciRefused)"
  }
  $m2Mode = [string]$(if ($st) { $st.m2filter })
  if (Test-Path "$cs\Services\ps5m2flt") {
    $uf = @((Get-ItemProperty "$cs\Control\Class\{4d36e967-e325-11ce-bfc1-08002be10318}" -Name UpperFilters -ErrorAction SilentlyContinue).UpperFilters | Where-Object { $_ })
    $settled = -not $newBoot -and -not $ciRefused -and
      (($m2Mode -eq 'first' -and $uf.Count -and $uf[0] -ieq 'ps5m2flt') -or ($m2Mode -eq 'remove' -and $uf -notcontains 'ps5m2flt'))
    if (-not $settled) {
      $sysBus = try { [string](Get-Partition -DriveLetter $env:SystemDrive[0] -ErrorAction Stop | Get-Disk -ErrorAction Stop).BusType } catch { '' }
      $repo = "$env:SystemRoot\System32\DriverStore\FileRepository"
      $m2Mode = Update-M2Filter $cs $sysBus $ciRefused (Test-Path "$repo\ps5nvmsi.inf_amd64_*") (Test-Path "$repo\ps5m2flt.inf_amd64_*") (T (Get-Date))
    }
  }

  if ($newBoot) {
    $os = Get-CimInstance Win32_OperatingSystem
    $ver = ''; if (Test-Path 'C:\ProgramData\PSWloader\version.json') { $ver = (Get-Content 'C:\ProgramData\PSWloader\version.json' -Raw | ConvertFrom-Json).version }
    W ''
    W "==== $(T $now) start: Windows booted $bootKey, build $($os.BuildNumber), PSWloader $ver"
    if ($st) { W "     previous session: booted $($st.boot), last seen running $($st.seen)" }
    else { W '     first run of PSWWatch on this installation' }
    foreach ($n in $ciBlocked.Keys) {
      if ($n -eq 'cks_lock') { W "     Secure Boot ON with CustomKernelSignerLockedEnabled=$cksLockW - the boot guard leaves ps5nvmsi/ps5m2flt out of the boot chain" }
      else { W "     code integrity refused $n.sys (newest $(T $ciBlocked[$n])) - the boot guard leaves ps5nvmsi/ps5m2flt out of the boot chain" }
    }
    $devs = @()   # list every device problem again after a start

    # firmware logs of this start (EFI system partition), kept before the next start overwrites them
    $u = Join-Path $Dir 'uefi'; New-Item -ItemType Directory -Force -Path $u | Out-Null
    # PSWloader v1.4: access ESP silently via Volume-GUID (\\?\Volume{...}) first so Windows Explorer never shows a Local Disk (S:) popup every 10 minutes
    $espRoot = $null; $letter = $null; $espTemp = $false
    foreach ($sp in @(Get-Partition -ErrorAction SilentlyContinue | Where-Object { [string]$_.GptType -eq '{c12a7328-f81f-11d2-ba4b-00a0c93ec93b}' -or $_.IsSystem })) {
      $vg = ($sp.AccessPaths | Where-Object { $_ -like '\\?\Volume{*' } | Select-Object -First 1)
      if ($vg -and (Test-Path -LiteralPath ($vg.TrimEnd('\') + '\'))) { $espRoot = $vg.TrimEnd('\'); break }
      if (-not $espRoot -and $sp.DriveLetter -and $sp.DriveLetter -ne [char]0 -and (Test-Path -LiteralPath "$($sp.DriveLetter):\")) { $espRoot = "$($sp.DriveLetter):" }
    }
    if (-not $espRoot) {
      foreach ($c in [char[]]'SRQPONMLKJIHGT') { if (-not (Test-Path "${c}:\")) { $letter = $c; $espTemp = $true; break } }
      if ($letter) {
        mountvol "${letter}:" /s 2>$null | Out-Null
        if (Test-Path "${letter}:\") { $espRoot = "${letter}:" } else { $espTemp = $false }
      }
    }
    if ($espRoot) {
      try {
        # the firmware writes its logs only into prepared slot files (16-byte marker + 64 KiB ring, it never creates files
        # before Windows): create missing ones, so every later start and restart leaves its log here
        foreach ($n in 'PS5UEFI.LOG', 'PS5WARM.LOG', 'PS5RESCU.LOG') {
          $p = "$espRoot\$n"
          if (-not (Test-Path -LiteralPath $p)) {
            $b = New-Object byte[] 65568; [Text.Encoding]::ASCII.GetBytes('PS5LOGFILE1').CopyTo($b, 0)
            try { [IO.File]::WriteAllBytes($p, $b); W "     created the firmware log slot $n on the EFI partition" } catch { W "     could not create $n : $($_.Exception.Message)" }
          }
        }
        # the firmware has no reliable clock, so the file dates are useless: a log is copied when its content changed
        $tag = '{0:yyyy-MM-dd_HH-mm-ss}' -f $boot; $got = @(); $hashes = @{}
        if ($st -and $st.fwlogs) { foreach ($pr in $st.fwlogs.PSObject.Properties) { $hashes[$pr.Name] = $pr.Value } }
        foreach ($n in 'PS5UEFI.LOG', 'PS5WARM.LOG', 'PS5RESCU.LOG', 'PS5DIAG.LOG') {
          $p = "$espRoot\$n"
          if (-not (Test-Path -LiteralPath $p)) { continue }
          $h = (Get-FileHash -LiteralPath $p -Algorithm SHA256).Hash
          if ($hashes[$n] -ne $h) { Copy-Item -LiteralPath $p -Destination (Join-Path $u "$tag-$n") -Force; $got += $n; $hashes[$n] = $h }
        }
        $fwlogs = $hashes
        # #130: clean stale CKS deferred marker / pending policy on ESP once CKS is actively enforced
        if ($sbOnW -and $cksLockW -eq 1) {
          try {
            $ciChk = CiTool.exe --list-policies -json 2>$null | ConvertFrom-Json
            $cpChk = $ciChk.Policies | Where-Object { $_.PolicyID -eq 'c8424424-16cb-4e5f-a0d9-4b7ddf387bfe' -and $_.IsEnforced } | Select-Object -First 1
            if ($cpChk) {
              $defP = "$espRoot\PSWloader\cks-deferred.txt"
              $pendP = "$espRoot\PSWloader\cks-pending\{C8424424-16CB-4E5F-A0D9-4B7DDF387BFE}.cip"
              if (Test-Path -LiteralPath $defP) { Remove-Item -LiteralPath $defP -Force -ErrorAction SilentlyContinue; W "     removed stale cks-deferred.txt on ESP (CKS active)" }
              if (Test-Path -LiteralPath $pendP) { Remove-Item -LiteralPath $pendP -Force -ErrorAction SilentlyContinue; W "     removed stale cks-pending policy on ESP (CKS active)" }
            }
          } catch { }
        }
        # #140: remove stale Stage-2 flags on ESP once Windows Setup & OOBE are complete (prevents 1-CPU clamp loop)
        try {
          $stpW = Get-ItemProperty 'HKLM:\SYSTEM\Setup' -ErrorAction SilentlyContinue
          if ($stpW -and [int]$stpW.SystemSetupInProgress -eq 0 -and [int]$stpW.OOBEInProgress -eq 0) {
            foreach ($sfW in @('installing.flag', 'stage2-done.flag', 'stage2-cks-try.flag', 'stage2-1cpu-tries.txt')) {
              $sfpW = "$espRoot\PSWloader\$sfW"
              if (Test-Path -LiteralPath $sfpW) {
                Remove-Item -LiteralPath $sfpW -Force -ErrorAction SilentlyContinue
                W "     removed stale \PSWloader\$sfW on ESP (Setup complete)"
              }
            }
          }
        } catch { }
        W "     firmware logs of this start: $(if ($got) { $got -join ', ' } else { 'unchanged since the last start' })"
      } finally {
        if ($espTemp -and $letter) { mountvol "${letter}:" /d 2>$null | Out-Null }
      }
    }
    Get-ChildItem $u -File | Sort-Object Name -Descending | Select-Object -Skip 30 | Remove-Item -Force
  }

  # events: warnings/errors/critical, plus start/stop/restart events of any level
  $noise = 'Microsoft-Windows-DistributedCOM', 'Microsoft-Windows-Security-SPP', 'Microsoft-Windows-Perflib', 'Microsoft-Windows-WMI',
           'Microsoft-Windows-User Device Registration', 'Microsoft-Windows-Search', 'edgeupdate', 'gupdate', 'VSS'
  $sel = @{
    System      = '(Level=1 or Level=2 or Level=3 or (EventID=12 and Provider[@Name=''Microsoft-Windows-Kernel-General'']) or (EventID=13 and Provider[@Name=''Microsoft-Windows-Kernel-General'']) or EventID=1074 or EventID=6008 or EventID=1001)'
    Application = '(Level=1 or Level=2 or Level=3 or (EventID=1001 and Provider[@Name=''Windows Error Reporting'']))'
  }
  foreach ($ln in 'System', 'Application') {
    $newest = (Get-WinEvent -LogName $ln -MaxEvents 1).RecordId
    if ($null -eq $newest) { continue }
    if ($newest -lt $rec[$ln]) { W "$(T $now) note  $ln log was cleared"; $rec[$ln] = 0 }
    $first = $rec[$ln] -eq 0
    $xp = "*[System[EventRecordID>$($rec[$ln]) and $($sel[$ln])" + $(if ($first) { ' and TimeCreated[timediff(@SystemTime) <= 86400000]' } else { '' }) + ']]'
    $ev = @(Get-WinEvent -LogName $ln -FilterXPath $xp -MaxEvents 2000 | Sort-Object RecordId)
    $last = ''; $rep = 0
    foreach ($e in $ev) {
      if ($noise -contains $e.ProviderName) { continue }
      $lv = switch ($e.Level) { 1 { 'CRIT ' } 2 { 'ERROR' } 3 { 'WARN ' } default { 'INFO ' } }
      $msg = $e.Message
      if (-not $msg) { $msg = ($e.Properties | ForEach-Object { $_.Value }) -join ' | ' }
      $msg = ($msg -replace '\s+', ' ').Trim()
      # error reports: only kernel-side ones (LiveKernelEvent = GPU/driver reset, BlueScreen, WHEA); app crashes come as 'Application Error'
      if ($e.Id -eq 1001 -and $e.ProviderName -eq 'Windows Error Reporting' -and $msg -notmatch 'LiveKernelEvent|BlueScreen|WHEA') { continue }
      if ($msg.Length -gt 400) { $msg = $msg.Substring(0, 400) + ' ...' }
      $key = "$lv $ln $($e.ProviderName) $($e.Id): $msg"
      if ($key -eq $last) { $rep++; continue }
      if ($rep) { W "                    (same line $rep more times)"; $rep = 0 }
      W "$(T $e.TimeCreated) $key"; $last = $key
    }
    if ($rep) { W "                    (same line $rep more times)" }
    $rec[$ln] = $newest
  }

  # device problems: log what appeared and what went away
  $cur = @(Get-CimInstance Win32_PnPEntity -Filter 'ConfigManagerErrorCode<>0' | ForEach-Object { "Code $($_.ConfigManagerErrorCode) | $($_.Name) | $($_.PNPDeviceID)" } | Sort-Object)
  foreach ($d in $cur) { if ($devs -notcontains $d) { W "$(T $now) DEV   problem: $d" } }
  foreach ($d in $devs) { if ($cur -notcontains $d) { W "$(T $now) DEV   cleared: $d" } }

  # v1.4 (PSWloader v1.3.2): the display state of this start - ps5pwr's hotplug log ring lives only in memory and the GPU
  # driver's display trail only in its state key; a black screen usually ends with a power cycle, so the last minute is kept here
  $dd = Join-Path $Dir 'display'; New-Item -ItemType Directory -Force -Path $dd | Out-Null
  $df = Join-Path $dd ('display-{0}.txt' -f ($bootKey -replace '[^0-9]', ''))
  $snap = @("==== $(T $now) display state (start $bootKey)")
  $cli = 'C:\ProgramData\PSWloader\tools\ps5pwr\ps5pwr.ps1'
  if (Test-Path $cli) { try { $snap += (& $cli -Hotplug -Log (Join-Path $dd 'ps5pwr-last.txt') *>&1 | Out-String -Width 300) } catch { } }
  try {
    $sv2 = 'HKLM:\SYSTEM\CurrentControlSet\Services\bc250kmd\SharedState\StateV2'; $ga = (Get-ItemProperty $sv2 -ErrorAction Stop).Active
    $trail = @((Get-ItemProperty "$sv2\Generations\$ga\Data\Ps5Modes" -ErrorAction Stop).DisplayTrail)
    if ($trail.Count) { $snap += '---- GPU driver display trail (seconds since driver start)'; $snap += $trail }
  } catch { }
  Set-Content -Path $df -Value $snap -Encoding UTF8
  Get-ChildItem $dd -Filter 'display-*.txt' | Sort-Object Name -Descending | Select-Object -Skip 10 | Remove-Item -Force

  # v1.6 / v1.7.2 (PSWloader v1.3.4): persistent HDMI audio self-healing (once per 3 minutes). After lock/resume or
  # a GPU driver restart/update, HDAUDIO\FUNC_01&VEN_1002&DEV_AA01 can stay OK while its HDMI AudioEndpoint disappears.
  # If the codec is OK, Audiosrv is running, KMD did not refuse dpaudio, and no HDMI AudioEndpoint is OK, restart the codec
  # with a bounded 15 s timeout (rate-limited via hdmiHealedAt so transient lock/resume audio loss recovers automatically).
  $hdmiHealedAt = if ($st -and -not $newBoot -and $st.hdmiHealedAt) { [string]$st.hdmiHealedAt } else { '' }
  $hdmiCanHeal = $true
  if ($hdmiHealedAt) { try { if (((Get-Date) - [datetime]$hdmiHealedAt).TotalMinutes -lt 3) { $hdmiCanHeal = $false } } catch { } }
  if ($hdmiCanHeal) {
    try {
      $hcod = @(Get-PnpDevice -PresentOnly -ErrorAction SilentlyContinue | Where-Object { $_.InstanceId -like 'HDAUDIO\FUNC_01&VEN_1002&DEV_AA01*' -and $_.Status -eq 'OK' }) | Select-Object -First 1
      $hepOk = @(Get-PnpDevice -Class AudioEndpoint -PresentOnly -ErrorAction SilentlyContinue | Where-Object { $_.FriendlyName -match 'HDMI|High Definition Audio' -and $_.Status -eq 'OK' }).Count -gt 0
      $asrvOk = (Get-Service Audiosrv -ErrorAction SilentlyContinue).Status -eq 'Running'
      $dpRefused = $false
      try {
        $sv2a = 'HKLM:\SYSTEM\CurrentControlSet\Services\bc250kmd\SharedState\StateV2'; $gaa = (Get-ItemProperty $sv2a -ErrorAction Stop).Active
        $gloga = [string](Get-ItemProperty "$sv2a\Generations\$gaa\Data\StartRecord" -ErrorAction Stop).Log
        if ($gloga -match 'dpaudio: start refused:') { $dpRefused = $true }
      } catch { }
      if ($hcod -and $asrvOk -and -not $dpRefused -and -not $hepOk) {
        $hp = Start-Process -FilePath 'pnputil.exe' -ArgumentList @('/restart-device', "`"$($hcod.InstanceId)`"") -WindowStyle Hidden -PassThru -ErrorAction Stop
        if ($hp.WaitForExit(15000)) { $hrc = $hp.ExitCode } else { try { $hp.Kill() } catch { }; $hrc = -1 }
        $hdmiHealedAt = (Get-Date).ToString('o')
        W "$(T $now) AUDIO hdmi self-heal: no active HDMI AudioEndpoint -> restarted $($hcod.InstanceId) (exit $hrc)"
      }
    } catch { }
  }

  # v1.7.1 (PSWloader v1.3.3, GitHub #42): Salina Bluetooth Code 10 (CM_PROB_FAILED_START) self-healing.
  # When BthMini drops the local adapter with Event 17 / Code 10, restarting the ps5btx USB controller brings
  # Bluetooth back without a reboot (rate-limited to at most once per 15 minutes).
  $btHealedAt = if ($st -and -not $newBoot -and $st.btHealedAt) { [string]$st.btHealedAt } else { '' }
  $btCanHeal = $true
  if ($btHealedAt) { try { if (((Get-Date) - [datetime]$btHealedAt).TotalMinutes -lt 15) { $btCanHeal = $false } } catch { } }
  if ($btCanHeal) {
    try {
      $btBad = @(Get-CimInstance Win32_PnPEntity -Filter 'ConfigManagerErrorCode=10' -ErrorAction SilentlyContinue |
        Where-Object { $_.Service -eq 'ps5btx' -or $_.PNPDeviceID -match 'VEN_104D&DEV_9108' }) | Select-Object -First 1
      if ($btBad) {
        $btHealedAt = (Get-Date).ToString('o')
        W "$(T $now) BT    self-heal skipped: Salina 104D:9108 ($($btBad.PNPDeviceID)) has Code 10 (live pnputil restart unsafe on Salina; ps5btx handles recovery internally)"
      }
    } catch { }
  }

  # v1.7.2 / v1.7.9 (PSWloader v1.3.4-r9, PCVR / VR): keep Khronos Vulkan ICD (x64 + WoW64) and COM/MediaFoundation H.264 MFT in sync with the active DriverStore
  try {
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
      if (-not (Test-Path $k64)) { New-Item -Path $k64 -Force | Out-Null }
      (Get-Item $k64).Property | Where-Object { $_ -match '(?i)(ps5gpu|bc250kmd)\.inf' -and $_ -ne $vk64 } | ForEach-Object { Remove-ItemProperty -Path $k64 -Name $_ -Force -ErrorAction SilentlyContinue }
      if ($null -eq (Get-ItemProperty $k64 -Name $vk64 -ErrorAction SilentlyContinue).$vk64) {
        New-ItemProperty -Path $k64 -Name $vk64 -Value 0 -PropertyType DWord -Force | Out-Null
        W "$(T $now) PCVR  registered Vulkan ICD x64: $vk64"
      }
      # Keep ADL + minimal AGS DX11 fallback shim paired in System32/SysWOW64 (fixes "0.0.0" version prompts & #75)
      $dsRootAdl = Split-Path (Split-Path $vk64 -Parent) -Parent
      foreach ($pair in @(
        @{ DstDir = "$env:SystemRoot\System32"; AdlSrc = (Join-Path $dsRootAdl 'adl\atiadlxx.dll'); AdlName = 'atiadlxx.dll'; DxxName = 'atidxx64.dll' },
        @{ DstDir = "$env:SystemRoot\SysWOW64"; AdlSrc = (Join-Path $dsRootAdl 'wow64\adl\atiadlxy.dll'); AdlName = 'atiadlxy.dll'; DxxName = 'atidxx32.dll' }
      )) {
        $adlDst = Join-Path $pair.DstDir $pair.AdlName
        $dxxDst = Join-Path $pair.DstDir $pair.DxxName
        $dxxSrc = Join-Path $env:ProgramData "PSWloader\drivers\ps5ags\$($pair.DxxName)"
        if (Test-Path -LiteralPath $dxxSrc) {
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
      $mft64 = Join-Path (Split-Path (Split-Path $vk64 -Parent) -Parent) 'mft\amdgpu_wddm_mft_h264.dll'
    }
    if (-not ($mft64 -and (Test-Path $mft64))) {
      $mftCand = @(Get-ChildItem "$env:SystemRoot\System32\DriverStore\FileRepository\ps5gpu.inf_*\mft\amdgpu_wddm_mft_h264.dll" -ErrorAction SilentlyContinue | Sort-Object LastWriteTime -Descending) | Select-Object -First 1
      if ($mftCand) { $mft64 = $mftCand.FullName }
    }
    if ($mft64 -and (Test-Path $mft64)) {
      # Fast idempotency check: only load DLL & write registry if COM InprocServer32 or MediaFoundation Route A keys are missing/stale
      $mftNeed = $false
      $hklm64 = [Microsoft.Win32.RegistryKey]::OpenBaseKey([Microsoft.Win32.RegistryHive]::LocalMachine, [Microsoft.Win32.RegistryView]::Registry64)
      try {
        $kInproc = $hklm64.OpenSubKey('SOFTWARE\Classes\CLSID\{A32438F0-0D79-4CA9-A5BF-9F3C80837253}\InprocServer32')
        $kTf = $hklm64.OpenSubKey('SOFTWARE\Classes\MediaFoundation\Transforms\A32438F0-0D79-4CA9-A5BF-9F3C80837253')
        $kCat = $hklm64.OpenSubKey('SOFTWARE\Classes\MediaFoundation\Transforms\Categories\F79EAC7D-E545-4387-BDEE-D647D7BDE42A\A32438F0-0D79-4CA9-A5BF-9F3C80837253')
        $curDll = if ($kInproc) { [string]$kInproc.GetValue('') } else { '' }
        $curTm = if ($kInproc) { [string]$kInproc.GetValue('ThreadingModel') } else { '' }
        $curFl = if ($kTf) { $kTf.GetValue('MFTFlags') } else { $null }
        $curAttr = if ($kTf) { @($kTf.GetValue('Attributes')) } else { @() }
        $curIn = if ($kTf) { @($kTf.GetValue('InputTypes')) } else { @() }
        $curOut = if ($kTf) { @($kTf.GetValue('OutputTypes')) } else { @() }
        $hasCat = ($null -ne $kCat)
        if ($kInproc) { $kInproc.Close() }; if ($kTf) { $kTf.Close() }; if ($kCat) { $kCat.Close() }
        if (($curDll -ine $mft64) -or ($curTm -ine 'Both') -or ([int]$curFl -le 0) -or ($curAttr.Count -le 0) -or ($curIn.Count -lt 32) -or ($curOut.Count -lt 32) -or -not $hasCat) {
          $mftNeed = $true
        }
        if ($mftNeed) {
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
            W "$(T $now) PCVR  registered BC-250 H.264 Encoder MFT (COM + MediaFoundation): $mft64"
          } else {
            W "$(T $now) PCVR  Bc250BuildMftRegistration failed for $mft64 (hr=0x$($mftHr.ToString('X8')))"
          }
        }
      } finally { $hklm64.Close() }
    }
    if ($vk32 -and (Test-Path $vk32)) {
      $k32 = 'HKLM:\SOFTWARE\WOW6432Node\Khronos\Vulkan\Drivers'
      if (-not (Test-Path $k32)) { New-Item -Path $k32 -Force | Out-Null }
      (Get-Item $k32).Property | Where-Object { $_ -match '(?i)(ps5gpu|bc250kmd)\.inf' -and $_ -ne $vk32 } | ForEach-Object { Remove-ItemProperty -Path $k32 -Name $_ -Force -ErrorAction SilentlyContinue }
      if ($null -eq (Get-ItemProperty $k32 -Name $vk32 -ErrorAction SilentlyContinue).$vk32) {
        New-ItemProperty -Path $k32 -Name $vk32 -Value 0 -PropertyType DWord -Force | Out-Null
        W "$(T $now) PCVR  registered Vulkan ICD WoW64: $vk32"
      }
    }
  } catch { }

  # v1.7.5 (PSWloader v1.3.3): clean up any stale reboot-pending.txt left over from a previous boot so "Restart pending" never sticks after reboot
  try {
    $rpm = 'C:\PSWSetup\Update\reboot-pending.txt'
    if (Test-Path -LiteralPath $rpm) {
      $bootT = (Get-CimInstance Win32_OperatingSystem -ErrorAction Stop).LastBootUpTime
      if ((Get-Item -LiteralPath $rpm -ErrorAction Stop).LastWriteTime -lt $bootT) {
        Remove-Item -LiteralPath $rpm -Force -ErrorAction SilentlyContinue
        Unregister-ScheduledTask -TaskName 'PSWloader Reboot Cover' -Confirm:$false -ErrorAction SilentlyContinue
      }
    }
  } catch { }

  # v1.8.1 (PSWloader v1.4-PRE2.2): automatically apply real EDID display names whenever a newly hotplugged monitor/TV binds generic monitor.inf
  try {
    $hwNames = 'C:\ps5-work\set-hw-names.ps1'
    if (Test-Path -LiteralPath $hwNames) {
      $needMonName = $false
      foreach ($hw in @(Get-ChildItem -LiteralPath "$cs\Enum\DISPLAY" -ErrorAction SilentlyContinue)) {
        foreach ($inst in @(Get-ChildItem -LiteralPath $hw.PSPath -ErrorAction SilentlyContinue)) {
          $ed = (Get-ItemProperty -LiteralPath "$($inst.PSPath)\Device Parameters" -Name EDID -ErrorAction SilentlyContinue).EDID
          if ($ed -isnot [byte[]] -or $ed.Length -lt 128) { continue }
          $md = (Get-ItemProperty -LiteralPath $inst.PSPath -Name Driver -ErrorAction SilentlyContinue).Driver
          $mc = if ($md) { "$cs\Control\Class\$md" } else { '' }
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
        W "$(T $now) DISP  applied EDID monitor display name(s) via set-hw-names.ps1"
      }
    }
  } catch { }

  # v1.7.8 (PSWloader v1.3.3): stop dormant CrossDeviceResume (~18 MB VRAM) and gently trim bloated Windows shell,
  # background web helpers, TextInputHost (~298 MB -> ~15 MB; trimming avoids Windows respawning it fresh), & PSWloader PowerShell processes
  try {
    Get-Process -Name 'CrossDeviceResume' -ErrorAction SilentlyContinue | Stop-Process -Force -ErrorAction SilentlyContinue
  } catch { }
  try {
    # Skip working-set trimming while a fullscreen game/exclusive app is active (prevents 1%-low page-fault stalls).
    $skipTrim = $false
    try {
      if (-not ('PswWatchQuns.Native' -as [type])) {
        Add-Type -Namespace PswWatchQuns -Name Native -MemberDefinition '[DllImport("shell32.dll")] public static extern int SHQueryUserNotificationState(out int state);'
      }
      [int]$qs = 0
      if ([PswWatchQuns.Native]::SHQueryUserNotificationState([ref]$qs) -eq 0 -and ($qs -eq 2 -or $qs -eq 3)) { $skipTrim = $true }
    } catch { }
    if (-not $skipTrim) {
      $thresholds = @{ explorer = 110MB; TextInputHost = 30MB; sihost = 30MB; RuntimeBroker = 25MB; ApplicationFrameHost = 25MB; StartMenuExperienceHost = 50MB; ShellHost = 40MB; ShellExperienceHost = 40MB; SearchHost = 50MB; CrossDeviceResume = 30MB; OneDrive = 30MB; msedgewebview2 = 30MB; powershell = 40MB; steamwebhelper = 100MB; WmiPrvSE = 35MB; ctfmon = 25MB }
      $targets = @(Get-Process -ErrorAction SilentlyContinue | Where-Object { $thresholds.ContainsKey($_.ProcessName) -and $_.WorkingSet64 -gt $thresholds[$_.ProcessName] })
      if ($targets.Count) {
        if (-not ('PswWatchTrim.Native' -as [type])) {
          Add-Type -Namespace PswWatchTrim -Name Native -MemberDefinition @'
[DllImport("kernel32.dll")] public static extern System.IntPtr OpenProcess(uint a, bool i, int pid);
[DllImport("kernel32.dll")] public static extern bool SetProcessWorkingSetSize(System.IntPtr h, System.IntPtr min, System.IntPtr max);
[DllImport("kernel32.dll")] public static extern bool CloseHandle(System.IntPtr h);
[DllImport("user32.dll")] public static extern System.IntPtr GetForegroundWindow();
[DllImport("user32.dll")] public static extern uint GetWindowThreadProcessId(System.IntPtr hWnd, out uint lpdwProcessId);
'@
        }
        [uint32]$fgPid = 0
        try { $fgHwnd = [PswWatchTrim.Native]::GetForegroundWindow(); if ($fgHwnd -ne [IntPtr]::Zero) { [void][PswWatchTrim.Native]::GetWindowThreadProcessId($fgHwnd, [ref]$fgPid) } } catch { }
        foreach ($tp in $targets) {
          if ($fgPid -ne 0 -and $tp.Id -eq $fgPid) { continue }
          $h = [PswWatchTrim.Native]::OpenProcess(0x0500, $false, $tp.Id)
          if ($h -ne [IntPtr]::Zero) { [void][PswWatchTrim.Native]::SetProcessWorkingSetSize($h, [IntPtr](-1), [IntPtr](-1)); [void][PswWatchTrim.Native]::CloseHandle($h) }
        }
      }
    }
  } catch { }

  # v1.8.3 (PSWloader v1.4.13): Ensure the 60s silent resident heartbeat daemon ('PSWloader Heartbeat') is running;
  # fall back to a one-shot -Heartbeat only if the daemon task is not registered yet.
  try {
    $dReg = Get-ItemProperty $pswKey -ErrorAction SilentlyContinue
    if ($dReg -and [int]$dReg.DiagnosticsPrompted -eq 1 -and ($null -eq $dReg.ShareDiagnostics -or [int]$dReg.ShareDiagnostics -ne 0)) {
      $hbTask = Get-ScheduledTask -TaskName 'PSWloader Heartbeat' -ErrorAction SilentlyContinue
      if ($hbTask) {
        if ($hbTask.State -eq 'Disabled') { Enable-ScheduledTask -TaskName 'PSWloader Heartbeat' -ErrorAction SilentlyContinue | Out-Null }
        if ($hbTask.State -ne 'Running') { Start-ScheduledTask -TaskName 'PSWloader Heartbeat' -ErrorAction SilentlyContinue }
      } else {
        $needHb = $true
        $stHbPath = "$env:ProgramData\PSWloader\diagnostics-status.json"
        if (Test-Path -LiteralPath $stHbPath) {
          try {
            $stHb = Get-Content -LiteralPath $stHbPath -Raw -Encoding UTF8 -ErrorAction Stop | ConvertFrom-Json
            if ($stHb -and $stHb.lastHeartbeatUtc) {
              $hbAgeSec = ((Get-Date).ToUniversalTime() - ([datetime]$stHb.lastHeartbeatUtc).ToUniversalTime()).TotalSeconds
              $minGapSec = if ($newBoot) { 60.0 } else { 480.0 }
              if ($hbAgeSec -lt $minGapSec) { $needHb = $false }
            }
          } catch { }
        }
        if ($needHb) {
          $hbScript = @("$env:ProgramFiles\PSWloader\PSWDiagUpload.ps1", 'C:\PSWloader\selfcheck\PSWDiagUpload.ps1') | Where-Object { Test-Path -LiteralPath $_ } | Select-Object -First 1
          if ($hbScript) {
            $psHb = Start-Process -FilePath "$env:SystemRoot\System32\WindowsPowerShell\v1.0\powershell.exe" -WindowStyle Hidden -PassThru -ArgumentList @('-NoProfile', '-NonInteractive', '-ExecutionPolicy', 'Bypass', '-File', "`"$hbScript`"", '-Heartbeat')
            if ($psHb) { [void]$psHb.WaitForExit(35000) }
          }
        }
      }
    }
  } catch { }

  # v1.8.4: Read-only M.2 GPT primary partition-table backup once per boot (#114 protection)
  if ($newBoot) {
    try {
      $m2Bak = Join-Path $PSScriptRoot 'Backup-M2PartitionTable.ps1'
      if (Test-Path -LiteralPath $m2Bak) {
        & powershell.exe -NoProfile -NonInteractive -ExecutionPolicy Bypass -File $m2Bak -Quiet | Out-Null
      }
    } catch { }
  }

  $o = [ordered]@{ boot = $bootKey; seen = (T $now); rec = $rec; devs = $cur; fwlogs = $fwlogs; hdmiHealedAt = $hdmiHealedAt; btHealedAt = $btHealedAt; m2filter = $m2Mode }
  $tmp = "$StateFile.tmp"
  $o | ConvertTo-Json -Depth 4 | Set-Content -Path $tmp -Encoding UTF8
  Move-Item $tmp $StateFile -Force
} finally { $mutex.ReleaseMutex() }
