#!/usr/bin/env python3
"""rootbridge-app-run.py: asks the app of an agent (rootbridge/agents-apk) for something. Without root Termux cannot start a program under the
number of another app, so the app starts it itself.

  rootbridge-app-run.py pair   PACKAGE SECRET                         lets the user allow this Termux in the app; writes the file SECRET
  rootbridge-app-run.py info   PACKAGE SECRET                         the state of the app, one line of JSON
  rootbridge-app-run.py unpack PACKAGE SECRET guest|home|work -- COMMAND...   a part of the guest (its system without /root, /root, /root/work):
                                                                      the tar that the command writes (inside the guest, --hard-dereference).
                                                                      When it fails, the app keeps nothing; a home and a work folder stay
  rootbridge-app-run.py remove PACKAGE SECRET                         deletes the guest in the app, with the home and the work of the agent
  rootbridge-app-run.py sound  PACKAGE SECRET on|off PID              the loudspeaker of the app for the agent, and with on its microphone, while the
                                                                      process PID runs and `rootbridge voice` allows it. Prints RB_SOUND for the guest and whether there is a
                                                                      microphone (on|off)
  rootbridge-app-run.py run    PACKAGE SECRET [NAME=VALUE ...] -- COMMAND...   the command in the guest, with this environment

This program waits on a port of its own and tells the app the port, a token and the secret of the pairing; the app connects. Whoever connects
without the token is turned away. Frames then go both ways: the kind (1 byte), the length (4 bytes), the data (agents-apk/guest/session.py).

RB_EXCHANGE names the exchange folder of the agent in Termux: while a session runs, the one in the guest is kept the same (rootbridge_exchange.py).
RB_GUEST_CONF names the file that becomes /etc/termux-rootbridge.conf of the guest, RB_APP_VARIANTS the settings in the app that belong to this
start (agents-apk/make-guest-files.sh), with commas between them; without it strict ones (rootbridge-apps.sh copies files that way)."""
import fcntl
import hmac
import json
import os
import runpy
import secrets
import select
import signal
import socket
import struct
import subprocess
import sys
import termios
import threading
import time
import tty

CODE = "dev.epaper.rootbridge.agent"    # the names in the app, whatever its package is called
GUEST_EXCHANGE = os.environ.get("RB_GUEST_EXCHANGE", "/data/data/com.termux/files/home/.rootbridge")
SOUND = os.path.join(os.path.expanduser("~"), ".cache", "rootbridge-sound")    # rootbridge, app_sound_set
# the file beside this one (not an import: the search path of Python stays as it is)
Mirror = runpy.run_path(os.path.join(os.path.dirname(os.path.abspath(__file__)), "rootbridge_exchange.py"))["Mirror"]
BLOCK = 65536
SOUND_IS_OFF = 3    # the exit status
AM_LIMIT = 30       # seconds for the program that starts an app
WINDOW = 1 << 20    # so much input may be on its way to a program that does not read it; no frame is larger
sending = threading.Lock()


def fail(text, status=1):
    print("rootbridge: " + text, file=sys.stderr)
    sys.exit(status)


def read_exactly(link, count, end=None):
    """end: the time (monotonic) at which it gives up with a TimeoutError."""
    data = b""
    while len(data) < count:
        if end:
            link.settimeout(max(0.01, end - time.monotonic()))
        part = link.recv(count - len(data))
        if not part:
            raise EOFError
        data += part
    return data


def read_frame(link):
    kind, length = struct.unpack(">cI", read_exactly(link, 5))
    if length > WINDOW:     # the guest belongs to the agent: it must not fill the memory here
        raise EOFError
    return kind, read_exactly(link, length)


def send(link, kind, data=b""):
    with sending:
        link.sendall(struct.pack(">cI", kind, len(data)) + data)


def write_all(fd, data):
    while data:
        data = data[os.write(fd, data):]


def accept(server, token, seconds):
    """The connection that brings the token, within the seconds; else a TimeoutError."""
    end = time.monotonic() + seconds
    while True:
        server.settimeout(max(0.01, end - time.monotonic()))
        link, _ = server.accept()
        try:
            known = hmac.compare_digest(read_exactly(link, len(token) + 1, min(end, time.monotonic() + 2)), token.encode() + b"\n")
        except (OSError, EOFError):
            known = False
        if known:
            link.settimeout(None)
            link.setsockopt(socket.IPPROTO_TCP, socket.TCP_NODELAY, 1)
            return link
        link.close()
        if time.monotonic() >= end:
            raise TimeoutError


def call(am, package, seconds, late, secret=None, token=None):
    """Tells the app where this program waits, and returns the connection."""
    token = token or secrets.token_hex(32)
    with socket.create_server(("127.0.0.1", 0)) as server:
        extras = ["--ei", "port", str(server.getsockname()[1]), "--es", "token", token]
        if secret:
            extras += ["--es", "secret", secret]
        try:
            started = subprocess.run([os.environ.get("RB_AM_CMD", "am"), *am, *extras], stdin=subprocess.DEVNULL, capture_output=True, text=True,
                                     timeout=AM_LIMIT)
        except subprocess.TimeoutExpired:
            fail("Android hat die App %s nach %d Sekunden noch nicht gestartet" % (package, AM_LIMIT))
        output = (started.stdout + started.stderr).strip()
        if started.returncode or "Error" in output or "Exception" in output:
            fail("Die App %s lässt sich nicht starten. Ist sie installiert?\n%s" % (package, output[-500:]))
        try:
            return accept(server, token, seconds)
        except TimeoutError:
            fail(late)


def window_size():
    columns, rows = os.get_terminal_size(0)
    return rows, columns


class Room:
    """How much input may still go out; None: any amount."""

    def __init__(self, size):
        self.left = size
        self.changed = threading.Condition()

    def take(self, count):
        with self.changed:
            if self.left is not None:
                self.changed.wait_for(lambda: self.left > 0)
                self.left -= count

    def give(self, count):
        with self.changed:
            self.left += count
            self.changed.notify()


def hand_in(link, resized, room, maker):
    """The input for the app, up to its end: the standard input (with a terminal also its size, each time it changes), or what the program
    maker writes. When that one fails, the app does not get to see an end."""
    source = maker.stdout.fileno() if maker else 0
    sources = [source] if resized is None else [source, resized]
    try:
        while sources:
            ready = select.select(sources, [], [])[0]
            if resized in ready:
                os.read(resized, BLOCK)
                send(link, b"w", struct.pack(">HH", *window_size()))
            if source in ready:
                data = os.read(source, BLOCK)
                if not data and maker and maker.wait():
                    link.shutdown(socket.SHUT_WR)
                    return
                room.take(len(data))
                send(link, b"i" if data else b"e", data)
                if not data:
                    sources.remove(source)
    except OSError:   # the app has ended the session; hand_out says so
        pass


def start_exchange(link, mirror):
    """One session of the agent keeps the exchange folders the same, two would hand in a request twice; the next one waits for its turn. When
    this returns, the folder in the guest is as here (or another session sees to it)."""
    def send_change(frame):
        send(link, b"f", frame)

    def begin():
        send(link, b"m", GUEST_EXCHANGE.encode())
        mirror.pass_on(send_change)

    def go_on(waiting):
        with lock:
            try:
                if waiting:
                    fcntl.flock(lock, fcntl.LOCK_EX)
                    begin()
                mirror.run(send_change)
            except OSError:    # the session has ended
                pass

    lock = open(mirror.folder + b".lock", "w")
    waiting = False
    try:
        fcntl.flock(lock, fcntl.LOCK_EX | fcntl.LOCK_NB)
        begin()
    except BlockingIOError:
        waiting = True
    threading.Thread(target=go_on, args=(waiting,), daemon=True).start()


def hand_out(link, room, mirror):
    """The output of the app; returns the exit status."""
    try:
        while True:
            kind, data = read_frame(link)
            if kind == b"q":
                return data[0]
            if kind == b"a":
                room.give(struct.unpack(">I", data)[0])
                continue
            if kind == b"f":
                received = mirror and mirror.put(data)
                if received:
                    send(link, b"f", received)
                continue
            write_all(2 if kind == b"x" else 1, data)
    except (EOFError, ConnectionError):
        print("rootbridge: Die Sitzung in der App ist abgebrochen.", file=sys.stderr)
        return 1


def read_secret(package, secret_file):
    try:
        with open(secret_file) as fh:
            return fh.read().strip()
    except OSError:
        fail("Die App %s ist noch nicht mit Termux gekoppelt" % package)


def ask(package, secret_file, extras, request=None, make=None):
    """Asks the app and hands input and output on; returns the exit status. The request is for session.py, make the command that writes the input."""
    secret = read_secret(package, secret_file)
    link = call(["startservice", "-n", "%s/%s.SessionService" % (package, CODE), *extras], package, 30,
                "Die App %s hat sich nicht gemeldet. Ist sie noch mit diesem Termux gekoppelt, und darf sie im Hintergrund laufen (in der App: "
                "Rechte erlauben)?" % package, secret)
    before, resized, maker, mirror = None, None, None, None
    room = Room(WINDOW if request else None)    # the app itself always reads
    try:
        if request and request["tty"]:
            request["rows"], request["cols"] = window_size()
            resized, changed = os.pipe()
            signal.signal(signal.SIGWINCH, lambda *_: os.write(changed, b"w"))
            signal.signal(signal.SIGTERM, lambda *_: sys.exit(143))    # so that the terminal gets its settings back
            before = termios.tcgetattr(0)
            tty.setraw(0, termios.TCSADRAIN)   # what was typed already stays
        if request:
            if os.environ.get("RB_EXCHANGE"):
                mirror = Mirror(os.environ["RB_EXCHANGE"], in_guest=False)
                start_exchange(link, mirror)
            send(link, b"r", json.dumps(request).encode())
        if make:
            maker = subprocess.Popen(make, stdin=subprocess.DEVNULL, stdout=subprocess.PIPE)
        if request or make:
            threading.Thread(target=hand_in, args=(link, resized, room, maker), daemon=True).start()
        return hand_out(link, room, mirror)
    finally:
        if before:
            termios.tcsetattr(0, termios.TCSADRAIN, before)


def pair(package, secret_file):
    token = secrets.token_hex(32)
    print("Bitte in der App erlauben. Sie zeigt die Nummer %04d." % (int(token[:8], 16) % 10000), flush=True)
    link = call(["start", "-n", "%s/%s.MainActivity" % (package, CODE), "-a", CODE + ".PAIR"], package, 180,
                "Die App wurde nicht erlaubt (oder es dauerte länger als drei Minuten).", token=token)
    kind, secret = read_frame(link)
    if kind != b"o" or len(secret) != 65 or read_frame(link) != (b"q", b"\0"):
        fail("Die App hat unerwartet geantwortet")
    os.makedirs(os.path.dirname(secret_file) or ".", mode=0o700, exist_ok=True)
    part = secret_file + ".new"
    with open(os.open(part, os.O_WRONLY | os.O_CREAT | os.O_TRUNC, 0o600), "wb") as fh:
        fh.write(secret)
    os.replace(part, secret_file)
    print("Gekoppelt.")
    return 0


def open_sound(package, secret_file, microphone, token):
    """Returns the connection that keeps the sound of the app open, and what the app says about it."""
    link = call(["startservice", "-n", "%s/%s.SessionService" % (package, CODE), "--es", "action", "sound", "--ez", "microphone", microphone],
                package, 10, "Die App %s gibt keinen Ton" % package, read_secret(package, secret_file), token)
    try:
        link.settimeout(10)
        kind, answer = read_frame(link)
        if kind != b"o":
            raise ValueError
        return link, json.loads(answer)
    except (OSError, EOFError, ValueError):
        link.close()
        fail("Die App %s gibt keinen Ton" % package)


def runs(pid):
    try:
        os.kill(pid, 0)
    except ProcessLookupError:
        return False
    except PermissionError:    # the session has the number of the agent
        pass
    return True


def allowed(microphone):
    """What the session gets of the sound now: "true" and "false" are the switch of the microphone, None is no sound at all. `rootbridge voice`
    writes on, play or off into the file SOUND; without it nothing is held back."""
    try:
        with open(SOUND) as fh:
            state = fh.read().strip()
    except OSError:
        state = "on"
    return {"off": None, "play": "false"}.get(state, microphone)


def end_sound(link):
    """The app hangs up when nothing records and plays any more."""
    try:
        link.shutdown(socket.SHUT_WR)
        link.settimeout(5)
        while link.recv(BLOCK):
            pass
    except OSError:
        pass
    link.close()


def sound(package, secret_file, microphone, pid):
    """While the sound is open, this holds SOUND.lock together with those of the other sessions: `rootbridge voice stop` waits for it."""
    token = secrets.token_hex(32)
    current = allowed(microphone)
    if current is None:
        fail("Der Ton ist aus: rootbridge voice start", SOUND_IS_OFF)
    os.makedirs(os.path.dirname(SOUND), exist_ok=True)
    lock = open(SOUND + ".lock", "w")
    fcntl.flock(lock, fcntl.LOCK_SH)
    link, state = open_sound(package, secret_file, current, token)
    print(token, "on" if state["microphone"] else "off", flush=True)
    if os.fork():
        return 0
    os.setsid()    # the terminal of the session may close first
    nothing = os.open(os.devnull, os.O_RDWR)
    for fd in (0, 1, 2):
        os.dup2(nothing, fd)
    while runs(pid):
        wanted = allowed(microphone)
        if link:
            if select.select([link], [], [], 1)[0] or wanted != current:    # Android has ended the app, or the switch has changed
                end_sound(link)
                link = None
                fcntl.flock(lock, fcntl.LOCK_UN)
        elif wanted is None:
            time.sleep(1)
        else:
            fcntl.flock(lock, fcntl.LOCK_SH)
            try:
                link, _ = open_sound(package, secret_file, wanted, token)
                current = wanted
            except SystemExit:
                fcntl.flock(lock, fcntl.LOCK_UN)
                time.sleep(30)
    return 0


def main(args):
    if len(args) < 3:
        fail(__doc__, 2)
    action, package, secret_file, *rest = args
    if action == "sound" and len(rest) == 2 and rest[0] in ("on", "off"):
        return sound(package, secret_file, "true" if rest[0] == "on" else "false", int(rest[1]))
    if action == "pair":
        return pair(package, secret_file)
    extras = ["--es", "action", action]
    if action in ("info", "remove") and not rest:
        return ask(package, secret_file, extras)
    if action == "unpack" and len(rest) > 2 and rest[1] == "--":
        return ask(package, secret_file, extras + ["--es", "part", rest[0]], make=rest[2:])
    if action == "run" and "--" in rest[:-1]:
        split = rest.index("--")
        terminal = os.isatty(0) and os.isatty(1)
        request = {"command": rest[split + 1:], "env": dict(item.split("=", 1) for item in rest[:split]),
                   "tty": terminal, "errors_tty": terminal and os.isatty(2)}
        if os.environ.get("RB_GUEST_CONF"):
            with open(os.environ["RB_GUEST_CONF"], encoding="utf-8", errors="surrogateescape") as fh:
                request["conf"] = fh.read()
        extras += ["--es", "variants", os.environ.get("RB_APP_VARIANTS") or "settings-codex-review"]
        return ask(package, secret_file, extras, request)
    fail(__doc__, 2)


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
