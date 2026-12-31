# PSWSetup.ps1 v0.7.3 - engine of "PSWloader Setup". Started by PSWSetup.exe (same folder layout:
#   <dir>\PSWSetup.exe, <dir>\engine\PSWSetup.ps1, <dir>\payload\...). Offline: everything comes from <dir>\payload.
# Changelog:
#   v0.7.3: new component UsbMsi - USB 3 host controllers (class 0C/03/30, USBXHCI) with more than one MSI message get one message on
#           CPU 0 (PS5 Pro 13DD/13DE: USB disk stalls under Windows; PS5 Linux uses interrupter 0 only).
#   v0.7.2: NetMsi kept the LowerFilters list nested (Get-RegValue returns it as one object), appended ps5nvmsi at every run and joined
#           the list with a space after the second update ("ps5nvmsi ps5nvmsi" - MediaTek Wi-Fi CM_PROB_REGISTRY); flattened, deduplicated, repairs it.
#   v0.7.1: PowerPlan no longer forces the maximum processor state to 100 % - it is the user's setting (Windows default 100 %),
#     and every PSWSetup run (also from the updater) reset a lower value.
#   v0.7.0: new component NetMsi - third-party network controllers behind the Sony proxy (MediaTek Wi-Fi) get ps5nvmsi as
#     device LowerFilter with MSI limit 1 (ps5nvmsi 0.9.0 arms their real MSI); before, their driver never got an interrupt
#     and failed to start (code 10).
#   v0.6.9: new component Tpm installs the software TPM 2.0 (ps5tpm.sys + Ps5TpmService) whenever the firmware publishes a
#     TPM 2.0 device - before, only the specialize pass of our own answer file did it, so installs with another answer file
#     (e.g. Rufus options) and updated systems showed the TPM with code 10; $SetupVersion follows the file version again.
#   v0.6.8: PowerPlan sets the minimum processor state to 5 % instead of 100 % - since the CPU clock bridge (ps5pwr 1.22+)
#     Windows' request is the real clock, so 100 % held the CPU at full clock all the time; the ThermalManager sets the same
#     5 %, so a later PSWSetup run no longer undoes it.
#   v0.6.7: Thermal registers PSW-ThermalManager with its trigger and settings again - a comment in the middle of the line
#     had swallowed them (no fan control and no overheat guard); system report: no boot-log match = loader unknown, not a
#     warning.
#   v0.6.6: GPU sets a machine env var DXVK_CONFIG=d3d11.cachedDynamicResources=a - the dynamic constant-buffer
#     Map(WRITE_DISCARD) that games do per draw is the dominant CPU-submit cost on this driver (~0.84us/draw vs 0.055us for
#     the bare draw); cachedDynamicResources trims it (small but safe, effective after a reboot).
#   v0.6.5: GPU sets AppRouter Mode=gpu-default - without it every Direct3D 11 program ran on the CPU driver at feature
#     level 10_0 (no compute shaders; Unity games failed).
#   v0.6.4: ps5pwr update without the reinstall flag - the service points to the new file, loaded at the next start
#     (Windows processed the flag live -> BUGCODE_USB3_DRIVER); the PSWloader Dashboard starts at every sign-in (HKLM Run
#     "PSWloader Dashboard", -Autostart; can be turned off under Tools).
#   v0.6.3: component Dashboard - PSWloader Dashboard in C:\Program Files\PSWloader with the SYSTEM tasks every account may
#     start (check, support zip, Boot Manager restart, troubleshooting), Start-menu and desktop entry; the separate
#     Start-menu entries "PSWloader Support" and "PSWloader UEFI Boot Manager" are gone; C:\PSWloader is writable for
#     administrators only.
#   v0.6.2: a failing component in phase 2 no longer stops the others; C:\ProgramData\PSWloader\setup-result.json for the
#     first sign-in message.
#   v0.6.1: one-time welcome window after a new installation (psw-welcome.ps1, task "PSWloader Welcome").
#   v0.6.0: component Bluetooth (ps5btx) and component Display - Start-menu entry "PSWloader Display" (psw-display.ps1,
#     needs firmware r5.27) to choose the resolution.
#   v0.5.13: before the first sign-in (-FromSetupComplete) VC_redist is no longer run - it still held "Just a moment..."
#     with v0.5.12; task PSW-VCRedist installs it after the first sign-in in the background, the three DLLs the GPU driver
#     needs are copied at once as before.
#   v0.5.12: VC_redist is started directly (CreateProcess) instead of through the Windows shell - in SetupComplete the
#     shell start never returned, so the 3-minute limit never began and "Just a moment..." stayed for 20+ minutes; the
#     payload loses any downloaded-file mark (Zone.Identifier) first.
#   v0.5.11: edition line also hidden by a SYSTEM task from system start (PSW-HideEditionSys).
#   v0.5.10: Watermark also hides the edition line ("Windows 11 Pro") - task PSW-HideEdition at every sign-in.
#   v0.5.9: memory integrity (HVCI/VBS) off - otherwise Code 39 on every PS5 driver; the x64 VC runtime DLLs the GPU
#     user-mode driver needs go to System32 even when VC_redist hangs (else black screen 0x889800B2).
#   v0.5.8: VC_redist gets at most 3 minutes - in SetupComplete it never returned and the Windows setup screens never came.
#   v0.5.7: SelfCheck also installs PSWWatch.ps1 + task 'PSWloader Watch' (background log C:\PSWloader\logs\watch).
#   v0.5.6: component SelfCheck - the support tool in C:\PSWloader\selfcheck.
#   v0.5.5: DefaultsV2\EnableDisplayModes stays at the catalog factory value 2 - the KMD rejects any DefaultsV2 value that
#     differs from its compiled factory value (0xC0000182, Code 37), so a fresh install never got a first driver start;
#     mode 0 comes from the generation override written by ps5-postboot.ps1.
#   v0.5.4: PowerPlan also turns off USB selective suspend and USB 3 link power management (U1/U2) - with selective suspend
#     on, an idle UAS USB SSD on the AMD xHCI does not come back (events 129/153, no more I/O); selective suspend is the
#     cause, LPM off is kept as a harmless extra.
#   v0.5.3: after a reinstall-at-boot update the log and the final line say 'restart twice' - the first start reinstalls
#     the device and switches ImagePath, the new driver is loaded only at the second start.
#   v0.5.2: Power update without restarting the device 104D:9107: when ps5pwr is already bound, the new package goes in
#     with pnputil /add-driver (no /install) and the device gets ConfigFlags |= 0x20 (CONFIGFLAG_REINSTALL), so PnP
#     installs it at the next start - restarting 104D:9107 at runtime is not safe on the PS5.
#   v0.5.1: Monitor via Windows Update with a hard 60 s limit when nobody is signed in or with -FromSetupComplete
#     (SetupComplete.cmd runs before the first sign-in; a WU search can take minutes).
#   v0.5.0: PSWloader names - PSWSetup.exe/engine\PSWSetup.ps1, data C:\ProgramData\PSWloader (an old
#     C:\ProgramData\PS5Setup is moved there once), tasks PSW-* (old PS5-* tasks are removed when their component
#     installs), components VCRedist (Visual C++ 2015-2022 x64 + x86, offline) and Watermark (test-mode text hidden,
#     -Restore undoes); C:\ps5-work keeps its name for now (thermal scripts and logs use it).
#   v0.4.2: drivers count as current when the Authenticode code hash matches (same build, other signature -> no needless
#     driver swap with device restart); per-process logs setup-<ts>-<pid>.log in ProgramData rotated to the newest 10.
#   v0.4.1: release set rc4 - ps5pwr v1.10.3, ThermalManager v1.6.7 with -OcMaxMhz 2230, guard v18.3.
#   v0.4: run log logs\setup_psw<timestamp>.log next to the setup with system report, warnings and summary, rotated to the
#     newest 10; component Monitor.
#   v0.3: ps5pwr v1.10 + power-button listener.
# Turns a fresh Windows 11 (stock ISO, any build >= 22631) on the PS5 into today's working state. Idempotent: each component
# has Detect / Install, and every change goes to a journal (C:\ProgramData\PSWloader\journal.json) so -Mode Uninstall can undo it.
#   PSWSetup.ps1 -Mode Detect|Install|Uninstall [-Components A,B] [-Include Remote] [-Force] [-Quiet] [-LogPath file]
# Flow of Install:
#   - The admin process re-runs this script as SYSTEM through a one-shot task (Enum\ and bc250kmd SharedState keys are
#     SYSTEM-only) and shows its log. Run log: <setup folder>\logs\setup_psw<yyyyMMdd-HHmmss>.log (one file per run, also
#     across the phase-1 reboot; fallback C:\ProgramData\PSWloader\logs if the setup folder is read-only); newest 10 are kept.
#   - Phase 1 (test signing not active in the running Windows): Preflight + Boot (BCD testsigning etc.), copy of the setup
#     to C:\ProgramData\PSWloader\installer, task "PSWSetup-Resume" (at startup) -> exit 3010, reboot.
#   - Phase 2 (after the reboot, test mode on): all other components, task removed -> exit 3010 (one more reboot loads
#     the drivers) or 0 when nothing changed.
# Signing: no private key is shipped. A device-local code-signing certificate is created (key not exportable), trusted in
#   LocalMachine Root + TrustedPublisher, the driver catalogs are created on the device (New-FileCatalog) and signed
#   (Set-AuthenticodeSignature), then the private key is deleted. The .sys files keep their embedded test signature.
# Exit codes: 0 ok, 3010 ok + reboot required, 1 error, 2 precondition failed.
[CmdletBinding(SupportsShouldProcess)]
param([ValidateSet('Detect', 'Install', 'Uninstall')][string]$Mode = 'Detect', [string[]]$Components = @(), [string[]]$Include = @(),
      [switch]$Force, [switch]$Quiet, [switch]$Version, [switch]$Resume, [switch]$NoSystemHop, [switch]$NoRestart, [switch]$FromSetupComplete, [string]$LogPath = '',
      [string]$Root = '', [string]$Data = "$env:ProgramData\PSWloader",
      [string]$ProgressFile = '', [string]$DetailFile = '', [string]$CancelFile = '',
      [int]$PctStart = 0, [int]$PctEnd = 0, [switch]$SkipUnblock, [switch]$SkipPkgAclReset)
$ErrorActionPreference = 'Stop'
if (-not $Root) { $Root = Split-Path -Parent (Split-Path -Parent $MyInvocation.MyCommand.Path) }   # v0.4: $PSScriptRoot is empty in param defaults on Windows PowerShell 5.1
$SetupVersion = '0.7.3'
if ($Version) { "PSWloader Setup $SetupVersion"; return }
# v0.5.0: data of an older setup (C:\ProgramData\PS5Setup: journal, logs) moves to the PSWloader folder once
$OldData = "$env:ProgramData\PS5Setup"
if ((Test-Path -LiteralPath "$OldData\journal.json") -and -not (Test-Path -LiteralPath "$Data\journal.json")) {
  try { New-Item -ItemType Directory -Force -Path $Data -WhatIf:$false | Out-Null
        foreach ($i in Get-ChildItem -LiteralPath $OldData -Force) { Move-Item -LiteralPath $i.FullName -Destination $Data -Force -WhatIf:$false }
        Remove-Item -LiteralPath $OldData -Force -Recurse -WhatIf:$false -ErrorAction SilentlyContinue } catch { }
}
function Remove-LegacyTask([string]$Old) {   # v0.5.0: PS5-* tasks of an older setup (the PSW-* task replaces it)
  if (Get-ScheduledTask -TaskName $Old -ErrorAction SilentlyContinue) {
    if ($PSCmdlet.ShouldProcess($Old, 'remove old task')) { Unregister-ScheduledTask -TaskName $Old -Confirm:$false; Log "  old task $Old removed" } }
}
$Payload = Join-Path $Root 'payload'

# ================================================================ infrastructure
New-Item -ItemType Directory -Force -Path $Data, "$Data\logs" -WhatIf:$false | Out-Null
# v0.4.2: one technical log per process (the admin process and its SYSTEM re-run each write one); newest 10 kept
try { Get-ChildItem -LiteralPath "$Data\logs" -Filter 'setup-*.log' -ErrorAction Stop | Sort-Object Name -Descending | Select-Object -Skip 9 |
      Remove-Item -Force -WhatIf:$false -ErrorAction SilentlyContinue } catch { }
$LogFile = Join-Path $Data "logs\setup-$(Get-Date -Format yyyyMMdd-HHmmss)-$PID.log"
$JournalFile = Join-Path $Data 'journal.json'
$script:RebootNeeded = $false
$script:RestartTwice = $false   # v0.5.3
$script:Warnings = New-Object System.Collections.Generic.List[string]
$script:Errors = New-Object System.Collections.Generic.List[string]
function Log([string]$m) {
  $l = "$(Get-Date -Format 'HH:mm:ss') $m"
  Add-Content -LiteralPath $LogFile -Value $l -WhatIf:$false
  if ($LogPath) { try { Add-Content -LiteralPath $LogPath -Value $l -Encoding UTF8 -WhatIf:$false } catch { } }
  Write-Host $l }
function LogWarn([string]$m) { $script:Warnings.Add($m); Log "WARNING: $m" }
function LogError([string]$m) { $script:Errors.Add($m); Log "ERROR: $m" }
$script:SlowDisk = $false
$script:SlowReason = ''
$script:LastPct = $PctStart
$script:SetupStepStart = (Get-Date).ToUniversalTime().ToString('o')
function Test-CancelRequested {
  if ($CancelFile -and (Test-Path -LiteralPath $CancelFile)) { return $true }
  return $false
}
function Stop-ProcessTree($Proc) {
  if (-not $Proc) { return }
  try {
    $tk = Start-Process -FilePath "$env:SystemRoot\System32\taskkill.exe" -ArgumentList @('/PID', "$($Proc.Id)", '/T', '/F') -NoNewWindow -PassThru -ErrorAction SilentlyContinue
    if ($tk -and -not $tk.WaitForExit(5000)) { try { $tk.Kill() } catch { } }
  } catch { }
  try { if (-not $Proc.HasExited) { $Proc.Kill() } } catch { }
}
function Write-SetupProgress([int]$Pct, [string]$Step, [string]$Detail = '') {
  if ($Pct -gt $script:LastPct) { $script:LastPct = $Pct }
  elseif ($Pct -le 0) { $Pct = $script:LastPct }
  $script:SetupStepStart = (Get-Date).ToUniversalTime().ToString('o')
  if ($DetailFile) {
    try {
      $obj = [ordered]@{
        percent = $Pct
        step = $Step
        detail = $Detail
        stepStartedAt = $script:SetupStepStart
        slowDisk = [bool]$script:SlowDisk
        slowReason = [string]$script:SlowReason
        cancellable = $true
        phase = 'installing'
        at = (Get-Date).ToUniversalTime().ToString('o')
      }
      $json = $obj | ConvertTo-Json -Depth 3 -Compress
      $tmp = "$DetailFile.tmp"
      [IO.File]::WriteAllText($tmp, $json, [Text.UTF8Encoding]::new($false))
      Move-Item -LiteralPath $tmp -Destination $DetailFile -Force -ErrorAction Stop
    } catch {
      try { [IO.File]::WriteAllText($DetailFile, $json, [Text.UTF8Encoding]::new($false)) } catch { }
    }
  }
  if ($ProgressFile -and $Step) {
    try { Add-Content -LiteralPath $ProgressFile -Value "$Pct`t$Step" -Encoding UTF8 -ErrorAction SilentlyContinue -WhatIf:$false } catch { }
  }
}
function New-RunLog {   # <setup folder>\logs\setup_psw<timestamp>.log, newest 10 kept; fallback ProgramData if read-only
  $name = "setup_psw$(Get-Date -Format yyyyMMdd-HHmmss).log"
  foreach ($dir in @((Join-Path $Root 'logs'), (Join-Path $Data 'logs'))) {
    try { New-Item -ItemType Directory -Force -Path $dir -WhatIf:$false | Out-Null; $f = Join-Path $dir $name
          Set-Content -LiteralPath $f -Value "PSWloader Setup $SetupVersion - run log $name" -Encoding UTF8 -WhatIf:$false
          Get-ChildItem -LiteralPath $dir -Filter 'setup_psw*.log' | Sort-Object Name -Descending | Select-Object -Skip 10 | Remove-Item -Force -WhatIf:$false
          return $f } catch { continue } }
  return $LogFile }
function Write-SystemReport {   # read-only facts that help to reproduce problems on other consoles
  Log '---- system report ----'
  $q = { param($sb, $label) try { & $sb } catch { LogWarn "system report: $label not readable ($($_.Exception.Message))" } }
  & $q { $o = Get-CimInstance Win32_OperatingSystem; $cv = Get-ItemProperty 'HKLM:\SOFTWARE\Microsoft\Windows NT\CurrentVersion'
         Log "  windows: $($o.Caption) $($cv.DisplayVersion) build $($cv.CurrentBuild).$($cv.UBR) $($o.OSArchitecture) lang=$((Get-Culture).Name) installed=$($o.InstallDate)" } 'windows'
  & $q { $c = Get-CimInstance Win32_Processor | Select-Object -First 1; Log "  cpu: $($c.Name.Trim()) cores=$($c.NumberOfCores) threads=$($c.NumberOfLogicalProcessors) max=$($c.MaxClockSpeed) MHz" } 'cpu'
  & $q { $m = (Get-CimInstance Win32_ComputerSystem).TotalPhysicalMemory; Log "  memory: $([math]::Round($m / 1GB, 1)) GB visible" } 'memory'
  & $q { $b = Get-CimInstance Win32_BIOS; Log "  firmware: $($b.Manufacturer) $($b.SMBIOSBIOSVersion) $($b.ReleaseDate)" } 'firmware'
  & $q { foreach ($v in Get-CimInstance Win32_VideoController) { Log "  gpu: $($v.Name) driver=$($v.DriverVersion) mode=$($v.CurrentHorizontalResolution)x$($v.CurrentVerticalResolution)@$($v.CurrentRefreshRate) status=$($v.Status)" } } 'gpu'
  & $q { foreach ($m in Get-PnpDevice -Class Monitor -PresentOnly) { Log "  monitor: $($m.FriendlyName) [$($m.Status)] $($m.InstanceId)" } } 'monitor'
  & $q { foreach ($d in Get-Disk) { Log "  disk $($d.Number): $($d.FriendlyName) bus=$($d.BusType) size=$([math]::Round($d.Size / 1GB)) GB style=$($d.PartitionStyle) boot=$($d.IsBoot) system=$($d.IsSystem)" } } 'disks'
  & $q { $bd = (Get-Partition | Where-Object IsBoot | Select-Object -First 1); Log "  windows disk: $(if ($bd) { "disk $($bd.DiskNumber)" } else { 'unknown' }) sandisk-internal=$(Get-BootDiskIsSandisk)" } 'boot disk'
  & $q { foreach ($n in Get-NetAdapter -Physical) { Log "  network: $($n.InterfaceDescription) status=$($n.Status) speed=$($n.LinkSpeed)" } } 'network'
  & $q { Log "  test signing active: $(Test-TestModeActive); secure boot: $(try { Confirm-SecureBootUEFI } catch { 'n/a' })" } 'boot state'
  & $q { foreach ($id in 'PCI\VEN_1002*', 'PCI\VEN_14C3*', 'PCI\VEN_1B4B*', 'PCI\VEN_11AB*', 'PCI\VEN_15B7*', 'PCI\VEN_104D*', 'PCI\VEN_1022*') { foreach ($d in @(Get-PciDevice $id)) { Log "  device: $($d.FriendlyName) [$($d.Status)] $($d.InstanceId)" } } } 'devices'
  foreach ($svc in 'bc250kmd', 'ps5pwr', 'ps5cmos', 'ps5gbe', 'ps5wifi', 'mtkwlex', 'mtkwecx', 'ps5btx', 'ps5nvmsi', 'ps5m2flt') {
    try { $k = "$CS\Services\$svc"
      if (-not (Test-Path $k)) { Log "  driver $svc not installed"; continue }
      $img = "$(Get-RegValue $k 'ImagePath')" -replace '^\\SystemRoot', $env:SystemRoot -replace '^System32', "$env:SystemRoot\System32" -replace '^\\\?\?\\', ''
      $h = if ($img -and (Test-Path -LiteralPath $img)) { (-join ([Security.Cryptography.SHA256]::Create().ComputeHash([IO.File]::ReadAllBytes($img)) | ForEach-Object { $_.ToString("x2") })).Substring(0, 8) } else { 'no image' }
      Log "  driver $svc start=$(Get-RegValue $k 'Start') sha256=$h" }
    catch { LogWarn "system report: driver $svc not readable ($($_.Exception.Message))" } }
  & $q { $esp = Get-Partition | Where-Object { $_.GptType -eq '{c12a7328-f81f-11d2-ba4b-00a0c93ec93b}' -and $_.IsSystem } | Select-Object -First 1
         $vol = if ($esp) { ($esp | Get-Volume -ErrorAction SilentlyContinue).Path } else { $null }
         $fw = if ($vol -and (Test-Path -LiteralPath "$($vol)PS5UEFI.LOG")) { @(Select-String -LiteralPath "$($vol)PS5UEFI.LOG" -Pattern 'start screen: (\S+ v[0-9.]+)' | Select-Object -Last 1 | ForEach-Object { $_.Matches[0].Groups[1].Value })[0] } else { $null }   # v1.3.1: no match = unknown, not an error
         $cfg = if ($vol -and (Test-Path -LiteralPath "$($vol)PS5UEFI.CFG")) { ((Get-Content -LiteralPath "$($vol)PS5UEFI.CFG") -match '^(preset|lang|fastboot|bootorder|pstates)=') -join ' ' } else { 'no settings file' }
         Log "  loader: $(if ($fw) { $fw } else { 'unknown (no boot log on the system partition)' }); settings: $cfg" } 'loader'
  Log "  setup folder: $Root; payload present: $(Test-Path $Payload)"
  Log '---- end of system report ----' }
function Get-Journal {
  if (-not (Test-Path -LiteralPath $JournalFile)) { return @() }
  try {
    $raw = Get-Content -LiteralPath $JournalFile -Raw -Encoding UTF8 -ErrorAction Stop
    if ([string]::IsNullOrWhiteSpace($raw)) { return @() }
    return @($raw | ConvertFrom-Json -ErrorAction Stop)
  } catch {
    # v1.4.21 (#154): Recover cleanly from a truncated/corrupt journal.json (e.g. after BSOD/power-loss) instead of throwing "Invalid JSON primitive" in every component!
    try { Move-Item -LiteralPath $JournalFile -Destination "$JournalFile.corrupt" -Force -ErrorAction SilentlyContinue } catch { }
    LogWarn "journal.json was corrupted ($($_.Exception.Message)) - archived to journal.json.corrupt and reset cleanly"
    return @()
  }
}
function Add-Journal($entry) { $entry.v = $SetupVersion; $entry.at = (Get-Date).ToString('s')
  $j = @(Get-Journal) + [pscustomobject]$entry
  $tmpJ = "$JournalFile.$PID.tmp"
  ConvertTo-Json -InputObject $j -Depth 6 | Set-Content -LiteralPath $tmpJ -Encoding UTF8 -WhatIf:$false
  Move-Item -LiteralPath $tmpJ -Destination $JournalFile -Force -WhatIf:$false }
function Get-RegValue([string]$Key, [string]$Name) {
  try { $p = Get-ItemProperty -LiteralPath $Key -Name $Name -ErrorAction Stop; return , $p.$Name } catch { return $null } }
function Get-RegKind([string]$Key, [string]$Name) { try { (Get-Item -LiteralPath $Key).GetValueKind($Name).ToString() } catch { $null } }
function Set-RegValue([string]$Component, [string]$Key, [string]$Name, $Value, [string]$Kind) {
  $old = Get-RegValue $Key $Name; $oldKind = Get-RegKind $Key $Name
  if ($null -ne $old -and (Compare-Object @($old) @($Value) -SyncWindow 0).Count -eq 0) { return $false }   # already right
  if ($PSCmdlet.ShouldProcess("$Key\$Name", "set $Kind $Value")) {
    if (-not (Test-Path -LiteralPath $Key)) { New-Item -Path $Key -Force | Out-Null; Add-Journal ([ordered]@{ c = $Component; t = 'key'; rk = $Key; old = 'absent' }) }
    New-ItemProperty -LiteralPath $Key -Name $Name -Value $Value -PropertyType $Kind -Force | Out-Null
    Add-Journal ([ordered]@{ c = $Component; t = 'reg'; rk = $Key; name = $Name; old = $old; oldKind = $oldKind; new = $Value; kind = $Kind })
    Log "  set $Key\$Name = $($Value -join ',') (was $(if ($null -eq $old) { 'absent' } else { $old -join ',' }))"
  }
  return $true
}
function Remove-RegKeyJournaled([string]$Component, [string]$Key) {
  if (-not (Test-Path -LiteralPath $Key)) { return }
  $vals = @{}; (Get-Item -LiteralPath $Key).Property | ForEach-Object { $vals[$_] = @{ v = (Get-RegValue $Key $_); k = (Get-RegKind $Key $_) } }
  if ($PSCmdlet.ShouldProcess($Key, 'remove key')) {
    Remove-Item -LiteralPath $Key -Recurse -Force
    Add-Journal ([ordered]@{ c = $Component; t = 'delkey'; rk = $Key; oldValues = $vals }); Log "  removed $Key" }
}
function Invoke-Tool([string]$Exe, [string[]]$ToolArgs, [int]$TimeoutSec = 180) {   # hard timeout (pnputil can hang)
  $o = "$Data\tool-$PID.out"; $e = "$Data\tool-$PID.err"
  $sw = [Diagnostics.Stopwatch]::StartNew()
  if ($DetailFile) { Write-SetupProgress $script:LastPct '' ("$Exe " + (($ToolArgs | Select-Object -First 3) -join ' ')) }
  $p = Start-Process -FilePath $Exe -ArgumentList $ToolArgs -NoNewWindow -PassThru -RedirectStandardOutput $o -RedirectStandardError $e
  $null = $p.Handle   # v0.4: without touching Handle, ExitCode stays empty on Windows PowerShell 5.1 (every tool counted as failed)
  $deadline = $sw.Elapsed.TotalSeconds + $TimeoutSec
  while (-not $p.WaitForExit(500)) {
    if (Test-CancelRequested) { Stop-ProcessTree $p; throw 'Cancelled by user' }
    if ($sw.Elapsed.TotalSeconds -ge $deadline) {
      Stop-ProcessTree $p
      throw "$Exe timed out after $TimeoutSec s ($($ToolArgs -join ' '))"
    }
  }
  $sw.Stop()
  if ($sw.Elapsed.TotalSeconds -ge 8) {
    $script:SlowDisk = $true
    $script:SlowReason = "Slow storage response ($Exe took $([int][Math]::Round($sw.Elapsed.TotalSeconds))s)"
    if ($DetailFile) { Write-SetupProgress $script:LastPct '' $script:SlowReason }
  }
  $out = ((Get-Content $o -Raw -ErrorAction SilentlyContinue) + (Get-Content $e -Raw -ErrorAction SilentlyContinue))
  Log "  $Exe $($ToolArgs -join ' ') -> $($p.ExitCode)"; return @($p.ExitCode, $out)
}
$script:Manifest = $null
function Get-Manifest { if (-not $script:Manifest) { $script:Manifest = Get-Content (Join-Path $Payload 'manifest.json') -Raw | ConvertFrom-Json }; $script:Manifest }
function Get-PayloadFiles([string]$Component) { @((Get-Manifest).files | Where-Object { $_.component -eq $Component }) }
function Get-PayloadEntry([string]$Rel) { (Get-Manifest).files | Where-Object { $_.path -eq $Rel } | Select-Object -First 1 }
function Test-PayloadFile($f) {   # manifest entry {path, sha256} -> full path, after the hash check
  $p = Join-Path $Payload ($f.path -replace '/', '\')
  if (-not (Test-Path -LiteralPath $p)) { throw "payload file missing: $($f.path)" }
  $h = (Get-FileHash -LiteralPath $p -Algorithm SHA256).Hash
  if ($h -ine $f.sha256) { throw "payload hash mismatch: $($f.path) $h != $($f.sha256)" }
  return $p
}
function Test-FileHashIs([string]$Path, [string]$Sha) { (Test-Path -LiteralPath $Path) -and (Get-FileHash -LiteralPath $Path -Algorithm SHA256).Hash -ieq $Sha }
# v0.5.9: the x64 VC runtime DLLs of the shipped redistributable straight to System32 (only missing or older files) - the GPU
# user-mode driver needs them; called before the GPU driver and again after VC_redist
function Install-VcRuntimeDlls {
  foreach ($f in @(Get-PayloadFiles VCRedist | Where-Object { $_.path -like 'vcruntime/x64/*' })) {
    $src = Test-PayloadFile $f; $dst = Join-Path "$env:SystemRoot\System32" (Split-Path -Leaf $f.path)
    $new = (Get-Item $src).VersionInfo.FileVersionRaw
    $old = if (Test-Path $dst) { (Get-Item $dst).VersionInfo.FileVersionRaw } else { $null }
    if ((-not $old -or $old -lt $new) -and $PSCmdlet.ShouldProcess($dst, "copy $new")) {
      Copy-Item -Path $src -Destination $dst -Force; Log "  $(Split-Path -Leaf $dst) $new -> System32 (was $(if ($old) { $old } else { 'missing' }))" } } }
function Install-PayloadFile([string]$Component, [string]$Rel, [string]$Dst) {   # copy with hash check; a loaded image is renamed first
  $f = Get-PayloadEntry $Rel; if (-not $f) { throw "manifest has no $Rel" }
  if (Test-FileHashIs $Dst $f.sha256) { return $false }
  $src = Test-PayloadFile $f
  if ($PSCmdlet.ShouldProcess($Dst, "install $Rel")) {
    New-Item -ItemType Directory -Force -Path (Split-Path -Parent $Dst) | Out-Null
    $bak = $null; if (Test-Path -LiteralPath $Dst) { $bak = "$Dst.old-$(Get-Date -Format yyyyMMddHHmmss)"; Move-Item -LiteralPath $Dst $bak -Force }
    Copy-Item -LiteralPath $src $Dst -Force
    Add-Journal ([ordered]@{ c = $Component; t = 'file'; path = $Dst; backup = $bak }); Log "  file $Dst ($($f.sha256.Substring(0,8)))" }
  return $true
}
function Get-ServiceImageFile([string]$Service) {
  $ip = Get-RegValue "HKLM:\SYSTEM\CurrentControlSet\Services\$Service" 'ImagePath'; if (-not $ip) { return $null }
  $ip = [Environment]::ExpandEnvironmentVariables($ip) -replace '^\\\?\?\\', '' -replace '^\\SystemRoot\\', "$env:SystemRoot\"
  if ($ip -match '^(?i)system32\\') { $ip = Join-Path $env:SystemRoot $ip }
  return $ip
}
function Register-Task([string]$Component, [string]$Name, $Action, $Trigger, $Settings, $Principal) {
  $p = if ($Principal) { $Principal } else { New-ScheduledTaskPrincipal -UserId 'SYSTEM' -LogonType ServiceAccount -RunLevel Highest }
  $existed = [bool](Get-ScheduledTask -TaskName $Name -ErrorAction SilentlyContinue)
  if ($PSCmdlet.ShouldProcess($Name, 'register task')) {
    Register-ScheduledTask -TaskName $Name -Action $Action -Trigger $Trigger -Principal $p -Settings $Settings -Force | Out-Null
    if (-not $existed) { Add-Journal ([ordered]@{ c = $Component; t = 'task'; name = $Name }) }; Log "  task $Name" }
}
function Get-PciDevice([string]$Pattern) { @(Get-PnpDevice -ErrorAction SilentlyContinue | Where-Object { $_.InstanceId -like $Pattern -and $_.Present }) }   # callers count with @(...).Count (v0.4: one CIM device unrolls to a scalar without .Count on PS 5.1)
function Get-BcdCurrentElement([string]$Element) {   # language independent: BCD hive, {current} object, element value bytes
  $id = ((Invoke-Tool bcdedit.exe @('/enum', '{current}', '/v'))[1] | Select-String '\{[0-9a-fA-F-]{36}\}').Matches | Select-Object -First 1
  if (-not $id) { return $null }
  $k = "HKLM:\BCD00000000\Objects\$($id.Value)\Elements\$Element"
  $v = Get-RegValue $k 'Element'; if ($null -eq $v) { return $null }; return , ([byte[]]$v)
}
function Test-TestModeActive { (Get-RegValue 'HKLM:\SYSTEM\CurrentControlSet\Control' 'SystemStartOptions') -match 'TESTSIGNING' }

# ================================================================ signing (device-local certificate)
$CertSubject = "CN=PS5 Windows Setup local driver signing ($env:COMPUTERNAME)"
$script:SignCert = $null
function Add-MachineCert([string]$Store, [string]$CerPath, [string]$Thumbprint) {
  if (Test-Path "Cert:\LocalMachine\$Store\$Thumbprint") { return }
  $cu = Join-Path $env:SystemRoot 'System32\certutil.exe'
  if (Test-Path -LiteralPath $cu) {
    $out = (& $cu -addstore -f $Store $CerPath 2>&1) -join ' | '
    if ($LASTEXITCODE -eq 0 -and (Test-Path "Cert:\LocalMachine\$Store\$Thumbprint")) { return }
    Log "  certutil -addstore $Store exit $LASTEXITCODE ($out) - trying .NET X509Store"
  }
  $x = New-Object Security.Cryptography.X509Certificates.X509Certificate2 $CerPath
  $st = New-Object Security.Cryptography.X509Certificates.X509Store $Store, 'LocalMachine'
  try { $st.Open('ReadWrite'); $st.Add($x) } finally { $st.Close() }
}
function Get-SignCert {
  if ($script:SignCert) { return $script:SignCert }
  if ($PSCmdlet.ShouldProcess('Cert:\LocalMachine\My', 'create device-local code-signing certificate')) {
    $c = New-SelfSignedCertificate -Type CodeSigningCert -Subject $CertSubject -CertStoreLocation Cert:\LocalMachine\My `
           -KeyExportPolicy NonExportable -KeyAlgorithm RSA -KeyLength 3072 -HashAlgorithm SHA256 -NotAfter (Get-Date).AddYears(30)
    $cer = Join-Path $Data "sign-$($c.Thumbprint).cer"; Export-Certificate -Cert $c -FilePath $cer | Out-Null
    foreach ($store in 'Root', 'TrustedPublisher') {
      Add-MachineCert $store $cer $c.Thumbprint
      Add-Journal ([ordered]@{ c = 'Signing'; t = 'cert'; store = $store; thumb = $c.Thumbprint }) }
    Log "  device-local signing certificate $($c.Thumbprint) (Root + TrustedPublisher, key not exportable)"
    $script:SignCert = $c }
  return $script:SignCert
}
function Remove-SignKeys {   # no private key of ours may stay on the machine
  foreach ($c in @(Get-ChildItem Cert:\LocalMachine\My | Where-Object { $_.Subject -like 'CN=PS5 Windows Setup local driver signing*' })) {
    if ($PSCmdlet.ShouldProcess($c.Thumbprint, 'delete signing certificate + private key')) { Remove-Item -LiteralPath "Cert:\LocalMachine\My\$($c.Thumbprint)" -DeleteKey; Log "  private signing key $($c.Thumbprint) deleted" } }
  $script:SignCert = $null
}
function Install-ShippedCert {   # v0.4: public certificate of the release signing key (payload\certs\pswloader-signing.cer); no private key is shipped
  if ($script:ShippedCertDone) { return }; $script:ShippedCertDone = $true
  $cer = Join-Path $Payload 'certs\pswloader-signing.cer'
  if (-not (Test-Path -LiteralPath $cer)) { Log '  no shipped signing certificate in payload\certs (older package: device-local catalogs)'; return }
  $x = New-Object Security.Cryptography.X509Certificates.X509Certificate2 $cer
  try {
    $nowC = Get-Date
    if ($nowC -lt $x.NotBefore.AddHours(1)) {
      Set-Date -Date $x.NotBefore.AddHours(1) -ErrorAction SilentlyContinue | Out-Null
      Log "  clock ($($nowC.ToString('s'))) was before signing cert NotBefore ($($x.NotBefore.ToString('s'))) - advanced to $((Get-Date).ToString('s'))"
    }
  } catch { }
  $drvCer = Join-Path $Payload 'certs\pswloader-driver-signer.cer'
  if (Test-Path -LiteralPath $drvCer) {
    try {
      $dx = New-Object Security.Cryptography.X509Certificates.X509Certificate2 $drvCer
      if (-not (Test-Path "Cert:\LocalMachine\TrustedPublisher\$($dx.Thumbprint)")) {
        Add-MachineCert 'TrustedPublisher' $drvCer $dx.Thumbprint
      }
    } catch { }
  }
  foreach ($store in 'Root', 'TrustedPublisher') {
    if (Test-Path "Cert:\LocalMachine\$store\$($x.Thumbprint)") { continue }
    if ($PSCmdlet.ShouldProcess("$store $($x.Subject)", 'trust release signing certificate')) {
      Add-MachineCert $store $cer $x.Thumbprint
      Add-Journal ([ordered]@{ c = 'Signing'; t = 'cert'; store = $store; thumb = $x.Thumbprint }) } }
  Log "  release signing certificate trusted: $($x.Subject) $($x.Thumbprint.Substring(0,8))"
}
function New-SignedCatalog([string]$Dir, [string]$CatName) {
  $cat = Join-Path $Dir $CatName
  Get-ChildItem -LiteralPath $Dir -Filter *.cat -Recurse | Remove-Item -Force
  $tmp = Join-Path $Data "cat-$PID.cat"; Remove-Item $tmp -ErrorAction SilentlyContinue
  $mk = Join-Path $Payload 'tools\makecat.exe'; $st = Join-Path $Payload 'tools\signtool.exe'
  if ((Test-Path $mk) -and (Test-Path $st)) {   # optional fallback, only if someone put the SDK tools there (not shipped)
    $cdf = Join-Path $Data "cat-$PID.cdf"
    $lines = @('[CatalogHeader]', "Name=$tmp", 'ResultDir=', 'PublicVersion=0x0000001', 'EncodingType=0x00010001', 'CATATTR1=0x10010001:OSAttr:2:10.0', '[CatalogFiles]')
    $i = 0; Get-ChildItem -LiteralPath $Dir -File -Recurse | ForEach-Object { $i++; $lines += "<hash>f$i=$($_.FullName)" }
    Set-Content $cdf $lines -Encoding ascii; Invoke-Tool $mk @($cdf) | Out-Null
  } else { New-FileCatalog -Path $Dir -CatalogFilePath $tmp -CatalogVersion 2 | Out-Null }
  Move-Item $tmp $cat -Force
  $s = Set-AuthenticodeSignature -FilePath $cat -Certificate (Get-SignCert) -HashAlgorithm SHA256
  if ($s.Status -ne 'Valid') { throw "catalog signature $CatName status $($s.Status): $($s.StatusMessage)" }
  $t = Test-FileCatalog -Path $Dir -CatalogFilePath $cat -ErrorAction SilentlyContinue
  Log "  catalog $CatName signed ($($s.SignerCertificate.Thumbprint.Substring(0,8))), Test-FileCatalog=$t"
}

# ================================================================ PnP driver packages
function Get-InfCatalogName([string]$Inf) { ((Select-String -LiteralPath $Inf -Pattern '^\s*CatalogFile\s*=\s*(\S+)').Matches | Select-Object -First 1).Groups[1].Value }
function Test-Ps5PwrBound {   # v0.5.2: is ps5pwr already the function driver of 104D:9107 (then: update at the next start)
  [bool]@(Get-PnpDevice -PresentOnly -ErrorAction SilentlyContinue | Where-Object { @($_.HardwareID) -like 'PCI\VEN_104D&DEV_9107*' -and $_.Service -eq 'ps5pwr' }).Count
}
function Test-Ps5BtxBound {   # is ps5btx already the function driver of 104D:9108 (then: update at the next start, never live restart Salina)
  [bool]@(Get-PnpDevice -PresentOnly -ErrorAction SilentlyContinue | Where-Object { @($_.HardwareID) -like 'PCI\VEN_104D&DEV_9108*' -and $_.Service -eq 'ps5btx' }).Count
}
function Install-DriverPackage([string]$Component, [string]$PkgRel, [string]$InfName, [scriptblock]$Prepare = $null, [string]$ReinstallAtBootHwId = '') {
  $files = @((Get-Manifest).files | Where-Object { $_.path -like "$PkgRel/*" })
  if (-not $files.Count) { throw "payload has no files under $PkgRel" }
  $stage = Join-Path $Data "stage\$(Split-Path -Leaf $PkgRel)"
  if (Test-Path $stage) { Remove-Item $stage -Recurse -Force }
  foreach ($f in $files) { $src = Test-PayloadFile $f; $dst = Join-Path $stage ($f.path.Substring($PkgRel.Length + 1) -replace '/', '\')
    New-Item -ItemType Directory -Force -Path (Split-Path -Parent $dst) | Out-Null; Copy-Item -LiteralPath $src $dst -Force }
  if ($Prepare) { & $Prepare $stage }
  $inf = Join-Path $stage $InfName
  $catName = Get-InfCatalogName $inf; $shipped = Join-Path $stage $catName
  Install-ShippedCert
  if ($catName -and (Test-Path -LiteralPath $shipped) -and (Get-AuthenticodeSignature -LiteralPath $shipped).Status -eq 'Valid') {
    Log "  catalog $catName shipped and validly signed ($((Get-AuthenticodeSignature -LiteralPath $shipped).SignerCertificate.Subject)) - used as is" }
  else { if ($catName -and (Test-Path -LiteralPath $shipped)) { LogWarn "shipped catalog $catName not valid here - falling back to a device-local catalog" }
    New-SignedCatalog $stage $catName }
  if (-not $PSCmdlet.ShouldProcess($inf, 'pnputil /add-driver /install')) { return }
  # v0.5.2: -ReinstallAtBootHwId = add the package only and mark the bound device(s) for reinstall at the next start
  $atBoot = @(if ($ReinstallAtBootHwId) { Get-PnpDevice -PresentOnly -ErrorAction SilentlyContinue | Where-Object { @($_.HardwareID) -like "$ReinstallAtBootHwId*" } })
  $r = if ($atBoot.Count) { Invoke-Tool pnputil.exe @('/add-driver', $inf) 300 } else { Invoke-Tool pnputil.exe @('/add-driver', $inf, '/install') 300 }
  # v0.6.4: no reinstall flag any more - Windows processed it in the running session at the next device rescan
  # (104D:9107 stopped, USB boot disk reset, BUGCODE_USB3_DRIVER at every start). The service points to the new file instead.
  if ($atBoot.Count) {
    $sys = Get-ChildItem -LiteralPath $stage -Filter '*.sys' | Select-Object -First 1
    $want = (Get-FileHash -LiteralPath $sys.FullName -Algorithm SHA256).Hash
    $hit = Get-ChildItem "$env:SystemRoot\System32\DriverStore\FileRepository\$($InfName -replace '\.inf$', '').inf_amd64_*\$($sys.Name)" -ErrorAction SilentlyContinue |
      Where-Object { (Get-FileHash -LiteralPath $_.FullName -Algorithm SHA256).Hash -eq $want } | Select-Object -First 1
    if (-not $hit) { throw "${InfName}: the added package was not found in the driver store" }
    [void](Set-RegValue $Component "HKLM:\SYSTEM\CurrentControlSet\Services\$($sys.BaseName)" 'ImagePath' ('\SystemRoot\System32\DriverStore\FileRepository\' + $hit.Directory.Name + '\' + $sys.Name) 'ExpandString')
    Remove-Item -LiteralPath "HKLM:\SYSTEM\CurrentControlSet\Services\$($sys.BaseName)\StartOverride" -Recurse -Force -ErrorAction SilentlyContinue
    if ($InfName -ieq 'ps5btx.inf') {
      $drvDir = "$env:SystemRoot\System32\drivers"
      foreach ($fw in @(Get-ChildItem -LiteralPath $hit.Directory.FullName -Filter 'BT_RAM_CODE_*.bin' -File -ErrorAction SilentlyContinue)) {
        $dst = Join-Path $drvDir $fw.Name
        if (-not (Test-Path -LiteralPath $dst) -or (Get-FileHash -LiteralPath $dst -Algorithm SHA256).Hash -ne (Get-FileHash -LiteralPath $fw.FullName -Algorithm SHA256).Hash) {
          Copy-Item -LiteralPath $fw.FullName -Destination $dst -Force -ErrorAction SilentlyContinue
        }
      }
    }
    Log "  ${InfName}: the service loads the new driver at the next start - no device restart now (check: ps5pwr.ps1 -Version)" }
  $oem = ([regex]::Matches($r[1], '(?i)\boem\d+\.inf\b') | Select-Object -First 1).Value
  Log "  pnputil: $(($r[1] -split "`r?`n" | Where-Object { $_.Trim() } | Select-Object -Last 3) -join ' | ')"
  if ($r[0] -notin 0, 3010, 259) { throw "pnputil failed ($($r[0])) for $InfName" }
  if ($r[0] -eq 3010) { $script:RebootNeeded = $true }
  if ($oem) { Add-Journal ([ordered]@{ c = $Component; t = 'driver'; oem = $oem; inf = $InfName }) }
  $script:RebootNeeded = $true
}
function Get-AuthenticodeHash([string]$Path) {   # v0.4.2: PE image hash as Authenticode (without CheckSum, Security entry, cert table)
  try { $b = [IO.File]::ReadAllBytes($Path) } catch { return $null }
  if ($b.Length -lt 0x40 -or $b[0] -ne 0x4D -or $b[1] -ne 0x5A) { return $null }
  $pe = [BitConverter]::ToInt32($b, 0x3C); if ($pe -lt 0 -or $pe + 0x100 -gt $b.Length -or [BitConverter]::ToUInt32($b, $pe) -ne 0x4550) { return $null }
  $opt = $pe + 24; $magic = [BitConverter]::ToUInt16($b, $opt)
  $chk = $opt + 64; $sec = $opt + $(if ($magic -eq 0x20B) { 144 } else { 128 })   # data directory 4 = certificate table
  $cOff = [int][BitConverter]::ToUInt32($b, $sec); $cLen = [int][BitConverter]::ToUInt32($b, $sec + 4)
  $end = if ($cOff -gt 0 -and $cOff -le $b.Length) { $cOff } else { $b.Length }
  $h = [Security.Cryptography.SHA256]::Create()
  [void]$h.TransformBlock($b, 0, $chk, $null, 0)
  [void]$h.TransformBlock($b, $chk + 4, $sec - $chk - 4, $null, 0)
  [void]$h.TransformBlock($b, $sec + 8, $end - $sec - 8, $null, 0)
  if ($cOff -gt 0 -and $cOff + $cLen -lt $b.Length) { [void]$h.TransformBlock($b, $cOff + $cLen, $b.Length - $cOff - $cLen, $null, 0) }
  [void]$h.TransformFinalBlock([byte[]]::new(0), 0, 0)
  return (-join ($h.Hash | ForEach-Object { $_.ToString('X2') }))
}
function Test-DriverCurrent([string]$Service, [string]$SysRel) {   # the service image is our payload build (file or code identical)
  $f = Get-PayloadEntry $SysRel; $img = Get-ServiceImageFile $Service
  if (-not ($f -and $img)) { return $false }
  if (Test-FileHashIs $img $f.sha256) { return $true }
  # v0.4.2: same code with another signature (e.g. signed on the console vs. on the host) - no reinstall needed
  $a = Get-AuthenticodeHash $img; $p = Get-AuthenticodeHash (Join-Path $Payload $SysRel)
  if ($a -and $p -and $a -eq $p) { Log "  ${Service}: installed image differs in its signature only (code hash $($a.Substring(0, 16))) - current"; return $true }
  return $false
}

# ================================================================ components
$CS = 'HKLM:\SYSTEM\CurrentControlSet'
$DiskClass = "$CS\Control\Class\{4d36e967-e325-11ce-bfc1-08002be10318}"
function Get-NvmeInstanceKeys {
  $out = @()
  $pciRoot = "$CS\Enum\PCI"
  if (Test-Path $pciRoot) {
    foreach ($dev in Get-ChildItem $pciRoot -ErrorAction SilentlyContinue) {
      foreach ($inst in Get-ChildItem $dev.PSPath -ErrorAction SilentlyContinue) {
        $cids = @((Get-ItemProperty $inst.PSPath -Name CompatibleIDs -ErrorAction SilentlyContinue).CompatibleIDs)
        $hids = @((Get-ItemProperty $inst.PSPath -Name HardwareID -ErrorAction SilentlyContinue).HardwareID)
        if ((($cids + $hids) -join "`n") -match '(?i)PCI\\CC_010802') { $out += "$CS\Enum\PCI\$($dev.PSChildName)\$($inst.PSChildName)" }
      }
    }
  }
  return @($out)
}
# A Windows on USB carries ps5m2flt on the M.2 disk itself instead of the disk class (PSWWatch Update-M2Filter)
function Test-M2DiskFiltered {
  $keys = @(Get-NvmeInstanceKeys)
  foreach ($k in $keys) {
    $pre = [string](Get-RegValue $k 'ParentIdPrefix')
    if (-not $pre) { return $false }
    $disks = @(Get-ChildItem "$CS\Enum\SCSI\*\*" -ErrorAction SilentlyContinue | Where-Object { ([string]$_.PSChildName).StartsWith("$pre&", [StringComparison]::OrdinalIgnoreCase) })
    if (-not $disks.Count) { return $false }
    foreach ($d in $disks) { if (@((Get-ItemProperty $d.PSPath -ErrorAction SilentlyContinue).UpperFilters) -notcontains 'ps5m2flt') { return $false } }
  }
  $keys.Count -gt 0
}
function Find-EspVbios {   # the firmware exports the VBIOS at every boot: \PS5VBIOS.BIN on the boot ESP (or a stick)
  $cands = @(); $free = $null
  foreach ($ep in @(Get-Partition -ErrorAction SilentlyContinue | Where-Object { [string]$_.GptType -eq '{c12a7328-f81f-11d2-ba4b-00a0c93ec93b}' -or $_.IsSystem })) {
    $vg = ($ep.AccessPaths | Where-Object { $_ -like '\\?\Volume{*' } | Select-Object -First 1)
    if ($vg -and (Test-Path -LiteralPath ($vg.TrimEnd('\') + '\PS5VBIOS.BIN'))) { $cands += ($vg.TrimEnd('\') + '\PS5VBIOS.BIN') }
  }
  $cands += @(Get-Volume -ErrorAction SilentlyContinue | Where-Object { $_.DriveLetter -and $_.FileSystemType -match 'FAT' } | ForEach-Object { "$($_.DriveLetter):\PS5VBIOS.BIN" })
  if (-not $cands.Count) {
    $free = [char[]](70..90) | Where-Object { -not (Test-Path "$($_):\") } | Select-Object -Last 1
    if ($free) { $null = Invoke-Tool mountvol.exe @("$($free):", '/S'); $cands += "$($free):\PS5VBIOS.BIN" }
  }
  try {
    foreach ($c in $cands) { if (Test-Path -LiteralPath $c) { $b = [IO.File]::ReadAllBytes($c)
        if ($b.Length -ge 32768 -and $b[0] -eq 0x55 -and $b[1] -eq 0xAA) { $t = Join-Path $Data 'ps5-vbios.bin'; [IO.File]::WriteAllBytes($t, $b); return @($c, $t) }
        Log "  ignoring $c (size $($b.Length), no 55AA ROM header)" } }
  } finally { if ($free) { $null = Invoke-Tool mountvol.exe @("$($free):", '/D') } }
  return $null
}

$Comp = [ordered]@{}
$Comp.Preflight = @{ Default = $true; Phase = 1
  Detect = { $r = [ordered]@{}
    $r.Elevated = ([Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent()).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
    $r.Ps5Gpu = @(Get-PciDevice 'PCI\VEN_1002&DEV_13*' | Where-Object { $_.InstanceId -match 'DEV_13(FC|FE|DB|DC|DA|F9|FA|FB)' }).Count -gt 0
    $r.Ps5Icc = @(Get-PciDevice 'PCI\VEN_104D&DEV_9107*').Count -gt 0
    $r.Build22631 = [Environment]::OSVersion.Version.Build -ge 22631
    $sb = $false; try { $sb = Confirm-SecureBootUEFI } catch { }; $r.SecureBootOrCompat = $sb -or (Test-TestModeActive)
    $r.FreeSpace2GB = (Get-PSDrive C).Free -gt 2GB
    $r }
  Install = { $r = & $Comp.Preflight.Detect; $bad = @($r.GetEnumerator() | Where-Object { -not $_.Value } | ForEach-Object Key)
    if ($bad.Count -and -not $Force) { $script:PreflightFailed = $true; throw "preflight failed: $($bad -join ', ') (not a PS5 or unsupported Windows; -Force overrides)" } }
}
$Comp.Boot = @{ Default = $true; Phase = 1   # v1.3 CKS: Secure Boot ON + testsigning OFF (or safe compatibility mode when CKS not licensed/locked)
  Detect = {
    $sbC = $false; try { $sbC = [bool](Confirm-SecureBootUEFI) } catch { }
    $tsOnC = Test-TestModeActive
    $cksLockC = (Get-ItemProperty 'HKLM:\SYSTEM\CurrentControlSet\Control\CI\Protected' -Name CustomKernelSignerLockedEnabled -ErrorAction SilentlyContinue).CustomKernelSignerLockedEnabled
    $compatC = (-not $sbC) -and $tsOnC -and ($cksLockC -ne 1)
    [ordered]@{ TestSigningOff = (((Get-BcdCurrentElement '16000049') -join ',') -ne '1') -or $compatC
                NoDynamicTick = ((Get-BcdCurrentElement '260000a5') -join ',') -eq '1'
                IgnoreAllFailures = (($b = Get-BcdCurrentElement '250000e0') -and $b[0] -eq 1)
                SecureBootCks = $sbC -or $compatC
                HvciOff = (Get-RegValue 'HKLM:\SYSTEM\CurrentControlSet\Control\DeviceGuard\Scenarios\HypervisorEnforcedCodeIntegrity' 'Enabled') -ne 1 }
  }
  Install = {
    foreach ($s in @(@('disabledynamictick', 'yes', '260000a5'), @('bootstatuspolicy', 'IgnoreAllFailures', '250000e0'))) {
      $old = Get-BcdCurrentElement $s[2]
      $want = if ($s[2] -eq '250000e0') { $old -and $old[0] -eq 1 } else { ($old -join ',') -eq '1' }
      if (-not $want -and $PSCmdlet.ShouldProcess('BCD {current}', "$($s[0]) $($s[1])")) {
        $r = Invoke-Tool bcdedit.exe @('/set', '{current}', $s[0], $s[1]); if ($r[0] -ne 0) { throw "bcdedit /set $($s[0]) failed: $($r[1])" }
        Add-Journal ([ordered]@{ c = 'Boot'; t = 'bcd'; id = '{current}'; name = $s[0]; old = $(if ($null -eq $old) { 'absent' } else { $old -join ',' }) })
        $script:RebootNeeded = $true } }
    # v0.5.9 (otherwise Code 39 on GPU, LAN and Wi-Fi after PSWSetup): memory integrity (HVCI) and VBS off - Windows 11
    # turns them on by itself on fresh installs, and the PS5 kernel drivers (test-signed, executable pool) cannot load then
    $dg = 'HKLM:\SYSTEM\CurrentControlSet\Control\DeviceGuard'
    if (Set-RegValue Boot "$dg\Scenarios\HypervisorEnforcedCodeIntegrity" 'Enabled' 0 DWord) { $script:RebootNeeded = $true }
    if (Set-RegValue Boot $dg 'EnableVirtualizationBasedSecurity' 0 DWord) { $script:RebootNeeded = $true }
    # v1.4.15: opt out of Windows Secure-Boot-Update runtime SetVariable writes (prevents 0x1E in OpenSSL ERR_set_mark on older ELFs + silences TPM-WMI #1801)
    $sbKey = 'HKLM:\SYSTEM\CurrentControlSet\Control\SecureBoot'
    [void](Set-RegValue Boot $sbKey 'AvailableUpdates' 0 DWord)
    [void](Set-RegValue Boot $sbKey 'HighConfidenceOptOut' 1 DWord)
    try {
      Disable-ScheduledTask -TaskPath '\Microsoft\Windows\PI\' -TaskName 'Secure-Boot-Update' -ErrorAction SilentlyContinue | Out-Null
    } catch {
      try { & schtasks.exe /Change /TN '\Microsoft\Windows\PI\Secure-Boot-Update' /Disable 2>$null | Out-Null } catch { }
    }
    # v1.3 (#108): check Windows CustomKernelSigners license; if 0 (pre-April-2026 or Home), defer active ESP .cip so UEFI boots safely without 0xc0000428
    try {
      if (-not ('PswSetupNative.Slc' -as [type])) {
        Add-Type -Namespace PswSetupNative -Name Slc -MemberDefinition '[DllImport("Slc.dll", CharSet = CharSet.Unicode)] public static extern int SLGetWindowsInformationDWORD(string pwszValueName, out uint pdwValue);' -ErrorAction Stop
      }
      [uint32]$cksV = 0
      $cksHr = [PswSetupNative.Slc]::SLGetWindowsInformationDWORD('CodeIntegrity-AllowConfigurablePolicy-CustomKernelSigners', [ref]$cksV)
      $cksLic = if ($cksHr -eq 0) { [int]$cksV } else { 0 }
      $cvS = Get-ItemProperty 'HKLM:\SOFTWARE\Microsoft\Windows NT\CurrentVersion' -ErrorAction SilentlyContinue
      $cvS = Get-ItemProperty 'HKLM:\SOFTWARE\Microsoft\Windows NT\CurrentVersion' -ErrorAction SilentlyContinue
      $edS = if ($cvS) { [string]$cvS.EditionID } else { '' }
      $isLtscS = ($edS -match '^(IoT)?EnterpriseS') -or ($cvS -and ([string]$cvS.ProductName -match '\bLTS[CB]\b'))
      $bldS = if ($cvS) { "$($cvS.CurrentBuild).$($cvS.UBR)" } else { 'unknown' }
      try {
        $cipBkSrc = 'C:\PSWSetup\payload\cks\{C8424424-16CB-4E5F-A0D9-4B7DDF387BFE}.cip'
        if (Test-Path -LiteralPath $cipBkSrc) {
          $pfCksDir = "$env:ProgramFiles\PSWloader\cks"
          [void][IO.Directory]::CreateDirectory($pfCksDir)
          Copy-Item -LiteralPath $cipBkSrc -Destination (Join-Path $pfCksDir '{C8424424-16CB-4E5F-A0D9-4B7DDF387BFE}.cip') -Force
        }
      } catch { }
      $cksLockS = (Get-ItemProperty 'HKLM:\SYSTEM\CurrentControlSet\Control\CI\Protected' -Name CustomKernelSignerLockedEnabled -ErrorAction SilentlyContinue).CustomKernelSignerLockedEnabled
      if ($null -eq $cksLockS) { $cksLockS = -1 } else { $cksLockS = [int]$cksLockS }
      if ($cksLic -ne 1 -or ($edS -match '^Core') -or ($cksLockS -ne 1) -or $isLtscS) {
        $whyCks = if ($edS -match '^Core' -or $cksLic -ne 1) {
          "Windows $edS build $bldS reports CustomKernelSigners=$cksLic (requires Win 11 Pro/Ent/Edu April 2026+ KB5083631 / 26100.8328+)"
        } else {
          "Windows $edS build $bldS licenses CKS (CustomKernelSigners=1), but this install runs in compatibility mode (CustomKernelSignerLockedEnabled=$cksLockS)"
        }
        LogWarn "CKS 2026 not active on this Windows ($whyCks) - staging policy in ESP PSWloader\cks-pending so Windows boots safely in compatibility mode"
        $espType = '{c12a7328-f81f-11d2-ba4b-00a0c93ec93b}'
        $sp = Get-Partition -DriveLetter $env:SystemDrive.TrimEnd(':') -ErrorAction SilentlyContinue
        $ep = if ($sp) { Get-Partition -DiskNumber $sp.DiskNumber -ErrorAction SilentlyContinue | Where-Object { $_.GptType -eq $espType } | Select-Object -First 1 } else { $null }
        if ($ep) {
          $addedL = $false; $epRoot = $null
          $vg = ($ep.AccessPaths | Where-Object { $_ -like '\\?\Volume{*' } | Select-Object -First 1)
          if ($vg -and (Test-Path -LiteralPath ($vg.TrimEnd('\') + '\'))) { $epRoot = $vg.TrimEnd('\') }
          elseif ($ep.DriveLetter) { $epRoot = "$($ep.DriveLetter):" }
          else {
            Add-PartitionAccessPath -InputObject $ep -AssignDriveLetter -ErrorAction SilentlyContinue
            $ep = Get-Partition -DiskNumber $ep.DiskNumber -PartitionNumber $ep.PartitionNumber
            if ($ep.DriveLetter) { $addedL = $true; $epRoot = "$($ep.DriveLetter):" }
          }
          if ($epRoot) {
            $actCip = "$epRoot\EFI\Microsoft\Boot\CiPolicies\Active\{C8424424-16CB-4E5F-A0D9-4B7DDF387BFE}.cip"
            $pndDir = "$epRoot\PSWloader\cks-pending"
            if (Test-Path -LiteralPath $actCip) {
              [void][IO.Directory]::CreateDirectory($pndDir)
              Move-Item -LiteralPath $actCip -Destination (Join-Path $pndDir '{C8424424-16CB-4E5F-A0D9-4B7DDF387BFE}.cip') -Force
              Set-Content -LiteralPath "$epRoot\PSWloader\cks-deferred.txt" -Value $whyCks -Encoding ASCII
              $script:RebootNeeded = $true
            }
            if ($addedL -and $ep.DriveLetter) { Remove-PartitionAccessPath -InputObject $ep -AccessPath "$($ep.DriveLetter):\" -ErrorAction SilentlyContinue }
          }
        }
      }
    } catch { }
  }
}
$Comp.Power = @{ Default = $true; Phase = 2   # ps5pwr from the payload (release set: v1.12.0 = v1.10.3 + boost HOLD / above-stock request with readback, or v1.10.3; checked by payload hash) + CLI where ThermalManager v1.6.7 looks for it
  Detect = { [ordered]@{ DriverCurrent = Test-DriverCurrent 'ps5pwr' 'drivers/ps5pwr/ps5pwr.sys'
                         Cli = Test-FileHashIs 'C:\BC250\drivers\ps5pwr\v1.10\ps5pwr.ps1' (Get-PayloadEntry 'tools/ps5pwr/ps5pwr.ps1').sha256 } }
  Install = { if (-not (Test-DriverCurrent 'ps5pwr' 'drivers/ps5pwr/ps5pwr.sys') -or $Force) { Install-DriverPackage Power 'drivers/ps5pwr' 'ps5pwr.inf' -ReinstallAtBootHwId $(if (Test-Ps5PwrBound) { 'PCI\VEN_104D&DEV_9107' } else { '' }) }
              Install-PayloadFile Power 'tools/ps5pwr/ps5pwr.ps1' 'C:\BC250\drivers\ps5pwr\v1.10\ps5pwr.ps1' | Out-Null }
}
$Comp.Gpu = @{ Default = $true; Phase = 2   # bc250kmd v10.14 (release set v1.0, ps5gpu.inf + shipped catalog, VBIOS in System32\drivers), EnableDisplayModes=0 via generation override (ps5-postboot)
  Detect = { [ordered]@{ KmdCurrent = Test-DriverCurrent 'bc250kmd' 'drivers/bc250kmd/bc250kmd.sys'
                         DisplayModesFactory = (Get-RegValue "$CS\Services\bc250kmd\Parameters\DefaultsV2" 'EnableDisplayModes') -eq 2
                         DesktopRouter = (Get-RegValue 'HKLM:\SOFTWARE\amdgpu-wddm\DesktopRouter' 'DwmForceCpu') -eq 0
                         AppRouter = (Get-RegValue 'HKLM:\SOFTWARE\amdgpu-wddm\AppRouter' 'Mode') -eq 'gpu-default'
                         TdrDelay10 = (Get-RegValue "$CS\Control\GraphicsDrivers" 'TdrDelay') -eq 10 } }
  Install = {
    Install-VcRuntimeDlls   # v0.5.9: before the driver - without them DWM crash-loops (0x889800B2) until VC_redist ran
    if (-not (& $Comp.Gpu.Detect).KmdCurrent -or $Force) {
      $vb = Find-EspVbios
      if (-not $vb) { throw 'VBIOS not found: the firmware writes \PS5VBIOS.BIN to the boot ESP at every start. Boot once with PSWloader and run the setup again.' }
      Log "  VBIOS from $($vb[0]) sha256 $((Get-FileHash $vb[1] -Algorithm SHA256).Hash.Substring(0,16))"
      $rom = [IO.File]::ReadAllBytes($vb[1]); $len = if ($rom.Length -ge 3) { [int]$rom[2] * 512 } else { 0 }   # v0.4: same check as the KMD (BC250_ATOM_CHECKSUM)
      $sum = 0; if ($len -ge 512 -and $len -le $rom.Length) { for ($k = 0; $k -lt $len; $k++) { $sum = ($sum + $rom[$k]) % 256 } }
      if ($rom.Length -lt 3 -or $rom[0] -ne 0x55 -or $rom[1] -ne 0xAA -or $len -lt 512 -or $len -gt $rom.Length -or $sum -ne 0) {
        throw "VBIOS $($vb[0]) is not a valid ROM image (signature/length/checksum, sum=$sum, image $len of $($rom.Length) bytes). Start the console once with PSWloader firmware r5.19 or newer, then run the setup again." }
      Log "  VBIOS image $len bytes, checksum ok"
      # v0.4 (release set v1.0): the VBIOS goes to System32\drivers (KMD v10.14 reads it there), NOT into the package -
      # the shipped ps5gpu.cat covers every package file, and an edit or an extra file would break it
      $vbDst = Join-Path $env:SystemRoot 'System32\drivers\ps5-vbios.bin'
      if ($PSCmdlet.ShouldProcess($vbDst, 'copy console VBIOS')) { Copy-Item -LiteralPath $vb[1] $vbDst -Force; Log "  VBIOS copied to $vbDst" }
      # v1.3.4-beta-r7 (PS5 Pro): stage all 8 viola_*.bin into System32\drivers\ from ESP (\PSWloader\viola) or USB stick (\PSW\lib\firmware\amdgpu)
      $vFiles = @('viola_ce.bin','viola_me.bin','viola_mec.bin','viola_mec2.bin','viola_pfp.bin','viola_rlc.bin','viola_sdma.bin','viola_sdma1.bin')
      $drvDir = Join-Path $env:SystemRoot 'System32\drivers'
      $vEsp = $null
      try {
        $vRoots = New-Object System.Collections.Generic.List[string]
        foreach ($ep in @(Get-Partition -ErrorAction SilentlyContinue | Where-Object { [string]$_.GptType -eq '{c12a7328-f81f-11d2-ba4b-00a0c93ec93b}' -or $_.IsSystem })) {
          $vg = ($ep.AccessPaths | Where-Object { $_ -like '\\?\Volume{*' } | Select-Object -First 1)
          if ($vg -and (Test-Path -LiteralPath ($vg.TrimEnd('\') + '\'))) { $vRoots.Add($vg.TrimEnd('\')) }
        }
        if (-not $vRoots.Count) {
          $vEsp = [char[]](70..90) | Where-Object { -not (Test-Path "$($_):\") } | Select-Object -Last 1
          if ($vEsp) { try { $null = Invoke-Tool mountvol.exe @("$($vEsp):", '/S'); if (Test-Path "$($vEsp):\") { $vRoots.Add("$($vEsp):") } } catch { $vEsp = $null } }
        }
        foreach ($d in (Get-PSDrive -PSProvider FileSystem -ErrorAction SilentlyContinue)) { $vRoots.Add($d.Root.TrimEnd('\')) }
        $vDone = $false
        foreach ($vr in $vRoots) {
          foreach ($sub in @('PSWloader\viola', 'PSW\lib\firmware\amdgpu')) {
            $vSrc = Join-Path $vr $sub
            if (@($vFiles | Where-Object { (Test-Path -LiteralPath (Join-Path $vSrc $_)) -and (Get-Item -LiteralPath (Join-Path $vSrc $_)).Length -gt 0 }).Count -ne 8) { continue }
            $vOk = 0
            foreach ($vf in $vFiles) {
              $s = Join-Path $vSrc $vf; $t = Join-Path $drvDir $vf; $h = (Get-FileHash -LiteralPath $s -Algorithm SHA256).Hash
              if ((Test-Path -LiteralPath $t) -and (Get-FileHash -LiteralPath $t -Algorithm SHA256).Hash -eq $h) { $vOk++; continue }
              if ($PSCmdlet.ShouldProcess($t, "stage PS5 Pro Viola firmware $vf")) {
                try { Copy-Item -LiteralPath $s -Destination "$t.new" -Force -ErrorAction Stop
                      if ((Get-FileHash -LiteralPath "$t.new" -Algorithm SHA256).Hash -ne $h) { throw 'hash mismatch' }
                      Move-Item -LiteralPath "$t.new" -Destination $t -Force -ErrorAction Stop; $vOk++ }
                catch { Remove-Item -LiteralPath "$t.new" -Force -ErrorAction SilentlyContinue; Log "  Viola firmware ${vf}: copy failed ($($_.Exception.Message))" } }
            }
            Log "  PS5 Pro Viola GPU firmware: $vOk/8 viola_*.bin staged in $drvDir (from $vSrc)"
            $vDone = $true
            break
          }
          if ($vDone) { break }
        }
      } finally { if ($vEsp) { try { $null = Invoke-Tool mountvol.exe @("$($vEsp):", '/D') } catch { } } }
      $gpuInf = if (Test-Path -LiteralPath (Join-Path $Payload 'drivers\bc250kmd\ps5gpu.inf')) { 'ps5gpu.inf' } else { 'bc250kmd.inf' }
      Install-DriverPackage Gpu 'drivers/bc250kmd' $gpuInf {
        param($stage)
        if ($gpuInf -eq 'bc250kmd.inf') {   # older package without a shipped catalog: previous way (VBIOS in the package; DefaultsV2 stays factory)
          Copy-Item $vb[1] (Join-Path $stage 'ps5-vbios.bin') -Force
          Remove-Item (Join-Path $stage 'LICENSE.amdgpu') -ErrorAction SilentlyContinue } }
    }
    Set-RegValue Gpu "$CS\Services\bc250kmd\Parameters\DefaultsV2" 'EnableDisplayModes' 2 DWord | Out-Null   # catalog factory value; KMD refuses to start otherwise (mode 0 = generation override)
    # v1.4.13: scrub any non-allowlisted values from bc250kmd\Parameters (prevents Code 37 / 0xC0000182 on CatalogId changes)
    try {
      $kmdAllowedParams = @(
        'EnableHotplugModeSet', 'CuMode', 'Ps5EdidDescriptor', 'Ps5RejectedModes',
        'Ps5IgnoreBootEdid', 'Ps5DlgMode', 'Ps5AllowHdrEdid', 'DwmUseDxvk',
        'EnableHardwarePointer', 'EnableComputeQueue', 'EnableSharedResidency',
        'EnableDpAudio', 'EnableDpAudioForceStream'
      )
      $kmdParamK = "$CS\Services\bc250kmd\Parameters"
      if (Test-Path -LiteralPath $kmdParamK) {
        $kpI = Get-Item -LiteralPath $kmdParamK -ErrorAction SilentlyContinue
        if ($kpI) {
          foreach ($vn in @($kpI.GetValueNames())) {
            if ($vn -and ($kmdAllowedParams -notcontains $vn)) {
              Remove-ItemProperty -LiteralPath $kmdParamK -Name $vn -Force -ErrorAction SilentlyContinue
              Log "  scrubbed forbidden bc250kmd\Parameters value: $vn"
            }
          }
        }
      }
    } catch { }
    foreach ($kv in @(@('DwmForceCpu', 0), @('RequireKmdSwitches', 0))) { Set-RegValue Gpu 'HKLM:\SOFTWARE\amdgpu-wddm\DesktopRouter' $kv[0] $kv[1] DWord | Out-Null }
    $dwmDxvk = Get-RegValue 'HKLM:\SOFTWARE\amdgpu-wddm\DesktopRouter' 'DwmUseDxvk'
    if ($null -ne $dwmDxvk) { Set-RegValue Gpu "$CS\Services\bc250kmd\Parameters" 'DwmUseDxvk' ([int]$dwmDxvk) DWord | Out-Null }
    # v1.3.3: clear legacy DirectFlipFront=0 so bc250d3d_router uses its native D3D11_1 DirectFlip front (absent = on)
    if ((Get-RegValue 'HKLM:\SOFTWARE\amdgpu-wddm\DesktopRouter' 'DirectFlipFront') -eq 0 -and $PSCmdlet.ShouldProcess('DirectFlipFront', 'remove legacy bisect switch')) {
      Remove-ItemProperty -Path 'HKLM:\SOFTWARE\amdgpu-wddm\DesktopRouter' -Name 'DirectFlipFront' -ErrorAction SilentlyContinue }
    # v0.6.5: applications (Direct3D 10/11) on the GPU driver, Nagi's release default since b19. Absent = CPU driver, FL 10_0 only
    Set-RegValue Gpu 'HKLM:\SOFTWARE\amdgpu-wddm\AppRouter' 'Mode' 'gpu-default' String | Out-Null
    # v0.6.6 / v1.3.3: DXVK reads DXVK_CONFIG from the environment; cachedDynamicResources speeds the per-draw dynamic
    # constant-buffer Map (enableMemoryDefrag omitted: unsafe near VRAM limits on unified-memory DX11 games).
    $dxvkCfg = 'd3d11.cachedDynamicResources=a'
    if ($PSCmdlet.ShouldProcess('DXVK_CONFIG', 'set machine env')) { [Environment]::SetEnvironmentVariable('DXVK_CONFIG', $dxvkCfg, 'Machine'); Log "  set machine env DXVK_CONFIG=$dxvkCfg" }
    # Larger Mesa/RADV shader disk cache (8 GB instead of 1 GB default) prevents eviction/recompile 1%-low stutters across games.
    if ($PSCmdlet.ShouldProcess('MESA_SHADER_CACHE_MAX_SIZE', 'set machine env')) { [Environment]::SetEnvironmentVariable('MESA_SHADER_CACHE_MAX_SIZE', '8G', 'Machine'); Log '  set machine env MESA_SHADER_CACHE_MAX_SIZE=8G' }
    # v1.3.2: clear any stale VKD3D_CONFIG=single_queue (breaks amdgpu_wddm_d3d12.dll inline queue mode: needs 3 VkQueues, gets 1)
    if ([Environment]::GetEnvironmentVariable('VKD3D_CONFIG', 'Machine') -eq 'single_queue' -and $PSCmdlet.ShouldProcess('VKD3D_CONFIG', 'clear broken single_queue')) {
      [Environment]::SetEnvironmentVariable('VKD3D_CONFIG', $null, 'Machine'); Log '  cleared stale VKD3D_CONFIG=single_queue' }
    # v1.3.2: persistent HDMI audio defaults (DefaultsV2 + remove any stale kill switch)
    foreach ($n in 'EnableDpAudio', 'EnableDpAudioContainerId', 'EnableDpAudioEndpoint', 'EnableDpAudioStream', 'EnableSharedResidency') {
      Set-RegValue Gpu "$CS\Services\bc250kmd\Parameters\DefaultsV2" $n 1 DWord | Out-Null }
    Set-RegValue Gpu "$CS\Control\GraphicsDrivers" 'TdrDelay' 10 DWord | Out-Null; Set-RegValue Gpu "$CS\Control\GraphicsDrivers" 'TdrDdiDelay' 10 DWord | Out-Null
    foreach ($d in Get-PciDevice 'PCI\VEN_1002&DEV_13EA*') {   # HDMI audio: the inbox INF writes MSISupported=0 -> Code 12
      Set-RegValue Gpu "$CS\Enum\$($d.InstanceId)\Device Parameters\Interrupt Management\MessageSignaledInterruptProperties" 'MSISupported' 1 DWord | Out-Null }
  }
}
$Comp.SelfCheck = @{ Default = $true; Phase = 2   # v0.5.6: support tool - C:\PSWloader\selfcheck\PSWSelfCheck.cmd writes one zip with every log to ...\results
  Detect = { [ordered]@{ Script = Test-FileHashIs 'C:\PSWloader\selfcheck\PSWSelfCheck.ps1' (Get-PayloadEntry 'tools/selfcheck/PSWSelfCheck.ps1').sha256
                         DiagUpload = (-not (Get-PayloadEntry 'tools/selfcheck/PSWDiagUpload.ps1')) -or (Test-FileHashIs 'C:\PSWloader\selfcheck\PSWDiagUpload.ps1' (Get-PayloadEntry 'tools/selfcheck/PSWDiagUpload.ps1').sha256)
                         Launcher = Test-FileHashIs 'C:\PSWloader\selfcheck\PSWSelfCheck.cmd' (Get-PayloadEntry 'tools/selfcheck/PSWSelfCheck.cmd').sha256
                         Watch = Test-FileHashIs 'C:\PSWloader\selfcheck\PSWWatch.ps1' (Get-PayloadEntry 'tools/selfcheck/PSWWatch.ps1').sha256
                         M2Backup = (-not (Get-PayloadEntry 'tools/selfcheck/Backup-M2PartitionTable.ps1')) -or (Test-FileHashIs 'C:\PSWloader\selfcheck\Backup-M2PartitionTable.ps1' (Get-PayloadEntry 'tools/selfcheck/Backup-M2PartitionTable.ps1').sha256)
                         WatchTask = [bool](Get-ScheduledTask -TaskName 'PSWloader Watch' -ErrorAction SilentlyContinue) } }
  Install = { Install-PayloadFile SelfCheck 'tools/selfcheck/PSWSelfCheck.ps1' 'C:\PSWloader\selfcheck\PSWSelfCheck.ps1' | Out-Null
              if (Get-PayloadEntry 'tools/selfcheck/PSWDiagUpload.ps1') {
                Install-PayloadFile SelfCheck 'tools/selfcheck/PSWDiagUpload.ps1' 'C:\PSWloader\selfcheck\PSWDiagUpload.ps1' | Out-Null
              }
              Install-PayloadFile SelfCheck 'tools/selfcheck/PSWSelfCheck.cmd' 'C:\PSWloader\selfcheck\PSWSelfCheck.cmd' | Out-Null
              Install-PayloadFile SelfCheck 'tools/selfcheck/PSWWatch.ps1' 'C:\PSWloader\selfcheck\PSWWatch.ps1' | Out-Null   # v0.5.7: background log, at startup and every 10 minutes (v1.3.2: reduced from 1 min to eliminate periodic gameplay micro-stutters)
              if (Get-PayloadEntry 'tools/selfcheck/Backup-M2PartitionTable.ps1') {
                Install-PayloadFile SelfCheck 'tools/selfcheck/Backup-M2PartitionTable.ps1' 'C:\PSWloader\selfcheck\Backup-M2PartitionTable.ps1' | Out-Null
              }
              # v0.6.3: the Start-menu entry "PSWloader Support" of v0.6.2 is part of the PSWloader Dashboard now (component Dashboard)
              Register-Task SelfCheck 'PSWloader Watch' (New-ScheduledTaskAction -Execute 'powershell.exe' -Argument '-NoProfile -NonInteractive -ExecutionPolicy Bypass -WindowStyle Hidden -File "C:\PSWloader\selfcheck\PSWWatch.ps1"') `
                @((New-ScheduledTaskTrigger -AtStartup), (New-ScheduledTaskTrigger -Once -At (Get-Date) -RepetitionInterval (New-TimeSpan -Minutes 10))) `
                (New-ScheduledTaskSettingsSet -ExecutionTimeLimit (New-TimeSpan -Minutes 5) -MultipleInstances IgnoreNew -AllowStartIfOnBatteries -DontStopIfGoingOnBatteries -StartWhenAvailable) }
}
$Comp.PowerButton = @{ Default = $true; Phase = 2   # listener for ps5pwr v1.10+ power-button presses (v1.1: long press = display rescue)
  Detect = { [ordered]@{ Exe = Test-FileHashIs 'C:\ps5-work\ps5-powerbutton.exe' (Get-PayloadEntry 'scripts/ps5-powerbutton.exe').sha256
                         Task = [bool](Get-ScheduledTask -TaskName 'PSW-PowerButton' -ErrorAction SilentlyContinue) } }
  Install = {
    if ($PSCmdlet.ShouldProcess('PSW-PowerButton', 'stop running listener before updating')) {
      Stop-ScheduledTask -TaskName 'PSW-PowerButton' -ErrorAction SilentlyContinue
      Get-Process -Name 'ps5-powerbutton' -ErrorAction SilentlyContinue | Stop-Process -Force -ErrorAction SilentlyContinue
      Start-Sleep -Milliseconds 300
    }
    Install-PayloadFile PowerButton 'scripts/ps5-powerbutton.exe' 'C:\ps5-work\ps5-powerbutton.exe' | Out-Null
    Remove-LegacyTask 'PS5-PowerButton'
    Register-Task PowerButton 'PSW-PowerButton' (New-ScheduledTaskAction -Execute 'C:\ps5-work\ps5-powerbutton.exe') (New-ScheduledTaskTrigger -AtStartup) `
      (New-ScheduledTaskSettingsSet -ExecutionTimeLimit ([TimeSpan]::Zero) -MultipleInstances IgnoreNew -AllowStartIfOnBatteries -DontStopIfGoingOnBatteries -RestartInterval (New-TimeSpan -Minutes 1) -RestartCount 999)
    if ($PSCmdlet.ShouldProcess('PSW-PowerButton', 'start listener')) {
      Start-ScheduledTask -TaskName 'PSW-PowerButton' -ErrorAction SilentlyContinue
    }
  }
}
$Comp.Network = @{ Default = $true; Phase = 2   # ps5gbe 1.0.10.0 (0382452a), DHCP (no static address for users)
  Detect = { [ordered]@{ DriverCurrent = Test-DriverCurrent 'ps5gbe' 'drivers/ps5gbe/ps5gbe.sys' } }
  Install = { if (-not (Test-DriverCurrent 'ps5gbe' 'drivers/ps5gbe/ps5gbe.sys') -or $Force) { Install-DriverPackage Network 'drivers/ps5gbe' 'ps5gbe.inf' } }
}
$Comp.WiFi = @{ Default = $true; Phase = 2      # ps5wifi (IW620 1B4B:2B56) + MediaTek Wi-Fi 6/6E/7 (MT7921/MT7922/MT7925)
  Detect = { [ordered]@{ DriverCurrent = (Test-DriverCurrent 'ps5wifi' 'drivers/ps5wifi/ps5wifi.sys') -or
                                         (Test-Path 'HKLM:\SYSTEM\CurrentControlSet\Services\mtkwlex') -or
                                         (Test-Path 'HKLM:\SYSTEM\CurrentControlSet\Services\mtkwecx') } }
  Install = {
    if ((Test-Path (Join-Path $Payload 'drivers/ps5wifi/ps5wifi.inf')) -and (-not (Test-DriverCurrent 'ps5wifi' 'drivers/ps5wifi/ps5wifi.sys') -or $Force)) { Install-DriverPackage WiFi 'drivers/ps5wifi' 'ps5wifi.inf' }
    foreach ($mtk in @(@('drivers/mtkwl6ex', 'mtkwl6ex.inf'), @('drivers/mtkwecx', 'mtkwecx.inf'))) {
      if (Test-Path (Join-Path $Payload "$($mtk[0])/$($mtk[1])")) { Install-DriverPackage WiFi $mtk[0] $mtk[1] }
    }
    # v1.3.4 (ps5-linux e59a8838): disable MT7921/MT7922/MT7925 PCIe firmware power saving on PS5 southbridge
    try {
      $netCls = 'HKLM:\SYSTEM\CurrentControlSet\Control\Class\{4d36e972-e325-11ce-bfc1-08002be10318}'
      Get-ChildItem -LiteralPath $netCls -ErrorAction SilentlyContinue | ForEach-Object {
        $cid = (Get-ItemProperty -LiteralPath $_.PSPath -Name ComponentId -ErrorAction SilentlyContinue).ComponentId
        if ($cid -and ($cid -match 'VEN_14C3&DEV_(7961|7921|7922|7925|0608|0616)')) {
          $noPs = @{ LowPowerEnable='0'; AutoTxPowerSave='0'; UAPSDSupport='0'; TxKeepL0='1'; DeInitLP='1'; PMEnable='0'; EnablePcieSwitch='0'; ConnIdleTimeForL1='0'; FwStallRecovery='1'; '*WakeOnMagicPacket'='0'; WakeOnPattern='0' }
          foreach ($kv in $noPs.GetEnumerator()) {
            New-ItemProperty -LiteralPath $_.PSPath -Name $kv.Key -Value $kv.Value -PropertyType String -Force -ErrorAction SilentlyContinue | Out-Null
          }
          New-ItemProperty -LiteralPath $_.PSPath -Name 'PnPCapabilities' -Value 24 -PropertyType DWord -Force -ErrorAction SilentlyContinue | Out-Null
        }
      }
    } catch { }
  }
}
# v0.7.0: network controllers behind the Sony proxy (bus 0x40) whose third-party driver needs interrupts (e.g. MediaTek Wi-Fi):
# Windows only sees the shadow config there, so their MSI never reaches the real function. ps5nvmsi (0.9.0+) arms the real MSI
# as a device LowerFilter, the same way as for the internal NVMe. Our own polling drivers (ps5gbe, ps5wifi) are left alone.
function Get-ProxyNetInstanceKeys {
  $out = @()
  foreach ($dev in Get-ChildItem "$CS\Enum\PCI" -ErrorAction SilentlyContinue) {
    foreach ($inst in Get-ChildItem $dev.PSPath -ErrorAction SilentlyContinue) {
      $p = Get-ItemProperty $inst.PSPath -ErrorAction SilentlyContinue
      if (-not $p) { continue }
      if ([string]$p.Service -in @('ps5gbe', 'ps5wifi')) { continue }
      $hw = (@($p.HardwareID) -join "`n")
      $comp = (@($p.CompatibleIDs) -join "`n")
      $isMtkWifi = ($hw -match '(?i)PCI\\VEN_14C3&DEV_(7961|7921|7922|7925|0608|0616)')
      $isBus64Net = (([string]$p.LocationInformation -match '\(64,\d+,\d+\)\s*$') -and ($comp -match '(?i)PCI\\CC_02'))
      if (-not $isMtkWifi -and -not $isBus64Net) { continue }
      $out += "$CS\Enum\PCI\$($dev.PSChildName)\$($inst.PSChildName)" } }
  @($out | Select-Object -Unique)
}
$Comp.NetMsi = @{ Default = $true; Phase = 2
  Detect = {
    $inst = @(Get-ProxyNetInstanceKeys)
    $wgEntry = Get-PayloadEntry 'scripts/ps5-wifiguard.exe'
    # 0.7.2: ps5nvmsi exactly once and no entry with a space (an update before 0.7.2 joined the list into one name)
    [ordered]@{ Filter = ($inst.Count -eq 0) -or (@($inst | Where-Object { $v = [string[]](Get-RegValue $_ 'LowerFilters')
                    @($v | Where-Object { $_ -ieq 'ps5nvmsi' }).Count -ne 1 -or @($v | Where-Object { $_ -match '\s' }).Count }).Count -eq 0)
                MsiLimit1 = ($inst.Count -eq 0) -or (@($inst | Where-Object { (Get-RegValue "$_\Device Parameters\Interrupt Management\MessageSignaledInterruptProperties" 'MessageNumberLimit') -ne 1 }).Count -eq 0)
                DriverCurrent = ($inst.Count -eq 0) -or (Test-FileHashIs "$env:SystemRoot\System32\drivers\ps5nvmsi.sys" (Get-PayloadEntry 'drivers/ps5nvmsi/ps5nvmsi.sys').sha256)
                WifiGuardExe = (-not $wgEntry) -or (Test-FileHashIs 'C:\ps5-work\ps5-wifiguard.exe' $wgEntry.sha256)
                WifiGuardSvc = ($inst.Count -eq 0) -or (-not $wgEntry) -or ((Get-RegValue "$CS\Services\PSW-WifiGuard" 'Start') -eq 2) } }
  Install = {
    $wgEntry = Get-PayloadEntry 'scripts/ps5-wifiguard.exe'
    if ($wgEntry -and $PSCmdlet.ShouldProcess('PSW-WifiGuard', 'stage MediaTek Wi-Fi warm-reboot guard binary')) {
      if (-not (Test-FileHashIs 'C:\ps5-work\ps5-wifiguard.exe' $wgEntry.sha256)) {
        try { Stop-Service -Name 'PSW-WifiGuard' -Force -ErrorAction SilentlyContinue } catch { }
        Get-Process -Name 'ps5-wifiguard' -ErrorAction SilentlyContinue | Stop-Process -Force -ErrorAction SilentlyContinue
        Start-Sleep -Milliseconds 300
      }
      Install-PayloadFile NetMsi 'scripts/ps5-wifiguard.exe' 'C:\ps5-work\ps5-wifiguard.exe' | Out-Null
    }
    $inst = @(Get-ProxyNetInstanceKeys)
    if ($inst.Count -eq 0) { Log '  no third-party network controller behind the proxy - nothing to do'; return }
    if (Install-PayloadFile NetMsi 'drivers/ps5nvmsi/ps5nvmsi.sys' "$env:SystemRoot\System32\drivers\ps5nvmsi.sys") { $script:RebootNeeded = $true }
    $sv = "$CS\Services\ps5nvmsi"
    if (-not (Test-Path $sv)) {   # Windows on a USB drive without an internal NVMe: the Storage component did not create it
      foreach ($kv in @(@('Type', 1, 'DWord'), @('Start', 3, 'DWord'), @('ErrorControl', 1, 'DWord'), @('ImagePath', 'System32\drivers\ps5nvmsi.sys', 'ExpandString'),
                        @('DisplayName', 'ps5nvmsi', 'String'))) { Set-RegValue NetMsi $sv $kv[0] $kv[1] $kv[2] | Out-Null } }
    foreach ($kv in @(@('MsiAddrTemplate', 0xFEE0000C, 'DWord'), @('MsiDataTemplate', 0x4900, 'DWord'), @('MsiDestKind', 2, 'DWord'))) {
      if ($null -eq (Get-RegValue "$sv\Parameters" $kv[0])) { Set-RegValue NetMsi "$sv\Parameters" $kv[0] $kv[1] $kv[2] | Out-Null } }
    foreach ($k in $inst) {
      # 0.7.2: Get-RegValue returns the list as ONE object - @(...) | Where-Object kept it nested, -notcontains never matched, the
      # filter was appended at every run and the nested list was joined with a space ("ps5nvmsi ps5nvmsi" = no such service,
      # Wi-Fi code 10/CM_PROB_REGISTRY after the second update). Now flattened, split, duplicates out, ps5nvmsi once at the end.
      $lf = @(@(Get-RegValue $k 'LowerFilters') | ForEach-Object { $_ } | ForEach-Object { "$_" -split '\s+' } | Where-Object { $_ })
      $want = @(@($lf | Where-Object { $_ -ine 'ps5nvmsi' } | Select-Object -Unique) + 'ps5nvmsi')
      if (($lf -join '|') -ne ($want -join '|')) { Set-RegValue NetMsi $k 'LowerFilters' ([string[]]$want) MultiString | Out-Null; $script:RebootNeeded = $true }
      $msi = "$k\Device Parameters\Interrupt Management\MessageSignaledInterruptProperties"
      if (Set-RegValue NetMsi $msi 'MSISupported' 1 DWord) { $script:RebootNeeded = $true }
      if (Set-RegValue NetMsi $msi 'MessageNumberLimit' 1 DWord) { $script:RebootNeeded = $true } }
    if ($wgEntry -and $PSCmdlet.ShouldProcess('PSW-WifiGuard', 'install MediaTek Wi-Fi warm-reboot guard service')) {
      $wgo = Invoke-Tool 'C:\ps5-work\ps5-wifiguard.exe' @('--install')
      Log "  PSW-WifiGuard service install: exit $($wgo[0])"
    }
  }
}
# v0.7.3: USB 3 host controllers (PCI class 0C/03/30, service USBXHCI - not the Salina xHCI of ps5btx) that offer more than one
# MSI message get ONE message, delivered to CPU 0 - the way PS5 Linux runs them (xhci_hcd uses interrupter 0 only). On the PS5 Pro
# (AMD 13DD/13DE, 9 messages each) USB disks on a controller can stall ~20 s. Takes effect at the next start; -Mode Uninstall undoes it (journal).
function Get-XhciInstanceKeys {
  $out = @()
  foreach ($d in @(Get-PnpDevice -PresentOnly -ErrorAction SilentlyContinue | Where-Object { $_.InstanceId -like 'PCI\*' -and (@($_.CompatibleID) -contains 'PCI\CC_0C0330' -or $_.InstanceId -match 'VEN_1022&DEV_13[DE][DE]') })) {
    if ((Get-RegValue "$CS\Enum\$($d.InstanceId)" 'Service') -ne 'USBXHCI' -and $d.InstanceId -notmatch 'VEN_1022&DEV_13[DE][DE]') { continue }
    $max = 0; try { $max = [int](Get-PnpDeviceProperty -InstanceId $d.InstanceId -KeyName 'DEVPKEY_PciDevice_InterruptMessageMaximum' -ErrorAction Stop).Data } catch { }
    if ($max -gt 1 -or $d.InstanceId -match 'VEN_1022&DEV_13[DE][DE]') { $out += "$CS\Enum\$($d.InstanceId)" }
  }
  return $out
}
$Comp.UsbMsi = @{ Default = $true; Phase = 2
  Detect = {
    $inst = @(Get-XhciInstanceKeys)
    $usbClass = "$CS\Control\Class\{36fc9e60-c465-11cf-8056-444553540000}"
    $ulf = @(@(Get-RegValue $usbClass 'LowerFilters') | ForEach-Object { $_ } | Where-Object { $_ })
    $drvDir = "$env:SystemRoot\System32\drivers"
    $nativeUasp = Get-RegValue 'HKLM:\SOFTWARE\PSWloader' 'UsbNativeUasp'
    $forceBot = Get-RegValue 'HKLM:\SOFTWARE\PSWloader' 'UsbForceBot'
    $uaspFallback = Get-RegValue 'HKLM:\SOFTWARE\PSWloader' 'UsbUaspFallback'
    $wantUasp = ($nativeUasp -eq 1) -and ($forceBot -ne 1) -and ($uaspFallback -ne 1) -and (Test-Path "$drvDir\uaspstor.sys")
    $uip = [string](Get-RegValue "$CS\Services\UASPStor" 'ImagePath')
    $usbModeOk = if (-not (Test-Path "$CS\Services\UASPStor")) { $true }
                 elseif ($wantUasp) { $uip -match '(?i)\\uaspstor\.sys$' }
                 elseif (Test-Path "$drvDir\pswbot.sys") { $uip -match '(?i)\\pswbot\.sys$' }
                 else { $true }
    [ordered]@{ MsiLimit1 = (@($inst | Where-Object { $mk = "$_\Device Parameters\Interrupt Management\MessageSignaledInterruptProperties"
                    (Get-RegValue $mk 'MSISupported') -ne 1 -or (Get-RegValue $mk 'MessageNumberLimit') -ne 1 }).Count -eq 0)
                Cpu0 = (@($inst | Where-Object { $ap = "$_\Device Parameters\Interrupt Management\Affinity Policy"; $m = @(@(Get-RegValue $ap 'AssignmentSetOverride') | ForEach-Object { $_ })   # flat: Get-RegValue returns the byte array as ONE object
                    (Get-RegValue $ap 'DevicePolicy') -ne 4 -or $m.Count -lt 1 -or $m[0] -ne 1 }).Count -eq 0)
                NoUsbClassFilter = -not ($ulf -icontains 'ps5nvmsi')
                UsbModeOk = $usbModeOk } }
  Install = {
    $inst = @(Get-XhciInstanceKeys)
    $all1MsiAlready = $true
    if ($inst.Count -eq 0) { Log '  no USB 3 host controller with more than one MSI message - nothing to do' }
    foreach ($k in $inst) {
      $mk = "$k\Device Parameters\Interrupt Management\MessageSignaledInterruptProperties"
      $ap = "$k\Device Parameters\Interrupt Management\Affinity Policy"
      $ch = Set-RegValue UsbMsi $mk 'MSISupported' 1 DWord
      if (Set-RegValue UsbMsi $mk 'MessageNumberLimit' 1 DWord) { $ch = $true }
      if (Set-RegValue UsbMsi $ap 'DevicePolicy' 4 DWord) { $ch = $true }
      if (Set-RegValue UsbMsi $ap 'AssignmentSetOverride' ([byte[]](1, 0, 0, 0, 0, 0, 0, 0)) Binary) { $ch = $true }
      Log "  USB 3 host controller $(Split-Path -Leaf (Split-Path -Parent $k))\$(Split-Path -Leaf $k): one MSI message on CPU 0$(if ($ch) { ' (set, active at next start)' })"
      if ($ch) { $all1MsiAlready = $false; $script:RebootNeeded = $true }
    }
    Set-RegValue UsbMsi "$CS\Services\USB" 'DisableSelectiveSuspend' 1 DWord | Out-Null
    if (Test-Path "$CS\Services\UASPStor") {
      Set-RegValue UsbMsi "$CS\Services\UASPStor\Parameters" 'EnableIdlePowerManagement' 0 DWord | Out-Null
      $drvDir = "$env:SystemRoot\System32\drivers"
      if (Test-Path "$drvDir\USBSTOR.SYS") {
        $needCopyBot = -not (Test-Path -LiteralPath "$drvDir\pswbot.sys")
        if (-not $needCopyBot) {
          try { $needCopyBot = ((Get-FileHash -LiteralPath "$drvDir\USBSTOR.SYS" -Algorithm SHA256).Hash -ne (Get-FileHash -LiteralPath "$drvDir\pswbot.sys" -Algorithm SHA256).Hash) } catch { $needCopyBot = $false }
        }
        if ($needCopyBot) {
          try { Copy-Item -LiteralPath "$drvDir\USBSTOR.SYS" -Destination "$drvDir\pswbot.sys" -Force -ErrorAction Stop } catch { }
        }
      }
      $nativeUasp = Get-RegValue 'HKLM:\SOFTWARE\PSWloader' 'UsbNativeUasp'
      $forceBot = Get-RegValue 'HKLM:\SOFTWARE\PSWloader' 'UsbForceBot'
      $uaspFallback = Get-RegValue 'HKLM:\SOFTWARE\PSWloader' 'UsbUaspFallback'
      if ($all1MsiAlready -and ($nativeUasp -eq 1) -and (Test-Path "$drvDir\uaspstor.sys") -and ($forceBot -ne 1) -and ($uaspFallback -ne 1)) {
        if (Set-RegValue UsbMsi "$CS\Services\UASPStor" 'ImagePath' '\SystemRoot\System32\drivers\uaspstor.sys' ExpandString) { $script:RebootNeeded = $true }
      } elseif (Test-Path "$drvDir\pswbot.sys") {
        if (Set-RegValue UsbMsi "$CS\Services\UASPStor" 'ImagePath' '\SystemRoot\System32\drivers\pswbot.sys' ExpandString) { $script:RebootNeeded = $true }
      }
    }
    $usbClass = "$CS\Control\Class\{36fc9e60-c465-11cf-8056-444553540000}"
    $ulfRaw = @(@(Get-RegValue $usbClass 'LowerFilters') | ForEach-Object { $_ } | Where-Object { $_ -and $_.Trim() })
    if ($ulfRaw -icontains 'ps5nvmsi') {
      $ulf = @($ulfRaw | Where-Object { $_.Trim() -ine 'ps5nvmsi' })
      if ($ulf.Count -gt 0) { Set-RegValue UsbMsi $usbClass 'LowerFilters' ([string[]]$ulf) MultiString | Out-Null }
      else { Remove-ItemProperty -Path $usbClass -Name 'LowerFilters' -ErrorAction SilentlyContinue }
      Log '  removed temporary ps5nvmsi from USB class LowerFilters'
    }
  }
}
$Comp.Storage = @{ Phase = 2
  # only when an NVMe sits in the internal M.2 slot (any vendor, PCI class 01/08/02 - e.g. SanDisk 15B7:5063, Samsung 144D:A80C); boot-start filters, MSI limit 1.
  # Skipped when the filters already came in as INF packages through Windows Setup (winpe-drivers\): never twice (GPT shift).
  Default = $false   # set below from the hardware
  Detect = {
    $r = [ordered]@{}
    $uf = @(@(Get-RegValue $DiskClass 'UpperFilters') | ForEach-Object { $_ }); $r.UpperFiltersFirst = (($uf.Count -gt 0 -and $uf[0] -ieq 'ps5m2flt') -or (Test-M2DiskFiltered))   # 0.7.2: flat (nested, [0] was the whole list)
    $r.m2fltBoot = ((Get-RegValue "$CS\Services\ps5m2flt" 'Start') -eq 0)
    $r.nvmsiBoot = ((Get-RegValue "$CS\Services\ps5nvmsi" 'Start') -eq 0)
    $r.Files = (Test-FileHashIs "$env:SystemRoot\System32\drivers\ps5m2flt.sys" (Get-PayloadEntry 'drivers/ps5m2flt/ps5m2flt.sys').sha256) -and
               (Test-FileHashIs "$env:SystemRoot\System32\drivers\ps5nvmsi.sys" (Get-PayloadEntry 'drivers/ps5nvmsi/ps5nvmsi.sys').sha256)
    $r.NoStartOverride = -not (@('ps5m2flt', 'ps5nvmsi', 'stornvme') | Where-Object { Test-Path "$CS\Services\$_\StartOverride" })
    $inst = @(Get-NvmeInstanceKeys)
    $r.LowerFilters = ($inst.Count -eq 1 -and ([string[]](Get-RegValue $inst[0] 'LowerFilters')) -contains 'ps5nvmsi')
    $r.MsiLimit1 = ($inst.Count -eq 1 -and (Get-RegValue "$($inst[0])\Device Parameters\Interrupt Management\MessageSignaledInterruptProperties" 'MessageNumberLimit') -eq 1)
    $r }
  Install = {
    $drv = (Invoke-Tool pnputil.exe @('/enum-drivers'))[1]
    if ($drv -match '(?i)ps5m2flt\.inf|ps5nvmsi\.inf') { Log '  storage filters already installed as INF packages (Windows Setup path) - skipped'; return }
    $inst = @(Get-NvmeInstanceKeys)
    if ($inst.Count -ne 1) { throw "expected exactly one NVMe instance in the M.2 slot, found $($inst.Count)" }
    $lf = @(Get-RegValue $inst[0] 'LowerFilters') | Where-Object { $_ }
    if ($lf.Count -and -not ($lf.Count -eq 1 -and $lf[0] -ieq 'ps5nvmsi')) { throw "NVMe instance has foreign LowerFilters: $($lf -join ',')" }
    Install-PayloadFile Storage 'drivers/ps5m2flt/ps5m2flt.sys' "$env:SystemRoot\System32\drivers\ps5m2flt.sys" | Out-Null
    Install-PayloadFile Storage 'drivers/ps5nvmsi/ps5nvmsi.sys' "$env:SystemRoot\System32\drivers\ps5nvmsi.sys" | Out-Null
    $sv = "$CS\Services\ps5m2flt"
    foreach ($kv in @(@('Type', 1, 'DWord'), @('Start', 0, 'DWord'), @('ErrorControl', 1, 'DWord'), @('Group', 'System Bus Extender', 'String'),
                      @('ImagePath', 'System32\drivers\ps5m2flt.sys', 'ExpandString'), @('DisplayName', 'PS5 M.2 Nested GPT Overlay Filter', 'String'))) { Set-RegValue Storage $sv $kv[0] $kv[1] $kv[2] | Out-Null }
    $sv = "$CS\Services\ps5nvmsi"
    foreach ($kv in @(@('Type', 1, 'DWord'), @('Start', 0, 'DWord'), @('ErrorControl', 1, 'DWord'), @('Group', 'SCSI miniport', 'String'),
                      @('ImagePath', 'System32\drivers\ps5nvmsi.sys', 'ExpandString'), @('DisplayName', 'ps5nvmsi', 'String'))) { Set-RegValue Storage $sv $kv[0] $kv[1] $kv[2] | Out-Null }
    foreach ($kv in @(@('InstalledBy', 'install-ps5nvmsi', 'String'), @('MsiAddrTemplate', 0xFEE0000C, 'DWord'), @('MsiDataTemplate', 0x4900, 'DWord'),
                      @('MsiDestKind', 2, 'DWord'), @('OrigLowerFiltersPresent', 0, 'DWord'))) { Set-RegValue Storage "$sv\Parameters" $kv[0] $kv[1] $kv[2] | Out-Null }
    foreach ($s in 'ps5m2flt', 'ps5nvmsi', 'stornvme') { Remove-RegKeyJournaled Storage "$CS\Services\$s\StartOverride" }
    $uf = @(@(Get-RegValue $DiskClass 'UpperFilters') | ForEach-Object { $_ } | Where-Object { $_ -and $_.Trim() -ine 'ps5m2flt' })
    Set-RegValue Storage $DiskClass 'UpperFilters' ([string[]](@('ps5m2flt') + $uf)) MultiString | Out-Null
    Set-RegValue Storage $inst[0] 'LowerFilters' ([string[]]@('ps5nvmsi')) MultiString | Out-Null
    $scsiClass = "$CS\Control\Class\{4d36e97b-e325-11ce-bfc1-08002be10318}"
    $clf = @(@(Get-RegValue $scsiClass 'LowerFilters') | ForEach-Object { $_ } | Where-Object { $_ -and $_.Trim() -ine 'ps5nvmsi' })
    if ($clf.Count -gt 0) { Set-RegValue Storage $scsiClass 'LowerFilters' ([string[]]$clf) MultiString | Out-Null }
    elseif ($null -ne (Get-RegValue $scsiClass 'LowerFilters')) { Remove-ItemProperty -Path $scsiClass -Name 'LowerFilters' -ErrorAction SilentlyContinue }
    $msi = "$($inst[0])\Device Parameters\Interrupt Management\MessageSignaledInterruptProperties"
    Set-RegValue Storage $msi 'MSISupported' 1 DWord | Out-Null; Set-RegValue Storage $msi 'MessageNumberLimit' 1 DWord | Out-Null
    $script:RebootNeeded = $true
  }
  Guard = { if ((Get-BootDiskIsSandisk) -and $Mode -eq 'Uninstall') { throw 'refusing: Windows runs from the SanDisk; removing the storage filters would make it unbootable (0x7B)' } }
}
$Comp.Cmos = @{ Default = $true; Phase = 2   # ps5cmos v1.5 (6ccae2fb): RTC compatibility for the CPUID SDK (3DMark SystemInfo)
  Detect = { [ordered]@{ ServiceSystemStart = ((Get-RegValue "$CS\Services\ps5cmos" 'Start') -eq 1 -and (Get-RegValue "$CS\Services\ps5cmos" 'Type') -eq 1)
                         FileCurrent = Test-FileHashIs "$env:SystemRoot\System32\drivers\ps5cmos.sys" (Get-PayloadEntry 'drivers/ps5cmos/ps5cmos.sys').sha256
                         NoCpuz165Stub = -not ((Get-RegValue "$CS\Services\cpuz165" 'ImagePath') -match 'ps5-blocked|ps5-work\\cmos') } }
  Install = {
    if (Install-PayloadFile Cmos 'drivers/ps5cmos/ps5cmos.sys' "$env:SystemRoot\System32\drivers\ps5cmos.sys") { $script:RebootNeeded = $true }
    $exists = (Invoke-Tool sc.exe @('query', 'ps5cmos'))[0] -eq 0
    if ($PSCmdlet.ShouldProcess('ps5cmos', 'service system start')) {
      if ($exists) { Invoke-Tool sc.exe @('config', 'ps5cmos', 'type=', 'kernel', 'start=', 'system', 'error=', 'normal', 'binPath=', 'System32\drivers\ps5cmos.sys') | Out-Null }
      else { Invoke-Tool sc.exe @('create', 'ps5cmos', 'type=', 'kernel', 'start=', 'system', 'error=', 'normal', 'binPath=', 'System32\drivers\ps5cmos.sys', 'DisplayName=', '"PS5 RTC compatibility"') | Out-Null
             Add-Journal ([ordered]@{ c = 'Cmos'; t = 'service'; name = 'ps5cmos' }); $script:RebootNeeded = $true } }
    $qc = Invoke-Tool sc.exe @('qc', 'cpuz165')
    if ($qc[0] -eq 0 -and $qc[1] -match 'ps5-blocked|ps5-work\\cmos' -and $PSCmdlet.ShouldProcess('cpuz165', 'remove old stub service')) {
      Invoke-Tool sc.exe @('sdset', 'cpuz165', 'D:(A;;CCLCSWRPWPDTLOCRRC;;;SY)(A;;CCDCLCSWRPWPDTLOCRSDRCWDWO;;;BA)') | Out-Null
      Invoke-Tool sc.exe @('delete', 'cpuz165') | Out-Null; Add-Journal ([ordered]@{ c = 'Cmos'; t = 'removedservice'; name = 'cpuz165'; qc = $qc[1] }) }
  }
}
$Comp.Tpm = @{ Default = $true; Phase = 2   # software TPM 2.0 behind the firmware's TPM2/CRB table: ps5tpm.sys (boot/System Bus Extender) + Ps5TpmService (auto/Event Log)
  Detect = { $acpi = @(Get-PciDevice 'ACPI\MSFT0101*').Count -gt 0
             [ordered]@{ DriverCurrent = (-not $acpi) -or (Test-FileHashIs "$env:SystemRoot\System32\drivers\ps5tpm.sys" (Get-PayloadEntry 'drivers/ps5tpm/ps5tpm.sys').sha256)
                         ServiceCurrent = (-not $acpi) -or (Test-FileHashIs "$env:SystemRoot\System32\ps5tpmd.exe" (Get-PayloadEntry 'drivers/ps5tpm/ps5tpmd.exe').sha256)
                         DriverService = (-not $acpi) -or ((Get-RegValue "$CS\Services\ps5tpm" 'Type') -eq 1 -and (Get-RegValue "$CS\Services\ps5tpm" 'Start') -eq 0 -and (Get-RegValue "$CS\Services\ps5tpm" 'Group') -eq 'System Bus Extender')
                         TpmService = (-not $acpi) -or ((Get-RegValue "$CS\Services\Ps5TpmService" 'Type') -eq 0x10 -and (Get-RegValue "$CS\Services\Ps5TpmService" 'Start') -eq 2 -and (Get-RegValue "$CS\Services\Ps5TpmService" 'Group') -eq 'Event Log') } }
  Install = {
    if (@(Get-PciDevice 'ACPI\MSFT0101*').Count -eq 0) { Log '  the firmware publishes no TPM 2.0 device - software TPM not needed'; return }
    if (Install-PayloadFile Tpm 'drivers/ps5tpm/ps5tpm.sys' "$env:SystemRoot\System32\drivers\ps5tpm.sys") { $script:RebootNeeded = $true }
    if (Install-PayloadFile Tpm 'drivers/ps5tpm/ps5tpmd.exe' "$env:SystemRoot\System32\ps5tpmd.exe") { $script:RebootNeeded = $true }
    foreach ($s in @(@('ps5tpm', 'kernel', 'boot', 'System Bus Extender', 'System32\drivers\ps5tpm.sys', 'PS5 software TPM 2.0 driver'),
                     @('Ps5TpmService', 'own', 'auto', 'Event Log', "$env:SystemRoot\System32\ps5tpmd.exe", 'PS5 software TPM 2.0 service'))) {
      if (-not $PSCmdlet.ShouldProcess($s[0], "service $($s[1]) $($s[2]) ($($s[3]))")) { continue }
      if ((Invoke-Tool sc.exe @('query', $s[0]))[0] -eq 0) { Invoke-Tool sc.exe @('config', $s[0], 'type=', $s[1], 'start=', $s[2], 'group=', $s[3], 'binPath=', $s[4]) | Out-Null }
      else { Invoke-Tool sc.exe @('create', $s[0], 'type=', $s[1], 'start=', $s[2], 'group=', $s[3], 'binPath=', $s[4], 'DisplayName=', "`"$($s[5])`"") | Out-Null
             Add-Journal ([ordered]@{ c = 'Tpm'; t = 'service'; name = $s[0] }); $script:RebootNeeded = $true } }
    if ($PSCmdlet.ShouldProcess('Ps5TpmService', 'failure recovery')) {
      Invoke-Tool sc.exe @('failure', 'Ps5TpmService', 'reset=', '60', 'actions=', 'restart/1000/restart/2000/restart/5000') | Out-Null }
  }
}
$Comp.Names = @{ Default = $true; Phase = 2   # "AMD Oberon (PS5 Custom GPU)" / "AMD Viola (PS5 Pro Custom GPU)" + generic EDID monitor/TV names (set-hw-names.ps1)
  Detect = {
    $d = @(Get-PciDevice 'PCI\VEN_1002&DEV_13*' | Where-Object { $_.InstanceId -match 'DEV_13(FC|FE|DB|DC|DA|F9|FA|FB)' })
    $exp = if ($d.Count -eq 1 -and $d[0].InstanceId -match 'DEV_13(DA|DC)') { 'AMD Viola (PS5 Pro Custom GPU)' } else { 'AMD Oberon (PS5 Custom GPU)' }
    $monOk = $true
    $dispRoot = "$CS\Enum\DISPLAY"
    if (Test-Path -LiteralPath $dispRoot) {
      foreach ($hw in @(Get-ChildItem -LiteralPath $dispRoot -ErrorAction SilentlyContinue)) {
        foreach ($inst in @(Get-ChildItem -LiteralPath $hw.PSPath -ErrorAction SilentlyContinue)) {
          $edid = Get-RegValue "$($inst.PSPath)\Device Parameters" 'EDID'
          if ($edid -isnot [byte[]] -or $edid.Length -lt 128) { continue }
          $mDrv = Get-RegValue $inst.PSPath 'Driver'
          $mCls = if ($mDrv) { "$CS\Control\Class\$mDrv" } else { '' }
          $infP = if ($mCls -and (Test-Path -LiteralPath $mCls)) { [string](Get-RegValue $mCls 'InfPath') } else { '' }
          if ($infP -and $infP -ine 'monitor.inf' -and -not (Test-Path 'HKLM:\SOFTWARE\PS5Names\OrigMonitors')) { continue }
          $fn = [string](Get-RegValue $inst.PSPath 'FriendlyName')
          $dd = if ($mCls -and (Test-Path -LiteralPath $mCls)) { [string](Get-RegValue $mCls 'DriverDesc') } else { $fn }
          if ([string]::IsNullOrWhiteSpace($fn) -or $fn -match '^(?i)(@monitor\.inf|Generic\b)' -or $dd -ne $fn) { $monOk = $false; break }
        }
        if (-not $monOk) { break }
      }
    }
    [ordered]@{
      ScriptCurrent = Test-FileHashIs 'C:\ps5-work\set-hw-names.ps1' (Get-PayloadEntry 'scripts/set-hw-names.ps1').sha256
      GpuName       = ($d.Count -eq 1 -and (Get-RegValue "$CS\Enum\$($d[0].InstanceId)" 'FriendlyName') -eq $exp)
      MonitorNames  = $monOk
    }
  }
  Install = {
    $s = Install-PayloadFile Names 'scripts/set-hw-names.ps1' 'C:\ps5-work\set-hw-names.ps1'
    $det = & $Comp.Names.Detect
    if (-not $s -and $det.GpuName -and $det.MonitorNames) { return }
    $g = @(Get-PciDevice 'PCI\VEN_1002&DEV_13*' | Where-Object { $_.InstanceId -match 'DEV_13(FC|FE|DB|DC|DA|F9|FA|FB)' })
    if (-not $g.Count -or -not (Get-RegValue "$CS\Enum\$($g[0].InstanceId)" 'Driver')) { Log '  GPU has no driver key yet - names follow on the next run (PSW-BootConfirm does not rename)'; return }
    if ($PSCmdlet.ShouldProcess('GPU and monitor names', 'set-hw-names apply')) {
      $o = & powershell.exe -NoProfile -ExecutionPolicy Bypass -File C:\ps5-work\set-hw-names.ps1 -Mode apply 2>&1
      Log "  set-hw-names: exit $LASTEXITCODE $(($o | Select-Object -Last 2) -join ' | ')"
      if ($LASTEXITCODE -eq 0) { Add-Journal ([ordered]@{ c = 'Names'; t = 'script'; file = 'C:\ps5-work\set-hw-names.ps1'; args = @('-Mode', 'revert') }) } }
  }
}
$Comp.System = @{ Default = $true; Phase = 2   # CrashControl (A1), PnP boot wait (R22), no driver replacement by Windows Update (R26), generic RAM/MMCSS gaming headroom (v1.3.2)
  Detect = { $mm = 'HKLM:\SOFTWARE\Microsoft\Windows NT\CurrentVersion\Multimedia\SystemProfile'
             [ordered]@{ AutoReboot0 = (Get-RegValue "$CS\Control\CrashControl" 'AutoReboot') -eq 0
                         KernelDump = (Get-RegValue "$CS\Control\CrashControl" 'CrashDumpEnabled') -eq 2
                         BootPartitionWait = (Get-RegValue "$CS\Control\PnP" 'PollBootPartitionTimeout') -eq 0x1d4c0
                         NoWuDrivers = (Get-RegValue 'HKLM:\SOFTWARE\Policies\Microsoft\Windows\WindowsUpdate' 'ExcludeWUDriversInQualityUpdate') -eq 1
                         SysMainOff = (Get-RegValue "$CS\Services\SysMain" 'Start') -eq 4
                         EnableSuperfetch0 = (Get-RegValue "$CS\Control\Session Manager\Memory Management\PrefetchParameters" 'EnableSuperfetch') -eq 0
                         MMAgentOff = $(if ($CS -match '^HKLM:') { try { $ma = Get-MMAgent -ErrorAction Stop; (-not $ma.MemoryCompression) -and (-not $ma.PageCombining) -and (-not $ma.ApplicationLaunchPrefetching) -and (-not $ma.ApplicationPreLaunch) -and (-not $ma.OperationAPI) } catch { $true } } else { $true })
                         EdgeBgOff = (Get-RegValue 'HKLM:\SOFTWARE\Policies\Microsoft\Edge' 'BackgroundModeEnabled') -eq 0
                         GameMmcss = (Get-RegValue $mm 'SystemResponsiveness') -eq 0
                         FgPrio = (Get-RegValue "$CS\Control\PriorityControl" 'Win32PrioritySeparation') -eq 0x26
                         GlobalTimer = (Get-RegValue "$CS\Control\Session Manager\kernel" 'GlobalTimerResolutionRequests') -eq 1
                         GameDvrOff = (Get-RegValue 'HKLM:\SOFTWARE\Policies\Microsoft\Windows\GameDVR' 'AllowGameDVR') -eq 0 } }
  Install = {
    foreach ($kv in @(@('AutoReboot', 0), @('DisplayParameters', 1), @('CrashDumpEnabled', 2))) { Set-RegValue System "$CS\Control\CrashControl" $kv[0] $kv[1] DWord | Out-Null }
    Set-RegValue System "$CS\Control\PnP" 'PollBootPartitionTimeout' 0x1d4c0 DWord | Out-Null
    Set-RegValue System 'HKLM:\SOFTWARE\Policies\Microsoft\Windows\WindowsUpdate' 'ExcludeWUDriversInQualityUpdate' 1 DWord | Out-Null
    Set-RegValue System 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\DriverSearching' 'SearchOrderConfig' 0 DWord | Out-Null
    # v1.3.4: disable MemoryCompression + SysMain (OperationAPI + EnableSuperfetch=0 + SysMain\Start=4 AFTER Disable-MMAgent so MMAgent cannot revert it to 2)
    if ($PSCmdlet.ShouldProcess('MMAgent', 'disable MemoryCompression, PageCombining, Prefetching, PreLaunch, OperationAPI')) {
      foreach ($mmSw in @('MemoryCompression','PageCombining','ApplicationLaunchPrefetching','ApplicationPreLaunch','OperationAPI')) {
        try { $mmP = @{ $mmSw = $true; ErrorAction = 'SilentlyContinue' }; Disable-MMAgent @mmP } catch { }
      }
    }
    Set-RegValue System "$CS\Control\Session Manager\Memory Management\PrefetchParameters" 'EnableSuperfetch' 0 DWord | Out-Null
    if (Test-Path "$CS\Services\SysMain") {
      Set-RegValue System "$CS\Services\SysMain" 'Start' 4 DWord | Out-Null
      if (-not $FromSetupComplete -and $PSCmdlet.ShouldProcess('SysMain', 'stop SysMain service')) {
        try { Set-Service -Name 'SysMain' -StartupType Disabled -ErrorAction SilentlyContinue } catch { }
        try { & sc.exe stop SysMain 2>$null | Out-Null } catch { }
      }
    }
    # v1.4 (#148): free-space-aware unified-memory pagefile across both NVMe and USB SSDs (prevents DX12 commit exhaustion in heavy open-world games)
    if ($PSCmdlet.ShouldProcess('PagingFiles', 'configure headroom-aware C:\pagefile.sys')) {
      try {
        $pswReg = 'HKLM:\SOFTWARE\PSWloader'
        $pfDone = ((Get-ItemProperty -Path $pswReg -Name 'PagefileConfigured' -ErrorAction SilentlyContinue).PagefileConfigured -eq 1)
        $mmKey = "$CS\Control\Session Manager\Memory Management"
        $curCfg = ([string]((Get-ItemProperty -Path $mmKey -Name 'PagingFiles' -ErrorAction SilentlyContinue).PagingFiles -join ' ')).Trim()
        $pfUserSet = $pfDone -or (-not [string]::IsNullOrWhiteSpace($curCfg))
        if ($pfUserSet) {
          if (-not $pfDone) {
            if (-not (Test-Path $pswReg)) { New-Item -Path $pswReg -Force -ErrorAction SilentlyContinue | Out-Null }
            Set-ItemProperty -Path $pswReg -Name 'PagefileConfigured' -Value 1 -Type DWord -Force -ErrorAction SilentlyContinue
          }
          Log "  preserved existing pagefile configuration: $curCfg"
        } else {
          $volC = Get-Volume -DriveLetter C -ErrorAction SilentlyContinue
          if ($volC) {
            $curPfBytes = try { if ([IO.File]::Exists('C:\pagefile.sys')) { ([IO.FileInfo]'C:\pagefile.sys').Length } else { [int64]0 } } catch { [int64]0 }
            $headroomBytes = [int64]$volC.SizeRemaining + $curPfBytes
            $partC = Get-Partition -DriveLetter C -ErrorAction SilentlyContinue
            $diskC = if ($partC) { Get-PhysicalDisk -ErrorAction SilentlyContinue | Where-Object { $_.DeviceId -eq [string]$partC.DiskNumber } | Select-Object -First 1 } else { $null }
            $pfSpec = if ($headroomBytes -ge 56GB) { 'C:\pagefile.sys 16384 32768' }
                      elseif ($headroomBytes -ge 28GB) { 'C:\pagefile.sys 8192 20480' }
                      elseif ($headroomBytes -ge 16GB) { 'C:\pagefile.sys 4096 12288' }
                      else { '' }
            if ($pfSpec) {
              New-ItemProperty -Path $mmKey -Name 'PagingFiles' -PropertyType MultiString -Value @($pfSpec) -Force | Out-Null
              if (-not (Test-Path $pswReg)) { New-Item -Path $pswReg -Force -ErrorAction SilentlyContinue | Out-Null }
              Set-ItemProperty -Path $pswReg -Name 'PagefileConfigured' -Value 1 -Type DWord -Force -ErrorAction SilentlyContinue
              Log "  configured dynamic pagefile: $pfSpec (headroom=$([math]::Round($headroomBytes/1GB,1)) GB, BusType=$(if ($diskC) { $diskC.BusType } else { 'unknown' }))"
            }
          }
        }
      } catch { }
    }
    foreach ($kv in @(@('StartupBoostEnabled', 0), @('BackgroundModeEnabled', 0))) { Set-RegValue System 'HKLM:\SOFTWARE\Policies\Microsoft\Edge' $kv[0] $kv[1] DWord | Out-Null }
    $mm = 'HKLM:\SOFTWARE\Microsoft\Windows NT\CurrentVersion\Multimedia\SystemProfile'
    Set-RegValue System $mm 'SystemResponsiveness' 0 DWord | Out-Null
    Set-RegValue System $mm 'NetworkThrottlingIndex' (-1) DWord | Out-Null
    $mmg = "$mm\Tasks\Games"
    Set-RegValue System $mmg 'GPU Priority' 8 DWord | Out-Null
    Set-RegValue System $mmg 'Priority' 6 DWord | Out-Null
    Set-RegValue System $mmg 'Scheduling Category' 'High' String | Out-Null
    Set-RegValue System $mmg 'SFIO Priority' 'High' String | Out-Null
    # v1.3.3 (PCVR / VR): real-time MMCSS scheduling for VR compositors (SteamVR/OpenXR) and VR spatial audio
    foreach ($tSpec in @(@('Pro Audio', 8, 6), @('DisplayPostProcessing', 8, 8))) {
      $tk = "$mm\Tasks\$($tSpec[0])"
      Set-RegValue System $tk 'GPU Priority' $tSpec[1] DWord | Out-Null
      Set-RegValue System $tk 'Priority' $tSpec[2] DWord | Out-Null
      Set-RegValue System $tk 'Scheduling Category' 'High' String | Out-Null
      Set-RegValue System $tk 'SFIO Priority' 'High' String | Out-Null
    }
    # v1.3.3: keep DWM MPO enabled - OverlayTestMode=5 triggers a DWM 0x889800b2 crash loop (GPU Code 43 -> WARP fallback)
    # in DX12 fullscreen/borderless games (e.g. Overwatch) on both 4 GiB and 6 GiB VRAM. Clear stale OverlayTestMode=5 if set.
    if ((Get-RegValue 'HKLM:\SOFTWARE\Microsoft\Windows\Dwm' 'OverlayTestMode') -eq 5 -and $PSCmdlet.ShouldProcess('OverlayTestMode', 'remove DWM MPO override')) {
      Remove-ItemProperty -Path 'HKLM:\SOFTWARE\Microsoft\Windows\Dwm' -Name 'OverlayTestMode' -ErrorAction SilentlyContinue }
    # v1.3.3 / v1.3.4-r9 (PCVR / VR): register active DriverStore Vulkan ICDs (x64 + WoW64) + COM/MediaFoundation H.264 encoder MFT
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
        if (Test-Path 'HKLM:\SOFTWARE\Khronos\Vulkan\Drivers') {
          (Get-Item 'HKLM:\SOFTWARE\Khronos\Vulkan\Drivers').Property | Where-Object { $_ -match '(?i)(ps5gpu|bc250kmd)\.inf' -and $_ -ne $vk64 } | ForEach-Object { Remove-ItemProperty -Path 'HKLM:\SOFTWARE\Khronos\Vulkan\Drivers' -Name $_ -Force -ErrorAction SilentlyContinue }
        }
        Set-RegValue System 'HKLM:\SOFTWARE\Khronos\Vulkan\Drivers' $vk64 0 DWord | Out-Null
        $dsRoot = Split-Path (Split-Path $vk64 -Parent) -Parent
        $mft64 = Join-Path $dsRoot 'mft\amdgpu_wddm_mft_h264.dll'
        # Expose ADL + minimal AGS DX11 fallback shim atomically in System32/SysWOW64 so games reading
        # RadeonSoftwareVersion via amd_ags_x64.dll -> agsInitialize() do not report "0.0.0", while
        # agsDriverExtensionsDX11_CreateDevice() falls back cleanly to D3D11CreateDevice (#75).
        foreach ($pair in @(
          @{ DstDir = "$env:SystemRoot\System32"; AdlSrc = (Join-Path $dsRoot 'adl\atiadlxx.dll'); AdlName = 'atiadlxx.dll'; DxxName = 'atidxx64.dll' },
          @{ DstDir = "$env:SystemRoot\SysWOW64"; AdlSrc = (Join-Path $dsRoot 'wow64\adl\atiadlxy.dll'); AdlName = 'atiadlxy.dll'; DxxName = 'atidxx32.dll' }
        )) {
          $adlDst = Join-Path $pair.DstDir $pair.AdlName
          $dxxDst = Join-Path $pair.DstDir $pair.DxxName
          $dxxSrc = @((Join-Path $Payload "drivers\ps5ags\$($pair.DxxName)"), (Join-Path $Data "drivers\ps5ags\$($pair.DxxName)")) | Where-Object { $_ -and (Test-Path -LiteralPath $_) } | Select-Object -First 1
          $dxxOk = $false
          if ($dxxSrc) {
            $dxxStage = Join-Path $Data "drivers\ps5ags\$($pair.DxxName)"
            if ($dxxSrc -ne $dxxStage) {
              New-Item -ItemType Directory -Force -Path (Split-Path $dxxStage -Parent) -ErrorAction SilentlyContinue | Out-Null
              Copy-Item -LiteralPath $dxxSrc -Destination $dxxStage -Force -ErrorAction SilentlyContinue
            }
            $dxxCurCo = if (Test-Path -LiteralPath $dxxDst) { [string](Get-Item -LiteralPath $dxxDst -ErrorAction SilentlyContinue).VersionInfo.CompanyName } else { '' }
            if (-not (Test-Path -LiteralPath $dxxDst) -or $dxxCurCo -eq 'PSWloader') {
              Copy-Item -LiteralPath $dxxSrc -Destination $dxxDst -Force -ErrorAction SilentlyContinue
            }
          }
          if (Test-Path -LiteralPath $dxxDst) {
            $dxxOk = ($true)
          }
          if ($dxxOk -and (Test-Path -LiteralPath $pair.AdlSrc)) {
            $adlCurFv = if (Test-Path -LiteralPath $adlDst) { [string](Get-Item -LiteralPath $adlDst -ErrorAction SilentlyContinue).VersionInfo.FileVersion } else { '' }
            if (-not (Test-Path -LiteralPath $adlDst) -or $adlCurFv -match '^(0|40)\.7\.216\.') {
              Copy-Item -LiteralPath $pair.AdlSrc -Destination $adlDst -Force -ErrorAction SilentlyContinue
            }
          } elseif (Test-Path -LiteralPath $adlDst) {
            $fv = [string](Get-Item -LiteralPath $adlDst -ErrorAction SilentlyContinue).VersionInfo.FileVersion
            if ($fv -match '^(0|40)\.7\.216\.') { Remove-Item -LiteralPath $adlDst -Force -ErrorAction SilentlyContinue }
          }
        }
      }
      if (-not ($mft64 -and (Test-Path $mft64))) {
        $mftCand = @(Get-ChildItem "$env:SystemRoot\System32\DriverStore\FileRepository\ps5gpu.inf_*\mft\amdgpu_wddm_mft_h264.dll" -ErrorAction SilentlyContinue | Sort-Object LastWriteTime -Descending) | Select-Object -First 1
        if ($mftCand) { $mft64 = $mftCand.FullName }
      }
      # v1.3.4-r9: amdgpu_wddm_mft_h264.dll deliberately exports no DllRegisterServer (regsvr32 fails silently).
      # Register COM InprocServer32 + Media Foundation Route A directly from its exported Bc250BuildMftRegistration.
      if ($mft64 -and (Test-Path $mft64) -and $PSCmdlet.ShouldProcess($mft64, 'register BC-250 H.264 Encoder MFT')) {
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
          Log "  registered BC-250 H.264 Encoder MFT (COM + MediaFoundation): $mft64"
        } else {
          Log "  warning: Bc250BuildMftRegistration failed for $mft64 (hr=0x$($mftHr.ToString('X8')))"
        }
      }
      # v1.3.4 (fixes #72) / v1.4.13: scrub any non-allowlisted values in bc250kmd\Parameters (and stray CuMode before StateV2 initializes)
      try {
        $kmdAllowedParamsSys = @(
          'EnableHotplugModeSet', 'CuMode', 'Ps5EdidDescriptor', 'Ps5RejectedModes',
          'Ps5IgnoreBootEdid', 'Ps5DlgMode', 'Ps5AllowHdrEdid', 'DwmUseDxvk',
          'EnableHardwarePointer', 'EnableComputeQueue', 'EnableSharedResidency',
          'EnableDpAudio', 'EnableDpAudioForceStream'
        )
        $kmdParamSys = 'HKLM:\SYSTEM\CurrentControlSet\Services\bc250kmd\Parameters'
        if (Test-Path -LiteralPath $kmdParamSys) {
          $kpSys = Get-Item -LiteralPath $kmdParamSys -ErrorAction SilentlyContinue
          if ($kpSys) {
            foreach ($vn in @($kpSys.GetValueNames())) {
              if ($vn -and ($kmdAllowedParamsSys -notcontains $vn)) {
                Remove-ItemProperty -LiteralPath $kmdParamSys -Name $vn -Force -ErrorAction SilentlyContinue
                Log "  scrubbed forbidden bc250kmd\Parameters value: $vn"
              }
            }
          }
        }
      } catch { }
      $sv2Act = [string](Get-ItemProperty 'HKLM:\SYSTEM\CurrentControlSet\Services\bc250kmd\SharedState\StateV2' -Name Active -ErrorAction SilentlyContinue).Active
      if (-not $sv2Act) {
        Remove-ItemProperty -Path 'HKLM:\SYSTEM\CurrentControlSet\Services\bc250kmd\Parameters' -Name 'CuMode' -ErrorAction SilentlyContinue
      }
      if ($vk32 -and (Test-Path $vk32)) {
        if (Test-Path 'HKLM:\SOFTWARE\WOW6432Node\Khronos\Vulkan\Drivers') {
          (Get-Item 'HKLM:\SOFTWARE\WOW6432Node\Khronos\Vulkan\Drivers').Property | Where-Object { $_ -match '(?i)(ps5gpu|bc250kmd)\.inf' -and $_ -ne $vk32 } | ForEach-Object { Remove-ItemProperty -Path 'HKLM:\SOFTWARE\WOW6432Node\Khronos\Vulkan\Drivers' -Name $_ -Force -ErrorAction SilentlyContinue }
        }
        Set-RegValue System 'HKLM:\SOFTWARE\WOW6432Node\Khronos\Vulkan\Drivers' $vk32 0 DWord | Out-Null
      }
      # Ensure latest AMD Software: Adrenalin identity is exposed across Class, Video, and HKLM\SOFTWARE\AMD\CN
      $amdVer = ''; $amdRelVer = ''
      try {
        $vj = Get-Content (Join-Path $Payload 'version.json') -Raw -ErrorAction Stop | ConvertFrom-Json
        if ($vj.amdAdrenalinVersion) { $amdVer = [string]$vj.amdAdrenalinVersion }
        if ($vj.amdReleaseVersion) { $amdRelVer = [string]$vj.amdReleaseVersion }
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
            Set-RegValue System $_.PSPath 'RadeonSoftwareVersion' $amdVer String | Out-Null
            Set-RegValue System $_.PSPath 'Catalyst_Version' $amdVer String | Out-Null
            Set-RegValue System $_.PSPath 'RadeonSoftwareEdition' $amdEd String | Out-Null
            if ($amdRelVer) { Set-RegValue System $_.PSPath 'ReleaseVersion' $amdRelVer String | Out-Null }
          }
        }
        Get-ChildItem 'HKLM:\SYSTEM\CurrentControlSet\Control\Video' -ErrorAction SilentlyContinue | ForEach-Object {
          $vp = Join-Path $_.PSPath '0000'
          if (Test-Path $vp) {
            $vpp = Get-ItemProperty $vp -ErrorAction SilentlyContinue
            if ($vpp -and ([string]$vpp.MatchingDeviceId -match 'VEN_1002' -or [string]$vpp.DriverDesc -match 'Oberon|Viola|BC-250|amdgpu-wddm')) {
              Set-RegValue System $vp 'RadeonSoftwareVersion' $amdVer String | Out-Null
              Set-RegValue System $vp 'Catalyst_Version' $amdVer String | Out-Null
              Set-RegValue System $vp 'RadeonSoftwareEdition' $amdEd String | Out-Null
              if ($amdRelVer) { Set-RegValue System $vp 'ReleaseVersion' $amdRelVer String | Out-Null }
            }
          }
        }
        foreach ($cnKey in @('HKLM:\SOFTWARE\AMD\CN', 'HKLM:\SOFTWARE\WOW6432Node\AMD\CN')) {
          Set-RegValue System $cnKey 'RadeonSoftwareVersion' $amdVer String | Out-Null
          if ($amdRelVer) { Set-RegValue System $cnKey 'ReleaseVersion' $amdRelVer String | Out-Null }
          $cnDrvVer = if ($amdRelVer) { $amdRelVer } else { $kmdVerStr }
          if ($cnDrvVer) { Set-RegValue System $cnKey 'DriverVersion' $cnDrvVer String | Out-Null }
        }
      }
    } catch { }
    # v1.3.3 (PCVR / VR): disable USB Selective Suspend globally & on root hubs for wired PCVR (Quest Link, PSVR2 PC, Index/Vive)
    Set-RegValue System "$CS\Services\USB" 'DisableSelectiveSuspend' 1 DWord | Out-Null
    try {
      powercfg /setacvalueindex scheme_current 2a737441-1930-4402-8d77-b2bebba308a3 48e6b7a6-50f5-4782-a5d4-53bb8f07e226 0 2>$null | Out-Null
      powercfg /setdcvalueindex scheme_current 2a737441-1930-4402-8d77-b2bebba308a3 48e6b7a6-50f5-4782-a5d4-53bb8f07e226 0 2>$null | Out-Null
      powercfg /setactive scheme_current 2>$null | Out-Null
      Get-ChildItem "$CS\Enum\USB" -ErrorAction SilentlyContinue | ForEach-Object {
        Get-ChildItem $_.PSPath -ErrorAction SilentlyContinue | ForEach-Object {
          $dp = Join-Path $_.PSPath 'Device Parameters'
          if (Test-Path $dp) {
            Set-ItemProperty -Path $dp -Name 'EnhancedPowerManagementEnabled' -Value 0 -Type DWord -ErrorAction SilentlyContinue
            Set-ItemProperty -Path $dp -Name 'AllowIdleIrpInD3' -Value 0 -Type DWord -ErrorAction SilentlyContinue
          }
        }
      }
    } catch { }
    # v1.3.3 (PCVR / VR): low-latency wireless/wired streaming (Virtual Desktop, Steam Link, ALVR) - disable EEE & NIC power saving
    try {
      Get-NetAdapter -Physical -ErrorAction SilentlyContinue | ForEach-Object {
        foreach ($prop in @('EEE', '*EEE', 'EnergyEfficientEthernet', 'PowerSavingMode', 'GreenEthernet', 'UltraLowPowerMode')) {
          Set-NetAdapterAdvancedProperty -Name $_.Name -RegistryKeyword $prop -RegistryValue 0 -NoRestart -ErrorAction SilentlyContinue
        }
      }
    } catch { }
    # v1.3.3 (PCVR / VR): safe Defender exclusions for standard PCVR runtime directories (zero frame-pacing stalls)
    try {
      foreach ($vrDir in @('C:\Program Files (x86)\Steam\steamapps\common\SteamVR', 'C:\Program Files\Oculus', 'C:\Program Files\Virtual Desktop Streamer', 'C:\Program Files\ALVR')) {
        if (Test-Path $vrDir) { Add-MpPreference -ExclusionPath $vrDir -ErrorAction SilentlyContinue }
      }
    } catch { }
    # v1.3.2/v1.3.3: maximize foreground game CPU responsiveness & eliminate Win11 24H2 timer/GameDVR/PowerThrottling/Telemetry/NTFS/P2P overhead
    Set-RegValue System "$CS\Control\PriorityControl" 'Win32PrioritySeparation' 0x26 DWord | Out-Null
    Set-RegValue System "$CS\Control\Session Manager\kernel" 'GlobalTimerResolutionRequests' 1 DWord | Out-Null
    Set-RegValue System "$CS\Control\Session Manager\Memory Management" 'DisablePagingExecutive' 0 DWord | Out-Null
    Set-RegValue System "$CS\Control\Power\PowerThrottling" 'PowerThrottlingOff' 1 DWord | Out-Null
    Set-RegValue System 'HKLM:\SOFTWARE\Policies\Microsoft\Windows\GameDVR' 'AllowGameDVR' 0 DWord | Out-Null
    Set-RegValue System 'HKLM:\SOFTWARE\Policies\Microsoft\Windows\DeliveryOptimization' 'DODownloadMode' 0 DWord | Out-Null
    # rev1: keep full UAC prompts ON without the Secure Desktop SwitchDesktop(Winlogon) dimming, which freezes
    # DWM/bc250kmd when Windows Security (Defender) elevates to add an exclusion.
    Set-RegValue System 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Policies\System' 'PromptOnSecureDesktop' 0 DWord | Out-Null
    try {
      & fsutil.exe behavior set DisableLastAccess 1 2>$null | Out-Null
      & fsutil.exe behavior set Disable8dot3 1 2>$null | Out-Null
      & bcdedit.exe /set '{current}' tscsyncpolicy Enhanced 2>$null | Out-Null
      & powercfg.exe /setacvalueindex SCHEME_CURRENT SUB_NONE f15576e8-98b7-4186-b944-eafa664402d9 0 2>$null | Out-Null
      & powercfg.exe /setdcvalueindex SCHEME_CURRENT SUB_NONE f15576e8-98b7-4186-b944-eafa664402d9 0 2>$null | Out-Null
      & powercfg.exe /setactive SCHEME_CURRENT 2>$null | Out-Null
    } catch { }
    if (Test-Path "$CS\Services\DiagTrack") {
      Set-RegValue System "$CS\Services\DiagTrack" 'Start' 4 DWord | Out-Null
      # rev1: never block SetupComplete ("Please wait") on a service stop - Start=4 takes effect at the next boot anyway
      if (-not $FromSetupComplete -and $PSCmdlet.ShouldProcess('DiagTrack', 'stop telemetry service')) { try { & sc.exe stop DiagTrack 2>$null | Out-Null } catch { } }
    }
  }
}
$script:PowerAliasMap = @{
  'STANDBYIDLE'     = '29f6c1db-86da-48c5-9fdb-f2b67b1f44da'
  'VIDEOIDLE'       = '3c0bc021-c8a8-4e07-a973-6b14cbcb2b7e'
  'HIBERNATEIDLE'   = '9d7815a6-7ee4-497e-8888-515a05f02364'
  'DISKIDLE'        = '6738e2c4-e8a5-4a42-b16a-e040e769756e'
  'PROCTHROTTLEMIN' = '893dee8e-2bef-41e0-89c6-b55d0929964c'
  'CPMINCORES'      = '0cc5b647-c1df-4637-891a-dec35c318583'
}
$script:PowerSchemeCache = $null
function Get-PowerSchemeMap {   # v1.4.12: one bulk powercfg /q SCHEME_CURRENT instead of ~57 separate subprocesses (saves 1-3 min on USB BOT)
  if ($null -ne $script:PowerSchemeCache) { return $script:PowerSchemeCache }
  $map = @{}
  try {
    $raw = (Invoke-Tool powercfg.exe @('/q', 'SCHEME_CURRENT') 45)[1]
    if ($raw) {
      $curGuid = $null; $vals = New-Object System.Collections.Generic.List[int]
      foreach ($line in ($raw -split "`r?`n")) {
        $gm = [regex]::Match($line, '\b([0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12})\b')
        if ($gm.Success) {
          if ($curGuid -and $vals.Count -ge 2) { $map[$curGuid] = @($vals[$vals.Count - 2], $vals[$vals.Count - 1]) }
          $curGuid = $gm.Groups[1].Value.ToLowerInvariant()
          $vals.Clear()
          continue
        }
        $hm = [regex]::Match($line, '0x[0-9a-fA-F]{8}')
        if ($curGuid -and $hm.Success) {
          $vals.Add([Convert]::ToInt32($hm.Value, 16))
        }
      }
      if ($curGuid -and $vals.Count -ge 2) { $map[$curGuid] = @($vals[$vals.Count - 2], $vals[$vals.Count - 1]) }
    }
  } catch { }
  $script:PowerSchemeCache = $map
  return $map
}
function Get-PowerValue([string]$Sub, [string]$Setting) {   # last two hex values of powercfg /q = AC, DC (language independent)
  $key = if ($script:PowerAliasMap.ContainsKey($Setting.ToUpperInvariant())) { $script:PowerAliasMap[$Setting.ToUpperInvariant()] } else { $Setting.ToLowerInvariant() }
  $map = Get-PowerSchemeMap
  if ($map.ContainsKey($key)) { return , @($map[$key]) }
  $h = [regex]::Matches(((Invoke-Tool powercfg.exe @('/q', 'SCHEME_CURRENT', $Sub, $Setting) 30)[1]), '0x[0-9a-fA-F]{8}') | Select-Object -Last 2 | ForEach-Object { [Convert]::ToInt32($_.Value, 16) }
  return , @($h) }
$UsbSub = '2a737441-1930-4402-8d77-b2bebba308a3'; $UsbLpm = 'd4e98f31-5ffe-4ce1-be31-1b38b384c009'   # v0.5.4
$PcieSub = '501a4d13-42af-4429-9fd1-a8218c268e20'; $PcieAspm = 'ee12f906-d277-404b-b6da-e5fa1a576df5'   # v1.3.2: PCIe ASPM off
$PerfBoost = 'be337238-0d82-4146-a960-4f3749d470c7'; $PerfEpp = '36687f9e-e3a5-4dbf-b1dc-15eb381c6863'  # v1.36.15: Efficient Aggressive boost + EPP=50
$PerfIncTh = '06cadf0e-64ed-448a-8927-ce7bf90eb35d'; $PerfIncTm = '4009efa7-e72d-4cba-9edf-91084ea8cbc3' # Balanced P-state ramp-up
$PerfDecTh = '12a0ab44-fe28-4fa9-b3bd-4b64f44960a6'; $PerfDecTm = 'd8edeb9b-95cf-4f95-a73c-b061973693c8' # Fast idle step-down
$NvmeIdle = 'd639518a-e56d-4345-8af2-b9f32fb26109'; $NvmeLat = 'fc95af4d-40e7-4b6d-835a-56d131dbc80e'; $NvmeNoppme = 'fc7372b6-ab2d-43ee-8797-15e9841f2cca' # v1.3.3: NVMe zero-wakeup latency
$PowerSettings = @(@('SUB_SLEEP', 'STANDBYIDLE', 0), @('SUB_VIDEO', 'VIDEOIDLE', 0), @('SUB_SLEEP', 'HIBERNATEIDLE', 0),
                   @('SUB_DISK', 'DISKIDLE', 0), @('SUB_DISK', $NvmeIdle, 0), @('SUB_DISK', $NvmeLat, 0), @('SUB_DISK', $NvmeNoppme, 0),
                   @('SUB_PROCESSOR', 'PROCTHROTTLEMIN', 5), @('SUB_PROCESSOR', 'CPMINCORES', 10),
                   @('SUB_PROCESSOR', $PerfBoost, 4), @('SUB_PROCESSOR', $PerfEpp, 50),
                   @('SUB_PROCESSOR', $PerfIncTh, 55), @('SUB_PROCESSOR', $PerfIncTm, 2),
                   @('SUB_PROCESSOR', $PerfDecTh, 25), @('SUB_PROCESSOR', $PerfDecTm, 1),
                   @($PcieSub, $PcieAspm, 0),
                   @($UsbSub, '48e6b7a6-50f5-4782-a5d4-53bb8f07e226', 0), @($UsbSub, $UsbLpm, 0))   # v0.5.4: USB suspend/LPM off; v1.3.3: true idle CPU downclocking + fast boost + PCIe ASPM off + NVMe APST off
$Comp.PowerPlan = @{ Default = $true; Phase = 2   # never sleep / screen off, hibernate + fast startup off
  Detect = { $r = [ordered]@{}; foreach ($s in $PowerSettings) { $v = Get-PowerValue $s[0] $s[1]; $r[$s[1]] = ($v.Count -eq 2 -and $v[0] -eq $s[2] -and $v[1] -eq $s[2]) }
             $hbVal = (Get-ItemProperty 'HKLM:\SYSTEM\CurrentControlSet\Control\Session Manager\Power' -Name HiberbootEnabled -ErrorAction SilentlyContinue).HiberbootEnabled
             $heVal = (Get-ItemProperty 'HKLM:\SYSTEM\CurrentControlSet\Control\Power' -Name HibernateEnabled -ErrorAction SilentlyContinue).HibernateEnabled
             $r.HibernateOff = (-not [IO.File]::Exists("$env:SystemDrive\hiberfil.sys")) -and ($hbVal -eq 0) -and ($heVal -eq 0); $r }
  Install = {
    $pmap = Get-PowerSchemeMap
    if (-not $pmap.ContainsKey($UsbLpm.ToLowerInvariant())) { Invoke-Tool powercfg.exe @('-attributes', $UsbSub, $UsbLpm, '-ATTRIB_HIDE') 30 | Out-Null }   # v0.5.4: unhide only when not already visible
    foreach ($g in 'CPMINCORES', $PerfBoost, $PerfEpp, $PerfIncTh, $PerfIncTm, $PerfDecTh, $PerfDecTm) {
      $gk = if ($script:PowerAliasMap.ContainsKey($g.ToUpperInvariant())) { $script:PowerAliasMap[$g.ToUpperInvariant()] } else { $g.ToLowerInvariant() }
      if (-not $pmap.ContainsKey($gk)) { Invoke-Tool powercfg.exe @('-attributes', 'SUB_PROCESSOR', $g, '-ATTRIB_HIDE') 30 | Out-Null } }
    foreach ($g in $NvmeIdle, $NvmeLat, $NvmeNoppme) {
      if (-not $pmap.ContainsKey($g.ToLowerInvariant())) { Invoke-Tool powercfg.exe @('-attributes', 'SUB_DISK', $g, '-ATTRIB_HIDE') 30 | Out-Null } }
    if (-not $pmap.ContainsKey($PcieAspm.ToLowerInvariant())) { Invoke-Tool powercfg.exe @('-attributes', $PcieSub, $PcieAspm, '-ATTRIB_HIDE') 30 | Out-Null }
    $powerChanged = $false
    foreach ($s in $PowerSettings) {
      if (Test-CancelRequested) { throw 'Cancelled by user' }
      $v = Get-PowerValue $s[0] $s[1]
      if ($v.Count -eq 2 -and $v[0] -eq $s[2] -and $v[1] -eq $s[2]) { continue }
      if ($PSCmdlet.ShouldProcess("power $($s[1])", "AC/DC $($s[2])")) {
        Invoke-Tool powercfg.exe @('/setacvalueindex', 'SCHEME_CURRENT', $s[0], $s[1], "$($s[2])") 30 | Out-Null
        Invoke-Tool powercfg.exe @('/setdcvalueindex', 'SCHEME_CURRENT', $s[0], $s[1], "$($s[2])") 30 | Out-Null
        $powerChanged = $true
        Add-Journal ([ordered]@{ c = 'PowerPlan'; t = 'power'; sub = $s[0]; name = $s[1]; old = $v }) } }
    if ($powerChanged) {
      Invoke-Tool powercfg.exe @('/setactive', 'SCHEME_CURRENT') 30 | Out-Null
      $script:PowerSchemeCache = $null
    }
    if (-not (& $Comp.PowerPlan.Detect).HibernateOff -and $PSCmdlet.ShouldProcess('hibernate', 'off')) {
      Invoke-Tool powercfg.exe @('/hibernate', 'off') 30 | Out-Null
      Set-ItemProperty -Path 'HKLM:\SYSTEM\CurrentControlSet\Control\Session Manager\Power' -Name HiberbootEnabled -Value 0 -Type DWord -Force -ErrorAction SilentlyContinue
      Set-ItemProperty -Path 'HKLM:\SYSTEM\CurrentControlSet\Control\Power' -Name HibernateEnabled -Value 0 -Type DWord -Force -ErrorAction SilentlyContinue
      Set-ItemProperty -Path 'HKLM:\SYSTEM\CurrentControlSet\Control\Power' -Name HibernateEnabledDefault -Value 0 -Type DWord -Force -ErrorAction SilentlyContinue
      Add-Journal ([ordered]@{ c = 'PowerPlan'; t = 'hibernate'; old = 'on' }) }
  }
}
$Comp.Thermal = @{ Default = $true; Phase = 2   # ThermalManager v1.6.7 (BAPM init + boost window in standard/oc, temperature-led fan), guard v18.3 (file name kept: thermal-guard-v17.ps1), supervisor v1.2, fan target task
  Detect = { $r = [ordered]@{}
    foreach ($f in Get-PayloadFiles Thermal) { $r[(Split-Path -Leaf $f.path)] = Test-FileHashIs "C:\ps5-work\$(Split-Path -Leaf $f.path)" $f.sha256 }
    foreach ($t in 'PSW-ThermalManager', 'PSW-ThermalGuard') { $r[$t] = [bool](Get-ScheduledTask -TaskName $t -ErrorAction SilentlyContinue) }
    $r['NoFanTargetTask'] = -not (Get-ScheduledTask -TaskName 'PSW-FanTarget' -ErrorAction SilentlyContinue)   # v0.5.9
    $tm = Get-ScheduledTask -TaskName 'PSW-ThermalManager' -ErrorAction SilentlyContinue
    $r['ManagerRestartsAfterError'] = [bool]($tm -and $tm.Settings.RestartCount -gt 0)   # v0.6.3
    $r['ManagerFastStart'] = [bool]($tm -and (@($tm.Triggers | Where-Object { $_.CimClass.CimClassName -eq 'MSFT_TaskBootTrigger' -and $_.Delay -eq 'PT5S' }).Count -gt 0) -and -not (@($tm.Triggers | Where-Object { $_.Delay -eq 'PT120S' -or $_.Delay -eq 'PT35S' }).Count))
    $r }
  Install = {
    foreach ($f in Get-PayloadFiles Thermal) { Install-PayloadFile Thermal $f.path "C:\ps5-work\$(Split-Path -Leaf $f.path)" | Out-Null }
    $ps = 'powershell.exe'; $sx = New-ScheduledTaskSettingsSet -ExecutionTimeLimit ([TimeSpan]::Zero) -MultipleInstances IgnoreNew -AllowStartIfOnBatteries -DontStopIfGoingOnBatteries
    $t = New-ScheduledTaskTrigger -AtStartup
    foreach ($o in 'PS5-FanTarget-60C', 'PS5-ThermalManager', 'PS5-TimeSpy-ThermalGuard-v17') { Remove-LegacyTask $o }
    # v0.5.9: no PSW-FanTarget task any more - ps5pwr 1.17+ runs the PS5 Linux fan curve itself, a fixed 60 C target at
    # every start only fought it (the driver refuses it while the curve runs)
    Remove-LegacyTask 'PSW-FanTarget'
    $tBoot = New-ScheduledTaskTrigger -AtStartup; $tBoot.Delay = 'PT5S'
    $tLogon = New-ScheduledTaskTrigger -AtLogOn
    # v0.6.3: a ThermalManager that ends with an error is started again after a minute (it used to stay away until the next sign-in)
    $sxm = New-ScheduledTaskSettingsSet -ExecutionTimeLimit ([TimeSpan]::Zero) -MultipleInstances IgnoreNew -AllowStartIfOnBatteries -DontStopIfGoingOnBatteries -RestartInterval (New-TimeSpan -Minutes 1) -RestartCount 999
    Register-Task Thermal 'PSW-ThermalManager' (New-ScheduledTaskAction -Execute $ps -Argument '-NoProfile -ExecutionPolicy Bypass -WindowStyle Hidden -File C:\ps5-work\ps5-thermal-manager.ps1') @($tBoot, $tLogon) $sxm   # v1.3: no -OcMaxMhz 2230 - it held a PS5 Pro below its 2350 MHz
    if ((Get-Process explorer -ErrorAction SilentlyContinue) -and -not (Get-CimInstance Win32_Process -Filter "Name='powershell.exe'" -ErrorAction SilentlyContinue | Where-Object { $_.CommandLine -match 'ps5-thermal-manager\.ps1' }) -and
        $PSCmdlet.ShouldProcess('PSW-ThermalManager', 'start (a user is signed in and it is not running)')) { Start-ScheduledTask -TaskName 'PSW-ThermalManager' -ErrorAction SilentlyContinue; Log '  PSW-ThermalManager started' }
    Register-Task Thermal 'PSW-ThermalGuard' (New-ScheduledTaskAction -Execute $ps -Argument '-NoProfile -ExecutionPolicy Bypass -WindowStyle Hidden -File C:\ps5-work\thermal-supervisor.ps1') (New-ScheduledTaskTrigger -AtStartup) $sx
  }
}
$Comp.Tasks = @{ Default = $true; Phase = 2   # one boot-confirm task instead of T1+T2 (+ A1 / EnableDisplayModes=0 per generation)
  Detect = { [ordered]@{ Script = Test-FileHashIs 'C:\ps5-work\ps5-postboot.ps1' (Get-PayloadEntry 'scripts/ps5-postboot.ps1').sha256
                         BtSync = (-not (Get-PayloadEntry 'scripts/PSWBluetoothSync.ps1')) -or (Test-FileHashIs 'C:\ps5-work\PSWBluetoothSync.ps1' (Get-PayloadEntry 'scripts/PSWBluetoothSync.ps1').sha256)
                         Task = [bool](Get-ScheduledTask -TaskName 'PSW-BootConfirm' -ErrorAction SilentlyContinue) } }
  Install = {
    Install-PayloadFile Tasks 'scripts/ps5-postboot.ps1' 'C:\ps5-work\ps5-postboot.ps1' | Out-Null
    try {
      $bthSvc = Get-Service -Name 'bthserv' -ErrorAction SilentlyContinue
      if ($bthSvc) {
        if ($bthSvc.StartType -eq 'Disabled' -or ((Get-PayloadEntry 'scripts/PSWBluetoothSync.ps1') -and $bthSvc.StartType -ne 'Automatic')) {
          Set-Service -Name 'bthserv' -StartupType Automatic -ErrorAction SilentlyContinue
        }
        if ($bthSvc.Status -ne 'Running') { Start-Service -Name 'bthserv' -ErrorAction SilentlyContinue }
      }
    } catch { }
    if (Get-PayloadEntry 'scripts/PSWBluetoothSync.ps1') {
      Install-PayloadFile Tasks 'scripts/PSWBluetoothSync.ps1' 'C:\ps5-work\PSWBluetoothSync.ps1' | Out-Null
      $tBt = New-ScheduledTaskTrigger -AtStartup
      Register-Task Tasks 'PSW-BluetoothSync' (New-ScheduledTaskAction -Execute 'powershell.exe' -Argument '-NoProfile -ExecutionPolicy Bypass -WindowStyle Hidden -File C:\ps5-work\PSWBluetoothSync.ps1') $tBt `
        (New-ScheduledTaskSettingsSet -ExecutionTimeLimit (New-TimeSpan -Minutes 2) -MultipleInstances IgnoreNew -AllowStartIfOnBatteries -DontStopIfGoingOnBatteries)
    }
    $t1 = New-ScheduledTaskTrigger -AtLogOn; $t1.Delay = 'PT20S'; $t2 = New-ScheduledTaskTrigger -AtStartup; $t2.Delay = 'PT5S'
    Remove-LegacyTask 'PS5-BootConfirm'
    Register-Task Tasks 'PSW-BootConfirm' (New-ScheduledTaskAction -Execute 'powershell.exe' -Argument '-NoProfile -ExecutionPolicy Bypass -WindowStyle Hidden -File C:\ps5-work\ps5-postboot.ps1') @($t1, $t2) `
      (New-ScheduledTaskSettingsSet -ExecutionTimeLimit (New-TimeSpan -Minutes 5) -MultipleInstances IgnoreNew -AllowStartIfOnBatteries -DontStopIfGoingOnBatteries)
  }
}
function Get-VulkanLoaderVer([string]$Path) {
  if (-not (Test-Path -LiteralPath $Path)) { return $null }
  try {
    $vi = [System.Diagnostics.FileVersionInfo]::GetVersionInfo($Path)
    if ($vi.FileMajorPart -gt 0 -or $vi.FileMinorPart -gt 0) {
      return [version]("{0}.{1}.{2}.{3}" -f $vi.FileMajorPart, $vi.FileMinorPart, $vi.FileBuildPart, $vi.FilePrivatePart)
    }
  } catch { }
  $null
}
function Test-VulkanLoaderCurrent([version]$Want = [version]'1.4.363.0') {
  $v64 = Get-VulkanLoaderVer "$env:SystemRoot\System32\vulkan-1.dll"
  $v32 = Get-VulkanLoaderVer "$env:SystemRoot\SysWOW64\vulkan-1.dll"
  ($v64 -and $v64 -ge $Want -and $v32 -and $v32 -ge $Want)
}
$Comp.VCRedist = @{ Default = $true; Phase = 2   # v0.5.0: Microsoft Visual C++ 2015-2022 Redistributable x64 + x86 + LunarG VulkanRT 1.4.363.0 loader, offline
  Detect = { $r = [ordered]@{}
    foreach ($a in 'x64', 'x86') {
      $e = Get-PayloadEntry "vcredist/VC_redist.$a.exe"; $want = if ($e -and $e.version) { [version]$e.version } else { [version]'14.0' }
      $k = if ($a -eq 'x86') { 'HKLM:\SOFTWARE\WOW6432Node\Microsoft\VisualStudio\14.0\VC\Runtimes\x86' } else { 'HKLM:\SOFTWARE\Microsoft\VisualStudio\14.0\VC\Runtimes\x64' }
      $have = $null; try { $have = [version]("$(Get-RegValue $k 'Version')".TrimStart('v')) } catch { }
      $r[$a] = ((Get-RegValue $k 'Installed') -eq 1) -and $have -and $have -ge $want }
    $vkE = Get-PayloadEntry 'redist/VulkanRT-X64-1.4.363.0-Installer.exe'
    if ($vkE) {
      $vkWant = if ($vkE.version) { [version]$vkE.version } else { [version]'1.4.363.0' }
      $r['vulkanrt'] = (Test-VulkanLoaderCurrent $vkWant)
    }
    # v0.5.13: a pending install by task PSW-VCRedist (after the first sign-in) counts as done
    if ([bool](Get-ScheduledTask -TaskName 'PSW-VCRedist' -ErrorAction SilentlyContinue)) { $r['x64'] = $true; $r['x86'] = $true; if ($r.Contains('vulkanrt')) { $r['vulkanrt'] = $true } }
    $r }
  Install = {
    $vkEntry = Get-PayloadEntry 'redist/VulkanRT-X64-1.4.363.0-Installer.exe'
    $vkWant = if ($vkEntry -and $vkEntry.version) { [version]$vkEntry.version } else { [version]'1.4.363.0' }
    if ($FromSetupComplete) {
      # v0.5.13 (with v0.5.12 the console still sat on "Just a moment..." too long): before the first sign-in no
      # installer runs at all. The redistributables go to C:\ProgramData\PSWloader\vcredist and task PSW-VCRedist (SYSTEM, at
      # sign-in + 1 minute) installs them in the background, each at most 10 minutes, and removes itself when all are in.
      # The DLLs the GPU user-mode driver needs are copied now (Install-VcRuntimeDlls), so the desktop does not wait for it.
      $dir = "$Data\vcredist"
      if ($PSCmdlet.ShouldProcess($dir, 'stage VC_redist & VulkanRT for task PSW-VCRedist')) {
        New-Item -ItemType Directory -Force $dir | Out-Null
        foreach ($a in 'x64', 'x86') {
          if ((& $Comp.VCRedist.Detect)[$a]) { continue }
          Copy-Item -LiteralPath (Test-PayloadFile (Get-PayloadEntry "vcredist/VC_redist.$a.exe")) -Destination "$dir\VC_redist.$a.exe" -Force }
        if ($vkEntry -and -not (Test-VulkanLoaderCurrent $vkWant)) {
          Copy-Item -LiteralPath (Test-PayloadFile $vkEntry) -Destination "$dir\VulkanRT-X64-1.4.363.0-Installer.exe" -Force
        }
        Set-Content -LiteralPath "$dir\psw-vcredist.ps1" -Encoding ASCII -Value @'
# psw-vcredist.ps1 (PSWSetup 0.5.14) - task PSW-VCRedist: installs Visual C++ & VulkanRT 1.4.363.0 after the first sign-in
$ErrorActionPreference = 'Continue'
$d = Split-Path -Parent $MyInvocation.MyCommand.Path
$log = 'C:\ProgramData\PSWloader\logs\vcredist.log'
New-Item -ItemType Directory -Force (Split-Path $log) | Out-Null
function L([string]$m) { "$(Get-Date -Format 'yyyy-MM-dd HH:mm:ss') $m" | Add-Content -Path $log }
$ok = $true
foreach ($a in 'x64', 'x86') {
  $f = Join-Path $d "VC_redist.$a.exe"; if (-not (Test-Path $f)) { continue }
  $psi = New-Object System.Diagnostics.ProcessStartInfo $f, '/install /quiet /norestart'
  $psi.UseShellExecute = $false; $psi.CreateNoWindow = $true
  $p = [System.Diagnostics.Process]::Start($psi)
  if (-not $p.WaitForExit(600000)) { & taskkill.exe /PID $p.Id /T /F | Out-Null; L "VC_redist.$a.exe did not finish in 10 minutes - stopped, the next sign-in tries again"; $ok = $false; continue }
  L "VC_redist.$a.exe exit $($p.ExitCode)"
  if (@(0, 1638, 3010) -contains $p.ExitCode) { Remove-Item $f -Force -ErrorAction SilentlyContinue } else { $ok = $false }
}
$vkf = Join-Path $d 'VulkanRT-X64-1.4.363.0-Installer.exe'
if (Test-Path -LiteralPath $vkf) {
  $want = [version]'1.4.363.0'
  $vkOk = {
    $okAll = $true
    foreach ($rp in @("$env:SystemRoot\System32\vulkan-1.dll", "$env:SystemRoot\SysWOW64\vulkan-1.dll")) {
      if (-not (Test-Path -LiteralPath $rp)) { $okAll = $false; break }
      try { $vi = [System.Diagnostics.FileVersionInfo]::GetVersionInfo($rp); if ([version]("{0}.{1}.{2}.{3}" -f $vi.FileMajorPart, $vi.FileMinorPart, $vi.FileBuildPart, $vi.FilePrivatePart) -lt $want) { $okAll = $false; break } } catch { $okAll = $false; break }
    }
    $okAll
  }
  if (& $vkOk) {
    Remove-Item -LiteralPath $vkf -Force -ErrorAction SilentlyContinue
    L 'VulkanRT already >= 1.4.363.0 - skipped'
  } else {
    $psi = New-Object System.Diagnostics.ProcessStartInfo $vkf, '/S'
    $psi.UseShellExecute = $false; $psi.CreateNoWindow = $true
    $p = [System.Diagnostics.Process]::Start($psi)
    if (-not $p.WaitForExit(300000)) { & taskkill.exe /PID $p.Id /T /F | Out-Null; L 'VulkanRT did not finish in 5 minutes - stopped'; $ok = $false }
    else {
      L "VulkanRT exit $($p.ExitCode)"
      if (& $vkOk) { Remove-Item -LiteralPath $vkf -Force -ErrorAction SilentlyContinue; L 'VulkanRT 1.4.363.0 verified (x64+x86)' }
      else { L 'VulkanRT did not install both x64+x86 loaders yet'; $ok = $false }
    }
  }
}
if ($ok) { Unregister-ScheduledTask -TaskName 'PSW-VCRedist' -Confirm:$false -ErrorAction SilentlyContinue; L 'done - task PSW-VCRedist removed' }
'@
      }
      $t = New-ScheduledTaskTrigger -AtLogOn; $t.Delay = 'PT1M'
      Register-Task VCRedist 'PSW-VCRedist' (New-ScheduledTaskAction -Execute "$PSHOME\powershell.exe" -Argument "-NoProfile -NonInteractive -ExecutionPolicy Bypass -WindowStyle Hidden -File `"$dir\psw-vcredist.ps1`"") $t `
        (New-ScheduledTaskSettingsSet -ExecutionTimeLimit (New-TimeSpan -Minutes 30) -AllowStartIfOnBatteries -DontStopIfGoingOnBatteries)
      Log "  VC_redist & VulkanRT deferred: task PSW-VCRedist installs them after the first sign-in (log $Data\logs\vcredist.log)"
      Install-VcRuntimeDlls
      return
    }
    foreach ($a in 'x64', 'x86') {
      if ((& $Comp.VCRedist.Detect)[$a]) { continue }
      $f = Test-PayloadFile (Get-PayloadEntry "vcredist/VC_redist.$a.exe")
      if ($PSCmdlet.ShouldProcess("VC_redist.$a.exe", 'install /quiet')) {
        # v0.5.8 (in SetupComplete VC_redist.x64.exe never returned, so PSWSetup and with it SetupComplete never
        # ended and the Windows setup screens never came - black screen): at most 3 minutes, then the installer and its child
        # processes are ended and PSWSetup goes on; the runtime is not needed to start Windows.
        # v0.5.12 (the log ended at 'install VCRedist', no Windows Installer event followed, the screen stayed
        # on "Just a moment..."): Start-Process without redirection goes through the Windows shell
        # (ShellExecuteEx, with the downloaded-file check), and that call itself never returned in SetupComplete - the limit
        # below never started. A direct CreateProcess start returns at once.
        Unblock-File -LiteralPath $f -ErrorAction SilentlyContinue
        $psi = New-Object System.Diagnostics.ProcessStartInfo $f, '/install /quiet /norestart'
        $psi.UseShellExecute = $false; $psi.CreateNoWindow = $true
        $pr = [System.Diagnostics.Process]::Start($psi)
        Log "  VC_redist.$a.exe started (pid $($pr.Id)), waiting at most 3 minutes"
        if (-not $pr.WaitForExit(180000)) {
          & taskkill.exe /PID $pr.Id /T /F 2>&1 | Out-Null
          LogWarn "VC_redist.$a.exe did not finish in 3 minutes - ended, Windows setup goes on (run the updater later to install it)"
          continue
        }
        Log "  VC_redist.$a.exe exit $($pr.ExitCode)"
        if ($pr.ExitCode -eq 3010) { $script:RebootNeeded = $true }
        elseif ($pr.ExitCode -ne 0 -and $pr.ExitCode -ne 1638) { LogWarn "VC_redist.$a.exe exit $($pr.ExitCode)" } } }
    if ($vkEntry -and -not (Test-VulkanLoaderCurrent $vkWant)) {
      $vkf = Test-PayloadFile $vkEntry
      if ($PSCmdlet.ShouldProcess('VulkanRT-X64-1.4.363.0-Installer.exe', 'install /S')) {
        Unblock-File -LiteralPath $vkf -ErrorAction SilentlyContinue
        $vkWantSha = '3F03BDA2522D1D10D05461CE8A47364F9AF6F5DC8642B7C45E43943DBA164303'
        $vkSig = Get-AuthenticodeSignature -LiteralPath $vkf -ErrorAction SilentlyContinue
        $vkSigValid = ($vkSig -and $vkSig.Status -eq 'Valid' -and $vkSig.SignerCertificate -and $vkSig.SignerCertificate.Subject -match 'LunarG')
        $vkShaOk = $false
        if (-not $vkSigValid -and $vkSig -and $vkSig.Status -ne 'HashMismatch' -and $vkSig.SignerCertificate -and $vkSig.SignerCertificate.Subject -match 'LunarG') {
          try { $vkShaOk = ((Get-FileHash -LiteralPath $vkf -Algorithm SHA256).Hash -eq $vkWantSha) } catch { $vkShaOk = $false }
        }
        if ($vkSigValid -or $vkShaOk) {
          if ($vkShaOk -and -not $vkSigValid) { Log "  VulkanRT offline signature fallback accepted (pinned SHA-256 + LunarG signer; status=$($vkSig.Status))" }
          $psi = New-Object System.Diagnostics.ProcessStartInfo $vkf, '/S'
          $psi.UseShellExecute = $false; $psi.CreateNoWindow = $true
          $pr = [System.Diagnostics.Process]::Start($psi)
          Log "  VulkanRT 1.4.363.0 started (pid $($pr.Id)), waiting at most 3 minutes"
          if (-not $pr.WaitForExit(180000)) {
            & taskkill.exe /PID $pr.Id /T /F 2>&1 | Out-Null
            LogWarn 'VulkanRT did not finish in 3 minutes - ended'
          } else {
            $v64 = Get-VulkanLoaderVer "$env:SystemRoot\System32\vulkan-1.dll"
            $v32 = Get-VulkanLoaderVer "$env:SystemRoot\SysWOW64\vulkan-1.dll"
            Log "  VulkanRT exit $($pr.ExitCode) (x64=$v64 x86=$v32)"
          }
        } else {
          LogWarn 'VulkanRT signature check failed - skipped'
        }
      }
    }
    # v0.5.9: the GPU user-mode driver (desktop\bc250d3d_router.dll, amdgpu_wddm_radv.dll, bc250d3d_zink.dll) needs msvcp140,
    # vcruntime140 and vcruntime140_1. Without them DWM cannot create its D3D device (0x889800B2 MILERR_AMD_DEVICE_CREATION_FAILURE)
    # and the screen stays black after the GPU driver - the case whenever VC_redist hangs and is ended above. The three x64 DLLs
    # of the same redistributable go to System32 directly, only where missing or older.
    Install-VcRuntimeDlls
    # no journal entry: the runtime is shared with other programs and stays installed on uninstall
  }
}
$Comp.Watermark = @{ Default = $true; Phase = 2   # v0.5.0: the test-mode text on the desktop is hidden, -Restore undoes it
  Detect = { [ordered]@{ Script = Test-FileHashIs "$env:ProgramData\PSWloader\psw-hide-testmode.ps1" (Get-PayloadEntry 'scripts/psw-hide-testmode.ps1').sha256
                         Task = [bool](Get-ScheduledTask -TaskName 'PSW-HideTestMode' -ErrorAction SilentlyContinue)
                         EditionTask = [bool](Get-ScheduledTask -TaskName 'PSW-HideEdition' -ErrorAction SilentlyContinue)
                         EditionSysTask = [bool](Get-ScheduledTask -TaskName 'PSW-HideEditionSys' -ErrorAction SilentlyContinue)
                         EditionExe = Test-FileHashIs "$env:ProgramData\PSWloader\PSWEdition.exe" (Get-PayloadEntry 'scripts/PSWEdition.exe').sha256 } }
  Install = {
    $dst = "$env:ProgramData\PSWloader\psw-hide-testmode.ps1"
    Install-PayloadFile Watermark 'scripts/psw-hide-testmode.ps1' $dst | Out-Null
    Register-Task Watermark 'PSW-HideTestMode' (New-ScheduledTaskAction -Execute 'powershell.exe' -Argument "-NoProfile -ExecutionPolicy Bypass -WindowStyle Hidden -File `"$dst`"") `
      (New-ScheduledTaskTrigger -AtStartup) (New-ScheduledTaskSettingsSet -ExecutionTimeLimit (New-TimeSpan -Minutes 10) -MultipleInstances IgnoreNew -AllowStartIfOnBatteries -DontStopIfGoingOnBatteries)
    if ($PSCmdlet.ShouldProcess('test-mode text', 'hide now')) {
      $o = & powershell.exe -NoProfile -ExecutionPolicy Bypass -File $dst 2>&1
      Log "  psw-hide-testmode: exit $LASTEXITCODE $(($o | Select-Object -Last 2) -join ' | ')"
      Add-Journal ([ordered]@{ c = 'Watermark'; t = 'script'; file = $dst; args = @('-Restore') }) }
    # v0.5.10: the edition line ("Windows 11 Pro") - Explorer memory only, so it runs in every sign-in session
    # (Users group, no admin rights, no console window); it keeps watching for a restarted Explorer
    Register-Task Watermark 'PSW-HideEdition' (New-ScheduledTaskAction -Execute "$env:SystemRoot\System32\conhost.exe" `
      -Argument "--headless $env:SystemRoot\System32\WindowsPowerShell\v1.0\powershell.exe -NoProfile -NonInteractive -ExecutionPolicy Bypass -WindowStyle Hidden -File `"$dst`" -Edition") `
      (New-ScheduledTaskTrigger -AtLogOn) (New-ScheduledTaskSettingsSet -ExecutionTimeLimit ([TimeSpan]::Zero) -MultipleInstances Parallel -AllowStartIfOnBatteries -DontStopIfGoingOnBatteries) `
      (New-ScheduledTaskPrincipal -GroupId 'S-1-5-32-545' -RunLevel Limited)
    if ($PSCmdlet.ShouldProcess('PSW-HideEdition', 'start now')) { Start-ScheduledTask -TaskName 'PSW-HideEdition' -ErrorAction SilentlyContinue }
    # v0.5.11: the same as SYSTEM from system start with the native PSWEdition.exe (PowerShell needed ~30 s to start during the
    # boot; the exe clears the flag ~30 ms after Explorer starts)
    $exe = "$env:ProgramData\PSWloader\PSWEdition.exe"
    Install-PayloadFile Watermark 'scripts/PSWEdition.exe' $exe | Out-Null
    Register-Task Watermark 'PSW-HideEditionSys' (New-ScheduledTaskAction -Execute $exe) `
      (New-ScheduledTaskTrigger -AtStartup) (New-ScheduledTaskSettingsSet -ExecutionTimeLimit ([TimeSpan]::Zero) -MultipleInstances IgnoreNew -AllowStartIfOnBatteries -DontStopIfGoingOnBatteries)
    if ($PSCmdlet.ShouldProcess('PSW-HideEditionSys', 'start now')) { Start-ScheduledTask -TaskName 'PSW-HideEditionSys' -ErrorAction SilentlyContinue }
  }
}
$Comp.BootMenu = @{ Default = $true; Phase = 2   # v0.5.5: Start-menu entry "PSWloader UEFI Boot Manager" -> confirm -> shutdown /r /fw
  Detect = { [ordered]@{ Script = Test-FileHashIs "$env:ProgramData\PSWloader\psw-uefi-bootmanager.ps1" (Get-PayloadEntry 'scripts/psw-uefi-bootmanager.ps1').sha256 } }
  Install = {
    $dst = "$env:ProgramData\PSWloader\psw-uefi-bootmanager.ps1"
    Install-PayloadFile BootMenu 'scripts/psw-uefi-bootmanager.ps1' $dst | Out-Null
    # v0.6.3: no own Start-menu entry any more - the PSWloader Dashboard restarts into the Boot Manager (Tools); the script stays as a tool
    # pinned to Start for accounts created from now on (first install: SetupComplete runs before the first sign-in);
    # Windows 11 takes the pinned list of the default profile once per new account. An existing layout file is kept.
    $lay = "$env:SystemDrive\Users\Default\AppData\Local\Microsoft\Windows\Shell\LayoutModification.json"
    if (-not (Test-Path $lay) -and $PSCmdlet.ShouldProcess($lay, 'pin the PSWloader Dashboard for new accounts')) {
      New-Item -ItemType Directory -Force (Split-Path $lay) | Out-Null
      $pins = @(
        @{ desktopAppLink = '%ALLUSERSPROFILE%\Microsoft\Windows\Start Menu\Programs\PSWloader Dashboard.lnk' },   # v0.6.3
        @{ desktopAppLink = '%ALLUSERSPROFILE%\Microsoft\Windows\Start Menu\Programs\Microsoft Edge.lnk' },
        @{ packagedAppId = 'windows.immersivecontrolpanel_cw5n1h2txyewy!microsoft.windows.immersivecontrolpanel' },
        @{ desktopAppId = 'Microsoft.Windows.Explorer' },
        @{ packagedAppId = 'Microsoft.WindowsStore_8wekyb3d8bbwe!App' },
        @{ packagedAppId = 'Microsoft.WindowsTerminal_8wekyb3d8bbwe!App' },
        @{ packagedAppId = 'Microsoft.WindowsNotepad_8wekyb3d8bbwe!App' })
      (@{ pinnedList = $pins } | ConvertTo-Json -Depth 4) | Set-Content -Path $lay -Encoding UTF8
      Add-Journal ([ordered]@{ c = 'BootMenu'; t = 'file'; path = $lay; backup = $null }); Log "  Start pin for new accounts: $lay" }
  }
}
# v0.6.3 (PSWloader v1.2): PSWloader Dashboard - one window for everything PSWloader puts on the PC (overview with
# live graphs, health check, troubleshooting, tools, updates). It runs WITHOUT administrator rights: what needs them runs as a
# SYSTEM task that every signed-in account may start but not change. Those tasks only run scripts from C:\Program Files\PSWloader
# (writable for administrators only); their results go to C:\ProgramData\PSWloader\dashboard (users read only).
$DashFiles = @(@('PSWDashboard.ps1', 'tools/dashboard/PSWDashboard.ps1'), @('PSWLang.ps1', 'tools/dashboard/PSWLang.ps1'), @('PSWCore.psm1', 'tools/PSWCore.psm1'),
               @('PSWOverlay.exe', 'tools/dashboard/PSWOverlay.exe'),
               @('PSWController.exe', 'tools/dashboard/PSWController.exe'),
               @('smooth.exe', 'tools/dashboard/smooth.exe'),
               @('PSWFix.ps1', 'tools/dashboard/PSWFix.ps1'),
               @('PSWPowerApply.ps1', 'tools/dashboard/PSWPowerApply.ps1'), @('PSWDisplay.ps1', 'tools/dashboard/PSWDisplay.ps1'),
               @('PSWSelfCheck.ps1', 'tools/selfcheck/PSWSelfCheck.ps1'), @('PSWDiagUpload.ps1', 'tools/selfcheck/PSWDiagUpload.ps1'), @('psw-welcome.ps1', 'scripts/psw-welcome.ps1'),
               @('psw-display.ps1', 'scripts/psw-display.ps1'),
               @('PSWUpdateRun.ps1', 'tools/dashboard/PSWUpdateRun.ps1'), @('PSWUpdateScreen.ps1', 'tools/dashboard/PSWUpdateScreen.ps1'),
               @('lang\de.json', 'tools/dashboard/lang/de.json'), @('lang\es.json', 'tools/dashboard/lang/es.json'),
               @('lang\fr.json', 'tools/dashboard/lang/fr.json'), @('lang\pt.json', 'tools/dashboard/lang/pt.json'), @('lang\zh-CN.json', 'tools/dashboard/lang/zh-CN.json'))   # PSWloader v1.3.3: updates + display rescue + i18n + FPS overlay in the Dashboard
$DashTasks = 'PSWloader Check', 'PSWloader Support Zip', 'PSWloader Boot Manager', 'PSWloader Fix', 'PSWloader Power', 'PSWloader Update', 'PSWloader Overlay Collector', 'PSWloader Diagnostics', 'PSWloader Heartbeat', 'PSWloader Controller'
$DashLinks = "$env:ProgramData\Microsoft\Windows\Start Menu\Programs\PSWloader Dashboard.lnk", "$env:PUBLIC\Desktop\PSWloader Dashboard.lnk"
$DashRun = 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Run'   # v0.6.4: Dashboard at every sign-in
$DashOld = 'PSWloader Support', 'PSWloader UEFI Boot Manager', 'PSWloader Display' | ForEach-Object { "$env:ProgramData\Microsoft\Windows\Start Menu\Programs\$_.lnk" }
$Comp.Dashboard = @{ Default = $true; Phase = 2
  Detect = { $pf = "$env:ProgramFiles\PSWloader"; $r = [ordered]@{}
    foreach ($f in $DashFiles) { $e = Get-PayloadEntry $f[1]; if ($e) { $r[$f[0]] = Test-FileHashIs "$pf\$($f[0])" $e.sha256 } }   # a file the package does not carry is not expected
    foreach ($t in $DashTasks) { $r[$t] = [bool](Get-ScheduledTask -TaskName $t -ErrorAction SilentlyContinue) }
    $r.StartMenu = Test-Path -LiteralPath $DashLinks[0]; $r.Desktop = Test-Path -LiteralPath $DashLinks[1]
    $r.WindowHelper = Test-Path -LiteralPath "$pf\PswDwm.dll"
    $r.NoOldEntries = -not (@($DashOld | Where-Object { Test-Path -LiteralPath $_ }).Count)
    $r.Autostart = [string](Get-RegValue $DashRun 'PSWloader Dashboard') -match '-Autostart'
    $r.ControllerAutostart = [bool](Get-ScheduledTask -TaskName 'PSWloader Controller' -ErrorAction SilentlyContinue)
    $r.NoLegacyControllerRun = -not [bool](Get-RegValue $DashRun 'PSWloader Controller')
    $r.ControllerSharedKey = Test-Path -LiteralPath 'HKLM:\SOFTWARE\PSWloader\Controller'
    $chkT = Get-ScheduledTask -TaskName 'PSWloader Check' -ErrorAction SilentlyContinue
    $r.CheckFastStart = [bool]($chkT -and (@($chkT.Triggers | Where-Object { $_.CimClass.CimClassName -eq 'MSFT_TaskBootTrigger' -and $_.Delay -eq 'PT10S' }).Count -gt 0))
    $r }
  Install = {
    $pf = "$env:ProgramFiles\PSWloader"; $ps = "$env:SystemRoot\System32\WindowsPowerShell\v1.0\powershell.exe"; $dd = "$Data\dashboard"
    if (Get-Process -Name 'PSWController' -ErrorAction SilentlyContinue) {
      try { if (Test-Path -LiteralPath "$pf\PSWController.exe") { Start-Process -FilePath "$pf\PSWController.exe" -ArgumentList '--stop' -WindowStyle Hidden -ErrorAction SilentlyContinue } } catch { }
      Start-Sleep -Milliseconds 250
      Get-Process -Name 'PSWController' -ErrorAction SilentlyContinue | Stop-Process -Force -ErrorAction SilentlyContinue
      Start-Sleep -Milliseconds 150
    }
    if ($PSCmdlet.ShouldProcess('PSWloader Heartbeat', 'stop running heartbeat daemon before updating')) {
      try { Stop-ScheduledTask -TaskName 'PSWloader Heartbeat' -ErrorAction SilentlyContinue } catch { }
      Start-Sleep -Milliseconds 200
    }
    foreach ($f in $DashFiles) { if (Get-PayloadEntry $f[1]) { Install-PayloadFile Dashboard $f[1] "$pf\$($f[0])" | Out-Null } }
    foreach ($need in 'PSWDashboard.ps1', 'PSWSelfCheck.ps1', 'PSWFix.ps1') { if (-not (Test-Path -LiteralPath "$pf\$need")) { throw "the package does not carry $need" } }
    # the windows' few native calls, compiled once into PswDwm.dll (text taken from the installed Dashboard, so both always
    # match): every PSWloader window then loads it instead of compiling C# at each start (about half a second)
    if ($PSCmdlet.ShouldProcess("$pf\PswDwm.dll", 'compile the window helper')) {
      $tmp = "$pf\PswDwm.new.dll"
      try { $src = Get-Content -LiteralPath "$pf\PSWDashboard.ps1" -Raw
            if ($src -match "(?s)-Name Native -MemberDefinition @'\r?\n(.*?)\r?\n'@") {
              Remove-Item -LiteralPath $tmp -Force -ErrorAction SilentlyContinue
              Add-Type -Namespace PswDwm -Name Native -MemberDefinition $Matches[1] -OutputAssembly $tmp -ErrorAction Stop
              Move-Item -LiteralPath $tmp -Destination "$pf\PswDwm.dll" -Force -ErrorAction Stop; Log "  window helper $pf\PswDwm.dll" }
      } catch {
        Remove-Item -LiteralPath $tmp -Force -ErrorAction SilentlyContinue
        if (Test-Path -LiteralPath "$pf\PswDwm.dll") { Log "  window helper $pf\PswDwm.dll is currently loaded (kept existing)" }
        else { LogWarn "window helper not compiled (the windows compile it themselves): $($_.Exception.Message)" }
      } }
    $ico = "$Data\icons\psw-dashboard.ico"; if (Get-PayloadEntry 'scripts/icons/psw-dashboard.ico') { Install-PayloadFile Dashboard 'scripts/icons/psw-dashboard.ico' $ico | Out-Null }
    if ($PSCmdlet.ShouldProcess($dd, 'results folder (users: read only)')) {
      New-Item -ItemType Directory -Force $dd, 'C:\PSWloader' | Out-Null
      # SYSTEM tasks write here and run scripts from C:\PSWloader (PSWloader Watch) - both were writable for everyone (inherited
      # from C:\ and ProgramData); now SYSTEM and administrators write, users read
      foreach ($d in $dd, 'C:\PSWloader') {
        $ic = Invoke-Tool icacls.exe @("`"$d`"", '/inheritance:r', '/grant:r', '*S-1-5-18:(OI)(CI)F', '*S-1-5-32-544:(OI)(CI)F', '*S-1-5-32-545:(OI)(CI)RX', '/Q')
        if ($ic[0] -eq 0) { $null = Invoke-Tool icacls.exe @("`"$d\*`"", '/reset', '/T', '/C', '/Q') } else { LogWarn "icacls $d exit $($ic[0])" } }
      # request folders of the SYSTEM tasks (PSWPowerApply, PSWUpdateRun): users create and change files there, but may not delete
      # or replace the folder itself - a folder swapped for a junction would let the SYSTEM task read or delete other files
      # (PSWloader v1.3.2; power-req had (OI)(CI)M with delete before)
      $urq = "$Data\update-req"; $upd = "$Data\update"; $prq = "$Data\power-req"
      New-Item -ItemType Directory -Force $prq, $urq, $upd, 'C:\PSWSetup' | Out-Null
      foreach ($rq in $prq, $urq) {
        $null = Invoke-Tool icacls.exe @("`"$rq`"", '/inheritance:r', '/grant:r', '*S-1-5-18:(OI)(CI)F', '*S-1-5-32-544:(OI)(CI)F', '*S-1-5-11:(RX,WD)', '/Q')
        $null = Invoke-Tool icacls.exe @("`"$rq`"", '/grant', '*S-1-5-11:(OI)(IO)M', '/Q') }
      # update (the prepared package, its status) and C:\PSWSetup (update logs, progress, reboot marker - written by SYSTEM since the
      # Dashboard update): SYSTEM and administrators write, users read
      foreach ($ro in $upd, 'C:\PSWSetup') {
        $ic = Invoke-Tool icacls.exe @("`"$ro`"", '/inheritance:r', '/grant:r', '*S-1-5-18:(OI)(CI)F', '*S-1-5-32-544:(OI)(CI)F', '*S-1-5-32-545:(OI)(CI)RX', '/Q')
        if ($ic[0] -eq 0) {
          # v1.4.12: avoid expensive recursive ACL reset over freshly unpacked update\pkg trees during in-place updates
          if (-not ($SkipPkgAclReset -and $ro -eq $upd)) {
            $null = Invoke-Tool icacls.exe @("`"$ro\*`"", '/reset', '/T', '/C', '/Q') 90
          }
        } else { LogWarn "icacls $ro exit $($ic[0])" } } }
    # tasks: SYSTEM, started on demand by the Dashboard; the check also at every start, every 6 hours and when Windows logs that a
    # driver or service did not start, a service stopped unexpectedly or the display driver was reset
    $set = { param($min, $multi = 'IgnoreNew') New-ScheduledTaskSettingsSet -ExecutionTimeLimit (New-TimeSpan -Minutes $min) -MultipleInstances $multi -AllowStartIfOnBatteries -DontStopIfGoingOnBatteries -StartWhenAvailable }
    $psArgs = '-NoProfile -NonInteractive -ExecutionPolicy Bypass -WindowStyle Hidden -File'
    $boot = New-ScheduledTaskTrigger -AtStartup; $boot.Delay = 'PT10S'
    $trg = @($boot, (New-ScheduledTaskTrigger -Once -At (Get-Date).Date -RepetitionInterval (New-TimeSpan -Hours 6)))
    try { $ev = New-CimInstance -CimClass (Get-CimClass -ClassName MSFT_TaskEventTrigger -Namespace Root/Microsoft/Windows/TaskScheduler) -ClientOnly
          $ev.Enabled = $true; $ev.Delay = 'PT30S'
          $ev.Subscription = "<QueryList><Query Id='0' Path='System'><Select Path='System'>*[System[(EventID=219 or EventID=7000 or EventID=7026 or EventID=7031 or EventID=7034 or EventID=4101)]]</Select></Query></QueryList>"
          $trg += $ev } catch { LogWarn "event trigger for the check not available: $($_.Exception.Message)" }
    $defs = @(
      @{ n = 'PSWloader Check'; a = (New-ScheduledTaskAction -Execute $ps -Argument "$psArgs `"$pf\PSWSelfCheck.ps1`" -ChecksOnly"); t = $trg; m = 10 },
      @{ n = 'PSWloader Support Zip'; a = (New-ScheduledTaskAction -Execute $ps -Argument "$psArgs `"$pf\PSWSelfCheck.ps1`" -NoExplorer -ProgressFile `"$dd\support-progress.txt`""); t = $null; m = 30 },
      # v0.6.4 (shutdown /r /fw can end with 0xCB sporadically, so a click restarted nothing): a second try
      # after 3 s; the exit code stays the task result, the Dashboard reports it instead of doing nothing
      @{ n = 'PSWloader Boot Manager'; a = (New-ScheduledTaskAction -Execute $ps -Argument "-NoProfile -NonInteractive -ExecutionPolicy Bypass -WindowStyle Hidden -Command `"& '$env:SystemRoot\System32\shutdown.exe' /r /fw /t 2; if (`$LASTEXITCODE) { Start-Sleep -Seconds 3; & '$env:SystemRoot\System32\shutdown.exe' /r /fw /t 2 }; exit `$LASTEXITCODE`""); t = $null; m = 5 },
      @{ n = 'PSWloader Fix'; a = (New-ScheduledTaskAction -Execute $ps -Argument "$psArgs `"$pf\PSWFix.ps1`""); t = $null; m = 30 },
      @{ n = 'PSWloader Power'; a = (New-ScheduledTaskAction -Execute $ps -Argument "$psArgs `"$pf\PSWPowerApply.ps1`""); t = $null; m = 5; multi = 'Queue' },
      @{ n = 'PSWloader Overlay Collector'; a = (New-ScheduledTaskAction -Execute "$pf\PSWOverlay.exe" -Argument '--collector'); t = $null; m = 0 },
      @{ n = 'PSWloader Diagnostics'; a = (New-ScheduledTaskAction -Execute $ps -Argument "$psArgs `"$pf\PSWDiagUpload.ps1`" -PeriodicRun"); t = @((& { $db = New-ScheduledTaskTrigger -AtStartup; $db.Delay = 'PT15M'; $db }), (New-ScheduledTaskTrigger -Once -At (Get-Date).Date -RepetitionInterval (New-TimeSpan -Hours 6))); m = 25 },
      @{ n = 'PSWloader Heartbeat'; a = (New-ScheduledTaskAction -Execute $ps -Argument "$psArgs `"$pf\PSWDiagUpload.ps1`" -HeartbeatDaemon"); t = @((& { $hb = New-ScheduledTaskTrigger -AtStartup; $hb.Delay = 'PT20S'; $hb }), (New-ScheduledTaskTrigger -Once -At (Get-Date).Date -RepetitionInterval (New-TimeSpan -Minutes 10))); m = 0; restart = $true },
      # PSWloader v1.3.2: download + check + install of an update (PSWUpdateRun.ps1 reads update-req\request.json)
      @{ n = 'PSWloader Update'; a = (New-ScheduledTaskAction -Execute $ps -Argument "$psArgs `"$pf\PSWUpdateRun.ps1`""); t = $null; m = 90 })
    $svc = New-Object -ComObject Schedule.Service; $svc.Connect()
    foreach ($d in $defs) {
      if (-not $PSCmdlet.ShouldProcess($d.n, 'register task (SYSTEM, every user may start it)')) { continue }
      # PSWloader v1.3.2: an update started from the Dashboard runs PSWSetup inside the task "PSWloader Update" - registering
      # that task again while it runs could end it (and the install with it); the running definition stays
      if ($d.n -eq 'PSWloader Update' -and (Get-ScheduledTask -TaskName $d.n -ErrorAction SilentlyContinue).State -eq 'Running') { Log "  task $($d.n) is running - kept as it is"; continue }
      $existed = [bool](Get-ScheduledTask -TaskName $d.n -ErrorAction SilentlyContinue)
      $taskSet = if ($d.restart) {
        New-ScheduledTaskSettingsSet -ExecutionTimeLimit ([TimeSpan]::Zero) -MultipleInstances IgnoreNew -AllowStartIfOnBatteries -DontStopIfGoingOnBatteries -StartWhenAvailable -RestartInterval (New-TimeSpan -Minutes 1) -RestartCount 999
      } else {
        & $set $d.m $(if ($d.multi) { $d.multi } else { 'IgnoreNew' })
      }
      $reg = @{ TaskName = $d.n; Action = $d.a; Settings = $taskSet; Principal = (New-ScheduledTaskPrincipal -UserId 'SYSTEM' -LogonType ServiceAccount -RunLevel Highest); Force = $true }
      if ($d.t) { $reg.Trigger = $d.t }
      Register-ScheduledTask @reg | Out-Null
      $t = $svc.GetFolder('\').GetTask($d.n); $sd = $t.GetSecurityDescriptor(4)   # DACL: + read and start for signed-in users
      if ($sd -notmatch '\(A;;[^;]*;;;AU\)') { $t.SetSecurityDescriptor($sd + '(A;;GRGX;;;AU)', 0) }
      if (-not $existed) { Add-Journal ([ordered]@{ c = 'Dashboard'; t = 'task'; name = $d.n }) }; Log "  task $($d.n)" }
    if ($env:SystemDrive -ne 'X:' -and $PSCmdlet.ShouldProcess('PSWloader Heartbeat', 'start silent heartbeat daemon')) {
      try { Start-ScheduledTask -TaskName 'PSWloader Heartbeat' -ErrorAction SilentlyContinue } catch { }
    }
    # entries: Start menu and desktop (all users), not elevated, no console window (headless console host)
    foreach ($lnk in $DashLinks) {
      if (-not $PSCmdlet.ShouldProcess($lnk, 'create shortcut')) { continue }
      $had = Test-Path -LiteralPath $lnk
      $sh = New-Object -ComObject WScript.Shell; $sc = $sh.CreateShortcut($lnk)
      $sc.TargetPath = "$env:SystemRoot\System32\conhost.exe"
      $sc.Arguments = "--headless `"$ps`" -NoProfile -ExecutionPolicy Bypass -WindowStyle Hidden -File `"$pf\PSWDashboard.ps1`""
      $sc.IconLocation = $(if (Test-Path $ico) { "$ico,0" } else { "$env:SystemRoot\System32\shell32.dll,21" }); $sc.Description = 'PSWloader Dashboard - overview, health check, tools and updates'
      $sc.WorkingDirectory = $pf; $sc.WindowStyle = 7; $sc.Save()
      if (-not $had) { Add-Journal ([ordered]@{ c = 'Dashboard'; t = 'file'; path = $lnk; backup = $null }) }; Log "  shortcut $lnk" }
    foreach ($o in $DashOld) { if ((Test-Path -LiteralPath $o) -and $PSCmdlet.ShouldProcess($o, 'remove the old Start-menu entry (now in the Dashboard)')) { Remove-Item -LiteralPath $o -Force; Log "  old entry removed: $o" } }
    # v0.6.4: autostart for every account; the Dashboard itself ends at once when autostart is turned off (HKCU\Software\PSWloader
    # DashboardAutostart = 0, switch under Tools) and waits until the first-sign-in welcome window is closed
    [void](Set-RegValue Dashboard $DashRun 'PSWloader Dashboard' "`"$env:SystemRoot\System32\conhost.exe`" --headless `"$ps`" -NoProfile -ExecutionPolicy Bypass -WindowStyle Hidden -File `"$pf\PSWDashboard.ps1`" -Autostart" 'String')
    if (Test-Path -LiteralPath "$pf\PSWController.exe") {
      if ($PSCmdlet.ShouldProcess('PSWloader Controller', 'register elevated interactive logon task')) {
        $ctrlDisabled = $false
        foreach ($saKey in @('HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Explorer\StartupApproved\Run', 'HKCU:\SOFTWARE\Microsoft\Windows\CurrentVersion\Explorer\StartupApproved\Run')) {
          try {
            $saBytes = (Get-ItemProperty -LiteralPath $saKey -Name 'PSWloader Controller' -ErrorAction SilentlyContinue).'PSWloader Controller'
            if ($saBytes -is [byte[]] -and $saBytes.Length -gt 0 -and (($saBytes[0] -band 1) -eq 1)) { $ctrlDisabled = $true }
          } catch { }
        }
        $ctrlExisted = $null -ne (Get-ScheduledTask -TaskName 'PSWloader Controller' -ErrorAction SilentlyContinue)
        if ($ctrlExisted -and (Get-ScheduledTask -TaskName 'PSWloader Controller' -ErrorAction SilentlyContinue).State -eq 'Disabled') { $ctrlDisabled = $true }
        $ctrlTrg = New-ScheduledTaskTrigger -AtLogOn; $ctrlTrg.Delay = 'PT3S'
        $ctrlAct = New-ScheduledTaskAction -Execute "$pf\PSWController.exe"
        $ctrlPrn = New-ScheduledTaskPrincipal -GroupId 'S-1-5-32-545' -RunLevel Highest
        $ctrlSet = New-ScheduledTaskSettingsSet -ExecutionTimeLimit ([TimeSpan]::Zero) -MultipleInstances IgnoreNew -AllowStartIfOnBatteries -DontStopIfGoingOnBatteries
        Register-ScheduledTask -TaskName 'PSWloader Controller' -Action $ctrlAct -Trigger $ctrlTrg -Principal $ctrlPrn -Settings $ctrlSet -Force | Out-Null
        $ct = $svc.GetFolder('\').GetTask('PSWloader Controller'); $csd = $ct.GetSecurityDescriptor(4)
        if ($csd -notmatch '\(A;;[^;]*;;;AU\)') { $ct.SetSecurityDescriptor($csd + '(A;;GRGX;;;AU)', 0) }
        if ($ctrlDisabled) { Disable-ScheduledTask -TaskName 'PSWloader Controller' -ErrorAction SilentlyContinue | Out-Null }
        if (-not $ctrlExisted) { Add-Journal ([ordered]@{ c = 'Dashboard'; t = 'task'; name = 'PSWloader Controller' }) }
        Remove-ItemProperty -Path $DashRun -Name 'PSWloader Controller' -ErrorAction SilentlyContinue
        Log "  task PSWloader Controller (RunLevel=Highest, AtLogOn PT3S)"
      }
    }
    if ($PSCmdlet.ShouldProcess('HKLM:\SOFTWARE\PSWloader\Controller', 'grant Builtin\Users read/write ACL for shared controller settings')) {
      try {
        if (-not (Test-Path -LiteralPath 'HKLM:\SOFTWARE\PSWloader\Controller')) { New-Item -Path 'HKLM:\SOFTWARE\PSWloader\Controller' -Force | Out-Null }
        $rkCtrl = [Microsoft.Win32.Registry]::LocalMachine.OpenSubKey('SOFTWARE\PSWloader\Controller', [Microsoft.Win32.RegistryKeyPermissionCheck]::ReadWriteSubTree, [System.Security.AccessControl.RegistryRights]::ChangePermissions -bor [System.Security.AccessControl.RegistryRights]::ReadPermissions)
        if ($rkCtrl) {
          $cAcl = $rkCtrl.GetAccessControl()
          $uSid = New-Object System.Security.Principal.SecurityIdentifier('S-1-5-32-545')
          $cRule = New-Object System.Security.AccessControl.RegistryAccessRule(
            $uSid,
            ([System.Security.AccessControl.RegistryRights]::ReadKey -bor [System.Security.AccessControl.RegistryRights]::SetValue),
            [System.Security.AccessControl.InheritanceFlags]::ContainerInherit,
            [System.Security.AccessControl.PropagationFlags]::None,
            [System.Security.AccessControl.AccessControlType]::Allow)
          $cAcl.SetAccessRule($cRule)
          $rkCtrl.SetAccessControl($cAcl)
          $rkCtrl.Close()
        }
      } catch { LogWarn "Controller shared registry ACL skipped: $($_.Exception.Message)" }
    }
    if ((Test-Path -LiteralPath "$pf\PSWDiagUpload.ps1") -and $PSCmdlet.ShouldProcess("$pf\PSWDiagUpload.ps1", 'initialize diagnostics settings')) {
      try { & $ps -NoProfile -NonInteractive -ExecutionPolicy Bypass -File "$pf\PSWDiagUpload.ps1" -InitIdOnly | Out-Null; Log '  diagnostics settings initialized' } catch { LogWarn "diagnostics init skipped: $($_.Exception.Message)" }
    }
    if (-not $FromSetupComplete -and -not (Test-Path -LiteralPath 'C:\PSWSetup\Update\reboot-pending.txt') -and $PSCmdlet.ShouldProcess('PSWloader Check', 'first check')) { Start-ScheduledTask -TaskName 'PSWloader Check' -ErrorAction SilentlyContinue }
  }
}
$Comp.Bluetooth = @{ Default = $true; Phase = 2   # v0.6.0: ps5btx 0.7 - Salina xHCI 104D:9108 + IW620 Bluetooth as Bluetooth extensible transport (inbox BthMini)
  Detect = { [ordered]@{ DriverCurrent = Test-DriverCurrent 'ps5btx' 'drivers/ps5btx/ps5btx.sys' } }
  Install = { if ((Test-Path (Join-Path $Payload 'drivers/ps5btx/ps5btx.inf')) -and (-not (Test-DriverCurrent 'ps5btx' 'drivers/ps5btx/ps5btx.sys') -or $Force)) { Install-DriverPackage Bluetooth 'drivers/ps5btx' 'ps5btx.inf' -ReinstallAtBootHwId $(if (Test-Ps5BtxBound) { 'PCI\VEN_104D&DEV_9108' } else { '' }) } }
}
$Comp.Display = @{ Default = $false; Phase = 2   # v0.6.2: off by default - the resolution is chosen in Windows Settings (GPU driver 0.7.216.1230); v0.6.0 (PSWloader v1.2, firmware r5.27): Start-menu entry "PSWloader Display" - choose the resolution
  Detect = { [ordered]@{ Script = Test-FileHashIs "$env:ProgramData\PSWloader\psw-display.ps1" (Get-PayloadEntry 'scripts/psw-display.ps1').sha256
                         Shortcut = Test-Path "$env:ProgramData\Microsoft\Windows\Start Menu\Programs\PSWloader Display.lnk" } }
  Install = {
    $dst = "$env:ProgramData\PSWloader\psw-display.ps1"
    Install-PayloadFile Display 'scripts/psw-display.ps1' $dst | Out-Null
    $lnk = "$env:ProgramData\Microsoft\Windows\Start Menu\Programs\PSWloader Display.lnk"
    if ($PSCmdlet.ShouldProcess($lnk, 'create Start-menu shortcut (runs as administrator)')) {
      $sh = New-Object -ComObject WScript.Shell; $s = $sh.CreateShortcut($lnk)
      $s.TargetPath = "$env:SystemRoot\System32\WindowsPowerShell\v1.0\powershell.exe"
      $s.Arguments = "-NoProfile -ExecutionPolicy Bypass -WindowStyle Hidden -File `"$dst`""
      $s.IconLocation = "$env:SystemRoot\System32\shell32.dll,15"; $s.Description = 'Choose the screen resolution PSWloader starts'
      $s.WindowStyle = 7; $s.Save()
      $b = [IO.File]::ReadAllBytes($lnk); $b[0x15] = $b[0x15] -bor 0x20; [IO.File]::WriteAllBytes($lnk, $b)   # LinkFlags RunAsUser = run as administrator
      Add-Journal ([ordered]@{ c = 'Display'; t = 'file'; path = $lnk; backup = $null }); Log "  shortcut $lnk" }
  }
}
$Comp.Remote = @{ Default = $false; Phase = 2   # OPTIONAL (test stick: -Include Remote): OpenSSH server + key from payload\remote\authorized_keys
  Detect = { [ordered]@{ Sshd = [bool](Get-Service sshd -ErrorAction SilentlyContinue); Key = Test-Path "$env:ProgramData\ssh\administrators_authorized_keys" } }
  Install = {
    $keySrc = Join-Path $Payload 'remote\authorized_keys'
    if (-not (Test-Path $keySrc)) { throw 'Remote: payload\remote\authorized_keys missing (public key only)' }
    if (-not (Get-Service sshd -ErrorAction SilentlyContinue)) {
      $zip = Test-PayloadFile (Get-PayloadEntry 'remote/OpenSSH-Win64.zip'); $dst = "$env:ProgramFiles\OpenSSH"
      Expand-Archive -LiteralPath $zip -DestinationPath "$Data\openssh" -Force
      New-Item -ItemType Directory -Force $dst | Out-Null; Copy-Item "$Data\openssh\OpenSSH-Win64\*" $dst -Recurse -Force
      & powershell.exe -NoProfile -ExecutionPolicy Bypass -File "$dst\install-sshd.ps1" | Out-Null
      Add-Journal ([ordered]@{ c = 'Remote'; t = 'script'; file = "$dst\uninstall-sshd.ps1"; args = @() }) }
    Set-Service sshd -StartupType Automatic
    if (-not (Get-NetFirewallRule -Name sshd-in -ErrorAction SilentlyContinue)) {
      New-NetFirewallRule -Name sshd-in -DisplayName 'OpenSSH Server (sshd)' -Direction Inbound -Protocol TCP -LocalPort 22 -Action Allow | Out-Null
      Add-Journal ([ordered]@{ c = 'Remote'; t = 'fwrule'; name = 'sshd-in' }) }
    Start-Service sshd   # creates C:\ProgramData\ssh
    $ak = "$env:ProgramData\ssh\administrators_authorized_keys"; Copy-Item $keySrc $ak -Force
    Invoke-Tool icacls.exe @($ak, '/inheritance:r', '/grant', '*S-1-5-32-544:F', '/grant', '*S-1-5-18:F') | Out-Null
    Restart-Service sshd; Log '  sshd running, administrators_authorized_keys set'
    $ipf = Join-Path $Payload 'remote\static-ip.txt'   # optional, test stick only: "192.0.2.10/24 192.0.2.1 192.0.2.1" (address/prefix gateway dns)
    if (Test-Path $ipf) {
      $ip, $gw, $dns = (Get-Content $ipf -TotalCount 1).Trim() -split '\s+'; $addr, $len = $ip -split '/'
      $nic = Get-NetAdapter | Where-Object { $_.DriverFileName -match 'ps5gbe' -or $_.InterfaceDescription -match 'PS5' } | Select-Object -First 1
      if (-not $nic) { Log '  static IP: no ps5gbe adapter yet - skipped' }
      elseif (-not (Get-NetIPAddress -InterfaceIndex $nic.ifIndex -IPAddress $addr -ErrorAction SilentlyContinue)) {
        Set-NetIPInterface -InterfaceIndex $nic.ifIndex -Dhcp Disabled
        Get-NetIPAddress -InterfaceIndex $nic.ifIndex -AddressFamily IPv4 -ErrorAction SilentlyContinue | Remove-NetIPAddress -Confirm:$false -ErrorAction SilentlyContinue
        New-NetIPAddress -InterfaceIndex $nic.ifIndex -IPAddress $addr -PrefixLength ([int]$len) -DefaultGateway $gw | Out-Null
        Set-DnsClientServerAddress -InterfaceIndex $nic.ifIndex -ServerAddresses $dns
        Add-Journal ([ordered]@{ c = 'Remote'; t = 'note'; name = "static IP $ip on $($nic.Name) (undo: DHCP by hand)" }); Log "  static IP $ip gw $gw dns $dns on $($nic.Name)" } }
  }
}
$Comp.Monitor = @{ Default = $true; Phase = 2   # monitor name + modes from the maker's monitor INF: Windows Update, ONLY class Monitor (other WU drivers stay blocked)
  Detect = { $m = @(Get-PnpDevice -Class Monitor -PresentOnly -ErrorAction SilentlyContinue); [ordered]@{ MonitorDriver = ($m.Count -eq 0 -or @($m | Where-Object FriendlyName -match '^Generic( PnP)? Monitor$').Count -eq 0) } }
  Install = {
    # v0.5.1: the WU search/download/install runs in a background job; with nobody signed in (SetupComplete) it gets
    # a hard 60 s limit, then the job is stopped and the generic monitor name stays (a later PSWSetup run retries).
    $limit = if ($FromSetupComplete -or -not @(Get-Process explorer -ErrorAction SilentlyContinue).Count) { 60 } else { 600 }
    $apply = $PSCmdlet.ShouldProcess('monitor drivers', 'download + install from Windows Update')
    $job = Start-Job -ArgumentList $apply -ScriptBlock { param($apply)
      try { $s = New-Object -ComObject Microsoft.Update.Session; $r = $s.CreateUpdateSearcher().Search("IsInstalled=0 and Type='Driver'")
        $col = New-Object -ComObject Microsoft.Update.UpdateColl
        foreach ($u in $r.Updates) { if ($u.DriverClass -eq 'Monitor') { [void]$col.Add($u); "I  monitor driver offered: $($u.Title)" } }
        if ($col.Count -eq 0) { 'I  no monitor driver offered by Windows Update (generic monitor name stays; harmless)'; return }
        if ($apply) {
          $d = $s.CreateUpdateDownloader(); $d.Updates = $col; [void]$d.Download()
          $i = $s.CreateUpdateInstaller(); $i.Updates = $col; $ir = $i.Install()
          for ($k = 0; $k -lt $col.Count; $k++) { $rc = $ir.GetUpdateResult($k).ResultCode; "I  $($col.Item($k).Title) -> result $rc"; if ($rc -ne 2) { "Wmonitor driver $($col.Item($k).Title) result $rc" } } } }
      catch { "Wmonitor driver via Windows Update skipped: $($_.Exception.Message) (offline? harmless)" } }
    $done = Wait-Job $job -Timeout $limit
    foreach ($line in @(Receive-Job $job -ErrorAction SilentlyContinue)) { if ("$line".StartsWith('W')) { LogWarn "$line".Substring(1) } else { Log "$line".Substring(1) } }
    if (-not $done) { LogWarn "monitor driver via Windows Update stopped after $limit s (slow or no network; generic monitor name stays, run PSWSetup again later)"; Stop-Job $job }
    Remove-Job $job -Force
  }
}
$Comp.Signing = @{ Default = $true; Phase = 2   # runs last: deletes our private signing key (certificates stay trusted)
  Detect = { [ordered]@{ NoPrivateKey = -not @(Get-ChildItem Cert:\LocalMachine\My | Where-Object { $_.Subject -like 'CN=PS5 Windows Setup local driver signing*' }).Count } }
  Install = { Remove-SignKeys }
}
$Comp.Storage.Default = @(Get-NvmeInstanceKeys).Count -gt 0
function Get-BootDiskIsSandisk { try { $d = Get-Partition -DriveLetter C | Get-Disk; return ($d.BusType -eq 'NVMe' -or $d.FriendlyName -match 'SanDisk|Optimus') } catch { return $false } }

# ================================================================ uninstall = replay the journal backwards
function Undo-Journal([string[]]$Only) {
  $j = @(Get-Journal); [array]::Reverse($j); $keep = @()
  foreach ($e in $j) {
    if ($Only.Count -and $e.c -notin $Only) { $keep += $e; continue }
    if ($e.c -eq 'Storage') { & $Comp.Storage.Guard }
    try {
      switch ($e.t) {
        'reg' { if ($null -eq $e.old) { Remove-ItemProperty -LiteralPath $e.rk -Name $e.name -ErrorAction SilentlyContinue } else { New-ItemProperty -LiteralPath $e.rk -Name $e.name -Value $e.old -PropertyType $e.oldKind -Force | Out-Null } }
        'key' { Remove-Item -LiteralPath $e.rk -Recurse -Force -ErrorAction SilentlyContinue }
        'delkey' { New-Item -Path $e.rk -Force | Out-Null; foreach ($p in $e.oldValues.PSObject.Properties) { New-ItemProperty -LiteralPath $e.rk -Name $p.Name -Value $p.Value.v -PropertyType $p.Value.k -Force | Out-Null } }
        'bcd' { if ($e.old -eq 'absent') { Invoke-Tool bcdedit.exe @('/deletevalue', $e.id, $e.name) | Out-Null } elseif ($e.name -ne 'bootstatuspolicy') { Invoke-Tool bcdedit.exe @('/set', $e.id, $e.name, $(if ($e.old -eq '1') { 'on' } else { 'off' })) | Out-Null } }
        'service' { Invoke-Tool sc.exe @('config', $e.name, 'start=', 'disabled') | Out-Null; Invoke-Tool sc.exe @('delete', $e.name) | Out-Null }
        'file' { Move-Item -LiteralPath $e.path "$($e.path).removed-$(Get-Date -Format yyyyMMddHHmmss)" -Force -ErrorAction SilentlyContinue
                 if ($e.backup -and (Test-Path -LiteralPath $e.backup)) { Move-Item -LiteralPath $e.backup $e.path -Force } }
        'driver' { Invoke-Tool pnputil.exe @('/delete-driver', $e.oem, '/uninstall', '/force') 300 | Out-Null }
        'cert' { Remove-Item -LiteralPath "Cert:\LocalMachine\$($e.store)\$($e.thumb)" -ErrorAction SilentlyContinue }
        'task' { Unregister-ScheduledTask -TaskName $e.name -Confirm:$false -ErrorAction SilentlyContinue }
        'script' { if (Test-Path -LiteralPath $e.file) { & powershell.exe -NoProfile -ExecutionPolicy Bypass -File $e.file @($e.args) | Out-Null } }
        'power' { Invoke-Tool powercfg.exe @('/setacvalueindex', 'SCHEME_CURRENT', $e.sub, $e.name, "$($e.old[0])") | Out-Null; Invoke-Tool powercfg.exe @('/setdcvalueindex', 'SCHEME_CURRENT', $e.sub, $e.name, "$($e.old[1])") | Out-Null }
        'hibernate' { Invoke-Tool powercfg.exe @('/hibernate', 'on') | Out-Null }
        'fwrule' { Remove-NetFirewallRule -Name $e.name -ErrorAction SilentlyContinue }
        'removedservice' { Log "  note: $($e.name) is not recreated (the SDK creates it on demand)" }
      }
      Log "  undone $($e.c) $($e.t) $($e.rk)$($e.name)$($e.path)$($e.oem)"
    } catch { Log "  UNDO FAILED $($e.c) $($e.t): $($_.Exception.Message)"; $keep += $e }
  }
  [array]::Reverse($keep); ConvertTo-Json -InputObject @($keep) -Depth 6 | Set-Content -LiteralPath $JournalFile -Encoding UTF8
}

# ================================================================ SYSTEM hop (admin process -> one-shot SYSTEM task, log mirrored)
function Invoke-AsSystem {
  if (-not $LogPath) { $script:LogPath = New-RunLog }
  $argList = @('-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', "`"$PSCommandPath`"", '-Mode', $Mode, '-LogPath', "`"$LogPath`"", '-Root', "`"$Root`"")
  if ($Components.Count) { $argList += @('-Components', ($Components -join ',')) }
  if ($Include.Count) { $argList += @('-Include', ($Include -join ',')) }
  if ($Force) { $argList += '-Force' }; if ($Quiet) { $argList += '-Quiet' }; if ($NoRestart) { $argList += '-NoRestart' }
  $name = 'PSWSetup-Run'
  $a = New-ScheduledTaskAction -Execute "$PSHOME\powershell.exe" -Argument ($argList -join ' ')
  $p = New-ScheduledTaskPrincipal -UserId 'SYSTEM' -LogonType ServiceAccount -RunLevel Highest
  Register-ScheduledTask -TaskName $name -Action $a -Principal $p -Settings (New-ScheduledTaskSettingsSet -ExecutionTimeLimit (New-TimeSpan -Hours 1) -AllowStartIfOnBatteries -DontStopIfGoingOnBatteries) -Force | Out-Null
  $pos = if (Test-Path $LogPath) { (Get-Item $LogPath -ErrorAction SilentlyContinue).Length } else { 0 }
  $hopStart = Get-Date
  Start-ScheduledTask -TaskName $name; Start-Sleep -Seconds 2
  do {
    Start-Sleep -Milliseconds 700
    if (Test-Path $LogPath) {
      $fs = $null; $sr = $null
      try {
        $fs = [IO.File]::Open($LogPath, 'Open', 'Read', 'ReadWrite')
        $fs.Position = $pos; $sr = New-Object IO.StreamReader($fs)
        $txt = $sr.ReadToEnd(); $pos = $fs.Position
        if ($txt) { Write-Host -NoNewline $txt }
      } catch { } finally {
        if ($sr) { $sr.Close() } elseif ($fs) { $fs.Close() }
      }
    }
    $state = (Get-ScheduledTask -TaskName $name -ErrorAction SilentlyContinue).State
    if (((Get-Date) - $hopStart).TotalSeconds -ge 300) {
      try { Stop-ScheduledTask -TaskName $name -ErrorAction SilentlyContinue } catch { }
      Write-Host "PSWSetup-Run timed out after 300 s"
      break
    }
  } while ($state -eq 'Running' -or $state -eq 'Queued')
  $rc = (Get-ScheduledTaskInfo -TaskName $name).LastTaskResult
  Unregister-ScheduledTask -TaskName $name -Confirm:$false
  exit $rc
}

# ================================================================ main
$Components = @($Components -split ',' | ForEach-Object { $_.Trim() } | Where-Object { $_ })
$Include = @($Include -split ',' | ForEach-Object { $_.Trim() } | Where-Object { $_ })
$bad = @(($Components + $Include) | Where-Object { $_ -notin $Comp.Keys }); if ($bad.Count) { throw "unknown component(s): $($bad -join ', ') - known: $($Comp.Keys -join ', ')" }
# v0.6.2: machine-readable result for the first sign-in message (psw-firstlogin-status.ps1): the component
# being installed now (for the 20-minute limit), components that failed (with the reason) and those still incomplete
$script:Failed = [ordered]@{}; $script:Current = ''
function Write-SetupResult([int]$Exit = -1, [string]$Reason = '') {
  try {
    $inc = [ordered]@{}; if ($script:Incomplete) { $inc = $script:Incomplete }
    New-Item -ItemType Directory -Force -Path $Data -WhatIf:$false -ErrorAction SilentlyContinue | Out-Null
    [ordered]@{ version = $SetupVersion; time = (Get-Date -Format s); exit = $Exit; current = $script:Current; failed = $script:Failed
                incomplete = $inc; error = $Reason; log = $LogPath } | ConvertTo-Json -Depth 4 |
      Set-Content -LiteralPath (Join-Path $Data 'setup-result.json') -Encoding UTF8 -WhatIf:$false
  } catch { }
}
$isSystem = [Security.Principal.WindowsIdentity]::GetCurrent().User.Value -eq 'S-1-5-18'
if ($Mode -ne 'Detect' -and -not $isSystem -and -not $NoSystemHop -and -not $WhatIfPreference) { Invoke-AsSystem }
if (-not $LogPath -and $Mode -ne 'Detect') { $LogPath = New-RunLog }
$sel = if ($Components.Count) { $Components } else { @($Comp.Keys | Where-Object { $Comp[$_].Default -or $_ -in $Include }) }
Log "PSWloader Setup $SetupVersion mode=$Mode components=$($sel -join ',') system=$isSystem resume=$Resume log=$LogPath"
if ($Resume) { Log '==== continuing after the phase-1 restart ====' }
Write-SystemReport
$rc = 0
try {
  switch ($Mode) {
    'Detect' { foreach ($c in $sel) { $r = & $Comp[$c].Detect; $ok = -not ($r.Values -contains $false)
        Log ('{0,-10} {1,-8} {2}' -f $c, $(if ($ok) { 'ok' } else { 'missing' }), (($r.GetEnumerator() | ForEach-Object { "$($_.Name)=$($_.Value)" }) -join ' ')) } }
    'Install' {
      # v0.5.12: a stick filled from a downloaded zip carries the downloaded-file mark (Zone.Identifier) on every payload file;
      # it is removed, so no Windows security prompt can wait invisibly before the first sign-in
      if (-not $SkipUnblock) {
        $hasZone = Test-Path -LiteralPath "$PSCommandPath`:Zone.Identifier" -ErrorAction SilentlyContinue
        if ($hasZone -or -not $Quiet) {
          Get-ChildItem -LiteralPath $Root -Recurse -File -ErrorAction SilentlyContinue | Unblock-File -ErrorAction SilentlyContinue
        }
      }
      if (-not $Resume -and $Root -ne "$Data\installer" -and $PSCmdlet.ShouldProcess("$Data\installer", 'copy setup for the resume after reboot')) {
        if (Test-Path "$Data\installer") { Remove-Item "$Data\installer" -Recurse -Force }
        New-Item -ItemType Directory -Force "$Data\installer" | Out-Null
        foreach ($d in 'engine', 'payload') { Copy-Item (Join-Path $Root $d) "$Data\installer\$d" -Recurse -Force }
        Get-ChildItem $Root -File | Copy-Item -Destination "$Data\installer" -Force }
      $sbActive = $false; try { $sbActive = [bool](Confirm-SecureBootUEFI) } catch { }; $phase = if ($sbActive -or (Test-TestModeActive)) { 2 } else { 1 }
      Log "phase $phase (test signing active in this boot: $(Test-TestModeActive))"
      $spanPct = if ($PctEnd -gt $PctStart) { $PctEnd - $PctStart } else { 0 }
      $selCount = [Math]::Max(1, $sel.Count)
      $ci = 0
      foreach ($c in $sel) {
        if (Test-CancelRequested) { Log "Cancelled by user before component $c"; throw 'Cancelled by user' }
        $cPct = if ($spanPct -gt 0) { $PctStart + [int](($spanPct * 0.78) * $ci / $selCount) } else { 0 }
        $ci++
        if ($phase -eq 1 -and $Comp[$c].Phase -ne 1) { continue }
        Write-SetupProgress $cPct "Checking component $c ($ci/$selCount)" "Detecting $c"
        $r = & $Comp[$c].Detect; $ok = -not ($r.Values -contains $false)
        if ($ok -and -not $Force -and $c -ne 'Preflight') { Log "skip $c (already installed)"; continue }
        Log "install $c"; $script:Current = $c; Write-SetupResult
        Write-SetupProgress $cPct "Updating component $c ($ci/$selCount)" "Installing $c"
        # v0.6.2: in phase 2 a failing component no longer stops the others - it is logged and reported in
        # setup-result.json; the preflight (not a PS5 / unsupported Windows) and phase 1 still stop the setup
        if ($phase -eq 2 -and $c -ne 'Preflight') {
          try { if ($Comp[$c].Guard) { & $Comp[$c].Guard }; & $Comp[$c].Install }
          catch {
            if ($_.Exception.Message -eq 'Cancelled by user') { throw }
            $script:Failed[$c] = $_.Exception.Message; LogError "$c failed: $($_.Exception.Message) - continuing with the other components"
          }
        } else { if ($Comp[$c].Guard) { & $Comp[$c].Guard }; & $Comp[$c].Install } }
      $script:Current = '' 
      if ($phase -eq 1) {
        $resumeArgs = "-NoProfile -ExecutionPolicy Bypass -File `"$Data\installer\engine\PSWSetup.ps1`" -Mode Install -Resume -Root `"$Data\installer`" -LogPath `"$LogPath`""
        if ($Include.Count) { $resumeArgs += " -Include $($Include -join ',')" }; if ($Components.Count) { $resumeArgs += " -Components $($Components -join ',')" }
        if ($FromSetupComplete) { $resumeArgs += ' -FromSetupComplete' }   # v0.6.1: phase 2 still knows it is a new installation (welcome window)
        $t = New-ScheduledTaskTrigger -AtStartup; $t.Delay = 'PT45S'
        Register-Task Setup 'PSWSetup-Resume' (New-ScheduledTaskAction -Execute "$PSHOME\powershell.exe" -Argument $resumeArgs) $t `
          (New-ScheduledTaskSettingsSet -ExecutionTimeLimit (New-TimeSpan -Hours 1) -AllowStartIfOnBatteries -DontStopIfGoingOnBatteries)
        Log 'PHASE 1 DONE - restart Windows; setup continues by itself after the restart (log: this file)'; $rc = 3010
        if ($Quiet -and -not $NoRestart) { Invoke-Tool shutdown.exe @('/r', '/t', '20', '/c', 'PSWloader Setup: phase 2 after restart') | Out-Null }
      } else {
        Remove-SignKeys
        # Install silent boot-time auto-update checker + version metadata for future updates
        try {
          $chkSrc = Join-Path $Payload 'updater\PSWUpdateCheck.ps1'
          if (Test-Path -LiteralPath $chkSrc) {
            $updDir = Join-Path $Data 'updater'
            New-Item -ItemType Directory -Path $updDir -Force | Out-Null
            $chkDst = Join-Path $updDir 'PSWUpdateCheck.ps1'
            Copy-Item -LiteralPath $chkSrc -Destination $chkDst -Force
            $cfgPath = Join-Path $Data 'updater.json'
            if (-not (Test-Path -LiteralPath $cfgPath)) {
              [ordered]@{ autoCheck = $true; repo = 'mr-Native/PSWloader' } | ConvertTo-Json -Depth 3 | Set-Content -LiteralPath $cfgPath -Encoding UTF8
            }
            $uAct = New-ScheduledTaskAction -Execute "$env:SystemRoot\System32\WindowsPowerShell\v1.0\powershell.exe" `
              -Argument "-NoProfile -WindowStyle Hidden -ExecutionPolicy Bypass -File `"$chkDst`""
            $uTrg = New-ScheduledTaskTrigger -AtLogOn; $uTrg.Delay = 'PT25S'
            $uPrn = New-ScheduledTaskPrincipal -GroupId 'S-1-5-32-545' -RunLevel Limited
            $uSet = New-ScheduledTaskSettingsSet -AllowStartIfOnBatteries -DontStopIfGoingOnBatteries -StartWhenAvailable -ExecutionTimeLimit (New-TimeSpan -Minutes 5)
            Register-ScheduledTask -TaskName 'PSWloader Update Check' -Action $uAct -Trigger $uTrg -Principal $uPrn -Settings $uSet -Force -ErrorAction Stop | Out-Null
            Log '  auto-update checker installed (PSWloader Update Check)'
          }
          $pkgVer = Join-Path $Payload 'version.json'
          $verDst = Join-Path $Data 'version.json'
          if ((Test-Path -LiteralPath $pkgVer) -and -not (Test-Path -LiteralPath $verDst)) {
            Copy-Item -LiteralPath $pkgVer -Destination $verDst -Force
          }
        } catch { LogWarn "auto-update checker setup skipped: $($_.Exception.Message)" }
        # v0.6.1: new installations only - a one-time welcome window (Buy Me a Coffee / Close) at the first
        # sign-in after the restart that follows the driver installation (psw-welcome.ps1 waits for a boot newer than now)
        # v0.6.2: on an existing Windows (setup run by hand) the Start pins of the current accounts: psw-startpins.ps1 at the next
        # sign-ins (export + append, policy once, removed again); a new installation pins through the default profile (BootMenu)
        # v0.6.2: "PSWloader Display" is gone (Windows Settings chooses the resolution with GPU driver 0.7.216.1230)
        if ('Display' -notin $sel) { foreach ($old in "$env:ProgramData\Microsoft\Windows\Start Menu\Programs\PSWloader Display.lnk", "$env:ProgramData\PSWloader\psw-display.ps1") {
            if (Test-Path -LiteralPath $old) { Remove-Item -LiteralPath $old -Force -ErrorAction SilentlyContinue; Log "  removed $old" } } }
        if (-not $FromSetupComplete -and (Get-PayloadEntry 'scripts/psw-startpins.ps1')) {
          try {
            $pDst = Join-Path $Data 'psw-startpins.ps1'
            Install-PayloadFile BootMenu 'scripts/psw-startpins.ps1' $pDst | Out-Null
            Register-ScheduledTask -TaskName 'PSWloader Start pins' -Force -ErrorAction Stop `
              -Action (New-ScheduledTaskAction -Execute "$env:SystemRoot\System32\WindowsPowerShell\v1.0\powershell.exe" -Argument "-NoProfile -WindowStyle Hidden -ExecutionPolicy Bypass -File `"$pDst`"") `
              -Trigger (New-ScheduledTaskTrigger -AtLogOn) -Principal (New-ScheduledTaskPrincipal -GroupId 'S-1-5-32-545' -RunLevel Highest) `
              -Settings (New-ScheduledTaskSettingsSet -AllowStartIfOnBatteries -DontStopIfGoingOnBatteries -ExecutionTimeLimit (New-TimeSpan -Minutes 5)) | Out-Null
            Log '  Start pins task registered (PSWloader Start pins)'
          } catch { LogWarn "Start pins skipped: $($_.Exception.Message)" }
        }
        if ($FromSetupComplete -and (Get-PayloadEntry 'scripts/psw-welcome.ps1')) {
          try {
            $wDst = Join-Path $Data 'psw-welcome.ps1'
            Install-PayloadFile Welcome 'scripts/psw-welcome.ps1' $wDst | Out-Null
            $wAct = New-ScheduledTaskAction -Execute "$env:SystemRoot\System32\WindowsPowerShell\v1.0\powershell.exe" `
              -Argument "-NoProfile -WindowStyle Hidden -ExecutionPolicy Bypass -File `"$wDst`" -Welcome -After $((Get-Date).ToFileTimeUtc())"
            $wTrg = New-ScheduledTaskTrigger -AtLogOn; $wTrg.Delay = 'PT5S'
            $wPrn = New-ScheduledTaskPrincipal -GroupId 'S-1-5-32-545' -RunLevel Highest
            $wSet = New-ScheduledTaskSettingsSet -AllowStartIfOnBatteries -DontStopIfGoingOnBatteries -ExecutionTimeLimit (New-TimeSpan -Hours 2)
            Register-ScheduledTask -TaskName 'PSWloader Welcome' -Action $wAct -Trigger $wTrg -Principal $wPrn -Settings $wSet -Force -ErrorAction Stop | Out-Null
            Log '  welcome window registered (PSWloader Welcome, first sign-in after the next restart)'
          } catch { LogWarn "welcome window skipped: $($_.Exception.Message)" }
        }
        # v1.3.4: PS5 unified RAM + Shared VRAM optimization (target <= 1.5 GB idle + max gaming VRAM headroom; warm-restart safe)
        try {
          foreach ($rp in @(
            @('HKLM:\SOFTWARE\Policies\Microsoft\Dsh', 'AllowNewsAndInterests', 0),
            @('HKLM:\SOFTWARE\Policies\Microsoft\Windows\Windows Feeds', 'EnableFeeds', 0),
            @('HKLM:\SOFTWARE\Policies\Microsoft\Edge', 'StartupBoostEnabled', 0),
            @('HKLM:\SOFTWARE\Policies\Microsoft\Edge', 'BackgroundModeEnabled', 0),
            @('HKLM:\SOFTWARE\Microsoft\Avalon.Graphics', 'DisableHWAcceleration', 1),
            @('HKLM:\SOFTWARE\Policies\Microsoft\Windows\System', 'EnableActivityFeed', 0),
            @('HKLM:\SOFTWARE\Policies\Microsoft\Windows\System', 'PublishUserActivities', 0),
            @('HKLM:\SOFTWARE\Policies\Microsoft\Windows\System', 'UploadUserActivities', 0),
            @('HKLM:\SOFTWARE\Policies\Microsoft\Windows\WindowsCopilot', 'TurnOffWindowsCopilot', 1),
            @('HKLM:\SOFTWARE\Policies\Microsoft\Windows\Windows Search', 'AllowCortana', 0),
            @('HKLM:\SOFTWARE\Policies\Microsoft\Windows\Windows Search', 'AllowCloudSearch', 0),
            @('HKLM:\SOFTWARE\Policies\Microsoft\Windows\Windows Search', 'DisableWebSearch', 1),
            @('HKLM:\SOFTWARE\Policies\Microsoft\Windows\Windows Search', 'ConnectedSearchUseWeb', 0),
            @('HKLM:\SOFTWARE\Policies\Microsoft\Windows\Windows Search', 'AllowSearchToUseLocation', 0),
            @('HKLM:\SOFTWARE\Policies\Microsoft\Windows\Explorer', 'DisableSearchBoxSuggestions', 1),
            @('HKLM:\SOFTWARE\Policies\Microsoft\Windows\DeliveryOptimization', 'DODownloadMode', 0),
            @('HKLM:\SYSTEM\CurrentControlSet\Control\Session Manager\Memory Management', 'LargeSystemCache', 0),
            @('HKLM:\SYSTEM\CurrentControlSet\Control\Session Manager\Memory Management', 'DisablePagingExecutive', 0),
            @('HKLM:\SYSTEM\CurrentControlSet\Control\Session Manager\Memory Management', 'ClearPageFileAtShutdown', 0),
            @('HKLM:\SYSTEM\CurrentControlSet\Control\GraphicsDrivers', 'PlatformSupportMiracast', 0),
            @('HKLM:\SYSTEM\CurrentControlSet\Control', 'SvcHostSplitThresholdInKB', 67108864)
          )) {
            if (-not (Test-Path $rp[0])) { New-Item -Path $rp[0] -Force | Out-Null }
            Set-ItemProperty -Path $rp[0] -Name $rp[1] -Value $rp[2] -Type DWord -ErrorAction SilentlyContinue
          }
          foreach ($mmSw in @('MemoryCompression','PageCombining','ApplicationLaunchPrefetching','ApplicationPreLaunch','OperationAPI')) {
            try { $mmP = @{ $mmSw = $true; ErrorAction = 'SilentlyContinue' }; Disable-MMAgent @mmP } catch { }
          }
          try {
            $pfKey = 'HKLM:\SYSTEM\CurrentControlSet\Control\Session Manager\Memory Management\PrefetchParameters'
            if (-not (Test-Path $pfKey)) { New-Item -Path $pfKey -Force -ErrorAction SilentlyContinue | Out-Null }
            Set-ItemProperty -Path $pfKey -Name 'EnableSuperfetch' -Value 0 -Type DWord -Force -ErrorAction SilentlyContinue
          } catch { }
          Set-Service -Name 'SysMain' -StartupType Disabled -ErrorAction SilentlyContinue
          try { Set-ItemProperty -Path 'HKLM:\SYSTEM\CurrentControlSet\Services\SysMain' -Name 'Start' -Value 4 -Type DWord -Force -ErrorAction SilentlyContinue } catch { }
          if (-not $FromSetupComplete) { & sc.exe stop SysMain 2>$null | Out-Null }
          foreach ($svcName in @('WSearch','DiagTrack','dmwappushservice','MapsBroker','RetailDemo','lfsvc','DPS','WdiServiceHost','WdiSystemHost','PcaSvc','TrkWks','Fax','WerSvc','DoSvc','WSAIFabricSvc','InventorySvc','whesvc','WpcMonSvc','MessagingService','WalletService','SCardSvr','SEMgrSvc','SharedAccess','icssvc','TabletInputService')) {
            $sv = Get-Service -Name $svcName -ErrorAction SilentlyContinue
            if ($sv) {
              if (-not $FromSetupComplete -and $sv.Status -eq 'Running') { & sc.exe stop $svcName 2>$null | Out-Null }   # rev1: non-blocking, skipped during SetupComplete
              Set-Service -Name $svcName -StartupType Disabled -ErrorAction SilentlyContinue
            }
          }
          Set-Service -Name 'Spooler' -StartupType Manual -ErrorAction SilentlyContinue
          if (-not $FromSetupComplete) { & sc.exe stop Spooler 2>$null | Out-Null }   # rev1: non-blocking, skipped during SetupComplete
          foreach ($rp2 in @(
            @('HKLM:\SOFTWARE\Policies\Microsoft\Windows\CloudContent', 'DisableWindowsConsumerFeatures', 1),
            @('HKLM:\SOFTWARE\Policies\Microsoft\Windows\CloudContent', 'DisableSoftLanding', 1),
            @('HKLM:\SOFTWARE\Policies\Microsoft\Windows\CloudContent', 'DisableCloudOptimizedContent', 1),
            @('HKLM:\SOFTWARE\Policies\Microsoft\Windows\GameDVR', 'AllowGameDVR', 0),
            @('HKLM:\SOFTWARE\Policies\Microsoft\Windows\WindowsAI', 'DisableAIDataAnalysis', 1),
            @('HKLM:\SOFTWARE\Policies\Microsoft\Windows\WindowsAI', 'AllowRecallEnablement', 0),
            @('HKLM:\SOFTWARE\Policies\Microsoft\Edge', 'EdgeShoppingAssistantEnabled', 0),
            @('HKLM:\SOFTWARE\Policies\Microsoft\Edge', 'HubsSidebarEnabled', 0),
            @('HKLM:\SOFTWARE\Policies\Microsoft\Edge', 'ShowRecommendationsEnabled', 0),
            @('HKLM:\SOFTWARE\Policies\Microsoft\Edge', 'NewTabPageContentEnabled', 0),
            @('HKLM:\SOFTWARE\Policies\Microsoft\Edge', 'PersonalizationReportingEnabled', 0),
            @('HKLM:\SOFTWARE\Policies\Microsoft\Power\PowerSettings\f15576e8-98b7-4186-b944-eafa664402d9', 'ACSettingIndex', 0),
            @('HKLM:\SOFTWARE\Policies\Microsoft\Power\PowerSettings\f15576e8-98b7-4186-b944-eafa664402d9', 'DCSettingIndex', 0)
          )) {
            if (-not (Test-Path $rp2[0])) { New-Item -Path $rp2[0] -Force | Out-Null }
            Set-ItemProperty -Path $rp2[0] -Name $rp2[1] -Value $rp2[2] -Type DWord -ErrorAction SilentlyContinue
          }
          foreach ($app in @('MicrosoftWindows.Client.WebExperience','Microsoft.BingSearch','Microsoft.BingNews','Microsoft.BingWeather','Microsoft.StartExperiencesApp','Microsoft.Copilot','Microsoft.549981C3F5F10','Microsoft.GetHelp','Microsoft.Getstarted','Microsoft.MicrosoftSolitaireCollection','Microsoft.People','Microsoft.WindowsFeedbackHub','Clipchamp.Clipchamp','Microsoft.Clipchamp','Microsoft.Todos','Microsoft.PowerAutomateDesktop','MSTeams','Microsoft.OutlookForWindows','Microsoft.Windows.DevHome','Microsoft.MicrosoftOfficeHub','Microsoft.SkypeApp')) {
            # rev1: per-user Appx removal is skipped during SetupComplete (no user exists yet; the provisioned removal below covers new users)
            if (-not $FromSetupComplete) { Get-AppxPackage -AllUsers -Name $app -ErrorAction SilentlyContinue | Remove-AppxPackage -AllUsers -ErrorAction SilentlyContinue }
            Get-AppxProvisionedPackage -Online -ErrorAction SilentlyContinue | Where-Object { $_.DisplayName -eq $app } | Remove-AppxProvisionedPackage -Online -ErrorAction SilentlyContinue | Out-Null
          }
          $ramUserRoots = New-Object System.Collections.Generic.List[string]
          foreach ($uKey in (Get-ChildItem 'Registry::HKEY_USERS' -ErrorAction SilentlyContinue)) {
            if ($uKey.PSChildName -match '^S-1-5-21-' -and $uKey.PSChildName -notlike '*_Classes') { $ramUserRoots.Add("Registry::$($uKey.Name)") }
          }
          $defDat = "$env:SystemDrive\Users\Default\NTUSER.DAT"; $defLoaded = $false
          if (Test-Path -LiteralPath $defDat) {
            & reg.exe load 'HKU\PSW_DEFUSER' "$defDat" 2>$null | Out-Null
            if ($LASTEXITCODE -eq 0) { $defLoaded = $true; $ramUserRoots.Add('Registry::HKEY_USERS\PSW_DEFUSER') }
          }
          try {
            foreach ($uRoot in ($ramUserRoots | Select-Object -Unique)) {
              Remove-ItemProperty -Path "$uRoot\Software\Microsoft\Windows\CurrentVersion\Run" -Name 'OneDrive' -ErrorAction SilentlyContinue
              Remove-ItemProperty -Path "$uRoot\Software\Microsoft\Windows\CurrentVersion\Run" -Name 'OneDriveSetup' -ErrorAction SilentlyContinue
              $twCust = ((Get-ItemProperty -Path "$uRoot\Software\PSWloader" -Name TweaksCustomized -ErrorAction SilentlyContinue).TweaksCustomized -eq 1)
              $visDone = ((Get-ItemProperty -Path "$uRoot\Software\PSWloader" -Name InitialVisualTweaksApplied -ErrorAction SilentlyContinue).InitialVisualTweaksApplied -eq 1)
              $curVisualFx = (Get-ItemProperty -Path "$uRoot\Software\Microsoft\Windows\CurrentVersion\Explorer\VisualEffects" -Name VisualFXSetting -ErrorAction SilentlyContinue).VisualFXSetting
              $curAnimOn = ((Get-ItemProperty -Path "$uRoot\Control Panel\Desktop\WindowMetrics" -Name MinAnimate -ErrorAction SilentlyContinue).MinAnimate -eq '1') -or
                           ((Get-ItemProperty -Path "$uRoot\Software\Microsoft\Windows\CurrentVersion\Explorer\Advanced" -Name TaskbarAnimations -ErrorAction SilentlyContinue).TaskbarAnimations -eq 1) -or
                           ((Get-ItemProperty -Path "$uRoot\Software\Microsoft\Windows\CurrentVersion\Explorer\Advanced" -Name ListviewAlphaSelect -ErrorAction SilentlyContinue).ListviewAlphaSelect -eq 1) -or
                           ((Get-ItemProperty -Path "$uRoot\Software\Microsoft\Windows\CurrentVersion\Themes\Personalize" -Name EnableTransparency -ErrorAction SilentlyContinue).EnableTransparency -eq 1) -or
                           ((Get-ItemProperty -Path "$uRoot\Software\Microsoft\Windows\DWM" -Name EnableAeroPeek -ErrorAction SilentlyContinue).EnableAeroPeek -eq 1) -or
                           ($null -ne $curVisualFx -and [int]$curVisualFx -in @(0, 1))
              if (Test-Path "$uRoot\Software\Microsoft\Windows\CurrentVersion\Explorer\Advanced") {
                Set-ItemProperty -Path "$uRoot\Software\Microsoft\Windows\CurrentVersion\Explorer\Advanced" -Name TaskbarDa -Value 0 -Type DWord -ErrorAction SilentlyContinue
                Set-ItemProperty -Path "$uRoot\Software\Microsoft\Windows\CurrentVersion\Explorer\Advanced" -Name ShowCopilotButton -Value 0 -Type DWord -ErrorAction SilentlyContinue
                Set-ItemProperty -Path "$uRoot\Software\Microsoft\Windows\CurrentVersion\Explorer\Advanced" -Name Start_IrisRecommendations -Value 0 -Type DWord -ErrorAction SilentlyContinue
                if (-not $twCust -and -not $visDone -and -not $curAnimOn) {
                  Set-ItemProperty -Path "$uRoot\Software\Microsoft\Windows\CurrentVersion\Explorer\Advanced" -Name TaskbarAnimations -Value 0 -Type DWord -ErrorAction SilentlyContinue
                  Set-ItemProperty -Path "$uRoot\Software\Microsoft\Windows\CurrentVersion\Explorer\Advanced" -Name ListviewAlphaSelect -Value 0 -Type DWord -ErrorAction SilentlyContinue
                }
                Set-ItemProperty -Path "$uRoot\Software\Microsoft\Windows\CurrentVersion\Explorer\Advanced" -Name ListviewShadow -Value 1 -Type DWord -ErrorAction SilentlyContinue
              }
              # v1.3.3 / v1.4.3.2 (#165): reclaim idle DWM/Explorer VRAM once, never overwriting user animation preferences
              if (-not $twCust -and -not $visDone -and -not $curAnimOn) {
                if (-not (Test-Path "$uRoot\Software\Microsoft\Windows\DWM")) { New-Item -Path "$uRoot\Software\Microsoft\Windows\DWM" -Force -ErrorAction SilentlyContinue | Out-Null }
                Set-ItemProperty -Path "$uRoot\Software\Microsoft\Windows\DWM" -Name EnableAeroPeek -Value 0 -Type DWord -ErrorAction SilentlyContinue
                Set-ItemProperty -Path "$uRoot\Software\Microsoft\Windows\DWM" -Name AlwaysHibernateThumbnails -Value 0 -Type DWord -ErrorAction SilentlyContinue
                if (Test-Path "$uRoot\Control Panel\Desktop\WindowMetrics") { Set-ItemProperty -Path "$uRoot\Control Panel\Desktop\WindowMetrics" -Name MinAnimate -Value '0' -Type String -ErrorAction SilentlyContinue }
              }
              if (-not $visDone) {
                if (-not (Test-Path "$uRoot\Software\PSWloader")) { New-Item -Path "$uRoot\Software\PSWloader" -Force -ErrorAction SilentlyContinue | Out-Null }
                Set-ItemProperty -Path "$uRoot\Software\PSWloader" -Name InitialVisualTweaksApplied -Value 1 -Type DWord -Force -ErrorAction SilentlyContinue
              }
              if (Test-Path "$uRoot\Software\Valve\Steam") {
                Set-ItemProperty -Path "$uRoot\Software\Valve\Steam" -Name GPUWebViews -Value 0 -Type DWord -ErrorAction SilentlyContinue
                Set-ItemProperty -Path "$uRoot\Software\Valve\Steam" -Name H264HWAccel -Value 0 -Type DWord -ErrorAction SilentlyContinue
              }
              # v1.3.4: per-user Game Mode, Search bloat off, ContentDeliveryManager suggestions off, clean shutdown timeouts
              foreach ($up in @(
                @("$uRoot\Software\Microsoft\Windows\CurrentVersion\Search", 'BingSearchEnabled', 0),
                @("$uRoot\Software\Microsoft\Windows\CurrentVersion\SearchSettings", 'IsDynamicSearchBoxEnabled', 0),
                @("$uRoot\Software\Microsoft\Windows\CurrentVersion\SearchSettings", 'IsDeviceSearchHistoryEnabled', 0),
                @("$uRoot\Software\Microsoft\Windows\CurrentVersion\ContentDeliveryManager", 'SilentInstalledAppsEnabled', 0),
                @("$uRoot\Software\Microsoft\Windows\CurrentVersion\ContentDeliveryManager", 'SystemPaneSuggestionsEnabled', 0),
                @("$uRoot\Software\Microsoft\Windows\CurrentVersion\ContentDeliveryManager", 'OemPreInstalledAppsEnabled', 0),
                @("$uRoot\Software\Microsoft\Windows\CurrentVersion\ContentDeliveryManager", 'PreInstalledAppsEnabled', 0),
                @("$uRoot\Software\Microsoft\Windows\CurrentVersion\ContentDeliveryManager", 'PreInstalledAppsEverEnabled', 0),
                @("$uRoot\Software\Microsoft\Windows\CurrentVersion\ContentDeliveryManager", 'SubscribedContent-338388Enabled', 0),
                @("$uRoot\Software\Microsoft\Windows\CurrentVersion\ContentDeliveryManager", 'SubscribedContent-338389Enabled', 0),
                @("$uRoot\Software\Microsoft\Windows\CurrentVersion\ContentDeliveryManager", 'SubscribedContent-353694Enabled', 0),
                @("$uRoot\Software\Microsoft\Windows\CurrentVersion\ContentDeliveryManager", 'SubscribedContent-353696Enabled', 0),
                @("$uRoot\Software\Microsoft\Windows\CurrentVersion\ContentDeliveryManager", 'RotatingLockScreenOverlayEnabled', 0),
                @("$uRoot\Software\Microsoft\Windows\CurrentVersion\ContentDeliveryManager", 'SubscribedContent-338387Enabled', 0),
                @("$uRoot\Software\Microsoft\Windows\CurrentVersion\ContentDeliveryManager", 'SubscribedContent-310093Enabled', 0),
                @("$uRoot\Software\Microsoft\Windows\CurrentVersion\UserProfileEngagement", 'ScoobeSystemSettingEnabled', 0),
                @("$uRoot\Software\Microsoft\Windows\CurrentVersion\AdvertisingInfo", 'Enabled', 0),
                @("$uRoot\Software\Microsoft\Windows\CurrentVersion\Privacy", 'TailoredExperiencesWithDiagnosticDataEnabled', 0),
                @("$uRoot\Software\Microsoft\GameBar", 'AllowAutoGameMode', 1),
                @("$uRoot\Software\Microsoft\GameBar", 'AutoGameModeEnabled', 1),
                @("$uRoot\Software\Microsoft\GameBar", 'UseNexusForGameBarEnabled', 0),
                @("$uRoot\System\GameConfigStore", 'GameDVR_Enabled', 0),
                @("$uRoot\System\GameConfigStore", 'GameDVR_FSEBehaviorMode', 2),
                @("$uRoot\System\GameConfigStore", 'GameDVR_HonorUserFSEBehaviorMode', 1),
                @("$uRoot\System\GameConfigStore", 'GameDVR_DXGIHonorFSEWindowsCompatible', 1),
                @("$uRoot\Software\Microsoft\Windows\CurrentVersion\BackgroundAccessApplications", 'GlobalUserDisabled', 1),
                @("$uRoot\Software\Microsoft\Avalon.Graphics", 'DisableHWAcceleration', 1)
              )) {
                if (-not (Test-Path $up[0])) { New-Item -Path $up[0] -Force -ErrorAction SilentlyContinue | Out-Null }
                Set-ItemProperty -Path $up[0] -Name $up[1] -Value $up[2] -Type DWord -ErrorAction SilentlyContinue
              }
              # v1.3.3 (GitHub #42): prevent hung background apps from freezing Windows restart/shutdown
              if (Test-Path "$uRoot\Control Panel\Desktop") {
                Set-ItemProperty -Path "$uRoot\Control Panel\Desktop" -Name AutoEndTasks -Value '1' -Type String -ErrorAction SilentlyContinue
                Set-ItemProperty -Path "$uRoot\Control Panel\Desktop" -Name HungAppTimeout -Value '2000' -Type String -ErrorAction SilentlyContinue
                Set-ItemProperty -Path "$uRoot\Control Panel\Desktop" -Name WaitToKillAppTimeout -Value '3000' -Type String -ErrorAction SilentlyContinue
              }
            }
          } finally {
            if ($defLoaded) { [GC]::Collect(); [GC]::WaitForPendingFinalizers(); & reg.exe unload 'HKU\PSW_DEFUSER' 2>$null | Out-Null }
          }
          Set-ItemProperty -Path 'HKLM:\SYSTEM\CurrentControlSet\Control' -Name WaitToKillServiceTimeout -Value '2000' -Type String -ErrorAction SilentlyContinue
          # v1.3.4: Generic GPU hardware acceleration & WebGL/DX11 compositing for ALL browsers (Chromium + Gecko/Firefox + WebView2)
          $optPct = if ($PctEnd -gt $PctStart) { $PctStart + [int](($PctEnd - $PctStart) * 0.84) } else { 0 }
          Write-SetupProgress $optPct 'Optimizing system & browser GPU settings' 'Configuring browser GPU acceleration'
          try {
            $wvArgs = [Environment]::GetEnvironmentVariable('WEBVIEW2_ADDITIONAL_BROWSER_ARGUMENTS', 'Machine')
            if ($wvArgs -and $wvArgs -match '--disable-gpu') {
              [Environment]::SetEnvironmentVariable('WEBVIEW2_ADDITIONAL_BROWSER_ARGUMENTS', $null, 'Machine')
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
              if (-not (Test-Path $bp[0])) { New-Item -Path $bp[0] -Force -ErrorAction SilentlyContinue | Out-Null }
              Set-ItemProperty -Path $bp[0] -Name $bp[1] -Value $bp[2] -Type DWord -ErrorAction SilentlyContinue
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
            foreach ($cand in @(
              "$env:ProgramFiles\Microsoft\Edge\Application\msedge.exe",
              "${env:ProgramFiles(x86)}\Microsoft\Edge\Application\msedge.exe",
              "$env:ProgramFiles\Google\Chrome\Application\chrome.exe",
              "${env:ProgramFiles(x86)}\Google\Chrome\Application\chrome.exe",
              "$env:ProgramFiles\BraveSoftware\Brave-Browser\Application\brave.exe",
              "${env:ProgramFiles(x86)}\BraveSoftware\Brave-Browser\Application\brave.exe",
              "$env:ProgramFiles\Mozilla Firefox\firefox.exe",
              "${env:ProgramFiles(x86)}\Mozilla Firefox\firefox.exe",
              "$env:ProgramFiles\Vivaldi\Application\vivaldi.exe",
              "$env:ProgramFiles\Opera\opera.exe"
            )) { if ($cand -and (Test-Path -LiteralPath $cand)) { [void]$bExes.Add($cand) } }
            Get-ChildItem "$env:SystemDrive\Users" -Directory -ErrorAction SilentlyContinue | Where-Object { $_.Name -notin @('Public','Default','Default User','All Users') } | ForEach-Object {
              $la = Join-Path $_.FullName 'AppData\Local'
              foreach ($rel in @('Programs\Opera\opera.exe','Programs\Opera GX\opera.exe','Programs\BraveSoftware\Brave-Browser\Application\brave.exe','Vivaldi\Application\vivaldi.exe','Google\Chrome\Application\chrome.exe','Mozilla Firefox\firefox.exe','Chromium\Application\chrome.exe','Programs\Yandex\YandexBrowser\Application\browser.exe')) {
                $fp = Join-Path $la $rel
                if (Test-Path -LiteralPath $fp) { [void]$bExes.Add($fp) }
              }
            }
            foreach ($wdir in @("$env:ProgramFiles\Microsoft\EdgeWebView\Application", "${env:ProgramFiles(x86)}\Microsoft\EdgeWebView\Application")) {
              if (Test-Path -LiteralPath $wdir) {
                Get-ChildItem -LiteralPath $wdir -Filter 'msedgewebview2.exe' -Recurse -Depth 2 -ErrorAction SilentlyContinue | ForEach-Object { [void]$bExes.Add($_.FullName) }
              }
            }
            if ($bExes.Count -gt 0) {
              $uTargets = New-Object System.Collections.Generic.List[string]
              Get-ChildItem 'Registry::HKEY_USERS' -ErrorAction SilentlyContinue | Where-Object { $_.PSChildName -match '^S-1-5-21-' -and $_.PSChildName -notlike '*_Classes' } | ForEach-Object { $uTargets.Add("Registry::$($_.Name)") }
              foreach ($uRootB in ($uTargets | Select-Object -Unique)) {
                $gk = "$uRootB\Software\Microsoft\DirectX\UserGpuPreferences"
                if (-not (Test-Path $gk)) { New-Item -Path $gk -Force -ErrorAction SilentlyContinue | Out-Null }
                foreach ($bx in $bExes) { Set-ItemProperty -Path $gk -Name $bx -Value 'GpuPreference=2;' -Type String -ErrorAction SilentlyContinue }
              }
            }
            Log "  Generic browser GPU acceleration enabled ($($bExes.Count) browser binaries bound to High-Performance GPU)"
          } catch { }
          # v1.3.3: High MSI-X interrupt priority (DevicePriority=3) for GPU, PS5 NICs (GbE/Wi-Fi 6), and AMD USB 3.10 controllers
          try {
            Get-PnpDevice -PresentOnly -ErrorAction SilentlyContinue | Where-Object {
              $_.Status -eq 'OK' -and (
                ($_.Class -eq 'Display' -and $_.InstanceId -like 'PCI\VEN_1002*') -or
                ($_.Class -eq 'Net' -and $_.InstanceId -like 'PCI\*') -or
                ($_.Class -eq 'USB' -and $_.InstanceId -like 'PCI\VEN_1022*')
              )
            } | ForEach-Object {
              $ap = "HKLM:\SYSTEM\CurrentControlSet\Enum\$($_.InstanceId)\Device Parameters\Interrupt Management\Affinity Policy"
              if (-not (Test-Path $ap)) { New-Item -Path $ap -Force -ErrorAction SilentlyContinue | Out-Null }
              Set-ItemProperty -Path $ap -Name DevicePriority -Value 3 -Type DWord -ErrorAction SilentlyContinue
            }
          } catch { }
          # v1.4.12: bound Defender WMI preference calls to 25 s so a stalled WMI/Defender service never freezes updates
          Write-SetupProgress $(if ($PctEnd -gt $PctStart) { $PctStart + [int](($PctEnd - $PctStart) * 0.90) } else { 0 }) '' 'Updating Windows Defender exclusions'
          try {
            $scExcl = New-Object System.Collections.Generic.List[string]
            foreach ($basePath in @('C:\ProgramData\PSWloader', 'C:\Program Files (x86)\Steam\steamapps\shadercache')) { $scExcl.Add($basePath) }
            Get-ChildItem "$env:SystemDrive\Users" -Directory -ErrorAction SilentlyContinue | Where-Object { $_.Name -notin @('Public','Default','Default User','All Users') } | ForEach-Object {
              $la = Join-Path $_.FullName 'AppData\Local'
              foreach ($sub in @('D3DSCache', 'AMD', 'Mesa', 'Steam\htmlcache')) { $scExcl.Add((Join-Path $la $sub)) }
            }
            $mpJob = Start-Job -ArgumentList (,$scExcl.ToArray()) -ScriptBlock { param($paths)
              try { Set-MpPreference -ScanAvgCPULoadFactor 20 -ErrorAction SilentlyContinue } catch { }
              try { Add-MpPreference -ExclusionPath $paths -ErrorAction SilentlyContinue } catch { }
            }
            if (-not (Wait-Job $mpJob -Timeout 25)) {
              $script:SlowDisk = $true; $script:SlowReason = 'Windows Defender responded slowly - skipped after 25s'
              LogWarn 'Defender preference update timed out after 25 s - continuing'
              Stop-Job $mpJob -ErrorAction SilentlyContinue
            }
            Remove-Job $mpJob -Force -ErrorAction SilentlyContinue
          } catch { }
          Write-SetupProgress $(if ($PctEnd -gt $PctStart) { $PctStart + [int](($PctEnd - $PctStart) * 0.93) } else { 0 }) '' 'Checking background telemetry tasks'
          $wantDisabled = @(
            '\Microsoft\Windows\Application Experience\Microsoft Compatibility Appraiser',
            '\Microsoft\Windows\Customer Experience Improvement Program\Consolidator',
            '\Microsoft\Windows\Customer Experience Improvement Program\UsbCeip',
            '\Microsoft\Windows\Maps\MapsToastTask',
            '\Microsoft\Windows\Maps\MapsUpdateTask',
            '\Microsoft\Windows\Feedback\Siuf\DmClient',
            '\Microsoft\Windows\DiskDiagnostic\Microsoft-Windows-DiskDiagnosticDataCollector',
            '\Microsoft\Windows\Diagnosis\Scheduled',
            '\Microsoft\Windows\Maintenance\WinSAT',
            '\Microsoft\Windows\Windows Error Reporting\QueueReporting'
          )
          $allTasks = @{}
          try {
            Get-ScheduledTask -ErrorAction SilentlyContinue | ForEach-Object { $allTasks[($_.TaskPath + $_.TaskName).ToLowerInvariant()] = $_ }
          } catch { }
          foreach ($tn in $wantDisabled) {
            $tkObj = $allTasks[$tn.ToLowerInvariant()]
            if ($tkObj -and $tkObj.State -ne 'Disabled') {
              Disable-ScheduledTask -TaskPath $tkObj.TaskPath -TaskName $tkObj.TaskName -ErrorAction SilentlyContinue | Out-Null
            }
          }
          Log '  PS5 unified RAM & Shared VRAM optimizations applied'
        } catch { LogWarn "RAM optimization skipped: $($_.Exception.Message)" }
        foreach ($rt in 'PSWSetup-Resume', 'PS5Setup-Resume') { if (Get-ScheduledTask -TaskName $rt -ErrorAction SilentlyContinue) { Unregister-ScheduledTask -TaskName $rt -Confirm:$false; Log '  resume task removed' } }
        $script:Incomplete = [ordered]@{}
        $script:PowerSchemeCache = $null
        Write-SetupProgress $(if ($PctEnd -gt $PctStart) { $PctStart + [int](($PctEnd - $PctStart) * 0.96) } else { 0 }) '' 'Running final component verification'
        Log 'final check:'; foreach ($c in $sel) { $r = & $Comp[$c].Detect; $miss = @($r.GetEnumerator() | Where-Object { -not $_.Value } | ForEach-Object Key)
          if ($miss.Count -and $c -ne 'Monitor') { $script:Incomplete[$c] = ($miss -join ',') }
          Log ('  {0,-10} {1}' -f $c, $(if ($miss.Count) { 'missing: ' + ($miss -join ',') } else { 'ok' }))
          if ($miss.Count -and $c -ne 'Monitor') { LogWarn "$c still incomplete after install: $($miss -join ',') (driver package not newer than the installed one? see pnputil lines above)" } }
        if ($script:RebootNeeded) {
          # v1.3.3: mark PSWloader-only pending restart in a VOLATILE key (auto-cleared by the Windows kernel on reboot)
          try {
            $prk = [Microsoft.Win32.Registry]::LocalMachine.CreateSubKey('SOFTWARE\PSWloader\PendingRestart', $true, [Microsoft.Win32.RegistryOptions]::Volatile)
            if ($prk) { $prk.SetValue('Reason', 'setup'); $prk.SetValue('At', (Get-Date).ToString('o')); $prk.Close() }
          } catch { }
          Log $(if ($script:RestartTwice) { 'DONE - restart Windows TWICE: the first start installs the updated power driver, the second loads it' } else { 'DONE - restart Windows once more to load the drivers' }); $rc = 3010
          if (($Resume -or $Quiet) -and -not $NoRestart) { Invoke-Tool shutdown.exe @('/r', '/t', $(if ($Quiet) { '30' } else { '120' }), '/c', 'PSWloader Setup: restart to load the drivers') | Out-Null } }
        else { Log 'DONE - nothing to change' } }
    }
    'Uninstall' { Undo-Journal $Components; Log 'uninstall done - restart required'; $rc = 3010 }
  }
  if ($Mode -eq 'Install' -and $script:Failed.Count) { $rc = 1; Log "components that failed: $($script:Failed.Keys -join ', ')" }   # v0.6.2
  if ($Mode -eq 'Install') { Write-SetupResult $rc }
} catch {
  if ($_.Exception.Message -eq 'Cancelled by user') {
    Log 'Setup cancelled by user'
    try { Remove-SignKeys } catch { }
    $rc = 4
    if ($Mode -eq 'Install') { Write-SetupResult $rc 'Cancelled by user' }
  } else {
    LogError $_.Exception.Message; Log "  at $($_.InvocationInfo.PositionMessage -replace '\s+', ' ')"
    try { Remove-SignKeys } catch { }
    $rc = if ($script:PreflightFailed) { 2 } else { 1 }
    if ($Mode -eq 'Install') { Write-SetupResult $rc $_.Exception.Message }
  }
}
Log "==== SUMMARY: mode=$Mode exit=$rc warnings=$($script:Warnings.Count) errors=$($script:Errors.Count) ===="
foreach ($w in $script:Warnings) { Log "  warning: $w" }; foreach ($e in $script:Errors) { Log "  error: $e" }
if ($LogPath) { Log "  report problems with this log file: $LogPath" }
exit $rc
