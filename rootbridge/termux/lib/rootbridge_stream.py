"""rootbridge_stream - the conversations and the work folders of a backup (rootbridge backup|restore --chats --work; rootbridge-backup.py).

They are too big for the archives that rootbridge-backup.py keeps in memory: each agent has a file of its own for each kind,
<kind>-<agent>.enc beside a.tgz, written and read in one stream. rootbridge-big-files.py in the guest packs and unpacks (as the
agent), openssl encrypts. The file is MAGIC, a salt, then frames: a letter, a length, the data, and an HMAC-SHA256 over the number of
the frame and all of it, with a key derived from the password. H is the first one (what it is, when, how much), D the encrypted data,
E the end. So whoever cannot know the password cannot change, swap or cut off anything unnoticed, and nothing is used before it was
checked, although other apps can write to the folder.
"""
import hashlib
import hmac
import json
import os
import struct
import subprocess
import sys
import threading
import time

MAGIC = b"RBSTREAM1\n"
NAMES = {"chats": "Gespräche", "work": "Arbeitsordner"}
AGENTS = ("claude", "codex", "opencode")
HELPER = ["python3", "-I", "/usr/local/lib/termux-rootbridge/rootbridge-big-files.py"]
DONE = b".rootbridge-fertig"   # as in the helper, and the length of its trailer
TRAILER = 64
BLOCK = 1 << 18
ROUNDS = 200000


class Failed(Exception):
    pass


class Locked(Failed):
    """No password that is known opens the file."""


def human(size):
    return ("%.1f GB" % (size / 1e9) if size >= 1e9 else "%d MB" % (size / 1e6 + 0.5)).replace(".", ",")


def free_space(path):
    st = os.statvfs(path)
    return st.f_bavail * st.f_frsize


class Seal:
    """The key of one file, and the HMAC of its frames in their order."""

    def __init__(self, pw, salt):
        self.pw = pw
        self.key = hashlib.pbkdf2_hmac("sha256", pw.encode(), b"rootbridge-stream" + salt, ROUNDS)
        self.number = 0

    def of(self, letter, data):
        mac = hmac.new(self.key, struct.pack(">QcI", self.number, letter, len(data)) + data, hashlib.sha256).digest()
        self.number += 1
        return mac


def write_frame(fh, seal, letter, data):
    fh.write(struct.pack(">cI", letter, len(data)) + data + seal.of(letter, data))


def read_frame(fh, seal):
    head = fh.read(5)
    letter, length = struct.unpack(">cI", head) if len(head) == 5 else (b"", 0)
    if length > 2 * BLOCK:
        letter = b""
    data = fh.read(length) if letter else b""
    if not letter or not hmac.compare_digest(fh.read(32), seal.of(letter, data)):
        raise Failed("beschädigt, abgeschnitten oder verändert")
    return letter, data


class Store:
    """What a backup or a restore of this kind needs to know: the folder, the password, how a command gets into the guest (command: the
    words before the agent), the separated agents (none: all are in one guest), what rootbridge-big-files.py has to know
    (rules: the home in the guest, the exclude lines), openssl's words, and how to ask for another password ("": there is none)."""

    def __init__(self, folder, pw, command, separated, rules, openssl, say, ask=lambda prompt: ""):
        self.folder, self.passwords, self.command, self.separated = folder, [pw], command, separated
        self.rules, self.openssl, self.say, self.ask = json.dumps(rules), openssl, say, ask
        self.live, self.shown = sys.stdout.isatty(), 0

    def progress(self, text=""):
        """How far it is, on one line of the terminal that is written over once a second; "": the line goes away."""
        if self.live and (not text or time.monotonic() - self.shown >= 1):
            self.shown = time.monotonic() if text else 0
            print("\r\033[K" + ("    " + text if text else ""), end="", flush=True)

    def cipher(self, option, pw):
        return subprocess.Popen(self.openssl + [option], env=dict(os.environ, RB_BACKUP_PW=pw), stdin=subprocess.PIPE, stdout=subprocess.PIPE)

    def helper(self, action, kind, agent, *more):
        return self.command + [agent] + HELPER + [action, kind, agent, self.rules, *more]

    def answer(self, output, agent):
        """What the helper says in its last line: DONE and JSON (its exit status may be the one of su)."""
        line = next((l for l in reversed(output.splitlines()) if l.startswith(DONE + b" ")), None)
        if line is None:
            raise Failed("%s: der Helfer im Gast hat es nicht geschafft; steht darüber kein Grund, fehlt er dort: bash install.sh, mit "
                         "getrennten Agenten auch rootbridge update guest" % agent)
        return json.loads(line[len(DONE):])

    # --- backup

    def save(self, kinds):
        for kind in kinds:
            # without separation there is one work folder: it counts as Claude's, who takes it over in a separation
            here = self.separated or (AGENTS if kind == "chats" else AGENTS[:1])
            for agent in here:
                self.save_one(kind, agent)
            for agent in AGENTS:   # of a time with other agents: not renewed, so it would bring back what was deleted since
                if agent not in here:
                    self.set_aside(kind, agent)

    def set_aside(self, kind, agent):
        """The earlier file does not count any more. It stays, it may be the only copy."""
        name = "%s-%s.enc" % (kind, agent)
        path = os.path.join(self.folder, name)
        if not os.path.lexists(path):
            return
        kept, number = name + ".vorher", 1
        while os.path.lexists(os.path.join(self.folder, kept)):
            number += 1
            kept = "%s.vorher%d" % (name, number)
        try:
            os.rename(path, os.path.join(self.folder, kept))
        except OSError as e:
            raise Failed("%s: ließ sich nicht umbenennen (%s)" % (name, e.strerror)) from e
        self.say("  %s ist von früher und zählt nicht mehr: heißt jetzt %s" % (name, kept))

    def save_one(self, kind, agent):
        what = "%s von %s" % (NAMES[kind], agent)
        size = self.answer(subprocess.run(self.helper("size", kind, agent), stdin=subprocess.DEVNULL, stdout=subprocess.PIPE).stdout, agent)
        name = "%s-%s.enc" % (kind, agent)
        if not size["files"]:
            self.say("  %s: nichts da" % what)
            self.set_aside(kind, agent)
            return
        self.say("  %s: %d Dateien, %s ..." % (what, size["files"], human(size["bytes"])))
        if free_space(self.folder) < size["bytes"]:
            self.say("  Frei sind nur %s: es könnte nicht reichen. Dann bleibt die bisherige Datei." % human(free_space(self.folder)))
        fdir = os.open(self.folder, os.O_RDONLY | os.O_DIRECTORY)
        try:
            try:
                os.unlink(name + ".neu", dir_fd=fdir)   # of a run that was killed
            except FileNotFoundError:
                pass
            fd = os.open(name + ".neu", os.O_WRONLY | os.O_CREAT | os.O_EXCL | os.O_NOFOLLOW, 0o600, dir_fd=fdir)
            try:
                with os.fdopen(fd, "wb") as fh:
                    self.write(fh, kind, agent, size)
                    fh.flush()
                    os.fsync(fh.fileno())
                os.replace(name + ".neu", name, src_dir_fd=fdir, dst_dir_fd=fdir)
            except BaseException:
                os.unlink(name + ".neu", dir_fd=fdir)
                raise
        except OSError as e:
            raise Failed("%s: nicht gesichert (%s); eine frühere Datei ist unverändert" % (what, e.strerror)) from e
        finally:
            os.close(fdir)

    def write(self, fh, kind, agent, size):
        salt = os.urandom(16)
        seal = Seal(self.passwords[0], salt)
        fh.write(MAGIC + salt)
        shared = kind == "work" and not self.separated
        write_frame(fh, seal, b"H", json.dumps({"kind": kind, "agent": agent, "shared": shared, "time": int(time.time()), **size}).encode())
        source = subprocess.Popen(self.helper("save", kind, agent), stdin=subprocess.DEVNULL, stdout=subprocess.PIPE)
        cipher = self.cipher("-salt", seal.pw)
        ends = []   # the last bytes of the helper, when all of it arrived
        begun = time.monotonic()

        def feed():
            held, start = b"", b""
            try:
                with cipher.stdin:
                    while True:
                        data = source.stdout.read1(BLOCK)
                        if not data:
                            break
                        held += data
                        start = start or held[:2]
                        cipher.stdin.write(held[:-TRAILER])
                        held = held[-TRAILER:]
                if start == b"\x1f\x8b":   # gzip, and nothing that another program wrote before it
                    ends.append(held)
            except OSError:   # openssl is gone: its exit status tells
                pass
        feeder = threading.Thread(target=feed)
        feeder.start()
        try:
            while True:
                data = cipher.stdout.read(BLOCK)
                if not data:
                    break
                write_frame(fh, seal, b"D", data)
                self.progress("%s gepackt, seit %d:%02d Minuten" % (human(fh.tell()), *divmod(int(time.monotonic() - begun), 60)))
            feeder.join()
            if cipher.wait() != 0 or not ends or ends[0].strip() != DONE:
                raise Failed("%s von %s: nicht vollständig gelesen, nichts gesichert; eine frühere Datei ist unverändert" % (NAMES[kind], agent))
            write_frame(fh, seal, b"E", b"")
        finally:
            self.progress()
            for process in (source, cipher):
                if process.poll() is None:
                    process.kill()
            feeder.join()
            for process in (source, cipher):
                process.stdout.close()
                process.wait()

    # --- restore

    def open(self, name):
        """The file and its seal after the first frame, and what that one says."""
        fh = open(os.open(os.path.join(self.folder, name), os.O_RDONLY | os.O_NOFOLLOW), "rb")
        try:
            if fh.read(len(MAGIC)) != MAGIC:
                raise Failed("keine Datei von rootbridge backup")
            salt = fh.read(16)
            for pw in self.passwords:
                fh.seek(len(MAGIC) + len(salt))
                seal = Seal(pw, salt)
                try:
                    letter, data = read_frame(fh, seal)
                    break
                except Failed:
                    pass
            else:
                raise Locked("ein anderes Passwort, oder die Datei ist beschädigt")
            head = json.loads(data)
            if letter != b"H" or name != "%s-%s.enc" % (head["kind"], head["agent"]):
                raise Failed("die Datei trägt den Namen einer anderen")
            return fh, seal, head
        except BaseException:
            fh.close()
            raise

    def unlock(self, name):
        """open(); a file that a later backup left as it was may have an earlier password: asks for it."""
        for _ in range(3):
            try:
                return self.open(name)
            except Locked:
                earlier = self.ask("  %s hat ein anderes Passwort. Ist es ein früheres, gib es ein (leer: überspringen): " % name)
                if not earlier:
                    raise
                self.passwords.append(earlier)
        return self.open(name)

    def there(self, kinds):
        """{kind: the agents that have a file in the folder}, only kinds with one."""
        found = {kind: [a for a in AGENTS if os.path.isfile(os.path.join(self.folder, "%s-%s.enc" % (kind, a)))] for kind in kinds}
        return {kind: agents for kind, agents in found.items() if agents}

    def receiver(self, agent, head, confirm):
        """Who gets the files of agent; None when nobody here does. The work folder of a guest without separation was everybody's."""
        if not self.separated or agent in self.separated:
            return agent
        if len(self.separated) == 1:
            return self.separated[0]
        return next((a for a in self.separated if confirm("Der gemeinsame Arbeitsordner: soll %s ihn bekommen?" % a, True)), None)

    def load(self, kinds, wanted, confirm):
        """Asks for each kind; returns True when all that was wanted came back (wanted: the kinds were asked for by name)."""
        whole = True
        for kind, agents in self.there(kinds).items():
            usable, broken = [], False
            for agent in agents:
                try:
                    fh, _seal, head = self.unlock("%s-%s.enc" % (kind, agent))
                    fh.close()
                except (OSError, ValueError, Failed) as e:
                    self.say("  %s von %s: %s; kommt nicht zurück" % (NAMES[kind], agent, getattr(e, "strerror", None) or e))
                    broken = True
                    continue
                self.say("  %s von %s, vom %s: %d Dateien, %s" % (NAMES[kind], agent, time.strftime("%d.%m.%Y %H:%M", time.localtime(head["time"])),
                                                                 head["files"], human(head["bytes"])))
                if self.separated and agent not in self.separated and not head["shared"]:
                    self.say("    %s läuft hier nicht getrennt: bleibt in der Sicherung" % agent)
                    continue
                usable.append((agent, head))
            if not (usable or broken):
                whole = whole and not wanted
                continue
            if not confirm("%s zurückholen? Was es hier schon gibt, bleibt." % NAMES[kind], True):
                continue
            whole = whole and not broken   # an error only for what was wanted
            mode = "add"
            if usable and kind == "chats" and confirm("Gespräche, die es hier schon gibt, durch die der Sicherung ersetzen? Die bisherigen werden "
                                           "aufgehoben.", False):
                mode = "replace"
            for agent, head in usable:
                to = self.receiver(agent, head, confirm)
                if not to:
                    self.say("  %s: niemand soll ihn bekommen, bleibt in der Sicherung" % NAMES[kind])
                    whole = False
                    continue
                try:
                    self.load_one(kind, agent, to, head, mode)
                except (OSError, ValueError, Failed) as e:
                    self.say("  %s von %s: nicht zurückgeholt (%s); hier ist alles wie vorher" % (NAMES[kind], agent, e))
                    whole = False
        return whole

    def load_one(self, kind, agent, to, head, mode):
        """The file of agent for the agent to."""
        home = os.path.expanduser("~")   # the guests lie on the same storage as the home of Termux
        if free_space(home) < head["bytes"] * 1.05:
            raise Failed("dafür fehlt Platz: frei sind %s" % human(free_space(home)))
        fh, seal, now = self.open("%s-%s.enc" % (kind, agent))
        with fh:
            whole = os.fstat(fh.fileno()).st_size
            if now != head:
                raise Failed("die Datei hat sich inzwischen geändert")
            target = subprocess.Popen(self.helper("load", kind, to, mode), stdin=subprocess.PIPE, stdout=subprocess.PIPE)
            cipher = self.cipher("-d", seal.pw)
            decided, good = threading.Event(), []

            def pass_on():   # all but the end, which the helper needs, until the last frame is checked and openssl content
                held = b""
                try:
                    with target.stdin:
                        while True:
                            data = cipher.stdout.read1(BLOCK)
                            if not data:
                                break
                            held += data
                            target.stdin.write(held[:-TRAILER])
                            held = held[-TRAILER:]
                        decided.wait()
                        if good:
                            target.stdin.write(held)
                except OSError:   # the helper is gone: this ends the loop below
                    cipher.kill()
            passer = threading.Thread(target=pass_on)
            passer.start()
            try:
                while True:
                    letter, data = read_frame(fh, seal)
                    if letter == b"E":
                        break
                    cipher.stdin.write(data)
                    self.progress("%d %% gelesen" % (100 * fh.tell() // whole))
                cipher.stdin.close()
                if cipher.wait() != 0:
                    raise Failed("openssl konnte die Datei nicht entschlüsseln, oder der Helfer im Gast hat aufgehört")
                good.append(True)
                decided.set()
                output = target.stdout.read()
            except BrokenPipeError:
                raise Failed("der Helfer im Gast hat aufgehört") from None
            finally:
                self.progress()
                if not good:
                    cipher.kill()   # the helper misses the end and throws away what it has
                    try:
                        cipher.stdin.close()
                    except BrokenPipeError:
                        pass
                decided.set()
                passer.join()
                target.stdout.close()
                cipher.stdout.close()
                cipher.wait()
                target.wait()
        result = self.answer(output, to)
        text = "  %s von %s%s: %d zurückgeholt" % (NAMES[kind], agent, "" if to == agent else " für %s" % to, result["new"])
        if kind == "work" and result["stayed"]:
            text += "; %d gab es hier schon, die aus der Sicherung liegen im Arbeitsordner unter %s" % (result["stayed"], result["place"])
        else:
            if result["stayed"]:
                text += ", %d gab es hier schon" % result["stayed"]
            if result["merged"]:
                text += ", %d Gespräche in die Datenbanken übernommen" % result["merged"]
            if result["place"]:
                text += "; die bisherigen Dateien liegen in %s" % result["place"]
        self.say(text)
        if result["apart"]:
            self.say("    Datenbank einer anderen Version: %s. %s" % (", ".join(result["apart"]),
                     "Sie ist ganz ersetzt; Gespräche, die es nur hier gab, liegen in der bisherigen." if mode == "replace"
                     else "Ihre Gespräche kommen nur mit, wenn du sie ersetzen lässt."))
