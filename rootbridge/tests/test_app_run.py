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
EXCHANGE = os.path.join(ROOT, "termux/lib/rootbridge_exchange.py")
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
extra = {sys.argv[i + 1]: sys.argv[i + 2] for i, a in enumerate(sys.argv) if a in ("--ei", "--es", "--ez")}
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
if extra["action"] == "sound":
    answer = b'{"microphone":%%s}' %% extra["microphone"].encode()
    link.sendall(struct.pack(">cI", b"o", len(answer)) + answer)
    link.recv(1)
    with open(%(log)r, "a") as fh:
        fh.write("sound ended\\n")
    sys.exit()
if extra["action"] == "info":
    end(0, b"o", b'{"guest":true}\\n')
if extra["action"] == "remove":
    end(0, b"o", b"")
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
        for program in (SESSION, EXCHANGE):    # side by side, as in the guest
            shutil.copy(program, self.dir)
        self.am(AM % {"python": sys.executable, "log": self.log, "secret": SECRET, "session": os.path.join(self.dir, "session.py")})
        self.termux, self.guest = os.path.join(self.dir, "termux"), os.path.join(self.dir, "guest")   # the exchange folders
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
        return dict(os.environ, HOME=self.dir, RB_AM_CMD=self.stub, RB_EXCHANGE=self.termux, RB_GUEST_EXCHANGE=self.guest)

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

    def session(self):
        session = subprocess.Popen(["sleep", "60"])
        self.addCleanup(session.wait)
        self.addCleanup(session.kill)
        return session

    def sound(self, microphone, pid):
        return subprocess.run([sys.executable, "-I", PROGRAM, "sound", PACKAGE, self.secret, microphone, str(pid)], capture_output=True, env=self.env(), timeout=20)

    def test_the_sound_follows_the_switch_of_termux(self):
        def switch(state):    # app_sound_set in rootbridge
            with open(state_file, "w") as fh:
                fh.write(state + "\n")

        def log():
            with open(self.log) as fh:
                return [line for line in fh.read().splitlines() if "startservice" in line or line == "sound ended"]

        state_file = os.path.join(self.dir, ".cache", "rootbridge-sound")
        session = self.session()
        token = self.sound("on", session.pid).stdout.split()[0].decode()
        switch("off")
        subprocess.run(["flock", "-w", "15", state_file + ".lock", "true"], check=True)
        self.assertEqual(log()[1:], ["sound ended"], "voice stop returned before the recording was over")
        self.assertEqual(self.sound("on", session.pid).returncode, 3)
        switch("play")
        self.wait_for(lambda: len(log()) == 3)
        self.assertRegex(log()[2], "--ez microphone false .*--es token " + token)
        switch("on")
        self.wait_for(lambda: len(log()) == 5)
        self.assertRegex(log()[4], "--ez microphone true ")

    def test_the_sound_stays_as_long_as_the_session(self):
        def log():
            with open(self.log) as fh:
                return fh.read()

        session = self.session()
        for microphone in ("on", "off"):
            r = self.sound(microphone, session.pid)
            self.assertRegex(r.stdout.decode(), r"^[0-9a-f]{64} %s\n$" % microphone, r.stderr)
        time.sleep(3)
        self.assertNotIn("sound ended", log())
        session.kill()
        session.wait()
        self.wait_for(lambda: log().count("sound ended") == 2)

    def test_an_app_without_sound(self):
        self.am("#!/bin/sh\necho 'Error: Not found; no service started.'\n")
        r = self.sound("on", os.getpid())
        self.assertEqual((r.returncode, r.stdout), (1, b""))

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

    def test_a_guest_goes(self):
        self.assertEqual(self.ask("remove").returncode, 0)
        with open(self.log) as fh:
            self.assertIn(" --es action remove ", fh.read())

    def write(self, folder, name, text):
        with open(os.path.join(folder, name), "w") as fh:
            fh.write(text)

    def read(self, folder, name):
        try:
            with open(os.path.join(folder, name)) as fh:
                return fh.read()
        except FileNotFoundError:
            return None

    def test_the_configuration_comes_with_each_start(self):
        sent, conf = os.path.join(self.dir, "sent.conf"), os.path.join(self.dir, "guest.conf")
        text = 'WORKDIR=/root/work\nCLAUDE_ARGS="--name ü"\n'.encode()
        with open(sent, "wb") as fh:
            fh.write(text)
        env = dict(self.env(), RB_GUEST_CONF=sent, RB_APP_VARIANTS="settings-codex-review,language-de", ROOTBRIDGE_CONF=conf)
        # the agent may leave anything there: a link, a folder, a file
        for leave in (lambda: os.symlink(sent + ".other", conf), lambda: (os.unlink(conf), os.mkdir(conf)), lambda: None):
            leave()
            r = subprocess.run(self.command("run", "PATH=" + os.environ["PATH"], "--", "cat", conf), stdin=subprocess.DEVNULL, capture_output=True,
                               env=env, timeout=60)
            self.assertEqual((r.returncode, r.stdout), (0, text), r.stderr)
        self.assertFalse(os.path.exists(sent + ".other"))
        with open(self.log) as fh:
            self.assertIn("--es variants settings-codex-review,language-de", fh.read())
        self.run_in_guest("true")
        with open(self.log) as fh:
            self.assertIn("--es variants settings-codex-review", fh.read())

    def test_the_exchange_folders_are_the_same(self):
        for folder in (self.termux, self.guest):
            os.mkdir(folder)
        self.write(self.termux, "speak-first", "")
        self.write(self.guest, "speak-off", "")           # from an earlier session: Termux has switched it back since
        self.write(self.guest, "open-1_1.url", "early")   # a request that waits stays
        self.write(self.guest, "open-0_0.url", "old")     # for this one nobody waits any more
        os.utime(os.path.join(self.guest, "open-0_0.url"), (1, 1))
        sessions = [subprocess.Popen(self.command("run", "PATH=" + os.environ["PATH"], "--", "cat"), stdin=subprocess.PIPE,
                                     stdout=subprocess.DEVNULL, env=self.env()) for _ in range(2)]
        try:
            self.wait_for(lambda: self.read(self.termux, "open-1_1.url") == "early" and self.read(self.guest, "speak-first") == "")
            self.assertIsNone(self.read(self.guest, "speak-off"))
            self.write(self.guest, "open-2_2.url", "https://example.org")
            self.wait_for(lambda: self.read(self.termux, "open-2_2.url") == "https://example.org")
            self.wait_for(lambda: self.read(self.guest, "open-2_2.url") is None)    # Termux has it: no later session hands it in again
            os.unlink(os.path.join(self.termux, "open-2_2.url"))     # the daemon takes it and answers
            self.write(self.termux, "open-res-2_2", "0\n")
            self.wait_for(lambda: self.read(self.guest, "open-res-2_2") == "0\n")
            self.assertEqual(*(os.stat(os.path.join(folder, "open-res-2_2")).st_mtime_ns for folder in (self.termux, self.guest)))
            os.unlink(os.path.join(self.guest, "open-res-2_2"))
            self.wait_for(lambda: self.read(self.termux, "open-res-2_2") is None)
            time.sleep(1.5)     # the second session waits: nothing comes back
            self.assertIsNone(self.read(self.termux, "open-2_2.url"))
            self.assertIsNone(self.read(self.termux, "open-0_0.url"))
            self.write(self.guest, "open-3_3.url", "https://example.org")     # it leaves the guest only when it is here
            self.wait_for(lambda: self.read(self.guest, "open-3_3.url") is None)
            self.assertEqual(self.read(self.termux, "open-3_3.url"), "https://example.org")
            for session in sessions:    # whichever has the folders: the other one goes on
                session.stdin.close()
                session.wait()
                sessions = sessions[1:]
                if sessions:
                    self.write(self.termux, "later", "on")
                    self.wait_for(lambda: self.read(self.guest, "later") == "on")
        finally:
            for session in sessions:
                session.kill()
                session.wait()

    def test_a_short_command_sees_and_leaves_the_exchange(self):
        os.mkdir(self.termux)
        self.write(self.termux, "speak-off", "")
        r = self.run_in_guest("sh", "-c", 'cd "$0" && ls && rm speak-off && echo x > prompt-clear', self.guest)
        self.assertEqual((r.stdout, r.stderr, r.returncode), (b"speak-off\n", b"", 0))
        self.assertEqual(sorted(os.listdir(self.termux)), ["prompt-clear"])

    def test_the_exchange_takes_only_small_plain_files(self):
        mirror = runpy.run_path(EXCHANGE)["Mirror"](self.termux, in_guest=False)
        head = lambda name, changed=5: struct.pack(">qB", changed, len(name)) + name
        secret = os.path.join(self.dir, "secret")
        self.write(self.dir, "secret", "x")
        os.symlink(secret, os.path.join(self.termux, "link"))
        os.mkdir(os.path.join(self.termux, "folder"))
        os.mkfifo(os.path.join(self.termux, "pipe"))
        self.write(self.termux, "big", "x" * 70000)
        os.utime(os.path.join(self.termux, "big"), (1, 1))
        self.assertEqual(mirror.look(0), [])
        for frame in (b"", b"short", head(b"../up") + b"x", head(b"..") + b"x", head(b"a/b") + b"x", head(b"~part") + b"x", head(b"a\nb") + b"x",
                      head(b"large") + b"x" * 70000, head(b"folder") + b"x", head(b"../secret", -1), head(b"link", -1), head(b"big", -7)[:12]):
            mirror.put(frame)
        self.assertEqual(sorted(os.listdir(self.termux)), ["big", "folder", "link", "pipe"])
        mirror.put(head(b"link") + b"new")     # in the place of the link, not through it
        self.assertEqual((self.read(self.termux, "link"), self.read(self.dir, "secret")), ("new", "x"))
        for number in range(400):
            mirror.put(head(b"n%d" % number) + b"x")
        self.assertLessEqual(len(os.listdir(self.termux)), 303)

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
