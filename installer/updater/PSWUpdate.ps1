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
# v1.4.12: rich live telemetry sidecar (progress-detail.json) + safe cancel/rollback (cancel.flag)
$ProgressFile = Join-Path $UpdateLogDir 'progress.txt'
$DetailFile = Join-Path $UpdateLogDir 'progress-detail.json'
$CancelFile = Join-Path $UpdateLogDir 'cancel.flag'
$script:UpdateStartUtc = (Get-Date).ToUniversalTime().ToString('o')
$script:StepStartUtc = $script:UpdateStartUtc
$script:LastPct = 0
$script:LastStepText = ''
$script:SlowDisk = $false
$script:SlowReason = ''
$script:BackupDir = Join-Path $DataDir "update-backup\$Stamp"
$script:BackedUp = $false
$script:EspFwBackups = New-Object System.Collections.Generic.List[object]

function Stop-ProcessTree($Proc) {
    if (-not $Proc) { return }
    try {
        $tk = Start-Process -FilePath "$env:SystemRoot\System32\taskkill.exe" -ArgumentList @('/PID', "$($Proc.Id)", '/T', '/F') -NoNewWindow -PassThru -ErrorAction SilentlyContinue
        if ($tk -and -not $tk.WaitForExit(5000)) { try { $tk.Kill() } catch { } }
    } catch { }
    try { if (-not $Proc.HasExited) { $Proc.Kill() } } catch { }
}
function Test-CancelRequested {
    return (Test-Path -LiteralPath $CancelFile -ErrorAction SilentlyContinue)
}
function Write-ProgressDetail([int]$Pct, [string]$Step, [string]$Detail = '', [string]$Phase = 'installing', [bool]$Cancellable = $true) {
    try {
        New-Item -ItemType Directory -Force -Path $UpdateLogDir -ErrorAction SilentlyContinue | Out-Null
        if ($Pct -ge $script:LastPct -or $Phase -in 'rolling_back','cancelled','failed') { $script:LastPct = [Math]::Max(0, [Math]::Min(100, $Pct)) }
        if ($Step -and $Step -ne $script:LastStepText) {
            $script:LastStepText = $Step
            $script:StepStartUtc = (Get-Date).ToUniversalTime().ToString('o')
        }
        $obj = [ordered]@{
            percent = $script:LastPct
            step = $script:LastStepText
            detail = $Detail
            startedAt = $script:UpdateStartUtc
            stepStartedAt = $script:StepStartUtc
            slowDisk = [bool]$script:SlowDisk
            slowReason = [string]$script:SlowReason
            cancellable = $Cancellable
            phase = $Phase
            at = (Get-Date).ToUniversalTime().ToString('o')
        }
        $json = $obj | ConvertTo-Json -Depth 3 -Compress
        $tmp = "$DetailFile.tmp"
        [IO.File]::WriteAllText($tmp, $json, [Text.UTF8Encoding]::new($false))
        Move-Item -LiteralPath $tmp -Destination $DetailFile -Force -ErrorAction Stop
    } catch {
        try { if ($json) { [IO.File]::WriteAllText($DetailFile, $json, [Text.UTF8Encoding]::new($false)) } } catch { }
    }
}
function Progress([int]$Pct, [string]$Text, [string]$Detail = '') {
    try { New-Item -ItemType Directory -Force -Path $UpdateLogDir -ErrorAction SilentlyContinue | Out-Null
          if ($Pct -lt $script:LastPct -and $Pct -lt 100) { $Pct = $script:LastPct }
          if ($Text -ne $script:LastStepText) {
              Add-Content -LiteralPath $ProgressFile -Value "$Pct`t$Text" -Encoding UTF8 -ErrorAction SilentlyContinue
          }
          Write-ProgressDetail $Pct $Text $Detail 'installing' ($Pct -lt 98) } catch { }
}
function Test-StorageSpeed {
    $probe = Join-Path $UpdateLogDir ".diskprobe-$PID.tmp"
    try {
        $buf = New-Object byte[] (2 * 1024 * 1024)
        $sw = [Diagnostics.Stopwatch]::StartNew()
        $fs = [IO.File]::Open($probe, [IO.FileMode]::Create, [IO.FileAccess]::Write, [IO.FileShare]::None)
        $fs.Write($buf, 0, $buf.Length)
        $fs.Flush($true)
        $fs.Close()
        $sw.Stop()
        $ms = [Math]::Max(1, $sw.Elapsed.TotalMilliseconds)
        $mbs = [Math]::Round((2.0 / ($ms / 1000.0)), 1)
        if ($mbs -lt 55) {
            $script:SlowDisk = $true
            $script:SlowReason = "Slow storage detected (${mbs} MB/s write) - steps may take longer"
            LogInfo "Storage speed probe: ${mbs} MB/s write (slow disk mode enabled, adaptive timeouts active)"
        } else {
            LogInfo "Storage speed probe: ${mbs} MB/s write"
        }
    } catch {
    } finally {
        Remove-Item -LiteralPath $probe -Force -ErrorAction SilentlyContinue
    }
}
function Invoke-UpdateBackup {
    try {
        New-Item -ItemType Directory -Force -Path $script:BackupDir -ErrorAction Stop | Out-Null
        if (Test-Path -LiteralPath (Join-Path $DataDir 'version.json')) {
            Copy-Item -LiteralPath (Join-Path $DataDir 'version.json') -Destination (Join-Path $script:BackupDir 'version.json') -Force -ErrorAction SilentlyContinue
        }
        $svcBk = [ordered]@{}
        foreach ($sn in 'ps5pwr','ps5btx','ps5gbe','ps5wifi','ps5nvmsi','ps5m2flt','ps5cmos','bc250kmd') {
            $sk = "HKLM:\SYSTEM\CurrentControlSet\Services\$sn"
            if (Test-Path -LiteralPath $sk) {
                $sp = Get-ItemProperty -LiteralPath $sk -ErrorAction SilentlyContinue
                $svcBk[$sn] = [ordered]@{ imagePath = [string]$sp.ImagePath; start = $sp.Start }
            }
        }
        $svcBk | ConvertTo-Json -Depth 3 | Set-Content -LiteralPath (Join-Path $script:BackupDir 'services.json') -Encoding UTF8 -ErrorAction SilentlyContinue
        $pfDir = "$env:ProgramFiles\PSWloader"
        if (Test-Path -LiteralPath $pfDir) {
            $pfBk = Join-Path $script:BackupDir 'ProgramFiles'
            New-Item -ItemType Directory -Force -Path $pfBk -ErrorAction SilentlyContinue | Out-Null
            Get-ChildItem -LiteralPath $pfDir -File -ErrorAction SilentlyContinue | Where-Object { $_.Length -lt 15MB } | ForEach-Object {
                Copy-Item -LiteralPath $_.FullName -Destination (Join-Path $pfBk $_.Name) -Force -ErrorAction SilentlyContinue
            }
            $langDir = Join-Path $pfDir 'lang'
            if (Test-Path -LiteralPath $langDir) {
                $langBk = Join-Path $pfBk 'lang'
                New-Item -ItemType Directory -Force -Path $langBk -ErrorAction SilentlyContinue | Out-Null
                Get-ChildItem -LiteralPath $langDir -Filter '*.json' -File -ErrorAction SilentlyContinue | ForEach-Object {
                    Copy-Item -LiteralPath $_.FullName -Destination (Join-Path $langBk $_.Name) -Force -ErrorAction SilentlyContinue
                }
            }
        }
        $setupVer = 'C:\PSWSetup\payload\version.json'
        if (Test-Path -LiteralPath $setupVer) {
            Copy-Item -LiteralPath $setupVer -Destination (Join-Path $script:BackupDir 'setup-version.json') -Force -ErrorAction SilentlyContinue
        }
        $updChk = Join-Path $DataDir 'updater\PSWUpdateCheck.ps1'
        if (Test-Path -LiteralPath $updChk) {
            Copy-Item -LiteralPath $updChk -Destination (Join-Path $script:BackupDir 'PSWUpdateCheck.ps1') -Force -ErrorAction SilentlyContinue
        }
        $jFile = Join-Path $DataDir 'journal.json'
        $jCount = 0
        if (Test-Path -LiteralPath $jFile) {
            Copy-Item -LiteralPath $jFile -Destination (Join-Path $script:BackupDir 'journal.json') -Force -ErrorAction SilentlyContinue
            try { $jCount = @((Get-Content -LiteralPath $jFile -Raw | ConvertFrom-Json)).Count } catch { $jCount = 0 }
        }
        Set-Content -LiteralPath (Join-Path $script:BackupDir 'journal-count.txt') -Value "$jCount" -Encoding ASCII -ErrorAction SilentlyContinue
        # Keep only newest 3 backups
        $bkRoot = Join-Path $DataDir 'update-backup'
        Get-ChildItem -LiteralPath $bkRoot -Directory -ErrorAction SilentlyContinue | Sort-Object Name -Descending | Select-Object -Skip 3 | Remove-Item -Recurse -Force -ErrorAction SilentlyContinue
        $script:BackedUp = $true
        LogInfo "Rollback backup created: $($script:BackupDir)"
    } catch {
        LogWarn "Rollback backup incomplete: $_"
    }
}
function Invoke-UpdateRollback([string]$Reason = 'Cancelled by user') {
    Write-ProgressDetail $script:LastPct 'Cancelling update and rolling back...' $Reason 'rolling_back' $false
    LogWarn "=== ROLLBACK STARTED ($Reason) ==="
    try {
        # 1. Restore driver service ImagePath and Start entries (only if target file exists on disk)
        $svcJson = Join-Path $script:BackupDir 'services.json'
        if (Test-Path -LiteralPath $svcJson) {
            $svcBk = Get-Content -LiteralPath $svcJson -Raw | ConvertFrom-Json
            foreach ($p in $svcBk.PSObject.Properties) {
                $sk = "HKLM:\SYSTEM\CurrentControlSet\Services\$($p.Name)"
                if (Test-Path -LiteralPath $sk) {
                    if ($p.Value.imagePath) {
                        $imgRaw = [string]$p.Value.imagePath
                        $imgPath = $imgRaw -replace '^\\SystemRoot\\', "$env:SystemRoot\"
                        $imgPath = [Environment]::ExpandEnvironmentVariables($imgPath)
                        if (-not [IO.Path]::IsPathRooted($imgPath) -and $imgPath -notmatch '^[A-Za-z]:\\') {
                            $imgPath = Join-Path $env:SystemRoot $imgPath
                        }
                        if (Test-Path -LiteralPath $imgPath) {
                            Set-ItemProperty -LiteralPath $sk -Name ImagePath -Value $imgRaw -Type ExpandString -ErrorAction SilentlyContinue
                            LogInfo "Rollback: restored $($p.Name) ImagePath"
                        } else {
                            LogWarn "Rollback: skipped $($p.Name) ImagePath (missing file: $imgPath)"
                        }
                    }
                    if ($null -ne $p.Value.start) {
                        Set-ItemProperty -LiteralPath $sk -Name Start -Value ([int]$p.Value.start) -Type DWord -ErrorAction SilentlyContinue
                        LogInfo "Rollback: restored $($p.Name) Start=$($p.Value.start)"
                    }
                }
            }
        }
        # 2. Restore Program Files\PSWloader (and lang\*.json)
        $pfBk = Join-Path $script:BackupDir 'ProgramFiles'
        $pfDir = "$env:ProgramFiles\PSWloader"
        if (Test-Path -LiteralPath $pfBk) {
            New-Item -ItemType Directory -Force -Path $pfDir -ErrorAction SilentlyContinue | Out-Null
            Get-ChildItem -LiteralPath $pfBk -File -ErrorAction SilentlyContinue | ForEach-Object {
                Copy-Item -LiteralPath $_.FullName -Destination (Join-Path $pfDir $_.Name) -Force -ErrorAction SilentlyContinue
            }
            $langBk = Join-Path $pfBk 'lang'
            if (Test-Path -LiteralPath $langBk) {
                $langDir = Join-Path $pfDir 'lang'
                New-Item -ItemType Directory -Force -Path $langDir -ErrorAction SilentlyContinue | Out-Null
                Get-ChildItem -LiteralPath $langBk -Filter '*.json' -File -ErrorAction SilentlyContinue | ForEach-Object {
                    Copy-Item -LiteralPath $_.FullName -Destination (Join-Path $langDir $_.Name) -Force -ErrorAction SilentlyContinue
                }
            }
            LogInfo "Rollback: restored $pfDir files"
        }
        # 3. Restore version.json, setup-version.json, journal.json, and PSWUpdateCheck.ps1
        $vBk = Join-Path $script:BackupDir 'version.json'
        if (Test-Path -LiteralPath $vBk) {
            Copy-Item -LiteralPath $vBk -Destination (Join-Path $DataDir 'version.json') -Force -ErrorAction SilentlyContinue
            LogInfo "Rollback: restored version.json"
        }
        $svBk = Join-Path $script:BackupDir 'setup-version.json'
        if (Test-Path -LiteralPath $svBk) {
            New-Item -ItemType Directory -Force -Path 'C:\PSWSetup\payload' -ErrorAction SilentlyContinue | Out-Null
            Copy-Item -LiteralPath $svBk -Destination 'C:\PSWSetup\payload\version.json' -Force -ErrorAction SilentlyContinue
            LogInfo "Rollback: restored C:\PSWSetup\payload\version.json"
        }
        $jBk = Join-Path $script:BackupDir 'journal.json'
        if (Test-Path -LiteralPath $jBk) {
            Copy-Item -LiteralPath $jBk -Destination (Join-Path $DataDir 'journal.json') -Force -ErrorAction SilentlyContinue
            LogInfo "Rollback: restored journal.json"
        }
        $chkBk = Join-Path $script:BackupDir 'PSWUpdateCheck.ps1'
        if (Test-Path -LiteralPath $chkBk) {
            $chkDstDir = Join-Path $DataDir 'updater'
            New-Item -ItemType Directory -Force -Path $chkDstDir -ErrorAction SilentlyContinue | Out-Null
            Copy-Item -LiteralPath $chkBk -Destination (Join-Path $chkDstDir 'PSWUpdateCheck.ps1') -Force -ErrorAction SilentlyContinue
            LogInfo "Rollback: restored PSWUpdateCheck.ps1"
        }
        # 4. Restore any ESP / USB firmware files we replaced (re-mounting ESPs if needed)
        $rbMountedEsps = @()
        try {
            foreach ($ef in $script:EspFwBackups) {
                try {
                    $tgt = [string]$ef.Target
                    $parent = if ($tgt) { Split-Path -Parent $tgt } else { '' }
                    if (-not ($parent -and (Test-Path -LiteralPath $parent)) -and $null -ne $ef.Disk -and $ef.RelPath) {
                        if (-not $rbMountedEsps.Count -and (Get-Command Mount-PswEsps -ErrorAction SilentlyContinue)) {
                            $rbMountedEsps = @(Mount-PswEsps)
                        }
                        $matchEsp = $rbMountedEsps | Where-Object { $_.Disk -eq $ef.Disk -and $_.Part -eq $ef.Part } | Select-Object -First 1
                        if ($matchEsp) { $tgt = Join-Path $matchEsp.Root $ef.RelPath }
                    }
                    if (-not $tgt) { continue }
                    if ($ef.Backup -and (Test-Path -LiteralPath $ef.Backup)) {
                        $tParent = Split-Path -Parent $tgt
                        if ($tParent -and -not (Test-Path -LiteralPath $tParent)) {
                            [void][IO.Directory]::CreateDirectory($tParent)
                        }
                        $tmpTgt = "$tgt.new"
                        Copy-Item -LiteralPath $ef.Backup -Destination $tmpTgt -Force -ErrorAction Stop
                        Move-Item -LiteralPath $tmpTgt -Destination $tgt -Force -ErrorAction Stop
                        LogInfo "Rollback: restored firmware $tgt"
                    } elseif ($ef.CreatedNew -and (Test-Path -LiteralPath $tgt)) {
                        Remove-Item -LiteralPath $tgt -Force -ErrorAction SilentlyContinue
                        LogInfo "Rollback: removed newly written firmware $tgt"
                    }
                } catch {
                    LogWarn "Rollback: firmware restore warning for $($ef.Target): $_"
                }
            }
        } finally {
            foreach ($me in $rbMountedEsps) {
                if (Get-Command Dismount-PswEsp -ErrorAction SilentlyContinue) { Dismount-PswEsp $me }
            }
        }
        # 5. Clear pending restart / update flags
        foreach ($rk in @('HKLM:\SOFTWARE\PSWloader\PendingRestart')) {
            if (Test-Path -LiteralPath $rk) { Remove-Item -LiteralPath $rk -Recurse -Force -ErrorAction SilentlyContinue }
        }
        Remove-ItemProperty -LiteralPath 'HKLM:\SOFTWARE\PSWloader' -Name 'PendingGpuRuntimeSync' -ErrorAction SilentlyContinue
        Remove-Item -LiteralPath (Join-Path $UpdateLogDir 'reboot-pending.txt') -Force -ErrorAction SilentlyContinue
        Remove-Item -LiteralPath (Join-Path $UpdateLogDir 'setup-detail.json') -Force -ErrorAction SilentlyContinue
        Remove-Item -LiteralPath $CancelFile -Force -ErrorAction SilentlyContinue
        LogOk "Rollback completed - previous version preserved."
    } catch {
        LogWarn "Rollback warning: $_"
    }
    try { Add-Content -LiteralPath $ProgressFile -Value "100`tUpdate cancelled and rolled back" -Encoding UTF8 -ErrorAction SilentlyContinue } catch { }
    Write-ProgressDetail 100 'Update cancelled and rolled back' 'No restart is needed.' 'cancelled' $false
    Save-Result 'CANCELLED' $TargetVersion
    exit 4
}
Remove-Item -LiteralPath $CancelFile -Force -ErrorAction SilentlyContinue
Remove-Item -LiteralPath $DetailFile -Force -ErrorAction SilentlyContinue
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
function Set-Ps5PwrImageAtBoot([string]$StagedSys, [string]$NewVer = '', [string]$PublishedOem = '') {
    $want = (Get-FileHash -LiteralPath $StagedSys -Algorithm SHA256 -ErrorAction Stop).Hash
    $repo = "$env:SystemRoot\System32\DriverStore\FileRepository"
    $hit = $null
    for ($try = 0; $try -lt 3 -and -not $hit; $try++) {
        if ($try -gt 0) { Start-Sleep -Milliseconds 250 }
        $hit = Get-ChildItem "$repo\ps5pwr.inf_amd64_*\ps5pwr.sys" -ErrorAction SilentlyContinue |
            Where-Object {
                try { (Get-FileHash -LiteralPath $_.FullName -Algorithm SHA256 -ErrorAction Stop).Hash -eq $want } catch { $false }
            } | Select-Object -First 1
        if (-not $hit -and $NewVer) {
            $hit = Get-ChildItem "$repo\ps5pwr.inf_amd64_*\ps5pwr.inf" -ErrorAction SilentlyContinue |
                Sort-Object LastWriteTime -Descending |
                Where-Object {
                    try { Select-String -LiteralPath $_.FullName -Pattern "^\s*DriverVer\s*=\s*[^,]+,\s*$([regex]::Escape($NewVer))\b" -Quiet -ErrorAction Stop } catch { $false }
                } |
                ForEach-Object { Get-Item (Join-Path $_.DirectoryName 'ps5pwr.sys') -ErrorAction SilentlyContinue } |
                Select-Object -First 1
        }
        if (-not $hit -and $PublishedOem) {
            $pubPath = Join-Path "$env:SystemRoot\INF" $PublishedOem
            if (Test-Path -LiteralPath $pubPath) {
                $pubVer = ''
                try {
                    $m = Select-String -LiteralPath $pubPath -Pattern '^\s*DriverVer\s*=\s*[^,]+,\s*([0-9.]+)' -ErrorAction SilentlyContinue | Select-Object -First 1
                    if ($m) { $pubVer = $m.Matches.Groups[1].Value }
                } catch { }
                if ($pubVer) {
                    $hit = Get-ChildItem "$repo\ps5pwr.inf_amd64_*\ps5pwr.inf" -ErrorAction SilentlyContinue |
                        Sort-Object LastWriteTime -Descending |
                        Where-Object {
                            try { Select-String -LiteralPath $_.FullName -Pattern "^\s*DriverVer\s*=\s*[^,]+,\s*$([regex]::Escape($pubVer))\b" -Quiet -ErrorAction Stop } catch { $false }
                        } |
                        ForEach-Object { Get-Item (Join-Path $_.DirectoryName 'ps5pwr.sys') -ErrorAction SilentlyContinue } |
                        Select-Object -First 1
                }
            }
            if (-not $hit) {
                $cutoff = (Get-Date).AddSeconds(-120)
                $hit = Get-ChildItem "$repo\ps5pwr.inf_amd64_*" -Directory -ErrorAction SilentlyContinue |
                    Where-Object { $_.LastWriteTime -ge $cutoff } |
                    Sort-Object LastWriteTime -Descending |
                    ForEach-Object { Get-Item (Join-Path $_.FullName 'ps5pwr.sys') -ErrorAction SilentlyContinue } |
                    Select-Object -First 1
            }
        }
    }
    if (-not $hit) { return $null }
    $img = '\SystemRoot\System32\DriverStore\FileRepository\' + $hit.Directory.Name + '\ps5pwr.sys'
    $svcPath = 'HKLM:\SYSTEM\CurrentControlSet\Services\ps5pwr'
    if (-not (Test-Path -LiteralPath $svcPath)) { throw "Service key $svcPath not found" }
    Set-ItemProperty -LiteralPath $svcPath -Name ImagePath -Value $img -Type ExpandString -ErrorAction Stop
    Remove-Item -LiteralPath 'HKLM:\SYSTEM\CurrentControlSet\Services\ps5pwr\StartOverride' -Recurse -Force -ErrorAction SilentlyContinue
    return $img
}
function Set-Ps5BtxImageAtBoot([string]$StagedSys, [string]$NewVer = '', [string]$PublishedOem = '') {
    $want = (Get-FileHash -LiteralPath $StagedSys -Algorithm SHA256 -ErrorAction Stop).Hash
    $repo = "$env:SystemRoot\System32\DriverStore\FileRepository"
    $hit = $null
    for ($try = 0; $try -lt 3 -and -not $hit; $try++) {
        if ($try -gt 0) { Start-Sleep -Milliseconds 250 }
        $hit = Get-ChildItem "$repo\ps5btx.inf_amd64_*\ps5btx.sys" -ErrorAction SilentlyContinue |
            Where-Object {
                try { (Get-FileHash -LiteralPath $_.FullName -Algorithm SHA256 -ErrorAction Stop).Hash -eq $want } catch { $false }
            } | Select-Object -First 1
        if (-not $hit -and $NewVer) {
            $hit = Get-ChildItem "$repo\ps5btx.inf_amd64_*\ps5btx.inf" -ErrorAction SilentlyContinue |
                Sort-Object LastWriteTime -Descending |
                Where-Object {
                    try { Select-String -LiteralPath $_.FullName -Pattern "^\s*DriverVer\s*=\s*[^,]+,\s*$([regex]::Escape($NewVer))\b" -Quiet -ErrorAction Stop } catch { $false }
                } |
                ForEach-Object { Get-Item (Join-Path $_.DirectoryName 'ps5btx.sys') -ErrorAction SilentlyContinue } |
                Select-Object -First 1
        }
        if (-not $hit -and $PublishedOem) {
            $pubPath = Join-Path "$env:SystemRoot\INF" $PublishedOem
            if (Test-Path -LiteralPath $pubPath) {
                $pubVer = ''
                try {
                    $m = Select-String -LiteralPath $pubPath -Pattern '^\s*DriverVer\s*=\s*[^,]+,\s*([0-9.]+)' -ErrorAction SilentlyContinue | Select-Object -First 1
                    if ($m) { $pubVer = $m.Matches.Groups[1].Value }
                } catch { }
                if ($pubVer) {
                    $hit = Get-ChildItem "$repo\ps5btx.inf_amd64_*\ps5btx.inf" -ErrorAction SilentlyContinue |
                        Sort-Object LastWriteTime -Descending |
                        Where-Object {
                            try { Select-String -LiteralPath $_.FullName -Pattern "^\s*DriverVer\s*=\s*[^,]+,\s*$([regex]::Escape($pubVer))\b" -Quiet -ErrorAction Stop } catch { $false }
                        } |
                        ForEach-Object { Get-Item (Join-Path $_.DirectoryName 'ps5btx.sys') -ErrorAction SilentlyContinue } |
                        Select-Object -First 1
                }
            }
            if (-not $hit) {
                $cutoff = (Get-Date).AddSeconds(-120)
                $hit = Get-ChildItem "$repo\ps5btx.inf_amd64_*" -Directory -ErrorAction SilentlyContinue |
                    Where-Object { $_.LastWriteTime -ge $cutoff } |
                    Sort-Object LastWriteTime -Descending |
                    ForEach-Object { Get-Item (Join-Path $_.FullName 'ps5btx.sys') -ErrorAction SilentlyContinue } |
                    Select-Object -First 1
            }
        }
    }
    if (-not $hit) { return $null }
    $img = '\SystemRoot\System32\DriverStore\FileRepository\' + $hit.Directory.Name + '\ps5btx.sys'
    $svcPath = 'HKLM:\SYSTEM\CurrentControlSet\Services\ps5btx'
    if (-not (Test-Path -LiteralPath $svcPath)) { throw "Service key $svcPath not found" }
    Set-ItemProperty -LiteralPath $svcPath -Name ImagePath -Value $img -Type ExpandString -ErrorAction Stop
    Remove-Item -LiteralPath "$svcPath\StartOverride" -Recurse -Force -ErrorAction SilentlyContinue
    $drvDir = "$env:SystemRoot\System32\drivers"
    foreach ($fw in @(Get-ChildItem -LiteralPath $hit.Directory.FullName -Filter 'BT_RAM_CODE_*.bin' -File -ErrorAction SilentlyContinue)) {
        $dst = Join-Path $drvDir $fw.Name
        if (-not (Test-Path -LiteralPath $dst) -or (Get-FileHash -LiteralPath $dst -Algorithm SHA256).Hash -ne (Get-FileHash -LiteralPath $fw.FullName -Algorithm SHA256).Hash) {
            Copy-Item -LiteralPath $fw.FullName -Destination $dst -Force -ErrorAction SilentlyContinue
        }
    }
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
        $root = $null; $temp = $false; $isVolGuid = $false
        $volGuid = ($p.AccessPaths | Where-Object { $_ -like '\\?\Volume{*' } | Select-Object -First 1)
        if ($volGuid) {
            $vgRoot = $volGuid.TrimEnd('\')
            if (Test-Path -LiteralPath "$vgRoot\") { $root = $vgRoot; $isVolGuid = $true }
        }
        if (-not $root -and $p.DriveLetter -and $p.DriveLetter -ne [char]0 -and (Test-Path "$($p.DriveLetter):\")) { $root = "$($p.DriveLetter):" }
        if (-not $root) {
            foreach ($c in [char[]]'SRQPONMLKJIHGT') {
                if (Test-Path "${c}:\") { continue }
                try { Add-PartitionAccessPath -DiskNumber $p.DiskNumber -PartitionNumber $p.PartitionNumber -AccessPath "${c}:\" -ErrorAction Stop; Start-Sleep -Milliseconds 300 } catch { break }
                if (Test-Path "${c}:\") { $root = "${c}:"; $temp = $true }
                break
            }
        }
        if (-not $root) { continue }
        $mine = (Test-Path -LiteralPath "$root\PS5UEFI.CFG") -or (Test-Path -LiteralPath "$root\PSWloader") -or
                (($p.DiskNumber -eq $sysDisk) -and (Test-Path -LiteralPath "$root\EFI\Microsoft\Boot\bootmgfw.efi"))
        $e = @{ Root = $root; Temp = $temp; Disk = $p.DiskNumber; Part = $p.PartitionNumber; VolGuid = $isVolGuid }
        if ($mine) { $out += $e } else { Dismount-PswEsp $e }
    }
    if (-not $out.Count) {   # the old way as the fallback: mountvol /S (the boot ESP), when no partition could be accessed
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
$PayloadChanged = $false; $ElfReqRev = ''; $ElfReqVer = ''
$VersionJsonPath = Join-Path $PayloadDir 'version.json'
if (Test-Path $VersionJsonPath) {
    try {
        $vj = Get-Content -Path $VersionJsonPath -Raw -Encoding UTF8 | ConvertFrom-Json
        if ($vj.version) { $TargetVersion = [string]$vj.version }
        if ($vj.minFirmware) { $MinFirmware = [string]$vj.minFirmware }
        if ($vj.minInstalled) { $MinInstalled = [string]$vj.minInstalled }
        if ($vj.payloadChanged) { $PayloadChanged = [bool]$vj.payloadChanged }
        if ($vj.elfRequiredRev) { $ElfReqRev = [string]$vj.elfRequiredRev }
        if ($vj.elfRequiredVersion) { $ElfReqVer = [string]$vj.elfRequiredVersion }
    } catch {
        LogWarn "Could not parse payload\version.json: $_"
    }
}

# Read previously installed version if present
$PrevVersion = 'pre-1.0.3 (untracked)'
$PrevElfReqRev = ''; $PrevElfReqVer = ''
$InstalledVersionPath = Join-Path $DataDir 'version.json'
$SetupFallbackVersionPath = Join-Path $env:SystemDrive 'PSWSetup\payload\version.json'
$VersionReadFrom = ''
if (Test-Path $InstalledVersionPath) {
    $VersionReadFrom = $InstalledVersionPath
} elseif (Test-Path $SetupFallbackVersionPath) {
    $VersionReadFrom = $SetupFallbackVersionPath
}
if ($VersionReadFrom) {
    try {
        $iv = Get-Content -Path $VersionReadFrom -Raw -ErrorAction Stop | ConvertFrom-Json
        if ($iv.version) { $PrevVersion = [string]$iv.version }
        if ($iv.elfRequiredRev) { $PrevElfReqRev = [string]$iv.elfRequiredRev }
        if ($iv.elfRequiredVersion) { $PrevElfReqVer = [string]$iv.elfRequiredVersion }
        if ($VersionReadFrom -eq $SetupFallbackVersionPath) {
            LogInfo "Recovered version from incomplete Setup staging (C:\PSWSetup\payload\version.json): $PrevVersion"
        }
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
        if ($n.Count -eq 3 -and $n[0] -eq 1 -and $n[1] -eq 4 -and $n[2] -ge 11 -and $n[2] -le 19) { $n = @(1, 4, 1, ($n[2] - 10)) }   # historical hotfixes 1.4.1.x
        if ($n.Count -eq 3 -and $n[0] -eq 1 -and $n[1] -eq 4 -and $n[2] -ge 21 -and $n[2] -le 29) { $n = @(1, 4, 2, ($n[2] - 20)) }   # hotfixes 1.4.2.x (so v1.4.3 > v1.4.21)
        , @($n, $Matches[2]) }
    for ($i = 0; $i -lt [Math]::Max($p[0][0].Count, $p[1][0].Count); $i++) {
        $x = if ($i -lt $p[0][0].Count) { $p[0][0][$i] } else { 0 }; $y = if ($i -lt $p[1][0].Count) { $p[1][0][$i] } else { 0 }
        if ($x -ne $y) { return [Math]::Sign($x - $y) } }
    if ($p[0][1] -eq $p[1][1]) { return 0 }
    if ($A -eq 'v1.4-PRE1' -and $B -match '^v1\.4-PRE1-rev\d+$') { return 1 }
    if ($B -eq 'v1.4-PRE1' -and $A -match '^v1\.4-PRE1-rev\d+$') { return -1 }
    if (-not $p[0][1]) { return 1 }; if (-not $p[1][1]) { return -1 }
    # rev1: natural pre-release ordering (beta-r10 > beta-r9, beta-rev2 > beta-rev1)
    $ma = [regex]::Matches($p[0][1], '\d+|\D+'); $mb = [regex]::Matches($p[1][1], '\d+|\D+')
    for ($i = 0; $i -lt [Math]::Max($ma.Count, $mb.Count); $i++) {
      if ($i -ge $ma.Count) { return -1 }; if ($i -ge $mb.Count) { return 1 }
      $ta = $ma[$i].Value; $tb = $mb[$i].Value
      if ($ta -match '^\d+$' -and $tb -match '^\d+$') { $na = [int64]$ta; $nb = [int64]$tb; if ($na -ne $nb) { return [Math]::Sign($na - $nb) } }
      elseif ($ta -ne $tb) { return [Math]::Sign([string]::Compare($ta, $tb, [StringComparison]::OrdinalIgnoreCase)) }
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

Progress 3 'Checking the installation' 'Checking permissions and storage speed...'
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

Test-StorageSpeed
if (Test-CancelRequested) { Invoke-UpdateRollback 'Cancelled before backup' }
Progress 6 'Preparing rollback backup' 'Saving current drivers and version metadata...'
Invoke-UpdateBackup
if (Test-CancelRequested) { Invoke-UpdateRollback 'Cancelled after backup' }

Progress 9 'Installing the PSWloader certificate' 'Verifying signing certificates...'
# 2. Install / refresh signing certificates
$CertsDir = Join-Path $PayloadDir 'certs'
if (Test-Path $CertsDir) {
    LogInfo "Step 1/5: Updating PSWloader signing certificates..."
    $certFiles = Get-ChildItem -Path $CertsDir -File -ErrorAction SilentlyContinue |
        Where-Object { $_.Extension -in '.cer', '.crt' }
    foreach ($cf in $certFiles) {
        try {
            $cert = New-Object System.Security.Cryptography.X509Certificates.X509Certificate2($cf.FullName)
            if ((Get-Date) -lt $cert.NotBefore.AddHours(1)) {
                try {
                    Set-Date -Date $cert.NotBefore.AddHours(1) -ErrorAction Stop | Out-Null
                    LogOk "Advanced system clock past $($cf.Name) NotBefore ($($cert.NotBefore.ToString('s')))"
                } catch { }
            }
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
    # Sync DesktopRouter\DwmUseDxvk into bc250kmd\Parameters if explicitly set (absent = DXVK + MPO3 default)
    $dwmDxvk = (Get-ItemProperty 'HKLM:\SOFTWARE\amdgpu-wddm\DesktopRouter' -Name 'DwmUseDxvk' -ErrorAction SilentlyContinue).DwmUseDxvk
    if ($null -ne $dwmDxvk) {
        if (-not (Test-Path "$cs\Services\bc250kmd\Parameters")) { New-Item -Path "$cs\Services\bc250kmd\Parameters" -Force | Out-Null }
        New-ItemProperty -Path "$cs\Services\bc250kmd\Parameters" -Name 'DwmUseDxvk' -Value ([int]$dwmDxvk) -PropertyType DWord -Force | Out-Null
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
    # Larger Mesa/RADV shader disk cache (8 GB instead of 1 GB default) prevents eviction/recompile 1%-low stutters across games.
    [Environment]::SetEnvironmentVariable('MESA_SHADER_CACHE_MAX_SIZE', '8G', 'Machine')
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
# Clean up any leftover device-local signing private keys first
try {
    foreach ($lc in @(Get-ChildItem Cert:\LocalMachine\My -ErrorAction SilentlyContinue | Where-Object { $_.Subject -like 'CN=PS5 Windows Setup local driver signing*' })) {
        Remove-Item -LiteralPath "Cert:\LocalMachine\My\$($lc.Thumbprint)" -DeleteKey -ErrorAction SilentlyContinue
    }
} catch { }

# Detect stale DriverStore packages signed with the device-local fallback cert ("PS5 Windows Setup local driver signing")
# so they are ALWAYS replaced with CKS-signed packages even when driver .sys hashes match (#113)
$localSignedOems = @{}
try {
    $catRoot = Join-Path $env:SystemRoot 'System32\catroot\{F750E6C3-38EE-11D1-85E5-00C04FC295EE}'
    $pnpEnumTxt = ((& "$env:SystemRoot\System32\pnputil.exe" /enum-drivers 2>$null) -join "`n")
    if ($pnpEnumTxt) {
        foreach ($blk in ($pnpEnumTxt -split '\s*(?:Published Name|Ver(?:|ö|o)ffentlichter Name)\s*:')) {
            $oem = ''; $orig = ''; $signer = ''
            if ($blk -match '^\s*(oem\d+\.inf)\b') { $oem = $Matches[1].ToLower() }
            elseif ($blk -match '\b(oem\d+\.inf)\b') { $oem = $Matches[1].ToLower() }
            if ($blk -match '(?im)^\s*(?:Original Name|Originalname)\s*:\s*(\S+)') { $orig = $Matches[1].ToLower() }
            if ($blk -match '(?im)^\s*(?:Signer Name|Name des Signaturgebers)\s*:\s*(.+)$') { $signer = $Matches[1].Trim() }
            if (-not $oem -or -not $orig) { continue }
            $isLocalCat = ($signer -match 'local driver signing')
            if (-not $isLocalCat) {
                $catFile = Join-Path $catRoot ([IO.Path]::ChangeExtension($oem, '.cat'))
                if (Test-Path -LiteralPath $catFile) {
                    $sig = Get-AuthenticodeSignature -LiteralPath $catFile -ErrorAction SilentlyContinue
                    if ($sig -and $sig.SignerCertificate -and $sig.SignerCertificate.Subject -match 'local driver signing') { $isLocalCat = $true }
                }
            }
            if ($isLocalCat) {
                if (-not $localSignedOems.ContainsKey($orig)) { $localSignedOems[$orig] = New-Object System.Collections.Generic.List[string] }
                if (-not ($localSignedOems[$orig] -contains $oem)) { $localSignedOems[$orig].Add($oem) }
            }
        }
    }
} catch { }
if ($localSignedOems.Count -gt 0) {
    LogInfo ("Detected device-local fallback driver catalog(s) to replace with CKS-signed packages: " + (($localSignedOems.GetEnumerator() | ForEach-Object { "$($_.Key)=$($_.Value -join ',')" }) -join '; '))
}

# v1.4.13: scrub any non-allowlisted values from bc250kmd\Parameters BEFORE driver staging.
# KMD ParametersOnlyKnownPs5Values() only allows these 13 values; any other value (such as
# EnableGpuPresentBlit / EnableCddDwmInterop written by v1.4.12) causes Factory() to return
# 0xC0000182 (Code 37) on CatalogId upgrades.
try {
    $kmdAllowedParamsPre = @(
        'EnableHotplugModeSet', 'CuMode', 'Ps5EdidDescriptor', 'Ps5RejectedModes',
        'Ps5IgnoreBootEdid', 'Ps5DlgMode', 'Ps5AllowHdrEdid', 'DwmUseDxvk',
        'EnableHardwarePointer', 'EnableComputeQueue', 'EnableSharedResidency',
        'EnableDpAudio', 'EnableDpAudioForceStream'
    )
    $kmdParamPre = 'HKLM:\SYSTEM\CurrentControlSet\Services\bc250kmd\Parameters'
    if (Test-Path -LiteralPath $kmdParamPre) {
        $kmdPreItem = Get-Item -LiteralPath $kmdParamPre -ErrorAction SilentlyContinue
        if ($kmdPreItem) {
            $scrubPre = @()
            foreach ($vn in @($kmdPreItem.GetValueNames())) {
                if (-not $vn) { continue }
                if ($kmdAllowedParamsPre -notcontains $vn) {
                    Remove-ItemProperty -LiteralPath $kmdParamPre -Name $vn -Force -ErrorAction SilentlyContinue
                    $scrubPre += $vn
                }
            }
            if ($scrubPre.Count -gt 0) {
                LogOk ("GPU: scrubbed forbidden bc250kmd\Parameters value(s) before driver update: " + ($scrubPre -join ', '))
            }
        }
    }
} catch { LogWarn "Could not scrub bc250kmd\Parameters before driver update: $_" }

$DriversDir = Join-Path $PayloadDir 'drivers'
if (Test-Path $DriversDir) {
    LogInfo "Step 2/5: Updating PSWloader drivers..."
    $infs = Get-ChildItem -Path $DriversDir -Filter '*.inf' -Recurse -File -ErrorAction SilentlyContinue |
        Sort-Object FullName
    $di = 0
    foreach ($inf in $infs) {
        if (Test-CancelRequested) { Invoke-UpdateRollback "Cancelled before driver $($inf.Name)" }
        $dn = if ($DriverNames.ContainsKey($inf.Name.ToLower())) { $DriverNames[$inf.Name.ToLower()] } else { "driver $($inf.BaseName)" }
        Progress (18 + [int](38 * $di / [Math]::Max(1, $infs.Count))) "Installing the $dn" "Package: $($inf.Name) ($($di + 1)/$($infs.Count))"; $di++
        $rel = $inf.FullName.Substring($DriversDir.Length).TrimStart('\')
        $infLower = $inf.Name.ToLower()
        $hasLocalCat = $localSignedOems.ContainsKey($infLower) -and $localSignedOems[$infLower].Count -gt 0
        if ($hasLocalCat) { LogInfo "  Installing driver: $rel (replacing stale local-signed catalog $($localSignedOems[$infLower] -join ', '))" }
        else { LogInfo "  Installing driver: $rel" }
        $pwrDevs = @()
        $pwrUnbound = @()
        $btxDevs = @()
        $btxUnbound = @()
        if ($inf.Name -ieq 'ps5pwr.inf') {
            $all9107 = @(Get-PnpDevice -PresentOnly -ErrorAction SilentlyContinue |
                Where-Object { @($_.HardwareID) -like 'PCI\VEN_104D&DEV_9107*' })
            $pwrDevs = @($all9107 | Where-Object { $_.Service -eq 'ps5pwr' })
            $pwrUnbound = @($all9107 | Where-Object { $_.Service -ne 'ps5pwr' })
            # v1.2: a bound ps5pwr never gets 'pnputil /install' - not even with the same version number (two
            # builds can share one). The loaded file decides: same as the package -> nothing to do, else stage + image switch.
            # v1.2.2: unbound 104D:9107 (e.g. PS5 Slim upgrading from v1.2) is also staged + reinstall-at-boot, never installed live.
            $img = [string](Get-ItemProperty 'HKLM:\SYSTEM\CurrentControlSet\Services\ps5pwr' -Name ImagePath -ErrorAction SilentlyContinue).ImagePath
            $imgFile = if ($img) {
                $t = $img -replace '^\\\?\?\\', '' -replace '^\\SystemRoot', $env:SystemRoot
                if ($t -match '^System32\\') { Join-Path $env:SystemRoot $t } else { $t }
            } else { '' }
            $srcPwr = Join-Path $inf.DirectoryName 'ps5pwr.sys'
            $same = ($imgFile -and (Test-Path -LiteralPath $imgFile) -and (Test-Path -LiteralPath $srcPwr) -and ((Get-FileHash -LiteralPath $imgFile).Hash -eq (Get-FileHash -LiteralPath $srcPwr).Hash))
            if ($pwrDevs.Count -and -not $pwrUnbound.Count -and $same -and -not $hasLocalCat) { LogInfo "  ps5pwr: the loaded driver file is this package's - nothing to do"; $script:DriversUpToDate++; continue }
        }
        if ($inf.Name -ieq 'ps5btx.inf') {
            $all9108 = @(Get-PnpDevice -PresentOnly -ErrorAction SilentlyContinue |
                Where-Object { @($_.HardwareID) -like 'PCI\VEN_104D&DEV_9108*' })
            $btxDevs = @($all9108 | Where-Object { $_.Service -eq 'ps5btx' })
            $btxUnbound = @($all9108 | Where-Object { $_.Service -ne 'ps5btx' })
            $img = [string](Get-ItemProperty 'HKLM:\SYSTEM\CurrentControlSet\Services\ps5btx' -Name ImagePath -ErrorAction SilentlyContinue).ImagePath
            $imgFile = if ($img) {
                $t = $img -replace '^\\\?\?\\', '' -replace '^\\SystemRoot', $env:SystemRoot
                if ($t -match '^System32\\') { Join-Path $env:SystemRoot $t } else { $t }
            } else { '' }
            $srcBtx = Join-Path $inf.DirectoryName 'ps5btx.sys'
            $same = ($imgFile -and (Test-Path -LiteralPath $imgFile) -and (Test-Path -LiteralPath $srcBtx) -and ((Get-FileHash -LiteralPath $imgFile).Hash -eq (Get-FileHash -LiteralPath $srcBtx).Hash))
            if ($btxDevs.Count -and -not $btxUnbound.Count -and $same -and -not $hasLocalCat) { LogInfo "  ps5btx: the loaded driver file is this package's - nothing to do"; $script:DriversUpToDate++; continue }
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
            # Recover a GPU disabled by 3x power-button Display Rescue ('basic' mode / CM_PROB_DISABLED) even if files already match.
            $disabledGpu = @($allGpu | Where-Object { $_.Problem -eq 'CM_PROB_DISABLED' -or $_.ConfigManagerErrorCode -eq 22 -or $_.ConfigManagerErrorCode -eq 'CM_PROB_DISABLED' })
            if ($disabledGpu.Count) {
                $kmdK = 'HKLM:\SYSTEM\CurrentControlSet\Services\bc250kmd\Parameters'
                $pwrK = 'HKLM:\SYSTEM\CurrentControlSet\Services\ps5pwr\Parameters'
                $dispK = 'HKLM:\SOFTWARE\PSWloader\Display'
                $hmsVal = (Get-ItemProperty -LiteralPath $kmdK -Name EnableHotplugModeSet -ErrorAction SilentlyContinue).EnableHotplugModeSet
                $hmVal = (Get-ItemProperty -LiteralPath $pwrK -Name HotplugMode -ErrorAction SilentlyContinue).HotplugMode
                $dispState = [string](Get-ItemProperty -LiteralPath $dispK -Name State -ErrorAction SilentlyContinue).State
                $usbcByRescue = (Get-ItemProperty -LiteralPath $dispK -Name UsbcDpPausedByRescue -ErrorAction SilentlyContinue).UsbcDpPausedByRescue
                if ($dispState -eq 'basic' -or $hmsVal -eq 0 -or $hmVal -eq 0) {
                    if (Test-Path -LiteralPath $kmdK) {
                        New-ItemProperty -LiteralPath $kmdK -Name EnableHotplugModeSet -PropertyType DWord -Value 7 -Force | Out-Null
                        New-ItemProperty -LiteralPath $kmdK -Name Ps5EdidDescriptor -PropertyType DWord -Value 1 -Force | Out-Null
                        if ($null -ne $usbcByRescue -and [int]$usbcByRescue -ne 0) {
                            Remove-ItemProperty -LiteralPath $kmdK -Name Ps5UsbcDpEnable -Force -ErrorAction SilentlyContinue
                            Remove-ItemProperty -LiteralPath $dispK -Name UsbcDpPausedByRescue -Force -ErrorAction SilentlyContinue
                        }
                    }
                    if (Test-Path -LiteralPath $pwrK) { Remove-ItemProperty -LiteralPath $pwrK -Name HotplugMode -Force -ErrorAction SilentlyContinue }
                    if (-not (Test-Path -LiteralPath $dispK)) { New-Item -Path $dispK -Force | Out-Null }
                    New-ItemProperty -LiteralPath $dispK -Name State -PropertyType String -Value 'normal' -Force | Out-Null
                    New-ItemProperty -LiteralPath $dispK -Name By -PropertyType String -Value 'updater' -Force | Out-Null
                }
                foreach ($dg in $disabledGpu) {
                    & "$env:SystemRoot\System32\pnputil.exe" /enable-device "$($dg.InstanceId)" 2>&1 | Out-Null
                    LogInfo "  ps5gpu: re-enabled disabled GPU device ($($dg.InstanceId)) and restored normal display mode (exit $LASTEXITCODE)"
                }
                $script:NeedRestart = $true
            }
            if ($allGpu.Count) {
                $gpuChanged = $hasLocalCat
                $kImg = [string](Get-ItemProperty 'HKLM:\SYSTEM\CurrentControlSet\Services\bc250kmd' -Name ImagePath -ErrorAction SilentlyContinue).ImagePath
                $kImgFile = $kImg -replace '^\\SystemRoot', $env:SystemRoot
                $srcKmd = Join-Path $inf.DirectoryName 'bc250kmd.sys'
                if (-not $gpuChanged -and (-not (Test-Path -LiteralPath $kImgFile) -or (Get-FileHash -LiteralPath $kImgFile).Hash -ne (Get-FileHash -LiteralPath $srcKmd).Hash)) {
                    $gpuChanged = $true
                }
                if (-not $gpuChanged) {
                    $infCat = ((Select-String -Path $inf.FullName -Pattern 'CatalogId,0x00000000,"([0-9a-f]{64})"' | Select-Object -First 1).Matches.Groups[1].Value)
                    $curCat = [string](Get-ItemProperty 'HKLM:\SYSTEM\CurrentControlSet\Services\bc250kmd\Parameters\DefaultsV2' -Name CatalogId -ErrorAction SilentlyContinue).CatalogId
                    if ($infCat -and $curCat -ne $infCat) { $gpuChanged = $true }
                }
                if (-not $gpuChanged) {
                    foreach ($gd in $allGpu) {
                        if ($gd.Status -ne 'OK' -or ($gd | Get-PnpDeviceProperty DEVPKEY_Device_DriverVersion -ErrorAction SilentlyContinue).Data -ne $newVer) { $gpuChanged = $true; break }
                    }
                }
                if (-not $gpuChanged) {
                    try {
                        $drvRepo = $null
                        foreach ($ck in @(Get-ChildItem 'HKLM:\SYSTEM\CurrentControlSet\Control\Class\{4d36e968-e325-11ce-bfc1-08002be10318}\000*' -ErrorAction SilentlyContinue)) {
                            $umdVal = ((Get-ItemProperty -LiteralPath $ck.PSPath -Name UserModeDriverName -ErrorAction SilentlyContinue).UserModeDriverName -join ';')
                            if ($umdVal -match '(ps5gpu\.inf_amd64_[0-9a-f]+)') {
                                $cand = Join-Path "$env:SystemRoot\System32\DriverStore\FileRepository" $Matches[1]
                                if (Test-Path -LiteralPath $cand) { $drvRepo = Get-Item -LiteralPath $cand; break }
                            }
                        }
                        if (-not $drvRepo) {
                            $drvRepo = Get-ChildItem "$env:SystemRoot\System32\DriverStore\FileRepository\ps5gpu.inf_amd64_*" -Directory -ErrorAction SilentlyContinue |
                                Sort-Object LastWriteTime -Descending | Select-Object -First 1
                        }
                        if (-not $drvRepo) {
                            $gpuChanged = $true
                        } else {
                            $pkgBaseLen = $inf.DirectoryName.TrimEnd('\').Length + 1
                            foreach ($sFile in @(Get-ChildItem -LiteralPath $inf.DirectoryName -Recurse -File -Filter '*.dll' -ErrorAction SilentlyContinue)) {
                                $uRel = $sFile.FullName.Substring($pkgBaseLen)
                                $dU = Join-Path $drvRepo.FullName $uRel
                                if (-not (Test-Path -LiteralPath $dU) -or (Get-FileHash -LiteralPath $sFile.FullName).Hash -ne (Get-FileHash -LiteralPath $dU).Hash) {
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
        # DMA live and freeze the update. Skip when the loaded .sys matches (unless local-signed), else stage + reinstall at next boot.
        $ps5SafeMap = @{
            'ps5wifi.inf'  = @('ps5wifi',  'ps5wifi.sys')
            'ps5gbe.inf'   = @('ps5gbe',   'ps5gbe.sys')
            'ps5m2flt.inf' = @('ps5m2flt', 'ps5m2flt.sys')
            'ps5nvmsi.inf' = @('ps5nvmsi', 'ps5nvmsi.sys')
        }
        if ($ps5SafeMap.ContainsKey($infLower)) {
            $sName = $ps5SafeMap[$infLower][0]; $sFile = $ps5SafeMap[$infLower][1]
            $srcSys = Join-Path $inf.DirectoryName $sFile
            $sImg = [string](Get-ItemProperty "HKLM:\SYSTEM\CurrentControlSet\Services\$sName" -Name ImagePath -ErrorAction SilentlyContinue).ImagePath
            $sImgFile = if ($sImg) {
                $t = $sImg -replace '^\\\?\?\\', '' -replace '^\\SystemRoot', $env:SystemRoot
                if ($t -match '^System32\\') { Join-Path $env:SystemRoot $t } else { $t }
            } else { '' }
            if ($sImgFile -and (Test-Path -LiteralPath $sImgFile) -and (Test-Path -LiteralPath $srcSys)) {
                $sameSys = ((Get-FileHash -LiteralPath $sImgFile).Hash -eq (Get-FileHash -LiteralPath $srcSys).Hash)
                if ($sameSys -and -not $hasLocalCat) {
                    LogInfo "  $sName`: the loaded driver file is this package's - nothing to do"
                    $script:DriversUpToDate++; continue
                }
                $bound = @(Get-PnpDevice -PresentOnly -ErrorAction SilentlyContinue | Where-Object { $_.Service -eq $sName })
                if ($bound.Count -or $sName -eq 'ps5m2flt' -or $sName -eq 'ps5nvmsi' -or $hasLocalCat) {
                    $deferredDevs = $bound
                }
            } elseif ($hasLocalCat) {
                $deferredDevs = @(Get-PnpDevice -PresentOnly -ErrorAction SilentlyContinue | Where-Object { $_.Service -eq $sName })
            }
        }
        if ($hasLocalCat -and -not $deferredDevs.Count -and $infLower -in @('mtkwl6ex.inf', 'mtkwecx.inf')) {
            $mSvc = if ($infLower -eq 'mtkwecx.inf') { 'mtkwecx' } else { 'mtkwlex' }
            $deferredDevs = @(Get-PnpDevice -PresentOnly -ErrorAction SilentlyContinue | Where-Object { $_.Service -eq $mSvc })
        }
        # Delete stale locally-signed oem*.inf BEFORE adding the CKS-signed package so Windows PnP does not deduplicate against an identical .inf/.sys and keep the local catalog (#130)
        if ($hasLocalCat) {
            $canUninst = $infLower -in @('ps5gbe.inf', 'ps5wifi.inf', 'mtkwl6ex.inf', 'mtkwecx.inf')
            foreach ($oldOem in $localSignedOems[$infLower]) {
                $delArgs = if ($canUninst) { "/delete-driver $oldOem /uninstall /force" } else { "/delete-driver $oldOem /force" }
                try {
                    $dp = Start-Process -FilePath "$env:SystemRoot\System32\pnputil.exe" -ArgumentList $delArgs -NoNewWindow -PassThru
                    $null = $dp.Handle
                    $dpSw = [Diagnostics.Stopwatch]::StartNew()
                    while (-not $dp.WaitForExit(500)) {
                        if (Test-CancelRequested) { Stop-ProcessTree $dp; Invoke-UpdateRollback "Cancelled removing stale package $oldOem" }
                        if ($dpSw.Elapsed.TotalSeconds -ge 60) { Stop-ProcessTree $dp; break }
                    }
                    LogOk "  Removed stale local-signed package $oldOem before installing $infLower (exit $($dp.ExitCode))"
                } catch {
                    LogWarn "  Could not delete stale package $oldOem : $_"
                }
            }
        }
        $deferLive = ($pwrDevs.Count -gt 0 -or $pwrUnbound.Count -gt 0 -or $btxDevs.Count -gt 0 -or $btxUnbound.Count -gt 0 -or $gpuDevs.Count -gt 0 -or $deferredDevs.Count -gt 0 -or ($hasLocalCat -and $infLower -in @('ps5pwr.inf','ps5btx.inf','ps5gpu.inf','ps5m2flt.inf','ps5nvmsi.inf','ps5cmos.inf')) -or ($ps5SafeMap.ContainsKey($infLower) -and ($infLower -eq 'ps5m2flt.inf' -or $infLower -eq 'ps5nvmsi.inf') -and (Test-Path "HKLM:\SYSTEM\CurrentControlSet\Services\$($ps5SafeMap[$infLower][0])")))
        $pnpArgs = if ($deferLive) { "/add-driver `"$($inf.FullName)`"" } else { "/add-driver `"$($inf.FullName)`" /install" }
        $p = Start-Process -FilePath "$env:SystemRoot\System32\pnputil.exe" `
            -ArgumentList $pnpArgs `
            -NoNewWindow -PassThru `
            -RedirectStandardOutput "$env:TEMP\pswupd-pnp-out.txt" `
            -RedirectStandardError "$env:TEMP\pswupd-pnp-err.txt"
        $null = $p.Handle   # Windows PowerShell 5.1: keeps ExitCode readable after WaitForExit without -Wait
        # v1.4.12: allow adaptive timeout (240s normal, 360s slow disk) + instant cancel + full process-tree kill
        $pnpLimitSec = if ($script:SlowDisk) { 360 } else { 240 }
        $pnpSw = [Diagnostics.Stopwatch]::StartNew()
        $pnpTimedOut = $false
        while (-not $p.WaitForExit(500)) {
            if (Test-CancelRequested) { Stop-ProcessTree $p; Invoke-UpdateRollback "Cancelled during $rel" }
            if ($pnpSw.Elapsed.TotalSeconds -ge 15 -and -not $script:SlowDisk) {
                $script:SlowDisk = $true
                $script:SlowReason = "Driver install ($($inf.Name)) taking longer than usual - adaptive timeout enabled"
                LogInfo "  $($script:SlowReason)"
            }
            if ($pnpSw.Elapsed.TotalSeconds -ge $pnpLimitSec) {
                Stop-ProcessTree $p
                $pnpTimedOut = $true
                break
            }
        }
        if ($pnpTimedOut) {
            LogInfo "  Driver $rel`: pnputil did not finish in $pnpLimitSec s - the update goes on, Windows completes the driver at the next start"
            continue
        }
        $p.WaitForExit()
        $out = ''
        if (Test-Path "$env:TEMP\pswupd-pnp-out.txt") { $out = (Get-Content "$env:TEMP\pswupd-pnp-out.txt" -Raw -ErrorAction SilentlyContinue).Trim() }
        if ($out) {
            foreach ($ol in ($out -split "`r?`n")) {
                if ($ol.Trim()) { LogInfo "    pnputil: $($ol.Trim())" }
            }
        }
        if (($p.ExitCode -eq 0 -or $p.ExitCode -eq 3010 -or $p.ExitCode -eq 259) -and ($pwrDevs.Count -or $pwrUnbound.Count)) {
            $pwrVer = ((Select-String -Path $inf.FullName -Pattern '^\s*DriverVer\s*=\s*[^,]+,\s*([0-9.]+)' | Select-Object -First 1).Matches.Groups[1].Value)
            $pubOem = if ($out -match '\b(oem\d+\.inf)\b') { $Matches[1].ToLower() } else { '' }
            if ($pwrDevs.Count) {
                $img = $null; $imgErr = ''
                try { $img = Set-Ps5PwrImageAtBoot (Join-Path $inf.DirectoryName 'ps5pwr.sys') $pwrVer $pubOem } catch { $img = $null; $imgErr = $_.Exception.Message }
                if ($img) {
                    $script:DriversInstalled++
                    LogOk "  Driver $rel staged; the service loads it at the next start ($img) - no Salina PnP reinstall flag"
                } elseif ($imgErr) {
                    LogWarn "  Driver $rel staged, but updating ps5pwr ImagePath failed ($imgErr) - skipping CONFIGFLAG_REINSTALL on active Salina 104D:9107 (ps5pwr stays on the old version)"
                } else {
                    LogWarn "  Driver $rel staged, but its file was not found in the driver store - skipping CONFIGFLAG_REINSTALL on active Salina 104D:9107 (ps5pwr stays on the old version)"
                }
            }
            foreach ($d in $pwrUnbound) {
                if (Set-ReinstallAtBoot $d.InstanceId) { LogOk "  $($d.InstanceId): ps5pwr put in at the next start (no live Salina restart now)" }
                else { LogWarn "  $($d.InstanceId): could not set the reinstall flag for ps5pwr" }
                if (-not $pwrDevs.Count) { $script:DriversInstalled++ }
            }
        } elseif (($p.ExitCode -eq 0 -or $p.ExitCode -eq 3010 -or $p.ExitCode -eq 259) -and ($btxDevs.Count -or $btxUnbound.Count)) {
            $btxVer = ((Select-String -Path $inf.FullName -Pattern '^\s*DriverVer\s*=\s*[^,]+,\s*([0-9.]+)' | Select-Object -First 1).Matches.Groups[1].Value)
            $pubOem = if ($out -match '\b(oem\d+\.inf)\b') { $Matches[1].ToLower() } else { '' }
            if ($btxDevs.Count) {
                $img = $null; $imgErr = ''
                try { $img = Set-Ps5BtxImageAtBoot (Join-Path $inf.DirectoryName 'ps5btx.sys') $btxVer $pubOem } catch { $img = $null; $imgErr = $_.Exception.Message }
                if ($img) {
                    $script:DriversInstalled++
                    LogOk "  Driver $rel staged; the service loads it at the next start ($img) - no Salina PnP reinstall flag"
                } elseif ($imgErr) {
                    LogWarn "  Driver $rel staged, but updating ps5btx ImagePath failed ($imgErr) - skipping CONFIGFLAG_REINSTALL on active Salina 104D:9108 (ps5btx stays on the old version)"
                } else {
                    LogWarn "  Driver $rel staged, but its file was not found in the driver store - skipping CONFIGFLAG_REINSTALL on active Salina 104D:9108 (ps5btx stays on the old version)"
                }
            }
            foreach ($d in $btxUnbound) {
                if (Set-ReinstallAtBoot $d.InstanceId) { LogOk "  $($d.InstanceId): ps5btx put in at the next start (no live Salina restart now)" }
                else { LogWarn "  $($d.InstanceId): could not set the reinstall flag for ps5btx" }
                if (-not $btxDevs.Count) { $script:DriversInstalled++ }
            }
        } elseif (($p.ExitCode -eq 0 -or $p.ExitCode -eq 3010 -or $p.ExitCode -eq 259) -and $gpuDevs.Count) {
            $pubOem = if ($out -match '\b(oem\d+\.inf)\b') { $Matches[1].ToLower() } else { '' }
            if ($pubOem) {
                foreach ($oldInf in @(Get-ChildItem "$env:SystemRoot\INF\oem*.inf" -ErrorAction SilentlyContinue)) {
                    if ($oldInf.Name.ToLower() -eq $pubOem) { continue }
                    try {
                        $infTxt = Get-Content -LiteralPath $oldInf.FullName -Raw -ErrorAction SilentlyContinue
                        if ($infTxt -match 'bc250kmd') {
                            $dp = Start-Process -FilePath "$env:SystemRoot\System32\pnputil.exe" -ArgumentList "/delete-driver $($oldInf.Name) /force" -NoNewWindow -PassThru
                            $null = $dp.Handle
                            if ($dp.WaitForExit(30000)) { $dp.WaitForExit() } else { try { $dp.Kill() } catch { } }
                            LogOk "  Removed superseded GPU package $($oldInf.Name) before binding $pubOem (exit $($dp.ExitCode))"
                        }
                    } catch { }
                }
            }
            foreach ($d in $gpuDevs) {
                if (Set-ReinstallAtBoot $d.InstanceId) { LogOk "  $($d.InstanceId): GPU driver put in at the next start (no display restart now)" }
                else { LogWarn "  $($d.InstanceId): could not set the reinstall flag - the GPU stays on the old driver" }
            }
            try {
                if (-not (Test-Path 'HKLM:\SOFTWARE\PSWloader')) { New-Item -Path 'HKLM:\SOFTWARE\PSWloader' -Force | Out-Null }
                New-ItemProperty -Path 'HKLM:\SOFTWARE\PSWloader' -Name 'PendingGpuRuntimeSync' -Value 1 -PropertyType DWord -Force | Out-Null
            } catch { }
            $script:DriversInstalled++
            LogOk "  Driver $rel staged; it is installed at the next start"
        } elseif (($p.ExitCode -eq 0 -or $p.ExitCode -eq 3010 -or $p.ExitCode -eq 259) -and $deferLive) {
            $imgUpdated = $false
            if ($infLower -in @('ps5nvmsi.inf', 'ps5m2flt.inf') -or ($infLower -eq 'ps5gbe.inf' -and -not $hasLocalCat)) {
                $sName = $ps5SafeMap[$infLower][0]; $sFile = $ps5SafeMap[$infLower][1]
                $srcSys = Join-Path $inf.DirectoryName $sFile
                if (Test-Path -LiteralPath $srcSys) {
                    try {
                        $wantSha = (Get-FileHash -LiteralPath $srcSys -Algorithm SHA256).Hash
                        $repo = "$env:SystemRoot\System32\DriverStore\FileRepository"
                        $hit = Get-ChildItem "$repo\${infLower}_amd64_*\$sFile" -ErrorAction SilentlyContinue |
                            Where-Object { (Get-FileHash -LiteralPath $_.FullName -Algorithm SHA256).Hash -eq $wantSha } |
                            Select-Object -First 1
                        if (-not $hit) {
                            $infVer = ((Select-String -Path $inf.FullName -Pattern '^\s*DriverVer\s*=\s*[^,]+,\s*([0-9.]+)' | Select-Object -First 1).Matches.Groups[1].Value)
                            if ($infVer) {
                                $hit = Get-ChildItem "$repo\${infLower}_amd64_*\${infLower}" -ErrorAction SilentlyContinue |
                                    Sort-Object LastWriteTime -Descending |
                                    Where-Object { (Select-String -LiteralPath $_.FullName -Pattern "^\s*DriverVer\s*=\s*[^,]+,\s*$([regex]::Escape($infVer))\b" -Quiet) } |
                                    ForEach-Object { Get-Item (Join-Path $_.DirectoryName $sFile) -ErrorAction SilentlyContinue } |
                                    Select-Object -First 1
                            }
                        }
                        if ($hit) {
                            $newImg = '\SystemRoot\System32\DriverStore\FileRepository\' + $hit.Directory.Name + '\' + $sFile
                            $svcPath = "HKLM:\SYSTEM\CurrentControlSet\Services\$sName"
                            if (Test-Path $svcPath) {
                                Set-ItemProperty -LiteralPath $svcPath -Name ImagePath -Value $newImg -Type ExpandString -ErrorAction Stop
                                Remove-Item -LiteralPath "$svcPath\StartOverride" -Recurse -Force -ErrorAction SilentlyContinue
                                $imgUpdated = $true
                                LogOk "  Driver $rel staged; service $sName ImagePath updated for next start ($newImg)"
                            }
                        } else {
                            LogWarn "  Driver $rel staged, but matching $sFile not found in DriverStore for $sName"
                        }
                    } catch {
                        LogWarn "  Could not update $sName ImagePath after staging ${rel}: $_"
                    }
                }
            }
            if (-not ($infLower -eq 'ps5gbe.inf' -and $imgUpdated)) {
                foreach ($d in $deferredDevs) {
                    if (Set-ReinstallAtBoot $d.InstanceId) { LogOk "  $($d.InstanceId): driver put in at the next start (no live device restart now)" }
                }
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
            if ($p.ExitCode -eq -536870325) {
                LogWarn "  Driver $rel returned exit code -536870325 / 0xE000024B (ERROR_FILE_HASH_NOT_IN_CATALOG - extracted driver file corrupted or mismatched; re-download the updater package)"
            } else {
                LogWarn "  Driver $rel returned exit code $($p.ExitCode)"
            }
        }
    }
    Remove-Item "$env:TEMP\pswupd-pnp-out.txt", "$env:TEMP\pswupd-pnp-err.txt" -Force -ErrorAction SilentlyContinue
} else {
    LogInfo "Step 2/5: No drivers directory in payload, skipping."
}

Progress 56 'Applying the PS5 system settings' 'Reconciling display, audio, fan & boot configuration...'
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

# 4b0. (#113) Safe CKS & compatibility-mode ESP reconciliation:
#      Microsoft Custom Kernel Signers requires BOTH CustomKernelSigners=1 AND
#      HKLM:\SYSTEM\CurrentControlSet\Control\CI\Protected\CustomKernelSignerLockedEnabled=1 (set by Setup/PBR).
#      Upgraded pre-CKS systems (including v1.2 -> v1.3.4) lack CustomKernelSignerLockedEnabled=1 and would brick into
#      0x7B / 577 if PS5-CKS-2026.cip sits in ESP CiPolicies\Active. Park .cip to ESP\PSWloader\cks-pending unless BOTH = 1.
$SecureBootOn = $false; try { $SecureBootOn = [bool](Confirm-SecureBootUEFI -ErrorAction Stop) } catch { }
$cksLicUpd = -1
try {
    if (-not ('PswUpdNative.Slc' -as [type])) {
        Add-Type -Namespace PswUpdNative -Name Slc -MemberDefinition '[DllImport("Slc.dll", CharSet = CharSet.Unicode)] public static extern int SLGetWindowsInformationDWORD(string pwszValueName, out uint pdwValue);' -ErrorAction Stop
    }
    [uint32]$cvU = 0
    $hrU = [PswUpdNative.Slc]::SLGetWindowsInformationDWORD('CodeIntegrity-AllowConfigurablePolicy-CustomKernelSigners', [ref]$cvU)
    $cksLicUpd = if ($hrU -eq 0) { [int]$cvU } else { 0 }
} catch { }
$cksLockUpd = (Get-ItemProperty 'HKLM:\SYSTEM\CurrentControlSet\Control\CI\Protected' -Name CustomKernelSignerLockedEnabled -ErrorAction SilentlyContinue).CustomKernelSignerLockedEnabled
if ($null -eq $cksLockUpd) { $cksLockUpd = -1 } else { $cksLockUpd = [int]$cksLockUpd }
$cvUpd = Get-ItemProperty 'HKLM:\SOFTWARE\Microsoft\Windows NT\CurrentVersion' -ErrorAction SilentlyContinue
$edUpd = if ($cvUpd) { [string]$cvUpd.EditionID } else { '' }
$isLtscUpd = ($edUpd -match '^(IoT)?EnterpriseS') -or ($cvUpd -and ([string]$cvUpd.ProductName -match '\bLTS[CB]\b'))
$cksReady = ($cksLicUpd -eq 1) -and ($cksLockUpd -eq 1) -and ($edUpd -notmatch '^Core') -and (-not $isLtscUpd)
$cipName = '{C8424424-16CB-4E5F-A0D9-4B7DDF387BFE}.cip'
$cipSrc = Join-Path $PayloadDir "cks\$cipName"
if (Test-Path -LiteralPath $cipSrc) {
    try {
        $pfCksDir = "$env:ProgramFiles\PSWloader\cks"
        [void][IO.Directory]::CreateDirectory($pfCksDir)
        Copy-Item -LiteralPath $cipSrc -Destination (Join-Path $pfCksDir $cipName) -Force
    } catch { }
}
try {
    $cksEsps = @(Mount-PswEsps)
    try {
        foreach ($esp in $cksEsps) {
            $actDir = "$($esp.Root)\EFI\Microsoft\Boot\CiPolicies\Active"
            $actCip = Join-Path $actDir $cipName
            $pendDir = "$($esp.Root)\PSWloader\cks-pending"
            $pendCip = Join-Path $pendDir $cipName
            $defTxt = "$($esp.Root)\PSWloader\cks-deferred.txt"
            if (Test-Path -LiteralPath $actDir) {
                Get-ChildItem -LiteralPath $actDir -Filter '._*.cip' -Force -ErrorAction SilentlyContinue | Remove-Item -Force -ErrorAction SilentlyContinue
            }
            if ($cksReady) {
                if (Test-Path -LiteralPath $cipSrc) {
                    [void][IO.Directory]::CreateDirectory($actDir)
                    $needCopy = (-not (Test-Path -LiteralPath $actCip)) -or ((Get-FileHash -LiteralPath $actCip).Hash -ne (Get-FileHash -LiteralPath $cipSrc).Hash)
                    if ($needCopy) {
                        Copy-Item -LiteralPath $cipSrc -Destination $actCip -Force
                        LogOk "CKS 2026 synced onto ESP (disk $($esp.Disk) part $($esp.Part))"
                    }
                }
                Remove-Item -LiteralPath $pendCip, $defTxt -Force -ErrorAction SilentlyContinue
            } else {
                $why = "CustomKernelSigners=$cksLicUpd, CustomKernelSignerLockedEnabled=$cksLockUpd, Edition=$edUpd"
                [void][IO.Directory]::CreateDirectory($pendDir)
                if (Test-Path -LiteralPath $actCip) {
                    Move-Item -LiteralPath $actCip -Destination $pendCip -Force
                    LogOk "CKS 2026 safely deferred to ESP\PSWloader\cks-pending (compat mode; prevents 0x7B/577): $why"
                } elseif ((Test-Path -LiteralPath $cipSrc) -and ((-not (Test-Path -LiteralPath $pendCip)) -or ((Get-FileHash -LiteralPath $pendCip).Hash -ne (Get-FileHash -LiteralPath $cipSrc).Hash))) {
                    Copy-Item -LiteralPath $cipSrc -Destination $pendCip -Force
                    LogInfo "CKS 2026 kept in ESP\PSWloader\cks-pending (compat mode): $why"
                }
                Set-Content -LiteralPath $defTxt -Value "Deferred ($why) - compatibility mode active; boot PSWloader USB -> Tools -> Activate Secure Boot + CKS (keeps files & apps) or clean install." -Encoding ASCII
            }
        }
    } finally {
        foreach ($esp in $cksEsps) { Dismount-PswEsp $esp }
    }
} catch {
    LogWarn "Could not reconcile CKS ESP state: $_"
}
if ($cksReady) {
    LogOk "CKS 2026 active & verified (CustomKernelSigners=1, LockedEnabled=1): policy verified on ESP"
} else {
    LogInfo "Compatibility mode active (CustomKernelSigners=$cksLicUpd, LockedEnabled=$cksLockUpd, Edition=$edUpd) - drivers load with test signing on"
}

# 4b. Ensure BCD flags (testsigning, disabledynamictick, bootstatuspolicy)
# v1.3.2+: with Secure Boot on, Windows refuses test signing edits; when recovering a #113 broken CKS state,
#          moving .cip out above lets UEFI automatically switch to compatibility mode + test signing at the next restart.
if ($SecureBootOn -and $cksReady) { LogInfo "Secure Boot is on: the drivers run CKS-signed, test signing is not needed" }
elseif (-not $SecureBootOn -and $cksReady) { LogInfo "CKS 2026 policy synced onto ESP (CustomKernelSigners=1, LockedEnabled=1): clearing test signing so Secure Boot + CKS activate on restart" }
elseif ($SecureBootOn -and -not $cksReady) { LogInfo "Secure Boot is on during CKS recovery - UEFI switches to safe compatibility mode + test signing on restart" }
foreach ($target in @('{current}', '{default}')) {
    if ($cksReady -and -not $SecureBootOn) {
        & "$env:SystemRoot\System32\bcdedit.exe" /deletevalue $target testsigning 2>&1 | Out-Null
    }
    foreach ($pair in @(
        @('testsigning', 'on'),
        @('disabledynamictick', 'yes'),
        @('bootstatuspolicy', 'IgnoreAllFailures')
    )) {
        if (($SecureBootOn -or $cksReady) -and $pair[0] -eq 'testsigning') { continue }
        & "$env:SystemRoot\System32\bcdedit.exe" /set $target $pair[0] $pair[1] 2>&1 | Out-Null
        $bcExit = $LASTEXITCODE
        if ($bcExit -ne 0) {
            LogWarn "bcdedit /set $target $($pair[0]) $($pair[1]) returned $bcExit"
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

# 4d2b. v1.4.15: opt out of Windows Secure-Boot-Update runtime SetVariable writes (prevents 0x1E in OpenSSL ERR_set_mark on older ELFs + silences TPM-WMI #1801)
try {
    $sbKey = 'HKLM:\SYSTEM\CurrentControlSet\Control\SecureBoot'
    if (-not (Test-Path -LiteralPath $sbKey)) { New-Item -Path $sbKey -Force | Out-Null }
    $sbChanged = $false
    if ((Get-ItemProperty -LiteralPath $sbKey -Name AvailableUpdates -ErrorAction SilentlyContinue).AvailableUpdates -ne 0) {
        Set-ItemProperty -LiteralPath $sbKey -Name AvailableUpdates -Value 0 -Type DWord -Force
        $sbChanged = $true
    }
    if ((Get-ItemProperty -LiteralPath $sbKey -Name HighConfidenceOptOut -ErrorAction SilentlyContinue).HighConfidenceOptOut -ne 1) {
        Set-ItemProperty -LiteralPath $sbKey -Name HighConfidenceOptOut -Value 1 -Type DWord -Force
        $sbChanged = $true
    }
    try {
        Disable-ScheduledTask -TaskPath '\Microsoft\Windows\PI\' -TaskName 'Secure-Boot-Update' -ErrorAction SilentlyContinue | Out-Null
    } catch {
        try { & schtasks.exe /Change /TN '\Microsoft\Windows\PI\Secure-Boot-Update' /Disable 2>$null | Out-Null } catch { }
    }
    if ($sbChanged) { LogOk "Disabled Windows Secure-Boot-Update runtime DB writes (AvailableUpdates=0, HighConfidenceOptOut=1)" }
} catch {
    LogWarn "Could not opt out of Windows Secure-Boot-Update: $_"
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
        # v1.3.31 (GitHub #58) / v1.4-PRE1.4: clear bc250kmd UnconfirmedStarts & BootGuardAutoRetry after driver update,
        # persist/restore 40 CU user opt-in (CuUnlock) across StateV2 generation resets (#99),
        # and re-enable bc250kmd if disabled for safe-boot recovery (Start=4 -> 3).
        $sv2 = 'HKLM:\SYSTEM\CurrentControlSet\Services\bc250kmd\SharedState\StateV2'
        $actGen = (Get-ItemProperty $sv2 -Name Active -ErrorAction SilentlyContinue).Active
        $pswKeyCu = 'HKLM:\SOFTWARE\PSWloader'
        if (-not (Test-Path $pswKeyCu)) { New-Item -Path $pswKeyCu -Force | Out-Null }
        $pwrPreset = ''
        try { $pwrPreset = [string](Get-Content 'C:\ProgramData\PSWloader\dashboard\power-state.json' -Raw -ErrorAction Stop | ConvertFrom-Json).powerPreset } catch { }
        if ($actGen -and (Test-Path "$sv2\Generations\$actGen\Data")) {
            $genDataPath = "$sv2\Generations\$actGen\Data"
            $genProps = Get-ItemProperty -Path $genDataPath -ErrorAction SilentlyContinue
            New-ItemProperty -Path $genDataPath -Name 'UnconfirmedStarts' -Value 0 -PropertyType DWord -Force | Out-Null
            New-ItemProperty -Path $genDataPath -Name 'BootGuardAutoRetry' -Value 0 -PropertyType DWord -Force | Out-Null
            if ($null -ne $genProps.CuModeClosedReason) {
                New-ItemProperty -Path $pswKeyCu -Name 'CuUnlock' -Value 0 -PropertyType DWord -Force | Out-Null
            } elseif ($genProps.CuMode -eq 40 -and $pwrPreset -ne 'efficiency') {
                New-ItemProperty -Path $pswKeyCu -Name 'CuUnlock' -Value 1 -PropertyType DWord -Force | Out-Null
                LogOk "GPU: preserved 40 CU user opt-in (CuUnlock=1) for post-update StateV2 migration"
            } elseif ((Get-ItemProperty -Path $pswKeyCu -Name 'CuUnlock' -ErrorAction SilentlyContinue).CuUnlock -eq 1 -and $null -eq $genProps.CuMode -and $pwrPreset -ne 'efficiency') {
                New-ItemProperty -Path $genDataPath -Name 'CuMode' -Value 40 -PropertyType DWord -Force | Out-Null
                LogOk "GPU: restored 40 CU opt-in (CuMode=40) into active StateV2 generation"
            }
            if ($null -ne $genProps.InteropClosedReason -or $genProps.EnableGpuPresentBlit -eq 0 -or $genProps.EnableCddDwmInterop -eq 0) {
                Remove-ItemProperty -Path $genDataPath -Name 'InteropClosedReason', 'InteropAutoRetry' -ErrorAction SilentlyContinue
                New-ItemProperty -Path $genDataPath -Name 'EnableGpuPresentBlit' -Value 1 -PropertyType DWord -Force | Out-Null
                New-ItemProperty -Path $genDataPath -Name 'EnableCddDwmInterop' -Value 1 -PropertyType DWord -Force | Out-Null
                LogOk "GPU: re-enabled desktop/present interop (cleared InteropClosedReason in StateV2 for post-update restart)"
            }
            LogOk "GPU: reset BootLoopGuard UnconfirmedStarts=0 & BootGuardAutoRetry=0 for post-update restart"
        }
        # v1.4.13: ALWAYS scrub any non-allowlisted values from bc250kmd\Parameters (never write interop keys there!)
        $kmdAllowedParams = @(
            'EnableHotplugModeSet', 'CuMode', 'Ps5EdidDescriptor', 'Ps5RejectedModes',
            'Ps5IgnoreBootEdid', 'Ps5DlgMode', 'Ps5AllowHdrEdid', 'DwmUseDxvk',
            'EnableHardwarePointer', 'EnableComputeQueue', 'EnableSharedResidency',
            'EnableDpAudio', 'EnableDpAudioForceStream'
        )
        $kmdParamPath = 'HKLM:\SYSTEM\CurrentControlSet\Services\bc250kmd\Parameters'
        if (Test-Path -LiteralPath $kmdParamPath) {
            $kpItem = Get-Item -LiteralPath $kmdParamPath -ErrorAction SilentlyContinue
            if ($kpItem) {
                $scrubbed = @()
                foreach ($vn in @($kpItem.GetValueNames())) {
                    if (-not $vn) { continue }
                    if ($kmdAllowedParams -notcontains $vn) {
                        Remove-ItemProperty -LiteralPath $kmdParamPath -Name $vn -Force -ErrorAction SilentlyContinue
                        $scrubbed += $vn
                    }
                }
                if ($scrubbed.Count -gt 0) {
                    LogOk ("GPU: scrubbed forbidden bc250kmd\Parameters value(s): " + ($scrubbed -join ', '))
                }
            }
        }
        $kmdSvc = 'HKLM:\SYSTEM\CurrentControlSet\Services\bc250kmd'
        if ((Get-ItemProperty $kmdSvc -Name Start -ErrorAction SilentlyContinue).Start -eq 4) {
            Set-ItemProperty -Path $kmdSvc -Name 'Start' -Value 3 -Type DWord -Force
            LogOk "GPU: re-enabled bc250kmd service (Start 4 -> 3) for post-update restart"
        }
    } catch { }
    # v1.4 (#148) / v1.4.3.2 (#165): free-space-aware unified-memory pagefile across both NVMe and USB SSDs.
    # Configure once, then preserve user pagefile customizations (custom size, other drive, system-managed) across updates.
    try {
        $pswReg = 'HKLM:\SOFTWARE\PSWloader'
        $pfDone = ((Get-ItemProperty -Path $pswReg -Name 'PagefileConfigured' -ErrorAction SilentlyContinue).PagefileConfigured -eq 1)
        $mmKey = 'HKLM:\SYSTEM\CurrentControlSet\Control\Session Manager\Memory Management'
        $curCfg = ([string]((Get-ItemProperty -Path $mmKey -Name 'PagingFiles' -ErrorAction SilentlyContinue).PagingFiles -join ' ')).Trim()
        $pfUserSet = $pfDone -or (-not [string]::IsNullOrWhiteSpace($curCfg))
        if ($pfUserSet) {
            if (-not $pfDone) {
                if (-not (Test-Path $pswReg)) { New-Item -Path $pswReg -Force -ErrorAction SilentlyContinue | Out-Null }
                Set-ItemProperty -Path $pswReg -Name 'PagefileConfigured' -Value 1 -Type DWord -Force -ErrorAction SilentlyContinue
            }
            LogInfo "Memory: preserving existing user pagefile configuration ($curCfg)"
        } else {
            $volC = Get-Volume -DriveLetter C -ErrorAction SilentlyContinue
            if ($volC) {
                $curPfBytes = try { if ([IO.File]::Exists('C:\pagefile.sys')) { ([IO.FileInfo]'C:\pagefile.sys').Length } else { [int64]0 } } catch { [int64]0 }
                $headroomBytes = [int64]$volC.SizeRemaining + $curPfBytes
                $pfSpec = if ($headroomBytes -ge 56GB) { 'C:\pagefile.sys 16384 32768' }
                          elseif ($headroomBytes -ge 28GB) { 'C:\pagefile.sys 8192 20480' }
                          elseif ($headroomBytes -ge 16GB) { 'C:\pagefile.sys 4096 12288' }
                          else { '' }
                if ($pfSpec) {
                    New-ItemProperty -Path $mmKey -Name 'PagingFiles' -PropertyType MultiString -Value @($pfSpec) -Force | Out-Null
                    if (-not (Test-Path $pswReg)) { New-Item -Path $pswReg -Force -ErrorAction SilentlyContinue | Out-Null }
                    Set-ItemProperty -Path $pswReg -Name 'PagefileConfigured' -Value 1 -Type DWord -Force -ErrorAction SilentlyContinue
                    LogOk "Memory: configured pagefile ($pfSpec, headroom=$([math]::Round($headroomBytes/1GB,1)) GB)"
                }
            }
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
            # Expose ADL + minimal AGS DX11 fallback shim atomically in System32/SysWOW64 so games reading
            # RadeonSoftwareVersion via amd_ags_x64.dll -> agsInitialize() do not report "0.0.0", while
            # agsDriverExtensionsDX11_CreateDevice() falls back cleanly to D3D11CreateDevice (#75).
            foreach ($pair in @(
                @{ DstDir = "$env:SystemRoot\System32"; AdlSrc = (Join-Path $dsRoot 'adl\atiadlxx.dll'); AdlName = 'atiadlxx.dll'; DxxName = 'atidxx64.dll' },
                @{ DstDir = "$env:SystemRoot\SysWOW64"; AdlSrc = (Join-Path $dsRoot 'wow64\adl\atiadlxy.dll'); AdlName = 'atiadlxy.dll'; DxxName = 'atidxx32.dll' }
            )) {
                $adlDst = Join-Path $pair.DstDir $pair.AdlName
                $dxxDst = Join-Path $pair.DstDir $pair.DxxName
                $dxxSrc = @((Join-Path $PayloadDir "drivers\ps5ags\$($pair.DxxName)"), (Join-Path $DataDir "drivers\ps5ags\$($pair.DxxName)")) | Where-Object { $_ -and (Test-Path -LiteralPath $_) } | Select-Object -First 1
                if ($dxxSrc) {
                    $dxxStage = Join-Path $DataDir "drivers\ps5ags\$($pair.DxxName)"
                    if ($dxxSrc -ne $dxxStage) {
                        New-Item -ItemType Directory -Force -Path (Split-Path $dxxStage -Parent) -ErrorAction SilentlyContinue | Out-Null
                        Copy-Item -LiteralPath $dxxSrc -Destination $dxxStage -Force -ErrorAction SilentlyContinue
                    }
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
                    if ($fv -match '^(0|40)\.7\.216\.') {
                        Remove-Item -LiteralPath $adlDst -Force -ErrorAction SilentlyContinue
                    }
                }
            }
            LogOk "GPU: synced System32/SysWOW64 ADL + AGS DX11 compatibility shims"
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
        # Ensure latest AMD Software: Adrenalin identity is exposed across Class, Video, and HKLM\SOFTWARE\AMD\CN
        $amdVer = ''; $amdRelVer = ''
        try {
            $vjU = Get-Content $VersionJsonPath -Raw -ErrorAction Stop | ConvertFrom-Json
            if ($vjU.amdAdrenalinVersion) { $amdVer = [string]$vjU.amdAdrenalinVersion }
            if ($vjU.amdReleaseVersion) { $amdRelVer = [string]$vjU.amdReleaseVersion }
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
            LogOk "GPU: AMD Adrenalin identity set ($amdVer / $amdRelVer)"
        }
    } catch { }
    # v1.4.1: Ensure Khronos Vulkan Runtime loader (System32 + SysWOW64 vulkan-1.dll >= 1.4.363.0) for native Vulkan 1.3/1.4 & OpenGL/Zink apps
    try {
        $vkrtExe = Join-Path $PayloadDir 'redist\VulkanRT-X64-1.4.363.0-Installer.exe'
        if (Test-Path -LiteralPath $vkrtExe) {
            if (Test-Path -LiteralPath 'C:\PSWSetup\payload') {
                New-Item -ItemType Directory -Force -Path 'C:\PSWSetup\payload\redist' -ErrorAction SilentlyContinue | Out-Null
                Copy-Item -LiteralPath $vkrtExe -Destination 'C:\PSWSetup\payload\redist\VulkanRT-X64-1.4.363.0-Installer.exe' -Force -ErrorAction SilentlyContinue
            }
            $vkWant = [version]'1.4.363.0'
            $getVkVer = {
                param([string]$p)
                if (-not (Test-Path -LiteralPath $p)) { return $null }
                try {
                    $vi = [System.Diagnostics.FileVersionInfo]::GetVersionInfo($p)
                    if ($vi.FileMajorPart -gt 0 -or $vi.FileMinorPart -gt 0) {
                        return [version]("{0}.{1}.{2}.{3}" -f $vi.FileMajorPart, $vi.FileMinorPart, $vi.FileBuildPart, $vi.FilePrivatePart)
                    }
                } catch { }
                $null
            }
            $vk64V = & $getVkVer "$env:SystemRoot\System32\vulkan-1.dll"
            $vk32V = & $getVkVer "$env:SystemRoot\SysWOW64\vulkan-1.dll"
            if ($vk64V -and $vk64V -ge $vkWant -and $vk32V -and $vk32V -ge $vkWant) {
                LogOk "GPU: Vulkan Runtime loader up to date (x64=$vk64V, x86=$vk32V)"
            } else {
                Unblock-File -LiteralPath $vkrtExe -ErrorAction SilentlyContinue
                $vkWantSha = '3F03BDA2522D1D10D05461CE8A47364F9AF6F5DC8642B7C45E43943DBA164303'
                $vkSig = Get-AuthenticodeSignature -LiteralPath $vkrtExe -ErrorAction SilentlyContinue
                $vkSigValid = ($vkSig -and $vkSig.Status -eq 'Valid' -and $vkSig.SignerCertificate -and $vkSig.SignerCertificate.Subject -match 'LunarG')
                $vkShaOk = $false
                if (-not $vkSigValid -and $vkSig -and $vkSig.Status -ne 'HashMismatch' -and $vkSig.SignerCertificate -and $vkSig.SignerCertificate.Subject -match 'LunarG') {
                    try { $vkShaOk = ((Get-FileHash -LiteralPath $vkrtExe -Algorithm SHA256).Hash -eq $vkWantSha) } catch { $vkShaOk = $false }
                }
                if ($vkSigValid -or $vkShaOk) {
                    if ($vkShaOk -and -not $vkSigValid) { LogInfo "GPU: VulkanRT offline signature fallback accepted (pinned SHA-256 + LunarG signer; status=$($vkSig.Status))" }
                    $psi = New-Object System.Diagnostics.ProcessStartInfo $vkrtExe, '/S'
                    $psi.UseShellExecute = $false; $psi.CreateNoWindow = $true
                    $pr = [System.Diagnostics.Process]::Start($psi)
                    if ($pr.WaitForExit(180000)) {
                        $vk64After = & $getVkVer "$env:SystemRoot\System32\vulkan-1.dll"
                        $vk32After = & $getVkVer "$env:SystemRoot\SysWOW64\vulkan-1.dll"
                        if ($vk64After -and $vk64After -ge $vkWant -and $vk32After -and $vk32After -ge $vkWant) {
                            LogOk "GPU: installed Vulkan Runtime loader (x64=$vk64After, x86=$vk32After)"
                        } else {
                            LogWarn "GPU: VulkanRT exit $($pr.ExitCode) (x64=$vk64After, x86=$vk32After)"
                        }
                    } else {
                        & taskkill.exe /PID $pr.Id /T /F 2>&1 | Out-Null
                        LogWarn 'GPU: VulkanRT installer timed out after 3 minutes'
                    }
                } else {
                    LogWarn 'GPU: VulkanRT Authenticode signature check failed - skipped'
                }
            }
        }
    } catch { LogWarn "GPU: Vulkan Runtime loader step failed: $_" }
    if (-not (Test-Path 'HKLM:\SYSTEM\CurrentControlSet\Services\USB')) { New-Item -Path 'HKLM:\SYSTEM\CurrentControlSet\Services\USB' -Force | Out-Null }
    New-ItemProperty -Path 'HKLM:\SYSTEM\CurrentControlSet\Services\USB' -Name 'DisableSelectiveSuspend' -Value 1 -PropertyType DWord -Force | Out-Null
    try {
        $drvDir = "$env:SystemRoot\System32\drivers"
        $pswKey = 'HKLM:\SOFTWARE\PSWloader'
        if (-not (Test-Path $pswKey)) { New-Item -Path $pswKey -Force | Out-Null }
        if ((Test-Path "$drvDir\USBSTOR.SYS") -and (Test-Path 'HKLM:\SYSTEM\CurrentControlSet\Services\UASPStor')) {
            $needCopyBot = -not (Test-Path -LiteralPath "$drvDir\pswbot.sys")
            if (-not $needCopyBot) {
                try { $needCopyBot = ((Get-FileHash -LiteralPath "$drvDir\USBSTOR.SYS" -Algorithm SHA256).Hash -ne (Get-FileHash -LiteralPath "$drvDir\pswbot.sys" -Algorithm SHA256).Hash) } catch { $needCopyBot = $false }
            }
            if ($needCopyBot) {
                try { Copy-Item -LiteralPath "$drvDir\USBSTOR.SYS" -Destination "$drvDir\pswbot.sys" -Force -ErrorAction Stop } catch { }
            }
            if (-not (Test-Path 'HKLM:\SYSTEM\CurrentControlSet\Services\UASPStor\Parameters')) {
                New-Item -Path 'HKLM:\SYSTEM\CurrentControlSet\Services\UASPStor\Parameters' -Force | Out-Null
            }
            New-ItemProperty -Path 'HKLM:\SYSTEM\CurrentControlSet\Services\UASPStor\Parameters' -Name 'EnableIdlePowerManagement' -Value 0 -PropertyType DWord -Force -ErrorAction SilentlyContinue | Out-Null
            $nu = (Get-ItemProperty -Path $pswKey -Name 'UsbNativeUasp' -ErrorAction SilentlyContinue).UsbNativeUasp
            $fb = (Get-ItemProperty -Path $pswKey -Name 'UsbForceBot' -ErrorAction SilentlyContinue).UsbForceBot
            $uf = (Get-ItemProperty -Path $pswKey -Name 'UsbUaspFallback' -ErrorAction SilentlyContinue).UsbUaspFallback
            if ($nu -eq 1 -and $fb -ne 1 -and $uf -ne 1 -and (Test-Path "$drvDir\uaspstor.sys")) {
                New-ItemProperty -Path 'HKLM:\SYSTEM\CurrentControlSet\Services\UASPStor' -Name 'ImagePath' -Value '\SystemRoot\System32\drivers\uaspstor.sys' -PropertyType ExpandString -Force | Out-Null
                LogOk "USB storage: Experimental Native UASP preserved (UsbNativeUasp=1)"
            } elseif (Test-Path "$drvDir\pswbot.sys") {
                New-ItemProperty -Path 'HKLM:\SYSTEM\CurrentControlSet\Services\UASPStor' -Name 'ImagePath' -Value '\SystemRoot\System32\drivers\pswbot.sys' -PropertyType ExpandString -Force | Out-Null
                Remove-Item -LiteralPath 'HKLM:\SYSTEM\CurrentControlSet\Services\UASPStor\StartOverride' -Recurse -Force -ErrorAction SilentlyContinue
                LogOk "USB storage: Bulk-Only Transport (pswbot.sys) set as safe default (opt-in Native UASP in Dashboard > Tools)"
            }
        }
    } catch { LogWarn "USB storage default configuration failed: $_" }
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
        & sc.exe stop DiagTrack 2>$null | Out-Null   # rev1: non-blocking (a forced, waiting service stop could hold the update for minutes)
    }
    foreach ($psOpt in @(
        @('SUB_PROCESSOR', 'be337238-0d82-4146-a960-4f3749d470c7', 2),
        @('SUB_PROCESSOR', '36687f9e-e3a5-4dbf-b1dc-15eb381c6863', 0),
        @('SUB_PROCESSOR', '06cadf0e-64ed-448a-8927-ce7bf90eb35d', 10),
        @('SUB_PROCESSOR', '4009efa7-e72d-4cba-9edf-91084ea8cbc3', 1),
        @('501a4d13-42af-4429-9fd1-a8218c268e20', 'ee12f906-d277-404b-b6da-e5fa1a576df5', 0),
        @('SUB_NONE', 'f15576e8-98b7-4186-b944-eafa664402d9', 0)
    )) {
        & powercfg.exe /setacvalueindex SCHEME_CURRENT $psOpt[0] $psOpt[1] "$($psOpt[2])" 2>&1 | Out-Null
        & powercfg.exe /setdcvalueindex SCHEME_CURRENT $psOpt[0] $psOpt[1] "$($psOpt[2])" 2>&1 | Out-Null
    }
    & powercfg.exe /setactive SCHEME_CURRENT 2>&1 | Out-Null
    LogOk "CPU/GPU: applied low-latency scheduling, aggressive Zen 2 boost, and PCIe ASPM off"
    # v1.4-PRE1: migrate legacy fan presets (1/2 -> 0) and sync FanBackupTargetC/FanBackupMinPct + UEFI \PS5UEFI.CFG (preserve custom curve & power-state.json)
    try {
        $pwrParams = 'HKLM:\SYSTEM\CurrentControlSet\Services\ps5pwr\Parameters'
        if (Test-Path $pwrParams) {
            $curFp = (Get-ItemProperty -Path $pwrParams -Name 'FanPreset' -ErrorAction SilentlyContinue).FanPreset
            $normFp = if ($null -ne $curFp -and [int]$curFp -eq 3) { 3 } else { 0 }
            if ($null -eq $curFp -or [int]$curFp -ne $normFp) {
                New-ItemProperty -Path $pwrParams -Name 'FanPreset' -PropertyType DWord -Value $normFp -Force | Out-Null
                LogOk "Fan: normalized FanPreset to $normFp (v1.4+ Default/Custom model)"
            }
            $bkT = 80; $bkM = 10; $uT = 0; $uM = 0
            if ($normFp -eq 3) {
                $fBin = (Get-ItemProperty -Path $pwrParams -Name 'FanCustomCurve' -ErrorAction SilentlyContinue).FanCustomCurve
                $fSt = "$DataDir\dashboard\power-state.json"
                $cT = $null; $cD = $null
                if (Test-Path -LiteralPath $fSt) {
                    try {
                        $j = Get-Content -LiteralPath $fSt -Raw -ErrorAction Stop | ConvertFrom-Json
                        if ($j.customTemps -and $j.customDuties -and @($j.customTemps).Count -ge 2) {
                            $cT = @($j.customTemps | ForEach-Object { [int]$_ })
                            $cD = @($j.customDuties | ForEach-Object { [int]$_ })
                        }
                    } catch { }
                }
                if (-not $cT -and $fBin -and $fBin.Length -eq 16) {
                    $cT = @(0..7 | ForEach-Object { [int]$fBin[$_] })
                    $cD = @(8..15 | ForEach-Object { [int]$fBin[$_] })
                }
                if ($cT -and $cD -and $cT.Count -ge 2) {
                    $bkM = [Math]::Max(10, [Math]::Min(60, [int]$cD[0]))
                    $tc0 = [int]$cT[0]
                    if ([double]$cD[0] -lt 32.0) {
                        $hit32 = $false
                        for ($fi = 0; $fi -lt ($cT.Count - 1); $fi++) {
                            if ([double]$cD[$fi + 1] -ge 32.0) {
                                $d0 = [double]$cD[$fi]; $d1 = [double]$cD[$fi + 1]
                                $ff = if ($d1 -gt $d0) { [Math]::Max(0.0, [Math]::Min(1.0, (32.0 - $d0) / ($d1 - $d0))) } else { 0.0 }
                                $tc0 = [int][Math]::Round([double]$cT[$fi] + $ff * ([double]$cT[$fi + 1] - [double]$cT[$fi]))
                                $hit32 = $true; break
                            }
                        }
                        if (-not $hit32) { $tc0 = [int]$cT[$cT.Count - 1] }
                    }
                    $bkT = [Math]::Max(50, [Math]::Min(85, $tc0))
                    $uT = $bkT; $uM = $bkM
                }
            }
            New-ItemProperty -Path $pwrParams -Name 'FanBackupTargetC' -PropertyType DWord -Value $bkT -Force | Out-Null
            New-ItemProperty -Path $pwrParams -Name 'FanBackupMinPct'  -PropertyType DWord -Value $bkM -Force | Out-Null
            $tmDst = 'C:\ps5-work\ps5-thermal-manager.ps1'
            $tmSrc = Join-Path $PayloadDir 'tools\thermal\ps5-thermal-manager.ps1'
            $tmRun = if (Test-Path -LiteralPath $tmSrc) { $tmSrc } elseif (Test-Path -LiteralPath $tmDst) { $tmDst } else { '' }
            if ($tmRun) {
                try { & powershell.exe -NoProfile -ExecutionPolicy Bypass -File $tmRun -SetSetting "fantarget=$uT,fanmin=$uM" | Out-Null } catch { }
            }
            LogOk "Fan: synced system-wide backup curve (UEFI/Reboot fantarget=$uT fanmin=$uM, ps5pwr=$bkT C/$bkM%)"
        }
    } catch { LogWarn "Fan profile sync skipped: $_" }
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

Progress 62 'Updating tools and Start menu entries' 'Syncing dashboard, tools & scripts...'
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
        if (Test-Path $PwrCliSrc) {
            New-Item -ItemType Directory -Path 'C:\BC250\drivers\ps5pwr\v1.10' -Force -ErrorAction SilentlyContinue | Out-Null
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
        foreach ($tf in @('thermal-guard-v17.ps1', 'thermal-supervisor.ps1')) {
            $tsrcF = Join-Path (Join-Path $Root 'setup\payload\scripts') $tf
            if (Test-Path -LiteralPath $tsrcF) { Copy-Item -LiteralPath $tsrcF -Destination "C:\ps5-work\$tf" -Force -ErrorAction SilentlyContinue }
        }
        if ($tmTask) {
            try {
                $tBoot = New-ScheduledTaskTrigger -AtStartup; $tBoot.Delay = 'PT5S'
                $tLogon = New-ScheduledTaskTrigger -AtLogOn
                Set-ScheduledTask -TaskName 'PSW-ThermalManager' -Trigger @($tBoot, $tLogon) -ErrorAction SilentlyContinue | Out-Null
            } catch { }
            Start-ScheduledTask -TaskName 'PSW-ThermalManager' -ErrorAction SilentlyContinue
        }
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
        try {
            $bthSvc = Get-Service -Name 'bthserv' -ErrorAction SilentlyContinue
            if ($bthSvc) {
                if ($bthSvc.StartType -eq 'Disabled' -or ((Test-Path $BtSrc) -and $bthSvc.StartType -ne 'Automatic')) {
                    Set-Service -Name 'bthserv' -StartupType Automatic -ErrorAction SilentlyContinue
                }
                if ($bthSvc.Status -ne 'Running') { Start-Service -Name 'bthserv' -ErrorAction SilentlyContinue }
            }
        } catch { }
        if (Test-Path $BtSrc) {
            Copy-Item -Path $BtSrc -Destination 'C:\ps5-work\PSWBluetoothSync.ps1' -Force
            try {
                $tBt = New-ScheduledTaskTrigger -AtStartup
                $bta = New-ScheduledTaskAction -Execute 'powershell.exe' -Argument '-NoProfile -ExecutionPolicy Bypass -WindowStyle Hidden -File C:\ps5-work\PSWBluetoothSync.ps1'
                $btp = New-ScheduledTaskPrincipal -UserId 'SYSTEM' -LogonType ServiceAccount -RunLevel Highest
                $bts = New-ScheduledTaskSettingsSet -ExecutionTimeLimit (New-TimeSpan -Minutes 2) -MultipleInstances IgnoreNew -AllowStartIfOnBatteries -DontStopIfGoingOnBatteries
                Register-ScheduledTask -TaskName 'PSW-BluetoothSync' -Action $bta -Trigger $tBt -Principal $btp -Settings $bts -Force -ErrorAction Stop | Out-Null
            } catch { }
        }
        try {
            $t1 = New-ScheduledTaskTrigger -AtLogOn; $t1.Delay = 'PT20S'
            $t2 = New-ScheduledTaskTrigger -AtStartup; $t2.Delay = 'PT5S'
            $ba = New-ScheduledTaskAction -Execute 'powershell.exe' -Argument '-NoProfile -ExecutionPolicy Bypass -WindowStyle Hidden -File C:\ps5-work\ps5-postboot.ps1'
            $bp = New-ScheduledTaskPrincipal -UserId 'SYSTEM' -LogonType ServiceAccount -RunLevel Highest
            $bs = New-ScheduledTaskSettingsSet -ExecutionTimeLimit (New-TimeSpan -Minutes 5) -MultipleInstances IgnoreNew -AllowStartIfOnBatteries -DontStopIfGoingOnBatteries
            Register-ScheduledTask -TaskName 'PSW-BootConfirm' -Action $ba -Trigger @($t1, $t2) -Principal $bp -Settings $bs -Force -ErrorAction Stop | Out-Null
        } catch { }
        LogOk 'Boot confirmation & Bluetooth sync scripts updated'
    } catch { LogWarn "Could not update the boot confirmation script: $_" }
}

# 5b. v1.0.5: support tool C:\PSWloader\selfcheck (PSWSelfCheck.cmd -> one zip with every log in ...\results)
$SelfSrc = Join-Path $ToolsSrc 'selfcheck'
if (Test-Path $SelfSrc) {
    try {
        try { Stop-ScheduledTask -TaskName 'PSWloader Heartbeat' -ErrorAction SilentlyContinue } catch { }
        New-Item -ItemType Directory -Path 'C:\PSWloader\selfcheck\results' -Force | Out-Null
        Copy-Item -Path (Join-Path $SelfSrc '*') -Destination 'C:\PSWloader\selfcheck' -Force
        LogOk "Installed the support tool to C:\PSWloader\selfcheck"
        if (Test-Path 'C:\PSWloader\selfcheck\PSWWatch.ps1') {   # background log (C:\PSWloader\logs\watch), at startup and every 10 minutes
            $wa = New-ScheduledTaskAction -Execute "$env:SystemRoot\System32\WindowsPowerShell\v1.0\powershell.exe" `
                -Argument '-NoProfile -NonInteractive -ExecutionPolicy Bypass -WindowStyle Hidden -File "C:\PSWloader\selfcheck\PSWWatch.ps1"'
            $wt = @((New-ScheduledTaskTrigger -AtStartup), (New-ScheduledTaskTrigger -Once -At (Get-Date) -RepetitionInterval (New-TimeSpan -Minutes 10)))
            $wp = New-ScheduledTaskPrincipal -UserId 'SYSTEM' -LogonType ServiceAccount -RunLevel Highest
            $ws = New-ScheduledTaskSettingsSet -ExecutionTimeLimit (New-TimeSpan -Minutes 5) -MultipleInstances IgnoreNew -AllowStartIfOnBatteries -DontStopIfGoingOnBatteries -StartWhenAvailable
            Register-ScheduledTask -TaskName 'PSWloader Watch' -Action $wa -Trigger $wt -Principal $wp -Settings $ws -Force -ErrorAction Stop | Out-Null
            LogOk "Background log task 'PSWloader Watch' registered (every 10 min, C:\PSWloader\logs\watch)"
        }
        if (Test-Path 'C:\PSWloader\selfcheck\PSWDiagUpload.ps1') {
            try {
                $diagId = (& "$env:SystemRoot\System32\WindowsPowerShell\v1.0\powershell.exe" -NoProfile -NonInteractive -ExecutionPolicy Bypass -File 'C:\PSWloader\selfcheck\PSWDiagUpload.ps1' -InitIdOnly 2>$null | Select-Object -Last 1)
                if ($diagId) { LogOk "Diagnostics settings initialized (confirmed ID: $diagId)" }
                else { LogOk "Diagnostics settings initialized (ID will be assigned on first confirmed upload)" }
            } catch { LogWarn "Could not initialize diagnostics settings: $_" }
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

# 5g2. v1.4: ensure shared HKLM:\SOFTWARE\PSWloader\Controller key is writable by Users immediately (before first reboot)
try {
    $ctrlLm = 'HKLM:\SOFTWARE\PSWloader\Controller'
    if (-not (Test-Path -LiteralPath $ctrlLm)) { New-Item -Path $ctrlLm -Force | Out-Null }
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
} catch { LogWarn "Controller shared registry ACL: $_" }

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
    if (Test-CancelRequested) { Invoke-UpdateRollback 'Cancelled before PSWSetup components' }
    Progress 66 'Bringing all PSWloader components up to date' 'Starting component reconciliation...'
    LogInfo "Running PSWSetup components from $SetupRoot ..."
    try {
        $comps = 'Boot,SelfCheck,PowerButton,Cmos,Tpm,NetMsi,UsbMsi,Names,System,PowerPlan,Thermal,Tasks,Watermark,BootMenu,Dashboard,Signing'
        $setupLog = Join-Path $UpdateLogDir 'PSWSetup-update.log'
        $setupDetail = Join-Path $UpdateLogDir 'setup-detail.json'
        Remove-Item -LiteralPath $setupDetail -Force -ErrorAction SilentlyContinue
        $spArgs = "-NoProfile -NonInteractive -ExecutionPolicy Bypass -File `"$SetupEngine`" -Mode Install -Root `"$SetupRoot`" -Components $comps -NoRestart -NoSystemHop -Quiet -SkipUnblock -SkipPkgAclReset -LogPath `"$setupLog`" -DetailFile `"$setupDetail`" -CancelFile `"$CancelFile`" -PctStart 66 -PctEnd 90"
        $sp = Start-Process -FilePath "$env:SystemRoot\System32\WindowsPowerShell\v1.0\powershell.exe" -PassThru -WindowStyle Hidden -ArgumentList $spArgs
        $null = $sp.Handle
        $setupSw = [Diagnostics.Stopwatch]::StartNew()
        $lastBeat = [datetime]::UtcNow
        $lastLogSize = if (Test-Path -LiteralPath $setupLog) { (Get-Item -LiteralPath $setupLog).Length } else { 0 }
        $stallTimedOut = $false
        $stallLimitSec = if ($script:SlowDisk) { 300 } else { 180 }
        $hardCapSec = 900
        while (-not $sp.WaitForExit(500)) {
            if (Test-CancelRequested) {
                LogWarn 'Cancel requested during PSWSetup components - stopping process tree...'
                Stop-ProcessTree $sp
                Invoke-UpdateRollback 'Cancelled during PSWSetup components'
            }
            # Mirror live PSWSetup sub-step & dynamic percent into updater detail & progress.txt
            if (Test-Path -LiteralPath $setupDetail) {
                try {
                    $sdRaw = Get-Content -LiteralPath $setupDetail -Raw -Encoding UTF8 -ErrorAction Stop
                    $sd = $sdRaw | ConvertFrom-Json -ErrorAction Stop
                    $lastBeat = [datetime]::UtcNow
                    if ($sd.slowDisk -and -not $script:SlowDisk) {
                        $script:SlowDisk = $true
                        $script:SlowReason = [string]$sd.slowReason
                        $stallLimitSec = 300
                    }
                    $sdPct = if ($sd.percent) { [int]$sd.percent } else { $script:LastPct }
                    $sdStep = if ($sd.step) { [string]$sd.step } else { 'Bringing all PSWloader components up to date' }
                    $sdDet = [string]$sd.detail
                    if ($sdPct -gt $script:LastPct -and $sdPct -le 90) {
                        Write-ProgressDetail $sdPct $sdStep $sdDet 'installing' $true
                    } elseif ($sdDet) {
                        Write-ProgressDetail $script:LastPct $script:LastStepText $sdDet 'installing' $true
                    }
                } catch { }
            }
            $curLogSize = if (Test-Path -LiteralPath $setupLog) { (Get-Item -LiteralPath $setupLog -ErrorAction SilentlyContinue).Length } else { 0 }
            if ($curLogSize -gt $lastLogSize) { $lastLogSize = $curLogSize; $lastBeat = [datetime]::UtcNow }
            $idleSec = ([datetime]::UtcNow - $lastBeat).TotalSeconds
            if ($idleSec -ge 20 -and -not $script:SlowDisk) {
                $script:SlowDisk = $true
                $script:SlowReason = "A component is taking longer than expected ($([int]$idleSec)s) - waiting safely"
                $stallLimitSec = 300
                LogInfo "  $($script:SlowReason)"
            }
            if ($idleSec -ge $stallLimitSec -or $setupSw.Elapsed.TotalSeconds -ge $hardCapSec) {
                $stallTimedOut = $true
                $tail = try { (Get-Content -LiteralPath $setupLog -Tail 3 -ErrorAction SilentlyContinue) -join ' | ' } catch { '' }
                Stop-ProcessTree $sp
                LogWarn "PSWSetup components stopped (idle=$([int]$idleSec)s, total=$([int]$setupSw.Elapsed.TotalSeconds)s). Last log: $tail"
                break
            }
        }
        Remove-Item -LiteralPath $setupDetail -Force -ErrorAction SilentlyContinue
        if (-not $stallTimedOut) {
            if ($sp.ExitCode -eq 4) { Invoke-UpdateRollback 'Cancelled during PSWSetup components' }
            elseif ($sp.ExitCode -in 0, 3010) { LogOk "PSWSetup components up to date (exit $($sp.ExitCode), $([int]$setupSw.Elapsed.TotalSeconds)s)" }
            else {   # v1.3.1: name the components that failed (setup-result.json), not only the exit code
                $failed = ''
                try { $sr = Get-Content -LiteralPath "$DataDir\setup-result.json" -Raw -ErrorAction Stop | ConvertFrom-Json
                      if ($sr.failed) { $failed = ' (' + ((@($sr.failed.PSObject.Properties) | ForEach-Object { "$($_.Name): $($_.Value)" }) -join '; ') + ')' } } catch { }
                LogWarn "PSWSetup components finished with exit $($sp.ExitCode)$failed - see $setupLog" }
        }
        try {
            $ctrlExe = "$env:ProgramFiles\PSWloader\PSWController.exe"
            $hasDesk = @(Get-Process explorer -ErrorAction SilentlyContinue).Count -gt 0
            $extMapper = @(Get-Process DS4Windows, DualSenseX, DSX, reWASD -ErrorAction SilentlyContinue).Count -gt 0
            $ctrlTask = Get-ScheduledTask -TaskName 'PSWloader Controller' -ErrorAction SilentlyContinue
            $ctrlDisabled = [bool]($ctrlTask -and $ctrlTask.State -eq 'Disabled')
            foreach ($saKey in @('HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Explorer\StartupApproved\Run', 'HKCU:\SOFTWARE\Microsoft\Windows\CurrentVersion\Explorer\StartupApproved\Run')) {
                try {
                    $saBytes = (Get-ItemProperty -LiteralPath $saKey -Name 'PSWloader Controller' -ErrorAction SilentlyContinue).'PSWloader Controller'
                    if ($saBytes -is [byte[]] -and $saBytes.Length -gt 0 -and (($saBytes[0] -band 1) -eq 1)) { $ctrlDisabled = $true }
                } catch { }
            }
            if ($hasDesk -and -not $extMapper -and -not $ctrlDisabled -and (Test-Path -LiteralPath $ctrlExe) -and -not (Get-Process PSWController -ErrorAction SilentlyContinue)) {
                if ($ctrlTask) {
                    Start-ScheduledTask -TaskName 'PSWloader Controller' -ErrorAction Stop
                    LogOk 'Started PSWController daemon in the current session'
                } elseif ([Security.Principal.WindowsIdentity]::GetCurrent().User.Value -ne 'S-1-5-18') {
                    Start-Process -FilePath $ctrlExe -WindowStyle Hidden | Out-Null
                    LogOk 'Started PSWController daemon in the current session'
                }
            }
        } catch { LogWarn "PSWController restart skipped: $_" }
        try {
            $hbDst = "$env:ProgramFiles\PSWloader\PSWDiagUpload.ps1"
            if (-not (Test-Path -LiteralPath $hbDst) -and (Test-Path -LiteralPath 'C:\PSWloader\selfcheck\PSWDiagUpload.ps1')) {
                $hbDst = 'C:\PSWloader\selfcheck\PSWDiagUpload.ps1'
            }
            if (Test-Path -LiteralPath $hbDst) {
                $hbPs = "$env:SystemRoot\System32\WindowsPowerShell\v1.0\powershell.exe"
                $hbBoot = New-ScheduledTaskTrigger -AtStartup; $hbBoot.Delay = 'PT20S'
                $hbTrg = @($hbBoot, (New-ScheduledTaskTrigger -Once -At (Get-Date).Date -RepetitionInterval (New-TimeSpan -Minutes 10)))
                $hbAct = New-ScheduledTaskAction -Execute $hbPs -Argument "-NoProfile -NonInteractive -ExecutionPolicy Bypass -WindowStyle Hidden -File `"$hbDst`" -HeartbeatDaemon"
                $hbPrn = New-ScheduledTaskPrincipal -UserId 'SYSTEM' -LogonType ServiceAccount -RunLevel Highest
                $hbSet = New-ScheduledTaskSettingsSet -ExecutionTimeLimit ([TimeSpan]::Zero) -MultipleInstances IgnoreNew -AllowStartIfOnBatteries -DontStopIfGoingOnBatteries -StartWhenAvailable -RestartInterval (New-TimeSpan -Minutes 1) -RestartCount 999
                Register-ScheduledTask -TaskName 'PSWloader Heartbeat' -Action $hbAct -Trigger $hbTrg -Principal $hbPrn -Settings $hbSet -Force -ErrorAction Stop | Out-Null
                try {
                    $svcHb = New-Object -ComObject Schedule.Service; $svcHb.Connect()
                    $tHb = $svcHb.GetFolder('\').GetTask('PSWloader Heartbeat'); $sdHb = $tHb.GetSecurityDescriptor(4)
                    if ($sdHb -notmatch '\(A;;[^;]*;;;AU\)') { $tHb.SetSecurityDescriptor($sdHb + '(A;;GRGX;;;AU)', 0) }
                } catch { }
                Start-ScheduledTask -TaskName 'PSWloader Heartbeat' -ErrorAction SilentlyContinue
                LogOk "Background 60s heartbeat daemon 'PSWloader Heartbeat' registered & started"
            }
        } catch { LogWarn "PSWloader Heartbeat registration skipped: $_" }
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
        else {
            try {
                # v1.4.12: hard 30 s timeout on Export-StartLayout so Start pins can never stall the updater
                $pinP = Start-Process -FilePath "$env:SystemRoot\System32\WindowsPowerShell\v1.0\powershell.exe" -ArgumentList "-NoProfile -NonInteractive -ExecutionPolicy Bypass -File `"$spDst`"" -PassThru -WindowStyle Hidden
                if (-not $pinP.WaitForExit(30000)) { Stop-ProcessTree $pinP; LogWarn 'Start pins timed out after 30 s - continues at next sign-in' }
                else { LogInfo "Start pins: $((Get-Content "$env:ProgramData\PSWloader\startpins.log" -ErrorAction SilentlyContinue | Select-Object -Last 1))" }
                Get-Process -Name StartMenuExperienceHost -ErrorAction SilentlyContinue | Stop-Process -Force -ErrorAction SilentlyContinue
            } catch { }
        }
        LogOk 'Start menu: PSWloader Dashboard pinned (at the latest after the restart)'
    }
} catch { LogWarn "Start menu pin: $_" }

if (Test-CancelRequested) { Invoke-UpdateRollback 'Cancelled before firmware update' }
Progress 90 'Updating the PSWloader firmware' 'Checking mounted EFI partitions...'
# 6. Optional: update UEFI payload on any mounted PSWloader ESP / USB \PSW\ directory
LogInfo "Step 5/5: Checking for mounted PSWloader firmware directory (\PSW\)..."
$FwSrc = Join-Path $PayloadDir 'firmware'
if (Test-Path $FwSrc) {
    $updatedFw = 0
    $drives = Get-PSDrive -PSProvider FileSystem -ErrorAction SilentlyContinue
    foreach ($d in $drives) {
        $pswDir = Join-Path $d.Root 'PSW'
        if (Test-Path (Join-Path $pswDir 'pswloader-upl.bin')) {
            if (Test-CancelRequested) { Invoke-UpdateRollback 'Cancelled during firmware update' }
            try {
                foreach ($fn in @('pswloader-upl.bin', 'pswloader-kernel.bin')) {
                    $sf = Join-Path $FwSrc $fn
                    if (Test-Path $sf) {
                        $df = Join-Path $pswDir $fn
                        $dfExisted = Test-Path -LiteralPath $df
                        if ($dfExisted) {
                            $drvTag = ($d.Name -replace '[^A-Za-z0-9]', '')
                            $fwBk = Join-Path $script:BackupDir "usb-fw-$drvTag-$fn"
                            Copy-Item -LiteralPath $df -Destination $fwBk -Force -ErrorAction SilentlyContinue
                            $script:EspFwBackups.Add([pscustomobject]@{ Target = $df; Backup = $fwBk; CreatedNew = $false; Disk = $null; Part = $null; RelPath = '' })
                        } else {
                            $script:EspFwBackups.Add([pscustomobject]@{ Target = $df; Backup = ''; CreatedNew = $true; Disk = $null; Part = $null; RelPath = '' })
                        }
                        Copy-Item -Path $sf -Destination $df -Force
                    }
                }
                $updatedFw++
                LogOk "Updated PSWloader firmware files in $pswDir"
            } catch {
                LogWarn "Could not update firmware in $pswDir : $_"
            }
        }
        foreach ($vRel in @('PSWloader\viola', 'PSW\lib\firmware\amdgpu')) {
            $vDir = Join-Path $d.Root $vRel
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
                        if ($vSynced -gt 0) { LogOk "PS5 Pro Viola GPU firmware: synced $vSynced/8 viola_*.bin into $drvDir (from $vDir)" }
                    }
                } catch {
                    LogWarn "Could not sync Viola GPU firmware from $vDir : $_"
                }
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
    $osDisk = try { (Get-Partition -DriveLetter ($env:SystemDrive.TrimEnd(':')) -ErrorAction Stop).DiskNumber } catch { $null }
    try {
        if (-not $esps.Count) { LogWarn "No PSWloader EFI partition reachable - the firmware update needs the new PSWloader.elf" }
        foreach ($esp in $esps) {
            $where = "disk $($esp.Disk) partition $($esp.Part)"
            try {
                $espVerDir = "$($esp.Root)\PSWloader"
                [void][IO.Directory]::CreateDirectory($espVerDir)
                if ($TargetVersion -and $TargetVersion -ne 'unknown') {
                    Set-Content -LiteralPath "$espVerDir\version.txt" -Value $TargetVersion -Encoding ASCII -NoNewline
                }
                foreach ($staleFlag in @('installing.flag', 'stage2-cks-try.flag', 'stage2-done.flag', 'stage2-1cpu-tries.txt')) {
                    $sfPath = Join-Path $espVerDir $staleFlag
                    if (Test-Path -LiteralPath $sfPath) {
                        Remove-Item -LiteralPath $sfPath -Force -ErrorAction SilentlyContinue
                        LogOk "Removed stale Stage-2 flag $staleFlag on EFI partition ($where)"
                    }
                }
                $espViolaDir = Join-Path $espVerDir 'viola'
                $vFilesEsp = @('viola_ce.bin','viola_me.bin','viola_mec.bin','viola_mec2.bin','viola_pfp.bin','viola_rlc.bin','viola_sdma.bin','viola_sdma1.bin')
                if (@($vFilesEsp | Where-Object { (Test-Path -LiteralPath (Join-Path $espViolaDir $_)) -and (Get-Item -LiteralPath (Join-Path $espViolaDir $_)).Length -gt 0 }).Count -eq 8) {
                    $drvDir = Join-Path $env:SystemRoot 'System32\drivers'
                    $vEspSynced = 0
                    foreach ($vf in $vFilesEsp) {
                        $src = Join-Path $espViolaDir $vf; $dst = Join-Path $drvDir $vf
                        if (-not (Test-Path -LiteralPath $dst) -or (Get-FileHash -LiteralPath $src -Algorithm SHA256).Hash -ne (Get-FileHash -LiteralPath $dst -Algorithm SHA256).Hash) {
                            Copy-Item -LiteralPath $src -Destination "$dst.new" -Force
                            Move-Item -LiteralPath "$dst.new" -Destination $dst -Force
                            $vEspSynced++
                        }
                    }
                    if ($vEspSynced -gt 0) { LogOk "PS5 Pro Viola GPU firmware: synced $vEspSynced/8 viola_*.bin from ESP ($where) into $drvDir" }
                }
                $fwDir = "$($esp.Root)\PSWloader\firmware"
                if (-not $espSwitchOk) {
                    if (Test-Path -LiteralPath "$fwDir\pswloader-upl.bin") {
                        Remove-Item -LiteralPath "$fwDir\pswloader-upl.bin", "$fwDir\update.txt" -Force -ErrorAction SilentlyContinue
                        LogOk "Removed the firmware file from the EFI partition ($where; the running firmware cannot start it safely)" }
                    continue
                }
                if (Test-CancelRequested) { Invoke-UpdateRollback 'Cancelled during firmware update' }
                [void][IO.Directory]::CreateDirectory($fwDir)
                $fwTarget = "$fwDir\pswloader-upl.bin"
                $fwExisted = Test-Path -LiteralPath $fwTarget
                if ($fwExisted) {
                    $fwBk = Join-Path $script:BackupDir "esp-fw-d$($esp.Disk)p$($esp.Part)-pswloader-upl.bin"
                    Copy-Item -LiteralPath $fwTarget -Destination $fwBk -Force -ErrorAction SilentlyContinue
                    $script:EspFwBackups.Add([pscustomobject]@{ Target = $fwTarget; Backup = $fwBk; CreatedNew = $false; Disk = $esp.Disk; Part = $esp.Part; RelPath = 'PSWloader\firmware\pswloader-upl.bin' })
                } else {
                    $script:EspFwBackups.Add([pscustomobject]@{ Target = $fwTarget; Backup = ''; CreatedNew = $true; Disk = $esp.Disk; Part = $esp.Part; RelPath = 'PSWloader\firmware\pswloader-upl.bin' })
                }
                if (Test-Path -LiteralPath "$fwDir\update.txt") { Remove-Item -LiteralPath "$fwDir\update.txt" -Force -ErrorAction SilentlyContinue }
                Copy-Item -LiteralPath $uplSrc -Destination "$fwDir\pswloader-upl.bin.new" -Force   # copy first, then swap: never a half file
                if ((Get-FileHash -LiteralPath "$fwDir\pswloader-upl.bin.new").Hash -ne (Get-FileHash -LiteralPath $uplSrc).Hash) { throw 'copy check failed' }
                Move-Item -LiteralPath "$fwDir\pswloader-upl.bin.new" -Destination $fwTarget -Force
                LogOk "Firmware for the next start placed on the EFI partition ($where, \PSWloader\firmware\pswloader-upl.bin)"
            } catch {
                if ($null -ne $osDisk -and $esp.Disk -ne $osDisk) {
                    LogInfo "Skipped secondary EFI partition ($where): $_"
                } else {
                    LogWarn "Could not place the firmware on the EFI partition ($where): $_"
                }
            }
        }
    } finally {
        foreach ($esp in $esps) { Dismount-PswEsp $esp }
    }
}

# v1.4.13: Ensure no OS/fixed-disk EFI System Partition is left exposed with a drive letter in Explorer (never unmount a USB installer stick)
try {
    $espTypeHide = '{c12a7328-f81f-11d2-ba4b-00a0c93ec93b}'
    $osDiskHide = try { (Get-Partition -DriveLetter $env:SystemDrive[0] -ErrorAction Stop).DiskNumber } catch { -1 }
    foreach ($epH in @(Get-Partition -ErrorAction SilentlyContinue | Where-Object { [string]$_.GptType -eq $espTypeHide -and $_.DriveLetter })) {
        $dlH = "$($epH.DriveLetter):"
        $isSafeEsp = ($epH.DiskNumber -eq $osDiskHide) -or (
            (Test-Path -LiteralPath "$dlH\EFI\Microsoft\Boot\bootmgfw.efi") -and
            -not (Test-Path -LiteralPath "$dlH\PSW\PSWSetup.ps1") -and
            -not (Test-Path -LiteralPath "$dlH\sources\install.wim") -and
            -not (Test-Path -LiteralPath "$dlH\sources\install.esd")
        )
        if (-not $isSafeEsp) { continue }
        try {
            Remove-PartitionAccessPath -DiskNumber $epH.DiskNumber -PartitionNumber $epH.PartitionNumber -AccessPath "$dlH\" -ErrorAction Stop
        } catch {
            & mountvol.exe $dlH /D 2>$null | Out-Null
        }
        LogOk "Boot: hid exposed EFI System Partition drive letter $dlH"
    }
} catch { }

Progress 95 'Setting up the update check' 'Finalizing update check and optimizations...'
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

# rev1: roll back what v1.3.4-beta-r10/-r11 changed and r9 (the base of rev1) never manages. Runs only on an update FROM r10/r11
# and only touches a value while it still holds exactly what r10/r11 wrote (a user's own later choice stays). Runs before the RAM
# block below, which then applies the r9 settings on top. The r10 WinPE USB boot-start values are deliberately NOT touched
# (boot-critical; a wrong Start value there is a 0x7B).
if ($PrevVersion -in @('v1.3.4-beta-r10', 'v1.3.4-beta-r11')) {
    LogInfo "Rolling back $PrevVersion RAM slimming (services, policies, per-user values) to the r9 behaviour"
    $rbCount = 0
    try {
        $svcRoot = 'HKLM:\SYSTEM\CurrentControlSet\Services'
        # Windows defaults of the services r10/r11 disabled (4) or set to manual (3) and r9 leaves alone
        $rbSvc = [ordered]@{
            DusmSvc = @(4, 2); CDPSvc = @(4, 2); CDPUserSvc = @(4, 2); OneSyncSvc = @(4, 2)
            wisvc = @(4, 3); SensorDataService = @(4, 3); SensorService = @(4, 3); SensrSvc = @(4, 3); TroubleshootingSvc = @(4, 3)
            SSDPSRV = @(4, 3); lmhosts = @(4, 3); dcsvc = @(4, 3); wmiApSrv = @(4, 3); DisplayEnhancementService = @(4, 3)
            cbdhsvc = @(4, 3); webthreatdefusersvc = @(4, 3); PimIndexMaintenanceSvc = @(4, 3); UnistoreSvc = @(4, 3); UserDataSvc = @(4, 3)
            BcastDVRUserService = @(4, 3); PrintWorkflowUserSvc = @(4, 3)
            WpnService = @(3, 2); WpnUserService = @(3, 2); ShellHWDetection = @(3, 2); LanmanServer = @(3, 2); UsoSvc = @(3, 2)
        }
        $allSvc = @(Get-ChildItem $svcRoot -ErrorAction SilentlyContinue)
        foreach ($name in $rbSvc.Keys) {
            $was = $rbSvc[$name][0]; $def = $rbSvc[$name][1]
            foreach ($k in @($allSvc | Where-Object { $_.PSChildName -eq $name -or $_.PSChildName -like "${name}_*" })) {
                $cur = (Get-ItemProperty -Path $k.PSPath -Name Start -ErrorAction SilentlyContinue).Start
                if ($null -ne $cur -and [int]$cur -eq $was) {
                    Set-ItemProperty -Path $k.PSPath -Name Start -Value $def -Type DWord -ErrorAction SilentlyContinue
                    $rbCount++
                }
            }
        }
        # Prefetcher (r10/r11: 0 = off, Windows default 3) and the obsolete EnableSuperfetch=0
        $pf = 'HKLM:\SYSTEM\CurrentControlSet\Control\Session Manager\Memory Management\PrefetchParameters'
        if ((Get-ItemProperty -Path $pf -Name EnablePrefetcher -ErrorAction SilentlyContinue).EnablePrefetcher -eq 0) { Set-ItemProperty -Path $pf -Name EnablePrefetcher -Value 3 -Type DWord -ErrorAction SilentlyContinue; $rbCount++ }
        if ((Get-ItemProperty -Path $pf -Name EnableSuperfetch -ErrorAction SilentlyContinue).EnableSuperfetch -eq 0) { Remove-ItemProperty -Path $pf -Name EnableSuperfetch -ErrorAction SilentlyContinue; $rbCount++ }
        # Machine policies r10/r11 added that break background apps, OneDrive, and cross-device features
        foreach ($pv in @(
            @('HKLM:\SOFTWARE\Policies\Microsoft\Windows\AppPrivacy', 'LetAppsRunInBackground', 2),
            @('HKLM:\SOFTWARE\Policies\Microsoft\Windows\OneDrive', 'DisableFileSyncNGSC', 1),
            @('HKLM:\SOFTWARE\Policies\Microsoft\Windows\System', 'EnableCdp', 0),
            @('HKLM:\SOFTWARE\Policies\Microsoft\Windows\System', 'EnableCrossDeviceResume', 0)
        )) {
            $cur = (Get-ItemProperty -Path $pv[0] -Name $pv[1] -ErrorAction SilentlyContinue).($pv[1])
            if ($null -ne $cur -and [int]$cur -eq $pv[2]) { Remove-ItemProperty -Path $pv[0] -Name $pv[1] -ErrorAction SilentlyContinue; $rbCount++ }
        }
        # Per-user values (every loaded profile + the default profile for new accounts)
        $rbRoots = New-Object System.Collections.Generic.List[string]
        foreach ($uKey in (Get-ChildItem 'Registry::HKEY_USERS' -ErrorAction SilentlyContinue)) {
            if ($uKey.PSChildName -match '^S-1-5-21-[0-9-]+$' -or $uKey.PSChildName -eq '.DEFAULT') { $rbRoots.Add("Registry::$($uKey.Name)") }
        }
        $defDat = "$env:SystemDrive\Users\Default\NTUSER.DAT"; $defLoaded = $false
        if (Test-Path -LiteralPath $defDat) {
            & reg.exe load 'HKU\PSW_RB_DEFUSER' "$defDat" 2>$null | Out-Null
            if ($LASTEXITCODE -eq 0) { $defLoaded = $true; $rbRoots.Add('Registry::HKEY_USERS\PSW_RB_DEFUSER') }
        }
        try {
            foreach ($uRoot in $rbRoots) {
                foreach ($uv in @(
                    @('Control Panel\Desktop', 'AutoEndTasks', '1'),
                    @('Control Panel\Desktop', 'HungAppTimeout', '2000'),
                    @('Control Panel\Desktop', 'WaitToKillAppTimeout', '3000'),
                    @('Software\Microsoft\Windows\CurrentVersion\BackgroundAccessApplications', 'GlobalUserDisabled', '1'),
                    @('Software\Microsoft\Windows\CurrentVersion\CrossDeviceResume\Configuration', 'IsResumeAllowed', '0')
                )) {
                    $p = "$uRoot\$($uv[0])"
                    $cur = (Get-ItemProperty -Path $p -Name $uv[1] -ErrorAction SilentlyContinue).($uv[1])
                    if ($null -ne $cur -and [string]$cur -eq $uv[2]) { Remove-ItemProperty -Path $p -Name $uv[1] -ErrorAction SilentlyContinue; $rbCount++ }
                }
            }
        } finally {
            if ($defLoaded) { [GC]::Collect(); [GC]::WaitForPendingFinalizers(); & reg.exe unload 'HKU\PSW_RB_DEFUSER' 2>$null | Out-Null }
        }
        # Defender cloud protection (r10/r11: MAPS off, never send samples) back to the Windows defaults
        try {
            $mp = Get-MpPreference -ErrorAction Stop
            if ([int]$mp.MAPSReporting -eq 0) { Set-MpPreference -MAPSReporting 2 -ErrorAction SilentlyContinue; $rbCount++ }
            if ([int]$mp.SubmitSamplesConsent -eq 2) { Set-MpPreference -SubmitSamplesConsent 1 -ErrorAction SilentlyContinue; $rbCount++ }
        } catch { }
        # r10 allowed all 40 GPU units in Efficiency; r9 runs Efficiency with the 36 base units (CuMode 24, from the next start)
        $rbPreset = ''
        try { $rbPreset = [string](Get-Content 'C:\ProgramData\PSWloader\dashboard\power-state.json' -Raw -ErrorAction Stop | ConvertFrom-Json).powerPreset } catch { }
        if (-not $rbPreset -and (Test-Path 'C:\ps5-work\thermal-manager.jsonl')) {
            try {
                $pl = @(Select-String -Path 'C:\ps5-work\thermal-manager.jsonl' -Pattern '"event":"preset"' -SimpleMatch -ErrorAction Stop) | Select-Object -Last 1
                if ($pl) { $rbPreset = [string]($pl.Line | ConvertFrom-Json).preset }
            } catch { }
        }
        if ($rbPreset -eq 'efficiency') {
            $sv2 = 'HKLM:\SYSTEM\CurrentControlSet\Services\bc250kmd\SharedState\StateV2'
            $act = [string](Get-ItemProperty -Path $sv2 -Name Active -ErrorAction SilentlyContinue).Active
            $cuKey = $(if ($act -and (Test-Path "$sv2\Generations\$act\Data")) { "$sv2\Generations\$act\Data" } else { 'HKLM:\SYSTEM\CurrentControlSet\Services\bc250kmd\Parameters' })
            if ((Get-ItemProperty -Path $cuKey -Name CuMode -ErrorAction SilentlyContinue).CuMode -eq 40) { Set-ItemProperty -Path $cuKey -Name CuMode -Value 24 -Type DWord -ErrorAction SilentlyContinue; $rbCount++ }
        }
        LogOk "$PrevVersion rollback: $rbCount value(s) restored"
    } catch { LogWarn "$PrevVersion rollback incomplete: $_" }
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
    if ((Get-ItemProperty -Path 'HKLM:\SOFTWARE\Policies\Microsoft\Edge' -Name HardwareAccelerationModeEnabled -ErrorAction SilentlyContinue).HardwareAccelerationModeEnabled -eq 0) {
        Remove-ItemProperty -Path 'HKLM:\SOFTWARE\Policies\Microsoft\Edge' -Name HardwareAccelerationModeEnabled -ErrorAction SilentlyContinue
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
    & sc.exe stop SysMain 2>$null | Out-Null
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
            if ($sv.Status -eq 'Running') { & sc.exe stop $svcName 2>$null | Out-Null }   # rev1: non-blocking
            Set-Service -Name $svcName -StartupType Disabled -ErrorAction SilentlyContinue
        }
    }
    Set-Service -Name 'Spooler' -StartupType Manual -ErrorAction SilentlyContinue
    & sc.exe stop Spooler 2>$null | Out-Null   # rev1: non-blocking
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
    $bloatApps = @('MicrosoftWindows.Client.WebExperience','Microsoft.BingSearch','Microsoft.BingNews','Microsoft.BingWeather','Microsoft.StartExperiencesApp','Microsoft.Copilot','Microsoft.549981C3F5F10','Microsoft.GetHelp','Microsoft.Getstarted','Microsoft.MicrosoftSolitaireCollection','Microsoft.People','Microsoft.WindowsFeedbackHub','Clipchamp.Clipchamp','Microsoft.Clipchamp','Microsoft.Todos','Microsoft.PowerAutomateDesktop','MSTeams','Microsoft.OutlookForWindows','Microsoft.Windows.DevHome','Microsoft.MicrosoftOfficeHub','Microsoft.SkypeApp')
    try {
        foreach ($pkg in @(Get-AppxPackage -AllUsers -ErrorAction SilentlyContinue | Where-Object { $bloatApps -contains $_.Name })) {
            Remove-AppxPackage -Package $pkg.PackageFullName -AllUsers -ErrorAction SilentlyContinue
        }
        $prov = @(Get-AppxProvisionedPackage -Online -ErrorAction SilentlyContinue | Where-Object { $bloatApps -contains $_.DisplayName })
        foreach ($pp in $prov) {
            Remove-AppxProvisionedPackage -Online -PackageName $pp.PackageName -ErrorAction SilentlyContinue | Out-Null
        }
    } catch { }
    $ramUserRoots = New-Object System.Collections.Generic.List[string]
    foreach ($uKey in (Get-ChildItem 'Registry::HKEY_USERS' -ErrorAction SilentlyContinue)) {
        if ($uKey.PSChildName -match '^S-1-5-21-' -and $uKey.PSChildName -notlike '*_Classes') { $ramUserRoots.Add("Registry::$($uKey.Name)") }
    }
    $offlineHives = New-Object System.Collections.Generic.List[string]
    foreach ($uDir in (Get-ChildItem "$env:SystemDrive\Users" -Directory -ErrorAction SilentlyContinue)) {
        if ($uDir.Name -in @('Default','Public','All Users','Default User')) { continue }
        $nt = Join-Path $uDir.FullName 'NTUSER.DAT'
        if (Test-Path -LiteralPath $nt) {
            $hName = "PSW_USR_$($offlineHives.Count)"
            & reg.exe load "HKU\$hName" "$nt" 2>$null | Out-Null
            if ($LASTEXITCODE -eq 0) { $offlineHives.Add($hName); $ramUserRoots.Add("Registry::HKEY_USERS\$hName") }
        }
    }
    $defDat = "$env:SystemDrive\Users\Default\NTUSER.DAT"; $defLoaded = $false
    if (Test-Path -LiteralPath $defDat) {
        & reg.exe load 'HKU\PSW_DEFUSER' "$defDat" 2>$null | Out-Null
        if ($LASTEXITCODE -eq 0) { $defLoaded = $true; $ramUserRoots.Add('Registry::HKEY_USERS\PSW_DEFUSER') }
    }
    try {
        foreach ($uRoot in ($ramUserRoots | Select-Object -Unique)) {
            $hasOdAccount = $false
            foreach ($odAcc in (Get-ChildItem "$uRoot\Software\Microsoft\OneDrive\Accounts" -ErrorAction SilentlyContinue)) {
                $odProps = Get-ItemProperty -Path $odAcc.PSPath -ErrorAction SilentlyContinue
                if ($odProps -and (($odProps.UserEmail -and [string]$odProps.UserEmail -ne '') -or ($odProps.UserFolder -and [string]$odProps.UserFolder -ne ''))) {
                    $hasOdAccount = $true; break
                }
            }
            if (-not $hasOdAccount) {
                if ($uRoot -match 'HKEY_USERS\\(S-1-5-21-[0-9-]+)$') {
                    $uSid = $Matches[1]
                    foreach ($odProc in @(Get-CimInstance Win32_Process -Filter "Name='OneDrive.exe'" -ErrorAction SilentlyContinue)) {
                        try {
                            $owner = Invoke-CimMethod -InputObject $odProc -MethodName GetOwnerSid -ErrorAction Stop
                            if ($owner.Sid -eq $uSid) { Stop-Process -Id $odProc.ProcessId -Force -ErrorAction SilentlyContinue }
                        } catch { }
                    }
                    Disable-ScheduledTask -TaskName "OneDrive Startup Task-$uSid" -ErrorAction SilentlyContinue | Out-Null
                }
                Remove-ItemProperty -Path "$uRoot\Software\Microsoft\Windows\CurrentVersion\Run" -Name 'OneDrive' -ErrorAction SilentlyContinue
                Remove-ItemProperty -Path "$uRoot\Software\Microsoft\Windows\CurrentVersion\Run" -Name 'OneDriveSetup' -ErrorAction SilentlyContinue
            }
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
                    Set-ItemProperty -Path "$uRoot\Software\Microsoft\Windows\CurrentVersion\Explorer\Advanced" -Name ListviewAlphaSelect -Value 0 -Type DWord -ErrorAction SilentlyContinue
                }
                Set-ItemProperty -Path "$uRoot\Software\Microsoft\Windows\CurrentVersion\Explorer\Advanced" -Name ListviewShadow -Value 1 -Type DWord -ErrorAction SilentlyContinue
            }
            if (-not $twCust -and -not $visDone -and -not $curAnimOn) {
                if (-not (Test-Path "$uRoot\Software\Microsoft\Windows\DWM")) { New-Item -Path "$uRoot\Software\Microsoft\Windows\DWM" -Force -ErrorAction SilentlyContinue | Out-Null }
                Set-ItemProperty -Path "$uRoot\Software\Microsoft\Windows\DWM" -Name EnableAeroPeek -Value 0 -Type DWord -ErrorAction SilentlyContinue
                Set-ItemProperty -Path "$uRoot\Software\Microsoft\Windows\DWM" -Name AlwaysHibernateThumbnails -Value 0 -Type DWord -ErrorAction SilentlyContinue
            }
            if (-not $visDone) {
                if (-not (Test-Path "$uRoot\Software\PSWloader")) { New-Item -Path "$uRoot\Software\PSWloader" -Force -ErrorAction SilentlyContinue | Out-Null }
                Set-ItemProperty -Path "$uRoot\Software\PSWloader" -Name InitialVisualTweaksApplied -Value 1 -Type DWord -Force -ErrorAction SilentlyContinue
            }
            if (Test-Path "$uRoot\Software\Valve\Steam") {
                Set-ItemProperty -Path "$uRoot\Software\Valve\Steam" -Name GPUWebViews -Value 0 -Type DWord -ErrorAction SilentlyContinue
                Set-ItemProperty -Path "$uRoot\Software\Valve\Steam" -Name H264HWAccel -Value 0 -Type DWord -ErrorAction SilentlyContinue
            }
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
            if (Test-Path "$uRoot\Control Panel\Desktop") {
                Set-ItemProperty -Path "$uRoot\Control Panel\Desktop" -Name AutoEndTasks -Value '1' -Type String -ErrorAction SilentlyContinue
                Set-ItemProperty -Path "$uRoot\Control Panel\Desktop" -Name HungAppTimeout -Value '2000' -Type String -ErrorAction SilentlyContinue
                Set-ItemProperty -Path "$uRoot\Control Panel\Desktop" -Name WaitToKillAppTimeout -Value '3000' -Type String -ErrorAction SilentlyContinue
            }
        }
    } finally {
        if ($defLoaded) { [GC]::Collect(); [GC]::WaitForPendingFinalizers(); & reg.exe unload 'HKU\PSW_DEFUSER' 2>$null | Out-Null }
        foreach ($oh in $offlineHives) { [GC]::Collect(); [GC]::WaitForPendingFinalizers(); & reg.exe unload "HKU\$oh" 2>$null | Out-Null }
    }
    Set-ItemProperty -Path 'HKLM:\SYSTEM\CurrentControlSet\Control' -Name WaitToKillServiceTimeout -Value '2000' -Type String -ErrorAction SilentlyContinue
    # v1.3.4: Generic GPU hardware acceleration & WebGL/DX11 compositing for ALL browsers (Chromium + Gecko/Firefox + WebView2)
    try {
        $wvArgs = [Environment]::GetEnvironmentVariable('WEBVIEW2_ADDITIONAL_BROWSER_ARGUMENTS', 'Machine')
        if ($wvArgs -and $wvArgs -match '--disable-gpu') {
            [Environment]::SetEnvironmentVariable('WEBVIEW2_ADDITIONAL_BROWSER_ARGUMENTS', $null, 'Machine')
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
            Get-ChildItem 'Registry::HKEY_USERS' -ErrorAction SilentlyContinue | Where-Object { $_.PSChildName -match '^S-1-5-21-' -and $_.PSChildName -notlike '*_Classes' } | ForEach-Object {
                $gk = "Registry::$($_.Name)\Software\Microsoft\DirectX\UserGpuPreferences"
                if (-not (Test-Path $gk)) { New-Item -Path $gk -Force -ErrorAction SilentlyContinue | Out-Null }
                foreach ($bx in $bExes) { Set-ItemProperty -Path $gk -Name $bx -Value 'GpuPreference=2;' -Type String -ErrorAction SilentlyContinue }
            }
        }
        Log "  Generic browser GPU acceleration enabled ($($bExes.Count) browser binaries bound to High-Performance GPU)"
    } catch { }
    # v1.3.3 / v1.4-PRE1-rev1: DXVK dynamic constant-buffer optimization + responsive idle CPU downclocking
    try {
        [Environment]::SetEnvironmentVariable('DXVK_CONFIG', 'd3d11.cachedDynamicResources=a', 'Machine')
        foreach ($pg in @('CPMINCORES','be337238-0d82-4146-a960-4f3749d470c7','36687f9e-e3a5-4dbf-b1dc-15eb381c6863','06cadf0e-64ed-448a-8927-ce7bf90eb35d','4009efa7-e72d-4cba-9edf-91084ea8cbc3','12a0ab44-fe28-4fa9-b3bd-4b64f44960a6','d8edeb9b-95cf-4f95-a73c-b061973693c8')) {
            & powercfg.exe -attributes SUB_PROCESSOR $pg -ATTRIB_HIDE 2>$null | Out-Null
        }
        foreach ($ac in '/setacvalueindex', '/setdcvalueindex') {
            & powercfg.exe $ac SCHEME_CURRENT SUB_PROCESSOR CPMINCORES 10 2>$null | Out-Null
            & powercfg.exe $ac SCHEME_CURRENT SUB_PROCESSOR be337238-0d82-4146-a960-4f3749d470c7 4 2>$null | Out-Null
            & powercfg.exe $ac SCHEME_CURRENT SUB_PROCESSOR 36687f9e-e3a5-4dbf-b1dc-15eb381c6863 50 2>$null | Out-Null
            & powercfg.exe $ac SCHEME_CURRENT SUB_PROCESSOR 06cadf0e-64ed-448a-8927-ce7bf90eb35d 55 2>$null | Out-Null
            & powercfg.exe $ac SCHEME_CURRENT SUB_PROCESSOR 4009efa7-e72d-4cba-9edf-91084ea8cbc3 2 2>$null | Out-Null
            & powercfg.exe $ac SCHEME_CURRENT SUB_PROCESSOR 12a0ab44-fe28-4fa9-b3bd-4b64f44960a6 25 2>$null | Out-Null
            & powercfg.exe $ac SCHEME_CURRENT SUB_PROCESSOR d8edeb9b-95cf-4f95-a73c-b061973693c8 1 2>$null | Out-Null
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
    # v1.3.4-pre1: PS5 is HW_REDUCED_ACPI with no S3/S4 sleep hardware; force Hibernation & Fast Startup (Hiberboot) off
    try {
        & powercfg.exe /hibernate off 2>$null | Out-Null
        Set-ItemProperty -Path 'HKLM:\SYSTEM\CurrentControlSet\Control\Session Manager\Power' -Name HiberbootEnabled -Value 0 -Type DWord -Force -ErrorAction SilentlyContinue
        Set-ItemProperty -Path 'HKLM:\SYSTEM\CurrentControlSet\Control\Power' -Name HibernateEnabled -Value 0 -Type DWord -Force -ErrorAction SilentlyContinue
        Set-ItemProperty -Path 'HKLM:\SYSTEM\CurrentControlSet\Control\Power' -Name HibernateEnabledDefault -Value 0 -Type DWord -Force -ErrorAction SilentlyContinue
        foreach ($ac in '/setacvalueindex', '/setdcvalueindex') {
            & powercfg.exe $ac SCHEME_CURRENT SUB_SLEEP STANDBYIDLE 0 2>$null | Out-Null
            & powercfg.exe $ac SCHEME_CURRENT SUB_SLEEP HIBERNATEIDLE 0 2>$null | Out-Null
            & powercfg.exe $ac SCHEME_CURRENT SUB_VIDEO VIDEOIDLE 0 2>$null | Out-Null
        }
        & powercfg.exe /setactive SCHEME_CURRENT 2>$null | Out-Null
        Log '  Hibernation & Fast Startup disabled (S4/hybrid shutdown unsupported on PS5)'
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
    # rev1: keep full UAC prompts ON without the Secure Desktop SwitchDesktop(Winlogon) dimming, which freezes
    # DWM/bc250kmd when Windows Security (Defender) elevates to add an exclusion.
    try { Set-ItemProperty -Path 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Policies\System' -Name 'PromptOnSecureDesktop' -Value 0 -Type DWord -Force -ErrorAction SilentlyContinue } catch { }
    # v1.4.12: bound Defender WMI calls to 25 s so a stalled Defender service cannot freeze finalization for 10+ min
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
            LogWarn 'Defender preference update timed out after 25 s - continuing'
            Stop-Job $mpJob -ErrorAction SilentlyContinue
        }
        Remove-Job $mpJob -Force -ErrorAction SilentlyContinue
    } catch { }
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
    try { Get-ScheduledTask -ErrorAction SilentlyContinue | ForEach-Object { $allTasks[($_.TaskPath + $_.TaskName).ToLowerInvariant()] = $_ } } catch { }
    foreach ($tn in $wantDisabled) {
        $tkObj = $allTasks[$tn.ToLowerInvariant()]
        if ($tkObj -and $tkObj.State -ne 'Disabled') {
            Disable-ScheduledTask -TaskPath $tkObj.TaskPath -TaskName $tkObj.TaskName -ErrorAction SilentlyContinue | Out-Null
        }
    }
    LogOk 'PS5 unified RAM & Shared VRAM optimizations applied'
} catch { LogWarn "RAM optimization skipped: $_" }

# Record confirmed native PSWloader.elf boot revision before rebooting into updated ESP firmware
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
            }
            break
        }
    }
} catch { }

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
if ($PayloadChanged -and $ElfReqRev) {
    $meta.payloadChanged = $true
    $meta.elfRequiredRev = $ElfReqRev
    $meta.elfRequiredVersion = if ($ElfReqVer) { $ElfReqVer } else { $TargetVersion }
} elseif ($PayloadChanged) {
    $meta.payloadChanged = $true
} elseif ($PrevElfReqRev) {
    $meta.elfRequiredRev = $PrevElfReqRev
    if ($PrevElfReqVer) { $meta.elfRequiredVersion = $PrevElfReqVer }
}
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
