# Console and X in portrait

Software for the [portrait circuit](../video/portrait.md), the same on the Nano and the 138K. **Status 2027-01-02: runs on the Nano in both directions; see [Results](#results).**

## Kernel

- The direction (0 landscape, 1 monitor turned clockwise, 2 counterclockwise) belongs to the display, not to a program: it stays when /dev/fb0 is closed, until it is changed or the machine restarts.
  At the start it is 0, or what the kernel option `FB_TURN=n` says. If the circuit cannot turn it is 0, whatever the option says.
- In portrait the text display has **90 columns and 80 rows** (8x16 font), one bit, lines 96 bytes apart. Everything in [nano68k-port.md](nano68k-port.md) about it holds in both directions.
- `FBIOSTURN` (int) sets the direction, clears the picture and keeps the depth. EINVAL: not 0 to 2. ENODEV: 1 or 2 and the circuit cannot turn. Like `FBIOSDEPTH` it needs /dev/fb0 open.
- `FBIOGGEOM` tells width, height, bytes from line to line, depth, direction and whether the circuit can turn. Programs use these and no constants; a portrait line is 192 bytes with two bits.
- After a change the text display starts with an empty screen of the new size when the program closes the device.
- On the Nano the kernel switches the display off before it changes depth or direction.

`/sbin/fbturn` prints the direction; `fbturn 0`, `fbturn 1`, `fbturn 2` set it. Exit status 1 with a message on failure.

## X

- Xnano takes size, line length and direction from `FBIOGGEOM`: **720x1280** in portrait. `-turn N` sets the direction first. An old kernel without the call: landscape as before.
- With BitBLT on the 138K, its PITCH is the line length. Pictures drawn by circuit and CPU are the same.
- The test client xpicture and the demo [xgray](xdemo.md) adapt to the size of the screen. xgray does the same number of operations on pictures with the same number of pixels, so that times can be compared; only places change.
  Every scene stays inside the screen and looks composed for it.

## Tests

1. check-netbsd.sh as today, and its display run once more in portrait: the picture agrees with the serial output in all 80 rows. Once each direction with `fbturn`, back to 0 too.
2. check-xserver.sh as today, and in portrait: test picture in both depths, every pixel; xterm; text display after the end of the server. The bench writes the picture upright, by undoing the direction of the circuit's own output.
3. xgray under Xvfb with 720x1280 and two bits: two runs give the same pictures, only four grays. In landscape every picture is the same as before this change.
4. Board, both clocks: fbturn in both directions, then twm, xterm and xgray for some minutes. The picture never goes black.

## Results

2027-01-02. The user decided that the whole system is checked on the board and not in the long simulations.

**Board**, Nano 20K, portrait circuit as routed in [portrait.md](../video/portrait.md):

- xgray in portrait under X was seen right at 16.2 MHz in direction 1 and at 20.25 MHz in direction 2, about two minutes, without the picture going black. Direction 1 at 20.25 MHz was seen
  right too, and its log shows no error. `fbturn 1`, `-turn 1` and `-turn 2` work.
- At 20.25 MHz, with the test programs of the simulation: regress passes all 21 points; swap passes (3,051 pages written, 3,794 read); /bin/sh copied through the card has the same checksum; awk's result is
  right; 200 lines scroll in portrait in 2.7 s (the picture was not compared); fsck finds nothing; reboot works.
- Not tried: twm and xterm in portrait, X in direction 2 at 16.2 MHz.

xgray in portrait, the CPU draws everything, ms per scene:

| | sky | panels | scroll | ball | drag | lines |
|---|---:|---:|---:|---:|---:|---:|
| 16.2 MHz, direction 1 | 8,223 | 11,659 | 5,330 | 8,169 | 5,326 | 16,790 |
| 20.25 MHz, direction 2 | 6,371 | 9,293 | 4,193 | 6,431 | 4,287 | not measured |

Before the first round xgray computes the sky for 72 s and 57 s. That is not in the times. A faster calculation of the same picture later cut it to 13.9 s at 20.25 MHz.

**Simulation:** the portrait display session passes: directions 2, 0 and 1 with `fbturn`, `fbturn 3` refused, every character of 80 rows, 45 rows back in landscape, 80 rows after 200 scrolled lines; a wrong pixel
and a wrong character are noticed. A kernel with `FB_TURN=1` boots to a shell in portrait, all 80 rows right.

**Under Xvfb**, 8 and 24 bits: xgray in landscape draws the same pictures as before, two portrait runs are equal and have four grays only. Xvfb has no two-bit depth.

The full check-netbsd.sh was stopped at the user's wish, with this kernel. By then session, faults, regress, display, display-portrait and swapfault had passed and their pictures agreed; swap was not finished
(it passed on the board). Its last check, of the copied file on the card image, did not run, so the changed script has never run to its end.

**138K, simulation only:** the N138 kernel boots and draws the text in directions 1 and 2 (80 rows) and back in landscape (45 rows), all as in the serial output. No board.

**Not run:** check-xserver.sh, whose portrait sessions are written; X in portrait on the 138K. ENODEV has not been tried.
