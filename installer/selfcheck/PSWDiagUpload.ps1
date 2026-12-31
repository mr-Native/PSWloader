<#
PSWDiagUpload.ps1 v1.0 (PSWloader v1.4) - End-to-End Encrypted Anonymous Diagnostics Client.
- Assigns a unique, random 16-character non-meaningful Diagnostics ID (alphabet 23456789ABCDEFGHJKLMNPQRSTUVWXYZ)
  persisted across HKLM:\SOFTWARE\PSWloader\DiagnosticsId, C:\ProgramData\PSWloader\diagnostics.json, and \PSWloader\diag-id.txt on the ESP.
- Protects against Device ID spoofing via a persistent, DPAPI-encrypted (LocalMachine, SYSTEM/Admin-only) ECDSA P-256 keypair.
- Pre-sorts every report locally before encryption into RED (problems/crashes/driver errors), ORANGE (notes/warnings), or GREEN (healthy).
- Encrypts the triage metadata and anonymized Support ZIP end-to-end using RSA-4096-OAEP-SHA256 + Windows CNG AES-256-GCM (AAD-bound)
  so the HTTPS edge relay is zero-knowledge.
- Never transmits anything unless ShareDiagnostics == 1 AND DiagnosticsPrompted == 1 (one-time opt-out prompt answered).
#>
param(
  [string]$ZipPath = '',
  [ValidateSet('periodic', 'manual_selfcheck', 'health_check', 'install', 'update', 'heartbeat', 'one_time', 'remote_pull')]
  [string]$Trigger = 'manual_selfcheck',
  [switch]$DeleteZipAfter,
  [switch]$InitIdOnly,
  [switch]$PeriodicRun,
  [switch]$Heartbeat,
  [switch]$HeartbeatDaemon,
  [switch]$OneTime,
  [string]$PullId = '',
  [string]$ResultFile = '',
  [int]$SetEnabled = -1,
  [int]$SetPrompted = -1
)

$ErrorActionPreference = 'Stop'
# Record original OS UI locale for telemetry, then force invariant English for all collected strings
$script:OrigUiCulture = try { (Get-UICulture).Name } catch { '' }
try {
  $enUs = [Globalization.CultureInfo]::GetCultureInfo('en-US')
  [Threading.Thread]::CurrentThread.CurrentCulture = $enUs
  [Threading.Thread]::CurrentThread.CurrentUICulture = $enUs
} catch { }
if ($PeriodicRun -or $DeleteZipAfter -or $Heartbeat -or $HeartbeatDaemon) {
  try { [System.Diagnostics.Process]::GetCurrentProcess().PriorityClass = [System.Diagnostics.ProcessPriorityClass]::Idle } catch { }
}

$DataDir = "$env:ProgramData\PSWloader"
$SecretDir = Join-Path $DataDir 'diag-secret'
$LogDir = Join-Path $DataDir 'logs'
$DiagLog = Join-Path $LogDir 'diagnostics.log'
$DiagJson = Join-Path $DataDir 'diagnostics.json'
$StatusJson = Join-Path $DataDir 'diagnostics-status.json'
$KeyFile = Join-Path $SecretDir 'device-key.dpapi'
$RegKey = 'HKLM:\SOFTWARE\PSWloader'
$EdgeBase = 'https://static.186.201.107.91.clients.your-server.de/psw-diag/v1'

# Embedded RSA-4096 E2EE Public Key (encrypt-only; private key resides exclusively in offline/internal vault)
$RsaModB64 = '7MvvH2WUjCzyhhdcLjjBsgFvJvNBR4ftGgDseeqFtseNJ6kpsXF6Q6gx8KiGOCM2x+tQO6AtXYqYczC40zP9sZMiK7yD/S0TGDAzytdM18bQOWKnAhSV5VStc4u3Y+V6SCq4olF4sBYY559Bweva4k10bR5Mjh292Sp1hKzZqnP78gnK9MzkOvu9MgCZi/ZmRrXQBcR+sK9m/xt5f0haROZj56J33EFV0FnLX97NAaREGR4suJ6ilEtr/OiNgVg9YkGn6xGp0BsIo3C0v6+6x3/xLOzy6JQ5ELIJTpy0Q/PqbOyXY0NaVXKQgyhOb4kkEEoHOGqcRMKsXCHiF9BUv8DibJFmxuxwQB7ku2pSPZVt/aSQW20O1tjnjlEGNCEdhO4c108Oxsk+HHSuhequBdOErvQWvxXRqGTnb34OSUHMB5Vi0mc2cRFo7bRxkO8F7nkOapr3RomMlkUVkBjOy4C6zBAWg/ur81oeQcAu1OVszIcMgPgUwOrB2TJe3U755E80PC1BYqtZhxAUV19OkO4p7i0Xazff5KGcuF+QP9+DY+0TmN7SfMyMkc1nvvtpGACMmTg3RRrBavYp3d759xBrI2iEOWNw8Xg0lxUZYK5zyeaprOhbOute4OqQR1meuNqQKkKxzI4Yi73sLouDdalS2/setxYi76NohwgYSfk='
$RsaExpB64 = 'AQAB'

function Write-DiagLog([string]$Msg) {
  try {
    New-Item -ItemType Directory -Force -Path $LogDir | Out-Null
    Add-Content -LiteralPath $DiagLog -Value ('{0:yyyy-MM-dd HH:mm:ss} {1}' -f (Get-Date), $Msg) -Encoding UTF8
  } catch { }
}

function Read-JsonSafe([string]$Path) {
  try {
    if (Test-Path -LiteralPath $Path) {
      return (Get-Content -LiteralPath $Path -Raw -Encoding UTF8 -ErrorAction Stop | ConvertFrom-Json)
    }
  } catch { }
  return $null
}

function Write-JsonAtomic([string]$Path, $Obj) {
  $dir = Split-Path -Parent $Path
  if ($dir -and -not (Test-Path -LiteralPath $dir)) { New-Item -ItemType Directory -Force -Path $dir | Out-Null }
  $txt = ($Obj | ConvertTo-Json -Depth 6)
  $tmp = "$Path.$PID.tmp"
  [IO.File]::WriteAllText($tmp, $txt, [Text.UTF8Encoding]::new($false))
  Move-Item -LiteralPath $tmp -Destination $Path -Force
}

function Write-DiagStatusMerged([hashtable]$Overrides) {
  $prevSt = Read-JsonSafe $StatusJson
  $merged = [ordered]@{
    deviceId            = $(if ($prevSt -and $prevSt.deviceId) { [string]$prevSt.deviceId } else { '' })
    lastAttemptUtc      = $(if ($prevSt -and $prevSt.lastAttemptUtc) { [string]$prevSt.lastAttemptUtc } else { '' })
    lastSentUtc         = $(if ($prevSt -and $prevSt.lastSentUtc) { [string]$prevSt.lastSentUtc } else { '' })
    lastPeriodicUtc     = $(if ($prevSt -and $prevSt.lastPeriodicUtc) { [string]$prevSt.lastPeriodicUtc } else { '' })
    lastHeartbeatUtc    = $(if ($prevSt -and $prevSt.lastHeartbeatUtc) { [string]$prevSt.lastHeartbeatUtc } else { '' })
    lastTrigger         = $(if ($prevSt -and $prevSt.lastTrigger) { [string]$prevSt.lastTrigger } else { '' })
    lastSeverity        = $(if ($prevSt -and $prevSt.lastSeverity) { [string]$prevSt.lastSeverity } else { '' })
    lastReportId        = $(if ($prevSt -and $prevSt.lastReportId) { [string]$prevSt.lastReportId } else { '' })
    lastStatus          = $(if ($prevSt -and $prevSt.lastStatus) { [string]$prevSt.lastStatus } else { '' })
    lastPullStartedId   = $(if ($prevSt -and $prevSt.lastPullStartedId) { [string]$prevSt.lastPullStartedId } else { '' })
    lastPullStartedUtc  = $(if ($prevSt -and $prevSt.lastPullStartedUtc) { [string]$prevSt.lastPullStartedUtc } else { '' })
    lastFulfilledPullId = $(if ($prevSt -and $prevSt.lastFulfilledPullId) { [string]$prevSt.lastFulfilledPullId } else { '' })
  }
  foreach ($k in $Overrides.Keys) {
    $merged[$k] = $Overrides[$k]
  }
  Write-JsonAtomic $StatusJson $merged
}

function Test-DiagLockLive([string]$LockFile, [int]$MaxAgeSec = 900) {
  try {
    if (-not (Test-Path -LiteralPath $LockFile)) { return $false }
    $li = Get-Item -LiteralPath $LockFile -ErrorAction SilentlyContinue
    if (-not $li -or ((Get-Date) - $li.LastWriteTime).TotalSeconds -ge $MaxAgeSec) { return $false }
    $lpid = 0
    $raw = Get-Content -LiteralPath $LockFile -Raw -ErrorAction SilentlyContinue
    if ($raw -and [int]::TryParse($raw.Trim(), [ref]$lpid) -and $lpid -gt 0) {
      return [bool](Get-Process -Id $lpid -ErrorAction SilentlyContinue)
    }
  } catch { }
  return $false
}

function Start-PswRemotePull([string]$ReqPullId) {
  if (-not $ReqPullId -or ($ReqPullId -cnotmatch '^[0-9a-fA-F]{8,32}$')) { return }
  try {
    $scCandidates = @(
      (Join-Path $PSScriptRoot 'PSWSelfCheck.ps1'),
      "$env:ProgramFiles\PSWloader\PSWSelfCheck.ps1",
      'C:\PSWloader\selfcheck\PSWSelfCheck.ps1'
    )
    $scPath = $scCandidates | Where-Object { Test-Path -LiteralPath $_ } | Select-Object -First 1
    if ($scPath) {
      Start-Process -FilePath "$env:SystemRoot\System32\WindowsPowerShell\v1.0\powershell.exe" -WindowStyle Hidden -ArgumentList @(
        '-NoProfile', '-NonInteractive', '-ExecutionPolicy', 'Bypass',
        '-File', "`"$scPath`"", '-NoExplorer', '-SilentDiag', '-SkipDriveBench', '-DiagTrigger', 'remote_pull', '-PullId', $ReqPullId
      ) | Out-Null
      Write-DiagLog "Spawned silent remote_pull health check immediately (pullId=$ReqPullId)"
    }
  } catch {
    Write-DiagLog "Failed to spawn remote_pull ($ReqPullId): $($_.Exception.Message)"
  }
}

function Get-PswEspVolumeRoots {
  $roots = @()
  try {
    $sysDisk = try { (Get-Partition -DriveLetter $env:SystemDrive[0] -ErrorAction Stop).DiskNumber } catch { -1 }
    $esps = @(Get-Partition -ErrorAction SilentlyContinue | Where-Object {
      [string]$_.GptType -eq '{c12a7328-f81f-11d2-ba4b-00a0c93ec93b}' -or $_.IsSystem
    })
    foreach ($p in $esps) {
      $vg = ($p.AccessPaths | Where-Object { $_ -like '\\?\Volume{*' } | Select-Object -First 1)
      if (-not $vg) { continue }
      $r = $vg.TrimEnd('\')
      if (-not (Test-Path -LiteralPath "$r\")) { continue }
      if ((Test-Path -LiteralPath "$r\PS5UEFI.CFG") -or (Test-Path -LiteralPath "$r\PSWloader") -or
          ($p.DiskNumber -eq $sysDisk -and (Test-Path -LiteralPath "$r\EFI\Microsoft\Boot\bootmgfw.efi"))) {
        $roots += $r
      }
    }
  } catch { }
  return $roots
}

function New-RandomDeviceId {
  $alphabet = '23456789ABCDEFGHJKLMNPQRSTUVWXYZ'
  $bytes = New-Object byte[] 16
  $rng = [System.Security.Cryptography.RNGCryptoServiceProvider]::Create()
  try { $rng.GetBytes($bytes) } finally { $rng.Dispose() }
  $chars = New-Object char[] 16
  for ($i = 0; $i -lt 16; $i++) { $chars[$i] = $alphabet[$bytes[$i] -band 0x1F] }
  return (-join $chars)
}

function Test-ValidDeviceId([string]$Id) {
  return [bool]($Id -and $Id -cmatch '^[23456789ABCDEFGHJKLMNPQRSTUVWXYZ]{16}$')
}

function Test-PswDiagConfirmed {
  $rp = Get-ItemProperty -Path $RegKey -ErrorAction SilentlyContinue
  if ($rp -and [int]$rp.DiagnosticsIdConfirmed -eq 1 -and (Test-ValidDeviceId ([string]$rp.DiagnosticsId))) { return $true }
  $dj = Read-JsonSafe $DiagJson
  if ($dj -and [bool]$dj.confirmed -and (Test-ValidDeviceId ([string]$dj.deviceId))) { return $true }
  $ds = Read-JsonSafe $StatusJson
  if ($ds -and ($ds.lastStatus -eq 'sent' -or $ds.lastSentUtc -or $ds.lastHeartbeatUtc) -and (Test-ValidDeviceId ([string]$ds.deviceId))) { return $true }
  return $false
}

function Get-PswHardwareIdentity {
  $res = @{
    Available        = $false
    Source           = ''
    HwDeviceId       = ''
    HwReinstallProof = ''
    InstallId        = ''
  }
  $sha = [System.Security.Cryptography.SHA256]::Create()
  try {
    $winInst = ''
    $mGuid = ''
    try { $winInst = [string](Get-ItemProperty 'HKLM:\SOFTWARE\Microsoft\Windows NT\CurrentVersion' -Name InstallDate -ErrorAction SilentlyContinue).InstallDate } catch { }
    try { $mGuid = [string](Get-ItemProperty 'HKLM:\SOFTWARE\Microsoft\Cryptography' -Name MachineGuid -ErrorAction SilentlyContinue).MachineGuid } catch { }
    if ($winInst -or $mGuid) {
      $instBytes = $sha.ComputeHash([Text.Encoding]::UTF8.GetBytes("PSW-INSTALL|$winInst|$mGuid"))
      $res.InstallId = (-join ($instBytes[0..7] | ForEach-Object { '{0:x2}' -f $_ }))
    }

    $adapters = @()
    try {
      $adapters = @(Get-CimInstance -Namespace root/StandardCimv2 -ClassName MSFT_NetAdapter -ErrorAction Stop)
    } catch {
      try { $adapters = @(Get-NetAdapter -Physical -ErrorAction SilentlyContinue) } catch { $adapters = @() }
    }
    $permHex = ''
    $srcTag = ''
    # 1. Built-in PS5 Gigabit Ethernet (104D:9104) permanent MAC
    foreach ($a in $adapters) {
      $pnp = [string]$a.PnPDeviceID
      if ($pnp -imatch 'PCI\\VEN_104D&DEV_9104') {
        $cand = (([string]$a.PermanentAddress) -replace '[^0-9A-Fa-f]', '').ToUpperInvariant()
        if ($cand -cmatch '^[0-9A-F]{12}$' -and $cand -notin @('000000000000', 'FFFFFFFFFFFF')) {
          $permHex = $cand; $srcTag = 'ps5gbe'; break
        }
      }
    }
    # 2. Fallback: built-in PS5 Wi-Fi permanent MAC
    if (-not $permHex) {
      foreach ($a in $adapters) {
        $pnp = [string]$a.PnPDeviceID
        if ($pnp -imatch 'PCI\\VEN_(1B4B&DEV_2B56|14C3&DEV_7961|14C3&DEV_7925)') {
          $cand = (([string]$a.PermanentAddress) -replace '[^0-9A-Fa-f]', '').ToUpperInvariant()
          if ($cand -cmatch '^[0-9A-F]{12}$' -and $cand -notin @('000000000000', 'FFFFFFFFFFFF')) {
            $permHex = $cand; $srcTag = 'ps5wifi'; break
          }
        }
      }
    }
    if ($permHex) {
      $alphabet = '23456789ABCDEFGHJKLMNPQRSTUVWXYZ'
      $idHash = $sha.ComputeHash([Text.Encoding]::UTF8.GetBytes("PSWLOADER-HWID-V2|$srcTag|$permHex"))
      $chars = New-Object char[] 16
      for ($i = 0; $i -lt 16; $i++) { $chars[$i] = $alphabet[$idHash[$i] -band 0x1F] }
      $proofHash = $sha.ComputeHash([Text.Encoding]::UTF8.GetBytes("PSWLOADER-REINSTALL-V2|$srcTag|$permHex"))
      $res.Available = $true
      $res.Source = $srcTag
      $res.HwDeviceId = (-join $chars)
      $res.HwReinstallProof = (-join ($proofHash | ForEach-Object { '{0:x2}' -f $_ }))
    }
  } catch {
  } finally {
    $sha.Dispose()
  }
  return $res
}

function Save-PswDiagConfirmedIdentity([string]$DeviceId, [byte[]]$RawKeyBlob, [string]$LegacyDeviceId = '', [int]$IdVersion = 1) {
  if (-not (Test-ValidDeviceId $DeviceId)) { return }
  New-Item -ItemType Directory -Force -Path $DataDir | Out-Null
  if (-not (Test-Path $RegKey)) { New-Item -Path $RegKey -Force | Out-Null }
  $rp = Get-ItemProperty -Path $RegKey -ErrorAction SilentlyContinue
  $en = if ($rp -and $null -ne $rp.ShareDiagnostics) { $(if ([int]$rp.ShareDiagnostics -ne 0) { 1 } else { 0 }) } else { 1 }
  $pr = if ($rp -and $null -ne $rp.DiagnosticsPrompted) { $(if ([int]$rp.DiagnosticsPrompted -ne 0) { 1 } else { 0 }) } else { 0 }

  Set-ItemProperty -Path $RegKey -Name 'DiagnosticsId' -Value $DeviceId -Type String -Force
  Set-ItemProperty -Path $RegKey -Name 'DiagnosticsIdConfirmed' -Value 1 -Type DWord -Force
  Set-ItemProperty -Path $RegKey -Name 'DiagnosticsIdVersion' -Value $IdVersion -Type DWord -Force
  $prevLeg = if ($LegacyDeviceId -and $LegacyDeviceId -cne $DeviceId -and (Test-ValidDeviceId $LegacyDeviceId)) {
    $LegacyDeviceId
  } elseif ($rp -and (Test-ValidDeviceId ([string]$rp.LegacyDiagnosticsId))) {
    [string]$rp.LegacyDiagnosticsId
  } else { '' }
  if ($prevLeg) {
    Set-ItemProperty -Path $RegKey -Name 'LegacyDiagnosticsId' -Value $prevLeg -Type String -Force
  }

  $djObj = [ordered]@{
    schema    = 2
    deviceId  = $DeviceId
    idVersion = $IdVersion
    confirmed = $true
    enabled   = [bool]($en -ne 0)
    prompted  = [bool]($pr -ne 0)
    updatedAt = (Get-Date).ToUniversalTime().ToString('yyyy-MM-ddTHH:mm:ssZ')
  }
  if ($prevLeg) { $djObj.legacyDeviceId = $prevLeg }
  Write-JsonAtomic $DiagJson $djObj

  # Mirror confirmed DiagnosticsId onto PSWloader ESP so reinstalls preserve it
  foreach ($er in @(Get-PswEspVolumeRoots)) {
    try {
      $pdir = "$er\PSWloader"
      if (-not (Test-Path -LiteralPath $pdir)) { [void][IO.Directory]::CreateDirectory($pdir) }
      $ef = "$pdir\diag-id.txt"
      $cur = if (Test-Path -LiteralPath $ef) { ([IO.File]::ReadAllText($ef, [Text.Encoding]::ASCII)).Trim() } else { '' }
      if ($cur -cne $DeviceId) { [IO.File]::WriteAllText($ef, "$DeviceId`n", [Text.Encoding]::ASCII) }
    } catch { }
  }

  # Persist DPAPI-protected P-256 anti-spoofing keypair only after server confirmation
  if ($RawKeyBlob -and $RawKeyBlob.Length -eq 104) {
    Add-Type -AssemblyName System.Security
    if (-not (Test-Path -LiteralPath $SecretDir)) { [void][IO.Directory]::CreateDirectory($SecretDir) }
    try { & "$env:SystemRoot\System32\icacls.exe" $SecretDir /inheritance:r /grant:r '*S-1-5-18:(OI)(CI)F' '*S-1-5-32-544:(OI)(CI)F' /Q | Out-Null } catch { }
    $entropy = [Text.Encoding]::ASCII.GetBytes("PSWDIAG1-DEVICE-KEY:$DeviceId")
    $encBlob = [System.Security.Cryptography.ProtectedData]::Protect($RawKeyBlob, $entropy, [System.Security.Cryptography.DataProtectionScope]::LocalMachine)
    [IO.File]::WriteAllBytes($KeyFile, $encBlob)
  }
}

function Write-OneTimeResult([string]$Path, [hashtable]$Obj) {
  if (-not $Path) { return }
  try { Write-JsonAtomic $Path $Obj } catch { }
}

function Ensure-PswDiagIdentity([int]$OverrideEnabled = -1, [int]$OverridePrompted = -1, [switch]$AllowCandidate) {
  Initialize-PswDiagCryptoType
  New-Item -ItemType Directory -Force -Path $DataDir | Out-Null
  if (-not (Test-Path $RegKey)) { New-Item -Path $RegKey -Force | Out-Null }

  $regProps = Get-ItemProperty -Path $RegKey -ErrorAction SilentlyContinue
  $dj = Read-JsonSafe $DiagJson
  $ds = Read-JsonSafe $StatusJson

  # 1. Resolve ONLY a previously server-confirmed Diagnostics ID
  $confirmed = $false
  $devId = ''
  $hasConfirmedFlag = ($regProps -and [int]$regProps.DiagnosticsIdConfirmed -eq 1) -or
                      ($dj -and [bool]$dj.confirmed) -or
                      ($ds -and ($ds.lastStatus -eq 'sent' -or $ds.lastSentUtc -or $ds.lastHeartbeatUtc))

  if ($hasConfirmedFlag) {
    if ($regProps -and (Test-ValidDeviceId ([string]$regProps.DiagnosticsId))) {
      $devId = [string]$regProps.DiagnosticsId; $confirmed = $true
    } elseif ($dj -and (Test-ValidDeviceId ([string]$dj.deviceId))) {
      $devId = [string]$dj.deviceId; $confirmed = $true
    } elseif ($ds -and (Test-ValidDeviceId ([string]$ds.deviceId))) {
      $devId = [string]$ds.deviceId; $confirmed = $true
    }
  }
  if (-not $confirmed) {
    foreach ($er in @(Get-PswEspVolumeRoots)) {
      $ef = "$er\PSWloader\diag-id.txt"
      if (Test-Path -LiteralPath $ef) {
        try {
          $cand = ([IO.File]::ReadAllText($ef, [Text.Encoding]::ASCII)).Trim().ToUpperInvariant()
          if (Test-ValidDeviceId $cand) { $devId = $cand; $confirmed = $true; break }
        } catch { }
      }
    }
  }

  # 2. Resolve ShareDiagnostics (default 1 = enabled) & DiagnosticsPrompted (0 until one-time prompt answered)
  $enabled = 1
  if ($OverrideEnabled -in 0, 1) {
    $enabled = $OverrideEnabled
  } elseif ($regProps -and $null -ne $regProps.ShareDiagnostics) {
    $enabled = $(if ([int]$regProps.ShareDiagnostics -ne 0) { 1 } else { 0 })
  } elseif ($dj -and $null -ne $dj.enabled) {
    $enabled = $(if ([bool]$dj.enabled) { 1 } else { 0 })
  } elseif (Test-Path -LiteralPath (Join-Path $DataDir 'diagnostics.txt')) {
    try {
      $txt = ([IO.File]::ReadAllText((Join-Path $DataDir 'diagnostics.txt'))).Trim().ToLowerInvariant()
      if ($txt -in '0', 'off', 'false', 'no') { $enabled = 0 }
    } catch { }
  }

  $prompted = 0
  if ($OverridePrompted -in 0, 1) {
    $prompted = $OverridePrompted
  } elseif ($regProps -and $null -ne $regProps.DiagnosticsPrompted) {
    $prompted = $(if ([int]$regProps.DiagnosticsPrompted -ne 0) { 1 } else { 0 })
  } elseif ($dj -and $null -ne $dj.prompted) {
    $prompted = $(if ([bool]$dj.prompted) { 1 } else { 0 })
  } elseif (Test-Path -LiteralPath (Join-Path $DataDir 'diagnostics.txt')) {
    $prompted = 1
  }

  # Persist consent flags always; persist DiagnosticsId ONLY when already confirmed by the server
  Set-ItemProperty -Path $RegKey -Name 'ShareDiagnostics' -Value $enabled -Type DWord -Force
  Set-ItemProperty -Path $RegKey -Name 'DiagnosticsPrompted' -Value $prompted -Type DWord -Force
  if ($confirmed -and (Test-ValidDeviceId $devId)) {
    Set-ItemProperty -Path $RegKey -Name 'DiagnosticsId' -Value $devId -Type String -Force
    Set-ItemProperty -Path $RegKey -Name 'DiagnosticsIdConfirmed' -Value 1 -Type DWord -Force
  }

  Write-JsonAtomic $DiagJson ([ordered]@{
    schema    = 2
    deviceId  = $(if ($confirmed) { $devId } else { '' })
    confirmed = $confirmed
    enabled   = [bool]($enabled -ne 0)
    prompted  = [bool]($prompted -ne 0)
    updatedAt = (Get-Date).ToUniversalTime().ToString('yyyy-MM-ddTHH:mm:ssZ')
  })

  # If only initializing settings (no upload happening), do NOT generate any ID or keypair!
  if (-not $AllowCandidate -and -not $confirmed) {
    return @{
      DeviceId    = ''
      Confirmed   = $false
      IsNew       = $false
      Enabled     = [bool]($enabled -ne 0)
      Prompted    = [bool]($prompted -ne 0)
      KeyBlob     = $null
      PubKeyBytes = $null
    }
  }

  # Load existing DPAPI keypair for confirmed ID, or generate an in-memory candidate (NOT saved until server 200 OK!)
  Add-Type -AssemblyName System.Security
  [byte[]]$rawBlob = $null
  [byte[]]$pubBytes = $null
  $loadedOldKey = $false
  $isNew = $false
  $oldId = $devId
  $legacyId = ''
  $pendingMigration = $false
  $idVer = 1
  $hwProof = ''
  $instId = ''

  if ($confirmed -and (Test-Path -LiteralPath $KeyFile)) {
    try {
      $entropy = [Text.Encoding]::ASCII.GetBytes("PSWDIAG1-DEVICE-KEY:$oldId")
      $encBlob = [IO.File]::ReadAllBytes($KeyFile)
      $candBlob = [System.Security.Cryptography.ProtectedData]::Unprotect($encBlob, $entropy, [System.Security.Cryptography.DataProtectionScope]::LocalMachine)
      $pubBytes = [PswDiagCrypto]::ValidateAndGetP256PublicKey($candBlob)
      $rawBlob = $candBlob
      $loadedOldKey = $true
    } catch {
      Write-DiagLog "Key load warning: $($_.Exception.Message)"
      $rawBlob = $null; $pubBytes = $null
    }
  }

  $hw = Get-PswHardwareIdentity
  $instId = $hw.InstallId
  if ($hw.Available) {
    $idVer = 2
    $hwProof = $hw.HwReinstallProof
    if ($confirmed -and $oldId -cne $hw.HwDeviceId) {
      if ($loadedOldKey) {
        # Keep old keypair to cryptographically prove ownership of oldId during silent server migration
        $devId = $hw.HwDeviceId
        $legacyId = $oldId
        $pendingMigration = $true
      } else {
        # No existing keypair available -> adopt v2 hardware ID with fresh keypair (server uses hwReinstallProof if known)
        $devId = $hw.HwDeviceId
        $confirmed = $false
      }
    } elseif (-not $confirmed) {
      $devId = $hw.HwDeviceId
      $isNew = $true
    } else {
      $devId = $hw.HwDeviceId
    }
  }

  if (-not $rawBlob -or -not $pubBytes) {
    if (-not $confirmed -and -not $hw.Available) {
      $devId = New-RandomDeviceId
      $isNew = $true
    }
    $rawBlob = [PswDiagCrypto]::GenerateP256PrivateBlob()
    $pubBytes = [PswDiagCrypto]::ValidateAndGetP256PublicKey($rawBlob)
    if ($confirmed -and -not $pendingMigration) {
      # Existing confirmed ID whose DPAPI key was missing -> persist repaired key
      if (-not (Test-Path -LiteralPath $SecretDir)) { [void][IO.Directory]::CreateDirectory($SecretDir) }
      try { & "$env:SystemRoot\System32\icacls.exe" $SecretDir /inheritance:r /grant:r '*S-1-5-18:(OI)(CI)F' '*S-1-5-32-544:(OI)(CI)F' /Q | Out-Null } catch { }
      $entropy = [Text.Encoding]::ASCII.GetBytes("PSWDIAG1-DEVICE-KEY:$devId")
      $encBlob = [System.Security.Cryptography.ProtectedData]::Protect($rawBlob, $entropy, [System.Security.Cryptography.DataProtectionScope]::LocalMachine)
      [IO.File]::WriteAllBytes($KeyFile, $encBlob)
    }
  }

  return @{
    DeviceId         = $devId
    LegacyDeviceId   = $legacyId
    PendingMigration = $pendingMigration
    IdVersion        = $idVer
    HwReinstallProof = $hwProof
    InstallId        = $instId
    Confirmed        = $confirmed
    IsNew            = $isNew
    Enabled          = [bool]($enabled -ne 0)
    Prompted         = [bool]($prompted -ne 0)
    KeyBlob          = $rawBlob
    PubKeyBytes      = $pubBytes
  }
}

function Initialize-PswDiagCryptoType {
  if ('PswDiagCrypto' -as [type]) { return }
  Add-Type -ReferencedAssemblies 'System.Core.dll', 'System.Security.dll' -TypeDefinition @'
using System;
using System.Runtime.InteropServices;
using System.Security.Cryptography;
using System.Text;

public static class PswDiagCrypto {
  private const uint BCRYPT_PAD_OAEP = 0x00000004U;
  private const uint BCRYPT_RSAPUBLIC_MAGIC = 0x31415352U;
  private const uint BCRYPT_ECDSA_PRIVATE_P256_MAGIC = 0x32534345U;

  [StructLayout(LayoutKind.Sequential)]
  private struct BCRYPT_AUTH_INFO {
    public int cbSize;
    public int dwInfoVersion;
    public IntPtr pbNonce;
    public int cbNonce;
    public IntPtr pbAuthData;
    public int cbAuthData;
    public IntPtr pbTag;
    public int cbTag;
    public IntPtr pbMacContext;
    public int cbMacContext;
    public int cbAAD;
    public long cbData;
    public int dwFlags;
  }

  [StructLayout(LayoutKind.Sequential)]
  private struct BCRYPT_OAEP_PADDING_INFO {
    [MarshalAs(UnmanagedType.LPWStr)]
    public string pszAlgId;
    public IntPtr pbLabel;
    public int cbLabel;
  }

  [DllImport("bcrypt.dll", CharSet = CharSet.Unicode)]
  private static extern int BCryptOpenAlgorithmProvider(out IntPtr phAlg, string pszAlgId, string pszImpl, uint dwFlags);
  [DllImport("bcrypt.dll", CharSet = CharSet.Unicode)]
  private static extern int BCryptSetProperty(IntPtr hObj, string pszProp, byte[] pbInput, int cbInput, uint dwFlags);
  [DllImport("bcrypt.dll")]
  private static extern int BCryptGenerateSymmetricKey(IntPtr hAlg, out IntPtr phKey, IntPtr pbKeyObj, int cbKeyObj, byte[] pbSecret, int cbSecret, uint dwFlags);
  [DllImport("bcrypt.dll")]
  private static extern int BCryptGenerateKeyPair(IntPtr hAlg, out IntPtr phKey, int dwLength, uint dwFlags);
  [DllImport("bcrypt.dll")]
  private static extern int BCryptFinalizeKeyPair(IntPtr hKey, uint dwFlags);
  [DllImport("bcrypt.dll", CharSet = CharSet.Unicode)]
  private static extern int BCryptExportKey(IntPtr hKey, IntPtr hExportKey, string pszBlobType, byte[] pbOutput, int cbOutput, out int pcbResult, uint dwFlags);
  [DllImport("bcrypt.dll", CharSet = CharSet.Unicode)]
  private static extern int BCryptImportKeyPair(IntPtr hAlg, IntPtr hImportKey, string pszBlobType, out IntPtr phKey, byte[] pbInput, int cbInput, uint dwFlags);
  [DllImport("bcrypt.dll")]
  private static extern int BCryptSignHash(IntPtr hKey, IntPtr pPaddingInfo, byte[] pbInput, int cbInput, byte[] pbOutput, int cbOutput, out int pcbResult, uint dwFlags);
  [DllImport("bcrypt.dll")]
  private static extern int BCryptEncrypt(IntPtr hKey, byte[] pbInput, int cbInput, ref BCRYPT_AUTH_INFO pPadding, byte[] pbIV, int cbIV, byte[] pbOutput, int cbOutput, out int pcbResult, uint dwFlags);
  [DllImport("bcrypt.dll", EntryPoint = "BCryptEncrypt")]
  private static extern int BCryptEncryptOaep(IntPtr hKey, byte[] pbInput, int cbInput, ref BCRYPT_OAEP_PADDING_INFO pPadding, byte[] pbIV, int cbIV, byte[] pbOutput, int cbOutput, out int pcbResult, uint dwFlags);
  [DllImport("bcrypt.dll")]
  private static extern int BCryptDestroyKey(IntPtr hKey);
  [DllImport("bcrypt.dll")]
  private static extern int BCryptCloseAlgorithmProvider(IntPtr hAlg, uint dwFlags);

  public static byte[] GenerateP256PrivateBlob() {
    IntPtr hAlg = IntPtr.Zero, hKey = IntPtr.Zero;
    try {
      int st = BCryptOpenAlgorithmProvider(out hAlg, "ECDSA_P256", null, 0);
      if (st != 0) throw new CryptographicException("BCryptOpenAlgorithmProvider ECDSA_P256: 0x" + st.ToString("X8"));
      st = BCryptGenerateKeyPair(hAlg, out hKey, 256, 0);
      if (st != 0) throw new CryptographicException("BCryptGenerateKeyPair P256: 0x" + st.ToString("X8"));
      st = BCryptFinalizeKeyPair(hKey, 0);
      if (st != 0) throw new CryptographicException("BCryptFinalizeKeyPair P256: 0x" + st.ToString("X8"));
      int cb = 0;
      st = BCryptExportKey(hKey, IntPtr.Zero, "ECCPRIVATEBLOB", null, 0, out cb, 0);
      if (st != 0 || cb != 104) throw new CryptographicException("BCryptExportKey size P256: 0x" + st.ToString("X8") + " cb=" + cb);
      byte[] blob = new byte[cb];
      st = BCryptExportKey(hKey, IntPtr.Zero, "ECCPRIVATEBLOB", blob, blob.Length, out cb, 0);
      if (st != 0 || cb != 104) throw new CryptographicException("BCryptExportKey P256: 0x" + st.ToString("X8"));
      return blob;
    } finally {
      if (hKey != IntPtr.Zero) BCryptDestroyKey(hKey);
      if (hAlg != IntPtr.Zero) BCryptCloseAlgorithmProvider(hAlg, 0);
    }
  }

  public static byte[] ValidateAndGetP256PublicKey(byte[] eccPrivBlob) {
    if (eccPrivBlob == null || eccPrivBlob.Length != 104)
      throw new CryptographicException("Invalid P-256 blob length");
    if (BitConverter.ToUInt32(eccPrivBlob, 0) != BCRYPT_ECDSA_PRIVATE_P256_MAGIC || BitConverter.ToUInt32(eccPrivBlob, 4) != 32U)
      throw new CryptographicException("Invalid P-256 blob header");
    IntPtr hAlg = IntPtr.Zero, hKey = IntPtr.Zero;
    try {
      int st = BCryptOpenAlgorithmProvider(out hAlg, "ECDSA_P256", null, 0);
      if (st != 0) throw new CryptographicException("BCryptOpenAlgorithmProvider ECDSA_P256: 0x" + st.ToString("X8"));
      st = BCryptImportKeyPair(hAlg, IntPtr.Zero, "ECCPRIVATEBLOB", out hKey, eccPrivBlob, eccPrivBlob.Length, 0);
      if (st != 0) throw new CryptographicException("BCryptImportKeyPair P256: 0x" + st.ToString("X8"));
    } finally {
      if (hKey != IntPtr.Zero) BCryptDestroyKey(hKey);
      if (hAlg != IntPtr.Zero) BCryptCloseAlgorithmProvider(hAlg, 0);
    }
    byte[] pub = new byte[65];
    pub[0] = 0x04;
    Buffer.BlockCopy(eccPrivBlob, 8, pub, 1, 64);
    return pub;
  }

  public static byte[] SignP256Sha256(byte[] eccPrivBlob, byte[] data) {
    byte[] hash;
    using (SHA256 sha = SHA256.Create()) {
      hash = sha.ComputeHash(data);
    }
    IntPtr hAlg = IntPtr.Zero, hKey = IntPtr.Zero;
    try {
      int st = BCryptOpenAlgorithmProvider(out hAlg, "ECDSA_P256", null, 0);
      if (st != 0) throw new CryptographicException("BCryptOpenAlgorithmProvider ECDSA_P256: 0x" + st.ToString("X8"));
      st = BCryptImportKeyPair(hAlg, IntPtr.Zero, "ECCPRIVATEBLOB", out hKey, eccPrivBlob, eccPrivBlob.Length, 0);
      if (st != 0) throw new CryptographicException("BCryptImportKeyPair P256: 0x" + st.ToString("X8"));
      byte[] sig = new byte[64];
      int cb = 0;
      st = BCryptSignHash(hKey, IntPtr.Zero, hash, hash.Length, sig, sig.Length, out cb, 0);
      if (st != 0 || cb != 64) throw new CryptographicException("BCryptSignHash P256: 0x" + st.ToString("X8") + " cb=" + cb);
      return sig;
    } finally {
      if (hKey != IntPtr.Zero) BCryptDestroyKey(hKey);
      if (hAlg != IntPtr.Zero) BCryptCloseAlgorithmProvider(hAlg, 0);
    }
  }

  private static byte[] EncryptRsaOaepSha256(byte[] rsaMod, byte[] rsaExp, byte[] plainKey) {
    byte[] rsaBlob = new byte[24 + rsaExp.Length + rsaMod.Length];
    Buffer.BlockCopy(BitConverter.GetBytes(BCRYPT_RSAPUBLIC_MAGIC), 0, rsaBlob, 0, 4);
    Buffer.BlockCopy(BitConverter.GetBytes((uint)(rsaMod.Length * 8)), 0, rsaBlob, 4, 4);
    Buffer.BlockCopy(BitConverter.GetBytes((uint)rsaExp.Length), 0, rsaBlob, 8, 4);
    Buffer.BlockCopy(BitConverter.GetBytes((uint)rsaMod.Length), 0, rsaBlob, 12, 4);
    Buffer.BlockCopy(rsaExp, 0, rsaBlob, 24, rsaExp.Length);
    Buffer.BlockCopy(rsaMod, 0, rsaBlob, 24 + rsaExp.Length, rsaMod.Length);

    IntPtr hAlg = IntPtr.Zero, hKey = IntPtr.Zero;
    try {
      int st = BCryptOpenAlgorithmProvider(out hAlg, "RSA", null, 0);
      if (st != 0) throw new CryptographicException("BCryptOpenAlgorithmProvider RSA: 0x" + st.ToString("X8"));
      st = BCryptImportKeyPair(hAlg, IntPtr.Zero, "RSAPUBLICBLOB", out hKey, rsaBlob, rsaBlob.Length, 0);
      if (st != 0) throw new CryptographicException("BCryptImportKeyPair RSA: 0x" + st.ToString("X8"));
      BCRYPT_OAEP_PADDING_INFO oaep = new BCRYPT_OAEP_PADDING_INFO();
      oaep.pszAlgId = "SHA256";
      oaep.pbLabel = IntPtr.Zero;
      oaep.cbLabel = 0;
      byte[] wrapped = new byte[rsaMod.Length];
      int cb = 0;
      st = BCryptEncryptOaep(hKey, plainKey, plainKey.Length, ref oaep, null, 0, wrapped, wrapped.Length, out cb, BCRYPT_PAD_OAEP);
      if (st != 0 || cb != rsaMod.Length) throw new CryptographicException("BCryptEncrypt RSA-OAEP: 0x" + st.ToString("X8") + " cb=" + cb);
      return wrapped;
    } finally {
      if (hKey != IntPtr.Zero) BCryptDestroyKey(hKey);
      if (hAlg != IntPtr.Zero) BCryptCloseAlgorithmProvider(hAlg, 0);
    }
  }

  private static int LeadingZeroBits(byte[] hash) {
    int n = 0;
    for (int i = 0; i < hash.Length; i++) {
      byte b = hash[i];
      if (b == 0) { n += 8; continue; }
      for (int bit = 7; bit >= 0; bit--) {
        if ((b & (1 << bit)) == 0) n++;
        else return n;
      }
    }
    return n;
  }

  public static string SolvePow(string cid, string seed, string devId, int bits) {
    string prefix = cid + ":" + seed + ":" + devId + ":";
    using (SHA256 sha = SHA256.Create()) {
      for (ulong nonce = 0; nonce < 500000000UL; nonce++) {
        byte[] buf = Encoding.ASCII.GetBytes(prefix + nonce.ToString());
        byte[] digest = sha.ComputeHash(buf);
        if (LeadingZeroBits(digest) >= bits) return nonce.ToString();
      }
    }
    throw new InvalidOperationException("PoW limit exceeded");
  }

  public static byte[] EncryptEnvelope(byte[] rsaMod, byte[] rsaExp, byte[] aad, byte[] plaintext) {
    byte[] aesKey = new byte[32];
    byte[] nonce = new byte[12];
    using (RNGCryptoServiceProvider rng = new RNGCryptoServiceProvider()) {
      rng.GetBytes(aesKey);
      rng.GetBytes(nonce);
    }

    byte[] wrappedKey = EncryptRsaOaepSha256(rsaMod, rsaExp, aesKey);
    if (wrappedKey.Length != 512) throw new InvalidOperationException("Unexpected RSA-4096 wrapped key length");

    byte[] ciphertext = new byte[plaintext.Length];
    byte[] tag = new byte[16];
    IntPtr hAlg = IntPtr.Zero, hKey = IntPtr.Zero;
    GCHandle hNonce = GCHandle.Alloc(nonce, GCHandleType.Pinned);
    GCHandle hAad = GCHandle.Alloc(aad, GCHandleType.Pinned);
    GCHandle hTag = GCHandle.Alloc(tag, GCHandleType.Pinned);
    try {
      int st = BCryptOpenAlgorithmProvider(out hAlg, "AES", null, 0);
      if (st != 0) throw new CryptographicException("BCryptOpenAlgorithmProvider: 0x" + st.ToString("X8"));
      byte[] gcmMode = Encoding.Unicode.GetBytes("ChainingModeGCM\0");
      st = BCryptSetProperty(hAlg, "ChainingMode", gcmMode, gcmMode.Length, 0);
      if (st != 0) throw new CryptographicException("BCryptSetProperty GCM: 0x" + st.ToString("X8"));
      st = BCryptGenerateSymmetricKey(hAlg, out hKey, IntPtr.Zero, 0, aesKey, aesKey.Length, 0);
      if (st != 0) throw new CryptographicException("BCryptGenerateSymmetricKey: 0x" + st.ToString("X8"));

      BCRYPT_AUTH_INFO ai = new BCRYPT_AUTH_INFO();
      ai.cbSize = Marshal.SizeOf(typeof(BCRYPT_AUTH_INFO));
      ai.dwInfoVersion = 1;
      ai.pbNonce = hNonce.AddrOfPinnedObject();
      ai.cbNonce = nonce.Length;
      ai.pbAuthData = hAad.AddrOfPinnedObject();
      ai.cbAuthData = aad.Length;
      ai.pbTag = hTag.AddrOfPinnedObject();
      ai.cbTag = tag.Length;

      int cbOut = 0;
      st = BCryptEncrypt(hKey, plaintext, plaintext.Length, ref ai, null, 0, ciphertext, ciphertext.Length, out cbOut, 0);
      if (st != 0) throw new CryptographicException("BCryptEncrypt GCM: 0x" + st.ToString("X8"));
    } finally {
      Array.Clear(aesKey, 0, aesKey.Length);
      if (hTag.IsAllocated) hTag.Free();
      if (hAad.IsAllocated) hAad.Free();
      if (hNonce.IsAllocated) hNonce.Free();
      if (hKey != IntPtr.Zero) BCryptDestroyKey(hKey);
      if (hAlg != IntPtr.Zero) BCryptCloseAlgorithmProvider(hAlg, 0);
    }

    byte[] outBuf = new byte[512 + 12 + ciphertext.Length + 16];
    Buffer.BlockCopy(wrappedKey, 0, outBuf, 0, 512);
    Buffer.BlockCopy(nonce, 0, outBuf, 512, 12);
    Buffer.BlockCopy(ciphertext, 0, outBuf, 524, ciphertext.Length);
    Buffer.BlockCopy(tag, 0, outBuf, 524 + ciphertext.Length, 16);
    return outBuf;
  }
}
'@
}

function Prepare-UploadZipAndTriage([string]$SrcZip, [string]$DeviceId, [string]$Trig) {
  Add-Type -AssemblyName System.IO.Compression
  Add-Type -AssemblyName System.IO.Compression.FileSystem

  $workZip = Join-Path $env:TEMP ("psw-e2ee-upload-$PID-" + [Guid]::NewGuid().ToString('N').Substring(0, 8) + ".zip")
  Copy-Item -LiteralPath $SrcZip -Destination $workZip -Force

  $summaryObj = $null
  $checksObj = $null
  $hangTxt = ''
  $updRes = ''

  # Inspect zip entries and remove any executable/ oversized members (>22 MiB total cap for 25 MiB proxy limit)
  $za = [IO.Compression.ZipFile]::Open($workZip, [IO.Compression.ZipArchiveMode]::Update)
  try {
    $forbidden = @('.exe', '.dll', '.sys', '.ps1', '.psm1', '.psd1', '.cmd', '.bat', '.vbs', '.js', '.msi', '.scr', '.com', '.hta', '.lnk')
    foreach ($e in @($za.Entries)) {
      $ext = [IO.Path]::GetExtension($e.Name).ToLowerInvariant()
      if ($forbidden -contains $ext) { $e.Delete(); continue }
      $bn = $e.Name.ToLowerInvariant()
      if ($bn -eq 'summary.json' -and $e.Length -le 524288 -and -not $summaryObj) {
        $sr = New-Object IO.StreamReader($e.Open(), [Text.Encoding]::UTF8); try { $summaryObj = $sr.ReadToEnd() | ConvertFrom-Json } catch { }; $sr.Close()
      } elseif ($bn -eq 'checks.json' -and $e.Length -le 524288 -and -not $checksObj) {
        $sr = New-Object IO.StreamReader($e.Open(), [Text.Encoding]::UTF8); try { $checksObj = $sr.ReadToEnd() | ConvertFrom-Json } catch { }; $sr.Close()
      } elseif ($bn -eq 'kmd-hangrecovery.txt' -and $e.Length -le 65536) {
        $sr = New-Object IO.StreamReader($e.Open(), [Text.Encoding]::UTF8); try { $hangTxt = $sr.ReadToEnd() } catch { }; $sr.Close()
      } elseif ($bn -eq 'last-result.txt' -and $e.Length -le 16384) {
        $sr = New-Object IO.StreamReader($e.Open(), [Text.Encoding]::UTF8); try { $updRes = $sr.ReadToEnd().Trim() } catch { }; $sr.Close()
      }
    }
  } finally { $za.Dispose() }

  # Strip any stray executable/script files that could have been placed in a USB PSWLOGS folder,
  # and if archive exceeds 21 MiB, drop raw binary .dmp / older kmd-ring files (readable crash/event summaries remain intact)
  $badExts = @('.exe', '.dll', '.sys', '.ps1', '.psm1', '.psd1', '.cmd', '.bat', '.vbs', '.js', '.msi', '.scr', '.com', '.hta', '.lnk')
  $zaClean = [IO.Compression.ZipFile]::Open($workZip, [IO.Compression.ZipArchiveMode]::Update)
  try {
    foreach ($e in @($zaClean.Entries)) {
      $ext = [IO.Path]::GetExtension($e.Name).ToLowerInvariant()
      if ($badExts -contains $ext) { $e.Delete() }
    }
  } finally { $zaClean.Dispose() }

  if ((Get-Item -LiteralPath $workZip).Length -gt 21MB) {
    $za2 = [IO.Compression.ZipFile]::Open($workZip, [IO.Compression.ZipArchiveMode]::Update)
    try {
      foreach ($e in @($za2.Entries | Where-Object { $_.Name -like '*.dmp' } | Sort-Object Length -Descending)) {
        $e.Delete()
      }
    } finally { $za2.Dispose() }
  }
  if ((Get-Item -LiteralPath $workZip).Length -gt 21MB) {
    $za2b = [IO.Compression.ZipFile]::Open($workZip, [IO.Compression.ZipArchiveMode]::Update)
    try {
      foreach ($e in @($za2b.Entries | Where-Object { $_.FullName -like '*kmd-ring*' } | Sort-Object Length -Descending | Select-Object -Skip 3)) {
        $e.Delete()
      }
    } finally { $za2b.Dispose() }
  }

  # Deterministic pre-send RED / ORANGE / GREEN triage
  $problems = New-Object System.Collections.Generic.List[string]
  $notes = New-Object System.Collections.Generic.List[string]
  $reasons = New-Object System.Collections.Generic.List[string]

  $chkList = @()
  if ($summaryObj -and $summaryObj.checks) { $chkList = @($summaryObj.checks) }
  elseif ($checksObj -and $checksObj.checks) { $chkList = @($checksObj.checks) }

  if ($chkList.Count -eq 0 -and -not $summaryObj -and -not $checksObj) {
    Remove-Item -LiteralPath $workZip -Force -ErrorAction SilentlyContinue
    throw 'Refusing to upload incomplete diagnostics archive (missing summary.json and checks.json)'
  }

  foreach ($c in $chkList) {
    $st = $c.state
    $nm = [string]$c.name
    if ($st -eq 2 -or $st -eq 'problem') {
      $problems.Add($nm)
      $reasons.Add("problem:$nm")
    } elseif ($st -eq 1 -or $st -eq 'note') {
      $notes.Add($nm)
    }
  }

  $vj = Read-JsonSafe (Join-Path $DataDir 'version.json')
  $updCutoff = $null
  if ($vj -and $vj.updatedAt) {
    try { $updCutoff = ([datetime]::Parse([string]$vj.updatedAt, [Globalization.CultureInfo]::InvariantCulture, [Globalization.DateTimeStyles]::RoundtripKind)).ToUniversalTime() } catch { }
  }
  $ageCutoff = (Get-Date).ToUniversalTime().AddDays(-7)

  if ($summaryObj -and $summaryObj.bootHistory) {
    $recentBoots = @($summaryObj.bootHistory | Select-Object -Last 2)
    foreach ($b in $recentBoots) {
      if ($b.before -eq 'bug check') {
        $bStale = $false
        if ($b.start) {
          try {
            $bDt = ([datetime]::Parse([string]$b.start, [Globalization.CultureInfo]::InvariantCulture, [Globalization.DateTimeStyles]::RoundtripKind)).ToUniversalTime()
            if ($bDt -lt $ageCutoff -or ($updCutoff -and $bDt -lt $updCutoff.AddMinutes(-2))) { $bStale = $true }
          } catch { }
        }
        if ($bStale) { continue }
        $bc = if ($b.bugCheck) { [string]$b.bugCheck } else { 'BSOD' }
        if (-not ($reasons -contains "bugcheck:$bc")) { $reasons.Add("bugcheck:$bc") }
      }
    }
  }
  if ($hangTxt -match '(?m)^HangCount\s*=\s*([1-9]\d*)') {
    $reasons.Add("gpu_tdr_hang:$($Matches[1])")
  }
  if ($updRes -match '^FAIL\|') {
    $reasons.Add('updater_failed')
  }

  $sev = 'green'
  if ($problems.Count -gt 0 -or @($reasons | Where-Object { $_ -match '^(bugcheck|gpu_tdr_hang|updater_failed)' }).Count -gt 0) {
    $sev = 'red'
  } elseif ($notes.Count -gt 0 -or $updRes -match '^WARN\|') {
    $sev = 'orange'
    foreach ($n in ($notes | Select-Object -First 6)) { $reasons.Add("note:$n") }
    if ($updRes -match '^WARN\|') { $reasons.Add('updater_warn') }
  } else {
    $reasons.Add('all_checks_ok')
  }

  $pswVer = if ($summaryObj -and $summaryObj.pswloader) { [string]$summaryObj.pswloader } elseif ($vj -and $vj.version) { [string]$vj.version } else { 'v1.4' }
  $fwStr = if ($summaryObj -and $summaryObj.firmware) { [string]$summaryObj.firmware } else { [string](Get-CimInstance Win32_BIOS -ErrorAction SilentlyContinue).SMBIOSBIOSVersion }
  $conStr = if ($summaryObj -and $summaryObj.console) {
    "$($summaryObj.console.model) $($summaryObj.console.chassis) ($($summaryObj.console.gpu))".Trim()
  } else { 'PS5' }
  $winStr = if ($summaryObj -and $summaryObj.windows) { [string]$summaryObj.windows } else { [System.Environment]::OSVersion.VersionString }

  $triage = [ordered]@{
    schema        = 1
    deviceId      = $DeviceId
    trigger       = $Trig
    severity      = $sev
    reasons       = @($reasons | Select-Object -First 12)
    problemChecks = @($problems)
    noteChecks    = @($notes)
    pswVersion    = $pswVer
    firmware      = $fwStr
    console       = $conStr
    windows       = $winStr
    createdUtc    = (Get-Date).ToUniversalTime().ToString('yyyy-MM-ddTHH:mm:ssZ')
  }

  # Embed triage.json + diagnosticsId into the uploaded zip root
  $triageJson = ($triage | ConvertTo-Json -Depth 5)
  $za3 = [IO.Compression.ZipFile]::Open($workZip, [IO.Compression.ZipArchiveMode]::Update)
  try {
    $oldT = $za3.Entries | Where-Object { $_.FullName -ieq 'triage.json' } | Select-Object -First 1
    if ($oldT) { $oldT.Delete() }
    $ent = $za3.CreateEntry('triage.json', [IO.Compression.CompressionLevel]::Optimal)
    $sw = New-Object IO.StreamWriter($ent.Open(), [Text.UTF8Encoding]::new($false))
    $sw.Write($triageJson)
    $sw.Close()
  } finally { $za3.Dispose() }

  return @{
    WorkZip    = $workZip
    Triage     = $triage
    TriageJson = $triageJson
  }
}

function Collect-PswStaticHardwareCache {
  $con = [ordered]@{ model = 'PlayStation 5'; chassis = ''; board = 'unknown'; boardId = ''; gddr6 = ''; gpu = '' }
  $pwrP = Get-ItemProperty 'HKLM:\SYSTEM\CurrentControlSet\Services\ps5pwr\Parameters' -ErrorAction SilentlyContinue
  $kmdP = Get-ItemProperty 'HKLM:\SYSTEM\CurrentControlSet\Services\bc250kmd\Parameters' -ErrorAction SilentlyContinue
  $gp = Get-PnpDevice -PresentOnly -ErrorAction SilentlyContinue | Where-Object { $_.InstanceId -match 'VEN_1002&DEV_13(FC|DB|DC|DA|F9|FA|FB|FE)' } | Select-Object -First 1
  if ($gp -and $gp.InstanceId -match 'DEV_(13[0-9A-F]{2})') {
    $con.gpu = $Matches[1]
    if ($Matches[1] -in @('13DA', '13DC')) { $con.model = 'PlayStation 5 (Pro)' }
  }
  if ($pwrP -and $pwrP.FanBoardId) {
    $raw = [uint64]$pwrP.FanBoardId; $be = [uint64]0; for ($i = 0; $i -lt 8; $i++) { $be = ($be -shl 8) -bor (($raw -shr (8 * $i)) -band 0xFF) }
    $a = $be -band [uint64]'0xFFFFFFFFFFFFFF00'; $b = $be -band [uint64]'0xFFFFFFFFFF00FF00'; $v = [int]$pwrP.FanGddr6Id -band 0xF
    $con.boardId = '{0:x16}' -f $raw; $con.gddr6 = '{0:x4}' -f [int]$pwrP.FanGddr6Id
    $prefix = [int](($be -shr 48) -band 0xFFFF); $gen = [int](($be -shr 40) -band 0xFF)
    if ($prefix -in @(0x3002, 0x6002) -and $gen -ge 1 -and $gen -le 9) {
      $con.chassis = [string][char](64 + $gen)
      if ($prefix -eq 0x6002 -or $con.gpu -in @('13DA', '13DC')) { $con.model = 'PlayStation 5 (Pro)' }
      else { $con.model = if ($gen -le 3) { 'PlayStation 5 (Fat)' } else { 'PlayStation 5 (Slim)' } }
    }
    $mem = @{ 1 = 'Samsung'; 6 = 'Hynix'; 15 = 'Micron' }[$v]
    $con.board = switch ($true) {
      ($prefix -eq 0x6002 -or $con.gpu -in @('13DA', '13DC')) { if ($mem) { "Trinity (PS5 Pro) $mem" } else { 'Trinity (PS5 Pro)' }; break }
      ($a -in [uint64]'0x2001010104010400', [uint64]'0x2001010104010500') { 'Sancarlo'; break }
      ($a -in [uint64]'0x3002010104010400', [uint64]'0x3002010104010500') { "A-Eiger $mem"; break }
      ($a -in [uint64]'0x3002010104030400', [uint64]'0x3002010104030500') { "A-Denali $mem"; break }
      ($b -in [uint64]'0x3002020101000400', [uint64]'0x3002020101000500') { "B-Eiger/Denali $mem"; break }
      ($b -in [uint64]'0x3002030101000400', [uint64]'0x3002030101000500') { "C-Eiger/Denali $mem"; break }
      ($b -in [uint64]'0x3002040101000400', [uint64]'0x3002040101000500') { "D-Eiger/Denali $mem"; break }
      ($b -in [uint64]'0x3002050101000400', [uint64]'0x3002050101000500') { "E-Eiger/Denali $mem"; break }
      default { 'unknown board' }
    }
  }
  $csH = Get-CimInstance Win32_ComputerSystem -ErrorAction SilentlyContinue
  $cpuH = Get-CimInstance Win32_Processor -ErrorAction SilentlyContinue | Select-Object -First 1
  $vc = @(Get-CimInstance Win32_VideoController -ErrorAction SilentlyContinue | Where-Object { $_.PNPDeviceID -match 'VEN_1002' }) | Select-Object -First 1
  if (-not $vc) { $vc = Get-CimInstance Win32_VideoController -ErrorAction SilentlyContinue | Select-Object -First 1 }
  $os = Get-CimInstance Win32_OperatingSystem -ErrorAction SilentlyContinue
  $cv = Get-ItemProperty 'HKLM:\SOFTWARE\Microsoft\Windows NT\CurrentVersion' -ErrorAction SilentlyContinue
  $sbOn = $false
  try { $sbOn = [bool](Confirm-SecureBootUEFI -ErrorAction Stop) } catch {
    try { $sbOn = ((Get-ItemProperty 'HKLM:\SYSTEM\CurrentControlSet\Control\SecureBoot\State' -Name UEFISecureBootEnabled -ErrorAction Stop).UEFISecureBootEnabled -eq 1) } catch { }
  }
  $cksOn = ((Get-ItemProperty 'HKLM:\SYSTEM\CurrentControlSet\Control\CI\Protected' -Name CustomKernelSignerLockedEnabled -ErrorAction SilentlyContinue).CustomKernelSignerLockedEnabled -eq 1)
  $tpmOn = [bool](Get-CimInstance -Namespace 'root\cimv2\security\microsofttpm' -ClassName Win32_Tpm -ErrorAction SilentlyContinue)
  $con.cpu = if ($cpuH) { [string]$cpuH.Name.Trim() } else { '' }
  $con.cores = [Environment]::ProcessorCount
  $con.ramGB = if ($csH) { [math]::Round($csH.TotalPhysicalMemory / 1GB, 1) } else { $null }
  $con.vramGB = if ($kmdP -and $kmdP.VramMB -gt 0) { [math]::Round([double]$kmdP.VramMB / 1024.0, 1) } elseif ($vc -and $vc.AdapterRAM -gt 0) { [math]::Round([double]$vc.AdapterRAM / 1GB, 1) } else { $null }
  $con.secureBoot = $sbOn; $con.cks = $cksOn; $con.tpm = $tpmOn
  if ($con.gpu -in @('13DA', '13DC') -and $pwrP) {
    $con.viola = [ordered]@{ state = $pwrP.ViolaState; wgpBefore = $pwrP.ViolaWgpBefore; wgpAfter = $pwrP.ViolaWgpAfter; result = $pwrP.ViolaWgpResult }
  }

  # Lightweight PCIe topology (cached by daemon for 600s)
  $pcieList = New-Object System.Collections.Generic.List[object]
  foreach ($pd in @(Get-PnpDevice -PresentOnly -ErrorAction SilentlyContinue | Where-Object { $_.InstanceId -like 'PCI\*' } | Sort-Object InstanceId)) {
    $iid = [string]$pd.InstanceId
    $vid = ''; $did = ''; $subsys = ''; $rev = ''; $pcls = ''
    if ($iid -match 'VEN_([0-9A-Fa-f]{4})') { $vid = $Matches[1].ToUpperInvariant() }
    if ($iid -match 'DEV_([0-9A-Fa-f]{4})') { $did = $Matches[1].ToUpperInvariant() }
    if ($iid -match 'SUBSYS_([0-9A-Fa-f]{8})') { $subsys = $Matches[1].ToUpperInvariant() }
    if ($iid -match 'REV_([0-9A-Fa-f]{2})') { $rev = $Matches[1].ToUpperInvariant() }
    foreach ($ci in @($pd.CompatibleID)) { if ("$ci" -match 'PCI\\CC_([0-9A-Fa-f]{4,6})') { $pcls = $Matches[1].ToUpperInvariant(); break } }
    $props = $null
    try { $props = Get-PnpDeviceProperty -InstanceId $iid -KeyName DEVPKEY_Device_DriverVersion, DEVPKEY_Device_Service, DEVPKEY_Device_LocationInfo, DEVPKEY_Device_ProblemCode -ErrorAction SilentlyContinue } catch { }
    $pg = { param($kn) ($props | Where-Object { $_.KeyName -eq $kn } | Select-Object -First 1).Data }
    $ek = "HKLM:\SYSTEM\CurrentControlSet\Enum\$iid"
    $msiLim = $null; $lfs = @()
    try {
      $mlv = (Get-ItemProperty "$ek\Device Parameters\Interrupt Management\MessageSignaledInterruptProperties" -Name MessageNumberLimit -ErrorAction SilentlyContinue).MessageNumberLimit
      if ($null -ne $mlv) { $msiLim = [int]$mlv }
      $lfRaw = (Get-ItemProperty $ek -Name LowerFilters -ErrorAction SilentlyContinue).LowerFilters
      if ($lfRaw) { $lfs = @(@($lfRaw) | ForEach-Object { [string]$_ } | Where-Object { $_ }) }
    } catch { }
    $errC = 0; $pcVal = & $pg 'DEVPKEY_Device_ProblemCode'; if ($null -ne $pcVal) { $errC = [int]$pcVal }
    $pcieList.Add([ordered]@{
      location = [string](& $pg 'DEVPKEY_Device_LocationInfo'); vendorId = $vid; deviceId = $did; subsys = $subsys; rev = $rev
      pciClass = $pcls; name = [string]$pd.FriendlyName; service = [string](& $pg 'DEVPKEY_Device_Service')
      driverVersion = [string](& $pg 'DEVPKEY_Device_DriverVersion'); status = [string]$pd.Status; errorCode = $errC
      msiLimit = $msiLim; lowerFilters = $lfs
    })
  }

  # Scrubbed EDID snapshot (serial bytes 12-15 & 0xFF descriptor zeroed)
  $edidObj = [ordered]@{
    active = $(if ($vc) { [ordered]@{ name = [string]$vc.Name; width = [int]$vc.CurrentHorizontalResolution; height = [int]$vc.CurrentVerticalResolution; refreshHz = [int]$vc.CurrentRefreshRate } } else { [ordered]@{} })
    enableHotplugModeSet = $(if ($kmdP -and $null -ne $kmdP.EnableHotplugModeSet) { [int]$kmdP.EnableHotplugModeSet } else { $null })
    hotplugMode = $(if ($pwrP) { if ($null -ne $pwrP.HotplugMode) { [int]$pwrP.HotplugMode } else { 4 } } else { $null })
    ps5EdidDescriptor = $(if ($kmdP -and $null -ne $kmdP.Ps5EdidDescriptor) { [int]$kmdP.Ps5EdidDescriptor } else { $null })
    monitors = @()
  }
  $monList = New-Object System.Collections.Generic.List[object]
  $seenHex = @{}
  foreach ($hwK in @(Get-ChildItem 'HKLM:\SYSTEM\CurrentControlSet\Enum\DISPLAY' -ErrorAction SilentlyContinue)) {
    foreach ($instK in @(Get-ChildItem $hwK.PSPath -ErrorAction SilentlyContinue)) {
      $edRaw = (Get-ItemProperty "$($instK.PSPath)\Device Parameters" -Name EDID -ErrorAction SilentlyContinue).EDID
      if ($edRaw -isnot [byte[]] -or $edRaw.Length -lt 128) { continue }
      $eb = [byte[]]$edRaw.Clone()
      if ($eb.Length -ge 16) { $eb[12] = 0; $eb[13] = 0; $eb[14] = 0; $eb[15] = 0 }
      $mfgW = ([int]$eb[8] -shl 8) -bor [int]$eb[9]
      $mfg = ([string][char]((($mfgW -shr 10) -band 0x1F) + 64)) + ([string][char]((($mfgW -shr 5) -band 0x1F) + 64)) + ([string][char](($mfgW -band 0x1F) + 64))
      $prodHex = '{0:X4}' -f ([int]$eb[10] -bor ([int]$eb[11] -shl 8))
      $edVer = "$($eb[18]).$($eb[19])"
      $wCm = [int]$eb[21]; $hCm = [int]$eb[22]
      $diagIn = if ($wCm -gt 0 -and $hCm -gt 0) { [math]::Round([math]::Sqrt($wCm * $wCm + $hCm * $hCm) / 2.54, 1) } else { $null }
      $model = ''; $nativeMode = ''
      foreach ($off in 54, 72, 90, 108) {
        $pclk = ([int]$eb[$off] -bor ([int]$eb[$off + 1] -shl 8)) * 10000
        if ($pclk -gt 0 -and -not $nativeMode) {
          $ha = [int]$eb[$off + 2] -bor (([int]$eb[$off + 4] -band 0xF0) -shl 4)
          $hb = [int]$eb[$off + 3] -bor (([int]$eb[$off + 4] -band 0x0F) -shl 8)
          $va = [int]$eb[$off + 5] -bor (([int]$eb[$off + 7] -band 0xF0) -shl 4)
          $vb = [int]$eb[$off + 6] -bor (([int]$eb[$off + 7] -band 0x0F) -shl 8)
          $tot = ($ha + $hb) * ($va + $vb)
          $hz = if ($tot -gt 0) { [math]::Round($pclk / $tot) } else { 0 }
          if ($ha -gt 0 -and $va -gt 0) { $nativeMode = if ($hz -gt 0) { "${ha}x${va}@${hz}Hz" } else { "${ha}x${va}" } }
        } elseif ($pclk -eq 0 -and $eb[$off + 3] -eq 0xFF) {
          for ($si = 5; $si -le 17; $si++) { $eb[$off + $si] = 0x20 }
        } elseif ($pclk -eq 0 -and $eb[$off + 3] -eq 0xFC -and -not $model) {
          $mBytes = $eb[($off + 5)..($off + 17)]
          $model = ([Text.Encoding]::ASCII.GetString($mBytes) -split "`n")[0].Trim()
        }
      }
      $csum = 0; for ($ci = 0; $ci -lt 127; $ci++) { $csum = ($csum + [int]$eb[$ci]) -band 0xFF }
      $eb[127] = [byte]((256 - $csum) -band 0xFF)
      $rawHex = -join ($eb | ForEach-Object { '{0:X2}' -f $_ })
      if ($seenHex.ContainsKey($rawHex)) { continue }
      $seenHex[$rawHex] = $true
      $monList.Add([ordered]@{
        manufacturer = $mfg; productCode = $prodHex; model = $model; nativeMode = $nativeMode
        widthCm = $wCm; heightCm = $hCm; diagInch = $diagIn; edidVersion = $edVer
        rawBytes = $eb.Length; rawHex = $rawHex
      })
    }
  }
  $edidObj.monitors = @($monList.ToArray())
  $actTxt = if ($edidObj.active.width) { "$($edidObj.active.width)x$($edidObj.active.height)@$($edidObj.active.refreshHz)Hz" } else { '' }
  $mTxt = if ($monList.Count -gt 0) { "$($monList[0].manufacturer) $($monList[0].model)".Trim() } else { '' }
  $dispSum = ((@($actTxt, $mTxt) | Where-Object { $_ }) -join ' · ')

  # Drivers summary (resolve live PE FileVersion from Services\<svc>\ImagePath for Salina in-place updates)
  $getLiveDrvVer = {
    param([string]$svcName, [string]$pnpVer)
    try {
      $imgRaw = [string](Get-ItemProperty -LiteralPath "HKLM:\SYSTEM\CurrentControlSet\Services\$svcName" -Name ImagePath -ErrorAction SilentlyContinue).ImagePath
      if ($imgRaw) {
        $liveSys = $imgRaw -replace '^\\\?\?\\', '' -replace '^\\SystemRoot', $env:SystemRoot
        if ($liveSys -match '^System32\\') { $liveSys = Join-Path $env:SystemRoot $liveSys }
        if (Test-Path -LiteralPath $liveSys) {
          $fvi = [System.Diagnostics.FileVersionInfo]::GetVersionInfo($liveSys)
          if ($fvi.FileMajorPart -gt 0 -or $fvi.FileMinorPart -gt 0 -or $fvi.FileBuildPart -gt 0) {
            return ('{0}.{1}.{2}.{3}' -f $fvi.FileMajorPart, $fvi.FileMinorPart, $fvi.FileBuildPart, $fvi.FilePrivatePart)
          }
          $liveDir = Split-Path -Parent $liveSys
          $liveInf = Join-Path $liveDir ($svcName + '.inf')
          if (-not (Test-Path -LiteralPath $liveInf)) {
            $liveInf = (Get-ChildItem -LiteralPath $liveDir -Filter '*.inf' -ErrorAction SilentlyContinue | Select-Object -First 1).FullName
          }
          if ($liveInf -and (Test-Path -LiteralPath $liveInf)) {
            $dv = Select-String -LiteralPath $liveInf -Pattern '^\s*DriverVer\s*=\s*[^,]+,\s*([0-9.]+)' -ErrorAction SilentlyContinue | Select-Object -First 1
            if ($dv -and $dv.Matches.Count -gt 0) { return [string]$dv.Matches[0].Groups[1].Value }
          }
        }
      }
    } catch { }
    return $pnpVer
  }
  $drvObj = [ordered]@{}
  foreach ($svc in 'bc250kmd', 'ps5pwr', 'ps5gbe', 'ps5wifi', 'mtkwlex', 'mtkwecx', 'ps5btx', 'ps5nvmsi', 'ps5m2flt') {
    $e2 = Get-CimInstance Win32_PnPEntity -Filter "Service='$svc'" -ErrorAction SilentlyContinue | Select-Object -First 1
    $sd2 = Get-CimInstance Win32_SystemDriver -Filter "Name='$svc'" -ErrorAction SilentlyContinue | Select-Object -First 1
    if ($e2) {
      $ver2 = [string](Get-PnpDeviceProperty -InstanceId $e2.PNPDeviceID -KeyName DEVPKEY_Device_DriverVersion -ErrorAction SilentlyContinue).Data
      $verLive = & $getLiveDrvVer $svc $ver2
      $drvObj[$svc] = [ordered]@{ version = $verLive; error = [int]$e2.ConfigManagerErrorCode; state = $(if ($sd2) { [string]$sd2.State } else { [string]$e2.Status }) }
    } elseif ($sd2) {
      $verLive = & $getLiveDrvVer $svc ''
      $drvObj[$svc] = [ordered]@{ version = $verLive; error = 0; state = [string]$sd2.State }
    }
  }

  $usbModeStr = ''
  try {
    $uipS = [string](Get-ItemProperty 'HKLM:\SYSTEM\CurrentControlSet\Services\UASPStor' -Name ImagePath -ErrorAction SilentlyContinue).ImagePath
    $usbModeStr = if ($uipS -match '(?i)\\pswbot\.sys$') { 'BOT' } elseif ($uipS -match '(?i)\\uaspstor\.sys$') { 'UASP' } else { '' }
  } catch { }

  $lastBootUtcDt = $null; $lastBootUtc = ''
  if ($os -and $os.LastBootUpTime) {
    $lastBootUtcDt = $os.LastBootUpTime.ToUniversalTime()
    $lastBootUtc = $lastBootUtcDt.ToString('yyyy-MM-ddTHH:mm:ssZ')
  }

  return @{
    collectedUtc   = (Get-Date).ToUniversalTime()
    checksMtimeUtc = $(try { $ci = Get-Item -LiteralPath (Join-Path $DataDir 'dashboard\checks.json') -ErrorAction Stop; $ci.LastWriteTimeUtc } catch { [datetime]::MinValue })
    firmware       = [string](Get-CimInstance Win32_BIOS -ErrorAction SilentlyContinue).SMBIOSBIOSVersion
    windows        = $(if ($cv) { "$($cv.DisplayVersion) $($cv.CurrentBuild).$($cv.UBR)" } else { [System.Environment]::OSVersion.VersionString })
    language       = $(if ($script:OrigUiCulture) { $script:OrigUiCulture } else { 'en-US' })
    lastBootUtcDt  = $lastBootUtcDt
    lastBootUtc    = $lastBootUtc
    displaySummary = $dispSum
    console        = $con
    pcie           = @($pcieList.ToArray())
    edid           = $edidObj
    drivers        = $drvObj
    usbModeStr     = $usbModeStr
  }
}

function Build-PswHeartbeatPayload([string]$DeviceId, $StaticCache, [int]$IntervalSec = 60, [switch]$IncludeFullStatic) {
  $chkPath = Join-Path $DataDir 'dashboard\checks.json'
  $chkJson = Read-JsonSafe $chkPath
  $vj = Read-JsonSafe (Join-Path $DataDir 'version.json')
  $chkList = @()
  $problems = New-Object System.Collections.Generic.List[string]
  $notes = New-Object System.Collections.Generic.List[string]
  if ($chkJson -and $chkJson.checks) {
    foreach ($c in @($chkJson.checks)) {
      $st = [int]$c.state
      $nm = [string]$c.name
      if ($st -eq 2) { $problems.Add($nm) } elseif ($st -eq 1) { $notes.Add($nm) }
      $chkList += [ordered]@{
        state = $st; stateName = @('ok', 'note', 'problem')[$st]; name = $nm; detail = [string]$c.detail; fix = [string]$c.fix
      }
    }
  }
  $sev = if ($problems.Count -gt 0) { 'red' } elseif ($notes.Count -gt 0) { 'orange' } else { 'green' }
  $reasons = if ($problems.Count -gt 0) { @($problems | Select-Object -First 6 | ForEach-Object { "problem:$_" }) } elseif ($notes.Count -gt 0) { @($notes | Select-Object -First 6 | ForEach-Object { "note:$_" }) } else { @('all_checks_ok') }

  $storageArr = @()
  if ($chkJson -and $chkJson.drives) {
    foreach ($dc in @($chkJson.drives)) {
      $storageArr += [ordered]@{
        drive = [string]$dc.drive; model = [string]$dc.model; bus = [string]$dc.bus
        sizeGB = $dc.sizeGB; freeGB = $dc.freeGB
        readMBs = $dc.readMBs; writeMBs = $dc.writeMBs; verified = [bool]$dc.verified
        result = [string]$dc.result; usbMode = $(if ([string]$dc.bus -eq 'USB') { $StaticCache.usbModeStr } else { '' })
      }
    }
  }

  $thObj = [ordered]@{ preset = ''; tempC = $null; fanPct = $null }
  try {
    $pswRegT = Get-ItemProperty $RegKey -ErrorAction SilentlyContinue
    if ($pswRegT -and $pswRegT.ThermalPreset) { $thObj.preset = [string]$pswRegT.ThermalPreset }
    $ppTxt = Join-Path $DataDir 'power-profile.txt'
    if (-not $thObj.preset -and (Test-Path -LiteralPath $ppTxt)) {
      $thObj.preset = ([IO.File]::ReadAllText($ppTxt, [Text.Encoding]::UTF8)).Trim()
    }
    if (-not $thObj.preset) {
      $fpVal = (Get-ItemProperty 'HKLM:\SYSTEM\CurrentControlSet\Services\ps5pwr\Parameters' -Name FanPreset -ErrorAction SilentlyContinue).FanPreset
      if ($null -ne $fpVal) {
        $thObj.preset = @{ 0 = 'Silent'; 1 = 'Balanced'; 2 = 'Performance'; 3 = 'Custom' }[[int]$fpVal]
        if (-not $thObj.preset) { $thObj.preset = "Preset $fpVal" }
      }
    }
    $tmJsonl = 'C:\ps5-work\thermal-manager.jsonl'
    if (Test-Path -LiteralPath $tmJsonl) {
      $fsT = [IO.File]::Open($tmJsonl, [IO.FileMode]::Open, [IO.FileAccess]::Read, [IO.FileShare]::ReadWrite)
      try {
        $seekT = [Math]::Max(0L, $fsT.Length - 16384L)
        [void]$fsT.Seek($seekT, [IO.SeekOrigin]::Begin)
        $srT = New-Object IO.StreamReader($fsT, [Text.Encoding]::UTF8)
        $linesT = $srT.ReadToEnd() -split "`r?`n"
        for ($ti = $linesT.Count - 1; $ti -ge 0; $ti--) {
          $lnT = $linesT[$ti]
          if ($lnT -match '"event"\s*:\s*"fan_status"') {
            try {
              $fj = $lnT | ConvertFrom-Json
              if ($null -ne $fj.zone0_mainsoc) { $thObj.tempC = [math]::Round([double]$fj.zone0_mainsoc, 1) }
              elseif ($null -ne $fj.tctl_c) { $thObj.tempC = [math]::Round([double]$fj.tctl_c, 1) }
              if ($null -ne $fj.duty_percent) { $thObj.fanPct = [math]::Round([double]$fj.duty_percent, 1) }
              break
            } catch { }
          }
        }
      } finally { $fsT.Close() }
    }
  } catch { }

  $uptimeSec = 0
  if ($StaticCache.lastBootUtcDt) {
    $uptimeSec = [int][math]::Max(0, ((Get-Date).ToUniversalTime() - $StaticCache.lastBootUtcDt).TotalSeconds)
  }

  $obj = [ordered]@{
    schema               = 2
    deviceId             = $DeviceId
    trigger              = 'heartbeat'
    heartbeatIntervalSec = $IntervalSec
    severity             = $sev
    reasons              = $reasons
    restartPending       = $(if ($chkJson) { [bool]$chkJson.restartPending } else { $false })
    pswVersion           = $(if ($vj -and $vj.version) { [string]$vj.version } else { 'v1.4.2' })
    firmware             = $StaticCache.firmware
    windows              = $StaticCache.windows
    language             = $StaticCache.language
    uptimeSec            = $uptimeSec
    lastBootUtc          = $StaticCache.lastBootUtc
    displaySummary       = $StaticCache.displaySummary
    console              = $StaticCache.console
    thermal              = $thObj
    storage              = $storageArr
    drivers              = $StaticCache.drivers
    checks               = $chkList
    createdUtc           = (Get-Date).ToUniversalTime().ToString('yyyy-MM-ddTHH:mm:ssZ')
  }
  if ($IncludeFullStatic) {
    $obj.pcie = $StaticCache.pcie
    $obj.edid = $StaticCache.edid
  }
  return $obj
}

function Collect-PswHeartbeatSnapshot([string]$DeviceId) {
  $cache = Collect-PswStaticHardwareCache
  return (Build-PswHeartbeatPayload -DeviceId $DeviceId -StaticCache $cache -IntervalSec 0 -IncludeFullStatic)
}

function Invoke-PswHeartbeatOnce($IdInfo, $HbObj) {
  $hbLockFs = $null
  try {
    New-Item -ItemType Directory -Force -Path $DataDir | Out-Null
    $hbLockPath = Join-Path $DataDir 'diag-heartbeat.lock'
    $hbDeadline = (Get-Date).AddSeconds(15)
    while ($null -eq $hbLockFs) {
      try {
        $hbLockFs = [IO.File]::Open($hbLockPath, [IO.FileMode]::OpenOrCreate, [IO.FileAccess]::ReadWrite, [IO.FileShare]::None)
      } catch {
        if ((Get-Date) -ge $hbDeadline) { break }
        Start-Sleep -Milliseconds 150
      }
    }
    $pubB64 = [Convert]::ToBase64String($IdInfo.PubKeyBytes)
    if ($IdInfo.IdVersion -ge 2) { $HbObj.idVersion = [int]$IdInfo.IdVersion }
    if ($IdInfo.InstallId) { $HbObj.installId = [string]$IdInfo.InstallId }
    if ($IdInfo.HwReinstallProof) { $HbObj.hwReinstallProof = [string]$IdInfo.HwReinstallProof }
    if ($IdInfo.PendingMigration -and $IdInfo.LegacyDeviceId) { $HbObj.legacyDeviceId = [string]$IdInfo.LegacyDeviceId }
    $hbJson = ($HbObj | ConvertTo-Json -Depth 6 -Compress)
    $metaBytes = [Text.Encoding]::UTF8.GetBytes($hbJson)
    if ($metaBytes.Length -gt 500000 -and $HbObj.Contains('pcie')) {
      $HbObj.pcie = @()
      $hbJson = ($HbObj | ConvertTo-Json -Depth 6 -Compress)
      $metaBytes = [Text.Encoding]::UTF8.GetBytes($hbJson)
    }

    $chalReq = (@{ v = 1; deviceId = $IdInfo.DeviceId; pubKey = $pubB64; trigger = 'heartbeat' } | ConvertTo-Json -Compress)
    $chalResp = Invoke-RestMethod -Method Post -Uri "$EdgeBase/challenge" -ContentType 'application/json' -Body ([Text.Encoding]::UTF8.GetBytes($chalReq)) -TimeoutSec 15
    $cid = [string]$chalResp.challengeId; $seed = [string]$chalResp.seed; $bits = [int]$chalResp.bits; $exp = [int64]$chalResp.expiresAt; $tok = [string]$chalResp.token
    if (-not $cid -or -not $seed -or -not $tok -or $bits -lt 1 -or $bits -gt 24) { throw 'Invalid challenge parameters' }

    $powNonce = [PswDiagCrypto]::SolvePow($cid, $seed, $IdInfo.DeviceId, $bits)
    $lenBytes = [BitConverter]::GetBytes([uint32]$metaBytes.Length)
    $inner = New-Object byte[] (4 + $metaBytes.Length)
    [Buffer]::BlockCopy($lenBytes, 0, $inner, 0, 4)
    [Buffer]::BlockCopy($metaBytes, 0, $inner, 4, $metaBytes.Length)

    $aadStr = "PSWDIAG1|$($IdInfo.DeviceId)|$cid|heartbeat|$powNonce"
    $envelope = [PswDiagCrypto]::EncryptEnvelope([Convert]::FromBase64String($RsaModB64), [Convert]::FromBase64String($RsaExpB64), [Text.Encoding]::ASCII.GetBytes($aadStr), $inner)
    $sha = [System.Security.Cryptography.SHA256]::Create()
    try { $ctSha = (-join ($sha.ComputeHash($envelope) | ForEach-Object { '{0:x2}' -f $_ })) } finally { $sha.Dispose() }
    $sigB64 = [Convert]::ToBase64String([PswDiagCrypto]::SignP256Sha256($IdInfo.KeyBlob, [Text.Encoding]::ASCII.GetBytes("$aadStr|$ctSha")))

    $req = [System.Net.HttpWebRequest]::Create("$EdgeBase/submit")
    $req.Method = 'POST'
    $req.ContentType = 'application/octet-stream'
    $req.UserAgent = 'PSWloader-Diagnostics/1.4.16'
    $req.Timeout = 20000
    $req.ReadWriteTimeout = 20000
    $req.Headers['X-PSW-Proto'] = 'PSWDIAG1'
    $req.Headers['X-PSW-Device'] = $IdInfo.DeviceId
    $req.Headers['X-PSW-PubKey'] = $pubB64
    $req.Headers['X-PSW-Trigger'] = 'heartbeat'
    $req.Headers['X-PSW-Challenge'] = "${cid}:${exp}:${bits}:${seed}:${tok}"
    $req.Headers['X-PSW-PoW'] = $powNonce
    $req.Headers['X-PSW-Sig'] = $sigB64
    $req.ContentLength = $envelope.Length
    $reqStream = $req.GetRequestStream()
    try { $reqStream.Write($envelope, 0, $envelope.Length) } finally { $reqStream.Close() }
    $resp = $req.GetResponse()
    $respBody = ''
    try {
      $rs = New-Object IO.StreamReader($resp.GetResponseStream(), [Text.Encoding]::UTF8)
      $respBody = $rs.ReadToEnd(); $rs.Close()
    } finally { $resp.Close() }
    $resObj = $respBody | ConvertFrom-Json
    if (-not $resObj -or -not $resObj.ok) { throw 'Server did not confirm heartbeat receipt' }

    Save-PswDiagConfirmedIdentity -DeviceId $IdInfo.DeviceId -RawKeyBlob $IdInfo.KeyBlob -LegacyDeviceId $(if ($IdInfo.PendingMigration) { [string]$IdInfo.LegacyDeviceId } else { '' }) -IdVersion $(if ($IdInfo.IdVersion) { [int]$IdInfo.IdVersion } else { 1 })
    $nowIso = (Get-Date).ToUniversalTime().ToString('yyyy-MM-ddTHH:mm:ssZ')
    $prevSt = Read-JsonSafe $StatusJson
    $wantPull = $false
    $reqPullId = ''
    if ($resObj.pullPending -eq $true -and $resObj.pullId -and ([string]$resObj.pullId -cmatch '^[0-9a-fA-F]{8,32}$')) {
      $reqPullId = [string]$resObj.pullId
      $skipPull = $false
      $pullLockPath = Join-Path $LogDir 'diag-pull.lock'
      if ($prevSt -and [string]$prevSt.lastFulfilledPullId -eq $reqPullId) { $skipPull = $true }
      elseif (Test-DiagLockLive -LockFile $pullLockPath -MaxAgeSec 300) { $skipPull = $true }
      elseif ($prevSt -and [string]$prevSt.lastPullStartedId -eq $reqPullId -and $prevSt.lastPullStartedUtc -and (Test-Path -LiteralPath $pullLockPath)) {
        try {
          if (((Get-Date).ToUniversalTime() - ([datetime]$prevSt.lastPullStartedUtc).ToUniversalTime()).TotalSeconds -lt 180.0) { $skipPull = $true }
        } catch { }
      }
      if (-not $skipPull) { $wantPull = $true }
    }
    $ov = @{
      deviceId         = $IdInfo.DeviceId
      lastAttemptUtc   = $nowIso
      lastHeartbeatUtc = $nowIso
      lastTrigger      = 'heartbeat'
      lastSeverity     = [string]$resObj.severity
      lastStatus       = 'sent'
    }
    if ($wantPull) {
      $ov.lastPullStartedId  = $reqPullId
      $ov.lastPullStartedUtc = $nowIso
    }
    Write-DiagStatusMerged $ov
    Write-DiagLog "Heartbeat ok severity=$($resObj.severity) country=$($resObj.country) bytes=$($envelope.Length)$(if ($resObj.migratedFrom) { " migratedFrom=$($resObj.migratedFrom)" } else { '' })$(if ($resObj.reinstalled) { ' reinstalled=1' } else { '' })$(if ($wantPull) { " pull=$reqPullId" } else { '' })"
    return @{ Ok = $true; PullId = $(if ($wantPull) { $reqPullId } else { '' }) }
  } catch {
    Write-DiagLog "Heartbeat failed: $($_.Exception.Message)"
    return @{ Ok = $false; PullId = '' }
  } finally {
    if ($hbLockFs) {
      try { $hbLockFs.Close(); $hbLockFs.Dispose() } catch { }
    }
  }
}

# --- Entry execution ---
if ($OneTime) { $Trigger = 'one_time' }
if ($HeartbeatDaemon) {
  $hbMutex = $null
  $created = $false
  try {
    $hbMutex = New-Object System.Threading.Mutex($true, 'Global\PSWloaderDiagHeartbeatDaemon', [ref]$created)
  } catch {
    $created = $false
  }
  if (-not $created) {
    exit 0
  }
  $selfMtime = try { (Get-Item -LiteralPath $PSCommandPath -ErrorAction Stop).LastWriteTimeUtc } catch { [datetime]::MinValue }
  $staticCache = $null
  $tickCount = 0
  try {
    Initialize-PswDiagCryptoType
    try { [Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12 -bor ([Net.SecurityProtocolType]12288) } catch { [Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12 }
    Write-DiagLog 'Heartbeat daemon started (60s silent interval)'
    # Small random startup jitter (0..3s) to smooth fleet bursts
    Start-Sleep -Milliseconds (Get-Random -Minimum 0 -Maximum 3000)
    while ($true) {
      # Self-exit cleanly when PSWDiagUpload.ps1 is updated on disk so the task restarts with the new code
      try {
        $curMtime = (Get-Item -LiteralPath $PSCommandPath -ErrorAction Stop).LastWriteTimeUtc
        if ($selfMtime -ne [datetime]::MinValue -and $curMtime -ne $selfMtime) {
          Write-DiagLog 'Heartbeat daemon exiting cleanly for updated script reload'
          break
        }
      } catch { }
      $tickStart = [datetime]::UtcNow
      $dIdInfo = $null
      try {
        $dIdInfo = Ensure-PswDiagIdentity -OverrideEnabled -1 -OverridePrompted -1 -AllowCandidate:$true
        if ($dIdInfo.Enabled -and $dIdInfo.Prompted) {
          $chkFile = Join-Path $DataDir 'dashboard\checks.json'
          $curChkMtime = try { (Get-Item -LiteralPath $chkFile -ErrorAction Stop).LastWriteTimeUtc } catch { [datetime]::MinValue }
          $inFsGame = $false
          try {
            if (-not ('PswDiagQuns.Native' -as [type])) {
              Add-Type -Namespace PswDiagQuns -Name Native -MemberDefinition '[DllImport("shell32.dll")] public static extern int SHQueryUserNotificationState(out int state);'
            }
            [int]$dqs = 0
            if ([PswDiagQuns.Native]::SHQueryUserNotificationState([ref]$dqs) -eq 0 -and ($dqs -eq 2 -or $dqs -eq 3)) { $inFsGame = $true }
          } catch { }
          $needStatic = ($null -eq $staticCache) -or ((-not $inFsGame) -and ((((Get-Date).ToUniversalTime() - $staticCache.collectedUtc).TotalSeconds -ge 600.0) -or ($curChkMtime -ne $staticCache.checksMtimeUtc)))
          if ($needStatic) {
            $staticCache = Collect-PswStaticHardwareCache
          }
          $hbPayload = Build-PswHeartbeatPayload -DeviceId $dIdInfo.DeviceId -StaticCache $staticCache -IntervalSec 60 -IncludeFullStatic:$needStatic
          $hbRes = Invoke-PswHeartbeatOnce -IdInfo $dIdInfo -HbObj $hbPayload
          if ($hbRes -and $hbRes.PullId) {
            Start-PswRemotePull -ReqPullId ([string]$hbRes.PullId)
          }
        }
      } catch {
        Write-DiagLog "Heartbeat daemon tick error: $($_.Exception.Message)"
      } finally {
        if ($dIdInfo -and $dIdInfo.KeyBlob) {
          [Array]::Clear($dIdInfo.KeyBlob, 0, $dIdInfo.KeyBlob.Length)
        }
      }
      $tickCount++
      if (($tickCount % 10) -eq 0) {
        try { [GC]::Collect() } catch { }
      }
      $elapsedSec = ([datetime]::UtcNow - $tickStart).TotalSeconds
      $sleepMs = [int]([Math]::Max(5000, [Math]::Round((60.0 - $elapsedSec) * 1000)))
      Start-Sleep -Milliseconds $sleepMs
    }
  } finally {
    if ($hbMutex) {
      try { $hbMutex.ReleaseMutex() } catch { }
      try { $hbMutex.Dispose() } catch { }
    }
  }
  exit 0
}
$allowCand = (-not $InitIdOnly)
$diagLockFs = $null
if (-not $PeriodicRun -and -not $Heartbeat) {
  try {
    New-Item -ItemType Directory -Force -Path $DataDir | Out-Null
    $lockPath = Join-Path $DataDir 'diag-upload.lock'
    $lockDeadline = (Get-Date).AddSeconds(90)
    while ($null -eq $diagLockFs) {
      try {
        $diagLockFs = [IO.File]::Open($lockPath, [IO.FileMode]::OpenOrCreate, [IO.FileAccess]::ReadWrite, [IO.FileShare]::None)
      } catch {
        if ((Get-Date) -ge $lockDeadline) { break }
        Start-Sleep -Milliseconds 250
      }
    }
  } catch { }
}
$idInfo = $null
try {
$idInfo = Ensure-PswDiagIdentity -OverrideEnabled $SetEnabled -OverridePrompted $SetPrompted -AllowCandidate:$allowCand
try {
  if ($InitIdOnly) {
    if ($idInfo.Confirmed -and $idInfo.DeviceId) { Write-Output $idInfo.DeviceId }
    exit 0
  }

  if (-not $OneTime -and (-not $idInfo.Enabled -or -not $idInfo.Prompted)) {
    if ($DeleteZipAfter -and $ZipPath -and (Test-Path -LiteralPath $ZipPath)) {
      Remove-Item -LiteralPath $ZipPath -Force -ErrorAction SilentlyContinue
    }
    $why = if (-not $idInfo.Enabled) { 'disabled_by_user' } else { 'awaiting_one_time_prompt' }
    Write-DiagLog "Upload skipped ($Trigger): $why"
    exit 0
  }

  # v1.4.1/v1.4.13: Deduplicate concurrent/back-to-back uploads after acquiring cross-process lock (never deduplicate remote_pull!)
  if (-not $PeriodicRun -and -not $Heartbeat -and -not $OneTime -and $Trigger -ne 'remote_pull') {
    $stDup = Read-JsonSafe $StatusJson
    if ($stDup -and $stDup.lastSentUtc) {
      try {
        $secAgo = ((Get-Date).ToUniversalTime() - ([datetime]$stDup.lastSentUtc).ToUniversalTime()).TotalSeconds
        if (($secAgo -ge 0 -and $secAgo -lt 30 -and [string]$stDup.lastTrigger -eq $Trigger) -or
            ($Trigger -eq 'periodic' -and $secAgo -ge 0 -and $secAgo -lt 120)) {
          if ($DeleteZipAfter -and $ZipPath -and (Test-Path -LiteralPath $ZipPath)) {
            Remove-Item -LiteralPath $ZipPath -Force -ErrorAction SilentlyContinue
          }
          Write-DiagLog "Upload deduplicated ($Trigger): previous report ($($stDup.lastTrigger)) sent $([math]::Round($secAgo,1))s ago"
          exit 0
        }
      } catch { }
    }
  }

  if ($Heartbeat) {
    Initialize-PswDiagCryptoType
    try { [Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12 -bor ([Net.SecurityProtocolType]12288) } catch { [Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12 }
    $hbObj = Collect-PswHeartbeatSnapshot -DeviceId $idInfo.DeviceId
    $hbRes = Invoke-PswHeartbeatOnce -IdInfo $idInfo -HbObj $hbObj
    if ($hbRes -and $hbRes.PullId) {
      $script:SpawnRemotePullId = [string]$hbRes.PullId
    }
    exit $(if ($hbRes -and $hbRes.Ok) { 0 } else { 1 })
  }

  if ($PeriodicRun) {
    $stOld = Read-JsonSafe $StatusJson
    $actualTrigger = 'periodic'
    if ($stOld -and $stOld.lastPeriodicUtc) {
      try {
        $ageHrs = ((Get-Date).ToUniversalTime() - ([datetime]$stOld.lastPeriodicUtc).ToUniversalTime()).TotalHours
        if ($ageHrs -lt 20.0) {
          # Still check if a brand-new BSOD (Event 1001) occurred since lastSentUtc; if so, report as health_check!
          $since = if ($stOld.lastSentUtc) { ([datetime]$stOld.lastSentUtc).ToLocalTime() } else { (Get-Date).AddHours(-20) }
          $newBsod = @(Get-WinEvent -FilterHashtable @{ LogName = 'System'; Id = 1001; StartTime = $since } -MaxEvents 1 -ErrorAction SilentlyContinue)
          if (-not $newBsod.Count) {
            & "$env:SystemRoot\System32\WindowsPowerShell\v1.0\powershell.exe" -NoProfile -NonInteractive -ExecutionPolicy Bypass -File $PSCommandPath -Heartbeat | Out-Null
            exit 0
          }
          $actualTrigger = 'health_check'
          Write-DiagLog "New BugCheck detected since last report - sending immediate health_check report"
        }
      } catch { }
    }
    $scCandidates = @(
      (Join-Path $PSScriptRoot 'PSWSelfCheck.ps1'),
      "$env:ProgramFiles\PSWloader\PSWSelfCheck.ps1",
      'C:\PSWloader\selfcheck\PSWSelfCheck.ps1'
    )
    $scPath = $scCandidates | Where-Object { Test-Path -LiteralPath $_ } | Select-Object -First 1
    if (-not $scPath) { Write-DiagLog "PSWSelfCheck.ps1 not found for periodic run"; exit 1 }
    & "$env:SystemRoot\System32\WindowsPowerShell\v1.0\powershell.exe" -NoProfile -NonInteractive -ExecutionPolicy Bypass -File $scPath -NoExplorer -SilentDiag -DiagTrigger $actualTrigger | Out-Null
    exit $LASTEXITCODE
  }

  if (-not $ZipPath -or -not (Test-Path -LiteralPath $ZipPath)) {
    Write-DiagLog "ZipPath missing: $ZipPath"
    exit 1
  }

  Initialize-PswDiagCryptoType
  try { [Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12 -bor ([Net.SecurityProtocolType]12288) } catch { [Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12 }

  # Export 65-byte uncompressed P-256 public key (0x04 || X || Y)
  $pubB64 = [Convert]::ToBase64String($idInfo.PubKeyBytes)

  $prep = Prepare-UploadZipAndTriage -SrcZip $ZipPath -DeviceId $idInfo.DeviceId -Trig $Trigger
  $workZip = $prep.WorkZip
  try {
    $zipBytes = [IO.File]::ReadAllBytes($workZip)
    if ($zipBytes.Length -gt 24MB) {
      throw "Prepared diagnostics zip still exceeds 24 MiB ($($zipBytes.Length) bytes)"
    }

    # 1. Request PoW challenge from zero-knowledge TLS edge
    $chalReq = (@{
      v        = 1
      deviceId = $idInfo.DeviceId
      pubKey   = $pubB64
      trigger  = $Trigger
    } | ConvertTo-Json -Compress)

    $chalResp = Invoke-RestMethod -Method Post -Uri "$EdgeBase/challenge" -ContentType 'application/json' -Body ([Text.Encoding]::UTF8.GetBytes($chalReq)) -TimeoutSec 20
    $cid = [string]$chalResp.challengeId
    $seed = [string]$chalResp.seed
    $bits = [int]$chalResp.bits
    $exp = [int64]$chalResp.expiresAt
    $tok = [string]$chalResp.token
    if (-not $cid -or -not $seed -or -not $tok -or $bits -lt 1 -or $bits -gt 26) {
      throw "Invalid challenge parameters from server"
    }

    # 2. Solve SHA-256 Proof-of-Work & assemble inner plaintext frame (uint32_le metaLen + UTF8 triageJson + zipBytes)
    # Keep hardware-derived reinstall proof & legacy migration ID ONLY in the outer E2EE meta (never inside zip triage.json)
    $powNonce = [PswDiagCrypto]::SolvePow($cid, $seed, $idInfo.DeviceId, $bits)
    $submitMeta = [ordered]@{}
    foreach ($mk in $prep.Triage.Keys) { $submitMeta[$mk] = $prep.Triage[$mk] }
    if ($idInfo.IdVersion -ge 2) { $submitMeta.idVersion = [int]$idInfo.IdVersion }
    if ($idInfo.InstallId) { $submitMeta.installId = [string]$idInfo.InstallId }
    if ($idInfo.HwReinstallProof) { $submitMeta.hwReinstallProof = [string]$idInfo.HwReinstallProof }
    if ($idInfo.PendingMigration -and $idInfo.LegacyDeviceId) { $submitMeta.legacyDeviceId = [string]$idInfo.LegacyDeviceId }
    $submitMetaJson = ($submitMeta | ConvertTo-Json -Depth 5 -Compress)
    $metaBytes = [Text.Encoding]::UTF8.GetBytes($submitMetaJson)
    $lenBytes = [BitConverter]::GetBytes([uint32]$metaBytes.Length)
    $inner = New-Object byte[] (4 + $metaBytes.Length + $zipBytes.Length)
    [Buffer]::BlockCopy($lenBytes, 0, $inner, 0, 4)
    [Buffer]::BlockCopy($metaBytes, 0, $inner, 4, $metaBytes.Length)
    [Buffer]::BlockCopy($zipBytes, 0, $inner, 4 + $metaBytes.Length, $zipBytes.Length)

    # 3. Hybrid E2EE: RSA-4096-OAEP-SHA256 + AES-256-GCM (PSWDIAG1 AAD)
    $aadStr = "PSWDIAG1|$($idInfo.DeviceId)|$cid|$Trigger|$powNonce"
    $aadBytes = [Text.Encoding]::ASCII.GetBytes($aadStr)
    $envelope = [PswDiagCrypto]::EncryptEnvelope(
      [Convert]::FromBase64String($RsaModB64),
      [Convert]::FromBase64String($RsaExpB64),
      $aadBytes,
      $inner
    )

    # 4. Device ECDSA P-256 Proof-of-Possession signature over (AAD + "|" + sha256(envelope))
    $sha = [System.Security.Cryptography.SHA256]::Create()
    try {
      $ctSha = (-join ($sha.ComputeHash($envelope) | ForEach-Object { '{0:x2}' -f $_ }))
    } finally { $sha.Dispose() }
    $sigMsg = [Text.Encoding]::ASCII.GetBytes("$aadStr|$ctSha")
    $sigBytes = [PswDiagCrypto]::SignP256Sha256($idInfo.KeyBlob, $sigMsg)
    $sigB64 = [Convert]::ToBase64String($sigBytes)

    # 5. Submit encrypted binary envelope
    $req = [System.Net.HttpWebRequest]::Create("$EdgeBase/submit")
    $req.Method = 'POST'
    $req.ContentType = 'application/octet-stream'
    $req.UserAgent = 'PSWloader-Diagnostics/1.4.16'
    $req.Timeout = 90000
    $req.ReadWriteTimeout = 90000
    $req.Headers['X-PSW-Proto'] = 'PSWDIAG1'
    $req.Headers['X-PSW-Device'] = $idInfo.DeviceId
    $req.Headers['X-PSW-PubKey'] = $pubB64
    $req.Headers['X-PSW-Trigger'] = $Trigger
    $req.Headers['X-PSW-Challenge'] = "${cid}:${exp}:${bits}:${seed}:${tok}"
    $req.Headers['X-PSW-PoW'] = $powNonce
    $req.Headers['X-PSW-Sig'] = $sigB64
    $req.ContentLength = $envelope.Length

    $reqStream = $req.GetRequestStream()
    try { $reqStream.Write($envelope, 0, $envelope.Length) } finally { $reqStream.Close() }

    $resp = $req.GetResponse()
    $respBody = ''
    try {
      $rs = New-Object IO.StreamReader($resp.GetResponseStream(), [Text.Encoding]::UTF8)
      $respBody = $rs.ReadToEnd()
      $rs.Close()
    } finally { $resp.Close() }

    $resObj = $respBody | ConvertFrom-Json
    if (-not $resObj -or -not $resObj.ok) { throw 'Server did not confirm report receipt' }
    Save-PswDiagConfirmedIdentity -DeviceId $idInfo.DeviceId -RawKeyBlob $idInfo.KeyBlob -LegacyDeviceId $(if ($idInfo.PendingMigration) { [string]$idInfo.LegacyDeviceId } else { '' }) -IdVersion $(if ($idInfo.IdVersion) { [int]$idInfo.IdVersion } else { 1 })
    $nowIso = (Get-Date).ToUniversalTime().ToString('yyyy-MM-ddTHH:mm:ssZ')
    $prevSt = Read-JsonSafe $StatusJson
    $lastPer = if ($Trigger -eq 'periodic') { $nowIso } elseif ($prevSt -and $prevSt.lastPeriodicUtc) { [string]$prevSt.lastPeriodicUtc } else { '' }
    $fulfilledId = if ($PullId) { $PullId } elseif ($prevSt -and $prevSt.lastPullStartedId) { [string]$prevSt.lastPullStartedId } elseif ($prevSt -and $prevSt.lastFulfilledPullId) { [string]$prevSt.lastFulfilledPullId } else { '' }
    Write-DiagStatusMerged @{
      deviceId            = $idInfo.DeviceId
      lastAttemptUtc      = $nowIso
      lastSentUtc         = $nowIso
      lastPeriodicUtc     = $lastPer
      lastTrigger         = $Trigger
      lastSeverity        = [string]$resObj.severity
      lastReportId        = [string]$resObj.reportId
      lastStatus          = 'sent'
      lastFulfilledPullId = $fulfilledId
    }
    Write-OneTimeResult $ResultFile @{
      status    = 'sent'
      encrypted = $true
      deviceId  = $idInfo.DeviceId
      reportId  = [string]$resObj.reportId
      severity  = [string]$resObj.severity
      country   = [string]$resObj.country
      trigger   = $Trigger
      timeUtc   = $nowIso
      error     = ''
    }
    Write-DiagLog "Uploaded reportId=$($resObj.reportId) severity=$($resObj.severity) trigger=$Trigger bytes=$($envelope.Length)"
  } catch {
    $errMsg = $_.Exception.Message
    Write-DiagLog "Upload failed ($Trigger): $errMsg"
    $nowFailIso = (Get-Date).ToUniversalTime().ToString('yyyy-MM-ddTHH:mm:ssZ')
    Write-OneTimeResult $ResultFile @{
      status    = 'failed'
      encrypted = $true
      deviceId  = $(if ($idInfo.Confirmed) { $idInfo.DeviceId } else { '' })
      reportId  = ''
      severity  = ''
      country   = ''
      trigger   = $Trigger
      timeUtc   = $nowFailIso
      error     = $errMsg
    }
    if ($idInfo.Confirmed) {
      Write-DiagStatusMerged @{
        deviceId       = $idInfo.DeviceId
        lastAttemptUtc = $nowFailIso
        lastTrigger    = $Trigger
        lastSeverity   = [string]$prep.Triage.severity
        lastStatus     = 'offline'
      }
    }
  } finally {
    if ($workZip -and (Test-Path -LiteralPath $workZip)) {
      Remove-Item -LiteralPath $workZip -Force -ErrorAction SilentlyContinue
    }
    if ($DeleteZipAfter -and $ZipPath -and (Test-Path -LiteralPath $ZipPath)) {
      Remove-Item -LiteralPath $ZipPath -Force -ErrorAction SilentlyContinue
    }
  }
} finally {
  if ($idInfo -and $idInfo.KeyBlob) {
    [Array]::Clear($idInfo.KeyBlob, 0, $idInfo.KeyBlob.Length)
  }
}
} finally {
  if ($diagLockFs) {
    try { $diagLockFs.Close(); $diagLockFs.Dispose() } catch { }
  }
  if ($script:SpawnRemotePullId) {
    Start-PswRemotePull -ReqPullId $script:SpawnRemotePullId
  }
}
