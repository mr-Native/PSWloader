# Test-PSWWatchM2Filter.ps1 - host test (pwsh, any OS): runs PSWWatch's M.2 filter functions against an in-memory registry
$ErrorActionPreference = 'Stop'
$ast = [Management.Automation.Language.Parser]::ParseFile((Join-Path $PSScriptRoot 'PSWWatch.ps1'), [ref]$null, [ref]$null)
foreach ($n in 'Get-M2Controllers', 'Get-M2FilterPlan', 'Update-M2Filter') {
  $f = $ast.Find({ param($a) $a -is [Management.Automation.Language.FunctionDefinitionAst] -and $a.Name -eq $n }, $true)
  if (-not $f) { throw "$n not found" }
  . ([scriptblock]::Create($f.Extent.Text))
}
$script:Reg = @{}; $script:LogLines = @(); $script:ReadOnly = ''
function W([string]$m) { $script:LogLines += $m }
function Get-ChildItem([string]$Path, $ErrorAction) {
  foreach ($k in @($script:Reg.Keys | Sort-Object)) {
    if ($k -like $Path -and $k.Split('\').Count -eq $Path.Split('\').Count) { [pscustomobject]@{ PSPath = $k; PSChildName = $k.Split('\')[-1] } } }
}
function Get-ItemProperty([Parameter(Position = 0)][string]$Path, $Name) { if ($script:Reg.ContainsKey($Path)) { [pscustomobject]$script:Reg[$Path] } }
function Set-ItemProperty([Parameter(Position = 0)][string]$Path, $Name, $Value, $Type) { if ($Path -ne $script:ReadOnly) { $script:Reg[$Path][$Name] = $Value } }
function Remove-ItemProperty([Parameter(Position = 0)][string]$Path, $Name) { if ($Path -ne $script:ReadOnly) { $script:Reg[$Path].Remove($Name) } }

$Class = 'R\Control\Class\{4d36e967-e325-11ce-bfc1-08002be10318}'
$Ctl = 'R\Enum\PCI\VEN_144D&DEV_A80C\4&1&0&0015'
$M2 = 'R\Enum\SCSI\Disk&Ven_NVMe&Prod_Samsung_SSD_990\5&2a&0&000000'
$Usb = 'R\Enum\SCSI\Disk&Ven_NVMe&Prod_Enclosure\6&7b&0&000000'
function New-Reg([bool]$Controller = $true, [bool]$Disk = $true, [bool]$Armed = $true) {
  $script:LogLines = @(); $script:ReadOnly = ''
  $script:Reg = @{ $Class = @{ UpperFilters = @('ps5m2flt', 'partmgr') }; $Usb = @{ HardwareID = @('SCSI\DiskNVMe____') }
    'R\Enum\PCI\VEN_1022&DEV_13DE\4&9' = @{ CompatibleIDs = @('PCI\CC_0C0330'); ParentIdPrefix = '6&7b&0' } }
  if ($Controller) { $script:Reg[$Ctl] = @{ CompatibleIDs = @('PCI\CC_010802'); ParentIdPrefix = '5&2a&0'; Service = 'stornvme' }
    if ($Armed) { $script:Reg[$Ctl].LowerFilters = @('ps5nvmsi') } }
  if ($Disk) { $script:Reg[$M2] = @{ HardwareID = @('SCSI\DiskNVMe____') } }
}
function ClassList { @($script:Reg[$Class].UpperFilters) -join ',' }
$script:Fail = 0; $script:Count = 0
function Check([string]$What, [bool]$Ok) { $script:Count++; if (-not $Ok) { $script:Fail++; Write-Host "FAIL $What`n     class=$(ClassList)`n     $($script:LogLines -join "`n     ")" } }
# No NVMe may start on the next boot without ps5m2flt in front of its disk
function Protected { if ((ClassList) -match 'ps5m2flt') { return $true }
  foreach ($c in @(Get-M2Controllers 'R' | Where-Object Armed)) { if (-not $c.Disks.Count -or @($c.Disks | Where-Object { -not $_.Filtered }).Count) { return $false } }; $true }

New-Reg; $m = Update-M2Filter 'R' 'USB' $false $true $true 't'
Check 'USB Windows, known M.2: class filter gone, M.2 filtered' ($m -eq 'remove' -and (ClassList) -eq 'partmgr' -and $script:Reg[$M2].UpperFilters -contains 'ps5m2flt' -and (Protected))
Check 'the USB disk itself is never filtered' (-not $script:Reg[$Usb].UpperFilters)
$n = $script:LogLines.Count; $m = Update-M2Filter 'R' 'USB' $false $true $true 't'
Check 'second run changes nothing' ($m -eq 'remove' -and $script:LogLines.Count -eq $n -and @($script:Reg[$M2].UpperFilters).Count -eq 1)

New-Reg -Disk $false; $m = Update-M2Filter 'R' 'USB' $false $true $true 't'
Check 'armed NVMe without a known disk: class filter stays' ($m -eq 'first' -and (ClassList) -eq 'ps5m2flt,partmgr')
$script:Reg[$Class].UpperFilters = @('partmgr'); $m = Update-M2Filter 'R' 'USB' $false $true $true 't'
Check 'armed NVMe without a known disk: class filter comes back' ((ClassList) -eq 'ps5m2flt,partmgr' -and (Protected))
New-Reg -Controller $false -Disk $false; $m = Update-M2Filter 'R' 'USB' $false $false $false 't'
Check 'M.2 slot empty, no ps5nvmsi.inf staged: class filter gone' ($m -eq 'remove' -and (ClassList) -eq 'partmgr')
New-Reg -Controller $false -Disk $false; $m = Update-M2Filter 'R' 'USB' $false $true $true 't'
Check 'M.2 slot empty, ps5nvmsi.inf + ps5m2flt.inf staged: class filter stays for a newly fitted M.2' ($m -eq 'first' -and (ClassList) -eq 'ps5m2flt,partmgr')
New-Reg -Controller $false -Disk $false; $m = Update-M2Filter 'R' 'USB' $false $true $false 't'
Check 'only ps5nvmsi.inf staged: class filter stays for a new M.2' ($m -eq 'first' -and (ClassList) -eq 'ps5m2flt,partmgr')
New-Reg -Controller $false -Disk $false; $m = Update-M2Filter 'R' 'USB' $true $true $true 't'
Check 'M.2 slot empty, refused: class filter removed so USB Windows boots' ($m -eq 'remove' -and (ClassList) -eq 'partmgr')

New-Reg; $m = Update-M2Filter 'R' 'USB' $true $true $true 't'
Check 'refused, known M.2: USB disk free, M.2 filtered' ((ClassList) -eq 'partmgr' -and (Protected))
New-Reg -Disk $false; $script:Reg[$Ctl].LowerFilters = @('ps5nvmsi', 'other'); $m = Update-M2Filter 'R' 'USB' $true $true $true 't'
Check 'refused, unknown M.2: USB disk free, NVMe disarmed' ((ClassList) -eq 'partmgr' -and (@($script:Reg[$Ctl].LowerFilters) -join ',') -eq 'other' -and (Protected))

foreach ($bus in 'NVMe', '') {
  New-Reg; $script:Reg[$Class].UpperFilters = @('partmgr'); $m = Update-M2Filter 'R' $bus $false $true $true 't'
  Check "system bus '$bus': class filter as before" ($m -eq 'first' -and (ClassList) -eq 'ps5m2flt,partmgr' -and -not $script:Reg[$M2].UpperFilters)
  New-Reg; $m = Update-M2Filter 'R' $bus $true $true $true 't'
  Check "system bus '$bus', refused: untouched as before" ($m -eq 'leave' -and (ClassList) -eq 'ps5m2flt,partmgr')
}
New-Reg; $script:ReadOnly = $M2; $m = Update-M2Filter 'R' 'USB' $false $true $true 't'
Check 'device filter not written: class filter stays' ($m -eq 'failed' -and (ClassList) -eq 'ps5m2flt,partmgr')
New-Reg -Disk $false; $script:ReadOnly = $Ctl; $m = Update-M2Filter 'R' 'USB' $true $true $true 't'
Check 'NVMe not disarmed: class filter stays' ($m -eq 'failed' -and (ClassList) -eq 'ps5m2flt,partmgr')

foreach ($bus in 'USB', 'NVMe', '') { foreach ($c in $true, $false) { foreach ($d in $true, $false) { foreach ($a in $true, $false) { foreach ($r in $true, $false) { foreach ($s in 0..3) {
  New-Reg $c $d $a; [void](Update-M2Filter 'R' $bus $r ([bool]($s -band 1)) ([bool]($s -band 2)) 't')
  Check "never unprotected: bus=$bus ctl=$c disk=$d armed=$a refused=$r inf=$s" (Protected)
  if ($bus -eq 'USB' -and $r) { Check "refused USB Windows still boots: ctl=$c disk=$d armed=$a inf=$s" ((ClassList) -eq 'partmgr') }
  if ($bus -eq 'USB' -and -not $r -and -not $c -and ($s -band 1)) { Check "empty slot + staged ps5nvmsi keeps class filter: inf=$s" ((ClassList) -eq 'ps5m2flt,partmgr') }
} } } } } }
Write-Host "Test-PSWWatchM2Filter: $($script:Count - $script:Fail)/$($script:Count) checks passed"
exit [int]($script:Fail -gt 0)
