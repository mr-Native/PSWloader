#!/bin/bash
# verify-release.sh <stick_out> <updater_out> <elf> <upl> <stage1>
# Release verification gate for PSWloader: sources release-versions.sh and verifies that
# EVERY required version, driver, UMD version stamp, firmware/ELF payload, and lab-verified
# fix is present in BOTH delivery paths (Install-Files stick + Updater) and that NO stale
# versions or abandoned 1 GB UMA / commit-limit overrides are present. Exit 1 on any failure.
set -u

S="${1:?Usage: $0 <stick_out> <updater_out> <elf> <upl> <stage1>}"
U="${2:?missing updater_out}"
ELF="${3:?missing elf}"
UPL="${4:?missing upl}"
ST1="${5:?missing stage1}"

R="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
SPEC_FILE="$R/v1.3-beta/release-versions.sh"
[ -f "$SPEC_FILE" ] || { echo "MISSING $SPEC_FILE" >&2; exit 1; }
# shellcheck source=../release-versions.sh
source "$SPEC_FILE"
psw_require_latest || exit 1

P="$S/sources/\$OEM\$/\$1/PSWSetup/payload"
E="$S/sources/\$OEM\$/\$1/PSWSetup/engine"
SPEC_PS1="$S/sources/\$OEM\$/\$\$/Setup/Scripts/psw-specialize.ps1"
OLDID="$(printf '\107')LXPS5"   # legacy lab identity of stage-1 ACPI tables (must be gone)

: "${KMD_SYS:?KMD_SYS must point to the built bc250kmd.sys to compare}"
: "${NVMSI_OUT:=${PSW_WORK:-/opt/pswloader-work}/nvme-msi-out}"
VER="$RELEASE_VERSION"
FW="$RELEASE_FWREV"; FWRE="${FW//./\\.}"
KV="$KMD_DRIVERVER"; KS="$KMD_SYS"
UMDV="$UMD_VERSION"
PWRV="$PS5PWR_DRIVERVER"; PWRS="${PS5PWR_SYS:-$R/drivers/ps5pwr/out/ps5pwr.sys}"
UMD="${UMD_DIR:-}"

fail=0
ok()  { echo "OK      $1"; }
bad() { echo "MISSING $1"; fail=1; }
chk() { if ( eval "$2" ) >/dev/null 2>&1; then ok "$1"; else bad "$1"; fi; }

nosig() { rm -f "$2"; osslsigncode remove-signature -in "$1" -out "$2" >/dev/null 2>&1 || cp "$1" "$2"; }
same_unsigned() { nosig "$1" /tmp/vrel-a; nosig "$2" /tmp/vrel-b; cmp -s /tmp/vrel-a /tmp/vrel-b; local rc=$?; rm -f /tmp/vrel-a /tmp/vrel-b; return $rc; }
same_pe() {
  nosig "$1" /tmp/vrel-a; nosig "$2" /tmp/vrel-b
  python3 -c "
import struct, sys
def norm(p):
    b = bytearray(open(p, 'rb').read())
    pe = struct.unpack_from('<I', b, 0x3c)[0]
    b[pe+0x58:pe+0x5c] = b'\0\0\0\0'
    return bytes(b)
sys.exit(0 if norm('/tmp/vrel-a') == norm('/tmp/vrel-b') else 1)
"
  local rc=$?; rm -f /tmp/vrel-a /tmp/vrel-b; return $rc
}

pe_file_version() {
  python3 - "$1" "$2" <<'PYFV'
import struct, sys
data = open(sys.argv[1], "rb").read()
want = sys.argv[2]
sig = b"\xbd\x04\xef\xfe"
off = 0
found = []
while True:
    idx = data.find(sig, off)
    if idx < 0 or idx + 20 > len(data):
        break
    _, _, fms, fls = struct.unpack_from("<IIII", data, idx)
    ver = f"{fms >> 16}.{fms & 0xffff}.{fls >> 16}.{fls & 0xffff}"
    found.append(ver)
    off = idx + 4
sys.exit(0 if want in found else 1)
PYFV
}

manifest_ok() {
  python3 - "$1" "$2" <<'PYEOF'
import hashlib, json, sys
from pathlib import Path
m = Path(sys.argv[1]); need = sys.argv[2].split(',') if len(sys.argv) > 2 and sys.argv[2] else []
d = json.loads(m.read_text()); have = {f["path"]: f for f in d["files"]}
for rel in need:
    if rel not in have: sys.exit(1)
for rel, f in have.items():
    p = m.parent / rel
    if not p.is_file() or hashlib.sha256(p.read_bytes()).hexdigest() != f.get("sha256", "").lower(): sys.exit(1)
PYEOF
}

inf_sources_ok() {
  python3 - "$1" <<'PYINF'
import pathlib, re, sys
base = pathlib.Path(sys.argv[1])
inf = base / "ps5gpu.inf"
text = inf.read_text(encoding="utf-8", errors="replace")
in_sec = False
missing = []
for raw in text.splitlines():
    line = raw.split(";", 1)[0].strip()
    if not line:
        continue
    if line.startswith("[") and line.endswith("]"):
        in_sec = (line.lower() == "[sourcedisksfiles]")
        continue
    if not in_sec or "=" not in line:
        continue
    fname, rhs = [x.strip() for x in line.split("=", 1)]
    parts = [x.strip() for x in rhs.split(",")]
    subdir = parts[1].replace("\\", "/") if len(parts) > 1 and parts[1] else ""
    rel = f"{subdir}/{fname}" if subdir else fname
    if not (base / rel).is_file():
        missing.append(rel)
sys.exit(0 if not missing else 1)
PYINF
}

TPM='drivers/ps5tpm/ps5tpm.sys,drivers/ps5tpm/ps5tpmd.exe'

echo "== version spec ($VER / $FW / KMD $KV / UMD $UMDV / ps5pwr $PWRV)"
ELF_VER="${ELF_REQUIRED_VERSION:-$VER}"
chk "PSWloader.elf.json stamped $ELF_VER ($RELEASE_DATE) & matches PSWloader.elf sha256/size" "grep -q '\"version\": \"$ELF_VER\"' '$R/pswloader/PSWloader.elf.json' && grep -q '\"last_update\": \"$RELEASE_DATE\"' '$R/pswloader/PSWloader.elf.json' && python3 -c 'import hashlib,json,pathlib,sys; d=json.loads(pathlib.Path(sys.argv[1]).read_text()); b=pathlib.Path(sys.argv[2]).read_bytes(); sys.exit(0 if d.get(\"sha256\")==hashlib.sha256(b).hexdigest() and d.get(\"size\")==len(b) else 1)' '$R/pswloader/PSWloader.elf.json' '$ELF'"
chk "pswui.exe stamped PSWloader $VER" "strings -e l '$S/PSW/pswui.exe' | grep -q 'PSWloader $VER'"
chk "Get-PswSecurityStatus.ps1 stamped PSWloader $VER" "grep -q \"PSWloader $VER\" '$P/scripts/Get-PswSecurityStatus.ps1'"
chk "all lang/*.json stamped $VER" "python3 -c 'import json,pathlib,sys; ps=list((pathlib.Path(sys.argv[1])/\"tools/dashboard/lang\").glob(\"*.json\")); sys.exit(0 if ps and all(json.loads(p.read_text())[\"_meta\"][\"version\"]==sys.argv[2] for p in ps) else 1)' '$P' '$VER'"
chk "all release files version-stamped $VER (zero stale v1.4.3.3)" "python3 - '$S' '$P' '$U' '$VER' <<'PYSTAMP'
import json, pathlib, re, sys
s_root, p_root, u_root, ver = pathlib.Path(sys.argv[1]), pathlib.Path(sys.argv[2]), pathlib.Path(sys.argv[3]), sys.argv[4]
if not re.match(r'^v\d+\.\d+\.\d+(?:-beta\.[1-9]\d*)?$', ver):
    sys.exit(f'invalid VER {ver}')
for vj in (p_root / 'version.json', u_root / 'payload/version.json'):
    j = json.loads(vj.read_text(encoding='utf-8-sig'))
    if j.get('version') != ver:
        sys.exit(f'{vj}: version={j.get(\"version\")} != {ver}')
if not (u_root / f'PSWUpdater-{ver}.exe').is_file():
    sys.exit(f'missing PSWUpdater-{ver}.exe')
for ldir in (p_root / 'tools/dashboard/lang', u_root / 'payload/tools/dashboard/lang'):
    lps = sorted(ldir.glob('*.json'))
    if len(lps) < 5:
        sys.exit(f'missing lang files in {ldir}')
    for lp in lps:
        mv = json.loads(lp.read_text(encoding='utf-8-sig')).get('_meta', {}).get('version')
        if mv != ver:
            sys.exit(f'{lp}: _meta.version={mv} != {ver}')
dash_txt = (p_root / 'tools/dashboard/PSWDashboard.ps1').read_text(encoding='utf-8', errors='replace')
if f\"\$elfVer = '{ver}'\" not in dash_txt and f\"elfVer = '{ver}'\" not in dash_txt:
    sys.exit(f'PSWDashboard.ps1 missing elfVer={ver}')
sc_txt = (p_root / 'tools/selfcheck/PSWSelfCheck.ps1').read_text(encoding='utf-8', errors='replace')
if f'PSWloader {ver}' not in sc_txt:
    sys.exit(f'PSWSelfCheck.ps1 missing PSWloader {ver}')
stale_rx = re.compile(r'v1\.4\.3\.3\b')
for root in (s_root, u_root):
    for p in root.rglob('*'):
        if not p.is_file() or p.suffix.lower() not in ('.ps1', '.cmd', '.bat', '.json', '.inf', '.txt', '.xml'):
            continue
        for ln, line in enumerate(p.read_text(encoding='utf-8', errors='replace').splitlines(), 1):
            st = line.strip()
            if st.startswith('#') or st.lower().startswith('rem ') or st.startswith(';'):
                continue
            code = line.split('#', 1)[0]
            if stale_rx.search(code):
                sys.exit(f'stale v1.4.3.3 at {p}:{ln}: {code.strip()[:100]}')
PYSTAMP"
chk "no stale v1.3.3/v1.3.31/v1.3-beta active strings in stick/updater" "python3 -c '
import pathlib, re, sys
bad = []
rx = re.compile(r\"v1\\.3\\.3(?![0-9])|v1\\.3\\.3-r2|v1\\.3\\.31|v1\\.3\\.4-pre1|v1\\.3-beta|r6\\.2\\.1[0-5]\\b|0\\.7\\.216\\.124[0-8]|1\\.35\\.[01]\\.0|1\\.0\\.30\\.0|1\\.0\\.12\\.0\")
for root in sys.argv[1:]:
    for p in pathlib.Path(root).rglob(\"*\"):
        if not p.is_file() or p.suffix.lower() not in (\".ps1\",\".cmd\",\".bat\",\".json\",\".inf\",\".txt\",\".xml\"): continue
        for ln, line in enumerate(p.read_text(encoding=\"utf-8\", errors=\"replace\").splitlines(), 1):
            s = line.strip()
            if s.startswith(\"#\") or s.lower().startswith(\"rem \") or s.startswith(\";\"): continue
            if \"NewsByVer\" in line or \"NewsOrder\" in line: continue
            code = line.split(\"#\", 1)[0]
            if rx.search(code): bad.append(f\"{p}:{ln}:{code.strip()[:100]}\")
sys.exit(0 if not bad else 1)
' '$S' '$U'"

echo "== firmware / ELF"
chk "stick UPL = $FW build with exact PSWloader $ELF_VER branding (ASCII + UTF-16LE)" "cmp -s '$S/PSW/pswloader-upl.bin' '$UPL' && grep -aq 'PSWFWREV:$FWRE' '$UPL' && grep -aq 'PSWloader $ELF_VER (' '$UPL' && ! grep -aq 'PSWloader $ELF_VER-' '$UPL' && python3 -c 'import pathlib,sys; b=pathlib.Path(sys.argv[1]).read_bytes(); v=sys.argv[2]; sys.exit(0 if (\"PSWloader \"+v).encode(\"utf-16le\") in b and (\"PSWloader \"+v+\"-\").encode(\"utf-16le\") not in b else 1)' '$UPL' '$ELF_VER'"
chk "stick stage 1 = PSWLDR build, no lab identity" "cmp -s '$S/PSW/pswloader-kernel.bin' '$ST1' && ! grep -aq '$OLDID' '$ST1'"
chk "ELF embeds this exact UPL ($FW) + stage 1" "python3 -c \"import sys;e=open('$ELF','rb').read();sys.exit(0 if open('$UPL','rb').read() in e and open('$ST1','rb').read() in e and '$OLDID'.encode() not in e else 1)\""
chk "ELF FW < 0x0800 (7.61 #36) 3 GiB VRAM safe default & 4 GiB on 8.xx+ (NO 1 GB default) + ELF/UPL $RELEASE_DATE ($RELEASE_DATE_US) stamped" "grep -q 'vram_default = (fw < 0x0800) ? (3ULL << 30) : (4ULL << 30)' '$R/pswloader/pswloader-v1.3-from-upstream-14276a7.patch' && grep -Fq \"#define PSW_RELEASE_DATE \\\"$RELEASE_DATE\\\"\" '$R/pswloader/pswloader-v1.3-from-upstream-14276a7.patch' && grep -aq 'Release $RELEASE_DATE' '$ELF' && grep -aq '$RELEASE_DATE_US' '$UPL'"
chk "GameOS -> Windows BT pairing RAM handoff in ELF patch + UPL (PswBtPairings)" "grep -q 'stage_bluetooth_pairings_ram' '$R/pswloader/pswloader-v1.3-from-upstream-14276a7.patch' && python3 -c 'import pathlib,sys; b=pathlib.Path(sys.argv[1]).read_bytes(); sys.exit(0 if \"PswBtPairings\".encode(\"utf-16le\") in b else 1)' '$UPL'"
chk "ELF PS5 Pro 10.xx support (#125: fw < 0x1000 guard + derive_h() null check)" "grep -q '^+.*KIT_RETAIL_PRO && fw < 0x1000' '$R/pswloader/pswloader-v1.3-from-upstream-14276a7.patch' && ! grep -q '^[^-].*KIT_RETAIL_PRO && fw < 0x1100' '$R/pswloader/pswloader-v1.3-from-upstream-14276a7.patch' && grep -q '^+.*if (!hv_reg)' '$R/pswloader/pswloader-v1.3-from-upstream-14276a7.patch'"
chk "updater firmware = stick firmware" "cmp -s '$U/payload/firmware/pswloader-upl.bin' '$UPL' && cmp -s '$U/payload/firmware/pswloader-kernel.bin' '$ST1'"

echo "== anti-1GB-UMA & lab-verified GPU / CS2 DX11 + Vulkan fixes"
chk "KMD is NOT blacklisted (no 1 GB UMA bc250kmd-1250, no legacy v1.3 bc250kmd-1233)" "psw_check_kmd_not_blacklisted '$KS' && psw_check_kmd_not_blacklisted '$P/drivers/bc250kmd/bc250kmd.sys'"
chk "GPU driver $KV = build, INF stamped, PE FileVersion match, 40-CU capable" "same_unsigned '$P/drivers/bc250kmd/bc250kmd.sys' '$KS' && grep -q '^DriverVer.*,$KV' '$P/drivers/bc250kmd/ps5gpu.inf' && pe_file_version '$P/drivers/bc250kmd/bc250kmd.sys' '$KV' && grep -aq 'cumode: CuMode' '$KS' && grep -aq 'ps5-uptime' '$KS'"
PKG_UMDV="0.${UMDV#40.}"
chk "ps5gpu.inf carries matching StateV2 CatalogId (39v10 10a842d7) + PackageProductVersion ($PKG_UMDV) + amdgpu-state.bin" "grep -q 'CatalogId,0x00000000,\"10a842d7bc8cc70f80a65bbb4583ea2dc60e72395444b997d1eae76e85688e3c\"' '$P/drivers/bc250kmd/ps5gpu.inf' && python3 -c 'import pathlib,re,sys; d=pathlib.Path(sys.argv[1])/\"drivers/bc250kmd\"; m=re.search(r\"CatalogId,0x00000000,\\\"([0-9a-f]{64})\\\"\",(d/\"ps5gpu.inf\").read_text()); c=m.group(1).encode() if m else b\"\"; sb=re.findall(rb\"[0-9a-f]{64}\",(d/\"amdgpu-state.bin\").read_bytes()); sys.exit(0 if c and sb==[c] and c in (d/\"bc250kmd.sys\").read_bytes() else 1)' '$P' && grep -q 'PackageProductVersion = \"${PKG_UMDV}\"' '$P/drivers/bc250kmd/ps5gpu.inf' && ([ -z \"$UMD\" ] || cmp -s '$P/drivers/bc250kmd/amdgpu-state.bin' '$UMD/amdgpu-state.bin')"
chk "GPU driver $KV has PS5 split-pipe plane formats + DestroyAllocation restore (#99) + FRL DTO (#111) + Viola refclk (#117)" "grep -aq 'ps5 pipes: plane formats' '$KS' && grep -aq 'PS5 DirectFlip handshake' '$KS' && grep -aq 'PS5 DestroyAllocation firmware restore' '$KS' && grep -aq 'FRL dto ctl' '$KS' && grep -aq 'PS5 Pro Viola refclk counter read 0' '$KS'"
chk "ps5gpu.inf [SourceDisksFiles] 100% present in stick & updater (#69/#68/#67/#64/#45)" "inf_sources_ok '$P/drivers/bc250kmd' && inf_sources_ok '$U/payload/drivers/bc250kmd'"
chk "manifest: every drivers/bc250kmd file listed (incl. mft + adl)" "python3 -c 'import json,pathlib,sys; p=pathlib.Path(sys.argv[1]); d=json.loads((p/\"manifest.json\").read_text()); have={i[\"path\"].replace(\"\\\\\",\"/\") for i in d[\"files\"]}; miss=[f.relative_to(p).as_posix() for f in (p/\"drivers/bc250kmd\").rglob(\"*\") if f.is_file() and f.relative_to(p).as_posix() not in have]; sys.exit(0 if not miss else 1)' '$P'"
chk "d3d11 M14C v3 configs match signed dxvk + radv Authenticode SHA-256 (x64+x86)" "python3 -c '
import hashlib, pathlib, struct, sys
def pe_auth_sha(p):
    d = p.read_bytes(); pe = struct.unpack_from(\"<I\", d, 0x3C)[0]
    ns = struct.unpack_from(\"<H\", d, pe+6)[0]; osz = struct.unpack_from(\"<H\", d, pe+20)[0]
    oo = pe+24; mag = struct.unpack_from(\"<H\", d, oo)[0]
    cs = oo+64; cd = oo+(144 if mag==0x20B else 128); soh = struct.unpack_from(\"<I\", d, oo+60)[0]
    cr, csz = struct.unpack_from(\"<II\", d, cd)
    h = hashlib.sha256(); h.update(d[0:cs]); h.update(d[cs+4:cd]); h.update(d[cd+8:soh])
    secs = sorted(((struct.unpack_from(\"<I\", d, oo+osz+i*40+20)[0], struct.unpack_from(\"<I\", d, oo+osz+i*40+16)[0]) for i in range(ns) if struct.unpack_from(\"<I\", d, oo+osz+i*40+16)[0] > 0))
    sb = soh
    for pr, sr in secs: h.update(d[pr:pr+sr]); sb += sr
    ee = len(d)-csz if (cr>0 and csz>0) else len(d)
    if ee > sb: h.update(d[sb:ee])
    return h.digest()
b = pathlib.Path(sys.argv[1]) / \"drivers/bc250kmd\"
ok = all((b/c).read_bytes()[:8]==b\"M14C\x03\x00\x00\x00\" and (b/c).read_bytes()[68:100]==pe_auth_sha(b/d) and (b/c).read_bytes()[100:132]==pe_auth_sha(b/r) for c,d,r in ((\"d3d11/amdgpu_wddm_d3d11.config\",\"d3d11/amdgpu_wddm_dxvk.dll\",\"d3d11/amdgpu_wddm_radv_d3d11.dll\"),(\"wow64/d3d11/amdgpu_wddm_d3d1132.config\",\"wow64/d3d11/amdgpu_wddm_dxvk32.dll\",\"wow64/d3d11/amdgpu_wddm_radv_d3d1132.dll\")))
sys.exit(0 if ok else 1)' '$P'"
chk "all 16 x64+WoW64 UMD DLLs stamped VS_VERSION_INFO $UMDV (CS2 DX11/Vulkan fix)" "for dll in desktop/bc250d3d_router.dll d3d11/amdgpu_wddm_d3d11.dll d3d11/amdgpu_wddm_dxvk.dll d3d11/amdgpu_wddm_radv_d3d11.dll d3d12/amdgpu_wddm_d3d12.dll d3d12/amdgpu_wddm_vkd3d.dll d3d12/amdgpu_wddm_radv_d3d12.dll vulkan/vulkan_radeon.dll wow64/desktop/bc250d3d_router32.dll wow64/d3d11/amdgpu_wddm_d3d1132.dll wow64/d3d11/amdgpu_wddm_dxvk32.dll wow64/d3d11/amdgpu_wddm_radv_d3d1132.dll wow64/d3d12/amdgpu_wddm_d3d1232.dll wow64/d3d12/amdgpu_wddm_vkd3d32.dll wow64/d3d12/amdgpu_wddm_radv_d3d1232.dll wow64/vulkan/vulkan_radeon32.dll; do pe_file_version '$P/drivers/bc250kmd/'\"\$dll\" '$UMDV' || exit 1; done"
chk "all DriverStore UMD DLLs use OS-only PE imports (zero z-1.dll / third-party runtime DLLs)" "python3 -c '
import pathlib, re, subprocess, sys
ro = \"/opt/llvm-23.1.4/bin/llvm-readobj\"
allowed = {\"kernel32.dll\",\"ntdll.dll\",\"user32.dll\",\"gdi32.dll\",\"advapi32.dll\",\"shell32.dll\",\"ole32.dll\",\"oleaut32.dll\",\"setupapi.dll\",\"cfgmgr32.dll\",\"dwmapi.dll\",\"dxgi.dll\",\"d3d11.dll\",\"d3d12.dll\",\"version.dll\",\"psapi.dll\",\"bcrypt.dll\",\"shlwapi.dll\",\"rpcrt4.dll\",\"ws2_32.dll\",\"winmm.dll\",\"mfplat.dll\",\"mfuuid.dll\",\"evr.dll\",\"wintrust.dll\",\"crypt32.dll\",\"dbghelp.dll\",\"ucrtbase.dll\",\"msvcrt.dll\",\"secur32.dll\",\"powrprof.dll\",\"combase.dll\",\"dxva2.dll\",\"d3d9.dll\",\"d3dcompiler_47.dll\",\"opengl32.dll\",\"pathcch.dll\"}
base = pathlib.Path(sys.argv[1]) / \"drivers/bc250kmd\"
for dll in sorted(base.rglob(\"*.dll\")):
    out = subprocess.check_output([ro, \"--coff-imports\", str(dll)], text=True)
    for m in re.finditer(r\"^\\s*Name:\\s+(\\S+)\\s*$\", out, re.M):
        imp = m.group(1).lower()
        if not (imp.startswith((\"api-ms-win-\",\"ext-ms-win-\")) or imp in allowed):
            sys.exit(1)
sys.exit(0)' '$P'"
if [ -n "$UMD" ]; then
  chk "GPU UMDs match patched CS2/DX12U/SteamVR build (x64+WoW64)" "for dll in desktop/bc250d3d_router.dll d3d11/amdgpu_wddm_d3d11.dll d3d11/amdgpu_wddm_dxvk.dll d3d11/amdgpu_wddm_radv_d3d11.dll d3d12/amdgpu_wddm_d3d12.dll d3d12/amdgpu_wddm_vkd3d.dll d3d12/amdgpu_wddm_radv_d3d12.dll vulkan/vulkan_radeon.dll wow64/d3d11/amdgpu_wddm_d3d1132.dll wow64/d3d11/amdgpu_wddm_dxvk32.dll wow64/d3d11/amdgpu_wddm_radv_d3d1132.dll wow64/vulkan/vulkan_radeon32.dll; do same_pe '$P/drivers/bc250kmd/'\"\$dll\" '$UMD/'\"\$dll\" || exit 1; done"
fi
chk "DX11/Vulkan/SteamVR patches tracked in gpu/" "test -f '$R/gpu/dxvk-nonlocal-no-budget-wall-b54b9402.patch' && test -f '$R/gpu/radv-wddm2-vram-budget-a55f1b50.patch' && test -f '$R/gpu/radv-wddm2-vram-budget-e52641e8.patch' && test -f '$R/gpu/d3d11-shared-buffer-steamvr-0.7.216.112.patch'"
chk "no broken UMA commit-limit / MPO / DirectFlipFront=0 / single_queue overrides" "grep -q \"Remove-ItemProperty.*SystemPartitionCommitLimitPercentage\" '$U/engine/PSWUpdate.ps1' && grep -q \"'EnableSharedResidency', 1\\|'EnableSharedResidency' -Value 1\" '$U/engine/PSWUpdate.ps1' && ! grep -q \"Set-RegValue.*OverlayTestMode.*5\" '$E/PSWSetup.ps1' && ! grep -q \"Set-RegValue.*DirectFlipFront.*0\" '$E/PSWSetup.ps1'"

echo "== issue-specific generic fixes (#69 USB-SSD ESP, #58 BootLoopGuard, #108 CKS eligibility & accuracy)"
chk "#69 psw-specialize.ps1 3-stage USB-SSD ESP creation" "grep -q 'set id=c12a7328-f81f-11d2-ba4b-00a0c93ec93b override' '$SPEC_PS1' && grep -q 'Resize-Partition' '$SPEC_PS1' && grep -q 'New-Partition' '$SPEC_PS1'"
chk "#69 PSWSelfCheck.ps1 Boot partition check + PSWFix.ps1 Fix-BootPart" "grep -q \"'Boot partition'\" '$P/tools/selfcheck/PSWSelfCheck.ps1' && grep -q 'function Fix-BootPart' '$P/tools/dashboard/PSWFix.ps1'"
chk "#58 BootLoopGuard Code 43 recovery (desktop-gated + persistent BootGuardAutoRetry cap + updater reset)" "grep -q 'if (\$desk -and \$gpu.Count -and \$gpu\[0\].Status -ne '\''OK'\'')' '$P/scripts/ps5-postboot.ps1' && grep -q 'BootGuardAutoRetry' '$P/scripts/ps5-postboot.ps1' && grep -q 'reset BootLoopGuard UnconfirmedStarts=0' '$U/engine/PSWUpdate.ps1'"
chk "#108 CKS licensing check in SelfCheck/Dashboard/Postboot/PSWSetup/Specialize + Fix-CksPolicy" "grep -q 'CustomKernelSigners' '$P/tools/selfcheck/PSWSelfCheck.ps1' && grep -q 'CustomKernelSigners' '$P/tools/dashboard/PSWDashboard.ps1' && ! grep -q 'if (-not \$cksOk -and \$sbOn -and -not \$tsOn)' '$P/tools/dashboard/PSWDashboard.ps1' && grep -q 'CustomKernelSigners' '$P/scripts/ps5-postboot.ps1' && grep -q 'CustomKernelSigners' '$E/PSWSetup.ps1' && grep -q 'CustomKernelSigners' '$SPEC_PS1' && grep -q 'function Fix-CksPolicy' '$P/tools/dashboard/PSWFix.ps1'"
chk "#108 pswcks.exe pre-April-2026 CKS eligibility gate & --deploy in psw-install.cmd" "grep -aq 'cks-pending' '$S/PSW/pswcks.exe' && grep -q 'pswcks.exe.*--deploy' '$S/PSW/psw-install.cmd' && grep -q 'if (elig == 1)' '$R/v1.3-beta/installer/pswcks.c' && grep -q 'SOFTWARE hive unreadable/locked' '$R/v1.3-beta/installer/pswcks.c'"
chk "WinPE xHCI 1-MSI + USB2 LPM early init (PS5 Pro 1022:13DE 23s stall fix) & USB BootDriverFlags 0x7B fix" "grep -q 'xhcimsi' '$S/PSW/psw-drivers.cmd' && grep -q 'usb2lpm' '$S/PSW/psw-drivers.cmd' && grep -q 'filterwim' '$S/PSW/psw-drivers.cmd' && python3 -c 'import pathlib,sys; b=pathlib.Path(sys.argv[1]).read_bytes(); sys.exit(0 if all(k.encode(\"utf-16le\") in b for k in (\"xhcimsi\",\"usb2lpm\",\"filterwim\",\"BootDriverFlags\")) else 1)' '$S/PSW/pswsvc.exe'"
chk "v1.3.4 RAM slimming + PswMemGuard + SysMain/MMAgent off + filterwim non-Home fallback" "grep -q 'PswMemGuard.Native' '$P/scripts/ps5-thermal-manager.ps1' && grep -q 'PswMemGuard.Native' '$U/payload/tools/thermal/ps5-thermal-manager.ps1' && grep -q 'SysMainOff' '$E/PSWSetup.ps1' && grep -q \"Set-Service -Name 'SysMain' -StartupType Disabled\" '$E/PSWSetup.ps1' && grep -q \"Set-Service -Name 'SysMain' -StartupType Disabled\" '$U/engine/PSWUpdate.ps1' && grep -q 'Disable-MMAgent' '$U/engine/PSWUpdate.ps1'"
chk "#113 CustomKernelSignerLockedEnabled gate across Fix/Update/SelfCheck/Dashboard/Postboot/Setup/SecurityStatus" "grep -q 'CustomKernelSignerLockedEnabled' '$P/tools/dashboard/PSWFix.ps1' && grep -q 'CustomKernelSignerLockedEnabled' '$U/engine/PSWUpdate.ps1' && grep -q 'CustomKernelSignerLockedEnabled' '$P/tools/selfcheck/PSWSelfCheck.ps1' && grep -q 'CustomKernelSignerLockedEnabled' '$P/tools/dashboard/PSWDashboard.ps1' && grep -q 'CustomKernelSignerLockedEnabled' '$P/scripts/ps5-postboot.ps1' && grep -q 'CustomKernelSignerLockedEnabled' '$E/PSWSetup.ps1' && grep -q 'CustomKernelSignerLockedEnabled' '$P/scripts/Get-PswSecurityStatus.ps1'"
chk "#113 Fix-SignedDrivers & stale local-signing catalog replacement + PSWWatch 60fd87f8 running-driver guard" "grep -q 'function Fix-SignedDrivers' '$P/tools/dashboard/PSWFix.ps1' && grep -q \"'signeddrivers'\" '$P/tools/selfcheck/PSWSelfCheck.ps1' && grep -q 'localSignedOems' '$U/engine/PSWUpdate.ps1' && grep -q '60fd87f8-4593-44a0-91b0-2e0da022f248' '$P/tools/selfcheck/PSWWatch.ps1'"
chk "#108 PSWSetup.ps1 clamps clock past NotBefore before checking shipped .cat" "grep -q 'NotBefore.AddHours' '$E/PSWSetup.ps1' && grep -q 'local driver signing' '$P/tools/selfcheck/PSWSelfCheck.ps1'"
chk "#109 Safe display rescue detection & 1-click restore (SelfCheck, PSWFix, PSWDisplay, Dashboard)" "grep -q \"'Display mode'\" '$P/tools/selfcheck/PSWSelfCheck.ps1' && grep -q 'function Fix-DisplayMode' '$P/tools/dashboard/PSWFix.ps1' && grep -q 'Ps5EdidDescriptor' '$P/tools/dashboard/PSWDisplay.ps1' && grep -q 'Safe display mode active' '$P/tools/dashboard/PSWDashboard.ps1'"
chk "#130 Offline CKS activation (pswcks --activate + WinPE pswui Tools only + zero Push-Button Reset)" "grep -aq 'CustomKernelSignerLockedEnabled' '$S/PSW/pswcks.exe' && python3 -c 'import pathlib,sys; b=pathlib.Path(sys.argv[1]).read_bytes(); sys.exit(0 if b\"--activate\".decode(\"ascii\").encode(\"utf-16le\") in b else 1)' '$S/PSW/pswcks.exe' && python3 -c 'import pathlib,sys; b=pathlib.Path(sys.argv[1]).read_bytes(); sys.exit(0 if b\"Activate Secure Boot + CKS\".decode(\"ascii\").encode(\"utf-16le\") in b else 1)' '$S/PSW/pswui.exe' && ! grep -q 'UEFI Boot Menu' '$P/tools/dashboard/PSWDashboard.ps1' && ! grep -rq 'Push-Button Reset' '$P/tools' '$U/engine/PSWUpdate.ps1' '$P/scripts/Get-PswSecurityStatus.ps1'"
chk "#130 Boot-scoped PSWWatch CI check, MediaTek NetMsi detection/repair, and Invoke-Tool ExitCode/delete-before-add fix" "grep -q 'boot.AddMinutes(-2)' '$P/tools/selfcheck/PSWWatch.ps1' && ! grep -q 'AddDays(-14)' '$P/tools/selfcheck/PSWWatch.ps1' && grep -q 'VEN_14C3' '$P/tools/selfcheck/PSWWatch.ps1' && grep -q 'VEN_14C3' '$E/PSWSetup.ps1' && grep -q \"'netmsi'\" '$P/tools/selfcheck/PSWSelfCheck.ps1' && grep -q 'function Fix-NetMsi' '$P/tools/dashboard/PSWFix.ps1' && grep -q 'p.Handle' '$P/tools/dashboard/PSWFix.ps1'"

echo "== stick (new installation)"
chk "version.json $VER (releaseDate $RELEASE_DATE)" "grep -q '\"version\": \"$VER\"' '$P/version.json' && grep -q '\"releaseDate\": \"$RELEASE_DATE\"' '$P/version.json'"
chk "PSWSetup $SPEC_PSWSETUP_VER + CKS patch (test signing off)" "grep -q \"SetupVersion = '$SPEC_PSWSETUP_VER'\" '$E/PSWSetup.ps1' && grep -q 'TestSigningOff' '$E/PSWSetup.ps1' && ! grep -q \"@('testsigning', 'on'\" '$E/PSWSetup.ps1'"
chk "PSWSetup components Tpm + NetMsi + UsbMsi" "grep -q '^\$Comp.Tpm = ' '$E/PSWSetup.ps1' && grep -q '^\$Comp.NetMsi = ' '$E/PSWSetup.ps1' && grep -q '^\$Comp.UsbMsi = ' '$E/PSWSetup.ps1'"
chk "psw-specialize UsbMsi + ThermalManager ProgramData fallback (#95)" "grep -q 'usb msi:' '$SPEC_PS1' && grep -q 'ProgramData\\\\PSWloader\\\\tools\\\\ps5pwr\\\\ps5pwr.ps1' '$P/scripts/ps5-thermal-manager.ps1' && grep -q 'ProgramData\\\\PSWloader\\\\tools\\\\ps5pwr\\\\ps5pwr.ps1' '$P/tools/dashboard/PSWPowerApply.ps1'"
chk "PowerPlan: no PROCTHROTTLEMAX, MIN 5" "! grep -q \"'PROCTHROTTLEMAX', 100\" '$E/PSWSetup.ps1' && grep -q \"'PROCTHROTTLEMIN', 5\" '$E/PSWSetup.ps1'"
chk "manifest: all hashes + ps5tpm" "manifest_ok '$P/manifest.json' '$TPM'"
chk "ThermalManager = repo" "cmp -s '$P/scripts/ps5-thermal-manager.ps1' '$R/thermal/ps5-thermal-manager.ps1'"
for d in "$S/PSW/drivers/ps5nvmsi" "$S/PSW/drivers/installdrivers/ps5nvmsi" "$P/drivers/ps5nvmsi"; do
  chk "ps5nvmsi $SPEC_PS5NVMSI_VER in ${d#$S/}" "same_unsigned '$d/ps5nvmsi.sys' '$NVMSI_OUT/ps5nvmsi.sys' && grep -q '$SPEC_PS5NVMSI_VER' '$d/ps5nvmsi.inf'"
done
chk "ps5pwr $PWRV = this build" "same_unsigned '$P/drivers/ps5pwr/ps5pwr.sys' '$PWRS' && grep -q '$PWRV' '$P/drivers/ps5pwr/ps5pwr.inf'"
chk "ps5wifi $PS5WIFI_VER = this build (IW620 HE fix + zero TX BA timeout)" "same_unsigned '$P/drivers/ps5wifi/ps5wifi.sys' '$R/drivers/ps5wifi/out/ps5wifi.sys' && grep -q '$PS5WIFI_VER' '$P/drivers/ps5wifi/ps5wifi.inf'"
chk "ps5gbe $PS5GBE_VER = this build (802.1Q VLAN RX fix)" "same_unsigned '$P/drivers/ps5gbe/ps5gbe.sys' '$R/drivers/ps5gbe/out/ps5gbe.sys' && grep -q '$PS5GBE_VER' '$P/drivers/ps5gbe/ps5gbe.inf'"
chk "ps5btx $PS5BTX_VER = this build (IW620 + MT7925 BT firmware #117)" "same_unsigned '$P/drivers/ps5btx/ps5btx.sys' '$R/drivers/ps5btx/out/ps5btx.sys' && grep -q '$PS5BTX_VER' '$P/drivers/ps5btx/ps5btx.inf' && test -f '$P/drivers/ps5btx/BT_RAM_CODE_MT7925_1_1_hdr.bin' && grep -q 'BT_RAM_CODE_MT7925_1_1_hdr.bin' '$P/manifest.json'"
chk "selfcheck expects $VER, $FW, GPU $KV, ps5pwr $PWRV, gbe $PS5GBE_VER, wifi $PS5WIFI_VER, btx $PS5BTX_VER" "f=\"\$(find '$P/tools/selfcheck' -name PSWSelfCheck.ps1)\"; grep -q \"relVer = '$VER'\" \"\$f\" && grep -q \"bc250kmd = '$KV'; ps5pwr = '$PWRV'; ps5gbe = '$PS5GBE_VER'; ps5wifi = '$PS5WIFI_VER'\" \"\$f\" && grep -q \"ps5btx = '$PS5BTX_VER'\" \"\$f\" && grep -q '$FW' \"\$f\""
chk "ps5-linux ports in postboot (MT7921/22/25 no-PS, BT sync, HW RTC offline sync)" "grep -q 'DEV_(7961|7921|7922|7925|0608|0616)' '$P/scripts/ps5-postboot.ps1' && grep -q 'PSWBluetoothSync.ps1' '$P/scripts/ps5-postboot.ps1' && grep -q 'RtcUtcEpoch' '$P/scripts/ps5-postboot.ps1'"
chk "status window names Tpm/NetMsi" "grep -q \"NetMsi = 'Wi-Fi interrupts'\" \"\$(find '$S/sources' -name psw-firstlogin-status.ps1 | head -1)\""

echo "== updater ($SPEC_MIN_INSTALLED -> $VER)"
chk "payload version.json $VER, minInstalled $SPEC_MIN_INSTALLED" "grep -q '\"version\": \"$VER\"' '$U/payload/version.json' && grep -q '\"minInstalled\": \"$SPEC_MIN_INSTALLED\"' '$U/payload/version.json'"
chk "PSWUpdate = repo, runs Tpm + NetMsi + UsbMsi" "cmp -s '$U/engine/PSWUpdate.ps1' '$R/installer/updater/PSWUpdate.ps1' && grep -q 'Cmos,Tpm,NetMsi,UsbMsi,Names' '$U/engine/PSWUpdate.ps1'"
if [ "$ELF_REQUIRED" = "1" ]; then
  chk "PSWloader.elf replacement requested (payloadChanged true)" "grep -q '\"payloadChanged\": true' '$U/payload/version.json' && grep -q '\"payloadChanged\": true' '$P/version.json'"
else
  chk "no PSWloader.elf replacement asked (payloadChanged false)" "grep -q '\"payloadChanged\": false' '$U/payload/version.json' && grep -q '\"payloadChanged\": false' '$P/version.json'"
fi
chk "PSWUpdate checks minInstalled & resets display config once" "grep -q 'MinInstalled' '$U/engine/PSWUpdate.ps1' && grep -q 'GraphicsDrivers.Configuration' '$U/engine/PSWUpdate.ps1'"
chk "PSWUpdater-$VER.exe checks minInstalled & hands over to Dashboard" "grep -aq 'minInstalled' '$U/PSWUpdater-$VER.exe' && grep -aq 'asInvoker' '$U/PSWUpdater-$VER.exe' && grep -aq 'U.p.d.L.o.c.a.l.V.e.r.s.i.o.n' '$U/PSWUpdater-$VER.exe'"
chk "setup engine = stick engine" "cmp -s '$U/setup/engine/PSWSetup.ps1' '$E/PSWSetup.ps1'"
chk "setup manifest: hashes + ps5tpm + ps5nvmsi + ps5-wifiguard" "manifest_ok '$U/setup/payload/manifest.json' '$TPM,drivers/ps5nvmsi/ps5nvmsi.sys,scripts/ps5-wifiguard.exe'"
chk "drivers = stick drivers" "diff -rq '$U/payload/drivers' '$P/drivers'"
chk "ThermalManager in updater = repo" "cmp -s '$U/payload/tools/thermal/ps5-thermal-manager.ps1' '$R/thermal/ps5-thermal-manager.ps1'"
chk "Dashboard/Selfcheck = Stick" "diff -rq '$U/payload/tools/dashboard' '$P/tools/dashboard' && diff -rq '$U/payload/tools/selfcheck' '$P/tools/selfcheck'"
chk "full byte-for-byte parity between Install-Files and Updater (certs, cks, vcruntime, ps5pwr, scripts, BT sync)" "diff -rq '$U/payload/certs' '$P/certs' && diff -rq '$U/payload/cks' '$P/cks' && diff -rq '$U/payload/vcruntime' '$P/vcruntime' && diff -rq '$U/payload/tools/ps5pwr' '$P/tools/ps5pwr' && cmp -s '$U/payload/tools/ps5-postboot.ps1' '$P/scripts/ps5-postboot.ps1' && cmp -s '$U/payload/tools/PSWBluetoothSync.ps1' '$P/scripts/PSWBluetoothSync.ps1' && cmp -s '$U/payload/tools/psw-welcome.ps1' '$P/scripts/psw-welcome.ps1' && cmp -s '$U/payload/tools/psw-display.ps1' '$P/scripts/psw-display.ps1'"
chk "simulated PSWSetup.ps1 manifest.json fresh-install GPU staging covers 100% of ps5gpu.inf" "python3 -c '
import hashlib, json, pathlib, shutil, sys, tempfile
p = pathlib.Path(sys.argv[1])
man = json.loads((p / \"manifest.json\").read_text())
with tempfile.TemporaryDirectory() as td:
    st = pathlib.Path(td)
    for item in man[\"files\"]:
        if not item[\"path\"].startswith(\"drivers/bc250kmd/\"): continue
        src = p / item[\"path\"]
        if not src.is_file() or hashlib.sha256(src.read_bytes()).hexdigest() != item[\"sha256\"].lower(): sys.exit(1)
        dst = st / item[\"path\"][len(\"drivers/bc250kmd/\"):]
        dst.parent.mkdir(parents=True, exist_ok=True)
        shutil.copy2(src, dst)
    in_sdf = False; miss = []
    for raw in (st / \"ps5gpu.inf\").read_text(encoding=\"utf-8\", errors=\"replace\").splitlines():
        line = raw.split(\";\", 1)[0].strip()
        if not line: continue
        if line.startswith(\"[\") and line.endswith(\"]\"): in_sdf = (line.lower() == \"[sourcedisksfiles]\"); continue
        if in_sdf and \"=\" in line:
            fn, rhs = [x.strip() for x in line.split(\"=\", 1)]
            parts = [x.strip() for x in rhs.split(\",\")]
            sub = parts[1].replace(\"\\\\\", \"/\") if len(parts) > 1 and parts[1] else \"\"
            rel = f\"{sub}/{fn}\" if sub else fn
            if not (st / rel).is_file(): miss.append(rel)
    sys.exit(0 if not miss else 1)
' '$P'"
chk "zero lab, test, credential, or private-key files in Install-Files or Updater" "python3 -c '
import pathlib, sys
bad = []
for root in sys.argv[1:]:
    for fp in pathlib.Path(root).rglob(\"*\"):
        if not fp.is_file(): continue
        rel = fp.relative_to(root).as_posix().lower()
        name = fp.name.lower()
        if (fp.suffix.lower().lstrip(\".\") in (\"key\", \"pfx\", \"p12\")
            or any(tok in rel for tok in (\"static-ip\", \"remote-session\", \"labconf\", \"build-release\", \"/remote/\"))
            or name.startswith(\"test_\")):
            bad.append(rel)
sys.exit(0 if not bad else 1)
' '$S' '$U'"

echo "== Dashboard, updates & 40-CU"
chk "rev1: natural pre-release ordering (rev1 > r11 > r10 > r9) in Dashboard, UpdateCheck, UpdateRun & PSWUpdate (stick + updater)" "grep -qF '\\d+|\\D+' '$P/tools/dashboard/PSWDashboard.ps1' && grep -qF '\\d+|\\D+' '$U/payload/tools/dashboard/PSWDashboard.ps1' && grep -qF '\\d+|\\D+' '$P/updater/PSWUpdateCheck.ps1' && grep -qF '\\d+|\\D+' '$U/engine/PSWUpdateCheck.ps1' && grep -qF '\\d+|\\D+' '$P/tools/dashboard/PSWUpdateRun.ps1' && grep -qF '\\d+|\\D+' '$U/payload/tools/dashboard/PSWUpdateRun.ps1' && grep -qF '\\d+|\\D+' '$U/engine/PSWUpdate.ps1'"
chk "PRE1: case-insensitive OrdinalIgnoreCase pre-release ordering in Dashboard, UpdateCheck, UpdateRun & PSWUpdate" "grep -q 'OrdinalIgnoreCase' '$P/tools/dashboard/PSWDashboard.ps1' && grep -q 'OrdinalIgnoreCase' '$U/payload/tools/dashboard/PSWDashboard.ps1' && grep -q 'OrdinalIgnoreCase' '$P/updater/PSWUpdateCheck.ps1' && grep -q 'OrdinalIgnoreCase' '$U/engine/PSWUpdateCheck.ps1' && grep -q 'OrdinalIgnoreCase' '$P/tools/dashboard/PSWUpdateRun.ps1' && grep -q 'OrdinalIgnoreCase' '$U/payload/tools/dashboard/PSWUpdateRun.ps1' && grep -q 'OrdinalIgnoreCase' '$U/engine/PSWUpdate.ps1'"
chk "desktop shortcut label drop shadows enabled (ListviewShadow=1) in PSWSetup & PSWUpdate" "grep -q 'ListviewShadow -Value 1' '$E/PSWSetup.ps1' && ! grep -q 'ListviewShadow -Value 0' '$E/PSWSetup.ps1' && grep -q 'ListviewShadow -Value 1' '$U/engine/PSWUpdate.ps1' && ! grep -q 'ListviewShadow -Value 0' '$U/engine/PSWUpdate.ps1'"
chk "Dashboard opens by default on sign-in (-Autostart shows window without AutoShowOnStart suppression)" "grep -q '\$w\.Show()' '$P/tools/dashboard/PSWDashboard.ps1' && ! grep -q 'AutoShowOnStart' '$P/tools/dashboard/PSWDashboard.ps1' && grep -q '\$w\.Show()' '$U/payload/tools/dashboard/PSWDashboard.ps1' && ! grep -q 'AutoShowOnStart' '$U/payload/tools/dashboard/PSWDashboard.ps1'"
chk "rev1: updater rolls back r10/r11 RAM slimming (services, prefetcher, policies, per-user, Defender, CuMode)" "grep -q \"PrevVersion -in @('v1.3.4-beta-r10', 'v1.3.4-beta-r11')\" '$U/engine/PSWUpdate.ps1' && grep -q 'EnablePrefetcher -Value 3' '$U/engine/PSWUpdate.ps1' && grep -q 'PSW_RB_DEFUSER' '$U/engine/PSWUpdate.ps1'"
chk "rev1: Performance never idle-caps the CPU (stick + updater thermal manager)" "grep -q \"reason = 'preset_perf'\" '$P/scripts/ps5-thermal-manager.ps1' && grep -q \"reason = 'preset_perf'\" '$U/payload/tools/thermal/ps5-thermal-manager.ps1'"
chk "rev1: PromptOnSecureDesktop=0 (Defender UAC freeze) in PSWSetup + PSWUpdate; no blocking Stop-Service during SetupComplete" "grep -q 'PromptOnSecureDesktop' '$E/PSWSetup.ps1' && grep -q 'PromptOnSecureDesktop' '$U/engine/PSWUpdate.ps1' && ! grep -q 'Stop-Service' '$U/engine/PSWUpdate.ps1' && ! grep -q \"Stop-Service -Name 'DiagTrack'\" '$E/PSWSetup.ps1'"
chk "update worker + screen in payload = repo, in manifest" "cmp -s '$P/tools/dashboard/PSWUpdateRun.ps1' '$R/installer/updater/PSWUpdateRun.ps1' && cmp -s '$P/tools/dashboard/PSWUpdateScreen.ps1' '$R/installer/updater/PSWUpdateScreen.ps1' && grep -q 'tools/dashboard/PSWUpdateRun.ps1' '$P/manifest.json' && grep -q 'tools/dashboard/PSWUpdateScreen.ps1' '$P/manifest.json'"
chk "PSWSetup registers task PSWloader Update (kept while running)" "grep -q \"n = 'PSWloader Update'\" '$E/PSWSetup.ps1' && grep -q 'is running - kept as it is' '$E/PSWSetup.ps1'"
chk "Dashboard update flow + event bridge + update check" "grep -q 'PswDashEvents.Watch' '$P/tools/dashboard/PSWDashboard.ps1' && grep -q 'Start-UpdInstall' '$P/tools/dashboard/PSWDashboard.ps1' && grep -q 'opened the Dashboard on Updates' '$U/engine/PSWUpdateCheck.ps1'"
for d in "$P" "$U/payload"; do
  chk "Dashboard CuUnlock switch + PowerApply in ${d#$(dirname "$S")/}" "grep -q 'x:Name=\"CuUnlock\"' '$d/tools/dashboard/PSWDashboard.ps1' && grep -q 'cuUnlock' '$d/tools/dashboard/PSWPowerApply.ps1'"
done
chk "What's new permanently disabled (v1.17)" "grep -q '\\\$showNews = \\\$false' '$P/scripts/psw-welcome.ps1'"
chk "H.264 MFT COM + MediaFoundation registration (no broken regsvr32; self-heal + 1-click Fix-Pcvr)" "! grep -q 'regsvr32.*mft' '$E/PSWSetup.ps1' '$U/engine/PSWUpdate.ps1' && grep -q 'Bc250BuildMftRegistration' '$E/PSWSetup.ps1' && grep -q 'Bc250BuildMftRegistration' '$U/engine/PSWUpdate.ps1' && grep -q 'Bc250BuildMftRegistration' '$P/tools/selfcheck/PSWWatch.ps1' && grep -q 'A32438F0-0D79-4CA9-A5BF-9F3C80837253' '$P/tools/selfcheck/PSWSelfCheck.ps1' && grep -q 'Fix-Pcvr' '$P/tools/dashboard/PSWFix.ps1'"
chk "WinPE PS5 Pro USB3 SSD stall fixes (adapter/PnP USB detection, BOT+port cycle, installer UASP->BOT switchstick, detached RAM reboot, PCIe ASPM/USB suspend off, pswcks lock-free package CKS)" "grep -q 'DisableSelectiveSuspend' '$S/PSW/psw-drivers.cmd' && grep -q 'ee12f906-d277-404b-b6da-e5fa1a576df5' '$S/PSW/psw-drivers.cmd' && grep -q 'spawnreboot' '$S/PSW/psw-drivers.cmd' && grep -q 'switchstick' '$S/PSW/psw-drivers.cmd' && strings -e l '$S/PSW/pswsvc.exe' | grep -q 'Windows Setup file copy active' && strings -e l '$S/PSW/pswsvc.exe' | grep -q 'switchstick' && strings -e l '$S/PSW/pswsvc.exe' | grep -q 'spawnreboot' && strings -e l '$S/PSW/pswcks.exe' | grep -q 'Microsoft-Windows-\*Edition~' && strings '$S/PSW/pswcks.exe' | grep -q 'WM_QUERYENDSESSION'"
chk "UEFI pre-ExitBootServices bootloop safeguard + macOS AppleDouble .cip cleanup" "grep -aq 'pre-ExitBootServices bootloader reset' '$S/PSW/pswloader-upl.bin' && grep -aq 'safe compatibility fallback' '$S/PSW/pswloader-upl.bin' && grep -aq 'macOS AppleDouble junk' '$S/PSW/pswloader-upl.bin' && grep -aq 'parked CKS policy' '$S/PSW/pswloader-upl.bin'"
chk "TPM 2.0 ACPI _DSM PPI (3dddfaa6-361b-4eb4-a424-8d10089d1653) in Ps5Tpm2.asl & UPL" "grep -q '3dddfaa6-361b-4eb4-a424-8d10089d1653' '$R/v1.3-beta/firmware/Ps5Tpm2AcpiDxe/Ps5Tpm2.asl' && python3 -c 'import pathlib,sys; b=pathlib.Path(sys.argv[1]).read_bytes(); sys.exit(0 if bytes.fromhex(\"a6fadd3d1b36b44ea4248d10089d1653\") in b else 1)' '$S/PSW/pswloader-upl.bin'"
chk "PSWUpdater.c uses case-insensitive towlower in nat_wcscmp" "grep -q 'towlower' '$R/installer/updater/PSWUpdater.c'"
chk "SMBIOS Type 11 PSW_BOOT=elf:/esp: marker in ps5-cpu-name.h & UPL" "grep -aq 'PSW_BOOT=elf:' '$S/PSW/pswloader-upl.bin' && grep -aq 'PSW_BOOT=esp:' '$S/PSW/pswloader-upl.bin'"
chk "Dashboard Updates page has prominent UpdElfWarn banner + elfRequiredRev metadata" "grep -q 'UpdElfWarn' '$P/tools/dashboard/PSWDashboard.ps1' && grep -q 'elfRequiredRev' '$P/version.json' && grep -q 'elfRequiredRev' '$U/payload/version.json'"
chk "WinPE minimal Dashboard, port/speed probe, supportzip, language handoff & PS5 specialize UsbMsi" "grep -q 'probedrives' '$S/PSW/psw-drivers.cmd' && grep -q 'winpe-telemetry.json' '$S/PSW/psw-install.cmd' && strings -e l '$S/PSW/pswsvc.exe' | grep -q 'supportzip' && strings -e l '$S/PSW/pswsvc.exe' | grep -q 'winpe-telemetry.json' && strings -e l '$S/PSW/pswui.exe' | grep -q 'Choose your language' && strings -e l '$S/PSW/pswui.exe' | grep -q 'Create Support ZIP' && grep -q 'DEV_13\[DE\]\[DE\]' '$S/sources/\$OEM\$/\$\$/Setup/Scripts/psw-specialize.ps1' && grep -q 'InstallTelemetry' '$P/tools/dashboard/PSWDashboard.ps1'"
chk "Centralized PSWLOGS layout (clean root + clean PSW/, 65568B firmware slots + UPL/ELF paths)" "[ ! -e '$S/PS5UEFI.LOG' ] && [ ! -e '$S/PS5WARM.LOG' ] && [ ! -e '$S/PS5RESCU.LOG' ] && [ ! -e '$S/pswloader.txt' ] && [ -z \"\$(find '$S/PSW' \( -name '*.log' -o -name 'logs' \) 2>/dev/null)\" ] && [ -f '$S/PSWLOGS/pswloader.txt' ] && [ -f '$S/PSWLOGS/README.txt' ] && [ \"\$(stat -c%s '$S/PSWLOGS/firmware/PS5UEFI.LOG')\" -eq 65568 ] && [ \"\$(stat -c%s '$S/PSWLOGS/firmware/PS5WARM.LOG')\" -eq 65568 ] && [ \"\$(stat -c%s '$S/PSWLOGS/firmware/PS5RESCU.LOG')\" -eq 65568 ] && strings -e l '$S/PSW/pswloader-upl.bin' | grep -q 'PSWLOGS' && (strings '$ELF' 2>/dev/null | grep -q 'PSWLOGS/pswloader.txt' || grep -aq 'PSWLOGS/pswloader.txt' '$S/PSW/pswloader-kernel.bin' 2>/dev/null)"
chk "Generic browser GPU acceleration (Edge/Chrome/Brave/Firefox/Opera/WebView2 unblocked + UserGpuPreferences)" "! grep -q \"'--disable-gpu --disable-gpu-compositing'\" '$E/PSWSetup.ps1' && ! grep -q \"'--disable-gpu --disable-gpu-compositing'\" '$U/engine/PSWUpdate.ps1' && grep -q 'HardwareAccelerationModeEnabled' '$E/PSWSetup.ps1' && grep -q 'UserGpuPreferences' '$E/PSWSetup.ps1' && grep -q 'UserGpuPreferences' '$U/engine/PSWUpdate.ps1' && grep -q 'UserGpuPreferences' '$P/scripts/ps5-postboot.ps1'"
chk "Mandatory NAGi stable upstream & clean-room patch gate wired in release-versions.sh + build-release.sh + BUILD-PFLICHTEN.md" "grep -q 'SPEC_NAGI_UPSTREAM_TAG' '$R/v1.3-beta/release-versions.sh' && ([ ! -f '$R/v1.3-beta/installer/build-release.sh' ] || (grep -q 'check-upstream.sh' '$R/v1.3-beta/installer/build-release.sh' && grep -q 'verify-clean.sh' '$R/v1.3-beta/installer/build-release.sh')) && ([ ! -f '$R/v1.3-beta/BUILD-PFLICHTEN.md' ] || [ -s '$R/v1.3-beta/BUILD-PFLICHTEN.md' ])"
chk "Hibernation & Fast Startup disabled via [IO.File]::Exists + HiberbootEnabled=0 (Setup, Updater, PostBoot, Fix)" "! grep -q 'Test-Path.*hiberfil\\.sys' '$E/PSWSetup.ps1' '$P/tools/dashboard/PSWFix.ps1' && grep -q 'HiberbootEnabled' '$E/PSWSetup.ps1' && grep -q 'HiberbootEnabled' '$U/engine/PSWUpdate.ps1' && grep -q 'HiberbootEnabled' '$P/scripts/ps5-postboot.ps1' && grep -q 'HiberbootEnabled' '$P/tools/dashboard/PSWFix.ps1'"
chk "Dashboard cleanup (single VRAM in Graphics, collapsible GfxAdvToggle, ProGpuRow Viola, 0 i18n key collisions)" "! grep -q 'PageVram' '$P/tools/dashboard/PSWDashboard.ps1' && ! grep -q 'GfxOpenVram' '$P/tools/dashboard/PSWDashboard.ps1' && grep -q 'GfxAdvToggle' '$P/tools/dashboard/PSWDashboard.ps1' && grep -q 'ProGpuRow' '$P/tools/dashboard/PSWDashboard.ps1' && grep -q 'viola:' '$P/scripts/ps5-postboot.ps1' && python3 -c 'import json,sys,pathlib; from collections import defaultdict
for f in sorted(pathlib.Path(sys.argv[1]).glob(\"*.json\")):
  d=json.loads(f.read_text(encoding=\"utf-8-sig\")); c=defaultdict(list)
  [c[k.lower()].append(k) for k in d]
  dups=[v for v in c.values() if len(v)>1]
  if dups: raise SystemExit(f\"{f.name}: {dups}\")' '$P/tools/dashboard/lang'"
chk "v1.4-beta-r4 WinPE & Stage-2 fixes (RAM-staged psw-drivers, early --bot-only + pre-filterwim/nvmeinit BOT xhcimsi, 9-MSI port-reset deferral, ps5nvmsi 0.9.5 System Bus Extender ClampOnly 1022:13DE/13DD + START log + D3-shutdown disarm, CKS hive race + Stage-2 watchdog stage2-cks-try.flag, UEFI USB wait & generic bus 0x40 NVMe handover, Ps5ResetSystemLib r6.2.36 warm hardening, offline Stage-2 USB filter + specialize cleanup)" "grep -Fq 'X:\\PSW\\psw-drivers.cmd' '$S/autounattend.xml' && grep -Fq 'set \"SRC=%~1\"' '$S/PSW/psw-drivers.cmd' && awk '!/^[[:space:]]*rem[[:space:]]/ && /PSWSVC.*xhcimsi.*--bot-only/{xb=NR; xc++; next} !/^[[:space:]]*rem[[:space:]]/ && /PSWSVC.*checkts/{c=NR} !/^[[:space:]]*rem[[:space:]]/ && /PSWSVC.*usbcycle/{u=NR} !/^[[:space:]]*rem[[:space:]]/ && /PSWSVC.*xhcimsi/{x=NR; xc++} !/^[[:space:]]*rem[[:space:]]/ && /PSWSVC.*filterwim/{fw=NR} !/^[[:space:]]*rem[[:space:]]/ && /PSWSVC.*nvmeinit/{nv=NR} /sysinfo/{s=NR} /echo N/{n=NR} END{exit !(xb && c && u && x && fw && nv && xc==2 && xb<c && c<u && u<x && x<fw && x<nv && s && n && n>s)}' '$S/PSW/psw-drivers.cmd' && strings -e l '$S/PSW/pswsvc.exe' | grep -q 'bot-only' && strings -e l '$S/PSW/pswsvc.exe' | grep -q 'deferring port reset to xhcimsi' && strings -e l '$S/PSW/pswsvc.exe' | grep -q 'disableable=%d storage=%d uasp=%d' && strings -e l '$S/PSW/pswsvc.exe' | grep -q 'DRIVER_PNP_WATCHDOG' && strings -e l '$S/PSW/pswsvc.exe' | grep -q 'Stage 2 1-MSI CPU0 clamp' && strings -e l '$S/PSW/pswsvc.exe' | grep -q 'DisableSelectiveSuspend' && strings -e l '$S/PSW/pswsvc.exe' | grep -q 'synchronous pswcks' && strings -e l '$S/PSW/pswsvc.exe' | grep -q 'ensure_enabled' && strings -e l '$S/PSW/pswsvc.exe' | grep -q 'psw-reboot.log' && strings -e l '$S/PSW/pswsvc.exe' | grep -q 'SetupHost.exe' && strings '$S/PSW/pswcks.exe' | grep -q 'staged OS CKS policy' && strings '$S/PSW/drivers/ps5nvmsi/ps5nvmsi.sys' | grep -q 'ClampOnly START' && strings '$S/PSW/drivers/ps5nvmsi/ps5nvmsi.sys' | grep -q 'v${SPEC_PS5NVMSI_VER%.*}' && strings '$S/PSW/drivers/ps5nvmsi/ps5nvmsi.sys' | grep -q 'D3-shutdown' && strings -e l '$S/PSW/drivers/ps5nvmsi/ps5nvmsi.sys' | grep -q 'DEV_13DE' && strings -e l '$S/PSW/pswloader-upl.bin' | grep -q 'stage2-cks-try.flag' && grep -Fq 'stage2-cks-try.flag' '$S/sources/\$OEM\$/\$\$/Setup/Scripts/psw-specialize.ps1' && ([ ! -f '$R/v1.3-beta/firmware/build-v1.3-uefi.sh' ] || grep -Fq 'Selected==UsbInstaller' '$R/v1.3-beta/firmware/build-v1.3-uefi.sh') && ! grep -q '0x0403u' '$R/firmware/Ps5PlatformPkg/Library/Ps5ResetSystemLib/Ps5ResetSystemLib.c' && grep -Fq 'skip FLR on proxy NIC' '$R/firmware/Ps5PlatformPkg/Library/Ps5ResetSystemLib/Ps5ResetSystemLib.c' && grep -Fq 'testb \$3, 4(%r10,%rsi)' '$R/firmware/Ps5PlatformPkg/Library/Ps5ResetSystemLib/Ps5ResetSystemLib.c' && grep -Fq 'test %r12d, %r12d' '$R/firmware/Ps5PlatformPkg/Library/Ps5ResetSystemLib/Ps5ResetSystemLib.c' && grep -q '{36fc9e60-c465-11cf-8056-444553540000}' '$S/sources/\$OEM\$/\$\$/Setup/Scripts/psw-specialize.ps1' && grep -q 'WM_QUERYENDSESSION' '$R/installer/pswui/pswui.c'"
chk "v1.4-beta-r4 Pro Viola KMD, ps5btx $PS5BTX_VER, HDMI selfcheck & UEFI r6.2.39 dual-boot ESP / r6.2.38 Pro WinPE 1-CPU MADT clamp / USB3 / diag fixes" "pe_file_version '$P/drivers/bc250kmd/bc250kmd.sys' '$KV' && python3 -c 'import pathlib,sys; b=pathlib.Path(sys.argv[1]).read_bytes(); sys.exit(0 if b\"\\xc0\\x98\\x00\\x00\" in b and b\"\\x7c\\x30\\x03\\x00\" in b else 1)' '$P/drivers/bc250kmd/bc250kmd.sys' && grep -q 'gpuDev.Status -ne' '$P/tools/selfcheck/PSWSelfCheck.ps1' && strings '$P/drivers/ps5btx/ps5btx.sys' | grep -q 'v0.10.' && strings '$P/drivers/ps5btx/ps5btx.sys' | grep -q 'no calibration measurement (using default trim)' && strings '$P/drivers/ps5btx/ps5btx.sys' | grep -q 'connv3 subsys reset' && grep -q 'Test-BtDeviceWindowsPaired' '$P/scripts/PSWBluetoothSync.ps1' && grep -q 'm_submissionQueueReady' '/root/nagi-ps5-patches/patches/umd/dxvk/0001-'*.patch && strings '$S/PSW/pswloader-upl.bin' | grep -q 'binding USB disks before cycle check' && strings '$S/PSW/pswloader-upl.bin' | grep -q 'clock counter gated' && strings '$S/PSW/pswloader-upl.bin' | grep -q 'PS5 Pro WinPE MADT clamp' && strings '$S/PSW/pswloader-upl.bin' | grep -q 'bootx64=1 ms=' && python3 -c 'import pathlib,re,sys; s=pathlib.Path(sys.argv[1]).read_text(); m=re.search(r\"Ps5VolumeBootFile.*?\n}\", s, re.S); sys.exit(0 if m and \"InternalHasMs\" in s and m.group(0).find(\"mWindowsPathMs\") < m.group(0).find(\"mWindowsPath,\") else 1)' '$R/firmware/Ps5BootWindows.c' && grep -Fq 'SQ_CpuCoreCount=8' '$S/autounattend.xml' && grep -Fq 'HwReqChkVars' '$S/PSW/psw-drivers.cmd' && grep -Fq '^(non-N^)' '$S/PSW/psw-drivers.cmd' && python3 -c '
import pathlib, re, sys
for p in pathlib.Path(sys.argv[1]).glob(\"*.cmd\"):
    d = 0
    for line in p.read_text(errors=\"replace\").splitlines():
        s = line.strip()
        if not s or s.lower() == \"rem\" or s.lower().startswith((\"rem \", \"::\")): continue
        i = 0; bal = 0; in_echo = False
        while i < len(line):
            if line[i] == \"^\" and i + 1 < len(line): i += 2; continue
            if not in_echo and re.match(r\"echo\\b\", line[i:], re.I) and (i == 0 or line[i-1] in \" \\t(&|\"):
                in_echo = True; i += 4; continue
            if in_echo:
                if line[i] in \"&|>\": in_echo = False
                elif line[i] == \")\":
                    if bal > 0: bal -= 1
                    elif d > 0:
                        rest = line[i+1:].strip()
                        if rest and not rest.startswith((\">\", \"&\", \"|\", \"2>\")) and rest[:4].lower() != \"else\": sys.exit(1)
                        d -= 1
                    in_echo = False
            else:
                if line[i] == \"(\": bal += 1
                elif line[i] == \")\":
                    if bal > 0: bal -= 1
                    elif d > 0: d -= 1
            i += 1
        d += bal
' '$S/PSW' && strings -e l '$S/PSW/pswsvc.exe' | grep -q 'IoTEnterpriseS' && strings '$S/PSW/pswsvc.exe' | grep -q 'WIMDeleteImage' && grep -q 'GetTextMetricsW' '$R/installer/pswui/pswui.c'"
chk "Dashboard Discord banner/QR modal under Support (stick + updater)" "grep -q 'SideDiscord' '$P/tools/dashboard/PSWDashboard.ps1' && grep -q 'SupportDiscord' '$P/tools/dashboard/PSWDashboard.ps1' && grep -q 'Show-DiscordDialog' '$P/tools/dashboard/PSWDashboard.ps1' && grep -q 'https://discord.gg/ZjMVUx9AzB' '$P/tools/dashboard/PSWDashboard.ps1' && grep -q 'SideDiscord' '$U/payload/tools/dashboard/PSWDashboard.ps1' && grep -q 'SupportDiscord' '$U/payload/tools/dashboard/PSWDashboard.ps1'"
chk "v1.4-beta-r5 FRL cleanup (ps5pwr $PWRV), KMD Ps5HpReject auto-pick, ps5m2flt 1.2.6.0 DELETE_LAYOUT, Chassis C & 60fd87f8 diagnostics" "pe_file_version '$P/drivers/bc250kmd/bc250kmd.sys' '$KV' && grep -q 'Ps5HpReject(Device, pick.ModeId)' /root/nagi-ps5-patches/patches/kmd/0003-*.patch && grep -q 'DriverVer.*,$PWRV' '$P/drivers/ps5pwr/ps5pwr.inf' && strings '$P/drivers/ps5pwr/ps5pwr.sys' | grep -q 'S5 FLAVA3 FRL cleanup result' && grep -q 'DriverVer.*,1.2.6.0' '$S/PSW/drivers/ps5m2flt/ps5m2flt.inf' && grep -q 'DriverVer.*,1.2.6.0' '$P/drivers/ps5m2flt/ps5m2flt.inf' && same_unsigned '$S/PSW/drivers/ps5m2flt/ps5m2flt.sys' '$R/drivers/ps5m2flt/out/ps5m2flt.sys' && grep -q '0x0007C100' '$R/drivers/ps5m2flt/ps5m2flt.c' && grep -q 'C-Eiger/Denali' '$P/tools/selfcheck/PSWSelfCheck.ps1' && grep -q '60fd87f8-4593-44a0-91b0-2e0da022f248' '$P/tools/selfcheck/PSWSelfCheck.ps1' && grep -q '60fd87f8-4593-44a0-91b0-2e0da022f248' '$P/tools/dashboard/PSWDashboard.ps1' && grep -q 'EndpointSecurityEnforced' '$P/scripts/ps5-postboot.ps1'"
chk "v1.4-beta-r6 PS5 Pro Stage-2 1-CPU MADT clamp (stage2-done.flag), ps5nvmsi 0.9.6.0 single-MSI-X clamp, nvmewatch log mirror & Live UEFI Wait Boot Screen" "strings -e l '$S/PSW/pswloader-upl.bin' | grep -q 'stage2-done.flag' && strings -e l '$S/PSW/pswcks.exe' | grep -q 'stage2-done.flag' && grep -Fq 'stage2-done.flag' '$S/sources/\$OEM\$/\$\$/Setup/Scripts/psw-specialize.ps1' && grep -Fq 'stage2-done.flag' '$P/scripts/ps5-postboot.ps1' && strings -e l '$S/PSW/pswloader-upl.bin' | grep -q 'Initializing USB drive' && strings -e l '$S/PSW/pswloader-upl.bin' | grep -q 'USB-Laufwerk wird initialisiert' && strings '$S/PSW/drivers/ps5nvmsi/ps5nvmsi.sys' | grep -q 'v${SPEC_PS5NVMSI_VER%.*}' && grep -q 'DriverVer.*,$SPEC_PS5NVMSI_VER' '$S/PSW/drivers/ps5nvmsi/ps5nvmsi.inf' && grep -q 'KeptOneMsg' '$R/drivers/ps5nvmsi/ps5nvmsi.c' && grep -q 'mirror_to_rundir(stick_drive' '$R/installer/pswsvc/'*.c"
chk "v1.4-beta-r7 Live PS5 Pro Audit fixes (InStage2 CKS flag guard, SecureBootOrCompat preflight, psw-setupcomplete clean syntax + stage2-done safeguard, PSWSelfCheck anonymizer SYSTEM guard, ps5-diag fallback ESP, winpe-telemetry reload)" "([ ! -f '$R/v1.3-beta/firmware/build-v1.3-uefi.sh' ] || grep -Fq 'BOOLEAN InStage2 = Installing && !Ps5VolHasPath' '$R/v1.3-beta/firmware/build-v1.3-uefi.sh') && grep -Fq 'SecureBootOrCompat' '$E/PSWSetup.ps1' && grep -Fq 'SecureBootOrCompat' '$U/setup/engine/PSWSetup.ps1' && ! grep -Fq 'PSWSetup # Mirror' '$S/sources/\$OEM\$/\$\$/Setup/Scripts/psw-setupcomplete.ps1' && grep -Fq 'stage2-done.flag' '$S/sources/\$OEM\$/\$\$/Setup/Scripts/psw-setupcomplete.ps1' && grep -Fq 'localservice' '$P/tools/selfcheck/PSWSelfCheck.ps1' && grep -Fq 'mPs5ConfigEsp?mPs5ConfigEsp:mPs5BootSelected' '$R/firmware/ps5-diag-uefi.h' && grep -Fq 'reload_diag_files()' '$R/installer/pswui/pswui_data.h'"
chk "v1.4-beta-r7 Keyboard-only setup & WinPE CJK fallback (pswui force_foreground/focus_windows_setup/Alt+P/GetGlyphIndicesW, psw-welcome/firstlogin keyboard focus)" "grep -Fq 'force_foreground' '$R/installer/pswui/pswui.c' && grep -Fq 'AttachThreadInput' '$R/installer/pswui/pswui.c' && grep -Fq 'focus_windows_setup' '$R/installer/pswui/pswui.c' && grep -Fq 'RegisterHotKey' '$R/installer/pswui/pswui.c' && grep -Fq 'VK_TAB' '$R/installer/pswui/pswui.c' && grep -Fq 'GetGlyphIndicesW' '$R/installer/pswui/pswui.c' && grep -Fq 'gHasCjkGlyphs' '$R/installer/pswui/pswui_i18n.h' && grep -Fq 'STR_LANG_KEYS' '$R/installer/pswui/pswui_i18n.h' && grep -Fq 'IsDefault=\"True\"' '$P/scripts/psw-welcome.ps1' && grep -Fq 'Focus-PswWindow' '$P/scripts/psw-welcome.ps1' && grep -Fq 'Keyboard]::Focus' '$S/sources/\$OEM\$/\$\$/Setup/Scripts/psw-firstlogin-status.ps1'"
chk "v1.4-beta-r7 Updater recovery & Stage-2 ESP cleanup (PSWSetup\\payload\\version.json fallback, stale installing.flag removal)" "grep -Fq 'PSWSetup\payload\version.json' '$U/engine/PSWUpdate.ps1' && grep -Fq 'installing.flag' '$U/engine/PSWUpdate.ps1'"
chk "v1.4-beta-r7 KMD $KV PS5 Pro Viola CLK4_CLK2_CURRENT_CNT + Stage-5 WGP/CU16 + RLC-SMU handshake fixes (patches 0007-0009)" "pe_file_version '$P/drivers/bc250kmd/bc250kmd.sys' '$KV' && grep -Fq 'Values[TimingReference] == 0' /root/nagi-ps5-patches/patches/kmd/0007-*.patch && grep -Fq 'BC250_GFX_STAGE_RLC' /root/nagi-ps5-patches/patches/kmd/0008-*.patch && grep -Fq 'max_cu_per_sh = 16' /root/nagi-ps5-patches/patches/kmd/0008-*.patch && grep -Fq 'Adev->ps5_viola_fw' /root/nagi-ps5-patches/patches/kmd/0009-*.patch"
chk "v1.4-beta-r8 GameOS-quiet 80 C EMC backup/UEFI table (#94, ps5pwr $PWRV), unified Default/Custom fan curve & Viola SMU wake/unpoison guard" "grep -q 'DriverVer.*,$PWRV' '$P/drivers/ps5pwr/ps5pwr.inf' && grep -Fq 'g_viola_fw_ready' '$R/drivers/ps5pwr/ps5pwr.c' && grep -Fq 'ps5_smu_wake_if_zero' '$R/drivers/ps5pwr/ps5pwr.c' && grep -Fq '{ 0, 80u * 256u }' '$R/firmware/ps5-fan-quiet.h' && grep -Fq '{ 0, 80 * 256 }' '$R/drivers/ps5pwr/ps5pwr-fancurve.c' && grep -Fq 'return 80u;' '$R/firmware/ps5-fan.h' && grep -Fq 'x:Name=\"FanDefault\"' '$P/tools/dashboard/PSWDashboard.ps1' && grep -Fq 'x:Name=\"FanCustom\"' '$P/tools/dashboard/PSWDashboard.ps1' && ! grep -qE 'FanSilent|FanBalanced|FanPerf' '$P/tools/dashboard/PSWDashboard.ps1'"
chk "v1.4-PRE1 Named multi-profile fan system (UEFI+Reboot+Windows), ps5pwr $PWRV, ELF $RELEASE_DATE, & v1.3+ updater migration" "grep -Fq 'FanProfileBar' '$P/tools/dashboard/PSWDashboard.ps1' && grep -Fq 'Open-FanProfileModal' '$P/tools/dashboard/PSWDashboard.ps1' && grep -Fq 'Get-FanBackupParams' '$P/tools/dashboard/PSWPowerApply.ps1' && grep -Fq 'FanBackupTargetC' '$P/tools/dashboard/PSWPowerApply.ps1' && grep -Fq 'fantarget' '$R/firmware/ps5-settings.h' && grep -Fq 'fantarget' '$P/scripts/ps5-thermal-manager.ps1' && grep -Fq 'fantarget' '$U/payload/tools/thermal/ps5-thermal-manager.ps1' && grep -Fq 'ps5_fc_prepare_backup_ex' '$R/drivers/ps5pwr/ps5pwr-fancurve.c' && grep -Fq 'FanBackupTargetC' '$U/engine/PSWUpdate.ps1' && grep -aq '$RELEASE_DATE' '$ELF'"
chk "v1.4-PRE1 Stage-2 CKS boot-lock fix, WinPE fallback modal & clean UI, 40-CU+VRAM fix, explicit FanApply, first-boot DPI, fast startup telemetry, Debloat + Windows Tweaks, smooth splines, Scan now & NVMe bench" "([ ! -f '$R/v1.3-beta/firmware/build-v1.3-uefi.sh' ] || grep -Fq 'Ps5IsSameHandledEsp' '$R/v1.3-beta/firmware/build-v1.3-uefi.sh') && strings '$S/PSW/pswloader-upl.bin' | grep -q 'CKS already armed this boot' && grep -Fq 'checkcks' '$S/PSW/psw-drivers.cmd' && strings -e l '$S/PSW/pswsvc.exe' | grep -q 'checkcks' && strings -e l '$S/PSW/pswsvc.exe' | grep -q 'cks-fallback.txt' && strings -e l '$S/PSW/pswsvc.exe' | grep -q 'shutdown' && grep -Fq 'paint_compat_warning' '$R/installer/pswui/pswui.c' && grep -Fq 'STR_COMPAT_HEAD' '$R/installer/pswui/pswui_i18n.h' && strings -e l '$S/PSW/pswui.exe' | grep -q 'Continue with Fallback' && grep -Fq 'FanApply' '$P/tools/dashboard/PSWDashboard.ps1' && grep -Fq 'Initialize-Ps5DisplayScaling' '$S/sources/\$OEM\$/\$\$/Setup/Scripts/psw-firstlogin-status.ps1' && grep -Fq 'CuModeConfirmed' '$P/tools/dashboard/PSWPowerApply.ps1' && grep -Fq 'max_safe_msi' '$R/installer/pswsvc/'*.c && ! grep -Fq \"Delay = 'PT120S'\" '$E/PSWSetup.ps1' && ! grep -Fq \"Delay = 'PT120S'\" '$U/engine/PSWUpdate.ps1' && grep -Fq 'ManagerFastStart' '$E/PSWSetup.ps1' && grep -Fq 'PT5S' '$E/PSWSetup.ps1' && grep -Fq 'PT5S' '$U/engine/PSWUpdate.ps1' && grep -Fq 'OperationAPI' '$E/PSWSetup.ps1' && grep -Fq 'OperationAPI' '$U/engine/PSWUpdate.ps1' && grep -Fq 'EnableSuperfetch' '$E/PSWSetup.ps1' && grep -Fq 'EnableSuperfetch' '$U/engine/PSWUpdate.ps1' && grep -Fq 'EnableSuperfetch' '$P/scripts/ps5-postboot.ps1' && grep -Fq 'ViolaFirmware' '$P/scripts/ps5-thermal-manager.ps1' && grep -Fq 'SPEC_ELF_REQUIRED_REV' '$R/v1.3-beta/release-versions.sh' && grep -Fq 'ConfirmedElfRev' '$P/tools/dashboard/PSWDashboard.ps1' && grep -Fq 'ConfirmedElfRev' '$P/scripts/ps5-postboot.ps1' && grep -Fq 'ConfirmedElfRev' '$U/engine/PSWUpdate.ps1' && grep -Fq 'g_br_high' '$R/drivers/ps5pwr/ps5pwr.c' && grep -Fq '12a0ab44-fe28-4fa9-b3bd-4b64f44960a6' '$E/PSWSetup.ps1' && grep -Fq '12a0ab44-fe28-4fa9-b3bd-4b64f44960a6' '$U/engine/PSWUpdate.ps1' && grep -Fq 'New-HistSeries' '$P/tools/dashboard/PSWDashboard.ps1' && grep -Fq 'All time' '$P/tools/dashboard/PSWDashboard.ps1' && grep -Fq 'DisableAIDataAnalysis' '$E/PSWSetup.ps1' && grep -Fq 'EdgeShoppingAssistantEnabled' '$U/engine/PSWUpdate.ps1' && grep -Fq 'ToolsTweaks' '$P/tools/dashboard/PSWDashboard.ps1' && grep -Fq 'GlobalSpanBar' '$P/tools/dashboard/PSWDashboard.ps1' && grep -Fq 'OverviewScanBtn' '$P/tools/dashboard/PSWDashboard.ps1' && grep -Fq 'OverviewScanProg' '$P/tools/dashboard/PSWDashboard.ps1' && grep -Fq 'BezierTo' '$P/tools/dashboard/PSWDashboard.ps1' && grep -Fq 'WritePeakMedMBs' '$P/tools/selfcheck/PSWSelfCheck.ps1'"
chk "v1.4-PRE1.1 KMD $KV Ps5RealModes + Viola RLC handshake stop (0011) + DefaultsV2 EnableDisplayModes=2, ps5pwr $PWRV hotplug pick_new grace + Viola SMU guard, Setup Power-before-Gpu, SelfCheck ps5 skipAnon, & no forced transparency/1080p strings" "pe_file_version '$P/drivers/bc250kmd/bc250kmd.sys' '$KV' && grep -Fq 'ConnectorStartInherited(Device)' /root/nagi-ps5-patches/patches/kmd/0010-*.patch && grep -Fq 'bc250_rlc_smu_handshake_cntl(adev, false)' /root/nagi-ps5-patches/patches/kmd/0011-*.patch && grep -q 'EnableDisplayModes,0x00010001,2' '$P/drivers/bc250kmd/ps5gpu.inf' && grep -q 'DriverVer.*,$PWRV' '$P/drivers/ps5pwr/ps5pwr.inf' && grep -Fq 'hp->mode == PS5_HP_PICK && hp->pick_new' '$R/drivers/ps5pwr/ps5pwr-hotplug.c' && grep -Fq 'if (g_is_viola && !g_viola_fw_ready)' '$R/drivers/ps5pwr/ps5pwr.c' && [ \$(grep -n 'Comp\.Power =' '$E/PSWSetup.ps1' | head -n1 | cut -d: -f1) -lt \$(grep -n 'Comp\.Gpu =' '$E/PSWSetup.ps1' | head -n1 | cut -d: -f1) ] && grep -Fq \"'ps5'\" '$P/tools/selfcheck/PSWSelfCheck.ps1' && ! grep -Fq 'Name EnableTransparency -Value 0' '$U/engine/PSWUpdate.ps1' && ! grep -Fq 'Name EnableTransparency -Value 0' '$E/PSWSetup.ps1' && ! grep -Fq '(1920x1080@60)' '$P/tools/selfcheck/PSWSelfCheck.ps1' && ! grep -Fq '(1920x1080@60)' '$P/tools/dashboard/PSWFix.ps1'"
chk "v1.4-PRE1.2 KMD $KV split-pipe Pipe 3 format/flip mirror (0012) + UMD DENY_L0_DEMOTION / linear fallback / generic VRS Tier 2 (DX12 12_2)" "pe_file_version '$P/drivers/bc250kmd/bc250kmd.sys' '$KV' && grep -Fq 'mmCNVC_CFG3_CNVC_SURFACE_PIXEL_FORMAT' /root/nagi-ps5-patches/patches/kmd/0012-*.patch && grep -Fq 'mmHUBP3_DCSURF_SURFACE_CONFIG' /root/nagi-ps5-patches/patches/kmd/0012-*.patch && grep -Fq 'D3D12DDI_HEAP_FLAG_0041_DENY_L0_DEMOTION' /root/nagi-ps5-patches/patches/umd/amdgpu-wddm/0001-*.patch && grep -Fq 'Generic fallback for GPUs without hardware VK_KHR_fragment_shading_rate' /root/nagi-ps5-patches/patches/umd/vkd3d-proton/0001-*.patch && strings -a '$P/drivers/bc250kmd/d3d12/amdgpu_wddm_d3d12.dll' | grep -q 'falling back to tiled allocation' && strings -a '$P/drivers/bc250kmd/wow64/d3d12/amdgpu_wddm_d3d1232.dll' | grep -q 'falling back to tiled allocation' && same_unsigned '$U/payload/drivers/bc250kmd/d3d12/amdgpu_wddm_d3d12.dll' '$P/drivers/bc250kmd/d3d12/amdgpu_wddm_d3d12.dll' && same_unsigned '$U/payload/drivers/bc250kmd/d3d12/amdgpu_wddm_vkd3d.dll' '$P/drivers/bc250kmd/d3d12/amdgpu_wddm_vkd3d.dll' && same_unsigned '$U/payload/drivers/bc250kmd/wow64/d3d12/amdgpu_wddm_d3d1232.dll' '$P/drivers/bc250kmd/wow64/d3d12/amdgpu_wddm_d3d1232.dll' && same_unsigned '$U/payload/drivers/bc250kmd/wow64/d3d12/amdgpu_wddm_vkd3d32.dll' '$P/drivers/bc250kmd/wow64/d3d12/amdgpu_wddm_vkd3d32.dll'"
chk "v1.4-PRE1.2 KMD $KV Viola DCN 2.01 caps (0015) + ps5btx deferred link-key reply (#130/#132)" "grep -Fq 'case 0x13DAu: case 0x13DCu:' /root/nagi-ps5-patches/patches/kmd/0015-*.patch && grep -Fq 'FlushPendingLkReply' '$R/drivers/ps5btx/ps5btx.c' && grep -q 'DriverVer.*,$PS5BTX_VER' '$P/drivers/ps5btx/ps5btx.inf'"
chk "v1.4-PRE1.2 DXVK Pass 6 age-gated non-stalling budget, PSWOverlay.exe (signed, OS-only, above VRAM), idle-paused LiveTimer, multi-partition Storage & single-line Specs" "grep -Fq 'currentUseTimeMs' /root/nagi-ps5-patches/patches/umd/dxvk/0001-*.patch && [ -f '$P/tools/dashboard/PSWOverlay.exe' ] && [ -f '$U/payload/tools/dashboard/PSWOverlay.exe' ] && grep -q 'tools/dashboard/PSWOverlay.exe' '$P/manifest.json' && grep -q 'PSWloader Overlay Collector' '$E/PSWSetup.ps1' && grep -q 'overlayCollector' '$P/tools/dashboard/PSWPowerApply.ps1' && ! x86_64-w64-mingw32-objdump -p '$P/tools/dashboard/PSWOverlay.exe' | grep -qiE 'libgcc|libstdc\+\+|libwinpthread' && ! grep -q 'GfxOverlay' '$P/tools/dashboard/PSWDashboard.ps1' && grep -q 'PswOverlayToggle' '$P/tools/dashboard/PSWDashboard.ps1' && [ \$(grep -n 'PswOverlayToggle' '$P/tools/dashboard/PSWDashboard.ps1' | head -n1 | cut -d: -f1) -lt \$(grep -n 'VramSlider' '$P/tools/dashboard/PSWDashboard.ps1' | head -n1 | cut -d: -f1) ] && grep -Fq 'LiveTimer.Interval.TotalSeconds -ne 5' '$P/tools/dashboard/PSWDashboard.ps1' && grep -q '{0} partitions' '$P/tools/dashboard/PSWDashboard.ps1' && grep -q \"'108', '*'\" '$P/tools/dashboard/PSWDashboard.ps1'"
chk "v1.4-PRE1.2/1.4 USB Safe BOT default + 1-MSI xHCI pinning (all PS5 1022:13ED/13EE/13DD/13DE, ps5nvmsi 0.9.7.0 ClampOnly, opt-in Native UASP)" "strings -e l '$S/PSW/drivers/ps5nvmsi/ps5nvmsi.sys' | grep -q 'DEV_13ED' && strings -e l '$S/PSW/drivers/ps5nvmsi/ps5nvmsi.sys' | grep -q 'DEV_13EE' && ! grep -q 'Ps5IsProConsole' '$R/firmware/Ps5BootWindows.c' && grep -Fq 'EnableIdlePowerManagement' '$S/PSW/psw-drivers.cmd' && grep -q 'ImagePath.*pswbot\.sys' '$S/PSW/psw-drivers.cmd' && grep -Fq 'pswbot.sys' '$U/engine/PSWUpdate.ps1' && grep -Fq 'UsbNativeUasp' '$E/PSWSetup.ps1' && grep -Fq 'UsbNativeUasp' '$U/engine/PSWUpdate.ps1' && grep -Fq 'UsbNativeUasp' '$P/tools/selfcheck/PSWWatch.ps1' && grep -Fq 'DEV_13[DE][DE]' '$E/PSWSetup.ps1'"
chk "v1.4-PRE1.2/1.4 USB LowerFilters guard + WinPE & Dashboard BOT/Native-UASP toggle (all 6 langs)" "grep -Fq '36fc9e60-c465-11cf-8056-444553540000' '$P/tools/selfcheck/PSWWatch.ps1' && python3 -c 'import pathlib,sys; b=pathlib.Path(sys.argv[1]).read_bytes(); sys.exit(0 if all(s.encode(\"utf-16le\") in b for s in (\"usbbot\",\"UsbNativeUasp\",\"UsbForceBot\")) else 1)' '$S/PSW/pswsvc.exe' && python3 -c 'import pathlib,sys; b=pathlib.Path(sys.argv[1]).read_bytes(); sys.exit(0 if \"Safe USB BOT mode (default)\".encode(\"utf-16le\") in b else 1)' '$S/PSW/pswui.exe' && grep -Fq 'usbNativeUasp' '$P/tools/dashboard/PSWPowerApply.ps1' && grep -Fq 'usbNativeUasp' '$P/tools/dashboard/PSWDashboard.ps1' && grep -Fq 'Native USB UASP mode (experimental)' '$P/tools/dashboard/PSWDashboard.ps1' && python3 -c 'import json,sys; [sys.exit(1) for p in sys.argv[1:] if \"Native USB UASP mode (experimental)\" not in json.load(open(p,encoding=\"utf-8\"))] ' '$P/tools/dashboard/lang/de.json' '$P/tools/dashboard/lang/es.json' '$P/tools/dashboard/lang/fr.json' '$P/tools/dashboard/lang/pt.json' '$P/tools/dashboard/lang/zh-CN.json'"

chk "v1.4-PRE1.3/1.5 RADV DirectMesh preset (Oberon/BC-250 enabled, Viola 13DA/13DC excluded #134), 4K@120Hz FRL hardening (#132, KMD 0018 + ps5pwr $PWRV) & ps5btx $PS5BTX_VER freed-ring null-safety" "grep -Fq 'radv_bc250_pci' /root/nagi-ps5-patches/patches/umd/mesa-amdgpu-wddm/0002-*.patch && grep -Fq 'radv_ps5_viola_pci' /root/nagi-ps5-patches/patches/umd/mesa-amdgpu-wddm/0002-*.patch && grep -Fq '0x13da' /root/nagi-ps5-patches/patches/umd/mesa-amdgpu-wddm/0002-*.patch && grep -Fq 'radv_bc250_adapter_probe' /root/nagi-ps5-patches/patches/umd/mesa-amdgpu-wddm/0002-*.patch && grep -Fq 'Ps5HpResetFrlOutput' /root/nagi-ps5-patches/patches/kmd/0018-*.patch && grep -Fq 'HangDetectorPause' /root/nagi-ps5-patches/patches/kmd/0018-*.patch && grep -Fq 'ps5_flava3_frl_program_gated' '$R/drivers/ps5pwr/ps5pwr-hotplug.c' && grep -Fq 'ps5_flava3_frl_cleanup' '$R/drivers/ps5pwr/ps5pwr.c' && same_unsigned '$U/payload/drivers/bc250kmd/d3d12/amdgpu_wddm_radv_d3d12.dll' '$P/drivers/bc250kmd/d3d12/amdgpu_wddm_radv_d3d12.dll' && same_unsigned '$U/payload/drivers/bc250kmd/wow64/d3d12/amdgpu_wddm_radv_d3d1232.dll' '$P/drivers/bc250kmd/wow64/d3d12/amdgpu_wddm_radv_d3d1232.dll' && same_pe '$P/drivers/bc250kmd/d3d12/amdgpu_wddm_radv_d3d12.dll' '$UMD/d3d12/amdgpu_wddm_radv_d3d12.dll' && same_pe '$P/drivers/bc250kmd/wow64/d3d12/amdgpu_wddm_radv_d3d1232.dll' '$UMD/wow64/d3d12/amdgpu_wddm_radv_d3d1232.dll' && grep -Fq 'RtlZeroMemory(&gBulkOut' '$R/drivers/ps5btx/ps5btx.c' && grep -Fq '!gOutBuf || !gBulkOut.v' '$R/drivers/ps5btx/ps5btx.c' && strings '$P/drivers/ps5btx/ps5btx.sys' | grep -q "v${PS5BTX_VER%.*}" && strings '$U/payload/drivers/ps5btx/ps5btx.sys' | grep -q "v${PS5BTX_VER%.*}" && grep -q 'DriverVer.*,$PS5BTX_VER' '$P/drivers/ps5btx/ps5btx.inf' && grep -q 'DriverVer.*,$PS5BTX_VER' '$U/payload/drivers/ps5btx/ps5btx.inf' && grep -Fq \"Filter '*.dll'\" '$U/engine/PSWUpdate.ps1' && grep -Fq 'pubOem' '$U/engine/PSWUpdate.ps1'"

chk "v1.4-PRE1.4 #140 Stage-2 1-CPU 3-boot cap + lock-free State.ini CKS guard + postboot/Watch/Updater cleanup, #138 busy-USB selfcheck guard, #99 CuUnlock migration & BootLoopGuard persistent retry cap (stick + updater)" "strings -e l '$S/PSW/pswloader-upl.bin' | grep -q 'stage2-1cpu-tries.txt' && strings '$S/PSW/pswcks.exe' | grep -q 'IMAGE_STATE_COMPLETE' && ! strings -e l '$S/PSW/pswcks.exe' | grep -q 'PSWCKS_CHK_SYS' && strings -e l '$S/PSW/pswcks.exe' | grep -q 'pswcks-activate.lock' && grep -Fq 'stage2-1cpu-tries.txt' '$P/scripts/ps5-postboot.ps1' && grep -Fq 'stage2-1cpu-tries.txt' '$U/payload/tools/ps5-postboot.ps1' && grep -Fq 'BootGuardAutoRetry' '$P/scripts/ps5-postboot.ps1' && grep -Fq 'BootGuardAutoRetry' '$U/payload/tools/ps5-postboot.ps1' && grep -Fq 'BootGuardAutoRetry' '$U/engine/PSWUpdate.ps1' && grep -Fq 'CuUnlock' '$P/tools/dashboard/PSWPowerApply.ps1' && grep -Fq 'CuUnlock' '$U/engine/PSWUpdate.ps1' && grep -Fq 'CuUnlock' '$P/scripts/ps5-postboot.ps1' && grep -Fq 'stage2-1cpu-tries.txt' '$P/tools/selfcheck/PSWWatch.ps1' && grep -Fq 'stage2-1cpu-tries.txt' '$U/payload/tools/selfcheck/PSWWatch.ps1' && grep -Fq 'stage2-1cpu-tries.txt' '$U/engine/PSWUpdate.ps1' && grep -Fq 'cpuclamp' '$P/tools/selfcheck/PSWSelfCheck.ps1' && grep -Fq 'cpuclamp' '$P/tools/dashboard/PSWFix.ps1' && grep -Fq 'Fix-CpuClamp' '$U/payload/tools/dashboard/PSWFix.ps1' && grep -Fq 'skipped USB write benchmark' '$P/tools/selfcheck/PSWSelfCheck.ps1' && grep -Fq 'skipped USB write benchmark' '$U/payload/tools/selfcheck/PSWSelfCheck.ps1'"

chk "v1.4.4-beta.2 clean rest-mode GameOS drive unmount (VivaLaVent PR #320 / Delta)" "grep -Fq 'unmount_gameos_drives' '$R/pswloader/pswloader-v1.3-from-upstream-14276a7.patch' && strings '$ELF' | grep -Fq 'SceShellCore' && strings '$ELF' | grep -Fq 'SceSysCore.elf'"
chk "v1.4-PRE1.5/PRE2.1 #141/#132 WinPE lock-free pswcks + nvmewatch v2.6, #134 Viola RADV fallback, #144 ADL + AMD\\CN ReleaseVersion, #142 ps5btx 0.10.8 recovery, #143 W^X trampoline + OsIndications clear, #136 PS5 Pro 11.xx 32M DMAP scan, #138 elfRequiredRev=$ELF_REQUIRED_REV & #123 M.2 README warning + hard NAGi release-tag gate" "strings -e l '$S/PSW/pswsvc.exe' | grep -q 'nvmewatch v2.6' && strings -e l '$S/PSW/pswsvc.exe' | grep -q 'PSW_NVMEWATCH_WND' && grep -Fq 'ReleaseVersion' /root/nagi-ps5-patches/patches/umd/amdgpu-wddm/0002-*.patch && strings -e l '$P/drivers/bc250kmd/adl/atiadlxx.dll' | grep -q 'ReleaseVersion' && strings -e l '$P/drivers/bc250kmd/wow64/adl/atiadlxy.dll' | grep -q 'ReleaseVersion' && same_pe '$P/drivers/bc250kmd/adl/atiadlxx.dll' '$UMD/adl/atiadlxx.dll' && same_pe '$P/drivers/bc250kmd/wow64/adl/atiadlxy.dll' '$UMD/wow64/adl/atiadlxy.dll' && grep -Fq 'cnDrvVer' '$E/PSWSetup.ps1' && grep -Fq 'cnDrvVer' '$U/engine/PSWUpdate.ps1' && grep -Fq 'cnDrvVer' '$P/tools/dashboard/PSWFix.ps1' && strings '$P/drivers/ps5btx/ps5btx.sys' | grep -q 'BSR=1 fallback' && ! grep -Fq 'AllocatePages (AllocateAnyPages, EfiRuntimeServicesCode' '$R/firmware/Ps5PlatformPkg/Library/Ps5ResetSystemLib/Ps5ResetSystemLib.c' && grep -Fq 'ParamsPhys' '$R/firmware/Ps5PlatformPkg/Library/Ps5ResetSystemLib/Ps5ResetSystemLib.c' && grep -Fq 'Ind&=~1ULL' '$R/firmware/Ps5BootWindows.c' && strings '$ELF' | grep -q 'PS5 Pro 11.xx HV scan' && strings '$ELF' | grep -q 'previous 11.xx wake state' && grep -Fq 'compute_pro_1160_slot_mask' '$R/pswloader/pswloader-v1.3-from-upstream-14276a7.patch' && python3 -c 'import json,sys; j=json.load(open(sys.argv[1])); sys.exit(0 if j.get(\"elfRequiredRev\")==sys.argv[2] and j.get(\"elfRequiredVersion\")==sys.argv[3] else 1)' '$P/version.json' '$ELF_REQUIRED_REV' '$ELF_REQUIRED_VERSION' && python3 -c 'import json,sys; j=json.load(open(sys.argv[1])); sys.exit(0 if j.get(\"elfRequiredRev\")==sys.argv[2] and j.get(\"elfRequiredVersion\")==sys.argv[3] else 1)' '$U/payload/version.json' '$ELF_REQUIRED_REV' '$ELF_REQUIRED_VERSION' && ([ ! -f '$R/v1.3-beta/installer/build-release.sh' ] || (! grep -Fq -- '--skip-nagi-net' '$R/v1.3-beta/installer/build-release.sh' && grep -Fq -- '--psw-release' '$R/v1.3-beta/installer/build-release.sh')) && grep -Fq 'M.2 Extended Storage' '$R/README.md'"

ADR_V="${AMD_ADRENALIN_VER:?AMD_ADRENALIN_VER unset}"
ADR_R="${AMD_RELEASE_VER:?AMD_RELEASE_VER unset}"
chk "Auto-bumped AMD Adrenalin identity ($ADR_V) in version.json, ps5gpu.inf, Setup/Update/Fix & DriverStore ADL" "python3 -c 'import json,sys; j=json.load(open(sys.argv[1])); sys.exit(0 if j.get(\"amdAdrenalinVersion\")==sys.argv[2] and j.get(\"amdReleaseVersion\")==sys.argv[3] else 1)' '$P/version.json' '$ADR_V' '$ADR_R' && python3 -c 'import json,sys; j=json.load(open(sys.argv[1])); sys.exit(0 if j.get(\"amdAdrenalinVersion\")==sys.argv[2] and j.get(\"amdReleaseVersion\")==sys.argv[3] else 1)' '$U/payload/version.json' '$ADR_V' '$ADR_R' && grep -Fq \"RadeonSoftwareVersion = \\\"$ADR_V\\\"\" '$P/drivers/bc250kmd/ps5gpu.inf' && grep -Fq \"AmdReleaseVersion = \\\"$ADR_R\\\"\" '$P/drivers/bc250kmd/ps5gpu.inf' && grep -Fq 'HKR,,RadeonSoftwareVersion' '$P/drivers/bc250kmd/ps5gpu.inf' && grep -Fq \"RadeonSoftwareVersion = \\\"$ADR_V\\\"\" '$U/payload/drivers/bc250kmd/ps5gpu.inf' && grep -Fq 'SOFTWARE\\AMD\\CN' '$E/PSWSetup.ps1' && grep -Fq 'SOFTWARE\\AMD\\CN' '$U/engine/PSWUpdate.ps1' && grep -Fq 'SOFTWARE\\AMD\\CN' '$P/tools/dashboard/PSWFix.ps1' && grep -Fq 'RadeonSoftwareVersion' /root/nagi-ps5-patches/patches/umd/amdgpu-wddm/0002-*.patch && strings -e l '$P/drivers/bc250kmd/adl/atiadlxx.dll' | grep -q 'RadeonSoftwareVersion' && strings -e l '$P/drivers/bc250kmd/wow64/adl/atiadlxy.dll' | grep -q 'RadeonSoftwareVersion'"

chk "v1.4-PRE3 DXVK collectHostEvictionCandidates lock-safety + Map(WRITE_DISCARD) OOM recovery, ps5cmos v1.7 boot-safe RTC attach, generic VESA EDID display naming, game-only anti-flicker PSWOverlay, safe Salina ps5pwr update & DualSense Controller RGB/Desktop daemon" "grep -Fq 'deferredRelease' /root/nagi-ps5-patches/patches/umd/dxvk/0001-*.patch && grep -Fq 'Map(WRITE_DISCARD) OOM fallback' /root/nagi-ps5-patches/patches/umd/dxvk/0001-*.patch && strings -a '$P/drivers/bc250kmd/d3d11/amdgpu_wddm_dxvk.dll' | grep -q 'Map(WRITE_DISCARD) OOM fallback' && strings -a '$P/drivers/bc250kmd/wow64/d3d11/amdgpu_wddm_dxvk32.dll' | grep -q 'Map(WRITE_DISCARD) OOM fallback' && same_pe '$P/drivers/bc250kmd/d3d11/amdgpu_wddm_dxvk.dll' '$UMD/d3d11/amdgpu_wddm_dxvk.dll' && same_pe '$P/drivers/bc250kmd/wow64/d3d11/amdgpu_wddm_dxvk32.dll' '$UMD/wow64/d3d11/amdgpu_wddm_dxvk32.dll' && grep -Fq 'ps5cmos_should_watch_path' '$R/drivers/ps5cmos/ps5cmos-filter.h' && strings '$P/drivers/ps5cmos/ps5cmos.sys' | grep -q 'ps5cmos v1.7:' && strings '$U/payload/drivers/ps5cmos/ps5cmos.sys' | grep -q 'ps5cmos v1.7:' && strings '$U/setup/payload/drivers/ps5cmos/ps5cmos.sys' | grep -q 'ps5cmos v1.7:' && same_pe '$P/drivers/ps5cmos/ps5cmos.sys' '$R/drivers/ps5cmos/out/ps5cmos.sys' && grep -Fq 'Get-EdidMonitorName' '$P/scripts/set-hw-names.ps1' && grep -Fq 'Get-EdidMonitorName' '$U/setup/payload/scripts/set-hw-names.ps1' && grep -Fq 'MonitorNames' '$E/PSWSetup.ps1' && grep -Fq 'MonitorNames' '$U/setup/engine/PSWSetup.ps1' && grep -Fq 'OrigMonitors' '$P/scripts/ps5-postboot.ps1' && grep -Fq 'OrigMonitors' '$P/tools/selfcheck/PSWWatch.ps1' && grep -Fq 'DrawFlatTrace' '$R/installer/overlay/PSWOverlay.cpp' && grep -Fq 'umdStartupGrace' '$R/installer/overlay/PSWOverlay.cpp' && grep -Fq 'IsShellWindowClass' '$R/installer/overlay/PSWOverlay.cpp' && grep -Fq 'IsIgnoredProcessPath' '$R/installer/overlay/PSWOverlay.cpp' && grep -Fq 'no Salina PnP reinstall flag' '$U/engine/PSWUpdate.ps1' && grep -Fq 'skipping CONFIGFLAG_REINSTALL' '$U/engine/PSWUpdate.ps1' && test -f '$P/tools/dashboard/PSWController.exe' && cmp -s '$P/tools/dashboard/PSWController.exe' '$U/payload/tools/dashboard/PSWController.exe' && cmp -s '$P/tools/dashboard/PSWController.exe' '$U/setup/payload/tools/dashboard/PSWController.exe' && grep -Fq 'BluetoothEnableIncomingConnections' '$P/scripts/PSWBluetoothSync.ps1' && grep -Fq 'Services*' '$P/scripts/PSWBluetoothSync.ps1' && grep -Fq 'PageController' '$P/tools/dashboard/PSWDashboard.ps1' && grep -Fq 'CtrlModeFlow' '$P/tools/dashboard/PSWDashboard.ps1' && grep -Fq 'CtrlFactBat' '$P/tools/dashboard/PSWDashboard.ps1' && grep -Fq 'DetectExternalControllerSoftware' '$R/installer/controller/PSWController.cpp' && grep -Fq 'rq != NULL' '$R/drivers/ps5btx/ps5btx.c' && grep -Fq 'gBdAddrProbeActive' '$R/drivers/ps5btx/ps5btx.c' && grep -Fq 'ps5_bt_parse_read_bd_addr_ev' '$R/drivers/ps5btx/ps5btx-btsync.h' && strings '$P/drivers/ps5btx/ps5btx.sys' | grep -q "v${PS5BTX_VER%.*}" && strings '$U/payload/drivers/ps5btx/ps5btx.sys' | grep -q "v${PS5BTX_VER%.*}" && grep -Fq 'Set-Ps5BtxImageAtBoot' '$U/engine/PSWUpdate.ps1' && grep -Fq \"in 'ps5pwr', 'ps5btx'\" '$P/tools/selfcheck/PSWSelfCheck.ps1' && grep -Fq 'SalinaXhciReady' '$R/drivers/ps5btx/ps5btx.c' && grep -Fq 'DeferredBringUp' '$R/drivers/ps5btx/ps5btx.c' && grep -Fq 'live pnputil restart unsafe on Salina' '$P/tools/selfcheck/PSWWatch.ps1' && grep -Fq \"in 'ps5pwr', 'ps5btx'\" '$P/tools/dashboard/PSWFix.ps1'"
chk "v1.4-PRE3.1 FLAVA3 post-DpAudioStart audio refresh (ps5pwr 1.36.21.0 + KMD 1320), Watch 10-min interval in Updater, Salina-safe ps5btx in PSWSetup & Win32 PswPdh fallback in Dashboard" "grep -Fq 'ps5_hp_audio_refresh' '$R/drivers/ps5pwr/ps5pwr-hotplug.c' && grep -Fq 'IOCTL_PS5PWR_HP_AUDIO_REFRESH' '$R/drivers/ps5pwr/ps5pwr.c' && strings '$P/drivers/ps5pwr/ps5pwr.sys' | grep -q 'audio refresh stage' && strings '$U/payload/drivers/ps5pwr/ps5pwr.sys' | grep -q 'audio refresh stage' && grep -Fq 'PS5PWR_IOCTL_HP_AUDIO_REFRESH' /root/nagi-ps5-patches/patches/kmd/0020-*.patch && strings '$P/drivers/bc250kmd/bc250kmd.sys' | grep -q 'audio refresh after DpAudioStart' && grep -Fq 'New-TimeSpan -Minutes 10' '$U/engine/PSWUpdate.ps1' && ! grep -q 'PSWloader Watch.*Minutes 1)' '$U/engine/PSWUpdate.ps1' && grep -Fq 'Test-Ps5BtxBound' '$E/PSWSetup.ps1' && grep -Fq 'Test-Ps5BtxBound' '$U/setup/engine/PSWSetup.ps1' && grep -Fq 'ps5pwr\\StartOverride' '$U/engine/PSWUpdate.ps1' && grep -Fq 'ReadMemFallback' '$P/tools/dashboard/PSWDashboard.ps1' && grep -Fq 'ReadCpuFallback' '$P/tools/dashboard/PSWDashboard.ps1' && grep -Fq 'SampleNetFallback' '$P/tools/dashboard/PSWDashboard.ps1'"


chk "v1.4 Stable Release Gate: NAGi 39v10 (KMD $KV / UMD $UMDV / patch 0021 FRL 600MHz DTO), ps5pwr $PWRV (FLAVA3 audio mute quiesce + 88-96C sustained boost curve), ps5btx $PS5BTX_VER (encgate + DualSenseLed Let-Game-Decide), UEFI #147 xHCI EBS quiesce, autounattend <=259-char XSD compliance, Volume-GUID ESP access, adaptive Updater timeout & Tweaks/Controller persistence" "grep -Fq 'cnt * 100000u' /root/nagi-ps5-patches/patches/kmd/0021-*.patch && strings '$P/drivers/ps5btx/ps5btx.sys' | grep -q 'encgate' && strings -e l '$P/drivers/ps5btx/ps5btx.sys' | grep -q 'DualSenseLed' && grep -Fq 'CtrlGameLedToggle' '$P/tools/dashboard/PSWDashboard.ps1' && grep -Fq 'IsFullscreenOther' '$P/tools/dashboard/PSWDashboard.ps1' && grep -Fq 'manualDesktopOverride = (cfg.desktopControl != 0)' '$R/installer/controller/PSWController.cpp' && grep -Fq 'DsLedBridge' '$R/installer/controller/PSWController.cpp' && grep -Fq 'TweaksCustomized' '$E/PSWSetup.ps1' && grep -Fq 'TweaksCustomized' '$U/engine/PSWUpdate.ps1' && grep -Fq 'hardCapSec = 900' '$U/engine/PSWUpdate.ps1' && grep -Fq 'Volume{*' '$U/engine/PSWUpdate.ps1' && grep -Fq 'Volume{*' '$P/scripts/ps5-postboot.ps1' && grep -Fq 'Volume{*' '$P/tools/dashboard/PSWFix.ps1' && python3 -c 'import xml.etree.ElementTree as ET,sys; r=ET.parse(sys.argv[1]).getroot(); ps=[e.text or \"\" for e in r.iter() if e.tag.endswith(\"Path\")]; sys.exit(0 if ps and all(len(x)<=259 for x in ps) else 1)' '$S/autounattend.xml' && [ -f '$R/firmware/edk2/edk2-XhciDxe-ebs-quiesce.diff' ] && grep -Fq 'XHC_USBCMD_INTE | XHC_USBCMD_HSEE' /root/ps5-v1.3-edk2/MdeModulePkg/Bus/Pci/XhciDxe/Xhci.c"
chk "v1.4.1 Salina hardware-idempotent spcie_init (ps5pwr $PWRV + ps5nvmsi $SPEC_PS5NVMSI_VER + ps5gbe $PS5GBE_VER), PSWUpdate ps5gbe ImagePath swap, postboot Wi-Fi Code 10 heal, PSWFix 26H2 Get-SvcDevices/Convert-ProbCode, SelfCheck live ImagePath versions, fleet fixes (anonymize Wi-Fi regex, live CKS ImagePath, WTG pagefile, diag lock, BT dongle, busy USB disk, PSWController grace, Slim-E board), silent remote_pull, detached Check diag upload & bundled VulkanRT 1.4.363.0" "[ -f '$R/drivers/common/ps5-salina-spcie.h' ] && strings -e l '$P/drivers/ps5pwr/ps5pwr.sys' | grep -q 'SalinaSpcieInit' && strings -e l '$U/payload/drivers/ps5pwr/ps5pwr.sys' | grep -q 'SalinaSpcieInit' && strings '$P/drivers/ps5nvmsi/ps5nvmsi.sys' | grep -q 'salina spcie:' && strings '$U/payload/drivers/ps5nvmsi/ps5nvmsi.sys' | grep -q 'salina spcie:' && grep -q 'DriverVer.*,$PS5GBE_VER' '$P/drivers/ps5gbe/ps5gbe.inf' && grep -q 'DriverVer.*,$PS5GBE_VER' '$U/payload/drivers/ps5gbe/ps5gbe.inf' && grep -Fq 'ps5_spcie_ensure_init' '$R/drivers/ps5gbe/ps5gbe.c' && grep -Fq 'PendingWifiHeal' '$P/scripts/ps5-postboot.ps1' && grep -Fq 'PendingWifiHeal' '$U/payload/tools/ps5-postboot.ps1' && grep -Fq 'Convert-ProbCode' '$P/tools/dashboard/PSWFix.ps1' && grep -Fq 'Convert-ProbCode' '$U/payload/tools/dashboard/PSWFix.ps1' && grep -Fq \"in 'ps5pwr', 'ps5btx', 'ps5gbe'\" '$P/tools/selfcheck/PSWSelfCheck.ps1' && grep -Fq \"in 'ps5pwr', 'ps5btx', 'ps5gbe'\" '$U/payload/tools/selfcheck/PSWSelfCheck.ps1' && grep -Fq 'and \$Matches[1]' '$P/tools/selfcheck/PSWSelfCheck.ps1' && grep -Fq 'and \$Matches[1]' '$U/payload/tools/selfcheck/PSWSelfCheck.ps1' && grep -Fq 'liveCksOk' '$P/tools/selfcheck/PSWSelfCheck.ps1' && grep -Fq 'liveCksOk' '$U/payload/tools/selfcheck/PSWSelfCheck.ps1' && grep -Fq 'PortableOperatingSystem' '$P/tools/selfcheck/PSWSelfCheck.ps1' && grep -Fq 'PortableOperatingSystem' '$P/tools/dashboard/PSWFix.ps1' && grep -Fq 'diag-upload.lock' '$P/tools/selfcheck/PSWDiagUpload.ps1' && grep -Fq 'diag-upload.lock' '$U/payload/tools/selfcheck/PSWDiagUpload.ps1' && grep -Fq 'remote_pull' '$P/tools/selfcheck/PSWDiagUpload.ps1' && grep -Fq 'remote_pull' '$U/payload/tools/selfcheck/PSWDiagUpload.ps1' && grep -Fq 'SpawnRemotePullId' '$P/tools/selfcheck/PSWDiagUpload.ps1' && grep -Fq 'minGapSec' '$P/tools/selfcheck/PSWWatch.ps1' && grep -Fq 'hasOtherActiveBt' '$P/tools/selfcheck/PSWSelfCheck.ps1' && grep -Fq 'hasOtherActiveBt' '$P/tools/dashboard/PSWFix.ps1' && grep -Fq 'busyDisks' '$P/tools/selfcheck/PSWSelfCheck.ps1' && grep -Fq 'ctrlStartupDisabled' '$P/tools/selfcheck/PSWSelfCheck.ps1' && grep -Fq 'E-Eiger/Denali' '$P/tools/selfcheck/PSWSelfCheck.ps1' && grep -Fq 'diag-collect.lock' '$P/tools/selfcheck/PSWSelfCheck.ps1' && grep -Fq 'diag-collect.lock' '$U/payload/tools/selfcheck/PSWSelfCheck.ps1' && [ -f '$P/redist/VulkanRT-X64-1.4.363.0-Installer.exe' ] && [ -f '$U/payload/redist/VulkanRT-X64-1.4.363.0-Installer.exe' ] && [ \"\$(sha256sum '$P/redist/VulkanRT-X64-1.4.363.0-Installer.exe' | cut -d' ' -f1)\" = '3f03bda2522d1d10d05461ce8a47364f9af6f5dc8642b7c45e43943dba164303' ] && cmp -s '$P/redist/VulkanRT-X64-1.4.363.0-Installer.exe' '$U/payload/redist/VulkanRT-X64-1.4.363.0-Installer.exe' && grep -Fq 'redist/VulkanRT-X64-1.4.363.0-Installer.exe' '$P/manifest.json' && grep -Fq 'VulkanRT-X64-1.4.363.0-Installer.exe' '$E/PSWSetup.ps1' && grep -Fq 'VulkanRT-X64-1.4.363.0-Installer.exe' '$U/engine/PSWUpdate.ps1' && grep -Fq 'VulkanRT' '$P/tools/selfcheck/PSWSelfCheck.ps1' && grep -Fq 'VulkanRT-X64-1.4.363.0-Installer.exe' '$P/tools/dashboard/PSWFix.ps1'"

chk "v1.4 Share Anonymous Diagnostics (E2EE RSA-4096 + AES-256-GCM + ECDSA P-256 anti-spoof, 16-char DiagnosticsId, red/orange/green triage, WinPE + Updater + Dashboard one-time opt-out & Tools toggle)" "[ -f '$P/tools/selfcheck/PSWDiagUpload.ps1' ] && [ -f '$U/payload/tools/selfcheck/PSWDiagUpload.ps1' ] && [ -f '$U/setup/payload/tools/selfcheck/PSWDiagUpload.ps1' ] && grep -q 'tools/selfcheck/PSWDiagUpload.ps1' '$P/manifest.json' && grep -q 'tools/selfcheck/PSWDiagUpload.ps1' '$U/setup/payload/manifest.json' && grep -Fq 'PSWDIAG1' '$P/tools/selfcheck/PSWDiagUpload.ps1' && grep -Fq '23456789ABCDEFGHJKLMNPQRSTUVWXYZ' '$P/tools/selfcheck/PSWDiagUpload.ps1' && grep -Fq 'PSWloader Diagnostics' '$E/PSWSetup.ps1' && grep -Fq 'PSWDiagUpload.ps1' '$U/engine/PSWUpdate.ps1' && grep -Fq 'ToolShareDiag' '$P/tools/dashboard/PSWDashboard.ps1' && grep -Fq 'Show-DiagnosticsPromptModal' '$P/tools/dashboard/PSWDashboard.ps1' && grep -Fq 'shareDiagnostics' '$P/tools/dashboard/PSWPowerApply.ps1' && strings -e l '$S/PSW/pswui.exe' | grep -q 'Share anonymous diagnostics' && strings -e l '$S/PSW/pswsvc.exe' | grep -q 'winpe-diagnostics.txt' && grep -Fq 'winpe-diagnostics.txt' '$S/PSW/psw-install.cmd' && strings -e l '$U/PSWUpdater-$VER.exe' | grep -q 'Share anonymous diagnostics' && python3 -c 'import json,sys; [sys.exit(1) for p in sys.argv[1:] if \"Share anonymous diagnostics\" not in json.load(open(p,encoding=\"utf-8\"))]' '$P/tools/dashboard/lang/de.json' '$P/tools/dashboard/lang/es.json' '$P/tools/dashboard/lang/fr.json' '$P/tools/dashboard/lang/pt.json' '$P/tools/dashboard/lang/zh-CN.json'"

chk "v1.4 Healthcheck & Troubleshoot v3.0 (6-pillar Health UI + KPI strip, SkipDriveBench fast verify, multi-root payload resolution, hidden ESP repair, deep bootcfg/clock/hvci/tpm/gpustack/progpu/bluetooth/coretasks/pagefile self-healing in stick + updater)" "grep -Fq 'SkipDriveBench' '$P/tools/selfcheck/PSWSelfCheck.ps1' && grep -Fq 'SkipDriveBench' '$U/payload/tools/selfcheck/PSWSelfCheck.ps1' && grep -Fq 'Boot & power stability' '$P/tools/selfcheck/PSWSelfCheck.ps1' && grep -Fq 'System clock & RTC' '$P/tools/selfcheck/PSWSelfCheck.ps1' && grep -Fq 'Memory integrity' '$P/tools/selfcheck/PSWSelfCheck.ps1' && grep -Fq 'Graphics runtime' '$P/tools/selfcheck/PSWSelfCheck.ps1' && grep -Fq 'Bluetooth & controller' '$P/tools/selfcheck/PSWSelfCheck.ps1' && grep -Fq 'Core tasks' '$P/tools/selfcheck/PSWSelfCheck.ps1' && grep -Fq 'Virtual memory' '$P/tools/selfcheck/PSWSelfCheck.ps1' && grep -Fq 'Fix-BootCfg' '$P/tools/dashboard/PSWFix.ps1' && grep -Fq 'Fix-GpuStack' '$P/tools/dashboard/PSWFix.ps1' && grep -Fq 'Fix-ProGpu' '$P/tools/dashboard/PSWFix.ps1' && grep -Fq 'Fix-Bluetooth' '$P/tools/dashboard/PSWFix.ps1' && grep -Fq 'Fix-CoreTasks' '$P/tools/dashboard/PSWFix.ps1' && grep -Fq 'Fix-Pagefile' '$P/tools/dashboard/PSWFix.ps1' && grep -Fq 'Fix-Tpm' '$P/tools/dashboard/PSWFix.ps1' && grep -Fq 'Get-PswPayloadRoots' '$P/tools/dashboard/PSWFix.ps1' && grep -Fq 'Hide-ExposedEspLetters' '$P/tools/dashboard/PSWFix.ps1' && grep -Fq 'Fix-BootCfg' '$U/payload/tools/dashboard/PSWFix.ps1' && grep -Fq 'HealthFacts' '$P/tools/dashboard/PSWDashboard.ps1' && grep -Fq 'HealthLastReport' '$P/tools/dashboard/PSWDashboard.ps1' && grep -Fq 'Security & Signing' '$P/tools/dashboard/PSWDashboard.ps1' && grep -Fq 'Connectivity & Controller' '$P/tools/dashboard/PSWDashboard.ps1' && python3 -c 'import json,sys; [sys.exit(1) for p in sys.argv[1:] if \"Boot & power stability\" not in json.load(open(p,encoding=\"utf-8\"))]' '$P/tools/dashboard/lang/de.json' '$P/tools/dashboard/lang/es.json' '$P/tools/dashboard/lang/fr.json' '$P/tools/dashboard/lang/pt.json' '$P/tools/dashboard/lang/zh-CN.json'"

chk "v1.4 Final Audit Fixes (CuUnlock CuModeClosedReason clear & DefaultsV2=24 restore, HKLM Controller + DualSenseLed + VisualFXSetting persistence, zero-popup Volume-GUID ESP in Watch/SelfCheck/Setup/PostBoot, headroom-aware 16-32 GB pagefile on NVMe & USB SSDs)" "grep -Fq \"Name 'CuModeClosedReason'\" '$P/tools/dashboard/PSWPowerApply.ps1' && grep -Fq 'elseif (\$cuP0 -and \$null -ne \$cuP0.CuModeClosedReason)' '$P/scripts/ps5-postboot.ps1' && grep -Fq 'REG_CTRL_KEY_LM' '$R/installer/controller/PSWController.cpp' && strings -e l '$P/tools/dashboard/PSWController.exe' | grep -q 'SOFTWARE\\\\PSWloader\\\\Controller' && grep -Fq 'CtrlRegLmPath' '$P/tools/dashboard/PSWDashboard.ps1' && grep -Fq 'VisualFXSetting' '$P/tools/dashboard/PSWDashboard.ps1' && grep -Fq 'ControllerSharedKey' '$E/PSWSetup.ps1' && grep -Fq 'Volume{*' '$P/tools/selfcheck/PSWWatch.ps1' && grep -Fq 'Volume{*' '$P/tools/selfcheck/PSWSelfCheck.ps1' && grep -Fq 'Volume{*' '$E/PSWSetup.ps1' && grep -Fq '16384 32768' '$E/PSWSetup.ps1' && grep -Fq '16384 32768' '$U/engine/PSWUpdate.ps1'"

chk "v1.4 Modern UI Redesign, Live Classic Design Switch & Direct VRAM Restart (Dashboard Modern/Classic styles, WinPE pswui nav icons + setup card, cohesive Update/Reboot/Welcome/Setup/Dialog UIs, <0.3s fast -SetSetting + instant restartOnly)" "grep -Fq 'ToolClassicDesign' '$P/tools/dashboard/PSWDashboard.ps1' && grep -Fq 'ToolClassicDesign' '$U/payload/tools/dashboard/PSWDashboard.ps1' && grep -Fq 'Apply-DashboardDesign' '$P/tools/dashboard/PSWDashboard.ps1' && grep -Fq 'Invoke-DirectWindowsRestart' '$P/tools/dashboard/PSWDashboard.ps1' && grep -Fq 'restartOnly' '$P/tools/dashboard/PSWPowerApply.ps1' && grep -Fq 'restartOnly' '$U/payload/tools/dashboard/PSWPowerApply.ps1' && grep -Fq 'boot-esp-volume.txt' '$P/scripts/ps5-thermal-manager.ps1' && grep -Fq 'boot-esp-volume.txt' '$U/payload/tools/thermal/ps5-thermal-manager.ps1' && grep -Fq \"multi = 'Queue'\" '$E/PSWSetup.ps1' && grep -Fq 'MultipleInstances Queue' '$P/tools/dashboard/PSWFix.ps1' && grep -Fq 'draw_nav_icon' '$R/installer/pswui/pswui.c' && grep -Fq '#1A1C20' '$R/installer/engine/psw-ui.ps1' && grep -Fq '#141518' '$P/tools/dashboard/PSWUpdateScreen.ps1' && grep -Fq '#141518' '$U/engine/PSWRebootScreen.ps1' && grep -Fq '#1A1C20' '$U/engine/PSWProgress.ps1' && grep -Fq '#1A1C20' '$U/engine/PSWDialog.ps1' && grep -Fq '#1A1C20' '$P/scripts/psw-welcome.ps1' && grep -Fq '#1A1C20' '$S/sources/\$OEM\$/\$\$/Setup/Scripts/psw-firstlogin-status.ps1' && python3 -c 'import json,sys; [sys.exit(1) for p in sys.argv[1:] if \"Classic design\" not in json.load(open(p,encoding=\"utf-8\"))]' '$P/tools/dashboard/lang/de.json' '$P/tools/dashboard/lang/es.json' '$P/tools/dashboard/lang/fr.json' '$P/tools/dashboard/lang/pt.json' '$P/tools/dashboard/lang/zh-CN.json'"

chk "v1.4 DualSense BT Fresh-Install Handoff Preservation & Manual-Pairing VirtuallyCabled Pre-Seed (r6.2.58, ps5btx $PS5BTX_VER)" "grep -Fq 'ps5_bt_hid_cache_observe_event' '$R/drivers/ps5btx/ps5btx-btsync.h' && grep -Fq 'EnsureHidBthVirtuallyCabled' '$R/drivers/ps5btx/ps5btx.c' && strings '$P/drivers/ps5btx/ps5btx.sys' | grep -q 'v${PS5BTX_VER%.*}' && strings '$U/payload/drivers/ps5btx/ps5btx.sys' | grep -q 'v${PS5BTX_VER%.*}' && strings '$P/drivers/ps5btx/ps5btx.sys' | grep -q 'hidvc: pre-seeded VirtuallyCabled=1' && strings '$S/PSW/pswloader-upl.bin' | grep -q 'preserving handoff in RAM across WinPE'"

chk "v1.4.11 4K/120Hz HDMI audio + VERDE/Viola/HDCP + cold-boot DPG unblank (KMD $KV, ps5pwr $PWRV), Mesa GL OOM crash guards (#151), post-reboot Vulkan/MFT sync, live Vulkan probe & fleet fixes" "grep -Fq 'if(high && !manual)' '$R/firmware/flava3-video.c' && grep -Fq 'ps5_hp_schedule_audio_refresh' '$R/drivers/ps5pwr/ps5pwr-hotplug.c' && grep -Fq 'ps5_hp_hdcp_unmute' '$R/drivers/ps5pwr/ps5pwr-hotplug.c' && grep -Fq 'SEC_STREAM_OFF' /root/nagi-ps5-patches/patches/kmd/0022-*.patch && strings '$P/drivers/bc250kmd/bc250kmd.sys' | grep -q 'safety unblank DPG' && strings '$U/payload/drivers/bc250kmd/bc250kmd.sys' | grep -q 'safety unblank DPG' && strings '$P/drivers/bc250kmd/bc250kmd.sys' | grep -q 'audio refresh after DpAudioStart' && grep -Fq 'glCopyImageSubData' /root/nagi-ps5-patches/patches/umd/mesa-amdgpu-wddm/0004-*.patch && same_pe '$P/drivers/bc250kmd/opengl/amdgpu_wddm_gl.dll' '$UMD/opengl/amdgpu_wddm_gl.dll' && same_pe '$U/payload/drivers/bc250kmd/opengl/amdgpu_wddm_gl.dll' '$UMD/opengl/amdgpu_wddm_gl.dll' && grep -Fq 'pnpLimitSec' '$U/engine/PSWUpdate.ps1' && grep -Fq 'stallLimitSec' '$U/engine/PSWUpdate.ps1' && grep -Fq 'PendingGpuRuntimeSync' '$U/engine/PSWUpdate.ps1' && grep -Fq 'PendingGpuRuntimeSync' '$P/scripts/ps5-postboot.ps1' && grep -Fq 'PendingGpuRuntimeSync' '$U/payload/tools/ps5-postboot.ps1' && grep -Fq 'PswVkProbe' '$P/tools/selfcheck/PSWSelfCheck.ps1' && grep -Fq '0x41301' '$P/tools/selfcheck/PSWSelfCheck.ps1' && grep -Fq 'virtDispRx' '$P/tools/selfcheck/PSWSelfCheck.ps1' && grep -Fq 'virtDispRx' '$P/tools/dashboard/PSWFix.ps1' && grep -Fq 'virtDispRx' '$P/tools/dashboard/PSWDashboard.ps1' && grep -Fq 'addUser \$env:COMPUTERNAME' '$P/tools/selfcheck/PSWSelfCheck.ps1' && grep -Fq 'Started PSWController daemon' '$U/engine/PSWUpdate.ps1'"
chk "v1.4.12 dynamic progress, detail/timer, slow-disk detection, safe cancel/rollback, process-tree kill, bulk PowerPlan/Defender timeout fixes & InteropClosedReason=4 recovery" "grep -Fq 'progress-detail.json' '$U/engine/PSWUpdate.ps1' && grep -Fq 'Invoke-UpdateRollback' '$U/engine/PSWUpdate.ps1' && grep -Fq 'Test-StorageSpeed' '$U/engine/PSWUpdate.ps1' && grep -Fq 'Stop-ProcessTree' '$U/engine/PSWUpdate.ps1' && grep -Fq 'Stop-ProcessTree' '$E/PSWSetup.ps1' && grep -Fq 'Get-PowerSchemeMap' '$E/PSWSetup.ps1' && grep -Fq 'Wait-Job \$mpJob -Timeout 25' '$E/PSWSetup.ps1' && grep -Fq 'Wait-Job \$mpJob -Timeout 25' '$U/engine/PSWUpdate.ps1' && grep -Fq 'cancel-running' '$U/payload/tools/dashboard/PSWUpdateRun.ps1' && grep -Fq 'DetailLine' '$U/engine/PSWProgress.ps1' && grep -Fq 'DetailLine' '$U/payload/tools/dashboard/PSWUpdateScreen.ps1' && grep -Fq 'Cancel update' '$U/engine/PSWProgress.ps1' && grep -Fq 'Cancel update' '$U/payload/tools/dashboard/PSWUpdateScreen.ps1' && ! grep -Fq 'SlowBanner' '$U/engine/PSWProgress.ps1' && ! grep -Fq 'SlowBanner' '$U/payload/tools/dashboard/PSWUpdateScreen.ps1' && grep -Fq 'InteropClosedReason' '$U/engine/PSWUpdate.ps1' && grep -Fq 'InteropClosedReason' '$P/scripts/ps5-postboot.ps1' && grep -Fq 'InteropClosedReason' '$U/payload/tools/ps5-postboot.ps1' && grep -Fq 'InteropClosedReason' '$P/tools/selfcheck/PSWSelfCheck.ps1' && grep -Fq 'InteropClosedReason' '$P/tools/dashboard/PSWFix.ps1' && python3 -c 'import pathlib,sys; b=pathlib.Path(sys.argv[1]).read_bytes(); sys.exit(0 if \"Update cancelled\".encode(\"utf-16le\") in b else 1)' '$U/PSWUpdater-$VER.exe'"
v1413_ok() {
  python3 - "$S" "$P" "$E" "$U" "$R" <<'PY1413'
import pathlib, re, sys
s_root, p_root, e_root, u_root, r_root = [pathlib.Path(x) for x in sys.argv[1:6]]
targets = [
    u_root / 'engine/PSWUpdate.ps1',
    p_root / 'scripts/ps5-postboot.ps1',
    u_root / 'payload/tools/ps5-postboot.ps1',
    p_root / 'tools/dashboard/PSWFix.ps1',
    u_root / 'payload/tools/dashboard/PSWFix.ps1',
    e_root / 'PSWSetup.ps1',
    u_root / 'setup/engine/PSWSetup.ps1',
]
bad_write = re.compile(r'New-ItemProperty[^\n]*(?:kmdParamPath|pkI|pkF)[^\n]*(?:EnableGpuPresentBlit|EnableCddDwmInterop)', re.I)
for f in targets:
    t = f.read_text(encoding='utf-8', errors='replace')
    if bad_write.search(t):
        sys.exit(f'FORBIDDEN Parameters interop write in {f}')
for pb in (p_root / 'scripts/ps5-postboot.ps1', u_root / 'payload/tools/ps5-postboot.ps1'):
    t = pb.read_text(encoding='utf-8', errors='replace')
    if "'EnableCddDwmInterop', 0" in t:
        sys.exit(f'FORBIDDEN A1 EnableCddDwmInterop=0 in {pb}')
    for req in ('kmdAllowedParams', 'PendingParamHeal', 'bthserv-heal', 'esp-hide', 'install.wim', 'StateV2 Active generation missing'):
        if req not in t:
            sys.exit(f'MISSING {req} in {pb}')
for fx in (p_root / 'tools/dashboard/PSWFix.ps1', u_root / 'payload/tools/dashboard/PSWFix.ps1'):
    t = fx.read_text(encoding='utf-8', errors='replace')
    if re.search(r'(?<!@)\(Get-SvcDevices[^)]*\)\.Count', t):
        sys.exit(f'UNWRAPPED (Get-SvcDevices).Count in {fx}')
    for req in ('@(Get-SvcDevices', 'kmdAllowedParams', '3F03BDA2522D1D10D05461CE8A47364F9AF6F5DC8642B7C45E43943DBA164303', 'DEV_13E[CF]', 'SYNTHETICGAMEPADENUM', r'PS5BT\BTHX', 'PSWloader Heartbeat', 'fixRestartPending'):
        if req not in t:
            sys.exit(f'MISSING {req} in {fx}')
for sc in (p_root / 'tools/selfcheck/PSWSelfCheck.ps1', u_root / 'payload/tools/selfcheck/PSWSelfCheck.ps1'):
    t = sc.read_text(encoding='utf-8', errors='replace')
    for req in ('kmdAllowedSc', 'benignSvcRx', 'helper partition (< 4 GB)', 'BootHistoryLast', '(?<![A-Za-z0-9_])', 'hasSummaryOrChecks', 'DEV_13E[CF]', 'SYNTHETICGAMEPADENUM', 'Secure Boot is OFF and test signing is ON', 'diag-pull.lock', '/whql:off', 'PSWloader Heartbeat', 'HotplugKept', 'r6.2.'):
        if req not in t:
            sys.exit(f'MISSING {req} in {sc}')
for du in (p_root / 'tools/selfcheck/PSWDiagUpload.ps1', u_root / 'payload/tools/selfcheck/PSWDiagUpload.ps1'):
    t = du.read_text(encoding='utf-8', errors='replace')
    for req in ('Refusing to upload incomplete diagnostics archive', 'updCutoff', 'HeartbeatDaemon', r'Global\PSWloaderDiagHeartbeatDaemon', 'diag-heartbeat.lock', 'heartbeatIntervalSec', "$Trigger -ne 'remote_pull'", 'Write-DiagStatusMerged', 'Start-PswRemotePull'):
        if req not in t:
            sys.exit(f'MISSING {req} in {du}')
for ww in (p_root / 'tools/selfcheck/PSWWatch.ps1', u_root / 'payload/tools/selfcheck/PSWWatch.ps1'):
    if 'PSWloader Heartbeat' not in ww.read_text(encoding='utf-8', errors='replace'):
        sys.exit(f'MISSING PSWloader Heartbeat in {ww}')
for ur in (p_root / 'tools/dashboard/PSWUpdateRun.ps1', u_root / 'payload/tools/dashboard/PSWUpdateRun.ps1'):
    ut = ur.read_text(encoding='utf-8', errors='replace')
    for req in ('pkg.old-', '$n[2] -ge 11 -and $n[2] -le 19'):
        if req not in ut:
            sys.exit(f'MISSING {req} in {ur}')
for up in (u_root / 'engine/PSWUpdate.ps1', e_root / 'PSWSetup.ps1', u_root / 'setup/engine/PSWSetup.ps1'):
    t = up.read_text(encoding='utf-8', errors='replace')
    reqs = ('kmdAllowedParams', '3F03BDA2522D1D10D05461CE8A47364F9AF6F5DC8642B7C45E43943DBA164303', 'PSWloader Heartbeat')
    if up.name == 'PSWUpdate.ps1':
        reqs += ('$n[2] -ge 11 -and $n[2] -le 19',)
    for req in reqs:
        if req not in t:
            sys.exit(f'MISSING {req} in {up}')
if 'install.wim' not in (u_root / 'engine/PSWUpdate.ps1').read_text(encoding='utf-8', errors='replace'):
    sys.exit('MISSING USB-safe esp-hide in PSWUpdate.ps1')
for cm in (p_root / 'tools/PSWCore.psm1', u_root / 'payload/tools/PSWCore.psm1', u_root / 'setup/payload/tools/PSWCore.psm1', p_root / 'tools/dashboard/PSWDashboard.ps1', u_root / 'setup/payload/tools/dashboard/PSWDashboard.ps1'):
    if '$n[2] -ge 11 -and $n[2] -le 19' not in cm.read_text(encoding='utf-8', errors='replace'):
        sys.exit(f'MISSING 1.4.11..1.4.19 version normalization in {cm}')
if 'ManualDesktopPaused' not in (p_root / 'tools/dashboard/PSWDashboard.ps1').read_text(encoding='utf-8', errors='replace'):
    sys.exit('MISSING ManualDesktopPaused in PSWDashboard.ps1')
ctrl_src = (r_root / 'installer/controller/PSWController.cpp').read_text(encoding='utf-8', errors='replace')
for req in ('CreateToolhelp32Snapshot', 'SHQueryUserNotificationState', 'ManualDesktopPaused', 'IsGameInstallPath'):
    if req not in ctrl_src:
        sys.exit(f'MISSING {req} in PSWController.cpp')
for ce in (p_root / 'tools/dashboard/PSWController.exe', u_root / 'payload/tools/dashboard/PSWController.exe', u_root / 'setup/payload/tools/dashboard/PSWController.exe'):
    cb = ce.read_bytes()
    if 'ManualDesktopPaused'.encode('utf-16le') not in cb or 'Game (elevated)'.encode('utf-16le') not in cb:
        sys.exit(f'MISSING elevated-game fix strings in {ce}')
upl_b = (s_root / 'PSW/pswloader-upl.bin').read_bytes()
for req in (b'PS5-BASEBOARD', b'Sony Interactive Entertainment', b'PSWFWREV:r6.2.'):
    if req not in upl_b:
        sys.exit(f'MISSING {req!r} in pswloader-upl.bin')
PY1413
}
chk "v1.4.13 fleet audit, 60s heartbeat daemon, instant remote_pull, version norm (1.4.11..1.4.19 -> 1.4.1.x), PSWController elevated games, VERDE note, USB-safe esp-hide & SMBIOS Type 2 (r6.2.59)" "v1413_ok"

v1414_ok() {
  python3 - "$S" "$P" "$E" "$U" "$R" <<'PY1414'
import pathlib, sys
s_root, p_root, e_root, u_root, r_root = [pathlib.Path(x) for x in sys.argv[1:6]]

ctrl_src = (r_root / 'installer/controller/PSWController.cpp').read_text(encoding='utf-8', errors='replace')
for req in ('btEnhancedMode', 'BtEnhancedMode', 'BtStandardMode', 'NtQuerySystemInformation', 'SystemProcessIdInfo', 'AllowsLedWrites', 'lastToggleMs'):
    if req not in ctrl_src:
        sys.exit(f'MISSING {req} in PSWController.cpp')
for ce in (p_root / 'tools/dashboard/PSWController.exe', u_root / 'payload/tools/dashboard/PSWController.exe', u_root / 'setup/payload/tools/dashboard/PSWController.exe'):
    cb = ce.read_bytes()
    for s in ('BtEnhancedMode', 'BtStandardMode', 'NtQuerySystemInformation'):
        enc = s.encode('ascii') if s == 'NtQuerySystemInformation' else s.encode('utf-16le')
        if enc not in cb:
            sys.exit(f'MISSING {s} in {ce}')
for d in (p_root / 'tools/dashboard/PSWDashboard.ps1', u_root / 'payload/tools/dashboard/PSWDashboard.ps1', u_root / 'setup/payload/tools/dashboard/PSWDashboard.ps1'):
    t = d.read_text(encoding='utf-8', errors='replace')
    for req in ('CtrlBtEnhancedToggle', 'CtrlBtEnhancedState', 'BtEnhancedMode', 'Foreground="#D8DCE2"'):
        if req not in t:
            sys.exit(f'MISSING {req} in {d}')
for su in (e_root / 'PSWSetup.ps1', u_root / 'setup/engine/PSWSetup.ps1'):
    if '-not $FromSetupComplete' not in su.read_text(encoding='utf-8', errors='replace'):
        sys.exit(f'MISSING FromSetupComplete guard in {su}')
for pb in (p_root / 'scripts/ps5-postboot.ps1', u_root / 'payload/tools/ps5-postboot.ps1'):
    if '$iLastOff' not in pb.read_text(encoding='utf-8', errors='replace'):
        sys.exit(f'MISSING $iLastOff recovery in {pb}')
for sc in (p_root / 'tools/selfcheck/PSWSelfCheck.ps1', u_root / 'payload/tools/selfcheck/PSWSelfCheck.ps1'):
    t = sc.read_text(encoding='utf-8', errors='replace')
    for req in ('KDNIC|COMPOSITEBUS', 'VEN_(104D|1022)&', 'PSWPowerButton', 'Print Spooler', 'helper partition (< 4 GB)', 'skipPreRebootAutoDiag', 'FanPreset', 'already re-enabled for the next start'):
        if req not in t:
            sys.exit(f'MISSING {req} in {sc}')
for fx in (p_root / 'tools/dashboard/PSWFix.ps1', u_root / 'payload/tools/dashboard/PSWFix.ps1'):
    t = fx.read_text(encoding='utf-8', errors='replace')
    if t.count('KDNIC|COMPOSITEBUS') < 2 or t.count('VEN_(104D|1022)&') < 2:
        sys.exit(f'MISSING Other devices parity in {fx}')
for du in (p_root / 'tools/selfcheck/PSWDiagUpload.ps1', u_root / 'payload/tools/selfcheck/PSWDiagUpload.ps1'):
    t = du.read_text(encoding='utf-8', errors='replace')
    for req in ('getLiveDrvVer', 'sizeGB = $dc.sizeGB', 'freeGB = $dc.freeGB', 'FanPreset'):
        if req not in t:
            sys.exit(f'MISSING {req} in {du}')
PY1414
}
chk "v1.4.14 DualSense BT standard (0x01) default + opt-in 0x31, PS+Options fix, NtQuerySystemInformation game detect, pre-reboot guard, telemetry fixes, Interop 768 recovery & fleet false-positives" "v1414_ok"

v1415_ok() {
  python3 - "$S" "$P" "$E" "$U" "$R" "$VER" <<'PY1415'
import json, pathlib, re, sys
s_root, p_root, e_root, u_root, r_root = [pathlib.Path(x) for x in sys.argv[1:6]]

diff_p = r_root / 'firmware/edk2/edk2-AuthService-runtime-write-protect.diff'
if not diff_p.is_file():
    sys.exit(f'MISSING {diff_p}')
auth_c = pathlib.Path('/root/ps5-v1.3-edk2/SecurityPkg/Library/AuthVariableLib/AuthService.c').read_text(encoding='utf-8', errors='replace')
if auth_c.count('PSWloader: block runtime authenticated variable writes') < 3:
    sys.exit('MISSING 3x runtime write-protect guards in AuthService.c')
upl_b = (s_root / 'PSW/pswloader-upl.bin').read_bytes()
if not re.search(br'PSWFWREV:r6\.2\.(?:6[0-9]|[7-9][0-9])', upl_b):
    sys.exit('MISSING PSWFWREV:r6.2.6x in pswloader-upl.bin')

for fp in (
    e_root / 'PSWSetup.ps1',
    u_root / 'setup/engine/PSWSetup.ps1',
    u_root / 'engine/PSWUpdate.ps1',
    p_root / 'scripts/ps5-postboot.ps1',
    u_root / 'payload/tools/ps5-postboot.ps1',
    p_root / 'tools/dashboard/PSWFix.ps1',
    u_root / 'payload/tools/dashboard/PSWFix.ps1',
):
    t = fp.read_text(encoding='utf-8', errors='replace')
    for req in ('HighConfidenceOptOut', 'AvailableUpdates', 'Secure-Boot-Update'):
        if req not in t:
            sys.exit(f'MISSING {req} in {fp}')

for sc in (p_root / 'tools/selfcheck/PSWSelfCheck.ps1', u_root / 'payload/tools/selfcheck/PSWSelfCheck.ps1'):
    t = sc.read_text(encoding='utf-8', errors='replace')
    for req in ('isLtsc', 'EnterpriseS', 'Windows LTSC ($edId $osBldStr) runs in Test Mode without CKS by design', 'Windows LTSC Test Mode'):
        if req not in t:
            sys.exit(f'MISSING {req} in {sc}')
for fx in (p_root / 'tools/dashboard/PSWFix.ps1', u_root / 'payload/tools/dashboard/PSWFix.ps1'):
    t = fx.read_text(encoding='utf-8', errors='replace')
    for req in ('isLtsc', 'EnterpriseS', 'runs in Test Mode without CKS by design'):
        if req not in t:
            sys.exit(f'MISSING {req} in {fx}')
for d in (p_root / 'tools/dashboard/PSWDashboard.ps1', u_root / 'payload/tools/dashboard/PSWDashboard.ps1', u_root / 'setup/payload/tools/dashboard/PSWDashboard.ps1'):
    t = d.read_text(encoding='utf-8', errors='replace')
    for req in ('IsLtsc', 'LTSC Test Mode (no CKS)', 'LTSC · Test Mode (no CKS)', 'no action needed'):
        if req not in t:
            sys.exit(f'MISSING {req} in {d}')
for lf in ('de.json', 'es.json', 'fr.json', 'pt.json', 'zh-CN.json'):
    j = json.loads((p_root / 'tools/dashboard/lang' / lf).read_text(encoding='utf-8-sig'))
    if 'LTSC · Test Mode (no CKS)' not in j:
        sys.exit(f'MISSING LTSC i18n key in {lf}')
    if j.get('_meta', {}).get('version') != sys.argv[6]:
        sys.exit(f'WRONG _meta.version in {lf}: {j.get("_meta", {}).get("version")} != {sys.argv[6]}')
PY1415
}
chk "v1.4.15 UEFI r6.2.60 AuthService runtime write-protect (0x1E fix), Secure-Boot-Update opt-out & Windows LTSC green Health + Overview notice" "v1415_ok"

v1416_ok() {
  python3 - "$S" "$P" "$E" "$U" "$R" "$VER" <<'PY1416'
import hashlib, json, os, pathlib, re, subprocess, sys
s_root, p_root, e_root, u_root, r_root = [pathlib.Path(x) for x in sys.argv[1:6]]

upl_b = (s_root / 'PSW/pswloader-upl.bin').read_bytes()
if not re.search(br'PSWFWREV:r6\.2\.(?:6[3-9]|[7-9][0-9])', upl_b):
    sys.exit('MISSING PSWFWREV:r6.2.63+ in pswloader-upl.bin')
for needle in (b'PS5-SYS-0001', b'PS5PRO-SYS-0001', b'PS5-GDDR6-0001'):
    if needle not in upl_b:
        sys.exit(f'MISSING {needle!r} in pswloader-upl.bin')

for d in (p_root / 'tools/dashboard/PSWDashboard.ps1', u_root / 'payload/tools/dashboard/PSWDashboard.ps1', u_root / 'setup/payload/tools/dashboard/PSWDashboard.ps1'):
    t = d.read_text(encoding='utf-8', errors='replace')
    for req in ('ClearNotesBtn', 'Show-VerdeConfirmModal', 'PS5 Slim display modes (VERDE)'):
        if req not in t:
            sys.exit(f'MISSING {req} in {d}')

for pa in (p_root / 'tools/dashboard/PSWPowerApply.ps1', u_root / 'payload/tools/dashboard/PSWPowerApply.ps1'):
    t = pa.read_text(encoding='utf-8', errors='replace')
    for req in ('clearNoteOnly', 'displayConfirm', 'displayConfirmOk', 'displayConfirmRevert'):
        if req not in t:
            sys.exit(f'MISSING {req} in {pa}')

for sc in (p_root / 'tools/selfcheck/PSWSelfCheck.ps1', u_root / 'payload/tools/selfcheck/PSWSelfCheck.ps1'):
    t = sc.read_text(encoding='utf-8', errors='replace')
    for req in ('crashes-cleared-at.txt', 'starthistory-cleared-at.txt', 'SWD\\MMDEVAPI', 'PS5 Slim display modes (VERDE) in Dashboard > Tools'):
        if req not in t:
            sys.exit(f'MISSING {req} in {sc}')

for fx in (p_root / 'tools/dashboard/PSWFix.ps1', u_root / 'payload/tools/dashboard/PSWFix.ps1'):
    t = fx.read_text(encoding='utf-8', errors='replace')
    for req in ('crashes-cleared-at.txt', 'Fix-StartHistory', 'SWD\\MMDEVAPI'):
        if req not in t:
            sys.exit(f'MISSING {req} in {fx}')

for dp in (p_root / 'tools/dashboard/PSWDisplay.ps1', u_root / 'payload/tools/dashboard/PSWDisplay.ps1'):
    t = dp.read_text(encoding='utf-8', errors='replace')
    for req in ('VerdeConfirmPending', 'VerdeConfirmBoots'):
        if req not in t:
            sys.exit(f'MISSING {req} in {dp}')

for pb in (p_root / 'scripts/ps5-postboot.ps1', u_root / 'payload/tools/ps5-postboot.ps1'):
    t = pb.read_text(encoding='utf-8', errors='replace')
    for req in ('VolatileVerdeWatchdog', 'VerdeConfirmPending'):
        if req not in t:
            sys.exit(f'MISSING {req} in {pb}')

upd_t = (u_root / 'engine/PSWUpdate.ps1').read_text(encoding='utf-8', errors='replace')
if '& bcdedit.exe' not in upd_t or '$LASTEXITCODE' not in upd_t:
    sys.exit('MISSING direct bcdedit.exe exit-code handling in PSWUpdate.ps1')

for lf in ('de.json', 'es.json', 'fr.json', 'pt.json', 'zh-CN.json'):
    j = json.loads((p_root / 'tools/dashboard/lang' / lf).read_text(encoding='utf-8-sig'))
    if j.get('_meta', {}).get('version') != sys.argv[6]:
        sys.exit(f'WRONG _meta.version in {lf}: {j.get("_meta", {}).get("version")} != {sys.argv[6]}')

# Verify rebuilt multi-slice H.264 MFT DLL is staged, version-stamped, and CRT-free
mft_rel = 'drivers/bc250kmd/mft/amdgpu_wddm_mft_h264.dll'
mft_p = p_root / mft_rel
if not mft_p.is_file():
    sys.exit(f'MISSING {mft_p}')
mft_b = mft_p.read_bytes()
if '40.7.216.122'.encode('utf-16le') not in mft_b:
    sys.exit(f'BAD VERSION in {mft_p}')
out = subprocess.check_output(['/opt/llvm-23.1.4/bin/llvm-readobj', '--coff-imports', str(mft_p)], text=True, stderr=subprocess.DEVNULL)
imps = re.findall(r'Name:\s*(\S+)', out)
bad_imps = [i for i in imps if re.search(r'(vcruntime|msvcp|msvcr|api-ms-win-crt|zlib|libgcc|libstdc)', i, re.I)]
if bad_imps:
    sys.exit(f'BANNED IMPORTS in {mft_p}: {bad_imps}')
umd_dir = os.environ.get('UMD_DIR', '/root/ps5-v1.4-out/nagi-umd-40.7.216.122-psw12')
src_mft = pathlib.Path(umd_dir) / 'mft/amdgpu_wddm_mft_h264.dll'
# Signed DLL grows by the Authenticode PKCS#7 certificate table (~2.4 KB)
if src_mft.is_file() and not (src_mft.stat().st_size <= mft_p.stat().st_size <= src_mft.stat().st_size + 16384):
    sys.exit(f'MFT size mismatch: stick={mft_p.stat().st_size} vs umd={src_mft.stat().st_size}')
if src_mft.stat().st_size < 504000:
    sys.exit(f'MFT looks like unpatched stock DLL ({src_mft.stat().st_size} B)')
for mft_needle in (b'D3DKMTEscape', b'BC250_MFT_DISABLE_VCN'):
    if mft_needle not in mft_b:
        sys.exit(f'MISSING {mft_needle!r} in {mft_p}')

# Verify VCN 2.0.3 firmware (ps5_vcn.bin), ps5gpu.inf wiring, and bc250kmd.sys 40.7.216.1342
vcn_expect_sha = 'bbd15ab65e76178c2918e8224b6ab4ab1711f1b59d935ee131ab188a9712e596'
for vcn_p in (p_root / 'drivers/bc250kmd/ps5_vcn.bin',):
    if not vcn_p.is_file():
        sys.exit(f'MISSING {vcn_p}')
    got_sha = hashlib.sha256(vcn_p.read_bytes()).hexdigest()
    if got_sha != vcn_expect_sha:
        sys.exit(f'BAD SHA256 for {vcn_p}: {got_sha}')
inf_t = (p_root / 'drivers/bc250kmd/ps5gpu.inf').read_text(encoding='utf-8', errors='replace')
if 'ps5_vcn.bin = 1' not in inf_t or '\nps5_vcn.bin\n' not in inf_t.replace('\r\n', '\n'):
    sys.exit('ps5gpu.inf missing ps5_vcn.bin entries')
if not re.search(r'(?m)^DriverVer.*,40\.7\.216\.13(?:4[2-9]|[5-9][0-9])\b', inf_t):
    sys.exit('ps5gpu.inf DriverVer is not 40.7.216.134x-139x')
kmd_b = (p_root / 'drivers/bc250kmd/bc250kmd.sys').read_bytes()
for kmd_needle in (b'ps5_vcn.bin', b'VCN 2.0.3 ready', b'usbc child reported', b'usbc: modeset OK', b'after HDMI gate', b'usbc: link lost', b'edid-recovered', b'lt-recover', b'LT-RETRY1', b'LT-RETRY2', b'LT-FAIL', b'commit dual OK', b'P\x00s\x005\x00U\x00s\x00b\x00c\x00'):
    if kmd_needle not in kmd_b:
        sys.exit(f'MISSING {kmd_needle!r} in bc250kmd.sys')

ctrl_src = (r_root / 'installer/controller/PSWController.cpp').read_text(encoding='utf-8', errors='replace')
for needle in ('st.mute     = false;', 'MuteButton', 'controller-whitelist.txt', 'S:(ML;;NW;;;ME)'):
    if needle not in ctrl_src:
        sys.exit(f'MISSING {needle!r} in PSWController.cpp')
for ce in (p_root / 'tools/dashboard/PSWController.exe', u_root / 'payload/tools/dashboard/PSWController.exe', u_root / 'setup/payload/tools/dashboard/PSWController.exe'):
    cb = ce.read_bytes()
    for s in ('MuteButton', 'controller-whitelist.txt', 'S:(ML;;NW;;;ME)'):
        if s.encode('utf-16le') not in cb:
            sys.exit(f'MISSING {s!r} in {ce}')
for d in (p_root / 'tools/dashboard/PSWDashboard.ps1', u_root / 'payload/tools/dashboard/PSWDashboard.ps1', u_root / 'setup/payload/tools/dashboard/PSWDashboard.ps1'):
    dt = d.read_text(encoding='utf-8', errors='replace')
    for req in ('CtrlMuteToggle', 'CtrlWhitelistBtn', 'MuteButton', 'controller-whitelist.txt'):
        if req not in dt:
            sys.exit(f'MISSING {req!r} in {d}')
for su in (e_root / 'PSWSetup.ps1', u_root / 'setup/engine/PSWSetup.ps1'):
    st = su.read_text(encoding='utf-8', errors='replace')
    if "'PSWloader Controller'" not in st or '-RunLevel Highest' not in st:
        sys.exit(f'MISSING elevated PSWloader Controller task in {su}')
    if "Delay = 'PT5S'" not in st:
        sys.exit(f'MISSING PT5S PSW-BootConfirm startup delay in {su}')
    if 'journal.json.corrupt' not in st:
        sys.exit(f'MISSING v1.4.21 corrupt journal.json recovery (#154) in {su}')

# v1.4.21 P0 hotfix verification gates:
for u_needle in (b'zone %u in EMC mode 5', b'PS5 USB-C: early init'):
    if u_needle not in upl_b:
        sys.exit(f'MISSING {u_needle!r} in pswloader-upl.bin')
pwr_b = (p_root / 'drivers/ps5pwr/ps5pwr.sys').read_bytes()
for p_needle in (b'zone %u in EMC mode %u', b'usbc: boot-init', b'auto-reverted to safe display mode'):
    if p_needle not in pwr_b:
        sys.exit(f'MISSING {p_needle!r} in ps5pwr.sys')
for sc in (p_root / 'tools/selfcheck/PSWSelfCheck.ps1', u_root / 'payload/tools/selfcheck/PSWSelfCheck.ps1'):
    st = sc.read_text(encoding='utf-8', errors='replace')
    if 'FanCurveState=2' not in st or "'Fan control'" not in st:
        sys.exit(f'MISSING v1.4.21 FanCurveState healthcheck in {sc}')
for fx in (p_root / 'tools/dashboard/PSWFix.ps1', u_root / 'payload/tools/dashboard/PSWFix.ps1'):
    ft = fx.read_text(encoding='utf-8', errors='replace')
    if 'Copy & verify BEFORE removing $pendCip' not in ft:
        sys.exit(f'MISSING v1.4.21 CKS use-after-delete fix in {fx}')
for up in (u_root / 'engine/PSWUpdate.ps1',):
    ut = up.read_text(encoding='utf-8', errors='replace')
    if 'isLtscUpd' not in ut or '($SecureBootOn -or $cksReady)' not in ut or "Delay = 'PT5S'" not in ut:
        sys.exit(f'MISSING v1.4.21 CKS auto-heal / LTSC guard / PT5S BootConfirm in {up}')
for pb in (p_root / 'scripts/ps5-postboot.ps1', u_root / 'payload/tools/ps5-postboot.ps1'):
    pt = pb.read_text(encoding='utf-8', errors='replace')
    if 'postboot-kernel-revert' not in pt or 'Start-Sleep -Seconds 60' not in pt:
        sys.exit(f'MISSING v1.4.21 VERDE early watchdog in {pb}')
PY1416
}
chk "v1.4.21 UEFI r6.2.63 fan zone-1 fix, MacBook-like front USB-C, VERDE kernel watchdog, CKS Fix/Updater auto-heal & v1.4.2 features" "v1416_ok"

v1430_ok() {
  python3 - "$S" "$U" <<'PY1430'
import pathlib, sys
s_root = pathlib.Path(sys.argv[1])
u_root = pathlib.Path(sys.argv[2])
p_root = s_root / 'sources/$OEM$/$1/PSWSetup/payload'
spec_ps1 = (s_root / 'sources/$OEM$/$$/Setup/Scripts/psw-specialize.ps1').read_text(encoding='utf-8', errors='replace')

for req in ('ps5-wifiguard.exe', 'DisabledForReboot'):
    if req not in spec_ps1:
        sys.exit(f'MISSING {req!r} in psw-specialize.ps1')

for wg in (p_root / 'scripts/ps5-wifiguard.exe', u_root / 'payload/tools/ps5-wifiguard.exe', u_root / 'setup/payload/scripts/ps5-wifiguard.exe'):
    if not wg.is_file():
        sys.exit(f'MISSING {wg}')
    wgb = wg.read_bytes()
    for s in ('PSW-WifiGuard', 'DisabledForReboot'):
        if s.encode('utf-16le') not in wgb:
            sys.exit(f'MISSING {s!r} in {wg}')

for nv in (p_root / 'drivers/ps5nvmsi/ps5nvmsi.sys', u_root / 'payload/drivers/ps5nvmsi/ps5nvmsi.sys', u_root / 'setup/payload/drivers/ps5nvmsi/ps5nvmsi.sys'):
    nvb = nv.read_bytes()
    for s in ('PSW-WifiGuard', 'MtkWifiAllowStart'):
        if s.encode('utf-16le') not in nvb:
            sys.exit(f'MISSING {s!r} in {nv}')

for pwr in (p_root / 'drivers/ps5pwr/ps5pwr.sys', u_root / 'payload/drivers/ps5pwr/ps5pwr.sys'):
    pwrb = pwr.read_bytes()
    if b'hotplug: same sink replugged: reconnect pick %u queued for KMD' not in pwrb:
        sys.exit(f'MISSING HDMI same-sink reconnect hotplug fix in {pwr}')

for kmd in (p_root / 'drivers/bc250kmd/bc250kmd.sys', u_root / 'payload/drivers/bc250kmd/bc250kmd.sys'):
    kmdb = kmd.read_bytes()
    for needle in (b'ps5 hotplug: pick %lu HDMI unplugged -> disconnected %08lX',
                   b'ps5 hotplug: pick %lu same sink %s (resync 0x%08X) -> %08lX',
                   b'after HDMI hotplug reconnect'):
        if needle not in kmdb:
            sys.exit(f'MISSING {needle!r} in {kmd}')
PY1430
}
chk "v1.4.3 MediaTek Wi-Fi warm-reboot guard (OOBE + desktop), HDMI live hotplug unplug/replug & VERDE out-of-the-box modes" "v1430_ok"

v144b2_final_ok() {
  python3 - "$S" "$U" "$R" "$PWRV" "$VER" <<'PY144B2'
import hashlib, json, pathlib, re, sys
s_root, u_root, r_root = [pathlib.Path(x) for x in sys.argv[1:4]]
pwr_ver, rel_ver = sys.argv[4], sys.argv[5]
p_root = s_root / 'sources/$OEM$/$1/PSWSetup/payload'
e_root = s_root / 'sources/$OEM$/$1/PSWSetup/engine'

# 1. ps5ags DX11 fallback shims (0.0.0 driver prompt & #75) in stick + updater + manifest
man_paths = {i.get('path', '').replace('\\', '/') for i in json.loads((p_root / 'manifest.json').read_text()).get('files', [])}
for name in ('atidxx64.dll', 'atidxx32.dll'):
    rel = f'drivers/ps5ags/{name}'
    if rel not in man_paths:
        sys.exit(f'MISSING {rel} in stick manifest.json')
    for root in (p_root, u_root / 'payload'):
        fp = root / rel
        if not fp.is_file():
            sys.exit(f'MISSING {fp}')
        b = fp.read_bytes()
        if b'AmdDxExtCreate11' not in b or 'PSWloader'.encode('utf-16le') not in b:
            sys.exit(f'INVALID ps5ags shim {fp}')
for sp in (e_root / 'PSWSetup.ps1', u_root / 'engine/PSWUpdate.ps1', p_root / 'scripts/ps5-postboot.ps1', u_root / 'payload/tools/ps5-postboot.ps1', p_root / 'tools/selfcheck/PSWWatch.ps1', u_root / 'payload/tools/selfcheck/PSWWatch.ps1', p_root / 'tools/dashboard/PSWFix.ps1', u_root / 'payload/tools/dashboard/PSWFix.ps1'):
    if 'drivers\\ps5ags' not in sp.read_text(encoding='utf-8', errors='replace'):
        sys.exit(f'MISSING ps5ags sync in {sp}')

# 2. ps5pwr DriverVer matches spec
for inf in (p_root / 'drivers/ps5pwr/ps5pwr.inf', u_root / 'payload/drivers/ps5pwr/ps5pwr.inf'):
    if not re.search(rf'(?m)^DriverVer.*,({re.escape(pwr_ver)})\b', inf.read_text(encoding='utf-8', errors='replace')):
        sys.exit(f'ps5pwr.inf DriverVer != {pwr_ver}: {inf}')

# 3. KMD 0038..0041 HDR10 + VRR markers
for kmd in (p_root / 'drivers/bc250kmd/bc250kmd.sys', u_root / 'payload/drivers/bc250kmd/bc250kmd.sys'):
    kb = kmd.read_bytes()
    for needle in (b'usbc: vrr armed', b'HDR10 SDP emitted', b'dpaudio'):
        if needle not in kb:
            sys.exit(f'MISSING KMD marker {needle!r} in {kmd}')

# 4. Thermal Manager v1.19.4 (adaptive zero-regression CPU/GPU controller + verified SMU Tmax 90/85 C)
for tm in (p_root / 'scripts/ps5-thermal-manager.ps1', u_root / 'payload/tools/thermal/ps5-thermal-manager.ps1'):
    tt = tm.read_text(encoding='utf-8', errors='replace')
    for req in ('v1.19.4', 'adaptive_gpu_bound', 'adaptive_balanced', 'Set-SmuTempLimits', '$brLow -ge 8', '$brElapsed -ge 30'):
        if req not in tt:
            sys.exit(f'MISSING {req!r} in {tm}')

# 5. Fullscreen background pauses, idle CPU throttle, MESA 8G cache, Support project label
for dash in (p_root / 'tools/dashboard/PSWDashboard.ps1', u_root / 'payload/tools/dashboard/PSWDashboard.ps1'):
    dt = dash.read_text(encoding='utf-8', errors='replace')
    for req in ('Support project', 'CtrlLiveTimer', 'DispTimer', 'DynTimer'):
        if req not in dt:
            sys.exit(f'MISSING {req!r} in {dash}')
    for bad in ('supporters edition', 'smoothbridge', 'psw_supporter'):
        if bad in dt.lower():
            sys.exit(f'LEAK {bad!r} in {dash}')
for ww in (p_root / 'tools/selfcheck/PSWWatch.ps1', u_root / 'payload/tools/selfcheck/PSWWatch.ps1'):
    if 'PswWatchQuns' not in ww.read_text(encoding='utf-8', errors='replace'):
        sys.exit(f'MISSING PswWatchQuns fullscreen guard in {ww}')
for du in (p_root / 'tools/selfcheck/PSWDiagUpload.ps1', u_root / 'payload/tools/selfcheck/PSWDiagUpload.ps1'):
    if 'PswDiagQuns' not in du.read_text(encoding='utf-8', errors='replace'):
        sys.exit(f'MISSING PswDiagQuns fullscreen guard in {du}')
for mc in (e_root / 'PSWSetup.ps1', u_root / 'engine/PSWUpdate.ps1'):
    if "MESA_SHADER_CACHE_MAX_SIZE', '8G'" not in mc.read_text(encoding='utf-8', errors='replace'):
        sys.exit(f'MISSING MESA_SHADER_CACHE_MAX_SIZE=8G in {mc}')
ctrl_src = (r_root / 'installer/controller/PSWController.cpp').read_text(encoding='utf-8', errors='replace')
if 'devices.empty() ? 1000ULL : 80ULL' not in ctrl_src:
    sys.exit('MISSING idle poll throttle in PSWController.cpp')

# 6. Stock Smooth desktop shell (fursonek/smooth v0.6.0, unmodified, NO PSWloader bar)
smooth_sha = 'bf679294d0c67624f6a3b18cb7696f0d0abe8dab573194613a09f0adfe42cfc8'
for sm in (p_root / 'tools/dashboard/smooth.exe', u_root / 'payload/tools/dashboard/smooth.exe'):
    if not sm.is_file():
        sys.exit(f'MISSING {sm}')
    got_sha = hashlib.sha256(sm.read_bytes()).hexdigest()
    if got_sha != smooth_sha:
        sys.exit(f'BAD SHA256 for {sm}: {got_sha} != {smooth_sha}')
for dash in (p_root / 'tools/dashboard/PSWDashboard.ps1', u_root / 'payload/tools/dashboard/PSWDashboard.ps1'):
    dt = dash.read_text(encoding='utf-8', errors='replace')
    if "Title = 'Smooth desktop shell'" not in dt:
        sys.exit(f'MISSING Smooth desktop shell toggle in {dash}')
    if 'if (Test-PswSmoothEnabled) {' in dt:
        sys.exit(f'OLD hidden Smooth toggle gate still present in {dash}')
    if 'Sync-PswSmoothSeed' not in dt or 'Show-SmoothPromptModal' not in dt:
        sys.exit(f'MISSING Sync-PswSmoothSeed or Show-SmoothPromptModal in {dash}')
upd_exe = u_root / f'PSWUpdater-{rel_ver}.exe'
if not upd_exe.is_file() or 'Use Smooth as your desktop shell?'.encode('utf-16le') not in upd_exe.read_bytes():
    sys.exit(f'MISSING Smooth prompt in {upd_exe}')
ui_exe = s_root / 'PSW/pswui.exe'
if not ui_exe.is_file() or 'github.com/fursonek/smooth'.encode('utf-16le') not in ui_exe.read_bytes() or 'Use Smooth as your desktop shell?'.encode('utf-16le') not in ui_exe.read_bytes():
    sys.exit(f'MISSING Smooth prompt in {ui_exe}')

# 7. #173 WoW D3D12 (vkd3d-proton 0004), DXVK host-swap (0002) & m_resourceMap UAF fix (0003) + M14C v3 config hashes
import struct
def _pe_auth_sha256(path: pathlib.Path) -> bytes:
    data = path.read_bytes()
    pe_off = struct.unpack_from('<I', data, 0x3C)[0]
    num_sec = struct.unpack_from('<H', data, pe_off + 6)[0]
    opt_sz = struct.unpack_from('<H', data, pe_off + 20)[0]
    opt_off = pe_off + 24
    magic = struct.unpack_from('<H', data, opt_off)[0]
    checksum_off = opt_off + 64
    cert_dd_off = opt_off + (144 if magic == 0x20B else 128)
    size_of_headers = struct.unpack_from('<I', data, opt_off + 60)[0]
    cert_rva, cert_sz = struct.unpack_from('<II', data, cert_dd_off)
    h = hashlib.sha256()
    h.update(data[0:checksum_off])
    h.update(data[checksum_off + 4:cert_dd_off])
    h.update(data[cert_dd_off + 8:size_of_headers])
    sec_off = opt_off + opt_sz
    secs = []
    for i in range(num_sec):
        sz_raw, ptr_raw = struct.unpack_from('<II', data, sec_off + i * 40 + 16)
        if sz_raw > 0:
            secs.append((ptr_raw, sz_raw))
    secs.sort(key=lambda x: x[0])
    sum_bytes = size_of_headers
    for ptr_raw, sz_raw in secs:
        h.update(data[ptr_raw:ptr_raw + sz_raw])
        sum_bytes += sz_raw
    extra_end = len(data) - cert_sz if (cert_rva > 0 and cert_sz > 0) else len(data)
    if extra_end > sum_bytes:
        h.update(data[sum_bytes:extra_end])
    return h.digest()

nagi_patches = pathlib.Path('/root/nagi-ps5-patches/patches/umd')
for pat_glob, label in [
    ('vkd3d-proton/0004-*.patch', '#173 vkd3d-proton 0004'),
    ('vkd3d-proton/0005-*.patch', 'vkd3d-proton 0005 VRS Tier 2 / FL 12_2'),
    ('dxvk/0002-*.patch', 'DXVK 0002 host-swap fix'),
    ('dxvk/0003-*.patch', 'DXVK 0003 m_resourceMap UAF fix'),
    ('dxvk/0004-*.patch', 'DXVK 0004 eliminate host-swap thrashing'),
    ('dxvk/0005-*.patch', 'DXVK 0005 cap emergency eviction batch'),
    ('dxvk/0006-*.patch', 'DXVK 0006 cold-only non-local/RAM pressure eviction'),
    ('dxvk/0007-*.patch', 'DXVK 0007 synthesize GS stream-output signature'),
]:
    if not list(nagi_patches.glob(pat_glob)):
        sys.exit(f'MISSING patch {label} ({pat_glob})')
handoff_c = (r_root / 'firmware/handoff.c').read_text(encoding='utf-8', errors='replace')
if 'ps5_tmr_discover' not in handoff_c or 'tmr_base_reclaimed' not in handoff_c:
    sys.exit('MISSING ps5-tmr-reclaim (ps5_tmr_discover / tmr_base_reclaimed) in firmware/handoff.c')

umd_stage = pathlib.Path('/root/ps5-v1.4-out/nagi-umd-40.7.216.122-psw12')
for root in (p_root / 'drivers/bc250kmd', u_root / 'payload/drivers/bc250kmd'):
    for cfg_rel, dxvk_rel, radv_rel in (
        ('d3d11/amdgpu_wddm_d3d11.config', 'd3d11/amdgpu_wddm_dxvk.dll', 'd3d11/amdgpu_wddm_radv_d3d11.dll'),
        ('wow64/d3d11/amdgpu_wddm_d3d1132.config', 'wow64/d3d11/amdgpu_wddm_dxvk32.dll', 'wow64/d3d11/amdgpu_wddm_radv_d3d1132.dll'),
    ):
        cfg_p, dxvk_p, radv_p = root / cfg_rel, root / dxvk_rel, root / radv_rel
        b = cfg_p.read_bytes()
        if len(b) != 132 or b[:4] != b'M14C':
            sys.exit(f'BAD M14C config {cfg_p}')
        ver = struct.unpack_from('<I', b, 4)[0]
        if ver >= 3:
            want_dxvk = _pe_auth_sha256(dxvk_p)
            want_radv = _pe_auth_sha256(radv_p)
        else:
            want_dxvk = hashlib.sha256(dxvk_p.read_bytes()).digest()
            want_radv = hashlib.sha256(radv_p.read_bytes()).digest()
        if b[68:100] != want_dxvk or b[100:132] != want_radv:
            sys.exit(f'M14C hash mismatch in {cfg_p}')
    for rel in ('d3d11/amdgpu_wddm_dxvk.dll', 'wow64/d3d11/amdgpu_wddm_dxvk32.dll', 'd3d12/amdgpu_wddm_vkd3d.dll', 'wow64/d3d12/amdgpu_wddm_vkd3d32.dll'):
        if _pe_auth_sha256(root / rel) != _pe_auth_sha256(umd_stage / rel):
            sys.exit(f'UMD PE mismatch vs staging for {root / rel}')

# 8. Restart to GameOS (ps5pwr 1.36.51.0 IOCTL 0x919, CLI, PowerApply, Dashboard & 5 lang files)
pwr_c = (r_root / 'drivers/ps5pwr/ps5pwr.c').read_text(encoding='utf-8', errors='replace')
if 'IOCTL_PS5PWR_REBOOT_GAMEOS' not in pwr_c or pwr_c.count('!force_gameos && NT_SUCCESS(fw_var(L"PswWarmReentry"') < 3:
    sys.exit('MISSING IOCTL_PS5PWR_REBOOT_GAMEOS or 3x !force_gameos gates in ps5pwr.c')
for f_p, tok in [
    (p_root / 'tools/ps5pwr/ps5pwr.ps1', 'REBOOT_GAMEOS = 0x8002a464'),
    (u_root / 'payload/tools/ps5pwr/ps5pwr.ps1', 'REBOOT_GAMEOS = 0x8002a464'),
    (p_root / 'tools/dashboard/PSWPowerApply.ps1', 'rebootGameOS'),
    (u_root / 'payload/tools/dashboard/PSWPowerApply.ps1', 'rebootGameOS'),
    (p_root / 'tools/dashboard/PSWDashboard.ps1', 'Restart to GameOS'),
    (u_root / 'payload/tools/dashboard/PSWDashboard.ps1', 'Restart to GameOS'),
]:
    if tok not in f_p.read_text(encoding='utf-8', errors='replace'):
        sys.exit(f'MISSING {tok!r} in {f_p}')
for lf in ('de.json', 'es.json', 'fr.json', 'pt.json', 'zh-CN.json'):
    for base in (p_root / 'tools/dashboard/lang', u_root / 'payload/tools/dashboard/lang'):
        lp = base / lf
        jd = json.loads(lp.read_text(encoding='utf-8'))
        if 'Restart to GameOS' not in jd:
            sys.exit(f'MISSING Restart to GameOS translation in {lp}')
PY144B2
}
chk "v1.4.4 pack (ps5ags 0.0.0/#75, #173 vkd3d 0004/0005 FL12_2, DXVK 0002..0007 + M14C, Restart to GameOS ps5pwr $PWRV, KMD HDR10/VRR, TM v1.19.4 adaptive, idle CPU, fullscreen pauses, MESA 8G, Support project, stock Smooth, zero leaks)" "v144b2_final_ok"

echo "== PowerShell (parser, Register-Task arguments, code in comments)"
mapfile -t PS < <(find "$S" "$U" -name '*.ps1' | sort)
out=$(pwsh -NoProfile -File "$R/v1.3-beta/installer/psparse.ps1" -Files "${PS[@]}" 2>&1)
if [ -z "$out" ]; then ok "${#PS[@]} scripts clean"; else echo "$out" | head; bad "PowerShell check"; fi

chk "No one-shot GitHub issue-answer workflows in .github/workflows/" "[ ! -f '$R/.github/workflows/moderate-issues.yml' ] && [ ! -f '$R/.github/workflows/release-close-issues.yml' ]"
chk "Release notes template & validator self-test (docs/release-notes-template.md + tools/check-release-notes.py)" "[ -f '$R/docs/release-notes-template.md' ] && [ -f '$R/tools/check-release-notes.py' ] && python3 '$R/tools/check-release-notes.py' --self-test"
RN_FILE="${RELEASE_NOTES_FILE:-$(dirname "$ELF")/RELEASE_NOTES.md}"
if [ -f "$RN_FILE" ]; then
  RN_CH="main"; [[ "$VER" == *-beta.* ]] && RN_CH="beta"
  chk "RELEASE_NOTES.md matches human schema ($VER / $RN_CH)" "python3 '$R/tools/check-release-notes.py' '$RN_FILE' --version '$VER' --channel '$RN_CH'"
fi

exit $fail
