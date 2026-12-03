--=============================================================================
-- Module Name : i2c_seq_register_model
-- Library     : -
-- Project     : lm_i2c
-- Company     : LogiMentor Srl
-------------------------------------------------------------------------------
-- Description:
--  Simulation-only register application for the real I2C target core.
--  Uses one-byte register addresses and one or two data bytes, MSB first.
-------------------------------------------------------------------------------
-- Copyright 2026 LogiMentor Srl
-- SPDX-License-Identifier: Apache-2.0
--=============================================================================

library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;

entity i2c_seq_register_model is
  generic (
    g_data_bytes : natural range 1 to 2;
    g_stall_rx   : natural;
    g_stall_tx   : natural;
    g_lock_reg   : boolean
  );
  port (
    clk_i        : in std_logic;
    rst_n_i      : in std_logic;
    addressed_i  : in std_logic;
    read_i       : in std_logic;
    lock_i       : in std_logic;
    corrupt_i    : in std_logic;
    nack_reg_i   : in std_logic;
    nack_data_i  : in std_logic;
    hold_tx_i    : in std_logic;

    rx_valid_i   : in std_logic;
    rx_data_i    : in std_logic_vector(7 downto 0);
    tx_ready_i   : in std_logic;
    rx_ready_o   : out std_logic;
    rx_nack_o    : out std_logic;
    tx_valid_o   : out std_logic;
    tx_data_o    : out std_logic_vector(7 downto 0)
  );
end entity i2c_seq_register_model;

architecture a_behav of i2c_seq_register_model is
  subtype t_word is std_logic_vector(15 downto 0);
  type t_registers is array (0 to 255) of t_word;

  signal s_registers : t_registers;
  signal s_reg       : natural range 0 to 255;
  signal s_rx_index  : natural range 0 to 3;
  signal s_tx_index  : natural range 0 to 2;
  signal s_rx_wait   : natural range 0 to g_stall_rx;
  signal s_tx_wait   : natural range 0 to g_stall_tx;
  signal s_high_byte : std_logic_vector(7 downto 0);
begin
  rx_ready_o <= '1' when s_rx_wait = g_stall_rx else '0';
  rx_nack_o <= nack_reg_i when s_rx_index = 0 else nack_data_i;
  tx_valid_o <= '1' when s_tx_wait = g_stall_tx and hold_tx_i = '0' else '0';

  proc_read_data : process (all)
    variable v_data : t_word;
  begin
    v_data := s_registers(s_reg);
    if g_lock_reg and s_reg = 16#10# then
      v_data(0) := lock_i;
    end if;
    v_data(0) := v_data(0) xor corrupt_i;
    if g_data_bytes = 2 and s_tx_index = 0 then
      tx_data_o <= v_data(15 downto 8);
    else
      tx_data_o <= v_data(7 downto 0);
    end if;
  end process proc_read_data;

  proc_registers : process (clk_i)
  begin
    if rising_edge(clk_i) then
      if rst_n_i = '0' then
        s_registers <= (others => (others => '0'));
        s_reg       <= 0;
        s_rx_index  <= 0;
        s_tx_index  <= 0;
        s_rx_wait   <= 0;
        s_tx_wait   <= 0;
        s_high_byte <= (others => '0');
      else
        if addressed_i = '1' then
          if read_i = '1' then
            s_tx_index <= 0;
          else
            s_rx_index <= 0;
          end if;
        end if;

        if rx_valid_i = '1' then
          if rx_ready_o = '1' then
            assert s_rx_index <= g_data_bytes report "unexpected extra target write byte" severity failure;
            if rx_nack_o = '0' then
              case s_rx_index is
                when 0 => s_reg <= to_integer(unsigned(rx_data_i));
                when 1 =>
                  if g_data_bytes = 2 then
                    s_high_byte <= rx_data_i;
                  else
                    s_registers(s_reg) <= x"00" & rx_data_i;
                  end if;
                when 2 => s_registers(s_reg) <= s_high_byte & rx_data_i;
                when others => null;
              end case;
            end if;
            s_rx_index <= s_rx_index + 1;
            s_rx_wait  <= 0;
          else
            s_rx_wait <= s_rx_wait + 1;
          end if;
        end if;

        if tx_ready_i = '1' then
          if tx_valid_o = '1' then
            assert s_tx_index < g_data_bytes report "unexpected extra target read byte" severity failure;
            s_tx_index <= s_tx_index + 1;
            s_tx_wait  <= 0;
          elsif s_tx_wait < g_stall_tx then
            s_tx_wait <= s_tx_wait + 1;
          end if;
        end if;
      end if;
    end if;
  end process proc_registers;
end architecture a_behav;
