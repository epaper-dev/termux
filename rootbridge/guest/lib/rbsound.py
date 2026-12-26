"""rbsound.py: the way to the sound of the agent's app (agents-apk, Sound.java). RB_SOUND holds 64 hex digits of `rootbridge`: the first half is the
name of the socket, which others may see, the second half is what the app says first: so it is the app, and no program that took its name."""
import hmac
import os
import socket


def connect(request):
    """The connection after the request ("play <rate>" or "record <rate>"); an OSError when the app is not there."""
    sound = os.environ["RB_SOUND"].encode()
    link = socket.socket(socket.AF_UNIX)
    try:
        link.settimeout(5)
        link.connect(b"\0rootbridge.sound." + sound[:32])
        proof = b""
        while len(proof) < 32:
            part = link.recv(32 - len(proof))
            if not part:
                break
            proof += part
        if len(sound) != 64 or not hmac.compare_digest(proof, sound[32:]):
            raise OSError("this is not the app of the agent")
        link.settimeout(None)
        link.sendall(request.encode() + b"\n")
        return link
    except OSError:
        link.close()
        raise
