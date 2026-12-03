--=============================================================================
-- Module Name : tb_lm_i2c_sequencer
-- Library     : -
-- Project     : lm_i2c
-- Company     : LogiMentor Srl
-------------------------------------------------------------------------------
-- Description:
--  Scripted, independent byte-command scoreboard with flow control, response
--  fault injection, polling and periodic timing checks, and reset coverage.
-------------------------------------------------------------------------------
-- Copyright 2026 LogiMentor Srl
-- SPDX-License-Identifier: Apache-2.0
--=============================================================================

library ieee;
use ieee.std_logic_1164.all;

use std.env.all;
use work.lm_i2c_seq_pkg.all;

entity tb_lm_i2c_sequencer is
  generic (g_case : natural := 0);
end entity tb_lm_i2c_sequencer;

architecture a_tb of tb_lm_i2c_sequencer is
  function f_clock_hz (test_case : natural) return positive is
  begin
    if test_case >= 31 and test_case <= 38 then
      return 1_000;
    end if;
    return 100_000;
  end function f_clock_hz;

  constant C_CLOCK_HZ : positive := f_clock_hz(g_case);
  constant C_PERIOD   : time := 1 sec / C_CLOCK_HZ;
  constant C_CFG      : t_i2c_instruction := f_instruction(opcode => op_config_done);
  constant C_END      : t_i2c_instruction := f_instruction(opcode => op_end_program);
  constant C_LOOP     : t_i2c_instruction := f_instruction(opcode => op_loop_begin);
  constant C_DELAY    : t_i2c_instruction := f_instruction(opcode => op_delay, delay_ms => 1);
  constant C_WRITE    : t_i2c_instruction :=
    f_instruction(opcode => op_write, device => 16#48#, reg_addr => x"1234",
                  addr_width => width_16, data_width => width_16, value => x"5678");
  constant C_READ     : t_i2c_instruction :=
    f_instruction(opcode => op_read, device => 16#68#, reg_addr => x"0010",
                  data_width => width_16, result_id => 213);
  constant C_LOOP_END : t_i2c_instruction := f_instruction(opcode => op_loop_end, loop_ms => 5);
  constant C_POLL     : t_i2c_instruction :=
    f_instruction(opcode => op_wait_until, device => 16#68#, reg_addr => x"0010",
                  value => x"0001", mask => x"0001", poll_ms => 3, timeout_ms => 10);

  type t_poll_boundary is record
    final_response_cycle : positive;
    deadline_cycle       : positive;
    interval_cycles      : positive;
    response_data        : std_logic_vector(7 downto 0);
    retry                : boolean;
    succeeds             : boolean;
  end record;
  type t_poll_boundaries is array (31 to 38) of t_poll_boundary;
  -- At 1 kHz each millisecond is one clock.
  constant C_POLL_BOUNDARIES : t_poll_boundaries := (
    31 => (40, 150, 1, x"00", true,  true),  -- Retry with ample time to finish.
    32 => (98, 100, 1, x"00", true,  false), -- Retry before D, accept and finish after D.
    33 => (99, 100, 1, x"00", false, false), -- Retry due at D.
    34 => (100, 100, 1, x"00", false, false), -- Retry would be due after D.
    35 => (99, 100, 3, x"00", false, false), -- Mismatch reaches comparison at D.
    36 => (99, 100, 1, x"81", false, true),  -- Match consumed at D-1.
    37 => (100, 100, 1, x"81", false, false),
    38 => (101, 100, 1, x"81", false, false)
  );

  constant C_FULL : t_i2c_program := (
    f_instruction(opcode => op_delay, delay_ms => 2),
    f_instruction(opcode => op_delay),
    f_instruction(opcode => op_write, device => 16#48#, reg_addr => x"0012", value => x"00A5"),
    f_instruction(opcode => op_write, device => 16#48#, reg_addr => x"0005",
                  data_width => width_16, value => x"1234"),
    f_instruction(opcode => op_write, device => 16#68#, reg_addr => x"3456",
                  addr_width => width_16, addr_order => lsb_first, value => x"0078"),
    f_instruction(opcode => op_write, device => 16#68#, reg_addr => x"4567", addr_width => width_16,
                  data_width => width_16, data_order => lsb_first, value => x"ABCD"),
    f_instruction(opcode => op_read, device => 16#48#, reg_addr => x"0012", result_id => 1),
    f_instruction(opcode => op_read, device => 16#48#, reg_addr => x"0005",
                  data_width => width_16, data_order => lsb_first, result_id => 2),
    f_instruction(opcode => op_read, device => 16#68#, reg_addr => x"3456",
                  addr_width => width_16, addr_order => lsb_first, result_id => 3),
    f_instruction(opcode => op_read, device => 16#68#, reg_addr => x"4567",
                  addr_width => width_16, data_width => width_16, result_id => 4),
    f_instruction(opcode => op_verify, device => 16#48#, reg_addr => x"0012",
                  mask => x"00FF", value => x"00A5"),
    f_instruction(opcode => op_verify, device => 16#48#, reg_addr => x"0005",
                  data_width => width_16, mask => x"0F00", value => x"F2AB"),
    C_POLL, C_POLL, C_CFG, C_END
  );

  function f_program (test_case : natural) return t_i2c_program is
    variable v_boundary : t_poll_boundary;
  begin
    case test_case is
      when 0 => return C_FULL;
      when 8 =>
        return (C_DELAY,
                f_instruction(opcode => op_verify, device => 16#48#, reg_addr => x"0012",
                              mask => x"000F", value => x"00A5"),
                C_WRITE, C_CFG, C_END);
      when 9 | 10 | 14 | 15 =>
        return (f_instruction(opcode => op_wait_until, device => 16#68#, reg_addr => x"0010",
                              value => x"0001", mask => x"0001", poll_ms => 3, timeout_ms => 2),
                C_WRITE, C_CFG, C_END);
      when 16 =>
        return (f_instruction(opcode => op_wait_until, device => 16#68#, reg_addr => x"0010",
                              value => x"0001", mask => x"0001", poll_ms => 1, timeout_ms => 2),
                C_WRITE, C_CFG, C_END);
      when 11 => return (C_CFG, C_LOOP, C_READ, C_LOOP_END);
      when 12 => return (C_READ, C_CFG, C_END);
      when 18 =>
        return (C_READ,
                f_instruction(opcode => op_read, device => 16#48#, reg_addr => x"1234",
                              addr_width => width_16, result_id => 213),
                C_CFG, C_END);
      when 20 to 30 => return (C_DELAY, C_WRITE, C_POLL, C_CFG, C_LOOP, C_READ, C_LOOP_END);
      when 31 to 38 =>
        v_boundary := C_POLL_BOUNDARIES(test_case);
        return (f_instruction(opcode => op_wait_until, device => 16#68#, reg_addr => x"0010",
                              value => x"0001", mask => x"0001",
                              poll_ms => v_boundary.interval_cycles, timeout_ms => v_boundary.deadline_cycle),
                C_CFG, C_END);
      when 39 =>
        return (f_instruction(opcode => op_wait_until, device => 16#68#, reg_addr => x"0010",
                              data_width => width_16, data_order => msb_first,
                              value => x"A581", mask => x"F00F", poll_ms => 1, timeout_ms => 5),
                C_CFG, C_END);
      when 40 =>
        return (f_instruction(opcode => op_wait_until, device => 16#68#, reg_addr => x"0010",
                              data_width => width_16, data_order => lsb_first,
                              value => x"A581", mask => x"F00F", poll_ms => 1, timeout_ms => 5),
                C_CFG, C_END);
      when others => return (C_DELAY, C_WRITE, C_READ, C_CFG, C_END);
    end case;
  end function f_program;

  type t_command is record
    start, stop, stop_only, read_byte, nack : std_logic;
    data : std_logic_vector(7 downto 0);
  end record;

  signal clk_sys       : std_logic := '0';
  signal rst_n         : std_logic := '0';
  signal s_cmd         : t_command;
  signal s_cmd_valid   : std_logic;
  signal s_cmd_ready   : std_logic := '0';
  signal s_rsp_valid   : std_logic := '0';
  signal s_rsp_ready   : std_logic;
  signal s_rsp_data    : std_logic_vector(7 downto 0) := x"00";
  signal s_rsp_nack    : std_logic := '0';
  signal s_rsp_arb     : std_logic := '0';
  signal s_rsp_error   : std_logic := '0';
  signal s_busy        : std_logic;
  signal s_delay_wait  : std_logic;
  signal s_cfg_done    : std_logic;
  signal s_done        : std_logic;
  signal s_error       : std_logic;
  signal s_code        : t_i2c_seq_error;
  signal s_cleanup     : t_i2c_seq_error;
  signal s_pc          : t_i2c_pc;
  signal s_expected    : t_i2c_word;
  signal s_observed    : t_i2c_word;
  signal s_result      : std_logic;
  signal s_ready       : std_logic := '0';
  signal s_id          : t_i2c_result_id;
  signal s_dev         : std_logic_vector(6 downto 0);
  signal s_reg, s_data : t_i2c_word;
begin
  clk_sys <= not clk_sys after C_PERIOD / 2;

  inst_dut : entity work.lm_i2c_sequencer
    generic map (g_clk_freq_hz => C_CLOCK_HZ, g_program => f_program(g_case))
    port map (
      clk_i => clk_sys, rst_n_i => rst_n,
      cmd_valid_o => s_cmd_valid, cmd_ready_i => s_cmd_ready,
      cmd_start_o => s_cmd.start, cmd_stop_o => s_cmd.stop, cmd_stop_only_o => s_cmd.stop_only,
      cmd_read_o => s_cmd.read_byte, cmd_data_o => s_cmd.data, cmd_nack_o => s_cmd.nack,
      rsp_valid_i => s_rsp_valid, rsp_ready_o => s_rsp_ready, rsp_data_i => s_rsp_data,
      rsp_nack_i => s_rsp_nack, rsp_arb_lost_i => s_rsp_arb, rsp_cmd_error_i => s_rsp_error,
      busy_o => s_busy, delay_wait_o => s_delay_wait, cfg_done_o => s_cfg_done, done_o => s_done,
      error_o => s_error, error_code_o => s_code, error_cleanup_o => s_cleanup,
      error_pc_o => s_pc, error_expected_o => s_expected, error_observed_o => s_observed,
      result_valid_o => s_result, result_ready_i => s_ready, result_id_o => s_id,
      result_dev_o => s_dev, result_reg_o => s_reg, result_data_o => s_data
    );

  proc_test : process
    variable v_cfg : std_logic := '0';
    variable v_issued, v_accepted, v_released, v_returned : time := 0 ns;
    variable v_first_pass, v_second_pass, v_overrun_pass, v_poll_start : time;

    procedure p_tick is
    begin
      wait until rising_edge(clk_sys);
      wait for 1 ns;
    end procedure p_tick;

    procedure p_idle (cycles : natural) is
    begin
      for v_cycle in 1 to cycles loop
        assert s_cmd_valid = '0' and s_rsp_ready = '0' and s_result = '0'
          report "unexpected command, response acceptance, or result" severity failure;
        p_tick;
      end loop;
    end procedure p_idle;

    procedure p_rearm is
    begin
      rst_n <= '0';
      p_tick;
      assert s_busy = '0' and s_delay_wait = '0' and s_cfg_done = '0' and s_done = '0' and s_error = '0' and
             s_code = err_none and s_cleanup = err_none and s_pc = 0 and
             s_observed = x"0000" and s_expected = x"0000" and
             s_id = 0 and s_dev = "0000000" and s_reg = x"0000" and s_data = x"0000"
        report "reset left stale state or diagnostics" severity failure;
      p_idle(2);
      s_cmd_ready <= '0';
      s_rsp_valid <= '0';
      s_rsp_nack  <= '0';
      s_rsp_arb   <= '0';
      s_rsp_error <= '0';
      s_ready     <= '0';
      rst_n <= '1';
      v_cfg := '0';
      v_released := now;
    end procedure p_rearm;

    procedure p_await_command is
    begin
      while s_cmd_valid /= '1' loop
        assert s_rsp_ready = '0' and s_result = '0' and s_error = '0' and s_done = '0'
          report "sequencer left the expected command path" severity failure;
        p_tick;
      end loop;
      v_issued := now;
      assert s_busy = '1' and s_delay_wait = '0' and s_cfg_done = v_cfg and s_error = '0' and
             s_rsp_ready = '0' and s_result = '0'
        report "wrong status during command presentation" severity failure;
    end procedure p_await_command;

    procedure p_accept (
      expected : t_command; stall_cycles : natural := 3; accept_command : boolean := true
    ) is
    begin
      p_await_command;
      for v_cycle in 0 to stall_cycles loop
        assert s_cmd_valid = '1' and s_cmd = expected and s_rsp_ready = '0'
          report "wrong command fields or unstable pending command. Expected byte " &
                 to_hstring(expected.data) & ", got " & to_hstring(s_cmd.data) severity failure;
        if v_cycle < stall_cycles then
          p_tick;
        end if;
      end loop;
      if accept_command then
        s_cmd_ready <= '1';
        p_tick;
        v_accepted := now;
        s_cmd_ready <= '0';
        assert s_cmd_valid = '0' and s_rsp_ready = '1' and s_result = '0'
          report "accepted command did not leave exactly one outstanding response" severity failure;
      end if;
    end procedure p_accept;

    procedure p_respond (
      data : std_logic_vector(7 downto 0) := x"00"; nack, arb, cmd_error : std_logic := '0';
      latency : natural := 4
    ) is
    begin
      -- Poison invalid response fields. A result is illegal before the response edge.
      s_rsp_data <= x"EE";
      s_rsp_nack <= '1';
      s_rsp_arb  <= '1';
      s_rsp_error <= '1';
      for v_cycle in 1 to latency loop
        assert s_rsp_ready = '1' and s_cmd_valid = '0' and s_result = '0' and s_busy = '1' and s_error = '0'
          report "sequencer advanced without a valid response" severity failure;
        p_tick;
      end loop;
      s_rsp_data  <= data;
      s_rsp_nack  <= nack;
      s_rsp_arb   <= arb;
      s_rsp_error <= cmd_error;
      s_rsp_valid <= '1';
      assert s_rsp_ready = '1' severity failure;
      p_tick;
      v_returned := now;
      s_rsp_valid <= '0';
      assert s_rsp_ready = '0' report "response consumed more than once" severity failure;
    end procedure p_respond;

    procedure p_tx (
      data : std_logic_vector(7 downto 0);
      start, stop, nack, arb, cmd_error : std_logic := '0';
      latency : natural := 4; stall_cycles : natural := 3
    ) is
    begin
      p_accept((start, stop, '0', '0', '0', data), stall_cycles);
      p_respond(nack => nack, arb => arb, cmd_error => cmd_error, latency => latency);
    end procedure p_tx;

    procedure p_rx (data : std_logic_vector(7 downto 0); last_byte : std_logic := '1';
                    latency : natural := 4) is
    begin
      p_accept(('0', last_byte, '0', '1', last_byte, x"00"));
      p_respond(data => data, latency => latency);
    end procedure p_rx;

    procedure p_poll (data : std_logic_vector(7 downto 0); latency : natural := 4;
                      stall_cycles : natural := 3) is
    begin
      p_tx(x"D0", start => '1', latency => latency, stall_cycles => stall_cycles);
      v_poll_start := v_issued;
      p_tx(x"10");
      p_tx(x"D1", start => '1');
      p_rx(data);
    end procedure p_poll;

    procedure p_result (
      id : t_i2c_result_id; device : std_logic_vector(6 downto 0); reg_addr, data : t_i2c_word;
      stall_cycles : natural := 8; consume : boolean := true
    ) is
    begin
      while s_result /= '1' loop
        assert s_cmd_valid = '0' and s_error = '0' and s_done = '0' severity failure;
        p_tick;
      end loop;
      for v_cycle in 0 to stall_cycles loop
        assert s_result = '1' and s_id = id and s_dev = device and s_reg = reg_addr and s_data = data
          report "wrong or unstable result. Expected " & to_hstring(data) & ", got " & to_hstring(s_data)
          severity failure;
        assert s_delay_wait = '0' and s_cmd_valid = '0' and s_rsp_ready = '0' and s_cfg_done = v_cfg and s_busy = '1'
          report "sequencer advanced with an unconsumed result" severity failure;
        if v_cycle < stall_cycles then
          p_tick;
        end if;
      end loop;
      if consume then
        s_ready <= '1';
        p_tick;
        s_ready <= '0';
        assert s_result = '0' report "result published twice" severity failure;
      end if;
    end procedure p_result;

    procedure p_error (
      code : t_i2c_seq_error; pc : t_i2c_pc; cleanup : t_i2c_seq_error := err_none;
      expected, observed : t_i2c_word := x"0000"
    ) is
    begin
      for v_cycle in 1 to 700 loop
        assert s_cmd_valid = '0' and s_rsp_ready = '0' and s_result = '0' and s_done = '0' and s_cfg_done = v_cfg
          report "activity after failing instruction" severity failure;
        if s_error = '1' then
          assert s_busy = '0' and s_code = code and s_pc = pc and s_cleanup = cleanup and
                 s_expected = expected and s_observed = observed
            report "incorrect terminal diagnostics" severity failure;
          exit;
        end if;
        p_tick;
      end loop;
      assert s_error = '1' report "terminal error was never presented" severity failure;
      s_cmd_ready <= '1';
      for v_cycle in 1 to 8 loop
        p_idle(1);
        assert s_error = '1' and s_busy = '0' and s_code = code and s_pc = pc and s_cleanup = cleanup and
               s_expected = expected and s_observed = observed and s_cfg_done = v_cfg and s_done = '0'
          report "terminal diagnostics changed" severity failure;
      end loop;
      s_cmd_ready <= '0';
    end procedure p_error;

    procedure p_done is
    begin
      while s_done /= '1' loop
        assert s_error = '0' report "expected successful finite completion" severity failure;
        p_idle(1);
      end loop;
      p_idle(12);
      assert s_busy = '0' and s_error = '0' and s_cfg_done = '1' and s_done = '1' and
             s_code = err_none and s_cleanup = err_none and s_pc = 0 and
             s_expected = x"0000" and s_observed = x"0000"
        report "wrong status or diagnostics at successful completion" severity failure;
    end procedure p_done;

    procedure p_poll_boundary (boundary : t_poll_boundary) is
      variable v_start, v_deadline, v_first_response, v_timeout : time;
      variable v_observed : t_i2c_word;
    begin
      p_tx(x"D0", start => '1');
      v_start := v_issued;
      v_deadline := v_start + boundary.deadline_cycle * C_PERIOD;
      assert v_accepted = v_start + 4 * C_PERIOD
        report "fixture must separate first command presentation from acceptance" severity failure;
      p_tx(x"10"); p_tx(x"D1", start => '1');
      p_accept(('0', '1', '0', '1', '1', x"00"));
      p_respond(data => boundary.response_data,
                latency => (v_start + boundary.final_response_cycle * C_PERIOD - now) / C_PERIOD - 1);
      v_first_response := v_returned;
      assert v_first_response = v_start + boundary.final_response_cycle * C_PERIOD
        report "fixture did not consume final response on the requested clock" severity failure;
      v_observed := x"00" & boundary.response_data;
      v_timeout := v_deadline;
      if v_first_response > v_deadline then
        v_timeout := v_first_response;
      end if;

      if boundary.retry then
        while s_cmd_valid = '0' and s_error = '0' and now < v_first_response + 2 * C_PERIOD loop
          p_idle(1);
        end loop;
        assert s_cmd_valid = '1' and now = v_first_response + C_PERIOD
          report "one-clock retry missing or late at cycle " & integer'image((now - v_start) / C_PERIOD)
          severity failure;
        assert now < v_deadline report "retry presented at or after deadline" severity failure;
        p_tx(x"D0", start => '1');
        assert v_accepted = v_issued + 4 * C_PERIOD
          report "fixture must delay retry acceptance after presentation" severity failure;
        if not boundary.succeeds then
          assert v_accepted > v_deadline report "retry must remain pending across deadline" severity failure;
        end if;
        p_tx(x"10"); p_tx(x"D1", start => '1'); p_rx(x"81");
        v_timeout := v_returned;
        v_observed := x"0081";
        report "poll retry presented at cycle " & integer'image((v_first_response - v_start) / C_PERIOD + 1);
      end if;

      if boundary.succeeds then
        p_done;
      else
        while s_error = '0' and now < v_timeout loop
          p_idle(1);
        end loop;
        assert s_error = '1' and now = v_timeout
          report "timeout missing or early at cycle " & integer'image((now - v_start) / C_PERIOD)
          severity failure;
        report "poll timeout asserted at cycle " & integer'image((now - v_start) / C_PERIOD);
        p_error(err_poll_timeout, 0, expected => x"0001", observed => v_observed);
      end if;
    end procedure p_poll_boundary;

    procedure p_masked_poll (miss_first, miss_last, match_first, match_last : std_logic_vector(7 downto 0)) is
      variable v_previous_response : time;
    begin
      p_tx(x"D0", start => '1'); p_tx(x"10"); p_tx(x"D1", start => '1');
      p_rx(miss_first, last_byte => '0'); p_rx(miss_last);
      v_previous_response := v_returned;
      p_tx(x"D0", start => '1');
      assert v_issued = v_previous_response + 1 ms report "wrong interval after 16-bit poll miss" severity failure;
      p_tx(x"10"); p_tx(x"D1", start => '1');
      p_rx(match_first, last_byte => '0'); p_rx(match_last);
      p_done;
    end procedure p_masked_poll;

    procedure p_reset_path (reset_at : natural; first_data, second_data : std_logic_vector(7 downto 0)) is
    begin
      if reset_at = 20 then
        p_idle(23);
        assert s_delay_wait = '1' report "startup wait status missing" severity failure;
        return;
      end if;
      p_accept(('1', '0', '0', '0', '0', x"90"), accept_command => reset_at /= 21);
      assert v_issued - v_released = 103 * C_PERIOD report "restart skipped or shortened startup delay"
        severity failure;
      if reset_at = 21 or reset_at = 22 then
        return;
      elsif reset_at = 30 then
        p_respond(arb => '1');
        p_error(err_arb_lost, 1);
        return;
      end if;
      p_respond;
      p_tx(x"12");
      p_accept(('0', '0', '0', '0', '0', x"34"));
      if reset_at = 23 then
        return;
      end if;
      p_respond;
      p_tx(x"56");
      p_accept(('0', '1', '0', '0', '0', x"78"));
      if reset_at = 24 then
        return;
      end if;
      p_respond;
      if reset_at = 28 then
        p_poll(x"00");
        p_idle(50);
        assert s_delay_wait = '1' report "poll wait status missing" severity failure;
        return;
      end if;
      p_poll(x"01");
      v_cfg := '1';
      p_tx(x"D0", start => '1');
      p_tx(x"10");
      p_accept(('1', '0', '0', '0', '0', x"D1"));
      if reset_at = 25 then
        return;
      end if;
      p_respond;
      p_rx(first_data, last_byte => '0');
      p_accept(('0', '1', '0', '1', '1', x"00"));
      if reset_at = 26 then
        return;
      end if;
      p_respond(data => second_data);
      p_result(213, "1101000", x"0010", first_data & second_data, consume => reset_at /= 27);
      if reset_at = 29 then
        p_idle(50);
        assert s_delay_wait = '1' report "loop wait status missing" severity failure;
      end if;
    end procedure p_reset_path;

  begin
    p_rearm;
    case g_case is
      when 0 =>
        p_tx(x"90", start => '1');
        assert v_issued - v_released = 204 * C_PERIOD report "wrong startup delay" severity failure;
        p_tx(x"12", latency => 0, stall_cycles => 0); p_tx(x"A5", stop => '1');
        p_tx(x"90", start => '1'); p_tx(x"05"); p_tx(x"12"); p_tx(x"34", stop => '1');
        p_tx(x"D0", start => '1'); p_tx(x"56"); p_tx(x"34"); p_tx(x"78", stop => '1');
        p_tx(x"D0", start => '1'); p_tx(x"45"); p_tx(x"67"); p_tx(x"CD"); p_tx(x"AB", stop => '1');

        p_tx(x"90", start => '1'); p_tx(x"12"); p_tx(x"91", start => '1'); p_rx(x"A5");
        p_result(1, "1001000", x"0012", x"00A5");
        p_tx(x"90", start => '1'); p_tx(x"05"); p_tx(x"91", start => '1');
        p_rx(x"34", last_byte => '0'); p_rx(x"12");
        p_result(2, "1001000", x"0005", x"1234");
        p_tx(x"D0", start => '1'); p_tx(x"56"); p_tx(x"34"); p_tx(x"D1", start => '1'); p_rx(x"78");
        p_result(3, "1101000", x"3456", x"0078");
        p_tx(x"D0", start => '1'); p_tx(x"45"); p_tx(x"67"); p_tx(x"D1", start => '1');
        p_rx(x"AB", last_byte => '0'); p_rx(x"CD");
        p_result(4, "1101000", x"4567", x"ABCD");
        p_tx(x"90", start => '1'); p_tx(x"12"); p_tx(x"91", start => '1'); p_rx(x"A5");
        p_tx(x"90", start => '1'); p_tx(x"05"); p_tx(x"91", start => '1');
        p_rx(x"12", last_byte => '0'); p_rx(x"34");

        p_poll(x"81"); -- First read succeeds with a differing unmasked bit.
        p_poll(x"00");
        for v_attempt in 1 to 2 loop
          v_first_pass := v_returned;
          p_tx(x"D0", start => '1');
          assert v_issued - v_first_pass = 3 ms report "wrong interval between polls" severity failure;
          p_tx(x"10"); p_tx(x"D1", start => '1');
          if v_attempt = 1 then
            p_rx(x"02");
          else
            p_rx(x"03");
          end if;
        end loop;
        while s_done /= '1' loop
          p_idle(1);
        end loop;
        p_idle(12);
        assert s_busy = '0' and s_error = '0' and s_cfg_done = '1' and s_done = '1' severity failure;

      when 1 | 2 | 3 | 4 | 5 | 6 | 7 | 13 | 17 =>
        case g_case is
          when 1 | 7 | 13 =>
            p_tx(x"90", start => '1', nack => '1');
          when 2 =>
            p_tx(x"90", start => '1'); p_tx(x"12"); p_tx(x"34", nack => '1');
          when 17 =>
            p_tx(x"90", start => '1'); p_tx(x"12", nack => '1');
          when 3 | 4 =>
            p_tx(x"90", start => '1'); p_tx(x"12"); p_tx(x"34");
            if g_case = 3 then
              p_tx(x"56", nack => '1');
            else
              p_tx(x"56"); p_tx(x"78", stop => '1', nack => '1');
            end if;
          when 5 =>
            p_tx(x"90", start => '1'); p_tx(x"12", arb => '1');
          when others =>
            p_tx(x"90", start => '1', cmd_error => '1');
        end case;
        if g_case /= 4 and g_case /= 5 and g_case /= 6 then
          p_accept(('0', '0', '1', '0', '0', x"00"));
          case g_case is
            when 7 => p_respond(cmd_error => '1');
            when 13 => p_respond(arb => '1');
            when others => p_respond;
          end case;
        end if;
        case g_case is
          when 1 => p_error(err_address_nack, 1);
          when 2 | 17 => p_error(err_register_nack, 1);
          when 3 | 4 => p_error(err_data_nack, 1);
          when 5 => p_error(err_arb_lost, 1);
          when 6 => p_error(err_master_command, 1);
          when 7 => p_error(err_address_nack, 1, cleanup => err_master_command);
          when others => p_error(err_address_nack, 1, cleanup => err_arb_lost);
        end case;

      when 8 =>
        p_tx(x"90", start => '1'); p_tx(x"12"); p_tx(x"91", start => '1'); p_rx(x"A4");
        p_error(err_verify, 1, expected => x"00A5", observed => x"00A4");

      when 9 | 10 | 14 | 15 | 16 =>
        case g_case is
          when 9 =>
            p_poll(x"00");
            p_idle(199 - (now - v_poll_start) / C_PERIOD);
            assert s_error = '0' and s_busy = '1' report "premature polling timeout" severity failure;
            p_idle(1);
            assert s_error = '1' report "deadline did not include complete transaction time" severity failure;
            p_error(err_poll_timeout, 0, expected => x"0001", observed => x"0000");
          when 10 =>
            p_poll(x"01", latency => 250);
            p_error(err_poll_timeout, 0, expected => x"0001", observed => x"0001");
          when 14 =>
            p_poll(x"01", stall_cycles => 250);
            p_error(err_poll_timeout, 0, expected => x"0001", observed => x"0001");
          when 15 | 16 =>
            p_tx(x"D0", start => '1');
            v_first_pass := v_issued;
            p_tx(x"10"); p_tx(x"D1", start => '1');
            if g_case = 15 then
              p_rx(x"01", latency => 168);
              assert v_returned - v_first_pass = 2 ms report "fixture must hit deadline exactly" severity failure;
              p_error(err_poll_timeout, 0, expected => x"0001", observed => x"0001");
            else
              p_rx(x"00", latency => 68);
              assert v_returned - v_first_pass = 1 ms report "fixture must align retry and deadline" severity failure;
              p_error(err_poll_timeout, 0, expected => x"0001", observed => x"0000");
            end if;
          when others =>
            assert false severity failure;
        end case;

      when 11 =>
        v_cfg := '1';
        p_tx(x"D0", start => '1');
        v_first_pass := v_issued;
        assert v_first_pass - v_released = 4 * C_PERIOD report "first monitoring pass was delayed"
          severity failure;
        p_tx(x"10"); p_tx(x"D1", start => '1');
        p_rx(x"12", last_byte => '0'); p_rx(x"34");
        p_result(213, "1101000", x"0010", x"1234");
        p_tx(x"D0", start => '1');
        v_second_pass := v_issued;
        assert v_second_pass - v_first_pass = 5 ms report "wrong monitoring start-to-start interval"
          severity failure;
        p_tx(x"10"); p_tx(x"D1", start => '1');
        p_rx(x"56", last_byte => '0'); p_rx(x"78");
        p_result(213, "1101000", x"0010", x"5678", stall_cycles => 600);
        v_first_pass := now;
        p_tx(x"D0", start => '1');
        v_overrun_pass := v_issued;
        assert v_overrun_pass - v_first_pass = 2 * C_PERIOD report "overrun did not restart promptly"
          severity failure;
        p_tx(x"10"); p_tx(x"D1", start => '1');
        p_rx(x"9A", last_byte => '0'); p_rx(x"BC");
        p_result(213, "1101000", x"0010", x"9ABC");
        p_tx(x"D0", start => '1', nack => '1');
        assert v_issued - v_overrun_pass = 5 ms report "overrun did not establish a fresh interval"
          severity failure;
        p_accept(('0', '0', '1', '0', '0', x"00"));
        p_respond;
        p_error(err_address_nack, 2);

      when 12 =>
        p_tx(x"D0", start => '1'); p_tx(x"10"); p_tx(x"D1", start => '1', nack => '1');
        p_accept(('0', '0', '1', '0', '0', x"00"));
        p_respond;
        p_error(err_address_nack, 0);

      when 18 =>
        p_tx(x"D0", start => '1'); p_tx(x"10"); p_tx(x"D1", start => '1');
        p_rx(x"A5", last_byte => '0'); p_rx(x"C3");
        p_result(213, "1101000", x"0010", x"A5C3", stall_cycles => 150);
        p_tx(x"90", start => '1'); p_tx(x"12"); p_tx(x"34"); p_tx(x"91", start => '1'); p_rx(x"6D");
        p_result(213, "1001000", x"1234", x"006D");
        p_done;

      when 20 to 30 =>
        p_reset_path(g_case, x"12", x"34");
        p_rearm;
        p_reset_path(0, x"AB", x"CD");

      when 31 to 38 =>
        p_poll_boundary(C_POLL_BOUNDARIES(g_case));

      when 39 =>
        -- 9F71 fails mask F00F. A231 matches A581 under that mask.
        p_masked_poll(x"9F", x"71", x"A2", x"31");

      when 40 =>
        p_masked_poll(x"71", x"9F", x"31", x"A2");

      when others =>
        assert false report "unknown command-test case" severity failure;
    end case;
    report "lm_i2c_sequencer command self-check passed";
    stop;
    wait;
  end process proc_test;
end architecture a_tb;
