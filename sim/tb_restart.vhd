library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;
entity tb_restart is
  generic (protect, fetch, movem, discard, nested : boolean := false);
end;
architecture test of tb_restart is
  signal clk, rst_n : std_logic := '0';
  signal reboot : boolean := false;
  signal addr : std_logic_vector(31 downto 0);
  signal rd, wr : std_logic_vector(15 downto 0);
  signal state : std_logic_vector(1 downto 0);
  signal uds, lds, nw : std_logic;
  type ram is array(0 to 2047) of std_logic_vector(15 downto 0);
  signal mem : ram := (others=>x"0000");
  function initial_leaf return std_logic_vector is
  begin
    if protect then return x"401D"; end if;
    return x"0000";
  end;
  signal leaf : std_logic_vector(15 downto 0) := initial_leaf;
begin
  clk <= not clk after 31.25 ns;
  process
  begin
    wait for 500 ns; rst_n <= '1';
    wait until reboot; rst_n <= '0';
    wait for 500 ns; rst_n <= '1'; wait;
  end process;
  cpu: entity work.TG68KdotC_Kernel port map(
    clk=>clk, nReset=>rst_n, CPU=>"11", CPU030=>'1', EC030=>'0',
    IPL_autovector=>'1', data_in=>rd, addr_out=>addr, data_write=>wr,
    nWr=>nw, nUDS=>uds, nLDS=>lds, busstate=>state);
  fixture: block
  -- ROM indexed in words. Load CRP and TC, then cross a page boundary.
  type rom_type is array(natural range <>) of std_logic_vector(15 downto 0);
  constant program : rom_type := (
    x"F039",x"4C00",x"0000",x"0210", x"F039",x"4000",x"0000",x"0200",
    x"23FC",x"1122",x"3344",x"0000",x"0FFE",
    x"33FC",x"CAFE",x"0000",x"0600",x"60FE");
  constant multi : rom_type := (x"7011",x"7222",x"48B8",x"0003",x"0FFE");
  constant handler : rom_type := (
    x"33FC",x"4019",x"0000",x"2006",x"F000",x"2400",x"4E73");
  signal a : integer;
  begin
  a <= to_integer(unsigned(addr(15 downto 0)));
  process(all)
  begin
    if movem and a>=264 and a<274 then rd<=multi((a-264)/2);
    elsif discard and a=268 then rd<=x"0FFE";
    elsif discard and a=4094 then rd<=x"60E0";
    elsif discard and a>=4064 and a<4074 then rd<=program(13+(a-4064)/2);
    else
      case a is
        when 2 => if nested then rd<=x"3E00"; else rd<=x"0E00"; end if;
        when 6 => if reboot then rd<=x"0500"; else rd<=x"00F8"; end if;
        when 1280 => rd<=x"33FC";
        when 1282 => rd<=x"BEEF";
        when 1284 => rd<=x"0000";
        when 1286 => rd<=x"0602";
        when 10 => rd<=x"0300";
        when 264 to 269 =>
          if fetch or discard then
            case a is
              when 264 => rd<=x"4EF9";
              when 266 => rd<=x"0000";
              when others => rd<=x"1000";
            end case;
          else rd<=program((a-248)/2); end if;
        when 16384 to 16393 => rd<=program(13+(a-16384)/2);
        when 248 to 263 | 270 to 283 => rd<=program((a-248)/2);
        when 768 to 781 => rd<=handler((a-768)/2);
        when 512 => rd<=x"80C0";
        when 514 => rd<=x"AA00";
        when 528 => rd<=x"7FFF";
        when 530 => rd<=x"0002";
        when 534 => rd<=x"1000";
        when 16#1002# => rd<=x"200A";
        when 16#2002# => rd<=x"0019";
        when 16#2006# => rd<=leaf;
        when 16#200A# => rd<=x"2019";
        when others => rd<=mem((a/2) mod 2048);
      end case;
    end if;
  end process;
  process
    variable speculative, second_leaf : boolean := false;
    variable quiet : natural := 0;
    variable fetched : boolean := false;
    variable saved_pc : std_logic_vector(15 downto 0) := x"0108";
    variable first_word : std_logic_vector(15 downto 0) := x"1122";
    variable last_word : std_logic_vector(15 downto 0) := x"3344";
    variable phase : natural := 0;
    variable written : std_logic_vector(45 downto 0) := (others=>'0');
    variable slot : integer;
    variable vector_seen, rte_seen : boolean := false;
  begin
    if movem then
      saved_pc:=x"010C"; first_word:=x"0011"; last_word:=x"0022";
    end if;
    if fetch then phase:=1; end if;
    for i in 1 to 3000 loop
      wait until rising_edge(clk);
      if reboot then
        if state="00" and addr=x"00000500" then fetched:=true; end if;
        if state="11" then
          assert fetched and rst_n='1' and addr=x"00000602" and wr=x"BEEF"
            and nw='0' and uds='0' and lds='0' severity failure;
          report "PASS nested reset recovery";
          std.env.finish;
        end if;
        next;
      end if;
      if state="10" and addr=x"00002006" then speculative:=true; end if;
      if nested and second_leaf then
        assert state="01" severity failure;
        quiet:=quiet+1;
        if quiet=256 then
          report "PASS nested fault bus quiescence";
          reboot <= true;
        end if;
      end if;
      if nested and state="10" and addr=x"0000200E" then
        assert phase=1 and speculative severity failure;
        second_leaf:=true;
      end if;
      if nested and phase=1 then
        assert state/="11" and addr/=x"00000008" severity failure;
      end if;
      if discard and state="11" then
        assert speculative and addr=x"00000600" and wr=x"CAFE"
          and uds='0' and lds='0' and nw='0' severity failure;
        report "PASS discarded fetch";
        std.env.finish;
      end if;
      if state="10" and addr=x"00000008" then
        assert phase=1 and not vector_seen severity failure;
        vector_seen := true;
      end if;
      if state="10" and addr=x"00000DA4" and phase=2 then
        rte_seen := true;
      end if;
      if fetch and state="00" and addr=x"00004000" then
        assert phase=2 and rte_seen severity failure;
        phase:=3;
      end if;
      if state="11" then
        assert nw='0' and uds='0' and lds='0' and not is_x(addr)
          and addr(31 downto 16)=x"0000" and addr(0)='0' severity failure;
        case a is
          when 16#FFE# =>
            assert not fetch and phase=0 and wr=first_word severity failure;
            phase := 1;
          when 16#DA4# to 16#DFE# =>
            slot := (a-16#DA4#)/2;
            assert phase=1 and written(slot)='0' severity failure;
            written(slot) := '1';
            assert not is_x(wr) or a>=16#DE4# severity failure;
            mem(a/2)<=wr;
          when 16#2006# =>
            assert phase=1 and vector_seen and wr=x"4019" severity failure;
            assert written=(written'range=>'1') severity failure;
            assert mem(16#DA4#/2)=x"2700" severity failure;
            if fetch then
              assert mem(16#DA6#/2)=x"0000" and mem(16#DA8#/2)=x"1000" severity failure;
              assert mem(16#DAA#/2)=x"B008" and mem(16#DAE#/2)=x"5066" severity failure;
            else
              assert mem(16#DA6#/2)=x"0000" and mem(16#DA8#/2)=saved_pc severity failure;
              assert mem(16#DAA#/2)=x"B008" and mem(16#DAE#/2)=x"0125" severity failure;
              assert mem(16#DBE#/2)=last_word severity failure;
            end if;
            assert mem(16#DB4#/2)=x"0000" and mem(16#DB6#/2)=x"1000" severity failure;
            leaf<=wr;
            phase := 2;
          when 16#4000# =>
            assert not fetch and phase=2 and rte_seen and wr=last_word severity failure;
            phase := 3;
          when 16#600# =>
            assert phase=3 and wr=x"CAFE" severity failure;
            report "PASS restart movem=" & boolean'image(movem) & " fetch=" & boolean'image(fetch) & " protect=" & boolean'image(protect);
            std.env.finish;
          when others => assert false report "unexpected write" severity failure;
        end case;
      end if;
    end loop;
    assert false report "timeout" severity failure;
  end process;
  end block;
end;
