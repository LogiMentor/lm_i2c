--=============================================================================
-- Module Name : tb_lm_i2c_master_robust
-- Library     : -
-- Project     : lm_i2c
-- Company     : LogiMentor Srl
-------------------------------------------------------------------------------
-- Description:
--  Directed robustness regression for one lm_i2c_master against a behavioral
--  bus agent. Each scenario is repeated at C_PHASES alignments between the
--  system clock and the external bus events. The bus checks observe only the
--  resolved SCL and SDA levels.
--
--  g_case selects the scenario:
--   0 : START request during another controller's long logic-one HIGH phase
--   1 : START request after arbitration loss, before the winner's STOP
--   2 : reset released onto a LOW bus that then rises without a STOP
--   3 : isolated SCL LOW pulses on an idle bus
--   4 : SDA rise shortly before SCL rise is not a STOP
--   5 : STOP with the minimum setup time is recognized
--   6 : STOP-only after NACK with delayed SDA fall and SCL rise
--   7 : HIGH phases ended early while SDA changes right after the SCL fall
--   8 : SCL falls during the repeated-START setup interval
--   9 : SDA already LOW at the repeated-START SCL rise is arbitration loss
--  10 : SDA pulse during the repeated-START setup interval
--  11 : the same pulse with its width swept from 100 ns to 1.6 us
--  12 : SDA held LOW for a long time from the repeated-START setup interval
--
--  Cases 0 and 1 have another controller, so they do not apply with
--  g_single_controller.
-------------------------------------------------------------------------------
-- Copyright 2026 LogiMentor Srl
-- SPDX-License-Identifier: Apache-2.0
--=============================================================================

library ieee;
use ieee.std_logic_1164.all;

library std;
use std.env.all;

entity tb_lm_i2c_master_robust is
  generic (
    g_case              : natural  := 0;
    g_clk_freq_hz       : positive := 50_000_000;
    g_i2c_freq_hz       : positive := 400_000;
    g_single_controller : boolean  := false;
    g_sda_fall_ns       : natural  := 0;
    g_scl_rise_ns       : natural  := 0;
    g_data_setup_ns     : positive := 100
  );
end entity tb_lm_i2c_master_robust;

architecture a_tb of tb_lm_i2c_master_robust is

  function f_mode_time (
    standard_time : time;
    fast_time     : time
  ) return time is
  begin
    if g_i2c_freq_hz <= 100_000 then
      return standard_time;
    else
      return fast_time;
    end if;
  end function f_mode_time;

  constant C_PHASES     : positive := 10;
  constant C_SDA_PULSE  : time     := 150 ns;
  constant C_CLK_PERIOD : time := 2 * ((1 sec / g_clk_freq_hz + 2 fs) / 2);
  constant C_T_LOW      : time := f_mode_time(4.7 us, 1.3 us);
  constant C_T_HIGH     : time := f_mode_time(4.0 us, 0.6 us);
  constant C_T_BUF      : time := f_mode_time(4.7 us, 1.3 us);
  constant C_T_SU_STA   : time := f_mode_time(4.7 us, 0.6 us);
  constant C_T_HD_STA   : time := f_mode_time(4.0 us, 0.6 us);
  constant C_T_SU_STO   : time := f_mode_time(4.0 us, 0.6 us);
  constant C_SDA_FALL   : time := g_sda_fall_ns * 1 ns;
  constant C_SCL_RISE   : time := g_scl_rise_ns * 1 ns;
  -- Bus-free qualification: tBUF plus synchronizer and FSM latency.
  constant C_FREE_LIMIT : time := C_T_BUF + 8 * C_CLK_PERIOD;

  signal s_clk             : std_logic := '0';
  signal s_rst_n           : std_logic := '0';
  signal s_bus_assume_free : std_logic := '0';
  signal s_cmd_valid       : std_logic := '0';
  signal s_cmd_start       : std_logic := '0';
  signal s_cmd_stop        : std_logic := '0';
  signal s_cmd_stop_only   : std_logic := '0';
  signal s_cmd_read        : std_logic := '0';
  signal s_cmd_data        : std_logic_vector(7 downto 0) := (others => '0');
  signal s_cmd_ready       : std_logic;
  signal s_rsp_ready       : std_logic := '0';
  signal s_rsp_valid       : std_logic;
  signal s_rsp_data        : std_logic_vector(7 downto 0);
  signal s_rsp_nack        : std_logic;
  signal s_rsp_arb_lost    : std_logic;
  signal s_rsp_cmd_error   : std_logic;
  signal s_busy            : std_logic;
  signal s_bus_busy        : std_logic;

  signal s_dut_scl_low : std_logic;
  signal s_dut_sda_low : std_logic;
  signal s_dut_scl_pad : std_logic := '0';
  signal s_dut_sda_pad : std_logic := '0';
  signal s_ext_scl_low : std_logic := '0';
  signal s_ext_sda_low : std_logic := '0';
  signal s_scl         : std_logic;
  signal s_sda         : std_logic;

  signal s_starts   : natural := 0;
  signal s_stops    : natural := 0;
  signal s_scl_rise : time := 0 ns;

begin

  s_clk <= not s_clk after C_CLK_PERIOD / 2;

  s_dut_scl_pad <= '1' when s_dut_scl_low = '1' else '0' after C_SCL_RISE;
  s_dut_sda_pad <= '1' after C_SDA_FALL when s_dut_sda_low = '1' else '0';
  s_scl <= '0' when s_dut_scl_pad = '1' or s_ext_scl_low = '1' else '1';
  s_sda <= '0' when s_dut_sda_pad = '1' or s_ext_sda_low = '1' else '1';

  inst_dut : entity work.lm_i2c_master
    generic map (
      g_clk_freq_hz       => g_clk_freq_hz,
      g_i2c_freq_hz       => g_i2c_freq_hz,
      g_single_controller => g_single_controller
    )
    port map (
      clk_i             => s_clk,
      rst_n_i           => s_rst_n,
      bus_assume_free_i => s_bus_assume_free,
      cmd_valid_i       => s_cmd_valid,
      cmd_start_i       => s_cmd_start,
      cmd_stop_i        => s_cmd_stop,
      cmd_stop_only_i   => s_cmd_stop_only,
      cmd_read_i        => s_cmd_read,
      cmd_data_i        => s_cmd_data,
      cmd_nack_i        => '1',
      rsp_ready_i       => s_rsp_ready,
      scl_i             => s_scl,
      sda_i             => s_sda,
      cmd_ready_o       => s_cmd_ready,
      rsp_valid_o       => s_rsp_valid,
      rsp_data_o        => s_rsp_data,
      rsp_nack_o        => s_rsp_nack,
      rsp_arb_lost_o    => s_rsp_arb_lost,
      rsp_cmd_error_o   => s_rsp_cmd_error,
      busy_o            => s_busy,
      bus_busy_o        => s_bus_busy,
      scl_low_o         => s_dut_scl_low,
      sda_low_o         => s_dut_sda_low
    );

  proc_bus_events : process(s_scl, s_sda)
  begin
    if s_scl'event and s_scl = '1' then
      s_scl_rise <= now;
    end if;
    if s_sda'event and s_scl = '1' and not s_scl'event then
      if s_sda = '0' then
        s_starts <= s_starts + 1;
      else
        s_stops <= s_stops + 1;
      end if;
    end if;
  end process proc_bus_events;

  proc_stimulus : process

    procedure p_reset (
      constant assume_free : in std_logic;
      constant phase       : in natural
    ) is
    begin
      s_rst_n           <= '0';
      s_bus_assume_free <= assume_free;
      for v_cycle in 1 to 4 loop
        wait until rising_edge(s_clk);
      end loop;
      s_rst_n <= '1';
      wait until rising_edge(s_clk);
      wait for phase * (C_CLK_PERIOD / C_PHASES);
    end procedure p_reset;

    procedure p_launch (
      constant start_cmd : in std_logic;
      constant stop_cmd  : in std_logic;
      constant read_cmd  : in std_logic;
      constant data      : in std_logic_vector(7 downto 0);
      constant stop_only : in std_logic := '0'
    ) is
    begin
      s_cmd_start     <= start_cmd;
      s_cmd_stop      <= stop_cmd;
      s_cmd_stop_only <= stop_only;
      s_cmd_read      <= read_cmd;
      s_cmd_data      <= data;
      s_cmd_valid     <= '1';
      wait until rising_edge(s_clk) and s_cmd_ready = '1';
      s_cmd_valid <= '0';
    end procedure p_launch;

    procedure p_response (
      constant data : in std_logic_vector(7 downto 0);
      constant nack : in std_logic;
      constant arb  : in std_logic
    ) is
    begin
      if s_rsp_valid /= '1' then
        wait until s_rsp_valid = '1' for 1 ms;
      end if;
      assert s_rsp_valid = '1'
        report "bounded response wait expired"
        severity failure;
      assert s_rsp_arb_lost = arb
        report "unexpected response arbitration status"
        severity failure;
      assert s_rsp_cmd_error = '0' and s_rsp_nack = nack and
             s_rsp_data = data
        report "unexpected response contents"
        severity failure;
      s_rsp_ready <= '1';
      wait until rising_edge(s_clk) and s_rsp_valid = '1';
      s_rsp_ready <= '0';
      wait until rising_edge(s_clk);
    end procedure p_response;

    -- The bus must qualify free and carry the pending START in bounded time.
    procedure p_expect_start (
      constant starts_before : in natural
    ) is
    begin
      if s_starts = starts_before then
        wait until s_starts /= starts_before for C_FREE_LIMIT;
      end if;
      assert s_starts = starts_before + 1
        report "controller did not issue START on a released bus"
        severity failure;
    end procedure p_expect_start;

    procedure p_expect_passive (
      constant duration : in time
    ) is
    begin
      if s_dut_sda_low = '0' and s_dut_scl_low = '0' then
        wait until s_dut_sda_low = '1' or s_dut_scl_low = '1' for duration;
      end if;
      assert s_dut_sda_low = '0' and s_dut_scl_low = '0'
        report "controller drove the bus before another controller's STOP"
        severity failure;
    end procedure p_expect_passive;

    procedure p_ext_bit (
      constant value     : in std_logic;
      constant high_time : in time
    ) is
    begin
      s_ext_scl_low <= '1';
      wait for 300 ns;
      s_ext_sda_low <= not value;
      wait for C_T_LOW - 300 ns;
      s_ext_scl_low <= '0';
      wait for high_time;
    end procedure p_ext_bit;

    procedure p_ext_stop is
    begin
      p_ext_bit('0', C_T_SU_STO);
      s_ext_sda_low <= '0';
    end procedure p_ext_stop;

    -- Follow the controller's clock for the given number of LOW phases.
    procedure p_skip_falls (
      constant falls : in natural
    ) is
    begin
      for v_fall in 1 to falls loop
        wait until falling_edge(s_scl);
      end loop;
    end procedure p_skip_falls;

    -- Observe one controller bit, end its HIGH phase after the mode minimum,
    -- and move SDA to the opposite level immediately after the SCL fall.
    procedure p_early_slot (
      constant drive : in std_logic;
      constant seen  : in std_logic
    ) is
    begin
      wait for 400 ns;
      s_ext_sda_low <= not drive;
      wait for C_T_LOW;
      s_ext_scl_low <= '0';
      if s_scl /= '1' then
        wait until s_scl = '1';
      end if;
      wait for 1 ns;
      assert s_sda = seen
        report "unexpected bit on the bus"
        severity failure;
      wait for C_T_HIGH - 1 ns;
      s_ext_scl_low <= '1';
      wait for 1 ns;
      s_ext_sda_low <= s_sda;
    end procedure p_early_slot;

    -- Pull SDA LOW inside the repeated-START setup interval that follows the
    -- next SCL rise. The offset moves the fall relative to the clock.
    procedure p_pull_in_setup (
      constant phase : in natural
    ) is
    begin
      wait until rising_edge(s_scl);
      wait for 2 * C_CLK_PERIOD + C_CLK_PERIOD / 20 + 300 ps +
        phase * (C_CLK_PERIOD / C_PHASES);
      s_ext_sda_low <= '1';
    end procedure p_pull_in_setup;

    -- SDA has just risen with SCL HIGH. The controller must report the loss,
    -- stay off the bus, and see it free after tBUF.
    procedure p_expect_loss (
      constant starts_before : in natural;
      constant stops_before  : in natural
    ) is
      variable v_rise : time;
    begin
      v_rise := now;
      if s_rsp_valid /= '1' then
        wait until s_rsp_valid = '1' for 6 * C_CLK_PERIOD;
      end if;
      assert s_rsp_valid = '1' and s_rsp_arb_lost = '1'
        report "SDA rise with SCL HIGH was not reported as arbitration loss"
        severity failure;
      p_response(x"00", '0', '1');
      if s_dut_sda_low = '0' and s_dut_scl_low = '0' then
        wait until s_dut_sda_low = '1' or s_dut_scl_low = '1'
          for C_T_BUF - (now - v_rise);
      end if;
      assert s_dut_sda_low = '0' and s_dut_scl_low = '0' and s_bus_busy = '1'
        report "controller did not stay off the bus for tBUF"
        severity failure;
      wait until s_dut_sda_low = '1' or s_dut_scl_low = '1'
        for 8 * C_CLK_PERIOD;
      assert s_dut_sda_low = '0' and s_dut_scl_low = '0' and
             s_scl = '1' and s_sda = '1' and s_bus_busy = '0'
        report "bus did not become free after tBUF"
        severity failure;
      -- Only the external pulse created a START and a STOP.
      assert s_starts = starts_before + 1 and s_stops = stops_before + 1
        report "controller generated START or STOP around an SDA pulse"
        severity failure;
    end procedure p_expect_loss;

    variable v_starts : natural;
    variable v_stops  : natural;
    variable v_time   : time;
    variable v_byte   : std_logic_vector(7 downto 0);

  begin
    for v_phase in 0 to C_PHASES - 1 loop
      case g_case is

        when 0 =>
          p_reset('1', v_phase);
          -- Let the consent qualify the idle bus, then take it externally.
          wait for C_FREE_LIMIT;
          assert s_bus_busy = '0'
            report "consent did not qualify an idle bus"
            severity failure;
          s_ext_sda_low <= '1';
          wait for C_T_HD_STA;
          s_ext_scl_low <= '1';
          wait for 300 ns;
          s_ext_sda_low <= '0';
          wait for C_T_LOW - 300 ns;
          s_ext_scl_low <= '0';
          p_launch('1', '1', '0', x"A0");
          p_expect_passive(3 * C_T_BUF);
          p_ext_bit('0', C_T_HIGH);
          p_ext_bit('1', 3 * C_T_BUF);
          v_starts := s_starts;
          p_ext_stop;
          p_expect_passive(C_T_BUF);
          p_expect_start(v_starts);
          p_response(x"00", '1', '0');

        when 1 =>
          p_reset('1', v_phase);
          p_launch('1', '0', '0', x"A0");
          wait until falling_edge(s_scl);
          wait for 300 ns;
          s_ext_sda_low <= '1';
          p_response(x"00", '0', '1');
          p_launch('1', '1', '0', x"A0");
          p_ext_bit('1', 3 * C_T_BUF);
          p_expect_passive(C_CLK_PERIOD);
          assert s_starts = 1 + 3 * v_phase
            report "controller issued START before the winner's STOP"
            severity failure;
          v_starts := s_starts;
          p_ext_stop;
          p_expect_passive(C_T_BUF);
          p_expect_start(v_starts);
          p_response(x"00", '1', '0');
          -- Keep three STARTs per iteration for the literal count above.
          p_launch('1', '1', '0', x"A0");
          p_response(x"00", '1', '0');

        when 2 =>
          -- Both lines LOW at release, SCL rising last.
          s_ext_scl_low <= '1';
          s_ext_sda_low <= '1';
          p_reset('1', v_phase);
          wait for 2 * C_T_LOW;
          s_ext_sda_low <= '0';
          wait for 1 us;
          v_starts := s_starts;
          p_launch('1', '1', '0', x"A0");
          s_ext_scl_low <= '0';
          p_expect_start(v_starts);
          p_response(x"00", '1', '0');
          -- Only SDA LOW at release. The first sample is not a START.
          wait for C_FREE_LIMIT;
          s_rst_n       <= '0';
          s_ext_sda_low <= '1';
          p_reset('1', v_phase);
          wait for 2 * C_T_LOW;
          s_ext_scl_low <= '1';
          wait for 1 us;
          s_ext_sda_low <= '0';
          wait for 1 us;
          v_starts := s_starts;
          p_launch('1', '1', '0', x"A0");
          s_ext_scl_low <= '0';
          p_expect_start(v_starts);
          p_response(x"00", '1', '0');

        when 3 =>
          p_reset('1', v_phase);
          wait for C_FREE_LIMIT;
          s_ext_scl_low <= '1';
          wait for 4 * C_CLK_PERIOD;
          v_starts := s_starts;
          p_launch('1', '1', '0', x"A0");
          s_ext_scl_low <= '0';
          p_expect_start(v_starts);
          p_response(x"00", '1', '0');
          -- A pulse inside tBUF after this controller's own STOP.
          v_starts := s_starts;
          p_launch('1', '1', '0', x"A0");
          s_ext_scl_low <= '1';
          wait for 4 * C_CLK_PERIOD;
          s_ext_scl_low <= '0';
          p_expect_start(v_starts);
          p_response(x"00", '1', '0');

        when 4 =>
          s_ext_scl_low <= '1';
          s_ext_sda_low <= '1';
          p_reset('0', v_phase);
          wait for C_T_LOW;
          s_ext_sda_low <= '0';
          wait for g_data_setup_ns * 1 ns;
          s_ext_scl_low <= '0';
          wait for 3 * C_FREE_LIMIT;
          assert s_bus_busy = '1'
            report "data change before SCL rise was mistaken for STOP"
            severity failure;
          p_ext_stop;
          wait for C_FREE_LIMIT;
          assert s_bus_busy = '0'
            report "real STOP was not recognized"
            severity failure;

        when 5 =>
          s_ext_scl_low <= '1';
          s_ext_sda_low <= '1';
          p_reset('0', v_phase);
          wait for C_T_LOW;
          s_ext_scl_low <= '0';
          wait for C_T_SU_STO;
          s_ext_sda_low <= '0';
          wait for C_T_BUF;
          assert s_bus_busy = '1'
            report "bus was qualified before tBUF"
            severity failure;
          wait for 8 * C_CLK_PERIOD;
          assert s_bus_busy = '0'
            report "minimum-setup STOP was not recognized"
            severity failure;

        when 6 =>
          p_reset('1', v_phase);
          v_starts := s_starts;
          v_stops  := s_stops;
          p_launch('1', '0', '0', x"A0");
          p_response(x"00", '1', '0');
          p_launch('0', '0', '0', x"00", '1');
          p_response(x"00", '0', '0');
          wait for C_FREE_LIMIT;
          assert s_starts = v_starts + 1
            report "STOP-only command created an extra START"
            severity failure;
          assert s_stops = v_stops + 1 and s_bus_busy = '0'
            report "STOP-only command did not create exactly one STOP"
            severity failure;

        when 7 =>
          p_reset('1', v_phase);
          p_launch('1', '0', '0', x"A5");
          wait until falling_edge(s_scl);
          s_ext_scl_low <= '1';
          v_byte := x"A5";
          for v_bit in 7 downto 0 loop
            p_early_slot('1', v_byte(v_bit));
          end loop;
          p_early_slot('0', '0');
          p_response(x"00", '0', '0');
          p_launch('0', '1', '1', x"00");
          v_byte := x"5A";
          for v_bit in 7 downto 0 loop
            p_early_slot(v_byte(v_bit), v_byte(v_bit));
          end loop;
          p_early_slot('1', '1');
          wait for 400 ns;
          s_ext_sda_low <= '0';
          s_ext_scl_low <= '0';
          p_response(x"5A", '0', '0');
          wait for C_FREE_LIMIT;

        when 8 =>
          p_reset('1', v_phase);
          p_launch('1', '0', '0', x"A0");
          p_response(x"00", '1', '0');
          v_starts := s_starts;
          p_launch('1', '1', '0', x"A0");
          wait until rising_edge(s_scl);
          -- Late enough that an ignored fall would shorten tSU;STA.
          wait for C_T_SU_STA - 100 ns;
          s_ext_scl_low <= '1';
          wait for 4 * C_CLK_PERIOD;
          s_ext_scl_low <= '0';
          v_time := now;
          wait until s_starts /= v_starts for 1 ms;
          assert s_starts = v_starts + 1 and
                 now - s_scl_rise >= C_T_SU_STA
            report "repeated START violated tSU;STA after an SCL fall"
            severity failure;
          assert s_scl_rise - v_time >= C_T_LOW - 4 * C_CLK_PERIOD
            report "repeated START did not restart its own LOW interval"
            severity failure;
          p_response(x"00", '1', '0');

        when 9 =>
          p_reset('1', v_phase);
          p_launch('1', '0', '0', x"A0");
          p_response(x"00", '1', '0');
          v_starts := s_starts;
          p_launch('1', '1', '0', x"A0");
          s_ext_sda_low <= '1';
          p_response(x"00", '0', '1');
          assert s_starts = v_starts and s_dut_scl_low = '0' and
                 s_dut_sda_low = '0'
            report "controller kept driving after repeated-START loss"
            severity failure;
          p_ext_stop;

        when 10 =>
          p_reset('1', v_phase);
          p_launch('1', '0', '0', x"A0");
          p_response(x"00", '1', '0');
          v_starts := s_starts;
          v_stops  := s_stops;
          p_launch('1', '1', '0', x"A0");
          wait until rising_edge(s_scl);
          -- Keep the pulse clear of both ends of the sampled setup interval.
          wait for 4 * C_CLK_PERIOD + v_phase *
            ((C_T_SU_STA - C_SDA_PULSE - 7 * C_CLK_PERIOD) / C_PHASES);
          s_ext_sda_low <= '1';
          p_expect_passive(C_SDA_PULSE);
          s_ext_sda_low <= '0';
          v_time := now;
          p_response(x"00", '0', '1');
          p_launch('1', '1', '0', x"A0");
          p_expect_passive(C_T_BUF - (now - v_time));
          -- Only the pulse itself created a START and a STOP on the bus.
          assert s_starts = v_starts + 1 and s_stops = v_stops + 1
            report "controller answered an SDA pulse with START"
            severity failure;
          p_expect_start(v_starts + 1);
          p_response(x"00", '1', '0');

        when 11 =>
          for v_step in 0 to 300 loop
            p_reset('1', 0);
            p_launch('1', '0', '0', x"A0");
            p_response(x"00", '1', '0');
            v_starts := s_starts;
            v_stops  := s_stops;
            p_launch('1', '1', '0', x"A0");
            p_pull_in_setup(v_step mod C_PHASES);
            wait for 100 ns + v_step * 5 ns;
            assert s_scl = '1'
              report "controller pulled SCL LOW while SDA was held LOW"
              severity failure;
            s_ext_sda_low <= '0';
            p_expect_loss(v_starts, v_stops);
          end loop;
          -- The sweep already covers the clock phases.
          exit;

        when 12 =>
          p_reset('1', v_phase);
          p_launch('1', '0', '0', x"A0");
          p_response(x"00", '1', '0');
          v_starts := s_starts;
          v_stops  := s_stops;
          p_launch('1', '1', '0', x"A0");
          p_pull_in_setup(v_phase);
          p_expect_passive(100 * C_T_BUF);
          assert s_scl = '1' and s_busy = '1' and s_bus_busy = '1' and
                 s_cmd_ready = '0' and s_rsp_valid = '0'
            report "command did not wait while SDA was held LOW"
            severity failure;
          s_ext_sda_low <= '0';
          p_expect_loss(v_starts, v_stops);
          p_launch('1', '1', '0', x"A0");
          p_expect_start(v_starts + 1);
          p_response(x"00", '1', '0');

        when others =>
          assert false
            report "unsupported robustness case"
            severity failure;
      end case;

      wait for 2 * C_FREE_LIMIT;
    end loop;

    report "lm_i2c_master robustness self-check passed" severity note;
    stop;
    wait;
  end process proc_stimulus;

  proc_watchdog : process
  begin
    wait for 50 ms;
    assert false
      report "global robustness watchdog expired"
      severity failure;
  end process proc_watchdog;

end architecture a_tb;
