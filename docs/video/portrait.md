# Portrait display: 720x1280

For a monitor turned by 90 degrees, either way round. The circuit turns the picture; software sees an ordinary upright picture 720 pixels wide and
1280 high. One circuit for the Nano 20K (TG68K) and the Tang Console 138K (AP68040). The HDMI signal stays mode 0 of [scanout.md](scanout.md), 1280x720 at 60 Hz.

**Status: specified 2027-01-02. Nothing is built.**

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
| Buffers | 2 x 1280 x 32 bits, 5 block RAMs | 2 x 1280 x 128 bits, 20 block RAMs |
| Memory reads in a signal line, on average | 80 words, as in landscape | 20 of 32 bytes, landscape 10 |
| Block RAMs after it | 18 of 46 | about 270 of 340 |

- Strips begin at multiples of COLS in u. On the 138K the strip at u = 704 has 16 columns and is shown for 16 lines only: the first one with turn 1, the last with turn 2.
- **A strip is fetched as soon as its buffer is free**, that is when the strip two before it has been shown, in the next frame too: strip 0 of a frame is fetched when the last strip of the frame before
  begins to be shown. The shortest time for a strip is then 16 lines on the Nano and 46 (30 of them blank) on the 138K.
- base is read when the fetch of strip 0 starts; base_taken reports it. The old picture is then completely in the buffers, so it may be drawn on. A frame is entirely old or new.
- The fetch is spread out: in groups of eight picture lines, at most 12 groups per signal line on the Nano and 4 on the 138K, evenly spaced. So it never holds the memory for long.
- A strip that is not complete when its first line starts is black as a whole, and underrun sticks as in landscape. At the latest the frame after the next is right again.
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
