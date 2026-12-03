--=============================================================================
-- Module Name : tb_lm_i2c_generated
-- Library     : -
-- Project     : lm_i2c
-- Company     : LogiMentor Srl
-------------------------------------------------------------------------------
-- Description:
--  Tests JSON-generated programs with a real sequencer, controller and two
--  targets. The scoreboard samples wire bytes independently of the RTL.
--  Case 3 writes and reads back a 16-bit MSB-first register and value.
-------------------------------------------------------------------------------
-- Copyright 2026 LogiMentor Srl
-- SPDX-License-Identifier: Apache-2.0
--=============================================================================

library ieee;
use ieee.std_logic_1164.all;

use std.env.all;
use work.lm_i2c_seq_pkg.all;

entity tb_lm_i2c_generated is
  generic (g_case : natural range 0 to 3 := 0);
end entity tb_lm_i2c_generated;

architecture a_tb of tb_lm_i2c_generated is
  function f_program return t_i2c_program is
  begin
    if g_case = 2 then
      return work.generated_timeout_pkg.C_PROGRAM;
    elsif g_case = 3 then
      return work.generated_msb_pkg.C_PROGRAM;
    end if;
    return work.generated_config_pkg.C_PROGRAM;
  end function f_program;

  subtype t_byte is std_logic_vector(7 downto 0);
  type t_bytes is array (natural range <>) of t_byte;

  -- Wire order of ADC register address 1234h: LSB first, or MSB first in case 3.
  function f_adc_register return t_bytes is
  begin
    if g_case = 3 then
      return (x"12", x"34");
    end if;
    return (x"34", x"12");
  end function f_adc_register;

  constant C_ADC_REGISTER : t_bytes(0 to 1) := f_adc_register;
  type t_addresses is array (0 to 1) of std_logic_vector(6 downto 0);
  constant C_ADDRESSES : t_addresses := ("1001000", "1101000");
  constant C_CLOCK_HZ  : positive := 10_000_000;
  constant C_PERIOD    : time := 100 ns;

  signal clk_sys           : std_logic := '0';
  signal rst_n             : std_logic := '0';
  signal s_scl, s_sda      : std_logic;
  signal s_scl_in, s_sda_in : std_logic;
  signal s_master_scl      : std_logic;
  signal s_master_sda      : std_logic;
  signal s_locked          : std_logic := '0';
  signal s_delay           : std_logic;
  signal s_busy            : std_logic;
  signal s_cfg             : std_logic;
  signal s_done            : std_logic;
  signal s_error           : std_logic;
  signal s_code, s_cleanup : t_i2c_seq_error;
  signal s_pc              : t_i2c_pc;
  signal s_expected        : t_i2c_word;
  signal s_observed        : t_i2c_word;
  signal s_result          : std_logic;
  signal s_ready           : std_logic := '0';
  signal s_id              : t_i2c_result_id;
  signal s_dev             : std_logic_vector(6 downto 0);
  signal s_reg, s_data      : t_i2c_word;
  signal s_starts          : natural := 0;
  signal s_stops           : natural := 0;
begin
  clk_sys <= not clk_sys after C_PERIOD / 2;

  s_scl <= 'H';
  s_sda <= 'H';
  s_scl_in <= to_x01(s_scl);
  s_sda_in <= to_x01(s_sda);
  s_scl <= '0' when s_master_scl = '1' else 'Z';
  s_sda <= '0' when s_master_sda = '1' else 'Z';

  inst_dut : entity work.generated_config_top
    generic map (g_clk_freq_hz => C_CLOCK_HZ, g_program => f_program)
    port map (
      clk_i => clk_sys, rst_n_i => rst_n,
      bus_assume_free_i => '1', scl_i => s_scl_in, sda_i => s_sda_in,
      scl_low_o => s_master_scl, sda_low_o => s_master_sda,
      result_ready_i => s_ready, busy_o => s_busy, delay_wait_o => s_delay,
      cfg_done_o => s_cfg, done_o => s_done, error_o => s_error,
      error_code_o => s_code, error_cleanup_o => s_cleanup,
      error_pc_o => s_pc, error_expected_o => s_expected, error_observed_o => s_observed,
      result_valid_o => s_result, result_id_o => s_id, result_dev_o => s_dev,
      result_reg_o => s_reg, result_data_o => s_data
    );

  gen_device : for v_device in C_ADDRESSES'range generate
    signal s_scl_low   : std_logic;
    signal s_sda_low   : std_logic;
    signal s_addressed : std_logic;
    signal s_read      : std_logic;
    signal s_rx_valid  : std_logic;
    signal s_rx_data   : t_byte;
    signal s_tx_ready  : std_logic;
    signal s_tx_data   : t_byte;

    -- Each application stores one writable register in its native wire order.
    -- The second application also exposes the read-only status at register 10h.
    signal s_register  : t_bytes(0 to 1);
    signal s_index     : natural range 0 to 4;
    signal s_status    : boolean;
  begin
    s_scl <= '0' when s_scl_low = '1' else 'Z';
    s_sda <= '0' when s_sda_low = '1' else 'Z';

    inst_target : entity work.lm_i2c_target
      generic map (g_clk_freq_hz => C_CLOCK_HZ, g_i2c_freq_hz => 100_000)
      port map (
        clk_i => clk_sys, rst_n_i => rst_n, enable_i => '1', address_i => C_ADDRESSES(v_device),
        scl_i => s_scl_in, sda_i => s_sda_in, scl_low_o => s_scl_low, sda_low_o => s_sda_low,
        active_o => open, read_o => s_read, addressed_o => s_addressed, stop_o => open,
        rx_valid_o => s_rx_valid, rx_ready_i => '1', rx_data_o => s_rx_data, rx_nack_i => '0',
        -- The target can request data on the address pulse. Wait until the
        -- application has reset its byte index for the new read phase.
        tx_valid_i => not s_addressed, tx_ready_o => s_tx_ready, tx_data_i => s_tx_data
      );

    s_tx_data <= "1000000" & s_locked when s_status else
                 s_register(0) xor x"01" when v_device = 0 and g_case = 1 and s_index = 0 else
                 s_register(s_index) when s_index < s_register'length else x"00";

    proc_registers : process (clk_sys)
    begin
      if rising_edge(clk_sys) then
        if rst_n = '0' then
          s_register <= (others => x"00");
          s_index    <= 0;
          s_status   <= false;
        elsif s_addressed = '1' then
          s_index <= 0;
        elsif s_rx_valid = '1' then
          if v_device = 0 then
            case s_index is
              when 0 => assert s_rx_data = C_ADC_REGISTER(0) report "wrong first ADC register byte" severity failure;
              when 1 => assert s_rx_data = C_ADC_REGISTER(1) report "wrong second ADC register byte" severity failure;
              when 2 => s_register(0) <= s_rx_data;
              when 3 => s_register(1) <= s_rx_data;
              when others => assert false report "extra ADC write byte" severity failure;
            end case;
          elsif s_index = 0 then
            assert s_rx_data = x"09" or s_rx_data = x"10" report "unknown PLL register" severity failure;
            s_status <= s_rx_data = x"10";
          else
            assert s_index = 1 and not s_status report "unexpected PLL write" severity failure;
            s_register(0) <= s_rx_data;
          end if;
          s_index <= s_index + 1;
        elsif s_tx_ready = '1' then
          assert s_index < 2 - v_device and s_read = '1'
            report "extra target data request" severity failure;
          s_index <= s_index + 1;
        end if;
      end if;
    end process proc_registers;
  end generate gen_device;

  proc_count : process (s_sda_in)
  begin
    if s_sda_in'event and s_scl_in = '1' and rst_n = '1' then
      if s_sda_in = '0' then
        s_starts <= s_starts + 1;
      else
        s_stops <= s_stops + 1;
      end if;
    end if;
  end process proc_count;

  proc_test : process
    variable v_release, v_start, v_first_pass, v_lock_miss, v_configured : time;

    procedure p_start is
    begin
      wait until falling_edge(s_sda_in) and s_scl_in = '1';
      v_start := now;
    end procedure p_start;

    procedure p_bytes (bytes : t_bytes; reading : boolean := false) is
      variable v_byte : t_byte;
      variable v_ack  : std_logic;
    begin
      for v_index in bytes'range loop
        for v_bit in 7 downto 0 loop
          wait until rising_edge(s_scl_in);
          v_byte(v_bit) := s_sda_in;
        end loop;
        assert v_byte = bytes(v_index)
          report "wrong wire byte, expected " & to_hstring(bytes(v_index)) & ", received " & to_hstring(v_byte)
          severity failure;
        wait until rising_edge(s_scl_in);
        v_ack := '0';
        if reading and v_index = bytes'right then
          v_ack := '1';
        end if;
        assert s_sda_in = v_ack report "wrong wire ACK/NACK" severity failure;
      end loop;
    end procedure p_bytes;

    procedure p_boundary (repeated_start : boolean := false) is
    begin
      wait until falling_edge(s_scl_in);
      wait until rising_edge(s_scl_in);
      wait until falling_edge(s_scl_in) or (s_sda_in'event and s_scl_in = '1');
      assert s_scl_in = '1' and
        ((repeated_start and s_sda_in = '0') or (not repeated_start and s_sda_in = '1'))
        report "expected repeated START or STOP directly after the last byte" severity failure;
    end procedure p_boundary;

    procedure p_write (bytes : t_bytes) is
    begin
      p_start;
      p_bytes(bytes);
      p_boundary;
    end procedure p_write;

    procedure p_read (prefix : t_bytes; address_byte : t_byte; bytes : t_bytes) is
    begin
      p_start;
      p_bytes(prefix);
      p_boundary(repeated_start => true);
      p_bytes((0 => address_byte));
      p_bytes(bytes, reading => true);
      p_boundary;
    end procedure p_read;

    procedure p_result (device : natural; id : t_i2c_result_id; reg_addr, data : t_i2c_word) is
      variable v_starts, v_stops : natural;
    begin
      wait until s_result = '1' or s_error = '1';
      v_starts := s_starts;
      v_stops  := s_stops;
      for v_cycle in 0 to 1000 loop
        assert s_result = '1' and s_id = id and s_dev = C_ADDRESSES(device) and s_reg = reg_addr and s_data = data
          report "incorrect or unstable monitoring result" severity failure;
        assert s_scl = 'H' and s_sda = 'H' and s_starts = v_starts and s_stops = v_stops and
               s_cfg = '1' and s_error = '0' and s_done = '0' and s_busy = '1'
          report "sequencer or bus advanced while the result was backpressured" severity failure;
        wait until falling_edge(clk_sys);
      end loop;
      s_ready <= '1';
      wait until falling_edge(clk_sys);
      s_ready <= '0';
      assert s_result = '0' report "result was not consumed" severity failure;
    end procedure p_result;

    procedure p_terminal (code : t_i2c_seq_error; pc : t_i2c_pc; expected, observed : t_i2c_word;
                          starts, stops : natural) is
    begin
      wait until s_error = '1';
      for v_cycle in 0 to 40_000 loop
        assert s_error = '1' and s_busy = '0' and s_cfg = '0' and s_result = '0' and s_done = '0' and
               s_code = code and s_pc = pc and s_cleanup = err_none and s_expected = expected and s_observed = observed
          report "incorrect or unstable terminal status or diagnostics" severity failure;
        assert s_starts = starts and s_stops = stops and s_scl = 'H' and s_sda = 'H'
          report "unexpected bus activity after terminal failure" severity failure;
        wait until falling_edge(clk_sys);
      end loop;
    end procedure p_terminal;
  begin
    wait for 1 us;
    wait until falling_edge(clk_sys);
    rst_n <= '1';
    v_release := now;
    wait for 999 us;
    assert s_delay = '1' and s_starts = 0 and s_stops = 0 and s_scl = 'H' and s_sda = 'H' and s_cfg = '0'
      report "startup delay did not hold the bus idle" severity failure;

    if g_case = 2 then
      p_read((x"D0", x"10"), x"D1", (0 => x"80"));
      assert v_start - v_release >= 1 ms and v_start - v_release < 1020 us severity failure;
      p_terminal(err_poll_timeout, 1, x"0001", x"0080", 2, 1);
    elsif g_case = 3 then
      -- Register 1234h and value 5678h, both MSB first, then automatic VERIFY.
      p_write((x"90", x"12", x"34", x"56", x"78"));
      assert v_start - v_release >= 1 ms and v_start - v_release < 1020 us severity failure;
      p_read((x"90", x"12", x"34"), x"91", (x"56", x"78"));
      wait until s_done = '1' or s_error = '1';
      for v_cycle in 0 to 40_000 loop
        assert s_done = '1' and s_cfg = '1' and s_error = '0' and s_busy = '0' and s_result = '0' and
               s_starts = 3 and s_stops = 2 and s_scl = 'H' and s_sda = 'H'
          report "MSB-first program did not finish cleanly without further bus activity" severity failure;
        wait until falling_edge(clk_sys);
      end loop;
    else
      p_write((x"90", x"34", x"12", x"78", x"56"));
      assert v_start - v_release >= 1 ms and v_start - v_release < 1020 us severity failure;
      if g_case = 1 then
        p_read((x"90", x"34", x"12"), x"91", (x"79", x"56"));
        p_terminal(err_verify, 2, x"5678", x"5679", 3, 2);
      else
        p_read((x"90", x"34", x"12"), x"91", (x"78", x"56")); -- Automatic VERIFY.
        p_read((x"90", x"34", x"12"), x"91", (x"78", x"56")); -- Explicit masked VERIFY.
        p_write((x"D0", x"09", x"A6"));
        p_read((x"D0", x"10"), x"D1", (0 => x"80"));
        v_lock_miss := now;
        assert s_cfg = '0' and s_error = '0' and s_result = '0'
          report "configuration completed before lock was observed" severity failure;
        s_locked <= '1';
        p_read((x"D0", x"10"), x"D1", (0 => x"81"));
        assert v_start - v_lock_miss >= 1 ms and v_start - v_lock_miss < 1020 us
          report "incorrect poll retry interval" severity failure;
        wait until s_cfg = '1';
        v_configured := now;
        for v_pass in 1 to 2 loop
          p_read((x"90", x"34", x"12"), x"91", (x"78", x"56"));
          if v_pass = 1 then
            assert v_start - v_configured < 20 us
              report "first monitoring pass did not start immediately" severity failure;
            v_first_pass := v_start;
          else
            assert abs((v_start - v_first_pass) - 3 ms) < 10 us
              report "incorrect monitoring start-to-start interval" severity failure;
          end if;
          p_result(0, 17, x"1234", x"5678");
          p_read((x"D0", x"09"), x"D1", (0 => x"A6"));
          p_result(1, 255, x"0009", x"00A6");
        end loop;
        wait for 500 us;
        assert s_starts = 18 and s_stops = 10 and s_cfg = '1' and s_error = '0' and s_done = '0' and s_result = '0'
          report "unexpected extra transaction or incorrect periodic status" severity failure;
      end if;
    end if;

    report "JSON-generated I2C bus self-check passed";
    stop;
    wait;
  end process proc_test;
end architecture a_tb;
