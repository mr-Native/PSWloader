/* SPDX-License-Identifier: GPL-2.0-only
 * ps5btx v0.7 - PS5 Bluetooth for native Windows 11: KMDF bus driver for the Sony Salina xHCI (PCI 104D:9108) that runs the
 * NXP/Marvell IW620 Bluetooth function (USB 1286:2059) and hands its HCI traffic to the Windows Bluetooth stack as a
 * Bluetooth extensible transport (child MS_BTHX_BTHMINI, inbox bth.inf / BthMini.sys).
 * The Salina PHY set-up, the controller reset and the polling follow the PS5 Linux xHCI helper drivers/usb/host/xhci-ps5.c
 * (Copyright c0w-ar, GPL-2.0) - this file is therefore GPL-2.0-only.
 *
 * History: v0.7 log opened late when C: is not ready at boot; v0.6 capabilities as BthMini demands (SCO bypass, 1 channel); v0.5 PDO queues not power-managed (BthMini deadlock); v0.2 IOCTL counters; v0.3 IOCTL trace; v0.4 BthMini contract from its code: IRP_MJ_DEVICE_CONTROL,
 * READ input = packet type, separate event/ACL reads, WRITE output ULONG = bytes written.
 *
 * The IW620 Bluetooth function is USB device 1286:2059 on this controller. Windows' usbxhci cannot run the Salina xHCI
 * (PHY set-up through the SPCIE glue, own reset, no usable interrupt), so this driver runs it itself, polling, for exactly
 * that one device - the way PS5 Linux does (drivers/usb/host/xhci-ps5.c) - and hands the HCI traffic to Windows' own
 * Bluetooth stack through the Bluetooth extensible transport: a child PDO with the hardware ID MS_BTHX_BTHMINI, on which
 * the inbox BthMini.sys loads and sends IOCTL_BTHX_* (bthxddi.h).
 *   commands   -> control OUT class request (0x20, 0) to interface 0      events <- interrupt IN endpoint
 *   ACL out    -> bulk OUT                                                 ACL in <- bulk IN
 *   SCO        not offered (isochronous endpoints are not used)
 * One poll thread owns the controller (1 ms): it submits queued writes, keeps one interrupt IN and one bulk IN transfer
 * armed and completes pending reads. The controller is never put into D3 (Linux: the Salina xHCI does not come back).
 * Diagnostics: C:\PSWloader\logs\ps5btx.log (collected by PSWSelfCheck) (the first 400 HCI packets in hex, then counters every 60 s). */
#include <ntifs.h>
#include <wdf.h>
#include <ntstrsafe.h>
#include <bthxddi.h>
#include "ps5btx-quirks.h"
#include "ps5btx-btsync.h"

#define ECAM_BASE 0xF0000000ULL
#define TAG 'tb5p'
typedef struct { ULONG d[4]; } TRB;
typedef struct { TRB *v; ULONGLONG p; ULONG idx, cyc; } RING;

/* ------------------------------------------------------------------------------------------------ state (one device) */
static volatile UCHAR *gXhci, *gSpBar2, *gSpBar2Gate, *gSpBar4; static ULONG gXhciLen;
static BOOLEAN gHwReady;
static ULONG gChip, gLenWord = 0xFFFFFFFF, gOp, gRt, gDb, gMaxPorts, gCsz, gSlot, gPort, gSpeed, gMps0;
static USHORT gVid, gPid;
static RING gCmd, gEv, gEp0, gIntIn, gBulkIn, gBulkOut;
static ULONGLONG gErstPa, gDcbaaPa, gOutPa, gInPa, gBufPa; static ULONGLONG *gDcbaa; static UCHAR *gOutCtx, *gInCtx, *gBuf;
static UCHAR gEpInt, gEpBin, gEpBout, gIvInt, gCfgVal; static USHORT gMpsInt, gMpsBin, gMpsBout;
static ULONG gDciInt, gDciBin, gDciBout;
static PVOID gPages[64]; static SIZE_T gPageSizes[64]; static ULONG gNPages; static BOOLEAN gRunning;
static HANDLE gLog; static ULONG gLogged;
static ULONG gNEv, gNAclIn, gNAclOut, gNCmd, gNDrop, gNErr;
static struct ps5_iw620_bt_quirks gIwQuirks;
static struct ps5_mtk_bt_quirks gMtkQuirks;
static struct ps5_enc_gate gEncGate;
static struct ps5_ds_led_policy gDsLed;
static HANDLE gDsLedKey;
static ULONG gDsLedLastBeat, gDsLedLastGamePub, gDsLedLogs;
static ULONGLONG gDsLedBeatMs, gDsLedLastReadMs, gDsLedLastPubMs;
static BOOLEAN gLkReplyPending;
static UCHAR gLkReplyCmd[PS5_IW620_LK_REPLY_CMD_LEN];
static BOOLEAN gBdAddrProbeActive;
static BOOLEAN gBdAddrProbeGot;
static UCHAR gBdAddrProbeMac[6];
static struct ps5_bt_hid_cache gHidPeers;
static UCHAR gLocalBtMac[6];
static BOOLEAN gLocalBtMacValid;
static void ClearPendingLkReply(void)
{
    gLkReplyPending = FALSE;
    RtlSecureZeroMemory(gLkReplyCmd, sizeof(gLkReplyCmd));
}
static ULONG RegReadDword(PCWSTR name, ULONG defVal)
{
    UNICODE_STRING kp, vn; OBJECT_ATTRIBUTES oa; HANDLE h = NULL; ULONG out = defVal;
    RtlInitUnicodeString(&kp, L"\\Registry\\Machine\\SYSTEM\\CurrentControlSet\\Services\\ps5btx\\Parameters");
    InitializeObjectAttributes(&oa, &kp, OBJ_CASE_INSENSITIVE | OBJ_KERNEL_HANDLE, NULL, NULL);
    if (NT_SUCCESS(ZwOpenKey(&h, KEY_READ, &oa))) {
        UCHAR buf[sizeof(KEY_VALUE_PARTIAL_INFORMATION) + sizeof(ULONG)]; ULONG len = 0;
        RtlInitUnicodeString(&vn, name);
        if (NT_SUCCESS(ZwQueryValueKey(h, &vn, KeyValuePartialInformation, buf, sizeof(buf), &len))) {
            PKEY_VALUE_PARTIAL_INFORMATION kv = (PKEY_VALUE_PARTIAL_INFORMATION)buf;
            if (kv->Type == REG_DWORD && kv->DataLength == sizeof(ULONG)) out = *(ULONG *)kv->Data;
        }
        ZwClose(h);
    }
    return out;
}
typedef struct { ULONG code, major, outLen, inLen; LONG st; } IOTR; static IOTR gIoTr[32]; static volatile LONG gIoTrN, gIoTrShown;   /* v0.3 */
static volatile LONG gIoN[6], gIoOther; static volatile LONG gIoLastCode, gIoLastSt, gIoLastOut, gIoLastIn;   /* v0.2: IOCTL counters (any IRQL) */
/* buffers: gBuf control data, gEvBuf 8x512B interrupt IN (event) slots, gAclBuf 16x512B bulk IN (ACL) slots (2 pages) */
#define RX_SLOTS 8
#define RX_ACL_SLOTS 16
#define RX_SLOT_STRIDE 512
#define ACL_BUF_BYTES (2 * PAGE_SIZE)
static UCHAR *gEvBuf;  static ULONGLONG gEvPa;       /* dedicated page for interrupt IN (event) RX ring */
static UCHAR *gAclBuf; static ULONGLONG gAclPa;      /* 2 contiguous pages for ACL IN (up to 8192) */
static UCHAR *gOutBuf; static ULONGLONG gOutBufPa;   /* separate page for ACL OUT / command data */
#define ACL_IN_MAX 1028
static ULONG gEvArmedMask, gAclArmedMask;
static ULONGLONG gEvTrbPa[RX_SLOTS], gAclTrbPa[RX_ACL_SLOTS];
static UCHAR gEvAsm[260]; static ULONG gEvAsmLen;    /* event reassembly across interrupt transfers (one packet each) */
static UCHAR gAclAsm[ACL_IN_MAX + 512]; static ULONG gAclAsmLen;   /* ACL reassembly across bulk packets */

static WDFDEVICE gFdo, gPdo; static WDFQUEUE gReadEvQ, gReadAclQ, gWriteQ;   /* v0.4: BthMini reads per packet type */
static PKTHREAD gThread; static KEVENT gWake; static volatile LONG gStop;
static KSPIN_LOCK gFifoLock;
#define FIFO_N 128
typedef struct { ULONG len; UCHAR type; UCHAR data[ACL_IN_MAX]; } PKT;
typedef struct { PKT p[FIFO_N]; ULONG head, count; } FIFO; static FIFO gFifoEv, gFifoAcl;   /* static, ~260 KB .bss */
#define gFifoCount (gFifoEv.count + gFifoAcl.count)
#define DEFER_ACL_N 8
typedef struct { ULONG len; USHORT handle; USHORT psm; ULONGLONG holdMs; UCHAR data[ACL_IN_MAX]; } DEFER_PKT;
static DEFER_PKT gDeferAcl[DEFER_ACL_N];
static ULONG gDeferAclHead, gDeferAclCount, gEncGateLogs;

/* ------------------------------------------------------------------------------------------------ log */
static void LogF(const char *fmt, ...)
{
    char b[600]; va_list a; IO_STATUS_BLOCK io; size_t n = 0;
    if (KeGetCurrentIrql() != PASSIVE_LEVEL) return;
    va_start(a, fmt); RtlStringCbVPrintfA(b, sizeof b - 2, fmt, a); va_end(a);
    RtlStringCbLengthA(b, sizeof b, &n); b[n++] = '\r'; b[n++] = '\n';
    if (gLog) ZwWriteFile(gLog, NULL, NULL, NULL, &io, b, (ULONG)n, NULL, NULL);
}
static void LogOpen(void)
{
    UNICODE_STRING p; OBJECT_ATTRIBUTES oa; IO_STATUS_BLOCK io;
    RtlInitUnicodeString(&p, L"\\??\\C:\\PSWloader\\logs\\ps5btx.log");
    InitializeObjectAttributes(&oa, &p, OBJ_KERNEL_HANDLE | OBJ_CASE_INSENSITIVE, NULL, NULL);
    if (!NT_SUCCESS(ZwCreateFile(&gLog, FILE_APPEND_DATA | SYNCHRONIZE, &oa, &io, NULL, FILE_ATTRIBUTE_NORMAL, FILE_SHARE_READ,
                                 FILE_OPEN_IF, FILE_SYNCHRONOUS_IO_NONALERT, NULL, 0))) gLog = NULL;
}
static void LogHex(const char *tag, UCHAR type, const UCHAR *d, ULONG n)
{
    char hex[3 * 40 + 1]; static const char hx[] = "0123456789abcdef"; ULONG k = 0;
    if (gLogged >= 400) return; gLogged++;
    for (ULONG i = 0; i < n && i < 40; i++) { hex[k++] = hx[d[i] >> 4]; hex[k++] = hx[d[i] & 15]; hex[k++] = ' '; }
    hex[k] = 0; LogF("%s type %u len %u: %s%s", tag, type, n, hex, n > 40 ? "..." : "");
}
static void Sleep(ULONG us) { LARGE_INTEGER t; t.QuadPart = -(LONGLONG)us * 10; KeDelayExecutionThread(KernelMode, FALSE, &t); }

/* ------------------------------------------------------------------------------------------------ PCI / Salina (as ps5bt.c) */
static ULONGLONG CfgBar(volatile UCHAR *c, ULONG i)
{
    ULONG lo = *(volatile ULONG *)(c + 0x10 + 4 * i); ULONGLONG v = lo & ~0xFULL;
    if ((lo & 6) == 4) v |= (ULONGLONG)*(volatile ULONG *)(c + 0x14 + 4 * i) << 32;
    return v;
}
static volatile UCHAR *FindSpcie(void)   /* config space of 104D:9107 (bus 0x40 first) */
{
    for (ULONG n = 0; n < 0x80; n++) {
        ULONG bus = (n + 0x40) & 0x7F; PHYSICAL_ADDRESS pa; pa.QuadPart = (LONGLONG)(ECAM_BASE + ((ULONGLONG)bus << 20));
        volatile UCHAR *b = (volatile UCHAR *)MmMapIoSpace(pa, 1 << 20, MmNonCached); if (!b) continue;
        for (ULONG df = 0; df < 256; df++) {
            ULONG id = *(volatile ULONG *)(b + ((ULONG_PTR)df << 12));
            if (id == 0x9107104DUL) { MmUnmapIoSpace((PVOID)b, 1 << 20); pa.QuadPart += (LONGLONG)df << 12; return (volatile UCHAR *)MmMapIoSpace(pa, 4096, MmNonCached); }
            if ((df & 7) == 0 && id == 0xFFFFFFFF) df += 7;
        }
        MmUnmapIoSpace((PVOID)b, 1 << 20);
    }
    return NULL;
}
static ULONG Sp2R(ULONG o) { return *(volatile ULONG *)(gSpBar2 + o); }
static void Sp2W(ULONG o, ULONG v) { *(volatile ULONG *)(gSpBar2 + o) = v; }
static ULONG Sp2GateR(ULONG o) { return *(volatile ULONG *)(gSpBar2Gate + o); }
static void Sp2GateW(ULONG o, ULONG v) { *(volatile ULONG *)(gSpBar2Gate + o) = v; }
static ULONG Sp4R(ULONG o) { return *(volatile ULONG *)(gSpBar4 + o); }
static void Sp4W(ULONG o, ULONG v) { *(volatile ULONG *)(gSpBar4 + o) = v; }
static BOOLEAN SalinaXhciReady(void)
{
    if (!gSpBar2 || !gSpBar2Gate || !gSpBar4 || !gChip) return FALSE;
    ULONG wantClk = (gChip == 0x110000) ? 7u : 1u;
    return ((Sp4R(0x74cc) & wantClk) == wantClk) &&
           ((Sp4R(0x7c1c) & 0xFu) == 0xFu) &&
           ((Sp4R(0x7c08) & 1u) == 1u) &&
           ((Sp4R(0x22000) & 7u) == 0u) &&
           ((Sp2GateR(0x20) & 0x11u) == 0u);
}
static void EnsurePci9108(void)
{
    for (ULONG n = 0; n < 0x80; n++) {
        ULONG bus = (n + 0x40) & 0x7F;
        PHYSICAL_ADDRESS pa;
        pa.QuadPart = (LONGLONG)(ECAM_BASE + ((ULONGLONG)bus << 20));
        volatile UCHAR *b = (volatile UCHAR *)MmMapIoSpace(pa, 1 << 20, MmNonCached);
        if (!b) continue;
        for (ULONG df = 0; df < 256; df++) {
            volatile UCHAR *f = b + ((ULONG_PTR)df << 12);
            ULONG id = *(volatile ULONG *)f;
            if (id == 0x9108104DUL) {
                ULONG cmd = *(volatile USHORT *)(f + 0x04);
                ULONG bar0 = *(volatile ULONG *)(f + 0x10);
                ULONG pmcsrOff = 0;
                UCHAR cap = *(volatile UCHAR *)(f + 0x34) & 0xFCu;
                for (ULONG hop = 0; hop < 16 && cap >= 0x40u; hop++) {
                    UCHAR cid = *(volatile UCHAR *)(f + cap);
                    if (cid == 0x01u) { pmcsrOff = (ULONG)cap + 4u; break; }
                    cap = *(volatile UCHAR *)(f + cap + 1u) & 0xFCu;
                }
                if (!pmcsrOff && *(volatile UCHAR *)(f + 0xF8) == 0x01u) pmcsrOff = 0xFCu;
                ULONG pmcsr = pmcsrOff ? *(volatile USHORT *)(f + pmcsrOff) : 0u;
                LogF("pci9108: bus=%02x df=%02x cmd=%04x pmcsr=%04x bar0=%08x", bus, df, cmd, pmcsr, bar0);
                if (pmcsrOff && (pmcsr & 3u) != 0u) {
                    *(volatile USHORT *)(f + pmcsrOff) = (USHORT)(pmcsr & ~3u);
                    KeMemoryBarrier();
                    Sleep(10000);
                }
                if ((cmd & 6u) != 6u) {
                    *(volatile USHORT *)(f + 0x04) = (USHORT)(cmd | 6u);
                    KeMemoryBarrier();
                }
                MmUnmapIoSpace((PVOID)b, 1 << 20);
                return;
            }
            if ((df & 7) == 0 && id == 0xFFFFFFFF) df += 7;
        }
        MmUnmapIoSpace((PVOID)b, 1 << 20);
    }
    LogF("pci9108: ECAM entry not found");
}
static void SalinaInitXhciFallback(void)
{
    if (!gSpBar2 || !gSpBar2Gate || !gSpBar4 || !gChip) return;
    ULONG wantClk = (gChip == 0x110000) ? 7u : 1u;
    LogF("salina: fallback ip=3 init (clk=%08x pwr=%08x glb=%08x qui=%08x gate=%08x rst=%08x)",
         Sp4R(0x74cc), Sp4R(0x7c1c), Sp4R(0x7c08), Sp4R(0x22000), Sp2GateR(0x20), Sp2R(0x24));
    Sp4W(0x22004, 1u);
    int i;
    for (i = 0; i < 100000 && (Sp4R(0x22000) & 7u) != 4u; i++) KeStallExecutionProcessor(10);
    if (i == 100000) {
        LogF("salina: fallback fabric lock timeout (qui=%08x)", Sp4R(0x22000));
        return;
    }
    Sp2GateW(0x20, Sp2GateR(0x20) | 0x10u);
    for (i = 0; i < 10000 && (Sp2GateR(0x28) & 0xF0u); i++) KeStallExecutionProcessor(10);
    Sp2GateW(0x20, Sp2GateR(0x20) | 0x01u);
    Sp2W(0x24, 3u);
    Sp4W(0x74cc, wantClk);
    Sp4W(0x7c1c, 0xFu);
    Sp2GateW(0x20, Sp2GateR(0x20) & ~0x11u);
    if (!(Sp4R(0x7c08) & 1u)) {
        Sp2W(0x4c, 1u);
        Sp4W(0x7c08, 1u);
        Sp2W(0x4c, 0u);
    }
    Sp4W(0x22004, 0u);
    for (i = 0; i < 100000 && (Sp4R(0x22000) & 4u); i++) KeStallExecutionProcessor(10);
    LogF("salina: fallback done (clk=%08x pwr=%08x glb=%08x qui=%08x gate=%08x rst=%08x)",
         Sp4R(0x74cc), Sp4R(0x7c1c), Sp4R(0x7c08), Sp4R(0x22000), Sp2GateR(0x20), Sp2R(0x24));
}
static ULONG XR(ULONG off) { return *(volatile ULONG *)(gXhci + off); }
static void XW(ULONG off, ULONG v) { *(volatile ULONG *)(gXhci + off) = v; }
static void XOr(ULONG off, ULONG v) { XW(off, XR(off) | v); }
static void XAnd(ULONG off, ULONG v) { XW(off, XR(off) & v); }
static void XSet(ULONG off, int bit) { XOr(off, 1UL << bit); }
static void XClr(ULONG off, int bit) { XAnd(off, ~(1UL << bit)); }
static void XTog(ULONG off, int bit) { XSet(off, bit); XClr(off, bit); }
static void PhySet(ULONG r, int bit) { volatile ULONG *p = (volatile ULONG *)(gSpBar2 + r); *p = *p | (1UL << bit); }
static void PhyClr(ULONG r, int bit) { volatile ULONG *p = (volatile ULONG *)(gSpBar2 + r); *p = *p & ~(1UL << bit); }
static ULONG CfgRd(ULONG r) { return *(volatile ULONG *)(gSpBar4 + 0x4000 + r); }
static ULONG UsbPhyOff(int n) { return n == 1 ? 0x124000 : n == 2 ? 0x128000 : 0x120000; }
static ULONG TraceTrim(int n, ULONG len)
{
    if (len < 3) return 8; if (len < 6) return 7; if (len < 8) return 6; if (len < 10) return 5; if (len < 13) return 4;
    return n == 1 ? 6 : n == 2 ? 7 : 4;
}
static void PhyStep1(int n)
{
    ULONG o = UsbPhyOff(n), v = CfgRd(0x6c), ef, len;
    ef = ((v >> 0x19 & v >> 0x11 & 1) == 0) ? 0x98 : (CfgRd(0x44) >> (n * 5 + 0x10)) & 0x1f;
    XW(o + 0x800, 0x480a); XW(o + 0x814, 0x10a01000); XClr(o + 0x818, 23); XSet(o + 0x800, 5); XClr(o + 0x868, 18);
    XAnd(o + 0x804, 0xff07ffff); XOr(o + 0x804, ef << 0x13);
    len = gLenWord == 0xFFFFFFFF ? 0 : (gLenWord >> (n * 8)) & 0x1f;
    XAnd(o + 0x818, 0xffffff0f); XOr(o + 0x818, 0xa0); XAnd(o + 0x818, 0xfffffff0); XOr(o + 0x818, TraceTrim(n, len));
}
static int PhyStep2(int n)
{
    ULONG o = UsbPhyOff(n), m = 0;
    XSet(o + 0x814, 15); KeStallExecutionProcessor(2); XSet(o + 0x110, 8);
    XAnd(o + 0x100, 0xff000000); XOr(o + 0x100, 0x400); XSet(o + 0x100, 24);
    for (int a = 1000; a; a--) { m = XR(o + 0x10c); KeStallExecutionProcessor(2); if (m) break; }
    XClr(o + 0x100, 24); XClr(o + 0x110, 8);
    if (!m) {
        XClr(o + 0x814, 15);
        LogF("phy%d: no calibration measurement (using default trim)", n);
        return 0;
    }
    ULONG cal = (ULONG)((0xb9000ULL / m) / 1000);
    XAnd(o + 0x814, 0xffff8fff); XOr(o + 0x814, cal << 12); XClr(o + 0x814, 15);
    return 0;
}
static void PhyStep3(int n) { ULONG o = UsbPhyOff(n); XSet(o + 0x800, 0); XClr(o + 0x808, 17); XSet(o + 0x880, 0); }
static void PhyStep4(void)
{
    XAnd(0xc100, 0xfffffff0); XOr(0xc100, 0xe); XW(0xc12c, 0x7fc0c010); XW(0xc200, 0x1548);
    if (gChip == 0x110000) { XW(0xc204, 0x1548); XW(0xc208, 0x1548); }
}
static int PhyInit(void)
{
    int ports = gChip == 0x110000 ? 3 : 1;
    PhySet(0x24, 1); PhySet(0x24, 0); PhyClr(0x24, 1);
    for (int n = 0; n < ports; n++) PhyStep1(n);
    PhyClr(0x24, 0); Sleep(2000);
    for (int n = 0; n < ports; n++) if (PhyStep2(n)) { LogF("phy%d: no calibration measurement", n); return -1; }
    for (int n = 0; n < ports; n++) PhyStep3(n);
    XClr(0x100000 + 0x4, 0);
    PhyStep4();
    return 0;
}

/* ------------------------------------------------------------------------------------------------ xHCI core (polling) */
#define OPR(r) XR(gOp + (r))
#define OPW(r, v) XW(gOp + (r), v)
static void W64(ULONG off, ULONGLONG v) { XW(off + 4, (ULONG)(v >> 32)); XW(off, (ULONG)v); }   /* XHCI_WRITE_64_HI_LO */
static int Wait(ULONG off, ULONG mask, ULONG want, ULONG ms)
{
    for (ULONG i = 0; i < ms * 10; i++) { if ((XR(off) & mask) == want) return 0; KeStallExecutionProcessor(100); }
    return -1;
}
static PVOID AllocContig(SIZE_T bytes, ULONGLONG *pa)
{
    PHYSICAL_ADDRESS lo = { 0 }, hi, b = { 0 }; hi.QuadPart = 0xFFFFFFFF;
    PVOID v = MmAllocateContiguousMemorySpecifyCache(bytes, lo, hi, b, MmNonCached);
    if (!v) return NULL;
    RtlZeroMemory(v, bytes); *pa = (ULONGLONG)MmGetPhysicalAddress(v).QuadPart;
    if (gNPages < 64) { gPages[gNPages] = v; gPageSizes[gNPages] = bytes; gNPages++; }
    return v;
}
static PVOID Page(ULONGLONG *pa)
{
    return AllocContig(PAGE_SIZE, pa);
}
static int RingInit(RING *r)
{
    r->v = (TRB *)Page(&r->p); if (!r->v) return -1;
    r->idx = 0; r->cyc = 1;
    TRB *l = &r->v[255]; l->d[0] = (ULONG)r->p; l->d[1] = (ULONG)(r->p >> 32); l->d[3] = (6 << 10) | 2;
    return 0;
}
static ULONGLONG RingPush(RING *r, ULONG d0, ULONG d1, ULONG d2, ULONG d3)
{
    TRB *t = &r->v[r->idx]; ULONGLONG pa = r->p + r->idx * 16ULL;
    t->d[0] = d0; t->d[1] = d1; t->d[2] = d2; KeMemoryBarrier(); t->d[3] = (d3 & ~1UL) | r->cyc;
    if (++r->idx == 255) { TRB *l = &r->v[255]; l->d[3] = (l->d[3] & ~1UL) | r->cyc; r->idx = 0; r->cyc ^= 1; }
    return pa;
}
static int EvPeek(TRB *out)   /* next event if any (consumes it) */
{
    if (!gXhci || !gRunning || !gEv.v) return 0;
    TRB *e = &gEv.v[gEv.idx];
    if ((e->d[3] & 1) != gEv.cyc) return 0;
    *out = *e;
    if (++gEv.idx == 256) { gEv.idx = 0; gEv.cyc ^= 1; }
    W64(gRt + 0x20 + 0x18, (gEv.p + gEv.idx * 16ULL) | 8);
    return 1;
}
static void Dispatch(TRB *e);
/* waits for a command completion / a transfer event on dci; other transfer events are dispatched meanwhile */
static int WaitEvent(ULONG type, ULONG dci, ULONG ms, TRB *out)
{
    ULONG elapsedUs = 0, limitUs = ms * 1000u, iter = 0;
    while (elapsedUs < limitUs) {
        if (gStop) return -1;
        TRB e;
        while (EvPeek(&e)) {
            ULONG t = (e.d[3] >> 10) & 0x3F;
            if (t == type && (type != 32 || ((e.d[3] >> 16) & 0x1F) == dci)) { if (out) *out = e; return 0; }
            Dispatch(&e);
        }
        ULONG stepUs = (iter < 50u) ? 10u : (iter < 200u) ? 50u : 100u;
        if (elapsedUs + stepUs > limitUs) stepUs = limitUs - elapsedUs;
        KeStallExecutionProcessor(stepUs);
        elapsedUs += stepUs;
        iter++;
    }
    return -1;
}
static int Command(ULONG d0, ULONG d1, ULONG d2, ULONG d3, TRB *out)
{
    if (!gXhci || !gRunning || !gCmd.v || !gEv.v) return -1;
    ULONG cmdType = (d3 >> 10) & 0x3F;
    ULONG timeoutMs = (cmdType == 11) ? 5500u : 1500u;
    RingPush(&gCmd, d0, d1, d2, d3); KeMemoryBarrier(); XW(gDb, 0);
    TRB e;
    if (WaitEvent(33, 0, timeoutMs, &e)) {
        ULONG sts = OPR(4), crcr = OPR(0x18);
        OPW(0x18, 2); /* CS: Command Stop */
        (void)Wait(gOp + 0x18, 8, 0, 50);
        LogF("command %u: no completion after %u ms (usbsts=%08x crcr=%08x)", cmdType, timeoutMs, sts, crcr);
        TRB drop; while (EvPeek(&drop)) {}
        if (!(OPR(0x18) & 8)) W64(gOp + 0x18, (gCmd.p + gCmd.idx * 16ULL) | gCmd.cyc);
        return -1;
    }
    if (out) *out = e;
    if ((e.d[2] >> 24) != 1) { LogF("command %u: completion code %u", cmdType, e.d[2] >> 24); return -1; }
    return 0;
}
static UCHAR *Ctx(UCHAR *base, ULONG i) { return base + i * (gCsz ? 64 : 32); }
/* reset EP0 ring after a transfer timeout so stale TRBs never block subsequent HCI commands */
static void ResetEp0(void)
{
    if (!gRunning || !gSlot || !gEp0.v) return;
    (void)Command(0, 0, 0, (15UL << 10) | (1UL << 16) | ((ULONG)gSlot << 24), NULL);   /* Stop Endpoint (DCI=1) */
    RtlZeroMemory(gEp0.v, PAGE_SIZE);
    gEp0.idx = 0; gEp0.cyc = 1;
    TRB *l = &gEp0.v[255]; l->d[0] = (ULONG)gEp0.p; l->d[1] = (ULONG)(gEp0.p >> 32); l->d[3] = (6 << 10) | 2;
    (void)Command((ULONG)gEp0.p | 1, (ULONG)(gEp0.p >> 32), 0, (16UL << 10) | (1UL << 16) | ((ULONG)gSlot << 24), NULL);   /* Set TR Dequeue Pointer */
}
/* control transfer on EP0 with data in gBuf (IN) or src (OUT) */
static int Control(UCHAR rt, UCHAR rq, USHORT val, USHORT idx, USHORT len, int in, const UCHAR *src, ULONG *got)
{
    if (gStop || !gXhci || !gRunning || !gSlot || !gEp0.v || !gBuf || !gEv.v || len > PAGE_SIZE) return -1;
    ULONG trt = len ? (in ? 3 : 2) : 0;
    if (got) *got = len;
    if (len && !in && src) RtlCopyMemory(gBuf, src, len);
    RingPush(&gEp0, rt | rq << 8 | (ULONG)val << 16, idx | (ULONG)len << 16, 8, (2 << 10) | (1 << 6) | (trt << 16));
    if (len) RingPush(&gEp0, (ULONG)gBufPa, (ULONG)(gBufPa >> 32), len, (3 << 10) | (1 << 2) | ((in ? 1UL : 0) << 16));
    ULONGLONG st = RingPush(&gEp0, 0, 0, 0, (4 << 10) | (1 << 5) | ((len && in) ? 0 : 1UL << 16));
    KeMemoryBarrier(); XW(gDb + 4 * gSlot, 1);
    for (;;) {
        TRB e;
        if (WaitEvent(32, 1, 2000, &e)) { LogF("control %02x/%02x: no transfer event", rt, rq); ResetEp0(); return -1; }
        ULONG cc = e.d[2] >> 24; ULONGLONG ptr = (ULONGLONG)e.d[0] | (ULONGLONG)e.d[1] << 32;
        if (cc == 13) { if (got) *got = len - (e.d[2] & 0xFFFFFF); if (ptr != st) continue; }
        if (cc != 1 && cc != 13) { LogF("control %02x/%02x: completion code %u", rt, rq, cc); gNErr++; return -1; }
        if (ptr == st) return 0;
    }
}
static int XhciStart(void)
{
    ULONG cap0 = XR(0);
    ULONG op = cap0 & 0xFF;
    if (cap0 == 0xFFFFFFFF || (cap0 >> 16) == 0xFFFF || op < 0x20 || op > 0x80 || (op & 3) != 0) {
        LogF("xhci: BAR0 unreadable after PhyInit (cap0=%08x rst=%08x clk=%08x pwr=%08x glb=%08x qui=%08x gate=%08x)",
             cap0,
             gSpBar2 ? Sp2R(0x24) : 0xFFFFFFFFu,
             gSpBar4 ? Sp4R(0x74cc) : 0xFFFFFFFFu,
             gSpBar4 ? Sp4R(0x7c1c) : 0xFFFFFFFFu,
             gSpBar4 ? Sp4R(0x7c08) : 0xFFFFFFFFu,
             gSpBar4 ? Sp4R(0x22000) : 0xFFFFFFFFu,
             gSpBar2Gate ? Sp2GateR(0x20) : 0xFFFFFFFFu);
        return -1;
    }
    ULONG hcs1 = XR(4), hcs2 = XR(8), hcc1 = XR(0x10);
    gOp = op; gRt = XR(0x18) & ~0x1FUL; gDb = XR(0x14) & ~3UL; gMaxPorts = hcs1 >> 24; gCsz = (hcc1 >> 2) & 1;
    ULONG sp = ((hcs2 >> 21) & 0x1F) << 5 | (hcs2 >> 27);
    LogF("xhci: version %x ports %u csz %u scratchpads %u", cap0 >> 16, gMaxPorts, gCsz, sp);
    OPW(0, OPR(0) & ~1UL); Wait(gOp + 4, 1, 1, 50);
    if (gChip == 0x110000) XClr(0x100000, 2);
    OPW(0, 2); Sleep(1000);
    if (Wait(gOp, 2, 0, 5) || Wait(gOp + 4, 1UL << 11, 0, 5)) { LogF("xhci: reset did not finish (cmd %08x sts %08x)", OPR(0), OPR(4)); return -1; }
    OPW(4, OPR(4) & 0x041CUL); /* v0.10.16 (#159): clear stale EINT|PCD|HSE W1C bits after HCRST */
    if (gChip == 0x110000) { XTog(0x100000, 1); XTog(0x100000, 17); XTog(0x100000, 25); Sleep(30000); }
    XClr(0x100000, 1); Sleep(20000);
    if (gChip == 0x110000) { XSet(0x100000, 2); Sleep(20000); }
    PhyStep4();
    gDcbaa = (ULONGLONG *)Page(&gDcbaaPa); if (!gDcbaa) return -1;
    if (sp) {
        ULONGLONG ap; ULONGLONG *arr = (ULONGLONG *)Page(&ap); if (!arr || sp > 31) return -1;
        for (ULONG i = 0; i < sp; i++) { ULONGLONG p; if (!Page(&p)) return -1; arr[i] = p; }
        gDcbaa[0] = ap;
    }
    if (RingInit(&gCmd)) return -1;
    gEv.v = (TRB *)Page(&gEv.p); gEv.idx = 0; gEv.cyc = 1; if (!gEv.v) return -1;
    ULONGLONG *erst = (ULONGLONG *)Page(&gErstPa); if (!erst) return -1;
    erst[0] = gEv.p; erst[1] = 256;
    OPW(0x38, 1); W64(gOp + 0x30, gDcbaaPa); W64(gOp + 0x18, gCmd.p | 1);
    XW(gRt + 0x28, 1); W64(gRt + 0x38, gEv.p); W64(gRt + 0x30, gErstPa); XW(gRt + 0x20, 1); /* clear IP pending bit */
    OPW(0, 1);
    if (Wait(gOp + 4, 1, 0, 50)) { LogF("xhci: does not run (sts %08x)", OPR(4)); return -1; }
    gRunning = TRUE;
    return Command(0, 0, 0, 23 << 10, NULL);
}
static int DeviceUp(int powerCyclePort)
{
    if (powerCyclePort) {
        LogF("device: power-cycling %u root port(s)", gMaxPorts);
        for (ULONG p = 1; p <= gMaxPorts; p++) {
            ULONG pr = 0x400 + 0x10 * (p - 1), s = OPR(pr);
            OPW(pr, s & 0x0E00C1E0UL); /* clear PP (bit 9) */
        }
        Sleep(250000);
        for (ULONG p = 1; p <= gMaxPorts; p++) {
            ULONG pr = 0x400 + 0x10 * (p - 1), s = OPR(pr);
            OPW(pr, (s & 0x0E00C1E0UL) | (1UL << 9)); /* set PP (bit 9) */
        }
        Sleep(400000); /* v0.10.16 (#159): extra settle after long-uptime Salina port power-cycle */
    }
    gPort = 0;
    for (int w = 0; w < 20 && !gPort; w++) {          /* the BT function shows up once the combo firmware runs (ps5wifi) */
        for (ULONG p = 1; p <= gMaxPorts; p++) if (OPR(0x400 + 0x10 * (p - 1)) & 1) { gPort = p; break; }
        if (!gPort) Sleep(250000);
    }
    if (!gPort) { LogF("device: no connected port"); return -1; }
    ULONG pr = 0x400 + 0x10 * (gPort - 1), s = OPR(pr);
    OPW(pr, (s & 0x0E00C3E0) | (1 << 4));
    if (Wait(gOp + pr, 1UL << 21, 1UL << 21, 200)) LogF("device: port %u reset not complete (%08x)", gPort, OPR(pr));
    s = OPR(pr); OPW(pr, (s & 0x0E00C3E0) | (s & 0x00FE0000));
    s = OPR(pr); gSpeed = (s >> 10) & 0xF;
    LogF("device: port %u portsc %08x speed %u", gPort, s, gSpeed);
    Sleep(20000);
    TRB e; if (Command(0, 0, 0, 9 << 10, &e)) return -1; gSlot = e.d[3] >> 24;
    gOutCtx = (UCHAR *)Page(&gOutPa); gInCtx = (UCHAR *)Page(&gInPa); gBuf = (UCHAR *)Page(&gBufPa);
    gEvBuf = (UCHAR *)Page(&gEvPa); gAclBuf = (UCHAR *)AllocContig(ACL_BUF_BYTES, &gAclPa); gOutBuf = (UCHAR *)Page(&gOutBufPa);
    if (!gOutCtx || !gInCtx || !gBuf || !gEvBuf || !gAclBuf || !gOutBuf || RingInit(&gEp0)) return -1;
    gDcbaa[gSlot] = gOutPa;
    gMps0 = gSpeed == 3 ? 64 : gSpeed == 2 ? 8 : 64;
    ULONG *icc = (ULONG *)Ctx(gInCtx, 0), *sl = (ULONG *)Ctx(gInCtx, 1), *ep0 = (ULONG *)Ctx(gInCtx, 2);
    icc[1] = 3; sl[0] = (1UL << 27) | (gSpeed << 20); sl[1] = gPort << 16;
    ep0[1] = (3 << 1) | (4 << 3) | (gMps0 << 16); ep0[2] = (ULONG)gEp0.p | 1; ep0[3] = (ULONG)(gEp0.p >> 32); ep0[4] = 8;
    if (Command((ULONG)gInPa, (ULONG)(gInPa >> 32), 0, (11 << 10) | (gSlot << 24), NULL)) {
        LogF("device: address device (BSR=0) failed - trying BSR=1 fallback");
        if (Command((ULONG)gInPa, (ULONG)(gInPa >> 32), 0, (11 << 10) | (1UL << 9) | (gSlot << 24), NULL)) return -1;
        ULONG d8 = 0;
        if (!Control(0x80, 6, 0x0100, 0, 8, 1, NULL, &d8) && d8 >= 8 && gBuf[7]) {
            ULONG newMps = gBuf[7];
            LogF("device: BSR=1 got 8-byte dev desc, mps0 %u -> %u", gMps0, newMps);
            gMps0 = (USHORT)newMps;
        }
        s = OPR(pr);
        OPW(pr, (s & 0x0E00C3E0) | (1 << 4));
        if (Wait(gOp + pr, 1UL << 21, 1UL << 21, 200)) LogF("device: port %u retry reset not complete (%08x)", gPort, OPR(pr));
        s = OPR(pr); OPW(pr, (s & 0x0E00C3E0) | (s & 0x00FE0000));
        Sleep(20000);
        RtlZeroMemory(gInCtx, PAGE_SIZE);
        icc[1] = 3; sl[0] = (1UL << 27) | (gSpeed << 20); sl[1] = gPort << 16;
        ep0[1] = (3 << 1) | (4 << 3) | (gMps0 << 16); ep0[2] = (ULONG)gEp0.p | 1; ep0[3] = (ULONG)(gEp0.p >> 32); ep0[4] = 8;
        if (Command((ULONG)gInPa, (ULONG)(gInPa >> 32), 0, (11 << 10) | (gSlot << 24), NULL)) return -1;
    }
    ULONG got = 0;
    if (Control(0x80, 6, 0x0100, 0, 18, 1, NULL, &got)) return -1;
    gVid = gBuf[8] | ((USHORT)gBuf[9] << 8); gPid = gBuf[10] | ((USHORT)gBuf[11] << 8);
    LogF("device: vid %04x pid %04x class %02x mps %u", gVid, gPid, gBuf[4], gBuf[7]);
    if (gBuf[7] && gBuf[7] != gMps0) {
        gMps0 = gBuf[7]; RtlZeroMemory(gInCtx, PAGE_SIZE); icc[1] = 2; ep0[1] = (3 << 1) | (4 << 3) | (gMps0 << 16);
        Command((ULONG)gInPa, (ULONG)(gInPa >> 32), 0, (13 << 10) | (gSlot << 24), NULL);
    }
    if (Control(0x80, 6, 0x0200, 0, 9, 1, NULL, &got)) return -1;
    USHORT tot = gBuf[2] | gBuf[3] << 8; gCfgVal = gBuf[5]; if (tot > 1024) tot = 1024;
    if (Control(0x80, 6, 0x0200, 0, tot, 1, NULL, &got)) return -1;
    UCHAR ifn = 0xFF, alt = 0;
    gEpInt = gEpBin = gEpBout = 0; gMpsInt = gMpsBin = gMpsBout = 0;
    for (ULONG o = 0; o + 2 <= got && gBuf[o]; o += gBuf[o]) {
        UCHAR t = gBuf[o + 1];
        if (t == 4) { ifn = gBuf[o + 2]; alt = gBuf[o + 3]; }
        if (t == 5 && ifn == 0 && alt == 0) {
            UCHAR a = gBuf[o + 2], at = gBuf[o + 3] & 3; USHORT mps = gBuf[o + 4] | gBuf[o + 5] << 8;
            /* v0.8: keep first matching HCI endpoint on IF0/Alt0 (MediaTek 0E8D:3603/3605 exposes a second
             * interrupt IN 0x8F/mps=2 for WMT after 0x81/mps=16; never let a tiny WMT EP overwrite HCI events). */
            if (at == 3 && (a & 0x80) && (!gEpInt || (gMpsInt < 16 && mps >= 16))) { gEpInt = a; gMpsInt = mps; gIvInt = gBuf[o + 6]; }
            if (at == 2 && (a & 0x80) && !gEpBin) { gEpBin = a; gMpsBin = mps; }
            /* v0.9: PS5 MediaTek 0E8D:3603 exposes two bulk OUT EPs (0x01 and 0x02) on IF0/Alt0; the chip
             * only drains ACL from 0x02 (paired with bulk IN 0x82) and NAKs 0x01 forever. */
            if (at == 2 && !(a & 0x80)) {
                if (gVid == 0x0E8D && a == 0x02) { gEpBout = a; gMpsBout = mps; }
                else if (!gEpBout) { gEpBout = a; gMpsBout = mps; }
            }
        }
    }
    if (!gEpInt || !gEpBin || !gEpBout) { LogF("device: interface 0 endpoints missing"); return -1; }
    if (Control(0x00, 9, gCfgVal, 0, 0, 0, NULL, NULL)) return -1;
    if (RingInit(&gIntIn) || RingInit(&gBulkIn) || RingInit(&gBulkOut)) return -1;
    gDciInt = (gEpInt & 0xF) * 2 + 1; gDciBin = (gEpBin & 0xF) * 2 + 1; gDciBout = (gEpBout & 0xF) * 2;
    ULONG dmax = gDciInt; if (gDciBin > dmax) dmax = gDciBin; if (gDciBout > dmax) dmax = gDciBout;
    RtlZeroMemory(gInCtx, PAGE_SIZE);
    icc[1] = 1 | (1UL << gDciInt) | (1UL << gDciBin) | (1UL << gDciBout);
    sl[0] = (dmax << 27) | (gSpeed << 20); sl[1] = gPort << 16;
    ULONG iv = gIvInt;
    if (gSpeed == 3) iv = iv ? iv - 1 : 0; else { ULONG f = iv * 8, x = 0; while ((1UL << (x + 1)) <= f) x++; iv = x; }
    ULONG *c;
    c = (ULONG *)Ctx(gInCtx, 1 + gDciInt); c[0] = iv << 16; c[1] = (3 << 1) | (7 << 3) | ((ULONG)gMpsInt << 16);
    c[2] = (ULONG)gIntIn.p | 1; c[3] = (ULONG)(gIntIn.p >> 32); c[4] = gMpsInt | ((ULONG)gMpsInt << 16);
    c = (ULONG *)Ctx(gInCtx, 1 + gDciBin); c[1] = (3 << 1) | (6 << 3) | ((ULONG)gMpsBin << 16);
    c[2] = (ULONG)gBulkIn.p | 1; c[3] = (ULONG)(gBulkIn.p >> 32); c[4] = 512;
    c = (ULONG *)Ctx(gInCtx, 1 + gDciBout); c[1] = (3 << 1) | (2 << 3) | ((ULONG)gMpsBout << 16);
    c[2] = (ULONG)gBulkOut.p | 1; c[3] = (ULONG)(gBulkOut.p >> 32); c[4] = 512;
    if (Command((ULONG)gInPa, (ULONG)(gInPa >> 32), 0, (12 << 10) | (gSlot << 24), NULL)) return -1;
    LogF("device: configured, int %02x/%u(iv %u) bulk in %02x/%u bulk out %02x/%u", gEpInt, gMpsInt, gIvInt, gEpBin, gMpsBin, gEpBout, gMpsBout);
    return 0;
}

static void ArmEvent(void);
static ULONG FindRxSlot(const ULONGLONG *trbPa, ULONG mask, ULONG count, ULONGLONG ptr);
static void FreeRings(void);
static void MtkBtInit(int allowReset);

/* ------------------------------------------------------------------------------------------------ MediaTek WMT init (0E8D:3603/3605) */
static int MtkRegRead(ULONG reg, ULONG *val)
{
    ULONG got = 0;
    if (Control(0xC0, 0x63, (USHORT)(reg >> 16), (USHORT)(reg & 0xFFFF), 4, 1, NULL, &got) || got < 4) return -1;
    *val = (ULONG)gBuf[0] | ((ULONG)gBuf[1] << 8) | ((ULONG)gBuf[2] << 16) | ((ULONG)gBuf[3] << 24);
    return 0;
}
static int MtkUhwRegRead(ULONG reg, ULONG *val)
{
    ULONG got = 0;
    if (Control(0xDE, 0x01, (USHORT)(reg >> 16), (USHORT)(reg & 0xFFFF), 4, 1, NULL, &got) || got < 4) return -1;
    *val = (ULONG)gBuf[0] | ((ULONG)gBuf[1] << 8) | ((ULONG)gBuf[2] << 16) | ((ULONG)gBuf[3] << 24);
    return 0;
}
static int MtkUhwRegWrite(ULONG reg, ULONG val)
{
    UCHAR b[4] = { (UCHAR)val, (UCHAR)(val >> 8), (UCHAR)(val >> 16), (UCHAR)(val >> 24) };
    return Control(0x5E, 0x02, (USHORT)(reg >> 16), (USHORT)(reg & 0xFFFF), 4, 0, b, NULL);
}
static void MtkClearEndpoints(void)
{
    if (gEpInt) (void)Control(0x02, 0x01, 0, gEpInt, 0, 0, NULL, NULL);
    if (gEpBin) (void)Control(0x02, 0x01, 0, gEpBin, 0, 0, NULL, NULL);
    if (gEpBout) (void)Control(0x02, 0x01, 0, gEpBout, 0, 0, NULL, NULL);
}
static int MtkProbeHciReset(void)
{
    static const UCHAR rst[3] = { 0x03, 0x0C, 0x00 };
    TRB ev;
    ArmEvent();
    if (Control(0x20, 0, 0, 0, 3, 0, rst, NULL)) return -1;
    if (WaitEvent(32, gDciInt, 500, &ev)) {
        LogF("mtk: hci_reset probe timed out on ep %02x", gEpInt);
        return -1;
    }
    ULONGLONG ptr = (ULONGLONG)ev.d[0] | ((ULONGLONG)ev.d[1] << 32);
    ULONG s = FindRxSlot(gEvTrbPa, gEvArmedMask, RX_SLOTS, ptr);
    const UCHAR *buf = (s < RX_SLOTS) ? (gEvBuf + (ULONGLONG)s * RX_SLOT_STRIDE) : gEvBuf;
    if (s < RX_SLOTS) gEvArmedMask &= ~(1UL << s);
    ULONG cc = ev.d[2] >> 24;
    ULONG evCap = (gMpsInt <= RX_SLOT_STRIDE) ? gMpsInt : RX_SLOT_STRIDE;
    ULONG rem = ev.d[2] & 0xFFFFFF;
    ULONG n = ((cc == 1 || cc == 13) && rem <= evCap) ? (evCap - rem) : 0;
    LogF("mtk: hci_reset probe ok (cc=%u len=%u first=%02x %02x %02x)",
         cc, n, n > 0 ? buf[0] : 0, n > 1 ? buf[1] : 0, n > 2 ? buf[2] : 0);
    return (cc == 1 || cc == 13) ? 0 : -1;
}
static void MtkSubsysReset7925(void)
{
    ULONG val = 0;
    if (MtkUhwRegRead(0x70028610, &val) == 0) {
        val |= (1UL << 5);
        (void)MtkUhwRegWrite(0x70028610, val);
    }
    if (MtkUhwRegRead(0x70028610, &val) == 0) {
        val = (val & 0xFFFF00FFUL) | (1UL << 13);
        (void)MtkUhwRegWrite(0x70028610, val);
    }
    (void)MtkUhwRegWrite(0x74011890, 0x00010001UL);
    if (MtkUhwRegRead(0x70028610, &val) == 0) {
        val |= (1UL << 0);
        (void)MtkUhwRegWrite(0x70028610, val);
    }
    Sleep(100000);
    if (MtkUhwRegRead(0x70028610, &val) == 0) {
        val |= (1UL << 31);
        (void)MtkUhwRegWrite(0x70028610, val);
    }
    LogF("mtk: 7925 connv3 subsys reset issued");
    Sleep(300000);
}
static int MtkWmtSync(UCHAR op, UCHAR flag, const UCHAR *data, USHORT dlen, UCHAR *outFlag, USHORT *outStatus)
{
    UCHAR pkt[264];
    if (dlen > 250) return -1;
    pkt[0] = 0x6F; pkt[1] = 0xFC; pkt[2] = (UCHAR)(5 + dlen);
    pkt[3] = 0x01; pkt[4] = op;
    pkt[5] = (UCHAR)((dlen + 1) & 0xFF); pkt[6] = (UCHAR)((dlen + 1) >> 8);
    pkt[7] = flag;
    if (dlen && data) RtlCopyMemory(pkt + 8, data, dlen);
    if (Control(0x20, 0x00, 0, 0, (USHORT)(8 + dlen), 0, pkt, NULL)) return -1;
    for (ULONG tries = 0; tries < 500; tries++) {
        ULONG got = 0;
        if (!Control(0xC0, 0x01, 48, 0, 64, 1, NULL, &got) && got >= 7) {
            if (gBuf[0] == 0xE4 && gBuf[3] == op) {
                if (outFlag) *outFlag = gBuf[6];
                if (outStatus) *outStatus = (got >= 9) ? (USHORT)(((USHORT)gBuf[7] << 8) | gBuf[8]) : 0;
                return 0;
            }
        }
        Sleep(2000);
    }
    LogF("mtk: wmt op %02x flag %02x timed out", op, flag);
    return -1;
}
static UCHAR *MtkReadFwFile(PCWSTR path, ULONG *outSize)
{
    UNICODE_STRING up; OBJECT_ATTRIBUTES oa; IO_STATUS_BLOCK io; HANDLE h = NULL;
    FILE_STANDARD_INFORMATION fsi;
    *outSize = 0;
    RtlInitUnicodeString(&up, path);
    InitializeObjectAttributes(&oa, &up, OBJ_KERNEL_HANDLE | OBJ_CASE_INSENSITIVE, NULL, NULL);
    if (!NT_SUCCESS(ZwCreateFile(&h, GENERIC_READ | SYNCHRONIZE, &oa, &io, NULL, FILE_ATTRIBUTE_NORMAL, FILE_SHARE_READ,
                                 FILE_OPEN, FILE_SYNCHRONOUS_IO_NONALERT | FILE_NON_DIRECTORY_FILE, NULL, 0))) return NULL;
    if (!NT_SUCCESS(ZwQueryInformationFile(h, &io, &fsi, sizeof fsi, FileStandardInformation)) ||
        fsi.EndOfFile.QuadPart < 96 || fsi.EndOfFile.QuadPart > 2 * 1024 * 1024) { ZwClose(h); return NULL; }
    ULONG sz = (ULONG)fsi.EndOfFile.QuadPart;
#pragma clang diagnostic push
#pragma clang diagnostic ignored "-Wdeprecated-declarations"
    UCHAR *buf = (UCHAR *)ExAllocatePoolWithTag(NonPagedPoolNx, sz, TAG);
#pragma clang diagnostic pop
    if (!buf) { ZwClose(h); return NULL; }
    LARGE_INTEGER off = { 0 };
    if (!NT_SUCCESS(ZwReadFile(h, NULL, NULL, NULL, &io, buf, sz, &off, NULL)) || io.Information != sz) {
        ExFreePoolWithTag(buf, TAG); ZwClose(h); return NULL;
    }
    ZwClose(h);
    *outSize = sz;
    return buf;
}
static void MtkBtInit(int allowReset)
{
    ULONG devId = 0, fwVer = 0, fwFlav = 0;
    MtkRegRead(0x70010200, &devId);
    MtkRegRead(0x80021004, &fwVer);
    MtkRegRead(0x70010020, &fwFlav);
    fwFlav = (fwFlav & 0x80) >> 7;
    LogF("mtk: dev_id %08x fw_ver %08x flavor %u", devId, fwVer, fwFlav);

    /* Optional ROM patch download (79xx format, mirrors Linux btmtk_setup_firmware_79xx):
     * if GameOS already loaded the BT firmware, the chip replies PATCH_DONE (flag=2) per section and we skip. */
    if (devId == 0x7961 || devId == 0x7921 || devId == 0x7925) {
        PCWSTR fwPath = (devId == 0x7925)
            ? L"\\SystemRoot\\System32\\drivers\\BT_RAM_CODE_MT7925_1_1_hdr.bin"
            : (fwFlav ? L"\\SystemRoot\\System32\\drivers\\BT_RAM_CODE_MT7961_1a_2_hdr.bin"
                      : L"\\SystemRoot\\System32\\drivers\\BT_RAM_CODE_MT7961_1_2_hdr.bin");
        ULONG fwSz = 0;
        UCHAR *fw = MtkReadFwFile(fwPath, &fwSz);
        if (fw) {
            ULONG secNum = (ULONG)fw[44] | ((ULONG)fw[45] << 8) | ((ULONG)fw[46] << 16) | ((ULONG)fw[47] << 24);
            LogF("mtk: loaded fw %u bytes, %u sections", fwSz, secNum);
            if (secNum > 0 && secNum <= 16 && 96ULL + (ULONGLONG)secNum * 64ULL <= fwSz) {
                for (ULONG i = 0; i < secNum; i++) {
                    const UCHAR *sm = fw + 96 + 64 * i;
                    ULONG secOff = (ULONG)sm[4] | ((ULONG)sm[5] << 8) | ((ULONG)sm[6] << 16) | ((ULONG)sm[7] << 24);
                    ULONG dlSize = (ULONG)sm[16] | ((ULONG)sm[17] << 8) | ((ULONG)sm[18] << 16) | ((ULONG)sm[19] << 24);
                    if (dlSize == 0 || (ULONGLONG)secOff + dlSize > fwSz) continue;
                    UCHAR cmd[53]; cmd[0] = 0; RtlCopyMemory(cmd + 1, sm + 12, 52);
                    UCHAR stFlag = 0xFF;
                    int ready = 0;
                    for (int retry = 0; retry < 20; retry++) {
                        if (MtkWmtSync(0x01, 0x00, cmd, 53, &stFlag, NULL)) break;
                        if (stFlag == 2) { ready = 2; break; }      /* PATCH_DONE: already loaded */
                        if (stFlag == 1) { Sleep(100000); continue; } /* PATCH_PROGRESS */
                        ready = 1; break;                            /* PATCH_UNDONE: download needed */
                    }
                    if (ready == 2) { LogF("mtk: section %u already patched", i); continue; }
                    if (ready != 1) { LogF("mtk: section %u header failed (flag=%u)", i, stFlag); break; }
                    const UCHAR *p = fw + secOff;
                    ULONG rem = dlSize;
                    int first = 1;
                    while (rem > 0) {
                        USHORT chunk = (rem > 250) ? 250 : (USHORT)rem;
                        UCHAR fl = first ? 1 : (rem <= chunk ? 3 : 2);
                        first = 0;
                        if (MtkWmtSync(0x01, fl, p, chunk, &stFlag, NULL) || stFlag == 1) {
                            LogF("mtk: section %u dwnld error (rem=%u flag=%u)", i, rem, stFlag);
                            break;
                        }
                        p += chunk; rem -= chunk;
                    }
                    LogF("mtk: section %u downloaded (%u bytes)", i, dlSize);
                }
                Sleep(400000); /* v0.10.16 (#159): extra settle after long-uptime Salina port power-cycle */
            }
            ExFreePoolWithTag(fw, TAG);
        } else {
            LogF("mtk: fw file not on disk, assuming GameOS-loaded fw");
        }
    }

    /* Device EndPoint Reset Option Register (MTK_EP_RST_OPT = MTK_EP_RST_IN_OUT_OPT) */
    int rcEp = MtkUhwRegWrite(0x74011890, 0x00010001);
    /* Enable Bluetooth protocol (BTMTK_WMT_FUNC_CTRL: op=6, flag=0, data={1}) */
    UCHAR on = 1, fl = 0xFF; USHORT st = 0;
    int rcFc = MtkWmtSync(0x06, 0x00, &on, 1, &fl, &st);
    LogF("mtk: ep_rst=%d func_ctrl=%d flag=%u status=%04x", rcEp, rcFc, fl, st);

    if (devId == 0x7925 && MtkProbeHciReset() != 0) {
        UCHAR off = 0;
        (void)MtkWmtSync(0x06, 0x00, &off, 1, &fl, &st);
        Sleep(50000);
        MtkClearEndpoints();
        (void)MtkWmtSync(0x06, 0x00, &on, 1, &fl, &st);
        if (MtkProbeHciReset() != 0 && allowReset) {
            MtkSubsysReset7925();
            FreeRings();
            if (!PhyInit() && !XhciStart() && !DeviceUp(1) && gVid == 0x0E8D) {
                MtkBtInit(0);
            } else {
                FreeRings();
                LogF("mtk: 7925 re-init after connv3 subsys reset failed");
            }
        }
    }
}
static void Halt(void)
{
    if (gXhci && gRunning && gOp >= 0x20 && gOp <= 0x80 && XR(0) != 0xFFFFFFFF) {
        OPW(0x18, 4); /* CA: Command Abort */
        (void)Wait(gOp + 0x18, 8, 0, 50);
        OPW(0, OPR(0) & ~1UL);
        (void)Wait(gOp + 4, 1, 1, 50);
        OPW(0, 2); /* HCRST */
        (void)Wait(gOp, 2, 0, 50);
    }
    gRunning = FALSE;
}

/* ------------------------------------------------------------------------------------------------ HCI packets <-> requests */
static void FillRead(WDFREQUEST r, UCHAR type, const UCHAR *d, ULONG n)
{
    PIRP irp = WdfRequestWdmGetIrp(r); PIO_STACK_LOCATION s = IoGetCurrentIrpStackLocation(irp);
    ULONG cap = s->Parameters.DeviceIoControl.OutputBufferLength; BTHX_HCI_READ_WRITE_CONTEXT *o = (BTHX_HCI_READ_WRITE_CONTEXT *)irp->UserBuffer;
    if (!o || cap < FIELD_OFFSET(BTHX_HCI_READ_WRITE_CONTEXT, Data) + n) { WdfRequestComplete(r, STATUS_BUFFER_TOO_SMALL); gNDrop++; return; }
    o->Type = type; o->DataLen = n; RtlCopyMemory(o->Data, d, n);
    WdfRequestCompleteWithInformation(r, STATUS_SUCCESS, FIELD_OFFSET(BTHX_HCI_READ_WRITE_CONTEXT, Data) + n);
}
static void Deliver(UCHAR type, const UCHAR *d, ULONG n)
{
    WDFREQUEST r; KIRQL q; FIFO *f = type == HciPacketEvent ? &gFifoEv : &gFifoAcl; WDFQUEUE rq = type == HciPacketEvent ? gReadEvQ : gReadAclQ;
    LogHex("in ", type, d, n);
    if (type == HciPacketEvent) gNEv++; else gNAclIn++;
    KeAcquireSpinLock(&gFifoLock, &q);
    if (f->count == 0 && rq != NULL && NT_SUCCESS(WdfIoQueueRetrieveNextRequest(rq, &r))) { KeReleaseSpinLock(&gFifoLock, q); FillRead(r, type, d, n); return; }
    if (f->count < FIFO_N && n <= ACL_IN_MAX) { PKT *p = &f->p[(f->head + f->count) % FIFO_N]; p->type = type; p->len = n; RtlCopyMemory(p->data, d, n); f->count++; }
    else gNDrop++;
    KeReleaseSpinLock(&gFifoLock, q);
}
static ULONG FindRxSlot(const ULONGLONG *trbPa, ULONG mask, ULONG count, ULONGLONG ptr)
{
    for (ULONG s = 0; s < count; s++) {
        if ((mask & (1UL << s)) && trbPa[s] == ptr) return s;
    }
    return count;
}
static ULONG AclSlotStride(void) { return (gMpsBin > RX_SLOT_STRIDE) ? 1024u : RX_SLOT_STRIDE; }
static ULONG AclSlotCount(void) { ULONG st = AclSlotStride(); ULONG n = ACL_BUF_BYTES / st; return n > RX_ACL_SLOTS ? RX_ACL_SLOTS : n; }
static void ArmEvent(void)
{
    int armed = 0;
    if (!gXhci || !gRunning || !gSlot || !gEvBuf || !gIntIn.v || !gMpsInt || !gDciInt) return;
    ULONG xferLen = (gMpsInt <= RX_SLOT_STRIDE) ? gMpsInt : RX_SLOT_STRIDE;
    for (ULONG s = 0; s < RX_SLOTS; s++) {
        if (gEvArmedMask & (1UL << s)) continue;
        ULONGLONG pa = gEvPa + (ULONGLONG)s * RX_SLOT_STRIDE;
        gEvTrbPa[s] = RingPush(&gIntIn, (ULONG)pa, (ULONG)(pa >> 32), xferLen, (1 << 10) | (1 << 5) | (1 << 2));
        gEvArmedMask |= (1UL << s);
        armed = 1;
    }
    if (armed) { KeMemoryBarrier(); XW(gDb + 4 * gSlot, gDciInt); }
}
static void ArmAcl(void)
{
    int armed = 0;
    if (!gXhci || !gRunning || !gSlot || !gAclBuf || !gBulkIn.v || !gMpsBin || !gDciBin) return;
    ULONG count = AclSlotCount(), stride = AclSlotStride();
    ULONG xferLen = (gMpsBin <= stride) ? gMpsBin : stride;
    for (ULONG s = 0; s < count; s++) {
        if (gAclArmedMask & (1UL << s)) continue;
        ULONGLONG pa = gAclPa + (ULONGLONG)s * stride;
        gAclTrbPa[s] = RingPush(&gBulkIn, (ULONG)pa, (ULONG)(pa >> 32), xferLen, (1 << 10) | (1 << 5) | (1 << 2));
        gAclArmedMask |= (1UL << s);
        armed = 1;
    }
    if (armed) { KeMemoryBarrier(); XW(gDb + 4 * gSlot, gDciBin); }
}
static void ClearDeferredAcl(void)
{
    gDeferAclHead = 0;
    gDeferAclCount = 0;
}
static BOOLEAN HasDeferredAclForHandle(USHORT handle)
{
    for (ULONG i = 0; i < gDeferAclCount; i++) {
        ULONG idx = (gDeferAclHead + i) % DEFER_ACL_N;
        if (gDeferAcl[idx].handle == handle) return TRUE;
    }
    return FALSE;
}
static void DropDeferredAclForHandle(USHORT handle)
{
    ULONG write = 0, dropped = 0;
    for (ULONG i = 0; i < gDeferAclCount; i++) {
        ULONG idx = (gDeferAclHead + i) % DEFER_ACL_N;
        if (gDeferAcl[idx].handle == handle) {
            dropped++;
        } else {
            ULONG dst = (gDeferAclHead + write) % DEFER_ACL_N;
            if (dst != idx) gDeferAcl[dst] = gDeferAcl[idx];
            write++;
        }
    }
    gDeferAclCount = write;
    if (dropped && gEncGateLogs < 64u) {
        gEncGateLogs++;
        LogF("encgate: drop %u deferred acl pkt(s) for disconnected h=%04x", dropped, handle);
    }
}
static void EnqueueDeferredAcl(USHORT handle, USHORT psm, const UCHAR *d, ULONG n, ULONGLONG nowMs)
{
    if (n > ACL_IN_MAX) { Deliver(HciPacketAclData, d, n); return; }
    if (gDeferAclCount >= DEFER_ACL_N) {
        DEFER_PKT *old = &gDeferAcl[gDeferAclHead];
        Deliver(HciPacketAclData, old->data, old->len);
        gDeferAclHead = (gDeferAclHead + 1u) % DEFER_ACL_N;
        gDeferAclCount--;
    }
    ULONG idx = (gDeferAclHead + gDeferAclCount) % DEFER_ACL_N;
    gDeferAcl[idx].handle = handle;
    gDeferAcl[idx].psm = psm;
    gDeferAcl[idx].holdMs = nowMs;
    gDeferAcl[idx].len = n;
    RtlCopyMemory(gDeferAcl[idx].data, d, n);
    gDeferAclCount++;
    gEncGate.held_count++;
    if (gEncGateLogs < 64u) {
        struct ps5_enc_slot *s = ps5_enc_find_handle(&gEncGate, handle, 0);
        gEncGateLogs++;
        LogF("encgate: hold h=%04x psm=%04x len=%u enc=%d auth=%d",
             handle, psm, n, s ? s->enc : -1, s ? s->auth_seen : -1);
    }
}
static void FlushDeferredAcl(ULONGLONG nowMs)
{
    if (!gDeferAclCount) return;
    USHORT blocked[DEFER_ACL_N];
    ULONG nBlocked = 0, origCount = gDeferAclCount;
    for (ULONG i = 0; i < origCount; i++) {
        ULONG idx = gDeferAclHead;
        DEFER_PKT *p = &gDeferAcl[idx];
        USHORT ph = p->handle, ppsm = p->psm;
        ULONGLONG phold = p->holdMs;
        ULONG plen = p->len;
        BOOLEAN isBlocked = FALSE;
        for (ULONG b = 0; b < nBlocked; b++) {
            if (blocked[b] == ph) { isBlocked = TRUE; break; }
        }
        int act = isBlocked ? 0 : ps5_enc_gate_poll_release(&gEncGate, ph, phold, nowMs);
        if (act == 0) {
            if (!isBlocked && nBlocked < DEFER_ACL_N) blocked[nBlocked++] = ph;
            /* Rotate kept packet to tail in-place (zero stack buffer). */
            ULONG tail = (gDeferAclHead + gDeferAclCount) % DEFER_ACL_N;
            if (tail != idx) gDeferAcl[tail] = gDeferAcl[idx];
            gDeferAclHead = (gDeferAclHead + 1u) % DEFER_ACL_N;
            continue;
        }
        if (act == 2) gEncGate.timeout_count++;
        else gEncGate.released_count++;
        if (gEncGateLogs < 64u) {
            ULONGLONG waited = (nowMs >= phold) ? (nowMs - phold) : 0ULL;
            gEncGateLogs++;
            LogF("encgate: rel h=%04x psm=%04x after %I64u ms (%s)",
                 ph, ppsm, waited, act == 2 ? "timeout" : "enc+settle");
        }
        /* Copy out to static .bss slot only when actually delivering (outside ring mutation). */
        static UCHAR sFlushBuf[ACL_IN_MAX];
        RtlCopyMemory(sFlushBuf, p->data, plen);
        gDeferAclHead = (gDeferAclHead + 1u) % DEFER_ACL_N;
        gDeferAclCount--;
        Deliver(HciPacketAclData, sFlushBuf, plen);
    }
}
static NTSTATUS RegCreatePath(PCWSTR path, PHANDLE outH);
static void RegSetDword(HANDLE h, PCWSTR name, ULONG val);
static void EnsureHidBthVirtuallyCabled(const UCHAR peerMsb[6])
{
    if (KeGetCurrentIrql() != PASSIVE_LEVEL || !gLocalBtMacValid || !peerMsb || !ps5_bt_mac_valid(peerMsb))
        return;
    WCHAR localW[13], peerW[13], hidPath[260];
    ps5_bt_format_mac_w(gLocalBtMac, localW);
    ps5_bt_format_mac_w(peerMsb, peerW);
    if (!NT_SUCCESS(RtlStringCchPrintfW(
            hidPath, 260,
            L"\\Registry\\Machine\\SYSTEM\\CurrentControlSet\\Services\\HIDBTH\\Parameters\\Devices\\%s%s",
            localW, peerW))) {
        return;
    }
    HANDLE hHid = NULL;
    if (NT_SUCCESS(RegCreatePath(hidPath, &hHid))) {
        RegSetDword(hHid, L"ConnectionAuthenticated", 1u);
        RegSetDword(hHid, L"VirtuallyCabled", 1u);
        ZwClose(hHid);
        LogF("hidvc: pre-seeded VirtuallyCabled=1 for %02x%02x%02x%02x%02x%02x -> %02x%02x%02x%02x%02x%02x",
             gLocalBtMac[0], gLocalBtMac[1], gLocalBtMac[2], gLocalBtMac[3], gLocalBtMac[4], gLocalBtMac[5],
             peerMsb[0], peerMsb[1], peerMsb[2], peerMsb[3], peerMsb[4], peerMsb[5]);
    }
}
static void Dispatch(TRB *e)
{
    ULONG t = (e->d[3] >> 10) & 0x3F, dci = (e->d[3] >> 16) & 0x1F, cc = e->d[2] >> 24;
    if (t != 32) return;                                 /* port status etc. */
    if (dci == gDciInt) {
        if (!gEvBuf) return;
        ULONGLONG ptr = (ULONGLONG)e->d[0] | ((ULONGLONG)e->d[1] << 32);
        ULONG s = FindRxSlot(gEvTrbPa, gEvArmedMask, RX_SLOTS, ptr);
        const UCHAR *slotBuf = (s < RX_SLOTS) ? (gEvBuf + (ULONGLONG)s * RX_SLOT_STRIDE) : gEvBuf;
        if (s < RX_SLOTS) gEvArmedMask &= ~(1UL << s);
        ULONG cap = (gMpsInt <= RX_SLOT_STRIDE) ? gMpsInt : RX_SLOT_STRIDE;
        ULONG rem = e->d[2] & 0xFFFFFF;
        ULONG n = (rem <= cap) ? (cap - rem) : 0;
        if (cc == 1 || cc == 13) {
            for (ULONG i = 0; i < n && gEvAsmLen < sizeof gEvAsm; i++) gEvAsm[gEvAsmLen++] = slotBuf[i];
            if (!gStop) ArmEvent();
            while (gEvAsmLen >= 2 && gEvAsmLen >= 2u + gEvAsm[1]) {   /* complete event(s) */
                ULONG len = 2u + gEvAsm[1];
                if (gBdAddrProbeActive) {
                    if (ps5_bt_parse_read_bd_addr_ev(gEvAsm, len, gBdAddrProbeMac)) {
                        gBdAddrProbeGot = TRUE;
                    }
                    RtlMoveMemory(gEvAsm, gEvAsm + len, gEvAsmLen - len); gEvAsmLen -= len;
                    continue;
                }
                UCHAR lkCmd[PS5_IW620_LK_REPLY_CMD_LEN];
                UCHAR sniffMac[6];
                UCHAR pairedHidMsb[6];
                ULONGLONG nowMs = KeQueryInterruptTime() / 10000ULL;
                if (ps5_bt_parse_read_bd_addr_ev(gEvAsm, len, sniffMac)) {
                    RtlCopyMemory(gLocalBtMac, sniffMac, 6);
                    gLocalBtMacValid = TRUE;
                }
                if (ps5_bt_hid_cache_observe_event(&gHidPeers, gEvAsm, len, pairedHidMsb)) {
                    EnsureHidBthVirtuallyCabled(pairedHidMsb);
                }
                ps5_enc_gate_on_event(&gEncGate, gEvAsm, len, nowMs);
                ps5_mtk_bt_on_event(&gMtkQuirks, gEvAsm, len);
                if (gEvAsm[0] == PS5_HCI_EV_DISCONN_COMPLETE && len >= 6u && gEvAsm[2] == 0u) {
                    USHORT dh = (USHORT)((gEvAsm[3] | ((USHORT)gEvAsm[4] << 8)) & 0x0FFFu);
                    DropDeferredAclForHandle(dh);
                }
                enum ps5_iw620_bt_action act = ps5_iw620_bt_filter_event(&gIwQuirks, gEvAsm, len, nowMs, lkCmd);
                if (act == PS5_BT_INJECT_LK_REPLY) {
                    RtlCopyMemory(gLkReplyCmd, lkCmd, sizeof(gLkReplyCmd));
                    gLkReplyPending = TRUE;
                    RtlSecureZeroMemory(lkCmd, sizeof(lkCmd));
                } else if (act == PS5_BT_PASS) {
                    Deliver(HciPacketEvent, gEvAsm, len);
                }
                RtlMoveMemory(gEvAsm, gEvAsm + len, gEvAsmLen - len); gEvAsmLen -= len;
            }
        } else { gNErr++; gEvAsmLen = 0; if (!gStop) ArmEvent(); }
    } else if (dci == gDciBin) {
        if (!gAclBuf) return;
        ULONGLONG ptr = (ULONGLONG)e->d[0] | ((ULONGLONG)e->d[1] << 32);
        ULONG count = AclSlotCount(), stride = AclSlotStride();
        ULONG s = FindRxSlot(gAclTrbPa, gAclArmedMask, count, ptr);
        const UCHAR *slotBuf = (s < count) ? (gAclBuf + (ULONGLONG)s * stride) : gAclBuf;
        if (s < count) gAclArmedMask &= ~(1UL << s);
        ULONG cap = (gMpsBin <= stride) ? gMpsBin : stride;
        ULONG rem = e->d[2] & 0xFFFFFF;
        ULONG n = (rem <= cap) ? (cap - rem) : 0;
        if (cc == 1 || cc == 13) {
            for (ULONG i = 0; i < n && gAclAsmLen < sizeof gAclAsm; i++) gAclAsm[gAclAsmLen++] = slotBuf[i];
            if (!gStop) ArmAcl();
            while (gAclAsmLen >= 4) {
                ULONG len = 4u + (gAclAsm[2] | (ULONG)gAclAsm[3] << 8);
                if (len > ACL_IN_MAX) { gNErr++; gAclAsmLen = 0; break; }          /* lost sync: drop */
                if (gAclAsmLen < len) break;
                {
                    ULONGLONG nowMs = KeQueryInterruptTime() / 10000ULL;
                    USHORT hf = (USHORT)(gAclAsm[0] | ((USHORT)gAclAsm[1] << 8));
                    USHORT h = (USHORT)(hf & 0x0FFFu);
                    USHORT psm = 0;
                    if (ps5_enc_gate_should_hold(&gEncGate, gAclAsm, len, nowMs,
                                                 HasDeferredAclForHandle(h) ? 1 : 0, &h, &psm)) {
                        EnqueueDeferredAcl(h, psm, gAclAsm, len, nowMs);
                    } else {
                        Deliver(HciPacketAclData, gAclAsm, len);
                    }
                }
                RtlMoveMemory(gAclAsm, gAclAsm + len, gAclAsmLen - len); gAclAsmLen -= len;
            }
        } else { gNErr++; gAclAsmLen = 0; if (!gStop) ArmAcl(); }
    }
}
static void FreeRings(void)
{
    Halt();
    for (ULONG i = 0; i < gNPages; i++) {
        if (gPages[i]) {
            MmFreeContiguousMemorySpecifyCache(gPages[i], gPageSizes[i] ? gPageSizes[i] : PAGE_SIZE, MmNonCached);
            gPages[i] = NULL;
            gPageSizes[i] = 0;
        }
    }
    gNPages = 0;
    gEvArmedMask = gAclArmedMask = 0;
    gEvBuf = gAclBuf = gOutBuf = gBuf = gOutCtx = gInCtx = NULL;
    gDcbaa = NULL;
    gEvPa = gAclPa = gOutBufPa = gBufPa = gOutPa = gInPa = gDcbaaPa = gErstPa = 0;
    RtlZeroMemory(&gCmd, sizeof gCmd);
    RtlZeroMemory(&gEv, sizeof gEv);
    RtlZeroMemory(&gEp0, sizeof gEp0);
    RtlZeroMemory(&gIntIn, sizeof gIntIn);
    RtlZeroMemory(&gBulkIn, sizeof gBulkIn);
    RtlZeroMemory(&gBulkOut, sizeof gBulkOut);
    gEvAsmLen = gAclAsmLen = 0;
    gDciInt = gDciBin = gDciBout = 0;
    gSlot = gPort = 0;
    gRunning = FALSE;
}
static int RecoverController(const char *why)
{
    if (gStop || !gXhci) return -1;
    LogF("recover: %s - reinitializing Salina xHCI", why);
    for (ULONG w = 0; w < 20 && !gStop && !SalinaXhciReady(); w++) Sleep(100000);
    if (!gStop && !SalinaXhciReady()) SalinaInitXhciFallback();
    if (gStop) return -1;
    EnsurePci9108();
    FreeRings();
    if (PhyInit() || XhciStart() || DeviceUp(1)) {
        FreeRings();
        LogF("recover: failed");
        return -1;
    }
    if (gVid == 0x0E8D) MtkBtInit(1);
    if (!gRunning || !gSlot || !gOutBuf || !gBulkOut.v || !gEp0.v || !gBuf) {
        FreeRings();
        LogF("recover: incomplete state after bt init");
        return -1;
    }
    ps5_iw620_bt_clear_key(&gIwQuirks);
    ps5_mtk_bt_clear_conns(&gMtkQuirks);
    ps5_enc_gate_init(&gEncGate);
    ps5_bt_hid_cache_init(&gHidPeers);
    ClearDeferredAcl();
    ClearPendingLkReply();
    ArmEvent(); ArmAcl();
    LogF("recover: ok (slot %u port %u)", gSlot, gPort);
    return 0;
}
/* Deferred outside Dispatch/WaitEvent so EP0 gBuf and ring state are never re-entered while a Control() transfer is active. */
static void FlushPendingLkReply(void)
{
    UCHAR cmd[PS5_IW620_LK_REPLY_CMD_LEN];
    if (!gLkReplyPending || gStop || !gXhci || !gRunning || !gSlot || !gEp0.v || !gBuf) return;
    RtlCopyMemory(cmd, gLkReplyCmd, sizeof(cmd));
    ClearPendingLkReply();
    LogF("iw620: repeated link key request for %02x:%02x:%02x:%02x:%02x:%02x -> replying directly",
         cmd[8], cmd[7], cmd[6], cmd[5], cmd[4], cmd[3]);
    if (Control(0x20, 0, 0, 0, PS5_IW620_LK_REPLY_CMD_LEN, 0, cmd, NULL)) {
        gIwQuirks.pending_reply_cc = 0;
        gNErr++;
        LogF("iw620: link key reply control transfer failed");
    }
    RtlSecureZeroMemory(cmd, sizeof(cmd));
}
/* one write request: command or ACL; runs on the poll thread */
/* Parameters\DualSenseLed: Users may read & set values (matching ps5pwr Parameters\Led), so
 * PSWController.exe and the Dashboard steer AllowGameLed/TargetRgb without elevation. */
static void DsLedCloseKey(void)
{
    if (gDsLedKey) { ZwClose(gDsLedKey); gDsLedKey = NULL; }
}
static ULONG DsLedQueryDw(HANDLE hk, PCWSTR name, ULONG defVal)
{
    UCHAR buf[sizeof(KEY_VALUE_PARTIAL_INFORMATION) + sizeof(ULONG)];
    UNICODE_STRING vn; ULONG len = 0;
    RtlInitUnicodeString(&vn, name);
    if (NT_SUCCESS(ZwQueryValueKey(hk, &vn, KeyValuePartialInformation, buf, sizeof(buf), &len))) {
        PKEY_VALUE_PARTIAL_INFORMATION kv = (PKEY_VALUE_PARTIAL_INFORMATION)buf;
        if (kv->Type == REG_DWORD && kv->DataLength == sizeof(ULONG)) return *(ULONG *)kv->Data;
    }
    return defVal;
}
static void DsLedSetDw(HANDLE hk, PCWSTR name, ULONG val)
{
    UNICODE_STRING vn;
    RtlInitUnicodeString(&vn, name);
    (void)ZwSetValueKey(hk, &vn, 0, REG_DWORD, &val, sizeof(val));
}
static void DsLedEnsureKey(void)
{
    UCHAR aclBuf[256]; PACL acl = (PACL)aclBuf; SECURITY_DESCRIPTOR sd;
    OBJECT_ATTRIBUTES oa; UNICODE_STRING kp, vn; HANDLE hp = NULL, hl = NULL; ULONG disp = 0;
    if (KeGetCurrentIrql() != PASSIVE_LEVEL) return;
    if (!NT_SUCCESS(RtlCreateAcl(acl, sizeof(aclBuf), ACL_REVISION)) ||
        !NT_SUCCESS(RtlAddAccessAllowedAce(acl, ACL_REVISION, KEY_ALL_ACCESS, SeExports->SeLocalSystemSid)) ||
        !NT_SUCCESS(RtlAddAccessAllowedAce(acl, ACL_REVISION, KEY_ALL_ACCESS, SeExports->SeAliasAdminsSid)) ||
        !NT_SUCCESS(RtlAddAccessAllowedAce(acl, ACL_REVISION, KEY_READ | KEY_SET_VALUE, SeExports->SeAliasUsersSid)) ||
        !NT_SUCCESS(RtlCreateSecurityDescriptor(&sd, SECURITY_DESCRIPTOR_REVISION)) ||
        !NT_SUCCESS(RtlSetDaclSecurityDescriptor(&sd, TRUE, acl, FALSE))) return;
    RtlInitUnicodeString(&kp, L"\\Registry\\Machine\\SYSTEM\\CurrentControlSet\\Services\\ps5btx\\Parameters");
    InitializeObjectAttributes(&oa, &kp, OBJ_CASE_INSENSITIVE | OBJ_KERNEL_HANDLE, NULL, NULL);
    if (!NT_SUCCESS(ZwCreateKey(&hp, KEY_ALL_ACCESS, &oa, 0, NULL, 0, &disp))) return;
    RtlInitUnicodeString(&vn, L"DualSenseLed");
    InitializeObjectAttributes(&oa, &vn, OBJ_CASE_INSENSITIVE | OBJ_KERNEL_HANDLE, hp, &sd);
    if (NT_SUCCESS(ZwCreateKey(&hl, KEY_ALL_ACCESS, &oa, 0, NULL, 0, &disp))) {
        if (disp == REG_OPENED_EXISTING_KEY) (void)ZwSetSecurityObject(hl, DACL_SECURITY_INFORMATION, &sd);
        if (disp == REG_CREATED_NEW_KEY) {
            DsLedSetDw(hl, L"AllowGameLed", 0u);
            DsLedSetDw(hl, L"OwnerActive", 0u);
            DsLedSetDw(hl, L"OwnerBeat", 0u);
            DsLedSetDw(hl, L"TargetRgb", 0x0032C3FFu);
            DsLedSetDw(hl, L"PrevRgb", 0x0032C3FFu);
        }
        DsLedSetDw(hl, L"GameLedCount", 0u);
        DsLedSetDw(hl, L"GameLedRgb", 0u);
        DsLedCloseKey();
        gDsLedKey = hl;
    }
    ZwClose(hp);
}
static void DsLedRefreshFromReg(ULONGLONG nowMs)
{
    if (KeGetCurrentIrql() != PASSIVE_LEVEL) return;
    if (!gDsLedKey) return;
    gDsLedLastReadMs = nowMs;
    ULONG allow  = DsLedQueryDw(gDsLedKey, L"AllowGameLed", 0u) ? 1u : 0u;
    ULONG active = DsLedQueryDw(gDsLedKey, L"OwnerActive", 0u) ? 1u : 0u;
    ULONG beat   = DsLedQueryDw(gDsLedKey, L"OwnerBeat", 0u);
    ULONG trgb   = DsLedQueryDw(gDsLedKey, L"TargetRgb", 0x0032C3FFu) & 0xFFFFFFu;
    ULONG prgb   = DsLedQueryDw(gDsLedKey, L"PrevRgb", trgb) & 0xFFFFFFu;
    if (beat != gDsLedLastBeat) {
        gDsLedLastBeat = beat;
        gDsLedBeatMs = nowMs;
    }
    int alive = (active != 0u) && (gDsLedBeatMs > 0ULL) && (nowMs >= gDsLedBeatMs) && ((nowMs - gDsLedBeatMs) <= 10000ULL);
    if (allow != (ULONG)gDsLed.allow_game_led && gDsLedLogs < 32u) {
        gDsLedLogs++;
        LogF("dsled: allow_game_led=%u (owner_alive=%d)", allow, alive);
    }
    gDsLed.allow_game_led = (int)allow;
    gDsLed.owner_active = alive;
    gDsLed.target_rgb = trgb;
    gDsLed.prev_rgb = prgb;
}
static void DsLedPublishGameEvent(ULONGLONG nowMs, BOOLEAN force)
{
    if (KeGetCurrentIrql() != PASSIVE_LEVEL || !gDsLedKey) return;
    if (gDsLed.game_led_count == gDsLedLastGamePub) return;
    if (!force && gDsLedLastPubMs > 0ULL && nowMs >= gDsLedLastPubMs && (nowMs - gDsLedLastPubMs) < 150ULL) return;
    gDsLedLastPubMs = nowMs;
    gDsLedLastGamePub = gDsLed.game_led_count;
    DsLedSetDw(gDsLedKey, L"GameLedRgb", gDsLed.game_led_rgb & 0xFFFFFFu);
    DsLedSetDw(gDsLedKey, L"GameLedCount", gDsLed.game_led_count);
}
static NTSTATUS DoWrite(WDFREQUEST r)
{
    PIRP irp = WdfRequestWdmGetIrp(r); PIO_STACK_LOCATION s = IoGetCurrentIrpStackLocation(irp);
    BTHX_HCI_READ_WRITE_CONTEXT *w = (BTHX_HCI_READ_WRITE_CONTEXT *)s->Parameters.DeviceIoControl.Type3InputBuffer;
    ULONG inLen = s->Parameters.DeviceIoControl.InputBufferLength;
    if (!w || inLen < FIELD_OFFSET(BTHX_HCI_READ_WRITE_CONTEXT, Data) || w->DataLen > inLen - FIELD_OFFSET(BTHX_HCI_READ_WRITE_CONTEXT, Data) || w->DataLen > 4000)
        return STATUS_INVALID_PARAMETER;
    if (irp->UserBuffer && s->Parameters.DeviceIoControl.OutputBufferLength >= sizeof(ULONG)) *(ULONG *)irp->UserBuffer = 0;
    if (gStop) return STATUS_CANCELLED;
    if (!gXhci || !gRunning || !gSlot || !gEv.v) return STATUS_DEVICE_NOT_READY;
    LogHex("out", w->Type, w->Data, w->DataLen);
    if (w->Type == HciPacketCommand) {
        if (!gEp0.v || !gBuf) return STATUS_DEVICE_NOT_READY;
        UCHAR cmdCopy[260];
        const UCHAR *txCmd = w->Data;
        if (gMtkQuirks.enabled && w->DataLen <= sizeof(cmdCopy)) {
            RtlCopyMemory(cmdCopy, w->Data, w->DataLen);
            if (ps5_mtk_bt_filter_cmd(&gMtkQuirks, cmdCopy, w->DataLen))
                txCmd = cmdCopy;
        }
        ps5_enc_gate_on_cmd(&gEncGate, txCmd, w->DataLen);
        gNCmd++;
        if (Control(0x20, 0, 0, 0, (USHORT)w->DataLen, 0, txCmd, NULL)) {
            if (gStop) return STATUS_CANCELLED;
            if (Control(0x20, 0, 0, 0, (USHORT)w->DataLen, 0, txCmd, NULL) &&
                (gStop || RecoverController("ep0 timeout") || Control(0x20, 0, 0, 0, (USHORT)w->DataLen, 0, txCmd, NULL))) {
                return gStop ? STATUS_CANCELLED : STATUS_IO_DEVICE_ERROR;
            }
        }
        if (irp->UserBuffer && s->Parameters.DeviceIoControl.OutputBufferLength >= sizeof(ULONG)) *(ULONG *)irp->UserBuffer = w->DataLen;
        return STATUS_SUCCESS;
    }
    if (w->Type == HciPacketAclData) {
        if (!gOutBuf || !gBulkOut.v || !gDciBout) return STATUS_DEVICE_NOT_READY;
        gNAclOut++;
        RtlCopyMemory(gOutBuf, w->Data, w->DataLen);
        if (ps5_ds_bt_is_led_acl(gOutBuf, w->DataLen)) {
            ULONGLONG nowMs = KeQueryInterruptTime() / 10000ULL;
            if (gDsLedKey && (nowMs - gDsLedLastReadMs >= 250ULL)) DsLedRefreshFromReg(nowMs);
            USHORT ah = (USHORT)((gOutBuf[0] | ((USHORT)gOutBuf[1] << 8)) & 0x0FFFu);
            struct ps5_enc_slot *es = ps5_enc_find_handle(&gEncGate, ah, 0);
            int inGrace = (es && nowMs >= es->conn_ms && (nowMs - es->conn_ms) < PS5_DS_CONNECT_GRACE_MS) ? 1 : 0;
            unsigned int pktRgb = 0;
            int lact = ps5_ds_led_filter_acl(&gDsLed, gOutBuf, w->DataLen, inGrace, &pktRgb);
            if (lact == 1) {
                DsLedPublishGameEvent(nowMs, TRUE);
                if (gDsLedLogs < 32u) {
                    gDsLedLogs++;
                    LogF("dsled: game led write detected h=%04x rgb=%06x (allow=1)", ah, pktRgb);
                }
            } else if (lact == 2 && gDsLedLogs < 32u) {
                gDsLedLogs++;
                LogF("dsled: overrode game led h=%04x %06x -> %06x", ah, pktRgb, gDsLed.target_rgb & 0xFFFFFFu);
            }
        }
        ULONGLONG trb = RingPush(&gBulkOut, (ULONG)gOutBufPa, (ULONG)(gOutBufPa >> 32), w->DataLen, (1 << 10) | (1 << 5));
        KeMemoryBarrier(); XW(gDb + 4 * gSlot, gDciBout);
        TRB e; if (WaitEvent(32, gDciBout, 2000, &e)) { gNErr++; (void)RecoverController("acl out timeout"); return STATUS_IO_TIMEOUT; }
        (void)trb;
        if ((e.d[2] >> 24) != 1) return STATUS_IO_DEVICE_ERROR;
        if (irp->UserBuffer && s->Parameters.DeviceIoControl.OutputBufferLength >= sizeof(ULONG)) *(ULONG *)irp->UserBuffer = w->DataLen;
        return STATUS_SUCCESS;
    }
    return STATUS_NOT_SUPPORTED;
}
static void DrainWriteQueue(NTSTATUS st)
{
    WDFREQUEST r;
    if (!gWriteQ) return;
    while (NT_SUCCESS(WdfIoQueueRetrieveNextRequest(gWriteQ, &r)))
        WdfRequestCompleteWithInformation(r, st, 0);
}
static int DeferredBringUp(void);
static VOID PollThread(PVOID ctx)
{
    UNREFERENCED_PARAMETER(ctx);
    LARGE_INTEGER waitInt; waitInt.QuadPart = -10000; ULONG tick = 0, recFail = 0, healthyTicks = 0, lastDrop = 0, lastErr = 0;
    ULONGLONG lastActiveMs = 0;
    static const ULONG recBackoffMs[5] = { 1000, 2000, 4000, 8000, 15000 };
    KeSetPriorityThread(KeGetCurrentThread(), LOW_REALTIME_PRIORITY);
    ExSetTimerResolution(10000, TRUE);
    if (!gHwReady) {
        if (!gLog) { LogOpen(); if (gLog) LogF("==== ps5btx v0.10.18 log opened late (boot start: C: was not ready)"); }
        if (DeferredBringUp() != 0) {
            DrainWriteQueue(gStop ? STATUS_CANCELLED : STATUS_DEVICE_NOT_READY);
            LogF("poll: deferred bring-up did not complete (stop=%ld)", gStop);
            ExSetTimerResolution(0, FALSE);
            PsTerminateSystemThread(STATUS_SUCCESS);
            return;
        }
    }
    while (!gStop) {
        if (!gLog && tick % 1000 == 0) { LogOpen(); if (gLog) LogF("==== ps5btx v0.10.18 log opened late (boot start: C: was not ready)"); }
        if (!gXhci) { DrainWriteQueue(STATUS_DEVICE_NOT_READY); break; }
        if (!gRunning || !gSlot || !gOutBuf || !gBulkOut.v) {
            DrainWriteQueue(STATUS_DEVICE_NOT_READY);
            LogF("poll: controller/rings not active (run=%u slot=%u recFail=%u)", (unsigned)gRunning, gSlot, recFail);
            healthyTicks = 0;
            if (recFail < 5) {
                ULONG waitUs = recBackoffMs[recFail] * 1000UL;
                recFail++;
                if (RecoverController("controller down") == 0) continue;
                LogF("poll: recovery attempt %u/5 failed - backing off %u ms", recFail, waitUs / 1000UL);
                for (ULONG d = 0; d < waitUs / 100000UL && !gStop; d++) Sleep(100000);
                continue;
            }
            LogF("poll: recovery exhausted - stopping"); break;
        }
        WDFREQUEST r;
        TRB e;
        BOOLEAN didActivity = FALSE;
        while (NT_SUCCESS(WdfIoQueueRetrieveNextRequest(gWriteQ, &r))) {   /* v0.4: Information = sizeof(ULONG) (bytes written in the output) */
            while (EvPeek(&e)) Dispatch(&e);
            ArmEvent(); ArmAcl();
            NTSTATUS ws = DoWrite(r);
            WdfRequestCompleteWithInformation(r, ws, NT_SUCCESS(ws) ? sizeof(ULONG) : 0);
            while (EvPeek(&e)) Dispatch(&e);
            ArmEvent(); ArmAcl();
            didActivity = TRUE;
        }
        ArmEvent(); ArmAcl();
        while (EvPeek(&e)) { Dispatch(&e); didActivity = TRUE; }
        ULONGLONG nowMs = KeQueryInterruptTime() / 10000ULL;
        if (didActivity) lastActiveMs = nowMs;
        {
            FlushDeferredAcl(nowMs);
            if (!gDsLedKey && (tick % 1000 == 0)) DsLedEnsureKey();
            if (gDsLedKey && (nowMs - gDsLedLastReadMs >= 250ULL)) DsLedRefreshFromReg(nowMs);
            DsLedPublishGameEvent(nowMs, FALSE);
        }
        FlushPendingLkReply();
        ULONG st = OPR(4);
        ULONG psc = gPort ? OPR(0x400 + 0x10 * (gPort - 1)) : 0;
        if ((st & ((1 << 2) | (1 << 12))) || st == 0xFFFFFFFF || (gPort && (psc & 3) != 3)) {
            LogF("poll: controller/port fault (usbsts=%08x portsc=%08x recFail=%u)", st, psc, recFail);
            healthyTicks = 0;
            if (recFail < 5) {
                ULONG waitUs = recBackoffMs[recFail] * 1000UL;
                recFail++;
                if (RecoverController("poll fault") == 0) continue;
                DrainWriteQueue(STATUS_DEVICE_NOT_READY);
                LogF("poll: recovery attempt %u/5 failed - backing off %u ms", recFail, waitUs / 1000UL);
                for (ULONG d = 0; d < waitUs / 100000UL && !gStop; d++) Sleep(100000);
                continue;
            }
            DrainWriteQueue(STATUS_DEVICE_NOT_READY);
            LogF("poll: recovery exhausted - stopping"); break;
        }
        if (recFail > 0 && ++healthyTicks >= 30000) { recFail = 0; healthyTicks = 0; }
        while (gIoTrShown < gIoTrN && gIoTrShown < 32) { IOTR *t = &gIoTr[gIoTrShown];
            LogF("ioctl #%d: code %08x (fn %03x) major %u out %u in %u", gIoTrShown, t->code, (t->code >> 2) & 0xFFF, t->major, t->outLen, t->inLen); gIoTrShown++; }
        ++tick;
        if ((tick < 60000 && tick % 3000 == 0) ||
            (tick % 60000 == 0 && (gNDrop != lastDrop || gNErr != lastErr))) {
            lastDrop = gNDrop;
            lastErr = gNErr;
            LogF("stats: events %u acl in %u acl out %u cmds %u dropped %u errors %u | iw620 le_feat %u le_cmd %u lk_fix %u lk_cc %u | mtk conns %u inq %u lescan %u | encgate held %u rel %u to %u q %u | dsled ovr %u game %u | ioctl ver %d setver %d caps %d write %d read %d other %d last %08x major %d out %d in %d | fifo %u",
                 gNEv, gNAclIn, gNAclOut, gNCmd, gNDrop, gNErr,
                 gIwQuirks.masked_le_features, gIwQuirks.masked_le_cmds, gIwQuirks.lk_replied, gIwQuirks.lk_cc_absorbed,
                 gMtkQuirks.active_conns, gMtkQuirks.clamped_inquiries, gMtkQuirks.throttled_le_scans,
                 gEncGate.held_count, gEncGate.released_count, gEncGate.timeout_count, gDeferAclCount,
                 gDsLed.overridden_count, gDsLed.game_led_count,
                 gIoN[0], gIoN[1], gIoN[2], gIoN[3], gIoN[4], gIoOther, gIoLastCode, gIoLastSt, gIoLastOut, gIoLastIn, gFifoCount);
        }
        waitInt.QuadPart = (lastActiveMs > 0ULL && nowMs >= lastActiveMs && (nowMs - lastActiveMs) < 2000ULL) ? -5000 : -10000;
        KeWaitForSingleObject(&gWake, Executive, KernelMode, FALSE, &waitInt);
    }
    DrainWriteQueue(gStop ? STATUS_CANCELLED : STATUS_DEVICE_NOT_READY);
    ExSetTimerResolution(0, FALSE);
    PsTerminateSystemThread(STATUS_SUCCESS);
}

/* ------------------------------------------------------------------------------------------------ pre-BTHPORT GameOS BT sync */
typedef NTSTATUS (NTAPI *PFN_EX_GET_FW_ENV_VAR)(
    PUNICODE_STRING VariableName,
    LPGUID VendorGuid,
    PVOID Value,
    PULONG ValueLength,
    PULONG Attributes
);

static int ReadLocalBdAddr(UCHAR outMac[6])
{
    static const UCHAR cmd[3] = { 0x09u, 0x10u, 0x00u }; /* HCI_Read_BD_ADDR */
    TRB ev;
    int rc = -1;
    if (!gRunning || !gSlot || !gEp0.v || !gBuf || !gEv.v || !gEvBuf || !gDciInt) return -1;
    gBdAddrProbeGot = FALSE;
    RtlZeroMemory(gBdAddrProbeMac, sizeof(gBdAddrProbeMac));
    gBdAddrProbeActive = TRUE;
    ArmEvent();
    if (!Control(0x20, 0, 0, 0, 3, 0, cmd, NULL)) {
        for (int tries = 0; tries < 8 && !gBdAddrProbeGot; tries++) {
            ArmEvent();
            if (WaitEvent(32, gDciInt, 400, &ev)) break;
            Dispatch(&ev);
        }
        if (gBdAddrProbeGot) {
            RtlCopyMemory(outMac, gBdAddrProbeMac, 6);
            rc = 0;
        }
    }
    gBdAddrProbeActive = FALSE;
    return rc;
}

static NTSTATUS RegCreatePath(PCWSTR path, PHANDLE outH)
{
    WCHAR tmp[260];
    size_t len = 0;
    *outH = NULL;
    if (!NT_SUCCESS(RtlStringCchCopyW(tmp, 260, path))) return STATUS_NAME_TOO_LONG;
    if (!NT_SUCCESS(RtlStringCchLengthW(tmp, 260, &len)) || len == 0) return STATUS_INVALID_PARAMETER;

    /* Walk path segments starting after \Registry\Machine\ so missing parents are created safely. */
    size_t slashes = 0;
    for (size_t i = 0; i <= len; i++) {
        if (tmp[i] == L'\\' || tmp[i] == L'\0') {
            slashes++;
            if (slashes < 4) continue; /* skip \Registry\Machine */
            if (i == 0 || tmp[i - 1] == L'\\') continue;
            WCHAR saved = tmp[i];
            tmp[i] = L'\0';
            UNICODE_STRING us;
            OBJECT_ATTRIBUTES oa;
            HANDLE h = NULL;
            ULONG disp = 0;
            RtlInitUnicodeString(&us, tmp);
            InitializeObjectAttributes(&oa, &us, OBJ_KERNEL_HANDLE | OBJ_CASE_INSENSITIVE, NULL, NULL);
            NTSTATUS st = ZwCreateKey(&h, KEY_ALL_ACCESS, &oa, 0, NULL, REG_OPTION_NON_VOLATILE, &disp);
            tmp[i] = saved;
            if (!NT_SUCCESS(st)) return st;
            if (saved == L'\0') { *outH = h; return STATUS_SUCCESS; }
            ZwClose(h);
        }
    }
    return STATUS_INVALID_PARAMETER;
}

static BOOLEAN RegKeyExists(PCWSTR path)
{
    UNICODE_STRING us;
    OBJECT_ATTRIBUTES oa;
    HANDLE h = NULL;
    RtlInitUnicodeString(&us, path);
    InitializeObjectAttributes(&oa, &us, OBJ_KERNEL_HANDLE | OBJ_CASE_INSENSITIVE, NULL, NULL);
    if (!NT_SUCCESS(ZwOpenKey(&h, KEY_READ, &oa))) return FALSE;
    ZwClose(h);
    return TRUE;
}

static void RegSetDword(HANDLE h, PCWSTR name, ULONG val)
{
    UNICODE_STRING vn;
    RtlInitUnicodeString(&vn, name);
    (void)ZwSetValueKey(h, &vn, 0, REG_DWORD, &val, sizeof(val));
}

static void RegSetQword(HANDLE h, PCWSTR name, ULONGLONG val)
{
    UNICODE_STRING vn;
    RtlInitUnicodeString(&vn, name);
    (void)ZwSetValueKey(h, &vn, 0, REG_QWORD, &val, sizeof(val));
}

static void RegSetBin(HANDLE h, PCWSTR name, const void *data, ULONG len)
{
    UNICODE_STRING vn;
    RtlInitUnicodeString(&vn, name);
    (void)ZwSetValueKey(h, &vn, 0, REG_BINARY, (PVOID)data, len);
}

static void RegSetEmptySz(HANDLE h, PCWSTR name)
{
    static const WCHAR empty = L'\0';
    UNICODE_STRING vn;
    RtlInitUnicodeString(&vn, name);
    (void)ZwSetValueKey(h, &vn, 0, REG_SZ, (PVOID)&empty, sizeof(empty));
}

static int FindSingleAdapterKeyMac(UCHAR outMac[6])
{
    UNICODE_STRING us;
    OBJECT_ATTRIBUTES oa;
    HANDLE hKeys = NULL;
    ULONG found = 0;
    UCHAR candidate[6] = { 0 };
    RtlInitUnicodeString(&us, L"\\Registry\\Machine\\SYSTEM\\CurrentControlSet\\Services\\BTHPORT\\Parameters\\Keys");
    InitializeObjectAttributes(&oa, &us, OBJ_KERNEL_HANDLE | OBJ_CASE_INSENSITIVE, NULL, NULL);
    if (!NT_SUCCESS(ZwOpenKey(&hKeys, KEY_ENUMERATE_SUB_KEYS, &oa))) return -1;
    for (ULONG idx = 0; idx < 16; idx++) {
        UCHAR buf[128];
        ULONG retLen = 0;
        NTSTATUS st = ZwEnumerateKey(hKeys, idx, KeyBasicInformation, buf, sizeof(buf) - sizeof(WCHAR), &retLen);
        if (!NT_SUCCESS(st)) break;
        PKEY_BASIC_INFORMATION info = (PKEY_BASIC_INFORMATION)buf;
        if (info->NameLength == 12u * sizeof(WCHAR)) {
            UCHAR tmp[6];
            if (ps5_bt_parse_mac_w(info->Name, 12u, tmp)) {
                RtlCopyMemory(candidate, tmp, 6);
                found++;
            }
        }
    }
    ZwClose(hKeys);
    if (found == 1u) {
        RtlCopyMemory(outMac, candidate, 6);
        return 0;
    }
    return -1;
}

static void SyncGameOsBtPairings(void)
{
    static const GUID kPswGuid = { 0x5efc5ae0u, 0xb753u, 0x4f7au, { 0xa6u, 0x62u, 0xe3u, 0x4du, 0x15u, 0xa6u, 0xd8u, 0xe5u } };
    UNICODE_STRING fnName, varName;
    RtlInitUnicodeString(&fnName, L"ExGetFirmwareEnvironmentVariable");
    PFN_EX_GET_FW_ENV_VAR pGetVar = (PFN_EX_GET_FW_ENV_VAR)(ULONG_PTR)MmGetSystemRoutineAddress(&fnName);
    if (!pGetVar) {
        LogF("btsync: ExGetFirmwareEnvironmentVariable unavailable");
        return;
    }

    UCHAR localMac[6] = { 0 };
    if (ReadLocalBdAddr(localMac) != 0 && FindSingleAdapterKeyMac(localMac) != 0) {
        LogF("btsync: local BT MAC unavailable; skipping pre-BTHPORT sync");
        return;
    }
    RtlCopyMemory(gLocalBtMac, localMac, 6);
    gLocalBtMacValid = TRUE;

    ULONG bufLen = 4096u;
#pragma clang diagnostic push
#pragma clang diagnostic ignored "-Wdeprecated-declarations"
    UCHAR *buf = (UCHAR *)ExAllocatePoolWithTag(NonPagedPoolNx, bufLen, TAG);
#pragma clang diagnostic pop
    if (!buf) return;
    RtlZeroMemory(buf, bufLen);

    RtlInitUnicodeString(&varName, L"PswBtPairings");
    GUID guidCopy = kPswGuid;
    ULONG attrs = 0;
    NTSTATUS st = pGetVar(&varName, &guidCopy, buf, &bufLen, &attrs);
    if (!NT_SUCCESS(st) || bufLen < PS5_BT_HDR_SIZE) {
        RtlSecureZeroMemory(buf, 4096u);
        ExFreePoolWithTag(buf, TAG);
        return;
    }

    const struct ps5_bt_handoff *h = (const struct ps5_bt_handoff *)buf;
    if (ps5_bt_handoff_validate(h, bufLen) == 0u) {
        LogF("btsync: invalid PswBtPairings blob (len=%u)", bufLen);
        RtlSecureZeroMemory(buf, 4096u);
        ExFreePoolWithTag(buf, TAG);
        return;
    }

    WCHAR localW[13];
    ps5_bt_format_mac_w(localMac, localW);
    ULONG synced = 0, hidVc = 0;

    for (ULONG i = 0; i < h->count; i++) {
        const struct ps5_bt_entry *e = &h->entries[i];
        if (e->key_type != 4u || !ps5_bt_mac_valid(e->peer) || ps5_bt_mac_equal(e->peer, localMac) ||
            !ps5_bt_key_valid(e->key) || e->dev_class == 0u || e->dev_class > 0xFFFFFFu ||
            e->name_len == 0u || e->name_len >= PS5_BT_NAME_MAX) {
            continue;
        }

        CHAR nameCopy[PS5_BT_NAME_MAX];
        RtlZeroMemory(nameCopy, sizeof(nameCopy));
        RtlCopyMemory(nameCopy, e->name, e->name_len);
        nameCopy[PS5_BT_NAME_MAX - 1] = '\0';

        WCHAR peerW[13];
        ps5_bt_format_mac_w(e->peer, peerW);

        /* 1. Pre-seed HIDBTH VirtuallyCabled=1 so HidBthStartDevice enters LISTENING (State=3)
         *    and never fires the 26s Event 4 auto-unpair timer. */
        if (ps5_bt_is_hid_class(e->dev_class)) {
            WCHAR hidPath[260];
            if (NT_SUCCESS(RtlStringCchPrintfW(
                    hidPath, 260,
                    L"\\Registry\\Machine\\SYSTEM\\CurrentControlSet\\Services\\HIDBTH\\Parameters\\Devices\\%s%s",
                    localW, peerW))) {
                HANDLE hHid = NULL;
                if (NT_SUCCESS(RegCreatePath(hidPath, &hHid))) {
                    RegSetDword(hHid, L"ConnectionAuthenticated", 1u);
                    RegSetDword(hHid, L"VirtuallyCabled", 1u);
                    ZwClose(hHid);
                    hidVc++;
                }
            }
        }

        WCHAR sfPath[260];
        if (!NT_SUCCESS(RtlStringCchPrintfW(
                sfPath, 260,
                L"\\Registry\\Machine\\SYSTEM\\CurrentControlSet\\Services\\BTHPORT\\Parameters\\Devices\\%s\\ServicesFor%s",
                peerW, localW))) {
            continue;
        }

        USHORT dsPid = ps5_bt_detect_dualsense_pid(nameCopy);
        BOOLEAN alreadyPaired = RegKeyExists(sfPath);
        if (dsPid == 0u && !alreadyPaired) {
            continue;
        }

        /* 2. Write 16-byte GameOS BR/EDR link key BEFORE bthport.sys starts (never log key bytes!). */
        WCHAR keysPath[260];
        if (NT_SUCCESS(RtlStringCchPrintfW(
                keysPath, 260,
                L"\\Registry\\Machine\\SYSTEM\\CurrentControlSet\\Services\\BTHPORT\\Parameters\\Keys\\%s",
                localW))) {
            HANDLE hKeys = NULL;
            if (NT_SUCCESS(RegCreatePath(keysPath, &hKeys))) {
                RegSetBin(hKeys, peerW, e->key, 16u);
                ZwClose(hKeys);
            }
        }

        /* 3. For DualSense / DualSense Edge: seed BTHPORT device metadata, exact SDP records, and ServicesFor. */
        if (dsPid != 0u) {
            WCHAR devPath[260];
            if (NT_SUCCESS(RtlStringCchPrintfW(
                    devPath, 260,
                    L"\\Registry\\Machine\\SYSTEM\\CurrentControlSet\\Services\\BTHPORT\\Parameters\\Devices\\%s",
                    peerW))) {
                HANDLE hDev = NULL;
                if (NT_SUCCESS(RegCreatePath(devPath, &hDev))) {
                    static const UCHAR friendlyZero = 0u;
                    RegSetBin(hDev, L"Name", nameCopy, (ULONG)e->name_len + 1u);
                    RegSetBin(hDev, L"FriendlyName", &friendlyZero, 1u);
                    RegSetDword(hDev, L"COD", e->dev_class);
                    RegSetDword(hDev, L"VID", PS5_DUALSENSE_VID);
                    RegSetDword(hDev, L"PID", dsPid);
                    RegSetDword(hDev, L"VIDType", 2u);
                    RegSetDword(hDev, L"Version", 0u);
                    RegSetDword(hDev, L"ManufacturerId", 70u);
                    RegSetDword(hDev, L"LmpVersion", 10u);
                    RegSetDword(hDev, L"LmpSubversion", 0u);
                    RegSetDword(hDev, L"LocalEvaldIoCap", 1u);
                    RegSetDword(hDev, L"DibServiceVersion", 131072u);
                    RegSetQword(hDev, L"HostSupportedFeaturesMap", 1ULL);
                    ZwClose(hDev);
                }

                UCHAR pnpCached[PS5_DUALSENSE_SDP_PNPC_LEN];
                UCHAR pnpDyn[PS5_DUALSENSE_SDP_PNPD_LEN];
                ps5_bt_patch_pnp_sdp(pnpCached, pnpDyn, dsPid);

                WCHAR subPath[260];
                HANDLE hSub = NULL;
                if (NT_SUCCESS(RtlStringCchPrintfW(subPath, 260, L"%s\\CachedServices", devPath)) &&
                    NT_SUCCESS(RegCreatePath(subPath, &hSub))) {
                    RegSetBin(hSub, L"00010001", PS5_DUALSENSE_SDP_HID, PS5_DUALSENSE_SDP_HID_LEN);
                    RegSetBin(hSub, L"00010002", pnpCached, PS5_DUALSENSE_SDP_PNPC_LEN);
                    ZwClose(hSub);
                }
                if (NT_SUCCESS(RtlStringCchPrintfW(subPath, 260, L"%s\\DynamicCachedServices", devPath)) &&
                    NT_SUCCESS(RegCreatePath(subPath, &hSub))) {
                    RegSetBin(hSub, L"00010001", PS5_DUALSENSE_SDP_HID, PS5_DUALSENSE_SDP_HID_LEN);
                    RegSetBin(hSub, L"00010002", pnpDyn, PS5_DUALSENSE_SDP_PNPD_LEN);
                    ZwClose(hSub);
                }
            }

            HANDLE hSf = NULL;
            if (NT_SUCCESS(RegCreatePath(sfPath, &hSf))) {
                RegSetDword(hSf, L"SSP Paired", 1u);
                RegSetDword(hSf, L"SSP MITM Protected", 0u);
                RegSetDword(hSf, L"SSP Supported", 1u);
                RegSetDword(hSf, L"AuthenticationRequirements", 0u);
                RegSetDword(hSf, L"RemoteAuthenticationRequirements", 4u);
                RegSetDword(hSf, L"IoCapability", 3u);
                RegSetDword(hSf, L"BasebandSupport", 16384u);
                RegSetDword(hSf, L"BRFlags", 0u);
                RegSetDword(hSf, L"BRExtendedDeviceInfoFlags", 0u);
                ZwClose(hSf);
            }

            UCHAR svcName[256];
            RtlZeroMemory(svcName, sizeof(svcName));
            RtlCopyMemory(svcName, nameCopy, e->name_len);
            WCHAR svcPath[260];
            HANDLE hSvc = NULL;
            if (NT_SUCCESS(RtlStringCchPrintfW(svcPath, 260, L"%s\\{00001124-0000-1000-8000-00805f9b34fb}", sfPath)) &&
                NT_SUCCESS(RegCreatePath(svcPath, &hSvc))) {
                RegSetDword(hSvc, L"Instance", 1u);
                ZwClose(hSvc);
            }
            if (NT_SUCCESS(RtlStringCchPrintfW(svcPath, 260, L"%s\\{00001124-0000-1000-8000-00805f9b34fb}\\C00000000", sfPath)) &&
                NT_SUCCESS(RegCreatePath(svcPath, &hSvc))) {
                RegSetBin(hSvc, L"PriLangServiceName", svcName, sizeof(svcName));
                RegSetEmptySz(hSvc, L"DeviceString");
                RegSetDword(hSvc, L"CounterInstanceId", 0u);
                RegSetDword(hSvc, L"Enabled", 1u);
                ZwClose(hSvc);
            }

            UCHAR zeroName[256];
            RtlZeroMemory(zeroName, sizeof(zeroName));
            if (NT_SUCCESS(RtlStringCchPrintfW(svcPath, 260, L"%s\\{00001200-0000-1000-8000-00805f9b34fb}", sfPath)) &&
                NT_SUCCESS(RegCreatePath(svcPath, &hSvc))) {
                RegSetDword(hSvc, L"Instance", 1u);
                ZwClose(hSvc);
            }
            if (NT_SUCCESS(RtlStringCchPrintfW(svcPath, 260, L"%s\\{00001200-0000-1000-8000-00805f9b34fb}\\C00000000", sfPath)) &&
                NT_SUCCESS(RegCreatePath(svcPath, &hSvc))) {
                RegSetBin(hSvc, L"PriLangServiceName", zeroName, sizeof(zeroName));
                RegSetEmptySz(hSvc, L"DeviceString");
                RegSetDword(hSvc, L"CounterInstanceId", 0u);
                RegSetDword(hSvc, L"Enabled", 1u);
                ZwClose(hSvc);
            }
        } else {
            HANDLE hSf = NULL;
            if (NT_SUCCESS(RegCreatePath(sfPath, &hSf))) {
                RegSetDword(hSf, L"SSP Paired", 1u);
                ZwClose(hSf);
            }
        }
        synced++;
    }

    ULONG totalEntries = h->count;
    RtlSecureZeroMemory(buf, 4096u);
    ExFreePoolWithTag(buf, TAG);
    LogF("btsync: adapter=%02x%02x%02x%02x%02x%02x entries=%u synced=%u hid_vc=%u",
         localMac[0], localMac[1], localMac[2], localMac[3], localMac[4], localMac[5],
         totalEntries, synced, hidVc);
}

/* ------------------------------------------------------------------------------------------------ PDO (BthX) */
static VOID PdoIoctl(WDFQUEUE q, WDFREQUEST r, size_t outLen, size_t inLen, ULONG code)
{
    UNREFERENCED_PARAMETER(q);
    PIRP irp = WdfRequestWdmGetIrp(r); PIO_STACK_LOCATION s = IoGetCurrentIrpStackLocation(irp);
    ULONG fn = (code >> 2) & 0xFFF;
    if (fn >= 0x100 && fn <= 0x104) InterlockedIncrement(&gIoN[fn - 0x100]); else InterlockedIncrement(&gIoOther);
    InterlockedExchange(&gIoLastCode, (LONG)code); InterlockedExchange(&gIoLastOut, (LONG)outLen); InterlockedExchange(&gIoLastIn, (LONG)inLen);
    InterlockedExchange(&gIoLastSt, (LONG)s->MajorFunction);
    { LONG k = InterlockedIncrement(&gIoTrN) - 1; if (k < 32) { gIoTr[k].code = code; gIoTr[k].major = s->MajorFunction; gIoTr[k].outLen = (ULONG)outLen; gIoTr[k].inLen = (ULONG)inLen; gIoTr[k].st = 0x7FFFFFFF; } }
    switch (code) {
    case IOCTL_BTHX_GET_VERSION: {
        BTHX_VERSION *v = (BTHX_VERSION *)irp->UserBuffer;
        if (!v || outLen < sizeof *v) { WdfRequestComplete(r, STATUS_BUFFER_TOO_SMALL); return; }
        v->Version = BTHX_DDI_VERSION_1; WdfRequestCompleteWithInformation(r, STATUS_SUCCESS, sizeof *v); return; }
    case IOCTL_BTHX_SET_VERSION: {
        BTHX_VERSION *v = (BTHX_VERSION *)s->Parameters.DeviceIoControl.Type3InputBuffer;
        LogF("bthx: set version %u", v ? v->Version : 0);
        WdfRequestComplete(r, v && v->Version == BTHX_DDI_VERSION_1 ? STATUS_SUCCESS : STATUS_NOT_SUPPORTED); return; }
    case IOCTL_BTHX_QUERY_CAPABILITIES: {
        BTHX_CAPABILITIES *c = (BTHX_CAPABILITIES *)irp->UserBuffer;
        if (!c || outLen < sizeof *c) { WdfRequestComplete(r, STATUS_BUFFER_TOO_SMALL); return; }
        RtlZeroMemory(c, sizeof *c); c->MaxAclTransferInSize = ACL_IN_MAX;
        /* v0.6: BthMini (10.0.26100) rejects anything but ScoSupportHCIBypass with exactly 1 SCO channel and an ACL size >= 0x103
         * (checks after IOCTL_BTHX_QUERY_CAPABILITIES) - Code 10 otherwise. SCO itself is not carried (no isochronous endpoints). */
        c->ScoSupport = ScoSupportHCIBypass; c->MaxScoChannels = 1;
        LogF("bthx: capabilities queried");
        WdfRequestCompleteWithInformation(r, STATUS_SUCCESS, sizeof *c); return; }
    case IOCTL_BTHX_WRITE_HCI:
        if (gStop || !gXhci || !NT_SUCCESS(WdfRequestForwardToIoQueue(r, gWriteQ))) WdfRequestComplete(r, STATUS_DEVICE_NOT_READY);
        else KeSetEvent(&gWake, 0, FALSE);
        return;
    case IOCTL_BTHX_READ_HCI: {   /* v0.4: input ULONG = packet type wanted (2 ACL, 4 event), output = context */
        ULONG want = (s->Parameters.DeviceIoControl.Type3InputBuffer && inLen >= sizeof(ULONG)) ? *(ULONG *)s->Parameters.DeviceIoControl.Type3InputBuffer : HciPacketEvent;
        FIFO *f = want == HciPacketAclData ? &gFifoAcl : &gFifoEv; WDFQUEUE rq = want == HciPacketAclData ? gReadAclQ : gReadEvQ;
        KIRQL ql; KeAcquireSpinLock(&gFifoLock, &ql);
        if (f->count) {
            PKT p = f->p[f->head]; f->head = (f->head + 1) % FIFO_N; f->count--;   /* copy out, then complete without the lock */
            KeReleaseSpinLock(&gFifoLock, ql);
            FillRead(r, p.type, p.data, p.len); return;
        }
        NTSTATUS st = WdfRequestForwardToIoQueue(r, rq);
        KeReleaseSpinLock(&gFifoLock, ql);
        if (!NT_SUCCESS(st)) WdfRequestComplete(r, st);
        return; }
    default:
        WdfRequestComplete(r, STATUS_INVALID_DEVICE_REQUEST);
    }
}
static NTSTATUS CreatePdo(WDFDEVICE fdo)
{
    if (gPdo) return STATUS_SUCCESS;
    DECLARE_CONST_UNICODE_STRING(devId, L"PS5BT\\BTHX");
    DECLARE_CONST_UNICODE_STRING(hwId, L"MS_BTHX_BTHMINI");
    DECLARE_CONST_UNICODE_STRING(instId, L"0");
    DECLARE_CONST_UNICODE_STRING(text, L"PS5 Bluetooth");
    DECLARE_CONST_UNICODE_STRING(loc, L"Salina USB");
    PWDFDEVICE_INIT init = WdfPdoInitAllocate(fdo); NTSTATUS st;
    if (!init) return STATUS_INSUFFICIENT_RESOURCES;
    WdfDeviceInitSetDeviceType(init, FILE_DEVICE_BLUETOOTH);
    if (!NT_SUCCESS(st = WdfPdoInitAssignDeviceID(init, &devId)) || !NT_SUCCESS(st = WdfPdoInitAddHardwareID(init, &hwId)) ||
        !NT_SUCCESS(st = WdfPdoInitAssignInstanceID(init, &instId)) ||
        !NT_SUCCESS(st = WdfPdoInitAddDeviceText(init, &text, &loc, 0x409))) { WdfDeviceInitFree(init); return st; }
    WdfPdoInitSetDefaultLocale(init, 0x409);
    if (!NT_SUCCESS(st = WdfDeviceCreate(&init, WDF_NO_OBJECT_ATTRIBUTES, &gPdo))) { if (init) WdfDeviceInitFree(init); return st; }
    WDF_IO_QUEUE_CONFIG qc; WDF_IO_QUEUE_CONFIG_INIT_DEFAULT_QUEUE(&qc, WdfIoQueueDispatchParallel);
    qc.EvtIoInternalDeviceControl = PdoIoctl; qc.EvtIoDeviceControl = PdoIoctl;   /* v0.2: both (BthMini uses IRP_MJ_DEVICE_CONTROL) */
    qc.PowerManaged = WdfFalse;   /* v0.5: BthMini sends IOCTL_BTHX_GET_VERSION synchronously before the PDO is in D0 (AddDevice/early
                                   * start) - a power-managed queue holds it until D0, which never comes: deadlock (install, boot and
                                   * removal hung, 0x9F). The transport answers at any time; the controller is up before the PDO exists. */
    if (!NT_SUCCESS(st = WdfIoQueueCreate(gPdo, &qc, WDF_NO_OBJECT_ATTRIBUTES, WDF_NO_HANDLE))) return st;
    WDF_IO_QUEUE_CONFIG_INIT(&qc, WdfIoQueueDispatchManual); qc.PowerManaged = WdfFalse;   /* v0.5 */
    if (!NT_SUCCESS(st = WdfIoQueueCreate(gPdo, &qc, WDF_NO_OBJECT_ATTRIBUTES, &gReadEvQ))) return st;
    if (!NT_SUCCESS(st = WdfIoQueueCreate(gPdo, &qc, WDF_NO_OBJECT_ATTRIBUTES, &gReadAclQ))) return st;
    if (!NT_SUCCESS(st = WdfIoQueueCreate(gPdo, &qc, WDF_NO_OBJECT_ATTRIBUTES, &gWriteQ))) return st;
    WDF_DEVICE_PNP_CAPABILITIES pc; WDF_DEVICE_PNP_CAPABILITIES_INIT(&pc); pc.Removable = WdfFalse; pc.SurpriseRemovalOK = WdfTrue;
    pc.UniqueID = WdfTrue; pc.Address = 0; pc.UINumber = 0; WdfDeviceSetPnpCapabilities(gPdo, &pc);
    st = WdfFdoAddStaticChild(fdo, gPdo);
    if (!NT_SUCCESS(st)) { WdfObjectDelete(gPdo); gPdo = NULL; }
    return st;
}

/* ------------------------------------------------------------------------------------------------ FDO */
static void FreeAll(void)
{
    FreeRings();
    if (gXhci) { MmUnmapIoSpace((PVOID)gXhci, gXhciLen); gXhci = NULL; }
    if (gSpBar2) { MmUnmapIoSpace((PVOID)gSpBar2, 4096); gSpBar2 = NULL; }
    if (gSpBar2Gate) { MmUnmapIoSpace((PVOID)gSpBar2Gate, 4096); gSpBar2Gate = NULL; }
    if (gSpBar4) { MmUnmapIoSpace((PVOID)gSpBar4, 0x24000); gSpBar4 = NULL; }
}
static int BringUpController(void)
{
    EnsurePci9108();
    if (PhyInit() || XhciStart() || DeviceUp(0)) {
        if (XR(0) == 0xFFFFFFFF) {
            LogF("start: BAR0 unreadable - skipping port power cycle retry");
            FreeRings();
            return -1;
        }
        LogF("start: initial DeviceUp(0) failed - retrying with port power cycle");
        FreeRings();
        if (PhyInit() || XhciStart() || DeviceUp(1)) { LogF("start failed"); FreeRings(); return -1; }
    }
    if (gVid == 0x0E8D) MtkBtInit(1);
    if (!gRunning || !gSlot || !gOutBuf || !gBulkOut.v || !gEp0.v || !gBuf) {
        LogF("start: controller/rings incomplete after bt init");
        FreeRings();
        return -1;
    }
    {
        ULONG leFix = RegReadDword(L"Iw620LeFix", 1u);
        ULONG lkFix = RegReadDword(L"Iw620LinkKeyFix", 1u);
        ps5_iw620_bt_init(&gIwQuirks, gVid, gPid, leFix != 0, lkFix != 0);
        ps5_mtk_bt_init(&gMtkQuirks, gVid, RegReadDword(L"MtkSearchGuard", 1u) != 0);
        if (gMtkQuirks.enabled)
            LogF("mtk search/coex guard enabled (vid=%04x pid=%04x)", gVid, gPid);
        ps5_enc_gate_init(&gEncGate);
        ps5_bt_hid_cache_init(&gHidPeers);
        gLocalBtMacValid = FALSE;
        ps5_ds_led_policy_init(&gDsLed);
        gDsLedLastBeat = gDsLedLastGamePub = gDsLedLogs = 0;
        gDsLedBeatMs = gDsLedLastReadMs = gDsLedLastPubMs = 0;
        DsLedEnsureKey();
        ClearDeferredAcl();
        gEncGateLogs = 0;
        if (gIwQuirks.enabled_le || gIwQuirks.enabled_lk)
            LogF("iw620 quirks enabled: le=%d linkkey=%d (vid=%04x pid=%04x)",
                 gIwQuirks.enabled_le, gIwQuirks.enabled_lk, gVid, gPid);
    }
    SyncGameOsBtPairings();
    gFifoEv.head = gFifoEv.count = gFifoAcl.head = gFifoAcl.count = 0;
    return 0;
}
static int DeferredBringUp(void)
{
    ULONG elapsed = 0;
    ULONG readyTries = 0;
    BOOLEAN didFallback = FALSE;
    while (!gStop && elapsed < 20000u) {
        if (!gLog && (elapsed % 1000u) == 0u) {
            LogOpen();
            if (gLog) LogF("==== ps5btx v0.10.18 log opened late (deferred bring-up at %u ms)", elapsed);
        }
        if (!SalinaXhciReady()) {
            if (elapsed >= 15000u && !didFallback) {
                SalinaInitXhciFallback();
                didFallback = TRUE;
                Sleep(50000);
                elapsed += 50u;
                continue;
            }
            Sleep(100000); /* v0.10.17: match elapsed += 100u (was 400 ms stretching 20s wait to 80s) */
            elapsed += 100u;
            continue;
        }
        Sleep(200000);
        elapsed += 200u;
        if (gStop) return -1;
        if (!SalinaXhciReady()) continue;
        LogF("deferred: Salina ready at %u ms (clk=%08x pwr=%08x glb=%08x qui=%08x gate=%08x rst=%08x cap0=%08x)",
             elapsed, Sp4R(0x74cc), Sp4R(0x7c1c), Sp4R(0x7c08), Sp4R(0x22000), Sp2GateR(0x20), Sp2R(0x24), XR(0));
        if (BringUpController() == 0) {
            NTSTATUS st = CreatePdo(gFdo);
            LogF("bthx child (deferred after %u ms): %08x", elapsed, st);
            if (NT_SUCCESS(st)) { gHwReady = TRUE; return 0; }
            FreeRings();
            return -1;
        }
        FreeRings();
        readyTries++;
        if (readyTries >= 3u && !didFallback) {
            SalinaInitXhciFallback();
            didFallback = TRUE;
        }
        Sleep(500000);
        elapsed += 500u;
    }
    LogF("deferred: timed out after %u ms (clk=%08x pwr=%08x glb=%08x qui=%08x gate=%08x rst=%08x cap0=%08x)",
         elapsed,
         gSpBar4 ? Sp4R(0x74cc) : 0xFFFFFFFFu,
         gSpBar4 ? Sp4R(0x7c1c) : 0xFFFFFFFFu,
         gSpBar4 ? Sp4R(0x7c08) : 0xFFFFFFFFu,
         gSpBar4 ? Sp4R(0x22000) : 0xFFFFFFFFu,
         gSpBar2Gate ? Sp2GateR(0x20) : 0xFFFFFFFFu,
         gSpBar2 ? Sp2R(0x24) : 0xFFFFFFFFu,
         gXhci ? XR(0) : 0xFFFFFFFFu);
    return -1;
}
static NTSTATUS PrepareHw(WDFDEVICE dev, WDFCMRESLIST raw, WDFCMRESLIST tr)
{
    UNREFERENCED_PARAMETER(raw);
    LogOpen(); LogF("==== ps5btx v0.10.18 start");
    gHwReady = FALSE;
    for (ULONG i = 0; i < WdfCmResourceListGetCount(tr); i++) {
        PCM_PARTIAL_RESOURCE_DESCRIPTOR d = WdfCmResourceListGetDescriptor(tr, i);
        if (d->Type == CmResourceTypeMemory && !gXhci && d->u.Memory.Length >= 0x130000) {
            gXhciLen = d->u.Memory.Length; gXhci = (volatile UCHAR *)MmMapIoSpace(d->u.Memory.Start, gXhciLen, MmNonCached);
            LogF("bar0 %I64x length %x", d->u.Memory.Start.QuadPart, gXhciLen);
        }
    }
    if (!gXhci) { LogF("no BAR0 resource"); return STATUS_DEVICE_CONFIGURATION_ERROR; }
    volatile UCHAR *sc = FindSpcie(); if (!sc) { LogF("SPCIE 104D:9107 not found"); FreeAll(); return STATUS_DEVICE_CONFIGURATION_ERROR; }
    ULONGLONG s2 = CfgBar(sc, 2), s4 = CfgBar(sc, 4); MmUnmapIoSpace((PVOID)sc, 4096);
    PHYSICAL_ADDRESS pa;
    pa.QuadPart = (LONGLONG)(s2 + 0x180000); gSpBar2 = (volatile UCHAR *)MmMapIoSpace(pa, 4096, MmNonCached);
    pa.QuadPart = (LONGLONG)(s2 + 0x144000); gSpBar2Gate = (volatile UCHAR *)MmMapIoSpace(pa, 4096, MmNonCached);
    pa.QuadPart = (LONGLONG)s4; gSpBar4 = (volatile UCHAR *)MmMapIoSpace(pa, 0x24000, MmNonCached);
    if (!gSpBar2 || !gSpBar2Gate || !gSpBar4) { FreeAll(); return STATUS_INSUFFICIENT_RESOURCES; }
    { PHYSICAL_ADDRESS lp; lp.QuadPart = 0x9bf40; volatile ULONG *p = (volatile ULONG *)MmMapIoSpace(lp, 16, MmNonCached);
      gLenWord = p ? p[1] : 0xFFFFFFFF; if (p) MmUnmapIoSpace((PVOID)p, 16); }   /* Linux: (word >> 8n) & 0x1f, no plausibility check */
    { ULONG rev = (*(volatile ULONG *)(gSpBar4 + 0x4000)) >> 24; gChip = (rev >= 0x11 && rev <= 0x1F) ? (rev << 16) : 0; }   /* spcie_probe: 0x11=3-port, 0x12+=1-port */
    LogF("salina chip %06x trace length word %08x", gChip, gLenWord);
    if (!gChip) { FreeAll(); return STATUS_DEVICE_CONFIGURATION_ERROR; }
    LogF("salina state: clk=%08x pwr=%08x glb=%08x qui=%08x gate=%08x rst=%08x cap0=%08x",
         Sp4R(0x74cc), Sp4R(0x7c1c), Sp4R(0x7c08), Sp4R(0x22000), Sp2GateR(0x20), Sp2R(0x24), XR(0));
    if (SalinaXhciReady() && BringUpController() == 0) {
        NTSTATUS st = CreatePdo(dev);
        LogF("bthx child: %08x", st);
        if (!NT_SUCCESS(st)) { FreeAll(); return st; }
        gHwReady = TRUE;
    } else {
        FreeRings();
        gHwReady = FALSE;
        LogF("start: Salina xHCI not ready yet (clk=%08x pwr=%08x glb=%08x qui=%08x gate=%08x rst=%08x cap0=%08x) - deferring init to PollThread",
             Sp4R(0x74cc), Sp4R(0x7c1c), Sp4R(0x7c08), Sp4R(0x22000), Sp2GateR(0x20), Sp2R(0x24), XR(0));
    }
    gStop = 0; HANDLE h; OBJECT_ATTRIBUTES oa; InitializeObjectAttributes(&oa, NULL, OBJ_KERNEL_HANDLE, NULL, NULL);
    NTSTATUS st = PsCreateSystemThread(&h, THREAD_ALL_ACCESS, &oa, NULL, NULL, PollThread, NULL);
    if (NT_SUCCESS(st)) { ObReferenceObjectByHandle(h, THREAD_ALL_ACCESS, *PsThreadType, KernelMode, (PVOID *)&gThread, NULL); ZwClose(h); }
    else { gHwReady = FALSE; FreeAll(); }
    return st;
}
static NTSTATUS ReleaseHw(WDFDEVICE dev, WDFCMRESLIST tr)
{
    UNREFERENCED_PARAMETER(dev); UNREFERENCED_PARAMETER(tr);
    if (gThread) { gStop = 1; KeSetEvent(&gWake, 0, FALSE); KeWaitForSingleObject(gThread, Executive, KernelMode, FALSE, NULL); ObDereferenceObject(gThread); gThread = NULL; }
    gHwReady = FALSE;
    ps5_iw620_bt_clear_key(&gIwQuirks);
    ps5_mtk_bt_clear_conns(&gMtkQuirks);
    ps5_enc_gate_init(&gEncGate);
    ps5_bt_hid_cache_init(&gHidPeers);
    ClearDeferredAcl();
    ClearPendingLkReply();
    LogF("stop: events %u acl in %u acl out %u cmds %u dropped %u errors %u | iw620 le_feat %u le_cmd %u lk_fix %u",
         gNEv, gNAclIn, gNAclOut, gNCmd, gNDrop, gNErr,
         gIwQuirks.masked_le_features, gIwQuirks.masked_le_cmds, gIwQuirks.lk_replied);
    FreeAll();
    DsLedCloseKey();
    if (gLog) { ZwClose(gLog); gLog = NULL; }
    return STATUS_SUCCESS;
}
static NTSTATUS D0Entry(WDFDEVICE dev, WDF_POWER_DEVICE_STATE prev)
{
    if (prev == WdfPowerDeviceD3Final || gThread) return STATUS_SUCCESS;
    LogF("d0entry: resuming from D%d", (int)(prev - WdfPowerDeviceD0));
    gHwReady = FALSE;
    if (SalinaXhciReady() && BringUpController() == 0) {
        NTSTATUS st = CreatePdo(dev);
        if (!NT_SUCCESS(st)) { FreeRings(); return st; }
        gHwReady = TRUE;
    } else {
        FreeRings();
        gHwReady = FALSE;
        LogF("d0entry: Salina xHCI not ready yet - deferring init to PollThread");
    }
    gStop = 0; HANDLE h; OBJECT_ATTRIBUTES oa; InitializeObjectAttributes(&oa, NULL, OBJ_KERNEL_HANDLE, NULL, NULL);
    NTSTATUS st = PsCreateSystemThread(&h, THREAD_ALL_ACCESS, &oa, NULL, NULL, PollThread, NULL);
    if (NT_SUCCESS(st)) { ObReferenceObjectByHandle(h, THREAD_ALL_ACCESS, *PsThreadType, KernelMode, (PVOID *)&gThread, NULL); ZwClose(h); }
    return st;
}
static NTSTATUS D0Exit(WDFDEVICE dev, WDF_POWER_DEVICE_STATE target)
{
    UNREFERENCED_PARAMETER(dev);
    LogF("d0exit: entering D%d", (int)(target - WdfPowerDeviceD0));
    if (gThread) { gStop = 1; KeSetEvent(&gWake, 0, FALSE); KeWaitForSingleObject(gThread, Executive, KernelMode, FALSE, NULL); ObDereferenceObject(gThread); gThread = NULL; }
    ps5_iw620_bt_clear_key(&gIwQuirks);
    ps5_mtk_bt_clear_conns(&gMtkQuirks);
    ps5_enc_gate_init(&gEncGate);
    ps5_bt_hid_cache_init(&gHidPeers);
    ClearDeferredAcl();
    ClearPendingLkReply();
    DsLedCloseKey();
    FreeRings();
    return STATUS_SUCCESS;
}
static NTSTATUS DeviceAdd(WDFDRIVER drv, PWDFDEVICE_INIT init)
{
    UNREFERENCED_PARAMETER(drv);
    WDF_PNPPOWER_EVENT_CALLBACKS pp; WDF_PNPPOWER_EVENT_CALLBACKS_INIT(&pp);
    pp.EvtDevicePrepareHardware = PrepareHw; pp.EvtDeviceReleaseHardware = ReleaseHw;
    pp.EvtDeviceD0Entry = D0Entry; pp.EvtDeviceD0Exit = D0Exit;
    WdfDeviceInitSetPnpPowerEventCallbacks(init, &pp);
    WdfDeviceInitSetDeviceType(init, FILE_DEVICE_BUS_EXTENDER);
    NTSTATUS st = WdfDeviceCreate(&init, WDF_NO_OBJECT_ATTRIBUTES, &gFdo);
    if (!NT_SUCCESS(st)) return st;
    WDF_DEVICE_POWER_POLICY_IDLE_SETTINGS idle; WDF_DEVICE_POWER_POLICY_IDLE_SETTINGS_INIT(&idle, IdleCannotWakeFromS0);
    idle.Enabled = WdfFalse; idle.UserControlOfIdleSettings = IdleDoNotAllowUserControl;   /* never D3 at runtime */
    WdfDeviceAssignS0IdleSettings(gFdo, &idle);
    return STATUS_SUCCESS;
}
NTSTATUS DriverEntry(PDRIVER_OBJECT d, PUNICODE_STRING rp)
{
    KeInitializeEvent(&gWake, SynchronizationEvent, FALSE); KeInitializeSpinLock(&gFifoLock);
    WDF_DRIVER_CONFIG c; WDF_DRIVER_CONFIG_INIT(&c, DeviceAdd);
    return WdfDriverCreate(d, rp, WDF_NO_OBJECT_ATTRIBUTES, &c, WDF_NO_HANDLE);
}
