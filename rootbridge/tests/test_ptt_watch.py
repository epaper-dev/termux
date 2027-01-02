"""Tests for guest/bin/rootbridge-ptt-watch (the mark `recording` and the beeps of push to talk in a separated session; run: python3 -I -m unittest)."""
import importlib.machinery
import importlib.util
import os
import shutil
import socket
import tempfile
import threading
import unittest

HERE = os.path.dirname(os.path.abspath(__file__))
SCRIPT = os.path.join(HERE, "..", "guest", "bin", "rootbridge-ptt-watch")

loader = importlib.machinery.SourceFileLoader("ptt_watch", SCRIPT)
spec = importlib.util.spec_from_loader("ptt_watch", loader)
ptt_watch = importlib.util.module_from_spec(spec)
loader.exec_module(ptt_watch)


class FakeProc:
    """A /proc with processes; `sleep` of the watcher runs the script of the test, step by step."""

    def __init__(self, test):
        self.dir = tempfile.mkdtemp()
        test.addCleanup(shutil.rmtree, self.dir, True)
        self.played = []
        self.steps = []
        self.mark = FakeMark(self)

    def add(self, pid, *args):
        os.makedirs(os.path.join(self.dir, str(pid)), exist_ok=True)
        with open(os.path.join(self.dir, str(pid), "cmdline"), "wb") as fh:
            fh.write(b"\0".join(a.encode() for a in args) + b"\0")

    def remove(self, pid):
        shutil.rmtree(os.path.join(self.dir, str(pid)))

    def play(self, data):
        self.played.append("high" if data == ptt_watch.HIGH else "low" if data == ptt_watch.LOW else "?")

    def sleep(self, seconds):
        if self.steps:
            self.steps.pop(0)()


class FakeMark:
    """What the daemon would see of `recording`: the log of set / touch / clear."""

    def __init__(self, proc):
        self.proc = proc
        self.log = []

    def set(self, pid):
        self.log.append("set %d" % pid)

    def touch(self):
        self.log.append("touch")

    def clear(self):
        self.log.append("clear")


REC = ("/usr/bin/rec", "-q", "--buffer", "1024", "-t", "raw", "-r", "16000", "-")


class Recorders(unittest.TestCase):
    def test_finds_the_recorder_of_claude_code_only(self):
        p = FakeProc(self)
        p.add(10, *REC)
        p.add(11, "/usr/bin/rec", "song.wav")             # another rec
        p.add(12, "/usr/bin/sox", "--buffer", "1024", "-t", "raw")
        p.add(13, "bash")
        os.makedirs(os.path.join(p.dir, "self"))
        self.assertEqual(ptt_watch.recorders(p.dir), {10})

    def test_a_missing_proc_is_no_recorder(self):
        self.assertEqual(ptt_watch.recorders("/nonexistent-proc"), set())

    def test_a_known_process_is_not_read_again(self):
        p = FakeProc(self)
        p.add(10, *REC)
        p.add(13, "bash")
        seen = {}
        for _ in range(ptt_watch.LOOKS):
            self.assertEqual(ptt_watch.recorders(p.dir, seen), {10})
        for pid in (10, 13):
            os.remove(os.path.join(p.dir, str(pid), "cmdline"))   # reading it would fail now
        self.assertEqual(ptt_watch.recorders(p.dir, seen), {10})
        self.assertEqual(seen, {"10": True, "13": ptt_watch.LOOKS})
        p.remove(10)
        self.assertEqual(ptt_watch.recorders(p.dir, seen), set())
        self.assertNotIn("10", seen)


class Watch(unittest.TestCase):
    def run_watch(self, p, rounds, beep=True):
        ptt_watch.watch(p.dir, p.mark, p.play, p.sleep, beep, rounds)

    def test_high_when_it_runs_and_low_when_it_ends(self):
        p = FakeProc(self)
        p.steps = [lambda: p.add(20, *REC)] + [lambda: None] * 3 + [lambda: p.remove(20)]
        self.run_watch(p, 3)
        self.assertEqual(p.played, ["high", "low"])
        self.assertEqual(p.mark.log[0], "set 20")
        self.assertEqual(p.mark.log[-1], "clear")
        self.assertIn("touch", p.mark.log)

    def test_a_recorder_that_ran_before_is_left_alone(self):
        p = FakeProc(self)
        p.add(30, *REC)
        self.run_watch(p, 3)
        self.assertEqual(p.played, [])
        self.assertEqual(p.mark.log, [])

    def test_without_beeps_the_mark_is_still_made_and_removed(self):
        p = FakeProc(self)
        p.steps = [lambda: p.add(25, *REC)] + [lambda: None] * 3 + [lambda: p.remove(25)]
        self.run_watch(p, 3, beep=False)
        self.assertEqual(p.played, [])
        self.assertEqual((p.mark.log[0], p.mark.log[-1]), ("set 25", "clear"))

    def test_a_recorder_that_ends_at_once_gets_no_beep(self):
        p = FakeProc(self)
        p.steps = [lambda: p.add(40, *REC), lambda: p.remove(40)]
        self.run_watch(p, 3)
        self.assertEqual(p.played, [])
        self.assertEqual(p.mark.log, ["set 40", "clear"])

    def test_it_ends_when_its_parent_is_gone(self):
        p = FakeProc(self)
        p.add(60, *REC)
        real = ptt_watch.os.getppid
        answers = iter([real(), real() + 100000])   # at the start the launcher is there, then it is gone
        ptt_watch.os.getppid = lambda: next(answers)
        self.addCleanup(setattr, ptt_watch.os, "getppid", real)
        p.steps = [lambda: p.add(61, *REC)]
        self.run_watch(p, None)   # without `rounds` it would not end
        self.assertEqual(p.played, [])

    def test_a_second_recording_beeps_again(self):
        p = FakeProc(self)
        p.steps = [lambda: p.add(50, *REC), lambda: None, lambda: p.remove(50), lambda: None,
                   lambda: p.add(51, *REC), lambda: None, lambda: p.remove(51)]
        self.run_watch(p, 6)
        self.assertEqual(p.played, ["high", "low", "high", "low"])

    def test_a_process_that_turns_into_the_recorder_later_is_found(self):
        p = FakeProc(self)
        p.steps = ([lambda: p.add(70, "bash")] + [lambda: None] * (ptt_watch.LOOKS - 2) + [lambda: p.add(70, *REC)]
                   + [lambda: None] * 3 + [lambda: p.remove(70)])
        self.run_watch(p, ptt_watch.LOOKS + 5)
        self.assertEqual(p.played, ["high", "low"])

    def test_a_pid_that_came_again_during_a_recording_is_found(self):
        p = FakeProc(self)
        p.add(81, "bash")

        def next_recorder():
            p.remove(80)
            p.add(81, *REC)

        p.steps = ([lambda: None] * ptt_watch.LOOKS + [lambda: p.add(80, *REC), lambda: None, lambda: None, next_recorder]
                   + [lambda: None] * 5 + [lambda: p.remove(81)])
        self.run_watch(p, ptt_watch.LOOKS + 8)
        self.assertEqual(p.played, ["high", "low", "high", "low"])


class MarkFile(unittest.TestCase):
    def test_the_file_holds_the_pid_readable_by_the_daemon_and_goes_again(self):
        d = tempfile.mkdtemp()
        self.addCleanup(shutil.rmtree, d, True)
        m = ptt_watch.Mark(d)
        self.addCleanup(os.umask, os.umask(0o007))
        m.set(1234)
        path = os.path.join(d, "recording")
        with open(path) as fh:
            self.assertEqual(fh.read().strip(), "1234")
        self.assertEqual(os.stat(path).st_mode & 0o777, 0o644)
        os.utime(path, (1, 1))
        m.touch()
        self.assertGreater(os.stat(path).st_mtime, 1000)
        m.clear()
        self.assertFalse(os.path.exists(path))
        m.clear()   # again: no error

    def test_a_link_is_not_followed_and_a_missing_folder_is_no_error(self):
        d = tempfile.mkdtemp()
        self.addCleanup(shutil.rmtree, d, True)
        target = os.path.join(d, "target")
        with open(target, "w") as fh:
            fh.write("keep")
        os.symlink(target, os.path.join(d, "recording"))
        ptt_watch.Mark(d).set(5)
        with open(target) as fh:
            self.assertEqual(fh.read(), "keep")
        ptt_watch.Mark(os.path.join(d, "nothing")).set(5)


class Tone(unittest.TestCase):
    def test_the_tone_goes_to_the_input_and_a_missing_input_is_no_error(self):
        server = socket.socket()
        server.bind(("127.0.0.1", 0))
        server.listen(1)
        got = []

        def read():
            conn, _ = server.accept()
            with conn:
                while True:
                    chunk = conn.recv(4096)
                    if not chunk:
                        break
                    got.append(chunk)

        t = threading.Thread(target=read)
        t.start()
        real_sleep = ptt_watch.time.sleep
        ptt_watch.time.sleep = lambda s: None
        self.addCleanup(setattr, ptt_watch.time, "sleep", real_sleep)
        ptt_watch.tone(ptt_watch.HIGH, "127.0.0.1", server.getsockname()[1])
        t.join(5)
        server.close()
        self.assertEqual(b"".join(got), ptt_watch.HIGH)
        ptt_watch.tone(ptt_watch.HIGH, "127.0.0.1", 1)   # nothing listens: no exception

    def test_the_tones_are_the_ones_of_ptt(self):
        self.assertEqual(len(ptt_watch.HIGH), 20 * 96)   # 96 periods of 10 samples at 8 kHz: 0.12 s
        self.assertEqual(len(ptt_watch.LOW), 40 * 80)    # 80 periods of 20 samples: 0.2 s


if __name__ == "__main__":
    unittest.main()
