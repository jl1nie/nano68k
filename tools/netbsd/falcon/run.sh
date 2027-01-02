#!/bin/bash
# run.sh RELEASE_DIR KERNEL RAM_BYTES IMAGE SECONDS EMUTOS_1024K.img: boot in Hatari as a
# 16 MHz Falcon and print what the workload wrote to the log partition. Run in a
# container with hatari and the m68k binutils, with this directory at /t.
set -e
v=$1 kernel=$2 ram=$3 image=$4 limit=$5 tos=$6
mkdir -p /g/AUTO; cp $v/loadbsd.ttp /g/LOADBSD.TTP; cp $v/$kernel /g/NETBSD
a="-a -S $ram NETBSD"; printf '.byte %d\n.ascii "%s"\n.byte 0\n' ${#a} "$a" > /tmp/args.inc
cd /tmp; m68k-linux-gnu-as -m68030 -I/tmp -o a.o /t/auto.S; m68k-linux-gnu-objcopy -O binary a.o a.bin
python3 -c "
import struct; b = open('/tmp/a.bin','rb').read()
open('/g/AUTO/GO.PRG','wb').write(struct.pack('>HIIIIIIH',0x601a,len(b),0,0,0,0,0,1)+b)"
cp --sparse=always $image d.img
log=$(python3 -c "import struct; print(struct.unpack_from('>I', open('/tmp/d.img','rb').read(512), 0x1c6+24+4)[0])")
export SDL_VIDEODRIVER=dummy SDL_AUDIODRIVER=dummy HOME=/tmp
# Without the cycle-exact mode the emulator runs a constant 0.92 million instructions
# per guest second, so guest times give instruction counts, not hardware times.
hatari --machine falcon --dsp none --mmu on --memsize 14 --tos $tos --harddrive /g \
  --ide-master /tmp/d.img --ide-swap 0=off --sound off --fast-forward on --frameskips 5 \
  --monitor vga --confirm-quit off --cpu-exact off --compatible off > /tmp/h.log 2>&1 &
pid=$!; end=$(( $(date +%s) + limit )); rc=1
while kill -0 $pid 2>/dev/null && [ $(date +%s) -lt $end ]; do
  sleep 2; dd if=d.img bs=512 skip=$log count=600 2>/dev/null | tr -d '\0' > log.txt
  if grep -q WORKDONE log.txt; then rc=0; break; fi
done
kill $pid 2>/dev/null || true; cat log.txt; exit $rc
