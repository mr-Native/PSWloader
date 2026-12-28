#!/bin/sh
# Build ps5-wifiguard.exe (PSW-WifiGuard Win32 SYSTEM service + CLI helper)
set -eu
HERE="$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)"
mkdir -p "$HERE/out"
x86_64-w64-mingw32-gcc -municode -O2 -Wall -Wextra -Werror -static -s \
  -Wl,--no-insert-timestamp \
  "$HERE/ps5-wifiguard.c" \
  -o "$HERE/out/ps5-wifiguard.unsigned.exe" \
  -ladvapi32 -lsetupapi -lcfgmgr32 -luuid
cp "$HERE/out/ps5-wifiguard.unsigned.exe" "$HERE/out/ps5-wifiguard.exe"
sha256sum "$HERE/out/ps5-wifiguard.unsigned.exe"
