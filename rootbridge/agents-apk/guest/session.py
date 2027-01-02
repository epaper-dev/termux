"""session.py: runs a program in the guest of an agent app and hands its input and output on as frames. The app starts it with proot and writes
the port and the token of rootbridge-app-run.py in Termux to its standard input; it connects there.

A frame: the kind (1 byte), the length (4 bytes), the data. From Termux: r the request (JSON: command, env, tty, errors_tty, rows, cols, and conf, the
configuration of Rootbridge for this guest, which Termux sends fresh with each start), i input, e its end,
w the size of the window, m the exchange folder in the guest: from now on it is kept as the one in Termux (with what is there now before the request). Both ways: f a change in that folder
(rootbridge_exchange.py). To Termux: o output, x errors, a how much input the program has taken, q the exit status. When Termux hangs up, the program ends too."""
import fcntl
import json
import os
import pty
import queue
import runpy
import select
import shutil
import signal
import socket
import struct
import sys
import tempfile
import termios
import threading
import time

# the file beside this one (not an import: the search path of Python stays as it is)
Mirror = runpy.run_path(os.path.join(os.path.dirname(os.path.abspath(__file__)), "rootbridge_exchange.py"))["Mirror"]
BLOCK = 65536
CONF = os.environ.get("ROOTBRIDGE_CONF", "/etc/termux-rootbridge.conf")    # another one only for the tests
REST = 1 << 20    # no pipe holds more (/proc/sys/fs/pipe-max-size)
ACKNOWLEDGE = 1 << 18    # after so much input a frame goes to Termux; less than WINDOW of rootbridge-app-run.py


def read_exactly(link, count):
    data = b""
    while len(data) < count:
        part = link.recv(count - len(data))
        if not part:
            raise EOFError
        data += part
    return data


def read_frame(link):
    kind, length = struct.unpack(">cI", read_exactly(link, 5))
    return kind, read_exactly(link, length)


def write_all(fd, data):
    while data:
        data = data[os.write(fd, data):]


def set_size(terminal, rows, cols):
    fcntl.ioctl(terminal, termios.TIOCSWINSZ, struct.pack("HHHH", rows, cols, 0, 0))


def write_conf(text):
    """The agent may have changed the file, or have put a link or a folder in its place."""
    with tempfile.NamedTemporaryFile("w", dir=os.path.dirname(CONF), delete=False) as fh:
        fh.write(text)
        os.fchmod(fh.fileno(), 0o644)
    if os.path.isdir(CONF) and not os.path.islink(CONF):
        shutil.rmtree(CONF)
    os.replace(fh.name, CONF)


def open_mirror(folder):
    try:
        mirror = Mirror(folder, in_guest=True)
        mirror.clear()
        return mirror
    except OSError as e:
        print("Der Austauschordner im Gast geht nicht: %s" % e.strerror, file=sys.stderr)    # the log of the app
        return None


class Session:
    def __init__(self, link, request, mirror):
        self.link = link
        self.writing = threading.Lock()
        self.mirror = mirror
        self.waiting = queue.SimpleQueue()    # input for the program
        self.ended, self.end = os.pipe()    # closed when the program has ended
        ready, go = os.pipe()               # the program starts when the window has its size
        errors, errors_in = os.pipe()
        if request["tty"]:
            self.pid, self.input = pty.fork()
            output = self.input
        else:
            input_out, self.input = os.pipe()
            output, output_in = os.pipe()
            self.pid = os.fork()
            if self.pid == 0:
                os.setsid()
                os.dup2(input_out, 0)
                os.dup2(output_in, 1)
            else:
                os.close(input_out)
                os.close(output_in)
        if self.pid == 0:
            if not request["errors_tty"]:
                os.dup2(errors_in, 2)
            os.close(go)
            os.read(ready, 1)
            start(request)
        self.tty = request["tty"]
        if self.tty:
            set_size(self.input, request["rows"], request["cols"])
        for fd in (ready, go, errors_in):
            os.close(fd)
        self.readers = [threading.Thread(target=self.hand_out, args=item) for item in ((b"o", output), (b"x", errors))]

    def send(self, kind, data):
        with self.writing:
            self.link.sendall(struct.pack(">cI", kind, len(data)) + data)

    def hand_out(self, kind, fd):
        """The output of the program up to its end. A program that it left in the background may hold the output open, and write on: what is
        there when the program has ended still goes out, more does not."""
        left = None
        while left is None or left > 0:
            ready = select.select([fd, self.ended], [], [])[0]
            if self.ended in ready and left is None:
                left = REST
            if fd not in ready and not select.select([fd], [], [], 0)[0]:
                return
            try:
                data = os.read(fd, BLOCK)
            except OSError:   # the terminal has no program any more
                return
            if not data:
                return
            if left is not None:
                left -= len(data)
            try:
                self.send(kind, data)
            except OSError:   # Termux is gone: take_input() ends the session
                return

    def take_input(self):
        """Reads on even while the program does not, so it sees at once when Termux hangs up. (Termux waits for the a frames, so not much
        lies here.)"""
        try:
            while True:
                kind, data = read_frame(self.link)
                if kind == b"w" and self.tty:
                    set_size(self.input, *struct.unpack(">HH", data))
                elif kind in (b"i", b"e"):
                    self.waiting.put(data)
                elif kind == b"m" and not self.mirror:
                    self.mirror = open_mirror(data)
                    self.start_mirror()
                elif kind == b"f" and self.mirror:
                    self.mirror.put(data)
        except (EOFError, OSError):
            self.hang_up()

    def send_change(self, frame):
        self.send(b"f", frame)

    def start_mirror(self):
        if self.mirror:
            threading.Thread(target=self.mirror.run, args=(self.send_change,), daemon=True).start()

    def hand_in(self):
        """The input for the program; the end of the input is empty."""
        taken = 0
        while True:
            data = self.waiting.get()
            if not data and not self.tty:
                os.close(self.input)
                return
            try:
                write_all(self.input, data or b"\4")
            except OSError:   # the program does not read (any more)
                pass
            taken += len(data)
            if taken >= ACKNOWLEDGE:
                try:
                    self.send(b"a", struct.pack(">I", taken))
                except OSError:
                    return
                taken = 0

    def hang_up(self):
        """Termux is gone: the program gets the time to save, then everything ends (proot --kill-on-exit)."""
        for number in (signal.SIGHUP, signal.SIGCONT):
            try:
                os.killpg(self.pid, number)
            except OSError:
                pass
        time.sleep(5)
        os._exit(1)

    def run(self):
        for thread in self.readers:
            thread.start()
        self.start_mirror()
        for target in (self.take_input, self.hand_in):
            threading.Thread(target=target, daemon=True).start()
        status = os.waitstatus_to_exitcode(os.waitpid(self.pid, 0)[1])
        os.close(self.end)
        for thread in self.readers:
            thread.join()
        if self.mirror:    # what the program changed just before its end
            self.mirror.pass_on(self.send_change)
        self.send(b"q", bytes([status if status >= 0 else 128 - status]))


def start(request):
    """In the new process: becomes the program."""
    try:
        signal.signal(signal.SIGPIPE, signal.SIG_DFL)   # Python ignores it, the program must not inherit that
        os.closerange(3, 64)
        os.execvpe(request["command"][0], request["command"], request["env"])
    except OSError as e:
        os.write(2, ("%s: %s\n" % (request["command"][0], e.strerror)).encode())
        os._exit(127)


def main():
    port, token = sys.stdin.readline().split()
    link = socket.create_connection(("127.0.0.1", int(port)), 10)
    link.settimeout(None)
    link.setsockopt(socket.IPPROTO_TCP, socket.TCP_NODELAY, 1)
    link.sendall(token.encode() + b"\n")
    mirror = None
    kind, data = read_frame(link)
    while kind != b"r":
        if kind == b"m":
            mirror = open_mirror(data)
        elif kind == b"f" and mirror:
            mirror.put(data)
        kind, data = read_frame(link)
    request = json.loads(data)
    if "conf" in request:
        write_conf(request["conf"])
    Session(link, request, mirror).run()
    # until Termux has read the last frame and hung up: closing with input unread would throw that frame away
    link.shutdown(socket.SHUT_WR)
    end = time.monotonic() + 10
    while select.select([link], [], [], max(0, end - time.monotonic()))[0] and link.recv(BLOCK):
        pass
    os._exit(0)   # not the threads that still wait


if __name__ == "__main__":
    main()
