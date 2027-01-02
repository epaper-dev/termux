"""Tests for guest/bin/rootbridge-speak-play (plays the sound of speak.py through the playback-only inputs of PulseAudio) and for
the inputs in termux/pulse/default.pa (run: python3 -I -m unittest)."""
import importlib.machinery
import importlib.util
import io
import os
import re
import socket
import sys
import threading
import unittest

HERE = os.path.dirname(os.path.abspath(__file__))
SCRIPT = os.path.join(HERE, "..", "guest", "bin", "rootbridge-speak-play")
DEFAULT_PA = os.path.join(HERE, "..", "termux", "pulse", "default.pa")

loader = importlib.machinery.SourceFileLoader("speak_play", SCRIPT)
spec = importlib.util.spec_from_loader("speak_play", loader)
speak_play = importlib.util.module_from_spec(spec)
loader.exec_module(speak_play)


class Clock:
    """A clock that only moves when the program sleeps."""

    def __init__(self):
        self.t = 0.0
        self.sleeps = []

    def now(self):
        return self.t

    def sleep(self, seconds):
        self.sleeps.append(seconds)
        self.t += seconds


class Sink:
    """What the server got, and when (on the clock)."""

    def __init__(self, clock):
        self.clock, self.got = clock, []

    def sendall(self, data):
        self.got.append((self.clock.t, len(data)))


class TestPlay(unittest.TestCase):
    def test_the_rate_comes_from_the_arguments_of_play(self):
        args = ["-q", "--buffer", "4096", "-t", "raw", "-r", "24000", "-e", "signed", "-b", "16", "-c", "1", "-", "-t", "pulseaudio"]
        self.assertEqual(speak_play.rate_of(args), 24000)
        self.assertEqual(speak_play.rate_of(["-q", "-r", "x"]), 0)
        self.assertEqual(speak_play.rate_of(["-q"]), 0)
        self.assertEqual(speak_play.rate_of(["-r"]), 0)

    def test_everything_arrives_at_the_pace_of_the_sound(self):
        clock, sink = Clock(), Sink(Clock())
        sink.clock = clock
        rate, seconds = 24000, 3
        data = bytes(rate * 2 * seconds)
        played = speak_play.play(io.BytesIO(data), sink, rate, clock.now, clock.sleep)
        self.assertAlmostEqual(played, seconds, places=6)
        self.assertEqual(sum(n for _, n in sink.got), len(data))
        # never more than LEAD (and one block) ahead of the clock: a stop is heard at once
        sent = 0
        for t, n in sink.got:
            sent += n
            self.assertLessEqual(sent / (rate * 2) - t, speak_play.LEAD + speak_play.BLOCK / (rate * 2) + 1e-6)
        # and it waits for the end of the sound, like play, so the next text does not start over it
        self.assertGreaterEqual(clock.t, seconds + speak_play.TAIL - 1e-6)

    def test_a_pause_of_the_input_does_not_bring_a_burst_or_an_early_end(self):
        """The next sentence is still being made: the clock runs while nothing comes. What comes after is paced again from there,
        and the end waits for the last sound (the next text must not start over it)."""
        clock, sink = Clock(), Sink(Clock())
        sink.clock = clock
        rate = 24000
        second = bytes(rate * 2)

        class Stalling:
            def __init__(self):
                self.parts = [second, None, second]   # None: nothing comes for five seconds

            def read(self, n):
                while self.parts and self.parts[0] is None:
                    self.parts.pop(0)
                    clock.t += 5
                if not self.parts:
                    return b""
                part = self.parts[0]
                self.parts[0] = part[n:]
                if not self.parts[0]:
                    self.parts.pop(0)
                return part[:n]

        speak_play.play(Stalling(), sink, rate, clock.now, clock.sleep)
        late = [(t, n) for t, n in sink.got if t >= 5.5]
        sent = 0
        for t, n in late:
            sent += n
            self.assertLessEqual(sent / (rate * 2) - (t - late[0][0]), speak_play.LEAD + speak_play.BLOCK / (rate * 2) + 1e-6)
        self.assertGreaterEqual(clock.t, late[0][0] + 1 + speak_play.TAIL - speak_play.BLOCK / (rate * 2) - 1e-6)

    def test_an_empty_input_ends_quickly(self):
        clock = Clock()
        self.assertEqual(speak_play.play(io.BytesIO(b""), Sink(clock), 8000, clock.now, clock.sleep), 0)
        self.assertLessEqual(clock.t, speak_play.TAIL + 1e-6)


class TestMain(unittest.TestCase):
    def setUp(self):
        self.server = socket.socket()
        self.server.bind(("127.0.0.1", 0))
        self.server.listen(1)
        self.port = self.server.getsockname()[1]
        self.addCleanup(self.server.close)
        self.old_ports = dict(speak_play.PORTS)
        speak_play.PORTS[8000] = self.port
        self.addCleanup(lambda: (speak_play.PORTS.clear(), speak_play.PORTS.update(self.old_ports)))
        self.old_stdin = sys.stdin
        self.addCleanup(setattr, sys, "stdin", self.old_stdin)

    def run_main(self, args, data):
        class In:
            buffer = io.BytesIO(data)
        sys.stdin = In
        received = []

        def accept():
            conn, _ = self.server.accept()
            with conn:
                while True:
                    chunk = conn.recv(4096)
                    if not chunk:
                        break
                    received.append(chunk)

        thread = threading.Thread(target=accept, daemon=True)
        thread.start()
        err = io.StringIO()
        old_err, sys.stderr = sys.stderr, err
        try:
            rc = speak_play.main(args)
        finally:
            sys.stderr = old_err
        thread.join(5)
        return rc, b"".join(received), err.getvalue()

    def test_the_sound_reaches_the_input_of_its_rate(self):
        data = bytes(range(256)) * 20   # 5120 bytes: 0.32 s at 8000 Hz
        rc, got, err = self.run_main(["-q", "-t", "raw", "-r", "8000", "-e", "signed", "-b", "16", "-c", "1", "-", "-t", "pulseaudio"], data)
        self.assertEqual((rc, got, err), (0, data, ""))

    def test_a_rate_that_is_not_offered_fails_with_a_message(self):
        rc, got, err = self.run_main(["-r", "44100"], b"x")
        self.assertEqual(rc, 1)
        self.assertIn("44100", err)

    def test_no_input_there_fails_with_a_message(self):
        self.server.close()
        rc, _, err = self.run_main_without_server()
        self.assertEqual(rc, 1)
        self.assertIn("no sound input", err)

    def run_main_without_server(self):
        class In:
            buffer = io.BytesIO(b"x")
        sys.stdin = In
        err = io.StringIO()
        old_err, sys.stderr = sys.stderr, err
        try:
            rc = speak_play.main(["-r", "8000"])
        finally:
            sys.stderr = old_err
        return rc, b"", err.getvalue()


class TestDefaultPa(unittest.TestCase):
    """The inputs in default.pa and the ports of the client are the same, and the inputs only play."""

    def lines(self):
        with open(DEFAULT_PA, encoding="utf-8") as fh:
            return [l for l in fh.read().splitlines() if l.startswith("load-module module-simple-protocol-tcp")]

    def test_the_ports_and_rates_match_the_client(self):
        found = {}
        for line in self.lines():
            port = int(re.search(r"\bport=(\d+)", line).group(1))
            rate = int(re.search(r"\brate=(\d+)", line).group(1))
            found[rate] = port
        self.assertEqual(found, speak_play.PORTS)

    def test_the_inputs_play_only_on_the_loopback_address(self):
        self.assertEqual(len(self.lines()), len(speak_play.PORTS))
        for line in self.lines():
            for part in ("listen=127.0.0.1", "playback=true", "record=false", "format=s16le", "channels=1"):
                self.assertIn(part, line)

    def test_they_come_after_nofail_so_that_a_busy_port_does_not_stop_pulseaudio(self):
        with open(DEFAULT_PA, encoding="utf-8") as fh:
            text = fh.read()
        self.assertLess(text.index(".nofail"), text.index("module-simple-protocol-tcp"))


if __name__ == "__main__":
    unittest.main()
