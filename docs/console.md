# Tang Console hardware planning

The [Console dock](https://wiki.sipeed.com/hardware/en/tang/tang-console/mega-console.html)
accepts either SOM below. Figures are vendor capacities, before routing,
reserved resources and IP overhead. The 138K is the chosen target.

| Sipeed SOM | LUT4 | FF | 18 Kbit blocks | 18×18 multipliers | PLL | DDR3 |
|---|---:|---:|---:|---:|---:|---|
| [Mega 60K](https://wiki.sipeed.com/hardware/en/tang/tang-mega-60k/mega-60k.html) | 59,904 | 59,904 | 118 | 118 | 8 | 512 MiB |
| [Mega 138K](https://wiki.sipeed.com/hardware/en/tang/tang-mega-138k/mega-138k.html) | 138,240 | 138,240 | 340 | 298 | 12 | 1 GB |

The CPU alone needs 49,501 logic units, 83% of a 60K, so the 60K is not a
target. Education 1.9.11.03 supports the 138K part used for the fits.
Confirm the exact part before freezing constraints.

At 1280×720×8 each framebuffer needs 921,600 bytes. Even the 138K's
6,120 Kbit block RAM totals only 783,360 bytes. Place frames in DDR3.
Two 1280-byte scanlines need 20,480 bits, at least two blocks by capacity.
At 60 Hz budget 55.296 MB/s active scanout plus contention and refresh.
A 64×40 ATC needs 2,560 payload bits plus 64 valid bits. Confirm actual
block count after width mapping. Keep the 128 MiB software test window.
Measure CPU/MMU alone, then DDR3, video and debug increments separately
with post-route slack and worst-case scanline refill latency.
