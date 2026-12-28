#!/usr/bin/env python3
"""fake_apk.py <file> <content> <certificate> [versionCode]: for the tests, a file that rootbridge-apkcert.py takes for a signed APK (an empty
zip with an APK Signing Block, scheme v2; the signature in it is none). With a versionCode a zip with a manifest that names it."""
import io
import struct
import sys
import zipfile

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


def manifest(version):
    """A compiled manifest: the numbers of the attribute names, and <manifest> with android:versionCode."""
    names = struct.pack("<HHII", 0x180, 8, 12, 0x0101021B)
    attribute = struct.pack("<IIIHBBI", 0, 0, 0xFFFFFFFF, 8, 0, 0x10, version)
    element = struct.pack("<IIIIHHHHHH", 1, 0xFFFFFFFF, 0xFFFFFFFF, 0, 20, 20, 1, 0, 0, 0) + attribute
    parts = names + struct.pack("<HHI", 0x102, 16, 8 + len(element)) + element
    return struct.pack("<HHI", 3, 8, 8 + len(parts)) + parts


def versioned_apk(content, cert, version):
    data = io.BytesIO()
    with zipfile.ZipFile(data, "w") as made:
        made.writestr("AndroidManifest.xml", manifest(version))
        made.writestr("content", content)
    return signed_zip(data.getvalue(), cert)


if __name__ == "__main__":
    fake = versioned_apk(sys.argv[2], sys.argv[3].encode(), int(sys.argv[4])) if len(sys.argv) > 4 else signed_apk(sys.argv[2].encode(), sys.argv[3].encode())
    with open(sys.argv[1], "wb") as out:
        out.write(fake)
