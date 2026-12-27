# Copyright 2026 LogiMentor Srl
# SPDX-License-Identifier: Apache-2.0

[CmdletBinding()]
param(
  [string]$Ghdl = "ghdl",
  [string]$StopTime = "200ms"
)

$ErrorActionPreference = "Stop"
if (Test-Path variable:PSNativeCommandUseErrorActionPreference) {
  $PSNativeCommandUseErrorActionPreference = $false
}

$repoRoot = Split-Path -Parent $PSScriptRoot
$workRoot = Join-Path (
  [IO.Path]::GetTempPath()
) ("lm_i2c-ghdl-" + [guid]::NewGuid().ToString("N"))
$rtlWork = Join-Path $workRoot "rtl-93"
$simWork = Join-Path $workRoot "sim-08"
$utf8NoBom = New-Object System.Text.UTF8Encoding($false)
$locationPushed = $false

function Invoke-GhdlCapture {
  param(
    [Parameter(Mandatory = $true)]
    [string[]]$Arguments
  )

  $savedPreference = $ErrorActionPreference
  try {
    $ErrorActionPreference = "Continue"
    $output = @(& $Ghdl @Arguments 2>&1)
    $exitCode = $LASTEXITCODE
  }
  finally {
    $ErrorActionPreference = $savedPreference
  }

  return [pscustomobject]@{
    ExitCode = $exitCode
    Output = $output
  }
}

function Invoke-Ghdl {
  param(
    [Parameter(Mandatory = $true)]
    [string[]]$Arguments
  )

  $result = Invoke-GhdlCapture -Arguments $Arguments
  $result.Output | ForEach-Object { Write-Host $_ }
  if ($result.ExitCode -ne 0) {
    exit $result.ExitCode
  }
}

function Invoke-GhdlWithMarker {
  param(
    [Parameter(Mandatory = $true)]
    [string]$Marker,

    [Parameter(Mandatory = $true)]
    [string]$OutputFile,

    [Parameter(Mandatory = $true)]
    [string[]]$Arguments
  )

  $result = Invoke-GhdlCapture -Arguments $Arguments
  $text = ($result.Output | Out-String)
  [IO.File]::WriteAllText($OutputFile, $text, $utf8NoBom)
  $result.Output | ForEach-Object { Write-Host $_ }

  if ($result.ExitCode -ne 0) {
    exit $result.ExitCode
  }

  $markerCount = [regex]::Matches(
    $text,
    [regex]::Escape($Marker)
  ).Count
  if ($markerCount -ne 1) {
    [Console]::Error.WriteLine(
      "Expected exactly one success marker: $Marker"
    )
    exit 1
  }
}

function Invoke-GhdlExpectedFailure {
  param(
    [Parameter(Mandatory = $true)]
    [string]$Expected,

    [Parameter(Mandatory = $true)]
    [string]$OutputFile,

    [Parameter(Mandatory = $true)]
    [string[]]$Arguments
  )

  $result = Invoke-GhdlCapture -Arguments $Arguments
  $text = ($result.Output | Out-String)
  [IO.File]::WriteAllText($OutputFile, $text, $utf8NoBom)
  $result.Output | ForEach-Object { Write-Host $_ }

  if ($result.ExitCode -eq 0) {
    [Console]::Error.WriteLine(
      "Invalid generic configuration was unexpectedly accepted."
    )
    exit 1
  }
  if (-not $text.Contains($Expected)) {
    [Console]::Error.WriteLine(
      "Invalid generic check failed for an unexpected reason."
    )
    exit 1
  }
}

New-Item -ItemType Directory -Path $rtlWork -Force | Out-Null
New-Item -ItemType Directory -Path $simWork -Force | Out-Null

try {
  Push-Location $workRoot
  $locationPushed = $true

  $masterRtl = Join-Path $repoRoot "src/lm_i2c_master.vhd"
  $targetRtl = Join-Path $repoRoot "src/lm_i2c_target.vhd"
  $masterTb = Join-Path $PSScriptRoot "tb_lm_i2c_master.vhd"
  $masterResetTb = Join-Path $PSScriptRoot "tb_lm_i2c_master_reset.vhd"
  $masterInvalidTb = Join-Path $PSScriptRoot "tb_lm_i2c_master_invalid.vhd"
  $masterRobustTb = Join-Path $PSScriptRoot "tb_lm_i2c_master_robust.vhd"
  $multiTb = Join-Path $PSScriptRoot "tb_lm_i2c_multi.vhd"
  $pullupTb = Join-Path $PSScriptRoot "tb_lm_i2c_pullup.vhd"
  $recoveryTb = Join-Path $PSScriptRoot "tb_lm_i2c_recovery.vhd"
  $targetTb = Join-Path $PSScriptRoot "tb_lm_i2c_target.vhd"
  $targetResetTb = Join-Path $PSScriptRoot "tb_lm_i2c_target_reset.vhd"
  $targetInvalidTb = Join-Path $PSScriptRoot "tb_lm_i2c_target_invalid.vhd"
  $masterMarker = "lm_i2c_master self-check passed"
  $robustMarker = "lm_i2c_master robustness self-check passed"
  $multiMarker = "lm_i2c multi-controller self-check passed"
  $targetMarker = "lm_i2c_target functional self-check passed"

  $sequencerRtl = @(
    (Join-Path $repoRoot "src/lm_i2c_seq_pkg.vhd")
    (Join-Path $repoRoot "src/lm_i2c_sequencer.vhd")
    (Join-Path $repoRoot "examples/sequencer/example_program_pkg.vhd")
    (Join-Path $repoRoot "examples/sequencer/example_sequencer.vhd")
  )
  $sequencerTests = @(
    (Join-Path $PSScriptRoot "i2c_seq_register_model.vhd")
    (Join-Path $PSScriptRoot "tb_lm_i2c_sequencer.vhd")
    (Join-Path $PSScriptRoot "tb_lm_i2c_seq_bus.vhd")
    (Join-Path $PSScriptRoot "tb_lm_i2c_seq_invalid.vhd")
    (Join-Path $PSScriptRoot "tb_lm_i2c_seq_timer.vhd")
  )

  Invoke-Ghdl (@(
    "-a",
    "--std=93",
    "--workdir=$rtlWork",
    $masterRtl,
    $targetRtl
  ) + $sequencerRtl)
  $masterSynthesisResult = Invoke-GhdlCapture -Arguments @(
    "--synth",
    "--std=93",
    "--workdir=$rtlWork",
    "-gg_clk_freq_hz=50000000",
    "-gg_i2c_freq_hz=400000",
    "lm_i2c_master"
  )
  [IO.File]::WriteAllText(
    (Join-Path $workRoot "master-synthesis.txt"),
    ($masterSynthesisResult.Output | Out-String),
    $utf8NoBom
  )
  if ($masterSynthesisResult.ExitCode -ne 0) {
    $masterSynthesisResult.Output | ForEach-Object { Write-Host $_ }
    exit $masterSynthesisResult.ExitCode
  }

  $targetSynthesisResult = Invoke-GhdlCapture -Arguments @(
    "--synth",
    "--std=93",
    "--workdir=$rtlWork",
    "-gg_clk_freq_hz=50000000",
    "-gg_i2c_freq_hz=400000",
    "lm_i2c_target"
  )
  [IO.File]::WriteAllText(
    (Join-Path $workRoot "target-synthesis.txt"),
    ($targetSynthesisResult.Output | Out-String),
    $utf8NoBom
  )
  if ($targetSynthesisResult.ExitCode -ne 0) {
    $targetSynthesisResult.Output | ForEach-Object { Write-Host $_ }
    exit $targetSynthesisResult.ExitCode
  }

  $sequencerSynthesisResult = Invoke-GhdlCapture -Arguments @(
    "--synth", "--std=93", "--workdir=$rtlWork", "example_sequencer"
  )
  [IO.File]::WriteAllText(
    (Join-Path $workRoot "sequencer-synthesis.txt"),
    ($sequencerSynthesisResult.Output | Out-String),
    $utf8NoBom
  )
  if ($sequencerSynthesisResult.ExitCode -ne 0) {
    $sequencerSynthesisResult.Output | ForEach-Object { Write-Host $_ }
    exit $sequencerSynthesisResult.ExitCode
  }

  Invoke-Ghdl (@(
    "-a",
    "--std=08",
    "--workdir=$simWork",
    $masterRtl,
    $targetRtl
  ) + $sequencerRtl + @(
    $masterTb,
    $masterResetTb,
    $masterInvalidTb,
    $masterRobustTb,
    $multiTb,
    $pullupTb,
    $recoveryTb,
    $targetTb,
    $targetResetTb,
    $targetInvalidTb
  ) + $sequencerTests)
  Invoke-Ghdl @("-e", "--std=08", "--workdir=$simWork", "tb_lm_i2c_master")
  Invoke-Ghdl @(
    "-e",
    "--std=08",
    "--workdir=$simWork",
    "tb_lm_i2c_master_reset"
  )
  Invoke-Ghdl @(
    "-e",
    "--std=08",
    "--workdir=$simWork",
    "tb_lm_i2c_master_invalid"
  )
  Invoke-Ghdl @(
    "-e",
    "--std=08",
    "--workdir=$simWork",
    "tb_lm_i2c_master_robust"
  )
  Invoke-Ghdl @("-e", "--std=08", "--workdir=$simWork", "tb_lm_i2c_multi")
  Invoke-Ghdl @("-e", "--std=08", "--workdir=$simWork", "tb_lm_i2c_pullup")
  Invoke-Ghdl @("-e", "--std=08", "--workdir=$simWork", "tb_lm_i2c_recovery")
  Invoke-Ghdl @("-e", "--std=08", "--workdir=$simWork", "tb_lm_i2c_target")
  Invoke-Ghdl @(
    "-e",
    "--std=08",
    "--workdir=$simWork",
    "tb_lm_i2c_target_reset"
  )
  Invoke-Ghdl @(
    "-e",
    "--std=08",
    "--workdir=$simWork",
    "tb_lm_i2c_target_invalid"
  )

  $sequencerTops = @(
    "tb_lm_i2c_sequencer"
    "tb_lm_i2c_seq_bus"
    "tb_lm_i2c_seq_invalid"
    "tb_lm_i2c_seq_timer"
  )
  foreach ($top in $sequencerTops) {
    Invoke-Ghdl @("-e", "--std=08", "--workdir=$simWork", $top)
  }

  $testCases = @(
    @{ Clock = 10000000; Bus = 50000 },
    @{ Clock = 10000000; Bus = 100000 },
    @{ Clock = 12000000; Bus = 100000 },
    @{ Clock = 10000000; Bus = 137000 },
    @{ Clock = 10000000; Bus = 200000 },
    @{ Clock = 10000000; Bus = 333000 },
    @{ Clock = 10000000; Bus = 400000 },
    @{ Clock = 50000000; Bus = 400000 }
  )

  for ($index = 0; $index -lt $testCases.Count; $index++) {
    $testCase = $testCases[$index]
    Write-Host (
      "Running clk={0} Hz, scl={1} Hz" -f
        $testCase.Clock,
        $testCase.Bus
    )
    Invoke-GhdlWithMarker `
      -Marker $masterMarker `
      -OutputFile (Join-Path $workRoot "main-$index.txt") `
      -Arguments @(
        "-r",
        "--std=08",
        "--workdir=$simWork",
        "tb_lm_i2c_master",
        "-gg_clk_freq_hz=$($testCase.Clock)",
        "-gg_i2c_freq_hz=$($testCase.Bus)",
        "--assert-level=error",
        "--stop-time=$StopTime"
      )
  }

  foreach ($resetCase in 0..14) {
    $resetMarker = "lm_i2c_master reset case passed: $resetCase"
    Write-Host "Running reset case $resetCase"
    Invoke-GhdlWithMarker `
      -Marker $resetMarker `
      -OutputFile (Join-Path $workRoot "reset-$resetCase.txt") `
      -Arguments @(
        "-r",
        "--std=08",
        "--workdir=$simWork",
        "tb_lm_i2c_master_reset",
        "-gg_reset_case=$resetCase",
        "--assert-level=error",
        "--stop-time=$StopTime"
      )
  }

  # Case, clock Hz, SCL Hz, data setup ns, SDA fall delay ns, SCL rise delay ns,
  # and optionally g_single_controller, which is false when omitted.
  $robustCases = @(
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
  for ($index = 0; $index -lt $robustCases.Count; $index++) {
    $fields = $robustCases[$index] -split " "
    $single = "false"
    if ($fields.Count -gt 6) {
      $single = $fields[6]
    }
    Write-Host "Running robustness case $($robustCases[$index])"
    Invoke-GhdlWithMarker `
      -Marker $robustMarker `
      -OutputFile (Join-Path $workRoot "robust-$index.txt") `
      -Arguments @(
        "-r",
        "--std=08",
        "--workdir=$simWork",
        "tb_lm_i2c_master_robust",
        "-gg_case=$($fields[0])",
        "-gg_clk_freq_hz=$($fields[1])",
        "-gg_i2c_freq_hz=$($fields[2])",
        "-gg_data_setup_ns=$($fields[3])",
        "-gg_sda_fall_ns=$($fields[4])",
        "-gg_scl_rise_ns=$($fields[5])",
        "-gg_single_controller=$single",
        "--assert-level=error",
        "--stop-time=$StopTime"
      )
  }

  # Clock Hz and SCL Hz of controller 0, then of controller 1.
  $multiConfigs = @(
    "50000000 100000 50000000 100000"
    "10000000 100000 10000000 100000"
    "10000000 200000 10000000 400000"
    "10000000 100000 10000000 400000"
    "10000000 400000 10000000 100000"
    "50000000 400000 12000000 137000"
    "2307693 200000 10000000 361000"
    "640000 50000 10000000 93000"
  )
  for ($index = 0; $index -lt $multiConfigs.Count; $index++) {
    $fields = $multiConfigs[$index] -split " "
    foreach ($multiCase in 0..9) {
      Write-Host "Running multi-controller case ${multiCase}: $($multiConfigs[$index])"
      Invoke-GhdlWithMarker `
        -Marker $multiMarker `
        -OutputFile (Join-Path $workRoot "multi-$index-$multiCase.txt") `
        -Arguments @(
          "-r",
          "--std=08",
          "--workdir=$simWork",
          "tb_lm_i2c_multi",
          "-gg_case=$multiCase",
          "-gg_clk_0_hz=$($fields[0])",
          "-gg_i2c_0_hz=$($fields[1])",
          "-gg_clk_1_hz=$($fields[2])",
          "-gg_i2c_1_hz=$($fields[3])",
          "--assert-level=error",
          "--stop-time=$StopTime"
        )
    }
  }

  # START request of controller 1 swept in steps of tHD;STA / 24. The last field
  # lengthens its clock period in ppm. Zero runs the exact shared-bus minima:
  # Fast-mode, Standard-mode, and Standard-mode next to a Fast-mode controller.
  $lateStartConfigs = @(
    "10000000 400000 4000000 200000 3000"
    "10000000 400000 3333334 400000 3000"
    "10000000 100000 640000 50000 3000"
    "10000000 400000 3333334 400000 0"
    "10000000 100000 638298 50000 0"
    "10000000 400000 3333334 100000 0"
  )
  for ($index = 0; $index -lt $lateStartConfigs.Count; $index++) {
    $fields = $lateStartConfigs[$index] -split " "
    Write-Host "Running multi-controller case 10: $($lateStartConfigs[$index])"
    Invoke-GhdlWithMarker `
      -Marker $multiMarker `
      -OutputFile (Join-Path $workRoot "multi-late-$index.txt") `
      -Arguments @(
        "-r",
        "--std=08",
        "--workdir=$simWork",
        "tb_lm_i2c_multi",
        "-gg_case=10",
        "-gg_clk_0_hz=$($fields[0])",
        "-gg_i2c_0_hz=$($fields[1])",
        "-gg_clk_1_hz=$($fields[2])",
        "-gg_i2c_1_hz=$($fields[3])",
        "-gg_clk_1_skew_ppm=$($fields[4])",
        "-gg_iterations=72",
        "--assert-level=error",
        "--stop-time=$StopTime"
      )
  }

  Invoke-GhdlWithMarker `
    -Marker "lm_i2c weak pull-up self-check passed" `
    -OutputFile (Join-Path $workRoot "pullup.txt") `
    -Arguments @(
      "-r",
      "--std=08",
      "--workdir=$simWork",
      "tb_lm_i2c_pullup",
      "--assert-level=error",
      "--stop-time=$StopTime"
    )

  # Clock Hz, SCL Hz, whether a sequencer issues the commands, and
  # g_single_controller.
  $recoveryConfigs = @(
    "10000000 400000 false false"
    "50000000 100000 false false"
    "10000000 400000 true false"
    "10000000 400000 false true"
    "50000000 100000 false true"
    "10000000 400000 true true"
  )
  for ($index = 0; $index -lt $recoveryConfigs.Count; $index++) {
    $fields = $recoveryConfigs[$index] -split " "
    foreach ($recoveryCase in 0..7) {
      Write-Host "Running recovery case ${recoveryCase}: $($recoveryConfigs[$index])"
      Invoke-GhdlWithMarker `
        -Marker "lm_i2c recovery self-check passed" `
        -OutputFile (Join-Path $workRoot "recovery-$index-$recoveryCase.txt") `
        -Arguments @(
          "-r",
          "--std=08",
          "--workdir=$simWork",
          "tb_lm_i2c_recovery",
          "-gg_case=$recoveryCase",
          "-gg_sequencer=$($fields[2])",
          "-gg_single_controller=$($fields[3])",
          "-gg_clk_freq_hz=$($fields[0])",
          "-gg_i2c_freq_hz=$($fields[1])",
          "--assert-level=error",
          "--stop-time=$StopTime"
        )
    }
  }

  $targetTestCases = @(
    @{ Clock = 10000000; Maximum = 50000; Actual = 50000 },
    @{ Clock = 10000000; Maximum = 100000; Actual = 100000 },
    @{ Clock = 10000000; Maximum = 137000; Actual = 137000 },
    @{ Clock = 10000000; Maximum = 200000; Actual = 200000 },
    @{ Clock = 10000000; Maximum = 333000; Actual = 333000 },
    @{ Clock = 10000000; Maximum = 400000; Actual = 400000 },
    @{ Clock = 25000000; Maximum = 400000; Actual = 400000 },
    @{ Clock = 50000000; Maximum = 400000; Actual = 400000 },
    @{ Clock = 851064; Maximum = 100000; Actual = 100000 },
    @{ Clock = 3076924; Maximum = 333000; Actual = 333000 },
    @{ Clock = 3200000; Maximum = 400000; Actual = 400000 },
    @{ Clock = 10000000; Maximum = 400000; Actual = 50000 },
    @{ Clock = 10000000; Maximum = 400000; Actual = 10000 },
    @{ Clock = 10000000; Maximum = 100000; Actual = 25000 }
  )

  for ($index = 0; $index -lt $targetTestCases.Count; $index++) {
    $testCase = $targetTestCases[$index]
    Write-Host (
      "Running target clk={0} Hz, maximum={1} Hz, actual={2} Hz" -f
        $testCase.Clock,
        $testCase.Maximum,
        $testCase.Actual
    )
    Invoke-GhdlWithMarker `
      -Marker $targetMarker `
      -OutputFile (Join-Path $workRoot "target-main-$index.txt") `
      -Arguments @(
        "-r",
        "--std=08",
        "--workdir=$simWork",
        "tb_lm_i2c_target",
        "-gg_clk_freq_hz=$($testCase.Clock)",
        "-gg_i2c_freq_hz=$($testCase.Maximum)",
        "-gg_actual_i2c_freq_hz=$($testCase.Actual)",
        "--assert-level=error",
        "--stop-time=$StopTime"
      )
  }

  foreach ($resetCase in 0..7) {
    $resetMarker = "lm_i2c_target reset case passed: $resetCase"
    Write-Host "Running target reset case $resetCase"
    Invoke-GhdlWithMarker `
      -Marker $resetMarker `
      -OutputFile (Join-Path $workRoot "target-reset-$resetCase.txt") `
      -Arguments @(
        "-r",
        "--std=08",
        "--workdir=$simWork",
        "tb_lm_i2c_target_reset",
        "-gg_reset_case=$resetCase",
        "--assert-level=error",
        "--stop-time=$StopTime"
      )
  }

  Invoke-GhdlExpectedFailure `
    -Expected "g_i2c_freq_hz must not exceed 400 kHz" `
    -OutputFile (Join-Path $workRoot "invalid-frequency.txt") `
    -Arguments @(
      "-r",
      "--std=08",
      "--workdir=$simWork",
      "tb_lm_i2c_master_invalid",
      "-gg_clk_freq_hz=10000000",
      "-gg_i2c_freq_hz=400001",
      "--assert-level=error"
    )

  Invoke-GhdlExpectedFailure `
    -Expected "g_clk_freq_hz must be at least eight times g_i2c_freq_hz" `
    -OutputFile (Join-Path $workRoot "invalid-ratio.txt") `
    -Arguments @(
      "-r",
      "--std=08",
      "--workdir=$simWork",
      "tb_lm_i2c_master_invalid",
      "-gg_clk_freq_hz=700000",
      "-gg_i2c_freq_hz=100000",
      "--assert-level=error"
    )

  # Highest rejected clock in each mode. The robustness cases run the lowest
  # accepted clock, 1 Hz above, with STOP detection and complete transfers.
  Invoke-GhdlExpectedFailure `
    -Expected "system clock is too slow for stable-HIGH START/STOP detection" `
    -OutputFile (Join-Path $workRoot "invalid-standard-stable-high.txt") `
    -Arguments @(
      "-r",
      "--std=08",
      "--workdir=$simWork",
      "tb_lm_i2c_master_invalid",
      "-gg_clk_freq_hz=250000",
      "-gg_i2c_freq_hz=30000",
      "--assert-level=error"
    )

  Invoke-GhdlExpectedFailure `
    -Expected "system clock is too slow for stable-HIGH START/STOP detection" `
    -OutputFile (Join-Path $workRoot "invalid-fast-stable-high.txt") `
    -Arguments @(
      "-r",
      "--std=08",
      "--workdir=$simWork",
      "tb_lm_i2c_master_invalid",
      "-gg_clk_freq_hz=1666666",
      "-gg_i2c_freq_hz=200000",
      "--assert-level=error"
    )

  Invoke-GhdlExpectedFailure `
    -Expected "g_i2c_freq_hz must not exceed 400 kHz" `
    -OutputFile (Join-Path $workRoot "target-invalid-frequency.txt") `
    -Arguments @(
      "-r",
      "--std=08",
      "--workdir=$simWork",
      "tb_lm_i2c_target_invalid",
      "-gg_clk_freq_hz=10000000",
      "-gg_i2c_freq_hz=400001",
      "--assert-level=error"
    )

  Invoke-GhdlExpectedFailure `
    -Expected "g_clk_freq_hz must be at least eight times g_i2c_freq_hz" `
    -OutputFile (Join-Path $workRoot "target-invalid-ratio.txt") `
    -Arguments @(
      "-r",
      "--std=08",
      "--workdir=$simWork",
      "tb_lm_i2c_target_invalid",
      "-gg_clk_freq_hz=700000",
      "-gg_i2c_freq_hz=100000",
      "--assert-level=error"
    )

  # These pairs bracket the stable-HIGH detector limits. At each upper point,
  # reaching the later takeover assertion proves the detector assertion passed.
  Invoke-GhdlExpectedFailure `
    -Expected "system clock is too slow for stable-HIGH START/STOP detection" `
    -OutputFile (Join-Path $workRoot "target-invalid-standard-stable-high.txt") `
    -Arguments @(
      "-r",
      "--std=08",
      "--workdir=$simWork",
      "tb_lm_i2c_target_invalid",
      "-gg_clk_freq_hz=250000",
      "-gg_i2c_freq_hz=30000",
      "--assert-level=error"
    )

  Invoke-GhdlExpectedFailure `
    -Expected "system clock is too slow for synchronized target SCL takeover" `
    -OutputFile (Join-Path $workRoot "target-standard-stable-high-pass.txt") `
    -Arguments @(
      "-r",
      "--std=08",
      "--workdir=$simWork",
      "tb_lm_i2c_target_invalid",
      "-gg_clk_freq_hz=250001",
      "-gg_i2c_freq_hz=30000",
      "--assert-level=error"
    )

  Invoke-GhdlExpectedFailure `
    -Expected "system clock is too slow for stable-HIGH START/STOP detection" `
    -OutputFile (Join-Path $workRoot "target-invalid-fast-stable-high.txt") `
    -Arguments @(
      "-r",
      "--std=08",
      "--workdir=$simWork",
      "tb_lm_i2c_target_invalid",
      "-gg_clk_freq_hz=1666666",
      "-gg_i2c_freq_hz=200000",
      "--assert-level=error"
    )

  Invoke-GhdlExpectedFailure `
    -Expected "system clock is too slow for synchronized target SCL takeover" `
    -OutputFile (Join-Path $workRoot "target-fast-stable-high-pass.txt") `
    -Arguments @(
      "-r",
      "--std=08",
      "--workdir=$simWork",
      "tb_lm_i2c_target_invalid",
      "-gg_clk_freq_hz=1666667",
      "-gg_i2c_freq_hz=200000",
      "--assert-level=error"
    )

  Invoke-GhdlExpectedFailure `
    -Expected "system clock is too slow for synchronized target SCL takeover" `
    -OutputFile (Join-Path $workRoot "target-invalid-standard-takeover.txt") `
    -Arguments @(
      "-r",
      "--std=08",
      "--workdir=$simWork",
      "tb_lm_i2c_target_invalid",
      "-gg_clk_freq_hz=851063",
      "-gg_i2c_freq_hz=100000",
      "--assert-level=error"
    )

  Invoke-GhdlExpectedFailure `
    -Expected "system clock is too slow for synchronized target SCL takeover" `
    -OutputFile (Join-Path $workRoot "target-invalid-fast-takeover.txt") `
    -Arguments @(
      "-r",
      "--std=08",
      "--workdir=$simWork",
      "tb_lm_i2c_target_invalid",
      "-gg_clk_freq_hz=3076923",
      "-gg_i2c_freq_hz=333000",
      "--assert-level=error"
    )

  foreach ($seqCase in ((0..18) + (20..40))) {
    Write-Host "Running sequencer command case $seqCase"
    Invoke-GhdlWithMarker `
      -Marker "lm_i2c_sequencer command self-check passed" `
      -OutputFile (Join-Path $workRoot "seq-command-$seqCase.txt") `
      -Arguments @(
        "-r", "--std=08", "--workdir=$simWork", "tb_lm_i2c_sequencer",
        "-gg_case=$seqCase", "--assert-level=error", "--stop-time=$StopTime"
      )
  }

  foreach ($busCase in 0..6) {
    Write-Host "Running sequencer bus case $busCase"
    Invoke-GhdlWithMarker `
      -Marker "lm_i2c_sequencer bus self-check passed" `
      -OutputFile (Join-Path $workRoot "seq-bus-$busCase.txt") `
      -Arguments @(
        "-r", "--std=08", "--workdir=$simWork", "tb_lm_i2c_seq_bus",
        "-gg_case=$busCase", "--assert-level=error", "--stop-time=$StopTime"
      )
  }

  $timerCases = @(
    @{ Clock = 10000000; Delay = 3 },
    @{ Clock = 50000000; Delay = 3 },
    @{ Clock = 100000000; Delay = 3 },
    @{ Clock = 12345679; Delay = 3 },
    @{ Clock = 10000000; Delay = 100 }
  )
  foreach ($timer in $timerCases) {
    Invoke-GhdlWithMarker `
      -Marker "lm_i2c_sequencer timer self-check passed" `
      -OutputFile (Join-Path $workRoot "seq-timer-$($timer.Clock)-$($timer.Delay).txt") `
      -Arguments @(
        "-r", "--std=08", "--workdir=$simWork", "tb_lm_i2c_seq_timer",
        "-gg_clock_hz=$($timer.Clock)", "-gg_delay_ms=$($timer.Delay)",
        "--assert-level=error", "--stop-time=$StopTime"
      )
  }

  $seqInvalidMessages = @(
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
  for ($invalidCase = 0; $invalidCase -lt $seqInvalidMessages.Count; $invalidCase++) {
    Write-Host "Running sequencer invalid-program case $invalidCase"
    Invoke-GhdlExpectedFailure `
      -Expected $seqInvalidMessages[$invalidCase] `
      -OutputFile (Join-Path $workRoot "seq-invalid-$invalidCase.txt") `
      -Arguments @(
        "-r", "--std=08", "--workdir=$simWork", "tb_lm_i2c_seq_invalid",
        "-gg_case=$invalidCase", "--assert-level=error"
      )
  }

  Write-Host "All I2C regressions, VHDL-93 analysis, and synthesis checks passed."
}
finally {
  if ($locationPushed) {
    Pop-Location
  }
  if (Test-Path -LiteralPath $workRoot) {
    Remove-Item -LiteralPath $workRoot -Recurse -Force
  }
}

exit 0
