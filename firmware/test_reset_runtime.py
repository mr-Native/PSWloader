"""Exercise real reset library lifecycle with mocked UEFI services; no power calls."""
import ctypes as C
import os
from pathlib import Path
import subprocess
import tempfile
import unittest
HERE=Path(__file__).resolve().parent
EDK=Path(os.environ.get('PS5_EDK2_ROOT',os.environ.get('PSW_WORK', '/opt/pswloader-work') + '/edk2'))

@unittest.skipUnless((EDK/'MdePkg/Include/Base.h').exists(),'EDK headers required')
class ResetRuntimeTests(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.work=tempfile.TemporaryDirectory();work=Path(cls.work.name)
        source=HERE/'Ps5PlatformPkg/Library/Ps5ResetSystemLib/Ps5ResetSystemLib.c'
        (work/'mock.c').write_text('#define PS5_FB_BASE 0\n#include "'+str(source)+'"\n'+r'''
static int Valid,FailMap,FailConvert,EventCount,SetCount,ConvertCount,Writes;
static UINT64 LastAttributes;
static EFI_BOOT_SERVICES Bs;
static EFI_DXE_SERVICES Ds;
static EFI_RUNTIME_SERVICES Rt;
EFI_BOOT_SERVICES *gBS=&Bs;
EFI_DXE_SERVICES *gDS=&Ds;
EFI_RUNTIME_SERVICES *gRT=&Rt;
EFI_GUID gEfiEventReadyToBootGuid={0};
EFI_GUID gEfiEventExitBootServicesGuid={0};
EFI_GUID gEfiEventVirtualAddressChangeGuid={0};
EFI_GUID gEfiGlobalVariableGuid={0};
EFI_GUID gEfiGraphicsOutputProtocolGuid={0};
VOID *EFIAPI CopyMem(VOID *D,CONST VOID *S,UINTN L){volatile UINT8 *d=D;CONST UINT8 *s=S;for(UINTN I=0;I<L;I++)d[I]=s[I];return D;}
UINT64 EFIAPI AsmReadMsr64(UINT32 I){(void)I;return 0;}
INTN EFIAPI CompareMem(CONST VOID *A,CONST VOID *B,UINTN L){CONST UINT8 *a=A,*b=B;for(UINTN I=0;I<L;I++)if(a[I]!=b[I])return a[I]-b[I];return 0;}
VOID *EFIAPI AllocateReservedPages(UINTN P){(void)P;return NULL;}
VOID *EFIAPI ZeroMem(VOID *B,UINTN L){volatile UINT8 *P=B;for(UINTN I=0;I<L;I++)P[I]=0;return B;}
UINTN EFIAPI AsmReadCr4(VOID){return 0;}
VOID EFIAPI AsmReadIdtr(IA32_DESCRIPTOR *D){D->Base=0;D->Limit=0;}
static EFI_STATUS EFIAPI Create(UINT32 Type,EFI_TPL Tpl,EFI_EVENT_NOTIFY Notify,CONST VOID *Context,CONST EFI_GUID *Group,EFI_EVENT *Event) { *Event=(EFI_EVENT)(UINTN)++EventCount; return EFI_SUCCESS; }
static EFI_STATUS EFIAPI Close(EFI_EVENT Event) { return EFI_SUCCESS; }
static EFI_STATUS EFIAPI Get(EFI_PHYSICAL_ADDRESS Address,EFI_GCD_MEMORY_SPACE_DESCRIPTOR *D) { D->GcdMemoryType=EfiGcdMemoryTypeMemoryMappedIo; D->Attributes=EFI_MEMORY_WB; return EFI_SUCCESS; }
static EFI_STATUS EFIAPI Set(EFI_PHYSICAL_ADDRESS A,UINT64 Length,UINT64 Attributes) { SetCount++;LastAttributes=Attributes; return FailMap ? EFI_DEVICE_ERROR : EFI_SUCCESS; }
static EFI_STATUS EFIAPI Convert(UINTN Flags,VOID **Pointer) { ConvertCount++; if(FailConvert)return EFI_NOT_FOUND;*Pointer=(VOID*)((UINTN)*Pointer+0x1000000000ULL);return EFI_SUCCESS; }
UINT32 EFIAPI PciExpressRead32(UINTN A) { if(!Valid)return 0xffffffff;switch(A&0xfff){case 0:return 0x9107104d;case 0x18:return 0x8520000c;case 0x20:return 0x8540000c;default:return 0;} }
UINT16 EFIAPI PciExpressRead16(UINTN A) { return 7; }
UINT8 EFIAPI MmioRead8(UINTN A){return 0;}
UINT16 EFIAPI MmioRead16(UINTN A){return 0;}
UINT32 EFIAPI MmioRead32(UINTN A){return 0;}
UINT8 EFIAPI MmioWrite8(UINTN A,UINT8 V){Writes++;return V;}
UINT16 EFIAPI MmioWrite16(UINTN A,UINT16 V){Writes++;return V;}
UINT32 EFIAPI MmioWrite32(UINTN A,UINT32 V){Writes++;return V;}
UINT64 EFIAPI AsmReadTsc(VOID){return 0;}
VOID EFIAPI AsmWbinvd(VOID){}
VOID EFIAPI CpuPause(VOID){}
VOID EFIAPI DisableInterrupts(VOID){}
UINT32 EFIAPI InterlockedCompareExchange32(volatile UINT32 *V,UINT32 Cmp,UINT32 New){UINT32 Old=*V;if(Old==Cmp)*V=New;return Old;}
int TestInit(int ValidDevice,int MappingFailure) {
 Valid=ValidDevice;FailMap=MappingFailure;FailConvert=0;EventCount=0;SetCount=0;ConvertCount=0;Writes=0;
 mAvailable=FALSE;mMapped=FALSE;mMailbox=0x85400000;mDoorbell=0x85308000;
 Bs.CreateEventEx=Create;Bs.CloseEvent=Close;Ds.GetMemorySpaceDescriptor=Get;Ds.SetMemorySpaceAttributes=Set;Rt.ConvertPointer=Convert;gRT=&Rt;
 return Ps5ResetConstructor(NULL,NULL)!=EFI_SUCCESS;
}
void TestExit(void){ExitBootServices(NULL,NULL);}
void TestReady(int Failure){FailMap=Failure;MapRuntimePages(NULL,NULL);}
void TestConvert(int Failure){FailConvert=Failure;gRT=(VOID*)0x1234;ConvertRuntimePointers(NULL,NULL);}
UINT64 TestValue(unsigned Index){switch(Index){case 0:return mAvailable;case 1:return mMapped;case 2:return mMailbox;case 3:return mDoorbell;case 4:return SetCount;case 5:return ConvertCount;case 6:return LastAttributes;case 7:return Writes;case 8:return EventCount;default:return 0;}}
''')
        lib=work/'reset.so'
        subprocess.run(['gcc','-shared','-fPIC','-fshort-wchar','-DPS5_EDK2','-DMDEPKG_NDEBUG',
                        '-I'+str(EDK/'MdePkg/Include'),'-I'+str(EDK/'MdePkg/Include/X64'),
                        '-I'+str(EDK/'MdeModulePkg/Include'),'-I'+str(HERE),str(work/'mock.c'),str(HERE/'icc-power.c'),'-o',str(lib)],check=True)
        cls.lib=C.CDLL(str(lib));cls.lib.TestValue.argtypes=[C.c_uint];cls.lib.TestValue.restype=C.c_uint64
    @classmethod
    def tearDownClass(cls):cls.work.cleanup()
    def v(self,index):return self.lib.TestValue(index)
    def test_constructor_no_power_writes_and_runtime_pages(self):
        self.assertEqual(self.lib.TestInit(1,0),0)
        self.assertEqual([self.v(i) for i in (0,1,4,7,8)],[1,1,2,0,3])
        self.assertEqual(self.v(6),0x8000000000000001)
    def test_unverified_device_has_no_mapping_or_power_writes(self):
        self.lib.TestInit(0,0);self.lib.TestConvert(0)
        self.assertEqual([self.v(i) for i in (0,1,4,5,7)],[0,0,0,0,0])
    def test_ready_event_reapplies_attributes(self):
        self.lib.TestInit(1,0);self.lib.TestReady(0)
        self.assertEqual(self.v(4),4);self.assertEqual(self.v(1),1)
    def test_mapping_failure_disables_virtual_runtime_access(self):
        self.lib.TestInit(1,1);self.lib.TestConvert(0)
        self.assertEqual(self.v(0),0);self.assertEqual(self.v(5),0)
    def test_conversion_uses_private_rt_and_converts_both_regions(self):
        self.lib.TestInit(1,0);self.lib.TestConvert(0)
        self.assertEqual(self.v(2),0x1085400000);self.assertEqual(self.v(3),0x1085308000)
        self.assertEqual(self.v(5),3);self.assertEqual(self.v(0),1)
    def test_exit_without_runtime_mapping_disables_device(self):
        self.lib.TestInit(1,1);self.lib.TestExit()
        self.assertEqual(self.v(0),0)
    def test_failed_conversion_disables_device(self):
        self.lib.TestInit(1,0);self.lib.TestConvert(1)
        self.assertEqual(self.v(0),0)

@unittest.skipUnless((EDK/'MdePkg/Include/Base.h').exists(),'EDK headers required')
class WarmTrampolineTests(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.work=tempfile.TemporaryDirectory();work=Path(cls.work.name)
        source=HERE/'Ps5PlatformPkg/Library/Ps5ResetSystemLib/Ps5ResetSystemLib.c'
        (work/'warm.c').write_text('#define PS5_FB_BASE 0\n#include "'+str(source)+'"\n'+r'''
static EFI_BOOT_SERVICES Bs;
static EFI_DXE_SERVICES Ds;
static EFI_RUNTIME_SERVICES Rt;
EFI_BOOT_SERVICES *gBS=&Bs;
EFI_DXE_SERVICES *gDS=&Ds;
EFI_RUNTIME_SERVICES *gRT=&Rt;
EFI_GUID gEfiEventReadyToBootGuid={0};
EFI_GUID gEfiEventExitBootServicesGuid={0};
EFI_GUID gEfiEventVirtualAddressChangeGuid={0};
EFI_GUID gEfiGlobalVariableGuid={0};
EFI_GUID gEfiGraphicsOutputProtocolGuid={0};
VOID *EFIAPI CopyMem(VOID *D,CONST VOID *S,UINTN L){(void)D;(void)S;(void)L;return D;}
UINT64 EFIAPI AsmReadMsr64(UINT32 I){(void)I;return 0;}
INTN EFIAPI CompareMem(CONST VOID *A,CONST VOID *B,UINTN L){(void)A;(void)B;(void)L;return 0;}
VOID *EFIAPI AllocateReservedPages(UINTN P){(void)P;return NULL;}
VOID *EFIAPI ZeroMem(VOID *B,UINTN L){(void)B;(void)L;return B;}
UINTN EFIAPI AsmReadCr4(VOID){return 0;}
VOID EFIAPI AsmReadIdtr(IA32_DESCRIPTOR *D){D->Base=0;D->Limit=0;}
UINT32 EFIAPI PciExpressRead32(UINTN A){(void)A;return 0xffffffff;}
UINT16 EFIAPI PciExpressRead16(UINTN A){(void)A;return 0xffff;}
UINT8 EFIAPI MmioRead8(UINTN A){(void)A;return 0;}
UINT16 EFIAPI MmioRead16(UINTN A){(void)A;return 0;}
UINT32 EFIAPI MmioRead32(UINTN A){(void)A;return 0;}
UINT8 EFIAPI MmioWrite8(UINTN A,UINT8 V){(void)A;return V;}
UINT16 EFIAPI MmioWrite16(UINTN A,UINT16 V){(void)A;return V;}
UINT32 EFIAPI MmioWrite32(UINTN A,UINT32 V){(void)A;return V;}
UINT64 EFIAPI AsmReadTsc(VOID){return 0;}
VOID EFIAPI AsmWbinvd(VOID){}
VOID EFIAPI CpuPause(VOID){}
VOID EFIAPI DisableInterrupts(VOID){}
UINT32 EFIAPI InterlockedCompareExchange32(volatile UINT32 *V,UINT32 Cmp,UINT32 New){UINT32 Old=*V;if(Old==Cmp)*V=New;return Old;}
static UINT64 WarmTestVaShift;
static EFI_STATUS EFIAPI WarmTestConvert(UINTN Flags,VOID **Pointer) {
  (void)Flags;
  *Pointer=(VOID*)((UINTN)*Pointer + WarmTestVaShift);
  return EFI_SUCCESS;
}
static UINT64 WarmTestTables[9][512] __attribute__((aligned(4096)));
UINT64 WarmTestMapVirtual(UINT64 CodePhys, UINT64 CodeLen, UINT64 ParamsPhys, UINT64 Shift) {
  WarmTestVaShift = Shift;
  Rt.ConvertPointer = WarmTestConvert;
  mPrivateRt = &Rt;
  for (int i = 0; i < 9; i++) {
    for (int j = 0; j < 512; j++) WarmTestTables[i][j] = 0;
    mWarmVaTables[i] = WarmTestTables[i];
  }
  mWarmPhys = CodePhys;
  mWarmVa = CodePhys;
  mWarmCodeLen = CodeLen;
  mWarmParamsPhys = ParamsPhys;
  mWarmParams = (PS5_WARM_PARAMS *)(UINTN)ParamsPhys;
  mWarmReady = TRUE;
  WarmMapVirtual();
  if (!mWarmReady) return 0;
  if (mWarmVa != CodePhys + Shift) return 1;
  if ((UINT64)(UINTN)mWarmParams != ParamsPhys + Shift) return 2;
  /* Check both pages are present in mWarmVaTables */
  UINT64 Va = mWarmVa, PVa = (UINT64)(UINTN)mWarmParams;
  UINT64 *Pdpt = mWarmVaTables[0];
  UINT64 E3 = Pdpt[(Va >> 30) & 511]; if (!(E3 & 1)) return 3;
  UINT64 *Pd = (UINT64 *)(UINTN)(E3 & ~0xFFFULL);
  UINT64 E2 = Pd[(Va >> 21) & 511]; if (!(E2 & 1)) return 4;
  UINT64 *Pt = (UINT64 *)(UINTN)(E2 & ~0xFFFULL);
  if ((Pt[(Va >> 12) & 511] & ~0xFFFULL) != (CodePhys & ~0xFFFULL)) return 5;
  UINT64 PE3 = Pdpt[(PVa >> 30) & 511]; if (!(PE3 & 1)) return 6;
  UINT64 *PPd = (UINT64 *)(UINTN)(PE3 & ~0xFFFULL);
  UINT64 PE2 = PPd[(PVa >> 21) & 511]; if (!(PE2 & 1)) return 7;
  UINT64 *PPt = (UINT64 *)(UINTN)(PE2 & ~0xFFFULL);
  if ((PPt[(PVa >> 12) & 511] & ~0xFFFULL) != (ParamsPhys & ~0xFFFULL)) return 8;
  return 42;
}
UINT64 WarmMetric(unsigned Idx){
  switch(Idx){
    case 0:return (UINT64)(ps5_warm_tramp_end - ps5_warm_tramp_start);
    case 1:return (UINT64)sizeof(PS5_WARM_PARAMS);
    case 2:return (UINT64)(ps5_warm_idt_end - ps5_warm_idt_start);
    case 3:return (UINT64)(ps5_warm_idt_iret - ps5_warm_idt_start);
    case 4:return (UINT64)(ps5_warm_idt_gp - ps5_warm_idt_start);
    case 5:return (UINT64)(ps5_warm_idt_fault - ps5_warm_idt_start);
    case 6:return (UINT64)OFFSET_OF(PS5_WARM_PARAMS, ParamsPhys);
    default:return 0;
  }
}
''')
        lib=work/'warm.so'
        subprocess.run(['gcc','-shared','-fPIC','-fshort-wchar','-Wall','-Werror','-DPS5_EDK2','-DPS5_WARM_REENTRY','-DMDEPKG_NDEBUG',
                        '-I'+str(EDK/'MdePkg/Include'),'-I'+str(EDK/'MdePkg/Include/X64'),
                        '-I'+str(EDK/'MdeModulePkg/Include'),'-I'+str(HERE),str(work/'warm.c'),str(HERE/'icc-power.c'),'-o',str(lib)],check=True)
        cls.lib=C.CDLL(str(lib));cls.lib.WarmMetric.argtypes=[C.c_uint];cls.lib.WarmMetric.restype=C.c_uint64
        cls.lib.WarmTestMapVirtual.argtypes=[C.c_uint64,C.c_uint64,C.c_uint64,C.c_uint64];cls.lib.WarmTestMapVirtual.restype=C.c_uint64
    @classmethod
    def tearDownClass(cls):cls.work.cleanup()
    def test_trampoline_and_idt_fit_within_single_pages(self):
        tramp_len=self.lib.WarmMetric(0)
        params_size=self.lib.WarmMetric(1)
        idt_len=self.lib.WarmMetric(2)
        iret_off=self.lib.WarmMetric(3)
        gp_off=self.lib.WarmMetric(4)
        fault_off=self.lib.WarmMetric(5)
        params_phys_off=self.lib.WarmMetric(6)
        self.assertGreater(tramp_len, 256)
        self.assertLessEqual(tramp_len, 4096)
        self.assertEqual(params_size, 224)
        self.assertEqual(params_phys_off, 216)
        self.assertGreater(idt_len, 32)
        self.assertLessEqual(idt_len, 4096)
        self.assertLess(iret_off, idt_len)
        self.assertLess(gp_off, idt_len)
        self.assertLess(fault_off, idt_len)
    def test_warm_map_virtual_maps_code_and_params(self):
        # Same 2 MiB region
        self.assertEqual(self.lib.WarmTestMapVirtual(0x41001000, 1200, 0x41005000, 0xFFFFF80000000000), 42)
        # Disjoint 1 GiB regions and code straddling a 4 KiB boundary
        self.assertEqual(self.lib.WarmTestMapVirtual(0x41001E00, 1200, 0x82005000, 0xFFFFF80000000000), 42)

if __name__=='__main__':unittest.main()
