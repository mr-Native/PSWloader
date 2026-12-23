"""r6.2.29: after a restart from Windows the NVMe hand-over (real MSI-X off, INTx on, shadow bus master / MSI-X
function mask) runs at BDS point 46, before EfiBootManagerConnectAll, and only in a warm re-entry. Lab: the firmware
stopped inside ConnectAll in a share of real warm restarts while the NVMe still carried Windows' interrupt state."""
from pathlib import Path
import unittest

HERE = Path(__file__).parent
SOURCE = (HERE / 'Ps5BootWindows.c').read_text()
POINT = SOURCE[SOURCE.index('VOID Ps5WarmProbePoint(UINTN N)\n{'):]
POINT = POINT[:POINT.index('\n}\n')]
BDS = (HERE / 'ps5_boot_manager.py').read_text()


class WarmNvmeEarlyHandoverTests(unittest.TestCase):
    def test_point_46_runs_handover_only_in_a_warm_reentry(self):
        self.assertIn('if(N==46 && *(volatile UINT64 *)(UINTN)PS5_WARM_RECORD==0x314D524157575350ULL){', POINT)
        self.assertIn('Ps5NvmeWarmHandover();', POINT)
        self.assertLess(POINT.index('#ifdef PS5_NVME_PREINIT'), POINT.index('Ps5NvmeWarmHandover();'))

    def test_not_tied_to_a_diagnostic_build(self):
        call = POINT.index('Ps5NvmeWarmHandover();')
        self.assertLess(call, POINT.index('#if defined(PS5_WARM_PROBE)'))
        self.assertNotIn('PS5_WARM_MILESTONES', POINT[:call])

    def test_point_46_comes_before_connect_all(self):
        self.assertIn("'  Ps5WarmProbePoint (46);\\n  PlatformConsoleInit ();", BDS)
        self.assertIn("Ps5WarmPciDump ();\\n  EfiBootManagerConnectAll ();", BDS)

    def test_handover_included_before_the_probe_point(self):
        self.assertLess(SOURCE.index('#include "ps5-nvme-msix-preinit.h"'), SOURCE.index('VOID Ps5WarmProbePoint(UINTN N)'))


if __name__ == '__main__':
    unittest.main()
