--=============================================================================
-- Module Name : tb_lm_i2c_seq_bus
-- Library     : -
-- Project     : lm_i2c
-- Company     : LogiMentor Srl
-------------------------------------------------------------------------------
-- Description:
--  Runs a two-device static program through the real master and targets on
--  resolved open-drain SCL and SDA.
-------------------------------------------------------------------------------
-- Copyright 2026 LogiMentor Srl
-- SPDX-License-Identifier: Apache-2.0
--=============================================================================

library ieee;
use ieee.std_logic_1164.all;

use std.env.all;
use work.lm_i2c_seq_pkg.all;

entity tb_lm_i2c_seq_bus is
  generic (g_case : natural range 0 to 6 := 0);
end entity tb_lm_i2c_seq_bus;

architecture a_tb of tb_lm_i2c_seq_bus is
  function f_by_case (regular, slow_poll : positive) return positive is
  begin
    if g_case >= 5 then
      return slow_poll;
    end if;
    return regular;
  end function f_by_case;

  constant C_CLOCK_HZ     : positive := f_by_case(10_000_000, 1_000);
  constant C_I2C_HZ       : positive := 100_000;
  -- At 1 kHz one sequencer cycle is 1 ms, so the slow cases can place a polling
  -- deadline on an exact cycle. The master rejects such a clock. It is configured
  -- for 1 MHz and 100 kHz, which keeps the 10-cycle SCL period.
  constant C_MASTER_HZ    : positive := f_by_case(10_000_000, 1_000_000);
  constant C_TARGET_HZ    : positive := f_by_case(10_000_000, 1_000_000);
  -- Scale both simulation clocks in the slow cases to fit the runner watchdog.
  -- Their 1000:1 ratio and every sequencer countdown are preserved.
  constant C_PERIOD       : time := f_by_case(100, 100_000) * 1 ns;
  constant C_TARGET_PERIOD : time := 100 ns;
  -- Cycles from the first command to the first read response. With master
  -- generics of 1 kHz and 100 Hz it was 503, because every minimum interval
  -- rounded up to one cycle. At 1 MHz and 100 kHz the rounded cycles are:
  --   tBUF 4.7 -> 5, START hold 4, STOP setup 4, data hold 0.3 -> 1,
  --   LOW 4.7 -> 5 (was 2), LOW after hold 4 (was 1), HIGH 10 - 5 = 5 (was 8),
  --   repeated-START setup max(5, 5 + 4) - 4 = 5 (was 7).
  -- The transfer contains one initial tBUF, one START, 36 bit slots, one LOW
  -- phase after each of 4 bytes, one repeated START, and one STOP:
  --   tBUF              5 - 1                      =  +4
  --   START hold        4 - 1                      =  +3
  --   36 bit slots      36 * ((5 + 5) - (2 + 8))   =   0
  --   4 byte endings    4 * (5 - 2)                = +12
  --   repeated START    (5 + 5 + 4) - (2 + 7 + 1)  =  +4
  --   STOP setup        4 - 1                      =  +3
  -- Synchronizer and handshake cycles do not depend on the generics, so the
  -- total is 503 + 26 = 529.
  constant C_FIRST_RESPONSE : positive := 529;
  constant C_TIGHT_TIMEOUT   : positive := C_FIRST_RESPONSE + 2;
  constant C_MULTI_DEVICE_PROGRAM : t_i2c_program := (
    f_instruction(opcode => op_delay, delay_ms => 1),
    f_instruction(opcode => op_write, device => 16#48#, reg_addr => x"0005",
                  data_width => width_16, value => x"1234"),
    f_instruction(opcode => op_verify, device => 16#48#, reg_addr => x"0005",
                  data_width => width_16, value => x"1234", mask => x"FFFF"),
    f_instruction(opcode => op_write, device => 16#68#, reg_addr => x"0009", value => x"0056"),
    f_instruction(opcode => op_verify, device => 16#68#, reg_addr => x"0009", value => x"00F6", mask => x"000F"),
    f_instruction(opcode => op_wait_until, device => 16#68#, reg_addr => x"0010",
                  value => x"0001", mask => x"0001", poll_ms => 1, timeout_ms => 12),
    f_instruction(opcode => op_config_done),
    f_instruction(opcode => op_loop_begin),
    f_instruction(opcode => op_read, device => 16#48#, reg_addr => x"0005", data_width => width_16, result_id => 4),
    f_instruction(opcode => op_read, device => 16#68#, reg_addr => x"0009", result_id => 5),
    f_instruction(opcode => op_loop_end, loop_ms => 3)
  );

  function f_program (test_case : natural) return t_i2c_program is
    variable v_timeout : t_i2c_ms := 2_500;
  begin
    if test_case < 5 then
      return C_MULTI_DEVICE_PROGRAM;
    end if;
    if test_case = 6 then
      v_timeout := C_TIGHT_TIMEOUT;
    end if;
    return (
      f_instruction(opcode => op_wait_until, device => 16#68#, reg_addr => x"0010",
                    value => x"0001", mask => x"0001", poll_ms => 1, timeout_ms => v_timeout),
      f_instruction(opcode => op_config_done),
      f_instruction(opcode => op_end_program)
    );
  end function f_program;

  type t_addresses is array (0 to 1) of std_logic_vector(6 downto 0);
  constant C_ADDRESSES : t_addresses := ("1001000", "1101000");
  type t_counts is array (0 to 1) of natural;

  signal clk_sys         : std_logic := '0';
  signal clk_target      : std_logic := '0';
  signal rst_n           : std_logic := '0';
  signal s_scl, s_sda    : std_logic;
  signal s_scl_in, s_sda_in : std_logic;
  signal s_master_scl    : std_logic;
  signal s_master_sda    : std_logic;
  signal s_target_scl    : std_logic_vector(0 to 1);
  signal s_target_sda    : std_logic_vector(0 to 1);
  signal s_active        : std_logic_vector(0 to 1);
  signal s_selected      : std_logic_vector(0 to 1);
  signal s_target_stop   : std_logic_vector(0 to 1);
  signal s_target_reads  : t_counts;
  signal s_target_stops  : t_counts;
  signal s_tx_request    : std_logic_vector(0 to 1);
  signal s_rx_stretched  : std_logic_vector(0 to 1);
  signal s_tx_stretched  : std_logic_vector(0 to 1);
  signal s_enable        : std_logic_vector(0 to 1) := "11";
  signal s_corrupt       : std_logic_vector(0 to 1) := "00";
  signal s_nack_reg      : std_logic_vector(0 to 1) := "00";
  signal s_nack_data     : std_logic_vector(0 to 1) := "00";
  signal s_hold_tx       : std_logic_vector(0 to 1) := "00";
  signal s_lock          : std_logic := '0';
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
  signal s_rsp_arb       : std_logic;
  signal s_rsp_error     : std_logic;
  signal s_cfg_done      : std_logic;
  signal s_done          : std_logic;
  signal s_error         : std_logic;
  signal s_code          : t_i2c_seq_error;
  signal s_cleanup       : t_i2c_seq_error;
  signal s_pc            : t_i2c_pc;
  signal s_expected      : t_i2c_word;
  signal s_observed      : t_i2c_word;
  signal s_result        : std_logic;
  signal s_ready         : std_logic := '0';
  signal s_id            : t_i2c_result_id;
  signal s_dev           : std_logic_vector(6 downto 0);
  signal s_reg, s_data   : t_i2c_word;
  signal s_start_count  : natural := 0;
  signal s_stop_count   : natural := 0;

begin
  clk_sys <= not clk_sys after C_PERIOD / 2;
  clk_target <= not clk_target after C_TARGET_PERIOD / 2;
  s_scl <= 'H';
  s_sda <= 'H';
  s_scl_in <= to_x01(s_scl);
  s_sda_in <= to_x01(s_sda);
  s_scl <= '0' when s_master_scl = '1' else 'Z';
  s_sda <= '0' when s_master_sda = '1' else 'Z';

  inst_sequencer : entity work.lm_i2c_sequencer
    generic map (g_clk_freq_hz => C_CLOCK_HZ, g_program => f_program(g_case))
    port map (
      clk_i => clk_sys, rst_n_i => rst_n,
      cmd_valid_o => s_cmd_valid, cmd_ready_i => s_cmd_ready,
      cmd_start_o => s_cmd_start, cmd_stop_o => s_cmd_stop, cmd_stop_only_o => s_cmd_stop_only,
      cmd_read_o => s_cmd_read, cmd_data_o => s_cmd_data, cmd_nack_o => s_cmd_nack,
      rsp_valid_i => s_rsp_valid, rsp_ready_o => s_rsp_ready, rsp_data_i => s_rsp_data,
      rsp_nack_i => s_rsp_nack, rsp_arb_lost_i => s_rsp_arb, rsp_cmd_error_i => s_rsp_error,
      busy_o => open, delay_wait_o => open, cfg_done_o => s_cfg_done, done_o => s_done,
      error_o => s_error, error_code_o => s_code, error_cleanup_o => s_cleanup,
      error_pc_o => s_pc, error_expected_o => s_expected, error_observed_o => s_observed,
      result_valid_o => s_result, result_ready_i => s_ready, result_id_o => s_id,
      result_dev_o => s_dev, result_reg_o => s_reg, result_data_o => s_data
    );

  inst_master : entity work.lm_i2c_master
    generic map (g_clk_freq_hz => C_MASTER_HZ, g_i2c_freq_hz => C_I2C_HZ)
    port map (
      clk_i => clk_sys, rst_n_i => rst_n, bus_assume_free_i => '1',
      cmd_valid_i => s_cmd_valid, cmd_ready_o => s_cmd_ready,
      cmd_start_i => s_cmd_start, cmd_stop_i => s_cmd_stop, cmd_stop_only_i => s_cmd_stop_only,
      cmd_read_i => s_cmd_read, cmd_data_i => s_cmd_data, cmd_nack_i => s_cmd_nack,
      rsp_valid_o => s_rsp_valid, rsp_ready_i => s_rsp_ready, rsp_data_o => s_rsp_data,
      rsp_nack_o => s_rsp_nack, rsp_arb_lost_o => s_rsp_arb, rsp_cmd_error_o => s_rsp_error,
      scl_i => s_scl_in, sda_i => s_sda_in, scl_low_o => s_master_scl, sda_low_o => s_master_sda,
      busy_o => open, bus_busy_o => open
    );

  gen_device : for v_device in C_ADDRESSES'range generate
    signal s_read       : std_logic;
    signal s_rx_valid   : std_logic;
    signal s_rx_ready   : std_logic;
    signal s_rx_nack    : std_logic;
    signal s_rx_data    : std_logic_vector(7 downto 0);
    signal s_tx_valid   : std_logic;
    signal s_tx_data    : std_logic_vector(7 downto 0);
  begin
    s_scl <= '0' when s_target_scl(v_device) = '1' else 'Z';
    s_sda <= '0' when s_target_sda(v_device) = '1' else 'Z';

    inst_target : entity work.lm_i2c_target
      generic map (g_clk_freq_hz => C_TARGET_HZ, g_i2c_freq_hz => 100_000)
      port map (
        clk_i => clk_target, rst_n_i => rst_n,
        enable_i => s_enable(v_device), address_i => C_ADDRESSES(v_device),
        scl_i => s_scl_in, sda_i => s_sda_in,
        scl_low_o => s_target_scl(v_device), sda_low_o => s_target_sda(v_device),
        active_o => s_active(v_device), read_o => s_read,
        addressed_o => s_selected(v_device), stop_o => s_target_stop(v_device),
        rx_valid_o => s_rx_valid, rx_ready_i => s_rx_ready, rx_data_o => s_rx_data, rx_nack_i => s_rx_nack,
        tx_valid_i => s_tx_valid, tx_ready_o => s_tx_request(v_device), tx_data_i => s_tx_data
      );

    inst_registers : entity work.i2c_seq_register_model
      generic map (g_data_bytes => 2 - v_device, g_stall_rx => 180, g_stall_tx => 400, g_lock_reg => v_device = 1)
      port map (
        clk_i => clk_target, rst_n_i => rst_n,
        addressed_i => s_selected(v_device), read_i => s_read,
        lock_i => s_lock, corrupt_i => s_corrupt(v_device), nack_reg_i => s_nack_reg(v_device),
        nack_data_i => s_nack_data(v_device), hold_tx_i => s_hold_tx(v_device),
        rx_valid_i => s_rx_valid, rx_ready_o => s_rx_ready, rx_nack_o => s_rx_nack, rx_data_i => s_rx_data,
        tx_valid_o => s_tx_valid, tx_ready_i => s_tx_request(v_device), tx_data_o => s_tx_data
      );

    proc_coverage : process (clk_target)
    begin
      if rising_edge(clk_target) then
        if rst_n = '0' then
          s_target_reads(v_device) <= 0;
          s_target_stops(v_device) <= 0;
          s_rx_stretched(v_device) <= '0';
          s_tx_stretched(v_device) <= '0';
        else
          if s_selected(v_device) = '1' and s_read = '1' then
            s_target_reads(v_device) <= s_target_reads(v_device) + 1;
          end if;
          if s_target_stop(v_device) = '1' then
            s_target_stops(v_device) <= s_target_stops(v_device) + 1;
          end if;
          if s_master_scl = '0' and s_target_scl(v_device) = '1' then
            if s_rx_valid = '1' and s_rx_ready = '0' then
              s_rx_stretched(v_device) <= '1';
            end if;
            if s_tx_request(v_device) = '1' and s_tx_valid = '0' then
              s_tx_stretched(v_device) <= '1';
            end if;
          end if;
        end if;
      end if;
    end process proc_coverage;
  end generate gen_device;

  proc_bus_events : process (s_sda, rst_n)
  begin
    if rst_n = '0' then
      s_start_count <= 0;
      s_stop_count  <= 0;
    elsif s_sda'event and to_x01(s_scl) = '1' then
      if to_x01(s_sda) = '0' then
        s_start_count <= s_start_count + 1;
      else
        s_stop_count <= s_stop_count + 1;
      end if;
    end if;
  end process proc_bus_events;

  proc_lock : process
  begin
    wait until rst_n = '1';
    if g_case >= 5 then
      wait until rising_edge(clk_sys) and s_cmd_read = '1' and s_rsp_valid = '1' and s_rsp_ready = '1';
    else
      wait for 5 ms;
    end if;
    s_lock <= '1';
    wait;
  end process proc_lock;

  proc_test : process
    variable v_stops, v_starts : natural;
    variable v_first_presentation, v_first_response, v_retry_presentation : time;

    procedure p_tick is
    begin
      wait until rising_edge(clk_sys);
      wait for 1 ns;
    end procedure p_tick;

    procedure p_bus_released is
    begin
      assert s_scl = 'H' and s_sda = 'H'
        report "bus not released after transaction" severity failure;
    end procedure p_bus_released;

    procedure p_result (device : natural; id : t_i2c_result_id; reg_addr, data : t_i2c_word) is
    begin
      while s_result /= '1' loop
        assert s_error = '0' and s_done = '0' report "unexpected terminal status on the bus" severity failure;
        p_tick;
      end loop;
      v_stops := s_stop_count;
      v_starts := s_start_count;
      for v_cycle in 1 to 300 loop
        assert s_result = '1' and s_id = id and s_dev = C_ADDRESSES(device) and s_reg = reg_addr and s_data = data
          report "wrong or unstable real-bus result" severity failure;
        assert s_cfg_done = '1' and s_stop_count = v_stops and s_start_count = v_starts severity failure;
        p_bus_released;
        p_tick;
      end loop;
      assert s_active = "00" report "target did not observe STOP during result stall" severity failure;
      s_ready <= '1';
      p_tick;
      s_ready <= '0';
      assert s_result = '0' severity failure;
    end procedure p_result;

    procedure p_error (code : t_i2c_seq_error; pc : t_i2c_pc; configured : std_logic) is
    begin
      while s_error /= '1' loop
        assert s_result = '0' and s_done = '0' severity failure;
        p_tick;
      end loop;
      assert s_code = code and s_pc = pc and s_cleanup = err_none and s_cfg_done = configured
        report "incorrect real-bus diagnostics" severity failure;
      v_starts := s_start_count;
      for v_cycle in 1 to 100 loop
        p_bus_released;
        assert s_error = '1' and s_result = '0' and s_cmd_valid = '0' and s_start_count = v_starts
          severity failure;
        p_tick;
      end loop;
      assert s_active = "00" report "target did not observe STOP after error" severity failure;
    end procedure p_error;

  begin
    case g_case is
      when 1 => s_corrupt <= "10";
      when 2 => s_nack_data <= "01";
      when 3 => s_enable <= "01";
      when 4 => s_hold_tx <= "10";
      when others => null;
    end case;
    p_tick;
    p_tick;
    rst_n <= '1';

    case g_case is
      when 1 =>
        p_error(err_verify, 2, '0');
        assert s_observed = x"1235" and s_start_count = 3 and s_stop_count = 2 severity failure;
      when 2 =>
        p_error(err_data_nack, 3, '0');
        assert s_start_count = 4 and s_stop_count = 3 severity failure;
      when 3 =>
        p_error(err_address_nack, 1, '0');
        assert s_start_count = 1 and s_stop_count = 1 and s_target_stops = (0, 0) severity failure;
      when 5 | 6 =>
        wait until s_cmd_valid = '1';
        v_first_presentation := now;
        wait until rising_edge(clk_sys) and s_cmd_valid = '1' and s_cmd_ready = '1';
        assert now = v_first_presentation + C_PERIOD
          report "first real-bus command acceptance must follow presentation by one clock" severity failure;
        wait until rising_edge(clk_sys) and s_cmd_read = '1' and s_rsp_valid = '1' and s_rsp_ready = '1';
        v_first_response := now;
        assert s_rsp_data = x"00" and now = v_first_presentation + C_FIRST_RESPONSE * C_PERIOD
          report "real-bus fixture first response at cycle " & integer'image((now - v_first_presentation) / C_PERIOD)
          severity failure;
        wait until s_cmd_valid = '1' or s_error = '1';
        v_retry_presentation := now;
        assert s_cmd_valid = '1' and s_cmd_start = '1' and s_cmd_data = x"D0" and
               v_retry_presentation = v_first_response + C_PERIOD
          report "real-bus retry missing or late at cycle " & integer'image((now - v_first_presentation) / C_PERIOD)
          severity failure;
        report "real-bus retry presented at cycle " & integer'image((now - v_first_presentation) / C_PERIOD);
        wait until rising_edge(clk_sys) and s_cmd_valid = '1' and s_cmd_ready = '1';
        assert now = v_retry_presentation + C_PERIOD
          report "retry acceptance must follow presentation by one clock" severity failure;
        wait until rising_edge(clk_sys) and s_cmd_read = '1' and s_rsp_valid = '1' and s_rsp_ready = '1';
        assert s_rsp_data = x"01" and s_error = '0' and s_stop_count = 2 severity failure;
        p_bus_released;
        if g_case = 6 then
          assert now > v_first_presentation + C_TIGHT_TIMEOUT * C_PERIOD severity failure;
          wait for 1 ns;
          assert s_error = '1' and s_expected = x"0001" and s_observed = x"0001"
            report "real-bus timeout must report the completed late response" severity failure;
          p_error(err_poll_timeout, 0, '0');
        else
          while s_done /= '1' loop
            assert s_error = '0' and s_cmd_valid = '0' and s_result = '0' severity failure;
            p_tick;
          end loop;
          assert s_cfg_done = '1' severity failure;
        end if;
        assert s_start_count = 4 and s_stop_count = 2 and s_target_stops = (0, 2)
          report "expected exactly two complete real-bus polling attempts" severity failure;
      when 0 | 4 =>
        if g_case = 4 then
          wait until s_tx_request(0) = '1';
          wait for 30 us;
          assert s_target_scl(0) = '1' and s_master_scl = '0' and s_scl = '0'
            report "reset fixture did not reach a stretched read" severity failure;
          rst_n <= '0';
          p_tick;
          p_bus_released;
          assert s_cfg_done = '0' and s_result = '0' and s_error = '0' and
                 s_cmd_valid = '0' and s_active = "00" severity failure;
          s_hold_tx <= "00";
          rst_n <= '1';
        end if;

        for v_pass in 1 to 2 loop
          p_result(0, 4, x"0005", x"1234");
          p_result(1, 5, x"0009", x"0056");
        end loop;
        assert s_rx_stretched = "11" and s_tx_stretched = "11"
          report "both targets must stretch on RX and TX, seen " &
                 to_string(s_rx_stretched) & "/" & to_string(s_tx_stretched) severity failure;
        assert s_target_reads(0) = 3 and s_target_reads(1) >= 5
          report "missing readback, monitoring, or repeated polling transactions" severity failure;
        assert s_target_stops(0) = 4 and s_target_stops(1) = s_target_reads(1) + 1 and
               s_start_count = s_stop_count + s_target_reads(0) + s_target_reads(1)
          report "combined reads must have repeated START and one STOP" severity failure;

        v_stops := s_stop_count;
        s_nack_reg <= "10";
        while s_error /= '1' loop
          assert s_cfg_done = '1' and s_done = '0' and s_result = '0' severity failure;
          p_tick;
        end loop;
        assert s_stop_count = v_stops + 1 report "NACK cleanup failed to generate physical STOP" severity failure;
        p_error(err_register_nack, 8, '1');
    end case;

    report "lm_i2c_sequencer bus self-check passed";
    stop;
    wait;
  end process proc_test;
end architecture a_tb;
