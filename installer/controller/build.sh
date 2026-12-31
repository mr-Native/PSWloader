#!/bin/sh
# build.sh - Build static PSWController.exe with mingw-w64 (reproducible, OS-only DLLs)
set -e
cd "$(dirname "$0")"
x86_64-w64-mingw32-g++ -std=c++17 -O2 -Wall -Wextra -s -municode -mwindows \
  -static-libgcc -static-libstdc++ -static -Wl,--no-insert-timestamp \
  PSWController.cpp -o PSWController.exe \
  -lhid -lsetupapi -luser32 -lgdi32 -ladvapi32 -lshell32 -lole32 -lpsapi -lkernel32 -lpthread
sha256sum PSWController.exe
