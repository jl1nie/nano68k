# 138K display and BitBLT

Contract for milestone 5. The scanout of the Nano ([scanout.md](scanout.md)) is reused unchanged in mode 0: 1280x720 at 60 Hz,
1 or 2 bits a pixel. New are its path to memory, its registers and, if measurements ask for it, a BitBLT circuit.

**Status: specified 2026-12-31. Memory path, registers, window and system pass in simulation and are routed; the kernel shows its console. X is measured; BitBLT passes in simulation, is routed and draws for Xnano. No board yet.**

## Memory

- The framebuffer is the last 512 KiB of RAM (FB_BASE = RAM_BYTES - 512 KiB). A 2-bit picture takes 225 KiB; the rest is for scrolling, glyphs and saved pictures.
- The CPU sees it at **FF800000 to FF87FFFF** too. bus040 turns this into the RAM address. The kernel reaches it through its existing
  transparent translation of FFxxxxxx (not cached, supervisor); programs get it by mmap of these addresses, not cached.
- Both addresses use L2's bypass, so memory is always current. The CPU's own caches are not covered: nobody may map the RAM address cached
  after the kernel has started. The kernel takes these 512 KiB out of its free memory.

## Sharing the memory port: rtl/memory/mem_share.sv

L2, display and BitBLT each have a port like L2's memory port; the controller sees one.

- Requests go out in the order granted. Priority: display, then L2 and BitBLT in turn. A request is never withdrawn or changed once valid.
- **Several reads may be outstanding, at most 8**, answered in order; a queue of owners sends each answer to its port. L2 itself never has more than one.
  This is a new demand on the memory controller: it must accept a read while earlier ones are on their way.
- No clock is added to an L2 request or answer when the others are silent.
- L2 waits for at most the reads of one display line (10) plus one BitBLT request; one more after the memory has stood still.
- Reset: with m_reset, the controller drops what is outstanding, as today.

## Fetching: rtl/video/scan_fetch.sv

Between scanout's 32-bit port and mem_share. scanout asks for 8 words at a time, one request outstanding, and always for a whole picture line.

- The first request of a picture line starts all its reads: 10 lines of 32 bytes with 2 bits, 5 with 1 bit. Later requests are served from the
  buffer. Nothing outside that picture line is read, so no old data can appear when the start address changes.
- When enable goes low: finish the request in hand, take and drop the outstanding answers, then be empty.
- Addresses are always aligned to 32 bytes; the start register guarantees it.
- With memory latency up to 64 clocks and L2 misses all the time, no underrun at 25 MHz (555 clocks a scanline).

## Registers: rtl/system/display.sv, FF022000, level 4 input 0

32-bit accesses only; other sizes and unlisted addresses are bus errors, as for the other devices. Reset, also by the RESET instruction, clears all.

| Offset | Name | |
|---|---|---|
| 00 | ID | 4E385644, read only |
| 04 | CONTROL | bit 0 on, bit 1 two bits a pixel, bits 3:2 turn: [portrait](portrait.md) |
| 08 | START | byte offset of the picture in the framebuffer, multiple of 128, taken at the start of the next frame |
| 0C | PALETTE | four gray levels, entry 0 in bits 7:0 |
| 10 | STATUS | bit 0: a frame has started, bit 1: underrun, bit 2: BitBLT is built in, bit 3: BitBLT busy, bit 4: BitBLT done, bit 5: can turn. Writing 1 clears bits 0, 1 and 4 |
| 14 | INTEN | interrupt while (STATUS and INTEN) is not 0; bits 0, 1 and 4 |
| 18 | FRAMES | counts frames, 32 bits |
| 1C | SIZE | framebuffer bytes, read only |

- CONTROL and PALETTE may be written at any time. The circuit takes scanout's enable low, waits until depth and palette may change, and raises it again.
  Software never waits.
- "A frame has started" means that START has been taken, so the old picture may be drawn on. scanout does not report this today: add an output,
  changing nothing else, and rerun check-video.sh.
- A picture that runs past the end of the framebuffer continues at its start; no other memory is ever shown.

## BitBLT: rtl/video/blit.sv, FF022040

**The measurement below asks for it: decided 2026-12-31.** STATUS bit 2 tells the driver; without it these registers are bus errors.

| Offset | Name | |
|---|---|---|
| 40 | DST | y in bits 31:16, x in bits 15:0, pixels |
| 44 | DBASE | byte offset of the destination picture, multiple of 32 |
| 48 | SRC | y, x as above |
| 4C | SBASE | byte offset of the source picture, multiple of 32 |
| 50 | PITCH | destination bytes a line in bits 31:16, source in 15:0, multiples of 32 |
| 54 | SIZE | height in 31:16, width in 15:0; 0 does nothing but reports done |
| 58 | COLOR | foreground bits 1:0, background bits 3:2 |
| 5C | COMMAND | writing starts: bits 1:0 operation, bits 3:2 raster operation, bit 4 transparent |

- Operations: 0 fill with foreground, 1 copy, 2 expand a source of 1 bit a pixel to foreground and background. Transparent: background pixels are not written.
- Raster operations: 0 source, 1 XOR, 2 AND, 3 OR with the destination. Destination and copied source have 2 bits a pixel.
- Copies with overlap in the same picture give the result of a copy through a second buffer, for every direction.
- Only the pixels of the rectangle change. Whole lines are written without being read when the raster operation permits; edges use byte enables, and read
  first when a byte is shared.
- Registers may not be written while busy; such a write is ignored except for the bus acknowledge. CPU writes to the framebuffer made before COMMAND
  are seen. The driver waits for "not busy" before it touches the picture itself.
- All addresses wrap inside the framebuffer: a wrong command can never reach other memory. So the kernel may map this register page into the X server, which then
  starts commands without a system call.
- "Seen" includes writes that still wait in L2's store buffer: the first BitBLT request waits until L2's memory port has been idle for one clock after COMMAND.
  Done is reported when the memory port has taken the last write; a later CPU read then gets the new data, because the controller keeps the order.
- At most 4 reads outstanding, so that L2 keeps its share. The RESET instruction and dev_reset stop a command, but a request on its way is completed.
- Readback: the registers give what was written, without the bits the circuit does not keep; COMMAND reads 0. Operation 3 does nothing and reports done.
  Transparent has an effect on expand only.
- The direction of a copy is chosen from the two first pixels when both pitches are equal, whatever the bases: right for rectangles that start less than
  256 KiB apart. With different pitches it goes from the top and left, and overlapping rectangles are not defined. Nor is a destination wider than its pitch.
- Speed at memory latency 16, display on, nothing else: a copy of 1000x600 pixels, source and destination equally aligned in 32 bytes, takes at most 60,000 clocks
  (2.4 ms); moved sideways by any number of pixels at most 90,000; a fill at most 30,000. A 6x13 glyph takes at most 1,500 clocks from COMMAND to done.
- It must not lower the CPU clock: shifter and masks are pipelined, no path from memory data through the shifter to memory data in one clock.

## Measurement that decides

NetBSD 1.6.2 with Xnano on the whole-system bench at 25 MHz, memory latency 16 and 32, display on, two bits. The CPU draws. Build blit.sv if either fails:

1. scrolling a text area of 1000x600 pixels by one text line takes at most 50 ms;
2. from a key arriving to the character in memory in xterm takes at most 50 ms.

**Result, 2026-12-31** (sim/ap040/n138-xspeed.txt, display on, xterm of 166x46 characters, 6x13 font): point 1 fails, point 2 passes.

| | Latency 16 | Latency 32 |
|---|---:|---:|
| Enter in xterm: two lines of scrolling and a message, per line | 79 ms | 105 ms |
| Framebuffer writes per line | 37,944 | 37,944 |
| Key to the last pixel of its character | 11 ms | 12 ms |

The difference of 26 ms per line is about one uncached read of 16 more clocks for every long word, so nearly all of the time is the copy. The script's mark "100 lines
scrolled" is not used: it is set when the shell has written the lines, before xterm has drawn them.

**With BitBLT, 2026-12-31**, same script, latency 16, one run: Enter, two lines of scrolling, takes 20.5 ms from the first to the last pixel, so **10 ms per line** by the same count
(before: 157.8 ms and 79 ms). From the key to the last pixel 40 ms (before: 179 ms). Memory writes 11,304 (before: 75,888), now whole lines of 32 bytes for the most part. A key to its
character stays at 11 ms: glyphs are still drawn by the CPU. The picture after the script is the same as without BitBLT in every pixel. Latency 32 was not measured with BitBLT.
A session with twm, xclock, xcalc and two xterms was drawn once by the circuit and once by the CPU with the same server; the two pictures
are identical, 3 s and 8 s after the last window (script sim/ap040/n138-x.txt). Bus errors: 0.

Acceptance point 7, console: the picture at the first shell question agrees with the serial line in all 45 rows (scripts/check-screen.py; the 138K bench's log needs its "@@" lines
removed and carriage returns put back first).

Rough estimate for 1, made before: 37,500 long words of picture at 20 to 30 clocks each for read and write, 30 to 45 ms. Close to the limit, so it is measured, not assumed.

## Acceptance

1. **mem_share:** three random ports against a reference memory, random latency and ready, 1 to 8 reads outstanding; every answer reaches its owner in order; the waiting limits
   and "no clock added" are checked. Broken variants fail: owner queue wrong by one, priority reversed, ninth read let through, request changed while waiting.
2. **scan_fetch with scanout:** whole frames in both depths, every pixel, at latency 1, 16 and 64 while the L2 port asks without pause; changes of START between and during frames;
   switching off in the middle of a fetch and on again; underrun when memory is stopped, and recovery. Broken variants: one read too few, old answers kept after switching off.
3. **display:** every register, refused accesses, interrupt, CONTROL and PALETTE written at random times without breaking scanout's rules.
4. **bus040:** both framebuffer addresses reach the same memory with bypass, first and last byte; the existing check still passes.
5. **System:** a program on the CPU draws a pattern and the bench compares the picture pixel by pixel; the existing boot check still passes with its counts.
6. **Fit:** the routed system with display still meets 25 MHz on the GW5AST-138C, pixel clock 74.25 MHz.
7. **NetBSD:** console text on the screen matches the serial line; then the Xnano checks of [xserver.md](../os/xserver.md); then the measurement.
8. **blit, if built:** random commands of all kinds against a pixel-by-pixel model, including one-pixel, unaligned and overlapping rectangles, with display and L2 busy; no byte outside changes.

## Order of work

Each step is one commit with its checks: (1) mem_share, scan_fetch; (2) display, bus040 window, system; (3) fit; (4) kernel driver; (5) Xnano and measurement; (6) blit if needed.

## Results

2026-12-31, step 1, simulation only (Verilator 5.032), scripts/check-display.sh, random seeds, about 45 s on 24 cores. No synthesis or timing.

- **Point 1:** six runs of 200,000 requests or more pass. With the display limited to 10 reads and then a pause, L2 and BitBLT waited for
  at most 11 requests. With all ports asking without pause, L2 and BitBLT starve for thousands of requests, as the display's priority implies.
  Broken variants caught: owner queue wrong by one, priority reversed, ninth read, request changed while waiting, no turns, a write overtaking
  the other port whose read waits for the limit of 8.
- "In turn" therefore means: while the port whose turn it is waits, also for the limit of 8, the other sends nothing, not even a write.
- **Point 2:** seven runs pass (both depths at latency 1, 16 and 64, and one with BitBLT also asking), memory taking a request a clock.
  Broken variants caught: one read too few, old answers kept after switching off, old answers kept after an abandoned line.
- Longest time from scanout starting a line's fetch to its last word, of a scanline's 555 clocks, in one run of the script:

| Memory latency | 2 bits | 1 bit |
|---|---:|---:|
| 1 | 116 | 64 |
| 16 | 128 | 79 |
| 64 | 179 | 127 |

  These exclude lines while the bench stops the memory. Other seeds give other figures; up to 200 clocks have been seen.
- After a stopped memory L2 can wait for one request more than the limit above: an old display read not yet taken goes out before the new line's ten.
- scan_fetch tells a new picture line from the next part of one by time: scanout asks for the next part in the clock after the last word.
  A change to scanout's memory side must keep that.
- scan_fetch keeps its addresses inside the framebuffer: an offset beyond it wraps to its start.
- check-video.sh passes (without the Gowin library).

2026-12-31, step 2, simulation only:

- **Point 3:** scripts/check-display.sh passes: sim/tb_display.sv at 25 and 34 MHz, 8 whole frames each, depth, palette or "on" written at
  random times (more than 450 times off). Nine broken variants of display.sv are caught.
- **Point 4:** scripts/check-bus040.sh passes, with a run without framebuffer; a window that is not moved to FB_BASE is caught.
- **Point 5:** scripts/check-boot040.sh runs sim/ap040/display_image.S from the card on the whole system with 1 MiB of RAM: four pictures of 921,600
  pixels each match, one of them after a restart by command made while the display was fetching; the RESET instruction is checked too.
  12.0 million clocks, 43 s. The other 22 cases pass and the 8 broken ROMs are caught, as before.
- The boot ROM's work area, the top 64 KiB of RAM, lies in the framebuffer and so now bypasses L2. In one run of the OS bench the kernel was
  loaded at 1.223 s instead of 1.213 s.
- The OS bench without +display ran 600 ms of simulated time in 34.8 and 36.1 s of CPU, before the change 34.4 and 34.9 s (loaded machine, two runs).
  Its memory model, and that of the boot bench, now takes a request a clock with up to 8 reads outstanding; a write no longer occupies it.

2026-12-31, step 3, the system with display placed and routed on the GW5AST-138C by Education 1.9.11.03, constraints 33.75 and 74.25 MHz: CPU clock 33.56 MHz, pixel clock 170 MHz,
no hold violations; 55,147 logic units (40%), 14,875 registers, 233 of 340 block RAMs, 21 DSP blocks. So the required 25 MHz are met with margin, 33.75 MHz just not (five
endpoints, before 34.7 MHz without display). Memory controller, HDMI output, pin constraints and pin delays are missing.

With BitBLT, same tool and constraints: CPU clock 31.5 MHz, pixel clock 167 MHz, no hold violations; 62,317 logic units (46%), 17,302 registers, 249 block RAMs (74%), 22 DSP blocks.
The 19 slowest paths looked at are all inside the CPU, none in the BitBLT circuit. 25 MHz are met; 33.75 MHz now need work on placement or on the CPU.

2026-12-31, step 4: NetBSD 1.6.2 finds the display and draws its boot messages; seen in a picture taken from the framebuffer, not compared with the serial line yet.

Choices of display.sv that the text above leaves open:

- FRAMES counts the frames that have started, so it stands while the display is off.
- STATUS bit 1 is set when scanout's underrun flag rises. That flag stays until scanout is switched off, so after clearing the bit a further
  underrun is reported only after the display has been switched off and on (a change of depth or palette does that).
- A restart also resets the pixel side of scanout, as its contract demands that both resets overlap: the sync signals start again.

2026-12-31, step 6 (BitBLT), simulation only (Verilator 5.032); not synthesised, so nothing about resources or clock:

- **Point 8:** sim/tb_blit.sv (in scripts/check-display.sh) puts blit.sv behind a real mem_share with display reads, and a CPU on a real l2_cache, and compares
  the whole framebuffer with a pixel-by-pixel model after each command. 3,000 random commands each at latency 1, 16 and 64 pass, with writes to the registers
  while busy, commands started after CPU writes still in L2's store buffer, and both kinds of reset during a command. 12 broken variants of blit.sv are caught,
  and 3 more of display.sv for the registers. With latency 1 no more than 2 reads are ever outstanding, with 16 and 64 there are 4.
- Clocks from COMMAND to done at latency 16, memory taking a request a clock, display reading, nothing else:

| Command | Clocks | Limit |
|---|---:|---:|
| Copy 1000x600, aligned (from x=0 or x=1 in both) | 39,785; 39,968 | 60,000 |
| Copy moved 1 pixel left; right | 40,396; 40,630 | 90,000 |
| Scroll up 13 lines, 1000x600, overlapping | 39,791 | 60,000 |
| Fill 1000x600, from x=0; x=1 | 20,036; 20,213 | 30,000 |
| 6x13 glyph; transparent | 308; 667 | 1,500 |

- **Point 5** again: sim/ap040/display_image.S now has the CPU start six commands (fill, two overlapping copies, one with its interrupt, two glyph
  expansions from a source written just before, XOR) and a fifth picture matches. After a restart the boot ROM's test of the address lines leaves one word
  in the framebuffer (offset 0 with 1 MiB of RAM); the bench expects it. The 22 boot cases pass, the 8 broken ROMs are caught, check-bus040.sh passes.
