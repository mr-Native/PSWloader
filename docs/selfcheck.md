# Encrypted Diagnostics & Problem Reporting

Open the **PSWloader Dashboard** and go to **Settings → Support**:

- **Share anonymous diagnostics (toggle):** keeps periodic encrypted diagnostics and lightweight heartbeats active in the background so issues can be diagnosed proactively.
- **Share One Time Diagnostics to report Problems (`Send once`):** shown only when ongoing diagnostics are turned off. Sends a single end-to-end encrypted diagnostic report (RSA-4096-OAEP-SHA256 + AES-256-GCM) to the PSWloader server without enabling ongoing background diagnostics. The page shows whether the encrypted upload succeeded and reveals your 16-character **Diagnostics ID** once the server confirms receipt.
- **No ID before first upload:** a Diagnostics ID is only created and shown after the server has actually received at least one encrypted report from the console. It is randomly generated with no personal meaning and is safe to share publicly in a GitHub issue or Discord ticket.

Include your 16-character **Diagnostics ID** when opening a GitHub issue or Discord ticket.

## What is removed before sending

Personal details are stripped locally before encryption: user and computer names, Wi-Fi names, MAC addresses, device/disk/monitor serial numbers, Windows product ID, account SIDs, LAN IPv4 addresses, and e-mail addresses. The server never stores raw client IP addresses (only the country code is resolved in RAM).

## What is included

- console model/board/GPU/security info, UEFI/BIOS and Windows version (original locale recorded; collected logs/checks formatted in English)
- PCIe topology (VEN/DEV/SUBSYS, class, driver, MSI limit, status) and serial-scrubbed display EDID
- PSWloader drivers, registry settings, boot configuration (`bcdedit`), disks and drive check results
- UEFI system check (`PS5DIAG.LOG`) and firmware logs from the EFI partition
- System, Application and Setup event log summaries of the last 14 days
- PSWloader setup/update logs, crash summaries and `dxdiag`
- background log (`watch/`)

## Offline fallback

If the console has no internet connection or the diagnostics server is unreachable, **Create manual Support zip** automatically appears under **Settings → Support** (or run `C:\PSWloader\selfcheck\PSWSelfCheck.cmd` as administrator). This creates the anonymized Support zip locally under `C:\PSWloader\selfcheck\results\` so you can attach it manually to your GitHub issue or Discord ticket.

If Windows does not boot or shows a black screen, create an empty `pswloader.txt` in the root folder of a FAT32 USB drive, run `PSWloader.elf`, wait 1-2 minutes, and attach `pswloader.txt` to your report.
