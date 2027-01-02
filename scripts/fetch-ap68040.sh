#!/bin/bash
# fetch-ap68040.sh DIR: the pinned AP68040 in its version for GOWIN EDA, with our FPU fixes. DIR must not exist; the sources are in DIR/rtl.
# Use it as AP68040_RTL for console138k.sh. check-ap68040.sh and check-system138k.sh take it as well.
set -euo pipefail
[[ $# == 1 ]] || { echo "usage: fetch-ap68040.sh DIR" >&2; exit 2; }
[[ ! -e $1 ]] || { echo "$1 exists" >&2; exit 1; }
pin=b16aa6a43d8e92190f1669859884485b3b4ea14b
patches=$(cd "$(dirname "$0")/.." && pwd)/tools/ap68040
git init -q "$1"; cd "$1"
git fetch -q --depth=1 https://github.com/apolkosnik/AP68040 $pin
git checkout -q FETCH_HEAD
git apply "$patches/gowin.patch"
git apply "$patches/fpu.patch"
echo "AP68040 $pin with $(git diff --stat | tail -1 | sed 's/^ *//')"
