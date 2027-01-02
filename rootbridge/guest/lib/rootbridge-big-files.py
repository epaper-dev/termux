#!/usr/bin/env python3
"""rootbridge-big-files - the conversations (chats) or the work folder (work) of one agent for `rootbridge backup --chats --work`.

Runs in the guest, with separated agents under the user number of the agent (rootbridge guest-run <agent> python3 -I this-file ...).
AGENT is whose files they are; the work folder is WORKDIR of the guest config, as for the sessions. RULES is JSON: "home", the home in the
guest, and "exclude", the patterns of the exclude lines of backup.list (both relative to /): what they name is neither saved nor brought back.

  size KIND AGENT RULES        how much it is: DONE and {"files": n, "bytes": n}
  save KIND AGENT RULES        stdout: a tar.gz of it, then TRAILER bytes with DONE (without them it was cut off)
  load KIND AGENT RULES MODE   stdin: that tar.gz. Prints DONE and {"new": n, "stayed": n, "place": folder or "", "merged": n, "apart": [name]}.
         Nothing that is here is overwritten. work: what is not here yet goes into the work folder, the rest beside it in
         aus-sicherung-<time>/ (place; all of it when one of the two is a Git project itself). chats: MODE add leaves a conversation that is here as it is (stayed), MODE replace takes the one of
         the backup. A conversation that only one side has is there in both modes, also in a database (merged). apart: databases of another
         version, where that does not work: add leaves the one that is here, replace takes the other. What gave way is kept (place)

No session may run: a database is copied as the file that it is, with its journal.
"""
import fnmatch
import gzip
import io
import json
import os
import shutil
import sqlite3
import stat
import sys
import tarfile
import tempfile
import time

ROOT = os.environ.get("RB_FILES_ROOT", "/")   # the tests
DONE = ".rootbridge-fertig"
TRAILER = 64
CHATS = {
    "claude": (".claude/projects", ".claude/history.jsonl", ".claude/file-history", ".claude/todos", ".claude/tasks"),
    "codex": (".codex/sessions", ".codex/archived_sessions", ".codex/history.jsonl", ".codex/session_index.jsonl",
              ".codex/state_*.sqlite*", ".codex/thread_history_*.sqlite*", ".codex/goals_*.sqlite*"),
    "opencode": (".local/share/opencode/opencode*.db*", ".local/share/opencode/storage", ".local/share/opencode/snapshot"),
}
ROLLOUTS = (".codex/sessions/", ".codex/archived_sessions/")   # Codex moves a conversation between them, its name stays
JOURNALS = ("-wal", "-shm")
LISTS = (".claude/history.jsonl", ".codex/history.jsonl", ".codex/session_index.jsonl")   # a line each, the last one counts
DATABASES = (".sqlite", ".db")
# the databases of Codex and OpenCode: whose row it is (the column with the conversation), and what several conversations use together.
# Nothing else of a database is added to another one: logins, secrets, settings
OWNER = ("session_id", "thread_id", "aggregate_id")
OWNER_ID = ("threads", "session", "session_v2")   # here it is the column id
SHARED = ("project", "projects", "project_roots", "thread_sections", "blob", "blob_v2", "instruction_blob", "codemode_repl_blob")


def names_in(path):
    try:
        return sorted(os.listdir(path))
    except (FileNotFoundError, NotADirectoryError):
        return []


def excluded(rel, rules):
    """True when an exclude line names rel (relative to /), a folder around it or the database whose journal it is."""
    parts = rel.split("/")
    patterns = [pattern.split("/") for pattern in rules["exclude"]]
    return (any(len(parts) >= len(p) and all(map(fnmatch.fnmatchcase, parts, p)) for p in patterns)
            or (rel.endswith(JOURNALS) and excluded(rel[:-4], rules)))


def workdir():
    """WORKDIR of the guest config, as enter_workdir (rootbridge-guest-lib.sh) reads it."""
    folder = ""
    try:
        with open(os.path.join(ROOT, "etc/termux-rootbridge.conf"), encoding="utf-8", errors="replace") as fh:
            for line in fh:
                if line.startswith("WORKDIR="):
                    folder = line[len("WORKDIR="):].strip().strip("\"'")
    except FileNotFoundError:
        pass
    folder = os.path.normpath(folder or "/root/work")
    if not folder.startswith("/") or not folder.strip("/"):
        sys.exit("rootbridge-big-files: WORKDIR=%s ist kein Arbeitsordner" % folder)
    return os.path.join(ROOT, folder.lstrip("/"))


def guest_path(base):
    """base as the guest names it."""
    return "/" + os.path.relpath(base, ROOT)


def linked(base, rel):
    """True when a folder on the way from base to rel is a link: nothing goes through one."""
    parts = rel.split("/")
    return any(os.path.islink(os.path.join(base, *parts[:n])) for n in range(1, len(parts)))


def chosen(kind, agent, base):
    """The paths below base that a backup starts from."""
    if kind == "work":
        return names_in(base)
    found = []
    for pattern in CHATS[agent]:
        folder, _, last = pattern.rpartition("/")
        found += [folder + "/" + n for n in names_in(os.path.join(base, folder)) if fnmatch.fnmatchcase(n, last)]
    return [rel for rel in found if not linked(base, rel)]


def walk(base, rel, kind, rules):
    """rel and all below it: (path below base, its lstat). No leftovers of rootbridge, no sockets and pipes; a link only in the work
    folder, as the link that it is. The memory of a project (.claude/projects/*/memory) is in the normal backup."""
    parts = rel.split("/")
    if parts[-1].startswith(".rootbridge-") or (kind == "chats" and (rel.endswith("-shm") or (parts[1] == "projects" and parts[3:] == ["memory"]))):
        return
    if excluded(os.path.relpath(os.path.join(base, rel), ROOT), rules):
        return
    st = os.lstat(os.path.join(base, rel))
    if stat.S_ISDIR(st.st_mode):
        yield rel, st
        for name in sorted(os.listdir(os.path.join(base, rel))):
            yield from walk(base, rel + "/" + name, kind, rules)
    elif stat.S_ISREG(st.st_mode) or (stat.S_ISLNK(st.st_mode) and kind == "work"):
        yield rel, st


def everything(kind, agent, base, rules):
    for rel in chosen(kind, agent, base):
        yield from walk(base, rel, kind, rules)


def size(kind, agent, base, rules):
    sizes = [st.st_size for _rel, st in everything(kind, agent, base, rules) if not stat.S_ISDIR(st.st_mode)]
    print(DONE, json.dumps({"files": len(sizes), "bytes": sum(sizes)}))


def save(kind, agent, base, rules, out):
    with gzip.GzipFile(fileobj=out, mode="wb", compresslevel=3, mtime=0) as packed, tarfile.open(fileobj=packed, mode="w|") as tar:
        for rel, st in everything(kind, agent, base, rules):
            info = tarfile.TarInfo(rel)
            info.mode, info.mtime = st.st_mode & 0o777, int(st.st_mtime)
            if stat.S_ISDIR(st.st_mode):
                info.type = tarfile.DIRTYPE
                tar.addfile(info)
            elif stat.S_ISLNK(st.st_mode):
                info.type, info.linkname = tarfile.SYMTYPE, os.readlink(os.path.join(base, rel))
                tar.addfile(info)
            else:
                with open(os.open(os.path.join(base, rel), os.O_RDONLY | os.O_NOFOLLOW), "rb") as fh:
                    info.size = os.fstat(fh.fileno()).st_size
                    tar.addfile(info, fh)
        info, source = tarfile.TarInfo(DONE), os.fsencode(guest_path(base))   # the end, and which folder this was
        info.size = len(source)
        tar.addfile(info, io.BytesIO(source))
    out.write(DONE.encode().ljust(TRAILER))
    out.flush()


def unpack(stage, kind, inside, rules):
    """The tar.gz of stdin into stage, whole or not at all, without what is excluded here (inside: where it goes, relative to /). Returns
    the folder that it was saved from."""
    links = set()

    def check(info, _folder):
        parts = info.name.split("/")
        if any(part in ("", ".", "..") for part in parts) or any("/".join(parts[:n]) in links for n in range(1, len(parts))):
            raise tarfile.TarError("unsicherer Name: %s" % info.name)
        if info.name != DONE and excluded(os.path.normpath(inside + "/" + info.name), rules):
            return None
        if info.issym() and kind == "work":
            links.add(info.name)
        elif not (info.isfile() or info.isdir()):
            raise tarfile.TarError("weder Datei noch Ordner: %s" % info.name)
        return info.replace(uid=None, gid=None, uname=None, gname=None, mode=info.mode & 0o777, deep=False)

    with gzip.GzipFile(fileobj=sys.stdin.buffer) as packed:
        with tarfile.open(fileobj=packed, mode="r|") as tar:
            tar.extractall(stage, filter=check)
        while packed.read(1 << 16):   # to its end, where gzip notices one that was cut off
            pass
    if not os.path.isfile(os.path.join(stage, DONE)):
        raise tarfile.TarError("die Dateien kamen nicht vollständig an")
    with open(os.path.join(stage, DONE), "rb") as fh:
        source = os.fsdecode(fh.read())
    os.unlink(os.path.join(stage, DONE))
    return source


class Moves:
    """Renames that can be taken back."""

    def __init__(self):
        self.done = []

    def move(self, old, new):
        os.makedirs(os.path.dirname(new), mode=0o700, exist_ok=True)
        os.rename(old, new)
        self.done.append((old, new))

    def back(self):
        for old, new in reversed(self.done):
            os.rename(new, old)


def point_to_new_place(stage, source, base, aside, names):
    """The worktrees of Git and their repository name each other with whole paths. They were in the folder source: now they are in base,
    those of names in aside, where the project that is here must not be named instead."""
    for path, dirs, files in os.walk(stage):
        pointers = [os.path.join(path, ".git")] if ".git" in files else []
        if ".git" in dirs:
            dirs.remove(".git")
            trees = os.path.join(path, ".git", "worktrees")
            pointers += [os.path.join(trees, name, "gitdir") for name in names_in(trees)]
        for pointer in pointers:
            if not os.path.isfile(pointer) or os.path.islink(pointer) or linked(stage, os.path.relpath(pointer, stage)):
                continue   # a link may lead to a project that is here
            with open(pointer, "rb") as fh:
                text = os.fsdecode(fh.read())
            start, found, rest = text.partition(source + "/")
            if found and start in ("", "gitdir: "):
                folder = guest_path(aside if rest.split("/")[0] in names else base)
                with open(pointer, "wb") as fh:
                    fh.write(os.fsencode("%s%s/%s" % (start, folder, rest)))


def place_work(stage, source, base, stamp, moves):
    new = beside = 0
    aside = os.path.join(base, "aus-sicherung-" + stamp)
    names = sorted(os.listdir(stage))
    there_before = {name for name in names_in(base) if not name.startswith(".rootbridge-")}
    here = there_before & set(names)
    if there_before and ".git" in there_before | set(names):
        here = set(names)   # the work folder itself is a project: it is not mixed
    point_to_new_place(stage, source, base, aside, here)
    for name in names:
        there = name in here
        moves.move(os.path.join(stage, name), os.path.join(aside if there else base, name))
        new, beside = new + (not there), beside + there
    return {"new": new, "stayed": beside, "place": os.path.basename(aside) if beside else "", "merged": 0, "apart": []}


def tables(db, schema):
    """{table: (its columns, the one with the conversation or None)} of those that a merge takes."""
    found = {}
    for (name,) in db.execute("SELECT name FROM %s.sqlite_master WHERE type = 'table'" % schema).fetchall():
        columns = [row[1] for row in db.execute("PRAGMA %s.table_info(\"%s\")" % (schema, name))]
        owner = "id" if name in OWNER_ID else next((c for c in OWNER if c in columns), None)
        if name in SHARED or owner:
            found[name] = (columns, None if name in SHARED else owner)
    return found


def merge(here, backup, replace):
    """Puts the conversations of the database backup into the database here: those that it does not know, with replace all. Returns their
    ids, or None when the two do not fit together (another version); then here is not to be used."""
    db = sqlite3.connect(here)
    try:
        db.execute("ATTACH ? AS b", (backup,))
        ours, theirs = tables(db, "main"), tables(db, "b")

        def owners(schema, found):
            return {row[0] for name, (_columns, owner) in found.items() if owner
                    for row in db.execute('SELECT DISTINCT "%s" FROM %s."%s"' % (owner, schema, name)) if row[0] is not None}
        ids = owners("b", theirs) - (set() if replace else owners("main", ours))
        if theirs and not ids:
            return ids
        if not theirs or ours != theirs:
            return None
        broken = len(db.execute("PRAGMA main.foreign_key_check").fetchall())
        db.execute("CREATE TEMP TABLE chosen (id PRIMARY KEY)")
        db.executemany("INSERT INTO chosen VALUES (?)", [(i,) for i in ids])
        for name, (columns, owner) in theirs.items():
            where = ' WHERE "%s" IN (SELECT id FROM chosen)' % owner if owner else ""
            if owner:
                db.execute('DELETE FROM main."%s"%s' % (name, where))
            db.execute('INSERT OR IGNORE INTO main."{0}" ({1}) SELECT {1} FROM b."{0}"{2}'.format(
                name, ", ".join('"%s"' % c for c in columns), where))
        if len(db.execute("PRAGMA main.foreign_key_check").fetchall()) > broken:
            return None
        db.commit()
        db.execute("PRAGMA main.wal_checkpoint(TRUNCATE)")
        return ids
    except sqlite3.OperationalError:   # a full disk
        raise
    except sqlite3.DatabaseError:   # what is here is broken: only replace helps
        if replace:
            return None
        raise
    finally:
        db.close()


def merged_database(stage, base, rel, replace):
    """Puts the database here together with the one in stage, as the new rel in stage. Returns what merge says."""
    copy = os.path.join(stage, DONE + ".db")
    for suffix in ("", "-wal"):
        if os.path.isfile(os.path.join(base, rel + suffix)):
            shutil.copyfile(os.path.join(base, rel + suffix), copy + suffix)
    os.chmod(copy, 0o600)
    ids = merge(copy, os.path.join(stage, rel), replace)
    if ids:
        for suffix in JOURNALS:
            if os.path.lexists(os.path.join(stage, rel + suffix)):
                os.unlink(os.path.join(stage, rel + suffix))
        os.replace(copy, os.path.join(stage, rel))
    for suffix in ("",) + JOURNALS:
        if os.path.lexists(copy + suffix):
            os.unlink(copy + suffix)
    return ids


def merged_list(stage, base, rel, replace):
    """Puts the lines of the list here and of the one in stage together, as the new rel in stage; the side that wins comes last. Returns
    False when that changes nothing here."""
    with open(os.path.join(base, rel), "rb") as fh:
        here = fh.read().splitlines()
    with open(os.path.join(stage, rel), "rb") as fh:
        backup = fh.read().splitlines()
    first, last = (here, backup) if replace else (backup, here)
    known = set(last)
    lines = [line for line in first if line not in known] + last
    if lines == here:
        return False
    with open(os.path.join(stage, rel), "wb") as fh:
        fh.writelines(line + b"\n" for line in lines)
    return True


def rollout(rel):
    """The name of a conversation of Codex, with its id in it; packed (.jsonl.zst) or not."""
    return os.path.basename(rel).split(".jsonl")[0]


def rollouts(base):
    """{name: path below base} of the conversations of Codex that are here."""
    return {rollout(name): os.path.relpath(os.path.join(path, name), base)
            for folder in ROLLOUTS for path, _dirs, files in os.walk(os.path.join(base, folder)) for name in files}


def place_chats(stage, base, stamp, replace, moves):
    new = stayed = replaced = 0
    merged, apart = set(), []
    kept = ".rootbridge-vor-wiederherstellung/gespraeche-" + stamp
    codex = rollouts(base)
    names = sorted(os.path.relpath(os.path.join(d, n), stage) for d, _dirs, files in os.walk(stage) for n in files)
    for rel in names:
        if rel.endswith("-wal"):
            continue   # goes with its database, never without it
        moved = codex.get(rollout(rel), rel) if rel.startswith(ROLLOUTS) else rel   # archived here since the backup, or the other way round
        if any(linked(base, path) or linked(base, kept + "/" + path) for path in (rel, moved)):
            raise OSError("auf dem Weg zu %s liegt ein Link" % rel)
        target = os.path.join(base, rel)
        there = os.path.lexists(target) or moved != rel
        plain = os.path.isfile(target) and not os.path.islink(target)
        take = replace or not there
        if plain and rel in LISTS:
            take = merged_list(stage, base, rel, replace)
        elif plain and rel.endswith(DATABASES):
            ids = merged_database(stage, base, rel, replace)
            if ids is None:
                apart.append(os.path.basename(rel))
            else:
                merged |= ids
                take = bool(ids)
        if not take:
            stayed += 1
            continue
        if moved != rel:
            moves.move(os.path.join(base, moved), os.path.join(base, kept, moved))
        # a journal that is here belongs to the database that is here (or was)
        for suffix in ("",) + JOURNALS if rel.endswith(DATABASES) else ("",):
            if os.path.lexists(target + suffix):
                moves.move(target + suffix, os.path.join(base, kept, rel + suffix))
        for suffix in ("", "-wal"):
            if os.path.lexists(os.path.join(stage, rel + suffix)):
                moves.move(os.path.join(stage, rel + suffix), target + suffix)
        new, replaced = new + (not there or replace), replaced + there
    return {"new": new, "stayed": stayed, "place": "~/" + kept if replaced else "", "merged": len(merged), "apart": apart}


def load(kind, base, rules, mode):
    os.makedirs(base, exist_ok=True)
    for name in names_in(base):
        if name.startswith(".rootbridge-big-"):   # of a run that was killed (only one runs at a time)
            shutil.rmtree(os.path.join(base, name), ignore_errors=True)
    stage = tempfile.mkdtemp(prefix=".rootbridge-big-", dir=base)
    stamp = "%s-%d" % (time.strftime("%Y%m%d-%H%M%S"), os.getpid())
    moves = Moves()
    try:
        source = unpack(stage, kind, os.path.relpath(base, ROOT), rules)
        result = place_work(stage, source, base, stamp, moves) if kind == "work" else place_chats(stage, base, stamp, mode == "replace", moves)
    except BaseException:
        moves.back()
        raise
    finally:
        shutil.rmtree(stage, ignore_errors=True)
    print(DONE, json.dumps(result))


def main(argv):
    if len(argv) not in (4, 5) or argv[1] not in ("chats", "work") or argv[2] not in CHATS:
        sys.exit("rootbridge-big-files.py size|save|load chats|work AGENT RULES [add|replace]")
    action, kind, agent = argv[:3]
    rules = json.loads(argv[3])
    base = workdir() if kind == "work" else os.path.join(ROOT, rules["home"])
    if linked(ROOT, os.path.relpath(base, ROOT) + "/"):
        sys.exit("rootbridge-big-files: %s ist ein Link oder liegt hinter einem; durch Links wird nichts gesichert oder zurückgeholt" % base)
    if action == "size":
        size(kind, agent, base, rules)
    elif action == "save":
        save(kind, agent, base, rules, sys.stdout.buffer)
    elif action == "load":
        load(kind, base, rules, argv[4])


if __name__ == "__main__":
    try:
        main(sys.argv[1:])
    except (BrokenPipeError, KeyboardInterrupt):   # the backup was broken off, and says so itself: no word from the streams still open
        os._exit(1)
    except (OSError, EOFError, tarfile.TarError, sqlite3.Error) as e:
        sys.exit("rootbridge-big-files: %s" % e)
