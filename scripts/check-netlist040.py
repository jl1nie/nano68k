#!/usr/bin/env python3
"""For check-netlist040.sh: NETLIST.vo DIRECTORY. Writes netlist_dut.svh, the part of tb_ap040.sv that puts the
netlist of sim/ap040/netlist_top.sv on the bus with the RTL beside it, and prints the cells the netlist uses."""
import collections, re, sys

# --mutate NETLIST OUT lut|rom: one bit of one truth table of the ALU's adder, or of one block of the predecoder's ROM
# (in the word of MOVE #imm,SR, the programs' first instruction), so that the comparison can be seen to fail. Not
# every bit is one the programs use: these two are.
if sys.argv[1] == "--mutate":
    text, out, what = open(sys.argv[2]).read(), sys.argv[3], sys.argv[4]
    name, param, bit = dict(lut=(r"\\cpu/be/alu/add_r_5_\w+", "INIT", 3),
                            rom=(r"\\cpu/fetch/pdrom/pd_rom_pd_rom_0_6_s", "INIT_RAM_11", 190))[what]
    m = re.search(rf"^defparam {name} \.{param}=(\d+)'h([0-9A-Fa-f]+);", text, re.M)
    if not m:
        sys.exit(f"nothing to mutate for {what}")
    value = f"{int(m.group(2), 16) ^ 1 << bit:0{len(m.group(2))}X}"
    open(out, "w").write(text[:m.start(2)] + value + text[m.end(2):])
    sys.exit(print(f"mutant {what}: bit {bit} of {m.group(0)[9:70].strip()} changed"))

text = open(sys.argv[1]).read()
if "pragma protect" in text:
    sys.exit("the netlist is encrypted")
cells = collections.Counter(re.findall(r"^([A-Z][A-Z0-9_]*) (?=\\|[A-Za-z_])", text, re.M))
top = re.search(r"^module netlist_top\b.*?^endmodule", text, re.M | re.S).group(0)
ports = {m.group(3): m.group(1) for m in re.finditer(r"^(input|output) (\[\d+:\d+\] )?(\w+);", top, re.M)}

inputs = dict(clk="clk", bclk_en="ben", rsti_n="rst_n", d_i="din", ta_n="ta_n", tea_n="tea_n", tci_n="tci_n",
              tbi_n="tbi_n", ipl_n="ipl_n", avec_n="avec_n", cdis_n="1'b1", mdis_n="1'b1")
# netlist port: (testbench signal, width, when it must equal the RTL's)
always, transfer, data = "", "in_transfer && ", "busy && !b_rw && d_oe && "
outputs = dict(ts_n=("ts_n", 1, always), lock_n=("lock_n", 1, always), locke_n=("locke_n", 1, always),
               d_oe=("d_oe", 1, always), rsto_n=("g_rsto_n", 1, always), dbg_halted=("halted", 1, always),
               a_o=("a", 32, transfer), rw_n=("rw_n", 1, transfer), siz=("siz", 2, transfer), tt=("tt", 2, transfer),
               tm=("tm", 3, transfer), d_o=("dout", 32, data))
want = {**{n: "input" for n in inputs}, **{n: "output" for n in outputs}}
if ports != want:
    sys.exit(f"ports of the netlist and of the bench differ: {sorted(set(ports.items()) ^ set(want.items()))}")

sv = ["  wire g_rsto_n;", "  assign unused_pc = '0;"]
sv += [f"  wire [{w - 1}:0] r_{n};" for n, (_, w, _) in outputs.items()]
sv.append("  netlist_top cpu(" + ", ".join([f".{n}({v})" for n, v in inputs.items()] +
                                         [f".{n}({v[0]})" for n, v in outputs.items()]) + ");")
rtl = dict(inputs, a_i="32'hffffffff", ts_n_i="1'b1", rw_n_i="1'b1", siz_i="2'b0", tt_i="2'b0", sc="2'b0",
           bg_n="1'b0", bb_n_i="1'b1")
sv.append("  ap68040 rtl(" + ", ".join([f".{n}({v})" for n, v in rtl.items()] +
                                      [f".{n}(r_{n})" for n in outputs]) + ");")
sv.append("  longint compared = 0, differing = 0, first_diff = -1;")
sv.append("  wire in_transfer = !ts_n || busy;")
sv.append("  always @(posedge clk) if (rst_n) begin")
sv.append('    automatic string d = "";')
sv.append("    compared++;")
for n, (g, _, when) in outputs.items():
    sv.append(f'    if ({when}{g} !== r_{n}) d = {{d, $sformatf(" {n}=%h(rtl %h)", {g}, r_{n})}};')
sv.append('    if (d != "") begin')
sv.append('      if (differing < 5) $display("DIFF at %0d:%s", cyc, d);')
sv.append("      if (first_diff < 0) first_diff = cyc;")
sv.append("      differing++;")
sv.append("    end")
sv.append("  end")
open(f"{sys.argv[2]}/netlist_dut.svh", "w").write("\n".join(sv) + "\n")
print(f"{sum(cells.values())} cells: " + ", ".join(f"{n} {c}" for c, n in sorted(cells.items())))
