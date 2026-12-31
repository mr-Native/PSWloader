# psw-specialize.ps1 v1.8 (PSWloader v1.2; v1.8: USB 3 host controllers with several MSI messages -> one message on CPU 0; v1.7: privacy pages of Setup skipped, every choice "No"; v1.6: SCSIAdapter class filter off on a USB Windows; v1.5: NVMe protection for every NVMe in the M.2 slot) - called by psw-specialize.cmd in the specialize pass of Windows Setup, before
# the Windows setup screens. Every step logs to %WINDIR%\Setup\Scripts\psw-specialize.log and nothing may wait for input:
#   1. Boot files on the Windows disk itself + BCD testsigning. Windows Setup can put boot files on the EFI partition of
#      ANOTHER disk and create none on the target. Only run bcdboot if the Windows disk has no BCD pointing at this Windows
#      (never wipe a working BCD); always enforce testsigning, disabledynamictick and bootstatuspolicy on {default},
#      {current} and {bootloadersettings} so OOBE Windows Update reboots keep test mode active and never hit 0x7B.
#   2. Clock: if the console clock is earlier than the PSWloader certificate start date, advance it so signatures verify.
#   3. The public PSWloader certificate in LocalMachine Root + TrustedPublisher (via certutil, works under SYSTEM).
#   4. USB selective suspend and USB 3 link power management off (prevents 0x144 on USB SSDs during Setup).
#   5. Protect PS5 boot storage filters before OOBE Windows Updates: exclude driver updates via Windows Update policy,
#      clear StartOverride on stornvme/ps5nvmsi/ps5m2flt, and mirror ps5nvmsi + MSI limit 1 onto the internal NVMe instance.
#   6. Network drivers ps5gbe (Ethernet) + ps5wifi (Wi-Fi 6) with pnputil, at most 120 s each; a hanging install is ended, Setup goes on.
#   7. Enable OOBE BypassNRO so users can optionally complete Setup offline (local account) even without network.
#   8. (v1.7) Privacy pages of the Windows setup screens skipped, every choice "No": optional diagnostic data
#      off (required only), location off, Find my device off, tailored experiences, advertising ID, inking & typing and online
#      speech recognition off. Location and Find my device stay changeable in Settings; the rest are policies.
param([string]$Payload = "$env:SystemDrive\PSWSetup\payload")
$ErrorActionPreference = 'Continue'
$log = "$env:WINDIR\Setup\Scripts\psw-specialize.log"
function L($m) { Write-Output ("ps1 " + (Get-Date -Format 'yyyy-MM-dd HH:mm:ss') + " " + $m) }
L "v1.6 start, payload $Payload"
$espType = '{c12a7328-f81f-11d2-ba4b-00a0c93ec93b}'

function Set-PswBcdFlags([string]$StorePath) {
  $base = if ($StorePath) { @('/store', $StorePath) } else { @() }
  $target = if ($StorePath) { '{default}' } else { '{current}' }
  $label = if ($StorePath) { "store $StorePath" } else { 'current' }
  foreach ($pair in @(
      @($target, 'disabledynamictick', 'yes'),
      @($target, 'bootstatuspolicy', 'IgnoreAllFailures')
    )) {
    $o = (& bcdedit @base /set $pair[0] $pair[1] $pair[2] 2>&1) -join ' | '
    L "bcdedit ($label) $($pair[0]) $($pair[1])=$($pair[2]) exit $LASTEXITCODE ($o)"
  }
}

# 0. Windows 11 LTSC / Enterprise: keep VBS/HVCI disabled so PS5 storage & GPU drivers load reliably
try {
  $dg = 'HKLM:\SYSTEM\CurrentControlSet\Control\DeviceGuard'
  $hv = "$dg\Scenarios\HypervisorEnforcedCodeIntegrity"
  if (-not (Test-Path $dg)) { New-Item -Path $dg -Force | Out-Null }
  if (-not (Test-Path $hv)) { New-Item -Path $hv -Force | Out-Null }
  Set-ItemProperty -Path $dg -Name 'EnableVirtualizationBasedSecurity' -Value 0 -Type DWord -Force -ErrorAction SilentlyContinue
  Set-ItemProperty -Path $hv -Name 'Enabled' -Value 0 -Type DWord -Force -ErrorAction SilentlyContinue
  L 'DeviceGuard VBS/HVCI disabled for PS5 driver compatibility (LTSC/Enterprise)'
} catch { L ("DeviceGuard disable error: " + $_.Exception.Message) }

# 1. boot files on the Windows disk + BCD testsigning
try {
  $sysLetter = $env:SystemDrive.TrimEnd(':')
  $sysPart = Get-Partition -DriveLetter $sysLetter -ErrorAction Stop
  $own = Get-Partition -DiskNumber $sysPart.DiskNumber | Where-Object { $_.GptType -eq $espType } | Select-Object -First 1
  if (-not $own) {
    $dn = $sysPart.DiskNumber
    $dp = Join-Path $env:TEMP 'psw-esp.txt'
    $diskObj = Get-Disk -Number $dn -ErrorAction SilentlyContinue
    if ($diskObj -and $diskObj.PartitionStyle -ne 'GPT') {
      L "disk $dn is $($diskObj.PartitionStyle) (not GPT) - cannot create EFI partition cleanly"
    }
    $freeMB = if ($diskObj) { [int][math]::Floor($diskObj.LargestFreeExtent / 1MB) } else { 0 }
    if ($freeMB -lt 260) {
      Set-Content -Path $dp -Encoding ascii -Value @("select volume $sysLetter", 'shrink desired=300 minimum=150')
      $so = (& diskpart /s $dp 2>&1) -join ' | '; L "shrink ${sysLetter}: (free=${freeMB}MB) diskpart: $so"
      $diskObj = Get-Disk -Number $dn -ErrorAction SilentlyContinue
      $freeMB = if ($diskObj) { [int][math]::Floor($diskObj.LargestFreeExtent / 1MB) } else { 0 }
      if ($freeMB -lt 200) {
        try {
          $sup = Get-PartitionSupportedSize -DiskNumber $dn -PartitionNumber $sysPart.PartitionNumber -ErrorAction Stop
          $wantSz = $sysPart.Size - 300MB
          if ($wantSz -lt $sup.SizeMin) { $wantSz = $sysPart.Size - 200MB }
          if ($wantSz -ge $sup.SizeMin -and $wantSz -lt $sysPart.Size) {
            Resize-Partition -DiskNumber $dn -PartitionNumber $sysPart.PartitionNumber -Size $wantSz -ErrorAction Stop
            L "Resize-Partition disk $dn part $($sysPart.PartitionNumber) shrunk to $([math]::Round($wantSz/1GB, 2)) GB"
          }
        } catch { L ("Resize-Partition fallback failed: " + $_.Exception.Message) }
      }
    }
    # Method A: standard diskpart create partition efi (internal NVMe / fixed disks)
    Set-Content -Path $dp -Encoding ascii -Value @("select disk $dn", 'create partition efi size=300', 'format quick fs=fat32 label=System')
    $o = (& diskpart /s $dp 2>&1) -join ' | '; L "no EFI partition on disk $dn - diskpart efi: $o"
    $own = Get-Partition -DiskNumber $dn -ErrorAction SilentlyContinue | Where-Object { $_.GptType -eq $espType } | Select-Object -First 1
    # Method B: Storage PowerShell New-Partition -GptType (handles USB SSDs where diskpart efi refuses removable media)
    if (-not $own) {
      try {
        $np = New-Partition -DiskNumber $dn -Size 300MB -GptType $espType -ErrorAction Stop
        Format-Volume -Partition $np -FileSystem FAT32 -NewFileSystemLabel 'System' -Confirm:$false -ErrorAction SilentlyContinue | Out-Null
        L "New-Partition ESP created on disk $dn part $($np.PartitionNumber)"
      } catch { L ("New-Partition ESP fallback: " + $_.Exception.Message) }
      $own = Get-Partition -DiskNumber $dn -ErrorAction SilentlyContinue | Where-Object { $_.GptType -eq $espType } | Select-Object -First 1
    }
    # Method C: create primary partition + override GPT type GUID to EFI System Partition (generic USB SSD / Samsung PSSD T7 fix)
    if (-not $own) {
      $beforeP = @(Get-Partition -DiskNumber $dn -ErrorAction SilentlyContinue | ForEach-Object PartitionNumber)
      Set-Content -Path $dp -Encoding ascii -Value @("select disk $dn", 'create partition primary size=300', 'format quick fs=fat32 label=System')
      $o1 = (& diskpart /s $dp 2>&1) -join ' | '; L "ESP fallback primary create on disk ${dn}: $o1"
      $candP = Get-Partition -DiskNumber $dn -ErrorAction SilentlyContinue | Where-Object { $_.PartitionNumber -notin $beforeP } | Sort-Object Offset -Descending | Select-Object -First 1
      if (-not $candP) {
        Set-Content -Path $dp -Encoding ascii -Value @("select disk $dn", 'create partition primary', 'format quick fs=fat32 label=System')
        $o2 = (& diskpart /s $dp 2>&1) -join ' | '; L "ESP fallback primary max-free on disk ${dn}: $o2"
        $candP = Get-Partition -DiskNumber $dn -ErrorAction SilentlyContinue | Where-Object { $_.PartitionNumber -notin $beforeP } | Sort-Object Offset -Descending | Select-Object -First 1
      }
      if ($candP) {
        try { Set-Partition -DiskNumber $dn -PartitionNumber $candP.PartitionNumber -GptType $espType -ErrorAction Stop; L "Set-Partition GptType=ESP ok on disk $dn part $($candP.PartitionNumber)" }
        catch {
          Set-Content -Path $dp -Encoding ascii -Value @("select disk $dn", "select partition $($candP.PartitionNumber)", 'set id=c12a7328-f81f-11d2-ba4b-00a0c93ec93b override', 'gpt attributes=0x8000000000000000')
          $o3 = (& diskpart /s $dp 2>&1) -join ' | '; L "diskpart set id ESP override disk $dn part $($candP.PartitionNumber): $o3"
        }
        $own = Get-Partition -DiskNumber $dn -ErrorAction SilentlyContinue | Where-Object { $_.GptType -eq $espType } | Select-Object -First 1
        if (-not $own) {
          $candP = Get-Partition -DiskNumber $dn -PartitionNumber $candP.PartitionNumber -ErrorAction SilentlyContinue
          if ($candP) {
            try { $vol = Get-Volume -Partition $candP -ErrorAction SilentlyContinue; if (-not $vol -or $vol.FileSystem -ne 'FAT32') { Format-Volume -Partition $candP -FileSystem FAT32 -NewFileSystemLabel 'System' -Confirm:$false -ErrorAction SilentlyContinue | Out-Null } } catch { }
            $own = $candP
            L "using FAT32 primary boot partition on disk $dn part $($candP.PartitionNumber) as fallback ESP"
          }
        }
      }
    }
    Remove-Item $dp -ErrorAction SilentlyContinue
  }
  if ($own) {
    $addedLetter = $false
    if (-not $own.DriveLetter) {
      Add-PartitionAccessPath -InputObject $own -AssignDriveLetter -ErrorAction SilentlyContinue
      $own = Get-Partition -DiskNumber $own.DiskNumber -PartitionNumber $own.PartitionNumber
      if ($own.DriveLetter) { $addedLetter = $true }
    }
    if ($own.DriveLetter) {
      $ownBcd = "$($own.DriveLetter):\EFI\Microsoft\Boot\BCD"
      $needBcdboot = $true
      if (Test-Path -LiteralPath $ownBcd) {
        $curEnum = (& bcdedit /store $ownBcd /enum '{default}' 2>&1) -join "`n"
        if ($LASTEXITCODE -eq 0 -and $curEnum -match "(?im)\bpartition=$([regex]::Escape($sysLetter)):") {
          $needBcdboot = $false
          L "disk $($own.DiskNumber) EFI partition $($own.DriveLetter): already has a BCD for $sysLetter`: - skipping bcdboot"
        }
      }
      if ($needBcdboot) {
        $o = (& bcdboot "$env:SystemDrive\Windows" /s "$($own.DriveLetter):" /f UEFI 2>&1) -join ' | '
        L "bcdboot to disk $($own.DiskNumber) EFI partition $($own.DriveLetter): exit $LASTEXITCODE ($o)"
      }
      if (Test-Path -LiteralPath $ownBcd) { Set-PswBcdFlags $ownBcd }
      # PSWloader v1.3 (#108): check Windows CustomKernelSigners license before activating CKS .cip on target ESP
      $cksSrcDir = Join-Path $Payload 'cks'
      if (Test-Path -LiteralPath $cksSrcDir) {
        $espCi = "$($own.DriveLetter):\EFI\Microsoft\Boot\CiPolicies\Active"
        $espVerDir = "$($own.DriveLetter):\PSWloader"
        $espPend = "$espVerDir\cks-pending"
        New-Item -ItemType Directory -Force $espVerDir | Out-Null
        Remove-Item -LiteralPath (Join-Path $espVerDir 'stage2-cks-try.flag') -Force -ErrorAction SilentlyContinue
        Set-Content -LiteralPath (Join-Path $espVerDir 'version.txt') -Value 'v1.4.3' -Encoding ASCII -NoNewline
        $cksLicVal = -1
        try {
          if (-not ('PswSpecNative.Slc' -as [type])) {
            Add-Type -Namespace PswSpecNative -Name Slc -MemberDefinition '[DllImport("Slc.dll", CharSet = CharSet.Unicode)] public static extern int SLGetWindowsInformationDWORD(string pwszValueName, out uint pdwValue);' -ErrorAction Stop
          }
          [uint32]$cksOutVal = 0
          $hr = [PswSpecNative.Slc]::SLGetWindowsInformationDWORD('CodeIntegrity-AllowConfigurablePolicy-CustomKernelSigners', [ref]$cksOutVal)
          $cksLicVal = if ($hr -eq 0) { [int]$cksOutVal } else { 0 }
        } catch { }
        $sbOn = $false
        try { $sbOn = [bool](Confirm-SecureBootUEFI -ErrorAction Stop) } catch { $sbOn = $false }
        $cksLockVal = -1
        try {
          $lp = Get-ItemProperty -LiteralPath 'HKLM:\SYSTEM\CurrentControlSet\Control\CI\Protected' -Name 'CustomKernelSignerLockedEnabled' -ErrorAction Stop
          $cksLockVal = [int]$lp.CustomKernelSignerLockedEnabled
        } catch { }
        $cvSpec = Get-ItemProperty 'HKLM:\SOFTWARE\Microsoft\Windows NT\CurrentVersion' -ErrorAction SilentlyContinue
        $edSpec = if ($cvSpec) { [string]$cvSpec.EditionID } else { '' }
        $bldSpec = if ($cvSpec) { "$($cvSpec.CurrentBuild).$($cvSpec.UBR)" } else { 'unknown' }
        if ($cksLicVal -eq 0 -or ($edSpec -match '^Core')) {
          $whyCks = "Windows $edSpec build $bldSpec reports CustomKernelSigners=$cksLicVal (requires Win 11 Pro/Ent/Edu April 2026+ KB5083631 / 26100.8328+)"
          New-Item -ItemType Directory -Force $espPend | Out-Null
          Get-ChildItem -LiteralPath $espCi -Filter '*.cip' -Force -ErrorAction SilentlyContinue | Remove-Item -Force -ErrorAction SilentlyContinue
          foreach ($cip in (Get-ChildItem -LiteralPath $cksSrcDir -Filter '*.cip' -ErrorAction SilentlyContinue | Where-Object { -not $_.Name.StartsWith('._') })) {
            Copy-Item -LiteralPath $cip.FullName -Destination (Join-Path $espPend $cip.Name) -Force
          }
          Set-Content -LiteralPath (Join-Path $espVerDir 'cks-deferred.txt') -Value $whyCks -Encoding ASCII
          L "v1.3 CKS deferred to $espPend (compat boot avoids 0xc0000428): $whyCks"
        } elseif ((-not $sbOn) -and ($cksLockVal -eq 0)) {
          $whyCks = "Windows $edSpec build $bldSpec booted Stage 2 without Secure Boot and locked CustomKernelSignerLockedEnabled=0 (deferring .cip cleanly to avoid 0xc0000428)"
          New-Item -ItemType Directory -Force $espPend | Out-Null
          Get-ChildItem -LiteralPath $espCi -Filter '*.cip' -Force -ErrorAction SilentlyContinue | Remove-Item -Force -ErrorAction SilentlyContinue
          foreach ($cip in (Get-ChildItem -LiteralPath $cksSrcDir -Filter '*.cip' -ErrorAction SilentlyContinue | Where-Object { -not $_.Name.StartsWith('._') })) {
            Copy-Item -LiteralPath $cip.FullName -Destination (Join-Path $espPend $cip.Name) -Force
          }
          Set-Content -LiteralPath (Join-Path $espVerDir 'cks-deferred.txt') -Value $whyCks -Encoding ASCII
          L "v1.3 CKS deferred to $espPend ($whyCks)"
        } else {
          New-Item -ItemType Directory -Force $espCi | Out-Null
          Get-ChildItem -LiteralPath $espCi -Filter '._*.cip' -Force -ErrorAction SilentlyContinue | Remove-Item -Force -ErrorAction SilentlyContinue
          foreach ($cip in (Get-ChildItem -LiteralPath $cksSrcDir -Filter '*.cip' -ErrorAction SilentlyContinue | Where-Object { -not $_.Name.StartsWith('._') })) {
            Copy-Item -LiteralPath $cip.FullName -Destination (Join-Path $espCi $cip.Name) -Force
            L "v1.3 CKS policy deployed to $espCi\$($cip.Name) (CustomKernelSigners=$cksLicVal, CksLocked=$cksLockVal, SecureBoot=$sbOn, $edSpec $bldSpec)"
          }
          Remove-Item -LiteralPath (Join-Path $espVerDir 'cks-deferred.txt') -Force -ErrorAction SilentlyContinue
          if (-not $sbOn) {
            if (Test-Path -LiteralPath $ownBcd) {
              & bcdedit /store $ownBcd /deletevalue '{default}' testsigning 2>&1 | Out-Null
              & bcdedit /store $ownBcd /deletevalue '{bootloadersettings}' testsigning 2>&1 | Out-Null
              $oTs = (& bcdedit /store $ownBcd /set '{default}' testsigning off 2>&1) -join ' | '
              L "v1.3 cleared BCD element 16000049 in $ownBcd for Secure Boot transition (exit $LASTEXITCODE : $oTs)"
            }
            & bcdedit /deletevalue '{current}' testsigning 2>&1 | Out-Null
            & bcdedit /deletevalue '{bootloadersettings}' testsigning 2>&1 | Out-Null
            $oCurTs = (& bcdedit /set '{current}' testsigning off 2>&1) -join ' | '
            L "v1.3 cleared current BCD testsigning for Secure Boot transition (exit $LASTEXITCODE : $oCurTs)"
          }
        }
        # Cache console-extracted \PS5WIFIFW.BIN into System32\drivers\ps5wifi_fw.bin so Wi-Fi works after warm reboots too!
        $wifiFwDst = "$env:SystemRoot\System32\drivers\ps5wifi_fw.bin"
        if (-not (Test-Path -LiteralPath $wifiFwDst)) {
          $wifiCand = @("$($own.DriveLetter):\PS5WIFIFW.BIN") + @(Get-PSDrive -PSProvider FileSystem -ErrorAction SilentlyContinue | ForEach-Object { Join-Path $_.Root 'PS5WIFIFW.BIN' })
          foreach ($wf in $wifiCand) {
            if (Test-Path -LiteralPath $wf) {
              Copy-Item -LiteralPath $wf -Destination $wifiFwDst -Force -ErrorAction SilentlyContinue
              L "v1.3 Wi-Fi firmware cached from $wf to $wifiFwDst"
              break
            }
          }
        }
        # PS5 Pro (Viola): stage all 8 viola_*.bin into System32\drivers\ BEFORE bc250kmd.sys is installed/started -> native 60-CU mode on very first boot with ZERO extra reboot!
        $drvDir = "$env:SystemRoot\System32\drivers"
        $vFiles = @('viola_ce.bin','viola_me.bin','viola_mec.bin','viola_mec2.bin','viola_pfp.bin','viola_rlc.bin','viola_sdma.bin','viola_sdma1.bin')
        # v1.3 (30.11.2026): all 8 files, each via a temporary file + rename and checked by hash (before: only viola_rlc.bin was
        # looked at and every copy was silent - a failed sdma copy was never repeated and the GPU stayed on the fallback)
        foreach ($d in (Get-PSDrive -PSProvider FileSystem -ErrorAction SilentlyContinue)) {
          $vSrc = Join-Path $d.Root 'PSW\lib\firmware\amdgpu'
          if (@($vFiles | Where-Object { (Test-Path -LiteralPath (Join-Path $vSrc $_)) -and (Get-Item -LiteralPath (Join-Path $vSrc $_)).Length -gt 0 }).Count -ne 8) { continue }
          $vOk = 0
          foreach ($vf in $vFiles) {
            $s = Join-Path $vSrc $vf; $t = Join-Path $drvDir $vf; $h = (Get-FileHash -LiteralPath $s).Hash
            if ((Test-Path -LiteralPath $t) -and (Get-FileHash -LiteralPath $t).Hash -eq $h) { $vOk++; continue }
            try { Copy-Item -LiteralPath $s -Destination "$t.new" -Force -ErrorAction Stop
                  if ((Get-FileHash -LiteralPath "$t.new").Hash -ne $h) { throw 'hash' }
                  Move-Item -LiteralPath "$t.new" -Destination $t -Force -ErrorAction Stop; $vOk++ }
            catch { Remove-Item -LiteralPath "$t.new" -Force -ErrorAction SilentlyContinue; L "v1.3 Viola firmware ${vf}: copy failed ($($_.Exception.Message))" }
          }
          L "v1.3 PS5 Pro Viola GPU firmware: $vOk/8 viola_*.bin current in $drvDir (source $vSrc)"
          break
        }
      }
      if ($addedLetter) { Remove-PartitionAccessPath -InputObject $own -AccessPath "$($own.DriveLetter):\" -ErrorAction SilentlyContinue }
    } else { L "own EFI partition has no drive letter - skipped" }
    foreach ($esp in (Get-Partition | Where-Object { $_.GptType -eq $espType -and $_.DiskNumber -ne $sysPart.DiskNumber })) {
      $vol = ($esp.AccessPaths | Where-Object { $_ -like '\\?\Volume*' } | Select-Object -First 1)
      if (-not $vol) { continue }
      $store = Join-Path $vol 'EFI\Microsoft\Boot\BCD'
      if (-not (Test-Path -LiteralPath $store)) { continue }
      $text = (& bcdedit /store $store /enum osloader /v) -join "`n"
      foreach ($blk in ($text -split "`n`n")) {
        if ($blk -match "(?m)^identifier\s+(\{[0-9a-fA-F-]+\})") {
          $id = $Matches[1]
          if ($blk -match "(?m)^device\s+partition=$sysLetter`:") {
            $r = & bcdedit /store $store /delete $id 2>&1; L "removed $id (this Windows) from the BCD on disk $($esp.DiskNumber): $r"
          }
        }
      }
      $left = (& bcdedit /store $store /enum osloader /v) -join "`n"
      if ($left -match "(?m)^identifier\s+(\{[0-9a-fA-F-]+\})") { $r = & bcdedit /store $store /default $Matches[1] 2>&1; L "default on disk $($esp.DiskNumber) -> $($Matches[1]): $r" }
    }
  } else { L "no EFI partition on disk $($sysPart.DiskNumber) and none could be made - boot files stay where Setup put them" }
  Set-PswBcdFlags ''
} catch { L ("boot files error: " + $_.Exception.Message) }

# 2. + 3. clock and certificate
$cer = Join-Path $Payload 'certs\pswloader-signing.cer'
$trusted = $false
try {
  $x = New-Object Security.Cryptography.X509Certificates.X509Certificate2 $cer
  $now = Get-Date
  L "clock $($now.ToString('s')), certificate valid from $($x.NotBefore.ToString('s'))"
  if ($now -lt $x.NotBefore.AddHours(1)) { Set-Date -Date $x.NotBefore.AddHours(1) | Out-Null; L "clock was before the certificate date - set to $((Get-Date).ToString('s'))" }
  $cu = Join-Path $env:SystemRoot 'System32\certutil.exe'
  foreach ($s in 'Root', 'TrustedPublisher') {
    if (-not (Test-Path "Cert:\LocalMachine\$s\$($x.Thumbprint)")) {
      $added = $false
      if (Test-Path -LiteralPath $cu) {
        $co = (& $cu -addstore -f $s $cer 2>&1) -join ' | '
        $added = ($LASTEXITCODE -eq 0 -and (Test-Path "Cert:\LocalMachine\$s\$($x.Thumbprint)"))
        L "certutil -addstore $s exit $LASTEXITCODE ($co)"
      }
      if (-not $added) {
        $st = New-Object Security.Cryptography.X509Certificates.X509Store $s, 'LocalMachine'
        try { $st.Open('ReadWrite'); $st.Add($x) } finally { $st.Close() }
      }
    }
  }
  $trusted = (Test-Path "Cert:\LocalMachine\Root\$($x.Thumbprint)") -and (Test-Path "Cert:\LocalMachine\TrustedPublisher\$($x.Thumbprint)")
  $drvCer = Join-Path $Payload 'certs\pswloader-driver-signer.cer'
  if (Test-Path -LiteralPath $drvCer) {
    $dx = New-Object Security.Cryptography.X509Certificates.X509Certificate2 $drvCer
    if (-not (Test-Path "Cert:\LocalMachine\TrustedPublisher\$($dx.Thumbprint)")) {
      if (Test-Path -LiteralPath $cu) { & $cu -addstore -f TrustedPublisher $drvCer 2>&1 | Out-Null }
      if (-not (Test-Path "Cert:\LocalMachine\TrustedPublisher\$($dx.Thumbprint)")) {
        $dst = New-Object Security.Cryptography.X509Certificates.X509Store 'TrustedPublisher', 'LocalMachine'
        try { $dst.Open('ReadWrite'); $dst.Add($dx) } finally { $dst.Close() }
      }
    }
    L "driver-signer leaf cert $($dx.Thumbprint.Substring(0,8)) trusted in TrustedPublisher"
  }
  L "certificate $($x.Thumbprint.Substring(0,8)) trusted: $trusted"
} catch { L ("certificate error: " + $_.Exception.Message) }

# 4. USB power saving off
$usb = '2a737441-1930-4402-8d77-b2bebba308a3'
& powercfg -attributes $usb d4e98f31-5ffe-4ce1-be31-1b38b384c009 -ATTRIB_HIDE 2>&1 | Out-Null
foreach ($s in '48e6b7a6-50f5-4782-a5d4-53bb8f07e226', 'd4e98f31-5ffe-4ce1-be31-1b38b384c009') {
  & powercfg /setacvalueindex SCHEME_CURRENT $usb $s 0 2>&1 | Out-Null; & powercfg /setdcvalueindex SCHEME_CURRENT $usb $s 0 2>&1 | Out-Null }
& powercfg /setactive SCHEME_CURRENT 2>&1 | Out-Null
L "usb power saving off: exit $LASTEXITCODE"

# 4b. (v1.8 / v1.4-PRE1.2) USB 3 host controllers (class 0C/03/30, service USBXHCI, all PS5 1022:13ED/13EE/13DD/13DE):
#     ONE MSI message on CPU 0, like PS5 Linux (interrupter 0 only) -> enables clean native UASP on Fat/Slim & Pro.
try {
  $nx = 0
  foreach ($d in @(Get-PnpDevice -PresentOnly -ErrorAction SilentlyContinue | Where-Object { $_.InstanceId -like 'PCI\*' -and (@($_.CompatibleID) -contains 'PCI\CC_0C0330' -or $_.InstanceId -match 'VEN_1022&DEV_13[DE][DE]') })) {
    $ek = "HKLM:\SYSTEM\CurrentControlSet\Enum\$($d.InstanceId)"
    if ((Get-ItemProperty -LiteralPath $ek -Name Service -ErrorAction SilentlyContinue).Service -ne 'USBXHCI' -and $d.InstanceId -notmatch 'VEN_1022&DEV_13[DE][DE]') { continue }
    $max = 0; try { $max = [int](Get-PnpDeviceProperty -InstanceId $d.InstanceId -KeyName 'DEVPKEY_PciDevice_InterruptMessageMaximum' -ErrorAction Stop).Data } catch { }
    if ($max -le 1 -and $d.InstanceId -notmatch 'VEN_1022&DEV_13[DE][DE]') { L "usb msi: $($d.InstanceId) has $max MSI message(s) - left as it is"; continue }
    $mk = "$ek\Device Parameters\Interrupt Management\MessageSignaledInterruptProperties"
    $ap = "$ek\Device Parameters\Interrupt Management\Affinity Policy"
    foreach ($k in $mk, $ap) { if (-not (Test-Path -LiteralPath $k)) { New-Item -Path $k -Force | Out-Null } }
    New-ItemProperty -LiteralPath $mk -Name 'MSISupported' -Value 1 -PropertyType DWord -Force | Out-Null
    New-ItemProperty -LiteralPath $mk -Name 'MessageNumberLimit' -Value 1 -PropertyType DWord -Force | Out-Null
    New-ItemProperty -LiteralPath $ap -Name 'DevicePolicy' -Value 4 -PropertyType DWord -Force | Out-Null
    New-ItemProperty -LiteralPath $ap -Name 'AssignmentSetOverride' -Value ([byte[]](1, 0, 0, 0, 0, 0, 0, 0)) -PropertyType Binary -Force | Out-Null
    L "usb msi: $($d.InstanceId) ($max MSI messages) -> one message on CPU 0"; $nx++
  }
  L "usb msi: $nx USB 3 host controller(s) set"
  $usbSvc = 'HKLM:\SYSTEM\CurrentControlSet\Services\USB'
  if (-not (Test-Path -LiteralPath $usbSvc)) { New-Item -Path $usbSvc -Force | Out-Null }
  New-ItemProperty -LiteralPath $usbSvc -Name 'DisableSelectiveSuspend' -Value 1 -PropertyType DWord -Force | Out-Null
  if (Test-Path -LiteralPath 'HKLM:\SYSTEM\CurrentControlSet\Services\UASPStor') {
    $uaspP = 'HKLM:\SYSTEM\CurrentControlSet\Services\UASPStor\Parameters'
    if (-not (Test-Path -LiteralPath $uaspP)) { New-Item -Path $uaspP -Force | Out-Null }
    New-ItemProperty -LiteralPath $uaspP -Name 'EnableIdlePowerManagement' -Value 0 -PropertyType DWord -Force | Out-Null
  }
  $usbClass = 'HKLM:\SYSTEM\CurrentControlSet\Control\Class\{36fc9e60-c465-11cf-8056-444553540000}'
  $ulf = @((Get-ItemProperty -Path $usbClass -Name 'LowerFilters' -ErrorAction SilentlyContinue).LowerFilters | ForEach-Object { $_ } | Where-Object { $_ -and $_.Trim() -ine 'ps5nvmsi' })
  if ($ulf.Count -gt 0) {
    New-ItemProperty -Path $usbClass -Name 'LowerFilters' -Value ([string[]]$ulf) -PropertyType MultiString -Force | Out-Null
    L "usb msi: removed temporary ps5nvmsi from USB class LowerFilters (now permanent in Enum\PCI)"
  } elseif ($null -ne (Get-ItemProperty -Path $usbClass -Name 'LowerFilters' -ErrorAction SilentlyContinue).LowerFilters) {
    Remove-ItemProperty -Path $usbClass -Name 'LowerFilters' -ErrorAction SilentlyContinue
    L "usb msi: removed temporary ps5nvmsi from USB class LowerFilters (now permanent in Enum\PCI)"
  }
} catch { L ("usb msi error: " + $_.Exception.Message) }

# 5. protect PS5 boot storage filters before OOBE Windows Updates
try {
  $wuPol = 'HKLM:\SOFTWARE\Policies\Microsoft\Windows\WindowsUpdate'
  if (-not (Test-Path -LiteralPath $wuPol)) { New-Item -Path $wuPol -Force | Out-Null }
  New-ItemProperty -Path $wuPol -Name 'ExcludeWUDriversInQualityUpdate' -Value 1 -PropertyType DWord -Force | Out-Null
  $cs = 'HKLM:\SYSTEM\CurrentControlSet'
  $bootBusSpec = try { [string](Get-Partition -DriveLetter $env:SystemDrive[0] -ErrorAction Stop | Get-Disk -ErrorAction Stop).BusType } catch { '' }
  foreach ($svc in 'stornvme', 'ps5nvmsi', 'ps5m2flt') {
    $ov = "$cs\Services\$svc\StartOverride"
    if (Test-Path -LiteralPath $ov) { Remove-Item -LiteralPath $ov -Recurse -Force -ErrorAction SilentlyContinue; L "removed $ov" }
  }
  if ($bootBusSpec -and $bootBusSpec -ne 'NVMe') {
    $ctlKey = "$cs\Control"
    $curBdf = 0; try { $curBdf = [int](Get-ItemProperty -LiteralPath $ctlKey -Name 'BootDriverFlags' -ErrorAction Stop).BootDriverFlags } catch { $curBdf = 0 }
    if (($curBdf -band 0x14) -ne 0x14) {
      New-ItemProperty -LiteralPath $ctlKey -Name 'BootDriverFlags' -Value ($curBdf -bor 0x14) -PropertyType DWord -Force | Out-Null
    }
    foreach ($usvc in 'USBXHCI', 'UCX01000', 'USBHUB3', 'USBSTOR', 'UASPStor') {
      $uk = "$cs\Services\$usvc"
      if (Test-Path -LiteralPath $uk) {
        $uov = "$uk\StartOverride"
        if (Test-Path -LiteralPath $uov) { Remove-Item -LiteralPath $uov -Recurse -Force -ErrorAction SilentlyContinue; L "removed $uov" }
        New-ItemProperty -LiteralPath $uk -Name 'Start' -Value 0 -PropertyType DWord -Force | Out-Null
        New-ItemProperty -LiteralPath $uk -Name 'BootFlags' -Value 0x14 -PropertyType DWord -Force | Out-Null
      }
    }
    L "USB boot services pinned (bus=$bootBusSpec, BootDriverFlags|=0x14, StartOverride cleared)"
  }
  foreach ($svc in 'ps5nvmsi', 'ps5m2flt') {
    if (Test-Path -LiteralPath "$cs\Services\$svc") {
      New-ItemProperty -Path "$cs\Services\$svc" -Name 'Start' -Value 0 -PropertyType DWord -Force | Out-Null
    }
  }
  if (Test-Path -LiteralPath "$cs\Services\ps5m2flt") {
    $diskClass = "$cs\Control\Class\{4d36e967-e325-11ce-bfc1-08002be10318}"
    $uf = @((Get-ItemProperty -Path $diskClass -Name 'UpperFilters' -ErrorAction SilentlyContinue).UpperFilters | ForEach-Object { $_ } | Where-Object { $_ -and $_.Trim() -ine 'ps5m2flt' })
    New-ItemProperty -Path $diskClass -Name 'UpperFilters' -Value ([string[]](@('ps5m2flt') + $uf)) -PropertyType MultiString -Force | Out-Null
  }
  if (Test-Path -LiteralPath "$cs\Services\ps5nvmsi") {
    # v1.5: every NVMe in the M.2 slot (e.g. Samsung 144D:A80C), not only the SanDisk 15B7:5063 - complete instance keys only
    $nvmeDevs = @(Get-ChildItem "$cs\Enum\PCI" -ErrorAction SilentlyContinue | ForEach-Object { Get-ChildItem $_.PSPath -ErrorAction SilentlyContinue } |
                  Where-Object { $ip = Get-ItemProperty -Path $_.PSPath -ErrorAction SilentlyContinue; $ip.Service -and ((@($ip.CompatibleIDs) + @($ip.HardwareID)) -join ' ') -match '(?i)PCI\\CC_010802' })
    foreach ($inst in $nvmeDevs) {
      $lf = @((Get-ItemProperty -Path $inst.PSPath -Name 'LowerFilters' -ErrorAction SilentlyContinue).LowerFilters | ForEach-Object { $_ } | Where-Object { $_ -and $_.Trim() -ine 'ps5nvmsi' })
      New-ItemProperty -Path $inst.PSPath -Name 'LowerFilters' -Value ([string[]](@('ps5nvmsi') + $lf)) -PropertyType MultiString -Force | Out-Null
      $msi = Join-Path $inst.PSPath 'Device Parameters\Interrupt Management\MessageSignaledInterruptProperties'
      if (-not (Test-Path -LiteralPath $msi)) { New-Item -Path $msi -Force | Out-Null }
      New-ItemProperty -Path $msi -Name 'MSISupported' -Value 1 -PropertyType DWord -Force | Out-Null
      New-ItemProperty -Path $msi -Name 'MessageNumberLimit' -Value 1 -PropertyType DWord -Force | Out-Null
      L "protected internal NVMe instance $($inst.PSChildName) (LowerFilters=ps5nvmsi, MSI limit=1)"
    }
    # v1.6 (0x7B on a Windows booted from a USB NVMe): also off when Windows does not run from the internal M.2 - there the class filter sits
    # under UASPStor of the USB boot disk, and once Windows demotes ps5nvmsi (StartOverride) the USB disk fails at boot (0x7B)
    $bootBus = try { [string](Get-Partition -DriveLetter $env:SystemDrive[0] -ErrorAction Stop | Get-Disk -ErrorAction Stop).BusType } catch { '' }
    L "system disk bus: $(if ($bootBus) { $bootBus } else { 'unknown' }), NVMe instances: $($nvmeDevs.Count)"
    if ($nvmeDevs.Count -gt 0 -or ($bootBus -and $bootBus -ne 'NVMe')) {
      # Migrate cleanly off SCSIAdapter class LowerFilters so ps5nvmsi is never attached twice to the same NVMe stack
      $scsiClass = "$cs\Control\Class\{4d36e97b-e325-11ce-bfc1-08002be10318}"
      $clf = @((Get-ItemProperty -Path $scsiClass -Name 'LowerFilters' -ErrorAction SilentlyContinue).LowerFilters | ForEach-Object { $_ } | Where-Object { $_ -and $_.Trim() -ine 'ps5nvmsi' })
      if ($clf.Count -gt 0) {
        New-ItemProperty -Path $scsiClass -Name 'LowerFilters' -Value ([string[]]$clf) -PropertyType MultiString -Force | Out-Null
      } else {
        Remove-ItemProperty -Path $scsiClass -Name 'LowerFilters' -ErrorAction SilentlyContinue
      }
      L "removed ps5nvmsi from SCSIAdapter class LowerFilters (now device-instance only)"
    }
  }
  L "boot storage filter protection done"
} catch { L ("storage protection error: " + $_.Exception.Message) }

# 5b. v1.4-beta-r6: mark Stage 2 complete on ESP so OOBE & Desktop boot with all 16 CPUs (1022:13DE/13DD now pinned to 1 MSI / CPU 0)
try {
  $mountedS = $false
  $espRoot = $null
  if (-not (Test-Path -LiteralPath 'S:\EFI')) {
    & mountvol.exe S: /S 2>&1 | Out-Null
    if (Test-Path -LiteralPath 'S:\EFI') { $mountedS = $true; $espRoot = 'S:\' }
  } else {
    $espRoot = 'S:\'
  }
  if (-not $espRoot) {
    $sysVol = Get-Partition -DriveLetter $env:SystemDrive[0] -ErrorAction SilentlyContinue
    if ($sysVol) {
      $ownEsp = Get-Partition -DiskNumber $sysVol.DiskNumber -ErrorAction SilentlyContinue | Where-Object { $_.GptType -eq '{c12a7328-f81f-11d2-ba4b-00a0c93ec93b}' } | Select-Object -First 1
      if ($ownEsp) {
        $vp = ($ownEsp.AccessPaths | Where-Object { $_ -like '\\?\Volume*' } | Select-Object -First 1)
        if ($vp) { $espRoot = $vp }
      }
    }
  }
  if ($espRoot) {
    $pswEsp = Join-Path $espRoot 'PSWloader'
    [void][IO.Directory]::CreateDirectory($pswEsp)
    Set-Content -LiteralPath (Join-Path $pswEsp 'stage2-done.flag') -Value '1' -Encoding ASCII -NoNewline
    foreach ($sf in @('stage2-cks-try.flag', 'stage2-1cpu-tries.txt')) {
      $sfp = Join-Path $pswEsp $sf
      if (Test-Path -LiteralPath $sfp) { Remove-Item -LiteralPath $sfp -Force -ErrorAction SilentlyContinue }
    }
    L "stage2-done.flag written on ESP ($espRoot) -> next boot (OOBE/Desktop) runs with all CPUs"
  } else {
    L "stage2-done.flag skipped: booted ESP path not found"
  }
  if ($mountedS) { & mountvol.exe S: /D 2>&1 | Out-Null }
} catch { L ("stage2-done.flag error: " + $_.Exception.Message) }

# 6. network drivers (Ethernet + Wi-Fi 6 + MediaTek PCIe Wi-Fi with NetMsi + PSW-WifiGuard for OOBE), never waiting for input
if (-not $trusted) { L "network drivers skipped: certificate not trusted (it would ask for confirmation)" }
else {
  foreach ($drv in @('ps5gbe', 'ps5wifi')) {
    $inf = Join-Path $Payload "drivers\$drv\$drv.inf"
    if (-not (Test-Path -LiteralPath $inf)) { L "network driver $drv skipped: $inf missing"; continue }
    $out = Join-Path $env:TEMP "psw-pnputil-$drv.txt"
    $p = Start-Process pnputil.exe -ArgumentList "/add-driver `"$inf`" /install" -NoNewWindow -PassThru -RedirectStandardOutput $out
    if ($p.WaitForExit(120000)) { L "pnputil $drv exit $($p.ExitCode): $(((Get-Content $out -ErrorAction SilentlyContinue) | Where-Object { $_.Trim() } | Select-Object -Last 3) -join ' | ')" }
    else {
      Stop-Process -Id $p.Id -Force -ErrorAction SilentlyContinue
      Get-Process drvinst -ErrorAction SilentlyContinue | Stop-Process -Force -ErrorAction SilentlyContinue
      L "pnputil $drv did not finish in 120 s (waiting for a prompt?) - ended; install the driver from PSW\drivers"
    }
  }
  try {
    $mtkEnum = @(Get-ChildItem 'HKLM:\SYSTEM\CurrentControlSet\Enum\PCI' -ErrorAction SilentlyContinue |
      Where-Object { $_.PSChildName -match '^VEN_14C3&DEV_(7961|7921|7922|7925|0608|0616)' } |
      ForEach-Object { Get-ChildItem $_.PSPath -ErrorAction SilentlyContinue })
    if ($mtkEnum.Count -gt 0) {
      $nvSrc = Join-Path $Payload 'drivers\ps5nvmsi\ps5nvmsi.sys'
      if (Test-Path -LiteralPath $nvSrc) {
        Copy-Item -LiteralPath $nvSrc -Destination "$env:SystemRoot\System32\drivers\ps5nvmsi.sys" -Force
        $nvSv = 'HKLM:\SYSTEM\CurrentControlSet\Services\ps5nvmsi'
        if (-not (Test-Path -LiteralPath $nvSv)) {
          New-Item -Path $nvSv -Force | Out-Null
          New-ItemProperty -Path $nvSv -Name 'Type' -Value 1 -PropertyType DWord -Force | Out-Null
          New-ItemProperty -Path $nvSv -Name 'Start' -Value 3 -PropertyType DWord -Force | Out-Null
          New-ItemProperty -Path $nvSv -Name 'ErrorControl' -Value 1 -PropertyType DWord -Force | Out-Null
          New-ItemProperty -Path $nvSv -Name 'ImagePath' -Value 'System32\drivers\ps5nvmsi.sys' -PropertyType ExpandString -Force | Out-Null
          New-ItemProperty -Path $nvSv -Name 'DisplayName' -Value 'ps5nvmsi' -PropertyType String -Force | Out-Null
        }
        $nvPm = "$nvSv\Parameters"
        if (-not (Test-Path -LiteralPath $nvPm)) { New-Item -Path $nvPm -Force | Out-Null }
        foreach ($kv in @(@('MsiAddrTemplate', 0xFEE0000C), @('MsiDataTemplate', 0x4900), @('MsiDestKind', 2))) {
          if ($null -eq (Get-ItemProperty -LiteralPath $nvPm -Name $kv[0] -ErrorAction SilentlyContinue).($kv[0])) {
            New-ItemProperty -Path $nvPm -Name $kv[0] -Value $kv[1] -PropertyType DWord -Force | Out-Null
          }
        }
      }
      foreach ($mi in $mtkEnum) {
        $lf = @(@((Get-ItemProperty -LiteralPath $mi.PSPath -Name 'LowerFilters' -ErrorAction SilentlyContinue).LowerFilters) | ForEach-Object { "$_" -split '\s+' } | Where-Object { $_ -and $_ -ine 'ps5nvmsi' })
        New-ItemProperty -LiteralPath $mi.PSPath -Name 'LowerFilters' -Value ([string[]]($lf + 'ps5nvmsi')) -PropertyType MultiString -Force | Out-Null
        $mk = Join-Path $mi.PSPath 'Device Parameters\Interrupt Management\MessageSignaledInterruptProperties'
        if (-not (Test-Path -LiteralPath $mk)) { New-Item -Path $mk -Force | Out-Null }
        New-ItemProperty -LiteralPath $mk -Name 'MSISupported' -Value 1 -PropertyType DWord -Force | Out-Null
        New-ItemProperty -LiteralPath $mk -Name 'MessageNumberLimit' -Value 1 -PropertyType DWord -Force | Out-Null
      }
      foreach ($mdrv in @('mtkwl6ex', 'mtkwecx')) {
        $minf = Join-Path $Payload "drivers\$mdrv\$mdrv.inf"
        if (-not (Test-Path -LiteralPath $minf)) { continue }
        $mout = Join-Path $env:TEMP "psw-pnputil-$mdrv.txt"
        $mp = Start-Process pnputil.exe -ArgumentList "/add-driver `"$minf`"" -NoNewWindow -PassThru -RedirectStandardOutput $mout
        if ($mp.WaitForExit(90000)) { L "pnputil stage $mdrv exit $($mp.ExitCode)" }
        else { Stop-Process -Id $mp.Id -Force -ErrorAction SilentlyContinue; L "pnputil stage $mdrv timed out" }
      }
      $wgSrc = Join-Path $Payload 'scripts\ps5-wifiguard.exe'
      if (Test-Path -LiteralPath $wgSrc) {
        New-Item -ItemType Directory -Force -Path 'C:\ps5-work' | Out-Null
        Copy-Item -LiteralPath $wgSrc -Destination 'C:\ps5-work\ps5-wifiguard.exe' -Force
        & 'C:\ps5-work\ps5-wifiguard.exe' --install 2>&1 | Out-Null
        $wgKey = 'HKLM:\SOFTWARE\PSWloader\WifiGuard'
        if (-not (Test-Path -LiteralPath $wgKey)) { New-Item -Path $wgKey -Force | Out-Null }
        New-ItemProperty -Path $wgKey -Name 'DisabledForReboot' -Value 1 -PropertyType DWord -Force | Out-Null
        L "MediaTek Wi-Fi NetMsi + PSW-WifiGuard armed for OOBE ($($mtkEnum.Count) instance(s))"
      }
    }
  } catch { L ("MediaTek Wi-Fi specialize error: " + $_.Exception.Message) }
}

# 7. enable OOBE BypassNRO (allows "I don't have internet" / local account for an offline setup)
try {
  $oobeKey = 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\OOBE'
  if (-not (Test-Path -LiteralPath $oobeKey)) { New-Item -Path $oobeKey -Force | Out-Null }
  New-ItemProperty -Path $oobeKey -Name 'BypassNRO' -Value 1 -PropertyType DWord -Force | Out-Null
  L "OOBE BypassNRO=1 set"
} catch { L ("OOBE BypassNRO error: " + $_.Exception.Message) }

# 8. privacy pages skipped, every choice "No" (v1.7)
function Set-Dword([string]$Key, [string]$Name, [int]$Value) {
  try {
    if (-not (Test-Path -LiteralPath $Key)) { New-Item -Path $Key -Force | Out-Null }
    New-ItemProperty -Path $Key -Name $Name -Value $Value -PropertyType DWord -Force | Out-Null
    L "privacy: $Key\$Name=$Value"
  } catch { L ("privacy error ${Key}\${Name}: " + $_.Exception.Message) }
}
Set-Dword 'HKLM:\SOFTWARE\Policies\Microsoft\Windows\OOBE' 'DisablePrivacyExperience' 1
Set-Dword 'HKLM:\SOFTWARE\Policies\Microsoft\Windows\DataCollection' 'AllowTelemetry' 1
Set-Dword 'HKLM:\SOFTWARE\Policies\Microsoft\Windows\CloudContent' 'DisableTailoredExperiencesWithDiagnosticData' 1
Set-Dword 'HKLM:\SOFTWARE\Policies\Microsoft\Windows\AdvertisingInfo' 'DisabledByGroupPolicy' 1
Set-Dword 'HKLM:\SOFTWARE\Policies\Microsoft\InputPersonalization' 'AllowInputPersonalization' 0
Set-Dword 'HKLM:\SOFTWARE\Microsoft\Settings\FindMyDevice' 'LocationSyncEnabled' 0
try {
  $loc = 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\CapabilityAccessManager\ConsentStore\location'
  if (-not (Test-Path -LiteralPath $loc)) { New-Item -Path $loc -Force | Out-Null }
  New-ItemProperty -Path $loc -Name 'Value' -Value 'Deny' -PropertyType String -Force | Out-Null
  L "privacy: location Deny"
} catch { L ("privacy error location: " + $_.Exception.Message) }
# 9. mirror target specialize logs into centralized PSWLOGS\target-specialize on attached installer stick
try {
  $stk = Get-PSDrive -PSProvider FileSystem -ErrorAction SilentlyContinue | Where-Object { Test-Path (Join-Path $_.Root 'PSW\psw-drivers.cmd') } | Select-Object -First 1
  if ($stk) {
    $out = Join-Path $stk.Root 'PSWLOGS\target-specialize'
    New-Item -ItemType Directory -Force -Path $out | Out-Null
    foreach ($lf in @("$env:SystemRoot\Setup\Scripts\psw-specialize.log", "$env:SystemRoot\Panther\setupact.log", "$env:SystemRoot\Panther\setuperr.log", "$env:SystemRoot\INF\setupapi.dev.log")) {
      if (Test-Path -LiteralPath $lf) { Copy-Item -LiteralPath $lf -Destination $out -Force -ErrorAction SilentlyContinue }
    }
    if (Test-Path "$env:SystemRoot\Panther\UnattendGC\setupact.log") { Copy-Item -LiteralPath "$env:SystemRoot\Panther\UnattendGC\setupact.log" -Destination (Join-Path $out 'unattendgc-setupact.log') -Force -ErrorAction SilentlyContinue }
    & bcdedit.exe /enum all > (Join-Path $out 'bcd.txt') 2>$null
  }
} catch { }
# PSWloader v1.3: install bare-metal Software TPM 2.0 provider (ps5tpm.sys + ps5tpmd.exe)
try {
  $tpmSrc = Join-Path $Payload 'drivers\ps5tpm'
  if ((Test-Path -LiteralPath (Join-Path $tpmSrc 'ps5tpm.sys')) -and (Test-Path -LiteralPath (Join-Path $tpmSrc 'ps5tpmd.exe'))) {
    Copy-Item -LiteralPath (Join-Path $tpmSrc 'ps5tpm.sys') -Destination "$env:SystemRoot\System32\drivers\ps5tpm.sys" -Force
    Copy-Item -LiteralPath (Join-Path $tpmSrc 'ps5tpmd.exe') -Destination "$env:SystemRoot\System32\ps5tpmd.exe" -Force
    & sc.exe create ps5tpm type= kernel start= boot group= "System Bus Extender" binPath= "$env:SystemRoot\System32\drivers\ps5tpm.sys" 2>&1 | Out-Null
    & sc.exe create Ps5TpmService type= own start= auto group= "Event Log" binPath= "$env:SystemRoot\System32\ps5tpmd.exe" 2>&1 | Out-Null
    & sc.exe failure Ps5TpmService reset= 60 actions= restart/1000/restart/2000/restart/5000 2>&1 | Out-Null
    L "v1.3 Software TPM 2.0 (ps5tpm + Ps5TpmService) installed OK"
  }
  # Ensure Microsoft Vulnerable Driver Blocklist is enabled (required by FACEIT, Vanguard, Javelin)
  $ciCfg = 'HKLM:\SYSTEM\CurrentControlSet\Control\CI\Config'
  if (-not (Test-Path -LiteralPath $ciCfg)) { New-Item -Path $ciCfg -Force | Out-Null }
  New-ItemProperty -Path $ciCfg -Name 'VulnerableDriverBlocklistEnable' -Value 1 -PropertyType DWord -Force | Out-Null
  L "v1.3 CI VulnerableDriverBlocklistEnable=1 set OK"
} catch { L ("v1.3 Software TPM 2.0 / CI hardening error: " + $_.Exception.Message) }
# PSWloader v1.4-PRE1.2: All PS5 (1022:13ED/13EE/13DD/13DE) early specialize UsbMsi (pin >1 MSI xHCI controllers to 1 MSI on CPU 0 + native UASP params before OOBE)
try {
  $csSpec = 'HKLM:\SYSTEM\CurrentControlSet'
  $xhciApplied = 0
  foreach ($d in @(Get-PnpDevice -PresentOnly -ErrorAction SilentlyContinue | Where-Object { $_.InstanceId -like 'PCI\*' -and (@($_.CompatibleID) -contains 'PCI\CC_0C0330' -or $_.InstanceId -match 'VEN_1022&DEV_13[DE][DE]') })) {
    $enumKey = "$csSpec\Enum\$($d.InstanceId)"
    $svcName = [string](Get-ItemProperty -Path $enumKey -Name Service -ErrorAction SilentlyContinue).Service
    if ($svcName -ne 'USBXHCI' -and $d.InstanceId -notmatch 'VEN_1022&DEV_13[DE][DE]') { continue }
    $maxMsi = 0
    try { $maxMsi = [int](Get-PnpDeviceProperty -InstanceId $d.InstanceId -KeyName 'DEVPKEY_PciDevice_InterruptMessageMaximum' -ErrorAction Stop).Data } catch { }
    if ($maxMsi -gt 1 -or $d.InstanceId -match 'VEN_1022&DEV_13[DE][DE]') {
      $msiKey = "$enumKey\Device Parameters\Interrupt Management\MessageSignaledInterruptProperties"
      $affKey = "$enumKey\Device Parameters\Interrupt Management\Affinity Policy"
      if (-not (Test-Path -LiteralPath $msiKey)) { New-Item -Path $msiKey -Force | Out-Null }
      if (-not (Test-Path -LiteralPath $affKey)) { New-Item -Path $affKey -Force | Out-Null }
      New-ItemProperty -Path $msiKey -Name 'MSISupported' -Value 1 -PropertyType DWord -Force | Out-Null
      New-ItemProperty -Path $msiKey -Name 'MessageNumberLimit' -Value 1 -PropertyType DWord -Force | Out-Null
      New-ItemProperty -Path $affKey -Name 'DevicePolicy' -Value 4 -PropertyType DWord -Force | Out-Null
      New-ItemProperty -Path $affKey -Name 'AssignmentSetOverride' -Value ([byte[]](1,0,0,0,0,0,0,0)) -PropertyType Binary -Force | Out-Null
      $xhciApplied++
    }
  }
  $usbSpec = "$csSpec\Services\USB"
  if (-not (Test-Path -LiteralPath $usbSpec)) { New-Item -Path $usbSpec -Force | Out-Null }
  New-ItemProperty -Path $usbSpec -Name 'DisableSelectiveSuspend' -Value 1 -PropertyType DWord -Force | Out-Null
  if (Test-Path -LiteralPath "$csSpec\Services\UASPStor") {
    $uaspSpec = "$csSpec\Services\UASPStor\Parameters"
    if (-not (Test-Path -LiteralPath $uaspSpec)) { New-Item -Path $uaspSpec -Force | Out-Null }
    New-ItemProperty -Path $uaspSpec -Name 'EnableIdlePowerManagement' -Value 0 -PropertyType DWord -Force | Out-Null
  }
  L "v1.3.4 specialize UsbMsi: $xhciApplied xHCI controller(s) pinned to 1 MSI on CPU 0"
} catch { L ("v1.3.4 specialize UsbMsi error: " + $_.Exception.Message) }
# PSWloader v1.3.4: inherit WinPE-selected UI language into C:\ProgramData\PSWloader\language.txt + HKLM\SOFTWARE\PSWloader\Language
try {
  $validLangs = @('en','de','es','fr','pt','zh-CN')
  $pdDir = "$env:ProgramData\PSWloader"
  $langDst = Join-Path $pdDir 'language.txt'
  $chosenLang = ''
  if (Test-Path -LiteralPath $langDst) {
    $cand = ([string](Get-Content -LiteralPath $langDst -Raw -Encoding UTF8 -ErrorAction SilentlyContinue)).Trim()
    if ($validLangs -contains $cand) { $chosenLang = $cand }
  }
  if (-not $chosenLang) {
    foreach ($d in (Get-PSDrive -PSProvider FileSystem -ErrorAction SilentlyContinue)) {
      $wf = Join-Path $d.Root 'PSW\winpe-language.txt'
      if (Test-Path -LiteralPath $wf) {
        $cand = ([string](Get-Content -LiteralPath $wf -Raw -Encoding UTF8 -ErrorAction SilentlyContinue)).Trim()
        if ($validLangs -contains $cand) { $chosenLang = $cand; break }
      }
    }
  }
  if ($chosenLang) {
    if (-not (Test-Path -LiteralPath $pdDir)) { New-Item -ItemType Directory -Force -Path $pdDir | Out-Null }
    [IO.File]::WriteAllText($langDst, $chosenLang, [Text.UTF8Encoding]::new($false))
    if (-not (Test-Path -LiteralPath 'HKLM:\SOFTWARE\PSWloader')) { New-Item -Path 'HKLM:\SOFTWARE\PSWloader' -Force | Out-Null }
    New-ItemProperty -Path 'HKLM:\SOFTWARE\PSWloader' -Name 'Language' -Value $chosenLang -PropertyType String -Force | Out-Null
    L "v1.3.4 WinPE language handoff applied: $chosenLang"
  }
  $diagDst = Join-Path $pdDir 'diagnostics.txt'
  $chosenDiag = ''
  if (Test-Path -LiteralPath $diagDst) {
    $dcand = ([string](Get-Content -LiteralPath $diagDst -Raw -Encoding UTF8 -ErrorAction SilentlyContinue)).Trim()
    if ($dcand -in @('0', '1')) { $chosenDiag = $dcand }
  }
  if (-not $chosenDiag) {
    foreach ($d in (Get-PSDrive -PSProvider FileSystem -ErrorAction SilentlyContinue)) {
      $df = Join-Path $d.Root 'PSW\winpe-diagnostics.txt'
      if (Test-Path -LiteralPath $df) {
        $dcand = ([string](Get-Content -LiteralPath $df -Raw -Encoding UTF8 -ErrorAction SilentlyContinue)).Trim()
        if ($dcand -in @('0', '1')) { $chosenDiag = $dcand; break }
      }
    }
  }
  if ($chosenDiag) {
    if (-not (Test-Path -LiteralPath $pdDir)) { New-Item -ItemType Directory -Force -Path $pdDir | Out-Null }
    [IO.File]::WriteAllText($diagDst, "$chosenDiag`n", [Text.Encoding]::ASCII)
    if (-not (Test-Path -LiteralPath 'HKLM:\SOFTWARE\PSWloader')) { New-Item -Path 'HKLM:\SOFTWARE\PSWloader' -Force | Out-Null }
    New-ItemProperty -Path 'HKLM:\SOFTWARE\PSWloader' -Name 'ShareDiagnostics' -Value ([int]$chosenDiag) -PropertyType DWord -Force | Out-Null
    New-ItemProperty -Path 'HKLM:\SOFTWARE\PSWloader' -Name 'DiagnosticsPrompted' -Value 1 -PropertyType DWord -Force | Out-Null
    L "v1.4 WinPE diagnostics handoff applied: ShareDiagnostics=$chosenDiag"
  }
} catch { L ("v1.3.4 WinPE language handoff error: " + $_.Exception.Message) }
L "done"
