# ps5-thermal-manager.ps1 v1.19.4 - heat and clock management for PS5 native Windows (description below the changelog).
# Changelog:
#   v1.19.4: silicon-verified adaptive CPU/GPU controller after ps5probe.sys + 5-workload A/B benchmarks (FW 0x004a1400).
#     (1) Adaptive CpuBridgePause in oc (no per-game list; opt-in -PauseBridgeOnGpu keeps legacy 880/620 pause):
#         * Default balanced/CPU state (p0): CpuBridgePause=0, SmuTempLimitC=90 C, PROCTHROTTLEMIN=100, BridgeGpuMinMhz=$MaxMhz
#           under active load (5% / 500 MHz after 30 s idle). Measured gains: CS2 +3.8..+12.7% avg / +14.0% 1%-low / +26.3%
#           0.1%-low at -37 W / -4.8 C / -13.7% fan; Time Spy CPU 21.55 vs 21.46 FPS; combo burn +8.8% GFLOP/s / +7.7% dps.
#         * Pure GPU-bound state (p1): enters after 6 saturated ticks (~12 s, no idle carry-over) of gfx_busy >= 880
#           with rolling avg cpu_total < 28% (non-VR); sets CpuBridgePause=1 and caps SmuTempLimitC at 85 C (prevents
#           314 W / 90.2 C / 50.6% fan spikes). Measured gains vs p0: Time Spy GT1 60.84 vs 58.80 (+3.5%, 1%-low 51.16),
#           GT2 49.41..51.16 vs 47.84 (+3.3..+6.9%), GTA V Enhanced 83.69 vs 82.23 (+1.8%). Exits on 4 ticks gfx_busy < 700
#           OR cpu_total >= 40% (no flapping).
#     (2) Verified Q3 0x8B/0x8C SMU Tmax via ps5pwr -SetTempLimits (efficiency 78 C, standard 85 C, oc 90 C;
#         registry override Parameters\SmuTempLimitC clamped 70..92 C). Auto-reverts to 85/85 C at Tctl >= GuardC-3 and on stop.
#   v1.19.3: 1%-low frametime optimization after 5-min PresentMon spike correlation on CS2 & GTA V Enhanced.
#     (1) PswMemGuard: stop calling synchronous NtSetSystemInformation(80, MemoryFlushModifiedList / PurgeLowPriorityStandbyList)
#         and working-set trimming on Steam/shell/launcher processes at game launch or every 60 s mid-game (eliminated
#         787.8 + 716.8 ms CS2 freeze at memguard_game_start and 1027 MB GTA V launch eviction). Only trim on true desktop
#         idle (300 s cooldown, 80 permille active gate with 30 s hold); mid-game trim only on true OOM (<640 MB free,
#         no standby/modified flush, 180 s cooldown).
#     (2) CpuBridgePause hysteresis: require 3 ticks >=88% GPU busy to pause and 8 ticks <62% (>=30 s hold) to resume
#         (eliminates mid-match SMU boost-window flapping during balanced CPU+GPU games).
#   v1.19.1: Lab A/B refinement after Geekbench 7 CPU/GPU tests. Restore EPP=0 and CPMINCORES=100 in Performance (oc)
#     to eliminate Single-Core/submit clock dips (2143/1489 MHz) while keeping 84 W / 49 C desktop idle via GPU 500 MHz.
#     Refine gpu_dpm wake/hold: instant wake at >=12% busy (above 0.2-3.6% desktop glass idle, never misses a GPU subtest),
#     idle return after 36 s <5% busy (prevents mid-benchmark drop to 498 MHz) or 6 s during pure CPU load (>=50%).
#     Fix false driver_mismatch warning when loaded ps5pwr hash is newer than $Ps5PwrKnown table.
#   v1.19.0: overnight Lab optimization pass. (1) Run at Normal priority (was BelowNormal) and replace blocking 60 s
#     Get-CimInstance PerfFormattedData with PerformanceCounter so the 2 s thermal/DPM loop never stalls for minutes under
#     heavy CPU/game load; log loop_stall if any iteration exceeds 4 s. (2) gpu_dpm: wake immediately at >=25% GPU busy
#     (or 2 ticks >=14%) instead of a single 8% desktop/glass blip (eliminates 185 W / 78 C idle lock), and return to
#     IdleMhz after 16 s <6% busy (or 6 s during pure CPU load). (3) Performance (oc) idle efficiency: IdleMhz=500,
#     EPP=15, CPMINCORES=25, ASPM=1 (full boost on load, cooler idle). (4) CpuBridgePause hysteresis: require 2 ticks
#     >=85% busy to pause (stops 40-50% flapping), resume <72% (or immediately on pure CPU load). (5) PswMemGuard: never
#     trim dwm, remove blocking GC.WaitForPendingFinalizers(), skip background trims at >=75% CPU load.
#   v1.13.0: Windows power settings control the CPU clock again. (1) The "Maximum processor state" of the active plan stays the
#     user's: the manager no longer sets it to the preset value at every start and to 100 % at stop - it writes
#     min(user value, thermal step) and gives the user's value back (a value the user sets later is taken over within 10 s;
#     kept in HKLM\SOFTWARE\PSWloader UserCpuMaxPercent / PlanCpuWritten). (2) The Windows power mode sets the CPU ceiling of
#     the clock bridge (ps5pwr 1.22+): Best power efficiency -> at most 2400 MHz, Energy saver -> at most 1600 MHz, Balanced /
#     Best performance -> the preset (event cpu_power_mode).
#   v1.12.1: PS5 Pro: -OcMaxMhz and the OC force path were capped at the Fat/Slim clock 2230 - Performance ran the Pro GPU
#     at 2230 instead of 2350; now capped at the stock clock of the console.
#   v1.12.0: CPU clock bridge (power plans work, the CPU clocks down when idle): with ps5pwr 1.22+ (caps 0x10000) the driver
#     turns the Windows P-state requests into the SMU window ceiling, so the power plan really sets the CPU clock (e.g. max
#     80 % -> 2548 MHz, 50 % -> 1590 MHz, idle down to 800). The manager then never opens or closes the window itself: it
#     hands the preset limits to the driver (Parameters BridgeCpuMaxMhz = BridgeCpuMhz of the preset, Efficiency 2400 /
#     Performance 3500 = boost; BridgeGpuMaxMhz = MaxMhz), sets the minimum processor state to 5 % (it was 100 %, the CPU
#     never left P0), and in Performance closes the window while the GPU is the limit (CpuBridgePause, same 90 / 75 % rule
#     as the auto window). The thermal CPU step (PROCTHROTTLEMAX) now acts on the real clock too. A preset change applies
#     live (the driver re-reads within 1 s).
#   v1.11.1: PS5 Pro not capped by base-PS5 values: the boost window of PS5 Linux is fixed at GPU 2230 / CPU 3500 - on a Pro
#     (Viola, GPU max 2350) the window is opened with the ceiling GPU 2350 / CPU 3500 (ps5pwr -BoostWindow, caps 0x400); if
#     its SMU refuses that, the auto window stays off on that console (event auto_window_pro_refused) so the GPU keeps its
#     2350 MHz. Not measured on a Pro yet.
#   v1.11.0: two profiles - Performance (maximum clocks the CPU and GPU give, quietest fans, default) and Efficiency (reduced
#     clocks, minimum when idle, saves power); Balanced is gone: 'standard' is read and written as Performance ('oc'), the
#     default without a settings file is Performance; Performance takes the GPU to 1000 MHz when idle (max again within one
#     poll of load, keeps the console cool and the fan quiet); both profiles seed the silent fan curve (ps5pwr FanPreset 0)
#     and an existing Balanced/Performance fan curve is moved to silent once (marker FanQuietV13; Custom stays).
#     Efficiency: GPU max 1600 / idle 500 MHz, CPU limited (PROCTHROTTLEMAX), no window.
#   v1.10.0: presets tuned. A fixed GFXCLK request keeps the GPU at that clock even idle - console 177 W at 2230, 90 W at
#     1000, 84 W at 500; the open boost window holds the GPU at >= 2000 (178 W idle). In the window BAPM GFX weights at 85 %
#     lift the GPU from ~2094 to ~2148 MHz (GPU+CPU load 2052 -> 2119). The SMU never gives both maxima at once, so each
#     preset puts the bottleneck at its maximum:
#       Performance (oc): GPU always requested at max, boost window open unless the GPU is saturated, BAPM GFX 85 % (base PS5)
#       Balanced (standard): GPU 1000 MHz while idle (back to max at >= 25 % busy at once), window only with CPU load >= 15 %
#       Efficiency: GPU max 1800 / idle 500 MHz, no window
#     The load decisions use the KMD busy value every poll (2 s) instead of every 5 s. Events gpu_dpm, auto_window_on/off
#     with reason. Preset keys IdleMhz, WinMode (off|cpu|always), BapmPct.
#   v1.9.0: automatic SMU boost window in standard and power: with ps5pwr 1.21+ (caps 0x8000 = HWCR.CpbDis cleared at start)
#     the window lets the CPU boost above P0 = 3200 MHz, but the SMU then also holds the GPU lower (APERF/MPERF + KMD clock:
#     no window CPU 3192, GPU 2219 even under full CPU load; window CPU 3375..3489, GPU 2054..2094; per-draw CPU submit 8 %
#     faster with the window, a GPU-bound frame 6 % slower). So the window follows the load: open while the GPU is not the
#     limit, closed (and the GPU clock requested again, UniversalModeExit drops it to ~2000) after two KMD samples in a row
#     at >= 90 % GPU busy, open again after two below 75 %; at least 15 s between two switches. Events auto_window_on /
#     auto_window_off. -NoAutoWindow switches it off.
#   v1.8.1: the log can never stop the manager: every row goes through Write-LogRow (append with shared access, 3 tries,
#     else the row is dropped). A failed Add-Content - another program reading or copying thermal-manager.jsonl in that
#     moment - ended the whole script (ErrorActionPreference Stop: exit 1, no thermal and GPU clock control until the next
#     sign-in). The PSWloader Dashboard reads this log every second.
#   v1.8.1: fix post-BapmInit GPU clock stuck at 2000 MHz: BapmInit resets SMU gfxclk to 2000 MHz after $gpuSet=2225 had
#     already been cached, and Floor(2230/25)*25=2225 meant the controller never restored 2230 MHz; now refreshes $gpuSet
#     from BapmInit readback, restores $MaxMhz immediately, and allows $want=$MaxMhz.
#   v1.8.0: with ps5pwr 1.17+ (caps 0x2000) the driver runs the PS5 Linux fan curve: no fan target writes here any more
#     (event fan_driver_curve), fan_status telemetry stays.
#   v1.7.0: real OC through ps5pwr 1.14.0 (caps 0x200), clock regulator, no curve: in oc, REG_DWORDs under
#     HKLM\SYSTEM\CurrentControlSet\Services\ps5pwr\Parameters decide (all 0 = plain oc): OcGfxMhz (ForceGfxFreq
#     2231..2600, 0 = off), OcGfxMv (ForceGfxVid 700..1129 mV before the clock, 0 = no voltage), OcCpuBoostMhz
#     (SetMaxCpuBoostClk 3200..4000, 0 = off), OcCpuVidScale (signed, -50..-1, 0 = off). Applied once per Windows boot
#     (marker oc-boot.txt, deleted when taken back); while forced the RequestGfxclk regulator rests. Thermal: Tctl >= TargetC
#     -> forced clock -25 MHz per poll down to 2230, below that Unforce (the normal regulator takes over); Tctl <= TargetC-4
#     -> +25 MHz per 10 s back up to OcGfxMhz; Tctl >= GuardC-3 -> Unforce + CpuOcReset at once, no OC for the rest of this
#     run. TM stop and a preset change away from oc: Unforce + CpuOcReset. Events oc_force / oc_back / oc_up / oc_unforce /
#     oc_skip / oc_plan.
#   v1.6.15: boost window HOLD no longer automatic in oc, opt-in -Hold (-NoHold still accepted): with HOLD the SMU ignores
#     the GPU floor and splits one fixed budget (GPU avg ~2049 MHz, lower than without a window); RequestGfxclk 2300 is
#     refused (resp 0xFF). oc = standard clocks, only the higher temperature limits 86/66/92.
#   v1.6.14: with ps5pwr v1.12.1+ BAPM and HOLD come from the capabilities of the LOADED driver (VERSION IOCTL caps 0x40 /
#     0x80), not from the file hash - a copied file can keep its old time stamp, so HOLD reached a still loaded v1.10.3
#     (error 87); event driver_mismatch when file and loaded differ; hash C33FEE0A = 1.12.1; boost presets computed after
#     the capability check.
#   v1.6.13: OC package: with ps5pwr v1.12.0 (image 4816F4A9) the oc preset opens the SMU boost window HOLD (-BoostEnterHold:
#     GPU 2230 held, CPU up to 3500) by itself, ONCE per Windows boot (marker boost-boot.txt; a TM restart in the same boot
#     does not send it again); -NoHold opts out, -OcBoost/-BoostWindow keep their old meaning; BAPM init also with v1.12.0;
#     settings file header '# PSWloader settings v1' (firmware r5.24).
#   v1.6.12: settings key diag also accepts 'full' (firmware r5.20.6: system check with the ICC fan/temperature reads).
#   v1.6.11: -BoostExit (= UniversalModeExit 0x23, the same message that caps the GPU at ~2000) only if THIS boot really
#     opened the window: marker boost-boot.txt (LastBootUpTime) written on a successful BoostEnter, deleted after BoostExit.
#     Before, -SetPreset/-SetSetting to standard/efficiency sent 0x23 although the window is off by default. The window
#     decision uses the preset's BAPM plan, not the bapm_skip result, so -BoostWindow still opens it on a TM restart in the
#     same boot.
#   v1.6.10: -BapmInit only ONCE per Windows boot (marker bapm-boot.txt next to the log = LastBootUpTime of the successful
#     init). Every init starts with UniversalModeExit; a second init in the same boot (TM restart, preset change) left the
#     GPU at ~2000 MHz although 2225 was requested.
#   v1.6.9: settings keys refresh=native|max (r5.16) and diag=off|once (r5.20.1, ps5-settings.h v1.3) are kept when the file
#     is rewritten; before, a preset change dropped refresh=max. Lines with keys this script does not know are passed
#     through unchanged (before the crc32 line), so future firmware keys survive too.
#   v1.6.8: SMU boost window off by default, -BoostWindow opts in; -NoBoostWindow stays accepted (BAPM + window: GPU avg
#     ~2049 MHz; BAPM without window: GPU avg ~2216 MHz).
#   v1.6.7: proportional fan on raw Tctl every poll: EMC target = preset - 1.5 * (Tctl - (TargetC-12)), floor 55 C; down at
#     once, up 1 C per 6 s. v1.6.6 reacted too late (Tctl 70 -> 97 C in 5 s).
#   v1.6.6: closed-loop fan on Tctl: the EMC target moves between 55 C and the quiet preset value - down 3 C per 6 s while
#     Tctl >= TargetC-6, up 1 C per 6 s while Tctl <= TargetC-14 (the EMC regulates on its SoC sensor, which can read 70 C
#     with 22-40 % duty while Tctl is at 91 C).
#   v1.6.5: -NoBoostWindow (BAPM init yes, SMU boost window no); every -GfxMeasuredSeconds (5) one 'gfx_measured' row with
#     the KMD's real GPU clock (GRBM counters: GfxClkMeasuredMHz, GfxClkSetPointMHz, GfxBusyPermille from the active state
#     generation's Ps5Modes key; read-only).
#   v1.6.4: fan targets 72/70/66 C (eff/standard/oc): with 76/76/78 the thermal guard tripped at Tctl 92.5 C - the EMC fan
#     servo reacts too late for combined CPU+GPU load; oc cools hardest for its clocks.
#   v1.6.3: with ps5pwr v1.10.3 (BAPM init as PS5 Linux mp1_init): in standard and oc the start runs -BapmInit once and then
#     opens the SMU boost window (UniversalModeEntry, CPU 3200..3500 / GPU 2000..2230 MHz, the GameOS range); -NoBapm
#     switches both off; efficiency unchanged. Undo of the BAPM weights = restart.
#   v1.6.2: fan targets 76/76/78 C, gpu 80/83/86, guard 88/90/92 (Tctl spikes to 98 C at fan target 80 were too close to
#     the limit); knows ps5pwr v1.10.2 release C5D351EF.
#   v1.6.1: fan targets raised: at 72 C the SoC (77-85 C under full GPU load) never reached the target and the fan ran at
#     100 %; now eff fan 79 / gpu 82 / guard 88, standard 80 / 85 / 91, oc 80 / 88 / 93.
#   v1.6.0: temperature-led fan: the EMC fan servo target now sits BELOW the GPU throttle target and the guard per preset
#     (fan quiet until ~70 C instead of full speed above 50/60 C under load), Default = GameOS GPU clock 2230 MHz:
#     efficiency 1800 MHz fan 70 / gpu 76 / guard 84; standard 2230 fan 72 / gpu 80 / guard 88; oc 2230+ fan 74 / gpu 84 /
#     guard 90.
#   v1.5.1: hash table + 2424E686 = 1.10.2 (release, no VERSION IOCTL) and C4F91EFC = 1.11.2; hash_matches compared as
#     [version] (1.10 == 1.10.0).
#   v1.5.0: capabilities from the LOADED driver via IOCTL_PS5PWR_VERSION 0x80026428 (ps5pwr v1.11.1+:
#     {size,major,minor,patch,caps}): boost = caps&0x08, fan min 50 = caps&0x10, fan_status poll only with caps&0x20; older
#     drivers (ERROR_INVALID_FUNCTION) or no handle -> hash table as before; hash stays a cross-check. Hash table +
#     55B42814 = 1.11.1.
#   v1.4.3: ps5pwr v1.11 known (image 73F87F16, hotplug H2; same CLI, same path v1.10).
#   v1.4.2: ps5pwr v1.10.1 known (image 58C96659, hotplug fix; same CLI, same path v1.10).
#   v1.4.1: ps5pwr v1.10 known (image 12133625, power button; same CLI/IOCTLs as v1.9), driver path v1.10 > v1.9 > v1.8.2 >
#     v1.7 > v1.6.
#   v1.4.0: ps5pwr v1.9 (image 70C1D6EA, boost + fan 50..100 like v1.8.2; driver path v1.9 > v1.8.2 > v1.7 > v1.6) and fan
#     telemetry: every FanPollSeconds (5) ps5pwr -Fan -> event fan_status {duty_percent, zone0_mainsoc, zone1..3,
#     sensor18}; no RPM exists. Older drivers: logged once, off.
#   v1.3.9: settings key pstates=0|1 (r5.12 / ps5-settings.h v1.1: line written only when 1, so older files stay
#     byte-identical).
#   v1.3.8: loaded-driver detection by the SHA256 of the ps5pwr image in the service ImagePath (known: d7107a77 = v1.8.2)
#     and "file not newer than the last boot" (staged != loaded); GFXCLK op 4 is NOT used (GetGfxFrequency 0x37 is absent
#     on the base PS5, resp 0xFE). A BoostEnter answer resp 1 also proves v1.8+. New -OcMaxMhz (overrides MaxMhz only in
#     the oc preset, 500..2230). -OcBoost sends BoostEnter at every start in the oc preset (the SMU forgets it on reboot).
#   v1.3.7: ps5pwr v1.8.2: driver C:\BC250\drivers\ps5pwr\v1.8.2 (fallback v1.7, v1.6); fan target range follows the loaded
#     driver (v1.3.8: image hash, not op 4); oc fan 50; optional -OcBoost: -BoostEnter at start in the oc preset,
#     -BoostExit when -SetPreset/-SetSetting leaves oc and in finally. Default off. MaxMhz oc stays 2100.
#   v1.3.6: -SetPreset / -SetSetting preset=... also writes the guard limit of the new preset to -GuardFile at once (guard
#     v18 re-reads it on change).
#   v1.3.5: oc MaxMhz 2100 instead of 2225 (without the UniversalModeEntry the SMU caps at ~2075, 2225 only moves the
#     operating point).
#   v1.3.4: control on the median of the last 3 Tctl samples (one spike 64.5 -> 72.8 -> 63.8 C no longer cuts the clock)
#     and a temperature deadband of +-TempDeadbandC (default 1.0) around TargetC (without it the clock chattered
#     +-25..50 MHz every 2 s at 66-69 C). Samples log raw + filtered. History cleared after a sensor error, mean of 2
#     during warm-up.
#   v1.3.3: -SetSetting key=value for every PS5UEFI.CFG key (preset efficiency|standard|oc, lang en|de, fastboot 0|1,
#     bootorder internal|usb; whitelist only, same atomic write).
#   v1.3.2: r5.7 settings file \PS5UEFI.CFG (ps5-settings.h v1: text + crc32 IEEE over every byte before the crc32 line).
#     Read order: PS5UEFI.CFG > .NEW > .BAK (each only with valid crc) > legacy PS5POWER.CFG > UEFI variable > standard.
#     New: -SetPreset efficiency|standard|oc writes PS5UEFI.CFG exactly like the firmware (keeps lang/fastboot/bootorder;
#     NEW -> read back + parse -> CFG renamed to BAK -> NEW renamed to CFG) and exits without starting the controller.
#   v1.3.1: fan target clamped to ps5pwr's 60..100 C, oc fan 55 -> 60 (ps5pwr rejected 55 -> endless fan_retry, readback).
#   v1.3: power presets efficiency|standard|oc (OC-Mode; 'power' = alias of oc): read at start from \PS5POWER.CFG on the
#     boot ESP (read-only, via the volume path, no drive letter) or else the UEFI variable Ps5PowerPreset
#     {5efc5ae0-b753-4f7a-a662-e34d15a6d8e5} (UINT32 0/1/2), default standard; -Preset overrides both. The preset only fills
#     parameters that were NOT given explicitly (old calls keep working). New: CPU cap (PROCTHROTTLEMAX ceiling) + boost
#     (PERFBOOSTMODE), guard limit written to C:\ps5-work\thermal-guard-limit.txt for thermal-supervisor.ps1 v1.1, rule
#     guard >= max(TargetC+4, CpuHighC). Original boost/CPU restored in finally.
#   v1.2: start <= 2000 MHz like PS5 Linux, CPU back to 100 % in finally, one fan attempt per round instead of a blocking
#     retry loop.
# Heat management for PS5 native Windows. Runs as SYSTEM via scheduled task at STARTUP (+5 s) and LOGON:
# waits briefly for ps5pwr thermal readiness (and PS5 Pro Viola firmware) before touching GPU clocks.
#  1. fan: sets the MainSoC fan target (default 60 C) through ps5pwr and verifies the readback; again every 10 min
#  2. GPU: with ps5pwr v1.7 (-GfxClk) an integral controller like PS5 Linux gpufreq.c: every poll the clock limit
#     moves by GainMhzPerC per degree off TargetC, clamped to MinMhz..MaxMhz; a request is sent only when it moves
#     by DeadbandMhz or more. Without v1.7 this stage is skipped (logged once).
#  3. CPU: only if Tctl still reaches CpuHighC, the maximum processor state (power plan, AC+DC) steps down by 10 %
#     to CpuMinPercent; below CpuLowC it steps back up.
# No process is killed. Log: C:\ps5-work\thermal-manager.jsonl (changes + one sample per minute).
# Revert: Unregister-ScheduledTask PS5-ThermalManager; ps5pwr.ps1 -SetGfxClk 2230;
#         powercfg /setacvalueindex scheme_current sub_processor PROCTHROTTLEMAX 100 (and /setdcvalueindex)
param([int]$FanTargetC = 60, [int]$TargetC = 83, [int]$MinMhz = 1000, [int]$MaxMhz = 2000, [int]$GainMhzPerC = 25,
      [int]$DeadbandMhz = 25, [int]$CpuHighC = 88, [int]$CpuLowC = 78, [int]$CpuMinPercent = 70, [int]$PollSeconds = 2,
      [string]$Driver = 'C:\BC250\drivers\ps5pwr\v1.10\ps5pwr.ps1', [switch]$OcBoost, [switch]$Hold, [switch]$NoHold, [switch]$NoBapm, [switch]$NoBoostWindow, [switch]$BoostWindow, [switch]$NoAutoWindow, [int]$GfxMeasuredSeconds = 5, [int]$FanPollSeconds = 5, [int]$OcMaxMhz = 0, [string]$Log = 'C:\ps5-work\thermal-manager.jsonl',
      [ValidateSet('', 'efficiency', 'standard', 'oc', 'power')][string]$Preset = '', [int]$CpuMaxPercent = 100,
      [ValidateRange(-1, 4)][int]$CpuBoost = -1, [int]$GuardC = 0, [string]$GuardFile = 'C:\ps5-work\thermal-guard-limit.txt',
      [ValidateSet('', 'efficiency', 'standard', 'oc')][string]$SetPreset = '', [string[]]$SetSetting = @(), [double]$TempDeadbandC = 1.0,
      [int]$SmuTempLimitC = 0, [switch]$PauseBridgeOnGpu)
$ErrorActionPreference = 'Stop'
function Get-Crc32([byte[]]$Bytes, [int]$Count) {   # CRC-32 IEEE 802.3 (zlib / gBS->CalculateCrc32)
  if (-not $script:CrcTable) { $script:CrcTable = [uint32[]]::new(256)
    for ($i = 0; $i -lt 256; $i++) { $c = [uint32]$i; for ($k = 0; $k -lt 8; $k++) { if ($c -band 1) { $c = [uint32]([uint32]3988292384 -bxor ($c -shr 1)) } else { $c = [uint32]($c -shr 1) } }; $script:CrcTable[$i] = $c } }
  $crc = [uint32]::MaxValue
  for ($i = 0; $i -lt $Count; $i++) { $crc = [uint32]($script:CrcTable[[int](($crc -bxor [uint32]$Bytes[$i]) -band [uint32]255)] -bxor ($crc -shr 8)) }
  return [uint32]($crc -bxor [uint32]::MaxValue)
}
function ConvertFrom-Ps5Settings([byte[]]$b) {   # mirrors ps5_settings_parse(): $null unless the crc32 line matches
  $r = [ordered]@{ preset = 'standard'; lang = 'en'; fastboot = '0'; bootorder = 'internal'; pstates = ''; refresh = 'native'; diag = ''; vram = ''; fantarget = ''; fanmin = ''; extra = @() }   # v1.10.0: pstates '' = absent (firmware default, 1 since v1.3)
  $known = 'preset', 'lang', 'fastboot', 'bootorder', 'pstates', 'refresh', 'diag', 'vram', 'fantarget', 'fanmin'
  $i = 0; $n = $b.Length
  while ($i -lt $n) {
    $start = $i; while ($i -lt $n -and $b[$i] -ne 10) { $i++ }; $end = $i; if ($i -lt $n) { $i++ }
    if ($end -gt $start -and $b[$end - 1] -eq 13) { $end-- }
    $line = [Text.Encoding]::ASCII.GetString($b, $start, $end - $start)
    $eq = $line.IndexOf('='); if ($eq -lt 0 -or $line.StartsWith('#')) { continue }
    $k = $line.Substring(0, $eq); $v = $line.Substring($eq + 1).TrimEnd(' ', "`t")
    if ($k -ceq 'crc32') { if ($v -match '^[0-9A-Fa-f]{8}$' -and [Convert]::ToUInt32($v, 16) -eq (Get-Crc32 $b $start)) { return $r } else { return $null } }
    if ($k -ceq 'preset' -and $v -cin 'efficiency', 'standard', 'oc') { $r.preset = $v }
    elseif ($k -ceq 'lang' -and $v -cin 'en', 'de') { $r.lang = $v }
    elseif ($k -ceq 'fastboot' -and $v -cin '0', '1') { $r.fastboot = $v }
    elseif ($k -ceq 'bootorder' -and $v -cin 'internal', 'usb') { $r.bootorder = $v }
    elseif ($k -ceq 'pstates' -and $v -cin '0', '1') { $r.pstates = $v }
    elseif ($k -ceq 'refresh' -and $v -cin 'native', 'max') { $r.refresh = $v }
    elseif ($k -ceq 'diag' -and $v -cin 'once', 'off', 'full') { $r.diag = $v }
    elseif ($k -ceq 'vram' -and $v -match '^\d{1,5}$' -and ([int]$v -eq 0 -or ([int]$v -ge 1024 -and [int]$v -le 8192 -and ([int]$v % 512) -eq 0))) { $r.vram = if ([int]$v -eq 0) { '' } else { $v } }
    elseif ($k -ceq 'fantarget' -and $v -match '^\d{1,2}$' -and ([int]$v -eq 0 -or ([int]$v -ge 50 -and [int]$v -le 85))) { $r.fantarget = if ([int]$v -eq 0) { '' } else { $v } }
    elseif ($k -ceq 'fanmin' -and $v -match '^\d{1,2}$' -and ([int]$v -eq 0 -or ([int]$v -ge 10 -and [int]$v -le 60))) { $r.fanmin = if ([int]$v -eq 0) { '' } else { $v } }
    elseif ($k -cnotin $known) { $r.extra += $line }   # unknown key: kept verbatim
  }
  return $null
}
function ConvertTo-Ps5Settings($s) {   # mirrors ps5_settings_format(): CRLF, upper-case hex
  $t = "# PSWloader settings v1`r`npreset=$($s.preset)`r`nlang=$($s.lang)`r`nfastboot=$($s.fastboot)`r`nbootorder=$($s.bootorder)`r`n"
  if ($s.pstates -cin '0', '1') { $t += "pstates=$($s.pstates)`r`n" }   # v1.10.0: kept as found (v1.3 firmware default is 1, an explicit 0 must survive)
  if ($s.refresh -eq 'max') { $t += "refresh=max`r`n" }   # v1.2: only when max
  if ($s.diag -cin 'once', 'off', 'full') { $t += "diag=$($s.diag)`r`n" }   # v1.3: only when set
  if ($s.vram -match '^\d{4}$' -and [int]$s.vram -ge 1024 -and [int]$s.vram -le 8192 -and ([int]$s.vram % 512) -eq 0) { $t += "vram=$($s.vram)`r`n" }   # v1.11: only when set
  if ($s.fantarget -match '^\d{2}$' -and [int]$s.fantarget -ge 50 -and [int]$s.fantarget -le 85) { $t += "fantarget=$($s.fantarget)`r`n" }
  if ($s.fanmin -match '^\d{2}$' -and [int]$s.fanmin -ge 10 -and [int]$s.fanmin -le 60) { $t += "fanmin=$($s.fanmin)`r`n" }
  foreach ($x in @($s.extra)) { if ($x) { $t += "$x`r`n" } }   # v1.6.9: unknown keys passed through
  $b = [Text.Encoding]::ASCII.GetBytes($t)
  return [Text.Encoding]::ASCII.GetBytes($t + ('crc32={0:X8}' -f (Get-Crc32 $b $b.Length)) + "`r`n")
}
function Get-EspRoots([switch]$BootDiskOnly) {   # \\?\Volume{..} roots of the ESPs, boot disk first (fast MountedDevices-bound cache for BootDiskOnly)
  $cacheFile = 'C:\ProgramData\PSWloader\boot-esp-volume.txt'
  $cSig = ''
  if ($BootDiskOnly) {
    try {
      $cBytes = [byte[]](Get-ItemProperty 'HKLM:\SYSTEM\MountedDevices' -Name "\DosDevices\$($env:SystemDrive)" -ErrorAction Stop)."\DosDevices\$($env:SystemDrive)"
      if ($cBytes -and $cBytes.Length -gt 0) { $cSig = [BitConverter]::ToString($cBytes) }
      if ($cSig -and [IO.File]::Exists($cacheFile)) {
        $raw = ([IO.File]::ReadAllText($cacheFile, [Text.Encoding]::ASCII)).Trim()
        $idx = $raw.IndexOf('|')
        if ($idx -gt 0 -and $raw.Substring(0, $idx) -ceq $cSig) {
          $vol = $raw.Substring($idx + 1).TrimEnd('\')
          if ($vol -like '\\?\Volume{*}' -and ([IO.Directory]::Exists("$vol\EFI\Microsoft\Boot") -or [IO.File]::Exists("$vol\PS5UEFI.CFG") -or [IO.File]::Exists("$vol\EFI\BOOT\BOOTX64.EFI"))) {
            return @($vol)
          }
        }
      }
    } catch { }
  }
  $esp = '{c12a7328-f81f-11d2-ba4b-00a0c93ec93b}'; $cands = @()
  try { $d = (Get-Partition -DriveLetter ($env:SystemDrive.TrimEnd(':')) -ErrorAction Stop).DiskNumber; $cands += Get-Partition -DiskNumber $d | Where-Object { $_.GptType -eq $esp } } catch { }
  if (-not $BootDiskOnly) { try { $cands += Get-Partition -ErrorAction Stop | Where-Object { $_.GptType -eq $esp } } catch { } }
  $roots = @($cands | ForEach-Object { $_.AccessPaths | Where-Object { $_ -like '\\?\Volume*' } | Select-Object -First 1 } | Where-Object { $_ } | ForEach-Object { $_.TrimEnd('\') } | Select-Object -Unique)
  if ($BootDiskOnly -and $roots.Count -eq 1 -and $cSig) {
    try {
      $cd = Split-Path -Parent $cacheFile; if (-not [IO.Directory]::Exists($cd)) { [void][IO.Directory]::CreateDirectory($cd) }
      [IO.File]::WriteAllText($cacheFile, "$cSig|$($roots[0])`r`n", [Text.Encoding]::ASCII)
    } catch { }
  }
  $roots
}
$Ps5SettingValues = [ordered]@{ preset = @('efficiency', 'standard', 'oc'); lang = @('en', 'de'); fastboot = @('0', '1'); bootorder = @('internal', 'usb'); pstates = @('0', '1'); refresh = @('native', 'max'); diag = @('off', 'once', 'full'); vram = @('0','1024','1536','2048','2560','3072','3584','4096','4608','5120','5632','6144','6656','7168','7680','8192'); fantarget = (@('0') + @(50..85 | ForEach-Object { [string]$_ })); fanmin = (@('0') + @(10..60 | ForEach-Object { [string]$_ })) }
function Write-Ps5Settings([hashtable]$Changes) {   # same sequence as the firmware (Ps5BootWindows.c r5.7)
  $norm = @{}
  foreach ($k in $Changes.Keys) {
    if (-not $Ps5SettingValues.Contains($k) -or $Ps5SettingValues[$k] -cnotcontains $Changes[$k]) {
      throw "invalid setting $k=$($Changes[$k]) - allowed: $(($Ps5SettingValues.Keys | ForEach-Object { "$_=" + ($Ps5SettingValues[$_] -join '|') }) -join ', ')"
    }
    $norm[$k] = if ($k -cin 'vram', 'fantarget', 'fanmin' -and $Changes[$k] -ceq '0') { '' } else { $Changes[$k] }
  }
  $roots = @(Get-EspRoots -BootDiskOnly); if ($roots.Count -ne 1) { throw "expected exactly one ESP on the boot disk, found $($roots.Count)" }
  $r = $roots[0]; $cur = $null
  foreach ($f in 'PS5UEFI.CFG', 'PS5UEFI.NEW', 'PS5UEFI.BAK') { try { $cur = ConvertFrom-Ps5Settings ([IO.File]::ReadAllBytes("$r\$f")) } catch { }; if ($cur) { break } }
  if (-not $cur) { $cur = [ordered]@{ preset = 'standard'; lang = 'en'; fastboot = '0'; bootorder = 'internal'; pstates = ''; refresh = 'native'; diag = ''; vram = ''; fantarget = ''; fanmin = ''; extra = @() } }
  $diff = @($norm.Keys | Where-Object { $cur[$_] -cne $norm[$_] })
  if (-not $diff.Count -and ([IO.File]::Exists("$r\PS5UEFI.CFG"))) { return "unchanged ($(($Changes.Keys | ForEach-Object { "$_=$($Changes[$_])" }) -join ' '))" }
  foreach ($k in $norm.Keys) { $cur[$k] = $norm[$k] }
  $bytes = ConvertTo-Ps5Settings $cur
  if ([IO.File]::Exists("$r\PS5UEFI.NEW")) { [IO.File]::Delete("$r\PS5UEFI.NEW") }
  $fs = [IO.File]::Open("$r\PS5UEFI.NEW", 'CreateNew', 'Write'); $fs.Write($bytes, 0, $bytes.Length); $fs.Flush($true); $fs.Close()
  $back = ConvertFrom-Ps5Settings ([IO.File]::ReadAllBytes("$r\PS5UEFI.NEW"))
  if (-not $back -or @($norm.Keys | Where-Object { $back[$_] -cne $norm[$_] }).Count) { throw 'read back of PS5UEFI.NEW failed - CFG left untouched' }
  if ([IO.File]::Exists("$r\PS5UEFI.BAK")) { [IO.File]::Delete("$r\PS5UEFI.BAK") }
  if ([IO.File]::Exists("$r\PS5UEFI.CFG")) { [IO.File]::Move("$r\PS5UEFI.CFG", "$r\PS5UEFI.BAK") }
  [IO.File]::Move("$r\PS5UEFI.NEW", "$r\PS5UEFI.CFG")
  return "written preset=$($cur.preset) lang=$($cur.lang) fastboot=$($cur.fastboot) bootorder=$($cur.bootorder) pstates=$($cur.pstates) refresh=$($cur.refresh) diag=$($cur.diag) to $r\PS5UEFI.CFG"
}
function Write-LogRow([string]$Row) {   # v1.8.1: never throws - shared append, 3 tries 50 ms apart, else the row is dropped
  for ($try = 0; $try -lt 3; $try++) {
    try {
      $fs = New-Object IO.FileStream($Log, [IO.FileMode]::Append, [IO.FileAccess]::Write, ([IO.FileShare]::ReadWrite -bor [IO.FileShare]::Delete))
      try { $bytes = [Text.Encoding]::ASCII.GetBytes($Row + "`r`n"); $fs.Write($bytes, 0, $bytes.Length) } finally { $fs.Dispose() }
      return
    } catch { Start-Sleep -Milliseconds 50 }
  }
}
# Fast non-preset -SetSetting path (e.g. vram=6144): skips WMI/C#/IOCTL/file-hash startup (~4.5 s -> <50 ms)
if ($SetSetting.Count -and -not $SetPreset) {
  $fastCh = @{}
  foreach ($kv in ($SetSetting -split ',')) {
    if ($kv -notmatch '^\s*(\w+)\s*=\s*(\S+)\s*$') { throw "bad -SetSetting '$kv' (key=value)" }
    $fastCh[$Matches[1].ToLower()] = $Matches[2]
  }
  if (-not $fastCh.ContainsKey('preset')) {
    $m = Write-Ps5Settings $fastCh
    ([ordered]@{ event = 'set_setting'; changes = $fastCh; result = $m; guard_c = $null; boost_exit = $false; at = (Get-Date).ToString('o') } | ConvertTo-Json -Compress) | ForEach-Object { Write-LogRow $_ }
    $m; return
  }
}
try { [System.Diagnostics.Process]::GetCurrentProcess().PriorityClass = [System.Diagnostics.ProcessPriorityClass]::Normal } catch { }
foreach ($cand in @($Driver, 'C:\ProgramData\PSWloader\tools\ps5pwr\ps5pwr.ps1', 'C:\BC250\drivers\ps5pwr\v1.9\ps5pwr.ps1', 'C:\BC250\drivers\ps5pwr\v1.8.2\ps5pwr.ps1', 'C:\BC250\drivers\ps5pwr\v1.7\ps5pwr.ps1', 'C:\BC250\drivers\ps5pwr\v1.6\ps5pwr.ps1')) { if (Test-Path $cand) { $Driver = $cand; break } }
# v1.3.8: capability of the LOADED ps5pwr: SHA256 of the image named in the service ImagePath, and the file must not be
# newer than the last boot (swap scripts stage the new image in place; it only loads at the next boot).
$Ps5PwrKnown = @{ 'D7107A772CE9A0D69D675F687CCC128329AFB045A36D36FC5592476DE6B24017' = [version]'1.8.2'
                 '70C1D6EA47B0AFDB5C8D12AF9ACC5DB8AA8F10A18CDCDC99EE2F76CAFBC5D258' = [version]'1.9'
                 'C5D351EF3FB40BB561C06F5855F2DF031123F5FAAE4C86F2BE4AC8834C7AE772' = [version]'1.10.2'   # v1.6.2: release set v1.0-rc1 (PSWloader signing)
                 'F53A6738D3F24F4D4721AC27086621C125D794F7AEC0E11C9B0669EC96292418' = [version]'1.10.3'   # v1.6.3: BAPM init (IOCTL 0x90C), PSWloader signing
                 '1213362520048A3AD1DE12DFFB7134DAEE2BB134A543B9A4BEF0608858D09A63' = [version]'1.10'
                 '58C96659B0360D0F35CF5D603F3375C9C74600BB63D27007FC039963FE697604' = [version]'1.10.1'
                 '73F87F16BBD53D3EF325BB79EFCABFAF68C6DECCAA1B4D4BED5F877ABC765F75' = [version]'1.11'
                 '55B4281424DDF60A81695A534F669B59E831AFA4FC837A4DE7EB14DD2DACC744' = [version]'1.11.1'
                 '2424E686CBE80F5A1C3F05ACFFAD212024D19D0CBEDC0CEB679F47D47742B06B' = [version]'1.10.2'
                 'C4F91EFCA88AFE76F03CE37979EC2DA1A62C4F3A77E8A7C67D51043C23783809' = [version]'1.11.2'
                 '4816F4A9ACD8CCFB4B96764C3464A7B25CFBE00B12BB2DCF91E29AB3D2E032E3' = [version]'1.12.0'
                 'C33FEE0AEE29C6FFA54F18FA42DB43DF3BF1A5603789D8CBB05858CF2DA57AFF' = [version]'1.12.1'
                 '2B77A1CDD3E5676FB9C188FB143C4AEAA3ADBD6CAC4289B5B39990F589B3E34F' = [version]'1.14.0' }   # v1.7.0   # v1.6.14   # v1.6.13: PSWloader-signed release image
$LoadedPs5Pwr = [ordered]@{ path = $null; sha256 = $null; version = $null; staged_not_loaded = $null }
try {
  $ip = (Get-ItemProperty 'HKLM:\SYSTEM\CurrentControlSet\Services\ps5pwr' -ErrorAction Stop).ImagePath
  $img = ($ip -replace '^\\SystemRoot', $env:SystemRoot) -replace '^\\\?\?\\', ''
  if ($img -notmatch '^[A-Za-z]:') { $img = Join-Path $env:SystemRoot $img }
  $fi = Get-Item -LiteralPath $img -ErrorAction Stop
  $LoadedPs5Pwr.path = $img; $LoadedPs5Pwr.sha256 = (Get-FileHash -LiteralPath $img -Algorithm SHA256).Hash.ToUpper()
  $LoadedPs5Pwr.version = $Ps5PwrKnown[$LoadedPs5Pwr.sha256]
  $LoadedPs5Pwr.staged_not_loaded = ($fi.LastWriteTime -gt (Get-CimInstance Win32_OperatingSystem).LastBootUpTime)
} catch { }
$DriverHasBoost = ($LoadedPs5Pwr.version -and $LoadedPs5Pwr.version -ge [version]'1.8.2' -and -not $LoadedPs5Pwr.staged_not_loaded)
$DriverHasBapm = ($LoadedPs5Pwr.version -in @([version]'1.10.3', [version]'1.12.0', [version]'1.12.1') -and -not $LoadedPs5Pwr.staged_not_loaded)
$DriverHasHold = ($LoadedPs5Pwr.version -eq [version]'1.12.0' -and -not $LoadedPs5Pwr.staged_not_loaded)   # v1.6.13: GFXCLK op 5   # v1.6.3: only the 1.10.3 image has IOCTL 0x90C
if (-not $BoostWindow) { $NoBoostWindow = [switch]$true }   # v1.6.8: window is opt-in
$FanMinC = if ($DriverHasBoost) { 50 } else { 60 }   # loaded v1.8.2+: 50..100, else 60..100
$DriverFanCurve = $false
# v1.5.0: ask the loaded driver itself (no ICC, works without a started device). Falls back to the hash result above.
$LoadedPs5Pwr.caps = $null; $LoadedPs5Pwr.reported = $null; $LoadedPs5Pwr.caps_source = 'hash'
try {
  if (-not ('P5.Ver' -as [type])) {
    Add-Type -Namespace P5 -Name Ver -MemberDefinition @'
[DllImport("kernel32.dll", SetLastError=true, CharSet=CharSet.Unicode)] public static extern IntPtr CreateFileW(string n, uint a, uint s, IntPtr sa, uint c, uint f, IntPtr t);
[DllImport("kernel32.dll", SetLastError=true)] public static extern bool DeviceIoControl(IntPtr h, uint code, byte[] i, int il, byte[] o, int ol, out int r, IntPtr ov);
[DllImport("kernel32.dll")] public static extern bool CloseHandle(IntPtr h);
'@ }
  $vh = [P5.Ver]::CreateFileW('\\.\Ps5Pwr', [uint32]2147483648, 3, [IntPtr]::Zero, 3, 0, [IntPtr]::Zero)
  if ($vh -ne [IntPtr](-1)) {
    try { $vo = New-Object byte[] 20; $vr = 0
      if ([P5.Ver]::DeviceIoControl($vh, [uint32]2147640360, $null, 0, $vo, 20, [ref]$vr, [IntPtr]::Zero) -and $vr -ge 20) {
        $LoadedPs5Pwr.reported = '{0}.{1}.{2}' -f [BitConverter]::ToUInt32($vo, 4), [BitConverter]::ToUInt32($vo, 8), [BitConverter]::ToUInt32($vo, 12)
        $LoadedPs5Pwr.caps = [BitConverter]::ToUInt32($vo, 16); $LoadedPs5Pwr.caps_source = 'ioctl' }
    } finally { [void][P5.Ver]::CloseHandle($vh) } }
} catch { }
if ($LoadedPs5Pwr.caps_source -eq 'ioctl') {
  $DriverHasBoost = [bool]($LoadedPs5Pwr.caps -band 0x08)
  $DriverHasCpb = [bool]($LoadedPs5Pwr.caps -band 0x8000)   # v1.9.0: ps5pwr 1.21+ clears HWCR.CpbDis (CPU boost possible)
  $FanMinC = if ($LoadedPs5Pwr.caps -band 0x10) { 50 } else { 60 }
  if (-not ($LoadedPs5Pwr.caps -band 0x20)) { $FanPollSeconds = 0 }
  $DriverFanCurve = [bool]($LoadedPs5Pwr.caps -band 0x2000)   # v1.8.0: ps5pwr 1.17+ drives the fan itself (PS5 Linux curve)
  $hv = $LoadedPs5Pwr.version; $rv = [version]$LoadedPs5Pwr.reported
  $LoadedPs5Pwr.hash_matches = if ($hv) { ($hv.Major -eq $rv.Major -and $hv.Minor -eq $rv.Minor -and [Math]::Max($hv.Build, 0) -eq [Math]::Max($rv.Build, 0)) } else { $null }   # cross-check only when hash is in table
  if ($rv -ge [version]'1.12.1') {   # v1.6.14: caps 0x40 BAPM, 0x80 HOLD + above-stock request (meaning fixed from 1.12.1 on)
    $DriverHasBapm = [bool]($LoadedPs5Pwr.caps -band 0x40); $DriverHasHold = [bool]($LoadedPs5Pwr.caps -band 0x80) }
} elseif ($LoadedPs5Pwr.version -and $LoadedPs5Pwr.version -ge [version]'1.12.1') {
  # v1.6.14: the file at ImagePath is 1.12.1+ but the loaded driver has no VERSION IOCTL -> an older driver still runs
  $DriverHasHold = $false; $DriverHasBapm = $false; $LoadedPs5Pwr.staged_not_loaded = $true
}
if ($LoadedPs5Pwr.version -eq [version]'1.12.0') { $DriverHasHold = $false }
$DriverHasOc = ($LoadedPs5Pwr.caps_source -eq 'ioctl' -and [bool]($LoadedPs5Pwr.caps -band 0x200))   # v1.7.0: OC ops of ps5pwr 1.14.0   # v1.6.14: 1.12.0 cannot prove it is loaded - HOLD only with 1.12.1+
$DriverHasBridge = ($LoadedPs5Pwr.caps_source -eq 'ioctl' -and [bool]($LoadedPs5Pwr.caps -band 0x10000))   # v1.12.0: ps5pwr 1.22+ CPU clock bridge
$BoostPresets = if ($DriverHasBapm -and -not $NoBapm -and -not $NoBoostWindow) { @('oc', 'power', 'standard') } else { @('oc', 'power') }   # v1.6.3: presets that keep the boost window; v1.6.14: after the capability check
# --- v1.3 presets ------------------------------------------------------------------------------------------------
# oc: 2225 is the REQUEST; Q3 0x8B/0x8C SMU Tmax caps GFXCLK under combined load (85 C -> ~1957 MHz, 90 C -> ~2048-2150 MHz).
# OcFmaxMhz = hook for raising the SMU ceiling above stock (under investigation): 0 = off (default). When > 0 and the
# driver script offers -SetGfxFmax, it is called ONCE at start before the controller runs; result logged ('oc_fmax').
$isPs5Pro = $false; try { $isPs5Pro = @(Get-CimInstance Win32_VideoController -ErrorAction SilentlyContinue | Where-Object { $_.PNPDeviceID -match 'DEV_13D[AC]' }).Count -gt 0 } catch { }
$stockGpuMax = if ($isPs5Pro) { 2350 } else { 2230 }
$PresetTable = @{
  efficiency = @{ BridgeCpuMhz = 2400; MaxMhz = 1600;         TargetC = 80; FanTargetC = 80; CpuMaxPercent = 80;  CpuBoost = 0; CpuHighC = 82; CpuLowC = 77; GuardC = 88; IdleMhz = 500; WinMode = 'off'; BapmPct = 100; SmuTempLimitC = 78 }   # v1.11.0: reduced clocks, quietest   # v1.6: quiet, moderate
  standard   = @{ BridgeCpuMhz = 3500; MaxMhz = $stockGpuMax; TargetC = 83; FanTargetC = 80; CpuMaxPercent = 100; CpuBoost = 4; CpuHighC = 85; CpuLowC = 80; GuardC = 90; IdleMhz = 1000; WinMode = 'cpu'; BapmPct = 100; SmuTempLimitC = 85 }   # v1.6: 'Default' = GameOS GPU clock (2230 Fat/Slim, 2350 Pro)
  oc         = @{ BridgeCpuMhz = 3500; MaxMhz = $stockGpuMax; TargetC = 91; FanTargetC = 80; CpuMaxPercent = 100; CpuBoost = 4; CpuHighC = 92; CpuLowC = 86; GuardC = 95
                  OcFmaxMhz = 0; IdleMhz = 500; WinMode = 'always'; BapmPct = $(if ($isPs5Pro) { 100 } else { 85 }); SmuTempLimitC = 90 }   # v1.19.4: SmuTempLimitC 90 + no CpuBridgePause + dynamic PROCTHROTTLEMIN
}
function Read-PresetFile {   # r5.7 order: PS5UEFI.CFG > .NEW > .BAK (crc checked) > legacy PS5POWER.CFG
  $roots = Get-EspRoots
  foreach ($root in $roots) { foreach ($f in 'PS5UEFI.CFG', 'PS5UEFI.NEW', 'PS5UEFI.BAK') {
      try { $s = ConvertFrom-Ps5Settings ([IO.File]::ReadAllBytes("$root\$f")) } catch { $s = $null }
      if ($s) { return @($s.preset, "$f $root") } } }
  foreach ($root in $roots) {
    try { $t = [IO.File]::ReadAllText("$root\PS5POWER.CFG") } catch { continue }
    if ($t -match 'preset=(efficiency|standard|oc|power)\b') { return @($Matches[1].ToLower(), "PS5POWER.CFG (legacy) $root") } }
  return $null
}
function Write-PresetFile([string]$p) { Write-Ps5Settings @{ preset = $p } }
function Read-PresetVar {    # UEFI variable Ps5PowerPreset (volatile, set by 1360uefi), needs SeSystemEnvironmentPrivilege
  try {
    if (-not ('P5.Fw' -as [type])) {
      Add-Type -Namespace P5 -Name Fw -MemberDefinition @'
[DllImport("kernel32.dll", SetLastError=true, CharSet=CharSet.Unicode)] public static extern uint GetFirmwareEnvironmentVariableExW(string n, string g, byte[] b, uint s, out uint a);
[DllImport("advapi32.dll", SetLastError=true)] public static extern bool OpenProcessToken(IntPtr h, uint acc, out IntPtr t);
[DllImport("advapi32.dll", SetLastError=true, CharSet=CharSet.Unicode)] public static extern bool LookupPrivilegeValueW(string s, string n, out long l);
[DllImport("advapi32.dll", SetLastError=true)] public static extern bool AdjustTokenPrivileges(IntPtr t, bool d, ref TP n, uint len, IntPtr p, IntPtr r);
[DllImport("kernel32.dll")] public static extern IntPtr GetCurrentProcess();
[StructLayout(LayoutKind.Sequential, Pack=4)] public struct TP { public uint Count; public long Luid; public uint Attr; }
'@
    }
    $tok = [IntPtr]::Zero; $luid = 0L
    [void][P5.Fw]::OpenProcessToken([P5.Fw]::GetCurrentProcess(), 0x28, [ref]$tok)
    [void][P5.Fw]::LookupPrivilegeValueW($null, 'SeSystemEnvironmentPrivilege', [ref]$luid)
    $tp = New-Object P5.Fw+TP; $tp.Count = 1; $tp.Luid = $luid; $tp.Attr = 2
    [void][P5.Fw]::AdjustTokenPrivileges($tok, $false, [ref]$tp, 0, [IntPtr]::Zero, [IntPtr]::Zero)
    $buf = New-Object byte[] 4; $attr = 0
    $n = [P5.Fw]::GetFirmwareEnvironmentVariableExW('Ps5PowerPreset', '{5efc5ae0-b753-4f7a-a662-e34d15a6d8e5}', $buf, 4, [ref]$attr)
    if ($n -eq 4) { $v = [BitConverter]::ToUInt32($buf, 0); if ($v -le 2) { return @(@('efficiency', 'standard', 'oc')[$v], 'uefi variable') } }
  } catch { }
  return $null
}
function Get-PowerIndex([string]$alias) {   # current AC/DC index from powercfg (locale-independent: the two hex values)
  $h = @(powercfg /query scheme_current sub_processor $alias 2>$null | Select-String -Pattern '0x[0-9a-fA-F]{8}' -AllMatches |
         ForEach-Object { $_.Matches } | ForEach-Object { $_.Value })
  if ($h.Count -ge 2) { return @([Convert]::ToInt32($h[-2], 16), [Convert]::ToInt32($h[-1], 16)) } else { return $null }
}
function Set-FanPresetReg([string]$p) {   # v1.8.3 / ps5pwr v1.20.0: seed ps5pwr\Parameters\FanPreset only when unset (never clobber Dashboard FanPreset/Custom)
  if ($p -eq 'power') { $p = 'oc' }
  $n = 0   # v1.11.0: both profiles use the silent fan curve
  try {
    $k = 'HKLM:\SYSTEM\CurrentControlSet\Services\ps5pwr\Parameters'
    if ((Test-Path $k) -and ($null -eq (Get-ItemProperty -Path $k -Name 'FanPreset' -EA SilentlyContinue).FanPreset)) {
      New-ItemProperty -Path $k -Name 'FanPreset' -PropertyType DWord -Value $n -Force -EA SilentlyContinue | Out-Null
    } elseif (Test-Path $k) {
      # #94 / v1.36.11: normalize legacy presets (1/2) to 0 (Default); keep Custom (3) intact
      $cur = [int](Get-ItemProperty -Path $k -Name 'FanPreset' -EA SilentlyContinue).FanPreset
      if ($cur -ne 3 -and $cur -ne 0) { Set-ItemProperty -Path $k -Name 'FanPreset' -Value 0 -Type DWord -EA SilentlyContinue }
      New-ItemProperty -Path $k -Name 'FanQuietV13' -PropertyType DWord -Value 1 -Force -EA SilentlyContinue | Out-Null
    }
  } catch { }
}
function Write-GuardForPreset([string]$p) {   # v1.3.6: same rule as at start: max(guard, target+4, cpu_high)
  if ($p -eq 'power') { $p = 'oc' }
  Set-FanPresetReg $p
  $t = $PresetTable[$p]; if (-not $t) { return $null }
  $g = [Math]::Max($t.GuardC, [Math]::Max($t.TargetC + 4, $t.CpuHighC))
  try { Set-Content -LiteralPath $GuardFile -Value $g -Encoding ascii; return $g } catch { return $null }
}
function Get-BootId { try { (Get-CimInstance Win32_OperatingSystem).LastBootUpTime.ToString('o') } catch { '' } }   # v1.6.11
$boostMark = Join-Path (Split-Path -Parent $Log) 'boost-boot.txt'
function Test-BoostMark { $id = Get-BootId; [bool]($id -and (Test-Path $boostMark) -and ((Get-Content $boostMark -Raw -EA SilentlyContinue) -replace '\s', '') -eq $id) }
$ocMark = Join-Path (Split-Path -Parent $Log) 'oc-boot.txt'   # v1.7.0: OC applied in this boot (boot id; deleted when taken back)
function Test-OcMark { $id = Get-BootId; [bool]($id -and (Test-Path $ocMark) -and (((Get-Content $ocMark -Raw -EA SilentlyContinue) -split "`n")[0] -replace '\s', '') -eq $id) }
function Exit-Oc([string]$why) {   # Unforce GPU clock/voltage + CPU boost/curve back to the SMU; only if this boot applied OC
  if (-not (Test-OcMark)) { return $null }
  $r = [ordered]@{ why = $why }
  try { $r.unforce = (& $Driver -Unforce | ConvertFrom-Json).unforce } catch { $r.unforce_error = $_.Exception.Message }
  try { $r.cpu_reset = (& $Driver -CpuOcReset | ConvertFrom-Json).cpu_oc_reset } catch { $r.cpu_reset_error = $_.Exception.Message }
  Remove-Item $ocMark -EA SilentlyContinue; return $r
}
function Get-OcSetting([string]$name) {   # REG_DWORD under ps5pwr\Parameters, 0 when absent; signed (OcCpuVidScale -50 = 0xFFFFFFCE)
  try { $v = [int64](Get-ItemProperty 'HKLM:\SYSTEM\CurrentControlSet\Services\ps5pwr\Parameters' -Name $name -EA Stop).$name } catch { return 0 }
  if ($v -gt [int32]::MaxValue) { $v -= 4294967296 }; if ($v -lt [int32]::MinValue) { return 0 }; return [int32]$v
}
function Exit-Boost { if (Test-BoostMark) { try { & $Driver -BoostExit | Out-Null } catch { }; Remove-Item $boostMark -EA SilentlyContinue; return $true }; return $false }
function W2($o) { try { $o['at'] = (Get-Date).ToString('o'); Write-LogRow ($o | ConvertTo-Json -Compress -Depth 4) } catch { } }   # v1.7.0: before W exists
if ($SetSetting.Count) {
  $ch = @{}; foreach ($kv in ($SetSetting -split ',')) { if ($kv -notmatch '^\s*(\w+)\s*=\s*(\S+)\s*$') { throw "bad -SetSetting '$kv' (key=value)" }; $ch[$Matches[1].ToLower()] = $Matches[2] }
  if ($SetPreset) { $ch['preset'] = $SetPreset }
  if ($ch.ContainsKey('preset') -and $ch['preset'] -in 'standard', 'power') { $ch['preset'] = 'oc' }   # v1.11.0: Balanced removed
  $m = Write-Ps5Settings $ch
  $gl = if ($ch.ContainsKey('preset')) { Write-GuardForPreset $ch['preset'] } else { $null }
  $bx = if ($ch.ContainsKey('preset') -and $ch['preset'] -notin $BoostPresets -and $DriverHasBoost) { Exit-Boost } else { $false }
  if ($ch.ContainsKey('preset') -and $ch['preset'] -ne 'oc') { $ox = Exit-Oc 'preset'; if ($ox) { W2 ([ordered]@{ event = 'oc_unforce'; reason = 'preset'; result = $ox }) } }   # v1.7.0
  ([ordered]@{ event = 'set_setting'; changes = $ch; result = $m; guard_c = $gl; boost_exit = $bx; at = (Get-Date).ToString('o') } | ConvertTo-Json -Compress) | ForEach-Object { Write-LogRow $_ }; $m; return }
if ($SetPreset -eq 'standard') { $SetPreset = 'oc' }   # v1.11.0: Balanced removed -> Performance
if ($SetPreset) { $m = Write-PresetFile $SetPreset; $gl = Write-GuardForPreset $SetPreset
  $bx = if ($SetPreset -notin $BoostPresets -and $DriverHasBoost) { Exit-Boost } else { $false }
  if ($SetPreset -ne 'oc') { $ox = Exit-Oc 'preset'; if ($ox) { W2 ([ordered]@{ event = 'oc_unforce'; reason = 'preset'; result = $ox }) } }   # v1.7.0
  ([ordered]@{ event = 'set_preset'; preset = $SetPreset; result = $m; guard_c = $gl; boost_exit = $bx; at = (Get-Date).ToString('o') } | ConvertTo-Json -Compress) | ForEach-Object { Write-LogRow $_ }; $m; return }
$src = 'parameter'
if (-not $Preset) { $r = Read-PresetFile; if (-not $r) { $r = Read-PresetVar }; if ($r) { $Preset = $r[0]; $src = $r[1] } else { $Preset = 'oc'; $src = 'default' } }
if ($Preset -in 'power', 'standard') { $Preset = 'oc' }   # v1.11.0: Performance is the default, Balanced removed
$OcFmaxMhz = 0
foreach ($k in $PresetTable[$Preset].Keys) { if (-not $PSBoundParameters.ContainsKey($k)) { Set-Variable -Name $k -Value $PresetTable[$Preset][$k] } }
$ocMaxApplied = $null
if ($Preset -eq 'oc' -and $OcMaxMhz -gt 0) { $MaxMhz = [Math]::Max(500, [Math]::Min($stockGpuMax, $OcMaxMhz)); $ocMaxApplied = $MaxMhz }
$fanWanted = $FanTargetC; $FanTargetC = [Math]::Max($FanMinC, [Math]::Min(100, $FanTargetC))   # driver range ($FanMinC..100)
$FanTargetPreset = $FanTargetC; $lastFanAdj = [datetime]::MinValue   # v1.6.6: quiet upper fan target of the preset
$FanHotC = $TargetC - 6; $FanCoolC = $TargetC - 14; $FanFloorC = [Math]::Max($FanMinC, 55)
$guardWanted = $GuardC; $GuardC = [Math]::Max($GuardC, [Math]::Max($TargetC + 4, $CpuHighC))
$CpuMaxPercent = [Math]::Max($CpuMinPercent, [Math]::Min(100, $CpuMaxPercent))
$origBoost = Get-PowerIndex 'PERFBOOSTMODE'
# -------------------------------------------------------------------------------------------------------------------
# v1.3.7: driver resolved right after param() (v1.8.2 > v1.7 > v1.6)
function W($o) { try { $o['at'] = (Get-Date).ToString('o'); Write-LogRow ($o | ConvertTo-Json -Compress) } catch { } }   # v1.8.1: logging never ends the manager
# KMD GPU clock measurement (bc250kmd v10+): REG_DWORDs GfxClkMeasuredMHz / GfxClkSetPointMHz / GfxBusyPermille in
# <state>\StateV2\Generations\<Active>\Data\Ps5Modes. StateV2 is located once (Services\bc250kmd, else the GPU's Enum key),
# Active is re-read on every call, so a generation change is followed at once. Read-only.
$script:KmdStateV2 = $null; $script:KmdSearchAt = [datetime]::MinValue
function Find-KmdStateV2 {
  foreach ($root in 'HKLM:\SYSTEM\CurrentControlSet\Services\bc250kmd', 'HKLM:\SYSTEM\CurrentControlSet\Enum\PCI') {
    $k = Get-ChildItem -LiteralPath $root -Recurse -ErrorAction SilentlyContinue |
         Where-Object { $_.PSChildName -eq 'StateV2' -and $null -ne $_.GetValue('Active') } | Select-Object -First 1
    if ($k) { return $k.PSPath }
  }
  return $null
}
function Get-KmdGfx {
  if (-not $script:KmdStateV2) {
    if (((Get-Date) - $script:KmdSearchAt).TotalSeconds -lt 60) { return $null }
    $script:KmdSearchAt = Get-Date; $script:KmdStateV2 = Find-KmdStateV2; if (-not $script:KmdStateV2) { return $null }
  }
  try {
    $act = (Get-ItemProperty -LiteralPath $script:KmdStateV2 -Name Active -ErrorAction Stop).Active
    $m = Get-ItemProperty -LiteralPath "$($script:KmdStateV2)\Generations\$act\Data\Ps5Modes" -ErrorAction Stop
    return [ordered]@{ gfx_measured_mhz = $m.GfxClkMeasuredMHz; gfx_setpoint_mhz = $m.GfxClkSetPointMHz; gfx_busy_permille = $m.GfxBusyPermille; generation = $act }
  } catch { $script:KmdStateV2 = $null; return $null }
}
function Set-CpuMax([int]$p) {
  powercfg /setacvalueindex scheme_current sub_processor PROCTHROTTLEMAX $p | Out-Null
  powercfg /setdcvalueindex scheme_current sub_processor PROCTHROTTLEMAX $p | Out-Null
  powercfg /setactive scheme_current | Out-Null
}
# v1.13.0: the user's plan value and the Windows power mode (see the changelog)
$PswKey = 'HKLM:\SOFTWARE\PSWloader'
function Get-PlanCpuMax {   # AC index of PROCTHROTTLEMAX in the active scheme: the second-to-last hex value of powercfg /query (any language)
  try { $h = @([regex]::Matches(((powercfg /query scheme_current sub_processor PROCTHROTTLEMAX) -join "`n"), '0x[0-9a-fA-F]{8}') | ForEach-Object { [Convert]::ToInt32($_.Value.Substring(2), 16) })
        if ($h.Count -ge 2 -and $h[-2] -ge 1 -and $h[-2] -le 100) { return $h[-2] } } catch { }
  return $null
}
function Save-PlanState {
  try { if (-not (Test-Path $PswKey)) { New-Item -Path $PswKey -Force | Out-Null }
        Set-ItemProperty -LiteralPath $PswKey -Name UserCpuMaxPercent -Value $script:UserCpuMax -Type DWord
        Set-ItemProperty -LiteralPath $PswKey -Name PlanCpuWritten -Value $script:PlanWritten -Type DWord } catch { }
}
function Update-CpuMax {   # the plan gets min(user value, thermal step); written only on a change
  $v = [Math]::Min($script:UserCpuMax, $cpu)
  if ($v -ne $script:PlanWritten) { Set-CpuMax $v; $script:PlanWritten = $v; Save-PlanState }
}
try {
  Add-Type -ErrorAction Stop -TypeDefinition @'
using System; using System.Runtime.InteropServices;
public static class PswPowerMode {
  [StructLayout(LayoutKind.Sequential)] public struct SPS { public byte AcLine, BatteryFlag, BatteryPercent, SystemStatusFlag; public int LifeTime, FullLifeTime; }
  [DllImport("kernel32.dll")] public static extern bool GetSystemPowerStatus(out SPS s);
  [DllImport("powrprof.dll")] public static extern uint PowerGetEffectiveOverlayScheme(out Guid g);
}
'@
} catch { }
function Get-PowerModeCap {   # CPU MHz ceiling of the Windows power mode, 0 = none
  try { $s = New-Object PswPowerMode+SPS; if ([PswPowerMode]::GetSystemPowerStatus([ref]$s) -and ($s.SystemStatusFlag -band 1)) { return 1600 } } catch { }
  try { $g = [Guid]::Empty; if ([PswPowerMode]::PowerGetEffectiveOverlayScheme([ref]$g) -eq 0 -and $g -eq [Guid]'961cc777-2547-4f9d-8174-7d86181b8a7a') { return 2400 } } catch { }
  return 0
}
function Set-Fan {   # one attempt; the main loop retries every 30 s until verified, then every 10 min
  try {
    $s = & $Driver -SetFanTargetTemp $FanTargetC | ConvertFrom-Json
    if ($s.verified -and [int]$s.target_c -eq $FanTargetC) { W ([ordered]@{ event = 'fan_set'; target_c = $FanTargetC }); return $true }
    W ([ordered]@{ event = 'fan_unverified'; target_c = $s.target_c })
  } catch { W ([ordered]@{ event = 'fan_retry'; error = $_.Exception.Message }) }
  return $false
}
function Request-Gpu([int]$mhz) {
  try { $r = & $Driver -SetGfxClk $mhz | ConvertFrom-Json; return $r }
  catch { W ([ordered]@{ event = 'gpu_error'; mhz = $mhz; error = $_.Exception.Message }); return $null }
}
# Wait briefly at early boot until ps5pwr reports valid thermal data (and PS5 Pro Viola firmware is settled, if Pro)
$readyDeadline = (Get-Date).AddSeconds(15)
while ((Get-Date) -lt $readyDeadline) {
  $thReady = $false
  try {
    $thq = & $Driver -Thermal | ConvertFrom-Json
    if ($thq -and $null -ne $thq.celsius -and [double]$thq.celsius -gt 0 -and [double]$thq.celsius -lt 120) { $thReady = $true }
  } catch { }
  if ($thReady) { break }
  Start-Sleep -Milliseconds 500
}
if ($isPs5Pro) {
  $violaDeadline = (Get-Date).AddSeconds(10)
  while ((Get-Date) -lt $violaDeadline) {
    $vOk = $false
    try {
      $vp = Get-ItemProperty 'HKLM:\SYSTEM\CurrentControlSet\Services\ps5pwr\Parameters' -Name 'ViolaFirmware' -ErrorAction SilentlyContinue
      if ($vp -and [int]$vp.ViolaFirmware -eq 1) { $vOk = $true }
    } catch { }
    if ($vOk) { break }
    Start-Sleep -Milliseconds 500
  }
}

$gpu = $false; $gpuSet = 0; $limit = [double]$MaxMhz
try { $q = & $Driver -GfxClk | ConvertFrom-Json; if ($q.status -eq 0) { $gpu = $true; $gpuSet = [int]$q.mhz } } catch { }
if ($gpu -and $gpuSet -gt 0) { $limit = [double][Math]::Min($gpuSet, $MaxMhz) }
$cpu = $CpuMaxPercent
$script:UserCpuMax = Get-PlanCpuMax; $script:PlanWritten = -1   # v1.13.0: the plan's value is the user's, unless it is the one the manager wrote last
try { $pk = Get-ItemProperty -LiteralPath $PswKey -ErrorAction Stop
      if ($null -ne $pk.PlanCpuWritten -and $null -ne $pk.UserCpuMaxPercent -and $script:UserCpuMax -eq [int]$pk.PlanCpuWritten) { $script:UserCpuMax = [int]$pk.UserCpuMaxPercent } } catch { }
if ($null -eq $script:UserCpuMax -or ($Preset -in 'standard', 'oc' -and $script:UserCpuMax -in 40, 80)) { $script:UserCpuMax = 100 }
Update-CpuMax
$modeCap = -1; $lastPlanPoll = Get-Date
$PwrPar = 'HKLM:\SYSTEM\CurrentControlSet\Services\ps5pwr\Parameters'
function Set-BridgeReg([string]$Name, [int]$Value) { try { Set-ItemProperty -LiteralPath $PwrPar -Name $Name -Value $Value -Type DWord -ErrorAction Stop } catch { W ([ordered]@{ event = 'bridge_reg_error'; name = $Name; error = $_.Exception.Message }) } }
$script:pminActive = -1; $script:ocLowTicks = 0
function Set-CpuMin([int]$p) {   # v1.19.4: transition-only PROCTHROTTLEMIN update (avoids WM_POWERBROADCAST storms)
  if ($script:pminActive -eq $p) { return }
  foreach ($ac in '/setacvalueindex', '/setdcvalueindex') { powercfg $ac scheme_current sub_processor PROCTHROTTLEMIN $p | Out-Null }
  powercfg /setactive scheme_current | Out-Null
  $script:pminActive = $p
  W ([ordered]@{ event = 'cpu_min_state'; min_pct = $p })
}
$smuTempCli = (Get-Command $Driver).Parameters.ContainsKey('SetTempLimits')
$DriverHasTmax = ($LoadedPs5Pwr.caps_source -eq 'ioctl' -and [bool]($LoadedPs5Pwr.caps -band 0x200) -and $smuTempCli)
$script:smuTempApplied = $null
function Set-SmuTempLimits([int]$CpuC, [int]$GpuC, [string]$Reason) {   # v1.19.4: verified Q3 0x8B/0x8C SMU Tmax control
  if (-not $DriverHasTmax) { return $false }
  $c = [Math]::Max(70, [Math]::Min(92, $CpuC))
  $g = [Math]::Max(70, [Math]::Min(92, $GpuC))
  try {
    $tr = & $Driver -SetTempLimits @($c, $g) | ConvertFrom-Json
    $cOk = ($tr.cpu_tmax -and $tr.cpu_tmax.status -eq 0 -and $tr.cpu_tmax.resp -eq 1)
    $gOk = ($tr.gpu_tmax -and $tr.gpu_tmax.status -eq 0 -and $tr.gpu_tmax.resp -eq 1)
    W ([ordered]@{ event = 'smu_temp_limits'; reason = $Reason; cpu_c = $c; gpu_c = $g; cpu_ok = [bool]$cOk; gpu_ok = [bool]$gOk; cpu_resp = $(if ($tr.cpu_tmax) { $tr.cpu_tmax.resp } else { $null }); gpu_resp = $(if ($tr.gpu_tmax) { $tr.gpu_tmax.resp } else { $null }) })
    if ($cOk -and $gOk) { $script:smuTempApplied = @($c, $g); return $true }
  } catch {
    W ([ordered]@{ event = 'smu_temp_limits_error'; reason = $Reason; cpu_c = $c; gpu_c = $g; error = $_.Exception.Message })
  }
  return $false
}
if ($DriverHasBridge) {   # v1.12.0: the driver owns the window; the plan's minimum state lets Windows clock down when idle
  Set-CpuMin 5
  Set-BridgeReg 'BridgeCpuMaxMhz' $BridgeCpuMhz; Set-BridgeReg 'BridgeGpuMaxMhz' $MaxMhz; Set-BridgeReg 'BridgeGpuMinMhz' 500; Set-BridgeReg 'CpuBridgePause' 0
}
if ($CpuBoost -ge 0) {
  $eppVal = if ($Preset -eq 'efficiency') { 70 } elseif ($Preset -eq 'oc') { 0 } else { 30 }
  $incVal = if ($Preset -eq 'efficiency') { 65 } elseif ($Preset -eq 'oc') { 30 } else { 45 }
  $minCores = if ($Preset -eq 'oc') { 100 } else { 10 }
  $aspmVal = 1
  foreach ($ac in '/setacvalueindex', '/setdcvalueindex') {
    powercfg $ac scheme_current sub_processor PERFBOOSTMODE $CpuBoost | Out-Null
    powercfg $ac scheme_current sub_processor CPMINCORES $minCores | Out-Null
    powercfg $ac scheme_current sub_processor 36687f9e-e3a5-4dbf-b1dc-15eb381c6863 $eppVal | Out-Null
    powercfg $ac scheme_current sub_processor 06cadf0e-64ed-448a-8927-ce7bf90eb35d $incVal | Out-Null
    powercfg $ac scheme_current SUB_PCIEXPRESS ASPM $aspmVal | Out-Null
    powercfg $ac scheme_current sub_processor 4009efa7-e72d-4cba-9edf-91084ea8cbc3 2 | Out-Null
    powercfg $ac scheme_current sub_processor 12a0ab44-fe28-4fa9-b3bd-4b64f44960a6 25 | Out-Null
    powercfg $ac scheme_current sub_processor d8edeb9b-95cf-4f95-a73c-b061973693c8 1 | Out-Null
  }
  powercfg /setactive scheme_current | Out-Null }
try { Set-Content -LiteralPath $GuardFile -Value $GuardC -Encoding ascii } catch { }
Set-FanPresetReg $Preset
$smuTempExplicit = ($PSBoundParameters.ContainsKey('SmuTempLimitC') -or (Get-OcSetting 'SmuTempLimitC') -gt 0)
$smuTempOverride = Get-OcSetting 'SmuTempLimitC'
if (-not $PSBoundParameters.ContainsKey('SmuTempLimitC') -and $smuTempOverride -gt 0) { $SmuTempLimitC = [Math]::Max(70, [Math]::Min(92, $smuTempOverride)) }
elseif (-not $PSBoundParameters.ContainsKey('SmuTempLimitC') -and $PauseBridgeOnGpu -and $SmuTempLimitC -gt 85) { $SmuTempLimitC = 85 }
elseif ($SmuTempLimitC -gt 0) { $SmuTempLimitC = [Math]::Max(70, [Math]::Min(92, $SmuTempLimitC)) }
W ([ordered]@{ event = 'preset'; driver = $Driver; ps5pwr = $LoadedPs5Pwr; fan_min_c = $FanMinC; oc_max_mhz = $ocMaxApplied; preset = $Preset; source = $src; max_mhz = $MaxMhz; target_c = $TargetC; fan_c = $FanTargetC
  cpu_max = $CpuMaxPercent; cpu_boost = $CpuBoost; cpu_high_c = $CpuHighC; cpu_low_c = $CpuLowC; guard_c = $GuardC; smu_temp_limit_c = $SmuTempLimitC; pause_bridge = [bool]$PauseBridgeOnGpu
  guard_raised_from = $(if ($guardWanted -ne $GuardC) { $guardWanted } else { $null }); boost_before = $origBoost; oc_fmax_mhz = $OcFmaxMhz
  fan_clamped_from = $(if ($fanWanted -ne $FanTargetC) { $fanWanted } else { $null }) })
$boostOn = $false
$bapmBoost = ($DriverHasBapm -and -not $NoBapm -and $Preset -in 'standard', 'oc')   # v1.6.3
W ([ordered]@{ event = 'bapm_plan'; preset = $Preset; driver_has_bapm = $DriverHasBapm; no_bapm = [bool]$NoBapm; no_boost_window = [bool]$NoBoostWindow })   # v1.6.5
$bapmMark = Join-Path (Split-Path -Parent $Log) 'bapm-boot.txt'   # v1.6.10
$bootId = Get-BootId
$bapmWanted = $bapmBoost   # v1.6.11: the window follows the preset's plan, not the skip
$bapmKey = "$bootId|$BapmPct"   # v1.10.0: a preset with another GFX weight scale initialises again
$bapmSeen = if ($bootId -and (Test-Path $bapmMark)) { (Get-Content $bapmMark -Raw -EA SilentlyContinue) -replace '\s', '' } else { '' }
if ($bapmBoost -and $bootId -and ($bapmSeen -eq $bapmKey -or ($bapmSeen -eq $bootId -and $BapmPct -eq 100))) {   # v1.10.0: old marker = stock weights
  W ([ordered]@{ event = 'bapm_skip'; reason = 'already initialised in this boot'; boot = $bootId }); $bapmBoost = $false
}
if ($bapmBoost) {   # v1.6.3: BAPM weights exactly as PS5 Linux mp1_init, once per boot (v1.6.10), before the boost window
  try { if ($BapmPct -lt 100 -and ($LoadedPs5Pwr.caps -band 0x800)) {   # v1.10.0: GFX CAC weights scaled (ps5pwr op 3)
          $bs = & $Driver -BapmGfxPct $BapmPct | ConvertFrom-Json; $q0 = try { & $Driver -GfxClk | ConvertFrom-Json } catch { $null }
          $ba = [pscustomobject]@{ bapm = [pscustomobject]@{ status = $bs.status; gfx_pct = $BapmPct }; gfxclk = $q0 }
        } else { $ba = & $Driver -BapmInit | ConvertFrom-Json }
        W ([ordered]@{ event = $(if ($ba.bapm.status -eq 0) { 'bapm_init' } else { 'bapm_init_failed' }); gfx_pct = $BapmPct; result = $ba })
        if ($ba.bapm.status -eq 0 -and $bootId) { Set-Content -Path $bapmMark -Value $bapmKey -Encoding ASCII }
        # v1.8.1: BapmInit calls UniversalModeExit which drops SMU gfxclk to 2000 MHz. Update $gpuSet from the real
        # post-BAPM clock and immediately restore $MaxMhz so standard/oc do not stay stuck at 1994 MHz for the whole boot.
        if ($gpu -and $ba.gfxclk -and $ba.gfxclk.status -eq 0 -and [int]$ba.gfxclk.mhz -gt 0) {
          $gpuSet = [int]$ba.gfxclk.mhz
          $bootMhz = if ($IdleMhz -gt 0) { $IdleMhz } else { $MaxMhz }
          if ($gpuSet -ne $bootMhz) {
            $r0 = Request-Gpu $bootMhz
            if ($r0 -and $r0.request.status -eq 0) { W ([ordered]@{ event = 'gpu_restore_post_bapm'; from = $gpuSet; to = $bootMhz; readback = $r0.readback.mhz }); $gpuSet = $bootMhz; $limit = [double]$MaxMhz }
          }
        } }
  catch { W ([ordered]@{ event = 'bapm_init_error'; error = $_.Exception.Message }) }
}
$holdWanted = ($Preset -eq 'oc' -and $Hold -and $DriverHasHold -and -not $NoHold -and -not $DriverHasBridge)   # v1.6.13; v1.6.15: opt-in -Hold
$autoWin = ($DriverHasCpb -and $DriverHasBoost -and $WinMode -in 'cpu', 'always' -and -not $NoAutoWindow -and -not $holdWanted -and -not $DriverHasBridge)   # v1.9.0; v1.10.0 WinMode
$cpuCtr = $null; try { $cpuCtr = New-Object Diagnostics.PerformanceCounter('Processor Information', '% Processor Time', '_Total'); [void]$cpuCtr.NextValue() } catch { try { $cpuCtr = New-Object Diagnostics.PerformanceCounter('Processor', '% Processor Time', '_Total'); [void]$cpuCtr.NextValue() } catch { $cpuCtr = $null } }   # time, not Utility (Utility scales with clock / 1596 MHz nominal: 2x at boost)
$cpuPerfCtr = $null; try { $cpuPerfCtr = New-Object Diagnostics.PerformanceCounter('Processor Information', '% Processor Performance', '_Total'); [void]$cpuPerfCtr.NextValue() } catch { $cpuPerfCtr = $null }
$cpuLow = 0; $gpuIdle = ($IdleMhz -gt 0); $gpuQuiet = 0; $gpuWakeTicks = 0
function Enter-BoostWin {   # v1.11.1: the window ceiling follows the hardware (PS5 Pro GPU 2350)
  if ($isPs5Pro -and ($LoadedPs5Pwr.caps -band 0x400)) {
    $bw = try { & $Driver -BoostWindow $stockGpuMax 3500 | ConvertFrom-Json } catch { $null }
    if (-not ($bw -and $bw.result.status -eq 0 -and $bw.result.resp -eq 1)) { $script:autoWin = $false; W ([ordered]@{ event = 'auto_window_pro_refused'; gpu_max = $stockGpuMax; result = $bw }) }
    return $bw
  }
  if ($isPs5Pro) { $script:autoWin = $false; W ([ordered]@{ event = 'auto_window_pro_refused'; reason = 'ps5pwr without caps 0x400'; gpu_max = $stockGpuMax }); return $null }
  try { & $Driver -BoostEnter | ConvertFrom-Json } catch { $null }
}
$awHigh = 0; $awLow = 0; $awLast = Get-Date
$brHigh = 0; $brLow = 0; $brLast = Get-Date; $brPaused = $false   # v1.12.0
W ([ordered]@{ event = 'cpu_bridge'; enabled = [bool]$DriverHasBridge; cpu_max_mhz = $(if ($DriverHasBridge) { $BridgeCpuMhz } else { $null }); gpu_max_mhz = $MaxMhz; plan_cpu_max = $CpuMaxPercent })
W ([ordered]@{ event = 'auto_window_plan'; enabled = $autoWin; mode = $WinMode; idle_mhz = $IdleMhz; bapm_pct = $BapmPct; cpu_counter = [bool]$cpuCtr; driver_has_cpb = [bool]$DriverHasCpb; driver_has_boost = [bool]$DriverHasBoost; preset = $Preset })
if ($holdWanted -and (Test-BoostMark)) {
  W ([ordered]@{ event = 'oc_hold_skip'; reason = 'boost window already opened in this boot' }); $holdWanted = $false; $boostOn = $true
} elseif ($holdWanted -or ($Preset -eq 'oc' -and $OcBoost) -or ($bapmWanted -and -not $NoBoostWindow) -or ($autoWin -and $WinMode -eq 'always')) {   # v1.9.0: auto window starts open; v1.10.0: only Performance   # v1.6.5: -NoBoostWindow = BAPM only
   # v1.3.8: every start (the SMU forgets the window on reboot); v1.6.3: also standard; v1.6.13: oc = HOLD once per boot
  try {
    $b = if ($holdWanted) { & $Driver -BoostEnterHold | ConvertFrom-Json } else { Enter-BoostWin }   # v1.11.1
    $boostOn = ($b.result.status -eq 0 -and $b.result.resp -eq 1)
    if ($boostOn -and $gpu) { $gpuSet = -1 }   # v1.10.0: the entry resets the GFXCLK request to 2000
    if ($boostOn -and $bootId) { Set-Content -Path $boostMark -Value $bootId -Encoding ASCII }   # v1.6.11
    W ([ordered]@{ event = $(if ($boostOn) { $(if ($holdWanted) { 'oc_hold_enter' } else { 'oc_boost_enter' }) } else { 'oc_boost_refused' }); result = $b })
    if ($boostOn -and $FanMinC -gt 50) {
      # BoostEnter is supported by v1.8/v1.8.1 too; it does not prove FAN_SET accepts 50 C.
      # Keep the 60 C clamp unless the loaded image hash above identifies v1.8.2.
      W ([ordered]@{ event = 'fan_range_unproven'; fan_min_c = $FanMinC; fan_c = $FanTargetC; ps5pwr = $LoadedPs5Pwr })
    }
  } catch { W ([ordered]@{ event = 'oc_boost_error'; error = $_.Exception.Message }) }
}
if ($SmuTempLimitC -ge 70 -and $DriverHasTmax) { [void](Set-SmuTempLimits $SmuTempLimitC $SmuTempLimitC "preset_$Preset") }   # v1.19.4: applied after BAPM/window init
if ($OcFmaxMhz -gt 0) {   # optional OC step (off by default); only if the driver script has the switch
  if ((Get-Command $Driver).Parameters.ContainsKey('SetGfxFmax')) {
    try { $o = & $Driver -SetGfxFmax $OcFmaxMhz | ConvertFrom-Json; W ([ordered]@{ event = 'oc_fmax'; mhz = $OcFmaxMhz; result = $o }) }
    catch { W ([ordered]@{ event = 'oc_fmax_error'; mhz = $OcFmaxMhz; error = $_.Exception.Message }) }
  } else { W ([ordered]@{ event = 'oc_fmax_unsupported'; mhz = $OcFmaxMhz; driver = $Driver }) }
}
W ([ordered]@{ event = 'start'; driver = $Driver; gpu_control = $gpu; gpu_now_mhz = $gpuSet; target_c = $TargetC; max_mhz = $MaxMhz; fan_c = $FanTargetC ; ps5pwr = $LoadedPs5Pwr; driver_has_hold = $DriverHasHold; driver_has_bapm = $DriverHasBapm })   # v1.6.14
if ($LoadedPs5Pwr.staged_not_loaded -or ($LoadedPs5Pwr.caps_source -eq 'ioctl' -and $LoadedPs5Pwr.hash_matches -eq $false)) { W ([ordered]@{ event = 'driver_mismatch'; ps5pwr = $LoadedPs5Pwr; note = 'file at ImagePath and loaded driver differ - restart (cold start) after a driver update' }) }
# v1.7.0: real OC (only oc preset, only ps5pwr 1.14.0 + CLI v1.14, only with registry values)
$OcGfxMhz = Get-OcSetting 'OcGfxMhz'; $OcGfxMv = Get-OcSetting 'OcGfxMv'; $OcCpuBoostMhz = Get-OcSetting 'OcCpuBoostMhz'; $OcCpuVidScale = Get-OcSetting 'OcCpuVidScale'
$ocCli = (Get-Command $Driver).Parameters.ContainsKey('ForceGfxFreq')
$ocWanted = ($Preset -eq 'oc' -and ($OcGfxMhz -gt 0 -or $OcCpuBoostMhz -gt 0 -or $OcCpuVidScale -lt 0))
W ([ordered]@{ event = 'oc_plan'; wanted = $ocWanted; driver_has_oc = $DriverHasOc; cli_has_oc = $ocCli; gfx_mhz = $OcGfxMhz; gfx_mv = $OcGfxMv; cpu_boost_mhz = $OcCpuBoostMhz; cpu_vid_scale = $OcCpuVidScale })
$ocGpu = $false; $ocCur = 0; $ocDead = $false; $lastOcUp = [datetime]::MinValue; $ocHanded = $null
if ($ocWanted -and $DriverHasOc -and $ocCli) {
  if ($OcGfxMhz -gt 0 -and ($OcGfxMhz -lt 2231 -or $OcGfxMhz -gt 2600)) { W ([ordered]@{ event = 'oc_refused'; reason = 'OcGfxMhz must be 2231..2600'; gfx_mhz = $OcGfxMhz }); $OcGfxMhz = 0 }
  if ($OcGfxMv -ne 0 -and ($OcGfxMv -lt 700 -or $OcGfxMv -gt 1129)) { W ([ordered]@{ event = 'oc_refused'; reason = 'OcGfxMv must be 700..1129'; gfx_mv = $OcGfxMv }); $OcGfxMv = 0 }
  $ocKey = "$OcGfxMhz/$OcGfxMv/$OcCpuBoostMhz/$OcCpuVidScale"
  if ((Test-OcMark) -and ((Get-Content $ocMark -EA SilentlyContinue | Select-Object -Skip 1 -First 1) -eq $ocKey)) {
    W ([ordered]@{ event = 'oc_skip'; reason = 'applied in this boot'; key = $ocKey }); $ocGpu = ($OcGfxMhz -gt 0); $ocCur = $OcGfxMhz
  } else {
    $res = [ordered]@{}
    try {
      if ($OcGfxMhz -gt 0) {
        $a = @{ ForceGfxFreq = $OcGfxMhz }; if ($OcGfxMv -gt 0) { $a.ForceGfxVid = $OcGfxMv }   # the CLI sends the voltage first, then the clock
        $res.gpu = & $Driver @a | ConvertFrom-Json
        $ocGpu = ($res.gpu.force_gfx_freq.status -eq 0 -and ($OcGfxMv -eq 0 -or $res.gpu.force_gfx_vid.status -eq 0)); if ($ocGpu) { $ocCur = $OcGfxMhz }
      }
      if ($OcCpuBoostMhz -gt 0 -or $OcCpuVidScale -lt 0) {
        $a = @{}; if ($OcCpuVidScale -lt 0) { $a.CpuVidScale = $OcCpuVidScale }; if ($OcCpuBoostMhz -gt 0) { $a.SetCpuBoostMax = $OcCpuBoostMhz }
        $res.cpu = & $Driver @a | ConvertFrom-Json
      }
    } catch { $res.error = $_.Exception.Message }
    $bootIdOc = Get-BootId
    if ($bootIdOc) { Set-Content -Path $ocMark -Value @($bootIdOc, $ocKey) -Encoding ASCII }   # set even after a partial result: the way back runs
    W ([ordered]@{ event = 'oc_force'; gpu_forced = $ocGpu; mhz = $ocCur; mv = $OcGfxMv; result = $res })
  }
} elseif ($ocWanted) { W ([ordered]@{ event = 'oc_unavailable'; driver_has_oc = $DriverHasOc; cli_has_oc = $ocCli; driver = $Driver }) }
if ($DriverFanCurve) { $fanOk = $false; W ([ordered]@{ event = 'fan_driver_curve'; ps5pwr = $LoadedPs5Pwr }) }   # v1.8.0: no fan target writes
else { $fanOk = Set-Fan }
$lastFan = Get-Date; $lastSample = Get-Date
$fanPoll = ($FanPollSeconds -gt 0); $lastFanPoll = [datetime]::MinValue; $fanErr = 0
$lastGfxMeas = [datetime]::MinValue   # v1.6.5
$hist = New-Object System.Collections.Generic.List[double]
try {
while ($true) {
  $loopSw = [Diagnostics.Stopwatch]::StartNew()
  try { $raw = [double](& $Driver -Thermal | ConvertFrom-Json).celsius } catch { W ([ordered]@{ event = 'tctl_error'; error = $_.Exception.Message }); $hist.Clear(); Start-Sleep -Seconds 10; continue }   # stale samples out
  $hist.Add($raw); if ($hist.Count -gt 3) { $hist.RemoveAt(0) }
  $sorted = @($hist | Sort-Object); $t = if ($sorted.Count -eq 2) { ($sorted[0] + $sorted[1]) / 2 } else { $sorted[[int][Math]::Floor($sorted.Count / 2)] }   # median of 3 (warm-up: 1 value / mean of 2)
  if ($DriverHasTmax -and $script:smuTempApplied -and $script:smuTempApplied[0] -gt 85 -and $t -ge ($GuardC - 3)) {
    [void](Set-SmuTempLimits 85 85 'guard')   # v1.19.4: thermal safety valve pulls SMU Tmax back to stock 85 C
  }
  if ($ocGpu) {   # v1.7.0: forced clock instead of the RequestGfxclk regulator
    if ($t -ge $GuardC - 3) {
      $ox = Exit-Oc 'guard'; $ocGpu = $false; $ocDead = $true; $ocHanded = $null
      W ([ordered]@{ event = 'oc_unforce'; reason = 'guard'; tctl_c = $t; guard_c = $GuardC; mhz = $ocCur; result = $ox })
    } elseif ($t -ge $TargetC) {
      if ($ocCur -gt $stockGpuMax) {
        $to = [Math]::Max($stockGpuMax, $ocCur - 25); $r = try { & $Driver -ForceGfxFreq $to | ConvertFrom-Json } catch { $null }
        W ([ordered]@{ event = 'oc_back'; tctl_c = $t; from = $ocCur; to = $to; status = $r.force_gfx_freq.status; readback = $r.gfxclk_after.mhz }); if ($r -and $r.force_gfx_freq.status -eq 0) { $ocCur = $to }
      } else {
        $r = try { & $Driver -Unforce | ConvertFrom-Json } catch { $null }; $ocGpu = $false; $ocHanded = Get-Date
        W ([ordered]@{ event = 'oc_unforce'; reason = 'target'; tctl_c = $t; mhz = $ocCur; status = $r.unforce.status })
      }
    } elseif ($t -le $TargetC - 4 -and $ocCur -lt $OcGfxMhz -and ((Get-Date) - $lastOcUp).TotalSeconds -ge 10) {
      $to = [Math]::Min($OcGfxMhz, $ocCur + 25); $r = try { & $Driver -ForceGfxFreq $to | ConvertFrom-Json } catch { $null }; $lastOcUp = Get-Date
      W ([ordered]@{ event = 'oc_up'; tctl_c = $t; from = $ocCur; to = $to; status = $r.force_gfx_freq.status }); if ($r -and $r.force_gfx_freq.status -eq 0) { $ocCur = $to }
    }
  } elseif ($ocHanded -and -not $ocDead -and $t -le $TargetC - 4 -and ((Get-Date) - $ocHanded).TotalSeconds -ge 30) {
    # handed back at the target, cool again for 30 s: force the stock clock (2230 Fat/Slim, 2350 Pro) and climb with oc_up
    $r = try { & $Driver -ForceGfxFreq $stockGpuMax | ConvertFrom-Json } catch { $null }
    if ($r -and $r.force_gfx_freq.status -eq 0) { $ocGpu = $true; $ocCur = $stockGpuMax; $ocHanded = $null; $lastOcUp = Get-Date }
    else { $ocHanded = Get-Date }
    W ([ordered]@{ event = 'oc_force'; reason = 'resume'; tctl_c = $t; mhz = $stockGpuMax; status = $r.force_gfx_freq.status })
  } elseif (-not $ocDead -and (Test-OcMark) -and $t -ge $GuardC - 3) {   # CPU-only OC (or GPU handed back): the guard rule still holds
    $ox = Exit-Oc 'guard'; $ocDead = $true; W ([ordered]@{ event = 'oc_unforce'; reason = 'guard'; tctl_c = $t; guard_c = $GuardC; result = $ox })
  }
  if ($gpu -and -not $ocGpu) {
    $err = $TargetC - $t; if ([Math]::Abs($err) -le $TempDeadbandC) { $err = 0 }
    if ($err -lt 0 -and $raw -lt $TargetC) { $err = 0 }   # v1.14.1: never throttle GPU further while live Tctl is already cooling below TargetC
    $limit = [Math]::Max($MinMhz, [Math]::Min($MaxMhz, $limit + $err * $GainMhzPerC))
    $want = if ($limit -ge $MaxMhz) { $MaxMhz } else { [int]([Math]::Floor($limit / 25) * 25) }
    $capMhz = if ($gpuIdle -and $IdleMhz -gt 0) { [Math]::Min($want, $IdleMhz) } else { $want }   # v1.10.0: idle clock
    $want = $capMhz
    if ([Math]::Abs($want - $gpuSet) -ge $DeadbandMhz -or ($want -eq $MaxMhz -and $gpuSet -ne $MaxMhz) -or ($gpuIdle -and $want -ne $gpuSet)) {
      $r = Request-Gpu $want
      if ($r -and $r.request.status -eq 0) { W ([ordered]@{ event = 'gpu_set'; tctl_c = $t; tctl_raw_c = $raw; from = $gpuSet; to = $want; readback = $r.readback.mhz }); $gpuSet = $want }
      elseif ($r) { W ([ordered]@{ event = 'gpu_refused'; tctl_c = $t; mhz = $want; status = $r.request.status; resp = $r.request.resp; poisoned = $r.request.poisoned }); if ($r.request.poisoned) { $gpu = $false } }
    }
  }
  $newCpu = $cpu
  if ($t -ge $CpuHighC -and $raw -ge $CpuHighC) {
    $script:cpuHotTicks = [int]$script:cpuHotTicks + 1
    if ($script:cpuHotTicks -ge 2 -and $cpu -gt $CpuMinPercent) { $newCpu = [Math]::Max($CpuMinPercent, $cpu - 10) }
  } else {
    $script:cpuHotTicks = 0
    if ($raw -le $CpuLowC -and $cpu -lt $CpuMaxPercent) { $newCpu = $CpuMaxPercent }   # v1.14.1: instant CPU recovery once live Tctl cools <= CpuLowC
  }
  if ($newCpu -ne $cpu) { W ([ordered]@{ event = 'cpu_max'; tctl_c = $t; tctl_raw_c = $raw; from = $cpu; to = $newCpu; user_max = $script:UserCpuMax }); $cpu = $newCpu; Update-CpuMax }
  if (((Get-Date) - $lastPlanPoll).TotalSeconds -ge 10) {   # v1.13.0: user plan value + Windows power mode
    $lastPlanPoll = Get-Date
    $pv = Get-PlanCpuMax
    if ($null -ne $pv -and $pv -ne $script:PlanWritten) { W ([ordered]@{ event = 'cpu_plan_user'; from = $script:UserCpuMax; to = $pv }); $script:UserCpuMax = $pv; $script:PlanWritten = $pv; Save-PlanState; Update-CpuMax }
    if ($DriverHasBridge) {
      $mc = Get-PowerModeCap
      if ($mc -ne $modeCap) {
        $eff = if ($mc -gt 0) { [Math]::Min($BridgeCpuMhz, $mc) } else { $BridgeCpuMhz }
        Set-BridgeReg 'BridgeCpuMaxMhz' $eff; W ([ordered]@{ event = 'cpu_power_mode'; cap_mhz = $mc; bridge_cpu_max_mhz = $eff }); $modeCap = $mc }
    }
  }
  # v1.6.7 proportional fan on raw Tctl (v1.6.6 was too slow: Tctl rose 70 -> 97 C in 5 s under a sudden full load while the
  # EMC servo still saw 72 C). Every poll: wanted EMC target = preset - 1.5 * (Tctl_raw - (TargetC - 12)), clamped to
  # [55 .. preset]. Going down (more fan) is applied at once; going up (quieter) by 1 C per 6 s at most.
  if ($fanOk) {
    $tFan = [Math]::Max($raw, $t)
    $ideal = [int][Math]::Round($FanTargetPreset - 1.5 * [Math]::Max(0, $tFan - ($TargetC - 12)))
    $ideal = [Math]::Max($FanFloorC, [Math]::Min($FanTargetPreset, $ideal))
    $fanWant = $FanTargetC
    if ($ideal -lt $FanTargetC) { $fanWant = $ideal }
    elseif ($ideal -gt $FanTargetC -and ((Get-Date) - $lastFanAdj).TotalSeconds -ge 6) { $fanWant = $FanTargetC + 1 }
    if ($fanWant -ne $FanTargetC) {
      $from = $FanTargetC; $FanTargetC = $fanWant; $fanOk = Set-Fan; $lastFan = Get-Date; $lastFanAdj = Get-Date
      W ([ordered]@{ event = 'fan_adjust'; tctl_c = $t; tctl_raw_c = $raw; from = $from; to = $FanTargetC; ideal = $ideal; preset_c = $FanTargetPreset })
    }
  }
  if ($fanPoll -and ((Get-Date) - $lastFanPoll).TotalSeconds -ge $FanPollSeconds) {   # v1.4.0 fan telemetry
    $lastFanPoll = Get-Date
    try {
      $fs = & $Driver -Fan | ConvertFrom-Json
      if ($null -ne $fs.duty_percent) {
        W ([ordered]@{ event = 'fan_status'; duty_percent = $fs.duty_percent; zone0_mainsoc = $fs.temps_c.zone0_mainsoc; zone1 = $fs.temps_c.zone1
          zone2 = $fs.temps_c.zone2; zone3 = $fs.temps_c.zone3; sensor18 = $fs.temps_c.sensor18; target_c = $fs.target_c; tctl_c = $t })
      } else { W ([ordered]@{ event = 'fan_status_unsupported'; error = $fs.fan_status_error; driver = $Driver }); $fanPoll = $false }
    } catch { W ([ordered]@{ event = 'fan_status_error'; error = $_.Exception.Message }); $fanErr++; if ($fanErr -ge 5) { $fanPoll = $false } }
  }
  if (((Get-Date) - $lastSample).TotalSeconds -ge 60) {
    $brCeil = $null; $brIdx = $null; $brUpd = $null; $brRc = $null; $brRstRc = $null; $cpuPerfPct = $null; $cpuEstMhz = $null
    try {
      $bp = Get-ItemProperty -LiteralPath 'HKLM:\SYSTEM\CurrentControlSet\Services\ps5pwr\Parameters' -Name CpuBridgeCeiling, CpuBridgeMinIdx, CpuCorePstateUpdates, CpuBridgeLastRc, CpuCorePstateResetRc -ErrorAction SilentlyContinue
      if ($bp) {
        if ($null -ne $bp.CpuBridgeCeiling) { $brCeil = [int]$bp.CpuBridgeCeiling }
        if ($null -ne $bp.CpuBridgeMinIdx) { $brIdx = [int]$bp.CpuBridgeMinIdx }
        if ($null -ne $bp.CpuCorePstateUpdates) { $brUpd = [int]$bp.CpuCorePstateUpdates }
        if ($null -ne $bp.CpuBridgeLastRc) { $brRc = [int]$bp.CpuBridgeLastRc }
        if ($null -ne $bp.CpuCorePstateResetRc) { $brRstRc = [int]$bp.CpuCorePstateResetRc }
      }
    } catch { }
    if ($cpuPerfCtr) {
      try {
        $pv = [double]$cpuPerfCtr.NextValue()
        if ($pv -gt 0) { $cpuPerfPct = [int][Math]::Round($pv); $cpuEstMhz = [int][Math]::Round($pv * 15.96) }
      } catch { }
    }
    W ([ordered]@{ event = 'sample'; tctl_c = $t; tctl_raw_c = $raw; gpu_mhz = $gpuSet; cpu_max = $cpu; cpu_bridge_mhz = $brCeil; cpu_min_pstate = $brIdx; cpu_pstate_updates = $brUpd; cpu_last_rc = $brRc; cpu_reset_rc = $brRstRc; cpu_perf_pct = $cpuPerfPct; cpu_est_mhz = $cpuEstMhz; oc_mhz = $(if ($ocGpu) { $ocCur } else { $null }) })
    $lastSample = Get-Date
  }
  if (-not $DriverFanCurve -and ((Get-Date) - $lastFan).TotalSeconds -ge ($(if ($fanOk) { 600 } else { 30 }))) { $fanOk = Set-Fan; $lastFan = Get-Date }
  $g = Get-KmdGfx   # v1.10.0: every poll (2 s) for the load decisions, logged every GfxMeasuredSeconds
  if ($g -and $GfxMeasuredSeconds -gt 0 -and ((Get-Date) - $lastGfxMeas).TotalSeconds -ge $GfxMeasuredSeconds) {   # v1.6.5
    $lastGfxMeas = Get-Date; $gl = [ordered]@{}; foreach ($k in $g.Keys) { $gl[$k] = $g[$k] }; $gl['event'] = 'gfx_measured'; $gl['tctl_c'] = $t; W $gl }
  if ($g -and $null -ne $g.gfx_busy_permille) {
    $bp = [int]$g.gfx_busy_permille
    $cpuPct = if ($cpuCtr) { try { [double]$cpuCtr.NextValue() } catch { -1 } } else { -1 }
    if ($DriverHasBridge -and $Preset -eq 'oc') {   # v1.19.4: PROCTHROTTLEMIN=100 + BridgeGpuMinMhz=$MaxMhz under load, 5/500 on idle
      $ocLoadNow = ($bp -ge 80) -or ($cpuPct -ge 45) -or [bool]$script:vrActive
      if ($ocLoadNow) {
        $script:ocLowTicks = 0
        if ($script:pminActive -ne 100) {
          Set-CpuMin 100
          if (-not $PauseBridgeOnGpu -and -not $brPaused) { Set-BridgeReg 'BridgeGpuMinMhz' $MaxMhz }
        }
      } elseif ($bp -lt 50 -and $cpuPct -ge 0 -and $cpuPct -lt 20 -and -not $script:vrActive) {
        $script:ocLowTicks = [int]$script:ocLowTicks + 1
        if ($script:ocLowTicks -ge 15 -and $script:pminActive -ne 5) {
          Set-CpuMin 5
          Set-BridgeReg 'BridgeGpuMinMhz' 500
        }
      } else {
        $script:ocLowTicks = 0
      }
    }
    # v1.14.0 (PSWloader v1.3.3, PCVR / VR): detect active VR compositor/runtime/streamer every ~10 s for zero-stutter 90/120 Hz frame pacing
    if (-not $script:vrCheckAt -or ((Get-Date) - $script:vrCheckAt).TotalSeconds -ge 10) {
      $script:vrCheckAt = Get-Date
      $vrNames = @('vrcompositor', 'vrserver', 'vrmonitor', 'OVRServer_x64', 'VirtualDesktop.Streamer', 'alvr_dashboard', 'alvr_launcher', 'Monado', 'psvr2')
      $vrProcs = @(Get-Process -ErrorAction SilentlyContinue | Where-Object { $vrNames -contains $_.ProcessName })
      $vrNow = ($vrProcs.Count -gt 0)
      if ($vrNow -ne [bool]$script:vrActive) {
        $script:vrActive = $vrNow
        W ([ordered]@{ event = 'vr_mode'; active = $vrNow; procs = @($vrProcs | ForEach-Object { $_.ProcessName } | Select-Object -Unique); tctl_c = $t })
      }
      if ($vrNow) {
        foreach ($vp in $vrProcs) {
          if ($vp.ProcessName -in @('vrcompositor', 'vrserver', 'OVRServer_x64', 'VirtualDesktop.Streamer', 'alvr_dashboard')) {
            try { if ($vp.PriorityClass -eq 'Normal') { $vp.PriorityClass = 'AboveNormal' } } catch { }
          }
        }
      }
    }
    if ($IdleMhz -gt 0 -and $gpu) {   # v1.19.2: desktop idle stays 0.2-0.9% (2-9 permille); wake instantly >=7.5% (or 2 ticks >=4.5%), 36 s <4% hold, 6 s pure CPU fast-idle
      $wakeNow = if ($script:vrActive) { 0 } elseif ($cpuPct -ge 50) { 250 } else { 75 }
      $wakeSust = if ($script:vrActive) { 0 } elseif ($cpuPct -ge 50) { 180 } else { 45 }
      if ($gpuIdle) {
        if ($bp -ge $wakeNow) { $gpuWakeTicks = 2 }
        elseif ($bp -ge $wakeSust) { $gpuWakeTicks++ }
        else { $gpuWakeTicks = 0 }
        if ($gpuWakeTicks -ge 2) {
          $gpuIdle = $false; $gpuQuiet = 0; $gpuWakeTicks = 0
          $rWake = Request-Gpu $MaxMhz
          if ($rWake -and $rWake.request.status -eq 0) { $gpuSet = $MaxMhz; $limit = [double]$MaxMhz }
          W ([ordered]@{ event = 'gpu_dpm'; state = 'active'; gfx_busy_permille = $bp; vr = [bool]$script:vrActive; to = $MaxMhz; readback = $(if ($rWake) { $rWake.readback.mhz } else { $null }) })
        }
      }
      elseif (-not $script:vrActive -and $bp -lt 150 -and $cpuPct -ge 50) {
        $gpuQuiet++
        if ($gpuQuiet -ge 3) {
          $gpuIdle = $true; $gpuWakeTicks = 0
          W ([ordered]@{ event = 'gpu_dpm'; state = 'idle_cpu_load'; gfx_busy_permille = $bp; cpu_pct = [Math]::Round($cpuPct, 1); to = $IdleMhz })
        }
      }
      elseif (-not $script:vrActive -and $bp -lt 40) {
        $gpuQuiet++
        if ($gpuQuiet -ge 18) {
          $gpuIdle = $true; $gpuWakeTicks = 0
          W ([ordered]@{ event = 'gpu_dpm'; state = 'idle'; gfx_busy_permille = $bp; to = $IdleMhz })
        }
      }
      else { $gpuQuiet = 0; $gpuWakeTicks = 0 }
    }
    if ($autoWin) {   # v1.9.0 / v1.10.0: boost window follows the load
      if ($bp -ge 900) { $awHigh++; $awLow = 0 } elseif ($bp -lt 750) { $awLow++; $awHigh = 0 } else { $awHigh = 0; $awLow = 0 }
      if ($WinMode -eq 'cpu') { if ($cpuPct -ge 0 -and $cpuPct -lt 8) { $cpuLow++ } else { $cpuLow = 0 } }
      $cpuBusy = ($WinMode -eq 'always') -or ($cpuPct -ge 15)
      if (((Get-Date) - $awLast).TotalSeconds -ge 15) {
        $why = if ($awHigh -ge 2) { 'gpu_saturated' } elseif ($WinMode -eq 'cpu' -and $cpuLow -ge 15) { 'cpu_idle' } else { '' }
        if ($boostOn -and $why) {
          try { & $Driver -BoostExit | Out-Null } catch { }
          $boostOn = $false; Remove-Item $boostMark -EA SilentlyContinue; $awLast = Get-Date
          $back = if ($gpuIdle -and $IdleMhz -gt 0) { $IdleMhz } elseif ($gpuSet -gt 0) { $gpuSet } else { $MaxMhz }
          $r = if ($gpu) { Request-Gpu $back } else { $null }; if ($r -and $r.request.status -eq 0) { $gpuSet = $back }   # the exit drops GFXCLK to ~2000
          W ([ordered]@{ event = 'auto_window_off'; reason = $why; gfx_busy_permille = $bp; cpu_pct = [Math]::Round($cpuPct, 1); tctl_c = $t; gpu_request = $back; readback = $r.readback.mhz })
        } elseif (-not $boostOn -and $awLow -ge 2 -and $cpuBusy) {
          $b = Enter-BoostWin   # v1.11.1
          $boostOn = ($b -and $b.result.status -eq 0 -and $b.result.resp -eq 1); $awLast = Get-Date; $cpuLow = 0
          if ($boostOn) { $gpuSet = -1 }   # v1.10.0: UniversalModeEntry resets the GFXCLK request to 2000 -> the regulator requests again next poll
          if ($boostOn -and $bootId) { Set-Content -Path $boostMark -Value $bootId -Encoding ASCII }
          W ([ordered]@{ event = 'auto_window_on'; gfx_busy_permille = $bp; cpu_pct = [Math]::Round($cpuPct, 1); tctl_c = $t; ok = $boostOn })
        }
      }
    }
    if ($DriverHasBridge) {   # v1.14.5 (#105): debounce idle-cap wake so our own powercfg.exe spawns never cause a 25s/5s WM_POWERBROADCAST oscillation storm
      $effCpuMax = if ($modeCap -gt 0) { [Math]::Min($BridgeCpuMhz, $modeCap) } else { $BridgeCpuMhz }
      $idleCpuCeil = if ($Preset -eq 'efficiency') { 800 } else { 1000 }
      $capAge = if ($script:cpuIdleCapAt) { ((Get-Date) - $script:cpuIdleCapAt).TotalSeconds } else { 999 }
      $gpuWake = ($script:vrActive -or $bp -ge 55)
      if ($Preset -ne 'efficiency') {   # rev1: Performance never idle-caps the CPU (Roblox ~6-10 % CPU / YouTube stayed at 1000 MHz + boost off); lift a leftover cap once
        $script:cpuIdleTicks = 0; $script:cpuWakeTicks = 0
        if ($script:cpuIdleCapped) {
          Set-BridgeReg 'BridgeCpuMaxMhz' $effCpuMax
          if ($CpuBoost -ge 0) {
            powercfg /setacvalueindex scheme_current sub_processor PERFBOOSTMODE $CpuBoost | Out-Null
            powercfg /setdcvalueindex scheme_current sub_processor PERFBOOSTMODE $CpuBoost | Out-Null
          }
          $script:cpuIdleCapped = $false; Update-CpuMax
          W ([ordered]@{ event = 'cpu_idle_wake'; reason = 'preset_perf'; bridge_cpu_max_mhz = $effCpuMax })
        }
      } elseif ($gpuWake -or ($cpuPct -ge 12 -and (-not $script:cpuIdleCapped -or $capAge -ge 10))) {
        $script:cpuIdleTicks = 0
        if ($script:cpuIdleCapped) {
          $script:cpuWakeTicks = [int]$script:cpuWakeTicks + 1
          if ($gpuWake -or $cpuPct -ge 25 -or $script:cpuWakeTicks -ge 2) {
            Set-BridgeReg 'BridgeCpuMaxMhz' $effCpuMax
            if ($CpuBoost -ge 0) {
              powercfg /setacvalueindex scheme_current sub_processor PERFBOOSTMODE $CpuBoost | Out-Null
              powercfg /setdcvalueindex scheme_current sub_processor PERFBOOSTMODE $CpuBoost | Out-Null
            }
            $script:cpuIdleCapped = $false; $script:cpuWakeTicks = 0; Update-CpuMax
            W ([ordered]@{ event = 'cpu_idle_wake'; bridge_cpu_max_mhz = $effCpuMax; cpu_pct = [Math]::Round($cpuPct, 1); gfx_busy_permille = $bp })
          }
        }
      } elseif ($bp -lt 45 -and $cpuPct -ge 0 -and $cpuPct -lt 8) {
        $script:cpuWakeTicks = 0
        $script:cpuIdleTicks = [int]$script:cpuIdleTicks + 1
        if (-not $script:cpuIdleCapped -and $script:cpuIdleTicks -ge 12 -and $effCpuMax -gt $idleCpuCeil) {
          Set-BridgeReg 'BridgeCpuMaxMhz' $idleCpuCeil
          powercfg /setacvalueindex scheme_current sub_processor PERFBOOSTMODE 0 | Out-Null
          powercfg /setdcvalueindex scheme_current sub_processor PERFBOOSTMODE 0 | Out-Null
          $idlePct = [Math]::Min($script:UserCpuMax, 40)
          Set-CpuMax $idlePct; $script:PlanWritten = $idlePct; Save-PlanState
          $script:cpuIdleCapped = $true; $script:cpuIdleCapAt = Get-Date; $script:cpuWakeTicks = 0
          W ([ordered]@{ event = 'cpu_idle_cap'; bridge_cpu_max_mhz = $idleCpuCeil; plan_max_pct = $idlePct; cpu_pct = [Math]::Round($cpuPct, 1); gfx_busy_permille = $bp })
        }
      } else {
        $script:cpuWakeTicks = 0
      }
    }
    if ($DriverHasBridge -and $WinMode -ne 'off' -and $PauseBridgeOnGpu) {   # legacy opt-in -PauseBridgeOnGpu (880/620 pause)
      $brPauseThresh = if ($script:vrActive) { 800 } else { 880 }
      $brResumeThresh = if ($script:vrActive) { 600 } else { 620 }
      if ($bp -ge $brPauseThresh) { $brHigh++; $brLow = 0 } elseif ($bp -lt $brResumeThresh) { $brLow++; $brHigh = 0 } else { $brHigh = 0; $brLow = 0 }
      $brElapsed = ((Get-Date) - $brLast).TotalSeconds
      $pureCpuLoad = ($bp -lt 200 -and $cpuPct -ge 55)
      if (-not $brPaused -and $brHigh -ge 3) { Set-BridgeReg 'CpuBridgePause' 1; $brPaused = $true; $brLast = Get-Date; W ([ordered]@{ event = 'bridge_pause'; reason = 'gpu_saturated'; gfx_busy_permille = $bp; tctl_c = $t }) }
      elseif ($brPaused -and (($pureCpuLoad -and $brLow -ge 2) -or ($brLow -ge 8 -and $brElapsed -ge 30))) { Set-BridgeReg 'CpuBridgePause' 0; $brPaused = $false; $brLast = Get-Date; W ([ordered]@{ event = 'bridge_resume'; reason = $(if ($pureCpuLoad) { 'cpu_load' } else { 'gpu_idle' }); gfx_busy_permille = $bp; cpu_pct = [Math]::Round($cpuPct, 1); tctl_c = $t }) }
    } elseif ($DriverHasBridge -and $Preset -eq 'oc' -and $WinMode -ne 'off') {   # v1.19.4: adaptive zero-regression controller
      $brElapsed = ((Get-Date) - $brLast).TotalSeconds
      if (-not $script:gpuSatCpu) { $script:gpuSatCpu = New-Object System.Collections.Generic.List[double] }
      if (-not $brPaused) {
        if (-not $script:vrActive -and $bp -ge 880 -and $cpuPct -ge 0) {
          $script:gpuSatCpu.Add($cpuPct)
          if ($script:gpuSatCpu.Count -gt 6) { $script:gpuSatCpu.RemoveAt(0) }
        } elseif ($bp -lt 700 -or $script:vrActive) {
          $script:gpuSatCpu.Clear()
        }
        $satAvg = if ($script:gpuSatCpu.Count -ge 6) { ($script:gpuSatCpu | Measure-Object -Average).Average } else { 999.0 }
        if ($script:gpuSatCpu.Count -ge 6 -and $satAvg -lt 28.0 -and $brElapsed -ge 20) {
          Set-BridgeReg 'CpuBridgePause' 1
          $brPaused = $true; $brLast = Get-Date; $brHigh = 0; $brLow = 0; $script:gpuSatCpu.Clear()
          if (-not $smuTempExplicit -and $DriverHasTmax -and $SmuTempLimitC -gt 85) { [void](Set-SmuTempLimits 85 85 'adaptive_gpu_bound') }
          W ([ordered]@{ event = 'bridge_pause'; reason = 'adaptive_gpu_bound'; gfx_busy_permille = $bp; cpu_pct = [Math]::Round($cpuPct, 1); cpu_sat_avg = [Math]::Round($satAvg, 1); tctl_c = $t })
        }
      } else {
        if ($script:vrActive -or $bp -lt 700) { $brLow++; $brHigh = 0 }
        elseif ($cpuPct -ge 40.0) { $brHigh++; $brLow = 0 }
        else { $brLow = 0; $brHigh = 0 }
        if (($brLow -ge 4 -and $brElapsed -ge 15) -or ($brHigh -ge 4 -and $brElapsed -ge 20)) {
          $why = if ($brHigh -ge 4) { 'adaptive_cpu_bound' } else { 'adaptive_gpu_idle' }
          Set-BridgeReg 'CpuBridgePause' 0
          if ($script:pminActive -eq 100) { Set-BridgeReg 'BridgeGpuMinMhz' $MaxMhz }
          $brPaused = $false; $brLast = Get-Date; $brHigh = 0; $brLow = 0; $script:gpuSatCpu.Clear()
          if (-not $smuTempExplicit -and $DriverHasTmax -and $SmuTempLimitC -ge 70) { [void](Set-SmuTempLimits $SmuTempLimitC $SmuTempLimitC 'adaptive_balanced') }
          W ([ordered]@{ event = 'bridge_resume'; reason = $why; gfx_busy_permille = $bp; cpu_pct = [Math]::Round($cpuPct, 1); tctl_c = $t })
        }
      }
    }
  }
  # v1.17.0: PswMemGuard — keeps idle RAM <= 1.5 GB and frees maximum RAM/Shared-VRAM on game launch & during gaming
  # without ever killing shell apps or calling MemoryEmptyWorkingSets while a game/VR/CPU load is active.
  if (-not ('PswMemGuard.Native' -as [type])) {
    try {
      Add-Type -Language CSharp -TypeDefinition @'
using System;
using System.Collections.Generic;
using System.Diagnostics;
using System.Runtime.InteropServices;

namespace PswMemGuard {
  [StructLayout(LayoutKind.Sequential, CharSet = CharSet.Auto)]
  public struct MEMSTATUSEX {
    public uint dwLength;
    public uint dwMemoryLoad;
    public ulong ullTotalPhys;
    public ulong ullAvailPhys;
    public ulong ullTotalPageFile;
    public ulong ullAvailPageFile;
    public ulong ullTotalVirtual;
    public ulong ullAvailVirtual;
    public ulong ullAvailExtendedVirtual;
  }
  [StructLayout(LayoutKind.Sequential, Pack = 1)]
  struct TP { public int Count; public long Luid; public int Attr; }

  public static class Native {
    [DllImport("kernel32.dll", SetLastError = true)] static extern bool GlobalMemoryStatusEx(ref MEMSTATUSEX s);
    [DllImport("kernel32.dll")] static extern IntPtr OpenProcess(uint access, bool inherit, int pid);
    [DllImport("kernel32.dll")] static extern bool SetProcessWorkingSetSizeEx(IntPtr h, IntPtr min, IntPtr max, uint flags);
    [DllImport("kernel32.dll")] static extern bool CloseHandle(IntPtr h);
    [DllImport("kernel32.dll")] static extern IntPtr GetCurrentProcess();
    [DllImport("user32.dll")] static extern IntPtr GetForegroundWindow();
    [DllImport("user32.dll")] static extern uint GetWindowThreadProcessId(IntPtr hwnd, out uint pid);
    [DllImport("ntdll.dll")] static extern int NtSetSystemInformation(int infoClass, ref int info, int length);
    [DllImport("advapi32.dll", SetLastError = true)] static extern bool OpenProcessToken(IntPtr p, uint a, out IntPtr t);
    [DllImport("advapi32.dll", SetLastError = true, CharSet = CharSet.Unicode)] static extern bool LookupPrivilegeValue(string s, string n, out long luid);
    [DllImport("advapi32.dll", SetLastError = true)] static extern bool AdjustTokenPrivileges(IntPtr t, bool dis, ref TP tp, int len, IntPtr prev, IntPtr ret);

    static bool s_privInit = false;
    static readonly HashSet<string> SafeBg = new HashSet<string>(StringComparer.OrdinalIgnoreCase) {
      "svchost","explorer","SearchHost","StartMenuExperienceHost","TextInputHost","RuntimeBroker","WmiPrvSE",
      "powershell","msedgewebview2","sihost","taskhostw","dllhost","conhost","ctfmon","MoNotificationUx",
      "CrossDeviceResume","SecurityHealthSystray","OneDrive","ShellExperienceHost","ShellHost","Widgets","WidgetService",
      "ApplicationFrameHost","UserOOBEBroker","backgroundTaskHost","PhoneExperienceHost","TiWorker",
      "TrustedInstaller","CompatTelRunner","MoUsoCoreWorker","SearchIndexer","SearchProtocolHost","SearchFilterHost",
      "mscorsvw","ngen","ngentask","smartscreen","sppsvc",
      "spoolsv","WmiApSrv","dasHost","AggregatorHost","steam","steamservice","steamwebhelper","EpicGamesLauncher","EpicWebHelper","Battle.net","EADesktop","EABackgroundService","upc","GalaxyClient","XboxPcApp","XboxPcAppFT","GamingServices","Discord",
      "fontdrvhost","WUDFHost","SecurityHealthService","DefenderSessionHelper","DefenderAiPlatformHost","NisSrv",
      "cmd","PSWEdition","ps5-powerbutton","winrshost","SearchApp","LockApp"
    };

    static void EnsurePriv() {
      if (s_privInit) return; s_privInit = true;
      IntPtr tok;
      if (OpenProcessToken(GetCurrentProcess(), 0x28u, out tok)) {
        foreach (string pn in new[] { "SeProfileSingleProcessPrivilege", "SeIncreaseQuotaPrivilege" }) {
          long luid;
          if (LookupPrivilegeValue(null, pn, out luid)) {
            TP tp = new TP { Count = 1, Luid = luid, Attr = 2 };
            AdjustTokenPrivileges(tok, false, ref tp, 0, IntPtr.Zero, IntPtr.Zero);
          }
        }
        CloseHandle(tok);
      }
    }

    public static long GetUsedPhysMB() {
      MEMSTATUSEX m = new MEMSTATUSEX { dwLength = (uint)Marshal.SizeOf(typeof(MEMSTATUSEX)) };
      return GlobalMemoryStatusEx(ref m) ? (long)((m.ullTotalPhys - m.ullAvailPhys) / 1048576UL) : 0L;
    }

    public static long GetAvailPhysMB() {
      MEMSTATUSEX m = new MEMSTATUSEX { dwLength = (uint)Marshal.SizeOf(typeof(MEMSTATUSEX)) };
      return GlobalMemoryStatusEx(ref m) ? (long)(m.ullAvailPhys / 1048576UL) : 0L;
    }

    public static void TrimSelfWsOnly() {
      SetProcessWorkingSetSizeEx(GetCurrentProcess(), (IntPtr)(-1), (IntPtr)(-1), 0u);
    }

    public static void TrimSelf() {
      GC.Collect(1, GCCollectionMode.Optimized, false);
      SetProcessWorkingSetSizeEx(GetCurrentProcess(), (IntPtr)(-1), (IntPtr)(-1), 0u);
    }

    public static int TrimIdleBackground(bool gameMode, bool purgeStandby, bool purgeFullIdleStandby) {
      uint fgPid = 0;
      IntPtr fg = GetForegroundWindow();
      if (fg != IntPtr.Zero) GetWindowThreadProcessId(fg, out fgPid);
      int selfPid = Process.GetCurrentProcess().Id;
      long minBytes = gameMode ? (2L * 1024 * 1024) : (3L * 1024 * 1024);
      int trimmed = 0;
      foreach (Process p in Process.GetProcesses()) {
        try {
          if (p.Id <= 4 || p.Id == selfPid) continue;
          if (fgPid != 0 && (uint)p.Id == fgPid && (gameMode || !string.Equals(p.ProcessName, "explorer", StringComparison.OrdinalIgnoreCase))) continue;
          if (!SafeBg.Contains(p.ProcessName)) continue;
          if (p.WorkingSet64 < minBytes) continue;
          IntPtr h = OpenProcess(0x0500u, false, p.Id); // PROCESS_SET_QUOTA | PROCESS_QUERY_LIMITED_INFORMATION
          if (h != IntPtr.Zero) {
            if (SetProcessWorkingSetSizeEx(h, (IntPtr)(-1), (IntPtr)(-1), 0u)) trimmed++;
            CloseHandle(h);
          }
        } catch { }
        finally { try { p.Dispose(); } catch { } }
      }
      EnsurePriv();
      // v1.19.3: NEVER run synchronous MemoryFlushModifiedList or standby purge during gameplay (causes 100-780 ms CPU stalls).
      if (!gameMode) {
        if (purgeStandby || purgeFullIdleStandby) {
          int flushMod = 3; // MemoryFlushModifiedList (desktop idle only)
          try { NtSetSystemInformation(80, ref flushMod, 4); } catch { }
        }
        if (purgeFullIdleStandby) {
          int purgeSb = 4; // MemoryPurgeStandbyList (idle only; never touches working sets)
          try { NtSetSystemInformation(80, ref purgeSb, 4); } catch { }
        } else if (purgeStandby) {
          int purgeLow = 5; // MemoryPurgeLowPriorityStandbyList (idle only)
          try { NtSetSystemInformation(80, ref purgeLow, 4); } catch { }
        }
      }
      TrimSelf();
      return trimmed;
    }
  }
}
'@ -ErrorAction SilentlyContinue
    } catch { }
  }
  ++$script:trimTick
  if (('PswMemGuard.Native' -as [type]) -and ($cpuPct -lt 75)) {
    try {
      $mgNow = Get-Date
      if (-not $script:mgStartAt) { $script:mgStartAt = $mgNow; $script:mgBootTrimDone = $false; $script:mgIdleCooldown = 300; $script:mgLowTicks = 0; $script:mgLastStartAt = $mgNow.AddMinutes(-10) }
      if (-not $script:mgLastTrim) { $script:mgLastTrim = $mgNow.AddMinutes(-10) }
      if (-not $script:mgIdleCooldown) { $script:mgIdleCooldown = 300 }
      # v1.19.3: treat >=8% GPU busy (e.g. game loading screens) or VR as active so idle trims never fire mid-launch
      $mgActiveNow = ($bp -ge 80) -or [bool]$script:vrActive
      if ($mgActiveNow) {
        $script:mgLowTicks = 0
        $mgGameNow = $true
      } elseif ($script:mgWasGame) {
        if ($bp -lt 50 -and -not $script:vrActive) {
          $script:mgLowTicks = [int]$script:mgLowTicks + 1
          $mgGameNow = ($script:mgLowTicks -lt 15)
        } else {
          $script:mgLowTicks = 0
          $mgGameNow = $true
        }
      } else {
        $mgGameNow = $false
      }
      $mgTrueIdle = (-not $mgGameNow) -and ($bp -lt 40) -and ($cpuPct -ge 0 -and $cpuPct -lt 20)
      $mgJustStartedGame = ($mgGameNow -and -not $script:mgWasGame)
      $mgJustExitedGame  = (-not $mgGameNow -and $script:mgWasGame)
      $script:mgWasGame = $mgGameNow
      $mgElapsed = ($mgNow - $script:mgLastTrim).TotalSeconds
      $mgUsedMB  = [PswMemGuard.Native]::GetUsedPhysMB()
      $mgAvailMB = [PswMemGuard.Native]::GetAvailPhysMB()
      if ($mgJustStartedGame) {
        $script:mgPostGameCleanAt = $null
        # v1.19.3: do NOT trim Steam/shell/standby list on game start (CS2 froze 787.8 + 716.8 ms on memguard_game_start)
        W ([ordered]@{ event = 'memguard_game_start'; skipped_for_1pct_low = $true; used_mb = $mgUsedMB; avail_mb = $mgAvailMB })
      } elseif ($mgJustExitedGame) {
        $script:mgPostGameCleanAt = $mgNow.AddSeconds(20)
        $script:mgIdleCooldown = 300
        W ([ordered]@{ event = 'memguard_game_exit'; used_mb = $mgUsedMB })
      } elseif ($script:mgPostGameCleanAt -and $mgNow -ge $script:mgPostGameCleanAt -and $mgTrueIdle) {
        $script:mgPostGameCleanAt = $null
        $nTr = [PswMemGuard.Native]::TrimIdleBackground($false, $true, ($mgUsedMB -gt 2200))
        $script:mgLastTrim = $mgNow
        $afterMB = [PswMemGuard.Native]::GetUsedPhysMB()
        W ([ordered]@{ event = 'memguard_postgame_clean'; trimmed = $nTr; used_before_mb = $mgUsedMB; used_after_mb = $afterMB })
      } elseif (-not $script:mgBootTrimDone -and $mgTrueIdle -and ($mgNow - $script:mgStartAt).TotalSeconds -ge 30) {
        $script:mgBootTrimDone = $true
        $nTr = [PswMemGuard.Native]::TrimIdleBackground($false, $true, ($mgUsedMB -gt 2200))
        $script:mgLastTrim = $mgNow
        $script:mgIdleCooldown = 300
        W ([ordered]@{ event = 'memguard_idle'; reason = 'boot'; trimmed = $nTr; used_before_mb = $mgUsedMB; used_after_mb = [PswMemGuard.Native]::GetUsedPhysMB() })
      } elseif ($mgTrueIdle -and ($mgUsedMB -gt 2400) -and ($mgElapsed -ge $script:mgIdleCooldown)) {
        $nTr = [PswMemGuard.Native]::TrimIdleBackground($false, $true, $true)
        $script:mgLastTrim = $mgNow
        $afterMB = [PswMemGuard.Native]::GetUsedPhysMB()
        $freedMB = $mgUsedMB - $afterMB
        $script:mgIdleCooldown = if ($freedMB -ge 96) { 300 } else { 600 }
        W ([ordered]@{ event = 'memguard_idle'; reason = 'periodic'; trimmed = $nTr; used_before_mb = $mgUsedMB; used_after_mb = $afterMB })
      } elseif ($mgGameNow -and ($mgAvailMB -lt 640) -and ($mgElapsed -ge 180)) {
        # True OOM safety valve only (no modified/standby flush)
        $nTr = [PswMemGuard.Native]::TrimIdleBackground($true, $false, $false)
        $script:mgLastTrim = $mgNow
        W ([ordered]@{ event = 'memguard_game_oom'; trimmed = $nTr; avail_before_mb = $mgAvailMB; avail_after_mb = [PswMemGuard.Native]::GetAvailPhysMB() })
      } elseif (-not $mgGameNow -and ($script:trimTick % 15) -eq 1) {
        [PswMemGuard.Native]::TrimSelf()
      } elseif (-not $mgGameNow -and ($script:trimTick % 5) -eq 1) {
        [PswMemGuard.Native]::TrimSelfWsOnly()
      }
    } catch { }
  }
  $loopSw.Stop()
  if ($loopSw.ElapsedMilliseconds -ge 4000) {
    W ([ordered]@{ event = 'loop_stall'; loop_ms = $loopSw.ElapsedMilliseconds; cpu_pct = $(if ($null -ne $cpuPct) { [Math]::Round($cpuPct, 1) } else { $null }); gfx_busy_permille = $(if ($g) { $g.gfx_busy_permille } else { $null }); tctl_c = $t })
  }
  Start-Sleep -Seconds $PollSeconds
}
} finally {
  Set-CpuMax $script:UserCpuMax; $script:PlanWritten = $script:UserCpuMax; Save-PlanState   # v1.13.0: the user's value back
  if ($CpuBoost -ge 0) { powercfg /setacvalueindex scheme_current sub_processor PERFBOOSTMODE $CpuBoost | Out-Null; powercfg /setdcvalueindex scheme_current sub_processor PERFBOOSTMODE $CpuBoost | Out-Null; powercfg /setactive scheme_current | Out-Null }
  if ($DriverHasBridge) { Set-CpuMin 5; Set-BridgeReg 'BridgeGpuMinMhz' 500; Set-BridgeReg 'CpuBridgePause' 0; Set-BridgeReg 'BridgeCpuMaxMhz' $BridgeCpuMhz }   # v1.19.4: restore idle min state + bridge limits on exit
  if ($DriverHasTmax -and $script:smuTempApplied -and ($script:smuTempApplied[0] -ne 85 -or $script:smuTempApplied[1] -ne 85)) { [void](Set-SmuTempLimits 85 85 'stop') }
  if ($boostOn) { try { & $Driver -BoostExit | Out-Null; Remove-Item $boostMark -EA SilentlyContinue; W ([ordered]@{ event = 'oc_boost_exit' }) } catch { } }
  $ox = Exit-Oc 'stop'; if ($ox) { W ([ordered]@{ event = 'oc_unforce'; reason = 'stop'; result = $ox }) }   # v1.7.0
  if ($CpuBoost -ge 0 -and $origBoost) { powercfg /setacvalueindex scheme_current sub_processor PERFBOOSTMODE $origBoost[0] | Out-Null
    powercfg /setdcvalueindex scheme_current sub_processor PERFBOOSTMODE $origBoost[1] | Out-Null; powercfg /setactive scheme_current | Out-Null }
  W ([ordered]@{ event = 'stop'; cpu_max = 100; gpu_mhz = $gpuSet; boost_restored = $origBoost })
}
