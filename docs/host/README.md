# PC program: console, keyboard and mouse

[日本語](../ja/host.md)

**Status 2027-01-02: specified, nothing built.** Decided by the user the same day: the arrangement of nano6809, where one PC program serves the board, for both CPUs, 68030 (Nano 20K) and 68040 (138K).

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

- **Plain after reset.** Until a good HELLO arrives, every byte is a console byte in both directions. So terminal programs, boot ROM and today's scripts work unchanged, also for binary data.
- After HELLO the line is framed, both ways: a console byte 10 (DLE) is sent twice; `DLE code length data CRC` is a frame, code 20 to 7F, length 1 to 64, CRC-16 (CCITT, start FFFF, high byte first) over code, length
  and data. Data inside a frame is not doubled.
- A frame with a wrong CRC or an unknown code is dropped as a whole. A frame that pauses for 50 ms is given up. Neither ever reaches the console or the CPU.
- A system reset, a BYE, or 3 s without any good frame makes the line plain again. So a PC program that dies leaves a usable terminal.
- The circuit does all of this; the CPU only sees console bytes, and its receive FIFO never fills with input reports.

| Code | | Data |
|---|---|---|
| 20 HELLO | P, answered by B | version 1, flags 0; B: version, machine (2 Nano, 8 138K), counters of bad frames and lost console bytes |
| 21 INPUT | P | the whole state, 13 bytes: modifiers, six key codes, buttons, x and y (16 bits each), wheel (8 bits) |
| 22 BYE | P, answered by B | 0 |
| 30 to 3F | | reserved for a disk on the PC |
| 40 to 5F | | reserved for a debugger |

**INPUT needs no answer and survives losses.** Keys and buttons are states, with USB HID codes; x, y and wheel are running counters, and the board adds the difference from the last good frame, modulo their size. So any frame may
be lost or sent twice.

- P sends a change of keys or buttons at once and twice, movement at most every 8 ms, and the last state every 250 ms if nothing changes.
- The first INPUT after HELLO only sets the counters. Movement of more than 2,047 between two frames is cut off.
- **If no good INPUT arrives for 1 s, all keys and buttons are released.** No key stays down when the cable or the program goes.
- At 115,200 baud 125 frames a second are 2,250 bytes, 20% of the line.

The console keeps its present limits: no flow control, and a FIFO of 16 bytes on the Nano. Long files still go in checked parts. A higher rate is a later step; at 16.2 MHz the nearest to 921,600 is 2.3% off, more than the
receiver tolerates.

## The circuit

`rtl/system/host_link.sv`, between the pin and the serial port of either board: receiver, sender and frame parser. Its outputs are the report signals of [input138](../system/input138.md), in the CPU clock.

- **138K:** they go to socket 0 of `input138`. A third source is added when the USB core comes.
- **Nano:** the same queue with one socket, page 40050000, level 4, both so far free. Offsets and bits are those of input138, ID 4E324849; a 32-bit register is read as two words, high half first, as everywhere on the Nano.
  Nothing changes by reading, so the two halves of a record agree until POP.
- Additional STATUS bit 2 on both: a PC is attached. Software decides nothing by it; it is for display.
- Nano: at most 700 more LUTs and 2 block RAMs, both clocks without violations.

## Kernel and X server

[As specified for the 138K](../system/input138.md#kernel-devinput0-nano138-only), now for both kernels: `/dev/input0`, and typing on the console while nobody has it open. Changes:

- Xnano reads `/dev/input0` **and** the terminal it was started from, so a plain terminal still works.
- Key positions, not characters, arrive. Kernel and server have a US and a Japanese (JIS) table. The server takes the layout from its option `-kb us|jp`, the console from a sysctl or ioctl; default US.
- The server turns mouse movement with the picture: nothing to do, as in portrait the picture stands upright for the user.

## The PC program

`host/` in this repository, Rust, Windows and Linux. With a board it runs on Windows itself, where the serial port is.

- Finds the board's port, sends HELLO, shows the console with a VT100 screen. Without an answer it stays a plain terminal and says so.
- **Two kinds of typing:** in the console pane characters go to the serial port. A click into the input pane captures keyboard and mouse: reports go as INPUT, the PC's pointer is hidden and held. The right Ctrl key
  releases them, as does losing the window's focus; everything held is then released on the board too.
- Scripts as `tn20k` has them: wait for a text, send a line. Our board tests use them.
- **Fetch the picture:** the program `fbshot` on NetBSD reads /dev/fb0 and writes it to the console, compressed and as text with a checksum; the PC turns it into a PNG. First version in software, at 115,200 baud: at most
  40 s for any picture, expected less for a usual desktop. Anything near 2.5 s needs a circuit that reads the framebuffer, because the CPU cannot feed the line that fast. Not planned until missed.
- Physical keys, the JIS ones too, and raw mouse movement are needed from the window library; to be tried first.

## Acceptance

1. **Circuit**, in simulation, both clocks of the Nano and 25 MHz: random frames, console bytes, lost, changed and doubled bytes and pauses against a model. The final state of keys, buttons and sums is right after each
   good frame; no console byte is lost, added or changed by frames; plain before HELLO and after 3 s; release after 1 s. At least eight broken variants are caught. Existing serial tests pass unchanged.
2. **CPU:** a boot program reads a key and a movement through the queue on both systems, with the interrupt.
3. **NetBSD in simulation:** log in with INPUT frames; in X type into xterm, move, click, drag a window; end X and type on the console again.
4. **Nano board:** the same by hand with the PC program, in portrait; ten minutes of typing and moving while `xgray` runs, no lost or stuck key; cable pulled while a key is down; the program killed and started again.
5. `fbshot` gives the same bytes as the framebuffer.

## Order

| | Work | Needs |
|---|---|---|
| H1 | `host_link.sv`, the queue on the Nano, points 1 and 2; routed | – |
| H2 | `/dev/input0`, keymaps, Xnano | H1 |
| H3 | PC program with console, capture, scripts | – |
| H4 | Nano board, point 4; `fbshot` | H1 to H3 |
| H5 | 138K: the same circuit in `m138k_system`, in simulation | H1, H2 |
| on hold | [Emulator](emulator.md#order), E1 to E5 | – |
| later | disk on the PC, debugger, higher rate | H4 |
