# SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
# Test-PSWCore.ps1 - Automated pwsh unit + repo/release hygiene tests (runs on Linux & Windows).
param(
    [Parameter()][string]$RepoRoot = (Split-Path -Parent (Split-Path -Parent $PSScriptRoot)),
    [Parameter()][string]$StickDir = '/root/ps5-v1.4-out/v1.4/stick',
    [Parameter()][string]$UpdaterDir = '/root/ps5-v1.4-out/v1.4/updater'
)

$ErrorActionPreference = 'Stop'
$pass = 0
$fail = 0

function Assert-True([bool]$Cond, [string]$Msg) {
    if ($Cond) {
        $script:pass++
    } else {
        Write-Host "FAIL: $Msg" -ForegroundColor Red
        $script:fail++
    }
}

Import-Module (Join-Path $PSScriptRoot 'PSWCore.psm1') -Force

# 1. Compare-PswVersion (ALL 5 PowerShell implementations across the repo)
$blocked = @('v1.0.5', 'v1.2.2', 'v1.3-beta')
$ladder  = @(
    'v1.3', 'v1.3.1', 'v1.3.2', 'v1.3.3', 'v1.3.31',
    'v1.3.4-beta-r1', 'v1.3.4-beta-r9', 'v1.3.4-beta-r10', 'v1.3.4-beta-r11',
    'v1.4-beta-r1', 'v1.4-beta-r8',
    'v1.4-PRE1-rev1', 'v1.4-PRE1', 'v1.4-PRE1.1', 'v1.4-PRE1.5',
    'v1.4-PRE2', 'v1.4-PRE3', 'v1.4-PRE3.1', 'v1.4-PRE4',
    'v1.4'
)
$newer = @('v1.4.1', 'v1.4.11', 'v1.4.12', 'v1.4.13', 'v1.4.14', 'v1.4.15', 'v1.4.16', 'v1.4.2', 'v1.4.21', 'v1.4.22', 'v1.4.23', 'v1.4.3', 'v1.4.3.1', 'v1.4.3.2', 'v1.4.4-beta.1', 'v1.4.4-beta.2', 'v1.4.4-beta.10', 'v1.4.4', 'v1.5')
$h14   = @('v1.4', 'v1.4.1', 'v1.4.11', 'v1.4.12', 'v1.4.13', 'v1.4.14', 'v1.4.15', 'v1.4.16', 'v1.4.2', 'v1.4.21', 'v1.4.22', 'v1.4.23', 'v1.4.3', 'v1.4.3.1', 'v1.4.3.2', 'v1.4.4-beta.1', 'v1.4.4-beta.2', 'v1.4.4-beta.10', 'v1.4.4', 'v1.5')

# Test PSWCore.psm1 directly
Assert-True ((Compare-PswVersion 'v1.4' 'v1.4') -eq 0) 'PSWCore version equal'
Assert-True ($null -eq (Compare-PswVersion 'pre-1.0.3 (untracked)' 'v1.3')) 'PSWCore invalid returns null'
foreach ($b in $blocked) { Assert-True ((Compare-PswVersion $b 'v1.3') -eq -1) "PSWCore blocked < v1.3: $b" }
for ($i = 0; $i -lt ($ladder.Count - 1); $i++) {
    Assert-True ((Compare-PswVersion $ladder[$i] $ladder[$i + 1]) -eq -1) "PSWCore ladder: $($ladder[$i]) < $($ladder[$i + 1])"
}
foreach ($n in $newer) { Assert-True ((Compare-PswVersion 'v1.4' $n) -eq -1) "PSWCore downgrade blocked: v1.4 < $n" }
for ($i = 0; $i -lt ($h14.Count - 1); $i++) {
    Assert-True ((Compare-PswVersion $h14[$i] $h14[$i + 1]) -eq -1) "PSWCore h14 ladder: $($h14[$i]) < $($h14[$i + 1])"
}

# Extract & verify the other 4 embedded Compare-PswVersion definitions match identically
$cmpFiles = @(
    'installer/updater/PSWUpdate.ps1',
    'installer/updater/PSWUpdateRun.ps1',
    'installer/updater/PSWUpdateCheck.ps1',
    'installer/dashboard/PSWDashboard.ps1'
)
foreach ($rel in $cmpFiles) {
    $srcText = [System.IO.File]::ReadAllText((Join-Path $RepoRoot $rel), [System.Text.Encoding]::UTF8)
    $m = [regex]::Match($srcText, '(?ms)^function Compare-PswVersion\([^\r\n]+\)\s*\{.*?^\}')
    Assert-True $m.Success "found Compare-PswVersion in $rel"
    if ($m.Success) {
        $fnBody = $m.Value -replace '^function Compare-PswVersion', 'function Invoke-CmpUnderTest'
        . ([scriptblock]::Create($fnBody))
        foreach ($b in $blocked) { Assert-True ((Invoke-CmpUnderTest $b 'v1.3') -eq -1) "$rel blocked < v1.3: $b" }
        for ($i = 0; $i -lt ($ladder.Count - 1); $i++) {
            Assert-True ((Invoke-CmpUnderTest $ladder[$i] $ladder[$i + 1]) -eq -1) "$rel ladder: $($ladder[$i]) < $($ladder[$i + 1])"
        }
        foreach ($n in $newer) { Assert-True ((Invoke-CmpUnderTest 'v1.4' $n) -eq -1) "$rel downgrade blocked: v1.4 < $n" }
        for ($i = 0; $i -lt ($h14.Count - 1); $i++) {
            Assert-True ((Invoke-CmpUnderTest $h14[$i] $h14[$i + 1]) -eq -1) "$rel h14 ladder: $($h14[$i]) < $($h14[$i + 1])"
        }
        Assert-True ($null -eq (Invoke-CmpUnderTest 'unknown' 'v1.3')) "$rel invalid returns null"
    }
}

# 2. Test-PswCksEligible
Assert-True (Test-PswCksEligible -Build 26100 -Ubr 8328 -EditionId 'Professional') '26100.8328 Pro eligible'
Assert-True (Test-PswCksEligible -Build 26200 -Ubr 8300 -EditionId 'Enterprise') '26200.8300 Ent eligible'
Assert-True (Test-PswCksEligible -Build 26300 -Ubr 1000 -EditionId 'IoTEnterpriseS') '26300 LTSC eligible'
Assert-True (-not (Test-PswCksEligible -Build 26100 -Ubr 8246 -EditionId 'Professional')) '26100.8246 rejected'
Assert-True (-not (Test-PswCksEligible -Build 26100 -Ubr 8328 -EditionId 'Core')) 'Core rejected'
Assert-True (-not (Test-PswCksEligible -Build 26200 -Ubr 9000 -EditionId 'CoreSingleLanguage')) 'CoreSL rejected'
Assert-True (-not (Test-PswCksEligible -Build 22631 -Ubr 9999 -EditionId 'Professional')) '22631 rejected'
Assert-True (-not (Test-PswCksEligible -Build 26200 -Ubr 8328 -EditionId '')) 'empty EditionId rejected'

# 3. Volume GUID path helpers
$g = '\\?\Volume{12345678-1234-1234-1234-123456789abc}'
Assert-True (Test-PswVolumeGuidPath $g) 'guid without slash valid'
Assert-True ((Format-PswVolumeGuidPath $g) -eq ($g + '\')) 'guid slash normalized'
Assert-True (Test-PswVolumeGuidPath ($g + '\')) 'guid with slash valid'
Assert-True (-not (Test-PswVolumeGuidPath 'C:\')) 'drive letter not guid'
Assert-True (-not (Test-PswVolumeGuidPath '\\?\Volume{bad}\')) 'bad guid rejected'

# 4. Atomic JSON write / read / corrupt fallback
$tmpDir = Join-Path ([System.IO.Path]::GetTempPath()) ("pswcore-test-" + [Guid]::NewGuid().ToString('N'))
try {
    $jf = Join-Path $tmpDir 'sub/state.json'
    $obj = [ordered]@{ version = 'v1.4'; count = 42; ok = $true }
    Assert-True (Write-PswJsonAtomic -Path $jf -Data $obj) 'atomic write succeeds'
    $loaded = Read-PswJsonSafe -Path $jf
    Assert-True ($loaded.version -eq 'v1.4' -and $loaded.count -eq 42 -and $loaded.ok -eq $true) 'atomic read roundtrip'
    $rawBytes = [System.IO.File]::ReadAllBytes($jf)
    Assert-True (-not ($rawBytes.Length -ge 3 -and $rawBytes[0] -eq 0xEF -and $rawBytes[1] -eq 0xBB -and $rawBytes[2] -eq 0xBF)) 'no UTF-8 BOM'
    [System.IO.File]::WriteAllText($jf, '{corrupt json', (New-Object System.Text.UTF8Encoding($false)))
    $fb = Read-PswJsonSafe -Path $jf -Default 'FALLBACK'
    Assert-True ($fb -eq 'FALLBACK') 'corrupt json returns default'
    $missing = Read-PswJsonSafe -Path (Join-Path $tmpDir 'none.json') -Default 'MISS'
    Assert-True ($missing -eq 'MISS') 'missing json returns default'

    # 5. Resolve-PswPayloadRoot
    $candA = Join-Path $tmpDir 'empty'
    $candB = Join-Path $tmpDir 'valid'
    [void][System.IO.Directory]::CreateDirectory($candA)
    [void][System.IO.Directory]::CreateDirectory($candB)
    [System.IO.File]::WriteAllText((Join-Path $candB 'version.json'), '{}')
    Assert-True ((Resolve-PswPayloadRoot -Candidates @($candA, $candB)) -eq $candB) 'resolve skips empty picks valid'
    Assert-True ($null -eq (Resolve-PswPayloadRoot -Candidates @($candA))) 'resolve returns null when missing'
} finally {
    if ([System.IO.Directory]::Exists($tmpDir)) {
        [System.IO.Directory]::Delete($tmpDir, $true)
    }
}

# 6. Get-PswPagefileSizing
$p64 = Get-PswPagefileSizing -FreeGb 80
Assert-True ($p64.InitialMB -eq 16384 -and $p64.MaximumMB -eq 32768) '80GB -> 16-32 GB pagefile'
$p45 = Get-PswPagefileSizing -FreeGb 45
Assert-True ($p45.InitialMB -eq 12288 -and $p45.MaximumMB -eq 20480) '45GB -> 12-20 GB pagefile'
$p30 = Get-PswPagefileSizing -FreeGb 30
Assert-True ($p30.InitialMB -eq 8192 -and $p30.MaximumMB -eq 16384) '30GB -> 8-16 GB pagefile'
$p20 = Get-PswPagefileSizing -FreeGb 20
Assert-True ($p20.InitialMB -eq 4096 -and $p20.MaximumMB -eq 8192) '20GB -> 4-8 GB pagefile'

# 7. Repo hygiene: CRLF on installer/stick/PSW/*.cmd
foreach ($cmd in (Get-ChildItem (Join-Path $RepoRoot 'installer/stick/PSW') -Filter '*.cmd')) {
    $text = [System.IO.File]::ReadAllText($cmd.FullName)
    $bareLf = ($text -replace "`r`n", '').Contains("`n")
    Assert-True (-not $bareLf) "CRLF preserved in $($cmd.Name)"
}

# 8. Repo hygiene: 5 lang/*.json parse cleanly with 0 case-insensitive duplicate keys
$langFiles = Get-ChildItem (Join-Path $RepoRoot 'installer/dashboard/lang') -Filter '*.json'
Assert-True ($langFiles.Count -ge 4) "lang json count >= 4 (got $($langFiles.Count))"
foreach ($lf in $langFiles) {
    $raw = [System.IO.File]::ReadAllText($lf.FullName, [System.Text.Encoding]::UTF8)
    $parsed = $raw | ConvertFrom-Json -AsHashtable
    $seen = [System.Collections.Generic.HashSet[string]]::new([System.StringComparer]::OrdinalIgnoreCase)
    $dup = $false
    foreach ($k in $parsed.Keys) {
        if (-not $seen.Add([string]$k)) { $dup = $true; break }
    }
    Assert-True (-not $dup) "no case-insensitive dup keys in $($lf.Name)"
}

# 9. Single-source-of-truth parity: repo <-> stick <-> updater
if ([System.IO.Directory]::Exists($StickDir)) {
    $pairs = @(
        @('installer/dashboard/PSWDashboard.ps1', 'sources/$OEM$/$1/PSWSetup/payload/tools/dashboard/PSWDashboard.ps1'),
        @('installer/stick/sources/$OEM$/$$/Setup/Scripts/psw-specialize.ps1', 'sources/$OEM$/$$/Setup/Scripts/psw-specialize.ps1'),
        @('installer/engine/PSWSetup.ps1', 'sources/$OEM$/$1/PSWSetup/engine/PSWSetup.ps1'),
        @('installer/stick/PSW/psw-drivers.cmd', 'PSW/psw-drivers.cmd'),
        @('installer/stick/PSW/psw-install.cmd', 'PSW/psw-install.cmd'),
        @('installer/selfcheck/PSWSelfCheck.ps1', 'sources/$OEM$/$1/PSWSetup/payload/tools/selfcheck/PSWSelfCheck.ps1'),
        @('installer/engine/psw-welcome.ps1', 'sources/$OEM$/$1/PSWSetup/payload/scripts/psw-welcome.ps1'),
        @('installer/engine/ps5-postboot.ps1', 'sources/$OEM$/$1/PSWSetup/payload/scripts/ps5-postboot.ps1'),
        @('installer/stick/autounattend.xml', 'autounattend.xml'),
        @('installer/common/PSWCore.psm1', 'sources/$OEM$/$1/PSWSetup/payload/tools/PSWCore.psm1')
    )
    foreach ($p in $pairs) {
        $rf = Join-Path $RepoRoot $p[0]
        $sf = Join-Path $StickDir $p[1]
        if ([System.IO.File]::Exists($sf)) {
            $h1 = (Get-FileHash -Algorithm SHA256 $rf).Hash
            $h2 = (Get-FileHash -Algorithm SHA256 $sf).Hash
            Assert-True ($h1 -eq $h2) "parity repo<->stick: $($p[0])"
        } else {
            Assert-True $false "missing in stick: $($p[1])"
        }
    }
}
if ([System.IO.Directory]::Exists($UpdaterDir)) {
    $rf = Join-Path $RepoRoot 'installer/common/PSWCore.psm1'
    $uf1 = Join-Path $UpdaterDir 'payload/tools/PSWCore.psm1'
    $uf2 = Join-Path $UpdaterDir 'setup/payload/tools/PSWCore.psm1'
    $hr = (Get-FileHash -Algorithm SHA256 $rf).Hash
    Assert-True ([System.IO.File]::Exists($uf1) -and ((Get-FileHash -Algorithm SHA256 $uf1).Hash -eq $hr)) 'parity repo<->updater payload PSWCore.psm1'
    Assert-True ([System.IO.File]::Exists($uf2) -and ((Get-FileHash -Algorithm SHA256 $uf2).Hash -eq $hr)) 'parity repo<->updater setup PSWCore.psm1'

    # 10. Release-readiness invariants for v1.3+ Updater & Install-Files
    $wantVer = if ($env:RELEASE_VERSION) { $env:RELEASE_VERSION } else { 'v1.4.2' }
    $relSh = Join-Path $RepoRoot 'v1.3-beta/release-versions.sh'
    if ([System.IO.File]::Exists($relSh)) {
        $relTxt = [System.IO.File]::ReadAllText($relSh)
        if ($relTxt -match '(?m)^SPEC_RELEASE_VERSION="([^"]+)"') { $wantVer = $Matches[1] }
    }
    $upVj  = Read-PswJsonSafe (Join-Path $UpdaterDir 'payload/version.json')
    $supVj = Read-PswJsonSafe (Join-Path $UpdaterDir 'setup/payload/version.json')
    Assert-True ($upVj -and $upVj.version -eq $wantVer -and $upVj.minInstalled -eq 'v1.3') "updater payload/version.json $wantVer minInstalled=v1.3"
    Assert-True ($supVj -and $supVj.version -eq $wantVer -and $supVj.minInstalled -eq 'v1.3') "updater setup/payload/version.json $wantVer minInstalled=v1.3"

    # 100% drivers parity stick <-> updater
    if ([System.IO.Directory]::Exists($StickDir)) {
        $sdRoot = Join-Path $StickDir 'sources/$OEM$/$1/PSWSetup/payload/drivers'
        $udRoot = Join-Path $UpdaterDir 'payload/drivers'
        $sDrv = @(Get-ChildItem $sdRoot -Recurse -File | ForEach-Object { $_.FullName.Substring($sdRoot.Length + 1).Replace('\', '/') } | Sort-Object)
        $uDrv = @(Get-ChildItem $udRoot -Recurse -File | ForEach-Object { $_.FullName.Substring($udRoot.Length + 1).Replace('\', '/') } | Sort-Object)
        Assert-True (($sDrv -join '|') -eq ($uDrv -join '|')) "drivers file list parity stick<->updater ($($sDrv.Count) files)"
        $drvMis = 0
        foreach ($dr in $sDrv) {
            if ((Get-FileHash -Algorithm SHA256 (Join-Path $sdRoot $dr)).Hash -ne (Get-FileHash -Algorithm SHA256 (Join-Path $udRoot $dr)).Hash) { $drvMis++ }
        }
        Assert-True ($drvMis -eq 0) 'drivers SHA-256 parity stick<->updater'

        # Every $DashFiles entry in PSWSetup.ps1 must exist & match SHA-256 in both Stick & Updater setup manifests
        $setupSrc = [System.IO.File]::ReadAllText((Join-Path $RepoRoot 'installer/engine/PSWSetup.ps1'), [System.Text.Encoding]::UTF8)
        $mDash = [regex]::Match($setupSrc, '(?ms)^\$DashFiles\s*=\s*@\((.*?)\)\s*(?:#[^\r\n]*)?\r?\n\$DashTasks')
        Assert-True $mDash.Success 'found $DashFiles in PSWSetup.ps1'
        $sMan = Read-PswJsonSafe (Join-Path $StickDir 'sources/$OEM$/$1/PSWSetup/payload/manifest.json')
        $uMan = Read-PswJsonSafe (Join-Path $UpdaterDir 'setup/payload/manifest.json')
        $sMap = @{}; foreach ($it in $sMan.files) { $sMap[$it.path.Replace('\', '/')] = $it.sha256 }
        $uMap = @{}; foreach ($it in $uMan.files) { $uMap[$it.path.Replace('\', '/')] = $it.sha256 }
        $dashRels = @([regex]::Matches($mDash.Groups[1].Value, "@\('[^']+',\s*'([^']+)'\)") | ForEach-Object { $_.Groups[1].Value })
        Assert-True ($dashRels.Count -ge 15) "DashFiles count >= 15 (got $($dashRels.Count))"
        foreach ($drel in $dashRels) {
            $sp = Join-Path $StickDir "sources/`$OEM`$/`$1/PSWSetup/payload/$drel"
            $up = Join-Path $UpdaterDir "setup/payload/$drel"
            Assert-True ($sMap.ContainsKey($drel) -and [System.IO.File]::Exists($sp) -and ((Get-FileHash -Algorithm SHA256 $sp).Hash.ToLowerInvariant() -eq $sMap[$drel].ToLowerInvariant())) "stick manifest & SHA-256: $drel"
            Assert-True ($uMap.ContainsKey($drel) -and [System.IO.File]::Exists($up) -and ((Get-FileHash -Algorithm SHA256 $up).Hash.ToLowerInvariant() -eq $uMap[$drel].ToLowerInvariant())) "updater setup manifest & SHA-256: $drel"
        }

        # Every component listed in PSWUpdate.ps1 $comps exists in PSWSetup.ps1
        $updSrc = [System.IO.File]::ReadAllText((Join-Path $RepoRoot 'installer/updater/PSWUpdate.ps1'), [System.Text.Encoding]::UTF8)
        $mComps = [regex]::Match($updSrc, "\`$comps\s*=\s*'([^']+)'")
        Assert-True $mComps.Success 'found $comps in PSWUpdate.ps1'
        if ($mComps.Success) {
            foreach ($c in ($mComps.Groups[1].Value -split ',')) {
                Assert-True ($setupSrc -match "(?m)^\`$Comp\.$([regex]::Escape($c))\s*=") "PSWSetup defines component $c"
            }
        }

        # PSWloader.elf.json matches PSWloader.elf in release dir
        $relDir = Split-Path -Parent $StickDir
        $elfPath = Join-Path $relDir 'PSWloader.elf'
        $elfJson = Read-PswJsonSafe (Join-Path $relDir 'PSWloader.elf.json')
        if ([System.IO.File]::Exists($elfPath) -and $elfJson) {
            $elfLen = (Get-Item $elfPath).Length
            $elfSha = (Get-FileHash -Algorithm SHA256 $elfPath).Hash.ToLowerInvariant()
            Assert-True ($elfJson.size -eq $elfLen -and $elfJson.sha256.ToLowerInvariant() -eq $elfSha -and $elfJson.checksum.ToLowerInvariant() -eq $elfSha) 'PSWloader.elf.json matches PSWloader.elf size & SHA-256'
        }
    }
}

Write-Host "Test-PSWCore: $pass/$($pass + $fail) checks passed"
if ($fail -gt 0) { exit 1 }
exit 0
