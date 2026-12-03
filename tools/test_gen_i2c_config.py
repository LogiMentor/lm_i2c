# Copyright 2026 LogiMentor Srl
# SPDX-License-Identifier: Apache-2.0

import copy
import json
import os
import subprocess
import sys
import tempfile
import unittest
from pathlib import Path
from unittest.mock import patch

from gen_i2c_config import (
    ByteOrder, ConfigError, Instruction, Opcode, Width, emit_vhdl, inspect_program,
    load_program, normalize, parse_json, write_output,
)

ROOT = Path(__file__).resolve().parents[1]
SCRIPT = ROOT / "tools/gen_i2c_config.py"
REFERENCE = ROOT / "examples/config/board_config.json"
PROFILE = {"address": 0x48, "register_address_bits": 8, "register_data_bits": 8}
WRITE = {"op": "write", "device": "chip", "register": 0x12, "value": 0x34}
READ = {"op": "read", "device": "chip", "register": 0x12, "id": 255}
VERIFY = {"op": "verify", "device": "chip", "register": 0x12, "expected": 0x32, "mask": 0xF0}
POLL = {**VERIFY, "op": "wait_until", "poll_interval_ms": 3, "timeout_ms": 2}
DELAY = {"op": "delay", "delay_ms": 0}
OPERATIONS = (WRITE, READ, VERIFY, POLL, DELAY)

# Literal package for the fictitious board. Keep this independent of the emitter.
GOLDEN = """--=============================================================================
-- Module Name : board_config_pkg
-- Static program for lm_i2c_seq_pkg (JSON schema 1).
--=============================================================================

library ieee;
use ieee.std_logic_1164.all;

use work.lm_i2c_seq_pkg.all;

package board_config_pkg is
  constant C_PROGRAM : t_i2c_program(0 to 11) := (
    0 => f_instruction(
      opcode   => op_delay,
      delay_ms => 100
    ),
    1 => f_instruction(
      opcode     => op_write,
      device     => 16#48#,
      reg_addr   => x"0005",
      addr_width => width_8,
      data_width => width_16,
      addr_order => msb_first,
      data_order => msb_first,
      value      => x"1234"
    ),
    2 => f_instruction(
      opcode     => op_verify,
      device     => 16#48#,
      reg_addr   => x"0005",
      addr_width => width_8,
      data_width => width_16,
      addr_order => msb_first,
      data_order => msb_first,
      value      => x"1234",
      mask       => x"FFFF"
    ),
    3 => f_instruction(
      opcode     => op_write,
      device     => 16#48#,
      reg_addr   => x"0006",
      addr_width => width_8,
      data_width => width_16,
      addr_order => msb_first,
      data_order => msb_first,
      value      => x"3456"
    ),
    4 => f_instruction(
      opcode     => op_verify,
      device     => 16#48#,
      reg_addr   => x"0006",
      addr_width => width_8,
      data_width => width_16,
      addr_order => msb_first,
      data_order => msb_first,
      value      => x"3456",
      mask       => x"FFFF"
    ),
    5 => f_instruction(
      opcode     => op_wait_until,
      device     => 16#68#,
      reg_addr   => x"0010",
      addr_width => width_16,
      data_width => width_8,
      addr_order => msb_first,
      data_order => msb_first,
      value      => x"0001",
      mask       => x"0001",
      poll_ms    => 10,
      timeout_ms => 500
    ),
    6 => f_instruction(
      opcode => op_config_done
    ),
    7 => f_instruction(
      opcode => op_loop_begin
    ),
    8 => f_instruction(
      opcode     => op_read,
      device     => 16#48#,
      reg_addr   => x"0003",
      addr_width => width_8,
      data_width => width_16,
      addr_order => msb_first,
      data_order => msb_first,
      result_id  => 0
    ),
    9 => f_instruction(
      opcode     => op_read,
      device     => 16#48#,
      reg_addr   => x"0004",
      addr_width => width_8,
      data_width => width_16,
      addr_order => msb_first,
      data_order => msb_first,
      result_id  => 1
    ),
    10 => f_instruction(
      opcode     => op_read,
      device     => 16#48#,
      reg_addr   => x"0005",
      addr_width => width_8,
      data_width => width_16,
      addr_order => msb_first,
      data_order => msb_first,
      result_id  => 2
    ),
    11 => f_instruction(
      opcode  => op_loop_end,
      loop_ms => 1000
    )
  );
end package board_config_pkg;
"""


def config(*operations, **fields):
    devices = {"chip": PROFILE} if any("device" in op for op in operations) else {}
    return copy.deepcopy({
        "schema_version": 1, "name": "sample", "devices": devices,
        "configuration": list(operations), **fields,
    })


class Rejections(unittest.TestCase):
    def assert_rejection(self, function, value, category, path, detail=None):
        with self.subTest(path=path, category=category, detail=detail):
            with self.assertRaises(ConfigError) as failure:
                function(value)
            self.assertEqual(failure.exception.category, category)
            self.assertEqual(failure.exception.path, path)
            if detail:
                self.assertIn(detail, str(failure.exception))


class ParserTests(Rejections):
    def test_strict_json(self):
        for raw, path, detail in (
            (b'{"address":1,"address":2}', "address", "duplicate object key"),
            (b'{"devices":{"adc":{},"adc":{}}}', "devices.adc", "duplicate object key"),
            (b'{"devices":{"adc":{"address":1,"address":2}}}', "devices.adc.address", "duplicate object key"),
            (b'{"configuration":[{"verify":{"mask":1,"mask":2}}]}', "configuration[0].verify.mask", "duplicate"),
            (b'{"a":1,"\\u0061":2}', "a", "duplicate"),
            (b'{"x":[NaN]}', "x[0]", "nonstandard JSON constant NaN"),
            (b'{"x":Infinity}', "x", "nonstandard JSON constant Infinity"),
            (b'{"x":-Infinity}', "x", "nonstandard JSON constant -Infinity"),
            (b'{"x":}', "$", "line 1, column 6"),
            (b'{} {}', "$", "Extra data"),
            (b'{"x":"\xff"}', "$", "invalid UTF-8"),
            (b'\xef\xbb\xbf{}', "$", "without a BOM"),
            ('{}'.encode("utf-16"), "$", "invalid UTF-8"),
            (b'[' * 5000 + b']' * 5000, "$", "nesting"),
            (b' ' * (1024 * 1024 + 1), "$", "exceeds 1 MiB"),
            (b'{"x":' + b'9' * 1025 + b'}', "x", "1024 digits"),
        ):
            self.assert_rejection(parse_json, raw, "JSON error", path, detail)

    def test_escaped_path(self):
        self.assert_rejection(
            parse_json, b'{"a.b\\n":1,"a.b\\n":2}', "JSON error", "$['a.b\\n']", "duplicate"
        )


class SchemaTests(Rejections):
    def test_top_level_structure(self):
        for value in (None, [], 5, "text", True):
            self.assert_rejection(normalize, value, "structural error", "$", "object")
        for key in ("schema_version", "name", "devices", "configuration"):
            value = config()
            del value[key]
            self.assert_rejection(normalize, value, "structural error", key, "required")
        for key, value, explanation in (
            ("schema_version", True, "integer"),
            ("schema_version", 1.0, "integer"),
            ("schema_version", "0x1", "integer"),
            ("name", None, "string"),
            ("name", "", "string"),
            ("devices", [], "object"),
            ("configuration", None, "array"),
            ("startup_delay_ms", None, "integer"),
            ("monitoring", None, "object"),
            ("start_delay_ms", 0, "unexpected"),
        ):
            self.assert_rejection(normalize, config(**{key: value}), "structural error", key, explanation)

    def test_schema_version_and_names(self):
        for version in (0, 2, -1):
            self.assert_rejection(normalize, config(schema_version=version), "semantic error", "schema_version", "unsupported")
        for name in ("board-A", "0board", "_board", "board_", "board__config", "Boards", "é", "abc\n",
                     "configuration", "xnor", "unaffected"):
            self.assert_rejection(normalize, config(name=name), "semantic error", "name", "VHDL-93")
        for name in ("lm_i2c_seq", "lm_i2c_seq_pkg", "lm_i2c_master", "lm_i2c_target", "lm_i2c_sequencer",
                     "example_program", "example_program_pkg", "example_sequencer"):
            self.assert_rejection(normalize, config(name=name), "semantic error", "name", "collides")
        self.assertEqual(normalize(config(name="board_2")).package_name, "board_2_pkg")

    def test_profile_structure(self):
        for key in PROFILE:
            profile = dict(PROFILE)
            del profile[key]
            self.assert_rejection(normalize, config(devices={"chip": profile}), "structural error",
                                  f"devices.chip.{key}", "required")
        for value, path, detail in (
            ({"chip": None}, "devices.chip", "object"),
            ({"": PROFILE}, "devices['']", "nonempty"),
            ({"chip": {**PROFILE, "extra": 0}}, "devices.chip.extra", "unexpected"),
            ({"chip": {**PROFILE, "register_data_bits": True}}, "devices.chip.register_data_bits", "integer"),
            ({"chip": {**PROFILE, "register_address_bits": "0x8"}}, "devices.chip.register_address_bits", "integer"),
            ({"chip": {**PROFILE, "address_byte_order": None}}, "devices.chip.address_byte_order", "string"),
        ):
            self.assert_rejection(normalize, config(devices=value), "structural error", path, detail)
        for kind in ("address", "data"):
            field = f"register_{kind}_bits"
            order = f"{kind}_byte_order"
            self.assert_rejection(normalize, config(devices={"chip": {**PROFILE, field: 16}}),
                                  "structural error", f"devices.chip.{order}", "required")
            self.assert_rejection(normalize, config(devices={"chip": {**PROFILE, field: 24}}),
                                  "semantic error", f"devices.chip.{field}", "8 or 16")
            self.assert_rejection(normalize, config(devices={"chip": {**PROFILE, order: "little"}}),
                                  "semantic error", f"devices.chip.{order}", "msb_first or lsb_first")

    def test_reserved_i2c_addresses(self):
        for address in (0, 7, "0x78", 127, 128, "0x90", 255):
            self.assert_rejection(normalize, config(devices={"chip": {**PROFILE, "address": address}}),
                                  "semantic error", "devices.chip.address", "0x08 through 0x77")
        for address in (8, "0x77"):
            self.assertEqual(normalize(config(READ, devices={"chip": {**PROFILE, "address": address}}))
                             .instructions[0].device, int(str(address), 0))

    def test_operation_fields(self):
        for operation in OPERATIONS:
            for field in operation:
                incomplete = dict(operation)
                del incomplete[field]
                self.assert_rejection(normalize, config(incomplete), "structural error",
                                      f"configuration[0].{field}", "required")
        for operation, extra in (
            (WRITE, {"expected": 12}), (READ, {"value": 7}), (VERIFY, {"id": 7}),
            (POLL, {"delay_ms": 1}), (DELAY, {"device": "chip"}),
            (READ, {"register_data_bits": 16}), (WRITE, {"verify": {"mask": 1, "other": 2}}),
        ):
            path = "verify.other" if "verify" in extra else next(iter(extra))
            self.assert_rejection(normalize, config({**operation, **extra}), "structural error",
                                  f"configuration[0].{path}", "unexpected")
        for name in ("config_done", "loop_begin", "loop_end", "end_program", "WRITE", "monitoring", "burst"):
            self.assert_rejection(normalize, config({"op": name}), "semantic error",
                                  "configuration[0].op", "unsupported")
        self.assert_rejection(normalize, config({**WRITE, "device": "other\nname"}), "semantic error",
                              "configuration[0].device", "'other\\nname'")
        self.assert_rejection(normalize, config(READ, devices={}), "semantic error",
                              "configuration[0].device", "unknown device")
        self.assert_rejection(normalize, config({**READ, "device": 3}), "structural error",
                              "configuration[0].device", "string")
        self.assert_rejection(normalize, config({"op": False}), "structural error", "configuration[0].op", "string")
        self.assert_rejection(normalize, config(configuration=[None]), "structural error", "configuration[0]", "object")

    def test_unsigned_operand_formats(self):
        for invalid in (False, True, 1.0, None, [], {}, "", "42", "0x", "0xg", "0x1_0", "0x0 1",
                        " 0x01", "0x01\n", "0b1", "0o1", "-0x1", "0x１"):
            for operation, field in ((WRITE, "value"), (READ, "register"), (VERIFY, "expected"), (POLL, "mask")):
                self.assert_rejection(normalize, config({**operation, field: invalid}), "structural error",
                                      f"configuration[0].{field}", "hexadecimal")
            self.assert_rejection(normalize, config(devices={"chip": {**PROFILE, "address": invalid}}),
                                  "structural error", "devices.chip.address", "hexadecimal")
        for operation, field in ((WRITE, "value"), (READ, "register"), (VERIFY, "expected"), (POLL, "mask")):
            self.assert_rejection(normalize, config({**operation, field: -1}), "semantic error",
                                  f"configuration[0].{field}", "unsigned")
        self.assert_rejection(normalize, config(devices={"chip": {**PROFILE, "address": -1}}),
                              "semantic error", "devices.chip.address", "unsigned")

    def test_operand_widths_and_masks(self):
        for bits, too_large in ((8, "0x0100"), (16, "0x10000")):
            devices = {"chip": {**PROFILE, "register_address_bits": bits, "register_data_bits": bits,
                                "address_byte_order": "lsb_first", "data_byte_order": "msb_first"}}
            for operation, field in ((WRITE, "value"), (READ, "register"), (VERIFY, "expected"), (POLL, "mask")):
                self.assert_rejection(normalize, config({**operation, field: too_large}, devices=devices),
                                      "semantic error", f"configuration[0].{field}", f"exceeds {bits}-bit")
        for operation in (VERIFY, POLL):
            self.assert_rejection(normalize, config({**operation, "mask": "0x0000"}), "semantic error",
                                  "configuration[0].mask", "nonzero")

    def test_write_verify_structure_and_mask(self):
        for value in (None, 0, 1, [], "true"):
            self.assert_rejection(normalize, config({**WRITE, "verify": value}), "structural error",
                                  "configuration[0].verify", "object")
        self.assert_rejection(normalize, config({**WRITE, "verify": {}}), "structural error",
                              "configuration[0].verify.mask", "required")
        for mask, detail, category in ((0, "nonzero", "semantic error"), ("0x100", "8-bit", "semantic error"),
                                       (False, "hexadecimal", "structural error")):
            self.assert_rejection(normalize, config({**WRITE, "verify": {"mask": mask}}), category,
                                  "configuration[0].verify.mask", detail)

    def test_integer_only_and_ranges(self):
        for operation, field, minimum, maximum in (
            (READ, "id", 0, 255), (DELAY, "delay_ms", 0, 65535),
            (POLL, "poll_interval_ms", 1, 65535), (POLL, "timeout_ms", 1, 65535),
        ):
            for value in (True, 1.0, "0x1", None, minimum - 1, maximum + 1):
                category = "semantic error" if type(value) is int else "structural error"
                self.assert_rejection(normalize, config({**operation, field: value}), category,
                                      f"configuration[0].{field}")
            for value in (minimum, maximum):
                normalize(config({**operation, field: value}))
        for value in (True, 1.0, "0x1", -1, 65536):
            self.assert_rejection(normalize, config(startup_delay_ms=value),
                                  "semantic error" if type(value) is int else "structural error", "startup_delay_ms")

    def test_monitoring_rules(self):
        for monitoring, path, category in (
            ({}, "interval_ms", "structural"),
            ({"interval_ms": 1}, "operations", "structural"),
            ({"interval_ms": 1, "operations": None}, "operations", "structural"),
            ({"interval_ms": 1, "operations": []}, "operations", "semantic"),
            ({"interval_ms": 1, "operations": [DELAY]}, "operations[0].op", "semantic"),
            ({"interval_ms": 1, "operations": [{"op": "loop_begin"}]}, "operations[0].op", "semantic"),
            ({"interval_ms": 1, "operations": [READ], "nested": {}}, "nested", "structural"),
            ({"interval_ms": 0, "operations": [READ]}, "interval_ms", "semantic"),
            ({"interval_ms": 65536, "operations": [READ]}, "interval_ms", "semantic"),
            ({"interval_ms": "0x1", "operations": [READ]}, "interval_ms", "structural"),
            ({"interval_ms": True, "operations": [READ]}, "interval_ms", "structural"),
        ):
            self.assert_rejection(normalize, config(monitoring=monitoring, devices={"chip": PROFILE}),
                                  f"{category} error", f"monitoring.{path}")


class ExpansionTests(Rejections):
    def test_minimal_finite_and_delays(self):
        expected = (Instruction(Opcode.op_config_done), Instruction(Opcode.op_end_program))
        self.assertEqual(normalize(config()).instructions, expected)
        self.assertEqual(normalize(config(startup_delay_ms=0)).instructions, expected)
        program = normalize(config(DELAY, startup_delay_ms=65535))
        self.assertFalse(program.periodic)
        self.assertEqual(program.instructions, (
            Instruction(Opcode.op_delay, delay_ms=65535), Instruction(Opcode.op_delay), *expected,
        ))

    def test_monitoring_only_all_register_operations_and_duplicate_ids(self):
        program = normalize(config(
            devices={"chip": PROFILE, "alias": {**PROFILE, "register_address_bits": 16, "address_byte_order": "lsb_first"}},
            monitoring={"interval_ms": 65535,
                        "operations": [{**WRITE, "verify": True}, READ, VERIFY, POLL, {**READ, "device": "alias"}]},
        ))
        self.assertTrue(program.periodic)
        self.assertEqual(program.device_count, 2)
        self.assertEqual([i.opcode.name for i in program.instructions], [
            "op_config_done", "op_loop_begin", "op_write", "op_verify", "op_read",
            "op_verify", "op_wait_until", "op_read", "op_loop_end",
        ])
        self.assertEqual(program.instructions[3].mask, 0xFF)
        self.assertEqual(program.instructions[4].result_id, 255)
        self.assertEqual(program.instructions[7].result_id, 255)
        self.assertEqual(program.instructions[4].device, program.instructions[7].device)
        self.assertEqual(program.instructions[7].device_name, "alias")
        self.assertEqual(program.instructions[7].addr_width, Width.width_16)
        self.assertEqual(program.instructions[7].addr_order, ByteOrder.lsb_first)
        self.assertEqual(program.instructions[-1].loop_ms, 65535)

    def test_write_variants_and_explicit_comparison(self):
        program = normalize(config(WRITE, {**WRITE, "verify": False},
                                   {**WRITE, "verify": {"mask": "0XF0"}}, VERIFY, POLL))
        self.assertEqual([i.opcode.name for i in program.instructions], [
            "op_write", "op_write", "op_write", "op_verify", "op_verify",
            "op_wait_until", "op_config_done", "op_end_program",
        ])
        self.assertEqual([(i.value, i.mask) for i in program.instructions[:6]],
                         [(0x34, 0), (0x34, 0), (0x34, 0), (0x34, 0xF0), (0x32, 0xF0), (0x32, 0xF0)])
        self.assertEqual((program.instructions[5].poll_ms, program.instructions[5].timeout_ms), (3, 2))

    def test_widths_and_byte_orders(self):
        formats = ((8, None), (8, "lsb_first"), (16, "msb_first"), (16, "lsb_first"))
        for addr_bits, addr_order in formats:
            for data_bits, data_order in formats:
                with self.subTest(addr=(addr_bits, addr_order), data=(data_bits, data_order)):
                    profile = {"address": "0X48", "register_address_bits": addr_bits, "register_data_bits": data_bits}
                    if addr_order is not None:
                        profile["address_byte_order"] = addr_order
                    if data_order is not None:
                        profile["data_byte_order"] = data_order
                    program = normalize(config(WRITE, devices={"chip": profile}))
                    instruction = program.instructions[0]
                    self.assertEqual((instruction.device, instruction.reg_addr, instruction.value), (0x48, 0x12, 0x34))
                    self.assertEqual((instruction.addr_width, instruction.data_width), (addr_bits, data_bits))
                    vhdl = emit_vhdl(program)
                    for field, order, bits in (("addr", addr_order, addr_bits), ("data", data_order, data_bits)):
                        expected = "lsb_first" if bits == 16 and order == "lsb_first" else "msb_first"
                        self.assertEqual(getattr(instruction, f"{field}_order").name, expected)
                        self.assertRegex(vhdl, rf"{field}_width\s+=> width_{bits}")
                        self.assertRegex(vhdl, rf"{field}_order\s+=> {expected}")
        full = normalize(config({**WRITE, "register": "0xFFFF", "value": "0xFFFF"}, devices={"chip": profile}))
        self.assertEqual((full.instructions[0].reg_addr, full.instructions[0].value), (65535, 65535))

    def test_expanded_size_boundaries(self):
        full = normalize(config(*([DELAY] * 254)))
        self.assertEqual(len(full.instructions), 256)
        self.assertIn("t_i2c_program(0 to 255)", emit_vhdl(full))
        self.assert_rejection(normalize, config(*([DELAY] * 255)), "semantic error", "program", "257 exceeds maximum 256")
        many = config(*([{**WRITE, "verify": True}] * 200))
        self.assert_rejection(normalize, many, "semantic error", "program", "402 exceeds maximum 256")
        self.assert_rejection(normalize, many, "semantic error", "program", "200 automatic verifies")
        monitor = config(*([DELAY] * 253), devices={"chip": PROFILE},
                         monitoring={"interval_ms": 1, "operations": [READ]})
        self.assert_rejection(normalize, monitor, "semantic error", "program", "257 exceeds maximum 256")
        self.assert_rejection(normalize, monitor, "semantic error", "program", "3 structural instructions")

    def test_reference_exact_normalization_and_vhdl(self):
        program = load_program(REFERENCE)
        self.assertEqual(len(program.instructions), 12)
        adc = dict(device_name="adc", device=0x48, data_width=Width.width_16)
        pll = dict(device_name="pll", device=0x68, addr_width=Width.width_16)
        self.assertEqual(program.instructions, (
            Instruction(Opcode.op_delay, delay_ms=100),
            Instruction(Opcode.op_write, reg_addr=5, value=0x1234, **adc),
            Instruction(Opcode.op_verify, reg_addr=5, value=0x1234, mask=0xFFFF, **adc),
            Instruction(Opcode.op_write, reg_addr=6, value=0x3456, **adc),
            Instruction(Opcode.op_verify, reg_addr=6, value=0x3456, mask=0xFFFF, **adc),
            Instruction(Opcode.op_wait_until, reg_addr=0x10, value=1, mask=1, poll_ms=10, timeout_ms=500, **pll),
            Instruction(Opcode.op_config_done),
            Instruction(Opcode.op_loop_begin),
            Instruction(Opcode.op_read, reg_addr=3, result_id=0, **adc),
            Instruction(Opcode.op_read, reg_addr=4, result_id=1, **adc),
            Instruction(Opcode.op_read, reg_addr=5, result_id=2, **adc),
            Instruction(Opcode.op_loop_end, loop_ms=1000),
        ))
        self.assertEqual(emit_vhdl(program), GOLDEN)

    def test_symbolic_names_are_escaped_for_inspection_only(self):
        device = "chip\n\x1bα"
        program = normalize(config({**READ, "device": device}, devices={device: PROFILE}))
        self.assertIn(ascii(device), inspect_program(program))
        self.assertNotIn("chip", emit_vhdl(program))


class CliTests(unittest.TestCase):
    def setUp(self):
        self.directory = tempfile.TemporaryDirectory(prefix="i2c config suite ")
        self.addCleanup(self.directory.cleanup)
        self.scratch = Path(self.directory.name)
        self.source = self.scratch / "input board.json"
        self.source.write_bytes(REFERENCE.read_bytes())
        self.output = self.scratch / "output package.vhd"

    def cli(self, *args, status=0, diagnostic=None, cwd=None):
        result = subprocess.run(
            [sys.executable, str(SCRIPT), *map(str, args)], cwd=cwd or self.scratch,
            capture_output=True, encoding="utf-8", timeout=15, check=False,
        )
        self.assertEqual(result.returncode, status, result.stdout + result.stderr)
        self.assertNotIn("Traceback", result.stderr)
        if diagnostic:
            self.assertIn(diagnostic, result.stderr)
            self.assertEqual(result.stdout, "")
        else:
            self.assertEqual(result.stderr, "")
        return result.stdout

    def test_help(self):
        for command in ((), ("validate",), ("inspect",), ("generate",)):
            with self.subTest(command=command):
                self.assertIn("usage:", self.cli(*command, "--help"))

    def test_validate_and_inspect(self):
        summary = self.cli("validate", self.source.name)
        for part in ("v1", "board_config_pkg", "2 devices", "12 instructions", "periodic"):
            self.assertIn(part, summary)
        listing = self.cli("inspect", self.source.name)
        self.assertEqual(listing, inspect_program(load_program(REFERENCE)) + "\n")
        for part in ("PC   0  DELAY", "PC   1  WRITE", "PC   2  VERIFY", "'pll' @ 0x68", "expected=0x0001",
                     "poll=10 ms", "timeout=500 ms", "PC   6  CONFIG_DONE", "PC   7  LOOP_BEGIN",
                     "id=2", "PC  11  LOOP_END  loop=1000 ms"):
            self.assertIn(part, listing)
        self.assertNotIn("addr_order", listing)
        self.assertFalse(self.output.exists())

    def test_cli_errors_and_streams(self):
        self.cli("generate", self.source.name, status=2, diagnostic="--output")
        self.cli("validate", "absent.json", status=1, diagnostic="input file error:")
        self.source.write_bytes(b'{"name":}')
        for command in ("validate", "inspect"):
            self.cli(command, self.source.name, status=1, diagnostic="JSON error: $: line 1")
        self.source.write_bytes(b'{"schema_version": true, "name": "s", "devices": {}, "configuration": []}')
        self.cli("validate", self.source.name, status=1, diagnostic="structural error: schema_version:")

    def test_write_unchanged_conflict_and_force(self):
        args = ("generate", self.source.name, "--output", self.output.name)
        self.assertIn("Generated", self.cli(*args))
        self.assertEqual(self.output.read_bytes(), GOLDEN.encode("utf-8"))
        self.assertIn("Unchanged", self.cli(*args))
        self.output.write_bytes(b"other content")
        self.cli(*args, status=1, diagnostic="use --force")
        self.assertEqual(self.output.read_bytes(), b"other content")
        self.assertIn("Generated", self.cli(*args, "--force"))
        self.assertEqual(self.output.read_bytes(), GOLDEN.encode("utf-8"))

    def test_refuse_input_aliases_and_nonregular_output(self):
        original = self.source.read_bytes()
        args = ("generate", self.source.name, "--output")
        for path in (self.source, f"./{self.source.name}"):
            self.cli(*args, path, "--force", status=1, diagnostic="refers to the input JSON file")
        alias = self.scratch / "hard link.json"
        os.link(self.source, alias)
        self.cli(*args, alias, "--force", status=1, diagnostic="refers to the input JSON file")
        self.assertEqual(alias.read_bytes(), original)
        self.assertEqual(self.source.read_bytes(), original)
        self.cli(*args, self.scratch, "--force", status=1, diagnostic="regular file")
        self.cli(*args, self.scratch / "unknown directory" / "out.vhd", status=1, diagnostic="output file error:")
        self.assertFalse((self.scratch / "unknown directory").exists())

    @unittest.skipIf(os.name == "nt", "creating symlinks on Windows requires an optional privilege")
    def test_refuse_symbolic_links(self):
        alias = self.scratch / "symbolic link.json"
        alias.symlink_to(self.source)
        self.cli("generate", self.source.name, "--output", alias, "--force", status=1,
                 diagnostic="refers to the input JSON file")
        alias.unlink()
        alias.symlink_to(self.output)
        self.cli("generate", self.source.name, "--output", alias, "--force", status=1, diagnostic="symbolic link")
        self.assertFalse(self.output.exists())

    def test_validate_before_output(self):
        value = json.loads(self.source.read_bytes())
        value["monitoring"]["operations"][-1]["id"] = 256
        self.source.write_text(json.dumps(value), encoding="utf-8")
        args = ("generate", self.source.name, "--output", self.output.name, "--force")
        self.cli(*args, status=1, diagnostic="semantic error: monitoring.operations[2].id:")
        self.assertFalse(self.output.exists())
        self.output.write_bytes(b"keep this output")
        self.cli(*args, status=1, diagnostic="semantic error: monitoring.operations[2].id:")
        self.assertEqual(self.output.read_bytes(), b"keep this output")
        self.assertEqual(set(self.scratch.iterdir()), {self.source, self.output})

    def test_failed_publication_cleans_temp_and_preserves_output(self):
        self.output.write_bytes(b"original")
        with patch.object(Path, "replace", side_effect=PermissionError(13, "simulated publication failure")):
            with self.assertRaisesRegex(ConfigError, "output file error:.*simulated publication failure"):
                write_output(self.source, self.output, GOLDEN, force=True)
        self.assertEqual(self.output.read_bytes(), b"original")
        self.assertEqual(set(self.scratch.iterdir()), {self.source, self.output})

    def test_generate_deterministic_bytes_in_different_directories(self):
        with tempfile.TemporaryDirectory(prefix="i2c other directory ") as alternate:
            other = Path(alternate)
            same = other / "same input.json"
            same.write_bytes(self.source.read_bytes())
            self.cli("generate", same, "--output", other / "first.vhd", cwd=other)

            variant = json.loads(self.source.read_bytes())
            variant["devices"]["adc"].update(address=72, address_byte_order="lsb_first")
            variant["devices"]["pll"].update(address="0X0068", data_byte_order="lsb_first")
            variant["configuration"][0].update(register="0X5", value=4660)
            variant["configuration"][1].update(register="0x06", value="0X3456")
            variant["configuration"][2].update(register=16, expected=1, mask="0X01")
            variant["monitoring"]["operations"][0]["register"] = "0X0003"
            same.write_bytes(json.dumps(variant, sort_keys=True, indent=4).encode("utf-8") + b"\n\t ")
            self.cli("generate", same.name, "--output", other / "second.vhd", cwd=other)
            self.cli("generate", self.source.name, "--output", self.output.name)
            data = self.output.read_bytes()
            self.assertEqual(data, (other / "first.vhd").read_bytes())
            self.assertEqual(data, (other / "second.vhd").read_bytes())
            self.assertEqual(data, GOLDEN.encode("utf-8"))
            self.assertFalse(data.startswith(b"\xef\xbb\xbf"))
            self.assertNotIn(b"\r", data)
            self.assertTrue(data.endswith(b"\n"))
            self.assertNotIn(os.fsencode(self.scratch), data)
            self.assertNotIn(os.fsencode(other), data)
            self.assertNotRegex(data, rb"\d{4}-\d{2}-\d{2}")
            self.assertTrue(all(line == line.rstrip() for line in data.splitlines()))
            self.assertEqual(self.cli("inspect", same.name, cwd=other), self.cli("inspect", self.source.name))


if __name__ == "__main__":
    unittest.main()
