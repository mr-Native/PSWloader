/* SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
 * pswsvc v1.14 (PSWloader; v1.14: nvmeinit in Windows PE only with test signing - Windows PE has no Custom Kernel Signers
 *   licence, so Secure Boot alone cannot load the PS5 drivers there and the filters would only take the disks away; v1.13: nvmewatch also makes USB disks run BOT in the target - UASPStor -> pswbot.sys) - small helper for Windows Setup's Windows PE, which has no sc.exe and no pnputil restart:
 *   pswsvc.exe start <name> <full path to .sys>   create (or update) and start a kernel-driver service (pswdisk)
 *   pswsvc.exe usbreset                          restart every USB disk that reports 0 bytes
 *   pswsvc.exe diskcheck <n> <text>              v1.4: exit 0 only if \\.\PhysicalDrive<n> has a size, its vendor/product
 *                                                contains <text> and it is not the internal M.2 (v1.10: NVMe bus, any vendor; no disk access
 *                                                besides two property queries)
 *   pswsvc.exe usbcycle <stick>                  v1.5: cycle the USB port of every USB disk with a size except disk <stick>
 *                                                (the setup stick); nothing is read from or written to a disk. v1.6: before
 *                                                the cycle, idle power-down is turned off in the USB device's Device
 *                                                Parameters (WDF\IdleInWorkingState = 0 - the "allow the computer to turn off
 *                                                this device" switch of KMDF drivers like UASPStor/USBSTOR - plus
 *                                                SelectiveSuspendEnabled, EnhancedPowerManagementEnabled, AllowIdleIrpInD3 = 0),
 *                                                the re-enumeration makes the driver read them. With USB selective
 *                                                suspend a USB SSD on the console's AMD xHCI does not come back from idle
 *                                                (events 129/153, Windows Setup stalls); powercfg does not reach it in
 *                                                Windows Setup's Windows PE
 *   pswsvc.exe usbwatch <stick>                  v1.12: in the background for 30 minutes: a USB disk with a size that appears AFTER
 *                                                the start (a USB SSD whose bridge came up late) gets the same as usbcycle - idle
 *                                                power-down off, port cycled once (a USB SSD that was not there when usbcycle
 *                                                ran otherwise makes Windows Setup stop writing to it partway)
 *   pswsvc.exe keepawake <disk>                  v1.7: read one 4 KiB sector (unbuffered, read only) from \\.\PhysicalDrive<disk> every
 *                                                second, forever - keeps the setup stick from USB selective suspend while
 *                                                Windows Setup waits in its dialogs (Setup can stall at its first read of
 *                                                install.swm after the stick has been idle; in Windows PE powercfg does
 *                                                not reach the device and the stick cannot be port-cycled while it runs Setup)
 *   pswsvc.exe hidetestmode                      v1.8: Windows Setup shows the "Test Mode" text of test signing in the corner of its
 *                                                screen; in Windows PE the text exists only in shell32.dll.mui (string table
 *                                                entry of 9 characters, next to the branding strings). For every
 *                                                %SystemRoot%\System32\<lang>\shell32.dll.mui of the RAM disk X: a copy with
 *                                                the stand-alone entry replaced by spaces of the same length is written and
 *                                                swapped in (rename works while the file is in use), then the desktop is
 *                                                repainted. Only the RAM copy of Windows PE is changed, nothing on a disk.
 *   pswsvc.exe patchmui <in> <out>               v1.9: writes a copy of a shell32.dll.mui with the whole corner text (test mode,
 *                                                build line, evaluation/secure boot notes) blanked - psw-drivers.cmd puts it into the
 *                                                stick's boot.wim, because Windows PE reads the text before any script runs
 *   pswsvc.exe stop <name>                       stop a service (v1.3: the Virtual Disk Service caches the bus type of
 *                                                every disk it saw before pswdisk started; stopping it makes the next
 *                                                client - diskpart, Windows Setup - read the disks again)
 * v1.1 usbreset: some USB SSD enclosures (seen: Realtek RTL9210) answer the first capacity query with 0 bytes after power-on
 * until the device is restarted once (it then even reports itself as an empty removable reader); Windows Setup shows the disk
 * as 0 B. v1.2: if the disk still reports 0 bytes after the device restart, its USB port is cycled
 * (IOCTL_USB_HUB_CYCLE_PORT - the same as unplugging and plugging the cable in again). Disks with a size (the setup stick, internal disks) are never touched; an empty card reader is just re-enumerated. Nothing is read from or written to any disk.
 * Prints one line per action; exit code 0 = ok, otherwise a Win32 error code. */
#include <windows.h>
#include <setupapi.h>
#include <winioctl.h>
#include <cfgmgr32.h>
#include <usbioctl.h>
#include <winver.h>
#include <wincrypt.h>
#include <tlhelp32.h>
#include <psapi.h>
#include <stddef.h>
#include <stdarg.h>
#include <stdio.h>
#include <stdlib.h>

/* GUID_DEVINTERFACE_USB_HUB {F18A0E88-C30C-11D0-8815-00A0C906BED8} */
static const GUID PswHubIf = { 0xf18a0e88, 0xc30c, 0x11d0, { 0x88, 0x15, 0x00, 0xa0, 0xc9, 0x06, 0xbe, 0xd8 } };
#define PSW_IOCTL_USB_HUB_CYCLE_PORT CTL_CODE(0x22, 273, METHOD_BUFFERED, FILE_ANY_ACCESS)
typedef struct { ULONG ConnectionIndex; ULONG StatusReturned; } PSW_USB_CYCLE_PORT_PARAMS;

/* r6.2.23: walk up from disk devnode to the actual USB\VID_ device (skipping composite &MI_xx interface nodes) */
static int find_usb_devnode(DEVINST disk, DEVINST *out_dev, wchar_t *id, size_t cap)
{
    DEVINST cur = disk, parent;
    for (int depth = 0; depth < 8; depth++) {
        if (CM_Get_Device_IDW(cur, id, (ULONG)cap, 0) == CR_SUCCESS &&
            !wcsncmp(id, L"USB\\VID_", 8) && !wcsstr(id, L"&MI_")) {
            *out_dev = cur;
            return 0;
        }
        if (CM_Get_Parent(&parent, cur, 0) != CR_SUCCESS) return -1;
        cur = parent;
    }
    return -2;
}

/* r6.2.25: cycle the port of an already-resolved USB\VID_ devnode on its parent hub */
static int cycle_usb_port_dev(DEVINST usb_dev)
{
    ULONG port = 0, len = sizeof port;
    if (CM_Get_DevNode_Registry_PropertyW(usb_dev, CM_DRP_ADDRESS, NULL, &port, &len, 0) != CR_SUCCESS || !port) return -3;
    DEVINST hub; wchar_t hubid[512];
    if (CM_Get_Parent(&hub, usb_dev, 0) != CR_SUCCESS || CM_Get_Device_IDW(hub, hubid, 512, 0) != CR_SUCCESS) return -4;
    wchar_t list[2048] = L"";
    if (CM_Get_Device_Interface_ListW((LPGUID)&PswHubIf, hubid, list, 2048, CM_GET_DEVICE_INTERFACE_LIST_PRESENT) != CR_SUCCESS || !list[0]) return -5;
    HANDLE h = CreateFileW(list, GENERIC_WRITE, FILE_SHARE_WRITE, NULL, OPEN_EXISTING, 0, NULL);
    if (h == INVALID_HANDLE_VALUE) return -6;
    PSW_USB_CYCLE_PORT_PARAMS cp = { port, 0 }; DWORD n = 0;
    BOOL ok = DeviceIoControl(h, PSW_IOCTL_USB_HUB_CYCLE_PORT, &cp, sizeof cp, &cp, sizeof cp, &n, NULL);
    DWORD err = ok ? 0 : GetLastError();
    CloseHandle(h);
    wprintf(L"pswsvc usbreset:   cycle port %lu on %ls: %s (error %lu)\n", port, hubid, ok ? "ok" : "failed", err); fflush(stdout);
    return ok ? 0 : -7;
}

/* v1.2: walk up from the disk devnode to the USB device, then cycle that device's port on its parent hub */
static int cycle_usb_port(DEVINST disk)
{
    DEVINST cur = 0; wchar_t id[512];
    if (find_usb_devnode(disk, &cur, id, 512) != 0) return -2;
    return cycle_usb_port_dev(cur);
}

/* GUID_DEVINTERFACE_DISK {53F56307-B6BF-11D0-94F2-00A0C91EFB8B} */
static const GUID PswDiskIf = { 0x53f56307, 0xb6bf, 0x11d0, { 0x94, 0xf2, 0x00, 0xa0, 0xc9, 0x1e, 0xfb, 0x8b } };

static ULONGLONG disk_len(const wchar_t *path, STORAGE_BUS_TYPE *bus, BOOLEAN *removable)
{
    HANDLE h = CreateFileW(path, GENERIC_READ, FILE_SHARE_READ | FILE_SHARE_WRITE, NULL, OPEN_EXISTING, 0, NULL);
    if (h == INVALID_HANDLE_VALUE) h = CreateFileW(path, 0, FILE_SHARE_READ | FILE_SHARE_WRITE, NULL, OPEN_EXISTING, 0, NULL);
    if (h == INVALID_HANDLE_VALUE) return 0;
    STORAGE_PROPERTY_QUERY q; ZeroMemory(&q, sizeof q); q.PropertyId = StorageDeviceProperty; q.QueryType = PropertyStandardQuery;
    BYTE buf[1024]; DWORD n = 0;
    *bus = BusTypeUnknown; *removable = FALSE;
    if (DeviceIoControl(h, IOCTL_STORAGE_QUERY_PROPERTY, &q, sizeof q, buf, sizeof buf, &n, NULL) && n >= sizeof(STORAGE_DEVICE_DESCRIPTOR)) {
        STORAGE_DEVICE_DESCRIPTOR *d = (STORAGE_DEVICE_DESCRIPTOR *)buf; *bus = d->BusType; *removable = d->RemovableMedia;
    }
    /* r6.2.25: UAS (UASPStor) Storport miniport disks report BusTypeUsb on StorageAdapterProperty even when
     * StorageDeviceProperty reports SCSI/SATA/Unknown; query adapter property too so USB 3 SSDs are never skipped. */
    if (*bus != BusTypeUsb) {
        ZeroMemory(&q, sizeof q); q.PropertyId = StorageAdapterProperty; q.QueryType = PropertyStandardQuery;
        STORAGE_ADAPTER_DESCRIPTOR ad; ZeroMemory(&ad, sizeof ad); n = 0;
        if (DeviceIoControl(h, IOCTL_STORAGE_QUERY_PROPERTY, &q, sizeof q, &ad, sizeof ad, &n, NULL) &&
            n >= offsetof(STORAGE_ADAPTER_DESCRIPTOR, BusType) + sizeof(ad.BusType) && ad.BusType == BusTypeUsb) {
            *bus = BusTypeUsb;
        }
    }
    GET_LENGTH_INFORMATION li = {0};
    ULONGLONG len = DeviceIoControl(h, IOCTL_DISK_GET_LENGTH_INFO, NULL, 0, &li, sizeof li, &n, NULL) ? (ULONGLONG)li.Length.QuadPart : 0;
    CloseHandle(h);
    return len;
}

/* r6.2.25: recognize USB disks reliably even under UASPStor or after pswdisk rewrites BusTypeUsb -> BusTypeSata */
static int is_usb_disk(DEVINST devInst, STORAGE_BUS_TYPE bus)
{
    if (bus == BusTypeUsb) return 1;
    DEVINST udev = 0; wchar_t uid[512] = L"";
    return find_usb_devnode(devInst, &udev, uid, 512) == 0;
}

/* v1.5 */
static long disk_number(const wchar_t *path)
{
    HANDLE h = CreateFileW(path, 0, FILE_SHARE_READ | FILE_SHARE_WRITE, NULL, OPEN_EXISTING, 0, NULL);
    STORAGE_DEVICE_NUMBER dn; DWORD n = 0; long r = -1;
    if (h == INVALID_HANDLE_VALUE) return -1;
    if (DeviceIoControl(h, IOCTL_STORAGE_GET_DEVICE_NUMBER, NULL, 0, &dn, sizeof dn, &n, NULL)) r = (long)dn.DeviceNumber;
    CloseHandle(h);
    return r;
}

static int set_noidle_node(DEVINST node)
{
    HKEY hk, wdf; DWORD zero = 0; int bad = 0;
    if (CM_Open_DevNode_Key(node, KEY_ALL_ACCESS, 0, RegDisposition_OpenAlways, &hk, CM_REGISTRY_HARDWARE) != CR_SUCCESS) return -3;
    static const wchar_t *v[] = { L"SelectiveSuspendEnabled", L"EnhancedPowerManagementEnabled", L"AllowIdleIrpInD3", L"DeviceSelectiveSuspended" };
    for (int i = 0; i < 4; i++) bad |= RegSetValueExW(hk, v[i], 0, REG_DWORD, (const BYTE *)&zero, sizeof zero) != ERROR_SUCCESS;
    if (RegCreateKeyExW(hk, L"WDF", 0, NULL, 0, KEY_ALL_ACCESS, NULL, &wdf, NULL) == ERROR_SUCCESS) {
        bad |= RegSetValueExW(wdf, L"IdleInWorkingState", 0, REG_DWORD, (const BYTE *)&zero, sizeof zero) != ERROR_SUCCESS;
        RegCloseKey(wdf);
    } else bad = 1;
    RegCloseKey(hk);
    return bad ? -4 : 0;
}

/* v1.6 / r6.2.25: idle power-down off on the USB device node AND its entire USB\ parent chain (composite interface,
 * device, external hubs, and ROOT_HUB30) so neither the bridge nor the PS5/PS5 Pro USB 3 hub suspends during Setup. */
static int set_noidle(DEVINST disk)
{
    DEVINST cur = disk, parent = 0, udev = 0;
    wchar_t uid[512] = L"";
    int touched = 0, bad = 0;
    (void)find_usb_devnode(disk, &udev, uid, 512);
    for (int depth = 0; depth < 12; depth++) {
        wchar_t nid[512] = L"";
        if (CM_Get_Device_IDW(cur, nid, 512, 0) == CR_SUCCESS && !_wcsnicmp(nid, L"USB\\", 4)) {
            if (set_noidle_node(cur) != 0) bad = 1;
            touched++;
        } else if (touched > 0) {
            break;   /* reached PCI xHCI controller above USB\ROOT_HUB30 */
        }
        if (CM_Get_Parent(&parent, cur, 0) != CR_SUCCESS) break;
        cur = parent;
    }
    if (!touched) return -2;
    wprintf(L"pswsvc usbcycle:   idle power-down off on %ls (%d USB node(s)): %s\n",
            uid[0] ? uid : L"USB", touched, bad ? "partly failed" : "ok"); fflush(stdout);
    return bad ? -4 : 0;
}

/* r6.2.23: check if set_noidle already ran on this USB device (prevents usbwatch from double-cycling after usbcycle) */
static int is_noidle_set(DEVINST disk)
{
    DEVINST cur = 0; wchar_t id[512]; HKEY hk; DWORD val = 1, sz = sizeof val, tp = 0;
    if (find_usb_devnode(disk, &cur, id, 512) != 0) return 0;
    if (CM_Open_DevNode_Key(cur, KEY_READ, 0, RegDisposition_OpenExisting, &hk, CM_REGISTRY_HARDWARE) != CR_SUCCESS) return 0;
    LSTATUS st = RegQueryValueExW(hk, L"SelectiveSuspendEnabled", NULL, &tp, (BYTE *)&val, &sz);
    RegCloseKey(hk);
    return st == ERROR_SUCCESS && tp == REG_DWORD && val == 0;
}

static int count_cycled_ready(wchar_t ids[][512], int nids)
{
    int ready = 0;
    HDEVINFO set = SetupDiGetClassDevsW(&PswDiskIf, NULL, NULL, DIGCF_PRESENT | DIGCF_DEVICEINTERFACE);
    if (set == INVALID_HANDLE_VALUE) return 0;
    SP_DEVICE_INTERFACE_DATA ifd; ZeroMemory(&ifd, sizeof ifd); ifd.cbSize = sizeof ifd;
    for (DWORD i = 0; SetupDiEnumDeviceInterfaces(set, NULL, &PswDiskIf, i, &ifd); i++) {
        BYTE dbuf[2048]; SP_DEVICE_INTERFACE_DETAIL_DATA_W *det = (SP_DEVICE_INTERFACE_DETAIL_DATA_W *)dbuf; det->cbSize = sizeof *det;
        SP_DEVINFO_DATA dev; ZeroMemory(&dev, sizeof dev); dev.cbSize = sizeof dev;
        if (!SetupDiGetDeviceInterfaceDetailW(set, &ifd, det, sizeof dbuf, NULL, &dev)) continue;
        DEVINST udev = 0; wchar_t uid[512] = L"";
        if (find_usb_devnode(dev.DevInst, &udev, uid, 512) != 0) continue;
        int match = 0; for (int k = 0; k < nids; k++) if (!lstrcmpiW(ids[k], uid)) { match = 1; break; }
        if (!match) continue;
        STORAGE_BUS_TYPE bus; BOOLEAN rem;
        if (disk_len(det->DevicePath, &bus, &rem) > 0) ready++;
    }
    SetupDiDestroyDeviceInfoList(set);
    return ready;
}

/* r6.2.24: if a target USB SSD is bound to UASPStor (UAS) in WinPE, switch its USB devnode directly to USBSTOR
 * (Bulk-Only Transport) via disable -> SPDRP_SERVICE=USBSTOR -> enable. Works even when UASPStor.sys is already
 * loaded in WinPE kernel memory (prevents 10 Gbps UAS stalls and 9-10% file-copy errors on PS5 / PS5 Pro xHCI). */
static int switch_uas_to_bot(DEVINST disk)
{
    DEVINST cur = disk, parent = 0;
    wchar_t uas_id[512] = L"";
    int found = 0;
    for (int depth = 0; depth < 8; depth++) {
        wchar_t svc[128] = L""; ULONG sz = sizeof svc;
        if (CM_Get_DevNode_Registry_PropertyW(cur, CM_DRP_SERVICE, NULL, svc, &sz, 0) == CR_SUCCESS &&
            !_wcsicmp(svc, L"UASPStor")) {
            if (CM_Get_Device_IDW(cur, uas_id, 512, 0) == CR_SUCCESS) { found = 1; break; }
        }
        if (CM_Get_Parent(&parent, cur, 0) != CR_SUCCESS) break;
        cur = parent;
    }
    if (!found) return 0;   /* already USBSTOR / BOT */

    HDEVINFO set = SetupDiCreateDeviceInfoList(NULL, NULL);
    if (set == INVALID_HANDLE_VALUE) return -1;
    SP_DEVINFO_DATA dev; ZeroMemory(&dev, sizeof dev); dev.cbSize = sizeof dev;
    if (!SetupDiOpenDeviceInfoW(set, uas_id, NULL, 0, &dev)) {
        SetupDiDestroyDeviceInfoList(set);
        return -2;
    }
    wprintf(L"pswsvc bot: switching UAS devnode %ls -> USBSTOR (BOT)\n", uas_id); fflush(stdout);

    SP_PROPCHANGE_PARAMS pc; ZeroMemory(&pc, sizeof pc);
    pc.ClassInstallHeader.cbSize = sizeof(SP_CLASSINSTALL_HEADER);
    pc.ClassInstallHeader.InstallFunction = DIF_PROPERTYCHANGE;
    pc.Scope = DICS_FLAG_GLOBAL;
    pc.StateChange = DICS_DISABLE;
    BOOL d_ok = SetupDiSetClassInstallParamsW(set, &dev, &pc.ClassInstallHeader, sizeof pc) &&
                SetupDiCallClassInstaller(DIF_PROPERTYCHANGE, set, &dev);
    Sleep(500);

    static const wchar_t bot_svc[] = L"USBSTOR";
    BOOL s_ok = SetupDiSetDeviceRegistryPropertyW(set, &dev, SPDRP_SERVICE, (const BYTE *)bot_svc, sizeof(bot_svc));
    Sleep(500);

    pc.StateChange = DICS_ENABLE;
    BOOL e_ok = SetupDiSetClassInstallParamsW(set, &dev, &pc.ClassInstallHeader, sizeof pc) &&
                SetupDiCallClassInstaller(DIF_PROPERTYCHANGE, set, &dev);
    if (!e_ok) {
        pc.StateChange = DICS_PROPCHANGE;
        e_ok = SetupDiSetClassInstallParamsW(set, &dev, &pc.ClassInstallHeader, sizeof pc) &&
               SetupDiCallClassInstaller(DIF_PROPERTYCHANGE, set, &dev);
    }
    SetupDiDestroyDeviceInfoList(set);
    wprintf(L"pswsvc bot:   disable=%d service=USBSTOR(%d) enable=%d\n", (int)d_ok, (int)s_ok, (int)e_ok); fflush(stdout);
    return (s_ok && e_ok) ? 1 : -3;
}

static void flush_volume_letter(wchar_t letter)
{
    if (!letter) return;
    wchar_t vol[16];
    swprintf(vol, 16, L"\\\\.\\%lc:", towupper(letter));
    HANDLE hv = CreateFileW(vol, GENERIC_READ | GENERIC_WRITE, FILE_SHARE_READ | FILE_SHARE_WRITE, NULL, OPEN_EXISTING, 0, NULL);
    if (hv != INVALID_HANDLE_VALUE) {
        FlushFileBuffers(hv);
        CloseHandle(hv);
    }
}

static long volume_disk(wchar_t v)
{
    wchar_t dev[8] = { L'\\', L'\\', L'.', L'\\', towupper(v), L':', 0 };
    HANDLE h = CreateFileW(dev, 0, FILE_SHARE_READ | FILE_SHARE_WRITE, NULL, OPEN_EXISTING, 0, NULL);
    if (h == INVALID_HANDLE_VALUE) return -1;
    BYTE eb[256]; DWORD n = 0; long d = -1;
    if (DeviceIoControl(h, IOCTL_VOLUME_GET_VOLUME_DISK_EXTENTS, NULL, 0, eb, sizeof eb, &n, NULL) &&
        ((VOLUME_DISK_EXTENTS *)eb)->NumberOfDiskExtents >= 1) {
        d = (long)((VOLUME_DISK_EXTENTS *)eb)->Extents[0].DiskNumber;
    }
    CloseHandle(h);
    return d;
}

static int usb_port_speed(HANDLE hub, ULONG port, int exSpeed, int *v2ok)
{
    USB_NODE_CONNECTION_INFORMATION_EX_V2 v; ZeroMemory(&v, sizeof v); DWORD n = 0;
    v.ConnectionIndex = port; v.Length = sizeof v; v.SupportedUsbProtocols.Usb300 = 1;
    *v2ok = DeviceIoControl(hub, IOCTL_USB_GET_NODE_CONNECTION_INFORMATION_EX_V2, &v, sizeof v, &v, sizeof v, &n, NULL) ? 1 : 0;
    if (*v2ok && v.Flags.DeviceIsOperatingAtSuperSpeedPlusOrHigher) return 4;
    if (*v2ok && v.Flags.DeviceIsOperatingAtSuperSpeedOrHigher) return 3;
    return exSpeed;
}

static int stick_wait_back(wchar_t letter, const wchar_t *orig_guid, const wchar_t *tag, const wchar_t *note)
{
    wchar_t root[4] = { letter, L':', L'\\', 0 };
    wchar_t probe[64];
    swprintf(probe, 64, L"%lc:\\PSW\\psw-drivers.cmd", letter);
    Sleep(2500);
    for (int s = 0; s < 35; s++) {
        if (GetFileAttributesW(probe) != INVALID_FILE_ATTRIBUTES) {
            wprintf(L"pswsvc %ls: %lc: back online%ls after %ds\n", tag, letter, note ? note : L"", s + 3); fflush(stdout);
            return 0;
        }
        wchar_t vname[128] = L"";
        HANDLE fv = FindFirstVolumeW(vname, 128);
        if (fv != INVALID_HANDLE_VALUE) {
            do {
                int match = (orig_guid && orig_guid[0] && !_wcsicmp(vname, orig_guid));
                if (!match) {
                    wchar_t vp[256];
                    swprintf(vp, 256, L"%lsPSW\\psw-drivers.cmd", vname);
                    if (GetFileAttributesW(vp) != INVALID_FILE_ATTRIBUTES) match = 1;
                }
                if (match) {
                    wchar_t paths[512] = L""; DWORD plen = 0;
                    int already_root = 0;
                    if (GetVolumePathNamesForVolumeNameW(vname, paths, 512, &plen)) {
                        for (wchar_t *p = paths; *p; p += wcslen(p) + 1) {
                            if (_wcsicmp(p, root) == 0) already_root = 1;
                            else DeleteVolumeMountPointW(p);
                        }
                    }
                    if (already_root || SetVolumeMountPointW(root, vname)) {
                        wprintf(L"pswsvc %ls: %ls ready at %ls after %ds\n", tag, vname, root, s + 3); fflush(stdout);
                        FindVolumeClose(fv);
                        return 0;
                    }
                }
            } while (FindNextVolumeW(fv, vname, 128));
            FindVolumeClose(fv);
        }
        Sleep(1000);
    }
    wprintf(L"pswsvc %ls: WARNING %lc: did not return within 38s\n", tag, letter); fflush(stdout);
    return 1;
}

typedef struct {
    int had_limit; DWORD old_limit;
    int had_pol;   DWORD old_pol;
    int had_aff;   DWORD old_aff_type; DWORD old_aff_len; BYTE old_aff[16];
} PSW_XHCI_SAVE;

static int msi_count(DEVINST d)
{
    int n = 0; LOG_CONF lc = 0; RES_DES rd = 0, nx = 0; RESOURCEID rid = 0;
    if (CM_Get_First_Log_Conf(&lc, d, ALLOC_LOG_CONF) != CR_SUCCESS) return -1;
    if (CM_Get_Next_Res_Des(&rd, lc, ResType_IRQ, &rid, 0) == CR_SUCCESS) {
        for (;;) {
            ULONG sz = 0; BYTE b[256];
            if (CM_Get_Res_Des_Data_Size(&sz, rd, 0) == CR_SUCCESS && sz <= sizeof b && sz >= sizeof(IRQ_DES) &&
                CM_Get_Res_Des_Data(rd, b, sz, 0) == CR_SUCCESS && ((IRQ_DES *)b)->IRQD_Alloc_Num >= 0xFFFF0000u) {
                n++;
            }
            if (CM_Get_Next_Res_Des(&nx, rd, ResType_IRQ, &rid, 0) != CR_SUCCESS) {
                CM_Free_Res_Des_Handle(rd);
                break;
            }
            CM_Free_Res_Des_Handle(rd);
            rd = nx;
        }
    }
    CM_Free_Log_Conf_Handle(lc);
    return n;
}

static int usb_parent_xhci_msi(DEVINST dev)
{
    DEVINST cur = dev, parent = 0;
    for (int depth = 0; depth < 12 && cur; depth++) {
        wchar_t svc[128] = L""; ULONG sz = sizeof svc;
        if (CM_Get_DevNode_Registry_PropertyW(cur, CM_DRP_SERVICE, NULL, svc, &sz, 0) == CR_SUCCESS &&
            !_wcsicmp(svc, L"USBXHCI")) {
            return msi_count(cur);
        }
        if (CM_Get_Parent(&parent, cur, 0) != CR_SUCCESS) break;
        cur = parent;
    }
    return -1;
}

static int xhci_set_regs(const wchar_t *id, PSW_XHCI_SAVE *sv, int apply)
{
    DEVINST dn = 0;
    if (CM_Locate_DevNodeW(&dn, (DEVINSTID_W)id, CM_LOCATE_DEVNODE_NORMAL) != CR_SUCCESS) return -1;
    HKEY dp = NULL, msi = NULL, aff = NULL; LONG e = 0;
    if (CM_Open_DevNode_Key(dn, KEY_ALL_ACCESS, 0, RegDisposition_OpenAlways, &dp, CM_REGISTRY_HARDWARE) != CR_SUCCESS) return -1;
    if (RegCreateKeyExW(dp, L"Interrupt Management\\MessageSignaledInterruptProperties", 0, NULL, 0, KEY_ALL_ACCESS, NULL, &msi, NULL) ||
        RegCreateKeyExW(dp, L"Interrupt Management\\Affinity Policy", 0, NULL, 0, KEY_ALL_ACCESS, NULL, &aff, NULL)) {
        if (msi) RegCloseKey(msi);
        RegCloseKey(dp);
        return -2;
    }
    if (apply) {
        ZeroMemory(sv, sizeof *sv);
        DWORD sz = sizeof sv->old_limit, tp = 0;
        if (RegQueryValueExW(msi, L"MessageNumberLimit", NULL, &tp, (BYTE *)&sv->old_limit, &sz) == ERROR_SUCCESS && tp == REG_DWORD) sv->had_limit = 1;
        sz = sizeof sv->old_pol;
        if (RegQueryValueExW(aff, L"DevicePolicy", NULL, &tp, (BYTE *)&sv->old_pol, &sz) == ERROR_SUCCESS && tp == REG_DWORD) sv->had_pol = 1;
        sv->old_aff_len = sizeof sv->old_aff;
        if (RegQueryValueExW(aff, L"AssignmentSetOverride", NULL, &sv->old_aff_type, sv->old_aff, &sv->old_aff_len) == ERROR_SUCCESS) sv->had_aff = 1;

        DWORD one = 1, pol = 4; ULONGLONG cpu0 = 1;
        e |= RegSetValueExW(msi, L"MessageNumberLimit", 0, REG_DWORD, (const BYTE *)&one, sizeof one);
        e |= RegSetValueExW(aff, L"DevicePolicy", 0, REG_DWORD, (const BYTE *)&pol, sizeof pol);
        e |= RegSetValueExW(aff, L"AssignmentSetOverride", 0, REG_BINARY, (const BYTE *)&cpu0, sizeof cpu0);
    } else {
        if (sv->had_limit) RegSetValueExW(msi, L"MessageNumberLimit", 0, REG_DWORD, (const BYTE *)&sv->old_limit, sizeof sv->old_limit);
        else RegDeleteValueW(msi, L"MessageNumberLimit");
        if (sv->had_pol) RegSetValueExW(aff, L"DevicePolicy", 0, REG_DWORD, (const BYTE *)&sv->old_pol, sizeof sv->old_pol);
        else RegDeleteValueW(aff, L"DevicePolicy");
        if (sv->had_aff) RegSetValueExW(aff, L"AssignmentSetOverride", 0, sv->old_aff_type, sv->old_aff, sv->old_aff_len);
        else RegDeleteValueW(aff, L"AssignmentSetOverride");
    }
    RegCloseKey(aff); RegCloseKey(msi); RegCloseKey(dp);
    return e ? -3 : 0;
}

static void xhci_ensure_enabled(const wchar_t *id)
{
    for (int attempt = 0; attempt < 5; attempt++) {
        DEVINST dn = 0; ULONG st = 0, prob = 0;
        if (CM_Locate_DevNodeW(&dn, (DEVINSTID_W)id, CM_LOCATE_DEVNODE_NORMAL) != CR_SUCCESS) break;
        CM_Get_DevNode_Status(&st, &prob, dn, 0);
        if (prob == 0 && (st & DN_STARTED)) return;

        CONFIGRET cre = CM_Enable_DevNode(dn, 0);
        HDEVINFO s = SetupDiCreateDeviceInfoList(NULL, NULL);
        SP_DEVINFO_DATA dev; ZeroMemory(&dev, sizeof dev); dev.cbSize = sizeof dev;
        BOOL d_en = FALSE; DWORD d_err = 0;
        if (s != INVALID_HANDLE_VALUE && SetupDiOpenDeviceInfoW(s, id, NULL, 0, &dev)) {
            SP_PROPCHANGE_PARAMS pc; ZeroMemory(&pc, sizeof pc);
            pc.ClassInstallHeader.cbSize = sizeof(SP_CLASSINSTALL_HEADER);
            pc.ClassInstallHeader.InstallFunction = DIF_PROPERTYCHANGE;
            pc.Scope = DICS_FLAG_GLOBAL;
            pc.StateChange = DICS_ENABLE;
            d_en = SetupDiSetClassInstallParamsW(s, &dev, &pc.ClassInstallHeader, sizeof pc) &&
                   SetupDiCallClassInstaller(DIF_PROPERTYCHANGE, s, &dev);
            if (!d_en) d_err = GetLastError();
        }
        if (s != INVALID_HANDLE_VALUE) SetupDiDestroyDeviceInfoList(s);
        CONFIGRET crr = CM_Reenumerate_DevNode(dn, CM_REENUMERATE_SYNCHRONOUS);
        Sleep(1500);
        CM_Get_DevNode_Status(&st, &prob, dn, 0);
        wprintf(L"pswsvc xhcimsi:   ensure_enabled %ls (try %d): cm_en=0x%lX d_en=%d(err=%lu) re=0x%lX -> st=0x%lX prob=%lu msi=%d\n",
                id, attempt + 1, (unsigned long)cre, (int)d_en, d_err, (unsigned long)crr, st, prob, msi_count(dn));
        fflush(stdout);
        if (prob == 0 && (st & DN_STARTED)) return;
    }
}

#ifndef DN_DISABLEABLE
#define DN_DISABLEABLE 0x00002000
#endif

static int xhci_read_state(const wchar_t *id, ULONG *out_st, ULONG *out_prob)
{
    DEVINST dn = 0; ULONG st = 0, prob = 0; int msi = -1;
    if (CM_Locate_DevNodeW(&dn, (DEVINSTID_W)id, CM_LOCATE_DEVNODE_NORMAL) == CR_SUCCESS) {
        CM_Get_DevNode_Status(&st, &prob, dn, 0);
        msi = msi_count(dn);
    }
    if (out_st) *out_st = st;
    if (out_prob) *out_prob = prob;
    return msi;
}

static int xhci_scan_children_rec(DEVINST dn, int depth, int *visited, int *out_storage, int *out_uasp)
{
    if (!dn || depth > 10 || *visited >= 256) return 0;
    (*visited)++;

    wchar_t svc[128] = L"", cls[128] = L"", id[512] = L"";
    ULONG sz = sizeof svc;
    if (CM_Get_DevNode_Registry_PropertyW(dn, CM_DRP_SERVICE, NULL, svc, &sz, 0) == CR_SUCCESS) {
        if (!_wcsicmp(svc, L"UASPStor")) {
            if (out_uasp) *out_uasp = 1;
            if (out_storage) *out_storage = 1;
        } else if (!_wcsicmp(svc, L"USBSTOR") || !_wcsicmp(svc, L"disk") ||
                   !_wcsicmp(svc, L"cdrom") || !_wcsicmp(svc, L"volume")) {
            if (out_storage) *out_storage = 1;
        }
    }
    sz = sizeof cls;
    if (CM_Get_DevNode_Registry_PropertyW(dn, CM_DRP_CLASS, NULL, cls, &sz, 0) == CR_SUCCESS) {
        if (!_wcsicmp(cls, L"DiskDrive") || !_wcsicmp(cls, L"Volume") || !_wcsicmp(cls, L"SCSIAdapter")) {
            if (out_storage) *out_storage = 1;
        }
    }
    if (CM_Get_Device_IDW(dn, id, 512, 0) == CR_SUCCESS) {
        if (!_wcsnicmp(id, L"USBSTOR\\", 8) || !_wcsnicmp(id, L"SCSI\\DISK", 9)) {
            if (out_storage) *out_storage = 1;
        }
    }

    DEVINST ch = 0;
    if (CM_Get_Child(&ch, dn, 0) == CR_SUCCESS) {
        while (ch) {
            xhci_scan_children_rec(ch, depth + 1, visited, out_storage, out_uasp);
            DEVINST sib = 0;
            if (CM_Get_Sibling(&sib, ch, 0) != CR_SUCCESS) break;
            ch = sib;
        }
    }
    return 0;
}

static void xhci_scan_children(DEVINST dn, int *out_storage, int *out_uasp)
{
    if (out_storage) *out_storage = 0;
    if (out_uasp) *out_uasp = 0;
    if (!dn) return;
    DEVINST ch = 0;
    int visited = 0;
    if (CM_Get_Child(&ch, dn, 0) != CR_SUCCESS) return;
    while (ch) {
        xhci_scan_children_rec(ch, 1, &visited, out_storage, out_uasp);
        DEVINST sib = 0;
        if (CM_Get_Sibling(&sib, ch, 0) != CR_SUCCESS) break;
        ch = sib;
    }
}

static int count_present_usb_disks(void)
{
    int count = 0;
    HDEVINFO set = SetupDiGetClassDevsW(&PswDiskIf, NULL, NULL, DIGCF_PRESENT | DIGCF_DEVICEINTERFACE);
    if (set == INVALID_HANDLE_VALUE) return 0;
    SP_DEVICE_INTERFACE_DATA ifd; ZeroMemory(&ifd, sizeof ifd); ifd.cbSize = sizeof ifd;
    for (DWORD i = 0; SetupDiEnumDeviceInterfaces(set, NULL, &PswDiskIf, i, &ifd); i++) {
        BYTE dbuf[2048]; SP_DEVICE_INTERFACE_DETAIL_DATA_W *det = (SP_DEVICE_INTERFACE_DETAIL_DATA_W *)dbuf; det->cbSize = sizeof *det;
        SP_DEVINFO_DATA dev; ZeroMemory(&dev, sizeof dev); dev.cbSize = sizeof dev;
        if (!SetupDiGetDeviceInterfaceDetailW(set, &ifd, det, sizeof dbuf, NULL, &dev)) continue;
        STORAGE_BUS_TYPE bus = BusTypeUnknown; BOOLEAN rem = FALSE;
        ULONGLONG len = disk_len(det->DevicePath, &bus, &rem);
        if (len > 0 && is_usb_disk(dev.DevInst, bus)) count++;
    }
    SetupDiDestroyDeviceInfoList(set);
    return count;
}

static int xhci_restart(const wchar_t *id, int has_storage, int has_uasp, ULONG *out_prob, int *out_reboot, int *out_msi)
{
    HDEVINFO s = SetupDiCreateDeviceInfoList(NULL, NULL);
    SP_DEVINFO_DATA dev; ZeroMemory(&dev, sizeof dev); dev.cbSize = sizeof dev;
    if (s == INVALID_HANDLE_VALUE || !SetupDiOpenDeviceInfoW(s, id, NULL, 0, &dev)) {
        if (s != INVALID_HANDLE_VALUE) SetupDiDestroyDeviceInfoList(s);
        return -1;
    }

    ULONG st0 = 0, prob0 = 0;
    int msi0 = xhci_read_state(id, &st0, &prob0);
    int disableable = (st0 & DN_DISABLEABLE) ? 1 : 0;
    wprintf(L"pswsvc xhcimsi:   %ls pre-check: st=0x%lX disableable=%d storage=%d uasp=%d msi=%d\n",
            id, st0, disableable, has_storage, has_uasp, msi0); fflush(stdout);

    ULONG st = st0, prob = prob0;
    int msi = msi0, reboot = 0, live_ok = 0;

    SP_PROPCHANGE_PARAMS pc; ZeroMemory(&pc, sizeof pc);
    pc.ClassInstallHeader.cbSize = sizeof(SP_CLASSINSTALL_HEADER);
    pc.ClassInstallHeader.InstallFunction = DIF_PROPERTYCHANGE;
    pc.Scope = DICS_FLAG_GLOBAL;
    SP_DEVINSTALL_PARAMS_W ip;

    if (has_uasp) {
        if (!disableable) {
            wprintf(L"pswsvc xhcimsi:   %ls skipping live restart (DN_DISABLEABLE=0 with active UASPStor) to prevent DRIVER_PNP_WATCHDOG\n",
                    id); fflush(stdout);
            SetupDiDestroyDeviceInfoList(s);
            if (out_prob) *out_prob = prob0;
            if (out_reboot) *out_reboot = 0;
            if (out_msi) *out_msi = msi0;
            return -3;
        }
        /* Active UASPStor on a DN_DISABLEABLE=1 controller: use ONLY polite DICS_DISABLE -> DICS_ENABLE;
         * never send DICS_PROPCHANGE / SetupDiRestartDevices which sends synchronous IRP_MN_STOP_DEVICE and
         * hangs inside USBXHCI -> USBHUB3 -> UASPStor until DRIVER_PNP_WATCHDOG (0x1D5). */
        pc.StateChange = DICS_DISABLE;
        BOOL d_ok = SetupDiSetClassInstallParamsW(s, &dev, &pc.ClassInstallHeader, sizeof pc) &&
                    SetupDiCallClassInstaller(DIF_PROPERTYCHANGE, s, &dev);
        DWORD d_err = d_ok ? 0 : GetLastError();
        Sleep(1000);
        pc.StateChange = DICS_ENABLE;
        BOOL e_ok = SetupDiSetClassInstallParamsW(s, &dev, &pc.ClassInstallHeader, sizeof pc) &&
                    SetupDiCallClassInstaller(DIF_PROPERTYCHANGE, s, &dev);
        DWORD e_err = e_ok ? 0 : GetLastError();
        ZeroMemory(&ip, sizeof ip); ip.cbSize = sizeof ip;
        if (SetupDiGetDeviceInstallParamsW(s, &dev, &ip) && (ip.Flags & (DI_NEEDREBOOT | DI_NEEDRESTART))) reboot = 1;
        for (int w = 0; w < 10; w++) {
            Sleep(500);
            msi = xhci_read_state(id, &st, &prob);
            if (msi == 1 && prob == 0 && (st & DN_STARTED)) break;
        }
        if (prob != 0 || !(st & DN_STARTED)) {
            xhci_ensure_enabled(id);
            msi = xhci_read_state(id, &st, &prob);
        }
        live_ok = (msi == 1 && prob == 0 && (st & DN_STARTED));
        if (live_ok) reboot = 0;
        wprintf(L"pswsvc xhcimsi:   %ls uasp disable=%d(err=%lu) enable=%d(err=%lu)%ls, prob=%lu, msi=%d\n",
                id, (int)d_ok, d_err, (int)e_ok, e_err, reboot ? L" [NEEDREBOOT]" : L"", prob, msi); fflush(stdout);
    } else {
        /* BOT (USBSTOR) or HID-only/empty controller: try DICS_PROPCHANGE FIRST (live-proven <1s 9->1 MSI on BOT
         * USB sticks without disabling the controller), falling back to polite disable/enable only if needed. */
        pc.StateChange = DICS_PROPCHANGE;
        BOOL p_ok = SetupDiSetClassInstallParamsW(s, &dev, &pc.ClassInstallHeader, sizeof pc) &&
                    SetupDiCallClassInstaller(DIF_PROPERTYCHANGE, s, &dev);
        DWORD p_err = p_ok ? 0 : GetLastError();
        ZeroMemory(&ip, sizeof ip); ip.cbSize = sizeof ip;
        if (SetupDiGetDeviceInstallParamsW(s, &dev, &ip) && (ip.Flags & (DI_NEEDREBOOT | DI_NEEDRESTART))) reboot = 1;
        for (int w = 0; w < 6; w++) {
            Sleep(500);
            msi = xhci_read_state(id, &st, &prob);
            if (msi == 1 && prob == 0 && (st & DN_STARTED)) break;
        }
        live_ok = (msi == 1 && prob == 0 && (st & DN_STARTED));
        if (live_ok) reboot = 0;
        wprintf(L"pswsvc xhcimsi:   %ls propchange=%d (err=%lu) st0=0x%lX->0x%lX%ls, prob=%lu, msi=%d\n",
                id, (int)p_ok, p_err, st0, st, reboot ? L" [NEEDREBOOT]" : L"", prob, msi); fflush(stdout);

        if (!live_ok && disableable) {
            reboot = 0;
            pc.StateChange = DICS_DISABLE;
            BOOL d_ok = SetupDiSetClassInstallParamsW(s, &dev, &pc.ClassInstallHeader, sizeof pc) &&
                        SetupDiCallClassInstaller(DIF_PROPERTYCHANGE, s, &dev);
            DWORD d_err = d_ok ? 0 : GetLastError();
            Sleep(1000);
            pc.StateChange = DICS_ENABLE;
            BOOL e_ok = SetupDiSetClassInstallParamsW(s, &dev, &pc.ClassInstallHeader, sizeof pc) &&
                        SetupDiCallClassInstaller(DIF_PROPERTYCHANGE, s, &dev);
            DWORD e_err = e_ok ? 0 : GetLastError();
            ZeroMemory(&ip, sizeof ip); ip.cbSize = sizeof ip;
            if (SetupDiGetDeviceInstallParamsW(s, &dev, &ip) && (ip.Flags & (DI_NEEDREBOOT | DI_NEEDRESTART))) reboot = 1;
            for (int w = 0; w < 10; w++) {
                Sleep(500);
                msi = xhci_read_state(id, &st, &prob);
                if (msi == 1 && prob == 0 && (st & DN_STARTED)) break;
            }
            live_ok = (msi == 1 && prob == 0 && (st & DN_STARTED));
            if (live_ok) reboot = 0;
            wprintf(L"pswsvc xhcimsi:   %ls disable=%d(err=%lu) enable=%d(err=%lu)%ls, prob=%lu, msi=%d\n",
                    id, (int)d_ok, d_err, (int)e_ok, e_err, reboot ? L" [NEEDREBOOT]" : L"", prob, msi); fflush(stdout);
        }
    }

    SetupDiDestroyDeviceInfoList(s);
    if (prob != 0 || !(st & DN_STARTED)) {
        xhci_ensure_enabled(id);
        msi = xhci_read_state(id, &st, &prob);
    }
    live_ok = (msi == 1 && prob == 0 && (st & DN_STARTED));
    if (live_ok) reboot = 0;
    if (out_prob) *out_prob = prob;
    if (out_reboot) *out_reboot = reboot;
    if (out_msi) *out_msi = msi;
    return live_ok ? 0 : -2;
}

/* v1.15 / v1.4-beta-r3 (PS5 Pro 1022:13DD/13DE 9-MSI & DRIVER_PNP_WATCHDOG 0x1D5 fix):
 * Force EVERY USBXHCI controller with > 1 allocated MSI/MSI-X message down to 1 MSI on CPU 0 in WinPE
 * (matching PS5 Linux interrupter 0 only) AFTER switchstick/usbcycle switched UASPStor -> USBSTOR.
 * Never send DICS_PROPCHANGE / SetupDiRestartDevices or live-restart DN_DISABLEABLE=0 UASPStor controllers. */
static int xhcimsi(wchar_t letter, int bot_only)
{
    if (letter) {
        letter = towupper(letter);
        if (letter < L'C' || letter > L'Z' || letter == L'X') return 87;
    }
    wchar_t orig_guid[128] = L"";
    if (letter) {
        wchar_t root[4] = { letter, L':', L'\\', 0 };
        GetVolumeNameForVolumeMountPointW(root, orig_guid, 128);
    }

    int usb_disks_before = count_present_usb_disks();

    HDEVINFO set = SetupDiGetClassDevsW(NULL, L"PCI", NULL, DIGCF_PRESENT | DIGCF_ALLCLASSES);
    if (set == INVALID_HANDLE_VALUE) {
        wprintf(L"pswsvc xhcimsi: SetupDiGetClassDevs error %lu\n", GetLastError());
        return 1;
    }
    wchar_t xids[8][512];
    int xm0[8];
    int nx = 0;
    SP_DEVINFO_DATA dev; ZeroMemory(&dev, sizeof dev); dev.cbSize = sizeof dev;
    for (DWORD i = 0; SetupDiEnumDeviceInfo(set, i, &dev) && nx < 8; i++) {
        wchar_t svc[128] = L""; ULONG sz = sizeof svc;
        if (CM_Get_DevNode_Registry_PropertyW(dev.DevInst, CM_DRP_SERVICE, NULL, svc, &sz, 0) != CR_SUCCESS ||
            _wcsicmp(svc, L"USBXHCI") != 0) continue;
        if (SetupDiGetDeviceInstanceIdW(set, &dev, xids[nx], 512, NULL)) {
            xm0[nx] = msi_count(dev.DevInst);
            nx++;
        }
    }
    SetupDiDestroyDeviceInfoList(set);

    int changed = 0, any_restarted = 0;
    for (int i = 0; i < nx; i++) {
        if (xm0[i] <= 1 && xm0[i] >= 0) {
            wprintf(L"pswsvc xhcimsi: %ls: already %d MSI message(s) - left as it is\n", xids[i], xm0[i]); fflush(stdout);
            continue;
        }
        DEVINST dn = 0; ULONG st0 = 0, prob0 = 0;
        int has_storage = 1, has_uasp = 1;
        if (CM_Locate_DevNodeW(&dn, xids[i], CM_LOCATE_DEVNODE_NORMAL) == CR_SUCCESS) {
            CM_Get_DevNode_Status(&st0, &prob0, dn, 0);
            xhci_scan_children(dn, &has_storage, &has_uasp);
        }
        if (bot_only && has_uasp) {
            wprintf(L"pswsvc xhcimsi:   %ls pre-check: st=0x%lX disableable=%d storage=%d uasp=1 msi=%d -> skipping in --bot-only pre-pass (will pin after switchstick/usbcycle)\n",
                    xids[i], st0, (st0 & DN_DISABLEABLE) ? 1 : 0, has_storage, xm0[i]); fflush(stdout);
            continue;
        }
        if (has_uasp && !(st0 & DN_DISABLEABLE)) {
            wprintf(L"pswsvc xhcimsi:   %ls pre-check: st=0x%lX disableable=0 storage=%d uasp=%d msi=%d -> skipping live restart (DN_DISABLEABLE=0 with active UASPStor) to prevent DRIVER_PNP_WATCHDOG\n",
                    xids[i], st0, has_storage, has_uasp, xm0[i]); fflush(stdout);
            continue;
        }
        any_restarted = 1;
        if (letter) flush_volume_letter(letter);
        PSW_XHCI_SAVE sv;
        if (xhci_set_regs(xids[i], &sv, 1) != 0) {
            wprintf(L"pswsvc xhcimsi: %ls: failed writing MSI/Affinity registry keys\n", xids[i]); fflush(stdout);
            continue;
        }
        ULONG prob = 0; int reboot = 0, m1 = -1;
        int rc = xhci_restart(xids[i], has_storage, has_uasp, &prob, &reboot, &m1);
        if (rc != 0 || reboot || prob != 0 || m1 != 1) {
            wprintf(L"pswsvc xhcimsi: %ls: verify failed (rc=%d reboot=%d prob=%lu msi=%d) -> restoring reg keys\n",
                    xids[i], rc, reboot, prob, m1); fflush(stdout);
            (void)xhci_set_regs(xids[i], &sv, 0);
            /* Never invoke a second DICS_DISABLE cycle when controller is already running (prob=0);
             * doing so caused CM_PROB_DISABLED (prob=22) and dropped USB drives! */
            if (prob != 0) {
                xhci_ensure_enabled(xids[i]);
            }
        } else {
            wprintf(L"pswsvc xhcimsi: %ls: OK (%d -> 1 MSI on CPU 0)\n", xids[i], xm0[i]); fflush(stdout);
            changed++;
        }
    }
    if (any_restarted && letter) {
        wchar_t probe[64];
        swprintf(probe, 64, L"%lc:\\PSW\\psw-drivers.cmd", letter);
        Sleep(500);
        if (GetFileAttributesW(probe) == INVALID_FILE_ATTRIBUTES) {
            if (stick_wait_back(letter, orig_guid, L"xhcimsi", L" after xHCI single-MSI restart") != 0) return 2;
        } else {
            Sleep(500);
            if (GetFileAttributesW(probe) == INVALID_FILE_ATTRIBUTES) {
                if (stick_wait_back(letter, orig_guid, L"xhcimsi", L" after xHCI single-MSI restart") != 0) return 2;
            }
        }
    }
    if (any_restarted && usb_disks_before > 0) {
        int cur_disks = count_present_usb_disks();
        for (int w = 0; w < 15 && cur_disks < usb_disks_before; w++) {
            Sleep(1000);
            cur_disks = count_present_usb_disks();
        }
        wprintf(L"pswsvc xhcimsi: %d/%d USB disk(s) present after xHCI restart\n", cur_disks, usb_disks_before); fflush(stdout);
    }
    wprintf(L"pswsvc xhcimsi: %d/%d xHCI controller(s) pinned to 1 MSI on CPU 0\n", changed, nx); fflush(stdout);
    return 0;
}

/* v1.15 (ported from probeta v0.3/v0.4): USB 2.0 link power management (LPM, L1) off for USB 2.0 installer drives.
 * Uses IOCTL_USB_GET_NODE_CONNECTION_INFORMATION_EX_V2 so USB 3 SuperSpeed drives are never touched. */
static int usb2lpm(wchar_t letter)
{
    letter = towupper(letter);
    if (letter < L'C' || letter > L'Z' || letter == L'X') return 87;
    long disk = volume_disk(letter);
    DEVINST udev = 0; wchar_t uid[512] = L"";
    HDEVINFO set = SetupDiGetClassDevsW(&PswDiskIf, NULL, NULL, DIGCF_PRESENT | DIGCF_DEVICEINTERFACE);
    if (set != INVALID_HANDLE_VALUE && disk >= 0) {
        SP_DEVICE_INTERFACE_DATA ifd; ZeroMemory(&ifd, sizeof ifd); ifd.cbSize = sizeof ifd;
        for (DWORD i = 0; SetupDiEnumDeviceInterfaces(set, NULL, &PswDiskIf, i, &ifd); i++) {
            BYTE dbuf[2048]; SP_DEVICE_INTERFACE_DETAIL_DATA_W *det = (SP_DEVICE_INTERFACE_DETAIL_DATA_W *)dbuf; det->cbSize = sizeof *det;
            SP_DEVINFO_DATA dev; ZeroMemory(&dev, sizeof dev); dev.cbSize = sizeof dev;
            if (!SetupDiGetDeviceInterfaceDetailW(set, &ifd, det, sizeof dbuf, NULL, &dev) || disk_number(det->DevicePath) != disk) continue;
            if (find_usb_devnode(dev.DevInst, &udev, uid, 512) != 0) udev = 0;
            break;
        }
    }
    if (set != INVALID_HANDLE_VALUE) SetupDiDestroyDeviceInfoList(set);
    if (!udev) {
        wprintf(L"pswsvc usb2lpm: %lc: (disk %ld) is not a USB device - nothing to do\n", letter, disk); fflush(stdout);
        return 0;
    }
    ULONG port = 0, len = sizeof port; DEVINST hub = 0; wchar_t hubid[512], list[2048] = L"";
    if (CM_Get_DevNode_Registry_PropertyW(udev, CM_DRP_ADDRESS, NULL, &port, &len, 0) != CR_SUCCESS || !port ||
        CM_Get_Parent(&hub, udev, 0) != CR_SUCCESS || CM_Get_Device_IDW(hub, hubid, 512, 0) != CR_SUCCESS ||
        CM_Get_Device_Interface_ListW((LPGUID)&PswHubIf, hubid, list, 2048, CM_GET_DEVICE_INTERFACE_LIST_PRESENT) != CR_SUCCESS || !list[0]) {
        wprintf(L"pswsvc usb2lpm: %ls: hub port not found\n", uid); fflush(stdout);
        return 2;
    }
    HANDLE hh = CreateFileW(list, GENERIC_WRITE, FILE_SHARE_WRITE, NULL, OPEN_EXISTING, 0, NULL);
    if (hh == INVALID_HANDLE_VALUE) {
        wprintf(L"pswsvc usb2lpm: hub %ls not opened (error %lu)\n", hubid, GetLastError()); fflush(stdout);
        return 3;
    }
    BYTE cb[1024]; ZeroMemory(cb, sizeof cb); DWORD n = 0;
    USB_NODE_CONNECTION_INFORMATION_EX *ci = (USB_NODE_CONNECTION_INFORMATION_EX *)cb; ci->ConnectionIndex = port;
    if (!DeviceIoControl(hh, IOCTL_USB_GET_NODE_CONNECTION_INFORMATION_EX, cb, sizeof cb, cb, sizeof cb, &n, NULL)) {
        DWORD e = GetLastError(); CloseHandle(hh);
        wprintf(L"pswsvc usb2lpm: %ls: connection query failed (error %lu)\n", uid, e); fflush(stdout);
        return 4;
    }
    USHORT vid = ci->DeviceDescriptor.idVendor, pid = ci->DeviceDescriptor.idProduct, rev = ci->DeviceDescriptor.bcdDevice;
    USHORT bcd = ci->DeviceDescriptor.bcdUSB; int v2ok = 0; int speed = usb_port_speed(hh, port, ci->Speed, &v2ok);
    if (!v2ok && bcd >= 0x0300) speed = 5;
    int lpm = -1, besl = 0, bos_len = 0; DWORD bos_err = 0;
    if (speed == 2 && bcd >= 0x0201) {
        BYTE rb[sizeof(USB_DESCRIPTOR_REQUEST) + 512];
        for (int pass = 0; pass < 2; pass++) {
            ZeroMemory(rb, sizeof rb);
            USB_DESCRIPTOR_REQUEST *r = (USB_DESCRIPTOR_REQUEST *)rb;
            r->ConnectionIndex = port; r->SetupPacket.bmRequest = 0x80; r->SetupPacket.bRequest = USB_REQUEST_GET_DESCRIPTOR;
            r->SetupPacket.wValue = (USHORT)(0x0F << 8); r->SetupPacket.wIndex = 0;
            r->SetupPacket.wLength = (USHORT)(pass == 0 ? 5 : (bos_len < 512 ? bos_len : 512));
            n = 0;
            if (!DeviceIoControl(hh, IOCTL_USB_GET_DESCRIPTOR_FROM_NODE_CONNECTION, rb, sizeof rb, rb, sizeof rb, &n, NULL)) { bos_err = GetLastError(); break; }
            const BYTE *d = r->Data; DWORD got = n > sizeof(USB_DESCRIPTOR_REQUEST) ? n - (DWORD)sizeof(USB_DESCRIPTOR_REQUEST) : 0;
            if (got < 5 || d[1] != 0x0F) { bos_err = 13; break; }
            if (pass == 0) { bos_len = d[2] | (d[3] << 8); if (bos_len < 5) { bos_err = 13; break; } continue; }
            for (DWORD o = d[0]; o + 3 <= got && d[o] >= 3; o += d[o]) {
                if (d[o + 1] == 0x10 && d[o + 2] == 0x02 && o + 7 <= got) {
                    DWORD a = d[o + 3] | (d[o + 4] << 8) | ((DWORD)d[o + 5] << 16) | ((DWORD)d[o + 6] << 24);
                    lpm = (a >> 1) & 1; besl = (a >> 2) & 1;
                }
            }
            if (lpm < 0) lpm = 0;
        }
    }
    CloseHandle(hh);
    wprintf(L"pswsvc usb2lpm: %lc: %ls port %lu speed=%d bcd=%x.%02x bos=%lu lpm=%d besl=%d\n",
            letter, uid, port, speed, bcd >> 8, bcd & 0xFF, bos_err, lpm, besl); fflush(stdout);
    if (speed != 2 || bcd < 0x0201 || lpm == 0) {
        wprintf(L"pswsvc usb2lpm: no USB 2.0 LPM on this drive - nothing to do\n"); fflush(stdout);
        return 0;
    }
    wchar_t key[160]; HKEY k = NULL; DWORD one = 1, old = 0, ol = sizeof old;
    swprintf(key, 160, L"SYSTEM\\CurrentControlSet\\Control\\usbflags\\%04X%04X%04X", vid, pid, rev);
    LONG e = RegCreateKeyExW(HKEY_LOCAL_MACHINE, key, 0, NULL, 0, KEY_SET_VALUE | KEY_QUERY_VALUE, NULL, &k, NULL);
    if (e == ERROR_SUCCESS) {
        if (RegQueryValueExW(k, L"SkipBOSDescriptorQuery", NULL, NULL, (BYTE *)&old, &ol) != ERROR_SUCCESS) old = 0;
        e = RegSetValueExW(k, L"SkipBOSDescriptorQuery", 0, REG_DWORD, (const BYTE *)&one, sizeof one);
        RegCloseKey(k);
    }
    wprintf(L"pswsvc usb2lpm: SkipBOSDescriptorQuery=1 (%04X%04X%04X): err=%ld (was %lu)\n", vid, pid, rev, e, old); fflush(stdout);
    if (e != ERROR_SUCCESS) return 5;
    wchar_t root[4] = { letter, L':', L'\\', 0 }, orig_guid[128] = L"";
    GetVolumeNameForVolumeMountPointW(root, orig_guid, 128);
    flush_volume_letter(letter);
    int r = cycle_usb_port_dev(udev);
    if (r) {
        wprintf(L"pswsvc usb2lpm: port cycle failed (%d)\n", r); fflush(stdout);
        return 6;
    }
    int w = stick_wait_back(letter, orig_guid, L"usb2lpm", L" without USB 2.0 LPM");
    return w ? 7 : 1;
}

/* v1.4-PRE1.2: keep UASPStor idle power management off and USB selective suspend disabled in WinPE. */
static void ensure_winpe_uasp_params(void)
{
    HKEY hk = NULL; DWORD v1 = 1, v0 = 0;
    if (RegCreateKeyExW(HKEY_LOCAL_MACHINE, L"SYSTEM\\CurrentControlSet\\Services\\USB", 0, NULL, 0, KEY_SET_VALUE, NULL, &hk, NULL) == ERROR_SUCCESS) {
        RegSetValueExW(hk, L"DisableSelectiveSuspend", 0, REG_DWORD, (const BYTE *)&v1, sizeof v1);
        RegCloseKey(hk);
    }
    if (RegCreateKeyExW(HKEY_LOCAL_MACHINE, L"SYSTEM\\CurrentControlSet\\Services\\UASPStor\\Parameters", 0, NULL, 0, KEY_SET_VALUE, NULL, &hk, NULL) == ERROR_SUCCESS) {
        RegSetValueExW(hk, L"EnableIdlePowerManagement", 0, REG_DWORD, (const BYTE *)&v0, sizeof v0);
        RegCloseKey(hk);
    }
}

/* Emergency BOT fallback (pswbot.sys = copy of USBSTOR.SYS) used only when xHCI runs with >1 MSI (old firmware). */
static void ensure_winpe_uasp_fallback_bot(void)
{
    CopyFileW(L"X:\\Windows\\System32\\drivers\\USBSTOR.SYS", L"X:\\Windows\\System32\\drivers\\pswbot.sys", TRUE);
    HKEY hk = NULL;
    if (RegOpenKeyExW(HKEY_LOCAL_MACHINE, L"SYSTEM\\CurrentControlSet\\Services\\UASPStor", 0, KEY_SET_VALUE, &hk) == ERROR_SUCCESS) {
        static const wchar_t img[] = L"\\SystemRoot\\System32\\drivers\\pswbot.sys";
        RegSetValueExW(hk, L"ImagePath", 0, REG_EXPAND_SZ, (const BYTE *)img, (DWORD)((wcslen(img) + 1) * sizeof(wchar_t)));
        RegCloseKey(hk);
    }
}

/* r6.2.25 / v1.4-PRE1.2: keep native UASP when the parent xHCI already runs at 1 MSI (1-CPU WinPE MADT clamp).
 * Only if the parent xHCI still has >1 MSI (e.g. older firmware), fall back to USBSTOR (BOT) + port cycle/deferral. */
static int switchstick(wchar_t letter)
{
    letter = towupper(letter);
    if (letter < L'C' || letter > L'Z' || letter == L'X') return 87;
    wchar_t vpath[16], root[4] = { letter, L':', L'\\', 0 };
    swprintf(vpath, 16, L"\\\\.\\%lc:", letter);
    long stick = disk_number(vpath);
    if (stick < 0) {
        wprintf(L"pswsvc switchstick: %lc: disk number not found\n", letter); fflush(stdout);
        return 1;
    }

    HDEVINFO set = SetupDiGetClassDevsW(&PswDiskIf, NULL, NULL, DIGCF_PRESENT | DIGCF_DEVICEINTERFACE);
    if (set == INVALID_HANDLE_VALUE) return (int)GetLastError();
    SP_DEVICE_INTERFACE_DATA ifd; ZeroMemory(&ifd, sizeof ifd); ifd.cbSize = sizeof ifd;
    DEVINST stick_disk = 0, udev = 0;
    wchar_t uid[512] = L"";
    int is_uas = 0;
    for (DWORD i = 0; SetupDiEnumDeviceInterfaces(set, NULL, &PswDiskIf, i, &ifd); i++) {
        BYTE dbuf[2048]; SP_DEVICE_INTERFACE_DETAIL_DATA_W *det = (SP_DEVICE_INTERFACE_DETAIL_DATA_W *)dbuf; det->cbSize = sizeof *det;
        SP_DEVINFO_DATA dev; ZeroMemory(&dev, sizeof dev); dev.cbSize = sizeof dev;
        if (!SetupDiGetDeviceInterfaceDetailW(set, &ifd, det, sizeof dbuf, NULL, &dev)) continue;
        if (disk_number(det->DevicePath) != stick) continue;
        stick_disk = dev.DevInst;
        (void)set_noidle(stick_disk);
        (void)find_usb_devnode(stick_disk, &udev, uid, 512);
        DEVINST cur = stick_disk, parent = 0;
        for (int depth = 0; depth < 8; depth++) {
            wchar_t svc[128] = L""; ULONG sz = sizeof svc;
            if (CM_Get_DevNode_Registry_PropertyW(cur, CM_DRP_SERVICE, NULL, svc, &sz, 0) == CR_SUCCESS &&
                !_wcsicmp(svc, L"UASPStor")) {
                is_uas = 1;
                break;
            }
            if (CM_Get_Parent(&parent, cur, 0) != CR_SUCCESS) break;
            cur = parent;
        }
        break;
    }
    SetupDiDestroyDeviceInfoList(set);

    if (!stick_disk || !is_uas) {
        ensure_winpe_uasp_params();
        wprintf(L"pswsvc switchstick: disk %ld (%lc:) not on UASPStor (already BOT/non-UAS)\n", stick, letter); fflush(stdout);
        return 0;
    }

    ensure_winpe_uasp_params();
    int xmsi = udev ? usb_parent_xhci_msi(udev) : -1;
    /* v1.4-PRE1.4: always switch WinPE UAS sticks to safe BOT (pswbot.sys) regardless of xHCI MSI count. */

    wchar_t orig_guid[128] = L"";
    GetVolumeNameForVolumeMountPointW(root, orig_guid, 128);
    wprintf(L"pswsvc switchstick: disk %ld (%lc:, %ls) is on UASPStor (xHCI msi=%d) -> switching installer drive to USBSTOR (BOT)\n",
            stick, letter, uid[0] ? uid : L"USB", xmsi); fflush(stdout);
    flush_volume_letter(letter);

    ensure_winpe_uasp_fallback_bot();
    int b = switch_uas_to_bot(stick_disk);
    if (b == 1) Sleep(1000);
    if (b == 1 && xmsi > 1) {
        wprintf(L"pswsvc switchstick:   parent xHCI has %d MSI - deferring port reset to xhcimsi (avoiding 9-MSI port-cycle stall)\n", xmsi); fflush(stdout);
    } else if (udev) {
        int r = cycle_usb_port_dev(udev);
        if (r) wprintf(L"pswsvc switchstick:   port cycle returned %d\n", r);
    }
    return stick_wait_back(letter, orig_guid, L"switchstick", L" as BOT");
}

static BOOL WINAPI reboot_ctrl_ignore(DWORD ctrlType)
{
    (void)ctrlType;
    return TRUE;   /* never let ExitWindowsEx / wpeutil kill our NtShutdownSystem watchdog prematurely */
}

static int usbcycle(long stick)
{
    HDEVINFO set = SetupDiGetClassDevsW(&PswDiskIf, NULL, NULL, DIGCF_PRESENT | DIGCF_DEVICEINTERFACE);
    if (set == INVALID_HANDLE_VALUE) { wprintf(L"pswsvc usbcycle: SetupDiGetClassDevs error %lu\n", GetLastError()); return (int)GetLastError(); }
    SP_DEVICE_INTERFACE_DATA ifd; ZeroMemory(&ifd, sizeof ifd); ifd.cbSize = sizeof ifd;
    int cycled = 0; wchar_t cids[16][512];
    for (DWORD i = 0; SetupDiEnumDeviceInterfaces(set, NULL, &PswDiskIf, i, &ifd); i++) {
        BYTE dbuf[2048]; SP_DEVICE_INTERFACE_DETAIL_DATA_W *det = (SP_DEVICE_INTERFACE_DETAIL_DATA_W *)dbuf; det->cbSize = sizeof *det;
        SP_DEVINFO_DATA dev; ZeroMemory(&dev, sizeof dev); dev.cbSize = sizeof dev;
        if (!SetupDiGetDeviceInterfaceDetailW(set, &ifd, det, sizeof dbuf, NULL, &dev)) continue;
        STORAGE_BUS_TYPE bus; BOOLEAN rem; ULONGLONG len = disk_len(det->DevicePath, &bus, &rem);
        long num = disk_number(det->DevicePath);
        wchar_t id[512] = L""; SetupDiGetDeviceInstanceIdW(set, &dev, id, 512, NULL);
        if (!is_usb_disk(dev.DevInst, bus) || len == 0 || num < 0) continue;
        if (num == stick) {
            /* r6.2.24: disable idle power-down on the setup stick too (never cycled/detached while Setup runs) */
            (void)set_noidle(dev.DevInst);
            continue;
        }
        wprintf(L"pswsvc usbcycle: disk %ld %ls bus %d size %llu\n", num, id, (int)bus, len); fflush(stdout);
        (void)set_noidle(dev.DevInst);   /* v1.6 / r6.2.25: device + parent USB hubs */
        DEVINST udev = 0; wchar_t uid[512] = L"";
        int has_uid = (find_usb_devnode(dev.DevInst, &udev, uid, 512) == 0);
        int xmsi = has_uid ? usb_parent_xhci_msi(udev) : -1;
        /* v1.4-PRE1.4: always switch WinPE UAS disks to safe BOT (pswbot.sys). */
        ensure_winpe_uasp_fallback_bot();
        int b = switch_uas_to_bot(dev.DevInst);
        /* r6.2.25: ALWAYS port-cycle after switching UAS -> USBSTOR too so the USB 3 bridge resets out of
         * UAS AltSetting 1 (xHCI streams) and renegotiates the USB 3 link with U1/U2 LPM OFF. On a >1 MSI
         * PS5 xHCI, defer the port reset to xhcimsi (which resets all ports when pinning >1->1 MSI). */
        if (b == 1) Sleep(1000);
        int r = 0;
        if (b == 1 && xmsi > 1) {
            wprintf(L"pswsvc usbcycle:   parent xHCI has %d MSI - deferring port reset to xhcimsi (avoiding 9-MSI port-cycle stall)\n", xmsi); fflush(stdout);
        } else {
            r = has_uid ? cycle_usb_port_dev(udev) : cycle_usb_port(dev.DevInst);
            if (r) wprintf(L"pswsvc usbcycle:   port cycle not possible (%d)\n", r);
        }
        if (b == 1 || r == 0) {
            if (has_uid && cycled < 16) lstrcpynW(cids[cycled], uid, 512);
            cycled++;
        }
    }
    SetupDiDestroyDeviceInfoList(set);
    if (cycled) {
        /* r6.2.23: wait for re-enumeration (3s min, up to 45s for slow USB-NVMe bridges) before diskpart/Setup scans */
        Sleep(3000);
        for (int s = 3; s < 45; s++) {
            if (count_cycled_ready(cids, cycled < 16 ? cycled : 16) >= cycled) break;
            Sleep(1000);
        }
    }
    wprintf(L"pswsvc usbcycle: %d port(s) cycled/switched\n", cycled);
    return 0;
}

/* v1.12: empty card-reader slots are no stuck bridges (the firmware's Ps5UsbRecover skips them the same way) */
static int is_card_reader(const wchar_t *id)
{
    wchar_t u[512]; lstrcpynW(u, id, 512); CharUpperW(u);
    return wcsstr(u, L"SD/MMC") || wcsstr(u, L"MICRO_SD") || wcsstr(u, L"_SD&") || wcsstr(u, L"CARD") || wcsstr(u, L"READER") || wcsstr(u, L"_CF&") || wcsstr(u, L"MMC");
}

/* r6.2.25: detect when Windows Setup has entered the file-copy phase so usbwatch NEVER port-cycles a disk mid-install */
static int is_setup_copying(void)
{
    for (wchar_t d = L'C'; d <= L'Z'; d++) {
        if (d == L'X') continue;
        wchar_t bt[32];
        swprintf(bt, 32, L"%lc:\\$WINDOWS.~BT", d);
        if (GetFileAttributesW(bt) != INVALID_FILE_ATTRIBUTES) return 1;
    }
    return 0;
}

/* v1.12 / r6.2.25: USB disks that appear after the start get idle power-down off and one BOT switch + port cycle,
 * like usbcycle did; stops automatically once Windows Setup starts copying files so a target disk is never disrupted mid-copy. */
static int usbwatch(long stick)
{
    static wchar_t seen[64][512]; int nseen = 0, round = 0;
    for (DWORD t = GetTickCount(); GetTickCount() - t < 30u * 60u * 1000u; round++) {
        if (round > 0 && is_setup_copying()) {
            wprintf(L"pswsvc usbwatch: Windows Setup file copy active ($WINDOWS.~BT detected) - stopping watcher\n"); fflush(stdout);
            return 0;
        }
        HDEVINFO set = SetupDiGetClassDevsW(&PswDiskIf, NULL, NULL, DIGCF_PRESENT | DIGCF_DEVICEINTERFACE);
        if (set != INVALID_HANDLE_VALUE) {
            SP_DEVICE_INTERFACE_DATA ifd; ZeroMemory(&ifd, sizeof ifd); ifd.cbSize = sizeof ifd;
            for (DWORD i = 0; SetupDiEnumDeviceInterfaces(set, NULL, &PswDiskIf, i, &ifd); i++) {
                BYTE dbuf[2048]; SP_DEVICE_INTERFACE_DETAIL_DATA_W *det = (SP_DEVICE_INTERFACE_DETAIL_DATA_W *)dbuf; det->cbSize = sizeof *det;
                SP_DEVINFO_DATA dev; ZeroMemory(&dev, sizeof dev); dev.cbSize = sizeof dev;
                if (!SetupDiGetDeviceInterfaceDetailW(set, &ifd, det, sizeof dbuf, NULL, &dev)) continue;
                wchar_t id[512] = L""; SetupDiGetDeviceInstanceIdW(set, &dev, id, 512, NULL);
                int known = 0; for (int k = 0; k < nseen; k++) if (!lstrcmpiW(seen[k], id)) known = 1;
                if (known) continue;
                STORAGE_BUS_TYPE bus; BOOLEAN rem; ULONGLONG len = disk_len(det->DevicePath, &bus, &rem);
                long num = disk_number(det->DevicePath);
                if (round > 0 && (!is_usb_disk(dev.DevInst, bus) || len == 0)) continue;   /* not (yet) a USB disk with a size: look again later */
                if (nseen < 64) lstrcpynW(seen[nseen++], id, 512);
                if (round == 0) continue;   /* there at the start: usbcycle handled it */
                if (num == stick || is_noidle_set(dev.DevInst)) continue;   /* r6.2.23: never double-cycle a disk usbcycle already handled */
                wprintf(L"pswsvc usbwatch: new USB disk %ld %ls size %llu - idle power-down off\n", num, id, len); fflush(stdout);
                (void)set_noidle(dev.DevInst);
                DEVINST udev = 0; wchar_t uid[512] = L"";
                int has_uid = (find_usb_devnode(dev.DevInst, &udev, uid, 512) == 0);
                int xmsi = has_uid ? usb_parent_xhci_msi(udev) : -1;
                if (xmsi >= 0 && xmsi <= 1) {
                    ensure_winpe_uasp_params();
                    wprintf(L"pswsvc usbwatch:   parent xHCI has %d MSI -> keeping native UASP\n", xmsi); fflush(stdout);
                    continue;
                }
                ensure_winpe_uasp_fallback_bot();
                int b = switch_uas_to_bot(dev.DevInst);
                if (b == 1) { wprintf(L"pswsvc usbwatch:   switched UAS -> USBSTOR (BOT)\n"); fflush(stdout); Sleep(1000); }
                int r = has_uid ? cycle_usb_port_dev(udev) : cycle_usb_port(dev.DevInst);
                wprintf(L"pswsvc usbwatch:   %ls\n", r ? L"port cycle not possible" : L"cycled"); fflush(stdout);
            }
            SetupDiDestroyDeviceInfoList(set);
        }
        Sleep(10000);   /* r6.2.24: calm WinPE disk enumeration polling during Setup */
    }
    return 0;
}

static int usbreset(void)
{
    HDEVINFO set = SetupDiGetClassDevsW(&PswDiskIf, NULL, NULL, DIGCF_PRESENT | DIGCF_DEVICEINTERFACE);
    if (set == INVALID_HANDLE_VALUE) { wprintf(L"pswsvc usbreset: SetupDiGetClassDevs error %lu\n", GetLastError()); return (int)GetLastError(); }
    SP_DEVICE_INTERFACE_DATA ifd; ZeroMemory(&ifd, sizeof ifd); ifd.cbSize = sizeof ifd;
    int restarted = 0;
    for (DWORD i = 0; SetupDiEnumDeviceInterfaces(set, NULL, &PswDiskIf, i, &ifd); i++) {
        BYTE dbuf[2048]; SP_DEVICE_INTERFACE_DETAIL_DATA_W *det = (SP_DEVICE_INTERFACE_DETAIL_DATA_W *)dbuf; det->cbSize = sizeof *det;
        SP_DEVINFO_DATA dev; ZeroMemory(&dev, sizeof dev); dev.cbSize = sizeof dev;
        if (!SetupDiGetDeviceInterfaceDetailW(set, &ifd, det, sizeof dbuf, NULL, &dev)) continue;
        STORAGE_BUS_TYPE bus; BOOLEAN rem; ULONGLONG len = disk_len(det->DevicePath, &bus, &rem);
        wchar_t id[512] = L""; SetupDiGetDeviceInstanceIdW(set, &dev, id, 512, NULL);
        wprintf(L"pswsvc usbreset: %ls bus %d removable %d size %llu\n", id, (int)bus, (int)rem, len);
        if (!is_usb_disk(dev.DevInst, bus) || len != 0) continue;   /* v1.1: also "removable": a stuck bridge presents itself as an empty removable reader */
        if (is_card_reader(id)) { wprintf(L"pswsvc usbreset:   empty card reader - not restarted\n"); continue; }   /* v1.12 */
        SP_PROPCHANGE_PARAMS pc; ZeroMemory(&pc, sizeof pc); pc.ClassInstallHeader.cbSize = sizeof(SP_CLASSINSTALL_HEADER);
        pc.ClassInstallHeader.InstallFunction = DIF_PROPERTYCHANGE; pc.StateChange = DICS_PROPCHANGE; pc.Scope = DICS_FLAG_GLOBAL;
        if (!SetupDiSetClassInstallParamsW(set, &dev, &pc.ClassInstallHeader, sizeof pc) ||
            !SetupDiCallClassInstaller(DIF_PROPERTYCHANGE, set, &dev)) {
            wprintf(L"pswsvc usbreset:   restart failed, error %lu\n", GetLastError()); continue;
        }
        restarted++;
        Sleep(5000);
        len = disk_len(det->DevicePath, &bus, &rem);
        wprintf(L"pswsvc usbreset:   restarted, size now %llu\n", len);
        if (len == 0) {   /* v1.2: still 0 bytes - cycle the USB port (like unplug/replug) */
            int r = cycle_usb_port(dev.DevInst);
            if (r) wprintf(L"pswsvc usbreset:   port cycle not possible (%d)\n", r);
            Sleep(10000);
            wprintf(L"pswsvc usbreset:   after port cycle: see the disk list (the device re-enumerates with a new handle)\n");
        }
    }
    SetupDiDestroyDeviceInfoList(set);
    wprintf(L"pswsvc usbreset: %d disk(s) restarted\n", restarted);
    return 0;
}

/* v1.7 */
static int keepawake(long disk)
{
    wchar_t path[64]; swprintf(path, 64, L"\\\\.\\PhysicalDrive%ld", disk);
    BYTE *buf = (BYTE *)VirtualAlloc(NULL, 4096, MEM_COMMIT | MEM_RESERVE, PAGE_READWRITE);   /* page aligned for NO_BUFFERING */
    if (!buf) return 8;
    wprintf(L"pswsvc keepawake: %ls\n", path); fflush(stdout);
    for (ULONGLONG i = 0;; i++) {
        HANDLE h = CreateFileW(path, GENERIC_READ, FILE_SHARE_READ | FILE_SHARE_WRITE, NULL, OPEN_EXISTING, FILE_FLAG_NO_BUFFERING, NULL);
        if (h != INVALID_HANDLE_VALUE) {
            LARGE_INTEGER off; off.QuadPart = (LONGLONG)((i % 64) * 1048576ULL);   /* first 64 MiB, a different sector each time */
            DWORD n = 0;
            if (SetFilePointerEx(h, off, NULL, FILE_BEGIN)) (void)ReadFile(h, buf, 4096, &n, NULL);
            CloseHandle(h);
        }
        Sleep(15000);   /* r6.2.24: keep stick awake without interrupting install.wim reads every second */
    }
}

/* v1.9: the corner text of Windows (watermark) is a group of string-table entries in shell32.dll.mui; see
 * tools/psw-hide-watermark.py (same rules). Entries are blanked with spaces of the same length:
 *   - the test-mode entry (Testmodus / Test Mode / ...);
 *   - every entry holding "(Build %ws" in the 16 entries from the test-mode entry, and the entry after the last of them;
 *   - the entry "%ws Build %ws" and the following entries up to the end of its block (empty entry).
 * Language independent apart from the test-mode words. Returns the number of blanked entries. */
static DWORD wm_entry(const BYTE *b, DWORD len, DWORD k) { return (k + 2 <= len) ? (DWORD)(b[k] | (b[k + 1] << 8)) : 0; }
static int wm_has(const BYTE *b, DWORD k, DWORD n, const wchar_t *needle)
{
    DWORD m = (DWORD)wcslen(needle);
    for (DWORD i = 0; i + m <= n; i++) if (!memcmp(b + k + 2 + 2 * i, needle, 2 * m)) return 1;
    return 0;
}
static void wm_blank(BYTE *b, DWORD k, DWORD n) { for (DWORD c = 0; c < n; c++) { b[k + 2 + 2 * c] = ' '; b[k + 3 + 2 * c] = 0; } }
static int wm_patch(BYTE *b, DWORD len)
{
    static const wchar_t *needles[] = { L"Testmodus", L"Test Mode", L"Mode test", L"Modo de prueba", L"Modalit\x00e0 test" };
    BYTE *orig = (BYTE *)HeapAlloc(GetProcessHeap(), 0, len ? len : 1); int hits = 0;
    if (!orig) return 0;
    memcpy(orig, b, len);
    for (size_t q = 0; q < sizeof needles / sizeof needles[0]; q++) {
        DWORD nl = (DWORD)wcslen(needles[q]);
        for (DWORD i = 2; i + 2 * nl <= len; i += 2) {
            if (wm_entry(orig, len, i - 2) != nl || memcmp(orig + i, needles[q], 2 * nl)) continue;
            wm_blank(b, i - 2, nl); hits++;
            DWORD p = i - 2, last = 0; int have = 0;
            for (int e = 0; e < 16 && p + 2 <= len; e++) {
                DWORD n = wm_entry(orig, len, p);
                if (p + 2 + 2 * n > len) break;
                if (n && wm_has(orig, p, n, L"(Build %ws")) { wm_blank(b, p, n); hits++; last = p; have = 1; }
                p += 2 + 2 * n;
            }
            if (have) { DWORD q2 = last + 2 + 2 * wm_entry(orig, len, last), n2 = wm_entry(orig, len, q2); if (n2 && q2 + 2 + 2 * n2 <= len) { wm_blank(b, q2, n2); hits++; } }
        }
    }
    static const wchar_t bw[] = L"%ws Build %ws"; DWORD bl = 13;
    for (DWORD i = 2; i + 2 * bl <= len; i += 2) {
        if (wm_entry(orig, len, i - 2) != bl || memcmp(orig + i, bw, 2 * bl)) continue;
        DWORD p = i - 2;
        for (int e = 0; e < 16 && p + 2 <= len; e++) {
            DWORD n = wm_entry(orig, len, p);
            if (!n || p + 2 + 2 * n > len) break;
            wm_blank(b, p, n); hits++; p += 2 + 2 * n;
        }
    }
    HeapFree(GetProcessHeap(), 0, orig);
    return hits;
}
static BYTE *read_all(const wchar_t *f, DWORD *len)
{
    HANDLE h = CreateFileW(f, GENERIC_READ, FILE_SHARE_READ | FILE_SHARE_DELETE, NULL, OPEN_EXISTING, 0, NULL);
    if (h == INVALID_HANDLE_VALUE) return NULL;
    DWORD n = 0; *len = GetFileSize(h, NULL); BYTE *b = (BYTE *)HeapAlloc(GetProcessHeap(), 0, *len ? *len : 1);
    BOOL ok = b && ReadFile(h, b, *len, &n, NULL) && n == *len; CloseHandle(h);
    if (!ok && b) { HeapFree(GetProcessHeap(), 0, b); b = NULL; }
    return b;
}
static BOOL write_all(const wchar_t *f, const BYTE *b, DWORD len)
{
    HANDLE h = CreateFileW(f, GENERIC_WRITE, 0, NULL, CREATE_ALWAYS, 0, NULL); DWORD n = 0;
    BOOL ok = h != INVALID_HANDLE_VALUE && WriteFile(h, b, len, &n, NULL) && n == len;
    if (h != INVALID_HANDLE_VALUE) CloseHandle(h);
    return ok;
}
/* v1.9: patchmui <in> <out> - write the blanked copy (also when nothing was left to blank) */
static int patchmui(const wchar_t *in, const wchar_t *out)
{
    DWORD len = 0; BYTE *b = read_all(in, &len);
    if (!b) { wprintf(L"pswsvc patchmui: %ls: read error\n", in); return 2; }
    int hits = wm_patch(b, len); BOOL ok = write_all(out, b, len);
    wprintf(L"pswsvc patchmui: %ls: %d entries blanked -> %ls %ls\n", in, hits, out, ok ? L"ok" : L"WRITE FAILED");
    HeapFree(GetProcessHeap(), 0, b);
    return ok ? 0 : 3;
}
/* v1.8 (v1.9: full corner text): the RAM copy of Windows PE's shell32.dll.mui, swapped in by rename */
static int hidetestmode(void)
{
    wchar_t sys[MAX_PATH], pat[MAX_PATH]; GetSystemDirectoryW(sys, MAX_PATH);
    swprintf(pat, MAX_PATH, L"%ls\\*", sys);
    WIN32_FIND_DATAW fd; HANDLE fh = FindFirstFileW(pat, &fd);
    if (fh == INVALID_HANDLE_VALUE) return 2;
    do {
        if (!(fd.dwFileAttributes & FILE_ATTRIBUTE_DIRECTORY) || wcslen(fd.cFileName) != 5 || fd.cFileName[2] != L'-') continue;
        wchar_t f[MAX_PATH], fnew[MAX_PATH], fold[MAX_PATH]; DWORD len = 0;
        swprintf(f, MAX_PATH, L"%ls\\%ls\\shell32.dll.mui", sys, fd.cFileName);
        BYTE *b = read_all(f, &len);
        if (!b) continue;
        int hit = wm_patch(b, len); BOOL ok = TRUE;
        if (hit) {
            swprintf(fnew, MAX_PATH, L"%ls.psw-new", f); swprintf(fold, MAX_PATH, L"%ls.psw-orig", f);
            ok = write_all(fnew, b, len) && MoveFileExW(f, fold, MOVEFILE_REPLACE_EXISTING) && MoveFileExW(fnew, f, 0);
        }
        wprintf(L"pswsvc hidetestmode: %ls: %d entries %ls\n", f, hit, hit ? (ok ? L"hidden" : L"FAILED") : L"(nothing to hide)");
        HeapFree(GetProcessHeap(), 0, b);
    } while (FindNextFileW(fh, &fd));
    FindClose(fh);
    RedrawWindow(NULL, NULL, NULL, RDW_INVALIDATE | RDW_ERASE | RDW_ALLCHILDREN);
    SendMessageTimeoutW(HWND_BROADCAST, WM_SETTINGCHANGE, 0, (LPARAM)L"Environment", SMTO_ABORTIFHUNG, 2000, NULL);
    return 0;
}

/* v2.0: import a DER certificate into LocalMachine\Root and TrustedPublisher (WinPE has no certutil.exe) */
static int addcert(const wchar_t *path)
{
    DWORD len = 0;
    BYTE *der = read_all(path, &len);
    if (!der || !len) { wprintf(L"pswsvc addcert: %ls: read error\n", path); if (der) HeapFree(GetProcessHeap(), 0, der); return 2; }
    static const wchar_t *stores[] = { L"Root", L"TrustedPublisher" };
    int rc = 0;
    for (int i = 0; i < 2; i++) {
        HCERTSTORE st = CertOpenStore(CERT_STORE_PROV_SYSTEM_W, 0, 0,
                                      CERT_SYSTEM_STORE_LOCAL_MACHINE | CERT_STORE_OPEN_EXISTING_FLAG, stores[i]);
        if (!st) st = CertOpenStore(CERT_STORE_PROV_SYSTEM_W, 0, 0, CERT_SYSTEM_STORE_LOCAL_MACHINE, stores[i]);
        if (!st) { wprintf(L"pswsvc addcert: open %ls failed (%lu)\n", stores[i], GetLastError()); rc = 1; continue; }
        BOOL ok = CertAddEncodedCertificateToStore(st, X509_ASN_ENCODING | PKCS_7_ASN_ENCODING, der, len,
                                                   CERT_STORE_ADD_REPLACE_EXISTING, NULL);
        wprintf(L"pswsvc addcert: %ls -> %ls (%lu)\n", stores[i], ok ? L"ok" : L"FAILED", ok ? 0 : GetLastError());
        if (!ok) rc = 1;
        CertCloseStore(st, 0);
    }
    HeapFree(GetProcessHeap(), 0, der);
    return rc;
}

static int multi_sz_has_i(const wchar_t *buf, DWORD chars, const wchar_t *needle)
{
    DWORD pos = 0;
    while (pos < chars && buf[pos]) {
        const wchar_t *s = buf + pos;
        size_t sl = wcslen(s);
        if (!_wcsicmp(s, needle)) return 1;
        pos += (DWORD)sl + 1;
    }
    return 0;
}

static int multi_sz_contains_substr_i(const wchar_t *buf, DWORD chars, const wchar_t *sub)
{
    size_t nl = wcslen(sub);
    DWORD pos = 0;
    while (pos < chars && buf[pos]) {
        const wchar_t *s = buf + pos;
        size_t sl = wcslen(s);
        for (size_t i = 0; i + nl <= sl; i++) {
            if (!_wcsnicmp(s + i, sub, nl)) return 1;
        }
        pos += (DWORD)sl + 1;
    }
    return 0;
}

static void reg_set_dw(HKEY k, const wchar_t *name, DWORD val)
{
    RegSetValueExW(k, name, 0, REG_DWORD, (const BYTE *)&val, sizeof val);
}

static void reg_set_str(HKEY k, const wchar_t *name, DWORD type, const wchar_t *val)
{
    RegSetValueExW(k, name, 0, type, (const BYTE *)val, (DWORD)((wcslen(val) + 1) * sizeof(wchar_t)));
}

static void reg_prepend_multisz(HKEY k, const wchar_t *name, const wchar_t *item)
{
    wchar_t cur[2048]; DWORD cb = sizeof cur, type = 0;
    ZeroMemory(cur, sizeof cur);
    if (RegQueryValueExW(k, name, NULL, &type, (BYTE *)cur, &cb) == ERROR_SUCCESS && type == REG_MULTI_SZ) {
        if (multi_sz_has_i(cur, cb / sizeof(wchar_t), item)) return;
    } else {
        cb = 0;
    }
    wchar_t out[2048]; DWORD opos = 0;
    size_t il = wcslen(item);
    if (il + 2 >= 2048) return;
    memcpy(out, item, (il + 1) * sizeof(wchar_t));
    opos = (DWORD)(il + 1);
    DWORD cpos = 0, cchars = cb / sizeof(wchar_t);
    while (cpos < cchars && cur[cpos]) {
        size_t sl = wcslen(cur + cpos);
        if (opos + sl + 2 < 2048) {
            memcpy(out + opos, cur + cpos, (sl + 1) * sizeof(wchar_t));
            opos += (DWORD)(sl + 1);
        }
        cpos += (DWORD)(sl + 1);
    }
    out[opos++] = 0;
    RegSetValueExW(k, name, 0, REG_MULTI_SZ, (const BYTE *)out, opos * sizeof(wchar_t));
}

static void reg_remove_multisz(HKEY k, const wchar_t *name, const wchar_t *item)
{
    wchar_t cur[2048]; DWORD cb = sizeof cur, type = 0;
    ZeroMemory(cur, sizeof cur);
    if (RegQueryValueExW(k, name, NULL, &type, (BYTE *)cur, &cb) != ERROR_SUCCESS || type != REG_MULTI_SZ) return;
    if (!multi_sz_has_i(cur, cb / sizeof(wchar_t), item)) return;
    wchar_t out[2048]; DWORD opos = 0;
    DWORD cpos = 0, cchars = cb / sizeof(wchar_t);
    while (cpos < cchars && cur[cpos]) {
        size_t sl = wcslen(cur + cpos);
        if (_wcsicmp(cur + cpos, item) != 0 && opos + sl + 2 < 2048) {
            memcpy(out + opos, cur + cpos, (sl + 1) * sizeof(wchar_t));
            opos += (DWORD)(sl + 1);
        }
        cpos += (DWORD)(sl + 1);
    }
    if (opos == 0) {
        RegDeleteValueW(k, name);
    } else {
        out[opos++] = 0;
        RegSetValueExW(k, name, 0, REG_MULTI_SZ, (const BYTE *)out, opos * sizeof(wchar_t));
    }
}

/* v2.1: check if custom PSWloader drivers can load (testsigning ON for v1.2, OR UEFI Secure Boot ON for v1.3 CKS) */
typedef struct { ULONG Length; ULONG CodeIntegrityOptions; } PSW_CI_INFO;
typedef LONG (WINAPI *PFN_NtQuerySystemInformation)(ULONG, PVOID, ULONG, PULONG);
static int is_secureboot_on(void)
{
    HKEY hk = NULL;
    DWORD val = 0, sz = sizeof val, typ = 0;
    if (RegOpenKeyExW(HKEY_LOCAL_MACHINE, L"SYSTEM\\CurrentControlSet\\Control\\SecureBoot\\State", 0, KEY_READ, &hk) == ERROR_SUCCESS) {
        if (RegQueryValueExW(hk, L"UEFISecureBootEnabled", NULL, &typ, (BYTE *)&val, &sz) == ERROR_SUCCESS && typ == REG_DWORD && val == 1) {
            RegCloseKey(hk);
            return 1;
        }
        RegCloseKey(hk);
    }
    return 0;
}
static int is_testsigning_on(void)
{
    /* v1.14 (otherwise Windows Setup lists no PS5 disk): Windows PE's ProductPolicy has no
     * CodeIntegrity-AllowConfigurablePolicy-CustomKernelSigners - under Secure Boot the PSWloader-signed drivers do not
     * load there. Only test signing counts in Windows PE (the installed Windows gets Secure Boot + CKS). */
    if (is_secureboot_on())
        wprintf(L"pswsvc: UEFI Secure Boot is ON - Windows PE cannot use Custom Kernel Signers, test signing is needed here\n");
    HMODULE nt = GetModuleHandleW(L"ntdll.dll");
    if (!nt) return 1;
    PFN_NtQuerySystemInformation fn = (PFN_NtQuerySystemInformation)GetProcAddress(nt, "NtQuerySystemInformation");
    if (!fn) return 1;
    PSW_CI_INFO ci = { sizeof ci, 0 };
    ULONG ret = 0;
    if (fn(103 /* SystemCodeIntegrityInformation */, &ci, sizeof ci, &ret) != 0) return 1;
    wprintf(L"pswsvc: CodeIntegrityOptions=0x%08lx (testsigning=%d)\n", ci.CodeIntegrityOptions, (ci.CodeIntegrityOptions & 0x02) ? 1 : 0);
    return (ci.CodeIntegrityOptions & 0x02) ? 1 : 0;
}

/* v2.0: install ps5nvmsi + ps5m2flt in WinPE for ANY PCI NVMe (PCI\CC_010802) and restart the NVMe controller */
static int nvmeinit(const wchar_t *nvmsi_src, const wchar_t *m2flt_src)
{
    if (!is_testsigning_on()) {
        wprintf(L"pswsvc nvmeinit: TESTSIGNING is OFF - skipping filter attach to avoid breaking disks (error 577)\n");
        return 577;
    }
    wchar_t sys[MAX_PATH], dst_nv[MAX_PATH], dst_m2[MAX_PATH];
    GetSystemDirectoryW(sys, MAX_PATH);
    swprintf(dst_nv, MAX_PATH, L"%ls\\drivers\\ps5nvmsi.sys", sys);
    swprintf(dst_m2, MAX_PATH, L"%ls\\drivers\\ps5m2flt.sys", sys);
    BOOL c1 = CopyFileW(nvmsi_src, dst_nv, FALSE);
    BOOL c2 = CopyFileW(m2flt_src, dst_m2, FALSE);
    wprintf(L"pswsvc nvmeinit: copy ps5nvmsi=%ls ps5m2flt=%ls\n", c1 ? L"ok" : L"FAIL", c2 ? L"ok" : L"FAIL");

    HKEY hk = NULL, pk = NULL;
    if (RegCreateKeyExW(HKEY_LOCAL_MACHINE, L"SYSTEM\\CurrentControlSet\\Services\\ps5nvmsi", 0, NULL, 0, KEY_ALL_ACCESS, NULL, &hk, NULL) == ERROR_SUCCESS) {
        reg_set_dw(hk, L"Type", 1); reg_set_dw(hk, L"Start", 0); reg_set_dw(hk, L"ErrorControl", 1);
        reg_set_str(hk, L"Group", REG_SZ, L"SCSI miniport");
        reg_set_str(hk, L"ImagePath", REG_EXPAND_SZ, L"System32\\drivers\\ps5nvmsi.sys");
        reg_set_str(hk, L"DisplayName", REG_SZ, L"PS5 NVMe MSI proxy filter (ps5nvmsi)");
        if (RegCreateKeyExW(hk, L"Parameters", 0, NULL, 0, KEY_ALL_ACCESS, NULL, &pk, NULL) == ERROR_SUCCESS) {
            reg_set_str(pk, L"InstalledBy", REG_SZ, L"pswsvc");
            reg_set_dw(pk, L"MsiAddrTemplate", 0xFEE0000CU);
            reg_set_dw(pk, L"MsiDataTemplate", 0x4900U);
            reg_set_dw(pk, L"MsiDestKind", 2U);
            reg_set_dw(pk, L"OrigLowerFiltersPresent", 0U);
            RegCloseKey(pk);
        }
        RegDeleteKeyW(hk, L"StartOverride");
        RegCloseKey(hk);
    }
    if (RegCreateKeyExW(HKEY_LOCAL_MACHINE, L"SYSTEM\\CurrentControlSet\\Services\\ps5m2flt", 0, NULL, 0, KEY_ALL_ACCESS, NULL, &hk, NULL) == ERROR_SUCCESS) {
        reg_set_dw(hk, L"Type", 1); reg_set_dw(hk, L"Start", 0); reg_set_dw(hk, L"ErrorControl", 1);
        reg_set_str(hk, L"Group", REG_SZ, L"System Bus Extender");
        reg_set_str(hk, L"ImagePath", REG_EXPAND_SZ, L"System32\\drivers\\ps5m2flt.sys");
        reg_set_str(hk, L"DisplayName", REG_SZ, L"PS5 M.2 Nested GPT Overlay Filter");
        RegDeleteKeyW(hk, L"StartOverride");
        RegCloseKey(hk);
    }
    if (RegOpenKeyExW(HKEY_LOCAL_MACHINE, L"SYSTEM\\CurrentControlSet\\Services\\stornvme", 0, KEY_ALL_ACCESS, &hk) == ERROR_SUCCESS) {
        RegDeleteKeyW(hk, L"StartOverride");
        RegCloseKey(hk);
    }
    if (RegOpenKeyExW(HKEY_LOCAL_MACHINE, L"SYSTEM\\CurrentControlSet\\Control\\Class\\{4d36e967-e325-11ce-bfc1-08002be10318}", 0, KEY_ALL_ACCESS, &hk) == ERROR_SUCCESS) {
        reg_prepend_multisz(hk, L"UpperFilters", L"ps5m2flt");
        RegCloseKey(hk);
    }

    HDEVINFO set = SetupDiGetClassDevsW(NULL, L"PCI", NULL, DIGCF_PRESENT | DIGCF_ALLCLASSES);
    if (set == INVALID_HANDLE_VALUE) { wprintf(L"pswsvc nvmeinit: SetupDiGetClassDevs error %lu\n", GetLastError()); return 1; }
    SP_DEVINFO_DATA dev; ZeroMemory(&dev, sizeof dev); dev.cbSize = sizeof dev;
    int found = 0;
    for (DWORD i = 0; SetupDiEnumDeviceInfo(set, i, &dev); i++) {
        wchar_t ids[2048]; DWORD cb = 0; int is_nvme = 0;
        ZeroMemory(ids, sizeof ids);
        if (SetupDiGetDeviceRegistryPropertyW(set, &dev, SPDRP_COMPATIBLEIDS, NULL, (BYTE *)ids, sizeof ids - 2, &cb))
            is_nvme |= multi_sz_contains_substr_i(ids, cb / sizeof(wchar_t), L"PCI\\CC_010802");
        ZeroMemory(ids, sizeof ids);
        if (!is_nvme && SetupDiGetDeviceRegistryPropertyW(set, &dev, SPDRP_HARDWAREID, NULL, (BYTE *)ids, sizeof ids - 2, &cb))
            is_nvme |= multi_sz_contains_substr_i(ids, cb / sizeof(wchar_t), L"PCI\\CC_010802");
        if (!is_nvme) continue;
        found++;
        wchar_t inst[512] = L"";
        SetupDiGetDeviceInstanceIdW(set, &dev, inst, 512, NULL);
        wprintf(L"pswsvc nvmeinit: found NVMe %ls\n", inst);

        /* Set LowerFilters = ps5nvmsi on this PCI NVMe devnode */
        wchar_t lf[1024]; DWORD lf_cb = 0; ZeroMemory(lf, sizeof lf);
        if (!SetupDiGetDeviceRegistryPropertyW(set, &dev, SPDRP_LOWERFILTERS, NULL, (BYTE *)lf, sizeof lf - 4, &lf_cb) ||
            !multi_sz_has_i(lf, lf_cb / sizeof(wchar_t), L"ps5nvmsi")) {
            wchar_t nlf[1024]; DWORD pos = 0;
            wcscpy(nlf, L"ps5nvmsi"); pos = 9;
            DWORD cpos = 0, cchars = lf_cb / sizeof(wchar_t);
            while (cpos < cchars && lf[cpos]) {
                size_t sl = wcslen(lf + cpos);
                if (pos + sl + 2 < 1024) { memcpy(nlf + pos, lf + cpos, (sl + 1) * sizeof(wchar_t)); pos += (DWORD)(sl + 1); }
                cpos += (DWORD)(sl + 1);
            }
            nlf[pos++] = 0;
            BOOL ok = SetupDiSetDeviceRegistryPropertyW(set, &dev, SPDRP_LOWERFILTERS, (const BYTE *)nlf, pos * sizeof(wchar_t));
            wprintf(L"pswsvc nvmeinit:   LowerFilters=ps5nvmsi: %ls (%lu)\n", ok ? L"ok" : L"FAIL", ok ? 0 : GetLastError());
        }

        /* Set MSISupported=1 and MessageNumberLimit=1 in hardware Device Parameters */
        HKEY hwk = NULL;
        if (CM_Open_DevNode_Key(dev.DevInst, KEY_ALL_ACCESS, 0, RegDisposition_OpenAlways, &hwk, CM_REGISTRY_HARDWARE) == CR_SUCCESS) {
            HKEY msik = NULL;
            if (RegCreateKeyExW(hwk, L"Interrupt Management\\MessageSignaledInterruptProperties", 0, NULL, 0, KEY_ALL_ACCESS, NULL, &msik, NULL) == ERROR_SUCCESS) {
                reg_set_dw(msik, L"MSISupported", 1);
                reg_set_dw(msik, L"MessageNumberLimit", 1);
                RegCloseKey(msik);
                wprintf(L"pswsvc nvmeinit:   MSISupported=1 MessageNumberLimit=1 ok\n");
            }
            RegCloseKey(hwk);
        }

        /* Restart the NVMe PCI device so ps5nvmsi attaches and stornvme starts cleanly */
        SP_PROPCHANGE_PARAMS pc; ZeroMemory(&pc, sizeof pc);
        pc.ClassInstallHeader.cbSize = sizeof(SP_CLASSINSTALL_HEADER);
        pc.ClassInstallHeader.InstallFunction = DIF_PROPERTYCHANGE;
        pc.Scope = DICS_FLAG_GLOBAL;
        pc.StateChange = DICS_DISABLE;
        BOOL d_ok = SetupDiSetClassInstallParamsW(set, &dev, &pc.ClassInstallHeader, sizeof pc) &&
                    SetupDiCallClassInstaller(DIF_PROPERTYCHANGE, set, &dev);
        Sleep(500);
        pc.StateChange = DICS_ENABLE;
        BOOL e_ok = SetupDiSetClassInstallParamsW(set, &dev, &pc.ClassInstallHeader, sizeof pc) &&
                    SetupDiCallClassInstaller(DIF_PROPERTYCHANGE, set, &dev);
        if (!e_ok) {
            pc.StateChange = DICS_PROPCHANGE;
            e_ok = SetupDiSetClassInstallParamsW(set, &dev, &pc.ClassInstallHeader, sizeof pc) &&
                   SetupDiCallClassInstaller(DIF_PROPERTYCHANGE, set, &dev);
        }
        wprintf(L"pswsvc nvmeinit:   restart disable=%d enable=%d (err=%lu)\n", (int)d_ok, (int)e_ok, e_ok ? 0 : GetLastError());
    }
    SetupDiDestroyDeviceInfoList(set);
    if (found) {
        DEVINST root = 0;
        if (CM_Locate_DevNodeW(&root, NULL, CM_LOCATE_DEVNODE_NORMAL) == CR_SUCCESS)
            CM_Reenumerate_DevNode(root, CM_REENUMERATE_SYNCHRONOUS);
        Sleep(3000);
    }
    wprintf(L"pswsvc nvmeinit: %d NVMe controller(s) processed\n", found);
    return 0;
}

/* v2.1: enable SeBackupPrivilege + SeRestorePrivilege so RegLoadKeyW / RegUnLoadKeyW work in WinPE */
static int is_ps5_pro_hw(wchar_t *gpu_id_out, size_t gpu_cap);
static void enable_reg_privs(void)
{
    HANDLE tok = NULL;
    if (!OpenProcessToken(GetCurrentProcess(), TOKEN_ADJUST_PRIVILEGES | TOKEN_QUERY, &tok)) return;
    static const wchar_t *privs[] = { SE_RESTORE_NAME, SE_BACKUP_NAME };
    for (int i = 0; i < 2; i++) {
        TOKEN_PRIVILEGES tp; ZeroMemory(&tp, sizeof tp);
        if (LookupPrivilegeValueW(NULL, privs[i], &tp.Privileges[0].Luid)) {
            tp.PrivilegeCount = 1;
            tp.Privileges[0].Attributes = SE_PRIVILEGE_ENABLED;
            AdjustTokenPrivileges(tok, FALSE, &tp, sizeof tp, NULL, NULL);
        }
    }
    CloseHandle(tok);
}

static int offline_pe_version(const wchar_t *path, WORD *build, WORD *ubr)
{
    DWORD dummy = 0, sz = GetFileVersionInfoSizeW(path, &dummy);
    if (!sz || sz > 2 * 1024 * 1024) return 0;
    BYTE *buf = (BYTE *)HeapAlloc(GetProcessHeap(), 0, sz);
    if (!buf) return 0;
    int ok = 0;
    if (GetFileVersionInfoW(path, 0, sz, buf)) {
        VS_FIXEDFILEINFO *ffi = NULL; UINT len = 0;
        if (VerQueryValueW(buf, L"\\", (LPVOID *)&ffi, &len) && ffi && len >= sizeof(VS_FIXEDFILEINFO)) {
            *build = HIWORD(ffi->dwFileVersionLS);
            *ubr   = LOWORD(ffi->dwFileVersionLS);
            ok = 1;
        }
    }
    HeapFree(GetProcessHeap(), 0, buf);
    return ok;
}

/* Returns 1 = eligible (Win 11 Pro/Ent/Edu >= 26100.8300 or >= 26300), 0 = ineligible, -1 = hive locked/unreadable */
static int offline_cks_eligible(wchar_t drive, FILE *logf)
{
    wchar_t pKrnl[MAX_PATH], pCi[MAX_PATH], swHive[MAX_PATH];
    swprintf(pKrnl, MAX_PATH, L"%lc:\\Windows\\System32\\ntoskrnl.exe", drive);
    swprintf(pCi,   MAX_PATH, L"%lc:\\Windows\\System32\\ci.dll", drive);
    WORD b1 = 0, u1 = 0, b2 = 0, u2 = 0;
    int ok1 = offline_pe_version(pKrnl, &b1, &u1);
    int ok2 = offline_pe_version(pCi, &b2, &u2);
    if (!ok1 && !ok2) return -1;
    WORD build = ok1 ? b1 : b2;
    if (ok2 && b2 > build) build = b2;
    WORD ubr = (ok1 && u1 > u2) ? u1 : u2;
    if (ok2 && !ok1) ubr = u2;
    if (build < 26100 || (build < 26300 && ubr < 8300)) {
        if (logf) { fwprintf(logf, L"nvmewatch: %lc:\\ CKS ineligible (build 10.0.%u.%u predates 26100.8300 / 26300)\n", drive, build, ubr); fflush(logf); }
        return 0;
    }

    swprintf(swHive, MAX_PATH, L"%lc:\\Windows\\System32\\config\\SOFTWARE", drive);
    if (GetFileAttributesW(swHive) == INVALID_FILE_ATTRIBUTES) return -1;
    static const wchar_t kSwKey[] = L"PSW_OFFLINE_SW";
    RegUnLoadKeyW(HKEY_LOCAL_MACHINE, kSwKey);
    LONG swrc = RegLoadKeyW(HKEY_LOCAL_MACHINE, kSwKey, swHive);
    if (swrc != ERROR_SUCCESS) {
        if (logf) { fwprintf(logf, L"nvmewatch: %lc:\\ CKS deferred (SOFTWARE hive busy rc=%ld)\n", drive, swrc); fflush(logf); }
        return -1;
    }
    wchar_t ed[128] = L"";
    int gotEd = 0;
    HKEY hk = NULL;
    if (RegOpenKeyExW(HKEY_LOCAL_MACHINE, L"PSW_OFFLINE_SW\\Microsoft\\Windows NT\\CurrentVersion", 0, KEY_READ, &hk) == ERROR_SUCCESS) {
        DWORD tp = 0, cb = sizeof(ed) - sizeof(wchar_t);
        if (RegQueryValueExW(hk, L"EditionID", NULL, &tp, (LPBYTE)ed, &cb) == ERROR_SUCCESS && tp == REG_SZ && ed[0]) gotEd = 1;
        RegCloseKey(hk);
    }
    RegUnLoadKeyW(HKEY_LOCAL_MACHINE, kSwKey);
    if (!gotEd) return -1;
    if (_wcsnicmp(ed, L"Core", 4) == 0) {
        if (logf) { fwprintf(logf, L"nvmewatch: %lc:\\ CKS ineligible (EditionID=%ls, build 10.0.%u.%u)\n", drive, ed, build, ubr); fflush(logf); }
        return 0;
    }
    if (logf) { fwprintf(logf, L"nvmewatch: %lc:\\ CKS eligible (EditionID=%ls, build 10.0.%u.%u)\n", drive, ed, build, ubr); fflush(logf); }
    return 1;
}

/* Find the target ESP volume on targetDisk (has bootmgfw.efi, NOT sources\boot.wim). Returns 1 if found. */
static int find_esp_on_disk(long targetDisk, wchar_t *outVol, size_t outCap)
{
    if (targetDisk < 0 || !outVol || outCap < 16) return 0;
    outVol[0] = 0;
    wchar_t vol[MAX_PATH];
    HANDLE hv = FindFirstVolumeW(vol, MAX_PATH);
    if (hv == INVALID_HANDLE_VALUE) return 0;
    int found = 0;
    do {
        wchar_t vdev[MAX_PATH];
        lstrcpynW(vdev, vol, MAX_PATH);
        size_t n = wcslen(vdev);
        while (n > 0 && vdev[n - 1] == L'\\') vdev[--n] = 0;
        if (disk_number(vdev) != targetDisk) continue;
        wchar_t pBoot[MAX_PATH + 64], pWim[MAX_PATH + 64];
        swprintf(pBoot, MAX_PATH + 64, L"%lsEFI\\Microsoft\\Boot\\bootmgfw.efi", vol);
        swprintf(pWim,  MAX_PATH + 64, L"%lssources\\boot.wim", vol);
        if (GetFileAttributesW(pBoot) != INVALID_FILE_ATTRIBUTES &&
            GetFileAttributesW(pWim)  == INVALID_FILE_ATTRIBUTES) {
            lstrcpynW(outVol, vol, (int)outCap);
            found = 1;
            break;
        }
    } while (FindNextVolumeW(hv, vol, MAX_PATH));
    FindVolumeClose(hv);
    return found;
}

static void mirror_to_rundir(wchar_t stick, const wchar_t *src, const wchar_t *name);

/* v2.1: inject ps5nvmsi + ps5m2flt as boot-start drivers into an offline Windows installation on <drive>:\ */
/* v2.4 (PSWloader v1.3.4, LTSC 2024 support): also disable offline VBS/HVCI and stage the CKS .cip policy
 * into System32\CodeIntegrity\CiPolicies\Active so Windows 11 Enterprise/IoT LTSC 2024 boots cleanly on first start. */
static int inject_offline_nvme(wchar_t drive, wchar_t stick_drive, const wchar_t *nvmsi_src, const wchar_t *m2flt_src, FILE *logf)
{
    wchar_t hive[MAX_PATH], dst_nv[MAX_PATH], dst_m2[MAX_PATH];
    swprintf(hive, MAX_PATH, L"%lc:\\Windows\\System32\\config\\SYSTEM", drive);
    swprintf(dst_nv, MAX_PATH, L"%lc:\\Windows\\System32\\drivers\\ps5nvmsi.sys", drive);
    swprintf(dst_m2, MAX_PATH, L"%lc:\\Windows\\System32\\drivers\\ps5m2flt.sys", drive);

    /* v1.11 (USB-NVMe Windows 0x7B): the bus of the target disk decides the SCSIAdapter class filter (4b) and USB boot-critical flags (3c) */
    wchar_t vol[16]; STORAGE_BUS_TYPE bus = BusTypeUnknown; BOOLEAN rem = FALSE;
    swprintf(vol, 16, L"\\\\.\\%lc:", drive); disk_len(vol, &bus, &rem);
    if (bus == BusTypeUnknown) {
        long dn = disk_number(vol);
        if (dn >= 0) {
            wchar_t dpath[64]; swprintf(dpath, 64, L"\\\\.\\PhysicalDrive%ld", dn);
            disk_len(dpath, &bus, &rem);
        }
    }
    enable_reg_privs();
    LONG rc = ERROR_SHARING_VIOLATION;
    int attempt = 0;
    for (attempt = 0; attempt < 60; attempt++) {
        RegUnLoadKeyW(HKEY_LOCAL_MACHINE, L"PSW_OFFLINE_SYS");
        rc = RegLoadKeyW(HKEY_LOCAL_MACHINE, L"PSW_OFFLINE_SYS", hive);
        if (rc == ERROR_SUCCESS) break;
        if (attempt + 1 < 60) Sleep(100);
    }
    if (rc != ERROR_SUCCESS) {
        if (logf) { fwprintf(logf, L"nvmewatch: RegLoadKey %ls failed (%ld) after %d attempts - will retry\n", hive, rc, attempt + 1); fflush(logf); }
        return 0; /* retry later (hive may be locked by Setup) */
    }
    if (attempt > 0 && logf) {
        fwprintf(logf, L"nvmewatch: RegLoadKey %ls succeeded on attempt %d\n", hive, attempt + 1);
        fflush(logf);
    }

    BOOL c1 = CopyFileW(nvmsi_src, dst_nv, FALSE);
    BOOL c2 = CopyFileW(m2flt_src, dst_m2, FALSE);
    if (logf) { fwprintf(logf, L"nvmewatch: %lc:\\ copy ps5nvmsi=%d ps5m2flt=%d\n", drive, (int)c1, (int)c2); fflush(logf); }

    int patched_ok = 0;
    HKEY root = NULL;
    if (RegOpenKeyExW(HKEY_LOCAL_MACHINE, L"PSW_OFFLINE_SYS", 0, KEY_ALL_ACCESS, &root) == ERROR_SUCCESS) {
        DWORD csnum = 1, cb = sizeof csnum;
        HKEY sel = NULL;
        if (RegOpenKeyExW(root, L"Select", 0, KEY_READ, &sel) == ERROR_SUCCESS) {
            RegQueryValueExW(sel, L"Default", NULL, NULL, (BYTE *)&csnum, &cb);
            RegCloseKey(sel);
        }
        wchar_t cs[64]; swprintf(cs, 64, L"ControlSet%03lu", (unsigned long)(csnum ? csnum : 1));
        wchar_t sub[512]; HKEY hk = NULL, pk = NULL;
        int nv_key_ok = 0, m2_key_ok = 0;

        /* 1. Services\ps5nvmsi (boot-start, BootFlags=0x14 for winload USB/Stage-2 boot) */
        swprintf(sub, 512, L"%ls\\Services\\ps5nvmsi", cs);
        if (RegCreateKeyExW(root, sub, 0, NULL, 0, KEY_ALL_ACCESS, NULL, &hk, NULL) == ERROR_SUCCESS) {
            reg_set_dw(hk, L"Type", 1); reg_set_dw(hk, L"Start", 0); reg_set_dw(hk, L"ErrorControl", 1);
            reg_set_dw(hk, L"BootFlags", 0x14U);
            reg_set_str(hk, L"Group", REG_SZ, L"System Bus Extender");
            reg_set_str(hk, L"ImagePath", REG_EXPAND_SZ, L"System32\\drivers\\ps5nvmsi.sys");
            reg_set_str(hk, L"DisplayName", REG_SZ, L"PS5 NVMe MSI proxy filter (ps5nvmsi)");
            if (RegCreateKeyExW(hk, L"Parameters", 0, NULL, 0, KEY_ALL_ACCESS, NULL, &pk, NULL) == ERROR_SUCCESS) {
                reg_set_str(pk, L"InstalledBy", REG_SZ, L"pswsvc-offline");
                reg_set_dw(pk, L"MsiAddrTemplate", 0xFEE0000CU);
                reg_set_dw(pk, L"MsiDataTemplate", 0x4900U);
                reg_set_dw(pk, L"MsiDestKind", 2U);
                reg_set_dw(pk, L"OrigLowerFiltersPresent", 0U);
                RegCloseKey(pk);
            }
            RegDeleteKeyW(hk, L"StartOverride");
            RegCloseKey(hk);
            nv_key_ok = 1;
        }

        /* 2. Services\ps5m2flt (boot-start) */
        swprintf(sub, 512, L"%ls\\Services\\ps5m2flt", cs);
        if (RegCreateKeyExW(root, sub, 0, NULL, 0, KEY_ALL_ACCESS, NULL, &hk, NULL) == ERROR_SUCCESS) {
            reg_set_dw(hk, L"Type", 1); reg_set_dw(hk, L"Start", 0); reg_set_dw(hk, L"ErrorControl", 1);
            reg_set_str(hk, L"Group", REG_SZ, L"System Bus Extender");
            reg_set_str(hk, L"ImagePath", REG_EXPAND_SZ, L"System32\\drivers\\ps5m2flt.sys");
            reg_set_str(hk, L"DisplayName", REG_SZ, L"PS5 M.2 Nested GPT Overlay Filter");
            RegDeleteKeyW(hk, L"StartOverride");
            RegCloseKey(hk);
            m2_key_ok = 1;
        }

        /* 3. Services\stornvme (ensure boot-start and remove StartOverride) */
        swprintf(sub, 512, L"%ls\\Services\\stornvme", cs);
        if (RegOpenKeyExW(root, sub, 0, KEY_ALL_ACCESS, &hk) == ERROR_SUCCESS) {
            reg_set_dw(hk, L"Start", 0);
            RegDeleteKeyW(hk, L"StartOverride");
            RegCloseKey(hk);
        }

        /* 3b. v1.4-PRE1.4: restore Bulk-Only Transport (pswbot.sys = USBSTOR.SYS copy) as the safe generic
         * target default with EnableIdlePowerManagement=0 and DisableSelectiveSuspend=1. Native UASP
         * (uaspstor.sys) is now an explicit opt-in via SOFTWARE\PSWloader\UsbNativeUasp = 1. */
        {
            wchar_t us[MAX_PATH], pb[MAX_PATH];
            swprintf(us, MAX_PATH, L"%lc:\\Windows\\System32\\drivers\\USBSTOR.SYS", drive);
            swprintf(pb, MAX_PATH, L"%lc:\\Windows\\System32\\drivers\\pswbot.sys", drive);
            BOOL cb = CopyFileW(us, pb, FALSE);
            swprintf(sub, 512, L"%ls\\Services\\UASPStor", cs);
            if (cb && RegOpenKeyExW(root, sub, 0, KEY_ALL_ACCESS, &hk) == ERROR_SUCCESS) {
                reg_set_str(hk, L"ImagePath", REG_EXPAND_SZ, L"\\SystemRoot\\System32\\drivers\\pswbot.sys");
                RegDeleteKeyW(hk, L"StartOverride");
                RegCloseKey(hk);
            }
            swprintf(sub, 512, L"%ls\\Services\\UASPStor\\Parameters", cs);
            if (RegCreateKeyExW(root, sub, 0, NULL, 0, KEY_ALL_ACCESS, NULL, &hk, NULL) == ERROR_SUCCESS) {
                reg_set_dw(hk, L"EnableIdlePowerManagement", 0U);
                RegCloseKey(hk);
            }
            swprintf(sub, 512, L"%ls\\Services\\USB", cs);
            if (RegCreateKeyExW(root, sub, 0, NULL, 0, KEY_ALL_ACCESS, NULL, &hk, NULL) == ERROR_SUCCESS) {
                reg_set_dw(hk, L"DisableSelectiveSuspend", 1U);
                RegCloseKey(hk);
            }
            if (logf) { fwprintf(logf, L"nvmewatch: %lc:\\ safe USB BOT (pswbot.sys) set (EnableIdlePowerManagement=0, DisableSelectiveSuspend=1, copy %d)\n", drive, (int)cb); fflush(logf); }
        }

        /* 3c. v2.5 (PSWloader v1.3.4, 79% first-reboot 0x7B fix): because pswdisk.sys spoofs USB target drives as SATA
         * during WinPE Setup, Windows Setup leaves Control\BootDriverFlags=0 and the USB storage stack at Start=3
         * (Demand). For any non-NVMe target (USB SSD/HDD), promote USBXHCI/UCX01000/USBHUB3/USBSTOR/UASPStor to boot-start. */
        if (bus != BusTypeNvme) {
            swprintf(sub, 512, L"%ls\\Control", cs);
            if (RegOpenKeyExW(root, sub, 0, KEY_ALL_ACCESS, &hk) == ERROR_SUCCESS) {
                reg_set_dw(hk, L"BootDriverFlags", 0x14U);
                RegCloseKey(hk);
            }
            static const wchar_t * const usb_svcs[] = { L"USBXHCI", L"UCX01000", L"USBHUB3", L"USBSTOR", L"UASPStor" };
            int usb_ok = 0;
            for (int u = 0; u < 5; u++) {
                swprintf(sub, 512, L"%ls\\Services\\%ls", cs, usb_svcs[u]);
                if (RegOpenKeyExW(root, sub, 0, KEY_ALL_ACCESS, &hk) == ERROR_SUCCESS) {
                    reg_set_dw(hk, L"Start", 0U);
                    reg_set_dw(hk, L"BootFlags", 0x14U);
                    RegDeleteKeyW(hk, L"StartOverride");
                    RegCloseKey(hk);
                    usb_ok++;
                }
            }
            if (logf) { fwprintf(logf, L"nvmewatch: %lc:\\ USB boot-critical flags set (bus=%d, BootDriverFlags=0x14, %d/5 USB services boot-start)\n", drive, (int)bus, usb_ok); fflush(logf); }
        }

        /* 4. DiskDrive class UpperFilters = ps5m2flt before PartMgr */
        swprintf(sub, 512, L"%ls\\Control\\Class\\{4d36e967-e325-11ce-bfc1-08002be10318}", cs);
        if (RegOpenKeyExW(root, sub, 0, KEY_ALL_ACCESS, &hk) == ERROR_SUCCESS) {
            reg_prepend_multisz(hk, L"UpperFilters", L"ps5m2flt");
            RegCloseKey(hk);
        }

        /* 4b. SCSIAdapter class LowerFilters = ps5nvmsi (works on first boot of a fresh install regardless of ParentIdPrefix!)
         * v1.11: ONLY when the target is the internal M.2 (NVMe bus; unknown = as before). On a USB target the class filter sat
         * under UASPStor of the boot disk too: once Windows demoted ps5nvmsi (StartOverride 0=3) the filter did not
         * load, UASPStor failed and the USB Windows died with 0x7B (P2 C0000034). The INF attaches ps5nvmsi per device. */
        swprintf(sub, 512, L"%ls\\Control\\Class\\{4d36e97b-e325-11ce-bfc1-08002be10318}", cs);
        if (logf) { fwprintf(logf, L"nvmewatch: %lc:\\ target bus %d -> SCSIAdapter class filter %ls\n", drive, (int)bus,
                             (bus == BusTypeNvme || bus == BusTypeUnknown) ? L"set" : L"NOT set (not the internal M.2)"); fflush(logf); }
        if ((bus == BusTypeNvme || bus == BusTypeUnknown) && RegCreateKeyExW(root, sub, 0, NULL, 0, KEY_ALL_ACCESS, NULL, &hk, NULL) == ERROR_SUCCESS) {
            reg_prepend_multisz(hk, L"LowerFilters", L"ps5nvmsi");
            RegCloseKey(hk);
        }

        /* 4b2. v1.4-PRE1.2: Attach ps5nvmsi temporarily to USB class LowerFilters on ALL PS5 consoles so 1022:13DE/13DD/13ED/13EE
         * are clamped to 1 MSI on CPU 0 ALREADY during Stage 2 ("Getting devices ready") before psw-specialize runs.
         * ps5nvmsi 0.9.7+ attaches ONLY to PS5 xHCI IDs as ClampOnly (no ARI/SFC); psw-specialize strips this class filter. */
        {
            swprintf(sub, 512, L"%ls\\Control\\Class\\{36fc9e60-c465-11cf-8056-444553540000}", cs);
            if (RegCreateKeyExW(root, sub, 0, NULL, 0, KEY_ALL_ACCESS, NULL, &hk, NULL) == ERROR_SUCCESS) {
                reg_prepend_multisz(hk, L"LowerFilters", L"ps5nvmsi");
                RegCloseKey(hk);
                if (logf) { fwprintf(logf, L"nvmewatch: %lc:\\ PS5 xHCI -> USB class LowerFilters += ps5nvmsi (Stage 2 1-MSI CPU0 clamp)\n", drive); fflush(logf); }
            }
        }

        /* 4c. v2.4 (Windows 11 LTSC 2024 / Enterprise): ensure VBS + HVCI (Memory Integrity) are disabled in the
         * offline SYSTEM hive so CKS/test-signed ps5nvmsi.sys & ps5m2flt.sys can load on the very first boot. */
        swprintf(sub, 512, L"%ls\\Control\\DeviceGuard", cs);
        if (RegCreateKeyExW(root, sub, 0, NULL, 0, KEY_ALL_ACCESS, NULL, &hk, NULL) == ERROR_SUCCESS) {
            reg_set_dw(hk, L"EnableVirtualizationBasedSecurity", 0);
            RegCloseKey(hk);
        }
        swprintf(sub, 512, L"%ls\\Control\\DeviceGuard\\Scenarios\\HypervisorEnforcedCodeIntegrity", cs);
        if (RegCreateKeyExW(root, sub, 0, NULL, 0, KEY_ALL_ACCESS, NULL, &hk, NULL) == ERROR_SUCCESS) {
            reg_set_dw(hk, L"Enabled", 0);
            RegCloseKey(hk);
        }

        /* 4d. v2.4 / v2.5: stage signed PS5-CKS-2026 policy (.cip) into target CodeIntegrity\CiPolicies\Active
         * ONLY when target OS build & EditionID are confirmed eligible (non-Core, >= 26100.8300 or >= 26300). */
        if (stick_drive) {
            wchar_t cks_src[MAX_PATH], ci_dir[MAX_PATH], cks_dst[MAX_PATH];
            swprintf(cks_src, MAX_PATH, L"%lc:\\PSW\\cks\\{C8424424-16CB-4E5F-A0D9-4B7DDF387BFE}.cip", stick_drive);
            swprintf(cks_dst, MAX_PATH, L"%lc:\\Windows\\System32\\CodeIntegrity\\CiPolicies\\Active\\{C8424424-16CB-4E5F-A0D9-4B7DDF387BFE}.cip", drive);
            if (GetFileAttributesW(cks_src) != INVALID_FILE_ATTRIBUTES) {
                int elig = offline_cks_eligible(drive, logf);
                if (elig == 1) {
                    swprintf(ci_dir, MAX_PATH, L"%lc:\\Windows\\System32\\CodeIntegrity", drive);
                    CreateDirectoryW(ci_dir, NULL);
                    swprintf(ci_dir, MAX_PATH, L"%lc:\\Windows\\System32\\CodeIntegrity\\CiPolicies", drive);
                    CreateDirectoryW(ci_dir, NULL);
                    swprintf(ci_dir, MAX_PATH, L"%lc:\\Windows\\System32\\CodeIntegrity\\CiPolicies\\Active", drive);
                    CreateDirectoryW(ci_dir, NULL);
                    BOOL cc = CopyFileW(cks_src, cks_dst, FALSE);
                    if (logf) { fwprintf(logf, L"nvmewatch: %lc:\\ CKS policy staged=%d\n", drive, (int)cc); fflush(logf); }
                } else {
                    if (elig == 0 && GetFileAttributesW(cks_dst) != INVALID_FILE_ATTRIBUTES) DeleteFileW(cks_dst);
                    if (logf) { fwprintf(logf, L"nvmewatch: %lc:\\ CKS policy NOT staged (elig=%d)\n", drive, elig); fflush(logf); }
                }
            }
        }

        /* v2.3: no Enum\PCI\<NVMe instance> key any more. In a fresh install Enum is still empty, so a key created here
         * (only LowerFilters + MSI values, no Service/ClassGUID/ConfigFlags) carries the real instance id of the boot
         * NVMe; PnP then takes it as an already configured device without a driver and the first boot waits forever on
         * the spinner. The SCSIAdapter class filter (4b) attaches ps5nvmsi and ps5nvmsi >= 0.8.6 sets the MSI limit itself. */
        if (logf) { fwprintf(logf, L"nvmewatch: %lc:\\ offline SYSTEM (%ls) patched ok (nv=%d m2=%d)\n", drive, cs, nv_key_ok, m2_key_ok); fflush(logf); }
        RegFlushKey(root);
        RegCloseKey(root);
        if (nv_key_ok && m2_key_ok) patched_ok = 1;
    }

    LONG urc = RegUnLoadKeyW(HKEY_LOCAL_MACHINE, L"PSW_OFFLINE_SYS");
    if (logf) { fwprintf(logf, L"nvmewatch: RegUnLoadKey=%ld patched_ok=%d\n", urc, patched_ok); fflush(logf); }
    if (stick_drive) mirror_to_rundir(stick_drive, L"X:\\psw-nvmewatch.log", L"psw-nvmewatch.log");
    if (!(c1 && c2 && patched_ok && urc == ERROR_SUCCESS)) {
        DeleteFileW(dst_nv);
        if (logf) { fwprintf(logf, L"nvmewatch: %lc:\\ incomplete injection - removed dst ps5nvmsi.sys for clean retry\n", drive); fflush(logf); }
        return 0;
    }

    /* v1.4-beta-r3: synchronously deploy CKS to the target ESP once hives are unloaded so pswcks/nvmewatch
     * never race on the SOFTWARE hive lock right before the 79% Phase-1 reboot. */
    if (stick_drive && GetFileAttributesW(L"X:\\PSW\\pswcks.exe") != INVALID_FILE_ATTRIBUTES) {
        long td = volume_disk(drive);
        wchar_t espVol[MAX_PATH] = L"";
        if (td >= 0 && find_esp_on_disk(td, espVol, MAX_PATH)) {
            wchar_t cmdLine[MAX_PATH * 4];
            swprintf(cmdLine, MAX_PATH * 4, L"\"X:\\PSW\\pswcks.exe\" --deploy %lc: %lc:\\ \"%ls\"",
                     towupper(stick_drive), towupper(drive), espVol);
            STARTUPINFOW si; ZeroMemory(&si, sizeof si); si.cb = sizeof si;
            PROCESS_INFORMATION pi; ZeroMemory(&pi, sizeof pi);
            if (CreateProcessW(L"X:\\PSW\\pswcks.exe", cmdLine, NULL, NULL, FALSE,
                               CREATE_NO_WINDOW, NULL, L"X:\\PSW", &si, &pi)) {
                DWORD ec = (DWORD)-1;
                WaitForSingleObject(pi.hProcess, 15000);
                GetExitCodeProcess(pi.hProcess, &ec);
                CloseHandle(pi.hThread);
                CloseHandle(pi.hProcess);
                if (logf) { fwprintf(logf, L"nvmewatch: %lc:\\ synchronous pswcks --deploy -> exit %lu (esp=%ls)\n", drive, (unsigned long)ec, espVol); fflush(logf); }
            }
        }
    }

    /* v1.3.4: persist WinPE language choice + hardware/drive/install telemetry onto target Windows volume */
    {
        wchar_t pdDir[MAX_PATH], instDir[MAX_PATH];
        swprintf(pdDir, MAX_PATH, L"%lc:\\ProgramData", drive); CreateDirectoryW(pdDir, NULL);
        swprintf(pdDir, MAX_PATH, L"%lc:\\ProgramData\\PSWloader", drive); CreateDirectoryW(pdDir, NULL);
        swprintf(instDir, MAX_PATH, L"%lc:\\ProgramData\\PSWloader\\install", drive); CreateDirectoryW(instDir, NULL);
        wchar_t langDst[MAX_PATH], langStk[MAX_PATH];
        swprintf(langDst, MAX_PATH, L"%ls\\language.txt", pdDir);
        if (GetFileAttributesW(L"X:\\PSW\\language.txt") != INVALID_FILE_ATTRIBUTES) {
            CopyFileW(L"X:\\PSW\\language.txt", langDst, FALSE);
        } else if (stick_drive) {
            swprintf(langStk, MAX_PATH, L"%lc:\\PSW\\winpe-language.txt", stick_drive);
            if (GetFileAttributesW(langStk) != INVALID_FILE_ATTRIBUTES) CopyFileW(langStk, langDst, FALSE);
        }
        static const wchar_t * const tfiles[][2] = {
            { L"X:\\PSW\\winpe-telemetry.json", L"winpe-telemetry.json" },
            { L"X:\\PSW\\drives.json",          L"winpe-drives.json" },
            { L"X:\\PSW\\sysinfo.json",         L"winpe-sysinfo.json" },
            { L"X:\\PSW\\install-timeline.csv", L"install-timeline.csv" },
            { L"X:\\PSW\\install-monitor.log",  L"install-monitor.log" },
            { L"X:\\psw-drivers.log",           L"psw-drivers.log" },
            { L"X:\\psw-nvmewatch.log",         L"psw-nvmewatch.log" }
        };
        for (int tf = 0; tf < 7; tf++) {
            if (GetFileAttributesW(tfiles[tf][0]) != INVALID_FILE_ATTRIBUTES) {
                wchar_t dstf[MAX_PATH];
                swprintf(dstf, MAX_PATH, L"%ls\\%ls", instDir, tfiles[tf][1]);
                CopyFileW(tfiles[tf][0], dstf, FALSE);
            }
        }
        if (logf) { fwprintf(logf, L"nvmewatch: %lc:\\ persisted language + WinPE telemetry to ProgramData\\PSWloader\\install\n", drive); fflush(logf); }
    }
    return (c1 && c2 && patched_ok && urc == ERROR_SUCCESS) ? 1 : 0;
}

/* v1.4-PRE1.2: offline emergency USB BOT / Native UASP toggle for WinPE Tools (`pswsvc usbbot <toggle|on|off|status> [drive]`).
 * Scans C:..Z: (excluding X: and the PSWloader USB stick) for \Windows\System32\config\SYSTEM + USBSTOR.SYS. */
static int usbbot_offline(const wchar_t *mode, wchar_t opt_drive)
{
    int is_status = (mode && !_wcsicmp(mode, L"status"));
    int force_on  = (mode && !_wcsicmp(mode, L"on"));
    int force_off = (mode && !_wcsicmp(mode, L"off"));
    if (!mode || (!is_status && !force_on && !force_off && _wcsicmp(mode, L"toggle"))) {
        printf("ERR:Usage: pswsvc usbbot <toggle|on|off|status> [drive]\n");
        fflush(stdout);
        return 87;
    }

    wchar_t target = 0;
    DWORD mask = GetLogicalDrives();
    for (wchar_t d = L'C'; d <= L'Z'; d++) {
        if (opt_drive && towupper(opt_drive) != d) continue;
        if (d == L'X' || !(mask & (1u << (d - L'A')))) continue;
        wchar_t rt[4] = { d, L':', L'\\', 0 };
        UINT dt = GetDriveTypeW(rt);
        if (dt != DRIVE_FIXED && dt != DRIVE_REMOVABLE) continue;
        wchar_t pWim[MAX_PATH], pDrv[MAX_PATH], pSys[MAX_PATH], pUsb[MAX_PATH];
        swprintf(pWim, MAX_PATH, L"%lc:\\sources\\boot.wim", d);
        swprintf(pDrv, MAX_PATH, L"%lc:\\PSW\\psw-drivers.cmd", d);
        swprintf(pSys, MAX_PATH, L"%lc:\\Windows\\System32\\config\\SYSTEM", d);
        swprintf(pUsb, MAX_PATH, L"%lc:\\Windows\\System32\\drivers\\USBSTOR.SYS", d);
        if (GetFileAttributesW(pWim) != INVALID_FILE_ATTRIBUTES) continue;
        if (GetFileAttributesW(pDrv) != INVALID_FILE_ATTRIBUTES) continue;
        if (GetFileAttributesW(pSys) != INVALID_FILE_ATTRIBUTES &&
            GetFileAttributesW(pUsb) != INVALID_FILE_ATTRIBUTES) {
            target = d;
            break;
        }
    }
    if (!target) {
        if (is_status) printf("NONE\n");
        else printf("ERR:No offline Windows installation found\n");
        fflush(stdout);
        return is_status ? 0 : 1;
    }

    enable_reg_privs();
    RegUnLoadKeyW(HKEY_LOCAL_MACHINE, L"PSW_OFFLINE_SYS");
    RegUnLoadKeyW(HKEY_LOCAL_MACHINE, L"PSW_OFFLINE_SW");

    wchar_t sysHive[MAX_PATH], swHive[MAX_PATH];
    swprintf(sysHive, MAX_PATH, L"%lc:\\Windows\\System32\\config\\SYSTEM", target);
    swprintf(swHive,  MAX_PATH, L"%lc:\\Windows\\System32\\config\\SOFTWARE", target);
    LONG rcSys = RegLoadKeyW(HKEY_LOCAL_MACHINE, L"PSW_OFFLINE_SYS", sysHive);
    if (rcSys != ERROR_SUCCESS) {
        printf("ERR:Could not load %c:\\\\ SYSTEM hive (%ld)\n", (char)target, rcSys);
        fflush(stdout);
        return 1;
    }
    LONG rcSw = RegLoadKeyW(HKEY_LOCAL_MACHINE, L"PSW_OFFLINE_SW", swHive);
    if (rcSw != ERROR_SUCCESS) {
        RegUnLoadKeyW(HKEY_LOCAL_MACHINE, L"PSW_OFFLINE_SYS");
        printf("ERR:Could not load %c:\\\\ SOFTWARE hive (%ld)\n", (char)target, rcSw);
        fflush(stdout);
        return 1;
    }

    int exit_rc = 1;
    int currently_bot = 0;
    int want_bot = 0;
    HKEY sysRoot = NULL, swRoot = NULL;
    if (RegOpenKeyExW(HKEY_LOCAL_MACHINE, L"PSW_OFFLINE_SYS", 0, KEY_ALL_ACCESS, &sysRoot) == ERROR_SUCCESS &&
        RegOpenKeyExW(HKEY_LOCAL_MACHINE, L"PSW_OFFLINE_SW",  0, KEY_ALL_ACCESS, &swRoot)  == ERROR_SUCCESS) {
        DWORD csnum = 1, cb = sizeof csnum;
        HKEY sel = NULL;
        if (RegOpenKeyExW(sysRoot, L"Select", 0, KEY_READ, &sel) == ERROR_SUCCESS) {
            RegQueryValueExW(sel, L"Default", NULL, NULL, (BYTE *)&csnum, &cb);
            RegCloseKey(sel);
        }
        wchar_t cs[64], sub[512];
        swprintf(cs, 64, L"ControlSet%03lu", (unsigned long)(csnum ? csnum : 1));

        /* Read current UASPStor ImagePath and SOFTWARE\PSWloader\UsbForceBot */
        HKEY hk = NULL;
        wchar_t uip[512] = L"";
        swprintf(sub, 512, L"%ls\\Services\\UASPStor", cs);
        if (RegOpenKeyExW(sysRoot, sub, 0, KEY_ALL_ACCESS, &hk) == ERROR_SUCCESS) {
            DWORD tp = 0, ucb = sizeof uip - sizeof(wchar_t);
            RegQueryValueExW(hk, L"ImagePath", NULL, &tp, (BYTE *)uip, &ucb);
            RegCloseKey(hk);
        }
        _wcslwr(uip);
        if (wcsstr(uip, L"pswbot.sys")) currently_bot = 1;

        DWORD fb = 0, nu = 0;
        if (RegOpenKeyExW(swRoot, L"PSWloader", 0, KEY_ALL_ACCESS, &hk) == ERROR_SUCCESS) {
            DWORD tp = 0, fcb = sizeof fb;
            if (RegQueryValueExW(hk, L"UsbForceBot", NULL, &tp, (BYTE *)&fb, &fcb) == ERROR_SUCCESS &&
                tp == REG_DWORD && fb == 1) {
                currently_bot = 1;
            }
            tp = 0; fcb = sizeof nu;
            if (RegQueryValueExW(hk, L"UsbNativeUasp", NULL, &tp, (BYTE *)&nu, &fcb) == ERROR_SUCCESS &&
                tp == REG_DWORD && nu == 1) {
                /* Native UASP explicitly opted in */
            } else {
                nu = 0;
            }
            RegCloseKey(hk);
        }
        /* v1.4-PRE1.4: safe BOT is active unless ImagePath is uaspstor.sys AND UsbNativeUasp=1 */
        if (nu == 0) currently_bot = 1;

        if (is_status) {
            printf("%s:%c:\n", currently_bot ? "BOT" : "UASP", (char)target);
            fflush(stdout);
            exit_rc = 0;
        } else {
            want_bot = force_on ? 1 : (force_off ? 0 : !currently_bot);
            if (want_bot) {
                wchar_t us[MAX_PATH], pb[MAX_PATH];
                swprintf(us, MAX_PATH, L"%lc:\\Windows\\System32\\drivers\\USBSTOR.SYS", target);
                swprintf(pb, MAX_PATH, L"%lc:\\Windows\\System32\\drivers\\pswbot.sys", target);
                if (GetFileAttributesW(pb) == INVALID_FILE_ATTRIBUTES) CopyFileW(us, pb, FALSE);
                swprintf(sub, 512, L"%ls\\Services\\UASPStor", cs);
                if (RegOpenKeyExW(sysRoot, sub, 0, KEY_ALL_ACCESS, &hk) == ERROR_SUCCESS) {
                    reg_set_str(hk, L"ImagePath", REG_EXPAND_SZ, L"\\SystemRoot\\System32\\drivers\\pswbot.sys");
                    RegDeleteKeyW(hk, L"StartOverride");
                    RegCloseKey(hk);
                }
                if (RegCreateKeyExW(swRoot, L"PSWloader", 0, NULL, 0, KEY_ALL_ACCESS, NULL, &hk, NULL) == ERROR_SUCCESS) {
                    reg_set_dw(hk, L"UsbForceBot", 1U);
                    reg_set_dw(hk, L"UsbNativeUasp", 0U);
                    RegCloseKey(hk);
                }
            } else {
                swprintf(sub, 512, L"%ls\\Services\\UASPStor", cs);
                if (RegOpenKeyExW(sysRoot, sub, 0, KEY_ALL_ACCESS, &hk) == ERROR_SUCCESS) {
                    reg_set_str(hk, L"ImagePath", REG_EXPAND_SZ, L"\\SystemRoot\\System32\\drivers\\uaspstor.sys");
                    RegDeleteKeyW(hk, L"StartOverride");
                    RegCloseKey(hk);
                }
                if (RegCreateKeyExW(swRoot, L"PSWloader", 0, NULL, 0, KEY_ALL_ACCESS, NULL, &hk, NULL) == ERROR_SUCCESS) {
                    reg_set_dw(hk, L"UsbForceBot", 0U);
                    reg_set_dw(hk, L"UsbNativeUasp", 1U);
                    RegDeleteValueW(hk, L"UsbUaspFallback");
                    RegCloseKey(hk);
                }
                swprintf(sub, 512, L"%ls\\Services\\USB", cs);
                if (RegCreateKeyExW(sysRoot, sub, 0, NULL, 0, KEY_ALL_ACCESS, NULL, &hk, NULL) == ERROR_SUCCESS) {
                    reg_set_dw(hk, L"DisableSelectiveSuspend", 1U);
                    RegCloseKey(hk);
                }
                swprintf(sub, 512, L"%ls\\Services\\UASPStor\\Parameters", cs);
                if (RegCreateKeyExW(sysRoot, sub, 0, NULL, 0, KEY_ALL_ACCESS, NULL, &hk, NULL) == ERROR_SUCCESS) {
                    reg_set_dw(hk, L"EnableIdlePowerManagement", 0U);
                    RegCloseKey(hk);
                }
            }

            /* Strip ps5nvmsi from USB class LowerFilters ONLY if Enum\PCI already contains a PS5 xHCI devnode */
            int has_xhci_enum = 0;
            swprintf(sub, 512, L"%ls\\Enum\\PCI", cs);
            if (RegOpenKeyExW(sysRoot, sub, 0, KEY_READ, &hk) == ERROR_SUCCESS) {
                wchar_t ename[256]; DWORD idx = 0;
                for (;;) {
                    DWORD elen = 256;
                    ZeroMemory(ename, sizeof ename);
                    if (RegEnumKeyExW(hk, idx++, ename, &elen, NULL, NULL, NULL, NULL) != ERROR_SUCCESS) break;
                    _wcsupr(ename);
                    if (wcsstr(ename, L"VEN_1022&DEV_13") &&
                        (wcsstr(ename, L"DEV_13ED") || wcsstr(ename, L"DEV_13EE") ||
                         wcsstr(ename, L"DEV_13DD") || wcsstr(ename, L"DEV_13DE"))) {
                        has_xhci_enum = 1;
                        break;
                    }
                }
                RegCloseKey(hk);
            }
            if (has_xhci_enum) {
                swprintf(sub, 512, L"%ls\\Control\\Class\\{36fc9e60-c465-11cf-8056-444553540000}", cs);
                if (RegOpenKeyExW(sysRoot, sub, 0, KEY_ALL_ACCESS, &hk) == ERROR_SUCCESS) {
                    reg_remove_multisz(hk, L"LowerFilters", L"ps5nvmsi");
                    RegCloseKey(hk);
                }
            }

            RegFlushKey(sysRoot);
            RegFlushKey(swRoot);
            exit_rc = 0;
        }
    }
    if (sysRoot) RegCloseKey(sysRoot);
    if (swRoot)  RegCloseKey(swRoot);
    RegUnLoadKeyW(HKEY_LOCAL_MACHINE, L"PSW_OFFLINE_SYS");
    RegUnLoadKeyW(HKEY_LOCAL_MACHINE, L"PSW_OFFLINE_SW");
    if (!is_status) {
        if (exit_rc == 0) {
            flush_volume_letter(target);
            printf("OK:%s:%c:\n", want_bot ? "BOT" : "UASP", (char)target);
        } else {
            printf("ERR:Failed to update %c:\\\\ registry hives\n", (char)target);
        }
        fflush(stdout);
    }
    return exit_rc;
}

static void get_pswlogs_rundir(wchar_t stick, wchar_t *out, size_t cap)
{
    out[0] = 0;
    HANDLE h = CreateFileW(L"X:\\PSW\\run-dir.txt", GENERIC_READ, FILE_SHARE_READ | FILE_SHARE_WRITE, NULL, OPEN_EXISTING, 0, NULL);
    if (h != INVALID_HANDLE_VALUE) {
        char buf[MAX_PATH] = ""; DWORD rd = 0;
        if (ReadFile(h, buf, sizeof(buf) - 1, &rd, NULL) && rd > 0) {
            buf[rd] = 0;
            while (rd > 0 && (buf[rd - 1] == '\r' || buf[rd - 1] == '\n' || buf[rd - 1] == ' ')) buf[--rd] = 0;
            MultiByteToWideChar(CP_ACP, 0, buf, -1, out, (int)cap);
        }
        CloseHandle(h);
    }
    if (!out[0] && stick >= L'C' && stick <= L'Z' && stick != L'X') {
        wchar_t base[MAX_PATH];
        swprintf(base, MAX_PATH, L"%lc:\\PSWLOGS", towupper(stick));
        CreateDirectoryW(base, NULL);
        lstrcpynW(out, base, (int)cap);
    } else if (out[0]) {
        CreateDirectoryW(out, NULL);
    }
}

static void mirror_to_rundir(wchar_t stick, const wchar_t *src, const wchar_t *name)
{
    wchar_t rd[MAX_PATH];
    get_pswlogs_rundir(stick, rd, MAX_PATH);
    if (!rd[0] || !src || !name) return;
    wchar_t dst[MAX_PATH];
    swprintf(dst, MAX_PATH, L"%ls\\%ls", rd, name);
    CopyFileW(src, dst, FALSE);
}

/* v2.1 / v2.6: background watcher in WinPE - waits for Windows Setup to finish copying files to any drive and injects
 * ps5nvmsi + ps5m2flt into the offline SYSTEM hive before Setup reboots (prevents 0x7B INACCESSIBLE_BOOT_DEVICE). */
static volatile LONG g_nvmewatch_stop = 0;
static DWORD g_nvmewatch_done_mask = 0;
static wchar_t g_nw_skip = 0;
static const wchar_t *g_nw_nvmsi = NULL;
static const wchar_t *g_nw_m2flt = NULL;
static FILE *g_nw_logf = NULL;
static wchar_t g_nw_stick_log[MAX_PATH] = L"";

static int nw_state_ini_completed(wchar_t drive)
{
    wchar_t statePath[MAX_PATH];
    swprintf(statePath, MAX_PATH, L"%lc:\\Windows\\Setup\\State\\State.ini", drive);
    HANDLE h = CreateFileW(statePath, GENERIC_READ,
                           FILE_SHARE_READ | FILE_SHARE_WRITE | FILE_SHARE_DELETE,
                           NULL, OPEN_EXISTING, FILE_ATTRIBUTE_NORMAL, NULL);
    if (h == INVALID_HANDLE_VALUE) return 0;
    BYTE buf[1024];
    DWORD rd = 0;
    BOOL ok = ReadFile(h, buf, sizeof(buf) - 2, &rd, NULL);
    CloseHandle(h);
    if (!ok || rd == 0) return 0;
    buf[rd] = 0;
    buf[rd + 1] = 0;
    if ((rd >= 2 && buf[0] == 0xFF && buf[1] == 0xFE) || (rd >= 4 && buf[1] == 0 && buf[3] == 0)) {
        const wchar_t *ws = (const wchar_t *)buf;
        if (rd >= 2 && buf[0] == 0xFF && buf[1] == 0xFE) ws++;
        wchar_t lower[512];
        size_t i = 0;
        for (; ws[i] && i < 511; i++)
            lower[i] = (ws[i] >= L'A' && ws[i] <= L'Z') ? (wchar_t)(ws[i] + (L'a' - L'A')) : ws[i];
        lower[i] = 0;
        return wcsstr(lower, L"image_state_complete") != NULL ? 1 : 0;
    }
    char lower[1024];
    DWORD i = 0;
    for (; i < rd && i < 1023; i++) {
        char c = (char)buf[i];
        lower[i] = (c >= 'A' && c <= 'Z') ? (char)(c + ('a' - 'A')) : c;
    }
    lower[i] = 0;
    return strstr(lower, "image_state_complete") != NULL ? 1 : 0;
}

static void nvmewatch_scan_once(void)
{
    if (!g_nw_nvmsi || !g_nw_m2flt) return;
    for (wchar_t d = L'C'; d <= L'Z'; d++) {
        if (d == L'X' || d == g_nw_skip) continue;
        DWORD bit = 1u << (d - L'A');
        if (g_nvmewatch_done_mask & bit) continue;
        wchar_t sys[MAX_PATH], spec[MAX_PATH];
        swprintf(sys, MAX_PATH, L"%lc:\\Windows\\System32\\config\\SYSTEM", d);
        swprintf(spec, MAX_PATH, L"%lc:\\Windows\\Setup\\Scripts\\psw-specialize.cmd", d);
        if (GetFileAttributesW(sys) != INVALID_FILE_ATTRIBUTES &&
            GetFileAttributesW(spec) != INVALID_FILE_ATTRIBUTES) {
            if (nw_state_ini_completed(d)) {
                g_nvmewatch_done_mask |= bit;
                if (g_nw_logf) {
                    fwprintf(g_nw_logf, L"nvmewatch: %lc:\\ already completed (State.ini=IMAGE_STATE_COMPLETE) - skipping\n", d);
                    fflush(g_nw_logf);
                }
                continue;
            }
            if (inject_offline_nvme(d, g_nw_skip, g_nw_nvmsi, g_nw_m2flt, g_nw_logf) == 1) {
                g_nvmewatch_done_mask |= bit;
            }
            if (g_nw_logf) fflush(g_nw_logf);
            if (g_nw_stick_log[0]) {
                CopyFileW(L"X:\\psw-nvmewatch.log", g_nw_stick_log, FALSE);
            }
        }
    }
}

static LRESULT CALLBACK nvmewatch_wndproc(HWND hwnd, UINT msg, WPARAM wp, LPARAM lp)
{
    if (msg == WM_QUERYENDSESSION) {
        nvmewatch_scan_once();
        if (g_nw_logf) {
            fwprintf(g_nw_logf, L"nvmewatch: WM_QUERYENDSESSION flush complete (done_mask=0x%08lx)\n", (unsigned long)g_nvmewatch_done_mask);
            fflush(g_nw_logf);
        }
        if (g_nw_stick_log[0]) CopyFileW(L"X:\\psw-nvmewatch.log", g_nw_stick_log, FALSE);
        return TRUE;
    }
    if (msg == WM_ENDSESSION) {
        if (wp) {
            nvmewatch_scan_once();
            if (g_nw_logf) {
                fwprintf(g_nw_logf, L"nvmewatch: WM_ENDSESSION flush complete (done_mask=0x%08lx)\n", (unsigned long)g_nvmewatch_done_mask);
                fflush(g_nw_logf);
            }
            if (g_nw_stick_log[0]) CopyFileW(L"X:\\psw-nvmewatch.log", g_nw_stick_log, FALSE);
        }
        InterlockedExchange(&g_nvmewatch_stop, 1);
        return 0;
    }
    return DefWindowProcW(hwnd, msg, wp, lp);
}

static int nvmewatch(const wchar_t *stick_drive, const wchar_t *nvmsi_src, const wchar_t *m2flt_src)
{
    g_nw_skip = (stick_drive && stick_drive[0]) ? towupper(stick_drive[0]) : 0;
    g_nw_nvmsi = nvmsi_src;
    g_nw_m2flt = m2flt_src;
    g_nw_stick_log[0] = 0;
    g_nvmewatch_done_mask = 0;
    InterlockedExchange(&g_nvmewatch_stop, 0);
    if (g_nw_skip) {
        wchar_t rd[MAX_PATH];
        get_pswlogs_rundir(g_nw_skip, rd, MAX_PATH);
        if (rd[0]) swprintf(g_nw_stick_log, MAX_PATH, L"%ls\\psw-nvmewatch.log", rd);
    }
    g_nw_logf = _wfopen(L"X:\\psw-nvmewatch.log", L"w");
    if (g_nw_logf) { fwprintf(g_nw_logf, L"nvmewatch v2.6 started (skip=%lc, poll=400ms, retry=60x100ms, shutdown-flush)\n", g_nw_skip ? g_nw_skip : L'-'); fflush(g_nw_logf); }

    SetProcessShutdownParameters(0x3FF, SHUTDOWN_NORETRY);
    WNDCLASSW wc;
    ZeroMemory(&wc, sizeof(wc));
    wc.lpfnWndProc = nvmewatch_wndproc;
    wc.hInstance = GetModuleHandleW(NULL);
    wc.lpszClassName = L"PSW_NVMEWATCH_WND";
    RegisterClassW(&wc);
    HWND hWnd = CreateWindowExW(0, L"PSW_NVMEWATCH_WND", L"", 0, 0, 0, 0, 0, NULL, NULL, wc.hInstance, NULL);

    while (!InterlockedCompareExchange(&g_nvmewatch_stop, 0, 0)) {
        nvmewatch_scan_once();
        if (hWnd) {
            DWORD wr = MsgWaitForMultipleObjects(0, NULL, FALSE, 400, QS_ALLINPUT);
            if (wr == WAIT_OBJECT_0) {
                MSG m;
                while (PeekMessageW(&m, NULL, 0, 0, PM_REMOVE)) {
                    if (m.message == WM_QUIT) { InterlockedExchange(&g_nvmewatch_stop, 1); break; }
                    TranslateMessage(&m);
                    DispatchMessageW(&m);
                }
            }
        } else {
            Sleep(400);
        }
    }
    if (hWnd) DestroyWindow(hWnd);
    if (g_nw_logf) { fclose(g_nw_logf); g_nw_logf = NULL; }
    return 0;
}

static int xml_tag_w(const wchar_t *start, const wchar_t *end, const wchar_t *tag, wchar_t *out, size_t cap)
{
    out[0] = 0;
    wchar_t open_t[64], close_t[64];
    swprintf(open_t, 64, L"<%ls>", tag);
    swprintf(close_t, 64, L"</%ls>", tag);
    size_t olen = wcslen(open_t);
    const wchar_t *p = wcsstr(start, open_t);
    if (!p || p >= end) return 0;
    p += olen;
    const wchar_t *q = wcsstr(p, close_t);
    if (!q || q > end) return 0;
    while (p < q && (*p == L' ' || *p == L'\t' || *p == L'\r' || *p == L'\n')) p++;
    while (q > p && (q[-1] == L' ' || q[-1] == L'\t' || q[-1] == L'\r' || q[-1] == L'\n')) q--;
    size_t len = (size_t)(q - p);
    if (len >= cap) len = cap - 1;
    memcpy(out, p, len * sizeof(wchar_t));
    out[len] = 0;
    return 1;
}

/* v1.16 (PSWloader v1.3.4 / v1.4-beta-r4): hide unsupported Windows editions — allow only Windows 11
 * (build >= 22000) Pro, Enterprise, and IoT Enterprise / LTSC (non-N) in sources\install.wim using fast
 * metadata-only DISM /Delete-Image before Windows Setup lists editions.
 * Returns: 0 = ok / all supported / hid unsupported in WIM; 2 = read-only ESD/SWM still contains unsupported + supported;
 *          3 = ONLY unsupported editions present (not deleted); 1 = DISM/I/O error. */
static int is_supported_win11_edition(const wchar_t *ed, const wchar_t *fl,
                                      const wchar_t *dn, const wchar_t *nm)
{
    const wchar_t *id = ed[0] ? ed : fl;
    if (id[0]) {
        static const wchar_t *const kAllowed[] = {
            L"Professional",
            L"Enterprise",
            L"EnterpriseS",
            L"EnterpriseEval",
            L"EnterpriseSEval",
            L"IoTEnterprise",
            L"IoTEnterpriseS",
            L"IoTEnterpriseK",
            L"IoTEnterpriseSK"
        };
        for (size_t i = 0; i < sizeof(kAllowed) / sizeof(kAllowed[0]); i++) {
            if (_wcsicmp(id, kAllowed[i]) == 0) return 1;
        }
        return 0;
    }
    /* Fallback when stripped custom WIMs omit both EDITIONID and FLAGS */
    const wchar_t *name = dn[0] ? dn : nm;
    if (!name[0]) return 0;
    if (wcsstr(name, L"Home") || wcsstr(name, L"Education") || wcsstr(name, L"Workstation") ||
        wcsstr(name, L" N ") || (wcslen(name) >= 2 && wcscmp(name + wcslen(name) - 2, L" N") == 0)) {
        return 0;
    }
    return (wcsstr(name, L"Pro") || wcsstr(name, L"Enterprise") || wcsstr(name, L"LTSC")) ? 1 : 0;
}

static int filterwim(wchar_t letter)
{
    letter = towupper(letter);
    if (letter < L'C' || letter > L'Z' || letter == L'X') return 87;

    wchar_t wim_path[MAX_PATH];
    int can_delete = 1;
    swprintf(wim_path, MAX_PATH, L"%lc:\\sources\\install.wim", letter);
    if (GetFileAttributesW(wim_path) == INVALID_FILE_ATTRIBUTES) {
        can_delete = 0;
        swprintf(wim_path, MAX_PATH, L"%lc:\\sources\\install.esd", letter);
        if (GetFileAttributesW(wim_path) == INVALID_FILE_ATTRIBUTES) {
            swprintf(wim_path, MAX_PATH, L"%lc:\\sources\\install.swm", letter);
            if (GetFileAttributesW(wim_path) == INVALID_FILE_ATTRIBUTES) {
                wprintf(L"pswsvc filterwim: no install.wim/.esd/.swm on %lc:\n", letter); fflush(stdout);
                return 0;
            }
        }
    }

    HANDLE hf = CreateFileW(wim_path, GENERIC_READ, FILE_SHARE_READ | FILE_SHARE_WRITE, NULL, OPEN_EXISTING, 0, NULL);
    if (hf == INVALID_HANDLE_VALUE) {
        wprintf(L"pswsvc filterwim: cannot open %ls (err=%lu)\n", wim_path, GetLastError()); fflush(stdout);
        return 1;
    }
    BYTE hdr[208]; DWORD rd = 0;
    if (!ReadFile(hf, hdr, sizeof hdr, &rd, NULL) || rd < 0x60 || memcmp(hdr, "MSWIM\0\0\0", 8) != 0) {
        CloseHandle(hf);
        wprintf(L"pswsvc filterwim: %ls: invalid WIM header\n", wim_path); fflush(stdout);
        return 1;
    }
    ULONGLONG xml_sz = (*(const ULONGLONG *)(hdr + 0x48)) & 0x00FFFFFFFFFFFFFFULL;
    ULONGLONG xml_off = *(const ULONGLONG *)(hdr + 0x50);
    if (xml_sz < 32 || xml_sz > (4ULL << 20)) {
        CloseHandle(hf);
        wprintf(L"pswsvc filterwim: %ls: invalid XML size %llu\n", wim_path, xml_sz); fflush(stdout);
        return 1;
    }
    LARGE_INTEGER pos; pos.QuadPart = (LONGLONG)xml_off;
    BYTE *raw = (BYTE *)HeapAlloc(GetProcessHeap(), HEAP_ZERO_MEMORY, (SIZE_T)xml_sz + 4);
    if (!raw || !SetFilePointerEx(hf, pos, NULL, FILE_BEGIN) ||
        !ReadFile(hf, raw, (DWORD)xml_sz, &rd, NULL) || rd != (DWORD)xml_sz) {
        if (raw) HeapFree(GetProcessHeap(), 0, raw);
        CloseHandle(hf);
        wprintf(L"pswsvc filterwim: %ls: failed reading XML metadata\n", wim_path); fflush(stdout);
        return 1;
    }
    CloseHandle(hf);

    const wchar_t *xml = (const wchar_t *)raw;
    if (*xml == 0xFEFF) xml++;
    int unsup[64], n_unsup = 0, n_sup = 0;
    const wchar_t *cur = xml;
    while ((cur = wcsstr(cur, L"<IMAGE ")) != NULL) {
        const wchar_t *gt = wcschr(cur, L'>');
        const wchar_t *end = wcsstr(cur, L"</IMAGE>");
        if (!gt || !end || gt > end) break;
        int idx = 0;
        const wchar_t *ix = wcsstr(cur, L"INDEX=\"");
        if (ix && ix < gt) idx = (int)wcstol(ix + 7, NULL, 10);

        wchar_t ed[128], fl[128], dn[256], nm[256], bld_s[32], sp_s[32];
        xml_tag_w(cur, end, L"EDITIONID", ed, 128);
        xml_tag_w(cur, end, L"FLAGS", fl, 128);
        xml_tag_w(cur, end, L"DISPLAYNAME", dn, 256);
        xml_tag_w(cur, end, L"NAME", nm, 256);
        xml_tag_w(cur, end, L"BUILD", bld_s, 32);
        xml_tag_w(cur, end, L"SPBUILD", sp_s, 32);
        long bld = wcstol(bld_s, NULL, 10);

        int sup_ed = is_supported_win11_edition(ed, fl, dn, nm);
        int is_old_win = (bld > 0 && bld < 22000);
        int bad = (idx > 0) && (!sup_ed || is_old_win);
        wprintf(L"pswsvc filterwim:   index %d: edition=%ls build=%ls.%ls '%ls' -> %ls\n",
                idx, ed[0] ? ed : L"-", bld_s[0] ? bld_s : L"?", sp_s[0] ? sp_s : L"?",
                dn[0] ? dn : nm, bad ? L"UNSUPPORTED (hide)" : L"SUPPORTED"); fflush(stdout);
        if (idx > 0) {
            if (bad) { if (n_unsup < 64) unsup[n_unsup++] = idx; }
            else n_sup++;
        }
        cur = end + 8;
    }
    HeapFree(GetProcessHeap(), 0, raw);

    if (n_unsup == 0) {
        wprintf(L"pswsvc filterwim: all %d edition(s) supported - nothing to hide\n", n_sup); fflush(stdout);
        return 0;
    }
    if (n_sup == 0) {
        wprintf(L"pswsvc filterwim: WARNING only unsupported edition(s) (%d) found in %ls - keeping intact\n", n_unsup, wim_path); fflush(stdout);
        return 3;
    }
    if (!can_delete) {
        wprintf(L"pswsvc filterwim: %ls is read-only ESD/SWM (%d unsupported, %d supported) - cannot strip indexes\n",
                wim_path, n_unsup, n_sup); fflush(stdout);
        return 2;
    }

    /* Delete highest index first so remaining lower indexes never renumber under us */
    for (int i = 0; i < n_unsup; i++) {
        for (int j = i + 1; j < n_unsup; j++) {
            if (unsup[j] > unsup[i]) { int tmp = unsup[i]; unsup[i] = unsup[j]; unsup[j] = tmp; }
        }
    }
    DWORD t0 = GetTickCount();
    int fail = 0;
    int used_wimgapi = 0;

    typedef HANDLE (WINAPI *PFN_WIMCreateFile)(LPCWSTR, DWORD, DWORD, DWORD, DWORD, LPDWORD);
    typedef BOOL   (WINAPI *PFN_WIMSetTemporaryPath)(HANDLE, LPCWSTR);
    typedef BOOL   (WINAPI *PFN_WIMDeleteImage)(HANDLE, DWORD);
    typedef BOOL   (WINAPI *PFN_WIMCloseHandle)(HANDLE);

    HMODULE hWimDll = LoadLibraryW(L"X:\\Windows\\System32\\wimgapi.dll");
    if (!hWimDll) hWimDll = LoadLibraryW(L"wimgapi.dll");
    if (hWimDll) {
        PFN_WIMCreateFile pWIMCreateFile = (PFN_WIMCreateFile)GetProcAddress(hWimDll, "WIMCreateFile");
        PFN_WIMSetTemporaryPath pWIMSetTemp = (PFN_WIMSetTemporaryPath)GetProcAddress(hWimDll, "WIMSetTemporaryPath");
        PFN_WIMDeleteImage pWIMDeleteImage = (PFN_WIMDeleteImage)GetProcAddress(hWimDll, "WIMDeleteImage");
        PFN_WIMCloseHandle pWIMCloseHandle = (PFN_WIMCloseHandle)GetProcAddress(hWimDll, "WIMCloseHandle");
        if (pWIMCreateFile && pWIMSetTemp && pWIMDeleteImage && pWIMCloseHandle) {
            wchar_t tmpdir[MAX_PATH] = L"X:\\Windows\\Temp";
            if (GetFileAttributesW(L"X:\\Windows") != INVALID_FILE_ATTRIBUTES) {
                CreateDirectoryW(tmpdir, NULL);
            } else {
                DWORD tn = GetTempPathW(MAX_PATH, tmpdir);
                if (tn == 0 || tn >= MAX_PATH) wcscpy(tmpdir, L".");
            }
            DWORD cr = 0;
            HANDLE hw = pWIMCreateFile(wim_path, GENERIC_READ | GENERIC_WRITE, OPEN_EXISTING, 0, 0, &cr);
            if (hw && hw != INVALID_HANDLE_VALUE) {
                if (pWIMSetTemp(hw, tmpdir)) {
                    used_wimgapi = 1;
                    for (int i = 0; i < n_unsup; i++) {
                        BOOL ok = pWIMDeleteImage(hw, (DWORD)unsup[i]);
                        DWORD err = ok ? 0 : GetLastError();
                        wprintf(L"pswsvc filterwim:   wimgapi DeleteImage index %d -> %ls (err=%lu)\n",
                                unsup[i], ok ? L"ok" : L"FAIL", err); fflush(stdout);
                        if (!ok) fail++;
                    }
                } else {
                    wprintf(L"pswsvc filterwim:   WIMSetTemporaryPath('%ls') failed (%lu) -> falling back to dism\n",
                            tmpdir, GetLastError()); fflush(stdout);
                }
                pWIMCloseHandle(hw);
            } else {
                wprintf(L"pswsvc filterwim:   WIMCreateFile failed (%lu) -> falling back to dism\n",
                        GetLastError()); fflush(stdout);
            }
        }
        FreeLibrary(hWimDll);
    }

    if (!used_wimgapi) {
        wchar_t dism[MAX_PATH];
        if (GetFileAttributesW(L"X:\\Windows\\System32\\dism.exe") != INVALID_FILE_ATTRIBUTES) {
            wcscpy(dism, L"X:\\Windows\\System32\\dism.exe");
        } else {
            wchar_t sysdir[MAX_PATH] = L"";
            if (GetSystemDirectoryW(sysdir, MAX_PATH)) swprintf(dism, MAX_PATH, L"%ls\\dism.exe", sysdir);
            else wcscpy(dism, L"dism.exe");
        }
        for (int i = 0; i < n_unsup; i++) {
            if (GetTickCount() - t0 > 90000U) {
                wprintf(L"pswsvc filterwim:   dism budget (90s) exceeded with %d index(es) remaining - aborting fallback cleanly\n",
                        n_unsup - i); fflush(stdout);
                fail += (n_unsup - i);
                break;
            }
            wchar_t cmd[MAX_PATH + 128];
            swprintf(cmd, MAX_PATH + 128, L"\"%ls\" /English /Delete-Image /ImageFile:\"%ls\" /Index:%d", dism, wim_path, unsup[i]);
            STARTUPINFOW si; PROCESS_INFORMATION pi; ZeroMemory(&si, sizeof si); ZeroMemory(&pi, sizeof pi); si.cb = sizeof si;
            DWORD erc = (DWORD)-1;
            if (CreateProcessW(NULL, cmd, NULL, NULL, FALSE, CREATE_NO_WINDOW, NULL, NULL, &si, &pi)) {
                DWORD wr = WaitForSingleObject(pi.hProcess, 45000);
                if (wr == WAIT_TIMEOUT) {
                    TerminateProcess(pi.hProcess, ERROR_TIMEOUT);
                    WaitForSingleObject(pi.hProcess, 5000);
                    erc = ERROR_TIMEOUT;
                    wprintf(L"pswsvc filterwim:   Delete-Image index %d -> TIMEOUT (terminated)\n", unsup[i]); fflush(stdout);
                    CloseHandle(pi.hThread); CloseHandle(pi.hProcess);
                    fail += (n_unsup - i);
                    break;
                }
                GetExitCodeProcess(pi.hProcess, &erc);
                CloseHandle(pi.hThread); CloseHandle(pi.hProcess);
            } else {
                erc = GetLastError();
            }
            wprintf(L"pswsvc filterwim:   Delete-Image index %d -> exit %lu\n", unsup[i], erc); fflush(stdout);
            if (erc != 0) fail++;
        }
    }
    flush_volume_letter(letter);
    wprintf(L"pswsvc filterwim: hid %d unsupported edition(s), %d supported edition(s) remain (fail=%d, done via %ls in %.1fs)\n",
            n_unsup - fail, n_sup, fail, used_wimgapi ? L"wimgapi" : L"dism",
            (double)(GetTickCount() - t0) / 1000.0); fflush(stdout);
    return fail ? 1 : 0;
}

static int write_cks_fallback_file(wchar_t letter, const char *code, const wchar_t *detail)
{
    char detA[96] = "unknown", line[160] = "";
    if (detail && detail[0]) {
        WideCharToMultiByte(CP_ACP, 0, detail, -1, detA, sizeof(detA) - 1, NULL, NULL);
        detA[sizeof(detA) - 1] = 0;
    }
    snprintf(line, sizeof(line), "%s|%s\r\n", code, detA);
    CreateDirectoryW(L"X:\\PSW", NULL);
    HANDLE hf = CreateFileW(L"X:\\PSW\\cks-fallback.txt", GENERIC_WRITE, FILE_SHARE_READ,
                            NULL, CREATE_ALWAYS, FILE_ATTRIBUTE_NORMAL, NULL);
    if (hf != INVALID_HANDLE_VALUE) {
        DWORD wr = 0;
        WriteFile(hf, line, (DWORD)strlen(line), &wr, NULL);
        FlushFileBuffers(hf);
        CloseHandle(hf);
    }
    if (letter) {
        wchar_t rd[MAX_PATH] = L"";
        get_pswlogs_rundir(letter, rd, MAX_PATH);
        if (rd[0]) {
            wchar_t dst[MAX_PATH];
            swprintf(dst, MAX_PATH, L"%ls\\cks-fallback.txt", rd);
            CopyFileW(L"X:\\PSW\\cks-fallback.txt", dst, FALSE);
        }
    }
    return 0;
}

/* Pre-install compatibility warning check:
 * Returns: 0 = CKS 2026 eligible (or WIM absent/unreadable),
 *         10 = supported Windows 11 edition found, but build < April 2026 CKS (26100.8328 / 26300+),
 *         11 = no supported Win11 Pro/Enterprise/LTSC (non-N) edition found,
 *         12 = source PS5-CKS-2026 .cip missing on installer drive. */
static int checkcks(wchar_t letter)
{
    letter = towupper(letter);
    if (letter < L'C' || letter > L'Z' || letter == L'X') return 87;

    DeleteFileW(L"X:\\PSW\\cks-fallback.txt");

    static const wchar_t kCipName[] = L"{C8424424-16CB-4E5F-A0D9-4B7DDF387BFE}.cip";
    wchar_t cipPath[MAX_PATH];
    swprintf(cipPath, MAX_PATH, L"%lc:\\PSW\\cks\\%ls", letter, kCipName);
    if (GetFileAttributesW(cipPath) == INVALID_FILE_ATTRIBUTES) {
        swprintf(cipPath, MAX_PATH, L"%lc:\\EFI\\Microsoft\\Boot\\CiPolicies\\Active\\%ls", letter, kCipName);
        if (GetFileAttributesW(cipPath) == INVALID_FILE_ATTRIBUTES) {
            wprintf(L"pswsvc checkcks: missing %ls on %lc:\\ -> fallback required\n", kCipName, letter); fflush(stdout);
            write_cks_fallback_file(letter, "NOCIP", L"missing");
            return 12;
        }
    }

    wchar_t wim_path[MAX_PATH];
    swprintf(wim_path, MAX_PATH, L"%lc:\\sources\\install.wim", letter);
    if (GetFileAttributesW(wim_path) == INVALID_FILE_ATTRIBUTES) {
        swprintf(wim_path, MAX_PATH, L"%lc:\\sources\\install.esd", letter);
        if (GetFileAttributesW(wim_path) == INVALID_FILE_ATTRIBUTES) {
            swprintf(wim_path, MAX_PATH, L"%lc:\\sources\\install.swm", letter);
            if (GetFileAttributesW(wim_path) == INVALID_FILE_ATTRIBUTES) {
                wprintf(L"pswsvc checkcks: no install.wim/.esd/.swm on %lc:\n", letter); fflush(stdout);
                return 0;
            }
        }
    }

    HANDLE hf = CreateFileW(wim_path, GENERIC_READ, FILE_SHARE_READ | FILE_SHARE_WRITE, NULL, OPEN_EXISTING, 0, NULL);
    if (hf == INVALID_HANDLE_VALUE) {
        wprintf(L"pswsvc checkcks: cannot open %ls (err=%lu)\n", wim_path, GetLastError()); fflush(stdout);
        return 0;
    }
    BYTE hdr[208]; DWORD rd = 0;
    if (!ReadFile(hf, hdr, sizeof hdr, &rd, NULL) || rd < 0x60 || memcmp(hdr, "MSWIM\0\0\0", 8) != 0) {
        CloseHandle(hf);
        wprintf(L"pswsvc checkcks: %ls: invalid WIM header\n", wim_path); fflush(stdout);
        return 0;
    }
    ULONGLONG xml_sz = (*(const ULONGLONG *)(hdr + 0x48)) & 0x00FFFFFFFFFFFFFFULL;
    ULONGLONG xml_off = *(const ULONGLONG *)(hdr + 0x50);
    if (xml_sz < 32 || xml_sz > (4ULL << 20)) {
        CloseHandle(hf);
        return 0;
    }
    LARGE_INTEGER pos; pos.QuadPart = (LONGLONG)xml_off;
    BYTE *raw = (BYTE *)HeapAlloc(GetProcessHeap(), HEAP_ZERO_MEMORY, (SIZE_T)xml_sz + 4);
    if (!raw || !SetFilePointerEx(hf, pos, NULL, FILE_BEGIN) ||
        !ReadFile(hf, raw, (DWORD)xml_sz, &rd, NULL) || rd != (DWORD)xml_sz) {
        if (raw) HeapFree(GetProcessHeap(), 0, raw);
        CloseHandle(hf);
        return 0;
    }
    CloseHandle(hf);

    const wchar_t *xml = (const wchar_t *)raw;
    if (*xml == 0xFEFF) xml++;
    int n_sup = 0, n_cks_ok = 0, n_total = 0;
    long best_sup_bld = -1, best_sup_sp = -1, any_bld = -1, any_sp = -1;
    wchar_t ok_ver[64] = L"", sup_ver[64] = L"", any_ed[128] = L"";
    const wchar_t *cur = xml;
    while ((cur = wcsstr(cur, L"<IMAGE ")) != NULL) {
        const wchar_t *gt = wcschr(cur, L'>');
        const wchar_t *end = wcsstr(cur, L"</IMAGE>");
        if (!gt || !end || gt > end) break;
        n_total++;

        wchar_t ed[128], fl[128], dn[256], nm[256], bld_s[32], sp_s[32];
        xml_tag_w(cur, end, L"EDITIONID", ed, 128);
        xml_tag_w(cur, end, L"FLAGS", fl, 128);
        xml_tag_w(cur, end, L"DISPLAYNAME", dn, 256);
        xml_tag_w(cur, end, L"NAME", nm, 256);
        xml_tag_w(cur, end, L"BUILD", bld_s, 32);
        xml_tag_w(cur, end, L"SPBUILD", sp_s, 32);
        long bld = wcstol(bld_s, NULL, 10);
        long sp  = wcstol(sp_s, NULL, 10);

        if (bld > any_bld || (bld == any_bld && sp > any_sp)) {
            any_bld = bld; any_sp = sp;
            lstrcpynW(any_ed, ed[0] ? ed : (fl[0] ? fl : (dn[0] ? dn : nm)), 128);
        }
        int sup_ed = is_supported_win11_edition(ed, fl, dn, nm);
        if (sup_ed && (bld == 0 || bld >= 22000)) {
            n_sup++;
            if (bld > best_sup_bld || (bld == best_sup_bld && sp > best_sup_sp)) {
                best_sup_bld = bld; best_sup_sp = sp;
                swprintf(sup_ver, 64, L"10.0.%ld.%ld", bld, sp);
            }
            if (bld >= 26300 || (bld >= 26100 && sp >= 8300)) {
                n_cks_ok++;
                if (!ok_ver[0]) swprintf(ok_ver, 64, L"10.0.%ld.%ld", bld, sp);
            }
        }
        cur = end + 8;
    }
    HeapFree(GetProcessHeap(), 0, raw);

    if (n_total == 0) return 0;
    if (n_sup == 0) {
        wchar_t det[96];
        swprintf(det, 96, L"%ls (10.0.%ld.%ld)", any_ed[0] ? any_ed : L"unsupported",
                 any_bld > 0 ? any_bld : 0L, any_sp >= 0 ? any_sp : 0L);
        wprintf(L"pswsvc checkcks: no supported edition found (%ls) -> compatibility fallback required\n", det); fflush(stdout);
        write_cks_fallback_file(letter, "EDITION", det);
        return 11;
    }
    if (n_cks_ok == 0) {
        if (!sup_ver[0]) lstrcpynW(sup_ver, L"unknown", 64);
        wprintf(L"pswsvc checkcks: build %ls predates April 2026 CKS (26100.8328+ / 26300+) -> Test Mode fallback required\n", sup_ver); fflush(stdout);
        write_cks_fallback_file(letter, "OLDBUILD", sup_ver);
        return 10;
    }
    wprintf(L"pswsvc checkcks: CKS 2026 eligible (%d image(s), e.g. %ls)\n", n_cks_ok, ok_ver); fflush(stdout);
    return 0;
}

static int do_shutdown(void)
{
    SetConsoleCtrlHandler(reboot_ctrl_ignore, TRUE);
    SetProcessShutdownParameters(0x100, SHUTDOWN_NORETRY);
    HANDLE tok = NULL;
    if (OpenProcessToken(GetCurrentProcess(), TOKEN_ADJUST_PRIVILEGES | TOKEN_QUERY, &tok)) {
        TOKEN_PRIVILEGES tp; ZeroMemory(&tp, sizeof tp);
        if (LookupPrivilegeValueW(NULL, SE_SHUTDOWN_NAME, &tp.Privileges[0].Luid)) {
            tp.PrivilegeCount = 1;
            tp.Privileges[0].Attributes = SE_PRIVILEGE_ENABLED;
            AdjustTokenPrivileges(tok, FALSE, &tp, 0, NULL, NULL);
        }
        CloseHandle(tok);
    }
    for (wchar_t d = L'C'; d <= L'Z'; d++) {
        if (d == L'X') continue;
        wchar_t root[4] = { d, L':', L'\\', 0 };
        UINT dt = GetDriveTypeW(root);
        if (dt == DRIVE_FIXED || dt == DRIVE_REMOVABLE) flush_volume_letter(d);
    }
    wchar_t wpe[] = L"X:\\Windows\\System32\\wpeutil.exe shutdown";
    STARTUPINFOW si; PROCESS_INFORMATION pi;
    ZeroMemory(&si, sizeof si); ZeroMemory(&pi, sizeof pi);
    si.cb = sizeof si;
    if (CreateProcessW(L"X:\\Windows\\System32\\wpeutil.exe", wpe, NULL, NULL, FALSE,
                       DETACHED_PROCESS | CREATE_NEW_PROCESS_GROUP | CREATE_NO_WINDOW,
                       NULL, L"X:\\", &si, &pi)) {
        WaitForSingleObject(pi.hProcess, 5000);
        CloseHandle(pi.hThread); CloseHandle(pi.hProcess);
    }
    ExitWindowsEx(EWX_SHUTDOWN | EWX_POWEROFF | EWX_FORCE | EWX_FORCEIFHUNG, 0);
    Sleep(1500);
    typedef LONG (NTAPI *PFN_NtShutdownSystem)(ULONG Action);
    HMODULE ntdll = GetModuleHandleW(L"ntdll.dll");
    PFN_NtShutdownSystem fn = ntdll ? (PFN_NtShutdownSystem)GetProcAddress(ntdll, "NtShutdownSystem") : NULL;
    if (fn) fn(2 /* ShutdownPowerOff */);
    return 0;
}

/* ==== v1.3.4 Intelligent WinPE Diagnostics: probedrives, sysinfo, supportzip ==== */
typedef struct {
    DWORD Version;
    DWORD Size;
    BOOLEAN IncursSeekPenalty;
} PSW_SEEK_PENALTY_DESC;

static void json_esc(FILE *f, const wchar_t *ws)
{
    char utf8[2048] = "";
    if (ws && ws[0]) WideCharToMultiByte(CP_UTF8, 0, ws, -1, utf8, sizeof utf8, NULL, NULL);
    fputc('"', f);
    for (const unsigned char *p = (const unsigned char *)utf8; *p; p++) {
        if (*p == '"' || *p == '\\') { fputc('\\', f); fputc(*p, f); }
        else if (*p == '\r') fputs("\\r", f);
        else if (*p == '\n') fputs("\\n", f);
        else if (*p == '\t') fputs("\\t", f);
        else if (*p < 0x20) fprintf(f, "\\u%04x", *p);
        else fputc(*p, f);
    }
    fputc('"', f);
}

static void trim_ws(wchar_t *s)
{
    size_t len = wcslen(s);
    while (len > 0 && (s[len - 1] == L' ' || s[len - 1] == L'\t' || s[len - 1] == L'\r' || s[len - 1] == L'\n')) s[--len] = 0;
    wchar_t *p = s;
    while (*p == L' ' || *p == L'\t') p++;
    if (p != s) memmove(s, p, (wcslen(p) + 1) * sizeof(wchar_t));
}

static int is_ps5_pro_hw(wchar_t *gpu_id_out, size_t gpu_cap)
{
    int is_pro = 0;
    if (gpu_id_out && gpu_cap) gpu_id_out[0] = 0;
    HDEVINFO set = SetupDiGetClassDevsW(NULL, L"PCI", NULL, DIGCF_PRESENT | DIGCF_ALLCLASSES);
    if (set == INVALID_HANDLE_VALUE) return 0;
    SP_DEVINFO_DATA dev; ZeroMemory(&dev, sizeof dev); dev.cbSize = sizeof dev;
    for (DWORD i = 0; SetupDiEnumDeviceInfo(set, i, &dev); i++) {
        wchar_t id[512] = L"";
        if (!SetupDiGetDeviceInstanceIdW(set, &dev, id, 512, NULL)) continue;
        if (gpu_id_out && gpu_cap && !gpu_id_out[0] && wcsstr(id, L"VEN_1002&DEV_13")) {
            /* Match PS5 / PS5 Pro GPU PCI IDs directly — in WinPE uninitialized VGA controllers
             * (prob=28) have no CM_DRP_CLASS yet, which previously left gpu= empty. */
            if (wcsstr(id, L"DEV_13DA") || wcsstr(id, L"DEV_13DC") ||
                wcsstr(id, L"DEV_13FC") || wcsstr(id, L"DEV_13DB") || wcsstr(id, L"DEV_13FE") ||
                wcsstr(id, L"DEV_13F9") || wcsstr(id, L"DEV_13FA") || wcsstr(id, L"DEV_13FB")) {
                lstrcpynW(gpu_id_out, id, (int)gpu_cap);
            } else {
                wchar_t cls[64] = L""; ULONG sz = sizeof cls;
                if (CM_Get_DevNode_Registry_PropertyW(dev.DevInst, CM_DRP_CLASS, NULL, cls, &sz, 0) == CR_SUCCESS &&
                    !_wcsicmp(cls, L"Display")) {
                    lstrcpynW(gpu_id_out, id, (int)gpu_cap);
                }
            }
        }
        if (wcsstr(id, L"VEN_1002&DEV_13DA") || wcsstr(id, L"VEN_1002&DEV_13DC") ||
            wcsstr(id, L"VEN_1022&DEV_13DD") || wcsstr(id, L"VEN_1022&DEV_13DE")) {
            is_pro = 1;
        }
    }
    SetupDiDestroyDeviceInfoList(set);
    return is_pro;
}

static void query_disk_meta(const wchar_t *path, wchar_t *model, size_t mcap, STORAGE_BUS_TYPE *bus, int *is_hdd)
{
    model[0] = 0; *bus = BusTypeUnknown; *is_hdd = 0;
    HANDLE h = CreateFileW(path, GENERIC_READ, FILE_SHARE_READ | FILE_SHARE_WRITE, NULL, OPEN_EXISTING, 0, NULL);
    if (h == INVALID_HANDLE_VALUE) h = CreateFileW(path, 0, FILE_SHARE_READ | FILE_SHARE_WRITE, NULL, OPEN_EXISTING, 0, NULL);
    if (h == INVALID_HANDLE_VALUE) return;

    BYTE buf[1024]; DWORD n = 0;
    STORAGE_PROPERTY_QUERY q; ZeroMemory(&q, sizeof q);
    q.PropertyId = StorageDeviceProperty; q.QueryType = PropertyStandardQuery;
    if (DeviceIoControl(h, IOCTL_STORAGE_QUERY_PROPERTY, &q, sizeof q, buf, sizeof buf, &n, NULL) && n >= sizeof(STORAGE_DEVICE_DESCRIPTOR)) {
        STORAGE_DEVICE_DESCRIPTOR *d = (STORAGE_DEVICE_DESCRIPTOR *)buf;
        *bus = d->BusType;
        char mbuf[256] = "";
        if (d->VendorIdOffset && d->VendorIdOffset < n) { strncat(mbuf, (char *)buf + d->VendorIdOffset, 100); strcat(mbuf, " "); }
        if (d->ProductIdOffset && d->ProductIdOffset < n) strncat(mbuf, (char *)buf + d->ProductIdOffset, 120);
        MultiByteToWideChar(CP_ACP, 0, mbuf, -1, model, (int)mcap);
        trim_ws(model);
    }
    if (*bus != BusTypeUsb) {
        ZeroMemory(&q, sizeof q); q.PropertyId = StorageAdapterProperty; q.QueryType = PropertyStandardQuery;
        STORAGE_ADAPTER_DESCRIPTOR ad; ZeroMemory(&ad, sizeof ad); n = 0;
        if (DeviceIoControl(h, IOCTL_STORAGE_QUERY_PROPERTY, &q, sizeof q, &ad, sizeof ad, &n, NULL) &&
            n >= offsetof(STORAGE_ADAPTER_DESCRIPTOR, BusType) + sizeof(ad.BusType) && ad.BusType == BusTypeUsb) {
            *bus = BusTypeUsb;
        }
    }
    ZeroMemory(&q, sizeof q); q.PropertyId = (STORAGE_PROPERTY_ID)7; q.QueryType = PropertyStandardQuery;
    PSW_SEEK_PENALTY_DESC sp; ZeroMemory(&sp, sizeof sp); n = 0;
    if (DeviceIoControl(h, IOCTL_STORAGE_QUERY_PROPERTY, &q, sizeof q, &sp, sizeof sp, &n, NULL) &&
        n >= sizeof(PSW_SEEK_PENALTY_DESC) && sp.IncursSeekPenalty) {
        *is_hdd = 1;
    }
    CloseHandle(h);
}

static void detect_ps5_usb_port(DEVINST disk_dev, int is_pro,
                                wchar_t *port_key, size_t pkcap,
                                wchar_t *port_label, size_t plcap,
                                int *out_speed, int *out_bcd, int *out_fast, int *out_hub)
{
    wcscpy(port_key, L"usb_generic"); wcscpy(port_label, L"USB");
    *out_speed = 0; *out_bcd = 0; *out_fast = 0; *out_hub = 0;

    DEVINST udev = 0; wchar_t uid[512] = L"";
    if (find_usb_devnode(disk_dev, &udev, uid, 512) != 0) return;

    /* Query immediate upstream hub for negotiated speed & bcdUSB */
    DEVINST imm_hub = 0; ULONG imm_port = 0, len = sizeof imm_port;
    wchar_t imm_hub_id[512] = L"";
    if (CM_Get_DevNode_Registry_PropertyW(udev, CM_DRP_ADDRESS, NULL, &imm_port, &len, 0) == CR_SUCCESS && imm_port &&
        CM_Get_Parent(&imm_hub, udev, 0) == CR_SUCCESS && CM_Get_Device_IDW(imm_hub, imm_hub_id, 512, 0) == CR_SUCCESS) {
        wchar_t iflist[2048] = L"";
        if (CM_Get_Device_Interface_ListW((LPGUID)&PswHubIf, imm_hub_id, iflist, 2048, CM_GET_DEVICE_INTERFACE_LIST_PRESENT) == CR_SUCCESS && iflist[0]) {
            HANDLE hh = CreateFileW(iflist, GENERIC_WRITE, FILE_SHARE_WRITE, NULL, OPEN_EXISTING, 0, NULL);
            if (hh != INVALID_HANDLE_VALUE) {
                BYTE cb[1024]; ZeroMemory(cb, sizeof cb); DWORD n = 0;
                USB_NODE_CONNECTION_INFORMATION_EX *ci = (USB_NODE_CONNECTION_INFORMATION_EX *)cb;
                ci->ConnectionIndex = imm_port;
                if (DeviceIoControl(hh, IOCTL_USB_GET_NODE_CONNECTION_INFORMATION_EX, cb, sizeof cb, cb, sizeof cb, &n, NULL)) {
                    *out_bcd = (int)ci->DeviceDescriptor.bcdUSB;
                    int v2ok = 0;
                    *out_speed = usb_port_speed(hh, imm_port, ci->Speed, &v2ok);
                }
                CloseHandle(hh);
            }
        }
    }

    /* Walk parent chain up to ROOT_HUB30 -> PCI xHCI controller, detecting external hubs & root link cap */
    DEVINST cur = udev, child = udev, root_child = 0, root_hub = 0, xhci = 0;
    wchar_t xhci_id[512] = L"";
    for (int depth = 0; depth < 12; depth++) {
        DEVINST par = 0; wchar_t pid[512] = L"";
        if (CM_Get_Parent(&par, cur, 0) != CR_SUCCESS) break;
        if (CM_Get_Device_IDW(par, pid, 512, 0) == CR_SUCCESS) {
            if (!_wcsnicmp(pid, L"USB\\ROOT_HUB", 12)) {
                root_hub = par; root_child = cur;
                DEVINST gp = 0;
                if (CM_Get_Parent(&gp, par, 0) == CR_SUCCESS && CM_Get_Device_IDW(gp, xhci_id, 512, 0) == CR_SUCCESS) xhci = gp;
                break;
            }
            if (!_wcsnicmp(pid, L"USB\\VID_", 8)) *out_hub = 1;
        }
        child = cur; cur = par;
        (void)child;
    }

    /* If behind an external hub, cap effective speed by root port speed too */
    if (*out_hub && root_hub && root_child) {
        ULONG rport = 0; len = sizeof rport; wchar_t rhid[512] = L"", rlist[2048] = L"";
        if (CM_Get_DevNode_Registry_PropertyW(root_child, CM_DRP_ADDRESS, NULL, &rport, &len, 0) == CR_SUCCESS && rport &&
            CM_Get_Device_IDW(root_hub, rhid, 512, 0) == CR_SUCCESS &&
            CM_Get_Device_Interface_ListW((LPGUID)&PswHubIf, rhid, rlist, 2048, CM_GET_DEVICE_INTERFACE_LIST_PRESENT) == CR_SUCCESS && rlist[0]) {
            HANDLE hh = CreateFileW(rlist, GENERIC_WRITE, FILE_SHARE_WRITE, NULL, OPEN_EXISTING, 0, NULL);
            if (hh != INVALID_HANDLE_VALUE) {
                BYTE cb[1024]; ZeroMemory(cb, sizeof cb); DWORD n = 0;
                USB_NODE_CONNECTION_INFORMATION_EX *ci = (USB_NODE_CONNECTION_INFORMATION_EX *)cb;
                ci->ConnectionIndex = rport;
                if (DeviceIoControl(hh, IOCTL_USB_GET_NODE_CONNECTION_INFORMATION_EX, cb, sizeof cb, cb, sizeof cb, &n, NULL)) {
                    int v2ok = 0; int rs = usb_port_speed(hh, rport, ci->Speed, &v2ok);
                    if (rs > 0 && (*out_speed == 0 || rs < *out_speed)) *out_speed = rs;
                }
                CloseHandle(hh);
            }
        }
    }

    int is_back = 0, is_front = 0;
    if (xhci && xhci_id[0]) {
        if (wcsstr(xhci_id, L"DEV_13EE") || wcsstr(xhci_id, L"DEV_13DE")) is_back = 1;
        else if (wcsstr(xhci_id, L"DEV_13ED") || wcsstr(xhci_id, L"DEV_13DD")) is_front = 1;
    }
    int sp = *out_speed;
    *out_fast = (sp >= 3) ? 1 : 0;

    if (is_back) {
        if (sp >= 4)      { lstrcpynW(port_key, L"usb32_back", (int)pkcap); lstrcpynW(port_label, L"USB 3.2 (10G) Back", (int)plcap); }
        else if (sp == 3) { lstrcpynW(port_key, L"usb30_back", (int)pkcap); lstrcpynW(port_label, L"USB 3.0 (5G) Back", (int)plcap); }
        else              { lstrcpynW(port_key, L"usb20_back", (int)pkcap); lstrcpynW(port_label, L"USB Back (USB 2.0)", (int)plcap); }
    } else if (is_front) {
        if (sp >= 4)      { lstrcpynW(port_key, L"typec_front_10g", (int)pkcap); lstrcpynW(port_label, L"Type-C Front (10G)", (int)plcap); }
        else if (sp == 3) { lstrcpynW(port_key, L"typec_front_5g", (int)pkcap);  lstrcpynW(port_label, L"Type-C Front (5G)", (int)plcap); }
        else if (is_pro || *out_bcd >= 0x0300) { lstrcpynW(port_key, L"typec_front_20", (int)pkcap); lstrcpynW(port_label, L"Type-C / Front (USB 2.0)", (int)plcap); }
        else              { lstrcpynW(port_key, L"usb20_front", (int)pkcap);     lstrcpynW(port_label, L"USB 2.0 Front", (int)plcap); }
    } else {
        if (sp >= 4)      { lstrcpynW(port_key, L"usb32", (int)pkcap); lstrcpynW(port_label, L"USB 3.2 (10G)", (int)plcap); }
        else if (sp == 3) { lstrcpynW(port_key, L"usb30", (int)pkcap); lstrcpynW(port_label, L"USB 3.0 (5G)", (int)plcap); }
        else              { lstrcpynW(port_key, L"usb20", (int)pkcap); lstrcpynW(port_label, L"USB 2.0", (int)plcap); }
    }
    if (*out_hub && wcslen(port_label) + 10 < plcap) wcscat(port_label, L" (Hub)");
}

static void bench_disk_read(long disk_num, ULONGLONG disk_bytes, double *out_mbs, DWORD *out_worst_ms, DWORD *out_err)
{
    *out_mbs = 0.0; *out_worst_ms = 0; *out_err = 0;
    wchar_t path[64]; swprintf(path, 64, L"\\\\.\\PhysicalDrive%ld", disk_num);
    HANDLE h = CreateFileW(path, GENERIC_READ, FILE_SHARE_READ | FILE_SHARE_WRITE, NULL, OPEN_EXISTING, FILE_FLAG_NO_BUFFERING, NULL);
    if (h == INVALID_HANDLE_VALUE) { *out_err = GetLastError(); return; }
    const DWORD chunk = 2 * 1024 * 1024;
    BYTE *buf = (BYTE *)VirtualAlloc(NULL, chunk, MEM_COMMIT | MEM_RESERVE, PAGE_READWRITE);
    if (!buf) { CloseHandle(h); *out_err = ERROR_OUTOFMEMORY; return; }
    if (disk_bytes >= 128ULL * 1024 * 1024) {
        LARGE_INTEGER off; off.QuadPart = 16LL * 1024 * 1024;
        (void)SetFilePointerEx(h, off, NULL, FILE_BEGIN);
    }
    ULONGLONG total = 0;
    double rates[32];
    int nr = 0;
    LARGE_INTEGER freq, q0, q1;
    QueryPerformanceFrequency(&freq);
    QueryPerformanceCounter(&q0);
    DWORD worst = 0;
    for (int i = 0; i < 32; i++) {
        LARGE_INTEGER b0, b1;
        QueryPerformanceCounter(&b0);
        DWORD rd = 0;
        if (!ReadFile(h, buf, chunk, &rd, NULL) || rd == 0) {
            if (i == 0) *out_err = GetLastError();
            break;
        }
        QueryPerformanceCounter(&b1);
        DWORD dt = (freq.QuadPart > 0) ? (DWORD)(((b1.QuadPart - b0.QuadPart) * 1000LL) / freq.QuadPart) : 0;
        if (dt > worst) worst = dt;
        double sec = (freq.QuadPart > 0) ? ((double)(b1.QuadPart - b0.QuadPart) / (double)freq.QuadPart) : 0.0;
        if (sec > 0.00005 && nr < 32) rates[nr++] = ((double)rd / (1024.0 * 1024.0)) / sec;
        total += rd;
        if (freq.QuadPart > 0 && ((b1.QuadPart - q0.QuadPart) * 1000LL) / freq.QuadPart >= 1200 && total >= 4 * 1024 * 1024ULL) break;
    }
    QueryPerformanceCounter(&q1);
    double elapsed_s = (freq.QuadPart > 0) ? ((double)(q1.QuadPart - q0.QuadPart) / (double)freq.QuadPart) : 0.001;
    if (elapsed_s < 0.0005) elapsed_s = 0.0005;
    *out_worst_ms = worst;
    if (nr >= 4) {
        for (int a = 0; a < nr - 1; a++) {
            for (int b = a + 1; b < nr; b++) {
                if (rates[b] < rates[a]) { double tmp = rates[a]; rates[a] = rates[b]; rates[b] = tmp; }
            }
        }
        int lo = nr / 4, hi = nr - 2;
        if (hi < lo) hi = lo;
        *out_mbs = rates[(lo + hi) / 2];
    } else if (total > 0) {
        *out_mbs = ((double)total / (1024.0 * 1024.0)) / elapsed_s;
    }
    VirtualFree(buf, 0, MEM_RELEASE);
    CloseHandle(h);
}

static void bench_vol_write(wchar_t letter, double *out_mbs)
{
    *out_mbs = -1.0;
    if (!letter || letter == L'X') return;
    wchar_t root[4] = { towupper(letter), L':', L'\\', 0 };
    ULARGE_INTEGER avail = {0}, tot = {0}, totfree = {0};
    if (!GetDiskFreeSpaceExW(root, &avail, &tot, &totfree) || avail.QuadPart < 128ULL * 1024 * 1024) return;
    wchar_t tmp[MAX_PATH];
    swprintf(tmp, MAX_PATH, L"%lc:\\.psw-speed.tmp", towupper(letter));
    HANDLE h = CreateFileW(tmp, GENERIC_WRITE, 0, NULL, CREATE_ALWAYS, FILE_FLAG_NO_BUFFERING | FILE_FLAG_WRITE_THROUGH, NULL);
    if (h == INVALID_HANDLE_VALUE) return;
    const DWORD chunk = 512 * 1024;
    BYTE *buf = (BYTE *)VirtualAlloc(NULL, chunk, MEM_COMMIT | MEM_RESERVE, PAGE_READWRITE);
    if (buf) {
        for (DWORD k = 0; k < chunk; k += 4) { buf[k] = (BYTE)(k ^ 0x5A); buf[k + 1] = 0xA5; }
        ULONGLONG total = 0;
        LARGE_INTEGER freq, q0, q1;
        QueryPerformanceFrequency(&freq);
        QueryPerformanceCounter(&q0);
        for (int i = 0; i < 16; i++) {
            DWORD wr = 0;
            if (!WriteFile(h, buf, chunk, &wr, NULL) || wr != chunk) break;
            total += wr;
            QueryPerformanceCounter(&q1);
            if (freq.QuadPart > 0 && ((q1.QuadPart - q0.QuadPart) * 1000LL) / freq.QuadPart >= 1200 && total >= 1024 * 1024ULL) break;
        }
        FlushFileBuffers(h);
        QueryPerformanceCounter(&q1);
        double elapsed_s = (freq.QuadPart > 0) ? ((double)(q1.QuadPart - q0.QuadPart) / (double)freq.QuadPart) : 0.001;
        if (elapsed_s < 0.0005) elapsed_s = 0.0005;
        if (total > 0) *out_mbs = ((double)total / (1024.0 * 1024.0)) / elapsed_s;
        VirtualFree(buf, 0, MEM_RELEASE);
    }
    CloseHandle(h);
    DeleteFileW(tmp);
}

static int probedrives(wchar_t stick_letter)
{
    CreateDirectoryW(L"X:\\PSW", NULL);
    stick_letter = towupper(stick_letter);
    long stick_disk = (stick_letter >= L'C' && stick_letter <= L'Z' && stick_letter != L'X') ? volume_disk(stick_letter) : -1;
    wchar_t gpu_id[512] = L"";
    int is_pro = is_ps5_pro_hw(gpu_id, 512);

    typedef struct {
        long num;
        double size_gb;
        wchar_t model[256];
        wchar_t bus[32];
        wchar_t role[16];
        wchar_t port_key[32];
        wchar_t port_label[64];
        int is_hdd;
        int usb_speed;
        int bcd_usb;
        int port_fast;
        int via_hub;
        double read_mbs;
        double write_mbs;
        DWORD worst_ms;
        DWORD io_err;
        int verdict_lvl;
        wchar_t verdict_code[32];
    } PSW_DISK_PROBE;

    PSW_DISK_PROBE items[16];
    int n_items = 0;
    HDEVINFO set = SetupDiGetClassDevsW(&PswDiskIf, NULL, NULL, DIGCF_PRESENT | DIGCF_DEVICEINTERFACE);
    if (set != INVALID_HANDLE_VALUE) {
        SP_DEVICE_INTERFACE_DATA ifd; ZeroMemory(&ifd, sizeof ifd); ifd.cbSize = sizeof ifd;
        for (DWORD i = 0; SetupDiEnumDeviceInterfaces(set, NULL, &PswDiskIf, i, &ifd) && n_items < 16; i++) {
            BYTE dbuf[2048]; SP_DEVICE_INTERFACE_DETAIL_DATA_W *det = (SP_DEVICE_INTERFACE_DETAIL_DATA_W *)dbuf;
            det->cbSize = sizeof *det;
            SP_DEVINFO_DATA dev; ZeroMemory(&dev, sizeof dev); dev.cbSize = sizeof dev;
            if (!SetupDiGetDeviceInterfaceDetailW(set, &ifd, det, sizeof dbuf, NULL, &dev)) continue;
            STORAGE_BUS_TYPE bus = BusTypeUnknown; BOOLEAN rem = FALSE;
            ULONGLONG len = disk_len(det->DevicePath, &bus, &rem);
            if (len == 0) continue;
            long dnum = disk_number(det->DevicePath);
            if (dnum < 0) continue;
            int dup = 0;
            for (int k = 0; k < n_items; k++) if (items[k].num == dnum) { dup = 1; break; }
            if (dup) continue;

            PSW_DISK_PROBE *it = &items[n_items];
            ZeroMemory(it, sizeof *it);
            it->num = dnum;
            it->size_gb = (double)len / (1024.0 * 1024.0 * 1024.0);
            query_disk_meta(det->DevicePath, it->model, 256, &bus, &it->is_hdd);
            if (!it->model[0]) wcscpy(it->model, L"Unknown Drive");
            int usb = is_usb_disk(dev.DevInst, bus);
            if (bus == BusTypeNvme) wcscpy(it->bus, L"NVMe");
            else if (usb) wcscpy(it->bus, L"USB");
            else if (bus == BusTypeSata) wcscpy(it->bus, L"SATA");
            else wcscpy(it->bus, L"Other");

            if (dnum == stick_disk) wcscpy(it->role, L"install");
            else if (it->size_gb >= 16.0) wcscpy(it->role, L"target");
            else wcscpy(it->role, L"other");

            if (bus == BusTypeNvme) {
                wcscpy(it->port_key, L"nvme_m2");
                wcscpy(it->port_label, L"Internal M.2 NVMe");
                it->port_fast = 1;
            } else if (usb) {
                detect_ps5_usb_port(dev.DevInst, is_pro, it->port_key, 32, it->port_label, 64,
                                    &it->usb_speed, &it->bcd_usb, &it->port_fast, &it->via_hub);
            } else {
                wcscpy(it->port_key, L"sata"); wcscpy(it->port_label, L"SATA"); it->port_fast = 1;
            }

            bench_disk_read(dnum, len, &it->read_mbs, &it->worst_ms, &it->io_err);
            it->write_mbs = -1.0;
            if (dnum == stick_disk) bench_vol_write(stick_letter, &it->write_mbs);

            /* Intelligent context evaluation */
            int is_tgt = (wcscmp(it->role, L"target") == 0);
            if (it->io_err != 0 || it->worst_ms >= 1500) {
                it->verdict_lvl = 2; wcscpy(it->verdict_code, L"io_stall");
            } else if (bus == BusTypeNvme) {
                if (it->read_mbs >= 300.0) { it->verdict_lvl = 0; wcscpy(it->verdict_code, L"nvme_ok"); }
                else { it->verdict_lvl = 1; wcscpy(it->verdict_code, L"nvme_slow"); }
            } else if (usb && it->port_fast) {
                if (it->is_hdd) {
                    it->verdict_lvl = is_tgt ? 2 : 1; wcscpy(it->verdict_code, L"fast_port_hdd");
                } else if (it->read_mbs < 140.0 || (it->write_mbs > 0.0 && it->write_mbs < 25.0)) {
                    it->verdict_lvl = (is_tgt && it->read_mbs < 70.0) ? 2 : 1;
                    wcscpy(it->verdict_code, L"fast_port_slow_media");
                } else {
                    it->verdict_lvl = 0; wcscpy(it->verdict_code, L"usb_fast_ok");
                }
            } else if (usb && !it->port_fast) {
                it->verdict_lvl = is_tgt ? 2 : 1;
                wcscpy(it->verdict_code, (it->bcd_usb >= 0x0300) ? L"usb3_on_usb2_port" : L"usb2_port_slow");
            } else {
                it->verdict_lvl = (it->read_mbs >= 140.0) ? 0 : 1;
                wcscpy(it->verdict_code, (it->read_mbs >= 140.0) ? L"usb_fast_ok" : L"fast_port_slow_media");
            }

            wprintf(L"pswsvc probedrives: disk %ld (%ls) '%ls' bus=%ls port='%ls' hdd=%d read=%.1f MB/s write=%.1f MB/s verdict=%ls(%d)\n",
                    it->num, it->role, it->model, it->bus, it->port_label, it->is_hdd,
                    it->read_mbs, it->write_mbs, it->verdict_code, it->verdict_lvl);
            n_items++;
        }
        SetupDiDestroyDeviceInfoList(set);
    }

    /* Simple sort by disk_num ascending */
    for (int i = 0; i < n_items; i++) {
        for (int j = i + 1; j < n_items; j++) {
            if (items[j].num < items[i].num) { PSW_DISK_PROBE tmp = items[i]; items[i] = items[j]; items[j] = tmp; }
        }
    }

    FILE *jf = fopen("X:\\PSW\\drives.json", "w");
    if (jf) {
        fprintf(jf, "{\n  \"isPro\": %s,\n  \"stickDisk\": %ld,\n  \"disks\": [\n", is_pro ? "true" : "false", stick_disk);
        for (int i = 0; i < n_items; i++) {
            PSW_DISK_PROBE *it = &items[i];
            fprintf(jf, "    {\"disk\":%ld,\"sizeGb\":%.1f,\"role\":", it->num, it->size_gb);
            json_esc(jf, it->role); fputs(",\"model\":", jf); json_esc(jf, it->model);
            fputs(",\"bus\":", jf); json_esc(jf, it->bus);
            fputs(",\"portKey\":", jf); json_esc(jf, it->port_key);
            fputs(",\"portLabel\":", jf); json_esc(jf, it->port_label);
            fprintf(jf, ",\"isHdd\":%s,\"portFast\":%s,\"viaHub\":%s,\"usbSpeed\":%d,\"bcdUsb\":%d",
                    it->is_hdd ? "true" : "false", it->port_fast ? "true" : "false",
                    it->via_hub ? "true" : "false", it->usb_speed, it->bcd_usb);
            fprintf(jf, ",\"readMBs\":%.1f,\"writeMBs\":%.1f,\"worstMs\":%lu,\"ioErr\":%lu,\"verdictLevel\":%d,\"verdictCode\":",
                    it->read_mbs, it->write_mbs, (unsigned long)it->worst_ms, (unsigned long)it->io_err, it->verdict_lvl);
            json_esc(jf, it->verdict_code);
            fprintf(jf, "}%s\n", (i + 1 < n_items) ? "," : "");
        }
        fprintf(jf, "  ]\n}\n");
        fclose(jf);
    }

    FILE *tf = _wfopen(L"X:\\PSW\\drives.txt", L"w, ccs=UTF-8");
    if (tf) {
        fwprintf(tf, L"count=%d\nstick_disk=%ld\nis_pro=%d\n", n_items, stick_disk, is_pro);
        for (int i = 0; i < n_items; i++) {
            PSW_DISK_PROBE *it = &items[i];
            fwprintf(tf, L"d%d_num=%ld\nd%d_size=%.0f\nd%d_role=%ls\nd%d_model=%ls\nd%d_bus=%ls\nd%d_pkey=%ls\nd%d_plabel=%ls\nd%d_hdd=%d\nd%d_fast=%d\nd%d_rmbs=%.0f\nd%d_wmbs=%.0f\nd%d_vlvl=%d\nd%d_vcode=%ls\n",
                     i, it->num, i, it->size_gb, i, it->role, i, it->model, i, it->bus,
                     i, it->port_key, i, it->port_label, i, it->is_hdd, i, it->port_fast,
                     i, it->read_mbs, i, it->write_mbs, i, it->verdict_lvl, i, it->verdict_code);
        }
        fclose(tf);
    }
    mirror_to_rundir(stick_letter, L"X:\\PSW\\drives.json", L"drives.json");
    mirror_to_rundir(stick_letter, L"X:\\PSW\\drives.txt", L"drives.txt");
    return 0;
}

static void read_reg_str(HKEY root, const wchar_t *sub, const wchar_t *val, wchar_t *out, size_t cap)
{
    out[0] = 0;
    HKEY hk = NULL;
    if (RegOpenKeyExW(root, sub, 0, KEY_READ, &hk) == ERROR_SUCCESS) {
        DWORD tp = 0, cb = (DWORD)(cap * sizeof(wchar_t));
        if (RegQueryValueExW(hk, val, NULL, &tp, (BYTE *)out, &cb) == ERROR_SUCCESS && (tp == REG_SZ || tp == REG_EXPAND_SZ || tp == REG_MULTI_SZ)) {
            out[cap - 1] = 0;
            trim_ws(out);
        } else {
            out[0] = 0;
        }
        RegCloseKey(hk);
    }
}

static int sysinfo(wchar_t stick_letter)
{
    CreateDirectoryW(L"X:\\PSW", NULL);
    stick_letter = towupper(stick_letter);
    wchar_t gpu_id[512] = L"", cpu[256] = L"", bios[256] = L"", win_bld[64] = L"", net[128] = L"", nvme_info[128] = L"", xhci_info[256] = L"";
    int is_pro = is_ps5_pro_hw(gpu_id, 512);
    read_reg_str(HKEY_LOCAL_MACHINE, L"HARDWARE\\DESCRIPTION\\System\\CentralProcessor\\0", L"ProcessorNameString", cpu, 256);
    read_reg_str(HKEY_LOCAL_MACHINE, L"HARDWARE\\DESCRIPTION\\System\\BIOS", L"BIOSVersion", bios, 256);
    if (!bios[0] || (!wcsstr(bios, L"PSWloader") && !wcsstr(bios, L"r6."))) {
        wchar_t sysbios[256] = L"";
        HKEY hks = NULL;
        if (RegOpenKeyExW(HKEY_LOCAL_MACHINE, L"HARDWARE\\DESCRIPTION\\System", 0, KEY_READ, &hks) == ERROR_SUCCESS) {
            DWORD tp = 0, cb = sizeof sysbios - sizeof(wchar_t);
            if (RegQueryValueExW(hks, L"SystemBiosVersion", NULL, &tp, (BYTE *)sysbios, &cb) == ERROR_SUCCESS && cb > 2) {
                size_t wc = cb / sizeof(wchar_t); if (wc >= 255) wc = 255;
                for (size_t k = 0; k + 1 < wc; k++) if (sysbios[k] == 0 && sysbios[k + 1] != 0) sysbios[k] = L' ';
                sysbios[wc] = 0; trim_ws(sysbios);
                const wchar_t *r = wcsstr(sysbios, L"PSWloader");
                if (r) lstrcpynW(bios, r, 256);
                else if (sysbios[0]) wcscpy(bios, sysbios);
            }
            RegCloseKey(hks);
        }
    }
    read_reg_str(HKEY_LOCAL_MACHINE, L"SOFTWARE\\Microsoft\\Windows NT\\CurrentVersion", L"CurrentBuild", win_bld, 64);

    MEMORYSTATUSEX ms; ZeroMemory(&ms, sizeof ms); ms.dwLength = sizeof ms; GlobalMemoryStatusEx(&ms);
    ULONGLONG ram_tot = ms.ullTotalPhys / (1024ULL * 1024), ram_free = ms.ullAvailPhys / (1024ULL * 1024);
    int ts = is_testsigning_on();
    int sb = is_secureboot_on();

    DWORD active_cpus = GetActiveProcessorCount(ALL_PROCESSOR_GROUPS);
    int max_safe_msi = (active_cpus <= 1) ? 2 : 1;
    int xhci_cnt = 0, xhci_1msi = 1, has_nvme = 0, nvme_flt = 0;
    HDEVINFO set = SetupDiGetClassDevsW(NULL, L"PCI", NULL, DIGCF_PRESENT | DIGCF_ALLCLASSES);
    if (set != INVALID_HANDLE_VALUE) {
        SP_DEVINFO_DATA dev; ZeroMemory(&dev, sizeof dev); dev.cbSize = sizeof dev;
        for (DWORD i = 0; SetupDiEnumDeviceInfo(set, i, &dev); i++) {
            wchar_t id[512] = L"", svc[128] = L"";
            SetupDiGetDeviceInstanceIdW(set, &dev, id, 512, NULL);
            ULONG sz = sizeof svc;
            CM_Get_DevNode_Registry_PropertyW(dev.DevInst, CM_DRP_SERVICE, NULL, svc, &sz, 0);
            if (!_wcsicmp(svc, L"USBXHCI")) {
                int mc = msi_count(dev.DevInst);
                if (mc > max_safe_msi) xhci_1msi = 0;
                wchar_t part[64];
                const wchar_t *d = wcsstr(id, L"DEV_");
                swprintf(part, 64, L"%ls%ls:%dMSI", xhci_cnt ? L", " : L"", d ? d + 4 : L"xHCI", mc);
                if (wcslen(part) > 10) {
                    const wchar_t *amp = wcschr(part + (xhci_cnt ? 2 : 0), L'&');
                    if (amp) {
                        wchar_t shortd[12] = L""; lstrcpynW(shortd, d ? d + 4 : L"xHCI", (int)((amp - (d ? d + 4 : L"xHCI")) + 1 < 12 ? (amp - (d ? d + 4 : L"xHCI")) + 1 : 5));
                        swprintf(part, 64, L"%ls%ls(%d MSI)", xhci_cnt ? L", " : L"", shortd, mc);
                    }
                }
                if (wcslen(xhci_info) + wcslen(part) < 250) wcscat(xhci_info, part);
                xhci_cnt++;
            } else if (wcsstr(id, L"PCI\\VEN_14C3&DEV_7925")) {
                if (wcslen(net) + 12 < 128) wcscat(net, net[0] ? L", MT7925 Wi-Fi 7" : L"MT7925 Wi-Fi 7");
            } else if (wcsstr(id, L"PCI\\VEN_14C3&DEV_7961")) {
                if (wcslen(net) + 12 < 128) wcscat(net, net[0] ? L", MT7961 Wi-Fi 6" : L"MT7961 Wi-Fi 6");
            } else if (wcsstr(id, L"PCI\\VEN_1B4B&DEV_2B56")) {
                if (wcslen(net) + 12 < 128) wcscat(net, net[0] ? L", IW620 Wi-Fi 6" : L"IW620 Wi-Fi 6");
            } else if (wcsstr(id, L"PCI\\VEN_104D&DEV_9104")) {
                if (wcslen(net) + 12 < 128) wcscat(net, net[0] ? L", GbE LAN" : L"GbE LAN");
            } else if (!_wcsicmp(svc, L"stornvme")) {
                has_nvme = 1;
                wchar_t lf[512] = L""; DWORD lsz = sizeof lf;
                if (SetupDiGetDeviceRegistryPropertyW(set, &dev, SPDRP_LOWERFILTERS, NULL, (BYTE *)lf, lsz - 2, &lsz) &&
                    multi_sz_has_i(lf, lsz / sizeof(wchar_t), L"ps5nvmsi")) nvme_flt = 1;
            }
        }
        SetupDiDestroyDeviceInfoList(set);
    }
    if (!has_nvme) wcscpy(nvme_info, L"Not present");
    else swprintf(nvme_info, 128, L"Present (%ls)", nvme_flt ? L"ps5nvmsi active" : L"filter pending");
    if (!net[0]) wcscpy(net, L"PS5 LAN/Wi-Fi");

    int cks_ok = 0;
    if (stick_letter >= L'C' && stick_letter <= L'Z' && stick_letter != L'X') {
        wchar_t cip[MAX_PATH];
        swprintf(cip, MAX_PATH, L"%lc:\\PSW\\cks\\{C8424424-16CB-4E5F-A0D9-4B7DDF387BFE}.cip", stick_letter);
        if (GetFileAttributesW(cip) != INVALID_FILE_ATTRIBUTES) cks_ok = 1;
    }

    const wchar_t *model = is_pro ? L"PlayStation 5 Pro" : L"PlayStation 5";
    FILE *tf = _wfopen(L"X:\\PSW\\sysinfo.txt", L"w, ccs=UTF-8");
    if (tf) {
        fwprintf(tf, L"model=%ls\nis_pro=%d\ncpu=%ls\ngpu=%ls\nbios=%ls\nwin_build=%ls\nram_tot=%llu\nram_free=%llu\ntestsigning=%d\nsecureboot=%d\nxhci=%ls\nxhci_1msi=%d\nnvme=%ls\nnvme_present=%d\nnvme_flt=%d\nnet=%ls\ncks=%d\n",
                 model, is_pro, cpu, gpu_id, bios, win_bld, ram_tot, ram_free, ts, sb, xhci_info, xhci_1msi, nvme_info, has_nvme, nvme_flt, net, cks_ok);
        fclose(tf);
    }
    FILE *jf = fopen("X:\\PSW\\sysinfo.json", "w");
    if (jf) {
        fprintf(jf, "{\n  \"model\": "); json_esc(jf, model);
        fprintf(jf, ",\n  \"isPro\": %s,\n  \"cpu\": ", is_pro ? "true" : "false"); json_esc(jf, cpu);
        fputs(",\n  \"gpu\": ", jf); json_esc(jf, gpu_id);
        fputs(",\n  \"bios\": ", jf); json_esc(jf, bios);
        fputs(",\n  \"winBuild\": ", jf); json_esc(jf, win_bld);
        fprintf(jf, ",\n  \"ramTotalMB\": %llu,\n  \"ramFreeMB\": %llu,\n  \"testsigning\": %d,\n  \"secureBoot\": %d,\n  \"xhci\": ",
                ram_tot, ram_free, ts, sb);
        json_esc(jf, xhci_info);
        fprintf(jf, ",\n  \"xhciSingleMsi\": %s,\n  \"nvme\": ", xhci_1msi ? "true" : "false"); json_esc(jf, nvme_info);
        fputs(",\n  \"network\": ", jf); json_esc(jf, net);
        fprintf(jf, ",\n  \"cksPolicy\": %s\n}\n", cks_ok ? "true" : "false");
        fclose(jf);
    }
    mirror_to_rundir(stick_letter, L"X:\\PSW\\sysinfo.json", L"sysinfo.json");
    mirror_to_rundir(stick_letter, L"X:\\PSW\\sysinfo.txt", L"sysinfo.txt");
    wprintf(L"pswsvc sysinfo: %ls, GPU='%ls', BIOS='%ls', xHCI='%ls' (1msi=%d), NVMe='%ls', CKS=%d\n",
            model, gpu_id, bios, xhci_info, xhci_1msi, nvme_info, cks_ok);
    return 0;
}

/* Pure Win32 PKZIP (STORE, CRC32) writer for WinPE Support ZIP */
typedef struct {
    FILE *fp;
    DWORD offset;
    struct {
        char name[256];
        DWORD crc;
        DWORD size;
        DWORD local_off;
        WORD dos_time;
        WORD dos_date;
    } entries[512];
    int count;
} PSW_ZIP;

static DWORD crc32_buf(const BYTE *buf, DWORD len, DWORD seed)
{
    DWORD c = seed ^ 0xFFFFFFFFu;
    for (DWORD i = 0; i < len; i++) {
        c ^= buf[i];
        for (int k = 0; k < 8; k++) c = (c & 1) ? ((c >> 1) ^ 0xEDB88320u) : (c >> 1);
    }
    return c ^ 0xFFFFFFFFu;
}

static void zip_put16(FILE *f, WORD v) { BYTE b[2] = { (BYTE)(v & 0xFF), (BYTE)(v >> 8) }; fwrite(b, 1, 2, f); }
static void zip_put32(FILE *f, DWORD v) { BYTE b[4] = { (BYTE)(v & 0xFF), (BYTE)((v >> 8) & 0xFF), (BYTE)((v >> 16) & 0xFF), (BYTE)((v >> 24) & 0xFF) }; fwrite(b, 1, 4, f); }

static void zip_add_mem(PSW_ZIP *z, const char *name, const BYTE *data, DWORD len)
{
    if (!z || !z->fp || z->count >= 128 || !name || !name[0]) return;
    DWORD crc = crc32_buf(data, len, 0);
    SYSTEMTIME st; GetLocalTime(&st);
    WORD dt = (WORD)(((st.wHour & 0x1F) << 11) | ((st.wMinute & 0x3F) << 5) | ((st.wSecond / 2) & 0x1F));
    WORD dd = (WORD)((((st.wYear >= 1980 ? st.wYear - 1980 : 0) & 0x7F) << 9) | ((st.wMonth & 0x0F) << 5) | (st.wDay & 0x1F));
    WORD nlen = (WORD)strlen(name);
    DWORD loc = z->offset;

    zip_put32(z->fp, 0x04034B50u);
    zip_put16(z->fp, 20);
    zip_put16(z->fp, 0x0800); /* UTF-8 */
    zip_put16(z->fp, 0);      /* STORE */
    zip_put16(z->fp, dt);
    zip_put16(z->fp, dd);
    zip_put32(z->fp, crc);
    zip_put32(z->fp, len);
    zip_put32(z->fp, len);
    zip_put16(z->fp, nlen);
    zip_put16(z->fp, 0);
    fwrite(name, 1, nlen, z->fp);
    if (len > 0 && data) fwrite(data, 1, len, z->fp);
    z->offset += 30u + nlen + len;

    lstrcpynA(z->entries[z->count].name, name, 256);
    z->entries[z->count].crc = crc;
    z->entries[z->count].size = len;
    z->entries[z->count].local_off = loc;
    z->entries[z->count].dos_time = dt;
    z->entries[z->count].dos_date = dd;
    z->count++;
}

static void zip_add_file(PSW_ZIP *z, const char *zip_name, const wchar_t *path, DWORD max_bytes)
{
    HANDLE h = CreateFileW(path, GENERIC_READ, FILE_SHARE_READ | FILE_SHARE_WRITE | FILE_SHARE_DELETE, NULL, OPEN_EXISTING, 0, NULL);
    if (h == INVALID_HANDLE_VALUE) return;
    LARGE_INTEGER fsz; ZeroMemory(&fsz, sizeof fsz);
    if (!GetFileSizeEx(h, &fsz) || fsz.QuadPart <= 0) { CloseHandle(h); return; }
    DWORD take = (fsz.QuadPart > (LONGLONG)max_bytes) ? max_bytes : (DWORD)fsz.QuadPart;
    if (fsz.QuadPart > (LONGLONG)max_bytes) {
        LARGE_INTEGER off; off.QuadPart = fsz.QuadPart - (LONGLONG)max_bytes;
        SetFilePointerEx(h, off, NULL, FILE_BEGIN);
    }
    BYTE *buf = (BYTE *)HeapAlloc(GetProcessHeap(), 0, take);
    if (buf) {
        DWORD rd = 0, got = 0;
        while (got < take && ReadFile(h, buf + got, take - got, &rd, NULL) && rd > 0) got += rd;
        zip_add_mem(z, zip_name, buf, got);
        HeapFree(GetProcessHeap(), 0, buf);
    }
    CloseHandle(h);
}

static void zip_close(PSW_ZIP *z)
{
    if (!z || !z->fp) return;
    DWORD cd_off = z->offset;
    DWORD cd_sz = 0;
    for (int i = 0; i < z->count; i++) {
        WORD nlen = (WORD)strlen(z->entries[i].name);
        zip_put32(z->fp, 0x02014B50u);
        zip_put16(z->fp, 20);
        zip_put16(z->fp, 20);
        zip_put16(z->fp, 0x0800);
        zip_put16(z->fp, 0);
        zip_put16(z->fp, z->entries[i].dos_time);
        zip_put16(z->fp, z->entries[i].dos_date);
        zip_put32(z->fp, z->entries[i].crc);
        zip_put32(z->fp, z->entries[i].size);
        zip_put32(z->fp, z->entries[i].size);
        zip_put16(z->fp, nlen);
        zip_put16(z->fp, 0);
        zip_put16(z->fp, 0);
        zip_put16(z->fp, 0);
        zip_put16(z->fp, 0);
        zip_put32(z->fp, 0);
        zip_put32(z->fp, z->entries[i].local_off);
        fwrite(z->entries[i].name, 1, nlen, z->fp);
        cd_sz += 46u + nlen;
    }
    zip_put32(z->fp, 0x06054B50u);
    zip_put16(z->fp, 0);
    zip_put16(z->fp, 0);
    zip_put16(z->fp, (WORD)z->count);
    zip_put16(z->fp, (WORD)z->count);
    zip_put32(z->fp, cd_sz);
    zip_put32(z->fp, cd_off);
    zip_put16(z->fp, 0);
    fclose(z->fp);
    z->fp = NULL;
}

static void zip_add_dir_rec(PSW_ZIP *z, const wchar_t *dir, const char *prefix, int depth)
{
    if (depth > 4 || z->count >= (int)(sizeof(z->entries) / sizeof(z->entries[0]))) return;
    wchar_t pat[MAX_PATH];
    swprintf(pat, MAX_PATH, L"%ls\\*", dir);
    WIN32_FIND_DATAW fd;
    HANDLE hf = FindFirstFileW(pat, &fd);
    if (hf == INVALID_HANDLE_VALUE) return;
    do {
        if (!wcscmp(fd.cFileName, L".") || !wcscmp(fd.cFileName, L"..")) continue;
        char utf[128] = "";
        WideCharToMultiByte(CP_UTF8, 0, fd.cFileName, -1, utf, sizeof(utf), NULL, NULL);
        if (!utf[0]) continue;
        wchar_t full[MAX_PATH];
        swprintf(full, MAX_PATH, L"%ls\\%ls", dir, fd.cFileName);
        char zname[256];
        if (prefix && prefix[0]) snprintf(zname, sizeof(zname), "%s/%s", prefix, utf);
        else snprintf(zname, sizeof(zname), "%s", utf);
        if (fd.dwFileAttributes & FILE_ATTRIBUTE_DIRECTORY) {
            zip_add_dir_rec(z, full, zname, depth + 1);
        } else {
            size_t nlen = strlen(utf);
            if (nlen >= 4 && !_stricmp(utf + nlen - 4, ".zip")) continue;   /* avoid nesting old support zips */
            zip_add_file(z, zname, full, 2 * 1024 * 1024);
        }
    } while (FindNextFileW(hf, &fd));
    FindClose(hf);
}

static int supportzip(wchar_t dest_letter, wchar_t stick_letter)
{
    dest_letter = towupper(dest_letter);
    stick_letter = towupper(stick_letter);
    if (dest_letter < L'C' || dest_letter > L'Z' || dest_letter == L'X') return 87;

    /* Ensure sysinfo.json / drives.json exist even if supportzip was invoked standalone */
    if (GetFileAttributesW(L"X:\\PSW\\sysinfo.json") == INVALID_FILE_ATTRIBUTES) sysinfo(stick_letter);
    if (GetFileAttributesW(L"X:\\PSW\\drives.json") == INVALID_FILE_ATTRIBUTES) probedrives(stick_letter);

    SYSTEMTIME st; GetLocalTime(&st);
    wchar_t zpath[MAX_PATH], dest_logs[MAX_PATH];
    swprintf(dest_logs, MAX_PATH, L"%lc:\\PSWLOGS", dest_letter);
    if (dest_letter == stick_letter) CreateDirectoryW(dest_logs, NULL);
    if (GetFileAttributesW(dest_logs) != INVALID_FILE_ATTRIBUTES) {
        swprintf(zpath, MAX_PATH, L"%ls\\PSW-WinPE-Support-%04u%02u%02u-%02u%02u%02u.zip",
                 dest_logs, st.wYear, st.wMonth, st.wDay, st.wHour, st.wMinute, st.wSecond);
    } else {
        swprintf(zpath, MAX_PATH, L"%lc:\\PSW-WinPE-Support-%04u%02u%02u-%02u%02u%02u.zip",
                 dest_letter, st.wYear, st.wMonth, st.wDay, st.wHour, st.wMinute, st.wSecond);
    }
    PSW_ZIP z; ZeroMemory(&z, sizeof z);
    z.fp = _wfopen(zpath, L"wb");
    if (!z.fp) {
        DWORD e = GetLastError();
        wprintf(L"ERR:open %ls failed (%lu)\n", zpath, e);
        return (int)(e ? e : 5);
    }

    /* 1. Summary + JSON reports */
    {
        char sum[4096];
        int p = snprintf(sum, sizeof sum,
                         "PSWloader WinPE Support Archive\r\nCreated: %04u-%02u-%02u %02u:%02u:%02u\r\nDestination: %c:\\\r\nInstaller Stick: %c:\\\r\n",
                         st.wYear, st.wMonth, st.wDay, st.wHour, st.wMinute, st.wSecond, (char)dest_letter, stick_letter ? (char)stick_letter : '?');
        wchar_t gpu[256] = L"";
        snprintf(sum + p, sizeof sum - (size_t)p, "Console Pro Hardware Detected: %s\r\nTestSigning=%d SecureBoot=%d\r\n",
                 is_ps5_pro_hw(gpu, 256) ? "YES" : "NO", is_testsigning_on(), is_secureboot_on());
        zip_add_mem(&z, "summary.txt", (const BYTE *)sum, (DWORD)strlen(sum));
    }
    zip_add_file(&z, "sysinfo.json", L"X:\\PSW\\sysinfo.json", 1024 * 1024);
    zip_add_file(&z, "sysinfo.txt", L"X:\\PSW\\sysinfo.txt", 1024 * 1024);
    zip_add_file(&z, "drives.json", L"X:\\PSW\\drives.json", 1024 * 1024);
    zip_add_file(&z, "drives.txt", L"X:\\PSW\\drives.txt", 1024 * 1024);
    zip_add_file(&z, "winpe-telemetry.json", L"X:\\PSW\\winpe-telemetry.json", 1024 * 1024);
    zip_add_file(&z, "language.txt", L"X:\\PSW\\language.txt", 4096);

    /* 2. PCI / USB / Disk PnP Devices */
    {
        DWORD cap = 128 * 1024, pos = 0;
        char *buf = (char *)HeapAlloc(GetProcessHeap(), 0, cap);
        if (buf) {
            HDEVINFO set = SetupDiGetClassDevsW(NULL, NULL, NULL, DIGCF_PRESENT | DIGCF_ALLCLASSES);
            if (set != INVALID_HANDLE_VALUE) {
                SP_DEVINFO_DATA dev; ZeroMemory(&dev, sizeof dev); dev.cbSize = sizeof dev;
                for (DWORD i = 0; SetupDiEnumDeviceInfo(set, i, &dev) && pos + 1024 < cap; i++) {
                    wchar_t id[512] = L"", fn[256] = L"", svc[128] = L""; ULONG stf = 0, prob = 0; DWORD sz = 0;
                    SetupDiGetDeviceInstanceIdW(set, &dev, id, 512, NULL);
                    if (_wcsnicmp(id, L"PCI\\", 4) && _wcsnicmp(id, L"USB\\", 4) &&
                        _wcsnicmp(id, L"SCSI\\", 5) && _wcsnicmp(id, L"USBSTOR\\", 8) && _wcsnicmp(id, L"ACPI\\", 5)) continue;
                    SetupDiGetDeviceRegistryPropertyW(set, &dev, SPDRP_FRIENDLYNAME, NULL, (BYTE *)fn, sizeof fn - 2, &sz);
                    if (!fn[0]) SetupDiGetDeviceRegistryPropertyW(set, &dev, SPDRP_DEVICEDESC, NULL, (BYTE *)fn, sizeof fn - 2, &sz);
                    SetupDiGetDeviceRegistryPropertyW(set, &dev, SPDRP_SERVICE, NULL, (BYTE *)svc, sizeof svc - 2, &sz);
                    CM_Get_DevNode_Status(&stf, &prob, dev.DevInst, 0);
                    int msi = _wcsnicmp(id, L"PCI\\", 4) ? -1 : msi_count(dev.DevInst);
                    char uid[512] = "", ufn[256] = "", usvc[128] = "";
                    WideCharToMultiByte(CP_UTF8, 0, id, -1, uid, 512, NULL, NULL);
                    WideCharToMultiByte(CP_UTF8, 0, fn, -1, ufn, 256, NULL, NULL);
                    WideCharToMultiByte(CP_UTF8, 0, svc, -1, usvc, 128, NULL, NULL);
                    pos += (DWORD)snprintf(buf + pos, cap - pos, "%s | %s | svc=%s | prob=%lu | msi=%d\r\n",
                                           uid, ufn[0] ? ufn : "-", usvc[0] ? usvc : "-", (unsigned long)prob, msi);
                }
                SetupDiDestroyDeviceInfoList(set);
            }
            zip_add_mem(&z, "pci-usb-devices.txt", (const BYTE *)buf, pos);
            HeapFree(GetProcessHeap(), 0, buf);
        }
    }

    /* 3. Volumes & Processes + I/O */
    {
        char vbuf[16384]; DWORD vpos = 0;
        DWORD mask = GetLogicalDrives();
        for (wchar_t d = L'C'; d <= L'Z' && vpos + 256 < sizeof vbuf; d++) {
            if (!(mask & (1u << (d - L'A')))) continue;
            wchar_t root[4] = { d, L':', L'\\', 0 }, fs[64] = L"", lab[128] = L"";
            UINT dt = GetDriveTypeW(root);
            GetVolumeInformationW(root, lab, 128, NULL, NULL, NULL, fs, 64);
            ULARGE_INTEGER av = {0}, tot = {0}, fr = {0};
            GetDiskFreeSpaceExW(root, &av, &tot, &fr);
            long dn = volume_disk(d);
            char ufs[64] = "", ulab[128] = "";
            WideCharToMultiByte(CP_UTF8, 0, fs, -1, ufs, 64, NULL, NULL);
            WideCharToMultiByte(CP_UTF8, 0, lab, -1, ulab, 128, NULL, NULL);
            vpos += (DWORD)snprintf(vbuf + vpos, sizeof vbuf - vpos,
                                    "%c:\\ type=%u disk=%ld fs=%s label='%s' free=%llu MB total=%llu MB\r\n",
                                    (char)d, dt, dn, ufs[0] ? ufs : "-", ulab,
                                    (unsigned long long)(fr.QuadPart / (1024ULL * 1024)),
                                    (unsigned long long)(tot.QuadPart / (1024ULL * 1024)));
        }
        zip_add_mem(&z, "volumes-disks.txt", (const BYTE *)vbuf, vpos);

        char pbuf[32768]; DWORD ppos = 0;
        HANDLE snap = CreateToolhelp32Snapshot(TH32CS_SNAPPROCESS, 0);
        if (snap != INVALID_HANDLE_VALUE) {
            PROCESSENTRY32W pe; ZeroMemory(&pe, sizeof pe); pe.dwSize = sizeof pe;
            if (Process32FirstW(snap, &pe)) {
                do {
                    if (ppos + 256 >= sizeof pbuf) break;
                    char pn[260] = "";
                    WideCharToMultiByte(CP_UTF8, 0, pe.szExeFile, -1, pn, 260, NULL, NULL);
                    ULONGLONG io_r = 0, io_w = 0, ws_mb = 0;
                    HANDLE ph = OpenProcess(PROCESS_QUERY_LIMITED_INFORMATION | PROCESS_VM_READ, FALSE, pe.th32ProcessID);
                    if (!ph) ph = OpenProcess(PROCESS_QUERY_LIMITED_INFORMATION, FALSE, pe.th32ProcessID);
                    if (ph) {
                        IO_COUNTERS ioc; ZeroMemory(&ioc, sizeof ioc);
                        if (GetProcessIoCounters(ph, &ioc)) { io_r = ioc.ReadTransferCount / (1024ULL * 1024); io_w = ioc.WriteTransferCount / (1024ULL * 1024); }
                        PROCESS_MEMORY_COUNTERS pmc; ZeroMemory(&pmc, sizeof pmc);
                        if (GetProcessMemoryInfo(ph, &pmc, sizeof pmc)) ws_mb = pmc.WorkingSetSize / (1024ULL * 1024);
                        CloseHandle(ph);
                    }
                    ppos += (DWORD)snprintf(pbuf + ppos, sizeof pbuf - ppos,
                                            "pid=%5lu thr=%3lu ws=%4lluMB read=%6lluMB write=%6lluMB %s\r\n",
                                            (unsigned long)pe.th32ProcessID, (unsigned long)pe.cntThreads, ws_mb, io_r, io_w, pn);
                } while (Process32NextW(snap, &pe));
            }
            CloseHandle(snap);
        }
        zip_add_mem(&z, "processes-io.txt", (const BYTE *)pbuf, ppos);
    }

    /* 4. WinPE + Setup logs */
    zip_add_file(&z, "logs/psw-drivers.log", L"X:\\psw-drivers.log", 2 * 1024 * 1024);
    zip_add_file(&z, "logs/psw-nvmewatch.log", L"X:\\psw-nvmewatch.log", 2 * 1024 * 1024);
    zip_add_file(&z, "logs/psw-install.log", L"X:\\psw-install.log", 4 * 1024 * 1024);
    zip_add_file(&z, "logs/install-monitor.log", L"X:\\PSW\\install-monitor.log", 2 * 1024 * 1024);
    zip_add_file(&z, "logs/install-timeline.csv", L"X:\\PSW\\install-timeline.csv", 2 * 1024 * 1024);
    zip_add_file(&z, "logs/psw-ui.txt", L"X:\\psw-ui.txt", 256 * 1024);
    zip_add_file(&z, "logs/psw-ld2.out", L"X:\\psw-ld2.out", 256 * 1024);

    if (stick_letter >= L'C' && stick_letter <= L'Z' && stick_letter != L'X') {
        wchar_t sp[MAX_PATH];
        swprintf(sp, MAX_PATH, L"%lc:\\PSWLOGS", stick_letter);
        if (GetFileAttributesW(sp) != INVALID_FILE_ATTRIBUTES) {
            zip_add_dir_rec(&z, sp, "pswlogs", 0);
        }
        /* Legacy fallback slots in case older stick layout is inspected */
        static const wchar_t * const fw_logs[] = { L"PS5UEFI.LOG", L"PS5WARM.LOG", L"PS5RESCU.LOG" };
        static const char * const fw_names[] = { "firmware/legacy-PS5UEFI.LOG", "firmware/legacy-PS5WARM.LOG", "firmware/legacy-PS5RESCU.LOG" };
        for (int f = 0; f < 3; f++) {
            swprintf(sp, MAX_PATH, L"%lc:\\%ls", stick_letter, fw_logs[f]);
            zip_add_file(&z, fw_names[f], sp, 1024 * 1024);
        }
    }

    zip_add_file(&z, "windows-setup/x-setupact.log", L"X:\\Windows\\Panther\\setupact.log", 8 * 1024 * 1024);
    zip_add_file(&z, "windows-setup/x-setuperr.log", L"X:\\Windows\\Panther\\setuperr.log", 2 * 1024 * 1024);
    zip_add_file(&z, "windows-setup/x-setupapi.dev.log", L"X:\\Windows\\INF\\setupapi.dev.log", 4 * 1024 * 1024);
    zip_add_file(&z, "windows-setup/x-dism.log", L"X:\\Windows\\Logs\\DISM\\dism.log", 4 * 1024 * 1024);

    DWORD mask2 = GetLogicalDrives();
    for (wchar_t d = L'C'; d <= L'Z'; d++) {
        if (d == L'X' || d == stick_letter || !(mask2 & (1u << (d - L'A')))) continue;
        wchar_t tp[MAX_PATH];
        char zn[96];
        swprintf(tp, MAX_PATH, L"%lc:\\$WINDOWS.~BT\\Sources\\Panther\\setupact.log", d);
        if (GetFileAttributesW(tp) != INVALID_FILE_ATTRIBUTES) {
            sprintf(zn, "windows-setup/%c-bt-setupact.log", (char)d);
            zip_add_file(&z, zn, tp, 8 * 1024 * 1024);
        }
        swprintf(tp, MAX_PATH, L"%lc:\\$WINDOWS.~BT\\Sources\\Panther\\setuperr.log", d);
        if (GetFileAttributesW(tp) != INVALID_FILE_ATTRIBUTES) {
            sprintf(zn, "windows-setup/%c-bt-setuperr.log", (char)d);
            zip_add_file(&z, zn, tp, 2 * 1024 * 1024);
        }
        swprintf(tp, MAX_PATH, L"%lc:\\Windows\\Panther\\setupact.log", d);
        if (GetFileAttributesW(tp) != INVALID_FILE_ATTRIBUTES) {
            sprintf(zn, "windows-setup/%c-setupact.log", (char)d);
            zip_add_file(&z, zn, tp, 8 * 1024 * 1024);
        }
    }

    zip_close(&z);
    flush_volume_letter(dest_letter);
    wprintf(L"OK:%ls\n", zpath); fflush(stdout);
    return 0;
}

static void reboot_log(FILE *rf, const wchar_t *fmt, ...)
{
    if (!rf) return;
    SYSTEMTIME st; GetLocalTime(&st);
    fwprintf(rf, L"%02u:%02u:%02u.%03u ", st.wHour, st.wMinute, st.wSecond, st.wMilliseconds);
    va_list ap; va_start(ap, fmt);
    vfwprintf(rf, fmt, ap);
    va_end(ap);
    fputwc(L'\n', rf);
    fflush(rf);
}

static void kill_winpe_setup_procs(FILE *rf)
{
    HANDLE snap = CreateToolhelp32Snapshot(TH32CS_SNAPPROCESS, 0);
    if (snap == INVALID_HANDLE_VALUE) { reboot_log(rf, L"snapshot failed err=%lu", GetLastError()); return; }
    PROCESSENTRY32W pe; ZeroMemory(&pe, sizeof pe); pe.dwSize = sizeof pe;
    if (Process32FirstW(snap, &pe)) {
        do {
            if (!_wcsicmp(pe.szExeFile, L"SetupHost.exe") ||
                !_wcsicmp(pe.szExeFile, L"SetupPrep.exe") ||
                !_wcsicmp(pe.szExeFile, L"setup.exe")) {
                HANDLE hp = OpenProcess(PROCESS_TERMINATE, FALSE, pe.th32ProcessID);
                if (hp) {
                    BOOL ok = TerminateProcess(hp, 0);
                    reboot_log(rf, L"terminate %ls pid=%lu ok=%d err=%lu", pe.szExeFile, pe.th32ProcessID, (int)ok, ok ? 0UL : GetLastError());
                    CloseHandle(hp);
                }
            }
        } while (Process32NextW(snap, &pe));
    }
    CloseHandle(snap);
}

int wmain(int argc, wchar_t **argv)
{
    if ((argc == 2 || argc == 3) && !_wcsicmp(argv[1], L"probedrives")) return probedrives(argc == 3 ? argv[2][0] : 0);
    if ((argc == 2 || argc == 3) && !_wcsicmp(argv[1], L"sysinfo")) return sysinfo(argc == 3 ? argv[2][0] : 0);
    if ((argc == 3 || argc == 4) && !_wcsicmp(argv[1], L"supportzip")) return supportzip(argv[2][0], argc == 4 ? argv[3][0] : 0);
    if (argc == 5 && !_wcsicmp(argv[1], L"nvmewatch")) return nvmewatch(argv[2], argv[3], argv[4]);   /* v2.1 */
    if ((argc >= 2 && argc <= 4) && !_wcsicmp(argv[1], L"xhcimsi")) {   /* v1.15 / v1.4-beta-r3 */
        wchar_t letter = 0;
        int bot_only = 0;
        for (int a = 2; a < argc; a++) {
            if (!_wcsicmp(argv[a], L"--bot-only")) bot_only = 1;
            else if (argv[a][0] && !argv[a][1]) letter = argv[a][0];
        }
        return xhcimsi(letter, bot_only);
    }
    if (argc == 3 && !_wcsicmp(argv[1], L"usb2lpm")) return usb2lpm(argv[2][0]);   /* v1.15 */
    if (argc == 3 && !_wcsicmp(argv[1], L"filterwim")) return filterwim(argv[2][0]);   /* v1.16 */
    if (argc == 3 && !_wcsicmp(argv[1], L"checkcks")) return checkcks(argv[2][0]);   /* v1.4-PRE1-rev1 */
    if ((argc == 3 || argc == 4) && !_wcsicmp(argv[1], L"usbbot")) return usbbot_offline(argv[2], argc == 4 ? argv[3][0] : 0);   /* v1.4-PRE1.2 */
    if (argc == 2 && !_wcsicmp(argv[1], L"shutdown")) return do_shutdown();   /* v1.4-PRE1-rev1 */
    if (argc == 3 && !_wcsicmp(argv[1], L"addcert")) return addcert(argv[2]);   /* v2.0 */
    if (argc == 4 && !_wcsicmp(argv[1], L"nvmeinit")) return nvmeinit(argv[2], argv[3]);   /* v2.0 */
    if (argc == 2 && !_wcsicmp(argv[1], L"checkts")) return is_testsigning_on() ? 0 : 577;   /* r6.2.25: instant testsigning gate */
    if (argc == 3 && !_wcsicmp(argv[1], L"switchstick")) return switchstick(argv[2][0]);   /* r6.2.25: UAS installer stick -> BOT */
    if (argc == 2 && !_wcsicmp(argv[1], L"hidetestmode")) return hidetestmode();   /* v1.8 */
    if (argc == 4 && !_wcsicmp(argv[1], L"patchmui")) return patchmui(argv[2], argv[3]);   /* v1.9 */
    if (argc == 3 && !_wcsicmp(argv[1], L"stickdisk")) {   /* r6.2.23: resolve PhysicalDrive number without starting vds.exe */
        wchar_t vol[16]; swprintf(vol, 16, L"\\\\.\\%lc:", towupper(argv[2][0]));
        long n = disk_number(vol);
        if (n < 0) return 1;
        wprintf(L"%ld\n", n);
        return 0;
    }
    if (argc == 2 && !_wcsicmp(argv[1], L"usbreset")) return usbreset();
    if (argc == 3 && !_wcsicmp(argv[1], L"keepawake")) {   /* v1.7 */
        wchar_t *e = NULL; long n = wcstol(argv[2], &e, 10);
        if (!e || *e || n < 0) { fwprintf(stderr, L"pswsvc keepawake: <disk> must be a disk number\n"); return 87; }
        return keepawake(n);
    }
    if ((argc == 2 || argc == 3) && !_wcsicmp(argv[1], L"spawnreboot")) {   /* r6.2.25: truly detached reboot process (0 inherited handles -> RunSynchronous never deadlocks) */
        wchar_t self[MAX_PATH] = L"";
        if (!GetModuleFileNameW(NULL, self, MAX_PATH)) return 1;
        wchar_t cmd[MAX_PATH + 64];
        if (argc == 3 && argv[2][0]) swprintf(cmd, MAX_PATH + 64, L"\"%ls\" reboot %lc", self, towupper(argv[2][0]));
        else swprintf(cmd, MAX_PATH + 64, L"\"%ls\" reboot", self);
        STARTUPINFOW si; PROCESS_INFORMATION pi;
        ZeroMemory(&si, sizeof si); ZeroMemory(&pi, sizeof pi);
        si.cb = sizeof si;
        BOOL ok = CreateProcessW(self, cmd, NULL, NULL, FALSE,
                                 DETACHED_PROCESS | CREATE_NEW_PROCESS_GROUP | CREATE_NO_WINDOW,
                                 NULL, L"X:\\", &si, &pi);
        if (ok) { CloseHandle(pi.hThread); CloseHandle(pi.hProcess); }
        wprintf(L"pswsvc spawnreboot: %ls (err=%lu)\n", ok ? L"ok" : L"FAILED", ok ? 0UL : GetLastError());
        return ok ? 0 : 1;
    }
    if ((argc == 2 || argc == 3) && !_wcsicmp(argv[1], L"reboot")) {   /* v1.4-beta-r2: persistent psw-reboot.log + SetupHost kill + flush stick only + direct NtShutdownSystem(Reboot) */
        wchar_t drv = (argc == 3 && argv[2][0]) ? towupper(argv[2][0]) : 0;
        wchar_t rlog_path[MAX_PATH] = L"X:\\PSW\\psw-reboot.log";
        {
            FILE *rdf = _wfopen(L"X:\\PSW\\run-dir.txt", L"rb");
            if (rdf) {
                char line[MAX_PATH] = "";
                if (fgets(line, MAX_PATH, rdf)) {
                    size_t l = strlen(line);
                    while (l > 0 && (line[l - 1] == '\r' || line[l - 1] == '\n' || line[l - 1] == ' ')) line[--l] = 0;
                    if (line[0]) {
                        wchar_t wd[MAX_PATH] = L"";
                        MultiByteToWideChar(CP_ACP, 0, line, -1, wd, MAX_PATH);
                        if (wd[0]) swprintf(rlog_path, MAX_PATH, L"%ls\\psw-reboot.log", wd);
                    }
                }
                fclose(rdf);
            }
        }
        FILE *rf = _wfopen(rlog_path, L"a");
        if (!rf) rf = _wfopen(L"X:\\PSW\\psw-reboot.log", L"a");
        reboot_log(rf, L"reboot helper start drv=%lc", drv ? drv : L'-');

        SetConsoleCtrlHandler(reboot_ctrl_ignore, TRUE);
        SetProcessShutdownParameters(0x100, SHUTDOWN_NORETRY);
        HANDLE tok = NULL;
        DWORD priv_err = 0;
        if (OpenProcessToken(GetCurrentProcess(), TOKEN_ADJUST_PRIVILEGES | TOKEN_QUERY, &tok)) {
            TOKEN_PRIVILEGES tp; ZeroMemory(&tp, sizeof tp);
            if (LookupPrivilegeValueW(NULL, SE_SHUTDOWN_NAME, &tp.Privileges[0].Luid)) {
                tp.PrivilegeCount = 1;
                tp.Privileges[0].Attributes = SE_PRIVILEGE_ENABLED;
                AdjustTokenPrivileges(tok, FALSE, &tp, 0, NULL, NULL);
                priv_err = GetLastError();
            } else priv_err = GetLastError();
            CloseHandle(tok);
        } else priv_err = GetLastError();
        reboot_log(rf, L"SeShutdownPrivilege err=%lu", priv_err);

        Sleep(1000);   /* allow psw-drivers.cmd (RunSynchronous) to flush logs and exit cleanly */
        kill_winpe_setup_procs(rf);
        if (drv) flush_volume_letter(drv);
        reboot_log(rf, L"calling NtShutdownSystem(ShutdownReboot) directly");
        if (rf) { fclose(rf); rf = NULL; }
        if (drv) flush_volume_letter(drv);

        typedef LONG (NTAPI *PFN_NtShutdownSystem)(ULONG Action);
        HMODULE ntdll = GetModuleHandleW(L"ntdll.dll");
        PFN_NtShutdownSystem fn = ntdll ? (PFN_NtShutdownSystem)GetProcAddress(ntdll, "NtShutdownSystem") : NULL;
        LONG st = fn ? fn(1 /* ShutdownReboot */) : -1;

        rf = _wfopen(rlog_path, L"a");
        reboot_log(rf, L"NtShutdownSystem(Reboot) returned 0x%08lX -> running Win32 fallbacks", (unsigned long)st);
        if (rf) { fclose(rf); rf = NULL; }
        if (drv) flush_volume_letter(drv);

        BOOL ok = InitiateSystemShutdownExW(NULL, NULL, 0, TRUE, TRUE, 0);
        if (!ok) ok = ExitWindowsEx(EWX_REBOOT | EWX_FORCE | EWX_FORCEIFHUNG, 0);
        if (!ok) {
            wchar_t wpe[] = L"X:\\Windows\\System32\\wpeutil.exe reboot";
            STARTUPINFOW si; PROCESS_INFORMATION pi;
            ZeroMemory(&si, sizeof si); ZeroMemory(&pi, sizeof pi);
            si.cb = sizeof si;
            if (CreateProcessW(L"X:\\Windows\\System32\\wpeutil.exe", wpe, NULL, NULL, FALSE,
                               DETACHED_PROCESS | CREATE_NEW_PROCESS_GROUP | CREATE_NO_WINDOW,
                               NULL, L"X:\\", &si, &pi)) {
                CloseHandle(pi.hThread); CloseHandle(pi.hProcess);
                ok = TRUE;
            }
        }
        Sleep(2000);
        if (fn) fn(1 /* ShutdownReboot */);
        return ok ? 0 : 1;
    }
    if (argc == 3 && !_wcsicmp(argv[1], L"usbwatch")) {   /* v1.12 */
        wchar_t *e = NULL; long n = wcstol(argv[2], &e, 10);
        if (!e || *e) n = -1;
        return usbwatch(n);
    }
    if (argc == 3 && !_wcsicmp(argv[1], L"usbcycle")) {   /* v1.5 */
        wchar_t *e = NULL; long n = wcstol(argv[2], &e, 10);
        if (!e || *e || n < 0) { fwprintf(stderr, L"pswsvc usbcycle: <stick> must be a disk number\n"); return 87; }
        return usbcycle(n);
    }
    if (argc == 4 && !_wcsicmp(argv[1], L"diskcheck")) {   /* v1.4 */
        wchar_t path[64]; swprintf(path, 64, L"\\\\.\\PhysicalDrive%ls", argv[2]);
        HANDLE h = CreateFileW(path, GENERIC_READ, FILE_SHARE_READ | FILE_SHARE_WRITE, NULL, OPEN_EXISTING, 0, NULL);   /* read access for GET_LENGTH_INFO; no data is read */
        if (h == INVALID_HANDLE_VALUE) h = CreateFileW(path, 0, FILE_SHARE_READ | FILE_SHARE_WRITE, NULL, OPEN_EXISTING, 0, NULL);
        if (h == INVALID_HANDLE_VALUE) { wprintf(L"pswsvc diskcheck: %ls open error %lu\n", path, GetLastError()); return 2; }
        STORAGE_PROPERTY_QUERY q; ZeroMemory(&q, sizeof q); q.PropertyId = StorageDeviceProperty; q.QueryType = PropertyStandardQuery;
        BYTE buf[1024]; DWORD n = 0; char model[300] = ""; int nvme = 1;   /* v1.10: unknown bus = refused like the internal disk */
        if (DeviceIoControl(h, IOCTL_STORAGE_QUERY_PROPERTY, &q, sizeof q, buf, sizeof buf, &n, NULL) && n >= sizeof(STORAGE_DEVICE_DESCRIPTOR)) {
            STORAGE_DEVICE_DESCRIPTOR *d = (STORAGE_DEVICE_DESCRIPTOR *)buf;
            nvme = d->BusType == BusTypeNvme;   /* v1.10: the internal M.2 is the only NVMe-bus disk (USB NVMe reports BusTypeUsb), any vendor */
            if (d->VendorIdOffset && d->VendorIdOffset < n) { strncat(model, (char *)buf + d->VendorIdOffset, 120); strcat(model, " "); }
            if (d->ProductIdOffset && d->ProductIdOffset < n) strncat(model, (char *)buf + d->ProductIdOffset, 120);
        }
        GET_LENGTH_INFORMATION li; ZeroMemory(&li, sizeof li);
        BOOL lok = DeviceIoControl(h, IOCTL_DISK_GET_LENGTH_INFO, NULL, 0, &li, sizeof li, &n, NULL);
        CloseHandle(h);
        char want[200]; WideCharToMultiByte(CP_ACP, 0, argv[3], -1, want, sizeof want, NULL, NULL);
        char um[300], uw[200]; strcpy(um, model); strcpy(uw, want); CharUpperA(um); CharUpperA(uw);
        int has = strstr(um, uw) != NULL, sd = nvme || strstr(um, "SANDISK") || strstr(um, "OPTIMUS");
        unsigned long long sz = lok ? (unsigned long long)li.Length.QuadPart : 0;
        int ok = has && !sd && sz > 0;
        wprintf(L"pswsvc diskcheck: disk %ls model '%hs' size %llu -> %s\n", argv[2], model, sz, ok ? "OK" : "REFUSED");
        return ok ? 0 : 1;
    }
    if (argc == 3 && !_wcsicmp(argv[1], L"stop")) {   /* v1.3 */
        SC_HANDLE m = OpenSCManagerW(NULL, NULL, SC_MANAGER_CONNECT);
        SC_HANDLE s = m ? OpenServiceW(m, argv[2], SERVICE_STOP | SERVICE_QUERY_STATUS) : NULL;
        if (!s) { DWORD e = GetLastError(); wprintf(L"pswsvc: stop %ls: open error %lu\n", argv[2], e); if (m) CloseServiceHandle(m); return (int)e; }
        SERVICE_STATUS st = {0}; DWORD rc = 0;
        if (!ControlService(s, SERVICE_CONTROL_STOP, &st)) { rc = GetLastError(); if (rc == ERROR_SERVICE_NOT_ACTIVE) rc = 0; }
        for (int i = 0; i < 40 && QueryServiceStatus(s, &st) && st.dwCurrentState != SERVICE_STOPPED; i++) Sleep(250);
        wprintf(L"pswsvc: stop %ls: %s (error %lu, state %lu)\n", argv[2], rc ? "FAILED" : "ok", rc, st.dwCurrentState);
        CloseServiceHandle(s); CloseServiceHandle(m); return (int)rc;
    }
    if (argc != 4 || _wcsicmp(argv[1], L"start")) { fwprintf(stderr, L"usage: pswsvc start <name> <path.sys> | pswsvc usbreset | pswsvc usbcycle <stick> | pswsvc keepawake <disk> | pswsvc stop <name> | pswsvc diskcheck <n> <text> | pswsvc hidetestmode | pswsvc patchmui <in> <out>\n"); return 87; }
    SC_HANDLE scm = OpenSCManagerW(NULL, NULL, SC_MANAGER_ALL_ACCESS);
    if (!scm) { DWORD e = GetLastError(); wprintf(L"pswsvc: OpenSCManager error %lu\n", e); return (int)e; }
    SC_HANDLE s = CreateServiceW(scm, argv[2], argv[2], SERVICE_ALL_ACCESS, SERVICE_KERNEL_DRIVER, SERVICE_DEMAND_START,
                                 SERVICE_ERROR_NORMAL, argv[3], NULL, NULL, NULL, NULL, NULL);
    if (!s && GetLastError() == ERROR_SERVICE_EXISTS) {
        s = OpenServiceW(scm, argv[2], SERVICE_ALL_ACCESS);
        if (s && !ChangeServiceConfigW(s, SERVICE_KERNEL_DRIVER, SERVICE_DEMAND_START, SERVICE_ERROR_NORMAL, argv[3],
                                       NULL, NULL, NULL, NULL, NULL, NULL))
            wprintf(L"pswsvc: ChangeServiceConfig error %lu (continuing)\n", GetLastError());
    }
    if (!s) { DWORD e = GetLastError(); wprintf(L"pswsvc: create/open %ls error %lu\n", argv[2], e); CloseServiceHandle(scm); return (int)e; }
    DWORD rc = 0;
    if (!StartServiceW(s, 0, NULL)) { rc = GetLastError(); if (rc == ERROR_SERVICE_ALREADY_RUNNING) rc = 0; }
    SERVICE_STATUS st = {0};
    QueryServiceStatus(s, &st);
    wprintf(L"pswsvc: %ls start %s (error %lu, state %lu)\n", argv[2], rc ? "FAILED" : "ok", rc, st.dwCurrentState);
    CloseServiceHandle(s); CloseServiceHandle(scm);
    return (int)rc;
}
