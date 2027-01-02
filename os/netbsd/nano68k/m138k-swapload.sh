#!/bin/sh
# m138k-swapload.sh [COPIES]: swap.c uses 6.5 MiB, which swaps only on a machine of 8 MiB. Run enough copies at once to
# swap whatever the RAM is, and judge them (docs/system/console138k.md, B7). A copy that reports "swap was used" as bad
# is not a failure here: one of all copies must have written to swap.
dir=$(dirname "$0")
swap=${SWAP:-$dir/swap}
tmp=${TMPDIR:-/tmp}
mem=${MEM:-$(sysctl -n hw.physmem)}
n=${1:-$((mem / 6815744 + 4))}
swapctl -A 2>/dev/null
echo "$n copies"
i=0
while [ $i -lt $n ]; do
	$swap > $tmp/swapload.$i 2>&1 &
	i=$((i + 1))
done
wait
bad=0
used=0
i=0
while [ $i -lt $n ]; do
	f=$tmp/swapload.$i
	grep '^SWAP ' $f > /dev/null || { echo "copy $i did not finish"; bad=1; }
	if grep '^BAD ' $f | grep -v 'swap was used'; then echo "copy $i: wrong"; bad=1; fi
	w=$(sed -n 's/^pages written to swap: //p' $f)
	[ "${w:-0}" -gt 500 ] && used=$((used + 1))
	rm -f $f
	i=$((i + 1))
done
echo "$used of $n copies saw pages written to swap"
[ $used -gt 0 ] || { echo "nothing was swapped"; bad=1; }
[ $bad -eq 0 ] && echo "SWAPLOAD PASSED" || { echo "SWAPLOAD FAILED"; exit 1; }
