# BitBLT for the Nano 20K

Fills and copies rectangles of the two-bit picture, so that scrolling and moving windows do not wait for the CPU. Needed most in [portrait](portrait.md): the CPU would take about 0.2 s, an estimate,
to scroll a whole page by a line. **Status 2027-01-02: runs on the board at both clocks, used by X; see [Results](#results).**

The [138K's circuit](display138.md#bitblt-rtlvideoblitsv-ff022040) works on 256-bit lines and takes 5,833 LUTs; the Nano has about 8,000 free. So this is a new, small circuit with the same registers:
the X server's code for the 138K drives both.

## Registers

In the video page, 40040000, at the same offsets as on the 138K. Whole words of 16 bits are written and read; a long is its high half, then its low half.

| Offset | Name | |
|---|---|---|
| 10 | STATUS | bit 2 reads 1: BitBLT is built in; bit 3: busy. Writes do nothing. No interrupt |
| 40 to 58 | DST, DBASE, SRC, SBASE, PITCH, SIZE, COLOR | as on the 138K |
| 5C | COMMAND | as on the 138K, starts with the write of its low half at 5E |

What [display138.md](display138.md) says about these registers holds here, with these differences:

- The framebuffer is the last 256 KiB of RAM (7C0000). Addresses wrap inside it: no command can reach other memory.
- Operations 0 fill and 1 copy, all four raster operations. **2, expand, does nothing** like 3, and is done at once; the CPU draws glyphs.
- Base and pitch count in 32 bytes as there. Rectangles may start and end at any pixel, source and destination may overlap in any direction.
- Writes while busy are ignored. The RESET instruction stops a command; a memory request on its way is completed.
- CPU writes made before COMMAND are seen by it. Once STATUS reads not busy, every CPU read gets the new pixels.

## The CPU's cache

Until now the CPU was the only writer of memory. **At most one cache line (4 bytes) of the framebuffer is in the cache at any time**: filling another one removes it. It is also removed when a command starts and
when it ends, before STATUS says so. So a long read of the picture still takes one memory access, and nothing old is ever read. This concerns physical addresses in the last 256 KiB only, in both
places where RAM appears; everything else is cached as before. The path that decides about a hit must not get longer.

## Memory

- sdram_ctl gets a third port for bursts of 1 to 9 words, read or write, with byte enables for the first and last word. The three ports take turns: each waits for at most one refresh and one transfer of each of the others.
- The circuit runs on the memory clock. It works on up to 8 words of the destination at a time: reads the source, reads the destination if the raster operation or a shared byte asks for it, writes. A piece is read
  completely before it is written.
- With BitBLT busy a CPU request waits at most **800 ns**; otherwise 600 ns as in [sdram.md](../memory/sdram.md). The display never has an underrun.

## Acceptance

1. Bench: the circuit with the real sdram_ctl, SDRAM model, scanout (landscape and both portrait directions) and the real cpu_cache with a CPU that works all the time in other memory and, between commands, reads and writes the
   framebuffer. After each of at least 1,000 random commands for each clock the whole 256 KiB equal a model computed pixel by pixel, memory around it is unchanged, and CPU reads are right at once. No underrun. Included: every shift, sizes 0 and 1,
   single pixels, overlap in all directions, wrapping, register writes while busy, RESET during a command, CPU writes just before COMMAND.
2. Broken variants are caught, at least: wrong direction, old cache line kept at start, at the end, mask of an edge, no wait for the CPU's buffered write, command not kept inside the framebuffer.
3. Speed at 81 MHz, two-bit portrait display on, CPU idle: copy 720x1264 by 16 lines up at most 8 ms; copy 640x465 by 15 lines at most 3 ms; fill 720x1280 at most 4 ms; a 16x16 fill at most 10 us from COMMAND.
4. check-sdram.sh, check-system.sh, check-video.sh pass, and the cache's own tests.
5. Routed with everything else at both clocks without violations. Aim: at most 1,500 LUTs and 2 block RAMs more.
6. Board: X with BitBLT and with the CPU alone (`XNANO_CPU`) gives the same picture; xgray is measured with both, in portrait.

Software: the kernel gives the register page to mmap as on the 138K and waits for the circuit before it clears the picture. A system without the circuit (parameter `BLIT=0`, used by the long NetBSD
simulations, whose memory has no port for it) says so in STATUS, and the CPU draws.

## Results

2027-01-02.

**Simulation** (scripts/check-blit20.sh, check-sdram.sh, check-system.sh, check-video.sh): 1,000 random commands at each clock leave the framebuffer as the pixel model says, CPU reads right after a command are
right, no underrun; 9 broken variants are caught. Worst wait of the CPU for a grant with everything busy: 617 ns at 81 MHz, 679 ns at 64.8 MHz (limit 800); without BitBLT 346 and 463 ns.
A restart during a command is not tested; RESET is. Clock-level SDRAM model, portrait display on, CPU idle:

| | 81 MHz | 64.8 MHz | Limit at 81 |
|---|---:|---:|---:|
| Copy 720x1264 by 16 lines | 3.23 ms | 4.12 ms | 8 ms |
| Copy 640x465 by 15 lines | 1.04 ms | 1.33 ms | 3 ms |
| Fill 720x1280 | 1.44 ms | 1.84 ms | 4 ms |
| Fill 16x16, from x=5 | 4.7 us | 5.8 us | 10 us |

**Routed**, no violations, Education 1.9.11.03:

| | 16.2 MHz before, after | 20.25 MHz before, after |
|---|---:|---:|
| Logic | 61%, 68% (+1,309) | 61%, 68% (+1,378) |
| Block RAMs | 18, 18 | 18, 18 |
| Limit of the CPU clock, MHz | 24.0, 20.4 | 22.5, 23.1 |
| Limit of the memory clock, MHz | 129.5, 108.5 | 114.4, 103.1 |
| Limit of the pixel clock, MHz | 101.7, 105.0 | 98.7, 93.6 |

The lower CPU limit at 16.2 MHz has not been explained; the slowest paths seen are inside the CPU core.

**Board**, [xgray](../os/xdemo.md) in portrait under X, ms per scene. At 20.25 MHz "CPU" is this circuit with a kernel that does not offer it, one round (lines: 13 rounds on the circuit without BitBLT), "BitBLT" the
range of 5 or 6 rounds. At 16.2 MHz "CPU" is the first round on the circuit without BitBLT and "BitBLT" the first round with it.

| | sky | panels | scroll | ball | drag | lines |
|---|---:|---:|---:|---:|---:|---:|
| 20.25 MHz, CPU | 6,370 | 9,339 | 4,264 | 6,468 | 4,331 | 13,258 to 13,340 |
| 20.25 MHz, BitBLT | 6,384 to 6,484 | 5,757 to 5,888 | 2,451 to 2,460 | 6,438 to 6,538 | 1,038 to 1,039 | 13,487 to 13,568 |
| 16.2 MHz, CPU | 8,223 | 11,659 | 5,330 | 8,169 | 5,326 | 16,790 |
| 16.2 MHz, BitBLT | 8,149 | 7,295 | 3,105 | 8,247 | 1,314 | 17,155 |

Dragging a window is about 4 times as fast, scrolling 1.7 times, panels 1.6 times. Scrolling still takes 38 ms a line at 20.25 MHz although the copy itself needs about 1 ms, probably because the CPU draws the glyphs.
Lines are about 2% slower. The user saw the picture at 20.25 MHz without leftovers or blackout. **Acceptance 6 is met by eye only:** the two pictures have not been compared pixel by pixel.

