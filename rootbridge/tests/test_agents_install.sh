#!/usr/bin/env bash
# Test: `rootbridge agents-install DIR` installs the agent apps as Android root, after asking, and gives each the battery
# exception. Nothing real is touched: `su` runs the script it is given in a shell, `pm` and `cmd` are stubs that write a log
# line (pm reads the APK from its standard input, like the real one), the folder where root checks an APK is a fake one, fake
# HOME/PREFIX/BRIDGE_DIR.
#   bash tests/test_agents_install.sh
set -u

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
# shellcheck source=lib.sh
. "$ROOT/tests/lib.sh"

make_tmp
mkdir -p "$T/bin" "$T/lib/termux-rootbridge" "$T/stubs" "$T/home" "$T/prefix/bin" "$T/apks" "$T/stage"
sed "1s|^#!.*|#!$(command -v bash)|" "$ROOT/termux/bin/rootbridge" > "$T/bin/rootbridge"
cp "$ROOT/termux/lib/rootbridge-lib.sh" "$T/lib/termux-rootbridge/rootbridge-lib.sh"
cat > "$T/stubs/su" <<'STUB'
#!/bin/bash
# su -c <script>: runs the script (no root here); STUB_SWAP names a file that is swapped before it runs
[ "$1" = -c ] && shift
[ -z "${STUB_SWAP:-}" ] || printf swapped > "$STUB_SWAP"
bash -c "$1"; rc=$?
[ -z "${STUB_SU_RC:-}" ] || exit "$STUB_SU_RC"    # su that gives an error status although the script went through (seen on the A9)
exit "$rc"
STUB
cat > "$T/stubs/pm" <<'STUB'
#!/bin/bash
echo "pm $*" >> "$STUB_LOG"
case "$1" in
    install) wc -c >> "$STUB_LOG"; echo "${STUB_PM_INSTALL:-Success}"; [ "${STUB_PM_INSTALL:-Success}" = Success ] ;;
    list) [ -z "${STUB_NO_UID:-}" ] || exit 1; echo "package:${*: -1} uid:10${#STUB_LOG}" ;;
    path) case " ${STUB_INSTALLED:-} " in *" ${*: -1} "*) echo "package:/data/app/x/base.apk" ;; *) exit 1 ;; esac ;;
    uninstall) echo Success ;;
esac
STUB
cat > "$T/stubs/cmd" <<'STUB'
#!/bin/bash
echo "cmd $*" >> "$STUB_LOG"
[ -z "${STUB_NO_ADDED:-}" ] && echo "Added: ${*: -1}"
exit 0
STUB
chmod +x "$T/bin/rootbridge" "$T/stubs/su" "$T/stubs/pm" "$T/stubs/cmd"
export STUB_LOG="$T/stub.log" BRIDGE_DIR="$T/bridge"
: > "$STUB_LOG"
for n in claude codex; do printf 'apk-%s' "$n" > "$T/apks/rootbridge-agent-$n.apk"; done

rb() {   # rb <answer> <args...>: run the copied rootbridge, the answer goes to its question; exit code in $RC
    local answer="$1"; shift
    : > "$STUB_LOG"; rm -f "$BRIDGE_DIR/audit.log"
    printf '%s\n' "$answer" | env HOME="$T/home" PREFIX="$T/prefix" PATH="$T/stubs:$PATH" RB_AGENT_STAGE="$T/stage" \
        "$@" > "$T/out.txt" 2>&1
    RC=$?
}
calls() { grep -c "$1" "$STUB_LOG" || true; }
rbi() { local answer="$1"; shift; rb "$answer" bash "$T/bin/rootbridge" agents-install "$@"; }

# --- without a folder, or with a folder that has no app
rbi n
check "ohne Ordner: Fehler" 1 "$RC"
check "ohne Ordner: Aufruf wird genannt" 1 "$(grep -c 'Aufruf: rootbridge agents-install' "$T/out.txt")"
mkdir "$T/empty"
rbi j "$T/empty"
check "Ordner ohne App: Fehler" 1 "$RC"
check "Ordner ohne App: nichts installiert" 0 "$(calls '^pm install')"

# --- a name that is no plain name never reaches su
printf x > "$T/apks/rootbridge-agent-Evil;x.apk"
rbi j "$T/apks"
check "unsicherer Name: Fehler" 1 "$RC"
check "unsicherer Name: nichts installiert" 0 "$(calls '^pm install')"
rm "$T/apks/rootbridge-agent-Evil;x.apk"

# --- the shown checksum is shown, and a file swapped after the question is not installed
sha_claude="$(sha256sum "$T/apks/rootbridge-agent-claude.apk" | cut -d' ' -f1)"
rbi n "$T/apks"
check "die Prüfsumme steht in der Rückfrage" 1 "$(grep -c "^  $sha_claude  rootbridge-agent-claude.apk" "$T/out.txt")"
rb j env STUB_SWAP="$T/apks/rootbridge-agent-claude.apk" bash "$T/bin/rootbridge" agents-install "$T/apks"
check "getauschte Datei: Fehler" 1 "$RC"
check "getauschte Datei: Grund steht in der Ausgabe" 1 "$(grep -c 'seit der Rückfrage geändert' "$T/out.txt")"
check "getauschte Datei: nichts installiert" 0 "$(calls '^pm install')"
check "getauschte Datei: der Zwischenordner ist leer geräumt" 0 "$(find "$T/stage" -mindepth 1 | wc -l)"
printf 'apk-claude' > "$T/apks/rootbridge-agent-claude.apk"

check "Ordner im Temp-Ordner: keine Warnung vor dem gemeinsamen Speicher" 0 "$(grep -c 'gemeinsamen Speicher' "$T/out.txt")"

# --- no: nothing happens
rbi n "$T/apks"
check "Antwort nein: Exit 0" 0 "$RC"
check "Antwort nein: nichts installiert" 0 "$(calls '^pm install')"
check "Antwort nein: sagt es" 1 "$(grep -c 'Nichts geändert' "$T/out.txt")"

# --- yes: both apps, each with the battery exception, and the user number is shown
rbi j "$T/apks"
check "Antwort ja: Exit 0" 0 "$RC"
check "Installation von claude (Größe 10 Byte)" 1 "$(calls "^pm install -r -S 10\$")"
check "Installation von codex (Größe 9 Byte)" 1 "$(calls "^pm install -r -S 9\$")"
check "pm bekam beide Dateien über die Standardeingabe" "10 9" "$(grep -E '^(10|9)$' "$STUB_LOG" | tr '\n' ' ' | sed 's/ $//')"
check "Akku-Ausnahme für claude" 1 "$(calls '^cmd deviceidle whitelist +dev.epaper.rootbridge.agent.claude$')"
check "Akku-Ausnahme für codex" 1 "$(calls '^cmd deviceidle whitelist +dev.epaper.rootbridge.agent.codex$')"
check "Benutzernummer wird gezeigt" 2 "$(grep -c 'installiert, Benutzernummer 10' "$T/out.txt")"
check "kein Hinweis auf eine fehlende Akku-Ausnahme" 0 "$(grep -c ACHTUNG "$T/out.txt")"
check "der Zwischenordner von Root ist leer geräumt" 0 "$(find "$T/stage" -mindepth 1 | wc -l)"
check "Audit-Zeilen" 2 "$(grep -c 'AGENTS-INSTALL.0' "$BRIDGE_DIR/audit.log")"

# --- the exception is not confirmed: the user is told
rb j env STUB_NO_ADDED=1 bash "$T/bin/rootbridge" agents-install "$T/apks"
check "ohne bestätigte Ausnahme: Exit 0" 0 "$RC"
check "ohne bestätigte Ausnahme: Hinweis" 2 "$(grep -c ACHTUNG "$T/out.txt")"

# --- pm refuses (e.g. another signature): stop, say why, no exception for an app that is not there
rb j env STUB_PM_INSTALL="Failure [INSTALL_FAILED_UPDATE_INCOMPATIBLE]" bash "$T/bin/rootbridge" agents-install "$T/apks"
check "pm lehnt ab: Fehler" 1 "$RC"
check "pm lehnt ab: Grund steht in der Ausgabe" 1 "$(grep -c 'INSTALL_FAILED_UPDATE_INCOMPATIBLE' "$T/out.txt")"
check "pm lehnt ab: keine Akku-Ausnahme" 0 "$(calls '^cmd deviceidle')"
check "pm lehnt ab: Audit mit Fehlercode" 1 "$(grep -c 'AGENTS-INSTALL.1' "$BRIDGE_DIR/audit.log")"

# --- an app that is there already stays (no install, no exception); the other one is installed; --yes asks nothing
rb "" env STUB_INSTALLED="dev.epaper.rootbridge.agent.claude" bash "$T/bin/rootbridge" agents-install --yes "$T/apks"
check "--yes, claude da: Exit 0, keine Rückfrage" "0 0" "$RC $(grep -c 'Jetzt installieren' "$T/out.txt")"
check "--yes, claude da: nur codex installiert (Größe 9 Byte)" "1 1" "$(calls '^pm install') $(calls "^pm install -r -S 9\$")"
check "--yes, claude da: sagt es, die Akku-Ausnahme für beide (auch für die schon vorhandene App)" "1 2 0" "$(grep -c 'claude: bereits installiert' "$T/out.txt") $(calls '^cmd deviceidle') $(grep -c ACHTUNG "$T/out.txt")"
rb "" env STUB_INSTALLED="dev.epaper.rootbridge.agent.claude" STUB_NO_ADDED=1 bash "$T/bin/rootbridge" agents-install --yes "$T/apks"
check "--yes, claude da, Ausnahme nicht bestätigt: Hinweis für beide Apps" 2 "$(grep -c ACHTUNG "$T/out.txt")"
rb "" env STUB_INSTALLED="dev.epaper.rootbridge.agent.claude" STUB_SU_RC=1 bash "$T/bin/rootbridge" agents-install --yes "$T/apks"
check "su mit Fehlerstatus, das Skript lief durch (letzte Zeile gemeldet): zählt als erledigt, nichts Fremdes in der Ausgabe" "0 1 0" "$RC $(grep -c 'claude: bereits installiert' "$T/out.txt") $(grep -c 'RB-FERTIG' "$T/out.txt")"
rb "" env STUB_PM_INSTALL=Failure STUB_SU_RC=0 bash "$T/bin/rootbridge" agents-install --yes "$T/apks"
check "Installation scheitert: Fehler auch ohne Fehlerstatus von su" "1" "$RC"
rb "" env STUB_NO_UID=1 bash "$T/bin/rootbridge" agents-install --yes "$T/apks"
check "installiert, aber die Benutzernummer ist nicht abfragbar: Fehler, kein Erfolg gemeldet" "1 0" "$RC $(grep -c 'codex: installiert' "$T/out.txt")"

check "--yes: die Prüfsummen stehen trotzdem da" 1 "$(grep -c "^  $sha_claude  rootbridge-agent-claude.apk" "$T/out.txt")"
check "Notiz der Apps: beide Namen" "claude codex" "$(sort "$T/home/.config/termux-rootbridge/agent-apps" 2>/dev/null | paste -sd' ')"

# --- agents-uninstall: asks, refuses an agent that runs separated, removes the apps, forgets the names
rbu() { local answer="$1"; shift; rb "$answer" bash "$T/bin/rootbridge" agents-uninstall "$@"; }
rbu j
check "agents-uninstall ohne Name: Aufruf" "1 1" "$RC $(grep -c 'Aufruf: rootbridge agents-uninstall' "$T/out.txt")"
rbu n codex
check "agents-uninstall, nein: nichts entfernt" "0 0" "$RC $(calls '^pm uninstall')"
rb j env STUB_INSTALLED="dev.epaper.rootbridge.agent.codex" bash "$T/bin/rootbridge" agents-uninstall codex
check "agents-uninstall codex: entfernt, mit Ausnahme zurück" "0 1 1" "$RC $(calls '^pm uninstall dev.epaper.rootbridge.agent.codex$') $(calls '^cmd deviceidle whitelist -dev.epaper.rootbridge.agent.codex$')"
check "agents-uninstall codex: nur claude steht noch in der Notiz" "claude" "$(paste -sd' ' "$T/home/.config/termux-rootbridge/agent-apps")"
mkdir -p "$T/home/.config/termux-rootbridge"; printf 'claude
' > "$T/home/.config/termux-rootbridge/separation"
rbu j --all
check "agents-uninstall --all, claude getrennt: abgelehnt, nichts entfernt" "1 0 1" "$RC $(calls '^pm uninstall') $(grep -c 'claude läuft noch getrennt' "$T/out.txt")"
rm -f "$T/home/.config/termux-rootbridge/separation"
rb j env STUB_INSTALLED="dev.epaper.rootbridge.agent.claude dev.epaper.rootbridge.agent.codex dev.epaper.rootbridge.agent.opencode" bash "$T/bin/rootbridge" agents-uninstall --all
check "agents-uninstall --all: alle drei versucht, Notiz weg" "0 3 nein" "$RC $(calls '^pm uninstall') $([ -e "$T/home/.config/termux-rootbridge/agent-apps" ] && echo ja || echo nein)"
rbu j nonsense
check "agents-uninstall mit Unsinn: Aufruf" "1" "$RC"

finish
