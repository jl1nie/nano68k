# Nano hardware specification

What software sees on the Nano 20K: the common basis for the RTL and the NetBSD
1.6.2 port. **Status 2026-12-30:** all hardware described here exists and
passes in simulation ([steps 1 to 3](#results)). The kernel has its own [document](../os/nano68k-port.md).
**2027-01-01:** the boot ROM's tests pass on a board; see [board results](#board-results).
Pins and clock rates are listed separately [below](#board-values-nano-20k).

## Machine

- 68030 without FPU: TG68K with our MMU. The CPU is the only bus master besides scanout.
- 8 MiB RAM. One 4 KiB unified write-through cache, physically tagged. Nothing
  but the CPU writes RAM, so software never has to flush it. CACR writes and
  cache-inhibit bits have no effect; registers and ROM are never cached.
- Data is big-endian and the physical bus is 16 bits wide.

## Physical memory map

| Address | Use |
|---|---|
| 00000000-007FFFFF | RAM |
| 40000000 | System registers |
| 40010000 | Timer |
| 40020000 | Serial port |
| 40030000 | SD card |
| 40040000 | Video registers |
| 40050000 | Keyboard and mouse from the PC |
| 41000000-41001FFF | Boot ROM, 8 KiB |
| 44000000-447FFFFF | The same RAM again, for access to the framebuffer |
| everything else | Bus error |

Each register block is a 4 KiB page. Undefined offsets inside a block read zero and
ignore writes; addresses between blocks give a bus error.

Reasons: luna68k's TT0 value 403F8543 passes 40000000-7FFFFFFF untranslated in
supervisor mode, so the kernel reaches registers and framebuffer without page tables.
User mode reaches them only through pages the kernel maps. The second RAM window hits
the same cache lines as the first.

After reset, reads at 0 come from ROM until the first access at 41000000-41FFFFFF.

**Register access.** Registers are 16 bits at even addresses. A long access is two word
accesses, high half first. Byte reads work, but on a register with a read side effect
they have the whole effect. A byte write gives a bus error and changes nothing. Writes to
ROM are ignored.

## Interrupts

Autovectored and level-sensitive: a request stays until the device condition is
cleared. All enables are off after reset. The acknowledge makes no bus cycle.

| Level | Source | NetBSD 1.6.2 level |
|---:|---|---|
| 6 | Serial port | spltty |
| 5 | Timer | splclock |
| 4 | Keyboard and mouse: [PC line](../host/README.md#the-circuit) | |
| 3 | Reserved for a network link | splnet |
| 2 | SD card | splbio |
| 7, 1 | Unused; soft interrupts are emulated by the kernel | |

## Registers

r = read, w = write, w1c = writing 1 clears the bit. Reset value is 0 unless stated.

**System, 40000000**

| Offset | | |
|---|---|---|
| 00 | r | Machine ID, 4E32 |
| 02 | r | Version of this interface, 1 |
| 04 | r | Pending requests: bit n is set for level n |
| 06 | rw | Progress code, low byte; shown on the LEDs |
| 08 | w | Writing 5253 resets the whole system; other values are ignored |
| 0A | r | RAM size in MiB, 8 |
| 0C | r | Keys: bit 0 mode, bit 1 two-bit; bit 15 short run (simulation) |

**Timer, 40010000**

| Offset | | |
|---|---|---|
| 00, 02 | r | Free-running CPU cycle count. Reading the high half latches the low |
| 04, 06 | r | CPU clock in Hz |
| 08, 0A | rw | Period in cycles. Writing the low half restarts; 0 stops the timer |
| 0C | w1c | Bit 0 tick pending, bit 1 a tick was missed |
| 0E | rw | Bit 0 interrupt enable |

Ticks occur exactly one period apart, however late they are served. The kernel uses
50 Hz: it divides both CPU clocks and a microsecond exactly, and a low rate matters at
under 1 MIPS. The free-running count gives finer time between ticks. There is no battery
clock; after boot the time comes from the file system until it is set.

**Serial port, 40020000.** 8 data bits, no parity, 1 stop bit, 16-byte FIFOs both ways.

| Offset | | |
|---|---|---|
| 00 | rw | Read takes one received byte, write queues one byte |
| 02 | r, w1c | Bit 0 byte received, 1 room to send, 2 sender idle, 3 overrun (w1c), 4 framing error (w1c) |
| 04 | rw | Interrupt enable: bit 0 byte received, bit 1 send FIFO at most half full |
| 06 | rw | CPU cycles per bit, at least 16 |

A write to a full FIFO is dropped and a read from an empty one returns 0. There is no
flow control. At 115200 baud the receive FIFO covers 1.4 ms of interrupt latency.

**SD card, 40030000.** SPI mode. Software sends commands byte by byte; hardware moves
whole 512-byte blocks with CRC16 and interrupts once per block. No DMA.

| Offset | | |
|---|---|---|
| 00 | rw | Bit 0 card select, bit 1 interrupt enable, bits 15:8 N; SPI clock = CPU clock / (2(N+1)) |
| 02 | w | 1 exchange a byte, 2 read block, 3 write block, 0 abort. Only abort is accepted while busy |
| 04 | r, w1c | Bit 0 busy, 1 done (w1c), 2 CRC error, 3 bad token or response |
| 06 | rw | Byte or start token to send; last byte received |
| 200-3FF | rw | Block buffer. Do not access while busy |

- Read block sends FF until another byte arrives. FE starts the data and its CRC is
  checked; any other byte ends the command with bit 3.
- Write block sends the start token, buffer and CRC, checks the data response
  (bits 4:0 = 00101) and waits until the card is no longer busy.
- Bits 1 to 3 are cleared by the next command and by abort. There is no hardware timeout: a driver
  must abort after its own. A block with either bit set must never be reported as good.
- The driver enables command CRC checks (CMD59) so the card verifies written data.

**Video, 40040000**

| Offset | | |
|---|---|---|
| 00 | w | Bit 0 enable, 1 mode, 2 two bits per pixel, 4:3 turn: [portrait](../video/portrait.md) |
| 02 | w | Framebuffer address / 128, within RAM. A change while the display is on counts from the next frame |
| 04 | r | Bit 0 underrun, 1 reads 1: can turn |

Modes and pixel format are in [scanout.md](../video/scanout.md).

**Keyboard and mouse, 40050000.** The registers of [input138](input138.md#registers) with ID 4E324849, each read as two
words, high half first. Writes count in the low half: 0A interrupt enable, 06 the lost bit, 16 POP. Bit 4 of the
pending register (system, 04) shows its interrupt.

The RESET instruction returns timer, serial port, SD, video and the input queue to their reset state. It
does not touch the mode of the PC line, RAM, the MMU, the ROM overlay or the free-running cycle count.

## MMU and exceptions

Added to the existing MMU, from the instructions in the 1.6.2 luna68k kernel:

| Function | Required behavior |
|---|---|
| Supervisor root | TC 82C0AA00: supervisor accesses use SRP, user accesses CRP. 80C0AA00 (CRP for both) and disabled translation stay supported |
| Roots | Short tables without an effective limit. Bit 9 (luna68k sets it in SRP) is ignored |
| PMOVE | To and from TC, SRP, CRP, TT0, TT1 and MMUSR. Loading any but MMUSR empties the ATC; with FD set it may do so too |
| PFLUSHA, PFLUSH by FC | Empty the whole ATC |
| PFLUSH by FC and address | Remove at least that page for every matching FC; it may remove more |
| PTESTR, PTESTW level 7 | Search the tables without changing U or M, ignoring TT0 and TT1. Set B, W, I, M and N in MMUSR. The form that also loads an address register is not supported |
| MOVES | Translate with the function code in SFC or DFC |
| TAS, CAS | Check the read as a write, so a protected page faults before anything is read (see below). The frame reports a read with SSW bit 7 (RM) set, as on a 68030 |

TAS and CAS need a small addition: the pinned TG68K ties the signal that would announce them
to the MMU (l_rmw) to 0. If only the write half faulted, another process could take a
lock during the fault, and the restarted instruction would still use the old value it
had read. Both would then hold the lock. The build now adds that signal to its copy of the core. For
an operand that spans two pages, or CAS2 with two, a fault on the second part still
restarts with the first value already read.

PLOAD is not needed: the kernel has a routine for it that nothing calls. PLOAD, other
PTEST levels and forms, other valid TC layouts and limited or long tables stop the machine
and light the failure LED. Only supervisor code can cause this. They must never give a silent wrong
translation.

**Bus errors.** An access to an unmapped address, or a byte write to a register,
raises vector 2 with the same format B frame and restart as a page fault. The kernel
then uses PTESTR to tell them apart. TG68K's own BERR input is not used: its source
calls it "only 68000 Stackpointer dummy", so the MMU's fault path must deliver these
errors. A failed descriptor access is also a bus error, and PTESTR reports it in B.

A repeated long access must not repeat a half that already completed: a register
read with a side effect happens once.

A fault while an exception frame is being written halts the machine until reset.

**No FPU.** FPU instructions take vector 11 with their own address on the stack and change
nothing. The kernel must not use FSAVE and FRESTORE; in user mode they are privilege
violations.

## Boot

1. The ROM prints a banner, checks RAM, MMU and interrupts and starts the card at
   no more than 400 kHz, then faster. Without a card it says so, shows a test picture and
   keeps testing memory.
2. It reads the image header in card sector 8: seven big-endian longs holding magic
   4E36384B, version 1, load address, bytes in file, bytes in memory, entry address and
   the 32-bit sum of the file's big-endian longs. Load address and both sizes are multiples
   of 4. [make-boot-image.py](../../scripts/make-boot-image.py) writes this format.
3. It loads the image from sector 9, zeroes the rest of the image's memory and checks
   the sum. It tries each block three times. On any error it prints the reason, shows a progress
   code and stops; Ctrl-R on the serial port restarts the machine.
4. It jumps to the entry in supervisor mode with interrupts masked, translation and TT0 off, D0 =
   4E36384B and A0 = 00001000, the address of the boot information.

Boot information, longs: magic, version 1, usable RAM in bytes, CPU clock in Hz, NetBSD
boothowto flags (now always 0), framebuffer address or 0. The ROM leaves video off and
reports 8 MiB and no framebuffer; a kernel that wants a display sets it up itself.

The image may use 0000C000 up to the framebuffer; the ROM keeps its data and stack
below. The first 2 MiB of the card belong to label and boot image, so file systems
start at sector 4096. A new kernel is installed by writing it there.

With its display driver the kernel takes the top 256 KiB (007C0000) as framebuffer and usable RAM is
7.75 MiB, the size at which [1.6.2 completed the test workload](../os/netbsd-old.md).

## Kernel port

The [port](../os/nano68k-port.md) `nano68k` starts from luna68k. It keeps its MMU setup, trap code and
RAM at 0, and needs:

- boot information instead of LUNA's ROM data, and no FPU detection;
- a call to the FPU emulator, and [the 11.1 emulator](../os/netbsd-1.6.2-build.md);
- drivers for timer, serial port, SD card and, later, framebuffer;
- a change to WRFAULT in trap.c: a fault with SSW RM set counts as a write, as later
  ports such as hp300 do. Without it TAS on a shared or copy-on-write page never succeeds;
- no probing with badaddr(): PTESTR finds no page-table entry in the TT0 range,
  so a real bus error there looks like a missing page. Use the system ID instead,
  or have the handler treat that range as a bus error.

## Board values, Nano 20K

| | |
|---|---|
| CPU clock | 16,200,000 Hz first, 20,250,000 Hz as target |
| 115200 baud | 141 or 176 cycles per bit; error 0.3% or 0.1% |
| SD clock | N = 20 or 25 for at most 400 kHz; N = 0 gives 8.1 or 10.1 MHz |
| Serial pins | FPGA output 69, input 70, to the onboard USB bridge |
| SD pins | clock 83, command 82, data 0 to 3: 84, 85, 80, 81. Data 1 and 2 stay high |

Pins come from Sipeed's [uart](https://github.com/sipeed/TangNano-20K-example/blob/main/uart/src/top.cst)
and [nestang](https://github.com/sipeed/TangNano-20K-example/blob/main/nestang/src/nestang.cst)
examples. Clock, LED 15, 16 and 18, serial port, card and HDMI pins work on a board; the keys are unchecked.

**Size.** Before step 1 the design used 11,234 of 20,736 logic units; the 85% ceiling leaves
about 6,400. The [M0 plan](../m0/report.md#nano-headroom) allots 1,000 to the MMU
additions, 800 to ROM, serial port, timer and interrupts and 700 to storage: about
13,700 or 66%. These are allocations, not measurements; step 1 took about 230 to 380 and step 2 about 280 to 380. Step 3 brought the total to 12,021 to 12,479. The buffer and larger ROM need
about 4 of the 37 free BSRAM.

## Acceptance

Each step ends with these checks in simulation, on both clock settings, and a routed
build that meets the [timing policy](../roadmap.md#timing-policy).

1. **MMU and bus errors.**
   - User and supervisor see different pages at one address. MOVES reaches the user's.
   - PTESTR reports missing, protected, modified and good pages and a failed table
     access, and leaves the tables unchanged.
   - Each flush form makes a changed page-table entry visible.
   - 1.6.2's own busaddrerr2030 code classifies a missing page, a protected write and a
     bus error correctly, for data and for instruction fetch.
   - A long read across a mapped and an unmapped half can be repaired or skipped and
     repeats no side effect. TAS on a protected page reads nothing.
   - Unsupported commands and layouts halt visibly.
   - The existing restart suites still pass.
2. **Interrupts, timer and serial port.**
   - Every level enters its vector only above the current mask and wakes STOP.
   - Interrupts at random times during faulting and restarted instructions neither lose
     nor repeat a write.
   - 1,000 ticks take exactly 1,000 periods; a missed tick is reported.
   - Bytes pass both ways at 2% baud error; overrun and framing error are reported.
3. **SD card and boot.**
   - Against a card model: read, write, abort, bad CRC, error token, rejected write, long
     busy and a missing card. No bad block is reported as good.
   - The ROM loads and starts an image, and reports a damaged one.
4. **Kernel.** The nano68k kernel reaches the root prompt in simulation or, if that takes
   too long, as far as mounting root; the rest needs the board.

## Results

**Step 1, 2026-12-30, simulation:** all its checks pass.

- A self-checking program runs on the real CPU and MMU without wait states and with
  eight sets of random ones. Seven unsupported or nested cases halt.
- 1.6.2's own busaddrerr2030, extracted from its source, classifies every translated fault
  correctly in the same program.
- 16 versions with one deliberate defect each are all caught. The controls exposed gaps in
  the first test program and, through them, a real defect: PFLUSH of one page
  removed the page of the previous access instead of the one named.
- The boot program runs on the new map with separate supervisor root, TT0 and bus errors, at
  both clock settings. The earlier restart, audit, cache and bridge suites still pass.

**Step 2, 2026-12-30, simulation:** all its checks pass.

- Every level from 1 to 6 is tried against every mask, and STOP sleeps through a masked
  request. Then a user program crosses pages with read-modify-write, MOVEM, CAS, bit
  field and stack accesses and device reads. Meanwhile handlers on six levels take
  its pages away or write-protect them at random moments, and one handler faults itself. Every
  write, device read and interrupt must happen exactly once: six random runs, about
  400,000 clocks each. Not covered: level 7 and the M bit's second frame, which 1.6.2 does not use.
- This found a defect: TG68K acknowledged an interrupt with a bus cycle at FFFFFFFx, which our
  MMU answered with a bus error. The build copy now makes no bus cycle there.
- Timer and serial port pass their own bench. The boot program uses both through interrupts, checks
  RESET, prints a banner, echoes input and restarts the machine on Ctrl-R, at both clocks.
- All 14 deliberate defects are caught: 3 in restart under interrupts, 9 in the devices,
  2 in priority and RESET.

Post-route estimate of nano_video after step 2, Gowin V1.9.11.03 Education, GW2AR-18C C8/I7:

| | 64.8 / 16.2 MHz | 81 / 20.25 MHz |
|---|---:|---:|
| CPU Fmax, setup margin | 22.2 MHz, 27% | 22.9 MHz, 11.6% |
| The same after step 1 | 20.8 MHz, 22% | 25.4 MHz, 20% |
| Memory clock Fmax | 129.2 MHz | 139.7 MHz |
| Pixel clock Fmax (74.25 needed) | 123.0 MHz | 121.1 MHz |
| Worst setup slack between CPU and memory clocks | 10.2 ns | 6.0 ns |
| Read data pins, setup / hold slack | 8.4 / 1.1 ns | 5.2 / 1.3 ns |
| Logic of 20,736 | 11,887 (57%) | 11,848 (57%) |
| BSRAM of 46 | 9 | 9 |

Setup and hold paths meet the timing policy, 20.25 MHz only just. CPU Fmax moves by several MHz between
similar builds: an earlier form of the acknowledge fix, one gate in the MMU bridge, gave
21.9 MHz and missed the policy. 20.25 MHz needs checking again after every step. Nothing has
run on hardware.

**Step 3, 2026-12-30, simulation:** all its checks pass.

- The controller reads and writes blocks against a card model that checks command CRC, clock rate,
  data CRC and start tokens. Bad CRC, error token, rejected write, long busy, silent card, missing
  card and abort in both directions behave as specified. 8 deliberate defects are caught.
- The ROM starts a test image at both clock settings, also after a CRC error and from an old card
  with byte addresses. The image checks the state it gets, then writes and reads a block with
  interrupts. A damaged image, a wrong header, no image, an error token and a silent card each
  give their message and code.
- The card model follows the same reading of the SD specification as the RTL. Real cards may differ.
- The RAM check covers all 8 MiB only on hardware. Its loops suggest tens of seconds per
  boot; not measured.

Post-route after step 3, same tool; no violated endpoints:

| | 64.8 / 16.2 MHz | 81 / 20.25 MHz |
|---|---:|---:|
| CPU Fmax, setup margin | 22.3 MHz, 27% | 23.6 MHz, 14% |
| Memory clock Fmax | 124.0 MHz | 138.9 MHz |
| Pixel clock Fmax (74.25 needed) | 142.1 MHz | 117.4 MHz |
| Worst setup slack between CPU and memory clocks | 10.3 ns | 6.2 ns |
| Read data pins, setup / hold slack | 8.4 / 1.1 ns | 5.2 / 1.3 ns |
| Logic of 20,736 | 12,479 (60%) | 12,021 (58%) |
| BSRAM of 46 | 13 | 13 |

The card pins have no timing constraint. At full speed data has half a card clock, 49 ns or more,
to come back.

**HDMI reset release, fixed 2026-12-30.** Every build up to here had four violated endpoints that
earlier notes missed: the serializers' reset release against the 371 MHz clock, up to 3.4 ns late. Lanes
could start out of step. Now the serializers and the pixel divider leave reset while their
clock is stopped. With random start times and lane delays all 8 simulated starts are right; with a
running clock 7 of 8 are wrong. Both routed builds now have no violated endpoint, with CPU margins of 27% and 11%.

**Step 4, 2026-12-31, simulation:** the NetBSD 1.6.2 kernel starts from the card, mounts
root and runs a shell. Tests, limits and measurements are in the [port document](../os/nano68k-port.md#results).
The RTL did not change.

    scripts/check-fault.sh ../mini [locore.s of the 1.6.2 luna68k port]
    scripts/check-system.sh ../mini
    scripts/check-devices.sh

## Open

- **Keyboard and mouse** come from the [PC program](../host/README.md) over the serial line. The circuit is
  in, the [driver](input138.md#kernel-devinput0) is built and not tried; the PC program is not built.
- **Network** for remote X11: SLIP over the serial port works without new hardware but at
  about 11 KB/s. A faster link is undecided.
- Whether stale replay-log words in a frame can expose one process's data to another.

### Board results

**2027-01-01, one Tang Nano 20K, board revision not recorded.** JTAG ID 0x0000081B. Commit 35ae367,
Gowin V1.9.11.03 Education, loaded into SRAM only (flash unchanged). Serial port at 115200 baud
over the onboard USB bridge. Both builds have no setup or hold violations; Fmax is as in the table above.

| | 16.2 MHz | 20.25 MHz |
|---|---|---|
| Starts ending in "no boot image" | 2 of 2 | 2 of 2 |
| Ctrl-R to that message | 17.2 s | 13.8 s |

- The ROM stops before the card if a test fails, so each start passed its checks: all 8 MiB with two
  patterns, byte lanes, translation, faults with restart, bus errors, timer and serial interrupts, and RESET.
- The card in the slot started and sector 8 was read; it holds no boot image. Its type was not recorded.
- After the first load at 16.2 MHz the banner arrived garbled, the first byte shifted by one bit. The other three
  banners were right. The cause was not traced.
- Later the same day: HDMI shows the kernel's text and X, seen by eye on one monitor; the ROM loads and starts the
  NetBSD kernel from a 32 GB card; one block and a whole kernel (1,381 blocks) were written in SPI mode and read back
  unchanged. NetBSD and X: [port](../os/nano68k-port.md#on-the-board), [X server](../os/xserver.md#on-the-board).
- This card answers "illegal command" or "CRC error" to the command after CMD8 or CMD58 if that response was not read to its end. The ROM
  cuts both short too, and gets through only because it tries again; it has not been changed.
- **HDMI at 20.25 MHz** went black for moments while the [demo](../os/xdemo.md) drew, most in busy scenes; at 16.2 MHz it did not. Found by
  watching one monitor, each version for a few minutes at most:

| 20.25 MHz build | Seen |
|---|---|
| LVDS25, 3.5 mA, no bank voltage given (the tool assumed 2.5 V) | goes black in every scene |
| The same with lock monitors on the LEDs, so routed differently | less often; neither PLL lost lock, no underrun; a white pixel blinks at the right edge |
| First one with BANK_VCCIO=3.3, 10 bits of the bitstream changed | white pixel gone, goes black more often |
| LVCMOS33D, 8 mA, BANK_VCCIO=3.3, ELVDS_OBUF, as [nestang](https://github.com/nand2mario/nestang) does | stays on |

  The last one is now used for both clocks. So the output was too weak for this monitor; why memory traffic mattered was not
  measured. At 16.2 MHz the demo runs without a fault with it too.
- Not tested: temperature, long runs, other cards, monitors and cables.
