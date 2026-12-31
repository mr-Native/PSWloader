"""Real DXE entry with mocked services/transport, never hardware MMIO."""
import ctypes as C
import os
from pathlib import Path
import subprocess
import tempfile
import unittest
HERE=Path(__file__).parent.resolve()
EDK=Path(os.environ.get('PS5_EDK2_ROOT',os.environ.get('PSW_WORK', '/opt/pswloader-work') + '/edk2'))

@unittest.skipUnless((EDK/'MdePkg/Include/Base.h').exists(),'EDK headers required')
class ProbeTests(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.work=tempfile.TemporaryDirectory();work=Path(cls.work.name)
        source=HERE/'Ps5PlatformPkg/HdmiProbeDxe/HdmiProbeDxe.c'
        (work/'mock.c').write_text('#include "'+str(source)+'"\n'+r'''
static int Valid,MapKind,Reply,Queries,Polls,Irq,Tpl,WrongContext,ExpectedIrq;
static int PrepReply,PrepCalls;
#ifdef PS5_HDMI_PREPARE
static PS5_HDMI_VIDEO_PROTOCOL *Installed;
static int SubmitCalls,SubmitReply,InstallCalls,ReentryBlocked,StopCalls,StopReply;
EFI_GUID gEfiSimpleTextInProtocolGuid,gEfiSimpleTextInputExProtocolGuid,gEfiDevicePathProtocolGuid;
static EFI_STATUS EFIAPI Install(EFI_HANDLE *H,EFI_GUID *G,EFI_INTERFACE_TYPE T,VOID *P){
 if(Irq!=ExpectedIrq||Tpl!=TPL_APPLICATION)WrongContext++;
 Installed=P;InstallCalls++;return EFI_SUCCESS;
}
int ps5_flava3_video_stage_mode(const struct ps5_hdmi_config*C,unsigned S,const struct ps5_flava3_mode*M,struct ps5_hdmi_commands*P){return C->converter!=2||(S>7&&S!=11)||M?-1:0;}
int ps5_flava3_video_stage_modex(const struct ps5_hdmi_config*C,unsigned S,const struct ps5_flava3_mode_x*M,struct ps5_hdmi_commands*P){return C->converter!=2||(S>7&&S!=11)||M?-1:0;}
VOID *EFIAPI CopyMem(VOID *D,CONST VOID *S,UINTN N){unsigned char *d=D;const unsigned char *s=S;while(N--)*d++=*s++;return D;}
VOID *EFIAPI ZeroMem(VOID *D,UINTN N){unsigned char *d=D;while(N--)*d++=0;return D;}   /* r5.1 ButtonReadEx */
int ps5_flava3_prepare_stage(const struct ps5_hdmi_config*C,unsigned S,struct ps5_hdmi_commands*P){return C->converter!=2||S>2?-1:0;}
int ps5_verde_edid_stage(struct ps5_hdmi_commands*P){return 0;}
int ps5_verde_video_stage_mode(const struct ps5_hdmi_config*C,unsigned S,const struct ps5_flava3_mode*M,struct ps5_hdmi_commands*P){return C->converter!=3||S>14?-1:((S==4||S==5||S==8||S==9||S==10||S==14)?1:0);}
int ps5_hdmi_commands_submit(const struct ps5_icc_io*Io,const struct ps5_hdmi_commands*P,ps5_icc_notification C,void*Context){
 SubmitCalls++;if(Irq||Tpl!=TPL_HIGH_LEVEL||C!=ps5_edid_notification||Context!=&mEdid||Io->timeout_ticks!=TSC_HZ*12)WrongContext++;
 ReentryBlocked=Installed->Stage(0)==EFI_ALREADY_STARTED;return SubmitReply;
}
int ps5_hdmi_register_read(const struct ps5_icc_io*Io,uint16_t R,unsigned N,uint8_t*O,ps5_icc_notification C,void*Context){if(Irq||Tpl!=TPL_HIGH_LEVEL)WrongContext++;O[0]=0x42;return 0;}
#include "button-keys.c"
int ReadStage(void){uint8_t V=0;return Installed&&Installed->Read(0x60f8,1,&V)==EFI_SUCCESS&&V==0x42;}
int Stage(int N,int Result){SubmitReply=Result;return Installed&&Installed->Stage(N)==EFI_SUCCESS;}
int StageCount(void){return SubmitCalls;}
int Reentry(void){return ReentryBlocked;}
int ps5_icc_query(const struct ps5_icc_io *io,uint8_t service,uint16_t type,const uint8_t *payload,unsigned payload_bytes,uint8_t *output,unsigned capacity,unsigned *output_bytes){
 StopCalls++;
 if(!io||Irq||Tpl!=TPL_HIGH_LEVEL||service!=2||type!=0x1f||payload||payload_bytes||output||capacity||output_bytes||io->timeout_ticks!=TSC_HZ*12)WrongContext++;
 return StopReply;
}
int StopCount(void){return StopCalls;}
void SetStop(int V){StopReply=V;}
#endif
static UINT64 Clock;
static EFI_BOOT_SERVICES Bs;
static EFI_DXE_SERVICES Ds;
EFI_BOOT_SERVICES *gBS=&Bs;
EFI_SYSTEM_TABLE *gST=NULL;
static EFI_STATUS EFIAPI MockGetVariable(CHAR16*N,EFI_GUID*G,UINT32*A,UINTN*S,VOID*D){(void)N;(void)G;(void)A;(void)S;(void)D;return EFI_NOT_FOUND;}   /* r6.1: no PswLed -> default light */
static int UsbcCalls,UsbcBad,UsbcFailFirstMode,UsbcModeTries,UsbcTableOk,UsbcTableCalls,UsbcWorkCalls,UsbcVarWrites,UsbcVarTbl,UsbcVarMode;
static int UsbcModeSeqLen,UsbcModeSeq[8],UsbcVbusSeqLen,UsbcVbusSeq[8],UsbcMockWarmMode,UsbcMockConn,UsbcMockAlt,UsbcMockHpd;
static EFI_STATUS EFIAPI MockSetVariable(CHAR16*N,EFI_GUID*G,UINT32 A,UINTN S,VOID*D){
 (void)G;(void)A;
 if(N && N[0]=='P' && S>=2 && D){const UINT8*b=D;UsbcVarWrites++;UsbcVarTbl=b[0];UsbcVarMode=b[1];}
 return EFI_SUCCESS;
}
static EFI_RUNTIME_SERVICES Rt={.GetVariable=MockGetVariable,.SetVariable=MockSetVariable};
EFI_RUNTIME_SERVICES *gRT=&Rt;
UINTN EFIAPI UnicodeSPrint(CHAR16 *B,UINTN S,CONST CHAR16 *F,...){return 0;}
static EFI_STATUS EFIAPI MockCreateEvent(UINT32 T,EFI_TPL P,EFI_EVENT_NOTIFY N,VOID *C,EFI_EVENT *E){*E=(EFI_EVENT)1;return EFI_SUCCESS;}
VOID *EFIAPI SetMem(VOID *B,UINTN L,UINT8 V){unsigned char *p=B;while(L--)*p++=V;return B;}   /* r5.20 VideoDiagIcc */
static EFI_STATUS EFIAPI MockCreateEventEx(UINT32 T,EFI_TPL P,EFI_EVENT_NOTIFY N,CONST VOID *C,CONST EFI_GUID *G,EFI_EVENT *E){*E=(EFI_EVENT)1;return EFI_SUCCESS;}   /* button input (r5.17) */
static EFI_STATUS EFIAPI MockSetTimer(EFI_EVENT E,EFI_TIMER_DELAY T,UINT64 D){return EFI_SUCCESS;}
static EFI_STATUS EFIAPI MockInstallMulti(EFI_HANDLE *H,...){return EFI_SUCCESS;}
EFI_DXE_SERVICES *gDS=&Ds;
static EFI_TPL EFIAPI Raise(EFI_TPL New){int Old=Tpl;Tpl=New;return Old;}
static VOID EFIAPI Restore(EFI_TPL Old){Tpl=Old;}
static EFI_STATUS EFIAPI Get(EFI_PHYSICAL_ADDRESS A,EFI_GCD_MEMORY_SPACE_DESCRIPTOR *D){
 D->BaseAddress=A;D->Length=MapKind==2?128:4096;D->GcdMemoryType=EfiGcdMemoryTypeMemoryMappedIo;
 D->Attributes=MapKind==1?EFI_MEMORY_WB:EFI_MEMORY_UC;return MapKind==3?EFI_NOT_FOUND:EFI_SUCCESS;
}
UINT32 EFIAPI PciExpressRead32(UINTN A){if(!Valid)return 0xffffffff;switch(A&0xfff){case 0:return 0x9107104d;case 0x18:return 0x8520000c;case 0x20:return 0x8540000c;default:return 0;}}
UINT16 EFIAPI PciExpressRead16(UINTN A){return 7;}
UINT8 EFIAPI MmioRead8(UINTN A){return 0;}
UINT16 EFIAPI MmioRead16(UINTN A){return 0;}
UINT32 EFIAPI MmioRead32(UINTN A){return 0;}
UINT8 EFIAPI MmioWrite8(UINTN A,UINT8 V){return V;}
UINT16 EFIAPI MmioWrite16(UINTN A,UINT16 V){return V;}
UINT32 EFIAPI MmioWrite32(UINTN A,UINT32 V){return V;}
UINT64 EFIAPI AsmReadTsc(VOID){Clock+=TSC_HZ/100;return Clock;}
VOID EFIAPI CpuPause(VOID){}
BOOLEAN EFIAPI SaveAndDisableInterrupts(VOID){int Old=Irq;Irq=0;return Old;}
BOOLEAN EFIAPI SetInterruptState(BOOLEAN New){Irq=New;return New;}
void ps5_edid_notification(void *C,uint8_t S,uint16_t T,const uint8_t *P,unsigned N){}
static int UsbcCalls,UsbcBad;
int ps5_icc_query_events(const struct ps5_icc_io*io,uint8_t service,uint16_t type,const uint8_t*payload,unsigned bytes,uint8_t*out,unsigned cap,unsigned*ob,ps5_icc_notification cb,void*ctx){
 if(service==0x12 && type==0x19){
  UsbcTableCalls++;
  if(!UsbcTableOk)return -1;
  if(out && cap>=2){out[0]=0;out[1]=0;}
  if(ob)*ob=2;
  return 0;
 }
 if(service==0x05 && type==0x00){if(bytes==2 && payload && payload[0]==2 && UsbcVbusSeqLen<8)UsbcVbusSeq[UsbcVbusSeqLen++]=payload[1];if(bytes==2 && payload && payload[0]==2 && payload[1]==0)UsbcBad++;return 0;}
 if(service==0x12 && type==0x11){
  if(out && cap>=3){out[0]=0;out[1]=0;out[2]=(UINT8)UsbcMockWarmMode;}
  if(ob)*ob=3;
  return 0;
 }
 if(service==0x12 && type==0x0c){
  if(out && cap>=11){
   for(unsigned k=0;k<11;k++)out[k]=0;
   out[2]=(UINT8)UsbcMockConn;
   out[8]=(UINT8)UsbcMockAlt;
   out[10]=(UINT8)UsbcMockHpd;
  }
  if(ob)*ob=11;
  return 0;
 }
 if(service==0x12 && type==0x15){UsbcWorkCalls++;return 0;}
 if(service==0x12){
  UsbcCalls++;
  UsbcModeTries++;
  if(UsbcModeSeqLen<8)UsbcModeSeq[UsbcModeSeqLen++]=payload[1];
  if(type!=0x10||bytes!=2||payload[0]!=0||payload[1]!=5||Irq||Tpl!=TPL_HIGH_LEVEL)UsbcBad++;
  if(UsbcFailFirstMode>0){UsbcFailFirstMode--;return -2;}
  UsbcMockWarmMode=payload[1];
  return 0;
 }
 return -1;}
int Run(int Device,int Mapping,int Result,int InitialIrq);
int RunUsbcRetry(int FailCount){
 UsbcTableOk=1;UsbcTableCalls=0;UsbcWorkCalls=0;UsbcFailFirstMode=FailCount;UsbcModeTries=0;UsbcVarWrites=0;UsbcVarTbl=0;UsbcVarMode=0;UsbcCalls=0;UsbcBad=0;
 UsbcModeSeqLen=0;UsbcVbusSeqLen=0;UsbcMockWarmMode=4;UsbcMockConn=1;UsbcMockAlt=1;UsbcMockHpd=1;
 mUsbcBootTbl=0;mUsbcVarWritten=FALSE;
 int ok=Run(1,0,0,1);
 UsbcTableOk=0;UsbcFailFirstMode=0;
 return ok;
}
int RunUsbcWarm(int InitialMode,int Conn,int Alt,int Hpd,int FailCount){
 UsbcTableOk=1;UsbcTableCalls=0;UsbcWorkCalls=0;UsbcFailFirstMode=FailCount;UsbcModeTries=0;UsbcVarWrites=0;UsbcVarTbl=0;UsbcVarMode=0;UsbcCalls=0;UsbcBad=0;
 UsbcModeSeqLen=0;UsbcVbusSeqLen=0;UsbcMockWarmMode=InitialMode;UsbcMockConn=Conn;UsbcMockAlt=Alt;UsbcMockHpd=Hpd;
 mUsbcBootTbl=0;mUsbcVarWritten=FALSE;
 int ok=Run(1,0,0,1);
 UsbcTableOk=0;UsbcFailFirstMode=0;
 return ok;
}
int UsbcModeSeqAt(int I){return (I>=0 && I<UsbcModeSeqLen)?UsbcModeSeq[I]:-1;}
int UsbcVbusSeqAt(int I){return (I>=0 && I<UsbcVbusSeqLen)?UsbcVbusSeq[I]:-1;}
int UsbcValue(int N){switch(N){case 0:return UsbcCalls;case 1:return UsbcBad;case 2:return UsbcModeTries;case 3:return UsbcVarWrites;case 4:return UsbcVarTbl;case 5:return UsbcVarMode;case 6:return UsbcModeSeqLen;case 7:return UsbcVbusSeqLen;case 8:return UsbcTableCalls;case 9:return UsbcWorkCalls;default:return -1;}}
int ps5_hdmi_read_config_events(const struct ps5_icc_io *Io,struct ps5_hdmi_config *Out,ps5_icc_notification C,void *Context){
 Queries++;if(Irq||Tpl!=TPL_HIGH_LEVEL||C!=ps5_edid_notification||Context!=&mEdid)WrongContext++;
 *Out=(struct ps5_hdmi_config){0};Out->converter=2;return Reply;
}
int ps5_icc_poll(const struct ps5_icc_io *Io,ps5_icc_notification C,void *Context){Polls++;return 0;}
int ps5_flava3_prepare(const struct ps5_icc_io *Io,const struct ps5_hdmi_config *Config,unsigned *Completed,ps5_icc_notification C,void *Context) {
 PrepCalls++;if(Irq||Tpl!=TPL_HIGH_LEVEL||C!=ps5_edid_notification||Context!=&mEdid||Config->converter!=2)WrongContext++;
 *Completed=PrepReply?1:3;return PrepReply;
}
int Run(int Device,int Mapping,int Result,int InitialIrq){
 Valid=Device;MapKind=Mapping;Reply=Result;Irq=ExpectedIrq=InitialIrq;Tpl=TPL_APPLICATION;
 Queries=Polls=WrongContext=0;Clock=0;Bs.RaiseTPL=Raise;Bs.RestoreTPL=Restore;Ds.GetMemorySpaceDescriptor=Get;
#ifdef PS5_HDMI_PREPARE
 Installed=NULL;SubmitCalls=InstallCalls=ReentryBlocked=StopCalls=StopReply=0;Bs.InstallProtocolInterface=Install;Bs.CreateEvent=MockCreateEvent;Bs.CreateEventEx=MockCreateEventEx;Bs.SetTimer=MockSetTimer;Bs.InstallMultipleProtocolInterfaces=MockInstallMulti;
#endif
 return Ps5HdmiProbeEntry(NULL,NULL)==EFI_SUCCESS;
}
int RunPrepared(int Device,int Mapping,int QueryResult,int PreparationResult,int InitialIrq) {
 PrepReply=PreparationResult;PrepCalls=0;return Run(Device,Mapping,QueryResult,InitialIrq);
}
int PrepCount(void){return PrepCalls;}
int Value(int N){switch(N){case 0:return Queries;case 1:return Polls;case 2:return Irq;case 3:return Tpl;default:return WrongContext;}}
''')
        output=work/'probe.so'
        subprocess.run(['gcc','-shared','-fPIC','-fshort-wchar','-DPS5_EDK2','-DPS5_NO_WARM_MARKER','-DPS5_NO_PROGRESS_CELL','-DMDEPKG_NDEBUG','-I'+str(HERE),'-I'+str(EDK/'MdePkg/Include'),'-I'+str(EDK/'MdePkg/Include/X64'),str(work/'mock.c'),'-o',str(output)],check=True)
        cls.lib=C.CDLL(str(output))
        prepared=work/'prepared.so'
        subprocess.run(['gcc','-shared','-fPIC','-fshort-wchar','-DPS5_EDK2','-DPS5_NO_WARM_MARKER','-DPS5_NO_PROGRESS_CELL','-DPS5_HDMI_PREPARE','-DMDEPKG_NDEBUG','-I'+str(HERE),'-I'+str(EDK/'MdePkg/Include'),'-I'+str(EDK/'MdePkg/Include/X64'),str(work/'mock.c'),'-o',str(prepared)],check=True)
        cls.prepared=C.CDLL(str(prepared))
        warm=work/'warm.so'
        subprocess.run(['gcc','-shared','-fPIC','-fshort-wchar','-DPS5_EDK2','-DPS5_TEST_FORCE_WARM','-DPS5_NO_PROGRESS_CELL','-DMDEPKG_NDEBUG','-I'+str(HERE),'-I'+str(EDK/'MdePkg/Include'),'-I'+str(EDK/'MdePkg/Include/X64'),str(work/'mock.c'),'-o',str(warm)],check=True)
        cls.warm=C.CDLL(str(warm))
    @classmethod
    def tearDownClass(cls):cls.work.cleanup()
    def test_guards_do_not_query_or_poll(self):
        for valid,mapping in ((0,0),(1,1),(1,2),(1,3)):
            self.assertEqual(self.lib.Run(valid,mapping,0,1),0)
            self.assertEqual([self.lib.Value(i) for i in range(4)],[0,0,1,4])
    def test_query_failure_restores_interrupts_and_tpl(self):
        for irq in (0,1):
            self.assertEqual(self.lib.Run(1,0,-3,irq),0)
            self.assertEqual([self.lib.Value(i) for i in range(5)],[1,0,irq,4,0])
    def test_success_uses_bounded_poll_and_restores_context(self):
        self.assertEqual(self.lib.Run(1,0,0,1),1)
        self.assertEqual(self.lib.Value(0),1)
        self.assertGreater(self.lib.Value(1),0);self.assertLess(self.lib.Value(1),12)
        self.assertEqual([self.lib.Value(i) for i in (2,3,4)],[1,4,0])

    def test_usbc_enabled_once_after_successful_query(self):
        """v3.23: like PS5 Linux spcie_icc_init: ICC 0x12/0x10 {0,5} inside the ICC critical section."""
        before = self.lib.UsbcValue(0)
        self.assertTrue(self.lib.Run(1, 0, 0, 1))
        self.assertEqual(self.lib.UsbcValue(0), before + 1)
        self.assertEqual(self.lib.UsbcValue(1), 0)
        self.assertFalse(self.lib.Run(1, 0, -3, 1))      # failed HDMI config query -> no USB-C command
        self.assertEqual(self.lib.UsbcValue(0), before + 1)

    def test_usbc_retries_on_busy_minus2_and_publishes_boot_init_var(self):
        """r6.2.65: warm re-entry ICC mailbox busy (-2) must drain+retry SET_PDCON_OP_MODE and publish Ps5UsbcBootInit."""
        self.assertTrue(self.lib.RunUsbcRetry(1))
        self.assertEqual(self.lib.UsbcValue(1), 0)
        self.assertEqual(self.lib.UsbcValue(2), 2)
        self.assertEqual(self.lib.UsbcValue(3), 1)
        self.assertEqual(self.lib.UsbcValue(4), 8)
        self.assertEqual(self.lib.UsbcValue(5), 5)
        self.assertEqual(self.lib.UsbcValue(6), 2)
        self.assertEqual([self.lib.UsbcModeSeqAt(0), self.lib.UsbcModeSeqAt(1)], [5, 5])
        self.assertEqual(self.lib.UsbcValue(7), 1)
        self.assertEqual(self.lib.UsbcVbusSeqAt(0), 1)

    def test_usbc_warm_entry_preserves_active_dp_and_recovers_empty(self):
        """r6.2.69: warm re-entry preserves active DP Alt-Mode (mode=5, conn=3, alt=2) with zero writes,
        and never sends VBUS=0 ({2,0}) or PDCON mode 4."""
        # Active DP Alt-Mode: ZERO writes (no allowlist, no VBUS, no SOC_WORKING, no SET_PDCON_OP_MODE), still publishes Ps5UsbcBootInit(tbl=8, mode=5).
        self.assertTrue(self.warm.RunUsbcWarm(5, 3, 2, 2, 0))
        self.assertEqual(self.warm.UsbcValue(1), 0)  # no bad calls (no VBUS=0, no mode=4)
        self.assertEqual(self.warm.UsbcValue(6), 0)  # 0 SET_PDCON_OP_MODE writes
        self.assertEqual(self.warm.UsbcValue(7), 0)  # 0 VBUS writes
        self.assertEqual(self.warm.UsbcValue(8), 0)  # 0 SET_SUPPORTED_DEVS writes
        self.assertEqual(self.warm.UsbcValue(9), 0)  # 0 NOTIFY_SOC_WORKING writes
        self.assertEqual(self.warm.UsbcValue(3), 1)  # Ps5UsbcBootInit written
        self.assertEqual(self.warm.UsbcValue(4), 8)  # tbl=8
        self.assertEqual(self.warm.UsbcValue(5), 5)  # mode=5
        # Empty / non-DP port on warm re-entry: runs cold-boot sequence (allowlist + VBUS=1 + SOC_WORKING + mode=5), NEVER VBUS=0 or mode=4.
        self.assertTrue(self.warm.RunUsbcWarm(5, 1, 1, 1, 0))
        self.assertEqual(self.warm.UsbcValue(1), 0)
        self.assertEqual(self.warm.UsbcValue(6), 1)
        self.assertEqual(self.warm.UsbcModeSeqAt(0), 5)
        self.assertEqual(self.warm.UsbcValue(7), 1)
        self.assertEqual(self.warm.UsbcVbusSeqAt(0), 1)
        self.assertEqual(self.warm.UsbcValue(8), 1)
        self.assertEqual(self.warm.UsbcValue(9), 1)
        self.assertEqual(self.warm.UsbcValue(3), 1)
        self.assertEqual(self.warm.UsbcValue(4), 8)
        self.assertEqual(self.warm.UsbcValue(5), 5)

    def test_preparation_explicit_only_and_context_restored(self):
        for irq in (0,1):
            for result in (0,-3,-6):
                self.assertEqual(self.prepared.RunPrepared(1,0,0,result,irq),int(result==0))
                self.assertEqual(self.prepared.PrepCount(),1)
                self.assertEqual([self.prepared.Value(i) for i in (2,3,4)],[irq,4,0])
                self.assertEqual(self.prepared.Value(1)>0,result==0)
        self.assertEqual(self.lib.RunPrepared(1,0,0,0,1),1)
        self.assertEqual(self.lib.PrepCount(),0)
    def test_failed_query_or_guard_never_prepares(self):
        for device,mapping,query in ((0,0,0),(1,1,0),(1,0,-3)):
            self.assertEqual(self.prepared.RunPrepared(device,mapping,query,0,1),0)
            self.assertEqual(self.prepared.PrepCount(),0)
            self.assertEqual([self.prepared.Value(i) for i in (2,3,4)],[1,4,0])

    def test_fixed_video_service_restores_context_and_blocks_reentry(self):
        self.assertEqual(self.prepared.RunPrepared(1,0,0,0,1),1)
        for stage in range(11):
            for result in (0,-3):
                self.assertEqual(self.prepared.Stage(stage,result),int(result==0))
                self.assertEqual([self.prepared.Value(i) for i in (2,3,4)],[1,4,0])
                self.assertEqual(self.prepared.Reentry(),1)
        self.assertEqual(self.prepared.ReadStage(),1)
        self.assertEqual([self.prepared.Value(i) for i in (2,3,4)],[1,4,0])
        count=self.prepared.StageCount()
        self.assertEqual(self.prepared.Stage(11,0),1)
        self.assertEqual(self.prepared.StageCount(),count+1)
        self.assertEqual([self.prepared.Value(i) for i in (2,3,4)],[1,4,0])
        count=self.prepared.StageCount()
        self.assertEqual(self.prepared.Stage(12,0),0)
        self.assertEqual(self.prepared.StageCount(),count)

    def test_stage6_stopHdcpHw_once_before_submit_and_abort_skips_packet(self):
        source=(HERE/'Ps5PlatformPkg/HdmiProbeDxe/HdmiProbeDxe.c').read_text()
        self.assertEqual(source.count('ps5_icc_query(&Io,2,0x1f,NULL,0,NULL,0,NULL)'),1)
        self.assertEqual(source.count("PS5 HDMI: stopHdcpHw=%d\\n"),1)
        query=source.index('ps5_icc_query(&Io,2,0x1f,NULL,0,NULL,0,NULL)')
        submit=source.index('ps5_hdmi_commands_submit(&Io,&Packet,ps5_edid_notification,&mEdid)')
        self.assertLess(query,submit)
        self.assertEqual(self.prepared.RunPrepared(1,0,0,0,1),1)
        before=self.prepared.StageCount()
        self.prepared.SetStop(-3)
        self.assertEqual(self.prepared.Stage(6,0),0)
        self.assertEqual(self.prepared.StopCount(),1)
        self.assertEqual(self.prepared.StageCount(),before)
        self.assertEqual([self.prepared.Value(i) for i in (2,3,4)],[1,4,0])
        self.prepared.SetStop(0)
        self.assertEqual(self.prepared.Stage(7,0),1)
        self.assertEqual(self.prepared.Stage(11,0),1)
        self.assertEqual(self.prepared.StopCount(),1)
        self.assertEqual(self.prepared.StageCount(),before+2)
        self.assertEqual(self.prepared.Stage(6,0),1)
        self.assertEqual(self.prepared.StopCount(),2)
        self.assertEqual(self.prepared.StageCount(),before+3)
