# Gray demo and drawing benchmark: xgray

An X client that looks good in four grays and measures how fast the server draws. It decides
whether BitBLT is worth building for the Nano, and runs unchanged on the 138K.

**Status 2027-01-01: runs on the Nano; see [Results](#results).**

## Behaviour

- `xgray` fills the screen with one borderless window above the others and plays the scenes below once. `-loop`
  repeats until a key or SIGINT; `-quick` does a quarter of the work; `-only NAME` plays one scene.
  `-loop -only NAME` repeats that scene without pauses and without the table; `scroll` then never starts over and
  is measured every 1,024 lines.
- Every scene does a fixed amount of work, the same on every run and machine. Nothing depends on the clock.
- Time runs from a round trip (XSync) before the first request to one after the last. Preparing data in the client is timed apart.
- One line per scene goes to standard output: `xgray NAME: N operations, T ms, ms per operation, kilopixels per second`.
  The last picture shows the same numbers as a table and stays until a key, or for 20 s.
- It uses core X requests only, no shared memory, no floating point, and takes its four grays with XAllocColor,
  so it also runs on other visuals. Depth 2 uses images of 4 bits per pixel, as the [server](xserver.md) requires.
- At most 1 MB in the client and 1 MB of pixmaps in the server. An X error ends it with a message and status 1.

## Scenes

| Name | Picture | Measures |
|---|---|---|
| sky | Night landscape 1280x720: dithered sky from black to light gray, stars, a shaded moon with a halo, three ranges of hills | XPutImage |
| panels | NeXT-like windows with bevels and title bars, opening one over another | solid XFillRectangle, small and large |
| scroll | Text rising line by line in a 640x480 panel | XCopyArea in the window, XDrawImageString |
| ball | A shaded, checkered, turning ball with a shadow bounces over the sky, without flicker | pixmap to pixmap and pixmap to window, with a mask |
| drag | A 400x260 window moves over the sky in small steps; what it uncovers is restored | overlapping copies |
| lines | Moving bundles of lines in four grays | XDrawLines |

Shading uses ordered dithering with an 8x8 matrix between neighbouring grays; no visible bands.

## Accepted when

1. it builds with the cross compiler against the official shared libraries, at most 100 KB;
2. on a host X server every scene is looked at, and two runs give the same final pictures apart from the numbers;
3. on the board all scenes play, and two runs differ by less than 5% per scene.

## Build

    os/netbsd/xnano/demo.sh WORK_DIR SETS_DIR OUT_DIR

The card image does not hold it yet.

## Results

**2027-01-01, Tang Nano 20K**, NetBSD single-user, Xnano drawing with the CPU, no window manager, two full runs at each clock. Milliseconds:

| Scene | 16.2 MHz | 20.25 MHz | Per operation at 20.25 MHz |
|---|---:|---:|---|
| sky | 8147, 8117 | 6331, 6370 | 1.6 s a full screen |
| panels | 11640, 11627 | 9185, 9278 | 0.49 ms a rectangle |
| scroll | 5265, 5261 | 4164, 4159 | 65 ms a line of 640x480, with its text |
| ball | 8088, 7818 | 6407, 6118 | 21 to 22 ms a frame |
| drag | 5113, 5128 | 4042, 4045 | 21 ms a step |
| lines | 16791, 16769 | 13272, 13264 | 3.7 ms a request |

- Runs differ by less than 5%. The ratio of the clocks is 1.25; the gain is 1.26 to 1.28.
- Preparing the sky takes the client 14 s and 11 s.
- On the host two runs gave identical pictures for all scenes, in four grays. On the board the pictures were only looked at.
- The picture went black at times during the 20.25 MHz runs, a fault of the HDMI output that is [corrected](../system/nano.md#board-results). The times come from the CPU's clock.

**2027-01-02, the same board at 20.25 MHz, in portrait** (720x1280, the same operations), milliseconds:

| Scene | CPU only | [BitBLT](../video/blit20.md) | BitBLT and [quick text](xserver.md#text-with-two-bits-per-pixel) |
|---|---:|---:|---:|
| sky | 6370 | 6384 to 6484 | 6304, 6418 |
| panels | 9339 | 5757 to 5888 | 5215, 5098 |
| scroll | 4264 | 2451 to 2460 | **610, 611** |
| ball | 6468 | 6438 to 6538 | 6246, 6239 |
| drag | 4331 | 1038 to 1039 | 1024, 1025 |
| lines | 13258 to 13340 | 13487 to 13568 | 13502 |

Scrolling a line of 640x480 with its text takes 9.5 ms instead of 67 ms. In portrait the client prepared the sky for 57 s before the first round; since a faster calculation of the same picture it takes 13.9 s, and each finished strip is shown at once. Old and new gave the same gray for every pixel in both shapes on the host. `xspeed`, built by the same script, times single requests.
