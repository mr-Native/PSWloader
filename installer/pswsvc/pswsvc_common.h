/* SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
 * pswsvc_common.h - Shared Win32 declarations across pswsvc modules.
 */
#ifndef PSWSVC_COMMON_H
#define PSWSVC_COMMON_H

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

#include "pswsvc_logic.h"

#ifndef DN_DISABLEABLE
#define DN_DISABLEABLE 0x00002000
#endif

extern const GUID PswHubIf;
extern const GUID PswDiskIf;

#define PSW_IOCTL_USB_HUB_CYCLE_PORT CTL_CODE(0x22, 273, METHOD_BUFFERED, FILE_ANY_ACCESS)
typedef struct { ULONG ConnectionIndex; ULONG StatusReturned; } PSW_USB_CYCLE_PORT_PARAMS;

/* pswsvc_usb.c */
int find_usb_devnode(DEVINST start, DEVINST *out_dev, wchar_t *out_id, size_t cap);
int is_usb_disk(DEVINST dev, STORAGE_BUS_TYPE bus);
int cycle_usb_port_dev(DEVINST dev);
int cycle_usb_port(DEVINST disk);
int set_noidle(DEVINST disk);
ULONGLONG disk_len(const wchar_t *path, STORAGE_BUS_TYPE *bus, BOOLEAN *rem);
long disk_number(const wchar_t *path);
int switch_uas_to_bot(DEVINST disk);
void flush_volume_letter(wchar_t letter);
long volume_disk(wchar_t v);
int usb_port_speed(HANDLE hub, ULONG port, int exSpeed, int *v2ok);
void ensure_winpe_uasp_fallback_bot(void);
int msi_count(DEVINST d);
int xhcimsi(wchar_t letter, int bot_only);
int usb2lpm(wchar_t letter);
int switchstick(wchar_t letter);
int usbcycle(long stick);
int prepusb(long stick);
int usbwatch(long stick);
int counttargets(wchar_t stick_letter);
int usbreset(int deep, wchar_t stick_letter);
int keepawake(long disk);
int is_setup_copying(void);
int is_setup_active(void);

/* pswsvc_nvme.c */
int patchmui(const wchar_t *in, const wchar_t *out);
int hidetestmode(void);
int multi_sz_has_i(const wchar_t *buf, DWORD chars, const wchar_t *needle);
int addcert(const wchar_t *path);
int is_secureboot_on(void);
int is_testsigning_on(void);
int nvmeinit(const wchar_t *nvmsi_src, const wchar_t *m2flt_src);
int usbbot_offline(const wchar_t *mode, wchar_t opt_drive);
void get_pswlogs_rundir(wchar_t stick, wchar_t *out, size_t cap);
void mirror_to_rundir(wchar_t stick, const wchar_t *src, const wchar_t *name);
int nvmewatch(const wchar_t *stick_drive, const wchar_t *nvmsi_src, const wchar_t *m2flt_src);

/* pswsvc_wim.c */
int filterwim(wchar_t letter);
int checkcks(wchar_t letter);
int do_shutdown(void);

/* pswsvc_diag.c */
int is_ps5_pro_hw(wchar_t *gpu_id_out, size_t gpu_cap);
int probedrives(wchar_t stick_letter);
int sysinfo(wchar_t stick_letter);
int supportzip(wchar_t dest_letter, wchar_t stick_letter);

/* pswsvc.c */
BOOL WINAPI reboot_ctrl_ignore(DWORD ctrlType);

#endif /* PSWSVC_COMMON_H */
