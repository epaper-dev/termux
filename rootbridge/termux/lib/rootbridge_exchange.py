"""rootbridge_exchange.py: the exchange folder of an agent whose guest runs in its app. Termux cannot see a folder of the app, so there are two
folders, one on each side, and both ends of the connection (rootbridge-app-run.py in Termux, session.py in the guest) keep them the same: a file
that is new, changed or gone on one side is so on the other a moment later. The daemon and the programs of the guest need not know. A request of the
agent is handed over instead: it is gone in the guest as soon as Termux has it, or a later session would hand it in once more.

Only small ordinary files with plain names travel, no folders and no links. A frame: the time of the file in ns (GONE: it was deleted), the length
of the name (1 byte), the name, the data."""
import os
import re
import stat
import struct
import threading
import time

NAME = re.compile(rb"\.?[A-Za-z0-9][A-Za-z0-9._-]{0,120}")
REQUEST = re.compile(rb"(req|open)-[0-9_]+\.(txt|url)")
HEAD = ">qB"
GONE = -1
WAIT = 15            # seconds: nobody waits longer for the answer to a request (rootbridge-open: 12)
MAX_SIZE = 1 << 16
MAX_FILES = 300      # the agent must not fill the folder on the other side
ROUND = 0.5          # seconds between two looks
SETTLED = 50000000   # ns: a file that changed just now may still be written


class Mirror:
    def __init__(self, folder, in_guest):
        self.folder = os.fsencode(folder)
        self.in_guest = in_guest
        self.known = {}    # name: the time of the file, as both sides have it
        self.changing = threading.Lock()
        self.passing = threading.Lock()
        os.makedirs(self.folder, exist_ok=True)

    def times(self):
        with os.scandir(self.folder) as entries:
            names = [entry.name for entry in entries if NAME.fullmatch(entry.name)]
        times = {}
        for name in names:
            try:
                info = os.lstat(self.path(name))
            except FileNotFoundError:    # gone meanwhile
                continue
            if stat.S_ISREG(info.st_mode):
                times[name] = info.st_mtime_ns
        return times

    def path(self, name):
        return os.path.join(self.folder, name)

    def clear(self):
        """Before the first look in the guest: only a request that still waits stays, the rest is as Termux has it now."""
        for name, changed in self.times().items():
            if not REQUEST.fullmatch(name) or changed < time.time_ns() - WAIT * 10**9:
                os.unlink(self.path(name))

    def look(self, settled):
        """The frames with what has changed here, up to so many ns ago."""
        frames = []
        with self.changing:
            times = self.times()
            for name in [name for name in self.known if name not in times]:
                del self.known[name]
                frames.append(struct.pack(HEAD, GONE, len(name)) + name)
            for name, changed in times.items():
                if REQUEST.fullmatch(name) and not self.in_guest:
                    continue
                if self.known.get(name) == changed or 0 <= time.time_ns() - changed < settled:
                    continue
                try:
                    with open(os.open(self.path(name), os.O_RDONLY | os.O_NOFOLLOW | os.O_NONBLOCK), "rb") as fh:
                        data = fh.read(MAX_SIZE + 1)
                except OSError:    # gone meanwhile: the next look sees it
                    continue
                self.known[name] = changed
                if len(data) <= MAX_SIZE:
                    frames.append(struct.pack(HEAD, changed, len(name)) + name + data)
        return frames

    def pass_on(self, send, settled=0):
        """Hands what has changed here to send. When it returns, all of it is on its way."""
        with self.passing:
            for frame in self.look(settled):
                send(frame)

    def run(self, send):
        """Passes on what changes, until send fails: the other side is gone."""
        try:
            while True:
                self.pass_on(send, SETTLED)
                time.sleep(ROUND)
        except OSError:
            pass

    def put(self, frame):
        """What has changed on the other side. A frame that is not as it should be changes nothing. Returns the frame that says that a request is
        here, to be sent back, or None."""
        head = struct.calcsize(HEAD)
        if len(frame) < head:
            return None
        changed, length = struct.unpack(HEAD, frame[:head])
        name, data = frame[head:head + length], frame[head + length:]
        if not NAME.fullmatch(name) or len(data) > MAX_SIZE:
            return None
        with self.changing:
            try:
                times = self.times()
                if changed == GONE:
                    self.delete(name, times)
                elif name in times or len(times) < MAX_FILES:
                    self.write(name, changed, data)
                    if REQUEST.fullmatch(name):
                        return struct.pack(HEAD, GONE, len(name)) + name
            except (OSError, OverflowError):   # the disk is full, or a time that there is not
                pass
        return None

    def delete(self, name, times):
        if name in times and (times[name] == self.known.get(name) or REQUEST.fullmatch(name)):   # else it is a new one already
            os.unlink(self.path(name))
            self.known.pop(name, None)

    def write(self, name, changed, data):
        part = self.path(b"~" + name)    # no NAME: it does not travel
        try:
            with open(os.open(part, os.O_WRONLY | os.O_CREAT | os.O_TRUNC | os.O_NOFOLLOW, 0o644), "wb") as fh:
                fh.write(data)
            os.utime(part, ns=(changed, changed))
            written = os.stat(part).st_mtime_ns
            os.replace(part, self.path(name))
        except BaseException:
            if os.path.lexists(part):
                os.unlink(part)
            raise
        if not REQUEST.fullmatch(name):
            self.known[name] = written
