# Architecture and engineering requirements

Status: initial proposal; all unmeasured performance figures are targets, not claims.

## Design context

The historical reference is the 1989–1993 personal UNIX workstation (Sun-3, NeXT, Oberon and the era of Pink/Taligent). Unlike a museum replica, nano68k uses modern commodity FPGA memory and a contemporary, memory-safe language. Unlike Pink, it deliberately keeps the standard OS and application interfaces rather than rebuilding the entire application platform.

## System boundary

The Tang 138K with AP68040 is the final target. The Nano 20K with TG68K is a small grayscale workstation and the first bring-up platform ([decision](m0/cpu-selection.md)). Share architectural contracts and tests between boards; implement board-specific PHY, pin constraints, clocking and initialization separately. Do not inherit nano6809 hardware RTL, memory map, ICE or assumptions. Upstream reusable IP may be evaluated on its own merits, not adopted without provenance, licensing and performance review.

```text
     m68k execution core + MMU/ATC
                      |
              CPU bus adapter
                      |
       physical system interconnect / arbiter
        |             |              |
   memory bus     video DMA      interrupt / I/O
        |             |              |
   SDR/DDR PHY    line buffers   timer / SD / UART
        |             |              |
      RAM            HDMI       host link / input
```

## CPU and virtual memory

Evaluate the MMU-enabled TG68K from Minimig-AGA_MiSTer, not the plain TG68K or the fx68k 68000 from nano6809. The upstream project reports a NetBSD 9.2 run on its MiSTer implementation; this is not a verified result for Gowin or nano68k. Pin the upstream commit and record the configuration and source/license inventory. Verify that 68030 mode, MMU, address translation and fault-recovery logic survive synthesis.

The CPU contract must define bus width, byte enables, access ordering, backpressure, interrupt acknowledgement, reset, function codes and error delivery. A 32-bit physical memory interface is the design goal, not an assumption about the upstream CPU port. A narrower core adapter is acceptable if measured performance is sufficient.

Before booting NetBSD, test supervisor/user access, address translation, invalid and protected mappings, ATC invalidation, page table changes, bus errors, exception frames, RTE and restart of partially completed instructions (including MOVEM). Test the actual kernel ABI with a software reference model and instruction-level differential tests. Keep the 68030 (Nano) and 68040 (138K) contracts separate: tables, fault frames and MMU instructions differ. Floating point and its exceptions are explicit verification items. The Nano has no FPU; the 138K uses the one in AP68040.

## Memory and arbitration

- Nano: 8 MiB, 32-bit SDR SDRAM.
- Tang Console: target 128 MiB accessible RAM. Confirm module, memory type, width, capacity, pinout and clocks before PHY selection; implement independently of Nano memory PHY assumptions.
- 32-bit physical interconnect; aligned and unaligned access handling at the defined boundary.
- Prioritize random read latency for the CPU and page-table walks, efficient sequential bursts for DMA, and bounded service under contention.
- Define uncached MMIO and framebuffer mappings, memory ordering, and maintenance/coherence rules before adding caches.
- Measure random read latency, sequential bandwidth, mixed CPU and DMA workloads, refresh overhead and stalls, not just peak clock.
- Prototype or review third-party external memory PHY/controller IP against the new interface and resource budget.

| Metric | Nano target | Tang Console target |
|---|---:|---:|
| CPU operational clock | 20 MHz | 25 MHz, 33.75 MHz stretch |
| Sequential memory bandwidth | 60 MB/s | 200 MB/s |
| Random controller read latency | ≤200 ns | ≤150 ns |
| Active framebuffer average read at 720p, 8 bpp, 60 Hz | optional | 55.3 MB/s |
| Display plus CPU load | characterize | no DMA underruns or starvation |

Specify exact test conditions (clock domains, access size, random address distribution, refresh, cache disabled or missed, arbitration load, warm/cold state) in each measurement report. These are provisional engineering targets, not guaranteed throughput. Use full post-route timing, CDC constraints, and hardware tests. Do not claim a real MC68030 MHz-equivalent from the FPGA clock.

### FPGA budget

The Nano 20K has 20,736 LUT4-class logic units. Tang Console has 59,904 (60K) or 138,240 (138K); see [console.md](console.md). Aim for a complete design at or below 85% LUT utilization, with independent checks on FF, BSRAM, PLL, I/O and timing. Review architecture rather than simply pushing utilization beyond 90%. The M0 CPU and MMU probe uses about 10,450 logic units ([measurements](m0/fit.md)), leaving roughly 7,100 on Nano within the 85% budget; reserve space for the memory path, interrupts, I/O, video and instrumentation. If the baseline does not fit, reduce configurable optional features only after preserving the exception and MMU contract; do not silently weaken compatibility.

## Operating system and devices

Use NetBSD/m68k and a minimal custom machine-dependent port unless evaluation shows a suitable existing platform contract. Reuse architecture-independent userland. Select the NetBSD version based on 68030 compatibility, build reproducibility and RAM footprint; the upstream NetBSD 9.2 report is a reference point, not a permanent version pin.

Define the memory map, timer, interrupt controller, boot process, SD block device, UART, and a transport for remote X11 before finalizing RTL. The Nano may use a serial/host link for initial network transport. A standard host X server or Rust X server is acceptable during bring-up, provided it interoperates correctly with big-endian m68k X11 clients. Do not assume SHM extensions work remotely.

The Nano displays 1 or 2 bits per pixel; see [scanout](video/scanout.md). The rest of this section covers the 138K.

For local video, use a linear indexed framebuffer in external RAM, programmable palette, burst DMA, bounded line-buffer refill latency and standard 720p timing. At 1280 × 720:

| Format | Framebuffer | Average read at 60 Hz |
|---|---:|---:|
| 1 bpp | 112.5 KiB | 6.9 MB/s |
| 4 bpp | 450 KiB | 27.6 MB/s |
| 8 bpp | 900 KiB | 55.3 MB/s |

**Changed 2026-12-31: the first target is 2 bits a pixel, four grays, with the Nano's X server** (225 KiB, 13.8 MB/s); the 8 bpp plan below is for later.

Begin with a simple test pattern, then map the framebuffer through NetBSD wsdisplay. Use 8 bpp as the compatibility-first target; packed 4 bpp is an optimization only after verifying TinyX's actual framebuffer format. The active-period peak and refresh/burst overhead are additional constraints. A [BitBLT circuit](video/display138.md) for copies and fills was added on 2026-12-31, after measuring that the CPU alone scrolls too slowly. Qualify HDMI timing independently on each board. Keyboard and pointer input must be usable without a host PC in the final machine; select an input interface according to the available FPGA budget.

## TurboKu

Keep ku's language specification and tests shared with the existing project. Add a 32-bit m68k backend, NetBSD ELF/ABI support and runtime bindings; initially use cross compilation to bootstrap, then build on-target and verify the self-hosting cycle. Do not impose 6809-style fixed arena sizes or phase partitioning merely for historical appearance. Preserve soundness and memory safety when changing representation, ownership/lifetime checks or code generation.

The IDE is a native, original X11 application, not a copy of a proprietary interface or a browser/Electron application. Required functions: project tree, tabs, syntax highlighting, file navigation, compiler diagnostics linked to source, build/run, terminal and keyboard shortcuts F9/F4. Semantic navigation, type information, and debugging should be staged as language features mature. Ultimately evaluate writing the IDE itself in ku.

## References

- [Tang Nano 20K board specifications](https://wiki.sipeed.com/hardware/en/tang/tang-nano-20k/nano-20k.html)
- [Minimig-AGA_MiSTer upstream](https://github.com/MiSTer-devel/Minimig-AGA_MiSTer/tree/master/rtl/tg68k)
- [NetBSD/sun3 installation requirements](https://cdn.netbsd.org/pub/NetBSD/NetBSD-11.0/sun3/INSTALL.html) (historical-size reference, not our port's measured requirements)
- [tinyx-wscons](https://ftp.netbsd.org/pub/pkgsrc/current/pkgsrc/x11/tinyx-wscons/index.html)
- [X11R1, September 1987](https://www.x.org/X11R1/)
- [NetBSD project history](https://www.netbsd.org/about/history.html)
- [Inside Taligent Technology, historical account](https://www.wildcrest.com/Potel/Portfolio/InsideTaligentTechnology/WW7.htm)
- [Oberon research project](https://ssw.jku.at/Research/Projects/Oberon.html)

See [Tang Console capacity and sizing](console.md) for SOM options.
