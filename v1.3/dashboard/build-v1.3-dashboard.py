#!/usr/bin/env python3
"""
PSWloader v1.3: Generate an isolated v1.3 PSWDashboard.ps1 from v1.2's
installer/dashboard/PSWDashboard.ps1 (read-only) with:
  - Live Security status that works WITHOUT Administrator rights:
      * Secure Boot via HKLM:\SYSTEM\CurrentControlSet\Control\SecureBoot\State (UEFISecureBootEnabled)
      * TPM 2.0 via Win32_PnPEntity + Ps5TpmService (and Get-Tpm when elevated)
      * CKS 2026 via C:\ProgramData\PSWloader\security-status.json (written by SYSTEM postboot) + CiTool fallback
      * Test Signing via HKLM:\SYSTEM\CurrentControlSet\Control\SystemStartOptions
  - Removes redundant Memory row in Hardware Specs (Memory already has its live graph)
  - Shows live CPU clock (MHz) under the Processor graph
  - Shows Memory usage in MB (not GB) under the Memory graph
Does NOT modify installer/dashboard/PSWDashboard.ps1!
"""
import sys
from pathlib import Path

SRC = Path("$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)/installer/dashboard/PSWDashboard.ps1")
OUT = Path(sys.argv[1]) if len(sys.argv) > 1 else Path("/root/ps5-v1.3-out/PSWDashboard-v1.3.ps1")

t = SRC.read_text(encoding="utf-8")

# 1) Collect live Security info (non-admin friendly!) + CPU MaxClockSpeed in the background collector
info_anchor = "$i.Windows = ($os.Caption -replace 'Microsoft ', ''); $i.WinVer = \"$($cv.DisplayVersion)\"; $i.WinBuild = \"$($cv.CurrentBuild).$($cv.UBR)\""
info_add = info_anchor + """
# v1.3: live UEFI Secure Boot, TPM 2.0, CKS 2026 & Test Signing status (works without Administrator rights)
$sbOn = $false
try { $sbOn = ((Get-ItemProperty 'HKLM:\\SYSTEM\\CurrentControlSet\\Control\\SecureBoot\\State' -Name UEFISecureBootEnabled -ErrorAction Stop).UEFISecureBootEnabled -eq 1) } catch {
  try { $sbOn = [bool](Confirm-SecureBootUEFI) } catch { $sbOn = $false }
}
$secCache = $null
try {
  if (Test-Path 'C:\\ProgramData\\PSWloader\\security-status.json') {
    $secCache = Get-Content 'C:\\ProgramData\\PSWloader\\security-status.json' -Raw -Encoding UTF8 | ConvertFrom-Json
  }
} catch { }
$tpmObj = $null; try { $tpmObj = Get-Tpm -ErrorAction Stop } catch { }
$tpmSpec = ''; try { $tpmSpec = (Get-CimInstance -Namespace root\\cimv2\\Security\\MicrosoftTpm -ClassName Win32_Tpm -ErrorAction Stop).SpecVersion } catch { }
$tpmDev = $null; try { $tpmDev = Get-CimInstance Win32_PnPEntity -Filter "Name LIKE '%Trusted Platform Module%'" -ErrorAction SilentlyContinue | Select-Object -First 1 } catch { }
$tpmSvc = $null; try { $tpmSvc = Get-Service -Name 'Ps5TpmService' -ErrorAction SilentlyContinue } catch { }
$tsOn = $false; try { $tsOn = ((Get-ItemProperty 'HKLM:\\SYSTEM\\CurrentControlSet\\Control' -Name SystemStartOptions).SystemStartOptions -match 'TESTSIGNING') } catch { }
$cksLicVal = -1
try {
  if (-not ('PswCksNative.Slc' -as [type])) {
    Add-Type -Namespace PswCksNative -Name Slc -MemberDefinition '[DllImport("Slc.dll", CharSet = CharSet.Unicode)] public static extern int SLGetWindowsInformationDWORD(string pwszValueName, out uint pdwValue);' -ErrorAction Stop
  }
  [uint32]$v = 0
  $hr = [PswCksNative.Slc]::SLGetWindowsInformationDWORD('CodeIntegrity-AllowConfigurablePolicy-CustomKernelSigners', [ref]$v)
  $cksLicVal = if ($hr -eq 0) { [int]$v } else { 0 }
} catch { }
$cksLockVal = -1
try {
  $lv = (Get-ItemProperty 'HKLM:\\SYSTEM\\CurrentControlSet\\Control\\CI\\Protected' -Name CustomKernelSignerLockedEnabled -ErrorAction Stop).CustomKernelSignerLockedEnabled
  if ($null -ne $lv) { $cksLockVal = [int]$lv }
} catch { }
$cksOk = $false; $cksName = 'Not installed'; $cksDetail = 'CKS 2026 policy not installed or not enforced'; $epPol = $null
$ciChecked = $false
try {
  $ciRaw = CiTool.exe --list-policies -json 2>$null
  if ($ciRaw) {
    $ci = $ciRaw | ConvertFrom-Json
    $ciChecked = $true
    $cp = $ci.Policies | Where-Object { $_.FriendlyName -like '*PS5-CKS*' } | Select-Object -First 1
    $epPol = $ci.Policies | Where-Object { $_.PolicyID -eq '60fd87f8-4593-44a0-91b0-2e0da022f248' -and $_.IsEnforced } | Select-Object -First 1
    if ($cp) {
      $cksName = [string]$cp.FriendlyName
      $cksOk = [bool]($cp.IsSignedPolicy -and $cp.IsEnforced -and $cp.IsAuthorized -and ($cksLockVal -eq 1))
      if ($cksOk) { $cksDetail = "$cksName active (signed, authorized & enforced)" }
      elseif ($cksLicVal -eq 0) { $cksDetail = "$cksName not authorized (Windows CustomKernelSigners=0 - update Windows to April 2026+ / Pro+)" }
      elseif ($cksLockVal -ne 1 -and $tsOn) { $cksDetail = "Compatibility mode (Test Signing ON) - CustomKernelSignerLockedEnabled=$cksLockVal (PSWloader USB -> Tools -> Activate Secure Boot + CKS enables CKS without losing files)" }
      elseif ($cksLockVal -ne 1) { $cksDetail = "$cksName requires Setup/Reset lock (CustomKernelSignerLockedEnabled=$cksLockVal)" }
      elseif ($epPol -and -not $tsOn) { $cksDetail = "Blocked by enforced Microsoft Endpoint Security Policy ({60fd87f8}, ver $($epPol.VersionString)) - use Troubleshoot compat mode" }
      else { $cksDetail = "$cksName not enforced (IsAuthorized=$($cp.IsAuthorized), IsEnforced=$($cp.IsEnforced))" }
    } elseif ($epPol -and ($cksLockVal -eq 1) -and -not $tsOn) {
      $cksDetail = "Blocked by enforced Microsoft Endpoint Security Policy ({60fd87f8}, ver $($epPol.VersionString))"
    }
  }
} catch { }
if (-not $ciChecked -and $secCache) {
  $cksOk = [bool]$secCache.CksActive -and ($cksLockVal -eq 1)
  if ($secCache.CksName) { $cksName = [string]$secCache.CksName }
  if ($secCache.CksReason) { $cksDetail = [string]$secCache.CksReason }
  elseif ($cksOk) { $cksDetail = "$cksName active" }
}
if ($cksLicVal -eq 0) {
  $cksOk = $false
  if ($tsOn) { $cksDetail = "Compatibility mode (Test Signing ON) - Windows CustomKernelSigners=0 (needs April 2026+ update / Pro+)" }
  elseif ($cksDetail -notlike '*CustomKernelSigners*') { $cksDetail = "Not authorized (Windows CustomKernelSigners=0 - update Windows to April 2026+ / Pro+)" }
} elseif ($cksLicVal -eq 1 -and $cksLockVal -ne 1) {
  $cksOk = $false
  if ($tsOn) { $cksDetail = "Compatibility mode (Test Signing ON) - CustomKernelSignerLockedEnabled=$cksLockVal (PSWloader USB -> Tools -> Activate Secure Boot + CKS enables CKS without losing files)" }
}
$i.SecSb = $sbOn
$i.SecTpm = if ($tpmObj -and $tpmObj.TpmReady) { "TPM 2.0 active" }
            elseif ($tpmDev -and $tpmDev.ConfigManagerErrorCode -eq 0 -and $tpmSvc -and $tpmSvc.Status -eq 'Running') { "TPM 2.0 active" }
            elseif ($tpmDev -and $tpmDev.ConfigManagerErrorCode -eq 0) { "TPM 2.0 present" }
            elseif ($tpmObj -and $tpmObj.TpmPresent) { "TPM 2.0 present" }
            else { "TPM 2.0 off" }
$i.SecTpmDetail = if ($tpmObj -and $tpmObj.TpmReady) { "Active ($tpmSpec)" }
                  elseif ($tpmDev -and $tpmDev.ConfigManagerErrorCode -eq 0 -and $tpmSvc -and $tpmSvc.Status -eq 'Running') { "Active (PS5 fTPM 2.0)" }
                  elseif ($tpmDev -and $tpmDev.ConfigManagerErrorCode -eq 0) { "Present (PS5 fTPM 2.0)" }
                  elseif ($tpmObj -and $tpmObj.TpmPresent) { "Present (not ready)" }
                  else { "Not present" }
$i.SecCks = if ($cksOk) { "$cksName active" } elseif ($cksLicVal -eq 0 -and $tsOn) { "Compat mode (update Windows)" } elseif ($cksLicVal -eq 1 -and $cksLockVal -ne 1 -and $tsOn -and ($epPol -or ($secCache -and $secCache.EndpointSecurityEnforced))) { "Compat mode (Endpoint Policy)" } elseif ($cksLicVal -eq 1 -and $cksLockVal -ne 1 -and $tsOn) { "Compat mode (pre-CKS install)" } else { "$cksName (inactive)" }
$i.SecCksDetail = $cksDetail
$i.SecTestSign = if ($tsOn) { "Test Mode ON" } else { "Test Mode OFF" }
$i.CpuMaxMhz = 3500; try { $cm = [int]((Get-CimInstance Win32_Processor -ErrorAction SilentlyContinue | Select-Object -First 1).MaxClockSpeed); if ($cm -gt 0) { $i.CpuMaxMhz = $cm } } catch { }"""
assert t.count(info_anchor) == 1, "PSWDashboard.ps1 info anchor not found"
t = t.replace(info_anchor, info_add, 1)

# 2) Add CPU frequency performance counter in $CounterScript
ctr_anchor = "try { $c.mem = New-Object Diagnostics.PerformanceCounter('Memory', 'Available Bytes'); [void]$c.mem.NextValue() } catch { $c.mem = $null }"
ctr_add = ctr_anchor + "\n  try { $c.cpup = New-Object Diagnostics.PerformanceCounter('Processor Information', '% Processor Performance', '_Total'); [void]$c.cpup.NextValue() } catch { $c.cpup = $null }"
assert t.count(ctr_anchor) == 1, "PSWDashboard.ps1 counter anchor not found"
t = t.replace(ctr_anchor, ctr_add, 1)

# 2b) Fix accidental window close when dragging/releasing over top-right min/close buttons
bar_old = """      $b.Add_MouseLeave({ $this.Background = [System.Windows.Media.Brushes]::Transparent })
      $b.Add_MouseLeftButtonDown({ $_.Handled = $true })
      $b.Add_MouseLeftButtonUp({ $pw = [System.Windows.Window]::GetWindow($this); if ($this.Tag -eq 'min') { $pw.WindowState = 'Minimized' } else { $pw.Close() } })
      [void]$bar.Children.Add($b) }
    [void]$g.Children.Add($bar); $Window.Content = $g
    $Window.Add_MouseLeftButtonDown({ try { $script:PswMoving = $true; $this.DragMove() } catch { } finally { $script:PswMoving = $false } })   # v1.7.2: timers skip their drawing while the window is dragged"""
bar_new = """      $b.Add_MouseLeave({ $this.Background = [System.Windows.Media.Brushes]::Transparent; if ($script:PswBarDown -eq $this.Tag) { $script:PswBarDown = $null } })
      $b.Add_MouseLeftButtonDown({ $script:PswBarDown = $this.Tag; $_.Handled = $true })
      $b.Add_MouseLeftButtonUp({ if ($script:PswBarDown -eq $this.Tag) { $script:PswBarDown = $null; $pw = [System.Windows.Window]::GetWindow($this); if ($this.Tag -eq 'min') { $pw.WindowState = 'Minimized' } else { $pw.Close() } }; $_.Handled = $true })
      [void]$bar.Children.Add($b) }
    [void]$g.Children.Add($bar); $Window.Content = $g
    $Window.Add_MouseLeftButtonDown({ if ($_.ChangedButton -eq 'Left' -and $_.LeftButton -eq 'Pressed') { try { $script:PswMoving = $true; $this.DragMove() } catch { } finally { $script:PswMoving = $false } } })"""
assert t.count(bar_old) == 1, "PSWDashboard.ps1 titlebar DragMove anchor not found"
t = t.replace(bar_old, bar_new, 1)

# 3) Remove redundant Memory row in Hardware Specs + add compact single-line Security row with 3 colored status dots (no 5th Facts column, zero overflow!)
mem_spec_anchor = "  $script:MemSpec = Spec 'Memory' (L \"$(Size $i.RamTotal) usable by Windows\"); [void]$u.Specs.Children.Add($script:MemSpec)\n"
assert t.count(mem_spec_anchor) == 1, "PSWDashboard.ps1 MemSpec anchor not found"
t = t.replace(mem_spec_anchor, "  $script:MemSpec = $null\n", 1)

specs_anchor = "$script:NetSpec = Spec 'Network' $i.Net $true; [void]$u.Specs.Children.Add($script:NetSpec)"
specs_add = """$script:NetSpec = Spec 'Network' $i.Net; [void]$u.Specs.Children.Add($script:NetSpec)
  # v1.3: compact single-line Security row with 3 colored status dots (Secure Boot, TPM 2.0, CKS 2026)
  $secRow = New-Object System.Windows.Controls.Grid; $secRow.Margin = '0,6,0,6'
  $c0 = New-Object System.Windows.Controls.ColumnDefinition; $c0.Width = [System.Windows.GridLength]::new(108)
  $c1 = New-Object System.Windows.Controls.ColumnDefinition; $c1.Width = [System.Windows.GridLength]::new(1, [System.Windows.GridUnitType]::Star)
  [void]$secRow.ColumnDefinitions.Add($c0); [void]$secRow.ColumnDefinitions.Add($c1)
  $secLbl = T 'Security' 12.5 $(if ($script:ClassicDesign) { '#8A8A85' } else { '#858E9F' }); $secLbl.VerticalAlignment = 'Center'; $secLbl.Margin = '0,0,8,0'
  [void]$secRow.Children.Add($secLbl)
  $secDots = New-Object System.Windows.Controls.StackPanel; $secDots.Orientation = 'Horizontal'; $secDots.VerticalAlignment = 'Center'
  [System.Windows.Controls.Grid]::SetColumn($secDots, 1)
  $sbCol  = if ($i.SecSb) { '#4EC97A' } else { '#E05252' }
  $tpmCol = if ($i.SecTpm -like '*active*') { '#4EC97A' } elseif ($i.SecTpm -like '*present*') { '#E8A33D' } else { '#E05252' }
  $cksCol = if ($i.SecCks -like '*active*' -and $i.SecTestSign -eq 'Test Mode OFF') { '#4EC97A' } elseif ($i.SecCks -like '*active*' -or $i.SecCks -like 'Compat*') { '#E8A33D' } else { '#E05252' }
  $sbTip  = if ($i.SecSb) { L 'UEFI Secure Boot ON' } else { L 'UEFI Secure Boot OFF' }
  $tpmTip = if ($i.SecTpmDetail) { "TPM 2.0: $(L $i.SecTpmDetail)" } else { L $i.SecTpm }
  $cksTip = if ($i.SecCksDetail) { "CKS 2026: $($i.SecCksDetail)" } else { "CKS 2026: $($i.SecCks)" }
  $bc = New-Object System.Windows.Media.BrushConverter
  foreach ($item in @(@('Secure Boot', $sbCol, $sbTip), @('TPM 2.0', $tpmCol, $tpmTip), @('CKS 2026', $cksCol, $cksTip))) {
    $dot = New-Object System.Windows.Shapes.Ellipse; $dot.Width = 7; $dot.Height = 7
    $dot.Fill = $bc.ConvertFromString($item[1]); $dot.VerticalAlignment = 'Center'; $dot.Margin = '0,1,6,0'; $dot.ToolTip = $item[2]
    $txt = T $item[0] 12.5 '#E6E6E2'; $txt.VerticalAlignment = 'Center'; $txt.Margin = '0,0,16,0'; $txt.ToolTip = $item[2]
    [void]$secDots.Children.Add($dot); [void]$secDots.Children.Add($txt)
  }
  [void]$secRow.Children.Add($secDots)
  [void]$u.Specs.Children.Add($secRow)"""
assert t.count(specs_anchor) == 1, "PSWDashboard.ps1 Specs anchor not found"
t = t.replace(specs_anchor, specs_add, 1)

# 4) Show live CPU clock (MHz) under Processor graph & Memory in MB (not GB) under Memory graph
cpu_tile_anchor = """  $t.cpu.Tag.Value.Text = '{0:0} %' -f $cpuDispVal; $t.cpu.Tag.Sub.Text = "$(if ($script:Info.Cores) { "$($script:Info.Cores) $(L 'cores'), " })$($script:Info.Threads) $(L 'threads')"
  if ($Sample) { Draw-Spark $t.cpu $script:Hist.cpu 0 100 } else { Draw-Spark $t.cpu $script:Hist.cpu 0 100 '%' $prevCpu $nowSec }"""
cpu_tile_new = """  $cpuMhz = 0
  if (-not $Sample -and $script:Pc -and $script:Pc.cpup -and $script:Info.CpuMaxMhz) {
    $cpuRef = if ($script:Info.CpuMaxMhz -gt 0 -and $script:Info.CpuMaxMhz -le 2000) { $script:Info.CpuMaxMhz } else { 1596.3 }   # firmware publishes _PSS on the TSC scale; older firmware (P0 3200) -> TSC 1596.3
    try {
      $rawMhz = $cpuRef * ($script:Pc.cpup.NextValue() / 100.0)
      $smMhz = (Smooth-Metric 'cpuMhz' $rawMhz 0.18 0.45 400.0 80.0).Shown
      $cpuMhz = [int]([Math]::Round($smMhz / 50.0) * 50)
    } catch { $cpuMhz = 0 }   # % Processor Performance = APERF/MPERF; on the PS5 MPERF counts at the TSC rate 1596.3 MHz
  }
  if ($cpuMhz -le 0) { $cpuMhz = if ($Sample) { 1600 } elseif ($script:Info.CpuMaxMhz) { $script:Info.CpuMaxMhz } else { 3500 } }
  $t.cpu.Tag.Value.Text = '{0:0} %' -f $cpuDispVal
  $t.cpu.Tag.Sub.Text = "$cpuMhz MHz $([char]0xB7) $(if ($script:Info.Cores) { "$($script:Info.Cores) $(L 'cores'), " })$($script:Info.Threads) $(L 'threads')"
  if ($Sample) { Draw-Spark $t.cpu $script:Hist.cpu 0 100 } else { Draw-Spark $t.cpu $script:Hist.cpu 0 100 '%' $prevCpu $nowSec }"""
assert t.count(cpu_tile_anchor) == 1, "PSWDashboard.ps1 CPU tile anchor not found"
t = t.replace(cpu_tile_anchor, cpu_tile_new, 1)

ram_tile_anchor = """  $t.ram.Tag.Value.Text = '{0:0} %' -f $ramDispVal; $t.ram.Tag.Sub.Text = (L '{0} of {1} in use') -f (Size ($script:Info.RamTotal - $avail)), (Size $script:Info.RamTotal)
  if ($Sample) { Draw-Spark $t.ram $script:Hist.ram 0 100 } else { Draw-Spark $t.ram $script:Hist.ram 0 100 '%' $prevRam $nowSec }"""
ram_tile_new = """  $ramUsedRaw = ($script:Info.RamTotal - $avail) / 1MB
  $ramUsedMb = if ($Sample) { [int][Math]::Round($ramUsedRaw) } else { [int]([Math]::Round($ramUsedRaw / 10.0) * 10) }
  $ramTotMb  = [int][Math]::Round($script:Info.RamTotal / 1MB)
  $t.ram.Tag.Value.Text = '{0:0} %' -f $ramDispVal
  $t.ram.Tag.Sub.Text = (L '{0} MB / {1} MB in use') -f $ramUsedMb, $ramTotMb
  if ($Sample) { Draw-Spark $t.ram $script:Hist.ram 0 100 } else { Draw-Spark $t.ram $script:Hist.ram 0 100 '%' $prevRam $nowSec }"""
assert t.count(ram_tile_anchor) == 1, "PSWDashboard.ps1 RAM tile anchor not found"
t = t.replace(ram_tile_anchor, ram_tile_new, 1)

OUT.parent.mkdir(parents=True, exist_ok=True)
OUT.write_text(t, encoding="utf-8")
print(f"Generated {OUT} ({OUT.stat().st_size} bytes) OK")
