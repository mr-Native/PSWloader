# PSWloader Release Notes Template & Style Guide

Every GitHub release on `mr-Native/PSWloader` (`beta` and `main`) follows this fixed structure and plain human style. Modeled after the calm, direct release notes of `VivaLaVent/ps5-bazzite-deck`, adapted for PSWloader on Windows 11.

Run the automated gate before publishing (also executed automatically by `v1.3/installer/verify-release.sh` whenever `RELEASE_NOTES.md` sits beside `PSWloader.elf` or `RELEASE_NOTES_FILE` is set):

```bash
python3 tools/check-release-notes.py path/to/RELEASE_NOTES.md --version v1.4.4-beta.2 --channel beta
```

---

## Fixed Section Order

Do not rename, reorder, or add extra `## ` headings, and do not use `### ` subheadings inside sections.

1. *(Optional top blockquote)* — Use only for an urgent pre-release notice or a short loader warning.
2. `## What's new` *(also accepted as `## PSWloader <version> - What's New`)*
3. `## Known issues`
4. `## What to test` *(mandatory on `beta`, optional on `main`)*
5. `## Install`
6. `## Update`
7. `## Problems`
8. `## Files`

---

## Writing Rules (No AI Slop)

- **Write like a human talking to a PS5 owner.** Short, direct sentences. Lead each bullet with what the user actually notices (e.g. "No more 'PS5 wasn't turned off properly' after Windows"), not internal file names or marketing adjectives.
- **Keep `What's new` flat and ordered by impact.** Biggest user-visible change first, smaller fixes next, internal cleanup last (internal cleanup can skip a bold lead). Do not use nested sub-bullets inside `What's new`.
- **Be honest about testing in `**Tried so far:**`.** Name the exact PS5 models, system software versions, displays, and drive types that were actually tested, and state plainly what has *not* been tried yet.
- **Give concrete recovery steps.** Explain how to revert `PSWloader.elf`, roll back an update (press `Esc` 3 times), or collect diagnostics before downgrading.
- **Keep formatting plain and clean.** Prefer simple plain sentences (`Topic: explanation.`) without excessive `**bold**` or `` `backtick` `` formatting.
- **No emojis.** None in headings, callouts, or bullets.
- **No hype or filler.** Avoid phrases like `revolutionary`, `game-changer`, `seamless`, `delighted`, `excited to announce`, `packed into`, `comprehensive`, `cutting-edge`, `next-generation`, `blazing fast`, `rock-solid`, `effortless`, `elevate`, `supercharge`, `streamlined`, `robust`, `what's new & fixed`, `key highlights`, `executive summary`.
- **No Markdown tables.** Put component versions on one plain `Versions:` line under `## Files`.
- **Diagnostics ID stays constant.** Never ask for a "fresh Diagnostics ID" or "new Diagnostics ID". Ask users to send a new Diagnostics upload if they already shared their ID, or to share their 16-character Diagnostics ID once if they have not.
- **Privacy.** Never mention private tester names. Only credit public contributors or GitHub handles/PRs (`(VMCpp, #163)`, `(Delta, #248)`).

---

## Template

```markdown
> Optional short notice (only when needed).

## What's new
Changes since <previous-version>. **PSWloader.elf is new in this version.**

- **Plain user-visible outcome** (author, #issue). One or two short sentences saying what changed and why it matters. If it needs the new `PSWloader.elf`, say so here.
- **Second user-visible change.** Plain factual detail without jargon where possible.
- Short sentence for internal cleanup that changes nothing visible.

**Tried so far:** State exactly which PS5 models (Fat, Slim, Pro), system software versions, displays, and storage setups ran this build, and what has not been tested yet.

**If the console doesn't go to rest, or Windows doesn't start any more:** Put the `PSWloader.elf` from [<previous-version>](https://github.com/mr-Native/PSWloader/releases/tag/<previous-version>) back in your Payload Manager and report your model, system software version, and Diagnostics ID. The Windows updater does not change `PSWloader.elf`.

**If something stopped working after this update:** Press `Esc` 3 times during an update to cancel and roll back, or see [docs/troubleshooting.md](https://github.com/mr-Native/PSWloader/blob/main/docs/troubleshooting.md). Send a Diagnostics upload from the affected start first if you can.

## Known issues
- **Short description of an open limitation** (#issue) and its current workaround, if any.

## What to test
Report your PS5 model, system software version, and Diagnostics ID (or run a new Diagnostics upload if you already shared your ID), including when everything works.

- **Main change to verify:** Concrete question about what should happen on real hardware and what to check if it doesn't.

## Install
A USB SSD or internal M.2 NVMe drive (64 GB or larger) and a Windows 11 ISO.

1. Download `pswloader-<version>-Install-Files.zip` and extract it onto your Windows install USB stick.
2. Start `PSWloader.elf` in your PS5 Payload Manager, wait for the solid orange light, then press the power button once.
3. Follow the installer screens on your display.

## Update
Update through **Dashboard -> Updates** (select **Pre-releases** for beta builds) or run `pswloader-<version>-Updater.zip`. The Windows updater does not replace `PSWloader.elf` in your PS5 Payload Manager; update it manually whenever *What's new* says `PSWloader.elf` is new.

## Problems
- Press `Esc` 3 times during an update to cancel and roll back to the previous version.
- Recovery steps are in [docs/troubleshooting.md](https://github.com/mr-Native/PSWloader/blob/main/docs/troubleshooting.md).
- Report issues in [Discord](https://discord.gg/ZjMVUx9AzB) or [GitHub Issues](https://github.com/mr-Native/PSWloader/issues) with your PS5 model, system software version, and 16-character Diagnostics ID (or run a new Diagnostics upload if you already shared your ID).

## Files
- `pswloader-<version>-Install-Files.zip` – full USB installer overlay (UEFI, drivers, setup, and Windows tools)
- `pswloader-<version>-Updater.zip` – in-place updater for existing installations
- `PSWloader.elf` – GameOS payload that stages the UEFI firmware and hands off via rest mode
- `PSWloader.elf.json` – Payload Manager metadata and SHA-256 checksum
- `SHA256SUMS.txt` – SHA-256 checksums for all release files

Versions: UEFI `<fwrev>`, `bc250kmd` `<kmd>`, UMD `<umd>`, `ps5pwr` `<pwr>`, `ps5nvmsi` `<nvmsi>`, `ps5m2flt` `<m2flt>`, `ps5wifi` `<wifi>`, `ps5gbe` `<gbe>`, `ps5btx` `<btx>`.
```
