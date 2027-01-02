"""Tests for guest/claude/speak.py, reading Claude's answers aloud (run: python3 -I -m unittest).

Piper (speak.py --piper-worker with Piper's Python) and play are stubs (RB_SPEAK_PIPER_PYTHON / RB_SPEAK_PLAY), the bridge directory is a temp dir (RB_SPEAK_DIR).
"""
import fcntl
import importlib.util
import json
import os
import pty
import shutil
import subprocess
import sys
import tempfile
import threading
import time
import unittest

HERE = os.path.dirname(os.path.abspath(__file__))
SPEAK = os.path.join(HERE, "..", "guest", "claude", "speak.py")

spec = importlib.util.spec_from_file_location("speak", SPEAK)
speak = importlib.util.module_from_spec(spec)
spec.loader.exec_module(speak)


class TestSpeakable(unittest.TestCase):
    def test_markdown_marks_go(self):
        self.assertEqual(speak.speakable("## Ergebnis\n\nDas ist **wichtig** und *betont*, siehe `rootbridge-speak`."),
                         "Ergebnis\nDas ist wichtig und betont, siehe rootbridge-speak.")

    def test_code_blocks_tables_and_rules_go(self):
        text = "Vorher\n```bash\necho geheim\n```\n| a | b |\n|---|---|\n| 1 | 2 |\n---\n~~~\nauch weg\n~~~\nNachher"
        self.assertEqual(speak.speakable(text), "Vorher\nNachher")

    def test_links_keep_their_text_urls_go(self):
        self.assertEqual(speak.speakable("Siehe [die Doku](https://example.com/x) und https://a.b/c?d=1 hier ![bild](x.png)"),
                         "Siehe die Doku und hier")

    def test_list_quote_and_task_marks_go(self):
        self.assertEqual(speak.speakable("- eins\n* zwei\n- [x] erledigt\n> Zitat\n1. nummeriert"),
                         "eins\nzwei\nerledigt\nZitat\n1. nummeriert")

    def test_identifiers_with_underscores_stay(self):
        self.assertEqual(speak.speakable("snake_case_name und file_path:12"), "snake_case_name und file_path:12")

    def test_nothing_left(self):
        self.assertEqual(speak.speakable("```\nnur Code\n```\n"), "")


class TestPlanText(unittest.TestCase):
    def test_inline_code_goes_a_plain_word_stays(self):
        self.assertEqual(speak.plan_text("Der Befehl `backup` ruft `rootbridge-backup.py --chats` auf, siehe [`lib.sh`](a/lib.sh)."),
                         "Der Befehl backup ruft auf, siehe.")

    def test_nothing_is_left_of_lists_of_code(self):
        self.assertEqual(speak.plan_text("Der Daemon (`scan_exchange`, `rb_put`) bleibt, `a_b`, `c_d`, wie er ist `x_y`."),
                         "Der Daemon bleibt, wie er ist.")
        self.assertEqual(speak.plan_text("- `lib/a.py`: Der Bau entsteht aus den Vorlagen."), "Der Bau entsteht aus den Vorlagen.")

    def test_a_line_that_is_mostly_code_goes(self):
        self.assertEqual(speak.plan_text("# Prüfen\n\n- `bash tests/test_a.sh` und `python3 -m unittest`\n- `x_y`\n- Dann der Merge."),
                         "Prüfen\nDann der Merge.")

    def test_code_that_goes_on_in_the_next_line(self):
        self.assertEqual(speak.plan_text("Dann führe ich `rootbridge backup\n--chats --work` aus und `x.sh` danach."),
                         "Dann führe ich aus und danach.")
        self.assertEqual(speak.plan_text("Ein ` allein\n- und `a_b` hier drin\n\nEnde ` hier."), "Ein allein\nund hier drin\nEnde hier.")

    def test_a_line_without_code_stays_as_it_is(self):
        text = "Erst dies, dann das:\nz. B. um 10:30 Uhr (vor dem Merge) ... weiter!"
        self.assertEqual(speak.plan_text(text), speak.speakable(text))
        self.assertEqual(speak.plan_text("Ein ` allein."), "Ein allein.")


class TestSummary(unittest.TestCase):
    def test_the_whole_first_paragraph(self):
        self.assertEqual(speak.summary("PR #47 ist gemergt. Tests grün.\nZweiter Absatz."), "PR #47 ist gemergt. Tests grün.")
        self.assertEqual(speak.summary("Eins. Zwei! Drei. Vier. Fünf. Sechs.\nMehr."), "Eins. Zwei! Drei. Vier. Fünf. Sechs.")

    def test_the_paragraph_of_the_last_question_further_down_is_added_whole(self):
        self.assertEqual(speak.summary("Fertig. Alles grün.\nDetails hier.\nSoll ich A? Oder pushen? Sag Bescheid."),
                         "Fertig. Alles grün. Soll ich A? Oder pushen? Sag Bescheid.")
        self.assertEqual(speak.summary("Fertig.\nIch habe es gebaut. Die Tests sind grün.\nSoll ich mergen?"),
                         "Fertig. Ich habe es gebaut. Die Tests sind grün. Soll ich mergen?")   # alone in its line: the line before too
        self.assertEqual(speak.summary("Fertig.\nSoll ich mergen?"), "Fertig. Soll ich mergen?")   # the line before is the first one
        self.assertEqual(speak.summary("Fertig.\nIch habe es gebaut. Soll ich es mergen?\nQuellen: keine."),
                         "Fertig. Ich habe es gebaut. Soll ich es mergen?")   # the paragraph of the question, not the one after it

    def test_a_question_in_the_first_paragraph_is_not_repeated(self):
        self.assertEqual(speak.summary("Soll ich mergen? Dann sag ja.\nDetails."), "Soll ich mergen? Dann sag ja.")

    def test_numbers_versions_and_abbreviations_do_not_end_a_sentence(self):
        self.assertEqual(speak.sentences("Am 20. November kam Version 2.1.2, z. B. mit Piper, bzw. ohne. Danach mehr."),
                         ["Am 20. November kam Version 2.1.2, z. B. mit Piper, bzw. ohne.", "Danach mehr."])
        self.assertEqual(speak.sentences("Das gilt z.B. hier. Rest"), ["Das gilt z.B. hier.", "Rest"])

    def test_without_an_end_the_first_line(self):
        self.assertEqual(speak.summary("Ergebnis\nDer Text."), "Ergebnis")
        self.assertEqual(speak.summary("So geht es:\nerstens"), "So geht es:")
        self.assertEqual(speak.summary(""), "")


class TestEnglish(unittest.TestCase):
    """English words of the list go to Piper as phonemes; the rest stays as it is."""

    def setUp(self):
        self.tmp = tempfile.TemporaryDirectory()
        self.old = speak.ENGLISH
        speak.ENGLISH = os.path.join(self.tmp.name, "english.txt")
        with open(speak.ENGLISH, "w", encoding="utf-8") as fh:
            fh.write("# comment\tx\nPull Request\t[[pˈʊl ɹᵻkwˈɛst]]\nCommit\t[[kəmˈɪt]]\nPre-Commit\t[[pɹˈiːkəmˈɪt]]\n"
                     "Prompt\t[[pɹˈɑːmpt]]\nmain\t[[mˈeɪn]]\ngemergt\tgemörtscht\n")

    def tearDown(self):
        speak.ENGLISH = self.old
        self.tmp.cleanup()

    def test_words_become_phonemes(self):
        self.assertEqual(speak.english("Der Pull Request ist auf main, der Merge-Commit auch."),
                         "Der [[pˈʊl ɹᵻkwˈɛst]] ist auf [[mˈeɪn]], der Merge-[[kəmˈɪt]] auch.")

    def test_german_spelling_of_english_verbs(self):
        self.assertEqual(speak.english("Der Pull Request ist gemergt."), "Der [[pˈʊl ɹᵻkwˈɛst]] ist gemörtscht.")

    def test_longest_word_first(self):
        self.assertEqual(speak.english("Der Pre-Commit prüft."), "Der [[pɹˈiːkəmˈɪt]] prüft.")

    def test_only_whole_words_with_their_case(self):
        text = "Er antwortet prompt, die Commits und Pull Requests, # comment, Commitment, Main."
        self.assertEqual(speak.english(text), text)

    def test_articulino_gets_english_words_in_tags(self):
        self.assertEqual(speak.english("Der Pull Request ist gemergt, der Commit auf main.", articulino=True),
                         "Der [en]Pull Request[/en] ist gemörtscht, der [en]Commit[/en] auf [en]main[/en].")

    def test_an_english_voice_reads_english_words_as_they_are(self):
        old, speak.LANGUAGE = speak.LANGUAGE, "en"
        try:
            self.assertEqual(speak.english("The Pull Request is merged."), "The Pull Request is merged.")
        finally:
            speak.LANGUAGE = old

    def test_no_list_no_change(self):
        speak.ENGLISH = os.path.join(self.tmp.name, "fehlt.txt")
        self.assertEqual(speak.english("Der Pull Request"), "Der Pull Request")

    def test_unreadable_list_is_logged_and_text_stays(self):
        with open(speak.ENGLISH, "wb") as fh:
            fh.write("gemergt\tgem\xf6rtscht\n".encode("cp1252"))
        log = os.path.join(self.tmp.name, "speak.log")
        old_log, speak.LOG = speak.LOG, log
        try:
            self.assertEqual(speak.english("Der Commit"), "Der Commit")
        finally:
            speak.LOG = old_log
        with open(log, encoding="utf-8") as fh:
            self.assertIn("Liste englischer Wörter", fh.read())

    def test_shipped_list_is_well_formed(self):
        speak.ENGLISH = self.old
        with open(self.old, encoding="utf-8") as fh:
            lines = [l.rstrip("\n") for l in fh if l.strip() and not l.startswith("#")]
        self.assertTrue(lines)
        for line in lines:
            word, tab, replacement = line.partition("\t")
            self.assertTrue(tab and word.strip() and replacement.strip(), line)
            if replacement.startswith("["):
                self.assertRegex(replacement, r"^\[\[[^\[\]]+\]\]$", line)
        self.assertEqual(speak.english("Der Pull Request ist gemergt"), "Der [[pˈʊl ɹᵻkwˈɛst]] ist gemörtscht")


STUB_ARTICULINO = r"""
import os


class Audio:   # stands in for a numpy array: the server only clips, scales, converts and takes the bytes
    def __init__(self, data):
        self.data = data

    def clip(self, low, high):
        return self

    def __mul__(self, factor):
        return self

    def astype(self, dtype):
        return self

    def tobytes(self):
        return self.data


class TTS:
    @classmethod
    def from_pretrained(cls, path, precision, threads):
        return cls()

    def set_voice(self, voice):
        with open(voice, encoding="utf-8") as fh:
            self.voice = fh.read().strip()

    def stream(self, text, seed, language="de"):
        for sentence in text.split(". "):
            yield Audio(("%s:%s%s|" % (self.voice, "" if language == "de" else language + "/", sentence)).encode())
"""


class TestServer(unittest.TestCase):
    """speak-server.py with a stub of articulino_onnx."""

    def setUp(self):
        self.tmp = tempfile.TemporaryDirectory()
        d = self.tmp.name
        os.makedirs(os.path.join(d, "lib", "articulino_onnx"))
        with open(os.path.join(d, "lib", "articulino_onnx", "__init__.py"), "w") as fh:
            fh.write(STUB_ARTICULINO)
        self.voice = os.path.join(d, "voice.wav")
        with open(self.voice, "w") as fh:
            fh.write("A")
        self.sock = os.path.join(d, "s.sock")
        self.lock = self.sock + ".lock"
        self.own = os.path.join(d, "own.wav")
        server = os.path.join(HERE, "..", "guest", "claude", "speak-server.py")
        with open(self.lock, "a") as lock:   # as speak.py starts it: with its start lock, which the server then holds
            fcntl.flock(lock, fcntl.LOCK_EX)
            self.proc = subprocess.Popen([sys.executable, "-I", "-c", "import runpy, sys; sys.path.insert(0, sys.argv[1]); "
                                          "sys.argv = sys.argv[2:]; runpy.run_path(sys.argv[0], run_name='__main__')",
                                          os.path.join(d, "lib"), server, self.sock, d, self.voice, str(lock.fileno())],
                                         env=dict(os.environ, RB_SPEAK_SERVER_IDLE="2", RB_SPEAK_OWN_VOICE=self.own), stderr=subprocess.PIPE,
                                         pass_fds=(lock.fileno(),))
        end = time.time() + 10
        while not os.path.exists(self.sock) and time.time() < end and self.proc.poll() is None:
            time.sleep(0.05)

    def tearDown(self):
        if self.proc.poll() is None:
            self.proc.kill()
        self.proc.wait()
        self.proc.stderr.close()
        self.tmp.cleanup()

    def say(self, text):
        import socket
        conn = socket.socket(socket.AF_UNIX)
        conn.connect(self.sock)
        conn.sendall(text.encode())
        conn.shutdown(socket.SHUT_WR)
        data = b""
        while True:
            chunk = conn.recv(4096)
            if not chunk:
                break
            data += chunk
        conn.close()
        return data.decode()

    def test_holds_the_start_lock_until_it_listens(self):
        self.assertTrue(os.path.exists(self.sock))
        with open(self.lock, "a") as lock:
            fcntl.flock(lock, fcntl.LOCK_EX | fcntl.LOCK_NB)   # raises when the server still held it

    def test_answers_sentence_by_sentence(self):
        self.assertEqual(self.say("Eins. Zwei"), "A:Eins|A:Zwei|")

    def test_takes_the_language_from_the_first_line(self):
        self.assertEqual(self.say("\x01en\nHello. There"), "A:en/Hello|A:en/There|")
        self.assertEqual(self.say("\x01xx\nHallo"), "A:Hallo|", "an unknown language: German")

    def test_a_new_recording_is_used_with_the_next_text(self):
        self.assertEqual(self.say("Eins"), "A:Eins|")
        with open(self.voice, "w") as fh:
            fh.write("B")
        os.utime(self.voice, (time.time() + 5, time.time() + 5))   # a new mtime also on a coarse clock
        self.assertEqual(self.say("Zwei"), "B:Zwei|")

    def test_the_first_own_recording_of_a_separated_agent_too(self):
        self.assertEqual(self.say("Eins"), "A:Eins|")
        with open(self.own, "w") as fh:
            fh.write("B")
        self.assertEqual(self.say("Zwei"), "B:Zwei|")

    def test_computes_at_a_lower_priority(self):
        # it runs ahead of what is played; at the normal priority it slowed down Claude Code and Termux while it read
        self.assertEqual(self.say("Eins"), "A:Eins|")
        with open("/proc/%d/stat" % self.proc.pid) as fh:
            nice = int(fh.read().rsplit(")", 1)[1].split()[16])
        self.assertEqual(nice, min(19, os.nice(0) + 10))

    def test_ends_when_idle_and_takes_its_socket(self):
        self.assertEqual(self.say("Eins"), "A:Eins|")
        self.assertEqual(self.proc.wait(timeout=10), 0)
        self.assertFalse(os.path.exists(self.sock))


STUB_SERVER = r"""
import os, socket, sys
import time
with open(os.path.join(os.environ["OUT"], "server.starts"), "a") as fh:
    fh.write("%d %s\n" % (os.getpid(), " ".join(sys.argv[1:])))
if os.environ.get("STUB_SERVER_FAIL"):
    sys.exit(3)
if os.environ.get("STUB_SERVER_HANG"):
    time.sleep(60)
srv = socket.socket(socket.AF_UNIX)
srv.bind(sys.argv[1])
srv.listen(4)
srv.settimeout(5)
try:
    while True:
        try:
            conn, _ = srv.accept()
        except socket.timeout:
            break
        data = b""
        while True:
            chunk = conn.recv(4096)
            if not chunk:
                break
            data += chunk
        if not data:   # the touch of the hook of a prompt, like the real server
            conn.close()
            continue
        if not os.environ.get("STUB_SERVER_SILENT") and os.environ.get("STUB_SERVER_MUTE", "-").encode() not in data:
            conn.sendall(b"PCM:" + data)
        conn.close()
finally:
    os.unlink(sys.argv[1])
"""

STUB_REC = r"""#!/bin/bash
# rec of sox: writes a WAV of STUB_SECONDS to its output file (the argument after "-b 16")
while [ "$1" != "-b" ]; do shift; done
python3 -c 'import sys, wave
w = wave.open(sys.argv[1], "wb"); w.setnchannels(1); w.setsampwidth(2); w.setframerate(24000)
w.writeframes(b"\0\0" * int(24000 * float(sys.argv[2]))); w.close()' "$3" "${STUB_SECONDS:-5}"
"""


class TestSignOfLife(unittest.TestCase):
    """speak.pid and speak-ready get a new time while the player lives: the daemon of a session under its own user number
    cannot see the process and takes the files for a player only while they are fresh."""

    def setUp(self):
        self.dir = tempfile.mkdtemp()
        self.addCleanup(shutil.rmtree, self.dir)

    def old_file(self, name, text):
        path = os.path.join(self.dir, name)
        with open(path, "w") as fh:
            fh.write(text)
        os.utime(path, (1000, 1000))
        return path

    def test_a_file_that_names_this_player_gets_a_new_time(self):
        path = self.old_file("speak-ready", "123\n")
        speak.touch_if_mine(path, "123")
        self.assertGreater(os.stat(path).st_mtime, time.time() - 5)

    def test_a_file_of_another_player_or_a_link_is_left_alone(self):
        other = self.old_file("speak.pid", "999\n")
        speak.touch_if_mine(other, "123")
        self.assertEqual(os.stat(other).st_mtime, 1000)
        target = self.old_file("target", "123\n")
        link = os.path.join(self.dir, "link")
        os.symlink(target, link)
        speak.touch_if_mine(link, "123")
        self.assertEqual(os.stat(target).st_mtime, 1000)

    def test_the_sign_of_life_goes_on_until_the_end(self):
        path = self.old_file("speak-ready", "123\n")
        old_pid, old_ready = speak.PIDFILE, speak.READY
        speak.PIDFILE, speak.READY = os.path.join(self.dir, "none"), path
        self.addCleanup(setattr, speak, "PIDFILE", old_pid)
        self.addCleanup(setattr, speak, "READY", old_ready)
        done = threading.Event()
        thread = threading.Thread(target=speak.keep_fresh, args=("123", done, speak.stop_mark(), 0.05, 0.01))
        thread.start()
        time.sleep(0.3)
        done.set()
        thread.join(2)
        self.assertFalse(thread.is_alive())
        self.assertGreater(os.stat(path).st_mtime, time.time() - 5)

    def test_a_stop_ends_the_player_through_its_group(self):
        """Termux cannot signal a player of another user number: the player watches speak-stopped itself."""
        old_stopped = speak.STOPPED
        speak.STOPPED = os.path.join(self.dir, "speak-stopped")
        self.addCleanup(setattr, speak, "STOPPED", old_stopped)
        killed = []
        real_killpg = os.killpg
        os.killpg = lambda pgid, sig: killed.append((pgid, sig))
        self.addCleanup(setattr, os, "killpg", real_killpg)
        mark = speak.stop_mark()
        done = threading.Event()
        thread = threading.Thread(target=speak.keep_fresh, args=("4242", done, mark, 60, 0.01))
        thread.start()
        time.sleep(0.1)
        self.assertEqual(killed, [])   # nothing changed: nothing happens
        with open(speak.STOPPED, "w"):
            pass   # a new speak-stopped
        thread.join(2)
        done.set()
        self.assertFalse(thread.is_alive())
        self.assertEqual(killed, [(4242, speak.signal.SIGTERM)])

    def test_a_switch_that_exists_is_on_also_when_the_guest_may_not_write_to_it(self):
        """Termux makes speak-first (644, its owner): turning it on again must not fail; a link is still refused."""
        flag = os.path.join(self.dir, "speak-first")
        with open(flag, "w"):
            pass
        os.chmod(flag, 0o444)
        speak.switch(flag, True)
        self.assertTrue(os.path.isfile(flag))
        link = os.path.join(self.dir, "speak-off")
        os.symlink(os.path.join(self.dir, "target"), link)
        with self.assertRaises(OSError):
            speak.switch(link, True)
        self.assertFalse(os.path.exists(os.path.join(self.dir, "target")))

    def test_the_files_for_termux_are_readable_for_it(self):
        """An agent under its own user number has umask 007: speak.pid, speak-ready and prompt-clear are made 644."""
        old = (speak.PIDFILE, speak.READY, speak.PROMPT_CLEAR)
        speak.PIDFILE, speak.READY, speak.PROMPT_CLEAR = (os.path.join(self.dir, n) for n in ("speak.pid", "speak-ready", "prompt-clear"))
        self.addCleanup(lambda: setattr(speak, "PIDFILE", old[0]) or setattr(speak, "READY", old[1])
                        or setattr(speak, "PROMPT_CLEAR", old[2]))
        old_umask = os.umask(0o007)
        self.addCleanup(os.umask, old_umask)
        speak.write_pidfile(os.getpid())
        speak.write_ready(os.getpid())
        speak.clear_prompt("Stoppe das Vorlesen")
        self.assertEqual([oct(os.stat(p).st_mode & 0o777) for p in (speak.PIDFILE, speak.READY, speak.PROMPT_CLEAR)], ["0o644"] * 3)


class TestPlayer(unittest.TestCase):
    """speak.py as Claude Code runs it, with stubs for piper and play."""

    def setUp(self):
        self.tmp = tempfile.TemporaryDirectory()
        d = self.tmp.name
        self.bridge = os.path.join(d, "bridge")
        self.out = os.path.join(d, "out")
        os.makedirs(self.bridge)
        os.makedirs(self.out)
        self.log = os.path.join(d, "speak.log")
        self.voice = os.path.join(d, "voice.onnx")
        open(self.voice, "w").close()
        with open(self.voice + ".json", "w") as fh:
            json.dump({"audio": {"sample_rate": 16000}}, fh)
        # piper.in: the sentences of one text, by spaces
        self.piper = self.piper_stub("piper", '[ "$n" = 0 ] && printf %s "$line" > "$OUT/piper.in" '
                                              '|| printf " %s" "$line" >> "$OUT/piper.in"\n'
                                              '[ -z "${SLOW:-}" ] || sleep 30')
        self.play = self.stub("play", 'echo "$@" > "$OUT/play.args"; echo "$PULSE_LATENCY_MSEC" > "$OUT/play.latency"; '
                                      'cat > "$OUT/play.in"\n')
        self.pids = []

    def tearDown(self):
        # the players still running (each has a ticket in the queue): they write speak-last until they end
        try:
            tickets = os.listdir(os.path.join(self.bridge, "speak-queue"))
        except OSError:
            tickets = []
        players = set(self.pids) | {int(t.partition(".")[2]) for t in tickets if t.partition(".")[2].isdigit()}
        for pid in players:
            try:
                os.killpg(pid, 15)
            except OSError:
                pass
        self.wait_for(lambda: not any(os.path.exists("/proc/%d" % pid) for pid in players))
        self.tmp.cleanup()

    def stub(self, name, body):
        path = os.path.join(self.tmp.name, name)
        with open(path, "w") as fh:
            fh.write("#!/bin/bash\n" + body)
        os.chmod(path, 0o755)
        return path

    def piper_stub(self, name, on_line, audio=r"printf '\0\0\0\3RAW'"):
        """--piper-worker: on_line for each sentence ($line, $n counts from 0), then its audio after its length."""
        return self.stub(name, 'echo "$@" > "$OUT/piper.args"\nn=0\nwhile IFS= read -r line; do\n%s\n%s\nn=$((n + 1))\ndone\n'
                         % (on_line, audio))

    def env(self, **extra):
        env = dict(os.environ, RB_SPEAK_DIR=self.bridge, RB_SPEAK_PIPER_PYTHON=self.piper, RB_SPEAK_PLAY=self.play,
                   PIPER_VOICE=self.voice, OUT=self.out, RB_SPEAK_LOG=self.log,
                   RB_SPEAK_ENGLISH=os.path.join(self.tmp.name, "keine-liste.txt"),   # the text as it is, unless a test sets one
                   RB_SPEAK_ARTICULINO=os.path.join(self.tmp.name, "kein-articulino"),   # Piper, unless a test sets one
                   RB_SPEAK_BEEP="off")   # the beeps of --command, unless a test wants them
        env.update(extra)
        return env

    def run_speak(self, args, stdin="", **extra):
        return subprocess.run([sys.executable, "-I", SPEAK] + args, input=stdin.encode(), env=self.env(**extra),
                              capture_output=True, timeout=20)

    def wait_for(self, cond, seconds=10):
        end = time.time() + seconds
        while time.time() < end:
            if cond():
                return True
            time.sleep(0.05)
        return False

    def out_file(self, name):
        try:
            with open(os.path.join(self.out, name)) as fh:
                return fh.read()
        except OSError:
            return None

    def read_log(self):
        with open(self.log, encoding="utf-8") as fh:
            return fh.read()

    def pidfile(self):
        return os.path.join(self.bridge, "speak.pid")

    def player_pid(self):
        """The pid in speak.pid once the player wrote it."""
        self.assertTrue(self.wait_for(lambda: os.path.exists(self.pidfile())), "kein speak.pid")
        with open(self.pidfile()) as fh:
            pid = int(fh.read())
        self.pids.append(pid)
        return pid

    def test_hook_reads_the_cleaned_answer(self):
        r = self.run_speak(["--hook"], json.dumps({"last_assistant_message": "Fertig: **alles** gut.\n```\ncode\n```"}))
        self.assertEqual(r.returncode, 0)
        self.assertTrue(self.wait_for(lambda: self.out_file("play.in") == "RAW"))
        self.assertEqual(self.out_file("piper.in"), "Fertig: alles gut.")
        self.assertEqual(self.out_file("piper.args").split(), ["-I", os.path.abspath(SPEAK), "--piper-worker", self.voice])
        self.assertIn("-r 16000", self.out_file("play.args"))          # the rate of the voice, from its .json
        self.assertIn("--buffer 4096", self.out_file("play.args"))
        self.assertIn("-t pulseaudio", self.out_file("play.args"))
        self.assertEqual(self.out_file("play.latency"), "200\n")   # a short buffer: a pause is heard at once
        self.assertTrue(self.wait_for(lambda: not os.path.exists(self.pidfile())), "speak.pid bleibt liegen")

    def test_hook_with_speak_first_reads_the_short_version(self):
        open(os.path.join(self.bridge, "speak-first"), "w").close()
        r = self.run_speak(["--hook"], json.dumps({"last_assistant_message":
                                                   "**Alles** gut, z. B. hier. Danach Details.\n\nMehr.\n\n- Soll ich pushen?"}))
        self.assertEqual(r.returncode, 0)
        self.assertTrue(self.wait_for(lambda: self.out_file("play.in") == "RAW" * 4))   # four sentences: the first line, the line before the question, the question
        self.assertEqual(self.out_file("piper.in"), "Alles gut, z. B. hier. Danach Details. Mehr. Soll ich pushen?")

    def test_speak_first_leaves_the_command_line_whole(self):
        open(os.path.join(self.bridge, "speak-first"), "w").close()
        self.run_speak(["Erster Satz. Zweiter Satz."])
        self.assertTrue(self.wait_for(lambda: self.out_file("play.in") == "RAWRAW"))
        self.assertEqual(self.out_file("piper.in"), "Erster Satz. Zweiter Satz.")

    def test_hook_returns_at_once(self):
        start = time.time()
        self.run_speak(["--hook"], json.dumps({"last_assistant_message": "lang"}), SLOW="1")
        self.assertLess(time.time() - start, 5)
        self.player_pid()

    def test_switch_off_reads_nothing(self):
        open(os.path.join(self.bridge, "speak-off"), "w").close()
        r = self.run_speak(["--hook"], json.dumps({"last_assistant_message": "Hallo"}))
        self.assertEqual(r.returncode, 0)
        time.sleep(0.5)
        self.assertIsNone(self.out_file("piper.in"))

    def test_command_line_reads_also_when_off(self):
        open(os.path.join(self.bridge, "speak-off"), "w").close()
        self.run_speak(["Hallo", "Welt"])
        self.assertTrue(self.wait_for(lambda: self.out_file("piper.in") == "Hallo Welt"))

    def test_player_hands_english_words_as_phonemes(self):
        english = os.path.join(self.tmp.name, "english.txt")
        with open(english, "w", encoding="utf-8") as fh:
            fh.write("Commit\t[[kəmˈɪt]]\n")
        self.run_speak(["Der Commit ist grün."], RB_SPEAK_ENGLISH=english)
        self.assertTrue(self.wait_for(lambda: self.out_file("piper.in") == "Der [[kəmˈɪt]] ist grün."))

    def articulino(self, voice=True):
        """Articulino in the temp dir: a venv whose python3 is this one, a model dir, the voice, a stub server."""
        venv = os.path.join(self.tmp.name, "articulino")
        os.makedirs(os.path.join(venv, "bin"), exist_ok=True)
        os.makedirs(os.path.join(venv, "model"), exist_ok=True)
        if not os.path.exists(os.path.join(venv, "bin", "python3")):
            os.symlink(sys.executable, os.path.join(venv, "bin", "python3"))
        sample = os.path.join(self.tmp.name, "voice.wav")
        if voice:
            open(sample, "w").close()
        server = os.path.join(self.tmp.name, "speak-server.py")
        with open(server, "w") as fh:
            fh.write(STUB_SERVER)
        english = os.path.join(self.tmp.name, "english.txt")
        with open(english, "w", encoding="utf-8") as fh:
            fh.write("Commit\t[[kəmˈɪt]]\ngemergt\tgemörtscht\n")
        return dict(RB_SPEAK_ARTICULINO=venv, RB_SPEAK_VOICE_SAMPLE=sample, RB_SPEAK_SERVER=server,
                    RB_SPEAK_SOCKET=os.path.join(self.tmp.name, "s.sock"), RB_SPEAK_ENGLISH=english)

    def test_articulino_reads_through_its_server(self):
        env = self.articulino()
        self.run_speak(["Der Commit ist gemergt."], **env)
        self.assertTrue(self.wait_for(lambda: self.out_file("play.in") == "PCM:Der [en]Commit[/en] ist gemörtscht."))
        self.assertIn("-r 24000", self.out_file("play.args"))
        self.assertIsNone(self.out_file("piper.in"))

    def test_the_log_is_rotated_and_never_grows_without_a_limit(self):
        with open(self.log, "w", encoding="utf-8") as fh:
            fh.write("x" * 600 + "\n")
        self.run_speak(["Hallo."], RB_SPEAK_LOG_MAX="500", **self.articulino())
        self.assertTrue(self.wait_for(lambda: os.path.exists(self.log + ".1")), "kein rotiertes Log")
        with open(self.log + ".1", encoding="utf-8") as fh:
            self.assertTrue(fh.read().startswith("x" * 600))        # what was there moved
        self.assertLess(os.path.getsize(self.log), 600)               # the new log starts small

    def test_the_log_says_where_the_time_to_the_first_sound_went(self):
        env = self.articulino()
        self.run_speak(["Hallo Welt."], **env)
        self.assertTrue(self.wait_for(lambda: self.out_file("play.in") == "PCM:Hallo Welt."))
        def line():
            with open(self.log, encoding="utf-8") as fh:
                return [l for l in fh.read().splitlines() if "Vorlesen:" in l]
        self.assertTrue(self.wait_for(lambda: len(line()) == 1), "keine Zeitzeile")
        text = line()[0]
        for label in ("Warten", "Fokus", "Stimme bereit", "erstes Audio", "bis zum Ton", "zusammen", "Articulino"):
            self.assertIn(label, text)
        with open(self.log, encoding="utf-8") as fh:
            self.assertIn("Articulino gestartet nach", fh.read())   # this reading started the server

    def test_articulino_gets_the_language_first_when_it_is_not_german(self):
        env = self.articulino()
        self.run_speak(["Hello there."], RB_SPEAK_LANGUAGE="en", **env)
        self.assertTrue(self.wait_for(lambda: self.out_file("play.in") == "PCM:\x01en\nHello there."), self.out_file("play.in"))

    def voice_for(self, language, *models):
        """The Piper voice speak.py picks for language, with these models in a folder of voices."""
        voices = os.path.join(self.tmp.name, "voices-" + "-".join(models or ("none",)))
        os.makedirs(voices, exist_ok=True)
        for model in models:
            open(os.path.join(voices, model + ".onnx"), "w").close()
        env = {k: v for k, v in os.environ.items() if k != "PIPER_VOICE"}
        env.update(RB_SPEAK_LANGUAGE=language, RB_SPEAK_PIPER_VOICES=voices)
        r = subprocess.run([sys.executable, "-I", "-c", "import runpy, sys; print(runpy.run_path(sys.argv[1])['VOICE'])",
                            SPEAK], env=env, capture_output=True, text=True, timeout=20)
        return os.path.basename(r.stdout.strip())

    def test_the_language_picks_the_piper_voice(self):
        both = ("de_DE-kerstin-medium", "en_US-lessac-medium")
        self.assertEqual(self.voice_for("en", *both), "en_US-lessac-medium.onnx")
        self.assertEqual(self.voice_for("de", *both), "de_DE-kerstin-medium.onnx")
        # the English voice not loaded yet: the German one reads rather than none
        self.assertEqual(self.voice_for("en", "de_DE-kerstin-medium"), "de_DE-kerstin-medium.onnx")

    def test_a_voice_of_your_own_stays_also_when_it_is_missing(self):
        env = dict(os.environ, RB_SPEAK_LANGUAGE="en", PIPER_VOICE="/gibt/es/nicht.onnx")
        r = subprocess.run([sys.executable, "-I", "-c", "import runpy, sys; print(runpy.run_path(sys.argv[1])['VOICE'])",
                            SPEAK], env=env, capture_output=True, text=True, timeout=20)
        self.assertEqual(r.stdout.strip(), "/gibt/es/nicht.onnx")

    def test_articulino_server_is_started_once(self):
        env = self.articulino()
        self.run_speak(["Eins."], **env)
        self.assertTrue(self.wait_for(lambda: self.out_file("play.in") == "PCM:Eins."))
        self.run_speak(["Zwei."], **env)
        self.assertTrue(self.wait_for(lambda: self.out_file("play.in") == "PCM:Zwei."))
        self.assertEqual(len(self.out_file("server.starts").splitlines()), 1)

    def test_piper_reads_when_the_server_does_not_come_up(self):
        env = self.articulino()
        self.run_speak(["Der Commit."], STUB_SERVER_FAIL="1", **env)
        self.assertTrue(self.wait_for(lambda: self.out_file("piper.in") == "Der [[kəmˈɪt]]."))
        self.assertTrue(self.wait_for(lambda: "Articulino startete nicht" in self.read_log()))

    def test_articulino_reads_without_piper(self):
        env = self.articulino()
        self.run_speak(["Hallo."], RB_SPEAK_PIPER_PYTHON=os.path.join(self.tmp.name, "kein-piper"), **env)
        self.assertTrue(self.wait_for(lambda: self.out_file("play.in") == "PCM:Hallo."))
        self.assertNotIn("Piper fehlt", self.read_log())

    def test_without_piper_and_your_voice_the_command_line_asks_for_the_recording(self):
        r = self.run_speak(["Hallo."], RB_SPEAK_PIPER_PYTHON=os.path.join(self.tmp.name, "kein-piper"),
                           **self.articulino(voice=False))
        self.assertEqual(r.returncode, 1)
        self.assertIn("rootbridge-speak --record".encode(), r.stderr)

    def test_without_piper_a_failing_server_is_logged(self):
        env = self.articulino()
        self.run_speak(["Hallo."], STUB_SERVER_FAIL="1", RB_SPEAK_PIPER_PYTHON=os.path.join(self.tmp.name, "kein-piper"), **env)
        self.assertTrue(self.wait_for(lambda: self.logged("Piper ist nicht installiert")))
        self.assertIsNone(self.out_file("play.in"))

    def test_without_piper_articulino_goes_on_after_a_first_sentence_without_audio(self):
        env = self.articulino()
        self.run_speak(["Eins. Zwei. Drei."], STUB_SERVER_MUTE="Eins",
                       RB_SPEAK_PIPER_PYTHON=os.path.join(self.tmp.name, "kein-piper"), **env)
        self.assertTrue(self.wait_for(lambda: self.out_file("play.in") == "PCM:Zwei.PCM:Drei."), self.out_file("play.in"))
        self.assertTrue(self.logged("bash install.sh --piper"))

    def test_piper_reads_when_the_server_sends_no_audio(self):
        env = self.articulino()
        self.run_speak(["Hallo."], STUB_SERVER_SILENT="1", **env)
        self.assertTrue(self.wait_for(lambda: self.out_file("piper.in") == "Hallo."))
        self.assertTrue(self.wait_for(lambda: "Articulino lieferte kein Audio" in self.read_log()))

    def test_a_sentence_without_audio_is_left_out(self):
        env = self.articulino()
        self.run_speak(["Eins. Zwei. Drei."], STUB_SERVER_MUTE="Zwei", **env)
        self.assertTrue(self.wait_for(lambda: self.out_file("play.in") == "PCM:Eins.PCM:Drei."), self.out_file("play.in"))
        self.assertTrue(self.logged("Articulino lieferte für Satz 2 kein Audio, er wird übersprungen"))
        self.assertTrue(self.wait_for(lambda: (self.last() or {}).get("index") == 3))

    def test_a_sentence_counts_as_heard_only_when_its_audio_went_to_play(self):
        hold = os.path.join(self.bridge, "speak-hold")
        piper = self.piper_stub("piper-hold", '[ "$line" = Zwei. ] && touch "%s"' % hold)   # ptt start after "Eins."
        self.run_speak(["Eins. Zwei."], RB_SPEAK_PIPER_PYTHON=piper)
        self.assertTrue(self.wait_for(lambda: os.path.exists(hold)))
        time.sleep(0.3)
        self.assertEqual(self.last(), {"parts": ["Eins.", "Zwei."], "index": 0, "heard": 0},
                         "Zwei. wartet noch auf das Ende der Aufnahme")
        os.remove(hold)
        self.assertTrue(self.wait_for(lambda: self.last() == {"parts": ["Eins.", "Zwei."], "index": 2, "heard": 1}))

    def test_a_text_is_done_only_when_play_played_it(self):
        play = self.stub("play-fails", 'cat > /dev/null; exit 1\n')
        self.run_speak(["Eins."], RB_SPEAK_PLAY=play)
        self.assertTrue(self.wait_for(lambda: self.logged("play Exit 1")))
        self.assertEqual(self.last(), {"parts": ["Eins."], "index": 0, "heard": 0})

    def test_a_hanging_server_is_ended_and_piper_reads(self):
        env = self.articulino()
        self.run_speak(["Hallo."], STUB_SERVER_HANG="1", RB_SPEAK_SERVER_START="1", **env)
        self.assertTrue(self.wait_for(lambda: self.out_file("piper.in") == "Hallo."))
        pid = int(self.out_file("server.starts").split()[0])
        self.assertTrue(self.wait_for(lambda: not os.path.exists("/proc/%d" % pid) or
                                      open("/proc/%d/stat" % pid).read().split()[2] == "Z"), "der Dienst läuft noch")
        os.remove(os.path.join(self.out, "piper.in"))
        self.run_speak(["Nochmal."], STUB_SERVER_FAIL="1", RB_SPEAK_SERVER_START="1", **env)   # the lock is free again
        self.assertTrue(self.wait_for(lambda: self.out_file("piper.in") == "Nochmal."))
        self.assertEqual(len(self.out_file("server.starts").splitlines()), 2)

    def test_piper_reads_without_a_recorded_voice(self):
        env = self.articulino(voice=False)
        self.run_speak(["Hallo."], **env)
        self.assertTrue(self.wait_for(lambda: self.out_file("piper.in") == "Hallo."))
        self.assertIsNone(self.out_file("server.starts"))

    def test_record_keeps_a_long_enough_voice(self):
        env = self.articulino(voice=False)
        rec = self.stub("rec", STUB_REC.split("\n", 1)[1])
        r = self.run_speak(["--record"], RB_SPEAK_REC=rec, STUB_SECONDS="6", **env)
        self.assertEqual(r.returncode, 0, r.stderr)
        self.assertTrue(os.path.getsize(env["RB_SPEAK_VOICE_SAMPLE"]) > 24000 * 2 * 5)

    def test_a_separated_agent_records_into_its_home(self):
        env = self.articulino()
        handed, own = env["RB_SPEAK_VOICE_SAMPLE"], os.path.join(self.tmp.name, "home", "share", "voice.wav")
        env["RB_SPEAK_OWN_VOICE"] = own
        self.run_speak(["Hallo."], **env)
        self.assertTrue(self.wait_for(lambda: self.out_file("server.starts")))
        self.assertIn(" %s " % handed, self.out_file("server.starts"))
        rec = self.stub("rec", STUB_REC.split("\n", 1)[1])
        r = self.run_speak(["--record"], RB_SPEAK_REC=rec, STUB_SECONDS="6", **env)
        self.assertEqual(r.returncode, 0, r.stderr)
        self.assertIn(own, r.stdout.decode())
        self.assertTrue(os.path.getsize(own) > 24000 * 2 * 5)
        self.assertEqual(os.path.getsize(handed), 0, "the voice of root stays as it is")
        self.assertTrue(self.wait_for(lambda: not os.path.exists(env["RB_SPEAK_SOCKET"])), "the server still runs")
        self.run_speak(["Hallo."], **env)
        self.assertTrue(self.wait_for(lambda: " %s " % own in self.out_file("server.starts")))

    def test_a_recording_ends_an_earlier_nie(self):
        env = self.articulino(voice=False)
        never = os.path.join(os.path.dirname(env["RB_SPEAK_VOICE_SAMPLE"]), "voice-never")
        open(never, "w").close()
        rec = self.stub("rec", STUB_REC.split("\n", 1)[1])
        r = self.run_speak(["--record"], RB_SPEAK_REC=rec, STUB_SECONDS="6", **env)
        self.assertEqual(r.returncode, 0, r.stderr)
        self.assertFalse(os.path.exists(never))

    def test_record_too_short_keeps_the_old_voice(self):
        env = self.articulino()
        with open(env["RB_SPEAK_VOICE_SAMPLE"], "w") as fh:
            fh.write("alt")
        rec = self.stub("rec", STUB_REC.split("\n", 1)[1])
        r = self.run_speak(["--record"], RB_SPEAK_REC=rec, STUB_SECONDS="1", **env)
        self.assertEqual(r.returncode, 1)
        with open(env["RB_SPEAK_VOICE_SAMPLE"]) as fh:
            self.assertEqual(fh.read(), "alt")
        self.assertFalse(os.path.exists(env["RB_SPEAK_VOICE_SAMPLE"] + ".new.wav"))

    def offer(self, answer, voice=False, articulino=True):
        """--offer-record on a terminal (a pty) that types answer; returns (exit code, what it printed, env)."""
        env = self.articulino(voice=voice) if articulino else {}
        env.setdefault("RB_SPEAK_VOICE_SAMPLE", os.path.join(self.tmp.name, "voice.wav"))
        rec = self.stub("rec", STUB_REC.split("\n", 1)[1])
        master, slave = pty.openpty()
        if answer is not None:
            os.write(master, answer.encode() + b"\n")
        try:
            p = subprocess.run([sys.executable, "-I", SPEAK, "--offer-record"], stdin=slave, capture_output=True,
                               env=self.env(RB_SPEAK_REC=rec, STUB_SECONDS="6", RB_SPEAK_OFFER_SECONDS="0.5", **env),
                               timeout=20)
        finally:
            os.close(slave)
            os.close(master)
        return p.returncode, p.stdout.decode(), env

    def test_offer_records_the_missing_voice(self):
        rc, out, env = self.offer("j")
        self.assertEqual(rc, 0)
        self.assertIn("Gespeichert", out)
        self.assertTrue(os.path.exists(env["RB_SPEAK_VOICE_SAMPLE"]))

    def test_offer_no_asks_again_nie_never(self):
        for answer in ("n", ""):   # a bare Enter is no
            rc, out, env = self.offer(answer)
            self.assertEqual(rc, 0)
            self.assertFalse(os.path.exists(env["RB_SPEAK_VOICE_SAMPLE"]))
        self.offer("nie")
        rc, out, env = self.offer("j")
        self.assertEqual(out, "")
        self.assertFalse(os.path.exists(env["RB_SPEAK_VOICE_SAMPLE"]))

    def test_offer_nie_without_piper_names_the_setup(self):
        self.piper = os.path.join(self.tmp.name, "kein-piper")
        rc, out, env = self.offer("nie")
        self.assertEqual(rc, 0)
        self.assertIn("bash install.sh --setup", out)

    def test_offer_without_an_answer_lets_claude_start(self):
        rc, out, env = self.offer(None)
        self.assertEqual(rc, 0)
        self.assertIn("Keine Antwort", out)
        self.assertFalse(os.path.exists(env["RB_SPEAK_VOICE_SAMPLE"]))

    def test_offer_ctrl_d_records_nothing(self):
        rc, out, env = self.offer("\x04")   # Ctrl+D at the start of the line: end of input
        self.assertEqual(rc, 0)
        self.assertNotIn("Gespeichert", out)
        self.assertFalse(os.path.exists(env["RB_SPEAK_VOICE_SAMPLE"]))

    def test_without_a_microphone_no_recording_and_no_offer(self):
        nomic = os.path.join(self.tmp.name, "no-microphone")
        open(nomic, "w").close()
        r = self.run_speak(["--record"], RB_SPEAK_NO_MICROPHONE=nomic, RB_SPEAK_REC=os.path.join(self.tmp.name, "gibt-es-nicht"))
        self.assertEqual(r.returncode, 1)
        self.assertIn("bash install.sh --voice", r.stderr.decode())

    def test_offer_is_silent_with_a_voice_or_without_articulino(self):
        self.assertEqual(self.offer("j", voice=True)[1], "")
        self.assertEqual(self.offer("j", articulino=False)[1], "")

    def test_offer_is_silent_without_a_terminal(self):
        env = self.articulino(voice=False)
        r = self.run_speak(["--offer-record"], "j\n", **env)
        self.assertEqual((r.returncode, r.stdout), (0, b""))
        self.assertFalse(os.path.exists(env["RB_SPEAK_VOICE_SAMPLE"]))

    def daemon_answers(self, answer):
        """The Termux daemon: a fresh heartbeat, and its answer in speak-focus once the player is in speak.pid."""
        open(os.path.join(self.bridge, ".alive"), "w").close()

        def answer_the_player():
            end = time.time() + 10
            while time.time() < end:
                try:
                    with open(self.pidfile()) as fh:
                        pid = fh.read().strip()
                except OSError:
                    pid = ""
                if pid:
                    with open(os.path.join(self.bridge, "speak-focus"), "w") as fh:
                        fh.write("%s %s\n" % (pid, answer))
                    return
                time.sleep(0.02)
        threading.Thread(target=answer_the_player, daemon=True).start()

    def logged(self, text):
        return os.path.exists(self.log) and text in self.read_log()

    def test_no_reading_during_a_call(self):
        self.daemon_answers("call")
        self.run_speak(["Hallo."])
        self.assertTrue(self.wait_for(lambda: self.logged("Telefonat")))
        self.assertIsNone(self.out_file("play.in"))   # (Piper has computed the first sentence by then, it is not played)

    def test_the_player_says_ready_before_it_waits_for_the_focus(self):
        """speak-ready names the player once its first sound is there: the daemon turns the music down only then."""
        open(os.path.join(self.bridge, ".alive"), "w").close()
        ready = os.path.join(self.bridge, "speak-ready")
        seen = []

        def daemon():
            end = time.time() + 10
            while time.time() < end:
                os.utime(os.path.join(self.bridge, ".alive"))   # the heartbeat of every round
                try:
                    with open(ready) as fh:
                        pid = fh.read().strip()
                except OSError:
                    pid = ""
                if pid:
                    seen.append(pid)
                    with open(os.path.join(self.bridge, "speak-focus"), "w") as fh:
                        fh.write("%s granted\n" % pid)
                    return
                time.sleep(0.02)
        threading.Thread(target=daemon, daemon=True).start()
        self.run_speak(["Hallo."])
        self.assertTrue(self.wait_for(lambda: self.out_file("piper.in") == "Hallo."))
        # the player computes the first sentence before it says ready: the daemon thread may not have seen the note yet
        self.assertTrue(self.wait_for(lambda: len(seen) == 1))
        self.assertTrue(self.wait_for(lambda: not os.path.exists(ready)))   # gone with the player

    def test_reads_after_the_answer_of_the_daemon(self):
        self.daemon_answers("granted")
        self.run_speak(["Hallo."])
        self.assertTrue(self.wait_for(lambda: self.out_file("piper.in") == "Hallo."))

    def test_reads_when_the_daemon_does_not_answer(self):
        open(os.path.join(self.bridge, ".alive"), "w").close()
        self.run_speak(["Hallo."])
        self.assertTrue(self.wait_for(lambda: self.out_file("piper.in") == "Hallo."))

    def test_articulino_does_not_read_during_a_call(self):
        env = self.articulino()
        self.daemon_answers("call")
        self.run_speak(["Hallo."], **env)
        self.assertTrue(self.wait_for(lambda: self.logged("Telefonat")))
        self.assertIsNone(self.out_file("play.in"))

    def test_bad_input_is_harmless(self):
        for stdin in ("kein json", "[]", json.dumps({"last_assistant_message": 3}), json.dumps({})):
            self.assertEqual(self.run_speak(["--hook"], stdin).returncode, 0)
        time.sleep(0.5)
        self.assertIsNone(self.out_file("piper.in"))

    def test_without_piper_the_hook_stays_quiet_and_logs(self):
        r = self.run_speak(["--hook"], json.dumps({"last_assistant_message": "Hallo"}),
                           RB_SPEAK_PIPER_PYTHON=os.path.join(self.tmp.name, "gibt-es-nicht"))
        self.assertEqual((r.returncode, r.stdout, r.stderr), (0, b"", b""))
        time.sleep(0.5)
        self.assertFalse(os.path.exists(self.pidfile()))
        self.assertIn("Piper fehlt", self.read_log())

    def test_without_the_voice_the_command_line_says_so(self):
        r = self.run_speak(["Hallo"], PIPER_VOICE=os.path.join(self.tmp.name, "keine.onnx"))
        self.assertEqual(r.returncode, 1)
        self.assertIn(b"die Stimme fehlt", r.stderr)

    def test_a_failing_player_is_logged(self):
        self.play = self.stub("play", 'cat > /dev/null; echo "kein PulseAudio" >&2; exit 2\n')
        self.run_speak(["Hallo"])
        self.assertTrue(self.wait_for(lambda: os.path.exists(self.log)), "nichts protokolliert")
        self.assertTrue(self.wait_for(lambda: "kein PulseAudio" in self.read_log()))
        self.assertIn("piper Exit 0, play Exit 2", self.read_log())

    def test_a_stop_is_not_logged_as_a_failure(self):
        self.run_speak(["lang"], SLOW="1")
        pid = self.player_pid()
        self.assertTrue(self.wait_for(lambda: self.out_file("piper.in") == "lang"))
        self.run_speak(["--stop"])
        self.assertTrue(self.wait_for(lambda: not os.path.exists("/proc/%d" % pid)))
        self.assertFalse(os.path.exists(self.log), os.path.exists(self.log) and self.read_log())

    def test_stop_ends_the_player_and_its_children(self):
        self.run_speak(["--hook"], json.dumps({"last_assistant_message": "lang"}), SLOW="1")
        pid = self.player_pid()
        self.assertTrue(self.wait_for(lambda: self.out_file("piper.in") == "lang"))
        self.assertEqual(self.run_speak(["--stop"]).returncode, 0)
        self.assertTrue(self.wait_for(lambda: not os.path.exists("/proc/%d" % pid)), "Abspieler läuft noch")
        self.assertTrue(self.wait_for(lambda: not os.path.exists(self.pidfile())), "speak.pid bleibt liegen")
        out = subprocess.run(["pgrep", "-g", str(pid)], capture_output=True)
        self.assertEqual(out.stdout, b"", "ein Kind des Abspielers läuft noch")

    def test_a_prompt_warms_the_server_up_in_the_background(self):
        env = self.articulino()
        r = self.command("Bitte mach das Feature fertig.", **env)
        self.assertEqual((r.returncode, r.stdout), (0, b""))   # nothing goes to Claude, nothing waits
        self.assertTrue(self.wait_for(lambda: os.path.exists(os.path.join(self.tmp.name, "s.sock"))), "kein Server")
        self.assertEqual(len((self.out_file("server.starts") or "").splitlines()), 1)
        self.command("Und noch ein Prompt.", **env)            # it runs: only touched, not started again
        time.sleep(0.5)
        self.assertEqual(len(self.out_file("server.starts").splitlines()), 1)
        self.assertIsNone(self.out_file("play.in"))

    def test_a_prompt_does_not_warm_the_server_while_reading_is_off(self):
        env = self.articulino()
        open(os.path.join(self.bridge, "speak-off"), "w").close()
        self.command("Bitte mach das Feature fertig.", **env)
        time.sleep(0.5)
        self.assertIsNone(self.out_file("server.starts"))

    def test_a_prompt_without_articulino_starts_nothing(self):
        r = self.command("Bitte mach das Feature fertig.")
        self.assertEqual((r.returncode, r.stdout, r.stderr), (0, b"", b""))
        self.assertIsNone(self.out_file("server.starts"))

    def test_a_failing_warm_up_never_rejects_the_prompt(self):
        from unittest import mock
        logged = []
        with mock.patch.object(speak, "articulino_installed", return_value=True), \
                mock.patch.object(speak, "connect", side_effect=AssertionError("the hook must not connect")), \
                mock.patch.object(speak.subprocess, "Popen", side_effect=OSError(24, "Too many open files")), \
                mock.patch.object(speak, "log", side_effect=logged.append):
            speak.warm_server()                             # no exception: command() would answer it with a block
        self.assertEqual(len(logged), 1)
        self.assertIn("vorwärmen", logged[0])

    def test_a_stop_sentence_does_not_warm_the_server_up(self):
        env = self.articulino()
        self.command("Beende die Sprachausgabe.", **env)
        time.sleep(0.5)
        self.assertIsNone(self.out_file("server.starts"))

    def command(self, prompt, **extra):
        return self.run_speak(["--command"], json.dumps({"prompt": prompt, "session_id": "s1"}), **extra)

    def test_a_spoken_stop_sentence_ends_the_reading_and_stays_with_us(self):
        self.run_speak(["--hook"], json.dumps({"last_assistant_message": "lang"}), SLOW="1")
        pid = self.player_pid()
        self.run_speak(["--hook"], json.dumps({"last_assistant_message": "danach"}))
        r = self.command(" Beende die Sprachausgabe. ")
        self.assertEqual(json.loads(r.stdout), {"decision": "block", "reason": "Vorlesen gestoppt."})
        self.assertTrue(self.wait_for(lambda: not os.path.exists("/proc/%d" % pid)), "Abspieler läuft noch")
        self.assertTrue(self.wait_for(lambda: os.listdir(os.path.join(self.bridge, "speak-queue")) == []),
                        "ein wartender Text blieb")
        self.assertNotEqual(self.out_file("piper.in"), "danach")
        with open(os.path.join(self.bridge, "prompt-clear"), encoding="utf-8") as fh:
            self.assertEqual(fh.read(), "Beende die Sprachausgabe.")   # for Termux to empty the input line

    def test_each_stop_sentence_counts(self):
        for word in ("Stoppe die Sprachausgabe!", "hör auf zu reden", "Beende das Vorlesen.", "Stopp das Vorlesen!", "Höre auf, zu reden.", "STOP READING ALOUD",
                     "Hör auf zu sprechen.", "Höre auf zu lesen", "Hör auf vorzulesen!",
                     "Stop the speech.", "Stop talking now"):
            self.assertEqual(json.loads(self.command(word).stdout)["decision"], "block", word)

    def test_sentences_switch_reading_off_and_on(self):
        off = os.path.join(self.bridge, "speak-off")
        self.run_speak(["--hook"], json.dumps({"last_assistant_message": "lang"}), SLOW="1")
        pid = self.player_pid()
        r = self.command("Schalte die Sprachausgabe aus.")
        self.assertEqual(json.loads(r.stdout)["decision"], "block")
        self.assertTrue(os.path.exists(off))
        self.assertTrue(self.wait_for(lambda: not os.path.exists("/proc/%d" % pid)), "Abspieler läuft noch")
        r = self.command("Starte das Vorlesen.")
        self.assertEqual(json.loads(r.stdout), {"decision": "block", "reason": "Vorlesen eingeschaltet."})
        self.assertFalse(os.path.exists(off))

    def test_switch_off_also_with_ab(self):
        off = os.path.join(self.bridge, "speak-off")
        for sentence in ("Schalte das Vorlesen ab.", "schalte die Sprachausgabe ab"):
            self.assertEqual(json.loads(self.command(sentence).stdout)["decision"], "block", sentence)
            self.assertTrue(os.path.exists(off), sentence)
            os.remove(off)

    def test_speak_typed_as_a_command(self):
        off, first = (os.path.join(self.bridge, n) for n in ("speak-off", "speak-first"))
        r = self.command("/speak off")
        self.assertEqual(json.loads(r.stdout)["decision"], "block")
        self.assertTrue(os.path.exists(off))
        self.assertEqual(json.loads(self.command("/speak status").stdout)["reason"],
                         "Vorlesen ist aus, ganze Antworten (ohne Code).")
        self.assertEqual(json.loads(self.command(" /Speak ON ").stdout)["reason"], "Vorlesen eingeschaltet.")
        self.assertFalse(os.path.exists(off))
        self.command("/speak short")
        self.assertTrue(os.path.exists(first))
        self.assertEqual(json.loads(self.command("/speak status").stdout)["reason"], "Vorlesen ist an, nur die Kurzfassung.")
        self.command("/speak all")
        self.assertFalse(os.path.exists(first))
        for prompt in ("/speak", "/speak help"):
            self.assertIn("Getippt: /speak on", json.loads(self.command(prompt).stdout)["reason"], prompt)
        # a word it does not know stays from Claude too, and says what there is
        reason = json.loads(self.command("/speak lauter").stdout)["reason"]
        self.assertTrue(reason.startswith("Unbekannt: /speak lauter\nSprachbefehle"), reason)
        # Claude Code puts it back into its input line: Termux empties that
        with open(os.path.join(self.bridge, "prompt-clear")) as fh:
            self.assertEqual(fh.read(), "/speak lauter")
        os.remove(os.path.join(self.bridge, "prompt-clear"))
        # another command, or /speak inside a prompt, goes to Claude
        for prompt in ("/speaker on", "bitte /speak off"):
            r = self.command(prompt)
            self.assertEqual((r.returncode, r.stdout), (0, b""), prompt)
        self.assertFalse(os.path.exists(os.path.join(self.bridge, "prompt-clear")))

    def test_a_beep_that_cannot_play_is_logged(self):
        play = self.stub("play-fails", 'cat > /dev/null; echo "kein PulseAudio" >&2; exit 2\n')
        self.command("Stoppe das Vorlesen", RB_SPEAK_BEEP="on", RB_SPEAK_PLAY=play)
        self.assertTrue(self.wait_for(lambda: self.logged("Ton nicht abgespielt: play Exit 2")))
        self.assertIn("kein PulseAudio", self.read_log())

    def test_sentences_switch_between_whole_answers_and_the_short_version(self):
        first = os.path.join(self.bridge, "speak-first")
        open(first, "w").close()
        r = self.command("Lies mir immer alles vor.")
        self.assertEqual(json.loads(r.stdout)["reason"], "Ab jetzt lese ich immer ganze Antworten vor (ohne Code).")
        self.assertFalse(os.path.exists(first))
        self.command("Lies nur die Kurzfassung vor")
        self.assertTrue(os.path.exists(first))
        self.assertFalse(os.path.exists(os.path.join(self.bridge, "speak-stopped")), "umschalten stoppt nichts")

    def test_read_everything_reads_the_newest_answer_whole_once(self):
        first = os.path.join(self.bridge, "speak-first")
        open(first, "w").close()
        r = self.command("Lies mir alles vor")
        self.assertEqual(json.loads(r.stdout)["reason"], "Es gibt keine Antwort, die ich vorlesen könnte.")
        piper = self.piper_stub("piper-all", 'printf "%s\\n" "$line" >> "$OUT/piper.all"')
        self.run_speak(["--hook"], json.dumps({"last_assistant_message": "Kurz gesagt.\n\nDetails hier.\n\n```\ncode\n```",
                                               "session_id": "s1"}), RB_SPEAK_PIPER_PYTHON=piper)
        self.assertTrue(self.wait_for(lambda: (self.last() or {}).get("index") == 1))
        r = self.command("Lies mir den gesamten Text vor", RB_SPEAK_PIPER_PYTHON=piper)
        self.assertEqual(json.loads(r.stdout)["reason"], "Ich lese die letzte Antwort ganz vor.")
        self.assertTrue(self.wait_for(lambda: self.out_file("piper.all") == "Kurz gesagt.\nKurz gesagt.\nDetails hier.\n"),
                        self.out_file("piper.all"))
        self.assertTrue(os.path.exists(first), "einmal ganz: die nächsten Antworten bleiben kurz")

    def test_more_ways_to_say_read_it_whole_and_read_it_again_are_ours(self):
        for sentence in ("Lese den kompletten Text.", "Lies den ganzen Text vor", "Lies die komplette Antwort vor",
                         "Read the whole text"):
            self.assertIn(speak.said(sentence), speak.WHOLE_PHRASES, sentence)
        for sentence in ("Wiederhole den Text", "Lese nochmal vor", "Lies es noch mal vor", "Lese es nochmal vor"):
            self.assertIn(speak.said(sentence), speak.REPEAT_TEXT_PHRASES, sentence)
        r = self.command("Lese den kompletten Text")           # nothing was read yet: it is ours all the same
        self.assertEqual(json.loads(r.stdout)["reason"], "Es gibt keine Antwort, die ich vorlesen könnte.")

    def test_the_newest_answer_of_its_own_window_is_kept_also_when_reading_is_off(self):
        open(os.path.join(self.bridge, "speak-off"), "w").close()
        self.run_speak(["--hook"], json.dumps({"last_assistant_message": "Neu.", "session_id": "s1"}))
        self.run_speak(["--hook"], json.dumps({"last_assistant_message": "Anderes Fenster.", "session_id": "s2"}))
        time.sleep(0.3)
        self.assertIsNone(self.out_file("piper.in"))
        r = self.command("Lies mir alles vor")
        self.assertEqual(json.loads(r.stdout)["reason"], "Ich lese die letzte Antwort ganz vor.")
        self.assertTrue(self.wait_for(lambda: self.out_file("piper.in") == "Neu."))

    def test_an_unreadable_kept_answer_is_logged(self):
        os.mkfifo(os.path.join(self.bridge, "speak-answer.s1"))
        r = self.command("Lies mir alles vor")
        self.assertEqual(json.loads(r.stdout)["reason"], "Es gibt keine Antwort, die ich vorlesen könnte.")
        self.assertTrue(self.logged("speak-answer.s1: keine reguläre Datei"))

    def test_kept_answers_of_old_sessions_go(self):
        old = os.path.join(self.bridge, "speak-answer.alt")
        open(old, "w").close()
        os.utime(old, (time.time() - 8 * 86400,) * 2)
        self.run_speak(["--hook"], json.dumps({"last_assistant_message": "Neu.", "session_id": "s1"}))
        self.assertFalse(os.path.exists(old))
        self.assertTrue(os.path.exists(os.path.join(self.bridge, "speak-answer.s1")))

    def beeps(self, prompt):
        """The audio of the beeps for prompt (they go to play in the background)."""
        self.command(prompt, RB_SPEAK_BEEP="on")
        play_in = os.path.join(self.out, "play.in")
        self.assertTrue(self.wait_for(lambda: os.path.exists(play_in) and os.path.getsize(play_in) > 0))
        time.sleep(0.2)
        self.assertIn("-r 8000", self.out_file("play.args"))
        with open(os.path.join(self.out, "play.in"), "rb") as fh:
            audio = fh.read()
        os.remove(os.path.join(self.out, "play.in"))
        return audio

    def test_a_sentence_beeps_twice_high_when_done_and_low_when_stopped(self):
        def crossings(audio):   # how often the tone goes up through zero: its pitch
            samples = [int.from_bytes(audio[i:i + 2], "little", signed=True) for i in range(0, len(audio), 2)]
            return sum(1 for a, b in zip(samples, samples[1:]) if a < 0 <= b)
        on, stop = self.beeps("Schalte das Vorlesen ein"), self.beeps("Stoppe das Vorlesen")
        self.assertEqual(len(on), 2 * 8000 * 22 // 100)   # 80 ms, 60 ms quiet, 80 ms at 8 kHz
        self.assertAlmostEqual(crossings(on), 2 * crossings(stop), delta=2)   # 800 Hz and 400 Hz
        self.assertAlmostEqual(crossings(self.beeps("Lies den Text weiter")), crossings(stop), delta=1,
                               msg="nichts zum Weiterlesen: tief")

    def test_a_sentence_shows_all_sentences(self):
        r = self.command("Welche Sprachbefehle gibt es?")
        reason = json.loads(r.stdout)["reason"]
        for phrase in ("„Stoppe das Vorlesen“", "„Lies weiter vor“", "„Wiederhole den letzten Satz“",
                       "„Wiederhole den Text nochmal“", "„Schalte die Sprachausgabe aus“", "„Starte das Vorlesen“",
                       "„Welche Sprachbefehle gibt es“"):
            self.assertIn(phrase, reason)
        self.assertFalse(os.path.exists(os.path.join(self.bridge, "speak-stopped")), "die Liste stoppt nichts")

    def test_the_readmes_name_every_sentence(self):
        sentences = [x for name in dir(speak) if name.endswith("_SENTENCES") for x in getattr(speak, name)]
        for readme, quotes in (("README.de.md", "„%s“"), ("README.md", '"%s"'), ("README.es.md", "«%s»")):
            with open(os.path.join(HERE, "..", readme), encoding="utf-8") as fh:
                text = fh.read()
            self.assertEqual([x for x in sentences if quotes % x not in text], [], readme)

    def test_a_prompt_with_more_words_goes_to_claude(self):
        for prompt in ("Stopp", "Beende die Sprachausgabe und mach weiter", "Stop the build", "Weiter"):
            r = self.command(prompt)
            self.assertEqual((r.returncode, r.stdout), (0, b""), prompt)
        self.assertFalse(os.path.exists(os.path.join(self.bridge, "prompt-clear")))

    def last(self):
        """speak-last without the pid of its player."""
        try:
            with open(os.path.join(self.bridge, "speak-last"), encoding="utf-8") as fh:
                last = json.load(fh)
        except OSError:
            return None
        last.pop("player", None)
        return last

    def stopped_at_the_second(self):
        """"Eins. Zwei. Drei." stopped while its second sentence is read (Piper still makes the third one); the stub of
        Piper for what comes after."""
        slow = self.piper_stub("piper-slow", '[ "$n" = 0 ] && printf %s "$line" > "$OUT/piper.in" '
                                             '|| printf " %s" "$line" >> "$OUT/piper.in"\n'
                                             '[ "$line" = Drei. ] && [ -n "${SLOW_THREE:-}" ] && sleep 30')
        self.run_speak(["Eins. Zwei. Drei."], RB_SPEAK_PIPER_PYTHON=slow, SLOW_THREE="1")
        pid = self.player_pid()
        self.assertTrue(self.wait_for(lambda: (self.last() or {}).get("index") == 1), self.last())
        self.run_speak(["--stop"])
        self.assertTrue(self.wait_for(lambda: not os.path.exists("/proc/%d" % pid)))
        os.remove(os.path.join(self.out, "piper.in"))
        return slow

    def test_the_player_remembers_the_text_and_where_it_is(self):
        self.run_speak(["Eins. Zwei.\nDrei"])
        self.assertTrue(self.wait_for(lambda: self.last() == {"parts": ["Eins.", "Zwei.", "Drei"], "index": 3, "heard": 2}),
                        self.last())

    def test_parts_without_letters_are_not_read(self):
        self.assertEqual(speak.text_parts("Fertig.\n✅\n— !\nWeiter 2."), ["Fertig.", "Weiter 2."])

    def test_go_on_reads_from_the_sentence_that_was_stopped(self):
        slow = self.stopped_at_the_second()
        r = self.command("Lies weiter vor.", RB_SPEAK_PIPER_PYTHON=slow)
        self.assertEqual(json.loads(r.stdout), {"decision": "block", "reason": "Ich lese weiter."})
        self.assertTrue(self.wait_for(lambda: self.out_file("piper.in") == "Zwei. Drei."), self.out_file("piper.in"))
        self.assertTrue(self.wait_for(lambda: (self.last() or {}).get("index") == 3))

    def test_repeat_the_last_sentence_and_go_on_after_it(self):
        slow = self.stopped_at_the_second()
        r = self.command("Wiederhole den letzten Satz", RB_SPEAK_PIPER_PYTHON=slow)
        self.assertEqual(json.loads(r.stdout)["reason"], "Ich wiederhole den letzten Satz.")
        self.assertTrue(self.wait_for(lambda: (self.last() or {}).get("index") == 2), self.last())
        self.assertEqual(self.out_file("piper.in"), "Zwei.")
        os.remove(os.path.join(self.out, "piper.in"))
        self.command("Wiederhole den letzten Satz", RB_SPEAK_PIPER_PYTHON=slow)   # again the same, not the next one
        self.assertTrue(self.wait_for(lambda: self.out_file("piper.in") == "Zwei."), self.out_file("piper.in"))
        self.assertTrue(self.wait_for(lambda: os.listdir(os.path.join(self.bridge, "speak-queue")) == []))
        self.command("Fahre mit dem Vorlesen fort", RB_SPEAK_PIPER_PYTHON=slow)
        self.assertTrue(self.wait_for(lambda: self.out_file("piper.in") == "Drei."), self.out_file("piper.in"))

    def test_repeat_comes_at_once_and_the_waiting_texts_after_it(self):
        slow = self.piper_stub("piper-slow", '[ "$line" = Drei. ] && [ -n "${SLOW_THREE:-}" ] && sleep 30')
        self.run_speak(["Eins. Zwei. Drei."], RB_SPEAK_PIPER_PYTHON=slow, SLOW_THREE="1")
        pid = self.player_pid()
        self.assertTrue(self.wait_for(lambda: (self.last() or {}).get("heard") == 1), self.last())
        piper = self.piper_stub("piper-all", 'printf "%s\\n" "$line" >> "$OUT/piper.all"')
        self.run_speak(["Der Plan."], RB_SPEAK_PIPER_PYTHON=piper)   # waits behind the text that is read
        time.sleep(1.2)   # older than the time a text may wait: the repeat counts from when it was said
        r = self.command("Wiederhole den letzten Satz", RB_SPEAK_PIPER_PYTHON=piper, RB_SPEAK_MAX_WAIT="1")
        self.assertEqual(json.loads(r.stdout)["reason"], "Ich wiederhole den letzten Satz.")
        self.assertTrue(self.wait_for(lambda: not os.path.exists("/proc/%d" % pid)), "der alte Text liest noch")
        self.assertTrue(self.wait_for(lambda: self.out_file("piper.all") == "Zwei.\nDer Plan.\n"), self.out_file("piper.all"))
        self.assertFalse(os.path.exists(os.path.join(self.bridge, "speak-stopped")), "die Warteschlange wurde gestoppt")

    def test_a_repeat_does_not_end_a_text_that_began_after_its_own(self):
        # speak-last is of a player that ended; another text began to read since: it reads on, the repeat follows it
        with open(os.path.join(self.bridge, "speak-last"), "w") as fh:
            json.dump({"parts": ["Eins.", "Zwei."], "index": 2, "heard": 1, "player": 1}, fh)
        self.run_speak(["Neu."], SLOW="1")
        pid = self.player_pid()
        self.assertTrue(self.wait_for(lambda: self.out_file("piper.in") == "Neu."))
        piper = self.piper_stub("piper-all", 'printf "%s\\n" "$line" >> "$OUT/piper.all"')
        self.command("Wiederhole den letzten Satz", RB_SPEAK_PIPER_PYTHON=piper)
        time.sleep(0.5)
        self.assertTrue(os.path.exists("/proc/%d" % pid), "der neue Text wurde beendet")
        self.assertIsNone(self.out_file("piper.all"), "die Wiederholung spricht gleichzeitig")
        os.killpg(pid, 15)   # the new text is done
        self.assertTrue(self.wait_for(lambda: self.out_file("piper.all") == "Zwei.\n"), self.out_file("piper.all"))

    def test_repeat_the_whole_text(self):
        self.stopped_at_the_second()
        r = self.command("Wiederhole den Text noch mal.")
        self.assertEqual(json.loads(r.stdout)["reason"], "Ich wiederhole den Text.")
        self.assertTrue(self.wait_for(lambda: self.out_file("piper.in") == "Eins. Zwei. Drei."), self.out_file("piper.in"))

    def test_go_on_after_the_end_and_without_a_text_reads_nothing(self):
        r = self.command("Lies den Text weiter")
        self.assertEqual(json.loads(r.stdout)["reason"], "Es gibt keinen Text, der vorgelesen wurde.")
        self.run_speak(["Fertig."])
        self.assertTrue(self.wait_for(lambda: (self.last() or {}).get("index") == 1))
        os.remove(os.path.join(self.out, "piper.in"))
        r = self.command("Lies den Text weiter")
        self.assertEqual(json.loads(r.stdout)["reason"], "Der letzte Text ist zu Ende gelesen.")
        self.assertFalse(os.path.exists(os.path.join(self.bridge, "speak-stopped")), "ein Hinweis stoppt nichts")
        time.sleep(0.5)
        self.assertIsNone(self.out_file("piper.in"))

    def test_a_broken_or_linked_speak_last_counts_as_none(self):
        last = os.path.join(self.bridge, "speak-last")
        other = os.path.join(self.tmp.name, "anderswo.json")
        with open(other, "w") as fh:
            json.dump({"parts": ["Fremd."], "index": 0, "heard": 0}, fh)
        os.symlink(other, last)
        for content in (None, '{"parts": ["Eins."], "index": 5, "heard": 0}', '{"parts": ["Eins."], "index": 0, "heard": 1}',
                        '{"parts": [1], "index": 0, "heard": 0}', "kein json"):
            if content is not None:
                os.remove(last)
                with open(last, "w") as fh:
                    fh.write(content)
            r = self.command("Wiederhole den Text nochmal")
            self.assertEqual(json.loads(r.stdout)["reason"], "Es gibt keinen Text, der vorgelesen wurde.", content)

    def test_a_spoken_stop_works_also_when_reading_is_off(self):
        open(os.path.join(self.bridge, "speak-off"), "w").close()
        self.assertEqual(json.loads(self.command("Hör auf zu reden").stdout)["decision"], "block")
        self.assertTrue(os.path.exists(os.path.join(self.bridge, "speak-stopped")))

    def test_a_stop_right_after_the_hook_ends_the_player(self):
        # a stop that comes while the player is still starting (the long press on Home right after an answer)
        self.run_speak(["--hook"], json.dumps({"last_assistant_message": "Hallo"}), SLOW="1")
        self.run_speak(["--stop"])
        self.assertTrue(self.wait_for(lambda: os.listdir(os.path.join(self.bridge, "speak-queue")) == []),
                        "der Abspieler läuft noch")
        self.assertFalse(os.path.exists(self.pidfile()))

    def queued(self):
        """An old answer that is being read (piper hangs) and a new one behind it; the pid of the old player."""
        self.run_speak(["--hook"], json.dumps({"last_assistant_message": "alt"}), SLOW="1")
        old = self.player_pid()
        self.assertTrue(self.wait_for(lambda: self.out_file("piper.in") == "alt"))
        self.run_speak(["--hook"], json.dumps({"last_assistant_message": "neu"}))
        self.assertTrue(self.wait_for(lambda: len(os.listdir(os.path.join(self.bridge, "speak-queue"))) == 2))
        return old

    def test_new_answer_waits_for_the_old_one(self):
        old = self.queued()
        time.sleep(0.5)
        self.assertEqual((self.out_file("piper.in"), self.player_pid()), ("alt", old), "die neue Antwort unterbricht die alte")
        os.killpg(old, 15)   # the old one is done (not a stop: no speak-stopped)
        self.assertTrue(self.wait_for(lambda: self.out_file("piper.in") == "neu"))
        self.assertTrue(self.wait_for(lambda: os.listdir(os.path.join(self.bridge, "speak-queue")) == []))

    def test_stop_ends_the_waiting_ones_too(self):
        old = self.queued()
        self.run_speak(["--stop"])
        self.assertTrue(self.wait_for(lambda: not os.path.exists("/proc/%d" % old)))
        self.assertTrue(self.wait_for(lambda: os.listdir(os.path.join(self.bridge, "speak-queue")) == []))
        time.sleep(0.3)
        self.assertEqual(self.out_file("piper.in"), "alt")

    def test_a_second_stop_does_not_cut_off_the_end_of_a_player(self):
        # the second signal comes while the player removes speak.pid, before its ticket
        player = """
import importlib.util, os, signal, sys
spec = importlib.util.spec_from_file_location("speak", sys.argv[1])
speak = importlib.util.module_from_spec(spec)
spec.loader.exec_module(speak)
os.makedirs(speak.QUEUE)
open(os.path.join(speak.QUEUE, "1.%d" % os.getpid()), "w").close()
remove = os.remove

def remove_after_stop(path):
    os.kill(os.getpid(), signal.SIGTERM)
    remove(path)

speak.wait_turn = lambda *_: speak.write_pidfile(os.getpid())   # and nothing to read
os.remove = remove_after_stop
speak.run("1", "0")
"""
        job = json.dumps({"parts": ["Hallo."], "first": 0, "end": 1, "since": 1, "after": 0})
        r = subprocess.run([sys.executable, "-I", "-c", player, SPEAK], input=job.encode(), env=self.env(), capture_output=True, timeout=20)
        self.assertEqual((r.returncode, r.stderr), (0, b""))
        self.assertEqual((os.listdir(os.path.join(self.bridge, "speak-queue")), os.path.exists(self.pidfile())), ([], False))

    def test_a_ticket_of_a_dead_player_is_skipped_and_goes(self):
        dead = subprocess.Popen(["true"])
        dead.wait()
        queue = os.path.join(self.bridge, "speak-queue")
        os.makedirs(queue)
        stale = os.path.join(queue, "%020d.%d" % (1, dead.pid))
        open(stale, "w").close()
        self.run_speak(["Hallo."])
        self.assertTrue(self.wait_for(lambda: self.out_file("piper.in") == "Hallo."))
        self.assertFalse(os.path.exists(stale))

    def test_stop_leaves_a_foreign_process_alone(self):
        other = subprocess.Popen(["sleep", "30"], start_new_session=True)
        self.pids.append(other.pid)
        with open(self.pidfile(), "w") as fh:
            fh.write("%d\n" % other.pid)
        self.run_speak(["--stop"])
        time.sleep(0.3)
        self.assertIsNone(other.poll(), "ein fremder Prozess wurde beendet")
        other.kill()
        other.wait()

    CALL = ("c1", "assistant", [{"type": "tool_use", "id": "toolu_1", "name": "Bash", "input": {}}])

    def write_transcript(self, *entries, mode="a"):
        path = os.path.join(self.tmp.name, "session.jsonl")
        with open(path, mode) as fh:
            for uuid, kind, content in entries:
                fh.write(json.dumps({"type": kind, "uuid": uuid, "message": {"content": content}}) + "\n")
        return json.dumps({"transcript_path": path, "tool_use_id": "toolu_1"})

    def transcript(self, *entries):
        """The input of the hook for the call after the entries, which is in the transcript already."""
        with open(os.path.join(self.tmp.name, "session.jsonl"), "w") as fh:
            fh.write('{"kaputt\n')
        return self.write_transcript(*entries, self.CALL)

    def test_progress_reads_the_newest_note_once(self):
        data = self.transcript(("u1", "user", "Mach mal"),
                               ("a1", "assistant", [{"type": "text", "text": "Ich lese **zuerst** den Code."}]),
                               ("a2", "assistant", [{"type": "tool_use", "name": "Bash", "input": {}}]),
                               ("t1", "user", [{"type": "tool_result", "content": "ok"}]),
                               ("a3", "assistant", [{"type": "tool_use", "name": "Bash", "input": {}}]))
        self.assertEqual(self.run_speak(["--progress"], data).returncode, 0)
        self.assertTrue(self.wait_for(lambda: self.out_file("play.in") == "RAW"))
        self.assertEqual(self.out_file("piper.in"), "Ich lese zuerst den Code.")
        os.remove(os.path.join(self.out, "piper.in"))
        self.run_speak(["--progress"], data)
        time.sleep(0.5)
        self.assertIsNone(self.out_file("piper.in"), "derselbe Zwischenstand zweimal gelesen")

    def test_progress_reads_a_note_that_claude_code_keeps_as_narration(self):
        # Claude Code keeps some notes between tool calls as a thinking block with text, its signature names it narration;
        # real thinking has no text there and is never read
        narration = "CAQSiQgKEQgUGAI4AUIJbmFycmF0aW9uEgxhsa5JGa0j1VqCqckaDIFpWvhaTz3oYCMN5CIwjfcXCauj"
        thinking = "CAQSyBIKEAgUGAI4AUIIdGhpbmtpbmcSDDD0NebWhcQGsJ503xoMnJ/su8W/CC+obNR7IjC14yjPnkiO"
        data = self.transcript(("u1", "user", "Mach mal"),
                               ("a1", "assistant", [{"type": "thinking", "thinking": "", "signature": thinking}]),
                               ("a2", "assistant", [{"type": "thinking", "thinking": "Ich sehe nach.",
                                                     "signature": narration}]),
                               ("a3", "assistant", [{"type": "tool_use", "name": "Bash", "input": {}}]))
        self.run_speak(["--progress"], data)
        self.assertTrue(self.wait_for(lambda: self.out_file("piper.in") is not None))
        self.assertEqual(self.out_file("piper.in"), "Ich sehe nach.")
        self.assertFalse(speak.narration({"type": "thinking", "thinking": "Geheimes Denken", "signature": thinking}))
        self.assertFalse(speak.narration({"type": "thinking", "thinking": "Text", "signature": "kein base64!"}))

    def test_parallel_progress_hooks_read_the_note_once(self):
        piper = self.piper_stub("piper-count", 'echo x >> "$OUT/piper.count"')
        data = self.transcript(("a1", "assistant", [{"type": "text", "text": "Einmal."}]))
        procs = [subprocess.Popen([sys.executable, "-I", SPEAK, "--progress"], stdin=subprocess.PIPE,
                                  env=self.env(RB_SPEAK_PIPER_PYTHON=piper)) for _ in range(4)]
        for p in procs:
            p.communicate(data.encode(), timeout=20)
        self.assertTrue(self.wait_for(lambda: self.out_file("piper.count") is not None))
        time.sleep(0.5)
        self.assertEqual(self.out_file("piper.count"), "x\n")

    def test_progress_without_its_memory_logs_and_reads_nothing(self):
        os.makedirs(os.path.join(self.bridge, "speak-progress"))
        self.run_speak(["--progress"], self.transcript(("a1", "assistant", [{"type": "text", "text": "Nichts."}])))
        time.sleep(0.5)
        self.assertIsNone(self.out_file("piper.in"))
        self.assertIn("Zwischenstand nicht vorgelesen", self.read_log())

    def test_progress_ends_before_its_tool_call_is_written(self):
        # Claude Code writes the note and the call only when the hook and its output have ended (run_speak waits for both)
        data = self.write_transcript(("u1", "user", "Mach mal"))
        self.assertEqual(self.run_speak(["--progress"], data).returncode, 0)
        time.sleep(0.5)
        self.assertIsNone(self.out_file("piper.in"))
        with open(json.loads(data)["transcript_path"], "a") as fh:   # a line that names the call comes before the note
            fh.write('{"type": "call-started", "toolUseId": "toolu_1"}\n')
        time.sleep(0.5)
        self.write_transcript(("a1", "assistant", [{"type": "text", "text": "Spät."}]), self.CALL)
        self.assertTrue(self.wait_for(lambda: self.out_file("piper.in") == "Spät."))

    def test_progress_waits_for_its_call_until_the_next_prompt(self):
        # another call can be written first while a slow hook holds this one; Claude Code never writes some calls of its own
        data = self.write_transcript(("a1", "assistant", [{"type": "text", "text": "Alt."}]))
        self.run_speak(["--progress"], data)
        later = [{"type": "assistant", "message": {"content": [{"type": "tool_use", "id": "toolu_2", "name": "Read"}]}},
                 {"type": "user", "message": {"content": [{"type": "tool_result", "tool_use_id": "toolu_2"}]}},
                 {"type": "user", "message": {"content": "Neue Frage"}}]
        for entry in later:
            self.assertFalse(self.logged("nicht im Sitzungsprotokoll"))
            with open(json.loads(data)["transcript_path"], "a") as fh:
                fh.write(json.dumps(dict(entry, timestamp="2999-01-01T00:00:00.000Z")) + "\n")
            time.sleep(0.5)
        self.assertTrue(self.wait_for(lambda: self.logged("nicht im Sitzungsprotokoll")))
        self.assertIsNone(self.out_file("piper.in"))

    def test_progress_reads_nothing_that_comes_after_its_call(self):
        self.transcript(("a1", "assistant", [{"type": "text", "text": "Vorher."}]))
        data = self.write_transcript(("t1", "user", [{"type": "tool_result", "tool_use_id": "toolu_1", "content": "ok"}]),
                                     ("a2", "assistant", [{"type": "text", "text": "Die Antwort."}]))   # the Stop hook reads it
        self.run_speak(["--progress"], data)
        self.assertTrue(self.wait_for(lambda: self.out_file("piper.in") == "Vorher."))

    def test_progress_in_a_subagent_reads_nothing(self):
        data = json.loads(self.transcript(("a1", "assistant", [{"type": "text", "text": "Schon gelesen."}])))
        self.run_speak(["--progress"], json.dumps(dict(data, agent_id="agent-1")))
        time.sleep(0.5)
        self.assertIsNone(self.out_file("piper.in"))

    def test_a_stop_while_progress_waits_cancels_it(self):
        data = self.write_transcript(("a1", "assistant", [{"type": "text", "text": "Zu spät."}]))
        self.run_speak(["--progress"], data)
        self.run_speak(["--stop"])   # push to talk or the widget "Stopp" while it waits
        self.write_transcript(self.CALL)
        self.assertTrue(self.wait_for(lambda: self.logged("nicht gelesen, gestoppt")))
        self.assertIsNone(self.out_file("piper.in"))
        with open(os.path.join(self.bridge, "speak-progress")) as fh:
            self.assertEqual(fh.read(), "a1\n")

    def test_progress_does_not_write_through_a_link(self):
        target = os.path.join(self.tmp.name, "wertvoll")
        with open(target, "w") as fh:
            fh.write("wertvoll")
        os.symlink(target, os.path.join(self.bridge, "speak-progress"))
        os.symlink(target, os.path.join(self.bridge, "speak-stopped"))
        self.run_speak(["--progress"], self.transcript(("a1", "assistant", [{"type": "text", "text": "Nichts."}])))
        self.run_speak(["--stop"])
        time.sleep(0.5)
        with open(target) as fh:
            self.assertEqual(fh.read(), "wertvoll")
        self.assertIsNone(self.out_file("piper.in"))

    def fake_recorder(self):
        """A recorder of Claude Code in a fake /proc; RB_SPEAK_PROC for the player, and the directory that ends it."""
        proc_dir = os.path.join(self.tmp.name, "proc")
        os.makedirs(os.path.join(proc_dir, "4711"))
        with open(os.path.join(proc_dir, "4711", "cmdline"), "wb") as fh:
            fh.write(b"/usr/bin/rec\0-q\0--buffer\0" + b"1024\0-t\0raw\0-")
        return {"RB_SPEAK_PROC": proc_dir}, os.path.join(proc_dir, "4711")

    def test_a_recorder_the_daemon_no_longer_counts_does_not_pause(self):
        env, rec = self.fake_recorder()
        with open(os.path.join(rec, "stat"), "w") as fh:
            fh.write("4711 (rec) S" + " 0" * 18 + " 98765 0 0\n")
        stale = os.path.join(self.bridge, "rec-stale")
        with open(stale, "w") as fh:
            fh.write("4711 11111\n")   # the same pid, but another process (an earlier recorder): still a recording
        self.run_speak(["--hook"], json.dumps({"last_assistant_message": "Trotzdem."}), **env)
        time.sleep(0.5)
        self.assertIsNone(self.out_file("piper.in"))
        with open(stale, "w") as fh:
            fh.write("4711 98765\n")
        self.assertTrue(self.wait_for(lambda: self.out_file("piper.in") == "Trotzdem."))

    def test_a_text_that_waits_too_long_is_dropped(self):
        # a recording that does not end (Claude Code left it running): the answer is out of date when it could be read
        env, rec = self.fake_recorder()
        self.run_speak(["--hook"], json.dumps({"last_assistant_message": "Alt."}), RB_SPEAK_MAX_WAIT="1", **env)
        self.assertTrue(self.wait_for(lambda: os.listdir(os.path.join(self.bridge, "speak-queue")) == []),
                        "der Text wartet noch")
        self.assertIsNone(self.out_file("piper.in"))
        self.assertIn("Text verworfen: wartete länger als 1 s", self.read_log())

    def test_answers_during_a_recording_are_read_afterwards_in_order(self):
        env, rec = self.fake_recorder()
        piper = self.piper_stub("piper-all", 'printf "%s\\n" "$line" >> "$OUT/piper.all"')
        self.run_speak(["--progress"], self.transcript(("a1", "assistant", [{"type": "text", "text": "Erst."}])),
                       RB_SPEAK_PIPER_PYTHON=piper, **env)
        queue = os.path.join(self.bridge, "speak-queue")
        self.assertTrue(self.wait_for(lambda: os.path.isdir(queue) and os.listdir(queue)))   # it works in the background
        self.run_speak(["--hook"], json.dumps({"last_assistant_message": "Dann."}), RB_SPEAK_PIPER_PYTHON=piper, **env)
        time.sleep(0.5)
        self.assertIsNone(self.out_file("piper.all"))
        shutil.rmtree(rec)   # the recording is over
        self.assertTrue(self.wait_for(lambda: self.out_file("piper.all") == "Erst.\nDann.\n"))

    def test_reading_pauses_while_the_microphone_is_on_and_goes_on(self):
        piper = self.piper_stub("piper-long", ":", r"printf '\0\2\200\0'; head -c 163840 /dev/zero")
        # play takes a piece every 0.05 s, as a speaker would
        play = self.stub("play-paced", 'exec python3 -c \'import os, sys, time\n'
                                        'out = open(os.environ["OUT"] + "/play.in", "ab", 0)\n'
                                        'while True:\n'
                                        '    data = sys.stdin.buffer.read1(4096)\n'
                                        '    if not data:\n'
                                        '        break\n'
                                        '    out.write(data)\n'
                                        '    time.sleep(0.05)\'\n')
        self.run_speak(["Lang."], RB_SPEAK_PIPER_PYTHON=piper, RB_SPEAK_PLAY=play)
        size = lambda: len(self.out_file("play.in") or "")
        self.assertTrue(self.wait_for(lambda: size() >= 8192))
        hold = os.path.join(self.bridge, "speak-hold")
        open(hold, "w").close()   # ptt start
        time.sleep(0.5)
        held = size()
        time.sleep(0.5)
        self.assertEqual(size(), held, "es liest weiter, obwohl das Mikrofon gleich angeht")
        self.assertLess(held, 40 * 4096)
        os.remove(hold)
        self.assertTrue(self.wait_for(lambda: size() == 40 * 4096), "es geht nach der Pause nicht weiter")

    def test_a_hold_without_a_recording_ends_after_a_few_seconds(self):
        open(os.path.join(self.bridge, "speak-hold"), "w").close()
        self.run_speak(["Gleich."])
        time.sleep(1)
        self.assertIsNone(self.out_file("piper.in"))
        self.assertTrue(self.wait_for(lambda: self.out_file("piper.in") == "Gleich.", 6))

    def test_a_waiting_text_starts_only_after_the_recording(self):
        env, rec = self.fake_recorder()
        self.run_speak(["Danach."], **env)
        time.sleep(0.5)
        self.assertIsNone(self.out_file("piper.in"))
        shutil.rmtree(rec)   # the recording is over
        self.assertTrue(self.wait_for(lambda: self.out_file("piper.in") == "Danach."))

    def test_progress_with_speak_first_reads_the_short_version(self):
        open(os.path.join(self.bridge, "speak-first"), "w").close()
        self.run_speak(["--progress"], self.transcript(("a1", "assistant", [{"type": "text", "text": "Jetzt die Tests.\nDanach mehr."}])))
        self.assertTrue(self.wait_for(lambda: self.out_file("piper.in") == "Jetzt die Tests."))

    def test_a_plan_is_read_whole_after_its_note(self):
        open(os.path.join(self.bridge, "speak-first"), "w").close()
        piper = self.piper_stub("piper-all", 'printf "%s\\n" "$line" >> "$OUT/piper.all"')
        data = json.loads(self.transcript(("a1", "assistant", [{"type": "text", "text": "Der Plan steht.\nDetails."}])))
        data.update(tool_name="ExitPlanMode",
                    tool_input={"plan": "# Plan\n\nErst dies.\n\n- Dann das.\n\n```\ncode\n```\nZuletzt mit `test_x.sh` prüfen."})
        self.run_speak(["--progress"], json.dumps(data), RB_SPEAK_PIPER_PYTHON=piper)
        self.assertTrue(self.wait_for(lambda: (self.out_file("piper.all") or "").endswith("prüfen.\n")),
                        self.out_file("piper.all"))
        self.assertEqual(self.out_file("piper.all"), "Der Plan steht.\nPlan\nErst dies.\nDann das.\nZuletzt mit prüfen.\n")

    def test_a_plan_does_not_wait_long_for_its_call(self):
        data = json.loads(self.write_transcript(("u1", "user", "Plane das")))
        data.update(tool_name="ExitPlanMode", tool_input={"plan": "Erst dies."})
        self.run_speak(["--progress"], json.dumps(data))
        self.assertTrue(self.wait_for(lambda: self.out_file("piper.in") == "Erst dies."))

    def test_another_tool_reads_no_plan(self):
        data = json.loads(self.transcript(("u1", "user", "Frage")))
        data.update(tool_name="Bash", tool_input={"plan": "Kein Plan."})
        self.run_speak(["--progress"], json.dumps(data))
        time.sleep(0.5)
        self.assertIsNone(self.out_file("piper.in"))

    def test_progress_says_nothing_before_a_note_in_this_turn(self):
        data = self.transcript(("a1", "assistant", [{"type": "text", "text": "Alte Antwort."}]),
                               ("u1", "user", "Neue Frage"),
                               ("a2", "assistant", [{"type": "tool_use", "name": "Bash", "input": {}}]))
        self.run_speak(["--progress"], data)
        self.run_speak(["--progress"], json.dumps({"transcript_path": "/gibt/es/nicht", "tool_use_id": "toolu_1"}))
        self.run_speak(["--progress"], "kein json")
        time.sleep(0.5)
        self.assertIsNone(self.out_file("piper.in"))
        self.assertIn("Sitzungsprotokoll nicht lesbar", self.read_log())

    def test_progress_switch_off_reads_nothing(self):
        open(os.path.join(self.bridge, "speak-off"), "w").close()
        self.run_speak(["--progress"], self.transcript(("a1", "assistant", [{"type": "text", "text": "Still."}])))
        time.sleep(0.5)
        self.assertIsNone(self.out_file("piper.in"))


if __name__ == "__main__":
    unittest.main()
