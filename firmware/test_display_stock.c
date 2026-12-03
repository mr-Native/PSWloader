/* r6.2.8 host test: the stock timings of PS5 Linux isHdmiModeStock (the only ones driven behind VERDE / PS5 Slim).
 * Build: gcc -std=c11 -Wall -Wextra -Werror -I. test_display_stock.c ps5-display-mode.c && ./a.out */
#include <assert.h>
#include <stdio.h>
#include "ps5-display-mode.h"

int main(void)
{
    uint32_t m = ps5_display_stock_mask();
    assert(m == ((1u << PS5_MODE_1080P60) | (1u << PS5_MODE_1080P120) | (1u << PS5_MODE_1440P60) | (1u << PS5_MODE_2160P60) |
                 (1u << PS5_MODE_UGREEN1440P60)));
    struct ps5_timing t4k30 = { .h = 3840, .v = 2160, .ht = 4400, .vt = 2250, .clock_khz = 297000 };   /* VIC 95 */
    struct ps5_timing t4k60 = { .h = 3840, .v = 2160, .ht = 4400, .vt = 2250, .clock_khz = 594000 };   /* VIC 97 */
    struct ps5_timing t1080i = { .h = 1920, .v = 1080, .ht = 2640, .vt = 1125, .clock_khz = 148500 };  /* VIC 31 (50 Hz) */
    struct ps5_timing t1440_144 = { .h = 2560, .v = 1440, .ht = 2720, .vt = 1525, .clock_khz = 586586 };
    assert(!ps5_hdmi_mode_stock(&t4k30) && ps5_hdmi_mode_stock(&t4k60) && !ps5_hdmi_mode_stock(&t1080i));
    assert(!ps5_hdmi_mode_stock(&t1440_144) && !ps5_hdmi_mode_stock(0));
    assert(ps5_hdmi_mode_stock(&ps5_display_modes[PS5_MODE_1080P60].t) && !ps5_hdmi_mode_stock(&ps5_display_modes[PS5_MODE_3440P100].t));
    printf("display stock: OK (mask %03x)\n", m);
    return 0;
}
