# PSWLang.ps1 v1.0 (PSWloader v1.3.4-beta-r1) - shared localization & vector flag helper for all PSWloader UI scripts
# (PSWDashboard.ps1, psw-welcome.ps1, PSWUpdateScreen.ps1, PSWRebootScreen.ps1, PSWUpdateCheck.ps1, PSWProgress.ps1).
# Keeps all non-English strings in lang\<id>.json so scripts stay English-only and community-translatable.

$script:PswLangId = 'en'
$script:PswLangMap = New-Object 'System.Collections.Generic.Dictionary[string,string]' ([StringComparer]::Ordinal)
$script:PswLangLowMap = New-Object 'System.Collections.Generic.Dictionary[string,string]' ([StringComparer]::OrdinalIgnoreCase)
$script:PswLangOrig = New-Object 'System.Runtime.CompilerServices.ConditionalWeakTable[object,hashtable]'

function Test-PswLangChosen {
  try {
    $v = [string](Get-ItemProperty -Path 'HKCU:\Software\PSWloader' -Name Language -ErrorAction SilentlyContinue).Language
    if ($v -and $v -ne 'auto') { return $true }
  } catch { }
  try {
    $f = "$env:ProgramData\PSWloader\language.txt"
    if (Test-Path -LiteralPath $f) {
      $v = ([string](Get-Content -LiteralPath $f -Raw -Encoding UTF8 -ErrorAction SilentlyContinue)).Trim()
      if ($v -and $v -ne 'auto') { return $true }
    }
  } catch { }
  try {
    $v = [string](Get-ItemProperty -Path 'HKLM:\SOFTWARE\PSWloader' -Name Language -ErrorAction SilentlyContinue).Language
    if ($v -and $v -ne 'auto') { return $true }
  } catch { }
  return $false
}

function Get-PswLangCode {
  $valid = @('en', 'de', 'es', 'fr', 'pt', 'zh-CN')
  foreach ($cand in @(
    $(try { [string](Get-ItemProperty -Path 'HKCU:\Software\PSWloader' -Name Language -ErrorAction SilentlyContinue).Language } catch { '' }),
    $(try { $f = "$env:ProgramData\PSWloader\language.txt"; if (Test-Path -LiteralPath $f) { ([string](Get-Content -LiteralPath $f -Raw -Encoding UTF8 -ErrorAction SilentlyContinue)).Trim() } else { '' } } catch { '' }),
    $(try { [string](Get-ItemProperty -Path 'HKLM:\SOFTWARE\PSWloader' -Name Language -ErrorAction SilentlyContinue).Language } catch { '' })
  )) {
    if ($cand -and ($valid -contains $cand)) { return $cand }
  }
  # Fallback for SYSTEM / elevated context when language was previously stored only in a user's HKCU hive
  try {
    foreach ($uKey in (Get-ChildItem 'Registry::HKEY_USERS' -ErrorAction SilentlyContinue)) {
      if ($uKey.PSChildName -match '^S-1-5-21-' -and $uKey.PSChildName -notlike '*_Classes') {
        $cand = [string](Get-ItemProperty -Path "Registry::$($uKey.Name)\Software\PSWloader" -Name Language -ErrorAction SilentlyContinue).Language
        if ($cand -and ($valid -contains $cand)) { return $cand }
      }
    }
  } catch { }
  try {
    $cn = [Globalization.CultureInfo]::InstalledUICulture.Name
    if (-not $cn) { $cn = (Get-Culture).Name }
    if ($cn -like 'de-*' -or $cn -eq 'de') { return 'de' }
    if ($cn -like 'es-*' -or $cn -eq 'es') { return 'es' }
    if ($cn -like 'fr-*' -or $cn -eq 'fr') { return 'fr' }
    if ($cn -like 'pt-*' -or $cn -eq 'pt') { return 'pt' }
    if ($cn -like 'zh-*' -or $cn -eq 'zh') { return 'zh-CN' }
  } catch { }
  return 'en'
}

function Set-PswLangCode([string]$Code) {
  if (-not $Code) { return }
  try {
    $k = 'HKCU:\Software\PSWloader'
    if (-not (Test-Path $k)) { New-Item -Path $k -Force | Out-Null }
    Set-ItemProperty -Path $k -Name Language -Value $Code -Type String -ErrorAction SilentlyContinue
  } catch { }
  try {
    $dir = "$env:ProgramData\PSWloader"
    if (-not (Test-Path -LiteralPath $dir)) { New-Item -ItemType Directory -Path $dir -Force | Out-Null }
    [IO.File]::WriteAllText((Join-Path $dir 'language.txt'), $Code, [Text.UTF8Encoding]::new($false))
  } catch { }
  try {
    $k2 = 'HKLM:\SOFTWARE\PSWloader'
    if (-not (Test-Path $k2)) { New-Item -Path $k2 -Force -ErrorAction SilentlyContinue | Out-Null }
    Set-ItemProperty -Path $k2 -Name Language -Value $Code -Type String -ErrorAction SilentlyContinue
  } catch { }
  $script:PswLangId = $Code
}

function Initialize-PswLang([string]$Override = '') {
  $script:PswLangMap = New-Object 'System.Collections.Generic.Dictionary[string,string]' ([StringComparer]::Ordinal)
  $script:PswLangLowMap = New-Object 'System.Collections.Generic.Dictionary[string,string]' ([StringComparer]::OrdinalIgnoreCase)
  $code = if ($Override) { $Override } else { Get-PswLangCode }
  $script:PswLangId = $code
  if ($code -eq 'en') { return }
  $dirs = @(
    $(if ($PSScriptRoot) { Join-Path $PSScriptRoot 'lang' }),
    "$env:ProgramFiles\PSWloader\lang",
    'C:\PSWSetup\Update\lang',
    "$env:ProgramData\PSWloader\lang",
    $(if ($PSScriptRoot) { Join-Path (Split-Path -Parent $PSScriptRoot) 'dashboard\lang' })
  ) | Where-Object { $_ }
  $file = $null
  foreach ($d in $dirs) {
    $cand = Join-Path $d "$code.json"
    if (Test-Path -LiteralPath $cand) { $file = $cand; break }
  }
  if (-not $file) { return }
  $raw = ''
  try { $raw = Get-Content -LiteralPath $file -Raw -Encoding UTF8 -ErrorAction Stop } catch { return }
  $addPair = {
    param([string]$k, [string]$v)
    if (-not $k -or $k -eq '_meta') { return }
    $script:PswLangMap[$k] = $v
    if (-not $script:PswLangLowMap.ContainsKey($k)) { $script:PswLangLowMap[$k] = $v }
  }
  try {
    $obj = $raw | ConvertFrom-Json -ErrorAction Stop
    foreach ($p in $obj.PSObject.Properties) {
      if ($p.Value -is [string]) { & $addPair $p.Name $p.Value }
    }
  } catch {
    try {
      Add-Type -AssemblyName System.Web.Extensions -ErrorAction Stop
      $ser = New-Object System.Web.Script.Serialization.JavaScriptSerializer
      $ser.MaxJsonLength = [int]::MaxValue
      $dict = $ser.DeserializeObject($raw)
      if ($dict -is [System.Collections.IDictionary]) {
        foreach ($k in $dict.Keys) {
          if ($dict[$k] -is [string]) { & $addPair ([string]$k) ([string]$dict[$k]) }
        }
      }
    } catch { }
  }
}

function L([string]$Text) {
  if (-not $Text -or -not $script:PswLangMap.Count) { return $Text }
  $hit = $null
  if ($script:PswLangMap.ContainsKey($Text)) {
    $hit = $script:PswLangMap[$Text]
  } elseif ($script:PswLangLowMap -and $script:PswLangLowMap.ContainsKey($Text)) {
    $hit = $script:PswLangLowMap[$Text]
  }
  if ($null -ne $hit) {
    if ($Text.Length -ge 3 -and $Text -ceq $Text.ToUpper() -and $Text -cne $Text.ToLower()) { return $hit.ToUpper() }
    return $hit
  }
  # Parameterized dynamic patterns so interpolated UI lines translate cleanly too
  if ($Text -match '^Updating PSWloader (.+) \.\.\.$' -and $script:PswLangMap.ContainsKey('Updating PSWloader {0} ...')) {
    return ($script:PswLangMap['Updating PSWloader {0} ...'] -f $Matches[1])
  }
  if ($Text -match '^Updating PSWloader to (.+)$' -and $script:PswLangMap.ContainsKey('Updating PSWloader to {0}')) {
    return ($script:PswLangMap['Updating PSWloader to {0}'] -f $Matches[1])
  }
  if ($Text -match '^Last check: (.+)$' -and $script:PswLangMap.ContainsKey('Last check: {0}')) {
    return ($script:PswLangMap['Last check: {0}'] -f $Matches[1])
  }
  if ($Text -match '^PSWloader (.+) is available$' -and $script:PswLangMap.ContainsKey('PSWloader {0} is available')) {
    return ($script:PswLangMap['PSWloader {0} is available'] -f $Matches[1])
  }
  if ($Text -match '^Updates for (.+)$' -and $script:PswLangMap.ContainsKey('Updates for {0}')) {
    return ($script:PswLangMap['Updates for {0}'] -f $Matches[1])
  }
  if ($Text -match '^See also: (.+) news$' -and $script:PswLangMap.ContainsKey('See also: {0} news')) {
    return ($script:PswLangMap['See also: {0} news'] -f $Matches[1])
  }
  if ($Text -match '^Done: (.+)$' -and $script:PswLangMap.ContainsKey('Done: {0}')) {
    return ($script:PswLangMap['Done: {0}'] -f $Matches[1])
  }
  if ($Text -match '^(.+)\. Please do not switch it off\.$' -and $script:PswLangMap.ContainsKey('{0}. Please do not switch it off.')) {
    $inner = L $Matches[1]
    return ($script:PswLangMap['{0}. Please do not switch it off.'] -f $inner)
  }
  if ($Text -match '^(\d+) problem$' -and $script:PswLangMap.ContainsKey('{0} problem')) {
    return ($script:PswLangMap['{0} problem'] -f $Matches[1])
  }
  if ($Text -match '^(\d+) problems$' -and $script:PswLangMap.ContainsKey('{0} problems')) {
    return ($script:PswLangMap['{0} problems'] -f $Matches[1])
  }
  if ($Text -match '^(\d+) note$' -and $script:PswLangMap.ContainsKey('{0} note')) {
    return ($script:PswLangMap['{0} note'] -f $Matches[1])
  }
  if ($Text -match '^(\d+) notes$' -and $script:PswLangMap.ContainsKey('{0} notes')) {
    return ($script:PswLangMap['{0} notes'] -f $Matches[1])
  }
  if ($Text -match '^Drive ([A-Z]:)$' -and $script:PswLangMap.ContainsKey('Drive {0}')) {
    return ($script:PswLangMap['Drive {0}'] -f $Matches[1])
  }
  if ($Text -match '^PSWloader (.+) is ready to install\.$' -and $script:PswLangMap.ContainsKey('PSWloader {0} is ready to install.')) {
    return ($script:PswLangMap['PSWloader {0} is ready to install.'] -f $Matches[1])
  }
  if ($Text -match '^since (.+)$' -and $script:PswLangMap.ContainsKey('since {0}')) {
    return ($script:PswLangMap['since {0}'] -f $Matches[1])
  }
  if ($Text -match '^(.+) usable by Windows$' -and $script:PswLangMap.ContainsKey('{0} usable by Windows')) {
    return ($script:PswLangMap['{0} usable by Windows'] -f $Matches[1])
  }
  if ($Text -match '^(.+) video memory$' -and $script:PswLangMap.ContainsKey('{0} video memory')) {
    return ($script:PswLangMap['{0} video memory'] -f $Matches[1])
  }
  if ($Text -match '^System software (.+)$' -and $script:PswLangMap.ContainsKey('System software {0}')) {
    return ($script:PswLangMap['System software {0}'] -f $Matches[1])
  }
  if ($Text -match '^Downloading PSWloader (.+) \.\.\.$' -and $script:PswLangMap.ContainsKey('Downloading PSWloader {0} ...')) {
    return ($script:PswLangMap['Downloading PSWloader {0} ...'] -f $Matches[1])
  }
  if ($Text -match '^Installing PSWloader (.+) \.\.\.$' -and $script:PswLangMap.ContainsKey('Installing PSWloader {0} ...')) {
    return ($script:PswLangMap['Installing PSWloader {0} ...'] -f $Matches[1])
  }
  if ($Text -match '^PSWloader (.+) is downloaded$' -and $script:PswLangMap.ContainsKey('PSWloader {0} is downloaded')) {
    return ($script:PswLangMap['PSWloader {0} is downloaded'] -f $Matches[1])
  }
  if ($Text -match '^checked (.+)$' -and $script:PswLangMap.ContainsKey('checked {0}')) {
    return ($script:PswLangMap['checked {0}'] -f $Matches[1])
  }
  # Health check dynamic warnings & problem messages (PSWSelfCheck.ps1 + live checks + v1.3 security)
  if ($Text -match '^Checking \.\.\. (\d+) of (\d+) done$' -and $script:PswLangMap.ContainsKey('Checking ... {0} of {1} done')) {
    return ($script:PswLangMap['Checking ... {0} of {1} done'] -f $Matches[1], $Matches[2])
  }
  if ($Text -match '^Checking \.\.\. (\d+) s$' -and $script:PswLangMap.ContainsKey('Checking ... {0} s')) {
    return ($script:PswLangMap['Checking ... {0} s'] -f $Matches[1])
  }
  if ($Text -match '^PSWloader needs a restart to finish applying changes \((.+)\)\.$' -and $script:PswLangMap.ContainsKey('PSWloader needs a restart to finish applying changes ({0}).')) {
    return ($script:PswLangMap['PSWloader needs a restart to finish applying changes ({0}).'] -f $Matches[1])
  }
  if ($Text -match '^This Windows was set up on other hardware \((.+)\)\.$' -and $script:PswLangMap.ContainsKey('This Windows was set up on other hardware ({0}).')) {
    return ($script:PswLangMap['This Windows was set up on other hardware ({0}).'] -f $Matches[1])
  }
  if ($Text -match '^Windows was not started by PSWloader \(BIOS: (.+)\)\.$' -and $script:PswLangMap.ContainsKey('Windows was not started by PSWloader (BIOS: {0}).')) {
    return ($script:PswLangMap['Windows was not started by PSWloader (BIOS: {0}).'] -f $Matches[1])
  }
  if ($Text -match '^PSWloader\.elf is outdated \((.+)\)\. Replace it in the Payload Manager with the one from the (.+) release\.$' -and $script:PswLangMap.ContainsKey('PSWloader.elf is outdated ({0}). Replace it in the Payload Manager with the one from the {1} release.')) {
    return ($script:PswLangMap['PSWloader.elf is outdated ({0}). Replace it in the Payload Manager with the one from the {1} release.'] -f $Matches[1], $Matches[2])
  }
  if ($Text -match '^(.+) still runs - the update put (.+) on the EFI partition, it starts after the restart\.$' -and $script:PswLangMap.ContainsKey('{0} still runs - the update put {1} on the EFI partition, it starts after the restart.')) {
    return ($script:PswLangMap['{0} still runs - the update put {1} on the EFI partition, it starts after the restart.'] -f $Matches[1], $Matches[2])
  }
  if ($Text -match '^(.+) - older than in PSWloader (.+) \((.+)\)\. Run the updater, and replace PSWloader\.elf if it stays old after a restart\.$' -and $script:PswLangMap.ContainsKey('{0} - older than in PSWloader {1} ({2}). Run the updater, and replace PSWloader.elf if it stays old after a restart.')) {
    return ($script:PswLangMap['{0} - older than in PSWloader {1} ({2}). Run the updater, and replace PSWloader.elf if it stays old after a restart.'] -f $Matches[1], $Matches[2], $Matches[3])
  }
  if ($Text -match '^Version (.+) still loaded - (.+) is installed and loads after the restart\.$' -and $script:PswLangMap.ContainsKey('Version {0} still loaded - {1} is installed and loads after the restart.')) {
    return ($script:PswLangMap['Version {0} still loaded - {1} is installed and loads after the restart.'] -f $Matches[1], $Matches[2])
  }
  if ($Text -match '^Running, version (.+) - older than expected for PSWloader (.+) \((.+)\)\. Run the updater\.$' -and $script:PswLangMap.ContainsKey('Running, version {0} - older than expected for PSWloader {1} ({2}). Run the updater.')) {
    return ($script:PswLangMap['Running, version {0} - older than expected for PSWloader {1} ({2}). Run the updater.'] -f $Matches[1], $Matches[2], $Matches[3])
  }
  if ($Text -match '^The device reports a problem \(code (.+)\)\.$' -and $script:PswLangMap.ContainsKey('The device reports a problem (code {0}).')) {
    return ($script:PswLangMap['The device reports a problem (code {0}).'] -f $Matches[1])
  }
  if ($Text -match '^The Wi-Fi chip did not start \(step (.+), code (.+)\)\. Switch the console off completely and start PSWloader again from GameOS\.$' -and $script:PswLangMap.ContainsKey('The Wi-Fi chip did not start (step {0}, code {1}). Switch the console off completely and start PSWloader again from GameOS.')) {
    return ($script:PswLangMap['The Wi-Fi chip did not start (step {0}, code {1}). Switch the console off completely and start PSWloader again from GameOS.'] -f $Matches[1], $Matches[2])
  }
  if ($Text -match '^The Wi-Fi driver runs but has found no networks in (\d+) scans\.$' -and $script:PswLangMap.ContainsKey('The Wi-Fi driver runs but has found no networks in {0} scans.')) {
    return ($script:PswLangMap['The Wi-Fi driver runs but has found no networks in {0} scans.'] -f $Matches[1])
  }
  if ($Text -match '^The HDMI audio controller reports a problem \((.+)\)\.$' -and $script:PswLangMap.ContainsKey('The HDMI audio controller reports a problem ({0}).')) {
    return ($script:PswLangMap['The HDMI audio controller reports a problem ({0}).'] -f $Matches[1])
  }
  if ($Text -match '^The HDMI audio codec reports a problem \((.+)\)\.$' -and $script:PswLangMap.ContainsKey('The HDMI audio codec reports a problem ({0}).')) {
    return ($script:PswLangMap['The HDMI audio codec reports a problem ({0}).'] -f $Matches[1])
  }
  if ($Text -match '^No HDMI sound - the graphics driver did not start its audio part \((.+)\)\. Run the PSWloader updater to get the graphics driver with HDMI sound\.$' -and $script:PswLangMap.ContainsKey('No HDMI sound - the graphics driver did not start its audio part ({0}). Run the PSWloader updater to get the graphics driver with HDMI sound.')) {
    return ($script:PswLangMap['No HDMI sound - the graphics driver did not start its audio part ({0}). Run the PSWloader updater to get the graphics driver with HDMI sound.'] -f $Matches[1])
  }
  if ($Text -match '^The Windows audio service is not running \((.+)\)\.$' -and $script:PswLangMap.ContainsKey('The Windows audio service is not running ({0}).')) {
    return ($script:PswLangMap['The Windows audio service is not running ({0}).'] -f $Matches[1])
  }
  if ($Text -match '^The HDMI sound check could not run: (.+)$' -and $script:PswLangMap.ContainsKey('The HDMI sound check could not run: {0}')) {
    return ($script:PswLangMap['The HDMI sound check could not run: {0}'] -f $Matches[1])
  }
  if ($Text -match '^(.+) \(run PSWloader updater to fix\)\.$' -and $script:PswLangMap.ContainsKey('{0} (run PSWloader updater to fix).')) {
    return ($script:PswLangMap['{0} (run PSWloader updater to fix).'] -f $Matches[1])
  }
  if ($Text -match '^(\d+) device\(s\) with a problem: (.+)\.$' -and $script:PswLangMap.ContainsKey('{0} device(s) with a problem: {1}.')) {
    return ($script:PswLangMap['{0} device(s) with a problem: {1}.'] -f $Matches[1], $Matches[2])
  }
  if ($Text -match '^The task (.+) is missing - run the PSWloader updater\.$' -and $script:PswLangMap.ContainsKey('The task {0} is missing - run the PSWloader updater.')) {
    return ($script:PswLangMap['The task {0} is missing - run the PSWloader updater.'] -f $Matches[1])
  }
  if ($Text -match '^The task (.+) is turned off\.$' -and $script:PswLangMap.ContainsKey('The task {0} is turned off.')) {
    return ($script:PswLangMap['The task {0} is turned off.'] -f $Matches[1])
  }
  if ($Text -match '^Not running - the task (.+) stopped with error (.+)\.$' -and $script:PswLangMap.ContainsKey('Not running - the task {0} stopped with error {1}.')) {
    return ($script:PswLangMap['Not running - the task {0} stopped with error {1}.'] -f $Matches[1], $Matches[2])
  }
  if ($Text -match '^The service is not running \(state (.+), exit code (.+)\)\.$' -and $script:PswLangMap.ContainsKey('The service is not running (state {0}, exit code {1}).')) {
    return ($script:PswLangMap['The service is not running (state {0}, exit code {1}).'] -f $Matches[1], $Matches[2])
  }
  if ($Text -match '^Windows services stopped unexpectedly in the last 24 hours: (.+) \(Event Log: System ID 7031/7034; support zip: events\\System-errors\.txt & games\\game-anticheat-logs\.txt\)\.$' -and $script:PswLangMap.ContainsKey('Windows services stopped unexpectedly in the last 24 hours: {0} (Event Log: System ID 7031/7034; support zip: events\System-errors.txt & games\game-anticheat-logs.txt).')) {
    return ($script:PswLangMap['Windows services stopped unexpectedly in the last 24 hours: {0} (Event Log: System ID 7031/7034; support zip: events\System-errors.txt & games\game-anticheat-logs.txt).'] -f $Matches[1])
  }
  if ($Text -match '^Windows services stopped unexpectedly in the last 24 hours: (.+)\. The support zip has the details\.$' -and $script:PswLangMap.ContainsKey('Windows services stopped unexpectedly in the last 24 hours: {0}. The support zip has the details.')) {
    return ($script:PswLangMap['Windows services stopped unexpectedly in the last 24 hours: {0}. The support zip has the details.'] -f $Matches[1])
  }
  if ($Text -match '^Only (.+) GB free on C:\. Windows needs more room to run and update\.$' -and $script:PswLangMap.ContainsKey('Only {0} GB free on C:. Windows needs more room to run and update.')) {
    return ($script:PswLangMap['Only {0} GB free on C:. Windows needs more room to run and update.'] -f $Matches[1])
  }
  if ($Text -match '^(.+) GB free on C: - getting low\.$' -and $script:PswLangMap.ContainsKey('{0} GB free on C: - getting low.')) {
    return ($script:PswLangMap['{0} GB free on C: - getting low.'] -f $Matches[1])
  }
  if ($Text -match '^Windows stopped with an error once in the last 7 days \(log: (.+); support zip: windows\\minidump\\ & events\\critical-drivers-and-crashes\.txt\)\.$' -and $script:PswLangMap.ContainsKey('Windows stopped with an error once in the last 7 days (log: {0}; support zip: windows\minidump\ & events\critical-drivers-and-crashes.txt).')) {
    return ($script:PswLangMap['Windows stopped with an error once in the last 7 days (log: {0}; support zip: windows\minidump\ & events\critical-drivers-and-crashes.txt).'] -f $Matches[1])
  }
  if ($Text -match '^Windows stopped with an error (\d+) times in the last 7 days \(latest: (.+); support zip: windows\\minidump\\ & events\\critical-drivers-and-crashes\.txt\)\.$' -and $script:PswLangMap.ContainsKey('Windows stopped with an error {0} times in the last 7 days (latest: {1}; support zip: windows\minidump\ & events\critical-drivers-and-crashes.txt).')) {
    return ($script:PswLangMap['Windows stopped with an error {0} times in the last 7 days (latest: {1}; support zip: windows\minidump\ & events\critical-drivers-and-crashes.txt).'] -f $Matches[1], $Matches[2])
  }
  if ($Text -match '^Windows stopped with an error (\d+) times in the last 7 days \(the reports are in the zip\)\.$' -and $script:PswLangMap.ContainsKey('Windows stopped with an error {0} times in the last 7 days (the reports are in the zip).')) {
    return ($script:PswLangMap['Windows stopped with an error {0} times in the last 7 days (the reports are in the zip).'] -f $Matches[1])
  }
  if ($Text -match '^(\d+) recent start\(s\) followed a crash or an unexpected shutdown \(Event Log: System ID 41/1001/6008; support zip: dev\\boot-history\.txt & events\\boots-and-shutdowns\.txt\)\.$' -and $script:PswLangMap.ContainsKey('{0} recent start(s) followed a crash or an unexpected shutdown (Event Log: System ID 41/1001/6008; support zip: dev\boot-history.txt & events\boots-and-shutdowns.txt).')) {
    return ($script:PswLangMap['{0} recent start(s) followed a crash or an unexpected shutdown (Event Log: System ID 41/1001/6008; support zip: dev\boot-history.txt & events\boots-and-shutdowns.txt).'] -f $Matches[1])
  }
  if ($Text -match '^(\d+) of the last (\d+) starts followed a crash or an unexpected shutdown \(details in the zip\)\.$' -and $script:PswLangMap.ContainsKey('{0} of the last {1} starts followed a crash or an unexpected shutdown (details in the zip).')) {
    return ($script:PswLangMap['{0} of the last {1} starts followed a crash or an unexpected shutdown (details in the zip).'] -f $Matches[1], $Matches[2])
  }
  if ($Text -match '^(.+) - not tested, the drive check reached its time limit\.$' -and $script:PswLangMap.ContainsKey('{0} - not tested, the drive check reached its time limit.')) {
    return ($script:PswLangMap['{0} - not tested, the drive check reached its time limit.'] -f $Matches[1])
  }
  if ($Text -match '^(.+) - not tested, less than 1 GB free\.$' -and $script:PswLangMap.ContainsKey('{0} - not tested, less than 1 GB free.')) {
    return ($script:PswLangMap['{0} - not tested, less than 1 GB free.'] -f $Matches[1])
  }
  if ($Text -match '^(.+) - not tested, the drive is full\.$' -and $script:PswLangMap.ContainsKey('{0} - not tested, the drive is full.')) {
    return ($script:PswLangMap['{0} - not tested, the drive is full.'] -f $Matches[1])
  }
  if ($Text -match '^(.+) - not tested, (.+)\.$' -and $script:PswLangMap.ContainsKey('{0} - not tested, {1}.')) {
    return ($script:PswLangMap['{0} - not tested, {1}.'] -f $Matches[1], $Matches[2])
  }
  if ($Text -match '^(.+) - (.+) failed \((.+)\)\. The drive or its connection may be faulty - back up your data\.$' -and $script:PswLangMap.ContainsKey('{0} - {1} failed ({2}). The drive or its connection may be faulty - back up your data.')) {
    return ($script:PswLangMap['{0} - {1} failed ({2}). The drive or its connection may be faulty - back up your data.'] -f $Matches[1], $Matches[2], $Matches[3])
  }
  if ($Text -match '^(.+): the data read back differs from what was written \(at (.+) MB\)\. The drive or its connection may be faulty - back up your data\.$' -and $script:PswLangMap.ContainsKey('{0}: the data read back differs from what was written (at {1} MB). The drive or its connection may be faulty - back up your data.')) {
    return ($script:PswLangMap['{0}: the data read back differs from what was written (at {1} MB). The drive or its connection may be faulty - back up your data.'] -f $Matches[1], $Matches[2])
  }
  if ($Text -match '^The read/write check could not run: (.+)$' -and $script:PswLangMap.ContainsKey('The read/write check could not run: {0}')) {
    return ($script:PswLangMap['The read/write check could not run: {0}'] -f $Matches[1])
  }
  if ($Text -match '^SoC at (\d+) .C - the console is close to its limit\. Check that the vents are free\.$' -and $script:PswLangMap.ContainsKey('SoC at {0} C - the console is close to its limit. Check that the vents are free.')) {
    return ($script:PswLangMap['SoC at {0} C - the console is close to its limit. Check that the vents are free.'] -f $Matches[1])
  }
  if ($Text -match '^SoC at (\d+) .C - running hot\.$' -and $script:PswLangMap.ContainsKey('SoC at {0} C - running hot.')) {
    return ($script:PswLangMap['SoC at {0} C - running hot.'] -f $Matches[1])
  }
  if ($Text -match '^Windows 11 Home \((.+)\) detected - PSWloader v1\.3 CKS requires Windows 11 Pro / Enterprise / Education\.$' -and $script:PswLangMap.ContainsKey('Windows 11 Home ({0}) detected - PSWloader v1.3 CKS requires Windows 11 Pro / Enterprise / Education.')) {
    return ($script:PswLangMap['Windows 11 Home ({0}) detected - PSWloader v1.3 CKS requires Windows 11 Pro / Enterprise / Education.'] -f $Matches[1])
  }
  if ($Text -match '^(\d+) unsigned PS5/platform driver\(s\) detected\.$' -and $script:PswLangMap.ContainsKey('{0} unsigned PS5/platform driver(s) detected.')) {
    return ($script:PswLangMap['{0} unsigned PS5/platform driver(s) detected.'] -f $Matches[1])
  }
  if ($Text -match '^Repairing: (.+)$' -and $script:PswLangMap.ContainsKey('Repairing: {0}')) {
    return ($script:PswLangMap['Repairing: {0}'] -f (L $Matches[1]))
  }
  if ($Text -match '^cleared (\d+) crash dump\(s\) from Windows Minidump \(archived in PSWloader logs\)$' -and $script:PswLangMap.ContainsKey('cleared {0} crash dump(s) from Windows Minidump (archived in PSWloader logs)')) {
    return ($script:PswLangMap['cleared {0} crash dump(s) from Windows Minidump (archived in PSWloader logs)'] -f $Matches[1])
  }
  if ($Text -match '^could not clear all crash dumps \((\d+) remaining\)$' -and $script:PswLangMap.ContainsKey('could not clear all crash dumps ({0} remaining)')) {
    return ($script:PswLangMap['could not clear all crash dumps ({0} remaining)'] -f $Matches[1])
  }
  if ($Text -match '^could not save the clear timestamp \((.+)\)$' -and $script:PswLangMap.ContainsKey('could not save the clear timestamp ({0})')) {
    return ($script:PswLangMap['could not save the clear timestamp ({0})'] -f $Matches[1])
  }
  if ($Text -match '^stop codes: (.+)$' -and $script:PswLangMap.ContainsKey('stop codes: {0}')) {
    return ($script:PswLangMap['stop codes: {0}'] -f $Matches[1])
  }
  if ($Text -match '^The check still reports: (.+)$' -and $script:PswLangMap.ContainsKey('The check still reports: {0}')) {
    return ($script:PswLangMap['The check still reports: {0}'] -f (L $Matches[1]))
  }
  if ($Text -match "^handled together with '(.+)'$" -and $script:PswLangMap.ContainsKey("handled together with '{0}'")) {
    return ($script:PswLangMap["handled together with '{0}'"] -f (L $Matches[1]))
  }
  if ($Text -match "^no automatic repair for '(.+)'$" -and $script:PswLangMap.ContainsKey("no automatic repair for '{0}'")) {
    return ($script:PswLangMap["no automatic repair for '{0}'"] -f $Matches[1])
  }
  if ($Text -match '^Currently (.+) GB$' -and $script:PswLangMap.ContainsKey('Currently {0} GB')) {
    return ($script:PswLangMap['Currently {0} GB'] -f $Matches[1])
  }
  if ($Text -match '^\(~(.+) GB system memory\)$' -and $script:PswLangMap.ContainsKey('(~{0} GB system memory)')) {
    return ($script:PswLangMap['(~{0} GB system memory)'] -f $Matches[1])
  }
  if ($Text -match '^Saved \((.+?) GB\)\. Restart Windows to apply\.$' -and $script:PswLangMap.ContainsKey('Saved ({0} GB). Restart Windows to apply.')) {
    return ($script:PswLangMap['Saved ({0} GB). Restart Windows to apply.'] -f $Matches[1])
  }
  if ($Text -match '^Could not save VRAM setting \((.+)\)\.$' -and $script:PswLangMap.ContainsKey('Could not save VRAM setting ({0}).')) {
    return ($script:PswLangMap['Could not save VRAM setting ({0}).'] -f $Matches[1])
  }
  if ($Text -match '^Cleared (.+)\.$' -and $script:PswLangMap.ContainsKey('Cleared {0}.')) {
    return ($script:PswLangMap['Cleared {0}.'] -f $Matches[1])
  }
  if ($Text -match '^\((\d+) file\(s\) in use skipped\)$' -and $script:PswLangMap.ContainsKey('({0} file(s) in use skipped)')) {
    return ($script:PswLangMap['({0} file(s) in use skipped)'] -f $Matches[1])
  }
  if ($Text -match '^(.+) \((\d+) programs\)$' -and $script:PswLangMap.ContainsKey('{0} ({1} programs)')) {
    return ($script:PswLangMap['{0} ({1} programs)'] -f $Matches[1], $Matches[2])
  }
  if ($Text -match '^Verdict (.+)$' -and $script:PswLangMap.ContainsKey('Verdict {0}')) {
    return ($script:PswLangMap['Verdict {0}'] -f $Matches[1])
  }
  if ($Text -match '^(\d+) compute units active$' -and $script:PswLangMap.ContainsKey('{0} compute units active')) {
    return ($script:PswLangMap['{0} compute units active'] -f $Matches[1])
  }
  if ($Text -match '^(\d+) of 60 compute units active$' -and $script:PswLangMap.ContainsKey('{0} of 60 compute units active')) {
    return ($script:PswLangMap['{0} of 60 compute units active'] -f $Matches[1])
  }
  if ($Text -match '^Version (.+) is installed\.$' -and $script:PswLangMap.ContainsKey('Version {0} is installed.')) {
    return ($script:PswLangMap['Version {0} is installed.'] -f $Matches[1])
  }
  if ($Text -match '^Version (.+) is installed, but core files are missing \((.+)\)\. Run Troubleshoot to restore\.$' -and $script:PswLangMap.ContainsKey('Version {0} is installed, but core files are missing ({1}). Run Troubleshoot to restore.')) {
    return ($script:PswLangMap['Version {0} is installed, but core files are missing ({1}). Run Troubleshoot to restore.'] -f $Matches[1], $Matches[2])
  }
  if ($Text -match '^(\d+) of 16 CPU threads active \(check BCD numproc or Stage-2 EFI flags - run Troubleshoot\)\.$' -and $script:PswLangMap.ContainsKey('{0} of 16 CPU threads active (check BCD numproc or Stage-2 EFI flags - run Troubleshoot).')) {
    return ($script:PswLangMap['{0} of 16 CPU threads active (check BCD numproc or Stage-2 EFI flags - run Troubleshoot).'] -f $Matches[1])
  }
  if ($Text -match '^EFI System Partition and Windows Boot Manager verified on disk (\d+)\.$' -and $script:PswLangMap.ContainsKey('EFI System Partition and Windows Boot Manager verified on disk {0}.')) {
    return ($script:PswLangMap['EFI System Partition and Windows Boot Manager verified on disk {0}.'] -f $Matches[1])
  }
  if ($Text -match '^PS5 RTC driver active, UTC clock valid \((.+)\)\.$' -and $script:PswLangMap.ContainsKey('PS5 RTC driver active, UTC clock valid ({0}).')) {
    return ($script:PswLangMap['PS5 RTC driver active, UTC clock valid ({0}).'] -f $Matches[1])
  }
  if ($Text -match '^VBIOS, D3D11/D3D12/Vulkan UMDs, TDR \((\d+) s\) and Adrenalin (.+) verified\.$' -and $script:PswLangMap.ContainsKey('VBIOS, D3D11/D3D12/Vulkan UMDs, TDR ({0} s) and Adrenalin {1} verified.')) {
    return ($script:PswLangMap['VBIOS, D3D11/D3D12/Vulkan UMDs, TDR ({0} s) and Adrenalin {1} verified.'] -f $Matches[1], $Matches[2])
  }
  if ($Text -match '^Bluetooth service, DualSense controller daemon and pairing sync ready(.*)\.$' -and $script:PswLangMap.ContainsKey('Bluetooth service, DualSense controller daemon and pairing sync ready{0}.')) {
    return ($script:PswLangMap['Bluetooth service, DualSense controller daemon and pairing sync ready{0}.'] -f $Matches[1])
  }
  if ($Text -match '^(\d+) PSWloader task\(s\) need repair: (.+)\. Run Troubleshoot to restore\.$' -and $script:PswLangMap.ContainsKey('{0} PSWloader task(s) need repair: {1}. Run Troubleshoot to restore.')) {
    return ($script:PswLangMap['{0} PSWloader task(s) need repair: {1}. Run Troubleshoot to restore.'] -f $Matches[1], $Matches[2])
  }
  if ($Text -match '^All (\d+) PSWloader system tasks are registered and active\.$' -and $script:PswLangMap.ContainsKey('All {0} PSWloader system tasks are registered and active.')) {
    return ($script:PswLangMap['All {0} PSWloader system tasks are registered and active.'] -f $Matches[1])
  }
  if ($Text -match '^The task (.+) is missing - run Troubleshoot to restore it\.$' -and $script:PswLangMap.ContainsKey('The task {0} is missing - run Troubleshoot to restore it.')) {
    return ($script:PswLangMap['The task {0} is missing - run Troubleshoot to restore it.'] -f $Matches[1])
  }
  if ($Text -match '^Pagefile active \((.+) GB allocated\)\.$' -and $script:PswLangMap.ContainsKey('Pagefile active ({0} GB allocated).')) {
    return ($script:PswLangMap['Pagefile active ({0} GB allocated).'] -f $Matches[1])
  }
  if ($Text -match '^Pagefile is small \((.+) MB allocated\) - games using shared VRAM can run out of memory\. Run Troubleshoot to expand\.$' -and $script:PswLangMap.ContainsKey('Pagefile is small ({0} MB allocated) - games using shared VRAM can run out of memory. Run Troubleshoot to expand.')) {
    return ($script:PswLangMap['Pagefile is small ({0} MB allocated) - games using shared VRAM can run out of memory. Run Troubleshoot to expand.'] -f $Matches[1])
  }
  if ($Text -match '^All (\d+) PS5/platform drivers are validly signed \(CKS/WHQL\)\.$' -and $script:PswLangMap.ContainsKey('All {0} PS5/platform drivers are validly signed (CKS/WHQL).')) {
    return ($script:PswLangMap['All {0} PS5/platform drivers are validly signed (CKS/WHQL).'] -f $Matches[1])
  }
  if ($Text -match '^(.+) signed, authorized & enforced \((.+)\)\.$' -and $script:PswLangMap.ContainsKey('{0} signed, authorized & enforced ({1}).')) {
    return ($script:PswLangMap['{0} signed, authorized & enforced ({1}).'] -f $Matches[1], $Matches[2])
  }
  if ($Text -match '^(.+): write (.+) MB/s, read (.+) MB/s \(verified\)\.$' -and $script:PswLangMap.ContainsKey('{0}: write {1} MB/s, read {2} MB/s (verified).')) {
    return ($script:PswLangMap['{0}: write {1} MB/s, read {2} MB/s (verified).'] -f $Matches[1], $Matches[2], $Matches[3])
  }
  if ($Text -match '^EFI System Partition is exposed in Explorer as drive (.+) - run Troubleshoot to hide it safely\.$' -and $script:PswLangMap.ContainsKey('EFI System Partition is exposed in Explorer as drive {0} - run Troubleshoot to hide it safely.')) {
    return ($script:PswLangMap['EFI System Partition is exposed in Explorer as drive {0} - run Troubleshoot to hide it safely.'] -f $Matches[1])
  }
  if ($Text -match '^(.+)\. Run Troubleshoot to (?:fix|repair|restore)\.$') {
    $clauses = @($Matches[1] -split ';\s*')
    $trClauses = @($clauses | ForEach-Object { L $_ })
    $suffix = if ($script:PswLangMap.ContainsKey('Run Troubleshoot to repair.')) { $script:PswLangMap['Run Troubleshoot to repair.'] } else { 'Run Troubleshoot to repair.' }
    return (($trClauses -join '; ') + '. ' + $suffix)
  }
  return $Text
}

function LF([string]$Key, [object[]]$FmtArgs) {
  $tpl = L $Key
  if ($FmtArgs -and $FmtArgs.Count) { return ($tpl -f $FmtArgs) }
  return $tpl
}

function Get-PswLangOrig($Obj, [string]$Prop, [string]$CurVal, [bool]$LiveOnly) {
  if ($null -eq $Obj -or -not $script:PswLangOrig) { return $null }
  if ($Obj -is [psobject]) { $Obj = $Obj.BaseObject }
  if ($null -eq $Obj) { return $null }
  try {
    [hashtable]$ht = $null
    if ($LiveOnly) {
      if (-not $script:PswLangOrig.TryGetValue($Obj, [ref]$ht) -or $null -eq $ht) { return $null }
      if (-not $ht.ContainsKey($Prop)) { return $null }
      return [string]$ht[$Prop]
    }
    $ht = $script:PswLangOrig.GetOrCreateValue($Obj)
    if (-not $ht.ContainsKey($Prop)) { $ht[$Prop] = $CurVal }
    return [string]$ht[$Prop]
  } catch {
    return $null
  }
}

function Resolve-PswLangText([string]$Src) {
  if (-not $script:PswLangMap.Count) { return $Src }
  return (L $Src)
}

function Translate-PswTree($El, [switch]$Live) {
  if (-not $El) { return }
  $rawEl = if ($El -is [psobject]) { $El.BaseObject } else { $El }
  if ($null -eq $rawEl) { return }
  $liveOnly = [bool]$Live
  if ($rawEl -is [System.Windows.FrameworkElement] -and ($rawEl.ToolTip -is [string]) -and $rawEl.ToolTip) {
    $src = Get-PswLangOrig $rawEl 'ToolTip' ([string]$rawEl.ToolTip) $liveOnly
    if ($null -ne $src) {
      $nt = Resolve-PswLangText $src
      if ($nt -cne $rawEl.ToolTip) { $rawEl.ToolTip = $nt }
    }
  }
  if ($rawEl -is [System.Windows.Controls.TextBlock]) {
    if ($rawEl.Inlines.Count -gt 1) {
      foreach ($inl in @($rawEl.Inlines)) {
        $rawInl = if ($inl -is [psobject]) { $inl.BaseObject } else { $inl }
        if ($rawInl -is [System.Windows.Documents.Run] -and $rawInl.Text) {
          $src = Get-PswLangOrig $rawInl 'Text' ([string]$rawInl.Text) $liveOnly
          if ($null -ne $src) {
            $nt = Resolve-PswLangText $src
            if ($nt -cne $rawInl.Text) { $rawInl.Text = $nt }
          }
        }
      }
    } elseif ($rawEl.Text) {
      $src = Get-PswLangOrig $rawEl 'Text' ([string]$rawEl.Text) $liveOnly
      if ($null -ne $src) {
        $nt = Resolve-PswLangText $src
        if ($nt -cne $rawEl.Text) { $rawEl.Text = $nt }
      }
    }
  } elseif ($rawEl -is [System.Windows.Controls.ContentControl] -and ($rawEl.Content -is [string]) -and $rawEl.Content) {
    $src = Get-PswLangOrig $rawEl 'Content' ([string]$rawEl.Content) $liveOnly
    if ($null -ne $src) {
      $nt = Resolve-PswLangText $src
      if ($nt -cne $rawEl.Content) { $rawEl.Content = $nt }
    }
  }
  if ($rawEl -is [System.Windows.Controls.HeaderedContentControl] -and ($rawEl.Header -is [string]) -and $rawEl.Header) {
    $src = Get-PswLangOrig $rawEl 'Header' ([string]$rawEl.Header) $liveOnly
    if ($null -ne $src) {
      $nt = Resolve-PswLangText $src
      if ($nt -cne $rawEl.Header) { $rawEl.Header = $nt }
    }
  }
  if ($rawEl -is [System.Windows.Controls.ItemsControl] -and $rawEl.Items) {
    foreach ($it in @($rawEl.Items)) { Translate-PswTree $it -Live:$liveOnly }
  }
  if ($rawEl -is [System.Windows.DependencyObject]) {
    foreach ($ch in [System.Windows.LogicalTreeHelper]::GetChildren($rawEl)) { Translate-PswTree $ch -Live:$liveOnly }
  }
}

function New-PswFlagElement([string]$Code, [double]$Width = 28, [double]$Height = 18) {
  $bc = New-Object System.Windows.Media.BrushConverter
  $cv = New-Object System.Windows.Controls.Canvas
  $cv.Width = 60; $cv.Height = 40; $cv.ClipToBounds = $true
  $addRect = {
    param([double]$x, [double]$y, [double]$w, [double]$h, [string]$col)
    $rc = New-Object System.Windows.Shapes.Rectangle
    $rc.Width = $w; $rc.Height = $h; $rc.Fill = $bc.ConvertFromString($col)
    [System.Windows.Controls.Canvas]::SetLeft($rc, $x)
    [System.Windows.Controls.Canvas]::SetTop($rc, $y)
    [void]$cv.Children.Add($rc)
  }
  $addPath = {
    param([string]$data, [string]$fill, [string]$stroke = '', [double]$thick = 0)
    $pt = New-Object System.Windows.Shapes.Path
    $pt.Data = [System.Windows.Media.Geometry]::Parse($data)
    if ($fill) { $pt.Fill = $bc.ConvertFromString($fill) }
    if ($stroke) { $pt.Stroke = $bc.ConvertFromString($stroke); $pt.StrokeThickness = $thick }
    [void]$cv.Children.Add($pt)
  }
  switch ($Code) {
    'en' {
      # UK Union Jack (60x40): navy field, white saltire, red saltire, white cross, red cross
      & $addRect 0 0 60 40 '#012169'
      & $addPath 'M 0,0 L 60,40 M 60,0 L 0,40' '' '#FFFFFF' 7.2
      & $addPath 'M 0,0 L 60,40 M 60,0 L 0,40' '' '#C8102E' 3.2
      & $addRect 0 15 60 10 '#FFFFFF'
      & $addRect 25 0 10 40 '#FFFFFF'
      & $addRect 0 17 60 6 '#C8102E'
      & $addRect 27 0 6 40 '#C8102E'
    }
    'de' {
      & $addRect 0 0 60 13.4 '#111111'
      & $addRect 0 13.3 60 13.4 '#DD0000'
      & $addRect 0 26.6 60 13.4 '#FFCE00'
    }
    'es' {
      & $addRect 0 0 60 10 '#AA151B'
      & $addRect 0 10 60 20 '#F1BF00'
      & $addRect 0 30 60 10 '#AA151B'
      # Simplified heraldic emblem at hoist-left
      & $addRect 13 14.5 7 9 '#AA151B'
      & $addRect 14.2 15.8 4.6 6.4 '#F1BF00'
      & $addRect 15 17 3 4 '#AA151B'
      & $addRect 13.5 12.8 6 1.8 '#D4AF37'
    }
    'fr' {
      & $addRect 0 0 20.2 40 '#002654'
      & $addRect 20 0 20.2 40 '#FFFFFF'
      & $addRect 40 0 20 40 '#ED2939'
    }
    'pt' {
      & $addRect 0 0 24 40 '#006600'
      & $addRect 24 0 36 40 '#FF0000'
      # Simplified armillary sphere & shield centered on the hoist split (x=24, y=20)
      & $addPath 'M 24,11 A 9,9 0 1,1 23.99,11 Z' '#FFCC00' '#C99700' 0.8
      & $addPath 'M 24,12.2 A 7.8,7.8 0 1,1 23.99,12.2 Z' '' '#006600' 0.5
      & $addPath 'M 15.5,20 L 32.5,20 M 18,14.5 L 30,25.5 M 30,14.5 L 18,25.5' '' '#C99700' 0.9
      & $addRect 20.2 15.2 7.6 9.6 '#D80027'
      & $addRect 21.6 16.6 4.8 6.8 '#FFFFFF'
      & $addRect 23.3 17.6 1.4 1.4 '#003399'
      & $addRect 22.0 19.3 1.4 1.4 '#003399'
      & $addRect 24.6 19.3 1.4 1.4 '#003399'
      & $addRect 23.3 21.0 1.4 1.4 '#003399'
    }
    'zh-CN' {
      & $addRect 0 0 60 40 '#DE2910'
      # Large 5-pointed star + 4 small 5-pointed stars
      & $addPath 'M 11,5 L 12.6,9.8 L 17.6,9.8 L 13.6,12.8 L 15.1,17.6 L 11,14.6 L 6.9,17.6 L 8.4,12.8 L 4.4,9.8 L 9.4,9.8 Z' '#FFDE00'
      & $addPath 'M 21,4 L 21.6,5.8 L 23.4,5.8 L 22,6.9 L 22.5,8.6 L 21,7.6 L 19.5,8.6 L 20,6.9 L 18.6,5.8 L 20.4,5.8 Z' '#FFDE00'
      & $addPath 'M 25,8.5 L 25.6,10.3 L 27.4,10.3 L 26,11.4 L 26.5,13.1 L 25,12.1 L 23.5,13.1 L 24,11.4 L 22.6,10.3 L 24.4,10.3 Z' '#FFDE00'
      & $addPath 'M 25,15 L 25.6,16.8 L 27.4,16.8 L 26,17.9 L 26.5,19.6 L 25,18.6 L 23.5,19.6 L 24,17.9 L 22.6,16.8 L 24.4,16.8 Z' '#FFDE00'
      & $addPath 'M 21,19.5 L 21.6,21.3 L 23.4,21.3 L 22,22.4 L 22.5,24.1 L 21,23.1 L 19.5,24.1 L 20,22.4 L 18.6,21.3 L 20.4,21.3 Z' '#FFDE00'
    }
  }
  $vb = New-Object System.Windows.Controls.Viewbox
  $vb.Stretch = [System.Windows.Media.Stretch]::Fill
  $vb.Child = $cv
  $bor = New-Object System.Windows.Controls.Border
  $bor.Width = $Width; $bor.Height = $Height
  $bor.CornerRadius = '3'; $bor.ClipToBounds = $true
  $bor.BorderBrush = $bc.ConvertFromString('#3A3A3A')
  $bor.BorderThickness = '0.75'
  $bor.Child = $vb
  return $bor
}
