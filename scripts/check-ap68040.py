#!/usr/bin/env python3
"""Judge the memory images left by check-ap68040.sh: DIRECTORY SNIPPETS ADDR2LINE.
CONFIGS: the fault sweep's configurations that ran, if not all (check-netlist040.sh)."""
import collections, os, re, struct, subprocess, sys

D, count, addr2line = sys.argv[1], int(sys.argv[2]), sys.argv[3]
AB, CD = 0x01011000, 0x01019000
errors = 0

def error(text):
    global errors
    errors += 1
    if errors <= 40:
        print("FAIL", text)

def longs(d, at, n):
    return struct.unpack(">%dI" % n, d[at:at + 4 * n])

def load(tag):
    end = re.search(r"^END.*", open(f"{D}/{tag}.log").read(), re.M)
    if not end:
        error(f"{tag}: the simulation did not end")
        return {}, None
    return {k: int(v) for k, v in re.findall(r"(\w+)=(\d+) ", end.group())}, open(f"{D}/{tag}.mem", "rb").read()

for slow in ("", "-slow"):
    end, d = load(f"check-0{slow}")
    if d:
        total, failed = longs(d, 0x7000, 2)
        if not end["done"] or end["protocol"] or end["ordered"] != 128 or total != 245:
            error(f"check-0{slow}: {total} checks, {end}")
        for i in range(min(failed, 255)):
            at, want, got = longs(d, 0x18000 + 16 * i, 3)
            where = subprocess.run([addr2line, "-e", f"{D}/checks.elf", hex(at)], capture_output=True, text=True).stdout
            error("checks.S:%s want %x got %x" % (where.strip().split(":")[-1], want, got))
        print(f"check-0{slow}: {total} checks, {failed} failed")
    for m in "123":
        end, d = load(f"check-{m}{slow}")
        if end.get("done") or not end.get("halted") or end.get("protocol"):
            error(f"double fault {m}{slow}: {end}")

# fpu.S: the FPU's frames, restored exceptions and faulting stores (tools/ap68040/fpu.patch)
for tag in ("fpu", "fpu-slow") if os.path.exists(f"{D}/fpu.hex") else ():     # (not in check-netlist040.sh)
    end, d = load(tag)
    if d:
        total, failed = longs(d, 0x7000, 2)
        if not end["done"] or end["protocol"] or total != 61:
            error(f"{tag}: {total} checks, {end}")
        for i in range(min(failed, 61)):
            at, want, got = longs(d, 0x18000 + 16 * i, 3)
            where = subprocess.run([addr2line, "-e", f"{D}/fpu.elf", hex(at)], capture_output=True, text=True).stdout
            error("fpu.S:%s want %x got %x" % (where.strip().split(":")[-1], want, got))
        print(f"{tag}: {total} checks, {failed} failed")

qemu = {}
if os.path.exists(f"{D}/qemu"):
    q = open(f"{D}/qemu", "rb").read()
    for i in range(longs(q, 0x7010, 1)[0]):
        qemu[longs(q, 0x1C000 + 8 * i, 2)] = longs(q, 0x100000 + 512 * i, 128)
clean = {}
for tag in os.environ.get("CONFIGS", "through copyback uncached trace half system").split():
    sum_ = collections.Counter()
    twice = set()
    for s in range(count):
        end, d = load(f"{tag}.{s}")
        if not d:
            continue
        v = longs(d, 0x7000, 19)
        if not end["done"] or end["protocol"] or v[6] != s + 1:
            error(f"{tag}, snippet {s}: {end}")
        for name, i in dict(runs=0, failed=1, faults=2, interrupts=3, traced=18).items():
            sum_[name] += v[i]
        if v[17]:
            twice.add(s)
        for i in range(min(v[1], 255)):
            r = longs(d, 0x18000 + 32 * i, 8)
            error("%s, snippet %d at %d, pages %x: code %x at %x, want %x got %x" % (tag, s, *r[1:5], *r[6:8]))
        pattern = d[0x7600:0x7780]
        for i in range(v[4]):
            key = longs(d, 0x1C000 + 8 * i, 2)
            raw = d[0x100000 + 512 * i:0x100200 + 512 * i]
            r = longs(raw, 0, 128)
            if clean.setdefault(key, r) != r:
                error(f"{tag}, snippet {key}: result depends on the configuration")
            for page in range(6):
                if raw[128 + 64 * page:192 + 64 * page] != pattern[64 * page:64 * page + 64] and not r[30] >> page + 2 & 1:
                    error(f"{tag}, snippet {key}: page {page} changed but is not marked modified")
    # A real 68040 completes such a MOVE from the frame. This one repeats it.
    if twice != {38, 39}:
        error(f"{tag}: device read twice in snippets {sorted(twice)}")
    print(f"{tag}: " + ", ".join(f"{sum_[k]} {k}" for k in ("runs", "faults", "interrupts", "traced", "failed")))
    if tag in ("copyback", "half", "system") and not sum_["interrupts"] or tag == "trace" and not sum_["traced"]:
        error(f"{tag}: no interrupts or traces")

for (s, off), r in sorted(clean.items()):
    if s == 12:       # QEMU damages other registers here; values computed by hand
        if (r[13], r[14], r[79]) != (AB - 4, CD - 4, 0x3E3F3853):
            error(f"BCD results at {off}")
    elif s == 32:     # QEMU has no CMP2 for the 68040
        if r[3] & 255 != 255 or r[4] & 255:
            error(f"CMP2 results at {off}")
    elif qemu:
        for j, (a, b) in enumerate(zip(r, qemu[s, off])):
            if j in (30, 31) or j == 17 and s in (35, 37) and a == b | 0x200:
                continue   # modified bits and device; QEMU does not report INEX2 of the last FMOVE
            if a != b:
                error(f"snippet {s} at {off}, word {j}: {a:x}, QEMU {b:x}")
print(f"{len(clean)} results " + ("agree with QEMU" if qemu else "NOT compared with QEMU"))
print("FAIL" if errors else "PASS", "AP68040 acceptance")
sys.exit(bool(errors))
