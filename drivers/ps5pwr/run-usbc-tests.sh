#!/bin/sh
set -eu
D=$(cd "$(dirname "$0")" && pwd); R=$D/../../firmware; O=${TMPDIR:-/tmp}/ps5pwr-usbc-test.$$
mkdir -p "$O"; trap 'rm -rf "$O"' EXIT
SRC="$D/test_ps5pwr_usbc.c $D/ps5pwr-usbc.c $R/icc-power.c"
gcc -std=c11 -O2 -Wall -Wextra -Werror -DPS5_ICC_LINUX_NOTIFY=1 -I"$R" -o "$O/t-gcc" $SRC
"$O/t-gcc"
clang -std=c11 -O1 -g -Wall -Wextra -Werror -fsanitize=address,undefined -fno-sanitize-recover=all \
  -DPS5_ICC_LINUX_NOTIFY=1 -I"$R" -o "$O/t-asan" $SRC
"$O/t-asan" | sed 's/^/asan+ubsan: /'
