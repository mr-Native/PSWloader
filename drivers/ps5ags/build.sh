#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")"
mkdir -p out

build_one() {
    local arch="$1" cc="$2" rc="$3" out="$4"
    echo "=== Building $out ($arch) ==="
    mkdir -p out/tmp
    rm -f "out/${out}"
    "$rc" -O coff ps5_atidxx.rc -o "out/tmp/${out}.res"
    "$cc" -shared -O2 -s -Wall -Wextra -Werror \
        -Wl,--kill-at -Wl,--no-insert-timestamp \
        ps5_atidxx.c ps5_atidxx.def "out/tmp/${out}.res" \
        -o "out/tmp/${out}"
    if [[ -f /root/ps5-v1.3-pki/ps5-drv-chain.crt && -f /root/ps5-v1.3-pki/ps5-drv.key ]]; then
        osslsigncode sign \
            -certs /root/ps5-v1.3-pki/ps5-drv-chain.crt \
            -key /root/ps5-v1.3-pki/ps5-drv.key \
            -h sha256 \
            -in "out/tmp/${out}" \
            -out "out/${out}"
    else
        cp "out/tmp/${out}" "out/${out}"
    fi
    rm -rf out/tmp
}

build_one x64 x86_64-w64-mingw32-gcc x86_64-w64-mingw32-windres atidxx64.dll
build_one x86 i686-w64-mingw32-gcc i686-w64-mingw32-windres atidxx32.dll
ls -la out/
