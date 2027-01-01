# CPU transfer latency and cache

Goal: fewer CPU cycles per 16-bit transfer without changing fault, restart or
ordering behaviour. Baseline: 6 cycles for a translated read from SDRAM.

## Contract

- The MMU looks up its translation cache while it accepts a request and answers in
  the next cycle. The CPU bridge issues the physical access in that same cycle.
  Faults, walks and configuration keep their previous sequence.
- While idle, the physical address carries the untranslated page offset with state
  01, so a cache can start reading early. It is a hint, not an access.
- rtl/memory/cpu_cache.sv holds 4 KiB for instructions and data: direct mapped, 1024
  lines of 32 bits, physical tags. The index lies inside the page offset, so aliases
  cannot occur. It caches SDRAM only.
- Writes go through to SDRAM and update a line that is present. A miss on a write
  does not allocate. One write is buffered; a later write, read miss or register
  access waits for it. A read hit may pass it, because the line is already updated.
- After reset the tags are cleared, 1024 cycles, and SDRAM accesses wait.
- Table walks use the same path, so descriptors are coherent.
- The CPU is the only writer of memory, except in the framebuffer, the last 256 KiB, which [BitBLT](../video/blit20.md) writes too. So at most one line of the framebuffer is in the
  cache; filling another removes it, and so do the start and the end of a BitBLT command, before its STATUS says that it is done. With that the cache is invisible to software. The
  CACR and the cache-inhibit bit are ignored. **Any further DMA master needs its own rule before this stays true.** Buffered writes cannot report a bus error; SDRAM has
  none.

Best case in CPU cycles, from the cycle in which the CPU presents the address: read
hit 2, write 2, read miss 5.

## Acceptance

- All MMU, restart and wait-state cases pass unchanged.
- Random traffic against a reference memory, with and without idle cycles between
  accesses, few and many colliding lines, byte lanes and video load.
- Broken variants are caught: no update on write, tag ignored, lanes ignored, stale
  lookup reused, register access passing a buffered write.
- The boot program passes with and without the cache, and measures both.
- Routed timing keeps the 10% margin at 16.2 MHz. 20.25 MHz is measured.

## Results

2026-12-30, simulation: every acceptance check above passes and all six broken
variants are caught. CPU cycles per iteration, code and data in SDRAM, translation
and video on:

| | DBRA only | Long store | Long copy | Call saving 4 registers |
|---|---:|---:|---:|---:|
| Before | 17.1 | 33.1 | 43.1 | not measured |
| Overlapped lookup and write buffer | 15.1 | 24.1 | 34.1 | 154.2 |
| With the 4 KiB cache | **6.1** | **12.1** | **16.3** | **76.2** |

Translation no longer costs cycles on a hit in the translation cache. The long copy
reads new data all the time, so it includes a miss per long. At 16.2 MHz it reaches
4.0 MB/s, 3.7 times an 8 MHz 68000 by its instruction timing tables, against 1.4
times before. These loops fit in the cache; larger programs will gain less, and the
hit rate of real software has not been measured.

The fit adds five BSRAM and is in [cpu-bus.md](cpu-bus.md#results).
