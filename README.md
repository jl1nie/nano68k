# nano68k

[日本語 (Japanese)](docs/ja/README.md)

**What if a small m68k UNIX workstation had had a memory-safe language and a modern integrated development environment in 1990?**

nano68k is an experimental FPGA-based personal development workstation: a clean-sheet m68k machine with virtual memory, NetBSD, X11 and a native TurboKu IDE. It continues the idea behind [nano6809](https://github.com/jl1nie/nano6809) and [TurboKu](https://github.com/jl1nie/turboku), but imagines the next generation of personal computing, around 1989–1993.

The point is not to reproduce a particular historical workstation. It is to explore how much of a complete, self-hosted development environment can fit into a modest FPGA, with today's knowledge of type safety, memory safety and software design.

## Goals

- Run a 68030-class CPU with an MMU and grayscale HDMI on Tang Nano 20K.
- Build a new hardware architecture tuned for protected memory, low latency and concurrent display DMA. Do not carry forward nano6809's peripheral RTL or memory architecture.
- Run standard NetBSD/m68k userland and existing X11 applications, first with a host X server and eventually with local TinyX.
- Port the ku compiler to m68k/NetBSD, preserving the language specification and the 6809 backend.
- Create an original, native X11 TurboKu IDE with a project tree, editor, semantic navigation, build diagnostics, terminal and debugging support. The final edit–build–run loop does not require a host PC.
- Deliver a Tang 138K configuration with a 68040-class CPU and FPU at 25 MHz (33.75 MHz as a stretch), with 128 MiB RAM and 1280 × 720 video, first in four grays.

The 16 MiB historical profile is a system-level footprint challenge, not an artificial limit on the compiler. The full 128 MiB configuration should be available for development.

## Status

As of 2026-12-31, **everything below is simulated or a place and route estimate; nothing has run on a board yet.**

- **Tang Nano 20K** (TG68K with our own MMU, 8 MiB): NetBSD 1.6.2 starts to multi-user, with swap, a console on the screen and an X server with xterm and twm.
- **Tang Console 138K** ([AP68040](docs/m0/cpu-selection.md) with MMU and FPU): NetBSD 1.6.2 runs on the whole simulated machine at 25 MHz, with SD card, a 1280 x 720 display in four grays and X.
  A [BitBLT circuit](docs/video/display138.md) scrolls a large xterm by one line in 10 ms. The routed estimate is 31.5 MHz with 46% of the logic.
- **Next:** [keyboard and mouse](docs/system/input138.md), the ku compiler for m68k, a first TurboKu IDE, and the board itself.

The [roadmap](docs/roadmap.md) has the details.

## Documentation
- [Windows GOWIN EDA project setup](docs/m0/nano.md#windows-ide)

- [Architecture and engineering requirements](docs/architecture.md)
- [Nano hardware specification](docs/system/nano.md)
- 138K: [devices](docs/system/m138k-devices.md), [display and BitBLT](docs/video/display138.md), [keyboard and mouse](docs/system/input138.md)
- [NetBSD port to the Nano and the 138K](docs/os/nano68k-port.md) and its [X server](docs/os/xserver.md)
- [Milestones and acceptance criteria](docs/roadmap.md)
- [M0 implementation feasibility issue draft](docs/issues/0001-m0-feasibility.md)
- [Japanese overview](docs/ja/README.md)

English is the canonical project language. Japanese translations are provided as supporting documentation; in a conflict, the English specification governs.

## Related projects and prior art

- [nano6809](https://github.com/jl1nie/nano6809), the preceding 6809 project
- [TurboKu](https://github.com/jl1nie/turboku), the ku language, compiler and development environment
- [Minimig-AGA_MiSTer](https://github.com/MiSTer-devel/Minimig-AGA_MiSTer), candidate upstream 68030-compatible core
- [NetBSD](https://www.netbsd.org/) and [tinyx-wscons](https://ftp.netbsd.org/pub/pkgsrc/current/pkgsrc/x11/tinyx-wscons/index.html)

No third-party RTL is included at this stage. Select and document compatible licensing and upstream provenance before importing any code; GPL-3.0-compatible licensing is the proposed direction, not an adopted license yet.
