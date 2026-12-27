# lm_i2c

[![ci](https://github.com/LogiMentor/lm_i2c/actions/workflows/ci.yml/badge.svg)](https://github.com/LogiMentor/lm_i2c/actions/workflows/ci.yml)

lm_i2c v0.2.1 supports direct integration of reusable I2C protocol cores and
autonomous configuration and monitoring of external I2C devices. The
sequencer runs a static VHDL program that you can write by hand or generate
from JSON.

| Building block | Role |
| --- | --- |
| Controller (master), `lm_i2c_master` | Synthesizable VHDL-93 core that executes byte commands and drives the I2C bus. |
| Target (slave), `lm_i2c_target` | Synthesizable VHDL-93 core that responds to a 7-bit address and exchanges bytes with your application. |
| `lm_i2c_sequencer` | Synthesizable VHDL-93 core that runs a typed register program through `lm_i2c_master`. |
| `tools/gen_i2c_config.py` | Optional build-time Python tool that converts a JSON description into a deterministic static VHDL package. |

The controller, target, and handwritten sequencer programs require only VHDL.
This README uses the controller and target terminology from NXP UM10204.
The project is licensed under the [Apache License 2.0](LICENSE).

## Scope and reference

The synthesizable controller and target support I2C Standard-mode through
100 kHz and Fast-mode through 400 kHz. Fast-mode Plus and High-speed mode are
not supported.

Bus behavior and timing follow
[NXP UM10204, revision 7.0](https://www.nxp.com/docs/en/user-guide/UM10204.pdf).
This README defines the public interface and integration contract for the
repository.

## Highlights

- IEEE-library-only RTL that analyzes and synthesizes as VHDL-93
- reusable byte-oriented controller and 7-bit target cores without internal
  register maps
- one-byte commands plus an ownership-checked STOP-only command
- optional START or repeated START before the byte
- optional STOP after the byte
- ready/valid command and backpressured ready/valid response interfaces
- target RX and TX byte streams with application backpressure
- target-selected address and direction status without fixed memory behavior
- explicit local bus ownership and independent physical bus-busy detection
- indefinite clock stretching in every released-SCL phase
- multi-controller clock synchronization and arbitration-loss detection without
  an automatic STOP
- conservative 300 ns SCL-fall-to-SDA-change hold
- active-high drive-low outputs for portable open-drain integration
- autonomous multi-device configuration, masked verification, and periodic
  monitoring from a static VHDL program
- deterministic JSON-to-VHDL configuration generator using Python's standard
  library
- resolved-bus passive timing monitor and Bash/PowerShell regressions

The core has no clock-stretch timeout and does not implement automatic retry or
stuck-bus recovery. See
[bus disturbances and recovery](#bus-disturbances-and-recovery) for the
procedure that the application must provide.

## Contents

- [Quick start](#quick-start)
  - [Generator quick start](#generator-quick-start)
- [Repository layout](#repository-layout)
- [Controller and target generics](#controller-and-target-generics)
- [Controller public interface](#controller-public-interface)
- [Target public interface](#target-public-interface)
- [Ownership and bus-free behavior](#ownership-and-bus-free-behavior)
- [Clock stretching and arbitration](#clock-stretching-and-arbitration)
  - [Clock synchronization](#clock-synchronization)
- [Bus disturbances and recovery](#bus-disturbances-and-recovery)
- [Transfer examples](#transfer-examples)
- [Target application examples](#target-application-examples)
- [Autonomous I2C sequencer](#autonomous-i2c-sequencer)
  - [Static program format](#static-program-format)
  - [Complete example program](#complete-example-program)
- [JSON configuration generator](#json-configuration-generator)
  - [Schema version 1](#schema-version-1)
  - [Board example and diagnostics](#board-example-and-diagnostics)
- [Timing and achieved frequency](#timing-and-achieved-frequency)
- [Resource usage](#resource-usage)
- [Limitations](#limitations)
- [Verification](#verification)
- [License](#license)

## Quick start

### Direct core integration

1. Add the cores you need directly to your VHDL project:
   `src/lm_i2c_master.vhd` and/or `src/lm_i2c_target.vhd`. Both are VHDL-93,
   use only IEEE libraries, and require no generated IP wrapper, package
   manager, vendor primitive, external RTL, or support package.
2. Set the required `g_clk_freq_hz` generic and, if needed, override
   `g_i2c_freq_hz` from its 100 kHz default. If `lm_i2c_master` is the only
   controller that can ever drive the bus, also set
   [`g_single_controller => true`](#single-controller-bus). See
   [Controller and target generics](#controller-and-target-generics) for the
   supported combinations and target clock requirements.
3. Connect SCL and SDA as open-drain signals. For `scl_low_o` and `sda_low_o`,
   `'1'` pulls the line LOW and `'0'` releases it. Feed each resolved physical
   pad level back into `scl_i` and `sda_i`; external pull-ups are required.
4. With `lm_i2c_master`, issue one-byte commands through `cmd_valid_i` and
   `cmd_ready_o`, then consume the backpressured response through `rsp_valid_o`
   and `rsp_ready_i`. See the [controller interface](#controller-public-interface)
   and [transfer examples](#transfer-examples).
5. With `lm_i2c_target`, configure `enable_i` and `address_i`, consume
   controller writes through the RX ready/valid stream, and supply
   controller-read bytes through the TX ready/valid stream. See the
   [target interface](#target-public-interface) and
   [target application examples](#target-application-examples).
6. For autonomous configuration and monitoring, add the sequencer package,
   entity, and your program. To write the program in VHDL, start with the
   [complete example program](#complete-example-program).

### Generator quick start

1. Get the repository.

   ```bash
   git clone https://github.com/LogiMentor/lm_i2c.git
   cd lm_i2c
   ```

2. Use [the checked-in minimal example](examples/config/simple_config.json)
   or save the following as `examples/config/simple_config.json` in UTF-8
   without a BOM.
   It waits 100 ms, writes one register, and verifies all 16 data bits. The
   device and register are fictional. For real devices, use datasheet-specific
   register definitions and verification rules.

   ```json
   {
     "schema_version": 1,
     "protocol": "i2c",
     "name": "simple_config",
     "devices": {
       "device": {
         "address": "0x48",
         "register_address_bits": 8,
         "register_data_bits": 16,
         "register_data_byte_order": "msb_first"
       }
     },
     "startup_delay_ms": 100,
     "configuration": [
       {
         "op": "write",
         "device": "device",
         "register": 5,
         "value": "0x1234",
         "verify": true
       }
     ]
   }
   ```

3. Use Python 3.10 or later. The generator uses the standard library and runs
   without package installation or a virtual environment. From the repository
   root, validate, inspect, and generate the VHDL package.

   ```bash
   python3 tools/gen_i2c_config.py validate examples/config/simple_config.json
   python3 tools/gen_i2c_config.py inspect examples/config/simple_config.json
   python3 tools/gen_i2c_config.py generate examples/config/simple_config.json --output simple_config_pkg.vhd
   ```

   On Windows, use `py -3` in place of `python3` when the Python launcher is
   installed, or `python` if it points to Python 3.10 or later. For example:

   ```powershell
   py -3 tools/gen_i2c_config.py validate examples/config/simple_config.json
   ```

   The inspection lists these five instructions, with the resolved operands
   and JSON source alongside each PC.

   ```text
   0 DELAY
   1 WRITE
   2 VERIFY
   3 CONFIG_DONE
   4 END_PROGRAM
   ```

4. Compile the sources into the same VHDL library (`work` here). Analyze the
   instruction package before the sequencer and generated package, and analyze
   all four files before compiling your top level. With GHDL on PATH, run:

   ```bash
   ghdl -a --std=93 src/lm_i2c_seq_pkg.vhd src/lm_i2c_sequencer.vhd src/lm_i2c_master.vhd simple_config_pkg.vhd
   ```

5. Use the [handwritten example top](examples/sequencer/example_sequencer.vhd)
   for the full port maps. To try the generated program with that wiring,
   copy it to `simple_config_top.vhd`, rename `example_sequencer` to
   `simple_config_top` throughout the copy, and replace the program-package use
   clause and program generic association as shown below. Keep the port maps.

   ```vhdl
   -- In the top level's context clause
   use work.simple_config_pkg.all;

   -- In the top level's architecture, before the existing port map
   inst_sequencer : entity work.lm_i2c_sequencer
     generic map (
       g_clk_freq_hz => g_clk_freq_hz,
       g_program     => C_PROGRAM
     )
   ```

   ```bash
   ghdl -a --std=93 simple_config_top.vhd
   ghdl --synth --std=93 simple_config_top > simple_config_top_netlist.vhd
   ```

6. Connect the sequencer's command and response ports to one dedicated
   `lm_i2c_master` as in the example. Set both `g_clk_freq_hz` generics to
   the actual FPGA system clock and share `clk_i` and `rst_n_i`. At the board
   top level, connect the controller to the resolved open-drain pads with
   external pull-ups. Follow the [bus-free policy](#ownership-and-bus-free-behavior)
   when setting `bus_assume_free_i`. The example sets
   `g_single_controller => true`; change it to `false` if any other controller
   [can drive the bus](#single-controller-bus), and meet the
   [shared-bus clock minimum](#minimum-clock-on-a-shared-bus). The sequencer starts on reset
   release. Use `cfg_done_o` and `done_o` to observe completion, and `error_o` and
   `error_pc_o` to diagnose failure. Supervise `bus_busy_o` with a
   [watchdog](#recovery-procedure).

## Repository layout

| Path | Purpose |
| --- | --- |
| `src/lm_i2c_master.vhd` | Synthesizable controller RTL |
| `src/lm_i2c_target.vhd` | Synthesizable target RTL |
| `src/lm_i2c_seq_pkg.vhd` | Sequencer instruction and diagnostic types |
| `src/lm_i2c_sequencer.vhd` | Synthesizable program execution engine |
| `examples/sequencer/` | Static configuration program and sequencer/controller top level |
| `examples/config/simple_config.json` | Fictional one-register JSON quick start with readback verification |
| `examples/config/board_config.json` | Fictional two-device JSON configuration with periodic monitoring |
| `tools/gen_i2c_config.py`, `tools/test_gen_i2c_config.py` | JSON generator and software-only tests |
| `sim/tb_lm_i2c_master.vhd` | Resolved-bus functional and timing regression |
| `sim/tb_lm_i2c_master_reset.vhd` | Reset-abort phase regression |
| `sim/tb_lm_i2c_master_invalid.vhd` | Expected-failure generic checks |
| `sim/tb_lm_i2c_master_robust.vhd` | Directed controller robustness cases across system-clock phases |
| `sim/tb_lm_i2c_multi.vhd` | Two controllers and one target on one bus with independent clocks |
| `sim/tb_lm_i2c_pullup.vhd` | Documented pad connection with weak `'H'` pull-ups |
| `sim/tb_lm_i2c_recovery.vhd` | Bus disturbances and recovery with one controller, alone and with the sequencer |
| `sim/tb_lm_i2c_target.vhd` | Target functional, timing, and controller integration regression |
| `sim/tb_lm_i2c_target_reset.vhd` | Target reset-abort phase regression |
| `sim/tb_lm_i2c_target_invalid.vhd` | Target expected-failure generic checks |
| `sim/tb_lm_i2c_sequencer.vhd` | Sequencer command, timing, fault, and reset regression |
| `sim/tb_lm_i2c_seq_bus.vhd`, `sim/i2c_seq_register_model.vhd` | Two-device resolved-bus integration and simulation-only register model |
| `sim/tb_lm_i2c_seq_invalid.vhd`, `sim/tb_lm_i2c_seq_timer.vhd` | Static program validation and timer quantization |
| `sim/run_config_regression.py`, `sim/tb_lm_i2c_generated.vhd`, `sim/generated_*.json` | Generated-program simulation and synthesis regression and its JSON fixtures |
| `sim/run_ghdl.sh` | Bash regression entry point |
| `sim/run_ghdl.ps1` | Native PowerShell regression entry point |
| `tools/check_repo_hygiene.sh` | Bash repository policy checker |
| `tools/check_repo_hygiene.ps1` | PowerShell repository policy checker |

## Controller and target generics

```vhdl
g_clk_freq_hz       : positive;
g_i2c_freq_hz       : positive := 100_000;
g_single_controller : boolean  := false  -- lm_i2c_master only
```

`g_clk_freq_hz` is required and must be at least eight times
`g_i2c_freq_hz`. `g_i2c_freq_hz` must not exceed 400 kHz. Unsupported
combinations fail an assertion.

For `lm_i2c_master`, `g_i2c_freq_hz` is the requested maximum generated SCL
frequency. For `lm_i2c_target`, it is the maximum expected external SCL
frequency; a slower external controller is supported without reconfiguration.

`g_single_controller` states that no other controller can ever drive the bus.
Set it to `true` only under the conditions of
[single-controller bus](#single-controller-bus). It does not change the clock
limits.

The controller recognizes START and STOP only when two consecutive synchronized
SCL samples are HIGH, so that a legal SDA update shortly before an SCL rise is
not mistaken for a bus event. It asserts that one `clk_i` period is strictly
shorter than the applicable minimum of tSU;STA, tHD;STA, and tSU;STO. The
resulting absolute minima are 250,001 Hz when `g_i2c_freq_hz <= 100_000` and
1,666,667 Hz above 100 kHz. The effective lower bound is the greater of the
applicable absolute minimum and `8 * g_i2c_freq_hz`. The controller rejects a
slower clock when simulation starts, at time zero, and in synthesis, on a
single-controller bus as well. Elaboration alone does not evaluate the
assertion and accepts the configuration. These minima are sufficient on a bus
with a single controller. A bus with several controllers requires a
[faster clock](#minimum-clock-on-a-shared-bus), which the core cannot check.

The target also asserts that the mode-specific minimum LOW time contains enough
system-clock cycles for its synchronized stretch-takeover strategy. In
addition to the 8:1 ratio, the target requires at least five system-clock
cycles in the published minimum LOW interval. The resulting absolute minima
are 851,064 Hz when `g_i2c_freq_hz <= 100_000` and 3,076,924 Hz above 100 kHz.
The effective lower bound is therefore the greater of the applicable absolute
minimum and `8 * g_i2c_freq_hz`. For example, 400 kHz requires at least
3.2 MHz because the ratio is the stronger constraint.

## Controller public interface

### Clock and command

| Port | Direction | Meaning |
| --- | --- | --- |
| `clk_i` | input | system clock |
| `rst_n_i` | input | active-low synchronous reset |
| `bus_assume_free_i` | input | Permit HIGH+tBUF bus-free qualification without an observed STOP: only the initial one after reset, or every one with `g_single_controller = true`. |
| `cmd_valid_i` | input | command fields are valid |
| `cmd_ready_o` | output | command can be accepted |
| `cmd_start_i` | input | prepend START or repeated START |
| `cmd_stop_i` | input | append STOP |
| `cmd_stop_only_i` | input | generate only STOP; ignore other command fields |
| `cmd_read_i` | input | zero writes; one reads |
| `cmd_data_i[7:0]` | input | byte transmitted by a write |
| `cmd_nack_i` | input | bit transmitted after a read |

`bus_assume_free_i` must be static or synchronous to `clk_i`. It is sampled
directly and is not synchronized inside the core.

A command is accepted on a rising `clk_i` edge when `cmd_valid_i` and
`cmd_ready_o` are both high. All command fields must remain stable for that
edge.

With `cmd_stop_only_i = '0'`, every command transfers exactly one byte:

- `cmd_read_i = '0'` writes `cmd_data_i`;
- `cmd_read_i = '1'` reads one byte;
- for a read, `cmd_nack_i = '0'` transmits ACK and
  `cmd_nack_i = '1'` transmits NACK;
- `cmd_nack_i` is ignored by writes.

With `cmd_stop_only_i = '1'`, the command generates only STOP and ignores
`cmd_start_i`, `cmd_stop_i`, `cmd_read_i`, `cmd_data_i`, and `cmd_nack_i`.
STOP-only is legal only while the core owns the bus. It produces a successful
response when owned and a command-error response without bus activity when
unowned. It is useful after an address or data NACK because it releases the
bus without transmitting another byte or nine additional clock slots.

Standalone START-only commands are not part of the interface. The caller
builds address, register, payload, and read sequences from byte commands.

### Response and status

| Port | Direction | Meaning |
| --- | --- | --- |
| `rsp_valid_o` | output | one response is pending |
| `rsp_ready_i` | input | caller accepts the response |
| `rsp_data_o[7:0]` | output | byte received by a completed read |
| `rsp_nack_o` | output | write acknowledge sample; one means NACK |
| `rsp_arb_lost_o` | output | command lost arbitration |
| `rsp_cmd_error_o` | output | command was illegal without ownership |
| `busy_o` | output | command is executing or waiting for the bus |
| `bus_busy_o` | output | physical bus is active or not yet qualified free |

Every accepted command produces exactly one response unless reset cancels it.
`rsp_valid_o` and every response field remain stable until a rising edge with
`rsp_ready_i = '1'`. A pending response is never overwritten, and
`cmd_ready_o` remains low while that response is pending. Consuming a response
and accepting a new command on the same edge is not supported; the next
command can be accepted on the following edge.

`busy_o` describes command execution and waiting only. It can be low while a
response is pending; `cmd_ready_o` is the authoritative indication that
another command can be accepted.

`rsp_data_o` is meaningful for a successful read. `rsp_nack_o` is meaningful
for a completed write. Arbitration loss and command error are terminal for the
reported command.

### Resolved bus

| Port | Direction | Meaning |
| --- | --- | --- |
| `scl_i` | input | resolved SCL pad level |
| `sda_i` | input | resolved SDA pad level |
| `scl_low_o` | output | high requests that SCL be driven low |
| `sda_low_o` | output | high requests that SDA be driven low |

The core never drives a bus line high. Map each drive-low output to an
open-drain output-enable and return the resolved pad level to its input:

```vhdl
scl_io <= '0' when s_scl_low = '1' else 'Z';
sda_io <= '0' when s_sda_low = '1' else 'Z';

s_scl_in <= to_x01(scl_io);
s_sda_in <= to_x01(sda_io);
```

The cores compare their inputs with `'1'` and `'0'`. In simulation, a pull-up
modeled as a weak `'H'` resolves to `'H'`, which is not equal to `'1'`, so
without the conversion the cores wait forever for a HIGH level. The IEEE
`to_x01` function maps `'H'` to `'1'` and `'L'` to `'0'`. It adds no hardware,
where the input buffer always returns a binary level. Use the same connection
for `lm_i2c_target`.

External pull-ups are required. Follow the target device's electrical and I/O
buffer guidance.

## Target public interface

### Configuration and status

| Port | Direction | Meaning |
| --- | --- | --- |
| `clk_i` | input | system clock |
| `rst_n_i` | input | active-low synchronous reset |
| `enable_i` | input | permit selection by the sampled address |
| `address_i[6:0]` | input | exact 7-bit target address |
| `active_o` | output | this target is selected in the current transfer |
| `read_o` | output | selected direction: zero is controller write, one is controller read |
| `addressed_o` | output | one-cycle pulse for each enabled address match |
| `stop_o` | output | one-cycle pulse for STOP while selected |

`enable_i` and `address_i` must be static or synchronous to `clk_i`. Both are
sampled at each synchronized START. Later changes cannot affect the current
address byte. Selection requires the sampled enable value to be high and bits
7 through 1 of the received address byte to match the sampled address exactly.
Bit 0 becomes `read_o`. General call and 10-bit address recognition are not
implemented.

An enabled match asserts `active_o`, updates `read_o`, pulses `addressed_o`,
and ACKs the address. A repeated START immediately cancels the old selection
and begins a new sampled address phase. A repeated match pulses
`addressed_o` again. A mismatch or disabled target never ACKs, stretches,
drives SDA, or emits an application handshake.

`active_o` remains high after an application NACK or controller NACK while the
core waits for STOP or repeated START. STOP while selected releases both lines,
clears `active_o`, returns `read_o` to zero, and pulses `stop_o`. STOP while not
selected produces no target transaction event.

### Controller-to-target stream

| Port | Direction | Meaning |
| --- | --- | --- |
| `rx_valid_o` | output | one received byte is pending |
| `rx_ready_i` | input | application accepts or rejects the pending byte |
| `rx_data_o[7:0]` | output | received byte, MSB first on the bus |
| `rx_nack_i` | input | decision captured with the RX handshake; one requests NACK |

After a selected controller-write byte, `rx_valid_o` is asserted with stable
`rx_data_o`. Both remain stable until a rising `clk_i` edge with
`rx_ready_i = '1'`. The core stretches the following LOW phase until this
handshake occurs, so the byte cannot be overwritten and the application can
reject it without data loss.

`rx_nack_i` is meaningful only on the `rx_valid_o`/`rx_ready_i` handshake
edge. Zero transmits ACK and accepts another byte. One transmits NACK, releases
SDA, and suppresses all further RX bytes until STOP or repeated START.

### Target-to-controller stream

| Port | Direction | Meaning |
| --- | --- | --- |
| `tx_valid_i` | input | application presents one transmit byte |
| `tx_ready_o` | output | target is requesting and can capture that byte |
| `tx_data_i[7:0]` | input | byte captured on the TX handshake |

For a selected controller read, `tx_ready_o` remains high until a rising
`clk_i` edge with `tx_valid_i = '1'`. The complete byte is captured atomically
on that edge and is then transmitted MSB first. If it is unavailable when
needed, the target stretches SCL LOW indefinitely.

The TX handshake consumes the application byte before the controller later
ACKs or NACKs that byte on the bus. Controller ACK causes the target to request
the next byte. Controller NACK suppresses another request and leaves SDA
released until STOP or repeated START. The core contains only the
protocol-required byte register, not a transmit FIFO.

### Resolved bus

| Port | Direction | Meaning |
| --- | --- | --- |
| `scl_i` | input | sampled physical resolved SCL bus input |
| `sda_i` | input | sampled physical resolved SDA bus input |
| `scl_low_o` | output | one actively pulls SCL LOW; zero releases SCL |
| `sda_low_o` | output | one actively pulls SDA LOW; zero releases SDA |

These open-drain semantics are identical to the controller interface. Use the
same pad connection, including `to_x01` on the returned levels. The
target never drives either line HIGH.

### Target bus synchronization, timing, and stretching

The target uses two synchronization flip-flops per resolved input and makes all
START, STOP, SCL-edge, data, ACK/NACK, and stretching decisions from those
synchronized values. Synchronizer latency is included in its LOW-phase
takeover assertion and test coverage. No analog or digital spike filtering is
claimed. A START or STOP is recognized only when both the previous and current
synchronized SCL samples are HIGH. This stable-HIGH qualification prevents a
legal late SDA update before an SCL rising edge from being mistaken for a bus
event. The target asserts that one `clk_i` period is strictly shorter than the
applicable minimum of tSU;STA, tHD;STA, and tSU;STO. The published takeover
clock constraints are stronger than this detector requirement for every
supported Standard-mode and Fast-mode configuration.

The target pulls SCL low only after observing a physical falling edge and only
while selected work requires more LOW time. It stretches for RX backpressure,
TX starvation, and the internal hold/setup interval needed for a
target-generated SDA transition. It never stretches while disabled, after an
address mismatch, or while otherwise passive. Releasing `scl_low_o` does not
complete a HIGH phase; the target waits until synchronized physical `scl_i`
has actually risen.

For address ACK, received-byte ACK/NACK, read-data bits, and release before the
controller ACK/NACK bit, the target first takes over the LOW phase, preserves a
conservative 300 ns from the physical SCL falling edge to its SDA change, then
preserves at least 1.25 us before releasing SCL. This fixed release margin
covers the Standard-mode 1.0 us maximum rise time plus its 250 ns data-setup
minimum even when the actual controller is slower than a Fast-mode-configured
maximum. It never actively drives either line high and never creates START or
STOP.

### Target reset and abort behavior

Reset is synchronous and active low. On its rising `clk_i` edge it releases
SCL and SDA, clears selection and direction, clears the status pulses, discards
pending RX data and an accepted but not yet transmitted TX byte, cancels both
ready/valid handshakes, and clears all address and bit state. On that edge the
core deasserts its own SCL and SDA pull-low controls, ending local stretching;
the resolved bus can still remain LOW if another device is pulling it LOW.

Reset does not deliberately generate a STOP sequence. If reset occurs while
the target is holding either line LOW, the physical release transitions depend
on the external pull-ups and bus timing and must not be relied upon as a
protocol STOP. The external controller can observe a NACK or incomplete
transfer. A new target transaction requires reset release followed by a fresh
START; no stale RX or TX handshake is retained.

## Ownership and bus-free behavior

Local ownership and physical bus state are intentionally separate.

After reset, the core releases SCL and SDA, clears local ownership and any
pending response, and keeps `bus_busy_o = '1'`. A continuously HIGH bus is not
by itself proof that another controller is idle: it may be a logic-one HIGH
phase in an active transfer.

The core qualifies the bus free after tBUF only when either:

- it observes a real STOP on synchronized SCL and SDA; or
- `bus_assume_free_i = '1'`, no transfer is known to have started since reset
  or the last observed STOP, and synchronized SCL and SDA remain continuously
  HIGH for the complete mode-specific tBUF interval. With
  `g_single_controller = true`, the condition on earlier transfers is dropped.

With `g_single_controller = false`, the default, the assumption serves the
initial qualification after reset. An observed START from another controller,
or local ownership of the bus, revokes it. From then on only a real STOP
followed by tBUF frees the bus, however long a logic-one HIGH phase lasts. A
LOW level is not a START and does not revoke the assumption: a bus that is LOW
at reset release, or that sees an isolated SCL LOW pulse while idle, qualifies
once both lines have been HIGH for tBUF.

`bus_assume_free_i` must be static or synchronous to `clk_i`. It is sampled
directly and is not synchronized inside the core.

Tie `bus_assume_free_i` low when reset may occur during another controller's
transfer. In that mode the core waits indefinitely for an observed STOP. Tie
it high only when system integration guarantees reset is released onto an
idle, released bus. This assumption cannot protect against resetting the core
in the middle of a foreign transfer whose current SCL and SDA levels are both
HIGH. Assertion while either line is LOW never qualifies the bus, and reset
always clears an earlier qualification.

#### Bus activity at reset release

START and STOP are recognized by comparing consecutive samples, and the first
sample is taken on the first rising `clk_i` edge with `rst_n_i` high. A START or
STOP that occurs during reset or before that edge is not seen. The bus must
therefore remain inactive throughout reset and until that edge, which is up to
one complete `clk_i` period after `rst_n_i` goes high. Allow two periods, because
an input that changes close to the edge can be resolved one sample later. When an
event is missed:

| Missed event | `bus_assume_free_i = '0'` | `bus_assume_free_i = '1'` |
| --- | --- | --- |
| START of another controller | The bus stays busy until that controller's STOP. | The transfer is unknown to the core. If SCL and SDA then stay HIGH for tBUF, the bus qualifies free and a command can generate START inside that transfer. |
| STOP of another controller | The bus stays busy until a later STOP. If none follows, a START command waits indefinitely. | The bus qualifies free after both lines have been HIGH for tBUF. |

This is a known limitation. Release reset while the bus is inactive, or tie
`bus_assume_free_i` low and ensure that a later STOP occurs.

With `g_single_controller = false`, a transfer that ends without a STOP keeps
`bus_busy_o = '1'` even with `bus_assume_free_i = '1'`. This happens when
another controller is reset in mid-transfer, and after some disturbances on a
bus without other controllers. See [bus disturbances and
recovery](#bus-disturbances-and-recovery).

For an accepted command with `cmd_start_i = '1'`:

- without local ownership, the core waits internally until the physical bus
  is qualified free, then generates an initial START;
- with local ownership, the core generates a repeated START after a complete
  tLOW preparation interval.

The waiting command keeps `cmd_ready_o` low and `busy_o` high. It does not
generate START inside another controller's transfer, provided that:

- `g_single_controller = false`;
- `clk_i` meets the [shared-bus minimum](#minimum-clock-on-a-shared-bus); and
- the bus was inactive around
  [reset release](#bus-activity-at-reset-release), or `bus_assume_free_i` is low.

Two controllers that request a free bus at nearly the same time can both
generate START, and [arbitration](#clock-stretching-and-arbitration) then
selects one.

A command without `cmd_start_i` is legal only while this core owns the bus. If
there is no ownership, the command produces a deterministic
`rsp_cmd_error_o = '1'` response without bus activity.

Ownership begins when this core successfully generates START and ends when it
generates STOP, loses arbitration, or is reset.

### Single-controller bus

The core cannot find out whether other controllers exist; the integrator can.
Set `g_single_controller => true` only when this core is the only controller
that can ever drive the bus. An observed START or local ownership then does not
revoke `bus_assume_free_i`. With `bus_assume_free_i = '1'`, the bus qualifies
free whenever SCL and SDA have been HIGH for tBUF, so a
[disturbance](#bus-disturbances-and-recovery) mistaken for a START cannot block
the controller. This is the qualification of versions before 0.2.1. With
`bus_assume_free_i = '0'`, the generic has no effect.

**Do not set `true` on a bus with more than one controller.** During another
controller's logic-one HIGH phase longer than tBUF, the core would take the bus
as free, generate START, and interrupt that transfer. Count every device that
can act as a controller, including processors, board-management controllers, and
debug adapters on a service connector. The core does not detect a wrong
setting. When in doubt, keep `false`.

STOP detection, clock synchronization, arbitration checks, and the STOP-only
margin are the same for both values.

## Clock stretching and arbitration

Whenever the controller releases SCL, it waits for synchronized physical
`scl_i = '1'` before starting the HIGH timer. SDA remains stable throughout
the wait. Stretching is indefinite; reset is the local way to abort a stuck
command.

Arbitration is checked whenever the controller transmits a released logic one
while physical SCL is high, including the NACK after a read. If physical SDA is
low, the core:

1. releases SCL and SDA;
2. clears local ownership;
3. produces one stable response with `rsp_arb_lost_o = '1'`;
4. does not generate STOP;
5. keeps physical `bus_busy_o` asserted until the winning controller issues a
   real STOP and the bus is subsequently qualified free. With
   `g_single_controller = true` there is no winning controller, and the
   [single-controller](#single-controller-bus) rule applies.

Automatic arbitration retry is intentionally left to the caller.

For a repeated START, SDA that is already LOW when SCL rises means that another
device is transmitting zero, and the core reports arbitration loss. SDA that
falls while SCL is HIGH can be the repeated START of a synchronized controller
or a disturbance. The core then waits without driving either line:

- If SCL falls while SDA is still LOW, the core joins the repeated START and
  arbitrates on the byte that follows. Only the SCL fall ends the wait in this
  way; the core does not pull SCL LOW after a hold time of its own.
- If SDA rises while SCL is still HIGH, the core reports arbitration loss. That
  rise is a STOP, so the bus qualifies free after tBUF for both values of
  `g_single_controller`.
- If SDA is held LOW and SCL stays HIGH, the command waits indefinitely, for
  both values of `g_single_controller`. The core has no timeout, so an external
  [watchdog](#recovery-procedure) on `bus_busy_o` is required.

### Clock synchronization

The controller follows the clock synchronization of UM10204 section 3.1.7.
When synchronized SCL falls during the HIGH phase of a START, repeated START,
data bit, or ACK/NACK bit, the core ends that phase, pulls SCL LOW, and starts
its own complete LOW interval. The bit keeps the SDA value sampled while SCL
was still HIGH. If SCL falls during the setup interval of a repeated START, the
core repeats the preparation LOW interval and tries again.

When every controller meets the requirements below, contending controllers with
different requested frequencies therefore advance on the same bits. Identical transfers complete in every controller. Otherwise
only a controller that sends one while another sends zero loses arbitration,
and the winning transfer is not disturbed. The resulting SCL has the longest
LOW interval and the shortest HIGH interval of the participants.

On a bus with more than one controller, observe these requirements:

- Every `lm_i2c_master` instance must meet the
  [minimum clock on a shared bus](#minimum-clock-on-a-shared-bus).
- As in UM10204 section 3.1.8, controllers that can contend with identical
  bytes must not place a repeated START or STOP where another controller
  sends a data bit, or a STOP where another sends a repeated START. The
  result is undefined.

#### Minimum clock on a shared bus

| Controllers on the bus | Minimum `g_clk_freq_hz` of every `lm_i2c_master` instance |
| --- | ---: |
| At least one uses Fast-mode timing | 3,333,334 Hz |
| All use Standard-mode timing | 638,298 Hz |

The first value also applies to an instance that is itself configured for
Standard-mode, because the shortest tHD;STA on the bus is what matters. The 8:1
ratio to `g_i2c_freq_hz` still applies. Two conditions set these values:

- Two `clk_i` periods, the synchronizer latency, must fit in the shortest
  tHD;STA of any controller on the bus. This sets the Fast-mode value. Below it,
  a waiting command can generate START after SCL has already fallen in a transfer
  that another controller has just begun. It can overwrite the first bit, make
  that controller lose arbitration, or, at still slower clocks, corrupt the byte.
- Three `clk_i` periods must fit in the shortest SCL LOW interval, so that the
  core extends LOW before SCL is released. This sets the Standard-mode value.

These are theoretical minima without margin for slow bus edges or input
metastability. Use a faster clock whenever possible.

The core cannot reject a clock that is too slow for a shared bus, because it
does not know the other controllers. Its assertions check only the minima for a
single controller, 250,001 Hz up to 100 kHz and 1,666,667 Hz above, in addition
to the 8:1 ratio.

#### SCL disturbances

The inputs have no spike filter. A LOW pulse on SCL that the core samples
during a HIGH phase ends that phase, on a single-controller bus as well. The
target can then see additional or shortened clock pulses. Provide filtering in
the I/O buffers or externally where such disturbances are possible.

## Bus disturbances and recovery

The core cannot tell a disturbance from another controller. On a bus without
other controllers, SDA pulled LOW while the core transmits a one is reported as
arbitration loss, and an SDA fall while SCL is HIGH counts as a START. What
follows depends on how the lines return HIGH and on `g_single_controller`. With
`bus_assume_free_i = '1'`:

| Bus after the disturbance | `g_single_controller = false` | `g_single_controller = true` |
| --- | --- | --- |
| SDA rose while SCL was HIGH. This is a STOP for the core. | The bus qualifies free after tBUF. The next command proceeds. | Same. |
| Both lines are HIGH, but SDA rose while SCL was LOW or together with it. No STOP was visible. | `bus_busy_o` stays high and the next START waits indefinitely. A controller reset or a STOP on the bus is required. | The bus qualifies free once both lines have been HIGH for tBUF. The next command proceeds without reset. |
| A target holds SDA LOW, for example after an extra SCL pulse. | `bus_busy_o` stays high and the next START waits indefinitely. A controller reset is not sufficient. | Same. |

The second row also applies when no arbitration loss is reported:

- A disturbance on an idle bus produces no response and no error.
- A LOW pulse on SCL while the core prepares its STOP makes it release SDA with
  SCL LOW. That command still reports [success](#stop-completion).

A repeated START also waits if a device pulls SDA LOW during its setup interval
and holds it there with SCL HIGH. When SDA rises, the command ends with
arbitration loss.

A START command that waits for the bus has been accepted. It keeps
`busy_o = '1'`, `bus_busy_o = '1'`, `cmd_ready_o = '0'`, and
`rsp_valid_o = '0'`.

With the sequencer:

- A reported loss is terminal for both values of the generic, with
  `error_o = '1'` and `err_arb_lost`. With `true` the bus becomes free without
  a reset, but the program continues only after the sequencer and its
  controller are reset.
- If no loss is reported, the program continues by itself with `true`. With
  `false` it waits with `busy_o = '1'` and `error_o = '0'`. A `WAIT_UNTIL`
  timeout does not end that wait.

With `false`, the wait is a consequence of never using a bus that may belong to
another controller. Versions before 0.2.1 behaved as `true` does in this table.

### Recovery procedure

The core has no timeout on a busy bus, for either value of the generic. Use an
external watchdog on `bus_busy_o`:

1. Restart the watchdog whenever `bus_busy_o = '0'`, and sample it on every
   rising `clk_i` edge. Between consecutive transfers it can be low for a single
   cycle, or not at all: if another controller generates START after the minimum
   tBUF, `bus_busy_o` stays high across both transfers. Set the limit above the
   longest continuous bus occupancy, which can span several consecutive transfers
   of any controllers and includes clock stretching, not above the longest single
   transfer. The sequencer example provides `bus_busy_o` for this purpose.
2. When the watchdog expires with both lines HIGH, assert `rst_n_i` low on at
   least one rising `clk_i` edge with `bus_assume_free_i = '1'`. Reset the
   sequencer and its controller together. The sequencer restarts from
   instruction zero and repeats every write.
3. If SDA is LOW, resetting the controller is not sufficient. Release the
   target first: reset or power-cycle it, or hold the controller in reset while
   external open-drain logic sends SCL pulses until SDA is HIGH, normally at
   most nine, and then a STOP. Observe the bus timing limits. Then continue
   with step 2.
4. Repeat the interrupted transfer. The target may have acted on part of it.

With `bus_assume_free_i = '0'`, reset does not free the bus. Only a STOP on the
bus does. On a bus with other controllers, use this procedure only when they
are all known to be idle, because reset discards the evidence of a transfer in
progress.

### STOP completion

For a command that appends STOP, and for STOP-only, the core waits for SCL to
rise, observes tSU;STO, releases SDA, and responds. It does not check that SDA
rises or that SCL is still HIGH. A response without NACK, arbitration loss, or
command error therefore confirms the byte, but not that a STOP appeared on the
bus. No STOP appears when:

- another device holds SDA LOW, or SCL is LOW, when the core releases SDA; or
- another controller has sent identical bytes and continues with a zero data
  bit where this core sends STOP. The bus then carries only the other
  controller's later STOP, and the target receives its additional bytes as part
  of the same transfer. This is one of the undefined combinations listed under
  [clock synchronization](#clock-synchronization).

The sequencer reports `done_o` or advances to its next instruction in the same
way. In these cases, with `g_single_controller = false`, `bus_busy_o` stays high
after the response and the next START waits for a STOP. Where the distinction
matters, on a bus without other controllers, wait for `bus_busy_o = '0'` before
treating the transfer as closed. It falls about tBUF after a STOP.

With `g_single_controller = true` and `bus_assume_free_i = '1'`,
`bus_busy_o = '0'` shows only that both lines have been HIGH for tBUF. The
target may not have seen a STOP. It then stays in the old transfer until the
next START.

## Transfer examples

The caller transmits a 7-bit address as `address[6:0] & direction`. Address
`0x50` is therefore `0xA0` for write and `0xA1` for read.

### Register write

Write `0xA5` to register `0x12` at address `0x50`:

| Command | START | STOP | STOP_ONLY | READ | DATA |
| --- | ---: | ---: | ---: | ---: | --- |
| Address + write direction | 1 | 0 | 0 | 0 | `0xA0` |
| Register index | 0 | 0 | 0 | 0 | `0x12` |
| Payload | 0 | 1 | 0 | 0 | `0xA5` |

Require `rsp_nack_o = '0'` on each write response.

### Combined register read

Read register `0x12` from address `0x50`:

| Command | START | STOP | STOP_ONLY | READ | NACK | DATA |
| --- | ---: | ---: | ---: | ---: | ---: | --- |
| Address + write direction | 1 | 0 | 0 | 0 | ignored | `0xA0` |
| Register index | 0 | 0 | 0 | 0 | ignored | `0x12` |
| Repeated START + read direction | 1 | 0 | 0 | 0 | ignored | `0xA1` |
| Read final byte | 0 | 1 | 0 | 1 | 1 | ignored |

For a multi-byte read, use `cmd_nack_i = '0'` to ACK every byte except the
last, then use `cmd_nack_i = '1'` to NACK the final byte.

### NACK recovery

If an address or data write returns `rsp_nack_o = '1'` without an appended
STOP, submit a command with `cmd_stop_only_i = '1'`. The response reports that
the core has finished its STOP sequence and released the bus; see
[STOP completion](#stop-completion). No dummy data byte is placed on the bus.

## Target application examples

The target deliberately assigns no meaning to byte values. A register index,
payload, command, or memory pointer is an application-level convention above
this core.

### Small target write

For target address `0x52`, a controller sends address byte `0xA4` followed by
`0x12` and STOP:

1. `addressed_o` pulses, `active_o = '1'`, and `read_o = '0'`.
2. `rx_valid_o` rises with `rx_data_o = 0x12`.
3. The application presents `rx_ready_i = '1'` and `rx_nack_i = '0'` on one
   rising `clk_i` edge, consuming and ACKing the byte.
4. STOP clears `active_o` and pulses `stop_o`.

To reject `0x12`, the application performs the same handshake with
`rx_nack_i = '1'`. The target sends NACK and accepts no later byte in that
transfer.

### Small target read

For address byte `0xA5`, the target pulses `addressed_o` with `read_o = '1'`
and asserts `tx_ready_o`. The application holds `tx_valid_i = '1'` and
`tx_data_i = 0x3C` until the handshake edge. The target then transmits `0x3C`.
If the controller ACKs, `tx_ready_o` requests another byte. If it NACKs, no
new byte is requested.

### Controller and target integration

The two cores can share the same resolved open-drain bus in a system or
testbench:

```vhdl
s_scl <= '0' when
  s_controller_scl_low = '1' or s_target_scl_low = '1'
  else '1';
s_sda <= '0' when
  s_controller_sda_low = '1' or s_target_sda_low = '1'
  else '1';

-- Feed s_scl and s_sda to scl_i and sda_i on both lm_i2c_master and
-- lm_i2c_target. Connect each entity's drive-low outputs to the corresponding
-- controller or target terms above.
```

For a write to target `0x52`, `lm_i2c_master` first submits `0xA4` with START,
then submits the payload byte. The target pulses `addressed_o` and delivers the
payload through RX. For a read, the controller submits `0xA5`, the target
accepts TX data, and the controller submits a read command. A combined
register-style transfer is built from a write address and application-defined
index, repeated START with `0xA5`, then one or more read commands. The target
core itself does not store or increment the index.

## Autonomous I2C sequencer

Use `lm_i2c_sequencer` to initialize external devices, poll status bits, and
publish periodic register reads from a static program. The sequencer issues
byte commands to one `lm_i2c_master`. The controller owns all bus timing,
START/STOP generation, arbitration, and clock stretching. Give the
sequencer exclusive use of the controller while `busy_o` is high, including
between transactions. Set `bus_assume_free_i` and `g_single_controller` on the
controller according to the [bus-free policy](#ownership-and-bus-free-behavior).

Analyze `src/lm_i2c_seq_pkg.vhd` before `src/lm_i2c_sequencer.vhd` and your
program package. For the complete example, also analyze
`src/lm_i2c_master.vhd` and `examples/sequencer/example_program_pkg.vhd`
before `examples/sequencer/example_sequencer.vhd`. The example exposes the
controller's open-drain drive enables, resolved pad inputs, and `bus_busy_o`.
It sets `g_single_controller => true`, which is valid only if no other
controller can drive the bus. GHDL analyzes and synthesizes the concrete example
using VHDL-93.

### Sequencer generics and ports

Set `g_clk_freq_hz` to the positive system-clock frequency in hertz
(up to 2,147,483,647), and `g_program : t_i2c_program` to the constant
program. Both generics are required. The sequencer starts automatically
after synchronous reset release.

| Port(s) | Direction | Type and contract |
| --- | --- | --- |
| `clk_i`, `rst_n_i` | in | `std_logic`. Clock and active-low synchronous reset shared with the controller. |
| `cmd_valid_o`, `cmd_start_o`, `cmd_stop_o`, `cmd_stop_only_o`, `cmd_read_o`, `cmd_nack_o` | out | `std_logic`. Connect to the corresponding controller `cmd_*_i` ports. |
| `cmd_data_o` | out | `std_logic_vector(7 downto 0)`. Controller transmit byte. |
| `cmd_ready_i` | in | `std_logic`. Connect to controller `cmd_ready_o`. |
| `rsp_valid_i`, `rsp_nack_i`, `rsp_arb_lost_i`, `rsp_cmd_error_i` | in | `std_logic`. Connect to the corresponding controller `rsp_*_o` ports. |
| `rsp_data_i` | in | `std_logic_vector(7 downto 0)`. Controller received byte. |
| `rsp_ready_o` | out | `std_logic`. Connect to controller `rsp_ready_i`. |
| `busy_o` | out | `std_logic`. High during execution, controller handshakes, recovery, delays, periodic intervals, and result backpressure. Low in reset, at finite completion, and at terminal error. |
| `delay_wait_o` | out | `std_logic`. Informational only. High during explicit timer-wait states for delays, polling intervals, and periodic intervals. It excludes the `WAIT_UNTIL` comparison/dispatch cycle, so a polling interval that rounds to one system-clock cycle may leave it low. Exact elapsed polling time requires a separate measurement. |
| `cfg_done_o` | out | `std_logic`. High from `CONFIG_DONE` until reset, including during monitoring and after any later error. |
| `done_o`, `error_o` | out | `std_logic`. Mutually exclusive sticky finite-program success and terminal failure flags. |
| `error_code_o`, `error_cleanup_o` | out | `t_i2c_seq_error`. Primary and secondary failure codes, valid when `error_o` is high. |
| `error_pc_o` | out | `t_i2c_pc`. Zero-based failing instruction index, valid when `error_o` is high. |
| `error_expected_o`, `error_observed_o` | out | `t_i2c_word`. Full words for compare failures, zero for other errors. |
| `result_valid_o`, `result_ready_i` | out, in | `std_logic`. A rising edge with both high consumes one result. |
| `result_id_o` | out | `t_i2c_result_id`. Opaque application-defined metadata. IDs may repeat. |
| `result_dev_o` | out | `std_logic_vector(6 downto 0)`. Unshifted device address. |
| `result_reg_o`, `result_data_o` | out | `t_i2c_word`. Register address and value. Eight-bit quantities are zero-extended. |

Commands are held stable until accepted. The sequencer waits for exactly one
response per command before presenting another. A READ publishes its result
after the response to the final byte and its appended STOP. It keeps every
field stable with VALID high until the application accepts it. The sequencer
holds the current instruction and leaves the bus released while the result is
pending. VERIFY and WAIT_UNTIL consume values internally.

The result tuple is `result_id_o`, `result_dev_o`, `result_reg_o`, and
`result_data_o`. Two READ instructions may use the same `result_id`, including
reads of different devices or registers. An application can require unique IDs
for its own use.

### Static program format

`t_i2c_program` is an unconstrained array of `t_i2c_instruction` records.
Supply 2 to 256 instructions with ascending indices starting at zero.
The record or the named-argument `f_instruction` constructor expresses the
same format used by the [JSON configuration generator](#json-configuration-generator).

| Field | Type or range | Default in `f_instruction` |
| --- | --- | --- |
| `opcode` | `t_i2c_opcode`, see instruction table | Required |
| `device` | `t_i2c_device` (0..127), with 0x08..0x77 allowed for register operations | 0 |
| `reg_addr`, `value`, `mask` | `t_i2c_word` (`std_logic_vector(15 downto 0)`), binary bits | `x"0000"` |
| `addr_width`, `data_width` | `t_i2c_width` (`width_8`, `width_16`) | `width_8` |
| `addr_order`, `data_order` | `t_i2c_byte_order` (`msb_first`, `lsb_first`) | `msb_first` |
| `delay_ms`, `poll_ms`, `timeout_ms`, `loop_ms` | `t_i2c_ms` (0..65,535 milliseconds) | 0 |
| `result_id` | `t_i2c_result_id` (0..255) | 0 |

The common register operands are `device`, `reg_addr`, `addr_width`,
`data_width`, `addr_order`, and `data_order`.

| Opcode | Semantic operands | Behavior |
| --- | --- | --- |
| `op_write` | Common register operands, `value` | Write one register. |
| `op_read` | Common register operands, `result_id` | Read one register and publish the result tuple. |
| `op_verify` | Common register operands, `value`, `mask` | Read once and require a masked match. |
| `op_delay` | `delay_ms` | Wait for the duration. Zero advances at dispatch. |
| `op_wait_until` | Common register operands, `value`, `mask`, `poll_ms`, `timeout_ms` | Read immediately and poll for a masked match. |
| `op_config_done` | None | Latch configuration success. Supply exactly one marker. |
| `op_loop_begin` | None | Start the periodic pass after the configuration marker. |
| `op_loop_end` | `loop_ms` | Repeat the nonempty register-instruction body. Ends a periodic program. |
| `op_end_program` | None | Latch finite-program success and stop. Ends a finite program. |

Use ordinary unshifted 7-bit device addresses from `0x08` through `0x77`.
Resolve the address and data widths explicitly from the device's register
protocol. A numerically small address or value can still require a 16-bit
wire representation. Resolve byte order explicitly and independently for
each 16-bit quantity. Byte order has no wire effect on 8-bit fields. I2C
bits within each byte travel MSB first.

The constructor defaults remain available for handwritten VHDL. Omitting
operands selects register zero, value zero, 8-bit address and data widths,
and MSB-first order wherever those defaults apply. Check these choices
against the device protocol before relying on them.

Width-8 addresses, written or expected values, and masks must have zero
upper bytes. Compare masks must be nonzero. Poll intervals, timeouts, and
loop intervals must be positive. Execution ignores unused operands.
The JSON generator rejects unexpected fields for the selected operation.
Program assertions check the used operands and structure
at elaboration. A program has at most one loop, with no instructions after
its final `LOOP_END` or `END_PROGRAM`.

A write issues START with the device's write address, then register-address
and data bytes, then STOP. For example, a 16-bit MSB-first write of `0x1234`
to 8-bit register `0x05` of device `0x48` transmits `90 05 12 34`.
A combined read issues START with the write address, register-address bytes,
and repeated START with the read address. The controller ACKs the first data
byte of a 16-bit read and NACKs the final byte before STOP. An 8-bit read
NACKs its only data byte. Every register operation uses a separate
transaction. Verification compares `(received and mask) = (value and mask)`.

### Timing, completion, and reset

The sequencer precomputes each duration as
`ceil(g_clk_freq_hz * milliseconds / 1000)` using unsigned arithmetic.
Saturating countdowns run in the system-clock domain. The programmed duration
rounds up by less than one clock period. Instruction dispatch and handshake
latencies add time at instruction boundaries. Put a DELAY at index zero to
wait before touching a device after reset.

WAIT_UNTIL measures the deadline from presentation of its first START
command. It counts controller stalls, byte transfers, and polling delays.
The retry interval starts when the sequencer consumes the previous
unsuccessful read's final response. The next START command is presented on
the due clock if it is strictly before the deadline. The deadline wins a tie
with a retry. A matching final response consumed one clock before the
deadline succeeds, even if comparison dispatch occurs at the deadline.
A matching final response consumed on or after the deadline times out.
An already presented transaction follows the normal command and response
handshakes through completion before the sequencer reports a timeout.
A bus error during that transaction takes precedence.

**The polling deadline cannot bound an outstanding I2C transaction.**
The controller supports indefinite bus-availability waits and clock
stretching. If it never responds, the sequencer cannot produce a terminal
timeout. Reset both cores together if the application needs to abort, and
follow the [recovery procedure](#recovery-procedure) if the bus is blocked.

The first periodic pass begins immediately at LOOP_BEGIN. Subsequent
passes are scheduled start-to-start from the preceding pass's beginning,
including time spent on bus transactions and result backpressure.
If the pass overruns, its successor starts as soon as the current pass
finishes and establishes a new timing reference. The sequencer never
queues overlapping or missed passes. A periodic program stays busy until
reset or failure.

Reset the sequencer and its connected controller together. The clock edge
sampling reset cancels any current command and clears status, diagnostics,
the result handshake, read data, and timers. Execution resumes from
instruction zero after release. Reset releases the local bus drivers
without guaranteeing a legal physical STOP. The controller's usual
bus-free qualification applies after reset.

### Sequencer errors

| Code | Terminal cause |
| --- | --- |
| `err_none` | Reset value and indication of no secondary cleanup error. |
| `err_address_nack` | NACK on the device write or read address. |
| `err_register_nack` | NACK on a register-address byte. |
| `err_data_nack` | NACK on a register-data write byte. |
| `err_arb_lost` | Arbitration lost. The sequencer issues no STOP. |
| `err_master_command` | Unexpected command or ownership failure. The sequencer issues no further commands. |
| `err_verify` | Masked comparison failed. |
| `err_poll_timeout` | No in-time masked match. Observed data is from the last completed read. |

NACK ends the register operation. If the NACKed command left the controller
owning the bus, the sequencer issues STOP-only and consumes its response
before entering terminal error. A NACK on a byte command that appended STOP
needs no cleanup. A cleanup arbitration loss or command error is exposed
through `error_cleanup_o` while the primary NACK code and PC are preserved.
All terminal diagnostics stay stable until reset. Bus errors, compare
failures, and timeouts never advance the program. The sequencer supports
conventional register transactions and a single periodic loop. Runtime
program loading, automatic retry, burst transfers, and command arbitration
are outside its scope.

### Complete example program

The fictional devices below illustrate startup delay, writes with readback,
PLL-lock polling on a second address, and one-second monitoring. Connect
the result handshake to your application and identify the three reads by ID.
The same constant is compiled and synthesized in the example top.

```vhdl
library ieee;
use ieee.std_logic_1164.all;

use work.lm_i2c_seq_pkg.all;

package example_program_pkg is
  constant C_EXAMPLE_PROGRAM : t_i2c_program := (
    f_instruction(opcode => op_delay, delay_ms => 100),
    f_instruction(opcode => op_write, device => 16#48#, reg_addr => x"0005",
                  data_width => width_16, value => x"1234"),
    f_instruction(opcode => op_verify, device => 16#48#, reg_addr => x"0005",
                  data_width => width_16, value => x"1234", mask => x"FFFF"),
    f_instruction(opcode => op_write, device => 16#48#, reg_addr => x"0006",
                  data_width => width_16, value => x"3456"),
    f_instruction(opcode => op_verify, device => 16#48#, reg_addr => x"0006",
                  data_width => width_16, value => x"3456", mask => x"FFFF"),
    f_instruction(opcode => op_wait_until, device => 16#68#, reg_addr => x"0010",
                  value => x"0001", mask => x"0001", poll_ms => 10, timeout_ms => 500),
    f_instruction(opcode => op_config_done),
    f_instruction(opcode => op_loop_begin),
    f_instruction(opcode => op_read, device => 16#48#, reg_addr => x"0003",
                  data_width => width_16, result_id => 0),
    f_instruction(opcode => op_read, device => 16#48#, reg_addr => x"0004",
                  data_width => width_16, result_id => 1),
    f_instruction(opcode => op_read, device => 16#48#, reg_addr => x"0005",
                  data_width => width_16, result_id => 2),
    f_instruction(opcode => op_loop_end, loop_ms => 1000)
  );
end package example_program_pkg;
```

## JSON configuration generator

Describe board initialization and monitoring in JSON for review before
synthesis. The generator parses and validates the input, resolves symbolic
device profiles and expands each operation into an ordered program. The
inspection listing and the VHDL emitter use the same validated instructions.
The FPGA runs the sequencer with a static VHDL constant. Python runs only at
build time.

```text
JSON configuration
  -> deterministic Python generator
  -> static VHDL package
  -> lm_i2c_sequencer
  -> lm_i2c_master
  -> external I2C devices
```

See the [generator quick start](#generator-quick-start) for the VHDL
compilation order and `g_program` association. A handwritten program package
can also supply the constant directly, as in the
[complete example program](#complete-example-program). For READ results,
consume the ID, device, register, and data tuple with the
`result_valid_o`/`result_ready_i` handshake.

### Drafting a device configuration

1. Identify the register definitions and initialization sequence in each
   device's datasheet.
2. Write a JSON description, or have an external assistant draft it from
   those requirements.
3. Check device addresses, register values, masks, and timing against the
   datasheets.
4. Run `validate` to check schema, operand ranges, and program size.
5. Run `inspect` to see the expanded instructions.
6. Review the instruction order and resolved operands against the intended
   transactions and timing.
7. Run `generate` to produce the VHDL package.
8. Integrate the package and verify the resulting FPGA application against
   the device requirements.

The generator is deterministic and runs locally without network access or an
external service. Schema validation checks structure and representability.
Device-specific register correctness requires datasheet review and
application verification.

### Schema version 1

Input is UTF-8 without a BOM, with one JSON object. The parser rejects
duplicate keys at every level, trailing content, malformed JSON, `NaN` and
`Infinity` (including negative infinity). Input is limited to 1 MiB and
decimal integer tokens to 1,024 digits. The parser rejects excessive nesting.
Every object rejects unknown fields, and none of the fields accepts `null`.

| Top-level field | Required | Meaning |
| --- | --- | --- |
| `schema_version` | Yes | JSON integer `1`. |
| `protocol` | Yes | Exactly the string `"i2c"`. Other values, spellings and types are rejected. |
| `name` | Yes | Lowercase base name of the generated package `<name>_pkg`. Use ASCII letters, digits and single internal underscores, beginning with a letter. The emitted `<name>_pkg` identifier must not be a VHDL reserved word or collide with a design unit in this repository, so `lm_i2c_seq` and `example_program` are rejected. Reserved words such as `register` are accepted as base names because `register_pkg` is a legal identifier. |
| `devices` | Yes | Object of device profiles keyed by nonempty, case-sensitive strings. It may be empty when the program has no register operations. |
| `configuration` | Yes | Ordered array of operations. It may be empty. |
| `startup_delay_ms` | No | Integer 0–65,535. Omitted or zero means no startup instruction. |
| `monitoring` | No | Object with exactly `interval_ms` (integer 1–65,535) and `operations` (a nonempty array of register operations). |

| Device profile field | Required | Meaning |
| --- | --- | --- |
| `address` | Yes | Ordinary unshifted 7-bit I2C address, `0x08` through `0x77`. |
| `register_address_bits` | Yes | JSON integer `8` or `16`. |
| `register_data_bits` | Yes | JSON integer `8` or `16`. |
| `register_address_byte_order` | For 16-bit register addresses | `msb_first` or `lsb_first`. |
| `register_data_byte_order` | For 16-bit register data | `msb_first` or `lsb_first`. |

Byte order has no wire effect on an 8-bit field. Both valid tokens on such
a field normalize to `msb_first`, as does omission. The pre-release names
`address_byte_order` and `data_byte_order` are rejected with a diagnostic
naming the replacement field. Multiple symbolic
profiles may share an address, for example when one device uses different
register formats. An in-range number can also be the result of an accidental
shift, so verify addresses against the datasheet. The generator uses the
supplied number directly.

Device and register addresses, values, expected values and masks accept
nonnegative JSON integers or strings with a `0x` or `0X` prefix followed by
ASCII hexadecimal digits. Whitespace, separators, other bases, unprefixed
numeric strings, booleans and floating-point values are rejected as numeric
operands. Timing fields, schema version, widths and IDs require JSON integers.
Register addresses fit the configured address width, and data operands fit
the configured data width. Widths come from the profile.

| `op` | Required fields in addition to `op` | Optional fields | Expansion |
| --- | --- | --- | --- |
| `write` | `device`, `register`, `value` | `verify` | WRITE. Omit `verify` or set it to `false` for one instruction. `true` adds a VERIFY expecting the written value under a full-width mask. `{"mask": "0xF0"}` adds a VERIFY using that mask. |
| `read` | `device`, `register`, `id` | | READ publishes the result tuple. IDs are opaque integers from 0 to 255 and may repeat. |
| `verify` | `device`, `register`, `expected`, `mask` | | VERIFY reads once and compares the masked value. |
| `delay` | `delay_ms` | | DELAY takes an integer from 0 to 65,535. An explicit zero remains in the program. Configuration only. |
| `wait_until` | `device`, `register`, `expected`, `mask`, `poll_interval_ms`, `timeout_ms` | | WAIT_UNTIL polls for a masked match. Each duration is an integer from 1 to 65,535. A timeout shorter than the interval is allowed. |

Masks must be nonzero. Use readback verification only on registers that the
datasheet permits reading and comparing. Registers may be write-only,
self-clearing, volatile, or have read side effects. The generator checks
structure and representability. Electrical compatibility and register
semantics require review against the device datasheet.

A positive startup delay precedes configuration. Configuration operations
retain their array order, including repeated writes. The generator appends
one CONFIG_DONE, then END_PROGRAM for finite execution, or LOOP_BEGIN,
monitoring operations and LOOP_END for periodic execution. The first
monitoring pass begins immediately. Later passes use start-to-start timing
without queueing missed iterations. Backpressure can delay execution, and
errors stop the sequencer. The WAIT_UNTIL timeout is a polling deadline.
Indefinite clock stretching can defer terminal timeout reporting. See
[sequencer timing](#timing-completion-and-reset) for the runtime contract.
The program limit is 256 expanded instructions, including automatic
verification and all inserted markers.

The application-level names (`schema_version`, `protocol`, `name`,
`devices`, `startup_delay_ms`, `configuration`, `monitoring` and the
operation names) are chosen so that a separate SPI generator can use the
same conventions with `"protocol": "spi"`. This repository implements only
I2C and has no dependency on any SPI tool.

### Board example and diagnostics

The fictional [board example](examples/config/board_config.json) expands to
12 instructions. Its ADC and PLL profiles set register address and data
widths and byte orders independently. After a startup delay, the program
writes two ADC registers with automatic readback verification and polls a PLL
status bit for lock. Once configuration completes, it reads three ADC
registers at a one-second monitoring interval and labels the results with
application IDs 0, 1, and 2.

```bash
python3 tools/gen_i2c_config.py validate examples/config/board_config.json
python3 tools/gen_i2c_config.py inspect examples/config/board_config.json
python3 tools/gen_i2c_config.py generate examples/config/board_config.json --output board_config_pkg.vhd
```

When `error_o` is high, look up the zero-based `error_pc_o` in the `PC` column
of `inspect` for the JSON used to build the FPGA image. The `SOURCE` column
identifies the originating operation, even when one operation expands into
several instructions. For example, PC 2 maps to `configuration[0].verify`,
the automatic readback of the first ADC write. PC 5 maps to `configuration[2]`,
the PLL poll. Check `error_code_o` for the cause and, for compare failures,
check `error_expected_o` and `error_observed_o` for the words involved.

Source labels are stable:

| Instruction | Source |
| --- | --- |
| Startup DELAY | `startup_delay_ms` |
| Configuration operation | `configuration[N]` |
| Automatic VERIFY of a configuration write | `configuration[N].verify` |
| Monitoring operation | `monitoring.operations[N]` |
| Automatic VERIFY of a monitoring write | `monitoring.operations[N].verify` |
| CONFIG_DONE | `(end of configuration)` |
| END_PROGRAM | `(end of program)` |
| LOOP_BEGIN | `monitoring` |
| LOOP_END | `monitoring.interval_ms` |

Source labels and symbolic device names are inspection metadata only.

### Output and diagnostics

Generation writes UTF-8 without a BOM, using LF and a final newline. The same
generator version produces byte-identical VHDL for equivalent inputs
regardless of JSON whitespace, object-key order, decimal or hexadecimal
spelling, working directory, output location or operating system. Array
order controls execution. Generated headers contain no timestamps or paths.

`generate` requires `--output` and an existing parent directory. The output
cannot be the input file or an alias of it, a symbolic link, a directory or
another nonregular file. The generator rejects nonregular paths during
inspection and uses `O_NOFOLLOW` and `O_NONBLOCK` where supported.
`O_NOFOLLOW` is unavailable on some platforms, including Windows in the
current implementation. Before reading, the generator verifies that the
descriptor refers to a regular file and that another inspection of the path
still identifies that file. A concurrent substitution can still cause the
open to follow an unexpected path or open a special file. The generator does
not intentionally read special-file contents.

- An existing output with identical bytes is reported as `Unchanged` and is
  not rewritten, so its inode, permissions and modification time remain.
- A different existing regular file requires `--force`.
- Output is staged in a temporary file in the destination directory and
  published only after validation.
- Omit `--force` when overwriting must be prevented. A new output is published
  with a filesystem hard link.
  Publication is atomic and fails rather than replace a file that another
  process creates at the same path during generation. If that file has
  identical bytes, generation reports `Unchanged` and keeps it. A different
  file is kept and generation fails.
- `--force` authorizes atomic replacement of the directory entry at the
  specified output path. The generator rejects a symlink, directory, other
  nonregular file or input alias if it sees one during the final inspection.

These inspections are defensive checks. The destination can still change
between the final inspection and replacement. Run the generator in trusted
directories and avoid renaming or replacing the input or output paths
concurrently.

On POSIX systems a new output receives ordinary creation permissions, mode
`0666` masked by the process umask: `0644` for umask `0022`, `0664` for
`0002` and `0600` for `0077`. For forced replacement of an existing POSIX
output, the generator creates the staging file with the read and write bits
from the initial inspection, subject to the umask. It then applies those bits
through the descriptor before writing. It does not carry over execute or
special bits. Replacement publishes a new file and does not preserve
ownership, extended attributes or other metadata. The generator does not
explicitly manage Windows ACLs. The replaced file's ACL is not guaranteed to
be preserved.

No-force publication requires hard-link support on the destination
filesystem. If the link cannot be created, generation fails, writes nothing
and reports the operating-system error. The diagnostic says when the error
identifies an unsupported operation. A permission error is reported as
ambiguous, because it can mean either missing hard-link support or a policy
that forbids linking. The generator never falls back to replacement. Hard-link
publication is verified on Linux and Windows NTFS in CI. FAT, exFAT, network
filesystems and macOS have not been tested.

Temporary staging files are removed after success and failure. If removal
fails, the generator keeps the primary result and prints a separate
`warning: output file cleanup:` line naming the leftover file. A published or
unchanged output still exits with status 0, and a failed generation still
reports its original error with status 1.

Exit status is 0 for success, 1 for input, validation or output failure, and
2 for command-line usage errors. Diagnostics go to stderr with categories
for input access, JSON parsing, schema structure, invalid operand values or
program structure, and output access. A diagnostic such as
`semantic error: configuration[0].value: 0x1234 exceeds 8-bit data width`
points to the relevant field. The inspection PC matches the sequencer's
`error_pc_o` for runtime failures, and its source label identifies the JSON
operation.

## Timing and achieved frequency

All published minimum times are converted to system-clock cycles with ceiling
division. Standard-mode limits are selected through 100 kHz; Fast-mode limits
are selected above 100 kHz through 400 kHz.

The internal values are conceptually:

```text
period_cycles = ceil(g_clk_freq_hz / g_i2c_freq_hz)
hold_cycles   = ceil(g_clk_freq_hz * 300 ns)
low_cycles    = max(ceil(g_clk_freq_hz * tLOW),
                    hold_cycles + ceil(g_clk_freq_hz * tSU;DAT))
high_cycles   = max(ceil(g_clk_freq_hz * tHIGH),
                    period_cycles - low_cycles)
repeat_total  = max(high_cycles,
                    ceil(g_clk_freq_hz * tSU;STA) +
                    ceil(g_clk_freq_hz * tHD;STA))
```

The controller does not change the next SDA value until the deliberate hold
interval has elapsed after pulling SCL low. The remainder of tLOW preserves
the required data setup before SCL is released. STOP-only uses the same
remainder between its SDA-LOW request and the SCL release, which tolerates a
slow SDA fall.

Repeated START reserves the mode-minimum hold interval and assigns the
remaining `repeat_total` cycles to setup. Consequently its setup and hold
minima are preserved while its complete HIGH side is never shorter than a
normal requested-frequency HIGH interval.

With no target stretching, the resolved SCL period is approximately:

```text
(low_cycles + high_cycles + 3) / g_clk_freq_hz
```

The additional cycles cover SCL release, the two input synchronizer stages,
and FSM observation before the HIGH timer runs. An asynchronous target release
can add up to one more `clk_i` cycle depending on its phase relative to the
system clock. This is a conservative timing model, not an exact-cycle promise.
Ceiling division and synchronization keep the achieved SCL frequency at or
below the requested value. Clock stretching reduces it further. On a bus with
other controllers, [clock synchronization](#clock-synchronization) can shorten
the HIGH interval to that of the fastest participant.

## Resource usage

These are results after place and route, not synthesis estimates. They are
indicative: another device, tool version, option, clock constraint, or
surrounding design changes them. No configuration has been tested on a board.

| Tool | Version | Device | Method |
| --- | --- | --- | --- |
| Vivado | 2024.1 | Artix-7 `xc7a35tcpg236-1` | Out of context |
| Quartus Prime Lite | 25.1std.0 Build 1129 | Cyclone IV E `EP4CE22F17C6` | Virtual pins, except the clock |
| Diamond, LSE | 3.14.0.75.2 | ECP5 `LFE5U-25F-6BG381C` | Ordinary I/O, no pin assignments |
| Diamond, Synplify Pro | 3.14.0.75.2 | ECP5 `LFE5U-25F-6BG381C` | Ordinary I/O, no pin assignments |
| ISE | 14.7 | Spartan-6 `xc6slx9-2ftg256` | Ordinary I/O, no pin assignments |

The controller and target rows measure commit `ec8c0c5`; the sources of both
cores are identical in v0.2.1. The sequencer rows measure the source released
with v0.2.1. Every row uses `g_clk_freq_hz = 50_000_000`, a 20 ns clock
constraint, and the default synthesis and place-and-route options of the tool,
ISE included. The Vivado flow includes `phys_opt_design`. In parentheses is the
change from v0.2.0 (commit `79ccb2a`), measured in the same way.

| Configuration | Tool | LUT | FF | BRAM | DSP | WNS | Fmax |
| --- | --- | ---: | ---: | ---: | ---: | ---: | ---: |
| Controller, 100 kHz | Vivado | 207 (+49) | 62 (+2) | 0 | 0 | 13.9 ns | 165 MHz |
| | Quartus | 308 (-16) | 89 (+3) | 0 | 0 | 13.1 ns | 145 MHz |
| | LSE | 310 (+42) | 89 (+3) | 0 | 0 | 11.3 ns | 115 MHz |
| | Synplify Pro | 258 (+41) | 89 (+3) | 0 | 0 | 10.4 ns | 104 MHz |
| | ISE | 255 (+32) | 73 (+2) | 0 | 0 | 12.8 ns | 140 MHz |
| Controller, 100 kHz, `g_single_controller` | Vivado | 191 (+33) | 61 (+1) | 0 | 0 | 12.6 ns | 136 MHz |
| | Quartus | 306 (-18) | 88 (+2) | 0 | 0 | 13.1 ns | 145 MHz |
| | LSE | 304 (+36) | 88 (+2) | 0 | 0 | 9.6 ns | 96 MHz |
| | Synplify Pro | 254 (+37) | 88 (+2) | 0 | 0 | 10.7 ns | 107 MHz |
| | ISE | 253 (+30) | 72 (+1) | 0 | 0 | 13.1 ns | 145 MHz |
| Controller, 400 kHz | Vivado | 204 (+54) | 59 (+2) | 0 | 0 | 13.2 ns | 146 MHz |
| | Quartus | 308 (+23) | 86 (+3) | 0 | 0 | 13.2 ns | 147 MHz |
| | LSE | 291 (+28) | 86 (+3) | 0 | 0 | 10.9 ns | 109 MHz |
| | Synplify Pro | 314 (+74) | 86 (+3) | 0 | 0 | 9.1 ns | 92 MHz |
| | ISE | 249 (+50) | 66 (+1) | 0 | 0 | 13.4 ns | 152 MHz |
| Controller, 400 kHz, `g_single_controller` | Vivado | 198 (+48) | 58 (+1) | 0 | 0 | 13.8 ns | 160 MHz |
| | Quartus | 303 (+18) | 85 (+2) | 0 | 0 | 12.9 ns | 140 MHz |
| | LSE | 282 (+19) | 85 (+2) | 0 | 0 | 10.0 ns | 100 MHz |
| | Synplify Pro | 308 (+68) | 85 (+2) | 0 | 0 | 10.0 ns | 100 MHz |
| | ISE | 242 (+43) | 74 (+9) | 0 | 0 | 13.5 ns | 154 MHz |
| Target, 100 or 400 kHz | Vivado | 110 (0) | 72 (0) | 0 | 0 | 13.8 ns | 160 MHz |
| | Quartus | 254 (0) | 97 (0) | 0 | 0 | 13.3 ns | 148 MHz |
| | LSE | 226 (0) | 97 (0) | 0 | 0 | 11.3 ns | 115 MHz |
| | Synplify Pro | 186 (0) | 97 (0) | 0 | 0 | 11.8 ns | 122 MHz |
| | ISE | 197 (0) | 99 (0) | 0 | 0 | 14.0 ns | 166 MHz |
| Sequencer example, 100 kHz | Vivado | 522 (+9) | 215 (+1) | 0 | 0 | 11.9 ns | 124 MHz |
| | Quartus | 785 (-21) | 263 (+1) | 0 | 0 | 11.4 ns | 116 MHz |
| | LSE | 1013 (+18) | 245 (+5) | 0 | 0 | 5.7 ns | 70 MHz |
| | Synplify Pro | 669 (n/a) | 246 (n/a) | 0 | 0 | 6.7 ns | 75 MHz |
| | ISE | Not supported | | | | | |

- The LUT column counts Slice LUTs on Artix-7 and Spartan-6, logic elements on
  Cyclone IV, and LUT4s on ECP5. These are different, so the counts are not
  comparable between families. No LUT is used as memory.
- Quartus, LSE, and Synplify Pro use one flip-flop for each state of the
  controller. Vivado and ISE encode the state in five bits. The ISE rows use the
  default options, so their counts also include replicated registers.
- v0.2.0 has no `g_single_controller`, so both values are compared with the same
  v0.2.0 result.
- `g_i2c_freq_hz` only selects configuration checks in the target. Both speeds
  give the same netlist.
- The sequencer row contains `lm_i2c_sequencer` with the program in
  `example_program_pkg.vhd` and a controller with `g_single_controller = true`.
  Another program uses different resources. Synplify Pro cannot synthesize the
  sequencer of v0.2.0, so that row has no comparison.
- WNS is the worst setup slack between registers in the slowest corner. I/O paths
  are not constrained. Fmax is 1 / (20 ns - WNS). The tools stop optimizing when
  they meet 50 MHz, so Fmax is not the highest frequency that the core can
  reach.

Every completed run meets 50 MHz, without inferred latches.

ISE 14.7 has two limits:

- `lm_i2c_sequencer` is not supported. XST wrongly rejects the valid example
  program with error `HDLCompiler:1242`. The controller and the target
  synthesize and can be used.
- With its default options, XST can replicate the synchronizer registers of SCL
  and SDA in the controller and the target. The copies of the second register
  sample the same first register and can disagree if it is metastable. Set the
  XST option `-register_duplication NO`. It was tried in separate runs, where it
  removed every replica. The table does not reflect those runs.

## Limitations

The repository does not implement:

- 10-bit target addressing or general-call recognition;
- Fast-mode Plus, High-speed mode, SMBus, or PMBus behavior;
- target register maps, RAM, automatic register pointers, or deep FIFOs;
- interrupts or AXI, Wishbone, or APB interfaces;
- stretch timeouts, stuck-bus recovery, or automatic controller retry;
- a timeout on a busy bus. Supervise `bus_busy_o` with an external
  [watchdog](#recovery-procedure). When a target holds SDA LOW, resetting the
  controller is not sufficient: the target must be released first;
- detection of a bus left without a STOP, which blocks a controller with
  `g_single_controller = false` until a STOP or a reset;
- detection of a START or STOP during reset or before the first `clk_i` edge
  after [reset release](#bus-activity-at-reset-release);
- detection of other controllers when `g_single_controller = true`;
- rejection of a clock that is too slow for a
  [shared bus](#minimum-clock-on-a-shared-bus);
- a check that the controller's own [STOP](#stop-completion) appeared on the
  bus;
- controller behavior inside `lm_i2c_target`.

`lm_i2c_sequencer` is not supported with ISE 14.7. The controller and the target
can be used with it, with the XST option `-register_duplication NO`. The
sequencer is supported with Synplify Pro in Diamond 3.14. See
[resource usage](#resource-usage).

Application-specific address maps, access policy, buffering, and recovery
belong above these byte-stream interfaces.

## Verification

GHDL 6 or later is recommended. Run the complete native PowerShell regression:

```powershell
./sim/run_ghdl.ps1
```

Run the Bash regression:

```bash
bash sim/run_ghdl.sh
```

Both runners:

- analyze the RTL and example as VHDL-93 and synthesize the controller,
  target, and concrete sequencer example as VHDL-93;
- run 10 MHz with 50, 100, 137, 200, 333, and 400 kHz requests, plus
  12 MHz/100 kHz and 50 MHz/400 kHz for the controller;
- run the target at 10 MHz with configured/actual 50, 100, 137, 200, 333, and
  400 kHz buses, plus 25 MHz/400 kHz and 50 MHz/400 kHz;
- run the exact target takeover pass boundaries at 851,064 Hz/100 kHz and
  3,076,924 Hz/333 kHz, plus the 3.2 MHz/400 kHz ratio boundary;
- run slower actual buses at 50 kHz and 10 kHz under a configured 400 kHz
  maximum, and at 25 kHz under a configured 100 kHz maximum;
- run the controller and target through tri-state pads with weak `'H'` pull-ups;
- run reset injection through every major controller and target bus phase;
- repeat directed bus-free qualification, START/STOP detection, and early
  SCL-fall cases, and STOP-only with delayed SDA edges, at ten system-clock
  phases, including the exact controller clock limits;
- apply an SDA pulse across the repeated-START setup interval, sweep its width
  from 100 ns to 1.6 us in 5 ns steps, and hold SDA LOW for 100 tBUF, for both
  values of `g_single_controller`;
- run the documented disturbance, recovery, and missing-STOP cases with one
  controller and a real target, alone and with the sequencer, for both values
  of `g_single_controller`;
- run two real controllers and one real target with independent clocks at equal
  and different speeds. The clock of the second controller is 0.3% below its
  nominal value so that the phases drift;
- sweep the START request of a second controller in fine steps across the START
  of the first. Without the 0.3% offset, this covers the exact
  [shared-bus clock minima](#minimum-clock-on-a-shared-bus): 3,333,334 Hz for a
  Fast-mode controller and for a Standard-mode controller next to a Fast-mode
  one, and 638,298 Hz on a Standard-mode bus;
- execute the sequencer against independent byte-command expectations and
  on a resolved bus with a real controller and two real targets;
- exercise sequencer reset, polling deadlines, results under backpressure,
  terminal errors, and periodic timing including overruns;
- measure sequencer delay quantization at 10, 50, 100, and 12.345679 MHz;
- verify unsupported generic settings and malformed sequencer programs
  fail their intended assertions;
- require one success marker per successful test;
- reject a zero-exit truncated simulation that did not reach its marker;
- remove temporary work on success and failure.

The main testbench uses a passive monitor that observes only resolved SCL and
SDA. It checks tLOW, tHIGH, requested frequency, START/repeated-START/STOP
timing, tBUF, data setup, the deliberate data hold, stable SDA while SCL is
high, and expected START/STOP counts. The target and competing-controller
models exercise late legal ACK/read-data changes, repeated-START and STOP-only
stretching, response backpressure, reset-time bus qualification, physical
bus-busy protection, and arbitration-loss behavior.

The multi-controller testbench decodes the resolved bus independently and
compares it with a literal expected sequence. It covers identical transfers,
differences in the first and last bit, writes, reads, NACK against ACK,
repeated START, target clock stretching, and restart after the winner's STOP.

The target testbench instantiates the real synthesizable `lm_i2c_master` and
`lm_i2c_target` on one resolved bus and independently checks both application
streams. Its directed controller model additionally verifies disabled and
mismatched address passivity, exact ACK slots, RX backpressure and application
NACK, TX starvation and controller ACK/NACK, multi-byte transfers, repeated
START direction changes and deselection, sampled configuration, slower SCL,
early-ready application ACK/NACK decisions, late legal SDA updates at every
target configuration, and fresh transfers after reset. A passive monitor
checks target SDA stability while SCL is HIGH, the literal 300 ns hold policy,
the fixed 1.25 us stretch-release setup policy, selected-only LOW extension,
and open-drain release.

Run the generator software tests without GHDL, or run the separate generator
regression with GHDL on PATH. The same commands work at a Bash or PowerShell
prompt. CI runs both generator checks on Ubuntu and native Windows with
Python 3.10 and 3.14.

```text
python -B -m unittest discover -s tools -p "test_gen_i2c_config.py"
python -B -m unittest discover -s sim -p "test_run_config_regression.py"
python -B sim/run_config_regression.py
```

The software tests cover strict parsing, schema and operand rejection,
expansion and source mapping, literal golden VHDL and inspection output,
deterministic bytes, CLI streams and exit codes, input-alias and symbolic-link
refusal, and deterministic race injection for both publication policies and
the post-open path inspection. They also cover hard-link failure diagnostics,
cleanup warnings, descriptor type checks and, on POSIX, staging and output
permissions under controlled umasks.

The generator regression generates packages in a temporary directory, analyzes
them as VHDL-93, and synthesizes a concrete sequencer/controller top. It scans
the GHDL netlist text for clock usage and multiplication or division operators.
This textual check does not map the design to an FPGA. For measured results, see
[resource usage](#resource-usage).
The regression checks the resolved wire bytes, register readback, delayed
lock, periodic results, result backpressure, terminal VERIFY failure, polling
timeout and a 16-bit MSB-first register write with automatic verification,
using real targets.
Each simulation requires exactly one literal success marker and a zero
simulator exit code. The regression removes its temporary work on success and
failure.

Repository policy checks are also available in both shells:

```powershell
./tools/check_repo_hygiene.ps1 -Mode Full
```

```bash
bash tools/check_repo_hygiene.sh --full
```

## License

Licensed under the [Apache License 2.0](LICENSE).
