#!/usr/bin/env bash
# Copyright 2026 LogiMentor Srl
# SPDX-License-Identifier: Apache-2.0

set -euo pipefail

ghdl_bin=${GHDL:-ghdl}
stop_time=200ms

usage() {
  printf '%s\n' "Usage: run_ghdl.sh [--stop-time <GHDL time>]" >&2
}

while (($# > 0)); do
  case "$1" in
    --stop-time)
      if (($# < 2)); then
        usage
        exit 2
      fi
      stop_time=$2
      shift 2
      ;;
    *)
      usage
      exit 2
      ;;
  esac
done

script_dir=$(CDPATH= cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)
repo_root=$(CDPATH= cd -- "$script_dir/.." && pwd)
work_root=$(mktemp -d "${TMPDIR:-/tmp}/lm_i2c-ghdl.XXXXXX")
rtl_work="$work_root/rtl-93"
sim_work="$work_root/sim-08"

cleanup() {
  rm -rf -- "$work_root"
}
trap cleanup EXIT

mkdir -p -- "$rtl_work" "$sim_work"

master_rtl="$repo_root/src/lm_i2c_master.vhd"
target_rtl="$repo_root/src/lm_i2c_target.vhd"
master_tb="$script_dir/tb_lm_i2c_master.vhd"
master_reset_tb="$script_dir/tb_lm_i2c_master_reset.vhd"
master_invalid_tb="$script_dir/tb_lm_i2c_master_invalid.vhd"
master_robust_tb="$script_dir/tb_lm_i2c_master_robust.vhd"
multi_tb="$script_dir/tb_lm_i2c_multi.vhd"
pullup_tb="$script_dir/tb_lm_i2c_pullup.vhd"
recovery_tb="$script_dir/tb_lm_i2c_recovery.vhd"
target_tb="$script_dir/tb_lm_i2c_target.vhd"
target_reset_tb="$script_dir/tb_lm_i2c_target_reset.vhd"
target_invalid_tb="$script_dir/tb_lm_i2c_target_invalid.vhd"
master_marker="lm_i2c_master self-check passed"
robust_marker="lm_i2c_master robustness self-check passed"
multi_marker="lm_i2c multi-controller self-check passed"
target_marker="lm_i2c_target functional self-check passed"

sequencer_rtl=(
  "$repo_root/src/lm_i2c_seq_pkg.vhd"
  "$repo_root/src/lm_i2c_sequencer.vhd"
  "$repo_root/examples/sequencer/example_program_pkg.vhd"
  "$repo_root/examples/sequencer/example_sequencer.vhd"
)
sequencer_tests=(
  "$script_dir/i2c_seq_register_model.vhd"
  "$script_dir/tb_lm_i2c_sequencer.vhd"
  "$script_dir/tb_lm_i2c_seq_bus.vhd"
  "$script_dir/tb_lm_i2c_seq_invalid.vhd"
  "$script_dir/tb_lm_i2c_seq_timer.vhd"
)

cd -- "$work_root"

run_with_marker() {
  marker=$1
  output_file=$2
  shift 2

  set +e
  "$@" >"$output_file" 2>&1
  simulator_status=$?
  set -e
  cat -- "$output_file"

  if ((simulator_status != 0)); then
    return "$simulator_status"
  fi

  marker_count=$(
    { grep -F -o -- "$marker" "$output_file" || true; } | wc -l
  )
  if ((marker_count != 1)); then
    printf 'Expected exactly one success marker: %s\n' "$marker" >&2
    return 1
  fi
}

run_expected_failure() {
  expected=$1
  output_file=$2
  shift 2

  set +e
  "$@" >"$output_file" 2>&1
  simulator_status=$?
  set -e
  cat -- "$output_file"

  if ((simulator_status == 0)); then
    printf '%s\n' "Invalid generic configuration was unexpectedly accepted." >&2
    return 1
  fi
  if ! grep -F -- "$expected" "$output_file" >/dev/null; then
    printf '%s\n' "Invalid generic check failed for an unexpected reason." >&2
    return 1
  fi
}

"$ghdl_bin" -a --std=93 --workdir="$rtl_work" \
  "$master_rtl" "$target_rtl" "${sequencer_rtl[@]}"
"$ghdl_bin" --synth --std=93 --workdir="$rtl_work" \
  -gg_clk_freq_hz=50000000 \
  -gg_i2c_freq_hz=400000 \
  lm_i2c_master \
  >"$work_root/master-synthesis.txt"
"$ghdl_bin" --synth --std=93 --workdir="$rtl_work" \
  -gg_clk_freq_hz=50000000 \
  -gg_i2c_freq_hz=400000 \
  lm_i2c_target \
  >"$work_root/target-synthesis.txt"
"$ghdl_bin" --synth --std=93 --workdir="$rtl_work" example_sequencer \
  >"$work_root/sequencer-synthesis.txt"

"$ghdl_bin" -a --std=08 --workdir="$sim_work" \
  "$master_rtl" "$target_rtl" "${sequencer_rtl[@]}" \
  "$master_tb" "$master_reset_tb" "$master_invalid_tb" \
  "$master_robust_tb" "$multi_tb" "$pullup_tb" "$recovery_tb" \
  "$target_tb" "$target_reset_tb" "$target_invalid_tb" "${sequencer_tests[@]}"
"$ghdl_bin" -e --std=08 --workdir="$sim_work" tb_lm_i2c_master
"$ghdl_bin" -e --std=08 --workdir="$sim_work" tb_lm_i2c_master_reset
"$ghdl_bin" -e --std=08 --workdir="$sim_work" tb_lm_i2c_master_invalid
"$ghdl_bin" -e --std=08 --workdir="$sim_work" tb_lm_i2c_master_robust
"$ghdl_bin" -e --std=08 --workdir="$sim_work" tb_lm_i2c_multi
"$ghdl_bin" -e --std=08 --workdir="$sim_work" tb_lm_i2c_pullup
"$ghdl_bin" -e --std=08 --workdir="$sim_work" tb_lm_i2c_recovery
"$ghdl_bin" -e --std=08 --workdir="$sim_work" tb_lm_i2c_target
"$ghdl_bin" -e --std=08 --workdir="$sim_work" tb_lm_i2c_target_reset
"$ghdl_bin" -e --std=08 --workdir="$sim_work" tb_lm_i2c_target_invalid

for top in tb_lm_i2c_sequencer tb_lm_i2c_seq_bus tb_lm_i2c_seq_invalid tb_lm_i2c_seq_timer; do
  "$ghdl_bin" -e --std=08 --workdir="$sim_work" "$top"
done

config_index=0
for config in \
  "10000000 50000" \
  "10000000 100000" \
  "12000000 100000" \
  "10000000 137000" \
  "10000000 200000" \
  "10000000 333000" \
  "10000000 400000" \
  "50000000 400000"; do
  read -r clock_hz bus_hz <<<"$config"
  printf 'Running clk=%s Hz, scl=%s Hz\n' "$clock_hz" "$bus_hz"
  output_file="$work_root/main-$config_index.txt"
  run_with_marker "$master_marker" "$output_file" \
    "$ghdl_bin" -r --std=08 --workdir="$sim_work" tb_lm_i2c_master \
    -gg_clk_freq_hz="$clock_hz" \
    -gg_i2c_freq_hz="$bus_hz" \
    --assert-level=error \
    --stop-time="$stop_time"
  config_index=$((config_index + 1))
done

for reset_case in {0..14}; do
  reset_marker="lm_i2c_master reset case passed: $reset_case"
  printf 'Running reset case %s\n' "$reset_case"
  run_with_marker "$reset_marker" "$work_root/reset-$reset_case.txt" \
    "$ghdl_bin" -r --std=08 --workdir="$sim_work" \
    tb_lm_i2c_master_reset \
    -gg_reset_case="$reset_case" \
    --assert-level=error \
    --stop-time="$stop_time"
done

# Case, clock Hz, SCL Hz, data setup ns, SDA fall delay ns, SCL rise delay ns,
# and optionally g_single_controller, which is false when omitted.
robust_cases=(
  "0 50000000 400000 100 0 0"
  "0 10000000 100000 100 0 0"
  "0 2000000 200000 100 0 0"
  "1 50000000 400000 100 0 0"
  "1 10000000 100000 100 0 0"
  "1 2000000 200000 100 0 0"
  "2 50000000 400000 100 0 0"
  "2 10000000 100000 100 0 0"
  "2 2000000 200000 100 0 0"
  "3 50000000 400000 100 0 0"
  "3 10000000 100000 100 0 0"
  "3 2000000 200000 100 0 0"
  "7 50000000 100000 100 0 0"
  "7 10000000 100000 100 0 0"
  "7 10000000 200000 100 0 0"
  "8 50000000 100000 100 0 0"
  "8 10000000 100000 100 0 0"
  "8 10000000 200000 100 0 0"
  "9 50000000 100000 100 0 0"
  "9 10000000 100000 100 0 0"
  "9 10000000 200000 100 0 0"
  "4 1000000 100000 250 0 0"
  "4 2000000 200000 100 0 0"
  "4 2000000 200000 440 0 0"
  "4 4000000 200000 100 0 0"
  "4 6000000 200000 100 0 0"
  "4 8000000 200000 100 0 0"
  "4 10000000 200000 100 0 0"
  "0 250001 30000 100 0 0"
  "4 250001 30000 250 0 0"
  "5 250001 30000 100 0 0"
  "0 1666667 200000 100 0 0"
  "4 1666667 200000 100 0 0"
  "5 1666667 200000 100 0 0"
  "6 50000000 400000 100 20 50"
  "6 50000000 400000 100 200 50"
  "6 50000000 400000 100 300 50"
  "2 10000000 100000 100 0 0 true"
  "3 10000000 100000 100 0 0 true"
  "4 2000000 200000 100 0 0 true"
  "5 1666667 200000 100 0 0 true"
  "6 50000000 400000 100 300 50 true"
  "7 10000000 200000 100 0 0 true"
  "8 10000000 200000 100 0 0 true"
  "9 10000000 200000 100 0 0 true"
  "10 10000000 100000 100 0 0"
  "10 50000000 100000 100 0 0"
  "10 50000000 400000 100 0 0"
  "10 10000000 100000 100 0 0 true"
  "10 50000000 100000 100 0 0 true"
  "10 50000000 400000 100 0 0 true"
  "11 50000000 400000 100 0 0"
  "11 10000000 400000 100 0 0"
  "12 50000000 400000 100 0 0"
  "12 10000000 100000 100 0 0"
  "11 50000000 400000 100 0 0 true"
  "11 10000000 400000 100 0 0 true"
  "12 50000000 400000 100 0 0 true"
  "12 10000000 100000 100 0 0 true"
  # End of robustness cases
)
for robust_index in "${!robust_cases[@]}"; do
  read -r robust_case clock_hz bus_hz setup_ns fall_ns rise_ns single \
    <<<"${robust_cases[$robust_index]}"
  printf 'Running robustness case %s\n' "${robust_cases[$robust_index]}"
  run_with_marker "$robust_marker" "$work_root/robust-$robust_index.txt" \
    "$ghdl_bin" -r --std=08 --workdir="$sim_work" tb_lm_i2c_master_robust \
    -gg_case="$robust_case" \
    -gg_clk_freq_hz="$clock_hz" \
    -gg_i2c_freq_hz="$bus_hz" \
    -gg_data_setup_ns="$setup_ns" \
    -gg_sda_fall_ns="$fall_ns" \
    -gg_scl_rise_ns="$rise_ns" \
    -gg_single_controller="${single:-false}" \
    --assert-level=error \
    --stop-time="$stop_time"
done

# Clock Hz and SCL Hz of controller 0, then of controller 1.
multi_configs=(
  "50000000 100000 50000000 100000"
  "10000000 100000 10000000 100000"
  "10000000 200000 10000000 400000"
  "10000000 100000 10000000 400000"
  "10000000 400000 10000000 100000"
  "50000000 400000 12000000 137000"
  "2307693 200000 10000000 361000"
  "640000 50000 10000000 93000"
)
for multi_index in "${!multi_configs[@]}"; do
  read -r clock_0_hz bus_0_hz clock_1_hz bus_1_hz \
    <<<"${multi_configs[$multi_index]}"
  for multi_case in {0..9}; do
    printf 'Running multi-controller case %s: %s\n' \
      "$multi_case" "${multi_configs[$multi_index]}"
    run_with_marker "$multi_marker" \
      "$work_root/multi-$multi_index-$multi_case.txt" \
      "$ghdl_bin" -r --std=08 --workdir="$sim_work" tb_lm_i2c_multi \
      -gg_case="$multi_case" \
      -gg_clk_0_hz="$clock_0_hz" \
      -gg_i2c_0_hz="$bus_0_hz" \
      -gg_clk_1_hz="$clock_1_hz" \
      -gg_i2c_1_hz="$bus_1_hz" \
      --assert-level=error \
      --stop-time="$stop_time"
  done
done

# START request of controller 1 swept in steps of tHD;STA / 24. The last field
# lengthens its clock period in ppm. Zero runs the exact shared-bus minima:
# Fast-mode, Standard-mode, and Standard-mode next to a Fast-mode controller.
late_start_configs=(
  "10000000 400000 4000000 200000 3000"
  "10000000 400000 3333334 400000 3000"
  "10000000 100000 640000 50000 3000"
  "10000000 400000 3333334 400000 0"
  "10000000 100000 638298 50000 0"
  "10000000 400000 3333334 100000 0"
)
for late_index in "${!late_start_configs[@]}"; do
  read -r clock_0_hz bus_0_hz clock_1_hz bus_1_hz skew_ppm \
    <<<"${late_start_configs[$late_index]}"
  printf 'Running multi-controller case 10: %s\n' \
    "${late_start_configs[$late_index]}"
  run_with_marker "$multi_marker" "$work_root/multi-late-$late_index.txt" \
    "$ghdl_bin" -r --std=08 --workdir="$sim_work" tb_lm_i2c_multi \
    -gg_case=10 \
    -gg_clk_0_hz="$clock_0_hz" \
    -gg_i2c_0_hz="$bus_0_hz" \
    -gg_clk_1_hz="$clock_1_hz" \
    -gg_i2c_1_hz="$bus_1_hz" \
    -gg_clk_1_skew_ppm="$skew_ppm" \
    -gg_iterations=72 \
    --assert-level=error \
    --stop-time="$stop_time"
done

run_with_marker "lm_i2c weak pull-up self-check passed" \
  "$work_root/pullup.txt" \
  "$ghdl_bin" -r --std=08 --workdir="$sim_work" tb_lm_i2c_pullup \
  --assert-level=error \
  --stop-time="$stop_time"

# Clock Hz, SCL Hz, whether a sequencer issues the commands, and
# g_single_controller.
recovery_configs=(
  "10000000 400000 false false"
  "50000000 100000 false false"
  "10000000 400000 true false"
  "10000000 400000 false true"
  "50000000 100000 false true"
  "10000000 400000 true true"
)
for recovery_index in "${!recovery_configs[@]}"; do
  read -r clock_hz bus_hz with_sequencer single \
    <<<"${recovery_configs[$recovery_index]}"
  for recovery_case in {0..7}; do
    printf 'Running recovery case %s: %s\n' \
      "$recovery_case" "${recovery_configs[$recovery_index]}"
    run_with_marker "lm_i2c recovery self-check passed" \
      "$work_root/recovery-$recovery_index-$recovery_case.txt" \
      "$ghdl_bin" -r --std=08 --workdir="$sim_work" tb_lm_i2c_recovery \
      -gg_case="$recovery_case" \
      -gg_sequencer="$with_sequencer" \
      -gg_single_controller="$single" \
      -gg_clk_freq_hz="$clock_hz" \
      -gg_i2c_freq_hz="$bus_hz" \
      --assert-level=error \
      --stop-time="$stop_time"
  done
done

config_index=0
for config in \
  "10000000 50000 50000" \
  "10000000 100000 100000" \
  "10000000 137000 137000" \
  "10000000 200000 200000" \
  "10000000 333000 333000" \
  "10000000 400000 400000" \
  "25000000 400000 400000" \
  "50000000 400000 400000" \
  "851064 100000 100000" \
  "3076924 333000 333000" \
  "3200000 400000 400000" \
  "10000000 400000 50000" \
  "10000000 400000 10000" \
  "10000000 100000 25000"; do
  read -r clock_hz maximum_hz actual_hz <<<"$config"
  printf 'Running target clk=%s Hz, maximum=%s Hz, actual=%s Hz\n' \
    "$clock_hz" "$maximum_hz" "$actual_hz"
  output_file="$work_root/target-main-$config_index.txt"
  run_with_marker "$target_marker" "$output_file" \
    "$ghdl_bin" -r --std=08 --workdir="$sim_work" tb_lm_i2c_target \
    -gg_clk_freq_hz="$clock_hz" \
    -gg_i2c_freq_hz="$maximum_hz" \
    -gg_actual_i2c_freq_hz="$actual_hz" \
    --assert-level=error \
    --stop-time="$stop_time"
  config_index=$((config_index + 1))
done

for reset_case in {0..7}; do
  reset_marker="lm_i2c_target reset case passed: $reset_case"
  printf 'Running target reset case %s\n' "$reset_case"
  run_with_marker "$reset_marker" "$work_root/target-reset-$reset_case.txt" \
    "$ghdl_bin" -r --std=08 --workdir="$sim_work" \
    tb_lm_i2c_target_reset \
    -gg_reset_case="$reset_case" \
    --assert-level=error \
    --stop-time="$stop_time"
done

run_expected_failure \
  "g_i2c_freq_hz must not exceed 400 kHz" \
  "$work_root/invalid-frequency.txt" \
  "$ghdl_bin" -r --std=08 --workdir="$sim_work" \
  tb_lm_i2c_master_invalid \
  -gg_clk_freq_hz=10000000 \
  -gg_i2c_freq_hz=400001 \
  --assert-level=error

run_expected_failure \
  "g_clk_freq_hz must be at least eight times g_i2c_freq_hz" \
  "$work_root/invalid-ratio.txt" \
  "$ghdl_bin" -r --std=08 --workdir="$sim_work" \
  tb_lm_i2c_master_invalid \
  -gg_clk_freq_hz=700000 \
  -gg_i2c_freq_hz=100000 \
  --assert-level=error

# Highest rejected clock in each mode. The robustness cases run the lowest
# accepted clock, 1 Hz above, with STOP detection and complete transfers.
run_expected_failure \
  "system clock is too slow for stable-HIGH START/STOP detection" \
  "$work_root/invalid-standard-stable-high.txt" \
  "$ghdl_bin" -r --std=08 --workdir="$sim_work" \
  tb_lm_i2c_master_invalid \
  -gg_clk_freq_hz=250000 \
  -gg_i2c_freq_hz=30000 \
  --assert-level=error

run_expected_failure \
  "system clock is too slow for stable-HIGH START/STOP detection" \
  "$work_root/invalid-fast-stable-high.txt" \
  "$ghdl_bin" -r --std=08 --workdir="$sim_work" \
  tb_lm_i2c_master_invalid \
  -gg_clk_freq_hz=1666666 \
  -gg_i2c_freq_hz=200000 \
  --assert-level=error

run_expected_failure \
  "g_i2c_freq_hz must not exceed 400 kHz" \
  "$work_root/target-invalid-frequency.txt" \
  "$ghdl_bin" -r --std=08 --workdir="$sim_work" \
  tb_lm_i2c_target_invalid \
  -gg_clk_freq_hz=10000000 \
  -gg_i2c_freq_hz=400001 \
  --assert-level=error

run_expected_failure \
  "g_clk_freq_hz must be at least eight times g_i2c_freq_hz" \
  "$work_root/target-invalid-ratio.txt" \
  "$ghdl_bin" -r --std=08 --workdir="$sim_work" \
  tb_lm_i2c_target_invalid \
  -gg_clk_freq_hz=700000 \
  -gg_i2c_freq_hz=100000 \
  --assert-level=error

# These pairs bracket the stable-HIGH detector limits. At each upper point,
# reaching the later takeover assertion proves the detector assertion passed.
run_expected_failure \
  "system clock is too slow for stable-HIGH START/STOP detection" \
  "$work_root/target-invalid-standard-stable-high.txt" \
  "$ghdl_bin" -r --std=08 --workdir="$sim_work" \
  tb_lm_i2c_target_invalid \
  -gg_clk_freq_hz=250000 \
  -gg_i2c_freq_hz=30000 \
  --assert-level=error

run_expected_failure \
  "system clock is too slow for synchronized target SCL takeover" \
  "$work_root/target-standard-stable-high-pass.txt" \
  "$ghdl_bin" -r --std=08 --workdir="$sim_work" \
  tb_lm_i2c_target_invalid \
  -gg_clk_freq_hz=250001 \
  -gg_i2c_freq_hz=30000 \
  --assert-level=error

run_expected_failure \
  "system clock is too slow for stable-HIGH START/STOP detection" \
  "$work_root/target-invalid-fast-stable-high.txt" \
  "$ghdl_bin" -r --std=08 --workdir="$sim_work" \
  tb_lm_i2c_target_invalid \
  -gg_clk_freq_hz=1666666 \
  -gg_i2c_freq_hz=200000 \
  --assert-level=error

run_expected_failure \
  "system clock is too slow for synchronized target SCL takeover" \
  "$work_root/target-fast-stable-high-pass.txt" \
  "$ghdl_bin" -r --std=08 --workdir="$sim_work" \
  tb_lm_i2c_target_invalid \
  -gg_clk_freq_hz=1666667 \
  -gg_i2c_freq_hz=200000 \
  --assert-level=error

run_expected_failure \
  "system clock is too slow for synchronized target SCL takeover" \
  "$work_root/target-invalid-standard-takeover.txt" \
  "$ghdl_bin" -r --std=08 --workdir="$sim_work" \
  tb_lm_i2c_target_invalid \
  -gg_clk_freq_hz=851063 \
  -gg_i2c_freq_hz=100000 \
  --assert-level=error

run_expected_failure \
  "system clock is too slow for synchronized target SCL takeover" \
  "$work_root/target-invalid-fast-takeover.txt" \
  "$ghdl_bin" -r --std=08 --workdir="$sim_work" \
  tb_lm_i2c_target_invalid \
  -gg_clk_freq_hz=3076923 \
  -gg_i2c_freq_hz=333000 \
  --assert-level=error

for seq_case in {0..18} {20..40}; do
  printf 'Running sequencer command case %s\n' "$seq_case"
  run_with_marker "lm_i2c_sequencer command self-check passed" "$work_root/seq-command-$seq_case.txt" \
    "$ghdl_bin" -r --std=08 --workdir="$sim_work" tb_lm_i2c_sequencer \
    -gg_case="$seq_case" --assert-level=error --stop-time="$stop_time"
done

for bus_case in {0..6}; do
  printf 'Running sequencer bus case %s\n' "$bus_case"
  run_with_marker "lm_i2c_sequencer bus self-check passed" "$work_root/seq-bus-$bus_case.txt" \
    "$ghdl_bin" -r --std=08 --workdir="$sim_work" tb_lm_i2c_seq_bus \
    -gg_case="$bus_case" --assert-level=error --stop-time="$stop_time"
done

for config in "10000000 3" "50000000 3" "100000000 3" "12345679 3" "10000000 100"; do
  read -r clock_hz delay_ms <<<"$config"
  run_with_marker "lm_i2c_sequencer timer self-check passed" "$work_root/seq-timer-$clock_hz-$delay_ms.txt" \
    "$ghdl_bin" -r --std=08 --workdir="$sim_work" tb_lm_i2c_seq_timer \
    -gg_clock_hz="$clock_hz" -gg_delay_ms="$delay_ms" --assert-level=error --stop-time="$stop_time"
done

seq_invalid_messages=(
  "sequencer program is empty"
  "sequencer program must have ascending indices"
  "sequencer program must have ascending indices"
  "sequencer program must have ascending indices"
  "sequencer requires an ordinary 7-bit device address"
  "sequencer requires an ordinary 7-bit device address"
  "sequencer register address does not fit its width"
  "sequencer value does not fit its width"
  "sequencer value does not fit its width"
  "sequencer mask must be nonzero and fit its width"
  "sequencer mask must be nonzero and fit its width"
  "sequencer poll interval and timeout must be positive"
  "sequencer poll interval and timeout must be positive"
  "sequencer LOOP_END requires LOOP_BEGIN"
  "sequencer nested LOOP_BEGIN"
  "sequencer instruction after terminal opcode"
  "sequencer instruction after terminal opcode"
  "sequencer program requires CONFIG_DONE"
  "sequencer has more than one CONFIG_DONE"
  "sequencer LOOP_BEGIN must follow CONFIG_DONE"
  "sequencer program must end with END_PROGRAM or LOOP_END"
  "sequencer periodic program must end with LOOP_END"
  "sequencer loop interval must be positive"
  "sequencer monitoring body is empty"
  "sequencer monitoring body requires register instructions"
  "sequencer value does not fit its width"
)
for invalid_case in "${!seq_invalid_messages[@]}"; do
  printf 'Running sequencer invalid-program case %s\n' "$invalid_case"
  run_expected_failure "${seq_invalid_messages[$invalid_case]}" "$work_root/seq-invalid-$invalid_case.txt" \
    "$ghdl_bin" -r --std=08 --workdir="$sim_work" tb_lm_i2c_seq_invalid \
    -gg_case="$invalid_case" --assert-level=error
done

printf '%s\n' \
  "All I2C regressions, VHDL-93 analysis, and synthesis checks passed."
