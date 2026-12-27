--=============================================================================
-- Module Name : lm_i2c_sequencer
-- Library     : -
-- Project     : lm_i2c
-- Company     : LogiMentor Srl
-------------------------------------------------------------------------------
-- Description:
--  Executes a static register program through lm_i2c_master byte commands.
--  The sequencer and its exclusively connected controller share clk_i and
--  the active-low synchronous reset rst_n_i.
-------------------------------------------------------------------------------
-- Copyright 2026 LogiMentor Srl
-- SPDX-License-Identifier: Apache-2.0
--=============================================================================

library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;

use work.lm_i2c_seq_pkg.all;

entity lm_i2c_sequencer is
  generic (
    g_clk_freq_hz : positive range 1 to 2_147_483_647;
    g_program     : t_i2c_program
  );
  port (
    clk_i   : in std_logic;
    rst_n_i : in std_logic;

    cmd_ready_i     : in std_logic;
    rsp_valid_i     : in std_logic;
    rsp_data_i      : in std_logic_vector(7 downto 0);
    rsp_nack_i      : in std_logic;
    rsp_arb_lost_i  : in std_logic;
    rsp_cmd_error_i : in std_logic;
    result_ready_i  : in std_logic;

    cmd_valid_o     : out std_logic;
    cmd_start_o     : out std_logic;
    cmd_stop_o      : out std_logic;
    cmd_stop_only_o : out std_logic;
    cmd_read_o      : out std_logic;
    cmd_data_o      : out std_logic_vector(7 downto 0);
    cmd_nack_o      : out std_logic;
    rsp_ready_o     : out std_logic;

    busy_o           : out std_logic;
    delay_wait_o     : out std_logic;
    cfg_done_o       : out std_logic;
    done_o           : out std_logic;
    error_o          : out std_logic;
    error_code_o     : out t_i2c_seq_error;
    error_cleanup_o  : out t_i2c_seq_error;
    error_pc_o       : out t_i2c_pc;
    error_expected_o : out t_i2c_word;
    error_observed_o : out t_i2c_word;

    result_valid_o : out std_logic;
    result_id_o    : out t_i2c_result_id;
    result_dev_o   : out std_logic_vector(6 downto 0);
    result_reg_o   : out t_i2c_word;
    result_data_o  : out t_i2c_word
  );
end entity lm_i2c_sequencer;

architecture a_rtl of lm_i2c_sequencer is

  function f_is_binary (value : t_i2c_word) return boolean is
  begin
    return not is_x(value) and value = to_x01(value);
  end function f_is_binary;

  function f_validate_program (program : t_i2c_program) return t_i2c_program is
    variable v_cfg_seen  : boolean := false;
    variable v_loop_open : boolean := false;
    variable v_terminal  : boolean := false;
    variable v_loop_pc   : natural := 0;
    variable v_instr     : t_i2c_instruction;
  begin
    if program'length = 0 then
      assert false report "sequencer program is empty" severity failure;
      -- Keep derived constants indexable if elaboration continues on failure.
      return (0 => f_instruction(opcode => op_end_program));
    end if;
    assert program'ascending and program'left = 0 and program'right <= t_i2c_pc'high
      report "sequencer program must have ascending indices starting at 0 and ending at most at 255"
      severity failure;

    for v_pc in program'range loop
      v_instr := program(v_pc);
      assert not v_terminal
        report "sequencer instruction after terminal opcode at PC " & integer'image(v_pc) severity failure;
      case v_instr.opcode is
        when op_write | op_read | op_verify | op_wait_until =>
          assert v_instr.device >= 16#08# and v_instr.device <= 16#77#
            report "sequencer requires an ordinary 7-bit device address at PC " & integer'image(v_pc)
            severity failure;
          assert f_is_binary(v_instr.reg_addr) and
                 (v_instr.addr_width = width_16 or v_instr.reg_addr(15 downto 8) = x"00")
            report "sequencer register address does not fit its width at PC " & integer'image(v_pc)
            severity failure;
          if v_instr.opcode /= op_read then
            assert f_is_binary(v_instr.value) and
                   (v_instr.data_width = width_16 or v_instr.value(15 downto 8) = x"00")
              report "sequencer value does not fit its width at PC " & integer'image(v_pc) severity failure;
          end if;
          if v_instr.opcode = op_verify or v_instr.opcode = op_wait_until then
            assert f_is_binary(v_instr.mask) and v_instr.mask /= x"0000" and
                   (v_instr.data_width = width_16 or v_instr.mask(15 downto 8) = x"00")
              report "sequencer mask must be nonzero and fit its width at PC " & integer'image(v_pc)
              severity failure;
          end if;
          if v_instr.opcode = op_wait_until then
            assert v_instr.poll_ms > 0 and v_instr.timeout_ms > 0
              report "sequencer poll interval and timeout must be positive at PC " & integer'image(v_pc)
              severity failure;
          end if;

        when op_delay =>
          assert not v_loop_open
            report "sequencer monitoring body requires register instructions at PC " & integer'image(v_pc)
            severity failure;

        when op_config_done =>
          assert not v_cfg_seen
            report "sequencer has more than one CONFIG_DONE" severity failure;
          v_cfg_seen := true;

        when op_loop_begin =>
          assert v_cfg_seen
            report "sequencer LOOP_BEGIN must follow CONFIG_DONE" severity failure;
          assert not v_loop_open
            report "sequencer nested LOOP_BEGIN" severity failure;
          v_loop_open := true;
          v_loop_pc := v_pc;

        when op_loop_end =>
          assert v_loop_open
            report "sequencer LOOP_END requires LOOP_BEGIN" severity failure;
          assert v_pc > v_loop_pc + 1
            report "sequencer monitoring body is empty" severity failure;
          assert v_instr.loop_ms > 0
            report "sequencer loop interval must be positive" severity failure;
          v_terminal := true;

        when op_end_program =>
          assert not v_loop_open
            report "sequencer periodic program must end with LOOP_END" severity failure;
          v_terminal := true;
      end case;
    end loop;

    assert v_cfg_seen
      report "sequencer program requires CONFIG_DONE" severity failure;
    assert v_terminal
      report "sequencer program must end with END_PROGRAM or LOOP_END" severity failure;
    return program;
  end function f_validate_program;

  constant C_PROGRAM : t_i2c_program := f_validate_program(g_program);

  -- Multiply in unsigned before dividing. 31 clock bits and 16 time bits
  -- leave space for the rounding addition even at positive'high.
  subtype t_wide_cycles is unsigned(46 downto 0);

  function f_cycles (clock_hz : positive; ms : t_i2c_ms) return t_wide_cycles is
    variable v_product : t_wide_cycles;
  begin
    v_product := to_unsigned(clock_hz, 31) * to_unsigned(ms, 16);
    -- Operands of equal width: Synplify Pro cannot evaluate a wide unsigned
    -- combined with an integer as a constant expression.
    v_product := v_product + to_unsigned(999, v_product'length);
    return v_product / to_unsigned(1000, v_product'length);
  end function f_cycles;

  function f_counter_bits (maximum : t_wide_cycles) return positive is
  begin
    for v_bit in maximum'range loop
      if maximum(v_bit) = '1' then
        return v_bit + 1;
      end if;
    end loop;
    return 1;
  end function f_counter_bits;

  constant C_TIMER_BITS : positive := f_counter_bits(f_cycles(g_clk_freq_hz, t_i2c_ms'high));
  subtype t_cycles is unsigned(C_TIMER_BITS - 1 downto 0);

  type t_instruction_timing is record
    delay_cycles    : t_cycles;
    poll_cycles     : t_cycles;
    timeout_cycles  : t_cycles;
  end record;
  type t_program_timing is array (natural range <>) of t_instruction_timing;

  function f_timing (
    program : t_i2c_program; clock_hz : positive; timer_bits : positive
  ) return t_program_timing is
    variable v_timing : t_program_timing(program'range);
  begin
    for v_pc in program'range loop
      v_timing(v_pc) := (
        delay_cycles   => resize(f_cycles(clock_hz, program(v_pc).delay_ms), timer_bits),
        poll_cycles    => resize(f_cycles(clock_hz, program(v_pc).poll_ms), timer_bits),
        timeout_cycles => resize(f_cycles(clock_hz, program(v_pc).timeout_ms), timer_bits)
      );
    end loop;
    return v_timing;
  end function f_timing;

  function f_loop_start (program : t_i2c_program) return t_i2c_pc is
  begin
    for v_pc in program'range loop
      if program(v_pc).opcode = op_loop_begin then
        return v_pc + 1;
      end if;
    end loop;
    return 0;
  end function f_loop_start;

  constant C_TIMING : t_program_timing := f_timing(C_PROGRAM, g_clk_freq_hz, C_TIMER_BITS);
  constant C_LOOP_START : t_i2c_pc := f_loop_start(C_PROGRAM);
  constant C_LOOP_CYCLES : t_cycles :=
    resize(f_cycles(g_clk_freq_hz, C_PROGRAM(C_PROGRAM'right).loop_ms), C_TIMER_BITS);

  subtype t_byte is std_logic_vector(7 downto 0);

  function f_high_byte (
    data_width : t_i2c_width; byte_order : t_i2c_byte_order; second_byte : boolean
  ) return boolean is
  begin
    return data_width = width_16 and ((byte_order = lsb_first) = second_byte);
  end function f_high_byte;

  function f_byte (value : t_i2c_word; high_byte : boolean) return t_byte is
  begin
    if high_byte then
      return value(15 downto 8);
    end if;
    return value(7 downto 0);
  end function f_byte;

  type t_state is (
    st_reset, st_execute, st_delay, st_command, st_response, st_read_complete,
    st_poll_delay, st_result, st_loop_delay, st_done, st_error
  );
  type t_byte_phase is (
    phase_device_write, phase_register, phase_data_write,
    phase_device_read, phase_data_read, phase_cleanup
  );

  signal s_state         : t_state;
  signal s_phase         : t_byte_phase;
  signal s_second_byte   : boolean;
  signal s_pc            : natural range 0 to C_PROGRAM'length - 1;
  signal s_instr         : t_i2c_instruction;
  signal s_timing        : t_instruction_timing;
  signal s_stop          : std_logic;
  signal s_read_data     : t_i2c_word;
  signal s_wait_cycles   : t_cycles;
  signal s_deadline      : t_cycles;
  signal s_loop_timer    : t_cycles;

begin

  s_instr <= C_PROGRAM(s_pc);
  s_timing <= C_TIMING(s_pc);

  busy_o <= '0' when s_state = st_reset or s_state = st_done or s_state = st_error else '1';
  delay_wait_o <= '1' when s_state = st_delay or s_state = st_poll_delay or s_state = st_loop_delay else '0';
  done_o <= '1' when s_state = st_done else '0';
  error_o <= '1' when s_state = st_error else '0';
  result_valid_o <= '1' when s_state = st_result else '0';
  cmd_valid_o <= '1' when s_state = st_command else '0';
  rsp_ready_o <= '1' when s_state = st_response else '0';

  result_id_o <= s_instr.result_id when s_state = st_result else 0;
  result_dev_o <= std_logic_vector(to_unsigned(s_instr.device, 7)) when s_state = st_result else (others => '0');
  result_reg_o <= s_instr.reg_addr when s_state = st_result else (others => '0');
  result_data_o <= s_read_data when s_state = st_result else (others => '0');

  cmd_start_o <= '1' when s_phase = phase_device_write or s_phase = phase_device_read else '0';
  cmd_stop_only_o <= '1' when s_phase = phase_cleanup else '0';
  cmd_read_o <= '1' when s_phase = phase_data_read else '0';
  s_stop <= '1' when (s_phase = phase_data_write or s_phase = phase_data_read) and
                     (s_instr.data_width = width_8 or s_second_byte) else '0';
  cmd_stop_o <= s_stop;
  cmd_nack_o <= '1' when s_phase = phase_data_read and s_stop = '1' else '0';

  proc_command_data : process (s_phase, s_instr, s_second_byte)
    variable v_device : std_logic_vector(6 downto 0);
  begin
    v_device := std_logic_vector(to_unsigned(s_instr.device, 7));
    case s_phase is
      when phase_device_write => cmd_data_o <= v_device & '0';
      when phase_device_read  => cmd_data_o <= v_device & '1';
      when phase_register =>
        cmd_data_o <= f_byte(s_instr.reg_addr, f_high_byte(s_instr.addr_width, s_instr.addr_order, s_second_byte));
      when phase_data_write =>
        cmd_data_o <= f_byte(s_instr.value, f_high_byte(s_instr.data_width, s_instr.data_order, s_second_byte));
      when phase_data_read | phase_cleanup => cmd_data_o <= (others => '0');
    end case;
  end process proc_command_data;

  proc_sequencer : process (clk_i)
    variable v_read_data : t_i2c_word;
    variable v_bus_error : t_i2c_seq_error;

    procedure p_fail (code : t_i2c_seq_error) is
    begin
      error_code_o <= code;
      error_pc_o   <= s_pc;
      s_state      <= st_error;
    end procedure p_fail;

    procedure p_compare_fail (code : t_i2c_seq_error; observed : t_i2c_word) is
    begin
      p_fail(code);
      error_expected_o <= s_instr.value;
      error_observed_o <= observed;
    end procedure p_compare_fail;

    procedure p_next_instruction is
    begin
      s_pc    <= s_pc + 1;
      s_state <= st_execute;
    end procedure p_next_instruction;

    procedure p_schedule_poll_retry is
    begin
      -- A counter of one expires on this edge. Check the deadline first
      -- even on the first comparison edge after a complete response.
      if s_deadline <= 1 then
        p_compare_fail(err_poll_timeout, s_read_data);
      elsif s_wait_cycles <= 1 then
        s_phase       <= phase_device_write;
        s_second_byte <= false;
        s_state       <= st_command;
      else
        s_state <= st_poll_delay;
      end if;
    end procedure p_schedule_poll_retry;

  begin
    if rising_edge(clk_i) then
      if rst_n_i = '0' then
        s_state          <= st_reset;
        s_phase          <= phase_device_write;
        s_second_byte    <= false;
        s_pc             <= 0;
        s_read_data      <= (others => '0');
        s_wait_cycles    <= (others => '0');
        s_deadline       <= (others => '0');
        s_loop_timer     <= (others => '0');
        cfg_done_o       <= '0';
        error_code_o     <= err_none;
        error_cleanup_o  <= err_none;
        error_pc_o       <= 0;
        error_expected_o <= (others => '0');
        error_observed_o <= (others => '0');
      else
        if s_wait_cycles /= 0 then
          s_wait_cycles <= s_wait_cycles - 1;
        end if;
        if s_deadline /= 0 then
          s_deadline <= s_deadline - 1;
        end if;
        if s_loop_timer /= 0 then
          s_loop_timer <= s_loop_timer - 1;
        end if;

        case s_state is
          when st_reset =>
            s_state <= st_execute;

          when st_execute =>
            case s_instr.opcode is
              when op_write | op_read | op_verify | op_wait_until =>
                s_phase       <= phase_device_write;
                s_second_byte <= false;
                s_read_data   <= (others => '0');
                if s_instr.opcode = op_wait_until then
                  s_deadline <= s_timing.timeout_cycles;
                end if;
                s_state <= st_command;

              when op_delay =>
                if s_timing.delay_cycles = 0 then
                  p_next_instruction;
                else
                  s_wait_cycles <= s_timing.delay_cycles;
                  s_state       <= st_delay;
                end if;

              when op_config_done =>
                cfg_done_o <= '1';
                p_next_instruction;

              when op_loop_begin =>
                s_loop_timer <= C_LOOP_CYCLES;
                p_next_instruction;

              when op_loop_end =>
                if s_loop_timer <= 1 then
                  s_loop_timer <= C_LOOP_CYCLES;
                  s_pc         <= C_LOOP_START;
                else
                  s_state <= st_loop_delay;
                end if;

              when op_end_program =>
                s_state <= st_done;
            end case;

          when st_delay =>
            if s_wait_cycles <= 1 then
              p_next_instruction;
            end if;

          when st_command =>
            if cmd_ready_i = '1' then
              s_state <= st_response;
            end if;

          when st_response =>
            if rsp_valid_i = '1' then
              v_bus_error := err_none;
              if rsp_arb_lost_i = '1' then
                v_bus_error := err_arb_lost;
              elsif rsp_cmd_error_i = '1' then
                v_bus_error := err_master_command;
              end if;

              if s_phase = phase_cleanup then
                error_cleanup_o <= v_bus_error;
                s_state <= st_error;
              elsif v_bus_error /= err_none then
                p_fail(v_bus_error);
              elsif rsp_nack_i = '1' and s_phase /= phase_data_read then
                case s_phase is
                  when phase_device_write | phase_device_read => p_fail(err_address_nack);
                  when phase_register => p_fail(err_register_nack);
                  when others => p_fail(err_data_nack);
                end case;
                if s_stop = '0' then
                  -- A completed NACK without STOP retains controller ownership.
                  s_phase <= phase_cleanup;
                  s_state <= st_command;
                end if;
              else
                s_state <= st_command;
                case s_phase is
                  when phase_device_write =>
                    s_phase <= phase_register;

                  when phase_register =>
                    if s_instr.addr_width = width_16 and not s_second_byte then
                      s_second_byte <= true;
                    else
                      s_second_byte <= false;
                      if s_instr.opcode = op_write then
                        s_phase <= phase_data_write;
                      else
                        s_phase <= phase_device_read;
                      end if;
                    end if;

                  when phase_data_write =>
                    if s_stop = '1' then
                      p_next_instruction;
                    else
                      s_second_byte <= true;
                    end if;

                  when phase_device_read =>
                    s_phase <= phase_data_read;

                  when phase_data_read =>
                    v_read_data := s_read_data;
                    if f_high_byte(s_instr.data_width, s_instr.data_order, s_second_byte) then
                      v_read_data(15 downto 8) := rsp_data_i;
                    else
                      v_read_data(7 downto 0) := rsp_data_i;
                    end if;
                    s_read_data <= v_read_data;
                    if s_stop = '1' then
                      if s_instr.opcode = op_wait_until and s_deadline <= 1 then
                        p_compare_fail(err_poll_timeout, v_read_data);
                      else
                        s_wait_cycles <= s_timing.poll_cycles;
                        s_state       <= st_read_complete;
                      end if;
                    else
                      s_second_byte <= true;
                    end if;

                  when phase_cleanup =>
                    null;
                end case;
              end if;
            end if;

          when st_read_complete =>
            if s_instr.opcode = op_read then
              s_state <= st_result;
            elsif (s_read_data and s_instr.mask) = (s_instr.value and s_instr.mask) then
              s_deadline <= (others => '0');
              p_next_instruction;
            elsif s_instr.opcode = op_verify then
              p_compare_fail(err_verify, s_read_data);
            else
              p_schedule_poll_retry;
            end if;

          when st_poll_delay =>
            p_schedule_poll_retry;

          when st_result =>
            if result_ready_i = '1' then
              p_next_instruction;
            end if;

          when st_loop_delay =>
            if s_loop_timer <= 1 then
              s_loop_timer <= C_LOOP_CYCLES;
              s_pc         <= C_LOOP_START;
              s_state      <= st_execute;
            end if;

          when st_done | st_error =>
            null;
        end case;
      end if;
    end if;
  end process proc_sequencer;

end architecture a_rtl;
