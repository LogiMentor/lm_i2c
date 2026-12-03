#!/usr/bin/env python3
# Copyright 2026 LogiMentor Srl
# SPDX-License-Identifier: Apache-2.0

"""Compile schema-v1 JSON into a static lm_i2c_sequencer program."""

import argparse
import errno
import json
import os
import re
import secrets
import sys
from dataclasses import dataclass, replace
from enum import Enum, IntEnum, auto
from pathlib import Path
from stat import S_IMODE, S_ISLNK, S_ISREG

MAX_INPUT_BYTES = 1024 * 1024
MAX_MS = 65535
MAX_INSTRUCTIONS = 256
BASIC_NAME = re.compile(r"[a-z][a-z0-9]*(?:_[a-z0-9]+)*")
HEX = re.compile(r"0[xX][0-9a-fA-F]+")
VHDL_KEYWORDS = frozenset("""
    abs access after alias all and architecture array assert attribute begin
    block body buffer bus case component configuration constant disconnect
    downto else elsif end entity exit file for function generate generic group
    guarded if impure in inertial inout is label library linkage literal loop
    map mod nand new next nor not null of on open or others out package port
    postponed procedure process pure range record register reject rem report
    return rol ror select severity signal shared sla sll sra srl subtype then
    to transport type unaffected units until use variable wait when while with
    xnor xor
""".split())
# Design units in this repository. A generated package must not replace any of them.
PROJECT_UNITS = frozenset("""
    lm_i2c_master lm_i2c_target lm_i2c_sequencer lm_i2c_seq_pkg
    example_sequencer example_program_pkg generated_config_top i2c_seq_register_model
    tb_lm_i2c_generated tb_lm_i2c_master tb_lm_i2c_master_invalid tb_lm_i2c_master_reset
    tb_lm_i2c_seq_bus tb_lm_i2c_seq_invalid tb_lm_i2c_seq_timer tb_lm_i2c_sequencer
    tb_lm_i2c_target tb_lm_i2c_target_invalid tb_lm_i2c_target_reset
""".split())
PROTOCOL = "i2c"
RENAMED_PROFILE_FIELDS = {
    "address_byte_order": "register_address_byte_order",
    "data_byte_order": "register_data_byte_order",
}
# Stable inspection labels for instructions that have no JSON operation.
SOURCE_CONFIG_DONE = "(end of configuration)"
SOURCE_END_PROGRAM = "(end of program)"


class ConfigError(Exception):
    """Expected input or output error, with a diagnostic category and path."""

    def __init__(self, category: str, path: str, message: str):
        self.category = category
        self.path = path
        # Secondary problems, such as temporary-file cleanup, reported after the error.
        self.warnings: tuple[str, ...] = ()
        super().__init__(f"{category}: {path}: {message}")


def field_path(parent: str, key: str) -> str:
    if re.fullmatch(r"[a-zA-Z_][a-zA-Z0-9_]*", key):
        return f"{parent}.{key}" if parent != "$" else key
    return f"{parent}[{ascii(key)}]"


@dataclass(frozen=True)
class ObjectPairs:
    pairs: list[tuple[str, object]]


@dataclass(frozen=True)
class InvalidToken:
    message: str


def parse_integer(token: str) -> int | InvalidToken:
    # Keep the same limit on Python versions with and without int's digit cap.
    if len(token.lstrip("-")) > 1024:
        return InvalidToken("integer literals may contain at most 1024 digits")
    return int(token)


def unpack_json(value: object, path: str = "$") -> object:
    if isinstance(value, ObjectPairs):
        result = {}
        for key, child in value.pairs:
            location = field_path(path, key)
            if key in result:
                raise ConfigError("JSON error", location, "duplicate object key")
            result[key] = unpack_json(child, location)
        return result
    if isinstance(value, list):
        return [unpack_json(child, f"{path}[{index}]") for index, child in enumerate(value)]
    if isinstance(value, InvalidToken):
        raise ConfigError("JSON error", path, value.message)
    return value


def parse_json(raw: bytes) -> object:
    if len(raw) > MAX_INPUT_BYTES:
        raise ConfigError("JSON error", "$", "input exceeds 1 MiB")
    if raw.startswith(b"\xef\xbb\xbf"):
        raise ConfigError("JSON error", "$", "use UTF-8 without a BOM")
    try:
        source = raw.decode("utf-8")
    except UnicodeDecodeError as error:
        raise ConfigError("JSON error", "$", f"invalid UTF-8 at byte offset {error.start}") from None
    try:
        parsed = json.loads(
            source,
            object_pairs_hook=ObjectPairs,
            parse_int=parse_integer,
            parse_constant=lambda token: InvalidToken(f"nonstandard JSON constant {token}"),
        )
        return unpack_json(parsed)
    except json.JSONDecodeError as error:
        raise ConfigError("JSON error", "$", f"line {error.lineno}, column {error.colno}: {error.msg}") from None
    except RecursionError:
        raise ConfigError("JSON error", "$", "JSON nesting is too deep") from None


def load_program(path: Path) -> "Program":
    try:
        with path.open("rb") as source:
            raw = source.read(MAX_INPUT_BYTES + 1)
    except OSError as error:
        raise ConfigError("input file error", ascii(path.name), error.strerror or "unable to read") from None
    return normalize(parse_json(raw))


def object_at(value: object, path: str) -> dict[str, object]:
    if not isinstance(value, dict):
        raise ConfigError("structural error", path, "expected an object")
    return value


def require_fields(
    fields: dict[str, object], path: str, required: tuple[str, ...], optional: tuple[str, ...] = ()
) -> None:
    for key in required:
        if key not in fields:
            raise ConfigError("structural error", field_path(path, key), "required field is missing")
    for key in sorted(fields):
        if key not in required and key not in optional:
            raise ConfigError("structural error", field_path(path, key), "unexpected field")


def array_at(value: object, path: str) -> list:
    if not isinstance(value, list):
        raise ConfigError("structural error", path, "expected an array")
    return value


def string_at(value: object, path: str) -> str:
    if not isinstance(value, str) or not value:
        raise ConfigError("structural error", path, "expected a nonempty string")
    return value


def integer_at(value: object, path: str) -> int:
    if type(value) is not int:
        raise ConfigError("structural error", path, "expected a JSON integer")
    return value


def unsigned(value: object, path: str) -> int:
    if type(value) is int:
        if value < 0:
            raise ConfigError("semantic error", path, "expected an unsigned value")
        return value
    if isinstance(value, str) and HEX.fullmatch(value):
        return int(value, 16)
    raise ConfigError("structural error", path, "expected a JSON integer or 0x-prefixed hexadecimal string")


def bounded_int(value: object, path: str, minimum: int, maximum: int) -> int:
    number = integer_at(value, path)
    if not minimum <= number <= maximum:
        raise ConfigError("semantic error", path, f"expected {minimum} through {maximum}")
    return number


class Opcode(Enum):
    op_write = auto()
    op_read = auto()
    op_verify = auto()
    op_delay = auto()
    op_wait_until = auto()
    op_config_done = auto()
    op_loop_begin = auto()
    op_loop_end = auto()
    op_end_program = auto()


class Width(IntEnum):
    width_8 = 8
    width_16 = 16


class ByteOrder(Enum):
    msb_first = auto()
    lsb_first = auto()


@dataclass(frozen=True)
class DeviceProfile:
    address: int
    addr_width: Width
    data_width: Width
    addr_order: ByteOrder
    data_order: ByteOrder


@dataclass(frozen=True)
class Instruction:
    opcode: Opcode
    device: int = 0
    reg_addr: int = 0
    addr_width: Width = Width.width_8
    data_width: Width = Width.width_8
    addr_order: ByteOrder = ByteOrder.msb_first
    data_order: ByteOrder = ByteOrder.msb_first
    value: int = 0
    mask: int = 0
    delay_ms: int = 0
    poll_ms: int = 0
    timeout_ms: int = 0
    result_id: int = 0
    loop_ms: int = 0
    # Inspection metadata. The VHDL emitter ignores both fields.
    device_name: str | None = None
    source: str = ""


@dataclass(frozen=True)
class Program:
    schema_version: int
    protocol: str
    name: str
    device_count: int
    instructions: tuple[Instruction, ...]

    @property
    def package_name(self) -> str:
        return f"{self.name}_pkg"

    @property
    def periodic(self) -> bool:
        return self.instructions[-1].opcode is Opcode.op_loop_end


def resolve_format(profile: dict[str, object], path: str, kind: str) -> tuple[Width, ByteOrder]:
    width_field = f"register_{kind}_bits"
    width_path = f"{path}.{width_field}"
    bits = integer_at(profile[width_field], width_path)
    if bits not in (8, 16):
        raise ConfigError("semantic error", width_path, "expected 8 or 16")
    order_field = f"register_{kind}_byte_order"
    order_path = f"{path}.{order_field}"
    if bits == 16 and order_field not in profile:
        raise ConfigError("structural error", order_path, "required for a 16-bit field")
    order = string_at(profile.get(order_field, "msb_first"), order_path)
    if order not in ByteOrder.__members__:
        raise ConfigError("semantic error", order_path, "expected msb_first or lsb_first")
    return Width(bits), ByteOrder[order] if bits == 16 else ByteOrder.msb_first


def resolve_devices(profiles: object) -> dict[str, DeviceProfile]:
    devices = {}
    for name, value in object_at(profiles, "devices").items():
        path = field_path("devices", name)
        string_at(name, path)
        profile = object_at(value, path)
        for old, new in RENAMED_PROFILE_FIELDS.items():
            if old in profile:
                raise ConfigError("structural error", field_path(path, old), f"field was renamed to {new}")
        require_fields(
            profile, path, ("address", "register_address_bits", "register_data_bits"),
            ("register_address_byte_order", "register_data_byte_order"),
        )
        address = unsigned(profile["address"], f"{path}.address")
        if not 0x08 <= address <= 0x77:
            raise ConfigError("semantic error", f"{path}.address", "expected an unshifted address from 0x08 through 0x77")
        addr_width, addr_order = resolve_format(profile, path, "address")
        data_width, data_order = resolve_format(profile, path, "data")
        devices[name] = DeviceProfile(address, addr_width, data_width, addr_order, data_order)
    return devices


REGISTER_FIELDS = ("op", "device", "register")
OP_FIELDS = {
    "write": REGISTER_FIELDS + ("value",),
    "read": REGISTER_FIELDS + ("id",),
    "verify": REGISTER_FIELDS + ("expected", "mask"),
    "delay": ("op", "delay_ms"),
    "wait_until": REGISTER_FIELDS + ("expected", "mask", "poll_interval_ms", "timeout_ms"),
}
REGISTER_OPCODES = frozenset(Opcode[f"op_{name}"] for name in OP_FIELDS if name != "delay")


def word(value: object, path: str, width: Width, kind: str) -> int:
    number = unsigned(value, path)
    if number >= 1 << width:
        shown = f"0x{number:X}" if number.bit_length() <= 32 else "value"
        raise ConfigError("semantic error", path, f"{shown} exceeds {int(width)}-bit {kind} width")
    return number


def comparison_mask(value: object, path: str, width: Width) -> int:
    mask = word(value, path, width, "data")
    if mask == 0:
        raise ConfigError("semantic error", path, "comparison mask must be nonzero")
    return mask


def expand_operation(
    value: object, path: str, devices: dict[str, DeviceProfile], monitoring: bool
) -> tuple[Instruction, ...]:
    operation = object_at(value, path)
    if "op" not in operation:
        raise ConfigError("structural error", f"{path}.op", "required field is missing")
    name = string_at(operation["op"], f"{path}.op")
    if name not in OP_FIELDS:
        raise ConfigError("semantic error", f"{path}.op", f"unsupported operation {ascii(name)}")
    require_fields(operation, path, OP_FIELDS[name], ("verify",) if name == "write" else ())
    opcode = Opcode[f"op_{name}"]
    if opcode is Opcode.op_delay:
        if monitoring:
            raise ConfigError("semantic error", f"{path}.op", "delay is not supported in monitoring")
        delay = bounded_int(operation["delay_ms"], f"{path}.delay_ms", 0, MAX_MS)
        return (Instruction(opcode, delay_ms=delay, source=path),)

    device_name = string_at(operation["device"], f"{path}.device")
    if device_name not in devices:
        raise ConfigError("semantic error", f"{path}.device", f"unknown device {ascii(device_name)}")
    profile = devices[device_name]
    register = word(operation["register"], f"{path}.register", profile.addr_width, "register address")
    instruction = Instruction(
        opcode, device=profile.address, reg_addr=register, addr_width=profile.addr_width,
        data_width=profile.data_width, addr_order=profile.addr_order, data_order=profile.data_order,
        device_name=device_name, source=path,
    )
    if opcode is Opcode.op_read:
        result_id = bounded_int(operation["id"], f"{path}.id", 0, 255)
        return (replace(instruction, result_id=result_id),)
    if opcode is Opcode.op_write:
        data = word(operation["value"], f"{path}.value", profile.data_width, "data")
        written = replace(instruction, value=data)
        verify = operation.get("verify", False)
        if verify is False:
            return (written,)
        if verify is True:
            mask = (1 << profile.data_width) - 1
        else:
            verify_object = object_at(verify, f"{path}.verify")
            require_fields(verify_object, f"{path}.verify", ("mask",))
            mask = comparison_mask(verify_object["mask"], f"{path}.verify.mask", profile.data_width)
        return written, replace(written, opcode=Opcode.op_verify, mask=mask, source=f"{path}.verify")

    expected = word(operation["expected"], f"{path}.expected", profile.data_width, "data")
    mask = comparison_mask(operation["mask"], f"{path}.mask", profile.data_width)
    instruction = replace(instruction, value=expected, mask=mask)
    if opcode is Opcode.op_wait_until:
        poll = bounded_int(operation["poll_interval_ms"], f"{path}.poll_interval_ms", 1, MAX_MS)
        timeout = bounded_int(operation["timeout_ms"], f"{path}.timeout_ms", 1, MAX_MS)
        instruction = replace(instruction, poll_ms=poll, timeout_ms=timeout)
    return (instruction,)


def expand_operations(
    operations: list, path: str, devices: dict[str, DeviceProfile], monitoring: bool = False
) -> list[Instruction]:
    return [
        instruction
        for index, operation in enumerate(operations)
        for instruction in expand_operation(operation, f"{path}[{index}]", devices, monitoring)
    ]


def normalize(value: object) -> Program:
    root = object_at(value, "$")
    require_fields(root, "$", ("schema_version", "protocol", "name", "devices", "configuration"),
                   ("startup_delay_ms", "monitoring"))
    version = integer_at(root["schema_version"], "schema_version")
    if version != 1:
        raise ConfigError("semantic error", "schema_version", "unsupported version, expected 1")
    protocol = string_at(root["protocol"], "protocol")
    if protocol != PROTOCOL:
        raise ConfigError("semantic error", "protocol",
                          f"unsupported protocol {ascii(protocol)}, this generator accepts only 'i2c'")
    name = string_at(root["name"], "name")
    if not BASIC_NAME.fullmatch(name):
        raise ConfigError("semantic error", "name", "expected a lowercase VHDL-93 basic identifier")
    # Only the emitted package identifier appears in VHDL, so check that identifier.
    package = f"{name}_pkg"
    if package in VHDL_KEYWORDS:
        raise ConfigError("semantic error", "name", f"generated package name {package} is a VHDL reserved word")
    if package in PROJECT_UNITS:
        raise ConfigError("semantic error", "name", f"generated package {package} collides with a project design unit")

    devices = resolve_devices(root["devices"])
    startup = bounded_int(root.get("startup_delay_ms", 0), "startup_delay_ms", 0, MAX_MS)
    configuration = array_at(root["configuration"], "configuration")
    instructions = []
    if startup > 0:
        instructions.append(Instruction(Opcode.op_delay, delay_ms=startup, source="startup_delay_ms"))
    instructions.extend(expand_operations(configuration, "configuration", devices))
    instructions.append(Instruction(Opcode.op_config_done, source=SOURCE_CONFIG_DONE))
    monitoring_operations = []
    if "monitoring" in root:
        monitoring = object_at(root["monitoring"], "monitoring")
        require_fields(monitoring, "monitoring", ("interval_ms", "operations"))
        interval = bounded_int(monitoring["interval_ms"], "monitoring.interval_ms", 1, MAX_MS)
        monitoring_operations = array_at(monitoring["operations"], "monitoring.operations")
        if not monitoring_operations:
            raise ConfigError("semantic error", "monitoring.operations", "expected at least one operation")
        instructions.append(Instruction(Opcode.op_loop_begin, source="monitoring"))
        instructions.extend(expand_operations(monitoring_operations, "monitoring.operations", devices, monitoring=True))
        instructions.append(Instruction(Opcode.op_loop_end, loop_ms=interval, source="monitoring.interval_ms"))
    else:
        instructions.append(Instruction(Opcode.op_end_program, source=SOURCE_END_PROGRAM))

    count = len(instructions)
    if count > MAX_INSTRUCTIONS:
        operations = len(configuration) + len(monitoring_operations)
        structural = 3 if monitoring_operations else 2
        automatic_verifies = count - operations - structural - bool(startup)
        raise ConfigError(
            "semantic error", "program", f"expanded instruction count {count} exceeds maximum {MAX_INSTRUCTIONS} "
            f"({operations} operations, {automatic_verifies} automatic verifies, "
            f"{int(bool(startup))} startup delay, {structural} structural instructions)",
        )
    return Program(version, protocol, name, len(devices), tuple(instructions))


VHDL_OPERANDS = {
    Opcode.op_write: ("value",),
    Opcode.op_read: ("result_id",),
    Opcode.op_verify: ("value", "mask"),
    Opcode.op_delay: ("delay_ms",),
    Opcode.op_wait_until: ("value", "mask", "poll_ms", "timeout_ms"),
    Opcode.op_config_done: (),
    Opcode.op_loop_begin: (),
    Opcode.op_loop_end: ("loop_ms",),
    Opcode.op_end_program: (),
}


def vhdl_instruction(instruction: Instruction) -> list[tuple[str, str]]:
    opcode = instruction.opcode
    args = [("opcode", opcode.name)]
    if opcode in REGISTER_OPCODES:
        args.extend((
            ("device", f"16#{instruction.device:02X}#"),
            ("reg_addr", f'x"{instruction.reg_addr:04X}"'),
            ("addr_width", instruction.addr_width.name),
            ("data_width", instruction.data_width.name),
            ("addr_order", instruction.addr_order.name),
            ("data_order", instruction.data_order.name),
        ))
    for operand in VHDL_OPERANDS[opcode]:
        number = getattr(instruction, operand)
        args.append((operand, f'x"{number:04X}"' if operand in ("value", "mask") else str(number)))
    return args


def emit_vhdl(program: Program) -> str:
    package = program.package_name
    lines = [
        "--=============================================================================",
        f"-- Module Name : {package}",
        f"-- Static program for lm_i2c_seq_pkg (JSON schema {program.schema_version}).",
        "--=============================================================================",
        "",
        "library ieee;",
        "use ieee.std_logic_1164.all;",
        "",
        "use work.lm_i2c_seq_pkg.all;",
        "",
        f"package {package} is",
        f"  constant C_PROGRAM : t_i2c_program(0 to {len(program.instructions) - 1}) := (",
    ]
    for pc, instruction in enumerate(program.instructions):
        args = vhdl_instruction(instruction)
        field_width = max(len(field) for field, _ in args)
        lines.append(f"    {pc} => f_instruction(")
        lines.append(",\n".join(f"      {field:<{field_width}} => {value}" for field, value in args))
        lines.append("    )," if pc < len(program.instructions) - 1 else "    )")
    lines.extend(("  );", f"end package {package};", ""))
    return "\n".join(lines)


def inspect_instruction(instruction: Instruction) -> str:
    opcode = instruction.opcode
    parts = [opcode.name.removeprefix("op_").upper()]
    if opcode in REGISTER_OPCODES:
        parts.append(f"{ascii(instruction.device_name)} @ 0x{instruction.device:02X}")
        for label, width, order in (
            (f"register=0x{instruction.reg_addr:04X}", instruction.addr_width, instruction.addr_order),
            ("data", instruction.data_width, instruction.data_order),
        ):
            byte_order = f", {order.name}" if width == Width.width_16 else ""
            parts.append(f"{label} ({int(width)}-bit{byte_order})")
    for operand in VHDL_OPERANDS[opcode]:
        number = getattr(instruction, operand)
        if operand in ("value", "mask"):
            label = "expected" if operand == "value" and opcode is not Opcode.op_write else operand
            parts.append(f"{label}=0x{number:04X}")
        elif operand == "result_id":
            parts.append(f"id={number}")
        else:
            parts.append(f"{operand.removesuffix('_ms')}={number} ms")
    return "  ".join(parts)


def inspect_program(program: Program) -> str:
    width = max(len("SOURCE"), *(len(instruction.source) for instruction in program.instructions))
    return "\n".join([f"{'PC':>3}  {'SOURCE':<{width}}  INSTRUCTION", *(
        f"{pc:3}  {instruction.source:<{width}}  {inspect_instruction(instruction)}"
        for pc, instruction in enumerate(program.instructions)
    )])


@dataclass(frozen=True)
class Publication:
    status: str
    warnings: tuple[str, ...] = ()


@dataclass(frozen=True)
class ExistingOutput:
    data: bytes
    mode: int


UNSUPPORTED_LINK_ERRNOS = frozenset(
    number for number in (getattr(errno, name, None) for name in ("ENOTSUP", "EOPNOTSUPP", "ENOSYS"))
    if number is not None
)
# ERROR_INVALID_FUNCTION and ERROR_NOT_SUPPORTED, reported by Windows filesystems without links.
UNSUPPORTED_LINK_WINERRORS = frozenset((1, 50))
AMBIGUOUS_LINK_ERRNOS = frozenset((errno.EPERM, errno.EACCES))


def os_error_text(error: OSError) -> str:
    text = error.strerror or type(error).__name__
    winerror = getattr(error, "winerror", None)
    if winerror:
        return f"[WinError {winerror}] {text}"
    return f"[Errno {error.errno}] {text}" if error.errno else text


def hard_link_failure(error: OSError) -> str:
    if error.errno in UNSUPPORTED_LINK_ERRNOS or getattr(error, "winerror", None) in UNSUPPORTED_LINK_WINERRORS:
        reason = "the filesystem does not support the hard link used for atomic no-overwrite publication"
    elif error.errno in AMBIGUOUS_LINK_ERRNOS:
        reason = ("the hard link used for atomic no-overwrite publication was refused; the filesystem "
                  "may not support hard links, or linking is not permitted here")
    else:
        reason = "the hard link used for atomic no-overwrite publication could not be created"
    return (f"{reason} ({os_error_text(error)}); the output was not written. --force publishes by "
            "atomic replacement instead and can replace a file that another process creates at the same path")


def inspect_output(output: Path, input_identity: os.stat_result | None, path: str) -> os.stat_result | None:
    """Inspect the output directory entry without following a final symlink."""
    try:
        status = os.lstat(output)
    except FileNotFoundError:
        return None
    if S_ISLNK(status.st_mode):
        raise ConfigError("output file error", path, "choose an output that is not a symbolic link")
    if input_identity is not None and os.path.samestat(status, input_identity):
        raise ConfigError("output file error", path, "output refers to the input JSON file")
    if not S_ISREG(status.st_mode):
        raise ConfigError("output file error", path, "output must be a regular file")
    return status


def read_existing(output: Path, input_identity: os.stat_result | None, limit: int, path: str) -> ExistingOutput | None:
    """Validate the path and opened descriptor before reading an existing output."""
    status = inspect_output(output, input_identity, path)
    if status is None:
        return None
    flags = os.O_RDONLY | getattr(os, "O_BINARY", 0) | getattr(os, "O_NOFOLLOW", 0) | getattr(os, "O_NONBLOCK", 0)
    descriptor = os.open(output, flags)
    with open(descriptor, "rb") as stream:
        opened = os.fstat(stream.fileno())
        if not os.path.samestat(opened, status):
            raise ConfigError("output file error", path, "output changed during inspection, retry")
        if not S_ISREG(opened.st_mode):
            raise ConfigError("output file error", path, "output must be a regular file")
        current = inspect_output(output, input_identity, path)
        if current is None or not os.path.samestat(opened, current):
            raise ConfigError("output file error", path, "output changed during inspection, retry")
        return ExistingOutput(stream.read(limit), opened.st_mode)


def stage_output(directory: Path, data: bytes, mode: int | None, staged: list[Path]) -> Path:
    """Write data to a new temporary file beside the output and record it for cleanup."""
    flags = os.O_WRONLY | os.O_CREAT | os.O_EXCL | getattr(os, "O_BINARY", 0) | getattr(os, "O_NOFOLLOW", 0)
    creation_mode = 0o666 if mode is None else mode
    for _ in range(100):
        temporary = directory / f".i2c-{secrets.token_hex(8)}.tmp"
        try:
            descriptor = os.open(temporary, flags, creation_mode)
        except FileExistsError:
            continue
        staged.append(temporary)
        # Close before publication for Windows compatibility.
        with open(descriptor, "wb") as stream:
            if mode is not None:
                os.fchmod(stream.fileno(), mode)
            stream.write(data)
        return temporary
    raise FileExistsError(errno.EEXIST, "unable to create a unique temporary file")


def publish_output(input_path: Path, output: Path, data: bytes, force: bool, staged: list[Path]) -> str:
    path = ascii(output.name)
    try:
        same_path = output.resolve() == input_path.resolve()
    except RuntimeError as error:
        # Path.resolve raises RuntimeError for symlink loops on Python 3.10.
        if not str(error).startswith("Symlink loop"):
            raise
        raise ConfigError("output file error", path, "symbolic link loop") from None
    if same_path:
        raise ConfigError("output file error", path, "output refers to the input JSON file")
    try:
        input_identity = os.stat(input_path)
    except OSError:
        input_identity = None

    existing = read_existing(output, input_identity, len(data) + 1, path)
    if existing is not None:
        if existing.data == data:
            return "Unchanged"
        if not force:
            raise ConfigError("output file error", path, "output differs, use --force to replace it")
    # Forced replacement keeps the read/write permission bits of the replaced POSIX file.
    mode = S_IMODE(existing.mode) & 0o666 if existing is not None and os.name == "posix" else None
    temporary = stage_output(output.parent, data, mode, staged)
    if force:
        inspect_output(output, input_identity, path)
        temporary.replace(output)
        return "Generated"
    try:
        # Linking publishes the complete file and fails if any file now exists at the output path.
        output.hardlink_to(temporary)
    except FileExistsError:
        competitor = read_existing(output, input_identity, len(data) + 1, path)
        if competitor is None:
            raise ConfigError("output file error", path, "output appeared and disappeared during generation, retry")
        if competitor.data == data:
            return "Unchanged"
        raise ConfigError("output file error", path, "a different output appeared during generation and was not replaced")
    except OSError as error:
        raise ConfigError("output file error", path, hard_link_failure(error)) from None
    return "Generated"


def remove_staged(staged: list[Path]) -> tuple[str, ...]:
    warnings = []
    for temporary in staged:
        try:
            temporary.unlink(missing_ok=True)
        except OSError as error:
            warnings.append(f"warning: output file cleanup: {ascii(temporary.name)}: "
                            f"unable to remove temporary file ({os_error_text(error)})")
    return tuple(warnings)


def write_output(input_path: Path, output: Path, content: str, force: bool) -> Publication:
    """Publish content, keeping the primary result separate from cleanup warnings."""
    path = ascii(output.name)
    staged: list[Path] = []
    status = primary = None
    try:
        status = publish_output(input_path, output, content.encode("utf-8"), force, staged)
    except ConfigError as error:
        primary = error
    except OSError as error:
        primary = ConfigError("output file error", path, error.strerror or "unable to write")
    finally:
        warnings = remove_staged(staged)
    if primary is not None:
        primary.warnings = warnings
        raise primary
    return Publication(status, warnings)


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    subcommands = parser.add_subparsers(dest="command", required=True)
    for command, help_text in (
        ("validate", "validate JSON and report the expanded program size"),
        ("inspect", "list the resolved instructions and their program counters"),
        ("generate", "write a synthesizable VHDL-93 package"),
    ):
        subcommand = subcommands.add_parser(command, help=help_text, description=help_text)
        subcommand.add_argument("input", type=Path, help="schema-v1 JSON input")
        if command == "generate":
            subcommand.add_argument("--output", type=Path, required=True, help="VHDL output file")
            subcommand.add_argument("--force", action="store_true", help="replace a different existing output file")
    args = parser.parse_args()
    try:
        program = load_program(args.input)
        if args.command == "validate":
            mode = "periodic" if program.periodic else "finite"
            print(f"Valid schema v{program.schema_version} {program.protocol.upper()} program "
                  f"{program.name} ({program.package_name}), "
                  f"{program.device_count} device{'' if program.device_count == 1 else 's'}, "
                  f"{len(program.instructions)} instructions, {mode}")
        elif args.command == "inspect":
            print(inspect_program(program))
        else:
            publication = write_output(args.input, args.output, emit_vhdl(program), args.force)
            print(f"{publication.status} {program.package_name} at {ascii(args.output.name)}")
            for warning in publication.warnings:
                print(warning, file=sys.stderr)
    except ConfigError as error:
        print(error, file=sys.stderr)
        for warning in error.warnings:
            print(warning, file=sys.stderr)
        return 1
    return 0


if __name__ == "__main__":
    sys.exit(main())
