#!/usr/bin/env python3
"""Validate PSWloader GitHub release notes against docs/release-notes-template.md.

Checks strict SemVer channel alignment, exact section ordering, human-style
anti-AI-slop rules, required loader/testing/rollback notes, exact asset names,
Diagnostics ID phrasing, and privacy rules. Zero external dependencies.
"""
import argparse
import pathlib
import re
import sys

STRICT_VER_RE = re.compile(r'^v(\d+)\.(\d+)\.(\d+)(?:-beta\.([1-9]\d*))?$')
HEADING_RE = re.compile(r'^(#{1,6})\s+(.+?)\s*$')
NESTED_BULLET_RE = re.compile(r'^[ \t]+(?:[-*]|\d+\.)\s+')
FLAT_BULLET_RE = re.compile(r'^-\s+\S')
TABLE_SEP_RE = re.compile(r'^\s*\|?(?:\s*:?-{3,}:?\s*\|)+\s*:?-{3,}:?\s*\|?\s*$')

BETA_SECTIONS = [
    "What's new",
    "Known issues",
    "What to test",
    "Install",
    "Update",
    "Problems",
    "Files",
]
MAIN_OPTIONAL = {"What to test", "Install", "Problems"}

# Pictographs, emoticons, dingbats, and common UI emoji symbols.
EMOJI_RE = re.compile(
    '['
    '\U0001F300-\U0001FAFF'
    '\U00002600-\U000027BF'
    '\U0000FE0F'
    ']'
)

BANNED_PHRASES = [
    "revolutionary",
    "game-changer",
    "game changer",
    "seamless",
    "seamlessly",
    "delighted",
    "excited to announce",
    "packed into",
    "comprehensive",
    "cutting-edge",
    "next-generation",
    "blazing fast",
    "rock-solid",
    "effortless",
    "effortlessly",
    "elevate",
    "supercharge",
    "streamlined",
    "robust",
    "what's new & fixed",
    "key highlights",
    "executive summary",
]

FORBIDDEN_DIAG_RE = re.compile(
    r'\b(?:fresh|new|neue|neuen|frische|frischen)\s+diagnostics\s+id\b',
    re.IGNORECASE,
)

PRIVATE_NAMES_RE = re.compile(r'\b(?:noel|nolla|nolla58)\b', re.IGNORECASE)


def parse_sections(text: str):
    """Return (headings_list, sections_dict, errors)."""
    errors = []
    headings = []
    sections = {}
    current = None
    buf = []
    in_fence = False

    for lineno, line in enumerate(text.splitlines(), 1):
        stripped = line.strip()
        if stripped.startswith('```'):
            in_fence = not in_fence
            if current is not None:
                buf.append((lineno, line))
            continue
        if in_fence:
            if current is not None:
                buf.append((lineno, line))
            continue

        m = HEADING_RE.match(line)
        if m:
            level = len(m.group(1))
            title = m.group(2).strip()
            if level == 2:
                if current is not None:
                    sections[current] = buf
                if not headings and re.match(r"^(?:PSWloader\s+v\S+\s*(?:[-–—]\s*)?)?What's\s+new$", title, re.IGNORECASE):
                    title = "What's new"
                current = title
                headings.append(title)
                buf = []
            elif level >= 3:
                errors.append(f"L{lineno}: subheading '{m.group(1)} {title}' is not allowed (keep sections flat)")
            elif level == 1:
                errors.append(f"L{lineno}: top-level '# {title}' is not allowed (GitHub Release title holds the version)")
            continue

        if current is not None:
            buf.append((lineno, line))

    if current is not None:
        sections[current] = buf
    return headings, sections, errors


def validate_notes(text: str, version: str, channel: str):
    errors = []

    mv = STRICT_VER_RE.match(version)
    if not mv:
        errors.append(f"version {version!r} does not match strict SemVer ^vX.Y.Z(-beta.N)?$")
        return errors
    is_beta_ver = mv.group(4) is not None
    if channel == "beta" and not is_beta_ver:
        errors.append(f"channel=beta requires -beta.N suffix, got {version!r}")
    if channel == "main" and is_beta_ver:
        errors.append(f"channel=main forbids -beta.N suffix, got {version!r}")

    headings, sections, parse_errs = parse_sections(text)
    errors.extend(parse_errs)

    if channel == "beta":
        expected = BETA_SECTIONS
        if headings != expected:
            errors.append(f"section order mismatch for beta: got {headings}, expected {expected}")
    else:
        required_main = [h for h in BETA_SECTIONS if h not in MAIN_OPTIONAL]
        filtered = [h for h in headings if h not in MAIN_OPTIONAL]
        expected_order = [h for h in BETA_SECTIONS if h in headings]
        if filtered != required_main or headings != expected_order:
            errors.append(
                f"section order mismatch for main: got {headings}, "
                f"expected required sections {required_main} in canonical order "
                f"(optional: {sorted(MAIN_OPTIONAL)})"
            )

    # Global anti-AI-slop, table, emoji, Diagnostics ID, and privacy checks
    in_fence = False
    for lineno, line in enumerate(text.splitlines(), 1):
        if line.strip().startswith('```'):
            in_fence = not in_fence
            continue
        if in_fence:
            continue
        em = EMOJI_RE.search(line)
        if em:
            errors.append(f"L{lineno}: emoji {em.group(0)!r} is not allowed")
        if TABLE_SEP_RE.match(line):
            errors.append(f"L{lineno}: Markdown table detected (use plain 'Versions:' line under ## Files)")
        low = line.lower()
        for phrase in BANNED_PHRASES:
            if re.search(r'\b' + re.escape(phrase) + r'\b', low):
                errors.append(f"L{lineno}: banned filler/hype phrase {phrase!r}")
        if FORBIDDEN_DIAG_RE.search(line):
            errors.append(f"L{lineno}: never ask for a fresh/new Diagnostics ID (ask for a new Diagnostics upload instead)")
        nm = PRIVATE_NAMES_RE.search(line)
        if nm:
            errors.append(f"L{lineno}: private tester name {nm.group(0)!r} is forbidden")

    # Section-specific checks: ## What's new
    wn = sections.get("What's new")
    if wn is not None:
        wn_text = "\n".join(line for _, line in wn)
        if not re.search(r'^Changes since v\d+\.\d+\.\d+(?:-beta\.\d+)?\b', wn_text, re.MULTILINE):
            errors.append("## What's new: missing opening line 'Changes since <previous-version>...'")
        if not (
            "PSWloader.elf is new in this version" in wn_text
            or "PSWloader.elf has not changed since" in wn_text
            or re.search(r'update\s+`?PSWloader\.elf`?', wn_text, re.IGNORECASE)
        ):
            errors.append(
                "## What's new: must state either 'PSWloader.elf is new in this version', "
                "'update PSWloader.elf', or 'PSWloader.elf has not changed since ...'"
            )
        flat_bullets = [line for _, line in wn if FLAT_BULLET_RE.match(line)]
        if not flat_bullets:
            errors.append("## What's new: must contain at least one flat bullet ('- ...')")
        for lineno, line in wn:
            if NESTED_BULLET_RE.match(line):
                errors.append(f"L{lineno}: nested bullet inside ## What's new is not allowed (keep it flat)")
        if not re.search(r'(?:\*\*)?Tried so far:(?:\*\*)?', wn_text):
            errors.append("## What's new: missing 'Tried so far:' paragraph")
        if not re.search(r'roll\s*back|previous|put the `?PSWloader\.elf`?', wn_text, re.IGNORECASE):
            errors.append("## What's new: missing rollback / fallback instructions")

    # Section-specific checks: ## Files
    fl = sections.get("Files")
    if fl is not None:
        fl_text = "\n".join(line for _, line in fl)
        required_assets = [
            f"pswloader-{version}-Install-Files.zip",
            f"pswloader-{version}-Updater.zip",
            "PSWloader.elf",
            "PSWloader.elf.json",
            "SHA256SUMS.txt",
        ]
        for asset in required_assets:
            if asset not in fl_text:
                errors.append(f"## Files: missing required asset reference '{asset}'")

    return errors


VALID_BETA_SAMPLE = """## What's new
Changes since v1.4.4-beta.1. **PSWloader.elf is new in this version.**

- **No more "PS5 wasn't turned off properly" after Windows** (Delta, #248). The loader unmounts GameOS's writable drives once GameOS freezes its own processes on the way into rest mode. Needs this version's `PSWloader.elf`.
- Small internal cleanup in the updater scripts.

**Tried so far:** Tested on one original PS5 with system software 13.60 over HDMI. Slim, Pro, and other system software versions have not been tried yet.

**If the console doesn't go to rest, or Windows doesn't start any more:** Put the `PSWloader.elf` from v1.4.4-beta.1 back in your Payload Manager and report your model, system software version, and Diagnostics ID.

**If something stopped working after this update:** Press `Esc` 3 times during an update to cancel and roll back.

## Known issues
- **VRR on some VERDE displays gives no signal** and stays off by default.

## What to test
Report your model, system software version, and Diagnostics ID (or run a new Diagnostics upload if you already shared your ID), also when everything works.

- **Clean return to GameOS:** After running Windows, does GameOS start without a warning or storage repair?

## Install
A USB SSD or internal M.2 NVMe drive (64 GB or larger) and a Windows 11 ISO.

1. Extract `pswloader-v1.4.4-beta.2-Install-Files.zip` onto your install USB stick.
2. Launch `PSWloader.elf` in Payload Manager, wait for the solid orange light, then press power once.
3. Follow the installer screens.

## Update
Use **Dashboard -> Updates** or run `pswloader-v1.4.4-beta.2-Updater.zip`. Replace `PSWloader.elf` in Payload Manager when *What's new* says it is new.

## Problems
- Press `Esc` 3 times during an update to cancel and roll back.
- See [docs/troubleshooting.md](https://github.com/mr-Native/PSWloader/blob/main/docs/troubleshooting.md).
- Report in [Discord](https://discord.gg/ZjMVUx9AzB) with your model, system software version, and Diagnostics ID.

## Files
- `pswloader-v1.4.4-beta.2-Install-Files.zip` – USB installer overlay
- `pswloader-v1.4.4-beta.2-Updater.zip` – in-place updater
- `PSWloader.elf` – GameOS payload
- `PSWloader.elf.json` – Payload Manager metadata
- `SHA256SUMS.txt` – SHA-256 checksums

Versions: UEFI `r6.2.80`, `bc250kmd` `40.7.216.1361`, UMD `40.7.216.122`.
"""


def run_self_test():
    errs = validate_notes(VALID_BETA_SAMPLE, "v1.4.4-beta.2", "beta")
    if errs:
        print("SELF-TEST FAIL (valid beta rejected):", errs, file=sys.stderr)
        return 1

    valid_main = (
        VALID_BETA_SAMPLE
        .replace("v1.4.4-beta.2", "v1.4.4")
        .replace("## What to test\nReport your model, system software version, and Diagnostics ID (or run a new Diagnostics upload if you already shared your ID), also when everything works.\n\n- **Clean return to GameOS:** After running Windows, does GameOS start without a warning or storage repair?\n\n", "")
    )
    errs_m = validate_notes(valid_main, "v1.4.4", "main")
    if errs_m:
        print("SELF-TEST FAIL (valid main rejected):", errs_m, file=sys.stderr)
        return 1

    valid_plain = """## PSWloader v1.4.4 - What's New

Note: Please also update PSWloader.elf in your PS5 Payload Manager for this release.

Changes since v1.4.22:

- Cleaner return to GameOS: unmounts drives cleanly before rest mode. Needs the new PSWloader.elf.

Tried so far: Tested on one original PS5. Slim and Pro have not been tried yet.

If the console doesn't go to rest, put the PSWloader.elf from v1.4.22 back in your Payload Manager.

## Known issues
- None worth calling out.

## Install
1. Extract pswloader-v1.4.4-Install-Files.zip onto your USB stick.

## Update
Run pswloader-v1.4.4-Updater.zip.

## Problems
- Press Esc 3 times to roll back.

## Files
- pswloader-v1.4.4-Install-Files.zip
- pswloader-v1.4.4-Updater.zip
- PSWloader.elf
- PSWloader.elf.json
- SHA256SUMS.txt

Versions: UEFI r6.2.81, bc250kmd 40.7.216.1361.
"""
    errs_p = validate_notes(valid_plain, "v1.4.4", "main")
    if errs_p:
        print("SELF-TEST FAIL (valid plain rejected):", errs_p, file=sys.stderr)
        return 1

    bad_cases = [
        ("wrong order", VALID_BETA_SAMPLE.replace("## Install\n", "## Tmp\n").replace("## Known issues\n", "## Install\n").replace("## Tmp\n", "## Known issues\n"), "beta", "v1.4.4-beta.2", "section order mismatch"),
        ("subheading ###", VALID_BETA_SAMPLE.replace("## Known issues", "## Known issues\n### Extra"), "beta", "v1.4.4-beta.2", "subheading"),
        ("emoji", VALID_BETA_SAMPLE.replace("Small internal", "🚀 Small internal"), "beta", "v1.4.4-beta.2", "emoji"),
        ("buzzword", VALID_BETA_SAMPLE.replace("Small internal", "Seamless internal"), "beta", "v1.4.4-beta.2", "banned filler/hype"),
        ("table", VALID_BETA_SAMPLE + "\n| Component | Version |\n| --- | --- |\n| KMD | 1 |\n", "beta", "v1.4.4-beta.2", "table"),
        ("nested bullet", VALID_BETA_SAMPLE.replace("Small internal cleanup in the updater scripts.", "Parent item.\n  - Nested child."), "beta", "v1.4.4-beta.2", "nested bullet"),
        ("missing tried so far", VALID_BETA_SAMPLE.replace("**Tried so far:**", "**Notes:**"), "beta", "v1.4.4-beta.2", "Tried so far"),
        ("missing asset", VALID_BETA_SAMPLE.replace("SHA256SUMS.txt", "checksums.txt"), "beta", "v1.4.4-beta.2", "SHA256SUMS.txt"),
        ("fresh diagnostics id", VALID_BETA_SAMPLE.replace("Diagnostics ID", "fresh Diagnostics ID"), "beta", "v1.4.4-beta.2", "fresh/new Diagnostics ID"),
        ("private name", VALID_BETA_SAMPLE.replace("Delta, #248", "noel, #248"), "beta", "v1.4.4-beta.2", "private tester name"),
    ]
    for label, sample, ch, ver, want_substr in bad_cases:
        ce = validate_notes(sample, ver, ch)
        if not any(want_substr in e for e in ce):
            print(f"SELF-TEST FAIL ({label}): expected {want_substr!r} in {ce}", file=sys.stderr)
            return 1
    print(f"SELF-TEST OK (3 valid + {len(bad_cases)} invalid cases verified)")
    return 0


def main():
    ap = argparse.ArgumentParser(description=__doc__)
    ap.add_argument("notes", nargs="?", help="Path to release notes markdown file")
    ap.add_argument("--version", help="Release tag, e.g. v1.4.4-beta.2 or v1.4.4")
    ap.add_argument("--channel", choices=("main", "beta"), help="Release channel (auto-detected from --version if omitted)")
    ap.add_argument("--self-test", action="store_true", help="Run built-in validator tests")
    args = ap.parse_args()

    if args.self_test:
        return run_self_test()

    if not args.notes or not args.version:
        ap.error("notes path and --version are required (unless using --self-test)")
    channel = args.channel or ("beta" if "-beta." in args.version else "main")
    p = pathlib.Path(args.notes)
    if not p.is_file():
        print(f"MISSING release notes file: {p}", file=sys.stderr)
        return 1
    text = p.read_text(encoding="utf-8")
    errors = validate_notes(text, args.version, channel)
    if errors:
        print(f"RELEASE NOTES FAILED ({p}, {args.version}, channel={channel}):", file=sys.stderr)
        for e in errors:
            print(f"  - {e}", file=sys.stderr)
        return 1
    print(f"RELEASE NOTES OK ({p}, {args.version}, channel={channel})")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
