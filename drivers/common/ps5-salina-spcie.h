/* SPDX-License-Identifier: GPL-2.0-only
 * ps5-salina-spcie.h - Hardware-idempotent Sony Salina (104D:9107) glue IP block initializer.
 *
 * Exact port of spcie_init()/spcie_init_dev() from PS5 Linux drivers/ps5/spcie.c (GPL-2.0-only).
 * Shared by ps5pwr (104D:9107), ps5nvmsi (proxy NIC 40:00.7 guard), and ps5gbe (104D:9104) so that:
 *   1) Salina IP blocks (ip=0..4: GbE, PCIe/Wi-Fi, xHCI BT, fabric) are guaranteed initialized
 *      before MediaTek/IW620 Wi-Fi or Salina Bluetooth start — even when ps5gbe is delayed by
 *      CONFIGFLAG_REINSTALL after an update or disabled by the user.
 *   2) Once Salina is initialized in hardware, later callers detect readiness from hardware
 *      registers and skip the global fabric quiesce (0x22004=1) and IP resets completely,
 *      never disrupting already-running Wi-Fi, Bluetooth, or NVMe DMA.
 */
#ifndef PS5_SALINA_SPCIE_H
#define PS5_SALINA_SPCIE_H

#define PS5_SPCIE_BAR2_MIN_LEN 0x200000u
#define PS5_SPCIE_BAR4_MIN_LEN 0x080000u

#define PS5_SPCIE_ALREADY_READY 1
#define PS5_SPCIE_INITIALIZED   2
#define PS5_SPCIE_ERR_ARGS     -1
#define PS5_SPCIE_ERR_CHIP     -2
#define PS5_SPCIE_ERR_LOCK     -3

#ifndef PS5_SPCIE_HOST_TEST
static __forceinline ULONG ps5_spcie_rd(volatile UCHAR *base, ULONG off)
{
    return READ_REGISTER_ULONG((volatile ULONG *)(base + off));
}
static __forceinline void ps5_spcie_wr(volatile UCHAR *base, ULONG off, ULONG val)
{
    WRITE_REGISTER_ULONG((volatile ULONG *)(base + off), val);
}
static __forceinline void ps5_spcie_udelay(ULONG us)
{
    KeStallExecutionProcessor(us);
}
#endif

static __forceinline ULONG ps5_spcie_chip_from_rev(ULONG rev)
{
    ULONG hi = rev >> 24;
    if (hi == 0x11u) return 0x110000u;
    if (hi >= 0x12u && hi <= 0x1Fu) return 0x120000u;
    return 0u;
}

static __forceinline BOOLEAN ps5_spcie_hw_ready(volatile UCHAR *bar2, volatile UCHAR *bar4, ULONG chip)
{
    ULONG want_clk3 = ((chip & 0xFF0000u) == 0x110000u) ? 7u : 1u;
    if (!bar2 || !bar4 || !chip) return FALSE;
    if ((ps5_spcie_rd(bar4, 0x22000u) & 7u) != 0u) return FALSE;
    if ((ps5_spcie_rd(bar4, 0x7c08u) & 1u) != 1u) return FALSE;
    if ((ps5_spcie_rd(bar4, 0x74c8u) & 1u) != 1u) return FALSE;
    if ((ps5_spcie_rd(bar4, 0x7c28u) & 0x1Fu) != 0x1Fu) return FALSE;
    if ((chip & 0xFF0000u) == 0x110000u) {
        if ((ps5_spcie_rd(bar4, 0x74c4u) & 3u) != 3u) return FALSE;
        if ((ps5_spcie_rd(bar4, 0x7c14u) & 7u) != 7u) return FALSE;
    }
    if ((ps5_spcie_rd(bar4, 0x7498u) & 3u) != 3u) return FALSE;
    if ((ps5_spcie_rd(bar4, 0x7c18u) & 7u) != 7u) return FALSE;
    if ((ps5_spcie_rd(bar4, 0x74ccu) & want_clk3) != want_clk3) return FALSE;
    if ((ps5_spcie_rd(bar4, 0x7c1cu) & 0xFu) != 0xFu) return FALSE;
    if ((ps5_spcie_rd(bar4, 0x74b4u) & 3u) != 3u) return FALSE;
    if ((ps5_spcie_rd(bar2, 0x144020u) & 0x11u) != 0u) return FALSE;
    return TRUE;
}

static __forceinline void ps5_spcie_init_dev(volatile UCHAR *bar2, volatile UCHAR *bar4, ULONG chip, int ip)
{
    static const ULONG o0[5] = { 0x142020u, 0x143820u, 0x144820u, 0x144020u, 0x42420u };
    static const ULONG o1[5] = { 0x142028u, 0x143828u, 0x144828u, 0x144028u, 0x42428u };
    static const ULONG o2[5] = { 0x180020u, 0x18002cu, 0x180030u, 0x180024u, 0x7010u };
    volatile UCHAR *bar = (ip == 4) ? bar4 : bar2;
    int i;

    ps5_spcie_wr(bar, o0[ip], ps5_spcie_rd(bar, o0[ip]) | 0x10u);
    for (i = 0; i < 10000; i++) {
        if (!(ps5_spcie_rd(bar, o1[ip]) & 0xF0u)) break;
        ps5_spcie_udelay(10u);
    }
    ps5_spcie_wr(bar, o0[ip], ps5_spcie_rd(bar, o0[ip]) | 0x1u);

    if (ip == 4) {
        ps5_spcie_wr(bar4, o2[ip], 1u);
        ps5_spcie_wr(bar4, 0x74b4u, 3u);
    } else {
        ps5_spcie_wr(bar2, o2[ip], 3u);
        switch (ip) {
        case 0:
            ps5_spcie_wr(bar4, 0x74c8u, 1u);
            ps5_spcie_wr(bar4, 0x7c28u, 0x1Fu);
            break;
        case 1:
            ps5_spcie_wr(bar4, 0x74c4u, 3u);
            ps5_spcie_wr(bar4, 0x7c14u, 7u);
            break;
        case 2:
            ps5_spcie_wr(bar4, 0x7498u, 3u);
            ps5_spcie_wr(bar4, 0x7c18u, 7u);
            break;
        case 3:
            ps5_spcie_wr(bar4, 0x74ccu, ((chip & 0xFF0000u) == 0x110000u) ? 7u : 1u);
            ps5_spcie_wr(bar4, 0x7c1cu, 0xFu);
            break;
        }
    }

    ps5_spcie_wr(bar, o0[ip], ps5_spcie_rd(bar, o0[ip]) & ~0x11u);

    if (ip == 4) {
        ps5_spcie_wr(bar4, o2[ip], 0u);
    } else if (ip == 0) {
        ps5_spcie_wr(bar2, o2[ip], 0u);
        ps5_spcie_wr(bar4, 0x7c28u, ps5_spcie_rd(bar4, 0x7c28u) & ~8u);
        ps5_spcie_wr(bar4, 0x7c28u, ps5_spcie_rd(bar4, 0x7c28u) & ~1u);
        ps5_spcie_wr(bar2, o2[ip], 1u);
        ps5_spcie_wr(bar2, o2[ip], 0u);
        ps5_spcie_wr(bar4, 0x7c28u, ps5_spcie_rd(bar4, 0x7c28u) | 8u);
        ps5_spcie_wr(bar4, 0x7c28u, ps5_spcie_rd(bar4, 0x7c28u) | 1u);
        ps5_spcie_udelay(680u);
    }
}

static __forceinline int ps5_spcie_ensure_init(volatile UCHAR *bar2, volatile UCHAR *bar4, ULONG *chip_out)
{
    ULONG rev, chip;
    int i;

    if (!bar2 || !bar4) return PS5_SPCIE_ERR_ARGS;
    rev = ps5_spcie_rd(bar4, 0x4000u);
    chip = ps5_spcie_chip_from_rev(rev);
    if (chip_out) *chip_out = chip;
    if (!chip) return PS5_SPCIE_ERR_CHIP;

    if (ps5_spcie_hw_ready(bar2, bar4, chip)) return PS5_SPCIE_ALREADY_READY;

    /* If another driver currently holds the Salina fabric quiesce lock, wait for it to finish
     * and re-check hardware readiness before issuing our own quiesce. */
    if ((ps5_spcie_rd(bar4, 0x22000u) & 7u) != 0u || ps5_spcie_rd(bar4, 0x22004u) != 0u) {
        for (i = 0; i < 20000; i++) {
            if ((ps5_spcie_rd(bar4, 0x22000u) & 7u) == 0u && ps5_spcie_rd(bar4, 0x22004u) == 0u) break;
            ps5_spcie_udelay(10u);
        }
        if (ps5_spcie_hw_ready(bar2, bar4, chip)) return PS5_SPCIE_ALREADY_READY;
    }

    ps5_spcie_wr(bar4, 0x22004u, 1u);
    for (i = 0; i < 100000 && (ps5_spcie_rd(bar4, 0x22000u) & 7u) != 4u; i++) ps5_spcie_udelay(10u);
    if (i == 100000) {
        ps5_spcie_wr(bar4, 0x22004u, 0u);
        return PS5_SPCIE_ERR_LOCK;
    }

    ps5_spcie_init_dev(bar2, bar4, chip, 0);
    if ((chip & 0xFF0000u) == 0x110000u) ps5_spcie_init_dev(bar2, bar4, chip, 1);
    ps5_spcie_init_dev(bar2, bar4, chip, 2);
    ps5_spcie_init_dev(bar2, bar4, chip, 3);
    ps5_spcie_init_dev(bar2, bar4, chip, 4);

    ps5_spcie_wr(bar2, 0x18004cu, 1u);
    ps5_spcie_wr(bar4, 0x7c08u, 1u);
    ps5_spcie_wr(bar2, 0x18004cu, 0u);
    ps5_spcie_wr(bar4, 0x22004u, 0u);
    for (i = 0; i < 100000 && (ps5_spcie_rd(bar4, 0x22000u) & 4u); i++) ps5_spcie_udelay(10u);

    return PS5_SPCIE_INITIALIZED;
}

#endif /* PS5_SALINA_SPCIE_H */
