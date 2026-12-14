/* SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0 */
#ifndef PS5_VIOLA_FW_EXPORT_H
#define PS5_VIOLA_FW_EXPORT_H
/* PSWloader.elf stages all 8 patched PS5 Pro Viola GPU firmware files from GameOS kernel memory
 * inside the reserved loader arena (0x100000000..0x111000000), prefixed by a 32-byte header:
 *   [0..7]   "PS5VFW01"
 *   [8..11]  uint32_t payload_total (bytes after the 32-byte header)
 *   [12..15] uint32_t crc32 (IEEE CRC32 of bytes [32 .. 32 + payload_total))
 *   [16..19] uint32_t count (8)
 *   [20..31] reserved zero
 * Followed by `count` entries: char name[16] (ASCII, NUL-terminated) | uint32_t size | uint8_t data[size].
 * Here UEFI verifies CRC32 and mirrors each file as \PSWloader\viola\viola_<name>.bin on Selected ESP
 * so Windows can stage them even when no FAT32 USB stick with PSW\ was attached in GameOS. */
#define PS5_VIOLA_FW_ARENA_LO  0x100000000ULL
#define PS5_VIOLA_FW_ARENA_HI  0x111000000ULL
#define PS5_VIOLA_FW_MAX_PACK  0x400000U
#define PS5_VIOLA_FW_COUNT     8U

STATIC UINT32 Ps5ViolaCrc32(CONST UINT8 *Data, UINTN Len) {
  UINT32 C = 0xFFFFFFFFU;
  for (UINTN I = 0; I < Len; I++) {
    C ^= Data[I];
    for (UINTN B = 0; B < 8; B++) C = (C >> 1) ^ (0xEDB88320U & (0U - (C & 1U)));
  }
  return ~C;
}

STATIC EFI_STATUS Ps5ViolaEnsureDir(EFI_FILE_PROTOCOL *Parent, CHAR16 *Name, EFI_FILE_PROTOCOL **OutDir) {
  EFI_STATUS St = Parent->Open(Parent, OutDir, Name, EFI_FILE_MODE_READ | EFI_FILE_MODE_WRITE, 0);
  if (!EFI_ERROR(St)) return EFI_SUCCESS;
  return Parent->Open(
    Parent, OutDir, Name,
    EFI_FILE_MODE_READ | EFI_FILE_MODE_WRITE | EFI_FILE_MODE_CREATE,
    EFI_FILE_DIRECTORY
  );
}

STATIC BOOLEAN Ps5ViolaBuildFileName(CONST UINT8 Name[16], CHAR16 *Out, UINTN OutChars) {
  CHAR16 Base[17];
  UINTN Len = 0;
  while (Len < 16 && Name[Len] != 0) {
    UINT8 Ch = Name[Len];
    if (!((Ch >= 'a' && Ch <= 'z') || (Ch >= '0' && Ch <= '9'))) return FALSE;
    Base[Len] = (CHAR16)Ch;
    Len++;
  }
  if (Len == 0 || Len >= 16) return FALSE;
  Base[Len] = L'\0';
  UnicodeSPrint(Out, OutChars * sizeof(CHAR16), L"viola_%s.bin", Base);
  return TRUE;
}

STATIC BOOLEAN Ps5ViolaFileMatches(EFI_FILE_PROTOCOL *Dir, CHAR16 *FileName, CONST UINT8 *Data, UINT32 Size) {
  EFI_FILE_PROTOCOL *File = NULL;
  if (EFI_ERROR(Dir->Open(Dir, &File, FileName, EFI_FILE_MODE_READ, 0))) return FALSE;
  UINTN AllocSz = (UINTN)Size + 1U;
  UINT8 *Buf = AllocatePool(AllocSz);
  BOOLEAN Match = FALSE;
  if (Buf != NULL) {
    UINTN ReadSz = AllocSz;
    if (!EFI_ERROR(File->Read(File, &ReadSz, Buf)) && ReadSz == (UINTN)Size &&
        CompareMem(Buf, Data, Size) == 0) {
      Match = TRUE;
    }
    FreePool(Buf);
  }
  File->Close(File);
  return Match;
}

STATIC EFI_STATUS Ps5ExportViolaFw(EFI_HANDLE Selected) {
  STATIC BOOLEAN Done = FALSE;
  if (Done) return EFI_SUCCESS;

  CONST UINT8 *Payload = NULL;
  UINT32 PayloadTotal = 0;
  UINT32 Count = 0;
  for (UINT64 A = PS5_VIOLA_FW_ARENA_LO; A < PS5_VIOLA_FW_ARENA_HI; A += EFI_PAGE_SIZE) {
    CONST UINT8 *H = (CONST UINT8 *)(UINTN)A;
    if (CompareMem(H, "PS5VFW01", 8) != 0) continue;
    UINT32 Total = *(CONST UINT32 *)(H + 8);
    UINT32 WantCrc = *(CONST UINT32 *)(H + 12);
    UINT32 Cnt = *(CONST UINT32 *)(H + 16);
    if (Total < 0x1000 || Total > PS5_VIOLA_FW_MAX_PACK || Cnt != PS5_VIOLA_FW_COUNT) continue;
    if (A + 32ULL + (UINT64)Total > PS5_VIOLA_FW_ARENA_HI) continue;
    if (Ps5ViolaCrc32(H + 32, Total) != WantCrc) continue;
    Payload = H + 32;
    PayloadTotal = Total;
    Count = Cnt;
    break;
  }
  if (!Payload) return EFI_NOT_FOUND;
  if (Selected == NULL) return EFI_INVALID_PARAMETER;

  EFI_SIMPLE_FILE_SYSTEM_PROTOCOL *Fs = NULL;
  EFI_FILE_PROTOCOL *Root = NULL, *PswDir = NULL, *ViolaDir = NULL;
  if (EFI_ERROR(gBS->HandleProtocol(Selected, &gEfiSimpleFileSystemProtocolGuid, (VOID **)&Fs)) ||
      EFI_ERROR(Fs->OpenVolume(Fs, &Root))) {
    return EFI_NOT_READY;
  }
  if (EFI_ERROR(Ps5ViolaEnsureDir(Root, L"\\PSWloader", &PswDir))) {
    Root->Close(Root);
    return EFI_DEVICE_ERROR;
  }
  if (EFI_ERROR(Ps5ViolaEnsureDir(PswDir, L"viola", &ViolaDir))) {
    PswDir->Close(PswDir);
    Root->Close(Root);
    return EFI_DEVICE_ERROR;
  }

  UINT32 Pos = 0;
  UINT32 OkCount = 0;
  for (UINT32 I = 0; I < Count; I++) {
    if (Pos + 20U > PayloadTotal) break;
    CONST UINT8 *EntryName = Payload + Pos;
    UINT32 EntrySize = *(CONST UINT32 *)(Payload + Pos + 16);
    Pos += 20U;
    if (EntrySize < 0x300U || EntrySize > 0x200000U || Pos + EntrySize > PayloadTotal) break;
    CONST UINT8 *EntryData = Payload + Pos;
    Pos += EntrySize;

    CHAR16 FileName[64];
    if (!Ps5ViolaBuildFileName(EntryName, FileName, sizeof(FileName) / sizeof(FileName[0]))) continue;

    if (Ps5ViolaFileMatches(ViolaDir, FileName, EntryData, EntrySize)) {
      OkCount++;
      continue;
    }

    EFI_FILE_PROTOCOL *File = NULL;
    if (!EFI_ERROR(ViolaDir->Open(ViolaDir, &File, FileName, EFI_FILE_MODE_READ | EFI_FILE_MODE_WRITE, 0))) {
      File->Delete(File);
      File = NULL;
    }
    if (!EFI_ERROR(ViolaDir->Open(ViolaDir, &File, FileName,
                                  EFI_FILE_MODE_READ | EFI_FILE_MODE_WRITE | EFI_FILE_MODE_CREATE, 0))) {
      UINTN Bytes = EntrySize;
      EFI_STATUS Wr = File->Write(File, &Bytes, (VOID *)EntryData);
      if (!EFI_ERROR(Wr) && Bytes != EntrySize) Wr = EFI_DEVICE_ERROR;
      if (!EFI_ERROR(Wr)) Wr = File->Flush(File);
      if (EFI_ERROR(Wr)) {
        File->Delete(File);
        File = NULL;
        if (Wr == EFI_VOLUME_FULL) {
          DEBUG((DEBUG_ERROR, "PS5 Viola FW export: ESP full writing %s; aborting cleanly\n", FileName));
          break;
        }
      }
      else { File->Close(File); OkCount++; }
    }
  }

  ViolaDir->Close(ViolaDir);
  PswDir->Close(PswDir);
  Root->Close(Root);

  DEBUG((DEBUG_ERROR, "PS5 Viola FW export: mirrored %u/%u viola_*.bin to ESP \\PSWloader\\viola\n", OkCount, Count));
  if (OkCount == Count) Done = TRUE;
  return (OkCount == Count) ? EFI_SUCCESS : EFI_DEVICE_ERROR;
}
#endif
