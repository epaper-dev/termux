#!/usr/bin/env python3
"""rootbridge-backup - back up and restore the settings and secrets of the installation (rootbridge backup | restore).

  rootbridge-backup.py backup  [DIR]          settings and secrets of Termux and the guest into DIR
  rootbridge-backup.py restore [DIR] [--yes] [--no-device]  back from DIR: checks it, shows what goes where, asks what
                                              of it, then copies (--no-device: without the device configuration)
  rootbridge-backup.py restore [DIR] --legacy a backup of the earlier backup script (it has no seal)
  --chats, --work: backup saves the conversations of the agents and their work folders too, each into a file of its own (rootbridge_stream.py);
                                              restore brings only these back (without them it asks for those that it finds)
  (DIR: default /sdcard/backup/termux)

DIR holds a.tgz (settings), k.enc (secrets: a tar.gz encrypted by openssl with your password, aes-256-cbc, pbkdf2,
200000 rounds), h (their SHA-256 checksums, as sha256sum writes them) and m (a seal: HMAC-SHA256 over both checksums,
with a key derived from your password, pbkdf2 200000 rounds; its salt next to it). In both archives t/ is the Termux home
and g/ the root of the guest. The previous backup stays in DIR/previous until the new one is complete.

DIR lies in Android's shared storage, where other apps can write, so restore runs nothing from it and treats it as data:
- It reads each file once into memory and checks and restores exactly those bytes.
- It checks the checksums (a damaged backup is refused) and the seal with your password, before anything is copied: only
  who knows the password can have made the backup. A seal that is missing, empty or unreadable is refused; a backup of the
  earlier backup script (it has none) is restored only with --legacy and after you typed "ja".
- Lines "exclude" of the lists hold for restore too: what they name does not come back.
- It shows what goes where, numbered, and asks what of it comes back: the device configuration (the device file, the
  Termux keys row, and in the config the device, its keys, the phantom process killer and the Remote Control name: on
  another device you want the logins, not these), and single numbers to leave out. --yes: without asking (the tests);
  --no-device: without the device configuration.
- It unpacks with tarfile's "data" filter (no absolute paths, no "..", no links that point out, no device files) into a
  private temporary folder and copies into the Termux home and the guest only, never through a link on the way there.
A backup also leaves its checksums in backup.sha256 next to the config, where only Termux reads: restore names it when the
backup is the one you made last.

Links are not followed: backup names and skips them. What is saved: the list backup.list next to this file (rootbridge, git, Claude Code, Codex; it must be there), and your
own lines in backup.list next to the config. A line: "settings|secret termux|guest PATH" (PATH relative to the Termux home
or the root of the guest; * ? [] as in the shell), or "exclude termux|guest PATH". # starts a comment. What a secret line
names never goes into the settings, also when a settings line names a folder around it.

With separated agents (RB_SEPARATED names them, RB_SELF is the rootbridge command) the backup is the same, only the way to the
files of the guest's home differs: each agent hands its own ones over, and gets them back, through rootbridge-agent-files.py under its
own user number (agent_of says whose a path is). So a backup of either variant can be restored on the other. The rest of the guest
(/etc/termux-rootbridge.conf) is the one of the shared guest, from where rootbridge update brings it to the agents.

Environment: ROOTBRIDGE_CONFIG (the config; the private files next to it), RB_GUEST_ROOT (the root of the guest; else
found under $PREFIX/var/lib/proot-distro like the installer), RB_SEPARATED and RB_SELF
(above), RB_SESSIONS (1: sessions run in the guest, so no conversations and work folders come
back), RB_BIG (later: leave them out; install.sh, whose guest is not ready yet, names the way at its end), BKPW (the password; the tests), HOME, PREFIX.
"""
import getpass
import glob
import hashlib
import hmac
import errno
import fcntl
import io
import json
import os
import re
import shutil
import signal
import subprocess
import termios
import sys
import tarfile
import fnmatch
import tempfile
import time

HERE = os.path.dirname(os.path.realpath(__file__))
HOME = os.environ.get("HOME", "/data/data/com.termux/files/home")
PREFIX = os.environ.get("PREFIX", "/data/data/com.termux/files/usr")
CONFIG = os.environ.get("ROOTBRIDGE_CONFIG", os.path.join(HOME, ".config/termux-rootbridge/config"))
# Everything private lives in the Termux home, whatever ROOTBRIDGE_CONFIG says (the config itself may sit elsewhere, even on
# shared storage): the own list that decides what goes into the plain archive, the lock, the checksums of the last backup.
PRIVATE = os.path.join(HOME, ".config", "termux-rootbridge")
OWN_LIST = os.path.join(PRIVATE, "backup.list")
BASE_LIST = os.path.join(HERE, "backup.list")
TRUSTED = os.path.join(PRIVATE, "backup.sha256")   # the checksums of the last backup, where only Termux can read
DEFAULT_DIR = "/sdcard/backup/termux"
FILES = ("a.tgz", "k.enc")
ALL = FILES + ("h", "m")
ROUNDS = 200000
SUFFIX = ".rootbridge-%d" % os.getpid()
# The guest user's home as the guest installer has it (ROOTBRIDGE_GUEST_HOME, default /root), relative to the guest root.
# The lists say root/...; for a guest with another home that prefix becomes this one. A backup records the home it was made
# from (GUEST_HOME_ARC) and restore refuses another one: its files lie under other paths there.
GUEST_HOME_REL = os.environ.get("ROOTBRIDGE_GUEST_HOME", "/root").strip("/")
if not GUEST_HOME_REL or ".." in GUEST_HOME_REL.split("/") or "." in GUEST_HOME_REL.split("/"):
    print("rootbridge: ROOTBRIDGE_GUEST_HOME ist kein gültiger Pfad", file=sys.stderr)
    sys.exit(1)
OWN_TEXT = None   # the own list as read once (backup archives exactly these bytes)
CONFIG_TOKEN = "@config"   # in the lists: the active Termux config, wherever ROOTBRIDGE_CONFIG puts it
CONFIG_ARC = ".config/termux-rootbridge/config"   # its stable name in the archives
OWN_LIST_ARC = "t/.rootbridge-own-list"   # your own list, carried in k.enc so that a restore on a new installation knows it
OPENSSL = ["openssl", "enc", "-aes-256-cbc", "-pbkdf2", "-iter", str(ROUNDS), "-pass", "env:RB_BACKUP_PW"]


def say(text=""):
    print(text, flush=True)


def die(text):
    print("rootbridge: " + text, file=sys.stderr, flush=True)
    sys.exit(1)


def guest_root():
    """The root of the guest (the distro of the config, as install.sh finds it), or None when there is none yet."""
    if os.environ.get("RB_GUEST_ROOT"):
        return os.environ["RB_GUEST_ROOT"] if os.path.isdir(os.environ["RB_GUEST_ROOT"]) else None
    distro = "ubuntu"
    try:
        with open(CONFIG, encoding="utf-8") as fh:
            for line in fh:
                if line.startswith("DISTRO="):
                    distro = line.split("=", 1)[1].strip().strip("\"'") or distro
    except OSError:
        pass
    if not re.fullmatch(r"[A-Za-z0-9][A-Za-z0-9._-]*", distro) or distro.endswith(".."):
        die("DISTRO=%s in der Konfig ist kein gültiger Name" % distro)
    base = os.path.realpath(os.path.join(PREFIX, "var/lib/proot-distro"))
    for root in (os.path.join(PREFIX, "var/lib/proot-distro/containers", distro, "rootfs"),
                 os.path.join(PREFIX, "var/lib/proot-distro/installed-rootfs", distro)):
        if os.path.isdir(root):   # the rootfs is the guest; a missing home is made when files come back
            if not os.path.realpath(root).startswith(base + os.sep):   # a link out of proot-distro's folder
                die("%s liegt nicht unter %s" % (root, base))
            return root
    return None


AGENTS = os.environ.get("RB_SEPARATED", "").split()
AGENT_FILES = ["python3", "-I", "/usr/local/lib/termux-rootbridge/rootbridge-agent-files.py"]
AGENT_DONE = ".rootbridge-fertig"   # the last thing the helper sends: what came before is complete
AGENT_GIT_USER = ".rootbridge-git-user"   # what git_user found and GIT_LOGIN, for every agent but Claude
# the login for git over https, as rootbridge-agent-home.sh writes it
GIT_LOGIN = b'''[credential]
\thelper = "!f() { test \\"$1\\" = get && git credential-store get; }; f"
\thelper = !command -v gh >/dev/null && gh auth git-credential
'''
# whose home a path of /root lies in; everything that is not named here is Claude's. The SSH keys, the shell file and the settings of git are of each
# agent alone (git runs programs that its settings name): those of Codex and OpenCode have a name of their own in the backup (and in a
# guest without separation), .ssh-codex for .ssh, so that they never mix with Claude's. Claude's .bashrc has one too: the one of a guest
# without separation holds what the installer wrote for it. The login, the settings and the model of the OpenCode that reviews its commits
# lie in folders of their own there (claude-reviewer), where the review hook looks for them first
OWN_PATHS = (".ssh", ".gitconfig", ".config/git", ".bashrc")
CLAUDE_OWN_PATHS = (".bashrc", ".config/opencode", ".local/share/opencode", ".local/state/opencode")
AGENT_PATHS = {"codex": (".codex",),
               "opencode": (".opencode", ".config/opencode", ".local/share/opencode", ".local/state/opencode")}
OWN_NAMES = {agent: {p: p + "-" + agent for p in OWN_PATHS} for agent in AGENT_PATHS}   # path in the home: name in the backup
OWN_NAMES["claude"] = {p: p + "-claude" if p == ".bashrc" else p.replace("/opencode", "/claude-reviewer/opencode") for p in CLAUDE_OWN_PATHS}
AGENT_PATHS = {agent: paths + tuple(OWN_NAMES[agent].values()) for agent, paths in AGENT_PATHS.items()}
# what every agent gets a copy of: the logins of git and GitHub, no settings; and the rules of Codex, which its reviews for
# Claude follow too (as rootbridge-agent-home.sh fills it)
SHARED_PATHS = (".git-credentials", ".config/git/credentials", ".config/gh/hosts.yml")
REVIEW_PATHS = (".codex/AGENTS.md",)
# what else a home of an agent has (as rootbridge-agent-home.sh fills it). The rest of /root stays in the shared guest when the agents are
# separated: keys that only your own list names, the ones of adb
HOME_PATHS = (".claude", ".claude.json", ".local/share/claude", ".local/state/claude", ".local/bin/claude", ".config/gh", ".local/share/rootbridge",
              ".profile", ".bash_logout", "work", "share") + OWN_PATHS + SHARED_PATHS + tuple(OWN_NAMES["claude"].values())
OLD_GUEST = None   # with separated agents: the files (relative to /root) that this backup took from the shared guest
# your voice for Articulino: the agents hear the one of the guest (root hands each a copy at the start), which comes from the shared guest;
# one that was recorded in a session of Claude counts only while the guest has none
VOICE_FILE = "root/.local/share/rootbridge/voice.wav"


def below(rel, paths):
    return any(rel == p or rel.startswith(p + "/") for p in paths)


def renamed(agent, rel, home=False):
    """The name in the backup of rel, a path in the home of the agent; with home the way back."""
    for path, name in OWN_NAMES[agent].items():
        old, new = (name, path) if home else (path, name)
        if below(rel, (old,)):
            return new + rel[len(old):]
    return rel


def agent_of(rel):
    """The agent whose home holds rel (relative to /root)."""
    return next((agent for agent, paths in AGENT_PATHS.items() if below(rel, paths)), "claude")


def in_a_home(rel):
    return agent_of(rel) != "claude" or below(rel, HOME_PATHS)


def goes_to_old_guest(rel, from_old):
    """True when a restore for separated agents puts rel (relative to /) into the shared guest (from_old: old_guest_of)."""
    home, _, name = rel.partition("/")
    return home != "root" or not in_a_home(name) and (from_old is None or name in from_old)


def ask_agent(agent, action, data=b""):
    """Runs the helper as the agent; its output. What it could not do it says on stderr. Whether it came to its end tells AGENT_DONE,
    not the exit status: su may report an error after a success."""
    return subprocess.run([os.environ["RB_SELF"], "agent-run", agent] + AGENT_FILES + action.split(), input=data,
                          stdout=subprocess.PIPE).stdout


def agent_failed(agent, what):
    die("%s: die Dateien des Agenten ließen sich nicht %s (nach einem Update des Installers: erst rootbridge update guest)" % (agent, what))


def claude_keys():
    """The private SSH keys in Claude's home, asked for on their own: exclude lines keep them out of the backup, not out of this."""
    try:
        with tarfile.open(fileobj=io.BytesIO(ask_agent("claude", "save", b"take root/.ssh\n"))) as tar:
            members = tar.getmembers()
            if members[-1].name != AGENT_DONE:
                raise tarfile.TarError("cut off")
            files = [tar.extractfile(info).read() for info in members if info.isfile()]
    except (tarfile.TarError, IndexError):
        agent_failed("claude", "lesen; keine Sicherung gemacht")
    return {data for data in files if b"PRIVATE KEY" in data}


def collect_agents(entries, stage):
    """The files of the guest that the lists name, gathered in stage, which then stands for the root of the guest."""
    wanted = []
    for kind, side, pattern in entries:
        if side != "guest" or kind == "exclude":
            continue
        if pattern == "root" or pattern.startswith("root/"):
            wanted.append(pattern)
        else:
            old = guest_root()
            for path in expand(old, pattern) if old else ():
                if os.path.islink(path) or not os.path.isfile(path):
                    say("  übersprungen (mit getrennten Agenten nur einzelne Dateien außerhalb von /root): %s" % path)
                    continue
                target = os.path.join(stage, os.path.relpath(path, old))
                os.makedirs(os.path.dirname(target), exist_ok=True)
                shutil.copy2(path, target)
    for agent in sorted({agent_of(p[5:]) for p in wanted} - set(AGENTS)):
        say("  %s läuft nicht getrennt: seine Dateien sind nicht dabei" % agent)
    copies = claude_keys() if "claude" in AGENTS and len(AGENTS) > 1 else ()
    # every agent gets every pattern (one like root/.local/share/* names files of several) and hands over what of it is its own
    for agent in sorted(AGENTS):
        others = ["root/" + p for other, paths in AGENT_PATHS.items() if other != agent for p in paths
                  if agent != "claude" or p not in CLAUDE_OWN_PATHS]
        # what has a name of its own in the backup (.config/git-codex) has the usual one in the home (.config/git). An exclude line
        # means the name in the backup: root/.ssh is Claude's and leaves the keys of the others alone
        at_home = lambda p: "root/" + renamed(agent, p[5:], home=True) if p.startswith("root/") else p
        excluded = [at_home(p) for k, side, p in entries if k == "exclude" and side == "guest"
                    and renamed(agent, p[5:]) == p[5:]]
        ask = ["take %s\n" % name for name in sorted({*wanted, *map(at_home, wanted)})]
        ask += ["exclude %s\n" % p for p in others + excluded]
        data = ask_agent(agent, "save", "".join(ask).encode())
        try:
            with tarfile.open(fileobj=io.BytesIO(data)) as tar:   # from the agent: data, unpacked with the filter
                members = tar.getmembers()
                if members[-1].name != AGENT_DONE:
                    raise tarfile.TarError("cut off")
                own = []
                for info in members:
                    if any(part in ("", ".", "..") for part in info.name.split("/")):   # it would end up elsewhere than its name says
                        raise tarfile.TarError("unsafe name")
                    if not info.isfile() or not info.name.startswith("root/"):
                        continue
                    if agent in AGENT_PATHS and info.name.startswith("root/.ssh/") and tar.extractfile(info).read() in copies:
                        continue   # a copy of Claude's key, from when every home was filled with them
                    if below(info.name[5:], SHARED_PATHS):
                        # the shared logins are Claude's: an old copy must not come back over a new one. Without Claude the first one counts
                        if agent == "claude" or "claude" not in AGENTS and not os.path.exists(os.path.join(stage, info.name)):
                            own.append(info)
                        continue
                    info.name = "root/" + renamed(agent, info.name[5:])
                    if agent_of(info.name[5:]) == agent:   # each agent only for the paths that are its own
                        own.append(info)
                tar.extractall(stage, filter="data", members=own)
        except (tarfile.TarError, IndexError):
            agent_failed(agent, "lesen; keine Sicherung gemacht")
    old = guest_root()
    collect_old_guest(old, wanted, entries, stage)
    voice = os.path.join(old, VOICE_FILE) if old else ""
    if os.path.isfile(voice) and os.path.realpath(voice) == os.path.join(os.path.realpath(old), VOICE_FILE):   # no link on the way
        os.makedirs(os.path.dirname(os.path.join(stage, VOICE_FILE)), exist_ok=True)
        shutil.copy2(voice, os.path.join(stage, VOICE_FILE))


def file_behind(root, rel):
    """The regular file rel below root, or None: no link, on the way neither. But proot's link for a hard link is the file that it names."""
    real, path = os.path.realpath(root), os.path.realpath(os.path.join(root, rel))
    hard_link = os.path.islink(os.path.join(root, rel)) and os.path.dirname(path) == os.path.join(real, ".l2s")
    return path if os.path.isfile(path) and (hard_link or path == os.path.join(real, rel)) else None


def collect_old_guest(old, wanted, entries, stage):
    """The files that no home of an agent is meant to have, and none has, from the shared guest into stage; OLD_GUEST names them."""
    global OLD_GUEST
    OLD_GUEST = []
    if not old:
        return

    def unreadable(e):   # a backup without it would be wrong
        die("%s nicht lesbar (%s); keine Sicherung gemacht" % (e.filename, e.strerror))

    excluded = [pattern.split("/") for kind, side, pattern in entries if kind == "exclude" and side == "guest"]
    for path in sorted({path for pattern in wanted for path in expand(old, pattern)}):
        folder = os.path.isdir(path) and not os.path.islink(path)
        for source in [os.path.join(d, n) for d, _dirs, names in os.walk(path, onerror=unreadable) for n in names] if folder else [path]:
            rel = os.path.relpath(source, old)
            target = os.path.join(stage, rel)
            parts = rel.split("/")
            if (in_a_home(rel[len("root/"):]) or os.path.lexists(target)
                    or any(len(parts) >= len(p) and all(map(fnmatch.fnmatchcase, parts, p)) for p in excluded)):
                continue
            content = file_behind(old, rel)
            if not content:
                say("  übersprungen (Link oder Sonderdatei): %s" % source)
                continue
            os.makedirs(os.path.dirname(target), exist_ok=True)
            try:
                shutil.copy2(content, target, follow_symlinks=False)
            except OSError as e:
                unreadable(e)
            OLD_GUEST.append(rel[len("root/"):])
    if OLD_GUEST:
        say("  aus dem gemeinsamen Gast, weil sie in keinem Home der Agenten liegen: %d Dateien" % len(OLD_GUEST))


def give_agents(home, no_user):
    """The restored home (a staged tree) to the agents: each gets its own files and a copy of the shared ones (no_user: git_left_out). All or nothing: when
    one does not get them, the others give theirs back."""
    names = sorted(os.path.relpath(os.path.join(d, n), home) for d, _dirs, files in os.walk(home) for n in files)
    given = []   # (agent, the time that names its load)
    for agent in sorted({agent_of(n) for n in names} - set(AGENTS)):
        say("  %s läuft hier nicht getrennt: seine Dateien bleiben in der Sicherung" % agent)
    # Ctrl-C or a closed window would end the program of an agent between its last file and the time that names the load: they count
    # only after the agents are done (what runs below inherits it)
    say("Die Agenten bekommen ihre Dateien; das lässt sich jetzt nicht abbrechen.")
    before = {s: signal.signal(s, signal.SIG_IGN) for s in (signal.SIGINT, signal.SIGHUP, signal.SIGTERM)}
    try:
        for agent in AGENTS:
            give_agent(agent, home, names, given, no_user)
    except BaseException:
        for agent, stamp in reversed(given):
            if AGENT_DONE.encode() not in ask_agent(agent, "undo " + stamp):
                say("  %s: NICHT zurückgesetzt; die alten Dateien liegen in seinem Home in .rootbridge-vor-wiederherstellung/%s" % (agent, stamp))
        raise
    finally:
        for s, handler in before.items():
            signal.signal(s, handler)


def git_user(home, suffix=""):
    """The section [user] for git, with the name and the email of Claude's settings of git below home (or of the agent that the suffix
    names), if they are there. No other setting: git runs programs that some of them name."""
    found = {}
    for path in (".config/git%s/config" % suffix, ".gitconfig" + suffix):   # the last one counts, as for git
        try:
            with open(os.path.join(home, path), "rb") as fh:
                lines = fh.read().splitlines()
        except (FileNotFoundError, NotADirectoryError):
            continue
        section = b""
        for line in lines:
            head = re.match(rb"\s*\[([^\]]*)\]", line)
            if head:
                section, line = head.group(1).strip().lower(), line[head.end():]
            pair = re.match(rb"\s*(name|email)\s*=.*[^\\\s]\s*$", line, re.IGNORECASE)   # not one that goes on in the next line
            if section == b"user" and pair:
                found[pair.group(1).lower()] = b"\t" + line.strip() + b"\n"
    return b"[user]\n" + b"".join(found.values())


def git_left_out(entries, left_out):
    """The agents whose settings of git an exclude line or the choice at the restore leaves as they are: they get no name for commits."""
    return [agent for agent in AGENT_PATHS for path in (".gitconfig", ".config/git")
            if ("g", "root/" + OWN_NAMES[agent][path]) in left_out
            or not listed(tarfile.TarInfo("g/root/" + OWN_NAMES[agent][path] + ("/config" if path == ".config/git" else "")), entries)]


def seed_git(trees, guest, entries, left_out):
    """For a restore without separation: git reads only its usual files there. A backup of separated agents without Claude has none of
    them, only those of Codex or OpenCode beside them: a guest without settings of git gets the name for commits from there, and the login."""
    usual = (".gitconfig", ".config/git/config")
    homes = [os.path.join(tree, "g", "root") for tree in trees]
    if (any(os.path.lexists(os.path.join(home, path)) for home in homes + [os.path.join(guest, "root")] for path in usual)
            or {("g", "root/.gitconfig"), ("g", "root/.config/git")} & set(left_out) or not listed(tarfile.TarInfo("g/root/.gitconfig"), entries)):
        return
    for home, agent in ((home, agent) for agent in AGENT_PATHS for home in homes):
        user = git_user(home, "-" + agent)
        if b"=" in user:
            with open(os.path.join(home, ".gitconfig"), "wb") as fh:
                fh.write(user + GIT_LOGIN)
            say("  Name für Commits und Login von Git kommen aus den Einstellungen von %s (~/.gitconfig)" % agent)
            return


def give_agent(agent, home, names, given, no_user):
    mine = [n for n in names if agent_of(n) == agent or below(n, SHARED_PATHS) or (agent == "claude" and below(n, REVIEW_PATHS))]
    user = b"" if agent == "claude" or agent in no_user else git_user(home)
    if not mine and b"=" not in user:
        return
    # the shared logins last: they go before one of the same name in an own folder
    files = {renamed(agent, name, home=True): name for name in sorted(mine, key=lambda n: below(n, SHARED_PATHS))}
    content = {}
    for target, name in files.items():
        with open(os.path.join(home, name), "rb") as fh:
            content[target] = fh.read()
    out = io.BytesIO()
    with tarfile.open(fileobj=out, mode="w") as tar:
        for target, data in content.items():
            info = tar.gettarinfo(os.path.join(home, files[target]), "root/" + target)
            info.size = len(data)
            tar.addfile(info, io.BytesIO(data))
        if agent != "claude":
            info = tarfile.TarInfo(AGENT_GIT_USER)
            settings = user and user + GIT_LOGIN
            info.size = len(settings)
            tar.addfile(info, io.BytesIO(settings))
        tar.addfile(tarfile.TarInfo(AGENT_DONE))
    answer = re.search(re.escape(AGENT_DONE) + r" ([0-9-]+)", ask_agent(agent, "load", out.getvalue()).decode("utf-8", "replace"))
    if not answer:
        agent_failed(agent, "zurückspielen; alles bleibt, wie es war")
    given.append((agent, answer.group(1)))
    say("  %s: %d Dateien; was sie ersetzt haben, liegt in seinem Home in .rootbridge-vor-wiederherstellung" % (agent, len(files)))


def stage_dir():
    """~/.cache/rootbridge-backup, checked: a real folder (no link) of ours that nobody else can enter."""
    path = HOME
    for part in (".cache", "rootbridge-backup"):
        path = os.path.join(path, part)
        try:
            os.mkdir(path, 0o700)
        except FileExistsError:
            pass
        st = os.lstat(path)   # every component: a link (~/.cache pointing to shared storage) is refused
        if not os.path.stat.S_ISDIR(st.st_mode) or st.st_uid != os.geteuid():
            die("%s ist kein eigener Ordner (Link oder fremd); nichts wiederhergestellt" % path)
    os.chmod(path, 0o700)
    for name in os.listdir(path):   # of a run that was killed; the lock is ours, so nobody uses them
        if name.startswith(".stage-"):
            shutil.rmtree(os.path.join(path, name))
    return path


def check_private():
    """PRIVATE (~/.config/termux-rootbridge) exists, and every component below the Termux home is a real folder of ours:
    a link (~/.config pointing to shared storage) would let other apps change the lists, the lock and the checksums."""
    path = HOME
    for part in os.path.relpath(PRIVATE, HOME).split(os.sep):
        path = os.path.join(path, part)
        try:
            os.mkdir(path, 0o700)
        except FileExistsError:
            pass
        st = os.lstat(path)
        if not os.path.stat.S_ISDIR(st.st_mode) or st.st_uid != os.geteuid():
            die("%s ist kein eigener Ordner (Link oder fremd)" % path)


def take_lock():
    """One backup or restore at a time (they share rotation, staging and the files they replace). The lock lives as long
    as the returned file is open (until the process ends)."""
    check_private()
    # no truncating, no following a link that someone put in place of the lock file
    fd = os.open(os.path.join(PRIVATE, "backup.lock"), os.O_RDWR | os.O_CREAT | os.O_NOFOLLOW, 0o600)
    lock = os.fdopen(fd, "r+")
    try:
        fcntl.flock(lock, fcntl.LOCK_EX | fcntl.LOCK_NB)
    except OSError:
        die("eine andere Sicherung oder Wiederherstellung läuft gerade; danach nochmal")
    return lock


def config_value(key, path=None):
    """The line KEY=... of the Termux config (or of the file path), or None."""
    try:
        with open(path or CONFIG, encoding="utf-8") as fh:
            lines = [l.rstrip("\n") for l in fh if l.startswith(key + "=")]
    except OSError:
        return None
    return lines[-1] if lines else None


def pin_line(path, key, line):
    """In the staged file path (our own copy, before it is installed) put this installation's KEY=... line (or drop the
    backup's one when there was none), so that the restored config still names the guest that receives the files."""
    with open(path, encoding="utf-8") as fh:
        lines = fh.read().splitlines()
    rest = [l for l in lines if not l.startswith(key + "=")]
    if line is not None:
        rest.append(line)
    if rest != lines:
        with open(path, "w", encoding="utf-8") as fh:
            fh.write("\n".join(rest) + "\n")


def expand(root, pattern):
    """The existing paths of pattern below root, matched part by part with fnmatch (hidden files too, exactly as the
    filters for secret and exclude lines match them: both passes must see the same files)."""
    paths = [root]
    for part in pattern.split("/"):
        nxt = []
        for base in paths:
            if not any(c in part for c in "*?["):
                nxt.append(os.path.join(base, part))
                continue
            try:
                names = sorted(os.listdir(base))
            except (FileNotFoundError, NotADirectoryError):
                continue   # not there: nothing to save
            except OSError as e:   # there, but not readable: a backup without it would be wrong, so it stops
                die("%s nicht lesbar (%s); keine Sicherung gemacht" % (base, e.strerror))
            nxt += [os.path.join(base, n) for n in names if fnmatch.fnmatchcase(n, part)]
        paths = nxt
    found = []
    for p in paths:
        try:
            os.lstat(p)
        except (FileNotFoundError, NotADirectoryError):
            continue   # genuinely not there
        except OSError as e:   # there, but a folder on the way cannot be read: a backup without it would be wrong
            die("%s nicht lesbar (%s); keine Sicherung gemacht" % (p, e.strerror))
        found.append(p)
    return sorted(found)


def parse_list(text, label, remap=False):
    """The lines of a list: (kind, side, pattern). remap: the built-in list says root/... for the guest's home; with another
    home (ROOTBRIDGE_GUEST_HOME) that prefix becomes the real one. Your own list is never remapped: a path in it is literal."""
    entries = []
    for number, line in enumerate(text.splitlines(), 1):
        line = line.split("#", 1)[0].strip()
        if not line:
            continue
        parts = line.split(None, 2)
        if len(parts) == 3:   # one spelling for backup and restore: "root/.ssh/" and "root/./.ssh" are root/.ssh
            parts[2] = "/".join(p for p in parts[2].split("/") if p not in ("", "."))
        if (len(parts) != 3 or not parts[2] or parts[0] not in ("settings", "secret", "exclude")
                or parts[1] not in ("termux", "guest") or parts[2].startswith("/") or ".." in parts[2].split("/")):
            die("%s, Zeile %d: unverständlich: %s" % (label, number, line))
        if remap and parts[1] == "guest" and (parts[2] == "root" or parts[2].startswith("root/")):
            parts[2] = GUEST_HOME_REL + parts[2][4:]   # root/.claude -> <the guest's home>/.claude
        entries.append(tuple(parts))
    return entries


def read_lists():
    """The lines of both lists. The base list must be there, your own is optional."""
    global OWN_TEXT
    check_private()   # the own list is read from there: not through a link
    entries = []
    for path, required in ((BASE_LIST, True), (OWN_LIST, False)):
        try:
            # opened without following a link and read once: what is parsed is what is archived (OWN_TEXT)
            fd = os.open(path, os.O_RDONLY | os.O_NOFOLLOW)
            with os.fdopen(fd, "r", encoding="utf-8") as fh:
                text = fh.read()
            entries += parse_list(text, path, remap=(path == BASE_LIST))
            if path == OWN_LIST:
                OWN_TEXT = text
        except FileNotFoundError:
            if required:
                die("die Liste %s fehlt (bash install.sh)" % path)
        except OSError as e:
            if e.errno == errno.ELOOP:
                die("%s ist ein Link; die Liste wird nicht durch einen Link hindurch gelesen" % path)
            die("%s nicht lesbar (%s)" % (path, e.strerror))
    return entries + shell_file_excluded(entries)


def shell_file_excluded(entries):
    """An exclude line for .bashrc also means the one of a separated Claude, which has a name of its own in the backup."""
    name = GUEST_HOME_REL + "/.bashrc"
    return [("exclude", "guest", name + "-claude")] if any(
        kind == "exclude" and side == "guest" and fnmatch.fnmatchcase(name, pattern) for kind, side, pattern in entries) else []


def merged_own_list(saved):
    """The own list as it must be after the restore: the backup's list when this installation has none, else the local
    one plus the lines of the backup's list it lacks (a secret line of the backup must hold for the files it restores).
    None when nothing changes. The caller installs it together with the restored files, in one transaction."""
    if os.path.islink(OWN_LIST):
        die("%s ist ein Link; die Liste der Sicherung wird nicht durch einen Link hindurch gespeichert" % OWN_LIST)
    try:
        with open(OWN_LIST, encoding="utf-8") as fh:
            local = fh.read()
    except FileNotFoundError:
        local = None
    wanted = parse_list(saved, "die Liste in der Sicherung")
    if local is None:
        return "".join("%s %s %s\n" % e for e in wanted) or None
    have = set(parse_list(local, OWN_LIST))
    missing = [e for e in wanted if e not in have]
    if not missing:
        return None
    return local + ("" if local.endswith("\n") or not local else "\n") + "".join("%s %s %s\n" % e for e in missing)


def merge_protect_list(plain):
    """In the staged protect.list: the paths of this installation stay (a file that is protected now must not drop out of the list, or
    protect off no longer finds it). True when the backup adds some."""
    rel = os.path.relpath(os.path.join(PRIVATE, "protect.list"), HOME)
    staged = os.path.join(plain, "t", rel)
    if not os.path.isfile(staged):
        return False
    with open(staged, encoding="utf-8") as fh:
        saved = fh.read().splitlines()
    try:
        with open(os.path.join(HOME, rel), encoding="utf-8") as fh:
            local = fh.read().splitlines()
    except FileNotFoundError:
        local = []
    with open(staged, "w", encoding="utf-8") as fh:
        fh.write("".join(line + "\n" for line in dict.fromkeys(local + saved)))
    return not set(saved) <= set(local)


GUEST_HOME_ARC = "t/.rootbridge-guest-home"   # the guest home of the backup's guest, in k.enc


OLD_GUEST_ARC = "t/.rootbridge-old-guest"   # OLD_GUEST as JSON, in k.enc (null: a backup without separation)


def old_guest_of(secrets):
    """The files that a backup of separated agents took from the shared guest; None for one without separation. An earlier backup does not say
    it: one with separated agents took none, and it never has a .bashrc under that name."""
    with tarfile.open(fileobj=io.BytesIO(secrets), mode="r:gz") as tar:
        names = tar.getnames()
        if OLD_GUEST_ARC in names:
            return json.loads(tar.extractfile(OLD_GUEST_ARC).read())
        return None if "g/root/.bashrc" in names else []


def home_rel_of(secrets):
    """The guest home the backup was made from (member GUEST_HOME_ARC of k.enc), as a relative path, or None."""
    try:
        with tarfile.open(fileobj=io.BytesIO(secrets), mode="r:gz") as tar:
            info = tar.getmember(GUEST_HOME_ARC)
            text = tar.extractfile(info).read(512).decode("utf-8").strip().strip("/") if info.isfile() else ""
    except (KeyError, tarfile.TarError, OSError, EOFError, UnicodeDecodeError):
        return None
    parts = text.split("/")
    return text if text and not any(p in ("", ".", "..") for p in parts) else None


def own_list_of(secrets):
    """The own list a backup carries (member OWN_LIST_ARC of k.enc), as text, or None."""
    try:
        with tarfile.open(fileobj=io.BytesIO(secrets), mode="r:gz") as tar:
            try:
                info = tar.getmember(OWN_LIST_ARC)
            except KeyError:
                return None
            if not info.isfile() or info.size > 1 << 20:
                return None
            return tar.extractfile(info).read().decode("utf-8")
    except (tarfile.TarError, OSError, EOFError, UnicodeDecodeError):
        return None




NOFOLLOW_DIR = os.O_RDONLY | os.O_DIRECTORY | os.O_NOFOLLOW


def open_dir(root, parts, create=False):
    """A descriptor of root/parts, opened part by part with O_NOFOLLOW relative to the one before: a link anywhere on the
    way fails (OSError), also one swapped in while we run. create: missing folders are made (0700)."""
    fd = os.open(root, os.O_RDONLY | os.O_DIRECTORY)
    try:
        for part in parts:
            if create:
                try:
                    os.mkdir(part, 0o700, dir_fd=fd)
                except FileExistsError:
                    pass
            nxt = os.open(part, NOFOLLOW_DIR, dir_fd=fd)
            os.close(fd)
            fd = nxt
    except OSError:
        os.close(fd)
        raise
    return fd


def pack(entries, kind, roots):
    """A tar.gz (bytes) of the paths of this kind (t/ Termux home, g/ guest). Left out: what is excluded, for the
    settings everything a secret line names, and every link (named, not followed: a running guest cannot point us at a
    Termux file), except in the secrets proot's links for hard links into the guest's own /.l2s, which stand for their
    file. Every file is opened through descriptors with O_NOFOLLOW from its root down."""
    prefixes = {"termux": "t", "guest": "g"}
    # Decided for each path when it is reached, by the lines' patterns, not from a list made at the start: a file that
    # appears while we run (a login) is still kept out of the settings if a secret line names it.
    # (@config stands for the path of the active config, so that a settings line naming it cannot let it into a.tgz)
    config_rel = os.path.relpath(CONFIG, roots["termux"]) if roots.get("termux") else CONFIG_ARC
    skipping = [(side, (config_rel if pattern == CONFIG_TOKEN else pattern).split("/")) for k, side, pattern in entries
                if k == "exclude" or (k == "secret" and kind == "settings")]
    # the installer's own copies of a secret file (settings.json.bak-DATE) hold the old secrets: they stay out as well
    # (also the half-written NAME.new.PID of an installer run that was interrupted)
    skipping += [(side, parts[:-1] + [parts[-1] + suffix]) for side, parts in skipping[:]
                 if not parts[-1].endswith("*") for suffix in (".bak*", ".new*")]

    real_config = os.path.realpath(CONFIG)

    def l2s_open(dfd, name, side):
        """proot keeps a hard link (git packs, pip, plugin caches) as a link to <guest>/.l2s/.l2s.NAME000N, itself a link
        to the file .l2s.NAME, written with the Termux path of the guest: that file is the content. Every hop must be a
        direct entry of the guest's own .l2s folder, read through it without following a link; None for every other
        link (and for a broken one)."""
        # only into the encrypted archive: the file behind it may also be a secret path's (a hard link of a login)
        if side != "guest" or kind == "settings":
            return None
        l2s = os.path.join(os.path.abspath(roots["guest"]), ".l2s")
        try:
            lfd = os.open(l2s, NOFOLLOW_DIR)
        except OSError:
            return None
        try:
            target = os.readlink(name, dir_fd=dfd)
            for _hop in range(2):
                if not os.path.isabs(target):   # proot writes absolute paths; a relative link is a project's own
                    return None
                target = os.path.normpath(target)
                entry = os.path.basename(target)
                if os.path.dirname(target) != l2s or not entry.startswith(".l2s."):
                    return None
                st = os.stat(entry, dir_fd=lfd, follow_symlinks=False)
                if os.path.stat.S_ISLNK(st.st_mode):
                    target = os.readlink(entry, dir_fd=lfd)
                    continue
                if not os.path.stat.S_ISREG(st.st_mode):
                    return None
                fd = os.open(entry, os.O_RDONLY | os.O_NOFOLLOW, dir_fd=lfd)
                if os.path.stat.S_ISREG(os.fstat(fd).st_mode):
                    return fd
                os.close(fd)
                return None
            return None
        except FileNotFoundError:
            return None
        finally:
            os.close(lfd)

    def keep(path, side, active=False):
        names = os.path.relpath(path, roots[side]).split(os.sep)
        if any(".rootbridge-" in n for n in names):   # what an interrupted restore left beside a target (a plain copy)
            return False
        if side == "termux" and os.path.abspath(path) == os.path.abspath(OWN_LIST):   # carried on its own, in k.enc
            return False
        if kind == "settings" and os.path.realpath(path) == real_config and not active:
            return False   # the config behind a link too: it belongs in k.enc only
        stage = os.path.join(os.path.abspath(HOME), ".cache", "rootbridge-backup")   # decrypted files of a restore
        # (the guest side may be staged there itself: collect_agents)
        if side == "termux" and (os.path.abspath(path) == stage or os.path.abspath(path).startswith(stage + os.sep)):
            return False
        return not any(w == side and len(names) >= len(parts) and all(fnmatch.fnmatchcase(a, b) for a, b in zip(names, parts))
                       for w, parts in skipping)

    def add(tar, dfd, name, path, arc, side, active=False):   # (arc is recomputed from the path: always the stable name)
        """Adds name in the folder dfd (path, arc: its path on disk and in the archive), a folder with its content."""
        if not keep(path, side, active):
            return
        if arc == "t/" + CONFIG_ARC and not active:   # that name is reserved for the active config, kept in k.enc
            return
        try:
            st = os.stat(name, dir_fd=dfd, follow_symlinks=False)
            if os.path.stat.S_ISDIR(st.st_mode):
                fd = os.open(name, NOFOLLOW_DIR, dir_fd=dfd)
            elif os.path.stat.S_ISREG(st.st_mode):
                fd = os.open(name, os.O_RDONLY | os.O_NOFOLLOW, dir_fd=dfd)
            elif os.path.stat.S_ISLNK(st.st_mode) and (fd := l2s_open(dfd, name, side)) is not None:
                pass
            else:
                say("  übersprungen (Link oder Sonderdatei): %s" % path)
                return
        except FileNotFoundError:
            return   # gone meanwhile
        except OSError as e:   # there, selected, but not readable: a backup without it would be wrong
            die("%s nicht lesbar (%s); keine Sicherung gemacht" % (path, e.strerror))
        try:
            st = os.fstat(fd)
            info = tarfile.TarInfo(arc)
            info.mode, info.mtime = st.st_mode & 0o7777, int(st.st_mtime)
            if os.path.stat.S_ISDIR(st.st_mode):
                info.type = tarfile.DIRTYPE
                tar.addfile(info)
                for child in sorted(os.listdir(fd)):
                    child_path = os.path.join(path, child)
                    add(tar, fd, child, child_path, arc_name(side, os.path.relpath(child_path, roots[side]).split(os.sep))
                        if side == "guest" else arc + "/" + child, side)
            else:
                info.size = st.st_size
                with os.fdopen(os.dup(fd), "rb") as fh:
                    data = fh.read()
                info.size = len(data)
                tar.addfile(info, io.BytesIO(data))
        finally:
            os.close(fd)

    buf = io.BytesIO()
    with tarfile.open(fileobj=buf, mode="w:gz") as tar:
        for k, side, pattern in entries:
            if k != kind:
                continue
            if not roots.get(side):
                say("  übersprungen (kein Gast): %s" % pattern)
                continue
            root = roots[side]
            if pattern == CONFIG_TOKEN:   # the active config (ROOTBRIDGE_CONFIG), kept under its stable name
                inside = os.path.realpath(CONFIG).startswith(os.path.realpath(root) + os.sep)
                if not inside:
                    say("  übersprungen (die Konfig liegt außerhalb von %s): %s" % (root, CONFIG))
                found = [CONFIG] if inside else []
            else:
                found = expand(root, pattern)
            if AGENTS and pattern == "root/.bashrc" and expand(root, pattern + "-claude"):
                continue   # it is there, under that name
            if not found and pattern != CONFIG_TOKEN:
                say("  fehlt, übersprungen: %s" % pattern)
            for path in found:
                parts = os.path.relpath(path, root).split(os.sep)
                arc_parts = CONFIG_ARC.split("/") if pattern == CONFIG_TOKEN else parts
                try:
                    dfd = open_dir(root, parts[:-1])
                except (FileNotFoundError, NotADirectoryError):
                    continue
                except OSError as e:
                    if e.errno == errno.ELOOP:   # a link on the way: never followed
                        say("  übersprungen (Link auf dem Weg): %s" % path)
                        continue
                    die("%s nicht lesbar (%s); keine Sicherung gemacht" % (path, e.strerror))
                try:
                    add(tar, dfd, parts[-1], os.path.normpath(path), arc_name(side, arc_parts), side,
                        pattern == CONFIG_TOKEN)
                finally:
                    os.close(dfd)
        if kind == "secret":
            info = tarfile.TarInfo(GUEST_HOME_ARC)
            info.size, info.mode = len(GUEST_HOME_REL.encode()), 0o600
            tar.addfile(info, io.BytesIO(GUEST_HOME_REL.encode()))
            names = json.dumps(OLD_GUEST).encode()
            info = tarfile.TarInfo(OLD_GUEST_ARC)
            info.size, info.mode = len(names), 0o600
            tar.addfile(info, io.BytesIO(names))
            content = OWN_TEXT.encode() if OWN_TEXT else None   # read once, with the lists
            if content:
                info = tarfile.TarInfo(OWN_LIST_ARC)
                info.size, info.mode = len(content), 0o600
                tar.addfile(info, io.BytesIO(content))
    return buf.getvalue()


def ask_password(prompt):
    # a key pressed while the installer was busy (Enter during a long download) waits in the terminal: not the answer
    try:
        with open("/dev/tty") as tty:
            termios.tcflush(tty, termios.TCIFLUSH)
    except (OSError, termios.error):
        pass
    return getpass.getpass(prompt)


def password(twice):
    if os.environ.get("BKPW"):
        return os.environ["BKPW"]
    for _ in range(3):
        first = ask_password("Passwort der Sicherung: ")
        if first:
            break
        say("  leer; bitte das Passwort eingeben")
    else:
        die("ohne Passwort keine Sicherung")
    if twice and ask_password("Noch einmal: ") != first:
        die("die beiden Passwörter sind verschieden")
    return first


def seal(pw, salt, digests):
    key = hashlib.pbkdf2_hmac("sha256", pw.encode(), salt, ROUNDS)
    return hmac.new(key, "".join(digests).encode(), hashlib.sha256).hexdigest()


def openssl(args, data, pw):
    if not shutil.which("openssl"):
        die("openssl fehlt (pkg install openssl-tool)")
    r = subprocess.run(OPENSSL + args, input=data, capture_output=True, env=dict(os.environ, RB_BACKUP_PW=pw))
    return r.stdout if r.returncode == 0 else None


def write_synced(path, data):
    with open(path, "wb") as fh:
        fh.write(data)
        fh.flush()
        os.fsync(fh.fileno())


NOFOLLOW_FILE = os.O_RDONLY | os.O_NOFOLLOW


def read_in(dfd, name):
    """The bytes of the file name in the folder dfd (opened without following a link), or None when it is not there. Any
    other error (a link, no right) is raised."""
    try:
        fd = os.open(name, NOFOLLOW_FILE, dir_fd=dfd)
    except FileNotFoundError:
        return None
    with os.fdopen(fd, "rb") as fh:
        return fh.read()


def put(dfd, name, data):
    """Makes the new file name in the folder dfd (exclusively, without following a link), written and synced."""
    fd = os.open(name, os.O_WRONLY | os.O_CREAT | os.O_EXCL | os.O_NOFOLLOW, 0o600, dir_fd=dfd)
    with os.fdopen(fd, "wb") as fh:
        fh.write(data)
        fh.flush()
        os.fsync(fh.fileno())


def write_synced(path, data):
    with open(path, "wb") as fh:
        fh.write(data)
        fh.flush()
        os.fsync(fh.fileno())


def complete_fd(dfd, pw):
    """True when the backup in the folder dfd is whole and restorable with this password: its checksums in h match a.tgz
    and k.enc, and its seal m matches them. Everything is read through the descriptor."""
    try:
        h, m = read_in(dfd, "h"), read_in(dfd, "m")
        if h is None or m is None:
            return False
        expected = {p[1]: p[0] for p in (line.split() for line in h.decode("utf-8", "replace").splitlines())
                    if len(p) == 2}
        digests = []
        for name in FILES:
            content = read_in(dfd, name)
            if content is None:
                return False
            digests.append(hashlib.sha256(content).hexdigest())
            if digests[-1] != expected.get(name):
                return False
        salt_hex, mac = m.decode().split()
        return hmac.compare_digest(seal(pw, bytes.fromhex(salt_hex), digests), mac)
    except (OSError, ValueError):
        return False


def copy_nofollow(sfd, dfd, names):
    """Copies the files names from the folder sfd into the new folder dfd without following links: a source that is a link
    (in a shared folder anyone can put one) or unreadable stops the backup before anything is replaced, a missing one is
    skipped, the targets are made new (O_EXCL), synced."""
    for name in names:
        content = read_in(sfd, name)   # a missing optional file (m of the earlier script) is skipped, any other error stops
        if content is not None:
            put(dfd, name, content)


def own_backup_dir(ffd, name):
    """name below the folder descriptor ffd is a real folder (no link) holding nothing but the backup's own files."""
    try:
        pfd = os.open(name, os.O_RDONLY | os.O_DIRECTORY | os.O_NOFOLLOW, dir_fd=ffd)
    except OSError:
        return False
    try:
        return set(os.listdir(pfd)) <= set(ALL)
    finally:
        os.close(pfd)


def remove_backup_dir(ffd, name):
    """Removes the backup folder name below ffd, through descriptors without following links, only its own file names."""
    pfd = os.open(name, os.O_RDONLY | os.O_DIRECTORY | os.O_NOFOLLOW, dir_fd=ffd)
    try:
        for entry in os.listdir(pfd):
            if entry not in ALL:
                raise OSError("%s enthält Fremdes: %s" % (name, entry))
            os.unlink(entry, dir_fd=pfd)
    finally:
        os.close(pfd)
    os.rmdir(name, dir_fd=ffd)


def new_dir(ffd, prefix):
    """A new, private folder below ffd (made exclusively); returns its name and an descriptor opened without following."""
    name = "%s%d-%s" % (prefix, os.getpid(), os.urandom(4).hex())
    os.mkdir(name, 0o700, dir_fd=ffd)
    return name, os.open(name, os.O_RDONLY | os.O_DIRECTORY | os.O_NOFOLLOW, dir_fd=ffd)


def restore_live_from(ffd, source_name):
    """Puts the files of the folder source_name (the prior generation) back as the live files, through copies made beside
    them and renamed over them: the source stays whole until the very end."""
    sfd = os.open(source_name, os.O_RDONLY | os.O_DIRECTORY | os.O_NOFOLLOW, dir_fd=ffd)
    try:
        for name in ALL:
            content = read_in(sfd, name)
            if content is None:
                continue
            tmp = ".rb-%d-%s" % (os.getpid(), name)
            put(ffd, tmp, content)
            os.replace(tmp, name, src_dir_fd=ffd, dst_dir_fd=ffd)
    finally:
        os.close(sfd)


def pack_both(entries, guest):
    roots = {"termux": HOME, "guest": guest}
    say("Einstellungen:")
    settings = pack(entries, "settings", roots)
    say("Geheimnisse:")
    return settings, pack(entries, "secret", roots)


def backup(folder):
    lock = take_lock()   # first: a restore must not change the files while they are read   # noqa: F841
    entries = read_lists()
    if AGENTS:
        with tempfile.TemporaryDirectory(dir=stage_dir(), prefix=".stage-") as stage:
            collect_agents(entries, stage)
            # what comes from the shared guest goes into k.enc, also when a settings line names it: keys may be among it
            old_guest = [("secret", "guest", "root/" + glob.escape(rel)) for rel in OLD_GUEST]
            settings, secrets = pack_both(entries + old_guest, stage)
    else:
        settings, secrets = pack_both(entries, guest_root())
    pw = password(True)
    encrypted = openssl(["-salt"], secrets, pw)
    if not encrypted:
        die("Verschlüsseln fehlgeschlagen")
    data = {"a.tgz": settings, "k.enc": encrypted}
    digests = [hashlib.sha256(data[f]).hexdigest() for f in FILES]   # from the bytes made here, not read back
    sums = "".join("%s  %s\n" % (d, f) for d, f in zip(digests, FILES))
    salt = os.urandom(16)
    data["h"] = sums.encode()
    data["m"] = ("%s %s\n" % (salt.hex(), seal(pw, salt, digests))).encode()
    # A generation at a time. Everything below goes through descriptors (opened without following links), so another
    # writer in the shared folder cannot swap a folder for a link between two steps: the new generation is written
    # completely beside the live one; the current one is copied whole beside it and checked; that copy becomes previous/
    # BEFORE any live file is replaced (the older previous/ waits aside until the end); then the live files are replaced.
    try:
        os.makedirs(folder, exist_ok=True)
        ffd = os.open(folder, os.O_RDONLY | os.O_DIRECTORY)
    except OSError as e:
        die("kein Zugriff auf %s (%s); einmal termux-setup-storage" % (folder, e))
    newname = aside = altname = nfd = None
    swapped = False
    try:
        newname, nfd = new_dir(ffd, ".neu-")   # kept open: the files are moved out of it through this descriptor
        for name in ALL:
            put(nfd, name, data[name])
        is_complete = complete_fd(ffd, pw)
        if not is_complete and any(os.path.lexists(os.path.join(folder, f)) for f in FILES):
            # one this password cannot check (another password, the earlier script) is not lost: kept-<time>/
            keptname = time.strftime("kept-%Y%m%d-%H%M%S")
            os.mkdir(keptname, 0o700, dir_fd=ffd)   # new, never an existing folder or link
            kfd = os.open(keptname, os.O_RDONLY | os.O_DIRECTORY | os.O_NOFOLLOW, dir_fd=ffd)
            try:
                copy_nofollow(ffd, kfd, ALL)
            finally:
                os.close(kfd)
            say("  die bisherige Sicherung (mit diesem Passwort nicht prüfbar) liegt jetzt in %s" % os.path.join(folder, keptname))
        elif is_complete:
            if os.path.lexists(os.path.join(folder, "previous")) and not own_backup_dir(ffd, "previous"):
                die("%s enthält Fremdes (nicht von rootbridge backup); bitte selbst aufräumen"
                    % os.path.join(folder, "previous"))
            altname, afd = new_dir(ffd, ".alt-")
            try:
                copy_nofollow(ffd, afd, ALL)
                verified = complete_fd(afd, pw)   # the copy itself is checked: someone may have changed the files meanwhile
            finally:
                os.close(afd)
            if not verified:
                die("die bisherige Sicherung hat sich beim Kopieren verändert; nichts ersetzt, bitte nochmal")
            if os.path.lexists(os.path.join(folder, "previous")):
                aside = ".previous-old-%d" % os.getpid()
                os.rename("previous", aside, src_dir_fd=ffd, dst_dir_fd=ffd)
            os.rename(altname, "previous", src_dir_fd=ffd, dst_dir_fd=ffd)
            altname, swapped = None, True
        try:
            for name in ALL:
                os.replace(name, name, src_dir_fd=nfd, dst_dir_fd=ffd)
        except BaseException:   # also Ctrl-C
            # a half-published folder mixes two generations: the prior one (previous/) goes back as the live files, by
            # copies, so that previous/ stays whole until they are in place; then the older previous/ comes back too
            if swapped:
                try:
                    restore_live_from(ffd, "previous")
                    remove_backup_dir(ffd, "previous")
                    if aside is not None:
                        os.rename(aside, "previous", src_dir_fd=ffd, dst_dir_fd=ffd)
                except OSError:
                    die("Sicherung nicht vollständig veröffentlicht; die vorige ganze liegt in %s/previous%s"
                        % (folder, (", die ältere in %s/%s" % (folder, aside)) if aside else ""))
            raise
        if aside is not None:   # the new backup is in place: the older previous/ gives way
            remove_backup_dir(ffd, aside)
    except (OSError, FileExistsError) as e:
        die("Sicherung nicht geschrieben (%s); die vorige liegt in %s bzw. %s/previous" % (e, folder, folder))
    finally:
        if nfd is not None:
            os.close(nfd)
        for name in (newname, altname):
            if name:
                try:
                    remove_backup_dir(ffd, name)
                except OSError:
                    pass
        os.close(ffd)
    os.makedirs(PRIVATE, exist_ok=True)
    write_synced(TRUSTED, sums.encode())
    say("Gesichert in %s (a.tgz, k.enc, h, m; die vorige in previous/). Wiederherstellen:  rootbridge restore" % folder)
    return pw


def arc_name(side, parts):
    """The name in the archive: t/... or g/..., the real path below the Termux home or the guest root."""
    return ("g/" if side == "guest" else "t/") + "/".join(parts)


def listed(info, entries, kinds=("settings", "secret")):
    """True when a line of the lists (settings or secret) names this entry or a folder around it; a folder on the way to
    such a path counts too. What an exclude line names or contains never is: an older backup does not bring back what
    you have excluded since."""
    side, _, rest = info.name.partition("/")
    names = rest.split("/")
    # the active config is archived under CONFIG_ARC but lands at CONFIG: exclusions are judged at its destination
    config_rel = os.path.relpath(os.path.abspath(CONFIG), os.path.abspath(HOME))
    dest = config_rel.split("/") if side == "t" and rest == CONFIG_ARC else names
    own_rel = os.path.relpath(os.path.abspath(OWN_LIST), os.path.abspath(HOME))
    if side == "t" and rest in (own_rel, ".config/termux-rootbridge/backup.list"):
        return False   # the own list comes back only through the merge (merged_own_list), never as a file of the archive
    sides = {"termux": "t", "guest": "g"}
    for kind, where, pattern in entries:
        if kind == "exclude" and sides[where] == side:
            parts = (config_rel if pattern == CONFIG_TOKEN else pattern).split("/")
            if len(dest) >= len(parts) and all(fnmatch.fnmatchcase(a, b) for a, b in zip(dest, parts)):
                return False
    for kind, where, pattern in entries:
        if kind not in kinds or sides[where] != side:
            continue
        parts = (CONFIG_ARC if pattern == CONFIG_TOKEN else pattern).split("/")
        n = min(len(parts), len(names))
        if all(fnmatch.fnmatchcase(a, b) for a, b in zip(names[:n], parts[:n])) and (
                len(names) >= len(parts) or info.isdir()):
            return True
    return False


def extract(data, entries, tmp, kinds=("settings", "secret")):
    """Unpacks the entries the lists name with the data filter into tmp; returns the names of the files unpacked. What
    the lists do not name stays in the archive (also in a backup of the earlier script: only what you list comes back)."""
    try:
        with tarfile.open(fileobj=io.BytesIO(data), mode="r:gz") as tar:
            infos = tar.getmembers()
            # only under t/ or g/, and no "..", "." or empty part: the lists are matched against exactly this path
            bad = [i.name for i in infos if i.name.split("/", 1)[0] not in ("t", "g")
                   or any(p in ("..", ".", "") for p in i.name.rstrip("/").split("/"))]
            if bad:
                die("unsichere oder unerwartete Einträge in der Sicherung, nichts wiederhergestellt: %s"
                    % ", ".join(bad[:5]))
            # only files and folders: backup never stores a link, so a link in the archive is not ours
            for i in infos:
                if i.issym() or i.islnk():
                    say("  Link übersprungen: %s" % i.name)
            chosen = [i for i in infos if "/" in i.name and (i.isfile() or i.isdir()) and listed(i, entries, kinds)]
            for name in sorted({i.name.split("/")[1] if i.name.startswith("t/") else "/".join(i.name.split("/")[1:3])
                                for i in infos if "/" in i.name and i not in chosen and not i.isdir()}):
                say("  nicht in der Liste, bleibt in der Sicherung: %s" % name)
            tar.extractall(tmp, members=chosen, filter="data")
    except tarfile.FilterError as e:   # an absolute path, "..", a link out, a device: nothing is copied
        die("unsicherer Eintrag in der Sicherung, nichts wiederhergestellt: %s" % e)
    except (tarfile.TarError, OSError, EOFError) as e:
        die("die Sicherung ist unlesbar (%s)" % e)
    return [i.name for i in chosen if not i.isdir()]


def summary(names, roots, places, from_old):
    """What goes where: each file, a deeper one by its folder at the third level (g/root/.claude/projects), once for each destination,
    numbered by places ({(side, short): destinations}, which it extends: what can be left out by its number)."""
    new = {}
    for name in names:
        side, _, rest = name.partition("/")
        parts = rest.split("/")
        short = "/".join(parts[:3]) if len(parts) > 3 else rest
        if not rest:
            continue
        root = roots["termux" if side == "t" else "guest"] or "(Gast fehlt)"
        if AGENTS and side == "g" and not goes_to_old_guest(rest, from_old):
            root = "(Agenten)"
        place = os.path.join(root, short)
        if place not in places.setdefault((side, short), []):
            places[side, short].append(place)
            new.setdefault((side, short), []).append(place)
    numbers = {key: n for n, key in enumerate(places, 1)}
    return ["  %2d  %s -> %s" % (numbers[key], key[1], " und ".join(where)) for key, where in new.items()]


# the device configuration: the files of the device and, in the Termux config, the keys that belong to the device
DEVICE_ITEMS = (("t", ".config/termux-rootbridge/device.conf"), ("t", ".termux/termux.properties"))
DEVICE_KEYS = ("DEVICE", "SIDEKEY", "HOMEKEY", "HEADSET", "PHANTOM_KILLER", "REMOTE_NAME", "SEPARATION")


def choose(items, yes, no_device):
    """What of items stays out of the restore: (the items left out, True when the device configuration stays out)."""
    without_device = no_device
    if not yes and not no_device and any(i in DEVICE_ITEMS or i == ("t", CONFIG_ARC) for i in items):
        try:
            answer = input("Gerätekonfiguration der Sicherung übernehmen (Tasten, Gerätedatei, Termux-Tastenleiste, "
                           "Name in Remote Control)? Für ein anderes Gerät: n [J/n] ").strip().lower()
        except EOFError:
            answer = ""
        without_device = answer in ("n", "nein", "no")
    left_out = [i for i in items if without_device and i in DEVICE_ITEMS]
    if not yes:
        try:
            answer = input("Einzelne Punkte weglassen? Ihre Nummern, durch Leerzeichen getrennt (Enter: keinen) ")
        except EOFError:
            answer = ""
        for word in answer.replace(",", " ").split():
            if not word.isdigit() or not 1 <= int(word) <= len(items):
                die("keine Nummer aus der Liste: %s; nichts wiederhergestellt" % word)
            if items[int(word) - 1] not in left_out:
                left_out.append(items[int(word) - 1])
    for side, short in left_out:
        say("  bleibt in der Sicherung: %s" % short)
    if without_device:
        say("  Gerätekonfiguration bleibt in der Sicherung; die Konfig behält %s dieses Geräts" % ", ".join(DEVICE_KEYS))
    return left_out, without_device


def keep_remote_name(path):
    """In the staged guest config: the Remote Control name in CLAUDE_ARGS becomes the one of this device (REMOTE_NAME of
    the Termux config, else the installer's default android), as the device configuration of the backup stays out."""
    line = config_value("REMOTE_NAME") or ""
    name = line.partition("=")[2].strip().strip("\"'")
    if not re.fullmatch(r"[A-Za-z0-9][A-Za-z0-9._-]{0,63}", name):
        name = "android"
    with open(path, encoding="utf-8") as fh:
        lines = fh.read().splitlines()
    new = [re.sub(r"(--remote-control[ =])[A-Za-z0-9._-]+", lambda m: m.group(1) + name, l)
           if l.startswith("CLAUDE_ARGS=") else l for l in lines]
    if new != lines:
        with open(path, "w", encoding="utf-8") as fh:
            fh.write("\n".join(new) + "\n")


UU_DIR = "usr/lib/cargo/bin/coreutils"   # uutils in the guest (Ubuntu 26.04)
UU_HOLD = "APT_HOLD=rust-coreutils gnu-coreutils coreutils-from-uutils coreutils"   # the default an earlier installer wrote


def drop_uutils_hold(path):
    """In the staged guest config of a guest without uutils (Debian): the default hold of the uutils packages goes (a backup
    of Ubuntu would hold Debian's coreutils back from its security updates); a list of your own stays."""
    with open(path, encoding="utf-8") as fh:
        lines = fh.read().splitlines()
    if UU_HOLD in lines:
        with open(path, "w", encoding="utf-8") as fh:
            fh.write("\n".join(l for l in lines if l != UU_HOLD) + "\n")


def leave_out(trees, left_out):
    """Remove what stays out from the unpacked trees, before anything is copied."""
    for tree in trees:
        for side, short in left_out:
            path = os.path.join(tree, side, short)
            if os.path.isdir(path) and not os.path.islink(path):
                shutil.rmtree(path)
            elif os.path.lexists(path):
                os.unlink(path)


def confirm(question, yes, word="j"):
    if yes:
        return True
    try:
        answer = input("%s [%s/N] " % (question, word)).strip().lower()
    except EOFError:
        return False
    return answer in (("j", "ja", "y", "yes") if word == "j" else (word,))


def plan_copy(src, root):
    """The files of the tree src as (root, folder parts, name, source path); every target folder is opened through
    descriptors with O_NOFOLLOW from root down (a link on the way, also one a running guest swaps in, fails), and a
    folder where the backup has a file is refused. Nothing is written."""
    ops = []
    for dirpath, _dirnames, filenames in os.walk(src):
        rel = os.path.relpath(dirpath, src)
        parts = [] if rel == "." else rel.split(os.sep)
        try:
            dfd = open_dir(root, parts)
        except FileNotFoundError:
            dfd = None   # made when copying
        except OSError as e:
            die("%s: kein Ordner oder ein Link auf dem Weg (%s); nichts wiederhergestellt"
                % (os.path.join(root, rel), e.strerror))
        try:
            for name in filenames:
                if dfd is not None:
                    try:
                        if os.path.stat.S_ISDIR(os.stat(name, dir_fd=dfd, follow_symlinks=False).st_mode):
                            die("%s ist ein Ordner, in der Sicherung eine Datei; nichts wiederhergestellt"
                                % os.path.join(root, rel, name))
                    except FileNotFoundError:
                        pass
                ops.append((root, parts, name, os.path.join(dirpath, name)))
        finally:
            if dfd is not None:
                os.close(dfd)
    return ops


def relocate_config(tree, home):
    """The config is archived under its stable name; put it where this installation's config lives (ROOTBRIDGE_CONFIG).
    A config path outside the Termux home cannot be a target of restore: then the file is left out."""
    src = os.path.join(tree, "t", CONFIG_ARC)
    if not os.path.isfile(src):
        return
    top = os.path.abspath(home)
    wanted = os.path.abspath(CONFIG)   # as configured, not resolved: a link there is refused, never followed
    if os.path.islink(wanted):
        die("%s ist ein Link; die Konfig wird nicht durch einen Link hindurch wiederhergestellt" % wanted)
    if wanted == os.path.join(top, CONFIG_ARC):
        return
    if wanted.startswith(top + os.sep):
        dst = os.path.join(tree, "t", os.path.relpath(wanted, top))
        os.makedirs(os.path.dirname(dst), exist_ok=True)
        os.replace(src, dst)
    else:
        os.unlink(src)
        say("  übersprungen (die Konfig liegt außerhalb des Termux-Homes): %s" % CONFIG)


def apply_ops(ops, then=None):
    """All or nothing: first every file is written beside its target (a full disk stops here, nothing replaced), then
    each original is renamed aside and the new file renamed into place; a failure or an interrupt (Ctrl-C) on the way
    puts the originals back, and what could not be put back is named. then() belongs to it: it runs when all files are in place,
    and its failure takes them back too."""
    neu, alt = SUFFIX + "-neu", SUFFIX + "-alt"   # unique per run: two runs never share a staging name
    staged, done, problems = [], [], []

    def in_folder(op, fn):
        root, parts, name, _source = op
        dfd = open_dir(root, parts)
        try:
            return fn(dfd, name)
        finally:
            os.close(dfd)

    try:
        for op in ops:
            root, parts, name, source = op
            dfd = open_dir(root, parts, create=True)
            try:
                mode = os.stat(source).st_mode & 0o777
                staged.append(op)   # before it exists: the clean-up below tolerates a missing file
                out = os.open(name + neu, os.O_WRONLY | os.O_CREAT | os.O_EXCL | os.O_NOFOLLOW, mode, dir_fd=dfd)
                with os.fdopen(out, "wb") as fh, open(source, "rb") as inp:
                    shutil.copyfileobj(inp, fh)
                    fh.flush()
                    os.fsync(fh.fileno())
            finally:
                os.close(dfd)
        for op in ops:
            def swap(dfd, name):
                try:
                    was_link = os.path.stat.S_ISLNK(os.stat(name, dir_fd=dfd, follow_symlinks=False).st_mode)
                    had = True
                except FileNotFoundError:
                    had = False
                if had:
                    # the original stays in place until the new file replaces it in one step (rename): a hard link
                    # keeps its content under NAME-alt for the rollback; a kill in between leaves the live file whole
                    try:
                        os.unlink(name + alt, dir_fd=dfd)
                    except FileNotFoundError:
                        pass
                    try:
                        os.link(name, name + alt, src_dir_fd=dfd, dst_dir_fd=dfd, follow_symlinks=False)
                    except (OSError, AttributeError, NotImplementedError):   # no hard links here (Python on Android has no os.link): a copy
                        if was_link:   # a link (proot's for a hard link) is kept as the same link, never opened
                            os.symlink(os.readlink(name, dir_fd=dfd), name + alt, dir_fd=dfd)
                            done.append((op, had))
                            os.replace(name + neu, name, src_dir_fd=dfd, dst_dir_fd=dfd)
                            return
                        with open(os.open(name, os.O_RDONLY | os.O_NOFOLLOW, dir_fd=dfd), "rb") as inp:
                            orig_mode = os.fstat(inp.fileno()).st_mode & 0o7777   # a rollback must not strip x bits
                            with os.fdopen(os.open(name + alt, os.O_WRONLY | os.O_CREAT | os.O_EXCL | os.O_NOFOLLOW,
                                                   0o600, dir_fd=dfd), "wb") as out:
                                shutil.copyfileobj(inp, out)
                                out.flush()
                                os.fchmod(out.fileno(), orig_mode)
                done.append((op, had))
                os.replace(name + neu, name, src_dir_fd=dfd, dst_dir_fd=dfd)
            in_folder(op, swap)
        if then:
            then()
    except BaseException as e:   # also KeyboardInterrupt
        def undo(dfd, name, had):
            if had:
                try:
                    os.replace(name + alt, name, src_dir_fd=dfd, dst_dir_fd=dfd)
                except FileNotFoundError:
                    pass   # the original was never moved aside
            else:
                try:
                    os.unlink(name, dir_fd=dfd)
                except FileNotFoundError:
                    pass
        for op, had in reversed(done):
            try:
                in_folder(op, lambda dfd, name, had=had: undo(dfd, name, had))
            except OSError as err:
                problems.append("%s: %s" % (os.path.join(op[0], *op[1], op[2]), err.strerror))
        for op in staged:
            try:
                in_folder(op, lambda dfd, name: os.unlink(name + neu, dir_fd=dfd))
            except FileNotFoundError:
                pass
            except OSError as err:
                problems.append("%s: %s" % (os.path.join(op[0], *op[1], op[2] + neu), err.strerror))
        if problems:
            print("rootbridge: NICHT zurückgesetzt (bitte prüfen; die alte Datei heißt NAME%s):" % alt, file=sys.stderr)
            for line in problems:
                print("  " + line, file=sys.stderr)
        if isinstance(e, (SystemExit, KeyboardInterrupt)):
            raise
        die("Wiederherstellen unterbrochen (%s); %s" % (e, "Teile blieben, siehe oben" if problems
                                                         else "alles ist wieder wie vorher"))
    for op, had in done:
        if had:
            try:
                in_folder(op, lambda dfd, name: os.unlink(name + alt, dir_fd=dfd))
            except OSError:
                pass


def copy_all(trees, roots, distro=None, keep_keys=()):
    apply_ops(copy_ops(trees, roots, distro, keep_keys))


def copy_ops(trees, roots, distro, keep_keys):
    """t/ of each unpacked tree into the Termux home, g/ into the guest (when there is one): every target is checked
    first, then all files are replaced together. keep_keys: lines of the config that stay as this installation has them."""
    ops = []
    for tmp in trees:
        relocate_config(tmp, roots["termux"])
        staged = os.path.join(tmp, "t", os.path.relpath(os.path.abspath(CONFIG), os.path.abspath(roots["termux"])))
        if os.path.isfile(staged) and not os.path.islink(staged):   # only when the config is part of this restore
            pin_line(staged, "DISTRO", distro)
            for key in ("PHONE_ROOT", "SU_ARGS"):   # the root of this phone, not the one of the backup
                pin_line(staged, key, config_value(key))
            if config_value("SEPARATION"):   # chosen here (separation off): the next installer run must not set it up again
                pin_line(staged, "SEPARATION", config_value("SEPARATION"))
            for key in keep_keys:
                pin_line(staged, key, config_value(key))
        guest_conf = os.path.join(tmp, "g", "etc", "termux-rootbridge.conf")
        if roots["guest"] and os.path.isfile(guest_conf) and not os.path.islink(guest_conf):
            # the bridge folder is where THIS Termux keeps it: the guest finds the daemon there (none yet: the guest
            # installer writes it)
            pin_line(guest_conf, "BRIDGE_DIR",
                     config_value("BRIDGE_DIR", os.path.join(roots["guest"], "etc", "termux-rootbridge.conf")))
            if "WORKDIR" in keep_keys:   # separated agents: as in the config of Termux
                for key in ("WORKDIR", "REVIEWERS"):
                    line = config_value(key, os.path.join(roots["guest"], "etc", "termux-rootbridge.conf"))
                    if key == "REVIEWERS" and line != config_value(key, guest_conf):
                        say("  Wer Claudes Commits prüft (REVIEWERS), bleibt wie auf diesem Gerät")
                    pin_line(guest_conf, key, line)
            if "REMOTE_NAME" in keep_keys:   # without the device configuration: the name Claude uses is this device's
                keep_remote_name(guest_conf)
            if not os.path.isdir(os.path.join(roots["guest"], UU_DIR)):
                drop_uutils_hold(guest_conf)
        for side, key in (("t", "termux"), ("g", "guest")):
            src = os.path.join(tmp, side)
            if os.path.isdir(src) and roots[key]:
                ops += plan_copy(src, roots[key])
    return ops


def restore_separated(trees, roots, distro, keep, stage, no_user, from_old):
    """copy_all with separated agents: the guest part goes into a staged guest first, from there to the agents and the shared guest
    (from_old: old_guest_of)."""
    old = roots["guest"]
    for agent in AGENTS:   # before anything is written
        if AGENT_DONE.encode() not in ask_agent(agent, "check"):
            agent_failed(agent, "zurückspielen; nichts geändert")
    with tempfile.TemporaryDirectory(dir=stage, prefix=".stage-") as guest, \
            tempfile.TemporaryDirectory(dir=stage, prefix=".stage-") as homes:
        conf = "etc/termux-rootbridge.conf"
        for rel in ("etc", UU_DIR):   # what copy_all looks up in the guest
            if old and os.path.isdir(os.path.join(old, rel)):
                os.makedirs(os.path.join(guest, rel))
        if old and os.path.isfile(os.path.join(old, conf)):
            shutil.copy2(os.path.join(old, conf), os.path.join(guest, conf))
        ops = copy_ops(trees, {"termux": roots["termux"], "guest": guest}, distro, keep)
        apply_ops([op for op in ops if op[0] == guest])
        live = [op for op in ops if op[0] != guest]
        home = os.path.join(homes, "root")
        if os.path.isdir(os.path.join(guest, "root")):
            os.rename(os.path.join(guest, "root"), home)
        kept = os.path.join("root/.rootbridge-vor-wiederherstellung", "%s-%d" % (time.strftime("%Y%m%d-%H%M%S"), os.getpid()))   # as in the homes
        for rel in [os.path.relpath(os.path.join(d, n), home) for d, _dirs, files in os.walk(home) for n in files]:
            if not goes_to_old_guest("root/" + rel, from_old):
                continue
            if not old:
                say("  kein gemeinsamer Gast, bleibt in der Sicherung: root/%s" % rel)
            os.makedirs(os.path.dirname(os.path.join(guest, "root", rel)), exist_ok=True)
            os.rename(os.path.join(home, rel), os.path.join(guest, "root", rel))
            replaced = file_behind(old, "root/" + rel) if old else None
            if replaced:
                os.makedirs(os.path.dirname(os.path.join(guest, kept, "root", rel)), exist_ok=True)
                shutil.copy2(replaced, os.path.join(guest, kept, "root", rel), follow_symlinks=False)
        if os.path.isdir(os.path.join(guest, kept)):
            say("  im gemeinsamen Gast ersetzt; was dort vorher war, liegt in %s" % os.path.join(old, kept))
        voice = os.path.join(homes, VOICE_FILE)
        if os.path.isfile(voice):   # also into the shared guest: rootbridge update guest brings it from there to all agents
            os.makedirs(os.path.dirname(os.path.join(guest, VOICE_FILE)), exist_ok=True)
            shutil.copy2(voice, os.path.join(guest, VOICE_FILE))
        # Termux, the shared guest and the agents: all of it or nothing
        apply_ops(live + (plan_copy(guest, old) if old else []), lambda: give_agents(home, no_user))
    say("Für die Agenten übernehmen, was in den Gast zurückkam (Konfiguration, deine Stimme):  rootbridge update guest")
    say("Der Codex, der Claudes Commits prüft, hat eine eigene Anmeldung und braucht sie neu, wenn sie fehlt:  rootbridge codex-login")


def read_backup(folder):
    """The files of the backup, each read once; restore checks and uses exactly these bytes."""
    data = {}
    for name in ALL:
        try:
            with open(os.path.join(folder, name), "rb") as fh:
                data[name] = fh.read()
        except FileNotFoundError:
            if name != "m":   # a backup of the earlier script has no seal
                die("in %s fehlt %s" % (folder, name))
            data[name] = None
        except OSError as e:
            die("%s in %s nicht lesbar (%s); nichts wiederhergestellt" % (name, folder, e.strerror))
    return data


def restore(folder, yes, legacy=False, no_device=False):
    lock = take_lock()   # noqa: F841 (held until the end)
    data = read_backup(folder)
    expected = {}
    for line in data["h"].decode("utf-8", "replace").splitlines():
        parts = line.split()
        if len(parts) == 2:
            expected[parts[1]] = parts[0]
    digests = [hashlib.sha256(data[f]).hexdigest() for f in FILES]
    for digest, name in zip(digests, FILES):
        if expected.get(name) != digest:
            die("die Prüfsumme von %s stimmt nicht: die Sicherung ist beschädigt oder unvollständig (eine vorige liegt "
                "vielleicht in %s/previous)" % (name, folder))
    say("Prüfsummen: stimmen, die Sicherung ist vollständig.")
    try:
        with open(TRUSTED, encoding="utf-8") as fh:
            if fh.read() == "".join("%s  %s\n" % (d, f) for d, f in zip(digests, FILES)):
                say("Das ist deine letzte Sicherung von hier.")
    except OSError:
        pass
    # the seal: only who knows the password can have made this backup
    pw = password(False)
    if data["m"] is not None:
        # a seal is there, so it must be right: an empty, damaged or removed one is never the way to the legacy path
        try:
            salt_hex, mac = data["m"].decode().split()
            salt = bytes.fromhex(salt_hex)
        except ValueError:
            die("das Siegel (m) der Sicherung ist leer oder unlesbar; nichts wiederhergestellt")
        if not hmac.compare_digest(seal(pw, salt, digests), mac):
            die("Passwort falsch, oder die Sicherung wurde verändert; nichts wiederhergestellt")
        say("Siegel: stimmt, die Sicherung ist mit deinem Passwort gemacht.")
    elif not legacy:
        die("diese Sicherung hat kein Siegel: entweder ist es eine ältere (vom Skript backup), oder jemand hat es "
            "entfernt. Eine ältere stellt  rootbridge restore --legacy  wieder her; besser aber erst mit  rootbridge "
            "backup  neu sichern")
    else:
        say("ACHTUNG: Diese Sicherung hat kein Siegel (--legacy: gemacht vor rootbridge backup). Ob sie von dir ist, lässt "
            "sich nicht")
        say("prüfen; andere Apps können im Telefonspeicher schreiben. Nur wiederherstellen, wenn du sicher bist.")
        if not confirm("Trotzdem wiederherstellen? Dann \"ja\" tippen", False, "ja"):
            die("abgebrochen")
    secrets = openssl(["-d"], data["k.enc"], pw)
    if secrets is None:
        die("Passwort falsch, oder k.enc ist beschädigt; nichts wiederhergestellt")
    roots = {"termux": HOME, "guest": guest_root()}
    entries = read_lists()
    # the own list of the backup first: on a new installation yours does not exist yet, and the backup must come back
    # whole, with what only your list names (keys, signing key, ...). It is from the sealed backup: only you made it.
    src_home = home_rel_of(secrets) or "root"   # the home of the guest the backup came from (older backups: /root)
    if src_home != GUEST_HOME_REL:
        die("die Sicherung stammt von einem Gast mit dem Home /%s, dieser hat /%s; Dateien liegen dort unter anderem Pfad. "
            "Nichts wiederhergestellt (ROOTBRIDGE_GUEST_HOME=/%s setzen, um sie wiederherzustellen)"
            % (src_home, GUEST_HOME_REL, src_home))
    saved = own_list_of(secrets)
    if saved:
        entries += parse_list(saved, "die Liste in der Sicherung")
        entries += shell_file_excluded(entries)
        say("Die eigene Liste der Sicherung gilt für diese Wiederherstellung (%d Zeilen)." % len(parse_list(saved, "")))
    # decrypted files are staged only in a private folder of the Termux home, whatever ROOTBRIDGE_CONFIG says (never in
    # TMPDIR or beside the config, which can lie on shared storage)
    stage = stage_dir()
    distro = config_value("DISTRO")
    from_old = old_guest_of(secrets)
    with tempfile.TemporaryDirectory(dir=stage, prefix=".stage-") as plain, \
            tempfile.TemporaryDirectory(dir=stage, prefix=".stage-") as secret:
        places = {}   # what comes back, numbered: (side, short), and where it goes
        if data["m"] is None:
            # a backup without a seal: its a.tgz (plain text, no password in it) proves nothing, so nothing from it
            # comes back (SSH keys, hooks); k.enc was opened with your password and counts
            say("Einstellungen (a.tgz): bei einer Sicherung ohne Siegel nicht zurückgespielt; nach der Wiederherstellung")
            say("  mit  rootbridge backup  neu sichern und dann ein Mal  rootbridge restore  für die Einstellungen.")
        else:
            say("Einstellungen, die zurückkommen:")
            # a.tgz comes from our own backup (sealed) and holds settings only: a secret line cannot reach it
            for line in summary(extract(data["a.tgz"], entries, plain, ("settings",)), roots, places, from_old):
                say(line)
        say("Geheimnisse, die zurückkommen%s:" % ("" if roots["guest"] else " (die des Gasts erst, wenn er da ist)"))
        restored_secrets = extract(secrets, entries, secret)
        for line in summary(restored_secrets, roots, places, from_old):
            say(line)
        left_out, without_device = choose(list(places), yes, no_device)
        leave_out((plain, secret), left_out)
        if not confirm("Wiederherstellen?", yes):
            die("abgebrochen")
        protected = merge_protect_list(plain)
        merged = merged_own_list(saved) if saved else None
        if merged is not None:
            # installed in the same transaction as the files: all of it or none (a restored login must be named as secret
            # for the next backup, and a failed restore must leave the old rules as they were)
            staged_list = os.path.join(plain, "t", os.path.relpath(OWN_LIST, HOME))
            os.makedirs(os.path.dirname(staged_list), exist_ok=True)
            with open(staged_list, "w", encoding="utf-8") as fh:
                fh.write(merged)
            say("Die eigene Liste wird mitgespeichert: %s" % OWN_LIST)
        # all or nothing; without a guest only the Termux part
        keep = DEVICE_KEYS if without_device else ()
        if AGENTS:
            # the agents run separated here, whatever the backup says, the separation knows only its own work folder, and Claude's home has
            # the programs of the reviewers that were chosen here when it was filled
            keep = sorted({*keep, "SEPARATION", "WORKDIR", "REVIEWERS"})
            restore_separated((plain, secret), roots, distro, keep, stage, git_left_out(entries, left_out), from_old)
        else:
            if roots["guest"]:
                seed_git((plain, secret), roots["guest"], entries, left_out)
            copy_all((plain, secret), roots, distro, keep)

    if not roots["guest"]:
        say("Der Termux-Teil ist wiederhergestellt. Der Gast fehlt noch: erst bash install.sh, dann nochmal "
            "rootbridge restore")
        return
    if protected and AGENTS:
        say("Die Liste deiner geschützten Dateien hat neue Einträge. Schützen:  rootbridge protect on")
    say("Wiederhergestellt.")
    return pw


def big_files(folder, pw):
    """The conversations and work folders of the backup in folder: rootbridge_stream.py."""
    sys.dont_write_bytecode = True
    sys.path.insert(0, HERE)
    import rootbridge_stream
    rules = {"home": GUEST_HOME_REL, "exclude": [p for kind, side, p in read_lists() if kind == "exclude" and side == "guest"]}

    def ask(prompt):
        try:
            return "" if os.environ.get("BKPW") else ask_password(prompt)
        except EOFError:
            return ""
    return rootbridge_stream.Store(folder, pw, [os.environ.get("RB_SELF", "rootbridge"), "guest-run"], AGENTS, rules, OPENSSL, say, ask)


def restore_big(folder, pw, kinds, wanted, yes):
    """The kinds that are in the folder; asks for each. wanted: they were asked for by name, so none at all is an error."""
    store = big_files(folder, pw)
    if not store.there(kinds):
        text = "nicht in dieser Sicherung: Gespräche und Arbeitsordner (rootbridge backup --chats --work)"
        if wanted:
            die(text)
        say(text)
        return True
    if not guest_root():
        die("der Gast fehlt noch: erst bash install.sh, dann  rootbridge restore --chats --work")

    def ask(question, default):
        try:
            answer = "" if yes else input("%s [%s] " % (question, "J/n" if default else "j/N")).strip().lower()
        except EOFError:
            return False
        accepted = default if not answer else answer in ("j", "ja", "y", "yes")
        if accepted and os.environ.get("RB_SESSIONS"):
            die("es laufen noch Sitzungen im Gast, deshalb kommen Gespräche und Arbeitsordner nicht zurück: rootbridge stop, alle Fenster "
                "schließen, dann  rootbridge restore --chats --work")
        return accepted
    return store.load(kinds, wanted, ask)


def main(argv):
    yes, legacy, no_device = "--yes" in argv, "--legacy" in argv, "--no-device" in argv
    kinds = [kind for kind in ("chats", "work") if "--" + kind in argv]
    argv = [a for a in argv if a not in ("--yes", "--legacy", "--no-device", "--chats", "--work")]
    if not argv or argv[0] not in ("backup", "restore") or len(argv) > 2 or any(a.startswith("-") for a in argv):
        die("rootbridge backup [ORDNER] [--chats] [--work] | rootbridge restore [ORDNER] [--chats] [--work] [--legacy] [--yes] [--no-device]")
    folder = argv[1] if len(argv) == 2 else DEFAULT_DIR
    for s in (signal.SIGHUP, signal.SIGTERM):   # a closed window ends it like Ctrl-C: the staged files do not stay
        signal.signal(s, lambda *_: sys.exit(1))
    if argv[0] == "backup":
        pw = backup(folder)
        if not kinds:
            say("Ohne Gespräche und Arbeitsordner; mit ihnen:  rootbridge backup --chats --work")
            return 0
        lock = take_lock()   # noqa: F841
        try:
            big_files(folder, pw).save(kinds)
        except Exception as e:   # the rest of the backup is there
            die(str(e))
        except KeyboardInterrupt:
            die("abgebrochen. Was oben zuletzt steht, ist nicht gesichert (eine frühere Datei davon ist unverändert), das davor schon")
        say("Gesichert: auch %s." % " und ".join({"chats": "die Gespräche", "work": "die Arbeitsordner"}[kind] for kind in kinds))
        return 0
    pw = password(False) if kinds else restore(folder, yes, legacy, no_device)
    if pw is None or os.environ.get("RB_BIG") == "later":
        return 0
    lock = take_lock()   # noqa: F841
    return 0 if restore_big(folder, pw, kinds or ["chats", "work"], bool(kinds), yes) else 1


if __name__ == "__main__":
    try:
        sys.exit(main(sys.argv[1:]))
    except KeyboardInterrupt:
        die("abgebrochen")
