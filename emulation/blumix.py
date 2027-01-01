#!/usr/bin/env python3
"""Blumix PC client speaking framed 16-bit binary UART words."""

import argparse
import socket
import sys
import time


STX = 0x02
ETX = 0x03
PING_WORD = 0xAAAA
PONG_WORD = 0xBBBB
FRAME_SIZE = 4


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


def extract_frames(buffer):
    """Yield complete (little-endian) words and discard malformed frames."""
    words = []
    while True:
        try:
            start = buffer.index(STX)
        except ValueError:
            buffer.clear()
            break
        if start:
            del buffer[:start]
        if len(buffer) < FRAME_SIZE:
            break
        if buffer[FRAME_SIZE - 1] != ETX:
            del buffer[:FRAME_SIZE]
            continue
        words.append(int.from_bytes(buffer[1:3], "little"))
        del buffer[:FRAME_SIZE]
    return words


def encode_word(word):
    return bytes((STX, word & 0xFF, (word >> 8) & 0xFF, ETX))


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
            for word in extract_frames(buffer):
                if word != PING_WORD:
                    continue

                print("(PING RECEIVED)", flush=True)
                try:
                    connection.sendall(encode_word(PONG_WORD))
                except OSError:
                    return 0
                print("(PONG SENT)", flush=True)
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
