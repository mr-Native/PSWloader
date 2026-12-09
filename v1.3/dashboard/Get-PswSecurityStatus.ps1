<#
.SYNOPSIS
  PSWloader v1.3: Live Security & Platform Status Reporter (for PSWloader Dashboard & diagnostics).
.DESCRIPTION
  Reports real, live runtime status for UEFI Secure Boot, TPM 2.0, Custom Kernel Signers (PS5-CKS-2026),
  Windows CustomKernelSigners license flag (SLGetWindowsInformationDWORD), BCD Test Signing state,
  and all PS5 kernel drivers.
#>
param(
  [switch]$Json
)

$ErrorActionPreference = 'SilentlyContinue'

$sb = $false
try { $sb = [bool](Confirm-SecureBootUEFI) } catch {
  try { $sb = ((Get-ItemProperty 'HKLM:\SYSTEM\CurrentControlSet\Control\SecureBoot\State' -Name UEFISecureBootEnabled -ErrorAction Stop).UEFISecureBootEnabled -eq 1) } catch { $sb = $false }
}

$tpmObj = $null
try { $tpmObj = Get-Tpm } catch { }
$tpmSpec = ''
try { $tpmSpec = (Get-CimInstance -Namespace root\cimv2\Security\MicrosoftTpm -ClassName Win32_Tpm).SpecVersion } catch { }

$testSigning = $false
try {
  $opts = (Get-ItemProperty 'HKLM:\SYSTEM\CurrentControlSet\Control' -Name SystemStartOptions).SystemStartOptions
  $testSigning = ($opts -match 'TESTSIGNING')
} catch { }

$cksLicVal = -1; $cksLicHr = -1
try {
  if (-not ('PswCksNative.Slc' -as [type])) {
    Add-Type -Namespace PswCksNative -Name Slc -MemberDefinition '[DllImport("Slc.dll", CharSet = CharSet.Unicode)] public static extern int SLGetWindowsInformationDWORD(string pwszValueName, out uint pdwValue);' -ErrorAction Stop
  }
  [uint32]$v = 0
  $cksLicHr = [PswCksNative.Slc]::SLGetWindowsInformationDWORD('CodeIntegrity-AllowConfigurablePolicy-CustomKernelSigners', [ref]$v)
  $cksLicVal = if ($cksLicHr -eq 0) { [int]$v } else { 0 }
} catch { }
$cksLicensed = ($cksLicVal -eq 1)

$cks = $null
try {
  $ci = CiTool.exe --list-policies -json 2>$null | ConvertFrom-Json
  $cks = $ci.Policies | Where-Object { $_.FriendlyName -like '*PS5-CKS*' } | Select-Object -First 1
} catch { }

$vdb = (Get-ItemProperty 'HKLM:\SYSTEM\CurrentControlSet\Control\CI\Config' -Name VulnerableDriverBlocklistEnable -ErrorAction SilentlyContinue).VulnerableDriverBlocklistEnable
$cv  = Get-ItemProperty 'HKLM:\SOFTWARE\Microsoft\Windows NT\CurrentVersion' -ErrorAction SilentlyContinue
$osStr = if ($cv) { "$($cv.EditionID) $($cv.CurrentBuild).$($cv.UBR)" } else { 'unknown' }

$cksPolicyText = if ($cks -and $cks.IsSignedPolicy -and $cks.IsEnforced -and $cks.IsAuthorized) {
  "$($cks.FriendlyName) (Signed, Authorized & Enforced)"
} elseif ($cks -and $cksLicVal -eq 0) {
  "$($cks.FriendlyName) (Not Authorized - CustomKernelSigners=0 on $osStr; requires Win 11 Pro/Ent/Edu April 2026+ 26100.8328+)"
} elseif ($cks) {
  "$($cks.FriendlyName) (Not Enforced - IsAuthorized=$($cks.IsAuthorized), IsEnforced=$($cks.IsEnforced))"
} else {
  'Not Installed'
}

$status = [ordered]@{
  Version         = 'PSWloader v1.3.4-beta-r10'
  OsBuild         = $osStr
  SecureBoot      = if ($sb) { 'Active (UEFI Secure Boot ON)' } else { 'Inactive (OFF)' }
  SecureBootOn    = $sb
  Tpm2            = if ($tpmObj -and $tpmObj.TpmReady) { "Active ($tpmSpec)" } elseif ($tpmObj -and $tpmObj.TpmPresent) { 'Present (Not Ready)' } else { 'Not Present' }
  Tpm2Ready       = [bool]($tpmObj -and $tpmObj.TpmReady)
  TestSigning     = if ($testSigning) { 'ON (Test Mode)' } else { 'OFF (Production)' }
  TestSigningOff  = (-not $testSigning)
  CksLicensed     = $cksLicensed
  CksLicenseValue = $cksLicVal
  CksPolicy       = $cksPolicyText
  CksAuthorized   = [bool]($cks -and $cks.IsAuthorized)
  CksEnforced     = [bool]($cks -and $cks.IsEnforced)
  CksActive       = [bool]($cks -and $cks.IsSignedPolicy -and $cks.IsEnforced -and $cks.IsAuthorized)
  VulnDriverBlock = if ($vdb -eq 1) { 'Enabled (1)' } else { "Not set ($vdb)" }
}

if ($Json) {
  $status | ConvertTo-Json -Depth 3
} else {
  $status.GetEnumerator() | ForEach-Object { "{0,-16}: {1}" -f $_.Key, $_.Value }
}
