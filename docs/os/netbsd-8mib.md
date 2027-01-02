# NetBSD in 8 MiB on the Nano

Question from the [NetBSD platform gate](../roadmap.md): can NetBSD run in the 8 MiB
of the Nano 20K, and what does the hardware need for it?

**Answer, 2026-12-30: memory is at the limit, and speed is the larger problem.**
NetBSD 11.1 with a reduced kernel reaches a login prompt and runs simple commands in
8 MiB with swap, but it pages heavily. By instruction count, a normal boot would take
about 8 to 16 minutes on the Nano. An older, smaller release should be measured before
the port is started.

Everything here is emulation or an estimate. Nothing ran on nano68k RTL.

## Method

QEMU 10.0.13, machine virt, NetBSD/virt68k 11.1 official binaries (checksums
verified), one disk, 24 MiB swap file, no network services. The reduced kernel is
tools/netbsd/NANO, built from the 11.1 sources. The workload is a recursive listing,
a gzip, 100 commands and an awk array. QEMU has no 68030 MMU, so a 68040 was
emulated; memory use should be close, but the page table layout differs.

The QEMU disk driver distorts the result. With its default queue the stock kernel
runs out of memory even at 24 MiB. All results below use a queue of 32, which still
costs about 0.8 MiB that real hardware would not need.

## Memory

| Kernel | Static size | Smallest memory that finished the workload |
|---|---:|---:|
| Stock GENERIC | 3.6 MB | 13 MiB; 12 MiB and below panic during start-up |
| GENERIC with maxusers 2 | 3.6 MB | 12 MiB; 10 and 11 MiB log in but do not finish in 60 s |
| Reduced NANO | 1.3 MB | see below |

The reduced kernel, four runs at each size from 7.75 MiB:

| Memory | Finished | Workload time on the PC |
|---|---:|---:|
| 6 MiB | no login prompt | - |
| 7 MiB | not finished in 60 to 70 s | - |
| 7.75 MiB (8 MiB less a 1120x832 two-bit frame) | 4 of 4 | 22 to 50 s |
| 8 MiB | 3 of 4 | 5 to 6 s |
| 8.25 MiB | 4 of 4 | 6 to 44 s |
| 9 MiB | 4 of 4 | 5 s |
| 10 MiB | 4 of 4 | 5 to 6 s |

Below 9 MiB the system is on the edge of thrashing. An earlier single 7.75 MiB run
also failed to finish in 60 s. Times come from a PC disk; SD card swap will be much
slower. At 8 MiB the kernel holds about 4.9 MiB: 1.8 MiB fixed and 3.1 MiB dynamic,
including the 0.8 MiB of the QEMU disk driver. About 3.2 MiB is left for programs. One start-up
job, services_mkdb, is killed because swap is enabled only after login here.
X11 clients and servers were not measured.

## Speed

Instructions counted in the emulator with 8 MiB:

| | Instructions | At 16.2 MHz, 8 to 16 cycles each |
|---|---:|---:|
| Kernel, init and login, no start-up scripts | 126 million | 1 to 2 minutes |
| Full start-up scripts to the login prompt | 970 million | 8 to 16 minutes |
| One /bin/ls | 3.1 million | 1.5 to 3 s |
| The same, statically linked | 2.3 million | 1.1 to 2.3 s |
| Idle, 100 Hz clock | 0.55 million per second | 27 to 54% of the CPU |

The cycle count per instruction is an **assumption**. Small loops that fit in the
[cache](../memory/cache.md) take 6 to 11 cycles; larger code should take more. Disk
time and emulation of a missing FPU come on top. A lower clock rate, static binaries
and a short start-up script are obvious savings.

## Hardware the port needs

Read from the NetBSD 11.1 m68k and virt68k sources for the 68030:

- MMU: TC 82C0AA00, that is supervisor root pointer enabled, 4 KiB pages, two levels
  of 10 bits. Our MMU accepts only 80C0AA00 and ignores the SRP.
- PTESTR at levels 0 and 7 with the result in the PSR, used by the bus error handler.
- PFLUSHA, PFLUSH by function code, and PFLUSH by function code and address. Ours has
  PFLUSHA only.
- TT0 and TT1. Present in our MMU.
- External bus errors, distinguished from MMU faults.
- Interrupts: a clock, console and disk. CAS, TAS and MOVES are used by the kernel.
- No FPU: user programs contain FPU instructions, so the kernel must emulate them
  (FPU_EMULATE) through correct F-line exceptions.
- A disk for root and swap.

## Options

1. **Measure an older NetBSD release first** (recommended; done, see
   [older releases](netbsd-old.md)). Releases of the 1.x era
   listed 4 to 8 MB as usable on m68k. They need an emulated machine they support.
2. Keep 11.1 with the reduced kernel, static programs and a minimal start-up script.
   Workable as a demonstration, slow in use.
3. Use the Nano for a monitor and a light environment, and run NetBSD on the 138K
   with 16 MiB or more. The hardware list above is needed there too, except that the
   AP68040 brings its own MMU.

## Reproduction

Inside a container with qemu-system-misc 10, makefs and python3:

    tools/netbsd/image.sh SETS_DIR root.img full
    tools/netbsd/run.py 8M netbsd-NANO root.img
    tools/netbsd/run.py 8M netbsd-NANO root.img --plugin ./icount.so --cmd 'ls /'

Build the kernel by copying NANO to sys/arch/virt68k/conf and running build.sh with
"-U -u -m virt68k tools" and then "kernel=NANO". Compile icount.c as a shared object
against QEMU's qemu-plugin.h.

Memory guidance in older NetBSD notes:
[mac68k](https://ftp.riken.jp/NetBSD/NetBSD-current/src/distrib/notes/mac68k/hardware),
[mvme68k](https://nxr.netbsd.org/raw/src/distrib/notes/mvme68k/hardware?r=1.10).
