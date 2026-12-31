<#
.SYNOPSIS
  Read-only GPT primary partition-table backup for internal PS5 M.2 NVMe drives.
  Inspired by VivaLaVent/ps5-bazzite-deck tools/ps5-m2-install.sh (#114).
  Strictly read-only on disk sectors (never writes to any physical drive).
#>
param(
  [string]$OutDir = 'C:\PSWloader\recovery',
  [string]$MirrorEspRoot = '',
  [switch]$Quiet
)

function Get-PswCrc32 {
  param([byte[]]$Bytes, [int]$Offset = 0, [int]$Count = -1)
  if ($Count -lt 0) { $Count = $Bytes.Length - $Offset }
  [uint32]$crc = 0xFFFFFFFFL
  for ($i = $Offset; $i -lt ($Offset + $Count); $i++) {
    $crc = $crc -bxor [uint32]$Bytes[$i]
    for ($b = 0; $b -lt 8; $b++) {
      if (($crc -band 1) -ne 0) {
        $crc = ($crc -shr 1) -bxor [uint32]0xEDB88320L
      } else {
        $crc = ($crc -shr 1)
      }
    }
  }
  return ($crc -bxor [uint32]0xFFFFFFFFL)
}

function Test-GptPrimaryBuffer {
  param([byte[]]$Buffer, [int]$SectorSize = 512)
  $res = [ordered]@{
    Valid           = $false
    Error           = ''
    HeaderSize      = 0
    HeaderCrcOk     = $false
    EntryCrcOk      = $false
    CurrentLba      = [uint64]0
    BackupLba       = [uint64]0
    FirstUsableLba  = [uint64]0
    LastUsableLba   = [uint64]0
    DiskGuid        = ''
    EntryLba        = [uint64]0
    EntryCount      = 0
    EntrySize       = 0
    Partitions      = @()
  }
  if (-not $Buffer -or $Buffer.Length -lt ($SectorSize * 2)) {
    $res.Error = 'buffer_too_small'
    return [pscustomobject]$res
  }
  $sig = [Text.Encoding]::ASCII.GetString($Buffer, $SectorSize, 8)
  if ($sig -ne 'EFI PART') {
    $res.Error = 'bad_signature'
    return [pscustomobject]$res
  }
  $hdrSize = [BitConverter]::ToInt32($Buffer, $SectorSize + 12)
  if ($hdrSize -lt 92 -or $hdrSize -gt $SectorSize) {
    $res.Error = 'bad_header_size'
    return [pscustomobject]$res
  }
  $res.HeaderSize = $hdrSize
  $storedHdrCrc = [BitConverter]::ToUInt32($Buffer, $SectorSize + 16)
  $hdrCopy = New-Object byte[] $hdrSize
  [Array]::Copy($Buffer, $SectorSize, $hdrCopy, 0, $hdrSize)
  $hdrCopy[16] = 0; $hdrCopy[17] = 0; $hdrCopy[18] = 0; $hdrCopy[19] = 0
  $calcHdrCrc = Get-PswCrc32 -Bytes $hdrCopy
  if ($calcHdrCrc -ne $storedHdrCrc) {
    $res.Error = 'header_crc_mismatch'
    return [pscustomobject]$res
  }
  $res.HeaderCrcOk = $true

  $res.CurrentLba     = [BitConverter]::ToUInt64($Buffer, $SectorSize + 24)
  $res.BackupLba      = [BitConverter]::ToUInt64($Buffer, $SectorSize + 32)
  $res.FirstUsableLba = [BitConverter]::ToUInt64($Buffer, $SectorSize + 40)
  $res.LastUsableLba  = [BitConverter]::ToUInt64($Buffer, $SectorSize + 48)
  $guidBytes = New-Object byte[] 16
  [Array]::Copy($Buffer, $SectorSize + 56, $guidBytes, 0, 16)
  $res.DiskGuid       = ([Guid]::new($guidBytes)).ToString()
  $res.EntryLba       = [BitConverter]::ToUInt64($Buffer, $SectorSize + 72)
  $entryCount         = [BitConverter]::ToInt32($Buffer, $SectorSize + 80)
  $entrySize          = [BitConverter]::ToInt32($Buffer, $SectorSize + 84)
  $storedEntryCrc     = [BitConverter]::ToUInt32($Buffer, $SectorSize + 88)
  if ($entryCount -lt 1 -or $entryCount -gt 512 -or $entrySize -lt 128 -or $entrySize -gt 1024) {
    $res.Error = 'bad_entry_geometry'
    return [pscustomobject]$res
  }
  $entryOff = $SectorSize * 2
  $entryTotal = $entryCount * $entrySize
  if (($entryOff + $entryTotal) -gt $Buffer.Length) {
    $res.Error = 'entries_truncated'
    return [pscustomobject]$res
  }
  $calcEntryCrc = Get-PswCrc32 -Bytes $Buffer -Offset $entryOff -Count $entryTotal
  if ($calcEntryCrc -ne $storedEntryCrc) {
    $res.Error = 'entry_crc_mismatch'
    return [pscustomobject]$res
  }
  $res.EntryCrcOk = $true
  $res.EntryCount = $entryCount
  $res.EntrySize = $entrySize

  $parts = @()
  for ($i = 0; $i -lt $entryCount; $i++) {
    $off = $entryOff + ($i * $entrySize)
    $tg = New-Object byte[] 16
    [Array]::Copy($Buffer, $off, $tg, 0, 16)
    $typeGuid = [Guid]::new($tg)
    if ($typeGuid -eq [Guid]::Empty) { continue }
    $ug = New-Object byte[] 16
    [Array]::Copy($Buffer, $off + 16, $ug, 0, 16)
    $uniqGuid = [Guid]::new($ug)
    $firstLba = [BitConverter]::ToUInt64($Buffer, $off + 32)
    $lastLba  = [BitConverter]::ToUInt64($Buffer, $off + 40)
    $nameBytes = [Text.Encoding]::Unicode.GetString($Buffer, $off + 56, 72)
    $name = ($nameBytes -split "`0")[0]
    $parts += [ordered]@{
      index    = $i + 1
      typeGuid = $typeGuid.ToString()
      guid     = $uniqGuid.ToString()
      firstLba = [string]$firstLba
      lastLba  = [string]$lastLba
      name     = $name
    }
  }
  $res.Partitions = $parts
  $res.Valid = $true
  return [pscustomobject]$res
}

function Get-PswSha256Hex {
  param([byte[]]$Bytes)
  $sha = [Security.Cryptography.SHA256]::Create()
  try {
    return (-join ($sha.ComputeHash($Bytes) | ForEach-Object { $_.ToString('x2') }))
  } finally {
    $sha.Dispose()
  }
}

function Save-M2BackupFromBytes {
  param(
    [byte[]]$Buffer,
    [string]$TargetDir,
    [string]$DiskModel = 'NVMe M.2',
    [string]$DiskSerial = '',
    [uint64]$DiskBytes = 0,
    [int]$SectorSize = 512,
    [string]$MirrorDir = ''
  )
  $check = Test-GptPrimaryBuffer -Buffer $Buffer -SectorSize $SectorSize
  if (-not $check.Valid) {
    return [ordered]@{ ok = $false; skipped = $false; error = $check.Error; valid = $false }
  }
  $hash = Get-PswSha256Hex -Bytes $Buffer
  New-Item -ItemType Directory -Force -Path $TargetDir | Out-Null
  $binPath  = Join-Path $TargetDir 'm2-gpt-primary.bin'
  $metaPath = Join-Path $TargetDir 'm2-gpt-meta.json'
  $notePath = Join-Path $TargetDir 'M2-RECOVERY.txt'

  $meta = [ordered]@{
    schema        = 1
    capturedUtc   = (Get-Date).ToUniversalTime().ToString('yyyy-MM-ddTHH:mm:ssZ')
    model         = $DiskModel
    serial        = $DiskSerial
    diskBytes     = [string]$DiskBytes
    sectorSize    = $SectorSize
    savedBytes    = $Buffer.Length
    sha256        = $hash
    diskGuid      = $check.DiskGuid
    currentLba    = [string]$check.CurrentLba
    backupLba     = [string]$check.BackupLba
    firstUsable   = [string]$check.FirstUsableLba
    lastUsable    = [string]$check.LastUsableLba
    entryCount    = $check.EntryCount
    entrySize     = $check.EntrySize
    headerCrcOk   = $check.HeaderCrcOk
    entryCrcOk    = $check.EntryCrcOk
    partitions    = @($check.Partitions)
  }

  $noteLines = @(
    'PSWloader M.2 GPT Partition Table Backup',
    '========================================',
    "Captured (UTC): $($meta.capturedUtc)",
    "Disk model:     $DiskModel",
    "Disk size:      $DiskBytes bytes (sector size $SectorSize)",
    "Disk GUID:      $($check.DiskGuid)",
    "SHA-256:        $hash",
    "File:           m2-gpt-primary.bin ($($Buffer.Length) bytes, sectors 0..$([int]($Buffer.Length / $SectorSize) - 1))",
    '',
    'This backup is strictly read-only. PSWloader never writes partition tables automatically.',
    'If the internal M.2 GPT table is ever lost, verify the disk model and size match before',
    'restoring sectors 0..33 manually from another OS or Windows PE recovery shell.',
    '',
    'Partitions:'
  )
  foreach ($p in $check.Partitions) {
    $noteLines += "  #$($p.index)  LBA $($p.firstLba)..$($p.lastLba)  $($p.name)  ($($p.typeGuid))"
  }

  [IO.File]::WriteAllBytes($binPath, $Buffer)
  ($meta | ConvertTo-Json -Depth 5) | Set-Content -LiteralPath $metaPath -Encoding UTF8
  ($noteLines -join "`r`n") | Set-Content -LiteralPath $notePath -Encoding UTF8

  if ($MirrorDir) {
    try {
      New-Item -ItemType Directory -Force -Path $MirrorDir | Out-Null
      Copy-Item -LiteralPath $binPath -Destination (Join-Path $MirrorDir 'm2-gpt-primary.bin') -Force
      Copy-Item -LiteralPath $metaPath -Destination (Join-Path $MirrorDir 'm2-gpt-meta.json') -Force
      Copy-Item -LiteralPath $notePath -Destination (Join-Path $MirrorDir 'M2-RECOVERY.txt') -Force
    } catch { }
  }
  return [ordered]@{ ok = $true; skipped = $false; valid = $true; sha256 = $hash; path = $binPath; partitions = $check.Partitions.Count }
}

if ($MyInvocation.InvocationName -ne '.') {
  try {
    $nvmeDisks = @(Get-Disk -ErrorAction SilentlyContinue | Where-Object {
      $_.BusType -eq 'NVMe' -and $_.PartitionStyle -eq 'GPT' -and -not $_.IsReadOnly
    })
    if (-not $nvmeDisks.Count) {
      $res = [ordered]@{ ok = $true; skipped = $true; reason = 'no_internal_nvme_gpt'; diskCount = 0 }
      if (-not $Quiet) { $res | ConvertTo-Json }
      exit 0
    }
    $target = $nvmeDisks | Sort-Object Number | Select-Object -First 1
    $sectorSize = if ($target.PhysicalSectorSize -ge 512 -and $target.LogicalSectorSize -eq 512) { 512 } elseif ($target.LogicalSectorSize -gt 0) { [int]$target.LogicalSectorSize } else { 512 }
    $readBytes = 34 * $sectorSize
    $devPath = "\\.\PhysicalDrive$($target.Number)"
    $buf = New-Object byte[] $readBytes
    $fs = [IO.File]::Open($devPath, [IO.FileMode]::Open, [IO.FileAccess]::Read, [IO.FileShare]::ReadWrite)
    try {
      $total = 0
      while ($total -lt $readBytes) {
        $n = $fs.Read($buf, $total, $readBytes - $total)
        if ($n -le 0) { break }
        $total += $n
      }
      if ($total -lt $readBytes) { throw "short read: $total < $readBytes" }
    } finally {
      $fs.Dispose()
    }
    $mirror = ''
    if ($MirrorEspRoot -and (Test-Path -LiteralPath $MirrorEspRoot)) {
      $mirror = Join-Path $MirrorEspRoot 'PSWloader\recovery'
    }
    $saved = Save-M2BackupFromBytes -Buffer $buf -TargetDir $OutDir -DiskModel ([string]$target.FriendlyName) -DiskSerial ([string]$target.SerialNumber) -DiskBytes ([uint64]$target.Size) -SectorSize $sectorSize -MirrorDir $mirror
    if (-not $Quiet) { $saved | ConvertTo-Json }
    exit $(if ($saved.ok) { 0 } else { 1 })
  } catch {
    $err = [ordered]@{ ok = $false; skipped = $false; error = $_.Exception.Message }
    if (-not $Quiet) { $err | ConvertTo-Json }
    exit 1
  }
}
