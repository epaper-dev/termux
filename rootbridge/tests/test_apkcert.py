"""Tests for termux/lib/rootbridge-apkcert.py (the certificate of an agent app; run: python3 -I -m unittest)."""
import base64
import hashlib
import importlib.util
import os
import re
import subprocess
import sys
import tempfile
import unittest

HERE = os.path.dirname(os.path.abspath(__file__))
SCRIPT = os.path.join(HERE, "..", "termux", "lib", "rootbridge-apkcert.py")


def load(name, path):
    spec = importlib.util.spec_from_file_location(name, path)
    module = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(module)
    return module


fake = load("fake_apk", os.path.join(HERE, "fake_apk.py"))


def digest(data):
    return hashlib.sha256(data).hexdigest()


class Cert(unittest.TestCase):
    def read(self, data):
        with tempfile.NamedTemporaryFile() as fh:
            fh.write(data)
            fh.flush()
            return subprocess.run([sys.executable, "-I", SCRIPT, fh.name], capture_output=True, text=True, timeout=30)

    def refused(self, data):
        r = self.read(data)
        self.assertEqual((r.returncode, r.stdout), (1, ""), r)
        self.assertNotIn("Traceback", r.stderr)
        return r.stderr

    def test_the_sum_of_the_file_and_the_certificate(self):
        for data in (fake.signed_apk(b"app", b"cert"), fake.apk(b"app", [(fake.V2, fake.scheme(b"cert"))])):
            r = self.read(data)
            self.assertEqual((r.returncode, r.stdout), (0, "%s %s\n" % (digest(data), digest(b"cert"))), r.stderr)

    def test_the_bundled_apps_carry_the_certificate_that_rootbridge_wants(self):
        with open(os.path.join(HERE, "..", "termux", "lib", "rootbridge-lib.sh"), encoding="utf-8") as fh:
            wanted = re.search(r'^RB_AGENT_CERT="\$\{RB_AGENT_CERT:-([0-9a-f]{64})\}"', fh.read(), re.M).group(1)
        folder = os.path.join(HERE, "..", "agents-apk", "prebuilt")
        with open(os.path.join(folder, "SHA256SUMS")) as fh:
            sums = [line.split() for line in fh]
        self.assertEqual(len(sums), 3)
        for value, name in sums:
            with open(os.path.join(folder, name + ".b64"), "rb") as fh:
                r = self.read(base64.b64decode(fh.read()))
            self.assertEqual(r.stdout, "%s %s\n" % (value, wanted), r.stderr)

    def test_a_second_certificate_is_refused(self):
        one, two = fake.scheme(b"cert"), fake.scheme(b"other")
        self.assertIn("2 Zertifikate", self.refused(fake.apk(b"", [(fake.V2, fake.scheme(b"cert", b"other"))])))
        self.assertIn("2 Zertifikate", self.refused(fake.apk(b"", [(fake.V2, one), (fake.V3, two)])))
        self.assertIn("doppelter", self.refused(fake.apk(b"", [(fake.V2, one)] * 2)))

    def test_a_scheme_that_some_android_does_not_check(self):
        # that Android would go back to another signature in the file, and nobody has compared its certificate
        cert = fake.scheme(b"cert")
        for pairs in ([(fake.V3, cert)], [(fake.V31, cert)], [(fake.V2, cert), (fake.V31, cert)], [(0x42726577, b"padding")]):
            self.assertIn("Schema v2", self.refused(fake.apk(b"", pairs)))

    def test_no_signature_block(self):
        self.refused(b"")
        self.refused(b"no zip")
        self.refused(b"PK\x05\x06" + b"\0" * 18)   # an empty zip, signed not at all or only in META-INF

    def test_a_damaged_file_is_an_error_and_no_crash(self):
        data = fake.signed_apk(b"app", b"cert")
        for i in range(len(data)):
            for changed in (data[:i], data[:i] + b"\xff" + data[i + 1:]):
                with self.subTest(i=i):
                    try:
                        cert.certificates(changed)
                    except (ValueError, cert.struct.error, StopIteration):
                        pass


cert = load("apkcert", SCRIPT)

if __name__ == "__main__":
    unittest.main()
