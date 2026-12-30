# Building NetBSD 1.6.2 on a current host

Follow-up to [Older NetBSD releases in 8 MiB](netbsd-old.md), which named the build as
the main open risk.

**Answer, 2026-12-30: it builds, and the result runs.** The original compiler (gcc
2.95.3), assembler and linker build in a 32-bit Debian 12 container with a small patch.
The release has a serious FPU emulation fault, which has a tested fix.

## Results

| Kernel | Text + data + bss | Check |
|---|---:|---|
| luna68k GENERIC, unmodified | 1,046,337 bytes | official kernel: 1,046,543; data and bss equal |
| luna68k NANO, reduced | 862,699 bytes | built only |
| atari FALCON | 2,297,367 bytes | boots in Hatari with 7.75 MiB and runs commands |
| atari FALCON with the 11.1 FPU emulator | 2,304,555 bytes | the same, and passes the FPU checks below |

A disassembly of our luna68k GENERIC and the official one has the same 250,277 lines.
About 20 of them differ, nearly all in the addresses of strings. Sizes
change by a few bytes with the build path, which is stored in the kernel. The luna68k
kernels have **not been run**: there was no usable emulator. The FALCON kernel exercises the
same compiler and the shared 68030 code.

## Changes for the host

host.patch changes build tools only, not the kernel:

- make skipped the first two entries of every directory, assuming they were "." and
  "..". On current file systems it lost two real files.
- Names that clash with getline() in current C libraries.
- C that newer compilers reject in obstack.h and gas.
- Fortran, C++, Objective-C, manual pages and the Sun label tool are left out.

## FPU emulation

The Nano has no FPU, and 1.6.2 user programs use FPU instructions: awk, printf with
%f, bc and sleep with fractions. On an emulated Falcon without an FPU:

| | Stock 1.6.2 | 1.6.2 with the 11.1 emulator |
|---|---|---|
| awk 1/3 | 0 | 0.333333 |
| awk printf "%.3f" of 1.5 | abort | 1.500 |
| printf %.3f 1.25 | 0.000 | 1.250 |
| sleep 0.5 | hangs | works |
| exp, sin, cos, atan2 | not implemented; returns a wrong value | correct |

With the 11.1 emulator, arithmetic, square root, exp, log, sin, cos and atan2 agreed
with the emulated 68882 in all 15 printed digits. 1.5.3 gets 1/3 right but also returns
wrong values for exp and sin.

The exact fault in the old emulator was not found. m68k/ieee.h gives EXT_FRACBITS as 112
instead of 64, which the new emulator needs corrected, but correcting it alone did not
repair the old one.

This matters because the faults are silent: a program gets a wrong number, not an
error. The replacement comes from the NetBSD 11.1 source set, which the build script
reads; it is not copied into this repository. fpe.patch adapts it to 1.6.2.

## What the port still needs

- luna68k catches FPU exceptions but never calls the emulator: on a 68030 it stops the
  program. A Nano port must add the call, as atari has, and must start without an FPU.
  FPU_EMULATE in NANO therefore has no effect yet.
- Drivers for the Nano's timer, serial port, disk and frame buffer in place of LUNA's.
- Userland was not built from source; the official binaries were used.

## Reproduction

    tools/netbsd/release-1.6.2/build.sh SETS_DIR WORK_DIR
    FPE_SETS=SETS_11.1 tools/netbsd/release-1.6.2/build.sh SETS_DIR WORK_DIR atari FALCON

A run from the original archives took 1.4 minutes for the tools and three kernels on a
24-thread PC. Use a new WORK_DIR when changing FPE_SETS.
