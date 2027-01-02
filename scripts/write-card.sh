#!/bin/bash
# write-card.sh IMAGE /dev/DEVICE: write a card image to an SD card in a reader and read it back. Everything on the
# card is lost. The target must be named; it is shown, and the name must be typed again before anything is written.
# Run with sudo. If IMAGE's directory has a SHA256SUMS that lists it, the image must match.
set -euo pipefail
stop() { echo "STOP: $*" >&2; exit 1; }
[ $# = 2 ] || { echo "usage: sudo write-card.sh IMAGE /dev/DEVICE    (lsblk -o NAME,SIZE,TRAN,RM,MODEL shows the devices)" >&2; exit 2; }
img=$1; dev=$2
[ -f "$img" ] || stop "$img is no file"
[ -b "$dev" ] || stop "$dev is no block device"
[ "$(lsblk -dno TYPE "$dev" | tr -d ' ')" = disk ] || stop "$dev is not a whole disk"
echo "Target:"
lsblk -o NAME,SIZE,TYPE,TRAN,RM,MODEL,SERIAL,FSTYPE,LABEL,MOUNTPOINTS "$dev"
tran=$(lsblk -dno TRAN "$dev" | tr -d ' '); rm=$(lsblk -dno RM "$dev" | tr -d ' ')
[ "$tran" = usb ] || [ "$tran" = mmc ] || [ "$rm" = 1 ] || stop "$dev is neither on USB, an SD slot nor removable"
! lsblk -no MOUNTPOINTS "$dev" | grep -q . || stop "$dev or a partition of it is mounted"
n=$(stat -c %s "$img")
[ $((n % 1048576)) = 0 ] || [ $((n % 524288)) = 0 ] || stop "$img is no multiple of 512 KiB"
[ "$(lsblk -bdno SIZE "$dev")" -ge "$n" ] || stop "the card is smaller than the image"
sum=$(sha256sum < "$img" | cut -d' ' -f1)
sums=$(dirname "$img")/SHA256SUMS
if [ -f "$sums" ]; then
  want=$(awk -v f="$(basename "$img")" '$2 == f { print $1 }' "$sums")
  [ -z "$want" ] || [ "$want" = "$sum" ] || stop "$img differs from $sums"
fi
echo "Image: $img, $n bytes, sha256 $sum"
[ "$(id -u)" = 0 ] || stop "checks passed; run again with sudo to write"
read -r -p "Everything on $dev is lost. Type $dev to write: " answer
[ "$answer" = "$dev" ] || stop "not confirmed"
dd if="$img" of="$dev" bs=512K oflag=direct conv=fsync status=progress
got=$(dd if="$dev" bs=512K count=$((n / 524288)) iflag=direct status=none | sha256sum | cut -d' ' -f1)
[ "$got" = "$sum" ] && echo "OK: written and verified" || stop "read-back differs"
