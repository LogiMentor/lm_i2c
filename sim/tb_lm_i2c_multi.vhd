--=============================================================================
-- Module Name : tb_lm_i2c_multi
-- Library     : -
-- Project     : lm_i2c
-- Company     : LogiMentor Srl
-------------------------------------------------------------------------------
-- Description:
--  Multi-controller regression with two real lm_i2c_master instances and one
--  real lm_i2c_target on a resolved bus. The three system clocks are
--  independent and drift across g_iterations repetitions of each scenario. The
--  drift of controller 1 comes from g_clk_1_skew_ppm, which makes it run below
--  g_clk_1_hz. Set zero to run a clock limit exactly. A passive decoder
--  converts SCL and SDA into a text log that is compared with a literal
--  expectation, and checks the published minimum bus timing. A controller that
--  loses arbitration repeats its transfer from START.
--
--  g_case selects the scenario:
--   0 : identical write transfers
--   1 : bytes that differ in the first bit
--   2 : address bytes that differ in the last bit (write against read)
--   3 : data bytes that differ in the last bit
--   4 : identical two-byte reads
--   5 : NACK against ACK after the same read byte
--   6 : identical combined reads with repeated START
--   7 : repeated START followed by different address bytes
--   8 : identical writes with target clock stretching
--   9 : START requests staggered by 100 ns to 900 ns
--  10 : START request of controller 1 swept across the START of controller 0
-------------------------------------------------------------------------------
-- Copyright 2026 LogiMentor Srl
-- SPDX-License-Identifier: Apache-2.0
--=============================================================================

library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;

library std;
use std.env.all;

entity tb_lm_i2c_multi is
  generic (
    g_case           : natural  := 0;
    g_clk_0_hz       : positive := 10_000_000;
    g_i2c_0_hz       : positive := 200_000;
    g_clk_1_hz       : positive := 10_000_000;
    g_i2c_1_hz       : positive := 400_000;
    -- Lengthens the clock period of controller 1. Zero runs g_clk_1_hz exactly.
    g_clk_1_skew_ppm : natural := 3000;
    g_iterations     : positive := 18
  );
end entity tb_lm_i2c_multi;

architecture a_tb of tb_lm_i2c_multi is

  type t_positive_pair is array (0 to 1) of positive;
  type t_natural_pair is array (0 to 1) of natural;
  type t_time_pair is array (0 to 1) of time;
  type t_byte_pair is array (0 to 1) of std_logic_vector(7 downto 0);

  type t_command is record
    start    : std_logic;
    stop     : std_logic;
    read     : std_logic;
    nack     : std_logic;
    data     : std_logic_vector(7 downto 0);
    rsp_nack : std_logic;
    rsp_data : std_logic_vector(7 downto 0);
  end record t_command;
  type t_script is array (natural range <>) of t_command;

  function f_write (
    data     : std_logic_vector(7 downto 0);
    start    : std_logic := '0';
    stop     : std_logic := '0';
    rsp_nack : std_logic := '0'
  ) return t_command is
  begin
    return (start, stop, '0', '1', data, rsp_nack, x"00");
  end function f_write;

  function f_read (
    data : std_logic_vector(7 downto 0);
    nack : std_logic
  ) return t_command is
  begin
    return ('0', nack, '1', nack, x"00", '0', data);
  end function f_read;

  -- The target answers at 0x12: 0x24 selects write and 0x25 selects read.
  function f_script (
    index : natural
  ) return t_script is
    constant C_WRITE_34 : t_script :=
      (f_write(x"24", start => '1'), f_write(x"34", stop => '1'));
    constant C_WRITE_35 : t_script :=
      (f_write(x"24", start => '1'), f_write(x"35", stop => '1'));
    constant C_READ_1 : t_script :=
      (f_write(x"25", start => '1'), f_read(x"3C", '1'));
    constant C_READ_2 : t_script :=
      (f_write(x"25", start => '1'), f_read(x"3C", '0'), f_read(x"C7", '1'));
    constant C_COMBINED : t_script :=
      (f_write(x"24", start => '1'), f_write(x"12"),
       f_write(x"25", start => '1'), f_read(x"3C", '1'));
  begin
    case g_case is
      when 0 =>
        return C_WRITE_35;
      when 1 | 10 =>
        if index = 0 then
          return (0 => f_write(x"A4", start => '1', stop => '1', rsp_nack => '1'));
        end if;
        return C_WRITE_35;
      when 2 =>
        if index = 0 then
          return C_READ_1;
        end if;
        return C_WRITE_35;
      when 3 | 9 =>
        if (index = 0) = (g_case = 3) then
          return C_WRITE_35;
        end if;
        return C_WRITE_34;
      when 4 =>
        return C_READ_2;
      when 5 =>
        if index = 0 then
          return C_READ_1;
        end if;
        return C_READ_2;
      when 6 =>
        return C_COMBINED;
      when 7 =>
        if index = 0 then
          return (f_write(x"24", start => '1'), f_write(x"12"),
                  f_write(x"35", start => '1', stop => '1', rsp_nack => '1'));
        end if;
        return C_COMBINED;
      when others =>
        return (f_write(x"24", start => '1'), f_write(x"96"),
                f_write(x"35", stop => '1'));
    end case;
  end function f_script;

  function f_expected_log return string is
  begin
    case g_case is
      when 0      => return "S24a35aP";
      when 1 | 10 => return "S24a35aPSA4nP";
      when 2      => return "S24a35aPS25a3CnP";
      when 3 | 9  => return "S24a34aPS24a35aP";
      when 4      => return "S25a3CaC7nP";
      when 5      => return "S25a3CaC7nPS25a3CnP";
      when 6      => return "S24a12aS25a3CnP";
      when 7      => return "S24a12aS25a3CnPS24a12aS35nP";
      when others => return "S24a96a35aP";
    end case;
  end function f_expected_log;

  -- In every contested case, controller 0 transmits the losing logic one.
  function f_expected_losses return natural is
  begin
    case g_case is
      when 1 | 2 | 3 | 5 | 7 | 10 => return 1;
      when others                 => return 0;
    end case;
  end function f_expected_losses;

  function f_period (
    frequency : positive
  ) return time is
  begin
    return 2 * ((1 sec / frequency + 2 fs) / 2);
  end function f_period;

  function f_mode_time (
    standard_time : time;
    fast_time     : time
  ) return time is
  begin
    if g_i2c_0_hz <= 100_000 and g_i2c_1_hz <= 100_000 then
      return standard_time;
    else
      return fast_time;
    end if;
  end function f_mode_time;

  constant C_CLK_HZ    : t_positive_pair := (g_clk_0_hz, g_clk_1_hz);
  constant C_I2C_HZ    : t_positive_pair := (g_i2c_0_hz, g_i2c_1_hz);
  -- By default the second clock is slightly slow so that the clock phases
  -- drift. It then runs below g_clk_1_hz.
  constant C_PERIOD    : t_time_pair := (
    f_period(g_clk_0_hz),
    2 * (f_period(g_clk_1_hz) * (1_000_000 + g_clk_1_skew_ppm) / 2_000_000)
  );
  constant C_TARGET_PERIOD : time := 40.2 ns;
  constant C_LAUNCH_LEAD   : time := 3 us;
  -- The fastest controller sets the minimum timing of a synchronized bus.
  constant C_T_LOW    : time := f_mode_time(4.7 us, 1.3 us);
  constant C_T_HIGH   : time := f_mode_time(4.0 us, 0.6 us);
  constant C_T_BUF    : time := f_mode_time(4.7 us, 1.3 us);
  constant C_T_SU_STA : time := f_mode_time(4.7 us, 0.6 us);
  constant C_T_SU_STO : time := f_mode_time(4.0 us, 0.6 us);
  constant C_T_SU_DAT : time := f_mode_time(250 ns, 100 ns);
  constant C_LATE_STEP : time := C_T_HIGH / 24;

  signal s_clk        : std_logic_vector(0 to 1) := "00";
  signal s_target_clk : std_logic := '0';
  signal s_rst_n      : std_logic := '0';
  signal s_iteration  : natural := 0;
  signal s_done       : t_natural_pair := (0, 0);
  signal s_losses     : t_natural_pair := (0, 0);

  signal s_cmd_valid    : std_logic_vector(0 to 1) := "00";
  signal s_cmd_start    : std_logic_vector(0 to 1) := "00";
  signal s_cmd_stop     : std_logic_vector(0 to 1) := "00";
  signal s_cmd_read     : std_logic_vector(0 to 1) := "00";
  signal s_cmd_nack     : std_logic_vector(0 to 1) := "11";
  signal s_cmd_data     : t_byte_pair := (others => x"00");
  signal s_cmd_ready    : std_logic_vector(0 to 1);
  signal s_rsp_ready    : std_logic_vector(0 to 1) := "00";
  signal s_rsp_valid    : std_logic_vector(0 to 1);
  signal s_rsp_data     : t_byte_pair;
  signal s_rsp_nack     : std_logic_vector(0 to 1);
  signal s_rsp_arb_lost : std_logic_vector(0 to 1);
  signal s_rsp_error    : std_logic_vector(0 to 1);
  signal s_bus_busy     : std_logic_vector(0 to 1);
  signal s_scl_low      : std_logic_vector(0 to 1);
  signal s_sda_low      : std_logic_vector(0 to 1);

  signal s_target_scl_low : std_logic;
  signal s_target_sda_low : std_logic;
  signal s_target_stop    : std_logic;
  signal s_rx_valid       : std_logic;
  signal s_rx_ready       : std_logic := '0';
  signal s_rx_data        : std_logic_vector(7 downto 0);
  signal s_tx_ready       : std_logic;
  signal s_tx_data        : std_logic_vector(7 downto 0) := x"3C";
  signal s_rx_last        : std_logic_vector(7 downto 0) := x"00";

  signal s_scl : std_logic;
  signal s_sda : std_logic;
  signal s_log : string(1 to 64) := (others => ' ');

begin

  s_clk(0)     <= not s_clk(0) after C_PERIOD(0) / 2;
  s_clk(1)     <= not s_clk(1) after C_PERIOD(1) / 2;
  s_target_clk <= not s_target_clk after C_TARGET_PERIOD / 2;

  s_scl <= '0' when s_scl_low /= "00" or s_target_scl_low = '1' else '1';
  s_sda <= '0' when s_sda_low /= "00" or s_target_sda_low = '1' else '1';

  gen_controller : for v_index in 0 to 1 generate
    constant C_SCRIPT : t_script := f_script(v_index);
  begin

    inst_controller : entity work.lm_i2c_master
      generic map (
        g_clk_freq_hz => C_CLK_HZ(v_index),
        g_i2c_freq_hz => C_I2C_HZ(v_index)
      )
      port map (
        clk_i             => s_clk(v_index),
        rst_n_i           => s_rst_n,
        bus_assume_free_i => '1',
        cmd_valid_i       => s_cmd_valid(v_index),
        cmd_start_i       => s_cmd_start(v_index),
        cmd_stop_i        => s_cmd_stop(v_index),
        cmd_stop_only_i   => '0',
        cmd_read_i        => s_cmd_read(v_index),
        cmd_data_i        => s_cmd_data(v_index),
        cmd_nack_i        => s_cmd_nack(v_index),
        rsp_ready_i       => s_rsp_ready(v_index),
        scl_i             => s_scl,
        sda_i             => s_sda,
        cmd_ready_o       => s_cmd_ready(v_index),
        rsp_valid_o       => s_rsp_valid(v_index),
        rsp_data_o        => s_rsp_data(v_index),
        rsp_nack_o        => s_rsp_nack(v_index),
        rsp_arb_lost_o    => s_rsp_arb_lost(v_index),
        rsp_cmd_error_o   => s_rsp_error(v_index),
        busy_o            => open,
        bus_busy_o        => s_bus_busy(v_index),
        scl_low_o         => s_scl_low(v_index),
        sda_low_o         => s_sda_low(v_index)
      );

    proc_driver : process
      variable v_step   : natural;
      variable v_losses : natural;
      variable v_launch : time;
    begin
      wait on s_iteration;
      v_losses := 0;
      -- A START follows its command by one to two clock periods. Compensate so
      -- that both controllers request the bus at nearly the same instant.
      v_launch := now + C_LAUNCH_LEAD - C_PERIOD(v_index);
      if g_case = 9 and v_index = 1 then
        v_launch := v_launch + ((s_iteration - 1) mod 9 + 1) * 100 ns;
      end if;
      if g_case = 10 and v_index = 1 then
        v_launch := v_launch + (s_iteration - 1) * C_LATE_STEP;
      end if;
      wait for v_launch - now;

      v_step := 0;
      while v_step < C_SCRIPT'length loop
        s_cmd_start(v_index) <= C_SCRIPT(v_step).start;
        s_cmd_stop(v_index)  <= C_SCRIPT(v_step).stop;
        s_cmd_read(v_index)  <= C_SCRIPT(v_step).read;
        s_cmd_nack(v_index)  <= C_SCRIPT(v_step).nack;
        s_cmd_data(v_index)  <= C_SCRIPT(v_step).data;
        s_cmd_valid(v_index) <= '1';
        wait until rising_edge(s_clk(v_index)) and s_cmd_ready(v_index) = '1';
        s_cmd_valid(v_index) <= '0';
        s_rsp_ready(v_index) <= '1';
        wait until rising_edge(s_clk(v_index)) and s_rsp_valid(v_index) = '1';
        s_rsp_ready(v_index) <= '0';
        assert s_rsp_error(v_index) = '0'
          report "unexpected command error"
          severity failure;
        if s_rsp_arb_lost(v_index) = '1' then
          v_losses := v_losses + 1;
          assert v_index = 0 or g_case = 9
            report "false arbitration loss in the winning controller"
            severity failure;
          assert v_losses <= f_expected_losses or g_case = 9
            report "false arbitration loss"
            severity failure;
          v_step := 0;
        else
          assert s_rsp_nack(v_index) = C_SCRIPT(v_step).rsp_nack and
                 s_rsp_data(v_index) = C_SCRIPT(v_step).rsp_data
            report "unexpected acknowledge or read data"
            severity failure;
          v_step := v_step + 1;
        end if;
      end loop;
      s_losses(v_index) <= v_losses;
      s_done(v_index)   <= s_iteration;
    end process proc_driver;

  end generate gen_controller;

  inst_target : entity work.lm_i2c_target
    generic map (
      g_clk_freq_hz => 25_000_000,
      g_i2c_freq_hz => 400_000
    )
    port map (
      clk_i       => s_target_clk,
      rst_n_i     => s_rst_n,
      enable_i    => '1',
      address_i   => "0010010",
      rx_ready_i  => s_rx_ready,
      rx_nack_i   => '0',
      tx_valid_i  => '1',
      tx_data_i   => s_tx_data,
      scl_i       => s_scl,
      sda_i       => s_sda,
      active_o    => open,
      read_o      => open,
      addressed_o => open,
      stop_o      => s_target_stop,
      rx_valid_o  => s_rx_valid,
      rx_data_o   => s_rx_data,
      tx_ready_o  => s_tx_ready,
      scl_low_o   => s_target_scl_low,
      sda_low_o   => s_target_sda_low
    );

  proc_target_rx : process
  begin
    wait until rising_edge(s_target_clk) and s_rx_valid = '1';
    if g_case = 8 then
      wait for 9 us;
      wait until rising_edge(s_target_clk);
    end if;
    s_rx_ready <= '1';
    wait until rising_edge(s_target_clk);
    s_rx_last  <= s_rx_data;
    s_rx_ready <= '0';
    wait until rising_edge(s_target_clk);
  end process proc_target_rx;

  proc_target_tx : process(s_target_clk)
  begin
    if rising_edge(s_target_clk) then
      if s_target_stop = '1' then
        s_tx_data <= x"3C";
      elsif s_tx_ready = '1' then
        s_tx_data <= x"C7";
      end if;
    end if;
  end process proc_target_tx;

  proc_decoder : process(s_iteration, s_scl, s_sda)
    constant C_HEX : string(1 to 16) := "0123456789ABCDEF";
    variable v_length : natural := 0;
    variable v_bits   : natural := 0;
    variable v_shift  : std_logic_vector(7 downto 0);
    variable v_fall   : time := 0 ns;
    variable v_rise   : time := 0 ns;
    variable v_sda    : time := 0 ns;
    variable v_stop   : time := 0 ns;
    variable v_active : boolean := false;

    procedure p_append (
      constant character_value : in character
    ) is
    begin
      assert v_length < s_log'length
        report "bus log overflow"
        severity failure;
      v_length := v_length + 1;
      s_log(v_length) <= character_value;
    end procedure p_append;
  begin
    if s_iteration'event then
      v_length := 0;
      s_log    <= (others => ' ');
    end if;

    if s_scl'event and s_scl = '0' and s_iteration > 0 then
      assert now - v_rise >= C_T_HIGH
        report "short SCL HIGH phase on the synchronized bus"
        severity failure;
      assert now - v_sda >= C_T_HIGH
        report "short START hold or SDA change during SCL HIGH"
        severity failure;
      v_fall := now;
    elsif s_scl'event and s_scl = '1' and s_iteration > 0 then
      assert now - v_fall >= C_T_LOW
        report "short SCL LOW phase on the synchronized bus"
        severity failure;
      assert now - v_sda >= C_T_SU_DAT
        report "short data setup"
        severity failure;
      v_rise := now;
      if v_active and v_bits < 8 then
        v_shift := v_shift(6 downto 0) & s_sda;
        v_bits  := v_bits + 1;
        if v_bits = 8 then
          p_append(C_HEX(to_integer(unsigned(v_shift(7 downto 4))) + 1));
          p_append(C_HEX(to_integer(unsigned(v_shift(3 downto 0))) + 1));
        end if;
      elsif v_active then
        if s_sda = '0' then
          p_append('a');
        else
          p_append('n');
        end if;
        v_bits := 0;
      end if;
    end if;

    if s_sda'event and s_scl = '1' and not s_scl'event and s_iteration > 0 then
      assert v_bits <= 1
        report "START or STOP inside a byte"
        severity failure;
      if s_sda = '0' then
        assert now - v_rise >= C_T_SU_STA or not v_active
          report "short repeated-START setup"
          severity failure;
        assert v_active or now - v_stop >= C_T_BUF or v_stop = 0 ns
          report "short bus-free time"
          severity failure;
        p_append('S');
        v_active := true;
      else
        assert now - v_rise >= C_T_SU_STO
          report "short STOP setup"
          severity failure;
        p_append('P');
        v_active := false;
        v_stop   := now;
      end if;
      v_bits := 0;
    end if;
    if s_sda'event then
      v_sda := now;
    end if;
  end process proc_decoder;

  -- Controller 1 may join the START of controller 0, but it must not generate
  -- its own START once SCL has fallen in that transfer.
  proc_late_start : process(s_iteration, s_scl, s_sda, s_sda_low(1))
    variable v_started : boolean := false;
    variable v_taken   : boolean := false;
  begin
    if s_iteration'event then
      -- The bus is idle whenever an iteration begins.
      v_started := false;
      v_taken   := false;
    end if;
    if s_sda_low(1)'event and s_sda_low(1) = '1' and not v_started then
      assert g_case /= 10 or not v_taken
        report "START generated inside another controller's transfer"
        severity failure;
      v_started := true;
    end if;
    if s_scl'event and s_scl = '0' then
      v_taken := true;
    elsif s_sda'event and s_sda = '1' and s_scl = '1' and not s_scl'event then
      v_taken := false;
    end if;
  end process proc_late_start;

  proc_main : process
    constant C_EXPECTED : string := f_expected_log;
    variable v_expected : string(C_EXPECTED'range);
  begin
    wait for 2 us;
    s_rst_n <= '1';
    for v_iteration in 1 to g_iterations loop
      if s_bus_busy /= "00" then
        wait until s_bus_busy = "00" for 100 us;
      end if;
      assert s_bus_busy = "00"
        report "bus was not released after the transfers"
        severity failure;
      -- Decouple the launch instant from the clock that released the bus.
      wait for 1 us + ((v_iteration * 37) mod 101) * 11 ns;
      s_iteration <= v_iteration;
      wait until s_done = (v_iteration, v_iteration) for 5 ms;
      assert s_done = (v_iteration, v_iteration)
        report "transfers did not complete in bounded time"
        severity failure;
      wait for 1 us;
      v_expected := C_EXPECTED;
      if g_case = 10 and s_losses(0) = 0 then
        -- Controller 1 was too late to contend and waited for the STOP.
        v_expected := "SA4nPS24a35aP";
      end if;
      assert s_log(C_EXPECTED'range) = v_expected and
             s_log(C_EXPECTED'length + 1) = ' '
        report "unexpected bus traffic: " & s_log
        severity failure;
      if g_case = 10 then
        assert s_losses(1) = 0
          report "unexpected arbitration result"
          severity failure;
      elsif g_case /= 9 then
        assert s_losses = (f_expected_losses, 0)
          report "unexpected arbitration result"
          severity failure;
      end if;
      case g_case is
        when 4 | 5 =>
          null;
        when 6 | 7 =>
          assert s_rx_last = x"12"
            report "target received incorrect data"
            severity failure;
        when others =>
          assert s_rx_last = x"35"
            report "target received incorrect data"
            severity failure;
      end case;
    end loop;
    report "lm_i2c multi-controller self-check passed" severity note;
    stop;
    wait;
  end process proc_main;

  proc_watchdog : process
  begin
    wait for 100 ms;
    assert false
      report "global multi-controller watchdog expired"
      severity failure;
  end process proc_watchdog;

end architecture a_tb;
