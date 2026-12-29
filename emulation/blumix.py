#!/usr/bin/env python3
"""Blumix PC client speaking the 16-bit binary UART protocol."""

import argparse
import socket
import sys
import time


PING_WORD = 0xAAAA
PONG_WORD = 0xBBBB


def parse_args():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--host", default="127.0.0.1")
    parser.add_argument("--port", type=int, default=5555)
    return parser.parse_args()


def connect_forever(host, port):
    while True:
        try:
            return socket.create_connection((host, port), timeout=1)
        except OSError:
            time.sleep(0.1)


def main():
    args = parse_args()
    print("Blumix turned On, waiting for messages.", flush=True)

    connection = None
    try:
        connection = connect_forever(args.host, args.port)
        connection.settimeout(0.2)
        buffer = bytearray()

        while True:
            try:
                chunk = connection.recv(4096)
            except socket.timeout:
                continue
            except OSError:
                return 0
            if not chunk:
                return 0

            buffer.extend(chunk)
            while len(buffer) >= 2:
                word = int.from_bytes(buffer[:2], "big")
                del buffer[:2]

                if word != PING_WORD:
                    continue

                print("(PING RECEBIDO)", flush=True)
                try:
                    connection.sendall(PONG_WORD.to_bytes(2, "big"))
                except OSError:
                    return 0
                print("(PONG ENVIADO)", flush=True)
    except KeyboardInterrupt:
        return 130
    finally:
        if connection is not None:
            try:
                connection.close()
            except OSError:
                pass


if __name__ == "__main__":
    sys.exit(main())
