# Side goal: Linux on the AE350, with a GPU in the fabric

2026-12-31. **Status: plan; nothing is built, and no board is here yet.** This goal never blocks or delays M3 to M5.

The GW5AST-138C of the Tang Console 138K contains a hard RISC-V system, the Andes AE350 with an A25 core
(rv32imafdc, MMU, 800 MHz in the projects below). It uses no LUTs for the CPU, so the fabric is free for memory, video and a GPU.

## Decisions

1. **A second bitstream for the same board**, not a second CPU beside the AP68040. The 68040 needs 36% of the LUTs and
   138 of 340 block RAMs, and one published GPU system for the AE350 already fills 89% of the logic.
2. **Share blocks where it pays**: the DDR3 controller, 720p scanout, SD host, and the 2D part of the GPU (fill, copy,
   glyphs). The 2D part gets a bus-neutral contract, so the 68040's X server can use it too.
3. **Reuse Linux work of others, write our own GPU.** Bring-up first, 2D second, 3D only as an experiment.

## What others have shown (their reports, not checked by us)

| Project | Shows | Licence |
|---|---|---|
| [console-prodock](https://github.com/Mjxkill/console-prodock) | Linux 6.12 console on a Neo 138K over 720p HDMI, 2026-12-04, for 65 s with negative timing margins (setup -3.9 ns); 2D and 3D GPU on the Pro Dock | personal, non-commercial: read only, do not import |
| [tang-mega-138K-Pro-demo](https://github.com/phoenix367/tang-mega-138K-Pro-demo) | Linux 6.12, desktop, Ethernet, SD on the Pro Dock | MIT; contains encrypted vendor netlists |
| [Tang-Mega-138K-Linux](https://github.com/kyonmiriam/Tang-Mega-138K-Linux) | Linux 6.14 on the Pro Dock; the port to our PG484 package is in progress | mixed |

The PG484 port of the last one is the most natural base. Check its state again when the board arrives.

## Known problems

- **Atomic instructions hang on a cache miss in DRAM**, reported by two of these and by
  [another port](https://github.com/mlapaj/linux_tang_primer_138k). Kernel, OpenSBI and C library need
  workarounds, so ordinary distributions do not run unchanged.
- **Memory is the bottleneck**: a 64-bit AHB port, 400 MB/s at best at 50 MHz, tens of MB/s measured. The GPU and scanout
  need their own port to DDR3. 1280x720 at 60 Hz reads 55 MB/s with 8 bits a pixel, 111 MB/s with 16.
- No cache coherence with the fabric. Our NetBSD disk panic was a mistake of this kind; drivers need the same care.

## Open

Gowin's [hardware manual](https://www.gowinsemi.com/upload/database_doc/2725/document/6981101d547a4.pdf) gives the core up to
800 MHz and AHB below 200 MHz, but names only the GW5AST-138B in the FPG676 package. Ours is the 138C in PG484; only the
projects above show it working there.

Whether Gowin Education generates the AE350 and DDR3 IP; the licence of the vendor netlists; which clock closes timing with margin.

## Steps and acceptance

1. **Linux**: our own build of a bitstream meets timing, boots from SD to a shell, and runs a memory test and a
   compile job for an hour.
2. **Display**: 720p console, no late scanlines under memory load.
3. **2D**: fill, copy and glyphs equal a software model pixel by pixel in simulation; on the board, faster than the CPU.
4. **3D (optional)**: textured triangles with depth, checked the same way.
