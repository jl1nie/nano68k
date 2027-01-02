#!/usr/bin/env python3
"""events.py KERNEL IMAGE SCRIPT PLUGIN OUT [MEM]: run a tb_virt script in QEMU and write the events of each phase as JSON.
The seconds are the estimate described in docs/system/m138k.md, at 25 MHz."""
import json, os, re, select, signal, subprocess, sys, time
kernel, image, script, plugin, out = sys.argv[1:6]
mem = sys.argv[6] if len(sys.argv) > 6 else "32M"
p = subprocess.Popen(["qemu-system-m68k", "-M", "virt", "-cpu", "m68040", "-m", mem, "-nographic", "-monitor", "none", "-serial", "stdio",
    "-icount", "shift=7,sleep=off", "-kernel", kernel, "-append", "root=ld0a", "-plugin", plugin, "-device",
    "virtio-blk-device,queue-size=64,discard=off,write-zeroes=off,indirect_desc=off,drive=r",
    "-drive", f"if=none,id=r,format=raw,snapshot=on,file={image}"], stdin=subprocess.PIPE, stdout=subprocess.PIPE, stderr=subprocess.PIPE)
buf = {p.stdout: "", p.stderr: ""}; pos = {p.stdout: 0, p.stderr: 0}
def wait(f, pattern, limit=float(os.environ.get("LIMIT", 900))):
    end = time.time() + limit
    while time.time() < end:
        m = re.compile(pattern).search(buf[f], pos[f])
        if m: pos[f] = m.end(); return m
        for g in select.select(list(buf), [], [], 1)[0]:
            b = os.read(g.fileno(), 65536)
            if not b: sys.exit("QEMU ended\n" + buf[p.stdout][-800:] + buf[p.stderr][-800:])
            buf[g] += b.decode("latin1").replace("\r", "")
    sys.exit(f"no {pattern}\n" + buf[p.stdout][-800:])
last, phases = {}, []
for l in open(script).read().split("\n"):
    cmd, _, arg = l.partition(" ")
    if cmd == "expect": wait(p.stdout, re.escape(arg))
    elif cmd == "send": time.sleep(0.05); p.stdin.write((arg + "\r").encode()); p.stdin.flush()
    elif cmd == "mark":
        p.send_signal(signal.SIGRTMIN + 3)
        now = {k: int(v) for k, v in re.findall(r"(\w+)=(\d+)", wait(p.stderr, r"@@ events .*\n").group())}
        phases.append((arg, {k: v - last.get(k, 0) for k, v in now.items()})); last = now
open(out + ".console", "w").write(buf[p.stdout]); json.dump(phases, open(out, "w")); p.terminate(); p.wait()
for n, e in phases: print(f"{n:14} {(6.92 * e['block'] + 36.99 * (e['imiss'] + e['dmiss'])) / 25e6:7.2f} s", " ".join(f"{k}={v}" for k, v in e.items()))
