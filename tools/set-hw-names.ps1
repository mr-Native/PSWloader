# set-hw-names.ps1 v1.3
#   v1.3: Generic VESA E-EDID / CTA-861 monitor & TV naming for every connected display (fixes "Generic PnP Monitor" /
#         "GENERIC DISPLAY" in EnumDisplayDevicesW, 3DMark, Device Manager, and games when Windows binds generic
#         monitor.inf). Preserves custom vendor monitor INFs and saves originals under HKLM\SOFTWARE\PS5Names\OrigMonitors\*.
#   v1.1: Every PS5 GPU ID PSWSetup's Names check knows (Fat, Slim, Pro): "AMD Oberon (PS5 Custom GPU)" / "AMD Viola (PS5 Pro Custom GPU)".
# Display names for the INSTALLED GPU and Monitor instances without any PnP action (no pnputil, no device restart):
#   GPU:     Enum\<PCI\VEN_1002&DEV_13...>\DeviceDesc + FriendlyName, class key DriverDesc + HardwareInformation.AdapterString,
#            ProviderName = "AMD (PS5 port)".
#   Monitor: Enum\DISPLAY\<HWID>\<Inst>\DeviceDesc + FriendlyName, class key DriverDesc = real EDID monitor/TV name.
# Originals are saved once under HKLM\SOFTWARE\PS5Names\Orig* so -Mode revert restores them exactly.
# The CPU name comes from the firmware (r4-nvme-name, CPUID brand MSRs); this script does not touch it.
# Run as SYSTEM (Enum keys).
#   -Mode check | apply | revert       Log: C:\ps5-work\set-hw-names.txt
param([ValidateSet('check','apply','revert')][string]$Mode = 'check')
$ErrorActionPreference = 'Stop'
$Prov = 'AMD (PS5 port)'
$out = 'C:\ps5-work\set-hw-names.txt'; New-Item -ItemType Directory -Force C:\ps5-work | Out-Null
function W($m) { Add-Content -Path $out -Value $m; $m }
"=== set-hw-names v1.3 $Mode $(Get-Date -Format o)" | Set-Content $out

function Read-EdidDescriptorText([byte[]]$Buf, [int]$Off) {
  $chars = New-Object System.Collections.Generic.List[char]
  for ($i = $Off + 5; $i -lt ($Off + 18) -and $i -lt $Buf.Length; $i++) {
    $b = $Buf[$i]
    if ($b -eq 0x0A -or $b -eq 0x0D -or $b -eq 0x00) { break }
    if ($b -ge 0x20 -and $b -le 0x7E) { $chars.Add([char]$b) }
  }
  return ((-join $chars) -replace '\s+', ' ').Trim()
}

function Get-EdidMonitorName([byte[]]$Edid) {
  if ($null -eq $Edid -or $Edid.Length -lt 128) { return $null }
  if ($Edid[0] -ne 0x00 -or $Edid[1] -ne 0xFF -or $Edid[6] -ne 0xFF -or $Edid[7] -ne 0x00) { return $null }
  $offs = New-Object System.Collections.Generic.List[int]
  foreach ($o in 54, 72, 90, 108) { $offs.Add($o) }
  for ($blk = 128; ($blk + 128) -le $Edid.Length; $blk += 128) {
    if ($Edid[$blk] -eq 0x02) {
      $dtd = [int]$Edid[$blk + 2]
      if ($dtd -ge 4 -and $dtd -le 110) {
        for ($o = $blk + $dtd; ($o + 18) -le ($blk + 127); $o += 18) { $offs.Add($o) }
      }
    }
  }
  foreach ($o in $offs) {
    if ($Edid[$o] -eq 0 -and $Edid[$o + 1] -eq 0 -and $Edid[$o + 2] -eq 0 -and $Edid[$o + 3] -eq 0xFC) {
      $s = Read-EdidDescriptorText $Edid $o
      if ($s.Length -ge 2 -and $s -notmatch '^(?i)Generic\b') { return $s }
    }
  }
  foreach ($o in $offs) {
    if ($Edid[$o] -eq 0 -and $Edid[$o + 1] -eq 0 -and $Edid[$o + 2] -eq 0 -and $Edid[$o + 3] -eq 0xFE) {
      $s = Read-EdidDescriptorText $Edid $o
      if ($s.Length -ge 3 -and $s -match '[A-Za-z0-9]' -and $s -notmatch '^(?i)Generic\b') { return $s }
    }
  }
  $mfg = ([int]$Edid[8] -shl 8) -bor [int]$Edid[9]
  $c1 = (($mfg -shr 10) -band 0x1F) + 64
  $c2 = (($mfg -shr 5) -band 0x1F) + 64
  $c3 = ($mfg -band 0x1F) + 64
  if ($c1 -ge 65 -and $c1 -le 90 -and $c2 -ge 65 -and $c2 -le 90 -and $c3 -ge 65 -and $c3 -le 90) {
    $ven = -join @([char]$c1, [char]$c2, [char]$c3)
    $prod = ([int]$Edid[11] -shl 8) -bor [int]$Edid[10]
    return ('{0} {1:X4}' -f $ven, $prod)
  }
  return $null
}

function Get-MonitorTargets {
  $list = New-Object System.Collections.Generic.List[object]
  $dispRoot = 'HKLM:\SYSTEM\CurrentControlSet\Enum\DISPLAY'
  if (-not (Test-Path -LiteralPath $dispRoot)) { return $list }
  foreach ($hw in @(Get-ChildItem -LiteralPath $dispRoot -ErrorAction SilentlyContinue)) {
    foreach ($inst in @(Get-ChildItem -LiteralPath $hw.PSPath -ErrorAction SilentlyContinue)) {
      $dp = Join-Path $inst.PSPath 'Device Parameters'
      $edid = (Get-ItemProperty -LiteralPath $dp -Name EDID -ErrorAction SilentlyContinue).EDID
      if ($edid -isnot [byte[]] -or $edid.Length -lt 128) { continue }
      $monName = Get-EdidMonitorName $edid
      if ([string]::IsNullOrWhiteSpace($monName)) { continue }
      $mDrv = (Get-ItemProperty -LiteralPath $inst.PSPath -Name Driver -ErrorAction SilentlyContinue).Driver
      $mCls = if ($mDrv) { "HKLM:\SYSTEM\CurrentControlSet\Control\Class\$mDrv" } else { $null }
      $hasCls = [bool]($mCls -and (Test-Path -LiteralPath $mCls))
      $infPath = if ($hasCls) { [string](Get-ItemProperty -LiteralPath $mCls -Name InfPath -ErrorAction SilentlyContinue).InfPath } else { '' }
      $safeId = ($hw.PSChildName + '__' + $inst.PSChildName) -replace '[^A-Za-z0-9_-]', '_'
      $mOrig = "HKLM:\SOFTWARE\PS5Names\OrigMonitors\$safeId"
      if ($infPath -and $infPath -ine 'monitor.inf' -and -not (Test-Path -LiteralPath $mOrig)) {
        W "monitor DISPLAY\$($hw.PSChildName)\$($inst.PSChildName): keeping custom vendor INF '$infPath'" | Out-Null
        continue
      }
      $t = @(
        @{ Key = $inst.PSPath; Name = 'DeviceDesc';   Save = 'Enum_DeviceDesc' },
        @{ Key = $inst.PSPath; Name = 'FriendlyName'; Save = 'Enum_FriendlyName' }
      )
      if ($hasCls) {
        $t += @{ Key = $mCls; Name = 'DriverDesc'; Save = 'Class_DriverDesc' }
      }
      $list.Add([pscustomobject]@{
        Id       = "DISPLAY\$($hw.PSChildName)\$($inst.PSChildName)"
        Class    = $mDrv
        ClassKey = $(if ($hasCls) { $mCls } else { '' })
        EnumKey  = $inst.PSPath
        OrigKey  = $mOrig
        Name     = $monName
        Targets  = $t
      })
    }
  }
  return $list
}

$dev = @(Get-PnpDevice -PresentOnly | Where-Object { $_.InstanceId -match '^PCI\\VEN_1002&DEV_13(FC|FE|DB|DC|DA|F9|FA|FB)' })
if ($dev.Count -ne 1) { W "ABORT: expected one present PS5 GPU (1002:13FC/13FE/13DB/13DC/13DA/13F9/13FA/13FB), found $($dev.Count)"; exit 2 }
$id = $dev[0].InstanceId
$Gpu = if ($id -match 'DEV_13(DA|DC)') { 'AMD Viola (PS5 Pro Custom GPU)' } else { 'AMD Oberon (PS5 Custom GPU)' }
$enum = "HKLM:\SYSTEM\CurrentControlSet\Enum\$id"
$drv = (Get-ItemProperty $enum -Name Driver).Driver
$cls = "HKLM:\SYSTEM\CurrentControlSet\Control\Class\$drv"
$orig = 'HKLM:\SOFTWARE\PS5Names\Orig'
$origMonRoot = 'HKLM:\SOFTWARE\PS5Names\OrigMonitors'
$targets = @(
  @{Key=$enum; Name='DeviceDesc'; Kind='String'},
  @{Key=$enum; Name='FriendlyName'; Kind='String'},
  @{Key=$cls;  Name='DriverDesc'; Kind='String'},
  @{Key=$cls;  Name='ProviderName'; Kind='String'},
  @{Key=$cls;  Name='HardwareInformation.AdapterString'; Kind='Binary'})
$monitors = @(Get-MonitorTargets)

function Show {
  foreach ($t in $targets) {
    $v = (Get-ItemProperty $t.Key -Name $t.Name -ErrorAction SilentlyContinue).($t.Name)
    if ($v -is [byte[]]) { $v = [Text.Encoding]::Unicode.GetString($v).TrimEnd([char]0) }
    W ("  {0} = {1}" -f $t.Name, $(if ($null -eq $v) { '(absent)' } else { $v })) | Out-Null
  }
  foreach ($m in $monitors) {
    W "monitor $($m.Id)  class $($m.Class)  edid='$($m.Name)'" | Out-Null
    foreach ($mt in $m.Targets) {
      $mv = (Get-ItemProperty -LiteralPath $mt.Key -Name $mt.Name -ErrorAction SilentlyContinue).($mt.Name)
      W ("  {0} = {1}" -f $mt.Save, $(if ($null -eq $mv) { '(absent)' } else { $mv })) | Out-Null
    }
  }
}

W "device $id  class $drv"; Show
if ($Mode -eq 'check') { exit 0 }
if ($Mode -eq 'apply') {
  if (-not (Test-Path $orig)) {                                   # save GPU originals exactly once
    New-Item $orig -Force | Out-Null
    foreach ($t in $targets) { $p = Get-ItemProperty $t.Key -Name $t.Name -ErrorAction SilentlyContinue
      $n = ($t.Name -replace '[\\.]','_')
      if ($null -eq $p) { New-ItemProperty $orig -Name "$n.absent" -PropertyType DWord -Value 1 -Force | Out-Null }
      else { $v = $p.($t.Name); New-ItemProperty $orig -Name $n -PropertyType $(if ($v -is [byte[]]) {'Binary'} else {'String'}) -Value $v -Force | Out-Null } }
  }
  foreach ($t in $targets) {
    $val = if ($t.Name -eq 'ProviderName') { $Prov } else { $Gpu }
    if ($t.Kind -eq 'Binary') { New-ItemProperty $t.Key -Name $t.Name -PropertyType Binary -Value ([Text.Encoding]::Unicode.GetBytes($val + [char]0)) -Force | Out-Null }
    else { New-ItemProperty $t.Key -Name $t.Name -PropertyType String -Value $val -Force | Out-Null }
  }
  foreach ($m in $monitors) {
    if (-not (Test-Path -LiteralPath $m.OrigKey)) {               # save Monitor originals once per instance
      New-Item -Path $m.OrigKey -Force | Out-Null
      New-ItemProperty -LiteralPath $m.OrigKey -Name 'EnumKey' -PropertyType String -Value $m.EnumKey -Force | Out-Null
      if ($m.ClassKey) { New-ItemProperty -LiteralPath $m.OrigKey -Name 'ClassKey' -PropertyType String -Value $m.ClassKey -Force | Out-Null }
      foreach ($mt in $m.Targets) {
        $mp = Get-ItemProperty -LiteralPath $mt.Key -Name $mt.Name -ErrorAction SilentlyContinue
        if ($null -eq $mp) { New-ItemProperty -LiteralPath $m.OrigKey -Name "$($mt.Save).absent" -PropertyType DWord -Value 1 -Force | Out-Null }
        else { New-ItemProperty -LiteralPath $m.OrigKey -Name $mt.Save -PropertyType String -Value ([string]$mp.($mt.Name)) -Force | Out-Null }
      }
    }
    foreach ($mt in $m.Targets) {
      New-ItemProperty -LiteralPath $mt.Key -Name $mt.Name -PropertyType String -Value $m.Name -Force | Out-Null
    }
  }
  W 'applied (readback):'; Show; exit 0
}

if (-not (Test-Path $orig) -and -not (Test-Path $origMonRoot)) { W 'ABORT: no saved originals'; exit 3 }
if (Test-Path $orig) {
  $o = Get-ItemProperty $orig
  foreach ($t in $targets) { $n = ($t.Name -replace '[\\.]','_')
    if ($o."$n.absent") { Remove-ItemProperty $t.Key -Name $t.Name -ErrorAction SilentlyContinue }
    else { $v = $o.$n; New-ItemProperty $t.Key -Name $t.Name -PropertyType $(if ($v -is [byte[]]) {'Binary'} else {'String'}) -Value $v -Force | Out-Null } }
  Remove-Item $orig -Recurse -Force
}
if (Test-Path $origMonRoot) {
  foreach ($mk in @(Get-ChildItem -LiteralPath $origMonRoot -ErrorAction SilentlyContinue)) {
    $mo = Get-ItemProperty -LiteralPath $mk.PSPath -ErrorAction SilentlyContinue
    if (-not $mo) { continue }
    $ek = [string]$mo.EnumKey
    $ck = [string]$mo.ClassKey
    if ($ek -and (Test-Path -LiteralPath $ek)) {
      foreach ($pair in @(@('DeviceDesc','Enum_DeviceDesc'), @('FriendlyName','Enum_FriendlyName'))) {
        if ($mo."$($pair[1]).absent") { Remove-ItemProperty -LiteralPath $ek -Name $pair[0] -ErrorAction SilentlyContinue }
        elseif ($null -ne $mo.($pair[1])) { New-ItemProperty -LiteralPath $ek -Name $pair[0] -PropertyType String -Value ([string]$mo.($pair[1])) -Force | Out-Null }
      }
    }
    if ($ck -and (Test-Path -LiteralPath $ck)) {
      if ($mo.'Class_DriverDesc.absent') { Remove-ItemProperty -LiteralPath $ck -Name 'DriverDesc' -ErrorAction SilentlyContinue }
      elseif ($null -ne $mo.Class_DriverDesc) { New-ItemProperty -LiteralPath $ck -Name 'DriverDesc' -PropertyType String -Value ([string]$mo.Class_DriverDesc) -Force | Out-Null }
    }
  }
  Remove-Item -LiteralPath $origMonRoot -Recurse -Force
}
W 'reverted (readback):'; Show; exit 0
