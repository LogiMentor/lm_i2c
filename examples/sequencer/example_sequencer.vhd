--=============================================================================
-- Module Name : example_sequencer
-- Library     : -
-- Project     : lm_i2c
-- Company     : LogiMentor Srl
-------------------------------------------------------------------------------
-- Description:
--  Connects a concrete sequencer program to an exclusively used controller.
--  Connect pad levels and drive-low enables to open-drain I/O in the board top.
-------------------------------------------------------------------------------
-- Copyright 2026 LogiMentor Srl
-- SPDX-License-Identifier: Apache-2.0
--=============================================================================

library ieee;
use ieee.std_logic_1164.all;

use work.lm_i2c_seq_pkg.all;
use work.example_program_pkg.all;

entity example_sequencer is
  generic (
    g_clk_freq_hz : positive := 50_000_000;
    g_i2c_freq_hz : positive := 100_000
  );
  port (
    clk_i             : in std_logic;
    rst_n_i           : in std_logic;
    bus_assume_free_i : in std_logic;
    scl_i             : in std_logic;
    sda_i             : in std_logic;
    result_ready_i    : in std_logic;

    scl_low_o        : out std_logic;
    sda_low_o        : out std_logic;
    busy_o           : out std_logic;
    bus_busy_o       : out std_logic;
    delay_wait_o     : out std_logic;
    cfg_done_o       : out std_logic;
    done_o           : out std_logic;
    error_o          : out std_logic;
    error_code_o     : out t_i2c_seq_error;
    error_cleanup_o  : out t_i2c_seq_error;
    error_pc_o       : out t_i2c_pc;
    error_expected_o : out t_i2c_word;
    error_observed_o : out t_i2c_word;
    result_valid_o   : out std_logic;
    result_id_o      : out t_i2c_result_id;
    result_dev_o     : out std_logic_vector(6 downto 0);
    result_reg_o     : out t_i2c_word;
    result_data_o    : out t_i2c_word
  );
end entity example_sequencer;

architecture a_rtl of example_sequencer is
  signal s_cmd_valid     : std_logic;
  signal s_cmd_ready     : std_logic;
  signal s_cmd_start     : std_logic;
  signal s_cmd_stop      : std_logic;
  signal s_cmd_stop_only : std_logic;
  signal s_cmd_read      : std_logic;
  signal s_cmd_data      : std_logic_vector(7 downto 0);
  signal s_cmd_nack      : std_logic;
  signal s_rsp_valid     : std_logic;
  signal s_rsp_ready     : std_logic;
  signal s_rsp_data      : std_logic_vector(7 downto 0);
  signal s_rsp_nack      : std_logic;
  signal s_rsp_arb_lost  : std_logic;
  signal s_rsp_cmd_error : std_logic;
begin
  inst_sequencer : entity work.lm_i2c_sequencer
    generic map (
      g_clk_freq_hz => g_clk_freq_hz,
      g_program     => C_EXAMPLE_PROGRAM
    )
    port map (
      clk_i => clk_i, rst_n_i => rst_n_i,
      cmd_valid_o => s_cmd_valid, cmd_ready_i => s_cmd_ready,
      cmd_start_o => s_cmd_start, cmd_stop_o => s_cmd_stop,
      cmd_stop_only_o => s_cmd_stop_only, cmd_read_o => s_cmd_read,
      cmd_data_o => s_cmd_data, cmd_nack_o => s_cmd_nack,
      rsp_valid_i => s_rsp_valid, rsp_ready_o => s_rsp_ready,
      rsp_data_i => s_rsp_data, rsp_nack_i => s_rsp_nack,
      rsp_arb_lost_i => s_rsp_arb_lost, rsp_cmd_error_i => s_rsp_cmd_error,
      busy_o => busy_o, delay_wait_o => delay_wait_o, cfg_done_o => cfg_done_o, done_o => done_o,
      error_o => error_o, error_code_o => error_code_o,
      error_cleanup_o => error_cleanup_o, error_pc_o => error_pc_o,
      error_expected_o => error_expected_o, error_observed_o => error_observed_o,
      result_valid_o => result_valid_o, result_ready_i => result_ready_i,
      result_id_o => result_id_o, result_dev_o => result_dev_o,
      result_reg_o => result_reg_o, result_data_o => result_data_o
    );

  -- This controller is the only one on the bus. Set g_single_controller to
  -- false if any other controller can drive SCL or SDA, and meet the README
  -- minimum clock for a shared bus.
  inst_master : entity work.lm_i2c_master
    generic map (
      g_clk_freq_hz       => g_clk_freq_hz,
      g_i2c_freq_hz       => g_i2c_freq_hz,
      g_single_controller => true
    )
    port map (
      clk_i => clk_i, rst_n_i => rst_n_i, bus_assume_free_i => bus_assume_free_i,
      cmd_valid_i => s_cmd_valid, cmd_ready_o => s_cmd_ready,
      cmd_start_i => s_cmd_start, cmd_stop_i => s_cmd_stop,
      cmd_stop_only_i => s_cmd_stop_only, cmd_read_i => s_cmd_read,
      cmd_data_i => s_cmd_data, cmd_nack_i => s_cmd_nack,
      rsp_valid_o => s_rsp_valid, rsp_ready_i => s_rsp_ready,
      rsp_data_o => s_rsp_data, rsp_nack_o => s_rsp_nack,
      rsp_arb_lost_o => s_rsp_arb_lost, rsp_cmd_error_o => s_rsp_cmd_error,
      scl_i => scl_i, sda_i => sda_i, scl_low_o => scl_low_o, sda_low_o => sda_low_o,
      busy_o => open, bus_busy_o => bus_busy_o
    );
end architecture a_rtl;
