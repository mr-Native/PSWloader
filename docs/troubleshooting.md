# Troubleshooting & Logs

## Reporting a problem

Please open an issue with your console model (e.g. CFI-2016), system software version, TV/monitor model and the matching log:

1. **Windows is installed and reaches the desktop:** open **PSWloader Dashboard → Settings → Support**. Make sure **Share anonymous diagnostics** is enabled (or, if disabled, click **Share One Time Diagnostics to report Problems** / `Send once`). After it confirms the end-to-end encrypted upload succeeded, include your **16-character Diagnostics ID** in your GitHub issue or Discord ticket. The ID is randomly generated with no personal meaning and is safe to share publicly. (No ID is generated or shown until the server confirms your first encrypted report. If your console is offline or the server cannot be reached, **Create manual Support zip** automatically appears on the same page.)
2. **Windows is not installed yet or does not reach the desktop (black screen, stuck, reboot to GameOS, missing disks):**
   - Format any USB drive as **FAT32** (can be your installer drive if it is FAT32).
   - Create an empty file named **`pswloader.txt`** in the root folder of that drive.
   - Plug the drive into the PS5, run `PSWloader.elf` and wake the console as usual. If nothing appears on screen, wait about 1-2 minutes and power the console off.
   - Attach **`pswloader.txt`** to your issue. PSWloader automatically logs everything from payload start through wake-up and UEFI boot (console/hardware, PCIe devices, display/EDID, detected disks, missing files and error details) into that file.

## Known issues

### Windows Setup shows "Install driver to show hardware" (no keyboard and mouse)
Fixed in v1.2. With v1.1: if Windows Setup asks for a driver and keyboard and mouse do not work, do one **cold restart**:
switch the console off, start `PSWloader.elf` again from GameOS and pick the USB installer drive with `DEL` on the
PSWloader screen.

This only happens when a Windows installation already existed (the firmware found it) and Windows Setup was started
through *Boot once from ...* in the Boot Manager, usually after the restart an NTFS USB installer drive asks for.

## Common issues

### Black screen / No Signal in Windows
Press the console power button **3× within 5 seconds** to trigger **Blind Display Rescue**. It resets the display output to safe defaults and reboots automatically.

### Console falls back to GameOS when waking after starting PSWloader.elf (Rest Mode LED phases)
After starting `PSWloader.elf`, the PS5 goes through **4 LED phases** while entering Rest Mode:
1. **Solid white LED** (the DualSense turns off first, the console stays white)
2. **Solid orange LED** (initial transition)
3. **Blinking orange LED** (Rest Mode transition in progress)
4. **Solid orange LED again** (Rest Mode transition complete)

Wait until **Phase 4** (when the orange LED stops blinking and stays solid again) before pressing the **PS button** to wake the console. Waking during phases 1-3 aborts boot and sends the console back to GameOS. This is especially easy to miss if your PS5 is placed behind a TV or monitor.

### The console crashes back to GameOS after starting PSWloader.elf, or does not enter rest mode
kstuff and etaHEN change the system kernel. They are not compatible with PSWloader (as with PS5 Linux): after the
hypervisor step the console crashes (kernel panic, it restarts into GameOS) or stays awake. Since release 2026-12-01
`PSWloader.elf` stops with a message when one of them is running. Remove kstuff and etaHEN from your autoload (other
payloads such as FTP can stay), restart the console and start `PSWloader.elf` again.

### No disks listed in Windows Setup
The PS5 storage drivers in Windows Setup need test signing in the boot entry of the USB installer drive. On a FAT32
drive PSWloader sets it by itself. On an NTFS drive (Rufus) PSWloader sets it in the first start and restarts the console once
by itself; after that the disks are listed. A drive written as a read-only image (for example Etcher with the
ISO as is) cannot be changed: write it again with Rufus (FAT32 or NTFS) and extract `pswloader-v*-Install-Files.zip`
onto it. Windows cannot be installed onto the drive that holds the installer. You need a second, empty drive
(Windows To Go is not supported). Connect it before you start PSWloader; a drive added while Setup runs needs a cold start through
GameOS. If the disks are still missing, see *Reporting a problem* above.

### Windows stays on "Just a moment..." for a long time
Before the first sign-in PSWloader installs the PS5 drivers. This usually takes 5-10 minutes. After 20 minutes it is
stopped, and Windows continues to the sign-in. If the installation fails or is stopped, run **Share One Time Diagnostics to report Problems** under **PSWloader Dashboard → Settings → Support** (or run `C:\PSWloader\selfcheck\PSWSelfCheck.cmd` offline as administrator) and include your Diagnostics ID.
Logs: `C:\PSWSetup\logs` and `C:\Windows\Setup\Scripts\psw-setupcomplete.log`.

### Windows Update broke a driver
PSWloader keeps Windows Update from replacing PS5 drivers. If a big Windows update resets something, open the PSWloader Dashboard, run a health check and use *Troubleshoot*, or run the updater again.
