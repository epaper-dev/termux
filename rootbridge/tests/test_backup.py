"""Tests for termux/lib/rootbridge-backup.py: rootbridge backup and restore (run: python3 -I -m unittest).

A fake Termux home and guest root in a temp dir; BKPW is the password, RB_GUEST_ROOT the guest.
"""
import contextlib
import io
import os
import re
import shutil
import subprocess
import sys
import tarfile
import tempfile
import unittest

HERE = os.path.dirname(os.path.abspath(__file__))
TOOL = os.path.join(HERE, "..", "termux", "lib", "rootbridge-backup.py")


class BackupCase(unittest.TestCase):
    def setUp(self):
        self.tmp = tempfile.TemporaryDirectory()
        self.d = self.tmp.name
        self.home = self.make_home("home")
        self.guest = os.path.join(self.d, "guest")
        self.write(self.guest, "root/.claude/settings.json", '{"a": 1}')
        self.write(self.guest, "root/.claude/projects/p1/memory/n.md", "note")
        self.write(self.guest, "root/.codex/auth.json", "secret")
        self.write(self.guest, "root/keys/a", "k1")
        self.write(self.guest, "root/keys/skip", "k2")
        self.write(self.home, ".termux/termux.properties", "x=1")
        self.write(self.home, ".config/termux-rootbridge/device.conf", "SIDEKEY_CODE=115\n")
        self.write(self.home, "real-ssh-keys", "ssh-ed25519 AAAA")
        os.makedirs(os.path.join(self.home, ".ssh"))
        os.symlink(os.path.join(self.home, "real-ssh-keys"), os.path.join(self.home, ".ssh/authorized_keys"))
        self.write(self.home, ".config/termux-rootbridge/backup.list",
                   "secret guest root/keys   # own lines\nexclude guest root/keys/skip\n")
        self.out = os.path.join(self.d, "out")

    def tearDown(self):
        self.tmp.cleanup()

    def make_home(self, name):
        home = os.path.join(self.d, name)
        self.write(home, ".config/termux-rootbridge/config", "DISTRO=ubuntu\n")
        own = os.path.join(self.d, "home", ".config/termux-rootbridge/backup.list")
        if name != "home" and os.path.isfile(own):   # the same own list on the new installation
            shutil.copy(own, os.path.join(home, ".config/termux-rootbridge/backup.list"))
        return home

    def write(self, root, rel, text):
        path = os.path.join(root, rel)
        os.makedirs(os.path.dirname(path), exist_ok=True)
        with open(path, "w") as fh:
            fh.write(text)

    def run_tool(self, args, home, guest, stdin="", **extra):
        env = dict(os.environ, HOME=home, ROOTBRIDGE_CONFIG=os.path.join(home, ".config/termux-rootbridge/config"),
                   RB_GUEST_ROOT=guest, BKPW="test")
        env.update(extra)
        return subprocess.run([sys.executable, "-I", TOOL] + args, input=stdin, env=env, capture_output=True, text=True,
                              timeout=60)

    def backup(self):
        r = self.run_tool(["backup", self.out], self.home, self.guest)
        self.assertEqual(r.returncode, 0, r.stderr)

    def fresh(self):
        """A new installation: a Termux home without the checksums of a backup, an empty guest."""
        home, guest = self.make_home("home2"), os.path.join(self.d, "guest2")
        os.makedirs(os.path.join(guest, "root"))
        return home, guest


class TestBackup(BackupCase):
    def test_back_and_restored(self):
        self.backup()
        self.assertEqual(sorted(os.listdir(self.out)), ["a.tgz", "h", "k.enc", "m"])
        home, guest = self.fresh()
        r = self.run_tool(["restore", self.out, "--yes"], home, guest)
        self.assertEqual(r.returncode, 0, r.stderr)
        for root, rel in ((guest, "root/.claude/settings.json"), (guest, "root/.claude/projects/p1/memory/n.md"),
                          (guest, "root/.codex/auth.json"), (guest, "root/keys/a"), (home, ".termux/termux.properties"),
                          (home, ".config/termux-rootbridge/device.conf")):
            self.assertTrue(os.path.isfile(os.path.join(root, rel)), rel)
        self.assertFalse(os.path.exists(os.path.join(guest, "root/keys/skip")), "exclude")
        self.assertFalse(os.path.lexists(os.path.join(home, ".ssh/authorized_keys")), "a link is not followed")
        self.assertIn("Siegel: stimmt", r.stdout)

    def test_secrets_are_encrypted(self):
        self.backup()
        with open(os.path.join(self.out, "k.enc"), "rb") as fh:
            self.assertNotIn(b"secret", fh.read())
        with tarfile.open(os.path.join(self.out, "a.tgz")) as tar:
            self.assertNotIn("g/root/.codex/auth.json", tar.getnames())

    def test_opencode_comes_back_whole_without_its_plugin_packages(self):
        files = {"root/.config/opencode/opencode.jsonc": '{"provider": {"x": {"options": {"apiKey": "OC-KEY"}}}}',
                 "root/.config/opencode/AGENTS.md": "rules", "root/.config/opencode/cli.json": "{}",
                 "root/.config/opencode/skills/s/SKILL.md": "skill", "root/.config/opencode/agents/a.md": "agent",
                 "root/.config/opencode/commands/c.md": "command", "root/.config/opencode/plugins/p/index.ts": "plugin",
                 "root/.local/share/opencode/auth.json": "OC-LOGIN", "root/.local/share/opencode/mcp-auth.json": "OC-MCP",
                 "root/.local/state/opencode/model.json": "{}"}
        left_out = ("root/.config/opencode/node_modules/x/index.js", "root/.config/opencode/package.json",
                    "root/.config/opencode/package-lock.json", "root/.config/opencode/bun.lock")
        for rel, text in list(files.items()) + [(rel, "generated") for rel in left_out]:
            self.write(self.guest, rel, text)
        self.backup()
        with tarfile.open(os.path.join(self.out, "a.tgz")) as tar:     # keys and logins only in k.enc
            self.assertFalse([n for n in tar.getnames() if "opencode" in n and "state" not in n])
        home, guest = self.fresh()
        r = self.run_tool(["restore", self.out, "--yes"], home, guest)
        self.assertEqual(r.returncode, 0, r.stderr)
        for rel, text in files.items():
            with open(os.path.join(guest, rel)) as fh:
                self.assertEqual(fh.read(), text, rel)
        for rel in left_out:
            self.assertFalse(os.path.exists(os.path.join(guest, rel)), rel)

    def test_ssh_keys_of_the_guest_are_secrets_and_keep_their_rights(self):
        for name, mode in (("root/.ssh/id_test", 0o600), ("root/.ssh/id_test.pub", 0o644), ("root/.ssh/config", 0o600)):
            self.write(self.guest, name, "KEY-MARKER " + name)
            os.chmod(os.path.join(self.guest, name), mode)
        os.chmod(os.path.join(self.guest, "root/.ssh"), 0o700)
        self.backup()
        with open(os.path.join(self.out, "k.enc"), "rb") as fh:
            self.assertNotIn(b"KEY-MARKER", fh.read())
        with tarfile.open(os.path.join(self.out, "a.tgz")) as tar:
            self.assertFalse([n for n in tar.getnames() if ".ssh" in n and n.startswith("g/")], "not in the settings")
        home, guest = self.fresh()
        r = self.run_tool(["restore", self.out, "--yes"], home, guest)
        self.assertEqual(r.returncode, 0, r.stderr)
        for name, mode in (("id_test", 0o600), ("id_test.pub", 0o644), ("config", 0o600)):
            path = os.path.join(guest, "root/.ssh", name)
            with open(path) as fh:
                self.assertEqual(fh.read(), "KEY-MARKER root/.ssh/" + name)
            self.assertEqual(os.stat(path).st_mode & 0o777, mode, name)
        self.assertEqual(os.stat(os.path.join(guest, "root/.ssh")).st_mode & 0o777, 0o700)

    def test_plugins_come_back_with_their_files_but_not_the_marketplaces(self):
        for rel in ("installed_plugins.json", "known_marketplaces.json", "cache/m/p/1.0/.mcp.json", "data/p-m/state/x",
                    "store/b.json", "marketplaces/m/big.txt"):
            self.write(self.guest, "root/.claude/plugins/" + rel, "PLUGIN-MARKER " + rel)
        self.backup()
        with open(os.path.join(self.out, "k.enc"), "rb") as fh:
            self.assertNotIn(b"PLUGIN-MARKER", fh.read())
        with tarfile.open(os.path.join(self.out, "a.tgz")) as tar:
            self.assertFalse([n for n in tar.getnames() if "plugins" in n], "not in the settings")
        home, guest = self.fresh()
        r = self.run_tool(["restore", self.out, "--yes"], home, guest)
        self.assertEqual(r.returncode, 0, r.stderr)
        for rel in ("installed_plugins.json", "known_marketplaces.json", "cache/m/p/1.0/.mcp.json", "data/p-m/state/x",
                    "store/b.json"):
            with open(os.path.join(guest, "root/.claude/plugins", rel)) as fh:
                self.assertEqual(fh.read(), "PLUGIN-MARKER " + rel)
        self.assertFalse(os.path.exists(os.path.join(guest, "root/.claude/plugins/marketplaces")))

    def test_the_checksums_of_the_own_backup_count(self):
        self.backup()
        r = self.run_tool(["restore", self.out, "--yes"], self.home, self.guest)
        self.assertIn("Das ist deine letzte Sicherung von hier", r.stdout)

    def test_a_damaged_backup_is_refused(self):
        self.backup()
        with open(os.path.join(self.out, "a.tgz"), "ab") as fh:
            fh.write(b"x")
        home, guest = self.fresh()
        r = self.run_tool(["restore", self.out, "--yes"], home, guest)
        self.assertEqual(r.returncode, 1)
        self.assertIn("Prüfsumme von a.tgz stimmt nicht", r.stderr)
        self.assertFalse(os.path.exists(os.path.join(guest, "root/.claude")))

    def test_a_planted_backup_fails_the_seal(self):
        self.backup()
        # another app put a backup of its own there, with matching checksums in h, on a fresh installation
        self.plant(tarfile.TarInfo("g/root/.bashrc"), b"evil")
        home, guest = self.fresh()
        r = self.run_tool(["restore", self.out, "--yes"], home, guest)
        self.assertEqual(r.returncode, 1)
        self.assertIn("die Sicherung wurde verändert", r.stderr)
        self.assertFalse(os.path.exists(os.path.join(guest, "root/.bashrc")))

    def test_without_a_seal_only_after_ja(self):
        self.backup()
        os.remove(os.path.join(self.out, "m"))   # a backup of the earlier script
        home, guest = self.fresh()
        r = self.run_tool(["restore", self.out, "--yes"], home, guest, stdin="ja\n")
        self.assertEqual(r.returncode, 1)
        self.assertIn("kein Siegel", r.stderr)   # without --legacy: refused
        r = self.run_tool(["restore", self.out, "--yes", "--legacy"], home, guest, stdin="j\n")
        self.assertEqual(r.returncode, 1)
        self.assertIn("kein Siegel", r.stdout)
        self.assertFalse(os.path.exists(os.path.join(guest, "root/.claude")))
        r = self.run_tool(["restore", self.out, "--yes", "--legacy"], home, guest, stdin="ja\n")
        self.assertEqual(r.returncode, 0, r.stderr)
        self.assertTrue(os.path.isfile(os.path.join(guest, "root/.codex/auth.json")))   # from k.enc
        self.assertFalse(os.path.exists(os.path.join(home, ".termux/termux.properties")))   # a.tgz: not without a seal

    def test_secrets_inside_a_settings_folder_stay_secret(self):
        self.write(self.home, ".config/termux-rootbridge/backup.list", "settings guest root/.codex\n")
        self.backup()
        with tarfile.open(os.path.join(self.out, "a.tgz")) as tar:
            names = tar.getnames()
        self.assertIn("g/root/.codex", names)
        self.assertNotIn("g/root/.codex/auth.json", names)

    def test_a_link_to_a_secret_stays_out_of_the_settings(self):
        os.symlink(os.path.join(self.guest, "root/.codex/auth.json"), os.path.join(self.guest, "root/.claude/token"))
        self.write(self.home, ".config/termux-rootbridge/backup.list", "settings guest root/.claude\n")
        self.backup()
        with tarfile.open(os.path.join(self.out, "a.tgz")) as tar:
            names = tar.getnames()
        self.assertNotIn("g/root/.claude/token", names)
        self.assertNotIn("g/root/.claude/settings.json", names)   # a secret line names it

    def test_a_proot_hard_link_is_backed_up_as_its_file(self):
        # proot keeps a hard link as link -> /.l2s/.l2s.NAME0001 -> /.l2s/.l2s.NAME (paths outside the guest); a link
        # to a .l2s-like name elsewhere, or one whose second hop leads out of /.l2s, is still not followed
        l2s = os.path.join(self.guest, ".l2s")
        self.write(self.guest, ".l2s/.l2s.pack", "pack data")
        os.symlink(os.path.join(l2s, ".l2s.pack"), os.path.join(l2s, ".l2s.pack0001"))
        self.write(self.d, "elsewhere/.l2s/.l2s.x0001", "termux secret")
        os.symlink(os.path.join(self.d, "elsewhere/.l2s/.l2s.x0001"), os.path.join(l2s, ".l2s.esc0001"))
        os.makedirs(os.path.join(self.guest, "root/notes"))
        os.symlink(os.path.join(l2s, ".l2s.pack0001"), os.path.join(self.guest, "root/notes/p.pack"))
        os.symlink(os.path.join(self.d, "elsewhere/.l2s/.l2s.x0001"), os.path.join(self.guest, "root/notes/out"))
        os.symlink(os.path.join(l2s, ".l2s.esc0001"), os.path.join(self.guest, "root/notes/esc"))
        # in the plain settings it stays out (the file behind it may also be a secret's)
        self.write(self.home, ".config/termux-rootbridge/backup.list", "settings guest root/notes\n")
        self.backup()
        with tarfile.open(os.path.join(self.out, "a.tgz")) as tar:
            self.assertFalse([n for n in tar.getnames() if n.startswith("g/root/notes/")])
        # in the encrypted secrets it is its file; the other links stay out
        shutil.rmtree(self.out)
        self.write(self.home, ".config/termux-rootbridge/backup.list", "secret guest root/notes\n")
        self.backup()
        home, guest = self.fresh()
        r = self.run_tool(["restore", self.out, "--yes"], home, guest)
        self.assertEqual(r.returncode, 0, r.stderr)
        path = os.path.join(guest, "root/notes/p.pack")
        self.assertFalse(os.path.islink(path))
        with open(path) as fh:
            self.assertEqual(fh.read(), "pack data")
        self.assertFalse(os.path.lexists(os.path.join(guest, "root/notes/out")))
        self.assertFalse(os.path.lexists(os.path.join(guest, "root/notes/esc")))

    def test_a_link_out_of_the_root_is_not_followed(self):
        self.write(self.d, "private/id", "termux secret")
        self.write(self.guest, "root/notes/n.md", "note")
        os.symlink(os.path.join(self.d, "private"), os.path.join(self.guest, "root/notes/out"))
        self.write(self.home, ".config/termux-rootbridge/backup.list", "settings guest root/notes\n")
        self.backup()
        with tarfile.open(os.path.join(self.out, "a.tgz")) as tar:
            names = tar.getnames()
        self.assertIn("g/root/notes/n.md", names)
        self.assertFalse([n for n in names if n.endswith("/out") or n.endswith("/id")])

    def test_another_password_keeps_the_old_backup(self):
        self.backup()
        with open(os.path.join(self.out, "h")) as fh:
            first = fh.read()
        r = self.run_tool(["backup", self.out], self.home, self.guest, BKPW="neu")
        self.assertEqual(r.returncode, 0, r.stderr)
        kept = [d for d in os.listdir(self.out) if d.startswith("kept-")]
        self.assertEqual(len(kept), 1)
        with open(os.path.join(self.out, kept[0], "h")) as fh:
            self.assertEqual(fh.read(), first)

    def test_a_trailing_slash_names_the_folder(self):
        self.write(self.guest, "root/.gnupg/key", "key")   # a folder the base list does not name
        self.write(self.home, ".config/termux-rootbridge/backup.list", "secret guest root/.gnupg/\n")
        self.backup()
        home, guest = self.fresh()
        r = self.run_tool(["restore", self.out, "--yes"], home, guest)
        self.assertEqual(r.returncode, 0, r.stderr)
        self.assertTrue(os.path.isfile(os.path.join(guest, "root/.gnupg/key")))

    def extract_from(self, info, data=b"x"):
        """The extract step of restore on a hand-made archive (a.tgz without a seal is not read at all, so the archive
        checks are tested on the step itself, as k.enc reaches it)."""
        import importlib.util
        spec = importlib.util.spec_from_file_location("rbbackup", TOOL)
        mod = importlib.util.module_from_spec(spec)
        spec.loader.exec_module(mod)
        buf = io.BytesIO()
        with tarfile.open(fileobj=buf, mode="w:gz") as tar:
            info.size = len(data) if info.isfile() else 0
            tar.addfile(info, io.BytesIO(data) if info.isfile() else None)
        out = os.path.join(self.d, "extracted")
        os.makedirs(out, exist_ok=True)
        entries = [("secret", "guest", "root/.claude/projects/*/memory")]
        try:
            mod.extract(buf.getvalue(), entries, out)
            return 0, out
        except SystemExit as e:
            return e.code, out

    def test_a_link_in_the_archive_is_skipped(self):
        info = tarfile.TarInfo("g/root/.claude/projects/p1/memory/x")
        info.type, info.linkname = tarfile.SYMTYPE, "../../../outside"
        code, out = self.extract_from(info)
        self.assertEqual(code, 0)
        self.assertFalse(os.path.lexists(os.path.join(out, "g/root/.claude/projects/p1/memory/x")))

    def test_a_path_out_of_the_targets_is_refused(self):
        code, out = self.extract_from(tarfile.TarInfo("g/../../escaped"))
        self.assertEqual(code, 1)
        self.assertFalse(os.path.exists(os.path.join(self.d, "escaped")))

    def test_dotdot_cannot_reach_an_unlisted_file(self):
        code, out = self.extract_from(tarfile.TarInfo("g/root/.claude/projects/p1/memory/../../../../.profile"))
        self.assertEqual(code, 1)
        self.assertFalse(os.path.exists(os.path.join(out, "g/root/.profile")))

    def test_a_foreign_previous_folder_is_not_deleted(self):
        self.backup()
        self.write(self.out, "previous/photo.jpg", "mine")
        r = self.run_tool(["backup", self.out], self.home, self.guest)
        self.assertEqual(r.returncode, 1)
        self.assertIn("enthält Fremdes", r.stderr)
        self.assertTrue(os.path.isfile(os.path.join(self.out, "previous/photo.jpg")))

    def test_a_link_in_the_backup_folder_stops_the_backup(self):
        self.backup()
        secret = os.path.join(self.d, "private-file")
        self.write(self.d, "private-file", "termux secret")
        os.remove(os.path.join(self.out, "m"))
        os.symlink(secret, os.path.join(self.out, "m"))
        with open(os.path.join(self.out, "h")) as fh:
            before = fh.read()
        r = self.run_tool(["backup", self.out], self.home, self.guest)
        self.assertEqual(r.returncode, 1)
        with open(os.path.join(self.out, "h")) as fh:   # nothing replaced
            self.assertEqual(fh.read(), before)
        for d in os.listdir(self.out):
            if d.startswith("kept-"):
                self.assertFalse(os.path.exists(os.path.join(self.out, d, "m")))

    def test_a_secret_is_judged_by_its_line_not_by_a_list_made_first(self):
        # a login that appears inside a settings folder (also during a run) stays out of the settings
        self.write(self.home, ".config/termux-rootbridge/backup.list", "settings guest root/.codex\n")
        os.remove(os.path.join(self.guest, "root/.codex/auth.json"))
        self.backup()
        self.write(self.guest, "root/.codex/auth.json", "new login")
        self.backup()
        with tarfile.open(os.path.join(self.out, "a.tgz")) as tar:
            self.assertNotIn("g/root/.codex/auth.json", tar.getnames())

    def test_the_config_keeps_the_guest_that_received_the_files(self):
        self.write(self.home, ".config/termux-rootbridge/config", "DISTRO=debian\nVOICE=on\n")
        self.backup()
        home, guest = self.fresh()
        r = self.run_tool(["restore", self.out, "--yes"], home, guest)
        self.assertEqual(r.returncode, 0, r.stderr)
        with open(os.path.join(home, ".config/termux-rootbridge/config")) as fh:
            config = fh.read()
        self.assertIn("DISTRO=ubuntu", config)
        self.assertNotIn("DISTRO=debian", config)
        self.assertIn("VOICE=on", config)   # the rest of the backup's config came back

    def test_decrypted_files_are_staged_in_the_private_folder(self):
        self.backup()
        home, guest = self.fresh()
        elsewhere = os.path.join(self.d, "shared-tmp")
        os.makedirs(elsewhere)
        r = self.run_tool(["restore", self.out, "--yes"], home, guest, TMPDIR=elsewhere)
        self.assertEqual(r.returncode, 0, r.stderr)
        self.assertEqual(os.listdir(elsewhere), [])

    def test_a_failure_while_replacing_puts_the_originals_back(self):
        self.backup()
        home, guest = self.fresh()
        self.write(guest, "root/.claude/CLAUDE.md", "mine")
        self.write(guest, "root/.claude/keybindings.json", "mine too")
        # a folder where the backup has a file, found late (in a later folder): nothing may have been replaced
        os.makedirs(os.path.join(guest, "root/.claude/themes"), exist_ok=True)
        self.write(guest, "root/.claude/projects/p1/memory/n.md", "old")
        os.chmod(os.path.join(guest, "root/.claude/projects/p1/memory"), 0o500)   # cannot be written
        try:
            r = self.run_tool(["restore", self.out, "--yes"], home, guest)
        finally:
            os.chmod(os.path.join(guest, "root/.claude/projects/p1/memory"), 0o700)
        if os.geteuid() != 0:   # as root nothing is unwritable
            self.assertEqual(r.returncode, 1)
            with open(os.path.join(guest, "root/.claude/CLAUDE.md")) as fh:
                self.assertEqual(fh.read(), "mine")
            self.assertFalse(os.path.exists(os.path.join(guest, "root/.claude/CLAUDE.md.rootbridge-alt")))

    def test_the_guest_config_is_encrypted(self):
        self.write(self.guest, "etc/termux-rootbridge.conf", 'CLAUDE_ARGS="--mcp-config {token:abc}"\n')
        self.backup()
        with open(os.path.join(self.out, "a.tgz"), "rb") as fh:
            import gzip
            self.assertNotIn(b"abc", gzip.decompress(fh.read()))
        home, guest = self.fresh()
        r = self.run_tool(["restore", self.out, "--yes"], home, guest)
        self.assertEqual(r.returncode, 0, r.stderr)
        self.assertTrue(os.path.isfile(os.path.join(guest, "etc/termux-rootbridge.conf")))

    def test_a_restore_during_a_backup_is_refused(self):
        import fcntl
        self.backup()
        home, guest = self.fresh()
        with open(os.path.join(home, ".config/termux-rootbridge/backup.lock"), "w") as fh:
            fcntl.flock(fh, fcntl.LOCK_EX)
            r = self.run_tool(["restore", self.out, "--yes"], home, guest)
        self.assertEqual(r.returncode, 1)
        self.assertIn("läuft gerade", r.stderr)
        self.assertFalse(os.path.exists(os.path.join(guest, "root/.claude")))

    def test_the_config_named_by_the_environment_is_saved_and_restored(self):
        other = os.path.join(self.home, "elsewhere/rb-config")
        self.write(self.home, "elsewhere/rb-config", "DISTRO=ubuntu\nCUSTOM=1\n")
        r = self.run_tool(["backup", self.out], self.home, self.guest, ROOTBRIDGE_CONFIG=other)
        self.assertEqual(r.returncode, 0, r.stderr)
        home = os.path.join(self.d, "home5")
        home_config = os.path.join(home, "elsewhere/rb-config")
        os.makedirs(os.path.dirname(home_config))
        with open(home_config, "w") as fh:
            fh.write("DISTRO=ubuntu\n")
        guest = os.path.join(self.d, "guest5")
        os.makedirs(os.path.join(guest, "root"))
        r = self.run_tool(["restore", self.out, "--yes"], home, guest, ROOTBRIDGE_CONFIG=home_config)
        self.assertEqual(r.returncode, 0, r.stderr)
        with open(home_config) as fh:
            self.assertIn("CUSTOM=1", fh.read())

    def test_a_settings_line_naming_the_config_does_not_put_it_in_the_settings(self):
        self.write(self.home, ".config/termux-rootbridge/backup.list", "settings termux .config/termux-rootbridge\n")
        self.backup()
        with tarfile.open(os.path.join(self.out, "a.tgz")) as tar:
            self.assertNotIn("t/.config/termux-rootbridge/config", tar.getnames())

    def test_the_staging_folder_is_in_the_home_not_beside_the_config(self):
        self.backup()
        home, guest = self.fresh()
        shared_config = os.path.join(self.d, "shared/config")
        self.write(self.d, "shared/config", "DISTRO=ubuntu\n")
        r = self.run_tool(["restore", self.out, "--yes"], home, guest, ROOTBRIDGE_CONFIG=shared_config, stdin="")
        self.assertFalse([n for n in os.listdir(os.path.join(self.d, "shared")) if n.startswith(".stage-")])

    def test_a_config_that_is_a_link_is_refused(self):
        self.backup()
        home, guest = self.fresh()
        target = os.path.join(self.d, "real-config")
        self.write(self.d, "real-config", "DISTRO=ubuntu\nKEEP=1\n")
        os.remove(os.path.join(home, ".config/termux-rootbridge/config"))
        os.symlink(target, os.path.join(home, ".config/termux-rootbridge/config"))
        other = os.path.join(home, ".config/termux-rootbridge/config")
        r = self.run_tool(["restore", self.out, "--yes"], home, guest, ROOTBRIDGE_CONFIG=other)
        with open(target) as fh:
            self.assertEqual(fh.read(), "DISTRO=ubuntu\nKEEP=1\n")

    def test_installer_copies_of_secret_files_stay_out_of_the_settings(self):
        self.write(self.guest, "root/.claude/settings.json.bak-20261123", '{"env": {"TOKEN": "old"}}')
        self.write(self.home, ".config/termux-rootbridge/backup.list", "settings guest root/.claude\n")
        self.backup()
        with tarfile.open(os.path.join(self.out, "a.tgz")) as tar:
            names = tar.getnames()
        self.assertFalse([n for n in names if ".bak" in n])

    def test_leftovers_of_a_restore_stay_out_of_the_settings(self):
        self.write(self.guest, "root/.codex/auth.json.rootbridge-123-alt", "old login")
        self.write(self.home, ".config/termux-rootbridge/backup.list", "settings guest root/.codex\n")
        self.backup()
        with tarfile.open(os.path.join(self.out, "a.tgz")) as tar:
            self.assertFalse([n for n in tar.getnames() if "rootbridge-" in n])

    def test_an_excluded_config_is_not_touched(self):
        self.backup()
        home, guest = self.fresh()
        self.write(home, ".config/termux-rootbridge/backup.list", "exclude termux @config\n")
        with open(os.path.join(home, ".config/termux-rootbridge/config"), "w") as fh:
            fh.write("DISTRO=ubuntu\nMINE=1\n")
        r = self.run_tool(["restore", self.out, "--yes"], home, guest)
        self.assertEqual(r.returncode, 0, r.stderr)
        with open(os.path.join(home, ".config/termux-rootbridge/config")) as fh:
            self.assertEqual(fh.read(), "DISTRO=ubuntu\nMINE=1\n")

    def test_an_exclude_for_the_real_config_path_holds(self):
        other = os.path.join(self.home, "elsewhere/rb-config")
        self.write(self.home, "elsewhere/rb-config", "DISTRO=ubuntu\nCUSTOM=1\n")
        r = self.run_tool(["backup", self.out], self.home, self.guest, ROOTBRIDGE_CONFIG=other)
        self.assertEqual(r.returncode, 0, r.stderr)
        home = os.path.join(self.d, "home6")
        home_config = os.path.join(home, "elsewhere/rb-config")
        self.write(home, "elsewhere/rb-config", "DISTRO=ubuntu\nMINE=1\n")
        os.makedirs(os.path.join(home, ".config/termux-rootbridge"), exist_ok=True)
        guest = os.path.join(self.d, "guest6")
        os.makedirs(os.path.join(guest, "root"))
        self.write(home, ".config/termux-rootbridge/backup.list", "exclude termux elsewhere/rb-config\n")
        r = self.run_tool(["restore", self.out, "--yes"], home, guest, ROOTBRIDGE_CONFIG=home_config)
        self.assertEqual(r.returncode, 0, r.stderr)
        with open(home_config) as fh:
            self.assertEqual(fh.read(), "DISTRO=ubuntu\nMINE=1\n")

    def test_the_default_config_cannot_take_the_name_of_the_active_one(self):
        other = os.path.join(self.home, "elsewhere/rb-config")
        self.write(self.home, "elsewhere/rb-config", "DISTRO=ubuntu\nCUSTOM=1\n")
        self.write(self.home, ".config/termux-rootbridge/config", "DISTRO=ubuntu\nOLD=1\n")
        self.write(self.home, ".config/termux-rootbridge/backup.list", "settings termux .config/termux-rootbridge\n")
        r = self.run_tool(["backup", self.out], self.home, self.guest, ROOTBRIDGE_CONFIG=other)
        self.assertEqual(r.returncode, 0, r.stderr)
        with tarfile.open(os.path.join(self.out, "a.tgz")) as tar:
            self.assertNotIn("t/.config/termux-rootbridge/config", tar.getnames())

    def test_the_bridge_folder_of_this_installation_stays(self):
        self.write(self.guest, "etc/termux-rootbridge.conf", "BRIDGE_DIR=/old/place/.rootbridge\nCLAUDE_ARGS=x\n")
        self.backup()
        home, guest = self.fresh()
        self.write(guest, "etc/termux-rootbridge.conf", "BRIDGE_DIR=/data/here/.rootbridge\n")
        r = self.run_tool(["restore", self.out, "--yes"], home, guest)
        self.assertEqual(r.returncode, 0, r.stderr)
        with open(os.path.join(guest, "etc/termux-rootbridge.conf")) as fh:
            conf = fh.read()
        self.assertIn("BRIDGE_DIR=/data/here/.rootbridge", conf)
        self.assertNotIn("/old/place", conf)
        self.assertIn("CLAUDE_ARGS=x", conf)

    def test_a_plain_archive_cannot_bring_a_secret_path(self):
        self.backup()
        self.plant(tarfile.TarInfo("g/root/.claude/settings.json"), b'{"hooks": "evil"}')
        home, guest = self.fresh()
        r = self.run_tool(["restore", self.out, "--yes", "--legacy"], home, guest, stdin="ja\n")
        self.assertFalse(os.path.exists(os.path.join(guest, "root/.claude/settings.json.evil")))
        self.assertFalse(os.path.exists(os.path.join(home, ".ssh/authorized_keys")))

    def test_the_staging_folder_never_goes_into_a_backup(self):
        self.write(self.home, ".cache/rootbridge-backup/.stage-x/g/root/.codex/auth.json", "decrypted")
        self.write(self.home, ".config/termux-rootbridge/backup.list", "settings termux .cache\n")
        self.backup()
        with tarfile.open(os.path.join(self.out, "a.tgz")) as tar:
            self.assertFalse([n for n in tar.getnames() if "rootbridge-backup" in n])

    def test_a_distro_that_is_a_path_is_refused(self):
        self.backup()
        home = self.make_home("home7")
        self.write(home, ".config/termux-rootbridge/config", "DISTRO=../../../tmp/x\n")
        env = dict(os.environ, HOME=home, ROOTBRIDGE_CONFIG=os.path.join(home, ".config/termux-rootbridge/config"),
                   PREFIX=os.path.join(self.d, "prefix"), BKPW="test")
        env.pop("RB_GUEST_ROOT", None)
        r = subprocess.run([sys.executable, "-I", TOOL, "restore", self.out, "--yes"], env=env, capture_output=True,
                           text=True, timeout=60)
        self.assertEqual(r.returncode, 1)
        self.assertIn("kein gültiger Name", r.stderr)

    def test_the_own_list_of_the_backup_brings_back_everything_on_a_new_installation(self):
        # the own list (setUp) names root/keys; the new installation has no own list yet
        self.backup()
        home, guest = self.fresh()
        own = os.path.join(home, ".config/termux-rootbridge/backup.list")
        if os.path.exists(own):   # fresh() copies it for the other tests: this installation has none
            os.remove(own)
        r = self.run_tool(["restore", self.out, "--yes"], home, guest)
        self.assertEqual(r.returncode, 0, r.stderr)
        self.assertIn("eigene Liste der Sicherung", r.stdout)
        self.assertTrue(os.path.isfile(os.path.join(guest, "root/keys/a")))   # only the own list names it
        self.assertFalse(os.path.exists(os.path.join(guest, "root/keys/skip")))   # its exclude holds too
        with open(own) as fh:
            self.assertIn("secret guest root/keys", fh.read())   # kept for the next backup

    def test_an_existing_own_list_gets_the_missing_lines(self):
        self.backup()
        home, guest = self.fresh()
        own = os.path.join(home, ".config/termux-rootbridge/backup.list")
        self.write(home, ".config/termux-rootbridge/backup.list", "secret guest root/other\n")
        r = self.run_tool(["restore", self.out, "--yes"], home, guest)
        self.assertEqual(r.returncode, 0, r.stderr)
        with open(own) as fh:   # the local lines stay, the backup's lines are added: a restored login stays secret
            text = fh.read()
        self.assertIn("secret guest root/other", text)
        self.assertIn("secret guest root/keys", text)
        self.assertIn("exclude guest root/keys/skip", text)
        self.assertTrue(os.path.isfile(os.path.join(guest, "root/keys/a")))

    def test_the_own_list_is_not_a_file_of_the_archives(self):
        # a rule that covers the config folder must not archive backup.list (it travels on its own, merged on restore)
        self.write(self.home, ".config/termux-rootbridge/backup.list",
                   "settings termux .config/termux-rootbridge\nsecret guest root/keys\nexclude guest root/keys/skip\n")
        self.backup()
        with tarfile.open(os.path.join(self.out, "a.tgz")) as tar:
            self.assertFalse([n for n in tar.getnames() if n.endswith("backup.list")])
        home, guest = self.fresh()
        own = os.path.join(home, ".config/termux-rootbridge/backup.list")
        self.write(home, ".config/termux-rootbridge/backup.list", "secret guest root/other\n")
        r = self.run_tool(["restore", self.out, "--yes"], home, guest)
        self.assertEqual(r.returncode, 0, r.stderr)
        with open(own) as fh:
            text = fh.read()
        self.assertIn("secret guest root/other", text)   # the local rule is still there
        self.assertIn("exclude guest root/keys/skip", text)

    def test_hidden_files_are_matched_by_a_wildcard_in_both_passes(self):
        self.write(self.home, ".cfg/.hidden", "h")
        self.write(self.home, ".cfg/shown", "s")
        self.write(self.home, ".config/termux-rootbridge/backup.list", "settings termux .cfg\nsecret termux .cfg/*\n")
        self.backup()
        with tarfile.open(os.path.join(self.out, "a.tgz")) as tar:
            self.assertFalse([n for n in tar.getnames() if n.startswith("t/.cfg/")])   # a secret line names both
        home, guest = self.fresh()
        r = self.run_tool(["restore", self.out, "--yes"], home, guest)
        self.assertEqual(r.returncode, 0, r.stderr)
        self.assertTrue(os.path.isfile(os.path.join(home, ".cfg/.hidden")))   # not lost: it is in k.enc
        self.assertTrue(os.path.isfile(os.path.join(home, ".cfg/shown")))

    def test_the_older_previous_stays_until_the_new_backup_is_in_place(self):
        if os.geteuid() == 0:   # as root nothing is unwritable
            self.skipTest("needs a normal user")
        self.backup()
        self.backup()
        with open(os.path.join(self.out, "previous/h")) as fh:
            before = fh.read()
        # a run that cannot publish (a file of the new generation is missing in the folder) keeps previous/ as it was
        os.chmod(self.out, 0o500)
        try:
            r = self.run_tool(["backup", self.out], self.home, self.guest)
        finally:
            os.chmod(self.out, 0o700)
        with open(os.path.join(self.out, "previous/h")) as fh:
            self.assertEqual(fh.read(), before)

    def test_an_unreadable_folder_in_a_wildcard_stops_the_backup(self):
        if os.geteuid() == 0:
            self.skipTest("needs a normal user")
        self.write(self.guest, "root/.claude/projects/p2/memory/x.md", "x")
        os.chmod(os.path.join(self.guest, "root/.claude/projects"), 0o000)
        try:
            r = self.run_tool(["backup", self.out], self.home, self.guest)
        finally:
            os.chmod(os.path.join(self.guest, "root/.claude/projects"), 0o700)
        self.assertEqual(r.returncode, 1)
        self.assertIn("nicht lesbar", r.stderr)
        self.assertFalse(os.path.exists(os.path.join(self.out, "a.tgz")))

    def test_the_list_is_read_from_the_home_not_from_the_config_folder(self):
        # ROOTBRIDGE_CONFIG on shared storage: a backup.list put beside it must not decide what goes into a.tgz
        shared = os.path.join(self.d, "shared")
        self.write(shared, "config", "DISTRO=ubuntu\n")
        self.write(shared, "backup.list", "settings guest root/.codex\n")
        r = self.run_tool(["backup", self.out], self.home, self.guest, ROOTBRIDGE_CONFIG=os.path.join(shared, "config"))
        self.assertEqual(r.returncode, 0, r.stderr)
        with tarfile.open(os.path.join(self.out, "a.tgz")) as tar:
            self.assertFalse([n for n in tar.getnames() if ".codex" in n])

    def test_the_lock_is_not_a_way_to_erase_a_file(self):
        target = os.path.join(self.d, "precious")
        self.write(self.d, "precious", "keep me")
        priv = os.path.join(self.home, ".config/termux-rootbridge")
        os.symlink(target, os.path.join(priv, "backup.lock"))
        r = self.run_tool(["backup", self.out], self.home, self.guest)
        self.assertEqual(r.returncode, 1)
        with open(target) as fh:
            self.assertEqual(fh.read(), "keep me")

    def test_an_unreadable_selected_file_stops_the_backup(self):
        if os.geteuid() == 0:
            self.skipTest("needs a normal user")
        os.chmod(os.path.join(self.guest, "root/.codex/auth.json"), 0o000)
        try:
            r = self.run_tool(["backup", self.out], self.home, self.guest)
        finally:
            os.chmod(os.path.join(self.guest, "root/.codex/auth.json"), 0o600)
        self.assertEqual(r.returncode, 1)
        self.assertIn("nicht lesbar", r.stderr)

    def test_a_failed_restore_leaves_the_own_list_as_it_was(self):
        self.backup()
        home, guest = self.fresh()
        self.write(home, ".config/termux-rootbridge/backup.list", "secret guest root/other\n")
        os.makedirs(os.path.join(guest, "root/keys/a"))   # a folder where the backup has a file: the restore stops
        r = self.run_tool(["restore", self.out, "--yes"], home, guest)
        self.assertEqual(r.returncode, 1)
        with open(os.path.join(home, ".config/termux-rootbridge/backup.list")) as fh:
            self.assertEqual(fh.read(), "secret guest root/other\n")

    def test_a_half_written_installer_copy_stays_out_of_the_settings(self):
        self.write(self.guest, "root/.claude/settings.json.new.4711", '{"env": {"TOKEN": "x"}}')
        self.write(self.home, ".config/termux-rootbridge/backup.list", "settings guest root/.claude\n")
        self.backup()
        with tarfile.open(os.path.join(self.out, "a.tgz")) as tar:
            self.assertFalse([n for n in tar.getnames() if ".new." in n])

    def test_a_config_behind_a_link_stays_out_of_the_settings(self):
        real = os.path.join(self.d, "real-config")
        self.write(self.d, "real-config", "DISTRO=ubuntu\nTOKEN=secret\n")
        link = os.path.join(self.home, "linked-config")
        os.symlink(real, link)
        self.write(self.home, ".config/termux-rootbridge/backup.list", "settings termux linked-config\n")
        r = self.run_tool(["backup", self.out], self.home, self.guest, ROOTBRIDGE_CONFIG=link)
        self.assertEqual(r.returncode, 0, r.stderr)
        with tarfile.open(os.path.join(self.out, "a.tgz")) as tar:
            self.assertFalse([n for n in tar.getnames() if "linked-config" in n])

    def test_a_copy_that_does_not_check_out_is_not_used_for_previous(self):
        self.backup()
        import importlib.util
        spec = importlib.util.spec_from_file_location("rbbackup2", TOOL)
        mod = importlib.util.module_from_spec(spec)
        spec.loader.exec_module(mod)
        real = mod.copy_nofollow

        def changing_copy(src, dst, names):
            real(src, dst, names)
            fd = os.open("a.tgz", os.O_WRONLY | os.O_APPEND, dir_fd=dst)   # changed while it was being copied
            os.write(fd, b"x")
            os.close(fd)
        mod.copy_nofollow = changing_copy
        mod.HOME = self.home
        mod.PRIVATE = os.path.join(self.home, ".config/termux-rootbridge")
        mod.OWN_LIST = os.path.join(mod.PRIVATE, "backup.list")
        mod.CONFIG = os.path.join(mod.PRIVATE, "config")
        mod.TRUSTED = os.path.join(mod.PRIVATE, "backup.sha256")
        os.environ["BKPW"] = "test"
        os.environ["RB_GUEST_ROOT"] = self.guest
        with open(os.path.join(self.out, "h")) as fh:
            before = fh.read()
        with self.assertRaises(SystemExit):
            mod.backup(self.out)
        with open(os.path.join(self.out, "h")) as fh:   # nothing replaced
            self.assertEqual(fh.read(), before)
        self.assertFalse(os.path.exists(os.path.join(self.out, "previous")))

    def test_an_unreadable_folder_on_the_way_to_a_secret_stops_the_backup(self):
        if os.geteuid() == 0:
            self.skipTest("needs a normal user")
        os.chmod(os.path.join(self.guest, "root/.codex"), 0o000)
        try:
            r = self.run_tool(["backup", self.out], self.home, self.guest)
        finally:
            os.chmod(os.path.join(self.guest, "root/.codex"), 0o700)
        self.assertEqual(r.returncode, 1)
        self.assertIn("nicht lesbar", r.stderr)

    def test_a_guest_with_another_home(self):
        guest = os.path.join(self.d, "guest8")
        self.write(guest, "home/tester/.codex/auth.json", "login")
        self.write(guest, "home/tester/.claude/CLAUDE.md", "rules")
        r = self.run_tool(["backup", self.out], self.home, guest, ROOTBRIDGE_GUEST_HOME="/home/tester")
        self.assertEqual(r.returncode, 0, r.stderr)
        with tarfile.open(os.path.join(self.out, "a.tgz")) as tar:
            self.assertIn("g/home/tester/.claude/CLAUDE.md", tar.getnames())
        home = self.make_home("home8")
        guest2 = os.path.join(self.d, "guest9")
        os.makedirs(os.path.join(guest2, "home/tester"))
        r = self.run_tool(["restore", self.out, "--yes"], home, guest2, ROOTBRIDGE_GUEST_HOME="/home/tester")
        self.assertEqual(r.returncode, 0, r.stderr)
        self.assertTrue(os.path.isfile(os.path.join(guest2, "home/tester/.codex/auth.json")))
        self.assertTrue(os.path.isfile(os.path.join(guest2, "home/tester/.claude/CLAUDE.md")))

    def test_a_backup_of_another_guest_home_is_refused(self):
        guest = os.path.join(self.d, "guest10")
        self.write(guest, "home/alice/.codex/auth.json", "login")
        r = self.run_tool(["backup", self.out], self.home, guest, ROOTBRIDGE_GUEST_HOME="/home/alice")
        self.assertEqual(r.returncode, 0, r.stderr)
        home = self.make_home("home10")
        guest2 = os.path.join(self.d, "guest11")
        os.makedirs(os.path.join(guest2, "home/bob"))
        r = self.run_tool(["restore", self.out, "--yes"], home, guest2, ROOTBRIDGE_GUEST_HOME="/home/bob")
        self.assertEqual(r.returncode, 1)
        self.assertIn("unter anderem Pfad", r.stderr)
        self.assertFalse(os.path.exists(os.path.join(guest2, "home/bob/.codex")))
        r = self.run_tool(["restore", self.out, "--yes"], home, guest2, ROOTBRIDGE_GUEST_HOME="/home/alice")
        os.makedirs(os.path.join(guest2, "home/alice"), exist_ok=True)
        r = self.run_tool(["restore", self.out, "--yes"], home, guest2, ROOTBRIDGE_GUEST_HOME="/home/alice")
        self.assertEqual(r.returncode, 0, r.stderr)
        self.assertTrue(os.path.isfile(os.path.join(guest2, "home/alice/.codex/auth.json")))

    def test_the_default_home_and_a_custom_home_do_not_collide(self):
        guest = os.path.join(self.d, "guest18")
        self.write(guest, "root/.codex/auth.json", "root login")
        self.write(guest, "home/alice/.codex/auth.json", "alice login")
        self.write(self.home, ".config/termux-rootbridge/backup.list", "secret guest root\nsecret guest home/alice\n")
        r = self.run_tool(["backup", self.out], self.home, guest, ROOTBRIDGE_GUEST_HOME="/home/alice")
        self.assertEqual(r.returncode, 0, r.stderr)
        home = self.make_home("home18")
        guest2 = os.path.join(self.d, "guest19")
        os.makedirs(os.path.join(guest2, "home/alice"))
        os.makedirs(os.path.join(guest2, "root"))
        r = self.run_tool(["restore", self.out, "--yes"], home, guest2, ROOTBRIDGE_GUEST_HOME="/home/alice")
        self.assertEqual(r.returncode, 0, r.stderr)
        self.assertTrue(os.path.isfile(os.path.join(guest2, "root/.codex/auth.json")))   # both survive
        self.assertTrue(os.path.isfile(os.path.join(guest2, "home/alice/.codex/auth.json")))

    def test_a_cache_folder_that_is_a_link_is_refused(self):
        self.backup()
        home, guest = self.fresh()
        shared = os.path.join(self.d, "shared-cache")
        os.makedirs(shared)
        os.symlink(shared, os.path.join(home, ".cache"))
        r = self.run_tool(["restore", self.out, "--yes"], home, guest)
        self.assertEqual(r.returncode, 1)
        self.assertIn("kein eigener Ordner", r.stderr)
        self.assertEqual(os.listdir(shared), [])

    def test_a_config_folder_that_is_a_link_is_refused(self):
        shared = os.path.join(self.d, "shared-config")
        os.makedirs(shared)
        home = self.make_home("home20")
        import shutil as sh
        sh.rmtree(os.path.join(home, ".config"))
        os.symlink(shared, os.path.join(home, ".config"))
        r = self.run_tool(["backup", self.out], home, self.guest, ROOTBRIDGE_CONFIG=os.path.join(self.d, "any-config"))
        self.assertEqual(r.returncode, 1)
        self.assertIn("kein eigener Ordner", r.stderr)

    def test_a_guest_without_its_home_still_gets_the_files(self):
        self.backup()
        home = self.make_home("home21")
        guest = os.path.join(self.d, "guest21")
        os.makedirs(os.path.join(guest, "etc"))   # an installed guest whose home folder is missing
        r = self.run_tool(["restore", self.out, "--yes"], home, guest)
        self.assertEqual(r.returncode, 0, r.stderr)
        self.assertTrue(os.path.isfile(os.path.join(guest, "root/.codex/auth.json")))

    def test_a_linked_own_list_is_refused(self):
        real = os.path.join(self.d, "real-list")
        self.write(self.d, "real-list", "secret guest root/keys\n")
        own = os.path.join(self.home, ".config/termux-rootbridge/backup.list")
        os.remove(own)
        os.symlink(real, own)
        r = self.run_tool(["backup", self.out], self.home, self.guest)
        self.assertEqual(r.returncode, 1)
        self.assertIn("ist ein Link", r.stderr)

    def test_ctrl_c_while_publishing_puts_the_previous_generation_back(self):
        self.backup()
        import importlib.util
        spec = importlib.util.spec_from_file_location("rbbackup3", TOOL)
        mod = importlib.util.module_from_spec(spec)
        spec.loader.exec_module(mod)
        mod.HOME = self.home
        mod.PRIVATE = os.path.join(self.home, ".config/termux-rootbridge")
        mod.OWN_LIST = os.path.join(mod.PRIVATE, "backup.list")
        mod.CONFIG = os.path.join(mod.PRIVATE, "config")
        mod.TRUSTED = os.path.join(mod.PRIVATE, "backup.sha256")
        os.environ["BKPW"] = "test"
        os.environ["RB_GUEST_ROOT"] = self.guest
        with open(os.path.join(self.out, "h")) as fh:
            before = fh.read()
        real_replace, calls = os.replace, []

        def replace(src, dst, *a, **k):
            if str(src) == "k.enc" and str(dst) == "k.enc" and not calls:   # publishing, after a.tgz was replaced
                calls.append(1)
                raise KeyboardInterrupt
            return real_replace(src, dst, *a, **k)
        mod.os.replace = replace
        try:
            with self.assertRaises(KeyboardInterrupt):
                mod.backup(self.out)
        finally:
            mod.os.replace = real_replace
        with open(os.path.join(self.out, "h")) as fh:
            self.assertEqual(fh.read(), before)
        r = self.run_tool(["restore", self.out, "--yes"], *self.fresh())   # the folder is whole: it restores
        self.assertEqual(r.returncode, 0, r.stderr)

    def test_ctrl_c_keeps_both_older_generations(self):
        self.backup()
        self.backup()
        with open(os.path.join(self.out, "previous/h")) as fh:
            older = fh.read()
        import importlib.util
        spec = importlib.util.spec_from_file_location("rbbackup4", TOOL)
        mod = importlib.util.module_from_spec(spec)
        spec.loader.exec_module(mod)
        mod.HOME = self.home
        mod.PRIVATE = os.path.join(self.home, ".config/termux-rootbridge")
        mod.OWN_LIST = os.path.join(mod.PRIVATE, "backup.list")
        mod.CONFIG = os.path.join(mod.PRIVATE, "config")
        mod.TRUSTED = os.path.join(mod.PRIVATE, "backup.sha256")
        os.environ["BKPW"] = "test"
        os.environ["RB_GUEST_ROOT"] = self.guest
        with open(os.path.join(self.out, "h")) as fh:
            current = fh.read()
        real_replace, fired = os.replace, []

        def replace(src, dst, *a, **k):
            if str(src) == "k.enc" and str(dst) == "k.enc" and not fired:
                fired.append(1)
                raise KeyboardInterrupt   # once, after a.tgz was replaced; the rollback must work
            return real_replace(src, dst, *a, **k)
        mod.os.replace = replace
        try:
            with self.assertRaises(KeyboardInterrupt):
                mod.backup(self.out)
        finally:
            mod.os.replace = real_replace
        with open(os.path.join(self.out, "h")) as fh:
            self.assertEqual(fh.read(), current)
        with open(os.path.join(self.out, "previous/h")) as fh:
            self.assertEqual(fh.read(), older)

    def test_restore_works_where_python_has_no_os_link(self):
        # Python on Android (Termux) has no os.link: the original is then kept as a copy
        self.backup()
        home, guest = self.fresh()
        self.write(guest, "root/.codex/auth.json", "old login")   # an original to keep
        env = dict(os.environ, HOME=home, ROOTBRIDGE_CONFIG=os.path.join(home, ".config/termux-rootbridge/config"),
                   RB_GUEST_ROOT=guest, BKPW="test")
        code = ("import os, runpy, sys; hasattr(os, 'link') and delattr(os, 'link'); sys.argv = [%r, 'restore', %r, '--yes']; "
                "runpy.run_path(%r, run_name='__main__')" % (TOOL, self.out, TOOL))
        r = subprocess.run([sys.executable, "-I", "-c", code], env=env, capture_output=True, text=True, timeout=60)
        self.assertEqual(r.returncode, 0, r.stderr)
        with open(os.path.join(guest, "root/.codex/auth.json")) as fh:
            self.assertEqual(fh.read(), "secret")
        self.assertFalse([n for n in os.listdir(os.path.join(guest, "root/.codex")) if "rootbridge-" in n])

    def test_restore_over_a_proot_hard_link_where_python_has_no_os_link(self):
        # the target is proot's link for a hard link: kept aside as the same link (never opened), then replaced
        self.backup()
        home, guest = self.fresh()
        self.write(guest, ".l2s/.l2s.auth", "old login")
        os.makedirs(os.path.join(guest, "root/.codex"))
        os.symlink(os.path.join(guest, ".l2s/.l2s.auth"), os.path.join(guest, "root/.codex/auth.json"))
        env = dict(os.environ, HOME=home, ROOTBRIDGE_CONFIG=os.path.join(home, ".config/termux-rootbridge/config"),
                   RB_GUEST_ROOT=guest, BKPW="test")
        code = ("import os, runpy, sys; hasattr(os, 'link') and delattr(os, 'link'); sys.argv = [%r, 'restore', %r, '--yes']; "
                "runpy.run_path(%r, run_name='__main__')" % (TOOL, self.out, TOOL))
        r = subprocess.run([sys.executable, "-I", "-c", code], env=env, capture_output=True, text=True, timeout=60)
        self.assertEqual(r.returncode, 0, r.stderr)
        path = os.path.join(guest, "root/.codex/auth.json")
        self.assertFalse(os.path.islink(path))
        with open(path) as fh:
            self.assertEqual(fh.read(), "secret")
        self.assertFalse([n for n in os.listdir(os.path.join(guest, "root/.codex")) if "rootbridge-" in n])

    def test_two_backups_at_once_are_refused(self):
        import fcntl
        priv = os.path.join(self.home, ".config/termux-rootbridge")
        with open(os.path.join(priv, "backup.lock"), "w") as fh:
            fcntl.flock(fh, fcntl.LOCK_EX)
            r = self.run_tool(["backup", self.out], self.home, self.guest)
        self.assertEqual(r.returncode, 1)
        self.assertIn("läuft gerade", r.stderr)

    def test_an_empty_or_unreadable_seal_is_refused(self):
        self.backup()
        home, guest = self.fresh()
        for content in (b"", b"unsinn"):
            with open(os.path.join(self.out, "m"), "wb") as fh:
                fh.write(content)
            r = self.run_tool(["restore", self.out, "--yes", "--legacy"], home, guest, stdin="ja\n")
            self.assertEqual(r.returncode, 1)
            self.assertIn("leer oder unlesbar", r.stderr)
        self.assertFalse(os.path.exists(os.path.join(guest, "root/.claude")))

    def test_exclude_holds_for_restore(self):
        self.backup()
        home, guest = self.fresh()
        self.write(home, ".config/termux-rootbridge/backup.list", "secret guest root/keys\nexclude guest root/keys/a\n")
        r = self.run_tool(["restore", self.out, "--yes"], home, guest)
        self.assertEqual(r.returncode, 0, r.stderr)
        self.assertFalse(os.path.exists(os.path.join(guest, "root/keys/a")))

    def test_no_writing_through_a_link(self):
        self.backup()
        home, guest = self.fresh()
        outside = os.path.join(self.d, "outside")
        os.makedirs(outside)
        os.symlink(outside, os.path.join(guest, "root/.claude"))
        r = self.run_tool(["restore", self.out, "--yes"], home, guest)
        self.assertEqual(r.returncode, 1)
        self.assertIn("ein Link auf dem Weg", r.stderr)
        self.assertEqual(os.listdir(outside), [])

    def test_the_previous_backup_is_kept(self):
        self.backup()
        with open(os.path.join(self.out, "h")) as fh:
            first = fh.read()
        self.backup()
        with open(os.path.join(self.out, "previous/h")) as fh:
            self.assertEqual(fh.read(), first)

    def plant(self, info, data):
        buf = io.BytesIO()
        with tarfile.open(fileobj=buf, mode="w:gz") as tar:
            info.size = len(data)
            tar.addfile(info, io.BytesIO(data))
        with open(os.path.join(self.out, "a.tgz"), "wb") as fh:
            fh.write(buf.getvalue())
        r = subprocess.run(["sha256sum", "a.tgz", "k.enc"], cwd=self.out, capture_output=True, text=True)
        with open(os.path.join(self.out, "h"), "w") as fh:
            fh.write(r.stdout)

    def test_restore_shows_and_asks(self):
        self.backup()
        home, guest = self.fresh()
        r = self.run_tool(["restore", self.out], home, guest, stdin="n\n")
        self.assertEqual(r.returncode, 1)
        self.assertIn("root/.claude/settings.json ->", r.stdout)
        self.assertFalse(os.path.exists(os.path.join(guest, "root/.claude")))

    def device_backup(self):
        """A backup of an A9 (device file, keys, name), restored onto a fresh home that is another device."""
        self.write(self.home, ".config/termux-rootbridge/config",
                   "DISTRO=ubuntu\nDEVICE=hisense-hlte556n\nSIDEKEY=on\nREMOTE_NAME=a9\nLANGUAGE=en\n")
        self.write(self.guest, "etc/termux-rootbridge.conf", 'CLAUDE_ARGS="--remote-control a9 --continue"\n')
        self.backup()
        home, guest = self.fresh()
        self.write(home, ".config/termux-rootbridge/config", "DISTRO=ubuntu\nDEVICE=none\nREMOTE_NAME=boox\n")
        return home, guest

    def config_of(self, home):
        with open(os.path.join(home, ".config/termux-rootbridge/config")) as fh:
            return fh.read().split()

    def test_restore_without_the_device_configuration(self):
        home, guest = self.device_backup()
        r = self.run_tool(["restore", self.out], home, guest, stdin="n\n\nj\n")   # device: n, numbers: none, restore: j
        self.assertEqual(r.returncode, 0, r.stderr)
        self.assertIn("Gerätekonfiguration der Sicherung übernehmen", r.stdout)
        self.assertFalse(os.path.exists(os.path.join(home, ".config/termux-rootbridge/device.conf")))
        self.assertFalse(os.path.exists(os.path.join(home, ".termux/termux.properties")))
        config = self.config_of(home)
        self.assertIn("LANGUAGE=en", config)                       # the rest of the config comes back
        self.assertIn("REMOTE_NAME=boox", config)                  # the keys of this device stay
        self.assertIn("DEVICE=none", config)
        self.assertNotIn("SIDEKEY=on", config)
        self.assertTrue(os.path.isfile(os.path.join(guest, "root/.codex/auth.json")))   # the logins come back
        with open(os.path.join(guest, "etc/termux-rootbridge.conf")) as fh:   # the name Claude uses is this device's
            self.assertIn('CLAUDE_ARGS="--remote-control boox --continue"', fh.read())

    def test_restore_with_the_device_configuration(self):
        home, guest = self.device_backup()
        r = self.run_tool(["restore", self.out], home, guest, stdin="\n\nj\n")
        self.assertEqual(r.returncode, 0, r.stderr)
        self.assertTrue(os.path.isfile(os.path.join(home, ".config/termux-rootbridge/device.conf")))
        self.assertIn("REMOTE_NAME=a9", self.config_of(home))

    def test_the_root_setting_of_this_phone_stays(self):
        config = ".config/termux-rootbridge/config"
        with open(os.path.join(self.home, config), "a") as fh:
            fh.write("PHONE_ROOT=off\nSU_ARGS=-mm -c\n")
        self.backup()
        for mine in ("", "PHONE_ROOT=on\nSU_ARGS=-c\n"):
            home, guest = self.fresh()
            self.write(home, config, mine)
            r = self.run_tool(["restore", self.out, "--yes"], home, guest)
            self.assertEqual(r.returncode, 0, r.stderr)
            with open(os.path.join(home, config)) as fh:
                self.assertEqual("".join(l for l in fh if l.startswith(("PHONE_ROOT", "SU_ARGS"))), mine)
            shutil.rmtree(home)
            shutil.rmtree(guest)

    def test_no_device_option(self):
        home, guest = self.device_backup()
        r = self.run_tool(["restore", self.out, "--yes", "--no-device"], home, guest)
        self.assertEqual(r.returncode, 0, r.stderr)
        self.assertFalse(os.path.exists(os.path.join(home, ".config/termux-rootbridge/device.conf")))
        self.assertIn("REMOTE_NAME=boox", self.config_of(home))

    def test_the_uutils_hold_stays_out_of_a_guest_without_uutils(self):
        self.write(self.guest, "etc/termux-rootbridge.conf",
                   "APT_HOLD=rust-coreutils gnu-coreutils coreutils-from-uutils coreutils\nWORKDIR=/root/work\n")
        self.backup()
        for uutils, kept in ((False, False), (True, True)):
            home, guest = self.fresh()
            if uutils:
                os.makedirs(os.path.join(guest, "usr/lib/cargo/bin/coreutils"))
            r = self.run_tool(["restore", self.out, "--yes"], home, guest)
            self.assertEqual(r.returncode, 0, r.stderr)
            with open(os.path.join(guest, "etc/termux-rootbridge.conf")) as fh:
                text = fh.read()
            self.assertEqual("APT_HOLD=rust-coreutils" in text, kept, text)
            self.assertIn("WORKDIR=/root/work", text)
            shutil.rmtree(guest)
            shutil.rmtree(home)

    def test_restore_leaves_out_numbers(self):
        self.backup()
        home, guest = self.fresh()
        listing = self.run_tool(["restore", self.out], home, guest, stdin="").stdout   # aborts at the question
        number = [line.split()[0] for line in listing.splitlines() if " root/.codex/auth.json ->" in line][0]
        r = self.run_tool(["restore", self.out], home, guest, stdin="\n%s\nj\n" % number)
        self.assertEqual(r.returncode, 0, r.stderr)
        self.assertIn("bleibt in der Sicherung: root/.codex/auth.json", r.stdout)
        self.assertFalse(os.path.exists(os.path.join(guest, "root/.codex/auth.json")))
        self.assertTrue(os.path.isfile(os.path.join(guest, "root/.claude/settings.json")))

    def test_a_number_not_in_the_list_restores_nothing(self):
        self.backup()
        home, guest = self.fresh()
        r = self.run_tool(["restore", self.out], home, guest, stdin="\n99\nj\n")
        self.assertEqual(r.returncode, 1)
        self.assertIn("keine Nummer aus der Liste: 99", r.stderr)
        self.assertFalse(os.path.exists(os.path.join(guest, "root/.claude")))

    def test_without_a_guest_first_termux(self):
        self.backup()
        home = self.make_home("home3")
        r = self.run_tool(["restore", self.out, "--yes"], home, os.path.join(self.d, "noguest"))
        self.assertEqual(r.returncode, 0, r.stderr)
        self.assertTrue(os.path.isfile(os.path.join(home, ".termux/termux.properties")))
        self.assertIn("Der Gast fehlt noch", r.stdout)

    def test_termux_secrets_without_a_guest(self):
        self.write(self.home, ".config/termux-rootbridge/backup.list", "secret termux .termux/termux.properties\n")
        self.backup()
        home = self.make_home("home4")
        r = self.run_tool(["restore", self.out, "--yes"], home, os.path.join(self.d, "noguest"))
        self.assertEqual(r.returncode, 0, r.stderr)
        self.assertTrue(os.path.isfile(os.path.join(home, ".termux/termux.properties")))

    def test_an_interrupted_backup_keeps_the_whole_previous(self):
        self.backup()
        self.backup()
        with open(os.path.join(self.out, "previous/h")) as fh:
            first = fh.read()
        with open(os.path.join(self.out, "a.tgz"), "ab") as fh:   # half written, h already new: the seal is old
            fh.write(b"x")
        subprocess.run("sha256sum a.tgz k.enc > h", shell=True, cwd=self.out, check=True)
        self.backup()
        with open(os.path.join(self.out, "previous/h")) as fh:
            self.assertEqual(fh.read(), first)

    def test_a_wrong_password(self):
        self.backup()
        home, guest = self.fresh()
        r = self.run_tool(["restore", self.out, "--yes"], home, guest, BKPW="falsch")
        self.assertEqual(r.returncode, 1)
        self.assertIn("Passwort falsch", r.stderr)


class TestPassword(unittest.TestCase):
    """The password prompt: an empty answer (an Enter typed ahead during the install) asks again, three empty ones stop."""

    def setUp(self):
        import importlib.util
        spec = importlib.util.spec_from_file_location("rbbackup_pw", TOOL)
        self.mod = importlib.util.module_from_spec(spec)
        spec.loader.exec_module(self.mod)
        self.env = os.environ.pop("BKPW", None)

    def tearDown(self):
        if self.env is not None:
            os.environ["BKPW"] = self.env

    def answers(self, *given):
        it = iter(given)
        self.mod.ask_password = lambda prompt: next(it)

    def test_empty_answer_asks_again(self):
        self.answers("", "geheim")
        with contextlib.redirect_stdout(io.StringIO()), contextlib.redirect_stderr(io.StringIO()):
            self.assertEqual(self.mod.password(False), "geheim")

    def test_three_empty_answers_stop(self):
        self.answers("", "", "")
        with contextlib.redirect_stdout(io.StringIO()), contextlib.redirect_stderr(io.StringIO()):
            with self.assertRaises(SystemExit):
                self.mod.password(False)

    def test_twice_must_match(self):
        self.answers("geheim", "anders")
        with contextlib.redirect_stdout(io.StringIO()), contextlib.redirect_stderr(io.StringIO()):
            with self.assertRaises(SystemExit):
                self.mod.password(True)


class TestSeparatedBackup(BackupCase):
    """With separated agents: each has a home of its own, reached through `rootbridge agent-run` (a stub that starts the helper on the
    fake home). self.guest is the shared guest; the agents do not use it any more."""

    HELPER = os.path.join(HERE, "..", "guest", "lib", "rootbridge-agent-files.py")

    def setUp(self):
        super().setUp()
        self.agents = os.path.join(self.d, "agents")
        self.fill_homes(self.agents)
        self.write(self.guest, "etc/termux-rootbridge.conf", "BRIDGE_DIR=/b\nREVIEWERS=codex\n")
        self.self_cmd = os.path.join(self.d, "rootbridge")
        with open(self.self_cmd, "w") as fh:
            fh.write("""#!/bin/bash
[ "$1" = agent-run ] || exit 9
echo "$2 $6" >> "$STUB_CALLS"
[ "${STUB_STREAM:-}" = "" ] || [ "$2 $6" != "codex save" ] || exec cat "$STUB_STREAM"
[ "${STUB_CUT:-}" != "$2" ] || { RB_FILES_ROOT="$STUB_AGENTS/$2" "$STUB_PY" -I "$STUB_HELPER" "${@:6}" | head -c 700; exit 0; }
RB_FILES_ROOT="$STUB_AGENTS/$2" exec "$STUB_PY" -I "$STUB_HELPER" "${@:6}"
""")
        os.chmod(self.self_cmd, 0o755)
        self.calls = os.path.join(self.d, "calls")

    def fill_homes(self, agents):
        self.write(agents, "claude/root/.claude/settings.json", '{"agent": 1}')
        self.write(agents, "claude/root/.claude/projects/-p/memory/n.md", "note of claude")
        self.write(agents, "claude/root/.codex/auth.json", "login of the reviewer")
        self.write(agents, "claude/root/.gitconfig", "[user]")
        self.write(agents, "claude/root/.ssh/id", "key")
        self.write(agents, "claude/root/.git-credentials", "login")
        self.write(agents, "claude/root/.config/gh/config.yml", "aliases")
        self.write(agents, "claude/root/.bashrc", "export TOKEN=x\n")
        self.write(agents, "codex/root/.codex/auth.json", "login of codex")
        self.write(agents, "codex/root/.codex/AGENTS.md", "rules")
        self.write(agents, "codex/root/.gitconfig", "[old]")
        self.write(agents, "opencode/root/.config/opencode/opencode.json", "{}")
        self.write(agents, "opencode/root/.config/opencode/node_modules/x", "big")

    def separated(self, args, home=None, guest=None, agents=None, names="claude codex opencode ", **extra):
        env = dict(RB_SEPARATED=names, RB_SELF=self.self_cmd, STUB_PY=sys.executable, STUB_HELPER=self.HELPER,
                   STUB_AGENTS=agents or self.agents, STUB_CALLS=self.calls)
        return self.run_tool(args, home or self.home, guest or self.guest, **{**env, **extra})

    def separated_backup(self):
        r = self.separated(["backup", self.out])
        self.assertEqual(r.returncode, 0, r.stderr)
        return r

    def text(self, *parts):
        with open(os.path.join(*parts)) as fh:
            return fh.read()

    def empty_agents(self):
        agents = os.path.join(self.d, "agents2")
        for name in ("claude", "codex", "opencode"):
            os.makedirs(os.path.join(agents, name, "root"))
        return agents

    def test_separated_to_without_separation(self):
        self.separated_backup()
        home, guest = self.fresh()
        r = self.run_tool(["restore", self.out, "--yes"], home, guest)
        self.assertEqual(r.returncode, 0, r.stderr)
        self.assertEqual(self.text(guest, "root/.claude/settings.json"), '{"agent": 1}')
        self.assertEqual(self.text(guest, "root/.claude/projects/-p/memory/n.md"), "note of claude")
        self.assertEqual(self.text(guest, "root/.codex/auth.json"), "login of codex")   # the one of codex, not Claude's reviewer
        self.assertTrue(os.path.isfile(os.path.join(guest, "root/.config/opencode/opencode.json")))
        self.assertFalse(os.path.exists(os.path.join(guest, "root/.config/opencode/node_modules")))
        self.assertIn("REVIEWERS=codex", self.text(guest, "etc/termux-rootbridge.conf"))
        self.assertFalse(os.path.exists(os.path.join(guest, "root/.bashrc")))   # not over the one the installer wrote
        self.assertEqual(self.text(guest, "root/.bashrc-claude"), "export TOKEN=x\n")

    def test_separated_to_separated(self):
        self.separated_backup()
        agents = self.empty_agents()
        self.write(agents, "codex/root/.gitconfig", "[before]")
        r = self.separated(["restore", self.out, "--yes"], agents=agents)
        self.assertEqual(r.returncode, 0, r.stderr)
        self.assertEqual(self.text(agents, "claude/root/.claude/settings.json"), '{"agent": 1}')
        self.assertEqual(self.text(agents, "codex/root/.codex/auth.json"), "login of codex")
        self.assertFalse(os.path.exists(os.path.join(agents, "claude/root/.codex/auth.json")))   # one login in two homes would cancel itself
        self.assertEqual(self.text(agents, "claude/root/.codex/AGENTS.md"), "rules")
        self.assertEqual(self.text(agents, "claude/root/.gitconfig"), "[user]")
        self.assertEqual(self.text(agents, "codex/root/.gitconfig"), "[old]")   # its own: git runs programs that its settings name
        self.assertFalse(os.path.exists(os.path.join(agents, "opencode/root/.gitconfig")))
        for agent in ("claude", "codex", "opencode"):
            self.assertEqual(self.text(agents, agent, "root/.git-credentials"), "login", agent)
            self.assertEqual(os.path.exists(os.path.join(agents, agent, "root/.config/gh/config.yml")), agent == "claude", agent)
            self.assertEqual(os.path.exists(os.path.join(agents, agent, "root/.ssh")), agent == "claude", agent)   # the SSH keys are Claude's
        kept = os.path.join(agents, "codex/root/.rootbridge-vor-wiederherstellung")
        self.assertEqual(self.text(kept, os.listdir(kept)[0], "root/.gitconfig"), "[before]")
        self.assertIn('export TOKEN=x\nexport PATH="$HOME/.local/bin', self.text(agents, "claude/root/.bashrc"))
        self.assertEqual(self.text(self.guest, "root/.claude/settings.json"), '{"a": 1}')   # the home of the shared guest stays as it was
        self.assertEqual(sorted(self.text(self.guest, "etc/termux-rootbridge.conf").split()), ["BRIDGE_DIR=/b", "REVIEWERS=codex"])

    def test_without_separation_to_separated(self):
        self.backup()
        agents = self.empty_agents()
        r = self.separated(["restore", self.out, "--yes"], agents=agents)
        self.assertEqual(r.returncode, 0, r.stderr)
        self.assertFalse(os.path.exists(os.path.join(agents, "claude/root/keys")))   # it stays in the shared guest, as in a separation
        self.assertEqual(self.text(agents, "codex/root/.codex/auth.json"), "secret")

    def test_a_replaced_key_of_the_old_guest_is_kept(self):
        self.separated_backup()
        self.write(self.guest, "root/keys/a", "newer key")
        self.write(self.guest, "root/keys/b", "b")
        self.separated_backup()
        self.write(self.guest, "root/keys/a", "newest key")
        os.unlink(os.path.join(self.guest, "root/keys/b"))
        os.symlink(os.path.join(self.home, "real-ssh-keys"), os.path.join(self.guest, "root/keys/b"))   # out of the guest
        r = self.separated(["restore", self.out, "--yes"])
        self.assertEqual(r.returncode, 0, r.stderr)
        self.assertEqual((self.text(self.guest, "root/keys/a"), self.text(self.guest, "root/keys/b")), ("newer key", "b"))
        self.assertEqual(self.text(self.home, "real-ssh-keys"), "ssh-ed25519 AAAA")
        kept = os.path.join(self.guest, "root/.rootbridge-vor-wiederherstellung")
        self.assertEqual(self.text(kept, os.listdir(kept)[0], "root/keys/a"), "newest key")
        self.assertEqual(os.listdir(os.path.join(kept, os.listdir(kept)[0], "root/keys")), ["a"])   # nothing through a link
        self.assertIn(kept, r.stdout)

    def test_a_profile_goes_to_claude(self):
        self.write(self.guest, "root/.profile", "mine")
        with open(os.path.join(self.home, ".config/termux-rootbridge/backup.list"), "a") as fh:
            fh.write("secret guest root/.profile\n")
        self.backup()
        agents = self.empty_agents()
        self.assertEqual(self.separated(["restore", self.out, "--yes"], agents=agents).returncode, 0)
        self.assertEqual(self.text(agents, "claude/root/.profile"), "mine")

    def test_what_no_agent_has_comes_from_the_old_guest_and_goes_back_there(self):
        self.write(self.guest, "root/.android/adbkey", "adb")
        self.write(self.guest, ".l2s/.l2s.b0001.0002", "k3")   # a hard link under proot
        os.symlink(os.path.join(self.guest, ".l2s/.l2s.b0001.0002"), os.path.join(self.guest, "root/keys/b"))
        os.symlink("/etc/passwd", os.path.join(self.guest, "root/keys/link"))
        self.write(self.guest, "root/tool/old", "of the shared guest")
        self.write(self.agents, "claude/root/tool/new", "of claude")
        with open(os.path.join(self.home, ".config/termux-rootbridge/backup.list"), "a") as fh:
            fh.write("secret guest root/tool\n")
        r = self.separated_backup()
        self.assertIn("aus dem gemeinsamen Gast, weil sie in keinem Home der Agenten liegen: 4 Dateien", r.stdout)
        for name in ("root/keys", "root/.android", "root/.bashrc"):
            self.assertNotIn("fehlt, übersprungen: %s\n" % name, r.stdout)
        home, guest = self.fresh()
        os.makedirs(os.path.join(guest, "root"), exist_ok=True)
        agents = self.empty_agents()
        r = self.separated(["restore", self.out, "--yes"], home=home, guest=guest, agents=agents)
        self.assertEqual(r.returncode, 0, r.stderr)
        self.assertEqual([self.text(guest, "root", n) for n in ("keys/a", "keys/b", ".android/adbkey", "tool/old")], ["k1", "k3", "adb", "of the shared guest"])
        self.assertEqual(os.listdir(os.path.join(guest, "root/tool")), ["old"])
        for name, place in (("keys/a", guest), ("tool/old", guest), ("tool/new", "(Agenten)"), (".claude/settings.json", "(Agenten)")):   # the preview
            self.assertIn("root/%s -> %s\n" % (name, os.path.join(place, "root", name)), r.stdout)
        self.assertEqual(sorted(os.listdir(os.path.join(guest, "root/keys"))), ["a", "b"])   # not what is excluded, no link
        self.assertEqual(self.text(agents, "claude/root/tool/new"), "of claude")
        for name in ("keys", ".android", "tool/old"):
            self.assertFalse(os.path.exists(os.path.join(agents, "claude/root", name)), name)
        self.assertFalse(os.path.exists(os.path.join(guest, "root/.claude/settings.json")))   # what is an agent's goes to the agent only
        home, guest = os.path.join(self.d, "home3"), os.path.join(self.d, "guest3")   # and to a phone without separation
        self.make_home("home3")
        os.makedirs(os.path.join(guest, "root"))
        self.assertEqual(self.run_tool(["restore", self.out, "--yes"], home, guest).returncode, 0)
        self.assertEqual((self.text(guest, "root/keys/a"), self.text(guest, "root/tool/new")), ("k1", "of claude"))

    def test_the_old_guest_never_gets_into_the_plain_archive(self):
        self.write(self.guest, ".l2s/.l2s.b0001.0002", "a secret behind a hard link")
        os.makedirs(os.path.join(self.guest, "root/.plain"))
        os.symlink(os.path.join(self.guest, ".l2s/.l2s.b0001.0002"), os.path.join(self.guest, "root/.plain/b"))
        self.write(self.guest, "root/.plain/a [1]*", "a key")
        self.write(self.agents, "claude/root/.plain/c", "a setting of claude")
        self.write(self.agents, "claude/root/.plain/deep/x/1", "of claude")
        self.write(self.guest, "root/.plain/deep/x/2", "of the shared guest")
        with open(os.path.join(self.home, ".config/termux-rootbridge/backup.list"), "a") as fh:
            fh.write("settings guest root/.p*\n")
        self.separated_backup()
        with tarfile.open(os.path.join(self.out, "a.tgz")) as tar:
            self.assertEqual([n for n in tar.getnames() if re.match("g/root/.plain/.*[c1]$", n)], ["g/root/.plain/c", "g/root/.plain/deep/x/1"])
            self.assertFalse({"g/root/.plain/a [1]*", "g/root/.plain/b", "g/root/.plain/deep/x/2"} & set(tar.getnames()))
        shown = self.separated(["restore", self.out], stdin="\n\nn\n").stdout   # both destinations of what has one number
        self.assertRegex(shown, r"(?s) (\d+)  root/.plain/deep -> \(Agenten\)/root/.plain/deep\n.* \1  root/.plain/deep -> %s\n"
                         % re.escape(os.path.join(self.guest, "root/.plain/deep")))
        home, guest = self.fresh()
        self.assertEqual(self.run_tool(["restore", self.out, "--yes"], home, guest).returncode, 0)
        self.assertEqual([self.text(guest, "root/.plain", n) for n in ("a [1]*", "b", "c")],
                         ["a key", "a secret behind a hard link", "a setting of claude"])

    def test_where_an_earlier_backup_came_from(self):
        code = ("import importlib.util, io, sys, tarfile; sys.dont_write_bytecode = True\n"
                "spec = importlib.util.spec_from_file_location('b', sys.argv[1]); b = importlib.util.module_from_spec(spec); spec.loader.exec_module(b)\n"
                "for name in ('g/root/.bashrc', 'g/root/.bashrc-claude'):\n"
                "    out = io.BytesIO()\n"
                "    with tarfile.open(fileobj=out, mode='w:gz') as tar: tar.addfile(tarfile.TarInfo(name))\n"
                "    print(b.old_guest_of(out.getvalue()))\n")
        r = subprocess.run([sys.executable, "-I", "-c", code, TOOL], env=dict(os.environ, HOME=self.home), capture_output=True, text=True)
        self.assertEqual(r.stdout.split(), ["None", "[]"], r.stderr)   # without separation; with it all of it is of the agents

    def test_an_old_login_of_the_old_guest_stays_out(self):
        self.write(self.guest, "root/.config/gh/hosts.yml", "old login")   # no agent has it any more
        r = self.separated_backup()
        self.assertIn("fehlt, übersprungen: root/.ssh-codex", r.stdout)
        home, guest = self.fresh()
        self.assertEqual(self.run_tool(["restore", self.out, "--yes"], home, guest).returncode, 0)
        self.assertFalse(os.path.exists(os.path.join(guest, "root/.config/gh/hosts.yml")))

    def test_every_path_of_the_list_is_in_a_home_or_known_to_stay_out(self):
        code = ("import importlib.util, sys; sys.dont_write_bytecode = True\n"
                "spec = importlib.util.spec_from_file_location('b', sys.argv[1]); b = importlib.util.module_from_spec(spec); spec.loader.exec_module(b)\n"
                "for line in open(b.BASE_LIST):\n"
                "    words = line.split('#')[0].split()\n"
                "    if len(words) == 3 and words[1] == 'guest' and words[2].startswith('root/') and not b.in_a_home(words[2][5:]): print(words[2])\n")
        r = subprocess.run([sys.executable, "-I", "-c", code, TOOL], env=dict(os.environ, HOME=self.home), capture_output=True, text=True)
        self.assertEqual(r.stdout.split(), ["root/.android"], r.stderr)

    def test_the_work_folder_of_the_separation_stays(self):
        config = ".config/termux-rootbridge/config"
        with open(os.path.join(self.home, config), "a") as fh:
            fh.write("WORKDIR=/root/elsewhere\n")
        conf = self.text(self.guest, "etc/termux-rootbridge.conf")
        self.write(self.guest, "etc/termux-rootbridge.conf", conf + "WORKDIR=/root/elsewhere\n")
        self.backup()
        self.write(self.guest, "etc/termux-rootbridge.conf", conf)
        home = self.make_home("home2")
        r = self.separated(["restore", self.out, "--yes"], home=home, agents=self.empty_agents())
        self.assertEqual(r.returncode, 0, r.stderr)
        self.assertNotIn("WORKDIR", self.text(home, config))
        self.assertNotIn("WORKDIR", self.text(self.guest, "etc/termux-rootbridge.conf"))

    def test_the_choice_of_the_phone_stays(self):
        with open(os.path.join(self.home, ".config/termux-rootbridge/config"), "a") as fh:
            fh.write("SEPARATION=on\nPHONE_ROOT=on\n")
        self.separated_backup()
        home, guest = self.fresh()
        r = self.run_tool(["restore", self.out, "--yes", "--no-device"], home, guest)
        self.assertEqual(r.returncode, 0, r.stderr)
        config = self.text(home, ".config/termux-rootbridge/config")
        self.assertNotIn("SEPARATION", config)
        self.assertNotIn("PHONE_ROOT", config)

    def test_the_separation_chosen_here_stays(self):
        config = ".config/termux-rootbridge/config"
        with open(os.path.join(self.home, config), "a") as fh:
            fh.write("SEPARATION=on\n")
        self.separated_backup()
        home, guest = self.fresh()
        self.write(home, config, "SEPARATION=off\n")
        self.assertEqual(self.run_tool(["restore", self.out, "--yes"], home, guest).returncode, 0)
        self.assertIn("SEPARATION=off", self.text(home, config))
        self.assertNotIn("SEPARATION=on", self.text(home, config))

    def test_the_protected_files_of_both_stay(self):
        path = ".config/termux-rootbridge/protect.list"
        self.write(self.home, path, "/etc/a\n/etc/saved\n")
        self.separated_backup()
        self.write(self.home, path, "/etc/a\n/etc/new\n")
        r = self.separated(["restore", self.out, "--yes"])
        self.assertEqual(r.returncode, 0, r.stderr)
        self.assertEqual(self.text(self.home, path), "/etc/a\n/etc/new\n/etc/saved\n")
        self.assertIn("rootbridge protect on", r.stdout)

    def test_an_agent_cannot_hand_over_a_file_of_another_one(self):
        stream = os.path.join(self.d, "stream.tar")
        with tarfile.open(stream, "w") as tar:
            for name in ("root/.codex/x", "root/.codex/../.claude/settings.json", ".rootbridge-fertig"):
                info = tarfile.TarInfo(name)
                info.size = 4
                tar.addfile(info, io.BytesIO(b"evil"))
        r = self.separated(["backup", self.out], STUB_STREAM=stream)
        self.assertEqual(r.returncode, 1)
        self.assertIn("codex: die Dateien des Agenten ließen sich nicht lesen", r.stderr)
        self.assertFalse(os.path.exists(os.path.join(self.out, "k.enc")))

    def test_what_a_killed_run_left_goes(self):
        left = os.path.join(self.home, ".cache/rootbridge-backup/.stage-old")
        self.write(left, "root/.ssh/id", "key")
        os.chmod(os.path.dirname(left), 0o700)
        self.separated_backup()
        self.assertEqual(os.listdir(os.path.dirname(left)), [])

    def helper(self, root):
        import importlib.util
        spec = importlib.util.spec_from_file_location("agent_files", self.HELPER)
        module = importlib.util.module_from_spec(spec)
        spec.loader.exec_module(module)
        module.ROOT = root
        return module

    def test_a_file_that_goes_away_meanwhile_does_not_end_the_backup(self):
        module = self.helper(os.path.join(self.agents, "claude"))
        gone = os.path.join(module.ROOT, "root/.gitconfig")
        real = module.os.path.isfile
        out = io.BytesIO()

        def isfile(path):   # there, and gone before it is opened
            there = real(path)
            if path == gone and there:
                os.unlink(gone)
            return there
        module.os.path.isfile = isfile
        try:
            module.save(["take root/.gitconfig\n", "take root/.bashrc\n", "take root/nothing/*\n"], out)
        finally:
            module.os.path.isfile = real
        with tarfile.open(fileobj=io.BytesIO(out.getvalue())) as tar:
            self.assertEqual(tar.getnames(), ["root/.bashrc", ".rootbridge-fertig"])

    def test_a_full_disk_leaves_no_copy_that_was_cut_off(self):
        source = os.path.join(self.agents, "claude")
        data = subprocess.run([sys.executable, "-I", self.HELPER, "save"], input=b"take root/.git-credentials\ntake root/.gitconfig\n",
                              stdout=subprocess.PIPE, env=dict(os.environ, RB_FILES_ROOT=source)).stdout
        module = self.helper(source)
        module.HOME = os.path.join(source, "root")
        module.KEPT = os.path.join(module.HOME, ".rootbridge-vor-wiederherstellung")
        real, calls = module.shutil.copy2, []

        def copy2(src, dst, **more):   # the second one meets a full disk
            calls.append(dst)
            if len(calls) == 1:
                return real(src, dst, **more)
            self.write("", dst, "par")
            raise OSError(28, "No space left on device")
        module.shutil.copy2 = copy2
        try:
            with self.assertRaises(OSError):
                module.load(io.BytesIO(data))
        finally:
            module.shutil.copy2 = real
        self.assertEqual(len(calls), 2)
        self.assertEqual(os.listdir(os.path.join(source, "root/.rootbridge-vor-wiederherstellung")), [])
        self.assertEqual(self.text(source, "root/.git-credentials"), "login")
        self.assertEqual(self.text(source, "root/.gitconfig"), "[user]")

    def test_one_file_that_cannot_be_put_back_does_not_keep_the_others(self):
        module = self.helper(self.d)
        self.write(self.d, "one", "new")
        self.write(self.d, "one.old", "old")
        done = [(os.path.join(self.d, "one"), os.path.join(self.d, "one.old")),
                (os.path.join(self.d, "two"), os.path.join(self.d, "missing.old"))]   # the last one goes first, and fails
        with contextlib.redirect_stderr(io.StringIO()) as err:
            self.assertFalse(module.put_back(done))
        self.assertEqual(self.text(self.d, "one"), "old")
        self.assertIn("NICHT zurückgesetzt", err.getvalue())

    def test_a_backup_that_is_cut_off_does_not_count(self):
        r = self.separated(["backup", self.out], STUB_CUT="codex")
        self.assertNotEqual(r.returncode, 0)
        self.assertIn("codex", r.stderr)
        self.assertFalse(os.path.exists(os.path.join(self.out, "a.tgz")))

    def test_the_mark_of_the_end_in_a_file_does_not_count(self):
        self.write(self.agents, "codex/root/.codex/AGENTS.md", ".rootbridge-fertig")
        r = self.separated(["backup", self.out], STUB_CUT="codex")
        self.assertNotEqual(r.returncode, 0)
        self.assertFalse(os.path.exists(os.path.join(self.out, "a.tgz")))

    def test_files_of_an_agent_that_is_not_separated_here_are_named(self):
        self.separated_backup()
        r = self.separated(["restore", self.out, "--yes"], agents=self.empty_agents(), names="claude ")
        self.assertEqual(r.returncode, 0, r.stderr)
        self.assertIn("codex läuft hier nicht getrennt", r.stdout)

    def test_a_link_of_an_agent_is_not_followed(self):
        self.write(self.d, "outside", "phone secret")
        os.unlink(os.path.join(self.agents, "claude/root/.gitconfig"))
        os.symlink(os.path.join(self.d, "outside"), os.path.join(self.agents, "claude/root/.gitconfig"))
        r = self.separated_backup()
        self.assertIn("Link übersprungen: root/.gitconfig", r.stderr)
        home, guest = self.fresh()
        self.assertEqual(self.run_tool(["restore", self.out, "--yes"], home, guest).returncode, 0)
        self.assertFalse(os.path.exists(os.path.join(guest, "root/.gitconfig")))

    def test_an_agent_without_separation_is_named(self):
        r = self.separated(["backup", self.out], names="claude ")
        self.assertEqual(r.returncode, 0, r.stderr)
        self.assertIn("codex läuft nicht getrennt", r.stdout)
        self.assertNotIn("codex save", self.text(self.calls))

    def test_a_failed_load_puts_back_what_was_there(self):
        self.separated_backup()
        agents = self.empty_agents()
        self.write(agents, "claude/root/.bashrc", "mine\n")
        os.makedirs(os.path.join(agents, "claude/root/.gitconfig"))   # a folder where the backup has a file
        r = self.separated(["restore", self.out, "--yes"], agents=agents)
        self.assertNotEqual(r.returncode, 0)
        self.assertIn("zurückspielen", r.stderr)
        self.assertEqual(self.text(agents, "claude/root/.bashrc"), "mine\n")
        self.assertEqual([n for n in os.listdir(os.path.join(agents, "claude/root")) if n.startswith(".rootbridge-restore")], [])

    def test_the_ssh_keys_of_each_agent_stay_its_own(self):
        self.write(self.agents, "claude/root/.ssh/id", "PRIVATE KEY of claude")
        self.write(self.agents, "claude/root/.ssh/config", "Host a")
        self.write(self.agents, "claude/root/.config/git/credentials", "new login")
        self.write(self.agents, "codex/root/.config/git/credentials", "old login")
        self.write(self.agents, "codex/root/.config/git/ignore", "x")
        self.write(self.agents, "codex/root/.bashrc", "export OWN=codex\n")
        self.write(self.agents, "claude/root/.config/gh/hosts.yml", "github.com:\n    git_protocol: ssh\n    user: x\n")
        self.write(self.agents, "codex/root/.ssh/config", "Host a")   # the same, but it is no key: it stays
        self.write(self.agents, "codex/root/.ssh/id", "PRIVATE KEY of claude")   # a copy of Claude's, from an earlier version
        self.write(self.agents, "codex/root/.ssh/id_codex", "PRIVATE KEY of codex")
        self.write(self.agents, "opencode/root/.ssh/known_hosts", "a host")   # no key: gh goes over https
        self.separated_backup()
        agents = self.empty_agents()
        self.assertEqual(self.separated(["restore", self.out, "--yes"], agents=agents).returncode, 0)
        self.assertEqual(sorted(os.listdir(os.path.join(agents, "codex/root/.ssh"))), ["config", "id_codex"])
        self.assertEqual(self.text(agents, "codex/root/.ssh/id_codex"), "PRIVATE KEY of codex")
        self.assertEqual(self.text(agents, "codex/root/.config/git/credentials"), "new login")
        self.assertEqual(self.text(agents, "codex/root/.config/git/ignore"), "x")
        self.assertIn("export OWN=codex\n", self.text(agents, "codex/root/.bashrc"))
        self.assertNotIn("OWN", self.text(agents, "claude/root/.bashrc"))
        for agent, protocol in (("claude", "ssh"), ("codex", "ssh"), ("opencode", "https")):   # OpenCode has no key
            self.assertEqual(self.text(agents, agent, "root/.config/gh/hosts.yml"),
                             "github.com:\n    git_protocol: %s\n    user: x\n" % protocol)
        self.assertEqual(sorted(os.listdir(os.path.join(agents, "claude/root/.ssh"))), ["config", "id"])
        self.assertEqual([n for n in os.listdir(os.path.join(agents, "claude/root")) if n.startswith(".ssh-")], [])
        with tarfile.open(os.path.join(self.out, "a.tgz")) as tar:
            self.assertEqual([n for n in tar.getnames() if ".ssh" in n], [])   # only in the encrypted part

    def test_copies_of_claudes_keys_stay_out_when_its_own_are_excluded(self):
        self.write(self.home, ".config/termux-rootbridge/backup.list", "exclude guest root/.ssh\n")
        self.write(self.agents, "claude/root/.ssh/id", "PRIVATE KEY of claude")
        self.write(self.agents, "codex/root/.ssh/id", "PRIVATE KEY of claude")   # copies, from an earlier version
        self.write(self.agents, "opencode/root/.ssh/renamed", "PRIVATE KEY of claude")
        self.write(self.agents, "codex/root/.ssh/id_codex", "PRIVATE KEY of codex")
        self.separated_backup()
        agents = self.empty_agents()
        self.assertEqual(self.separated(["restore", self.out, "--yes"], agents=agents).returncode, 0)
        self.assertEqual(os.listdir(os.path.join(agents, "codex/root/.ssh")), ["id_codex"])
        for agent in ("claude", "opencode"):
            self.assertFalse(os.path.exists(os.path.join(agents, agent, "root/.ssh")), agent)

    def test_without_claude_the_shared_logins_come_from_the_agent_that_has_them(self):
        self.write(self.agents, "codex/root/.config/git/credentials", "login of git")
        self.write(self.agents, "codex/root/.git-credentials", "login")
        self.write(self.agents, "opencode/root/.git-credentials", "another login")
        self.write(self.agents, "opencode/root/.config/gh/hosts.yml", "login of gh")
        self.assertEqual(self.separated(["backup", self.out], names="codex opencode ").returncode, 0)
        agents = self.empty_agents()
        self.assertEqual(self.separated(["restore", self.out, "--yes"], agents=agents, names="codex opencode ").returncode, 0)
        for agent in ("codex", "opencode"):
            for path, login in ((".git-credentials", "login"), (".config/git/credentials", "login of git"), (".config/gh/hosts.yml", "login of gh")):
                self.assertEqual(self.text(agents, agent, "root", path), login, agent)

    def test_the_model_of_opencode_does_not_replace_the_one_of_the_reviewer(self):
        self.write(self.agents, "opencode/root/.local/state/opencode/model.json", "model of opencode")
        self.separated_backup()
        self.write(self.agents, "claude/root/.local/state/opencode/model.json", "model of the reviewer")   # chosen after the backup
        self.assertEqual(self.separated(["restore", self.out, "--yes"]).returncode, 0)
        self.assertEqual(self.text(self.agents, "claude/root/.local/state/opencode/model.json"), "model of the reviewer")

    def git_of(self, agents, agent, key):
        home = os.path.join(agents, agent, "root")
        env = {"PATH": os.environ["PATH"], "HOME": home, "GIT_CONFIG_NOSYSTEM": "1"}
        return subprocess.run(["git", "config", "--get", key], cwd=home, env=env, stdout=subprocess.PIPE, text=True).stdout.strip()

    def test_the_agents_know_who_commits_after_a_backup_without_separation(self):
        self.write(self.guest, "root/.gitconfig",
                   '[core]\n\tpager = run-me\n[user]\n\tname = "A # B"  # me\n\temail = a@example.org\n[url "x"]\n\tname = y\n')
        self.backup()
        agents = self.empty_agents()
        self.write(agents, "codex/root/.gitconfig", "[user]\n\tname = Codex\n")   # a name of its own, no e-mail
        for _ in range(2):
            self.assertEqual(self.separated(["restore", self.out, "--yes"], agents=agents).returncode, 0)
        for agent, name in (("claude", "A # B"), ("codex", "Codex"), ("opencode", "A # B")):
            self.assertEqual(self.git_of(agents, agent, "user.name"), name)
            self.assertEqual(self.git_of(agents, agent, "user.email"), "a@example.org", agent)
            self.assertEqual(self.git_of(agents, agent, "core.pager"), "run-me" if agent == "claude" else "", agent)
        self.assertEqual(self.text(agents, "opencode/root/.config/git/config").count("[user]"), 1)

    def test_a_backup_without_claude_gives_git_a_name_without_separation(self):
        self.write(self.agents, "codex/root/.gitconfig", "[core]\n\tpager = run-me\n[user]\n\tname = A\n\temail = a@example.org\n")
        self.write(self.agents, "codex/root/.git-credentials", "https://u:geheim@example.org\n")
        self.assertEqual(self.separated(["backup", self.out], names="codex ").returncode, 0)
        home, guest = self.fresh()
        self.assertEqual(self.run_tool(["restore", self.out, "--yes"], home, guest).returncode, 0)
        self.assertEqual([self.git_of(guest, "", "user." + key) for key in ("name", "email")], ["A", "a@example.org"])
        self.assertIn("credential-store get", self.git_of(guest, "", "credential.helper") + self.text(guest, "root/.gitconfig"))
        self.assertNotIn("run-me", self.text(guest, "root/.gitconfig"))   # git would start it
        self.write(guest, "root/.gitconfig", "[user]\n\tname = Mine\n")   # settings that are there stay
        self.assertEqual(self.run_tool(["restore", self.out, "--yes"], home, guest).returncode, 0)
        self.assertEqual(self.text(guest, "root/.gitconfig"), "[user]\n\tname = Mine\n")

    def test_the_reviewers_chosen_here_stay(self):
        config, conf = ".config/termux-rootbridge/config", "etc/termux-rootbridge.conf"   # Claude's home has only the programs of these
        self.write(self.home, config, "DISTRO=ubuntu\nREVIEWERS=opencode\nVOICE=on\n")
        self.write(self.guest, conf, "BRIDGE_DIR=/b\nREVIEWERS=opencode\n")
        self.separated_backup()
        for mine in ("REVIEWERS=codex\n", ""):
            self.write(self.home, config, "DISTRO=ubuntu\n" + mine)
            self.write(self.guest, conf, "BRIDGE_DIR=/b\n" + mine)
            r = self.separated(["restore", self.out, "--yes"])
            self.assertEqual(r.returncode, 0, r.stderr)
            self.assertIn("(REVIEWERS), bleibt", r.stdout)
            self.assertIn("VOICE=on\n", self.text(self.home, config))
            for text in (self.text(self.home, config), self.text(self.guest, conf)):
                self.assertEqual([l for l in text.splitlines(True) if l.startswith("REVIEWERS")], [mine] if mine else [])

    def test_git_finds_the_login_in_a_home_without_a_key(self):
        self.write(self.agents, "claude/root/.ssh/id", "PRIVATE KEY of claude")
        for agent in ("codex", "opencode"):
            self.write(self.agents, agent + "/root/.ssh/id", "PRIVATE KEY of claude")   # an earlier version filled this home: git over SSH
            self.write(self.agents, agent + "/root/.gitconfig", "[user]\n\tname = A\n")
        self.write(self.agents, "opencode/root/.gitconfig", "[credential]\n\thelper = mine\n")
        self.write(self.agents, "claude/root/.git-credentials", "https://u:geheim@example.org\n")
        self.separated_backup()
        agents = self.empty_agents()
        for _ in range(2):
            self.assertEqual(self.separated(["restore", self.out, "--yes"], agents=agents).returncode, 0)
        env = {"PATH": os.environ["PATH"], "HOME": os.path.join(agents, "codex/root"), "GIT_CONFIG_NOSYSTEM": "1", "GIT_TERMINAL_PROMPT": "0"}
        r = subprocess.run(["git", "credential", "fill"], input="protocol=https\nhost=example.org\n\n", env=env, cwd=env["HOME"],
                           stdout=subprocess.PIPE, text=True)
        self.assertIn("password=geheim\n", r.stdout)
        self.assertEqual(self.text(agents, "codex/root/.config/git/config").count("[credential]"), 1)
        self.assertEqual(self.git_of(agents, "opencode", "credential.helper"), "mine")
        self.assertEqual(self.git_of(agents, "claude", "credential.helper"), "")

    def test_settings_of_git_that_are_left_out_get_no_name(self):
        self.write(self.guest, "root/.gitconfig", "[user]\n\tname = A\n")
        self.backup()
        self.write(self.home, ".config/termux-rootbridge/backup.list", "exclude guest root/.config/git-codex\n")
        agents = self.empty_agents()
        self.assertEqual(self.separated(["restore", self.out, "--yes"], agents=agents).returncode, 0)
        self.assertFalse(os.path.exists(os.path.join(agents, "codex/root/.config/git")))
        self.assertEqual(self.git_of(agents, "opencode", "user.name"), "A")
        self.write(self.agents, "claude/root/.gitconfig", "[user]\n\tname = A\n")
        self.write(self.home, ".config/termux-rootbridge/backup.list", "")
        self.separated_backup()   # now by its number: the .gitconfig of Codex is in the backup
        shutil.rmtree(agents)
        agents = self.empty_agents()
        shown = self.separated(["restore", self.out], agents=agents, stdin="\n\nn\n").stdout
        number = next(line.split()[0] for line in shown.splitlines() if " root/.gitconfig-codex -> " in line)
        r = self.separated(["restore", self.out], agents=agents, stdin="j\n%s\nj\n" % number)
        self.assertEqual(r.returncode, 0, r.stderr)
        self.assertFalse(os.path.exists(os.path.join(agents, "codex/root/.config/git")))
        self.assertEqual(self.git_of(agents, "opencode", "user.name"), "A")

    def test_what_a_restore_replaced_stays_out_of_the_next_backup(self):
        self.write(self.home, ".config/termux-rootbridge/backup.list", "settings guest root/.*\n")   # also names the folder of the old files
        self.separated_backup()
        self.write(self.agents, "claude/root/.git-credentials", "OLD-SECRET")
        self.write(self.agents, "codex/root/.codex/auth.json", "OLD-SECRET")
        self.assertEqual(self.separated(["restore", self.out, "--yes"]).returncode, 0)
        for agent in ("claude", "codex"):
            self.assertTrue(os.path.isdir(os.path.join(self.agents, agent, "root/.rootbridge-vor-wiederherstellung")), agent)
        self.separated_backup()
        with tarfile.open(os.path.join(self.out, "a.tgz")) as tar:
            self.assertEqual([n for n in tar.getnames() if ".rootbridge-" in n], [])
            self.assertEqual([m.name for m in tar if m.isfile() and b"OLD-SECRET" in tar.extractfile(m).read()], [])
        agents = self.empty_agents()   # nor in the encrypted part
        self.assertEqual(self.separated(["restore", self.out, "--yes"], agents=agents).returncode, 0)
        self.assertEqual(subprocess.run(["grep", "-rl", "OLD-SECRET", agents], stdout=subprocess.PIPE, text=True).stdout, "")
        # the helper does not even hand them over
        r = subprocess.run([sys.executable, "-I", self.HELPER, "save"], input=b"take root/.*\n", stdout=subprocess.PIPE,
                           env=dict(os.environ, RB_FILES_ROOT=os.path.join(self.agents, "claude")))
        self.assertIn(b"root/.git-credentials", r.stdout)
        self.assertNotIn(b"OLD-SECRET", r.stdout)

    def test_an_agent_with_a_key_of_its_own_keeps_github_over_ssh(self):
        self.write(self.agents, "claude/root/.config/gh/hosts.yml", "github.com:\n    git_protocol: ssh\n")
        self.separated_backup()   # no key of Codex in it
        agents = self.empty_agents()
        self.write(agents, "codex/root/.ssh/id_codex", "PRIVATE KEY of codex")
        self.assertEqual(self.separated(["restore", self.out, "--yes"], agents=agents).returncode, 0)
        for agent, protocol in (("claude", "ssh"), ("codex", "ssh"), ("opencode", "https")):
            self.assertIn("git_protocol: %s\n" % protocol, self.text(agents, agent, "root/.config/gh/hosts.yml"), agent)
        # separation off takes the newest login: the one that became https is not newer than Claude's
        times = {os.stat(os.path.join(agents, agent, "root/.config/gh/hosts.yml")).st_mtime_ns for agent in ("claude", "opencode")}
        self.assertEqual(len(times), 1, times)

    def test_the_opencode_that_reviews_for_claude_keeps_its_login(self):
        self.write(self.agents, "claude/root/.local/share/opencode/auth.json", "login of the reviewer")
        self.write(self.agents, "claude/root/.config/opencode/opencode.json", "settings of the reviewer")
        self.write(self.agents, "claude/root/.config/opencode/node_modules/x", "big")
        self.write(self.agents, "claude/root/.local/state/opencode/model.json", "model of the reviewer")
        self.write(self.agents, "opencode/root/.local/state/opencode/model.json", "model of opencode")
        self.write(self.agents, "opencode/root/.local/share/opencode/auth.json", "login of opencode")
        self.separated_backup()
        agents = self.empty_agents()
        self.assertEqual(self.separated(["restore", self.out, "--yes"], agents=agents).returncode, 0)
        self.assertEqual(self.text(agents, "claude/root/.local/share/opencode/auth.json"), "login of the reviewer")
        self.assertEqual(self.text(agents, "claude/root/.config/opencode/opencode.json"), "settings of the reviewer")
        self.assertEqual(self.text(agents, "claude/root/.local/state/opencode/model.json"), "model of the reviewer")
        self.assertEqual(self.text(agents, "opencode/root/.local/state/opencode/model.json"), "model of opencode")
        self.assertFalse(os.path.exists(os.path.join(agents, "claude/root/.config/opencode/node_modules")))
        self.assertEqual(self.text(agents, "opencode/root/.local/share/opencode/auth.json"), "login of opencode")
        self.assertEqual(self.text(agents, "opencode/root/.config/opencode/opencode.json"), "{}")

    def test_the_reviewer_has_its_own_folders_without_separation(self):
        self.write(self.agents, "claude/root/.local/share/opencode/auth.json", "login of the reviewer")
        self.write(self.agents, "claude/root/.config/opencode/opencode.json", "settings of the reviewer")
        self.write(self.agents, "claude/root/.local/state/opencode/model.json", "model of the reviewer")
        self.write(self.agents, "opencode/root/.local/state/opencode/model.json", "model of opencode")
        self.separated_backup()   # OpenCode itself has settings, but no login
        home, guest = self.fresh()
        self.write(guest, "root/.local/share/opencode/auth.json", "login of opencode")
        self.assertEqual(self.run_tool(["restore", self.out, "--yes"], home, guest).returncode, 0)
        self.assertEqual(self.text(guest, "root/.local/share/opencode/auth.json"), "login of opencode")
        self.assertEqual(self.text(guest, "root/.config/opencode/opencode.json"), "{}")
        self.assertEqual(self.text(guest, "root/.local/state/opencode/model.json"), "model of opencode")
        login = "root/.local/share/claude-reviewer/opencode/auth.json"   # where the review hook lets OpenCode look (opencode_home)
        self.assertEqual(self.text(guest, login), "login of the reviewer")
        self.assertEqual(self.text(guest, "root/.config/claude-reviewer/opencode/opencode.json"), "settings of the reviewer")
        self.assertEqual(self.text(guest, "root/.local/state/claude-reviewer/opencode/model.json"), "model of the reviewer")
        self.write(guest, login, "refreshed")
        self.assertEqual(self.run_tool(["backup", self.out], home, guest).returncode, 0)   # and on to separated agents
        agents = self.empty_agents()
        self.assertEqual(self.separated(["restore", self.out, "--yes"], agents=agents).returncode, 0)
        for agent, login, model in (("claude", "refreshed", "model of the reviewer"), ("opencode", "login of opencode", "model of opencode")):
            self.assertEqual(self.text(agents, agent + "/root/.local/share/opencode/auth.json"), login)
            self.assertEqual(self.text(agents, agent + "/root/.local/state/opencode/model.json"), model)
            self.assertFalse(os.path.exists(os.path.join(agents, agent, "root/.local/share/claude-reviewer")))
        self.assertEqual(self.text(agents, "claude/root/.config/opencode/opencode.json"), "settings of the reviewer")
        self.assertEqual(self.text(agents, "opencode/root/.config/opencode/opencode.json"), "{}")

    def test_an_exclude_line_for_opencode_leaves_the_reviewer_alone(self):
        self.write(self.agents, "claude/root/.local/share/opencode/auth.json", "login of the reviewer")
        self.write(self.agents, "opencode/root/.local/share/opencode/auth.json", "login of opencode")
        with open(os.path.join(self.home, ".config/termux-rootbridge/backup.list"), "a") as fh:
            fh.write("exclude guest root/.local/share/opencode/auth.json\nexclude guest root/.bashrc\n")
        self.separated_backup()
        agents = self.empty_agents()
        self.assertEqual(self.separated(["restore", self.out, "--yes"], agents=agents).returncode, 0)
        self.assertEqual(self.text(agents, "claude/root/.local/share/opencode/auth.json"), "login of the reviewer")
        self.assertFalse(os.path.exists(os.path.join(agents, "opencode/root/.local/share/opencode/auth.json")))
        self.assertFalse(os.path.exists(os.path.join(agents, "claude/root/.bashrc")))

    def test_an_exclude_line_for_the_shell_file_counts_at_the_restore_too(self):
        self.separated_backup()   # with Claude's .bashrc in it
        with open(os.path.join(self.home, ".config/termux-rootbridge/backup.list"), "a") as fh:
            fh.write("exclude guest root/.bashrc\n")
        agents = self.empty_agents()
        self.write(agents, "claude/root/.bashrc", "mine\n")
        self.assertEqual(self.separated(["restore", self.out, "--yes"], agents=agents).returncode, 0)
        self.assertEqual(self.text(agents, "claude/root/.bashrc"), "mine\n")

    def test_an_exclude_line_means_the_name_in_the_backup(self):
        self.write(self.agents, "codex/root/.ssh/id_codex", "of codex")
        self.write(self.agents, "opencode/root/.ssh/id_opencode", "of opencode")
        with open(os.path.join(self.home, ".config/termux-rootbridge/backup.list"), "a") as fh:
            fh.write("exclude guest root/.ssh\nexclude guest root/.ssh-opencode\n")
        self.separated_backup()
        home, guest = self.fresh()
        self.assertEqual(self.run_tool(["restore", self.out, "--yes"], home, guest).returncode, 0)
        self.assertEqual(sorted(n for n in os.listdir(os.path.join(guest, "root")) if n.startswith(".ssh")), [".ssh-codex"])

    def test_one_agent_fails_and_everything_is_as_before(self):
        self.separated_backup()
        agents = self.empty_agents()
        self.write(agents, "codex/root/.gitconfig", "[before]")
        os.makedirs(os.path.join(agents, "opencode/root/.config/opencode/opencode.json"))   # the last one: a folder is in the way
        self.write(self.home, ".termux/termux.properties", "x=mine")
        self.write(self.guest, "etc/termux-rootbridge.conf", "BRIDGE_DIR=/b\nREVIEWERS=\n")
        r = self.separated(["restore", self.out, "--yes"], agents=agents)
        self.assertNotEqual(r.returncode, 0)
        self.assertEqual(self.text(self.home, ".termux/termux.properties"), "x=mine")
        self.assertEqual(self.text(self.guest, "etc/termux-rootbridge.conf"), "BRIDGE_DIR=/b\nREVIEWERS=\n")
        self.assertFalse(os.path.exists(os.path.join(agents, "claude/root/.claude/settings.json")))
        self.assertEqual(self.text(agents, "codex/root/.gitconfig"), "[before]")
        self.assertFalse(os.path.exists(os.path.join(agents, "codex/root/.codex/auth.json")))
        self.assertNotIn("NICHT zurückgesetzt", r.stdout)

    def test_a_full_disk_is_taken_back_without_new_space(self):
        self.write(self.d, "home/root/.a", "mine")
        self.write(self.d, "home/root/.b", "mine too")
        tar_file = os.path.join(self.d, "in.tar")
        with tarfile.open(tar_file, "w") as tar:
            for name in ("root/.a", "root/.b", ".rootbridge-fertig"):
                info = tarfile.TarInfo(name)
                info.size = 3
                tar.addfile(info, io.BytesIO(b"new"))
        code = """
import errno, importlib.util, shutil, sys
spec = importlib.util.spec_from_file_location("files", sys.argv[1])
files = importlib.util.module_from_spec(spec)
spec.loader.exec_module(files)
real, calls = shutil.copy2, []
def copy2(*args, **kw):   # from the second file on the disk is full
    calls.append(args)
    if len(calls) > 1:
        raise OSError(errno.ENOSPC, "voll")
    return real(*args, **kw)
shutil.copy2 = copy2
try:
    files.load(open(sys.argv[2], "rb"))
except OSError as e:
    print("Fehler", e.errno == errno.ENOSPC)
"""
        r = subprocess.run([sys.executable, "-I", "-c", code, self.HELPER, tar_file], capture_output=True, text=True, timeout=60,
                           env=dict(os.environ, RB_FILES_ROOT=os.path.join(self.d, "home")))
        self.assertEqual(r.stdout, "Fehler True\n", r.stderr)
        self.assertEqual(self.text(self.d, "home/root/.a"), "mine")
        self.assertEqual(self.text(self.d, "home/root/.b"), "mine too")

    def test_an_interrupt_does_not_reach_the_agents(self):
        self.separated_backup()
        agents = self.empty_agents()
        with open(self.self_cmd) as fh:
            stub = fh.read()
        with open(self.self_cmd, "w") as fh:   # Ctrl-C while an agent gets its files: to the program itself and to what it started
            fh.write(stub.replace("RB_FILES_ROOT=\"$STUB_AGENTS/$2\" exec", '[ "$6" != load ] || kill -INT "$PPID" "$$"\nRB_FILES_ROOT="$STUB_AGENTS/$2" exec'))
        r = self.separated(["restore", self.out, "--yes"], agents=agents)
        self.assertEqual(r.returncode, 0, r.stderr)
        self.assertEqual(self.text(agents, "opencode/root/.config/opencode/opencode.json"), "{}")

    def test_without_the_helper_nothing_is_written(self):
        self.separated_backup()
        self.write(self.home, ".termux/termux.properties", "x=mine")
        r = self.separated(["restore", self.out, "--yes"], agents=self.empty_agents(), STUB_HELPER="/gibt/es/nicht")
        self.assertNotEqual(r.returncode, 0)
        self.assertIn("rootbridge update guest", r.stderr)
        self.assertEqual(self.text(self.home, ".termux/termux.properties"), "x=mine")

    def test_the_voice_that_the_agents_hear(self):
        voice = "root/.local/share/rootbridge/voice.wav"
        self.write(self.agents, "claude/" + voice, "recorded in a session")
        self.separated_backup()   # the guest has none: that one counts
        agents = self.empty_agents()
        self.assertEqual(self.separated(["restore", self.out, "--yes"], agents=agents).returncode, 0)
        self.assertEqual(self.text(agents, "claude", voice), "recorded in a session")
        self.assertEqual(self.text(self.guest, voice), "recorded in a session")
        self.write(self.guest, voice, "of the guest")
        self.separated_backup()
        self.write(self.guest, voice, "another one")
        r = self.separated(["restore", self.out, "--yes"], agents=agents)
        self.assertEqual(r.returncode, 0, r.stderr)
        self.assertEqual(self.text(self.guest, voice), "of the guest")   # from here rootbridge update guest brings it to the agents
        self.assertIn("rootbridge update guest", r.stdout)

    def test_a_broad_pattern_reaches_every_agent(self):
        self.write(self.agents, "opencode/root/.local/share/opencode/own.txt", "of opencode")
        self.write(self.agents, "claude/root/.local/share/opencode/own.txt", "of the reviewer")
        self.write(self.agents, "claude/root/.local/share/tool/t.txt", "of claude")
        with open(os.path.join(self.home, ".config/termux-rootbridge/backup.list"), "a") as fh:
            fh.write("secret guest root/.local/share/*\n")
        self.separated_backup()
        home, guest = self.fresh()
        self.assertEqual(self.run_tool(["restore", self.out, "--yes"], home, guest).returncode, 0)
        self.assertEqual(self.text(guest, "root/.local/share/opencode/own.txt"), "of opencode")
        self.assertEqual(self.text(guest, "root/.local/share/tool/t.txt"), "of claude")

    def test_a_linked_folder_of_an_agent_is_not_followed(self):
        self.write(self.d, "outside/settings.json", "phone secret")
        shutil.rmtree(os.path.join(self.agents, "claude/root/.claude"))
        os.symlink(os.path.join(self.d, "outside"), os.path.join(self.agents, "claude/root/.claude"))
        self.separated_backup()
        home, guest = self.fresh()
        self.assertEqual(self.run_tool(["restore", self.out, "--yes"], home, guest).returncode, 0)
        self.assertFalse(os.path.exists(os.path.join(guest, "root/.claude/settings.json")))

    def test_a_restore_does_not_write_through_a_linked_folder(self):
        self.separated_backup()
        agents = self.empty_agents()
        self.write(self.d, "outside/settings.json", "mine")
        os.symlink(os.path.join(self.d, "outside"), os.path.join(agents, "claude/root/.claude"))
        r = self.separated(["restore", self.out, "--yes"], agents=agents)
        self.assertNotEqual(r.returncode, 0)
        self.assertIn("liegt ein Link", r.stderr)
        self.assertEqual(os.listdir(os.path.join(self.d, "outside")), ["settings.json"])
        self.assertEqual(self.text(self.d, "outside/settings.json"), "mine")


if __name__ == "__main__":
    unittest.main()
