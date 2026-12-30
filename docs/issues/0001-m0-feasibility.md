# M0: Evaluate 68030/MMU synthesis feasibility on Tang Nano 20K

## Goal

Produce evidence that the MMU-enabled MiSTer TG68K can be configured as a 68030 on Gowin GW2AR-LV18QN88C8/I7, and estimate whether the full nano68k design has a credible resource/timing budget. Do not import nano6809 RTL or build the final SoC in this issue.

## Scope

- [ ] Identify and pin upstream commit, modules, license and configuration.
- [ ] Document CPU-facing and memory-facing bus contracts and exception/fault path.
- [ ] Write a minimal synthesis wrapper and CPU/MMU smoke test with externally observable results.
- [ ] Add repeatable Gowin Education build and timing constraints targeting Nano 20K.
- [ ] Run synthesis, place/route and clock sweep; check that MMU and restart logic have not been removed.
- [ ] Publish measured LUT/FF/BSRAM/DSP/PLL/I/O usage, worst slack, Fmax assessment, critical paths, tool version, logs and unresolved warnings.
- [ ] Evaluate headroom for SDRAM/DDR3, video, I/O and instrumentation.
- [ ] Document go/no-go and follow-up actions without claiming untested compatibility.

## Acceptance

A pinned, reproducible build that passes the smoke test, meets the initial 16 MHz timing target and records actual resources; or a documented no-go report with concrete compiler, fit or timing blockers. The optional 25/32 MHz measurement is useful but not a substitute for the initial gate.

Reference: [architecture](../architecture.md), [roadmap](../roadmap.md).

## 日本語要約

MiSTer版TG68Kの68030＋MMUをNano 20Kに最小構成で合成・配置配線し、実測値に基づき続行可否を判断する。nano6809のRTLは流用しない。命令再開・例外処理の互換性を犠牲にして収めない。
