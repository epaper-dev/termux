#!/usr/bin/env bash
# Test: the plugins of Claude Code are brought up to date at the start of a session (PLUGIN_UPDATE, guest/bin/rootbridge-update --plugins).
#   1. rootbridge-update --plugins with a stub `claude` and real git repositories as marketplaces: what is updated, what is left alone, the
#      interval, a repository without news, failures
#   2. guest installer: the hook that starts it in the background, the config key, --plugin-update, an update of Rootbridge makes the plugins due
#   bash tests/test_plugin_update.sh
set -u

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
# shellcheck source=lib.sh
. "$ROOT/tests/lib.sh"
GUEST="$ROOT/guest/install-guest.sh"
make_tmp
export ROOTBRIDGE_GUEST_HOME=/home/tester

# ------------------------------------------------ 1. rootbridge-update
B="$T/bin"; H="$T/home"; STATE="$T/state"; LOG="$T/log"; CONFFILE="$T/conf"
mkdir -p "$B" "$H"
export GIT_CONFIG_GLOBAL="$T/gitconfig" GIT_CONFIG_NOSYSTEM=1
git config --global user.name t; git config --global user.email t@example.com
news() { git -C "$T/$1" commit -q --allow-empty -m news; }   # news <repository>: it gets a new commit
for r in one two; do git init -q "$T/$r"; news "$r"; done
git clone -q "$T/one" "$T/clone-one"; git clone -q "$T/two" "$T/clone-two"

cat > "$B/claude" <<'EOF2'
#!/bin/bash
case "$*" in
    "plugin list --json") [ -z "${STUB_LIST_FAIL:-}" ] || exit 1; cat "$STUB_PLUGINS"; exit 0 ;;
    "plugin marketplace list --json") cat "$STUB_MARKETS"; exit 0 ;;
esac
echo "$*" >> "$STUB_LOG"
case "$*" in
    "plugin marketplace update "*) [ ! -d "$STUB_T/clone-$4" ] || git -C "$STUB_T/clone-$4" pull -q || exit 1 ;;
    "${STUB_FAIL:-nothing}") echo "first line"; echo "it failed"; exit 1 ;;
esac
echo "first line"; echo "done: $*"
EOF2
chmod +x "$B/claude"
cat > "$T/plugins.json" <<'EOF2'
[{"id": "a@one", "scope": "managed", "enabled": true}, {"id": "b@one", "scope": "user", "enabled": true},
 {"id": "c@two", "scope": "user", "enabled": true}, {"id": "off@two", "scope": "user", "enabled": false},
 {"id": "p@two", "scope": "project", "enabled": true}, {"id": "s@synced", "scope": "synced", "enabled": true},
 {"id": "k@builtin", "scope": "user", "enabled": true}, {"id": "d@directory", "scope": "user", "enabled": true}]
EOF2
cat > "$T/markets.json" <<EOF2
[{"name": "one", "source": "git", "url": "$T/one", "installLocation": "$T/clone-one"},
 {"name": "two", "source": "git", "url": "$T/two", "installLocation": "$T/clone-two"},
 {"name": "unused", "source": "github", "repo": "example/unused", "installLocation": "$T/unused"}]
EOF2
count() { grep -c -- "$2" "$1"; }   # count <file> <text>: lines containing it
reset() { rm -rf "$STATE"; : > "$LOG"; printf '%s\n' "CLAUDE_UPDATE=off" "$@" > "$CONFFILE"; }
run() {   # run [VAR=value ...]: one run of rootbridge-update; its plugin commands are in $LOG
    : > "$LOG"
    env HOME="$H" PATH="$B:$PATH" ROOTBRIDGE_UPDATE_KEEP_PATH=1 ROOTBRIDGE_CONF="$CONFFILE" ROOTBRIDGE_STATE_DIR="$STATE" \
        ROOTBRIDGE_CLAUDE_BIN="$B/claude" STUB_LOG="$LOG" STUB_T="$T" STUB_PLUGINS="$T/plugins.json" STUB_MARKETS="$T/markets.json" "$@" \
        bash "$ROOT/guest/bin/rootbridge-update" ${MODE---plugins} > "$T/out" 2>&1
    RC=$?
    OUT="$STATE/plugin-update.log"
}
commands() { sed 's/^plugin //' "$LOG" | paste -sd'|'; }
due() { rm -f "$STATE/plugin-update-last-success"; }
stamp() { [ -s "$STATE/plugin-update-last-success" ] && echo ja || echo nein; }
ONE="update --scope managed a@one|update --scope user b@one"
TWO="update --scope user c@two"
BUILTIN="update --scope user d@directory"

reset "TOOL_CODEX=off"; run
check "erster Lauf: alle eingeschalteten, im eigenen Bereich" "$ONE|$TWO|$BUILTIN" "$(commands)"
check "erster Lauf: Exit 0, Stempel"                       "0 ja" "$RC $(stamp)"
check "erster Lauf: nur die letzte Zeile jeder Ausgabe"    "0 1" "$(count "$OUT" 'first line') $(count "$OUT" 'done: plugin update --scope managed a@one')"
run
check "zweiter Lauf: noch nicht fällig"                    "|1" "$(commands)|$(count "$T/out" 'übersprungen (PLUGIN_UPDATE=6h)')"
due; run
check "fällig, nichts Neues: keine Quelle wird neu geladen" "$ONE|$TWO|$BUILTIN|ja" "$(commands)|$(stamp)"
news two; due; run
check "fällig, eine Quelle hat Neues: nur sie wird neu geladen" "$ONE|marketplace update two|$TWO|$BUILTIN" "$(commands)"
due; run STUB_FAIL="plugin update --scope managed a@one"
check "ein Plugin scheitert: der Rest läuft"               "$ONE|$TWO|$BUILTIN" "$(commands)"
check "ein Plugin scheitert: Exit 0, kein Stempel, Meldung" "0 nein 1" "$RC $(stamp) $(count "$OUT" 'Nicht alle Plugins')"
run
check "nächster Start: noch einmal"                        "$ONE|$TWO|$BUILTIN|ja" "$(commands)|$(stamp)"
mv "$T/two" "$T/gone"; due; run
check "Quelle nicht erreichbar: der Rest läuft, kein Stempel" "$ONE|marketplace update two|$TWO|$BUILTIN|nein" "$(commands)|$(stamp)"
mv "$T/gone" "$T/two"
cp "$T/markets.json" "$T/all.json"; sed -i "s|\"$T/two\"|\"$T/private\"|" "$T/markets.json"; due; run; cp "$T/all.json" "$T/markets.json"
check "nur Claude Code erreicht die Quelle: es lädt sie"   "$ONE|marketplace update two|$TWO|$BUILTIN|ja" "$(commands)|$(stamp)"
due; run STUB_LIST_FAIL=1
check "Liste nicht lesbar: Exit 0, kein Stempel"           "|0 nein" "$(commands)|$RC $(stamp)"

reset "TOOL_CODEX=off"; MODE="" run
check "ohne --plugins: keine, der Start wartet nicht darauf" "" "$(commands)"
mkdir -p "$STATE"; ( flock 8; run; check "es läuft schon eins: kein zweites" "|0 nein" "$(commands)|$RC $(stamp)" ) 8>> "$STATE/plugin-update.lock"
reset "TOOL_CODEX=off" "PLUGIN_UPDATE=off"; run
check "PLUGIN_UPDATE=off: nichts"                          "|0" "$(commands)|$(wc -c < "$T/out" | tr -d ' ')"
reset "TOOL_CODEX=off" "TOOL_CLAUDE=off"; run
check "ohne Claude Code: nichts"                           "" "$(commands)"

# ------------------------------------------------ 2. guest installer
S="$T/stage"
ginstall() { bash "$GUEST" --root "$S" --autonomous no "$@" > "$T/guest.log" 2>&1; GRC=$?; }
gval() { sed -n "s/^$1=//p" "$S/etc/termux-rootbridge.conf"; }
ginstall
check "Gast: PLUGIN_UPDATE=6h"                             "0 6h" "$GRC $(gval PLUGIN_UPDATE)"
ginstall
hooks() { python3 -I -c 'import json, sys; [print(h["command"]) for e in json.load(open(sys.argv[1]))["hooks"].get("SessionStart", []) for h in e["hooks"]]' "$S/etc/claude-code/managed-settings.json"; }
check "Gast: genau ein Hook, auch nach dem zweiten Lauf"   1 "$(hooks | wc -l | tr -d ' ')"
# the command of the hook, with a program that takes its time: it comes back at once, and the program goes on without it
printf '#!/bin/bash\nsleep 2; echo "$*" > "%s/ran"\n' "$T" > "$T/slow"; chmod +x "$T/slow"
start="$(date +%s%N)"; sh -c "$(hooks | sed "s|/usr/local/bin/rootbridge-update|$T/slow|")"; took=$(( ($(date +%s%N) - start) / 1000000 ))
check "Hook: hält den Start nicht auf"                     "ja nein" "$([ "$took" -lt 1500 ] && echo ja || echo "$took ms") $([ -e "$T/ran" ] && echo ja || echo nein)"
for _ in $(seq 50); do [ -s "$T/ran" ] && break; sleep 0.2; done
check "Hook: das Update läuft im Hintergrund zu Ende"      --plugins "$(cat "$T/ran")"
state="$S/var/lib/termux-rootbridge"; mkdir -p "$state"; echo 1 > "$state/plugin-update-last-success"; echo 1 > "$state/codex-update-last-success"
ginstall --plugin-update daily
check "Gast --plugin-update daily: gespeichert"            daily "$(gval PLUGIN_UPDATE)"
check "Gast: danach sind nur die Plugins fällig"           codex-update-last-success "$(ls "$state")"
ginstall
check "Gast ohne Option: die Wahl bleibt"                  daily "$(gval PLUGIN_UPDATE)"
ginstall --plugin-update immer
check "Gast --plugin-update immer: abgelehnt"              2 "$GRC"
finish
