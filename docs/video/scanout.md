# Grayscale scanout

Board-neutral display path: fetch lines from external memory, buffer them and
drive an HDMI connector. Serializers, PLLs and pins are board code.

## Modes

Both modes use a 74.25 MHz pixel clock, so mode selection needs no PLL change.

| mode | Signal | Total | Sync polarity | Picture |
|---|---|---|---|---|
| 0 | 1280x720 at 60 Hz | 1650x750 | positive | 1280x720 |
| 1 | 1920x1080 at 30 Hz | 2200x1125 | positive | 1120x832 centred at (400,124), black border |

The link uses DVI signalling: no audio, data islands or InfoFrames. Some
monitors reject 1080p30. A 1024x768 mode needs another clock and is not here.

## Framebuffer

Pixels are packed big-endian: the leftmost pixel is in the most significant
bits of a 32-bit word. Lines are contiguous with no padding. depth2=1 selects
2 bits per pixel, depth2=0 selects 1 bit. palette holds four 8-bit gray levels,
entry 0 in bits 7:0. One-bit pixels use entries 0 and 3.

## Contract

- mode, depth2, base (word address) and palette may change only while enable
  is low, and must be stable four clocks of each domain before enable rises.
- Memory port, mem_clk domain: a request transfers when req and gnt are high;
  addr and len (1 to 8 words) are stable until then. Exactly len words return
  in order with rvalid, starting at least one clock later. One request is
  outstanding at a time. Clearing enable never abandons a request.
- Each line is fetched during the scanline before it is shown. If a line is
  not complete when it starts, the whole line is black and underrun sticks
  until enable goes low. The next line is attempted normally.
- Outside the picture, and from 16 pixel clocks after enable falls, output is
  black with valid sync.
- pix_reset and mem_reset are synchronous to their clocks and overlap.

Peak demand is 80 words in 22.2 us (mode 0) and 70 words in 29.6 us (mode 1),
14.4 MB/s and 9.5 MB/s. Two line buffers fit one block RAM.

## Acceptance

scripts/check-video.sh checks, for both modes and depths: frame and sync
timing, every pixel of a frame against a reference pattern with random memory
latency, border colour, underrun reporting and recovery, and disable during a
fetch. The TMDS encoder is checked for all byte values against a decoder and
for bounded disparity. With the Gowin primitive library it also decodes the
serial lanes of the Nano output stage.

## Fit

2026-12-30, Gowin V1.9.11.03 Education, GW2AR-18C C8/I7, post-route estimate
of nano_video: the M0 CPU and MMU probe, scanout, HDMI output and two PLLs.

| Clock | Target | Fmax | Setup margin |
|---|---:|---:|---:|
| CPU | 20.25 MHz | 22.601 MHz | 5.1 ns, 10.4% |
| Pixel | 74.25 MHz | 118.637 MHz | 5.0 ns, 37% |
| Memory port | 27 MHz | 147.784 MHz | ample |

No setup or hold violations. Logic 10,794 of 20,736 (52%), registers 3,040,
BSRAM 3 of 46, CLS 64%, both PLLs. An earlier build used 11,008 logic units,
so expect a few hundred units of variation. The board probe without video
uses 10,231.

Limits: a pattern generator replaces SDRAM, so the CPU cannot draw. Base
address and palette are constants here and partly optimized away. The blocks
are simulated separately; nano_video as a whole is not. No board or monitor
has been tested. CPU margin is just above the 10% policy.

    scripts/check-video.sh IDE/simlib/gw2a/prim_sim.v
    scripts/nano-probe.sh ../mini ../video video
