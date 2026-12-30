library ieee;
use ieee.std_logic_1164.all;
entity tb_m0 is end;
architecture test of tb_m0 is
  signal clk, rst_n : std_logic := '0';
  signal addr : std_logic_vector(31 downto 0);
  signal rd, wr : std_logic_vector(15 downto 0);
  signal state : std_logic_vector(1 downto 0);
  signal uds, lds, nw : std_logic;
begin
  clk <= not clk after 31.25 ns;
  rst_n <= '1' after 500 ns;
  cpu: entity work.TG68KdotC_Kernel port map(
    clk=>clk, nReset=>rst_n, CPU=>"11", CPU030=>'1', EC030=>'0',
    IPL_autovector=>'1', data_in=>rd, addr_out=>addr, data_write=>wr,
    nWr=>nw, nUDS=>uds, nLDS=>lds, busstate=>state);
  with addr select rd <=
    x"0000" when x"00000000" | x"00000004",
    x"1000" when x"00000002", x"00F8" when x"00000006",
    x"F039" when x"000000F8", x"4C00" when x"000000FA", -- CRP
    x"0000" when x"000000FC", x"0210" when x"000000FE",
    x"7FFF" when x"00000210", x"0002" when x"00000212",
    x"0000" when x"00000214", x"1000" when x"00000216",
    x"0000" when x"00001000" | x"00002000" | x"00002004",
    x"200A" when x"00001002", x"0019" when x"00002002",
    x"4019" when x"00002006",
    x"F039" when x"00000100" | x"00000108", -- PMOVE absolute long
    x"4000" when x"00000102", x"4200" when x"0000010A",
    x"0000" when x"00000104" | x"0000010C",
    x"0200" when x"00000106", x"1300" when x"0000010E",
    x"60FE" when x"00000110",
    x"80C0" when x"00000200", x"AA00" when x"00000202",
    x"4E71" when others;
  process
    variable first : boolean := true;
  begin
    wait until rst_n='1';
    for i in 1 to 2000 loop
      wait until rising_edge(clk);
      if state="11" then
        report to_hstring(addr) & " " & to_hstring(wr);
        assert nw='0' and uds='0' and lds='0' severity failure;
        if first then
          assert addr=x"00004300" and wr=x"80C0" severity failure;
          first := false;
        else
          assert addr=x"00004302" and wr=x"AA00" severity failure;
          report "PASS PMOVE TC";
          std.env.finish;
        end if;
      end if;
    end loop;
    assert false report "timeout" severity failure;
  end process;
end;
