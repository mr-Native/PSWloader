/* SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
 * Independent emergency rescue logger (Phase 2 - UEFI):
 * Activates ONLY when a file named \pswloader.txt already exists in the root
 * of any mounted FAT32 filesystem. Never creates the file and is completely
 * independent of PS5UEFI.LOG / PS5DIAG.LOG / LogExportDxe.
 */
#ifndef PS5_RESCUE_LOG_H
#define PS5_RESCUE_LOG_H

#include <Guid/FileInfo.h>
#include <Guid/FileSystemInfo.h>
#include <Protocol/PciIo.h>
#include <Protocol/GraphicsOutput.h>

STATIC UINT64 mPs5RescueRingPos = 0;
STATIC BOOLEAN mPs5RescueFullDumped = FALSE;

STATIC EFI_GUID mPs5RescueFileInfoGuid = EFI_FILE_INFO_ID;
STATIC EFI_GUID mPs5RescueFsInfoGuid   = EFI_FILE_SYSTEM_INFO_ID;
STATIC EFI_GUID mPs5RescueEdidGuid     = {0x5efc5ae0,0xb753,0x4f7a,{0xa6,0x62,0xe3,0x4d,0x15,0xa6,0xd8,0xe5}};

STATIC VOID Ps5RescueAppendStr(EFI_FILE_PROTOCOL *File, CONST CHAR8 *Str) {
  if (File == NULL || Str == NULL) return;
  UINTN Len = AsciiStrLen(Str);
  if (Len == 0) return;
  File->Write(File, &Len, (VOID *)Str);
}

STATIC VOID EFIAPI Ps5RescuePrintf(EFI_FILE_PROTOCOL *File, CONST CHAR8 *Fmt, ...) {
  CHAR8 Buf[512];
  VA_LIST Args;
  VA_START(Args, Fmt);
  AsciiVSPrint(Buf, sizeof(Buf), Fmt, Args);
  VA_END(Args);
  Ps5RescueAppendStr(File, Buf);
}

STATIC CONST CHAR8 *Ps5RescuePciTag(UINT16 Vid, UINT16 Did, UINT8 ClassCode, UINT8 SubClass) {
  if (Vid == 0x1002) {
    if (Did == 0x13DB || Did == 0x13DD || Did == 0x13FC || Did == 0x13FE || Did == 0x13E9) return "AMD GPU Oberon (PS5 Fat/Slim)";
    if (Did == 0x13DA || Did == 0x13DC) return "AMD GPU Viola (PS5 Pro)";
    if (ClassCode == 0x03) return "AMD GPU (UNKNOWN/NEW REVISION)";
    if (ClassCode == 0x04) return "AMD Audio/HDMI";
  }
  if (ClassCode == 0x01 && SubClass == 0x08) return "NVMe Controller";
  if (ClassCode == 0x01) return "Storage Controller";
  if (ClassCode == 0x0C && SubClass == 0x03) return "USB Host Controller";
  if (ClassCode == 0x02 && SubClass == 0x80) return "Wi-Fi / Wireless";
  if (ClassCode == 0x02 && SubClass == 0x00) return "Ethernet";
  if (ClassCode == 0x06 && SubClass == 0x04) return "PCIe Bridge";
  if (ClassCode == 0x06) return "Bridge";
  return "";
}

STATIC VOID Ps5RescueDumpCpuAndMemory(EFI_FILE_PROTOCOL *Out) {
  UINT32 Eax = 0, Ebx = 0, Ecx = 0, Edx = 0;
  AsmCpuid(1, &Eax, &Ebx, &Ecx, &Edx);
  UINT32 BaseFam = (Eax >> 8) & 0xF;
  UINT32 ExtFam  = (Eax >> 20) & 0xFF;
  UINT32 Family  = (BaseFam == 0xF) ? (BaseFam + ExtFam) : BaseFam;
  UINT32 BaseMod = (Eax >> 4) & 0xF;
  UINT32 ExtMod  = (Eax >> 16) & 0xF;
  UINT32 Model   = (BaseFam == 0x6 || BaseFam == 0xF) ? ((ExtMod << 4) | BaseMod) : BaseMod;
  UINT32 Step    = Eax & 0xF;

  CHAR8 Brand[49];
  ZeroMem(Brand, sizeof(Brand));
  UINT32 *Bp = (UINT32 *)Brand;
  AsmCpuid(0x80000002, &Bp[0], &Bp[1], &Bp[2], &Bp[3]);
  AsmCpuid(0x80000003, &Bp[4], &Bp[5], &Bp[6], &Bp[7]);
  AsmCpuid(0x80000004, &Bp[8], &Bp[9], &Bp[10], &Bp[11]);
  Brand[48] = '\0';

  CONST CHAR8 *SocGuess = "UNKNOWN/NEW PS5 REVISION";
  if (Family == 0x17 && (Model == 0x46 || Model == 0x47 || Model == 0x48))
    SocGuess = "Oberon (PS5 Fat/Slim Zen 2)";
  else if (Family == 0x17 && Model == 0x4D)
    SocGuess = "Viola (PS5 Pro Zen 2)";

  Ps5RescueAppendStr(Out, "\n--- [CPU / SOC / MEMORY MAP] ---\n");
  Ps5RescuePrintf(Out, "  CPUID(1) EAX  : 0x%08x  Family=0x%02x Model=0x%02x Stepping=%u\n", Eax, Family, Model, Step);
  Ps5RescuePrintf(Out, "  CPU Brand     : %a\n", Brand);
  Ps5RescuePrintf(Out, "  Hardware Match: %a\n", SocGuess);

  UINTN MapSize = 0, MapKey = 0, DescSize = 0;
  UINT32 DescVer = 0;
  EFI_STATUS St = gBS->GetMemoryMap(&MapSize, NULL, &MapKey, &DescSize, &DescVer);
  if (St == EFI_BUFFER_TOO_SMALL && DescSize > 0) {
    MapSize += DescSize * 8;
    EFI_MEMORY_DESCRIPTOR *Map = AllocatePool(MapSize);
    if (Map != NULL) {
      St = gBS->GetMemoryMap(&MapSize, Map, &MapKey, &DescSize, &DescVer);
      if (!EFI_ERROR(St)) {
        UINT64 UsablePages = 0, ReservedPages = 0;
        UINTN Count = MapSize / DescSize;
        for (UINTN I = 0; I < Count; I++) {
          EFI_MEMORY_DESCRIPTOR *D = (EFI_MEMORY_DESCRIPTOR *)((UINT8 *)Map + I * DescSize);
          if (D->Type == EfiConventionalMemory || D->Type == EfiBootServicesCode ||
              D->Type == EfiBootServicesData || D->Type == EfiLoaderCode || D->Type == EfiLoaderData)
            UsablePages += D->NumberOfPages;
          else
            ReservedPages += D->NumberOfPages;
        }
        Ps5RescuePrintf(Out, "  Memory Map    : %u entries, Usable=%Lu MiB, Reserved/Other=%Lu MiB\n",
                        (UINT32)Count, (UsablePages * 4096ULL) >> 20, (ReservedPages * 4096ULL) >> 20);
        Ps5RescueAppendStr(Out, "  Usable RAM Regions (>= 1 MiB):\n");
        for (UINTN I = 0; I < Count; I++) {
          EFI_MEMORY_DESCRIPTOR *D = (EFI_MEMORY_DESCRIPTOR *)((UINT8 *)Map + I * DescSize);
          UINT64 Bytes = D->NumberOfPages * 4096ULL;
          if ((D->Type == EfiConventionalMemory || D->Type == EfiBootServicesData || D->Type == EfiBootServicesCode) &&
              Bytes >= (1ULL << 20)) {
            Ps5RescuePrintf(Out, "    type=%2u  0x%012Lx - 0x%012Lx  (%Lu MiB)\n",
                            D->Type, D->PhysicalStart, D->PhysicalStart + Bytes - 1, Bytes >> 20);
          }
        }
        Ps5RescueAppendStr(Out, "  Reserved/MMIO Regions (>= 1 MiB):\n");
        for (UINTN I = 0; I < Count; I++) {
          EFI_MEMORY_DESCRIPTOR *D = (EFI_MEMORY_DESCRIPTOR *)((UINT8 *)Map + I * DescSize);
          UINT64 Bytes = D->NumberOfPages * 4096ULL;
          if (D->Type != EfiConventionalMemory && D->Type != EfiBootServicesData && D->Type != EfiBootServicesCode &&
              Bytes >= (1ULL << 20)) {
            Ps5RescuePrintf(Out, "    type=%2u  0x%012Lx - 0x%012Lx  (%Lu MiB)\n",
                            D->Type, D->PhysicalStart, D->PhysicalStart + Bytes - 1, Bytes >> 20);
          }
        }
      }
      FreePool(Map);
    }
  }
  {
    UINT64 Pat = AsmReadMsr64(0x277), Cap = AsmReadMsr64(0xFE), Def = AsmReadMsr64(0x2FF);
    UINTN Vc = (UINTN)(Cap & 0xFF);
    Ps5RescuePrintf(Out, "  PAT / MTRR    : PAT=0x%016Lx MTRRcap=0x%Lx MTRRdef=0x%Lx\n", Pat, Cap, Def);
    for (UINTN V = 0; V < Vc && V < 16; V++) {
      UINT64 B = AsmReadMsr64(0x200 + 2 * V), M = AsmReadMsr64(0x201 + 2 * V);
      if (M & BIT11)
        Ps5RescuePrintf(Out, "    MTRR[%2u]    : base=0x%012Lx mask=0x%012Lx\n", (UINT32)V, B, M);
    }
    Ps5RescuePrintf(Out, "  CPU MSRs      : APICBASE=0x%Lx EFER=0x%Lx CR0=0x%Lx CR4=0x%Lx\n",
                    AsmReadMsr64(0x1B), AsmReadMsr64(0xC0000080), (UINT64)AsmReadCr0(), (UINT64)AsmReadCr4());
    if (Family == 0x17) {
      Ps5RescuePrintf(Out, "  AMD Mem MSRs  : SYSCFG=0x%Lx TOP_MEM=0x%Lx TOP_MEM2=0x%Lx HWCR=0x%Lx\n",
                      AsmReadMsr64(0xC0010010), AsmReadMsr64(0xC001001A),
                      AsmReadMsr64(0xC001001D), AsmReadMsr64(0xC0010015));
    }
    volatile UINT64 *TrampDiag = (volatile UINT64 *)(UINTN)0x111806680ULL;
    if (TrampDiag[0] == 0x31504D5254575350ULL) {
      Ps5RescuePrintf(Out, "  Warm Trampoline: stage=0x%Lx gp_skip=%Lu last_msr=0x%Lx xhci_halted=%Lu fault=0x%Lx\n",
                      TrampDiag[1], TrampDiag[2], TrampDiag[3], TrampDiag[4], TrampDiag[5]);
    }
    volatile UINT64 *BootCell = (volatile UINT64 *)(UINTN)0x111000000ULL;
    if (BootCell[0] == 0x31544F4F42575350ULL) {
      Ps5RescuePrintf(Out, "  PSWBOOT1 Cell  : code=0x%Lx arg=0x%Lx rip=0x%Lx cr2=0x%Lx\n",
                      BootCell[1], BootCell[2], BootCell[3], BootCell[4]);
    }
  }
}

STATIC VOID Ps5RescueDumpPcie(EFI_FILE_PROTOCOL *Out) {
  Ps5RescueAppendStr(Out, "\n--- [PCIE DEVICES] ---\n");
  EFI_HANDLE *Handles = NULL;
  UINTN Count = 0;
  EFI_STATUS St = gBS->LocateHandleBuffer(ByProtocol, &gEfiPciIoProtocolGuid, NULL, &Count, &Handles);
  if (EFI_ERROR(St) || Handles == NULL) {
    Ps5RescuePrintf(Out, "  LocateHandleBuffer(PciIo) failed: %r\n", St);
    return;
  }
  Ps5RescuePrintf(Out, "  Total PCIe functions: %u\n", (UINT32)Count);
  for (UINTN I = 0; I < Count; I++) {
    EFI_PCI_IO_PROTOCOL *Pci = NULL;
    if (EFI_ERROR(gBS->HandleProtocol(Handles[I], &gEfiPciIoProtocolGuid, (VOID **)&Pci)) || Pci == NULL)
      continue;
    UINTN Seg = 0, Bus = 0, Dev = 0, Func = 0;
    Pci->GetLocation(Pci, &Seg, &Bus, &Dev, &Func);
    UINT32 Id = 0, ClassRev = 0, Bar0 = 0, Bar2 = 0, Bar5 = 0;
    UINT16 Cmd = 0;
    Pci->Pci.Read(Pci, EfiPciIoWidthUint32, 0x00, 1, &Id);
    Pci->Pci.Read(Pci, EfiPciIoWidthUint16, 0x04, 1, &Cmd);
    Pci->Pci.Read(Pci, EfiPciIoWidthUint32, 0x08, 1, &ClassRev);
    Pci->Pci.Read(Pci, EfiPciIoWidthUint32, 0x10, 1, &Bar0);
    Pci->Pci.Read(Pci, EfiPciIoWidthUint32, 0x18, 1, &Bar2);
    Pci->Pci.Read(Pci, EfiPciIoWidthUint32, 0x24, 1, &Bar5);
    UINT16 Vid = (UINT16)(Id & 0xFFFF);
    UINT16 Did = (UINT16)(Id >> 16);
    UINT8 Rev  = (UINT8)(ClassRev & 0xFF);
    UINT8 Prog = (UINT8)((ClassRev >> 8) & 0xFF);
    UINT8 Sub  = (UINT8)((ClassRev >> 16) & 0xFF);
    UINT8 Cls  = (UINT8)((ClassRev >> 24) & 0xFF);
    CONST CHAR8 *Tag = Ps5RescuePciTag(Vid, Did, Cls, Sub);
    if (Cls == 0x06 && Sub == 0x04) {
      UINT32 IoReg = 0, MemReg = 0, PfHiB = 0, PfHiL = 0, IoHi = 0;
      Pci->Pci.Read(Pci, EfiPciIoWidthUint32, 0x1C, 1, &IoReg);
      Pci->Pci.Read(Pci, EfiPciIoWidthUint32, 0x20, 1, &MemReg);
      Pci->Pci.Read(Pci, EfiPciIoWidthUint32, 0x28, 1, &PfHiB);
      Pci->Pci.Read(Pci, EfiPciIoWidthUint32, 0x2C, 1, &PfHiL);
      Pci->Pci.Read(Pci, EfiPciIoWidthUint32, 0x30, 1, &IoHi);
      Ps5RescuePrintf(Out, "  %02x:%02x.%x  %04x:%04x (rev %02x)  class=%02x/%02x/%02x  cmd=%04x  BUS=%08x IO=%04x/%08x MEM=%08x PF=%08x/%08x:%08x  %a\n",
                      (UINT32)Bus, (UINT32)Dev, (UINT32)Func, Vid, Did, Rev, Cls, Sub, Prog, Cmd, Bar2, IoReg & 0xFFFF, IoHi, MemReg, Bar5, PfHiB, PfHiL, Tag);
    } else {
      Ps5RescuePrintf(Out, "  %02x:%02x.%x  %04x:%04x (rev %02x)  class=%02x/%02x/%02x  cmd=%04x  BAR0=%08x BAR2=%08x BAR5=%08x  %a\n",
                      (UINT32)Bus, (UINT32)Dev, (UINT32)Func, Vid, Did, Rev, Cls, Sub, Prog, Cmd, Bar0, Bar2, Bar5, Tag);
    }
  }
  FreePool(Handles);
}

STATIC VOID Ps5RescueDumpDisplay(EFI_FILE_PROTOCOL *Out) {
  Ps5RescueAppendStr(Out, "\n--- [HDMI / DISPLAY / EDID / GOP] ---\n");
  if (gRT != NULL && gRT->GetVariable != NULL) {
    UINT8 Bridge = 0;
    UINTN BLen = sizeof(Bridge);
    UINT32 BAttr = 0;
    EFI_STATUS Bs = gRT->GetVariable(L"Ps5HdmiBridge", &mPs5RescueEdidGuid, &BAttr, &BLen, &Bridge);
    if (!EFI_ERROR(Bs)) {
      CONST CHAR8 *BName = (Bridge == 2) ? "FLAVA3 (CXD90064GG)" : (Bridge == 3) ? "VERDE (CXD90066GG / Slim+Pro)" : "OTHER/UNKNOWN";
      Ps5RescuePrintf(Out, "  HDMI Bridge   : %u (%a)\n", Bridge, BName);
    } else {
      Ps5RescuePrintf(Out, "  HDMI Bridge   : not set (%r)\n", Bs);
    }

    UINT8 Edid[256];
    UINTN ELen = sizeof(Edid);
    UINT32 EAttr = 0;
    EFI_STATUS Es = gRT->GetVariable(L"Ps5HdmiEdid", &mPs5RescueEdidGuid, &EAttr, &ELen, Edid);
    if (!EFI_ERROR(Es) && ELen >= 16) {
      UINT16 Mf = ((UINT16)Edid[8] << 8) | Edid[9];
      CHAR8 MfStr[4];
      MfStr[0] = (CHAR8)(((Mf >> 10) & 0x1F) + 'A' - 1);
      MfStr[1] = (CHAR8)(((Mf >> 5)  & 0x1F) + 'A' - 1);
      MfStr[2] = (CHAR8)((Mf & 0x1F) + 'A' - 1);
      MfStr[3] = '\0';
      UINT16 Prod = (UINT16)Edid[10] | ((UINT16)Edid[11] << 8);
      Ps5RescuePrintf(Out, "  EDID          : %u bytes, mfg=%a prod=0x%04x, hdr=%02x %02x %02x %02x %02x %02x %02x %02x\n",
                      (UINT32)ELen, MfStr, Prod,
                      Edid[0], Edid[1], Edid[2], Edid[3], Edid[4], Edid[5], Edid[6], Edid[7]);
    } else {
      Ps5RescuePrintf(Out, "  EDID          : unavailable (%r, len=%u)\n", Es, (UINT32)ELen);
    }
  }
#ifdef PS5_NATIVE_DP_VIDEO
  Ps5RescuePrintf(Out, "  Active Mode   : id=%u (%a, clock=%u kHz)  req_res=%u  refresh_max=%u\n",
                  (UINT32)mPs5ModeId, ps5_display_modes[mPs5ModeId].name,
                  (UINT32)ps5_display_modes[mPs5ModeId].t.clock_khz,
                  (UINT32)mPs5Resolution, (UINT32)mPs5RefreshMax);
#endif
  EFI_GRAPHICS_OUTPUT_PROTOCOL *Gop = NULL;
  if (!EFI_ERROR(gBS->LocateProtocol(&gEfiGraphicsOutputProtocolGuid, NULL, (VOID **)&Gop)) &&
      Gop != NULL && Gop->Mode != NULL && Gop->Mode->Info != NULL) {
    Ps5RescuePrintf(Out, "  GOP           : %ux%u (pitch=%u, fmt=%u)  FB=0x%Lx (%Lu KiB)\n",
                    Gop->Mode->Info->HorizontalResolution, Gop->Mode->Info->VerticalResolution,
                    Gop->Mode->Info->PixelsPerScanLine, (UINT32)Gop->Mode->Info->PixelFormat,
                    (UINT64)Gop->Mode->FrameBufferBase, (UINT64)(Gop->Mode->FrameBufferSize >> 10));
  } else {
    Ps5RescueAppendStr(Out, "  GOP           : NOT AVAILABLE\n");
  }
#ifdef PS5_NATIVE_DP_VIDEO
  {
    PS5_HDMI_VIDEO_PROTOCOL *Vid = NULL;
    if (!EFI_ERROR(gBS->LocateProtocol(&mPs5HdmiVideoGuid, NULL, (VOID **)&Vid)) && Vid != NULL) {
      if (Vid->DiagIcc != NULL) {
        PS5_HDMI_DIAG_ICC Ic;
        ZeroMem(&Ic, sizeof(Ic));
        if (!EFI_ERROR(Vid->DiagIcc(&Ic))) {
          Ps5RescuePrintf(Out, "  ICC Thermal   : temp=%d mC (r=%d)  fan_duty=%u/1024 (r=%d)  fan_target=%u C (r=%d)\n",
                          Ic.temp_milli_c, Ic.r_temp, Ic.fan_duty, Ic.r_duty, Ic.fan_target_c, Ic.r_fan);
        }
      }
      if (Vid->Read != NULL) {
        STATIC CONST UINT16 Regs[] = { 0x600b, 0x600e, 0x6083, 0x60f8, 0x60f9, 0x7005, 0x7018, 0x7019, 0x701a, 0x7021, 0x705f, 0x7203, 0x7227, 0x7228 };
        UINT8 V = 0;
        if (!EFI_ERROR(Vid->Read(Regs[0], 1, &V))) {
          Ps5RescueAppendStr(Out, "  FLAVA3 Regs   :");
          for (UINTN K = 0; K < sizeof(Regs) / sizeof(Regs[0]); K++) {
            UINT8 Val = 0;
            if (!EFI_ERROR(Vid->Read(Regs[K], 1, &Val)))
              Ps5RescuePrintf(Out, " %04x=%02x", Regs[K], Val);
            else
              Ps5RescuePrintf(Out, " %04x=ERR", Regs[K]);
          }
          Ps5RescueAppendStr(Out, "\n");
        } else {
          Ps5RescueAppendStr(Out, "  Bridge Regs   : (direct register read unsupported, e.g. VERDE)\n");
        }
      }
    }
  }
#endif
}

STATIC VOID Ps5RescueCheckEfiFile(EFI_FILE_PROTOCOL *Out, EFI_FILE_PROTOCOL *Root, CONST CHAR16 *Path, CONST CHAR8 *Label) {
  EFI_FILE_PROTOCOL *F = NULL;
  EFI_STATUS St = Root->Open(Root, &F, (CHAR16 *)Path, EFI_FILE_MODE_READ, 0);
  if (EFI_ERROR(St) || F == NULL) {
    Ps5RescuePrintf(Out, "      [MISSING] %a\n", Label);
    return;
  }
  UINT64 FSize = 0;
  UINTN InfoSize = 0;
  if (F->GetInfo(F, &mPs5RescueFileInfoGuid, &InfoSize, NULL) == EFI_BUFFER_TOO_SMALL && InfoSize > 0 && InfoSize <= 4096) {
    EFI_FILE_INFO *Info = AllocatePool(InfoSize);
    if (Info != NULL) {
      if (!EFI_ERROR(F->GetInfo(F, &mPs5RescueFileInfoGuid, &InfoSize, Info)))
        FSize = Info->FileSize;
      FreePool(Info);
    }
  }
  F->Close(F);
  Ps5RescuePrintf(Out, "      [FOUND]   %-42a (%Lu bytes)\n", Label, FSize);
}

STATIC VOID Ps5RescueDumpDisksAndVolumes(EFI_FILE_PROTOCOL *Out, EFI_HANDLE Selected) {
  Ps5RescueAppendStr(Out, "\n--- [BLOCK DEVICES / DISKS / PARTITIONS] ---\n");
  EFI_HANDLE *BioH = NULL;
  UINTN BioN = 0;
  if (!EFI_ERROR(gBS->LocateHandleBuffer(ByProtocol, &gEfiBlockIoProtocolGuid, NULL, &BioN, &BioH)) && BioH != NULL) {
    Ps5RescuePrintf(Out, "  Total BlockIO handles: %u\n", (UINT32)BioN);
    for (UINTN I = 0; I < BioN; I++) {
      EFI_BLOCK_IO_PROTOCOL *Bio = NULL;
      if (EFI_ERROR(gBS->HandleProtocol(BioH[I], &gEfiBlockIoProtocolGuid, (VOID **)&Bio)) || Bio == NULL || Bio->Media == NULL)
        continue;
      UINT64 MiB = ((Bio->Media->LastBlock + 1ULL) * (UINT64)Bio->Media->BlockSize) >> 20;
      EFI_PARTITION_INFO_PROTOCOL *Pi = NULL;
      CONST CHAR8 *PartType = "RAW/DISK";
      if (!EFI_ERROR(gBS->HandleProtocol(BioH[I], &gEfiPartitionInfoProtocolGuid, (VOID **)&Pi)) && Pi != NULL) {
        if (Pi->Type == PARTITION_TYPE_GPT) PartType = "GPT";
        else if (Pi->Type == PARTITION_TYPE_MBR) PartType = "MBR";
        else PartType = "OTHER";
      }
      CHAR16 *DpTxt = ConvertDevicePathToText(DevicePathFromHandle(BioH[I]), TRUE, TRUE);
      Ps5RescuePrintf(Out, "  [%2u] %a  %Lu MiB  bs=%u  rem=%u part=%u ro=%u  %s\n",
                      (UINT32)I, PartType, MiB, Bio->Media->BlockSize,
                      Bio->Media->RemovableMedia ? 1 : 0, Bio->Media->LogicalPartition ? 1 : 0,
                      Bio->Media->ReadOnly ? 1 : 0, DpTxt ? DpTxt : L"(no path)");
      if (DpTxt != NULL) FreePool(DpTxt);
    }
    FreePool(BioH);
  } else {
    Ps5RescueAppendStr(Out, "  No BlockIO handles found!\n");
  }

  Ps5RescueAppendStr(Out, "\n--- [FILESYSTEM VOLUMES & STICK INVENTORY (UEFI)] ---\n");
  EFI_HANDLE *FsH = NULL;
  UINTN FsN = 0;
  if (!EFI_ERROR(gBS->LocateHandleBuffer(ByProtocol, &gEfiSimpleFileSystemProtocolGuid, NULL, &FsN, &FsH)) && FsH != NULL) {
    Ps5RescuePrintf(Out, "  Total SimpleFileSystem (FAT/EFI) volumes: %u\n", (UINT32)FsN);
    for (UINTN I = 0; I < FsN; I++) {
      EFI_SIMPLE_FILE_SYSTEM_PROTOCOL *Fs = NULL;
      EFI_FILE_PROTOCOL *Root = NULL;
      CHAR16 *DpTxt = ConvertDevicePathToText(DevicePathFromHandle(FsH[I]), TRUE, TRUE);
      Ps5RescuePrintf(Out, "  Volume [%u]%a: %s\n",
                      (UINT32)I, (FsH[I] == Selected) ? " [SELECTED BOOT TARGET]" : "",
                      DpTxt ? DpTxt : L"(no path)");
      if (DpTxt != NULL) FreePool(DpTxt);

      if (EFI_ERROR(gBS->HandleProtocol(FsH[I], &gEfiSimpleFileSystemProtocolGuid, (VOID **)&Fs)) ||
          Fs == NULL || EFI_ERROR(Fs->OpenVolume(Fs, &Root)) || Root == NULL) {
        Ps5RescueAppendStr(Out, "    (OpenVolume failed)\n");
        continue;
      }

      UINTN FsInfoSz = 0;
      if (Root->GetInfo(Root, &mPs5RescueFsInfoGuid, &FsInfoSz, NULL) == EFI_BUFFER_TOO_SMALL && FsInfoSz > 0 && FsInfoSz <= 4096) {
        EFI_FILE_SYSTEM_INFO *FsInfo = AllocatePool(FsInfoSz);
        if (FsInfo != NULL) {
          if (!EFI_ERROR(Root->GetInfo(Root, &mPs5RescueFsInfoGuid, &FsInfoSz, FsInfo))) {
            Ps5RescuePrintf(Out, "    Label='%s'  Size=%Lu MiB  Free=%Lu MiB  ReadOnly=%u\n",
                            FsInfo->VolumeLabel, FsInfo->VolumeSize >> 20, FsInfo->FreeSpace >> 20,
                            FsInfo->ReadOnly ? 1 : 0);
          }
          FreePool(FsInfo);
        }
      }

      Ps5RescueCheckEfiFile(Out, Root, L"\\PSWLOGS\\pswloader.txt", "PSWLOGS\\pswloader.txt (rescue log)");
      Ps5RescueCheckEfiFile(Out, Root, L"\\PSW\\pswloader-upl.bin", "PSW\\pswloader-upl.bin");
      Ps5RescueCheckEfiFile(Out, Root, L"\\PSW\\pswloader-kernel.bin", "PSW\\pswloader-kernel.bin");
      Ps5RescueCheckEfiFile(Out, Root, L"\\PSW\\lib\\firmware\\amdgpu\\viola_rlc.bin", "PSW\\lib\\firmware\\amdgpu\\viola_rlc.bin");
      Ps5RescueCheckEfiFile(Out, Root, L"\\EFI\\Boot\\bootx64.efi", "EFI\\Boot\\bootx64.efi");
      Ps5RescueCheckEfiFile(Out, Root, L"\\EFI\\Microsoft\\Boot\\bootmgfw.efi", "EFI\\Microsoft\\Boot\\bootmgfw.efi");
      Ps5RescueCheckEfiFile(Out, Root, L"\\sources\\install.wim", "sources\\install.wim");
      Ps5RescueCheckEfiFile(Out, Root, L"\\sources\\install.esd", "sources\\install.esd");
      Ps5RescueCheckEfiFile(Out, Root, L"\\PS5UEFI.CFG", "PS5UEFI.CFG");
      Ps5RescueCheckEfiFile(Out, Root, L"\\autounattend.xml", "autounattend.xml");

      /* List root directory entries on volumes carrying \PSWLOGS\pswloader.txt or legacy \pswloader.txt */
      EFI_FILE_PROTOCOL *Probe = NULL;
      if ((!EFI_ERROR(Root->Open(Root, &Probe, L"\\PSWLOGS\\pswloader.txt", EFI_FILE_MODE_READ, 0)) ||
           !EFI_ERROR(Root->Open(Root, &Probe, L"\\pswloader.txt", EFI_FILE_MODE_READ, 0))) && Probe != NULL) {
        Probe->Close(Probe);
        Ps5RescueAppendStr(Out, "    Root directory entries:\n");
        Root->SetPosition(Root, 0);
        UINT8 DirBuf[512];
        for (UINTN E = 0; E < 32; E++) {
          UINTN Sz = sizeof(DirBuf);
          if (EFI_ERROR(Root->Read(Root, &Sz, DirBuf)) || Sz == 0) break;
          EFI_FILE_INFO *Fi = (EFI_FILE_INFO *)DirBuf;
          if (StrCmp(Fi->FileName, L".") == 0 || StrCmp(Fi->FileName, L"..") == 0) continue;
          Ps5RescuePrintf(Out, "      %a %-36s (%Lu bytes)\n",
                          (Fi->Attribute & EFI_FILE_DIRECTORY) ? "[DIR] " : "[FILE]",
                          Fi->FileName, Fi->FileSize);
        }
      }
      Root->Close(Root);
    }
    FreePool(FsH);
  } else {
    Ps5RescueAppendStr(Out, "  No SimpleFileSystem (FAT32/EFI) volumes found! (Check FAT32 partition format)\n");
  }
}

STATIC VOID Ps5RescueDumpUefiRing(EFI_FILE_PROTOCOL *Out) {
  volatile UINT64 *Hdr = (volatile UINT64 *)(UINTN)0x111001000ULL;
  volatile UINT8 *Ring = (volatile UINT8 *)(UINTN)(0x111001000ULL + 16);
  if (Hdr[0] != 0x31474F4C355350ULL) {
    Ps5RescueAppendStr(Out, "\n--- [UEFI IN-MEMORY LOG: NOT INITIALIZED] ---\n");
    return;
  }
  UINT64 Total = Hdr[1];
  UINT64 Start = mPs5RescueRingPos;
  if (Total > 65536ULL && Start < Total - 65536ULL)
    Start = Total - 65536ULL;
  if (Start >= Total) return;

  Ps5RescuePrintf(Out, "\n--- [UEFI SERIAL/BOOT LOG (bytes %Lu..%Lu of %Lu)] ---\n", Start, Total, Total);
  CHAR8 Chunk[512];
  UINTN CPos = 0;
  for (UINT64 Pos = Start; Pos < Total; Pos++) {
    UINT8 Ch = Ring[Pos % 65536ULL];
    if (Ch == '\r') continue;
    if (Ch == '\n' || Ch == '\t' || (Ch >= 0x20 && Ch <= 0x7E)) {
      Chunk[CPos++] = (CHAR8)Ch;
      if (CPos >= sizeof(Chunk) - 1) {
        UINTN W = CPos;
        Out->Write(Out, &W, Chunk);
        CPos = 0;
      }
    }
  }
  if (CPos > 0) {
    UINTN W = CPos;
    Out->Write(Out, &W, Chunk);
  }
  Ps5RescueAppendStr(Out, "\n--- [END OF UEFI LOG CHUNK] ---\n");
  mPs5RescueRingPos = Total;
}

STATIC VOID Ps5RescueLogWrite(CONST CHAR8 *Stage, EFI_HANDLE Selected, CONST CHAR8 *Note) {
  EFI_HANDLE *Handles = NULL;
  UINTN Count = 0;
  if (EFI_ERROR(gBS->LocateHandleBuffer(ByProtocol, &gEfiSimpleFileSystemProtocolGuid, NULL, &Count, &Handles)) ||
      Handles == NULL)
    return;

  for (UINTN I = 0; I < Count; I++) {
    EFI_SIMPLE_FILE_SYSTEM_PROTOCOL *Fs = NULL;
    EFI_FILE_PROTOCOL *Root = NULL, *File = NULL;
    if (EFI_ERROR(gBS->HandleProtocol(Handles[I], &gEfiSimpleFileSystemProtocolGuid, (VOID **)&Fs)) || Fs == NULL)
      continue;
    if (EFI_ERROR(Fs->OpenVolume(Fs, &Root)) || Root == NULL)
      continue;
    /* Strictly opt-in: try \PSWLOGS\pswloader.txt first, fall back to legacy \pswloader.txt */
    if ((EFI_ERROR(Root->Open(Root, &File, L"\\PSWLOGS\\pswloader.txt", EFI_FILE_MODE_READ | EFI_FILE_MODE_WRITE, 0)) &&
         EFI_ERROR(Root->Open(Root, &File, L"\\pswloader.txt", EFI_FILE_MODE_READ | EFI_FILE_MODE_WRITE, 0))) || File == NULL) {
      Root->Close(Root);
      continue;
    }

    File->SetPosition(File, 0xFFFFFFFFFFFFFFFFULL);
    UINT64 UptimeMs = AsmReadTsc() / 1596300ULL;
    Ps5RescueAppendStr(File, "\n========================================================================\n");
    Ps5RescuePrintf(File, "=== PSWloader EMERGENCY RESCUE LOG - PHASE 2 (UEFI %a) ===\n", PS5_FW_RELEASE);
    Ps5RescuePrintf(File, "Stage: %a  |  Uptime: %Lu ms\n", Stage ? Stage : "unknown", UptimeMs);
    if (Note != NULL && Note[0] != '\0')
      Ps5RescuePrintf(File, "Note : %a\n", Note);
    Ps5RescueAppendStr(File, "========================================================================\n");

    if (!mPs5RescueFullDumped) {
      Ps5RescueDumpCpuAndMemory(File);
      Ps5RescueDumpPcie(File);
      Ps5RescueDumpDisplay(File);
      Ps5RescueDumpDisksAndVolumes(File, Selected);
      mPs5RescueFullDumped = TRUE;
    } else {
      Ps5RescueDumpDisplay(File);
      if (Selected != NULL) {
        CHAR16 *DpTxt = ConvertDevicePathToText(DevicePathFromHandle(Selected), TRUE, TRUE);
        Ps5RescuePrintf(File, "  Selected Boot Volume: %s\n", DpTxt ? DpTxt : L"(no path)");
        if (DpTxt != NULL) FreePool(DpTxt);
      }
    }
    Ps5RescueDumpUefiRing(File);
    File->Flush(File);
    File->Close(File);
    Root->Close(Root);
  }
  FreePool(Handles);
}

#endif /* PS5_RESCUE_LOG_H */
