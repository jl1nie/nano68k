#!/bin/bash
# build.sh WORK_DIR SETS_DIR XSRC_DIR OUT_DIR: build the X server Xnano and the test client.
# WORK_DIR: from tools/netbsd/release-1.6.2/build.sh. SETS_DIR: base.tgz, comp.tgz, xcomp.tgz and
# xbase.tgz of an m68k port of 1.6.2 such as atari. XSRC_DIR: unpacked xsrc.tgz of 1.6.2 (holds xsrc).
set -euo pipefail
here=$(cd "$(dirname "$0")" && pwd); work=$(realpath "$1"); sets=$(realpath "$2"); xsrc=$(realpath "$3")
mkdir -p "$4"; out=$(realpath "$4")
docker run --rm --user "$(id -u):$(id -g)" -e HOME=/tmp -v "$work/usr:/usr/nb:ro" -v "$sets:/sets:ro" \
  -v "$xsrc:/x:ro" -v "$here:/here:ro" -v "$here/../nano68k/files:/port:ro" -v "$out:/out" netbsd162-build bash /here/compile.sh
