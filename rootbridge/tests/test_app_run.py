"""A session through the app of an agent: rootbridge-app-run.py in Termux and agents-apk/guest/session.py in the guest. Without Android: a stub
of am stands for the app, it connects and starts session.py as the app does (agents-apk/src)."""
import fcntl
import json
import os
import pty
import runpy
import select
import shutil
import signal
import socket
import struct
import subprocess
import sys
import tempfile
import termios
import time
import unittest

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
PROGRAM = os.path.join(ROOT, "termux/lib/rootbridge-app-run.py")
SESSION = os.path.join(ROOT, "agents-apk/guest/session.py")
PACKAGE = "dev.epaper.rootbridge.agent.claude"
SECRET = "5" * 64

# am: notes its arguments, then a process of its own does what the app does
AM = """#!%(python)s
import os, socket, struct, subprocess, sys
with open(%(log)r, "a") as fh:
    fh.write(" ".join(sys.argv[1:]) + "\\n")
if os.fork():
    os._exit(0)
null = os.open(os.devnull, os.O_RDWR)
for fd in (1, 2):
    os.dup2(null, fd)
extra = {sys.argv[i + 1]: sys.argv[i + 2] for i, a in enumerate(sys.argv) if a in ("--ei", "--es")}
address = ("127.0.0.1", int(extra["port"]))
with socket.create_connection(address) as stranger:
    stranger.sendall(b"x" * 64 + b"\\n")
if extra.get("action") == "run":
    subprocess.run([sys.executable, "-I", %(session)r], input=b"%%s %%s\\n" %% (extra["port"].encode(), extra["token"].encode()))
    sys.exit()
link = socket.create_connection(address)
link.sendall(extra["token"].encode() + b"\\n")

def end(status, kind, data):
    link.sendall(struct.pack(">cI", kind, len(data)) + data + struct.pack(">cIB", b"q", 1, status))
    link.shutdown(socket.SHUT_WR)
    while link.recv(65536):
        pass
    sys.exit()

def frame():
    head = link.recv(5, socket.MSG_WAITALL)
    if not head:
        end(125, b"x", b"cut off\\n")
    kind, length = struct.unpack(">cI", head)
    return kind, link.recv(length, socket.MSG_WAITALL) if length else b""

if sys.argv[1] == "start":
    end(0, b"o", b"%(secret)s\\n")
assert extra["secret"] == "%(secret)s"
if extra["action"] == "info":
    end(0, b"o", b'{"guest":true}\\n')
count = 0
while True:
    kind, data = frame()
    count += len(data)
    if kind == b"e":
        end(0, b"o", b"%%d" %% count)
    if count > 10000000:
        end(125, b"x", b"no space\\n")
"""


class AppRun(unittest.TestCase):
    def setUp(self):
        self.dir = tempfile.mkdtemp()
        self.addCleanup(shutil.rmtree, self.dir)
        self.log = os.path.join(self.dir, "log")
        self.am(AM % {"python": sys.executable, "log": self.log, "secret": SECRET, "session": SESSION})
        self.secret = os.path.join(self.dir, "apps", "claude")
        os.mkdir(os.path.dirname(self.secret))
        with open(self.secret, "w") as fh:
            fh.write(SECRET + "\n")

    def am(self, text):
        self.stub = os.path.join(self.dir, "am")
        with open(self.stub, "w") as fh:
            fh.write(text)
        os.chmod(self.stub, 0o755)

    def command(self, action, *rest):
        return [sys.executable, "-I", PROGRAM, action, PACKAGE, self.secret, *rest]

    def env(self):
        return dict(os.environ, RB_AM_CMD=self.stub)

    def ask(self, action, *rest, data=b""):
        return subprocess.run(self.command(action, *rest), input=data, capture_output=True, env=self.env(), timeout=60)

    def run_in_guest(self, *command, data=b"", env=()):
        return self.ask("run", "PATH=" + os.environ["PATH"], *env, "--", *command, data=data)

    def test_pairing(self):
        os.unlink(self.secret)
        r = self.ask("pair")
        self.assertEqual(r.returncode, 0, r.stderr)
        self.assertRegex(r.stdout.decode(), r"Nummer \d{4}\.\nGekoppelt\.")
        with open(self.secret) as fh:
            self.assertEqual(fh.read(), SECRET + "\n")
        self.assertEqual(os.stat(self.secret).st_mode & 0o777, 0o600)
        with open(self.log) as fh:
            self.assertRegex(fh.read(), "^start -n %s/dev.epaper.rootbridge.agent.MainActivity -a dev.epaper.rootbridge.agent.PAIR " % PACKAGE)

    def test_the_state_of_the_app(self):
        r = self.ask("info")
        self.assertEqual((json.loads(r.stdout), r.returncode), ({"guest": True}, 0))
        with open(self.log) as fh:
            self.assertRegex(fh.read(), "^startservice -n %s/dev.epaper.rootbridge.agent.SessionService " % PACKAGE)

    def test_without_a_pairing(self):
        os.unlink(self.secret)
        self.assertIn("noch nicht mit Termux gekoppelt", self.ask("info").stderr.decode())

    def test_without_the_app(self):
        self.am("#!/bin/sh\necho 'Error: Not found; no service started.'\n")
        r = self.ask("info")
        self.assertIn("Ist sie installiert?", r.stderr.decode())
        self.assertEqual(r.returncode, 1)

    def test_output_errors_and_status(self):
        r = self.run_in_guest("sh", "-c", 'cat; echo "$WHO" >&2; exit 7', data=b"in\0put", env=["WHO=a = b"])
        self.assertEqual((r.stdout, r.stderr, r.returncode), (b"in\0put", b"a = b\n", 7))
        self.assertEqual(self.run_in_guest("sh", "-c", "kill -9 $$").returncode, 137)
        r = self.run_in_guest("no-such-program")
        self.assertEqual((r.stderr, r.returncode), (b"no-such-program: No such file or directory\n", 127))

    def test_large_input_and_output(self):
        data = os.urandom(1 << 20) * 8
        self.assertEqual(self.run_in_guest("cat", data=data).stdout, data)
        self.assertEqual(self.run_in_guest("true", data=data).returncode, 0)   # a program that does not read its input

    def test_a_program_left_in_the_background_does_not_hold_the_session(self):
        start = time.monotonic()
        r = self.run_in_guest("sh", "-c", "sleep 30 & echo done")
        self.assertEqual((r.stdout, r.returncode), (b"done\n", 0))
        self.assertEqual(self.run_in_guest("sh", "-c", "timeout 30 yes & sleep 1; exit 3").returncode, 3)   # it writes on
        self.assertLess(time.monotonic() - start, 20)

    def test_a_new_guest(self):
        def unpack(script):
            r = self.ask("unpack", "guest", "--", "sh", "-c", script)
            return r.stdout, r.stderr, r.returncode

        self.assertEqual(unpack("head -c 3000000 /dev/zero"), (b"3000000", b"", 0))
        self.assertEqual(unpack("head -c 30000000 /dev/zero 2>&-"), (b"", b"no space\n", 125))   # the app gives up, its message still arrives
        self.assertEqual(unpack("head -c 3000 /dev/zero; exit 2"), (b"", b"cut off\n", 125))      # the app must not take that for the whole

    def test_the_session_ends_with_termux(self):
        mark = os.path.join(self.dir, "mark")   # the program does not read its input, more than fits on the way
        client = subprocess.Popen(self.command("run", "PATH=" + os.environ["PATH"], "--", "sh", "-c",
                                               "trap 'echo ended > %s; exit' HUP; echo ready; while :; do sleep 0.1; done" % mark),
                                  stdin=subprocess.PIPE, stdout=subprocess.PIPE, env=self.env())
        self.assertEqual(client.stdout.readline(), b"ready\n")
        os.set_blocking(client.stdin.fileno(), False)
        waiting = time.monotonic() + 2
        while time.monotonic() < waiting:
            if select.select([], [client.stdin], [], 0.1)[1]:
                os.write(client.stdin.fileno(), b"x" * 65536)
        client.kill()
        client.wait()
        client.stdin.close()
        client.stdout.close()
        self.wait_for(lambda: os.path.exists(mark))

    def test_a_window(self):
        self.window()
        self.assertIn(b"to-errors", self.shown)

    def test_a_window_that_is_ended_from_outside(self):
        """The terminal has its settings back (echo)."""
        self.assertEqual(self.window(end=signal.SIGTERM), 143)

    def test_a_window_with_the_errors_in_a_file(self):
        errors = os.path.join(self.dir, "errors")
        self.window(errors)
        self.assertNotIn(b"to-errors", self.shown)
        with open(errors) as fh:
            self.assertIn("to-errors\n", fh.read())

    def window(self, errors=None, end=None):
        """A shell in a window: its size, also when it changes, its exit status."""
        pid, terminal = pty.fork()
        if pid == 0:
            fcntl.ioctl(0, termios.TIOCSWINSZ, struct.pack("HHHH", 30, 100, 0, 0))
            os.environ["RB_AM_CMD"] = self.stub
            if errors:
                os.dup2(os.open(errors, os.O_WRONLY | os.O_CREAT), 2)
            command = self.command("run", "PATH=" + os.environ["PATH"], "TERM=xterm", "--", "sh", "-c", "echo window; exec sh")
            os.execv(command[0], command)
        self.addCleanup(os.close, terminal)
        self.shown = b""

        def shows(text):
            if select.select([terminal], [], [], 0.1)[0]:
                try:
                    self.shown += os.read(terminal, 65536)
                except OSError:
                    pass
            return text in self.shown

        self.wait_for(lambda: shows(b"window"))
        if end:
            self.assertFalse(termios.tcgetattr(terminal)[3] & termios.ECHO)
            os.kill(pid, end)
            status = os.waitstatus_to_exitcode(os.waitpid(pid, 0)[1])
            self.assertTrue(termios.tcgetattr(terminal)[3] & termios.ECHO)
            return status
        os.write(terminal, b"stty size; echo to-er''rors >&2; echo ready-$((40 + 2))\r")
        self.wait_for(lambda: shows(b"ready-42"))
        self.assertIn(b"30 100", self.shown)
        fcntl.ioctl(terminal, termios.TIOCSWINSZ, struct.pack("HHHH", 20, 60, 0, 0))
        time.sleep(1)
        os.write(terminal, b"stty size; exit 5\r")
        self.wait_for(lambda: shows(b"20 60"))
        self.assertEqual(os.waitstatus_to_exitcode(os.waitpid(pid, 0)[1]), 5)

    def test_a_stranger_cannot_hold_up_the_wait(self):
        program = runpy.run_path(PROGRAM)
        with socket.create_server(("127.0.0.1", 0)) as server:
            with socket.create_connection(server.getsockname()) as silent, socket.create_connection(server.getsockname()):
                silent.sendall(b"x")
                start = time.monotonic()
                self.assertRaises(TimeoutError, program["accept"], server, "f" * 64, 1)
                self.assertLess(time.monotonic() - start, 5)

    def wait_for(self, condition):
        end = time.monotonic() + 30
        while not condition():
            self.assertLess(time.monotonic(), end, "nothing happened in 30 seconds")
            time.sleep(0.05)


if __name__ == "__main__":
    unittest.main()
