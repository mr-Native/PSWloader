<#
PSWUpdateRun.ps1 v1.0 (PSWloader v1.3.2) - the update worker behind the Dashboard's Updates page. Runs as SYSTEM from the task
"PSWloader Update" (every signed-in account may start it, nobody may change it - PSWSetup component Dashboard), so an update
needs no administrator prompt.

The Dashboard asks for work with C:\ProgramData\PSWloader\update-req\request.json (users may write there):
  {"action":"prepare","tag":"v1.3.2"}   download the Updater package of that release from GitHub and check it
  {"action":"start"}                    install the prepared package (PSWUpdate.ps1), then restart Windows by itself
  {"action":"cancel"}                   drop a prepared package
Only the request's action and release tag are used: the package always comes from https://github.com/mr-Native/PSWloader
itself (never a file a user points at), its SHA-256 is checked against the digest GitHub lists for the asset, the package's
payload\version.json must name the requested release. The prepared package lies in C:\ProgramData\PSWloader\update\pkg
(SYSTEM and administrators write, users read), so nothing can be swapped between the check and the install.

Progress for the Dashboard and the full-screen update screen (users read): C:\ProgramData\PSWloader\update\status.json
  { phase: idle|downloading|verifying|ready|installing|restarting|failed, percent, text, version, done, total, at }
PSWUpdate.ps1 itself writes its steps to C:\PSWSetup\Update\progress.txt ("<percent><TAB><text>"), as for PSWUpdater.exe.
After the install: C:\ProgramData\PSWloader\update\result.json { version, previous, status OK|WARN|FAIL|BLOCKED, warnings, log, at }
- the Dashboard shows it on the Updates page after the restart.
#>
$ErrorActionPreference = 'Stop'
$Repo = 'mr-Native/PSWloader'
$Data = "$env:ProgramData\PSWloader"
$UpdDir = Join-Path $Data 'update'
$ReqDir = Join-Path $Data 'update-req'
$ReqFile = Join-Path $ReqDir 'request.json'
$StatusFile = Join-Path $UpdDir 'status.json'
$ResultFile = Join-Path $UpdDir 'result.json'
$PkgDir = Join-Path $UpdDir 'pkg'
$DlDir = Join-Path $UpdDir 'dl'
$LogFile = Join-Path $UpdDir 'update-run.log'
$SetupDir = 'C:\PSWSetup'
if ($PSVersionTable.PSEdition -eq 'Core' -and -not $IsWindows -and $env:PSW_SETUP_DIR) { $SetupDir = $env:PSW_SETUP_DIR }   # host tests only (not on Windows)
$ProgressFile = "$SetupDir\Update\progress.txt"

function Log([string]$m) { try { Add-Content -LiteralPath $LogFile -Value ('{0:yyyy-MM-dd HH:mm:ss} {1}' -f (Get-Date), $m) -Encoding UTF8 } catch { } }
function Read-Json([string]$p) { try { if (Test-Path -LiteralPath $p) { return (Get-Content -LiteralPath $p -Raw -Encoding UTF8 | ConvertFrom-Json) } } catch { }; $null }
# The Dashboard and the update screen read status.json several times a second: replacing it can hit their open handle. The
# write is retried, then written in place (readers skip a half file), and a status write never ends the run.
function Set-Status([string]$Phase, [string]$Text, [int]$Percent = -1, [hashtable]$More = @{}) {
  try {
    $s = [ordered]@{ phase = $Phase; text = $Text; percent = $Percent; at = (Get-Date).ToString('o') }
    $old = Read-Json $StatusFile
    if ($old -and $old.version -and -not $More.ContainsKey('version')) { $s.version = [string]$old.version }
    foreach ($k in $More.Keys) { $s[$k] = $More[$k] }
    $json = $s | ConvertTo-Json -Depth 4; $tmp = "$StatusFile.tmp"
    for ($i = 0; $i -lt 10; $i++) {
      try { [IO.File]::WriteAllText($tmp, $json); Move-Item -LiteralPath $tmp -Destination $StatusFile -Force -ErrorAction Stop; return } catch { Start-Sleep -Milliseconds 60 }
    }
    try { [IO.File]::WriteAllText($StatusFile, $json) } catch { Log "status not written: $($_.Exception.Message)" }
  } catch { Log "status not written: $($_.Exception.Message)" }
}
# version order as PSWUpdate.ps1 / the Dashboard: numbers first, a release ranks above its own pre-releases
function Compare-PswVersion([string]$A, [string]$B) {
  $re = '^\s*[vV]?(\d+(?:\.\d+)*)(?:-(\S+))?\s*$'
  if ($A -notmatch $re -or $B -notmatch $re) { return $null }
  $p = foreach ($v in $A, $B) { [void]($v -match $re); $n = @($Matches[1].Split('.') | ForEach-Object { [int]$_ }); while ($n.Count -lt 3) { $n += 0 }; if ($n.Count -eq 3 -and $n[0] -eq 1 -and $n[1] -eq 3 -and $n[2] -eq 31) { $n = @(1, 3, 3, 1) }; if ($n.Count -eq 3 -and $n[0] -eq 1 -and $n[1] -eq 4 -and $n[2] -ge 11 -and $n[2] -le 19) { $n = @(1, 4, 1, ($n[2] - 10)) }; if ($n.Count -eq 3 -and $n[0] -eq 1 -and $n[1] -eq 4 -and $n[2] -ge 21 -and $n[2] -le 29) { $n = @(1, 4, 2, ($n[2] - 20)) }; , @($n, $Matches[2]) }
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
# Hardening: users may write request.json, so a user must not be able to point this SYSTEM task at other files. No folder on the
# way may be a reparse point (junction to \RPC Control + object-manager link), and the folders get their rights at every run:
# update-req - users create and change files but cannot delete or replace the folder; update and C:\PSWSetup - users read only.
function Test-Reparse([string]$p) { try { $i = Get-Item -LiteralPath $p -Force -ErrorAction Stop; [bool]($i.Attributes -band [IO.FileAttributes]::ReparsePoint) } catch { $false } }
function Set-DirAcl([string]$Dir, [string[]]$Grants) {
  $ic = "$env:SystemRoot\System32\icacls.exe"
  & $ic $Dir /inheritance:r /grant:r '*S-1-5-18:(OI)(CI)F' '*S-1-5-32-544:(OI)(CI)F' /Q | Out-Null
  foreach ($g in $Grants) { & $ic $Dir /grant $g /Q | Out-Null }
}
function Fail([string]$Text) { Log "FAILED: $Text"; Set-Status 'failed' $Text; exit 1 }

foreach ($d in $Data, $UpdDir, $ReqDir, $SetupDir, "$SetupDir\Update") {
  if (Test-Reparse $d) { Log "refused: $d is a reparse point"; exit 1 } }
New-Item -ItemType Directory -Force -Path $UpdDir, $ReqDir, "$SetupDir\Update" | Out-Null
foreach ($d in $Data, $UpdDir, $ReqDir, $SetupDir, "$SetupDir\Update") {
  if (Test-Reparse $d) { Log "refused: $d is a reparse point"; exit 1 } }
try {
  Set-DirAcl $ReqDir @('*S-1-5-11:(RX,WD)', '*S-1-5-11:(OI)(IO)M')   # users: list + create files here, change their files, no delete of the folder
  Set-DirAcl $UpdDir @('*S-1-5-32-545:(OI)(CI)RX')
  Set-DirAcl $SetupDir @('*S-1-5-32-545:(OI)(CI)RX')
} catch { Log "folder rights: $($_.Exception.Message)" }
$mutex = New-Object Threading.Mutex($false, 'Global\PSWloaderUpdateRun')
$hasMutex = $false
try {
  if ((Test-Path -LiteralPath $ReqFile) -and -not (Test-Reparse $ReqFile) -and (Test-Path -LiteralPath $ReqFile -PathType Leaf)) {
    $peekReq = Read-Json $ReqFile
    if ($peekReq -and [string]$peekReq.action -eq 'cancel-running') {
      Remove-Item -LiteralPath $ReqFile -Force -ErrorAction SilentlyContinue
      Set-Content -LiteralPath "$SetupDir\Update\cancel.flag" -Value (Get-Date -Format 'o') -Encoding ASCII -ErrorAction SilentlyContinue
      Log 'cancel-running requested: wrote cancel.flag'
      Set-Status 'rolling_back' 'Cancelling update and rolling back ...' -1 @{ cancellable = $false }
      exit 0
    }
  }
} catch { }
$hasMutex = $mutex.WaitOne(0)
if (-not $hasMutex) { exit 0 }   # one worker at a time (the task also says IgnoreNew)
try {
  if ((Get-Item -LiteralPath $LogFile -ErrorAction SilentlyContinue).Length -gt 1MB) { Remove-Item -LiteralPath $LogFile -Force }
  if ((Test-Path -LiteralPath $ReqFile) -and ((Test-Reparse $ReqFile) -or -not (Test-Path -LiteralPath $ReqFile -PathType Leaf))) { Log 'refused: request.json is not a plain file'; exit 1 }
  $req = Read-Json $ReqFile
  Remove-Item -LiteralPath $ReqFile -Force -ErrorAction SilentlyContinue
  if (-not $req) { Log 'no request'; exit 0 }
  $action = [string]$req.action
  Log "request: $action $([string]$req.tag)"

  if ($action -eq 'cancel') {
    Remove-Item -LiteralPath $PkgDir, $DlDir -Recurse -Force -ErrorAction SilentlyContinue
    Set-Status 'idle' 'The prepared update was removed.'; exit 0
  }

  if ($action -eq 'prepare') {
    $tag = [string]$req.tag
    if ($tag -notmatch '^v\d+(\.\d+){1,3}(-[A-Za-z0-9._-]+)?$') { Fail "Not a release name: $tag" }
    $inst = [string](Read-Json "$Data\version.json").version
    $cmp = Compare-PswVersion $tag $inst
    if ($inst -and ($null -eq $cmp -or $cmp -le 0)) { Fail "PSWloader $tag is not newer than the installed $inst." }   # never a downgrade or a reinstall
    Set-Status 'downloading' "Looking up PSWloader $tag ..." 0 @{ version = $tag }
    [Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12
    $hdr = @{ 'User-Agent' = 'PSWloader-Updater'; 'Accept' = 'application/vnd.github+json' }
    try { $rel = Invoke-RestMethod -Uri "https://api.github.com/repos/$Repo/releases/tags/$tag" -Headers $hdr -TimeoutSec 20 }
    catch {
      if ([string]$_.Exception.Message -match '404') { Fail "PSWloader $tag was not found on GitHub." }
      Fail "GitHub could not be reached ($($_.Exception.Message)). Check the network connection and try again." }
    $asset = @($rel.assets | Where-Object { [string]$_.name -like '*-Updater.zip' }) | Select-Object -First 1
    if (-not $asset) { Fail "Release $tag has no Updater package." }
    $url = [string]$asset.browser_download_url
    if ($url -notlike "https://github.com/$Repo/releases/download/*") { Fail "Unexpected download address for $tag." }
    $want = ''; if ([string]$asset.digest -match '^sha256:([0-9a-fA-F]{64})$') { $want = $Matches[1].ToUpperInvariant() }
    # v1.4.13: remove any leftover pkg.old-* folders and rotate locked $PkgDir out of the way before extracting
    Get-ChildItem -LiteralPath $UpdDir -Directory -Filter 'pkg.old-*' -ErrorAction SilentlyContinue | Remove-Item -Recurse -Force -ErrorAction SilentlyContinue
    Remove-Item -LiteralPath $PkgDir, $DlDir -Recurse -Force -ErrorAction SilentlyContinue
    if (Test-Path -LiteralPath $PkgDir) {
      try { Move-Item -LiteralPath $PkgDir -Destination "$PkgDir.old-$PID" -Force -ErrorAction Stop } catch { }
    }
    New-Item -ItemType Directory -Force -Path $DlDir | Out-Null
    $zip = Join-Path $DlDir 'package.zip'
    # download with progress (HttpWebRequest, 1 MB blocks; the status file at most 4 times a second)
    # v1.3.2-beta_r3: the GitHub CDN closes long transfers now and then ("connection closed by the remote host") - the download
    # resumes from the bytes it has (HTTP Range, a fresh redirect each time), up to 8 tries; a server that ignores the range
    # starts over. The SHA-256 check against GitHub's digest below still decides.
    $total = [int64]$asset.size; $done = [int64]0; $last = [DateTime]::MinValue; $tries = 0
    $spdPrevDone = [int64]0; $spdPrevAt = Get-Date; $speedBps = [double]0
    $out = [IO.File]::Create($zip); $buf = New-Object byte[] 1048576
    try {
      while ($true) {
        $resp = $null; $in = $null
        try {
          $wr = [Net.HttpWebRequest]::Create($url); $wr.UserAgent = 'PSWloader-Updater'; $wr.Timeout = 30000; $wr.ReadWriteTimeout = 60000
          if ($done -gt 0) { $wr.AddRange([int64]$done) }
          $resp = $wr.GetResponse()
          if ($done -gt 0 -and [int]$resp.StatusCode -ne 206) { Log "resume refused (HTTP $([int]$resp.StatusCode)) - from the start"; $out.SetLength(0); $done = 0; $spdPrevDone = 0; $speedBps = 0 }
          if ($done -eq 0 -and $resp.ContentLength -gt 0) { $total = $resp.ContentLength }
          $spdPrevDone = $done; $spdPrevAt = Get-Date
          $in = $resp.GetResponseStream()
          while (($n = $in.Read($buf, 0, $buf.Length)) -gt 0) {
            $out.Write($buf, 0, $n); $done += $n
            $now = Get-Date
            if (($now - $last).TotalMilliseconds -ge 250) {
              $dt = ($now - $spdPrevAt).TotalSeconds
              if ($dt -ge 0.25) {
                $instBps = ($done - $spdPrevDone) / $dt
                $speedBps = if ($speedBps -le 0) { $instBps } else { 0.7 * $speedBps + 0.3 * $instBps }
                $spdPrevDone = $done; $spdPrevAt = $now
              }
              $last = $now; $pct = if ($total -gt 0) { [int](100 * $done / $total) } else { -1 }
              $etaSec = if ($speedBps -gt 1024 -and $total -gt $done) { [int][Math]::Ceiling(($total - $done) / $speedBps) } else { -1 }
              $extra = ''
              if ($speedBps -gt 0) {
                $spdStr = if ($speedBps -ge 1MB) { '{0:N1} MB/s' -f ($speedBps / 1MB) } else { '{0:N0} KB/s' -f ($speedBps / 1KB) }
                $etaStr = if ($etaSec -ge 60) { ', ~{0}m {1}s left' -f [int][Math]::Floor($etaSec / 60), ($etaSec % 60) } elseif ($etaSec -ge 0) { ', ~{0}s left' -f $etaSec } else { '' }
                $extra = " ($spdStr$etaStr)"
              }
              Set-Status 'downloading' ('Downloading PSWloader {0} - {1:N1} / {2:N1} MB{3}' -f $tag, ($done / 1MB), ($total / 1MB), $extra) $pct @{ done = $done; total = $total; speedBps = [int64][Math]::Round($speedBps); etaSec = $etaSec }
            }
          }
          if ($total -gt 0 -and $done -lt $total) { throw "the connection ended at $done of $total bytes" }
          break
        } catch {
          $tries++
          if ($tries -ge 8) { throw }
          Log "download interrupted at $done bytes (try $tries): $($_.Exception.Message) - resuming"
          Set-Status 'downloading' ('Connection lost - resuming at {0:N0} MB ...' -f ($done / 1MB)) $(if ($total -gt 0) { [int](100 * $done / $total) } else { -1 }) @{ done = $done; total = $total }
          Start-Sleep -Seconds ([Math]::Min(2 * $tries, 10))
        } finally { if ($in) { $in.Close() }; if ($resp) { $resp.Close() } }
      }
    } catch { Fail "The download stopped ($($_.Exception.Message)). Try again." }
    finally { $out.Close() }
    if ($total -gt 0 -and $done -ne $total) { Fail 'The download is incomplete. Try again.' }
    Set-Status 'verifying' 'Checking the package ...' 100 @{ done = $done; total = $total }
    $have = (Get-FileHash -LiteralPath $zip -Algorithm SHA256).Hash.ToUpperInvariant()
    if ($want -and $have -ne $want) { Fail 'The package does not match the checksum GitHub lists for it. Try again.' }
    Log "package $([IO.Path]::GetFileName($url)) $done bytes sha256 $have (GitHub $(if ($want) { 'digest matches' } else { 'lists no digest' }))"
    try {
      if (Test-Path -LiteralPath $PkgDir) {
        Remove-Item -LiteralPath $PkgDir -Recurse -Force -ErrorAction SilentlyContinue
        if (Test-Path -LiteralPath $PkgDir) { Move-Item -LiteralPath $PkgDir -Destination "$PkgDir.old-$PID-$(Get-Random)" -Force -ErrorAction Stop }
      }
      New-Item -ItemType Directory -Force -Path $PkgDir | Out-Null
      Add-Type -AssemblyName System.IO.Compression.FileSystem
      [IO.Compression.ZipFile]::ExtractToDirectory($zip, $PkgDir)
    }
    catch { Fail "The package could not be unpacked ($($_.Exception.Message))." }
    Remove-Item -LiteralPath $DlDir -Recurse -Force -ErrorAction SilentlyContinue
    $pv = Read-Json (Join-Path $PkgDir 'payload\version.json')
    if (-not (Test-Path -LiteralPath (Join-Path $PkgDir 'engine\PSWUpdate.ps1')) -or -not $pv) { Fail 'The package is not a PSWloader Updater package.' }
    if ([string]$pv.version -ne $tag) { Fail "The package is PSWloader $($pv.version), not $tag." }
    $instPrep = [string](Read-Json "$Data\version.json").version
    if ($pv.minInstalled -and $instPrep) {
      $bcPrep = Compare-PswVersion $instPrep ([string]$pv.minInstalled)
      if ($null -eq $bcPrep -or $bcPrep -lt 0) { Remove-Item -LiteralPath $PkgDir -Recurse -Force -ErrorAction SilentlyContinue; Fail "This updater updates PSWloader $($pv.minInstalled) or newer; installed is $instPrep. Install PSWloader $tag anew with the install files." }
    }
    Set-Status 'ready' "PSWloader $tag is ready to install." 100 @{ version = $tag; payloadChanged = [bool]$pv.payloadChanged; elfRequiredRev = [string]$pv.elfRequiredRev }
    Log "ready: $tag"; exit 0
  }

  if ($action -eq 'start') {
    $st = Read-Json $StatusFile
    $pv = Read-Json (Join-Path $PkgDir 'payload\version.json')
    if (-not $st -or $st.phase -ne 'ready' -or -not $pv) { Fail 'No prepared update - download it again.' }
    $tag = [string]$pv.version
    $inst = [string](Read-Json "$Data\version.json").version
    $cmp = Compare-PswVersion $tag $inst
    if ($inst -and ($null -eq $cmp -or $cmp -lt 0)) { Remove-Item -LiteralPath $PkgDir -Recurse -Force -ErrorAction SilentlyContinue; Fail "PSWloader $tag is older than the installed $inst." }
    if ($pv.minInstalled -and $inst) {
      $bcStart = Compare-PswVersion $inst ([string]$pv.minInstalled)
      if ($null -eq $bcStart -or $bcStart -lt 0) { Remove-Item -LiteralPath $PkgDir -Recurse -Force -ErrorAction SilentlyContinue; Fail "This updater updates PSWloader $($pv.minInstalled) or newer; installed is $inst. Install PSWloader $tag anew with the install files." }
    }
    $prev = [string](Read-Json "$Data\version.json").version
    Set-Status 'installing' "Installing PSWloader $tag ..." 0 @{ version = $tag }
    New-Item -ItemType Directory -Force "$SetupDir\Update" | Out-Null
    $DetailFile = "$SetupDir\Update\progress-detail.json"
    Remove-Item -LiteralPath "$SetupDir\Update\last-result.txt", "$SetupDir\Update\last-warnings.txt", "$SetupDir\Update\cancel.flag", $DetailFile -Force -ErrorAction SilentlyContinue
    Set-Content -LiteralPath $ProgressFile -Value "1`tStarting the update to PSWloader $tag" -Encoding UTF8
    $ps = "$env:SystemRoot\System32\WindowsPowerShell\v1.0\powershell.exe"
    $p = Start-Process -FilePath $ps -ArgumentList @('-NoProfile', '-NonInteractive', '-ExecutionPolicy', 'Bypass', '-File', "`"$PkgDir\engine\PSWUpdate.ps1`"", '-Root', "`"$PkgDir`"", '-Quiet') -WindowStyle Hidden -PassThru
    $null = $p.Handle
    $lastMirrorAt = [DateTime]::MinValue
    while (-not $p.WaitForExit(400)) {
      try {
        if ((Test-Path -LiteralPath $ReqFile) -and -not (Test-Reparse $ReqFile)) {
          $midReq = Read-Json $ReqFile
          if ($midReq -and [string]$midReq.action -eq 'cancel-running') {
            Remove-Item -LiteralPath $ReqFile -Force -ErrorAction SilentlyContinue
            Set-Content -LiteralPath "$SetupDir\Update\cancel.flag" -Value (Get-Date -Format 'o') -Encoding ASCII -ErrorAction SilentlyContinue
            Log 'cancel-running received in worker loop'
          }
        }
      } catch { }
      $now = Get-Date
      if (($now - $lastMirrorAt).TotalMilliseconds -ge 500 -and (Test-Path -LiteralPath $DetailFile)) {
        $lastMirrorAt = $now
        $pd = Read-Json $DetailFile
        if ($pd) {
          $ph = if ($pd.phase -in 'rolling_back','cancelled') { [string]$pd.phase } else { 'installing' }
          $pctV = if ($null -ne $pd.percent) { [int]$pd.percent } else { -1 }
          $txtV = if ($pd.step) { [string]$pd.step } else { "Installing PSWloader $tag ..." }
          Set-Status $ph $txtV $pctV @{
            version = $tag
            detail = [string]$pd.detail
            slowDisk = [bool]$pd.slowDisk
            slowReason = [string]$pd.slowReason
            cancellable = [bool]$pd.cancellable
          }
        }
      }
    }
    $p.WaitForExit()
    $code = $p.ExitCode
    $lr = try { [string](Get-Content -LiteralPath "$SetupDir\Update\last-result.txt" -Raw -ErrorAction Stop).Trim() } catch { '' }
    $status = ($lr -split '\|')[0]
    if (-not $status) { $status = if ($code -eq 0) { 'OK' } elseif ($code -eq 4) { 'CANCELLED' } elseif ($code -eq 3) { 'BLOCKED' } else { 'FAIL' } }
    $warn = @(try { Get-Content -LiteralPath "$SetupDir\Update\last-warnings.txt" -Encoding UTF8 -ErrorAction Stop | ForEach-Object { [string]$_ } | Where-Object { $_ } } catch { })
    $res = [ordered]@{ version = $tag; previous = $prev; status = $status; exit = $code; payloadChanged = [bool]$pv.payloadChanged; elfRequiredRev = [string]$pv.elfRequiredRev; warnings = $warn; log = ($lr -split '\|')[2]; at = (Get-Date).ToString('o') }
    ($res | ConvertTo-Json -Depth 3) | Set-Content -LiteralPath $ResultFile -Encoding UTF8
    Log "PSWUpdate exit $code ($status)"
    if ($status -eq 'CANCELLED' -or $code -eq 4) {
      Remove-Item -LiteralPath $PkgDir -Recurse -Force -ErrorAction SilentlyContinue
      Remove-Item -LiteralPath "$SetupDir\Update\reboot-pending.txt", "$SetupDir\Update\cancel.flag" -Force -ErrorAction SilentlyContinue
      Set-Status 'cancelled' 'The update was cancelled and rolled back. Your previous version is still installed.' 100 @{ version = $tag; cancellable = $false }
      exit 0
    }
    if ($status -eq 'FAIL' -or $status -eq 'BLOCKED') {
      Add-Content -LiteralPath $ProgressFile -Value "100`tThe update could not be installed" -Encoding UTF8
      Fail $(if ($status -eq 'BLOCKED') { 'This update cannot be installed on this installation - see the update log.' } else { 'The update could not be installed - see the update log.' })
    }
    # the full-screen cover on the following start(s) (PSWloader Reboot Cover task, registered by PSWUpdate.ps1)
    try {
      $prk = [Microsoft.Win32.Registry]::LocalMachine.CreateSubKey('SOFTWARE\PSWloader\PendingRestart', $true, [Microsoft.Win32.RegistryOptions]::Volatile)
      if ($prk) { $prk.SetValue('Reason', 'update'); $prk.SetValue('Version', [string]$tag); $prk.SetValue('At', (Get-Date).ToString('o')); $prk.Close() }
    } catch { }
    Set-Content -LiteralPath "$SetupDir\Update\reboot-pending.txt" -Value @('phase=applying', "step=PSWloader $tag") -Encoding UTF8
    Add-Content -LiteralPath $ProgressFile -Value "100`tRestarting the console ..." -Encoding UTF8
    Remove-Item -LiteralPath $PkgDir -Recurse -Force -ErrorAction SilentlyContinue
    Set-Status 'restarting' 'The update is installed - the console restarts now.' 100 @{ version = $tag }
    try {
      $sv2 = 'HKLM:\SYSTEM\CurrentControlSet\Services\bc250kmd\SharedState\StateV2'
      $act = [string](Get-ItemProperty -Path $sv2 -Name Active -ErrorAction SilentlyContinue).Active
      if ($act -and (Test-Path -LiteralPath "$sv2\Generations\$act\Data")) {
        $d = "$sv2\Generations\$act\Data"
        $gpu = @(Get-PnpDevice -PresentOnly -ErrorAction SilentlyContinue | Where-Object {
          ($_.Class -eq 'Display' -and $_.InstanceId -match 'VEN_1002&DEV_13[0-9A-F]{2}') -or
          ($_.InstanceId -match 'VEN_1002&DEV_13(F[0-9A-F]|D[0-9A-F])')
        })
        $srRes = [string](Get-ItemProperty -Path "$d\StartRecord" -Name Result -ErrorAction SilentlyContinue).Result
        if ($gpu.Count -and $gpu[0].Status -eq 'OK' -and $srRes -notin 'failed', 'guard') {
          $p = Get-ItemProperty -Path $d -ErrorAction SilentlyContinue
          if ($p -and $null -ne $p.UnconfirmedStarts -and [int]$p.UnconfirmedStarts -gt 0) {
            New-ItemProperty -Path $d -Name 'UnconfirmedStarts' -PropertyType DWord -Value 0 -Force | Out-Null
          }
          if ($p -and $p.CuMode -eq 40 -and $p.CuModeLastApplied -eq 40 -and $null -ne $p.CuModePending -and [int]$p.CuModePending -gt 0) {
            $pend = [int]$p.CuModePending
            Remove-ItemProperty -Path $d -Name 'CuModePending' -ErrorAction SilentlyContinue
            New-ItemProperty -Path $d -Name 'CuModeConfirmed' -PropertyType DWord -Value $pend -Force | Out-Null
            Log "cumode: confirmed pending 40 CU request ($pend) before update restart"
          }
        }
      }
    } catch { }
    Start-Sleep -Seconds 3
    & "$env:SystemRoot\System32\shutdown.exe" /r /t 2 /d p:2:17 /c "PSWloader update to $tag" | Out-Null
    if ($LASTEXITCODE) { Log "shutdown.exe exit $LASTEXITCODE - Restart-Computer"; try { Restart-Computer -Force -ErrorAction Stop } catch { Log "restart refused: $($_.Exception.Message)"; Set-Status 'failed' 'The update is installed, but Windows did not restart. Restart the console from the Start menu.' 100 } }
    exit 0
  }
  Log "unknown action '$action'"
} catch {
  Log "ERROR: $($_.Exception.Message)"; try { Set-Status 'failed' "The update worker stopped: $($_.Exception.Message)" } catch { }
  exit 1
} finally { if ($hasMutex) { $mutex.ReleaseMutex() } }
