# T1: clocks and serial port

Contract: [docs/system/console138k.md](../../../docs/system/console138k.md#test-circuits). Step B2. Not yet run on a board.

## Build

From WSL, with GOWIN EDA on the Windows side (tried: Education 1.9.11.03); `GW_SH` and `GOWIN_WORK` change the places:

    scripts/console138k.sh hello        # or: picture

It prints the build number, the directory and the bitstream, `.../run/impl/pnr/project.fs`.

## Load into SRAM

USB cable in the socket **`MCU`**. Open the serial port first (115,200 baud, 8N1): the first report comes once, about
a second after loading. Then, in `Programmer\bin` of the GOWIN installation (Windows):

    programmer_cli.exe --device GW5AST-138C --operation_index 2 --fsFile <project.fs, as a Windows path>

Operation 2 is "SRAM Program": volatile. **Use no other operation; the flash is not written.**
If JTAG works and the serial port stays silent, pull the cable and put it back, then load again.

## What to expect

    nano68k T1 hello, build <yymmddhhmm>
    clk50 50000000 Hz reference
    clk25 25000000 Hz
    clk74 74375000 Hz
    clk371 371875000 Hz
    lock25=1 lockvideo=1
    key_aa13=1 key_f4=0 card_y13=1
    framing=0 overrun=0 dropped=0
    end

The three measured values are within a few tens of Hz of these, as the board's oscillator is both clock and reference.
`lock25` and `lockvideo` show the PLLs; a clock that does not run reads 0. About 70000000 and 350000000 would mean that
the PLL's fraction is not applied (see `../tc_pll.sv`).
The third line from the end gives the levels at the pins: the keys AA13 (pulled up here, expected 0 while pressed) and F4 (pulled down,
1.5 V, expected 1 while pressed) and the card-present pin Y13 (pulled up). What they show with the key pressed and with a card in is what B2 is to find out;
the values above are only the expected ones.
`?` prints the report again; if it does, pin V14 works. Every other byte comes back. For the 1 MB comparison leave out
the byte 3Fh (`?`). LED V13 blinks once a second.
