"""connect.py <port> <rows> <columns>: a shell of the guest in the window of Termux that waits on this port (window.py).
The token comes on stdin."""
import fcntl
import os
import pty
import select
import socket
import struct
import sys
import termios

port, rows, columns = map(int, sys.argv[1:4])
token = sys.stdin.readline().strip()
window = socket.create_connection(("127.0.0.1", port), 10)
window.settimeout(None)
window.sendall(token.encode() + b"\n")
pid, shell = pty.fork()
if pid == 0:
    window.close()
    os.execv("/bin/sh", ["-sh"])
fcntl.ioctl(shell, termios.TIOCSWINSZ, struct.pack("HHHH", rows, columns, 0, 0))
while True:
    ready = select.select([window, shell], [], [])[0]
    try:
        if window in ready:
            data = window.recv(65536)
            if not data:
                break
            while data:
                data = data[os.write(shell, data):]
        if shell in ready:
            window.sendall(os.read(shell, 65536))
    except OSError:   # the shell or the window has ended
        break
