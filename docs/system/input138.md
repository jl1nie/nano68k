# Keyboard and mouse of the 138K

**Status: specified 2026-12-31. The circuit and its registers pass in simulation and are in the system. The [driver and the X server](#kernel-devinput0) [work on the Nano](../host/README.md#board-results-2027-01-02) (2027-01-02); the 138K kernel has not been run with them.
The USB core below has been read about, not run.**

**2027-01-02:** reports come from the [PC program](../host/README.md) first, through the same queue and driver, on the Nano too. The USB core comes later.

Goal: a USB keyboard and mouse work at the NetBSD console and in X, so that the machine needs no host. Keyboards and mice only; storage, sound and game pads are out of scope.

## USB side

Tang Console has two USB-A sockets. A [pin file for the Console](https://github.com/nand2mario/snestang/blob/main/src/boards/console.cst) has them on FPGA pins: left D+ H13, D- G13;
right D+ M15, D- M16. No official schematic was seen. The file's HDMI, SDRAM and clock pins agree with a [file for the 138K version](https://github.com/MiSTle-Dev/C64Nano/blob/main/src/tang/console138k/c64nano.cst),
which leaves the four USB pins unused, so they probably fit it too. To be checked on the board, with the 15 kOhm pull-downs and the 5 V supply.

Candidate for the USB host: [usb_hid_host](https://github.com/nand2mario/usb_hid_host), Apache-2.0, commit 746c9aa58e8b0990bd207361a25322c6dc5fc148. By its documentation it needs no PHY, runs at
48 MHz, handles low and full speed, hubs, keyboards and mice, in about 800 logic units and 5 block RAMs on a Gowin chip. It contains the [SERV](https://github.com/olofk/serv) processor (ISC licence)
with its firmware as a hex file. Like AP68040 it would stay outside this repository. Before it is adopted:

1. its own simulations pass here;
2. the licences are checked together with AP68040's (GPL-2.0 or later; Apache-2.0 is compatible with version 3 of the GPL, not with version 2);
3. a keyboard and a mouse model at the D+ and D- wires reach our registers in the whole-system simulation;
4. two copies, one per socket, are routed with the system and the CPU clock still meets 25 MHz.

Everything below depends only on the core's kind of output: parallel report values with a one-clock strobe in the USB clock domain. Another core can replace it.

## Circuit: rtl/system/input138.sv

Two sockets, each may have a keyboard, a mouse or, through a hub, both.

Per socket, in the USB clock domain: `kbd_report` (strobe), `kbd_modifiers[7:0]`, six key codes; `mouse_report`, `mouse_btn[7:0]`, signed `mouse_dx[11:0]`, `mouse_dy[11:0]`, `mouse_wheel[7:0]`.
Codes and bits are those of USB HID. A device that is pulled out sends a report of zeros. Reports of one kind and socket are at least 100 us apart.

Rules:

- **Records.** The CPU reads records of 64 bits from a queue of 32. Keyboard record: the state after a report. A report equal to the last keyboard record of that socket is dropped.
- **Mouse movement is added up** per socket, with saturation at 16 bits (movement) and 8 bits (wheel). A record is queued when the buttons change, with the movement up to that report, or when there is
  movement and 8 ms have passed since the socket's last mouse record. So a mouse of 1000 reports a second causes at most 125 interrupts a second plus one for each change of buttons.
- **A full queue never leaves a wrong final state.** If a keyboard record finds no room, the newest state waits and is queued when there is room; states between are lost. A mouse goes on adding up and
  its newest buttons are queued when there is room. STATUS bit 1 tells that a state was lost.
- **Reading changes nothing.** The CPU repeats a read after a page fault, so a record leaves the queue only by a write to POP.
- Keyboard records of both sockets and mouse records keep the order in which they were queued.

## Registers

Page FF023000, 32-bit accesses only, level 2 input 0, number 28. Other sizes and unused offsets as for the [other devices](m138k-devices.md#addresses-and-interrupts).

| Offset | Name | |
|---|---|---|
| 00 | ID | 4E384849, "N8HI" |
| 04 | STATUS | bit 0: a record waits; bit 1: a state was lost, write 1 to clear; bit 2: a PC is attached, for display only; bits 13:8: records in the queue |
| 08 | INTEN | bit 0: interrupt while a record waits; reset 0 |
| 0C | HEAD | bits 1:0: 1 keyboard, 2 mouse, 0 none waits; bit 4: socket, 0 left; bits 15:8: modifiers or buttons; bits 31:24, 23:16: keys 1, 2, or the wheel, signed, in 31:24 and 0 in 23:16 |
| 10 | DATA | keys 3 to 6 from bits 31:24 down; or dx in 31:16 and dy in 15:0, signed |
| 14 | POP | write 1: the record at HEAD and DATA is done; nothing happens if none waits; reads 0 |

The interrupt is a level and is gone with the acknowledge of the write that ends or masks it. The CPU's RESET instruction empties the queue, clears INTEN, the lost bit and the sums, and forgets
the last keyboard record, so that a key held down is reported by the next report.

As built, where the text above leaves it open:

- Unused offsets read 0 and ignore writes, as in the [other devices](m138k-devices.md#addresses-and-interrupts) (the display, unlike them, refuses them). HEAD and DATA read 0 while no record waits.
- A state counts as lost when a report changes a keyboard state, or a mouse's buttons, that still differs from the last record and is not being queued. Movement is never "lost"; past the ends of the sums it is cut off.
- With room for one record and several waiting, keyboards go first, left before right, then the mice.

Clock crossing: the USB side holds each report's values and inverts a toggle; only the toggle is synchronised, and the values are read at the third CPU clock after it
or later. The constraint file of step 4 must keep the paths from the holding registers into the CPU clock under two CPU clocks. Reports of one kind and socket closer
than a few CPU clocks would be lost or torn; the rule of 100 us is far from that.

## Kernel: /dev/input0

Both kernels, `NANO68K` and `N138`; on the Nano the [registers are at 40050000](nano.md#registers), level 4. Driver `os/netbsd/nano68k/files/input.c`.

- The driver attaches only if the ID register is right. A circuit without the page answers with a bus error, which the probe catches, so the same kernel starts on older circuits.
- Character device, major 10, minor 0, for root, one opener (EBUSY). `read` returns whole records of 8 bytes, HEAD then DATA, as many as fit; it blocks unless O_NONBLOCK; `poll`, FIOASYNC and F_SETOWN with SIGIO work.
  A read of less than 8 bytes gives EINVAL.
- The driver holds 32 records. When they are full, more stay in the circuit's queue and its interrupt is masked, so the circuit's rule for a full queue applies and the final state is not lost.
- While nobody has it open, the keys type on the console as if the characters had come over the serial port: Shift, Control, Caps Lock, Enter as CR, Tab, Escape, Backspace and Delete as 7F, the arrows as
  `ESC [ A` to `D`, the keypad as digits and signs, repeat after 500 ms at 20 a second. Mouse records are dropped. Function keys and the other navigation keys type nothing.
- Layout: sysctl `machdep.keyboard`, 0 US (default), 1 JIS; `/sbin/kbd [us|jp]` reads and sets it. `sysctl(8)` of the official sets does not know the name. The value is not kept over a restart; put `/sbin/kbd jp` in
  `/etc/rc.local` for that.
- Keys and modifiers are states: presses are the differences from one record to the next. A record with a rollover error (key codes 1 to 3) is ignored as a whole.
- When a program opens the device, repeat stops and the console gets no more keys; on the last close, also when the process dies, typing goes to the console again. Keys held at that moment type nothing.
- Keys typed before the driver attaches are dropped. The kernel's own prompts after a halt or in the debugger read the serial port only.
- The keyboard's Caps Lock lamp does not work: the circuit has no way to set it.

## X server

Xnano opens /dev/input0 if it exists and reads it **and** its standard input, if that is a terminal, as before. Without the device it behaves as before.

- Key presses and releases are the differences between keyboard records, so a held key and any combination work; modifiers are real keys. The server repeats a held key after 500 ms at 20 a second.
  Caps Lock is a lock in the server. A character from the terminal does not change what the device holds down; Shift held on the device also applies to it, as on any X server with two keyboards.
- `-kb us|jp` selects the layout, default us. With jp, Zenkaku/Hankaku, Henkan, Muhenkan and Hiragana/Katakana have their keysyms.
- Mouse: buttons 1 to 3 (left, middle, right), relative movement, the wheel as buttons 4 (positive) and 5, at most 16 notches a record. Three-button emulation is off. The pointer is drawn by the server's software cursor.
- When the server stops reading the device, or loses it, every key and button it holds is released for the clients.
- Control-Alt-Backspace ends the server (KDrive).

## Acceptance

1. **Circuit** (unit bench, both clocks unrelated, random reports against a model): every state change arrives once and in order while there is room; sums are exact, also with saturation; rate limit; full
   queue and the final state afterwards; repeated reads; POP with an empty queue; each register, refused accesses, interrupt gone with the acknowledge; reset in the middle. At least eight broken variants are caught.
2. **CPU:** a program in the whole-system bench takes an interrupt for a report and reads it; the existing boot check still passes.
3. **USB core:** the four points above.
4. **NetBSD:** in simulation, log in on the console with simulated key reports; start X, type into xterm, move the pointer, click, drag a window with twm; end X and type on the console again.
5. **Board:** a real keyboard and mouse at both sockets, pulled out and put back while a key is down.

## Order

(1) circuit and registers in the system, reports driven by the bench; (2) kernel driver and Xnano; (3) USB core; (4) routing. Board tests when there is a board.

## Results

2026-12-31, step 1, simulation only (Verilator 5.032); nothing about resources or clock:

- **Point 1:** scripts/check-input.sh, about 90 s on 7 cores. sim/tb_input138.sv runs rtl/system/input138.sv against a model, USB at 48 MHz and the CPU at 25, 29, 31.5 and
  33.75 MHz, two runs each with random seeds and phases, 6,000 serial events each with the 8 ms shortened to 20,000 clocks, then all four sources at once against a
  fast and a slow CPU. One run with the 8 ms as built (CLOCK_HZ 25,000,000) and 300 events. All pass; 17 broken variants are caught. The bench also checks that no
  holding register is read less than two CPU clocks after it was written. Simulation shows no metastability: that the crossing is safe rests on the argument above.
- **Point 2:** scripts/check-boot040.sh has a case "input": sim/ap040/input_image.S takes the level 2 interrupt twice on the whole system, for a keyboard record and a
  mouse record sent on a 48 MHz clock, and checks both. The 22 boot cases and the picture case pass, the 8 broken ROMs are caught.

2027-01-02, step 2 (driver and X server), on the [Nano](../host/README.md#kernel-and-x-server) and 138K kernels:

- `scripts/check-keyboard.sh` (about 15 s) runs `hidkbd.h`, the part the kernel and the server share, on the host with ASan and UBSan: every key and printable character in both layouts; random records against a
  model for the changes, the console characters with Caps Lock, repeat and open and close with keys held, and the X events with releases; 13 broken variants are caught. It does not run `input.c` or `nano.c`.
- Both kernels and Xnano build; the kernels without warnings (`-Werror`). NANO68K grows by 4,240 bytes of text and 52 of data, N138 by 4,240 and 60, Xnano by 3,164 of text, 8 of data and 96 of bss.
- NetBSD in simulation (16.2 MHz, Nano), once, up to the root device: the driver attaches, its probe reports an address with no device as absent without a crash, and reads ID 4E324849.
- **Not tested:** any record reaching the driver (interrupt, typing on the console, read, poll, SIGIO), `/sbin/kbd`, the X server with the device, portrait, and the 138K kernel at run time.
