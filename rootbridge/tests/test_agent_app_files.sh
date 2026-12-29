#!/usr/bin/env bash
# Test: the hooks, settings and programs that lie in the apps of the agents (agents-apk/make-guest-files.sh): they are the ones that
# install-guest.sh installs, there is one file of settings for each combination of the switches, and nothing protected is left out.
#   bash tests/test_agent_app_files.sh
set -u

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
# shellcheck source=lib.sh
. "$ROOT/tests/lib.sh"

make_tmp
L="$T/lib"; mkdir "$L"
bash "$ROOT/agents-apk/make-guest-files.sh" "$L" > "$T/out.txt" 2>&1
check "Die Dateien entstehen"                       0 "$?"
INDEX="$L/librbfiles.so"
check "Jede Datei der Liste ist da, keine zu viel"  "$(find "$L" -type f ! -name librbfiles.so -printf '%f\n' | sort | paste -sd' ')" "$(cut -d' ' -f1 "$INDEX" | sort | paste -sd' ')"
check "Android packt sie aus: lib*.so"              0 "$(find "$L" -type f -printf '%f\n' | grep -cvE '^lib[A-Za-z0-9._-]+[.]so$')"
check "Kein Pfad zweimal für einen Start"           "" "$(grep -- ' -$' "$INDEX" | cut -d' ' -f2 | sort | uniq -d)"

# file <path in the guest> [variant]: its file in the app
file() { echo "$L/$(awk -v p="$1" -v v="${2:--}" '$2 == p && $3 == v {print $1}' "$INDEX")"; }
# hooks <variant>: which parts of the settings are there
hooks() {
    python3 -I - "$(file /etc/claude-code/managed-settings.json "$1")" <<'PY'
import json, sys
text = open(sys.argv[1]).read()
parts = {"hook": "rootbridge-hook.py", "codex": "codex@openai-codex", "review": "codex-precommit-review.py", "mods": "automode@automode", "speak": "speak.py --hook"}
json.loads(text)
print(*(name for name, mark in parts.items() if mark in text), "/usr/bin/python3" if "/usr/bin/python3 -I /usr/local/lib/termux-rootbridge/" in text else "")
PY
}
check "Zwölf Fassungen der Einstellungen"           12 "$(grep -c ' settings[a-z-]*$' "$INDEX")"
for codex in "" -codex-review -review; do for mods in "" -mods; do for speak in "" -speak; do
    v="settings$codex$mods$speak"
    want="hook $(echo "${codex//-/ }${mods//-/ }${speak//-/ }" | xargs) /usr/bin/python3"
    check "$v: genau diese Teile"                   "$(echo "$want" | xargs)" "$(hooks "$v" | xargs)"
done; done; done

check "Der Hook ist der aus dem Repository"         "$(tail -n +2 "$ROOT/guest/claude/rootbridge-hook.py" | sha256sum)" \
      "$(tail -n +2 "$(file /usr/local/lib/termux-rootbridge/rootbridge-hook.py)" | sha256sum)"
check "Codex: seine Hooks"                          2 "$(grep -c 'command = "/usr/bin/python3 -I /usr/local/lib/termux-rootbridge/rootbridge-hook.py"' "$(file /etc/codex/requirements.toml)")"
check "Der Befehl /speak"                          "$(sha256sum < "$ROOT/guest/claude/speak-skill.md")" "$(sha256sum < "$(file /etc/claude-code/.claude/skills/speak/SKILL.md)")"
check "Die Sprache"                                 "de en" "$(cat "$(file /usr/local/lib/termux-rootbridge/language language-de)" "$(file /usr/local/lib/termux-rootbridge/language language-en)" | paste -sd' ')"

# what root protects is in the apps too, but for the configuration, which comes with each start
missing=""
for path in $(sed -n '/^builtin="/,/"$/p' "$ROOT/termux/lib/rootbridge-protect.sh" | sed 's/^builtin="//; s/"$//'); do
    [ "$path" != /etc/termux-rootbridge.conf ] || continue
    cut -d' ' -f2 "$INDEX" | grep -qE "^$path(/|\$)" || missing+=" $path"
done
check "Alles, was Root schützt, liegt in der App"   "" "$missing"
finish
