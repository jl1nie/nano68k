# Tang Console 138K: board facts and bring-up

[日本語の計画](../ja/plan-138k.md)

2027-01-02. **Status: facts from others; the test circuits and the computer are simulated and routed** (A4 and A9 of the [plan](../plan-138k.md)). Our board has not arrived; nothing here was measured by us.

## The board

- FPGA GW5AST-LV138PG484AC1/I0, device version C, on a module; 1 GB DDR3, two 16-bit chips ([ddr3.md](../memory/ddr3.md)). To be compared with the parts in B1.
- **Two USB-C sockets. `MCU` is the one to use:** JTAG and a serial port. `FPGA` is bare pins.
- Others report that after some loads of the FPGA the serial channel stays silent while JTAG works, until the cable is pulled and put back. Try that before looking for a fault in a circuit.
- Loading into SRAM is volatile. **The flash is not written before its factory content is saved** (B1).

## Pins

Each from at least two designs by different authors that run on this board, except where noted: Sipeed's examples (commit 77e5003), nand2mario's 486tang and snestang, NextTang, falconfpga, psxtang, TangConsoleDCJ11MEM, tang-console-138k-notes.
3.3 V, LVCMOS33, unless noted.

| Signal | Pin | Remark |
|---|---|---|
| Clock, 50 MHz | V22 | |
| Serial out to the PC / in | U15 / V14 | V14 is said to be shared with JTAG and the helper chip BL616 |
| LED | V13, U12, G11 | V13 lights when high; the two others are low-active in one design |
| HDMI clock + / - | G15 / G16 | LVCMOS33D |
| HDMI data 0, 1, 2, + / - | J14 / H14, J15 / H15, K17 / J17 | LVCMOS33D |
| HDMI 5 V present | K14 | **one source (NextTang):** must be driven high or the monitor sees nothing |
| SD clock, command | V15, Y16 | |
| SD data 0 to 3 | AA15, AB15, W14, W15 | |
| SD card present | Y13 | one source |
| Key | AA13 | reset in three designs; low when pressed, to be confirmed. F4 (1.5 V) in Sipeed's example |
| USB socket 1, 2: D+ / D- | H13 / G13, M15 / M16 | for the USB core, later |
| DDR3 | | `boards/console138k`, from Sipeed's example |

No pin is driven that is not in this table and confirmed for its circuit; all others stay inputs.

## Clocks

| Clock | For |
|---|---|
| 50 MHz, input | DDR3 IP's slow clock, reset counters, source of all PLLs |
| 25 MHz | CPU system |
| 74.25 and 371.25 MHz | pixels and HDMI serialiser (10:1, two bits a clock); 60 Hz within 0.5% is enough |
| 400 MHz, and 100 MHz from the IP | DDR3 |
| 48 or 60 MHz | USB core, later; until then `usb_clk` is the CPU clock |

Every clock has its own reset, released in its own clock after the PLL's lock. Crossings only through the circuits that exist for them; asynchronous groups in the constraints.

## Test circuits

Each is one small bitstream, loaded into SRAM.

**T1, clocks and serial port** (`hello`, step B2). At start, and when a key `?` arrives, it prints name, build number and the measured frequency of each clock that is present, counted over a second against 50 MHz. Other bytes come back as they are, through a queue,
so that 1 MB can be sent both ways and compared. The report also gives the levels of the keys AA13 and F4 and of the card-present pin Y13, read as inputs, so that their sense is known before T4 depends on it.
LED V13 blinks once a second. The same checks say whether the input pin V14 works.

**T2, test picture** (`picture`, step B3). 1280 x 720 at 60 Hz: one pixel wide frame at the very edge, the four gray levels as broad bars, a field of single-pixel lines, and the words TOP and a number, so that direction and mirror images show. It uses `scanout`'s timing and `tmds_encoder`, no memory.
A byte 0, 1 or 2 on the serial port changes the direction of the picture; it prints lock state and frame count each second. K14 is high.

**T3, memory test:** [ddr3.md](../memory/ddr3.md#memory-test), step B4.

**T4, the computer** (`system`): `m138k_system` with everything above, step B5 on. Its rules:

- The CPU system stays in reset until both PLLs it needs are locked and DDR3 is `calibrated`, and while the key AA13 is pressed (debounced, 10 ms). The key does not reset the DDR3 controller.
- While the system is in reset the serial output belongs to a small printer on the 50 MHz clock. If the system has not started 2 s after power-on, it prints once a second which condition is missing: CPU PLL, memory PLL, calibration, key. It lets go between two characters' stop bits only, before the system starts.
- A missing video PLL does not stop the system: the serial console must work without a picture. The display side stays in reset.
- `lost` from the bridge: nothing is reset and no data are invented; the LED goes from blinking to steady on. Off means not calibrated.
- SD lines are bidirectional with pull-ups and follow `sd_*_oe`. The card-present pin is not used.
- `usb_clk` is the CPU clock and the report ports are idle; keyboard and mouse come over the serial line (`HOST_LINK` = 1).
- The CPU side's constraint is 33.75 MHz, the clock 25 MHz. Every other group's relation is as in the circuits T2 and T3.

Acceptance before the board: T1 and T2 pass a bench that reads the serial text, sends 64 KB through the echo, and decodes the TMDS output back into a picture that is compared pixel by pixel; each circuit is routed without a violated endpoint and with every pin located as in the table.

## Results

2027-01-02. T1 (`boards/console138k/hello`) and T2 (`picture`) are written, pass in simulation and are routed. **Nothing was loaded into a board.**

**Choices beyond the text above.**
Serial port and counters of both circuits run on the 50 MHz input, so a dead PLL shows as a 0 or as `lock=0`. The first report comes after the first window, about 1 s after loading.
`?` is not echoed; the 1 MB comparison must leave it out. T1 measures each clock divided by 32, with a step of 32 Hz. The video PLL gives 371.875 and 74.375 MHz (0.17% high, 60.1 frames a second).
T2 takes only the serial clock from it: the clock is stopped (`DHCE`) while the serialisers leave reset, and the pixel clock is divided from it (`CLKDIV`), as on the Nano. With the reset released in the running clock, 4 recovery paths were violated.
T2's direction byte may be the character `0`, `1`, `2` or the value 0, 1, 2.

**Simulation** (`scripts/check-console138k.sh`, Verilator 5.032, models of PLL, DHCE, CLKDIV, OSER10 and the output buffer in `sim/console138k_prims.sv`; exit 0):

* T1: reports at start and for `?`, the three frequencies within 70 edges in a 2 ms window, the serial line at 115,200 baud by the bench's own time, LED. With a faster divisor, 64 KB back in order,
  then 6,000 bytes with 9 reports in between, nothing lost.
* T2: the decoded TMDS lanes give 1280 x 720 in 1650 x 750, the syncs equal to `scanout`'s clock by clock; 7 whole frames equal pixel by pixel in the three directions; frame count in the report; K14 high.
* T1 also reports the levels of AA13, F4 and Y13, each tried on its own.
* 14 broken variants are caught: two pin levels swapped in the report, baud divisor, PLL divider, counter scale, `?` echoed, echo queue losing a byte during a report, queue too small, a bit of the queue stuck, two TMDS lanes swapped, mirrored picture,
  wrong direction, frame one pixel in, hsync one clock early, K14 low.

**After routing** (GOWIN EDA Education 1.9.11.03, GW5AST-LV138PG484AC1/I0 version C; estimates of the tool):

| | T1 | T2 |
|---|---|---|
| Violated endpoints, setup / hold | 0 / 0 | 0 / 0 |
| LUT and ALU / registers / block RAMs | 1037 / 611 / 2 | 759 / 399 / 0 |
| Highest clock, 50 MHz domain | 84 MHz | 100 MHz |
| Highest clock, pixel domain (74.375) | 627 MHz (a counter) | 133 MHz |
| PLLs | 2 | 1, with DHCE and CLKDIV |

The pins are located as in the table. No `use_..._as_gpio` option is needed or set; JTAG keeps its pins. Warnings that remain:
`PR1014`, the 50 MHz input reaches the global clock net over general routing (V22 is not a clock pin, CFG function `EMCCLK`), and `TA1123`, the analysis leaves the PLL's fraction out (see `tc_pll.sv`).

**Untested, only the board can tell:** that the PLLs lock and give these frequencies with the tool's loop-filter settings; that V14 receives; the differential output, K14 and the monitor; the start of the serialisers through `DHCE` on this
family (the Nano's way; Sipeed's example for this board releases the reset in the running clock instead).

### T4, the computer

2027-01-02. `boards/console138k/system` is written, passes in simulation and is routed. **Nothing was loaded into a board.**
`tc_video_clock` and `tc_hdmi_tx` moved from `picture.sv` to `tc_video.sv`, which T2 and T4 share.

**Choices beyond the rules above.**

* The 2 s count again whenever the system goes back into reset: a key pressed in a running system is named only if held that long.
* The line names everything that is missing, as `waiting: cpu-pll memory-pll calibration key`. Without the CPU or memory PLL the memory cannot be calibrated, so `calibration` is listed with them.
* The key is debounced in both directions: a level counts once it has held 10 ms.
* While the system is in reset the display side is too, so there are no HDMI syncs, and a monitor will show no signal.
* The constraint file has the pins T4 uses. U12, G11, F4, Y13 and the USB pins are not ports and are not driven.

**Simulation** (`scripts/check-system138k.sh <AP68040 rtl>`, Verilator 5.032, about 80 s with builds in parallel on 24 cores; exit 0 with the pinned RTL and with its version for Gowin).
The whole top with the real CPU, boot ROM, bridge and devices; PLLs and serialisers from `sim/console138k_prims.sv`, the card from `sim/sd_native.sv`; the controller's PLL and user side are simple models in `sim/tb_system138.sv`. A second of the design is 5 ms there.

* The ROM prints its text through the bridge and memory model, sends its commands to the card, reads on 4 data lines and ends in `no boot image`; what the card drives is what is on the pins.
* A bounce of the key does nothing; a press restarts the computer and not the controller; a held key is named.
* Calibration late: the reason from 2 s, once a second; calibration arrives inside a character, that character is finished and the ROM's text follows.
* CPU PLL or memory PLL missing: the reason, LED off, SD lines released. Video PLL missing: the ROM runs, no HDMI clock.
* Lost calibration: LED steady on, nothing reset.
* 11 broken variants of the top are caught: line taken inside a character, start without calibration, start waiting for the video PLL, key ignored, not debounced, resetting the controller, lost calibration not shown,
  SD command always driven, SD data direction reversed, printer silent, printer early.

Not simulated: the DDR3 controller itself, NetBSD, a press of the key during card traffic.

**After routing** (Education 1.9.11.03, `place_option` 3, one run; AP68040 b16aa6a in its version for Gowin, Sipeed's IP files; estimates of the tool):

| Clock | Constraint, MHz | Reported limit, MHz | Violated setup / hold |
|---|---:|---:|---:|
| 50 MHz input | 50 | 126.8 | 0 / 0 |
| CPU (runs at 25) | 33.75 | 31.9 | 93 / 0 |
| `clk_out` of the controller | 100 | 109.4 | 0 / 0 |
| memory clock | 400 | 2016 (one level, not meaningful) | 0 / 0 |
| pixel | 74.375 | 97.8 | 0 / 0 |

The serial clock has no timing paths. **The CPU clock meets the 25 MHz it runs at with 28% to spare, but not the constraint of 33.75 MHz** (worst slack -1.68 ns; the violated paths of the report are inside the CPU).
The same system without DDR3 and pins met it with this setting ([A2](../plan-138k.md#a2-results)). Other settings were not tried with T4.

Logic 69,290 of 138,240 (51%), registers 23,343, **277 of 340 block RAMs** (82%), 22 DSP, 3 PLLs. All 82 ports are at the pins of the table with the intended I/O type and pull.

Analysed between the CPU clock and `clk_out` with at most 10 ns: the bridge's pointers (worst slack 8.6 ns) and reset release. Not related by the analysis, as in T2 and T3: the 50 MHz clock, the memory clock and
the pixel and serial clocks, each against everything else; so nothing between the CPU clock and the pixel clock, or between the 50 MHz logic (printer, LED, start) and the CPU, is timed. It rests on the synchronisers.
The queue data of the bridge is not analysed either ([ddr3.md](../memory/ddr3.md#results)). Warnings of the kinds seen before: `PR1014` (V22), `TA1123` (`cpu_clk` is constrained to 33.75 while the PLL gives 25, and `ser` as in T2).

A later route with the CPU's FPU fixes and a faster `ddr3_bridge` is in the [plan](../plan-138k.md#a8-results); **use that one on the board.**
Reports and bitstreams are in the Gowin work directory: `a4-system.KhmIUR`, `a4-hello.iTf3As`, `a4-picture.KU7Zv5`, each `run/impl/pnr/` (`project.rpt.txt`, `project_tr_content.html`, `project.pin.html`, `project.fs`).

**Untested, only the board can tell:** everything above on hardware; in particular calibration, the SD card on these pins, the sense of the key AA13, and V14.


## Software for the board

2027-01-02. **Status: built; checked on the host and, for the start, in the whole-system simulation. Nothing has run on a board.** For steps B5 to B8 of the [plan](../plan-138k.md#part-b-on-the-board).

    os/netbsd/xnano/card138.sh WORK_DIR SETS_DIR XSRC_DIR build/netbsd/m138k
    scripts/check-card138.py build/netbsd/m138k/n138.img build/netbsd/m138k/netbsd-N138 build/netbsd/m138k/full.ffs

| In `build/netbsd/m138k` | |
|---|---|
| `n138.img` | Card: kernel `N138`, the complete official 1.6.2 base and etc sets, X (`Xnano`, xterm, twm, xclock, xcalc, all fonts), `xgray`, `xspeed`, `xtext`, `fbshot`, `fbturn`, `kbd`, and in `/root` `regress`, `swap`, `fptest`, `m138k-swapload.sh`, `m138k-sdtest.sh`. 128 MiB free, 96 MiB swap. Login `root`, no password |
| `n138-test.img` | Card as in the simulation: a small single-user root with `regress`, `swap`, `fptest`, `fbturn`, `kbd`, `fbshot` |
| `SHA256SUMS` | of both images and the kernel |

**What differs from the Nano's card.** Kernel `N138` (68040, MMU and FPU, native SD host, devices at FF000000, 512 KiB of framebuffer at the top of RAM); boot image for `boot040.S` (magic 4E383438, file systems from
sector 16384). The userland and the X programs are the same kind of binaries as the Nano's, from the sets of NetBSD/atari. The machine's RAM comes from the control register, not from the card.

**Floating point.** The 68040's FPU has no `FINTRZ`, `FINT`, `FMOVECR` or the transcendental instructions, and the userland uses them: it was built for a 68020 with a 68881, and `fintrz` and `fmovecr` are all over `sh`,
`init`, libc, libm and `Xnano`. The kernel does not interpret the instructions itself. `N138` has Motorola's FPSP (`sys/arch/m68k/fpsp`, option `FPSP`) and no `FPU_EMULATE`: vector 11 with a format $2 frame goes to the FPSP's
unimplemented-instruction handler, which takes the operands from the CPU's `FSAVE` frame and computes the result; vector 55 (data types such as denormals and packed decimal) and vectors 48 to 54 go to the FPSP too.
So these programs depend on the AP68040 producing the frames a real 68040 produces. Only a little of that has run: NetBSD's start and `awk`'s `exp` and `sqrt` in simulation. The CPU's [acceptance tests](../m0/ap68040-acceptance.md) do not cover it.

**`/root/fptest`** (`os/netbsd/nano68k/fptest.c`, also `/bin/fptest` on the test card) tests this path: every instruction the FPU hands to the FPSP, with register, memory, immediate and data-register operands,
denormals and unnormals, overflow and underflow, then the result, FPSR, FPIAR and every other register; operands on absent pages, four processes with their own FP contexts, and SIGFPE.
Its expected values come from `fptest-gen.py` (Python's exact and decimal arithmetic), with Motorola's stated error bounds as tolerances. `fptest quick` shortens the run with four processes. It must end in `FPTEST PASSED`.
It found three faults of AP68040 b16aa6a, which [our patch](../../tools/ap68040/fpu.patch) corrects ([what they were](../m0/ap68040-acceptance.md#fpu-and-fpsp)).
With the patched CPU `fptest quick`, all sections, passes in the whole-system simulation (716 checks, 2027-01-02). **A circuit built without the patch can be stopped by a user program** (section `paged`).

### Writing a card

    lsblk -o NAME,SIZE,TRAN,RM,MODEL
    sudo scripts/write-card.sh build/netbsd/m138k/n138.img /dev/sdX

The script shows the device, refuses one that is mounted or neither USB, SD nor removable, wants the name typed again, writes and reads back. Everything on the card is lost.

### B5: CPU, boot ROM and L2 on DDR3

Load T4 (`scripts/console138k.sh system`), open the serial console at 115,200 baud with the [PC program](../host/README.md) or a terminal, insert `n138-test.img`'s card.
Expect `nano68k 138K boot 1`, the RAM test, the kernel's messages with `ld0`, `input0`, `fb0`, and `Enter pathname of shell`; Return gives a shell. Then:

    mount -u -o rw /
    /bin/regress
    awk 'BEGIN{printf "%.6f %d %.6f %.6f\n", exp(1)*sqrt(2), 3.9*2, sin(1), atan2(1,1)}'

`regress` must report no `BAD` line; `awk` must print `3.844231 7 0.841471 0.785398`.
Then `/bin/fptest` must end in `FPTEST PASSED` ([Floating point](#software-for-the-board)).

**Gap:** the CPU programs of the acceptance tests (`sim/ap040/checks.S`, `sweep.S`) need devices of their test bench and do not run from a card. What B5 asks for is covered by `regress` only.
The board top ties the ROM's keys to 0, so the ROM's test of every word of RAM cannot be started.

### B6: SD card

On either card, single user or logged in: `sh /root/m138k-sdtest.sh 20 4` on the full card writes 4 MiB of random data raw to the swap partition, 20 times in 16 places, and compares what it reads back. Swap stays off until the next start.
Repeat with each card. Pulling the card while it runs must end in I/O errors, not in wrong data or a hang; after putting it back, restart.

**Gap:** the ROM and the driver always use four data lines. A test with one line needs a changed driver; the controller has the mode.

### B7: NetBSD

1. `n138-test.img`: single user as in B5, `regress`, `swapctl -a /dev/ld0b && swap`, `sync; mount -u -o ro /; fsck_ffs -fn /dev/rld0a`, `reboot`.
2. `n138.img`: normal start, login `root`. `/root/regress`, `sh /root/m138k-swapload.sh`, `sync`, `reboot`; `shutdown now` and `fsck_ffs -fn /dev/rld0a` for the file check of this card.
3. 16, 32 and 64 MiB: build T4 with `RAM_MIB=16 scripts/console138k.sh system` and so on, and repeat. `swap` alone uses 6.5 MiB and swaps only on 8 MiB; on larger memories `m138k-swapload.sh` runs enough copies at once.
4. Record times of boot and login from the PC program's log.

### B8: X with the PC's keyboard and mouse

Start the PC program, click into its input pane (the right Ctrl key releases). On the board, logged in on the serial console:

    . /etc/session.sh
    kbd jp                                     # the console's layout, if the keyboard is Japanese
    fbturn 1                                   # or 2, or 0: the console too; for later logins: echo 1 >/etc/turn
    Xnano :0 -turn 1 -kb jp -noreset -ac -nolisten tcp </dev/null & X=$!
    ready
    xsetroot -solid gray; twm -f /etc/twmrc & xterm -geometry 80x24+30+40 & xclock -geometry 200x200+500+60 &
    xgray                                      # times per scene on standard output
    xspeed                                     # made for portrait
    xtext                                      # must end without a difference
    fbshot >/dev/console                       # from an xterm: the picture on the PC
    kill $X

Both directions of the monitor (`-turn 1`, `-turn 2`) and landscape (`-turn 0`). The server says `Drawing with the BitBLT circuit`; with `XNANO_CPU=1` the CPU draws, for comparison.
