#include <assert.h>
#include <stdio.h>
#include <stdint.h>
#include <string.h>
#include "ps5cmos-filter.h"

static size_t to_u16(const char *s, uint16_t *out, size_t cap)
{
    size_t n = 0;
    while (s[n] != '\0' && n < cap) {
        out[n] = (uint16_t)(unsigned char)s[n];
        n++;
    }
    return n;
}

static void check_path(const char *path, int expected)
{
    uint16_t buf[256];
    size_t len = to_u16(path, buf, 256);
    int got = ps5cmos_should_watch_path(buf, len);
    if (got != expected) {
        fprintf(stderr, "FAIL: '%s' -> %d (expected %d)\n", path, got, expected);
        assert(got == expected);
    }
    printf("PASS: '%s' -> %d\n", path, got);
}

int main(void)
{
    check_path("\\SystemRoot\\System32\\drivers\\ntfs.sys", 0);
    check_path("\\SystemRoot\\System32\\DriverStore\\FileRepository\\ps5btx.inf_amd64_xxx\\ps5btx.sys", 0);
    check_path("\\SystemRoot\\system32\\ntoskrnl.exe", 0);
    check_path("\\SystemRoot\\System32\\HAL.dll", 0);
    check_path("\\SystemRoot\\System32\\win32kfull.sys", 0);
    check_path("\\SystemRoot\\System32\\CI.DLL", 0);
    check_path("\\SystemRoot\\System32\\kdcom.dll", 0);
    check_path("\\??\\C:\\Windows\\TEMP\\VtabyJuic", 1);
    check_path("\\Device\\HarddiskVolume4\\Users\\foo\\AppData\\Local\\Temp\\ab12cd34", 1);
    check_path("\\SystemRoot\\System32\\drivers\\cpuz168.sys", 1);
    check_path("\\SystemRoot\\System32\\DRIVERS\\CPUZ165.SYS", 1);
    assert(ps5cmos_should_watch_path(NULL, 0) == 1);
    printf("PASS: NULL path -> 1\n");
    uint16_t empty[1] = { 0 };
    assert(ps5cmos_should_watch_path(empty, 0) == 1);
    printf("PASS: empty path -> 1\n");
    printf("ALL ps5cmos_filter TESTS PASSED\n");
    return 0;
}
