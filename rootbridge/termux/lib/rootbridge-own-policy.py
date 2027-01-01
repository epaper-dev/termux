#!/usr/bin/env python3
"""rootbridge-own-policy.py <guest> <templates>: prints what the managed settings of Claude Code and Codex in that guest hold beside the entries of Rootbridge,
one line for each. In an app of an agent these settings are the ones of the app (agents-apk/make-guest-files.sh): your own ones would not count
there, so without root a separated agent does not start while there are any (app_own_policy in ../bin/rootbridge)."""
import glob
import json
import os
import re
import sys

CLAUDE, CODEX = "etc/claude-code", "etc/codex"
SKILLS = "/etc/claude-code/.claude"
SPEAK = SKILLS + "/skills/speak/SKILL.md"
BLOCK = re.compile(r"^# >>> termux-rootbridge >>>\n(.*?)^# <<< termux-rootbridge <<<$", re.M | re.S)


def templates(pattern):
    """The templates that guest/install-guest.sh fills in; the installer lays them beside this program."""
    texts = []
    for path in glob.glob(os.path.join(TEMPLATES, pattern)):
        with open(path, encoding="utf-8") as fh:
            texts.append(fh.read().replace("@PYTHON@", "/usr/bin/python3").replace("@LIBDIR@", "/usr/local/lib/termux-rootbridge"))
    if not texts:
        sys.exit("Die Vorlagen %s fehlen in %s (install.sh noch einmal ausführen)" % (pattern, TEMPLATES))
    return texts


def own_settings(text):
    """The names of the entries in managed-settings.json that do not stand in a template in just this way."""
    ours = [json.loads(template) for template in templates("managed-settings*.template.json")]
    own = []
    for key, value in json.loads(text).items():
        if key == "hooks":
            own += ["hooks." + event for event, entries in value.items()
                    if not all(any(entry in template["hooks"].get(event, []) for template in ours if "hooks" in template) for entry in entries)]
        elif key in ("enabledPlugins", "extraKnownMarketplaces"):
            own += [key + "." + name for name, setting in value.items()
                    if not any(name in template.get(key, {}) and template[key][name] == setting for template in ours)]
        elif key == "appendPlugins":
            own += [key + "." + name for name in value if not any(name in template.get(key, []) for template in ours)]
        else:
            own.append(key)
    return own


def own_requirements(text):
    """The lines of requirements.toml outside our block that are no comments, and the block when it is not the one of the template. Only their
    numbers: a command there can hold a token."""
    outside = BLOCK.sub(lambda block: "\n" * block[0].count("\n"), text)
    own = ["Zeile %d" % number for number, line in enumerate(outside.split("\n"), 1) if line.strip() and not line.strip().startswith("#")]
    if any(block != templates("codex-requirements.template.toml")[0] for block in BLOCK.findall(text)):
        own.append("der Block von Rootbridge ist geändert")
    return own


def own_skills(guest):
    """What lies in the folder of the managed skills beside /speak of the installer (drop_speak_skill in install-guest.sh knows it by the same mark)."""
    for folder, folders, files in os.walk(guest + SKILLS):
        for found in files + [name for name in folders if os.path.islink(os.path.join(folder, name))]:
            at = os.path.join(folder, found)[len(guest):]
            if os.path.islink(guest + at) or not (at.startswith(SPEAK + ".bak") or at == SPEAK and marked(guest + at)):
                yield at


def marked(path):
    with open(path, "rb") as fh:
        return b"termux-rootbridge" in fh.read()


def own_policy(guest):
    for folder, name, entries in ((CLAUDE, "managed-settings.json", own_settings), (CODEX, "requirements.toml", own_requirements)):
        path = os.path.join(guest, folder)
        if os.path.islink(path):
            yield "/%s (ein Link)" % folder
            continue
        for found in sorted(os.listdir(path)) if os.path.isdir(path) else ():
            at = "/%s/%s" % (folder, found)
            if found.startswith(name + ".bak"):     # of the installer
                continue
            if at == SKILLS and not os.path.islink(guest + at):
                yield from own_skills(guest)
                continue
            if found != name:
                yield at
                continue
            try:
                if os.path.islink(guest + at):      # it leads to a place in the guest, not here
                    raise ValueError("ein Link")
                with open(guest + at, encoding="utf-8") as fh:
                    for entry in entries(fh.read()):
                        yield "%s: %s" % (at, entry)
            except (OSError, ValueError, AttributeError, TypeError) as e:
                yield "%s ist nicht lesbar (%s)" % (at, e)


if __name__ == "__main__":
    if len(sys.argv) != 3:
        sys.exit("Aufruf: rootbridge-own-policy.py <Gast> <Ordner der Vorlagen>")
    TEMPLATES = sys.argv[2]
    for line in own_policy(sys.argv[1]):
        print(line)
