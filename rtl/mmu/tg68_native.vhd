-- Native mixed-language binding. Single 16-bit physical transfers only.
architecture native of TG68K_MMU030 is
  component tg68_bridge is
    port (
      clk, reset, ack, berr, cmd, fault_ack, in_exception, rmw, cmd_areg : in std_logic;
      ls, lanes : in std_logic_vector(1 downto 0);
      fc, cmd_op, cmd_fc, cmd_level : in std_logic_vector(2 downto 0);
      va, tc, tt0, tt1 : in std_logic_vector(31 downto 0);
      crp, srp : in std_logic_vector(63 downto 0);
      wd, rd : in std_logic_vector(15 downto 0);
      pa : out std_logic_vector(31 downto 0);
      data : out std_logic_vector(15 downto 0);
      ps, strobes : out std_logic_vector(1 downto 0);
      stall, failed, fault, double_halt : out std_logic;
      mmusr : out std_logic_vector(15 downto 0);
      mmusr_we : out std_logic
    );
  end component;
  signal strobes : std_logic_vector(1 downto 0);
  signal failed, double_halt : std_logic;
begin
  adapter: tg68_bridge port map (
    clk=>clk, reset=>reset, ack=>p_ack, berr=>p_berr, rmw=>l_rmw, cmd_areg=>cmd_areg, cmd=>cmd_go, fault_ack=>f_ack,
    in_exception=>in_exception, ls=>l_state, lanes=>l_uds & l_lds,
    fc=>l_fc, cmd_op=>cmd_op, cmd_fc=>cmd_fc, cmd_level=>cmd_level, va=>l_addr, tc=>tc, tt0=>tt0, tt1=>tt1,
    crp=>crp, srp=>srp, wd=>l_wr, rd=>p_rd, pa=>p_addr, data=>p_wr, ps=>p_state,
    strobes=>strobes, stall=>stall, failed=>failed, fault=>fault, double_halt=>double_halt,
    mmusr=>mmusr, mmusr_we=>mmusr_we);
  halted <= failed or double_halt;
  p_uds <= strobes(1);
  p_lds <= strobes(0);
  p_ci <= '0';
  p_long <= '0';
  desc_addr <= (others=>'0');
end;
