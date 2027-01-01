#!/usr/bin/env bash
set -euo pipefail

# The dynamic loader checks the required ISA before Flutter can start.
# Some shared libraries omit this note or only report instructions used.
bundle=${1:?Usage: check_linux_isa.sh BUNDLE_DIR}
for file in "$bundle/openpelo" "$bundle"/lib/*.so*; do
  notes=$(LC_ALL=C readelf -n "$file")
  if grep -E 'x86 ISA needed:.*x86-64-v[0-9]+' <<< "$notes"; then
    echo "$file requires a newer CPU than the x86-64 baseline." >&2
    exit 1
  fi
done
