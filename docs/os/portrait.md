# Console and X in portrait

Software for the [portrait circuit](../video/portrait.md), the same on the Nano and the 138K. **Status: specified 2027-01-02.**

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
