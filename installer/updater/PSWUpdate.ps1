<#
.SYNOPSIS
  PSWloader Version-Independent System Updater Engine.
.DESCRIPTION
  Declaratively updates any existing PSWloader Windows 11 installation (regardless
  of installed version) to the release bundled in <Root>\payload\.
  Writes a full timestamped log to C:\PSWSetup\Update\PSWUpdate-YYYYMMDD-HHMMSS.log
  and a machine-readable summary to C:\PSWSetup\Update\last-result.txt.
  Exit codes: 0 = complete success, 1 = completed with warnings, 2 = failed.
#>
[CmdletBinding()]
param(
    [string]$Root = '',
    [switch]$Quiet
)

$ErrorActionPreference = 'Continue'

if (-not $Root) {
    $Root = Split-Path -Parent (Split-Path -Parent $MyInvocation.MyCommand.Path)
}

$PayloadDir = Join-Path $Root 'payload'
$UpdateLogDir = 'C:\PSWSetup\Update'
$DataDir = 'C:\ProgramData\PSWloader'
$Stamp = Get-Date -Format 'yyyyMMdd-HHmmss'
$LogFile = Join-Path $UpdateLogDir "PSWUpdate-$Stamp.log"
$ResultFile = Join-Path $UpdateLogDir 'last-result.txt'
# v1.2: steps for the progress window of PSWUpdater.exe (PSWProgress.ps1) - "<percent><TAB><text>" per line
$ProgressFile = Join-Path $UpdateLogDir 'progress.txt'
function Progress([int]$Pct, [string]$Text) {
    try { New-Item -ItemType Directory -Force -Path $UpdateLogDir -ErrorAction SilentlyContinue | Out-Null
          Add-Content -LiteralPath $ProgressFile -Value "$Pct`t$Text" -Encoding UTF8 -ErrorAction SilentlyContinue } catch { }
}
$DriverNames = @{ 'ps5gpu.inf' = 'graphics driver'; 'ps5pwr.inf' = 'power and fan driver'; 'ps5wifi.inf' = 'Wi-Fi driver (IW620)'; 'ps5gbe.inf' = 'Ethernet driver'
                  'mtkwl6ex.inf' = 'MediaTek Wi-Fi 6/6E driver'; 'mtkwecx.inf' = 'MediaTek Wi-Fi 7 driver'
                  'ps5btx.inf' = 'Bluetooth driver'; 'ps5nvmsi.inf' = 'M.2 storage driver'; 'ps5m2flt.inf' = 'M.2 storage filter'; 'ps5cmos.inf' = 'clock driver' }

New-Item -ItemType Directory -Path $UpdateLogDir -Force | Out-Null
New-Item -ItemType Directory -Path $DataDir -Force | Out-Null

# Keep newest 20 update logs
Get-ChildItem -Path $UpdateLogDir -Filter 'PSWUpdate-*.log' -ErrorAction SilentlyContinue |
    Sort-Object LastWriteTime -Descending | Select-Object -Skip 20 |
    Remove-Item -Force -ErrorAction SilentlyContinue

$script:Warnings = 0
$script:WarnList = New-Object System.Collections.Generic.List[string]
$script:Errors = 0
$script:DriversInstalled = 0
$script:DriversUpToDate = 0
$script:DriversFailed = 0
$script:RestartTwice = $false

# v1.0.5: ps5pwr drives the console's power controller (PCI 104D:9107). A runtime restart of that device (what
# 'pnputil /install' does when the driver package changes) switches the console off at once. When ps5pwr is already
# bound, the new package is only added and the device is marked for reinstall at the next start (ConfigFlags 0x20),
# the same way PSWSetup does it. Enum keys are SYSTEM-only, so the flag is written through a one-shot SYSTEM task.
# v1.2: the reinstall flag below is NOT safe - Windows can process it in the running session as soon as another
# 'pnputil /install' rescans the devices: 104D:9107 is stopped, the USB boot disk resets in the same second and the next
# run ends in BUGCODE_USB3_DRIVER, again at every start until the reinstall finished. ps5pwr is updated without PnP now: the
# new package is only added, and the service points to its ps5pwr.sys - the next start loads the new driver (one restart).
function Set-Ps5PwrImageAtBoot([string]$StagedSys, [string]$NewVer = '') {
    $want = (Get-FileHash -LiteralPath $StagedSys -Algorithm SHA256).Hash
    $repo = "$env:SystemRoot\System32\DriverStore\FileRepository"
    $hit = Get-ChildItem "$repo\ps5pwr.inf_amd64_*\ps5pwr.sys" -ErrorAction SilentlyContinue |
        Where-Object { (Get-FileHash -LiteralPath $_.FullName -Algorithm SHA256).Hash -eq $want } | Select-Object -First 1
    if (-not $hit -and $NewVer) {
        $hit = Get-ChildItem "$repo\ps5pwr.inf_amd64_*\ps5pwr.inf" -ErrorAction SilentlyContinue |
            Sort-Object LastWriteTime -Descending |
            Where-Object { (Select-String -LiteralPath $_.FullName -Pattern "^\s*DriverVer\s*=\s*[^,]+,\s*$([regex]::Escape($NewVer))\b" -Quiet) } |
            ForEach-Object { Get-Item (Join-Path $_.DirectoryName 'ps5pwr.sys') -ErrorAction SilentlyContinue } |
            Select-Object -First 1
    }
    if (-not $hit) { return $null }
    $img = '\SystemRoot\System32\DriverStore\FileRepository\' + $hit.Directory.Name + '\ps5pwr.sys'
    Set-ItemProperty -LiteralPath 'HKLM:\SYSTEM\CurrentControlSet\Services\ps5pwr' -Name ImagePath -Value $img -Type ExpandString -ErrorAction Stop
    return $img
}
function Set-ReinstallAtBoot([string]$InstanceId) {
    $key = "HKLM\SYSTEM\CurrentControlSet\Enum\$InstanceId"
    $cur = 0
    try { $cur = [uint32](Get-ItemProperty -LiteralPath "Registry::$key" -Name ConfigFlags -ErrorAction Stop).ConfigFlags } catch { $cur = 0 }
    $new = [int]($cur -bor 0x20)
    try {
        Set-ItemProperty -LiteralPath "Registry::$key" -Name ConfigFlags -Value $new -Type DWord -ErrorAction Stop
    } catch {
        $task = 'PSWloader-ReinstallFlag'
        $cmd = "reg.exe add `"$key`" /v ConfigFlags /t REG_DWORD /d $new /f"
        schtasks.exe /Create /TN $task /TR $cmd /SC ONCE /ST 00:00 /RU SYSTEM /F | Out-Null
        schtasks.exe /Run /TN $task | Out-Null
        Start-Sleep -Seconds 3
        schtasks.exe /Delete /TN $task /F | Out-Null
    }
    $chk = 0
    try { $chk = [uint32](Get-ItemProperty -LiteralPath "Registry::$key" -Name ConfigFlags -ErrorAction Stop).ConfigFlags } catch { }
    return (($chk -band 0x20) -ne 0)
}

function Write-Log {
    param([string]$Level, [string]$Message)
    $ts = Get-Date -Format 'yyyy-MM-dd HH:mm:ss'
    $line = "[$ts] [$Level] $Message"
    Add-Content -Path $LogFile -Value $line -Encoding UTF8
    if (-not $Quiet) {
        switch ($Level) {
            'ERROR' { Write-Host $line -ForegroundColor Red }
            'WARN'  { Write-Host $line -ForegroundColor Yellow }
            'OK'    { Write-Host $line -ForegroundColor Green }
            default { Write-Host $line }
        }
    }
}

function LogInfo([string]$m) { Write-Log 'INFO' $m }
function LogOk([string]$m)   { Write-Log 'OK' $m }
function LogWarn([string]$m) { $script:Warnings++; $script:WarnList.Add($m.Trim()); Write-Log 'WARN' $m }   # v1.3.1: the list goes to the result dialog
# v1.2: the EFI system partition. A system whose ESP already has a drive letter made "mountvol X: /S" fail ("The parameter is
# incorrect" in the updater window) - the firmware was then never placed on the ESP. Use the existing letter (and
# never remove it), else mount it on a free letter as before. Returns @{ Root = 'S:'; Temp = $true } or $null.
function Mount-Esp {
    $p = Get-Partition -ErrorAction SilentlyContinue | Where-Object { $_.IsSystem } | Select-Object -First 1
    if ($p -and $p.DriveLetter -and $p.DriveLetter -ne [char]0 -and (Test-Path "$($p.DriveLetter):\")) { return @{ Root = "$($p.DriveLetter):"; Temp = $false } }
    foreach ($c in [char[]]'SRQPONMLKJIHGT') {
        if (Test-Path "${c}:\") { continue }
        $mp = Start-Process -FilePath "$env:SystemRoot\System32\mountvol.exe" -ArgumentList "${c}: /S" -NoNewWindow -Wait -PassThru
        if ($mp.ExitCode -eq 0 -and (Test-Path "${c}:\")) { return @{ Root = "${c}:"; Temp = $true } }
        return $null
    }
    return $null
}
# v1.3.2 (user: "a warm restart does not swap the firmware, r6.2.3 to r6.2.7 needed a new PSWloader.elf"): Mount-Esp took the
# first system partition Windows listed; with Windows on USB plus an internal ESP (or a second stick) that was not the ESP the
# firmware reads (the config ESP with \PS5UEFI.CFG). The firmware goes on every ESP that belongs to PSWloader now (Windows boot
# manager, \PS5UEFI.CFG or \PSWloader), firmware r6.2.9+ also reads the config and the boot ESP and starts the newer file.
# Returns @( @{ Root = 'S:'; Temp = $true; Disk = 0; Part = 1 }, ... ); each Temp one is removed with Dismount-PswEsp.
function Mount-PswEsps {
    $out = @()
    # the Windows ESP counts only on the disk that holds C: (the boot ESP) - other Windows disks are not PSWloader's
    $sysDisk = try { (Get-Partition -DriveLetter $env:SystemDrive[0] -ErrorAction Stop).DiskNumber } catch { -1 }
    $esps = @(Get-Partition -ErrorAction SilentlyContinue | Where-Object { [string]$_.GptType -eq '{c12a7328-f81f-11d2-ba4b-00a0c93ec93b}' -or $_.IsSystem })
    foreach ($p in $esps) {
        $root = $null; $temp = $false
        if ($p.DriveLetter -and $p.DriveLetter -ne [char]0 -and (Test-Path "$($p.DriveLetter):\")) { $root = "$($p.DriveLetter):" }
        else {
            foreach ($c in [char[]]'SRQPONMLKJIHGT') {
                if (Test-Path "${c}:\") { continue }
                try { Add-PartitionAccessPath -DiskNumber $p.DiskNumber -PartitionNumber $p.PartitionNumber -AccessPath "${c}:\" -ErrorAction Stop; Start-Sleep -Milliseconds 300 } catch { break }
                if (Test-Path "${c}:\") { $root = "${c}:"; $temp = $true }
                break
            }
        }
        if (-not $root) { continue }
        $mine = (Test-Path "$root\PS5UEFI.CFG") -or (Test-Path "$root\PSWloader") -or
                (($p.DiskNumber -eq $sysDisk) -and (Test-Path "$root\EFI\Microsoft\Boot\bootmgfw.efi"))
        $e = @{ Root = $root; Temp = $temp; Disk = $p.DiskNumber; Part = $p.PartitionNumber }
        if ($mine) { $out += $e } else { Dismount-PswEsp $e }
    }
    if (-not $out.Count) {   # the old way as the fallback: mountvol /S (the boot ESP), when no partition could be given a letter
        $m = Mount-Esp
        if ($m) { $out += @{ Root = $m.Root; Temp = $false; Disk = -1; Part = -1; Legacy = $m } }
    }
    return $out   # not ", $out": the caller collects with @(), a comma made it one item ("S: T:")
}
function Dismount-PswEsp($Esp) {
    if ($Esp -and $Esp.Legacy) { Dismount-Esp $Esp.Legacy; return }
    if ($Esp -and $Esp.Temp) { try { Remove-PartitionAccessPath -DiskNumber $Esp.Disk -PartitionNumber $Esp.Part -AccessPath "$($Esp.Root)\" -ErrorAction Stop } catch { } }
}
function Dismount-Esp($Esp) {
    if ($Esp -and $Esp.Temp) { Start-Process -FilePath "$env:SystemRoot\System32\mountvol.exe" -ArgumentList "$($Esp.Root) /D" -NoNewWindow -Wait | Out-Null }
}
function LogErr([string]$m)  { $script:Errors++; Write-Log 'ERROR' $m }

function Save-Result([string]$Status, [string]$TargetVer) {
    Set-Content -Path $ResultFile -Value "$Status|$TargetVer|$LogFile" -Encoding UTF8
    # v1.3.1: the warnings themselves (first lines) for PSWUpdater.exe's result dialog
    try { Set-Content -Path (Join-Path $UpdateLogDir 'last-warnings.txt') -Value @($script:WarnList | Select-Object -First 3) -Encoding UTF8 } catch { }
}

# Read target version from payload\version.json
$TargetVersion = 'unknown'
$MinInstalled = ''   # v1.3.1: oldest installed version this package updates (v1.3 needed a new installation: Secure Boot + CKS)
$MinFirmware = ''   # v1.1: firmware revision this release needs (PSWUpdateCheck warns at sign-in when an older one runs)
$VersionJsonPath = Join-Path $PayloadDir 'version.json'
if (Test-Path $VersionJsonPath) {
    try {
        $vj = Get-Content -Path $VersionJsonPath -Raw -Encoding UTF8 | ConvertFrom-Json
        if ($vj.version) { $TargetVersion = [string]$vj.version }
        if ($vj.minFirmware) { $MinFirmware = [string]$vj.minFirmware }
        if ($vj.minInstalled) { $MinInstalled = [string]$vj.minInstalled }
    } catch {
        LogWarn "Could not parse payload\version.json: $_"
    }
}

# Read previously installed version if present
$PrevVersion = 'pre-1.0.3 (untracked)'
$InstalledVersionPath = Join-Path $DataDir 'version.json'
if (Test-Path $InstalledVersionPath) {
    try {
        $iv = Get-Content -Path $InstalledVersionPath -Raw -Encoding UTF8 | ConvertFrom-Json
        if ($iv.version) { $PrevVersion = [string]$iv.version }
    } catch {}
}

LogInfo "============================================================"
LogInfo "PSWloader System Updater"
LogInfo "Previous version : $PrevVersion"
LogInfo "Target version   : $TargetVersion"
LogInfo "Updater root     : $Root"
LogInfo "Log file         : $LogFile"
LogInfo "OS               : $([System.Environment]::OSVersion.VersionString)"
LogInfo "============================================================"

# 1a. v1.1: no downgrade - an older updater package must not replace a newer installation (drivers, scripts, firmware
#     files). Versions like v1.0.4, v1.0.5-beta, v1.1: numbers first, a release ranks above its own betas; an unreadable
#     installed version (pre-1.0.3 installs) is not blocked. Updaters up to v1.0.5 do not have this check.
function Compare-PswVersion([string]$A, [string]$B) {   # -1 / 0 / 1, $null when one of them is not a version
    $re = '^\s*[vV]?(\d+(?:\.\d+)*)(?:-(\S+))?\s*$'
    if ($A -notmatch $re -or $B -notmatch $re) { return $null }
    $p = foreach ($v in $A, $B) {
        [void]($v -match $re)
        $n = @($Matches[1].Split('.') | ForEach-Object { [int]$_ }); while ($n.Count -lt 3) { $n += 0 }
        if ($n.Count -eq 3 -and $n[0] -eq 1 -and $n[1] -eq 3 -and $n[2] -eq 31) { $n = @(1, 3, 3, 1) }   # historical hotfix 1.3.3.1
        , @($n, $Matches[2]) }
    for ($i = 0; $i -lt [Math]::Max($p[0][0].Count, $p[1][0].Count); $i++) {
        $x = if ($i -lt $p[0][0].Count) { $p[0][0][$i] } else { 0 }; $y = if ($i -lt $p[1][0].Count) { $p[1][0][$i] } else { 0 }
        if ($x -ne $y) { return [Math]::Sign($x - $y) } }
    if ($p[0][1] -eq $p[1][1]) { return 0 }
    if (-not $p[0][1]) { return 1 }; if (-not $p[1][1]) { return -1 }
    $ma = [regex]::Matches($p[0][1], '\d+|\D+'); $mb = [regex]::Matches($p[1][1], '\d+|\D+')
    for ($i = 0; $i -lt [Math]::Max($ma.Count, $mb.Count); $i++) {
      if ($i -ge $ma.Count) { return -1 }; if ($i -ge $mb.Count) { return 1 }
      $ta = $ma[$i].Value; $tb = $mb[$i].Value
      if ($ta -match '^\d+$' -and $tb -match '^\d+$') { $na = [int64]$ta; $nb = [int64]$tb; if ($na -ne $nb) { return [Math]::Sign($na - $nb) } }
      elseif ($ta -ne $tb) { return [Math]::Sign([string]::CompareOrdinal($ta, $tb)) }
    }
    return 0
}
$VerCmp = Compare-PswVersion $TargetVersion $PrevVersion
if ($null -ne $VerCmp -and $VerCmp -lt 0) {
    LogErr "Downgrade blocked: PSWloader $PrevVersion is installed, this updater is for the older $TargetVersion. Nothing was changed."
    LogErr "Get the current updater from https://github.com/mr-Native/PSWloader/releases"
    Save-Result 'BLOCKED' $TargetVersion
    exit 3
}

# 1b. v1.3.1: the package is built on v1.3 and updates v1.3 installations only; an older (or untracked) installation keeps
#     everything and is told to install anew - its Windows has no Secure Boot/CKS setup that v1.3 drivers rely on.
if ($MinInstalled) {
    $BaseCmp = Compare-PswVersion $PrevVersion $MinInstalled
    if ($null -eq $BaseCmp -or $BaseCmp -lt 0) {
        LogErr "This updater updates PSWloader $MinInstalled or newer; installed is $PrevVersion. Nothing was changed."
        LogErr "Install PSWloader $TargetVersion anew with the install files from https://github.com/mr-Native/PSWloader/releases"
        Save-Result 'BLOCKED' $TargetVersion
        exit 3
    }
}

Progress 3 'Checking the installation'
# 1. Verify elevation & payload
$isAdmin = ([Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent()).IsInRole(
    [Security.Principal.WindowsBuiltInRole]::Administrator)
if (-not $isAdmin) {
    LogErr "Administrator privileges are required. Please run PSWUpdater.exe as Administrator."
    Save-Result 'FAIL' $TargetVersion
    Progress 100 'Update failed'
    exit 2
}

if (-not (Test-Path $PayloadDir)) {
    LogErr "Payload directory not found: $PayloadDir"
    Save-Result 'FAIL' $TargetVersion
    Progress 100 'Update failed'
    exit 2
}

Progress 8 'Installing the PSWloader certificate'
# 2. Install / refresh signing certificates
$CertsDir = Join-Path $PayloadDir 'certs'
if (Test-Path $CertsDir) {
    LogInfo "Step 1/5: Updating PSWloader signing certificates..."
    $certFiles = Get-ChildItem -Path $CertsDir -File -ErrorAction SilentlyContinue |
        Where-Object { $_.Extension -in '.cer', '.crt' }
    foreach ($cf in $certFiles) {
        try {
            $cert = New-Object System.Security.Cryptography.X509Certificates.X509Certificate2($cf.FullName)
            foreach ($storeName in @('Root', 'TrustedPublisher')) {
                $store = New-Object System.Security.Cryptography.X509Certificates.X509Store($storeName, 'LocalMachine')
                $store.Open('ReadWrite')
                $existing = $store.Certificates.Find('FindByThumbprint', $cert.Thumbprint, $false)
                if ($existing.Count -eq 0) {
                    $store.Add($cert)
                    LogOk "Installed certificate $($cf.Name) ($($cert.Thumbprint)) into LocalMachine\$storeName"
                } else {
                    LogInfo "Certificate $($cf.Name) already present in LocalMachine\$storeName"
                }
                $store.Close()
            }
        } catch {
            LogErr "Failed to install certificate $($cf.Name): $_"
        }
    }
} else {
    LogInfo "Step 1/5: No certs directory in payload, skipping."
}

Progress 12 'Preparing the graphics driver settings'
# 2b. v1.0.5 (the GPU driver install failed on a Windows To Go drive that never ran PSWSetup): the GPU driver
#     needs the console VBIOS in System32\drivers\ps5-vbios.bin and a few registry values that only PSWSetup wrote. The
#     firmware puts \PS5VBIOS.BIN on the boot EFI partition at every start; copy it (checked like the driver checks it) and
#     set the same values as PSWSetup, before the driver package is installed.
try {
    $vbDst = Join-Path $env:SystemRoot 'System32\drivers\ps5-vbios.bin'
    $okRom = { param([byte[]]$r) $len = if ($r.Length -ge 3) { [int]$r[2] * 512 } else { 0 }; $sum = 0
               if ($len -ge 512 -and $len -le $r.Length) { for ($k = 0; $k -lt $len; $k++) { $sum = ($sum + $r[$k]) % 256 } }
               ($r.Length -ge 3 -and $r[0] -eq 0x55 -and $r[1] -eq 0xAA -and $len -ge 512 -and $len -le $r.Length -and $sum -eq 0) }
    $have = (Test-Path $vbDst) -and (& $okRom ([IO.File]::ReadAllBytes($vbDst)))
    if (-not $have) {
        $found = $false
        $esp = Mount-Esp
        if ($esp) {
            try {
                if (Test-Path "$($esp.Root)\PS5VBIOS.BIN") {
                    $rom = [IO.File]::ReadAllBytes("$($esp.Root)\PS5VBIOS.BIN")
                    if (& $okRom $rom) { [IO.File]::WriteAllBytes($vbDst, $rom); $found = $true; LogOk "GPU: console VBIOS copied from the EFI partition to $vbDst" }
                    else { LogWarn "GPU: \PS5VBIOS.BIN on the EFI partition is not a valid ROM image" }
                }
            } finally { Dismount-Esp $esp }
        }
        if (-not $found) { LogWarn "GPU: no console VBIOS found - start Windows once with PSWloader, then run the updater again" }
    } else { LogInfo "GPU: console VBIOS present ($vbDst)" }
    $cs = 'HKLM:\SYSTEM\CurrentControlSet'
    $regs = @(
        @("$cs\Services\bc250kmd\Parameters\DefaultsV2", 'EnableDisplayModes', 2),
        @("$cs\Services\bc250kmd\Parameters\DefaultsV2", 'EnableDpAudio', 1),
        @("$cs\Services\bc250kmd\Parameters\DefaultsV2", 'EnableDpAudioContainerId', 1),
        @("$cs\Services\bc250kmd\Parameters\DefaultsV2", 'EnableDpAudioEndpoint', 1),
        @("$cs\Services\bc250kmd\Parameters\DefaultsV2", 'EnableDpAudioStream', 1),
        @('HKLM:\SOFTWARE\amdgpu-wddm\DesktopRouter', 'DwmForceCpu', 0),
        @('HKLM:\SOFTWARE\amdgpu-wddm\DesktopRouter', 'RequireKmdSwitches', 0),
        @("$cs\Control\GraphicsDrivers", 'TdrDelay', 10),
        @("$cs\Control\GraphicsDrivers", 'TdrDdiDelay', 10))
    foreach ($r in $regs) {
        if (-not (Test-Path $r[0])) { New-Item -Path $r[0] -Force | Out-Null }
        New-ItemProperty -Path $r[0] -Name $r[1] -Value $r[2] -PropertyType DWord -Force | Out-Null
    }
    # v1.3.3: clear legacy DirectFlipFront=0 so bc250d3d_router uses its native D3D11_1 DirectFlip front (absent = on)
    if ((Get-ItemProperty 'HKLM:\SOFTWARE\amdgpu-wddm\DesktopRouter' -Name 'DirectFlipFront' -ErrorAction SilentlyContinue).DirectFlipFront -eq 0) {
        Remove-ItemProperty -Path 'HKLM:\SOFTWARE\amdgpu-wddm\DesktopRouter' -Name 'DirectFlipFront' -ErrorAction SilentlyContinue
    }
    # v1.2.1: Direct3D 10/11 programs on the GPU driver (AppRouter Mode, REG_SZ). v1.2 and older never set it: every
    # Direct3D 11 program ran on the CPU driver at feature level 10_0 (Unity games failed)
    if (-not (Test-Path 'HKLM:\SOFTWARE\amdgpu-wddm\AppRouter')) { New-Item -Path 'HKLM:\SOFTWARE\amdgpu-wddm\AppRouter' -Force | Out-Null }
    New-ItemProperty -Path 'HKLM:\SOFTWARE\amdgpu-wddm\AppRouter' -Name Mode -Value 'gpu-default' -PropertyType String -Force | Out-Null
    # v1.2.1: DXVK cachedDynamicResources (machine env) - speeds the per-draw dynamic constant-buffer Map, the dominant CPU-submit cost
    [Environment]::SetEnvironmentVariable('DXVK_CONFIG', 'd3d11.cachedDynamicResources=a', 'Machine')
    # v1.3.2: clear broken VKD3D_CONFIG=single_queue if present (breaks amdgpu_wddm_d3d12.dll inline queue mode)
    if ([Environment]::GetEnvironmentVariable('VKD3D_CONFIG', 'Machine') -eq 'single_queue') {
        [Environment]::SetEnvironmentVariable('VKD3D_CONFIG', $null, 'Machine')
        LogOk "GPU: cleared stale VKD3D_CONFIG=single_queue"
    }
    LogOk "GPU: driver settings set (DefaultsV2, DesktopRouter, AppRouter, TDR) as by PSWSetup"
} catch {
    LogWarn "GPU: could not prepare the driver prerequisites: $_"
}

Progress 16 'Installing the Visual C++ runtime'
# 2c. v1.1: x64 VC runtime DLLs for the GPU user-mode driver - BEFORE the drivers (a v1.0.4 install had none: during the GPU
# driver install DWM crash-looped, the screen flashed and the updater looked stuck) (msvcp140, vcruntime140, vcruntime140_1). Without them DWM
# cannot create its D3D device (0x889800B2) and the screen stays black after the GPU driver - installs where VC_redist hung.
$VcrtDir = Join-Path $PayloadDir 'vcruntime\x64'
if (Test-Path $VcrtDir) {
    foreach ($src in Get-ChildItem -Path $VcrtDir -Filter '*.dll' -File) {
        try {
            $dst = Join-Path "$env:SystemRoot\System32" $src.Name
            $new = $src.VersionInfo.FileVersionRaw
            $old = if (Test-Path $dst) { (Get-Item $dst).VersionInfo.FileVersionRaw } else { $null }
            if (-not $old -or $old -lt $new) {
                Copy-Item -Path $src.FullName -Destination $dst -Force
                LogOk "$($src.Name) $new -> System32 (was $(if ($old) { $old } else { 'missing' }))"
            }
        } catch {
            LogWarn "Could not install $($src.Name): $_"
        }
    }
}

# 3. Install / update all drivers in payload\drivers\*
$DriversDir = Join-Path $PayloadDir 'drivers'
if (Test-Path $DriversDir) {
    LogInfo "Step 2/5: Updating PSWloader drivers..."
    $infs = Get-ChildItem -Path $DriversDir -Filter '*.inf' -Recurse -File -ErrorAction SilentlyContinue |
        Sort-Object FullName
    $di = 0
    foreach ($inf in $infs) {
        $dn = if ($DriverNames.ContainsKey($inf.Name.ToLower())) { $DriverNames[$inf.Name.ToLower()] } else { "driver $($inf.BaseName)" }
        Progress (20 + [int](50 * $di / [Math]::Max(1, $infs.Count))) "Installing the $dn"; $di++
        $rel = $inf.FullName.Substring($DriversDir.Length).TrimStart('\')
        LogInfo "  Installing driver: $rel"
        $pwrDevs = @()
        $pwrUnbound = @()
        if ($inf.Name -ieq 'ps5pwr.inf') {
            $all9107 = @(Get-PnpDevice -PresentOnly -ErrorAction SilentlyContinue |
                Where-Object { @($_.HardwareID) -like 'PCI\VEN_104D&DEV_9107*' })
            $pwrDevs = @($all9107 | Where-Object { $_.Service -eq 'ps5pwr' })
            $pwrUnbound = @($all9107 | Where-Object { $_.Service -ne 'ps5pwr' })
            # v1.2: a bound ps5pwr never gets 'pnputil /install' - not even with the same version number (two
            # builds can share one). The loaded file decides: same as the package -> nothing to do, else stage + image switch.
            # v1.2.2: unbound 104D:9107 (e.g. PS5 Slim upgrading from v1.2) is also staged + reinstall-at-boot, never installed live.
            $img = [string](Get-ItemProperty 'HKLM:\SYSTEM\CurrentControlSet\Services\ps5pwr' -Name ImagePath -ErrorAction SilentlyContinue).ImagePath
            $imgFile = $img -replace '^\\SystemRoot', $env:SystemRoot
            $same = (Test-Path -LiteralPath $imgFile) -and ((Get-FileHash -LiteralPath $imgFile).Hash -eq (Get-FileHash -LiteralPath (Join-Path $inf.DirectoryName 'ps5pwr.sys')).Hash)
            if ($pwrDevs.Count -and -not $pwrUnbound.Count -and $same) { LogInfo "  ps5pwr: the loaded driver file is this package's - nothing to do"; $script:DriversUpToDate++; continue }
        }
        # v1.1 / v1.3.4-beta-r3 (#84): a bound GPU driver NEVER gets live 'pnputil /install' - not even when the
        # DriverVer number matches (a fresher build date or .cat timestamp still triggers a live bc250kmd unload/reload
        # which freezes the display while PSWUpdateScreen holds input hooks). If bc250kmd.sys + UMDs + version all match
        # the loaded package, skip pnputil completely; otherwise stage-only (/add-driver) + ConfigFlags 0x20 at next boot.
        $gpuDevs = @()
        $deferredDevs = @()
        if ($inf.Name -ieq 'ps5gpu.inf') {
            $newVer = ((Select-String -Path $inf.FullName -Pattern '^\s*DriverVer\s*=\s*[^,]+,\s*([0-9.]+)' | Select-Object -First 1).Matches.Groups[1].Value)
            $allGpu = @(Get-PnpDevice -PresentOnly -ErrorAction SilentlyContinue |
                Where-Object { $_.Service -eq 'bc250kmd' -and @($_.HardwareID) -like 'PCI\VEN_1002&DEV_13*' })
            if ($allGpu.Count) {
                $gpuChanged = $false
                $kImg = [string](Get-ItemProperty 'HKLM:\SYSTEM\CurrentControlSet\Services\bc250kmd' -Name ImagePath -ErrorAction SilentlyContinue).ImagePath
                $kImgFile = $kImg -replace '^\\SystemRoot', $env:SystemRoot
                $srcKmd = Join-Path $inf.DirectoryName 'bc250kmd.sys'
                if (-not (Test-Path -LiteralPath $kImgFile) -or (Get-FileHash -LiteralPath $kImgFile).Hash -ne (Get-FileHash -LiteralPath $srcKmd).Hash) {
                    $gpuChanged = $true
                }
                if (-not $gpuChanged) {
                    foreach ($gd in $allGpu) {
                        if (($gd | Get-PnpDeviceProperty DEVPKEY_Device_DriverVersion -ErrorAction SilentlyContinue).Data -ne $newVer) { $gpuChanged = $true; break }
                    }
                }
                if (-not $gpuChanged) {
                    try {
                        $drvRepo = Get-ChildItem "$env:SystemRoot\System32\DriverStore\FileRepository\ps5gpu.inf_amd64_*" -Directory -ErrorAction SilentlyContinue |
                            Sort-Object LastWriteTime -Descending | Select-Object -First 1
                        if (-not $drvRepo) {
                            $gpuChanged = $true
                        } else {
                            foreach ($uRel in @('desktop\bc250d3d_router.dll', 'd3d11\amdgpu_wddm_d3d11.dll', 'd3d11\amdgpu_wddm_d3d1132.dll', 'd3d12\amdgpu_wddm_d3d12.dll')) {
                                $sU = Join-Path $inf.DirectoryName $uRel; $dU = Join-Path $drvRepo.FullName $uRel
                                if ((Test-Path -LiteralPath $sU) -and (-not (Test-Path -LiteralPath $dU) -or (Get-FileHash -LiteralPath $sU).Hash -ne (Get-FileHash -LiteralPath $dU).Hash)) {
                                    $gpuChanged = $true; break
                                }
                            }
                        }
                    } catch { $gpuChanged = $true }
                }
                if (-not $gpuChanged) {
                    LogInfo "  ps5gpu: the loaded GPU driver and UMDs already match this package - nothing to do"
                    $script:DriversUpToDate++; continue
                }
                $gpuDevs = $allGpu
            }
        }
        # v1.3.4-beta-r3 (#84): bound PS5 storage/network/BT drivers (ps5m2flt, ps5nvmsi, ps5wifi, ps5gbe, ps5btx) also
        # never get live 'pnputil /install' - a newly signed .cat timestamp can restart the boot NVMe filter or IW620
        # DMA live and freeze the update. Skip when the loaded .sys matches, else stage + reinstall at next boot.
        $ps5SafeMap = @{
            'ps5wifi.inf'  = @('ps5wifi',  'ps5wifi.sys')
            'ps5gbe.inf'   = @('ps5gbe',   'ps5gbe.sys')
            'ps5btx.inf'   = @('ps5btx',   'ps5btx.sys')
            'ps5m2flt.inf' = @('ps5m2flt', 'ps5m2flt.sys')
            'ps5nvmsi.inf' = @('ps5nvmsi', 'ps5nvmsi.sys')
        }
        $infLower = $inf.Name.ToLower()
        if ($ps5SafeMap.ContainsKey($infLower)) {
            $sName = $ps5SafeMap[$infLower][0]; $sFile = $ps5SafeMap[$infLower][1]
            $srcSys = Join-Path $inf.DirectoryName $sFile
            $sImg = [string](Get-ItemProperty "HKLM:\SYSTEM\CurrentControlSet\Services\$sName" -Name ImagePath -ErrorAction SilentlyContinue).ImagePath
            $sImgFile = if ($sImg) { $sImg -replace '^\\SystemRoot', $env:SystemRoot } else { '' }
            if ($sImgFile -and (Test-Path -LiteralPath $sImgFile) -and (Test-Path -LiteralPath $srcSys)) {
                $sameSys = ((Get-FileHash -LiteralPath $sImgFile).Hash -eq (Get-FileHash -LiteralPath $srcSys).Hash)
                if ($sameSys) {
                    LogInfo "  $sName`: the loaded driver file is this package's - nothing to do"
                    $script:DriversUpToDate++; continue
                }
                $bound = @(Get-PnpDevice -PresentOnly -ErrorAction SilentlyContinue | Where-Object { $_.Service -eq $sName })
                if ($bound.Count -or $sName -eq 'ps5m2flt' -or $sName -eq 'ps5nvmsi') {
                    $deferredDevs = $bound
                }
            }
        }
        $deferLive = ($pwrDevs.Count -gt 0 -or $pwrUnbound.Count -gt 0 -or $gpuDevs.Count -gt 0 -or $deferredDevs.Count -gt 0 -or ($ps5SafeMap.ContainsKey($infLower) -and ($infLower -eq 'ps5m2flt.inf' -or $infLower -eq 'ps5nvmsi.inf') -and (Test-Path "HKLM:\SYSTEM\CurrentControlSet\Services\$($ps5SafeMap[$infLower][0])")))
        $pnpArgs = if ($deferLive) { "/add-driver `"$($inf.FullName)`"" } else { "/add-driver `"$($inf.FullName)`" /install" }
        $p = Start-Process -FilePath "$env:SystemRoot\System32\pnputil.exe" `
            -ArgumentList $pnpArgs `
            -NoNewWindow -PassThru `
            -RedirectStandardOutput "$env:TEMP\pswupd-pnp-out.txt" `
            -RedirectStandardError "$env:TEMP\pswupd-pnp-err.txt"
        $null = $p.Handle   # Windows PowerShell 5.1: keeps ExitCode readable after WaitForExit without -Wait
        # v1.3.4-beta-r3: at most 90 s per package so a hung pnputil never stalls the update screen
        if (-not $p.WaitForExit(90000)) {
            try { $p.Kill() } catch { }
            LogInfo "  Driver $rel`: pnputil did not finish in 90 s - the update goes on, Windows completes the driver at the next start"
            continue
        }
        $out = ''
        if (Test-Path "$env:TEMP\pswupd-pnp-out.txt") { $out = (Get-Content "$env:TEMP\pswupd-pnp-out.txt" -Raw -ErrorAction SilentlyContinue).Trim() }
        if ($out) {
            foreach ($ol in ($out -split "`r?`n")) {
                if ($ol.Trim()) { LogInfo "    pnputil: $($ol.Trim())" }
            }
        }
        if (($p.ExitCode -eq 0 -or $p.ExitCode -eq 3010 -or $p.ExitCode -eq 259) -and ($pwrDevs.Count -or $pwrUnbound.Count)) {
            $pwrVer = ((Select-String -Path $inf.FullName -Pattern '^\s*DriverVer\s*=\s*[^,]+,\s*([0-9.]+)' | Select-Object -First 1).Matches.Groups[1].Value)
            if ($pwrDevs.Count) {
                $img = $null; try { $img = Set-Ps5PwrImageAtBoot (Join-Path $inf.DirectoryName 'ps5pwr.sys') $pwrVer } catch { $img = $null }
                $rebindOk = $true
                foreach ($d in $pwrDevs) {
                    if (-not (Set-ReinstallAtBoot $d.InstanceId)) { $rebindOk = $false }
                }
                if ($img) {
                    $script:DriversInstalled++
                    LogOk "  Driver $rel staged; the service loads it at the next start ($img, PnP rebind=$rebindOk) - no device restart now"
                } elseif ($rebindOk) {
                    $script:DriversInstalled++
                    LogOk "  Driver $rel staged; PnP rebind scheduled at next start (no live Salina restart now)"
                } else { LogWarn "  Driver $rel staged, but its file was not found in the driver store - ps5pwr stays on the old version" }
            }
            foreach ($d in $pwrUnbound) {
                if (Set-ReinstallAtBoot $d.InstanceId) { LogOk "  $($d.InstanceId): ps5pwr put in at the next start (no live Salina restart now)" }
                else { LogWarn "  $($d.InstanceId): could not set the reinstall flag for ps5pwr" }
                if (-not $pwrDevs.Count) { $script:DriversInstalled++ }
            }
        } elseif (($p.ExitCode -eq 0 -or $p.ExitCode -eq 3010 -or $p.ExitCode -eq 259) -and $gpuDevs.Count) {
            foreach ($d in $gpuDevs) {
                if (Set-ReinstallAtBoot $d.InstanceId) { LogOk "  $($d.InstanceId): GPU driver put in at the next start (no display restart now)" }
                else { LogWarn "  $($d.InstanceId): could not set the reinstall flag - the GPU stays on the old driver" }
            }
            $script:DriversInstalled++
            LogOk "  Driver $rel staged; it is installed at the next start"
        } elseif (($p.ExitCode -eq 0 -or $p.ExitCode -eq 3010 -or $p.ExitCode -eq 259) -and $deferLive) {
            foreach ($d in $deferredDevs) {
                if (Set-ReinstallAtBoot $d.InstanceId) { LogOk "  $($d.InstanceId): driver put in at the next start (no live device restart now)" }
            }
            $script:DriversInstalled++
            LogOk "  Driver $rel staged; it is installed at the next start"
        } elseif ($p.ExitCode -eq 0 -or $p.ExitCode -eq 3010) {
            $script:DriversInstalled++
            LogOk "  Driver $rel installed/updated (exit $($p.ExitCode))"
        } elseif ($p.ExitCode -eq 259) {
            $script:DriversUpToDate++
            LogInfo "  Driver $rel staged / already up to date (exit 259)"
        } else {
            $script:DriversFailed++
            LogWarn "  Driver $rel returned exit code $($p.ExitCode)"
        }
    }
    Remove-Item "$env:TEMP\pswupd-pnp-out.txt", "$env:TEMP\pswupd-pnp-err.txt" -Force -ErrorAction SilentlyContinue
} else {
    LogInfo "Step 2/5: No drivers directory in payload, skipping."
}

Progress 74 'Applying the PS5 system settings'
# 4. Reconcile critical PS5 system settings (version-independent, idempotent)
LogInfo "Step 3/5: Reconciling PS5 system and boot configuration..."

# 4a. Clean legacy SCSIAdapter class LowerFilters for ps5nvmsi (prevents 0x7B double-attach)
try {
    $scsiClassKey = 'HKLM:\SYSTEM\CurrentControlSet\Control\Class\{4d36e97b-e325-11ce-bfc1-08002be10318}'
    if (Test-Path $scsiClassKey) {
        $lf = (Get-ItemProperty -Path $scsiClassKey -Name 'LowerFilters' -ErrorAction SilentlyContinue).LowerFilters
        if ($lf -and ($lf -contains 'ps5nvmsi')) {
            $newLf = @($lf | Where-Object { $_ -ne 'ps5nvmsi' })
            if ($newLf.Count -gt 0) {
                Set-ItemProperty -Path $scsiClassKey -Name 'LowerFilters' -Value $newLf -Type MultiString
            } else {
                Remove-ItemProperty -Path $scsiClassKey -Name 'LowerFilters' -ErrorAction SilentlyContinue
            }
            LogOk "Removed legacy ps5nvmsi entry from SCSIAdapter class LowerFilters"
        }
    }
} catch {
    LogWarn "Could not inspect SCSIAdapter class LowerFilters: $_"
}

# 4b. Ensure BCD flags (testsigning, disabledynamictick, bootstatuspolicy)
# v1.3.2: with Secure Boot on (v1.3: CKS-signed drivers) Windows refuses test signing - bcdedit returned 1 and the update
#         ended "with 2 warnings", which read like a failed update; it is not needed there, so it is not set
$SecureBootOn = $false; try { $SecureBootOn = [bool](Confirm-SecureBootUEFI -ErrorAction Stop) } catch { }
if ($SecureBootOn) { LogInfo "Secure Boot is on: the drivers run CKS-signed, test signing is not needed" }
foreach ($target in @('{current}', '{default}')) {
    foreach ($pair in @(
        @('testsigning', 'on'),
        @('disabledynamictick', 'yes'),
        @('bootstatuspolicy', 'IgnoreAllFailures')
    )) {
        if ($SecureBootOn -and $pair[0] -eq 'testsigning') { continue }
        $bp = Start-Process -FilePath "$env:SystemRoot\System32\bcdedit.exe" `
            -ArgumentList "/set $target $($pair[0]) $($pair[1])" `
            -NoNewWindow -Wait -PassThru
        if ($bp.ExitCode -ne 0) {
            LogWarn "bcdedit /set $target $($pair[0]) $($pair[1]) returned $($bp.ExitCode)"
        }
    }
}
LogOk "Verified BCD boot configuration"

# 4c. Prevent Windows Update from overwriting PS5 drivers
try {
    $wuKey = 'HKLM:\SOFTWARE\Policies\Microsoft\Windows\WindowsUpdate'
    if (-not (Test-Path $wuKey)) { New-Item -Path $wuKey -Force | Out-Null }   # v1.3.2: -Force on the existing key emptied the WU policies (AU subkey included)
    Set-ItemProperty -Path $wuKey -Name 'ExcludeWUDriversInQualityUpdate' -Value 1 -Type DWord
    LogOk "Verified ExcludeWUDriversInQualityUpdate = 1"
} catch {
    LogWarn "Could not set ExcludeWUDriversInQualityUpdate: $_"
}

# 4d. Cache console-extracted \PS5WIFIFW.BIN from ESP to System32\drivers\ps5wifi_fw.bin (warm-reboot fallback)
try {
    $wifiFwDst = "$env:SystemRoot\System32\drivers\ps5wifi_fw.bin"
    if (-not (Test-Path $wifiFwDst)) {
        $foundFw = $null
        foreach ($d in (Get-PSDrive -PSProvider FileSystem -ErrorAction SilentlyContinue)) {
            $cand = Join-Path $d.Root 'PS5WIFIFW.BIN'
            if (Test-Path $cand) { $foundFw = $cand; break }
        }
        $espW = $null
        if (-not $foundFw) {
            $espW = Mount-Esp
            if ($espW -and (Test-Path "$($espW.Root)\PS5WIFIFW.BIN")) { $foundFw = "$($espW.Root)\PS5WIFIFW.BIN" }
        }
        if ($foundFw) {
            Copy-Item -Path $foundFw -Destination $wifiFwDst -Force
            LogOk "Cached console Wi-Fi firmware from $foundFw to $wifiFwDst"
        }
        Dismount-Esp $espW
    }
} catch {
    LogWarn "Could not cache PS5WIFIFW.BIN fallback: $_"
}

# 4d2. v1.0.5: memory integrity (HVCI) and VBS off - with them on, Windows refuses the PS5 kernel drivers (Code 39)
try {
    $dg = 'HKLM:\SYSTEM\CurrentControlSet\Control\DeviceGuard'
    $hv = "$dg\Scenarios\HypervisorEnforcedCodeIntegrity"
    if (-not (Test-Path $hv)) { New-Item -Path $hv -Force | Out-Null }
    if ((Get-ItemProperty -Path $hv -Name Enabled -ErrorAction SilentlyContinue).Enabled -ne 0) {
        Set-ItemProperty -Path $hv -Name Enabled -Value 0 -Type DWord; LogOk "Memory integrity (HVCI) turned off - takes effect after the restart" }
    if ((Get-ItemProperty -Path $dg -Name EnableVirtualizationBasedSecurity -ErrorAction SilentlyContinue).EnableVirtualizationBasedSecurity -ne 0) {
        Set-ItemProperty -Path $dg -Name EnableVirtualizationBasedSecurity -Value 0 -Type DWord; LogOk "VBS turned off - takes effect after the restart" }
} catch {
    LogWarn "Could not turn off memory integrity: $_"
}

# 4d3. v1.2.2: HDMI audio MSI + MediaTek Wi-Fi PS5 Salina PCIe L0/no-ASPM settings (for existing installs)
try {
    foreach ($hd in @(Get-PnpDevice -PresentOnly -ErrorAction SilentlyContinue | Where-Object { $_.InstanceId -like 'PCI\VEN_1002&DEV_13EA*' })) {
        $mk = "HKLM:\SYSTEM\CurrentControlSet\Enum\$($hd.InstanceId)\Device Parameters\Interrupt Management\MessageSignaledInterruptProperties"
        if (-not (Test-Path $mk)) { New-Item -Path $mk -Force | Out-Null }   # v1.3.2: -Force emptied the key (MessageNumberLimit)
        if ((Get-ItemProperty -Path $mk -Name MSISupported -ErrorAction SilentlyContinue).MSISupported -ne 1) {
            Set-ItemProperty -Path $mk -Name MSISupported -Value 1 -Type DWord
            LogOk "HDMI audio ($($hd.InstanceId)): MSISupported = 1"
        }
    }
    # v1.3.2: persistent HDMI audio recovery after GPU updates (restart HDAUDIO codec if HDMI endpoint is missing)
    $hcod = @(Get-PnpDevice -PresentOnly -ErrorAction SilentlyContinue | Where-Object { $_.InstanceId -like 'HDAUDIO\FUNC_01&VEN_1002&DEV_AA01*' -and $_.Status -eq 'OK' }) | Select-Object -First 1
    $hepOk = @(Get-PnpDevice -Class AudioEndpoint -PresentOnly -ErrorAction SilentlyContinue | Where-Object { $_.FriendlyName -match 'HDMI|High Definition Audio' -and $_.Status -eq 'OK' }).Count -gt 0
    if ($hcod -and -not $hepOk) {
        $hp = Start-Process -FilePath "$env:SystemRoot\System32\pnputil.exe" -ArgumentList "/restart-device `"$($hcod.InstanceId)`"" -NoNewWindow -PassThru -ErrorAction SilentlyContinue
        if ($hp -and -not $hp.WaitForExit(15000)) { try { $hp.Kill() } catch { } }
        LogOk "HDMI audio: restarted codec $($hcod.InstanceId) to re-enumerate HDMI endpoint"
    }
    # v1.3.3-r2: ensure EnableSharedResidency=1 and clear any stale MemoryManager commit-limit overrides
    try {
        $gmm = 'HKLM:\SYSTEM\CurrentControlSet\Control\GraphicsDrivers\MemoryManager'
        if (Test-Path $gmm) {
            Remove-ItemProperty -Path $gmm -Name 'SystemPartitionCommitLimitPercentage' -ErrorAction SilentlyContinue
            Remove-ItemProperty -Path $gmm -Name 'SystemPartitionCommitLimitPercentageMax' -ErrorAction SilentlyContinue
        }
        $kmdDef = 'HKLM:\SYSTEM\CurrentControlSet\Services\bc250kmd\Parameters\DefaultsV2'
        if (Test-Path $kmdDef) {
            New-ItemProperty -Path $kmdDef -Name 'EnableSharedResidency' -Value 1 -PropertyType DWord -Force | Out-Null
        }
        LogOk "Memory: 6 GB default VRAM + shared GPU memory residency verified (EnableSharedResidency=1)"
        # v1.3.31 (GitHub #58): clear bc250kmd UnconfirmedStarts after driver update so the immediate post-update restart never trips BootLoopGuard (Code 43)
        $sv2 = 'HKLM:\SYSTEM\CurrentControlSet\Services\bc250kmd\SharedState\StateV2'
        $actGen = (Get-ItemProperty $sv2 -Name Active -ErrorAction SilentlyContinue).Active
        if ($actGen -and (Test-Path "$sv2\Generations\$actGen\Data")) {
            New-ItemProperty -Path "$sv2\Generations\$actGen\Data" -Name 'UnconfirmedStarts' -Value 0 -PropertyType DWord -Force | Out-Null
            LogOk "GPU: reset BootLoopGuard UnconfirmedStarts=0 for post-update restart"
        }
    } catch { }
    # v1.3.3: generic NVMe/USB-aware pagefile for 6 GiB VRAM + 8.67 GiB RAM unified-memory headroom (also fixes USB Windows-To-Go 0 MB pagefile OOMs)
    try {
        $volC = Get-Volume -DriveLetter C -ErrorAction SilentlyContinue
        if ($volC -and $volC.SizeRemaining -ge 32GB) {
            $partC = Get-Partition -DriveLetter C -ErrorAction SilentlyContinue
            $diskC = if ($partC) { Get-PhysicalDisk -ErrorAction SilentlyContinue | Where-Object { $_.DeviceId -eq [string]$partC.DiskNumber } | Select-Object -First 1 } else { $null }
            $pfSpec = if ($diskC -and $diskC.BusType -eq 'NVMe') { 'C:\pagefile.sys 8192 16384' } else { 'C:\pagefile.sys 4096 12288' }
            New-ItemProperty -Path 'HKLM:\SYSTEM\CurrentControlSet\Control\Session Manager\Memory Management' -Name 'PagingFiles' -PropertyType MultiString -Value @($pfSpec) -Force | Out-Null
            LogOk "Memory: configured pagefile ($pfSpec)"
        }
    } catch { }
    # v1.3.2: generic CPU/GPU low-latency gaming optimizations for existing installs
    $mm = 'HKLM:\SOFTWARE\Microsoft\Windows NT\CurrentVersion\Multimedia\SystemProfile'
    if (-not (Test-Path "$mm\Tasks\Games")) { New-Item -Path "$mm\Tasks\Games" -Force | Out-Null }
    New-ItemProperty -Path $mm -Name 'SystemResponsiveness' -Value 0 -PropertyType DWord -Force | Out-Null
    New-ItemProperty -Path $mm -Name 'NetworkThrottlingIndex' -Value (-1) -PropertyType DWord -Force | Out-Null
    New-ItemProperty -Path "$mm\Tasks\Games" -Name 'GPU Priority' -Value 8 -PropertyType DWord -Force | Out-Null
    New-ItemProperty -Path "$mm\Tasks\Games" -Name 'Priority' -Value 6 -PropertyType DWord -Force | Out-Null
    New-ItemProperty -Path "$mm\Tasks\Games" -Name 'Scheduling Category' -Value 'High' -PropertyType String -Force | Out-Null
    New-ItemProperty -Path "$mm\Tasks\Games" -Name 'SFIO Priority' -Value 'High' -PropertyType String -Force | Out-Null
    # v1.3.3 (PCVR / VR): full generic VR runtime, Vulkan ICD, H.264 MFT, ADL, MMCSS, USB & wireless low-latency support
    foreach ($tSpec in @(@('Pro Audio', 8, 6), @('DisplayPostProcessing', 8, 8))) {
        $tk = "$mm\Tasks\$($tSpec[0])"
        if (-not (Test-Path $tk)) { New-Item -Path $tk -Force | Out-Null }
        New-ItemProperty -Path $tk -Name 'GPU Priority' -Value $tSpec[1] -PropertyType DWord -Force | Out-Null
        New-ItemProperty -Path $tk -Name 'Priority' -Value $tSpec[2] -PropertyType DWord -Force | Out-Null
        New-ItemProperty -Path $tk -Name 'Scheduling Category' -Value 'High' -PropertyType String -Force | Out-Null
        New-ItemProperty -Path $tk -Name 'SFIO Priority' -Value 'High' -PropertyType String -Force | Out-Null
    }
    # v1.3.3: remove stale OverlayTestMode=5 (disabling DWM MPO triggers DWM 0x889800b2 crash loop -> GPU Code 43 in DX12 games)
    if ((Get-ItemProperty 'HKLM:\SOFTWARE\Microsoft\Windows\Dwm' -Name 'OverlayTestMode' -ErrorAction SilentlyContinue).OverlayTestMode -eq 5) {
        Remove-ItemProperty -Path 'HKLM:\SOFTWARE\Microsoft\Windows\Dwm' -Name 'OverlayTestMode' -ErrorAction SilentlyContinue
        LogOk "GPU: removed stale OverlayTestMode=5 (restored DWM MPO stability for DX12 games)"
    }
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
            if (-not (Test-Path 'HKLM:\SOFTWARE\Khronos\Vulkan\Drivers')) { New-Item -Path 'HKLM:\SOFTWARE\Khronos\Vulkan\Drivers' -Force | Out-Null }
            (Get-Item 'HKLM:\SOFTWARE\Khronos\Vulkan\Drivers').Property | Where-Object { $_ -match '(?i)(ps5gpu|bc250kmd)\.inf' -and $_ -ne $vk64 } | ForEach-Object { Remove-ItemProperty -Path 'HKLM:\SOFTWARE\Khronos\Vulkan\Drivers' -Name $_ -Force -ErrorAction SilentlyContinue }
            New-ItemProperty -Path 'HKLM:\SOFTWARE\Khronos\Vulkan\Drivers' -Name $vk64 -Value 0 -PropertyType DWord -Force | Out-Null
            $dsRoot = Split-Path (Split-Path $vk64 -Parent) -Parent
            $mft64 = Join-Path $dsRoot 'mft\amdgpu_wddm_mft_h264.dll'
            # v1.3.4 (fixes #75): remove PSWloader-copied atiadlxx/atiadlxy from System32/SysWOW64 (keep in DriverStore only)
            foreach ($staleAdl in @("$env:SystemRoot\System32\atiadlxx.dll", "$env:SystemRoot\SysWOW64\atiadlxy.dll")) {
                if (Test-Path $staleAdl) {
                    $fv = [string](Get-Item $staleAdl -ErrorAction SilentlyContinue).VersionInfo.FileVersion
                    if ($fv -match '^(0|40)\.7\.216\.') {
                        Remove-Item $staleAdl -Force -ErrorAction SilentlyContinue
                        LogOk "GPU: removed stale System ADL shim $staleAdl (fixes AMD AGS DX11 device creation)"
                    }
                }
            }
        }
        if (-not ($mft64 -and (Test-Path $mft64))) {
            $mftCand = @(Get-ChildItem "$env:SystemRoot\System32\DriverStore\FileRepository\ps5gpu.inf_*\mft\amdgpu_wddm_mft_h264.dll" -ErrorAction SilentlyContinue | Sort-Object LastWriteTime -Descending) | Select-Object -First 1
            if ($mftCand) { $mft64 = $mftCand.FullName }
        }
        # v1.3.4-r9: amdgpu_wddm_mft_h264.dll exports no DllRegisterServer (regsvr32 fails silently).
        # Register COM InprocServer32 + Media Foundation Route A directly from Bc250BuildMftRegistration.
        if ($mft64 -and (Test-Path $mft64)) {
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
                LogOk "GPU: registered BC-250 H.264 Encoder MFT (COM + MediaFoundation): $mft64"
            } else {
                LogWarn "GPU: Bc250BuildMftRegistration failed for $mft64 (hr=0x$($mftHr.ToString('X8')))"
            }
        }
        # v1.3.4 (fixes #72): remove stray CuMode in bc250kmd\Parameters if StateV2 has not initialized yet
        $sv2Act = [string](Get-ItemProperty 'HKLM:\SYSTEM\CurrentControlSet\Services\bc250kmd\SharedState\StateV2' -Name Active -ErrorAction SilentlyContinue).Active
        if (-not $sv2Act) {
            Remove-ItemProperty -Path 'HKLM:\SYSTEM\CurrentControlSet\Services\bc250kmd\Parameters' -Name 'CuMode' -ErrorAction SilentlyContinue
        }
        if ($vk32 -and (Test-Path $vk32)) {
            if (-not (Test-Path 'HKLM:\SOFTWARE\WOW6432Node\Khronos\Vulkan\Drivers')) { New-Item -Path 'HKLM:\SOFTWARE\WOW6432Node\Khronos\Vulkan\Drivers' -Force | Out-Null }
            (Get-Item 'HKLM:\SOFTWARE\WOW6432Node\Khronos\Vulkan\Drivers').Property | Where-Object { $_ -match '(?i)(ps5gpu|bc250kmd)\.inf' -and $_ -ne $vk32 } | ForEach-Object { Remove-ItemProperty -Path 'HKLM:\SOFTWARE\WOW6432Node\Khronos\Vulkan\Drivers' -Name $_ -Force -ErrorAction SilentlyContinue }
            New-ItemProperty -Path 'HKLM:\SOFTWARE\WOW6432Node\Khronos\Vulkan\Drivers' -Name $vk32 -Value 0 -PropertyType DWord -Force | Out-Null
        }
    } catch { }
    if (-not (Test-Path 'HKLM:\SYSTEM\CurrentControlSet\Services\USB')) { New-Item -Path 'HKLM:\SYSTEM\CurrentControlSet\Services\USB' -Force | Out-Null }
    New-ItemProperty -Path 'HKLM:\SYSTEM\CurrentControlSet\Services\USB' -Name 'DisableSelectiveSuspend' -Value 1 -PropertyType DWord -Force | Out-Null
    try {
        powercfg /setacvalueindex scheme_current 2a737441-1930-4402-8d77-b2bebba308a3 48e6b7a6-50f5-4782-a5d4-53bb8f07e226 0 2>$null | Out-Null
        powercfg /setdcvalueindex scheme_current 2a737441-1930-4402-8d77-b2bebba308a3 48e6b7a6-50f5-4782-a5d4-53bb8f07e226 0 2>$null | Out-Null
        powercfg /setactive scheme_current 2>$null | Out-Null
        Get-ChildItem 'HKLM:\SYSTEM\CurrentControlSet\Enum\USB' -ErrorAction SilentlyContinue | ForEach-Object {
            Get-ChildItem $_.PSPath -ErrorAction SilentlyContinue | ForEach-Object {
                $dp = Join-Path $_.PSPath 'Device Parameters'
                if (Test-Path $dp) {
                    Set-ItemProperty -Path $dp -Name 'EnhancedPowerManagementEnabled' -Value 0 -Type DWord -ErrorAction SilentlyContinue
                    Set-ItemProperty -Path $dp -Name 'AllowIdleIrpInD3' -Value 0 -Type DWord -ErrorAction SilentlyContinue
                }
            }
        }
        Get-NetAdapter -Physical -ErrorAction SilentlyContinue | ForEach-Object {
            foreach ($prop in @('EEE', '*EEE', 'EnergyEfficientEthernet', 'PowerSavingMode', 'GreenEthernet', 'UltraLowPowerMode')) {
                Set-NetAdapterAdvancedProperty -Name $_.Name -RegistryKeyword $prop -RegistryValue 0 -NoRestart -ErrorAction SilentlyContinue
            }
        }
        foreach ($vrDir in @('C:\Program Files (x86)\Steam\steamapps\common\SteamVR', 'C:\Program Files\Oculus', 'C:\Program Files\Virtual Desktop Streamer', 'C:\Program Files\ALVR')) {
            if (Test-Path $vrDir) { Add-MpPreference -ExclusionPath $vrDir -ErrorAction SilentlyContinue }
        }
    } catch { }
    New-ItemProperty -Path 'HKLM:\SYSTEM\CurrentControlSet\Control\PriorityControl' -Name 'Win32PrioritySeparation' -Value 0x26 -PropertyType DWord -Force | Out-Null
    New-ItemProperty -Path 'HKLM:\SYSTEM\CurrentControlSet\Control\Session Manager\kernel' -Name 'GlobalTimerResolutionRequests' -Value 1 -PropertyType DWord -Force | Out-Null
    New-ItemProperty -Path 'HKLM:\SYSTEM\CurrentControlSet\Control\Session Manager\Memory Management' -Name 'DisablePagingExecutive' -Value 0 -PropertyType DWord -Force | Out-Null
    if (-not (Test-Path 'HKLM:\SYSTEM\CurrentControlSet\Control\Power\PowerThrottling')) { New-Item -Path 'HKLM:\SYSTEM\CurrentControlSet\Control\Power\PowerThrottling' -Force | Out-Null }
    New-ItemProperty -Path 'HKLM:\SYSTEM\CurrentControlSet\Control\Power\PowerThrottling' -Name 'PowerThrottlingOff' -Value 1 -PropertyType DWord -Force | Out-Null
    if (-not (Test-Path 'HKLM:\SOFTWARE\Policies\Microsoft\Windows\GameDVR')) { New-Item -Path 'HKLM:\SOFTWARE\Policies\Microsoft\Windows\GameDVR' -Force | Out-Null }
    New-ItemProperty -Path 'HKLM:\SOFTWARE\Policies\Microsoft\Windows\GameDVR' -Name 'AllowGameDVR' -Value 0 -PropertyType DWord -Force | Out-Null
    if (-not (Test-Path 'HKLM:\SOFTWARE\Policies\Microsoft\Windows\DeliveryOptimization')) { New-Item -Path 'HKLM:\SOFTWARE\Policies\Microsoft\Windows\DeliveryOptimization' -Force | Out-Null }
    New-ItemProperty -Path 'HKLM:\SOFTWARE\Policies\Microsoft\Windows\DeliveryOptimization' -Name 'DODownloadMode' -Value 0 -PropertyType DWord -Force | Out-Null
    try {
        & fsutil.exe behavior set DisableLastAccess 1 2>$null | Out-Null
        & fsutil.exe behavior set Disable8dot3 1 2>$null | Out-Null
        & bcdedit.exe /set '{current}' tscsyncpolicy Enhanced 2>$null | Out-Null
    } catch { }
    if (Test-Path 'HKLM:\SYSTEM\CurrentControlSet\Services\DiagTrack') {
        Set-ItemProperty -Path 'HKLM:\SYSTEM\CurrentControlSet\Services\DiagTrack' -Name 'Start' -Value 4 -Type DWord -ErrorAction SilentlyContinue
        & sc.exe stop DiagTrack 2>$null | Out-Null
    }
    foreach ($psOpt in @(
        @('SUB_PROCESSOR', 'be337238-0d82-4146-a960-4f3749d470c7', 2),
        @('SUB_PROCESSOR', '36687f9e-e3a5-4dbf-b1dc-15eb381c6863', 0),
        @('SUB_PROCESSOR', '06cadf0e-64ed-448a-8927-ce7bf90eb35d', 10),
        @('SUB_PROCESSOR', '4009efa7-e72d-4cba-9edf-91084ea8cbc3', 1),
        @('501a4d13-42af-4429-9fd1-a8218c268e20', 'ee12f906-d277-404b-b6da-e5fa1a576df5', 0)
    )) {
        & powercfg.exe /setacvalueindex SCHEME_CURRENT $psOpt[0] $psOpt[1] "$($psOpt[2])" 2>&1 | Out-Null
        & powercfg.exe /setdcvalueindex SCHEME_CURRENT $psOpt[0] $psOpt[1] "$($psOpt[2])" 2>&1 | Out-Null
    }
    & powercfg.exe /setactive SCHEME_CURRENT 2>&1 | Out-Null
    LogOk "CPU/GPU: applied low-latency scheduling, aggressive Zen 2 boost, and PCIe ASPM off"
    $netCls = 'HKLM:\SYSTEM\CurrentControlSet\Control\Class\{4d36e972-e325-11ce-bfc1-08002be10318}'
    foreach ($sub in @(Get-ChildItem -Path $netCls -ErrorAction SilentlyContinue)) {
        $mid = [string](Get-ItemProperty -Path $sub.PSPath -Name MatchingDeviceId -ErrorAction SilentlyContinue).MatchingDeviceId
        if ($mid -match '(?i)VEN_14C3') {
            foreach ($kv in @(@('LowPowerEnable','0'), @('AutoTxPowerSave','0'), @('UAPSDSupport','0'), @('TxKeepL0','1'), @('DeInitLP','1'), @('PMEnable','0'), @('EnablePcieSwitch','0'), @('ConnIdleTimeForL1','0'), @('FwStallRecovery','1'), @('*WakeOnMagicPacket','0'), @('WakeOnPattern','0'))) {
                Set-ItemProperty -Path $sub.PSPath -Name $kv[0] -Value $kv[1] -Type String -ErrorAction SilentlyContinue
            }
            Set-ItemProperty -Path $sub.PSPath -Name 'PnPCapabilities' -Value 24 -Type DWord -ErrorAction SilentlyContinue
            LogOk "MediaTek Wi-Fi ($($sub.PSChildName)): applied PS5 Salina L0/no-ASPM/no-PS settings"
        }
    }
} catch {
    LogWarn "Could not apply HDMI audio / MediaTek Wi-Fi settings: $_"
}

Progress 80 'Updating tools and Start menu entries'
# 5. Update tools and scripts in C:\ProgramData\PSWloader\tools
LogInfo "Step 4/5: Updating PSWloader tools and scripts..."
$ToolsSrc = Join-Path $PayloadDir 'tools'
$ToolsDst = Join-Path $DataDir 'tools'
if (Test-Path $ToolsSrc) {
    try {
        New-Item -ItemType Directory -Path $ToolsDst -Force | Out-Null
        Copy-Item -Path (Join-Path $ToolsSrc '*') -Destination $ToolsDst -Recurse -Force
        LogOk "Synced tools to $ToolsDst"
        $PwrCliSrc = Join-Path $ToolsSrc 'ps5pwr\ps5pwr.ps1'
        if ((Test-Path $PwrCliSrc) -and (Test-Path 'C:\BC250\drivers\ps5pwr\v1.10')) {
            Copy-Item -LiteralPath $PwrCliSrc -Destination 'C:\BC250\drivers\ps5pwr\v1.10\ps5pwr.ps1' -Force -ErrorAction SilentlyContinue
        }
    } catch {
        LogErr "Failed to sync tools: $_"
    }
} else {
    LogInfo "No tools directory in payload, skipping."
}

# 5c. v1.0.5: ThermalManager (C:\ps5-work) - with ps5pwr 1.17+ the driver runs the fan curve and the manager stops writing fan targets
$TmSrc = Join-Path $ToolsSrc 'thermal\ps5-thermal-manager.ps1'
if ((Test-Path $TmSrc) -and (Test-Path 'C:\ps5-work\ps5-thermal-manager.ps1')) {
    try {
        $tmTask = Get-ScheduledTask -TaskName 'PSW-ThermalManager' -ErrorAction SilentlyContinue
        if ($tmTask) { Stop-ScheduledTask -TaskName 'PSW-ThermalManager' -ErrorAction SilentlyContinue }
        Copy-Item -Path $TmSrc -Destination 'C:\ps5-work\ps5-thermal-manager.ps1' -Force
        if ($tmTask) { Start-ScheduledTask -TaskName 'PSW-ThermalManager' -ErrorAction SilentlyContinue }
        LogOk "Updated the ThermalManager in C:\ps5-work"
        # v1.1: the fixed 60 C fan target task fought the driver's PS5 Linux fan curve (ps5pwr 1.17+) - removed
        if (Get-ScheduledTask -TaskName 'PSW-FanTarget' -ErrorAction SilentlyContinue) {
            Unregister-ScheduledTask -TaskName 'PSW-FanTarget' -Confirm:$false; LogOk "Removed the task PSW-FanTarget (the driver controls the fan)" }
    } catch {
        LogWarn "Could not update the ThermalManager: $_"
    }
}

# 5d. v1.1: desktop corner text - psw-hide-testmode.ps1 v2.1 also hides the edition line ("Windows 11 Pro"); only where the
#     Watermark component is installed (the script and its startup task exist)
$HtSrc = Join-Path $ToolsSrc 'psw-hide-testmode.ps1'; $HtDst = Join-Path $DataDir 'psw-hide-testmode.ps1'
if ((Test-Path $HtSrc) -and (Test-Path $HtDst) -and (Get-ScheduledTask -TaskName 'PSW-HideTestMode' -ErrorAction SilentlyContinue)) {
    try {
        Copy-Item -Path $HtSrc -Destination $HtDst -Force
        $ea = New-ScheduledTaskAction -Execute "$env:SystemRoot\System32\conhost.exe" `
            -Argument "--headless $env:SystemRoot\System32\WindowsPowerShell\v1.0\powershell.exe -NoProfile -NonInteractive -ExecutionPolicy Bypass -WindowStyle Hidden -File `"$HtDst`" -Edition"
        $es = New-ScheduledTaskSettingsSet -ExecutionTimeLimit ([TimeSpan]::Zero) -MultipleInstances Parallel -AllowStartIfOnBatteries -DontStopIfGoingOnBatteries
        Register-ScheduledTask -TaskName 'PSW-HideEdition' -Action $ea -Trigger (New-ScheduledTaskTrigger -AtLogOn) `
            -Principal (New-ScheduledTaskPrincipal -GroupId 'S-1-5-32-545' -RunLevel Limited) -Settings $es -Force -ErrorAction Stop | Out-Null
        Start-ScheduledTask -TaskName 'PSW-HideEdition' -ErrorAction SilentlyContinue
        # v1.1: the same as SYSTEM from system start with the native PSWEdition.exe - the line is gone ~30 ms after Explorer starts
        $exeSrc = Join-Path $ToolsSrc 'PSWEdition.exe'; $exeDst = Join-Path $DataDir 'PSWEdition.exe'
        if (Test-Path $exeSrc) {
            $sameExe = (Test-Path $exeDst) -and ((Get-FileHash -LiteralPath $exeSrc -Algorithm SHA256).Hash -eq (Get-FileHash -LiteralPath $exeDst -Algorithm SHA256).Hash)
            if (-not $sameExe) {
                Stop-ScheduledTask -TaskName 'PSW-HideEditionSys' -ErrorAction SilentlyContinue
                Get-Process PSWEdition -ErrorAction SilentlyContinue | Stop-Process -Force -ErrorAction SilentlyContinue
                for ($w = 0; $w -lt 10 -and (Get-Process PSWEdition -ErrorAction SilentlyContinue); $w++) { Start-Sleep -Milliseconds 100 }
                Copy-Item -Path $exeSrc -Destination $exeDst -Force
            }
        }
        $ya = New-ScheduledTaskAction -Execute $exeDst
        $ys = New-ScheduledTaskSettingsSet -ExecutionTimeLimit ([TimeSpan]::Zero) -MultipleInstances IgnoreNew -AllowStartIfOnBatteries -DontStopIfGoingOnBatteries
        Register-ScheduledTask -TaskName 'PSW-HideEditionSys' -Action $ya -Trigger (New-ScheduledTaskTrigger -AtStartup) `
            -Principal (New-ScheduledTaskPrincipal -UserId 'SYSTEM' -LogonType ServiceAccount -RunLevel Highest) -Settings $ys -Force -ErrorAction Stop | Out-Null
        Start-ScheduledTask -TaskName 'PSW-HideEditionSys' -ErrorAction SilentlyContinue
        LogOk "Desktop corner text: edition line hidden too (tasks PSW-HideEditionSys and PSW-HideEdition)"
    } catch {
        LogWarn "Could not update the desktop corner text script: $_"
    }
}

# 5e. v1.2: "PSWloader Display" is gone - with GPU driver 0.7.216.1230 Windows Settings offers the monitor's
#     resolutions and switches them directly; the Start-menu entry and its script are removed
foreach ($old in "$env:ProgramData\Microsoft\Windows\Start Menu\Programs\PSWloader Display.lnk", (Join-Path $DataDir 'psw-display.ps1'), (Join-Path $DataDir 'tools\psw-display.ps1')) {
    if (Test-Path -LiteralPath $old) { Remove-Item -LiteralPath $old -Force -ErrorAction SilentlyContinue; LogInfo "Removed $old (resolution now in Windows Settings)" }
}

# 5f. v1.2: at the first sign-in after this update's restart psw-welcome.ps1 shows
#     - the welcome window (Buy Me a Coffee + QR code) ONCE per machine: its mark (HKLM\SOFTWARE\PSWloader WelcomeShown /
#       welcome-shown.txt) counts, not the version - an update from before v1.2 shows it once, later updates do not;
#     - "What's new in <version>" once per version (mark WhatsNewShown), after the welcome or alone. Keep this step in later
#       updaters (the script carries the version's text).
$WcSrc = Join-Path $ToolsSrc 'psw-welcome.ps1'
if (Test-Path $WcSrc) {
    try {
        $wcDst = Join-Path $DataDir 'psw-welcome.ps1'
        Copy-Item -Path $WcSrc -Destination $wcDst -Force
        $wcAct = New-ScheduledTaskAction -Execute "$env:SystemRoot\System32\WindowsPowerShell\v1.0\powershell.exe" `
            -Argument "-NoProfile -WindowStyle Hidden -ExecutionPolicy Bypass -File `"$wcDst`" -Welcome -After $((Get-Date).ToFileTimeUtc())"
        $wcTrg = New-ScheduledTaskTrigger -AtLogOn; $wcTrg.Delay = 'PT20S'
        $wcPrn = New-ScheduledTaskPrincipal -GroupId 'S-1-5-32-545' -RunLevel Highest
        $wcSet = New-ScheduledTaskSettingsSet -AllowStartIfOnBatteries -DontStopIfGoingOnBatteries -ExecutionTimeLimit (New-TimeSpan -Hours 2)
        Register-ScheduledTask -TaskName 'PSWloader Welcome' -Action $wcAct -Trigger $wcTrg -Principal $wcPrn -Settings $wcSet -Force -ErrorAction Stop | Out-Null
        LogOk "What's new (and the welcome window if it never came) at the first sign-in after the restart"
    } catch { LogWarn "Could not set up the What's new window: $_" }
}

# 5f2. v1.3.2 r4: the boot confirmation script of the task PSW-BootConfirm (C:\ps5-work\ps5-postboot.ps1) comes with the
#      update too - before, only a new installation brought a new version (r4: hotplug settings only written when missing).
$PbSrc = Join-Path $ToolsSrc 'ps5-postboot.ps1'
if (Test-Path $PbSrc) {
    try {
        New-Item -ItemType Directory -Path 'C:\ps5-work' -Force | Out-Null
        Copy-Item -Path $PbSrc -Destination 'C:\ps5-work\ps5-postboot.ps1' -Force
        $BtSrc = Join-Path $ToolsSrc 'PSWBluetoothSync.ps1'
        if (Test-Path $BtSrc) { Copy-Item -Path $BtSrc -Destination 'C:\ps5-work\PSWBluetoothSync.ps1' -Force }
        LogOk 'Boot confirmation & Bluetooth sync scripts updated'
    } catch { LogWarn "Could not update the boot confirmation script: $_" }
}

# 5b. v1.0.5: support tool C:\PSWloader\selfcheck (PSWSelfCheck.cmd -> one zip with every log in ...\results)
$SelfSrc = Join-Path $ToolsSrc 'selfcheck'
if (Test-Path $SelfSrc) {
    try {
        New-Item -ItemType Directory -Path 'C:\PSWloader\selfcheck\results' -Force | Out-Null
        Copy-Item -Path (Join-Path $SelfSrc '*') -Destination 'C:\PSWloader\selfcheck' -Force
        LogOk "Installed the support tool to C:\PSWloader\selfcheck"
        if (Test-Path 'C:\PSWloader\selfcheck\PSWWatch.ps1') {   # background log (C:\PSWloader\logs\watch), at startup and every minute
            $wa = New-ScheduledTaskAction -Execute "$env:SystemRoot\System32\WindowsPowerShell\v1.0\powershell.exe" `
                -Argument '-NoProfile -NonInteractive -ExecutionPolicy Bypass -WindowStyle Hidden -File "C:\PSWloader\selfcheck\PSWWatch.ps1"'
            $wt = @((New-ScheduledTaskTrigger -AtStartup), (New-ScheduledTaskTrigger -Once -At (Get-Date) -RepetitionInterval (New-TimeSpan -Minutes 1)))
            $wp = New-ScheduledTaskPrincipal -UserId 'SYSTEM' -LogonType ServiceAccount -RunLevel Highest
            $ws = New-ScheduledTaskSettingsSet -ExecutionTimeLimit (New-TimeSpan -Minutes 5) -MultipleInstances IgnoreNew -AllowStartIfOnBatteries -DontStopIfGoingOnBatteries -StartWhenAvailable
            Register-ScheduledTask -TaskName 'PSWloader Watch' -Action $wa -Trigger $wt -Principal $wp -Settings $ws -Force -ErrorAction Stop | Out-Null
            LogOk "Background log task 'PSWloader Watch' registered (C:\PSWloader\logs\watch)"
        }
    } catch {
        LogWarn "Could not install the support tool: $_"
    }
}

# 5g. v1.2: the PSWloader Dashboard replaces the separate Start-menu entries of the builds before it ("PSWloader UEFI Boot
#     Manager", "PSWloader Support"). The icons and the Boot Manager script are copied here; the Dashboard itself (files in
#     C:\Program Files\PSWloader, its tasks, Start-menu and desktop entry) is PSWSetup's component Dashboard in step 5h.
try {
    $IconDir = Join-Path $DataDir 'icons'; New-Item -ItemType Directory -Force -Path $IconDir | Out-Null
    foreach ($i in 'psw-bootmanager.ico', 'psw-support.ico', 'psw-dashboard.ico') { $is = Join-Path $ToolsSrc "icons\$i"; $id = Join-Path $IconDir $i
        # v1.2: an icon the open Dashboard (or Explorer) holds is in use - an identical one is simply kept
        if ((Test-Path $is) -and -not ((Test-Path $id) -and (Get-FileHash $is).Hash -eq (Get-FileHash $id).Hash)) { Copy-Item $is $id -Force } }
    $bmSrc = Join-Path $ToolsSrc 'psw-uefi-bootmanager.ps1'
    if (Test-Path $bmSrc) { Copy-Item -Path $bmSrc -Destination (Join-Path $DataDir 'psw-uefi-bootmanager.ps1') -Force }
} catch { LogWarn "Icons: $_" }

# 5j. v1.3.1: the GPU driver offers every mode the monitor supports and prefers its native resolution at the highest refresh.
#     Windows keeps the mode it saved per monitor - under v1.3 that was the only mode it had (often 1920x1080@60). Once, on the
#     update from an older version, the saved display configuration is reset so Windows takes the preferred mode at the next
#     start (it rebuilds the keys; a single PS5 display loses nothing else).
if ($null -ne (Compare-PswVersion $PrevVersion 'v1.3.1-beta') -and (Compare-PswVersion $PrevVersion 'v1.3.1-beta') -lt 0) {   # once: not again from the beta to v1.3.1
    foreach ($k in 'HKLM:\SYSTEM\CurrentControlSet\Control\GraphicsDrivers\Configuration', 'HKLM:\SYSTEM\CurrentControlSet\Control\GraphicsDrivers\Connectivity') {
        try { if (Test-Path -LiteralPath $k) { Remove-Item -LiteralPath $k -Recurse -Force -ErrorAction Stop; LogOk "Saved display configuration reset ($(Split-Path -Leaf $k)) - Windows picks the preferred mode at the next start" } }
        catch { LogWarn "Saved display configuration ($(Split-Path -Leaf $k)) not reset: $_ - choose the resolution in Windows Settings" }
    }
}

# 5h. v1.2 (in-place updates from v0.4, v0.5, v1.0 or v1.1 must end with everything a new installation has):
#     the updater carries PSWSetup's engine with the non-driver parts of its payload (setup\, built by assemble) and runs the
#     components the steps above do not cover. Each component checks itself first and only installs what is missing or older
#     (the same Detect/Install as a new installation); drivers stay with step 3. Without -Quiet PSWSetup never restarts by itself.
$SetupRoot = Join-Path $Root 'setup'
$SetupEngine = Join-Path $SetupRoot 'engine\PSWSetup.ps1'
if (Test-Path $SetupEngine) {
    Progress 86 'Bringing all PSWloader components up to date'
    LogInfo "Running PSWSetup components from $SetupRoot ..."
    try {
        $comps = 'Boot,SelfCheck,PowerButton,Cmos,Tpm,NetMsi,Names,System,PowerPlan,Thermal,Tasks,Watermark,BootMenu,Dashboard,Signing'
        $sp = Start-Process -FilePath "$env:SystemRoot\System32\WindowsPowerShell\v1.0\powershell.exe" -Wait -PassThru -WindowStyle Hidden `
            -ArgumentList "-NoProfile -ExecutionPolicy Bypass -File `"$SetupEngine`" -Mode Install -Root `"$SetupRoot`" -Components $comps -NoRestart"
        if ($sp.ExitCode -in 0, 3010) { LogOk "PSWSetup components up to date (exit $($sp.ExitCode))" }
        else {   # v1.3.1: name the components that failed (setup-result.json), not only the exit code
            $failed = ''
            try { $sr = Get-Content -LiteralPath "$DataDir\setup-result.json" -Raw -ErrorAction Stop | ConvertFrom-Json
                  if ($sr.failed) { $failed = ' (' + ((@($sr.failed.PSObject.Properties) | ForEach-Object { "$($_.Name): $($_.Value)" }) -join '; ') + ')' } } catch { }
            LogWarn "PSWSetup components finished with exit $($sp.ExitCode)$failed - see C:\PSWSetup\logs" }
    } catch { LogWarn "PSWSetup components could not run: $_" }
} else { LogInfo 'No setup\ folder in this package - PSWSetup components skipped' }

# 5i. Start menu: "PSWloader Dashboard" pinned for the current accounts (psw-startpins.ps1: export + append, Start policy once,
#     removed again at the next sign-in); the entries of older versions leave the pinned list
try {
    $spSrc = Join-Path $ToolsSrc 'psw-startpins.ps1'
    $dashLnk = "$env:ProgramData\Microsoft\Windows\Start Menu\Programs\PSWloader Dashboard.lnk"
    if (Test-Path $dashLnk) { LogOk 'PSWloader Dashboard installed (Start menu and desktop)' } else { LogWarn 'PSWloader Dashboard entry not found - see the PSWSetup log' }
    if ((Test-Path $spSrc) -and (Test-Path $dashLnk)) {
        $spDst = Join-Path $DataDir 'psw-startpins.ps1'; Copy-Item -Path $spSrc -Destination $spDst -Force
        Register-ScheduledTask -TaskName 'PSWloader Start pins' -Force -ErrorAction Stop `
            -Action (New-ScheduledTaskAction -Execute "$env:SystemRoot\System32\WindowsPowerShell\v1.0\powershell.exe" -Argument "-NoProfile -WindowStyle Hidden -ExecutionPolicy Bypass -File `"$spDst`"") `
            -Trigger (New-ScheduledTaskTrigger -AtLogOn) -Principal (New-ScheduledTaskPrincipal -GroupId 'S-1-5-32-545' -RunLevel Highest) `
            -Settings (New-ScheduledTaskSettingsSet -AllowStartIfOnBatteries -DontStopIfGoingOnBatteries -ExecutionTimeLimit (New-TimeSpan -Minutes 5)) | Out-Null
        # pin now in this sign-in (the updater runs as the signed-in account, elevated) and reload the Start menu; the task
        # finishes at the next sign-in (removes the policy again). v1.3.2: not as SYSTEM (update from the Dashboard) - the export
        # would be SYSTEM's Start layout and the policy would replace the users' pins; the logon task pins at the next sign-in
        if ([Security.Principal.WindowsIdentity]::GetCurrent().User.Value -eq 'S-1-5-18') { LogInfo 'Start pins: at the next sign-in (logon task)' }
        else { try { & "$env:SystemRoot\System32\WindowsPowerShell\v1.0\powershell.exe" -NoProfile -ExecutionPolicy Bypass -File $spDst
              Get-Process -Name StartMenuExperienceHost -ErrorAction SilentlyContinue | Stop-Process -Force -ErrorAction SilentlyContinue
              LogInfo "Start pins: $((Get-Content "$env:ProgramData\PSWloader\startpins.log" -ErrorAction SilentlyContinue | Select-Object -Last 1))" } catch { } }
        LogOk 'Start menu: PSWloader Dashboard pinned (at the latest after the restart)'
    }
} catch { LogWarn "Start menu pin: $_" }

Progress 88 'Updating the PSWloader firmware'
# 6. Optional: update UEFI payload on any mounted PSWloader ESP / USB \PSW\ directory
LogInfo "Step 5/5: Checking for mounted PSWloader firmware directory (\PSW\)..."
$FwSrc = Join-Path $PayloadDir 'firmware'
if (Test-Path $FwSrc) {
    $updatedFw = 0
    $drives = Get-PSDrive -PSProvider FileSystem -ErrorAction SilentlyContinue
    foreach ($d in $drives) {
        $pswDir = Join-Path $d.Root 'PSW'
        if (Test-Path (Join-Path $pswDir 'pswloader-upl.bin')) {
            try {
                foreach ($fn in @('pswloader-upl.bin', 'pswloader-kernel.bin')) {
                    $sf = Join-Path $FwSrc $fn
                    if (Test-Path $sf) {
                        Copy-Item -Path $sf -Destination (Join-Path $pswDir $fn) -Force
                    }
                }
                $updatedFw++
                LogOk "Updated PSWloader firmware files in $pswDir"
            } catch {
                LogWarn "Could not update firmware in $pswDir : $_"
            }
        }
        $vDir = Join-Path $pswDir 'lib\firmware\amdgpu'
        if (Test-Path (Join-Path $vDir 'viola_rlc.bin')) {
            try {
                $vFiles = @('viola_ce.bin','viola_me.bin','viola_mec.bin','viola_mec2.bin','viola_pfp.bin','viola_rlc.bin','viola_sdma.bin','viola_sdma1.bin')
                if (@($vFiles | Where-Object { Test-Path (Join-Path $vDir $_) }).Count -eq 8) {
                    $drvDir = Join-Path $env:SystemRoot 'System32\drivers'
                    $vSynced = 0
                    foreach ($vf in $vFiles) {
                        $src = Join-Path $vDir $vf; $dst = Join-Path $drvDir $vf
                        if (-not (Test-Path $dst) -or (Get-FileHash $src -Algorithm SHA256).Hash -ne (Get-FileHash $dst -Algorithm SHA256).Hash) {
                            Copy-Item -Path $src -Destination "$dst.new" -Force
                            Move-Item -Path "$dst.new" -Destination $dst -Force
                            $vSynced++
                        }
                    }
                    if ($vSynced -gt 0) { LogOk "PS5 Pro Viola GPU firmware: synced $vSynced/8 viola_*.bin into $drvDir" }
                }
            } catch {
                LogWarn "Could not sync Viola GPU firmware from $vDir : $_"
            }
        }
    }
    if ($updatedFw -eq 0) {
        LogInfo "No mounted \PSW\ firmware directory found (All-in-One PSWloader.elf does not require external files)."
    }
} else {
    LogInfo "No firmware directory in payload, skipping."
}

# 6b. v1.0.5: firmware for the next start on the EFI partition. The running firmware starts a newer
#     \PSWloader\firmware\pswloader-upl.bin by itself, so PSWloader.elf does not have to be replaced for firmware updates.
# v1.1: a firmware before r5.26.3 restarts into an updated image with the firmware volume records of its own image
#     and hangs when the layout differs (r5.26.2 is larger than r5.26.0/r5.26.1). Then the new firmware comes with the new
#     PSWloader.elf only: nothing is placed, and a file left there for such a firmware is removed (it would hang twice before
#     being marked failed). The sign-in warning (PSWUpdateCheck) asks for the new ELF.
$uplSrc = Join-Path $FwSrc 'pswloader-upl.bin'
$runRev = 0
if ([string](Get-CimInstance Win32_BIOS -ErrorAction SilentlyContinue).SMBIOSBIOSVersion -match 'r(\d+)\.(\d+)\.(\d+)') {
    $runRev = [int64]$Matches[1] * 1000000 + [int64]$Matches[2] * 1000 + [int64]$Matches[3] }
$espSwitchOk = $runRev -ge 5026003
if (-not $espSwitchOk) { LogInfo "Running firmware $(if ($runRev) { 'r{0}.{1}.{2}' -f [int]($runRev / 1000000), [int]($runRev / 1000 % 1000), [int]($runRev % 1000) } else { 'without revision' }) cannot switch to a firmware on the EFI partition safely - the new firmware comes with the new PSWloader.elf" }
if (Test-Path $uplSrc) {
    $esps = @(Mount-PswEsps)
    try {
        if (-not $esps.Count) { LogWarn "No PSWloader EFI partition reachable - the firmware update needs the new PSWloader.elf" }
        foreach ($esp in $esps) {
            $where = "disk $($esp.Disk) partition $($esp.Part)"
            try {
                $espVerDir = "$($esp.Root)\PSWloader"
                New-Item -ItemType Directory -Path $espVerDir -Force | Out-Null
                if ($TargetVersion -and $TargetVersion -ne 'unknown') {
                    Set-Content -LiteralPath "$espVerDir\version.txt" -Value $TargetVersion -Encoding ASCII -NoNewline
                }
                $fwDir = "$($esp.Root)\PSWloader\firmware"
                if (-not $espSwitchOk) {
                    if (Test-Path "$fwDir\pswloader-upl.bin") {
                        Remove-Item -Path "$fwDir\pswloader-upl.bin", "$fwDir\update.txt" -Force -ErrorAction SilentlyContinue
                        LogOk "Removed the firmware file from the EFI partition ($where; the running firmware cannot start it safely)" }
                    continue
                }
                New-Item -ItemType Directory -Path $fwDir -Force | Out-Null
                Copy-Item -Path $uplSrc -Destination "$fwDir\pswloader-upl.bin.new" -Force   # copy first, then swap: never a half file
                if ((Get-FileHash "$fwDir\pswloader-upl.bin.new").Hash -ne (Get-FileHash $uplSrc).Hash) { throw 'copy check failed' }
                Move-Item -Path "$fwDir\pswloader-upl.bin.new" -Destination "$fwDir\pswloader-upl.bin" -Force
                LogOk "Firmware for the next start placed on the EFI partition ($where, \PSWloader\firmware\pswloader-upl.bin)"
            } catch {
                LogWarn "Could not place the firmware on the EFI partition ($where): $_"
            }
        }
    } finally {
        foreach ($esp in $esps) { Dismount-PswEsp $esp }
    }
}

Progress 95 'Setting up the update check'
# 7. Install / refresh silent boot-time auto-update checker (preserves the existing config)
try {
    $chkSrc = Join-Path (Join-Path $Root 'engine') 'PSWUpdateCheck.ps1'
    if (-not (Test-Path -LiteralPath $chkSrc)) {
        $chkSrc = Join-Path (Join-Path $PayloadDir 'updater') 'PSWUpdateCheck.ps1'
    }
    if (Test-Path -LiteralPath $chkSrc) {
        $updDir = Join-Path $DataDir 'updater'
        New-Item -ItemType Directory -Path $updDir -Force | Out-Null
        $chkDst = Join-Path $updDir 'PSWUpdateCheck.ps1'
        Copy-Item -Path $chkSrc -Destination $chkDst -Force

        $cfgPath = Join-Path $DataDir 'updater.json'
        if (-not (Test-Path -LiteralPath $cfgPath)) {
            [ordered]@{
                autoCheck = $true
                repo      = 'mr-Native/PSWloader'
            } | ConvertTo-Json -Depth 3 | Set-Content -Path $cfgPath -Encoding UTF8
            LogOk "Created default auto-update config at $cfgPath"
        } else {
            LogInfo "Preserving existing auto-update config at $cfgPath"
        }

        $action  = New-ScheduledTaskAction -Execute "$env:SystemRoot\System32\WindowsPowerShell\v1.0\powershell.exe" `
            -Argument "-NoProfile -WindowStyle Hidden -ExecutionPolicy Bypass -File `"$chkDst`""
        $trigger = New-ScheduledTaskTrigger -AtLogOn
        $trigger.Delay = 'PT25S'
        $principal = New-ScheduledTaskPrincipal -GroupId 'S-1-5-32-545' -RunLevel Limited
        $settings  = New-ScheduledTaskSettingsSet -AllowStartIfOnBatteries -DontStopIfGoingOnBatteries -StartWhenAvailable -ExecutionTimeLimit (New-TimeSpan -Minutes 5)
        Register-ScheduledTask -TaskName 'PSWloader Update Check' -Action $action -Trigger $trigger -Principal $principal -Settings $settings -Force -ErrorAction Stop | Out-Null
        LogOk "Registered boot-time auto-update checker task (PSWloader Update Check)"
    }
} catch {
    LogWarn "Could not configure auto-update checker: $_"
}

# v1.2.1: reboot cover on the following boot(s). Copy the cover script to a persistent place and register an interactive-session
# logon task that shows the full-screen PSWloader "Processing updates" screen while C:\PSWSetup\Update\reboot-pending.txt
# exists (PSWUpdater's restart writes the marker; ps5-postboot removes the marker AND this task once the update is fully
# applied). So the unavoidable second restart for the GPU real-mode settings is covered and automatic, not a blank screen.
try {
    $coverSrc = Join-Path (Split-Path -Parent $PSCommandPath) 'PSWRebootScreen.ps1'
    $coverDst = 'C:\PSWSetup\Update\PSWRebootScreen.ps1'
    if (Test-Path $coverSrc) {
        New-Item -ItemType Directory -Force 'C:\PSWSetup\Update' | Out-Null
        Copy-Item $coverSrc $coverDst -Force
        # v1.3.3: copy shared localization helper + lang packs alongside reboot/update screens so SYSTEM & logon screens match user language
        $langSrcDir = if (Test-Path "$env:ProgramFiles\PSWloader\PSWLang.ps1") { "$env:ProgramFiles\PSWloader" } elseif (Test-Path (Join-Path $ToolsSrc 'dashboard\PSWLang.ps1')) { Join-Path $ToolsSrc 'dashboard' } else { '' }
        if ($langSrcDir) {
            Copy-Item (Join-Path $langSrcDir 'PSWLang.ps1') 'C:\PSWSetup\Update\PSWLang.ps1' -Force -ErrorAction SilentlyContinue
            if (Test-Path (Join-Path $langSrcDir 'lang')) {
                New-Item -ItemType Directory -Force 'C:\PSWSetup\Update\lang' | Out-Null
                Copy-Item (Join-Path $langSrcDir 'lang\*.json') 'C:\PSWSetup\Update\lang\' -Force -ErrorAction SilentlyContinue
            }
        }
        # Mirror any user-selected language from HKU into ProgramData\PSWloader\language.txt + HKLM so Reboot/Update screens always match
        if (-not (Test-Path "$DataDir\language.txt")) {
            foreach ($uKey in (Get-ChildItem 'Registry::HKEY_USERS' -ErrorAction SilentlyContinue)) {
                if ($uKey.PSChildName -match '^S-1-5-21-' -and $uKey.PSChildName -notlike '*_Classes') {
                    $uLang = [string](Get-ItemProperty -Path "Registry::$($uKey.Name)\Software\PSWloader" -Name Language -ErrorAction SilentlyContinue).Language
                    if ($uLang -and $uLang -ne 'auto') {
                        [IO.File]::WriteAllText("$DataDir\language.txt", $uLang, [Text.UTF8Encoding]::new($false))
                        if (-not (Test-Path 'HKLM:\SOFTWARE\PSWloader')) { New-Item -Path 'HKLM:\SOFTWARE\PSWloader' -Force | Out-Null }
                        Set-ItemProperty -Path 'HKLM:\SOFTWARE\PSWloader' -Name Language -Value $uLang -Type String -ErrorAction SilentlyContinue
                        break
                    }
                }
            }
        }
        $ca = New-ScheduledTaskAction -Execute "$env:SystemRoot\System32\conhost.exe" `
            -Argument "--headless $env:SystemRoot\System32\WindowsPowerShell\v1.0\powershell.exe -NoProfile -NonInteractive -ExecutionPolicy Bypass -WindowStyle Hidden -File `"$coverDst`""
        $cs = New-ScheduledTaskSettingsSet -ExecutionTimeLimit ([TimeSpan]::Zero) -MultipleInstances IgnoreNew -AllowStartIfOnBatteries -DontStopIfGoingOnBatteries
        Register-ScheduledTask -TaskName 'PSWloader Reboot Cover' -Action $ca -Trigger (New-ScheduledTaskTrigger -AtLogOn) `
            -Principal (New-ScheduledTaskPrincipal -GroupId 'S-1-5-32-545' -RunLevel Limited) -Settings $cs -Force -ErrorAction Stop | Out-Null
        LogOk 'Reboot cover task registered (shows the PSWloader screen on the update restart[s])'
    } else { LogWarn "Reboot cover script not found at $coverSrc" }
} catch { LogWarn "Could not set up the reboot cover: $_" }

# v1.3.3: PS5 unified RAM + Shared VRAM optimization (reclaims ~1.0-1.5 GB of background Windows bloat for Desktop + Games)
try {
    foreach ($rp in @(
        @('HKLM:\SOFTWARE\Policies\Microsoft\Dsh', 'AllowNewsAndInterests', 0),
        @('HKLM:\SOFTWARE\Policies\Microsoft\Windows\Windows Feeds', 'EnableFeeds', 0),
        @('HKLM:\SOFTWARE\Policies\Microsoft\Edge', 'StartupBoostEnabled', 0),
        @('HKLM:\SOFTWARE\Policies\Microsoft\Edge', 'BackgroundModeEnabled', 0),
        @('HKLM:\SOFTWARE\Policies\Microsoft\Edge', 'HardwareAccelerationModeEnabled', 0),
        @('HKLM:\SOFTWARE\Policies\Microsoft\Windows\System', 'EnableActivityFeed', 0),
        @('HKLM:\SOFTWARE\Policies\Microsoft\Windows\System', 'PublishUserActivities', 0),
        @('HKLM:\SOFTWARE\Policies\Microsoft\Windows\WindowsCopilot', 'TurnOffWindowsCopilot', 1),
        @('HKLM:\SOFTWARE\Policies\Microsoft\Windows\Windows Search', 'AllowCortana', 0),
        @('HKLM:\SOFTWARE\Policies\Microsoft\Windows\Windows Search', 'DisableWebSearch', 1),
        @('HKLM:\SOFTWARE\Policies\Microsoft\Windows\Windows Search', 'ConnectedSearchUseWeb', 0),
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
    Set-Service -Name 'SysMain' -StartupType Disabled -ErrorAction SilentlyContinue
    & sc.exe stop SysMain 2>$null | Out-Null
    Disable-MMAgent -MemoryCompression -ApplicationLaunchPrefetching -ApplicationPreLaunch -PageCombining -ErrorAction SilentlyContinue
    # v1.3.4-beta-r2 (GitHub #91): unblock Phone Link if v1.3.3/v1.3.31 previously set EnableMmx=0 or disabled PhoneSvc/CDPSvc
    Remove-ItemProperty -Path 'HKLM:\SOFTWARE\Policies\Microsoft\Windows\System' -Name 'EnableMmx' -ErrorAction SilentlyContinue
    foreach ($plSvc in @('PhoneSvc','CDPSvc')) {
        $sv = Get-Service -Name $plSvc -ErrorAction SilentlyContinue
        if ($sv -and $sv.StartType -eq 'Disabled') { Set-Service -Name $plSvc -StartupType Manual -ErrorAction SilentlyContinue }
    }
    if (Test-Path 'HKLM:\SYSTEM\CurrentControlSet\Services\CDPUserSvc') {
        $cs = (Get-ItemProperty -Path 'HKLM:\SYSTEM\CurrentControlSet\Services\CDPUserSvc' -Name Start -ErrorAction SilentlyContinue).Start
        if ($cs -eq 4) { Set-ItemProperty -Path 'HKLM:\SYSTEM\CurrentControlSet\Services\CDPUserSvc' -Name Start -Value 3 -Type DWord -ErrorAction SilentlyContinue }
    }
    foreach ($svcName in @('WSearch','DiagTrack','dmwappushservice','MapsBroker','RetailDemo','lfsvc','DPS','WdiServiceHost','WdiSystemHost','PcaSvc','TrkWks','Fax','WerSvc','DoSvc','WSAIFabricSvc','InventorySvc','whesvc','WpcMonSvc','MessagingService','WalletService','SCardSvr','SEMgrSvc','SharedAccess','icssvc','TabletInputService')) {
        $sv = Get-Service -Name $svcName -ErrorAction SilentlyContinue
        if ($sv) {
            if ($sv.Status -eq 'Running') { & sc.exe stop $svcName 2>$null | Out-Null }
            Set-Service -Name $svcName -StartupType Disabled -ErrorAction SilentlyContinue
        }
    }
    Set-Service -Name 'Spooler' -StartupType Manual -ErrorAction SilentlyContinue
    & sc.exe stop Spooler 2>$null | Out-Null
    foreach ($rp2 in @(
        @('HKLM:\SOFTWARE\Policies\Microsoft\Windows\CloudContent', 'DisableWindowsConsumerFeatures', 1),
        @('HKLM:\SOFTWARE\Policies\Microsoft\Windows\CloudContent', 'DisableSoftLanding', 1),
        @('HKLM:\SOFTWARE\Policies\Microsoft\Windows\GameDVR', 'AllowGameDVR', 0)
    )) {
        if (-not (Test-Path $rp2[0])) { New-Item -Path $rp2[0] -Force | Out-Null }
        Set-ItemProperty -Path $rp2[0] -Name $rp2[1] -Value $rp2[2] -Type DWord -ErrorAction SilentlyContinue
    }
    $bloatApps = @('MicrosoftWindows.Client.WebExperience','Microsoft.BingSearch','Microsoft.BingNews','Microsoft.BingWeather','Microsoft.StartExperiencesApp','Microsoft.Copilot','Microsoft.549981C3F5F10')
    try {
        foreach ($pkg in @(Get-AppxPackage -AllUsers -ErrorAction SilentlyContinue | Where-Object { $bloatApps -contains $_.Name })) {
            Remove-AppxPackage -Package $pkg.PackageFullName -AllUsers -ErrorAction SilentlyContinue
        }
        $prov = @(Get-AppxProvisionedPackage -Online -ErrorAction SilentlyContinue | Where-Object { $bloatApps -contains $_.DisplayName })
        foreach ($pp in $prov) {
            Remove-AppxProvisionedPackage -Online -PackageName $pp.PackageName -ErrorAction SilentlyContinue | Out-Null
        }
    } catch { }
    foreach ($uKey in (Get-ChildItem 'Registry::HKEY_USERS' -ErrorAction SilentlyContinue)) {
        if ($uKey.PSChildName -match '^S-1-5-21-' -and $uKey.PSChildName -notlike '*_Classes') {
            $uRoot = "Registry::$($uKey.Name)"
            Remove-ItemProperty -Path "$uRoot\Software\Microsoft\Windows\CurrentVersion\Run" -Name 'OneDrive' -ErrorAction SilentlyContinue
            if (Test-Path "$uRoot\Software\Microsoft\Windows\CurrentVersion\Themes\Personalize") { Set-ItemProperty -Path "$uRoot\Software\Microsoft\Windows\CurrentVersion\Themes\Personalize" -Name EnableTransparency -Value 0 -Type DWord -ErrorAction SilentlyContinue }
            if (Test-Path "$uRoot\Software\Microsoft\Windows\CurrentVersion\Explorer\Advanced") {
                Set-ItemProperty -Path "$uRoot\Software\Microsoft\Windows\CurrentVersion\Explorer\Advanced" -Name TaskbarDa -Value 0 -Type DWord -ErrorAction SilentlyContinue
                Set-ItemProperty -Path "$uRoot\Software\Microsoft\Windows\CurrentVersion\Explorer\Advanced" -Name ShowCopilotButton -Value 0 -Type DWord -ErrorAction SilentlyContinue
                Set-ItemProperty -Path "$uRoot\Software\Microsoft\Windows\CurrentVersion\Explorer\Advanced" -Name Start_IrisRecommendations -Value 0 -Type DWord -ErrorAction SilentlyContinue
                Set-ItemProperty -Path "$uRoot\Software\Microsoft\Windows\CurrentVersion\Explorer\Advanced" -Name TaskbarAnimations -Value 0 -Type DWord -ErrorAction SilentlyContinue
                Set-ItemProperty -Path "$uRoot\Software\Microsoft\Windows\CurrentVersion\Explorer\Advanced" -Name ListviewAlphaSelect -Value 0 -Type DWord -ErrorAction SilentlyContinue
                Set-ItemProperty -Path "$uRoot\Software\Microsoft\Windows\CurrentVersion\Explorer\Advanced" -Name ListviewShadow -Value 0 -Type DWord -ErrorAction SilentlyContinue
            }
            if (-not (Test-Path "$uRoot\Software\Microsoft\Windows\DWM")) { New-Item -Path "$uRoot\Software\Microsoft\Windows\DWM" -Force -ErrorAction SilentlyContinue | Out-Null }
            Set-ItemProperty -Path "$uRoot\Software\Microsoft\Windows\DWM" -Name EnableAeroPeek -Value 0 -Type DWord -ErrorAction SilentlyContinue
            Set-ItemProperty -Path "$uRoot\Software\Microsoft\Windows\DWM" -Name AlwaysHibernateThumbnails -Value 0 -Type DWord -ErrorAction SilentlyContinue
            if (Test-Path "$uRoot\Control Panel\Desktop\WindowMetrics") { Set-ItemProperty -Path "$uRoot\Control Panel\Desktop\WindowMetrics" -Name MinAnimate -Value '0' -Type String -ErrorAction SilentlyContinue }
            if (Test-Path "$uRoot\Software\Valve\Steam") {
                Set-ItemProperty -Path "$uRoot\Software\Valve\Steam" -Name GPUWebViews -Value 0 -Type DWord -ErrorAction SilentlyContinue
                Set-ItemProperty -Path "$uRoot\Software\Valve\Steam" -Name H264HWAccel -Value 0 -Type DWord -ErrorAction SilentlyContinue
            }
            foreach ($up in @(
                @("$uRoot\Software\Microsoft\GameBar", 'AllowAutoGameMode', 1),
                @("$uRoot\Software\Microsoft\GameBar", 'AutoGameModeEnabled', 1),
                @("$uRoot\Software\Microsoft\GameBar", 'UseNexusForGameBarEnabled', 0),
                @("$uRoot\System\GameConfigStore", 'GameDVR_Enabled', 0),
                @("$uRoot\System\GameConfigStore", 'GameDVR_FSEBehaviorMode', 2),
                @("$uRoot\System\GameConfigStore", 'GameDVR_HonorUserFSEBehaviorMode', 1),
                @("$uRoot\System\GameConfigStore", 'GameDVR_DXGIHonorFSEWindowsCompatible', 1),
                @("$uRoot\Software\Microsoft\Windows\CurrentVersion\BackgroundAccessApplications", 'GlobalUserDisabled', 1)
            )) {
                if (-not (Test-Path $up[0])) { New-Item -Path $up[0] -Force -ErrorAction SilentlyContinue | Out-Null }
                Set-ItemProperty -Path $up[0] -Name $up[1] -Value $up[2] -Type DWord -ErrorAction SilentlyContinue
            }
            if (Test-Path "$uRoot\Control Panel\Desktop") {
                Set-ItemProperty -Path "$uRoot\Control Panel\Desktop" -Name AutoEndTasks -Value '1' -Type String -ErrorAction SilentlyContinue
                Set-ItemProperty -Path "$uRoot\Control Panel\Desktop" -Name HungAppTimeout -Value '2000' -Type String -ErrorAction SilentlyContinue
                Set-ItemProperty -Path "$uRoot\Control Panel\Desktop" -Name WaitToKillAppTimeout -Value '3000' -Type String -ErrorAction SilentlyContinue
            }
        }
    }
    Set-ItemProperty -Path 'HKLM:\SYSTEM\CurrentControlSet\Control' -Name WaitToKillServiceTimeout -Value '2000' -Type String -ErrorAction SilentlyContinue
    [Environment]::SetEnvironmentVariable('WEBVIEW2_ADDITIONAL_BROWSER_ARGUMENTS', '--disable-gpu --disable-gpu-compositing', 'Machine')
    # v1.3.3: DXVK dynamic constant-buffer optimization + balanced idle CPU downclocking (CPMINCORES=10, EPP=33, PerfIncTh=30, PerfIncTm=2)
    try {
        [Environment]::SetEnvironmentVariable('DXVK_CONFIG', 'd3d11.cachedDynamicResources=a', 'Machine')
        foreach ($ac in '/setacvalueindex', '/setdcvalueindex') {
            & powercfg.exe $ac SCHEME_CURRENT SUB_PROCESSOR CPMINCORES 10 2>$null | Out-Null
            & powercfg.exe $ac SCHEME_CURRENT SUB_PROCESSOR 36687f9e-e3a5-4dbf-b1dc-15eb381c6863 33 2>$null | Out-Null
            & powercfg.exe $ac SCHEME_CURRENT SUB_PROCESSOR 06cadf0e-64ed-448a-8927-ce7bf90eb35d 30 2>$null | Out-Null
            & powercfg.exe $ac SCHEME_CURRENT SUB_PROCESSOR 4009efa7-e72d-4cba-9edf-91084ea8cbc3 2 2>$null | Out-Null
        }
        & powercfg.exe /setactive SCHEME_CURRENT 2>$null | Out-Null
    } catch { }
    # v1.3.3: NVMe zero-wakeup latency (SUB_DISK DISKIDLE + APST off)
    try {
        foreach ($g in @('d639518a-e56d-4345-8af2-b9f32fb26109', 'fc95af4d-40e7-4b6d-835a-56d131dbc80e', 'fc7372b6-ab2d-43ee-8797-15e9841f2cca')) {
            & powercfg.exe -attributes SUB_DISK $g -ATTRIB_HIDE 2>$null | Out-Null
            & powercfg.exe /setacvalueindex SCHEME_CURRENT SUB_DISK $g 0 2>$null | Out-Null
            & powercfg.exe /setdcvalueindex SCHEME_CURRENT SUB_DISK $g 0 2>$null | Out-Null
        }
        & powercfg.exe /setacvalueindex SCHEME_CURRENT SUB_DISK DISKIDLE 0 2>$null | Out-Null
        & powercfg.exe /setdcvalueindex SCHEME_CURRENT SUB_DISK DISKIDLE 0 2>$null | Out-Null
        & powercfg.exe /setactive SCHEME_CURRENT 2>$null | Out-Null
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
    Set-MpPreference -ScanAvgCPULoadFactor 20 -ErrorAction SilentlyContinue
    # v1.3.4-beta-r10: keep full UAC prompts ON without Secure Desktop SwitchDesktop(Winlogon) dimming,
    # which otherwise freezes DWM/bc250kmd when Windows Security (Defender) elevates to add an exclusion.
    try { Set-ItemProperty -Path 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Policies\System' -Name 'PromptOnSecureDesktop' -Value 0 -Type DWord -Force -ErrorAction SilentlyContinue } catch { }
    try {
        $scExcl = New-Object System.Collections.Generic.List[string]
        foreach ($basePath in @('C:\ProgramData\PSWloader', 'C:\Program Files (x86)\Steam\steamapps\shadercache')) { $scExcl.Add($basePath) }
        Get-ChildItem "$env:SystemDrive\Users" -Directory -ErrorAction SilentlyContinue | Where-Object { $_.Name -notin @('Public','Default','Default User','All Users') } | ForEach-Object {
            $la = Join-Path $_.FullName 'AppData\Local'
            foreach ($sub in @('D3DSCache', 'AMD', 'Mesa', 'Steam\htmlcache')) { $scExcl.Add((Join-Path $la $sub)) }
        }
        Add-MpPreference -ExclusionPath $scExcl.ToArray() -ErrorAction SilentlyContinue
    } catch { }
    foreach ($tn in @(
        '\Microsoft\Windows\Application Experience\Microsoft Compatibility Appraiser',
        '\Microsoft\Windows\Customer Experience Improvement Program\Consolidator',
        '\Microsoft\Windows\Customer Experience Improvement Program\UsbCeip',
        '\Microsoft\Windows\Maps\MapsToastTask',
        '\Microsoft\Windows\Maps\MapsUpdateTask',
        '\Microsoft\Windows\Feedback\Siuf\DmClient',
        '\Microsoft\Windows\DiskDiagnostic\Microsoft-Windows-DiskDiagnosticDataCollector',
        '\Microsoft\Windows\Diagnosis\Scheduled',
        '\Microsoft\Windows\Maintenance\WinSAT',
        '\Microsoft\Windows\Windows Error Reporting\QueueReporting',
        '\Microsoft\Windows\Application Experience\StartupAppTask'
    )) {
        $tp = Split-Path -Parent $tn; $tname = Split-Path -Leaf $tn
        Disable-ScheduledTask -TaskPath "$tp\" -TaskName $tname -ErrorAction SilentlyContinue | Out-Null
    }
    # v1.3.4-beta-r10: Deep Windows 11 RAM slimming (target 2.0-2.5 GB idle, zero idle growth; keeps Store/Xbox/Audio/BT/Wi-Fi/Defender/WinRM intact)
    try {
        $ramPols = @(
            @('HKLM:\SOFTWARE\Policies\Microsoft\Windows\Windows Search', 'AllowCloudSearch', 0),
            @('HKLM:\SOFTWARE\Policies\Microsoft\Windows\Windows Search', 'DisableWebSearch', 1),
            @('HKLM:\SOFTWARE\Policies\Microsoft\Windows\Windows Search', 'ConnectedSearchUseWeb', 0),
            @('HKLM:\SOFTWARE\Policies\Microsoft\Windows\Windows Search', 'AllowCortana', 0),
            @('HKLM:\SOFTWARE\Policies\Microsoft\Windows\Windows Search', 'AllowSearchToUseLocation', 0),
            @('HKLM:\SOFTWARE\Policies\Microsoft\Windows\Windows Search', 'EnableDynamicContentInWSB', 0),
            @('HKLM:\SOFTWARE\Policies\Microsoft\Windows\Explorer', 'DisableSearchBoxSuggestions', 1),
            @('HKLM:\SOFTWARE\Policies\Microsoft\Windows\AppPrivacy', 'LetAppsRunInBackground', 2),
            @('HKLM:\SOFTWARE\Policies\Microsoft\Dsh', 'AllowNewsAndInterests', 0),
            @('HKLM:\SOFTWARE\Policies\Microsoft\Windows\WindowsCopilot', 'TurnOffWindowsCopilot', 1),
            @('HKLM:\SOFTWARE\Policies\Microsoft\Windows\System', 'EnableActivityFeed', 0),
            @('HKLM:\SOFTWARE\Policies\Microsoft\Windows\System', 'PublishUserActivities', 0),
            @('HKLM:\SOFTWARE\Policies\Microsoft\Windows\System', 'UploadUserActivities', 0),
            @('HKLM:\SOFTWARE\Policies\Microsoft\Windows\CloudContent', 'DisableWindowsConsumerFeatures', 1),
            @('HKLM:\SOFTWARE\Policies\Microsoft\Windows\CloudContent', 'DisableSoftLanding', 1),
            @('HKLM:\SOFTWARE\Policies\Microsoft\Windows\CloudContent', 'DisableCloudOptimizedContent', 1),
            @('HKLM:\SYSTEM\CurrentControlSet\Control', 'SvcHostSplitThresholdInKB', 67108864),
            @('HKLM:\SYSTEM\CurrentControlSet\Control\Session Manager\Memory Management', 'LargeSystemCache', 0),
            @('HKLM:\SYSTEM\CurrentControlSet\Control\Session Manager\Memory Management\PrefetchParameters', 'EnablePrefetcher', 0),
            @('HKLM:\SYSTEM\CurrentControlSet\Control\Session Manager\Memory Management\PrefetchParameters', 'EnableSuperfetch', 0)
        )
        foreach ($rp in $ramPols) {
            if (-not (Test-Path $rp[0])) { New-Item -Path $rp[0] -Force -ErrorAction SilentlyContinue | Out-Null }
            Set-ItemProperty -Path $rp[0] -Name $rp[1] -Value $rp[2] -Type DWord -Force -ErrorAction SilentlyContinue
        }
        try { Disable-MMAgent -MemoryCompression -ApplicationLaunchPrefetching -ApplicationPreLaunch -PageCombining -ErrorAction SilentlyContinue } catch { }
        foreach ($uKey in (Get-ChildItem Registry::HKEY_USERS -ErrorAction SilentlyContinue)) {
            $rn = $uKey.PSChildName
            if ($rn -eq '.DEFAULT' -or $rn -match '^S-1-5-21-[0-9-]+$') {
                $runK = "Registry::HKEY_USERS\$rn\Software\Microsoft\Windows\CurrentVersion\Run"
                if (Test-Path $runK) {
                    Remove-ItemProperty -Path $runK -Name 'OneDrive' -Force -ErrorAction SilentlyContinue
                    Remove-ItemProperty -Path $runK -Name 'OneDriveSetup' -Force -ErrorAction SilentlyContinue
                }
                $srchK = "Registry::HKEY_USERS\$rn\Software\Microsoft\Windows\CurrentVersion\Search"
                if (-not (Test-Path $srchK)) { New-Item -Path $srchK -Force -ErrorAction SilentlyContinue | Out-Null }
                Set-ItemProperty -Path $srchK -Name 'BingSearchEnabled' -Value 0 -Type DWord -Force -ErrorAction SilentlyContinue
                $srchSetK = "Registry::HKEY_USERS\$rn\Software\Microsoft\Windows\CurrentVersion\SearchSettings"
                if (-not (Test-Path $srchSetK)) { New-Item -Path $srchSetK -Force -ErrorAction SilentlyContinue | Out-Null }
                Set-ItemProperty -Path $srchSetK -Name 'IsDynamicSearchBoxEnabled' -Value 0 -Type DWord -Force -ErrorAction SilentlyContinue
                Set-ItemProperty -Path $srchSetK -Name 'IsDeviceSearchHistoryEnabled' -Value 0 -Type DWord -Force -ErrorAction SilentlyContinue
            }
        }
        $bloatSvcs = @('SysMain','DiagTrack','dmwappushservice','WSearch','MapsBroker','WerSvc','DusmSvc','CDPSvc','RetailDemo','Fax','RemoteRegistry','lfsvc','wisvc','PcaSvc','SensorDataService','SensorService','SensrSvc','WalletService','TroubleshootingSvc','DoSvc','SSDPSRV','lmhosts','dcsvc','wmiApSrv','DisplayEnhancementService','CDPUserSvc','cbdhsvc','webthreatdefusersvc','PimIndexMaintenanceSvc','UnistoreSvc','UserDataSvc','OneSyncSvc','BcastDVRUserService','MessagingService','PrintWorkflowUserSvc')
        foreach ($bs in $bloatSvcs) {
            $sk = "HKLM:\SYSTEM\CurrentControlSet\Services\$bs"
            if (Test-Path $sk) { Set-ItemProperty -Path $sk -Name Start -Value 4 -Type DWord -Force -ErrorAction SilentlyContinue }
            Get-ChildItem 'HKLM:\SYSTEM\CurrentControlSet\Services' -ErrorAction SilentlyContinue | Where-Object { $_.PSChildName -like "${bs}_*" } | ForEach-Object {
                Set-ItemProperty -Path $_.PSPath -Name Start -Value 4 -Type DWord -Force -ErrorAction SilentlyContinue
            }
            try { & sc.exe stop $bs 2>$null | Out-Null } catch { }
        }
        $bloatAppx = @('Microsoft.BingNews','Microsoft.BingWeather','Microsoft.BingSearch','Microsoft.GetHelp','Microsoft.Getstarted','Microsoft.MicrosoftSolitaireCollection','Microsoft.People','Microsoft.WindowsFeedbackHub','Clipchamp.Clipchamp','Microsoft.Todos','Microsoft.PowerAutomateDesktop','Microsoft.549981C3F5F10','Microsoft.Copilot','MicrosoftWindows.Client.WebExperience')
        $prov = @(Get-AppxProvisionedPackage -Online -ErrorAction SilentlyContinue)
        foreach ($ba in $bloatAppx) {
            $prov | Where-Object { $_.DisplayName -eq $ba } | ForEach-Object { Remove-AppxProvisionedPackage -Online -PackageName $_.PackageName -ErrorAction SilentlyContinue | Out-Null }
            Get-AppxPackage -AllUsers -Name $ba -ErrorAction SilentlyContinue | ForEach-Object { Remove-AppxPackage -Package $_.PackageFullName -AllUsers -ErrorAction SilentlyContinue | Out-Null }
        }
    } catch { }
    LogOk 'PS5 unified RAM & Shared VRAM optimizations applied'
} catch { LogWarn "RAM optimization skipped: $_" }

# Record installed version
try {
    $prk = [Microsoft.Win32.Registry]::LocalMachine.CreateSubKey('SOFTWARE\PSWloader\PendingRestart', $true, [Microsoft.Win32.RegistryOptions]::Volatile)
    if ($prk) { $prk.SetValue('Reason', 'update'); $prk.SetValue('Version', [string]$TargetVersion); $prk.SetValue('At', (Get-Date).ToString('o')); $prk.Close() }
} catch { }
$meta = [ordered]@{
    version         = $TargetVersion
    previousVersion = $PrevVersion
    updatedAt       = (Get-Date -Format 'o')
    logFile         = $LogFile
    driversUpdated  = $script:DriversInstalled
    driversUpToDate = $script:DriversUpToDate
    restartTwice    = $script:RestartTwice
    warnings        = $script:Warnings
    errors          = $script:Errors
}
if ($MinFirmware) { $meta.minFirmware = $MinFirmware }
try {
    $meta | ConvertTo-Json -Depth 3 | Set-Content -Path $InstalledVersionPath -Encoding UTF8
    Remove-Item -LiteralPath (Join-Path $DataDir 'dashboard\checks.json') -Force -ErrorAction SilentlyContinue
} catch {
    LogWarn "Could not write $InstalledVersionPath : $_"
}

LogInfo "============================================================"
LogInfo "SUMMARY: target=$TargetVersion installed=$($script:DriversInstalled) uptodate=$($script:DriversUpToDate) failed=$($script:DriversFailed) warnings=$($script:Warnings) errors=$($script:Errors)"
LogInfo "============================================================"

if ($script:Errors -gt 0) {
    LogErr "Update FAILED with $($script:Errors) error(s). See $LogFile"
    Save-Result 'FAIL' $TargetVersion
    Progress 100 'Update failed'
    exit 2
} elseif ($script:Warnings -gt 0) {
    Write-Log 'WARN' "Update completed with $($script:Warnings) warning(s). See $LogFile"
    Save-Result 'WARN' $TargetVersion
    Progress 100 'Update installed - restart to apply the changes'
    exit 1
} else {
    LogOk "Update to $TargetVersion completed successfully!"
    Save-Result 'OK' $TargetVersion
    Progress 100 'Update installed - restart to apply the changes'
    exit 0
}
