#!/usr/bin/env python3
"""rootbridge-rootbackup.py - which files a root command changes, as far as its text says: rootbridge-daemon has them saved
before it runs the command (rootbridge-rootbackup.sh).

stdin: the command. stdout: "ok", or "unclear" (more may change than the lines below say: a script, a variable, a
program it does not know, ...), then one line "<kind> <path>" each, the path possibly a shell pattern:
  f  the content            n  the content, unless it is a folder (the destination of cp, mv, ln)
  l  the link itself, only if it is one (the destination of ln -n or -T and of mv -T: it replaces the link, not what it points to)
  c  "<folder> TAB <source>": what has the name of the source in such a destination (the dialog does not name it)
  m  owner and mode         r  owner and mode of everything below
  v  "<destination> TAB <source>": mv; it writes through a link there only when it has to copy
  V  "<file> TAB <folder> TAB <source>": the same for a link that the command makes in folder and that leads to the file
     (file ends in "/": to what has the name of the source there)
  w, W  the same as v and V; these count also when the source is not there yet, because the command may make it
F, N, C: the same, and the command writes through a link there, so what that points to is saved too.
A path that leads through a link which the command makes itself is named a second time, with the place where that link
will lead: before the command runs, the path still leads to another file. In front of such a line stand its conditions, each
with a TAB behind it, because ln puts the link into a folder that is there, but in the place of anything else:
  +d <path>  a folder is there      -d <path>  none is
  +D, -D     the same, and a link to a folder is none (ln -n)
  +e <path>  something is there: the name of a link among the ones that a pattern may match
  -e <path>  nothing is there: only then cp -n, mv -n and ln without -f make their link
"?" and a TAB in front of all that: only such a link leads to the file. When it is too large to be saved, the command runs all
the same, and its answer says so: what the text tells about links is not certain enough to stop a command.
It reads the text only: what a program does that the command runs is not seen, nor what only the phone knows about links that
are there already: that mv or cp brings one, or that one leads to the place of a link which the command makes.
"""

import fnmatch
import posixpath
import re
import shlex
import sys

# they change no existing file (their output redirections are noted all the same)
UNCHANGING = frozenset("""
    : [ [[ base64 basename cat cmp cut date df diff dirname dumpsys du echo egrep exit expr export false fgrep file
    for free getenforce getevent getprop grep head hexdump id local ls lsof md5sum mkdir mktemp netstat nl od pgrep
    ping pidof printenv printf ps pwd read readlink realpath return seq set sha1sum sha256sum shift sleep ss stat
    strings sync tac tail test tr true type umask uname unset uptime wait wc which whoami xxd zcat zgrep
""".split())
# the first words of the calls with which these only read
READING = {"appops": ("get",), "content": ("query",), "pm": ("dump", "list", "path"), "settings": ("get", "list")}
# they change something, but no file
STATE = frozenset("am ifconfig input ip ip6tables iptables kill killall mount ndc pkill reboot sendevent umount".split())
SHELLS = frozenset("ash bash mksh sh su".split())
# in front of a command: keywords and programs that run the words after them
WRAPPERS = frozenset("! { } busybox command do done elif else env esac exec fi if nice nohup setsid then time timeout "
                     "toybox until while".split())
# they change the files that their words name
WRITERS = frozenset("chcon chgrp chmod chown cp dd install ln mv restorecon rm rmdir sed shred tee truncate "
                    "unlink".split())
# options of these commands that take the next word
VALUE_OPTIONS = {"chcon": "-l -r -t -u", "install": "-g -m -o", "sed": "-e -f", "truncate": "-r -s"}
# the same with the value in the word itself, where that changes what the first other word means
ATTACHED_VALUES = {"chcon": r"-[lrtu].", "sed": r"-[ef].|--(expression|file)="}
BRANCHES = frozenset("case for if until while".split())
# a sed script that writes a file itself: the command w, or the flag w of s
SED_WRITES = re.compile(r"(^|[;{}/\d$,!\sgpiImM])[wW]\s+\S")
FIND_CHANGES = frozenset("-delete -exec -execdir -fls -fprint -fprint0 -fprintf -ok -okdir".split())
HARMLESS_DEVICES = ("/dev/null", "/dev/zero", "/dev/stdout", "/dev/stderr", "/dev/tty")
PUNCTUATION = "();<>|&\n"
# a comment: "#" at the start of a word; quoted and escaped text is matched first, to be kept (group 1)
COMMENT = re.compile(r"""('[^']*'|"(?:\\.|[^"\\])*"|\\.#*)|(?<![^\s;&|()<>])#[^\n]*""")
# quoted and escaped text, in which * ? [ are no pattern: they are hidden while the command is taken apart
QUOTED = re.compile(r"""'[^']*'|"(?:\\.|[^"\\])*"|\\.""")
# quoted and escaped, the characters of shell operators are no operators either: they are hidden until a word is taken
HIDE = str.maketrans("*?[();<>|&\n", "\1\2\3\16\17\20\21\22\23\24\25")
SHOW = str.maketrans("\1\2\3\16\17\20\21\22\23\24\25", "*?[();<>|&\n")
UNHIDE = str.maketrans("\16\17\20\21\22\23\24\25", "();<>|&\n")   # the operator characters of a word
LITERAL = str.maketrans({"\1": "[*]", "\2": "[?]", "\3": "[[]"})   # as the pattern that matches only itself
# a file descriptor in front of a redirection: unquoted, a word of its own, and the operator right behind it
DESCRIPTOR = re.compile(r"(^|[\s;&|()])\d+(?=[<>])")
LINKED = "\0"   # among the conditions of a line: a link that the command makes leads there (the "?" above)
OPERATORS = re.compile(r"&>>|&>|>>|>\||>&|<<<|<<|<>|<&|>|<|&&|\|\||[;&|()\n]")


class Plan:
    def __init__(self):
        self.unclear = False
        self.lines = []
        # (link, what it says, when: see the conditions above) of the links that the commands before the one that is read make
        self.links = []
        self.new_links = []    # those of the one that is read: they count from the next one on
        self.new_sure = []     # those of them whose place is known: not one of several that a link before it may lead to
        self.new_removed = []  # (when, path) of what that one removes, when it succeeds
        self.sure = []         # those of links that are there when the command that is read runs: ln ... && command
        self.only_new = {}     # link: what it is once ln may have failed, without -f with the condition that nothing was there
        self.gone = []         # what the commands before it may have removed: whether something is there now does not tell
        self.replaced = []     # links that one of these has replaced: they count again when it is no longer sure
        self.no_skip = False   # that one is ln: cp and mv may leave out what is there (-n, -u, -i) and succeed all the same
        self.one_source = False   # that one makes a single link: when it fails, there is none
        self.recursive = False   # that one is cp and copies folders with what is in them
        self.changed = False   # a command before it may have made or removed a file or a folder, also one that is not noted
        self.makes_files = False   # one of them may have made a file, not only links
        self.earlier = False   # a command before the one that is read may write: what a source pattern matches is not known

    def resolve(self, word, cwd):
        """The path that a word of the command names; None: nothing to note, or the text does not tell it."""
        word = word.translate(UNHIDE)
        if not word:
            return None
        if re.search(r"[$`{}\t\n]|^~", word) or "/../" in "/" + word + "/":
            self.unclear = True
            return None
        if not word.startswith("/"):
            if cwd is None:
                self.unclear = True
                return None
            word = posixpath.join(cwd, word)
        path = "/" + posixpath.normpath(word).lstrip("/")
        if path in HARMLESS_DEVICES:
            return None
        if path.startswith(("/dev/", "/proc/", "/sys/")):   # a partition, a setting of the kernel: nothing to save
            self.unclear = True
            return None
        if word.endswith("/") and path != "/":
            path += "/"   # name/: a link there is followed
        return path.translate(LITERAL)

    def note(self, line):
        line = ("?\t" if LINKED in line else "") + unmarked(line)
        if line not in self.lines:
            self.lines.append(line)

    def add(self, kind, word, cwd):
        """One word of the command that names a file."""
        path = self.resolve(word, cwd)
        if path:
            for when, target in self.leads_to(path, kind not in "fln"):
                self.note(when + kind + " " + target)
                if kind == "f":
                    self.gone.append(target.rstrip("/"))

    def leads_to(self, path, follows, folders=True):
        """(when, target): where path leads when the command uses it: itself, and what is behind the links that the command
        makes, through one of its folders (unless folders=False) or (follows) through the path itself. Before the command runs
        nothing on the phone tells it. Behind a link that is sure to be made, what path leads to now is left out. LINKED is
        among the conditions of a place behind a link."""
        found, left_out = [("", path)], {}
        for when, path in found:   # it grows: a link may lead to another one
            parts = path.split("/")
            for end in range(2 if folders or len(found) > 1 else len(parts), len(parts) + (1 if follows else 0)):
                start = "/".join(parts[:end])
                for link, source, condition in self.links_named(start):
                    target = self.resolve(source, posixpath.dirname(link)) if source and len(found) < 50 else None
                    if not target:
                        self.unclear = True   # a variable, "..", links without an end
                        continue
                    if start == link and not is_pattern(link) and (link, source, condition) in self.sure:
                        left_out.setdefault((when, path), set()).add(condition)
                    folder, name = posixpath.split(target.rstrip("/"))
                    if is_pattern(name) and is_pattern(posixpath.basename(link)):
                        target = join(folder, narrower(parts[end - 1], name))   # ln -s /s/* /d: /d/x leads to /s/x
                    behind = (when if condition in when else when + condition, "/".join([target.rstrip("/")] + parts[end:]))
                    if behind not in found:
                        found.append(behind)
        result = []
        for number, (when, path) in enumerate(found):
            conditions = left_out.get((when, path), set())
            if "" not in conditions:
                for condition in sorted(conditions):
                    if condition.count("\t") == 1:   # the opposite of more than one cannot be said
                        when += ("-" if condition[0] == "+" else "+") + condition[1:]
                result.append((when + LINKED if number else when, path))
        return result or found[:1]   # links in a circle lead nowhere

    def make_sure(self):
        """The next command runs only when the one that was read has made its links, or removed its files: the links that were
        there, or below, do not count."""
        for when, path in self.new_removed + [(when, path) for path, _, when in self.new_sure]:
            old = [link for link in self.links if (link[0] + "/").startswith(path + "/") and when in link[2] and not is_pattern(path)]
            self.links = [link for link in self.links if link not in old]
            self.replaced += old
        self.sure += self.new_sure

    def end_sure(self):
        """The next command runs even when one before it failed."""
        self.links = [self.only_new.get(link, link) for link in self.links + self.replaced]
        self.sure, self.replaced = [], []

    def nothing_at(self, path):
        """The condition that nothing is at path, "" where what is there now does not tell it."""
        parts = path.split("/")
        gone = any(may_be_same("/".join(parts[:gone.count("/") + 1]), gone) for gone in self.gone)
        return "" if gone or is_pattern(path) else "-e " + plain(path) + "\t"

    def links_named(self, path):
        """The links with this name that the command may have made; both may be patterns."""
        return [link for link in self.links if may_be_same(path, link[0])]

    def links_in(self, path):
        """(name, below, what it says, when) of the links that the command may have made at path, or below it."""
        found, depth = [], path.count("/") + 1
        for link, source, when in self.links:
            parts = link.split("/")
            start = "/".join(parts[:depth])
            if may_be_same(start, path):
                name = posixpath.basename(path if is_pattern(start) else start)
                found.append((name, link[len(start):], source, when))
        return found

    def add_links(self, destination, name, source, place, cwd, when="", below="", keeps=""):
        """A link that ln makes, or that mv and cp take along. place: "in" destination, destination "itself", or what decides
        it: "d" or "D" (see above). source: what the link says, seen from its folder; None: the text does not tell. below: where it lies
        in what mv and cp take along, a folder. keeps: the command (ln, cp or mv) that leaves alone what is there."""
        destination = self.resolve(destination, cwd)
        name = posixpath.basename(name.rstrip("/")).translate(LITERAL)
        places = [(unmarked(start), folder) for start, folder in self.leads_to(destination, place in ("in", "d"))] if destination else []
        when = unmarked(when)
        for start, folder in places:
            inside, path = join(folder, name) + below, folder.rstrip("/") + below
            count = len(self.new_links)
            if place in ("in", "itself"):
                self.new_links.append((inside if place == "in" else path, source, when + start))
            elif self.earlier or self.changed or is_pattern(path):   # what is there now may not be what ln finds
                self.new_links += [(inside, None, ""), (path, None, "")]
            else:
                condition = place + " " + plain(path) + "\t"   # below is empty: a link before this command has changed something
                self.new_links += [(inside, source, when + start + "+" + condition), (path, source, when + start + "-" + condition)]
            for i, link in enumerate(self.new_links[count:], count):
                self.new_links[i] = self.unless_there(link, keeps, below)
            if self.no_skip and (start, folder) in certain(places):
                self.new_sure += [link for link in self.new_links[count:] if link[1]]

    def add_removed(self, word, cwd):
        """What rm removes: also a link that the command has made."""
        path = self.resolve(word, cwd)
        if path and not path.endswith("/"):   # name/ is not the link
            self.new_removed += certain([(unmarked(when), place) for when, place in self.leads_to(path, False)])

    def unless_there(self, link, keeps, below):
        """link with the condition that nothing is there, for a command that leaves alone what is there (see add_links)."""
        path, source, when = link
        nothing = self.nothing_at(path[:len(path) - len(below)] if keeps == "mv" else path) if source and keeps else ""
        if nothing and keeps != "ln":
            return path, source, when + nothing
        if nothing:   # ln fails when something is there: behind "&&" the link is there without a condition
            self.only_new.setdefault(link, (path, source, when + nothing))
        else:
            self.only_new[link] = link   # the same link without a condition: that one counts
        return link

    def add_move(self, destination, source, cwd):
        """One source of mv and where it goes."""
        source, destination = self.resolve(source, cwd), self.resolve(destination, cwd)
        if not source or not destination:
            return
        through_folders = [target for _, target in self.leads_to(destination, False)]
        above, name = posixpath.split(destination.rstrip("/"))
        for start, source in self.leads_to(source, False):
            start = unmarked(start)   # what is overwritten lies at the destination
            may_be_made = self.unclear or self.makes_files or self.links_in(source)
            move, move_through = ("w ", "W ") if may_be_made else ("v ", "V ")
            # (when, folder, path, source): what may be a link of the command, the destination itself or an entry in it
            places = []
            for when, folder in self.leads_to(above, True):
                path = join(folder, name)
                places += [(when, folder, *entry) for entry in [(path, source)] + self.entries_below(path, source)]
            for when, target in self.leads_to(destination, True):
                places += [(when + there, target, path, named) for there, path, named in self.entries(target, source)]
                places += [(when, target, *entry) for entry in self.entries_below(join(target, posixpath.basename(source)), source)]
                if not self.stays(join(target, posixpath.basename(source))):
                    when += "-d " + plain(target) + "\t"
                elif target not in through_folders + [destination] and not is_pattern(target):
                    when += "+d " + plain(target) + "\t"   # a link to a file is replaced, or see V
                self.note(start + when + move + target + "\t" + source)
            for when, folder, path, named in places:
                for behind, target in self.leads_to(path, True, folders=False):
                    if target != path:
                        if is_pattern(posixpath.basename(target)):
                            target = join(posixpath.dirname(target), "")
                        self.note(start + when + behind + move_through + target + "\t" + plain(folder) + "\t" + named)

    def entries(self, folder, source):
        """(when, path, source): what a source of cp or mv becomes in folder. Of a pattern only the names of the links that the
        command makes there, each when it has a source."""
        path = join(folder, posixpath.basename(source))
        if not is_pattern(posixpath.basename(source)):
            return [("", path, source)]
        result = []
        for link, _, _ in self.links_named(path):
            name = narrower(posixpath.basename(link), posixpath.basename(path))
            named = join(posixpath.dirname(source), name)
            result.append(("" if is_pattern(named) else "+e " + plain(named) + "\t", join(folder, name), named))
        return result

    def entries_below(self, path, source):
        """(path, source) of each link that the command may have made below path, where the folder source is copied to."""
        result = []
        for name, below, _, _ in self.links_in(path):
            if below:
                named = join(posixpath.dirname(source), name) if is_pattern(path) else source
                result.append((join(posixpath.dirname(path), name) + below, named + below))
        return result

    def stays(self, path):
        """False: a link of the command is sure to stand there."""
        return any(target == path for _, target in self.leads_to(path, True, folders=False))

    def add_into(self, kind, folder, source, cwd, follows=True):
        """A source of cp, mv, ln: what has its name (or, for a pattern, the names it matches) in folder. follows=False: ln -n,
        which replaces a link to a folder."""
        source = source.rstrip("/")
        if source == "." or source.endswith("/."):   # what a folder contains, the hidden files too
            self.add_into(kind, folder, source[:-1] + "*", cwd)
            self.add_into(kind, folder, source[:-1] + ".*", cwd)
            return
        # a name alone still counts where the text does not tell the folder (or it is one that is not saved)
        unknown = cwd is None and not source.startswith("/") or source.startswith(("/dev/", "/proc/", "/sys/"))
        if unknown and not re.search(r"[*?\[]", source):
            source = "/" + posixpath.basename(source)
        if self.earlier and re.search(r"[*?\[]", source):
            self.unclear = True   # what the pattern matches depends on what a command before it writes: not seen
        source, folder = self.resolve(source, cwd), self.resolve(folder, cwd)
        if source and folder:
            for start, source in self.leads_to(source, False):
                start = unmarked(start)   # what is overwritten lies in folder
                for when, into in self.leads_to(folder.rstrip("/"), follows):
                    through = kind if self.stays(join(into, posixpath.basename(source))) else "c"
                    self.note(start + when + through + " " + into + "\t" + source)
                    entries = self.entries(into, source) if kind == "C" else []
                    # cp -r does not go through a link to a folder in there, but it writes through one to a file
                    for path, named in self.entries_below(join(into, posixpath.basename(source)), source) if self.recursive else []:
                        may_be_made = self.unclear or self.makes_files or self.links_in(source) or is_pattern(named)
                        entries.append(("" if may_be_made else "+e " + plain(named) + "\t", path, named))
                    for there, path, named in entries:
                        for behind, target in self.leads_to(path, True, folders=False):
                            line = "N " + target
                            if is_pattern(posixpath.basename(target)):   # only what has the name of a source
                                line = "C " + posixpath.dirname(target) + "\t" + named
                            if target != path:
                                self.note(start + when + there + behind + line)


def unmarked(when):
    return when.replace(LINKED, "")


def certain(places):
    """The (when, path) that the command uses for sure under this condition: no other place has the same one."""
    return [(when, path) for when, path in places
            if not any(other != path and (when in there or there in when) for there, other in places)]


def may_be_same(path, other):
    """True: one of the two is a pattern that may match the other one, or they are the same."""
    def matches(names, patterns):   # as the shell does it: name by name, and * does not match the dot of a hidden one
        return all(fnmatch.fnmatchcase(name, pattern) and (name[:1] != "." or pattern[:1] == ".")
                   for name, pattern in zip(names, patterns))
    one, two = path.split("/"), other.split("/")
    return path == other or len(one) == len(two) and (matches(one, two) or matches(two, one))


def narrower(name, other):
    """Of two patterns that may match the same names the one that the other one matches (when none does: other)."""
    return name if fnmatch.fnmatchcase(name, other) else other


def join(folder, name):
    return folder.rstrip("/") + "/" + name


def plain(path):
    """A resolved path (see LITERAL) without a pattern as the name that it is."""
    return re.sub(r"\[([*?[])\]", r"\1", path)


def is_pattern(name):
    """True: a name of a resolved path (see LITERAL) that the shell expands."""
    return bool(re.search(r"[*?\[]", re.sub(r"\[[*?[]\]", "", name)))


def strip_wrappers(words):
    """words without the assignments, keywords and wrappers (nohup, timeout 5, ...) in front of the command."""
    start = 0
    wrapped = False
    while start < len(words):
        word = words[start]
        if posixpath.basename(word) in WRAPPERS:
            wrapped = True
        elif not (re.match(r"[A-Za-z_]\w*=", word)
                  or wrapped and (word.startswith("-") or re.fullmatch(r"\d+(\.\d+)?[smhd]?", word))):
            break
        start += 1
    return words[start:]


def has(words, pattern):
    """True: one of the words starts like the pattern."""
    return any(re.match(pattern, word) for word in words)


def only_reads(name, args):
    """True: this call changes no existing file and nothing of Android."""
    if name == "sed":
        return not any(a.startswith("--in-place") or re.match(r"-[A-Za-z]*i", a) for a in args)
    if name == "awk":   # -f, -i, -E: the program lies in a file
        return not any(">" in a or "|" in a or "system" in a or re.match(r"-[fiE]|--(exec|file|include)", a)
                       for a in args)
    if name == "find":
        return not FIND_CHANGES & set(args)
    if name == "sort":
        return not has(args, r"-[A-Za-z]*o|--output")
    if name in ("uniq", "xxd"):   # a second file is the one they write
        return len([a for a in args if a == "-" or not a.startswith("-")]) < 2
    if name == "logcat":
        return not has(args, r"-f|--file")
    if name == "wm":
        return len(args) < 2
    if name in READING:
        return bool(args) and args[0] in READING[name]
    return name in UNCHANGING


def add_targets(plan, name, args, cwd):
    """The files that a command of WRITERS changes."""
    takes_value = VALUE_OPTIONS.get(name, "").split()
    operands, options, values, folder = [], [], False, None
    words = iter(args)
    for word in words:
        if word in takes_value:
            next(words, "")
            values = True
        elif name in ATTACHED_VALUES and re.match(ATTACHED_VALUES[name], word):
            values = True
        elif name in ("cp", "install", "ln", "mv") and re.match(r"--target-directory(=|$)|-[^-gmoS]*t", word):
            # -t DIR, -tDIR, --target-directory DIR or =DIR (not the attached value of -oroot, -gsystem, ...)
            option = re.match(r"--target-directory=?|(-[^-gmoS]*?)t", word)
            folder = word[option.end():] or next(words, "")
            options.append(option[1] or "-")   # the ones in front of the t: ln -st DIR
        elif word == "--":
            operands.extend(words)
        elif word.startswith("-") and len(word) > 1:
            options.append(word)
        else:
            operands.append(word)

    # these write through a link that is their file or destination; the others replace or remove the link itself
    through = name in ("cp", "dd", "shred", "tee", "truncate") or "--follow-symlinks" in options
    if name == "dd":
        for word in operands:
            if word.startswith("of="):
                plan.add("F", word[3:], cwd)
    elif name in ("chcon", "chgrp", "chmod", "chown", "restorecon"):
        # the first word is the mode, owner or context, unless an option says it (chmod -x, chcon -t, --reference=)
        said = values or has(options, r"--(reference|type|role|user|range)|-[rwxXst]+$")
        if name != "restorecon" and not said:
            operands = operands[1:]
        if name != "restorecon" and has(options, r"--no-dereference|-[A-Za-z]*h"):
            plan.unclear = True   # the owner of the link itself: the backup keeps the one of what it points to
        recursive = has(options, r"--recursive|-[A-Za-z]*R" if name != "restorecon" else r"--recursive|-[A-Za-z]*[Rr]")
        for word in operands:
            plan.add("r" if recursive else "m", word, cwd)
    elif name == "install" and has(options, r"--directory|-[A-Za-z]*d"):
        for word in operands:
            plan.add("m", word, cwd)   # -m, -o and -g apply to folders that are there, too
    elif name in ("cp", "install", "ln", "mv"):
        add_copies(plan, name, operands, options, folder, through, cwd)
    else:
        if name == "rmdir" and has(options, r"--parents|-[A-Za-z]*p"):
            plan.unclear = True   # it removes the folders above, too: they are not named
        if name == "sed" and not values:
            operands = operands[1:]   # the script
        for word in operands:
            plan.add("F" if through else "f", word, cwd)
            if name in ("rm", "unlink") and not has(options, r"--interactive|-[A-Za-z]*[iI]"):
                plan.add_removed(word, cwd)
        for option in options if name == "sed" else []:
            suffix = re.match(r"(?:-[A-Za-z]*?i|--in-place=)(.+)", option)   # sed -i.bak writes file.bak too
            for word in operands if suffix else []:
                plan.add("f", word + suffix.group(1), cwd)


def add_copies(plan, name, sources, options, folder, through, cwd):
    """cp, install, ln, mv: what they overwrite (folder: the one that -t names)."""
    if folder is not None:
        destination = folder
    elif len(sources) > 1:
        destination = sources.pop()
    elif name == "ln":
        destination = "."   # the link goes into the current folder
    else:
        return   # nothing is overwritten
    plan.no_skip = name == "ln" and not has(options, r"--interactive|-[A-Za-z]*i")
    plan.recursive = name == "cp" and has(options, r"--(archive|recursive)|-[A-Za-z]*[aRr]")
    plan.one_source = len(sources) == 1 and not re.search(r"[*?\[]", sources[0])
    as_itself = has(options, r"--no-target-directory|-[A-Za-z]*T")
    if as_itself and folder is None:
        place = "itself"
    elif folder is not None or len(sources) > 1 or destination == "." or destination.endswith("/"):
        place = "in"
    else:
        place = "D" if name == "ln" and has(options, r"--no-dereference|-[A-Za-z]*n") else "d"
    # cp without these options copies the file that a link points to
    keeps_links = name == "mv" or name == "cp" and has(options, r"--(archive|no-dereference|recursive)|-[A-Za-z]*[adPRr]") \
        and (has(options, r"--(archive|no-dereference)|-[A-Za-z]*[adP]") or not has(options, r"--dereference|-[A-Za-z]*[HL]"))
    if name == "ln":
        keeps = "" if has(options, r"--(backup|force|interactive)|-[A-Za-z]*[bfi]") else "ln"
    else:
        keeps = name if has(options, r"--no-clobber|-[A-Za-z]*n") else ""
    for word in sources:
        if name == "ln" and has(options, r"--symbolic|-[A-Za-z]*s") and not has(options, r"--relative|-[A-Za-z]*r"):
            plan.add_links(destination, word, word, place, cwd, keeps=keeps)
        elif name == "ln" or name == "cp" and has(options, r"--(symbolic-)?link|-[A-Za-z]*[ls]"):
            source = word if word.startswith("/") else cwd and posixpath.join(cwd, word)
            plan.add_links(destination, word, source, place, cwd, keeps=keeps)   # a hard link is the same file; ln -sr finds the way to it
        elif keeps_links and plan.links:   # they take along a link that the command made
            path = plan.resolve(word, cwd)
            for start, path in plan.leads_to(path, False) if path else []:
                for taken, below, source, when in plan.links_in(path.rstrip("/")):
                    where = "itself" if word.endswith("/.") else place   # cp -r folder/. puts what is in it into the destination
                    plan.add_links(destination, taken, source, where, cwd, start + when, below, keeps)
    if name in ("cp", "mv") and has(options, r"--no-clobber|-[A-Za-z]*n"):
        # nothing that is there is overwritten (not for ln: its -n is something else)
        for word in sources if name == "mv" else []:
            plan.add("f", word, cwd)   # mv still takes the sources away
        return
    if name == "cp" and has(options, r"--archive|--preserve|-[A-Za-z]*[ap]"):
        plan.add("m", destination, cwd)   # owner and mode of the folder itself may change too
    if name == "mv":
        for word in sources:
            plan.add("f", word, cwd)
            plan.add_move(destination, word, cwd)
    replaces_link = r"--no-dereference|--no-target-directory|-[A-Za-z]*[nT]" if name == "ln" else r"--no-target-directory|-[A-Za-z]*T"
    if name in ("ln", "mv") and has(options, replaces_link) and not destination.endswith("/"):
        plan.add("l", destination, cwd)   # a link to a folder there is replaced itself, a real folder still takes the source in
    if as_itself:   # the destination itself; a folder only through what -T merges into it
        plan.add("N" if through else "n", destination, cwd)
        if name == "cp":   # -T merges the source into it
            for word in sources:
                plan.add_into("C", destination, word + "/.", cwd)
        return
    if name == "cp" and has(options, r"--parents|-[A-Za-z]*D"):
        plan.unclear = True   # the sources keep their folders below the destination
    plan.add("N" if through else "n", destination, cwd)
    for word in sources:
        plan.add_into("C" if through else "c", destination, word, cwd, place != "D")


def run(plan, words, cwd, depth):
    """One simple command; returns the folder the next one runs in (None: unknown)."""
    words = [w.translate(UNHIDE) for w in words]
    plan.earlier = bool(plan.lines) or plan.unclear
    if any("$(" in w or "`" in w for w in words):
        plan.unclear = True
    if words[:1] == ["command"] and words[1:2] in (["-v"], ["-V"]):
        return cwd
    words = strip_wrappers(words)
    if not words:
        return cwd
    name, args = posixpath.basename(words[0]), words[1:]
    if name == "sed" and any(SED_WRITES.search(a) for a in args):
        plan.unclear = True   # the script writes a file that no word of the command names as such
    if name == "cd":
        folder = args[-1] if args else ""
        if not folder or folder == "-" or re.search(r"[$`~]", folder) or not (cwd or folder.startswith("/")):
            return None
        return posixpath.join(cwd or "/", folder)
    if name in SHELLS and "-c" in args[:-1] and depth < 3:
        analyze(plan, args[args.index("-c") + 1].translate(SHOW), cwd, depth + 1)
    elif only_reads(name, args) or name in STATE:
        if name in ("mkdir", "mktemp", "mount", "umount"):
            plan.changed = plan.makes_files = True
            plan.gone += [""] if "mount" in name else []   # it may hide what is in any folder
    elif name in WRITERS:
        add_targets(plan, name, args, cwd)
        plan.changed = True
        plan.makes_files = plan.makes_files or name in ("cp", "dd", "install", "mv", "sed", "tee", "truncate")
    else:
        plan.unclear = True   # its words do not show what it changes: a script, setprop, find -delete, ...
    return cwd


def analyze(plan, command, cwd=None, depth=0):
    command = COMMENT.sub(lambda match: match[1] or "", command.replace("\\\n", ""))
    command = QUOTED.sub(lambda match: match[0].translate(HIDE), command)
    command = DESCRIPTOR.sub(r"\1", command)   # the 2 of 2>file is no word; the 123 of rm 123 >file is one
    lexer = shlex.shlex(command, posix=True, punctuation_chars=PUNCTUATION)
    lexer.whitespace = " \t\r"
    lexer.whitespace_split = True
    lexer.commenters = ""   # shlex would also cut a word at a "#" inside it
    tokens = []
    try:
        for token in lexer:
            tokens.append(token)
    except ValueError:   # quotes that do not close: what came before them still counts
        plan.unclear = True
    words, redirect, here_document, outer, branched = [], None, False, [], False
    start = cwd
    either = False  # a "||" in this list of commands: which of them ran is not known
    not_made = []   # the link of "ln ... ||": the command behind it runs when there is none
    for token in tokens + [";"]:
        if token and not token.strip(PUNCTUATION):
            for operator in OPERATORS.findall(token):
                if "<" in operator or ">" in operator:
                    redirect = operator
                    if operator == "<<":
                        here_document = plan.unclear = True
                    continue
                folder = run(plan, words, cwd, depth)   # the end of a command
                if words:
                    plan.links += not_made
                    if operator == "&&" and not either and "!" not in words:
                        plan.make_sure()
                    made, plan.new_links, plan.new_sure, plan.new_removed = plan.new_links, [], [], []
                    not_made = made if operator == "||" and plan.no_skip and plan.one_source and "!" not in words else []
                    plan.links += [] if not_made else made
                # behind "||" the list may go on in the next line
                either = operator == "||" or either and (operator in ("&&", "|") or operator == "\n" and not words)
                if operator not in ("&&", "|"):
                    plan.end_sure()
                # a cd runs the next command in its folder only after &&; elsewhere it may have failed or not run
                cwd = None if folder != cwd and (branched or operator != "&&") else folder
                if operator == "||" and cwd != start:
                    cwd = None   # after cd /s && x || y, y runs where cd failed: in the folder before
                branched = branched or operator in ("&&", "||") or bool(words) and words[0] in BRANCHES
                words, redirect = [], None
                if operator == "(":
                    outer.append(cwd)
                elif operator == ")" and outer:
                    cwd = outer.pop()
                elif operator == "\n" and here_document:
                    return   # its lines are no commands, and where they end is not looked for
        elif redirect:
            # not an input, not the word of a here-document, not a copy of a file descriptor (2>&1)
            if redirect not in ("<", "<<", "<<<", "<&") and not (redirect == ">&" and re.fullmatch(r"\d+|-", token)):
                plan.add("F", token, cwd)
                plan.makes_files = True
            redirect = None
        else:
            words.append(token)


def main():
    sys.stdout.reconfigure(errors="surrogateescape")
    plan = Plan()
    analyze(plan, sys.stdin.buffer.read().decode("utf-8", "surrogateescape"))
    print("unclear" if plan.unclear else "ok")
    for line in plan.lines:
        print(line)


if __name__ == "__main__":
    main()
