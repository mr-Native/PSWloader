#!/bin/bash
# PSWloader: Build the complete Windows 11 Installer USB overlay
# (EDK2 Secure Boot firmware + all CKS-signed drivers + re-signed .cat catalogs + signed PS5-CKS-2026 .cip
# + specialize script that deploys CKS to ESP and keeps testsigning OFF).
# Sources v1.3-beta/release-versions.sh and FAILS HARD on older/mismatched versions or blacklisted builds.
#
# Usage:
#   ./make-v1.3-release-stick.sh <pki_dir> <signed_cip_file> <upl_bin> [out_dir]
set -euo pipefail

PKI_DIR="${1:?Usage: $0 <pki_dir> <signed_cip_file> <upl_bin> [out_dir]}"
CKS_CIP="${2:?Missing signed .cip policy file}"
UPL_BIN="${3:?Missing pswloader-upl binary}"
OUT_DIR="${4:-/root/ps5-v1.3-release-stick}"

REPO="${REPO:-$(cd "$(dirname "$0")/../.." && pwd)}"
# shellcheck source=../release-versions.sh
source "$REPO/v1.3-beta/release-versions.sh"
psw_require_latest
export RELEASE_VERSION RELEASE_DATE RELEASE_DATE_US RELEASE_FWREV ELF_REQUIRED ELF_REQUIRED_REV ELF_REQUIRED_VERSION KMD_DRIVERVER UMD_VERSION PS5PWR_DRIVERVER PS5WIFI_VER PS5GBE_VER PS5BTX_VER

BASE_STICK="${BASE_STICK:-/root/ps5-windows-native-work/usb-stage-v1.2.2}"
[ -d "$BASE_STICK" ] || BASE_STICK="$REPO/release/pswloader-v1.0/USB-Stick"
MAKE_CAT="$REPO/drivers/make-cat.py"

[ -f "$PKI_DIR/ps5-pk.cer" ] || { echo "MISSING $PKI_DIR/ps5-pk.cer" >&2; exit 1; }
[ -f "$PKI_DIR/ps5-drv-chain.crt" ] || { echo "MISSING $PKI_DIR/ps5-drv-chain.crt" >&2; exit 1; }
[ -f "$PKI_DIR/ps5-drv.key" ] || { echo "MISSING $PKI_DIR/ps5-drv.key" >&2; exit 1; }
[ -f "$CKS_CIP" ] || { echo "MISSING $CKS_CIP" >&2; exit 1; }
[ -f "$UPL_BIN" ] || { echo "MISSING $UPL_BIN" >&2; exit 1; }
grep -aq "PSWFWREV:${RELEASE_FWREV}" "$UPL_BIN" || { echo "UPL GATE FAILED: $UPL_BIN does not contain PSWFWREV:${RELEASE_FWREV}" >&2; exit 1; }
grep -aq "PSWloader ${RELEASE_VERSION}" "$UPL_BIN" || grep -aq "PSWloader ${ELF_REQUIRED_VERSION}" "$UPL_BIN" || { echo "UPL GATE FAILED: $UPL_BIN does not carry branding 'PSWloader ${RELEASE_VERSION}' or '${ELF_REQUIRED_VERSION}'" >&2; exit 1; }

echo "[1/6] Cloning base USB-Stick template into $OUT_DIR..."
rm -rf "$OUT_DIR"
cp -a "$BASE_STICK" "$OUT_DIR"

# v1.3 (30.11.2026, user: "are ALL commits since v1.2.1 in the release files?" - no: the base stick is a frozen v1.2.2
# copy, and every script this builder did not copy by name stayed at its 28.11. state, e.g. PSWFix.ps1 v2.0,
# PSWPowerApply.ps1 1.1, psw-welcome.ps1 v1.9). Every script of the base stick that has exactly one source of the same
# name in the repository is replaced by that source before the v1.3 patches below run (their asserts then check the
# current repo text). Driver INF/SYS/CAT are not touched here (catalog-bound; drivers are staged further down).
python3 - "$OUT_DIR" "$REPO" << 'PYEOF'
import os, sys, shutil, hashlib
out, repo = sys.argv[1], sys.argv[2]
src_dirs = ['installer', 'thermal', 'tools', 'drivers']
skip_dirs = {'.git', 'out', 'dist', '__pycache__', 'release', 'evidence'}
exts = ('.ps1', '.psm1', '.cmd', '.xml', '.reg', '.vbs')
idx = {}
for d in src_dirs:
    for root, ds, fs in os.walk(os.path.join(repo, d)):
        ds[:] = [x for x in ds if x not in skip_dirs]
        for f in fs:
            if f.lower().endswith(exts): idx.setdefault(f.lower(), []).append(os.path.join(root, f))
rep = same = amb = 0
for root, ds, fs in os.walk(out):
    for f in fs:
        if not f.lower().endswith(exts): continue
        dst = os.path.join(root, f); c = idx.get(f.lower(), [])
        if len(c) != 1:
            if len(c) > 1: amb += 1; print('  overlay: ambiguous, kept base:', os.path.relpath(dst, out))
            continue
        a = open(c[0], 'rb').read(); b = open(dst, 'rb').read()
        if a == b: same += 1; continue
        shutil.copyfile(c[0], dst); rep += 1; print('  overlay:', os.path.relpath(dst, out), '<-', os.path.relpath(c[0], repo))
print(f'  overlay: {rep} replaced by the repo version, {same} already current, {amb} ambiguous')
PYEOF

echo "[2/6] Installing PSWloader ${RELEASE_VERSION} (${RELEASE_FWREV}) EDK2 Secure Boot firmware (PSW/pswloader-upl.bin)..."
cp "$UPL_BIN" "$OUT_DIR/PSW/pswloader-upl.bin"

echo "[3/6] Installing signed PS5-CKS-2026 policy (.cip) for the target Windows ESP (PSW/cks + payload/cks)..."
# 30.11.2026 (HW: Windows Setup listed no PS5 disk): Windows PE has no Custom Kernel Signers licence (boot.wim ProductPolicy
# has no CodeIntegrity-AllowConfigurablePolicy-CustomKernelSigners), so the PS5 storage drivers load in Windows Setup only
# with test signing, as in v1.2. The .cip must therefore NOT be on the stick's ESP (EFI\Microsoft\Boot\CiPolicies\Active):
# the firmware switches Secure Boot on for a medium that carries it. pswcks.exe / psw-install.cmd copy it from PSW\cks
# onto the new target ESP, so the installed Windows starts with Secure Boot + CKS.
CIP_NAME="$(basename "$CKS_CIP")"
mkdir -p "$OUT_DIR/PSW/cks" \
         "$OUT_DIR/sources/\$OEM\$/\$1/PSWSetup/payload/cks"
cp "$CKS_CIP" "$OUT_DIR/PSW/cks/$CIP_NAME"
rm -f "$OUT_DIR/EFI/Microsoft/Boot/CiPolicies/Active/$CIP_NAME"
cp "$CKS_CIP" "$OUT_DIR/sources/\$OEM\$/\$1/PSWSetup/payload/cks/$CIP_NAME"
mkdir -p "$OUT_DIR/sources/\$OEM\$/\$1/PSWSetup/payload/scripts" \
         "$OUT_DIR/sources/\$OEM\$/\$1/PSWSetup/payload/tools/dashboard" \
         "$OUT_DIR/sources/\$OEM\$/\$1/PSWSetup/payload/drivers/ps5tpm"
cp "$REPO/v1.3-beta/dashboard/Get-PswSecurityStatus.ps1" "$OUT_DIR/sources/\$OEM\$/\$1/PSWSetup/payload/scripts/"
sed -i "s|PSWloader v[0-9][^']*'|PSWloader ${RELEASE_VERSION:-v1.4}'|g" "$OUT_DIR/sources/\$OEM\$/\$1/PSWSetup/payload/scripts/Get-PswSecurityStatus.ps1"
# v1.4: PSWDashboard.ps1 is canonical in installer/dashboard/PSWDashboard.ps1 (copied by the repo overlay above; no build-time patching)
# v1.3.2: updates in the Dashboard - the update worker (task "PSWloader Update") and the full-screen update screen (PSWSetup
# component Dashboard installs both to C:\Program Files\PSWloader; manifest entries are added below)
for f in PSWUpdateRun.ps1 PSWUpdateScreen.ps1; do cp "$REPO/installer/updater/$f" "$OUT_DIR/sources/\$OEM\$/\$1/PSWSetup/payload/tools/dashboard/$f"; done
# v1.3.2 r5: display states / blind display rescue (PSWDisplay.ps1 + ps5-powerbutton.exe v1.1)
cp "$REPO/installer/dashboard/PSWDisplay.ps1" "$OUT_DIR/sources/\$OEM\$/\$1/PSWSetup/payload/tools/dashboard/PSWDisplay.ps1"
cp "$REPO/installer/dashboard/PSWLang.ps1" "$OUT_DIR/sources/\$OEM\$/\$1/PSWSetup/payload/tools/dashboard/PSWLang.ps1"
cp "$REPO/installer/common/PSWCore.psm1" "$OUT_DIR/sources/\$OEM\$/\$1/PSWSetup/payload/tools/PSWCore.psm1"
mkdir -p "$OUT_DIR/sources/\$OEM\$/\$1/PSWSetup/payload/tools/dashboard/lang"
cp "$REPO/installer/dashboard/lang/"*.json "$OUT_DIR/sources/\$OEM\$/\$1/PSWSetup/payload/tools/dashboard/lang/"
cp "$REPO/powerbutton/ps5-powerbutton.exe" "$OUT_DIR/sources/\$OEM\$/\$1/PSWSetup/payload/scripts/ps5-powerbutton.exe"
[ -f "$REPO/tools/psw-edition/PSWEdition.exe" ] && cp "$REPO/tools/psw-edition/PSWEdition.exe" "$OUT_DIR/sources/\$OEM\$/\$1/PSWSetup/payload/scripts/PSWEdition.exe"
cp "$REPO/installer/engine/PSWBluetoothSync.ps1" "$OUT_DIR/sources/\$OEM\$/\$1/PSWSetup/payload/scripts/PSWBluetoothSync.ps1"
# Stamp v1.3 in version.json
VJSON="$OUT_DIR/sources/\$OEM\$/\$1/PSWSetup/payload/version.json"
if [ -f "$VJSON" ]; then
  python3 - "$VJSON" << 'PYEOF'
import json, sys
p = sys.argv[1]
v = json.load(open(p))
import os
rel = os.environ.get("RELEASE_VERSION", "v1.4")
v.update(version=rel, payloadVersion=rel, minFirmware="r6.0.0", releaseDate=os.environ.get("RELEASE_DATE", "2026-12-07"))
# payloadChanged = the release needs a new PSWloader.elf (PSWUpdater.exe then asks to replace it; Dashboard shows Updates warning until booted with it).
elf_req = os.environ.get("ELF_REQUIRED", "0") == "1"
v["payloadChanged"] = elf_req
if elf_req:
    v["elfRequiredRev"] = os.environ.get("ELF_REQUIRED_REV") or os.environ.get("RELEASE_FWREV", "r6.2.45")
    v["elfRequiredVersion"] = os.environ.get("ELF_REQUIRED_VERSION") or rel
else:
    v.pop("elfRequiredRev", None)
    v.pop("elfRequiredVersion", None)
if os.environ.get("AMD_ADRENALIN_VER"):
    v["amdAdrenalinVersion"] = os.environ["AMD_ADRENALIN_VER"]
if os.environ.get("AMD_RELEASE_VER"):
    v["amdReleaseVersion"] = os.environ["AMD_RELEASE_VER"]
json.dump(v, open(p, "w"), indent=2)
PYEOF
fi
if [ -f /root/ps5-v1.3-out/ps5tpm/ps5tpm.sys ] && [ -f /root/ps5-v1.3-out/ps5tpm/ps5tpmd.exe ]; then
  cp /root/ps5-v1.3-out/ps5tpm/ps5tpm.sys "$OUT_DIR/sources/\$OEM\$/\$1/PSWSetup/payload/drivers/ps5tpm/"
  cp /root/ps5-v1.3-out/ps5tpm/ps5tpmd.exe "$OUT_DIR/sources/\$OEM\$/\$1/PSWSetup/payload/drivers/ps5tpm/"
fi
# GPU driver (30.11.2026, user: "HDMI sound has not worked since 1.2.1"): /root/ps5-v1.3-out/bc250kmd/bc250kmd.sys is built from
# /root/ps5-windows-native-work/gpu-realmodes-1233/src (v1.3) with
#   KMD_OUT=/root/ps5-v1.3-out/bc250kmd BC250_PS5_STAGE=5 KMD_EXTRA_DEFS="/DBC250_PS5_DPAUDIO=1" bash build-kmd.sh link
# Without /DBC250_PS5_DPAUDIO=1 the compiled PS5 gate pins EnableDpAudio* to 0 ("dpaudio: start refused: EnableDpAudio is
# not 1") and Windows never gets an HDMI audio endpoint - the 1231 build of v1.2.1 and the 28.11. v1.3 build had it off
# (the stage-5 build without it is byte-identical to that one). With it, DefaultsV2 = 1 decides; Parameters\EnableDpAudio = 0
# is the kill switch without a rebuild.
# v1.3 shipped the build of gpu-realmodes-1233 (0.7.216.1233: Viola report, first EDID by hotplug). v1.3.1: KMD_SYS =
# 0.7.216.1234 (1233 + the firmware's mode matcher, gpu/ps5-modematch-0.7.216.1234.patch), DriverVer stamped from
# KMD_DRIVERVER - PSWUpdate only replaces the GPU driver when the INF DriverVer differs from the installed one.
KMD_SYS="${KMD_SYS:-/root/ps5-v1.4-out/bc250kmd-1361/out/bc250kmd.sys}"
[ -f "$KMD_SYS" ] || { echo "KMD GATE FAILED: missing KMD_SYS=$KMD_SYS (refusing silent fallback to legacy template)" >&2; exit 1; }
psw_check_kmd_not_blacklisted "$KMD_SYS"
# Hard gate: never ship a bc250kmd.sys built without /DBC250_PS5_DPAUDIO=1 (which pins EnableDpAudio=0 in guard.obj)
KMD_GUARD_OBJ="$(dirname "$KMD_SYS")/obj/guard.obj"
[ -f "$KMD_GUARD_OBJ" ] || KMD_GUARD_OBJ="$(dirname "$KMD_SYS")/../obj/guard.obj"
if [ -f "$KMD_GUARD_OBJ" ] && strings -el "$KMD_GUARD_OBJ" | grep -q "EnableDpAudio"; then
  echo "ERROR: $KMD_SYS was built WITHOUT /DBC250_PS5_DPAUDIO=1 (guard.obj pins EnableDpAudio=0) — refusing to ship!" >&2
  exit 1
fi
cp "$KMD_SYS" "$OUT_DIR/sources/\$OEM\$/\$1/PSWSetup/payload/drivers/bc250kmd/bc250kmd.sys"
sed -i -E "s|^(DriverVer[[:space:]]*=[[:space:]]*)[0-9/]+,[0-9.]+|\1$(date +%m/%d/%Y),$KMD_DRIVERVER|" "$OUT_DIR/sources/\$OEM\$/\$1/PSWSetup/payload/drivers/bc250kmd/ps5gpu.inf"
grep -q "^DriverVer.*,$KMD_DRIVERVER" "$OUT_DIR/sources/\$OEM\$/\$1/PSWSetup/payload/drivers/bc250kmd/ps5gpu.inf" || { echo "ps5gpu.inf DriverVer not stamped" >&2; exit 1; }
# v1.3 (29.11.2026): OpenGL driver with the zink overflow-timeout fix (Minecraft 26.x "Failed to wait for frame completion"),
# built by gpu/build-mesa-gl.sh; replaces amdgpu_wddm_gl.dll in every bc250kmd/opengl folder (re-signed + catalog below)
GL_DLL="${GL_DLL:-${UMD_DIR:-/root/ps5-v1.4-out/nagi-umd-${UMD_VERSION}-psw12}/opengl/amdgpu_wddm_gl.dll}"
if [ -f "$GL_DLL" ]; then
  while IFS= read -r d; do cp "$GL_DLL" "$d/amdgpu_wddm_gl.dll"; done < <(find "$OUT_DIR" -type d -path "*/bc250kmd/opengl")
fi
UMD_DIR="${UMD_DIR:-/root/ps5-v1.4-out/nagi-umd-${UMD_VERSION}-psw12}"
if [ -n "${UMD_DIR:-}" ]; then
  [ -f "$UMD_DIR/d3d12/amdgpu_wddm_radv_d3d12.dll" ] || { echo "UMD_DIR has no d3d12/amdgpu_wddm_radv_d3d12.dll" >&2; exit 1; }
  n=0
  while IFS= read -r d; do
    for f in desktop/{bc250d3d_router,bc250d3d,bc250d3d_zink,amdgpu_wddm_radv}.dll \
             d3d11/amdgpu_wddm_{d3d11,dxvk,radv_d3d11}.dll d3d11/amdgpu_wddm_d3d11.config \
             d3d12/amdgpu_wddm_{d3d12,vkd3d,radv_d3d12}.dll vulkan/vulkan_radeon.dll \
             wow64/desktop/{bc250d3d_router32,bc250d3d32}.dll wow64/d3d11/amdgpu_wddm_{d3d1132,dxvk32,radv_d3d1132}.dll \
             wow64/d3d11/amdgpu_wddm_d3d1132.config wow64/d3d12/amdgpu_wddm_{d3d1232,vkd3d32,radv_d3d1232}.dll \
             wow64/vulkan/vulkan_radeon32.dll; do
      [ -f "$d/$f" ] || continue
      [ -f "$UMD_DIR/$f" ] || { echo "UMD_DIR lacks $f" >&2; exit 1; }
      cp "$UMD_DIR/$f" "$d/$f"; n=$((n+1))
    done
    # v1.3.3 (PCVR / VR): stage H.264 Media Foundation MFT + AMD Display Library (ADL x64/WoW64) from UMD_DIR
    for f in mft/amdgpu_wddm_mft_h264.dll adl/atiadlxx.dll wow64/adl/atiadlxy.dll; do
      if [ -f "$UMD_DIR/$f" ]; then
        mkdir -p "$d/$(dirname "$f")"
        cp "$UMD_DIR/$f" "$d/$f"; n=$((n+1))
      fi
    done
    # Stage StateV2 binary catalog + sync CatalogId and PackageProductVersion in ps5gpu.inf
    if [ -f "$UMD_DIR/amdgpu-state.bin" ]; then
      cp "$UMD_DIR/amdgpu-state.bin" "$d/amdgpu-state.bin"; n=$((n+1))
    fi
    # Stage PS5 Oberon VCN 2.0.3 firmware (ps5_vcn.bin) for lazy hardware H.264 encode
    VCN_FW="${VCN_FW:-/root/ps5-v1.4-out/firmware/ps5_vcn.bin}"
    [ -f "$VCN_FW" ] || { echo "VCN FW GATE FAILED: missing $VCN_FW" >&2; exit 1; }
    cp "$VCN_FW" "$d/ps5_vcn.bin"; n=$((n+1))
    python3 - "$d/ps5gpu.inf" <<'PYVCN'
import sys
p = sys.argv[1]
t = open(p, 'r', encoding='utf-8', errors='replace').read()
if 'ps5_vcn.bin = 1' not in t:
    assert 'cyan_skillfish2_pfp.bin = 1' in t, 'ps5gpu.inf SourceDisksFiles missing cyan_skillfish2_pfp.bin'
    t = t.replace('cyan_skillfish2_pfp.bin = 1', 'cyan_skillfish2_pfp.bin = 1\r\nps5_vcn.bin = 1', 1)
if '\nps5_vcn.bin\n' not in t.replace('\r\n', '\n'):
    t_nl = t.replace('\r\n', '\n')
    assert '\ncyan_skillfish2_pfp.bin\n' in t_nl, 'ps5gpu.inf CopyFiles missing cyan_skillfish2_pfp.bin'
    t = t.replace('cyan_skillfish2_pfp.bin\r\n', 'cyan_skillfish2_pfp.bin\r\nps5_vcn.bin\r\n', 1)
    if 'ps5_vcn.bin\r\n' not in t:
        t = t.replace('cyan_skillfish2_pfp.bin\n', 'cyan_skillfish2_pfp.bin\nps5_vcn.bin\n', 1)
assert 'ps5_vcn.bin = 1' in t and '\nps5_vcn.bin\n' in t.replace('\r\n', '\n'), 'ps5gpu.inf ps5_vcn.bin patch failed'
open(p, 'w', encoding='utf-8', newline='').write(t)
PYVCN
    python3 - "$d/ps5gpu.inf" "${UMD_VERSION}" "${AMD_ADRENALIN_VER:-26.12.1}" "${AMD_RELEASE_VER:-26.20.21.02-261216a-419818C-AMD-Software-Adrenalin-Edition}" "$d/amdgpu-state.bin" "$d/bc250kmd.sys" <<'PYCAT'
import pathlib, re, sys
p, umd_ver, adr_ver, amd_rel, state_bin, kmd_sys = sys.argv[1:7]
pkg_ver = ('0.' + umd_ver.split('.', 1)[1]) if umd_ver.startswith('40.') else umd_ver
cats = re.findall(rb'[0-9a-f]{64}', pathlib.Path(state_bin).read_bytes())
assert len(cats) == 1, f'expected 1 CatalogId in {state_bin}, found {len(cats)}'
new_cat = cats[0].decode('ascii')
assert cats[0] in pathlib.Path(kmd_sys).read_bytes(), f'bc250kmd.sys does not compile CatalogId {new_cat} from amdgpu-state.bin'
t = open(p, 'r', encoding='utf-8', errors='replace').read()
t, n_cat = re.subn(r'(HKR,Parameters\\DefaultsV2,CatalogId,0x00000000,")[0-9a-f]{64}(")', rf'\g<1>{new_cat}\2', t, count=1)
assert n_cat == 1 and new_cat in t, 'ps5gpu.inf CatalogId update failed'
t = re.sub(r'(?m)^PackageProductVersion\s*=\s*"[^"]+"', f'PackageProductVersion = "{pkg_ver}"', t, count=1)
assert f'PackageProductVersion = "{pkg_ver}"' in t, 'ps5gpu.inf PackageProductVersion update failed'
if 'HKR,,RadeonSoftwareVersion' not in t:
    t = t.replace(
        'HKR,,AmdgpuDriverPackage,0x00000000,"%13%"',
        'HKR,,AmdgpuDriverPackage,0x00000000,"%13%"\r\n'
        'HKR,,RadeonSoftwareVersion,0x00000000,"%RadeonSoftwareVersion%"\r\n'
        'HKR,,Catalyst_Version,0x00000000,"%RadeonSoftwareVersion%"\r\n'
        'HKR,,RadeonSoftwareEdition,0x00000000,"AMD Software: Adrenalin Edition"\r\n'
        'HKR,,ReleaseVersion,0x00000000,"%AmdReleaseVersion%"',
        1)
if 'RadeonSoftwareVersion =' in t:
    t = re.sub(r'(?m)^RadeonSoftwareVersion\s*=\s*"[^"]+"', f'RadeonSoftwareVersion = "{adr_ver}"', t, count=1)
else:
    t = re.sub(r'(?m)^(PackageProductVersion\s*=\s*"[^"]+"[^\r\n]*)', rf'\1\r\nRadeonSoftwareVersion = "{adr_ver}"', t, count=1)
if 'AmdReleaseVersion =' in t:
    t = re.sub(r'(?m)^AmdReleaseVersion\s*=\s*"[^"]+"', f'AmdReleaseVersion = "{amd_rel}"', t, count=1)
else:
    t = re.sub(r'(?m)^(RadeonSoftwareVersion\s*=\s*"[^"]+"[^\r\n]*)', rf'\1\r\nAmdReleaseVersion = "{amd_rel}"', t, count=1)
assert 'HKR,,RadeonSoftwareVersion' in t and f'RadeonSoftwareVersion = "{adr_ver}"' in t and f'AmdReleaseVersion = "{amd_rel}"' in t, 'ps5gpu.inf AMD Adrenalin identity stamp failed'
open(p, 'w', encoding='utf-8', newline='').write(t)
PYCAT
    # Ensure ps5gpu.inf copies mft + adl into DriverStore so wireless PCVR (H.264 MFT) and SteamVR/ADL work generically
    if [ -f "$d/mft/amdgpu_wddm_mft_h264.dll" ] && ! grep -q "Amdgpu_Files_mft" "$d/ps5gpu.inf"; then
      python3 - "$d/ps5gpu.inf" <<'PYINF'
import sys, re
p = sys.argv[1]
t = open(p, 'r', encoding='utf-8', errors='replace').read()
t = t.replace('Amdgpu_Files_wow64_vulkan = 13,wow64\\vulkan',
              'Amdgpu_Files_wow64_vulkan = 13,wow64\\vulkan\r\nAmdgpu_Files_mft = 13,mft\r\nAmdgpu_Files_adl = 13,adl\r\nAmdgpu_Files_wow64_adl = 13,wow64\\adl', 1)
t = t.replace('radeon_icd32.json = 1,wow64\\vulkan',
              'radeon_icd32.json = 1,wow64\\vulkan\r\namdgpu_wddm_mft_h264.dll = 1,mft\r\natiadlxx.dll = 1,adl\r\natiadlxy.dll = 1,wow64\\adl', 1)
t = t.replace('Amdgpu_Files_wow64_vulkan, Amdgpu_Files_opengl',
              'Amdgpu_Files_wow64_vulkan, Amdgpu_Files_opengl, Amdgpu_Files_mft, Amdgpu_Files_adl, Amdgpu_Files_wow64_adl', 1)
t += '\r\n[Amdgpu_Files_mft]\r\namdgpu_wddm_mft_h264.dll\r\n\r\n[Amdgpu_Files_adl]\r\natiadlxx.dll\r\n\r\n[Amdgpu_Files_wow64_adl]\r\natiadlxy.dll\r\n'
open(p, 'w', encoding='utf-8', newline='').write(t)
PYINF
    fi
    # Ensure ps5gpu.inf names PS5 Pro (13DA/13DC) as AMD Viola and matches even without SUBSYS_00001022
    if ! grep -q "DeviceNamePro" "$d/ps5gpu.inf"; then
      python3 - "$d/ps5gpu.inf" <<'PYPRO'
import sys
p = sys.argv[1]
t = open(p, 'r', encoding='utf-8', errors='replace').read()
t = t.replace(
    '%DeviceName% = Bc250_Install, PCI\\VEN_1002&DEV_13DC&SUBSYS_00001022\n%DeviceName% = Bc250_Install, PCI\\VEN_1002&DEV_13DA&SUBSYS_00001022',
    '%DeviceNamePro% = Bc250_Install, PCI\\VEN_1002&DEV_13DC&SUBSYS_00001022\n%DeviceNamePro% = Bc250_Install, PCI\\VEN_1002&DEV_13DA&SUBSYS_00001022\n%DeviceNamePro% = Bc250_Install, PCI\\VEN_1002&DEV_13DC\n%DeviceNamePro% = Bc250_Install, PCI\\VEN_1002&DEV_13DA',
    1)
t = t.replace(
    '%DeviceName% = Bc250_Install, PCI\\VEN_1002&DEV_13DC&SUBSYS_00001022\r\n%DeviceName% = Bc250_Install, PCI\\VEN_1002&DEV_13DA&SUBSYS_00001022',
    '%DeviceNamePro% = Bc250_Install, PCI\\VEN_1002&DEV_13DC&SUBSYS_00001022\r\n%DeviceNamePro% = Bc250_Install, PCI\\VEN_1002&DEV_13DA&SUBSYS_00001022\r\n%DeviceNamePro% = Bc250_Install, PCI\\VEN_1002&DEV_13DC\r\n%DeviceNamePro% = Bc250_Install, PCI\\VEN_1002&DEV_13DA',
    1)
t = t.replace(
    'DeviceName  = "AMD Oberon (PS5 Custom GPU)"',
    'DeviceName  = "AMD Oberon (PS5 Custom GPU)"\r\nDeviceNamePro = "AMD Viola (PS5 Pro Custom GPU)"',
    1)
assert 'DeviceNamePro' in t, 'ps5gpu.inf DeviceNamePro patch failed'
open(p, 'w', encoding='utf-8', newline='').write(t)
PYPRO
    fi
  done < <(find "$OUT_DIR" -type f -name ps5gpu.inf -printf '%h\n')
  echo "  user-mode drivers from $UMD_DIR: $n files"
fi
PS5PWR_SYS="${PS5PWR_SYS:-$REPO/drivers/ps5pwr/out/ps5pwr.unsigned.sys}"
[ -f "$PS5PWR_SYS" ] || { echo "PS5PWR GATE FAILED: missing PS5PWR_SYS=$PS5PWR_SYS (refusing silent fallback)" >&2; exit 1; }
grep -q "^DriverVer.*,${PS5PWR_DRIVERVER}" "$REPO/drivers/ps5pwr/ps5pwr.inf" || { echo "PS5PWR GATE FAILED: drivers/ps5pwr/ps5pwr.inf does not match PS5PWR_DRIVERVER=${PS5PWR_DRIVERVER}" >&2; exit 1; }
cp "$PS5PWR_SYS" "$OUT_DIR/sources/\$OEM\$/\$1/PSWSetup/payload/drivers/ps5pwr/ps5pwr.sys"
[ -f "$REPO/drivers/ps5wifi/out/ps5wifi.sys" ] || { echo "PS5WIFI GATE FAILED: missing drivers/ps5wifi/out/ps5wifi.sys" >&2; exit 1; }
grep -q "^DriverVer.*,${PS5WIFI_VER}" "$REPO/drivers/ps5wifi/ps5wifi.inf" || { echo "PS5WIFI GATE FAILED: drivers/ps5wifi/ps5wifi.inf does not match PS5WIFI_VER=${PS5WIFI_VER}" >&2; exit 1; }
for d in "$OUT_DIR/PSW/drivers/ps5wifi" "$OUT_DIR/sources/\$OEM\$/\$1/PSWSetup/payload/drivers/ps5wifi"; do
  [ -d "$d" ] && cp "$REPO/drivers/ps5wifi/out/ps5wifi.sys" "$REPO/drivers/ps5wifi/ps5wifi.inf" "$d/"
done
[ -f "$REPO/drivers/ps5gbe/out/ps5gbe.sys" ] || { echo "PS5GBE GATE FAILED: missing drivers/ps5gbe/out/ps5gbe.sys" >&2; exit 1; }
grep -q "^DriverVer.*,${PS5GBE_VER}" "$REPO/drivers/ps5gbe/ps5gbe.inf" || { echo "PS5GBE GATE FAILED: drivers/ps5gbe/ps5gbe.inf does not match PS5GBE_VER=${PS5GBE_VER}" >&2; exit 1; }
for d in "$OUT_DIR/PSW/drivers/installdrivers/ps5gbe" "$OUT_DIR/sources/\$OEM\$/\$1/PSWSetup/payload/drivers/ps5gbe"; do
  [ -d "$d" ] && cp "$REPO/drivers/ps5gbe/out/ps5gbe.sys" "$REPO/drivers/ps5gbe/ps5gbe.inf" "$d/"
done
[ -f "$REPO/drivers/ps5btx/out/ps5btx.sys" ] || { echo "PS5BTX GATE FAILED: missing drivers/ps5btx/out/ps5btx.sys" >&2; exit 1; }
grep -q "^DriverVer.*,${PS5BTX_VER}" "$REPO/drivers/ps5btx/ps5btx.inf" || { echo "PS5BTX GATE FAILED: drivers/ps5btx/ps5btx.inf does not match PS5BTX_VER=${PS5BTX_VER}" >&2; exit 1; }
for d in "$OUT_DIR/sources/\$OEM\$/\$1/PSWSetup/payload/drivers/ps5btx"; do
  if [ -d "$d" ]; then
    cp "$REPO/drivers/ps5btx/out/ps5btx.sys" "$REPO/drivers/ps5btx/ps5btx.inf" "$d/"
    for fw in BT_RAM_CODE_MT7961_1_2_hdr.bin BT_RAM_CODE_MT7961_1a_2_hdr.bin BT_RAM_CODE_MT7925_1_1_hdr.bin; do
      if [ -f "$REPO/drivers/ps5btx/$fw" ]; then
        cp "$REPO/drivers/ps5btx/$fw" "$d/"
      elif [ -f "$REPO/drivers/ps5btx/out/$fw" ]; then
        cp "$REPO/drivers/ps5btx/out/$fw" "$d/"
      else
        echo "PS5BTX GATE FAILED: missing $fw" >&2; exit 1
      fi
    done
  fi
done
# v1.3.1: ps5nvmsi 0.9.0 (generic proxy MSI for network controllers, e.g. MediaTek Wi-Fi) from the repo build
# (drivers/ps5nvmsi/build-ps5nvmsi.sh -> $PSW_WORK/nvme-msi-out); re-signed with the CKS chain in [5/6]
NVMSI_OUT="${NVMSI_OUT:-${PSW_WORK:-/opt/pswloader-work}/nvme-msi-out}"
if [ -f "$NVMSI_OUT/ps5nvmsi.sys" ]; then
  for d in "$OUT_DIR/PSW/drivers/ps5nvmsi" "$OUT_DIR/PSW/drivers/installdrivers/ps5nvmsi" "$OUT_DIR/sources/\$OEM\$/\$1/PSWSetup/payload/drivers/ps5nvmsi"; do
    [ -d "$d" ] && cp "$NVMSI_OUT/ps5nvmsi.sys" "$REPO/drivers/ps5nvmsi/ps5nvmsi.inf" "$d/"
  done
fi
[ -f "$REPO/drivers/ps5m2flt/out/ps5m2flt.sys" ] || { echo "PS5M2FLT GATE FAILED: missing drivers/ps5m2flt/out/ps5m2flt.sys" >&2; exit 1; }
grep -q "^DriverVer.*,${PS5M2FLT_VER:-1.2.6.0}" "$REPO/drivers/ps5m2flt/ps5m2flt.inf" || { echo "PS5M2FLT GATE FAILED: drivers/ps5m2flt/ps5m2flt.inf does not match PS5M2FLT_VER=${PS5M2FLT_VER:-1.2.6.0}" >&2; exit 1; }
for d in "$OUT_DIR/PSW/drivers/ps5m2flt" "$OUT_DIR/PSW/drivers/installdrivers/ps5m2flt" "$OUT_DIR/sources/\$OEM\$/\$1/PSWSetup/payload/drivers/ps5m2flt"; do
  [ -d "$d" ] && cp "$REPO/drivers/ps5m2flt/out/ps5m2flt.sys" "$REPO/drivers/ps5m2flt/ps5m2flt.inf" "$d/"
done
[ -f "$REPO/drivers/ps5cmos/out/ps5cmos.sys" ] || { echo "PS5CMOS GATE FAILED: missing drivers/ps5cmos/out/ps5cmos.sys" >&2; exit 1; }
for d in "$OUT_DIR/PSW/drivers/ps5cmos" "$OUT_DIR/PSW/drivers/installdrivers/ps5cmos" "$OUT_DIR/sources/\$OEM\$/\$1/PSWSetup/payload/drivers/ps5cmos"; do
  [ -d "$d" ] && cp "$REPO/drivers/ps5cmos/out/ps5cmos.sys" "$d/ps5cmos.sys"
done
# v1.4.4-beta.2: minimal AMD AGS DX11 compatibility shims (fixes "Installed version: 0.0.0" popups and #75)
if [ ! -f "$REPO/drivers/ps5ags/out/atidxx64.dll" ] || [ ! -f "$REPO/drivers/ps5ags/out/atidxx32.dll" ]; then
  bash "$REPO/drivers/ps5ags/build.sh"
fi
[ -f "$REPO/drivers/ps5ags/out/atidxx64.dll" ] && [ -f "$REPO/drivers/ps5ags/out/atidxx32.dll" ] || { echo "PS5AGS GATE FAILED: missing drivers/ps5ags/out/atidxx{64,32}.dll" >&2; exit 1; }
mkdir -p "$OUT_DIR/sources/\$OEM\$/\$1/PSWSetup/payload/drivers/ps5ags"
cp "$REPO/drivers/ps5ags/out/atidxx64.dll" "$REPO/drivers/ps5ags/out/atidxx32.dll" "$OUT_DIR/sources/\$OEM\$/\$1/PSWSetup/payload/drivers/ps5ags/"
STAGE1_BIN="${STAGE1_BIN:-/root/ps5-v1.3.4-out/stage1-r6.2.82/bzImage.ps5-uefi}"
[ -f "$STAGE1_BIN" ] || { echo "STAGE1 GATE FAILED: missing STAGE1_BIN=$STAGE1_BIN (refusing stale base-stick kernel)" >&2; exit 1; }
cp "$STAGE1_BIN" "$OUT_DIR/PSW/pswloader-kernel.bin"
if [ -f "$REPO/drivers/ps5pwr/ps5pwr.inf" ]; then   # v1.3 (29.11.2026): DriverVer must follow the staged ps5pwr.sys (1.21.0 CpbDis)
  cp "$REPO/drivers/ps5pwr/ps5pwr.inf" "$OUT_DIR/sources/\$OEM\$/\$1/PSWSetup/payload/drivers/ps5pwr/ps5pwr.inf"
fi
if [ -f "$REPO/drivers/ps5pwr/ps5pwr.ps1" ]; then
  cp "$REPO/drivers/ps5pwr/ps5pwr.ps1" "$OUT_DIR/sources/\$OEM\$/\$1/PSWSetup/payload/drivers/ps5pwr/ps5pwr.ps1"
  mkdir -p "$OUT_DIR/sources/\$OEM\$/\$1/PSWSetup/payload/tools/ps5pwr"
  cp "$REPO/drivers/ps5pwr/ps5pwr.ps1" "$OUT_DIR/sources/\$OEM\$/\$1/PSWSetup/payload/tools/ps5pwr/ps5pwr.ps1"
fi
if [ -f "$REPO/thermal/ps5-thermal-manager.ps1" ]; then
  cp "$REPO/thermal/ps5-thermal-manager.ps1" "$OUT_DIR/sources/\$OEM\$/\$1/PSWSetup/payload/scripts/ps5-thermal-manager.ps1"
fi
if [ -f "$REPO/tools/set-hw-names.ps1" ]; then
  cp "$REPO/tools/set-hw-names.ps1" "$OUT_DIR/sources/\$OEM\$/\$1/PSWSetup/payload/scripts/set-hw-names.ps1"
fi
if [ -f "$REPO/installer/selfcheck/PSWSelfCheck.ps1" ]; then
  cp "$REPO/installer/selfcheck/PSWSelfCheck.ps1" "$OUT_DIR/sources/\$OEM\$/\$1/PSWSetup/payload/tools/selfcheck/PSWSelfCheck.ps1"
fi
if [ -f "$REPO/installer/selfcheck/PSWDiagUpload.ps1" ]; then
  cp "$REPO/installer/selfcheck/PSWDiagUpload.ps1" "$OUT_DIR/sources/\$OEM\$/\$1/PSWSetup/payload/tools/selfcheck/PSWDiagUpload.ps1"
fi
if [ -f "$REPO/installer/selfcheck/PSWWatch.ps1" ]; then
  cp "$REPO/installer/selfcheck/PSWWatch.ps1" "$OUT_DIR/sources/\$OEM\$/\$1/PSWSetup/payload/tools/selfcheck/PSWWatch.ps1"
fi
if [ -f "$REPO/installer/selfcheck/Backup-M2PartitionTable.ps1" ]; then
  cp "$REPO/installer/selfcheck/Backup-M2PartitionTable.ps1" "$OUT_DIR/sources/\$OEM\$/\$1/PSWSetup/payload/tools/selfcheck/Backup-M2PartitionTable.ps1"
fi

echo "[4/6] Updating public signing certificates (ps5-pk.cer -> Root, ps5-drv.cer -> TrustedPublisher)..."
for dst in \
  "$OUT_DIR/PSW/drivers/pswloader-signing.cer" \
  "$OUT_DIR/PSW/drivers/installdrivers/pswloader-signing.cer" \
  "$OUT_DIR/sources/\$OEM\$/\$1/PSWSetup/payload/certs/pswloader-signing.cer"; do
  mkdir -p "$(dirname "$dst")"
  cp "$PKI_DIR/ps5-pk.cer" "$dst"
  cp "$PKI_DIR/ps5-drv.cer" "$(dirname "$dst")/pswloader-driver-signer.cer"
done

echo "[5/6] Re-signing all .sys drivers, ps5tpmd.exe & bc250kmd .dlls and regenerating .cat catalogs with ${RELEASE_VERSION} CKS chain..."
sign_pe() {
  local f="$1"
  local tmp="/tmp/v13-unsig-$(basename "$f")"
  rm -f "$tmp"
  if osslsigncode remove-signature -in "$f" -out "$tmp" >/dev/null 2>&1; then
    mv "$tmp" "$f"
  fi
  osslsigncode sign -certs "$PKI_DIR/ps5-drv-chain.crt" -key "$PKI_DIR/ps5-drv.key" \
    -n "PSWloader ${RELEASE_VERSION} ($(basename "$f"))" -h sha256 -in "$f" -out "${f}.signed" >/dev/null
  mv "${f}.signed" "$f"
}

# Re-sign every PSWloader-owned .sys, ps5tpmd.exe, and bc250kmd user-mode .dll in the stick (preserve Microsoft WHQL signatures on third-party mtkwl6ex/mtkwecx!)
while IFS= read -r bin; do
  case "$(basename "$bin")" in
    mtkwl6ex.sys|mtkwecx.sys|mtkihvx.dll) echo "  Keeping original WHQL signature on $(basename "$bin")"; continue ;;
  esac
  sign_pe "$bin"
done < <(find "$OUT_DIR" \( -name "*.sys" -o -name "ps5tpmd.exe" -o \( \( -path "*/bc250kmd/*" -o -path "*/ps5ags/*" \) -name "*.dll" \) \) | sort)

# v1.3.3-r2 / 39v7: refresh M14C v2/v3 SHA-256 hashes in amdgpu_wddm_d3d11{,32}.config AFTER re-signing the DLLs
# (and BEFORE generating ps5gpu.cat) so DX11 UMD hash verification matches the final signed DLLs:
#   - M14C v3 (39v7+): Windows catalog PE Authenticode image SHA-256 (CryptCATAdminCalcHashFromFileHandle2)
#   - M14C v2 (legacy): raw file SHA-256
while IFS= read -r d; do
  python3 - "$d" <<'PYM14C'
import hashlib, pathlib, struct, sys

def pe_authenticode_sha256(path: pathlib.Path) -> bytes:
    data = path.read_bytes()
    pe_off = struct.unpack_from("<I", data, 0x3C)[0]
    num_sec = struct.unpack_from("<H", data, pe_off + 6)[0]
    opt_sz = struct.unpack_from("<H", data, pe_off + 20)[0]
    opt_off = pe_off + 24
    magic = struct.unpack_from("<H", data, opt_off)[0]
    checksum_off = opt_off + 64
    cert_dd_off = opt_off + (144 if magic == 0x20B else 128)
    size_of_headers = struct.unpack_from("<I", data, opt_off + 60)[0]
    cert_rva, cert_sz = struct.unpack_from("<II", data, cert_dd_off)
    h = hashlib.sha256()
    h.update(data[0:checksum_off])
    h.update(data[checksum_off + 4:cert_dd_off])
    h.update(data[cert_dd_off + 8:size_of_headers])
    sec_off = opt_off + opt_sz
    secs = []
    for i in range(num_sec):
        s_off = sec_off + i * 40
        sz_raw, ptr_raw = struct.unpack_from("<II", data, s_off + 16)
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

base = pathlib.Path(sys.argv[1])
for cfg_rel, dxvk_rel, radv_rel in (
    ("d3d11/amdgpu_wddm_d3d11.config", "d3d11/amdgpu_wddm_dxvk.dll", "d3d11/amdgpu_wddm_radv_d3d11.dll"),
    ("wow64/d3d11/amdgpu_wddm_d3d1132.config", "wow64/d3d11/amdgpu_wddm_dxvk32.dll", "wow64/d3d11/amdgpu_wddm_radv_d3d1132.dll"),
):
    cfg_p, dxvk_p, radv_p = base / cfg_rel, base / dxvk_rel, base / radv_rel
    if not (cfg_p.is_file() and dxvk_p.is_file() and radv_p.is_file()):
        continue
    b = bytearray(cfg_p.read_bytes())
    if len(b) == 132 and b[:4] == b"M14C":
        ver = struct.unpack_from("<I", b, 4)[0]
        if ver >= 3:
            b[68:100] = pe_authenticode_sha256(dxvk_p)
            b[100:132] = pe_authenticode_sha256(radv_p)
        else:
            b[4:8] = (2).to_bytes(4, "little")
            b[68:100] = hashlib.sha256(dxvk_p.read_bytes()).digest()
            b[100:132] = hashlib.sha256(radv_p.read_bytes()).digest()
        cfg_p.write_bytes(b)
PYM14C
done < <(find "$OUT_DIR" -type f -name ps5gpu.inf -printf '%h\n')

# Regenerate and sign every .cat matching an .inf folder (include .bin/.dat as --flat for MediaTek firmware!)
while IFS= read -r inf; do
  dir="$(dirname "$inf")"
  stem="$(basename "$inf" .inf)"
  cat_file="$dir/$stem.cat"
  [ -f "$cat_file" ] || continue
  args=(--name "$stem.cat" --out "$cat_file.unsigned")
  while IFS= read -r f; do
    case "${f,,}" in
      *.sys|*.dll|*.exe) args+=(--pe "$f") ;;
      *.cat) ;;
      *) args+=(--flat "$f") ;;
    esac
  done < <(find "$dir" -type f | sort)
  python3 "$MAKE_CAT" "${args[@]}"
  rm -f "$cat_file"
  osslsigncode sign -certs "$PKI_DIR/ps5-drv-chain.crt" -key "$PKI_DIR/ps5-drv.key" \
    -n "PSWloader ${RELEASE_VERSION:-v1.4} ($stem.cat)" -h sha256 -in "$cat_file.unsigned" -out "$cat_file" >/dev/null
  rm -f "$cat_file.unsigned"
done < <(find "$OUT_DIR" -name "*.inf" | sort)

echo "[6/6] Patching ALL installer scripts for PSWloader ${RELEASE_VERSION} CKS (Secure Boot ON, testsigning OFF)..."

# 6a) Stamp release version & expected driver versions idempotently into canonical repo scripts
# (All legacy v1.2->v1.3 mutation blocks have been folded directly into the canonical repo sources.)
python3 - "$OUT_DIR" << 'PYSTAMP'
import os, re, sys
from pathlib import Path

out = Path(sys.argv[1])
rel  = os.environ.get("RELEASE_VERSION", "v1.4")
fw   = os.environ.get("RELEASE_FWREV", "r6.2.61")
kmd  = os.environ.get("KMD_DRIVERVER", "40.7.216.1342")
pwr  = os.environ.get("PS5PWR_DRIVERVER", "1.36.24.0")
gbe  = os.environ.get("PS5GBE_VER", "1.0.15.0")
wifi = os.environ.get("PS5WIFI_VER", "1.0.34.0")
btx  = os.environ.get("PS5BTX_VER", "0.10.15.0")

# psw-specialize.ps1: version.txt value
spec = out / "sources/$OEM$/$$/Setup/Scripts/psw-specialize.ps1"
if spec.is_file():
    t = spec.read_text(encoding="utf-8")
    t2 = re.sub(r"(Set-Content -LiteralPath \(Join-Path \$espVerDir 'version\.txt'\) -Value ')[^']+(')", rf"\g<1>{rel}\g<2>", t, count=1)
    if t2 != t:
        spec.write_text(t2, encoding="utf-8")

# PSW/psw-drivers.cmd: PSWVER= (preserve CRLF)
drv = out / "PSW/psw-drivers.cmd"
if drv.is_file():
    t = drv.read_text(encoding="utf-8").replace("\r\n", "\n")
    t2 = re.sub(r'set "PSWVER=[^"]*"', f'set "PSWVER={rel}"', t, count=1)
    if t2 != t:
        drv.write_bytes(t2.replace("\n", "\r\n").encode("utf-8"))

# PSWSelfCheck.ps1: expected driver versions & release/fw tags
sc = out / "sources/$OEM$/$1/PSWSetup/payload/tools/selfcheck/PSWSelfCheck.ps1"
if sc.is_file():
    t = sc.read_text(encoding="utf-8")
    t2 = re.sub(
        r"\$expect = @\{[^}]+\}",
        f"$expect = @{{ bc250kmd = '{kmd}'; ps5pwr = '{pwr}'; ps5gbe = '{gbe}'; ps5wifi = '{wifi}'; mtkwlex = '3.6.0.1435'; mtkwecx = '26.40.3.70'; ps5btx = '{btx}' }}",
        t, count=1
    )
    t2 = re.sub(r"expected versions for PSWloader v[0-9A-Za-z._-]+", f"expected versions for PSWloader {rel}", t2)
    t2 = re.sub(r"'Version v[0-9A-Za-z._-]+ is installed\.'", f"'Version {rel} is installed.'", t2)
    t2 = re.sub(r"\$relVer = 'v[0-9A-Za-z._-]+'", f"$relVer = '{rel}'", t2)
    t2 = re.sub(r"PSWloader v[0-9A-Za-z._-]+ \(r6\.[0-9.]+\)", f"PSWloader {rel} ({fw})", t2)
    t2 = re.sub(r"newer than v[0-9A-Za-z._-]+ r6\.[0-9.]+", f"newer than {rel} {fw}", t2)
    t2 = re.sub(r"=== PSWloader v[0-9A-Za-z._-]+ Security,", f"=== PSWloader {rel} Security,", t2)
    if t2 != t:
        sc.write_text(t2, encoding="utf-8")

# psw-welcome.ps1: $Version
wel = out / "sources/$OEM$/$1/PSWSetup/payload/scripts/psw-welcome.ps1"
if wel.is_file():
    t = wel.read_text(encoding="utf-8")
    t2 = re.sub(r"\$Version = '[^']+'", f"$Version = '{rel}'", t, count=1)
    if t2 != t:
        wel.write_text(t2, encoding="utf-8")

# ps5-postboot.ps1: Wi-Fi cold restart banner version
pb = out / "sources/$OEM$/$1/PSWSetup/payload/scripts/ps5-postboot.ps1"
if pb.is_file():
    t = pb.read_text(encoding="utf-8")
    t2 = re.sub(r"'PSWloader v[0-9A-Za-z._-]+ - Wi-Fi Cold Restart Required'", f"'PSWloader {rel} - Wi-Fi Cold Restart Required'", t)
    if t2 != t:
        pb.write_text(t2, encoding="utf-8")

print(f"  Stamped canonical repo scripts for {rel} ({fw}) OK")
PYSTAMP

# 6b) Build & sign native Win32/C++ WinPE & Windows helpers
  # Compile native Win32 pswsvc.exe (modular: usb, nvme, wim, diag, logic)
  x86_64-w64-mingw32-gcc -municode -O2 -Wall -Wextra -static -s -Wl,--no-insert-timestamp \
    -I"$REPO/installer/pswsvc" \
    "$REPO/installer/pswsvc/pswsvc.c" \
    "$REPO/installer/pswsvc/pswsvc_usb.c" \
    "$REPO/installer/pswsvc/pswsvc_nvme.c" \
    "$REPO/installer/pswsvc/pswsvc_wim.c" \
    "$REPO/installer/pswsvc/pswsvc_diag.c" \
    -o "$OUT_DIR/PSW/pswsvc.exe" -ladvapi32 -lsetupapi -lcfgmgr32 -luser32 -lcrypt32 -lversion -lpsapi
  sign_pe "$OUT_DIR/PSW/pswsvc.exe"
  echo "  Built & signed PSW/pswsvc.exe ($(stat -c%s "$OUT_DIR/PSW/pswsvc.exe") bytes) OK"
  # Compile native Win32 pswui.exe (minimal WinPE Dashboard, early language picker, drive speed/port diagnostics, live monitor)
  x86_64-w64-mingw32-gcc -municode -mwindows -O2 -Wall -Wextra -static -s -Wl,--no-insert-timestamp \
    -DPSW_UI_VERSION="L\"PSWloader ${RELEASE_VERSION:-v1.4}\"" \
    -I"$REPO/installer/pswui" "$REPO/installer/pswui/pswui.c" -o "$OUT_DIR/PSW/pswui.exe" -lgdi32 -luser32 -lshell32
  sign_pe "$OUT_DIR/PSW/pswui.exe"
  echo "  Built & signed PSW/pswui.exe ($(stat -c%s "$OUT_DIR/PSW/pswui.exe") bytes) OK"
  # Compile native Win32 ESP CKS + installing.flag sync + target build eligibility gate + 0-byte empty USB disk hider
  x86_64-w64-mingw32-gcc -municode -mwindows -O2 -Wall -Wextra -static -s -Wl,--no-insert-timestamp \
    -DPSW_RELEASE_VER="\"${RELEASE_VERSION:-v1.4}\"" \
    "$REPO/v1.3-beta/installer/pswcks.c" -o "$OUT_DIR/PSW/pswcks.exe" -lsetupapi -lcfgmgr32 -lversion -ladvapi32 -luser32
  sign_pe "$OUT_DIR/PSW/pswcks.exe"
  rm -f "$OUT_DIR/PSW/psw-cks-sync.cmd"
  echo "  Built & signed PSW/pswcks.exe ($(stat -c%s "$OUT_DIR/PSW/pswcks.exe") bytes) OK"
  # Compile & sign native Win32/GDI+ ETW FPS/Performance Overlay helper
  OV_DST="$OUT_DIR/sources/\$OEM\$/\$1/PSWSetup/payload/tools/dashboard/PSWOverlay.exe"
  x86_64-w64-mingw32-g++ -std=c++17 -O2 -Wall -Wextra -s -municode -mwindows \
    -static-libgcc -static-libstdc++ -static -Wl,--no-insert-timestamp \
    "$REPO/installer/overlay/PSWOverlay.cpp" -o "$OV_DST" \
    -lgdiplus -lgdi32 -luser32 -ladvapi32 -lpdh -lpsapi -ldxgi -lshell32 -lole32 -lkernel32 -lpthread
  sign_pe "$OV_DST"
  echo "  Built & signed payload/tools/dashboard/PSWOverlay.exe ($(stat -c%s "$OV_DST") bytes) OK"
  # Compile & sign native Win32 DualSense Controller daemon (Auto-Connect LED Sync, Full RGB Spectrum/Flow, Desktop Mode)
  CTRL_DST="$OUT_DIR/sources/\$OEM\$/\$1/PSWSetup/payload/tools/dashboard/PSWController.exe"
  x86_64-w64-mingw32-g++ -std=c++17 -O2 -Wall -Wextra -s -municode -mwindows \
    -static-libgcc -static-libstdc++ -static -Wl,--no-insert-timestamp \
    "$REPO/installer/controller/PSWController.cpp" -o "$CTRL_DST" \
    -lhid -lsetupapi -luser32 -lgdi32 -ladvapi32 -lshell32 -lpsapi -lole32 -lkernel32 -lpthread
  sign_pe "$CTRL_DST"
  echo "  Built & signed payload/tools/dashboard/PSWController.exe ($(stat -c%s "$CTRL_DST") bytes) OK"
  # Compile & sign PSWSetup.exe launcher (with current PSWSetup.rc ProductVersion)
  SETUP_DST="$OUT_DIR/sources/\$OEM\$/\$1/PSWSetup/PSWSetup.exe"
  ( cd "$REPO/installer/launcher" && sh build.sh >/dev/null )
  cp "$REPO/installer/launcher/PSWSetup.exe" "$SETUP_DST"
  sign_pe "$SETUP_DST"
  echo "  Built & signed PSWSetup/PSWSetup.exe ($(stat -c%s "$SETUP_DST") bytes) OK"
  # Compile & sign native Win32 PSW-WifiGuard service + CLI helper (MediaTek PCIe Wi-Fi warm-reboot guard)
  WIFIGUARD_DST="$OUT_DIR/sources/\$OEM\$/\$1/PSWSetup/payload/scripts/ps5-wifiguard.exe"
  ( cd "$REPO/wifiguard" && sh build.sh >/dev/null )
  cp "$REPO/wifiguard/out/ps5-wifiguard.unsigned.exe" "$WIFIGUARD_DST"
  sign_pe "$WIFIGUARD_DST"
  echo "  Built & signed payload/scripts/ps5-wifiguard.exe ($(stat -c%s "$WIFIGUARD_DST") bytes) OK"

# Safety gate: refuse any active 'testsigning on' or 'SecureBootOff' left in the v1.3-beta stick!
# (allowed: the stick's own BCD in psw-drivers.cmd for WinPE, and PSWFix.ps1's SecureBoot-OFF compatibility fallback)
if grep -rn -iE "testsigning['\", ]+on|SecureBootOff" "$OUT_DIR" --include="*.ps1" --include="*.cmd" --include="*.bat" --include="*.xml" \
   | grep -v -E 'psw-drivers\.cmd:[0-9]+:[[:space:]]*bcdedit /store %%B /set (\{default\}|\{7619dcc9-fafe-11d9-b411-000476eba25f\}|\{bootmgr\}) testsigning on' \
   | grep -v -E 'PSWFix\.ps1:[0-9]+:(#.*bcdedit testsigning on|[[:space:]]*\$out = \(& bcdedit\.exe /set .\{current\}. testsigning on)' ; then
  echo "REFUSED: leftover testsigning=on or SecureBootOff found in $OUT_DIR!" >&2
  exit 1
fi

# v1.4.1: Stage signed LunarG Vulkan Runtime 1.4.363.0 loader (System32 + SysWOW64 vulkan-1.dll) from NAGi 39v10 upstream
VULKANRT_VER="1.4.363.0"
VULKANRT_NAME="VulkanRT-X64-${VULKANRT_VER}-Installer.exe"
VULKANRT_SHA="3f03bda2522d1d10d05461ce8a47364f9af6f5dc8642b7c45e43943dba164303"
VULKANRT_CACHE="/root/ps5-v1.3.4-out/redist/${VULKANRT_NAME}"
if [ ! -f "$VULKANRT_CACHE" ]; then
  mkdir -p "$(dirname "$VULKANRT_CACHE")"
  NAGI_ZIP="/root/ps5-v1.3.4-out/upstream-39v10/amdgpu-wddm-tester-0.7.216.122-tester.39v10.zip"
  [ -f "$NAGI_ZIP" ] || { echo "MISSING $NAGI_ZIP for $VULKANRT_NAME" >&2; exit 1; }
  unzip -p "$NAGI_ZIP" "*/files/payload/redist/${VULKANRT_NAME}" > "${VULKANRT_CACHE}.tmp"
  mv -f "${VULKANRT_CACHE}.tmp" "$VULKANRT_CACHE"
fi
got_vk_sha=$(sha256sum "$VULKANRT_CACHE" | cut -d' ' -f1)
[ "$got_vk_sha" = "$VULKANRT_SHA" ] || { echo "SHA256 MISMATCH for $VULKANRT_CACHE ($got_vk_sha != $VULKANRT_SHA)" >&2; exit 1; }
mkdir -p "$OUT_DIR/sources/\$OEM\$/\$1/PSWSetup/payload/redist"
cp "$VULKANRT_CACHE" "$OUT_DIR/sources/\$OEM\$/\$1/PSWSetup/payload/redist/${VULKANRT_NAME}"

# v1.4.4: Stage unmodified fursonek/smooth v0.6.0 (GPL-3.0) optional lightweight Windows 11 shell
SMOOTH_VER="0.6.0"
SMOOTH_SHA="bf679294d0c67624f6a3b18cb7696f0d0abe8dab573194613a09f0adfe42cfc8"
SMOOTH_CACHE="${SMOOTH_CACHE:-/root/ps5-windows-native-work/smooth-v${SMOOTH_VER}/smooth.exe}"
[ -f "$SMOOTH_CACHE" ] || { echo "MISSING $SMOOTH_CACHE (fursonek/smooth v${SMOOTH_VER})" >&2; exit 1; }
got_smooth_sha=$(sha256sum "$SMOOTH_CACHE" | cut -d' ' -f1)
[ "$got_smooth_sha" = "$SMOOTH_SHA" ] || { echo "SHA256 MISMATCH for $SMOOTH_CACHE ($got_smooth_sha != $SMOOTH_SHA)" >&2; exit 1; }
mkdir -p "$OUT_DIR/sources/\$OEM\$/\$1/PSWSetup/payload/tools/dashboard"
cp "$SMOOTH_CACHE" "$OUT_DIR/sources/\$OEM\$/\$1/PSWSetup/payload/tools/dashboard/smooth.exe"
echo "  Staged payload/tools/dashboard/smooth.exe v${SMOOTH_VER} (sha256 verified) OK"

# Refresh payload manifest.json SHA-256 hashes if manifest.json exists
MANIFEST="$OUT_DIR/sources/\$OEM\$/\$1/PSWSetup/payload/manifest.json"
if [ -f "$MANIFEST" ]; then
  python3 - "$MANIFEST" << 'PYEOF'
import hashlib, json, sys
from pathlib import Path
mpath = Path(sys.argv[1])
pdir = mpath.parent
data = json.loads(mpath.read_text())
# PSWSetup component Tpm installs from these two files - add them when the base manifest predates them
have = {i.get("path", "").replace("\\", "/") for i in data.get("files", [])}
for rel in ("drivers/ps5tpm/ps5tpm.sys", "drivers/ps5tpm/ps5tpmd.exe"):
    if rel not in have:
        if not (pdir / rel).is_file():
            sys.exit(f"MISSING payload/{rel} (PSWSetup component Tpm)")
        data.setdefault("files", []).append({"component": "Tpm", "path": rel})
# v1.3.2: the Dashboard's update worker, update screen, and display rescue script (component Dashboard)
for rel in ("tools/dashboard/PSWLang.ps1", "tools/dashboard/PSWOverlay.exe", "tools/dashboard/PSWController.exe", "tools/dashboard/smooth.exe", "tools/dashboard/PSWUpdateRun.ps1", "tools/dashboard/PSWUpdateScreen.ps1", "tools/dashboard/PSWDisplay.ps1", "tools/dashboard/lang/de.json", "tools/dashboard/lang/es.json", "tools/dashboard/lang/fr.json", "tools/dashboard/lang/pt.json", "tools/dashboard/lang/zh-CN.json"):
    if rel not in have:
        if not (pdir / rel).is_file():
            sys.exit(f"MISSING payload/{rel} (PSWSetup component Dashboard)")
        data.setdefault("files", []).append({"component": "Dashboard", "path": rel})
        have.add(rel)
# v1.4: Shared PSWCore PowerShell helper module (available in both Stick and Updater payloads)
if "tools/PSWCore.psm1" not in have:
    if not (pdir / "tools/PSWCore.psm1").is_file():
        sys.exit("MISSING payload/tools/PSWCore.psm1")
    data.setdefault("files", []).append({"component": "Dashboard", "path": "tools/PSWCore.psm1"})
    have.add("tools/PSWCore.psm1")
# v1.4: End-to-end encrypted anonymous diagnostics client (installed to both SelfCheck and Dashboard)
if "tools/selfcheck/PSWDiagUpload.ps1" not in have:
    if not (pdir / "tools/selfcheck/PSWDiagUpload.ps1").is_file():
        sys.exit("MISSING payload/tools/selfcheck/PSWDiagUpload.ps1 (PSWSetup component SelfCheck/Dashboard)")
    data.setdefault("files", []).append({"component": "SelfCheck", "path": "tools/selfcheck/PSWDiagUpload.ps1"})
    have.add("tools/selfcheck/PSWDiagUpload.ps1")
# v1.4.4-beta.2: read-only M.2 GPT primary partition-table backup (#114 protection)
if "tools/selfcheck/Backup-M2PartitionTable.ps1" not in have:
    if (pdir / "tools/selfcheck/Backup-M2PartitionTable.ps1").is_file():
        data.setdefault("files", []).append({"component": "SelfCheck", "path": "tools/selfcheck/Backup-M2PartitionTable.ps1"})
        have.add("tools/selfcheck/Backup-M2PartitionTable.ps1")
# v1.3.4: GameOS -> Windows Bluetooth pairing sync helper (component Tasks)
if "scripts/PSWBluetoothSync.ps1" not in have:
    if not (pdir / "scripts/PSWBluetoothSync.ps1").is_file():
        sys.exit("MISSING payload/scripts/PSWBluetoothSync.ps1 (PSWSetup component Tasks)")
    data.setdefault("files", []).append({"component": "Tasks", "path": "scripts/PSWBluetoothSync.ps1"})
    have.add("scripts/PSWBluetoothSync.ps1")
# v1.4.3: PSW-WifiGuard service + CLI helper for PS5 MediaTek PCIe Wi-Fi warm-reboot protection (component NetMsi)
if "scripts/ps5-wifiguard.exe" not in have:
    if not (pdir / "scripts/ps5-wifiguard.exe").is_file():
        sys.exit("MISSING payload/scripts/ps5-wifiguard.exe (PSWSetup component NetMsi)")
    data.setdefault("files", []).append({"component": "NetMsi", "path": "scripts/ps5-wifiguard.exe"})
    have.add("scripts/ps5-wifiguard.exe")
# v1.3.3-r2 (fixes #64/#45): auto-include every file under drivers/bc250kmd/ (e.g. mft/, adl/, wow64/adl/) so
# PSWSetup.ps1 Install-DriverPackage always stages every source file referenced by ps5gpu.inf.
gpu_dir = pdir / "drivers" / "bc250kmd"
if gpu_dir.is_dir():
    for fp in sorted(gpu_dir.rglob("*")):
        if not fp.is_file():
            continue
        rel = fp.relative_to(pdir).as_posix()
        if rel not in have:
            data.setdefault("files", []).append({"component": "Gpu", "path": rel})
            have.add(rel)
btx_dir = pdir / "drivers" / "ps5btx"
if btx_dir.is_dir():
    for fp in sorted(btx_dir.rglob("*")):
        if not fp.is_file():
            continue
        rel = fp.relative_to(pdir).as_posix()
        if rel not in have:
            data.setdefault("files", []).append({"component": "Bluetooth", "path": rel})
            have.add(rel)
ags_dir = pdir / "drivers" / "ps5ags"
for rel in ("drivers/ps5ags/atidxx64.dll", "drivers/ps5ags/atidxx32.dll"):
    if not (pdir / rel).is_file():
        sys.exit(f"MISSING payload/{rel} (PSWSetup component Gpu / ps5ags)")
if ags_dir.is_dir():
    for fp in sorted(ags_dir.rglob("*")):
        if not fp.is_file():
            continue
        rel = fp.relative_to(pdir).as_posix()
        if rel not in have:
            data.setdefault("files", []).append({"component": "Gpu", "path": rel})
            have.add(rel)
vkrt_rel = "redist/VulkanRT-X64-1.4.363.0-Installer.exe"
if (pdir / vkrt_rel).is_file() and vkrt_rel not in have:
    data.setdefault("files", []).append({"component": "VCRedist", "path": vkrt_rel, "version": "1.4.363.0"})
    have.add(vkrt_rel)
updated = 0
for item in data.get("files", []):
    rel = item.get("path", "").replace("\\", "/")
    fp = pdir / rel
    if fp.is_file():
        item["sha256"] = hashlib.sha256(fp.read_bytes()).hexdigest()
        item["size"] = fp.stat().st_size
        updated += 1
mpath.write_text(json.dumps(data, indent=2) + "\n")
print(f"Updated {updated} SHA-256 entries in payload/manifest.json")
PYEOF
fi

# v1.3.4: Centralize ALL logs into PSWLOGS/ and keep Install-Files root + PSW/ spotless
mkdir -p "$OUT_DIR/PSWLOGS/firmware"
for fw_slot in PS5UEFI.LOG PS5WARM.LOG PS5RESCU.LOG; do
  if [ -f "$OUT_DIR/$fw_slot" ]; then
    mv -f "$OUT_DIR/$fw_slot" "$OUT_DIR/PSWLOGS/firmware/$fw_slot"
  fi
  if [ ! -f "$OUT_DIR/PSWLOGS/firmware/$fw_slot" ]; then
    python3 -c 'import sys; b=b"PS5LOGFILE1".ljust(16,b"\0")+b"\0"*65552; open(sys.argv[1],"wb").write(b)' "$OUT_DIR/PSWLOGS/firmware/$fw_slot"
  fi
done
rm -f "$OUT_DIR/pswloader.txt" "$OUT_DIR/PSW/"*.log "$OUT_DIR/PSW/restarted-for-testsigning.txt" "$OUT_DIR/PSW/watermark-patched.txt" "$OUT_DIR/PSW/winpe-language.txt" "$OUT_DIR/PSW/winpe-diagnostics.txt"
rm -rf "$OUT_DIR/PSW/logs"
: > "$OUT_DIR/PSWLOGS/pswloader.txt"
cat > "$OUT_DIR/PSWLOGS/README.txt" << 'PSWLOGSEOF'
PSWloader Centralized Logs (PSWLOGS)
All logs across PSWloader.elf (GameOS payload), UEFI firmware (LogExportDxe),
warm-reboots, WinPE drivers/setup (run-0..9), target Windows Setup phases
(target-specialize / target-setupcomplete), and Support-ZIPs are stored here.
pswloader.txt in this folder is automatically written by PSWloader.elf and UEFI.
PSWLOGSEOF
echo "  Centralized logs into PSWLOGS/ (clean root & PSW/) OK"

# Safety check: refuse any private key in the output stick!
if find "$OUT_DIR" \( -name "*.key" -o -name "*.pfx" -o -name "*.p12" \) | grep -q .; then
  echo "REFUSED: private key found in $OUT_DIR!" >&2
  exit 1
fi

ZIP_OUT="${ZIP_OUT:-$(dirname "$OUT_DIR")/pswloader-${RELEASE_VERSION:-v1.4}-Install-Files.zip}"
rm -f "$ZIP_OUT"
(cd "$OUT_DIR" && find . -type f | sort | zip -X -q -@ "$ZIP_OUT")
du -sh "$OUT_DIR" "$ZIP_OUT"
sha256sum "$ZIP_OUT"
