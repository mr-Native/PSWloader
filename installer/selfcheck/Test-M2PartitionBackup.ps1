#!/usr/bin/env pwsh
# Host unit tests for Backup-M2PartitionTable.ps1 (pure in-memory synthetic GPT).
$ErrorActionPreference = 'Stop'
$scriptPath = Join-Path $PSScriptRoot 'Backup-M2PartitionTable.ps1'
. $scriptPath

$fails = 0
function Assert-True {
  param([bool]$Cond, [string]$Msg)
  if (-not $Cond) { Write-Host "FAIL: $Msg" -ForegroundColor Red; $script:fails++ }
}

function New-SyntheticGpt {
  param([string]$PartName = 'PSWWindows')
  $sec = 512
  $buf = New-Object byte[] (34 * $sec)
  # Protective MBR signature at 510..511
  $buf[510] = 0x55; $buf[511] = 0xAA
  $entryCount = 128; $entrySize = 128
  $entryOff = 2 * $sec
  # Partition 1: Microsoft Basic Data GUID
  $typeGuid = [Guid]'ebd0a0a2-b9e5-4433-87c0-68b6b72699c7'
  $uniqGuid = [Guid]'11111111-2222-3333-4444-555555555555'
  [Array]::Copy($typeGuid.ToByteArray(), 0, $buf, $entryOff, 16)
  [Array]::Copy($uniqGuid.ToByteArray(), 0, $buf, $entryOff + 16, 16)
  [BitConverter]::GetBytes([uint64]2048).CopyTo($buf, $entryOff + 32)
  [BitConverter]::GetBytes([uint64]2000000).CopyTo($buf, $entryOff + 40)
  $nb = [Text.Encoding]::Unicode.GetBytes($PartName)
  [Array]::Copy($nb, 0, $buf, $entryOff + 56, [Math]::Min($nb.Length, 72))

  $entryCrc = Get-PswCrc32 -Bytes $buf -Offset $entryOff -Count ($entryCount * $entrySize)
  # Primary GPT Header at sector 1
  $h = $sec
  $sig = [Text.Encoding]::ASCII.GetBytes('EFI PART')
  [Array]::Copy($sig, 0, $buf, $h, 8)
  [BitConverter]::GetBytes([uint32]0x00010000).CopyTo($buf, $h + 8)
  [BitConverter]::GetBytes([uint32]92).CopyTo($buf, $h + 12)
  [BitConverter]::GetBytes([uint64]1).CopyTo($buf, $h + 24)
  [BitConverter]::GetBytes([uint64]2000033).CopyTo($buf, $h + 32)
  [BitConverter]::GetBytes([uint64]34).CopyTo($buf, $h + 40)
  [BitConverter]::GetBytes([uint64]2000000).CopyTo($buf, $h + 48)
  $diskGuid = [Guid]'aaaaaaaa-bbbb-cccc-dddd-eeeeeeeeeeee'
  [Array]::Copy($diskGuid.ToByteArray(), 0, $buf, $h + 56, 16)
  [BitConverter]::GetBytes([uint64]2).CopyTo($buf, $h + 72)
  [BitConverter]::GetBytes([uint32]$entryCount).CopyTo($buf, $h + 80)
  [BitConverter]::GetBytes([uint32]$entrySize).CopyTo($buf, $h + 84)
  [BitConverter]::GetBytes([uint32]$entryCrc).CopyTo($buf, $h + 88)
  $hdrCrc = Get-PswCrc32 -Bytes $buf -Offset $h -Count 92
  [BitConverter]::GetBytes([uint32]$hdrCrc).CopyTo($buf, $h + 16)
  return ,$buf
}

$tmp = Join-Path ([IO.Path]::GetTempPath()) ("psw-m2-bak-test-" + [Guid]::NewGuid().ToString('N'))
try {
  $good = New-SyntheticGpt -PartName 'Basic data partition'
  $v1 = Test-GptPrimaryBuffer -Buffer $good
  Assert-True $v1.Valid "Valid synthetic GPT should pass"
  Assert-True ($v1.HeaderCrcOk -and $v1.EntryCrcOk) "Header and entry CRCs should pass"
  Assert-True ($v1.Partitions.Count -eq 1 -and $v1.Partitions[0].name -eq 'Basic data partition') "Partition entry parsed"

  $saveOk = Save-M2BackupFromBytes -Buffer $good -TargetDir $tmp -DiskModel 'Test NVMe' -DiskSerial 'SN123' -DiskBytes 1024000000
  Assert-True $saveOk.ok "Save valid GPT backup"
  Assert-True (Test-Path (Join-Path $tmp 'm2-gpt-primary.bin')) "Binary backup created"
  Assert-True (Test-Path (Join-Path $tmp 'm2-gpt-meta.json')) "Metadata JSON created"
  Assert-True (Test-Path (Join-Path $tmp 'M2-RECOVERY.txt')) "M2-RECOVERY.txt created"
  $origHash = (Get-FileHash (Join-Path $tmp 'm2-gpt-primary.bin') -Algorithm SHA256).Hash

  # Bad header CRC must fail and refuse to overwrite existing good backup
  $badHdr = [byte[]]$good.Clone()
  $badHdr[512 + 40] = $badHdr[512 + 40] -bxor 0xFF
  $v2 = Test-GptPrimaryBuffer -Buffer $badHdr
  Assert-True (-not $v2.Valid -and $v2.Error -eq 'header_crc_mismatch') "Corrupt header CRC detected"
  $saveBad = Save-M2BackupFromBytes -Buffer $badHdr -TargetDir $tmp
  Assert-True (-not $saveBad.ok) "Corrupt header refused"
  Assert-True ((Get-FileHash (Join-Path $tmp 'm2-gpt-primary.bin') -Algorithm SHA256).Hash -eq $origHash) "Good backup untouched"

  # Bad entry CRC must fail
  $badEnt = [byte[]]$good.Clone()
  $badEnt[1024 + 5] = $badEnt[1024 + 5] -bxor 0x01
  $v3 = Test-GptPrimaryBuffer -Buffer $badEnt
  Assert-True (-not $v3.Valid -and $v3.Error -eq 'entry_crc_mismatch') "Corrupt entry CRC detected"

  # Bad signature must fail
  $badSig = [byte[]]$good.Clone()
  $badSig[512] = [byte][char]'X'
  $v4 = Test-GptPrimaryBuffer -Buffer $badSig
  Assert-True (-not $v4.Valid -and $v4.Error -eq 'bad_signature') "Bad signature detected"

  # Truncated buffer must fail
  $v5 = Test-GptPrimaryBuffer -Buffer (New-Object byte[] 512)
  Assert-True (-not $v5.Valid -and $v5.Error -eq 'buffer_too_small') "Truncated buffer detected"
} finally {
  if (Test-Path $tmp) { Remove-Item -Recurse -Force $tmp }
}

if ($fails -gt 0) { Write-Host "Test-M2PartitionBackup: $fails FAIL"; exit 1 }
Write-Host "Test-M2PartitionBackup: ALL PASS"
