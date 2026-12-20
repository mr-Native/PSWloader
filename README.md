<img alt="PSWloader - native Windows 11 on the PS5" src="docs/img/pswloader-banner.svg">

<p>
  <a href="https://discord.gg/ZjMVUx9AzB"><img alt="Discord" src="docs/img/badge-discord.svg"></a>
  <a href="https://x.com/mrNative_"><img alt="X" src="docs/img/badge-x.svg"></a>
</p>

# PSWloader

Native Windows 11 on the PlayStation 5.

PSWloader is a payload that boots a custom UEFI firmware on the PS5. The firmware starts the normal Windows Boot
Manager, and Windows runs directly on the console's hardware, no virtual machine.
The Windows kernel is used as Microsoft ships it, PatchGuard stays on, and Windows runs with Secure Boot and TPM 2.0 on and test mode off. The PS5-specific parts are the firmware, the ACPI tables and a set of Windows drivers.

## Supported PS5 System Software

- **10.00 – 13.60:** Tested and running stable 
- **8.xx – 9.xx:** Not supported - does not work due to missing bypervisor-reborn / upstream support.
- **3.00 – 7.61:** Technically implemented in the payload, but **not officially supported**, previous tests have shown that there are technical challenges that cannot be investigated without physical hardware.

## Features

- Latest stock Windows 11 from the official Microsoft ISO
- Secure Boot and TPM 2.0 on, test mode off: the PS5 drivers are signed with PSWloader's own key (Custom Kernel Signers)
- GPU driver (AMD Oberon, AMD Viola on PS5 Pro): 6 GB default dedicated VRAM (10.33 GB GPU pool), DirectX 11, DirectX 12 Ultimate (Feature Level 12_2), Vulkan, OpenGL 4.6, PCVR / VR support (Vulkan ICD, H.264 hardware encoder, ADL) and optional all 40 GPU compute units on PS5 Fat/Slim
- HDMI output with HDMI audio, high-refresh TMDS (up to 600 MHz), DisplayID 1.3/2.0 and native HDMI 2.1 FRL (4K@100 / 4K@120 on FLAVA3)
- All 8 CPU cores / 16 threads; Windows power plans set the CPU clock, boost up to about 3.5 GHz
- Install to an internal M.2 SSD or a USB drive
- Wired Ethernet, on-board Wi-Fi (2.4 GHz / 5 GHz), Bluetooth, USB devices
- Console power button controls: 1× short press = reboot, hold ≥ 2 s = clean shutdown, 3× within 5 s = blind Display Rescue, 5× within 5 s = reboot to UEFI Boot Manager
- Automatic fan control, power profiles *Performance* and *Efficiency*
- Firmware setup with boot order, display and power settings and a system check
- Restart from Windows boots straight back into Windows, without GameOS
- **PSWloader Dashboard** in Windows (English, Deutsch, Español, Français, 简体中文): hardware overview with live DXGI VRAM readout, power profiles, fan curve, 40 GPU compute units switch, console light colour, health check with integrated troubleshooting & crash clearing, support zip and in-app updates

PSWloader is tested and built on a PS5 Fat with system software 13.60.

## Requirements

- A PS5 (Fat / Slim / Pro) that can run payloads through a Payload Manager
- **Installer drive:** USB drive (16 GB or more) for the official Windows 11 ISO — at least a **USB 3.0 flash drive** is recommended. Slower USB 2.0 drives can work technically, but may cause very long installation times or setup timeouts.
- **Windows 11 Pro, Enterprise (including LTSC 2024) or Education.** Windows 11 Home cannot use PSWloader's own driver signature (Custom
  Kernel Signers is not available on Home).
- **Target drive:** A **second** drive for Windows — an **internal M.2 SSD** or an external **USB SSD** is strongly recommended. Other USB drives (such as flash drives or HDDs) can work technically, but may lead to very slow installation, poor performance, or stability issues. **Note:** An internal M.2 SSD cannot hold PS5 GameOS M.2 Extended Storage games and Windows at the same time — move any games on that M.2 SSD back to Console Storage (or another USB drive) in GameOS before installing Windows onto it.
- Windows To Go is **not** supported
- HDMI display and USB keyboard

## Installation

Before starting, configure these two **PS5 GameOS settings**:
- **Settings → System → Power Saving → Features Available in Rest Mode → Supply Power to USB Ports → Always**
- **Settings → System → HDMI → Enable HDMI Device Link → Off**

Download the files from the [latest release](../../releases/latest).

1. Write the Windows 11 ISO to the USB drive (using Rufus or another flashing tool). In Rufus, uncheck all options in the *Customize Windows installation?* window.
2. Extract `pswloader-v*-Install-Files.zip` to the root of the USB drive.
3. Install **PSWloader** directly from the Payload Manager catalog (**Loaders → PSWloader**, synced automatically from the latest stable release) — or copy `PSWloader.elf` manually into your Payload Manager folder (required for pre-releases/betas).
4. Plug in the Windows USB installer drive and your target drive, then start **PSWloader.elf**. When the orange light stays on, wake the console.
5. On the PSWloader screen press `DEL` and pick the Windows USB installer drive. On an NTFS drive the console restarts once by itself.
6. Install Windows as usual. If Setup asks about an upgrade, choose **No**. On the internal M.2 SSD, ignore the two tiny reserved partitions (~33 MB and ~17 MB) - they belong to PlayStation (GameOS) and must stay untouched; only delete any other existing partitions and install into the unallocated space. **Warning:** If the M.2 SSD was used as PS5 **M.2 Extended Storage**, its games will be erased — move them off in GameOS first.
7. Setup restarts come back through PSWloader by themselves and Setup continues automatically (you can unplug the USB installer drive after the first restart). If a restart ever ends in GameOS, start **PSWloader.elf** again.
8. Before the first sign-in Windows shows **"Just a moment..."** while all PS5 drivers and tools install automatically. This usually takes 5-15 minutes; do not switch the console off. On the first sign-in, confirm the restart prompt to activate all drivers.
9. Press `ESC` on the PSWloader screen to open the UEFI menu: under *Boot → Boot order*, move the installed Windows drive to the top if needed. Optionally turn on **Fast boot** (shorter start screen).

**Please read carefully (Kernel Anti-Cheat Games):**
PSWloader runs Windows the way it is meant to run: with Secure Boot, TPM 2.0 (a software TPM in the firmware) and its own signed drivers (Custom Kernel Signers, CKS) - no test mode. Most anti-cheat systems, such as Easy Anti-Cheat, BattlEye or Vanguard, still refuse these drivers because they only trust drivers signed through Microsoft's developer program, which costs a few hundred euros every year. If you would like to see anti-cheat games on PSWloader one day, you can help cover this via [Buy Me a Coffee](https://buymeacoffee.com/mrnative). Please keep in mind: this is the hurdle we know about today - once it is cleared, we can look at whatever technical hurdles come next, so there is no guarantee that it will work.

PSWloader does not write to the console's flash or to internal Console Storage / savegames. On the internal M.2 SSD Windows only sees the area
behind GameOS, and writes into the GameOS area are blocked. However, installing Windows onto an M.2 SSD **cannot** share it with GameOS M.2 Extended Storage games — move those games off in GameOS first, and back up anything important before installing anyway.

## Troubleshooting

Fixes for common problems, known issues and how to collect logs (**Support zip** in Windows or an empty `pswloader.txt` on a FAT32 USB drive if Windows does not start) are in **[docs/troubleshooting.md](docs/troubleshooting.md)**.

## Updating an existing installation

**From v1.2 or older to v1.3: install Windows again.** v1.3 changes how Windows starts (Secure Boot, TPM 2.0, signed
drivers), so an older installation cannot be updated in place. Back up your files, then follow the installation steps
above with the new files. The v1.3 `PSWloader.elf` still starts older installations until you have reinstalled.

**From v1.3 on**, PSWloader checks for a new release when you sign in and offers to install it, and the PSWloader
Dashboard can look for updates too (see [docs/updating.md](docs/updating.md)). Later firmware updates come with the
update and need no new `PSWloader.elf`; replace the ELF only when a release says so.


## Support

If you enjoy this project and want to support my work, I'd be really happy if you bought me a coffee: https://buymeacoffee.com/mrnative

If you're a content creator showcasing PSWloader, it would be great if you could link this GitHub repository as well as my [Buy Me a Coffee](https://buymeacoffee.com/mrnative) page and give it a quick mention.

**Thanks to our Supporters!:** [melongasoil](https://instagram.com/melongasoil), nolla58, blackie chan, [Raiyan Hussain](https://buymeacoffee.com/raiyanhuss7), [the_mentoe](https://x.com/the_mentoe), W, Davuuud, Matrixburn & all other supporters

## Building from source

- **Firmware**: EDK2 at `ec82c96152507d64055a8965fe261fb9aaca3279` with `firmware/edk2/*.diff` applied, then
  `EDK2=/path/to/edk2 firmware/build-vN.sh <version>`. Stage 1: `firmware/build-bootstrap.py`.
- **Payload**: [ps5-linux-loader](https://github.com/ps5-linux/ps5-linux-loader) at `14276a7` plus
  `pswloader/pswloader-v1.3-from-upstream-14276a7.patch`, built with the ps5-payload-sdk.
- **Drivers**: `drivers/<name>/build.sh` (clang and lld-link against the WDK NuGet packages). Release builds are signed
  with PSWloader's Custom Kernel Signers key, which is not part of the repository; for your own builds use your own key
  and Secure Boot keys.
- **Installer**: `installer/launcher/build.sh` and `installer/tools/make-payload.py`.

## Credits

- [PS5 Linux](https://github.com/ps5-linux) and [ps5-linux-loader](https://github.com/ps5-linux/ps5-linux-loader)
- [amdgpu-wddm](https://github.com/D-Ogi/amdgpu-wddm) by D-Ogi, the base of the GPU driver
- [ps5-hackintosh](https://github.com/rodri0x/ps5-hackintosh)
- [ps5-payload-sdk](https://github.com/ps5-payload-dev/sdk)
- [EDK2](https://github.com/tianocore/edk2), [LVGL](https://github.com/lvgl/lvgl) and
  [LvglPkg](https://github.com/hamitcan99/LvglPkg)
- The Linux `amdgpu` driver, Mesa, DXVK and vkd3d-proton

### How it was made

This project was developed with Claude doing the heavy lifting. Claude had full control of a hardware lab around the
console: it could cut the PS5's power through a smart plug and read its power draw live, press the console's power
button with a Fingerbot, watch the HDMI output through a capture card, start payloads in GameOS remotely and log into
Windows over SSH. With no serial port on the PS5, early firmware stages reported their progress as patterns in the
power draw. Every hardware detail in this repository was measured on the console this way.

## License

PolyForm Noncommercial 1.0.0 (no commercial use), see [LICENSE](LICENSE). Exceptions are marked in the files: `drivers/ps5gbe`, `drivers/ps5pwr`, `drivers/ps5wifi`, `drivers/ps5btx`
and `firmware/atom-host/kmd-*.h` are GPL-2.0-only, `firmware/ps5-led.h` is GPL-2.0-only or PolyForm Noncommercial, the payload patch is GPL-3.0, and the GPU driver keeps the PolyForm
Noncommercial license of amdgpu-wddm. Third-party components and their licenses are listed in
[THIRD-PARTY.md](THIRD-PARTY.md).

Windows is a trademark of Microsoft. PlayStation and PS5 are trademarks of Sony Interactive Entertainment. This project
is not affiliated with either.
