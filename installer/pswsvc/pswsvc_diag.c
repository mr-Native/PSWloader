/* SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0 */
#include "pswsvc_common.h"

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

int is_ps5_pro_hw(wchar_t *gpu_id_out, size_t gpu_cap)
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
                    if (!v2ok && *out_bcd >= 0x0300 && *out_speed < 3) *out_speed = 3;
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
        else if (sp > 0 && *out_bcd >= 0x0210) { lstrcpynW(port_key, L"usb20_back", (int)pkcap); lstrcpynW(port_label, L"USB Back (480M)", (int)plcap); }
        else              { lstrcpynW(port_key, L"usb_back", (int)pkcap);   lstrcpynW(port_label, L"USB Back", (int)plcap); }
    } else if (is_front) {
        if (sp >= 4)      { lstrcpynW(port_key, L"typec_front_10g", (int)pkcap); lstrcpynW(port_label, L"Type-C Front (10G)", (int)plcap); }
        else if (sp == 3) { lstrcpynW(port_key, L"typec_front_5g", (int)pkcap);  lstrcpynW(port_label, L"Type-C Front (5G)", (int)plcap); }
        else if (is_pro || *out_bcd >= 0x0210) { lstrcpynW(port_key, L"typec_front_20", (int)pkcap); lstrcpynW(port_label, L"Type-C / Front", (int)plcap); }
        else              { lstrcpynW(port_key, L"usb20_front", (int)pkcap);     lstrcpynW(port_label, L"USB 2.0 Front", (int)plcap); }
    } else {
        if (sp >= 4)      { lstrcpynW(port_key, L"usb32", (int)pkcap); lstrcpynW(port_label, L"USB 3.2 (10G)", (int)plcap); }
        else if (sp == 3) { lstrcpynW(port_key, L"usb30", (int)pkcap); lstrcpynW(port_label, L"USB 3.0 (5G)", (int)plcap); }
        else if (sp > 0)  { lstrcpynW(port_key, L"usb20", (int)pkcap); lstrcpynW(port_label, L"USB 2.0", (int)plcap); }
        else              { lstrcpynW(port_key, L"usb_generic", (int)pkcap); lstrcpynW(port_label, L"USB", (int)plcap); }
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

int probedrives(wchar_t stick_letter)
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

            /* Intelligent context evaluation (never raise red error solely for lower transfer rate) */
            int is_tgt = (wcscmp(it->role, L"target") == 0);
            if (usb && it->read_mbs >= 60.0) it->port_fast = 1;
            if (it->io_err != 0 || it->worst_ms >= 1500) {
                it->verdict_lvl = 2; wcscpy(it->verdict_code, L"io_stall");
            } else if (bus == BusTypeNvme) {
                if (it->read_mbs >= 300.0) { it->verdict_lvl = 0; wcscpy(it->verdict_code, L"nvme_ok"); }
                else { it->verdict_lvl = 1; wcscpy(it->verdict_code, L"nvme_slow"); }
            } else if (usb && it->port_fast) {
                if (it->is_hdd) {
                    it->verdict_lvl = 1; wcscpy(it->verdict_code, L"fast_port_hdd");
                } else if (it->read_mbs < 100.0 || (it->write_mbs > 0.0 && it->write_mbs < 25.0)) {
                    it->verdict_lvl = 1; wcscpy(it->verdict_code, L"fast_port_slow_media");
                } else {
                    it->verdict_lvl = 0; wcscpy(it->verdict_code, L"usb_fast_ok");
                }
            } else if (usb && !it->port_fast) {
                if (it->usb_speed == 0) {
                    if (it->read_mbs < 30.0) { it->verdict_lvl = 1; wcscpy(it->verdict_code, L"usb2_port_slow"); }
                    else { it->verdict_lvl = 0; wcscpy(it->verdict_code, L"usb_fast_ok"); }
                } else if (!wcsncmp(it->port_key, L"usb20_front", 11) && it->read_mbs < 60.0) {
                    it->verdict_lvl = 1; wcscpy(it->verdict_code, L"usb3_on_usb2_port");
                } else if ((!wcsncmp(it->port_key, L"usb20_back", 10) ||
                            !wcsncmp(it->port_key, L"usb_back", 8) ||
                            !wcsncmp(it->port_key, L"typec_front_20", 14)) &&
                           is_tgt && it->read_mbs < 60.0) {
                    it->verdict_lvl = 1; wcscpy(it->verdict_code, L"usb_link_slow");
                } else if (it->read_mbs < 30.0) {
                    it->verdict_lvl = 1; wcscpy(it->verdict_code, L"usb2_port_slow");
                } else {
                    it->verdict_lvl = 0; wcscpy(it->verdict_code, L"usb_fast_ok");
                }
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

int sysinfo(wchar_t stick_letter)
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

int supportzip(wchar_t dest_letter, wchar_t stick_letter)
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
