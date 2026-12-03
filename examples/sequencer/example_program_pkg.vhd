--=============================================================================
-- Module Name : example_program_pkg
-- Library     : -
-- Project     : lm_i2c
-- Company     : LogiMentor Srl
-------------------------------------------------------------------------------
-- Description:
--  Example static configuration and monitoring program for fictional devices.
-------------------------------------------------------------------------------
-- Copyright 2026 LogiMentor Srl
-- SPDX-License-Identifier: Apache-2.0
--=============================================================================

library ieee;
use ieee.std_logic_1164.all;

use work.lm_i2c_seq_pkg.all;

package example_program_pkg is
  constant C_EXAMPLE_PROGRAM : t_i2c_program := (
    f_instruction(opcode => op_delay, delay_ms => 100),
    f_instruction(opcode => op_write, device => 16#48#, reg_addr => x"0005",
                  data_width => width_16, value => x"1234"),
    f_instruction(opcode => op_verify, device => 16#48#, reg_addr => x"0005",
                  data_width => width_16, value => x"1234", mask => x"FFFF"),
    f_instruction(opcode => op_write, device => 16#48#, reg_addr => x"0006",
                  data_width => width_16, value => x"3456"),
    f_instruction(opcode => op_verify, device => 16#48#, reg_addr => x"0006",
                  data_width => width_16, value => x"3456", mask => x"FFFF"),
    f_instruction(opcode => op_wait_until, device => 16#68#, reg_addr => x"0010",
                  value => x"0001", mask => x"0001", poll_ms => 10, timeout_ms => 500),
    f_instruction(opcode => op_config_done),
    f_instruction(opcode => op_loop_begin),
    f_instruction(opcode => op_read, device => 16#48#, reg_addr => x"0003",
                  data_width => width_16, result_id => 0),
    f_instruction(opcode => op_read, device => 16#48#, reg_addr => x"0004",
                  data_width => width_16, result_id => 1),
    f_instruction(opcode => op_read, device => 16#48#, reg_addr => x"0005",
                  data_width => width_16, result_id => 2),
    f_instruction(opcode => op_loop_end, loop_ms => 1000)
  );
end package example_program_pkg;
