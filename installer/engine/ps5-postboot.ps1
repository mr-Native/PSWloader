# ps5-postboot.ps1 v1.0.4 (v1.0.4: the hotplug settings are written only when missing - a value a user set stays; v1.0.3: USB hubs and input devices are never switched off to save power; v1.0.2: the hotplug settings of GPU driver 1228+ once the state exists; v1.0.1: every PS5 GPU id, not only 13FC/13FE) - installed by PS5 Windows Setup as task "PS5-BootConfirm" (SYSTEM,
# at logon +90 s and at startup +4 min). Replaces the two old tasks PS5ConfirmStart (T1) and PS5NagiStartConfirm (T2).
#  1. Boot-loop guard of bc250kmd: UnconfirmedStarts=0 in the active StateV2 generation, once the desktop runs
#     (explorer present) or the GPU reports Status OK. At >= 2 unconfirmed starts the KMD refuses to start (Code 43).
#  2. A1 once per generation (only with exactly one generation): EnableGpuPresentBlit=1, EnableCddDwmInterop=1
#     in the active generation's Data, only when exactly one generation exists. Takes effect with the next driver start.
#  3. EnableDisplayModes=0 in the active generation's Data (the release KMD runs with mode 0).
#  4. v1.0.2: Parameters\EnableHotplugModeSet=7 and Ps5EdidDescriptor=1 (monitor change, real resolutions) - only once StateV2
#     exists: the KMD creates its state only while Parameters holds nothing but DefaultsV2 (fresh installs failed with
#     0xC0000182), so the INF no longer writes them. Takes effect with the next driver start.
#  5. v1.0.3 (the USB hub dropped out completely or partly, sporadically; input devices came back, a keyboard's lighting
#     only after replugging): Windows put the front hub and the HID devices to sleep
#     (DeviceSelectiveSuspended 1 although selective suspend is off in the power plan - that setting does not cover the
#     "allow the computer to turn off this device" switch of hubs and HID devices). After waking, the keyboard lost its
#     lighting or failed enumeration (port status FailedEnumeration, a port cycle did not help, only power). Every boot:
#     Services\USB\DisableSelectiveSuspend = 1 and, for every present USB hub / composite / HID device, the power-management
#     switch off (MSPower_DeviceEnable) and EnhancedPowerManagementEnabled/AllowIdleIrpInD3 = 0. Runs before the GPU part.
# Log: C:\ps5-work\ps5-postboot.log
$ErrorActionPreference = 'Stop'
$log = 'C:\ps5-work\ps5-postboot.log'; New-Item -ItemType Directory -Force C:\ps5-work | Out-Null
function L($m) { Add-Content $log ('{0:o} {1}' -f (Get-Date), $m) }
# v1.4.21 (GitHub #155): PS5 Slim VERDE display-mode confirm-or-fallback watchdog — MUST run FIRST before any slow ESP/USB/GPU checks!
try {
  $vdKey = 'HKLM:\SOFTWARE\PSWloader\Display'
  $pwrVdKey = 'HKLM:\SYSTEM\CurrentControlSet\Services\ps5pwr\Parameters'
  $vdP = Get-ItemProperty -LiteralPath $vdKey -ErrorAction SilentlyContinue
  $pwrVdP = Get-ItemProperty -LiteralPath $pwrVdKey -ErrorAction SilentlyContinue
  $kernRev = ($pwrVdP -and [int]$pwrVdP.VerdeAutoReverted -eq 1)
  $vdPending = ($vdP -and [int]$vdP.VerdeConfirmPending -eq 1) -or ($pwrVdP -and [int]$pwrVdP.VerdeConfirmPending -eq 1)
  $dispTool = @("$env:ProgramFiles\PSWloader\PSWDisplay.ps1", 'C:\PSWloader\dashboard\PSWDisplay.ps1') | Where-Object { Test-Path -LiteralPath $_ } | Select-Object -First 1
  if ($kernRev -and $dispTool) {
    L 'verde-confirm: ps5pwr kernel watchdog already auto-reverted unconfirmed test boot -> finalizing normal display mode and restarting'
    & powershell.exe -NoProfile -NonInteractive -ExecutionPolicy Bypass -File $dispTool -Mode Revert -By 'postboot-kernel-revert' 2>&1 | Out-Null
    exit 0
  } elseif ($vdPending -and $dispTool) {
    # v1.4.3 (#155): ps5pwr.sys owns the kernel boot counter (ps5pwr\Parameters\VerdeConfirmBoots).
    # Track ONLY the user-mode counter under SOFTWARE\PSWloader\Display so Boot 1 never double-increments 0 -> 1 -> 2 and auto-reverts prematurely.
    $vwPath = 'SOFTWARE\PSWloader\VolatileVerdeWatchdog'
    $vwExists = $false
    try { $rkVw = [Microsoft.Win32.Registry]::LocalMachine.OpenSubKey($vwPath); if ($rkVw) { $vwExists = $true; $rkVw.Close() } } catch { }
    if (-not $vwExists) {
      try {
        $bkVw = [Microsoft.Win32.Registry]::LocalMachine.CreateSubKey('SOFTWARE\PSWloader')
        if ($bkVw) { $vkVw = $bkVw.CreateSubKey('VolatileVerdeWatchdog', $true, [Microsoft.Win32.RegistryOptions]::Volatile); if ($vkVw) { $vkVw.Close() }; $bkVw.Close() }
      } catch { }
      $umBoots = if ($vdP -and $null -ne $vdP.VerdeConfirmBoots) { [int]$vdP.VerdeConfirmBoots } else { 0 }
      $umBoots = $umBoots + 1
      if (-not (Test-Path -LiteralPath $vdKey)) { New-Item -Path $vdKey -Force | Out-Null }
      Set-ItemProperty -LiteralPath $vdKey -Name 'VerdeConfirmBoots' -Value $umBoots -Type DWord -Force -ErrorAction SilentlyContinue
      if ($umBoots -ge 2) {
        L "verde-confirm: previous test boot ($umBoots) ended without confirmation -> auto-reverting to safe display mode"
        & powershell.exe -NoProfile -NonInteractive -ExecutionPolicy Bypass -File $dispTool -Mode Revert -By 'postboot-unconfirmed-boot' 2>&1 | Out-Null
        exit 0
      } else {
        $wdCmd = "Start-Sleep -Seconds 60; `$p = (Get-ItemProperty -LiteralPath '$vdKey' -Name VerdeConfirmPending -ErrorAction SilentlyContinue).VerdeConfirmPending; if ([int]`$p -eq 1) { & powershell.exe -NoProfile -NonInteractive -ExecutionPolicy Bypass -File '$dispTool' -Mode Revert -By 'postboot-timeout' }"
        Start-Process -FilePath "$env:SystemRoot\System32\WindowsPowerShell\v1.0\powershell.exe" -ArgumentList @('-NoProfile', '-NonInteractive', '-ExecutionPolicy', 'Bypass', '-WindowStyle', 'Hidden', '-Command', $wdCmd) -WindowStyle Hidden | Out-Null
        L 'verde-confirm: armed 60 s safety-net auto-fallback watchdog (boot 1)'
      }
    }
  }
} catch { L "verde-confirm: $($_.Exception.Message)" }
# v1.4-PRE1.4 (#140): clear stale Stage-2 flags on ESP immediately on normal desktop boot BEFORE any slow PnP/CIM work
# (so a stale installing.flag from WinPE can never survive a 1-CPU boot timeout).
try {
  $stp = Get-ItemProperty 'HKLM:\SYSTEM\Setup' -ErrorAction SilentlyContinue
  if ($stp -and [int]$stp.SystemSetupInProgress -eq 0 -and [int]$stp.OOBEInProgress -eq 0) {
    $sysDisk = try { (Get-Partition -DriveLetter $env:SystemDrive[0] -ErrorAction Stop).DiskNumber } catch { -1 }
    $esps = @(Get-Partition -ErrorAction SilentlyContinue | Where-Object { [string]$_.GptType -eq '{c12a7328-f81f-11d2-ba4b-00a0c93ec93b}' -or $_.IsSystem })
    $mounted = @()
    try {
      foreach ($p in $esps) {
        $root = $null; $temp = $false
        $volGuid = ($p.AccessPaths | Where-Object { $_ -like '\\?\Volume{*' } | Select-Object -First 1)
        if ($volGuid) {
          $vgRoot = $volGuid.TrimEnd('\')
          if (Test-Path -LiteralPath "$vgRoot\") { $root = $vgRoot }
        }
        if (-not $root -and $p.DriveLetter -and $p.DriveLetter -ne [char]0 -and (Test-Path -LiteralPath "$($p.DriveLetter):\")) { $root = "$($p.DriveLetter):" }
        if (-not $root) {
          foreach ($c in [char[]]'SRQPONMLKJIHGT') {
            if (Test-Path -LiteralPath "${c}:\") { continue }
            try { Add-PartitionAccessPath -DiskNumber $p.DiskNumber -PartitionNumber $p.PartitionNumber -AccessPath "${c}:\" -ErrorAction Stop; Start-Sleep -Milliseconds 150 } catch { break }
            if (Test-Path -LiteralPath "${c}:\") { $root = "${c}:"; $temp = $true }
            break
          }
        }
        if (-not $root) { continue }
        if ($temp) { $mounted += @{ Disk = $p.DiskNumber; Part = $p.PartitionNumber; Root = $root } }
        $mine = (Test-Path -LiteralPath "$root\PS5UEFI.CFG") -or (Test-Path -LiteralPath "$root\PSWloader") -or
                (($p.DiskNumber -eq $sysDisk) -and (Test-Path -LiteralPath "$root\EFI\Microsoft\Boot\bootmgfw.efi"))
        if (-not $mine) { continue }
        foreach ($sf in @('installing.flag', 'stage2-done.flag', 'stage2-cks-try.flag', 'stage2-1cpu-tries.txt')) {
          $sfp = "$root\PSWloader\$sf"
          if (Test-Path -LiteralPath $sfp) {
            Remove-Item -LiteralPath $sfp -Force -ErrorAction SilentlyContinue
            L "stage2-cleanup: removed stale \PSWloader\$sf on disk $($p.DiskNumber) part $($p.PartitionNumber)"
          }
        }
      }
      if (-not $esps.Count) {
        $mvChar = $null
        foreach ($c in [char[]]'SRQPO') {
          if (-not (Test-Path -LiteralPath "${c}:\")) {
            & mountvol.exe "${c}:" /S 2>&1 | Out-Null
            if (Test-Path -LiteralPath "${c}:\") { $mvChar = "${c}:"; break }
          }
        }
        if ($mvChar) {
          foreach ($sf in @('installing.flag', 'stage2-done.flag', 'stage2-cks-try.flag', 'stage2-1cpu-tries.txt')) {
            $sfp = "$mvChar\PSWloader\$sf"
            if (Test-Path -LiteralPath $sfp) {
              Remove-Item -LiteralPath $sfp -Force -ErrorAction SilentlyContinue
              L "stage2-cleanup: removed stale \PSWloader\$sf via mountvol $mvChar"
            }
          }
          & mountvol.exe $mvChar /D 2>&1 | Out-Null
        }
      }
    } finally {
      foreach ($m in $mounted) {
        try { Remove-PartitionAccessPath -DiskNumber $m.Disk -PartitionNumber $m.Part -AccessPath "$($m.Root)\" -ErrorAction SilentlyContinue } catch { }
      }
    }
  }
} catch { L "stage2-cleanup: $($_.Exception.Message)" }
try {   # 5. v1.0.3: USB hubs and input devices stay powered
  $uk = 'HKLM:\SYSTEM\CurrentControlSet\Services\USB'
  if (-not (Test-Path $uk)) { New-Item $uk -Force | Out-Null }
  if ((Get-ItemProperty $uk -Name DisableSelectiveSuspend -ErrorAction SilentlyContinue).DisableSelectiveSuspend -ne 1) {
    New-ItemProperty $uk -Name DisableSelectiveSuspend -PropertyType DWord -Value 1 -Force | Out-Null; L 'usb: DisableSelectiveSuspend=1' }
  $usbDev = @(Get-PnpDevice -PresentOnly -ErrorAction SilentlyContinue | Where-Object { $_.InstanceId -match '^USB\\' -and
             ($_.Service -in 'USBHUB3', 'usbhub', 'usbccgp', 'HidUsb' -or $_.Class -in 'USB', 'HIDClass') })
  $mspower = @(Get-CimInstance -Namespace root\wmi -ClassName MSPower_DeviceEnable -ErrorAction SilentlyContinue)
  $nOff = 0
  foreach ($dv in $usbDev) {
    $dp = "HKLM:\SYSTEM\CurrentControlSet\Enum\$($dv.InstanceId)\Device Parameters"
    if (Test-Path $dp) { foreach ($v in 'EnhancedPowerManagementEnabled', 'AllowIdleIrpInD3') {
      if ((Get-ItemProperty $dp -Name $v -ErrorAction SilentlyContinue).$v -ne 0) { New-ItemProperty $dp -Name $v -PropertyType DWord -Value 0 -Force | Out-Null } } }
    foreach ($x in @($mspower | Where-Object { $_.InstanceName -like "$($dv.InstanceId)*" -and $_.Enable })) {
      $x.Enable = $false; Set-CimInstance -InputObject $x -ErrorAction SilentlyContinue; $nOff++ }
  }
  if ($nOff) { L "usb: power-management switch off for $nOff device(s) of $($usbDev.Count)" }
} catch { L "usb: ERROR $($_.Exception.Message)" }
# v1.4.11: sync Khronos Vulkan ICD (x64 + WoW64) and COM/MediaFoundation H.264 MFT post-reboot when PendingGpuRuntimeSync=1 or active ps5gpu.inf changed
try {
  $pswVkKey = 'HKLM:\SOFTWARE\PSWloader'
  $pendingVkSync = ((Get-ItemProperty -LiteralPath $pswVkKey -Name 'PendingGpuRuntimeSync' -ErrorAction SilentlyContinue).PendingGpuRuntimeSync -eq 1)
  $gpuClsBase = 'HKLM:\SYSTEM\CurrentControlSet\Control\Class\{4d36e968-e325-11ce-bfc1-08002be10318}'
  $gProps = @(Get-ChildItem $gpuClsBase -ErrorAction SilentlyContinue | Where-Object { $_.PSChildName -match '^\d{4}$' } |
    ForEach-Object { Get-ItemProperty $_.PSPath -ErrorAction SilentlyContinue } |
    Where-Object { $_.VulkanDriverName -and (@($_.VulkanDriverName)[0] -match '(?i)(ps5gpu|bc250kmd)\.inf') }) | Select-Object -First 1
  if (-not $gProps) { $gProps = Get-ItemProperty "$gpuClsBase\0000" -ErrorAction SilentlyContinue }
  $vk64 = if ($gProps -and $gProps.VulkanDriverName) { @($gProps.VulkanDriverName)[0] } else { '' }
  $vk32 = if ($gProps -and $gProps.VulkanDriverNameWow) { @($gProps.VulkanDriverNameWow)[0] } else { '' }
  $k64 = 'HKLM:\SOFTWARE\Khronos\Vulkan\Drivers'
  $k32 = 'HKLM:\SOFTWARE\WOW6432Node\Khronos\Vulkan\Drivers'
  $vk64Missing = ($vk64 -and (Test-Path -LiteralPath $vk64) -and ($null -eq (Get-ItemProperty -LiteralPath $k64 -Name $vk64 -ErrorAction SilentlyContinue).$vk64))
  $vk32Missing = ($vk32 -and (Test-Path -LiteralPath $vk32) -and ($null -eq (Get-ItemProperty -LiteralPath $k32 -Name $vk32 -ErrorAction SilentlyContinue).$vk32))
  if ($pendingVkSync -or $vk64Missing -or $vk32Missing) {
    $mft64 = ''
    if ($vk64 -and (Test-Path -LiteralPath $vk64)) {
      if (-not (Test-Path -LiteralPath $k64)) { New-Item -Path $k64 -Force | Out-Null }
      (Get-Item -LiteralPath $k64).Property | Where-Object { $_ -match '(?i)(ps5gpu|bc250kmd)\.inf' -and $_ -ne $vk64 } | ForEach-Object { Remove-ItemProperty -Path $k64 -Name $_ -Force -ErrorAction SilentlyContinue }
      New-ItemProperty -Path $k64 -Name $vk64 -Value 0 -PropertyType DWord -Force | Out-Null
      L "vulkan-sync: registered Vulkan ICD x64: $vk64"
      $dsRootAdl = Split-Path (Split-Path $vk64 -Parent) -Parent
      foreach ($pair in @(
        @{ DstDir = "$env:SystemRoot\System32"; AdlSrc = (Join-Path $dsRootAdl 'adl\atiadlxx.dll'); AdlName = 'atiadlxx.dll'; DxxName = 'atidxx64.dll' },
        @{ DstDir = "$env:SystemRoot\SysWOW64"; AdlSrc = (Join-Path $dsRootAdl 'wow64\adl\atiadlxy.dll'); AdlName = 'atiadlxy.dll'; DxxName = 'atidxx32.dll' }
      )) {
        $adlDst = Join-Path $pair.DstDir $pair.AdlName
        $dxxDst = Join-Path $pair.DstDir $pair.DxxName
        $dxxSrc = Join-Path $env:ProgramData "PSWloader\drivers\ps5ags\$($pair.DxxName)"
        if (Test-Path -LiteralPath $dxxSrc) {
          $dxxCurCo = if (Test-Path -LiteralPath $dxxDst) { [string](Get-Item -LiteralPath $dxxDst -ErrorAction SilentlyContinue).VersionInfo.CompanyName } else { '' }
          if (-not (Test-Path -LiteralPath $dxxDst) -or $dxxCurCo -eq 'PSWloader') {
            Copy-Item -LiteralPath $dxxSrc -Destination $dxxDst -Force -ErrorAction SilentlyContinue
          }
        }
        if ((Test-Path -LiteralPath $dxxDst) -and (Test-Path -LiteralPath $pair.AdlSrc)) {
          $adlCurFv = if (Test-Path -LiteralPath $adlDst) { [string](Get-Item -LiteralPath $adlDst -ErrorAction SilentlyContinue).VersionInfo.FileVersion } else { '' }
          if (-not (Test-Path -LiteralPath $adlDst) -or $adlCurFv -match '^(0|40)\.7\.216\.') {
            Copy-Item -LiteralPath $pair.AdlSrc -Destination $adlDst -Force -ErrorAction SilentlyContinue
          }
        } elseif (Test-Path -LiteralPath $adlDst) {
          $fv = [string](Get-Item -LiteralPath $adlDst -ErrorAction SilentlyContinue).VersionInfo.FileVersion
          if ($fv -match '^(0|40)\.7\.216\.') { Remove-Item -LiteralPath $adlDst -Force -ErrorAction SilentlyContinue }
        }
      }
      $mft64 = Join-Path (Split-Path (Split-Path $vk64 -Parent) -Parent) 'mft\amdgpu_wddm_mft_h264.dll'
    }
    if ($vk32 -and (Test-Path -LiteralPath $vk32)) {
      if (-not (Test-Path -LiteralPath $k32)) { New-Item -Path $k32 -Force | Out-Null }
      (Get-Item -LiteralPath $k32).Property | Where-Object { $_ -match '(?i)(ps5gpu|bc250kmd)\.inf' -and $_ -ne $vk32 } | ForEach-Object { Remove-ItemProperty -Path $k32 -Name $_ -Force -ErrorAction SilentlyContinue }
      New-ItemProperty -Path $k32 -Name $vk32 -Value 0 -PropertyType DWord -Force | Out-Null
      L "vulkan-sync: registered Vulkan ICD WoW64: $vk32"
    }
    if (-not ($mft64 -and (Test-Path -LiteralPath $mft64))) {
      $mftCand = @(Get-ChildItem "$env:SystemRoot\System32\DriverStore\FileRepository\ps5gpu.inf_*\mft\amdgpu_wddm_mft_h264.dll" -ErrorAction SilentlyContinue | Sort-Object LastWriteTime -Descending) | Select-Object -First 1
      if ($mftCand) { $mft64 = $mftCand.FullName }
    }
    if ($mft64 -and (Test-Path -LiteralPath $mft64)) {
      $hklm64 = [Microsoft.Win32.RegistryKey]::OpenBaseKey([Microsoft.Win32.RegistryHive]::LocalMachine, [Microsoft.Win32.RegistryView]::Registry64)
      try {
        $kInproc = $hklm64.OpenSubKey('SOFTWARE\Classes\CLSID\{A32438F0-0D79-4CA9-A5BF-9F3C80837253}\InprocServer32')
        $kTf = $hklm64.OpenSubKey('SOFTWARE\Classes\MediaFoundation\Transforms\A32438F0-0D79-4CA9-A5BF-9F3C80837253')
        $kCat = $hklm64.OpenSubKey('SOFTWARE\Classes\MediaFoundation\Transforms\Categories\F79EAC7D-E545-4387-BDEE-D647D7BDE42A\A32438F0-0D79-4CA9-A5BF-9F3C80837253')
        $curDll = if ($kInproc) { [string]$kInproc.GetValue('') } else { '' }
        $curTm = if ($kInproc) { [string]$kInproc.GetValue('ThreadingModel') } else { '' }
        $curFl = if ($kTf) { $kTf.GetValue('MFTFlags') } else { $null }
        $curAttr = if ($kTf) { @($kTf.GetValue('Attributes')) } else { @() }
        $curIn = if ($kTf) { @($kTf.GetValue('InputTypes')) } else { @() }
        $curOut = if ($kTf) { @($kTf.GetValue('OutputTypes')) } else { @() }
        $hasCat = ($null -ne $kCat)
        if ($kInproc) { $kInproc.Close() }; if ($kTf) { $kTf.Close() }; if ($kCat) { $kCat.Close() }
        if (($curDll -ine $mft64) -or ($curTm -ine 'Both') -or ([int]$curFl -le 0) -or ($curAttr.Count -le 0) -or ($curIn.Count -lt 32) -or ($curOut.Count -lt 32) -or -not $hasCat) {
          if (-not ('PswMftReg.Native' -as [type])) {
            Add-Type -Language CSharp -TypeDefinition @'
using System;
using System.Runtime.InteropServices;
namespace PswMftReg {
  public static class Native {
    [DllImport("kernel32.dll", CharSet = CharSet.Unicode, SetLastError = true)] private static extern IntPtr LoadLibraryW(string lpFileName);
    [DllImport("kernel32.dll", SetLastError = true)] private static extern bool FreeLibrary(IntPtr hModule);
    [DllImport("kernel32.dll", CharSet = CharSet.Ansi, SetLastError = true)] private static extern IntPtr GetProcAddress(IntPtr hModule, string procName);
    [DllImport("mfplat.dll")] private static extern int MFStartup(uint version, uint flags);
    [DllImport("mfplat.dll")] private static extern int MFShutdown();
    [UnmanagedFunctionPointer(CallingConvention.StdCall)] private delegate int BuildFn(uint which, byte[] buffer, uint capacity, out uint needed);
    private static byte[] ReadBlob(BuildFn fn, uint which, out int hr) {
      uint needed = 0; int r = fn(which, null, 0u, out needed);
      if (needed == 0 || (r < 0 && r != unchecked((int)0x8007007A))) { hr = r; return null; }
      byte[] buf = new byte[needed]; hr = fn(which, buf, needed, out needed);
      return hr >= 0 ? buf : null;
    }
    public static bool BuildAll(string dllPath, out byte[] attrs, out byte[] inTypes, out byte[] outTypes, out uint mftFlags, out int hr) {
      attrs = null; inTypes = null; outTypes = null; mftFlags = 0; hr = unchecked((int)0x80004005);
      int mf = MFStartup(0x00020070u, 1u); if (mf < 0) { hr = mf; return false; }
      IntPtr h = IntPtr.Zero;
      try {
        h = LoadLibraryW(dllPath); if (h == IntPtr.Zero) { hr = Marshal.GetHRForLastWin32Error(); return false; }
        IntPtr fp = GetProcAddress(h, "Bc250BuildMftRegistration"); if (fp == IntPtr.Zero) { hr = Marshal.GetHRForLastWin32Error(); return false; }
        BuildFn fn = (BuildFn)Marshal.GetDelegateForFunctionPointer(fp, typeof(BuildFn));
        attrs = ReadBlob(fn, 0u, out hr); if (attrs == null) return false;
        inTypes = ReadBlob(fn, 1u, out hr); if (inTypes == null) return false;
        outTypes = ReadBlob(fn, 2u, out hr); if (outTypes == null) return false;
        byte[] fl = ReadBlob(fn, 3u, out hr); if (fl == null || fl.Length < 4) return false;
        mftFlags = BitConverter.ToUInt32(fl, 0); hr = 0; return true;
      } finally { if (h != IntPtr.Zero) FreeLibrary(h); MFShutdown(); }
    }
  }
}
'@ -ErrorAction Stop
          }
          [byte[]]$mftAttrs = $null; [byte[]]$mftIn = $null; [byte[]]$mftOut = $null; [uint32]$mftFlags = 0; [int]$mftHr = 0
          if ([PswMftReg.Native]::BuildAll($mft64, [ref]$mftAttrs, [ref]$mftIn, [ref]$mftOut, [ref]$mftFlags, [ref]$mftHr)) {
            $k = $hklm64.CreateSubKey('SOFTWARE\Classes\CLSID\{A32438F0-0D79-4CA9-A5BF-9F3C80837253}', $true); if ($k) { $k.SetValue('', 'BC-250 H.264 Encoder MFT', [Microsoft.Win32.RegistryValueKind]::String); $k.Close() }
            $k = $hklm64.CreateSubKey('SOFTWARE\Classes\CLSID\{A32438F0-0D79-4CA9-A5BF-9F3C80837253}\InprocServer32', $true); if ($k) { $k.SetValue('', $mft64, [Microsoft.Win32.RegistryValueKind]::String); $k.SetValue('ThreadingModel', 'Both', [Microsoft.Win32.RegistryValueKind]::String); $k.Close() }
            $k = $hklm64.CreateSubKey('SOFTWARE\Classes\MediaFoundation\Transforms\A32438F0-0D79-4CA9-A5BF-9F3C80837253', $true)
            if ($k) {
              $k.SetValue('', 'BC-250 H.264 Encoder MFT', [Microsoft.Win32.RegistryValueKind]::String)
              $k.SetValue('MFTFlags', [BitConverter]::ToInt32([BitConverter]::GetBytes($mftFlags), 0), [Microsoft.Win32.RegistryValueKind]::DWord)
              $k.SetValue('InputTypes', $mftIn, [Microsoft.Win32.RegistryValueKind]::Binary)
              $k.SetValue('OutputTypes', $mftOut, [Microsoft.Win32.RegistryValueKind]::Binary)
              $k.SetValue('Attributes', $mftAttrs, [Microsoft.Win32.RegistryValueKind]::Binary)
              $k.Close()
            }
            $k = $hklm64.CreateSubKey('SOFTWARE\Classes\MediaFoundation\Transforms\Categories\F79EAC7D-E545-4387-BDEE-D647D7BDE42A\A32438F0-0D79-4CA9-A5BF-9F3C80837253', $true); if ($k) { $k.Close() }
            L "vulkan-sync: registered BC-250 H.264 Encoder MFT: $mft64"
          } else {
            L "vulkan-sync: Bc250BuildMftRegistration failed (hr=0x$($mftHr.ToString('X8')))"
          }
        }
      } finally { $hklm64.Close() }
    }
    if ($pendingVkSync -and $vk64 -and (Test-Path -LiteralPath $vk64)) {
      Remove-ItemProperty -LiteralPath $pswVkKey -Name 'PendingGpuRuntimeSync' -ErrorAction SilentlyContinue
      L 'vulkan-sync: cleared PendingGpuRuntimeSync'
    }
  }
} catch { L "vulkan-sync: ERROR $($_.Exception.Message)" }
try {
  $b = 'HKLM:\SYSTEM\CurrentControlSet\Services\bc250kmd\SharedState\StateV2'
  $pk = 'HKLM:\SYSTEM\CurrentControlSet\Services\bc250kmd\Parameters'   # v1.0.2
  # v1.4.13: Scrub any non-allowlisted values from bc250kmd\Parameters BEFORE reading StateV2\Active.
  # KMD ParametersOnlyKnownPs5Values() only allows these 13 values; any other value (such as
  # EnableGpuPresentBlit / EnableCddDwmInterop written by v1.4.12) triggers 0xC0000182 (Code 37) on upgrades.
  $kmdAllowedParams = @(
    'EnableHotplugModeSet', 'CuMode', 'Ps5EdidDescriptor', 'Ps5RejectedModes',
    'Ps5IgnoreBootEdid', 'Ps5DlgMode', 'Ps5AllowHdrEdid', 'DwmUseDxvk',
    'EnableHardwarePointer', 'EnableComputeQueue', 'EnableSharedResidency',
    'EnableDpAudio', 'EnableDpAudioForceStream'
  )
  $scrubbedParams = @()
  if (Test-Path -LiteralPath $pk) {
    $pkItem = Get-Item -LiteralPath $pk -ErrorAction SilentlyContinue
    if ($pkItem) {
      foreach ($vn in @($pkItem.GetValueNames())) {
        if ($vn -and ($kmdAllowedParams -notcontains $vn)) {
          Remove-ItemProperty -LiteralPath $pk -Name $vn -Force -ErrorAction SilentlyContinue
          $scrubbedParams += $vn
        }
      }
      if ($scrubbedParams.Count -gt 0) {
        L ("param-scrub: removed forbidden bc250kmd\Parameters value(s): " + ($scrubbedParams -join ', '))
      }
    }
  }
  $hotplugChanged = $false
  $hasStateV2 = Test-Path -LiteralPath $b
  $a = if ($hasStateV2) { [string](Get-ItemProperty $b -Name Active -ErrorAction SilentlyContinue).Active } else { '' }
  $d = if ($a) { "$b\Generations\$a\Data" } else { '' }
  $gens = if ($hasStateV2) { @(Get-ChildItem "$b\Generations" -ErrorAction SilentlyContinue) } else { @() }
  # v1.3.4-r7 (#107): match ONLY the PS5 GPU (Display class / DEV_13F* or DEV_13D*), never HDMI Audio DEV_13EA/13EB!
  $gpu = @(Get-PnpDevice -PresentOnly | Where-Object {
    ($_.Class -eq 'Display' -and $_.InstanceId -match 'VEN_1002&DEV_13[0-9A-F]{2}') -or
    ($_.InstanceId -match 'VEN_1002&DEV_13(F[0-9A-F]|D[0-9A-F])')
  })
  $desk = @(Get-Process explorer -ErrorAction SilentlyContinue).Count -gt 0
  # v1.4.13: One-shot Code 37 / missing-Active self-heal after scrubbing forbidden Parameters keys on desktop
  $activeDataOk = [bool]($a -and $d -and (Test-Path -LiteralPath $d))
  $gpuDisabled = [bool]($gpu.Count -and ($gpu[0].Problem -eq 'CM_PROB_DISABLED' -or $gpu[0].ConfigManagerErrorCode -in @(22, 'CM_PROB_DISABLED')))
  if ($scrubbedParams.Count -gt 0 -and $desk -and $gpu.Count -and -not $gpuDisabled -and (-not $activeDataOk -or $gpu[0].Status -ne 'OK')) {
    $vHealSub = 'SOFTWARE\PSWloader\PendingParamHeal'
    $healDone = $false
    try { $rkH = [Microsoft.Win32.Registry]::LocalMachine.OpenSubKey($vHealSub); if ($rkH) { $healDone = $true; $rkH.Close() } } catch { }
    if (-not $healDone) {
      try {
        $bkH = [Microsoft.Win32.Registry]::LocalMachine.CreateSubKey('SOFTWARE\PSWloader')
        if ($bkH) { $vkH = $bkH.CreateSubKey('PendingParamHeal', $true, [Microsoft.Win32.RegistryOptions]::Volatile); if ($vkH) { $vkH.Close() }; $bkH.Close() }
        & pnputil.exe /restart-device "$($gpu[0].InstanceId)" 2>&1 | Out-Null
        L "param-heal: restarted $($gpu[0].InstanceId) after scrubbing Parameters (exit $LASTEXITCODE)"
        Start-Sleep -Seconds 3
        $hasStateV2 = Test-Path -LiteralPath $b
        $a = if ($hasStateV2) { [string](Get-ItemProperty $b -Name Active -ErrorAction SilentlyContinue).Active } else { '' }
        $d = if ($a) { "$b\Generations\$a\Data" } else { '' }
        $gens = if ($hasStateV2) { @(Get-ChildItem "$b\Generations" -ErrorAction SilentlyContinue) } else { @() }
        $activeDataOk = [bool]($a -and $d -and (Test-Path -LiteralPath $d))
        $gpu = @(Get-PnpDevice -PresentOnly | Where-Object {
          ($_.Class -eq 'Display' -and $_.InstanceId -match 'VEN_1002&DEV_13[0-9A-F]{2}') -or
          ($_.InstanceId -match 'VEN_1002&DEV_13(F[0-9A-F]|D[0-9A-F])')
        })
      } catch { L "param-heal: ERROR $($_.Exception.Message)" }
    }
  }
  if ($activeDataOk) {
    foreach ($kv in @(@('EnableHotplugModeSet', 7), @('Ps5EdidDescriptor', 1))) {
      # r4: only a missing value is set - a value a user (or a repair) wrote stays as it is
      if ($null -eq (Get-ItemProperty $pk -Name $kv[0] -ErrorAction SilentlyContinue).($kv[0])) { New-ItemProperty $pk -Name $kv[0] -PropertyType DWord -Value $kv[1] -Force | Out-Null; $hotplugChanged = $true; L "hotplug setting $($kv[0])=$($kv[1]) set (active from the next start)" } }
    $old = (Get-ItemProperty $d -ErrorAction SilentlyContinue).UnconfirmedStarts
    # v1.4-PRE1.4 (#99): keep user's 40 CU opt-in across GPU driver updates (new StateV2 generation starts without CuMode)
    # unless the driver fell back via CuModeClosedReason or the user is in Efficiency preset.
    try {
      $cuP0 = Get-ItemProperty $d -ErrorAction SilentlyContinue
      $pswK = 'HKLM:\SOFTWARE\PSWloader'
      if ($cuP0 -and $cuP0.CuMode -eq 40) {
        Remove-ItemProperty -Path $d -Name 'CuModeClosedReason' -ErrorAction SilentlyContinue
        if (-not (Test-Path $pswK)) { New-Item -Path $pswK -Force | Out-Null }
        if ((Get-ItemProperty -Path $pswK -Name 'CuUnlock' -ErrorAction SilentlyContinue).CuUnlock -ne 1) {
          New-ItemProperty -Path $pswK -Name 'CuUnlock' -PropertyType DWord -Value 1 -Force | Out-Null
        }
      } elseif ($cuP0 -and $null -ne $cuP0.CuModeClosedReason) {
        if (Test-Path $pswK) { New-ItemProperty -Path $pswK -Name 'CuUnlock' -PropertyType DWord -Value 0 -Force | Out-Null }
      } elseif ($cuP0 -and $cuP0.CuMode -ne 40) {
        $cuOpt = (Get-ItemProperty -Path $pswK -Name 'CuUnlock' -ErrorAction SilentlyContinue).CuUnlock
        if ($cuOpt -eq 1) {
          $pwrPr = ''
          try { $pwrPr = [string](Get-Content 'C:\ProgramData\PSWloader\dashboard\power-state.json' -Raw -ErrorAction Stop | ConvertFrom-Json).powerPreset } catch { }
          if ($pwrPr -ne 'efficiency') {
            New-ItemProperty -Path $d -Name 'CuMode' -PropertyType DWord -Value 40 -Force | Out-Null
            L "cumode: restored 40 CU opt-in on StateV2 generation $a (active at next start)"
          }
        }
      }
    } catch { }
    # v1.4.12/v1.4.13: auto-recover GPU desktop/present interop once if an unclean shutdown tripped InteropClosedReason=4
    # or EnableCddDwmInterop/EnableGpuPresentBlit is 0 (write ONLY to StateV2\Generations\$a\Data, NEVER Parameters!).
    try {
      if ($desk -and $gpu.Count -and $gpu[0].Status -eq 'OK' -and (Test-Path -LiteralPath $d)) {
        $ip0 = Get-ItemProperty -Path $d -ErrorAction SilentlyContinue
        $iState = if ($ip0 -and $null -ne $ip0.InteropLastState) { [int]$ip0.InteropLastState } else { -1 }
        $iClosed = ($ip0 -and $null -ne $ip0.InteropClosedReason)
        $iOff = ($ip0 -and ($ip0.EnableGpuPresentBlit -eq 0 -or $ip0.EnableCddDwmInterop -eq 0))
        $iLastOff = ($iState -ge 0 -and (($iState -band 3) -ne 3))
        if ($iClosed -or $iOff -or $iLastOff) {
          $iRetry = if ($ip0 -and $null -ne $ip0.InteropAutoRetry) { [int]$ip0.InteropAutoRetry } else { 0 }
          if ($iRetry -lt 1) {
            Remove-ItemProperty -Path $d -Name 'InteropClosedReason' -ErrorAction SilentlyContinue
            New-ItemProperty -Path $d -Name 'EnableGpuPresentBlit' -PropertyType DWord -Value 1 -Force | Out-Null
            New-ItemProperty -Path $d -Name 'EnableCddDwmInterop' -PropertyType DWord -Value 1 -Force | Out-Null
            New-ItemProperty -Path $d -Name 'InteropAutoRetry' -PropertyType DWord -Value 1 -Force | Out-Null
            L "interop: cleared InteropClosedReason=$($ip0.InteropClosedReason) (lastState=$iState) and re-enabled GPU desktop/present interop in StateV2 (active at next start)"
          }
        } elseif ($iState -ge 0 -and (($iState -band 3) -eq 3) -and $ip0.InteropAutoRetry -gt 0) {
          Remove-ItemProperty -Path $d -Name 'InteropAutoRetry' -ErrorAction SilentlyContinue
        }
      }
    } catch { }
  } else {
    $old = $null
    L 'StateV2 Active generation missing - skipping StateV2 Data adjustments'
  }
  # v1.4: ensure shared HKLM:\SOFTWARE\PSWloader\Controller key is writable by Users and seed kernel DualSenseLed before login
  try {
    $ckLm = 'HKLM:\SOFTWARE\PSWloader\Controller'
    if (-not (Test-Path -LiteralPath $ckLm)) { New-Item -Path $ckLm -Force | Out-Null }
    $rkCtrl = [Microsoft.Win32.Registry]::LocalMachine.OpenSubKey('SOFTWARE\PSWloader\Controller', [Microsoft.Win32.RegistryKeyPermissionCheck]::ReadWriteSubTree, [System.Security.AccessControl.RegistryRights]::ChangePermissions -bor [System.Security.AccessControl.RegistryRights]::ReadPermissions)
    if ($rkCtrl) {
      $aclC = $rkCtrl.GetAccessControl()
      $sidU = New-Object System.Security.Principal.SecurityIdentifier('S-1-5-32-545')
      $ruleC = New-Object System.Security.AccessControl.RegistryAccessRule($sidU, ([System.Security.AccessControl.RegistryRights]::ReadKey -bor [System.Security.AccessControl.RegistryRights]::SetValue), [System.Security.AccessControl.InheritanceFlags]::ContainerInherit, [System.Security.AccessControl.PropagationFlags]::None, [System.Security.AccessControl.AccessControlType]::Allow)
      $aclC.SetAccessRule($ruleC)
      $rkCtrl.SetAccessControl($aclC)
      $rkCtrl.Close()
    }
    $cpLm = Get-ItemProperty -LiteralPath $ckLm -ErrorAction SilentlyContinue
    $dsK = 'HKLM:\SYSTEM\CurrentControlSet\Services\ps5btx\Parameters\DualSenseLed'
    if ($cpLm -and (Test-Path -LiteralPath $dsK)) {
      if ($null -ne $cpLm.AllowGameLed) { Set-ItemProperty -Path $dsK -Name 'AllowGameLed' -Value ($(if ([int]$cpLm.AllowGameLed -ne 0) { 1 } else { 0 })) -Type DWord -Force -ErrorAction SilentlyContinue }
      $ergb = $null
      $lMode = if ($null -ne $cpLm.LedMode) { [int]$cpLm.LedMode } else { -1 }
      $lBr = if ($null -ne $cpLm.Brightness) { [Math]::Max(0, [Math]::Min(100, [int]$cpLm.Brightness)) / 100.0 } else { 1.0 }
      if ($lMode -eq 1 -and $null -ne $cpLm.StaticColor) {
        $sc = [int]$cpLm.StaticColor
        $sr = [int][Math]::Round(((($sc -shr 16) -band 0xFF) * $lBr))
        $sg = [int][Math]::Round(((($sc -shr 8) -band 0xFF) * $lBr))
        $sb = [int][Math]::Round((($sc -band 0xFF) * $lBr))
        $ergb = (($sr -band 0xFF) -shl 16) -bor (($sg -band 0xFF) -shl 8) -bor ($sb -band 0xFF)
      } elseif ($null -ne $cpLm.EffectiveRgb) {
        $ergb = ([int]$cpLm.EffectiveRgb) -band 0xFFFFFF
      } elseif ($lMode -eq 0) {
        $conLed = Get-ItemProperty -LiteralPath 'HKLM:\SYSTEM\CurrentControlSet\Services\ps5pwr\Parameters\Led' -ErrorAction SilentlyContinue
        $cr = if ($conLed -and $null -ne $conLed.R) { [int]$conLed.R -band 0xFF } else { 0x32 }
        $cg = if ($conLed -and $null -ne $conLed.G) { [int]$conLed.G -band 0xFF } else { 0xC3 }
        $cb = if ($conLed -and $null -ne $conLed.B) { [int]$conLed.B -band 0xFF } else { 0xFF }
        $ergb = (([int][Math]::Round($cr * $lBr) -band 0xFF) -shl 16) -bor (([int][Math]::Round($cg * $lBr) -band 0xFF) -shl 8) -bor ([int][Math]::Round($cb * $lBr) -band 0xFF)
      }
      if ($null -ne $ergb) {
        Set-ItemProperty -Path $dsK -Name 'TargetRgb' -Value ([int]$ergb) -Type DWord -Force -ErrorAction SilentlyContinue
        Set-ItemProperty -Path $dsK -Name 'PrevRgb' -Value ([int]$ergb) -Type DWord -Force -ErrorAction SilentlyContinue
      }
    }
  } catch { }
  if ($activeDataOk) {
    if ($gpu.Count -and $gpu[0].Status -eq 'OK') {
      New-ItemProperty $d -Name UnconfirmedStarts -PropertyType DWord -Value 0 -Force | Out-Null
      New-ItemProperty $d -Name BootGuardAutoRetry -PropertyType DWord -Value 0 -Force | Out-Null
      try {
        $srRes = [string](Get-ItemProperty "$d\StartRecord" -Name Result -ErrorAction SilentlyContinue).Result
        $cuP = Get-ItemProperty $d -ErrorAction SilentlyContinue
        if ($srRes -notin 'failed', 'guard' -and $cuP -and $cuP.CuMode -eq 40 -and $cuP.CuModeLastApplied -eq 40 -and $null -ne $cuP.CuModePending -and [int]$cuP.CuModePending -gt 0) {
          $pend = [int]$cuP.CuModePending
          Remove-ItemProperty -Path $d -Name 'CuModePending' -ErrorAction SilentlyContinue
          New-ItemProperty -Path $d -Name 'CuModeConfirmed' -PropertyType DWord -Value $pend -Force | Out-Null
          L "cumode: confirmed pending 40 CU request ($pend) on healthy GPU"
        }
      } catch { }
    }
    elseif ($desk -and -not $gpu.Count) {
      New-ItemProperty $d -Name UnconfirmedStarts -PropertyType DWord -Value 0 -Force | Out-Null
      New-ItemProperty $d -Name BootGuardAutoRetry -PropertyType DWord -Value 0 -Force | Out-Null
    }
    # v1.3.31 (GitHub #58) / v1.4-PRE1.4: if bc250kmd was stopped by BootLoopGuard (Code 43 after quick reboots
    # or driver updates before boot-confirm ran), allow at most ONE persistent auto-retry ONLY once on desktop ($desk).
    # Never clear UnconfirmedStarts / restart the GPU on the login screen ($desk=$false), and never retry repeatedly
    # across crashes (prevents infinite crash/reboot loops while keeping Microsoft Basic Display Adapter usable).
    if ($desk -and $gpu.Count -and $gpu[0].Status -ne 'OK') {
      $srStep = [string](Get-ItemProperty "$d\StartRecord" -Name Step -ErrorAction SilentlyContinue).Step
      if ($srStep -eq 'BootLoopGuard' -or $old -ge 2) {
        $bgRetries = [int]((Get-ItemProperty $d -Name BootGuardAutoRetry -ErrorAction SilentlyContinue).BootGuardAutoRetry)
        $vPath = 'SOFTWARE\PSWloader\VolatileBootGuardRecovery'
        $already = $false
        try { $rk = [Microsoft.Win32.Registry]::LocalMachine.OpenSubKey($vPath); if ($rk) { $already = $true; $rk.Close() } } catch { }
        if ($bgRetries -lt 1 -and -not $already) {
          try {
            $bk = [Microsoft.Win32.Registry]::LocalMachine.CreateSubKey('SOFTWARE\PSWloader')
            if ($bk) { $vk = $bk.CreateSubKey('VolatileBootGuardRecovery', $true, [Microsoft.Win32.RegistryOptions]::Volatile); if ($vk) { $vk.Close() }; $bk.Close() }
            New-ItemProperty $d -Name BootGuardAutoRetry -PropertyType DWord -Value ($bgRetries + 1) -Force | Out-Null
            New-ItemProperty $d -Name UnconfirmedStarts -PropertyType DWord -Value 0 -Force | Out-Null
            & pnputil.exe /restart-device "$($gpu[0].InstanceId)" 2>&1 | Out-Null
            L "gpu-bootguard: cleared BootLoopGuard (unconfirmed $old->0, retry=$($bgRetries + 1), step=$srStep, desktop=$desk) and restarted $($gpu[0].InstanceId) (exit $LASTEXITCODE)"
          } catch { L "gpu-bootguard: ERROR $($_.Exception.Message)" }
        } else {
          L "gpu-bootguard: keeping Basic Display Adapter (BootGuardAutoRetry=$bgRetries exhausted, step=$srStep) - run PSWloader Troubleshooting or update driver"
        }
      }
    }
    $changed = @()
    # v1.4.13: EnableGpuPresentBlit=1 AND EnableCddDwmInterop=1 (fixed legacy v1.0.x conflict that set EnableCddDwmInterop=0).
    if ($gens.Count -eq 1 -and $gens[0].PSChildName -eq $a) {
      foreach ($kv in @(@('EnableGpuPresentBlit', 1), @('EnableCddDwmInterop', 1), @('EnableDisplayModes', 0))) {
        $cur = (Get-ItemProperty $d -Name $kv[0] -ErrorAction SilentlyContinue).($kv[0])
        if ($cur -ne $kv[1]) { New-ItemProperty $d -Name $kv[0] -PropertyType DWord -Value $kv[1] -Force | Out-Null; $changed += "$($kv[0])=$($kv[1]) (was $cur)" }
      }
    } else { $changed += "A1 skipped: generations=$($gens.Count) active=$a" }
    L ('gen={0} unconfirmed {1}->{2} desktop={3} gpu={4} {5}' -f $a, $old, (Get-ItemProperty $d).UnconfirmedStarts, $desk, ($gpu | Select-Object -First 1).Status, ($changed -join '; '))
  } else {
    L ('gen=<missing> desktop={0} gpu={1} (skipped UnconfirmedStarts/A1)' -f $desk, ($gpu | Select-Object -First 1).Status)
  }

  # v1.2.2: HDMI audio phantom-endpoint recovery. After a GPU driver swap or warm restart + FLAVA3 replay,
  # HDAUDIO\VEN_1002&DEV_AA01 can report OK while its AudioEndpoint stays CM_PROB_PHANTOM (0 sound devices).
  # If the HDMI codec is OK but no AudioEndpoint is OK, gently restart the codec once so Windows re-enumerates ELD.
  try {
    $hda = @(Get-PnpDevice -PresentOnly -ErrorAction SilentlyContinue | Where-Object { $_.InstanceId -like 'HDAUDIO\FUNC_01&VEN_1002&DEV_AA01*' -and $_.Status -eq 'OK' })
    if ($hda.Count) {
      $epOk = @(Get-PnpDevice -Class AudioEndpoint -PresentOnly -ErrorAction SilentlyContinue | Where-Object { $_.FriendlyName -match 'HDMI|High Definition Audio' -and $_.Status -eq 'OK' })
      if (-not $epOk.Count) {
        & pnputil.exe /restart-device "$($hda[0].InstanceId)" 2>&1 | Out-Null
        $rc = $LASTEXITCODE
        Start-Sleep -Seconds 4
        $epOk = @(Get-PnpDevice -Class AudioEndpoint -PresentOnly -ErrorAction SilentlyContinue | Where-Object { $_.FriendlyName -match 'HDMI|High Definition Audio' -and $_.Status -eq 'OK' })
        if (-not $epOk.Count) {
          foreach ($sn in @('AudioEndpointBuilder', 'Audiosrv')) {
            try { Restart-Service -Name $sn -Force -ErrorAction SilentlyContinue } catch { }
          }
          Start-Sleep -Seconds 3
          $epOk = @(Get-PnpDevice -Class AudioEndpoint -PresentOnly -ErrorAction SilentlyContinue | Where-Object { $_.FriendlyName -match 'HDMI|High Definition Audio' -and $_.Status -eq 'OK' })
          L "hdmi-audio: no active HDMI AudioEndpoint -> restarted $($hda[0].InstanceId) (exit $rc) + audio services -> active=$($epOk.Count)"
        } else {
          L "hdmi-audio: no active HDMI AudioEndpoint -> restarted $($hda[0].InstanceId) (exit $rc) -> active=$($epOk.Count)"
        }
      }
    }
  } catch { L "hdmi-audio check: $($_.Exception.Message)" }

  # v1.3.4: Generic GPU hardware acceleration & High-Performance GPU preference for ALL installed browsers
  try {
    $wvArgs = [Environment]::GetEnvironmentVariable('WEBVIEW2_ADDITIONAL_BROWSER_ARGUMENTS', 'Machine')
    if ($wvArgs -and $wvArgs -match '--disable-gpu') {
      [Environment]::SetEnvironmentVariable('WEBVIEW2_ADDITIONAL_BROWSER_ARGUMENTS', $null, 'Machine')
      L 'browser-gpu: cleared --disable-gpu WebView2 machine override'
    }
    foreach ($bp in @(
      @('HKLM:\SOFTWARE\Policies\Microsoft\Edge', 'HardwareAccelerationModeEnabled', 1),
      @('HKLM:\SOFTWARE\Policies\Google\Chrome', 'HardwareAccelerationModeEnabled', 1),
      @('HKLM:\SOFTWARE\Policies\BraveSoftware\Brave', 'HardwareAccelerationModeEnabled', 1),
      @('HKLM:\SOFTWARE\Policies\Chromium', 'HardwareAccelerationModeEnabled', 1),
      @('HKLM:\SOFTWARE\Policies\Vivaldi', 'HardwareAccelerationModeEnabled', 1),
      @('HKLM:\SOFTWARE\Policies\Opera Software', 'HardwareAccelerationModeEnabled', 1),
      @('HKLM:\SOFTWARE\Policies\YandexBrowser', 'HardwareAccelerationModeEnabled', 1),
      @('HKLM:\SOFTWARE\Policies\Mozilla\Firefox', 'HardwareAcceleration', 1)
    )) {
      if ((Get-ItemProperty -Path $bp[0] -Name $bp[1] -ErrorAction SilentlyContinue).($bp[1]) -ne $bp[2]) {
        if (-not (Test-Path $bp[0])) { New-Item -Path $bp[0] -Force -ErrorAction SilentlyContinue | Out-Null }
        Set-ItemProperty -Path $bp[0] -Name $bp[1] -Value $bp[2] -Type DWord -ErrorAction SilentlyContinue
      }
    }
    $bExes = New-Object 'System.Collections.Generic.HashSet[string]' ([StringComparer]::OrdinalIgnoreCase)
    foreach ($smiRoot in @('HKLM:\SOFTWARE\Clients\StartMenuInternet', 'HKLM:\SOFTWARE\WOW6432Node\Clients\StartMenuInternet')) {
      Get-ChildItem $smiRoot -ErrorAction SilentlyContinue | ForEach-Object {
        $raw = [string](Get-ItemProperty "$($_.PSPath)\shell\open\command" -ErrorAction SilentlyContinue).'(default)'
        if ($raw -match '^\s*"([^"]+\.exe)"' -or $raw -match '^\s*([^\s"]+\.exe)') {
          if (Test-Path -LiteralPath $Matches[1]) { [void]$bExes.Add($Matches[1]) }
        }
      }
    }
    foreach ($exeNm in @('msedge.exe','chrome.exe','firefox.exe','brave.exe','opera.exe','vivaldi.exe','chromium.exe','waterfox.exe','librewolf.exe','floorp.exe','zen.exe','browser.exe','arc.exe')) {
      $ap = [string](Get-ItemProperty "HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\App Paths\$exeNm" -ErrorAction SilentlyContinue).'(default)'
      if ($ap) { $ap = $ap.Trim('"'); if (Test-Path -LiteralPath $ap) { [void]$bExes.Add($ap) } }
    }
    Get-ChildItem "$env:SystemDrive\Users" -Directory -ErrorAction SilentlyContinue | Where-Object { $_.Name -notin @('Public','Default','Default User','All Users') } | ForEach-Object {
      $la = Join-Path $_.FullName 'AppData\Local'
      foreach ($rel in @('Programs\Opera\opera.exe','Programs\Opera GX\opera.exe','Programs\BraveSoftware\Brave-Browser\Application\brave.exe','Vivaldi\Application\vivaldi.exe','Google\Chrome\Application\chrome.exe','Mozilla Firefox\firefox.exe','Chromium\Application\chrome.exe','Programs\Yandex\YandexBrowser\Application\browser.exe')) {
        $fp = Join-Path $la $rel
        if (Test-Path -LiteralPath $fp) { [void]$bExes.Add($fp) }
      }
    }
    if ($bExes.Count -gt 0) {
      Get-ChildItem 'Registry::HKEY_USERS' -ErrorAction SilentlyContinue | Where-Object { $_.PSChildName -match '^S-1-5-21-' -and $_.PSChildName -notlike '*_Classes' } | ForEach-Object {
        $gk = "Registry::$($_.Name)\Software\Microsoft\DirectX\UserGpuPreferences"
        if (-not (Test-Path $gk)) { New-Item -Path $gk -Force -ErrorAction SilentlyContinue | Out-Null }
        foreach ($bx in $bExes) {
          if ((Get-ItemProperty -Path $gk -Name $bx -ErrorAction SilentlyContinue).$bx -ne 'GpuPreference=2;') {
            Set-ItemProperty -Path $gk -Name $bx -Value 'GpuPreference=2;' -Type String -ErrorAction SilentlyContinue
          }
        }
      }
    }
  } catch { L "browser-gpu: $($_.Exception.Message)" }

  # v1.3.4-pre1: Guard against S4 hibernation / Fast Startup (Hiberboot) re-enablement (PS5 has no S3/S4 support)
  try {
    $hbVal = (Get-ItemProperty 'HKLM:\SYSTEM\CurrentControlSet\Control\Session Manager\Power' -Name HiberbootEnabled -ErrorAction SilentlyContinue).HiberbootEnabled
    $heVal = (Get-ItemProperty 'HKLM:\SYSTEM\CurrentControlSet\Control\Power' -Name HibernateEnabled -ErrorAction SilentlyContinue).HibernateEnabled
    if ([IO.File]::Exists("$env:SystemDrive\hiberfil.sys") -or ($hbVal -ne 0) -or ($heVal -ne 0)) {
      & powercfg.exe /hibernate off 2>$null | Out-Null
      Set-ItemProperty -Path 'HKLM:\SYSTEM\CurrentControlSet\Control\Session Manager\Power' -Name HiberbootEnabled -Value 0 -Type DWord -Force -ErrorAction SilentlyContinue
      Set-ItemProperty -Path 'HKLM:\SYSTEM\CurrentControlSet\Control\Power' -Name HibernateEnabled -Value 0 -Type DWord -Force -ErrorAction SilentlyContinue
      Set-ItemProperty -Path 'HKLM:\SYSTEM\CurrentControlSet\Control\Power' -Name HibernateEnabledDefault -Value 0 -Type DWord -Force -ErrorAction SilentlyContinue
      L 'power: disabled unsupported hibernation / Fast Startup (S4)'
    }
  } catch { L "hiber-guard: $($_.Exception.Message)" }

  # v1.4.15: Opt out of Windows Secure-Boot-Update runtime DB writes (prevents 0x1E in OpenSSL ERR_set_mark on older ELFs + silences TPM-WMI #1801)
  try {
    $sbKey = 'HKLM:\SYSTEM\CurrentControlSet\Control\SecureBoot'
    $sbAu = (Get-ItemProperty -LiteralPath $sbKey -Name AvailableUpdates -ErrorAction SilentlyContinue).AvailableUpdates
    $sbOo = (Get-ItemProperty -LiteralPath $sbKey -Name HighConfidenceOptOut -ErrorAction SilentlyContinue).HighConfidenceOptOut
    $sbTask = $null
    try { $sbTask = Get-ScheduledTask -TaskPath '\Microsoft\Windows\PI\' -TaskName 'Secure-Boot-Update' -ErrorAction SilentlyContinue } catch { }
    $sbTaskOn = ($sbTask -and [string]$sbTask.State -ne 'Disabled')
    if ($sbAu -ne 0 -or $sbOo -ne 1 -or $sbTaskOn) {
      if (-not (Test-Path -LiteralPath $sbKey)) { New-Item -Path $sbKey -Force | Out-Null }
      if ($sbAu -ne 0) { Set-ItemProperty -LiteralPath $sbKey -Name AvailableUpdates -Value 0 -Type DWord -Force -ErrorAction SilentlyContinue }
      if ($sbOo -ne 1) { Set-ItemProperty -LiteralPath $sbKey -Name HighConfidenceOptOut -Value 1 -Type DWord -Force -ErrorAction SilentlyContinue }
      if ($sbTaskOn) {
        try { Disable-ScheduledTask -TaskPath '\Microsoft\Windows\PI\' -TaskName 'Secure-Boot-Update' -ErrorAction SilentlyContinue | Out-Null } catch {
          try { & schtasks.exe /Change /TN '\Microsoft\Windows\PI\Secure-Boot-Update' /Disable 2>$null | Out-Null } catch { }
        }
      }
      L 'secure-boot-update: opted out (AvailableUpdates=0, HighConfidenceOptOut=1, task disabled)'
    }
  } catch { L "secure-boot-update-guard: $($_.Exception.Message)" }

  # v1.4.21: VERDE display-mode confirm-or-fallback watchdog moved to top of ps5-postboot.ps1 (before slow ESP/USB/GPU checks).

  # v1.4-PRE2.2: Ensure connected EDID monitors/TVs carry their real VESA EDID display name instead of "Generic PnP Monitor"
  try {
    $hwNames = 'C:\ps5-work\set-hw-names.ps1'
    if (Test-Path -LiteralPath $hwNames) {
      $needMonName = $false
      foreach ($hw in @(Get-ChildItem -LiteralPath 'HKLM:\SYSTEM\CurrentControlSet\Enum\DISPLAY' -ErrorAction SilentlyContinue)) {
        foreach ($inst in @(Get-ChildItem -LiteralPath $hw.PSPath -ErrorAction SilentlyContinue)) {
          $ed = (Get-ItemProperty -LiteralPath "$($inst.PSPath)\Device Parameters" -Name EDID -ErrorAction SilentlyContinue).EDID
          if ($ed -isnot [byte[]] -or $ed.Length -lt 128) { continue }
          $md = (Get-ItemProperty -LiteralPath $inst.PSPath -Name Driver -ErrorAction SilentlyContinue).Driver
          $mc = if ($md) { "HKLM:\SYSTEM\CurrentControlSet\Control\Class\$md" } else { '' }
          $ip = if ($mc -and (Test-Path -LiteralPath $mc)) { [string](Get-ItemProperty -LiteralPath $mc -Name InfPath -ErrorAction SilentlyContinue).InfPath } else { '' }
          if ($ip -and $ip -ine 'monitor.inf' -and -not (Test-Path 'HKLM:\SOFTWARE\PS5Names\OrigMonitors')) { continue }
          $fn = [string](Get-ItemProperty -LiteralPath $inst.PSPath -Name FriendlyName -ErrorAction SilentlyContinue).FriendlyName
          $dd = if ($mc -and (Test-Path -LiteralPath $mc)) { [string](Get-ItemProperty -LiteralPath $mc -Name DriverDesc -ErrorAction SilentlyContinue).DriverDesc } else { $fn }
          if ([string]::IsNullOrWhiteSpace($fn) -or $fn -match '^(?i)(@monitor\.inf|Generic\b)' -or $dd -ne $fn) { $needMonName = $true; break }
        }
        if ($needMonName) { break }
      }
      if ($needMonName) {
        & $hwNames -Mode apply *>$null
        L 'display: applied EDID monitor display name(s) via set-hw-names.ps1'
      }
    }
  } catch { L "display-name: $($_.Exception.Message)" }

  # v1.3.4-pre1: Log detected GPU architecture (Non-Pro Oberon vs PS5 Pro Viola firmware/CU state)
  # v1.4-beta-r7: Auto-stage PS5 Pro viola_*.bin from ESP (\PSWloader\viola) or USB (\PSW\lib\firmware\amdgpu) into System32\drivers\
  $violaStagedCount = 0
  try {
    $gpLog = Get-CimInstance Win32_VideoController -ErrorAction SilentlyContinue | Where-Object { $_.PNPDeviceID -match 'VEN_1002' } | Select-Object -First 1
    if ($gpLog) {
      $isProGpu = ($gpLog.PNPDeviceID -match 'DEV_13D[AC]')
      $arch = if ($isProGpu) { 'Viola (PS5 Pro)' } else { 'Oberon (PS5)' }
      L "gpu: $arch name='$($gpLog.Name)' drv=$($gpLog.DriverVersion) id=$($gpLog.PNPDeviceID)"
      if ($isProGpu) {
        $vFiles = @('viola_ce.bin','viola_me.bin','viola_mec.bin','viola_mec2.bin','viola_pfp.bin','viola_rlc.bin','viola_sdma.bin','viola_sdma1.bin')
        $drvDir = Join-Path $env:SystemRoot 'System32\drivers'
        $haveAll = (@($vFiles | Where-Object { (Test-Path -LiteralPath (Join-Path $drvDir $_)) -and (Get-Item -LiteralPath (Join-Path $drvDir $_)).Length -gt 0 }).Count -eq 8)
        if (-not $haveAll) {
          $mountedEsp = @()
          try {
            $cands = New-Object System.Collections.Generic.List[string]
            foreach ($d in (Get-PSDrive -PSProvider FileSystem -ErrorAction SilentlyContinue)) {
              $r = $d.Root.TrimEnd('\')
              $cands.Add((Join-Path $r 'PSWloader\viola'))
              $cands.Add((Join-Path $r 'PSW\lib\firmware\amdgpu'))
            }
            if (Get-Command Get-Partition -ErrorAction SilentlyContinue) {
              $espParts = @(Get-Partition -ErrorAction SilentlyContinue | Where-Object { $_.GptType -eq '{c12a7328-f81f-11d2-ba4b-00a0c93ec93b}' })
              foreach ($ep in $espParts) {
                $vg = ($ep.AccessPaths | Where-Object { $_ -like '\\?\Volume{*' } | Select-Object -First 1)
                if ($vg -and (Test-Path -LiteralPath ($vg.TrimEnd('\') + '\'))) {
                  $cands.Add(($vg.TrimEnd('\') + '\PSWloader\viola'))
                  continue
                }
                if ($ep.DriveLetter) {
                  $cands.Add("$($ep.DriveLetter):\PSWloader\viola")
                  continue
                }
                $freeL = [char[]](83..90) | Where-Object { -not (Test-Path "$($_):\") } | Select-Object -First 1
                if ($freeL) {
                  try {
                    Set-Partition -DiskNumber $ep.DiskNumber -PartitionNumber $ep.PartitionNumber -NewDriveLetter $freeL -ErrorAction Stop
                    $mountedEsp += [pscustomobject]@{ Disk = $ep.DiskNumber; Part = $ep.PartitionNumber; Letter = $freeL }
                    $cands.Add("$($freeL):\PSWloader\viola")
                  } catch { }
                }
              }
            }
            $hasValidViola = @($cands | Where-Object { @($vFiles | Where-Object { $vfName = $_; (Test-Path -LiteralPath (Join-Path $_ $vfName)) }).Count -eq 8 }).Count -gt 0
            if (-not $hasValidViola) {
              $sFree = [char[]](70..82) | Where-Object { -not (Test-Path "$($_):\") } | Select-Object -Last 1
              if ($sFree) {
                $null = & mountvol.exe "$($sFree):" /S 2>&1
                if ($LASTEXITCODE -eq 0 -and (Test-Path "$($sFree):\")) {
                  $mountedEsp += [pscustomobject]@{ Mountvol = "$($sFree):" }
                  $cands.Add("$($sFree):\PSWloader\viola")
                }
              }
            }
            foreach ($vSrc in $cands) {
              if (@($vFiles | Where-Object { (Test-Path -LiteralPath (Join-Path $vSrc $_)) -and (Get-Item -LiteralPath (Join-Path $vSrc $_)).Length -gt 0 }).Count -ne 8) { continue }
              foreach ($vf in $vFiles) {
                $s = Join-Path $vSrc $vf; $t = Join-Path $drvDir $vf; $h = (Get-FileHash -LiteralPath $s -Algorithm SHA256).Hash
                if ((Test-Path -LiteralPath $t) -and (Get-FileHash -LiteralPath $t -Algorithm SHA256).Hash -eq $h) { continue }
                Copy-Item -LiteralPath $s -Destination "$t.new" -Force -ErrorAction Stop
                if ((Get-FileHash -LiteralPath "$t.new" -Algorithm SHA256).Hash -ne $h) { throw "hash mismatch on $vf" }
                Move-Item -LiteralPath "$t.new" -Destination $t -Force -ErrorAction Stop
                $violaStagedCount++
              }
              L "viola-sync: staged $violaStagedCount new file(s) from $vSrc into $drvDir"
              break
            }
          } finally {
            foreach ($m in $mountedEsp) {
              if ($m.Mountvol) { $null = & mountvol.exe $m.Mountvol /D 2>&1 }
              elseif ($m.Letter) { try { Remove-PartitionAccessPath -DiskNumber $m.Disk -PartitionNumber $m.Part -AccessPath "$($m.Letter):\" -ErrorAction SilentlyContinue } catch { } }
            }
          }
        }
        $vp = Get-ItemProperty 'HKLM:\SYSTEM\CurrentControlSet\Services\ps5pwr\Parameters' -ErrorAction SilentlyContinue
        if ($vp) { $vRes = if ($null -ne $vp.ViolaWgpResult) { $v64 = [int64]$vp.ViolaWgpResult; if ($v64 -gt 2147483647) { [int]($v64 - 4294967296) } else { [int]$v64 } } else { '' }; L "viola: fw=$($vp.ViolaFirmware) state=$($vp.ViolaState) wgp=$($vp.ViolaWgpBefore)->$($vp.ViolaWgpAfter) ($([int]$vp.ViolaWgpAfter * 2) CU) result=$vRes" }
      }
    }
  } catch { L "viola-sync: $($_.Exception.Message)" }

  # Idempotent unified RAM / SysMain convergence (in case Windows Update or first-boot OOBE re-enabled SysMain/Prefetch)
  try {
    $smPath = 'HKLM:\SYSTEM\CurrentControlSet\Services\SysMain'
    $pfPath = 'HKLM:\SYSTEM\CurrentControlSet\Control\Session Manager\Memory Management\PrefetchParameters'
    $smStart = (Get-ItemProperty -LiteralPath $smPath -Name 'Start' -ErrorAction SilentlyContinue).Start
    $sfVal = (Get-ItemProperty -LiteralPath $pfPath -Name 'EnableSuperfetch' -ErrorAction SilentlyContinue).EnableSuperfetch
    $maDirty = $false
    try {
      $ma = Get-MMAgent -ErrorAction Stop
      if ($ma.MemoryCompression -or $ma.PageCombining -or $ma.ApplicationLaunchPrefetching -or $ma.ApplicationPreLaunch -or $ma.OperationAPI) { $maDirty = $true }
    } catch { }
    if ($maDirty -or $smStart -ne 4 -or $sfVal -ne 0) {
      foreach ($mmSw in @('MemoryCompression','PageCombining','ApplicationLaunchPrefetching','ApplicationPreLaunch','OperationAPI')) {
        try { $mmP = @{ $mmSw = $true; ErrorAction = 'SilentlyContinue' }; Disable-MMAgent @mmP } catch { }
      }
      if (-not (Test-Path -LiteralPath $pfPath)) { New-Item -Path $pfPath -Force -ErrorAction SilentlyContinue | Out-Null }
      Set-ItemProperty -LiteralPath $pfPath -Name 'EnableSuperfetch' -Value 0 -Type DWord -Force -ErrorAction SilentlyContinue
      Set-Service -Name 'SysMain' -StartupType Disabled -ErrorAction SilentlyContinue
      if (Test-Path -LiteralPath $smPath) { Set-ItemProperty -LiteralPath $smPath -Name 'Start' -Value 4 -Type DWord -Force -ErrorAction SilentlyContinue }
      & sc.exe stop SysMain 2>$null | Out-Null
      L "ram-opt: converged MMAgent/EnableSuperfetch=0/SysMain=Disabled"
    }
  } catch { L "ram-opt: $($_.Exception.Message)" }

  # Persist highest confirmed native PSWloader.elf boot revision across future ESP-chainloaded reboots
  try {
    $oems = @((Get-CimInstance Win32_ComputerSystem -ErrorAction SilentlyContinue).OEMStringArray)
    foreach ($o in $oems) {
      if ([string]$o -match '^PSW_BOOT=elf:(r(\d+)\.(\d+)\.(\d+))$') {
        $newRev = $Matches[1]
        $newVal = [int64]$Matches[2] * 1000000 + [int64]$Matches[3] * 1000 + [int64]$Matches[4]
        $curRev = [string](Get-ItemProperty 'HKLM:\SOFTWARE\PSWloader' -Name 'ConfirmedElfRev' -ErrorAction SilentlyContinue).ConfirmedElfRev
        $curVal = 0
        if ($curRev -match '^r(\d+)\.(\d+)\.(\d+)$') { $curVal = [int64]$Matches[1] * 1000000 + [int64]$Matches[2] * 1000 + [int64]$Matches[3] }
        if ($newVal -gt $curVal) {
          if (-not (Test-Path 'HKLM:\SOFTWARE\PSWloader')) { New-Item -Path 'HKLM:\SOFTWARE\PSWloader' -Force -ErrorAction SilentlyContinue | Out-Null }
          Set-ItemProperty -Path 'HKLM:\SOFTWARE\PSWloader' -Name 'ConfirmedElfRev' -Value $newRev -Type String -Force -ErrorAction SilentlyContinue
          L "elf-rev: persisted ConfirmedElfRev=$newRev"
        }
        break
      }
    }
  } catch { L "elf-rev: $($_.Exception.Message)" }

  # v1.2.2: post-update verification + reboot-cover lifecycle with strict loop guard (max 1 automatic restart).
  # Verifies all PS5 drivers (GPU, power/fan, Ethernet, Wi-Fi IW620/MediaTek, Bluetooth) and checks whether
  # another restart is still needed (GPU real-mode settings, CM_PROB_NEED_RESTART=14, CONFIGFLAG_REINSTALL=0x20).
  # Stage cap: stage < 2 -> at most ONE automatic restart; stage >= 2 -> ALWAYS clear cover & show desktop (never loops).
  $marker = 'C:\PSWSetup\Update\reboot-pending.txt'
  $violaRebootFlag = 'C:\ProgramData\PSWloader\viola-rebooted.flag'
  $vpStateNow = -1
  try { $vpS = Get-ItemProperty 'HKLM:\SYSTEM\CurrentControlSet\Services\ps5pwr\Parameters' -ErrorAction SilentlyContinue; if ($vpS -and $null -ne $vpS.ViolaState) { $vpStateNow = [int]$vpS.ViolaState } } catch { }
  if (Test-Path $marker) {
    $mk = @{}; foreach ($ln in (Get-Content $marker -ErrorAction SilentlyContinue)) { if ($ln -match '^\s*([^=]+)=(.*)$') { $mk[$Matches[1].Trim()] = $Matches[2].Trim() } }
    $stage = 0; [void][int]::TryParse([string]$mk['stage'], [ref]$stage)
    $deskNow = @(Get-Process explorer -ErrorAction SilentlyContinue).Count -gt 0

    $reasons = New-Object System.Collections.Generic.List[string]
    if ($hotplugChanged) { $reasons.Add('gpu-realmode') }
    if ($violaStagedCount -gt 0 -and $vpStateNow -ne 1 -and -not (Test-Path $violaRebootFlag)) {
      New-Item -ItemType Directory -Force 'C:\ProgramData\PSWloader' -ErrorAction SilentlyContinue | Out-Null
      Set-Content -LiteralPath $violaRebootFlag -Value (Get-Date).ToString('o') -Encoding ASCII -ErrorAction SilentlyContinue
      $reasons.Add('viola-fw-staged')
    }
    $drvReport = New-Object System.Collections.Generic.List[object]
    foreach ($svc in 'bc250kmd', 'ps5pwr', 'ps5gbe', 'ps5wifi', 'mtkwlex', 'mtkwecx', 'ps5btx') {
      $devs = @(Get-CimInstance Win32_PnPEntity -Filter "Service='$svc'" -ErrorAction SilentlyContinue)
      foreach ($dv in $devs) {
        $ver = (Get-PnpDeviceProperty -InstanceId $dv.PNPDeviceID -KeyName DEVPKEY_Device_DriverVersion -ErrorAction SilentlyContinue).Data
        $cf = (Get-ItemProperty "HKLM:\SYSTEM\CurrentControlSet\Enum\$($dv.PNPDeviceID)" -Name ConfigFlags -ErrorAction SilentlyContinue).ConfigFlags
        $drvReport.Add([ordered]@{ service = $svc; status = $dv.Status; code = [int]$dv.ConfigManagerErrorCode; version = [string]$ver })
        if ([int]$dv.ConfigManagerErrorCode -eq 14) { $reasons.Add("${svc}:need-restart") }
        if ($null -ne $cf -and (([int]$cf) -band 0x20) -ne 0) { $reasons.Add("${svc}:reinstall-flag") }
      }
    }
    $drvSummary = ($drvReport | ForEach-Object { "$($_.service)=$($_.status)(c$($_.code),$($_.version))" }) -join ' '
    L "post-update verify (stage=$stage desktop=$deskNow): $drvSummary | reasons=$($reasons -join ',')"

    if ($reasons.Count -gt 0 -and $stage -lt 2 -and $deskNow) {
      Set-Content $marker "phase=applying`r`nstage=2`r`nstep=Finishing driver setup and restarting once more" -Encoding UTF8
      L "reboot-cover: restart needed ($($reasons -join ', ')) -> one automatic restart (stage $stage->2), loop-guarded"
      Start-Process -FilePath "$env:SystemRoot\System32\shutdown.exe" -ArgumentList '/r', '/t', '6', '/f', '/c', '"PSWloader finishes driver updates"' -WindowStyle Hidden
    } elseif ($reasons.Count -eq 0 -or $deskNow -or $stage -ge 2) {
      try {
        [ordered]@{
          verifiedAt  = (Get-Date).ToString('o')
          stage       = $stage
          needRestart = ($reasons.Count -gt 0)
          reasons     = $reasons.ToArray()
          drivers     = $drvReport.ToArray()
          ok          = (@($drvReport | Where-Object { $_.code -ne 0 }).Count -eq 0)
        } | ConvertTo-Json -Depth 4 | Set-Content -LiteralPath 'C:\PSWSetup\Update\verify-result.json' -Encoding UTF8
      } catch { }
      # v1.2.3: always remove reboot-pending.txt BEFORE running PSWSelfCheck so "Restart pending" clears immediately on reboot
      Remove-Item $marker -Force -ErrorAction SilentlyContinue
      Unregister-ScheduledTask -TaskName 'PSWloader Reboot Cover' -Confirm:$false -ErrorAction SilentlyContinue
      try {
        $chkTask = Get-ScheduledTask -TaskName 'PSWloader Check' -ErrorAction SilentlyContinue
        if ($chkTask) {
          if ([string]$chkTask.State -ne 'Running') { Start-ScheduledTask -TaskName 'PSWloader Check' -ErrorAction SilentlyContinue }
        } else {
          $sc = @("$env:ProgramFiles\PSWloader\PSWSelfCheck.ps1", 'C:\PSWloader\selfcheck\PSWSelfCheck.ps1') | Where-Object { Test-Path -LiteralPath $_ } | Select-Object -First 1
          if ($sc) { & powershell.exe -NoProfile -ExecutionPolicy Bypass -File $sc -ChecksOnly 2>&1 | Out-Null }
        }
      } catch { }
      L "reboot-cover: verification complete (stage=$stage desktop=$deskNow) -> marker removed + cover task unregistered + checks triggered"
    } else {
      L "reboot-cover: waiting for desktop (stage=$stage reasons=$($reasons -join ','))"
    }
  } elseif ($violaStagedCount -gt 0) {
    try {
      $chkTask = Get-ScheduledTask -TaskName 'PSWloader Check' -ErrorAction SilentlyContinue
      if ($chkTask) {
        if ([string]$chkTask.State -ne 'Running') { Start-ScheduledTask -TaskName 'PSWloader Check' -ErrorAction SilentlyContinue }
      } else {
        $sc = @("$env:ProgramFiles\PSWloader\PSWSelfCheck.ps1", 'C:\PSWloader\selfcheck\PSWSelfCheck.ps1') | Where-Object { Test-Path -LiteralPath $_ } | Select-Object -First 1
        if ($sc) { & powershell.exe -NoProfile -ExecutionPolicy Bypass -File $sc -ChecksOnly 2>&1 | Out-Null }
      }
    } catch { }
    if ($vpStateNow -ne 1 -and -not (Test-Path $violaRebootFlag) -and $desk) {
      New-Item -ItemType Directory -Force 'C:\ProgramData\PSWloader' -ErrorAction SilentlyContinue | Out-Null
      Set-Content -LiteralPath $violaRebootFlag -Value (Get-Date).ToString('o') -Encoding ASCII -ErrorAction SilentlyContinue
      L "viola-sync: staged $violaStagedCount file(s), ViolaState=$vpStateNow -> one automatic restart to activate 60-CU Viola firmware"
      Start-Process -FilePath "$env:SystemRoot\System32\shutdown.exe" -ArgumentList '/r', '/t', '6', '/f', '/c', '"PSWloader activates PS5 Pro 60-CU GPU firmware"' -WindowStyle Hidden
    }
  }
} catch { L "ERROR $($_.Exception.Message)"; exit 1 }

# v1.3: sync PS5 Pro native Viola GPU firmware (viola_*.bin dumped by PSWloader.elf to USB PSW\lib\firmware\amdgpu\) into System32\drivers\
try {
  $drvDir = Join-Path $env:SystemRoot 'System32\drivers'
  $vFiles = @('viola_ce.bin','viola_me.bin','viola_mec.bin','viola_mec2.bin','viola_pfp.bin','viola_rlc.bin','viola_sdma.bin','viola_sdma1.bin')
  # v1.3 (30.11.2026): every boot - all 8 files compared by hash with the copy on the stick (also picks up new microcode after a
  # system software update), each one via a temporary file + rename; before only a missing viola_rlc.bin triggered a copy
  foreach ($drv in [System.IO.DriveInfo]::GetDrives()) {
    if (-not $drv.IsReady) { continue }
    $src = Join-Path $drv.RootDirectory.FullName 'PSW\lib\firmware\amdgpu'
    if (@($vFiles | Where-Object { (Test-Path -LiteralPath (Join-Path $src $_)) -and (Get-Item -LiteralPath (Join-Path $src $_)).Length -gt 0 }).Count -ne 8) { continue }
    foreach ($vf in $vFiles) {
      $s = Join-Path $src $vf; $t = Join-Path $drvDir $vf; $h = (Get-FileHash -LiteralPath $s).Hash
      if ((Test-Path -LiteralPath $t) -and (Get-FileHash -LiteralPath $t).Hash -eq $h) { continue }
      try { Copy-Item -LiteralPath $s -Destination "$t.new" -Force -ErrorAction Stop
            if ((Get-FileHash -LiteralPath "$t.new").Hash -ne $h) { throw 'hash' }
            Move-Item -LiteralPath "$t.new" -Destination $t -Force -ErrorAction Stop }
      catch { Remove-Item -LiteralPath "$t.new" -Force -ErrorAction SilentlyContinue }
    }
    break
  }
} catch { }

# v1.3.4: enforce Salina PCIe No-ASPM and disable firmware power saving on MediaTek MT7921/MT7922/MT7925 (Slim/CFI-1200/Pro) matching ps5-linux e59a8838
try {
  $netCls = 'HKLM:\SYSTEM\CurrentControlSet\Control\Class\{4d36e972-e325-11ce-bfc1-08002be10318}'
  Get-ChildItem -LiteralPath $netCls -ErrorAction SilentlyContinue | ForEach-Object {
    $cid = (Get-ItemProperty -LiteralPath $_.PSPath -Name ComponentId -ErrorAction SilentlyContinue).ComponentId
    if ($cid -and ($cid -match 'VEN_14C3&DEV_(7961|7921|7922|7925|0608|0616)')) {
      $noAspm = @{ LowPowerEnable='0'; AutoTxPowerSave='0'; UAPSDSupport='0'; TxKeepL0='1'; DeInitLP='1'; PMEnable='0'; EnablePcieSwitch='0'; ConnIdleTimeForL1='0'; FwStallRecovery='1'; '*WakeOnMagicPacket'='0'; WakeOnPattern='0' }
      foreach ($kv in $noAspm.GetEnumerator()) {
        $cur = (Get-ItemProperty -LiteralPath $_.PSPath -Name $kv.Key -ErrorAction SilentlyContinue).($kv.Key)
        if ("$cur" -ne $kv.Value) {
          New-ItemProperty -LiteralPath $_.PSPath -Name $kv.Key -Value $kv.Value -PropertyType String -Force -ErrorAction SilentlyContinue | Out-Null
        }
      }
      $pnpCur = (Get-ItemProperty -LiteralPath $_.PSPath -Name PnPCapabilities -ErrorAction SilentlyContinue).PnPCapabilities
      if ($null -eq $pnpCur -or [int]$pnpCur -ne 24) {
        New-ItemProperty -LiteralPath $_.PSPath -Name PnPCapabilities -Value 24 -PropertyType DWord -Force -ErrorAction SilentlyContinue | Out-Null
      }
    }
  }
} catch { }

# v1.4.1 / v1.4.3: post-boot MediaTek Wi-Fi deferred-start unlock (MtkWifiAllowStart=1) + one-shot Code 10 recovery guard
# for all PS5 Wi-Fi adapters (MediaTek MT7961/MT7922/MT7925 on Fat C/Slim/Pro and IW620 on Fat A/B).
try {
  $nvBase = [Microsoft.Win32.Registry]::LocalMachine.OpenSubKey('SYSTEM\CurrentControlSet\Services\ps5nvmsi\Parameters', $true)
  if ($nvBase) {
    $nvVol = $nvBase.CreateSubKey('Volatile', $true, [Microsoft.Win32.RegistryOptions]::Volatile)
    if ($nvVol) {
      $nvVol.SetValue('MtkWifiAllowStart', 1, [Microsoft.Win32.RegistryValueKind]::DWord)
      $nvVol.Close()
    }
    $nvBase.Close()
  }
  if (Test-Path -LiteralPath 'C:\ps5-work\ps5-wifiguard.exe') {
    $mtkPend = @(Get-PnpDevice -PresentOnly -ErrorAction SilentlyContinue | Where-Object {
      $_.Status -ne 'OK' -and $_.InstanceId -match '^PCI\\VEN_14C3&DEV_(7961|7921|7922|7925|0608|0616)'
    })
    if ($mtkPend.Count -gt 0) {
      & 'C:\ps5-work\ps5-wifiguard.exe' --once *>$null
      L "wifiguard-postboot: triggered --once for $($mtkPend.Count) deferred/disabled MediaTek Wi-Fi adapter(s)"
    }
  }
  $wfHealKey = 'HKLM:\SOFTWARE\PSWloader\PendingWifiHeal'
  $bootId = (Get-CimInstance Win32_OperatingSystem -ErrorAction SilentlyContinue).LastBootUpTime
  $bootTag = if ($bootId) { $bootId.ToString('yyyyMMddHHmmss') } else { 'boot' }
  $prevTag = [string](Get-ItemProperty -LiteralPath $wfHealKey -Name BootTag -ErrorAction SilentlyContinue).BootTag
  if ($prevTag -ne $bootTag) {
    $badWifi = @(Get-PnpDevice -PresentOnly -ErrorAction SilentlyContinue | Where-Object {
      $_.Status -ne 'OK' -and ($_.InstanceId -match '^PCI\\VEN_14C3&DEV_(7961|7921|7922|7925|0608|0616)' -or $_.Service -in @('mtkwlex', 'mtkwecx', 'ps5wifi'))
    })
    foreach ($wd in $badWifi) {
      $pc = (Get-PnpDeviceProperty -InstanceId $wd.InstanceId -KeyName DEVPKEY_Device_ProblemCode -ErrorAction SilentlyContinue).Data
      if ($null -ne $pc -and [int]$pc -eq 10) {
        if (-not (Test-Path -LiteralPath $wfHealKey)) { New-Item -Path $wfHealKey -Force -ErrorAction SilentlyContinue | Out-Null }
        Set-ItemProperty -LiteralPath $wfHealKey -Name BootTag -Value $bootTag -Type String -Force -ErrorAction SilentlyContinue
        & pnputil.exe /restart-device "$($wd.InstanceId)" *>$null
        Start-Sleep -Seconds 3
        $afterW = Get-PnpDevice -InstanceId $wd.InstanceId -ErrorAction SilentlyContinue
        L "wifi-heal: restarted $($wd.InstanceId) after Code 10 -> status=$(if ($afterW) { $afterW.Status } else { 'unknown' })"
      }
    }
  }
} catch { }

# v1.4.13: auto-heal disabled bthserv on consoles with ps5btx (e.g. debloated Windows images)
try {
  if (Test-Path -LiteralPath 'HKLM:\SYSTEM\CurrentControlSet\Services\ps5btx') {
    $bthS = Get-Service -Name 'bthserv' -ErrorAction SilentlyContinue
    if ($bthS -and $bthS.StartType -eq 'Disabled') {
      Set-Service -Name 'bthserv' -StartupType Automatic -ErrorAction SilentlyContinue
      Start-Service -Name 'bthserv' -ErrorAction SilentlyContinue
      L 'bthserv-heal: re-enabled disabled Bluetooth Support Service (bthserv -> Automatic)'
    }
  }
} catch { }

# v1.3.4: sync GameOS Bluetooth pairings (DualSense / headsets) handoff into Windows BTHPORT registry
try {
  $btSync = 'C:\ps5-work\PSWBluetoothSync.ps1'
  if (Test-Path -LiteralPath $btSync) { & $btSync *>$null }
} catch { }

# v1.3.4: sync Windows system clock from read-only PS5 hardware RTC (ps5pwr) at boot when offline (no active NTP sync)
try {
  $upMs = [Environment]::TickCount
  if ($upMs -ge 0 -and $upMs -lt 180000) {
    $pp = Get-ItemProperty 'HKLM:\SYSTEM\CurrentControlSet\Services\ps5pwr\Parameters' -ErrorAction SilentlyContinue
    if ($pp -and [int]$pp.RtcValid -eq 1 -and [int64]$pp.RtcUtcEpoch -ge 1704067200 -and [int64]$pp.RtcUtcEpoch -le 2524608000) {
      $rtcUtc = [DateTimeOffset]::FromUnixTimeSeconds([int64]$pp.RtcUtcEpoch).UtcDateTime
      $driftSec = [math]::Abs(([DateTime]::UtcNow - $rtcUtc).TotalSeconds)
      if ($driftSec -gt 60 -and $driftSec -lt 315360000) {
        $w32src = ((& w32tm.exe /query /source 2>$null) -join ' ').Trim()
        if (-not $w32src -or ($w32src -notmatch '(\.|,0x)')) {
          Set-Date -Date ($rtcUtc.ToLocalTime()) -ErrorAction SilentlyContinue | Out-Null
        }
      }
    }
  }
} catch { }

# v1.3 (#108): publish world-readable security status cache for non-elevated PSWloader Dashboard
try {
  $sb = $false; try { $sb = [bool](Confirm-SecureBootUEFI) } catch { }
  $ts = $false; try { $ts = ((Get-ItemProperty 'HKLM:\SYSTEM\CurrentControlSet\Control' -Name SystemStartOptions -ErrorAction SilentlyContinue).SystemStartOptions -match 'TESTSIGNING') } catch { }
  $cksLicVal = -1
  try {
    if (-not ('PswPostbootNative.Slc' -as [type])) {
      Add-Type -Namespace PswPostbootNative -Name Slc -MemberDefinition '[DllImport("Slc.dll", CharSet = CharSet.Unicode)] public static extern int SLGetWindowsInformationDWORD(string pwszValueName, out uint pdwValue);' -ErrorAction Stop
    }
    [uint32]$cksOutVal = 0
    $hr = [PswPostbootNative.Slc]::SLGetWindowsInformationDWORD('CodeIntegrity-AllowConfigurablePolicy-CustomKernelSigners', [ref]$cksOutVal)
    $cksLicVal = if ($hr -eq 0) { [int]$cksOutVal } else { 0 }
  } catch { }
  $cksLockVal = -1
  try {
    $lv = (Get-ItemProperty 'HKLM:\SYSTEM\CurrentControlSet\Control\CI\Protected' -Name CustomKernelSignerLockedEnabled -ErrorAction Stop).CustomKernelSignerLockedEnabled
    if ($null -ne $lv) { $cksLockVal = [int]$lv }
  } catch { }
  $cksOk = $false; $cksName = 'Not installed'; $cksAuth = $false; $cksEnf = $false; $cksReason = 'CKS 2026 policy not installed'; $epPolActive = $false
  try {
    $ci = CiTool.exe --list-policies -json 2>$null | ConvertFrom-Json
    $cp = $ci.Policies | Where-Object { $_.FriendlyName -like '*PS5-CKS*' } | Select-Object -First 1
    $epPol = $ci.Policies | Where-Object { $_.PolicyID -eq '60fd87f8-4593-44a0-91b0-2e0da022f248' -and $_.IsEnforced } | Select-Object -First 1
    $epPolActive = [bool]$epPol
    if ($cp) {
      $cksName = [string]$cp.FriendlyName
      $cksAuth = [bool]$cp.IsAuthorized
      $cksEnf  = [bool]$cp.IsEnforced
      $cksOk   = [bool]($cp.IsSignedPolicy -and $cp.IsEnforced -and $cp.IsAuthorized -and ($cksLockVal -eq 1))
      $cksReason = if ($cksOk) { "$cksName active (signed, authorized & enforced)" }
                   elseif ($cksLicVal -eq 0) { "$cksName not authorized (CustomKernelSigners=0 - update Windows to April 2026+ 26100.8328+ / Pro+)" }
                   elseif ($cksLockVal -ne 1) { "Compatibility mode (Test Signing ON) - CustomKernelSignerLockedEnabled=$cksLockVal (PSWloader USB -> Tools -> Activate Secure Boot + CKS enables CKS without losing files)" }
                   elseif ($epPolActive -and -not $ts) { "Blocked by enforced Microsoft Endpoint Security Policy ({60fd87f8}, ver $($epPol.VersionString)) - use Troubleshoot compat mode" }
                   else { "$cksName not enforced (IsAuthorized=$cksAuth, IsEnforced=$cksEnf)" }
    } elseif ($epPolActive -and ($cksLockVal -eq 1) -and -not $ts) {
      $cksReason = "Blocked by enforced Microsoft Endpoint Security Policy ({60fd87f8}, ver $($epPol.VersionString))"
    } elseif ($cksLicVal -eq 0 -and $ts) {
      $cksReason = 'Compatibility mode (Test Signing ON) - Windows CustomKernelSigners=0 (needs April 2026+ update / Pro+)'
    } elseif ($cksLicVal -eq 1 -and $cksLockVal -ne 1 -and $ts) {
      $cksReason = "Compatibility mode (Test Signing ON) - CustomKernelSignerLockedEnabled=$cksLockVal (PSWloader USB -> Tools -> Activate Secure Boot + CKS enables CKS without losing files)"
    }
  } catch { }
  New-Item -ItemType Directory -Force 'C:\ProgramData\PSWloader' | Out-Null
  [ordered]@{
    SecureBoot               = $sb
    TestSigning              = $ts
    CksLicensed              = ($cksLicVal -eq 1)
    CksLicenseValue          = $cksLicVal
    CksLockedEnabled         = $cksLockVal
    CksActive                = $cksOk
    CksAuthorized            = $cksAuth
    CksEnforced              = $cksEnf
    EndpointSecurityEnforced = $epPolActive
    CksName                  = $cksName
    CksReason                = $cksReason
    Updated                  = (Get-Date).ToString('s')
  } | ConvertTo-Json -Compress | Set-Content -LiteralPath 'C:\ProgramData\PSWloader\security-status.json' -Encoding UTF8
} catch { }

# v1.4: protect USB boot-critical services from PnP StartOverride demotion on non-NVMe (USB SSD) boot disks
try {
  $bootBusPb = try { [string](Get-Partition -DriveLetter $env:SystemDrive[0] -ErrorAction Stop | Get-Disk -ErrorAction Stop).BusType } catch { '' }
  if ($bootBusPb -and $bootBusPb -ne 'NVMe') {
    $csPb = 'HKLM:\SYSTEM\CurrentControlSet'
    $ctlPb = "$csPb\Control"
    $curBdfPb = 0; try { $curBdfPb = [int](Get-ItemProperty -LiteralPath $ctlPb -Name 'BootDriverFlags' -ErrorAction Stop).BootDriverFlags } catch { $curBdfPb = 0 }
    if (($curBdfPb -band 0x14) -ne 0x14) {
      New-ItemProperty -LiteralPath $ctlPb -Name 'BootDriverFlags' -Value ($curBdfPb -bor 0x14) -PropertyType DWord -Force | Out-Null
    }
    foreach ($usvc in 'USBXHCI', 'UCX01000', 'USBHUB3', 'USBSTOR', 'UASPStor') {
      $uk = "$csPb\Services\$usvc"
      if (Test-Path -LiteralPath $uk) {
        $uov = "$uk\StartOverride"
        if (Test-Path -LiteralPath $uov) { Remove-Item -LiteralPath $uov -Recurse -Force -ErrorAction SilentlyContinue }
        New-ItemProperty -LiteralPath $uk -Name 'Start' -Value 0 -PropertyType DWord -Force | Out-Null
        New-ItemProperty -LiteralPath $uk -Name 'BootFlags' -Value 0x14 -PropertyType DWord -Force | Out-Null
      }
    }
  }
} catch { }

# v1.3/v1.4: clear install-time fast-restart flag (\PSWloader\installing.flag) on the booted OS disk's own ESP only AFTER OOBE & Setup have completely finished (via Volume GUID so Explorer shows no Local Disk S: popup)
try {
  $stp = Get-ItemProperty 'HKLM:\SYSTEM\Setup' -ErrorAction SilentlyContinue
  if ($stp -and [int]$stp.SystemSetupInProgress -eq 0 -and [int]$stp.OOBEInProgress -eq 0) {
    $sysPartPb = Get-Partition -DriveLetter $env:SystemDrive[0] -ErrorAction SilentlyContinue
    $sysDiskNum = if ($sysPartPb) { $sysPartPb.DiskNumber } else { $null }
    $espRoots = @()
    foreach ($ep in @(Get-Partition -ErrorAction SilentlyContinue | Where-Object { ($null -eq $sysDiskNum -or $_.DiskNumber -eq $sysDiskNum) -and ([string]$_.GptType -eq '{c12a7328-f81f-11d2-ba4b-00a0c93ec93b}' -or $_.IsSystem) })) {
      $vg = ($ep.AccessPaths | Where-Object { $_ -like '\\?\Volume{*' } | Select-Object -First 1)
      if ($vg) { $vgr = $vg.TrimEnd('\'); if (Test-Path -LiteralPath "$vgr\") { $espRoots += $vgr } }
    }
    if ($espRoots.Count -gt 0) {
      foreach ($er in $espRoots) {
        foreach ($sf in @('installing.flag', 'stage2-done.flag', 'stage2-cks-try.flag', 'stage2-1cpu-tries.txt')) {
          $sfp = "$er\PSWloader\$sf"
          if (Test-Path -LiteralPath $sfp) { Remove-Item -LiteralPath $sfp -Force -ErrorAction SilentlyContinue }
        }
      }
    } else {
      & mountvol.exe S: /S 2>&1 | Out-Null
      foreach ($sf in @('installing.flag', 'stage2-done.flag', 'stage2-cks-try.flag', 'stage2-1cpu-tries.txt')) {
        $sfp = "S:\PSWloader\$sf"
        if (Test-Path -LiteralPath $sfp) { Remove-Item -LiteralPath $sfp -Force -ErrorAction SilentlyContinue }
      }
      & mountvol.exe S: /D 2>&1 | Out-Null
    }
    # v1.4.13: hide any exposed EFI System Partition drive letter on OS/fixed disks (never unmount a USB installer stick)
    $osDiskHb = try { (Get-Partition -DriveLetter $env:SystemDrive[0] -ErrorAction Stop).DiskNumber } catch { -1 }
    foreach ($epH in @(Get-Partition -ErrorAction SilentlyContinue | Where-Object { [string]$_.GptType -eq '{c12a7328-f81f-11d2-ba4b-00a0c93ec93b}' -and $_.DriveLetter })) {
      $dlH = "$($epH.DriveLetter):"
      $isSafeEsp = ($epH.DiskNumber -eq $osDiskHb) -or (
        (Test-Path -LiteralPath "$dlH\EFI\Microsoft\Boot\bootmgfw.efi") -and
        -not (Test-Path -LiteralPath "$dlH\PSW\PSWSetup.ps1") -and
        -not (Test-Path -LiteralPath "$dlH\sources\install.wim") -and
        -not (Test-Path -LiteralPath "$dlH\sources\install.esd")
      )
      if (-not $isSafeEsp) { continue }
      try {
        Remove-PartitionAccessPath -DiskNumber $epH.DiskNumber -PartitionNumber $epH.PartitionNumber -AccessPath "$dlH\" -ErrorAction Stop
      } catch {
        & mountvol.exe $dlH /D 2>&1 | Out-Null
      }
      L "esp-hide: removed exposed EFI System Partition drive letter $dlH"
    }
  }
} catch { }

# v1.3: detect wedged IW620 Wi-Fi firmware (0x2003 after warm reboot/update) and notify user that a cold boot is required
try {
  $wp = Get-ItemProperty 'HKLM:\SYSTEM\CurrentControlSet\Services\ps5wifi\Parameters' -ErrorAction SilentlyContinue
  if ($wp -and $wp.Stage -eq 5 -and $wp.LastErr -eq 8195 -and $wp.HwSpecRecovery -eq 0) {
    $dlg = 'C:\ProgramData\PSWloader\updater\PSWDialog.ps1'
    if (Test-Path -LiteralPath $dlg) {
      $spec = Join-Path $env:TEMP 'psw-wifi-coldboot.txt'
      @(
        'PSWloader v1.4.3 - Wi-Fi Cold Restart Required'
        'Wi-Fi requires a full cold restart'
        'OK'
        ''
        'The PS5 Wi-Fi 6 chip (IW620) did not respond after the warm restart (error 0x2003, no Wi-Fi networks visible). Because the IW620 hardware has no PCIe reset, please shut down Windows completely and start again via PSWloader in GameOS to restore Wi-Fi.'
      ) -join "`n" | Set-Content -LiteralPath $spec -Encoding UTF8
      Start-Process powershell.exe -ArgumentList "-NoProfile -ExecutionPolicy Bypass -WindowStyle Hidden -File `"$dlg`" -Spec `"$spec`"" -WindowStyle Hidden
    }
  }
} catch { }
