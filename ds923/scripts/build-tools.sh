#!/usr/bin/env bash
# Build the DS923+ ramdisk helpers as static binaries for its older userland.
set -euo pipefail
cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../.."
out="$PWD/ds923/dev/fbcon-build/out"
mkdir -p "$out"
for tool in setconsole bytepatch dtbmap drivedb hddboot; do
    musl-gcc -static -O2 -s -Wall \
        -o "$out/$tool" "scripts/build/fbcon/$tool.c"
done
echo "DS923+ helper binaries: $out"
