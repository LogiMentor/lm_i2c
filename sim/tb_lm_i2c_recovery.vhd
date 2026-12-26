--=============================================================================
-- Module Name : tb_lm_i2c_recovery
-- Library     : -
-- Project     : lm_i2c
-- Company     : LogiMentor Srl
-------------------------------------------------------------------------------
-- Description:
--  Behavior after a bus disturbance with one controller, one real target, and
--  bus_assume_free_i high. g_sequencer selects who issues the commands: the
--  testbench or a real lm_i2c_sequencer. Every transfer writes to register 0x35
--  of target 0x12, and the last one writes 0x5A. Each scenario is repeated at
--  C_PHASES alignments between the system clock and the disturbance.
--
--  With g_single_controller, cases 1, 2, and 7 must free the bus without a
--  controller reset. The other cases have the same outcome for both values.
--
--  g_case selects the scenario:
--   0 : arbitration loss, SDA released while SCL is HIGH
--   1 : arbitration loss, SDA released while SCL is LOW
--   2 : same disturbance as 1 on an idle bus, before a command
--   3 : arbitration loss with the target holding SDA LOW, target reset
--   4 : same as 3, external SCL pulses and STOP during controller reset
--   5 : another device holds SDA LOW during the controller's STOP
--   6 : same as 1 with bus_assume_free_i low, external STOP
--   7 : SCL LOW pulse while the controller prepares its STOP
-------------------------------------------------------------------------------
-- Copyright 2026 LogiMentor Srl
-- SPDX-License-Identifier: Apache-2.0
--=============================================================================

library ieee;
use ieee.std_logic_1164.all;

library std;
use std.env.all;

use work.lm_i2c_seq_pkg.all;

entity tb_lm_i2c_recovery is
  generic (
    g_case              : natural  := 0;
    g_sequencer         : boolean  := false;
    g_single_controller : boolean  := false;
    g_clk_freq_hz       : positive := 10_000_000;
    g_i2c_freq_hz       : positive := 400_000
  );
end entity tb_lm_i2c_recovery;

architecture a_tb of tb_lm_i2c_recovery is

  constant C_PHASES     : positive := 10;
  constant C_CLK_PERIOD : time := 2 * ((1 sec / g_clk_freq_hz + 2 fs) / 2);
  -- Standard-mode minima are legal for the external agent in both modes.
  constant C_T_LOW      : time := 4.7 us;
  constant C_T_HIGH     : time := 4.0 us;
  constant C_T_BUF      : time := 4.7 us;
  -- Bus-free qualification: tBUF plus synchronizer and FSM latency.
  constant C_FREE_LIMIT : time := C_T_BUF + 8 * C_CLK_PERIOD;
  -- Far longer than tBUF and than the complete transfer.
  constant C_BLOCKED    : time := 500 us;
  -- Shortens the initial delay to 1000 cycles. No other sequencer time is used.
  constant C_SEQ_HZ     : positive := 1_000_000;

  -- Case 7 disturbs the end of a transfer. The single-controller variant needs
  -- a following one to prove that the sequencer continues by itself.
  function f_program return t_i2c_program is
    constant C_ONE_WRITE : t_i2c_program := (
      f_instruction(opcode => op_delay, delay_ms => 1),
      f_instruction(opcode => op_config_done),
      f_instruction(opcode => op_write, device => 16#12#, reg_addr => x"0035",
                    value => x"005A"),
      f_instruction(opcode => op_end_program)
    );
    constant C_TWO_WRITES : t_i2c_program := (
      f_instruction(opcode => op_delay, delay_ms => 1),
      f_instruction(opcode => op_config_done),
      f_instruction(opcode => op_write, device => 16#12#, reg_addr => x"0035",
                    value => x"00A5"),
      f_instruction(opcode => op_write, device => 16#12#, reg_addr => x"0035",
                    value => x"005A"),
      f_instruction(opcode => op_end_program)
    );
  begin
    if g_case = 7 and g_single_controller then
      return C_TWO_WRITES;
    end if;
    return C_ONE_WRITE;
  end function f_program;

  constant C_PROGRAM : t_i2c_program := f_program;

  signal s_clk          : std_logic := '0';
  signal s_target_clk   : std_logic := '0';
  signal s_rst_n        : std_logic := '0';
  signal s_target_rst_n : std_logic := '0';
  signal s_assume_free  : std_logic := '1';

  signal s_cmd_valid     : std_logic;
  signal s_cmd_start     : std_logic;
  signal s_cmd_stop      : std_logic;
  signal s_cmd_stop_only : std_logic;
  signal s_cmd_read      : std_logic;
  signal s_cmd_data      : std_logic_vector(7 downto 0);
  signal s_cmd_nack      : std_logic;
  signal s_rsp_ready     : std_logic;
  signal s_cmd_ready     : std_logic;
  signal s_rsp_valid     : std_logic;
  signal s_rsp_data      : std_logic_vector(7 downto 0);
  signal s_rsp_nack      : std_logic;
  signal s_rsp_arb_lost  : std_logic;
  signal s_rsp_cmd_error : std_logic;
  signal s_busy          : std_logic;
  signal s_bus_busy      : std_logic;

  signal s_tb_valid     : std_logic := '0';
  signal s_tb_start     : std_logic := '0';
  signal s_tb_stop      : std_logic := '0';
  signal s_tb_stop_only : std_logic := '0';
  signal s_tb_data      : std_logic_vector(7 downto 0) := (others => '0');
  signal s_tb_ready     : std_logic := '0';

  signal s_seq_busy       : std_logic := '0';
  signal s_seq_done       : std_logic := '0';
  signal s_seq_error      : std_logic := '0';
  signal s_seq_error_code : t_i2c_seq_error := err_none;

  signal s_scl_low        : std_logic;
  signal s_sda_low        : std_logic;
  signal s_target_scl_low : std_logic;
  signal s_target_sda_low : std_logic;
  signal s_ext_scl_low    : std_logic := '0';
  signal s_ext_sda_low    : std_logic := '0';
  signal s_glitch         : std_logic := '0';
  signal s_scl            : std_logic;
  signal s_sda            : std_logic;
  signal s_target_scl     : std_logic;

  signal s_rx_valid : std_logic;
  signal s_rx_data  : std_logic_vector(7 downto 0);
  signal s_rx_last  : std_logic_vector(7 downto 0) := (others => '0');
  signal s_starts   : natural := 0;
  signal s_stops    : natural := 0;

begin

  s_clk        <= not s_clk after C_CLK_PERIOD / 2;
  s_target_clk <= not s_target_clk after 10.1 ns;

  s_scl <= '0' when s_scl_low = '1' or s_target_scl_low = '1' or
                    s_ext_scl_low = '1' else '1';
  s_sda <= '0' when s_sda_low = '1' or s_target_sda_low = '1' or
                    s_ext_sda_low = '1' else '1';
  -- A short pulse near the target that the controller does not see.
  s_target_scl <= s_scl and not s_glitch;

  inst_master : entity work.lm_i2c_master
    generic map (
      g_clk_freq_hz       => g_clk_freq_hz,
      g_i2c_freq_hz       => g_i2c_freq_hz,
      g_single_controller => g_single_controller
    )
    port map (
      clk_i             => s_clk,
      rst_n_i           => s_rst_n,
      bus_assume_free_i => s_assume_free,
      cmd_valid_i       => s_cmd_valid,
      cmd_start_i       => s_cmd_start,
      cmd_stop_i        => s_cmd_stop,
      cmd_stop_only_i   => s_cmd_stop_only,
      cmd_read_i        => s_cmd_read,
      cmd_data_i        => s_cmd_data,
      cmd_nack_i        => s_cmd_nack,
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
      scl_low_o         => s_scl_low,
      sda_low_o         => s_sda_low
    );

  gen_commands : if not g_sequencer generate
    s_cmd_valid     <= s_tb_valid;
    s_cmd_start     <= s_tb_start;
    s_cmd_stop      <= s_tb_stop;
    s_cmd_stop_only <= s_tb_stop_only;
    s_cmd_read      <= '0';
    s_cmd_data      <= s_tb_data;
    s_cmd_nack      <= '1';
    s_rsp_ready     <= s_tb_ready;
  end generate gen_commands;

  gen_sequencer : if g_sequencer generate
    inst_sequencer : entity work.lm_i2c_sequencer
      generic map (
        g_clk_freq_hz => C_SEQ_HZ,
        g_program     => C_PROGRAM
      )
      port map (
        clk_i            => s_clk,
        rst_n_i          => s_rst_n,
        cmd_ready_i      => s_cmd_ready,
        rsp_valid_i      => s_rsp_valid,
        rsp_data_i       => s_rsp_data,
        rsp_nack_i       => s_rsp_nack,
        rsp_arb_lost_i   => s_rsp_arb_lost,
        rsp_cmd_error_i  => s_rsp_cmd_error,
        result_ready_i   => '1',
        cmd_valid_o      => s_cmd_valid,
        cmd_start_o      => s_cmd_start,
        cmd_stop_o       => s_cmd_stop,
        cmd_stop_only_o  => s_cmd_stop_only,
        cmd_read_o       => s_cmd_read,
        cmd_data_o       => s_cmd_data,
        cmd_nack_o       => s_cmd_nack,
        rsp_ready_o      => s_rsp_ready,
        busy_o           => s_seq_busy,
        delay_wait_o     => open,
        cfg_done_o       => open,
        done_o           => s_seq_done,
        error_o          => s_seq_error,
        error_code_o     => s_seq_error_code,
        error_cleanup_o  => open,
        error_pc_o       => open,
        error_expected_o => open,
        error_observed_o => open,
        result_valid_o   => open,
        result_id_o      => open,
        result_dev_o     => open,
        result_reg_o     => open,
        result_data_o    => open
      );
  end generate gen_sequencer;

  inst_target : entity work.lm_i2c_target
    generic map (
      g_clk_freq_hz => 49_504_950,
      g_i2c_freq_hz => 400_000
    )
    port map (
      clk_i       => s_target_clk,
      rst_n_i     => s_target_rst_n,
      enable_i    => '1',
      address_i   => "0010010",
      rx_ready_i  => '1',
      rx_nack_i   => '0',
      tx_valid_i  => '1',
      tx_data_i   => x"3C",
      scl_i       => s_target_scl,
      sda_i       => s_sda,
      active_o    => open,
      read_o      => open,
      addressed_o => open,
      stop_o      => open,
      rx_valid_o  => s_rx_valid,
      rx_data_o   => s_rx_data,
      tx_ready_o  => open,
      scl_low_o   => s_target_scl_low,
      sda_low_o   => s_target_sda_low
    );

  proc_target_rx : process(s_target_clk)
  begin
    if rising_edge(s_target_clk) and s_rx_valid = '1' then
      s_rx_last <= s_rx_data;
    end if;
  end process proc_target_rx;

  proc_bus_events : process(s_scl, s_sda)
  begin
    if s_sda'event and s_scl = '1' and not s_scl'event then
      if s_sda = '0' then
        s_starts <= s_starts + 1;
      else
        s_stops <= s_stops + 1;
      end if;
    end if;
  end process proc_bus_events;

  proc_stimulus : process

    procedure p_launch (
      constant start_cmd : in std_logic;
      constant stop_cmd  : in std_logic;
      constant data      : in std_logic_vector(7 downto 0);
      constant stop_only : in std_logic := '0'
    ) is
    begin
      s_tb_start     <= start_cmd;
      s_tb_stop      <= stop_cmd;
      s_tb_stop_only <= stop_only;
      s_tb_data      <= data;
      s_tb_valid     <= '1';
      wait until rising_edge(s_clk) and s_cmd_ready = '1';
      s_tb_valid <= '0';
    end procedure p_launch;

    procedure p_response (
      constant arb : in std_logic
    ) is
    begin
      if s_rsp_valid /= '1' then
        wait until s_rsp_valid = '1' for 1 ms;
      end if;
      assert s_rsp_valid = '1'
        report "bounded response wait expired"
        severity failure;
      assert s_rsp_arb_lost = arb and s_rsp_cmd_error = '0' and
             s_rsp_nack = '0'
        report "unexpected response status"
        severity failure;
      s_tb_ready <= '1';
      wait until rising_edge(s_clk) and s_rsp_valid = '1';
      s_tb_ready <= '0';
      wait until rising_edge(s_clk);
    end procedure p_response;

    -- Request the transfer. The sequencer has already done so after reset.
    procedure p_request is
    begin
      if not g_sequencer then
        p_launch('1', '0', x"24");
      end if;
    end procedure p_request;

    procedure p_reset_controller is
    begin
      s_rst_n <= '0';
      for v_cycle in 1 to 4 loop
        wait until rising_edge(s_clk);
      end loop;
      s_rst_n <= '1';
      wait until rising_edge(s_clk);
    end procedure p_reset_controller;

    -- Complete the requested transfer, including its physical STOP.
    procedure p_expect_transfer is
      variable v_stops : natural;
    begin
      v_stops := s_stops;
      if g_sequencer then
        if s_seq_done /= '1' then
          wait until s_seq_done = '1' for 3 ms;
        end if;
        assert s_seq_done = '1' and s_seq_error = '0'
          report "sequencer did not complete the program"
          severity failure;
      else
        p_response('0');
        p_launch('0', '0', x"35");
        p_response('0');
        p_launch('0', '1', x"5A");
        p_response('0');
      end if;
      wait for C_FREE_LIMIT;
      assert s_rx_last = x"5A" and s_stops = v_stops + 1 and s_bus_busy = '0'
        report "recovery transfer was not correct on the bus"
        severity failure;
    end procedure p_expect_transfer;

    procedure p_expect_loss is
    begin
      if g_sequencer then
        if s_seq_error /= '1' then
          wait until s_seq_error = '1' for 3 ms;
        end if;
        assert s_seq_error = '1' and s_seq_error_code = err_arb_lost and
               s_seq_busy = '0' and s_seq_done = '0'
          report "sequencer did not report arbitration loss"
          severity failure;
      else
        p_response('1');
      end if;
    end procedure p_expect_loss;

    -- The sequencer stays in its terminal error. Otherwise, or for a request
    -- that is still pending, the command waits without any status change.
    procedure p_expect_blocked (
      constant pending : in boolean
    ) is
      variable v_starts : natural;
    begin
      v_starts := s_starts;
      wait for C_BLOCKED;
      assert s_starts = v_starts and s_scl_low = '0' and s_sda_low = '0' and
             s_bus_busy = '1'
        report "controller used a bus that did not carry a STOP"
        severity failure;
      if pending then
        assert s_busy = '1' and s_cmd_ready = '0' and s_rsp_valid = '0'
          report "waiting command changed its status"
          severity failure;
        assert not g_sequencer or
               (s_seq_busy = '1' and s_seq_error = '0' and s_seq_done = '0')
          report "sequencer did not stay busy with a waiting command"
          severity failure;
      else
        assert s_seq_error = '1' and s_seq_busy = '0'
          report "sequencer left its terminal error without reset"
          severity failure;
      end if;
    end procedure p_expect_blocked;

    -- SDA falls first. The release order decides whether a STOP is visible.
    procedure p_disturb (
      constant release_scl_high : in boolean
    ) is
    begin
      s_ext_sda_low <= '1';
      wait for 5 * C_CLK_PERIOD;
      if release_scl_high then
        s_ext_sda_low <= '0';
      else
        s_ext_scl_low <= '1';
        wait for 5 * C_CLK_PERIOD;
        s_ext_sda_low <= '0';
        wait for 5 * C_CLK_PERIOD;
        s_ext_scl_low <= '0';
      end if;
    end procedure p_disturb;

    procedure p_wait_rises (
      constant count : in positive
    ) is
    begin
      wait until falling_edge(s_scl);
      for v_rise in 1 to count loop
        wait until rising_edge(s_scl);
      end loop;
    end procedure p_wait_rises;

    procedure p_wait_falls (
      constant count : in positive
    ) is
    begin
      for v_fall in 1 to count loop
        wait until falling_edge(s_scl);
      end loop;
    end procedure p_wait_falls;

    -- One extra SCL pulse in the register byte makes the target acknowledge
    -- one bit early, against the final logic one of 0x35.
    procedure p_hang_target is
    begin
      p_request;
      if not g_sequencer then
        p_response('0');
        p_launch('0', '0', x"35");
        for v_rise in 1 to 3 loop
          wait until rising_edge(s_scl);
        end loop;
      else
        p_wait_rises(12);
      end if;
      wait for 200 ns;
      s_glitch <= '1';
      wait for 100 ns;
      s_glitch <= '0';
      p_expect_loss;
      wait for 10 us;
      assert s_target_sda_low = '1' and s_scl = '1'
        report "target does not hold SDA LOW with SCL released"
        severity failure;
    end procedure p_hang_target;

    -- Run the transfer up to the LOW phase that prepares its STOP.
    procedure p_run_to_stop is
    begin
      if g_sequencer then
        p_wait_falls(28);
      else
        p_request;
        p_response('0');
        p_launch('0', '1', x"35");
        p_wait_falls(9);
      end if;
    end procedure p_run_to_stop;

    -- The response reports success although no STOP is on the bus.
    procedure p_expect_success is
    begin
      if g_sequencer then
        if s_seq_done /= '1' then
          wait until s_seq_done = '1' for 1 ms;
        end if;
        assert s_seq_done = '1' and s_seq_error = '0'
          report "sequencer did not report completion"
          severity failure;
      else
        p_response('0');
      end if;
    end procedure p_expect_success;

    procedure p_external_stop is
    begin
      s_ext_scl_low <= '1';
      wait for 1 us;
      s_ext_sda_low <= '1';
      wait for C_T_LOW;
      s_ext_scl_low <= '0';
      wait for C_T_HIGH;
      s_ext_sda_low <= '0';
      wait for C_CLK_PERIOD;
    end procedure p_external_stop;

    variable v_stops : natural;
    variable v_phase_time : time;

  begin
    for v_phase in 0 to C_PHASES - 1 loop
      v_phase_time := v_phase * (C_CLK_PERIOD / C_PHASES);
      s_target_rst_n <= '0';
      s_assume_free  <= '1';
      p_reset_controller;
      s_target_rst_n <= '1';
      wait for 2 * C_FREE_LIMIT;
      assert s_bus_busy = '0'
        report "consent did not qualify an idle bus"
        severity failure;

      case g_case is

        when 0 =>
          p_request;
          p_wait_rises(3);
          wait for v_phase_time;
          p_disturb(true);
          p_expect_loss;
          wait for C_FREE_LIMIT;
          -- The release looks like a STOP, so the bus qualifies free.
          assert s_bus_busy = '0'
            report "SDA release with SCL HIGH did not free the bus"
            severity failure;
          if g_sequencer then
            wait for C_BLOCKED;
            assert s_seq_error = '1' and s_bus_busy = '0'
              report "sequencer left its terminal error without reset"
              severity failure;
            p_reset_controller;
          end if;
          p_request;
          p_expect_transfer;

        when 1 | 6 =>
          if g_case = 6 then
            s_assume_free <= '0';
          end if;
          p_request;
          p_wait_rises(3);
          wait for v_phase_time;
          p_disturb(false);
          p_expect_loss;
          if g_single_controller and g_case = 1 then
            wait for C_FREE_LIMIT + 1 us;
            assert s_bus_busy = '0' and s_cmd_ready = '1'
              report "single controller did not free the bus without reset"
              severity failure;
            -- The sequencer error is terminal although the bus is usable.
            if g_sequencer then
              wait for C_BLOCKED;
              assert s_seq_error = '1' and s_bus_busy = '0'
                report "sequencer left its terminal error without reset"
                severity failure;
              p_reset_controller;
            end if;
          else
            p_request;
            p_expect_blocked(not g_sequencer);
            p_reset_controller;
          end if;
          p_request;
          if g_case = 6 then
            p_expect_blocked(true);
            p_external_stop;
          end if;
          p_expect_transfer;

        when 2 =>
          wait for v_phase_time;
          p_disturb(false);
          p_request;
          if not g_single_controller then
            p_expect_blocked(true);
            p_reset_controller;
            p_request;
          end if;
          p_expect_transfer;

        when 3 =>
          wait for v_phase_time;
          p_hang_target;
          p_request;
          p_expect_blocked(not g_sequencer);
          p_reset_controller;
          p_request;
          p_expect_blocked(true);
          -- The target releases SDA with SCL HIGH, which is a visible STOP.
          v_stops := s_stops;
          s_target_rst_n <= '0';
          wait for 1 us;
          s_target_rst_n <= '1';
          assert s_stops = v_stops + 1
            report "target reset did not release SDA"
            severity failure;
          p_expect_transfer;

        when 4 =>
          wait for v_phase_time;
          p_hang_target;
          s_rst_n <= '0';
          wait for 1 us;
          for v_pulse in 1 to 9 loop
            exit when s_sda = '1';
            s_ext_scl_low <= '1';
            wait for C_T_LOW;
            s_ext_scl_low <= '0';
            wait for C_T_HIGH;
          end loop;
          assert s_sda = '1'
            report "target did not release SDA within nine SCL pulses"
            severity failure;
          p_external_stop;
          wait for C_T_BUF;
          p_reset_controller;
          p_request;
          p_expect_transfer;

        when 5 =>
          -- Hold SDA LOW from the LOW phase that prepares the STOP.
          v_stops := s_stops;
          p_run_to_stop;
          wait for 400 ns + v_phase_time;
          s_ext_sda_low <= '1';
          p_expect_success;
          p_request;
          wait for C_BLOCKED;
          assert s_stops = v_stops and s_bus_busy = '1' and
                 s_scl_low = '0' and s_sda_low = '0'
            report "missing STOP was not visible on bus_busy_o"
            severity failure;
          s_ext_sda_low <= '0';
          wait for C_CLK_PERIOD;
          if g_sequencer then
            wait for C_FREE_LIMIT;
            assert s_stops = v_stops + 1 and s_bus_busy = '0'
              report "released SDA did not free the bus"
              severity failure;
          else
            p_expect_transfer;
            -- The same applies to STOP-only.
            p_launch('1', '0', x"24");
            p_response('0');
            v_stops := s_stops;
            s_ext_sda_low <= '1';
            p_launch('0', '0', x"00", '1');
            p_response('0');
            wait for C_BLOCKED;
            assert s_stops = v_stops and s_bus_busy = '1'
              report "missing STOP was not visible after STOP-only"
              severity failure;
            s_ext_sda_low <= '0';
          end if;

        when 7 =>
          -- SCL is LOW when the controller releases SDA.
          v_stops := s_stops;
          p_run_to_stop;
          wait until rising_edge(s_scl);
          wait for 200 ns + v_phase_time;
          s_ext_scl_low <= '1';
          if g_single_controller then
            if g_sequencer then
              wait for 5 us;
            else
              p_expect_success;
            end if;
            wait for 1 us;
            assert s_stops = v_stops and s_sda = '1'
              report "disturbance did not suppress the STOP"
              severity failure;
            s_ext_scl_low <= '0';
            p_request;
          else
            p_expect_success;
            wait for 1 us;
            s_ext_scl_low <= '0';
            p_request;
            wait for C_BLOCKED;
            assert s_stops = v_stops and s_bus_busy = '1' and
                   s_scl = '1' and s_sda = '1'
              report "controller used a bus that did not carry a STOP"
              severity failure;
            p_reset_controller;
            p_request;
          end if;
          p_expect_transfer;

        when others =>
          assert false
            report "unsupported recovery case"
            severity failure;
      end case;

      wait for 2 * C_FREE_LIMIT;
    end loop;

    report "lm_i2c recovery self-check passed" severity note;
    stop;
    wait;
  end process proc_stimulus;

  proc_watchdog : process
  begin
    wait for 150 ms;
    assert false
      report "global recovery watchdog expired"
      severity failure;
  end process proc_watchdog;

end architecture a_tb;
