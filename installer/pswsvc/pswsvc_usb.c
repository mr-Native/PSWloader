/* SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0 */
#include "pswsvc_common.h"

/* r6.2.23: walk up from disk devnode to the actual USB\VID_ device (skipping composite &MI_xx interface nodes) */
int find_usb_devnode(DEVINST disk, DEVINST *out_dev, wchar_t *id, size_t cap)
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
static ULONG resolve_usb_port_num(DEVINST usb_dev)
{
    ULONG port = 0, len = sizeof port;
    if (CM_Get_DevNode_Registry_PropertyW(usb_dev, CM_DRP_ADDRESS, NULL, &port, &len, 0) == CR_SUCCESS && port > 0) {
        return port;
    }
    wchar_t loc[256] = L""; len = sizeof loc;
    if (CM_Get_DevNode_Registry_PropertyW(usb_dev, CM_DRP_LOCATION_INFORMATION, NULL, loc, &len, 0) == CR_SUCCESS && loc[0]) {
        const wchar_t *p = wcsstr(loc, L"Port_#");
        if (p) {
            unsigned long v = wcstoul(p + 6, NULL, 10);
            if (v > 0 && v <= 64) return (ULONG)v;
        }
    }
    wchar_t id[512] = L"";
    if (CM_Get_Device_IDW(usb_dev, id, 512, 0) == CR_SUCCESS && id[0]) {
        const wchar_t *amp = wcsrchr(id, L'&');
        if (amp && amp[1] >= L'0' && amp[1] <= L'9') {
            wchar_t *end = NULL;
            unsigned long v = wcstoul(amp + 1, &end, 10);
            if (end && *end == 0 && v > 0 && v <= 64) return (ULONG)v;
        }
    }
    return 0;
}

static int cycle_usb_port_on_hub(DEVINST hub, const wchar_t *hubid, ULONG port)
{
    if (!hubid || !hubid[0] || !port) return -3;
    wchar_t list[2048] = L"";
    if (CM_Get_Device_Interface_ListW((LPGUID)&PswHubIf, (DEVINSTID_W)hubid, list, 2048, CM_GET_DEVICE_INTERFACE_LIST_PRESENT) != CR_SUCCESS || !list[0]) return -5;
    HANDLE h = CreateFileW(list, GENERIC_WRITE, FILE_SHARE_WRITE, NULL, OPEN_EXISTING, 0, NULL);
    if (h == INVALID_HANDLE_VALUE) return -6;
    PSW_USB_CYCLE_PORT_PARAMS cp = { port, 0 }; DWORD n = 0;
    BOOL ok = DeviceIoControl(h, PSW_IOCTL_USB_HUB_CYCLE_PORT, &cp, sizeof cp, &cp, sizeof cp, &n, NULL);
    DWORD err = ok ? 0 : GetLastError();
    CloseHandle(h);
    wprintf(L"pswsvc usbreset:   cycle port %lu on %ls: %s (error %lu)\n", port, hubid, ok ? "ok" : "failed", err); fflush(stdout);
    if (ok && hub) (void)CM_Reenumerate_DevNode(hub, CM_REENUMERATE_RETRY_INSTALLATION);
    return ok ? 0 : -7;
}

int cycle_usb_port_dev(DEVINST usb_dev)
{
    ULONG port = resolve_usb_port_num(usb_dev);
    if (!port) return -3;
    DEVINST hub = 0; wchar_t hubid[512] = L"";
    if (CM_Get_Parent(&hub, usb_dev, 0) != CR_SUCCESS || CM_Get_Device_IDW(hub, hubid, 512, 0) != CR_SUCCESS) return -4;
    return cycle_usb_port_on_hub(hub, hubid, port);
}

/* v1.2: walk up from the disk devnode to the USB device, then cycle that device's port on its parent hub */
int cycle_usb_port(DEVINST disk)
{
    DEVINST cur = 0; wchar_t id[512];
    if (find_usb_devnode(disk, &cur, id, 512) != 0) return -2;
    return cycle_usb_port_dev(cur);
}

/* GUID_DEVINTERFACE_DISK {53F56307-B6BF-11D0-94F2-00A0C91EFB8B} */

ULONGLONG disk_len(const wchar_t *path, STORAGE_BUS_TYPE *bus, BOOLEAN *removable)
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
int is_usb_disk(DEVINST devInst, STORAGE_BUS_TYPE bus)
{
    if (bus == BusTypeUsb) return 1;
    DEVINST udev = 0; wchar_t uid[512] = L"";
    return find_usb_devnode(devInst, &udev, uid, 512) == 0;
}

/* v1.5 */
long disk_number(const wchar_t *path)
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
int set_noidle(DEVINST disk)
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
int switch_uas_to_bot(DEVINST disk)
{
    /* v1.4: if the disk itself is already enumerated under USBSTOR\ (either native USBSTOR.SYS or
     * UASPStor\ImagePath -> pswbot.sys), it is ALREADY running Bulk-Only Transport. Never disable/
     * re-enable or cycle its USB parent devnode! */
    wchar_t disk_id[512] = L"";
    if (CM_Get_Device_IDW(disk, disk_id, 512, 0) == CR_SUCCESS &&
        psw_is_usbstor_id_w(disk_id)) {
        return 0;
    }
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

void flush_volume_letter(wchar_t letter)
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

long volume_disk(wchar_t v)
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

int usb_port_speed(HANDLE hub, ULONG port, int exSpeed, int *v2ok)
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

int msi_count(DEVINST d)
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
int xhcimsi(wchar_t letter, int bot_only)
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
int usb2lpm(wchar_t letter)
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
void ensure_winpe_uasp_fallback_bot(void)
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
int switchstick(wchar_t letter)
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
        wchar_t sdisk_id[512] = L"";
        int already_usbstor = (CM_Get_Device_IDW(stick_disk, sdisk_id, 512, 0) == CR_SUCCESS &&
                               psw_is_usbstor_id_w(sdisk_id));
        DEVINST cur = stick_disk, parent = 0;
        for (int depth = 0; !already_usbstor && depth < 8; depth++) {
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

int usbcycle(long stick)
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
static int is_card_reader(const wchar_t *id) { return psw_is_card_reader_w(id); }

/* r6.2.25: detect when Windows Setup has entered the file-copy phase so usbwatch NEVER port-cycles a disk mid-install */
int is_setup_copying(void)
{
    for (wchar_t d = L'C'; d <= L'Z'; d++) {
        if (d == L'X') continue;
        wchar_t bt[32];
        swprintf(bt, 32, L"%lc:\\$WINDOWS.~BT", d);
        if (GetFileAttributesW(bt) != INVALID_FILE_ATTRIBUTES) return 1;
    }
    return 0;
}

/* v1.4: detect when Windows Setup has been released to the user (or SetupPrep/SetupHost is running).
 * Once Setup is live, usbwatch may ONLY disable USB idle power-down (registry write) and must NEVER
 * disable/re-enable or port-cycle a USB disk, which yanks the target SSD out from under SetupHost.exe! */
int is_setup_active(void)
{
    if (is_setup_copying()) return 1;
    if (GetFileAttributesW(L"X:\\PSW\\setup-launched.flag") != INVALID_FILE_ATTRIBUTES) return 1;
    HANDLE snap = CreateToolhelp32Snapshot(TH32CS_SNAPPROCESS, 0);
    if (snap != INVALID_HANDLE_VALUE) {
        PROCESSENTRY32W pe; ZeroMemory(&pe, sizeof pe); pe.dwSize = sizeof pe;
        if (Process32FirstW(snap, &pe)) {
            do {
                if (!_wcsicmp(pe.szExeFile, L"SetupHost.exe") || !_wcsicmp(pe.szExeFile, L"SetupPrep.exe")) {
                    CloseHandle(snap);
                    return 1;
                }
            } while (Process32NextW(snap, &pe));
        }
        CloseHandle(snap);
    }
    return 0;
}

/* v1.4: prepare late-plugged target USB disks cleanly BEFORE Windows Setup launches (called from :wait_target).
 * Sets idle power-down off on every non-stick USB disk; only switches/cycles if a disk is genuinely on native UASPStor
 * (not already USBSTOR\ / pswbot.sys), avoiding unnecessary port cycles on working BOT bridges. */
int prepusb(long stick)
{
    HDEVINFO set = SetupDiGetClassDevsW(&PswDiskIf, NULL, NULL, DIGCF_PRESENT | DIGCF_DEVICEINTERFACE);
    if (set == INVALID_HANDLE_VALUE) { wprintf(L"pswsvc prepusb: SetupDiGetClassDevs error %lu\n", GetLastError()); return (int)GetLastError(); }
    SP_DEVICE_INTERFACE_DATA ifd; ZeroMemory(&ifd, sizeof ifd); ifd.cbSize = sizeof ifd;
    int prepped = 0, cycled = 0; wchar_t cids[16][512];
    for (DWORD i = 0; SetupDiEnumDeviceInterfaces(set, NULL, &PswDiskIf, i, &ifd); i++) {
        BYTE dbuf[2048]; SP_DEVICE_INTERFACE_DETAIL_DATA_W *det = (SP_DEVICE_INTERFACE_DETAIL_DATA_W *)dbuf; det->cbSize = sizeof *det;
        SP_DEVINFO_DATA dev; ZeroMemory(&dev, sizeof dev); dev.cbSize = sizeof dev;
        if (!SetupDiGetDeviceInterfaceDetailW(set, &ifd, det, sizeof dbuf, NULL, &dev)) continue;
        STORAGE_BUS_TYPE bus; BOOLEAN rem; ULONGLONG len = disk_len(det->DevicePath, &bus, &rem);
        long num = disk_number(det->DevicePath);
        wchar_t id[512] = L""; SetupDiGetDeviceInstanceIdW(set, &dev, id, 512, NULL);
        if (!is_usb_disk(dev.DevInst, bus) || len == 0 || num < 0) continue;
        (void)set_noidle(dev.DevInst);
        if (num == stick) continue;
        prepped++;
        wprintf(L"pswsvc prepusb: disk %ld %ls size %llu - idle power-down off\n", num, id, len); fflush(stdout);
        ensure_winpe_uasp_fallback_bot();
        int b = switch_uas_to_bot(dev.DevInst);
        if (b == 1) {
            Sleep(1000);
            DEVINST udev = 0; wchar_t uid[512] = L"";
            int has_uid = (find_usb_devnode(dev.DevInst, &udev, uid, 512) == 0);
            int r = has_uid ? cycle_usb_port_dev(udev) : cycle_usb_port(dev.DevInst);
            wprintf(L"pswsvc prepusb:   switched native UAS -> USBSTOR (BOT), cycle=%d\n", r); fflush(stdout);
            if (has_uid && cycled < 16) lstrcpynW(cids[cycled], uid, 512);
            cycled++;
        }
    }
    SetupDiDestroyDeviceInfoList(set);
    if (cycled) {
        Sleep(3000);
        for (int s = 3; s < 45; s++) {
            if (count_cycled_ready(cids, cycled < 16 ? cycled : 16) >= cycled) break;
            Sleep(1000);
        }
    }
    wprintf(L"pswsvc prepusb: %d target USB disk(s) prepared (%d switched/cycled)\n", prepped, cycled); fflush(stdout);
    return 0;
}

/* v1.12 / r6.2.25 / v1.4: USB disks that appear after the start get idle power-down off; NEVER switches or
 * port-cycles a disk while Windows Setup is active (prevents yanking the target SSD mid-install). */
int usbwatch(long stick)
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
                if (round == 0) continue;   /* there at the start: usbcycle/prepusb handled it */
                if (num == stick || is_noidle_set(dev.DevInst)) continue;   /* r6.2.23: never double-touch a disk already handled */
                wprintf(L"pswsvc usbwatch: new USB disk %ld %ls size %llu - idle power-down off\n", num, id, len); fflush(stdout);
                (void)set_noidle(dev.DevInst);
                if (is_setup_active()) {
                    wprintf(L"pswsvc usbwatch:   Windows Setup active - skipping BOT switch/port cycle to protect install\n"); fflush(stdout);
                    continue;
                }
                DEVINST udev = 0; wchar_t uid[512] = L"";
                int has_uid = (find_usb_devnode(dev.DevInst, &udev, uid, 512) == 0);
                /* v1.4-PRE1.4: switch pre-Setup late-appearing native UAS disks to safe BOT (pswbot.sys). */
                ensure_winpe_uasp_fallback_bot();
                int b = switch_uas_to_bot(dev.DevInst);
                if (b == 1) { wprintf(L"pswsvc usbwatch:   switched UAS -> USBSTOR (BOT)\n"); fflush(stdout); Sleep(1000); }
                if (b == 1 && !is_setup_active()) {
                    int r = has_uid ? cycle_usb_port_dev(udev) : cycle_usb_port(dev.DevInst);
                    wprintf(L"pswsvc usbwatch:   %ls\n", r ? L"port cycle not possible" : L"cycled"); fflush(stdout);
                }
            }
            SetupDiDestroyDeviceInfoList(set);
        }
        Sleep(10000);   /* r6.2.24: calm WinPE disk enumeration polling during Setup */
    }
    return 0;
}

static int multisz_has_ci(const wchar_t *msz, const wchar_t *needle)
{
    if (!msz || !needle) return 0;
    wchar_t nu[128]; lstrcpynW(nu, needle, 128); CharUpperW(nu);
    for (const wchar_t *p = msz; *p; p += wcslen(p) + 1) {
        wchar_t pu[512]; lstrcpynW(pu, p, 512); CharUpperW(pu);
        if (wcsstr(pu, nu)) return 1;
    }
    return 0;
}

static int find_root_hub_port(DEVINST start, wchar_t *out_hub_id, size_t cap, ULONG *out_port)
{
    DEVINST cur = start;
    out_hub_id[0] = 0; *out_port = 0;
    for (int depth = 0; depth < 12; depth++) {
        DEVINST par = 0; wchar_t pid[512] = L"";
        if (CM_Get_Parent(&par, cur, 0) != CR_SUCCESS) break;
        if (CM_Get_Device_IDW(par, pid, 512, 0) == CR_SUCCESS && !_wcsnicmp(pid, L"USB\\ROOT_HUB", 12)) {
            ULONG p = resolve_usb_port_num(cur);
            if (p > 0) {
                lstrcpynW(out_hub_id, pid, (int)cap);
                *out_port = p;
                return 0;
            }
            return -1;
        }
        cur = par;
    }
    return -1;
}

static int is_port_excluded_for_stick(const wchar_t *hub_id, ULONG port, ULONG nports, const wchar_t *stick_hub, ULONG stick_port) { return psw_is_port_excluded(hub_id, port, nports, stick_hub, stick_port); }

int counttargets(wchar_t stick_letter)
{
    stick_letter = towupper(stick_letter);
    long stick_disk = (stick_letter >= L'C' && stick_letter <= L'Z' && stick_letter != L'X') ? volume_disk(stick_letter) : -1;
    int count = 0;
    long seen[32]; int nseen = 0;
    HDEVINFO set = SetupDiGetClassDevsW(&PswDiskIf, NULL, NULL, DIGCF_PRESENT | DIGCF_DEVICEINTERFACE);
    if (set != INVALID_HANDLE_VALUE) {
        SP_DEVICE_INTERFACE_DATA ifd; ZeroMemory(&ifd, sizeof ifd); ifd.cbSize = sizeof ifd;
        for (DWORD i = 0; SetupDiEnumDeviceInterfaces(set, NULL, &PswDiskIf, i, &ifd); i++) {
            BYTE dbuf[2048]; SP_DEVICE_INTERFACE_DETAIL_DATA_W *det = (SP_DEVICE_INTERFACE_DETAIL_DATA_W *)dbuf; det->cbSize = sizeof *det;
            SP_DEVINFO_DATA dev; ZeroMemory(&dev, sizeof dev); dev.cbSize = sizeof dev;
            if (!SetupDiGetDeviceInterfaceDetailW(set, &ifd, det, sizeof dbuf, NULL, &dev)) continue;
            STORAGE_BUS_TYPE bus = BusTypeUnknown; BOOLEAN rem = FALSE;
            ULONGLONG len = disk_len(det->DevicePath, &bus, &rem);
            if (len < 1024ULL * 1024 * 1024) continue;
            long dnum = disk_number(det->DevicePath);
            if (dnum < 0 || dnum == stick_disk) continue;
            int dup = 0;
            for (int k = 0; k < nseen; k++) if (seen[k] == dnum) { dup = 1; break; }
            if (dup) continue;
            if (nseen < 32) seen[nseen++] = dnum;
            count++;
        }
        SetupDiDestroyDeviceInfoList(set);
    }
    if (count > 99) count = 99;
    wprintf(L"%d\n", count);
    return count;
}

int usbreset(int deep, wchar_t stick_letter)
{
    HDEVINFO set = SetupDiGetClassDevsW(&PswDiskIf, NULL, NULL, DIGCF_PRESENT | DIGCF_DEVICEINTERFACE);
    if (set == INVALID_HANDLE_VALUE) { wprintf(L"pswsvc usbreset: SetupDiGetClassDevs error %lu\n", GetLastError()); return (int)GetLastError(); }
    SP_DEVICE_INTERFACE_DATA ifd; ZeroMemory(&ifd, sizeof ifd); ifd.cbSize = sizeof ifd;
    int restarted = 0;
    wchar_t good_usb[32][512]; int n_good = 0;
    long stick_disk = (stick_letter >= L'C' && stick_letter <= L'Z' && stick_letter != L'X') ? volume_disk(towupper(stick_letter)) : -1;
    wchar_t stick_hub[512] = L""; ULONG stick_port = 0;

    for (DWORD i = 0; SetupDiEnumDeviceInterfaces(set, NULL, &PswDiskIf, i, &ifd); i++) {
        BYTE dbuf[2048]; SP_DEVICE_INTERFACE_DETAIL_DATA_W *det = (SP_DEVICE_INTERFACE_DETAIL_DATA_W *)dbuf; det->cbSize = sizeof *det;
        SP_DEVINFO_DATA dev; ZeroMemory(&dev, sizeof dev); dev.cbSize = sizeof dev;
        if (!SetupDiGetDeviceInterfaceDetailW(set, &ifd, det, sizeof dbuf, NULL, &dev)) continue;
        STORAGE_BUS_TYPE bus; BOOLEAN rem; ULONGLONG len = disk_len(det->DevicePath, &bus, &rem);
        long dnum = disk_number(det->DevicePath);
        wchar_t id[512] = L""; SetupDiGetDeviceInstanceIdW(set, &dev, id, 512, NULL);
        wprintf(L"pswsvc usbreset: %ls bus %d removable %d size %llu\n", id, (int)bus, (int)rem, len);
        if (stick_disk >= 0 && dnum == stick_disk && is_usb_disk(dev.DevInst, bus)) {
            (void)find_root_hub_port(dev.DevInst, stick_hub, 512, &stick_port);
        }
        if (is_usb_disk(dev.DevInst, bus) && len > 0) {
            DEVINST udev = 0; wchar_t uid[512] = L"";
            if (find_usb_devnode(dev.DevInst, &udev, uid, 512) == 0 && uid[0] && n_good < 32) {
                lstrcpynW(good_usb[n_good++], uid, 512);
            }
            continue;
        }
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

    /* v1.4: recover stuck USB mass-storage / UAS bridges AND failed USB enumeration nodes
     * (e.g. USB\VID_0000&PID_0002 / DEVICE_DESCRIPTOR_FAILURE / CM_PROB != 0) without a working disk. */
    HDEVINFO uset = SetupDiGetClassDevsW(NULL, L"USB", NULL, DIGCF_PRESENT | DIGCF_ALLCLASSES);
    int stuck_cycled = 0;
    wchar_t cycled_rh[16][512]; ULONG cycled_port[16]; int n_cycled_ports = 0;
    if (uset != INVALID_HANDLE_VALUE) {
        SP_DEVINFO_DATA udev; ZeroMemory(&udev, sizeof udev); udev.cbSize = sizeof udev;
        for (DWORD i = 0; SetupDiEnumDeviceInfo(uset, i, &udev); i++) {
            wchar_t id[512] = L"", svc[128] = L"", comp[1024] = L"", hwid[1024] = L"";
            if (!SetupDiGetDeviceInstanceIdW(uset, &udev, id, 512, NULL)) continue;
            if (is_card_reader(id)) continue;
            ULONG sz = sizeof svc;
            (void)CM_Get_DevNode_Registry_PropertyW(udev.DevInst, CM_DRP_SERVICE, NULL, svc, &sz, 0);
            sz = sizeof comp;
            int has_comp = (CM_Get_DevNode_Registry_PropertyW(udev.DevInst, CM_DRP_COMPATIBLEIDS, NULL, comp, &sz, 0) == CR_SUCCESS);
            sz = sizeof hwid;
            int has_hwid = (CM_Get_DevNode_Registry_PropertyW(udev.DevInst, CM_DRP_HARDWAREID, NULL, hwid, &sz, 0) == CR_SUCCESS);
            ULONG st = 0, prob = 0;
            (void)CM_Get_DevNode_Status(&st, &prob, udev.DevInst, 0);

            int is_msc = (!_wcsicmp(svc, L"UASPStor") || !_wcsicmp(svc, L"USBSTOR") || (has_comp && multisz_has_ci(comp, L"USB\\Class_08")));
            int is_failed = (!_wcsnicmp(id, L"USB\\VID_0000&", 13) ||
                             (has_hwid && multisz_has_ci(hwid, L"FAILURE")) ||
                             (has_comp && multisz_has_ci(comp, L"FAILURE")) ||
                             (!_wcsnicmp(id, L"USB\\VID_", 8) && !wcsstr(id, L"&MI_") && prob != 0));
            if (!is_msc && !is_failed) continue;

            DEVINST root_u = 0; wchar_t ruid[512] = L"";
            if (find_usb_devnode(udev.DevInst, &root_u, ruid, 512) != 0) {
                root_u = udev.DevInst;
                lstrcpynW(ruid, id, 512);
            }
            int has_good = 0;
            for (int k = 0; k < n_good; k++) {
                if (!_wcsicmp(good_usb[k], ruid)) { has_good = 1; break; }
            }
            if (has_good) continue;

            wchar_t rh_id[512] = L""; ULONG rh_port = 0;
            if (find_root_hub_port(root_u, rh_id, 512, &rh_port) == 0 && stick_hub[0] &&
                is_port_excluded_for_stick(rh_id, rh_port, 4, stick_hub, stick_port)) {
                wprintf(L"pswsvc usbreset: skipping %ls (shares stick port %ls:%lu)\n", id, rh_id, rh_port);
                continue;
            }
            wprintf(L"pswsvc usbreset: %ls USB node %ls svc=%ls prob=%lu -> forcing BOT + port cycle\n",
                    is_failed ? L"failed" : L"stuck", id, svc[0] ? svc : L"-", prob); fflush(stdout);
            (void)set_noidle(udev.DevInst);
            ensure_winpe_uasp_fallback_bot();
            if (!_wcsicmp(svc, L"UASPStor")) {
                const wchar_t bot_svc[] = L"USBSTOR";
                (void)SetupDiSetDeviceRegistryPropertyW(uset, &udev, SPDRP_SERVICE, (const BYTE *)bot_svc, sizeof(bot_svc));
                Sleep(500);
            }
            int r = cycle_usb_port_dev(root_u);
            wprintf(L"pswsvc usbreset:   %ls bridge cycle: %ls (%d)\n", is_failed ? L"failed" : L"stuck", r ? L"failed" : L"ok", r); fflush(stdout);
            if (r == 0) {
                stuck_cycled++;
                if (rh_id[0] && rh_port && n_cycled_ports < 16) {
                    lstrcpynW(cycled_rh[n_cycled_ports], rh_id, 512);
                    cycled_port[n_cycled_ports] = rh_port;
                    n_cycled_ports++;
                }
            }
            restarted++;
        }
        SetupDiDestroyDeviceInfoList(uset);
    }

    /* v1.4 --deep: when no target drive was found at all, cycle every disconnected, failed, or non-HID/non-working
     * root-hub port except the install stick's port and its USB 2/3 companion port to wake stuck/off-the-bus SSD bridges. */
    if (deep) {
        wprintf(L"pswsvc usbreset: --deep scan (stick hub=%ls port=%lu)\n", stick_hub[0] ? stick_hub : L"-", stick_port); fflush(stdout);
        wchar_t good_rh[32][512]; ULONG good_rp[32]; int n_good_rp = 0;
        HDEVINFO pset = SetupDiGetClassDevsW(NULL, L"USB", NULL, DIGCF_PRESENT | DIGCF_ALLCLASSES);
        if (pset != INVALID_HANDLE_VALUE) {
            SP_DEVINFO_DATA pdev; ZeroMemory(&pdev, sizeof pdev); pdev.cbSize = sizeof pdev;
            for (DWORD i = 0; SetupDiEnumDeviceInfo(pset, i, &pdev) && n_good_rp < 32; i++) {
                wchar_t pid[512] = L"", psvc[128] = L"", pcls[128] = L"", pcomp[1024] = L"";
                if (!SetupDiGetDeviceInstanceIdW(pset, &pdev, pid, 512, NULL)) continue;
                if (_wcsnicmp(pid, L"USB\\VID_", 8) != 0) continue;
                ULONG psz = sizeof psvc;
                (void)CM_Get_DevNode_Registry_PropertyW(pdev.DevInst, CM_DRP_SERVICE, NULL, psvc, &psz, 0);
                psz = sizeof pcls;
                (void)CM_Get_DevNode_Registry_PropertyW(pdev.DevInst, CM_DRP_CLASS, NULL, pcls, &psz, 0);
                psz = sizeof pcomp;
                int has_pcomp = (CM_Get_DevNode_Registry_PropertyW(pdev.DevInst, CM_DRP_COMPATIBLEIDS, NULL, pcomp, &psz, 0) == CR_SUCCESS);
                ULONG pst = 0, pprob = 0;
                (void)CM_Get_DevNode_Status(&pst, &pprob, pdev.DevInst, 0);
                if (pprob != 0) continue;
                if (!_wcsicmp(psvc, L"UASPStor") || !_wcsicmp(psvc, L"USBSTOR") ||
                    (has_pcomp && multisz_has_ci(pcomp, L"USB\\Class_08"))) continue;
                DEVINST pru = 0; wchar_t pruid[512] = L"";
                if (find_usb_devnode(pdev.DevInst, &pru, pruid, 512) != 0) { pru = pdev.DevInst; lstrcpynW(pruid, pid, 512); }
                int is_good_disk = 0;
                for (int k = 0; k < n_good; k++) {
                    if (!_wcsicmp(good_usb[k], pruid)) { is_good_disk = 1; break; }
                }
                int is_good_periph = (!_wcsicmp(pcls, L"HIDClass") || !_wcsicmp(pcls, L"Keyboard") ||
                                      !_wcsicmp(pcls, L"Mouse") ||
                                      !_wcsicmp(psvc, L"usbccgp") || !_wcsicmp(psvc, L"usbhub") ||
                                      !_wcsicmp(psvc, L"usbhub3") || !_wcsicmp(psvc, L"hidusb"));
                if (!is_good_disk && !is_good_periph) continue;
                wchar_t prh[512] = L""; ULONG prp = 0;
                if (find_root_hub_port(pru, prh, 512, &prp) == 0 && prh[0] && prp) {
                    int dup = 0;
                    for (int k = 0; k < n_good_rp; k++) {
                        if (!_wcsicmp(good_rh[k], prh) && good_rp[k] == prp) { dup = 1; break; }
                    }
                    if (!dup) {
                        lstrcpynW(good_rh[n_good_rp], prh, 512);
                        good_rp[n_good_rp] = prp;
                        n_good_rp++;
                    }
                }
            }
            SetupDiDestroyDeviceInfoList(pset);
        }

        DEVINST deep_hubs[8]; int n_deep_hubs = 0;
        HDEVINFO hset = SetupDiGetClassDevsW(&PswHubIf, NULL, NULL, DIGCF_PRESENT | DIGCF_DEVICEINTERFACE);
        if (hset != INVALID_HANDLE_VALUE) {
            SP_DEVICE_INTERFACE_DATA hif; ZeroMemory(&hif, sizeof hif); hif.cbSize = sizeof hif;
            for (DWORD i = 0; SetupDiEnumDeviceInterfaces(hset, NULL, &PswHubIf, i, &hif); i++) {
                BYTE hbuf[2048]; SP_DEVICE_INTERFACE_DETAIL_DATA_W *hdet = (SP_DEVICE_INTERFACE_DETAIL_DATA_W *)hbuf; hdet->cbSize = sizeof *hdet;
                SP_DEVINFO_DATA hdev; ZeroMemory(&hdev, sizeof hdev); hdev.cbSize = sizeof hdev;
                if (!SetupDiGetDeviceInterfaceDetailW(hset, &hif, hdet, sizeof hbuf, NULL, &hdev)) continue;
                wchar_t hid[512] = L"";
                if (!SetupDiGetDeviceInstanceIdW(hset, &hdev, hid, 512, NULL)) continue;
                if (_wcsnicmp(hid, L"USB\\ROOT_HUB", 12) != 0) continue;   /* root hubs only */
                if (n_deep_hubs < 8) deep_hubs[n_deep_hubs++] = hdev.DevInst;
                HANDLE hh = CreateFileW(hdet->DevicePath, GENERIC_WRITE, FILE_SHARE_WRITE, NULL, OPEN_EXISTING, 0, NULL);
                if (hh == INVALID_HANDLE_VALUE) continue;
                USB_NODE_INFORMATION ni; ZeroMemory(&ni, sizeof ni); DWORD n = 0;
                ni.NodeType = UsbHub;
                if (!DeviceIoControl(hh, IOCTL_USB_GET_NODE_INFORMATION, &ni, sizeof ni, &ni, sizeof ni, &n, NULL)) {
                    CloseHandle(hh); continue;
                }
                ULONG nports = ni.u.HubInformation.HubDescriptor.bNumberOfPorts;
                int hub_cycled = 0;
                for (ULONG p = 1; p <= nports && p <= 32; p++) {
                    if (is_port_excluded_for_stick(hid, p, nports, stick_hub, stick_port)) continue;
                    int already = 0;
                    for (int k = 0; k < n_cycled_ports; k++) {
                        if (!_wcsicmp(cycled_rh[k], hid) && cycled_port[k] == p) { already = 1; break; }
                    }
                    if (already) continue;
                    BYTE cb[1024]; ZeroMemory(cb, sizeof cb);
                    USB_NODE_CONNECTION_INFORMATION_EX *ci = (USB_NODE_CONNECTION_INFORMATION_EX *)cb;
                    ci->ConnectionIndex = p;
                    if (!DeviceIoControl(hh, IOCTL_USB_GET_NODE_CONNECTION_INFORMATION_EX, cb, sizeof cb, cb, sizeof cb, &n, NULL)) continue;
                    int cs = (int)ci->ConnectionStatus;
                    USHORT vid = ci->DeviceDescriptor.idVendor;
                    USHORT pid = ci->DeviceDescriptor.idProduct;
                    if (cs == (int)DeviceConnected && vid != 0) {
                        int is_good_port = 0;
                        for (int k = 0; k < n_good_rp; k++) {
                            if (!_wcsicmp(good_rh[k], hid) && good_rp[k] == p) { is_good_port = 1; break; }
                        }
                        if (is_good_port) continue;   /* keep working HID/hub/working disk */
                    }
                    int should_cycle = (cs == (int)NoDeviceConnected ||
                                        cs == (int)DeviceConnected ||
                                        cs == (int)DeviceFailedEnumeration ||
                                        cs == (int)DeviceGeneralFailure ||
                                        cs == (int)DeviceCausedOvercurrent ||
                                        cs == (int)DeviceNotEnoughPower ||
                                        cs >= 9);
                    if (!should_cycle) continue;
                    PSW_USB_CYCLE_PORT_PARAMS cp = { p, 0 };
                    BOOL ok = DeviceIoControl(hh, PSW_IOCTL_USB_HUB_CYCLE_PORT, &cp, sizeof cp, &cp, sizeof cp, &n, NULL);
                    DWORD err = ok ? 0 : GetLastError();
                    wprintf(L"pswsvc usbreset:   --deep cycle %ls port %lu (status=%d vid=%04x pid=%04x): %ls (err=%lu)\n",
                            hid, p, cs, (unsigned)vid, (unsigned)pid, ok ? L"ok" : L"failed", err); fflush(stdout);
                    if (ok) { hub_cycled++; stuck_cycled++; restarted++; }
                }
                CloseHandle(hh);
                if (hub_cycled > 0) (void)CM_Reenumerate_DevNode(hdev.DevInst, CM_REENUMERATE_RETRY_INSTALLATION);
            }
            SetupDiDestroyDeviceInfoList(hset);
        }
        if (stuck_cycled > 0) {
            wprintf(L"pswsvc usbreset: waiting up to 15s for %d cycled bridge(s) to re-enumerate\n", stuck_cycled); fflush(stdout);
            for (int s = 1; s <= 15; s++) {
                Sleep(1000);
                if (count_present_usb_disks() > n_good) {
                    wprintf(L"pswsvc usbreset: target disk appeared after %ds\n", s); fflush(stdout);
                    break;
                }
                if (s == 4 || s == 9) {
                    for (int h = 0; h < n_deep_hubs; h++)
                        (void)CM_Reenumerate_DevNode(deep_hubs[h], CM_REENUMERATE_RETRY_INSTALLATION);
                }
            }
        }
    } else if (stuck_cycled > 0) {
        wprintf(L"pswsvc usbreset: waiting 6s for %d cycled bridge(s) to re-enumerate\n", stuck_cycled); fflush(stdout);
        Sleep(6000);
    }
    wprintf(L"pswsvc usbreset: %d disk(s) restarted\n", restarted);
    return 0;
}

/* v1.7 */
int keepawake(long disk)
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

