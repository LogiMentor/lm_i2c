--=============================================================================
-- Module Name : tb_lm_i2c_seq_timer
-- Library     : -
-- Project     : lm_i2c
-- Company     : LogiMentor Srl
-------------------------------------------------------------------------------
-- Description:
--  Measures integer clock cycles for DELAY at round and fractional kHz rates.
-------------------------------------------------------------------------------
-- Copyright 2026 LogiMentor Srl
-- SPDX-License-Identifier: Apache-2.0
--=============================================================================

library ieee;
use ieee.std_logic_1164.all;

use std.env.all;
use work.lm_i2c_seq_pkg.all;

entity tb_lm_i2c_seq_timer is
  generic (
    g_clock_hz : positive := 10_000_000;
    g_delay_ms : natural range 1 to 100 := 3
  );
end entity tb_lm_i2c_seq_timer;

architecture a_tb of tb_lm_i2c_seq_timer is
  constant C_PERIOD : time := 1 sec / g_clock_hz;
  constant C_PROGRAM : t_i2c_program := (
    f_instruction(opcode => op_delay, delay_ms => g_delay_ms),
    f_instruction(opcode => op_config_done),
    f_instruction(opcode => op_end_program)
  );
  -- Independent integer calculation with bounded test inputs.
  constant C_FLOOR_CYCLES : natural :=
    (g_clock_hz / 1000) * g_delay_ms + ((g_clock_hz mod 1000) * g_delay_ms) / 1000;
  constant C_REMAINDER : natural := ((g_clock_hz mod 1000) * g_delay_ms) mod 1000;

  signal clk_sys  : std_logic := '0';
  signal rst_n    : std_logic := '0';
  signal s_cfg    : std_logic;
  signal s_done   : std_logic;
  signal s_busy   : std_logic;
  signal s_delay  : std_logic;
  signal s_error  : std_logic;
  signal s_cmd    : std_logic;
begin
  clk_sys <= not clk_sys after C_PERIOD / 2;

  inst_dut : entity work.lm_i2c_sequencer
    generic map (g_clk_freq_hz => g_clock_hz, g_program => C_PROGRAM)
    port map (
      clk_i => clk_sys, rst_n_i => rst_n,
      cmd_valid_o => s_cmd, cmd_ready_i => '0',
      cmd_start_o => open, cmd_stop_o => open, cmd_stop_only_o => open,
      cmd_read_o => open, cmd_data_o => open, cmd_nack_o => open,
      rsp_valid_i => '0', rsp_ready_o => open, rsp_data_i => x"00",
      rsp_nack_i => '0', rsp_arb_lost_i => '0', rsp_cmd_error_i => '0',
      busy_o => s_busy, delay_wait_o => s_delay, cfg_done_o => s_cfg, done_o => s_done,
      error_o => s_error, error_code_o => open, error_cleanup_o => open,
      error_pc_o => open, error_expected_o => open, error_observed_o => open,
      result_valid_o => open, result_ready_i => '0', result_id_o => open,
      result_dev_o => open, result_reg_o => open, result_data_o => open
    );

  proc_test : process
    variable v_start : time;
    variable v_cycles, v_expected : natural;
  begin
    wait until falling_edge(clk_sys);
    rst_n <= '1';
    -- The second active edge dispatches DELAY and loads the countdown.
    wait until rising_edge(clk_sys);
    wait until rising_edge(clk_sys);
    v_start := now;
    wait until s_cfg = '1';
    v_cycles := (now - v_start) / (2 * (C_PERIOD / 2)) - 1;
    v_expected := C_FLOOR_CYCLES;
    if C_REMAINDER /= 0 then
      v_expected := v_expected + 1;
    end if;
    assert v_cycles = v_expected
      report "DELAY has wrong clock-cycle count" severity failure;
    wait until s_done = '1';
    assert s_cfg = '1' and s_busy = '0' and s_delay = '0' and s_error = '0' and s_cmd = '0' severity failure;
    report "MEASURE sequencer delay_ms=" & integer'image(g_delay_ms) &
           " clock_hz=" & integer'image(g_clock_hz) & " cycles=" & integer'image(v_cycles);
    report "lm_i2c_sequencer timer self-check passed";
    stop;
    wait;
  end process proc_test;
end architecture a_tb;
