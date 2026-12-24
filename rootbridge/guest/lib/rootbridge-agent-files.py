#!/usr/bin/env python3
"""rootbridge-agent-files - the files of one agent for `rootbridge backup` and `rootbridge restore` when the agents are separated.

Runs in the guest under the user number of the agent (rootbridge agent-run <agent> python3 -I this-file <action>), so it can read and
write only what that agent can: root never touches a path that an agent could have turned into a link.

  save   stdin: lines "take PATTERN" and "exclude PATTERN" (relative to /, * ? [] as in backup.list); stdout: a tar of those files
  load   stdin: a tar; its files are put in place; what they replace is kept in ~/.rootbridge-vor-wiederherstellung/<time>/; prints
         DONE and that <time>
  undo   <time>: takes that load back (the files of another agent did not get there: all or nothing)
  check  nothing but DONE: this program is there

A tar for Codex or OpenCode also has GIT_USER: the section [user] with the name and the e-mail of Claude's settings of git (maybe
without both) and the section [credential] for the login; empty when the settings of git of this agent are left as they are. With it the login of GitHub is one that Claude shares,
and fit_login makes it fit this home.

The last member of a tar is DONE: without it the stream was cut off and does not count.
"""
import fnmatch
import io
import json
import os
import re
import shutil
import sys
import tarfile
import tempfile
import time

ROOT = os.environ.get("RB_FILES_ROOT", "/")   # the tests
HOME = os.path.join(ROOT, "root")
KEPT = os.path.join(HOME, ".rootbridge-vor-wiederherstellung")
LIST = ".rootbridge-liste"   # in the folder of a load: what it put in place
DONE = ".rootbridge-fertig"
GIT_USER = ".rootbridge-git-user"
PATH_LINE = 'export PATH="$HOME/.local/bin:$HOME/.opencode/bin:$PATH"\n'   # as rootbridge-agent-start.sh writes it


def matches(rel, patterns):
    """True when one of the patterns names rel or a folder around it."""
    parts = rel.split("/")
    return any(len(parts) >= len(p) and all(map(fnmatch.fnmatchcase, parts, p)) for p in patterns)


def linked(rel):
    """True when a folder on the way to rel is a link: nothing is read or written through one."""
    parts = rel.split("/")
    return any(os.path.islink(os.path.join(ROOT, *parts[:n])) for n in range(1, len(parts)))


def names_in(path):
    """The names in a folder; none when it went away meanwhile (a backup is allowed while sessions run)."""
    try:
        return sorted(os.listdir(path))
    except (FileNotFoundError, NotADirectoryError):
        return []


def expand(pattern):
    paths = [""]
    for part in pattern:
        if any(c in part for c in "*?["):
            paths = [os.path.join(p, n) for p in paths for n in names_in(os.path.join(ROOT, p)) if fnmatch.fnmatchcase(n, part)]
        else:
            paths = [os.path.join(p, part) for p in paths]
    return [p for p in paths if os.path.lexists(os.path.join(ROOT, p)) and not linked(p)]


def save(lines, out):
    take, exclude = [], []
    for line in lines:
        kind, _, pattern = line.rstrip("\n").partition(" ")
        {"take": take, "exclude": exclude}[kind].append(pattern.split("/"))
    seen = set()
    with tarfile.open(fileobj=out, mode="w|") as tar:
        def add(rel):
            # .rootbridge-*: what a restore replaced or left behind, old keys and logins among it; the backup leaves it out as well
            if rel in seen or ".rootbridge-" in rel or matches(rel, exclude):
                return
            seen.add(rel)
            path = os.path.join(ROOT, rel)
            if os.path.islink(path):
                # proot's stand-in for a hard link is the file it names; any other link is left out, as in the backup without separation
                real = os.path.realpath(path)
                if not (real.startswith(os.path.join(ROOT, ".l2s") + "/") and os.path.isfile(real)):
                    print("  Link übersprungen: %s" % rel, file=sys.stderr)
                    return
                path = real
            if os.path.isdir(path):
                for name in names_in(path):
                    add(rel + "/" + name)
            elif os.path.isfile(path):
                try:
                    fh = open(path, "rb")
                except FileNotFoundError:   # gone meanwhile
                    return
                with fh:
                    data = fh.read()   # whole: a file that grows meanwhile must not break the stream
                    info = tarfile.TarInfo(rel)
                    info.size, info.mode, info.mtime = len(data), os.fstat(fh.fileno()).st_mode & 0o777, int(os.fstat(fh.fileno()).st_mtime)
                tar.addfile(info, io.BytesIO(data))
        for pattern in take:
            for rel in expand(pattern):
                add(rel)
        tar.addfile(tarfile.TarInfo(DONE))


def put_back(done):
    """done: (target, the kept original or None for a file that was not there). Only renames, so that it works on a full disk too.
    One that fails does not keep the others; returns True when all are back."""
    whole = True
    for target, old in reversed(done):
        try:
            if os.path.lexists(target + ".rootbridge-neu"):
                os.unlink(target + ".rootbridge-neu")
            if old:
                os.replace(old, target)
            elif os.path.lexists(target):
                os.unlink(target)
        except OSError as e:
            print("  NICHT zurückgesetzt: %s (%s)%s" % (target, e.strerror, "; das Alte liegt in %s" % old if old else ""), file=sys.stderr)
            whole = False
    return whole


def undo(stamp):
    kept = os.path.join(KEPT, stamp)
    if not re.fullmatch(r"[0-9-]+", stamp) or linked(os.path.relpath(os.path.join(kept, LIST), ROOT)):
        raise OSError("unerwarteter Ordner: %s" % stamp)
    with open(os.path.join(kept, LIST), encoding="utf-8") as fh:
        if not put_back([tuple(entry) for entry in json.load(fh)]):
            raise OSError("nicht alles ließ sich zurücksetzen")
    shutil.rmtree(kept)
    print(DONE)


def has_key(folder):
    """True when a private SSH key lies below folder."""
    for d, _dirs, files in os.walk(folder):
        for path in (os.path.join(d, n) for n in files):
            if os.path.isfile(path):
                with open(path, "rb") as fh:
                    if b"PRIVATE KEY" in fh.read():
                        return True
    return False


def coming(stage, rel):
    """The content of rel as it is after the load: the one that comes, else the one that is there."""
    for top in (stage, ROOT):
        if os.path.isfile(os.path.join(top, rel)):
            with open(os.path.join(top, rel), "rb") as fh:
                return fh.read()
    return b""


def fit_login(stage):
    """Before a load: who commits, for an agent that has no name of its own, and in a home without an SSH key gh and git over https."""
    with open(os.path.join(stage, GIT_USER), "rb") as fh:
        user, head, login = fh.read().rpartition(b"[credential]\n")
    os.unlink(os.path.join(stage, GIT_USER))
    keyless = not any(has_key(os.path.join(top, "root/.ssh")) for top in (stage, ROOT))
    # at the start of the file that git reads first: whatever the agent itself has set goes before it
    rel = "root/.config/git/config"
    if user and not linked(rel) and not os.path.islink(os.path.join(ROOT, rel)):
        text = coming(stage, rel)
        add = user if b"=" in user and user not in text else b""
        if keyless and not re.search(rb"(?i)\bhelper\s*=", text + b"\n" + coming(stage, "root/.gitconfig")):
            add += head + login
        if add:
            os.makedirs(os.path.dirname(os.path.join(stage, rel)), exist_ok=True)
            with open(os.path.join(stage, rel), "wb") as fh:
                fh.write(add + text)
    hosts = os.path.join(stage, "root/.config/gh/hosts.yml")
    if keyless and os.path.isfile(hosts):
        with open(hosts, "rb") as fh:
            text = fh.read()
            before = os.fstat(fh.fileno())
        with open(hosts, "wb") as fh:
            fh.write(re.sub(rb"(?m)^(\s*git_protocol:\s*)ssh[ \t\r]*$", rb"\1https", text))
        os.utime(hosts, ns=(before.st_atime_ns, before.st_mtime_ns))   # not newer than Claude's: separation off takes the newest one


def load(source):
    """All or nothing: a failure puts back what was replaced."""
    stage = tempfile.mkdtemp(prefix=".rootbridge-restore-", dir=HOME)
    stamp = "%s-%d" % (time.strftime("%Y%m%d-%H%M%S"), os.getpid())
    kept = os.path.join(KEPT, stamp)
    done = []
    try:
        with tarfile.open(fileobj=source, mode="r|") as tar:
            tar.extractall(stage, filter="data")
        if not os.path.exists(os.path.join(stage, DONE)):
            raise OSError("die Dateien kamen nicht vollständig an")
        os.unlink(os.path.join(stage, DONE))
        if os.path.exists(os.path.join(stage, GIT_USER)):
            fit_login(stage)
        bashrc = os.path.join(stage, "root/.bashrc")
        if os.path.isfile(bashrc):   # one of a guest without separation does not know where the programs of this home are
            with open(bashrc, encoding="utf-8", errors="surrogateescape") as fh:
                text = fh.read()
            if PATH_LINE not in text:
                with open(bashrc, "a", encoding="utf-8", errors="surrogateescape") as fh:
                    fh.write(("" if text.endswith("\n") or not text else "\n") + PATH_LINE)
        names = [os.path.relpath(os.path.join(d, n), stage) for d, _dirs, files in os.walk(stage) for n in files]
        for rel in sorted(names):
            target, old = os.path.join(ROOT, rel), os.path.join(kept, rel)
            for path in (target, old):
                if linked(os.path.relpath(path, ROOT)):
                    raise OSError("auf dem Weg zu %s liegt ein Link" % path)
            os.makedirs(os.path.dirname(target), mode=0o700, exist_ok=True)
            if os.path.isdir(target) and not os.path.islink(target):
                raise OSError("%s ist ein Ordner, in der Sicherung eine Datei" % rel)
            had = os.path.lexists(target)
            if had:
                os.makedirs(os.path.dirname(old), mode=0o700, exist_ok=True)
                shutil.copy2(target, old, follow_symlinks=False)
            done.append((target, old if had else None))
            shutil.move(os.path.join(stage, rel), target + ".rootbridge-neu")
            os.replace(target + ".rootbridge-neu", target)
        os.makedirs(kept, mode=0o700, exist_ok=True)
        with open(os.path.join(kept, LIST), "w", encoding="utf-8") as fh:
            json.dump(done, fh)
    except BaseException:
        if put_back(done):   # what is left there is a copy that was cut off (a full disk), nothing that counts
            shutil.rmtree(kept, ignore_errors=True)
        raise
    finally:
        shutil.rmtree(stage, ignore_errors=True)
    print("%s %s" % (DONE, stamp))


def main(argv):
    if argv == ["save"]:
        save(sys.stdin, sys.stdout.buffer)
    elif argv == ["load"]:
        load(sys.stdin.buffer)
    elif len(argv) == 2 and argv[0] == "undo":
        undo(argv[1])
    elif argv == ["check"]:
        print(DONE)
    else:
        sys.exit("rootbridge-agent-files.py save|load|undo <time>|check")


if __name__ == "__main__":
    try:
        main(sys.argv[1:])
    except (OSError, ValueError, tarfile.TarError) as e:
        sys.exit("rootbridge-agent-files: %s" % e)
