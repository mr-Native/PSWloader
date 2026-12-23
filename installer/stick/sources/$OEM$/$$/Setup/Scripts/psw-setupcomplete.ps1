# psw-setupcomplete.ps1 v1.2 (PSWloader v1.1; v1.2: progress window removed again - Windows does not show it over "Just a moment..."; v1.1: progress window) - started by SetupComplete.cmd as SYSTEM before the first sign-in.
# Runs C:\PSWSetup\PSWSetup.exe /quiet with an overall limit (an install could stay on "Just a moment..."
# for more than 25 minutes; SetupComplete waited for PSWSetup without any limit). After the limit the whole process tree is
# ended and Windows setup goes on to the sign-in. When PSWSetup did not finish cleanly, the support zip is made at once
# (PSWSelfCheck, also from the PSWSetup payload when the support tool was not installed yet), so the first sign-in can
# point to it (psw-firstlogin-status.ps1). Exit code: PSWSetup's, or 1460 (ERROR_TIMEOUT) after the limit.
$ErrorActionPreference = 'Continue'
$Log = "$env:SystemRoot\Setup\Scripts\psw-setupcomplete.log"
function L([string]$m) { "$(Get-Date -Format 'yyyy-MM-dd HH:mm:ss') $m" | Add-Content -Path $Log }
$LimitMin = 20
$Exe = "$env:SystemDrive\PSWSetup\PSWSetup.exe"

if (-not (Test-Path $Exe)) { L 'PSWSetup.exe not found - nothing to do'; exit 0 }

# v1.2: started directly (CreateProcess), never through the Windows shell - a shell start of VC_redist never returned
# before the first sign-in (PSWSetup 0.5.12)
function Start-Direct([string]$File, [string]$Arguments) {
    $psi = New-Object System.Diagnostics.ProcessStartInfo $File, $Arguments
    $psi.UseShellExecute = $false; $psi.CreateNoWindow = $true
    [System.Diagnostics.Process]::Start($psi)
}
$p = Start-Direct $Exe '/quiet -NoRestart -FromSetupComplete'
if ($p.WaitForExit($LimitMin * 60000)) {
    $rc = $p.ExitCode
} else {
    L "PSWSetup still running after $LimitMin minutes - stopped with its child processes, Windows setup goes on"
    & taskkill.exe /T /F /PID $p.Id 2>&1 | ForEach-Object { L "  $_" }
    $rc = 1460
}
L "PSWSetup exit $rc"

# Ensure Stage-2 flags never remain stuck across OOBE -> Desktop reboot even if specialize came from an earlier medium
try {
    $mountedS = $false
    if (-not (Test-Path -LiteralPath 'S:\EFI')) {
        & mountvol.exe S: /S 2>&1 | Out-Null
        if (Test-Path -LiteralPath 'S:\EFI') { $mountedS = $true }
    }
    if (Test-Path -LiteralPath 'S:\PSWloader\installing.flag') {
        Set-Content -LiteralPath 'S:\PSWloader\stage2-done.flag' -Value '1' -Encoding ASCII -NoNewline -ErrorAction SilentlyContinue
        foreach ($sf in @('stage2-cks-try.flag', 'stage2-1cpu-tries.txt')) {
            $sfp = "S:\PSWloader\$sf"
            if (Test-Path -LiteralPath $sfp) { Remove-Item -LiteralPath $sfp -Force -ErrorAction SilentlyContinue }
        }
        L 'stage2-done.flag verified on ESP (all CPUs enabled on next reboot)'
    }
    if ($mountedS) { & mountvol.exe S: /D 2>&1 | Out-Null }
} catch { L ("stage2-done.flag safeguard error: " + $_.Exception.Message) }

# Protect USB boot-critical services from PnP StartOverride demotion on non-NVMe (USB SSD) boot disks
try {
    $bootBusSc = try { [string](Get-Partition -DriveLetter $env:SystemDrive[0] -ErrorAction Stop | Get-Disk -ErrorAction Stop).BusType } catch { '' }
    if ($bootBusSc -and $bootBusSc -ne 'NVMe') {
        $csSc = 'HKLM:\SYSTEM\CurrentControlSet'
        $ctlSc = "$csSc\Control"
        $curBdfSc = 0; try { $curBdfSc = [int](Get-ItemProperty -LiteralPath $ctlSc -Name 'BootDriverFlags' -ErrorAction Stop).BootDriverFlags } catch { $curBdfSc = 0 }
        if (($curBdfSc -band 0x14) -ne 0x14) {
            New-ItemProperty -LiteralPath $ctlSc -Name 'BootDriverFlags' -Value ($curBdfSc -bor 0x14) -PropertyType DWord -Force | Out-Null
        }
        foreach ($usvc in 'USBXHCI', 'UCX01000', 'USBHUB3', 'USBSTOR', 'UASPStor') {
            $uk = "$csSc\Services\$usvc"
            if (Test-Path -LiteralPath $uk) {
                $uov = "$uk\StartOverride"
                if (Test-Path -LiteralPath $uov) { Remove-Item -LiteralPath $uov -Recurse -Force -ErrorAction SilentlyContinue; L "removed $uov" }
                New-ItemProperty -LiteralPath $uk -Name 'Start' -Value 0 -PropertyType DWord -Force | Out-Null
                New-ItemProperty -LiteralPath $uk -Name 'BootFlags' -Value 0x14 -PropertyType DWord -Force | Out-Null
            }
        }
        L "USB boot services pinned (bus=$bootBusSc, BootDriverFlags|=0x14, StartOverride cleared)"
    }
} catch { L ("USB boot-service guard error: " + $_.Exception.Message) }

if ($rc -ne 0 -and $rc -ne 3010) {
    $sc = 'C:\PSWloader\selfcheck\PSWSelfCheck.ps1'
    if (-not (Test-Path $sc)) { $sc = "$env:SystemDrive\PSWSetup\payload\tools\selfcheck\PSWSelfCheck.ps1" }
    if (Test-Path $sc) {
        L "creating the support zip (up to 5 minutes): $sc"
        $q = Start-Direct "$env:SystemRoot\System32\WindowsPowerShell\v1.0\powershell.exe" "-NoProfile -ExecutionPolicy Bypass -File `"$sc`" -NoExplorer"
        if ($q.WaitForExit(5 * 60000)) { $z = Get-ChildItem 'C:\PSWloader\selfcheck\results' -Filter 'PSW-selfcheck-*.zip' -ErrorAction SilentlyContinue | Sort-Object LastWriteTime -Descending | Select-Object -First 1
                                         L "support zip done (exit $($q.ExitCode)): $(if ($z) { $z.FullName } else { 'no zip found' }) - please attach it to a GitHub issue" }
        else { & taskkill.exe /T /F /PID $q.Id 2>&1 | Out-Null; L 'support zip stopped after 5 minutes' }
    } else { L 'support zip: PSWSelfCheck.ps1 not found' }
}
# Mirror setupcomplete/PSWSetup/Panther/event logs into centralized PSWLOGS\target-setupcomplete on attached installer stick
try {
    $stk = Get-PSDrive -PSProvider FileSystem -ErrorAction SilentlyContinue | Where-Object { Test-Path (Join-Path $_.Root 'PSW\psw-drivers.cmd') } | Select-Object -First 1
    if ($stk) {
        $out = Join-Path $stk.Root 'PSWLOGS\target-setupcomplete'
        New-Item -ItemType Directory -Force -Path $out | Out-Null
        foreach ($lf in @("$env:SystemRoot\Setup\Scripts\psw-setupcomplete.log", "$env:SystemRoot\Setup\Scripts\psw-specialize.log", "$env:SystemRoot\Panther\setupact.log", "$env:SystemRoot\Panther\setuperr.log", "$env:SystemRoot\INF\setupapi.dev.log")) {
            if (Test-Path -LiteralPath $lf) { Copy-Item -LiteralPath $lf -Destination $out -Force -ErrorAction SilentlyContinue }
        }
        if (Test-Path "$env:SystemDrive\PSWSetup\logs") {
            Copy-Item -Path "$env:SystemDrive\PSWSetup\logs\*" -Destination $out -Force -ErrorAction SilentlyContinue
        }
        try {
            Get-WinEvent -FilterHashtable @{ LogName = 'System'; Level = 1,2,3 } -MaxEvents 200 -ErrorAction SilentlyContinue |
                Format-Table TimeCreated, Id, LevelDisplayName, ProviderName, Message -Wrap |
                Out-String -Width 300 | Set-Content (Join-Path $out 'system-events.txt') -Encoding UTF8
        } catch { }
    }
} catch { }
exit $rc
