--=============================================================================
-- Module Name : tb_lm_i2c_seq_invalid
-- Library     : -
-- Project     : lm_i2c
-- Company     : LogiMentor Srl
-------------------------------------------------------------------------------
-- Description:
--  Elaborates malformed sequencer programs to exercise static validation.
-------------------------------------------------------------------------------
-- Copyright 2026 LogiMentor Srl
-- SPDX-License-Identifier: Apache-2.0
--=============================================================================

library ieee;
use ieee.std_logic_1164.all;

use work.lm_i2c_seq_pkg.all;

entity tb_lm_i2c_seq_invalid is
  generic (g_case : natural range 0 to 26 := 26);
end entity tb_lm_i2c_seq_invalid;

architecture a_tb of tb_lm_i2c_seq_invalid is
  constant C_CFG   : t_i2c_instruction := f_instruction(opcode => op_config_done);
  constant C_END   : t_i2c_instruction := f_instruction(opcode => op_end_program);
  constant C_LOOP  : t_i2c_instruction := f_instruction(opcode => op_loop_begin);
  constant C_CLOSE : t_i2c_instruction := f_instruction(opcode => op_loop_end, loop_ms => 1);
  constant C_DELAY : t_i2c_instruction := f_instruction(opcode => op_delay);
  constant C_READ  : t_i2c_instruction := f_instruction(opcode => op_read, device => 16#48#);

  function f_program (test_case : natural) return t_i2c_program is
    constant C_EMPTY : t_i2c_program(1 to 0) := (others => C_END);
    constant C_SHIFT : t_i2c_program(1 to 2) := (C_CFG, C_END);
    constant C_DOWN  : t_i2c_program(1 downto 0) := (C_CFG, C_END);
    constant C_LONG  : t_i2c_program(0 to 256) := (0 => C_CFG, 256 => C_END, others => C_DELAY);
  begin
    case test_case is
      when 0 => return C_EMPTY;
      when 1 => return C_SHIFT;
      when 2 => return C_DOWN;
      when 3 => return C_LONG;
      when 4 => return (f_instruction(opcode => op_read, device => 16#07#), C_CFG, C_END);
      when 5 => return (f_instruction(opcode => op_read, device => 16#78#), C_CFG, C_END);
      when 6 => return (f_instruction(opcode => op_read, device => 16#48#, reg_addr => x"0100"), C_CFG, C_END);
      when 7 => return (f_instruction(opcode => op_write, device => 16#48#, value => x"0100"), C_CFG, C_END);
      when 8 =>
        return (f_instruction(opcode => op_verify, device => 16#48#, value => x"0100", mask => x"00FF"),
                C_CFG, C_END);
      when 9 => return (f_instruction(opcode => op_verify, device => 16#48#), C_CFG, C_END);
      when 10 => return (f_instruction(opcode => op_verify, device => 16#48#, mask => x"0100"), C_CFG, C_END);
      when 11 =>
        return (f_instruction(opcode => op_wait_until, device => 16#48#, mask => x"0001", timeout_ms => 1),
                C_CFG, C_END);
      when 12 =>
        return (f_instruction(opcode => op_wait_until, device => 16#48#, mask => x"0001", poll_ms => 1),
                C_CFG, C_END);
      when 13 => return (C_CFG, C_CLOSE);
      when 14 => return (C_CFG, C_LOOP, C_LOOP, C_READ, C_CLOSE);
      when 15 => return (C_CFG, C_END, C_READ);
      when 16 => return (C_CFG, C_LOOP, C_READ, C_CLOSE, C_END);
      when 17 => return (0 => C_END);
      when 18 => return (C_CFG, C_CFG, C_END);
      when 19 => return (C_LOOP, C_READ, C_CLOSE);
      when 20 => return (C_CFG, C_READ);
      when 21 => return (C_CFG, C_LOOP, C_READ, C_END);
      when 22 => return (C_CFG, C_LOOP, C_READ, f_instruction(opcode => op_loop_end));
      when 23 => return (C_CFG, C_LOOP, C_CLOSE);
      when 24 => return (C_CFG, C_LOOP, C_DELAY, C_CLOSE);
      when 25 =>
        return (f_instruction(opcode => op_write, device => 16#48#, value => "000000000000000H"), C_CFG, C_END);
      when others => return (C_CFG, C_END);
    end case;
  end function f_program;
begin
  inst_dut : entity work.lm_i2c_sequencer
    generic map (g_clk_freq_hz => 50_000_000, g_program => f_program(g_case))
    port map (
      clk_i => '0', rst_n_i => '0',
      cmd_valid_o => open, cmd_ready_i => '0',
      cmd_start_o => open, cmd_stop_o => open, cmd_stop_only_o => open,
      cmd_read_o => open, cmd_data_o => open, cmd_nack_o => open,
      rsp_valid_i => '0', rsp_ready_o => open, rsp_data_i => x"00",
      rsp_nack_i => '0', rsp_arb_lost_i => '0', rsp_cmd_error_i => '0',
      busy_o => open, delay_wait_o => open, cfg_done_o => open, done_o => open,
      error_o => open, error_code_o => open, error_cleanup_o => open,
      error_pc_o => open, error_expected_o => open, error_observed_o => open,
      result_valid_o => open, result_ready_i => '0', result_id_o => open,
      result_dev_o => open, result_reg_o => open, result_data_o => open
    );
end architecture a_tb;
