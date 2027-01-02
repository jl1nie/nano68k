# 138K main memory: DDR3

[日本語の概要は計画書](../ja/plan-138k.md)

2027-01-02. **Status: specified.** Step A3 of the [plan](../plan-138k.md). Nothing has run on a board of ours.

## The controller

Gowin's DDR3 Memory Interface IP, unchanged, behind our own bridge `rtl/memory/ddr3_bridge.sv`. Another controller only needs another bridge.

Sources: IP guide IPUG281-2.6E; Sipeed's example `ddr_memory` in TangMega-138K-example, commit 77e5003; the report of a third party in its issue 6, who ran that example on a Tang Console 138K.

- Two 16-bit chips, H5TQ4G63EFR in that report, 1 GB together; 32 data lines at 800 Mb/s, clock 400 MHz, CL 6, CWL 5, 15 row, 10 column, 3 bank bits. To be compared with the parts on our board in B1.
- The user side runs at `clk_out`, a quarter of the memory clock: 100 MHz. One burst of 8 is 256 bits, **exactly one line** of our memory port.
- The report says that only the example's own PLL arrangement calibrated (`PLL_INIT` sets the charge pump step by step; `pll_stop` gates the memory clock); a PLL with fixed settings did not. We keep that arrangement.
- **Measured by others on this board** (philtomson/tang-console-138k-notes, commit 5df916b, docs/03): a read takes about 29 clocks of `clk_out`; up to 8 reads outstanding gave 877 MB/s with right data, **more than 8 gave wrong or missing answers**, cause unknown.
  In one of two designs writes were lost in the first 10 ms or so after calibration; 21 ms of waiting cured it. A command held longer than one clock was taken more than once. The clocks of system, memory and controller must be asynchronous groups in the constraints, or read paths fail.
- **The IP is encrypted and under Gowin's terms: no file of it enters this repository**, nor do bitstreams with it before the licence question of the plan is settled. The build takes it from a directory named by the user.
  The repository has only settings, pins and how to get it.

## Bridge

CPU side: the [memory port](l2.md#contract) as `m138k_system` has it, clock 25 to 33.75 MHz: whole lines, 32 byte enables, in order, up to 8 reads outstanding, every read answered by one pulse, no back-pressure on answers.
DDR side: the IP's ports in the clock `clk_out`. The clocks have no relation.

- Requests cross in a queue of 4, answers in one of 8; order is kept. A request is taken when valid and ready are high.
- **Towards the IP** a request is given when `cmd_ready` is high, and for a write also `wr_data_rdy`, **for one clock**, with command, address, data, `wr_data_en` and `wr_data_end` in the same clock. The IP's mask is the inverse of our byte enables (1: not written).
- **Address:** rank 0; column from line bits 6:0 and three zeros; bank from line bits 9:7; row from the 12 line bits above, upper row bits 0. So neighbouring pages of 4 KiB are in different banks. 128 MiB of the 1 GB are used.
- **Not ready until `init_calib_complete` has been high for 50 ms without a break** (parameter). `calibrated`, in the CPU clock, tells the board top. If calibration is lost later, `lost` is set and stays; requests are neither dropped nor repeated, as the
  controller's state is unknown then. Never more than 8 reads are outstanding at the IP, also if the CPU side breaks its rule.
- **System reset (`m_reset`)** lasts at least 32 clocks and does not reset the controller: memory keeps its contents. Requests taken before are finished, writes included; answers to them are thrown away, and no new request is taken
  before all are. No answer from before a reset appears after it.
- **Power-on reset** and loss of the PLL's lock reset both sides; then everything starts as after power-on.
- Crossings: Gray-coded pointers through two registers; data is stable in distributed RAM before the pointer that shows it; no combinational path between the clocks. Constraints for them are part of the block's build files.

Target: the bridge adds at most 3 CPU clocks and 6 clocks of `clk_out` to the IP's own latency.

## Memory test

`boards/console138k/ddrtest`: bridge, IP, PLLs and a tester in the CPU clock (25 MHz), which uses only the bridge's CPU side. Results over the serial port, 115,200 baud, as text, and on one LED. In a loop:

1. Walking ones over every address line and data line; each byte enable alone.
2. All 128 MiB with address-dependent pseudorandom data, written and read back, then its inverse; reads in bursts of 8 outstanding.
3. Random mix of reads and writes with byte enables in a window of 1 MiB against a check sum or a second region.
4. 128 MiB written, 10 s pause, read: refresh.

It prints calibration time, errors with address, expected and read data of the first ten, the count, bandwidth, and least and greatest read latency. A system reset in the middle of traffic must not harm it. This is B4's first part;
the display reading beside it comes with the whole system.

## Acceptance

1. Bench with a model of the IP's user side: random ready signals, refresh pauses, latency 15 to 200 clocks; CPU clock 25, 33.75 and some odd values, random phase; random traffic against a reference memory; resets in the middle; loss of calibration.
   At least ten broken variants are caught, among them: mask not inverted, write given without `wr_data_rdy`, queue overflow, binary pointers, answer shown early, old answers after a reset, address bits swapped, request taken before calibration.
2. The same bench with the tester passes, and errors put into the model are all reported.
3. Bridge, IP and the example's pins routed by our tool: no violated endpoint, in our clocks or the IP's.
4. The whole system with the bridge and the IP, routed: in A4.
5. Board: B4.
