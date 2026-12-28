#!/bin/bash
# PSWloader Single Source of Truth for release versions & required minimums.
# Sourced by build-v1.3-uefi.sh, make-v1.3-release-stick.sh, make-v1.3-updater.sh,
# verify-release.sh, build-release.sh, and driver signing scripts.
# Every build FAILS HARD if any version or artifact is older than or mismatched with this spec.

SPEC_RELEASE_VERSION="v1.4.4-beta.1"
SPEC_RELEASE_DATE="2026-12-29"
SPEC_RELEASE_DATE_US="12/29/2026"
SPEC_RELEASE_FWREV="r6.2.80"
SPEC_MIN_FIRMWARE="r6.0.0"
SPEC_MIN_INSTALLED="v1.3"
SPEC_ELF_REQUIRED="1"
SPEC_ELF_REQUIRED_REV="r6.2.80"
SPEC_ELF_REQUIRED_VERSION="v1.4.4-beta.1"

# Required driver & user-mode versions (builds FAIL if older or mismatched)
# v1.4-beta-r7: fixes 7 live-PS5-Pro-verified root causes over r6:
#   1) UEFI stage2-cks-try.flag double-trigger (gated on InStage2 = Installing && !stage2-done.flag; prevents killing Secure Boot on Boot 3)
#   2) PSWSetup.ps1 Preflight SecureBootOrCompat (stops aborting GPU/Dashboard/Thermal/Audio/Wi-Fi setup in Test-Signing compat mode)
#   3) psw-setupcomplete.ps1 syntax corruption fix + ESP stage2-done.flag / stage2-cks-try.flag OOBE transition safeguard
#   4) PSWSelfCheck.ps1 anonymizer SYSTEM/<user> filter (stops corrupting "System" -> "<user>" in exported logs/registry)
#   5) ps5-diag-uefi.h fallback ESP check (stops false ORANGE "no config ESP" warning on USB Windows installs)
#   6) pswui_data.h reload_diag_files() before write_winpe_telemetry_json() (fixes stale "isPro": false in winpe-telemetry.json)
#   7) bc250kmd 40.7.216.1304: fallback zero CLK4_CLK2_CURRENT_CNT in display_timing_snapshot.h (fixes PS5 Pro Viola 1002:13DA Code 43 / 0xC000009C)
#   8) r6.2.43 + PSWloader.elf: generic zero-USB-stick PS5 Pro Viola GPU firmware (viola_*.bin) RAM->ESP->Windows handoff (PS5VFW01 -> \PSWloader\viola\)
#   9) bc250kmd 40.7.216.1306: enable PS5 Pro Viola 30 WGPs right after RLC Stage 5 + max_cu_per_sh=16, keep RLC-SMU handshake on Viola, retry WGP report, and zero-pad PSP staging (fixes Code 43 KCQ enable -62 / WGP rc -5 with native viola_*.bin)
# v1.4-beta-r8 (#94):
#  10) Unified 80 C GameOS-quiet EMC backup table across UEFI (r6.2.44), ps5pwr (1.36.12.0), and hard-freeze failsafe, plus simplified Default/Custom fan curve in ps5pwr & Dashboard
#  11) bc250kmd 40.7.216.1307: combine patches 0007 (CLK4_CLK2_CURRENT_CNT==0 display timing fallback) + 0008 + 0009 into one binary for PS5 Pro Viola
#  12) ps5pwr 1.36.13.0: defer PS5 Pro CPU bridge SMU calls until IOCTL_PS5PWR_GPU_FW reports viola_fw=1, wake unprimed RESP==0 via GET_VERSION (ps5_smu_wake_if_zero), and run s5_quiesce in IRP_MJ_SHUTDOWN before RLC stop (fixes warm-reentry ViolaWgpResult=-2 / CpuBridgeError=-7)
SPEC_KMD_DRIVERVER="40.7.216.1360"
SPEC_UMD_VERSION="40.7.216.122"
SPEC_NAGI_UPSTREAM_REPO="D-Ogi/amdgpu-wddm"
SPEC_NAGI_UPSTREAM_TAG="v0.7.216.122-tester.39v10"
SPEC_NAGI_UPSTREAM_COMMIT="e5210d3a93f61b0c64e2f0c20817f640b3ab3b44"
SPEC_NAGI_PATCHES_DIR="/root/nagi-ps5-patches"
SPEC_NAGI_UPSTREAM_CACHE="${SPEC_NAGI_UPSTREAM_CACHE:-/root/ps5-v1.4-out/upstream-39v10}"
SPEC_PS5PWR_DRIVERVER="1.36.47.0"
SPEC_PS5NVMSI_VER="0.9.12.0"
SPEC_PS5M2FLT_VER="1.2.6.0"
SPEC_PS5WIFI_VER="1.0.38.0"
SPEC_PS5GBE_VER="1.0.16.0"
SPEC_PS5BTX_VER="0.10.16.0"

# Expected installer & thermal minimums
SPEC_PSWSETUP_VER="0.7.3"
SPEC_THERMAL_MGR_MIN_VER="1.13.0"

# Unsigned SHA-256 blacklist (abandoned 1 GB UMA bc250kmd-1250 & stale v1.3 bc250kmd-1233)
BLACKLIST_KMD_SHA256="3cd76c4e9511afb57c70bc43f493f9229b83d1182fa30e7e3207dc34e7a087f7 3c4b481d114e545a0ce746c05df3a76daa180f146ee347ede6ae51cd966932d3"

# Apply spec defaults when caller did not override
RELEASE_VERSION="${RELEASE_VERSION:-$SPEC_RELEASE_VERSION}"
RELEASE_DATE="${RELEASE_DATE:-$SPEC_RELEASE_DATE}"
RELEASE_DATE_US="${RELEASE_DATE_US:-$SPEC_RELEASE_DATE_US}"
RELEASE_FWREV="${RELEASE_FWREV:-$SPEC_RELEASE_FWREV}"
ELF_REQUIRED="${ELF_REQUIRED:-$SPEC_ELF_REQUIRED}"
ELF_REQUIRED_REV="${ELF_REQUIRED_REV:-$SPEC_ELF_REQUIRED_REV}"
ELF_REQUIRED_VERSION="${ELF_REQUIRED_VERSION:-$SPEC_ELF_REQUIRED_VERSION}"
KMD_DRIVERVER="${KMD_DRIVERVER:-$SPEC_KMD_DRIVERVER}"
UMD_VERSION="${UMD_VERSION:-$SPEC_UMD_VERSION}"
PS5PWR_DRIVERVER="${PS5PWR_DRIVERVER:-$SPEC_PS5PWR_DRIVERVER}"
PS5WIFI_VER="${PS5WIFI_VER:-$SPEC_PS5WIFI_VER}"
PS5GBE_VER="${PS5GBE_VER:-$SPEC_PS5GBE_VER}"
PS5BTX_VER="${PS5BTX_VER:-$SPEC_PS5BTX_VER}"
PS5M2FLT_VER="${PS5M2FLT_VER:-$SPEC_PS5M2FLT_VER}"

# Auto-bump reported AMD Software: Adrenalin Edition identity from release date + KMD build
_PSW_AMD_META="$(python3 - "$RELEASE_DATE" "$KMD_DRIVERVER" <<'PYAMD'
import datetime, sys
rel_d, kmd = sys.argv[1], sys.argv[2]
today = datetime.datetime.now(datetime.timezone.utc).strftime("%Y-%m-%d")
eff = max(rel_d, today) if (len(rel_d) == 10 and rel_d[4] == "-") else today
yy = eff[2:4]
mm_int = int(eff[5:7])
yymmdd = eff[2:4] + eff[5:7] + eff[8:10]
try:
    kmd_tail = int(kmd.split(".")[-1])
except Exception:
    kmd_tail = 1316
build_num = 418500 + kmd_tail
adrenalin = f"{yy}.{mm_int}.1"
rel_str = f"{yy}.20.21.02-{yymmdd}a-{build_num}C-AMD-Software-Adrenalin-Edition"
print(f"{adrenalin}|{rel_str}")
PYAMD
)"
SPEC_AMD_ADRENALIN_VER="${_PSW_AMD_META%%|*}"
SPEC_AMD_RELEASE_VER="${_PSW_AMD_META#*|}"
AMD_ADRENALIN_VER="${AMD_ADRENALIN_VER:-$SPEC_AMD_ADRENALIN_VER}"
AMD_RELEASE_VER="${AMD_RELEASE_VER:-$SPEC_AMD_RELEASE_VER}"
export AMD_ADRENALIN_VER AMD_RELEASE_VER

# Enforce that no build can silently run with an older version or unapproved beta tag
psw_require_latest() {
  python3 - "$RELEASE_VERSION" "$SPEC_RELEASE_VERSION" \
            "$RELEASE_FWREV" "$SPEC_RELEASE_FWREV" \
            "$KMD_DRIVERVER" "$SPEC_KMD_DRIVERVER" \
            "$PS5PWR_DRIVERVER" "$SPEC_PS5PWR_DRIVERVER" \
            "$UMD_VERSION" "$SPEC_UMD_VERSION" \
            "$PS5WIFI_VER" "$SPEC_PS5WIFI_VER" \
            "$PS5GBE_VER" "$SPEC_PS5GBE_VER" \
            "$PS5BTX_VER" "$SPEC_PS5BTX_VER" \
            "${ALLOW_PRERELEASE:-0}" \
            "${PSW_RELEASE_CHANNEL:-}" <<'PYVER'
import re, sys
rv, srv, fw, sfw, kmd, skmd, pwr, spwr, umd, sumd, wifi, swifi, gbe, sgbe, btx, sbtx, allow_pre, channel = sys.argv[1:19]

STRICT_REL_RE = re.compile(r'^v(\d+)\.(\d+)\.(\d+)(?:-beta\.([1-9]\d*))?$')

def check_strict_release_ver(label, v):
    m = STRICT_REL_RE.match(v)
    if not m:
        raise SystemExit(
            f"VERSION GATE FAILED: {label}={v!r} does not match strict SemVer ^vX.Y.Z(-beta.N)?$"
        )
    maj, mn, pat = int(m.group(1)), int(m.group(2)), int(m.group(3))
    if maj == 1 and mn == 4 and 11 <= pat <= 29:
        raise SystemExit(
            f"VERSION GATE FAILED: {label}={v!r} is in reserved/blocked range v1.4.11..v1.4.29 (use v1.4.4..v1.4.10 or v1.5.0)"
        )
    return m

m_rv = check_strict_release_ver("RELEASE_VERSION", rv)
check_strict_release_ver("SPEC_RELEASE_VERSION", srv)

ch = channel.strip().lower()
if ch == "main" and m_rv.group(4) is not None:
    raise SystemExit(f"VERSION GATE FAILED: RELEASE_VERSION={rv!r} has -beta.N suffix on channel=main")
if ch == "beta" and m_rv.group(4) is None:
    raise SystemExit(f"VERSION GATE FAILED: RELEASE_VERSION={rv!r} must use -beta.N suffix on channel=beta")

def pver(v):
    m = re.match(r'^\s*[vVrR]?(\d+(?:\.\d+)*)(?:-(\S+))?\s*$', v)
    if not m:
        raise SystemExit(f"VERSION GATE FAILED: invalid version string {v!r}")
    nums = [int(x) for x in m.group(1).split('.')]
    if nums == [1, 3, 31]:
        nums = [1, 3, 3, 1]
    elif len(nums) == 3 and nums[0] == 1 and nums[1] == 4 and 11 <= nums[2] <= 19:
        nums = [1, 4, 1, nums[2] - 10]
    elif len(nums) == 3 and nums[0] == 1 and nums[1] == 4 and 21 <= nums[2] <= 29:
        nums = [1, 4, 2, nums[2] - 20]
    while len(nums) < 4:
        nums.append(0)
    pre = m.group(2)
    if pre is None:
        return (nums, 1, ())
    parts = tuple((0, int(tok)) if tok.isdigit() else (1, tok.lower()) for tok in re.findall(r'\d+|\D+', pre))
    return (nums, 0, parts)

if allow_pre != "1" and rv != srv and ("beta" in rv.lower() or "-" in rv):
    raise SystemExit(f"VERSION GATE FAILED: pre-release/beta tag {rv!r} refused for stable build (set ALLOW_PRERELEASE=1 to override)")

checks = [
    ("RELEASE_VERSION", rv, srv),
    ("RELEASE_FWREV", fw, sfw),
    ("KMD_DRIVERVER", kmd, skmd),
    ("PS5PWR_DRIVERVER", pwr, spwr),
    ("UMD_VERSION", umd, sumd),
    ("PS5WIFI_VER", wifi, swifi),
    ("PS5GBE_VER", gbe, sgbe),
    ("PS5BTX_VER", btx, sbtx),
]
for name, got, want in checks:
    if pver(got) < pver(want):
        raise SystemExit(f"VERSION GATE FAILED: {name}={got} is OLDER than required latest {want} (release-versions.sh)")
PYVER
}

# Helper: reject blacklisted (e.g. 1 GB UMA / stale v1.3) unsigned driver hashes
psw_check_kmd_not_blacklisted() {
  local sys_path="$1"
  [ -f "$sys_path" ] || { echo "KMD GATE FAILED: missing $sys_path" >&2; exit 1; }
  local tmp="/tmp/psw-kmd-gate-$$.sys"
  rm -f "$tmp"
  if osslsigncode remove-signature -in "$sys_path" -out "$tmp" >/dev/null 2>&1; then
    local sha
    sha="$(sha256sum "$tmp" | awk '{print $1}')"
    rm -f "$tmp"
  else
    rm -f "$tmp"
    local sha
    sha="$(sha256sum "$sys_path" | awk '{print $1}')"
  fi
  for bad in $BLACKLIST_KMD_SHA256; do
    if [ "$sha" = "$bad" ]; then
      echo "KMD GATE FAILED: $sys_path matches blacklisted build sha256=$sha (1 GB UMA experiment or legacy v1.3 build) — REFUSING TO SHIP!" >&2
      exit 1
    fi
  done
}
