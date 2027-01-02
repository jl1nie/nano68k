#!/bin/sh
# m138k-sdtest.sh [ROUNDS [MIB]]: write random data raw to the card's swap partition, read it back through the raw device,
# past the buffer cache, and compare (docs/system/console138k.md, B6). Swap is taken off and stays off. Each round uses
# another place, up to 16 x MIB MiB, so MIB must be at most 6 for the 96 MiB of the 138K card.
dev=${DEV:-/dev/rld0b}
tmp=${TMPDIR:-/tmp}
rounds=${1:-10}
mib=${2:-4}
fail() { echo "SDTEST FAILED: $*"; exit 1; }
[ "$mib" -ge 1 ] && [ "$mib" -le 6 ] || fail "MIB must be 1 to 6"
swapctl -d /dev/ld0b 2>/dev/null
case "$(swapctl -l 2>/dev/null)" in */dev/ld0b*) fail "cannot take swap off";; esac
dd if=/dev/urandom of=$tmp/sdtest.ref bs=64k count=$((mib * 16)) 2>/dev/null || fail "no reference"
size=$(wc -c < $tmp/sdtest.ref)
[ $size -eq $((mib * 1048576)) ] || fail "reference of $size bytes"
sum=$(cksum < $tmp/sdtest.ref)
r=0
while [ $r -lt $rounds ]; do
	at=$(( (r % 16) * mib * 16 ))
	dd if=$tmp/sdtest.ref of=$dev bs=64k seek=$at conv=notrunc 2>/dev/null || fail "round $r: write"
	got=$(dd if=$dev bs=64k skip=$at count=$((mib * 16)) 2>/dev/null | cksum)
	[ "$got" = "$sum" ] || fail "round $r: read back $got, want $sum"
	echo "round $r ok"
	r=$((r + 1))
done
rm -f $tmp/sdtest.ref
echo "SDTEST PASSED: $rounds rounds of $mib MiB"
