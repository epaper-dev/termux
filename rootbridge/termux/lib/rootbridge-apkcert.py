#!/usr/bin/env python3
"""rootbridge-apkcert.py <app.apk>: prints "<SHA-256 of the file> <SHA-256 of its signing certificate>".

It reads the certificate from the APK Signing Block. It does not check that the signature fits the file: Android does that when it
installs the app. So the certificate has to be the one of the scheme that Android checks, on every version that takes these apps (8 and
later): v3 when it is there and known (Android 9), else v2. Scheme v2 must be there, or an old Android would go back to v1 (META-INF),
which nobody looks at here; v3 must name the same certificate; v3.1, which only Android 13 knows, is refused. The file is read once, so
both values belong to the same content. Anything unexpected is an error."""
import hashlib
import struct
import sys

MAX_SIZE = 200 * 1024 * 1024
MAGIC = b"APK Sig Block 42"
V2, V3, V31 = 0x7109871A, 0xF05368C0, 0x1B93AD61


def signing_block(apk):
    """The pairs of the block that lies right before the central directory of the zip: {id: value}."""
    end = len(apk) - 22   # the end record of a zip without a comment
    if end < 0 or apk[end:end + 4] != b"PK\x05\x06" or apk[end + 20:] != b"\0\0":
        raise ValueError("kein ZIP-Ende gefunden")
    directory = struct.unpack_from("<I", apk, end + 16)[0]
    if directory < 32 or directory > end or apk[directory - 16:directory] != MAGIC:
        raise ValueError("kein Signaturblock (Schema v2)")
    size = struct.unpack_from("<Q", apk, directory - 24)[0]
    start = directory - size - 8
    if size < 24 or start < 0 or struct.unpack_from("<Q", apk, start)[0] != size:
        raise ValueError("beschädigter Signaturblock")
    pairs, pos, stop = {}, start + 8, directory - 24
    while pos < stop:
        length = struct.unpack_from("<Q", apk, pos)[0]
        if length < 4 or pos + 8 + length > stop:
            raise ValueError("beschädigter Signaturblock")
        key = struct.unpack_from("<I", apk, pos + 8)[0]
        if key in pairs:
            raise ValueError("doppelter Eintrag im Signaturblock")
        pairs[key] = apk[pos + 12:pos + 8 + length]
        pos += 8 + length
    return pairs


def items(data):
    """The parts of a sequence: each has its length (4 bytes) in front."""
    pos = 0
    while pos < len(data):
        length = struct.unpack_from("<I", data, pos)[0]
        if pos + 4 + length > len(data):
            raise ValueError("beschädigter Signaturblock")
        yield data[pos + 4:pos + 4 + length]
        pos += 4 + length


def first(data):
    return next(items(data))


def certificates(apk):
    """The SHA-256 of the certificate of every signer, in schemes v2 and v3."""
    pairs = signing_block(apk)
    if V2 not in pairs or V31 in pairs:
        raise ValueError("die Signatur braucht Schema v2 und darf v3.1 nicht haben")
    found = set()
    for key in (V2, V3):
        for signer in items(first(pairs[key])) if key in pairs else ():
            signed = first(signer)   # the digests, then the certificates; the first one is the signer's
            rest = signed[4 + len(first(signed)):]
            found.add(hashlib.sha256(first(first(rest))).hexdigest())
    return found


def main(path):
    try:
        with open(path, "rb") as fh:
            apk = fh.read(MAX_SIZE + 1)
        if len(apk) > MAX_SIZE:
            raise ValueError("die Datei ist zu groß")
        found = certificates(apk)
        if len(found) != 1:
            raise ValueError("%d Zertifikate statt einem" % len(found))
    except (OSError, ValueError, struct.error, StopIteration) as e:
        print("%s: %s" % (path, e or "beschädigter Signaturblock"), file=sys.stderr)
        return 1
    print(hashlib.sha256(apk).hexdigest(), found.pop())
    return 0


if __name__ == "__main__":
    if len(sys.argv) != 2:
        sys.exit("Aufruf: rootbridge-apkcert.py <app.apk>")
    sys.exit(main(sys.argv[1]))
