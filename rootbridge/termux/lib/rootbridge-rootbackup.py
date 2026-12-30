#!/usr/bin/env python3
"""rootbridge-rootbackup.py - which files a root command changes, as far as its text says: rootbridge-daemon has them saved
before it runs the command (rootbridge-rootbackup.sh).

stdin: the command. stdout: "ok", or "unclear" (more may change than the lines below say: a script, a variable, a
program it does not know, a write through a link that the command makes itself: before it runs, that path leads to
another file, ...), then one line "<kind> <path>" each, the path possibly a shell pattern:
  f  the content            n  the content, unless it is a folder (the destination of cp, mv, ln)
  l  the link itself, only if it is one (the destination of ln -n or -T and of mv -T: it replaces the link, not what it points to)
  c  "<folder> TAB <source>": what has the name of the source in such a destination (the dialog does not name it)
  m  owner and mode         r  owner and mode of everything below
  v  "<destination> TAB <source>": mv; it writes through a link there only when it has to copy
F, N, C: the same, and the command writes through a link there, so what that points to is saved too.
It reads the text only: what a program does that the command runs is not seen.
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
OPERATORS = re.compile(r"&>>|&>|>>|>\||>&|<<<|<<|<>|<&|>|<|&&|\|\||[;&|()\n]")


class Plan:
    def __init__(self):
        self.unclear = False
        self.lines = []
        self.links = []        # the links that the commands before the one that is read may have made, also the hard ones
        self.new_links = []    # those of the one that is read: they count from the next one on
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
        if line not in self.lines:
            self.lines.append(line)

    def add(self, kind, word, cwd):
        """One word of the command that names a file."""
        path = self.resolve(word, cwd)
        if path:
            self.note(kind + " " + path)
            self.look_for_links(path, kind not in "fln")

    def look_for_links(self, path, follows):
        """unclear when path leads through a link that the command made: one of its folders, or (follows) the path itself."""
        parts = path.split("/")
        for end in range(2, len(parts) + (1 if follows else 0)):
            if self.is_link("/".join(parts[:end])):
                self.unclear = True

    def is_link(self, path):
        """The command may have made a link with this name; both may be patterns."""
        return any(path == link or path.count("/") == link.count("/")
                   and (fnmatch.fnmatchcase(path, link) or fnmatch.fnmatchcase(link, path)) for link in self.links)

    def add_links(self, destination, sources, folder, cwd):
        """The links that ln makes, or that mv and cp take along: what has the name of a source in destination, and destination
        itself (folder: it surely is one)."""
        destination = self.resolve(destination, cwd)
        if destination:
            names = [posixpath.basename(source.rstrip("/")).translate(LITERAL) for source in sources]
            self.new_links += [destination.rstrip("/") + "/" + name for name in names] + ([] if folder else [destination])

    def add_move(self, destination, source, cwd):
        """One source of mv and where it goes."""
        source, destination = self.resolve(source, cwd), self.resolve(destination, cwd)
        if source and destination:
            self.note("v " + destination + "\t" + source)
            self.look_for_links(destination, True)

    def add_into(self, kind, folder, source, cwd):
        """A source of cp, mv, ln: what has its name (or, for a pattern, the names it matches) in folder."""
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
            self.note(kind + " " + folder.rstrip("/") + "\t" + source)
            self.look_for_links(folder.rstrip("/") + "/" + posixpath.basename(source), kind == "C")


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
            folder = re.sub(r"^(--target-directory=?|-[^-gmoS]*?t)", "", word) or next(words, "")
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
    links = sources
    if name != "ln" and not (name == "cp" and has(options, r"--(symbolic-)?link|-[A-Za-z]*[ls]")):
        links = [word for word in sources if plan.links and plan.is_link(plan.resolve(word, cwd) or "")]
    if links:
        is_folder = folder is not None or len(sources) > 1 or destination == "." or destination.endswith("/")
        plan.add_links(destination, links, is_folder, cwd)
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
    if has(options, r"--no-target-directory|-[A-Za-z]*T"):   # the destination itself; a folder only through what -T merges into it
        plan.add("N" if through else "n", destination, cwd)
        if name == "cp":   # -T merges the source into it
            for word in sources:
                plan.add_into("C", destination, word + "/.", cwd)
        return
    if name == "cp" and has(options, r"--parents|-[A-Za-z]*D"):
        plan.unclear = True   # the sources keep their folders below the destination
    plan.add("N" if through else "n", destination, cwd)
    for word in sources:
        plan.add_into("C" if through else "c", destination, word, cwd)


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
        pass
    elif name in WRITERS:
        add_targets(plan, name, args, cwd)
        plan.links += plan.new_links
        plan.new_links = []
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
    for token in tokens + [";"]:
        if token and not token.strip(PUNCTUATION):
            for operator in OPERATORS.findall(token):
                if "<" in operator or ">" in operator:
                    redirect = operator
                    if operator == "<<":
                        here_document = plan.unclear = True
                    continue
                folder = run(plan, words, cwd, depth)   # the end of a command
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
