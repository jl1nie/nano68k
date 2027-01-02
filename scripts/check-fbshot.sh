#!/bin/bash
# check-fbshot.sh: the packer of fbshot (os/netbsd/nano68k/fbpack.h) on the host, with sanitizers, against the PC
# program's unpacker (host/src/shot.rs), then broken variants of both that must be caught. Needs a C compiler with
# ASan and UBSan, and rustc.
set -euo pipefail
cd "$(dirname "$0")/.."
src=os/netbsd/nano68k; tmp=$(mktemp -d); trap 'rm -rf "$tmp"' EXIT
packer() { # HEADER_DIR OUT
  ${CC:-cc} -std=gnu99 -g -O1 -Wall -Wextra -Werror -fsanitize=address,undefined -fno-sanitize-recover=all -I"$1" -o "$2" $src/fbshot-test.c
}
unpacker() { # HOST_DIR OUT
  rustc --edition 2021 -O -o "$2" "$1/examples/shotcheck.rs"
}
packer $src "$tmp/pack"
unpacker host "$tmp/check"
mkdir "$tmp/good"; "$tmp/pack" "$tmp/good"
"$tmp/check" "$tmp/good" sizes
# Each variant: the file, a description, the text there and what replaces it.
python3 -I - "$src/fbpack.h" host/src/shot.rs host/examples/shotcheck.rs "$tmp" <<'P'
import sys, os
header, shot, example, tmp = sys.argv[1:]
variants = [
    ("c", "the line four above is never tried", "k < 4 && above[k]", "k < 3 && above[k]"),
    ("c", "a line above the first is used", "above[k] <= y", "above[k] <= y + 2"),
    ("c", "the check sum covers the padding", "i < len; i++)\n\t\t\tcrc", "i < longs * 4; i++)\n\t\t\tcrc"),
    ("c", "the padding is packed", "fbpack_bits((const unsigned char *)mixed, len);", "fbpack_bits((const unsigned char *)mixed, longs * 4);"),
    ("c", "runs of 129", "run < 128 &&", "run < 129 &&"),
    ("c", "wrong base64 padding", "fbpack_group(fbp.have + 1);", "fbpack_group(4);"),
    ("c", "lines of 80 characters", "#define FBPACK_COLUMNS	76", "#define FBPACK_COLUMNS	80"),
    ("c", "blank lines of one byte are short", "fbpack_byte(n - 1);", "fbpack_byte(n);"),
    ("r", "the line above is not applied", "data.push(b ^ above);", "data.push(b);"),
    ("r", "runs are one byte short", "_ => (257 - usize::from(b), Step::Repeat(257 - usize::from(b))),", "_ => (256 - usize::from(b), Step::Repeat(256 - usize::from(b))),"),
    ("r", "CR LF is not accepted", "b != b'\\r' && b != b'\\n'", "b != b'\\n'"),
    ("r", "the check sum is another one", "0xedb8_8320", "0x82f6_3b78"),
]
for n, (kind, what, old, new) in enumerate(variants):
    d = os.path.join(tmp, f"v{n:02d}")
    os.makedirs(os.path.join(d, "src"))
    os.mkdir(os.path.join(d, "examples"))
    target, out = (header, "fbpack.h") if kind == "c" else (shot, "src/shot.rs")
    text = open(target).read()
    if text.count(old) != 1:
        sys.exit(f"variant does not apply: {what}")
    open(os.path.join(d, out), "w").write(text.replace(old, new))
    if kind == "r":
        open(os.path.join(d, "examples/shotcheck.rs"), "w").write(open(example).read())
    open(os.path.join(d, "what"), "w").write(what)
P
caught=0
for d in "$tmp"/v*; do
  what=$(cat "$d/what")
  if [ -e "$d/fbpack.h" ]; then
    cp $src/fbshot-test.c "$d/"
    ${CC:-cc} -std=gnu99 -g -O1 -fsanitize=address,undefined -fno-sanitize-recover=all -o "$d/pack" "$d/fbshot-test.c" ||
      { echo "Variant does not compile: $what" >&2; exit 1; }
    mkdir "$d/out"
    if "$d/pack" "$d/out" >"$d/log" 2>&1 && "$tmp/check" "$d/out" >>"$d/log" 2>&1; then echo "NOT caught: $what" >&2; exit 1; fi
    rm -rf "$d/out"
  else
    unpacker "$d" "$d/check" 2>"$d/log" || { echo "Variant does not compile: $what" >&2; cat "$d/log" >&2; exit 1; }
    if "$d/check" "$tmp/good" >>"$d/log" 2>&1; then echo "NOT caught: $what" >&2; exit 1; fi
  fi
  echo "caught: $what"; caught=$((caught + 1))
done
echo "PASS check-fbshot, $caught broken variants caught"
