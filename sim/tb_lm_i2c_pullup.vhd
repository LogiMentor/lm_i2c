--=============================================================================
-- Module Name : tb_lm_i2c_pullup
-- Library     : -
-- Project     : lm_i2c
-- Company     : LogiMentor Srl
-------------------------------------------------------------------------------
-- Description:
--  Integration regression for the pad connection documented in README.md. The
--  bus lines are resolved tri-state pads with weak 'H' pull-ups, and to_x01
--  returns their level to one real lm_i2c_master and one real lm_i2c_target.
--  A write followed by a combined read verifies both cores.
-------------------------------------------------------------------------------
-- Copyright 2026 LogiMentor Srl
-- SPDX-License-Identifier: Apache-2.0
--=============================================================================

library ieee;
use ieee.std_logic_1164.all;

library std;
use std.env.all;

entity tb_lm_i2c_pullup is
end entity tb_lm_i2c_pullup;

architecture a_tb of tb_lm_i2c_pullup is

  constant C_CLK_PERIOD : time := 100 ns;

  signal s_clk   : std_logic := '0';
  signal s_rst_n : std_logic := '0';

  signal s_cmd_valid     : std_logic := '0';
  signal s_cmd_start     : std_logic := '0';
  signal s_cmd_stop      : std_logic := '0';
  signal s_cmd_read      : std_logic := '0';
  signal s_cmd_data      : std_logic_vector(7 downto 0) := x"00";
  signal s_cmd_ready     : std_logic;
  signal s_rsp_valid     : std_logic;
  signal s_rsp_data      : std_logic_vector(7 downto 0);
  signal s_rsp_nack      : std_logic;
  signal s_rsp_arb_lost  : std_logic;
  signal s_rsp_cmd_error : std_logic;

  signal s_rx_valid : std_logic;
  signal s_rx_data  : std_logic_vector(7 downto 0);
  signal s_rx_last  : std_logic_vector(7 downto 0) := x"00";

  signal s_master_scl_low : std_logic;
  signal s_master_sda_low : std_logic;
  signal s_target_scl_low : std_logic;
  signal s_target_sda_low : std_logic;

  signal s_scl_pad : std_logic;
  signal s_sda_pad : std_logic;
  signal s_scl_in  : std_logic;
  signal s_sda_in  : std_logic;

begin

  s_clk <= not s_clk after C_CLK_PERIOD / 2;

  s_scl_pad <= 'H';
  s_sda_pad <= 'H';
  s_scl_pad <= '0' when s_master_scl_low = '1' else 'Z';
  s_sda_pad <= '0' when s_master_sda_low = '1' else 'Z';
  s_scl_pad <= '0' when s_target_scl_low = '1' else 'Z';
  s_sda_pad <= '0' when s_target_sda_low = '1' else 'Z';

  s_scl_in <= to_x01(s_scl_pad);
  s_sda_in <= to_x01(s_sda_pad);

  inst_master : entity work.lm_i2c_master
    generic map (
      g_clk_freq_hz => 10_000_000,
      g_i2c_freq_hz => 400_000
    )
    port map (
      clk_i             => s_clk,
      rst_n_i           => s_rst_n,
      bus_assume_free_i => '1',
      cmd_valid_i       => s_cmd_valid,
      cmd_start_i       => s_cmd_start,
      cmd_stop_i        => s_cmd_stop,
      cmd_stop_only_i   => '0',
      cmd_read_i        => s_cmd_read,
      cmd_data_i        => s_cmd_data,
      cmd_nack_i        => '1',
      rsp_ready_i       => '1',
      scl_i             => s_scl_in,
      sda_i             => s_sda_in,
      cmd_ready_o       => s_cmd_ready,
      rsp_valid_o       => s_rsp_valid,
      rsp_data_o        => s_rsp_data,
      rsp_nack_o        => s_rsp_nack,
      rsp_arb_lost_o    => s_rsp_arb_lost,
      rsp_cmd_error_o   => s_rsp_cmd_error,
      busy_o            => open,
      bus_busy_o        => open,
      scl_low_o         => s_master_scl_low,
      sda_low_o         => s_master_sda_low
    );

  inst_target : entity work.lm_i2c_target
    generic map (
      g_clk_freq_hz => 10_000_000,
      g_i2c_freq_hz => 400_000
    )
    port map (
      clk_i       => s_clk,
      rst_n_i     => s_rst_n,
      enable_i    => '1',
      address_i   => "1010000",
      rx_ready_i  => '1',
      rx_nack_i   => '0',
      tx_valid_i  => '1',
      tx_data_i   => x"3C",
      scl_i       => s_scl_in,
      sda_i       => s_sda_in,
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

  proc_target_rx : process(s_clk)
  begin
    if rising_edge(s_clk) then
      if s_rx_valid = '1' then
        s_rx_last <= s_rx_data;
      end if;
    end if;
  end process proc_target_rx;

  proc_stimulus : process

    procedure p_command (
      constant start_cmd : in std_logic;
      constant stop_cmd  : in std_logic;
      constant read_cmd  : in std_logic;
      constant data      : in std_logic_vector(7 downto 0);
      constant expected  : in std_logic_vector(7 downto 0)
    ) is
    begin
      s_cmd_start <= start_cmd;
      s_cmd_stop  <= stop_cmd;
      s_cmd_read  <= read_cmd;
      s_cmd_data  <= data;
      s_cmd_valid <= '1';
      wait until rising_edge(s_clk) and s_cmd_ready = '1';
      s_cmd_valid <= '0';
      wait until rising_edge(s_clk) and s_rsp_valid = '1';
      assert s_rsp_data = expected and s_rsp_nack = '0' and
             s_rsp_arb_lost = '0' and s_rsp_cmd_error = '0'
        report "unexpected response through weak pull-up pads"
        severity failure;
    end procedure p_command;

  begin
    wait for 4 * C_CLK_PERIOD;
    wait until rising_edge(s_clk);
    s_rst_n <= '1';
    p_command('1', '0', '0', x"A0", x"00");
    p_command('0', '1', '0', x"96", x"00");
    assert s_rx_last = x"96"
      report "target received incorrect data through weak pull-up pads"
      severity failure;
    p_command('1', '0', '0', x"A0", x"00");
    p_command('0', '0', '0', x"12", x"00");
    p_command('1', '0', '0', x"A1", x"00");
    p_command('0', '1', '1', x"00", x"3C");
    report "lm_i2c weak pull-up self-check passed" severity note;
    stop;
    wait;
  end process proc_stimulus;

  proc_watchdog : process
  begin
    wait for 2 ms;
    assert false
      report "weak pull-up watchdog expired"
      severity failure;
  end process proc_watchdog;

end architecture a_tb;
