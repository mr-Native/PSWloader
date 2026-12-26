# SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
# PSWCore.psm1 - Shared, pure, cross-platform helper module for PSWloader (PS 5.1 & PS 7+).
# Safe to import without Administrator rights or Windows-only dependencies.

Set-StrictMode -Version Latest

function Compare-PswVersion {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)][string]$Left,
        [Parameter(Mandatory)][string]$Right
    )
    $re = '^\s*[vV]?(\d+(?:\.\d+)*)(?:-(\S+))?\s*$'
    if ($Left -notmatch $re -or $Right -notmatch $re) { return $null }
    $p = foreach ($v in $Left, $Right) {
        [void]($v -match $re)
        $n = @($Matches[1].Split('.') | ForEach-Object { [int]$_ })
        while ($n.Count -lt 3) { $n += 0 }
        if ($n.Count -eq 3 -and $n[0] -eq 1 -and $n[1] -eq 3 -and $n[2] -eq 31) { $n = @(1, 3, 3, 1) } # historical hotfix 1.3.3.1
        if ($n.Count -eq 3 -and $n[0] -eq 1 -and $n[1] -eq 4 -and $n[2] -ge 11 -and $n[2] -le 19) { $n = @(1, 4, 1, ($n[2] - 10)) } # historical hotfixes 1.4.1.x
        if ($n.Count -eq 3 -and $n[0] -eq 1 -and $n[1] -eq 4 -and $n[2] -ge 21 -and $n[2] -le 29) { $n = @(1, 4, 2, ($n[2] - 20)) } # hotfixes 1.4.2.x (so v1.4.3 > v1.4.21)
        , @($n, $Matches[2])
    }
    for ($i = 0; $i -lt [Math]::Max($p[0][0].Count, $p[1][0].Count); $i++) {
        $x = if ($i -lt $p[0][0].Count) { $p[0][0][$i] } else { 0 }
        $y = if ($i -lt $p[1][0].Count) { $p[1][0][$i] } else { 0 }
        if ($x -ne $y) { return [Math]::Sign($x - $y) }
    }
    if ($p[0][1] -eq $p[1][1]) { return 0 }
    if ($Left -eq 'v1.4-PRE1' -and $Right -match '^v1\.4-PRE1-rev\d+$') { return 1 }
    if ($Right -eq 'v1.4-PRE1' -and $Left -match '^v1\.4-PRE1-rev\d+$') { return -1 }
    if (-not $p[0][1]) { return 1 }
    if (-not $p[1][1]) { return -1 }
    # Natural pre-release ordering (beta-r10 > beta-r9, PRE3.1 > PRE3 > PRE1.5 > PRE1 > beta-r8)
    $ma = [regex]::Matches($p[0][1], '\d+|\D+')
    $mb = [regex]::Matches($p[1][1], '\d+|\D+')
    for ($i = 0; $i -lt [Math]::Max($ma.Count, $mb.Count); $i++) {
        if ($i -ge $ma.Count) { return -1 }
        if ($i -ge $mb.Count) { return 1 }
        $ta = $ma[$i].Value
        $tb = $mb[$i].Value
        if ($ta -match '^\d+$' -and $tb -match '^\d+$') {
            $na = [int64]$ta
            $nb = [int64]$tb
            if ($na -ne $nb) { return [Math]::Sign($na - $nb) }
        } elseif ($ta -ne $tb) {
            return [Math]::Sign([string]::Compare($ta, $tb, [StringComparison]::OrdinalIgnoreCase))
        }
    }
    return 0
}

function Test-PswCksEligible {
    [CmdletBinding()]
    [OutputType([bool])]
    param(
        [Parameter(Mandatory)][int]$Build,
        [Parameter(Mandatory)][int]$Ubr,
        [Parameter()][string]$EditionId = ''
    )
    if ($Build -lt 26100) { return $false }
    if ($Build -lt 26300 -and $Ubr -lt 8300) { return $false }
    if ([string]::IsNullOrWhiteSpace($EditionId)) { return $false }
    if ($EditionId.StartsWith('Core', [StringComparison]::OrdinalIgnoreCase)) { return $false }
    return $true
}

function Test-PswVolumeGuidPath {
    [CmdletBinding()]
    [OutputType([bool])]
    param([Parameter()][string]$Path)
    if ([string]::IsNullOrWhiteSpace($Path)) { return $false }
    return [bool]($Path.Trim() -match '^\\\\\?\\Volume\{[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}\}\\?$')
}

function Format-PswVolumeGuidPath {
    [CmdletBinding()]
    [OutputType([string])]
    param([Parameter(Mandatory)][string]$Path)
    $t = $Path.Trim()
    if (-not (Test-PswVolumeGuidPath -Path $t)) {
        throw "Invalid Windows Volume GUID path: $Path"
    }
    if (-not $t.EndsWith('\')) { $t += '\' }
    return $t
}

function Read-PswJsonSafe {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)][string]$Path,
        [Parameter()]$Default = $null
    )
    if (-not [System.IO.File]::Exists($Path)) { return $Default }
    try {
        $raw = [System.IO.File]::ReadAllText($Path, [System.Text.Encoding]::UTF8)
        if ([string]::IsNullOrWhiteSpace($raw)) { return $Default }
        return ($raw | ConvertFrom-Json -ErrorAction Stop)
    } catch {
        return $Default
    }
}

function Write-PswJsonAtomic {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)][string]$Path,
        [Parameter(Mandatory)]$Data,
        [Parameter()][int]$Depth = 10
    )
    $dir = [System.IO.Path]::GetDirectoryName($Path)
    if ($dir -and -not [System.IO.Directory]::Exists($dir)) {
        [void][System.IO.Directory]::CreateDirectory($dir)
    }
    $utf8NoBom = New-Object System.Text.UTF8Encoding($false)
    $json = ($Data | ConvertTo-Json -Depth $Depth) + "`n"
    $tmp = "$Path.tmp.$PID.$([Guid]::NewGuid().ToString('N').Substring(0, 8))"
    try {
        [System.IO.File]::WriteAllText($tmp, $json, $utf8NoBom)
        for ($i = 0; $i -lt 5; $i++) {
            try {
                if ([System.IO.File]::Exists($Path)) {
                    [System.IO.File]::Replace($tmp, $Path, $null, $true)
                } else {
                    [System.IO.File]::Move($tmp, $Path)
                }
                return $true
            } catch {
                if ($i -eq 4) {
                    [System.IO.File]::Copy($tmp, $Path, $true)
                    [System.IO.File]::Delete($tmp)
                    return $true
                }
                Start-Sleep -Milliseconds 100
            }
        }
        return $true
    } finally {
        if ([System.IO.File]::Exists($tmp)) {
            try { [System.IO.File]::Delete($tmp) } catch { }
        }
    }
}

function Get-PswPagefileSizing {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)][double]$FreeGb,
        [Parameter()][double]$CurrentPagefileGb = 0.0
    )
    $availGb = $FreeGb + [Math]::Max(0.0, $CurrentPagefileGb)
    # Headroom-aware 16-32 GB sizing for NVMe & USB SSDs on PS5 (shared 16 GB unified memory).
    # Keep at least 20 GB free on the OS volume after reserving MaximumSize.
    if ($availGb -ge 64.0) {
        return [pscustomobject]@{ InitialMB = 16384; MaximumMB = 32768; Mode = 'full-16-32' }
    } elseif ($availGb -ge 40.0) {
        return [pscustomobject]@{ InitialMB = 12288; MaximumMB = 20480; Mode = 'balanced-12-20' }
    } elseif ($availGb -ge 28.0) {
        return [pscustomobject]@{ InitialMB = 8192; MaximumMB = 16384; Mode = 'compact-8-16' }
    } else {
        return [pscustomobject]@{ InitialMB = 4096; MaximumMB = 8192; Mode = 'tight-4-8' }
    }
}

function Resolve-PswPayloadRoot {
    [CmdletBinding()]
    [OutputType([string])]
    param(
        [Parameter()][string[]]$Candidates = @(),
        [Parameter()][string]$MarkerRelative = 'version.json'
    )
    foreach ($c in $Candidates) {
        if ([string]::IsNullOrWhiteSpace($c)) { continue }
        $probe = [System.IO.Path]::Combine($c, $MarkerRelative)
        if ([System.IO.File]::Exists($probe)) { return $c }
    }
    return $null
}

Export-ModuleMember -Function @(
    'Compare-PswVersion',
    'Test-PswCksEligible',
    'Test-PswVolumeGuidPath',
    'Format-PswVolumeGuidPath',
    'Read-PswJsonSafe',
    'Write-PswJsonAtomic',
    'Get-PswPagefileSizing',
    'Resolve-PswPayloadRoot'
)
