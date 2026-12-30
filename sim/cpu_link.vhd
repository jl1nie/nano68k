library std;
use std.textio.all;
architecture link of TG68K_MMU030 is
begin
  mmusr <= (others=>'0'); mmusr_we <= '0'; desc_addr <= (others=>'0');
  p_ci <= '0'; p_long <= '0'; halted <= '0';
  process
    file tx : text open write_mode is "cpu.tx";
    file rx : text open read_mode is "cpu.rx";
    variable s : line;
    variable first : boolean := true;
    variable a : std_logic_vector(31 downto 0);
    variable d : std_logic_vector(15 downto 0);
    variable b : std_logic_vector(5 downto 0);
    procedure send(v : std_logic_vector) is
      variable c : std_logic_vector(v'range);
    begin
      -- Bit by bit: to_01 on a vector clears every bit if any one is unknown,
      -- which used to hide reset while the function code was still undefined.
      for i in v'range loop
        if to_x01(v(i))='1' then c(i):='1'; else c(i):='0'; end if;
      end loop;
      hwrite(s, c); write(s, string'(" "));
    end;
  begin
    wait until falling_edge(clk);
    if first then send(x"C4"); first := false; else send(reset & p_ack & cmd_go & l_state & l_fc); end if;
    send(l_addr); send(l_uds & l_lds); write(s, to_x01(l_wr)); write(s, string'(" "));
    send(tc); send(crp); send(tt0); send(tt1); send(in_exception & cmd_op);
    writeline(tx,s); flush(tx);
    readline(rx,s);
    for i in s.all'range loop
      if s(i)='x' then s(i):='X'; end if;
    end loop;
    hread(s,a); read(s,d); hread(s,b);
    p_addr <= a; p_wr <= d; fault <= b(5); stall <= b(4); p_state <= b(3 downto 2);
    p_uds <= b(1); p_lds <= b(0);
    wait for 10 ns;
    send(f_ack & to_01(p_rd)); writeline(tx,s); flush(tx);
  end process;
end;
