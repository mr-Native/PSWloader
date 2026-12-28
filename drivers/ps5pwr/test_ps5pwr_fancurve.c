/* SPDX-License-Identifier: GPL-2.0-only */
/* Host tests for ps5pwr-fancurve.c v1.34.0 (smooth non-oscillating PS5 fan curves & hysteresis). */
#include <stdio.h>
#include <string.h>
#include "ps5pwr-fancurve.h"
#include "ps5-autoservo.h"
static int fails;
#define CHECK(c) do { if (!(c)) { printf("FAIL %s:%d %s\n", __FILE__, __LINE__, #c); fails++; } } while (0)
static int same(const uint8_t *a, const uint8_t *b) { return a && b && !memcmp(a, b, PS5_FC_SERVO_SIZE); }
static uint64_t le_of_be(uint64_t id) { uint64_t r = 0; for (int i = 0; i < 8; i++) { r = r << 8 | (id & 0xff); id >>= 8; } return r; }
int main(void)
{
    struct ps5_fc_curve c; ps5_fc_board_curve(&c, 0);
    /* v1.36.43 Default (Lab-tuned smoothed GameOS-quiet curve):
     * 10%@55, 14%@72, 19%@79, 25%@84, 33%@88, 47%@91, 70%@93, 100%@95 */
    CHECK(ps5_fc_interpolate(&c, 40000) == 26);
    CHECK(ps5_fc_interpolate(&c, 55000) == 26);
    CHECK(ps5_fc_interpolate(&c, 72000) == 36);
    CHECK(ps5_fc_interpolate(&c, 79000) == 48);
    CHECK(ps5_fc_interpolate(&c, 84000) == 64);
    CHECK(ps5_fc_interpolate(&c, 88000) == 84);
    CHECK(ps5_fc_interpolate(&c, 91000) == 120);
    CHECK(ps5_fc_interpolate(&c, 93000) == 179);
    CHECK(ps5_fc_interpolate(&c, 95000) == 255);
    CHECK(ps5_fc_interpolate(&c, 96000) == 255);
    CHECK(ps5_fc_interpolate(&c, 98000) == 255);

    /* Legacy presets 0/1/2 all normalize to the single GameOS-quiet Default curve */
    struct ps5_fc_curve ce, co;
    ps5_fc_preset_curve(&ce, PS5_FC_PRESET_EFFICIENCY, 0);
    ps5_fc_preset_curve(&co, PS5_FC_PRESET_OC, 0);
    CHECK(memcmp(&ce, &c, sizeof(c)) == 0 && memcmp(&co, &c, sizeof(c)) == 0);
    CHECK(ps5_fc_interpolate(&ce, 72000) == 36 && ps5_fc_interpolate(&co, 88000) == 84);

    ps5_fc_board_curve(&c, 40);   /* board minimum from servo table raises low points */
    CHECK(c.pwm[0] == 40 && c.pwm[1] == 40);
    ps5_fc_board_curve(&c, 0);

    int run = 0;
    CHECK(ps5_fc_auto_pwm(&c, 44000, 44000, &run) == 0 && !run);
    CHECK(ps5_fc_auto_pwm(&c, 50000, 50000, &run) == 0 && !run);     /* starts at 55 C */
    CHECK(ps5_fc_auto_pwm(&c, 55000, 55000, &run) == 26 && run);
    CHECK(ps5_fc_auto_pwm(&c, 47000, 47000, &run) == 26 && run);     /* still running above 45 C */
    CHECK(ps5_fc_auto_pwm(&c, 44999, 44999, &run) == 0 && !run);

    /* v1.36.18 silky slew: +3 up / -3(-5) down per 500 ms */
    CHECK(ps5_fc_slew(255, 100) == 103 && ps5_fc_slew(0, 100) == 95 && ps5_fc_slew(85, 100) == 97 && ps5_fc_slew(102, 100) == 102 && ps5_fc_slew(99, 100) == 99);
    CHECK(ps5_fc_pwm_to_duty(255) == 1024 && ps5_fc_pwm_to_duty(26) == 104 && ps5_fc_pwm_to_duty(0) == 0);
    CHECK(ps5_fc_duty_to_pwm(1024) == 255 && ps5_fc_duty_to_pwm(103) == 26 && ps5_fc_duty_to_pwm(0) == 0);

    uint8_t r[4] = { 0, 0, 0x80, 0x3c };          /* 60.5 C */
    int m = 0; CHECK(ps5_fc_decode_temp(r, &m) == 0 && m == 60500);
    r[3] = 0x7d; r[2] = 0; CHECK(ps5_fc_decode_temp(r, &m) == -1);     /* 125 C invalid */
    r[3] = 0xff; CHECK(ps5_fc_decode_temp(r, &m) == -1);               /* negative */

    /* Spin-down hold (6 s = 12 steps) prevents pumping on brief cooling dips */
    struct ps5_fc_state s; unsigned pwm;
    ps5_fc_init(&s, 0, 100);
    for (int i = 0; i < PS5_FC_FALL_HOLD_STEPS; i++) {
        CHECK(ps5_fc_step(&s, 72000, &pwm) == PS5_FC_MODE_MANUAL && pwm == 100);
        s.requested_pwm = pwm;
    }
    CHECK(ps5_fc_step(&s, 72000, &pwm) == PS5_FC_MODE_MANUAL && pwm == 95);  /* glides down after 6 s hold */

    /* Spin-up hold (5 s = 10 steps) below rise_now_mc (93 C) */
    ps5_fc_init(&s, 0, 36);
    for (int i = 0; i < PS5_FC_RISE_HOLD_STEPS; i++) {
        CHECK(ps5_fc_step(&s, 88000, &pwm) == PS5_FC_MODE_MANUAL && pwm == 36);
        s.requested_pwm = pwm;
    }
    CHECK(ps5_fc_step(&s, 88000, &pwm) == PS5_FC_MODE_MANUAL && pwm == 39);  /* +3 smooth ramp */

    /* Sustained emergency: single 96 C spike does NOT slam to 100%; 4 consecutive ticks DO; clears below 89 C */
    ps5_fc_init(&s, 0, 120);
    CHECK(ps5_fc_step(&s, 96000, &pwm) == PS5_FC_MODE_MANUAL && !s.emergency);
    s.requested_pwm = pwm;
    CHECK(ps5_fc_step(&s, 96000, &pwm) == PS5_FC_MODE_MANUAL && !s.emergency);
    s.requested_pwm = pwm;
    CHECK(ps5_fc_step(&s, 96000, &pwm) == PS5_FC_MODE_MANUAL && !s.emergency);
    s.requested_pwm = pwm;
    CHECK(ps5_fc_step(&s, 96000, &pwm) == PS5_FC_MODE_MAXIMUM && pwm == 255 && s.emergency);
    s.requested_pwm = 255;
    /* Must stay in emergency until both filtered and raw < 89 C */
    CHECK(ps5_fc_step(&s, 90000, &pwm) == PS5_FC_MODE_MAXIMUM && s.emergency);
    for (int i = 0; i < 16; i++) { (void)ps5_fc_step(&s, 84000, &pwm); s.requested_pwm = pwm; }
    CHECK(!s.emergency);

    /* Game-start shader-compile spike simulation: 57 C idle -> 6s burst to 91.9 C -> back to 73.8 C */
    {
        struct ps5_fc_state sp; unsigned pw = 30, peak_pw = 0;
        ps5_fc_init(&sp, 26, 30);
        for (int i = 0; i < 10; i++) { (void)ps5_fc_step(&sp, 57000, &pw); sp.requested_pwm = pw; }
        /* 6s shader compile spike (12 x 500 ms) peaking at 91.9 C */
        const int burst[12] = { 67000, 75000, 84000, 88000, 90500, 91900, 91900, 91500, 89000, 86200, 80000, 73800 };
        for (int i = 0; i < 12; i++) {
            CHECK(ps5_fc_step(&sp, burst[i], &pw) == PS5_FC_MODE_MANUAL);
            sp.requested_pwm = pw;
            if (pw > peak_pw) peak_pw = pw;
        }
        /* Continue 10 s cool-down at 73 C */
        for (int i = 0; i < 20; i++) {
            (void)ps5_fc_step(&sp, 73000, &pw);
            sp.requested_pwm = pw;
            if (pw > peak_pw) peak_pw = pw;
        }
        CHECK(peak_pw <= 65); /* <= ~25% duty: NEVER revs to 60%! */
    }

    /* Anti-oscillation simulation: 4 C gaming wobble (82 <-> 86 C every 5 s) must NOT pump! */
    for (unsigned pr = 0; pr <= 2; pr++) {
        struct ps5_fc_state g; unsigned w = 0, min_w = 255, max_w = 0;
        ps5_fc_init(&g, 0, 100);
        ps5_fc_set_preset(&g, pr);
        CHECK(g.preset == PS5_FC_PRESET_DEFAULT);
        /* Warm up 40 steps at 84 C */
        for (int i = 0; i < 40; i++) { (void)ps5_fc_step(&g, 84000, &w); g.requested_pwm = w; }
        /* Wobble 82 C (5 s = 10 steps) <-> 86 C (5 s = 10 steps) for 60 s */
        for (int i = 0; i < 120; i++) {
            int t = ((i / 10) % 2 == 0) ? 86000 : 82000;
            (void)ps5_fc_step(&g, t, &w); g.requested_pwm = w;
            if (w < min_w) min_w = w;
            if (w > max_w) max_w = w;
        }
        /* Total PWM swing during +-2 C periodic wobble must stay <= 12 PWM (~4.7% duty) */
        CHECK((max_w - min_w) <= 12);
    }

    /* Custom curve safety clamps (<= 96 C, last point 100%, monotonic, min_pwm respected) */
    {
        struct ps5_fc_state q;
        ps5_fc_init(&q, 0, 26);
        uint8_t raw[PS5_FC_CUSTOM_BYTES] = { 55, 65, 70, 75, 80, 85, 90, 99,  5, 20, 15, 40, 50, 70, 85, 30 };
        ps5_fc_set_custom(&q, raw);
        CHECK(q.preset == PS5_FC_PRESET_CUSTOM && q.curve.temp[7] == 96000 && q.curve.pwm[7] == 255);
        CHECK(q.curve.pwm[0] == 26 && q.curve.pwm[2] == q.curve.pwm[1]);
    }

    /* boards */
    const char *n;
    CHECK(same(ps5_fc_board_table(le_of_be(0x3002010104010401ull), 0x01, &n), autoservo_param_a_eiger_samsung));
    CHECK(same(ps5_fc_board_table(le_of_be(0x3002010104030500ull), 0x0f, &n), autoservo_param_a_denali_micron));
    CHECK(same(ps5_fc_board_table(le_of_be(0x2001010104010400ull), 0x00, &n), autoservo_param_sancarlo));
    CHECK(same(ps5_fc_board_table(le_of_be(0x3002020101aa04bbull), 0x81, &n), autoservo_param_b_eiger_denali_samsung_d1x));
    CHECK(ps5_fc_board_table(le_of_be(0x3002020101000400ull), 0x91, &n) == NULL && !strcmp(n, "B-Eiger/Denali Samsung D1z"));
    CHECK(same(ps5_fc_board_table(le_of_be(0x3002040101000500ull), 0x2f, &n), autoservo_param_d_eiger_denali_micron_130s_y31j));
    CHECK(ps5_fc_board_table(0x0105030101030230ull, 0xab81, &n) == NULL && !strcmp(n, "C-Eiger/Denali Samsung"));
    CHECK(ps5_fc_board_table(0x0105030101050230ull, 0xab91, &n) == NULL && !strcmp(n, "E-Eiger/Denali Samsung"));
    CHECK(ps5_fc_board_table(0x0105010101010260ull, 0x0491, &n) == NULL && !strcmp(n, "PS5 Pro Trinity Samsung"));
    CHECK(ps5_fc_board_table(le_of_be(0x3002010104010400ull), 0x05, &n) == NULL);
    CHECK(ps5_fc_board_table(0, 0, &n) == NULL && !strcmp(n, "unknown board"));

    /* zone mode check (v1.36.26: EMC auxiliary zones 1..3 enter mode 5 when USB-C VBUS/PDCON is active) */
    CHECK(ps5_fc_zone_mode_ok(0, PS5_FC_MODE_AUTO) == 1);
    CHECK(ps5_fc_zone_mode_ok(0, PS5_FC_MODE_EMC_USBC) == 0);
    CHECK(ps5_fc_zone_mode_ok(0, PS5_FC_MODE_MANUAL) == 0);
    CHECK(ps5_fc_zone_mode_ok(1, PS5_FC_MODE_AUTO) == 1);
    CHECK(ps5_fc_zone_mode_ok(1, PS5_FC_MODE_EMC_USBC) == 1);
    CHECK(ps5_fc_zone_mode_ok(1, PS5_FC_MODE_MAXIMUM) == 0);
    CHECK(ps5_fc_zone_mode_ok(1, PS5_FC_MODE_MINIMUM) == 0);
    CHECK(ps5_fc_zone_mode_ok(1, PS5_FC_MODE_MANUAL) == 0);
    CHECK(ps5_fc_zone_mode_ok(2, PS5_FC_MODE_AUTO) == 1);
    CHECK(ps5_fc_zone_mode_ok(2, PS5_FC_MODE_EMC_USBC) == 1);
    CHECK(ps5_fc_zone_mode_ok(2, PS5_FC_MODE_MANUAL) == 0);
    CHECK(ps5_fc_zone_mode_ok(3, PS5_FC_MODE_AUTO) == 1);
    CHECK(ps5_fc_zone_mode_ok(3, PS5_FC_MODE_EMC_USBC) == 1);
    CHECK(ps5_fc_zone_mode_ok(3, PS5_FC_MODE_MAXIMUM) == 0);

    /* backup table (#94 / v1.4-PRE1: default 80 C / 10%, dynamic ex 50..85 C / 10..60 %) */
    uint8_t b[PS5_FC_SERVO_SIZE];
    CHECK(!ps5_fc_quiet_left(autoservo_param_a_eiger_samsung));
    ps5_fc_prepare_backup(b, autoservo_param_a_eiger_samsung);
    CHECK(ps5_fc_quiet_left(b));
    CHECK(b[0] == 0x00 && b[1] == 0x04 && b[0x10] == 0x00 && b[0x11] == 0x04 && b[0x583] == 0 && b[0x584] == 0);
    CHECK(b[0x20] == 0 && b[0x21] == 80);
    CHECK((b[2] | (b[3] << 8)) >= 103);
    for (int blk = 0; blk < 4; blk++) b[blk * 0x160 + 0x21] = 50;
    CHECK(ps5_fc_quiet_left(b));
    for (int blk = 0; blk < 4; blk++) b[blk * 0x160 + 0x21] = 85;
    CHECK(ps5_fc_quiet_left(b));
    for (int blk = 0; blk < 4; blk++) b[blk * 0x160 + 0x21] = 86;
    CHECK(!ps5_fc_quiet_left(b));
    for (int blk = 0; blk < 4; blk++) b[blk * 0x160 + 0x21] = 49;
    CHECK(!ps5_fc_quiet_left(b));
    ps5_fc_prepare_backup_ex(b, autoservo_param_a_eiger_samsung, 68, 25);
    CHECK(ps5_fc_quiet_left(b) && b[0x20] == 0 && b[0x21] == 68 && (b[2] | (b[3] << 8)) >= 256);
    ps5_fc_prepare_backup_ex(b, autoservo_param_a_eiger_samsung, 99, 90);
    CHECK(ps5_fc_quiet_left(b) && b[0x20] == 0 && b[0x21] == 85 && (b[2] | (b[3] << 8)) >= 614);
    printf(fails ? "%d FAILED\n" : "all fancurve tests passed\n", fails);
    return fails != 0;
}
