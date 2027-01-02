# Portrait display: 720x1280

For a monitor turned by 90 degrees, either way round. The circuit turns the picture; software sees an ordinary upright picture 720 pixels wide and
1280 high. One circuit for the Nano 20K (TG68K) and the Tang Console 138K (AP68040). The HDMI signal stays mode 0 of [scanout.md](scanout.md), 1280x720 at 60 Hz.

**Status 2027-01-02: passes in simulation for both boards, is routed, and shows its test pictures on the Nano. No software uses it yet. [Results](#results).**

## Picture

- turn: 0 landscape as today, 1 the monitor is turned clockwise, 2 counterclockwise, both as seen from the front. 3 acts as 0. In mode 1 turn is ignored.
- Picture pixel (u, v), u to the right and v down, appears at signal pixel (x, y):
  turn 1: x = v, y = 719 - u. Turn 2: x = 1279 - v, y = u.
- Pixel format as in landscape. **Lines are 192 bytes apart with two bits and 96 with one bit**; the last 12 or 6 bytes of a line are not shown. These are multiples of 32,
  which BitBLT needs. A two-bit picture takes 240 KiB of the Nano's 256, so the text display scrolls by moving the start only with one bit.
- turn changes like mode, depth2 and palette: only while enable is low.

## Fetching in strips

A signal line is one picture column, so its 1280 pixels lie in 1280 picture lines. They are fetched in strips: COLS columns, all 1280 lines. A strip is shown for
COLS signal lines. Two strip buffers.

| | Nano | 138K |
|---|---:|---:|
| COLS, with one and with two bits | 16 | 64 |
| Buffers | 2 x 1280 x 32 bits, 5 block RAMs | 2 x 1280 x 128 bits, 24 block RAMs of 1024 x 16 ([why](../plan-138k.md#a1-results)) |
| Memory reads in a signal line, on average | 80 words, as in landscape | 20 of 32 bytes, landscape 10 |
| Block RAMs after it | 18 of 46 | about 270 of 340 planned, 293 routed |

- Strips begin at multiples of COLS in u. On the 138K the strip at u = 704 has 16 columns and is shown for 16 lines only: the first one with turn 1, the last with turn 2.
- **A strip is fetched as soon as its buffer is free**, that is when the strip two before it has been shown, in the next frame too: strip 0 of a frame is fetched when the last strip of the frame before
  begins to be shown. The shortest time for a strip is then 16 lines on the Nano and 46 (30 of them blank) on the 138K.
- base is read when the fetch of strip 0 starts; base_taken reports it. The old picture is then completely in the buffers, so it may be drawn on. A frame is entirely old or new.
- The fetch is spread out: in groups of eight picture lines, at most 12 groups per signal line on the Nano and 4 on the 138K, evenly spaced. So it never holds the memory for long.
- A strip that is not complete when its first line starts is black as a whole, and underrun sticks as in landscape. At the latest the frame after the next is right again.
- base_taken, and so STATUS bit 0 and FRAMES of the 138K, comes while the last strip of the old picture is still being shown. It is not a sign of vertical blank.
- Clearing enable never abandons a memory request. After enable rises the picture starts with a whole frame.

## Memory side

- **Nano**: sdram_ctl's video port gets v_step, the distance in words between the words of a burst: 1, 24 or 48. About five lines lie in one SDRAM row, so a burst of eight opens two or three rows.
  Everything in [sdram.md](../memory/sdram.md) still holds, also the 600 ns for a CPU request with both ports busy.
- **138K**: one read of 32 bytes for each picture line through port 0 of mem_share; half of it, or with one bit three quarters, is not used. At most 8 outstanding. With memory latency 64, L2 missing all the time
  and BitBLT busy: no underrun at 25 MHz. L2 waits for at most one group of eight reads and one BitBLT request.
- In landscape both boards behave as before, to the clock on the pixel side.

## Registers

| | turn | Tells that the circuit can turn |
|---|---|---|
| Nano, 40040000 | offset 00, bits 4:3 | offset 04, bit 1 reads 1 |
| 138K, FF022000 | CONTROL bits 3:2 | STATUS bit 5 reads 1 |

After reset turn is 0. On the 138K it may be written at any time, like the depth; on the Nano software clears the enable bit first.

## Acceptance

1. check-video.sh: for both COLS, both directions and both depths every pixel of two frames against the mapping above, random memory delays; sync unchanged; panning at any time; late memory; disable during a fetch; change of
   direction between frames; landscape tests unchanged. Broken variants must fail: wrong direction, wrong strip order, buffer reused one strip early, base read late.
2. check-sdram.sh: bursts with step 24 and 48 over row, bank and memory ends; both directions from the SDRAM model with the CPU port saturated and no underrun, both clocks; wait of the CPU port at most 600 ns.
   It prints the CPU port's throughput for landscape and portrait.
3. check-display.sh: registers and both directions through mem_share at latency 1, 16 and 64 with L2 and BitBLT busy.
4. check-system.sh passes unchanged.
5. Routed: Nano at both clocks and the 138K system without setup or hold violations; CPU clocks at least as required today (20.25 and 25 MHz).
6. Board: a test picture whose top, left edge and text show the direction, in both turns; then the demo for some minutes at both clocks.

## Afterwards

Software, in its own step: the kernel's console with 90x80 characters, a call on /dev/fb0 that sets the direction, Xnano with 720x1280. Then BitBLT for the Nano.

## Results

**Circuit:** rtl/video/portrait.sv inside scanout.sv, with parameters for the word and strip width; v_step in sdram_ctl.sv; on the 138K scan_fetch.sv turns a request with a step into eight reads.

**Simulation, 2027-01-02.** Points 1 to 4 pass, with every broken variant caught; check-boot040.sh passes too. Not run with this circuit: the NetBSD benches. CPU port of the Nano with
mode 0 on and a master that never pauses, reads / writes in MB/s; both directions give the same:

| | Landscape | Portrait |
|---|---:|---:|
| 64.8 MHz, two bits | 34.4 / 39.5 | 33.4 / 38.4 |
| 64.8 MHz, one bit | 35.7 / 41.3 | 33.8 / 38.9 |
| 81 MHz, two bits | 43.3 / 50.2 | 42.3 / 49.1 |
| 81 MHz, one bit | 44.7 / 52.0 | 42.8 / 49.7 |

- Longest wait of the CPU port in random traffic with these bursts: 448 ns at 64.8 MHz, 407 ns at 81 MHz (before 386 and 346).
- Nano: a strip is complete at least 2.65 of 16 signal lines before it is needed. 138K at 25 MHz, L2 and BitBLT busy: at least 5.75 lines, memory latency 64.

**Routed, Nano**, Education 1.9.11.03, no setup or hold violations:

| | 16.2 MHz | 20.25 MHz |
|---|---:|---:|
| CPU clock limit | 24.0 MHz | 22.5 MHz |
| Memory clock limit | 129.5 MHz | 114.4 MHz |
| Pixel clock limit, 74.25 needed | 101.7 MHz | 98.7 MHz |
| Logic / block RAMs | 61% / 18 of 46 | 61% / 18 of 46 |

**Routed, 138K**, same tool, the whole system with BitBLT and for the first time the keyboard and mouse circuit; memory controller, HDMI output and pins are missing as before:

| Constraint for the CPU clock | 33.75 MHz | 25 MHz |
|---|---:|---:|
| CPU clock limit, 25 MHz needed | **32.2 MHz** | 24.74 MHz, 3 paths too slow |
| Pixel clock limit | 104.5 MHz | 102.6 MHz |
| Logic / block RAMs | 47% / 293 of 340 | 47% / 293 of 340 |

- No hold violations. So 25 MHz is met if the tool is asked for more (asked for 30 MHz it reaches 28.5); asked for just 25 MHz it stopped short. The slow paths of that run are inside the CPU, data cache addresses, 82% wiring.
- **Block RAMs: 293, not the 270 planned.** Synthesis counts 20 for the strip buffers as planned and 241 in all; after placement the report has 52 more, before this change 30 more. So the
  buffers probably take 40. The USB core and the memory controller still have to fit into the remaining 47.

**Board, 2027-01-02, Tang Nano 20K.** A boot ROM made by scripts/portrait-rom.sh from sim/portrait_rom.c shows an upright test picture in both directions, with two bits and with one, 12 s each.
At 16.2 MHz direction, frame, circle and patterns are right, seen by eye on one monitor; at 20.25 MHz the pictures appear too. A second version also moves a box and writes, reads and compares
memory all the time: at 20.25 MHz no underrun and no memory error in the first rounds. The landscape demo [xgray](../os/xdemo.md) under X, looped for about eight minutes on the
20.25 MHz build with this circuit, never went black. The same demo in portrait was seen
right at 16.2 MHz (direction 1) and 20.25 MHz (direction 2, about two minutes) and never went black: **point 6 is met**, see [portrait.md](../os/portrait.md#results).
