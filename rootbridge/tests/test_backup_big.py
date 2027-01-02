"""rootbridge backup|restore --chats --work: rootbridge_stream.py in Termux and rootbridge-big-files.py in the guest, with a stub of
`rootbridge guest-run` that starts the helper on a fake root. No root, no guest."""
import json
import os
import pty
import signal
import sqlite3
import stat
import subprocess
import sys
import tempfile
import unittest

HERE = os.path.dirname(os.path.abspath(__file__))
TOOL = os.path.join(HERE, "..", "termux", "lib", "rootbridge-backup.py")
HELPER = os.path.join(HERE, "..", "guest", "lib", "rootbridge-big-files.py")
ALL = "claude codex opencode "
RULES = json.dumps({"home": "root", "exclude": []})

STUB = """#!/bin/bash
[ "$1" = guest-run ] || exit 9
agent=$2; shift 5   # guest-run AGENT python3 -I HELPER
root="$STUB_ROOT"; [ -z "$RB_SEPARATED" ] || root="$STUB_ROOT/$agent"
echo "$*" >> "$STUB_ROOT.calls"
[ "$1 ${STUB_NOISE:-}" != "save yes" ] || echo "Hinweis eines anderen Programms"
if [ "$1 ${STUB_CUT:-}" = "save $3" ]; then RB_FILES_ROOT="$root" "$STUB_PY" -I "$STUB_HELPER" "$@" | head -c 300; exit 0; fi
if [ "$1 ${STUB_HANG:-}" = "save $2" ]; then RB_FILES_ROOT="$root" "$STUB_PY" -I "$STUB_HELPER" "$@" | { head -c 600000; sleep 40; }; exit; fi
RB_FILES_ROOT="$root" "$STUB_PY" -I "$STUB_HELPER" "$@"
[ -z "${STUB_STATUS:-}" ] || exit 1   # su may report an error after a success
"""


class TestBig(unittest.TestCase):
    def setUp(self):
        self.tmp = tempfile.TemporaryDirectory()
        self.addCleanup(self.tmp.cleanup)
        self.d = self.tmp.name
        self.home = os.path.join(self.d, "home")
        self.write(self.home, ".config/termux-rootbridge/config", "DISTRO=ubuntu\n")
        self.out = os.path.join(self.d, "out")
        self.stub = os.path.join(self.d, "rootbridge")
        self.write(self.d, "rootbridge", STUB)
        os.chmod(self.stub, 0o755)
        self.old = os.path.join(self.d, "old")   # the phone that is backed up
        self.new = os.path.join(self.d, "new")

    def write(self, root, rel, data):
        path = os.path.join(root, rel)
        os.makedirs(os.path.dirname(path), exist_ok=True)
        with open(path, "wb") as fh:
            fh.write(data if isinstance(data, bytes) else data.encode())
        return path

    def text(self, *parts):
        with open(os.path.join(*parts)) as fh:
            return fh.read()

    def run_tool(self, args, root, agents="", stdin="", **extra):
        os.makedirs(root, exist_ok=True)
        guest = root if not agents else os.path.join(root, "guest")   # the shared guest
        os.makedirs(os.path.join(guest, "root"), exist_ok=True)
        env = dict(os.environ, HOME=self.home, RB_GUEST_ROOT=guest, BKPW="test", RB_SELF=self.stub, STUB_ROOT=root, STUB_PY=sys.executable,
                   STUB_HELPER=HELPER, RB_SEPARATED=agents)
        env.pop("ROOTBRIDGE_CONFIG", None)
        return subprocess.run([sys.executable, "-I", TOOL] + args, input=stdin, env=dict(env, **extra), capture_output=True, text=True, timeout=60,
                              start_new_session=True)   # no terminal: a password is read from stdin

    def save(self, kinds=("chats", "work"), agents="", **extra):
        """Only the big files: the rest of the backup is test_backup.py's (with separated agents it needs their homes)."""
        os.makedirs(self.out, exist_ok=True)
        code = ("import sys; sys.dont_write_bytecode = True; sys.path.insert(0, sys.argv[1]); import rootbridge_stream as r\n"
                "s = r.Store(sys.argv[2], 'test', [sys.argv[3], 'guest-run'], sys.argv[4].split(), {'home': 'root', 'exclude': []}, sys.argv[5].split(), print)\n"
                "try: s.save(sys.argv[6:])\n"
                "except r.Failed as e: sys.exit(str(e))\n")
        env = dict(os.environ, STUB_ROOT=self.old, STUB_PY=sys.executable, STUB_HELPER=HELPER, RB_SEPARATED=agents)
        openssl = "openssl enc -aes-256-cbc -pbkdf2 -iter 200000 -pass env:RB_BACKUP_PW"
        return subprocess.run([sys.executable, "-I", "-c", code, os.path.dirname(TOOL), self.out, self.stub, agents, openssl, *kinds],
                              env=dict(env, **extra), capture_output=True, text=True, timeout=60)

    def fill(self, root):
        self.write(root, "root/.claude/projects/-root-work/a.jsonl", "talk of claude")
        self.write(root, "root/.claude/projects/-root-work/memory/note.md", "in the normal backup")
        self.write(root, "root/.claude/history.jsonl", "prompts")
        self.write(root, "root/.codex/sessions/2026/b.jsonl", "talk of codex")
        self.write(root, "root/.codex/logs_2.sqlite", "only logs")
        self.write(root, "root/.codex/auth.json", "a login")
        os.makedirs(os.path.join(root, "root/.local/share/opencode"), exist_ok=True)
        self.database(root, "talk of opencode")
        self.write(root, "root/work/app/main.py", "print(1)\n")
        os.chmod(os.path.join(root, "root/work/app/main.py"), 0o750)
        self.write(root, "root/work/app/big.bin", os.urandom(3 << 20))
        os.symlink("main.py", os.path.join(root, "root/work/app/link"))
        os.symlink("/usr/bin/python3", os.path.join(root, "root/work/app/outside"))
        os.makedirs(os.path.join(root, "root/work/empty"))

    def database(self, root, text):
        path = os.path.join(root, "root/.local/share/opencode/opencode.db")
        with sqlite3.connect(path) as db:
            db.execute("create table talk (text)")
            db.execute("insert into talk values (?)", (text,))
        db.close()

    def talk(self, root):
        db = sqlite3.connect(os.path.join(root, "root/.local/share/opencode/opencode.db"))
        try:
            return db.execute("select text from talk").fetchall()[0][0]
        finally:
            db.close()

    def test_both_come_back_on_a_new_phone(self):
        self.fill(self.old)
        r = self.run_tool(["backup", self.out, "--chats", "--work"], self.old)
        self.assertEqual(r.returncode, 0, r.stderr)
        self.assertIn("auch die Gespräche und die Arbeitsordner", r.stdout)
        self.assertEqual(sorted(n for n in os.listdir(self.out) if "-" in n),
                         ["chats-claude.enc", "chats-codex.enc", "chats-opencode.enc", "work-claude.enc"])
        for name in ("chats-claude.enc", "work-claude.enc"):
            with open(os.path.join(self.out, name), "rb") as fh:
                data = fh.read()
            self.assertNotIn(b"talk of claude", data)
            self.assertNotIn(b"main.py", data)
        r = self.run_tool(["restore", self.out, "--yes"], self.new)
        self.assertEqual(r.returncode, 0, r.stderr)
        self.assertEqual(self.text(self.new, "root/.claude/projects/-root-work/a.jsonl"), "talk of claude")
        self.assertEqual(self.text(self.new, "root/.codex/sessions/2026/b.jsonl"), "talk of codex")
        self.assertFalse(os.path.exists(os.path.join(self.new, "root/.codex/logs_2.sqlite")))
        self.assertEqual(self.talk(self.new), "talk of opencode")
        app = os.path.join(self.new, "root/work/app")
        self.assertEqual(self.text(app, "main.py"), "print(1)\n")
        self.assertEqual(stat.S_IMODE(os.stat(os.path.join(app, "main.py")).st_mode), 0o750)
        self.assertEqual((os.readlink(os.path.join(app, "link")), os.readlink(os.path.join(app, "outside"))), ("main.py", "/usr/bin/python3"))
        with open(os.path.join(app, "big.bin"), "rb") as new, open(os.path.join(self.old, "root/work/app/big.bin"), "rb") as old:
            self.assertEqual(new.read(), old.read())
        self.assertTrue(os.path.isdir(os.path.join(self.new, "root/work/empty")))
        self.assertEqual([n for n in os.listdir(os.path.join(self.new, "root/work")) + os.listdir(os.path.join(self.new, "root")) if "rootbridge" in n], [])

    def test_a_backup_without_the_switches_stays_small(self):
        self.fill(self.old)
        r = self.run_tool(["backup", self.out], self.old)
        self.assertEqual(r.returncode, 0, r.stderr)
        self.assertEqual(sorted(os.listdir(self.out)), ["a.tgz", "h", "k.enc", "m"])
        self.assertIn("--chats --work", r.stdout)
        r = self.run_tool(["restore", self.out, "--yes"], self.new)
        self.assertEqual(r.returncode, 0, r.stderr)
        self.assertIn("nicht in dieser Sicherung", r.stdout)

    def test_nothing_that_is_here_is_overwritten(self):
        self.fill(self.old)
        self.assertEqual(self.save().returncode, 0)
        self.write(self.new, "root/work/app/main.py", "mine\n")
        self.write(self.new, "root/work/.rootbridge-big-x/app/main.py", "of a run that was killed")
        self.write(self.new, "root/.claude/projects/-root-work/a.jsonl", "newer talk")
        os.makedirs(os.path.join(self.new, "root/.local/share/opencode"))
        self.database(self.new, "talk of here")
        r = self.run_tool(["restore", self.out, "--chats", "--work", "--yes"], self.new)
        self.assertEqual(r.returncode, 0, r.stderr)
        self.assertEqual(self.text(self.new, "root/work/app/main.py"), "mine\n")
        self.assertFalse(os.path.exists(os.path.join(self.new, "root/work/app/big.bin")))   # projects are not mixed
        self.assertFalse(os.path.exists(os.path.join(self.new, "root/work/.rootbridge-big-x")))
        aside = next(n for n in os.listdir(os.path.join(self.new, "root/work")) if n.startswith("aus-sicherung-"))
        self.assertIn(aside, r.stdout)
        self.assertEqual(self.text(self.new, "root/work", aside, "app/main.py"), "print(1)\n")
        self.assertTrue(os.path.isdir(os.path.join(self.new, "root/work/empty")))
        self.assertEqual(self.text(self.new, "root/.claude/projects/-root-work/a.jsonl"), "newer talk")
        self.assertEqual(os.listdir(os.path.join(self.new, "root/.claude/projects/-root-work")), ["a.jsonl"])   # the memory: the normal backup
        self.assertEqual(self.text(self.new, "root/.claude/history.jsonl"), "prompts")
        self.assertEqual(self.talk(self.new), "talk of here")

    def test_conversations_can_replace_those_that_are_here(self):
        self.fill(self.old)
        self.assertEqual(self.save(["chats"]).returncode, 0)
        os.makedirs(os.path.join(self.new, "root/.local/share/opencode"))
        self.database(self.new, "talk of here")
        self.write(self.new, "root/.local/share/opencode/opencode.db-wal", "a journal that does not fit the other database")
        r = self.run_tool(["restore", self.out, "--chats"], self.new, stdin="\nj\n")
        self.assertEqual(r.returncode, 0, r.stderr)
        self.assertEqual(self.talk(self.new), "talk of opencode")
        kept = os.path.join(self.new, "root/.rootbridge-vor-wiederherstellung")
        kept = os.path.join(kept, os.listdir(kept)[0], ".local/share/opencode")
        self.assertEqual(sorted(os.listdir(kept)), ["opencode.db", "opencode.db-wal"])
        self.assertIn("die bisherigen Dateien liegen in ~/.rootbridge-vor-wiederherstellung/", r.stdout)

    def opencode(self, root, sessions, extra=""):
        path = os.path.join(root, "root/.local/share/opencode/opencode.db")
        os.makedirs(os.path.dirname(path), exist_ok=True)
        db = sqlite3.connect(path)
        db.executescript("PRAGMA journal_mode = WAL; CREATE TABLE project (id PRIMARY KEY, name); CREATE TABLE credential (id PRIMARY KEY, value);"
                         "CREATE TABLE session_v2 (id PRIMARY KEY, project_id REFERENCES project (id), title%s);"
                         "CREATE TABLE session_message (id PRIMARY KEY, session_id REFERENCES session_v2 (id), data);" % extra)
        for session, project, title in sessions:
            db.execute("INSERT OR IGNORE INTO project VALUES (?, ?)", (project, "of " + root))
            db.execute("INSERT INTO session_v2 (id, project_id, title) VALUES (?, ?, ?)", (session, project, title))
            db.execute("INSERT INTO session_message VALUES (?, ?, ?)", (session + title, session, title))
        db.execute("INSERT INTO credential VALUES (?, 'secret')", (root,))
        db.commit()
        db.close()
        return path

    def test_a_database_gets_the_conversations_that_it_misses(self):
        self.opencode(self.old, [("s1", "p1", "old one"), ("s2", "p1", "old two"), ("s3", "p2", "old three")])
        self.assertEqual(self.save(["chats"]).returncode, 0)
        path = self.opencode(self.new, [("s2", "p1", "newer two"), ("s4", "p4", "new four")])
        r = self.run_tool(["restore", self.out, "--chats", "--yes"], self.new)
        self.assertEqual(r.returncode, 0, r.stderr)
        self.assertIn("2 Gespräche in die Datenbanken übernommen", r.stdout)
        db = sqlite3.connect(path)
        self.addCleanup(db.close)
        self.assertEqual(db.execute("SELECT id, title FROM session_v2 ORDER BY id").fetchall(),
                         [("s1", "old one"), ("s2", "newer two"), ("s3", "old three"), ("s4", "new four")])
        self.assertEqual([row[0] for row in db.execute("SELECT data FROM session_message ORDER BY session_id")],
                         ["old one", "newer two", "old three", "new four"])   # no message of the backup in a conversation that is here
        self.assertEqual(db.execute("SELECT name FROM project WHERE id = 'p1'").fetchall(), [("of " + self.new,)])
        self.assertEqual(db.execute("SELECT id FROM credential").fetchall(), [(self.new,)])   # no login of the backup
        kept = os.path.join(self.new, "root/.rootbridge-vor-wiederherstellung")
        self.assertEqual(len(os.listdir(kept)), 1)
        r = self.run_tool(["restore", self.out, "--chats", "--yes"], self.new)   # once more: nothing is missing
        self.assertNotIn("übernommen", r.stdout)
        self.assertEqual(len(os.listdir(kept)), 1)

    def test_replacing_keeps_what_only_this_phone_has(self):
        self.opencode(self.old, [("s1", "p1", "old one"), ("s2", "p1", "old two")])
        self.write(self.old, "root/.claude/history.jsonl", "a\nb\n")
        self.assertEqual(self.save(["chats"]).returncode, 0)
        path = self.opencode(self.new, [("s2", "p1", "newer two"), ("s4", "p4", "new four")])
        self.write(self.new, "root/.claude/history.jsonl", "b\nc\n")
        r = self.run_tool(["restore", self.out, "--chats"], self.new, stdin="\nj\n")
        self.assertEqual(r.returncode, 0, r.stderr)
        db = sqlite3.connect(path)
        self.addCleanup(db.close)
        self.assertEqual(db.execute("SELECT id, title FROM session_v2 ORDER BY id").fetchall(), [("s1", "old one"), ("s2", "old two"), ("s4", "new four")])
        self.assertEqual([row[0] for row in db.execute("SELECT data FROM session_message ORDER BY session_id")], ["old one", "old two", "new four"])
        self.assertEqual(db.execute("SELECT id FROM credential").fetchall(), [(self.new,)])
        self.assertEqual(self.text(self.new, "root/.claude/history.jsonl"), "c\na\nb\n")

    def test_the_list_of_prompts_gets_what_it_misses(self):
        self.write(self.old, "root/.claude/history.jsonl", "a\nb\n")
        self.assertEqual(self.save(["chats"]).returncode, 0)
        self.write(self.new, "root/.claude/history.jsonl", "b\nc\n")
        for _again in range(2):
            self.assertEqual(self.run_tool(["restore", self.out, "--chats", "--yes"], self.new).returncode, 0)
            self.assertEqual(self.text(self.new, "root/.claude/history.jsonl"), "a\nb\nc\n")

    def test_a_database_of_another_version_can_be_replaced(self):
        self.opencode(self.old, [("s1", "p1", "old one")], extra=", more")
        self.assertEqual(self.save(["chats"]).returncode, 0)
        path = self.opencode(self.new, [("s1", "p1", "here"), ("s2", "p1", "new two")])
        r = self.run_tool(["restore", self.out, "--chats", "--yes"], self.new)
        self.assertEqual(r.returncode, 0, r.stderr)
        self.assertNotIn("anderen Version", r.stdout)   # nothing is missing here
        r = self.run_tool(["restore", self.out, "--chats"], self.new, stdin="\nj\n")
        self.assertEqual(r.returncode, 0, r.stderr)
        self.assertIn("Sie ist ganz ersetzt", r.stdout)
        db = sqlite3.connect(path)
        self.addCleanup(db.close)
        self.assertEqual(db.execute("SELECT id, title FROM session_v2").fetchall(), [("s1", "old one")])

    def test_a_database_of_another_version_stays_as_it_is(self):
        self.opencode(self.old, [("s1", "p1", "old one")], extra=", more")
        self.assertEqual(self.save(["chats"]).returncode, 0)
        path = self.opencode(self.new, [("s2", "p1", "new two")])
        with open(path, "rb") as fh:
            before = fh.read()
        r = self.run_tool(["restore", self.out, "--chats", "--yes"], self.new)
        self.assertEqual(r.returncode, 0, r.stderr)
        self.assertIn("Datenbank einer anderen Version: opencode.db. Ihre Gespräche kommen nur mit", r.stdout)
        with open(path, "rb") as fh:
            self.assertEqual(fh.read(), before)

    def test_a_database_that_cannot_be_read_is_an_error(self):
        self.opencode(self.old, [("s1", "p1", "old one")])
        self.assertEqual(self.save(["chats"]).returncode, 0)
        path = self.write(self.new, "root/.local/share/opencode/opencode.db", "no database")
        r = self.run_tool(["restore", self.out, "--chats", "--yes"], self.new)
        self.assertNotEqual(r.returncode, 0)
        self.assertIn("opencode: nicht zurückgeholt", r.stdout)
        self.assertIn("not a database", r.stderr)
        self.assertEqual(self.text(path), "no database")

    def test_the_work_folder_of_the_guest_config(self):
        self.write(self.old, "etc/termux-rootbridge.conf", "WORKDIR=/root/work\nWORKDIR=\"/root/projects\"\n")
        self.write(self.old, "root/projects/a", "mine")
        self.write(self.old, "root/work/b", "not the work folder")
        self.assertEqual(self.save(["work"]).returncode, 0)
        r = self.run_tool(["restore", self.out, "--work", "--yes"], self.new)   # another one here
        self.assertEqual(r.returncode, 0, r.stderr)
        self.assertEqual(os.listdir(os.path.join(self.new, "root/work")), ["a"])
        self.write(self.old, "etc/termux-rootbridge.conf", "WORKDIR=/\n")
        r = self.save(["work"])
        self.assertNotEqual(r.returncode, 0)
        self.assertIn("kein Arbeitsordner", r.stderr)

    def test_exclude_lines_hold_for_both_ways(self):
        for name in ("app/.env", "app/main", "app/tmp/x", "secret"):
            self.write(self.old, "root/work/" + name, name)
        own = os.path.join(self.home, ".config/termux-rootbridge/backup.list")
        rules = "exclude guest root/work/*/.env\nexclude guest root/work/app/tmp\n"

        def restored(root):
            self.assertEqual(self.run_tool(["restore", self.out, "--work", "--yes"], root).returncode, 0)
            return sorted(n for _d, _dirs, files in os.walk(os.path.join(root, "root/work")) for n in files)
        self.assertEqual(self.save(["work"]).returncode, 0)   # an older backup, with all of it
        self.write(self.home, ".config/termux-rootbridge/backup.list", rules)
        self.assertEqual(restored(self.new), ["main", "secret"])
        self.assertEqual(self.run_tool(["backup", self.out, "--work"], self.old).returncode, 0)
        os.unlink(own)
        self.assertEqual(restored(os.path.join(self.d, "third")), ["main", "secret"])

    def test_files_of_a_separation_that_is_over_do_not_count(self):
        for agent in ("claude", "codex"):
            self.write(self.old, agent + "/root/work/" + agent, "x")
        self.assertEqual(self.save(["work"], agents="claude codex ").returncode, 0)
        self.write(self.old, "root/work/a", "x")
        self.assertEqual(self.save(["work"]).returncode, 0)
        self.assertEqual(sorted(os.listdir(self.out)), ["work-claude.enc", "work-codex.enc.vorher"])

    def test_a_work_folder_that_is_a_project_is_not_mixed(self):
        for name in (".git/HEAD", "main", "only-there"):
            self.write(self.old, "root/work/" + name, "old")
        self.assertEqual(self.save(["work"]).returncode, 0)
        self.write(self.new, "root/work/main", "mine")
        self.assertEqual(self.run_tool(["restore", self.out, "--work", "--yes"], self.new).returncode, 0)
        aside, main = sorted(os.listdir(os.path.join(self.new, "root/work")))
        self.assertEqual((main, self.text(self.new, "root/work/main")), ("main", "mine"))
        self.assertEqual(sorted(os.listdir(os.path.join(self.new, "root/work", aside))), [".git", "main", "only-there"])

    def test_a_project_does_not_go_over_other_work(self):
        self.write(self.old, "root/work/.git/HEAD", "old")
        self.assertEqual(self.save(["work"]).returncode, 0)
        self.write(self.new, "root/work/other", "mine")   # no name in common
        self.assertEqual(self.run_tool(["restore", self.out, "--work", "--yes"], self.new).returncode, 0)
        aside, other = sorted(os.listdir(os.path.join(self.new, "root/work")))
        self.assertEqual((other, os.listdir(os.path.join(self.new, "root/work", aside))), ("other", [".git"]))

    def test_nothing_to_restore_is_an_error_when_asked_for(self):
        r = self.run_tool(["restore", self.out, "--work", "--yes"], self.new)
        self.assertNotEqual(r.returncode, 0)
        self.assertIn("nicht in dieser Sicherung", r.stderr)

    def test_worktrees_that_go_aside_belong_together(self):
        def git(*args):
            return subprocess.run(["git", "-c", "user.name=x", "-c", "user.email=x@example.org", *args], check=True, capture_output=True, text=True).stdout
        work = os.path.join(self.old, "root/work")
        git("init", "-q", work + "/main")
        git("-C", work + "/main", "commit", "-q", "--allow-empty", "-m", "x")
        git("-C", work + "/main", "worktree", "add", "-q", "--no-relative-paths" if "--[no-]relative-paths" in subprocess.run(
            ["git", "worktree", "add", "-h"], capture_output=True, text=True).stdout else "-q", work + "/tree")
        for pointer in ("tree/.git", "main/.git/worktrees/tree/gitdir"):   # as the guest names them
            self.write(work, pointer, self.text(work, pointer).replace(self.old, ""))
        self.assertEqual(self.save(["work"]).returncode, 0)
        self.write(self.new, "root/work/main/mine", "x")   # only this one is here: the tree goes into the work folder
        self.assertEqual(self.run_tool(["restore", self.out, "--work", "--yes"], self.new).returncode, 0)
        aside = next(n for n in os.listdir(os.path.join(self.new, "root/work")) if n.startswith("aus-"))
        self.assertEqual(self.text(self.new, "root/work/tree/.git"), "gitdir: /root/work/%s/main/.git/worktrees/tree\n" % aside)
        self.assertEqual(self.text(self.new, "root/work", aside, "main/.git/worktrees/tree/gitdir"), "/root/work/tree/.git\n")
        third = os.path.join(self.d, "third")
        self.write(third, "root/work/tree/mine", "x")   # and the other way round
        self.assertEqual(self.run_tool(["restore", self.out, "--work", "--yes"], third).returncode, 0)
        aside = next(n for n in os.listdir(os.path.join(third, "root/work")) if n.startswith("aus-"))
        self.assertEqual(self.text(third, "root/work", aside, "tree/.git"), "gitdir: /root/work/main/.git/worktrees/tree\n")
        self.assertEqual(self.text(third, "root/work/main/.git/worktrees/tree/gitdir"), "/root/work/%s/tree/.git\n" % aside)

    def test_a_conversation_that_was_archived_since_is_the_same(self):
        name = "rollout-2026-12-01T10-00-00-0199aaaa-bbbb-7ccc-8ddd-eeeeeeeeeeee.jsonl"
        active, archived = "root/.codex/sessions/2026/12/01/" + name, "root/.codex/archived_sessions/" + name
        for before, now in ((active, archived), (archived, active + ".zst")):
            with self.subTest(before=before):
                old, new = (os.path.join(self.d, os.path.dirname(before).replace("/", "-"), side) for side in ("old", "new"))
                self.old = old
                self.write(old, before, "as in the backup")
                self.assertEqual(self.save(["chats"]).returncode, 0)
                self.write(new, now, "archived or back")
                self.assertEqual(self.run_tool(["restore", self.out, "--chats", "--yes"], new).returncode, 0)
                self.assertEqual(self.text(new, now), "archived or back")
                self.assertFalse(os.path.exists(os.path.join(new, before)))
                r = self.run_tool(["restore", self.out, "--chats"], new, stdin="j\nj\n")   # replace: one copy too
                self.assertEqual(r.returncode, 0, r.stdout + r.stderr)
                self.assertEqual(self.text(new, before), "as in the backup")
                self.assertFalse(os.path.exists(os.path.join(new, now)))
                kept = os.path.join(new, "root/.rootbridge-vor-wiederherstellung")
                self.assertEqual(self.text(kept, os.listdir(kept)[0], now[len("root/"):]), "archived or back")

    def test_the_common_work_folder_goes_to_an_agent_that_is_there(self):
        self.write(self.old, "root/work/a", "work")
        self.write(self.old, "root/.claude/history.jsonl", "prompts")
        self.assertEqual(self.save().returncode, 0)
        r = self.run_tool(["restore", self.out, "--work", "--yes"], self.new, agents="codex ")
        self.assertEqual(r.returncode, 0, r.stdout + r.stderr)
        self.assertIn("Arbeitsordner von claude für codex: 1", r.stdout)
        self.assertEqual(self.text(self.new, "codex/root/work/a"), "work")
        third = os.path.join(self.d, "third")   # two could have it: the user says who
        r = self.run_tool(["restore", self.out, "--work"], third, agents="codex opencode ", stdin="j\nn\nj\n")
        self.assertEqual(r.returncode, 0, r.stdout + r.stderr)
        self.assertEqual(self.text(third, "opencode/root/work/a"), "work")
        self.assertFalse(os.path.exists(os.path.join(third, "codex/root/work/a")))
        r = self.run_tool(["restore", self.out, "--work"], third, agents="codex opencode ", stdin="j\nn\nn\n")
        self.assertNotEqual(r.returncode, 0)
        r = self.run_tool(["restore", self.out, "--chats", "--yes"], third, agents="codex ")   # conversations of Claude: nobody has a use
        self.assertNotEqual(r.returncode, 0)
        self.assertIn("claude läuft hier nicht getrennt", r.stdout)

    def test_a_separated_work_folder_stays_with_its_agent(self):
        self.write(self.old, "claude/root/work/a", "work of claude")
        self.assertEqual(self.save(["work"], agents="claude ").returncode, 0)
        r = self.run_tool(["restore", self.out, "--work", "--yes"], self.new, agents="codex ")
        self.assertNotEqual(r.returncode, 0)
        self.assertFalse(os.path.exists(os.path.join(self.new, "codex/root/work/a")))

    def test_worktrees_fit_another_work_folder(self):
        self.write(self.old, "root/work/tree/.git", "gitdir: /root/work/main/.git/worktrees/tree\n")
        self.write(self.old, "root/work/main/.git/worktrees/tree/gitdir", "/root/work/tree/.git\n")
        self.write(self.old, "root/work/far/.git", "gitdir: /srv/root/work/main/.git/worktrees/far\n")   # not in the work folder
        self.assertEqual(self.save(["work"]).returncode, 0)
        self.write(self.new, "etc/termux-rootbridge.conf", "WORKDIR=/srv/code\n")
        self.assertEqual(self.run_tool(["restore", self.out, "--work", "--yes"], self.new).returncode, 0)
        self.assertEqual(self.text(self.new, "srv/code/tree/.git"), "gitdir: /srv/code/main/.git/worktrees/tree\n")
        self.assertEqual(self.text(self.new, "srv/code/main/.git/worktrees/tree/gitdir"), "/srv/code/tree/.git\n")
        self.assertEqual(self.text(self.new, "srv/code/far/.git"), "gitdir: /srv/root/work/main/.git/worktrees/far\n")
        self.assertEqual(sorted(os.listdir(os.path.join(self.new, "srv/code"))), ["far", "main", "tree"])

    def test_older_files_open_with_their_own_password(self):
        self.write(self.old, "root/work/a", "work")
        self.write(self.old, "root/.codex/sessions/b.jsonl", "talk")
        self.assertEqual(self.save().returncode, 0)   # password: test
        self.assertEqual(self.run_tool(["backup", self.out], self.old, BKPW="new").returncode, 0)   # leaves them as they are
        r = self.run_tool(["restore", self.out, "--yes"], self.new, BKPW="", stdin="new\nwrong\ntest\n")
        self.assertEqual(r.returncode, 0, r.stdout + r.stderr)
        self.assertEqual(self.text(self.new, "root/work/a"), "work")
        self.assertEqual(self.text(self.new, "root/.codex/sessions/b.jsonl"), "talk")   # one question for all of them
        other = os.path.join(self.d, "other")
        r = self.run_tool(["restore", self.out, "--work", "--yes"], other, BKPW="", stdin="new\n\n")   # not known any more
        self.assertNotEqual(r.returncode, 0)
        self.assertIn("ein anderes Passwort", r.stdout)

    def test_worktrees_behind_a_link_stay_as_they_are(self):
        live = os.path.join(self.new, "root/work/live")
        self.write(live, "tree/gitdir", "/root/work/main/.git\n")
        for project, link, target in (("main", ".git/worktrees", live), ("second", ".git/worktrees/tree", live + "/tree"), ("third", ".git", live)):
            self.write(self.old, "root/work/%s/file" % project, "x")
            self.write(self.new, "root/work/%s/mine" % project, "x")
            path = os.path.join(self.old, "root/work", project, link)
            os.makedirs(os.path.dirname(path), exist_ok=True)
            os.symlink(target, path)
        self.write(live, "worktrees/tree/gitdir", "/root/work/main/.git\n")
        self.assertEqual(self.save(["work"]).returncode, 0)
        self.assertEqual(self.run_tool(["restore", self.out, "--work", "--yes"], self.new).returncode, 0)
        self.assertEqual(self.text(live, "tree/gitdir"), "/root/work/main/.git\n")
        self.assertEqual(self.text(live, "worktrees/tree/gitdir"), "/root/work/main/.git\n")

    def test_replacing_brings_the_name_of_a_conversation_back(self):
        self.write(self.old, "root/.codex/session_index.jsonl", "old name\n")
        self.assertEqual(self.save(["chats"]).returncode, 0)
        self.write(self.new, "root/.codex/session_index.jsonl", "old name\nnew name\n")
        self.assertEqual(self.run_tool(["restore", self.out, "--chats", "--yes"], self.new).returncode, 0)
        self.assertEqual(self.text(self.new, "root/.codex/session_index.jsonl"), "old name\nnew name\n")
        self.assertEqual(self.run_tool(["restore", self.out, "--chats"], self.new, stdin="\nj\n").returncode, 0)
        self.assertEqual(self.text(self.new, "root/.codex/session_index.jsonl"), "new name\nold name\n")

    def test_an_emptied_folder_does_not_come_back(self):
        path = self.write(self.old, "root/work/a", "deleted later")
        self.assertEqual(self.save(["work"]).returncode, 0)
        os.unlink(path)
        r = self.save(["work"])
        self.assertEqual(r.returncode, 0, r.stderr)
        self.assertEqual(os.listdir(self.out), ["work-claude.enc.vorher"])
        self.assertIn("zählt nicht mehr", r.stdout)
        self.write(self.old, "root/work/a", "another one")   # and once more: the first one stays too
        self.assertEqual(self.save(["work"]).returncode, 0)
        os.unlink(path)
        self.assertEqual(self.save(["work"]).returncode, 0)
        self.assertEqual(sorted(os.listdir(self.out)), ["work-claude.enc.vorher", "work-claude.enc.vorher2"])

    def test_a_work_folder_behind_a_link_is_refused(self):
        self.write(self.d, "shared/x", "of the phone")
        for root in (self.old, self.new):
            os.makedirs(os.path.join(root, "root"))
        os.symlink(os.path.join(self.d, "shared"), os.path.join(self.old, "root/work"))
        r = self.save(["work"])
        self.assertNotEqual(r.returncode, 0)
        self.assertIn("ist ein Link", r.stderr)
        os.unlink(os.path.join(self.old, "root/work"))
        self.write(self.old, "root/work/a", "mine")
        self.assertEqual(self.save(["work"]).returncode, 0)
        os.symlink(os.path.join(self.d, "shared"), os.path.join(self.new, "root/work"))
        self.assertNotEqual(self.run_tool(["restore", self.out, "--work", "--yes"], self.new).returncode, 0)
        self.assertEqual(os.listdir(os.path.join(self.d, "shared")), ["x"])

    def test_a_journal_never_comes_without_its_database(self):
        for root, text in ((self.old, "old"), (self.new, "here")):
            self.write(root, "root/.codex/state_5.sqlite", text)
        self.write(self.old, "root/.codex/state_5.sqlite-wal", "a journal")
        self.write(self.old, "root/.codex/history.jsonl", "a\n")
        self.assertEqual(self.save(["chats"]).returncode, 0)
        self.write(self.home, ".config/termux-rootbridge/backup.list", "exclude guest root/.codex/state_5.sqlite\n")
        self.assertEqual(self.run_tool(["restore", self.out, "--chats"], self.new, stdin="\nj\n").returncode, 0)
        self.assertEqual(sorted(os.listdir(os.path.join(self.new, "root/.codex"))), ["history.jsonl", "state_5.sqlite"])
        self.assertEqual(self.text(self.new, "root/.codex/state_5.sqlite"), "here")

    def test_a_no_leaves_all_as_it_is(self):
        self.fill(self.old)
        self.assertEqual(self.save().returncode, 0)
        for answers in ("n\nn\n", ""):
            r = self.run_tool(["restore", self.out, "--chats", "--work"], self.new, stdin=answers)
            self.assertEqual(r.returncode, 0, r.stderr)
            self.assertEqual(os.listdir(os.path.join(self.new, "root")), [])

    def test_from_separated_agents_to_one_guest_and_back(self):
        for agent in ALL.split():
            self.write(self.old, agent + "/root/work/app/of-" + agent, agent)
        self.write(self.old, "claude/root/.claude/projects/a.jsonl", "talk of claude")
        self.write(self.old, "claude/root/.codex/sessions/r.jsonl", "a review")   # not a conversation of Codex
        self.write(self.old, "codex/root/.codex/sessions/b.jsonl", "talk of codex")
        r = self.save(agents=ALL, STUB_STATUS="1")
        self.assertEqual(r.returncode, 0, r.stderr)
        self.assertEqual(sorted(os.listdir(self.out)),
                         ["chats-claude.enc", "chats-codex.enc", "work-claude.enc", "work-codex.enc", "work-opencode.enc"])
        r = self.run_tool(["restore", self.out, "--chats", "--work", "--yes"], self.new)
        self.assertEqual(r.returncode, 0, r.stderr)
        self.assertEqual(os.listdir(os.path.join(self.new, "root/.codex/sessions")), ["b.jsonl"])
        self.assertEqual(os.listdir(os.path.join(self.new, "root/work/app")), ["of-claude"])
        found = sorted(n for _d, _dirs, files in os.walk(os.path.join(self.new, "root/work")) for n in files)
        self.assertEqual(found, ["of-claude", "of-codex", "of-opencode"])
        third = os.path.join(self.d, "third")   # separated, without OpenCode
        r = self.run_tool(["restore", self.out, "--chats", "--work", "--yes"], third, agents="claude codex ")
        self.assertEqual(r.returncode, 0, r.stderr)
        self.assertIn("opencode läuft hier nicht getrennt", r.stdout)
        self.assertEqual(self.text(third, "codex/root/work/app/of-codex"), "codex")
        self.assertFalse(os.path.exists(os.path.join(third, "opencode")))

    def test_a_file_that_was_touched_does_not_count(self):
        self.fill(self.old)
        self.assertEqual(self.save(["work"]).returncode, 0)
        path = os.path.join(self.out, "work-claude.enc")
        with open(path, "rb") as fh:
            whole = fh.read()
        middle = len(whole) // 2
        # changed, cut off, cut off right before the last frame (37 bytes: nothing in it), the end changed
        for data in (whole[:middle] + bytes([whole[middle] ^ 1]) + whole[middle + 1:], whole[:middle], whole[:-37], whole[:-1] + bytes([whole[-1] ^ 1])):
            self.write(self.out, "work-claude.enc", data)
            r = self.run_tool(["restore", self.out, "--work", "--yes"], self.new)
            self.assertNotEqual(r.returncode, 0)
            self.assertIn("nicht zurückgeholt", r.stdout)
            self.assertEqual(os.listdir(os.path.join(self.new, "root/work")), [])
        self.write(self.out, "work-claude.enc", whole)
        os.rename(path, os.path.join(self.out, "work-codex.enc"))   # another name
        r = self.run_tool(["restore", self.out, "--work", "--yes"], self.new)
        self.assertIn("trägt den Namen einer anderen", r.stdout)
        os.rename(os.path.join(self.out, "work-codex.enc"), path)
        r = self.run_tool(["restore", self.out, "--work", "--yes"], self.new, BKPW="wrong")
        self.assertIn("ein anderes Passwort", r.stdout)
        self.assertNotEqual(r.returncode, 0)
        r = self.run_tool(["restore", self.out, "--work"], self.new, stdin="n\n", BKPW="wrong")
        self.assertEqual(r.returncode, 0, r.stderr)   # not wanted: no error

    def test_a_backup_that_failed_leaves_the_earlier_file(self):
        self.fill(self.old)
        self.assertEqual(self.save(["work"]).returncode, 0)
        with open(os.path.join(self.out, "work-claude.enc"), "rb") as fh:
            before = fh.read()
        for bad in ({"STUB_CUT": "claude"}, {"STUB_NOISE": "yes"}):
            r = self.save(["work"], **bad)
            self.assertNotEqual(r.returncode, 0, bad)
            self.assertIn("nicht vollständig gelesen", r.stderr)
            with open(os.path.join(self.out, "work-claude.enc"), "rb") as fh:
                self.assertEqual(fh.read(), before)
            self.assertEqual(os.listdir(self.out), ["work-claude.enc"])

    def test_progress_and_ctrl_c(self):
        self.fill(self.old)
        self.write(self.old, "root/work/big", os.urandom(1000000))
        self.assertEqual(self.save(["work"]).returncode, 0)   # not a terminal: no progress
        path = os.path.join(self.out, "work-claude.enc")
        with open(path, "rb") as fh:
            before = fh.read()
        env = dict(os.environ, HOME=self.home, RB_GUEST_ROOT=self.old, BKPW="test", RB_SELF=self.stub, STUB_ROOT=self.old,
                   STUB_PY=sys.executable, STUB_HELPER=HELPER, RB_SEPARATED="", STUB_HANG="work")
        terminal, inner = pty.openpty()
        p = subprocess.Popen([sys.executable, "-I", TOOL, "backup", self.out, "--work"], env=env, stdin=subprocess.DEVNULL, stdout=inner,
                             stderr=subprocess.PIPE, text=True, start_new_session=True,
                             preexec_fn=lambda: signal.signal(signal.SIGINT, signal.SIG_DFL))
        os.close(inner)
        seen = b""
        while b" gepackt, seit 0:" not in seen:
            seen += os.read(terminal, 4096)
        os.killpg(p.pid, signal.SIGINT)   # what Ctrl-C does: to all of them
        err = p.communicate(timeout=30)[1]
        os.close(terminal)
        self.assertEqual(p.returncode, 1)
        self.assertIn("abgebrochen", err)
        self.assertNotIn("Traceback", err)
        self.assertNotIn("Exception", err)
        with open(path, "rb") as fh:
            self.assertEqual(fh.read(), before)
        self.assertNotIn("work-claude.enc.neu", os.listdir(self.out))

    def test_the_helper_is_quiet_when_nobody_reads(self):
        self.write(self.old, "root/work/big", os.urandom(1000000))
        env = dict(os.environ, RB_FILES_ROOT=self.old)
        p = subprocess.Popen([sys.executable, "-I", HELPER, "save", "work", "claude", '{"home": "root", "exclude": []}'], env=env,
                             stdout=subprocess.PIPE, stderr=subprocess.PIPE)
        p.stdout.read(1000)
        p.stdout.close()
        self.assertEqual(p.stderr.read(), b"")
        p.stderr.close()
        self.assertEqual(p.wait(), 1)

    def test_the_installer_leaves_them_for_later(self):
        self.fill(self.old)
        self.assertEqual(self.run_tool(["backup", self.out, "--work"], self.old).returncode, 0)
        r = self.run_tool(["restore", self.out, "--yes"], self.new, RB_BIG="later")
        self.assertEqual(r.returncode, 0, r.stderr)
        self.assertFalse(os.path.exists(os.path.join(self.new, "root/work")))

    def test_sessions_keep_them_out(self):
        self.fill(self.old)
        self.assertEqual(self.run_tool(["backup", self.out, "--chats"], self.old).returncode, 0)
        r = self.run_tool(["restore", self.out, "--yes"], self.new, RB_SESSIONS="1")
        self.assertNotEqual(r.returncode, 0)
        self.assertIn("Wiederhergestellt.", r.stdout)   # the settings are back
        self.assertIn("es laufen noch Sitzungen", r.stderr)
        self.assertFalse(os.path.exists(os.path.join(self.new, "root/.claude/history.jsonl")))
        r = self.run_tool(["restore", self.out, "--chats"], self.new, stdin="n\n", RB_SESSIONS="1")
        self.assertEqual(r.returncode, 0, r.stderr)   # not wanted: no error

    def test_links_of_a_home_are_not_followed(self):
        self.write(self.old, "root/.claude/projects/a.jsonl", "talk")
        self.write(self.d, "secret/x", "phone")
        os.symlink(os.path.join(self.d, "secret"), os.path.join(self.old, "root/.claude/projects/link"))
        os.symlink(os.path.join(self.d, "secret"), os.path.join(self.old, "root/.codex"))
        self.assertEqual(self.save(["chats"]).returncode, 0)
        self.assertEqual(os.listdir(self.out), ["chats-claude.enc"])
        os.makedirs(os.path.join(self.new, "root"))
        os.symlink(os.path.join(self.d, "secret"), os.path.join(self.new, "root/.claude"))
        r = self.run_tool(["restore", self.out, "--chats", "--yes"], self.new)
        self.assertNotEqual(r.returncode, 0)
        self.assertEqual(os.listdir(os.path.join(self.d, "secret")), ["x"])

    def test_a_hostile_archive_stays_out(self):
        import io
        import tarfile

        def archive(*members):
            out = io.BytesIO()
            with tarfile.open(fileobj=out, mode="w:gz") as tar:
                for name, kind, target in members + ((".rootbridge-fertig", tarfile.REGTYPE, ""),):
                    info = tarfile.TarInfo(name)
                    info.type, info.linkname = kind, target
                    tar.addfile(info)
            return out.getvalue()
        file, link, hard = tarfile.REGTYPE, tarfile.SYMTYPE, tarfile.LNKTYPE
        for members in ([("../x", file, "")], [("a", link, self.d), ("a/x", file, "")], [("a", hard, "/etc/passwd")]):
            r = subprocess.run([sys.executable, "-I", HELPER, "load", "work", "claude", RULES, "add"], input=archive(*members),
                               env=dict(os.environ, RB_FILES_ROOT=self.new), capture_output=True)
            self.assertNotEqual(r.returncode, 0, members)
            self.assertEqual(os.listdir(os.path.join(self.new, "root/work")), [])
        self.assertFalse(os.path.exists(os.path.join(self.d, "x")))

    def test_size_counts_what_save_takes(self):
        self.write(self.old, "root/work/a", "12345")
        r = subprocess.run([sys.executable, "-I", HELPER, "size", "work", "claude", RULES], env=dict(os.environ, RB_FILES_ROOT=self.old),
                           capture_output=True, text=True)
        self.assertEqual(json.loads(r.stdout.split(" ", 1)[1]), {"files": 1, "bytes": 5})


if __name__ == "__main__":
    unittest.main()
