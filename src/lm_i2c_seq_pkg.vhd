--=============================================================================
-- Module Name : lm_i2c_seq_pkg
-- Library     : -
-- Project     : lm_i2c
-- Company     : LogiMentor Srl
-------------------------------------------------------------------------------
-- Description:
--  Static instruction and diagnostic types for the I2C sequencer.
-------------------------------------------------------------------------------
-- Copyright 2026 LogiMentor Srl
-- SPDX-License-Identifier: Apache-2.0
--=============================================================================

library ieee;
use ieee.std_logic_1164.all;

package lm_i2c_seq_pkg is

  type t_i2c_opcode is (
    op_write, op_read, op_verify, op_delay, op_wait_until,
    op_config_done, op_loop_begin, op_loop_end, op_end_program
  );
  type t_i2c_width is (width_8, width_16);
  type t_i2c_byte_order is (msb_first, lsb_first);

  subtype t_i2c_device is natural range 0 to 127;
  subtype t_i2c_word is std_logic_vector(15 downto 0);
  subtype t_i2c_ms is natural range 0 to 65_535;
  subtype t_i2c_result_id is natural range 0 to 255;
  subtype t_i2c_pc is natural range 0 to 255;

  type t_i2c_instruction is record
    opcode         : t_i2c_opcode;
    device         : t_i2c_device;
    reg_addr       : t_i2c_word;
    addr_width     : t_i2c_width;
    data_width     : t_i2c_width;
    addr_order     : t_i2c_byte_order;
    data_order     : t_i2c_byte_order;
    value          : t_i2c_word;
    mask           : t_i2c_word;
    delay_ms       : t_i2c_ms;
    poll_ms        : t_i2c_ms;
    timeout_ms     : t_i2c_ms;
    result_id      : t_i2c_result_id;
    loop_ms        : t_i2c_ms;
  end record;

  type t_i2c_program is array (natural range <>) of t_i2c_instruction;

  type t_i2c_seq_error is (
    err_none, err_address_nack, err_register_nack, err_data_nack,
    err_arb_lost, err_master_command, err_verify, err_poll_timeout
  );

  function f_instruction (
    opcode     : t_i2c_opcode;
    device     : t_i2c_device     := 0;
    reg_addr   : t_i2c_word       := x"0000";
    addr_width : t_i2c_width      := width_8;
    data_width : t_i2c_width      := width_8;
    addr_order : t_i2c_byte_order := msb_first;
    data_order : t_i2c_byte_order := msb_first;
    value      : t_i2c_word       := x"0000";
    mask       : t_i2c_word       := x"0000";
    delay_ms   : t_i2c_ms         := 0;
    poll_ms    : t_i2c_ms         := 0;
    timeout_ms : t_i2c_ms         := 0;
    result_id  : t_i2c_result_id  := 0;
    loop_ms    : t_i2c_ms         := 0
  ) return t_i2c_instruction;

end package lm_i2c_seq_pkg;

package body lm_i2c_seq_pkg is

  function f_instruction (
    opcode     : t_i2c_opcode;
    device     : t_i2c_device     := 0;
    reg_addr   : t_i2c_word       := x"0000";
    addr_width : t_i2c_width      := width_8;
    data_width : t_i2c_width      := width_8;
    addr_order : t_i2c_byte_order := msb_first;
    data_order : t_i2c_byte_order := msb_first;
    value      : t_i2c_word       := x"0000";
    mask       : t_i2c_word       := x"0000";
    delay_ms   : t_i2c_ms         := 0;
    poll_ms    : t_i2c_ms         := 0;
    timeout_ms : t_i2c_ms         := 0;
    result_id  : t_i2c_result_id  := 0;
    loop_ms    : t_i2c_ms         := 0
  ) return t_i2c_instruction is
  begin
    return (
      opcode => opcode, device => device, reg_addr => reg_addr,
      addr_width => addr_width, data_width => data_width,
      addr_order => addr_order, data_order => data_order,
      value => value, mask => mask, delay_ms => delay_ms,
      poll_ms => poll_ms, timeout_ms => timeout_ms,
      result_id => result_id, loop_ms => loop_ms
    );
  end function f_instruction;

end package body lm_i2c_seq_pkg;
