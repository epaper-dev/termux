#!/usr/bin/env bash
# Test: a phone without root. Termux always brings a `su`, a script that only looks for the real one: it must not count as root, and
# it is never started. The installer asks nothing that needs root and installs the rest; the daemon answers a root request at once,
# without a dialog; the commands name the way without root; the microphone comes through Android's own question.
# Nothing real is touched: fake HOME/PREFIX, stubs for am, termux-microphone-record, pulseaudio, pkg.
#   bash tests/test_noroot.sh
set -u

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
# shellcheck source=lib.sh
. "$ROOT/tests/lib.sh"
make_tmp

H="$T/home"; P="$T/prefix"; LOG="$T/calls.log"; CONF="$H/.config/termux-rootbridge/config"
mkdir -p "$H" "$P/bin" "$T/stubs" "$T/storage" "$T/real"
: > "$LOG"
# the su of Termux (termux-tools), with a line that tells when it was started
cat > "$P/bin/su" <<'EOF2'
#!/bin/bash
echo "su $*" >> "$STUB_LOG"
for p in $RB_SU_PATHS; do [ -x "$p" ] && exec "$p" "$@"; done
echo "No su program found on this device. Termux does not supply tools for rooting."
exit 1
EOF2
printf '#!/bin/bash\necho "am $*" >> "$STUB_LOG"\n' > "$T/stubs/am"
printf '#!/bin/bash\necho "dialog $*" >> "$STUB_LOG"\n' > "$T/stubs/ask"
printf '#!/bin/bash\n[ "$1" = has-session ] && [ -n "${STUB_SESSION:-}" ]\n' > "$T/stubs/tmux"
# without the file "granted" Termux:API asks (here the user allows it at once) and answers with its error
cat > "$T/stubs/termux-microphone-record" <<'EOF2'
#!/bin/bash
echo "mic $*" >> "$STUB_LOG"
if [ -e "$STUB_DIR/granted" ]; then echo '{"isRecording": false}'
else
    [ -n "${STUB_DENY:-}" ] || touch "$STUB_DIR/granted"
    echo '{"error": "Please grant the following permission to use this command: android.permission.RECORD_AUDIO"}'
fi
EOF2
for c in pulseaudio pactl pkg pgrep pkill termux-reload-settings; do printf '#!/bin/bash\nexit 1\n' > "$T/stubs/$c"; done
chmod +x "$P/bin/su" "$T/stubs"/*
ln -s "$(command -v bash)" "$P/bin/bash"   # what the installed scripts start with

envs=(env HOME="$H" PREFIX="$P" PATH="$T/stubs:$P/bin:$PATH" STUB_LOG="$LOG" STUB_DIR="$T" RB_SU_PATHS="$T/real/su" RB_ASK_CMD="$T/stubs/ask"
      BRIDGE_DIR="$H/.rootbridge" ROOTBRIDGE_ALLOW_GUEST=1 ROOTBRIDGE_FORCE_INTERACTIVE=1 RB_STORAGE_CHECK="$T/storage" RB_BACKUP_DIR="$T/backup")
inst() { : > "$LOG"; "${envs[@]}" bash "$ROOT/install.sh" --no-deps-check --no-guest --no-migrate --no-boot --no-extra-keys --no-colors "$@" \
             > "$T/out" 2>&1 < /dev/null; RC=$?; }
rb() { : > "$LOG"; "${envs[@]}" bash "$ROOT/termux/bin/rootbridge" "$@" > "$T/out" 2>&1 < /dev/null; RC=$?; }
said() { grep -c -- "$1" "$T/out"; }
called() { grep -c -- "$1" "$LOG"; }
have() {  # have <config line>: what rb_have_root says
    mkdir -p "${CONF%/*}"; printf '%s\n' "$1" > "$CONF"
    # shellcheck disable=SC2016
    "${envs[@]}" bash -c '. "$1/termux/lib/rootbridge-lib.sh"; rb_load_config; rb_have_root && echo ja || echo nein' _ "$ROOT"
}

# --- the detection
check "Nur das su-Skript von Termux: kein Root"          nein "$(have '')"
check "ROOT=on: Root, auch wenn keines zu sehen ist"     ja   "$(have PHONE_ROOT=on)"
check "ROOT=vielleicht: zählt nicht"                     nein "$(have PHONE_ROOT=vielleicht)"
printf '#!/bin/sh\n' > "$T/real/su"; chmod +x "$T/real/su"
check "Ein echtes su: Root"                              ja   "$(have '')"
check "ROOT=off: kein Root, trotz su"                    nein "$(have PHONE_ROOT=off)"
rm -f "$T/real/su" "$CONF"
check "Die Erkennung startet su nie"                     0    "$(called '^su')"

# --- the installer
inst --no-voice --no-speak
check "Installer ohne Root: läuft durch"                 0 "$RC"
check "Installer: sagt, was entfällt"                    1 "$(said 'Root: keins gefunden')"
check "Installer: keine Frage, die Root braucht"         "0 0 0 0" "$(said 'Phantom Process Killer von Android abschalten') $(said 'Seitentaste als Push') $(said 'Kabel-Headsets') $(said 'getrennt laufen lassen')"
check "Installer: su nie gestartet"                      0 "$(called '^su')"
check "Installer: die Trennung entfällt nicht (test_install_separation.sh)" 0 "$(said 'Es entfallen .*Trennung')"
# a config that comes from a phone with root
printf 'SEPARATION=on\nPHANTOM_KILLER=off\nSIDEKEY=on\nHEADSET=on\n' >> "$CONF"
inst --no-voice --no-speak
check "Konfig eines gerooteten Telefons: läuft durch, su nie gestartet, Wahl bleibt" "0 0 on" "$RC $(called '^su') $(sed -n 's/^SEPARATION=//p' "$CONF")"
inst --no-voice --no-speak --no-root
check "--no-root: gespeichert"                           "0 off" "$RC $(sed -n 's/^PHONE_ROOT=//p' "$CONF")"
echo claude > "${CONF%/*}/separation"
inst --no-voice --no-speak --no-root
check "--no-root mit laufender Trennung: abgelehnt"      "1 1" "$RC $(said 'erst bash install.sh --no-separation')"
rm -f "${CONF%/*}/separation"

printf 'VOICE=on\nHOMEKEY=on\n' > "$CONF"
inst --no-voice --no-speak
check "Spracheingabe aus: führt zum Zurücknehmen der Home-Taste" "0 1 1" "$RC $(said 'Assistenten-Rolle off') $(called '^am start -a android.settings.VOICE_INPUT_SETTINGS')"
inst --no-voice --no-speak
check "Spracheingabe aus, noch einmal: kein Hinweis mehr" "0 0" "$RC $(said 'Assistenten-Rolle')"
inst --voice --no-speak
check "Spracheingabe an: sagt, wie die Headset-Taste ohne Root geht" "0 1 0" "$RC $(said "^Headset-Taste: .*'Termux push to talk' und 'Immer'.*rootbridge voice headset") $(called '^su')"
check "Headset-Taste: ohne Antwort nicht gewählt, Android fragt nicht" "0" "$(called 'VOICE_SEARCH_HANDS_FREE')"
inst --voice --no-speak --headset
check "--headset ohne Root: gespeichert, fragt vor Androids Sprachsuche, kein Leser" "0 on 1 0 nein 0" \
    "$RC $(sed -n 's/^HEADSET=//p' "$CONF") $(said 'hört zu') $(called 'VOICE_SEARCH_HANDS_FREE') $([ -e "$P/bin/headset-ptt" ] && echo ja || echo nein) $(called '^su')"
inst --voice --no-speak
check "noch einmal: Android fragt nicht wieder"          "0 0" "$RC $(called 'VOICE_SEARCH_HANDS_FREE')"
rm -f "$T/granted"   # the installer has asked for the microphone; "voice grant" below asks anew

# --- the commands
printf 'SIDEKEY=on\n' > "$CONF"
rb status
check "status: Zeile zu Root, keine Tastenleser"         "0 1 0" "$RC $(said '^  Root: *keins gefunden') $(said 'sidekey-ptt')"
check "status: die Nummer aus VERSION, ohne getrennte Agenten keine Zeile zu Apps" "1 0" "$(said "^rootbridge $(cat "$ROOT/VERSION")\$") $(said 'Agenten-Apps')"
check "VERSION: drei Zahlen, und der Installer legt sie ab" "1 ja" \
    "$(grep -cxE '[0-9]+\.[0-9]+\.[0-9]+' "$ROOT/VERSION") $(cmp -s "$ROOT/VERSION" "$P/lib/termux-rootbridge/VERSION" && echo ja || echo nein)"
rb voice assistant on
check "voice assistant on: öffnet die Einstellungen"     "0 1" "$RC $(called '^am start -a android.settings.VOICE_INPUT_SETTINGS')"
: > "$LOG"; "${envs[@]}" bash "$ROOT/termux/bin/rootbridge" voice headset > "$T/out" 2>&1 <<< j
check "voice headset: nach dem Ja startet Androids Sprachsuche" 1 "$(called '^am start -a android.speech.action.VOICE_SEARCH_HANDS_FREE$')"
STUB_SESSION=1 rb voice headset
check "voice headset neben einer Sitzung: startet nichts, was mithört" "1 0 1" "$RC $(called 'VOICE_SEARCH_HANDS_FREE') $(said 'erst rootbridge stop')"
rb phantom-killer off
check "phantom-killer off: öffnet die Entwickleroptionen, schreibt keinen Merker" "0 1 nein" \
      "$RC $(called '^am start -a android.settings.APPLICATION_DEVELOPMENT_SETTINGS') $([ -e "${CONF%/*}/phantom-killer-off" ] && echo ja || echo nein)"
rb root-restore
check "root-restore: Meldung"                            "1 1" "$RC $(said 'kein Root auf diesem Telefon')"
rb agents-renew codex
check "agents-renew: hier ist nichts getrennt"           "1 1" "$RC $(said 'gibt es nichts zu erneuern')"
echo codex > "${CONF%/*}/separation"; rb agents-renew codex; rm -f "${CONF%/*}/separation"
check "agents-renew, getrennt, Root ist weg: Meldung"    "1 1" "$RC $(said 'kein Root auf diesem Telefon')"

# --- the separation in the apps of the agents (all of it: test_separation_apps.sh)
mkdir -p "$P/var/lib/proot-distro/containers/ubuntu/rootfs"
printf '#!/bin/bash\necho "am $*" >> "$STUB_LOG"; echo "Error: Activity class does not exist."\n' > "$T/stubs/am"
rb separation setup
check "separation setup ohne die Apps: fragt nach ihnen, kein su" "1 1 1 0" \
      "$RC $(said 'Keine App eines Agenten ist da') $(called '^am start -n dev.epaper.rootbridge.agent.claude/') $(called '^su')"
rb separation on
check "separation on ohne getrennten Gast: Fehler, kein su" "1 0" "$RC $(called '^su')"
rb separation off
check "separation off, nichts ist getrennt: Meldung"     "1 1 0" "$RC $(said 'laufen nicht getrennt') $(called '^su')"
printf '#!/bin/bash\necho "am $*" >> "$STUB_LOG"\n' > "$T/stubs/am"
rm -r "$P/var/lib/proot-distro"

# --- /speak off, typed in Claude Code: the daemon empties the input line, that needs no root
cat > "$T/tmux-claude" <<'EOF2'
#!/bin/bash
echo "tmux $*" >> "$STUB_LOG"
case "$1" in list-panes) echo "claude %1" ;; capture-pane) printf '─────\n❯ /speak off\n─────\n' ;; esac
EOF2
chmod +x "$T/tmux-claude"; mkdir -p "$H/.rootbridge"; printf '/speak off' > "$H/.rootbridge/prompt-clear"; : > "$LOG"
# shellcheck disable=SC2016
"${envs[@]}" RB_TMUX="$T/tmux-claude" bash -c '. "$1/termux/lib/rootbridge-lib.sh"; rb_load_config; rb_prompt_clear' _ "$ROOT"
check "/speak off: die Eingabezeile wird geleert, kein su" "1 0" "$(called '^tmux send-keys -t %1 C-u$') $(called '^su')"

# --- the microphone: Android's own question
grant() { : > "$LOG"; printf '\n' | "${envs[@]}" "$@" bash "$ROOT/termux/bin/rootbridge" voice grant ${GRANT_ARG:-} > "$T/out" 2>&1; }
grant
check "voice grant: Android fragt, dann ist die Berechtigung da" "2 1 0" "$(called '^mic -i') $(said 'Mikrofon-Berechtigung für Termux ist da') $(called '^su')"
rm -f "$T/granted"; grant env STUB_DENY=1
check "voice grant abgelehnt: nennt den Weg, kein su"    "1 0" "$(said 'Termux:API, Berechtigungen, Mikrofon') $(called '^su')"
printf '#!/bin/sh\n' > "$T/real/su"; chmod +x "$T/real/su"
grant env STUB_DENY=1
check "voice grant abgelehnt, mit Root: das Nein gilt, kein su" "1 0" "$(said 'voice grant --root') $(called '^su')"
GRANT_ARG=--root grant env STUB_DENY=1
check "voice grant --root: ohne Frage über Root"         "0 1" "$(called '^mic') $([ "$(called '^su')" -gt 0 ] && echo 1)"
rm -f "$T/real/su"

# --- conversations and work folders in the backup: through proot-distro, and not while a session runs
G="$P/var/lib/proot-distro/installed-rootfs/ubuntu"; mkdir -p "$G/root/.claude" "$G/root/work/app" "$T/proc/7"
printf 'prompts' > "$G/root/.claude/history.jsonl"; printf 'code' > "$G/root/work/app/main"; echo proot > "$T/proc/7/comm"
cat > "$T/stubs/proot-distro" <<'EOF2'
#!/bin/bash
echo "proot-distro $1 $2" >> "$STUB_LOG"
while [ "$1" != -- ]; do shift; done
RB_FILES_ROOT="$STUB_GUEST" exec python3 -I "$STUB_HELPER" "${@:5}"
EOF2
chmod +x "$T/stubs/proot-distro"
backup() { : > "$LOG"; "${envs[@]}" RB_PROC_DIR="$T/proc" BKPW=test STUB_GUEST="$G" STUB_HELPER="$ROOT/guest/lib/rootbridge-big-files.py" \
               bash "$ROOT/termux/bin/rootbridge" "$1" "$T/big" "${@:2}" > "$T/out" 2>&1 < /dev/null; RC=$?; }
backup backup --chats --work
check "backup --chats --work, eine Sitzung läuft: Fehler, nichts gesichert" "1 1 nein" "$RC $(said 'laufen noch Sitzungen') $([ -e "$T/big" ] && echo ja || echo nein)"
backup backup
check "backup ohne die Schalter: geht auch dann"         "0 ja nein" "$RC $([ -e "$T/big/k.enc" ] && echo ja) $([ -e "$T/big/work-claude.enc" ] && echo ja || echo nein)"
printf '#!/bin/bash\n[ "$1" != has-session ] || [ "${3%%-apt}" = "$3" ]\n' > "$T/stubs/tmux"; chmod +x "$T/stubs/tmux"
( sleep 2; rm "$T/proc/7/comm" ) &
: > "$LOG"; "${envs[@]}" RB_PROC_DIR="$T/proc" bash "$ROOT/termux/bin/rootbridge" stop > "$T/out" 2>&1 < /dev/null; RC=$?
check "stop ohne Root: wartet, bis die Sitzung zu ist, kein su" "0 0 weg 0" "$RC $(said 'noch eine Sitzung') $([ -e "$T/proc/7/comm" ] && echo da || echo weg) $(called '^su')"
wait
# a shell of the guest that is still open (the note that rootbridge shell made)
sleep 60 & OPEN=$!
mkdir -p "$H/.cache/rootbridge-shells" "$T/proc/$OPEN"; cp "/proc/$OPEN/stat" "$T/proc/$OPEN/stat"; echo proot > "$T/proc/$OPEN/comm"
sed 's/.*) //' "/proc/$OPEN/stat" | cut -d' ' -f20 > "$H/.cache/rootbridge-shells/$OPEN"
: > "$LOG"; "${envs[@]}" RB_PROC_DIR="$T/proc" bash "$ROOT/termux/bin/rootbridge" stop > "$T/out" 2>&1 < /dev/null; RC=$?
check "stop ohne Root: nennt eine offene Shell, wartet nicht auf sie, kein su" "0 1 0 ja 0" "$RC $(said 'Noch offen: 1 Fenster') $(said 'noch eine Sitzung') $(kill -0 "$OPEN" 2>/dev/null && echo ja || echo nein) $(called '^su')"
kill "$OPEN"; rm -r "$T/proc/$OPEN" "$H/.cache/rootbridge-shells"
rm "$T/stubs/tmux"
backup backup --chats --work
check "backup --chats --work ohne Root: Gespräche und Arbeitsordner sind dabei, kein su" "0 ja ja 0" \
    "$RC $([ -e "$T/big/chats-claude.enc" ] && echo ja) $([ -e "$T/big/work-claude.enc" ] && echo ja) $(called '^su')"
rm -rf "$G/root/work" "$G/root/.claude/history.jsonl"
backup restore --yes
check "restore ohne Root: beides ist wieder da"          "0 prompts code" "$RC $(cat "$G/root/.claude/history.jsonl") $(cat "$G/root/work/app/main")"
check "restore: die Sperre ist danach weg"               nein "$([ -e "$H/.cache/rootbridge-separation-running" ] && echo ja || echo nein)"

# --- a root request of an agent: answered at once, without a dialog
mkdir -p "$H/.rootbridge" "$T/tmp"; : > "$LOG"
"${envs[@]}" POLL_INTERVAL=0.1 TMPDIR="$T/tmp" bash "$ROOT/termux/bin/rootbridge-daemon" > "$T/daemon.out" 2>&1 & DPID=$!
trap 'kill "$DPID" 2>/dev/null; rm -rf "$T"' EXIT
timeout 20 "${envs[@]}" ROOTBRIDGE_DIR="$H/.rootbridge" bash "$ROOT/guest/bin/androidsu" id > "$T/out" 2>&1; RC=$?
check "Root-Anfrage: Code 127, kein Dialog, kein su"     "127 0 0" "$RC $(called '^dialog') $(called '^su')"
check "Root-Anfrage: die Antwort sagt es"                1 "$(said 'kein Android-Root')"
kill "$DPID" 2>/dev/null; wait "$DPID" 2>/dev/null

finish
