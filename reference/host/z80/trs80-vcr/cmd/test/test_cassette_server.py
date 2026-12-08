#!/usr/bin/env python3
"""Protocol tests for cassette_server.py, run against real .CAS files.

The test plays the TRS-80 side of the pipe and One ROM's log text over
socket:// and runs cassette_server.py as it would be run.  TRS80_CAS_DIR is the
directory holding meteor.cas and robot.cas (SYSTEM) and startrek.cas and
taipan.cas (BASIC).

    TRS80_CAS_DIR=DIR python3 test_cassette_server.py

Copyright (C) 2026 Piers Finlayson <piers@piers.rocks>
"""

import os
import socket
import subprocess
import sys
import tempfile
import time
import unittest

CASSETTE_SERVER = os.path.join(os.path.dirname(os.path.abspath(__file__)),
                               "..", "..", "server", "cassette_server.py")
CAS_FILES = ["meteor.cas", "robot.cas", "startrek.cas", "taipan.cas"]
READ, FIND, START, WRITE, END, HELLO = range(1, 7)

cas_dir = None


def setUpModule():
    global cas_dir
    cas_dir = os.environ.get("TRS80_CAS_DIR")
    if not cas_dir:
        raise SystemExit("set TRS80_CAS_DIR to the directory holding %s"
                         % ", ".join(CAS_FILES))
    missing = [t for t in CAS_FILES if not os.path.isfile(cas(t))]
    if missing:
        raise SystemExit("%s: missing %s" % (cas_dir, ", ".join(missing)))
    try:
        import serial  # noqa: F401
    except ImportError:
        raise SystemExit("%s doesn't have pyserial" % sys.executable)


def cas(name):
    return os.path.join(cas_dir, name)


def raw(name):
    with open(cas(name), "rb") as f:
        return f.read()


def after_sync(name):
    """The bytes after a file's leader and sync."""
    data = raw(name)
    return data[data.index(b"\xa5") + 1:]


def crc16(data):
    crc = 0xFFFF
    for b in data:
        crc ^= b << 8
        for _ in range(8):
            crc = (crc << 1 ^ 0x1021 if crc & 0x8000 else crc << 1) & 0xFFFF
    return crc


def frame(seq, op, data=b""):
    body = bytes([seq, op, len(data)]) + bytes(data)
    return b"\xfe" + body + crc16(body).to_bytes(2, "big")


class Server:
    """cassette_server.py on one end of a socket, the test on the other."""

    def __init__(self, files, save_dir):
        listener = socket.create_server(("127.0.0.1", 0))
        listener.settimeout(10)
        url = "socket://127.0.0.1:%d" % listener.getsockname()[1]
        self.proc = subprocess.Popen(
            [sys.executable, CASSETTE_SERVER, "--save", save_dir, url] + files,
            stderr=subprocess.PIPE, text=True)
        self.sock = listener.accept()[0]
        listener.close()
        self.sock.settimeout(5)
        self.seq = 0

    def recv(self, count):
        data = b""
        while len(data) < count:
            chunk = self.sock.recv(count - len(data))
            if not chunk:
                raise AssertionError(
                    "cassette_server.py closed the connection")
            data += chunk
        return data

    def next_seq(self):
        self.seq = (self.seq + 1) & 0xFF
        return self.seq

    def request(self, op, data=b"", seq=None, before=b""):
        """Send a request and return its reply's data."""
        if seq is None:
            seq = self.next_seq()
        self.sock.sendall(before + frame(seq, op, data))
        got, n = self.recv(2)
        assert got == seq, "reply seq %02X, wanted %02X" % (got, seq)
        return self.recv(n)

    def silent(self):
        self.sock.settimeout(0.3)
        try:
            return self.sock.recv(1) == b""
        except socket.timeout:
            return True
        finally:
            self.sock.settimeout(5)

    def read(self, n):
        return self.request(READ, [n])

    def find(self, unread=0, name=b""):
        return self.request(FIND, bytes([unread]) + name)

    def read_bytes(self, count, sizes=(240,)):
        data = b""
        i = 0
        while len(data) < count:
            n = min(sizes[i % len(sizes)], count - len(data))
            chunk = self.read(n)
            assert len(chunk) == n
            data += chunk
            i += 1
        return data

    def save(self, data):
        assert self.request(START) == b"\x00"
        for i in range(0, len(data), 240):
            assert self.request(WRITE, data[i:i + 240]) == b"\x00"
        assert self.request(END) == b"\x00"

    def close(self):
        """Close the connection and return cassette_server.py's stderr."""
        self.sock.close()
        try:
            return self.proc.communicate(timeout=5)[1]
        except subprocess.TimeoutExpired:
            self.proc.kill()
            raise


class CassetteServerTest(unittest.TestCase):
    def setUp(self):
        self.save_dir = tempfile.TemporaryDirectory()
        self.server = None

    def tearDown(self):
        if self.server:
            self.log = self.server.close()
        self.save_dir.cleanup()

    def start(self, *names):
        self.server = Server([cas(n) for n in names], self.save_dir.name)
        return self.server

    def stderr(self):
        log = self.server.close()
        self.server = None
        return log

    def test_crc(self):
        # cassette_server.py's CRC, not the test's copy, against the standard
        # vector
        import importlib.machinery
        import importlib.util
        loader = importlib.machinery.SourceFileLoader("cassette_server",
                                                      CASSETTE_SERVER)
        spec = importlib.util.spec_from_loader("cassette_server", loader)
        module = importlib.util.module_from_spec(spec)
        loader.exec_module(module)
        self.assertEqual(module.crc16(b"123456789"), 0x29B1)
        self.assertEqual(crc16(b"123456789"), 0x29B1)

    def test_hello(self):
        s = self.start()
        self.assertEqual(s.request(HELLO), b"\x54\x03")

    def test_whole_cassette(self):
        s = self.start(*CAS_FILES)
        stream = b"".join(raw(t) for t in CAS_FILES)
        self.assertEqual(s.read_bytes(len(stream) + 1000, [240, 1, 7, 128]),
                         stream + stream[:1000])

    def test_find_basic(self):
        s = self.start("startrek.cas")
        self.assertEqual(s.find(), b"\x00")
        data = after_sync("startrek.cas")
        self.assertEqual(s.read_bytes(len(data)), data)

    def test_find_system(self):
        s = self.start("meteor.cas")
        self.assertEqual(s.find(), b"\x00")
        data = after_sync("meteor.cas")
        self.assertEqual(s.read_bytes(len(data), [1, 2, 7, 240, 128]), data)

    def test_read_runs_into_next_file(self):
        s = self.start("meteor.cas", "robot.cas")
        self.assertEqual(s.find(), b"\x00")
        expect = after_sync("meteor.cas") + raw("robot.cas") \
            + raw("meteor.cas")[:300]
        self.assertEqual(s.read_bytes(len(expect)), expect)

    def test_find_steps_back_unread(self):
        s = self.start("meteor.cas", "robot.cas")
        self.assertEqual(s.find(), b"\x00")
        s.read_bytes(len(after_sync("meteor.cas")) + 300)
        self.assertEqual(s.find(240), b"\x00")
        self.assertEqual(s.read(16), after_sync("robot.cas")[:16])

    def test_find_steps_back_unread_after_save(self):
        # Read ahead past the end of the cassette, then save a file there.  The
        # unread bytes are the end of startrek and the start of the cassette, and
        # the saved file is now between them.
        s = self.start("startrek.cas")
        self.assertEqual(s.find(), b"\x00")
        s.read_bytes(len(after_sync("startrek.cas")) + 100)
        data = after_sync("meteor.cas")
        s.save(data)
        self.assertEqual(s.find(110), b"\x00")
        self.assertEqual(s.read(16), data[:16])

    def test_find_after_save_at_end(self):
        # Read exactly to the end of the cassette, then save a file.  The saved
        # file is next, not the start of the cassette.
        s = self.start("startrek.cas")
        self.assertEqual(s.find(), b"\x00")
        s.read_bytes(len(after_sync("startrek.cas")))
        data = after_sync("meteor.cas")
        s.save(data)
        self.assertEqual(s.find(), b"\x00")
        self.assertEqual(s.read(16), data[:16])

    def test_find_steps_back_wrapped_after_save(self):
        # Read to the end of the cassette and on into its start, then save a
        # file.  The unread bytes are all from the start of the cassette, so
        # the saved file comes before them.
        s = self.start("startrek.cas", "meteor.cas")
        self.assertEqual(s.find(), b"\x00")
        self.assertEqual(s.find(), b"\x00")
        s.read_bytes(len(after_sync("meteor.cas")) + 100)
        data = after_sync("robot.cas")
        s.save(data)
        self.assertEqual(s.find(100), b"\x00")
        self.assertEqual(s.read(16), data[:16])

    def test_find_wraps(self):
        s = self.start("startrek.cas", "meteor.cas", "robot.cas")
        self.assertEqual(s.read(16), bytes(16))
        for name in ["startrek.cas", "meteor.cas", "robot.cas",
                     "startrek.cas", "meteor.cas"]:
            self.assertEqual(s.find(), b"\x00")
            self.assertEqual(s.read(16), after_sync(name)[:16])

    def test_find_system_by_name(self):
        # taipan contains "UM" and "UR", which stop Level II's SYSTEM finding
        # METEOR or ROBOT after it.  FIND with the name skips to the file.
        s = self.start("meteor.cas", "taipan.cas", "robot.cas")
        for name in [b"ROBOT", b"METEOR", b"MET", b"ROBOT"]:
            self.assertEqual(s.find(name=name), b"\x00")
            want = after_sync("robot.cas" if name == b"ROBOT" else "meteor.cas")
            self.assertEqual(s.read(16), want[:16])

    def test_find_system_name_missing(self):
        s = self.start("startrek.cas", "meteor.cas")
        self.assertEqual(s.find(name=b"ROBOT"), b"\x00")
        self.assertEqual(s.read(16), after_sync("startrek.cas")[:16])
        self.assertIn("no SYSTEM file named ROBOT", self.stderr())

    def test_find_system_name_steps_back_unread(self):
        s = self.start("robot.cas", "meteor.cas")
        self.assertEqual(s.find(), b"\x00")
        s.read_bytes(len(after_sync("robot.cas")) + 300)
        self.assertEqual(s.find(240, b"ROBOT"), b"\x00")
        self.assertEqual(s.read(16), after_sync("robot.cas")[:16])

    def test_empty_cassette(self):
        s = self.start()
        self.assertEqual(s.find(), b"\x01")
        self.assertEqual(s.read(240), b"")

    def test_write_without_start(self):
        s = self.start()
        self.assertEqual(s.request(WRITE, [0xAA, 0xBB]), b"\x01")
        self.assertEqual(s.request(END), b"\x01")
        self.assertEqual(os.listdir(self.save_dir.name), [])

    def test_save_basic(self):
        data = after_sync("startrek.cas")
        s = self.start("meteor.cas")
        s.save(data)
        path = os.path.join(self.save_dir.name, "s.cas")
        with open(path, "rb") as f:
            self.assertEqual(f.read(), bytes(256) + b"\xa5" + data)

        # The saved file follows meteor on the cassette.
        self.assertEqual(s.find(), b"\x00")
        self.assertEqual(s.read(16), after_sync("meteor.cas")[:16])
        self.assertEqual(s.find(), b"\x00")
        self.assertEqual(s.read_bytes(len(data)), data)

        s.save(data)
        self.assertEqual(sorted(os.listdir(self.save_dir.name)),
                         ["s-1.cas", "s.cas"])
        self.server.close()

        self.server = Server([path], self.save_dir.name)
        self.assertEqual(self.server.find(), b"\x00")
        self.assertEqual(self.server.read_bytes(len(data)), data)

    def test_save_system(self):
        data = after_sync("robot.cas")
        s = self.start()
        s.save(data)
        self.assertEqual(os.listdir(self.save_dir.name), ["ROBOT.cas"])
        self.assertEqual(s.find(), b"\x00")
        self.assertEqual(s.read_bytes(len(data)), data)

    def test_log_text(self):
        s = self.start("startrek.cas")
        self.assertEqual(s.request(HELLO, before=b"One ROM\r\nERROR: x\r\n"),
                         b"\x54\x03")
        log = self.stderr()
        self.assertIn("one rom: One ROM\n", log)
        self.assertIn("one rom: ERROR: x\n", log)

    def test_log_text_inside_frame(self):
        s = self.start("startrek.cas")
        f = frame(s.next_seq(), READ, [16])
        s.sock.sendall(f[:3] + b"ERROR: x\r\n" + f[3:])
        self.assertTrue(s.silent())
        self.assertEqual(s.request(READ, [16], seq=s.seq), bytes(16))
        self.assertEqual(s.read(16), bytes(16))
        self.assertIn("one rom: \\x01\\x01ERROR: x\n", self.stderr())

    def test_bad_crc_with_right_sum(self):
        # Swapped data bytes leave an 8-bit sum unchanged.
        s = self.start()
        self.assertEqual(s.request(START), b"\x00")
        f = frame(s.next_seq(), WRITE, b"XY")
        s.sock.sendall(f[:4] + b"YX" + f[6:])
        self.assertTrue(s.silent())
        self.assertEqual(s.request(END), b"\x00")
        with open(os.path.join(self.save_dir.name, "cassette-1.cas"), "rb") as f:
            self.assertEqual(f.read(), bytes(256) + b"\xa5")

    def test_bad_crc(self):
        s = self.start("startrek.cas")
        f = frame(s.next_seq(), READ, [16])
        s.sock.sendall(f[:-1] + bytes([f[-1] ^ 1]))
        self.assertTrue(s.silent())
        self.assertEqual(s.read(16), bytes(16))
        self.assertIn("request with a bad CRC discarded", self.stderr())

    def test_partial_frame_then_resent(self):
        # A request cut short and sent again at once.
        s = self.start()
        self.assertEqual(s.request(START), b"\x00")
        f = frame(s.next_seq(), WRITE, [0xAA, 0xBB])
        s.sock.sendall(f[:4])
        self.assertEqual(s.request(WRITE, [0xAA, 0xBB], seq=s.seq), b"\x00")
        self.assertEqual(s.request(END), b"\x00")
        with open(os.path.join(self.save_dir.name, "cassette-1.cas"), "rb") as f:
            self.assertEqual(f.read(), bytes(256) + b"\xa5\xaa\xbb")

    def test_incomplete_frame_discarded(self):
        s = self.start("startrek.cas")
        s.sock.sendall(frame(s.next_seq(), READ, [16])[:4])
        time.sleep(1.3)
        self.assertTrue(s.silent())
        self.assertEqual(s.read(16), bytes(16))
        self.assertIn("request incomplete discarded", self.stderr())

    def test_repeat_not_applied_again(self):
        s = self.start("startrek.cas")
        data = raw("startrek.cas")
        seq = s.next_seq()
        self.assertEqual(s.request(READ, [16], seq=seq), data[:16])
        self.assertEqual(s.request(READ, [16], seq=seq), data[:16])
        self.assertEqual(s.read(16), data[16:32])

        self.assertEqual(s.request(START), b"\x00")
        seq = s.next_seq()
        for _ in range(2):
            self.assertEqual(s.request(WRITE, [0xAA], seq=seq), b"\x00")
        self.assertEqual(s.request(END), b"\x00")
        with open(os.path.join(self.save_dir.name, "cassette-1.cas"), "rb") as f:
            self.assertEqual(f.read(), bytes(256) + b"\xa5\xaa")

    def test_hello_clears_repeat(self):
        s = self.start("startrek.cas")
        data = raw("startrek.cas")
        self.assertEqual(s.request(READ, [16], seq=7), data[:16])
        self.assertEqual(s.request(HELLO, seq=7), b"\x54\x03")
        self.assertEqual(s.request(HELLO, seq=7), b"\x54\x03")
        self.assertEqual(s.request(READ, [16], seq=7), data[16:32])

    def test_bad_requests_discarded(self):
        s = self.start("startrek.cas")
        for op, data in [(0x99, b""), (READ, [0]), (READ, [241]),
                         (READ, [1, 2]), (START, [1]), (WRITE, b""),
                         (FIND, bytes(8))]:
            s.sock.sendall(frame(s.next_seq(), op, data))
        self.assertTrue(s.silent())
        self.assertEqual(s.read(16), bytes(16))
        self.assertEqual(self.stderr().count("discarded"), 7)


if __name__ == "__main__":
    unittest.main()
