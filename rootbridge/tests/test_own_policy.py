"""Tests for termux/lib/rootbridge-own-policy.py: the entries of install-guest.sh are not taken for your own, and everything else is named.
The guests are made by install-guest.sh itself (run: python3 -I -m unittest)."""
import json
import os
import shutil
import subprocess
import sys
import tempfile
import unittest

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
PROGRAM = os.path.join(ROOT, "termux/lib/rootbridge-own-policy.py")


class OwnPolicy(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.made = tempfile.mkdtemp()
        cls.addClassCleanup(shutil.rmtree, cls.made)
        os.makedirs(cls.made + "/root")
        guest = os.path.join(ROOT, "guest")
        subprocess.run(["bash", guest + "/install-guest.sh", "--src", guest, "--root", cls.made, "--autonomous", "no", "--claude", "yes",
                        "--codex", "yes", "--opencode", "yes", "--mods", "yes", "--voice", "yes", "--speak", "yes"],
                       env=dict(os.environ, HOME=cls.made + "/root"), stdin=subprocess.DEVNULL, capture_output=True, check=True)

    def setUp(self):
        base = tempfile.mkdtemp()
        self.addCleanup(shutil.rmtree, base)
        self.guest = os.path.join(base, "guest")
        shutil.copytree(self.made, self.guest, symlinks=True)
        self.settings = self.guest + "/etc/claude-code/managed-settings.json"
        self.requirements = self.guest + "/etc/codex/requirements.toml"

    def own(self):
        r = subprocess.run([sys.executable, "-I", PROGRAM, self.guest, os.path.join(ROOT, "guest/claude")], capture_output=True, text=True, check=True)
        return r.stdout.splitlines()

    def change(self, change):
        with open(self.settings) as fh:
            settings = json.load(fh)
        change(settings)
        with open(self.settings, "w") as fh:
            json.dump(settings, fh)

    def test_what_the_installer_makes_is_not_your_own(self):
        self.assertTrue(os.path.exists(self.settings) and os.path.exists(self.requirements))
        skill = self.guest + "/etc/claude-code/.claude/skills/speak/SKILL.md"
        self.assertTrue(os.path.exists(skill))
        for path in (self.settings, self.requirements, skill):
            shutil.copy(path, path + ".bak-20260101000000")
        self.assertEqual(self.own(), [])
        shutil.rmtree(self.guest + "/etc")
        self.assertEqual(self.own(), [])

    def test_your_own_settings(self):
        def change(settings):
            settings["permissions"] = {"deny": ["WebFetch"]}
            settings["hooks"]["Stop"].append({"hooks": [{"type": "command", "command": "/root/mine"}]})
            settings["enabledPlugins"]["mine@market"] = False
            settings["appendPlugins"].append("mine@market")
        self.change(change)
        at = "/etc/claude-code/managed-settings.json: "
        self.assertEqual(self.own(), [at + "hooks.Stop", at + "enabledPlugins.mine@market", at + "appendPlugins.mine@market", at + "permissions"])

    def test_your_own_values_for_what_rootbridge_writes_too(self):
        def change(settings):
            settings["enabledPlugins"]["codex@openai-codex"] = False
            settings["extraKnownMarketplaces"]["automode"]["source"]["url"] = "https://example.com/mine.git"
            settings["hooks"]["Stop"][0]["hooks"].append({"type": "command", "command": "/root/mine"})
            settings["hooks"]["PreToolUse"].append({"hooks": [{"type": "command", "command": "/usr/local/lib/termux-rootbridge/mine"}]})
        self.change(change)
        at = "/etc/claude-code/managed-settings.json: "
        self.assertEqual(self.own(), [at + "hooks.PreToolUse", at + "hooks.Stop", at + "enabledPlugins.codex@openai-codex", at + "extraKnownMarketplaces.automode"])

    def test_your_own_requirements(self):
        with open(self.requirements, "a") as fh:
            fh.write('# a comment\nallowed_sandbox_modes = ["read-only"]\n')
        with open(self.requirements) as fh:
            last = len(fh.readlines())
        self.assertEqual(self.own(), ["/etc/codex/requirements.toml: Zeile %d" % last])

    def test_a_changed_block_of_rootbridge(self):
        with open(self.requirements) as fh:
            text = fh.read()
        with open(self.requirements, "w") as fh:
            fh.write(text.replace("timeout = 15", "timeout = 16", 1))
        self.assertEqual(self.own(), ["/etc/codex/requirements.toml: der Block von Rootbridge ist geändert"])

    def test_files_beside_them(self):
        os.mkdir(self.guest + "/etc/claude-code/managed-settings.d")
        open(self.guest + "/etc/codex/managed_config.toml", "w").close()
        self.assertEqual(self.own(), ["/etc/claude-code/managed-settings.d", "/etc/codex/managed_config.toml"])

    def test_managed_skills_of_your_own(self):
        skills = self.guest + "/etc/claude-code/.claude/skills"
        os.mkdir(skills + "/mine")
        open(skills + "/mine/SKILL.md", "w").close()
        open(skills + "/speak/notes.md", "w").close()
        os.symlink("/root/skills", skills + "/linked")
        at = "/etc/claude-code/.claude/skills/"
        self.assertEqual(sorted(self.own()), [at + "linked", at + "mine/SKILL.md", at + "speak/notes.md"])
        with open(skills + "/speak/SKILL.md", "w") as fh:      # the installer leaves it there without reading aloud
            fh.write("mine")
        self.assertIn(at + "speak/SKILL.md", self.own())
        shutil.rmtree(self.guest + "/etc/claude-code/.claude")
        os.symlink("/root/claude", self.guest + "/etc/claude-code/.claude")
        self.assertEqual(self.own(), ["/etc/claude-code/.claude"])

    def test_what_cannot_be_read_counts_as_your_own(self):
        with open(self.settings, "w") as fh:
            fh.write("[]")
        os.unlink(self.requirements)
        os.symlink("/etc/mine.toml", self.requirements)
        own = self.own()
        self.assertEqual(len(own), 2, own)
        self.assertTrue(all("nicht lesbar" in line for line in own), own)


if __name__ == "__main__":
    unittest.main()
