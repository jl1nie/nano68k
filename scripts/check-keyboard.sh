#!/bin/bash
# check-keyboard.sh: the key tables and the record logic of the kernel and the X server (os/netbsd/nano68k/files/hidkbd.h)
# on the host, with sanitizers, then broken variants that the test must catch. Needs a C compiler with ASan and UBSan.
set -euo pipefail
cd "$(dirname "$0")/.."
src=os/netbsd/nano68k; tmp=$(mktemp -d); trap 'rm -rf "$tmp"' EXIT
build() { # HEADER_DIR OUT
  ${CC:-cc} -std=gnu99 -g -O1 -Wall -Wextra -Werror -Wno-unused-parameter -Wno-sign-compare -fsanitize=address,undefined \
    -fno-sanitize-recover=all -I"$1" -o "$2" $src/hidkbd-test.c
}
build $src/files "$tmp/test"
for seed in 1 2 3; do "$tmp/test" $seed; done
# Each variant: a description, the text in hidkbd.h and what replaces it.
python3 -I - "$src/files/hidkbd.h" "$tmp" <<'P'
import sys, os
text = open(sys.argv[1]).read()
variants = [
    ("rollover codes are taken as keys", "if (key[i] >= 1 && key[i] <= 3)\n\t\t\treturn (0);", "if (0)\n\t\t\treturn (0);"),
    ("Caps Lock shifts every key", "if (code >= 0x04 && code <= 0x1d)\n\t\tshift ^= t->caps;", "shift ^= t->caps;"),
    ("repeat goes on after release", "if (c[i].code == t->repeat)\n\t\t\t\tt->repeat = 0;", "if (0)\n\t\t\t\tt->repeat = 0;"),
    ("open does not stop repeat", "t->open = open;\n\tt->repeat = 0;", "t->open = open;"),
    ("keys held at close are forgotten", "t->open = open;", "t->open = open;\n\tfor (open = 0; open < 64; open++) t->keys.down[0][open] = 0;"),
    ("the second socket is ignored", "now[i] |= other;", "now[i] |= 0;"),
    ("releases are lost", "if (hid_bit(old, code) && !hid_bit(now, code) && n < HID_MAXCHANGES) {\n\t\t\t\tc[n]", "if (0) {\n\t\t\t\tc[n]"),
    ("a wrong JIS character", '"!\\"#$%&\'()', '"!@#$%&\'()'),
    ("no Ro key", "layout == HID_JP && code == 0x87", "layout == HID_JP && code == 0x88"),
    ("right and middle button swapped", "(b & 4) >> 1 | (b & 2) << 1", "(b & 4) | (b & 2)"),
    ("the wheel turned round", "wheel > 0 ? 8 : 16", "wheel > 0 ? 16 : 8"),
    ("modifiers stay down when the device goes", "for (i = 0; i < 512; i++)", "for (i = 0; i < 256; i++)"),
    ("keys type while a program reads", "if (t->open)\n\t\treturn (0);", "if (0)\n\t\treturn (0);"),
]
for n, (what, old, new) in enumerate(variants):
    if text.count(old) != 1:
        sys.exit(f"variant does not apply: {what}")
    d = os.path.join(sys.argv[2], f"v{n:02d}")
    os.mkdir(d)
    open(os.path.join(d, "hidkbd.h"), "w").write(text.replace(old, new))
    open(os.path.join(d, "what"), "w").write(what)
P
caught=0
for d in "$tmp"/v*; do
  build "$d" "$d/test" || { echo "Variant does not compile: $(cat "$d/what")" >&2; exit 1; }
  if "$d/test" 1 20000 >"$d/log" 2>&1; then echo "NOT caught: $(cat "$d/what")" >&2; exit 1; fi
  echo "caught: $(cat "$d/what")"; caught=$((caught + 1))
done
echo "PASS check-keyboard, $caught broken variants caught"
