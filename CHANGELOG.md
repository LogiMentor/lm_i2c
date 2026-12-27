# Changelog

All notable changes to this project will be documented in this file.

The project follows [Semantic Versioning](https://semver.org/) and keeps
unreleased changes under the heading below.

## Unreleased

## 0.2.1 - 2026-12-26

### Fixed

- Controller: `bus_assume_free_i = '1'` no longer lets a command generate START
  during another controller's transfer when SCL and SDA stay HIGH longer than
  tBUF. The assumption now covers only the initial qualification after reset.
  An observed START or local ownership requires a real STOP plus tBUF.
- Controller: a command waiting for the bus generates START only while both
  synchronized lines are HIGH in the same cycle. The bus-free status lags them
  by one clock period, and with a slow system clock the START could fall inside
  a transfer that another controller had just begun and overwrite its first
  bit. The synchronizer latency remains, so this is excluded only at or above
  the minimum clock for a shared bus.
- Controller: SCL HIGH phases are now synchronized with other controllers. A
  falling SCL ends the current HIGH phase and starts a full local LOW interval,
  so controllers with different requested frequencies no longer report false
  arbitration loss or corrupt the address on the bus, provided that they meet
  the minimum clock for a shared bus. Simultaneous repeated
  STARTs are joined instead of being reported as arbitration loss.
- Controller: START and STOP are recognized only while SCL is stable HIGH. With
  a slow system clock, a legal SDA update shortly before an SCL rise could be
  mistaken for STOP and free a busy bus.
- Controller: STOP-only now leaves the same SDA setup margin before releasing
  SCL as a STOP appended to a byte. A slow SDA fall could previously create an
  extra START.
- Sequencer: Synplify Pro no longer stops with error `CD866` on the timer
  constants. The timer values and the counter widths are the same as in v0.2.0.

### Changed

- Controller: SDA pulled LOW by another device while this core prepares a
  repeated START is no longer an immediate arbitration loss. The core waits
  without driving either line. If SDA rises while SCL is still HIGH, it reports
  `rsp_arb_lost_o`, as v0.2.0 did at the SDA fall. If SCL falls while SDA is
  still LOW, the core continues with the byte, where v0.2.0 reported arbitration
  loss. If a device holds SDA LOW with SCL HIGH, the command waits without a
  response until SDA rises or the core is reset, where v0.2.0 reported
  arbitration loss. Supervise `bus_busy_o` with an external watchdog.
- Controller: configurations below a minimum system clock are now rejected when
  simulation starts and in synthesis. Elaboration alone does not evaluate the
  assertion. `g_clk_freq_hz` must be at least 1,666,667 Hz when
  `g_i2c_freq_hz` exceeds 100 kHz, and at least 250,001 Hz otherwise, in
  addition to the 8:1 ratio. v0.2.0 accepted slower clocks, which stable-HIGH
  detection could not support without missing a minimum-setup STOP. This
  affects requests above 100 kHz and below about 208.3 kHz, and requests up to
  31.25 kHz.
- Controller: with the default `g_single_controller = false`, a disturbance that
  leaves the bus without a visible STOP now blocks the controller until a STOP
  or a reset, even with `bus_assume_free_i = '1'`. v0.2.0 resumed once both
  lines had been HIGH for tBUF. This is a consequence of the START fix above.
  It can follow a reported arbitration loss, a disturbance on an idle bus, or
  an SCL LOW pulse during STOP. In the last two cases there is no error
  response, and a sequencer with a pending command stays busy without an error.
  **When upgrading a design with a single controller, set
  `g_single_controller => true` and keep `bus_assume_free_i = '1'` to retain the
  automatic recovery of v0.2.0.** Never do so if another controller can drive
  the bus.
- Sequencer example: the controller uses `g_single_controller => true`, and the
  new `bus_busy_o` output makes a blocked bus observable.
- README: documented recovery after bus disturbances, including a target that
  holds SDA LOW, where resetting the controller alone was never sufficient. The
  core has no timeout on a busy bus; an external watchdog on `bus_busy_o` is
  recommended.
- README: corrected the statement that a response confirms STOP. The controller
  can report success without its own STOP on the bus. The behavior itself is
  the same as in v0.2.0.
- README: the open-drain pad example converts the returned levels with `to_x01`,
  which simulations with weak `'H'` pull-ups require for both cores.
- README: documented that START and STOP around reset release can be missed, and
  how long the bus must stay inactive. The behavior is the same as in v0.2.0.
- README: documented controller clock limits and sensitivity to LOW pulses on
  SCL.
- README: documented the minimum clock of every controller instance on a shared
  bus: 3,333,334 Hz if any controller uses Fast-mode timing, even for an
  instance configured for Standard-mode, and 638,298 Hz otherwise. The core
  cannot check it. The minima for a single controller are lower.

### Added

- Controller generic `g_single_controller`, default `false`. With `true`, an
  observed START or local ownership does not revoke `bus_assume_free_i`, and
  the bus qualifies free whenever both lines have been HIGH for tBUF. It is
  allowed only when no other controller can drive the bus. The other controller
  fixes of this release apply to both values.
- README: resource usage and timing after place and route with Vivado, Quartus,
  Diamond, and ISE. `lm_i2c_sequencer` is not supported with ISE 14.7. The
  controller and the target are, and need the XST option
  `-register_duplication NO` to keep their synchronizer registers unreplicated.
- Directed controller robustness, two-controller, weak pull-up, and disturbance
  recovery regressions in the Bash and PowerShell runners. The sweep of a second
  START request also runs at the exact shared-bus clock minima, without the
  clock offset of the other two-controller cases.

The ports of all cores, the existing generics, the target, and the JSON generator
are unchanged. The ports and the behavior of the sequencer are unchanged, but its
code is not.

## 0.2.0 - 2026-12-03

### Added

- Synthesizable VHDL-93 sequencer for autonomous configuration and monitoring
  across multiple I2C devices. Static typed programs support startup delays,
  register reads and writes, masked readback verification, conditional polling,
  and periodic monitoring, with backpressured results and structured diagnostics.
- Deterministic, standard-library Python JSON-to-VHDL generator with versioned
  schema v1, an explicit I2C protocol discriminator, and symbolic device
  profiles with independent register address and data formats. The `validate`,
  `inspect`, and `generate` commands check configurations, map instruction PCs
  to JSON operations, and emit static VHDL packages.
- Atomic output publication with no overwrite by default, unchanged output
  detection, and read/write permission preservation on forced POSIX replacement.
- Handwritten VHDL and JSON integration examples, Python and GHDL verification
  on Ubuntu and native Windows, and generated-program integration tests on a
  resolved bus using the real controller and targets.

The existing controller/master and target interfaces are unchanged.

## 0.1.0 - 2026-08-09

### Added

- Dependency-free, synthesizable VHDL-93 I2C controller/master and 7-bit target
  cores for Standard-mode through 100 kHz and Fast-mode through 400 kHz.
- Controller byte-command and backpressured response ready/valid interfaces
  supporting START, repeated START, STOP, byte reads and writes, and ACK/NACK.
- STOP-only recovery after NACK, indefinite clock stretching, arbitration-loss
  detection, explicit bus ownership, and qualified bus-free detection.
- Target RX and TX ready/valid byte streams, application-controlled ACK/NACK of
  received bytes, and application backpressure through clock stretching.
- Portable open-drain drive-low interfaces and conservative controller and
  target timing policies.
- A resolved-bus integration regression using the real controller and target,
  Linux/Bash and Windows/PowerShell GHDL regressions, and VHDL-93 GHDL
  synthesis checks.
- Repository hygiene checks.
