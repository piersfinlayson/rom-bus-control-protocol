#!/usr/bin/env python3
"""Serve a virtual cassette to CASDRV on a TRS-80 Model I, through One ROM's
USB port.

The cassette is the .CAS files given, in order, served as a loop.  CSAVE and
PRINT#-1 each write a new .CAS file to the --save directory, which is added to
the end of the cassette.

CASDRV's requests arrive on the same port as One ROM's log text.  A request is
FE seq op n data crc, where crc is the CRC-16/CCITT-FALSE of seq to the last
data byte, high byte first.  A reply is seq n data.  A request with the same
seq and op as the one before is answered with the same reply and changes
nothing.  HELLO is the exception.

FIND from SYSTEM includes the name typed at *?, and moves to the next SYSTEM
file whose name starts with it.  Level II's SYSTEM can't find a file by
reading past a BASIC program that contains $55 followed by the start of the
name.

Copyright (C) 2026 Piers Finlayson <piers@piers.rocks>
"""

import argparse
import os
import re
import sys
import time

try:
    import serial
except ImportError:
    sys.exit("cassette_server.py requires pyserial: pip install pyserial")

READ, FIND, START, WRITE, END, HELLO = range(1, 7)
NAMES = {READ: "READ", FIND: "FIND", START: "START", WRITE: "WRITE",
         END: "END", HELLO: "HELLO"}
FRAME = 0xFE
DATA_MAX = 240
# Minimum and maximum data bytes of each request
LENGTHS = {READ: (1, 1), FIND: (1, 7), START: (0, 0), WRITE: (1, DATA_MAX),
           END: (0, 0), HELLO: (0, 0)}
OK = b"\x00"
FAIL = b"\x01"
HELLO_REPLY = b"T\x03"          # protocol 3
REQUEST_TIMEOUT = 1.0

# A leader is 128 or more $00 bytes then $A5.  Level II writes 256.  SYSTEM
# data contains runs of 64 zeros and BASIC data contains 00 A5, so a shorter
# run is data.
LEADER = re.compile(rb"\x00{128,}\xa5")
SAVE_LEADER = bytes(256) + b"\xa5"


def log(msg):
    print(msg, file=sys.stderr, flush=True)


def crc16(data):
    """CRC-16/CCITT-FALSE: polynomial $1021, initial $FFFF."""
    crc = 0xFFFF
    for b in data:
        crc ^= b << 8
        for _ in range(8):
            crc = (crc << 1 ^ 0x1021 if crc & 0x8000 else crc << 1) & 0xFFFF
    return crc


def load_cas(path):
    with open(path, "rb") as f:
        data = f.read()
    if not LEADER.match(data):
        sys.exit("%s doesn't start with a leader" % path)
    return data


def header(data):
    """The type and name at the start of a recording, or None."""
    if data[:3] == b"\xd3\xd3\xd3" and len(data) >= 4:
        return "BASIC", data[3:4].decode("latin-1")
    if data[:1] == b"\x55" and len(data) >= 7:
        return "SYSTEM", data[1:7].decode("latin-1").rstrip(" ")
    return None


class Cassette:
    """The files joined into one byte stream, served as a loop.

    A recording is the bytes after one leader, up to the next.
    """

    def __init__(self, save_dir):
        self.save_dir = save_dir
        self.stream = bytearray()
        self.files = []             # (offset in stream, file name)
        self.recordings = []        # (start, end) in stream
        self.pos = 0
        self.current = None         # recording found by the last FIND
        self.count = 0              # bytes read since the last FIND
        self.recent = []            # offsets in stream of the last bytes read
        self.saving = None          # bytes between START and END

    def add(self, file, data):
        self.files.append((len(self.stream), file))
        self.stream += data
        leaders = list(LEADER.finditer(self.stream))
        ends = [m.start() for m in leaders[1:]] + [len(self.stream)]
        self.recordings = [(m.end(), end) for m, end in zip(leaders, ends)]

    def describe(self, i):
        start, end = self.recordings[i]
        file = [f for offset, f in self.files if offset <= start][-1]
        name = header(self.stream[start:end])
        return "%s: %s" % (file, "%s \"%s\"" % name if name else "data")

    def read(self, n):
        if not self.stream:
            return b""
        size = len(self.stream)
        at = [(self.pos + i) % size for i in range(n)]
        data = bytes(self.stream[i] for i in at)
        self.pos = (self.pos + n) % size
        self.recent = (self.recent + at)[-256:]
        if self.current is not None:
            start, end = self.recordings[self.current]
            if self.count < end - start <= self.count + n:
                log("%s read, %d bytes" % (self.describe(self.current),
                                           end - start))
            self.count += n
        return data

    def find(self, unread, name=b""):
        if not self.stream:
            return FAIL
        # A file saved after a read to or past the end of the cassette is
        # added after the last byte of the old stream.  So the position is
        # the one after the last byte Level II used, found from where it was
        # read, not by counting back.
        if unread < len(self.recent):
            self.pos = self.recent[-unread - 1] + 1
        elif unread == len(self.recent) > 0:
            self.pos = self.recent[0]
        else:
            self.pos = (self.pos - unread) % len(self.stream)
        self.recent = []
        self.count -= unread
        if self.current is not None:
            start, end = self.recordings[self.current]
            if 0 < self.count < end - start:
                log("%s read, %d of %d bytes" % (
                    self.describe(self.current), self.count, end - start))
        order = sorted(range(len(self.recordings)),
                       key=lambda i: self.recordings[i][0] <= self.pos)
        if name:
            named = [i for i in order if self.system_named(i, name)]
            if not named:
                log("no SYSTEM file named %s" % name.decode("latin-1"))
            order = named or order
        self.current = order[0]
        self.pos = self.recordings[self.current][0] % len(self.stream)
        self.count = 0
        log("%s found" % self.describe(self.current))
        return OK

    def system_named(self, i, name):
        start, end = self.recordings[i]
        data = self.stream[start:end]
        return data[:1] == b"\x55" and data[1:7].startswith(name)

    def start(self):
        self.saving = bytearray()
        return OK

    def write(self, data):
        if self.saving is None:
            return FAIL
        self.saving += data
        return OK

    def end(self):
        if self.saving is None:
            return FAIL
        data = SAVE_LEADER + self.saving
        self.saving = None
        file = self.save(data)
        self.add(file, data)
        log("%s saved, %d bytes" % (file, len(data)))
        return OK

    def save(self, data):
        """Write data to a new .CAS file and return the file's name."""
        name = header(data[len(SAVE_LEADER):])
        base = None
        if name and name[1].isascii() and name[1].isalnum():
            base = name[1]
        for file in save_names(base):
            try:
                with open(os.path.join(self.save_dir, file), "xb") as f:
                    f.write(data)
                return file
            except FileExistsError:
                pass


def save_names(base):
    if base:
        yield base + ".cas"
    n = 1
    while True:
        yield "%s-%d.cas" % (base or "cassette", n)
        n += 1


class Link:
    """Separates CASDRV's requests from One ROM's log text, and replies."""

    def __init__(self, port, cassette):
        self.port = port
        self.cassette = cassette
        self.buf = bytearray()      # bytes not yet a request or log text
        self.text = bytearray()     # log text up to the end of a line
        self.since = None           # when the FE at the start of buf arrived
        self.last = None            # (seq, op, reply) of the last request

    def serve(self):
        while True:
            self.buf += self.port.read(max(1, self.port.in_waiting))
            self.parse()

    def parse(self):
        while self.buf:
            i = self.buf.find(FRAME)
            if i != 0:
                self.log_text(self.buf if i < 0 else self.buf[:i])
                del self.buf[:len(self.buf) if i < 0 else i]
                self.since = None
                continue
            if self.since is None:
                self.since = time.monotonic()
            if len(self.buf) < 4 or len(self.buf) < 6 + self.buf[3]:
                if time.monotonic() - self.since < REQUEST_TIMEOUT:
                    return
                self.discard("incomplete")
                continue
            n = self.buf[3]
            frame = bytes(self.buf[:6 + n])
            if crc16(frame[1:-2]) != int.from_bytes(frame[-2:], "big"):
                self.discard("with a bad CRC")
                continue
            del self.buf[:6 + n]
            self.since = None
            self.request(frame[1], frame[2], frame[4:-2])

    def discard(self, why):
        log("request %s discarded: %s" % (why, self.buf[:16].hex(" ")))
        del self.buf[:1]
        self.since = None

    def log_text(self, data):
        self.text += data
        while b"\n" in self.text:
            line, _, self.text = self.text.partition(b"\n")
            line = "".join(chr(b) if 32 <= b < 127 else "\\x%02x" % b
                           for b in line.rstrip(b"\r"))
            if line:
                log("one rom: " + line)

    def request(self, seq, op, data):
        if op == HELLO and not data:
            self.last = None
            return self.reply(seq, HELLO_REPLY)
        if self.last and self.last[:2] == (seq, op):
            log("%s %02X repeated, reply sent again" % (NAMES[op], seq))
            return self.reply(seq, self.last[2])
        low, high = LENGTHS.get(op, (1, 0))
        if not low <= len(data) <= high or \
                op == READ and not 1 <= data[0] <= DATA_MAX:
            log("invalid request %02X %s discarded" % (op, data.hex(" ")))
            return
        if op == READ:
            out = self.cassette.read(data[0])
        elif op == FIND:
            out = self.cassette.find(data[0], bytes(data[1:]))
        elif op == START:
            out = self.cassette.start()
        elif op == WRITE:
            out = self.cassette.write(data)
        else:
            out = self.cassette.end()
        self.last = (seq, op, out)
        self.reply(seq, out)

    def reply(self, seq, data):
        self.port.write(bytes([seq, len(data)]) + data)


def main():
    parser = argparse.ArgumentParser(
        description="Serve a virtual cassette of .CAS files to CASDRV on a "
                    "TRS-80 Model I.")
    parser.add_argument(
        "--save", metavar="DIR", default=".",
        help="directory for saved files (default: the current directory)")
    parser.add_argument(
        "port", metavar="PORT",
        help="One ROM's USB serial port, or a pyserial URL, for example "
             "socket://127.0.0.1:5555")
    parser.add_argument(
        "files", metavar="FILE.cas", nargs="*",
        help=".CAS files to serve, in order")
    args = parser.parse_args()

    if not os.path.isdir(args.save):
        sys.exit("%s isn't a directory" % args.save)

    cassette = Cassette(args.save)
    for path in args.files:
        cassette.add(os.path.basename(path), load_cas(path))
    for i in range(len(cassette.recordings)):
        log(cassette.describe(i))

    try:
        port = serial.serial_for_url(args.port, timeout=0.1)
    except serial.SerialException as e:
        sys.exit("cassette_server.py: %s" % e)

    try:
        Link(port, cassette).serve()
    except serial.SerialException as e:
        sys.exit("cassette_server.py: %s" % e)
    except KeyboardInterrupt:
        pass
    finally:
        port.close()


if __name__ == "__main__":
    main()
