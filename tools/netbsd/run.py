#!/usr/bin/env python3
"""run.py MEM KERNEL IMAGE [--plugin icount.so] [--cmd COMMAND] [--timeout S]

Boot NetBSD/virt68k in QEMU, log in as root and run COMMAND, or the workload in
/root/w.sh. Prints the console. The image is not modified."""
import argparse, os, select, subprocess, sys, time
a = argparse.ArgumentParser()
for x in ('mem', 'kernel', 'image'): a.add_argument(x)
a.add_argument('--plugin'); a.add_argument('--cmd'); a.add_argument('--timeout', type=float, default=60)
a = a.parse_args()
# The virtio driver allocates memory per queue entry. The default queue of 256 costs
# more than 10 MB and would be mistaken for NetBSD's own needs.
disk = 'virtio-blk-device,queue-size=32,discard=off,write-zeroes=off,indirect_desc=off,drive=r'
cmd = ['qemu-system-m68k', '-M', 'virt', '-cpu', 'm68040', '-m', a.mem, '-nographic', '-monitor', 'none',
       '-serial', 'stdio', '-kernel', a.kernel, '-append', 'root=ld0a', '-device', disk,
       '-drive', f'if=none,id=r,format=raw,snapshot=on,file={a.image}']
if a.plugin: cmd += ['-plugin', a.plugin]
p = subprocess.Popen(cmd, stdin=subprocess.PIPE, stdout=subprocess.PIPE, stderr=subprocess.STDOUT)
buf, pos, t0 = '', 0, time.time()

def until(patterns, limit):
    global buf, pos
    end = time.time() + limit
    while time.time() < end:
        for x in patterns:
            i = buf.find(x, pos)
            if i >= 0:
                pos = i + len(x); return x
        if select.select([p.stdout], [], [], 0.5)[0]:
            b = os.read(p.stdout.fileno(), 65536)
            if not b: return None
            s = b.decode('latin1').replace('\r', ''); buf += s; sys.stdout.write(s)

def step(name, patterns, limit):
    r = until(patterns, limit)
    print(f'\n@@ {name}: {(r or "TIMEOUT").strip()} at {time.time()-t0:.1f}s', flush=True)
    return r

def say(s): p.stdin.write((s + '\r').encode()); p.stdin.flush()

ok = step('boot', ['login: ', '] panic: '], a.timeout) == 'login: '
if ok:
    say('root'); ok = step('shell', ['# '], 20)
if ok:
    if a.cmd: say(a.cmd + '; echo WORK""DONE')
    else: say('swapctl -a /swapfile; sh /root/w.sh')
    ok = step('work', ['\nWORKDONE\n'], a.timeout)
p.terminate(); p.wait(); sys.stdout.write(p.stdout.read().decode('latin1'))
sys.exit(not ok)
