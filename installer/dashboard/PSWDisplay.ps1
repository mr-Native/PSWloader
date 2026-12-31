# PSWDisplay.ps1 v1.1 (PSWloader v1.3.4-beta-r1) - the display states of PSWloader and the way back to a picture.
# Runs as SYSTEM or as administrator: started by the power-button listener (3x short press within 5 s, ps5-powerbutton 1.3)
# and by the PSWloader Power task (Dashboard, PSWPowerApply.ps1).
#
# States (HKLM\SOFTWARE\PSWloader\Display\State):
#   normal  as shipped: bc250kmd\Parameters\EnableHotplugModeSet = 7, ps5pwr\Parameters\HotplugMode not set. Windows lists
#           the monitor's resolutions and the display is set up again after a replug. Behind the VERDE HDMI chip (PS5 Slim)
#           both drivers keep the picture the console started with (GPU driver 0.7.216.1241, ps5pwr 1.33).
#   keep    safe display: EnableHotplugModeSet = 0, HotplugMode = 0. Windows keeps the picture the console started with
#           and nothing touches the HDMI chip - the state of PSWloader v1.0/v1.1.
#   basic   as keep, and the GPU device is disabled: Windows draws with the Microsoft Basic Display Driver into the
#           firmware's picture (no 3D, no HDMI audio) - the state before the GPU driver was installed.
#   test    EnableHotplugModeSet = 15, HotplugMode = 4: resolution changes under Windows behind the VERDE HDMI chip (test).
# Every change takes effect at the next start of Windows.
#
#   -Mode Status                 prints the state as JSON, changes nothing
#   -Mode Set -State <state>     sets a state; -Restart restarts Windows 5 s later
#   -Mode Rescue                 the long press: normal/test -> keep, keep -> basic, basic stays; always restarts.
#                                -ResetResolution (basic step does it by itself) sets the firmware's resolution back to
#                                automatic through psw-display.ps1.
# Log: C:\ps5-work\display-rescue.log
# SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
param([ValidateSet('Status', 'Set', 'Rescue', 'Confirm', 'Revert')][string]$Mode = 'Status',
      [ValidateSet('normal', 'keep', 'basic', 'test')][string]$State = 'normal',
      [ValidateSet('', 'keep')][string]$PreApplied = '',
      [switch]$Restart, [switch]$ResetResolution, [switch]$Confirm, [string]$By = 'manual')
$ErrorActionPreference = 'Stop'
$KmdKey = 'HKLM:\SYSTEM\CurrentControlSet\Services\bc250kmd\Parameters'
$PwrKey = 'HKLM:\SYSTEM\CurrentControlSet\Services\ps5pwr\Parameters'
$OwnKey = 'HKLM:\SOFTWARE\PSWloader\Display'
$LogFile = 'C:\ps5-work\display-rescue.log'

function Write-RescueLog([string]$Text) {
  try {
    if (-not (Test-Path -LiteralPath 'C:\ps5-work')) { New-Item -ItemType Directory -Force 'C:\ps5-work' | Out-Null }
    [IO.File]::AppendAllText($LogFile, ('{0:yyyy-MM-dd HH:mm:ss} {1}' -f (Get-Date), $Text) + "`r`n")
  } catch { }
}
function Get-RegValue([string]$Key, [string]$Name) {
  try { (Get-ItemProperty -Path $Key -Name $Name -ErrorAction Stop).$Name } catch { $null }
}
function Set-RegDword([string]$Key, [string]$Name, [int]$Value) {
  if (-not (Test-Path -LiteralPath $Key)) { New-Item -Path $Key -Force | Out-Null }
  New-ItemProperty -Path $Key -Name $Name -PropertyType DWord -Value $Value -Force | Out-Null
}
function Get-GpuDevice {
  $all = @(Get-PnpDevice -ErrorAction SilentlyContinue | Where-Object { $_.InstanceId -match '^PCI\\VEN_1002&DEV_13[0-9A-F]{2}' -and $_.Class -eq 'Display' -and $_.Present })
  if ($all.Count) { $all[0] } else { $null }
}
# the state the registry and the device are in; the stored name only tells who set it
function Get-DisplayState {
  $hms = Get-RegValue $KmdKey 'EnableHotplugModeSet'
  $hm = Get-RegValue $PwrKey 'HotplugMode'
  $gpu = Get-GpuDevice
  $off = $gpu -and ($gpu.ConfigManagerErrorCode -eq 'CM_PROB_DISABLED' -or $gpu.Problem -eq 'CM_PROB_DISABLED')
  $name = if ($off) { 'basic' }
          elseif ($hms -eq 0 -or $hm -eq 0) { 'keep' }
          elseif ($null -ne $hms -and ([int]$hms -band 8) -and $hm -eq 4) { 'test' }
          else { 'normal' }
  $conv = Get-RegValue $PwrKey 'HdmiConverter'
  $kept = Get-RegValue $PwrKey 'HotplugKept'
  $usbcEn = Get-RegValue $KmdKey 'Ps5UsbcDpEnable'
  $usbcByRescue = Get-RegValue $OwnKey 'UsbcDpPausedByRescue'
  [ordered]@{
    state         = $name
    stored        = [string](Get-RegValue $OwnKey 'State')
    changedAt     = [string](Get-RegValue $OwnKey 'ChangedAt')
    changedBy     = [string](Get-RegValue $OwnKey 'By')
    hotplugModeSet = $hms
    hotplugMode   = $hm
    gpuDisabled   = [bool]$off
    usbcDpPaused  = [bool]($null -ne $usbcEn -and [int]$usbcEn -eq 0)
    usbcDpPausedByRescue = [bool]($null -ne $usbcByRescue -and [int]$usbcByRescue -ne 0)
    converter     = $(if ($conv -eq 2) { 'FLAVA3' } elseif ($conv -eq 3) { 'VERDE' } else { '' })
    firmwarePictureKept = [bool]($name -in 'keep', 'basic' -or ($name -eq 'normal' -and $kept -eq 1))
  }
}
function Set-GpuEnabled([bool]$On) {
  $gpu = Get-GpuDevice
  if (-not $gpu) { Write-RescueLog 'gpu: no PS5 display device found'; return }
  $isOff = ($gpu.ConfigManagerErrorCode -eq 'CM_PROB_DISABLED' -or $gpu.Problem -eq 'CM_PROB_DISABLED')
  if ($On -eq (-not $isOff)) { return }
  $verb = if ($On) { '/enable-device' } else { '/disable-device' }
  $out = & pnputil.exe $verb "$($gpu.InstanceId)" 2>&1 | Out-String
  Write-RescueLog ("gpu: pnputil {0} exit {1}: {2}" -f $verb, $LASTEXITCODE, (($out -replace '\s+', ' ').Trim()))
}
function Reset-GpuBootLoopGuard {
  try {
    $st = 'HKLM:\SYSTEM\CurrentControlSet\Services\bc250kmd\SharedState\StateV2'
    $a = (Get-ItemProperty -Path $st -Name Active -ErrorAction SilentlyContinue).Active
    if (-not $a) { return }
    $d = "$st\Generations\$a\Data"
    if (-not (Test-Path -LiteralPath $d)) { return }
    $unc = (Get-ItemProperty -Path $d -Name UnconfirmedStarts -ErrorAction SilentlyContinue).UnconfirmedStarts
    $step = [string](Get-ItemProperty -Path "$d\StartRecord" -Name Step -ErrorAction SilentlyContinue).Step
    if (($unc -ge 2) -or ($step -eq 'BootLoopGuard')) {
      New-ItemProperty -Path $d -Name UnconfirmedStarts -PropertyType DWord -Value 0 -Force | Out-Null
      Write-RescueLog "gpu: cleared BootLoopGuard (UnconfirmedStarts $unc -> 0, step=$step)"
    }
  } catch { }
}
function Pause-UsbcDpForRescue {
  $cur = Get-RegValue $KmdKey 'Ps5UsbcDpEnable'
  if ($null -eq $cur -or [int]$cur -ne 0) {
    Set-RegDword $OwnKey 'UsbcDpPausedByRescue' 1
    Set-RegDword $KmdKey 'Ps5UsbcDpEnable' 0
    Write-RescueLog 'usbc: paused dual-screen output for safe display rescue (Ps5UsbcDpEnable=0)'
  }
}
function Restore-UsbcDpFromRescue {
  $byRescue = Get-RegValue $OwnKey 'UsbcDpPausedByRescue'
  if ($null -ne $byRescue -and [int]$byRescue -ne 0) {
    Remove-ItemProperty -Path $KmdKey -Name 'Ps5UsbcDpEnable' -Force -ErrorAction SilentlyContinue
    Remove-ItemProperty -Path $OwnKey -Name 'UsbcDpPausedByRescue' -Force -ErrorAction SilentlyContinue
    Write-RescueLog 'usbc: restored dual-screen output (removed rescue Ps5UsbcDpEnable=0)'
  }
}
function Set-DisplayState([string]$To, [string]$Who) {
  $from = (Get-DisplayState).state
  switch ($To) {
    'normal' { Set-RegDword $KmdKey 'EnableHotplugModeSet' 7
               Set-RegDword $KmdKey 'Ps5EdidDescriptor' 1
               if ($null -ne (Get-RegValue $PwrKey 'HotplugMode')) { Remove-ItemProperty -Path $PwrKey -Name 'HotplugMode' -Force }
               Restore-UsbcDpFromRescue
               Reset-GpuBootLoopGuard; Set-GpuEnabled $true }
    'keep'   { Set-RegDword $KmdKey 'EnableHotplugModeSet' 0; Set-RegDword $PwrKey 'HotplugMode' 0; Pause-UsbcDpForRescue; Reset-GpuBootLoopGuard; Set-GpuEnabled $true }
    'basic'  { Set-RegDword $KmdKey 'EnableHotplugModeSet' 0; Set-RegDword $PwrKey 'HotplugMode' 0; Pause-UsbcDpForRescue; Set-GpuEnabled $false }
    'test'   { Set-RegDword $KmdKey 'EnableHotplugModeSet' 15; Set-RegDword $PwrKey 'HotplugMode' 4; Restore-UsbcDpFromRescue; Reset-GpuBootLoopGuard; Set-GpuEnabled $true }
  }
  if (-not (Test-Path -LiteralPath $OwnKey)) { New-Item -Path $OwnKey -Force | Out-Null }
  if ($To -eq 'test' -and $Confirm) {
    New-ItemProperty -Path $OwnKey -Name 'VerdeConfirmPending' -PropertyType DWord -Value 1 -Force | Out-Null
    New-ItemProperty -Path $OwnKey -Name 'VerdeConfirmBoots' -PropertyType DWord -Value 0 -Force | Out-Null
    if (Test-Path -LiteralPath $PwrKey) {
      Set-RegDword $PwrKey 'VerdeConfirmPending' 1
      Set-RegDword $PwrKey 'VerdeConfirmBoots' 0
      Remove-ItemProperty -Path $PwrKey -Name 'VerdeAutoReverted' -ErrorAction SilentlyContinue
    }
  } elseif ($To -in 'normal', 'keep', 'basic') {
    Remove-ItemProperty -Path $OwnKey -Name 'VerdeConfirmPending' -ErrorAction SilentlyContinue
    Remove-ItemProperty -Path $OwnKey -Name 'VerdeConfirmBoots' -ErrorAction SilentlyContinue
    if (Test-Path -LiteralPath $PwrKey) {
      Remove-ItemProperty -Path $PwrKey -Name 'VerdeConfirmPending' -ErrorAction SilentlyContinue
      Remove-ItemProperty -Path $PwrKey -Name 'VerdeConfirmBoots' -ErrorAction SilentlyContinue
      Remove-ItemProperty -Path $PwrKey -Name 'VerdeAutoReverted' -ErrorAction SilentlyContinue
    }
  }
  New-ItemProperty -Path $OwnKey -Name 'State' -PropertyType String -Value $To -Force | Out-Null
  New-ItemProperty -Path $OwnKey -Name 'ChangedAt' -PropertyType String -Value (Get-Date).ToString('o') -Force | Out-Null
  New-ItemProperty -Path $OwnKey -Name 'By' -PropertyType String -Value $Who -Force | Out-Null
  Write-RescueLog "state $from -> $To (by $Who)"
}
function Reset-FirmwareResolution {
  $tool = @("$PSScriptRoot\psw-display.ps1", "$env:ProgramFiles\PSWloader\psw-display.ps1") | Where-Object { Test-Path -LiteralPath $_ } | Select-Object -First 1
  if (-not $tool) { Write-RescueLog 'resolution: psw-display.ps1 not installed, the firmware setting stays'; return }
  try {
    $out = & powershell.exe -NoProfile -ExecutionPolicy Bypass -File $tool -Set auto 2>&1 | Out-String
    Write-RescueLog ("resolution: automatic (exit {0}): {1}" -f $LASTEXITCODE, (($out -replace '\s+', ' ').Trim()))
  } catch { Write-RescueLog "resolution: $($_.Exception.Message)" }
}
function Confirm-HealthyGpuCuMode {
  try {
    $st = 'HKLM:\SYSTEM\CurrentControlSet\Services\bc250kmd\SharedState\StateV2'
    $a = [string](Get-ItemProperty -Path $st -Name Active -ErrorAction SilentlyContinue).Active
    if (-not $a) { return }
    $d = "$st\Generations\$a\Data"
    if (-not (Test-Path -LiteralPath $d)) { return }
    $gpu = @(Get-PnpDevice -PresentOnly -ErrorAction SilentlyContinue | Where-Object {
      ($_.Class -eq 'Display' -and $_.InstanceId -match 'VEN_1002&DEV_13[0-9A-F]{2}') -or
      ($_.InstanceId -match 'VEN_1002&DEV_13(F[0-9A-F]|D[0-9A-F])')
    })
    if (-not $gpu.Count -or $gpu[0].Status -ne 'OK') { return }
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
      Write-RescueLog "cumode: confirmed pending 40 CU request ($pend) before display restart"
    }
  } catch { }
}
function Restart-Console([string]$Why) {
  Write-RescueLog "restart in 5 s ($Why)"
  Start-Process -FilePath "$env:SystemRoot\System32\shutdown.exe" -ArgumentList '/r', '/t', '5', '/c', "`"PSWloader: $Why`"" -WindowStyle Hidden
}

if ($Mode -eq 'Status') { Get-DisplayState | ConvertTo-Json; exit 0 }
if ($Mode -eq 'Set') {
  Set-DisplayState $State $By
  if ($ResetResolution) { Reset-FirmwareResolution }
  Confirm-HealthyGpuCuMode
  if ($Restart) { Restart-Console "display: $State" }
  Get-DisplayState | ConvertTo-Json; exit 0
}
if ($Mode -eq 'Confirm') {
  if (Test-Path -LiteralPath $OwnKey) {
    Remove-ItemProperty -Path $OwnKey -Name 'VerdeConfirmPending' -ErrorAction SilentlyContinue
    Remove-ItemProperty -Path $OwnKey -Name 'VerdeConfirmBoots' -ErrorAction SilentlyContinue
  }
  if (Test-Path -LiteralPath $PwrKey) {
    Remove-ItemProperty -Path $PwrKey -Name 'VerdeConfirmPending' -ErrorAction SilentlyContinue
    Remove-ItemProperty -Path $PwrKey -Name 'VerdeConfirmBoots' -ErrorAction SilentlyContinue
    Remove-ItemProperty -Path $PwrKey -Name 'VerdeAutoReverted' -ErrorAction SilentlyContinue
  }
  Write-RescueLog "verde: confirmed by $By -> keeping test display mode"
  Get-DisplayState | ConvertTo-Json; exit 0
}
if ($Mode -eq 'Revert') {
  Set-DisplayState 'normal' $(if ($By) { $By } else { 'verde-auto-fallback' })
  Reset-FirmwareResolution
  Confirm-HealthyGpuCuMode
  Restart-Console 'VERDE display auto-fallback (unconfirmed)'
  exit 0
}
# Rescue: one step down the ladder per 3x press, and a restart. A second press within 60 s of the first is ignored.
# When ps5-powerbutton.exe v1.3 already wrote 'keep' atomically in C (-PreApplied keep), finish GPU enable + BootLoopGuard
# clear + UEFI resolution reset + restart without double-stepping to 'basic'.
if ($PreApplied -eq 'keep') {
  Write-RescueLog "rescue: 3x press (pre-applied keep), finishing GPU/UEFI reset"
  Pause-UsbcDpForRescue
  Reset-GpuBootLoopGuard
  Set-GpuEnabled $true
  Reset-FirmwareResolution
  Restart-Console "display rescue (keep)"
  exit 0
}
$last = Get-RegValue $OwnKey 'RescueAt'
if ($last) { try { if (((Get-Date) - [datetime]$last).TotalSeconds -lt 60) { Write-RescueLog 'rescue: second request within 60 s ignored'; exit 0 } } catch { } }
$cur = (Get-DisplayState).state
$next = if ($cur -eq 'keep' -or $cur -eq 'basic') { 'basic' } else { 'keep' }
Write-RescueLog "rescue: 3x press, state $cur -> $next"
Set-DisplayState $next 'power button'
New-ItemProperty -Path $OwnKey -Name 'RescueAt' -PropertyType String -Value (Get-Date).ToString('o') -Force | Out-Null
# v1.1 (GitHub #48): reset firmware resolution to auto on BOTH rescue steps (keep and basic) so a bad UEFI resolution is rescued on the first 3x press
Reset-FirmwareResolution
Restart-Console "display rescue ($next)"
exit 0
