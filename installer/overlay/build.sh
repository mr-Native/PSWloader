#!/bin/sh
# build.sh - Build static PSWOverlay.exe with mingw-w64 (reproducible, OS-only DLLs)
set -e
cd "$(dirname "$0")"
x86_64-w64-mingw32-g++ -std=c++17 -O2 -Wall -Wextra -s -municode -mwindows \
  -static-libgcc -static-libstdc++ -static -Wl,--no-insert-timestamp \
  PSWOverlay.cpp -o PSWOverlay.exe \
  -lgdiplus -lgdi32 -luser32 -ladvapi32 -lpdh -lpsapi -ldxgi -lshell32 -lole32 -lkernel32 -lpthread
sha256sum PSWOverlay.exe
