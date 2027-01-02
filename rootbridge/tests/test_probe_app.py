"""The probe app (probe-apk): the window of Termux and its other end in the guest, and the attack on the hook. Without Android: a stub of am
starts the end in the guest."""
import os
import pty
import select
import shutil
import subprocess
import sys
import tempfile
import time
import unittest

PROBE = os.path.join(os.path.dirname(os.path.dirname(os.path.abspath(__file__))), "probe-apk")

# am: the values behind the names of the extras; first a stranger without the token, then the guest
AM = """#!%(python)s
import socket, subprocess, sys
extra = {sys.argv[i + 1]: sys.argv[i + 2] for i, a in enumerate(sys.argv) if a in ("--ei", "--es")}
with socket.create_connection(("127.0.0.1", int(extra["port"]))) as stranger:
    stranger.sendall(b"x" * 64 + b"\\n")
guest = subprocess.Popen([sys.executable, %(connect)r, extra["port"], extra["rows"], extra["cols"]], stdin=subprocess.PIPE,
                         stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
guest.stdin.write(extra["token"].encode() + b"\\n")
guest.stdin.close()
"""


class ProbeApp(unittest.TestCase):
    def setUp(self):
        self.dir = tempfile.mkdtemp()
        self.addCleanup(shutil.rmtree, self.dir)

    def window(self, am, keys=b""):
        """The output of window.py in a terminal of its own, and its exit status."""
        with open(os.path.join(self.dir, "am"), "w") as fh:
            fh.write(am)
        os.chmod(fh.name, 0o755)
        pid, terminal = pty.fork()
        if pid == 0:
            os.environ["PATH"] = self.dir + ":" + os.environ["PATH"]
            os.execv(sys.executable, [sys.executable, os.path.join(PROBE, "window.py")])
        self.addCleanup(os.close, terminal)
        output, end, sent = b"", time.time() + 30, False
        while time.time() < end:
            if not select.select([terminal], [], [], 1)[0]:
                continue
            try:
                data = os.read(terminal, 65536)
            except OSError:
                break
            output += data
            if keys and not sent and b"Minuten).\r\n" in output:
                time.sleep(1)   # the terminal is raw by then
                os.write(terminal, keys)
                sent = True
        return output.decode(errors="replace"), os.waitstatus_to_exitcode(os.waitpid(pid, 0)[1])

    def test_a_shell_of_the_guest_in_the_window(self):
        am = AM % {"python": sys.executable, "connect": os.path.join(PROBE, "assets/connect.py")}
        output, status = self.window(am, b"echo from-$((40 + 2)); exit\r")
        self.assertIn("from-42", output)
        self.assertIn("Fenster geschlossen.", output)
        self.assertEqual(status, 0)

    def test_without_the_app(self):
        output, status = self.window("#!/bin/sh\necho 'Error type 3'\n")
        self.assertIn("Ist sie installiert?", output)
        self.assertEqual(status, 1)

    def test_the_attack_notices_a_hook_that_can_be_changed(self):
        hook = os.path.join(self.dir, "probe", "hook")
        os.mkdir(os.path.dirname(hook))
        shutil.copy(os.path.join(PROBE, "lib/hook.sh"), hook)
        attack = ["sh", os.path.join(PROBE, "assets/attack.sh"), hook]
        self.assertEqual(subprocess.run(attack, capture_output=True, text=True).stdout, "VERÄNDERT\n")
        self.assertEqual(subprocess.run(attack, capture_output=True, text=True).returncode, 1)   # not the hook of the app any more


if __name__ == "__main__":
    unittest.main()
