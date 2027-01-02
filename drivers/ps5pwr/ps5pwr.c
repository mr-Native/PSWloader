/*
 * ps5pwr - PS5 platform power/indicator driver for native Windows 11.
 *
 * ps5pwr v1.37.0 (VERDE native HDMI 2.1 FRL, experimental opt-in): Parameters\VerdeFrl = 1 (REG_DWORD, default 0)
 *       enables the VERDE (PS5 Slim / G05) FRL link training sequence ported from ps5-linux frl-verde.inc:
 *       output sequence 0x84 + packet sequence 0x8a + configDpLinkTrainingVerde, waiting up to 3.5 s for link-up
 *       (HDCP off: no event is accepted). Caps 0x04 reports native VERDE FRL; HP_VERDICT Version[15:8] reports the
 *       trained rate (4 = 4 lanes x 8 Gbps) only when VerdeFrl=1 and the sink advertises FRL >= 4 + YCbCr 4:2:2.
 *       Returning to TMDS runs initVerde; hotplug replay re-sends the same VERDE FRL program.
 *
 * ps5pwr v1.36.17 (PS5 Pro Viola SMU guard + rev1.1): gate IOCTL_PS5PWR_GFXCLK and IOCTL_PS5PWR_BAPM on g_viola_fw_ready
 *       until bc250kmd confirms viola_fw=1, and pair with KMD patch 0011 disabling RLC_PG_CNTL[23] before RLC stop.
 * ps5pwr v1.36.13 (PS5 Pro warm-reentry SMU wake & shutdown ordering): probe RESP==0 via GET_VERSION (ps5_smu_wake_if_zero),
 *       and run oc_safe_reset/s5_quiesce in IRP_MJ_SHUTDOWN before bc250kmd enters D3 and halts RLC.
 * ps5pwr v1.36.12 (PS5 Pro warm-reentry SMU poison fix): defer CPU bridge SMU access until IOCTL_PS5PWR_GPU_FW reports
 *       viola_fw=1, unpoison g_smu up to 3 times on viola=1, and revive CPU bridge once WGP unlock succeeds.
 * ps5pwr v1.36.11 (#94: 76 C GameOS-quiet EMC backup table + unified Default/Custom fan curve).
 * ps5pwr v1.36.7 (r11 warm-restart freeze on "Restarting" at ~77 W, only with preset efficiency): the S5 IRP of a
 *       restart was passed on at once while the hotplug thread was still leaving (btn_off/fc_stop over the ICC and the
 *       per-core P-state reset over the SMU), so those transactions raced the firmware ResetSystem; the CPU boost window
 *       (efficiency: ceiling 2400 MHz, cores remapped to P1..P7) stayed open into the firmware. Now S5 first stops the
 *       LED and hotplug threads (bounded wait, 15 s), then closes the window and puts every core back to P0 - all
 *       synchronously, before ICC power or the warm hand-over; nothing of ps5pwr touches ICC/SMU after that.
 * ps5pwr v1.33.0 (GitHub #33 #40 #43 #44, selfcheck 2026-12-01 of a PS5 Slim):
 *  - VERDE re-detection: the converter reports unplug + the EDID of the unchanged sink after every output start and after
 *       events-on. They are its own report, not a replug: no replay, no echo, no verdict count; a replay or program is no
 *       longer cut off at the stages after the start (ps5pwr-hotplug.h). Before: a replay for every report (v1.18-1.28:
 *       the picture restarted every 3 s), then two short replays and a hold (v1.30), and the GPU driver took every mode
 *       change for rejected (v1.31). Counter redetect.
 *  - a missing Parameters\HotplugMode keeps the firmware's picture behind VERDE (no HDMI events, nothing reprogrammed) -
 *       runtime programming is not confirmed there; behind FLAVA3 it means 4 as before. HotplugMode set explicitly is
 *       taken as it is (4 = test the runtime path behind VERDE). Parameters\HdmiConverter (2 FLAVA3, 3 VERDE) and
 *       HotplugKept (1 = the firmware picture is kept) tell user mode.
 *  - power button: a long press (2..8 s) sets \BaseNamedObjects\Ps5PowerButtonLong (display rescue of the listener,
 *       ps5-powerbutton 1.1); before, it was logged and ignored. A double press is still ignored. caps 0x400000.
 *  - log ring: a line is zero-filled behind its text (the bytes behind it came from the stack and showed up as noise
 *       in ps5pwr.ps1 -Hotplug and the support zip).
 * ps5pwr v1.30.0: echo reworked - an unplug within 1.5 s after our own replay or program (the sink's answer to the start) is
 *       answered with the short list (PS5 Linux re-modeset: stages 0..3 + unmute/audio, no HDCP-off/initVerde reset), 3 echoes in
 *       a row -> no replays until a real replug; the HDMI events stay on (v1.29 switched them off for a replay, which could leave
 *       a muted bridge black). Counter quiet_replays -> short_replays.
 * ps5pwr v1.30.0: PS5 Slim (VERDE) drives only the stock timings, as PS5 Linux isHdmiModeValid (VIC 16/63/97, 2560x1440 at
 *       241.5/241.7 MHz; getHdmiExtendedModes() is 0 behind VERDE): the pick chooses among those, IOCTL_PS5PWR_HP_PROGRAM and
 *       _PROGRAM_TIMING refuse any other mode (PS5_HP_NO_MODE, the GPU driver keeps/returns to the old mode). 4K30, 1440p120 or
 *       an ultrawide made the Slim flicker, and the way back left the picture black.
 * ps5pwr v1.29.0: echo loop (selfcheck 2026-12-01, PS5 Slim + Hisense TV: HPD pulse ~250 ms after every replay, 93 replays in
 *       5 minutes, picture flapping). Two echoes in a row -> replays with the HDMI events off like the firmware, events back after
 *       5 s (doubled per further answer, max 60 s), the events-on answer starts no replay; the sink of the last pick is not
 *       picked again (each pick = KMD replug + Windows mode change). Counters echoes, quiet_replays appended. ps5pwr-hotplug.h.
 * ps5pwr v1.32.0: PS5 Slim (VERDE) programs every timing the GPU driver asks for up to 600 MHz TMDS (was: stock only); the
 *   automatic pick for a new sink stays on the stock timings.
 * ps5pwr v1.31.0: IOCTL_PS5PWR_HP_VERDICT 0x80026448 (read) = {size 24, version 1, prog_seq, prog_echoes, held, mode_id}: the GPU
 *       driver (0.7.216.1239+) checks a few seconds after its mode change whether the sink took it - prog_seq counts its successful
 *       programs, prog_echoes the sink's unplug answers since the last one (an echo = unplug within 1.5 s after a bridge start).
 *       A sink that drops the new mode again and again (2+ echoes or the echo hold) gets the previous mode back. caps 0x200000.
 * ps5pwr v1.28.0: generic display modes. IOCTL_PS5PWR_HP_PROGRAM_TIMING 0x8002a444 {size 28, clock_khz, h, hs, he, ht, v, vs, ve,
 *       vt, hpos, vpos} programs the HDMI bridge for any timing the GPU driver (0.7.216.1235+) switches to: the recipe comes
 *       from ps5_flava3_modex_for_timing (rules of PS5 Linux isHdmiModeValid: stock VIC 16/63/97 and 1440p, manual timing up
 *       to 297 MHz, 1440-line geometry above), the same packets as IOCTL_PS5PWR_HP_PROGRAM for every whitelist mode (host
 *       test); the timing stays the current mode of later hotplug replays. Output PS5PWR_HP_PROGRAM_OUT (mode_id ~0).
 *       caps 0x100000.
 * ps5pwr v1.27.0: every PS5 Pro change of PS5 Linux turns on only with the Viola firmware, and a Pro under the Cyan
 *       Skillfish fallback loses its SMU mailbox. The GPU driver (0.7.216.1233+) reports at the end of its start, after
 *       the RLC runs, IOCTL_PS5PWR_GPU_FW 0x80026440 {size, viola_fw, gpu_id}. On a Pro: Viola firmware -> the 30 WGPs
 *       (60 CUs) are enabled at once (ps5_smu_viola_enable_wgps, as mp1_viola_enable_wgps after the RLC) - before only the
 *       ThermalManager's BAPM init in the Performance profile, 2 min after sign-in, did it; no Viola firmware -> every SMU
 *       message is refused (smu-mbox v0.9 block: GPU clock, boost window, CPU bridge, BAPM). Fat/Slim: nothing changes.
 *       Result in Parameters\ViolaFirmware / ViolaWgpBefore / ViolaWgpAfter / ViolaWgpResult (Health). caps 0x80000.
 * ps5pwr v1.26.0: the resolution is fixed at boot, so a monitor that was off at the restart leaves Windows at the
 *       fallback mode. Parameters\HotplugLastEdid / HotplugLastEdidSame are reset at every device start (they kept the
 *       values of an earlier boot), so they always describe THIS boot: Same 0 = a display appeared that the firmware did
 *       not know at boot (no boot EDID, or another monitor). The Dashboard compares its native mode with the current one
 *       and offers a restart.
 * ps5pwr v1.25.0: diagnostic path for the ICC indicator record - Parameters\Led\Record (REG_BINARY, 4..128 bytes) is
 *       sent as it is (service 0x09, type 0x20) when the admin-only Parameters\LedRecordEnable = 1; result in
 *       Parameters\LedRecordResult, reply bytes in LedRecordReply. Never persisted (PswLed keeps the last normal setting);
 *       delete Record to go back. Without the flag nothing changes.
 * ps5pwr v1.24.0: colour 4 = own mix, Parameters\Led\Mix = blue | white << 8 | amber << 16 (each 0..100 % of the
 *       brightness, ps5_led_build_mix); PswLed now 5 bytes { colour, brightness, blue, white, amber } (firmware r6.2.0
 *       reads it; the 2 bytes of 1.23 are still read); default ice blue 50 %.
 * ps5pwr v1.23.0: console LED colour (blue, white or amber) + brightness 0..100 %, applied live and kept until changed;
 *       0 % = off, 1 % = the lowest level. Parameters\Led\Color
 *       (0 blue, 1 white, 2 amber) + Brightness (0..100 %) set the front LED through ICC indicator 0x09/0x20 with the PS5
 *       Linux ps5_led_set_raw() record (one level per channel, the other two 0; 0 % = the off record, 1 % = level 1,
 *       100 % = 255). The Led subkey is created at start with Users = read + set value, so the Dashboard writes it directly;
 *       an own thread waits on ZwNotifyChangeKey and applies a change at once (slider in real time), and again every 60 s.
 *       Applied at device start (without Led\Color: the UEFI variable PswLed, else blue 100 %); after 2 s without a further
 *       change the value goes to PswLed (non-volatile), which the firmware sets at its first ICC contact (firmware/ps5-led.h).
 *       Result in Parameters\LedResult. caps 0x20000.
 * ps5pwr v1.22.0: CPU clock bridge, so power plans work and the CPU clocks down when idle. The PS5 SMU ignores the
 *       P-state requests Windows writes to PStateCtl (C0010062) - with PROCTHROTTLEMAX 10 % Windows asks for 399 MHz and
 *       the core keeps 3192 MHz (same work per second) - but the SMU boost
 *       window (UniversalModeEntry, C2PMSG_57/58 = floor/ceiling gpu << 16 | cpu) holds the CPU at any ceiling from 800 MHz
 *       (ceiling 1600 -> 1590 MHz, 2400 -> 2391 MHz under load) and the GPU still follows RequestGfxclk inside it
 *       (500 -> 498 MHz). Every 250 ms the hotplug thread reads PStateCtl on all processors (IPI); the highest
 *       state any core asks for becomes the window ceiling (P0 = BridgeCpuMaxMhz, default 3500 = boost; Pn = its PStateDef
 *       frequency), floor BridgeCpuMinMhz (800), GPU BridgeGpuMinMhz..BridgeGpuMaxMhz (500..stock). Up at once, down after
 *       2 s. After every entry the last GFXCLK request is sent again (the entry resets it). Parameters\CpuBridge (default 1,
 *       0 = off), CpuBridgePause (1 = window closed, e.g. GPU-bound frames); state in CpuBridgeCeiling / CpuBridgeMinIdx /
 *       CpuBridgeState. GFXCLK op 22/23 = window with caller floor/ceiling (smu-mbox v0.10). caps 0x10000.
 *       v1.22.1: the BAPM init of the Performance profile sends UniversalModeExit,
 *       the bridge kept thinking the window was open and the SMU held P0 = 3200; after every BAPM call and every 60 s the
 *       window is sent again.
 * ps5pwr v1.21.1: without Parameters\FanPreset the silent curve (0) is used,
 *       no longer the standard one.
 * ps5pwr v1.21.0: at device start HWCR (C001_0015)
 *       bit 25 CpbDis is cleared on every processor (Core Performance Boost allowed, like Linux cpufreq "boost"). The firmware
 *       hands Windows CpbDis=1 on all 16 threads, so the CPU never went above P0 = 3200 MHz (APERF/MPERF 3192 MHz under load),
 *       even inside the SMU boost window. Window + CpbDis=0 -> 3375..3489 MHz (per-draw submit 8 % faster); without
 *       the window the SMU still holds P0, so this alone changes nothing. Parameters\EnableCpb DWORD (default 1, 0 = leave
 *       HWCR alone); result in Parameters\CpbCpusOk / CpbWasDisabled. caps 0x8000 (the ThermalManager opens the window only
 *       with it).
 * ps5pwr v1.19.2: a restart through the PSWloader
 *       warm re-entry keeps the quiet table under EMC auto (GameOS table only at a real power-off); the curve goes up only after
 *       10 s of asking for more (from 80 C at once, emergency maximum at 90 C unchanged).
 * ps5pwr v1.19.1: QUERY_STOP/QUERY_REMOVE refused + PNP_DEVICE_NOT_DISABLEABLE (new DriverVer: the Windows driver
 *       store keys packages by their INF).
 * ps5pwr v1.19.0: quiet curve keeps the minimum (10 %)
 *       up to 66 C, 30 % at 70 C, 55 % at 75 C, from 80 C the PS5 Linux values (ps5pwr-fancurve.c); QUERY_STOP/QUERY_REMOVE
 *       refused and PNP_DEVICE_NOT_DISABLEABLE - 104D:9107 is never stopped while Windows runs (a live reinstall reset the
 *       USB boot disk and ended in BUGCODE_USB3_DRIVER).
 * ps5pwr v1.18.4: the firmware (r5.28.10) puts up the quiet fan table with the power preset's servo target
 *       (50..80 C) instead of 50 C; that table still counts as the quiet one (ps5_fc_quiet_left), so the GameOS table from
 *       PswFanOriginal is what goes back at shutdown.
 * ps5pwr v1.18.3: IOCTL_PS5PWR_BRIDGE_READ (0x90F, read only, diagnostics) - bridge registers for the fast-to-slow
 *       mode change analysis (ps5pwr.ps1 -BridgeRead "7072:1,7c00:1").
 * ps5pwr v1.18.2: the pick for a new monitor follows the firmware
 *       default refresh=native (highest refresh at the native resolution), not refresh=max (a high-refresh
 *       non-native mode can be reported but not accepted by the sink).
 * ps5pwr v1.18.1: a new sink with a fresh pick (HotplugMode 4) waits 6 s for the KMD mode change
 *       before the old mode is replayed (the old mode can show for ~5 s before the KMD switches).
 * ps5pwr v1.18.0 (no picture after the display was off): HDMI hotplug like PS5 Linux, generic -
 *       FLAVA3 and VERDE (PS5 Slim, was "inactive (converter is not FLAVA3)"), manual-timing modes replayed too, and ON BY
 *       DEFAULT: a missing Parameters\HotplugMode means 4 (replay the current mode after every replug / sink power cycle,
 *       pick the new sink's mode for the KMD). HotplugMode=0 still switches it off. caps 0x4000.
 * ps5pwr v1.17.2: firmware r5.26.2 puts the quiet backup servo table on the EMC at power-on; the GameOS table
 *       comes from the volatile variable PswFanOriginal and is restored at stop as before.
 * ps5pwr v1.17.1: fan curve really starts (1.17.0 never read FanCurve); registry writes outside icc_lock.
 * ps5pwr v1.17.0: PS5 Linux fan control 1:1 (drivers/ps5/fan.c, ps5pwr-fancurve.c): board EMC servo table,
 *       quiet backup table, quiet curve 50..87 C -> PWM 26..255 every 500 ms with smoothing, slew limit, stop below 45 C
 *       and emergency maximum at 90 C; original table + firmware auto at stop/S5/restart. Parameters\FanCurve 0 = off.
 *       caps 0x2000.
 * ps5pwr v1.16.0: a restart (PowerActionShutdownReset) is left to Windows when the firmware publishes the
 *       volatile variable PswWarmReentry (PSWloader firmware r5.25.5+ with warm re-entry): no ICC reboot, the S5 IRP goes
 *       down normally and Windows restarts through the firmware's ResetSystem, which starts PSWloader again instead of
 *       GameOS (the ICC reboot sent every Windows restart to GameOS before ResetSystem was called).
 *       Shutdown (power off) keeps the ICC path. caps 0x1000.
 * ps5pwr v1.15.1 (BAPM op 3) / v1.15.0 (UNTESTED ON HARDWARE): the PS5 SMU answers 0xFE to every BC-250
 *       OC message of v1.14.0 (0x38/0x39/0x3B/0x3D, queue 3 0x43/0x8F/0x50) - its table is the 15 messages of PS5 Linux mp1.c.
 *       New op 21 = boost window (UniversalModeEntry) with C2PMSG_58 = gpu_max << 16 | cpu_max, gpu_max 2230..2400,
 *       cpu_max 3500..3800 (smu-mbox v0.9 ps5_smu_boost_enter_p3); P1/P2/P4 unchanged, voltage stays with the SMU curve,
 *       op 3 (UniversalModeExit) leaves it. caps 0x400. The SMU answers 0xFF to any ceiling above 2230/3500
 *       (even 2231 or 3501) - the window cannot go above stock. IOCTL_PS5PWR_BAPM op 3 {op, gfx_pct 85..100} = the BAPM
 *       init of op 1 with every GFX CAC weight scaled (signed 16-bit halves, ps5_bapm_scale_gfx; 100 = table bit for bit):
 *       the SMU estimates less GPU power and holds higher clocks in its unchanged budget. caps 0x800.
 * ps5pwr v1.14.0 (UNTESTED ON HARDWARE): IOCTL_PS5PWR_GFXCLK ops 7..20
 *       (smu-mbox v0.8): GetGfxVid, GetEnabledSmuFeatures, ForceGfxFreq 500..2600, UnforceGfxFreq, ForceGfxVid 700..1129 mV
 *       (never above, VID rounded towards lower voltage), UnforceGfxVid, GPU unforce; queue 3: GetCpuVoltage, GetCoreFreq,
 *       SetMaxCpuBoostClk 3200..4000, ScaleFVidCurve -50..0, SetCpu/GpuMaxTemperature 70..95, CPU OC reset (3500 / 0). Only on
 *       request; whatever was changed is taken back at stop, remove, unload, S5 (PASSIVE, mailbox lock) and in a bugcheck
 *       callback (port 0xCF8 config access, skipped while the mailbox lock is held). VERSION caps |= 0x200;
 * ps5pwr v1.13.2: a successful IOCTL_PS5PWR_HP_PROGRAM makes its mode the current mode of later
 *       hotplug replays and cancels a scheduled replay of the old mode (KMD v10.18 mode change); v1.13.1: in HotplugMode 4 the boot sink is picked again after a first pick (KMD v10.17 K2
 *       gets the boot EDID back).
 *
 * Function driver for the Salina glue function Sony 104D:9107 (bus 0x40 fn 5), which carries the ICC
 * mailbox (BAR4) and doorbell (BAR2 + 0x108000) - the channel PS5 Linux (drivers/ps5/spcie.c,
 * arch/x86/platform/ps5/ps5.c) uses for power and the front LED. Windows cannot power the console off
 * by itself: ACPI S5 has no effect on the PS5, so a shut down Windows kept drawing ~150 W.
 *
 *  - start:    power LED white/dim like PS5 Linux spcie_icc_init() (otherwise the GameOS hand-off pattern,
 *              pulsing blue = "still booting", stays on)
 *  - shutdown: on the system set-power IRP for PowerSystemShutdown (sent after all IRP_MJ_SHUTDOWN
 *              notifications, i.e. after file systems and disk caches were flushed) the console is switched
 *              off - or rebooted for PowerActionShutdownReset - with the exact ICC sequence of
 *              icc_power_shutdown()/icc_power_reboot() (icc-power.c: ps5_icc_power)
 *
 * v1.1: admin-only control device \\.\Ps5Pwr - IOCTL_PS5PWR_STATUS (LED result, S5 IRPs seen, last ICC power
 * result) and IOCTL_PS5PWR_POWER (0 = off, 1 = reboot, immediately) so the ICC power path can be proven at
 * runtime (otherwise a console whose driver started can still stay at ~150 W after shutdown /s).
 *
 * v1.2: led_result -2 = mailbox never idle. The mailbox/doorbell windows are now chosen by the
 * BAR4/BAR2 addresses read from PCI config space (IRP_MN_READ_CONFIG) instead of "first small window", pending
 * ICC messages are drained first, and a mailbox left busy across the firmware hand-off is reset the way PS5
 * Linux icc_send() starts every message (SOR=0 ... SOW=1) before one retry. Raw SOW/SOR go into the status.
 *
 * v1.4 (UNTESTED ON HARDWARE): HDMI hotplug. When the sink is unplugged/replugged at runtime the
 * EMC mutes the FLAVA3 output and Windows never programmed it again (picture black until reboot).
 * A system thread polls ICC notifications every 250 ms (one receive per message under icc_lock, at most 8 per
 * tick) and, on an HDMI EDID notification (service 0x10, event 0x02), replays the firmware's FLAVA3 stages for
 * the CURRENT mode (ps5-native-dp-video.h order without the DCN part: 6,7,8,9,10,0..5,[14],11,12,13); the DCN
 * keeps running, like the PS5 Linux ultrawide reconnect path. The state machine (debounce 500 ms, 3 s guard,
 * bounded retries, rate hold, storm pause) is ps5pwr-hotplug.c, host-tested with a mocked mailbox.
 *  - switch: HKLM\SYSTEM\CurrentControlSet\Services\ps5pwr\Parameters\HotplugMode (DWORD, re-read every
 *    second, no reboot needed): 0 off (DEFAULT, the thread never touches ICC), 1 log only (HDMI events on, no
 *    replay), 2 replay boot stage list, 3 replay short list (0..5,[14],11,12,13)
 *  - preconditions: UEFI variable Ps5HdmiEdid (firmware with --hdmi-edid-request, edid6+) and a FLAVA3 converter
 *  - current mode: UEFI variable Ps5HdmiMode (proposal, ps5-hdmi-mode-var.h), else the bridge's own 0x7227
 *    profile (+0x7056), else 1080p60 if the readback failed; an unknown profile refuses the replay
 *  - log: DbgPrintEx (IHVDRIVER) + 128-line ring, IOCTL_PS5PWR_HOTPLUG (ps5pwr.ps1 -Hotplug), System event
 *    log (ErrorCode 0x40000010 replay, 0x40000011 arm); last EDID event in Parameters\HotplugLastEdid
 *  - the ICC transport is built with PS5_ICC_LINUX_NOTIFY (EMC notifications carry magic 0x24, accepted like
 *    PS5 Linux with a length check only), for every ps5pwr ICC user including the S5 power path
 *
 * The ICC wire protocol lives in ../../firmware/icc-power.c (shared with the UEFI HdmiProbeDxe, unit-tested).
 * v1.5: admin-only MainSoC fan target read/write (ICC service 0x0a, curset GET/SET), plus read-only Tctl
 *       from AMD SMN 0x59800 through host bridge config 0x60/0x64. Fan SET preserves all six curset fields,
 *       bounds targets to 60..100 C, and verifies readback; SMN access restores the previous index.
 * v1.6: match PS5 Linux's 12 s ICC timeout for fan commands (instead of the 2 s LED default), accept up to
 *       128 response payload bytes, and map ICC timeout/buffer/data errors to distinct Windows status codes.
 * v1.13.0 (UNTESTED ON HARDWARE; hotplug with resolution change, ps5pwr part): HotplugMode 4 = as 2 (replay of
 *       the current mode) plus, for an EDID that differs from the boot EDID, the mode for that sink with the firmware's
 *       refresh=max rule over the release replay set (PS5_HP_PICK_MASK); published as IOCTL_PS5PWR_HP_PICK 0x90D (EDID,
 *       mode id, timing, seq), registry HotplugPickModeId/HotplugPickSeq and the auto-reset event \BaseNamedObjects\PswHotplug
 *       (SYSTEM + Administrators; the KMD waits on it and reads the pick through the IOCTL). IOCTL_PS5PWR_HP_PROGRAM 0x90E
 *       programs the FLAVA3 bridge for a mode id (boot stage list with the mode's parameters incl. manual timing, one ICC
 *       transaction per stage, abort/unplug rules of the replay) and returns every stage result; never called automatically.
 *       Replay and program never interleave (hp_seq). Caps 0x100.
 * v1.12.1: IOCTL_PS5PWR_VERSION 0x90A (FILE_READ_ACCESS, no started device needed) = {size 20, major, minor,
 *       patch, caps} in the layout the ThermalManager already reads (v1.5.0+): caps 0x08 boost window, 0x10 fan target 50..100,
 *       0x20 fan status, 0x40 BAPM init, 0x80 boost HOLD + above-stock request. The file at ImagePath can be newer than the
 *       image actually loaded (an older build answers error 87 for new ops), so the LOADED version is asked.
 *       GFXCLK op table moved to smu-mbox v0.7 ps5_smu_gfxclk_decode (host-tested).
 * v1.12.0 (UNTESTED ON HARDWARE; OC package; version above the unpublished 1.11.x images
 *       the ThermalManager knows by hash): IOCTL_PS5PWR_GFXCLK op 5 = boost window HOLD (C2PMSG_57 = (2230<<16)|3200, the
 *       window then keeps GPU 2230 / CPU up to 3500), op 6 = RequestGfxclk 500..2400 MHz (above 2230 only here) with an
 *       immediate QueryGfxclk + GetGfxFrequency readback (PS5PWR_GFXCLK_OUT2 when the output buffer is large enough).
 *       Ops 0..4 unchanged (op 1 still capped at 2230). smu-mbox v0.6.
 * v1.10.3 (UNTESTED ON HARDWARE): IOCTL_PS5PWR_BAPM 0x90C - op 1 = BAPM init exactly as PS5 Linux mp1_init
 *       (UniversalModeExit, WC CPU mode 1 over the test mailbox, per-core DPM_WAC MSRs of parameter set 2, 80 L3 + 64 GFX
 *       CAC weights, 155 BAPM params; smu-mbox v0.5, ps5-bapm-set2.h copied verbatim), op 2 = read the WC CPU mode only.
 *       Nothing runs at load; ThermalManager or ps5pwr.ps1 -BapmInit calls it. Undo: restart (GameOS sets its own values).
 * v1.10.2: release build = v1.10.1 + the shared hdmi-commands.c register read with a 128-byte reply
 *       buffer and the Linux echo checks (the EMC pads to 28+count). Reproducible: PS5PWR_EPOCH=1794877200.
 * v1.10.1: source synced into the repo and built against the firmware r5.16 shared files; the hotplug
 *       bridge readback tells the r5.13 manual-timing 720p144 (0x7227=5 like 3440) apart by 0x7063 and refuses to replay
 *       manual-timing modes (replay builds stage 2 from the base recipe only). Reproducible: PS5PWR_EPOCH=1794862800.
 * v1.10: power button under Windows. The firmware switches the ICC button
 *       notifications off at ReadyToBoot (F20: a queued press made the next shutdown hang without S5). ps5pwr switches
 *       them on again (service 0x08 type 1 {0,1}, as HdmiProbeDxe) from the existing poll thread (250 ms), takes them
 *       through the ps5_hp_note tap, and on a short press (<2 s, button-keys.c) sets the auto-reset event
 *       \BaseNamedObjects\Ps5PowerButton (Global\Ps5PowerButton, SYSTEM + Administrators only); the user-mode listener
 *       runs the Windows power-button action. A press not consumed within 5 s is cleared. Long presses are ignored.
 *       Off ({0,0}) + drain: leaving S0 (S5/restart/Sx set-power IRP, before the bus), IOCTL power, thread exit
 *       (stop/remove/unload), failed enable, kill switch, and a bugcheck callback (HIGH_LEVEL, skipped while an ICC owner
 *       holds the mailbox). Kill switch: Parameters\EnablePowerButton DWORD (default 1, 0 = off, re-read every second).
 *       Status: IOCTL_PS5PWR_BUTTON (0x909, ps5pwr.ps1 -Button), System log ErrorCode 0x40000012, Parameters\PowerButtonPresses.
 * v1.8.2: fan target 50..100 C (was 60..100); 50 C is the TARGETTEMP PS5 Linux writes in its quiet
 *       autoservo override (fan.c/autoservo_param.h {0, 50 * 256}, PS5_TARGETTEMP_SHIFT 8), so the EMC accepts it.
 * v1.8.1: Tctl read retried once inside the locked SMN index window (0 / all-ones / failed read).
 *       All SMN index/data pairs and SMU mailbox sequences were already serialised by g_smn_lock (one owner of cfg 0x60/0x64).
 * v1.8 (UNTESTED ON HARDWARE): IOCTL_PS5PWR_GFXCLK op 2 = boost window enter (PS5 Linux
 *       MP1_BOOST_ENTER: C2PMSG_56..59 fixed, UniversalModeEntry 0x22), op 3 = exit (0x23), op 4 = GetGfxFrequency 0x37.
 *       Lifts the SMU window to GPU 2000..2230 / CPU 3200..3500 MHz for the OC-Mode; RequestGfxclk stays capped at 2230.
 * v1.7.1: smu-mbox v0.3 - ARG2 (C2PMSG_83) cleared before MSG, response checked as (resp & 0xff) == 1, waits 200 ms.
 * v1.7 (UNTESTED ON HARDWARE): GPU clock through the PS5 SMU (MP1), as PS5 Linux gpufreq.c /
 *       mp1.c: IOCTL_PS5PWR_GFXCLK {op 0 = QueryGfxclk 0x0F, 1 = RequestGfxclk 0x0E with 500..2230 MHz}. The mailbox
 *       (smu-mbox.c, host-tested allow-list, poisoned after a timeout) runs under g_smn_lock, the same lock as the
 *       Tctl read, and every SMN access saves and restores the host bridge index - one owner of cfg 0x60/0x64.
 * GPL-2.0-only like the Linux code it follows.
 */
#include <ntifs.h>   /* v1.10: ZwCreateEvent, RtlCreateAcl, SeExports (superset of ntddk.h) */
#include <wdmsec.h>
#include <ntstrsafe.h>
#include <stdarg.h>
#include "../../firmware/icc-power.h"
#include "../../firmware/ps5-hdmi-mode-var.h"
#include "../../firmware/flava3-frl.h"
#include "../../firmware/verde-video.h"
#include "ps5pwr-hotplug.h"
#include "ps5pwr-sensors.h"
#include "smu-mbox.h"
#include "../../firmware/button-keys.h"
#include "ps5pwr-fancurve.h"
#include "ps5pwr-usbc.h"

#define PS5PWR_TAG 'rwp5'
#define DOORBELL_OFF 0x108000u
#define LED_TYPE 0x20
#include "../../firmware/ps5-led.h"   /* v1.23.0: LED record + UEFI variable, shared with the firmware */
static GUID g_led_guid = PS5_LED_VAR_GUID_INIT;
/* v1.24.0: one LED setting as a 64-bit key: mix << 16 | colour << 8 | brightness (mix only for colour 4); bit 63 = Raw */
#define LED_CFG(c, p, m) (((ULONGLONG)((c) == PS5_LED_MIX ? (m) : 0) << 16) | ((ULONGLONG)(c) << 8) | (ULONGLONG)(p))
#define LED_RAW 0x8000000000000000ull
static BOOLEAN led_var_get(ULONG *color, ULONG *pct, ULONG *mix)   /* PswLed; FALSE (and ice blue 50 %) when absent */
{
    UCHAR v[PS5_LED_VAR_BYTES] = { 0 }; ULONG len = sizeof(v), attr = 0; unsigned c, p, m; UNICODE_STRING n; RtlInitUnicodeString(&n, PS5_LED_VAR_NAME);
    if (NT_SUCCESS(ExGetFirmwareEnvironmentVariable(&n, &g_led_guid, v, &len, &attr)) && ps5_led_var_parse(v, len, &c, &p, &m)) { *color = c; *pct = p; *mix = m; return TRUE; }
    *color = PS5_LED_DEFAULT_COLOR; *pct = PS5_LED_DEFAULT_BRIGHTNESS; *mix = PS5_LED_DEFAULT_MIX; return FALSE;
}
static NTSTATUS led_var_set(ULONG color, ULONG pct, ULONG mix)  /* non-volatile, read by the firmware at every start */
{
    UCHAR v[PS5_LED_VAR_BYTES]; UNICODE_STRING n; RtlInitUnicodeString(&n, PS5_LED_VAR_NAME);
    ps5_led_var_make(v, color, pct, mix);
    return ExSetFirmwareEnvironmentVariable(&n, &g_led_guid, v, sizeof(v), 0x7 /* NV | BS | RT */);
}

#define IOCTL_PS5PWR_STATUS CTL_CODE(0x8002, 0x900, METHOD_BUFFERED, FILE_READ_ACCESS)
#define IOCTL_PS5PWR_POWER CTL_CODE(0x8002, 0x901, METHOD_BUFFERED, FILE_WRITE_ACCESS)
/* 0x902 stays reserved for the hdmi-audio draft (hdmi-audio draft 03, not applied) */
#define IOCTL_PS5PWR_HOTPLUG CTL_CODE(0x8002, 0x903, METHOD_BUFFERED, FILE_READ_ACCESS)
#define IOCTL_PS5PWR_FAN_GET CTL_CODE(0x8002, 0x904, METHOD_BUFFERED, FILE_READ_ACCESS)
#define IOCTL_PS5PWR_FAN_SET CTL_CODE(0x8002, 0x905, METHOD_BUFFERED, FILE_WRITE_ACCESS)
#define IOCTL_PS5PWR_TCTL CTL_CODE(0x8002, 0x906, METHOD_BUFFERED, FILE_READ_ACCESS)
#define IOCTL_PS5PWR_GFXCLK CTL_CODE(0x8002, 0x907, METHOD_BUFFERED, FILE_WRITE_ACCESS)
/* v1.9: read-only fan duty and EMC temperature zones, exactly PS5 Linux
 * drivers/ps5/fan.c ps5_fan_read_duty (service 0x0a type 1, reply +2 le16 0..1024) and ps5_fan_read_temp (service 0x0b
 * type 1, request {zone}, reply +2 s16/256 C, valid 0..125 C) for zones 0..3 (fan zones, 0 = MainSoC) and sensor 18.
 * There is no tachometer on the PS5 (Linux hwmon has pwm1 and temp1..5 only): duty is the honest fan number. */
#define IOCTL_PS5PWR_FAN_STATUS CTL_CODE(0x8002, 0x908, METHOD_BUFFERED, FILE_READ_ACCESS)
typedef struct { ULONG duty; ULONG valid; LONG zone_milli[5]; } PS5PWR_FAN_STATUS;   /* valid: bit 0 duty, bit 1+i zone i */
C_ASSERT(sizeof(PS5PWR_FAN_STATUS) == 28);
/* v1.10: power button state, read-only */
#define IOCTL_PS5PWR_BUTTON CTL_CODE(0x8002, 0x909, METHOD_BUFFERED, FILE_READ_ACCESS)
typedef struct { ULONG version, cfg, on, sx; LONG enable_result, off_result, tries;
                 ULONG notes, presses, longs, drained, stale, offs, event_ok, bugcheck_cb; } PS5PWR_BUTTON;
C_ASSERT(sizeof(PS5PWR_BUTTON) == 60);
typedef struct { ULONG op, mhz; } PS5PWR_GFXCLK_IN;
typedef struct { LONG status; ULONG resp, mhz, wait_before, wait_after, poisoned; } PS5PWR_GFXCLK_OUT;
typedef struct { PS5PWR_GFXCLK_OUT b; ULONG query_mhz, freq_mhz; } PS5PWR_GFXCLK_OUT2;   /* v1.12.0: op 6 readback */
/* v1.10.3: BAPM init exactly as PS5 Linux mp1_init (op 1) / read WC CPU mode only (op 2). Admin control device. */
#define IOCTL_PS5PWR_BAPM CTL_CODE(0x8002, 0x90C, METHOD_BUFFERED, FILE_WRITE_ACCESS)
#define IOCTL_PS5PWR_VERSION CTL_CODE(0x8002, 0x90A, METHOD_BUFFERED, FILE_READ_ACCESS)   /* v1.12.1 = 0x80026428 */
typedef struct { ULONG size, major, minor, patch, caps; } PS5PWR_VERSION_OUT;
#include "../common/ps5-salina-spcie.h"
#define PS5PWR_VER_MAJOR 1u
#define PS5PWR_VER_MINOR 37u
#define PS5PWR_VER_PATCH 0u
#define PS5PWR_CAPS (0x04u | 0x80000000u | 0x40000000u | 0x20000000u | 0x10000000u | 0x8000000u | 0x4000000u | 0x2000000u | 0x1000000u | 0x800000u | 0x400000u | 0x200000u | 0x100000u | 0x08u | 0x10u | 0x20u | 0x40u | 0x80u | 0x100u | 0x200u | 0x400u | 0x800u | 0x1000u | 0x2000u | 0x4000u | 0x8000u | 0x10000u | 0x20000u | 0x40000u | 0x80000u)   /* v1.37.0: 0x04 VERDE native FRL 4K100/120 (VerdeFrl=1) */   /* v1.36.48: 0x80000000 read-only UMC GDDR6 memory clock sensor */   /* v1.36.25: 0x40000000 USB-C DP policy & status */   /* v1.36.21: 0x20000000 HP_AUDIO_REFRESH */   /* v1.36.0: 0x1000000 per-core MP1 CPU P-states 0x0B/0x0C, 0x2000000 read-only PS5 hardware RTC, 0x4000000 VERDE HDR EDID strip, 0x8000000 PS5 hardware buzzer IOCTL, 0x10000000 VERDE hotplug storm guard */   /* v1.35.0: 0x800000 FLAVA3 native FRL 4K100/120 + high-refresh TMDS */   /* v1.27.0: 0x80000 GPU_FW (Viola WGPs / SMU block) */   /* v1.24.0: 0x40000 own LED mix (Led\Mix) */   /* v1.23.0: 0x20000 LED colour + brightness */   /* v1.22.0: 0x10000 CPU clock bridge */   /* v1.21.0: 0x8000 CpbDis cleared at start */   /* v1.18.0: 0x4000 hotplug FLAVA3+VERDE, on by default */   /* v1.17.0: 0x2000 PS5 Linux fan curve in the driver */   /* v1.16.0: 0x1000 warm restart left to the firmware */   /* v1.15.0: 0x400 op 21 boost window ceiling, 0x800 BAPM op 3 GFX CAC scale */   /* v1.14.0: 0x200 OC ops 7..20 */   /* v1.13: 0x100 hotplug pick + program */
#define IOCTL_PS5PWR_RTC_READ     CTL_CODE(0x8002, 0x913, METHOD_BUFFERED, FILE_READ_ACCESS)  /* v1.36.0: read-only PS5 hardware RTC = 0x8002644c */
#define IOCTL_PS5PWR_CORE_PSTATE  CTL_CODE(0x8002, 0x914, METHOD_BUFFERED, FILE_READ_ACCESS)  /* v1.36.0: live per-core MP1 P-state query = 0x80026450 */
#define IOCTL_PS5PWR_BUZZER       CTL_CODE(0x8002, 0x915, METHOD_BUFFERED, FILE_WRITE_ACCESS) /* v1.36.0: PS5 hardware buzzer (ICC 0x09/0x00) = 0x8002a454 */
#define IOCTL_PS5PWR_USBC_STATUS  CTL_CODE(0x8002, 0x916, METHOD_BUFFERED, FILE_READ_ACCESS)  /* v1.36.25: USB-C DP policy & connection state = 0x80026458 */
#define IOCTL_PS5PWR_USBC_CONTROL CTL_CODE(0x8002, 0x917, METHOD_BUFFERED, FILE_WRITE_ACCESS) /* v1.36.25: op 1=apply, 2=reconnect, 3=refresh = 0x8002a45c */
#define IOCTL_PS5PWR_UMC_CLOCK    CTL_CODE(0x8002, 0x918, METHOD_BUFFERED, FILE_READ_ACCESS)  /* v1.36.48: read-only UMC GDDR6 memory clock = 0x80026460 */
#define IOCTL_PS5PWR_REBOOT_GAMEOS CTL_CODE(0x8002, 0x919, METHOD_BUFFERED, FILE_WRITE_ACCESS) /* v1.36.51: force cold ICC reboot to GameOS = 0x8002a464 */
typedef struct { ULONG size, supported; LONG status; ULONG mclk_khz, cpuid, ctl_raw, reserved; } PS5PWR_UMC_CLOCK_OUT;
C_ASSERT(sizeof(PS5PWR_UMC_CLOCK_OUT) == 28);
typedef struct {
    ULONG size, version;
    UCHAR enabled, policy_ok, table_count, pdcon_mode;
    UCHAR saved_mode, state_valid, reserved[2];
    ULONG seq, notify_count;
    LONG last_error;
    UCHAR state[9];
    UCHAR pad[3];
    USHORT active_vids[8];
} PS5PWR_USBC_STATUS;
typedef struct { ULONG size, op; } PS5PWR_USBC_CONTROL_IN;
typedef struct { ULONG size, op; LONG result; PS5PWR_USBC_STATUS status; } PS5PWR_USBC_CONTROL_OUT;
C_ASSERT(sizeof(PS5PWR_USBC_STATUS) == 56);
C_ASSERT(sizeof(PS5PWR_USBC_CONTROL_IN) == 8);
typedef struct { ULONG size, valid, raw_counter, status; LONGLONG correction, utc_epoch; } PS5PWR_RTC_OUT;
typedef struct { ULONG size, active, hw_supported, mask_sent, updates; ULONG queried[8]; LONG results[8]; } PS5PWR_CORE_PSTATE_OUT;
typedef struct { ULONG level; } PS5PWR_BUZZER_IN;                                              /* 0 silent, 1 short, 2 error, 3 long (ps5-linux buzzer.c) */
typedef struct { LONG status; } PS5PWR_BUZZER_OUT;
C_ASSERT(sizeof(PS5PWR_BUZZER_IN) == 4 && sizeof(PS5PWR_BUZZER_OUT) == 4);
#define IOCTL_PS5PWR_HP_PICK CTL_CODE(0x8002, 0x90D, METHOD_BUFFERED, FILE_READ_ACCESS)      /* v1.13 = 0x80026434 */
#define IOCTL_PS5PWR_HP_PROGRAM CTL_CODE(0x8002, 0x90E, METHOD_BUFFERED, FILE_WRITE_ACCESS)  /* v1.13 = 0x8002a438 */
#define IOCTL_PS5PWR_HP_PROGRAM_TIMING CTL_CODE(0x8002, 0x911, METHOD_BUFFERED, FILE_WRITE_ACCESS)  /* v1.28 = 0x8002a444 */
typedef struct { ULONG size, clock_khz; USHORT h, hs, he, ht, v, vs, ve, vt; UCHAR hpos, vpos, reserved[2]; } PS5PWR_HP_TIMING_IN;
C_ASSERT(sizeof(PS5PWR_HP_TIMING_IN) == 28);
#define IOCTL_PS5PWR_HP_VERDICT CTL_CODE(0x8002, 0x912, METHOD_BUFFERED, FILE_READ_ACCESS)   /* v1.31.0 = 0x80026448 */
#define IOCTL_PS5PWR_HP_AUDIO_REFRESH CTL_CODE(0x8002, 0x913, METHOD_BUFFERED, FILE_WRITE_ACCESS) /* v1.36.21 = 0x8002a44c */
typedef struct { ULONG size, version, prog_seq, prog_echoes, held, mode_id; } PS5PWR_HP_VERDICT;
#define IOCTL_PS5PWR_GPU_FW CTL_CODE(0x8002, 0x910, METHOD_BUFFERED, FILE_READ_ACCESS)   /* v1.27.0 = 0x80026440: GPU driver -> {size, viola_fw, gpu_id} -> {result, before, after, state} */
typedef struct { ULONG size, viola_fw, gpu_id; } PS5PWR_GPU_FW_IN;
typedef struct { LONG result; ULONG before, after, state; } PS5PWR_GPU_FW_OUT;   /* state 0 not a Pro, 1 Pro + Viola (WGPs), 2 Pro without Viola (SMU blocked) */
#define IOCTL_PS5PWR_BRIDGE_READ CTL_CODE(0x8002, 0x90F, METHOD_BUFFERED, FILE_READ_ACCESS)  /* v1.18.3 = 0x8002643c: {USHORT reg, count 1..16} -> {LONG result, UCHAR data[16]} (diagnostics) */
typedef struct { LONG result; ULONG count, last_stage, mode_id; ULONG stages[PS5_HP_MAX_STAGES]; LONG results[PS5_HP_MAX_STAGES]; } PS5PWR_HP_PROGRAM_OUT;
C_ASSERT(sizeof(struct ps5_hp_pick) == 560 && FIELD_OFFSET(struct ps5_hp_pick, edid) == 48);   /* ps5pwr.ps1 -HotplugPick, KMD reader */
C_ASSERT(sizeof(PS5PWR_HP_PROGRAM_OUT) == 144);
typedef struct { ULONG op; } PS5PWR_BAPM_IN;
typedef struct { ULONG op, gfx_pct; } PS5PWR_BAPM_IN2;   /* v1.15.0: op 3 = op 1 with GFX CAC weights at gfx_pct % (85..100) */
typedef struct { LONG status; ULONG step, index, resp, wc_before, wc_after, l3_sent, gfx_sent, param_sent;
                 ULONG cpus_ok, cpus_total, poisoned; ULONG64 dpm_cfg_before, dpm_cfg_after; } PS5PWR_BAPM_OUT;
C_ASSERT(sizeof(PS5PWR_BAPM_OUT) == 64);
typedef struct { LONG led_result, s5_seen, shutdown_type, power_result, started; ULONG sow, sor, mbox_lo, bell_lo, drained; } PS5PWR_STATUS;
typedef struct { ULONG target_c, reply_bytes; uint32_t curset[PS5PWR_FAN_CURSET_COUNT]; } PS5PWR_FAN_STATE;
typedef struct { uint32_t raw; int32_t milli_celsius; } PS5PWR_TCTL;
C_ASSERT(sizeof(PS5PWR_FAN_STATE) == 32 && sizeof(PS5PWR_TCTL) == 8);

/* v1.4 hotplug */
#define HP_TICK_MS 250
#define HP_LOG_LINES 128
#define HP_LOG_TEXT 88
#define HP_ARM_TRIES 5
#define HP_ARM_RETRY_MS 5000
enum { HP_IDLE = 0, HP_ARMED = 1, HP_ARM_FAILED = 2, HP_INACTIVE = 3 };
#define HP_CFG_MISSING 0xFFFFFFFFu     /* v1.33: Parameters\HotplugMode is not there */
typedef struct { ULONG seq, ms; CHAR text[HP_LOG_TEXT]; } PS5PWR_HP_LOG;
typedef struct {
    ULONG version, size, cfg_mode, state, mode_source, mode_id, bridge_null, pending;
    ULONG boot_edid_bytes, last_edid_bytes, last_edid_same, log_next, icc_tolerated, icc_dropped, last_result, last_stage;
    ULONG counters[32];
    UCHAR bridge[32];
    UCHAR last_edid[256];
    PS5PWR_HP_LOG log[HP_LOG_LINES];
} PS5PWR_HOTPLUG;
C_ASSERT(sizeof(PS5PWR_HP_LOG) == 96 && sizeof(PS5PWR_HOTPLUG) == 12768);   /* offsets used by ps5pwr.ps1 -Hotplug */
C_ASSERT(sizeof(struct ps5_hp_counters) <= 32 * sizeof(ULONG));
C_ASSERT(sizeof(struct ps5_flava3_mode) <= 32);

#include "../../firmware/ps5-rtc.h"
#include "ps5pwr-umc.h"
static volatile LONG g_cpuid_sig;
static struct ps5_umc_sample g_umc_last;
static LONG g_umc_last_valid;
static ULONG g_umc_last_khz;
typedef struct _EXT {
    PDEVICE_OBJECT lower;
    volatile UCHAR *mbox, *bell, *rtc_mmio; /* region 0 / region 1 of ps5_icc_io + BAR4+0x8000 read-only Salina RTC */
    FAST_MUTEX icc_lock;
    LONG led_result, power_sent, s5_seen, shutdown_type, power_result, started;
    volatile LONG reboot_gameos;   /* v1.36.51: 1 = skip warm re-entry and perform cold ICC reboot to GameOS */
    ULONGLONG led_cfg, led_var_cfg, led_at;   /* v1.23.0: applied setting (v1.24.0: LED_CFG, 64 bit); last value written to PswLed */
    ULONG sow, sor, drained;
    PHYSICAL_ADDRESS mbox_pa, bell_pa;
    /* v1.4 hotplug: hp is written by icc_note() under icc_lock and by the hotplug thread */
    PDEVICE_OBJECT self;
    struct ps5_hp hp;
    PKTHREAD hp_thread;
    PKTHREAD led_thread; volatile LONG led_stop; HANDLE led_evt;   /* v1.23.0: LED thread, woken by a change of Parameters\Led */
    KEVENT hp_wake;
    volatile LONG hp_stop;
    volatile LONG s5_quiet;                                /* v1.36.7: s5_quiesce ran */
    ULONG hp_cfg, hp_state, relax_n;
    KSPIN_LOCK log_lock;
    ULONG log_next;
    PS5PWR_HP_LOG log[HP_LOG_LINES];
    /* v1.10 power button (state written under icc_lock unless noted) */
    volatile LONG icc_owner;              /* 1 while icc_lock is held: the bugcheck callback leaves ICC alone then */
    volatile LONG btn_on;                 /* notifications (maybe) enabled -> must be switched off + drained */
    LONG btn_sx, btn_enable_result, btn_off_result, btn_tries;   /* btn_sx: system left S0 (dispatch_power) */
    ULONG btn_cfg, btn_notes, btn_presses, btn_long, btn_drained, btn_stale, btn_offs;
    ULONGLONG btn_set_ms;                 /* thread only: when the event was set (stale signal expiry) */
    struct ps5_button_keys keys;
    PKEVENT btn_event; HANDLE btn_handle; /* \BaseNamedObjects\Ps5PowerButton (1x short -> reboot), SYSTEM + Admins */
    PKEVENT btn_event_long; HANDLE btn_handle_long; /* \BaseNamedObjects\Ps5PowerButtonLong (3x in 5 s -> display rescue) */
    PKEVENT btn_event_hold; HANDLE btn_handle_hold; /* \BaseNamedObjects\Ps5PowerButtonHold (>=2 s hold, auto -> shutdown) */
    PKEVENT btn_event_bootmgr; HANDLE btn_handle_bootmgr; /* \BaseNamedObjects\Ps5PowerButtonBootMgr (5x in 5 s -> UEFI boot mgr) */
    ULONG btn_double, btn_holds, btn_bootmgrs;
    ULONGLONG btn_long_ms, btn_hold_ms, btn_bootmgr_ms;
    ULONG btn_down, btn_hold_fired, btn_click_count;
    ULONGLONG btn_down_ms, btn_click_first_ms, btn_click_last_ms;
    ULONG hp_default;                     /* v1.33: 1 = Parameters\HotplugMode is missing (converter default) */
    KBUGCHECK_CALLBACK_RECORD btn_bug;
    LONG btn_bug_reg;
    ULONG btn_event_logged;
    /* v1.13 hotplug pick / program */
    KEVENT hp_seq;                        /* binary semaphore (signalled = free): one FLAVA3 stage sequence at a time */
    PKEVENT pick_event; HANDLE pick_handle;   /* \BaseNamedObjects\PswHotplug */
    /* v1.17 PS5 Linux fan curve (thread + S5 path, always under icc_lock) */
    ULONG fc_cfg, fc_preset, fc_tries, fc_errors, fc_ticks, fc_polls;
    ULONG fc_backup_target, fc_backup_min;
    UCHAR fc_custom[PS5_FC_CUSTOM_BYTES];
    BOOLEAN fc_custom_ok;
    LONG fc_phase, fc_wire_mode, fc_last_temp;
    BOOLEAN fc_original_ok, fc_fault, fc_backup_on_emc;
    ULONGLONG fc_retry_at;
    struct ps5_fc_state fc;
    KBUGCHECK_CALLBACK_RECORD fc_bug;
    LONG fc_bug_reg;
    UCHAR fc_original[PS5_FC_SERVO_SIZE], fc_backup[PS5_FC_SERVO_SIZE];
    UCHAR fc_fw_original[PS5_FC_SERVO_SIZE]; BOOLEAN fc_fw_original_ok;   /* v1.17.2: PswFanOriginal (firmware r5.26.2+) */
    const uint8_t *fc_board_table;                                       /* v1.36.5 (#94): compiled-in stock GameOS board table fallback */
    LONG shutdown_reg;                                                   /* v1.36.5 (#94): IoRegisterShutdownNotification active */
    UCHAR fc_req[4 + PS5_FC_SERVO_SIZE], fc_io[0x7e4];
    /* v1.36 (ps5-linux b33e7c53): read-only PS5 hardware RTC (Salina counter + NVS part 4 correction) */
    LONG rtc_inited, rtc_valid;
    LONGLONG rtc_correction;
    ULONG rtc_last_counter, rtc_last_status;
    UCHAR rtc_nvs_buf[PS5_RTC_REG_IMAGE_SIZE];
    /* v1.36.23: full Salina BAR2/BAR4 physical bases for early hardware-idempotent spcie_init() */
    PHYSICAL_ADDRESS bar2_pa, bar4_pa;
    ULONG spcie_state;
    /* v1.36.25: front USB-C DisplayPort Alt-Mode policy & notification state */
    struct ps5_usbc_policy_ctx usbc;
    volatile LONG usbc_inited;
    volatile LONG usbc_notify_pending;
    volatile LONG usbc_notify_count;
    ULONG usbc_auto_probe;
    ULONG usbc_custom_list;
    ULONG usbc_probed_attach;
    ULONG usbc_deferred;
    ULONG usbc_learned_vid;
    ULONGLONG usbc_probe_after_ms;
    ULONGLONG usbc_disc_since_ms;
    ULONGLONG usbc_last_poll_ms;
    ULONGLONG usbc_last_op_ms;
    ULONGLONG usbc_conn_since_ms;
    UCHAR usbc_prev_conn;
    UCHAR usbc_saw_empty;
    UCHAR usbc_policy_applied;
    UCHAR usbc_reconn_tried;
    UCHAR usbc_reconn_attempts;
    UCHAR usbc_empty_attempts;
    UCHAR usbc_mode_bad_streak;
    UCHAR verde_boot_checked;
    PKEVENT usbc_event; HANDLE usbc_handle; /* \BaseNamedObjects\Ps5PwrUsbcEvent */
} EXT, *PEXT;
static PDEVICE_OBJECT g_ctl;                     /* \\.\Ps5Pwr */
static PEXT g_fdo_ext;                           /* the (single) started 9107 FDO */
static FAST_MUTEX g_smn_lock;
static struct ps5_hdmi_commands g_hp_packet;     /* 2 KiB, hotplug thread only (non-paged image data, not stack) */
static UNICODE_STRING g_params;                  /* <service key>\Parameters */
static WCHAR g_params_buf[256];

DRIVER_INITIALIZE DriverEntry;
static PVOID volatile g_reloc_anchor = (PVOID)DriverEntry;
static LARGE_INTEGER g_freq;

/* v1.10: every ICC user takes icc_lock through these, so the bugcheck callback can see an owner */
static void icc_acquire(PEXT e) { ExAcquireFastMutex(&e->icc_lock); InterlockedExchange(&e->icc_owner, 1); }
static void icc_release(PEXT e) { InterlockedExchange(&e->icc_owner, 0); ExReleaseFastMutex(&e->icc_lock); }

/* ---------------------------------------------------------------- ICC io callbacks */
static uint32_t icc_read(void *c, unsigned region, unsigned off, unsigned width)
{
    volatile UCHAR *b = (region ? ((PEXT)c)->bell : ((PEXT)c)->mbox) + off;
    if (width == 1) return READ_REGISTER_UCHAR((volatile UCHAR *)b);
    if (width == 2) return READ_REGISTER_USHORT((volatile USHORT *)b);
    return READ_REGISTER_ULONG((volatile ULONG *)b);
}
static void icc_write(void *c, unsigned region, unsigned off, unsigned width, uint32_t v)
{
    volatile UCHAR *b = (region ? ((PEXT)c)->bell : ((PEXT)c)->mbox) + off;
    if (width == 1) WRITE_REGISTER_UCHAR((volatile UCHAR *)b, (UCHAR)v);
    else if (width == 2) WRITE_REGISTER_USHORT((volatile USHORT *)b, (USHORT)v);
    else WRITE_REGISTER_ULONG((volatile ULONG *)b, v);
}
static uint64_t icc_ticks(void *c) { UNREFERENCED_PARAMETER(c); return (uint64_t)KeQueryPerformanceCounter(NULL).QuadPart; }
static void icc_relax(void *c) { UNREFERENCED_PARAMETER(c); KeStallExecutionProcessor(20); }
/* v1.4: hotplug thread only (PASSIVE, or APC under icc_lock): spin ~1 ms, then give the CPU away for 1 ms, so a
 * FLAVA3 stage with 500/700 ms converter delays does not busy-wait a whole core */
static void icc_relax_yield(void *c)
{
    PEXT e = c;
    if (++e->relax_n % 50) KeStallExecutionProcessor(20);
    else { LARGE_INTEGER d; d.QuadPart = -10000; KeDelayExecutionThread(KernelMode, FALSE, &d); }
}
static void icc_io(PEXT e, struct ps5_icc_io *io, ULONG ms)
{
    io->context = e; io->read = icc_read; io->write = icc_write; io->ticks = icc_ticks; io->relax = icc_relax;
    io->timeout_ticks = (uint64_t)g_freq.QuadPart * ms / 1000;
}

/* ---------------------------------------------------------------- v1.2 robust ICC entry */
static void icc_note(void *c, uint8_t svc, uint16_t type, const uint8_t *p, unsigned n)
{
    ((PEXT)c)->drained++;
    ps5_hp_note(&((PEXT)c)->hp, svc, type, p, n);      /* v1.4: every ICC user feeds the hotplug collector */
}
/* drain pending notifications; if the mailbox is still not idle (SOR!=1 or SOW!=0) after the firmware
 * hand-off, restore the idle state the way icc_send() in PS5 Linux begins a message; caller holds icc_lock */
static void icc_prepare(PEXT e)
{
    struct ps5_icc_io io; icc_io(e, &io, 200);
    for (int i = 0; i < 16 && ps5_icc_poll(&io, icc_note, e) > 0; i++) {}
    e->sow = icc_read(e, 0, 0x7f0, 2); e->sor = icc_read(e, 0, 0x7f4, 2);
    if (e->sor != 1 || e->sow != 0) {
        icc_write(e, 1, 0x14, 4, 3);              /* clear latched transport status */
        icc_write(e, 0, 0x7f0, 2, 0);             /* SOW = 0: no host message pending */
        icc_write(e, 0, 0x7f4, 2, 1);             /* SOR = 1: idle, like after a consumed message */
    }
}
static int icc_query_robust_ms(PEXT e, uint8_t svc, uint16_t type, const uint8_t *payload, unsigned n,
                               uint8_t *output, unsigned capacity, unsigned *output_bytes, ULONG timeout_ms)
{
    struct ps5_icc_io io; icc_io(e, &io, timeout_ms);
    icc_prepare(e);
    int r = ps5_icc_query_events(&io, svc, type, payload, n, output, capacity, output_bytes, icc_note, e);
    if (r == -2 || r == -3) { icc_prepare(e); r = ps5_icc_query_events(&io, svc, type, payload, n,
                                                                         output, capacity, output_bytes, icc_note, e); }
    return r;
}
static int icc_query_robust(PEXT e, uint8_t svc, uint16_t type, const uint8_t *payload, unsigned n,
                            uint8_t *output, unsigned capacity, unsigned *output_bytes)
{
    return icc_query_robust_ms(e, svc, type, payload, n, output, capacity, output_bytes, 2000);
}
static NTSTATUS icc_query_status(int result)
{
    switch (result) {
    case -2: case -3: return STATUS_IO_TIMEOUT;
    case -4: return STATUS_DATA_ERROR;
    case -5: return STATUS_BUFFER_TOO_SMALL;
    default: return STATUS_IO_DEVICE_ERROR;
    }
}
static int icc_power_robust(PEXT e, int reboot)
{
    struct ps5_icc_io io; icc_io(e, &io, 3000);
    icc_prepare(e);
    int r = ps5_icc_power(&io, reboot);
    if (r == -2 || r == -3) { icc_prepare(e); r = ps5_icc_power(&io, reboot); }
    return r;
}

/* MainSoC fan service, following drivers/ps5/fan.c. ICC caller holds icc_lock. */
static NTSTATUS fan_read_curset(PEXT e, uint32_t curset[PS5PWR_FAN_CURSET_COUNT], ULONG *reply_bytes_out)
{
    UCHAR request[PS5PWR_FAN_GET_BYTES], reply[PS5PWR_FAN_REPLY_MAX_BYTES];
    unsigned reply_bytes = 0;
    ps5pwr_fan_get_request(request, PS5PWR_FAN_ZONE_MAINSOC);
    int r = icc_query_robust_ms(e, 0x0a, 0x07, request, sizeof(request), reply, sizeof(reply), &reply_bytes, 12000);
    if (r) return icc_query_status(r);
    if (reply_bytes_out) *reply_bytes_out = reply_bytes;
    return ps5pwr_fan_decode_curset(reply, reply_bytes, curset) ? STATUS_DATA_ERROR : STATUS_SUCCESS;
}

static NTSTATUS fan_set_target(PEXT e, ULONG target_c, uint32_t curset[PS5PWR_FAN_CURSET_COUNT], ULONG *reply_bytes_out)
{
    UCHAR request[PS5PWR_FAN_SET_BYTES];
    NTSTATUS st = fan_read_curset(e, curset, NULL);
    if (!NT_SUCCESS(st)) return st;
    uint32_t original[PS5PWR_FAN_CURSET_COUNT];
    RtlCopyMemory(original, curset, sizeof(original));
    ps5pwr_fan_set_target_c(curset, target_c);
    ps5pwr_fan_set_request(request, PS5PWR_FAN_ZONE_MAINSOC, 0, curset);
    int r = icc_query_robust_ms(e, 0x0a, 0x06, request, sizeof(request), NULL, 0, NULL, 12000);
    if (r) {
        ps5pwr_fan_set_request(request, PS5PWR_FAN_ZONE_MAINSOC, 0, original);
        (void)icc_query_robust_ms(e, 0x0a, 0x06, request, sizeof(request), NULL, 0, NULL, 12000);
        return icc_query_status(r);
    }
    uint32_t verify[PS5PWR_FAN_CURSET_COUNT];
    ULONG verify_bytes = 0;
    st = fan_read_curset(e, verify, &verify_bytes);
    if (!NT_SUCCESS(st) || ps5pwr_fan_target_c(verify) != target_c) {
        ps5pwr_fan_set_request(request, PS5PWR_FAN_ZONE_MAINSOC, 0, original);
        (void)icc_query_robust_ms(e, 0x0a, 0x06, request, sizeof(request), NULL, 0, NULL, 12000);
        return NT_SUCCESS(st) ? STATUS_DATA_ERROR : st;
    }
    RtlCopyMemory(curset, verify, sizeof(verify));
    if (reply_bytes_out) *reply_bytes_out = verify_bytes;
    return STATUS_SUCCESS;
}

/* Read only Zen Tctl via the PS5 Linux k10temp SMN register. Preserve the indirect index register. */
static NTSTATUS tctl_read(PS5PWR_TCTL *out)
{
    PCI_SLOT_NUMBER slot; ULONG id = 0, old_index = 0, raw = 0, smn_addr = 0x59800;
    BOOLEAN index_saved = FALSE, raw_valid = FALSE;
    NTSTATUS st = STATUS_DEVICE_NOT_READY;
    slot.u.AsULONG = 0; /* host bridge 00:00.0 */
    if (!out) return STATUS_INVALID_PARAMETER;
    ExAcquireFastMutex(&g_smn_lock);
    if (HalGetBusDataByOffset(PCIConfiguration, 0, slot.u.AsULONG, &id, 0, sizeof(id)) != sizeof(id) ||
        (id & 0xffff) != 0x1022) goto done;
    if (HalGetBusDataByOffset(PCIConfiguration, 0, slot.u.AsULONG, &old_index, 0x60, sizeof(old_index)) != sizeof(old_index))
        goto done;
    index_saved = TRUE;
    if (HalSetBusDataByOffset(PCIConfiguration, 0, slot.u.AsULONG, &smn_addr, 0x60, sizeof(smn_addr)) != sizeof(smn_addr))
        goto done;
    /* v1.8.1: one immediate retry inside the same locked index window if the data read fails or reads all-ones/zero */
    for (int attempt = 0; attempt < 2 && !raw_valid; attempt++)
        if (HalGetBusDataByOffset(PCIConfiguration, 0, slot.u.AsULONG, &raw, 0x64, sizeof(raw)) == sizeof(raw) &&
            raw != 0 && raw != 0xFFFFFFFFu)
            raw_valid = TRUE;
    st = STATUS_DEVICE_NOT_READY;
done:
    if (index_saved) {
        ULONG restore = old_index;
        if (HalSetBusDataByOffset(PCIConfiguration, 0, slot.u.AsULONG, &restore, 0x60, sizeof(restore)) != sizeof(restore))
            raw_valid = FALSE;
    }
    if (raw_valid && NT_SUCCESS(ps5pwr_tctl_from_raw(raw, &out->milli_celsius))) {
        out->raw = (uint32_t)raw;
        st = STATUS_SUCCESS;
    }
    ExReleaseFastMutex(&g_smn_lock);
    return st;
}

/* v1.7: SMN ops for smu-mbox.c. The caller holds g_smn_lock; each access saves and restores the index register. */
static struct ps5_smu_state g_smu;
static int smn_access(uint32_t addr, uint32_t *rd, uint32_t wr, int write)
{
    PCI_SLOT_NUMBER slot; ULONG old_index = 0, a = addr, v = 0; int bad = 0;
    slot.u.AsULONG = 0;
    if (HalGetBusDataByOffset(PCIConfiguration, 0, slot.u.AsULONG, &old_index, 0x60, sizeof(old_index)) != sizeof(old_index)) return 1;
    if (HalSetBusDataByOffset(PCIConfiguration, 0, slot.u.AsULONG, &a, 0x60, sizeof(a)) != sizeof(a)) bad = 1;
    else if (write) { v = wr; if (HalSetBusDataByOffset(PCIConfiguration, 0, slot.u.AsULONG, &v, 0x64, sizeof(v)) != sizeof(v)) bad = 1; }
    else if (HalGetBusDataByOffset(PCIConfiguration, 0, slot.u.AsULONG, &v, 0x64, sizeof(v)) != sizeof(v)) bad = 1;
    else *rd = v;
    if (HalSetBusDataByOffset(PCIConfiguration, 0, slot.u.AsULONG, &old_index, 0x60, sizeof(old_index)) != sizeof(old_index)) bad = 1;
    return bad;
}
static int smu_rd(void *c, uint32_t a, uint32_t *v) { UNREFERENCED_PARAMETER(c); return smn_access(a, v, 0, 0); }
static int smu_wr(void *c, uint32_t a, uint32_t v) { UNREFERENCED_PARAMETER(c); return smn_access(a, NULL, v, 1); }
static void smu_stall(void *c, uint32_t us) { UNREFERENCED_PARAMETER(c); KeStallExecutionProcessor(us); }
static const struct ps5_smn_ops g_smu_ops = { NULL, smu_rd, smu_wr, smu_stall };

/* v1.14.0: what an OC op changed, so stop / S5 / bugcheck can take it back (best effort) */
static volatile LONG g_oc_gpu, g_oc_cpu, g_oc_bug_reg;
static KBUGCHECK_CALLBACK_RECORD g_oc_bug;
static KBUGCHECK_CALLBACK_ROUTINE oc_bugcheck;

static volatile LONG g_win_p2 = (LONG)PS5_SMU_BOOST_P2;   /* v1.22.0: floor of the op 22 window (op 23) */
static volatile LONG g_br_cur_p3, g_br_cur_p2, g_br_open;   /* window state as the bridge sent it; 0 = not sent / dropped */
static volatile LONG g_last_gfx_req;                         /* last successful RequestGfxclk (op 1/6) - sent again after an entry */
static volatile LONG g_is_viola;
static volatile LONG g_viola_fw_ready = 0;
static LONG g_viola_unpoison_tries = 0;
static NTSTATUS gfxclk_call(const PS5PWR_GFXCLK_IN *in, PS5PWR_GFXCLK_OUT *o, ULONG *query_mhz, ULONG *freq_mhz)
{
    PCI_SLOT_NUMBER slot; ULONG id = 0; uint32_t resp = 0, value = 0, q = 0, f = 0, queue = 0;
    /* v1.8: op 2 = boost window enter (UniversalModeEntry, fixed Linux arguments), 3 = boost exit, 4 = GetGfxFrequency */
    /* v1.14.0: ops 7..20 (smu-mbox v0.8 ps5_smu_oc_decode): forced GFX clock/voltage (queue 0), CPU boost/curve/limits (queue 3) */
    uint32_t arg = 0, msg;
    if (in->op == 23) {                                   /* v1.22.0: window floor for op 22 (stored, nothing sent) */
        if (!PS5_SMU_WIN_ANY_OK(in->mhz)) return STATUS_INVALID_PARAMETER;
        InterlockedExchange(&g_win_p2, (LONG)in->mhz); o->status = 0; o->mhz = in->mhz; return STATUS_SUCCESS;
    }
    msg = ps5_smu_oc_decode(in->op, in->mhz, &arg, &queue);
    if (!msg) return STATUS_INVALID_PARAMETER;
    if ((in->op == 9 || in->op == 11 || (in->op >= 16 && in->op <= 19)) &&
        KeGetCurrentIrql() == PASSIVE_LEVEL && !InterlockedExchange(&g_oc_bug_reg, 1)) {   /* first write op: arm the bugcheck net */
        KeInitializeCallbackRecord(&g_oc_bug);
        if (!KeRegisterBugCheckCallback(&g_oc_bug, oc_bugcheck, NULL, 0, (PUCHAR)"ps5pwr-oc")) InterlockedExchange(&g_oc_bug_reg, 0);
    }
    slot.u.AsULONG = 0;
    ExAcquireFastMutex(&g_smn_lock);
    if (HalGetBusDataByOffset(PCIConfiguration, 0, slot.u.AsULONG, &id, 0, sizeof(id)) != sizeof(id) || (id & 0xffff) != 0x1022) {
        ExReleaseFastMutex(&g_smn_lock); return STATUS_DEVICE_NOT_READY;
    }
    if (g_is_viola && !g_viola_fw_ready) {
        o->status = -7; o->poisoned = (ULONG)g_smu.poisoned;
        ExReleaseFastMutex(&g_smn_lock); return STATUS_SUCCESS;
    }
    o->status = in->op == 2 ? ps5_smu_boost_enter(&g_smu_ops, &g_smu, &resp)
              : in->op == 5 ? ps5_smu_boost_enter_ex(&g_smu_ops, &g_smu, 1, &resp)
              : in->op == 6 ? ps5_smu_request_gfxclk_oc(&g_smu_ops, &g_smu, arg, &resp, &q, &f)
              : in->op == 13 ? ps5_smu_gpu_unforce(&g_smu_ops, &g_smu, &resp)
              : in->op == 20 ? ps5_smu_cpu_oc_reset(&g_smu_ops, &g_smu, &resp)
              : in->op == 21 ? ps5_smu_boost_enter_p3(&g_smu_ops, &g_smu, arg, &resp)   /* v1.15.0 */
              : in->op == 22 ? ps5_smu_boost_enter_window(&g_smu_ops, &g_smu, (uint32_t)g_win_p2, arg, &resp)   /* v1.22.0 */
              : queue == 3 ? ps5_smu_test_send(&g_smu_ops, &g_smu, msg, arg, &resp, &value)
                            : ps5_smu_send(&g_smu_ops, &g_smu, msg, arg, &resp, &value);
    if (o->status == 0 && (in->op == 1 || in->op == 6)) InterlockedExchange(&g_last_gfx_req, (LONG)arg);   /* v1.22.0: sent again after a bridge entry */
    if (o->status == 0 && (in->op == 2 || in->op == 3 || in->op == 5 || in->op == 21 || in->op == 22)) {   /* v1.22.0: someone else set the window */
        InterlockedExchange(&g_br_open, in->op == 3 ? 0 : 1); g_br_cur_p3 = g_br_cur_p2 = 0; }
    if (o->status == 0) {                                 /* v1.14.0: remember what is changed */
        if (in->op == 9 || in->op == 11) InterlockedExchange(&g_oc_gpu, 1);
        else if (in->op == 13) InterlockedExchange(&g_oc_gpu, 0);
        else if ((in->op == 16 && arg != PS5_SMU_CPU_BOOST_DEFAULT) || (in->op == 17 && arg != 0)) InterlockedExchange(&g_oc_cpu, 1);
        else if (in->op == 20) InterlockedExchange(&g_oc_cpu, 0);
    }
    if (query_mhz) *query_mhz = q;
    if (freq_mhz) *freq_mhz = f;
    o->resp = resp;
    o->mhz = (in->op == 0 || in->op == 4 || in->op == 7 || in->op == 8 || in->op == 14 || in->op == 15) ? value : arg;
    o->wait_before = g_smu.last_wait_before; o->wait_after = g_smu.last_wait_after; o->poisoned = (ULONG)g_smu.poisoned;
    ExReleaseFastMutex(&g_smn_lock);
    return STATUS_SUCCESS;
}

/* v1.14.0: take forced GFX clock/voltage and the CPU boost/curve back (PASSIVE: stop, remove, unload, S5). Limits
 * (0x8B/0x8C) stay: the allow-list only ever lowers them. */
static void oc_safe_reset(const char *why)
{
    uint32_t resp = 0; int g = -9, c = -9;
    if (KeGetCurrentIrql() != PASSIVE_LEVEL || (!g_oc_gpu && !g_oc_cpu)) return;
    ExAcquireFastMutex(&g_smn_lock);
    if (InterlockedExchange(&g_oc_gpu, 0)) g = ps5_smu_gpu_unforce(&g_smu_ops, &g_smu, &resp);
    if (InterlockedExchange(&g_oc_cpu, 0)) c = ps5_smu_cpu_oc_reset(&g_smu_ops, &g_smu, &resp);
    ExReleaseFastMutex(&g_smn_lock);
    DbgPrintEx(DPFLTR_IHVDRIVER_ID, DPFLTR_ERROR_LEVEL, "ps5pwr: OC reset (%s): gpu %d cpu %d\n", why, g, c);
}
/* bugcheck: HIGH_LEVEL, no HAL bus calls and no mutex - config mechanism #1 (0xCF8/0xCFC) to 00:00.0 0x60/0x64 directly,
 * skipped when the mailbox lock is held (another thread may be inside a message). Fresh mailbox state, same waits. */
static __forceinline void port_out32(USHORT p, ULONG v) { __asm__ volatile("outl %0, %1" : : "a"(v), "Nd"(p)); }
static __forceinline ULONG port_in32(USHORT p) { ULONG v; __asm__ volatile("inl %1, %0" : "=a"(v) : "Nd"(p)); return v; }
static int cf8_smn(uint32_t addr, uint32_t *rd, uint32_t wr, int write)
{
    ULONG old;
    port_out32(0xCF8, 0x80000060u); old = port_in32(0xCFC);
    port_out32(0xCFC, addr);
    port_out32(0xCF8, 0x80000064u);
    if (write) port_out32(0xCFC, wr); else *rd = port_in32(0xCFC);
    port_out32(0xCF8, 0x80000060u); port_out32(0xCFC, old);
    return 0;
}
static int cf8_rd(void *c, uint32_t a, uint32_t *v) { UNREFERENCED_PARAMETER(c); return cf8_smn(a, v, 0, 0); }
static int cf8_wr(void *c, uint32_t a, uint32_t v) { UNREFERENCED_PARAMETER(c); return cf8_smn(a, NULL, v, 1); }
static VOID oc_bugcheck(PVOID buf, ULONG len)
{
    static const struct ps5_smn_ops ops = { NULL, cf8_rd, cf8_wr, smu_stall };
    struct ps5_smu_state st = { 0 }; uint32_t resp = 0;
    UNREFERENCED_PARAMETER(buf); UNREFERENCED_PARAMETER(len);
    if ((!g_oc_gpu && !g_oc_cpu) || g_smn_lock.Count != FM_LOCK_BIT) return;   /* nothing changed, or the mailbox is in use */
    if (g_oc_gpu) (void)ps5_smu_gpu_unforce(&ops, &st, &resp);
    if (g_oc_cpu) (void)ps5_smu_cpu_oc_reset(&ops, &st, &resp);
    g_oc_gpu = g_oc_cpu = 0;
}

/* v1.10.3: per-core DPM_WAC weights (PS5 Linux update_bapm_weights_smp): clear DPM_CFG.ACCESS_DIS, write the 21
 * index/data pairs of parameter set 2, restore DPM_CFG. Runs on every processor at IPI level. */
static __forceinline ULONG64 rdmsr64(ULONG m) { ULONG lo, hi; __asm__ volatile("rdmsr" : "=a"(lo), "=d"(hi) : "c"(m)); return ((ULONG64)hi << 32) | lo; }
static __forceinline void wrmsr64(ULONG m, ULONG64 v) { __asm__ volatile("wrmsr" : : "c"(m), "a"((ULONG)v), "d"((ULONG)(v >> 32))); }
static volatile LONG g_bapm_cpus_ok;
static ULONG64 g_bapm_cfg_before, g_bapm_cfg_after;
static KIPI_BROADCAST_WORKER bapm_msr_ipi;
static ULONG_PTR bapm_msr_ipi(ULONG_PTR arg)
{
    const uint64_t *wac = ps5_bapm_dpm_wac();
    ULONG64 cfg = rdmsr64(PS5_MSR_DPM_CFG);
    UNREFERENCED_PARAMETER(arg);
    wrmsr64(PS5_MSR_DPM_CFG, cfg & ~PS5_MSR_ACCESS_DIS);
    for (ULONG i = 0; i < 21; i++) { wrmsr64(PS5_MSR_DPM_WAC_INDEX, i); wrmsr64(PS5_MSR_DPM_WAC_DATA, wac[i]); }
    wrmsr64(PS5_MSR_DPM_CFG, cfg);
    if (KeGetCurrentProcessorNumberEx(NULL) == 0) { g_bapm_cfg_before = cfg; g_bapm_cfg_after = rdmsr64(PS5_MSR_DPM_CFG); }
    InterlockedIncrement(&g_bapm_cpus_ok);
    return 0;
}

/* v1.21.0: HWCR.CpbDis off on every processor (IPI level, like the DPM_WAC writes above) */
static ULONG reg_dword(PCWSTR name, ULONG def);
static void reg_set(PCWSTR name, ULONG type, const void *data, ULONG bytes);
#define PS5_MSR_HWCR    0xC0010015u
#define PS5_HWCR_CPBDIS (1ull << 25)
static volatile LONG g_cpb_ok, g_cpb_was_dis;
static KIPI_BROADCAST_WORKER cpb_ipi;
static ULONG_PTR cpb_ipi(ULONG_PTR arg)
{
    ULONG64 v = rdmsr64(PS5_MSR_HWCR);
    UNREFERENCED_PARAMETER(arg);
    if (v & PS5_HWCR_CPBDIS) { InterlockedIncrement(&g_cpb_was_dis); wrmsr64(PS5_MSR_HWCR, v & ~PS5_HWCR_CPBDIS); }
    if (!(rdmsr64(PS5_MSR_HWCR) & PS5_HWCR_CPBDIS)) InterlockedIncrement(&g_cpb_ok);
    return 0;
}
static void cpb_enable(void)
{
    ULONG ok, was;
    if (!reg_dword(L"EnableCpb", 1)) return;
    g_cpb_ok = g_cpb_was_dis = 0;
    KeIpiGenericCall(cpb_ipi, 0);
    ok = (ULONG)g_cpb_ok; was = (ULONG)g_cpb_was_dis;
    reg_set(L"CpbCpusOk", REG_DWORD, &ok, sizeof(ok));
    reg_set(L"CpbWasDisabled", REG_DWORD, &was, sizeof(was));
}

/* v1.22.0 + v1.36.0: CPU clock bridge - Windows P-state requests (PStateCtl) -> per-core MP1 RequestCorePstate (0x0B)
 * when out of boost (ps5-linux 0f615dc9 / 768f934b, CPU models 0x46 Launch & 0x48 Slim), and SMU boost window ceiling
 * when any core asks for P0 (all cores reset to P0 via 0x0B(0xFF, 0) before entering Boost). */
#include "../../firmware/ps5-pstate-ssdt.h"
#define PS5_MSR_PSTATE_CURLIM 0xC0010061u
#define PS5_MSR_PSTATE_CTL    0xC0010062u
#define PS5_MSR_PSTATE_DEF0   0xC0010064u
#define PS5_CPU_CORES         8u
static struct ps5_pstate g_br_ps[PS5_PSS_MAX];
static ULONG g_br_n, g_br_init, g_br_dead, g_br_errs, g_br_low, g_br_high, g_br_ticks, g_br_entries, g_br_logged_ceiling = 0xffffffffu, g_br_logged_idx = 0xffffffffu, g_br_logged_entries = 0xffffffffu;
static ULONG g_br_cfg_on = 1, g_br_cfg_pause, g_br_cfg_cpu_max = 3500, g_br_cfg_cpu_min = 800, g_br_cfg_gpu_min = 500, g_br_cfg_gpu_max = 2230;
static ULONG g_br_cpupstate_hw, g_br_cpupstate_cfg = 1, g_br_cpupstate_dead, g_br_cpupstate_updates, g_br_cpupstate_logged_mask = 0xffffffffu, g_br_cpupstate_logged_updates = 0xffffffffu;
static LONG g_br_last_rc, g_br_last_reset_rc;
static volatile LONG g_br_minidx;
static volatile LONG g_br_core_min[PS5_CPU_CORES];
static LONG g_br_core_sent[PS5_CPU_CORES];
static void cpuid_leaf(ULONG leaf, ULONG *a, ULONG *b, ULONG *c, ULONG *d)
{
    ULONG ra, rb, rc, rd;
    __asm__ volatile("cpuid" : "=a"(ra), "=b"(rb), "=c"(rc), "=d"(rd) : "a"(leaf), "c"(0));
    if (a) *a = ra;
    if (b) *b = rb;
    if (c) *c = rc;
    if (d) *d = rd;
}
static ULONG cpu_is_ps5_pstate_model(void)
{
    ULONG eax = 0, ebx = 0, ecx = 0, edx = 0;
    cpuid_leaf(0u, &eax, &ebx, &ecx, &edx);
    /* "AuthenticAMD": ebx='Auth', edx='enti', ecx='cAMD' */
    if (ebx != 0x68747541u || edx != 0x69746E65u || ecx != 0x444D4163u) return 0u;
    cpuid_leaf(1u, &eax, &ebx, &ecx, &edx);
    ULONG base_fam = (eax >> 8) & 0xFu;
    ULONG fam = base_fam == 0xFu ? base_fam + ((eax >> 20) & 0xFFu) : base_fam;
    ULONG model = ((eax >> 4) & 0xFu) | (((eax >> 16) & 0xFu) << 4);
    /* 0x46: PS5 Launch (Oberon), 0x48: PS5 Slim (CFI-2000), 0x4D: PS5 Pro (Viola) - per-core MP1 P-state control (0x0B/0x0C) */
    return (fam == 0x17u && (model == 0x46u || model == 0x48u || model == 0x4Du)) ? 1u : 0u;
}
static ULONG cpu_phys_core_id(void)
{
    ULONG max_ext = 0, ebx = 0;
    cpuid_leaf(0x80000000u, &max_ext, NULL, NULL, NULL);
    if (max_ext >= 0x8000001Eu) {
        cpuid_leaf(0x8000001Eu, NULL, &ebx, NULL, NULL);
        return ebx & 0xFFu;
    }
    cpuid_leaf(1u, NULL, &ebx, NULL, NULL);
    return ((ebx >> 24) >> 1) & 7u;
}
static KIPI_BROADCAST_WORKER br_ipi;
static ULONG_PTR br_ipi(ULONG_PTR arg)
{
    LONG idx = (LONG)(rdmsr64(PS5_MSR_PSTATE_CTL) & 7), cur;
    ULONG core = cpu_phys_core_id();
    UNREFERENCED_PARAMETER(arg);
    do { cur = g_br_minidx; if (idx >= cur) break; } while (InterlockedCompareExchange(&g_br_minidx, idx, cur) != cur);
    if (core < PS5_CPU_CORES) {
        do { cur = g_br_core_min[core]; if (idx >= cur) break; } while (InterlockedCompareExchange(&g_br_core_min[core], idx, cur) != cur);
    }
    return 0;
}
static void br_reload(void)                                  /* once per second: Parameters */
{
    ULONG gpu_stock = g_is_viola ? 2350u : 2230u;
    g_br_cfg_on = reg_dword(L"CpuBridge", 1) ? 1 : 0;
    g_br_cfg_pause = reg_dword(L"CpuBridgePause", 0) ? 1 : 0;
    g_br_cpupstate_cfg = reg_dword(L"CpuCorePstates", 1) ? 1 : 0;
    g_br_cfg_cpu_max = reg_dword(L"BridgeCpuMaxMhz", 3500); g_br_cfg_cpu_min = reg_dword(L"BridgeCpuMinMhz", 800);
    g_br_cfg_gpu_max = reg_dword(L"BridgeGpuMaxMhz", gpu_stock); g_br_cfg_gpu_min = reg_dword(L"BridgeGpuMinMhz", 500);
    if (g_br_cfg_cpu_max < 800 || g_br_cfg_cpu_max > 3800) g_br_cfg_cpu_max = 3500;
    if (g_br_cfg_cpu_min < 800 || g_br_cfg_cpu_min > g_br_cfg_cpu_max) g_br_cfg_cpu_min = 800;
    if (g_br_cfg_gpu_max < 500 || g_br_cfg_gpu_max > 2400) g_br_cfg_gpu_max = gpu_stock;
    if (g_br_cfg_gpu_min < 500 || g_br_cfg_gpu_min > g_br_cfg_gpu_max) g_br_cfg_gpu_min = 500;
}
static int br_core_send(uint8_t core_mask, uint8_t pstate)
{
    PCI_SLOT_NUMBER slot; ULONG id = 0; uint32_t resp = 0; int rc;
    slot.u.AsULONG = 0;
    ExAcquireFastMutex(&g_smn_lock);
    if (HalGetBusDataByOffset(PCIConfiguration, 0, slot.u.AsULONG, &id, 0, sizeof(id)) != sizeof(id) || (id & 0xffff) != 0x1022 || g_smu.poisoned) {
        ExReleaseFastMutex(&g_smn_lock); return -7;
    }
    rc = ps5_smu_request_core_pstate(&g_smu_ops, &g_smu, core_mask, pstate, &resp);
    ExReleaseFastMutex(&g_smn_lock);
    return rc;
}
static void br_cores_reset_p0(void)
{
    int rc;
    if (!g_br_cpupstate_hw || g_br_cpupstate_dead || ps5_smu_blocked()) return;
    rc = br_core_send(0xFFu, 0u);
    if (rc == 0) {
        for (ULONG c = 0; c < PS5_CPU_CORES; c++) g_br_core_sent[c] = 0;
        g_br_last_reset_rc = 0;
        return;
    }
    /* v1.36.33 (#157): fall back to per-core P0 reset if broadcast mask 0xFF is rejected on any SMU revision */
    int last_err = rc;
    int any_fail = 0;
    for (ULONG c = 0; c < PS5_CPU_CORES; c++) {
        int crc = br_core_send((uint8_t)(1u << c), 0u);
        if (crc == 0) { g_br_core_sent[c] = 0; g_br_cpupstate_updates++; }
        else { g_br_core_sent[c] = -1; last_err = crc; any_fail = 1; }
    }
    g_br_last_reset_rc = any_fail ? last_err : 0;
    { ULONG v = (ULONG)g_br_last_reset_rc; reg_set(L"CpuCorePstateResetRc", REG_DWORD, &v, sizeof(v)); }
}
static void br_cores_invalidate(void)
{
    for (ULONG c = 0; c < PS5_CPU_CORES; c++) g_br_core_sent[c] = -1;
}
/* send floor/ceiling (open = 1) or close the window (open = 0); the GFXCLK request goes again after it. PASSIVE. */
static int br_send(int open, uint32_t p2, uint32_t p3)
{
    PCI_SLOT_NUMBER slot; ULONG id = 0; uint32_t resp = 0; int rc; LONG g;
    slot.u.AsULONG = 0;
    ExAcquireFastMutex(&g_smn_lock);
    if (HalGetBusDataByOffset(PCIConfiguration, 0, slot.u.AsULONG, &id, 0, sizeof(id)) != sizeof(id) || (id & 0xffff) != 0x1022 || g_smu.poisoned) {
        ExReleaseFastMutex(&g_smn_lock); return -7;
    }
    rc = open ? ps5_smu_boost_enter_window(&g_smu_ops, &g_smu, p2, p3, &resp)
              : ps5_smu_send(&g_smu_ops, &g_smu, PS5_SMU_MSG_UNIVERSAL_EXIT, 0, &resp, (uint32_t *)0);
    g = g_last_gfx_req;
    if (rc == 0 && g > 0) (void)ps5_smu_send(&g_smu_ops, &g_smu, PS5_SMU_MSG_REQUEST_GFXCLK, (uint32_t)g, &resp, (uint32_t *)0);
    ExReleaseFastMutex(&g_smn_lock);
    return rc;
}
static ULONG br_pack_core_mask(void)
{
    ULONG mask = 0;
    for (ULONG c = 0; c < PS5_CPU_CORES; c++) {
        ULONG v = (g_br_core_sent[c] >= 0 && g_br_core_sent[c] <= 7) ? (ULONG)g_br_core_sent[c] : 0xFu;
        mask |= (v << (c * 4u));
    }
    return mask;
}
static void br_tick(int second)                               /* hotplug thread, every 250 ms */
{
    if (ps5_smu_blocked() || (g_is_viola && !g_viola_fw_ready)) return;   /* v1.27.0 / v1.36.12: wait on PS5 Pro until Viola firmware loads */
    ULONG idx, want, cur; uint32_t p2, p3; int rc;
    if (second) br_reload();
    if (g_br_dead) return;
    if (!g_br_init) {
        ULONG64 def[PS5_PSS_MAX];
        for (ULONG i = 0; i < PS5_PSS_MAX; i++) def[i] = rdmsr64(PS5_MSR_PSTATE_DEF0 + i);
        g_br_n = ps5_pstate_decode(def, rdmsr64(PS5_MSR_PSTATE_CURLIM), g_br_ps);
        g_br_cpupstate_hw = cpu_is_ps5_pstate_model();
        br_cores_invalidate();
        g_br_init = 1;
        { ULONG v = g_br_n; reg_set(L"CpuBridgeStates", REG_DWORD, &v, sizeof(v)); }
        { ULONG v = g_br_cpupstate_hw; reg_set(L"CpuCorePstatesHw", REG_DWORD, &v, sizeof(v)); }
    }
    if (!g_br_cfg_on || g_br_n < 2) {
        g_br_low = g_br_high = 0;
        if (g_br_open && !g_br_cfg_on) { (void)br_send(0, 0, 0); InterlockedExchange(&g_br_open, 0); g_br_cur_p3 = g_br_cur_p2 = 0; }
        if (!g_br_cfg_on) br_cores_reset_p0();
        return;
    }
    if (g_br_cfg_pause) {                                     /* window closed (the ThermalManager asks for it under full GPU load) */
        g_br_low = g_br_high = 0;
        if (g_br_open) { (void)br_send(0, 0, 0); InterlockedExchange(&g_br_open, 0); g_br_cur_p3 = g_br_cur_p2 = 0; }
        br_cores_reset_p0();
        return;
    }
    g_br_minidx = 7;
    for (ULONG c = 0; c < PS5_CPU_CORES; c++) g_br_core_min[c] = 7;
    KeIpiGenericCall(br_ipi, 0);
    idx = (ULONG)g_br_minidx;
    ULONG p0_cores = 0;
    for (ULONG c = 0; c < PS5_CPU_CORES; c++) { if (g_br_core_min[c] == 0) p0_cores++; }
    int want_boost = 0;
    if (idx == 0) {
        if (g_br_open || p0_cores >= 2) { g_br_high = 2; want_boost = 1; }
        else if (++g_br_high >= 2) { want_boost = 1; }
    } else {
        g_br_high = 0;
    }

    /* v1.36.0 (ps5-linux 0f615dc9 / 768f934b): per-core MP1 P-state scaling when no multi-core/sustained P0 boost is active */
    int use_percore = (g_br_cpupstate_hw && g_br_cpupstate_cfg && !g_br_cpupstate_dead) ? 1 : 0;
    if (use_percore) {
        if (want_boost) {
            /* Boost needed: put every core at P0 first so none stays stuck in a remapped SMU state, then enter boost window */
            g_br_low = 0;
            p2 = (g_br_cfg_gpu_min << 16) | g_br_cfg_cpu_min;
            p3 = (g_br_cfg_gpu_max << 16) | g_br_cfg_cpu_max;
            cur = (ULONG)g_br_cur_p3;
            if (++g_br_ticks >= 240) { g_br_ticks = 0; if (g_br_open) { g_br_cur_p3 = g_br_cur_p2 = 0; cur = 0; } }
            if (!g_br_open || cur != p3 || (ULONG)g_br_cur_p2 != p2) {
                br_cores_reset_p0();
                rc = br_send(1, p2, p3);
                g_br_last_rc = rc;
                if (rc == 0) { g_br_cur_p3 = (LONG)p3; g_br_cur_p2 = (LONG)p2; InterlockedExchange(&g_br_open, 1); g_br_errs = 0; g_br_entries++; }
                else if (++g_br_errs >= 3) { g_br_dead = 1; { ULONG v = (ULONG)(LONG)rc; reg_set(L"CpuBridgeError", REG_DWORD, &v, sizeof(v)); } }
            }
            goto report;
        }
        /* No sustained/multi-core P0 request: hold boost briefly (1 s) to prevent flapping, then drop to per-core P-states */
        if (g_br_open && ++g_br_low < 4) goto report;
        g_br_low = 0;
        if (g_br_open) {
            (void)br_send(0, 0, 0);
            InterlockedExchange(&g_br_open, 0);
            g_br_cur_p3 = g_br_cur_p2 = 0;
            br_cores_invalidate();
        }
        for (ULONG c = 0; c < PS5_CPU_CORES; c++) {
            ULONG p = (ULONG)g_br_core_min[c];
            if (p >= g_br_n) p = g_br_n - 1u;
            while (p > 0 && g_br_ps[p].mhz < g_br_cfg_cpu_min) p--;
            while (p + 1u < g_br_n && g_br_ps[p].mhz > g_br_cfg_cpu_max) p++;
            if (g_br_core_sent[c] == (LONG)p) continue;
            rc = br_core_send((uint8_t)(1u << c), (uint8_t)p);
            if (rc == 0) {
                g_br_core_sent[c] = (LONG)p;
                g_br_cpupstate_updates++;
            } else {
                g_br_core_sent[c] = -1;
                if (rc == -5 && g_br_cpupstate_updates == 0) {
                    /* SMU rejected 0x0B on first attempt: fall back permanently to legacy window bridge */
                    g_br_cpupstate_dead = 1;
                    use_percore = 0;
                    break;
                }
            }
        }
        if (use_percore) {
            /* Keep g_br_cur_p3 low word reflecting highest active core MHz (clamped to configured ceiling) for dashboard/telemetry readers */
            ULONG hi_mhz = idx < g_br_n ? g_br_ps[idx].mhz : g_br_cfg_cpu_min;
            if (hi_mhz > g_br_cfg_cpu_max) hi_mhz = g_br_cfg_cpu_max;
            if (hi_mhz < g_br_cfg_cpu_min) hi_mhz = g_br_cfg_cpu_min;
            g_br_cur_p3 = (LONG)((g_br_cfg_gpu_max << 16) | hi_mhz);
            goto report;
        }
    }

    want = (want_boost || idx >= g_br_n) ? g_br_cfg_cpu_max : g_br_ps[idx].mhz;
    if (want > g_br_cfg_cpu_max) want = g_br_cfg_cpu_max;
    if (want < g_br_cfg_cpu_min) want = g_br_cfg_cpu_min;
    p2 = (g_br_cfg_gpu_min << 16) | g_br_cfg_cpu_min; p3 = (g_br_cfg_gpu_max << 16) | want;
    cur = (ULONG)g_br_cur_p3;
    if (++g_br_ticks >= 240) { g_br_ticks = 0; if (g_br_open) { g_br_cur_p3 = g_br_cur_p2 = 0; cur = 0; } }   /* v1.22.1: every 60 s again (the window may have been closed elsewhere) */
    if (g_br_open && cur == p3 && (ULONG)g_br_cur_p2 == p2) { g_br_low = 0; goto report; }
    if (g_br_open && (ULONG)g_br_cur_p2 == p2 && (cur >> 16) == (p3 >> 16) && (p3 & 0xffffu) < (cur & 0xffffu) && ++g_br_low < 4) goto report;   /* down after 1 s (fewer switches under changing load) */
    g_br_low = 0;
    rc = br_send(1, p2, p3);
    if (rc == 0) { g_br_cur_p3 = (LONG)p3; g_br_cur_p2 = (LONG)p2; InterlockedExchange(&g_br_open, 1); g_br_errs = 0; g_br_entries++; }
    else if (++g_br_errs >= 3) { g_br_dead = 1; { ULONG v = (ULONG)(LONG)rc; reg_set(L"CpuBridgeError", REG_DWORD, &v, sizeof(v)); } }
report:
    if (second) {
        ULONG mask = br_pack_core_mask();
        ULONG pc_active = (g_br_cpupstate_hw && g_br_cpupstate_cfg && !g_br_cpupstate_dead) ? 1u : 0u;
        if ((ULONG)(g_br_cur_p3 & 0xffff) != g_br_logged_ceiling || idx != g_br_logged_idx || mask != g_br_cpupstate_logged_mask ||
            g_br_entries != g_br_logged_entries || g_br_cpupstate_updates != g_br_cpupstate_logged_updates) {
            ULONG c = (ULONG)(g_br_cur_p3 & 0xffff), st = g_br_entries, up = g_br_cpupstate_updates, lrc = (ULONG)g_br_last_rc;
            reg_set(L"CpuBridgeCeiling", REG_DWORD, &c, sizeof(c)); reg_set(L"CpuBridgeMinIdx", REG_DWORD, &idx, sizeof(idx));
            reg_set(L"CpuBridgeEntries", REG_DWORD, &st, sizeof(st));
            reg_set(L"CpuBridgeLastRc", REG_DWORD, &lrc, sizeof(lrc));
            reg_set(L"CpuCorePstatesActive", REG_DWORD, &pc_active, sizeof(pc_active));
            reg_set(L"CpuCorePstateMask", REG_DWORD, &mask, sizeof(mask));
            reg_set(L"CpuCorePstateUpdates", REG_DWORD, &up, sizeof(up));
            g_br_logged_ceiling = c; g_br_logged_idx = idx; g_br_cpupstate_logged_mask = mask;
            g_br_logged_entries = st; g_br_cpupstate_logged_updates = up;
        }
    }
}

static NTSTATUS bapm_call(const PS5PWR_BAPM_IN2 *in, PS5PWR_BAPM_OUT *o)
{
    PCI_SLOT_NUMBER slot; ULONG id = 0; uint32_t resp = 0, mode = 0;
    struct ps5_bapm_report r;
    uint32_t pct = in->op == 3 ? in->gfx_pct : 100u;
    if (in->op != 1 && in->op != 2 && in->op != 3) return STATUS_INVALID_PARAMETER;
    if (pct < PS5_BAPM_GFX_PCT_MIN || pct > 100u) return STATUS_INVALID_PARAMETER;
    RtlZeroMemory(&r, sizeof(r));
    slot.u.AsULONG = 0;
    ExAcquireFastMutex(&g_smn_lock);
    if (HalGetBusDataByOffset(PCIConfiguration, 0, slot.u.AsULONG, &id, 0, sizeof(id)) != sizeof(id) || (id & 0xffff) != 0x1022) {
        ExReleaseFastMutex(&g_smn_lock); return STATUS_DEVICE_NOT_READY;
    }
    if (g_is_viola && !g_viola_fw_ready) {
        o->status = -7; o->poisoned = (ULONG)g_smu.poisoned;
        ExReleaseFastMutex(&g_smn_lock); return STATUS_SUCCESS;
    }
    o->cpus_total = KeQueryActiveProcessorCountEx(ALL_PROCESSOR_GROUPS);
    if (in->op == 2) {                                    /* read only */
        o->status = ps5_smu_test_send(&g_smu_ops, &g_smu, PS5_SMU_TEST_GET_WC_CPU, 0, &resp, &mode);
        o->resp = resp; o->wc_before = o->wc_after = mode;
    } else {
        o->status = ps5_smu_bapm_prepare(&g_smu_ops, &g_smu, &r);   /* UniversalModeExit, WC CPU = 1 */
        if (!o->status) {
            g_bapm_cpus_ok = 0;
            KeIpiGenericCall(bapm_msr_ipi, 0);                       /* DPM_WAC on every processor */
            o->cpus_ok = (ULONG)g_bapm_cpus_ok; o->dpm_cfg_before = g_bapm_cfg_before; o->dpm_cfg_after = g_bapm_cfg_after;
            o->status = ps5_smu_bapm_weights_scaled(&g_smu_ops, &g_smu, &r, pct);   /* L3 / GFX weights, BAPM params */
        }
        o->step = r.step; o->index = r.index; o->resp = r.resp; o->wc_before = r.wc_before; o->wc_after = r.wc_after;
        o->l3_sent = r.l3_sent; o->gfx_sent = r.gfx_sent; o->param_sent = r.param_sent;
    }
    o->poisoned = (ULONG)g_smu.poisoned;
    ExReleaseFastMutex(&g_smn_lock);
    return STATUS_SUCCESS;
}

/* ---------------------------------------------------------------- helpers */
static NTSTATUS forward_sync_done(PDEVICE_OBJECT d, PIRP irp, PVOID ctx)
{
    UNREFERENCED_PARAMETER(d);
    if (irp->PendingReturned) KeSetEvent((PKEVENT)ctx, IO_NO_INCREMENT, FALSE);
    return STATUS_MORE_PROCESSING_REQUIRED;
}
static NTSTATUS forward_sync(PEXT e, PIRP irp)
{
    KEVENT ev;
    KeInitializeEvent(&ev, NotificationEvent, FALSE);
    IoCopyCurrentIrpStackLocationToNext(irp);
    IoSetCompletionRoutine(irp, forward_sync_done, &ev, TRUE, TRUE, TRUE);
    NTSTATUS st = IoCallDriver(e->lower, irp);
    if (st == STATUS_PENDING) { KeWaitForSingleObject(&ev, Executive, KernelMode, FALSE, NULL); st = irp->IoStatus.Status; }
    return st;
}
static void unmap(PEXT e)
{
    if (e->mbox) { MmUnmapIoSpace((PVOID)e->mbox, PAGE_SIZE); e->mbox = NULL; }
    if (e->bell) { MmUnmapIoSpace((PVOID)e->bell, PAGE_SIZE); e->bell = NULL; }
    if (e->rtc_mmio) { MmUnmapIoSpace((PVOID)e->rtc_mmio, PAGE_SIZE); e->rtc_mmio = NULL; }
}
/* v1.2: read config space through the PCI bus driver (PDO) */
static NTSTATUS read_config(PEXT e, ULONG off, PVOID buf, ULONG len)
{
    KEVENT ev; IO_STATUS_BLOCK io;
    KeInitializeEvent(&ev, NotificationEvent, FALSE);
    PIRP irp = IoBuildSynchronousFsdRequest(IRP_MJ_PNP, e->lower, NULL, 0, NULL, &ev, &io);
    if (!irp) return STATUS_INSUFFICIENT_RESOURCES;
    irp->IoStatus.Status = STATUS_NOT_SUPPORTED;
    PIO_STACK_LOCATION s = IoGetNextIrpStackLocation(irp);
    s->MinorFunction = IRP_MN_READ_CONFIG;
    s->Parameters.ReadWriteConfig.WhichSpace = PCI_WHICHSPACE_CONFIG;
    s->Parameters.ReadWriteConfig.Buffer = buf;
    s->Parameters.ReadWriteConfig.Offset = off;
    s->Parameters.ReadWriteConfig.Length = len;
    NTSTATUS st = IoCallDriver(e->lower, irp);
    if (st == STATUS_PENDING) { KeWaitForSingleObject(&ev, Executive, KernelMode, FALSE, NULL); st = io.Status; }
    return st;
}
/* mailbox = BAR4 (4 KiB window), doorbell = BAR2 + 0x108000 - exactly the UEFI HdmiProbeDxe constants
 * 0x85400000 / 0x85308000; the BARs come from config space, the window must also be in the resources */
static NTSTATUS map_resources(PEXT e, PCM_RESOURCE_LIST rl)
{
    PHYSICAL_ADDRESS mbox = { 0 }, bell = { 0 }, rtc_pa = { 0 }, b2_pa = { 0 }, b4_pa = { 0 };
    ULONG bar[6] = { 0 };
    if (!rl || !rl->Count) return STATUS_DEVICE_CONFIGURATION_ERROR;
    if (!NT_SUCCESS(read_config(e, 0x10, bar, sizeof(bar)))) return STATUS_DEVICE_CONFIGURATION_ERROR;
    ULONG64 bar2 = ((ULONG64)bar[3] << 32) | (bar[2] & ~0xFULL), bar4 = ((ULONG64)bar[5] << 32) | (bar[4] & ~0xFULL);
    PCM_PARTIAL_RESOURCE_LIST pl = &rl->List[0].PartialResourceList;
    for (ULONG i = 0; i < pl->Count; i++) {
        PCM_PARTIAL_RESOURCE_DESCRIPTOR d = &pl->PartialDescriptors[i];
        ULONG64 len, start;
        if (d->Type == CmResourceTypeMemory) len = d->u.Memory.Length;
        else if (d->Type == CmResourceTypeMemoryLarge) len = RtlCmDecodeMemIoResource(d, NULL);
        else continue;
        start = (ULONG64)d->u.Memory.Start.QuadPart;
        if (bar2 && start <= bar2 + DOORBELL_OFF && bar2 + DOORBELL_OFF + PAGE_SIZE <= start + len) bell.QuadPart = (LONGLONG)(bar2 + DOORBELL_OFF);
        if (bar2 && start <= bar2 && bar2 + PS5_SPCIE_BAR2_MIN_LEN <= start + len) b2_pa.QuadPart = (LONGLONG)bar2;
        if (bar4 && start <= bar4 && bar4 + PAGE_SIZE <= start + len) mbox.QuadPart = (LONGLONG)bar4;
        if (bar4 && start <= bar4 && bar4 + PS5_SPCIE_BAR4_MIN_LEN <= start + len) b4_pa.QuadPart = (LONGLONG)bar4;
        if (bar4 && start <= bar4 + PS5_RTC_BAR4_PAGE && bar4 + PS5_RTC_BAR4_PAGE + PAGE_SIZE <= start + len)
            rtc_pa.QuadPart = (LONGLONG)(bar4 + PS5_RTC_BAR4_PAGE);
    }
    e->mbox_pa = mbox; e->bell_pa = bell;
    e->bar2_pa = b2_pa; e->bar4_pa = b4_pa;
    if (!mbox.QuadPart || !bell.QuadPart) return STATUS_DEVICE_CONFIGURATION_ERROR;
    e->mbox = MmMapIoSpaceEx(mbox, PAGE_SIZE, PAGE_READWRITE | PAGE_NOCACHE);
    e->bell = MmMapIoSpaceEx(bell, PAGE_SIZE, PAGE_READWRITE | PAGE_NOCACHE);
    if (!e->mbox || !e->bell) { unmap(e); return STATUS_INSUFFICIENT_RESOURCES; }
    if (rtc_pa.QuadPart) e->rtc_mmio = MmMapIoSpaceEx(rtc_pa, PAGE_SIZE, PAGE_READWRITE | PAGE_NOCACHE);
    return STATUS_SUCCESS;
}
/* v1.36.0 (ps5-linux b33e7c53): read-only PS5 hardware RTC (Salina BAR4+0x80CC/D0 + ICC NVS part 4 correction) */
static int rtc_read_counter_hw(PEXT e, uint32_t *counter_out, uint32_t *status_out)
{
    if (!e || !e->rtc_mmio) return -1;
    for (unsigned i = 0; i < 16u; i++) {
        uint32_t before = READ_REGISTER_ULONG((volatile ULONG *)(e->rtc_mmio + PS5_RTC_STATUS_OFF));
        uint32_t first  = READ_REGISTER_ULONG((volatile ULONG *)(e->rtc_mmio + PS5_RTC_COUNTER_OFF));
        KeStallExecutionProcessor(100);
        uint32_t second = READ_REGISTER_ULONG((volatile ULONG *)(e->rtc_mmio + PS5_RTC_COUNTER_OFF));
        uint32_t after  = READ_REGISTER_ULONG((volatile ULONG *)(e->rtc_mmio + PS5_RTC_STATUS_OFF));
        if (status_out) *status_out = after;
        if (!ps5_rtc_status_valid(before) || !ps5_rtc_status_valid(after) || first == 0xFFFFFFFFu || second == 0xFFFFFFFFu)
            return -2;
        if (first == second) {
            if (counter_out) *counter_out = second;
            return 0;
        }
    }
    return -3;
}
static void rtc_init_once(PEXT e)
{
    if (!e || e->rtc_inited || !e->rtc_mmio) return;
    e->rtc_inited = 1;
    uint32_t counter = 0, status = 0;
    if (rtc_read_counter_hw(e, &counter, &status) != 0) {
        ULONG z = 0; reg_set(L"RtcValid", REG_DWORD, &z, sizeof(z));
        ps5_hp_log(e, "rtc: Salina counter invalid (status=%08lx)", (ULONG)status);
        return;
    }
    int ok = 1;
    RtlZeroMemory(e->rtc_nvs_buf, sizeof(e->rtc_nvs_buf));
    icc_acquire(e);
    for (unsigned i = 0; i < PS5_RTC_NVS_CHUNKS && ok; i++) {
        uint8_t req[6]; unsigned bytes = 0;
        ps5_rtc_build_nvs_read_req(i, req);
        int r = icc_query_robust(e, PS5_RTC_ICC_SERVICE_NVS, PS5_RTC_ICC_NVS_READ, req, sizeof(req), e->fc_io, sizeof(e->fc_io), &bytes);
        if (r != 0 || bytes < 2u + PS5_RTC_NVS_CHUNK_SIZE || ps5_rtc_le16(e->fc_io) != 0u) {
            ok = 0;
        } else {
            RtlCopyMemory(e->rtc_nvs_buf + i * PS5_RTC_NVS_CHUNK_SIZE, e->fc_io + 2u, PS5_RTC_NVS_CHUNK_SIZE);
        }
    }
    icc_release(e);
    int64_t corr = 0, utc = 0;
    int pr = ok ? ps5_rtc_parse_nvs_image(e->rtc_nvs_buf, &corr) : -10;
    RtlSecureZeroMemory(e->rtc_nvs_buf, sizeof(e->rtc_nvs_buf));
    if (pr >= 0 && ps5_rtc_compute_utc_checked(counter, corr, pr == 1, &utc) == 0) {
        e->rtc_correction = corr;
        e->rtc_last_counter = counter;
        e->rtc_last_status = status;
        e->rtc_valid = 1;
        ULONG v1 = 1u, unt = (pr == 1) ? 1u : 0u; LONGLONG c64 = corr, u64 = utc;
        reg_set(L"RtcValid", REG_DWORD, &v1, sizeof(v1));
        reg_set(L"RtcUntested", REG_DWORD, &unt, sizeof(unt));
        reg_set(L"RtcRawCounter", REG_DWORD, &counter, sizeof(counter));
        reg_set(L"RtcCorrection", REG_QWORD, &c64, sizeof(c64));
        reg_set(L"RtcUtcEpoch", REG_QWORD, &u64, sizeof(u64));
        ps5_hp_log(e, "rtc: valid counter=%lu corr=%lld utc=%lld untested=%lu", (ULONG)counter, (long long)corr, (long long)utc, (ULONG)unt);
    } else {
        ULONG z = 0; reg_set(L"RtcValid", REG_DWORD, &z, sizeof(z));
        ps5_hp_log(e, "rtc: NVS parse failed (ok=%d pr=%d counter=%lu)", ok, pr, (ULONG)counter);
    }
}
static void log_event(PDEVICE_OBJECT d, ULONG code, LONG a, LONG b)
{
    PIO_ERROR_LOG_PACKET p = IoAllocateErrorLogEntry(d, (UCHAR)(sizeof(IO_ERROR_LOG_PACKET) + 2 * sizeof(ULONG)));
    if (!p) return;
    p->ErrorCode = (NTSTATUS)0x40000000 | code;     /* informational */
    p->DumpDataSize = 2 * sizeof(ULONG);
    p->DumpData[0] = (ULONG)a; p->DumpData[1] = (ULONG)b;
    IoWriteErrorLogEntry(p);
}

/* ---------------------------------------------------------------- v1.4 hotplug (UNTESTED ON HARDWARE) */
static ULONGLONG now_ms(void) { return KeQueryInterruptTime() / 10000; }

/* ps5pwr-hotplug.c log sink: DbgPrintEx + ring read by IOCTL_PS5PWR_HOTPLUG; any IRQL <= DISPATCH, ANSI only */
void ps5_hp_log(void *ctx, const char *fmt, ...)
{
    PEXT e = ctx; CHAR line[HP_LOG_TEXT]; va_list ap; KIRQL irql;
    RtlZeroMemory(line, sizeof(line));                          /* v1.33: the whole line goes into the ring */
    va_start(ap, fmt);
    (void)RtlStringCbVPrintfA(line, sizeof(line), fmt, ap);     /* truncates, always terminated */
    va_end(ap);
    DbgPrintEx(DPFLTR_IHVDRIVER_ID, DPFLTR_ERROR_LEVEL, "ps5pwr: %s\n", line);
    if (!e) return;
    KeAcquireSpinLock(&e->log_lock, &irql);
    PS5PWR_HP_LOG *l = &e->log[e->log_next % HP_LOG_LINES];
    l->seq = ++e->log_next; l->ms = (ULONG)now_ms();
    RtlCopyMemory(l->text, line, sizeof(line));
    KeReleaseSpinLock(&e->log_lock, irql);
}

/* registry: <service>\Parameters, PASSIVE_LEVEL only */
static ULONG reg_dword(PCWSTR name, ULONG def)
{
    OBJECT_ATTRIBUTES oa; HANDLE h; UNICODE_STRING v; ULONG len = 0;
    ULONG buf[(sizeof(KEY_VALUE_PARTIAL_INFORMATION) + sizeof(ULONG) + 3) / 4];
    PKEY_VALUE_PARTIAL_INFORMATION p = (PKEY_VALUE_PARTIAL_INFORMATION)buf;
    if (!g_params.Length) return def;
    InitializeObjectAttributes(&oa, &g_params, OBJ_KERNEL_HANDLE | OBJ_CASE_INSENSITIVE, NULL, NULL);
    if (!NT_SUCCESS(ZwOpenKey(&h, KEY_READ, &oa))) return def;
    RtlInitUnicodeString(&v, name);
    NTSTATUS st = ZwQueryValueKey(h, &v, KeyValuePartialInformation, p, sizeof(buf), &len);
    ZwClose(h);
    return NT_SUCCESS(st) && p->Type == REG_DWORD && p->DataLength == sizeof(ULONG) ? *(ULONG *)p->Data : def;
}
/* v1.23.0: Parameters\Led - Users may read and set values (nothing else in Parameters), so the Dashboard changes the
 * light in real time without an administrator step; the ACL is (re)applied at every start */
static void led_key_ensure(void)
{
    UCHAR acl_buf[256]; PACL acl = (PACL)acl_buf; SECURITY_DESCRIPTOR sd; OBJECT_ATTRIBUTES oa; HANDLE hp, hl; UNICODE_STRING n; ULONG disp;
    if (!g_params.Length) return;
    if (!NT_SUCCESS(RtlCreateAcl(acl, sizeof(acl_buf), ACL_REVISION)) ||
        !NT_SUCCESS(RtlAddAccessAllowedAce(acl, ACL_REVISION, KEY_ALL_ACCESS, SeExports->SeLocalSystemSid)) ||
        !NT_SUCCESS(RtlAddAccessAllowedAce(acl, ACL_REVISION, KEY_ALL_ACCESS, SeExports->SeAliasAdminsSid)) ||
        !NT_SUCCESS(RtlAddAccessAllowedAce(acl, ACL_REVISION, KEY_READ | KEY_SET_VALUE, SeExports->SeAliasUsersSid)) ||
        !NT_SUCCESS(RtlCreateSecurityDescriptor(&sd, SECURITY_DESCRIPTOR_REVISION)) ||
        !NT_SUCCESS(RtlSetDaclSecurityDescriptor(&sd, TRUE, acl, FALSE))) return;
    InitializeObjectAttributes(&oa, &g_params, OBJ_KERNEL_HANDLE | OBJ_CASE_INSENSITIVE, NULL, NULL);
    if (!NT_SUCCESS(ZwCreateKey(&hp, KEY_ALL_ACCESS, &oa, 0, NULL, 0, &disp))) return;
    RtlInitUnicodeString(&n, L"Led");
    InitializeObjectAttributes(&oa, &n, OBJ_KERNEL_HANDLE | OBJ_CASE_INSENSITIVE, hp, &sd);
    if (NT_SUCCESS(ZwCreateKey(&hl, KEY_ALL_ACCESS, &oa, 0, NULL, 0, &disp))) {
        if (disp == REG_OPENED_EXISTING_KEY) (void)ZwSetSecurityObject(hl, DACL_SECURITY_INFORMATION, &sd);
        ZwClose(hl);
    }
    ZwClose(hp);
}
/* Parameters\Led\<name> as DWORD, def when absent; PASSIVE_LEVEL */
static ULONG led_reg(PCWSTR name, ULONG def)
{
    OBJECT_ATTRIBUTES oa; HANDLE hp, hl; UNICODE_STRING n, v; ULONG len = 0; NTSTATUS st;
    ULONG buf[(sizeof(KEY_VALUE_PARTIAL_INFORMATION) + sizeof(ULONG) + 3) / 4];
    PKEY_VALUE_PARTIAL_INFORMATION p = (PKEY_VALUE_PARTIAL_INFORMATION)buf;
    if (!g_params.Length) return def;
    InitializeObjectAttributes(&oa, &g_params, OBJ_KERNEL_HANDLE | OBJ_CASE_INSENSITIVE, NULL, NULL);
    if (!NT_SUCCESS(ZwOpenKey(&hp, KEY_READ, &oa))) return def;
    RtlInitUnicodeString(&n, L"Led");
    InitializeObjectAttributes(&oa, &n, OBJ_KERNEL_HANDLE | OBJ_CASE_INSENSITIVE, hp, NULL);
    st = ZwOpenKey(&hl, KEY_READ, &oa); ZwClose(hp);
    if (!NT_SUCCESS(st)) return def;
    RtlInitUnicodeString(&v, name);
    st = ZwQueryValueKey(hl, &v, KeyValuePartialInformation, p, sizeof(buf), &len);
    ZwClose(hl);
    return NT_SUCCESS(st) && p->Type == REG_DWORD && p->DataLength == sizeof(ULONG) ? *(ULONG *)p->Data : def;
}
static BOOLEAN reg_binary(PCWSTR name, PVOID out, ULONG exact_len)
{
    OBJECT_ATTRIBUTES oa; HANDLE h; UNICODE_STRING v; ULONG len = 0;
    ULONG buf[(sizeof(KEY_VALUE_PARTIAL_INFORMATION) + 32 + 3) / 4];
    PKEY_VALUE_PARTIAL_INFORMATION p = (PKEY_VALUE_PARTIAL_INFORMATION)buf;
    if (!g_params.Length || exact_len > 32) return FALSE;
    InitializeObjectAttributes(&oa, &g_params, OBJ_KERNEL_HANDLE | OBJ_CASE_INSENSITIVE, NULL, NULL);
    if (!NT_SUCCESS(ZwOpenKey(&h, KEY_READ, &oa))) return FALSE;
    RtlInitUnicodeString(&v, name);
    NTSTATUS st = ZwQueryValueKey(h, &v, KeyValuePartialInformation, p, sizeof(buf), &len);
    ZwClose(h);
    if (!NT_SUCCESS(st) || p->Type != REG_BINARY || p->DataLength != exact_len) return FALSE;
    RtlCopyMemory(out, p->Data, exact_len);
    return TRUE;
}
static void reg_set(PCWSTR name, ULONG type, const void *data, ULONG bytes)
{
    OBJECT_ATTRIBUTES oa; HANDLE h; UNICODE_STRING v; ULONG disp;
    if (!g_params.Length) return;
    InitializeObjectAttributes(&oa, &g_params, OBJ_KERNEL_HANDLE | OBJ_CASE_INSENSITIVE, NULL, NULL);
    if (!NT_SUCCESS(ZwCreateKey(&h, KEY_SET_VALUE, &oa, 0, NULL, REG_OPTION_NON_VOLATILE, &disp))) return;
    RtlInitUnicodeString(&v, name);
    (void)ZwSetValueKey(h, &v, 0, type, (PVOID)data, bytes);
    ZwClose(h);
}
static void reg_set_abs_dword(PCWSTR key_path, PCWSTR name, ULONG val)
{
    OBJECT_ATTRIBUTES oa; HANDLE h; UNICODE_STRING k, v; ULONG disp;
    RtlInitUnicodeString(&k, key_path);
    InitializeObjectAttributes(&oa, &k, OBJ_KERNEL_HANDLE | OBJ_CASE_INSENSITIVE, NULL, NULL);
    if (!NT_SUCCESS(ZwCreateKey(&h, KEY_SET_VALUE, &oa, 0, NULL, REG_OPTION_NON_VOLATILE, &disp))) return;
    RtlInitUnicodeString(&v, name);
    (void)ZwSetValueKey(h, &v, 0, REG_DWORD, &val, sizeof(val));
    ZwClose(h);
}
/* volatile runtime variables of our firmware (ps5-edid-info.h / ps5-hdmi-mode-var.h), PASSIVE_LEVEL only */
static GUID g_hp_guid = PS5_HDMI_MODE_VENDOR_GUID_INIT;
static NTSTATUS fw_var(PCWSTR name, PVOID buf, PULONG len)
{
    UNICODE_STRING n; ULONG attr = 0;
    RtlInitUnicodeString(&n, name);
    return ExGetFirmwareEnvironmentVariable(&n, &g_hp_guid, buf, len, &attr);
}

static void hp_sleep_ms(void *ctx, unsigned ms)
{
    UNREFERENCED_PARAMETER(ctx);
    LARGE_INTEGER dt;
    dt.QuadPart = -10000LL * (LONGLONG)ms;
    (void)KeDelayExecutionThread(KernelMode, FALSE, &dt);
}

static NTSTATUS pick_event_create(PEXT e);
/* boot EDID + current mode, HDMI config, HDMI events on. Returns HP_ARMED, HP_ARM_FAILED (retry) or HP_INACTIVE. */
static ULONG hp_arm(PEXT e, ULONG cfg)
{
    struct ps5_hp *hp = &e->hp; struct ps5_icc_io io;
    UCHAR mode_var[sizeof(struct ps5_hdmi_mode_var)];
    UCHAR edid_info_var[64];
    ULONG len = sizeof(hp->boot_edid);
    int var_r, cfg_r = 1, bridge_r = 0, ev_r = 1, kept = 0;
    hp->sleep_ms = hp_sleep_ms; hp->sleep_ctx = e;
    NTSTATUS st = fw_var(L"Ps5HdmiEdid", hp->boot_edid, &len);
    /* v1.7.2 : the boot EDID is only logged/reported, never compared. Booting without a display (or the
     * firmware EDID phase skipped) left hotplug off for the whole session, so a display plugged in later stayed black.
     * Missing EDID now only logs; the real gate is the converter check below (v1.18.0: FLAVA3 or VERDE). */
    if (!NT_SUCCESS(st) || len < 128) {
        ps5_hp_log(e, "hotplug: Ps5HdmiEdid unavailable (%08lx): no boot EDID (no display at boot?), arming anyway", (ULONG)st);
        hp->boot_edid_bytes = 0;
    } else {
        hp->boot_edid_bytes = len;
        ps5_hp_log(e, "hotplug: boot EDID %lu B crc %08x", len, ps5_hdmi_mode_crc32(hp->boot_edid, len));
    }
    len = sizeof(edid_info_var);
    if (NT_SUCCESS(fw_var(L"Ps5HdmiEdidInfo", edid_info_var, &len)) && len >= 24 &&
        *(const ULONG *)edid_info_var == 0x49444550u) {
        hp->frl_rate = (uint8_t)((edid_info_var[20] >> 1) & 0x07u);
        ps5_hp_log(e, "hotplug: boot Ps5HdmiEdidInfo raw0=%02x frl_rate=%u", edid_info_var[20], hp->frl_rate);
    }
    hp->source = PS5_HP_SRC_NONE; hp->mode_id = 0xffffffffu;
    len = sizeof(mode_var);
    st = fw_var(PS5_HDMI_MODE_VAR_NAME, mode_var, &len);
    if (!NT_SUCCESS(st)) ps5_hp_log(e, "hotplug: Ps5HdmiMode unavailable (%08lx): bridge readback", (ULONG)st);
    else if ((var_r = ps5_hp_mode_from_var(hp, mode_var, len)) != 0) ps5_hp_log(e, "hotplug: Ps5HdmiMode invalid (%d, %lu B)", var_r, len);
    /* v1.36.0 (ps5-linux c8fe83a4): read registry knobs at PASSIVE_LEVEL before acquiring icc_lock (FAST_MUTEX) */
    int verde_hide_hdr = reg_dword(L"VerdeHideHdr", 1) ? 1 : 0;
    int verde_hp_guard = reg_dword(L"VerdeHotplugGuard", 1) ? 1 : 0;
    int verde_frl = reg_dword(L"VerdeFrl", 0) ? 1 : 0;   /* EXPERIMENTAL: VERDE native HDMI 2.1 FRL (opt-in) */
    icc_acquire(e);
    if (!e->hp_stop && e->mbox) {
        icc_prepare(e);
        icc_io(e, &io, 12000); io.relax = icc_relax_yield;
        cfg_r = ps5_hdmi_read_config_events(&io, &hp->cfg, icc_note, e);
        /* v1.33: a missing HotplugMode keeps the firmware's picture where runtime programming is not confirmed (VERDE):
         * no HDMI events, no replay, the GPU driver's programs are refused (they need the armed state) */
        kept = !cfg_r && e->hp_default && ps5_hp_converter_ok(hp->cfg.converter) && !ps5_hp_converter_confirmed(hp->cfg.converter);
        if (!cfg_r && !kept && ps5_hp_converter_ok(hp->cfg.converter)) {
            /* v1.18.0: the bridge readback exists on FLAVA3 only (the firmware's VideoReadRegisters refuses VERDE); without
             * Ps5HdmiMode a VERDE console assumes the firmware default 1080p60, like a failed FLAVA3 readback */
            if (hp->source == PS5_HP_SRC_NONE && hp->cfg.converter == PS5_HP_CONVERTER_FLAVA3 && (bridge_r = ps5_hp_mode_from_bridge(hp, &io)) < 0) ps5_hp_mode_default(hp);
            if (hp->source == PS5_HP_SRC_NONE && hp->cfg.converter == PS5_HP_CONVERTER_VERDE) { ps5_hp_mode_default(hp); bridge_r = -1; }
            hp->mode = cfg;
            hp->verde_hide_hdr = verde_hide_hdr;
            hp->verde_hotplug_guard = verde_hp_guard;
            hp->verde_frl = verde_frl;
            ps5_hp_arm_reset(hp, now_ms());              /* drop pre-arm events, then events on */
            if (hp->cfg.converter == PS5_HP_CONVERTER_VERDE) {
                hp->frl_rate = ps5_hp_verde_frl_rate(hp);
                ps5_hp_log(e, "hotplug: VERDE FRL %s: VerdeFrl=%d, reported frl_rate=%u", hp->frl_rate ? "enabled" : "off/unsupported",
                           verde_frl, hp->frl_rate);
            }
            ev_r = ps5_hp_events(hp, &io, &g_hp_packet, 1);
        }
    }
    icc_release(e);
    ULONG state = cfg_r ? HP_ARM_FAILED : (kept || !ps5_hp_converter_ok(hp->cfg.converter)) ? HP_INACTIVE : ev_r ? HP_ARM_FAILED : HP_ARMED;
    if (state == HP_ARMED && cfg == PS5_HP_PICK) (void)pick_event_create(e);
    if (!cfg_r) {                                    /* v1.33: for user mode (Dashboard, selfcheck) */
        ULONG v = hp->cfg.converter; reg_set(L"HdmiConverter", REG_DWORD, &v, sizeof(v));
        v = (ULONG)kept; reg_set(L"HotplugKept", REG_DWORD, &v, sizeof(v));
    }
    if (bridge_r < 0) ps5_hp_log(e, "hotplug: %s: assuming 1080p60 (VIC16)", hp->cfg.converter == PS5_HP_CONVERTER_VERDE ?
                                 "VERDE without Ps5HdmiMode" : "bridge readback failed");
    if (kept) ps5_hp_log(e, "hotplug: no HotplugMode set, converter %u: runtime programming not confirmed", hp->cfg.converter);
    ps5_hp_log(e, "hotplug: arm mode %lu: config %d converter %u events-on %d source %d mode %u -> %s", cfg, cfg_r,
               hp->cfg.converter, ev_r, hp->source, hp->mode_id,
               state == HP_ARMED ? (hp->source == PS5_HP_SRC_NONE ? "armed, replay refused (mode unknown)" : "armed")
               : kept ? "firmware picture kept"
               : state == HP_INACTIVE ? "inactive (unknown HDMI converter)" : "failed, retry in 5 s");
    log_event(e->self, 0x11, (LONG)state, hp->source);
    return state;
}
static void hp_disarm(PEXT e)
{
    struct ps5_icc_io io; int r = 1;
    icc_acquire(e);
    if (!e->hp_stop && e->mbox) {
        icc_io(e, &io, 12000); io.relax = icc_relax_yield;
        r = ps5_hp_events(&e->hp, &io, &g_hp_packet, 0);
    }
    e->hp.pending = 0; e->hp.mode = 0; e->hp.frl_active = 0;
    icc_release(e);
    ps5_hp_log(e, "hotplug: off, HDMI events off result %d", r);
}
/* one ICC transaction (stage) per gate pair; icc_prepare() once per replay attempt like every other ps5pwr user */
static int hp_gate(void *c, unsigned index, unsigned stage, int after)
{
    PEXT e = c;
    UNREFERENCED_PARAMETER(stage);
    if (after) { icc_release(e); return 0; }
    if (e->hp_stop) return 1;
    icc_acquire(e);
    if (e->hp_stop || !e->mbox) { icc_release(e); return 1; }
    if (!index) icc_prepare(e);
    return 0;
}
/* v1.13: \BaseNamedObjects\PswHotplug, auto-reset, SYSTEM + Administrators (same ACL as Ps5PowerButton) */
static NTSTATUS pick_event_create(PEXT e)
{
    ULONG acl_buf[64]; PACL acl = (PACL)acl_buf; SECURITY_DESCRIPTOR sd; OBJECT_ATTRIBUTES oa; HANDLE h; NTSTATUS st;
    UNICODE_STRING name = RTL_CONSTANT_STRING(L"\\BaseNamedObjects\\PswHotplug");
    if (e->pick_event) return STATUS_SUCCESS;
    if (!NT_SUCCESS(st = RtlCreateAcl(acl, sizeof(acl_buf), ACL_REVISION)) ||
        !NT_SUCCESS(st = RtlAddAccessAllowedAce(acl, ACL_REVISION, EVENT_ALL_ACCESS, SeExports->SeLocalSystemSid)) ||
        !NT_SUCCESS(st = RtlAddAccessAllowedAce(acl, ACL_REVISION, EVENT_ALL_ACCESS, SeExports->SeAliasAdminsSid)) ||
        !NT_SUCCESS(st = RtlCreateSecurityDescriptor(&sd, SECURITY_DESCRIPTOR_REVISION)) ||
        !NT_SUCCESS(st = RtlSetDaclSecurityDescriptor(&sd, TRUE, acl, FALSE))) return st;
    InitializeObjectAttributes(&oa, &name, OBJ_KERNEL_HANDLE | OBJ_OPENIF, NULL, &sd);
    if (!NT_SUCCESS(st = ZwCreateEvent(&h, EVENT_ALL_ACCESS, &oa, SynchronizationEvent, FALSE))) return st;
    if (!NT_SUCCESS(st = ObReferenceObjectByHandle(h, EVENT_ALL_ACCESS, *ExEventObjectType, KernelMode, (PVOID *)&e->pick_event, NULL))) {
        ZwClose(h); e->pick_event = NULL; return st;
    }
    e->pick_handle = h;
    return STATUS_SUCCESS;
}
static void pick_event_close(PEXT e)
{
    if (e->pick_event) { ObDereferenceObject(e->pick_event); e->pick_event = NULL; }
    if (e->pick_handle) { ZwClose(e->pick_handle); e->pick_handle = NULL; }
}
static void hp_publish(PEXT e)
{
    ULONG same, n, pick_new, pick_mode, pick_seq;
    icc_acquire(e);                                        /* v1.13: the pick is written by ps5_hp_process under icc_lock */
    pick_new = (ULONG)e->hp.pick_new; e->hp.pick_new = 0; pick_mode = e->hp.pick.mode_id; pick_seq = e->hp.pick.seq;
    icc_release(e);
    if (pick_new && !e->hp_stop) {
        reg_set(L"HotplugPickModeId", REG_DWORD, &pick_mode, sizeof(pick_mode));
        reg_set(L"HotplugPickSeq", REG_DWORD, &pick_seq, sizeof(pick_seq));
        if (NT_SUCCESS(pick_event_create(e))) KeSetEvent(e->pick_event, IO_NO_INCREMENT, FALSE);
        ps5_hp_log(e, "hotplug: pick %lu (mode %lu) published, PswHotplug %s", pick_seq, pick_mode, e->pick_event ? "set" : "missing");
    }
    if (!e->hp.pub_new || e->hp_stop) return;              /* no registry writes once S5 has begun */
    e->hp.pub_new = 0; same = (ULONG)e->hp.pub_same; n = e->hp.c.edid;
    reg_set(L"HotplugLastEdid", REG_BINARY, e->hp.pub_edid, e->hp.pub_bytes);
    reg_set(L"HotplugLastEdidSame", REG_DWORD, &same, sizeof(same));
    reg_set(L"HotplugEdidEvents", REG_DWORD, &n, sizeof(n));
    if (e->hp.verde_link_up) { ULONG vl = e->hp.verde_link_up; reg_set(L"VerdeLinkUpEvents", REG_DWORD, &vl, sizeof(vl)); }
    if (e->hp.verde_hdr_stripped) { ULONG vh = e->hp.verde_hdr_stripped; reg_set(L"VerdeHdrStripped", REG_DWORD, &vh, sizeof(vh)); }
    if (e->hp.verde_hp_suppressed) { ULONG vs = e->hp.verde_hp_suppressed; reg_set(L"VerdeHotplugSuppressed", REG_DWORD, &vs, sizeof(vs)); }
}
static void hp_tick(PEXT e)
{
    struct ps5_icc_io io; ULONGLONG now = now_ms(); int r;
    if (!e->hp_stop && !e->pick_event && e->hp.mode == PS5_HP_PICK) (void)pick_event_create(e);
    icc_acquire(e);
    if (!e->hp_stop && e->mbox) { icc_io(e, &io, 200); ps5_hp_poll(&e->hp, &io, now); }
    ps5_hp_process(&e->hp, now);
    (void)ps5_hp_unplug_notify_due(&e->hp, now);
    icc_release(e);
    hp_publish(e);
    if (!e->hp_stop && ps5_hp_hdcp_unmute_due(&e->hp)) {
        KeWaitForSingleObject(&e->hp_seq, Executive, KernelMode, FALSE, NULL);
        icc_io(e, &io, 12000); io.relax = icc_relax_yield;
        r = ps5_hp_hdcp_unmute(&e->hp, &io, &g_hp_packet, hp_gate, e);
        KeSetEvent(&e->hp_seq, IO_NO_INCREMENT, FALSE);
        log_event(e->self, 0x15, r, 0);
    }
    if (!e->hp_stop && ps5_hp_audio_refresh_due(&e->hp, now)) {
        e->hp.audio_refresh_due_ms = 0;
        KeWaitForSingleObject(&e->hp_seq, Executive, KernelMode, FALSE, NULL);
        icc_io(e, &io, 12000); io.relax = icc_relax_yield;
        r = ps5_hp_audio_refresh(&e->hp, &io, &g_hp_packet, hp_gate, e);
        KeSetEvent(&e->hp_seq, IO_NO_INCREMENT, FALSE);
        log_event(e->self, 0x14, r, 1);
    }
    if (e->hp_stop || !ps5_hp_due(&e->hp, now)) return;
    KeWaitForSingleObject(&e->hp_seq, Executive, KernelMode, FALSE, NULL);   /* v1.13: never interleave with a program */
    icc_io(e, &io, 12000); io.relax = icc_relax_yield;   /* PS5 Linux ICC_TIMEOUT_MSECS, as HdmiProbeDxe VideoStage */
    r = ps5_hp_replay(&e->hp, &io, &g_hp_packet, hp_gate, e);
    KeSetEvent(&e->hp_seq, IO_NO_INCREMENT, FALSE);
    now = now_ms();
    icc_acquire(e);
    ps5_hp_replay_done(&e->hp, r, now);
    ps5_hp_process(&e->hp, now);
    icc_release(e);
    if (e->hp_stop) return;
    log_event(e->self, 0x10, r, (LONG)e->hp.last_stage);
    hp_publish(e);
}
/* ---------------------------------------------------------------- v1.10 power button (UNTESTED ON HARDWARE) */
#define BTN_STALE_MS 5000          /* a set event nobody consumed within 5 s is cleared (no shutdown at a later consumer start) */
#define BTN_ENABLE_TRIES 5
/* hook in ps5_hp_note(): every ICC user (icc_note, hotplug poll, replay) passes notifications through here; inside the
 * ICC transaction under icc_lock, never blocks. Messages after btn_off are dropped (the drain must not create presses). */
static void btn_note(void *c, uint8_t svc, uint16_t type, const uint8_t *p, unsigned n)
{
    PEXT e = c;
    UNREFERENCED_PARAMETER(p); UNREFERENCED_PARAMETER(n);
    if (svc == PS5_USBC_SERVICE) {
        /* Never issue blocking ICC queries from the notification callback; defer to hp_thread. */
        InterlockedIncrement(&e->usbc_notify_count);
        InterlockedExchange(&e->usbc_notify_pending, 1);
        return;
    }
    if (svc != PS5_BUTTON_SERVICE) return;
    e->btn_notes++;
    if (!e->btn_on) return;
    ULONGLONG now = now_ms();
    if (type == 0x8010) {
        e->btn_down = 1; e->btn_hold_fired = 0; e->btn_down_ms = now;
    } else if (type == 0x8011 && e->btn_down) {
        e->btn_down = 0;
        if (!e->btn_hold_fired) {
            ULONGLONG held = now >= e->btn_down_ms ? now - e->btn_down_ms : 0;
            if (held < 2000) {
                if (e->btn_click_count == 0 || (now >= e->btn_click_first_ms && now - e->btn_click_first_ms > 5000)) {
                    e->btn_click_first_ms = now; e->btn_click_count = 1;
                } else {
                    e->btn_click_count++;
                }
                e->btn_click_last_ms = now;
            }
        }
    }
}
static void btn_drop(void *c, uint8_t svc, uint16_t type, const uint8_t *p, unsigned n)
{
    UNREFERENCED_PARAMETER(c); UNREFERENCED_PARAMETER(svc); UNREFERENCED_PARAMETER(type);
    UNREFERENCED_PARAMETER(p); UNREFERENCED_PARAMETER(n);
}
/* service 0x08 type 1 {0 = power button, on}: the message HdmiProbeDxe sends ({0,1} in ButtonPoll, {0,0} at hand-off) */
static int btn_send(PEXT e, int on)
{
    const uint8_t req[2] = { 0, (uint8_t)(on != 0) };
    return icc_query_robust_ms(e, PS5_BUTTON_SERVICE, 1, req, sizeof(req), NULL, 0, NULL, 2000);
}
/* F20: switch notifications off, then drain what is queued. Idempotent; caller holds icc_lock (PASSIVE/APC). */
static void btn_off_locked(PEXT e, const char *why)
{
    struct ps5_icc_io io; ULONG n = 0;
    if (!e->btn_on || !e->mbox) return;
    InterlockedExchange(&e->btn_on, 0);
    e->btn_off_result = btn_send(e, 0);
    icc_io(e, &io, 200);
    while (n < 16 && ps5_icc_poll(&io, icc_note, e) > 0) n++;
    e->btn_drained += n; e->btn_offs++;
    ps5_hp_log(e, "button: notifications off (%s): result %ld, drained %lu", why, e->btn_off_result, n);
}
static void btn_off(PEXT e, const char *why)
{
    if (!e->btn_on) return;
    icc_acquire(e); btn_off_locked(e, why); icc_release(e);
}
/* HIGH_LEVEL, no locks, no logging (ps5_hp_log takes a spin lock). Skips ICC if an owner was interrupted mid-message. */
static VOID btn_bugcheck(PVOID buf, ULONG len)
{
    PEXT e = buf; struct ps5_icc_io io; const uint8_t req[2] = { 0, 0 };
    UNREFERENCED_PARAMETER(len);
    if (!e || !e->btn_on || !e->mbox || !e->bell || e->icc_owner) return;
    e->btn_on = 0;
    icc_io(e, &io, 200);               /* relax = KeStallExecutionProcessor, ticks = KeQueryPerformanceCounter */
    (void)ps5_icc_query_events(&io, PS5_BUTTON_SERVICE, 1, req, sizeof(req), NULL, 0, NULL, btn_drop, NULL);
    for (int i = 0; i < 16 && ps5_icc_poll(&io, btn_drop, NULL) > 0; i++) {}
}
/* \BaseNamedObjects\Ps5PowerButton (user mode: "Global\Ps5PowerButton"), auto-reset, SYSTEM + Administrators only:
 * a waiter consumes one short press; nobody else can open, wait (and thereby steal) or set it. */
static NTSTATUS btn_event_open(PCWSTR path, PKEVENT *event, HANDLE *handle)
{
    ULONG acl_buf[64]; PACL acl = (PACL)acl_buf; SECURITY_DESCRIPTOR sd; OBJECT_ATTRIBUTES oa; HANDLE h; NTSTATUS st;
    UNICODE_STRING name;
    RtlInitUnicodeString(&name, path);
    if (*event) return STATUS_SUCCESS;
    if (!NT_SUCCESS(st = RtlCreateAcl(acl, sizeof(acl_buf), ACL_REVISION)) ||
        !NT_SUCCESS(st = RtlAddAccessAllowedAce(acl, ACL_REVISION, EVENT_ALL_ACCESS, SeExports->SeLocalSystemSid)) ||
        !NT_SUCCESS(st = RtlAddAccessAllowedAce(acl, ACL_REVISION, EVENT_ALL_ACCESS, SeExports->SeAliasAdminsSid)) ||
        !NT_SUCCESS(st = RtlCreateSecurityDescriptor(&sd, SECURITY_DESCRIPTOR_REVISION)) ||
        !NT_SUCCESS(st = RtlSetDaclSecurityDescriptor(&sd, TRUE, acl, FALSE))) return st;
    InitializeObjectAttributes(&oa, &name, OBJ_KERNEL_HANDLE | OBJ_OPENIF, NULL, &sd);
    if (!NT_SUCCESS(st = ZwCreateEvent(&h, EVENT_ALL_ACCESS, &oa, SynchronizationEvent, FALSE))) return st;
    if (!NT_SUCCESS(st = ObReferenceObjectByHandle(h, EVENT_ALL_ACCESS, *ExEventObjectType, KernelMode, (PVOID *)event, NULL))) {
        ZwClose(h); *event = NULL; return st;
    }
    *handle = h;
    KeClearEvent(*event);
    return STATUS_SUCCESS;
}
/* v1.33: the long-press event is created with the short one; without it only the long press stays without a listener */
static NTSTATUS btn_event_create(PEXT e)
{
    NTSTATUS st = btn_event_open(L"\\BaseNamedObjects\\Ps5PowerButton", &e->btn_event, &e->btn_handle);
    if (NT_SUCCESS(st)) {
        (void)btn_event_open(L"\\BaseNamedObjects\\Ps5PowerButtonLong", &e->btn_event_long, &e->btn_handle_long);
        (void)btn_event_open(L"\\BaseNamedObjects\\Ps5PowerButtonHold", &e->btn_event_hold, &e->btn_handle_hold);
        (void)btn_event_open(L"\\BaseNamedObjects\\Ps5PowerButtonBootMgr", &e->btn_event_bootmgr, &e->btn_handle_bootmgr);
    }
    return st;
}
static void btn_event_close(PEXT e)
{
    if (e->btn_event) { ObDereferenceObject(e->btn_event); e->btn_event = NULL; }
    if (e->btn_handle) { ZwClose(e->btn_handle); e->btn_handle = NULL; }
    if (e->btn_event_long) { ObDereferenceObject(e->btn_event_long); e->btn_event_long = NULL; }
    if (e->btn_handle_long) { ZwClose(e->btn_handle_long); e->btn_handle_long = NULL; }
    if (e->btn_event_hold) { ObDereferenceObject(e->btn_event_hold); e->btn_event_hold = NULL; }
    if (e->btn_handle_hold) { ZwClose(e->btn_handle_hold); e->btn_handle_hold = NULL; }
    if (e->btn_event_bootmgr) { ObDereferenceObject(e->btn_event_bootmgr); e->btn_event_bootmgr = NULL; }
    if (e->btn_handle_bootmgr) { ZwClose(e->btn_handle_bootmgr); e->btn_handle_bootmgr = NULL; }
}
/* once per second: Parameters\EnablePowerButton (DWORD, default 1 = on; 0 = kill switch, notifications off) */
static void btn_config(PEXT e)
{
    ULONG want = reg_dword(L"EnablePowerButton", 1) != 0, prev = e->btn_cfg;
    NTSTATUS st;
    e->btn_cfg = want;
    if (want != prev) { ps5_hp_log(e, "button: EnablePowerButton %lu -> %lu", prev, want); e->btn_tries = 0; }
    if (!want || e->btn_sx) { if (e->btn_on) btn_off(e, !want ? "EnablePowerButton=0" : "Sx"); return; }
    if (e->btn_on || e->btn_tries >= BTN_ENABLE_TRIES) return;
    if (!NT_SUCCESS(st = btn_event_create(e))) {   /* no channel to user mode -> leave the notifications off */
        /* early boot: \BaseNamedObjects does not exist before smss -> retry every second, no limit, log once */
        if (!e->btn_event_logged++) ps5_hp_log(e, "button: event Ps5PowerButton not created yet (%08lx): retry each second", (ULONG)st);
        return;
    }
    icc_acquire(e);
    if (!e->hp_stop && e->mbox) {
        ps5_button_init(&e->keys, 1000);
        e->btn_down = 0; e->btn_hold_fired = 0; e->btn_click_count = 0;
        e->btn_down_ms = 0; e->btn_click_first_ms = 0; e->btn_click_last_ms = 0;
        InterlockedExchange(&e->btn_on, 1);        /* before the send: a half-done enable is switched off as well */
        e->btn_enable_result = btn_send(e, 1);
        if (e->btn_enable_result) btn_off_locked(e, "enable failed");   /* error path: off + drain */
    }
    icc_release(e);
    e->btn_tries++;
    ps5_hp_log(e, "button: notifications on: result %ld (try %ld)", e->btn_enable_result, e->btn_tries);
    if (!e->btn_enable_result) e->btn_tries = 0;
}
/* every tick while on: poll (unless the hotplug tick already did), evaluate gestures:
 *  - hold >= 2 s (auto, without release) -> Ps5PowerButtonHold (clean shutdown)
 *  - 5x short within 5 s (immediate)     -> Ps5PowerButtonBootMgr (reboot to UEFI Boot Manager)
 *  - 3x (or 4x) short within 5 s         -> Ps5PowerButtonLong (display rescue)
 *  - 1x short                            -> Ps5PowerButton (clean reboot) */
static void fc_stop(PEXT e, const char *why, int keep_quiet);
static void btn_tick(PEXT e)
{
    struct ps5_icc_io io; ULONG presses = 0, longs = 0, holds = 0, bootmgrs = 0, doubles = 0;
    ULONGLONG now;
    icc_acquire(e);
    if (!e->hp_stop && e->mbox && e->btn_on) {
        if (e->hp_state != HP_ARMED) {
            icc_io(e, &io, 200);
            for (int i = 0; i < 8 && ps5_icc_poll(&io, icc_note, e) > 0; i++) {}
        }
        now = now_ms();
        if (e->btn_down && !e->btn_hold_fired && now >= e->btn_down_ms && (now - e->btn_down_ms) >= 2000) {
            e->btn_hold_fired = 1;
            e->btn_click_count = 0;
            holds++;
        } else if (!e->btn_down && e->btn_click_count > 0) {
            if (e->btn_click_count >= 5) {
                bootmgrs++;
                e->btn_click_count = 0;
            } else if ((now >= e->btn_click_last_ms && (now - e->btn_click_last_ms) >= 1500) ||
                       (now >= e->btn_click_first_ms && (now - e->btn_click_first_ms) >= 5000)) {
                if (e->btn_click_count == 1) presses++;
                else if (e->btn_click_count == 2) doubles++;
                else longs++; /* 3 or 4 clicks within 5 s -> display rescue */
                e->btn_click_count = 0;
            }
        }
    }
    icc_release(e);
    now = now_ms();
    if (e->hp_stop) return;                         /* S5/stop in progress: no new action */
    if (doubles) { e->btn_double += doubles; ps5_hp_log(e, "button: %lu double press(es) ignored", doubles); }
    if (holds) {
        e->btn_holds += holds;
        fc_stop(e, "power button hold", 0);         /* v1.36.5 (#94): restore EMC AUTO + GameOS table before user can hold 10-15s for hard cut */
        if (e->btn_event_hold) {
            KeSetEvent(e->btn_event_hold, IO_NO_INCREMENT, FALSE);
            e->btn_hold_ms = now ? now : 1;
            ps5_hp_log(e, "button: hold >=2 s (auto) -> Ps5PowerButtonHold set (total %lu)", e->btn_holds);
        } else ps5_hp_log(e, "button: hold >=2 s: no event, ignored");
    } else if (e->btn_hold_ms && now - e->btn_hold_ms >= BTN_STALE_MS) {
        e->btn_hold_ms = 0;
        if (e->btn_event_hold && KeReadStateEvent(e->btn_event_hold)) {
            KeClearEvent(e->btn_event_hold);
            ps5_hp_log(e, "button: hold not consumed within %u ms -> cleared", BTN_STALE_MS);
        }
    }
    if (bootmgrs) {
        e->btn_bootmgrs += bootmgrs;
        if (e->btn_event_bootmgr) {
            KeSetEvent(e->btn_event_bootmgr, IO_NO_INCREMENT, FALSE);
            e->btn_bootmgr_ms = now ? now : 1;
            ps5_hp_log(e, "button: 5x within 5 s -> Ps5PowerButtonBootMgr set (total %lu)", e->btn_bootmgrs);
        } else ps5_hp_log(e, "button: 5x within 5 s: no event, ignored");
    } else if (e->btn_bootmgr_ms && now - e->btn_bootmgr_ms >= BTN_STALE_MS) {
        e->btn_bootmgr_ms = 0;
        if (e->btn_event_bootmgr && KeReadStateEvent(e->btn_event_bootmgr)) {
            KeClearEvent(e->btn_event_bootmgr);
            ps5_hp_log(e, "button: bootmgr press not consumed within %u ms -> cleared", BTN_STALE_MS);
        }
    }
    if (longs) {                                    /* 3x within 5 s -> display rescue */
        e->btn_long += longs;
        if (e->btn_event_long) {
            KeSetEvent(e->btn_event_long, IO_NO_INCREMENT, FALSE);
            e->btn_long_ms = now ? now : 1;
            ps5_hp_log(e, "button: 3x within 5 s -> Ps5PowerButtonLong set (total %lu)", e->btn_long);
        } else ps5_hp_log(e, "button: 3x within 5 s: no event, ignored");
    } else if (e->btn_long_ms && now - e->btn_long_ms >= BTN_STALE_MS) {
        e->btn_long_ms = 0;
        if (e->btn_event_long && KeReadStateEvent(e->btn_event_long)) {
            KeClearEvent(e->btn_event_long);
            ps5_hp_log(e, "button: rescue press not consumed within %u ms -> cleared", BTN_STALE_MS);
        }
    }
    if (presses && e->btn_event) {                  /* 1x short -> clean reboot */
        e->btn_presses += presses;
        KeSetEvent(e->btn_event, IO_NO_INCREMENT, FALSE);
        e->btn_set_ms = now ? now : 1;
        ps5_hp_log(e, "button: 1x short press -> Ps5PowerButton set (total %lu)", e->btn_presses);
        log_event(e->self, 0x12, (LONG)presses, (LONG)e->btn_presses);
        { ULONG n = e->btn_presses; reg_set(L"PowerButtonPresses", REG_DWORD, &n, sizeof(n)); }
    } else if (e->btn_set_ms && now - e->btn_set_ms >= BTN_STALE_MS) {
        e->btn_set_ms = 0;
        if (e->btn_event && KeReadStateEvent(e->btn_event)) {
            KeClearEvent(e->btn_event); e->btn_stale++;
            ps5_hp_log(e, "button: press not consumed within %u ms -> cleared", BTN_STALE_MS);
        }
    }
}
/* ---------------------------------------------------------------- v1.17 fan curve (PS5 Linux drivers/ps5/fan.c 1:1)
 * Start: the board's EMC servo table (icc_fan_update_autoservo_param), snapshot of the servo table and zone modes, quiet
 * backup table (EMC auto at a 50 C target if the host stops driving the fan). Every 500 ms: MainSoC temperature ->
 * quiet curve -> manual duty, emergency maximum at 90 C. Stop/S5/restart: original table back, firmware auto.
 * Switch: Parameters\FanCurve (DWORD, default 1; 0 = firmware auto, re-read every second). Caller holds icc_lock. */
enum { FC_IDLE = 0, FC_RUNNING = 1, FC_FAILED = 2 };
static NTSTATUS fc_msg(PEXT e, uint8_t svc, uint16_t type, const UCHAR *req, unsigned n, UCHAR *reply, unsigned rn, ULONG ms)
{
    unsigned got = 0;
    int r = icc_query_robust_ms(e, svc, type, req, n, e->fc_io, sizeof(e->fc_io), &got, ms);
    if (r) return icc_query_status(r);
    if (got < 4) return STATUS_DATA_ERROR;                       /* PS5 Linux: length < 0x10 -> -EPROTO */
    if (e->fc_io[0] | e->fc_io[1]) return STATUS_IO_DEVICE_ERROR;  /* service status */
    if (rn) { if (got < rn) return STATUS_DATA_ERROR; RtlCopyMemory(reply, e->fc_io, rn); }
    return STATUS_SUCCESS;
}
static NTSTATUS fc_read_temp(PEXT e, UCHAR zone, int *milli)
{
    UCHAR req[4] = { zone, 0, 0, 0 }, reply[4];
    NTSTATUS st = fc_msg(e, PS5_FC_TEMP_SERVICE, 1, req, sizeof(req), reply, sizeof(reply), 2000);
    if (NT_SUCCESS(st) && ps5_fc_decode_temp(reply, milli)) st = STATUS_DEVICE_DATA_ERROR;
    return st;
}
static NTSTATUS fc_read_duty(PEXT e, unsigned *duty)
{
    UCHAR reply[4];
    NTSTATUS st = fc_msg(e, PS5_FC_SERVICE, 1, NULL, 0, reply, sizeof(reply), 2000);
    if (!NT_SUCCESS(st)) return st;
    *duty = reply[2] | reply[3] << 8;
    return *duty <= 1024 ? STATUS_SUCCESS : STATUS_DATA_ERROR;
}
static NTSTATUS fc_set_mode(PEXT e, int mode)
{
    UCHAR req[4] = { 0, (UCHAR)mode, 0, 0 };
    if (e->fc_wire_mode == mode) return STATUS_SUCCESS;
    NTSTATUS st = fc_msg(e, PS5_FC_SERVICE, 2, req, sizeof(req), NULL, 0, 2000);
    if (NT_SUCCESS(st)) e->fc_wire_mode = mode;
    return st;
}
static NTSTATUS fc_get_mode(PEXT e, UCHAR zone, UCHAR *mode)
{
    UCHAR req[4] = { zone, 0, 0, 0 }, reply[4];
    NTSTATUS st = fc_msg(e, PS5_FC_SERVICE, 3, req, sizeof(req), reply, sizeof(reply), 2000);
    if (NT_SUCCESS(st)) *mode = reply[2];
    return st;
}
static NTSTATUS fc_write_pwm(PEXT e, unsigned pwm)
{
    UCHAR req[4] = { 0 };
    unsigned duty = ps5_fc_pwm_to_duty(pwm);
    NTSTATUS st = fc_set_mode(e, PS5_FC_MODE_MANUAL);
    if (!NT_SUCCESS(st)) return st;
    req[2] = (UCHAR)duty; req[3] = (UCHAR)(duty >> 8);
    st = fc_msg(e, PS5_FC_SERVICE, 4, req, sizeof(req), NULL, 0, 2000);
    if (NT_SUCCESS(st)) e->fc.requested_pwm = pwm;
    return st;
}
static NTSTATUS fc_upload(PEXT e, const UCHAR *table)        /* icc_fan_update_param: service 0x0a type 0x0e */
{
    RtlZeroMemory(e->fc_req, 4);
    RtlCopyMemory(e->fc_req + 4, table, PS5_FC_SERVO_SIZE);
    return fc_msg(e, PS5_FC_SERVICE, 0x0e, e->fc_req, sizeof(e->fc_req), NULL, 0, 12000);
}
static void fc_fallback(PEXT e)
{
    e->fc_fault = TRUE; e->fc_wire_mode = -1;
    (void)fc_set_mode(e, PS5_FC_MODE_AUTO);
}
static NTSTATUS fc_tick(PEXT e)                               /* ps5_fan_update_locked, automatic mode */
{
    int t = 0; unsigned pwm;
    NTSTATUS st = fc_read_temp(e, 0, &t);
    if (NT_SUCCESS(st)) {
        e->fc_last_temp = t;
        if (ps5_fc_step(&e->fc, t, &pwm) == PS5_FC_MODE_MAXIMUM) {
            st = fc_set_mode(e, PS5_FC_MODE_MAXIMUM);
            if (NT_SUCCESS(st)) e->fc.requested_pwm = 255;
        } else st = fc_write_pwm(e, pwm);
    }
    if (NT_SUCCESS(st)) { e->fc_fault = FALSE; e->fc_ticks++; return st; }
    if (e->fc_errors++ < 20) ps5_hp_log(e, "fan: control failed 0x%08lx; using firmware auto", st);
    fc_fallback(e);
    return st;
}
static VOID fc_bugcheck(PVOID buf, ULONG len)                /* HIGH_LEVEL: restore EMC AUTO + GameOS table on BSOD (#94) */
{
    PEXT e = buf; struct ps5_icc_io io; const uint8_t req[4] = { 0, PS5_FC_MODE_AUTO, 0, 0 };
    const uint8_t *restore; int r;
    UNREFERENCED_PARAMETER(len);
    if (!e || e->fc_phase != FC_RUNNING || !e->mbox || !e->bell) return;
    /* All other CPUs are frozen during a bugcheck; never skip if e->icc_owner was 1 — reset wedged mailbox latches instead. */
    if (icc_read(e, 0, 0x7f4, 2) != 1 || icc_read(e, 0, 0x7f0, 2) != 0) {
        icc_write(e, 1, 0x14, 4, 3);
        icc_write(e, 0, 0x7f0, 2, 0);
        icc_write(e, 0, 0x7f4, 2, 1);
    }
    icc_io(e, &io, 500);
    /* First guarantee EMC exits MANUAL 10% immediately so GameOS can never overheat even if table upload times out. */
    r = ps5_icc_query_events(&io, PS5_FC_SERVICE, 2, req, sizeof(req), NULL, 0, NULL, btn_drop, NULL);
    if (r == -2 || r == -3) {
        icc_write(e, 1, 0x14, 4, 3); icc_write(e, 0, 0x7f0, 2, 0); icc_write(e, 0, 0x7f4, 2, 1);
        (void)ps5_icc_query_events(&io, PS5_FC_SERVICE, 2, req, sizeof(req), NULL, 0, NULL, btn_drop, NULL);
    }
    restore = e->fc_original_ok ? e->fc_original : e->fc_board_table;
    if (restore) {
        RtlZeroMemory(e->fc_req, 4);
        RtlCopyMemory(e->fc_req + 4, restore, PS5_FC_SERVO_SIZE);
        icc_io(e, &io, 2000);
        (void)ps5_icc_query_events(&io, PS5_FC_SERVICE, 0x0e, e->fc_req, sizeof(e->fc_req), NULL, 0, NULL, btn_drop, NULL);
    }
}
/* PASSIVE, no lock: board/GDDR6 ids from the GameOS boot parameters (reserved, not Windows RAM) like PS5 Linux */
static const uint8_t *fc_board(PEXT e)
{
    PHYSICAL_ADDRESS pa; pa.QuadPart = 0x9b000;
    ULONG64 board = 0; USHORT gddr6 = 0; const char *name = "?";
    PVOID va = MmMapIoSpaceEx(pa, 0x2000, PAGE_READONLY | PAGE_NOCACHE);
    if (va) {
        board = *(volatile ULONG64 *)((PUCHAR)va + 0x328); gddr6 = *(volatile USHORT *)((PUCHAR)va + 0x1184);
        MmUnmapIoSpace(va, 0x2000);
    }
    const uint8_t *table = ps5_fc_board_table(board, gddr6, &name);
    reg_set(L"FanBoardId", REG_QWORD, &board, sizeof(board));
    { ULONG g = gddr6; reg_set(L"FanGddr6Id", REG_DWORD, &g, sizeof(g)); }
    ps5_hp_log(e, "fan: board %s (id %016I64x gddr6 %04x), servo table %s", name, board, gddr6, table ? "found" : "not updated");
    return table;
}
static NTSTATUS fc_start(PEXT e, const uint8_t *table)
{
    NTSTATUS st; int t; unsigned duty; UCHAR mode = 0;
    e->fc_board_table = table;
    if (table && !NT_SUCCESS(st = fc_upload(e, table))) { ps5_hp_log(e, "fan: EMC rejected board table 0x%08lx", st); return st; }
    st = fc_read_temp(e, 0, &t);
    if (!NT_SUCCESS(st)) { ps5_hp_log(e, "fan: MainSoC temperature unavailable 0x%08lx", st); return st; }
    st = fc_msg(e, PS5_FC_SERVICE, 0x0f, NULL, 0, e->fc_req, sizeof(e->fc_req), 12000);   /* snapshot */
    if (!NT_SUCCESS(st)) { ps5_hp_log(e, "fan: servo snapshot failed 0x%08lx", st); return st; }
    RtlCopyMemory(e->fc_original, e->fc_req + 4, PS5_FC_SERVO_SIZE);
    if (ps5_fc_quiet_left(e->fc_original) && e->fc_fw_original_ok) {   /* v1.17.2: the firmware set the quiet table */
        RtlCopyMemory(e->fc_original, e->fc_fw_original, PS5_FC_SERVO_SIZE);
        ps5_hp_log(e, "fan: quiet table set by the firmware, GameOS table from PswFanOriginal");
    }
    for (UCHAR zone = 0; zone < 4; zone++) {
        st = fc_get_mode(e, zone, &mode);
        if (!NT_SUCCESS(st) || mode == PS5_FC_MODE_AUTO) continue;
        if (zone && ps5_fc_zone_mode_ok(zone, mode)) {
            ps5_hp_log(e, "fan: zone %u in EMC mode %u (USB-C active) - continuing with zone 0 curve", zone, mode);
            continue;
        }
        if (zone) { ps5_hp_log(e, "fan: zone %u in mode %u", zone, mode); return STATUS_DEVICE_BUSY; }
        ps5_hp_log(e, "fan: MainSoC zone left in mode %u, returning it to auto", mode);
        e->fc_wire_mode = -1;
        st = fc_set_mode(e, PS5_FC_MODE_AUTO);
        if (NT_SUCCESS(st)) st = fc_get_mode(e, 0, &mode);
        if (NT_SUCCESS(st) && mode != PS5_FC_MODE_AUTO) st = STATUS_DEVICE_BUSY;
        if (!NT_SUCCESS(st)) return st;
    }
    if (!NT_SUCCESS(st)) return st;
    e->fc_original_ok = !ps5_fc_quiet_left(e->fc_original);
    if (!e->fc_original_ok) ps5_hp_log(e, "fan: servo table already quiet (earlier run), not restoring it");
    ULONG b_tgt = e->fc_backup_target ? e->fc_backup_target : 80u;
    ULONG b_min = e->fc_backup_min ? e->fc_backup_min : 10u;
    ps5_fc_prepare_backup_ex(e->fc_backup, e->fc_original, b_tgt, b_min);
    st = fc_upload(e, e->fc_backup);
    if (!NT_SUCCESS(st)) { (void)fc_upload(e, e->fc_original); ps5_hp_log(e, "fan: backup table rejected 0x%08lx", st); return st; }
    e->fc_backup_on_emc = TRUE;
    st = fc_read_duty(e, &duty);
    if (!NT_SUCCESS(st)) return st;
    ps5_fc_init(&e->fc, ps5_fc_duty_to_pwm(e->fc_original[2] | e->fc_original[3] << 8), ps5_fc_duty_to_pwm(duty));
    if (e->fc_preset == PS5_FC_PRESET_CUSTOM && e->fc_custom_ok) ps5_fc_set_custom(&e->fc, e->fc_custom);
    else ps5_fc_set_preset(&e->fc, e->fc_preset);
    e->fc_phase = FC_RUNNING;
    if (!e->fc_bug_reg) e->fc_bug_reg = KeRegisterBugCheckCallback(&e->fc_bug, fc_bugcheck, e, sizeof(*e), (PUCHAR)"ps5pwr-fan");
    ps5_hp_log(e, "fan: quiet curve on (preset %lu, backup %lu C / %lu%%), MainSoC %d mC, duty %u", e->fc_preset, b_tgt, b_min, t, duty);
    return fc_tick(e);
}
static void fc_restore_original_locked(PEXT e, const char *why)
{
    if (!e->fc_backup_on_emc) return;
    e->fc_backup_on_emc = FALSE;
    const UCHAR *restore = e->fc_original_ok ? e->fc_original : e->fc_board_table;
    NTSTATUS st = restore ? fc_upload(e, restore) : STATUS_SUCCESS;
    e->fc_wire_mode = -1;
    NTSTATUS st2 = fc_set_mode(e, PS5_FC_MODE_AUTO);
    ps5_hp_log(e, "fan: GameOS table restored (%s): table 0x%08lx, auto 0x%08lx", why, st, st2);
}
static void fc_restore_original(PEXT e, const char *why)
{
    if (!e->fc_backup_on_emc || !e->mbox) return;
    icc_acquire(e); fc_restore_original_locked(e, why); icc_release(e);
}
static void fc_stop_locked(PEXT e, const char *why, int keep_quiet)
{
    if (e->fc_phase != FC_RUNNING) return;
    e->fc_phase = FC_IDLE;
    /* v1.36.5 (#94) / v1.4-PRE1 / v1.36.38: keep active profile's quiet backup table + AUTO across warm re-entry,
     * and restore GameOS 4-zone table + AUTO on power-off / GameOS reboot / unload. */
    const UCHAR *restore = e->fc_original_ok ? e->fc_original : e->fc_board_table;
    NTSTATUS st = keep_quiet ? fc_upload(e, e->fc_backup) : restore ? fc_upload(e, restore) : STATUS_SUCCESS;
    if (!keep_quiet) e->fc_backup_on_emc = FALSE;
    e->fc_wire_mode = -1;
    NTSTATUS st2 = fc_set_mode(e, PS5_FC_MODE_AUTO);
    ps5_hp_log(e, "fan: curve off (%s, %s): table 0x%08lx, auto 0x%08lx", why, keep_quiet ? "quiet-auto" : "gameos-auto", st, st2);
}
static void fc_stop(PEXT e, const char *why, int keep_quiet)
{
    if (e->fc_phase != FC_RUNNING || !e->mbox) return;
    icc_acquire(e); fc_stop_locked(e, why, keep_quiet); icc_release(e);
}
static void fc_service(PEXT e)                               /* hotplug thread, every 500 ms */
{
    if (!(e->fc_polls++ & 1)) {                              /* once per second */
        e->fc_cfg = reg_dword(L"FanCurve", 1) ? 1 : 0;
        ULONG pr = reg_dword(L"FanPreset", PS5_FC_PRESET_DEFAULT);    /* v1.36.11 (#94): unified Default (0) / Custom (3) */
        if (pr != PS5_FC_PRESET_CUSTOM) pr = PS5_FC_PRESET_DEFAULT;
        ULONG b_tgt = reg_dword(L"FanBackupTargetC", 80u);
        if (b_tgt < 50u) b_tgt = 50u; else if (b_tgt > 85u) b_tgt = 85u;
        ULONG b_min = reg_dword(L"FanBackupMinPct", 10u);
        if (b_min < 10u) b_min = 10u; else if (b_min > 60u) b_min = 60u;
        BOOLEAN backup_changed = (b_tgt != e->fc_backup_target || b_min != e->fc_backup_min);
        e->fc_backup_target = b_tgt; e->fc_backup_min = b_min;
        UCHAR raw[PS5_FC_CUSTOM_BYTES];
        BOOLEAN has_custom = (pr == PS5_FC_PRESET_CUSTOM) && reg_binary(L"FanCustomCurve", raw, PS5_FC_CUSTOM_BYTES);
        BOOLEAN custom_changed = has_custom && (!e->fc_custom_ok || RtlCompareMemory(raw, e->fc_custom, PS5_FC_CUSTOM_BYTES) != PS5_FC_CUSTOM_BYTES);
        if (has_custom) { RtlCopyMemory(e->fc_custom, raw, PS5_FC_CUSTOM_BYTES); e->fc_custom_ok = TRUE; }
        if (pr != e->fc_preset || custom_changed || backup_changed) {
            if (e->fc_phase == FC_RUNNING) {
                icc_acquire(e);
                if (pr != e->fc_preset || custom_changed) {
                    if (pr == PS5_FC_PRESET_CUSTOM && e->fc_custom_ok) ps5_fc_set_custom(&e->fc, e->fc_custom);
                    else ps5_fc_set_preset(&e->fc, pr);
                }
                if (backup_changed) {
                    ps5_fc_prepare_backup_ex(e->fc_backup, e->fc_original, b_tgt, b_min);
                    (void)fc_upload(e, e->fc_backup);
                }
                icc_release(e);
                if (pr != e->fc_preset || custom_changed)
                    ps5_hp_log(e, "fan: preset %lu -> %lu%s", e->fc_preset, pr, custom_changed ? " (custom updated)" : "");
                if (backup_changed)
                    ps5_hp_log(e, "fan: backup table updated (target %lu C, min %lu%%)", b_tgt, b_min);
            }
            e->fc_preset = pr;
        }
    }
    if (e->btn_sx) return;                                    /* leaving S0: dispatch_power restored the table */
    if (!e->fc_cfg) { fc_stop(e, "FanCurve 0", 0); fc_restore_original(e, "FanCurve 0"); e->fc_tries = 0; return; }
    if (e->fc_phase == FC_RUNNING) { icc_acquire(e); (void)fc_tick(e); icc_release(e); return; }
    if (e->fc_tries >= 3 || now_ms() < e->fc_retry_at) return;
    const uint8_t *table = fc_board(e);
    if (!e->fc_fw_original_ok) {   /* v1.17.2: PASSIVE, outside icc_lock */
        ULONG l = PS5_FC_SERVO_SIZE;
        NTSTATUS vs = fw_var(L"PswFanOriginal", e->fc_fw_original, &l);
        e->fc_fw_original_ok = NT_SUCCESS(vs) && l == PS5_FC_SERVO_SIZE && !ps5_fc_quiet_left(e->fc_fw_original);
    }
    icc_acquire(e);
    e->fc_wire_mode = -1;
    NTSTATUS st = fc_start(e, table);
    if (!NT_SUCCESS(st) && e->fc_phase != FC_RUNNING) {
        e->fc_phase = FC_FAILED; e->fc_wire_mode = -1; (void)fc_set_mode(e, PS5_FC_MODE_AUTO);
        e->fc_tries++; e->fc_retry_at = now_ms() + 30000;
        ps5_hp_log(e, "fan: curve start failed 0x%08lx (try %lu of 3), firmware auto", st, e->fc_tries);
    }
    icc_release(e);
    { ULONG v = (ULONG)e->fc_phase; reg_set(L"FanCurveState", REG_DWORD, &v, sizeof(v)); }
}

static void usbc_delay_ms(void *ctx, unsigned ms)
{
    LARGE_INTEGER d;
    UNREFERENCED_PARAMETER(ctx);
    d.QuadPart = -10LL * 1000 * (LONGLONG)ms;
    KeDelayExecutionThread(KernelMode, FALSE, &d);
}
static NTSTATUS usbc_event_create(PEXT e)
{
    ULONG acl_buf[64]; PACL acl = (PACL)acl_buf; SECURITY_DESCRIPTOR sd; OBJECT_ATTRIBUTES oa; HANDLE h; NTSTATUS st;
    UNICODE_STRING name = RTL_CONSTANT_STRING(L"\\BaseNamedObjects\\Ps5PwrUsbcEvent");
    if (e->usbc_event) return STATUS_SUCCESS;
    if (!NT_SUCCESS(st = RtlCreateAcl(acl, sizeof(acl_buf), ACL_REVISION)) ||
        !NT_SUCCESS(st = RtlAddAccessAllowedAce(acl, ACL_REVISION, EVENT_ALL_ACCESS, SeExports->SeLocalSystemSid)) ||
        !NT_SUCCESS(st = RtlAddAccessAllowedAce(acl, ACL_REVISION, EVENT_ALL_ACCESS, SeExports->SeAliasAdminsSid)) ||
        !NT_SUCCESS(st = RtlCreateSecurityDescriptor(&sd, SECURITY_DESCRIPTOR_REVISION)) ||
        !NT_SUCCESS(st = RtlSetDaclSecurityDescriptor(&sd, TRUE, acl, FALSE))) return st;
    InitializeObjectAttributes(&oa, &name, OBJ_KERNEL_HANDLE | OBJ_OPENIF, NULL, &sd);
    if (!NT_SUCCESS(st = ZwCreateEvent(&h, EVENT_ALL_ACCESS, &oa, SynchronizationEvent, FALSE))) return st;
    if (!NT_SUCCESS(st = ObReferenceObjectByHandle(h, EVENT_ALL_ACCESS, *ExEventObjectType, KernelMode, (PVOID *)&e->usbc_event, NULL))) {
        ZwClose(h); e->usbc_event = NULL; return st;
    }
    e->usbc_handle = h;
    return STATUS_SUCCESS;
}
static void usbc_event_close(PEXT e)
{
    if (e->usbc_event) { ObDereferenceObject(e->usbc_event); e->usbc_event = NULL; }
    if (e->usbc_handle) { ZwClose(e->usbc_handle); e->usbc_handle = NULL; }
}
static void usbc_load_config(PEXT e)
{
    char ascii[256];
    ULONG en = reg_dword(L"UsbcDpEnable", 1u);
    ULONG auto_probe = reg_dword(L"UsbcDpAutoProbe", 2u);   /* v1.36.35: 0=off, 1=all conn=3, 2=smart default (vconn==2 && mux==2) */
    ULONG learned = reg_dword(L"UsbcDpLearnedVid", 0u);
    OBJECT_ATTRIBUTES oa; HANDLE h; UNICODE_STRING v; ULONG len = 0;
    UCHAR buf[sizeof(KEY_VALUE_PARTIAL_INFORMATION) + 512];
    PKEY_VALUE_PARTIAL_INFORMATION p = (PKEY_VALUE_PARTIAL_INFORMATION)buf;
    unsigned i = 0;
    ascii[0] = 0;
    if (g_params.Length) {
        InitializeObjectAttributes(&oa, &g_params, OBJ_KERNEL_HANDLE | OBJ_CASE_INSENSITIVE, NULL, NULL);
        if (NT_SUCCESS(ZwOpenKey(&h, KEY_READ, &oa))) {
            RtlInitUnicodeString(&v, L"UsbcDpDevices");
            if (NT_SUCCESS(ZwQueryValueKey(h, &v, KeyValuePartialInformation, p, sizeof(buf), &len)) &&
                (p->Type == REG_SZ || p->Type == REG_EXPAND_SZ) && p->DataLength >= sizeof(WCHAR)) {
                const WCHAR *ws = (const WCHAR *)p->Data;
                ULONG chars = p->DataLength / sizeof(WCHAR);
                for (ULONG k = 0; k < chars && ws[k] != 0 && i + 1 < sizeof(ascii); k++) {
                    ascii[i++] = (ws[k] < 128) ? (char)ws[k] : '?';
                }
                ascii[i] = 0;
            }
            ZwClose(h);
        }
    }
    e->usbc.enabled = en ? 1u : 0u;
    e->usbc_auto_probe = (auto_probe <= 2u) ? auto_probe : 2u;
    e->usbc_custom_list = (ascii[0] != 0) ? 1u : 0u;
    e->usbc_learned_vid = (learned > 0u && learned <= 0xffffu) ? learned : 0u;
    e->usbc.delay_ms = usbc_delay_ms;
    e->usbc.delay_ctx = e;
    e->usbc.note_cb = ps5_hp_note;
    e->usbc.note_ctx = &e->hp;
    e->usbc.extra_count = (uint8_t)ps5_usbc_parse_device_list(ascii, e->usbc.extra, PS5_USBC_MAX_EXTRA_DEVICES);
    if (!e->usbc_custom_list && e->usbc_learned_vid != 0u) {
        uint16_t lv = (uint16_t)e->usbc_learned_vid;
        int present = 0;
        for (unsigned k = 0; k < e->usbc.extra_count; k++) {
            if (e->usbc.extra[k].vid == lv) { present = 1; break; }
        }
        if (!present) {
            unsigned keep = (e->usbc.extra_count < PS5_USBC_MAX_EXTRA_DEVICES)
                            ? e->usbc.extra_count : (PS5_USBC_MAX_EXTRA_DEVICES - 1u);
            for (unsigned k = keep; k > 0u; k--) e->usbc.extra[k] = e->usbc.extra[k - 1u];
            e->usbc.extra[0].vid = lv;
            e->usbc.extra[0].pid_min = 0x0000u;
            e->usbc.extra[0].pid_max = 0xffffu;
            e->usbc.extra[0].flags = 0u;
            e->usbc.extra_count = (uint8_t)(keep + 1u);
        }
    }
}
static void usbc_fill_status(PEXT e, PS5PWR_USBC_STATUS *o)
{
    unsigned i;
    RtlZeroMemory(o, sizeof(*o));
    o->size = sizeof(*o);
    o->version = 1u;
    o->enabled = e->usbc.enabled;
    o->policy_ok = e->usbc.policy_ok;
    o->table_count = e->usbc.table_count;
    o->pdcon_mode = e->usbc.pdcon_mode;
    o->saved_mode = e->usbc.saved_mode;
    o->state_valid = e->usbc.state_valid;
    o->seq = e->usbc.seq;
    o->notify_count = (ULONG)InterlockedCompareExchange(&e->usbc_notify_count, 0, 0);
    o->last_error = e->usbc.last_error;
    o->state[0] = e->usbc.state.connected;
    o->state[1] = e->usbc.state.device_type;
    o->state[2] = e->usbc.state.vconn;
    o->state[3] = e->usbc.state.power;
    o->state[4] = e->usbc.state.mux;
    o->state[5] = e->usbc.state.orientation;
    o->state[6] = e->usbc.state.dp_alt;
    o->state[7] = e->usbc.state.pin_assignment;
    o->state[8] = e->usbc.state.hpd;
    for (i = 0; i < PS5_USBC_MAX_DEVICES; i++) o->active_vids[i] = e->usbc.active_vids[i];
}
static int usbc_run_op(PEXT e, ULONG op)
{
    struct ps5_icc_io io;
    int r = -1;
    uint32_t old_seq;
    if (!e || !e->mbox || e->hp_stop || e->btn_sx || e->s5_quiet) return -1;
    if (op == 1u) {
        usbc_load_config(e);
    }
    icc_acquire(e);
    if (e->mbox && !e->hp_stop && !e->btn_sx && !e->s5_quiet) {
        icc_io(e, &io, 4000);
        io.relax = icc_relax_yield;
        old_seq = e->usbc.seq;
        if (op == 1u) r = ps5_usbc_apply_policy(&io, &e->usbc);
        else if (op == 2u) r = ps5_usbc_reconnect(&io, &e->usbc);
        else r = ps5_usbc_query_state(&io, &e->usbc);
        if (e->usbc.seq != old_seq && NT_SUCCESS(usbc_event_create(e)))
            KeSetEvent(e->usbc_event, IO_NO_INCREMENT, FALSE);
    }
    icc_release(e);
    if (r == 0) {
        e->usbc_last_poll_ms = now_ms();
        if (op == 1u || op == 2u) e->usbc_policy_applied = 1u;
    }
    if (op == 1u || op == 2u) e->usbc_last_op_ms = now_ms();
    if (op == 1u) {
        e->usbc_probe_after_ms = now_ms() + 6000ULL;
        ps5_hp_log(e, "usbc: policy r=%d ok=%u tbl=%u mode=%u alt=%u hpd=%u",
                   r, e->usbc.policy_ok, e->usbc.table_count, e->usbc.pdcon_mode,
                   e->usbc.state.dp_alt, e->usbc.state.hpd);
    } else if (op == 2u) {
        e->usbc_probe_after_ms = now_ms() + 6000ULL;
        ps5_hp_log(e, "usbc: reconnect r=%d mode=%u alt=%u hpd=%u",
                   r, e->usbc.pdcon_mode, e->usbc.state.dp_alt, e->usbc.state.hpd);
    }
    return r;
}
static void usbc_tick(PEXT e)
{
    if (e->hp_stop || e->btn_sx || e->s5_quiet || !e->mbox) return;
    if (!InterlockedExchange(&e->usbc_inited, 1)) {
        usbc_load_config(e);
        if (e->usbc.enabled) {
            UCHAR boot_var[4] = { 0 };
            ULONG boot_len = sizeof(boot_var);
            unsigned uefi_tbl = 0u;
            int has_custom = (e->usbc_custom_list || e->usbc_learned_vid != 0u) ? 1 : 0;
            if (NT_SUCCESS(fw_var(L"Ps5UsbcBootInit", boot_var, &boot_len)) && boot_len >= 2u && boot_var[1] == PS5_USBC_MODE_NORMAL) {
                uefi_tbl = boot_var[0];
            }
            /* On older UEFI (< r6.2.63) without early init, never reset an occupied front USB-C port at boot (prevents 0x7B on USB-C boot SSDs). */
            int defer_if_occ = (uefi_tbl < 3u) ? 1 : 0;
            struct ps5_icc_io io;
            int r = -1;
            uint32_t old_seq;
            icc_acquire(e);
            if (e->mbox && !e->hp_stop && !e->btn_sx && !e->s5_quiet) {
                icc_io(e, &io, 4000);
                io.relax = icc_relax_yield;
                old_seq = e->usbc.seq;
                r = ps5_usbc_boot_init(&io, &e->usbc, uefi_tbl, has_custom, defer_if_occ);
                if (e->usbc.seq != old_seq && NT_SUCCESS(usbc_event_create(e)))
                    KeSetEvent(e->usbc_event, IO_NO_INCREMENT, FALSE);
            }
            icc_release(e);
            e->usbc_deferred = (r == 2) ? 1u : 0u;
            e->usbc_last_poll_ms = now_ms();
            e->usbc_prev_conn = e->usbc.state_valid ? e->usbc.state.connected : 0u;
            e->usbc_saw_empty = (e->usbc.state_valid && e->usbc.state.connected == 1u) ? 1u : 0u;
            e->usbc_policy_applied = (r == 0 || r == 1 || uefi_tbl >= 3u) ? 1u : 0u;
            e->usbc_reconn_tried = 0u;
            e->usbc_reconn_attempts = 0u;
            e->usbc_empty_attempts = 0u;
            e->usbc_mode_bad_streak = 0u;
            e->usbc_last_op_ms = now_ms();
            e->usbc_conn_since_ms = now_ms();
            e->usbc_probe_after_ms = now_ms() + 6000ULL;
            ps5_hp_log(e, "usbc: boot-init r=%d uefi_tbl=%u ok=%u tbl=%u mode=%u conn=%u alt=%u hpd=%u",
                       r, uefi_tbl, e->usbc.policy_ok, e->usbc.table_count, e->usbc.pdcon_mode,
                       e->usbc.state.connected, e->usbc.state.dp_alt, e->usbc.state.hpd);
        }
        return;
    }
    if (e->usbc.enabled &&
        (InterlockedExchange(&e->usbc_notify_pending, 0) || now_ms() - e->usbc_last_poll_ms >= 1000ULL)) {
        (void)usbc_run_op(e, 3u);
    }
    if (e->usbc.enabled && e->usbc.state_valid) {
        UCHAR conn = e->usbc.state.connected;
        if (conn == 1u) {
            if (!e->usbc_disc_since_ms) e->usbc_disc_since_ms = now_ms();
            e->usbc_conn_since_ms = 0;
            e->usbc_probe_after_ms = now_ms() + 6000ULL;
            if (now_ms() - e->usbc_disc_since_ms >= 1500ULL) {
                e->usbc_saw_empty = 1u;
                if (now_ms() - e->usbc_disc_since_ms >= 5000ULL) {
                    /* Only reset retry budget after a genuine physical unplug (>= 5 s empty),
                     * never after a transient 1.5-4 s PDCON bounce caused by apply_policy itself. */
                    e->usbc_reconn_tried = 0u;
                    e->usbc_reconn_attempts = 0u;
                }
                if (e->usbc.pdcon_mode != PS5_USBC_MODE_NORMAL) {
                    if (e->usbc_mode_bad_streak < 255u) e->usbc_mode_bad_streak++;
                } else {
                    e->usbc_mode_bad_streak = 0u;
                }
                {
                    ULONGLONG backoff = (e->usbc_empty_attempts == 0u) ? 15000ULL
                                      : (e->usbc_empty_attempts == 1u ? 30000ULL : 60000ULL);
                    if (e->usbc_empty_attempts < 3u &&
                        (e->usbc_deferred || !e->usbc.policy_ok ||
                         !e->usbc_policy_applied || e->usbc_mode_bad_streak >= 3u) &&
                        now_ms() - e->usbc_last_op_ms >= backoff) {
                        /* Front USB-C is steadily empty -> bounded retry to arm allowlist + NORMAL mode (v1.36.34). */
                        e->usbc_deferred = 0u;
                        e->usbc_empty_attempts++;
                        e->usbc_mode_bad_streak = 0u;
                        (void)usbc_run_op(e, 1u);
                    }
                }
            }
            if (now_ms() - e->usbc_disc_since_ms >= 4000ULL)
                e->usbc_probed_attach = 0u;
        } else if (conn == 2u) {
            /* Attaching / CC debounce in progress: never interrupt hardware negotiation. */
        } else if (conn == 3u) {
            if (e->usbc_prev_conn != 3u) {
                e->usbc_conn_since_ms = now_ms();
                e->usbc_reconn_tried = 0u;
                e->usbc_probe_after_ms = now_ms() + 6000ULL;
            }
            e->usbc_disc_since_ms = 0;
            if (e->usbc.state.dp_alt == 2u) {
                e->usbc_reconn_tried = 0u;
                e->usbc_reconn_attempts = 0u;
                e->usbc_empty_attempts = 0u;
                e->usbc_mode_bad_streak = 0u;
            }
            if (e->usbc_saw_empty && e->usbc.state.dp_alt != 2u && !e->usbc_reconn_tried &&
                e->usbc_reconn_attempts < 2u &&
                e->usbc_conn_since_ms != 0 && now_ms() - e->usbc_conn_since_ms >= 2500ULL &&
                now_ms() - e->usbc_last_op_ms >= 15000ULL) {
                if (!e->usbc_policy_applied || !e->usbc.policy_ok ||
                    e->usbc.pdcon_mode != PS5_USBC_MODE_NORMAL ||
                    (e->usbc.state.vconn == 2u && e->usbc.state.mux == 2u && e->usbc.state.dp_alt == 1u)) {
                    e->usbc_reconn_tried = 1u;
                    e->usbc_reconn_attempts++;
                    (void)usbc_run_op(e, 1u);
                }
            }
            {
                int probe_eligible = (e->usbc_auto_probe == 1u) ||
                                     (e->usbc_auto_probe == 2u && !e->usbc_deferred &&
                                      e->usbc.state.vconn == 2u && e->usbc.state.mux == 2u);
                if (e->usbc.state.dp_alt == 1u && probe_eligible && !e->usbc_custom_list &&
                    !e->usbc_probed_attach && now_ms() >= e->usbc_probe_after_ms) {
                    /* Re-query state right before probing so a cable that already finished
                     * entering DP Alt-Mode (dp_alt==2) is never disturbed. */
                    (void)usbc_run_op(e, 3u);
                    if (e->usbc.state_valid && e->usbc.state.connected == 3u && e->usbc.state.dp_alt == 1u &&
                        (e->usbc_auto_probe == 1u || (e->usbc.state.vconn == 2u && e->usbc.state.mux == 2u))) {
                        uint16_t found = 0u;
                        int pr = 0;
                        e->usbc_probed_attach = 1u;
                        icc_acquire(e);
                        if (e->mbox && !e->hp_stop && !e->btn_sx && !e->s5_quiet) {
                            struct ps5_icc_io io;
                            icc_io(e, &io, 4000);
                            io.relax = icc_relax_yield;
                            pr = ps5_usbc_auto_probe(&io, &e->usbc, g_ps5_usbc_probe_vids, PS5_USBC_PROBE_VID_COUNT, &found);
                            if (pr > 0 && NT_SUCCESS(usbc_event_create(e)))
                                KeSetEvent(e->usbc_event, IO_NO_INCREMENT, FALSE);
                        }
                        icc_release(e);
                        e->usbc_probe_after_ms = now_ms() + 15000ULL;
                        e->usbc_last_op_ms = now_ms();
                        if (pr > 0 && found != 0u) {
                            ULONG lv = (ULONG)found;
                            e->usbc_learned_vid = lv;
                            e->usbc_policy_applied = 1u;
                            e->usbc_reconn_tried = 0u;
                            e->usbc_empty_attempts = 0u;
                            e->usbc_mode_bad_streak = 0u;
                            reg_set(L"UsbcDpLearnedVid", REG_DWORD, &lv, sizeof(lv));
                            ps5_hp_log(e, "usbc: auto-probe learned vid=0x%04x alt=%u hpd=%u",
                                       found, e->usbc.state.dp_alt, e->usbc.state.hpd);
                        } else {
                            ps5_hp_log(e, "usbc: auto-probe no dp-alt match (r=%d)", pr);
                        }
                    }
                }
            }
        }
        e->usbc_prev_conn = conn;
    }
}

static void verde_boot_watchdog_check(PEXT e)
{
    /* v1.36.35 (#155): Run EXACTLY ONCE per OS boot at hp_thread entry.
     * Boot 1: marks VerdeConfirmBoots=1 immediately so even a 5 s hard power-off is recorded on disk.
     * Boot 2+: if still unconfirmed, reverts bc250kmd EnableHotplugModeSet=7 + ps5pwr HotplugMode=0 and keeps firmware picture.
     * Never called inside hp_arm(), so runtime HotplugMode changes on Boot 0 before reboot can never burn the counter. */
    if (e->verde_boot_checked) return;
    e->verde_boot_checked = 1u;
    if (reg_dword(L"VerdeConfirmPending", 0) == 1u) {
        ULONG vb = reg_dword(L"VerdeConfirmBoots", 0);
        if (vb >= 1u) {
            ULONG z = 0u, one = 1u;
            reg_set(L"VerdeConfirmPending", REG_DWORD, &z, sizeof(z));
            reg_set(L"VerdeConfirmBoots", REG_DWORD, &z, sizeof(z));
            reg_set(L"VerdeAutoReverted", REG_DWORD, &one, sizeof(one));
            reg_set(L"HotplugMode", REG_DWORD, &z, sizeof(z));
            reg_set_abs_dword(L"\\Registry\\Machine\\System\\CurrentControlSet\\Services\\bc250kmd\\Parameters",
                              L"EnableHotplugModeSet", 7u);
            ps5_hp_log(e, "hotplug: VERDE test mode unconfirmed after previous boot (%lu) -> auto-reverted to safe display mode", vb);
        } else {
            ULONG one = 1u;
            reg_set(L"VerdeConfirmBoots", REG_DWORD, &one, sizeof(one));
            ps5_hp_log(e, "hotplug: VERDE test boot 1 marked (confirm required in Windows; auto-reverts on next boot if unconfirmed)");
        }
    }
}

static VOID hp_thread(PVOID ctx)
{
    PEXT e = ctx; ULONG tick = 0, tries = 0; ULONGLONG retry_at = 0;
    LARGE_INTEGER period;
    rtc_init_once(e);                                    /* v1.36.0: read-only Salina RTC + NVS correction */
    verde_boot_watchdog_check(e);                        /* v1.36.35: once-per-boot VERDE confirm watchdog */
    while (!e->hp_stop) {
        int second = tick++ % (1000 / HP_TICK_MS) == 0;
        if (second) btn_config(e);                       /* v1.10: EnablePowerButton once per second */
        if (second) {                                    /* HotplugMode once per second */
            ULONG m = reg_dword(L"HotplugMode", HP_CFG_MISSING);   /* v1.18.0: on by default (was 0 = off) */
            ULONG missing = m == HP_CFG_MISSING;                 /* v1.33: the converter decides what a missing value means (hp_arm) */
            if (missing) m = PS5_HP_PICK;
            if (missing != e->hp_default) {
                e->hp_default = missing;
                if (reg_dword(L"VerdeConfirmPending", 0) == 1u && reg_dword(L"VerdeConfirmBoots", 0) == 0u) {
                    /* Pending reboot to activate VERDE test mode: do not live-rearm on Boot 0. */
                    ps5_hp_log(e, "hotplug: VERDE test mode staged for next boot; keeping current state until restart");
                } else if (e->hp_state == HP_INACTIVE || e->hp_state == HP_ARMED) {
                    if (e->hp_state == HP_ARMED) hp_disarm(e);
                    e->hp_state = HP_IDLE; tries = 0; retry_at = 0;
                }
            }
            if (m > PS5_HP_PICK) m = 0;   /* v1.13: 4 = PICK */
            if (m != e->hp_cfg) {
                ps5_hp_log(e, "hotplug: HotplugMode %lu -> %lu", e->hp_cfg, m);
                if (!m && e->hp_state == HP_ARMED) hp_disarm(e);
                if (!m) e->hp_state = HP_IDLE;
                else if (e->hp_state == HP_ARMED) { e->hp.mode = m; e->hp.pending = 0; }
                else if (!(reg_dword(L"VerdeConfirmPending", 0) == 1u && reg_dword(L"VerdeConfirmBoots", 0) == 0u)) { e->hp_state = HP_IDLE; tries = 0; retry_at = 0; }
                e->hp_cfg = m;
            }
        }
        if (e->hp_cfg && (e->hp_state == HP_IDLE || e->hp_state == HP_ARM_FAILED) && tries < HP_ARM_TRIES &&
            now_ms() >= retry_at) {
            e->hp_state = hp_arm(e, e->hp_cfg);
            if (e->hp_state == HP_ARM_FAILED && ++tries == HP_ARM_TRIES)
                ps5_hp_log(e, "hotplug: arm failed %u times: change HotplugMode to retry", HP_ARM_TRIES);
            retry_at = now_ms() + HP_ARM_RETRY_MS;
        }
        if (e->hp_state == HP_ARMED) hp_tick(e);
        if (e->btn_on) btn_tick(e);                      /* v1.10 */
        if (tick & 1) fc_service(e);                     /* v1.17: fan curve every 500 ms (before usbc_tick) */
        if (!e->btn_sx && !e->s5_quiet) usbc_tick(e);    /* v1.36.26: non-destructive front USB-C DP boot-init & notify refresh */
        if (!e->btn_sx) br_tick(second);                 /* v1.22.0: CPU clock bridge every 250 ms (not while leaving S0) */
        period.QuadPart = -10LL * 1000 * HP_TICK_MS;     /* v1.10: always 250 ms (was 1 s while not armed) */
        KeWaitForSingleObject(&e->hp_wake, Executive, KernelMode, FALSE, &period);
    }
    btn_off(e, "thread stops");                          /* v1.10: stop/remove/unload/S5 - mbox still mapped here */
    fc_stop(e, "thread stops", 0);                          /* v1.17: original servo table + firmware auto */
    fc_restore_original(e, "thread stops");
    br_cores_reset_p0();                                 /* v1.36.0: leave every CPU core at P0 on stop/S5 */
    ps5_hp_log(e, "hotplug: thread stops");
    PsTerminateSystemThread(STATUS_SUCCESS);
}
NTSYSAPI NTSTATUS NTAPI ZwWaitForSingleObject(HANDLE Handle, BOOLEAN Alertable, PLARGE_INTEGER Timeout);   /* ntifs.h */
/* v1.23.0: LED thread - ZwNotifyChangeKey on Parameters\Led wakes it the moment the Dashboard writes Color/Brightness
 * (the slider follows in real time); without a change it re-applies every 60 s. No ICC once stop/S5 has begun. */
static void led_service(PEXT e, HANDLE hk)
{
    ULONG v[4] = { 0xffffffffu, 100, 0xffffffffu, PS5_LED_DEFAULT_MIX }; PCWSTR nm[4] = { L"Color", L"Brightness", L"Raw", L"Mix" }; ULONG i; ULONGLONG cfg;
    for (i = 0; i < 4 && hk; i++) {
        UNICODE_STRING s; ULONG len = 0, buf[(sizeof(KEY_VALUE_PARTIAL_INFORMATION) + sizeof(ULONG) + 3) / 4];
        PKEY_VALUE_PARTIAL_INFORMATION q = (PKEY_VALUE_PARTIAL_INFORMATION)buf;
        RtlInitUnicodeString(&s, nm[i]);
        if (NT_SUCCESS(ZwQueryValueKey(hk, &s, KeyValuePartialInformation, q, sizeof(buf), &len)) && q->Type == REG_DWORD && q->DataLength == sizeof(ULONG)) v[i] = *(ULONG *)q->Data;
    }
    if (hk && reg_dword(L"LedRecordEnable", 0) == 1) {    /* v1.25.0: diagnostic path - a whole indicator record, as it is */
        UNICODE_STRING s; ULONG len = 0, rb[(sizeof(KEY_VALUE_PARTIAL_INFORMATION) + 128 + 3) / 4];
        PKEY_VALUE_PARTIAL_INFORMATION q = (PKEY_VALUE_PARTIAL_INFORMATION)rb;
        RtlInitUnicodeString(&s, L"Record");
        if (NT_SUCCESS(ZwQueryValueKey(hk, &s, KeyValuePartialInformation, q, sizeof(rb), &len)) && q->Type == REG_BINARY &&
            q->DataLength >= 4 && q->DataLength <= 128) {
            ULONGLONG h = 1469598103934665603ull; UCHAR out[64]; unsigned outn = 0; LONG r;
            for (i = 0; i < q->DataLength; i++) h = (h ^ q->Data[i]) * 1099511628211ull;   /* FNV-1a: a new record is a change */
            cfg = LED_RAW | 0x4000000000000000ull | (h & 0x3FFFFFFFFFFFFFFFull);
            if (cfg == e->led_cfg && now_ms() - e->led_at < 60000) return;
            if (e->led_stop || e->hp_stop || e->btn_sx || !e->mbox) return;
            icc_acquire(e); r = icc_query_robust(e, 0x09, LED_TYPE, q->Data, q->DataLength, out, sizeof(out), &outn); icc_release(e);
            if (cfg != e->led_cfg) {
                ps5_hp_log(e, "led: record %lu bytes %02x %02x %02x %02x %02x %02x -> %ld (reply %u)", q->DataLength, q->Data[0], q->Data[1],
                           q->DataLength > 4 ? q->Data[4] : 0, q->DataLength > 5 ? q->Data[5] : 0, q->DataLength > 6 ? q->Data[6] : 0,
                           q->DataLength > 7 ? q->Data[7] : 0, r, outn);
                reg_set(L"LedRecordResult", REG_DWORD, &r, sizeof(r));
                reg_set(L"LedRecordReply", REG_BINARY, out, outn > sizeof(out) ? (ULONG)sizeof(out) : (ULONG)outn);
            }
            e->led_cfg = cfg; e->led_result = r; e->led_at = now_ms();
            return;
        }
    }
    if (v[2] <= 0xffffffu) {                                /* Raw = blue | white << 8 | orange << 16 (levels): free mix, not persisted */
        cfg = LED_RAW | v[2];
        if (cfg == e->led_cfg && now_ms() - e->led_at < 60000) return;
        if (e->led_stop || e->hp_stop || e->btn_sx || !e->mbox) return;
        { UCHAR lb[25]; LONG r; (void)ps5_led_build_raw(lb, v[2] & 0xff, (v[2] >> 8) & 0xff, (v[2] >> 16) & 0xff);
          icc_acquire(e); r = icc_query_robust(e, 0x09, LED_TYPE, lb, 25, NULL, 0, NULL); icc_release(e);
          if (cfg != e->led_cfg) ps5_hp_log(e, "led: raw %06lx -> %ld", v[2], r);
          e->led_cfg = cfg; e->led_result = r; e->led_at = now_ms(); }
        return;
    }
    if (v[0] >= PS5_LED_COLORS) return;                      /* never set: the start default stays */
    if (v[1] > 100) v[1] = 100;
    if (!ps5_led_mix_ok(v[3])) v[3] = PS5_LED_DEFAULT_MIX;
    cfg = LED_CFG(v[0], v[1], v[3]);
    if (cfg == e->led_cfg && now_ms() - e->led_at < 60000) return;
    if (e->led_stop || e->hp_stop || e->btn_sx || !e->mbox) return;
    {
        UCHAR lb[25]; LONG r; (void)ps5_led_build_cfg(lb, v[0], v[1], v[3]);
        icc_acquire(e); r = icc_query_robust(e, 0x09, LED_TYPE, lb, 25, NULL, 0, NULL); icc_release(e);
        if (cfg != e->led_cfg) ps5_hp_log(e, "led: colour %lu brightness %lu%% mix %06lx -> %ld", v[0], v[1], v[0] == PS5_LED_MIX ? v[3] : 0, r);
        if (r != e->led_result || cfg != e->led_cfg) reg_set(L"LedResult", REG_DWORD, &r, sizeof(r));
        e->led_cfg = cfg; e->led_result = r; e->led_at = now_ms();
    }
}
static VOID led_thread(PVOID ctx)
{
    PEXT e = ctx; HANDLE hk = NULL; OBJECT_ATTRIBUTES oa; IO_STATUS_BLOCK iosb; LARGE_INTEGER to; UNICODE_STRING n;
    while (!e->led_stop) {
        if (!hk && g_params.Length) {                       /* Parameters\Led, opened for notifications */
            HANDLE hp;
            InitializeObjectAttributes(&oa, &g_params, OBJ_KERNEL_HANDLE | OBJ_CASE_INSENSITIVE, NULL, NULL);
            if (NT_SUCCESS(ZwOpenKey(&hp, KEY_READ, &oa))) {
                RtlInitUnicodeString(&n, L"Led");
                InitializeObjectAttributes(&oa, &n, OBJ_KERNEL_HANDLE | OBJ_CASE_INSENSITIVE, hp, NULL);
                if (!NT_SUCCESS(ZwOpenKey(&hk, KEY_READ | KEY_NOTIFY, &oa))) hk = NULL;
                ZwClose(hp);
            }
        }
        if (hk) (void)ZwNotifyChangeKey(hk, e->led_evt, NULL, NULL, &iosb, REG_NOTIFY_CHANGE_LAST_SET, FALSE, NULL, 0, TRUE);
        led_service(e, hk);
        if (!(e->led_cfg & LED_RAW) && e->led_cfg != e->led_var_cfg && now_ms() - e->led_at >= 2000 && !e->led_stop && !e->btn_sx) {   /* stable 2 s: keep it for the firmware (raw levels are not kept; the own mix is) */
            ULONG c = (ULONG)(e->led_cfg >> 8) & 0xff, p = (ULONG)e->led_cfg & 0xff, m = (ULONG)(e->led_cfg >> 16) & 0xffffff;
            NTSTATUS vs = led_var_set(c, p, c == PS5_LED_MIX ? m : PS5_LED_DEFAULT_MIX);
            ps5_hp_log(e, "led: PswLed colour %lu brightness %lu%% mix %06lx -> 0x%08lx", c, p, m, vs);
            e->led_var_cfg = e->led_cfg;
        }
        to.QuadPart = (!(e->led_cfg & LED_RAW) && e->led_cfg != e->led_var_cfg) ? -10LL * 1000 * 2100 : hk ? -10LL * 1000 * 10000 : -10LL * 1000 * 1000;   /* PswLed pending 2.1 s, else 10 s (1 s without notifications) */
        (void)ZwWaitForSingleObject(e->led_evt, FALSE, &to);
        if (!e->led_stop) { LARGE_INTEGER d; d.QuadPart = -10LL * 1000 * 15; KeDelayExecutionThread(KernelMode, FALSE, &d); }   /* 15 ms: a slider burst ends in one step per frame */
    }
    if (hk) ZwClose(hk);
    PsTerminateSystemThread(STATUS_SUCCESS);
}
static void led_start(PEXT e)
{
    HANDLE h; OBJECT_ATTRIBUTES oa;
    if (e->led_thread) return;
    InterlockedExchange(&e->led_stop, 0);
    InitializeObjectAttributes(&oa, NULL, OBJ_KERNEL_HANDLE, NULL, NULL);
    if (!e->led_evt && !NT_SUCCESS(ZwCreateEvent(&e->led_evt, EVENT_ALL_ACCESS, &oa, SynchronizationEvent, FALSE))) { e->led_evt = NULL; return; }
    if (!NT_SUCCESS(PsCreateSystemThread(&h, THREAD_ALL_ACCESS, &oa, NULL, NULL, led_thread, e))) return;
    if (!NT_SUCCESS(ObReferenceObjectByHandle(h, SYNCHRONIZE, *PsThreadType, KernelMode, (PVOID *)&e->led_thread, NULL))) {
        e->led_thread = NULL; InterlockedExchange(&e->led_stop, 1); (void)ZwSetEvent(e->led_evt, NULL); ZwWaitForSingleObject(h, FALSE, NULL);
    }
    ZwClose(h);
}
static void led_halt(PEXT e)
{
    InterlockedExchange(&e->led_stop, 1);
    if (e->led_evt) (void)ZwSetEvent(e->led_evt, NULL);
    if (e->led_thread) { KeWaitForSingleObject(e->led_thread, Executive, KernelMode, FALSE, NULL); ObDereferenceObject(e->led_thread); e->led_thread = NULL; }
    if (e->led_evt) { ZwClose(e->led_evt); e->led_evt = NULL; }
}
static void hp_start(PEXT e)
{
    HANDLE h; OBJECT_ATTRIBUTES oa;
    if (e->hp_thread) return;
    e->hp_cfg = 0; e->hp_state = HP_IDLE;            /* (re)start: HotplugMode is read and armed afresh */
    InterlockedExchange(&e->hp_stop, 0);
    KeClearEvent(&e->hp_wake);
    InitializeObjectAttributes(&oa, NULL, OBJ_KERNEL_HANDLE, NULL, NULL);
    if (!NT_SUCCESS(PsCreateSystemThread(&h, THREAD_ALL_ACCESS, &oa, NULL, NULL, hp_thread, e))) return;
    if (!NT_SUCCESS(ObReferenceObjectByHandle(h, SYNCHRONIZE, *PsThreadType, KernelMode, (PVOID *)&e->hp_thread, NULL))) {
        e->hp_thread = NULL;
        InterlockedExchange(&e->hp_stop, 1); KeSetEvent(&e->hp_wake, IO_NO_INCREMENT, FALSE);
        ZwWaitForSingleObject(h, FALSE, NULL);
    }
    ZwClose(h);
}
/* PASSIVE_LEVEL; waits at most for the stage in flight (ICC deadline 12 s) */
static void hp_halt(PEXT e)
{
    led_halt(e);                                            /* v1.23.0 */
    InterlockedExchange(&e->hp_stop, 1);
    KeSetEvent(&e->hp_wake, IO_NO_INCREMENT, FALSE);
    if (e->hp_thread) {
        KeWaitForSingleObject(e->hp_thread, Executive, KernelMode, FALSE, NULL);
        ObDereferenceObject(e->hp_thread);
        e->hp_thread = NULL;
    }
}

static NTSTATUS complete(PIRP irp, NTSTATUS st, ULONG_PTR info);

/* ---------------------------------------------------------------- PnP */
static NTSTATUS dispatch_pnp(PDEVICE_OBJECT d, PIRP irp)
{
    if (d == g_ctl) return complete(irp, STATUS_NOT_SUPPORTED, 0);
    PEXT e = d->DeviceExtension;
    PIO_STACK_LOCATION s = IoGetCurrentIrpStackLocation(irp);
    NTSTATUS st;
    switch (s->MinorFunction) {
    case IRP_MN_START_DEVICE:
        st = forward_sync(e, irp);
        if (NT_SUCCESS(st)) {
            st = map_resources(e, s->Parameters.StartDevice.AllocatedResourcesTranslated);
            if (NT_SUCCESS(st)) {
                /* v1.36.23: initialize Salina glue IP blocks (exact PS5 Linux spcie_init, hardware-idempotent)
                 * on 104D:9107 start so Wi-Fi/BT/GbE never race a delayed or disabled ps5gbe. */
                if (e->bar2_pa.QuadPart && e->bar4_pa.QuadPart) {
                    volatile UCHAR *sb2 = (volatile UCHAR *)MmMapIoSpaceEx(e->bar2_pa, PS5_SPCIE_BAR2_MIN_LEN, PAGE_READWRITE | PAGE_NOCACHE);
                    volatile UCHAR *sb4 = (volatile UCHAR *)MmMapIoSpaceEx(e->bar4_pa, PS5_SPCIE_BAR4_MIN_LEN, PAGE_READWRITE | PAGE_NOCACHE);
                    if (sb2 && sb4) {
                        ULONG schip = 0;
                        int sr = ps5_spcie_ensure_init(sb2, sb4, &schip);
                        e->spcie_state = (sr > 0) ? (ULONG)sr : 0u;
                        reg_set(L"SalinaSpcieInit", REG_DWORD, &e->spcie_state, sizeof(e->spcie_state));
                    }
                    if (sb4) MmUnmapIoSpace((PVOID)sb4, PS5_SPCIE_BAR4_MIN_LEN);
                    if (sb2) MmUnmapIoSpace((PVOID)sb2, PS5_SPCIE_BAR2_MIN_LEN);
                }
                icc_acquire(e);
                {   /* v1.23.0: the configured LED colour/brightness when set, else white/dim as before */
                    UCHAR lb[25]; ULONG lc, lp, lm;
                    led_key_ensure();
                    ULONG vc, vp, vm; BOOLEAN have = led_var_get(&vc, &vp, &vm);
                    lc = led_reg(L"Color", 0xffffffffu); lp = led_reg(L"Brightness", PS5_LED_DEFAULT_BRIGHTNESS); lm = led_reg(L"Mix", PS5_LED_DEFAULT_MIX);
                    if (lc >= PS5_LED_COLORS) { lc = vc; lp = vp; lm = vm; }   /* not set in this Windows: what the firmware uses (default ice blue 50 %) */
                    if (lp > 100) lp = 100;
                    if (!ps5_led_mix_ok(lm)) lm = PS5_LED_DEFAULT_MIX;
                    (void)ps5_led_build_cfg(lb, lc, lp, lm); e->led_cfg = LED_CFG(lc, lp, lm);
                    e->led_var_cfg = have ? LED_CFG(vc, vp, vm) : ~0ull;   /* a registry value the firmware does not know yet goes to PswLed after 2 s */
                    e->led_result = icc_query_robust(e, 0x09, LED_TYPE, lb, 25, NULL, 0, NULL);
                    e->led_at = now_ms();
                }
                icc_release(e);
                log_event(d, 1, e->led_result, 0);     /* 1 = started, data0 = LED query result (0 ok) */
                e->started = 1;
                g_fdo_ext = e;
                cpb_enable();                          /* v1.21.0: CPU boost allowed (HWCR.CpbDis off) */
                {   /* v1.26.0: the last-EDID values describe this boot only */
                    ULONG one = 1; UCHAR none = 0;
                    reg_set(L"HotplugLastEdidSame", REG_DWORD, &one, sizeof(one));
                    reg_set(L"HotplugLastEdid", REG_BINARY, &none, 0);
                }
                hp_start(e);                           /* v1.4: idle unless HotplugMode != 0; v1.10 power button */
                led_start(e);                          /* v1.23.0: console light follows Parameters\Led in real time */
                if (!e->btn_bug_reg)                   /* v1.10: F20 also after a bugcheck (notifications off) */
                    e->btn_bug_reg = KeRegisterBugCheckCallback(&e->btn_bug, btn_bugcheck, e, sizeof(*e), (PUCHAR)"ps5pwr");
                if (!e->shutdown_reg && NT_SUCCESS(IoRegisterShutdownNotification(d)))
                    e->shutdown_reg = 1;               /* v1.36.5 (#94): restore EMC AUTO + GameOS table early on shutdown */
            }
        }
        irp->IoStatus.Status = st;
        IoCompleteRequest(irp, IO_NO_INCREMENT);
        return st;
    case IRP_MN_REMOVE_DEVICE:
        oc_safe_reset("remove");                       /* v1.14.0 */
        hp_halt(e);                                    /* v1.10: the thread switches the button off on its way out */
        btn_off(e, "remove");
        if (InterlockedExchange(&e->shutdown_reg, 0)) IoUnregisterShutdownNotification(d);
        if (e->btn_bug_reg) { KeDeregisterBugCheckCallback(&e->btn_bug); e->btn_bug_reg = 0; }
        if (e->fc_bug_reg) { KeDeregisterBugCheckCallback(&e->fc_bug); e->fc_bug_reg = 0; }   /* v1.17 */
        btn_event_close(e);
        pick_event_close(e);   /* v1.13 */
        usbc_event_close(e);   /* v1.36.25 */
        if (g_fdo_ext == e) g_fdo_ext = NULL;
        irp->IoStatus.Status = STATUS_SUCCESS;
        IoSkipCurrentIrpStackLocation(irp);
        st = IoCallDriver(e->lower, irp);
        unmap(e);
        IoDetachDevice(e->lower);
        IoDeleteDevice(d);
        return st;
    case IRP_MN_STOP_DEVICE:
    case IRP_MN_SURPRISE_REMOVAL:
        oc_safe_reset("stop");                         /* v1.14.0 */
        hp_halt(e);                                    /* v1.4: no ICC access after this point */
        btn_off(e, "stop");                            /* v1.10: no-op if the thread already did it */
        unmap(e);
        /* fall through */
    case IRP_MN_QUERY_STOP_DEVICE:
    case IRP_MN_QUERY_REMOVE_DEVICE:
        /* v1.19.0 (a driver update that reinstalls 104D:9107 in the running Windows resets the USB boot disk
         * in the same second, then BUGCODE_USB3_DRIVER; a stop/D3 of the Salina glue function cuts more than this driver,
         * up to the whole console): never stopped or removed while Windows runs. A new ps5pwr is taken at the next start. */
        return complete(irp, STATUS_UNSUCCESSFUL, 0);
    case IRP_MN_QUERY_PNP_DEVICE_STATE:                /* v1.19.0: Device Manager cannot disable it either */
        st = forward_sync(e, irp);
        if (st == STATUS_NOT_SUPPORTED) { st = STATUS_SUCCESS; irp->IoStatus.Information = 0; }
        if (NT_SUCCESS(st)) irp->IoStatus.Information |= PNP_DEVICE_NOT_DISABLEABLE;
        irp->IoStatus.Status = st;
        IoCompleteRequest(irp, IO_NO_INCREMENT);
        return st;
    case IRP_MN_CANCEL_STOP_DEVICE:
    case IRP_MN_CANCEL_REMOVE_DEVICE:
        irp->IoStatus.Status = STATUS_SUCCESS;
        /* fall through */
    default:
        IoSkipCurrentIrpStackLocation(irp);
        return IoCallDriver(e->lower, irp);
    }
}

/* v1.36.7: PASSIVE, once per S5 - threads stopped and waited for (at most 15 s each: one ICC deadline of 12 s + margin),
 * then the clock bridge is left like at power-on: window closed, every core at P0. A thread that does not stop in time
 * keeps its reference (stop/remove/unload wait for it again). */
static void s5_quiesce(PEXT e)
{
    LARGE_INTEGER to; to.QuadPart = -10LL * 1000 * 1000 * 15;
    if (InterlockedExchange(&e->s5_quiet, 1)) return;
    InterlockedExchange(&e->led_stop, 1);
    if (e->led_evt) (void)ZwSetEvent(e->led_evt, NULL);
    if (e->led_thread && KeWaitForSingleObject(e->led_thread, Executive, KernelMode, FALSE, &to) == STATUS_SUCCESS) {
        ObDereferenceObject(e->led_thread); e->led_thread = NULL;
    }
    InterlockedExchange(&e->hp_stop, 1);
    KeSetEvent(&e->hp_wake, IO_NO_INCREMENT, FALSE);
    if (e->hp_thread && KeWaitForSingleObject(e->hp_thread, Executive, KernelMode, FALSE, &to) == STATUS_SUCCESS) {
        ObDereferenceObject(e->hp_thread); e->hp_thread = NULL;
    }
    /* v1.36.20 (GitHub #132): if FLAVA3 is running HDMI 2.1 FRL (4K100/4K120), cleanly stop FRL + clear SCDC 0x31=0
     * before warm restart/shutdown so UEFI GOP never boots onto a sink/bridge stuck in YCbCr 4:2:2 FRL mode. */
    if (e->mbox && e->hp.frl_active && e->hp.cfg.converter == PS5_HP_CONVERTER_FLAVA3) {
        struct ps5_icc_io io;
        icc_acquire(e);
        icc_prepare(e);
        icc_io(e, &io, 4000); io.relax = icc_relax_yield;
        int cr = ps5_flava3_frl_cleanup(&e->hp.cfg, &io, &g_hp_packet, ps5_hp_note, &e->hp);
        e->hp.frl_active = 0;
        icc_release(e);
        ps5_hp_log(e, "hotplug: S5 FLAVA3 FRL cleanup result %d", cr);
    }
    /* v1.36.46: VERDE >340 MHz shutdown downshift to 1080p60 is performed by bc250kmd PowerAdapterDown
     * (paired DP0 + VERDE mode 0 via IOCTL_PS5PWR_HP_PROGRAM below). Do not send a premature standalone
     * initVerde/EV(3,0) here, which leaves the sink/bridge stuck in >340 MHz and breaks UEFI video. */
    if (!ps5_smu_blocked() && (!g_is_viola || g_viola_fw_ready)) {
        (void)InterlockedExchange(&g_br_open, 0);
        (void)br_send(0, 0, 0);
        g_br_cur_p3 = g_br_cur_p2 = 0;
    }
    br_cores_reset_p0();
}
/* ---------------------------------------------------------------- power: S5 -> ICC off / reboot */
static NTSTATUS dispatch_power(PDEVICE_OBJECT d, PIRP irp)
{
    PEXT e = d->DeviceExtension;
    PIO_STACK_LOCATION s = IoGetCurrentIrpStackLocation(irp);
    if (d == g_ctl) { irp->IoStatus.Status = STATUS_SUCCESS; PoStartNextPowerIrp(irp); IoCompleteRequest(irp, IO_NO_INCREMENT); return STATUS_SUCCESS; }
    if (s->MinorFunction == IRP_MN_SET_POWER && s->Parameters.Power.Type == SystemPowerState &&
        s->Parameters.Power.State.SystemState == PowerSystemShutdown) {
        InterlockedIncrement(&e->s5_seen);
        e->shutdown_type = (LONG)s->Parameters.Power.ShutdownType;
        InterlockedExchange(&e->hp_stop, 1);           /* v1.4: hotplug thread leaves ICC after its stage */
        InterlockedExchange(&e->led_stop, 1);          /* v1.36.6: stop LED thread from touching ICC during ResetSystem */
        KeSetEvent(&e->hp_wake, IO_NO_INCREMENT, FALSE);
        oc_safe_reset("S5");                           /* v1.14.0: before the console is switched off or restarted */
    }
    /* v1.10: leaving S0 (sleep/hibernate/shutdown/restart): button notifications off + drained before anything else
     * (F20: a queued press notification made the next shutdown hang without S5); back in S0 the thread re-enables */
    if (s->MinorFunction == IRP_MN_SET_POWER && s->Parameters.Power.Type == SystemPowerState && d != g_ctl) {
        if (s->Parameters.Power.State.SystemState == PowerSystemWorking) InterlockedExchange(&e->btn_sx, 0);
        else {
            InterlockedExchange(&e->btn_sx, 1);
            if (KeGetCurrentIrql() == PASSIVE_LEVEL) {
                int is_s5 = (s->Parameters.Power.State.SystemState == PowerSystemShutdown);
                int reboot = (s->Parameters.Power.ShutdownType == PowerActionShutdownReset);
                UCHAR warm = 0; ULONG wl = sizeof(warm);
                int force_gameos = (InterlockedCompareExchange(&e->reboot_gameos, 0, 0) != 0);
                int is_warm = is_s5 && reboot && !force_gameos && NT_SUCCESS(fw_var(L"PswWarmReentry", &warm, &wl)) && warm == 1;
                btn_off(e, s->Parameters.Power.State.SystemState == PowerSystemShutdown ? "S5" : "Sx");
                if (is_warm) {
                    fc_stop(e, "S5 warm", 1);                  /* keep active profile's quiet backup + AUTO across warm reboot */
                } else {
                    fc_stop(e, is_s5 ? "S5" : "Sx", 0);
                    fc_restore_original(e, is_s5 ? "S5" : "Sx");
                }
                if (is_s5) s5_quiesce(e);   /* v1.36.7 */
            }
        }
    }
    if (s->MinorFunction == IRP_MN_SET_POWER && s->Parameters.Power.Type == SystemPowerState &&
        s->Parameters.Power.State.SystemState == PowerSystemShutdown && e->mbox && e->bell &&
        KeGetCurrentIrql() == PASSIVE_LEVEL && !InterlockedExchange(&e->power_sent, 1)) {
        int reboot = s->Parameters.Power.ShutdownType == PowerActionShutdownReset;
        UCHAR warm = 0; ULONG wl = sizeof(warm);
        int force_gameos = (InterlockedCompareExchange(&e->reboot_gameos, 0, 0) != 0);
        if (reboot && !force_gameos && NT_SUCCESS(fw_var(L"PswWarmReentry", &warm, &wl)) && warm == 1) {   /* v1.16.0 */
            e->power_result = 0x57;            /* 'W': restart left to Windows -> firmware ResetSystem */
            PoStartNextPowerIrp(irp);
            IoSkipCurrentIrpStackLocation(irp);
            return PoCallDriver(e->lower, irp);
        }
        NTSTATUS st = forward_sync(e, irp);        /* let the bus finish first */
        /* deeper devnodes (USB storage behind xHCI) get their S5 IRP before this shallow one;
         * give anything still in flight a moment, then hand the console to the ICC power service */
        LARGE_INTEGER wait; wait.QuadPart = -10LL * 1000 * 1000;   /* 1 s */
        KeDelayExecutionThread(KernelMode, FALSE, &wait);
        icc_acquire(e);
        e->power_result = icc_power_robust(e, reboot);  /* on success the power is cut before we return */
        icc_release(e);
        PoStartNextPowerIrp(irp);
        irp->IoStatus.Status = st;
        IoCompleteRequest(irp, IO_NO_INCREMENT);
        return st;
    }
    PoStartNextPowerIrp(irp);
    IoSkipCurrentIrpStackLocation(irp);
    return PoCallDriver(e->lower, irp);
}

static NTSTATUS complete(PIRP irp, NTSTATUS st, ULONG_PTR info)
{
    irp->IoStatus.Status = st; irp->IoStatus.Information = info;
    IoCompleteRequest(irp, IO_NO_INCREMENT);
    return st;
}
static uint64_t umc_now_ns(void *ctx)
{
    UNREFERENCED_PARAMETER(ctx);
    uint64_t freq = (uint64_t)g_freq.QuadPart;
    if (!freq) return 0;
    uint64_t cnt = (uint64_t)KeQueryPerformanceCounter(NULL).QuadPart;
    uint64_t q = cnt / freq;
    uint64_t r = cnt % freq;
    return q * 1000000000ULL + (r * 1000000000ULL) / freq;
}

static void umc_read_clock(PS5PWR_UMC_CLOCK_OUT *o)
{
    uint32_t cpuid = (uint32_t)g_cpuid_sig;
    const struct ps5_umc_layout *l = ps5_umc_layout_for_cpuid(cpuid);
    RtlZeroMemory(o, sizeof(*o));
    o->size = sizeof(*o);
    o->cpuid = cpuid;
    if (!l) {
        o->supported = 0u;
        o->status = -1;
        return;
    }
    o->supported = 1u;

    PCI_SLOT_NUMBER slot; ULONG id = 0; slot.u.AsULONG = 0;
    ExAcquireFastMutex(&g_smn_lock);
    if (HalGetBusDataByOffset(PCIConfiguration, 0, slot.u.AsULONG, &id, 0, sizeof(id)) != sizeof(id) || (id & 0xffff) != 0x1022) {
        ExReleaseFastMutex(&g_smn_lock);
        o->status = -2;
        return;
    }
    struct ps5_umc_sample now; uint32_t ctl = 0; uint32_t khz = 0;
    int sr = ps5_umc_sample_clock(cpuid, smu_rd, umc_now_ns, NULL, &now, &ctl);
    o->ctl_raw = ctl;
    if (sr != 0) {
        ExReleaseFastMutex(&g_smn_lock);
        o->status = sr;
        return;
    }
    if (g_umc_last_valid && ps5_umc_clock_khz(&g_umc_last, &now, &khz) == 0) {
        g_umc_last = now;
        g_umc_last_khz = khz;
        ExReleaseFastMutex(&g_smn_lock);
        o->mclk_khz = khz;
        o->status = 0;
        return;
    }
    if (g_umc_last_valid && now.ns > g_umc_last.ns && (now.ns - g_umc_last.ns) < PS5_UMC_WINDOW_MIN_NS && g_umc_last_khz) {
        uint32_t cached = g_umc_last_khz;
        ExReleaseFastMutex(&g_smn_lock);
        o->mclk_khz = cached;
        o->status = 0;
        return;
    }
    g_umc_last = now;
    g_umc_last_valid = 1;
    ExReleaseFastMutex(&g_smn_lock);

    /* First sample (or >5 s since last): sleep ~55 ms outside the lock and take a second sample. */
    LARGE_INTEGER dly; dly.QuadPart = -550000LL;
    KeDelayExecutionThread(KernelMode, FALSE, &dly);

    ExAcquireFastMutex(&g_smn_lock);
    struct ps5_umc_sample s2;
    sr = ps5_umc_sample_clock(cpuid, smu_rd, umc_now_ns, NULL, &s2, &ctl);
    o->ctl_raw = ctl;
    if (sr == 0 && ps5_umc_clock_khz(&g_umc_last, &s2, &khz) == 0) {
        g_umc_last = s2;
        g_umc_last_khz = khz;
        o->mclk_khz = khz;
        o->status = 0;
    } else if (sr == 0) {
        g_umc_last = s2;
        o->status = -5;
    } else {
        o->status = sr;
    }
    ExReleaseFastMutex(&g_smn_lock);
}

static NTSTATUS dispatch_ctl(PDEVICE_OBJECT d, PIRP irp)
{
    PIO_STACK_LOCATION s = IoGetCurrentIrpStackLocation(irp);
    UNREFERENCED_PARAMETER(d);
    if (s->MajorFunction != IRP_MJ_DEVICE_CONTROL) return complete(irp, STATUS_SUCCESS, 0);   /* create/close */
    PEXT e = g_fdo_ext;
    ULONG code = s->Parameters.DeviceIoControl.IoControlCode;
    if (code == IOCTL_PS5PWR_STATUS) {
        if (s->Parameters.DeviceIoControl.OutputBufferLength < sizeof(PS5PWR_STATUS)) return complete(irp, STATUS_BUFFER_TOO_SMALL, 0);
        PS5PWR_STATUS *o = irp->AssociatedIrp.SystemBuffer;
        RtlZeroMemory(o, sizeof(*o));
        if (e) { o->led_result = e->led_result; o->s5_seen = e->s5_seen; o->shutdown_type = e->shutdown_type;
                 o->power_result = e->power_result; o->started = e->started;
                 o->sow = e->sow; o->sor = e->sor; o->mbox_lo = e->mbox_pa.LowPart; o->bell_lo = e->bell_pa.LowPart; o->drained = e->drained; }
        return complete(irp, STATUS_SUCCESS, sizeof(*o));
    }
    if (code == IOCTL_PS5PWR_POWER) {
        if (!e || !e->mbox || !e->bell) return complete(irp, STATUS_DEVICE_NOT_READY, 0);
        if (s->Parameters.DeviceIoControl.InputBufferLength < sizeof(ULONG)) return complete(irp, STATUS_INVALID_PARAMETER, 0);
        ULONG what = *(ULONG *)irp->AssociatedIrp.SystemBuffer;
        if (what > 1) return complete(irp, STATUS_INVALID_PARAMETER, 0);
        icc_acquire(e);
        fc_stop_locked(e, "IOCTL power", 0);           /* v1.36.5 (#94): never cut power/reboot to GameOS while EMC is in MANUAL */
        fc_restore_original_locked(e, "IOCTL power");
        btn_off_locked(e, "IOCTL power");              /* v1.10: F20 on the direct path as well */
        e->power_result = icc_power_robust(e, (int)what);
        icc_release(e);
        return complete(irp, e->power_result ? STATUS_IO_DEVICE_ERROR : STATUS_SUCCESS, 0);
    }
    if (code == IOCTL_PS5PWR_HOTPLUG) {
        if (s->Parameters.DeviceIoControl.OutputBufferLength < sizeof(PS5PWR_HOTPLUG)) return complete(irp, STATUS_BUFFER_TOO_SMALL, 0);
        PS5PWR_HOTPLUG *o = irp->AssociatedIrp.SystemBuffer;
        RtlZeroMemory(o, sizeof(*o));
        o->version = 1; o->size = sizeof(*o);
        if (e) {   /* diagnostic snapshot; only the log ring is copied under its lock */
            struct ps5_hp *hp = &e->hp; KIRQL irql;
            o->cfg_mode = e->hp_cfg; o->state = e->hp_state; o->mode_source = (ULONG)hp->source; o->mode_id = hp->mode_id;
            o->bridge_null = (ULONG)hp->bridge_null; o->pending = (ULONG)hp->pending;
            o->boot_edid_bytes = hp->boot_edid_bytes; o->last_edid_bytes = hp->pub_bytes; o->last_edid_same = (ULONG)hp->pub_same;
            o->icc_tolerated = ps5_icc_tolerated.count; o->icc_dropped = ps5_icc_dropped.count;
            o->last_result = (ULONG)hp->last_result; o->last_stage = hp->last_stage;
            RtlCopyMemory(o->counters, &hp->c, sizeof(hp->c));
            RtlCopyMemory(o->bridge, &hp->bridge, sizeof(hp->bridge));
            RtlCopyMemory(o->last_edid, hp->pub_edid, hp->pub_bytes < sizeof(o->last_edid) ? hp->pub_bytes : sizeof(o->last_edid));
            KeAcquireSpinLock(&e->log_lock, &irql);
            o->log_next = e->log_next;
            RtlCopyMemory(o->log, e->log, sizeof(o->log));
            KeReleaseSpinLock(&e->log_lock, irql);
        }
        return complete(irp, STATUS_SUCCESS, sizeof(*o));
    }
    if (code == IOCTL_PS5PWR_FAN_GET || code == IOCTL_PS5PWR_FAN_SET) {
        if (!e || !e->started || !e->mbox || !e->bell) return complete(irp, STATUS_DEVICE_NOT_READY, 0);
        if (s->Parameters.DeviceIoControl.OutputBufferLength < sizeof(PS5PWR_FAN_STATE))
            return complete(irp, STATUS_BUFFER_TOO_SMALL, 0);
        PS5PWR_FAN_STATE *o = irp->AssociatedIrp.SystemBuffer;
        ULONG target = 0;
        if (code == IOCTL_PS5PWR_FAN_SET) {
            if (s->Parameters.DeviceIoControl.InputBufferLength < sizeof(ULONG))
                return complete(irp, STATUS_INVALID_PARAMETER, 0);
            target = *(ULONG *)irp->AssociatedIrp.SystemBuffer;
            if (target < 50 || target > 100) return complete(irp, STATUS_INVALID_PARAMETER, 0);   /* v1.8.2: 50 = PS5 Linux quiet servo TARGETTEMP (50<<8) */
            if (e->fc_phase == FC_RUNNING) return complete(irp, STATUS_DEVICE_BUSY, 0);   /* v1.17: the fan curve drives the fan */
        }
        RtlZeroMemory(o, sizeof(*o));
        ULONG reply_bytes = 0;
        icc_acquire(e);
        NTSTATUS st = code == IOCTL_PS5PWR_FAN_SET ? fan_set_target(e, target, o->curset, &reply_bytes) : fan_read_curset(e, o->curset, &reply_bytes);
        icc_release(e);
        if (!NT_SUCCESS(st)) return complete(irp, st, 0);
        o->target_c = ps5pwr_fan_target_c(o->curset);
        o->reply_bytes = reply_bytes;
        return complete(irp, STATUS_SUCCESS, sizeof(*o));
    }
    if (code == IOCTL_PS5PWR_BUTTON) {
        if (!e) return complete(irp, STATUS_DEVICE_NOT_READY, 0);
        if (s->Parameters.DeviceIoControl.OutputBufferLength < sizeof(PS5PWR_BUTTON)) return complete(irp, STATUS_BUFFER_TOO_SMALL, 0);
        PS5PWR_BUTTON *o = irp->AssociatedIrp.SystemBuffer;
        RtlZeroMemory(o, sizeof(*o));
        o->version = 0x010a; o->cfg = e->btn_cfg; o->on = (ULONG)e->btn_on; o->sx = (ULONG)e->btn_sx;
        o->enable_result = e->btn_enable_result; o->off_result = e->btn_off_result; o->tries = e->btn_tries;
        o->notes = e->btn_notes; o->presses = e->btn_presses; o->longs = e->btn_long; o->drained = e->btn_drained;
        o->stale = e->btn_stale; o->offs = e->btn_offs; o->event_ok = e->btn_event != NULL; o->bugcheck_cb = (ULONG)e->btn_bug_reg;
        return complete(irp, STATUS_SUCCESS, sizeof(*o));
    }
    if (code == IOCTL_PS5PWR_FAN_STATUS) {
        static const UCHAR zones[5] = { 0, 1, 2, 3, 18 };
        if (!e || !e->started || !e->mbox || !e->bell) return complete(irp, STATUS_DEVICE_NOT_READY, 0);
        if (s->Parameters.DeviceIoControl.OutputBufferLength < sizeof(PS5PWR_FAN_STATUS))
            return complete(irp, STATUS_BUFFER_TOO_SMALL, 0);
        PS5PWR_FAN_STATUS *o = irp->AssociatedIrp.SystemBuffer;
        UCHAR req[4], rep[32];
        unsigned bytes = 0;
        RtlZeroMemory(o, sizeof(*o));
        icc_acquire(e);
        if (!icc_query_robust_ms(e, 0x0a, 0x01, NULL, 0, rep, sizeof(rep), &bytes, 12000) && bytes >= 4) {
            ULONG d = (ULONG)rep[2] | ((ULONG)rep[3] << 8);
            if (d <= 1024) { o->duty = d; o->valid |= 1; }
        }
        for (unsigned i = 0; i < 5; i++) {
            RtlZeroMemory(req, sizeof(req)); req[0] = zones[i]; bytes = 0;
            if (!icc_query_robust_ms(e, 0x0b, 0x01, req, sizeof(req), rep, sizeof(rep), &bytes, 12000) && bytes >= 4) {
                LONG raw = (LONG)(SHORT)((USHORT)rep[2] | ((USHORT)rep[3] << 8));
                if (raw >= 0 && raw < 125 * 256) { o->zone_milli[i] = (raw * 1000 + 128) / 256; o->valid |= 2u << i; }
            }
        }
        icc_release(e);
        return complete(irp, o->valid ? STATUS_SUCCESS : STATUS_DEVICE_DATA_ERROR, o->valid ? sizeof(*o) : 0);
    }
    if (code == IOCTL_PS5PWR_TCTL) {
        if (!e || !e->started) return complete(irp, STATUS_DEVICE_NOT_READY, 0);
        if (s->Parameters.DeviceIoControl.OutputBufferLength < sizeof(PS5PWR_TCTL))
            return complete(irp, STATUS_BUFFER_TOO_SMALL, 0);
        PS5PWR_TCTL *o = irp->AssociatedIrp.SystemBuffer;
        RtlZeroMemory(o, sizeof(*o));
        NTSTATUS st = tctl_read(o);
        return complete(irp, st, NT_SUCCESS(st) ? sizeof(*o) : 0);
    }
    if (code == IOCTL_PS5PWR_HP_PICK) {   /* v1.13: last pick (seq 0 = none yet) */
        if (!e) return complete(irp, STATUS_DEVICE_NOT_READY, 0);
        if (s->Parameters.DeviceIoControl.OutputBufferLength < sizeof(struct ps5_hp_pick)) return complete(irp, STATUS_BUFFER_TOO_SMALL, 0);
        icc_acquire(e);
        RtlCopyMemory(irp->AssociatedIrp.SystemBuffer, &e->hp.pick, sizeof(struct ps5_hp_pick));
        icc_release(e);
        return complete(irp, STATUS_SUCCESS, sizeof(struct ps5_hp_pick));
    }
    if (code == IOCTL_PS5PWR_BRIDGE_READ) {   /* v1.18.3: read bridge registers (FLAVA3) for diagnostics, nothing written */
        struct ps5_icc_io io; USHORT reg, cnt; LONG r; UCHAR *b = irp->AssociatedIrp.SystemBuffer;
        if (!e || !e->started || !e->mbox || e->hp_state != HP_ARMED || e->hp_stop) return complete(irp, STATUS_DEVICE_NOT_READY, 0);
        if (s->Parameters.DeviceIoControl.InputBufferLength < 4 || s->Parameters.DeviceIoControl.OutputBufferLength < 20) return complete(irp, STATUS_BUFFER_TOO_SMALL, 0);
        if (KeGetCurrentIrql() != PASSIVE_LEVEL) return complete(irp, STATUS_INVALID_DEVICE_STATE, 0);
        reg = ((USHORT *)b)[0]; cnt = ((USHORT *)b)[1];
        if (cnt < 1 || cnt > 16) return complete(irp, STATUS_INVALID_PARAMETER, 0);
        RtlZeroMemory(b, 20);
        KeWaitForSingleObject(&e->hp_seq, Executive, KernelMode, FALSE, NULL);
        icc_io(e, &io, 2000); io.relax = icc_relax_yield;
        r = ps5_hdmi_register_read(&io, reg, cnt, b + 4, ps5_hp_note, &e->hp);
        KeSetEvent(&e->hp_seq, IO_NO_INCREMENT, FALSE);
        *(LONG *)b = r;
        return complete(irp, STATUS_SUCCESS, 20);
    }
    if (code == IOCTL_PS5PWR_HP_VERDICT) {   /* v1.31: did the sink take the last program? (read only, no ICC) */
        PS5PWR_HP_VERDICT *o;
        if (!e || !e->started || e->hp_state != HP_ARMED) return complete(irp, STATUS_DEVICE_NOT_READY, 0);
        if (s->Parameters.DeviceIoControl.OutputBufferLength < sizeof(PS5PWR_HP_VERDICT)) return complete(irp, STATUS_BUFFER_TOO_SMALL, 0);
        o = irp->AssociatedIrp.SystemBuffer;
        RtlZeroMemory(o, sizeof(*o));
        o->size = sizeof(*o); o->version = 1u | ((ULONG)e->hp.frl_rate << 8);
        o->prog_seq = e->hp.prog_seq; o->prog_echoes = e->hp.prog_echoes; o->held = (ULONG)e->hp.held; o->mode_id = e->hp.mode_id;
        return complete(irp, STATUS_SUCCESS, sizeof(*o));
    }
    if (code == IOCTL_PS5PWR_HP_PROGRAM) {   /* v1.13: program the bridge for a mode id; needs armed hotplug (converter config) */
        PS5PWR_HP_PROGRAM_OUT *o; struct ps5_icc_io io; unsigned st[PS5_HP_MAX_STAGES], n = 0; int res[PS5_HP_MAX_STAGES], r; ULONG id;
        LARGE_INTEGER seq_to; BOOLEAN allow_shutdown_downshift;
        if (!e || !e->started || !e->mbox || e->hp_state != HP_ARMED) return complete(irp, STATUS_DEVICE_NOT_READY, 0);
        if (s->Parameters.DeviceIoControl.InputBufferLength < sizeof(ULONG) ||
            s->Parameters.DeviceIoControl.OutputBufferLength < sizeof(PS5PWR_HP_PROGRAM_OUT)) return complete(irp, STATUS_BUFFER_TOO_SMALL, 0);
        if (KeGetCurrentIrql() != PASSIVE_LEVEL) return complete(irp, STATUS_INVALID_DEVICE_STATE, 0);
        id = *(ULONG *)irp->AssociatedIrp.SystemBuffer;
        /* v1.36.47: allow bc250kmd PowerAdapterDown to downshift VERDE >340 MHz -> mode 0 (1080p60) after IRP_MJ_SHUTDOWN
         * has already set hp_stop (hp_thread is stopped). On warm reboot (PswWarmReentry==1), dispatch_power sets
         * power_sent=1 and power_result='W' (0x57) while leaving power/ICC alive until ResetSystem runs. */
        allow_shutdown_downshift = (e->hp_stop && (!e->power_sent || e->power_result == 0x57) &&
                                    e->hp.cfg.converter == PS5_HP_CONVERTER_VERDE &&
                                    id == PS5_MODE_1080P60);
        if (e->hp_stop && !allow_shutdown_downshift) return complete(irp, STATUS_DEVICE_NOT_READY, 0);
        o = irp->AssociatedIrp.SystemBuffer;
        seq_to.QuadPart = -10LL * 1000 * 1000 * 5;
        if (KeWaitForSingleObject(&e->hp_seq, Executive, KernelMode, FALSE,
                                  allow_shutdown_downshift ? &seq_to : NULL) != STATUS_SUCCESS)
            return complete(irp, STATUS_DEVICE_BUSY, 0);
        icc_io(e, &io, allow_shutdown_downshift ? 5000 : 12000); io.relax = icc_relax_yield;
        r = ps5_hp_program_mode(&e->hp, &io, &g_hp_packet, id, hp_gate, e, st, res, &n);
        ps5_hp_program_done(&e->hp, r, now_ms());   /* v1.30: a bridge start opens the echo window */
        KeSetEvent(&e->hp_seq, IO_NO_INCREMENT, FALSE);
        RtlZeroMemory(o, sizeof(*o));
        o->result = r; o->count = n; o->last_stage = r ? e->hp.last_stage : 0; o->mode_id = id;
        for (unsigned i = 0; i < n && i < PS5_HP_MAX_STAGES; i++) { o->stages[i] = st[i]; o->results[i] = res[i]; }
        log_event(e->self, 0x13, r, (LONG)id);
        return complete(irp, STATUS_SUCCESS, sizeof(*o));
    }
    if (code == IOCTL_PS5PWR_HP_PROGRAM_TIMING) {   /* v1.28: program the bridge for any timing (generic modes) */
        PS5PWR_HP_PROGRAM_OUT *o; PS5PWR_HP_TIMING_IN in; struct ps5_timing tm; struct ps5_icc_io io;
        unsigned st[PS5_HP_MAX_STAGES], n = 0; int res[PS5_HP_MAX_STAGES], r;
        if (!e || !e->started || !e->mbox || e->hp_state != HP_ARMED || e->hp_stop) return complete(irp, STATUS_DEVICE_NOT_READY, 0);
        if (s->Parameters.DeviceIoControl.InputBufferLength < sizeof(in) ||
            s->Parameters.DeviceIoControl.OutputBufferLength < sizeof(PS5PWR_HP_PROGRAM_OUT)) return complete(irp, STATUS_BUFFER_TOO_SMALL, 0);
        if (KeGetCurrentIrql() != PASSIVE_LEVEL) return complete(irp, STATUS_INVALID_DEVICE_STATE, 0);
        RtlCopyMemory(&in, irp->AssociatedIrp.SystemBuffer, sizeof(in));
        if (in.size != sizeof(in) || in.hpos > 1 || in.vpos > 1) return complete(irp, STATUS_INVALID_PARAMETER, 0);
        tm.clock_khz = in.clock_khz; tm.h = in.h; tm.hs = in.hs; tm.he = in.he; tm.ht = in.ht;
        tm.v = in.v; tm.vs = in.vs; tm.ve = in.ve; tm.vt = in.vt; tm.hpos = in.hpos; tm.vpos = in.vpos;
        o = irp->AssociatedIrp.SystemBuffer;
        KeWaitForSingleObject(&e->hp_seq, Executive, KernelMode, FALSE, NULL);
        icc_io(e, &io, 12000); io.relax = icc_relax_yield;
        r = ps5_hp_program_timing(&e->hp, &io, &g_hp_packet, &tm, hp_gate, e, st, res, &n);
        ps5_hp_program_done(&e->hp, r, now_ms());   /* v1.30 */
        KeSetEvent(&e->hp_seq, IO_NO_INCREMENT, FALSE);
        RtlZeroMemory(o, sizeof(*o));
        o->result = r; o->count = n; o->last_stage = r ? e->hp.last_stage : 0; o->mode_id = 0xffffffffu;
        for (unsigned i = 0; i < n && i < PS5_HP_MAX_STAGES; i++) { o->stages[i] = st[i]; o->results[i] = res[i]; }
        log_event(e->self, 0x13, r, (LONG)tm.clock_khz);
        return complete(irp, STATUS_SUCCESS, sizeof(*o));
    }
    if (code == IOCTL_PS5PWR_HP_AUDIO_REFRESH) {   /* v1.36.24: re-send FLAVA3/VERDE stages 12+13 after DCN DP audio restart */
        struct ps5_icc_io io; int r; LONG *o;
        if (!e || !e->started || !e->mbox || e->hp_state != HP_ARMED || e->hp_stop) return complete(irp, STATUS_DEVICE_NOT_READY, 0);
        if (s->Parameters.DeviceIoControl.OutputBufferLength < sizeof(LONG)) return complete(irp, STATUS_BUFFER_TOO_SMALL, 0);
        if (KeGetCurrentIrql() != PASSIVE_LEVEL) return complete(irp, STATUS_INVALID_DEVICE_STATE, 0);
        KeWaitForSingleObject(&e->hp_seq, Executive, KernelMode, FALSE, NULL);
        icc_io(e, &io, 12000); io.relax = icc_relax_yield;
        r = ps5_hp_audio_refresh(&e->hp, &io, &g_hp_packet, hp_gate, e);
        KeSetEvent(&e->hp_seq, IO_NO_INCREMENT, FALSE);
        if (r == 0) {
            icc_acquire(e);
            ps5_hp_schedule_audio_refresh(&e->hp, now_ms(), 600u);   /* v1.36.24: post-SCDC-lock follow-up refresh */
            icc_release(e);
        }
        o = (LONG *)irp->AssociatedIrp.SystemBuffer;
        *o = r;
        log_event(e->self, 0x14, r, 0);
        return complete(irp, STATUS_SUCCESS, sizeof(LONG));
    }
    if (code == IOCTL_PS5PWR_VERSION) {   /* v1.12.1: the LOADED driver's version, also before the device started */
        if (s->Parameters.DeviceIoControl.OutputBufferLength < sizeof(PS5PWR_VERSION_OUT)) return complete(irp, STATUS_BUFFER_TOO_SMALL, 0);
        PS5PWR_VERSION_OUT *o = irp->AssociatedIrp.SystemBuffer;
        o->size = sizeof(*o); o->major = PS5PWR_VER_MAJOR; o->minor = PS5PWR_VER_MINOR; o->patch = PS5PWR_VER_PATCH; o->caps = PS5PWR_CAPS;
        return complete(irp, STATUS_SUCCESS, sizeof(*o));
    }
    if (code == IOCTL_PS5PWR_GFXCLK) {
        if (!e || !e->started) return complete(irp, STATUS_DEVICE_NOT_READY, 0);
        if (s->Parameters.DeviceIoControl.InputBufferLength < sizeof(PS5PWR_GFXCLK_IN) ||
            s->Parameters.DeviceIoControl.OutputBufferLength < sizeof(PS5PWR_GFXCLK_OUT))
            return complete(irp, STATUS_BUFFER_TOO_SMALL, 0);
        PS5PWR_GFXCLK_IN in = *(PS5PWR_GFXCLK_IN *)irp->AssociatedIrp.SystemBuffer;
        PS5PWR_GFXCLK_OUT2 *o = irp->AssociatedIrp.SystemBuffer;
        BOOLEAN big = s->Parameters.DeviceIoControl.OutputBufferLength >= sizeof(PS5PWR_GFXCLK_OUT2);
        RtlZeroMemory(o, big ? sizeof(PS5PWR_GFXCLK_OUT2) : sizeof(PS5PWR_GFXCLK_OUT));
        NTSTATUS st = gfxclk_call(&in, &o->b, big ? &o->query_mhz : NULL, big ? &o->freq_mhz : NULL);
        return complete(irp, st, NT_SUCCESS(st) ? (big ? sizeof(PS5PWR_GFXCLK_OUT2) : sizeof(PS5PWR_GFXCLK_OUT)) : 0);
    }
    if (code == IOCTL_PS5PWR_GPU_FW) {   /* v1.27.0: the GPU driver, kernel to kernel, PASSIVE, after its start */
        if (s->Parameters.DeviceIoControl.InputBufferLength < sizeof(PS5PWR_GPU_FW_IN) ||
            s->Parameters.DeviceIoControl.OutputBufferLength < sizeof(PS5PWR_GPU_FW_OUT))
            return complete(irp, STATUS_BUFFER_TOO_SMALL, 0);
        PS5PWR_GPU_FW_IN in = *(PS5PWR_GPU_FW_IN *)irp->AssociatedIrp.SystemBuffer;
        PS5PWR_GPU_FW_OUT *o = irp->AssociatedIrp.SystemBuffer;
        ULONG viola = in.viola_fw ? 1u : 0u, gpu = in.gpu_id;
        RtlZeroMemory(o, sizeof(*o));
        if (in.size != sizeof(PS5PWR_GPU_FW_IN)) return complete(irp, STATUS_INVALID_PARAMETER, 0);
        if (!g_is_viola) {
            o->state = 0;                                     /* Fat/Slim: the SMU stays as it is */
        } else {
            uint32_t b = 0, a = 0, smu_ver = 0;
            int wake_rc = 0, wake_ran = 0;
            ExAcquireFastMutex(&g_smn_lock);
            if (viola) {
                ps5_smu_set_blocked(0);
                if (!g_smu.poisoned || g_viola_unpoison_tries < 3) {
                    if (g_smu.poisoned) {
                        g_smu.poisoned = 0;
                        g_viola_unpoison_tries++;
                    }
                    wake_rc = ps5_smu_wake_if_zero(&g_smu_ops, &g_smu, &smu_ver);
                    wake_ran = 1;
                    if (wake_rc == 0) o->result = ps5_smu_viola_enable_wgps(&g_smu_ops, &g_smu, &b, &a);
                    else o->result = wake_rc;
                } else {
                    wake_rc = -2;
                    o->result = -2;
                }
                o->state = 1;
                if (o->result == 0) {
                    InterlockedExchange(&g_viola_fw_ready, 1);
                    g_br_dead = 0;
                    g_br_errs = 0;
                }
            } else {
                InterlockedExchange(&g_viola_fw_ready, 0);
                ps5_smu_set_blocked(1);
                o->result = -7;
                o->state = 2;
            }
            ExReleaseFastMutex(&g_smn_lock);
            o->before = b; o->after = a;
            if (g_fdo_ext) ps5_hp_log(g_fdo_ext, "viola: %04lx fw=%lu %s wgp=%u->%u rc=%ld wake=%d ver=%08lx", gpu, viola,
                                      viola ? "WGPs enabled" : "SMU blocked", b, a, o->result, wake_rc, (unsigned long)smu_ver);
            if (wake_ran) {
                ULONG w = (ULONG)(LONG)wake_rc, sv = (ULONG)smu_ver;
                reg_set(L"ViolaSmuWakeRc", REG_DWORD, &w, sizeof(w));
                reg_set(L"ViolaSmuVer", REG_DWORD, &sv, sizeof(sv));
            }
        }
        reg_set(L"ViolaFirmware", REG_DWORD, &viola, sizeof(viola));
        reg_set(L"ViolaState", REG_DWORD, &o->state, sizeof(o->state));
        reg_set(L"ViolaWgpBefore", REG_DWORD, &o->before, sizeof(o->before));
        reg_set(L"ViolaWgpAfter", REG_DWORD, &o->after, sizeof(o->after));
        reg_set(L"ViolaWgpResult", REG_DWORD, &o->result, sizeof(o->result));
        return complete(irp, STATUS_SUCCESS, sizeof(*o));
    }
    if (code == IOCTL_PS5PWR_REBOOT_GAMEOS) {   /* v1.36.51: force cold ICC reboot to GameOS on next Windows restart */
        if (!e || !e->started) return complete(irp, STATUS_DEVICE_NOT_READY, 0);
        if (s->Parameters.DeviceIoControl.InputBufferLength < sizeof(ULONG))
            return complete(irp, STATUS_INVALID_PARAMETER, 0);
        ULONG enable = *(ULONG *)irp->AssociatedIrp.SystemBuffer;
        if (enable > 1u) return complete(irp, STATUS_INVALID_PARAMETER, 0);
        (void)InterlockedExchange(&e->reboot_gameos, enable ? 1 : 0);
        if (s->Parameters.DeviceIoControl.OutputBufferLength >= sizeof(ULONG)) {
            *(ULONG *)irp->AssociatedIrp.SystemBuffer = enable;
            return complete(irp, STATUS_SUCCESS, sizeof(ULONG));
        }
        return complete(irp, STATUS_SUCCESS, 0);
    }
    if (code == IOCTL_PS5PWR_UMC_CLOCK) {   /* v1.36.48: read-only UMC GDDR6 memory clock */
        if (!e || !e->started) return complete(irp, STATUS_DEVICE_NOT_READY, 0);
        if (s->Parameters.DeviceIoControl.OutputBufferLength < sizeof(PS5PWR_UMC_CLOCK_OUT))
            return complete(irp, STATUS_BUFFER_TOO_SMALL, 0);
        if (KeGetCurrentIrql() != PASSIVE_LEVEL) return complete(irp, STATUS_INVALID_DEVICE_STATE, 0);
        PS5PWR_UMC_CLOCK_OUT *o = irp->AssociatedIrp.SystemBuffer;
        umc_read_clock(o);
        return complete(irp, STATUS_SUCCESS, sizeof(*o));
    }
    if (code == IOCTL_PS5PWR_RTC_READ) {   /* v1.36.0: read-only PS5 hardware RTC */
        if (!e || !e->started) return complete(irp, STATUS_DEVICE_NOT_READY, 0);
        if (s->Parameters.DeviceIoControl.OutputBufferLength < sizeof(PS5PWR_RTC_OUT)) return complete(irp, STATUS_BUFFER_TOO_SMALL, 0);
        PS5PWR_RTC_OUT *o = irp->AssociatedIrp.SystemBuffer;
        RtlZeroMemory(o, sizeof(*o));
        o->size = sizeof(*o);
        uint32_t cnt = 0, st_reg = 0; int64_t utc = 0;
        if (e->rtc_valid && rtc_read_counter_hw(e, &cnt, &st_reg) == 0 && ps5_rtc_compute_utc(cnt, e->rtc_correction, &utc) == 0) {
            o->valid = 1u; o->raw_counter = cnt; o->status = st_reg;
            o->correction = e->rtc_correction; o->utc_epoch = utc;
        } else {
            o->valid = 0u; o->status = st_reg;
        }
        return complete(irp, STATUS_SUCCESS, sizeof(*o));
    }
    if (code == IOCTL_PS5PWR_CORE_PSTATE) {   /* v1.36.0: live per-core MP1 P-state query (0x0C) */
        if (!e || !e->started) return complete(irp, STATUS_DEVICE_NOT_READY, 0);
        if (s->Parameters.DeviceIoControl.OutputBufferLength < sizeof(PS5PWR_CORE_PSTATE_OUT)) return complete(irp, STATUS_BUFFER_TOO_SMALL, 0);
        PS5PWR_CORE_PSTATE_OUT *o = irp->AssociatedIrp.SystemBuffer;
        RtlZeroMemory(o, sizeof(*o));
        o->size = sizeof(*o);
        o->active = (g_br_cpupstate_hw && g_br_cpupstate_cfg && !g_br_cpupstate_dead) ? 1u : 0u;
        o->hw_supported = g_br_cpupstate_hw;
        o->mask_sent = br_pack_core_mask();
        o->updates = g_br_cpupstate_updates;
        PCI_SLOT_NUMBER slot; ULONG id = 0; slot.u.AsULONG = 0;
        ExAcquireFastMutex(&g_smn_lock);
        if (!ps5_smu_blocked() && !g_smu.poisoned &&
            HalGetBusDataByOffset(PCIConfiguration, 0, slot.u.AsULONG, &id, 0, sizeof(id)) == sizeof(id) && (id & 0xffff) == 0x1022) {
            for (uint8_t c = 0; c < PS5_CPU_CORES; c++) {
                uint32_t resp = 0, val = 0;
                o->results[c] = ps5_smu_query_core_pstate(&g_smu_ops, &g_smu, c, &resp, &val);
                o->queried[c] = val;
            }
        } else {
            for (uint8_t c = 0; c < PS5_CPU_CORES; c++) o->results[c] = -7;
        }
        ExReleaseFastMutex(&g_smn_lock);
        return complete(irp, STATUS_SUCCESS, sizeof(*o));
    }
    if (code == IOCTL_PS5PWR_USBC_STATUS) {   /* v1.36.25: USB-C DP policy & connection state */
        if (!e || !e->started) return complete(irp, STATUS_DEVICE_NOT_READY, 0);
        if (s->Parameters.DeviceIoControl.OutputBufferLength < sizeof(PS5PWR_USBC_STATUS))
            return complete(irp, STATUS_BUFFER_TOO_SMALL, 0);
        if (!e->hp_stop && !e->btn_sx && !e->s5_quiet && e->mbox && e->usbc.enabled &&
            now_ms() - e->usbc_last_poll_ms >= 500ULL) {
            (void)usbc_run_op(e, 3u);
        }
        PS5PWR_USBC_STATUS *o = irp->AssociatedIrp.SystemBuffer;
        usbc_fill_status(e, o);
        return complete(irp, STATUS_SUCCESS, sizeof(*o));
    }
    if (code == IOCTL_PS5PWR_USBC_CONTROL) {  /* v1.36.25: op 1=apply, 2=reconnect, 3=refresh */
        if (!e || !e->started) return complete(irp, STATUS_DEVICE_NOT_READY, 0);
        if (s->Parameters.DeviceIoControl.InputBufferLength < sizeof(PS5PWR_USBC_CONTROL_IN) ||
            s->Parameters.DeviceIoControl.OutputBufferLength < sizeof(PS5PWR_USBC_CONTROL_OUT))
            return complete(irp, STATUS_BUFFER_TOO_SMALL, 0);
        if (KeGetCurrentIrql() != PASSIVE_LEVEL) return complete(irp, STATUS_INVALID_DEVICE_STATE, 0);
        ULONG op = ((const PS5PWR_USBC_CONTROL_IN *)irp->AssociatedIrp.SystemBuffer)->op;
        if (op < 1u || op > 3u) return complete(irp, STATUS_INVALID_PARAMETER, 0);
        if (e->hp_stop || e->btn_sx || e->s5_quiet || !e->mbox) return complete(irp, STATUS_DEVICE_NOT_READY, 0);
        InterlockedExchange(&e->usbc_inited, 1);
        if (op == 1u || op == 2u) {
            e->usbc_empty_attempts = 0u;
            e->usbc_mode_bad_streak = 0u;
        }
        int r = usbc_run_op(e, op);
        PS5PWR_USBC_CONTROL_OUT *o = irp->AssociatedIrp.SystemBuffer;
        RtlZeroMemory(o, sizeof(*o));
        o->size = sizeof(*o);
        o->op = op;
        o->result = r;
        usbc_fill_status(e, &o->status);
        return complete(irp, STATUS_SUCCESS, sizeof(*o));
    }
    if (code == IOCTL_PS5PWR_BUZZER) {   /* v1.36.0 (ps5-linux drivers/ps5/buzzer.c): ICC indicator 0x09/0x00 */
        if (!e || !e->started) return complete(irp, STATUS_DEVICE_NOT_READY, 0);
        if (s->Parameters.DeviceIoControl.InputBufferLength < sizeof(PS5PWR_BUZZER_IN) ||
            s->Parameters.DeviceIoControl.OutputBufferLength < sizeof(PS5PWR_BUZZER_OUT))
            return complete(irp, STATUS_BUFFER_TOO_SMALL, 0);
        ULONG level = ((const PS5PWR_BUZZER_IN *)irp->AssociatedIrp.SystemBuffer)->level;
        if (level > 3u) return complete(irp, STATUS_INVALID_PARAMETER, 0);
        if (e->hp_stop || e->btn_sx || !e->mbox) return complete(irp, STATUS_DEVICE_NOT_READY, 0);
        UCHAR payload[4] = { (UCHAR)level, 0, 0, 0 }, rep[32] = { 0 };
        unsigned repn = 0; LONG r = -1;
        icc_acquire(e);
        if (!e->hp_stop && !e->btn_sx && e->mbox)
            r = icc_query_robust(e, 0x09, 0x00, payload, sizeof(payload), rep, sizeof(rep), &repn);
        icc_release(e);
        PS5PWR_BUZZER_OUT *o = irp->AssociatedIrp.SystemBuffer;
        o->status = r;
        return complete(irp, r == 0 ? STATUS_SUCCESS : icc_query_status(r), sizeof(*o));
    }
    if (code == IOCTL_PS5PWR_BAPM) {
        if (!e || !e->started) return complete(irp, STATUS_DEVICE_NOT_READY, 0);
        if (s->Parameters.DeviceIoControl.InputBufferLength < sizeof(PS5PWR_BAPM_IN) ||
            s->Parameters.DeviceIoControl.OutputBufferLength < sizeof(PS5PWR_BAPM_OUT))
            return complete(irp, STATUS_BUFFER_TOO_SMALL, 0);
        PS5PWR_BAPM_IN2 in = { 0, 100u };
        RtlCopyMemory(&in, irp->AssociatedIrp.SystemBuffer, s->Parameters.DeviceIoControl.InputBufferLength >= sizeof(in) ? sizeof(in) : sizeof(PS5PWR_BAPM_IN));
        PS5PWR_BAPM_OUT *o = irp->AssociatedIrp.SystemBuffer;
        RtlZeroMemory(o, sizeof(*o));
        NTSTATUS st = bapm_call(&in, o);
        InterlockedExchange(&g_br_open, 0); g_br_cur_p3 = g_br_cur_p2 = 0; br_cores_invalidate();   /* v1.22.1/v1.36.0: BAPM prepare sends UniversalModeExit */
        return complete(irp, st, NT_SUCCESS(st) ? sizeof(*o) : 0);
    }
    return complete(irp, STATUS_INVALID_DEVICE_REQUEST, 0);
}

static NTSTATUS dispatch_shutdown(PDEVICE_OBJECT d, PIRP irp)
{
    if (d != g_ctl) {
        PEXT e = d->DeviceExtension;
        if (e && e->started && KeGetCurrentIrql() == PASSIVE_LEVEL) {
            InterlockedExchange(&e->btn_sx, 1);
            InterlockedExchange(&e->led_stop, 1);
            InterlockedExchange(&e->hp_stop, 1);
            KeSetEvent(&e->hp_wake, IO_NO_INCREMENT, FALSE);
            btn_off(e, "IRP_MJ_SHUTDOWN");             /* v1.36.6: turn off + drain button ICC notifications early so queued presses never stall restart */
            {
                UCHAR warm = 0; ULONG wl = sizeof(warm);
                int force_gameos = (InterlockedCompareExchange(&e->reboot_gameos, 0, 0) != 0);
                int is_warm = !force_gameos && NT_SUCCESS(fw_var(L"PswWarmReentry", &warm, &wl)) && warm == 1;
                fc_stop(e, "IRP_MJ_SHUTDOWN", is_warm ? 1 : 0);
            }
            oc_safe_reset("IRP_MJ_SHUTDOWN");          /* v1.36.13: finish SMU cleanup before bc250kmd enters D3 and halts RLC */
            s5_quiesce(e);
        }
    }
    return complete(irp, STATUS_SUCCESS, 0);
}

static NTSTATUS dispatch_pass(PDEVICE_OBJECT d, PIRP irp)
{
    if (d == g_ctl) return dispatch_ctl(d, irp);
    PEXT e = d->DeviceExtension;
    IoSkipCurrentIrpStackLocation(irp);
    return IoCallDriver(e->lower, irp);
}

static NTSTATUS add_device(PDRIVER_OBJECT drv, PDEVICE_OBJECT pdo)
{
    PDEVICE_OBJECT d;
    NTSTATUS st = IoCreateDevice(drv, sizeof(EXT), NULL, FILE_DEVICE_UNKNOWN, FILE_DEVICE_SECURE_OPEN, FALSE, &d);
    if (!NT_SUCCESS(st)) return st;
    PEXT e = d->DeviceExtension;
    RtlZeroMemory(e, sizeof(*e));
    e->fc_backup_target = 80u; e->fc_backup_min = 10u;
    ExInitializeFastMutex(&e->icc_lock);
    e->self = d; e->hp.log_ctx = e;                 /* v1.4 */
    e->hp.extra_note = btn_note; e->hp.extra_ctx = e;   /* v1.10 power button tap */
    KeInitializeCallbackRecord(&e->btn_bug);
    KeInitializeEvent(&e->hp_wake, SynchronizationEvent, FALSE);
    KeInitializeEvent(&e->hp_seq, SynchronizationEvent, TRUE);   /* v1.13: free */
    KeInitializeSpinLock(&e->log_lock);
    e->lower = IoAttachDeviceToDeviceStack(d, pdo);
    if (!e->lower) { IoDeleteDevice(d); return STATUS_NO_SUCH_DEVICE; }
    d->Flags |= DO_POWER_PAGABLE;                  /* S5 IRP at PASSIVE_LEVEL */
    d->Flags &= ~DO_DEVICE_INITIALIZING;
    return STATUS_SUCCESS;
}

static UNICODE_STRING g_link = RTL_CONSTANT_STRING(L"\\DosDevices\\Ps5Pwr");
static VOID unload(PDRIVER_OBJECT drv)
{
    UNREFERENCED_PARAMETER(drv);
    oc_safe_reset("unload");                           /* v1.14.0 */
    if (InterlockedExchange(&g_oc_bug_reg, 0)) KeDeregisterBugCheckCallback(&g_oc_bug);
    if (g_ctl) { IoDeleteSymbolicLink(&g_link); IoDeleteDevice(g_ctl); g_ctl = NULL; }
}

NTSTATUS DriverEntry(PDRIVER_OBJECT drv, PUNICODE_STRING reg)
{
    if (!g_reloc_anchor) return STATUS_UNSUCCESSFUL;
    {   /* v1.20.1: detect PS5 Pro (Viola, CPUID Family 0x17 Model 0x4D) for 2350 MHz ceiling, BAPM Set 3 & 60-CU WGP enable */
        extern void __cpuid(int *, int);
        int regs[4] = { 0 };
        __cpuid(regs, 1);
        unsigned fam = ((unsigned)regs[0] >> 8) & 0xFu;
        if (fam == 0xFu) fam += ((unsigned)regs[0] >> 20) & 0xFFu;
        unsigned model = (((unsigned)regs[0] >> 4) & 0xFu) | ((((unsigned)regs[0] >> 16) & 0xFu) << 4);
        InterlockedExchange(&g_cpuid_sig, (LONG)((uint32_t)regs[0] & 0x0FFFFFF0u));
        if (fam == 0x17u && model == 0x4Du) { ps5_smu_set_viola(1); InterlockedExchange(&g_is_viola, 1); }
    }
    ExInitializeFastMutex(&g_smn_lock);
    RtlInitEmptyUnicodeString(&g_params, g_params_buf, sizeof(g_params_buf));   /* v1.4 HotplugMode etc. */
    if (!reg || !NT_SUCCESS(RtlAppendUnicodeStringToString(&g_params, reg)) ||
        !NT_SUCCESS(RtlAppendUnicodeToString(&g_params, L"\\Parameters"))) g_params.Length = 0;
    KeQueryPerformanceCounter(&g_freq);
    for (int i = 0; i <= IRP_MJ_MAXIMUM_FUNCTION; i++) drv->MajorFunction[i] = dispatch_pass;
    drv->MajorFunction[IRP_MJ_PNP] = dispatch_pnp;
    drv->MajorFunction[IRP_MJ_POWER] = dispatch_power;
    drv->MajorFunction[IRP_MJ_SHUTDOWN] = dispatch_shutdown;
    drv->DriverExtension->AddDevice = add_device;
    drv->DriverUnload = unload;
    {   /* v1.1 control device, admins + SYSTEM only */
        UNICODE_STRING name = RTL_CONSTANT_STRING(L"\\Device\\Ps5Pwr");
        static const GUID cls = { 0x5a4c2f31, 0x8d6b, 0x4a1b, { 0x9e, 0x31, 0x50, 0x53, 0x35, 0x50, 0x57, 0x52 } };
        if (NT_SUCCESS(IoCreateDeviceSecure(drv, 0, &name, FILE_DEVICE_UNKNOWN, FILE_DEVICE_SECURE_OPEN, FALSE,
                                            &SDDL_DEVOBJ_SYS_ALL_ADM_ALL, &cls, &g_ctl))) {
            if (!NT_SUCCESS(IoCreateSymbolicLink(&g_link, &name))) { IoDeleteDevice(g_ctl); g_ctl = NULL; }
            else g_ctl->Flags &= ~DO_DEVICE_INITIALIZING;
        }
    }
    return STATUS_SUCCESS;
}
