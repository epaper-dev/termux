"""The programs of the guest that use the sound of the agent's app (RB_SOUND): rootbridge-speak-play, the tones of rootbridge-ptt-watch and rec.
Without Android: a socket of the test stands for the app (agents-apk, Sound.java), a script for SoX."""
import importlib.machinery
import importlib.util
import os
import shutil
import socket
import subprocess
import sys
import tempfile
import threading
import unittest

GUEST = os.path.join(os.path.dirname(os.path.dirname(os.path.abspath(__file__))), "guest")
SOX = """#!/bin/sh
echo "$@"
cat
"""
# what Claude Code asks for (/voice)
VOICE = ["-q", "--buffer", "1024", "-t", "raw", "-r", "16000", "-e", "signed", "-b", "16", "-c", "1", "-"]


class AppSound(unittest.TestCase):
    def setUp(self):
        # as in the app (Guest.java): a folder whose files open by their path, but it does not name them
        folder = tempfile.TemporaryDirectory()
        self.addCleanup(folder.cleanup)
        self.lib = os.path.join(folder.name, "lib")
        shutil.copytree(os.path.join(GUEST, "lib"), self.lib)
        os.chmod(self.lib, 0o311)
        self.addCleanup(os.chmod, self.lib, 0o755)
        self.sound = os.urandom(32).hex()
        self.server = socket.socket(socket.AF_UNIX)
        self.server.bind("\0rootbridge.sound." + self.sound[:32])
        self.server.listen(1)
        self.server.settimeout(20)
        self.addCleanup(self.server.close)
        self.got = b""

    def app(self, sound=b""):
        """Answers one connection: proves itself, reads the line, sends the sound, reads the rest."""
        def answer():
            link, _ = self.server.accept()
            with link:
                link.sendall(self.sound[32:].encode())
                while not self.got.endswith(b"\n"):
                    byte = link.recv(1)
                    if not byte:
                        return
                    self.got += byte
                link.sendall(sound)
                link.shutdown(socket.SHUT_WR)
                while data := link.recv(4096):
                    self.got += data
        thread = threading.Thread(target=answer, daemon=True)
        thread.start()
        return thread

    def run_guest(self, program, *args, data=b"", **env):
        return subprocess.run([sys.executable, "-I", os.path.join(GUEST, program), *args], input=data, capture_output=True, timeout=30,
                              env=dict(os.environ, ROOTBRIDGE_LIB_DIR=self.lib, **env))

    def test_reading_aloud(self):
        app = self.app()
        r = self.run_guest("bin/rootbridge-speak-play", "-q", "-t", "raw", "-r", "16000", "-", data=b"ab" * 800, RB_SOUND=self.sound)
        app.join(5)
        self.assertEqual((r.returncode, r.stderr, self.got), (0, b"", b"play 16000\n" + b"ab" * 800))

    def test_reading_aloud_without_the_app(self):
        r = self.run_guest("bin/rootbridge-speak-play", "-r", "16000", data=b"ab", RB_SOUND=os.urandom(32).hex())
        self.assertEqual(r.returncode, 1)
        self.assertIn(b"no sound input", r.stderr)

    def test_a_program_that_took_the_name_hears_nothing(self):
        app = self.app()
        r = self.run_guest("bin/rootbridge-speak-play", "-r", "16000", data=b"secret", RB_SOUND=self.sound[:32] + "0" * 32)
        self.server.close()
        app.join(5)
        self.assertEqual((r.returncode, self.got), (1, b""))
        self.assertIn(b"not the app", r.stderr)

    def test_the_tones_of_push_to_talk(self):
        path = os.path.join(GUEST, "bin/rootbridge-ptt-watch")
        spec = importlib.util.spec_from_loader("ptt_watch_app", importlib.machinery.SourceFileLoader("ptt_watch_app", path))
        watch = importlib.util.module_from_spec(spec)
        spec.loader.exec_module(watch)
        watch.SOUND = self.sound
        os.environ.update(RB_SOUND=self.sound, ROOTBRIDGE_LIB_DIR=self.lib)
        self.addCleanup(os.environ.pop, "RB_SOUND")
        self.addCleanup(os.environ.pop, "ROOTBRIDGE_LIB_DIR")
        app = self.app()
        watch.tone(watch.HIGH)
        app.join(5)
        self.assertEqual(self.got, b"play 8000\n" + watch.HIGH)

    def rec(self, *args, **env):
        with tempfile.TemporaryDirectory() as folder:
            with open(os.path.join(folder, "sox"), "w") as fh:
                fh.write(SOX)
            os.chmod(fh.name, 0o755)
            return self.run_guest(os.path.join(self.lib, "rec"), *args, PATH=folder + ":" + os.environ["PATH"], **env)

    def test_dictation(self):
        app = self.app(b"heard")
        r = self.rec(*VOICE, "silence", "1", "0.1", "3%", RB_SOUND=self.sound)
        app.join(5)
        self.assertEqual(self.got, b"record 16000\n")
        self.assertEqual(r.stdout.decode(), "-t raw -r 16000 -e signed -b 16 -c 1 - %s silence 1 0.1 3%%\nheard" % " ".join(VOICE))

    def test_the_own_voice_does_not_go_through_pulseaudio(self):
        app = self.app(b"heard")
        r = self.rec("-q", "-t", "pulseaudio", "default", "-r", "24000", "-c", "1", "-b", "16", "x.wav", "trim", "0", "5", RB_SOUND=self.sound)
        app.join(5)
        self.assertEqual(self.got, b"record 24000\n")
        self.assertEqual(r.stdout.decode(), "-t raw -r 24000 -e signed -b 16 -c 1 - -q -r 24000 -c 1 -b 16 x.wav trim 0 5\nheard")

    def test_recording_the_own_voice_uses_this_rec(self):
        spec = "import runpy,sys; print(runpy.run_path(sys.argv[1])['REC'])"
        r = subprocess.run([sys.executable, "-I", "-c", spec, os.path.join(GUEST, "claude/speak.py")], capture_output=True, text=True,
                           env=dict(os.environ, RB_SOUND_MIC="on"))
        self.assertEqual(r.stdout.strip(), os.path.join(GUEST, "claude/rec"), r.stderr)    # installed they lie in one folder

    def test_dictation_without_the_app(self):
        r = self.rec(*VOICE, RB_SOUND=os.urandom(32).hex())
        self.assertEqual((r.returncode, r.stdout), (1, b""))
        self.assertIn(b"no microphone", r.stderr)


if __name__ == "__main__":
    unittest.main()
