#!/usr/bin/env python3
"""fake_apk.py <file> <content> <certificate>: for the tests, a file that rootbridge-apkcert.py takes for a signed APK (an empty zip
with an APK Signing Block, scheme v2; the signature in it is none)."""
import struct
import sys

V2, V3, V31 = 0x7109871A, 0xF05368C0, 0x1B93AD61


def part(data):
    return struct.pack("<I", len(data)) + data


def signer(cert):
    signed = part(b"digests") + part(part(cert)) + part(b"")
    return part(signed) + part(b"signatures") + part(b"key")


def block(pairs):
    body = b"".join(struct.pack("<QI", len(value) + 4, key) + value for key, value in pairs)
    size = struct.pack("<Q", len(body) + 24)
    return size + body + size + b"APK Sig Block 42"


def apk(content, pairs):
    head = content + block(pairs)
    return head + b"PK\x05\x06" + b"\0" * 8 + struct.pack("<II", 0, len(head)) + b"\0\0"


def scheme(*certs):
    return part(b"".join(part(signer(cert)) for cert in certs))


def signed_apk(content, cert):
    return apk(content, [(V2, scheme(cert)), (V3, scheme(cert))])


def signed_zip(data, cert):
    """The zip with that block in it, before its central directory: zipfile reads it like any other."""
    end = data.rindex(b"PK\x05\x06")
    start = struct.unpack("<I", data[end + 16:end + 20])[0]
    sign = block([(V2, scheme(cert)), (V3, scheme(cert))])
    return data[:start] + sign + data[start:end + 16] + struct.pack("<I", start + len(sign)) + data[end + 20:]


if __name__ == "__main__":
    with open(sys.argv[1], "wb") as out:
        out.write(signed_apk(sys.argv[2].encode(), sys.argv[3].encode()))
