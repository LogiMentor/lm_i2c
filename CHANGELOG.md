# Changelog

All notable changes to this project will be documented in this file.

The project follows [Semantic Versioning](https://semver.org/) and keeps
unreleased changes under the heading below.

## Unreleased

### Added

- Autonomous VHDL-93 I2C configuration and monitoring sequencer, with a
  static typed instruction program, masked verification, deadline-based
  polling, periodic monitoring, and backpressured results.
- Concrete sequencer/controller example and command, resolved-bus, reset,
  timer, invalid-program, and synthesis checks in both regression runners.
- Deterministic JSON-to-VHDL configuration generator with schema version 1,
  a required `"protocol": "i2c"` discriminator, symbolic device profiles with
  `register_address_byte_order` and `register_data_byte_order`, and local
  validation, inspection, and generation commands. Writes can expand into
  automatic readback verification with a full-width or explicit mask.
- Inspection listing with a JSON source column that maps each program counter
  reported by `error_pc_o` to its configuration or monitoring operation.
- Atomic generated-file publication that keeps a concurrently created file,
  reports identical concurrent output as unchanged, uses ordinary POSIX
  creation permissions, and keeps permission bits on forced replacement.
- Generated-program VHDL-93 analysis and synthesis, resolved-bus simulation
  of success, terminal failures and 16-bit MSB-first operands, and Python
  verification on Ubuntu and native Windows.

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
