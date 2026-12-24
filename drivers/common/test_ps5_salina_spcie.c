/* Host unit tests for ps5-salina-spcie.h (Salina/Salina2 hardware-idempotent spcie_init).
 * Build & run: gcc -Wall -Wextra -Werror -O2 test_ps5_salina_spcie.c -o /tmp/test_ps5_salina_spcie && /tmp/test_ps5_salina_spcie
 */
#include <assert.h>
#include <stdint.h>
#include <stdio.h>
#include <string.h>

typedef uint8_t  UCHAR;
typedef uint32_t ULONG;
typedef int      BOOLEAN;
#define TRUE 1
#define FALSE 0
#define __forceinline inline
#define PS5_SPCIE_HOST_TEST 1

static uint32_t g_bar2[0x200000u / 4u];
static uint32_t g_bar4[0x080000u / 4u];
static int g_writes = 0;
static int g_concurrent_ticks = 0;
static int g_lock_hang = 0;

static inline ULONG ps5_spcie_rd(volatile UCHAR *base, ULONG off)
{
    uint32_t *arr = (base == (volatile UCHAR *)g_bar2) ? g_bar2 : g_bar4;
    if (arr == g_bar4 && off == 0x22000u && g_concurrent_ticks > 0) {
        g_concurrent_ticks--;
        if (g_concurrent_ticks == 0) {
            /* Simulate the concurrent driver completing spcie_init */
            g_bar4[0x22004u / 4] = 0;
            g_bar4[0x22000u / 4] = 0;
            g_bar4[0x7c08u / 4] = 1;
            g_bar4[0x74c8u / 4] = 1;
            g_bar4[0x7c28u / 4] = 0x1f;
            g_bar4[0x74c4u / 4] = 3;
            g_bar4[0x7c14u / 4] = 7;
            g_bar4[0x7498u / 4] = 3;
            g_bar4[0x7c18u / 4] = 7;
            g_bar4[0x74ccu / 4] = 7;
            g_bar4[0x7c1cu / 4] = 0xf;
            g_bar4[0x74b4u / 4] = 3;
            g_bar2[0x144020u / 4] = 0;
        }
    }
    return arr[off / 4u];
}

static inline void ps5_spcie_wr(volatile UCHAR *base, ULONG off, ULONG val)
{
    uint32_t *arr = (base == (volatile UCHAR *)g_bar2) ? g_bar2 : g_bar4;
    g_writes++;
    arr[off / 4u] = val;
    if (arr == g_bar4 && off == 0x22004u) {
        if (val == 1u && !g_lock_hang) g_bar4[0x22000u / 4u] = 4u;
        else if (val == 0u) g_bar4[0x22000u / 4u] = 0u;
    }
}

static inline void ps5_spcie_udelay(ULONG us) { (void)us; }

#include "ps5-salina-spcie.h"

static void reset_hw(ULONG rev)
{
    memset(g_bar2, 0, sizeof(g_bar2));
    memset(g_bar4, 0, sizeof(g_bar4));
    g_bar4[0x4000u / 4u] = rev;
    g_writes = 0;
    g_concurrent_ticks = 0;
    g_lock_hang = 0;
}

int main(void)
{
    ULONG chip = 0;

    /* 1. Cold boot Fat (Salina 0x110000), partial glb=1 / clk=0 / pwr=0 like 7YQDQP435YZJ9WEL */
    reset_hw(0x11000201u);
    g_bar4[0x7c08u / 4u] = 1u;
    assert(ps5_spcie_hw_ready((volatile UCHAR *)g_bar2, (volatile UCHAR *)g_bar4, 0x110000u) == FALSE);
    assert(ps5_spcie_ensure_init((volatile UCHAR *)g_bar2, (volatile UCHAR *)g_bar4, &chip) == PS5_SPCIE_INITIALIZED);
    assert(chip == 0x110000u);
    assert(g_bar4[0x74ccu / 4u] == 7u);
    assert(g_bar4[0x7c1cu / 4u] == 0xfu);
    assert(g_bar4[0x74c4u / 4u] == 3u); /* ip=1 initialized on 0x110000 */
    assert(g_bar4[0x7498u / 4u] == 3u); /* ip=2 */
    assert(g_bar4[0x74b4u / 4u] == 3u); /* ip=4 */
    assert(g_bar4[0x22004u / 4u] == 0u);
    assert(ps5_spcie_hw_ready((volatile UCHAR *)g_bar2, (volatile UCHAR *)g_bar4, 0x110000u) == TRUE);

    /* 2. Second caller (e.g. ps5gbe / ps5nvmsi after ps5pwr) MUST perform ZERO MMIO writes */
    g_writes = 0;
    assert(ps5_spcie_ensure_init((volatile UCHAR *)g_bar2, (volatile UCHAR *)g_bar4, &chip) == PS5_SPCIE_ALREADY_READY);
    assert(g_writes == 0);

    /* 3. Cold boot Slim / Pro (Salina2 0x120000): ip=1 skipped, clk3=1 */
    reset_hw(0x12000300u);
    assert(ps5_spcie_ensure_init((volatile UCHAR *)g_bar2, (volatile UCHAR *)g_bar4, &chip) == PS5_SPCIE_INITIALIZED);
    assert(chip == 0x120000u);
    assert(g_bar4[0x74ccu / 4u] == 1u);
    assert(g_bar4[0x74c4u / 4u] == 0u); /* ip=1 NOT touched on Salina2 */
    assert(g_bar4[0x74b4u / 4u] == 3u);
    assert(ps5_spcie_hw_ready((volatile UCHAR *)g_bar2, (volatile UCHAR *)g_bar4, 0x120000u) == TRUE);
    g_writes = 0;
    assert(ps5_spcie_ensure_init((volatile UCHAR *)g_bar2, (volatile UCHAR *)g_bar4, &chip) == PS5_SPCIE_ALREADY_READY);
    assert(g_writes == 0);

    /* 4. Concurrent caller waits for in-flight quiesce lock and makes ZERO writes */
    reset_hw(0x11000201u);
    g_bar4[0x22004u / 4u] = 1u;
    g_bar4[0x22000u / 4u] = 4u;
    g_concurrent_ticks = 5;
    assert(ps5_spcie_ensure_init((volatile UCHAR *)g_bar2, (volatile UCHAR *)g_bar4, &chip) == PS5_SPCIE_ALREADY_READY);
    assert(g_writes == 0);

    /* 5. Invalid chip rev & lock timeout handled cleanly */
    reset_hw(0xFFFFFFFFu);
    assert(ps5_spcie_ensure_init((volatile UCHAR *)g_bar2, (volatile UCHAR *)g_bar4, &chip) == PS5_SPCIE_ERR_CHIP);
    assert(g_writes == 0);

    reset_hw(0x12000300u);
    g_lock_hang = 1;
    assert(ps5_spcie_ensure_init((volatile UCHAR *)g_bar2, (volatile UCHAR *)g_bar4, &chip) == PS5_SPCIE_ERR_LOCK);
    assert(g_bar4[0x22004u / 4u] == 0u);

    puts("test_ps5_salina_spcie: ALL 5 TESTS PASSED");
    return 0;
}
