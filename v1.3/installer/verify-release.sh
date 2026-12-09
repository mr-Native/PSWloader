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
chk "PSWloader.elf.json stamped $VER ($RELEASE_DATE)" "grep -q '\"version\": \"$VER\"' '$R/pswloader/PSWloader.elf.json' && grep -q '\"last_update\": \"$RELEASE_DATE\"' '$R/pswloader/PSWloader.elf.json'"
chk "Get-PswSecurityStatus.ps1 stamped PSWloader $VER" "grep -q \"PSWloader $VER\" '$P/scripts/Get-PswSecurityStatus.ps1'"
chk "all lang/*.json stamped $VER" "python3 -c 'import json,pathlib,sys; ps=list((pathlib.Path(sys.argv[1])/\"tools/dashboard/lang\").glob(\"*.json\")); sys.exit(0 if ps and all(json.loads(p.read_text())[\"_meta\"][\"version\"]==sys.argv[2] for p in ps) else 1)' '$P' '$VER'"
chk "no stale v1.3.3/v1.3.31/v1.3-beta active strings in stick/updater" "python3 -c '
import pathlib, re, sys
bad = []
rx = re.compile(r\"v1\\.3\\.3(?![0-9])|v1\\.3\\.3-r2|v1\\.3\\.31|v1\\.3-beta|r6\\.2\\.1[0-5]\\b|0\\.7\\.216\\.124[0-8]|1\\.35\\.[01]\\.0|1\\.0\\.30\\.0|1\\.0\\.12\\.0\")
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
chk "stick UPL = $FW build with PSWloader $VER branding (ASCII + UTF-16LE)" "cmp -s '$S/PSW/pswloader-upl.bin' '$UPL' && grep -aq 'PSWFWREV:$FWRE' '$UPL' && grep -aq 'PSWloader $VER' '$UPL' && python3 -c 'import pathlib,sys; b=pathlib.Path(sys.argv[1]).read_bytes(); sys.exit(0 if (\"PSWloader \"+sys.argv[2]).encode(\"utf-16le\") in b else 1)' '$UPL' '$VER'"
chk "stick stage 1 = PSWLDR build, no lab identity" "cmp -s '$S/PSW/pswloader-kernel.bin' '$ST1' && ! grep -aq '$OLDID' '$ST1'"
chk "ELF embeds this exact UPL ($FW) + stage 1" "python3 -c \"import sys;e=open('$ELF','rb').read();sys.exit(0 if open('$UPL','rb').read() in e and open('$ST1','rb').read() in e and '$OLDID'.encode() not in e else 1)\""
chk "ELF FW < 0x0800 (7.61 #36) 3 GiB VRAM safe default & 6 GiB on 8.xx+ (NO 1 GB default)" "grep -q 'vram_default = (fw < 0x0800) ? (3ULL << 30) : (6ULL << 30)' '$R/pswloader/pswloader-v1.3-from-upstream-14276a7.patch' && grep -aq '$RELEASE_DATE' '$ELF'"
chk "GameOS -> Windows BT pairing RAM handoff in ELF patch + UPL (PswBtPairings)" "grep -q 'stage_bluetooth_pairings_ram' '$R/pswloader/pswloader-v1.3-from-upstream-14276a7.patch' && python3 -c 'import pathlib,sys; b=pathlib.Path(sys.argv[1]).read_bytes(); sys.exit(0 if \"PswBtPairings\".encode(\"utf-16le\") in b else 1)' '$UPL'"
chk "updater firmware = stick firmware" "cmp -s '$U/payload/firmware/pswloader-upl.bin' '$UPL' && cmp -s '$U/payload/firmware/pswloader-kernel.bin' '$ST1'"

echo "== anti-1GB-UMA & lab-verified GPU / CS2 DX11 + Vulkan fixes"
chk "KMD is NOT blacklisted (no 1 GB UMA bc250kmd-1250, no legacy v1.3 bc250kmd-1233)" "psw_check_kmd_not_blacklisted '$KS' && psw_check_kmd_not_blacklisted '$P/drivers/bc250kmd/bc250kmd.sys'"
chk "GPU driver $KV = build, INF stamped, 40-CU capable" "same_unsigned '$P/drivers/bc250kmd/bc250kmd.sys' '$KS' && grep -q '^DriverVer.*,$KV' '$P/drivers/bc250kmd/ps5gpu.inf' && grep -aq 'caps from the registers' '$KS' && grep -aq 'ps5-uptime' '$KS'"
chk "GPU driver $KV has PS5 split-pipe plane formats, DestroyAllocation restore & PS5 cursor (#99)" "grep -aq 'ps5 pipes: plane formats' '$KS' && grep -aq 'PS5 DirectFlip handshake' '$KS' && grep -aq 'PS5 DestroyAllocation firmware restore' '$KS' && grep -aq 'cursor: prepare setting' '$KS'"
chk "ps5gpu.inf [SourceDisksFiles] 100% present in stick & updater (#69/#68/#67/#64/#45)" "inf_sources_ok '$P/drivers/bc250kmd' && inf_sources_ok '$U/payload/drivers/bc250kmd'"
chk "manifest: every drivers/bc250kmd file listed (incl. mft + adl)" "python3 -c 'import json,pathlib,sys; p=pathlib.Path(sys.argv[1]); d=json.loads((p/\"manifest.json\").read_text()); have={i[\"path\"].replace(\"\\\\\",\"/\") for i in d[\"files\"]}; miss=[f.relative_to(p).as_posix() for f in (p/\"drivers/bc250kmd\").rglob(\"*\") if f.is_file() and f.relative_to(p).as_posix() not in have]; sys.exit(0 if not miss else 1)' '$P'"
chk "d3d11 M14C v2 configs match signed dxvk + radv SHA-256 (x64+x86)" "python3 -c 'import hashlib,pathlib,sys; b=pathlib.Path(sys.argv[1])/\"drivers/bc250kmd\"; ok=all((b/c).read_bytes()[:8]==b\"M14C\x02\x00\x00\x00\" and (b/c).read_bytes()[68:100]==hashlib.sha256((b/d).read_bytes()).digest() and (b/c).read_bytes()[100:132]==hashlib.sha256((b/r).read_bytes()).digest() for c,d,r in ((\"d3d11/amdgpu_wddm_d3d11.config\",\"d3d11/amdgpu_wddm_dxvk.dll\",\"d3d11/amdgpu_wddm_radv_d3d11.dll\"),(\"wow64/d3d11/amdgpu_wddm_d3d1132.config\",\"wow64/d3d11/amdgpu_wddm_dxvk32.dll\",\"wow64/d3d11/amdgpu_wddm_radv_d3d1132.dll\"))); sys.exit(0 if ok else 1)' '$P'"
chk "all 16 x64+WoW64 UMD DLLs stamped VS_VERSION_INFO $UMDV (CS2 DX11/Vulkan fix)" "for dll in desktop/bc250d3d_router.dll d3d11/amdgpu_wddm_d3d11.dll d3d11/amdgpu_wddm_dxvk.dll d3d11/amdgpu_wddm_radv_d3d11.dll d3d12/amdgpu_wddm_d3d12.dll d3d12/amdgpu_wddm_vkd3d.dll d3d12/amdgpu_wddm_radv_d3d12.dll vulkan/vulkan_radeon.dll wow64/desktop/bc250d3d_router32.dll wow64/d3d11/amdgpu_wddm_d3d1132.dll wow64/d3d11/amdgpu_wddm_dxvk32.dll wow64/d3d11/amdgpu_wddm_radv_d3d1132.dll wow64/d3d12/amdgpu_wddm_d3d1232.dll wow64/d3d12/amdgpu_wddm_vkd3d32.dll wow64/d3d12/amdgpu_wddm_radv_d3d1232.dll wow64/vulkan/vulkan_radeon32.dll; do pe_file_version '$P/drivers/bc250kmd/'\"\$dll\" '$UMDV' || exit 1; done"
if [ -n "$UMD" ]; then
  chk "GPU UMDs match patched CS2/DX12U/SteamVR build (x64+WoW64)" "for dll in desktop/bc250d3d_router.dll d3d11/amdgpu_wddm_d3d11.dll d3d11/amdgpu_wddm_dxvk.dll d3d11/amdgpu_wddm_radv_d3d11.dll d3d12/amdgpu_wddm_d3d12.dll d3d12/amdgpu_wddm_vkd3d.dll d3d12/amdgpu_wddm_radv_d3d12.dll vulkan/vulkan_radeon.dll wow64/d3d11/amdgpu_wddm_d3d1132.dll wow64/d3d11/amdgpu_wddm_dxvk32.dll wow64/d3d11/amdgpu_wddm_radv_d3d1132.dll wow64/vulkan/vulkan_radeon32.dll; do same_pe '$P/drivers/bc250kmd/'\"\$dll\" '$UMD/'\"\$dll\" || exit 1; done"
fi
chk "DX11/Vulkan/SteamVR patches tracked in gpu/" "test -f '$R/gpu/dxvk-nonlocal-no-budget-wall-b54b9402.patch' && test -f '$R/gpu/radv-wddm2-vram-budget-a55f1b50.patch' && test -f '$R/gpu/radv-wddm2-vram-budget-e52641e8.patch' && test -f '$R/gpu/d3d11-shared-buffer-steamvr-0.7.216.112.patch'"
chk "no broken UMA commit-limit / MPO / DirectFlipFront=0 / single_queue overrides" "grep -q \"Remove-ItemProperty.*SystemPartitionCommitLimitPercentage\" '$U/engine/PSWUpdate.ps1' && grep -q \"'EnableSharedResidency', 1\\|'EnableSharedResidency' -Value 1\" '$U/engine/PSWUpdate.ps1' && ! grep -q \"Set-RegValue.*OverlayTestMode.*5\" '$E/PSWSetup.ps1' && ! grep -q \"Set-RegValue.*DirectFlipFront.*0\" '$E/PSWSetup.ps1'"

echo "== issue-specific generic fixes (#69 USB-SSD ESP, #58 BootLoopGuard, #108 CKS eligibility & accuracy)"
chk "#69 psw-specialize.ps1 3-stage USB-SSD ESP creation" "grep -q 'set id=c12a7328-f81f-11d2-ba4b-00a0c93ec93b override' '$SPEC_PS1' && grep -q 'Resize-Partition' '$SPEC_PS1' && grep -q 'New-Partition' '$SPEC_PS1'"
chk "#69 PSWSelfCheck.ps1 Boot partition check + PSWFix.ps1 Fix-BootPart" "grep -q \"'Boot partition'\" '$P/tools/selfcheck/PSWSelfCheck.ps1' && grep -q 'function Fix-BootPart' '$P/tools/dashboard/PSWFix.ps1'"
chk "#58 BootLoopGuard Code 43 recovery (unconditional postboot + updater reset)" "grep -q 'if (\$gpu.Count -and \$gpu\[0\].Status -ne '\''OK'\'')' '$P/scripts/ps5-postboot.ps1' && ! grep -q 'elseif (\$gpu.Count -and \$gpu\[0\].Status -ne '\''OK'\'')' '$P/scripts/ps5-postboot.ps1' && grep -q 'reset BootLoopGuard UnconfirmedStarts=0' '$U/engine/PSWUpdate.ps1'"
chk "#108 CKS licensing check in SelfCheck/Dashboard/Postboot/PSWSetup/Specialize + Fix-CksPolicy" "grep -q 'CustomKernelSigners' '$P/tools/selfcheck/PSWSelfCheck.ps1' && grep -q 'CustomKernelSigners' '$P/tools/dashboard/PSWDashboard.ps1' && ! grep -q 'if (-not \$cksOk -and \$sbOn -and -not \$tsOn)' '$P/tools/dashboard/PSWDashboard.ps1' && grep -q 'CustomKernelSigners' '$P/scripts/ps5-postboot.ps1' && grep -q 'CustomKernelSigners' '$E/PSWSetup.ps1' && grep -q 'CustomKernelSigners' '$SPEC_PS1' && grep -q 'function Fix-CksPolicy' '$P/tools/dashboard/PSWFix.ps1'"
chk "#108 pswcks.exe pre-April-2026 CKS eligibility gate & --deploy in psw-install.cmd" "grep -aq 'cks-pending' '$S/PSW/pswcks.exe' && grep -q 'pswcks.exe.*--deploy' '$S/PSW/psw-install.cmd'"
chk "#108 PSWSetup.ps1 clamps clock past NotBefore before checking shipped .cat" "grep -q 'NotBefore.AddHours' '$E/PSWSetup.ps1' && grep -q 'local driver signing' '$P/tools/selfcheck/PSWSelfCheck.ps1'"
chk "#109 Safe display rescue detection & 1-click restore (SelfCheck, PSWFix, PSWDisplay, Dashboard)" "grep -q \"'Display mode'\" '$P/tools/selfcheck/PSWSelfCheck.ps1' && grep -q 'function Fix-DisplayMode' '$P/tools/dashboard/PSWFix.ps1' && grep -q 'Ps5EdidDescriptor' '$P/tools/dashboard/PSWDisplay.ps1' && grep -q 'Safe display mode active' '$P/tools/dashboard/PSWDashboard.ps1'"

echo "== stick (new installation)"
chk "version.json $VER (releaseDate $RELEASE_DATE)" "grep -q '\"version\": \"$VER\"' '$P/version.json' && grep -q '\"releaseDate\": \"$RELEASE_DATE\"' '$P/version.json'"
chk "PSWSetup $SPEC_PSWSETUP_VER + CKS patch (test signing off)" "grep -q \"SetupVersion = '$SPEC_PSWSETUP_VER'\" '$E/PSWSetup.ps1' && grep -q 'TestSigningOff' '$E/PSWSetup.ps1' && ! grep -q \"@('testsigning', 'on'\" '$E/PSWSetup.ps1'"
chk "PSWSetup components Tpm + NetMsi" "grep -q '^\$Comp.Tpm = ' '$E/PSWSetup.ps1' && grep -q '^\$Comp.NetMsi = ' '$E/PSWSetup.ps1'"
chk "PowerPlan: no PROCTHROTTLEMAX, MIN 5" "! grep -q \"'PROCTHROTTLEMAX', 100\" '$E/PSWSetup.ps1' && grep -q \"'PROCTHROTTLEMIN', 5\" '$E/PSWSetup.ps1'"
chk "manifest: all hashes + ps5tpm" "manifest_ok '$P/manifest.json' '$TPM'"
chk "ThermalManager = repo" "cmp -s '$P/scripts/ps5-thermal-manager.ps1' '$R/thermal/ps5-thermal-manager.ps1'"
for d in "$S/PSW/drivers/ps5nvmsi" "$S/PSW/drivers/installdrivers/ps5nvmsi" "$P/drivers/ps5nvmsi"; do
  chk "ps5nvmsi $SPEC_PS5NVMSI_VER in ${d#$S/}" "same_unsigned '$d/ps5nvmsi.sys' '$NVMSI_OUT/ps5nvmsi.sys' && grep -q '$SPEC_PS5NVMSI_VER' '$d/ps5nvmsi.inf'"
done
chk "ps5pwr $PWRV = this build" "same_unsigned '$P/drivers/ps5pwr/ps5pwr.sys' '$PWRS' && grep -q '$PWRV' '$P/drivers/ps5pwr/ps5pwr.inf'"
chk "ps5wifi $PS5WIFI_VER = this build (IW620 HE fix + zero TX BA timeout)" "same_unsigned '$P/drivers/ps5wifi/ps5wifi.sys' '$R/drivers/ps5wifi/out/ps5wifi.sys' && grep -q '$PS5WIFI_VER' '$P/drivers/ps5wifi/ps5wifi.inf'"
chk "ps5gbe $PS5GBE_VER = this build (802.1Q VLAN RX fix)" "same_unsigned '$P/drivers/ps5gbe/ps5gbe.sys' '$R/drivers/ps5gbe/out/ps5gbe.sys' && grep -q '$PS5GBE_VER' '$P/drivers/ps5gbe/ps5gbe.inf'"
chk "ps5btx $PS5BTX_VER = this build (IW620 LE mask + link-key fix)" "same_unsigned '$P/drivers/ps5btx/ps5btx.sys' '$R/drivers/ps5btx/out/ps5btx.sys' && grep -q '$PS5BTX_VER' '$P/drivers/ps5btx/ps5btx.inf'"
chk "selfcheck expects $VER, $FW, GPU $KV, ps5pwr $PWRV, gbe $PS5GBE_VER, wifi $PS5WIFI_VER, btx $PS5BTX_VER" "f=\"\$(find '$P/tools/selfcheck' -name PSWSelfCheck.ps1)\"; grep -q \"relVer = '$VER'\" \"\$f\" && grep -q \"bc250kmd = '$KV'; ps5pwr = '$PWRV'; ps5gbe = '$PS5GBE_VER'; ps5wifi = '$PS5WIFI_VER'\" \"\$f\" && grep -q \"ps5btx = '$PS5BTX_VER'\" \"\$f\" && grep -q '$FW' \"\$f\""
chk "ps5-linux ports in postboot (MT7921/22/25 no-PS, BT sync, HW RTC offline sync)" "grep -q 'DEV_(7961|7921|7922|7925|0608|0616)' '$P/scripts/ps5-postboot.ps1' && grep -q 'PSWBluetoothSync.ps1' '$P/scripts/ps5-postboot.ps1' && grep -q 'RtcUtcEpoch' '$P/scripts/ps5-postboot.ps1'"
chk "status window names Tpm/NetMsi" "grep -q \"NetMsi = 'Wi-Fi interrupts'\" \"\$(find '$S/sources' -name psw-firstlogin-status.ps1 | head -1)\""

echo "== updater ($SPEC_MIN_INSTALLED -> $VER)"
chk "payload version.json $VER, minInstalled $SPEC_MIN_INSTALLED" "grep -q '\"version\": \"$VER\"' '$U/payload/version.json' && grep -q '\"minInstalled\": \"$SPEC_MIN_INSTALLED\"' '$U/payload/version.json'"
chk "PSWUpdate = repo, runs Tpm + NetMsi" "cmp -s '$U/engine/PSWUpdate.ps1' '$R/installer/updater/PSWUpdate.ps1' && grep -q 'Cmos,Tpm,NetMsi,Names' '$U/engine/PSWUpdate.ps1'"
if [ "$ELF_REQUIRED" = "1" ]; then
  chk "PSWloader.elf replacement requested (payloadChanged true)" "grep -q '\"payloadChanged\": true' '$U/payload/version.json' && grep -q '\"payloadChanged\": true' '$P/version.json'"
else
  chk "no PSWloader.elf replacement asked (payloadChanged false)" "grep -q '\"payloadChanged\": false' '$U/payload/version.json' && grep -q '\"payloadChanged\": false' '$P/version.json'"
fi
chk "PSWUpdate checks minInstalled & resets display config once" "grep -q 'MinInstalled' '$U/engine/PSWUpdate.ps1' && grep -q 'GraphicsDrivers.Configuration' '$U/engine/PSWUpdate.ps1'"
chk "PSWUpdater-$VER.exe checks minInstalled & hands over to Dashboard" "grep -aq 'minInstalled' '$U/PSWUpdater-$VER.exe' && grep -aq 'asInvoker' '$U/PSWUpdater-$VER.exe' && grep -aq 'U.p.d.L.o.c.a.l.V.e.r.s.i.o.n' '$U/PSWUpdater-$VER.exe'"
chk "setup engine = stick engine" "cmp -s '$U/setup/engine/PSWSetup.ps1' '$E/PSWSetup.ps1'"
chk "setup manifest: hashes + ps5tpm + ps5nvmsi" "manifest_ok '$U/setup/payload/manifest.json' '$TPM,drivers/ps5nvmsi/ps5nvmsi.sys'"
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
chk "update worker + screen in payload = repo, in manifest" "cmp -s '$P/tools/dashboard/PSWUpdateRun.ps1' '$R/installer/updater/PSWUpdateRun.ps1' && cmp -s '$P/tools/dashboard/PSWUpdateScreen.ps1' '$R/installer/updater/PSWUpdateScreen.ps1' && grep -q 'tools/dashboard/PSWUpdateRun.ps1' '$P/manifest.json' && grep -q 'tools/dashboard/PSWUpdateScreen.ps1' '$P/manifest.json'"
chk "PSWSetup registers task PSWloader Update (kept while running)" "grep -q \"n = 'PSWloader Update'\" '$E/PSWSetup.ps1' && grep -q 'is running - kept as it is' '$E/PSWSetup.ps1'"
chk "Dashboard update flow + event bridge + update check" "grep -q 'PswDashEvents.Watch' '$P/tools/dashboard/PSWDashboard.ps1' && grep -q 'Start-UpdInstall' '$P/tools/dashboard/PSWDashboard.ps1' && grep -q 'opened the Dashboard on Updates' '$U/engine/PSWUpdateCheck.ps1'"
chk "natural pre-release version ordering (r10 > r9) in Dashboard & Updater" "grep -qF '\\d+|\\D+' '$P/tools/dashboard/PSWDashboard.ps1' && grep -qF '\\d+|\\D+' '$U/payload/tools/dashboard/PSWDashboard.ps1' && grep -qF '\\d+|\\D+' '$U/engine/PSWUpdate.ps1' && grep -qF '\\d+|\\D+' '$P/tools/dashboard/PSWUpdateRun.ps1' && grep -qF '\\d+|\\D+' '$U/payload/tools/dashboard/PSWUpdateRun.ps1' && grep -qF '\\d+|\\D+' '$U/engine/PSWUpdateCheck.ps1'"
for d in "$P" "$U/payload"; do
  chk "Dashboard CuUnlock switch + PowerApply in ${d#$(dirname "$S")/}" "grep -q 'x:Name=\"CuUnlock\"' '$d/tools/dashboard/PSWDashboard.ps1' && grep -q 'cuUnlock' '$d/tools/dashboard/PSWPowerApply.ps1'"
done
chk "What's new permanently disabled (v1.17)" "grep -q '\\\$showNews = \\\$false' '$P/scripts/psw-welcome.ps1'"
chk "H.264 MFT COM + MediaFoundation registration (no broken regsvr32; self-heal + 1-click Fix-Pcvr)" "! grep -q 'regsvr32.*mft' '$E/PSWSetup.ps1' '$U/engine/PSWUpdate.ps1' && grep -q 'Bc250BuildMftRegistration' '$E/PSWSetup.ps1' && grep -q 'Bc250BuildMftRegistration' '$U/engine/PSWUpdate.ps1' && grep -q 'Bc250BuildMftRegistration' '$P/tools/selfcheck/PSWWatch.ps1' && grep -q 'A32438F0-0D79-4CA9-A5BF-9F3C80837253' '$P/tools/selfcheck/PSWSelfCheck.ps1' && grep -q 'Fix-Pcvr' '$P/tools/dashboard/PSWFix.ps1'"
chk "WinPE PS5 Pro USB3 SSD stall fixes (adapter/PnP USB detection, BOT+port cycle, installer UASP->BOT switchstick, detached RAM reboot, PCIe ASPM/USB suspend off, pswcks hive lock guard)" "grep -q 'DisableSelectiveSuspend' '$S/PSW/psw-drivers.cmd' && grep -q 'ee12f906-d277-404b-b6da-e5fa1a576df5' '$S/PSW/psw-drivers.cmd' && grep -q 'spawnreboot' '$S/PSW/psw-drivers.cmd' && grep -q 'switchstick' '$S/PSW/psw-drivers.cmd' && strings -e l '$S/PSW/pswsvc.exe' | grep -q 'Windows Setup file copy active' && strings -e l '$S/PSW/pswsvc.exe' | grep -q 'switchstick' && strings -e l '$S/PSW/pswsvc.exe' | grep -q 'spawnreboot' && strings -e l '$S/PSW/pswcks.exe' | grep -q 'psw-specialize.cmd'"
chk "UEFI pre-ExitBootServices bootloop safeguard + macOS AppleDouble .cip cleanup" "grep -aq 'pre-ExitBootServices bootloader reset' '$S/PSW/pswloader-upl.bin' && grep -aq 'safe compatibility fallback' '$S/PSW/pswloader-upl.bin' && grep -aq 'macOS AppleDouble junk' '$S/PSW/pswloader-upl.bin' && grep -aq 'parked CKS policy' '$S/PSW/pswloader-upl.bin'"

echo "== PowerShell (parser, Register-Task arguments, code in comments)"
mapfile -t PS < <(find "$S" "$U" -name '*.ps1' | sort)
out=$(pwsh -NoProfile -File "$R/v1.3-beta/installer/psparse.ps1" -Files "${PS[@]}" 2>&1)
if [ -z "$out" ]; then ok "${#PS[@]} scripts clean"; else echo "$out" | head; bad "PowerShell check"; fi

exit $fail
