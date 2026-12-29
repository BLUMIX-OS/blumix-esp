#!/usr/bin/env python3
"""Start QEMU paused and coordinate the SNES and Blumix clients."""

import argparse
import os
import re
import shutil
import signal
import subprocess
import sys
import time


UART_PORT = 5555
GDB_PORT = 5557
QMP_PORT = 5558


def parse_args():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--qemu", default=os.environ.get("QEMU_XTENSA", "qemu-system-xtensa"))
    parser.add_argument("--image")
    parser.add_argument("--python", default=sys.executable)
    parser.add_argument("--gdb", default=os.environ.get("GDB_XTENSA"))
    mode = parser.add_mutually_exclusive_group()
    mode.add_argument("--esp", action="store_true", help="start QEMU only")
    mode.add_argument("--snes", action="store_true", help="connect to an already running QEMU")
    args = parser.parse_args()
    if not args.snes and not args.image:
        parser.error("--image is required unless --snes is used")
    return args


def find_qemu(executable):
    resolved = shutil.which(executable) if not os.path.isabs(executable) else executable
    if not resolved or not os.path.isfile(resolved):
        raise RuntimeError(f"QEMU executable not found: {executable}")
    return os.path.abspath(resolved)


def listening_ports_from_proc():
    ports = set()
    found_source = False
    for path in ("/proc/net/tcp", "/proc/net/tcp6"):
        try:
            with open(path, encoding="ascii") as stream:
                found_source = True
                next(stream, None)
                for line in stream:
                    fields = line.split()
                    if len(fields) < 4 or fields[3] != "0A":
                        continue
                    try:
                        ports.add(int(fields[1].rsplit(":", 1)[1], 16))
                    except (IndexError, ValueError):
                        continue
        except OSError:
            continue
    if found_source:
        return ports
    return None


def listening_ports_from_commands():
    for command in (["ss", "-ltnH"], ["netstat", "-ltn"]):
        executable = shutil.which(command[0])
        if not executable:
            continue
        try:
            output = subprocess.check_output(
                [executable] + command[1:],
                text=True,
                stderr=subprocess.DEVNULL,
            )
        except (OSError, subprocess.CalledProcessError):
            continue
        ports = set()
        for line in output.splitlines():
            if command[0] == "netstat" and "LISTEN" not in line:
                continue
            for match in re.finditer(r"(?:^|\s)(?:\[[0-9A-Fa-f:]+\]|[0-9.]+):(\d+)(?=\s|$)", line):
                ports.add(int(match.group(1)))
        return ports
    return None


def listening_ports():
    ports = listening_ports_from_proc()
    if ports is not None:
        return ports
    return listening_ports_from_commands()


def wait_for_ports(qemu_process=None):
    print(
        f"Waiting for QEMU GDB port {GDB_PORT} and QMP port {QMP_PORT}...",
        flush=True,
    )
    while True:
        if qemu_process is not None and qemu_process.poll() is not None:
            raise RuntimeError(f"QEMU exited early with status {qemu_process.returncode}")
        ports = listening_ports()
        if ports is None:
            raise RuntimeError("Cannot inspect listening TCP ports on this platform")
        if GDB_PORT in ports and QMP_PORT in ports:
            return
        time.sleep(0.05)


def qemu_command(qemu, image):
    return [
        qemu,
        "-machine",
        "esp32",
        "-drive",
        f"file={image},if=mtd,format=raw",
        "-display",
        "none",
        "-monitor",
        "none",
        "-chardev",
        f"socket,id=uart0,host=127.0.0.1,port={UART_PORT},server=on,wait=off",
        "-serial",
        "chardev:uart0",
        "-gdb",
        f"tcp:127.0.0.1:{GDB_PORT}",
        "-S",
        "-qmp",
        f"tcp:127.0.0.1:{QMP_PORT},server=on,wait=off",
    ]


def snes_command(args, repo_root):
    command = [
        args.python,
        os.path.join(repo_root, "emulation", "snes.py"),
        "--qmp-port",
        str(QMP_PORT),
    ]
    if args.gdb:
        command.extend(["--gdb", args.gdb])
    return command


def stop_process(process, sig=signal.SIGTERM, timeout=3):
    if process is None:
        return
    if process.poll() is None:
        try:
            process.send_signal(sig)
        except ProcessLookupError:
            pass
        try:
            process.wait(timeout=timeout)
        except subprocess.TimeoutExpired:
            try:
                process.kill()
            except OSError:
                pass
            try:
                process.wait(timeout=1)
            except subprocess.TimeoutExpired:
                pass


def stop_snes(process, timeout=5):
    if process is None or process.poll() is not None:
        return
    try:
        process.wait(timeout=0.2)
        return
    except subprocess.TimeoutExpired:
        pass
    stop_process(process, signal.SIGINT, timeout=timeout)


def run_esp(args, qemu, image):
    qemu_process = None
    exit_code = 0
    try:
        qemu_process = subprocess.Popen(
            qemu_command(qemu, image),
            stdin=subprocess.DEVNULL,
            start_new_session=True,
        )
        wait_for_ports(qemu_process)
        print(
            f"QEMU is paused; GDB {GDB_PORT}, QMP {QMP_PORT}, UART {UART_PORT} are ready. Press Ctrl+C to stop.",
            flush=True,
        )
        while qemu_process.poll() is None:
            time.sleep(0.1)
        exit_code = qemu_process.returncode or 0
    except KeyboardInterrupt:
        print("Stopping QEMU...", flush=True)
        exit_code = 130
    finally:
        stop_process(qemu_process)
    return exit_code


def run_snes(args, repo_root):
    snes_process = None
    exit_code = 0
    try:
        wait_for_ports()
        snes_process = subprocess.Popen(snes_command(args, repo_root))
        while True:
            return_code = snes_process.poll()
            if return_code is not None:
                exit_code = return_code
                break
            time.sleep(0.05)
    except KeyboardInterrupt:
        print("Stopping snes.py...", flush=True)
        exit_code = 130
    finally:
        stop_snes(snes_process)
    return exit_code


def run_combined(args, repo_root, qemu, image):
    log_path = os.path.join(repo_root, "log.txt")
    log_stream = open(log_path, "w", encoding="utf-8")
    print(f"Blumix log: {log_path}", flush=True)

    qemu_process = None
    blumix_process = None
    snes_process = None
    exit_code = 0
    try:
        qemu_process = subprocess.Popen(
            qemu_command(qemu, image),
            stdin=subprocess.DEVNULL,
            start_new_session=True,
        )
        wait_for_ports(qemu_process)

        blumix_process = subprocess.Popen(
            [args.python, os.path.join(repo_root, "emulation", "blumix.py")],
            stdin=subprocess.DEVNULL,
            stdout=log_stream,
            stderr=subprocess.STDOUT,
            start_new_session=True,
        )
        log_stream.close()
        log_stream = None

        snes_process = subprocess.Popen(snes_command(args, repo_root))
        while True:
            if qemu_process.poll() is not None:
                raise RuntimeError(f"QEMU exited with status {qemu_process.returncode}")
            return_code = snes_process.poll()
            if return_code is not None:
                exit_code = return_code
                break
            time.sleep(0.05)
    except KeyboardInterrupt:
        print("Stopping snes.py, blumix.py, and QEMU...", flush=True)
        exit_code = 130
    finally:
        stop_snes(snes_process)
        stop_process(blumix_process)
        stop_process(qemu_process)
        if log_stream is not None:
            log_stream.close()
    return exit_code


def main():
    args = parse_args()
    repo_root = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
    if args.snes:
        return run_snes(args, repo_root)

    qemu = find_qemu(args.qemu)
    image = os.path.abspath(args.image)
    if not os.path.isfile(image):
        raise RuntimeError(f"QEMU flash image not found: {image}")
    if args.esp:
        return run_esp(args, qemu, image)
    return run_combined(args, repo_root, qemu, image)


if __name__ == "__main__":
    try:
        sys.exit(main())
    except (OSError, RuntimeError) as error:
        print(f"run_qemu: {error}", file=sys.stderr)
        sys.exit(1)
