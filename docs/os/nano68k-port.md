# NetBSD 1.6.2 port nano68k

Step 4 of the [Nano hardware specification](../system/nano.md): the kernel for the
Nano system. The registers and boot information it uses are specified there.

## Source

`os/netbsd/nano68k/make-port.sh SRC` creates `sys/arch/nano68k` in an unpacked 1.6.2 source
tree. It copies luna68k, renames it, drops the LUNA drivers, applies `port.patch`
and adds our own files from `files/`. Only the patch contains NetBSD text, which
stays under the licences of the files it changes; the repository holds no copy of NetBSD. The [FPU emulator from 11.1](netbsd-1.6.2-build.md)
is required.

| File | Contents |
|---|---|
| `nanoreg.h` | Registers and boot information |
| `clock.c` | 50 Hz clock, `microtime` and `delay` from the cycle count |
| `nsio.c` | Serial tty and console, major 7 as on luna68k |
| `sdcard.c` | SD card, attached as the machine-independent disk `ld`, majors 2 (block) and 8 (character) |
| `mainbus.c` | Fixed device list |
| `NANO68K` | Kernel configuration |

## Behavior

- **Start.** The kernel is linked at C000 and entered by the boot ROM with the MMU off. It
  copies the boot information, and stops with progress code 7F if the magic number or
  version is wrong. It treats the CPU as a 68030 without an FPU.
- **Clock.** Each interrupt runs `hardclock` once per 20 ms that has passed on the cycle count, so
  missed ticks do not lose time. `microtime` adds the cycles since the last tick. At boot
  the time comes from the root file system.
- **Serial.** 8N1 only. The console starts at 115200 and any speed the divisor allows
  can be set. The interrupt stores input in a 1024-byte buffer and a software interrupt
  passes it to the tty, because at 115200 baud a byte comes every 87 us, sooner than
  the tty code can take it. Framing errors reach the tty; lost input is logged.
- **SD card.** The driver starts the card itself and does not rely on state left by the ROM. It
  reads the capacity from the CSD. One block is moved per interrupt. After each write it
  asks for the card's status (CMD13). A block fails after three attempts, the last one
  after starting the card again; a failure or a one-second timeout reaches the caller
  as EIO. No bad block is reported as good.
- **FPU.** Vector 11 in user mode calls the emulator. As on other ports without an FPU, a
  signal handler that uses floating point changes the registers of the interrupted code:
  1.6.2 saves them around a handler only if there is an FPU.
- **Faults.** A fault of a read-modify-write instruction counts as a write. The kernel
  does not probe addresses.
- **Disk layout.** NetBSD label in sector 0, boot image from sector 8, partitions from
  sector 4096.

## Tests

`scripts/check-netbsd.sh` boots the kernel on the simulated system: CPU, MMU, SDRAM
controller, devices and a card with a small FFS root made from the official 1.6.2
binaries. It requires:

1. all devices attach, with the capacity of the card;
2. root mounts and `init` offers a single-user shell;
3. commands typed on the serial line work: a file written, synced and read back, a
   floating-point result, and a time that agrees with simulated time;
4. `fsck_ffs` finds the file system consistent, and the written file is on the card image;
5. `reboot` restarts the whole system, which boots again;
6. a CRC error, a bad token, a rejected write, a failed programming and a silent card each
   give the specified retry or EIO;
7. `regress.c`, a user program without libc, passes: TAS and CAS on copy-on-write pages, stores
   and MOVEM across new pages, load, store and TAS restarted after a signal handler supplied the
   page, protection of pages, text and registers, illegal and privileged instructions,
   division by zero, and FPU results, also in three processes at once.

Memory timing in these runs is approximate: a [simple model](../../sim/fast_memory.sv) replaces the
SDRAM controller, whose own tests are elsewhere.

    FPE_SETS=SETS_11.1 tools/netbsd/release-1.6.2/build.sh SETS_DIR WORK_DIR
    os/netbsd/nano68k/build.sh WORK_DIR BASE.tgz card.img
    scripts/check-netbsd.sh ../mini card.img

`card.img` holds a small test root without start-up scripts. To write it to a real card, use
`dd`; nothing has been tried on hardware yet.

## Results

**2026-12-31, simulation only.** All tests above pass: the shell session with a 16.2 MHz CPU
clock, card errors and `regress.c` with 20.25 MHz.

| | |
|---|---|
| Kernel | 646,537 bytes text, 19,844 data, 112,180 bss; 666 KB on the card |
| Free memory after start, of 8 MiB | 6.2 MB |
| From reset to "starting", with a shortened RAM test | 1.3 s |
| From there to root mounted | about 1 s |
| Shell prompt | 7.4 s after reset; `init` waits for most of that |
| `dd` of 398 KB to a new file, 8 KB blocks | 337 KB/s, partly buffered |

Times are simulated time at 16.2 MHz with approximate memory timing, not measurements on hardware.

Bringing the kernel up showed two defects in the port:

- FPU instructions went to the illegal-instruction handler, because locore.s did not
  see the FPU_EMULATE option. `sh` and `init` use them and failed.
- Input at full speed lost characters, and the message about it lost more. Input is now
  buffered as described above.

As a control, a kernel with the original WRFAULT macro was run once at 16.2 MHz. `regress.c`
printed nothing, not even its first check, a TAS on a copy-on-write page, before the run
was stopped at 9.5 s; with the corrected macro all checks had passed by 8.9 s. The place where it
hung was not traced.

Not tested: the normal start-up scripts and multi-user operation, swapping, long runs, crash dumps, the
network code, and anything on hardware. There is no framebuffer driver yet. The card
driver has only met our card model.
