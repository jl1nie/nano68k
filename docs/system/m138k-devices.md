# 138K devices: interrupts, time, serial port, SD card, boot ROM

2026-12-31. **Status: step 1 of the acceptance is built and tested in simulation; the rest is specification.** These blocks hang on the device port and the DMA port of
the [bus adapter](bus040.md). What the NetBSD 11.1 kernel expects is in the [138K system plan](m138k.md). Display, keyboard, mouse
and network are not covered; they get addresses here and specifications of their own.

## Decisions

1. **Interrupt controllers, timer, clock of day and control keep virt68k's registers**, so their kernel drivers stay unchanged.
2. **The console is a plain serial port with our own driver**, not virt68k's console. This changes the
   [earlier proposal](m138k.md#proposal). That driver treats output as finished when its command register has been written: it
   releases the buffer at once, holding a spin lock meanwhile. With a real 115,200 baud line the hardware would have to stop the CPU
   until the data fits into a FIFO: 1,024 characters, the default terminal queue, take 89 ms. It would also need a bus
   master. The disk needs our own kernel anyway.
3. **The SD card uses its native 4-bit mode with DMA**, not the Nano's SPI controller. The driver becomes a host controller under
   NetBSD's sdmmc(4), which brings card detection, partitions and the ld disk.

| One 512-byte sector, CPU at 25 MHz, calculated | Time on the wires | Short boot, 10,973 sectors |
|---|---:|---:|
| SPI at 12.5 MHz (Nano's controller) | 330 us | 3.6 s |
| Native, 4 bits at 12.5 MHz | 83 us | 0.9 s |
| Bench disk used so far | 51 us | 0.6 s |

The card's own access time comes on top. SPI without DMA would also cost the CPU a copy of every sector.

Sipeed lists the Console's slot as ["4-bit SDIO/MMC or SPI mode"](https://wiki.sipeed.com/hardware/en/tang/tang-console/mega-console.html). A
[published pin file](https://github.com/MiSTle-Dev/MiSTeryNano/blob/main/src/tang/console138k/atarist.cst) for this board drives all four lines. The slot
of the older Mega 138K Dock is listed as 1-bit, so the controller must also work with one.

## Addresses and interrupts

Every page is 4 KiB. The kernel numbers input i of controller n as 8 + 32(n-1) + i.

| Device | Address | Interrupt |
|---|---|---|
| 6 interrupt controllers, n = 1 to 6 | FF000000 + 1000(n-1) | CPU level n |
| Timer | FF006000 | level 6 input 0, number A8 |
| Clock of day | FF007000 | level 6 input 1, number A9; the kernel leaves it off |
| Control | FF009000 | none |
| Serial port | FF020000 | level 5 input 0, number 88 |
| SD card | FF021000 | level 3 input 0, number 48 |
| [Display](../video/display138.md) | FF022000, FF800000 | level 4 input 0, number 68 |
| [Keyboard and mouse](input138.md), not built | FF023000 | level 2 input 0, number 28 |
| Boot ROM, 64 KiB | FFFF0000 | none |

Terminal and disk code both block levels up to 5. The serial port is on 5 so that it can interrupt the disk's handler and
not the other way round. FF008000 and FF010000 (virt68k's console and virtio) stay empty.

- Registers are 32 bits, big-endian. A read or write of any other size, a write to the ROM and any address without a device give a bus
  error and change nothing. Unused offsets inside a device's page read 0 and ignore writes.
- One access has its effect exactly once, in the clock before the acknowledge or earlier.
- **An interrupt that a register access ends or masks is gone from the CPU's level inputs by the time the CPU sees the
  acknowledge.** Otherwise the kernel takes it again and reports it as spurious.
- The CPU's RESET instruction and system reset put every device into its reset state, except that RESET keeps the time, the clock
  of day and the overlay. A DMA request already offered to the bus adapter is completed, and its answers are thrown away.

## Interrupt controller

| Offset | | |
|---|---|---|
| 00 | r | Number of pending, enabled inputs |
| 04 | r | Pending and enabled inputs, one bit each |
| 08 | w | Disable all |
| 0C | w | Disable the inputs whose bits are 1 |
| 10 | w | Enable the inputs whose bits are 1 |

Inputs are levels: nothing is stored, and the device ends its request. The CPU sees the highest level with a pending enabled input.
QEMU's "disable all" also forgets pending inputs; here an active one shows up again when it is enabled.

## Timer and clock of day

Two copies of one device. The clock of day counts from 1970, the timer from reset.

| Offset | | |
|---|---|---|
| 00 | rw | Time in ns, low half. Reading it holds the high half for 04; writing sets the time together with 04 |
| 04 | rw | High half: the held value; writing prepares it |
| 08 | rw | Alarm, low half. Writing starts the alarm |
| 0C | rw | Alarm, high half |
| 10 | rw | Bit 0 interrupt enable |
| 14 | w | Stop the alarm |
| 18 | r | Bit 0 alarm running |
| 1C | w | Clear the interrupt |

- Time advances by exactly 1/f per clock on average, with no long-term error against the CPU clock: 40 ns at 25 MHz, 800/27 ns at 33.75 MHz. It
  never goes backwards.
- An alarm fires once, at most four clocks after its time. One that is already past when started fires at once: the kernel
  sets each tick from the one before, so ticks served late are made up and none is lost.
- An alarm that fires while the interrupt is disabled stays pending.
- If an interrupt handler reads the time between the two reads of the code it interrupted, that code may combine two
  values. This is only wrong when the low half wraps in between, once in 4.3 s. The registers are given, so we accept it, as QEMU does.
- There is no battery: the clock of day starts at 0, and NetBSD then takes the time from the root file system.

## Control

| Offset | | |
|---|---|---|
| 00 | r | Features: 1 |
| 04 | w | 1 reset, 2 halt, 3 panic |
| 10 | r | Machine ID, 4E383438 |
| 14 | r | Version of this interface, 1 |
| 18 | r | CPU clock in Hz |
| 1C | r | RAM in bytes |
| 20 | rw | Progress code, low byte, shown on LEDs |
| 24 | rw | Bit 0 ROM overlay, 1 after system reset. Writing 0 ends it; it cannot be set again |
| 28 | r | Keys; bit 15 short run (simulation) |

A command's write is never acknowledged, so the CPU stops at that instruction. The command takes effect once the serial port has sent
everything and the SD controller's DMA is idle; other values are ignored. Reset restarts the whole system
from the ROM. Halt and panic keep the CPU stopped until a key is pressed, which restarts the system; their LED codes differ. Offsets from 10 are ours.

## Serial port

The Nano's port with 32-bit registers and longer FIFOs. 8 data bits, no parity, 1 stop bit.

| Offset | | |
|---|---|---|
| 00 | rw | Read takes one received byte, write queues one |
| 04 | r, w1c | Bit 0 byte received, 1 room to send, 2 sender idle, 3 overrun (w1c), 4 framing error (w1c) |
| 08 | rw | Interrupt enable: bit 0 byte received, bit 1 send FIFO at most half full |
| 0C | rw | CPU cycles per bit, at least 16 |

FIFOs hold 256 bytes each: 22 ms of reception at 115,200 baud. A write to a full FIFO is dropped; a read from an empty one gives 0. No flow control.

- Offset 0C starts at 115,200 baud after system reset. It has 16 bits; smaller values than 16 become 16. Change it only while the sender is idle.
- When the receive FIFO is full, the new byte is lost, the old ones stay, and overrun is set. An error that occurs in the clock in which its bit is cleared stays set.
- A byte with a framing error is still stored. After it, reception waits for the line to go high and low again, so a held line (break) gives one zero byte.
- A low pulse shorter than half a bit is ignored. Reception tolerates a sender 2% too fast or too slow.
- The RESET instruction disables interrupts and clears received bytes and errors. **What was queued for sending is still sent**, at the same speed.
- Only 32-bit accesses are allowed, as for the other devices. Unused offsets read 0.

## SD card

| Offset | | |
|---|---|---|
| 00 | rw | Bit 0 four data lines, 1 interrupt enable, 2 clock on, bits 15:8 N: SD clock = CPU clock / (2(N+1)) |
| 04 | rw | Command argument |
| 08 | w | Command, starts it: bits 5:0 index, 6 response, 7 long response (136 bits), 8 check its CRC, 9 check its index, 10 wait while busy, 11 data, 12 data comes from the card |
| 0C | r, w1c | Bit 0 busy, 1 done, 2 no response, 3 bad response, 4 data timeout, 5 data error, 6 segment error (1 to 6 w1c) |
| 10-1C | r | Response without its CRC byte: the 32 bits of a short one at 10; of a long one bits 39:8 at 10 up to bits 127:104 at 1C, as sdmmc(4) wants them |
| 20 | rw | Bits 31:16 block length in bytes: 8, 64 or 512; bits 15:0 number of blocks, 1 to 128 |
| 24 | rw | Timeout for data and busy, in SD clocks |
| 28 | r | Blocks completed without error |
| 2C | w | Abort |
| 100-1FC | rw | 32 segments: physical address, length in bytes |

- **Data goes straight between card and RAM** through the adapter's DMA port. Segments are used in order; a block may span several. Addresses and
  lengths must be multiples of 16, but the last length may be a multiple of 8; they must lie inside RAM and add up to all blocks. Otherwise
  bit 6 is set and the command is not sent. Short blocks are needed because the driver reads the card's registers as 8 and 64 bytes. A 64 KiB request of NetBSD needs at most 17.
- **Data is never lost to a late memory:** the controller stops the SD clock until it can go on. DMA uses 16-byte bursts,
  one every 64 CPU clocks at full speed.
- Read: every data line's CRC16 is checked. Write: CRC16 is sent, the card's answer must be "accepted", and busy ends before the next block.
- done rises when response, data, busy and the last DMA write are all finished. From then on a CPU read gets the
  new data. **A block with an error is never counted at 28**, and the transfer stops there. RAM behind the counted blocks is undefined.
- A new command clears bits 1 to 6. While busy, only status, block count and abort work; other writes are ignored and other reads undefined.
- Abort ends the data transfer or the wait for busy, and sets done. A command on its way is still sent and its response awaited, at most 250 SD clocks, because a
  card that got half a command would swallow the next one. Data received by then is still written, so the count at 28 stays true.
- The RESET instruction aborts too, disables the interrupt and then clears all registers except the segments; wait for busy to end before the next command.
  After a reset the clock is off and N is 255. A command turns the clock on while it runs.
- Invalid block lengths and counts, and a segment of length 0, also set bit 6.
- No response within 64 SD clocks sets bit 2. Everything also works by polling, for the ROM and crash dumps.
- Software sends CMD12 after a multi-block transfer, as sdmmc(4) does by default. Blocks the card sends beyond the count are ignored.
- Only 3.3 V and default speed, at most 25 MHz. N = 0 gives 12.5 or 16.9 MHz; start with at most 400 kHz. No card detect line is known.

The CPU's caches do not see DMA. The driver uses bus_dmamap_sync before and after each transfer, and a bounce buffer
for memory that does not start and end on 16 bytes, so a cache line never holds both DMA data and something else.

## Boot ROM

1. After system reset the overlay shows the ROM at 0, for the reset vectors only: the start address lies at FFFF0000 and the
   first instructions end the overlay. Data cache and MMU are off. The program moves into the top 64 KiB of RAM and runs from there with the instruction cache on.
2. Banner. Test of RAM: address and data lines over the whole size, after pushing the test words out of L2, and every word of the ROM's own area.
   With key 0 held, every word of RAM. Then one timer interrupt.
3. The card starts at no more than 400 kHz and continues with four lines at half the CPU clock. Then the kernel is loaded in the
   [Nano's boot image format](nano.md#boot) with these differences: the magic is 4E383438, so neither machine starts the other's image; the load address is a multiple of 16
   and at least 400; image and records end below the top 64 KiB. Three tries per read, up to 64 KiB each. The sum is checked.
4. The ROM writes the boot record behind the kernel and jumps to the entry as QEMU's virt machine does: supervisor mode, interrupts masked,
   MMU off, caches off and empty, VBR 0, all interrupts disabled at their sources.
5. On any error it prints the reason, sets bit 6 of the progress code and stops; Ctrl-R on the serial port restarts the machine. So does an unexpected exception, printed with
   vector offset and address.

Progress codes: 1 RAM, 2 move, 3 interrupt, 9 card, 10 header, 11 kernel, 12 start.

The image starts at card sector 8. The first 8 MiB of the card belong to label and image, because an 11.1 kernel has over 3 MiB; file systems start at sector 16384.

Records: the ones for machine, CPU, FPU, MMU, memory and command line, then controllers, timer and control as in QEMU. The console and virtio records are left
out. One record of our own, tag 86E8, holds longs: version 1, CPU clock in Hz, serial address and interrupt, SD address and interrupt,
framebuffer address and size, or 0. The unmodified kernel would only report it as unknown.

## Kernel changes for the board

- Early console and tty driver for the serial port; the SD host controller for sdmmc(4); attachment of both from record 86E8.
- Optional: the timer as a timecounter. The 11.1 kernel has only the 10 ms tick on this platform, so times are that coarse.

The virtio correction is needed in simulation only.

## Acceptance

Each step has a self-checking bench with broken variants that must fail, and ends with a commit.

1. **Controllers, timer, clock, control.** Every register, size and unmapped address. Random inputs against a model. Alarms past, near and across the
   wrap of the low half; time exact over a million clocks at both frequencies. Then the unmodified GENERIC kernel boots with these
   blocks in RTL and the bench's console and virtio disk, without spurious interrupts other than the known one at attach.
2. **Serial port.** The Nano's tests with the longer FIFOs, plus random traffic both ways while the reader pauses.
3. **SD controller**, against a card model written from the SD Simplified Specification, 1 and 4 lines: random reads and writes with random segments and all three block lengths, compared with a
   reference, while the CPU uses the same L2 lines' neighbours and DMA waits at random. Every error bit, produced by the
   card model: silence, bad CRC in response and data, wrong index, rejected write, endless busy. Abort and RESET at random moments, after
   which the next command works and memory outside the segments is untouched.
4. **ROM** boots a small program from the card model, and reports each failure of the card and the image.
5. **System:** our 11.1 kernel boots from the card model through ROM, adapter, L2 and all devices to a shell, runs sim/ap040/work.txt with the same
   output as QEMU, and restarts by itself.
6. **Size and speed:** devices, adapter and L2 meet 33.75 MHz when routed. Target for the devices, not an estimate: at most 4,000 logic units and
   16 block RAMs with the ROM. CPU, adapter and L2 now use 207 of 340.

## Results

**Step 1, 2026-12-31:** rtl/system/virt_devices.sv with intc.sv and clock_ns.sv. scripts/check-virt-devices.sh passes with three seeds at each of 25 and
33.75 MHz, about 1.1 million clocks each, and catches all 13 broken variants. Routed alone with registers around it on the GW5AST-138C at
33.75 MHz: 93.4 MHz, no setup or hold violations, 970 logic units including those registers, no block RAM. The unmodified kernel boots with
these circuits (sim/ap040/tb_virt.sv with +l2=1 +lat=16): login prompt at 10.2 s, shell at 21.7 s, ls and ps, done at 25.2 s, no bus errors. **One
condition was not met:** besides the spurious interrupt at attach there was one more, at 19.7 s. It comes from the disk, and the unmodified
driver causes such interrupts with the bench's own models too ([explanation](m138k.md)). We take it for the same fault, but did not trace this one.
Two runs with the corrected driver, same circuits, have shown none after attach in their first 22 s.

**Step 2, 2026-12-31:** rtl/system/serial.sv, tested behind virt_devices.sv. scripts/check-serial.sh passes with three seeds at each of 25 and 33.75 MHz, 3,000
random bytes each way with pauses of the reader, and catches all 16 broken variants. The bench measures every bit sent in clocks. Both blocks
routed together with registers around them at 33.75 MHz: 105.6 MHz, no setup or hold violations, 1,207 logic units including those registers, two block RAMs. No kernel driver uses the port yet.

**Step 3, 2026-12-31:** rtl/system/sd_host.sv with the card model sim/sd_native.sv, through bus040 and L2. scripts/check-sd-host.sh passes with six seeds, about 1,000 card
commands each, half of the random transfers with a fault, an abort or a RESET. After every transfer all of RAM and the whole card are compared. All 20 broken variants
are caught. Routed alone with registers around it at 33.75 MHz: 84.3 MHz, no setup or hold violations, 1,718 logic units including those registers, two block
RAMs. The bench runs at 25 MHz only; the controller has no part that depends on the CPU's frequency.

- The card model was written from the same specification as the controller. **No real card has been tried**, and the delays of pins, board and card are not in the timing constraints yet.
- If a response is bad or missing, short blocks may already have arrived before it; they are written and counted.

**Step 5, NetBSD drivers, 2026-12-31, whole-system simulation at 25 MHz, card model:** NetBSD 11.1 with the drivers in os/netbsd/virt68k starts from the card to a login.
Its disk test makes 400 transfers (237 aligned, 163 not) while the card gives a bad CRC on a read, a rejected write, no response, a bad response and data that never comes: all are
retried, 0 failures. Restarting failed because of the fault below, and has not been repeated with 11.1 since. No real card was used. NetBSD 1.6.2's results are in
[its port](../os/nano68k-port.md#the-same-port-on-the-138k).

**Restart fault, found and fixed 2026-12-31:** the AP68040 keeps its caches through a reset, and serves hits from the data cache even while CACR disables it.
NetBSD 11.1 restarted with address 4 in that cache, so the CPU took a wrong start address instead of the ROM's and halted. Now the CPU's CDIS input is
active while the overlay is on. The ROM ends the overlay in its second instruction and empties the caches before it reads any RAM. The "restart" case of check-boot040.sh leaves wrong
vectors in the cache; it fails without the fix.

**Step 4, 2026-12-31:** rtl/system/boot040.S (1,848 bytes) in rtl/system/m138k_system.sv, which joins CPU, adapter, L2, all devices and the ROM. scripts/check-boot040.sh
runs it at 25 MHz with the card model and a memory of 512 KiB: 22 cases pass. The small image starts from block and byte addressed cards and after one or two bad
reads, checks the state it is started in and the whole record, and can restart the machine. Every failure is reported with the right text and progress code: memory address and data
lines, no timer interrupt, no card, card not ready, six damaged images, lasting read errors, an unexpected exception. Ctrl-R works after a card is inserted. All 8 broken ROMs are
caught. An address in the device area without a device gives a bus error. **No kernel has been started this way yet.**

**Whole system routed, 2026-12-31** (estimate of the tools, one run): m138k_system with the Gowin version of the CPU on the GW5AST-138C, constraint 33.75 MHz: 34.7 MHz, slack 0.84 ns, no setup
or hold violations. 54,318 logic units (40%), 14,501 registers, 215 of 340 block RAMs, 21 DSP blocks. The slowest paths are all inside the CPU. The memory controller, video, pin
constraints and pin delays are missing, and the memory port ended in registers, so the margin at 33.75 MHz is thin; at the required 25 MHz it is 11 ns.

## Open

Pins and pull-ups against the schematic. Whether the USB bridge passes the serial port through unchanged: another project [reuses its
pins](https://github.com/MiSTle-Dev/C64Nano/blob/main/src/tang/console138k/c64nano.cst) with firmware of its own. The Console's two USB-A sockets
[reach the FPGA](https://github.com/nand2mario/snestang/blob/main/src/boards/console.cst), a possible way to a keyboard and mouse. High-speed SD at 50 MHz.
