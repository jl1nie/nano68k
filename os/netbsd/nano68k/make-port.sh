#!/bin/bash
# make-port.sh SRC: create sys/arch/nano68k in the NetBSD 1.6.2 source tree SRC (the
# directory that holds sys) from luna68k, port.patch and files/.
# See docs/os/nano68k-port.md. An existing sys/arch/nano68k is replaced.
set -euo pipefail
here=$(cd "$(dirname "$0")" && pwd); arch=$(cd "${1:?pass the source directory}/sys/arch" && pwd); n=$arch/nano68k
rm -rf "$n"; mkdir "$n"
(cd "$arch/luna68k"; tar cf - --exclude=CVS --exclude=compile --exclude=NANO --exclude=dev Makefile conf include luna68k) | tar xf - -C "$n"
mv "$n/luna68k" "$n/nano68k"; mv "$n/conf/Makefile.luna68k" "$n/conf/Makefile.nano68k"
mv "$n/conf/files.luna68k" "$n/conf/files.nano68k"; mv "$n/conf/std.luna68k" "$n/conf/std.nano68k"
rm "$n/conf/GENERIC" "$n/nano68k/"{clock.c,clockvar.h,mainbus.c}
grep -rlE 'luna68k|LUNA68K' "$n" | xargs sed -i 's/luna68k/nano68k/g; s/LUNA68K/NANO68K/g'
[ "${2:-}" = unpatched ] || patch -s -d "$n" -p1 < "$here/port.patch"
cp "$here/files/"{clock,fb,input,mainbus,nsio,sdcard,sdhost}.c "$n/nano68k/"; cp "$here/files/"{nanoreg,fbio,hidkbd}.h "$n/include/"
cp "$here/files/"{NANO68K,N138} "$n/conf/"
