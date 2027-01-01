# BitBLT for the Nano 20K

Fills and copies rectangles of the two-bit picture, so that scrolling and moving windows do not wait for the CPU. Needed most in [portrait](portrait.md): the CPU would take about 0.2 s, an estimate,
to scroll a whole page by a line. **Status: specified 2027-01-02.**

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

Software afterwards: the kernel gives the register page to mmap as on the 138K and waits for the circuit before it clears the picture.
