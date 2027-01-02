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
| `fb.c` | Text on the display |
| `input.c`, `hidkbd.h` | [Keyboard and mouse](../system/input138.md#kernel-devinput0), `/dev/input0`, major 10; key tables, also used by Xnano |
| `mainbus.c` | Fixed device list |
| `NANO68K` | Kernel configuration |

## The same port on the 138K

2026-12-31. **Status: chosen for the 138K; passes in simulation, no real board yet.** Kernel configuration `N138`, option `NANO138`;
without the option nothing changes for the Nano. Devices: [138K devices](../system/m138k-devices.md).

- **Start.** Entered by the 138K's boot ROM. The kernel ignores the boot record: it takes clock and RAM size from the control registers and stops with
  progress code 7F if the machine ID there is wrong. CPU, MMU and FPU are a 68040's, with Motorola's FPSP for what the FPU leaves to software.
- **Memory map.** Supervisor accesses to FF000000 and above go to the devices untranslated, uncached and in order. All else is translated; user programs keep
  their whole address space. Page and segment tables are never cached; other RAM is copyback.
- **Levels.** Timer 6, serial port 5, SD card 3, as wired. `splbio` blocks 3, `spltty` 5, `splclock` 6.
- **Clock.** Each alarm is set from the one before, so late ticks are made up. Time comes from the nanosecond counter.
- **SD card.** `sdhost.c` instead of `sdcard.c`: native mode, four lines, DMA straight to the buffer. A request is one command of up to 128 blocks and one or two
  interrupts. Before each transfer the pages of the buffer are written back and dropped from the data cache, and dropped again after a read. A
  buffer that does not start on a cache line goes through one that does. Retries and errors as below, but for the whole request.
- **Display.** As on the Nano, with the 512 KiB at FF800000: the kernel uses them through the transparent translation, `mmap` gives the same addresses, uncached.
- **Accepted when** it starts from the card in the whole-system simulation, passes `regress`, `swap` and a file check, and the Nano's kernel is
  unchanged. Then the same commands are timed on both systems.

Results in the whole-system simulation, 25 MHz, memory latency 16 clocks, scripts in sim/ap040:

- `n138-start.txt`, 32 MiB of RAM: devices at 0.86 s, shell at 5.3 s, second `ls /` 0.1 s, a copied file compares equal, FPU result right, clean `fsck`, and
  `reboot` returns to the boot ROM. PASS.
- `regress` and `swap`, 8 MiB of RAM: all checks pass; swapping from 9.8 to 27.2 s; no bus errors.
- `n138-fault.txt`, 8 MiB: swapping while the card rejects a write, gives a bad response, a bad CRC, no response, and data that never comes. All five are reported and
  retried, every word checked afterwards, PASS.
- Complete installation with all standard services (`full-root.sh`), 32 MiB: login prompt at 44.9 s, login 2.8 s, second `ls /` 0.09 s, `ps -ax` with `vmstat -s` 0.7 s.
- The same installation, repeated with the latest kernel and the display on: passes with 0 bus errors. Login prompt at 45.2 s, login 2.9 s, second `ls /` 0.09 s, restart at 71.7 s. `ps -ax` and `vmstat -s`
  now take 1.6 s and 1.3 s (before 0.7 s and 0.5 s). Both print many lines, which the CPU now also draws on the screen; that this is the cause was not measured.
- The first version translated instruction fetches from FFxxxxxx transparently too. After a trap from a signal handler's return code on the
  user's stack, the CPU prefetched there as supervisor and reached the bus, 4 times in `regress`. Now only data is transparent, and it no longer happens.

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
- **Display.** The screen shows what the serial console sends, kernel messages and programs alike,
  as a VT100 of 160 columns and 45 rows: 1280x720, one bit per pixel, 8x16 font. Input stays
  on the serial port. The driver takes the top 256 KiB of RAM; a kernel without `fb0` keeps them.
  A software interrupt draws, so drawing never delays serial input. When 1 KiB waits
  to be drawn, output of programs waits too; kernel messages then appear on the serial port
  only. Scrolling moves the start address through the framebuffer memory; the screen is
  copied only once per 57 lines. There is no `/dev/ttyE0` yet.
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
- **Keyboard and mouse.** Both kernels: [`/dev/input0`](../system/input138.md#kernel-devinput0), typing on the console while it is
  closed, and the sysctl `machdep.keyboard`, set with `/sbin/kbd` (`kbd.c`, installed by `build.sh` into both roots). On an installed system make the node with
  `mknod /dev/input0 c 10 0; chmod 600 /dev/input0`.
- **Picture.** [`/sbin/fbshot`](../host/README.md#the-picture-as-text) (`fbshot.c`, installed the same way) reads
  [`/dev/fbview`](xserver.md#kernel-interface-devfb0). On an installed system make the node with `mknod /dev/fbview c 9 1; chmod 600 /dev/fbview`.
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
   division by zero, and FPU results, also in three processes at once;
8. swap: `swap.c` fills 6.5 MiB, more than is free, checks every word in both directions, then
   shares it with a child while both check and the child changes some pages. The counters
   must show pages written to and read from swap;
9. swap that cannot be read: the program gets a signal, never wrong data;
10. display: after a session that scrolls, wraps and moves the cursor, the framebuffer at the
   address in the video registers shows the last 45 lines of the serial output;
11. a normal start, run separately with `scripts/check-netbsd-full.sh`: the complete official base and etc
   sets, default services, login on the serial line, commands, `shutdown` to single user
   and a clean `fsck_ffs`.

Memory timing in these runs is approximate: a [simple model](../../sim/fast_memory.sv) replaces the
SDRAM controller, whose own tests are elsewhere.

    FPE_SETS=SETS_11.1 tools/netbsd/release-1.6.2/build.sh SETS_DIR WORK_DIR
    os/netbsd/nano68k/build.sh WORK_DIR BASE.tgz card.img ETC.tgz full.img
    scripts/check-netbsd.sh ../mini card.img
    scripts/check-netbsd-full.sh ../mini full.img

`card.img` holds a small test root without start-up scripts, `full.img` the complete base
and etc sets. The first check takes about an hour, the second about two and a half. To write it to a real card, use
`dd`; see [On the board](#on-the-board).

## Results

**2026-12-31, simulation only.** All tests above pass: the shell session with a 16.2 MHz CPU
clock, card errors and `regress.c` with 20.25 MHz; swap and the normal start are below.

| | |
|---|---|
| Kernel | 680,853 bytes text, 24,868 data, 112,744 bss; 706 KB on the card, 40 KB of it for the display |
| Free memory after start, of 8 MiB | 5.9 MB, after 256 KB for the picture |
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

Repeated 2026-12-31 after `fb.c` was split for the 138K: all six runs of `scripts/check-netbsd.sh` pass (session, card errors, regression program, display, swap,
unreadable swap), and all 45 lines on the screen agree with the serial output.

### Swap

`swap.c` used 6.5 MiB with 5.0 MiB free, alone and shared with a child. At 20.25 MHz it
wrote 3,138 pages to swap and read swap 3,648 times; every word was right. It took 67 s.

With the second MiB of the swap partition unreadable, the program got SIGSEGV at the first bad
page and the shell went on. A first attempt with one bad sector at the start of swap
never met it; the pages there probably belong to sleeping processes such as init. What happens when
init's own pages cannot be read was not tested. 1.6.2 never counts `pgswapin`, so tools
report 0 pages swapped in; the test uses `nswget`.

### Normal start

Official base and etc sets, default services, 16.2 MHz, run once:

| | |
|---|---|
| Login prompt after reset | 146 s |
| Running services | syslogd, inetd, cron |
| Free pages after login, of 1,813 managed | 200 (0.8 MiB), and no swap in use |
| `ls -lR /usr/share`, 3,056 lines | 43 s |
| `shutdown now` to the single-user prompt | about 42 s |
| `fsck_ffs -fn` afterwards | clean, 2,632 files |

The estimate from [emulation](netbsd-old.md) was 2 to 5 minutes. Most of the time goes to
about 60 service scripts, most of them for services that are off. The option
`rc_fast_and_loose=YES` gives the prompt after 124 s, but the start ended after inetd, without
cron. It is not used; the cause was not traced.

### Display

After the test session every pixel of the 1280x720 picture agrees with the serial output, across
150 scrolled lines, a line wrapped at column 160 and cursor movement. The picture is read
from memory at the address in the video registers; that the scanout circuit shows such memory
correctly, also while the address changes, is covered by `scripts/check-video.sh`.

| At 16.2 MHz | Without display | With display |
|---|---:|---:|
| Free memory at boot | 6,208 KB | 5,944 KB |
| 150 short lines from a shell loop | 1.9 s | 2.6 s |
| Reset to root mounted | 1.8 s | 2.2 s |

The normal start with the display, run once, reaches the login prompt after 148 s instead of 146. After login 91 of
1,741 managed pages are free (364 KB) instead of 200 of 1,813; no swap is in use.

The simulation does not model the memory cycles that the scanout takes from the CPU, so the
real slowdown is larger.

Not tested: long runs, crash dumps, the network beyond the loopback interface, and on hardware anything but the session below. The [X server](xserver.md) has its own document. The card
driver has met our card model and one real card.

### On the board

**2027-01-01, Tang Nano 20K at 16.2 MHz, single-user mode, card with the small X root.** The kernel finds the 32 GB card with
its right capacity, mounts root and gives a shell; swap is added; `dd` of 398 KB to a new file, 8 KB blocks: 323 KB/s. The copy was
not compared, as the small root has no `cksum`.

The first two kernels failed there, with "card does not start" and then "unknown capacity". The driver deselected the card
before the responses to CMD8 and CMD58 were read to their end, and this card then rejects the next command. A test
ROM showed both on the board, and that reading everything avoids it. The driver now does so, and tries a rejected
ACMD41 again. The card model now rejects the command in the same way; with it the old kernel fails in simulation as on the board.

That boot used a test ROM that takes a kernel over the serial port, writes it to the card, reads it back and starts it.
The corrected kernel then started with the normal ROM at 16.2 and 20.25 MHz, and after `reboot`; `fsck_ffs -fn` found the card clean after a session with X. Not tested on the board: the regression program, swap
under load, the multi-user start.
