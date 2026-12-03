# Copyright 2026 LogiMentor Srl
# SPDX-License-Identifier: Apache-2.0

import unittest

from run_config_regression import verify_synthesis


class SynthesisTests(unittest.TestCase):
    def test_rejects_multiplication_and_division(self):
        for expression in (
            "a * b", "a*b", "a* b", "a *b",
            "a / b", "a/b", "a/ b", "a /b",
            "(a+b)*data(0)", "items(i)/(a+b)",
            "integer'(a)*b", "\\left/right\\*a",
        ):
            with self.subTest(expression=expression):
                netlist = f"if rising_edge(clk_i) then result <= {expression}; end if;"
                with self.assertRaisesRegex(RuntimeError, "runtime multiplication or division"):
                    verify_synthesis(netlist)

    def test_accepts_non_arithmetic_contexts_and_other_operators(self):
        netlist = r"""
        -- a * b, a/b and rising_edge(other_clock)
        if rising_edge(clk_i) then
            result <= a/=b and b /= c;
            power <= 2**3;
            letter <= character '('*');
            punctuation <= \letter/type\'('/');
            quote <= '"';
            report "value -- ""a*b"" and a / b and rising_edge(other_clock)";
            report %alternate %% a/b * b%;
            \signal*/name\\with/slash\ <= true;
        end if;
        """
        verify_synthesis(netlist)

    def test_still_rejects_unexpected_clocks(self):
        with self.assertRaisesRegex(RuntimeError, "expected only clk_i clocked logic"):
            verify_synthesis("if rising_edge(other_clock) then result <= a /= b; end if;")
