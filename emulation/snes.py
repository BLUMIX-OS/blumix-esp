#!/usr/bin/env python3
"""Manually step the SNES controller-port exchange through QEMU GDB/QMP."""

import argparse
import json
import os
import re
import select
import shutil
import signal
import socket
import subprocess
import sys
import time
from pathlib import Path


GPIO_BASE = 0x3FF44000
GPIO_OUT = GPIO_BASE + 0x04
GPIO_ENABLE = GPIO_BASE + 0x20
GPIO_IN = GPIO_BASE + 0x3C

CLOCK_BIT = 1 << 18
DATA_BIT = 1 << 19
LATCH_BIT = 1 << 23

PING_WORD = 0xAAAA
PONG_WORD = 0xBBBB
WAIT_WORD = 0x0000
ESP_PRESENT_WORD = 0xA55A

SETTLE_SECONDS = 0.02
BOOT_WAIT_SECONDS = 60.0


class ShutdownRequested(Exception):
    """Raised when standard input reaches EOF."""


class GdbClosedError(RuntimeError):
    """Raised when the GDB child process or its output disappears."""


def parse_args():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--host", default="127.0.0.1")
    parser.add_argument("--port", type=int, default=5557)
    parser.add_argument("--qmp-port", type=int, default=5558)
    parser.add_argument("--gdb", default=os.environ.get("GDB_XTENSA"))
    return parser.parse_args()


def choose_gdb(requested):
    if requested:
        return requested
    for candidate in (
        "xtensa-espressif_esp32_zephyr-elf-gdb",
        "xtensa-esp-elf-gdb",
        "xtensa-esp32-elf-gdb",
        "gdb-multiarch",
    ):
        path = shutil.which(candidate)
        if path:
            return path
    repo_root = Path(__file__).resolve().parent.parent
    cache_files = (
        repo_root / "build-qemu" / "CMakeCache.txt",
        repo_root / "build-qemu" / "blumix-esp" / "CMakeCache.txt",
    )
    for cache_file in cache_files:
        if not cache_file.is_file():
            continue
        prefix = "ZEPHYR_SDK_INSTALL_DIR:PATH="
        sdk_root = next(
            (line[len(prefix) :] for line in cache_file.read_text().splitlines() if line.startswith(prefix)),
            None,
        )
        if sdk_root:
            sdk_gdb = Path(sdk_root) / "gnu/xtensa-espressif_esp32_zephyr-elf/bin/xtensa-espressif_esp32_zephyr-elf-gdb"
            if sdk_gdb.is_file():
                return str(sdk_gdb)
        compiler_prefix = "CMAKE_C_COMPILER:FILEPATH="
        compiler = next(
            (Path(line[len(compiler_prefix) :]) for line in cache_file.read_text().splitlines() if line.startswith(compiler_prefix)),
            None,
        )
        if compiler is not None and compiler.name.endswith("-gcc"):
            sdk_gdb = compiler.with_name(compiler.name[:-3] + "gdb")
            if sdk_gdb.is_file():
                return str(sdk_gdb)
    raise RuntimeError("Xtensa GDB not found; set GDB_XTENSA to the ESP32 Zephyr GDB executable")


class QmpClient:
    def __init__(self, host, port, timeout=10):
        deadline = time.monotonic() + timeout
        while True:
            try:
                self.sock = socket.create_connection((host, port), timeout=1)
                self.sock.settimeout(None)
                break
            except OSError:
                if time.monotonic() >= deadline:
                    raise RuntimeError(f"Could not connect to QEMU QMP at {host}:{port}")
                time.sleep(0.1)
        self.stream = self.sock.makefile("rwb", buffering=0)
        self.closed = False
        greeting = self.stream.readline()
        if not greeting:
            self.close()
            raise RuntimeError("QMP connection closed before greeting")
        try:
            self._execute("qmp_capabilities")
        except Exception:
            self.close()
            raise

    def _read_response(self):
        while True:
            line = self.stream.readline()
            if not line:
                raise RuntimeError("QMP connection closed")
            message = json.loads(line.decode("utf-8", errors="replace"))
            if "return" in message or "error" in message:
                return message

    def _execute(self, command, arguments=None):
        request = {"execute": command}
        if arguments is not None:
            request["arguments"] = arguments
        self.stream.write(json.dumps(request).encode() + b"\r\n")
        response = self._read_response()
        if "error" in response:
            raise RuntimeError(f"QMP command failed ({command}): {response['error']}")
        return response.get("return")

    def stop(self):
        self._execute("stop")

    def cont(self):
        self._execute("cont")

    def close(self):
        if self.closed:
            return
        self.closed = True
        try:
            self.stream.close()
        except OSError:
            pass
        finally:
            try:
                self.sock.close()
            except OSError:
                pass


class GdbSession:
    def __init__(self, host, port, executable, qmp):
        self.qmp = qmp
        self.process = subprocess.Popen(
            [executable, "--nx", "--quiet", "--interpreter=mi2"],
            stdin=subprocess.PIPE,
            stdout=subprocess.PIPE,
            stderr=subprocess.STDOUT,
            bufsize=0,
            start_new_session=True,
        )
        self.buffer = b""
        self.output_closed = False
        try:
            self._command(f"-target-select remote {host}:{port}")
        except BaseException:
            self.close()
            raise

    def output_fileno(self):
        return self.process.stdout.fileno()

    def _status_suffix(self):
        status = self.process.poll()
        if status is None:
            return ""
        return f" (exit status {status})"

    def _read_line(self, deadline):
        fd = self.process.stdout.fileno()
        while b"\n" not in self.buffer:
            if self.output_closed:
                raise GdbClosedError("GDB closed its output")
            remaining = deadline - time.monotonic()
            if remaining <= 0:
                if self.process.poll() is not None:
                    raise GdbClosedError(f"GDB exited unexpectedly{self._status_suffix()}")
                raise TimeoutError("GDB did not respond in time")
            ready, _, _ = select.select([fd], [], [], remaining)
            if not ready:
                if self.process.poll() is not None:
                    raise GdbClosedError(f"GDB exited unexpectedly{self._status_suffix()}")
                raise TimeoutError("GDB did not respond in time")
            chunk = os.read(fd, 4096)
            if not chunk:
                self.output_closed = True
                raise GdbClosedError(f"GDB closed its output{self._status_suffix()}")
            self.buffer += chunk
        line, _, self.buffer = self.buffer.partition(b"\n")
        return line.decode("utf-8", errors="replace").strip()

    def poll_output_health(self):
        if self.output_closed:
            raise GdbClosedError("GDB closed its output")
        status = self.process.poll()
        if status is not None:
            raise GdbClosedError(f"GDB exited unexpectedly (exit status {status})")
        fd = self.process.stdout.fileno()
        while True:
            ready, _, _ = select.select([fd], [], [], 0)
            if not ready:
                return
            chunk = os.read(fd, 4096)
            if not chunk:
                self.output_closed = True
                raise GdbClosedError(f"GDB closed its output{self._status_suffix()}")
            self.buffer += chunk

    def _command(self, command, timeout=5):
        self.poll_output_health()
        try:
            self.process.stdin.write((command + "\n").encode())
            self.process.stdin.flush()
        except (BrokenPipeError, OSError, ValueError) as error:
            raise GdbClosedError(f"GDB stdin closed{self._status_suffix()}") from error
        deadline = time.monotonic() + timeout
        while True:
            line = self._read_line(deadline)
            if line.startswith("^"):
                message = line[1:].split(",", 1)[0]
                if message == "error":
                    raise RuntimeError(f"GDB command failed ({command}): {line}")
                return line

    def _memory_operation(self, command, parse):
        self.qmp.stop()
        try:
            line = self._command(command)
            result = parse(line) if parse is not None else None
        except GdbClosedError:
            raise
        except Exception:
            try:
                self.qmp.cont()
                time.sleep(SETTLE_SECONDS)
            except Exception:
                pass
            raise
        self.qmp.cont()
        time.sleep(SETTLE_SECONDS)
        return result

    def read32(self, address):
        def parse(line):
            match = re.search(r'contents="([0-9a-fA-F]+)"', line)
            if not match:
                raise RuntimeError(f"No memory value returned for 0x{address:x}: {line}")
            contents = bytes.fromhex(match.group(1))
            return int.from_bytes(contents, "little")

        return self._memory_operation(f"-data-read-memory-bytes 0x{address:x} 4", parse)

    def write32(self, address, value):
        data = (value & 0xFFFFFFFF).to_bytes(4, "little").hex()
        self._memory_operation(f"-data-write-memory-bytes 0x{address:x} {data}", None)

    def close(self):
        if self.process.poll() is None:
            try:
                self.process.terminate()
            except OSError:
                pass
            try:
                self.process.wait(timeout=3)
            except subprocess.TimeoutExpired:
                try:
                    self.process.kill()
                except OSError:
                    pass
                try:
                    self.process.wait(timeout=1)
                except subprocess.TimeoutExpired:
                    pass
        for stream in (self.process.stdin, self.process.stdout):
            try:
                stream.close()
            except OSError:
                pass


class StdinReader:
    def __init__(self):
        self.fd = sys.stdin.fileno()
        self.buffer = bytearray()


class SnesPort:
    def __init__(self, session):
        self.session = session
        self.clock = 0
        self.latch = 0

    def _value(self):
        return (CLOCK_BIT if self.clock else 0) | (LATCH_BIT if self.latch else 0)

    def _write_only(self, clock, latch, allowed_bit):
        old_value = self._value()
        new_value = (CLOCK_BIT if clock else 0) | (LATCH_BIT if latch else 0)
        if (old_value ^ new_value) & ~allowed_bit:
            raise RuntimeError("GPIO_IN write would change more than one input bit")
        self.clock = clock
        self.latch = latch
        self.session.write32(GPIO_IN, new_value)

    def set_clock(self, level):
        self._write_only(1 if level else 0, self.latch, CLOCK_BIT)

    def set_latch(self, level):
        self._write_only(self.clock, 1 if level else 0, LATCH_BIT)

    def read_data(self):
        value = self.session.read32(GPIO_IN)
        return 1 if value & DATA_BIT else 0


def wait_with_health(session, seconds):
    deadline = time.monotonic() + seconds
    while True:
        session.poll_output_health()
        remaining = deadline - time.monotonic()
        if remaining <= 0:
            return
        time.sleep(min(0.05, remaining))


def wait_for_enter(session, stdin_reader, label):
    print(f"{label}  [Enter to perform]", flush=True)
    gdb_fd = session.output_fileno()
    while True:
        session.poll_output_health()
        newline_index = stdin_reader.buffer.find(b"\n")
        if newline_index >= 0:
            del stdin_reader.buffer[: newline_index + 1]
            return

        ready, _, _ = select.select([stdin_reader.fd, gdb_fd], [], [], 0.1)
        if gdb_fd in ready:
            session.poll_output_health()
        if stdin_reader.fd in ready:
            chunk = os.read(stdin_reader.fd, 4096)
            if not chunk:
                raise ShutdownRequested()
            stdin_reader.buffer.extend(chunk)


def perform(session, stdin_reader, label, action):
    wait_for_enter(session, stdin_reader, label)
    return action()


def phase_a(port, session, stdin_reader):
    perform(
        session,
        stdin_reader,
        "GPIO23 LATCH=1 (begin Phase A)",
        lambda: port.set_latch(1),
    )
    perform(
        session,
        stdin_reader,
        "GPIO23 LATCH=0 (start Phase A)",
        lambda: port.set_latch(0),
    )

    word = 0
    for index in range(16):
        number = index + 1
        perform(
            session,
            stdin_reader,
            f"GPIO18 CLOCK=1  Phase A bit {number:02d}/16",
            lambda: port.set_clock(1),
        )
        bit = perform(
            session,
            stdin_reader,
            f"GPIO19 DATA sample  Phase A bit {number:02d}/16",
            port.read_data,
        )
        print(f"Phase A bit {number:02d}: DATA={bit}", flush=True)
        word = (word << 1) | bit
        perform(
            session,
            stdin_reader,
            f"GPIO18 CLOCK=0  Phase A bit {number:02d}/16",
            lambda: port.set_clock(0),
        )
    return word


def phase_b(port, session, stdin_reader, word):
    for index in range(16):
        number = index + 1
        bit = (word >> (15 - index)) & 1
        perform(
            session,
            stdin_reader,
            f"GPIO23 LATCH={bit}  Phase B input bit {number:02d}/16",
            lambda bit=bit: port.set_latch(bit),
        )
        perform(
            session,
            stdin_reader,
            f"GPIO18 CLOCK=1  Phase B input bit {number:02d}/16",
            lambda: port.set_clock(1),
        )
        perform(
            session,
            stdin_reader,
            f"GPIO18 CLOCK=0  Phase B input bit {number:02d}/16",
            lambda: port.set_clock(0),
        )

    if port.latch:
        perform(
            session,
            stdin_reader,
            "GPIO23 LATCH=0 (finish Phase B)",
            lambda: port.set_latch(0),
        )


def main():
    args = parse_args()
    qmp = None
    session = None
    exit_code = 0

    try:
        qmp = QmpClient(args.host, args.qmp_port)
        session = GdbSession(args.host, args.port, choose_gdb(args.gdb), qmp)
        print(f"GDB adapter connected to {args.host}:{args.port}", flush=True)

        qmp.cont()

        print("MCUBoot started, waiting for OS initialization...")
        wait_with_health(session, BOOT_WAIT_SECONDS)

        stdin_reader = StdinReader()
        port = SnesPort(session)
        frame = 0
        while True:
            frame += 1
            print(f"\n=== Frame {frame} ===", flush=True)
            received = phase_a(port, session, stdin_reader)
            if received == ESP_PRESENT_WORD:
                print("(ESP IDENTIFIED)", flush=True)
                break
            print(f"(WAIT {received:04X})", flush=True)

        phase_b(port, session, stdin_reader, PING_WORD)
        print("(PING SENT)", flush=True)
        received = phase_a(port, session, stdin_reader)
        if received == PONG_WORD:
            print("(PONG RECEIVED)", flush=True)
        else:
            print(f"(EXPECTED PONG, RECEIVED 0x{received:04X})", flush=True)

        # Finish the PONG frame's Phase B before entering the WAIT loop.
        phase_b(port, session, stdin_reader, WAIT_WORD)
        print("(WAIT SENT)", flush=True)
        loop(port, session, stdin_reader)
    except ShutdownRequested:
        pass
    except GdbClosedError as error:
        print(f"snes: {error}", file=sys.stderr, flush=True)
        exit_code = 1
    except KeyboardInterrupt:
        exit_code = 130
    except (OSError, RuntimeError, TimeoutError) as error:
        print(f"snes: {error}", file=sys.stderr, flush=True)
        exit_code = 1
    finally:
        signal.signal(signal.SIGINT, signal.SIG_IGN)
        try:
            if session is not None:
                session.close()
        finally:
            if qmp is not None:
                qmp.close()
    return exit_code


def loop(port, session, stdin_reader):
    """Exchange complete Phase A/B WAIT frames indefinitely."""
    frame = 0
    while True:
        frame += 1
        received = phase_a(port, session, stdin_reader)
        if received == WAIT_WORD:
            print(f"(WAIT NONE) frame={frame}", flush=True)
        else:
            print(f"(0x{received:04X}) frame={frame}", flush=True)
        phase_b(port, session, stdin_reader, WAIT_WORD)
        print("(WAIT SENT)", flush=True)


if __name__ == "__main__":
    sys.exit(main())
