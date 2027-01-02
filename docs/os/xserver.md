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
- `mmap` at offset 0x100000 (`FBIO_REGS`) gives one page, the display's registers, if its STATUS says that BitBLT is built in; otherwise it fails.
  The circuit cannot reach memory outside the framebuffer, but the program can also change the display's other registers. The device is for root only.
- The last close, also when the process dies, clears the picture and brings the text display back
  at an empty screen.
- **Minor 1, `/dev/fbview`, only looks**, for [fbshot](../host/README.md#the-picture-as-text). It opens beside fb0, any number of times, for reading only (EACCES for writing), and neither open nor close changes
  anything. `FBIOGGEOM` and `FBIOGSTART` work, the setting calls give EPERM; `mmap` gives the framebuffer memory without write permission and never the registers.
- `FBIOGSTART` (int), on both minors: the offset in bytes of the first line shown. 0 under a program; the text display scrolls by moving it.

## Server

- With depth 2, clients see images of 4 bits per pixel: the X protocol has no size of 2, and Xlib
  puts such pixels in the wrong order. The server converts when images come in and go out.
- 1280x720, StaticGray. `-screen 1280x720x2` (default) has four gray levels, `x1` is black and white.
- Keyboard from the terminal: if standard input is a terminal, its characters become key presses of a US keyboard:
  printable characters, Control letters, Escape, Tab, Return, Backspace and the arrow keys.
  Control-backslash ends the server.
- Keyboard and mouse from the [PC](../host/README.md): if /dev/input0 exists, the server reads it as well; option `-kb us|jp`.
  [Behavior](../system/input138.md#x-server). Works on the Nano since 2027-01-02.
- Without that device there is no pointer device. The pointer rests in the middle of the screen; XTEST or a window manager can move it.
- Extensions: SHAPE, BIG-REQUESTS, XC-MISC, XTEST. Fonts: the built-in "fixed" and "cursor", and
  font files.
- Local clients (Unix socket) and TCP. TCP is off with `-nolisten tcp`.

## BitBLT

With the register page, solid fills and copies within the screen go to the BitBLT circuit ([138K](../video/display138.md), [Nano](../video/blit20.md)) through KDrive's acceleration hooks (kaa.c): two bits per pixel,
all planes, raster operations copy, XOR, AND, OR and those that reduce to them. Everything else, glyphs too, is drawn by the CPU after waiting for the circuit. The server says at its
start which of the two draws. Without the page, or with `XNANO_CPU` in the environment, the CPU draws everything; the same binary runs on both boards. The last close of /dev/fb0 waits
for a command still running before it clears the picture.

## Text with two bits per pixel

**Status 2027-01-02: runs on the Nano; 7.4 ms a line against a limit of 6, see below.** The generic code (fb/fbglyph.c) has quick routines for glyphs with 8, 16 and 32 bits per pixel only; with two bits every glyph goes through the code for pictures of any size.
Measured on the Nano at 20.25 MHz with `xspeed`, BitBLT on, microseconds per request: 76 characters 8x13 as image string 36,094, from another x 45,874, without background 31,693; a copy of 640x465 pixels 2,750.
So a scrolled line is almost only glyphs.

- PolyText, PolyGlyphBlt, ImageText and ImageGlyphBlt get a routine of our own for drawables with two bits per pixel, windows and pixmaps, if the fill is solid, the function copy, all planes are on, and the
  glyphs are at most 32 pixels wide. Everything else goes the old way, and so does everything with one bit per pixel.
- A glyph or string that is partly clipped may go the old way; a window partly covered by another must still be right.
- An image string in a font with equal cells (`TERMINALFONT`) is put together line by line and written in whole words of 32 bits, without reading the framebuffer except at the two ends. Other strings may be
  drawn glyph by glyph.
- Each pixel is as from the old code: characters with bearings outside their cell, width 0, missing characters, negative x, strings over the edge of the screen.
- The CPU waits for BitBLT before it touches the framebuffer, as today.

Accepted when

1. a test on the host runs the routine and the old fb code on the same random fonts, strings, positions, colours and clips, and the memory is identical after each of at least 10,000 strings; a wrong shift, mask
   and colour table are noticed;
2. a client on the board draws the same text into a window and into a one-bit pixmap, reads both back and finds the same pixels;
3. 76 characters 8x13 as image string take at most 6 ms at 20.25 MHz from any x, without background at most 12 ms, and one character is not slower than before.

Results, 2027-01-02. `scripts/check-xtext.sh` runs the old and the new code on an emulated 68030: 30,000 strings, 18,172 of them the quick way, leave identical memory, and four wrong variants are noticed. On the
board `xtext` passes: 8x13, 6x13, 8x13bold and cursor, all offsets, all pairs of grays, window edges, a pixmap and a partly covered window. No proportional text font is on the card, so none was tried.

| Nano, 20.25 MHz, BitBLT on, microseconds | Before | After | Limit |
|---|---:|---:|---:|
| 76 characters 8x13, image string | 36,094 | 7,418 | 6,000 |
| The same from x+3 | 45,874 | 7,675 | 6,000 |
| 76 characters 8x13 without background | 31,693 | 7,883 | 12,000 |
| One character, image string | 1,360 | 1,392 | 1,360 |

**Point 3 is not met** for image strings, and one character is 2% slower. About 1.3 ms of each figure is a request by itself. A line scrolled in [xgray](xdemo.md) went from 38 to 9.5 ms.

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
