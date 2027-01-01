# X server on the Nano

`Xnano`: KDrive (TinyX) from the X sources of NetBSD 1.6.2, with a display and input layer of our
own. It runs on the [nano68k port](nano68k-port.md) of the kernel and works with the official 1.6.2
clients, such as xterm and twm.

## Kernel interface, /dev/fb0

Character device, major 9, minor 0, for root.

- One process can open it at a time; a second open gives EBUSY. Opening clears the picture and shows
  two bits per pixel. The console goes on over the serial port, but is not drawn.
- `FBIOSDEPTH` (int) selects 1 or 2 bits per pixel and clears the picture; other values give EINVAL.
- `mmap` gives the 256 KiB of framebuffer memory; the picture starts at offset 0, 1280x720, lines
  without padding, format in [scanout.md](../video/scanout.md).
- On the 138K, `mmap` at offset 0x100000 (`FBIO_REGS`) gives one page, the display's registers, if its STATUS says that BitBLT is built in; otherwise, and on the Nano, it fails.
  The circuit cannot reach memory outside the framebuffer, but the program can also change the display's other registers. The device is for root only.
- The last close, also when the process dies, clears the picture and brings the text display back
  at an empty screen.

## Server

- With depth 2, clients see images of 4 bits per pixel: the X protocol has no size of 2, and Xlib
  puts such pixels in the wrong order. The server converts when images come in and go out.
- 1280x720, StaticGray. `-screen 1280x720x2` (default) has four gray levels, `x1` is black and white.
- Keyboard: if standard input is a terminal, its characters become key presses of a US keyboard:
  printable characters, Control letters, Escape, Tab, Return, Backspace and the arrow keys.
  Control-backslash ends the server. The board has no keyboard connector yet.
- No pointer device. The pointer rests in the middle of the screen; XTEST or a window manager can move it.
- Extensions: SHAPE, BIG-REQUESTS, XC-MISC, XTEST. Fonts: the built-in "fixed" and "cursor", and
  font files.
- Local clients (Unix socket) and TCP. TCP is off with `-nolisten tcp`.

## BitBLT on the 138K

With the register page, solid fills and copies within the screen go to the [BitBLT circuit](../video/display138.md) through KDrive's acceleration hooks (kaa.c): two bits per pixel,
all planes, raster operations copy, XOR, AND, OR and those that reduce to them. Everything else, glyphs too, is drawn by the CPU after waiting for the circuit. The server says at its
start which of the two draws. Without the page, or with `XNANO_CPU` in the environment, the CPU draws everything; the same binary runs on both boards. The last close of /dev/fb0 waits
for a command still running before it clears the picture.

## Building

The server is built from `xsrc.tgz` of NetBSD 1.6.2 (MD5 e52572e7f911ca5952d025a2689760a9) with the
cross compiler of [release-1.6.2](../../tools/netbsd/release-1.6.2) and the libraries of the
official atari sets, which run on any m68k port. Neither X sources nor binaries are in this repository.

    os/netbsd/xnano/build.sh WORK_DIR SETS_DIR XSRC_DIR X_DIR     # the server and the test client
    os/netbsd/xnano/card.sh WORK_DIR SETS_DIR X_DIR OUT.img       # small system on a card image

`nano.c` is our display and input layer. `server.patch` changes the generic code: it had no entry for
two bits per pixel in the table of line lengths, read outside the table that expands
one-bit pictures (text, cursors, stipples) for 16 pixels per word, and now converts images as said above.

Licences: the server is linked from files under X Consortium and XFree86 licences, and similar ones of
their authors; each source file states its own. `server.patch` quotes a few lines of files by the X
Consortium and Keith Packard. Whoever distributes a built server must pass on those notices.

## Tests

`scripts/check-xserver.sh` starts the server on the simulated system from the serial console. It requires:

1. the server draws a test picture made by an X client, and every pixel is as computed from the
   requests, in both depths, and an image read back is the one that was sent;
2. xterm shows text typed on the serial line;
3. when the server ends, normally and by SIGKILL, the text display works again;
4. a second open of /dev/fb0 fails with EBUSY.

## Results

**2026-12-31, simulation only**, CPU at 16.2 MHz, 8 MiB, memory timing approximate. The memory cycles that
the scanout takes are not modelled, so hardware will be slower.

| | |
|---|---|
| Test picture, 1 and 2 bits per pixel | all 921,600 pixels as computed, images read back unchanged |
| xterm, 80x24, typed text with symbols and Control-C | all 24 rows as expected |
| Text display after Control-backslash, SIGTERM and SIGKILL | all 45 lines agree with the serial output |
| Second open of /dev/fb0 | EBUSY |
| Server program | 740 KB on the card |
| From starting the server until a client gets an answer | about 8 s |
| Until a shell runs in the first xterm | about 17 s |
| twm, two xterms, xclock and xcalc in single-user mode | no swap in use; xcalc needs between 36 and 57 s until its window is complete |
| xcalc alone | window with all buttons between 20 and 35 s after its start |

Where the time goes was not measured. `-noreset` saves only 0.4 s of it.

The bring-up found these faults, all fixed here: two bits per pixel was missing in the table of line lengths;
one-bit pictures were expanded with a missing table; images had the wrong pixel order for Xlib; and
the server closes standard input at its start, so no keys arrived.

Not tested: X after a normal multi-user start, which leaves only 91 free pages (364 KB) with the text display,
so X will probably swap; clients over TCP; the arrow keys; other clients than those above; long runs.

### On the board

**2027-01-01, Tang Nano 20K at 16.2 and 20.25 MHz, single-user mode:** Xnano with twm, xterm, xclock and xcalc runs and shows on an HDMI
monitor, seen by eye and not compared pixel by pixel. From starting the server to a shell in the first xterm took about 19 s, against 17 s
in simulation; at 20.25 MHz about 16 s. No swap in use. Drawing and scrolling speed: [xdemo.md](xdemo.md#results). Keyboard input to X was not tested.
