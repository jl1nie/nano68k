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

- mode, depth2 and palette may change only while enable
  is low, and must be stable four clocks of each domain before enable rises.
- base (word address) is synchronous to mem_clk and may change at any time. It is read once
  per frame, at the start of the scanline before the picture, so a frame is entirely
  old or entirely new.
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
latency, changes of base while the picture is on, border colour, underrun reporting and recovery, and disable during a
fetch. The TMDS encoder is checked for all byte values against a decoder and
for bounded disparity. With the Gowin primitive library it also decodes the
serial lanes of the Nano output stage.

## Fit

nano_video routes this path beside the CPU, MMU, SDRAM controller and both PLLs.
The slower of two builds reaches a 116 MHz pixel clock against 74.25 MHz. See the
[system results](../memory/cpu-bus.md#results) for the full table and limits.

    scripts/check-video.sh IDE/simlib/gw2a/prim_sim.v
