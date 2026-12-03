#!/usr/bin/env python3
# Copyright 2026 LogiMentor Srl
# SPDX-License-Identifier: Apache-2.0

"""Run the generator unit tests, VHDL-93 synthesis, and resolved-bus tests."""

import argparse
import os
import re
import shutil
import subprocess
import sys
import tempfile
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
SIM = ROOT / "sim"
MARKER = "JSON-generated I2C bus self-check passed"
VHDL_NON_CODE = re.compile(
    r"--[^\r\n]*"
    r'|"(?:[^"\r\n]|"")*"|%(?:[^%\r\n]|%%)*%'
    r"|\\(?:[^\\\r\n]|\\\\)*\\(?:\s*'(?=\s*\())?"
    # Consume the tick of a qualified expression before looking for a character literal.
    r"|\b[A-Za-z]\w*\s*'(?=\s*\()|'[^\r\n]'"
)


def run(arguments, directory, *, stdout_only=False):
    result = subprocess.run(
        arguments, cwd=directory, stdout=subprocess.PIPE,
        stderr=subprocess.PIPE if stdout_only else subprocess.STDOUT,
        encoding="utf-8", errors="replace", timeout=120, check=False,
    )
    if result.returncode:
        print(result.stdout + (result.stderr or ""), end="", file=sys.stderr)
        raise RuntimeError(f"{Path(arguments[0]).name} exited with status {result.returncode}")
    return result.stdout


def verify_synthesis(netlist: str) -> None:
    source = VHDL_NON_CODE.sub(" ", netlist)
    # Exponentiation and inequality are distinct tokens.
    if re.search(r"(?<!\*)\*(?!\*)|/(?![=])", source):
        raise RuntimeError("runtime multiplication or division in the synthesized top")
    clocks = set(re.findall(r"rising_edge\s*\(\s*(\w+)", source, re.IGNORECASE))
    if clocks != {"clk_i"}:
        raise RuntimeError(f"expected only clk_i clocked logic, found {sorted(clocks)}")


def regression(ghdl: str, scratch: Path) -> None:
    print(run([sys.executable, "-B", "-m", "unittest", "discover", "-s", "tools",
               "-p", "test_gen_i2c_config.py"], ROOT), end="")
    print(run([sys.executable, "-B", "-m", "unittest", "discover", "-s", "sim",
               "-p", "test_run_config_regression.py"], ROOT), end="")
    generator = ROOT / "tools/gen_i2c_config.py"
    packages = []
    for source in (ROOT / "examples/config/board_config.json", SIM / "generated_config.json",
                   SIM / "generated_timeout.json", SIM / "generated_msb.json"):
        package = scratch / f"{source.stem}_pkg.vhd"
        print(run([sys.executable, str(generator), "generate", str(source), "--output", str(package)], scratch), end="")
        packages.append(str(package))

    rtl = [str(ROOT / "src" / name) for name in (
        "lm_i2c_seq_pkg.vhd", "lm_i2c_sequencer.vhd", "lm_i2c_master.vhd", "lm_i2c_target.vhd",
    )]
    top = str(SIM / "generated_config_top.vhd")
    run([ghdl, "-a", "--std=93", *rtl, *packages, top], scratch)
    print("VHDL-93 analysis passed for all four generated packages.")
    # GHDL writes diagnostics with filesystem paths to stderr and VHDL to stdout.
    netlist = run([ghdl, "--synth", "--std=93", "generated_config_top"], scratch, stdout_only=True)
    verify_synthesis(netlist)
    print("VHDL-93 synthesis passed. The netlist text shows only clk_i rising edges "
          "and no multiply or divide operators.")

    tb = "tb_lm_i2c_generated"
    run([ghdl, "-a", "--std=08", *rtl, *packages, top, str(SIM / f"{tb}.vhd")], scratch)
    run([ghdl, "-e", "--std=08", tb], scratch)
    for case_number, description in enumerate((
        "periodic success", "automatic VERIFY failure", "poll timeout", "16-bit MSB-first write and verify",
    )):
        print(f"Running JSON-generated bus case {case_number} ({description})", flush=True)
        output = run([ghdl, "-r", "--std=08", tb, f"-gg_case={case_number}",
                      "--assert-level=error", "--stop-time=20ms"], scratch)
        print(output, end="")
        if output.count(MARKER) != 1:
            raise RuntimeError(f"expected exactly one literal success marker in bus case {case_number}")


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--ghdl", default=os.environ.get("GHDL", "ghdl"), help="path to the GHDL executable")
    args = parser.parse_args()
    ghdl = shutil.which(args.ghdl)
    if ghdl is None:
        parser.exit(1, "GHDL is required for the generator regression. Put it on PATH or specify --ghdl.\n")
    try:
        with tempfile.TemporaryDirectory(prefix="lm i2c config ") as directory:
            regression(str(Path(ghdl).resolve()), Path(directory))
    except (OSError, RuntimeError, subprocess.TimeoutExpired) as error:
        print(f"Generator regression failed: {error}", file=sys.stderr)
        return 1
    print("Generator regression passed. Temporary VHDL and GHDL artifacts removed.")
    return 0


if __name__ == "__main__":
    sys.exit(main())
