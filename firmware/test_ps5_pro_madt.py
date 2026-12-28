#!/usr/bin/env python3
"""Host tests for firmware/ps5-pro-madt.h (PS5 Pro WinPE 1-CPU MADT clamp & restore)."""

import ctypes
from pathlib import Path
import struct
import subprocess
import tempfile
import unittest

HERE = Path(__file__).resolve().parent

C_HARNESS = r'''
#include <stdint.h>
#include <stddef.h>
#include "ps5-pro-madt.h"

struct ps5_madt_saved g_saved[4];

int test_clamp(int slot, uint8_t *madt, uint8_t bsp, unsigned *out_dis) {
    return ps5_madt_clamp_1cpu(madt, bsp, &g_saved[slot], out_dis);
}
int test_restore(int slot) {
    return ps5_madt_restore(&g_saved[slot]);
}
'''


def fix_checksum(buf: bytearray) -> bytes:
    buf[9] = 0
    buf[9] = (-sum(buf)) & 0xFF
    return bytes(buf)


def make_madt(num_cpus=16, disabled_mask=0) -> bytes:
    hdr = bytearray(44)
    hdr[0:4] = b"APIC"
    hdr[8] = 5  # revision
    hdr[10:16] = b"PSWLDR"
    hdr[16:24] = b"PS5WIN11"
    struct.pack_into("<I", hdr, 24, 1)
    hdr[28:32] = b"PSWL"
    struct.pack_into("<I", hdr, 32, 1)
    struct.pack_into("<II", hdr, 36, 0xFEE00000, 1)  # LAPIC + PCAT_COMPAT

    entries = bytearray()
    for cpu in range(num_cpus):
        flags = 0 if (disabled_mask & (1 << cpu)) else 1
        # Keep non-zero upper/reserved bits on CPU 3 to verify full 32-bit orig_flags preservation
        if cpu == 3 and flags == 1:
            flags |= 0x2
        entries += struct.pack("<BBBBI", 0, 8, cpu, cpu, flags)
    # Type 1: IO-APIC (12 bytes)
    entries += struct.pack("<BBBxII", 1, 12, 0, 0xFEC00000, 0)
    # Type 2: Interrupt Source Override (10 bytes)
    entries += struct.pack("<BBBxIH" if False else "<BBBBIBB", 2, 10, 0, 0, 2, 0, 0)[:10] if False else struct.pack("<BBBBIH", 2, 10, 0, 0, 2, 0)
    # Type 4: LAPIC NMI (6 bytes)
    entries += struct.pack("<BBBHB", 4, 6, 0xFF, 5, 1)

    full = hdr + entries
    struct.pack_into("<I", full, 4, len(full))
    return fix_checksum(full)


def parse_lapic_flags(madt: bytes):
    length = struct.unpack_from("<I", madt, 4)[0]
    off = 44
    out = []
    while off < length:
        et, el = madt[off], madt[off + 1]
        if et == 0:
            apic_id = madt[off + 3]
            flags = struct.unpack_from("<I", madt, off + 4)[0]
            out.append((apic_id, flags))
        off += el
    return out


class Ps5ProMadtTests(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls._tmp = tempfile.TemporaryDirectory()
        c_path = Path(cls._tmp.name) / "harness.c"
        so_path = Path(cls._tmp.name) / "harness.so"
        c_path.write_text(C_HARNESS, encoding="utf-8")
        subprocess.run(
            ["gcc", "-shared", "-fPIC", "-O2", "-Wall", "-Wextra", "-Werror",
             "-I", str(HERE), str(c_path), "-o", str(so_path)],
            check=True,
        )
        cls.lib = ctypes.CDLL(str(so_path))
        cls.lib.test_clamp.argtypes = [ctypes.c_int, ctypes.c_void_p, ctypes.c_uint8, ctypes.POINTER(ctypes.c_uint)]
        cls.lib.test_clamp.restype = ctypes.c_int
        cls.lib.test_restore.argtypes = [ctypes.c_int]
        cls.lib.test_restore.restype = ctypes.c_int

    @classmethod
    def tearDownClass(cls):
        cls._tmp.cleanup()

    def test_clamp_and_restore_16cpu_bsp0(self):
        orig = make_madt(16)
        buf = (ctypes.c_uint8 * len(orig)).from_buffer_copy(orig)
        dis = ctypes.c_uint(0)
        rc = self.lib.test_clamp(0, buf, 0, ctypes.byref(dis))
        self.assertEqual(rc, 0)
        self.assertEqual(dis.value, 15)
        clamped = bytes(buf)
        self.assertEqual(sum(clamped) & 0xFF, 0)
        lapics = parse_lapic_flags(clamped)
        self.assertEqual(lapics[0], (0, 1))
        for apic_id, flags in lapics[1:]:
            self.assertEqual(flags, 0, f"APIC {apic_id} should be disabled")
        # Non-Type-0 tail bytes untouched
        tail_off = 44 + 16 * 8
        self.assertEqual(clamped[tail_off:], orig[tail_off:])

        rc2 = self.lib.test_restore(0)
        self.assertEqual(rc2, 0)
        restored = bytes(buf)
        self.assertEqual(restored, orig)
        self.assertEqual(sum(restored) & 0xFF, 0)

    def test_nonzero_bsp_apic_id(self):
        orig = make_madt(16)
        buf = (ctypes.c_uint8 * len(orig)).from_buffer_copy(orig)
        dis = ctypes.c_uint(0)
        rc = self.lib.test_clamp(1, buf, 2, ctypes.byref(dis))
        self.assertEqual(rc, 0)
        self.assertEqual(dis.value, 15)
        lapics = parse_lapic_flags(bytes(buf))
        for apic_id, flags in lapics:
            self.assertEqual(flags & 1, 1 if apic_id == 2 else 0)
        self.assertEqual(self.lib.test_restore(1), 0)
        self.assertEqual(bytes(buf), orig)

    def test_fail_safe_missing_or_disabled_bsp(self):
        orig = make_madt(16, disabled_mask=(1 << 0))
        buf = (ctypes.c_uint8 * len(orig)).from_buffer_copy(orig)
        dis = ctypes.c_uint(99)
        self.assertLess(self.lib.test_clamp(2, buf, 0, ctypes.byref(dis)), 0)
        self.assertEqual(dis.value, 0)
        self.assertEqual(bytes(buf), orig)

        orig2 = make_madt(16)
        buf2 = (ctypes.c_uint8 * len(orig2)).from_buffer_copy(orig2)
        self.assertLess(self.lib.test_clamp(3, buf2, 99, ctypes.byref(dis)), 0)
        self.assertEqual(bytes(buf2), orig2)

    def test_stage2_madt_clamp_wiring_in_boot_source(self):
        src = (HERE / "Ps5BootWindows.c").read_text(encoding="utf-8")
        self.assertIn("Ps5ProNeeds1Cpu (EFI_HANDLE Vol)", src)
        self.assertIn("Ps5Stage2ClampAllowed (EFI_HANDLE Vol)", src)
        self.assertNotIn("Ps5IsProConsole", src)
        self.assertIn('L"\\\\PSWloader\\\\installing.flag"', src)
        self.assertIn('L"\\\\PSWloader\\\\stage2-done.flag"', src)
        self.assertIn('L"\\\\PSWloader\\\\stage2-1cpu-tries.txt"', src)
        self.assertIn('Ps5ProWinPeMadtClamp(Ps5ProNeeds1Cpu(Selected),"launch")', src)


if __name__ == "__main__":
    unittest.main(verbosity=2)
