#ifndef PS5CMOS_FILTER_H
#define PS5CMOS_FILTER_H

#include <stddef.h>
#include <stdint.h>

static inline uint16_t ps5cmos_ascii_lower(uint16_t c)
{
    return (c >= 'A' && c <= 'Z') ? (uint16_t)(c + ('a' - 'A')) : c;
}

static inline int ps5cmos_contains_ci(const uint16_t *buf, size_t len, const char *needle)
{
    size_t nlen = 0;
    while (needle[nlen] != '\0') nlen++;
    if (nlen == 0 || len < nlen) return 0;
    for (size_t i = 0; i + nlen <= len; i++) {
        size_t j = 0;
        while (j < nlen && ps5cmos_ascii_lower(buf[i + j]) == (uint16_t)(unsigned char)needle[j]) {
            j++;
        }
        if (j == nlen) return 1;
    }
    return 0;
}

/* Decide whether load_image should spawn a watcher thread for a system-mode image path.
 * Always watch NULL/empty paths or any path containing "cpuz" (case-insensitive).
 * Skip standard Windows/PS5 system boot driver directories to avoid starving IopLoadDriver. */
static inline int ps5cmos_should_watch_path(const uint16_t *buf, size_t wchar_len)
{
    static const char *const kSkipSubstrings[] = {
        "\\system32\\drivers\\",
        "\\system32\\driverstore\\",
        "\\system32\\ntoskrnl",
        "\\system32\\hal",
        "\\system32\\win32k",
        "\\system32\\ci.dll",
        "\\system32\\kd",
    };

    if (buf == NULL || wchar_len == 0) return 1;
    if (ps5cmos_contains_ci(buf, wchar_len, "cpuz")) return 1;

    for (size_t k = 0; k < sizeof(kSkipSubstrings) / sizeof(kSkipSubstrings[0]); k++) {
        if (ps5cmos_contains_ci(buf, wchar_len, kSkipSubstrings[k])) {
            return 0;
        }
    }
    return 1;
}

#endif /* PS5CMOS_FILTER_H */
