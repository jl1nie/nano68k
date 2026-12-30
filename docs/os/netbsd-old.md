# Older NetBSD releases in 8 MiB

Follow-up to [NetBSD 11.1 in 8 MiB](netbsd-8mib.md).

**Answer, 2026-12-30: NetBSD 1.6.2 is the release for the Nano.** With its
stock kernel it completes the test workload in 7.75 MiB without swapping, and a
command costs about one eighth of the instructions it needs in 11.1. The
[hardware specification](../system/nano.md) builds on this decision.

Everything here is emulation or an estimate. Nothing ran on nano68k RTL.

## Method

Hatari 2.5.0 emulating an Atari Falcon: 68030 with MMU, no FPU, IDE disk, EmuTOS
1.4 as firmware. This is closer to the Nano than the 68040 used for 11.1. Kernels and
userland are the official NetBSD/atari binaries (checksums verified), 32 MiB swap
partition. The boot loader limits the memory the kernel may use, so any size can be
tested. "Bare" means that only init and a script run, with no start-up services.

The workload is a recursive listing, a gzip and 20 commands. It has no awk step, unlike
the one for 11.1, so the two workloads are not identical. **awk does not work on stock
1.6.2 without an FPU**; see [the build report](netbsd-1.6.2-build.md) for the fault and
its fix.

## Memory, bare system

| Memory | 1.5.3 free / swap in use | 1.6.2 free / swap in use |
|---|---:|---:|
| 3 MiB | 0.1 MiB / 0.7 MiB | - |
| 4 MiB | 0.4 MiB / 0.3 MiB | does not start |
| 5 MiB | 0.3 MiB / 0 | swaps 0.6 MiB; not run to the end |
| 6 MiB | 1.3 MiB / 0 | 0.3 MiB / 0.3 MiB |
| 7.75 MiB (8 MiB less a 1120x832 two-bit frame) | 2.9 MiB / 0 | 0.4 MiB / 0 |
| 8 MiB | 3.2 MiB / 0 | 0.4 MiB / 0 |

Values are from the end of the workload; free memory excludes reclaimable cache. The
stock 1.6.2 Falcon kernel is 2.3 MB and full of drivers. The luna68k GENERIC kernel of
the same release is 1.05 MB, so a Nano kernel should free about 1 MiB more. With all
start-up scripts, 1.6.2 has 0.7 MiB free and 0.2 MiB swapped at 8 MiB. X11 was not
measured.

## Speed

This emulator mode runs a constant 0.92 million instructions per guest second (four
different loads agreed to about 1%), so guest time was converted to instructions. The
Nano column uses the same assumption as the 11.1 report: 16.2 MHz, 8 to 16 cycles per
instruction, no disk time.

| | 11.1 | 1.5.3 | 1.6.2 | 1.6.2 on the Nano |
|---|---:|---:|---:|---:|
| /bin/ls / | 3.1 M | 0.44 M | 0.37 M | 0.2 to 0.4 s |
| Full start-up scripts | 970 M | 262 M | 276 M | 2 to 5 minutes |
| Start to a bare system | 126 M | 6 M | 6 M | 3 to 6 s |

The 11.1 figures for the two start-up rows include the kernel's own start and the
login; the others count from the clock being set to the start of the local script. Most
of the full start-up is about 60 service scripts at 3 s each, which can be cut.

**Floating point is slow without an FPU.** In 1.5.3 an awk loop took 40 ms per
iteration with the kernel's FPU emulation and about 6 ms with an FPU. awk always uses
floating point. Programs for the Nano should avoid it or be built with soft float.

## Choosing between 1.5.3 and 1.6.2

1.5.3 is smaller, but its source has no build.sh and predates ELF on this port. 1.6.2
has build.sh and a small 68030 port to follow, luna68k, with about 13,000 lines of
machine-dependent code. It has since been
[built on a current host](netbsd-1.6.2-build.md). Neither release has had security fixes for about twenty years: use a
trusted network only.

## Hardware needs, from the 1.6.2 luna68k source

- TC 82C0AA00: SRP enabled, 4 KiB pages, 10+10 bits. The same value as 11.1.
- PTESTR level 7, PLOADW, PMOVE and PFLUSHA in the port's own assembly.
- Interrupts for clock, serial and disk; bus errors distinct from MMU faults.
- F-line exceptions good enough for the kernel's FPU emulator.

These agree with the 11.1 list, so the hardware work does not depend on the choice.

## Reproduction

tools/netbsd/falcon holds the image builder, the workload and the runner. Use a
container with hatari, makefs, python3 and the m68k binutils, mount that directory at
/t, and put base.tgz, etc.tgz, the kernel and loadbsd.ttp in one directory:

    bash /t/image.sh /rel /tmp/disk.img netbsd-FALCON bare
    bash /t/run.sh /rel netbsd-FALCON 8126464 /tmp/disk.img 85 /emutos/etos1024k.img

Emulating a TT030 did not work: Hatari does not return the bus error the kernel uses
to tell a TT from a Hades, and its SCSI DMA then stalled.
