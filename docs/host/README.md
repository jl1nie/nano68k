# PC program: console, keyboard and mouse

[日本語](../ja/host.md)

**Status 2027-01-02: H1 to H3 are built and work on the Nano 20K** at 20.25 MHz, in portrait: [board results](#board-results-2027-01-02). H4 too, the same day: ten minutes under load, and pictures of the screen with `fbshot`. Still open: everything on the 138K beyond simulation of the circuit. Decided by the user the same day: the arrangement of nano6809, where one PC program serves the board, for both CPUs, 68030 (Nano 20K) and 68040 (138K).

```
PC program: window, console, keyboard, mouse, card images
  |-- board      USB serial port -> Nano 20K or Console 138K
  '-- emulator   the same card image, run on the PC     (emulator.md, on hold)
```

## Decisions

1. **The picture of a board stays on its HDMI monitor.** The PC window shows the console and takes keyboard and mouse. It can also fetch single pictures. Live mirroring is not planned: a screen is 230,400 bytes, 20 s at
   115,200 baud and 2.5 s at 921,600. The emulator's picture is in the window.
2. **The emulator is on hold** ([reasons](emulator.md)). If it is built it is our own, in Rust. QEMU has no 68030 MMU and [loses the modified bit](../system/m138k.md#qemu-loses-the-modified-bit) of the 68040.
3. **The USB core of the 138K waits.** Keyboard and mouse come from the PC first. A machine without a host (M5) still needs it, so it stays in the [plan](../plan-138k.md).
4. Drivers and X server see one kind of input device, whether reports come from the PC, from USB or in the emulator: the records of [input138](../system/input138.md).
5. The PC program may take over code from `tn20k` of rs6809-fpga (GPL-3.0-or-later) and rs6809 (MIT). The circuits are written new, as the project's rules ask.

## The line

One serial port carries the console and frames. Code names: P is the PC, B the board.

- **Plain at power-on.** Until a good HELLO arrives, every byte is a console byte in both directions. So terminal programs, boot ROM and today's scripts work unchanged, also for binary data.
- After HELLO the line is framed, both ways: a console byte 10 (DLE) is sent twice; `DLE code length data CRC` is a frame, code 20 to 7F, length 1 to 64, CRC-16 (CCITT, start FFFF, high byte first) over code, length
  and data. Data inside a frame is not doubled.
- A frame with a wrong CRC or an unknown code is dropped as a whole. A frame that pauses for 50 ms is given up. Neither ever reaches the console or the CPU.
- **HELLO never reaches the console.** It is always the same seven bytes, 10 20 02 01 00 and the CRC. On a plain line the bytes that agree with its beginning are held back; at the first that differs, or after a pause of 50 ms,
  those held go to the console in order. So a typed Ctrl-P arrives 50 ms late, and nothing is lost.
- A BYE, or 3 s without any good frame, makes the line plain again. So a PC program that dies leaves a usable terminal. **Resets do not:** neither the CPU's RESET instruction nor a system reset changes the mode, otherwise the
  PC's frames would run into the boot ROM's or the kernel's console. A byte or frame under way at a reset may be lost.
- The PC sends HELLO again every second, and stops sending INPUT when 1.5 s pass without an answer, for example because the circuit was loaded again.
- The circuit does all of this; the CPU only sees console bytes, and its receive FIFO never fills with input reports.

| Code | | Data |
|---|---|---|
| 20 HELLO | P, answered by B | version 1, flags 0; B, 6 bytes: version 1, machine (2 Nano, 8 138K), bad frames (16 bits), console bytes lost because the FIFO was full (16 bits) |
| 21 INPUT | P | the whole state, 13 bytes: modifiers, six key codes, buttons, x and y (16 bits each, high byte first), wheel (8 bits) |
| 22 BYE | P, answered by B | one byte 0; the line is plain after the answer's last byte |
| 30 to 3F | | reserved for a disk on the PC |
| 40 to 5F | | reserved for a debugger |

**INPUT needs no answer and survives losses.** Keys and buttons are states, with USB HID codes; x, y and wheel are running counters, and the board adds the difference from the last good frame, modulo their size. So any frame may
be lost or sent twice.

- P sends a change of keys or buttons at once and twice, movement at most every 8 ms, and the last state every 250 ms if nothing changes.
- The first INPUT after the line became framed only sets the counters; a repeated HELLO does not change that. Movement of more than 2,047 between two frames is cut off.
- **If no good INPUT arrives for 1 s, all keys and buttons are released.** No key stays down when the cable or the program goes.
- At 115,200 baud 125 frames a second are 2,250 bytes, 20% of the line.

The console keeps its present limits: no flow control, and a FIFO of 16 bytes on the Nano. Long files still go in checked parts. A higher rate is a later step; at 16.2 MHz the nearest to 921,600 is 2.3% off, more than the
receiver tolerates.

## The circuit

`rtl/system/host_link.sv`, beside the serial port of either board. Its outputs are the report signals of [input138](../system/input138.md), in the CPU clock; every good INPUT gives one keyboard and one mouse report, and the queue
drops what is not new.

- **There is one receiver and one sender, those of the serial port**, so the speed is the one the CPU has set, and no second receiver can drift. `uart.sv` and `serial.sv` get a byte port: each received byte goes to the
  link, which says what enters the receive FIFO; the link may put its own bytes between those of the send FIFO. Without the link they behave as today, to the clock.
- The link has no reset but its values at power-on.

- **138K:** they go to socket 0 of `input138`. A third source is added when the USB core comes.
- **Nano:** the same queue with one socket, page 40050000, level 4, both so far free. Offsets and bits are those of input138, ID 4E324849; a 32-bit register is read as two words, high half first, as everywhere on the Nano.
  Nothing changes by reading, so the two halves of a record agree until POP.
- Additional STATUS bit 2 on both: the line is framed, a PC is attached. Software decides nothing by it; it is for display.
- Nano: both clocks without violations. The budget was 700 more LUTs and 2 block RAMs; see the results.

### Results, 2027-01-02

Gowin Education 1.9.11.03, GW2AR-18C, routed, estimates of the tool; "before" is the circuit with the blitter.

| | 16.2 / 64.8 MHz before | with the PC line | 20.25 / 81 MHz before | with the PC line |
|---|---|---|---|---|
| Logic of 20,736 | 13,925 (68%) | 14,809 (72%) | 13,898 (68%) | 15,137 (73%) |
| of it LUTs | 12,340 | 12,884 | 12,312 | 13,209 |
| Registers | 4,738 | 5,414 | 4,738 | 5,416 |
| Block RAMs of 46 | 18 | 20 | 18 | 20 |
| CPU clock, highest | 20.4 MHz | 23.1 MHz | 23.1 MHz | 22.9 MHz |
| Violated endpoints | 0 | 0 | 0 | 0 |

**The LUT budget is missed at 81 MHz: 897 instead of 700** (544 at 64.8 MHz). By module the link has 266 LUTs, the queue 282, the serial port and the bus 120 more; the rest is the CPU, which synthesis
built larger this time. Accepted, as 27% of the logic stays free.

As built, where the text leaves it open:

- Bad frames count wrong CRC, unknown code, wrong length or content, a wrong byte after DLE, and pauses. Both counters wrap.
- Movement is cut off at 2,047 either way. Held keys are released 1 s after the last good INPUT, also after a BYE.
- A byte lost inside a frame makes the console bytes behind it part of the frame, until its length is full or 50 ms pass. Only whole frames leave the console untouched.
- On the 138K socket 0 is the PC and socket 1 stays for USB; `HOST_LINK=0` gives both back. No test builds that.

Checks: `scripts/check-host-link.sh` (about 4 min, 17 broken variants caught), and `input` in `check-system.sh` and `check-boot040.sh`.

## Kernel and X server

[As specified](../system/input138.md#kernel-devinput0), for both kernels: `/dev/input0`, and typing on the console while nobody has it open. Changes:

- Xnano reads `/dev/input0` **and** the terminal it was started from, so a plain terminal still works.
- Key positions, not characters, arrive. Kernel and server have a US and a Japanese (JIS) table, both in `os/netbsd/nano68k/files/hidkbd.h`. The server takes the layout from its option `-kb us|jp`, the console from
  the sysctl `machdep.keyboard` (0 US, 1 JIS), set with `/sbin/kbd us|jp` until the next start; default US.
- Movement is not turned in portrait: the picture stands upright for the user, and from its code the server does not turn movement either.

[How it behaves](../system/input138.md#kernel-devinput0) and [what was tested](../system/input138.md#results).

## The PC program

`host/` in this repository, Rust, Windows and Linux. With a board it runs on Windows itself, where the serial port is.

- Finds the board's port, sends HELLO, shows the console with a VT100 screen. Without an answer it stays a plain terminal and says so.
- **Two kinds of typing:** in the console pane characters go to the serial port. A click into the input pane captures keyboard and mouse: reports go as INPUT, the PC's pointer is hidden and held. The right Ctrl key
  releases them, as does losing the window's focus; everything held is then released on the board too.
- Scripts as `tn20k` has them: wait for a text, send a line. Our board tests use them.
- **Fetch the picture:** type `fbshot` in the shell of the serial console, or `fbshot >/dev/console` in an xterm; the PC program makes a PNG of it, in the window and in scripts. [Below](#the-picture-as-text).
- Physical keys, the JIS ones too, and raw mouse movement are needed from the window library; to be tried first.

### The picture as text

`/sbin/fbshot` copies the picture from [/dev/fbview](../os/xserver.md#kernel-interface-devfb0), with X running or the text display, and writes it to its standard output. The copy is made first, so what is drawn during the
transfer does not matter; drawing during the copy, about a tenth of a second, can show. First version in software, at 115,200 baud: at most 40 s for any picture. Anything near 2.5 s needs a circuit that reads the
framebuffer, because the CPU cannot feed the line that fast. Not planned until missed.

With the text display the picture is right, but afterwards the screen shows the end of the base64, because the display copies everything the console sends. Under X nothing changes.

```
FBSHOT1 WIDTH HEIGHT DEPTH TURN          decimal; the picture is upright in every direction
base64, 76 characters a line             the packed lines, one stream
FBEND LENGTH CRC                         of the unpacked picture: bytes decimal, CRC-32 as in PNG, 8 hex digits
```

- `fbshot` sends an empty line first: after typing ahead the shell's prompt stands in the line (found on the board).
- Unpacked, a line is WIDTH x DEPTH / 8 bytes, without the padding of portrait; [leftmost pixel in the highest bits](../video/scanout.md), 0 is black.
- A packed line starts with a byte P, 0, 1, 2 or 4: the line is XORed with the one P above it, 0 with none (P is never more than the lines above). Then PackBits until the line is full: a byte n up to 127, then n+1 bytes as they are;
  n from 129, then one byte repeated 257-n times; 128 is not used. A run never crosses a line.
- The PC takes everything from the line `FBSHOT1` to the line `FBEND` out of the console, accepts CR LF, and checks length and CRC. Any other text in between (a kernel message), a wrong check, or 5 s without a byte spoils the
  picture: nothing is saved, the reason is shown, and the console goes on. A program that only says FBSHOT1 in the middle of a line starts nothing.
- PNG in gray with the picture's depth. Window: `nano68k-YYYYMMDD-HHMMSS.png` in the user's Pictures folder (`--shots DIR` for another), its name in the status line. Script: `shot [TIME] "FILE"` waits for the next whole
  picture (60 s) and writes it, path from the script's folder; a spoilt picture fails the script with exit code 1.

## Acceptance

1. **Circuit**, in simulation, both clocks of the Nano and 25 MHz: random frames, console bytes, lost, changed and doubled bytes and pauses against a model. The final state of keys, buttons and sums is right after each
   good frame; no console byte is lost, added or changed by frames; plain before HELLO and after 3 s; HELLO held back and released byte for byte; RESET at random moments; release after 1 s. At least eight broken variants are caught. Existing serial tests pass unchanged.
2. **CPU:** a boot program reads a key and a movement through the queue on both systems, with the interrupt.
3. **NetBSD in simulation:** log in with INPUT frames; in X type into xterm, move, click, drag a window; end X and type on the console again.
4. **Nano board:** the same by hand with the PC program, in portrait; ten minutes of typing and moving while `xgray` runs, no lost or stuck key; the program killed with a key down and started again. (The Nano gets its power through the same cable, so pulling it is not a test of the line.)
5. `fbshot` gives the same bytes as the framebuffer: in simulation or on the board its output, unpacked, equals a copy made through /dev/fbview; packer and unpacker agree for random, striped, empty and dithered pictures of all sizes.
   It does not change the picture of X. At most 40 s for any picture.

### Board results, 2027-01-02

Nano 20K, 20.25/81 MHz circuit of H1, kernel, Xnano and PC program of this day (011cd44, 8a1919e), Windows 11, in script mode ([`host/board/`](../../host/board/); `load.py` makes the test under load):

- **Console:** letters, Shift, Control-U, Control-D, Backspace, repeat; every JIS sign that differs from US; serial typing beside it.
- **X, portrait:** typing into two xterms, moving between them, left click (`xprop` names the right window). X ended: the keys type on the console again.
- **Program killed with a key down:** the repeat in xterm stopped; the next start of the program worked at once.
- **The same kernel on the circuit without the link** starts, without `input0`.
- **By hand:** the user tried the PC window with a Japanese keyboard and mouse in X and found nothing wrong. Single keys were not listed.

X doubles quick movement (its usual acceleration), so scripts should start from a corner.

**H4**, kernel with `/dev/fbview`:

- **Under load:** 5,367 keys in ten and a half minutes, small movements between them, into an xterm while `xgray -loop -only scroll` ran behind it: all 5,368 characters arrived, in order, none twice. Scrolling slowed from
  9.7 to about 15.6 ms a line meanwhile.
- **Keys typed while an xterm is still starting are lost** (49 at the start of a first try), and under load that takes many seconds. Scripts should wait for its shell.
- **`fbshot`, acceptance 5:** a screen of random bits, drawn by a test program, arrived without one wrong byte of 230,400 (computed again on the PC). That is the worst case: 32 s. A desktop with three windows takes 3 s, the text display 1 s.
- Seen in such pictures: right button and middle button (select and paste in xterm), a window dragged by its title.
- **At 16.2 MHz** the same circuit: 392 keys in 45 s under load, all right; `fbshot` 35 s for the random picture, again without a wrong byte. The xterms of the script were not on the screen 17 s after their start.
- Not tried: the wheel (no program on the card shows it), and saving from the window instead of a script.

## Order

| | Work | Needs |
|---|---|---|
| H1 | `host_link.sv`, the queue on the Nano, points 1 and 2; routed | – |
| H2 | `/dev/input0`, keymaps, Xnano | H1 |
| H3 | PC program with console, capture, scripts | – |
| H4 | Nano board, point 4; `fbshot`: done | H1 to H3 |
| H5 | 138K: the same circuit in `m138k_system`, in simulation | H1, H2 |
| on hold | [Emulator](emulator.md#order), E1 to E5 | – |
| later | disk on the PC, debugger, higher rate | H4 |
