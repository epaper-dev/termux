#!/usr/bin/env python3
"""A window of the guest of the probe app, in Termux: python3 window.py

Termux cannot start a program under the number of another app. So it waits on a port of its own, tells the app the port and a token, and
the guest connects from there. Whoever connects without the token is turned away."""
import hmac
import os
import secrets
import select
import socket
import subprocess
import sys
import termios
import tty

APP = "dev.epaper.rootbridge.probe"


def accept(server, token):
    """The connection that brings the token."""
    while True:
        guest, _ = server.accept()
        guest.settimeout(5)
        line = b""
        try:
            while len(line) <= len(token) and not line.endswith(b"\n"):
                part = guest.recv(1)
                if not part:
                    break
                line += part
        except OSError:
            line = b""
        if hmac.compare_digest(line, token.encode() + b"\n"):
            guest.settimeout(None)
            return guest
        guest.close()


def bridge(guest):
    while True:
        ready = select.select([guest, sys.stdin], [], [])[0]
        if guest in ready:
            data = guest.recv(65536)
            if not data:
                return
            while data:
                data = data[os.write(sys.stdout.fileno(), data):]
        if sys.stdin in ready:
            data = os.read(sys.stdin.fileno(), 65536)
            if not data:
                return
            guest.sendall(data)


def main():
    if not sys.stdin.isatty():
        sys.exit("window.py braucht ein Terminal")
    token = secrets.token_hex(32)
    columns, rows = os.get_terminal_size()
    with socket.create_server(("127.0.0.1", 0)) as server:
        server.settimeout(180)   # the first start of the guest takes a while
        started = subprocess.run(["am", "start", "-n", APP + "/.MainActivity", "-a", APP + ".WINDOW", "--ei", "port", str(server.getsockname()[1]),
                                  "--ei", "rows", str(rows), "--ei", "cols", str(columns), "--es", "token", token],
                                 stdin=subprocess.DEVNULL, capture_output=True, text=True)
        if started.returncode or "Error" in started.stdout + started.stderr:
            sys.exit("Die Probe-App lässt sich nicht öffnen. Ist sie installiert?")
        print("Bitte in der Probe-App auf Öffnen tippen (höchstens drei Minuten).")
        try:
            guest = accept(server, token)
        except TimeoutError:
            sys.exit("Der Gast hat sich nicht gemeldet.")
    before = termios.tcgetattr(sys.stdin)
    try:
        tty.setraw(sys.stdin)
        bridge(guest)
    except ConnectionError:
        pass
    finally:
        termios.tcsetattr(sys.stdin, termios.TCSADRAIN, before)
        guest.close()
    print("Fenster geschlossen.")


if __name__ == "__main__":
    main()
