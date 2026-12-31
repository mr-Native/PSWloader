@echo off
rem psw-drivers.cmd v3.1 (PSWloader v1.0) - called in the background by the stick's autounattend.xml when Windows Setup
rem starts. Trusts the public PSWloader certificate for this Windows Setup session (RAM only) and loads the PS5 storage
rem drivers (ps5nvmsi: interrupts through the console's MSI proxy, ps5m2flt: internal M.2 layout), so Windows Setup lists
rem the internal M.2. Copies the drivers to X:\PSWDRV (offlineServicing DriverPaths) and starts pswdisk, which
rem reports USB disks as internal SATA disks, so Windows Setup accepts a USB SSD as target. Changes nothing on any disk. Needs test signing in the stick's boot entry (set by PSWloader
rem firmware r5.22+ before Windows Boot Manager starts). Log: X:\psw-drivers.log, copied to PSWLOGS\run-N\psw-drivers.log.
rem Changes:
rem v3.1: "only the installer drive" asks for a cold start through GameOS instead of Refresh - a drive added while Setup runs can stop the installation part way.
rem v3.0: full-screen "Checking the system" over Windows Setup until the test-signing check is done; when test signing was off (an NTFS stick: the firmware can only prepare a FAT32 stick) PSWloader restarts the console by itself (wpeutil reboot) instead of asking for it.
rem v2.9: pswsvc 1.12 usbwatch - USB disks that appear later (a USB SSD whose bridge comes up after usbcycle) get idle power-down off and a port cycle too, otherwise Setup can stop writing to them; empty card readers are not restarted.
rem v2.8: when test signing was off the script stops after switching it on and the status window shows one restart message (it used to go on scanning USB disks).
rem v2.7: status window in the look of the PSWloader windows (PSW\pswui.exe), this console is hidden while it shows the same lines.
rem v2.6: disk count in every language (a localized diskpart output, e.g. Russian, counted 0 disks).
rem v2.5: welcome line, status lines and a clear hint when test signing was off (no disks listed).
rem v2.4: logs of the last 10 Setup starts in PSW\logs.
rem v2.3: psw-wim.cmd in the background - removes the corner text in the stick's boot.wim for every later start (Windows PE reads it before any script).
rem v2.2: pswsvc v1.8 hidetestmode first - hides the "Test Mode" text in Windows Setup's screen corner (RAM copy of shell32.dll.mui only).
rem v2.1: pswsvc v1.7 keepawake keeps the setup stick awake in the background (Setup stalled at its first read of install.swm after the
rem stick had idled in the dialogs - USB selective suspend, powercfg has no effect here).
rem v2.0: TRIM off for this Windows Setup session - with pswdisk reporting a USB SSD as SATA, Windows sends TRIM the ATA way and a
rem USB-NVMe bridge (RTL9210B) hangs; with TRIM off formatting takes about 1 s.
rem v1.9: pswsvc v1.6 usbcycle also turns off idle power-down in each USB disk's Device Parameters - the cause is USB selective
rem suspend, a USB SSD does not come back from idle, powercfg does not reach it here.
rem v1.8: after that the USB port of every USB disk except the setup stick is cycled (pswsvc v1.5 usbcycle), so its link is
rem negotiated again with U1/U2 off - the setting alone does not reach a disk that is already running.
rem v1.7: USB selective suspend and USB 3 link power management (U1/U2) off first - with them on, a USB SSD on the console's AMD
rem xHCI stalls under load and Windows Setup stops at "copying Windows files".
rem v1.6: stop the Virtual Disk Service after pswdisk starts. v1.5: pswsvc usbreset first.
rem v1.4: setup stick disk number read from a diskpart output FILE, two independent ways (A: for /f over the file, cmd only;
rem B: findstr, if present) + number check - v1.3 found nothing in a localized Windows PE.
rem v1.3: Windows Setup's Windows PE has no sc.exe and no certutil - pswdisk is started with PSW\pswsvc.exe (service control
rem manager API), certutil only if present.
rem v1.2: the stick's disk number -> pswdisk ExcludeDisk, the stick stays a USB disk. v1.1: pswdisk + X:\PSWDRV.
setlocal enabledelayedexpansion
rem v2.5: the window shows who it is and what happens (it used to stay empty, so it was unclear whether it hung)
set "PSWVER=v1.4.3"
rem v1.3 gate: refuse to start installer if running UEFI firmware is older than r6.0.0
rem Firmware revision from BIOSVersion/SystemBiosVersion (Windows Setup itself runs without Secure Boot: Windows PE cannot use CKS)
set "PSWSB="
for /f "tokens=2,*" %%A in ('reg query "HKLM\SYSTEM\CurrentControlSet\Control\SecureBoot\State" /v UEFISecureBootEnabled 2^>nul') do if /i "%%A"=="REG_DWORD" set "PSWSB=%%B"
if /i "!PSWSB!"=="0x1" goto v13_fw_ok
set "PSWBIOS="
for /f "tokens=2,*" %%A in ('reg query "HKLM\HARDWARE\DESCRIPTION\System\BIOS" /v BIOSVersion 2^>nul') do if /i "%%A"=="REG_SZ" set "PSWBIOS=%%B"
if defined PSWBIOS if not "!PSWBIOS:r6.=!"=="!PSWBIOS!" goto v13_fw_ok
for /f "tokens=2,*" %%A in ('reg query "HKLM\HARDWARE\DESCRIPTION\System" /v SystemBiosVersion 2^>nul') do if /i "%%A"=="REG_MULTI_SZ" set "PSWBIOS=%%B"
if defined PSWBIOS if not "!PSWBIOS:r6.=!"=="!PSWBIOS!" goto v13_fw_ok
:v13_fw_too_old
set "UI=X:\psw-ui.txt"
> "%UI%" echo HPSWloader - Firmware Update Required
>> "%UI%" echo SPSWloader.elf (r6.0.0+) is required for this installer
>> "%UI%" echo WDetected firmware: !PSWBIOS! (SecureBoot=!PSWSB!)
>> "%UI%" echo WPlease update PSWloader.elf in your PS5 Payload Manager first.
>> "%UI%" echo WNote: The latest PSWloader.elf is backwards-compatible with v1.0.5, v1.2, and v1.3.
>> "%UI%" echo E
if exist "X:\PSW\pswui.exe" ( start "" "X:\PSW\pswui.exe" "%UI%" "PSWloader - Firmware Update Required" ) else if exist "%~1\PSW\pswui.exe" ( start "" "%~1\PSW\pswui.exe" "%UI%" "PSWloader - Firmware Update Required" ) else if exist "%~d0\PSW\pswui.exe" start "" "%~d0\PSW\pswui.exe" "%UI%" "PSWloader - Firmware Update Required"
:v13_fw_hold
ping -n 10 127.0.0.1 >nul
goto v13_fw_hold
:v13_fw_ok
title PSWloader %PSWVER% - Windows Setup
echo.
echo   Welcome to PSWloader %PSWVER%
echo.
echo   Loading the PS5 drivers for Windows Setup ...
set "SRC=%~1"
if not defined SRC set "SRC=%~d0"
if /i not "%~d0"=="X:" (
  if not exist X:\PSW mkdir X:\PSW > nul 2>&1
  echo %SRC%> X:\psw-drv.ran
  copy /y "%~f0" X:\PSW\psw-drivers.cmd > nul 2>&1
  if exist X:\PSW\psw-drivers.cmd (call X:\PSW\psw-drivers.cmd %SRC% & exit /b !errorlevel!)
)
if not exist X:\psw-drv.ran echo %SRC%> X:\psw-drv.ran
set "LOG=X:\psw-drivers.log"
echo psw-drivers v2.7 src=%SRC% > %LOG%
reg add "HKLM\SYSTEM\Setup\MoSetup" /v AllowUpgradesWithUnsupportedTPMOrCPU /t REG_DWORD /d 1 /f >> %LOG% 2>&1
reg add "HKLM\SOFTWARE\Microsoft\Windows NT\CurrentVersion\AppCompatFlags\HwReqChk" /v HwReqChkVars /t REG_MULTI_SZ /d "SQ_CpuCoreCount=8\0SQ_CpuMhz=3500\0SQ_RamMB=8192\0SQ_SystemDiskSizeMB=100000\0SQ_SecureBootCapable=TRUE\0SQ_SecureBootEnabled=TRUE\0SQ_TpmVersion=2" /f >> %LOG% 2>&1
echo hwreqchk bypass exit !errorlevel! >> %LOG%
rem v2.7: status window in the look of the PSWloader windows (PSW\pswui.exe, plain Win32 - Windows PE has no PowerShell). This
rem console keeps working as before and is hidden while the window shows its lines; without pswui.exe nothing changes.
set "UI=X:\psw-ui.txt"
rem r6.2.25: stage WinPE helper binaries onto RAM disk (X:\PSW) so no tool locks %SRC% during BOT switch or reboot
if not exist X:\PSW mkdir X:\PSW > nul 2>&1
set "PSWUI=%SRC%\PSW\pswui.exe"
set "PSWSVC=%SRC%\PSW\pswsvc.exe"
if exist "%SRC%\PSW\pswui.exe" copy /y "%SRC%\PSW\pswui.exe" X:\PSW\pswui.exe > nul 2>&1 && set "PSWUI=X:\PSW\pswui.exe"
if exist "%SRC%\PSW\pswsvc.exe" copy /y "%SRC%\PSW\pswsvc.exe" X:\PSW\pswsvc.exe > nul 2>&1 && set "PSWSVC=X:\PSW\pswsvc.exe"
if exist "%SRC%\PSW\pswcks.exe" copy /y "%SRC%\PSW\pswcks.exe" X:\PSW\pswcks.exe > nul 2>&1
rem v3.0: F = full screen "Checking the system ..." until the test-signing check below is done
> "%UI%" echo F
>> "%UI%" echo I%SRC:~0,1%
>> "%UI%" echo HWelcome to PSWloader %PSWVER%
>> "%UI%" echo SLoading the PS5 drivers for Windows Setup
if exist "%PSWUI%" ( start "" "%PSWUI%" "%UI%" "PSWloader %PSWVER% - Windows Setup" "%SRC:~0,1%" & echo pswui started ^(%PSWUI%^) >> %LOG% )
rem v3.0 / v1.3.4: centralize ALL Setup/WinPE/driver/firmware logs into %SRC%\PSWLOGS\run-N (N=0..9)
set "LOGBASE=%SRC%\PSWLOGS"
if not exist "%LOGBASE%" md "%LOGBASE%" > nul 2>&1
if not exist "%LOGBASE%\firmware" md "%LOGBASE%\firmware" > nul 2>&1
set "RUNN=0"
if exist "%LOGBASE%\last-run.txt" set /p RUNN=<"%LOGBASE%\last-run.txt"
set /a "CHKRUN=RUNN" 2> nul
if not "!CHKRUN!"=="!RUNN!" set "RUNN=0"
set /a RUNN=(RUNN+1) %% 10
> "%LOGBASE%\last-run.txt" echo !RUNN!
set "RUNDIR=%LOGBASE%\run-!RUNN!"
if not exist "!RUNDIR!" md "!RUNDIR!" > nul 2>&1
> X:\PSW\run-dir.txt echo !RUNDIR!
> "!RUNDIR!\run.txt" ( echo PSWloader %PSWVER% Setup run !RUNN! & echo Date: %DATE% %TIME% & echo Source: %SRC% )
set "HIST=!RUNDIR!\psw-drivers.log"
echo setup start !RUNN! of 0-9, %DATE% %TIME% >> %LOG%
if exist "%PSWSVC%" ( "%PSWSVC%" hidetestmode >> %LOG% 2>&1 )
cd /d X:\
rem v1.4-beta-r3: pin BOT/HID-only PS5 Pro xHCI controllers (no UASPStor children) to 1 MSI on CPU 0 immediately
rem BEFORE checkts/spawnreboot/filterwim/xcopy; UASPStor controllers are skipped here and pinned after switchstick+usbcycle.
if exist "%PSWSVC%" (
  >> "%UI%" echo SConfiguring USB controllers ...
  "%PSWSVC%" xhcimsi %SRC:~0,1% --bot-only >> %LOG% 2>&1
  echo pswsvc xhcimsi pre-check exit !ERRORLEVEL! >> %LOG%
)
rem r6.2.25: fast-path test-signing check BEFORE slow drvload/USB work so NTFS sticks warm-restart immediately
set "NVRC=0"
if exist "%PSWSVC%" (
  "%PSWSVC%" checkts >> %LOG% 2>&1
  set "NVRC=!ERRORLEVEL!"
  echo pswsvc checkts exit !NVRC! >> %LOG%
)
if "!NVRC!"=="577" goto need_testsigning
copy /y %LOG% "!HIST!" > nul 2>&1
if "!NVRC!"=="0" del /q "%LOGBASE%\restarted-for-testsigning.txt" > nul 2>&1
rem v2.0: no TRIM in Windows Setup (RAM registry of Windows PE only; the installed Windows keeps TRIM)
fsutil behavior set DisableDeleteNotify 1 >> %LOG% 2>&1
reg add HKLM\SYSTEM\CurrentControlSet\Control\FileSystem /v DisableDeleteNotification /t REG_DWORD /d 1 /f >> %LOG% 2>&1
echo trim off exit !ERRORLEVEL! >> %LOG%
rem v1.7 / r6.2.25: USB selective suspend, USB 3 LPM (U1/U2), PCIe ASPM, and disk idle timeout off for WinPE
reg add HKLM\SYSTEM\CurrentControlSet\Services\USB /v DisableSelectiveSuspend /t REG_DWORD /d 1 /f >> %LOG% 2>&1
(
  powercfg -attributes 2a737441-1930-4402-8d77-b2bebba308a3 d4e98f31-5ffe-4ce1-be31-1b38b384c009 -ATTRIB_HIDE >> %LOG% 2>&1
  for %%S in (48e6b7a6-50f5-4782-a5d4-53bb8f07e226 d4e98f31-5ffe-4ce1-be31-1b38b384c009) do (
    powercfg /setacvalueindex SCHEME_CURRENT 2a737441-1930-4402-8d77-b2bebba308a3 %%S 0 >> %LOG% 2>&1
    powercfg /setdcvalueindex SCHEME_CURRENT 2a737441-1930-4402-8d77-b2bebba308a3 %%S 0 >> %LOG% 2>&1
  )
  powercfg /setacvalueindex SCHEME_CURRENT 501a4d13-42af-4429-9fd1-a8218c268e20 ee12f906-d277-404b-b6da-e5fa1a576df5 0 >> %LOG% 2>&1
  powercfg /setdcvalueindex SCHEME_CURRENT 501a4d13-42af-4429-9fd1-a8218c268e20 ee12f906-d277-404b-b6da-e5fa1a576df5 0 >> %LOG% 2>&1
  powercfg /setacvalueindex SCHEME_CURRENT 0012ee47-9041-4b5d-9b77-535fba8b1442 6738e2c4-e8a5-4a42-b16a-e040e769756e 0 >> %LOG% 2>&1
  powercfg /setdcvalueindex SCHEME_CURRENT 0012ee47-9041-4b5d-9b77-535fba8b1442 6738e2c4-e8a5-4a42-b16a-e040e769756e 0 >> %LOG% 2>&1
  powercfg /setactive SCHEME_CURRENT >> %LOG% 2>&1
  echo usb+pcie power saving off exit !ERRORLEVEL! >> %LOG%
)
if exist "%PSWSVC%" (
  "%PSWSVC%" usb2lpm %SRC:~0,1% >> %LOG% 2>&1
  echo pswsvc usb2lpm exit !ERRORLEVEL! >> %LOG%
)
copy /y %LOG% "!HIST!" > nul 2>&1
rem v1.4-PRE1.4: safe Bulk-Only Transport (pswbot.sys) default in WinPE with idle power management off
reg add HKLM\SYSTEM\CurrentControlSet\Services\UASPStor\Parameters /v EnableIdlePowerManagement /t REG_DWORD /d 0 /f >> %LOG% 2>&1
if exist X:\Windows\System32\drivers\USBSTOR.SYS (
  copy /y X:\Windows\System32\drivers\USBSTOR.SYS X:\Windows\System32\drivers\pswbot.sys > nul 2>&1
  echo winpe pswbot.sys copy exit !ERRORLEVEL! >> %LOG%
  reg add HKLM\SYSTEM\CurrentControlSet\Services\UASPStor /v ImagePath /t REG_EXPAND_SZ /d \SystemRoot\System32\drivers\pswbot.sys /f >> %LOG% 2>&1
)
if exist "%PSWSVC%" (
  >> "%UI%" echo SSwitching USB storage to safe mode ...
  "%PSWSVC%" switchstick %SRC:~0,1% >> %LOG% 2>&1
  echo pswsvc switchstick exit !ERRORLEVEL! >> %LOG%
)
copy /y %LOG% "!HIST!" > nul 2>&1
set "STICKDISK="
if exist "%PSWSVC%" for /f %%n in ('"%PSWSVC%" stickdisk %SRC:~0,1% 2^>nul') do set "STICKDISK=%%n"
if defined STICKDISK ( set /a "STICKNUM=STICKDISK" 2> nul & if not "!STICKNUM!"=="!STICKDISK!" set "STICKDISK=" )
if exist "%PSWSVC%" if defined STICKDISK (
  "%PSWSVC%" usbcycle !STICKDISK! >> %LOG% 2>&1
  copy /y %LOG% "!HIST!" > nul 2>&1
)
if exist "%PSWSVC%" (
  "%PSWSVC%" xhcimsi %SRC:~0,1% >> %LOG% 2>&1
  echo pswsvc xhcimsi exit !ERRORLEVEL! >> %LOG%
)
copy /y %LOG% "!HIST!" > nul 2>&1
rem v1.16 (PSWloader v1.3.4): hide unsupported Windows editions (Home Core* / Windows 10) from install.wim before Setup lists editions
if exist "%PSWSVC%" (
  >> "%UI%" echo SFiltering Windows editions ...
  "%PSWSVC%" filterwim %SRC:~0,1% >> %LOG% 2>&1
  set "FWRC=!ERRORLEVEL!"
  echo pswsvc filterwim exit !FWRC! >> %LOG%
  if "!FWRC!"=="2" >> "%UI%" echo SNote: Windows 11 Home is not supported - select Pro, Enterprise, or LTSC ^(non-N^).
  if "!FWRC!"=="3" >> "%UI%" echo WOnly unsupported Windows editions were found. Use Windows 11 Pro, Enterprise, or LTSC ^(non-N^).
  >> "%UI%" echo SChecking Secure Boot / CKS compatibility ...
  "%PSWSVC%" checkcks %SRC:~0,1% >> %LOG% 2>&1
  set "CKSRC=!ERRORLEVEL!"
  echo pswsvc checkcks exit !CKSRC! >> %LOG%
  if !CKSRC! GEQ 10 (
    if exist X:\PSW\cks-fallback.txt (
      set "CKSINFO="
      set /p CKSINFO=<X:\PSW\cks-fallback.txt
      if defined CKSINFO >> "%UI%" echo K!CKSINFO!
    ) else (
      >> "%UI%" echo KOLDBUILD^|unknown
    )
  )
)
copy /y %LOG% "!HIST!" > nul 2>&1
if exist "%PSWSVC%" if exist "%SRC%\PSW\drivers\pswloader-signing.cer" (
  "%PSWSVC%" addcert "%SRC%\PSW\drivers\pswloader-signing.cer" >> %LOG% 2>&1
  echo pswsvc addcert exit !ERRORLEVEL! >> %LOG%
)
where certutil > nul 2>&1 && for %%C in ("%SRC%\PSW\drivers\pswloader-signing.cer") do if exist %%C (
  certutil -f -addstore Root %%C >> %LOG% 2>&1
  certutil -f -addstore TrustedPublisher %%C >> %LOG% 2>&1
)
>> "%UI%" echo SLoading PS5 NVMe storage drivers ...
rem ps5nvmsi starts the M.2, only ps5m2flt hides the GameOS areas on it: never the first without the second
for %%I in (ps5nvmsi) do if exist "%SRC%\PSW\drivers\ps5m2flt\ps5m2flt.sys" if exist "%SRC%\PSW\drivers\%%I\%%I.inf" (
  drvload "%SRC%\PSW\drivers\%%I\%%I.inf" >> %LOG% 2>&1
  echo drvload %%I exit !ERRORLEVEL! >> %LOG%
  ping -n 3 127.0.0.1 > nul
)
copy /y %LOG% "!HIST!" > nul 2>&1
if exist "%PSWSVC%" if exist "%SRC%\PSW\drivers\ps5nvmsi\ps5nvmsi.sys" if exist "%SRC%\PSW\drivers\ps5m2flt\ps5m2flt.sys" (
  "%PSWSVC%" nvmeinit "%SRC%\PSW\drivers\ps5nvmsi\ps5nvmsi.sys" "%SRC%\PSW\drivers\ps5m2flt\ps5m2flt.sys" >> %LOG% 2>&1
  set "NVRC=!ERRORLEVEL!"
  echo pswsvc nvmeinit exit !NVRC! >> %LOG%
  copy /y %LOG% "!HIST!" > nul 2>&1
  if "!NVRC!"=="577" goto need_testsigning
)
rem nvmewatch also writes the USB boot settings of the new Windows, so it runs without the M.2 drivers too
if exist "%PSWSVC%" (
  start "" /b "%PSWSVC%" nvmewatch %SRC:~0,1% X:\Windows\System32\drivers\ps5nvmsi.sys X:\Windows\System32\drivers\ps5m2flt.sys > nul 2>&1
  echo nvmewatch started ^(nvmeinit !NVRC!^) >> %LOG%
)
rem v1.5: restart USB disks that report 0 bytes (stuck USB SSD bridges), before pswdisk and before Setup lists the disks
if exist "%PSWSVC%" ( "%PSWSVC%" usbreset >> %LOG% 2>&1 )
xcopy /e /i /y "%SRC%\PSW\drivers" X:\PSWDRV\ >> %LOG% 2>&1
copy /y %LOG% "!HIST!" > nul 2>&1
if exist X:\PSWDRV\pswdisk\pswdisk.sys (
  set "STICKDISK="
  if exist "%PSWSVC%" for /f %%n in ('"%PSWSVC%" stickdisk %SRC:~0,1% 2^>nul') do set "STICKDISK=%%n"
  if defined STICKDISK ( set /a "STICKNUM=STICKDISK" 2> nul & if not "!STICKNUM!"=="!STICKDISK!" set "STICKDISK=" )
  if not defined STICKDISK (
    rem fallback: the disk that holds this stick: the "*" row of "detail volume", same layout in every language: * Disk N
    (echo select volume %SRC:~0,1%& echo detail volume) > X:\psw-vol.txt
    diskpart /s X:\psw-vol.txt > X:\psw-vol.out 2>&1
    rem way A: the selected disk row starts with "*" - first token "*", third token the number (word 2 = the localized word for Disk - matches any localized diskpart output)
    for /f "usebackq tokens=1-3" %%a in ("X:\psw-vol.out") do if "%%a"=="*" if not defined STICKDISK set "STICKDISK=%%c"
    rem way B: findstr (not every Windows PE has it)
    if not defined STICKDISK for /f "tokens=3" %%c in ('findstr /b /c:"* " X:\psw-vol.out 2^>nul') do if not defined STICKDISK set "STICKDISK=%%c"
    rem only a plain number counts
    if defined STICKDISK ( set /a "STICKNUM=STICKDISK" 2> nul & if not "!STICKNUM!"=="!STICKDISK!" ( echo setup stick: "!STICKDISK!" is not a disk number >> %LOG% & set "STICKDISK=" ) )
    echo ---- detail volume of the stick: >> %LOG%
    type X:\psw-vol.out >> %LOG%
  )
  if defined STICKDISK (
    reg add HKLM\SYSTEM\CurrentControlSet\Services\pswdisk /v ExcludeDisk /t REG_DWORD /d !STICKDISK! /f >> %LOG% 2>&1
    echo setup stick = disk !STICKDISK! - left as USB disk >> %LOG%
    rem v2.1: one unbuffered sector read from the stick periodically so Windows Setup never stalls on stick idle
    start "" /b "%PSWSVC%" keepawake !STICKDISK! > nul 2>&1
    echo keepawake started for disk !STICKDISK! >> %LOG%
  ) else echo setup stick disk not found - all USB disks are reported as internal >> %LOG%
  echo   Preparing the USB disks ...
  >> "%UI%" echo SPreparing the USB disks
  "%PSWSVC%" start pswdisk X:\PSWDRV\pswdisk\pswdisk.sys >> %LOG% 2>&1
  echo pswsvc start pswdisk exit !ERRORLEVEL! >> %LOG%
  rem v1.6: the stick detection above already started the Virtual Disk Service, which keeps the bus type it read before
  rem pswdisk ran (USB) - stop it, so diskpart and Windows Setup read the disks again with pswdisk active
  "%PSWSVC%" stop vds >> %LOG% 2>&1
  reg query HKLM\SYSTEM\CurrentControlSet\Services\pswdisk >> %LOG% 2>&1
  copy /y %LOG% "!HIST!" > nul 2>&1
)
>> "%UI%" echo SLooking for the disks
rem single diskpart call (rescan + list disk) to avoid 3x VDS startup delay on slow USB sticks
(echo rescan& echo list disk) > X:\psw-ld.txt
diskpart /s X:\psw-ld.txt > X:\psw-ld2.out 2>&1
type X:\psw-ld2.out >> %LOG%
copy /y %LOG% "!HIST!" > nul 2>&1
rem v2.5: the target must be a second disk - Windows cannot be installed onto the drive Setup runs from,
rem and that drive stays a USB disk for Setup. Count the other disks of 1 GB or more and say so in the window when there
rem is none. v2.6: the status can be two words and the unit is translated (Russian: "Disk 1  V seti  465 Gbait"),
rem so the size is the first number whose next word starts with G or T (GB, Go, Gbait, TB, To ...), wherever it stands.
set "OTHER=0"
for /f "usebackq tokens=1-9" %%a in ("X:\psw-ld2.out") do (
  set "DN=%%b" & set "DNUM=" & set /a "DNUM=DN" 2> nul
  if "!DNUM!"=="!DN!" if not "!DN!"=="!STICKDISK!" (
    set "PREV=" & set "BIG="
    for %%t in (%%c %%d %%e %%f %%g %%h %%i) do (
      set "T=%%t"
      if defined PREV if /i "!T:~0,1!"=="G" set "BIG=1"
      if defined PREV if /i "!T:~0,1!"=="T" set "BIG=1"
      set "PREV=" & set "N=" & set /a "N=T" 2> nul
      if "!N!"=="!T!" set "PREV=1"
    )
    if defined BIG set /a OTHER+=1
  )
)
echo other disks of 1 GB or more: !OTHER! >> %LOG%
if defined STICKDISK if "!OTHER!"=="0" if exist "%PSWSVC%" (
  >> "%UI%" echo SRetrying USB port recovery ...
  echo no target disk yet - running automatic deep USB recovery >> %LOG%
  "%PSWSVC%" usbreset --deep %SRC:~0,1% >> %LOG% 2>&1
  "%PSWSVC%" stop vds >> %LOG% 2>&1
  (echo rescan& echo list disk) > X:\psw-ld.txt
  diskpart /s X:\psw-ld.txt > X:\psw-ld2.out 2>&1
  type X:\psw-ld2.out >> %LOG%
  set "OTHER=0"
  for /f "usebackq tokens=1-9" %%a in ("X:\psw-ld2.out") do (
    set "DN=%%b" & set "DNUM=" & set /a "DNUM=DN" 2> nul
    if "!DNUM!"=="!DN!" if not "!DN!"=="!STICKDISK!" (
      set "PREV=" & set "BIG="
      for %%t in (%%c %%d %%e %%f %%g %%h %%i) do (
        set "T=%%t"
        if defined PREV if /i "!T:~0,1!"=="G" set "BIG=1"
        if defined PREV if /i "!T:~0,1!"=="T" set "BIG=1"
        set "PREV=" & set "N=" & set /a "N=T" 2> nul
        if "!N!"=="!T!" set "PREV=1"
      )
      if defined BIG set /a OTHER+=1
    )
  )
  echo other disks after deep USB recovery: !OTHER! >> %LOG%
  copy /y %LOG% "!HIST!" > nul 2>&1
)
rem v1.6: leave Virtual Disk Service running after the post-pswdisk rescan so Windows Setup's Callback_GatherDiskInfo
rem never hits RPC_S_SERVER_UNAVAILABLE (0x800706BA) when reading disks.
if defined STICKDISK if "!OTHER!"=="0" (
  echo.
  echo   Only the installer drive was found. Windows cannot be installed onto the drive
  echo   it starts from. Connect a second, empty drive ^(USB SSD/HDD or the internal M.2;
  echo   no partitions, no formatting^), switch the console off and start PSWloader again
  echo   from GameOS.
  echo.
  >> "%UI%" echo WOnly the installer drive was found. Windows cannot be installed onto
  >> "%UI%" echo Wthe drive it starts from. Connect a second, empty drive ^(USB SSD/HDD
  >> "%UI%" echo Wor the internal M.2; no partitions, no formatting^), switch the console
  >> "%UI%" echo Woff and start PSWloader again from GameOS.
)
rem v2.3: corner text out of the stick's boot.wim (first start only; background, Setup does not wait)
rem v1.3: copy the signed CKS .cip (PSW\cks) + installing.flag onto the target ESP that Windows Setup creates (pswcks.exe v1.3, RAM-staged)
if exist X:\PSW\pswcks.exe ( start "" X:\PSW\pswcks.exe "%SRC%" ) else if exist "%SRC%\PSW\pswcks.exe" start "" "%SRC%\PSW\pswcks.exe" "%SRC%"
if exist "%PSWSVC%" (
  >> "%UI%" echo SScanning drives, ports and speed
  "%PSWSVC%" probedrives %SRC:~0,1% >> %LOG% 2>&1
  "%PSWSVC%" sysinfo %SRC:~0,1% >> %LOG% 2>&1
)
copy /y %LOG% "!HIST!" > nul 2>&1
if exist X:\Windows\Panther\setupact.log copy /y X:\Windows\Panther\setupact.log "!RUNDIR!\x-setupact.log" > nul 2>&1
if exist X:\Windows\INF\setupapi.dev.log copy /y X:\Windows\INF\setupapi.dev.log "!RUNDIR!\x-setupapi.dev.log" > nul 2>&1
>> "%UI%" echo L
set "FORCE_CONT=0"
if defined STICKDISK if "!OTHER!"=="0" if exist "%PSWSVC%" (
  del /f /q X:\PSW\notarget-action.txt X:\PSW\notarget-busy.flag > nul 2>&1
  >> "%UI%" echo T
  echo waiting for target drive ^(Setup paused until a drive appears or user chooses action^) >> %LOG%
  copy /y %LOG% "!HIST!" > nul 2>&1
  call :wait_target
)
> X:\PSW\setup-launched.flag echo 1
if exist "%PSWSVC%" (
  set "UW=x" & if defined STICKDISK set "UW=!STICKDISK!"
  start "" /b cmd /c ""%PSWSVC%" usbwatch !UW! >> "!RUNDIR!\usbwatch.log" 2>&1"
  echo usbwatch started ^(post-target, setup-safe^) >> %LOG%
)
>> "%UI%" echo N
set "UIW=0"
if "!NVRC!"=="577" set "UIW=1"
if defined STICKDISK if "!OTHER!"=="0" set "UIW=1"
if "!UIW!"=="0" >> "%UI%" echo DReady - go on in the Windows Setup window.
if "!UIW!"=="1" >> "%UI%" echo E
if "!NVRC!"=="577" ( echo   Restart needed - see above. ) else if defined STICKDISK if "!OTHER!"=="0" ( echo   Plug in a second drive - see above. ) else ( echo   Ready - go on in the Windows Setup window. This window can stay open. )
exit /b 0
:wait_target
ping -n 3 127.0.0.1 > nul
"%PSWSVC%" counttargets %SRC:~0,1% > nul 2>&1
if errorlevel 1 (
  echo target drive appeared - refreshing disks and continuing into Setup >> %LOG%
  > X:\PSW\notarget-busy.flag echo 1
  ping -n 3 127.0.0.1 > nul
  "%PSWSVC%" usbreset >> %LOG% 2>&1
  if defined STICKDISK "%PSWSVC%" prepusb !STICKDISK! >> %LOG% 2>&1
  "%PSWSVC%" stop vds >> %LOG% 2>&1
  (echo rescan& echo list disk) > X:\psw-ld.txt
  diskpart /s X:\psw-ld.txt > X:\psw-ld2.out 2>&1
  type X:\psw-ld2.out >> %LOG%
  "%PSWSVC%" probedrives %SRC:~0,1% >> %LOG% 2>&1
  copy /y %LOG% "!HIST!" > nul 2>&1
  del /f /q X:\PSW\notarget-busy.flag X:\PSW\notarget-action.txt > nul 2>&1
  set "OTHER=1"
  >> "%UI%" echo t
  exit /b 0
)
if exist X:\PSW\notarget-action.txt (
  set "NTA="
  set /p NTA=<X:\PSW\notarget-action.txt
  del /f /q X:\PSW\notarget-action.txt > nul 2>&1
  if /i "!NTA!"=="rescan" (
    echo user requested deep USB rescan >> %LOG%
    > X:\PSW\notarget-busy.flag echo 1
    "%PSWSVC%" usbreset --deep %SRC:~0,1% >> %LOG% 2>&1
    "%PSWSVC%" stop vds >> %LOG% 2>&1
    (echo rescan& echo list disk) > X:\psw-ld.txt
    diskpart /s X:\psw-ld.txt > X:\psw-ld2.out 2>&1
    type X:\psw-ld2.out >> %LOG%
    "%PSWSVC%" probedrives %SRC:~0,1% >> %LOG% 2>&1
    copy /y %LOG% "!HIST!" > nul 2>&1
    del /f /q X:\PSW\notarget-busy.flag > nul 2>&1
  ) else if /i "!NTA!"=="continue" (
    echo user chose continue anyway without target drive >> %LOG%
    set "FORCE_CONT=1"
    >> "%UI%" echo t
    exit /b 0
  ) else if /i "!NTA!"=="shutdown" (
    echo user chose shut down from no-target screen >> %LOG%
    copy /y %LOG% "!HIST!" > nul 2>&1
    ping -n 30 127.0.0.1 > nul
  )
)
goto wait_target
:need_testsigning
if "!NVRC!"=="577" (
    set "BCDOK="
    if exist "%SRC%\EFI\Microsoft\Boot\CiPolicies\Active\{C8424424-16CB-4E5F-A0D9-4B7DDF387BFE}.cip" (
      if not exist "%SRC%\PSW\cks" mkdir "%SRC%\PSW\cks" > nul 2>&1
      move /y "%SRC%\EFI\Microsoft\Boot\CiPolicies\Active\{C8424424-16CB-4E5F-A0D9-4B7DDF387BFE}.cip" "%SRC%\PSW\cks\" >> %LOG% 2>&1
      echo v1.3: CKS policy moved from the stick ESP to PSW\cks - Windows Setup needs test signing >> %LOG%
    )
    echo TESTSIGNING is OFF in WinPE - enabling testsigning in stick BCD for next boot >> %LOG%
    echo.
    echo   Test signing was off in this start, so Windows Setup cannot see the disks yet.
    echo   It is switched on now. Close Windows Setup with X and confirm: the console
    echo   restarts into Windows Setup, and the disks are there.
    echo.
    for %%B in ("%SRC%\efi\microsoft\boot\bcd" "%SRC%\boot\bcd") do if exist %%B (
      bcdedit /store %%B /set {default} testsigning on >> %LOG% 2>&1
      if not errorlevel 1 set "BCDOK=1"
      bcdedit /store %%B /set {default} disabledynamictick yes >> %LOG% 2>&1
      bcdedit /store %%B /set {7619dcc9-fafe-11d9-b411-000476eba25f} testsigning on >> %LOG% 2>&1
      if not errorlevel 1 set "BCDOK=1"
      bcdedit /store %%B /set {7619dcc9-fafe-11d9-b411-000476eba25f} disabledynamictick yes >> %LOG% 2>&1
      bcdedit /store %%B /set {bootmgr} testsigning on >> %LOG% 2>&1
      echo bcdedit %%B exit !ERRORLEVEL! ^(BCDOK=!BCDOK!^) >> %LOG%
    )
    copy /y %LOG% "!HIST!" > nul 2>&1
    rem v3.0/r6.2.25: spawn truly detached RAM-resident reboot helper (0 inherited handles -> RunSynchronous exits
    rem cleanly, NTFS volumes flushed, wpeutil reboot + NtShutdownSystem watchdog guarantees warm re-entry).
    if defined BCDOK if not exist "%LOGBASE%\restarted-for-testsigning.txt" (
      > "%LOGBASE%\restarted-for-testsigning.txt" echo %DATE% %TIME%
      >> "%UI%" echo R
      echo restart needed - testsigning enabled, spawning detached RAM reboot helper >> %LOG%
      copy /y %LOG% "!HIST!" > nul 2>&1
      if exist "%PSWSVC%" (
        "%PSWSVC%" spawnreboot %SRC:~0,1% >> %LOG% 2>&1
        copy /y %LOG% "!HIST!" > nul 2>&1
        exit /b 0
      )
      start "" wpeutil reboot
      copy /y %LOG% "!HIST!" > nul 2>&1
      exit /b 0
    )
    echo no automatic restart ^(BCD changed: !BCDOK!, restarted before: see PSWLOGS\restarted-for-testsigning.txt^) >> %LOG%
    rem only when the restart could not be started: the old notice in the small window
    > "%UI%" echo HRestart needed
    >> "%UI%" echo WTest signing was off in this start, so Windows Setup cannot see the disks.
    >> "%UI%" echo WPSWloader has switched it on. Close Windows Setup with its X and confirm:
    >> "%UI%" echo Wthe console restarts into Windows Setup, and the disks are there.
    >> "%UI%" echo E
    exit /b 0
)
exit /b 0
