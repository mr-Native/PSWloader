"""Compile and execute the actual freestanding HOB producer in a host process.

Only caller-owned buffers are accessed; no privileged instructions or devices.
"""
import ctypes
from pathlib import Path
import struct
import subprocess
import tempfile
import unittest
from test_payload import fixture, packer


class Result(ctypes.Structure):
    _fields_ = [('entry', ctypes.c_uint64), ('image_bytes', ctypes.c_uint64),
                ('hob_bytes', ctypes.c_uint64), ('resource_count', ctypes.c_uint32),
                ('fv_count', ctypes.c_uint32)]


def boot_params(regions):
    bp = bytearray(4096)
    bp[0x1e8] = len(regions)
    struct.pack_into('<Q', bp, 0x70, 0x7fd8e014)
    for i, (start, size, kind) in enumerate(regions):
        struct.pack_into('<QQI', bp, 0x2d0 + i * 20, start, size, kind)
    return bp


class HandoffTests(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.temp = tempfile.TemporaryDirectory()
        lib = Path(cls.temp.name) / 'handoff.so'
        subprocess.run(['gcc', '-std=c11', '-Wall', '-Wextra', '-Werror', '-O2',
                        '-fPIC', '-shared', str(Path(__file__).with_name('handoff.c')),
                        '-o', str(lib)], check=True)
        cls.library = ctypes.CDLL(str(lib))
        cls.call = cls.library.ps5_prepare_handoff
        cls.call.argtypes = [ctypes.c_void_p, ctypes.c_size_t, ctypes.c_void_p, ctypes.c_size_t,
                             ctypes.c_void_p, ctypes.c_size_t, ctypes.c_uint, ctypes.POINTER(Result)]
        cls.call.restype = ctypes.c_int

    @classmethod
    def tearDownClass(cls):
        cls.temp.cleanup()

    def prepare(self, regions=None, container=None, capacity=32768):
        if regions is None:
            regions = [(0x1000, 0x6f000, 1), (0x100000, 0xf00000, 1),
                       (0x40000000, 0x20000000, 1), (0x7fd6f000, 0x20000, 3),
                       (0x100000000, 0x350000000, 1)]
        bp = ctypes.create_string_buffer(bytes(boot_params(regions)))
        blob = bytes(container) if container is not None else packer.pack(fixture())[0]
        image = ctypes.create_string_buffer(blob)
        out = ctypes.create_string_buffer(capacity)
        result = Result()
        code = self.call(bp, 4096, image, len(blob), out, capacity, 48, ctypes.byref(result))
        return code, out.raw, result

    def test_pi_hob_structure_and_reservations(self):
        code, raw, result = self.prepare()
        self.assertEqual(code, 0)
        self.assertEqual(result.entry, packer.BASE + 0x200)
        offset, types, resources, allocations = 0, [], [], []
        while offset < result.hob_bytes:
            kind, size, reserved = struct.unpack_from('<HHI', raw, offset)
            self.assertEqual(size % 8, 0)
            self.assertGreaterEqual(size, 8)
            self.assertEqual(reserved, 0)
            types.append(kind)
            if kind == 3:
                typ, attr, base, length = struct.unpack_from('<IIQQ', raw, offset + 24)
                resources.append((typ, attr, base, length))
            if kind == 2:
                allocations.append(struct.unpack_from('<QQI', raw, offset + 24))
            if kind == 0xffff:
                self.assertEqual(struct.unpack_from('<Q', raw, 48)[0], 0x40000000 + offset)
            offset += size
        self.assertEqual(offset, result.hob_bytes)
        self.assertEqual(types[0], 1)
        self.assertEqual(types[-1], 0xffff)
        self.assertEqual(types.count(6), 1)
        self.assertEqual(types.count(4), 2)
        self.assertEqual(struct.unpack_from('<Q', raw, 40)[0], 0x40000000 + result.hob_bytes)
        self.assertIn((5, 0x401, 0x100000000, 0x12000000), resources)
        self.assertIn((0x7fd6f000, 0x20000, 9), allocations)
        self.assertIn((0x40000000, 0x4000000, 4), allocations)
        for left, right in zip(resources, resources[1:]):
            self.assertLessEqual(left[2] + left[3], right[2])

    def test_reserved_resources_cannot_be_promoted_to_free_ram(self):
        # Exercise exact HOB bytes for the measured Windows preferred-image
        # reservation and the loader arena, ACPI and unknown transport types.
        regions=[(0x1000,0x5f000,1),(0x100000,0xf00000,1),
                 (0x1000000,0x3f000000,2),(0x40000000,0x20000000,1),
                 (0x7fd67000,0x8000,4),(0x7fd6f000,0x20000,3),
                 (0x80000000,0x100000,0xfeed),(0x100000000,0x350000000,1)]
        code,raw,result=self.prepare(regions)
        self.assertEqual(code,0);offset=0;reserved=[]
        while offset<result.hob_bytes:
            kind,size,_=struct.unpack_from('<HHI',raw,offset)
            if kind==3:
                typ,attr,base,length=struct.unpack_from('<IIQQ',raw,offset+24)
                if typ==5:
                    reserved.append((base,length))
                    # Exact eligibility predicate used by pinned DXE promotion.
                    self.assertNotEqual(attr & 7,3)
                    self.assertFalse(attr & 2)
                else:self.assertEqual(attr & 7,7)
            offset+=size
        self.assertIn((0x1000000,0x3f000000),reserved)
        self.assertIn((0x100000000,0x12000000),reserved)

    def test_ps5_pro_low_1gb_and_mp4_ram_forced_reserved(self):
        # PS5 Pro (Viola) boot_linux.c marks 0x01000000..0x40000000 and 0x60000000..0x60800000
        # as E820 RAM for Linux; handoff.c must generically override both to non-promotable
        # EfiReservedMemoryType so Windows bootmgfw/winload/ntoskrnl/32-bit DMA never land there.
        regions=[(0x1000,0x6f000,1),(0x100000,0xf00000,1),
                 (0x1000000,0x3f000000,1),(0x40000000,0x20800000,1),
                 (0x60800000,0x400000,2),(0x60c00000,0x3400000,1),
                 (0x64000000,0x829000,2),(0x64829000,0x1b1a7000,1),
                 (0x7fd6f000,0x20000,3),(0x100000000,0x1f0000000,1),
                 (0x2f0000000,0x180000000,2),(0x470000000,0xf300000,1),
                 (0x47f300000,0x480d00000,2)]
        code,raw,result=self.prepare(regions)
        self.assertEqual(code,0)
        offset=0;ram=[];reserved=[]
        while offset<result.hob_bytes:
            kind,size,_=struct.unpack_from('<HHI',raw,offset)
            if kind==3:
                typ,attr,base,length=struct.unpack_from('<IIQQ',raw,offset+24)
                if typ==0:
                    self.assertEqual(attr & 7,7)
                    ram.append((base,length))
                elif typ==5:
                    self.assertFalse(attr & 2)
                    reserved.append((base,length))
            offset+=size
        self.assertIn((0x1000000,0x3f000000),reserved)
        self.assertIn((0x60000000,0xc00000),reserved)  # 0x60000000..0x60800000 merged with VCN FW 0x60800000..0x60c00000
        self.assertIn((0x40000000,0x20000000),ram)
        self.assertIn((0x60c00000,0x3400000),ram)
        for base,length in ram:
            end=base+length
            self.assertFalse(base<0x40000000 and end>0x1000000)
            self.assertFalse(base<0x60800000 and end>0x60000000)

    def test_overlapping_tmr_blocks_workspace(self):
        code, _, _ = self.prepare([(0x40000000, 0x20000000, 1), (0x42000000, 4096, 2)])
        self.assertEqual(code, -6)

    def test_gap_is_not_free_ram(self):
        code, _, _ = self.prepare([(0x40000000, 0x1000000, 1), (0x42000000, 0x6000000, 1)])
        self.assertEqual(code, -6)

    def test_unknown_type_is_not_ram(self):
        code, _, _ = self.prepare([(0x40000000, 0x20000000, 1), (0x42000000, 4096, 0xfeed)])
        self.assertEqual(code, -6)

    def test_range_overflow(self):
        code, _, _ = self.prepare([(0xfffffffffffff000, 8192, 1)])
        self.assertEqual(code, -5)

    def test_image_corruption(self):
        blob = bytearray(packer.pack(fixture())[0]); blob[4096 + 0x200] ^= 1
        code, _, _ = self.prepare(container=blob)
        self.assertEqual(code, -3)

    def test_header_corruption(self):
        blob = bytearray(packer.pack(fixture())[0]); blob[32] ^= 1
        code, _, _ = self.prepare(container=blob)
        self.assertEqual(code, -2)

    def test_small_hob_buffer(self):
        code, _, _ = self.prepare(capacity=16)
        self.assertEqual(code, -1)

    def test_unaligned_acpi_rejected(self):
        code, _, _ = self.prepare([(0x40000000, 0x20000000, 1), (0x7fd6f001, 4096, 3)])
        self.assertEqual(code, -8)

    def _make_hpsm_page(self, tmrs, magic=0x4d535048, version=0):
        page = bytearray(4096)
        struct.pack_into('<II', page, 0, magic, version)
        for i, (addr, size) in enumerate(tmrs):
            struct.pack_into('<QQQ', page, 0x288 + i * 24, 1, addr, size)
        return bytes(page)

    def _base_regions(self):
        return [
            (0x1000, 0x6f000, 1), (0x100000, 0xf00000, 1),
            (0x1000000, 0x3f000000, 2), (0x40000000, 0x20000000, 1),
            (0x60000000, 0x800000, 2), (0x60800000, 0x400000, 2),
            (0x60c00000, 0x1c00000, 1), (0x62800000, 0x2000000, 2),
            (0x64800000, 0x29000, 2), (0x64829000, 0x1b1a7000, 1),
            (0x7fd6f000, 0x20000, 3), (0x100000000, 0x1f0000000, 1),
            (0x2f0000000, 0x180000000, 2), (0x470000000, 0xf300000, 1),
            (0x47f300000, 0xd00000, 2),
        ]

    def _pro_regions(self):
        return [
            (0x1000, 0x6f000, 1), (0x100000, 0xf00000, 1),
            (0x1000000, 0x3f000000, 1), (0x40000000, 0x20800000, 1),
            (0x60800000, 0x400000, 2), (0x60c00000, 0x3400000, 1),
            (0x64000000, 0x829000, 2), (0x64829000, 0x1b1a7000, 1),
            (0x7fd6f000, 0x20000, 3), (0x100000000, 0x1f0000000, 1),
            (0x2f0000000, 0x180000000, 2), (0x470000000, 0xf300000, 1),
            (0x47f300000, 0x460d00000, 2), (0x8e0000000, 0x2000000, 2),
            (0x8e2000000, 0x1e000000, 2),
        ]

    def _run_tmr(self, regions, pages):
        class TmrRange(ctypes.Structure):
            _fields_ = [('start', ctypes.c_uint64), ('end', ctypes.c_uint64)]

        class TmrPlan(ctypes.Structure):
            _fields_ = [
                ('valid', ctypes.c_uint32), ('layout', ctypes.c_uint32),
                ('status', ctypes.c_uint32), ('count', ctypes.c_uint32),
                ('table_pa', ctypes.c_uint64),
                ('release_lo', ctypes.c_uint64), ('release_hi', ctypes.c_uint64),
                ('release2_lo', ctypes.c_uint64), ('release2_hi', ctypes.c_uint64),
                ('reclaimed_bytes', ctypes.c_uint64),
                ('ranges', TmrRange * 64),
            ]

        READ_CB = ctypes.CFUNCTYPE(ctypes.c_int, ctypes.c_uint64, ctypes.POINTER(ctypes.c_uint8), ctypes.c_size_t, ctypes.c_void_p)
        def reader(pa, out, length, ctx):
            blob = pages.get(pa)
            if blob is None or length > len(blob):
                return -1
            ctypes.memmove(out, blob, length)
            return 0
        cb = READ_CB(reader)
        disc = self.library.ps5_tmr_discover
        disc.argtypes = [ctypes.c_void_p, ctypes.c_size_t, READ_CB, ctypes.c_void_p, ctypes.POINTER(TmrPlan)]
        disc.restype = ctypes.c_int
        prep = self.library.ps5_prepare_handoff_tmr
        prep.argtypes = [ctypes.c_void_p, ctypes.c_size_t, ctypes.c_void_p, ctypes.c_size_t,
                         ctypes.c_void_p, ctypes.c_size_t, ctypes.c_uint, ctypes.POINTER(TmrPlan), ctypes.POINTER(Result)]
        prep.restype = ctypes.c_int

        bp = ctypes.create_string_buffer(bytes(boot_params(regions)))
        plan = TmrPlan()
        ok = disc(bp, 4096, cb, None, ctypes.byref(plan))
        blob = bytes(packer.pack(fixture())[0])
        image = ctypes.create_string_buffer(blob)
        out = ctypes.create_string_buffer(32768)
        result = Result()
        rc = prep(bp, 4096, image, len(blob), out, 32768, 48, ctypes.byref(plan), ctypes.byref(result))
        return ok, plan, rc, out.raw, result

    def test_tmr_reclaim_base_slim_valid(self):
        tmrs = [
            (0x60800000, 0x400000), (0x64000000, 0x800000), (0x62800000, 0x1800000),
            (0x02000000, 0x4000000),  # 64 MiB moving
            (0x10000000, 0x2000000),  # 32 MiB moving
            (0x20000000, 0x2000000),  # 32 MiB moving
            (0x30000000, 0x1000000),  # 16 MiB moving
        ]
        ok, plan, rc, raw, result = self._run_tmr(self._base_regions(), {0x62a21000: self._make_hpsm_page(tmrs)})
        self.assertEqual((ok, plan.valid, plan.layout, plan.status, rc), (1, 1, 1, 0, 0))
        self.assertEqual(plan.reclaimed_bytes, (0x3fffc000 - 0x01000000) - 0x9000000)
        off, ram, res = 0, [], []
        while off < result.hob_bytes:
            kind, size, _ = struct.unpack_from('<HHI', raw, off)
            if kind == 3:
                typ, attr, base, length = struct.unpack_from('<IIQQ', raw, off + 24)
                (ram if typ == 0 else res).append((base, base + length))
            off += size
        # Reclaimed RAM must exclude every TMR, tail 0x3fffc000..0x40000000, and MP4 0x60000000..0x60800000
        for s, e in [(0x02000000, 0x06000000), (0x10000000, 0x12000000),
                     (0x20000000, 0x22000000), (0x30000000, 0x31000000),
                     (0x3fffc000, 0x40000000), (0x60000000, 0x60800000)]:
            for rs, re_ in ram:
                self.assertFalse(rs < e and re_ > s, f'RAM [{hex(rs)},{hex(re_)}) overlaps reserved [{hex(s)},{hex(e)})')
        self.assertIn((0x00100000, 0x02000000), ram)  # coalesced with low 1..16 MiB RAM
        self.assertIn((0x06000000, 0x10000000), ram)
        self.assertIn((0x12000000, 0x20000000), ram)
        self.assertIn((0x22000000, 0x30000000), ram)
        self.assertIn((0x31000000, 0x3fffc000), ram)

    def test_tmr_reclaim_pro_ddr5_valid(self):
        tmrs = [
            (0x60800000, 0x400000), (0x64000000, 0x800000), (0x8e0800000, 0x1800000),
            (0x882000000, 0x4000000), (0x890000000, 0x2000000),
            (0x8a0000000, 0x2000000), (0x8f0000000, 0x2000000),
        ]
        ok, plan, rc, raw, result = self._run_tmr(self._pro_regions(), {0x8e0a21000: self._make_hpsm_page(tmrs)})
        self.assertEqual((ok, plan.valid, plan.layout, plan.status, rc), (1, 1, 2, 0, 0))
        self.assertEqual(plan.reclaimed_bytes, (0x8e0000000 - 0x880000000) + (0x900000000 - 0x8e2000000) - 0xa000000)
        off, ram = 0, []
        while off < result.hob_bytes:
            kind, size, _ = struct.unpack_from('<HHI', raw, off)
            if kind == 3:
                typ, _, base, length = struct.unpack_from('<IIQQ', raw, off + 24)
                if typ == 0:
                    ram.append((base, base + length))
            off += size
        # Pro low-1 GiB stays strictly reserved for r6.2.22 32-bit DMA safety!
        for rs, re_ in ram:
            self.assertFalse(rs < 0x40000000 and re_ > 0x01000000)
            self.assertFalse(rs < 0x8e2000000 and re_ > 0x8e0000000)
        self.assertIn((0x880000000, 0x882000000), ram)
        self.assertIn((0x8f2000000, 0x900000000), ram)

    def test_tmr_reclaim_rejects_bad_tables_and_falls_back(self):
        # Missing HPSM
        ok, plan, rc, raw, res = self._run_tmr(self._base_regions(), {})
        self.assertEqual((ok, plan.valid, rc), (0, 0, 0))
        # Wrong version
        tmrs = [(0x60800000, 0x400000), (0x64000000, 0x800000), (0x62800000, 0x1800000),
                (0x02000000, 0x4000000), (0x10000000, 0x2000000), (0x20000000, 0x2000000), (0x30000000, 0x2000000)]
        ok, plan, rc, _, _ = self._run_tmr(self._base_regions(), {0x62a21000: self._make_hpsm_page(tmrs, version=1)})
        self.assertEqual((ok, plan.valid, rc), (0, 0, 0))
        # >256 MiB overlap refused
        big = list(tmrs) + [(0x08000000, 0x10000000)]
        ok, plan, rc, raw, result = self._run_tmr(self._base_regions(), {0x62a21000: self._make_hpsm_page(big)})
        self.assertEqual((ok, plan.valid, plan.status, rc), (0, 0, 13, 0))
        # Conservative 0x01000000..0x40000000 stays reserved
        off = 0
        found_res = False
        while off < result.hob_bytes:
            kind, size, _ = struct.unpack_from('<HHI', raw, off)
            if kind == 3:
                typ, _, base, length = struct.unpack_from('<IIQQ', raw, off + 24)
                if typ == 5 and base <= 0x01000000 and base + length >= 0x40000000:
                    found_res = True
            off += size
        self.assertTrue(found_res)


if __name__ == '__main__':
    unittest.main()
