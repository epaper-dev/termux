#!/usr/bin/env bash
# Test: voice dictation for Claude Code (/voice) and the side key as push to talk.
#   - rootbridge-lib.sh: VOICE (default on) and SIDEKEY (default off), only on|off
#   - `rootbridge voice start|stop|status|grant`: PulseAudio, the microphone source, Android's permission (su is a stub)
#   - `rootbridge attach|start` start PulseAudio (VOICE=on) and the key readers (SIDEKEY=on, HEADSET=on)
#   - install.sh: --voice / --no-voice / --sidekey / --no-sidekey, the stored choice, ~/.config/pulse/default.pa (ours, a user's own
#     file stays, updates keep a backup), sidekey-ptt and headset-ptt with the Termux python shebang, pkg install pulseaudio, the microphone
#     permission only on a terminal, --voice handed to the guest
#   - install-guest.sh: keybindings.json (meta+k = voice:pushToTalk) and "voice" in settings.json, never over a choice of the user
#   - setup-guest.sh: sox only with Claude Code and voice; uninstall.sh removes the key readers and our default.pa only
# Nothing real is touched: pulseaudio, pactl, su, pkg, tmux and proot-distro are stubs, HOME/PREFIX/guest root are temp dirs.
#   bash tests/test_voice.sh
# shellcheck disable=SC1090  # the library is sourced from a variable on purpose
set -u

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
# shellcheck source=lib.sh
. "$ROOT/tests/lib.sh"
LIB="$ROOT/termux/lib/rootbridge-lib.sh"
RBSRC="$ROOT/termux/bin/rootbridge"
INSTALL="$ROOT/install.sh"
UNINSTALL="$ROOT/uninstall.sh"
GUEST="$ROOT/guest/install-guest.sh"
SETUP="$ROOT/guest/setup-guest.sh"

T="$(mktemp -d)"
# the stand-in PulseAudio servers (sleep processes of this test) end with it
trap 'kill "$(cat "$T/bridge/.lock/pid" 2>/dev/null)" $(cat "$T/state/pa.servers" 2>/dev/null) 2>/dev/null; rm -rf "$T"' EXIT

has() { [ -e "$1" ] && echo ja || echo nein; }
baks() { compgen -G "$1" | wc -l | tr -d ' '; }   # how many files match the glob
count() { grep -c -- "$2" "$1" 2>/dev/null || true; }

# =========================================================================== 1. the library
CONF="$T/lib.conf"
libget() { ( ROOTBRIDGE_CONFIG="$CONF" . "$LIB"; rb_load_config; eval "printf '%s' \"\$$1\"" ); }
: > "$CONF"
check "Lib: VOICE ist standardmäßig on"                    on "$(libget VOICE)"
check "Lib: SIDEKEY ist standardmäßig off"                 off "$(libget SIDEKEY)"
printf 'VOICE=off\nSIDEKEY=on\n' > "$CONF"
check "Lib: VOICE=off wird gelesen"                        off "$(libget VOICE)"
check "Lib: SIDEKEY=on wird gelesen"                       on "$(libget SIDEKEY)"
printf 'VOICE=maybe\nSIDEKEY=1\n' > "$CONF"
check "Lib: ungültiger Wert für VOICE wird ignoriert"      on "$(libget VOICE)"
check "Lib: ungültiger Wert für SIDEKEY wird ignoriert"    off "$(libget SIDEKEY)"
: > "$CONF"
check "Lib: HEADSET ist offen, HOMEKEY standardmäßig off"  " off" "$(libget HEADSET) $(libget HOMEKEY)"
printf 'HEADSET=on\nHOMEKEY=on\n' > "$CONF"
check "Lib: HEADSET=on und HOMEKEY=on werden gelesen"      "on on" "$(libget HEADSET) $(libget HOMEKEY)"

# =========================================================================== 2. rootbridge voice
mkdir -p "$T/bin" "$T/lib/termux-rootbridge" "$T/stubs" "$T/vstubs" "$T/home/.config/termux-rootbridge" "$T/prefix/bin"
sed "1s|^#!.*|#!$(command -v bash)|" "$RBSRC" > "$T/bin/rootbridge"
cp "$LIB" "$T/lib/termux-rootbridge/rootbridge-lib.sh"
cat > "$T/bin/rootbridge-daemon" <<'EOF'
#!/bin/bash
echo "daemon-start" >> "$STUB_LOG"
mkdir -p "$BRIDGE_DIR/.lock"
echo $$ > "$BRIDGE_DIR/.lock/pid"
touch "$BRIDGE_DIR/.alive"
sleep 60
EOF
cat > "$T/stubs/tmux" <<'EOF'
#!/bin/bash
echo "tmux $*" >> "$STUB_LOG"
[ "$1" = has-session ] && exit "${STUB_HAS_SESSION:-1}"
exit 0
EOF
printf '#!/bin/bash\necho "proot-distro $*" >> "$STUB_LOG"\nexit 0\n' > "$T/stubs/proot-distro"
# PulseAudio as a state machine in files. Every server is a real process of this test (a sleep), its pid a line
# in $T/state/pa.servers: rootbridge ends servers by pid with kill, so they must be ours and nothing else. pa.running holds the
# pid of the server --check knows (through its pid file). pgrep -x pulseaudio lists the living ones and writes their status into
# the fake /proc (RB_PROC_DIR): TracerPid 0 (a server of Termux), or 4242 for the pids in pa.guest (a server in a proot guest).
# pa.stubborn: pids that pgrep lists although they do not exist (a server that does not end). The source exists once it was
# loaded with the permission ($T/perm).
# (not a copy of sleep named pulseaudio: a multicall coreutils binary does not run under another name)
mkdir -p "$T/proc"
cat > "$T/vstubs/pulseaudio" <<'EOF'
#!/bin/bash
echo "pulseaudio $*" >> "$STUB_LOG"
case "$1" in
    --check) [ -s "$STUB_STATE/pa.running" ] && kill -0 "$(cat "$STUB_STATE/pa.running")" 2>/dev/null ;;
    --start) [ -z "${STUB_PA_START_FAIL:-}" ] || exit 1
             "$STUB_FAKEPA" 600 > /dev/null 2>&1 &
             echo $! >> "$STUB_STATE/pa.servers"; echo $! > "$STUB_STATE/pa.running"
             # our default.pa for reading aloud only has no source: a server started that way has none
             [ -e "$STUB_STATE/perm" ] && [ "$*" = "${*/--disallow-module-loading/}" ] && touch "$STUB_STATE/source"; exit 0 ;;
    --kill) [ -s "$STUB_STATE/pa.running" ] || exit 1
            kill "$(cat "$STUB_STATE/pa.running")" 2>/dev/null; rm -f "$STUB_STATE/pa.running" "$STUB_STATE/source"; exit 0 ;;
esac
EOF
printf '#!/bin/bash\necho "pkill $*" >> "$STUB_LOG"\nexit 1\n' > "$T/vstubs/pkill"
cat > "$T/vstubs/pactl" <<'EOF'
#!/bin/bash
echo "pactl $*" >> "$STUB_LOG"
# a server that hangs: pactl waits (STUB_HANG: every server, pa.hangs: the one with that pid)
if [ -n "${STUB_HANG:-}" ] || [ "$(cat "$STUB_STATE/pa.hangs" 2>/dev/null)" = "$(cat "$STUB_STATE/pa.running" 2>/dev/null || echo -)" ]; then exec sleep 60; fi
case "$1 $2" in
    "list short") [ -z "${STUB_LIST_FAIL:-}" ] || exit 1; [ -e "$STUB_STATE/source" ] && printf '1\tOpenSL_ES_source\tmodule-sles-source.c\ts16le 2ch 44100Hz\tIDLE\n'; exit 0 ;;
    "unload-module module-sles-source") rm -f "$STUB_STATE/source" ;;
    "load-module module-sles-source") [ -z "${STUB_HANG_LOAD:-}" ] || { cp "$STUB_STATE/pa.running" "$STUB_STATE/pa.hangs"; exec sleep 60; }
        [ -e "$STUB_STATE/perm" ] || { echo "Failure: Module initialization failed" >&2; exit 1; }; touch "$STUB_STATE/source"; exit 0 ;;
esac
exit 0
EOF
cat > "$T/vstubs/su" <<'EOF'
#!/bin/bash
echo "su $*" >> "$STUB_LOG"
[ "${STUB_SU_FAIL:-0}" = 1 ] && exit 1
[ -n "${STUB_SU_EXIT:-}" ] && exit "$STUB_SU_EXIT"
# no Termux:API: pm grant refuses its package
[ "${STUB_SU_NOAPI:-0}" = 1 ] && case "$*" in *com.termux.api*) exit 1 ;; esac
case "$*" in *voice_interaction_service*) printf '%s\n' "${STUB_ASSISTANT:-null}"; exit 0 ;; esac
case "$*" in *"settings get global settings_enable_monitor_phantom_procs"*) printf '%s\n' "${STUB_PHANTOM:-}"; exit 0 ;; esac
touch "$STUB_STATE/perm"
exit 0
EOF
printf '#!/bin/bash\necho "sidekey-ptt $*" >> "$STUB_LOG"\nexit 0\n' > "$T/vstubs/sidekey-ptt"
printf '#!/bin/bash\necho "termux-wake-lock" >> "$STUB_LOG"\n' > "$T/vstubs/termux-wake-lock"
printf '#!/bin/bash\necho "headset-ptt $*" >> "$STUB_LOG"\nexit 0\n' > "$T/vstubs/headset-ptt"
cat > "$T/vstubs/pgrep" <<'EOF'
#!/bin/bash
[ "${STUB_PGREP_FAIL:-0}" = 1 ] && exit 2
[ "$*" = "-x pulseaudio" ] || exit 1
found=1
for pid in $(cat "$STUB_STATE/pa.servers" "$STUB_STATE/pa.stubborn" 2>/dev/null); do
    grep -qx "$pid" "$STUB_STATE/pa.stubborn" 2>/dev/null || { kill -0 "$pid" 2>/dev/null && ! grep -qs '^State:[[:space:]]*Z' "/proc/$pid/status"; } || continue   # Z: has ended
    tracer=0; grep -qx "$pid" "$STUB_STATE/pa.guest" 2>/dev/null && tracer=4242
    # STUB_NOSTATUS: no status; the /proc entry exists only for a living process
    if [ "${STUB_NOSTATUS:-0}" = 1 ]; then kill -0 "$pid" 2>/dev/null && mkdir -p "$RB_PROC_DIR/$pid"; echo "$pid"; found=0; continue; fi
    mkdir -p "$RB_PROC_DIR/$pid"; printf 'Name:\tpulseaudio\nTracerPid:\t%s\n' "$tracer" > "$RB_PROC_DIR/$pid/status"
    echo "$pid"; found=0
done
exit "$found"
EOF
printf '#!/bin/bash\nexec "$@"\n' > "$T/vstubs/setsid"
chmod +x "$T/bin/rootbridge" "$T/bin/rootbridge-daemon" "$T/stubs"/* "$T/vstubs"/*
mkdir -p "$T/state"
STUB_FAKEPA="$(command -v sleep)"
export PA_LIMIT=60 APP_LIMIT=60     # a busy machine is not a server that hangs; the tests of the limits set their own
export STUB_LOG="$T/stub.log" STUB_STATE="$T/state" BRIDGE_DIR="$T/bridge" STUB_FAKEPA RB_PROC_DIR="$T/proc"
RBC="$T/home/.config/termux-rootbridge/config"
rb() {   # rb [env VAR=..] <args...>: the copied rootbridge, voice stubs on the PATH; exit code in $RC
    : > "$STUB_LOG"
    env HOME="$T/home" PREFIX="$T/prefix" RB_SU="$T/vstubs/su" PATH="$T/stubs:$T/vstubs:$PATH" "$@" > "$T/out.txt" 2>&1
    RC=$?
}
reset_pa() {   # also ends the stand-in servers
    # shellcheck disable=SC2046
    kill $(cat "$T/state/pa.servers" 2>/dev/null) 2>/dev/null; rm -rf "$T/state"/* "$T/proc"/*
}
spawn_pa() { "$STUB_FAKEPA" 600 > /dev/null 2>&1 & echo $! >> "$T/state/pa.servers"; LAST_PA=$!; }   # a server --check does not know
alive() {   # without the ones that have ended and whose parent has not noticed yet (Z)
    local n=0 pid
    for pid in "$@"; do kill -0 "$pid" 2>/dev/null && ! grep -qs '^State:[[:space:]]*Z' "/proc/$pid/status" && n=$((n + 1)); done
    echo "$n"
}
calls() { grep -c -- "$1" "$STUB_LOG" || true; }
: > "$RBC"; reset_pa

# no PulseAudio installed at all: a PATH with every program of the machine except PulseAudio and the tools that end processes
# (on a machine with PulseAudio the real server must stay)
mkdir -p "$T/nopa"
IFS=: read -r -a dirs <<< "$PATH"
for d in "${dirs[@]}"; do
    for f in "$d"/*; do
        n="${f##*/}"
        case "$n" in pulseaudio|pactl|pgrep|pkill|killall) continue ;; esac
        [ -x "$f" ] && [ ! -e "$T/nopa/$n" ] && ln -s "$f" "$T/nopa/$n"
    done
done
: > "$STUB_LOG"
env HOME="$T/home" PREFIX="$T/prefix" PATH="$T/stubs:$T/nopa" bash "$T/bin/rootbridge" voice status > "$T/out.txt" 2>&1; RC=$?
check "voice status ohne PulseAudio: Hinweis, Exit 0"     "0 1" "$RC $(count "$T/out.txt" 'nicht installiert')"
env HOME="$T/home" PREFIX="$T/prefix" PATH="$T/stubs:$T/nopa" bash "$T/bin/rootbridge" voice start > "$T/out.txt" 2>&1; RC=$?
check "voice start ohne PulseAudio: kein Fehler"          0 "$RC"

# without the microphone permission: PulseAudio runs, the source is missing
rb bash "$T/bin/rootbridge" voice start
check "voice start: startet PulseAudio"                   1 "$(calls '^pulseaudio --start --exit-idle-time=-1$')"
check "voice start ohne Berechtigung: versucht die Quelle zu laden" 1 "$(calls '^pactl load-module module-sles-source$')"
check "voice start ohne Berechtigung: Status meldet FEHLT" 1 "$(count "$T/out.txt" 'Mikrofon: *FEHLT')"
check "voice start ohne Berechtigung: Exit 0"             0 "$RC"
rb bash "$T/bin/rootbridge" status
check "status: ein fehlendes Mikrofon ist zu tun"         1 "$(count "$T/out.txt" '[0-9]\. Mikrofon: FEHLT')"
cp "$RBC" "$T/rbc.keep"; printf 'VOICE=off\nSPEAK=on\n' >> "$RBC"
rb bash "$T/bin/rootbridge" status
check "status: nur Vorlesen braucht kein Mikrofon"        "1 0" "$(count "$T/out.txt" '^  Mikrofon: *aus, nur Vorlesen') $(count "$T/out.txt" 'Mikrofon: *FEHLT')"
cp "$T/rbc.keep" "$RBC"
rb bash "$T/bin/rootbridge" voice start
check "voice start bei laufendem PulseAudio: kein zweiter Start" 0 "$(calls '^pulseaudio --start')"

# grant: su -c 'pm grant ...', then the source is loaded
rb bash "$T/bin/rootbridge" voice grant
check "voice grant: su -c pm grant com.termux.api RECORD_AUDIO (dort deklariert)" 1 "$(calls "^su -c pm grant com.termux.api android.permission.RECORD_AUDIO$")"
check "voice grant: ein Treffer genügt, kein zweiter su-Aufruf" 1 "$(calls '^su ')"
check "voice grant: Exit 0 und Meldung"                   "0 1" "$RC $(count "$T/out.txt" 'Mikrofon-Berechtigung für Termux erteilt')"
check "voice grant: lädt die Quelle und setzt 200 %"      "1 1" "$(calls '^pactl load-module module-sles-source$') $(calls '^pactl set-source-volume OpenSL_ES_source 131072$')"
rb bash "$T/bin/rootbridge" voice status
check "voice status danach: PulseAudio läuft, Mikrofon ok" "1 1" "$(count "$T/out.txt" 'PulseAudio: *läuft') $(count "$T/out.txt" 'Mikrofon: *ok')"

# the same with Android's own question (Termux:API) and the order of the installer: PulseAudio runs already, without the source
reset_pa; mkdir -p "$T/apistubs"
cat > "$T/apistubs/termux-microphone-record" <<'EOF'
#!/bin/bash
[ ! -e "$STUB_STATE/perm" ] || { echo '{"isRecording": false}'; exit 0; }
echo '{"error": "Please grant the following permission to use this command: android.permission.RECORD_AUDIO"}'
touch "$STUB_STATE/perm"   # the user allows it
EOF
chmod +x "$T/apistubs/termux-microphone-record"
rb bash "$T/bin/rootbridge" voice start
check "Frage von Android: vorher läuft PulseAudio ohne Quelle" 1 "$(count "$T/out.txt" 'Mikrofon: *FEHLT')"
rb env PATH="$T/apistubs:$T/stubs:$T/vstubs:$PATH" ROOTBRIDGE_FORCE_INTERACTIVE=1 bash "$T/bin/rootbridge" voice grant <<< ""
check "Frage von Android: der laufende Server bekommt die Quelle, ohne Neustart und ohne su" "0 1 0 0" \
    "$RC $(calls '^pactl load-module module-sles-source$') $(calls '^pulseaudio --start') $(calls '^su ')"
rb bash "$T/bin/rootbridge" voice status
check "Frage von Android: danach ist das Mikrofon ok"     1 "$(count "$T/out.txt" 'Mikrofon: *ok')"
rb bash "$T/bin/rootbridge" voice start
check "voice start mit Quelle: lädt nichts nach"          0 "$(calls '^pactl load-module')"
# Claude records through its own app (voice_leave_source wrote it down): PulseAudio leaves the microphone alone, as long as Claude is separated
mkdir -p "$T/home/.cache"; : > "$T/home/.cache/rootbridge-app-microphone"; echo claude > "${RBC%/*}/separation"
rb bash "$T/bin/rootbridge" voice start
check "Claude nimmt über seine App auf: voice start gibt das Mikrofon frei" "1 0 1" \
    "$(calls '^pactl unload-module module-sles-source$') $(calls '^pactl load-module') $(count "$T/out.txt" 'Mikrofon: *über die App von Claude')"
check "die App antwortet nicht: kein Ausfall genannt"     0 "$(count "$T/out.txt" 'letzter Ausfall')"
cat > "$T/lib/termux-rootbridge/rootbridge-app-run.py" <<'EOF'
import sys
print('{"version":5,"microphone":true,"microphoneTrouble":"21:04:05 Android startet die Aufnahme nicht","battery":true}' if sys.argv[1] == "info" else "")
EOF
rb bash "$T/bin/rootbridge" voice status
check "voice status nennt den letzten Ausfall des Mikrofons" 1 "$(count "$T/out.txt" '^  letzter Ausfall: 21:04:05 Android startet die Aufnahme nicht$')"
printf 'import time\ntime.sleep(20)\n' > "$T/lib/termux-rootbridge/rootbridge-app-run.py"
rb env APP_LIMIT=1 bash "$T/bin/rootbridge" voice status
check "voice status: die App hängt: nach der Frist sagt er es" "0 1" "$RC $(count "$T/out.txt" 'die App von Claude gibt keine Auskunft')"
rm "$T/lib/termux-rootbridge/rootbridge-app-run.py"
rm "${RBC%/*}/separation"
rb bash "$T/bin/rootbridge" voice start
check "ohne Trennung nimmt wieder PulseAudio auf"         "1 1" "$(calls '^pactl load-module module-sles-source$') $(count "$T/out.txt" 'Mikrofon: *ok')"
rm "$T/home/.cache/rootbridge-app-microphone"
# PulseAudio runs, but answers nobody
cp "$T/state/pa.running" "$T/state/pa.hangs"
rb env PA_LIMIT=1 bash "$T/bin/rootbridge" voice status
check "PulseAudio hängt: voice status sagt es und endet"  "0 1 0" "$RC $(count "$T/out.txt" 'PulseAudio antwortet nicht') $(count "$T/out.txt" 'Mikrofon:')"
rb env PA_LIMIT=8 bash "$T/bin/rootbridge" voice start
check "PulseAudio hängt: voice start startet ihn neu"     "0 1 1" "$RC $(calls '^pulseaudio --start') $(count "$T/out.txt" 'Mikrofon: *ok')"
rb env PA_LIMIT=1 STUB_HANG=1 bash "$T/bin/rootbridge" voice start
check "auch der neue antwortet nicht: Meldung statt Warten" "1 1 1" "$RC $(calls '^pulseaudio --start') $(count "$T/out.txt" 'PulseAudio läuft, antwortet aber nicht')"
rb bash "$T/bin/rootbridge" voice start
printf 'VOICE=off\nSPEAK=on\n' > "$RBC"
rb bash "$T/bin/rootbridge" voice start
check "nur Vorlesen: der Server mit Mikrofon startet neu, ohne Nachladen von Modulen" "1 1 0" \
      "$(calls '^pulseaudio --kill$') $(calls '^pulseaudio --start --exit-idle-time=-1 --disallow-module-loading$') $(has "$T/state/source" | grep -c ja)"
check "nur Vorlesen: der Server steht in der Datei, die nur Termux sieht" 1 "$(grep -c . "$T/home/.cache/rootbridge-pulse-playback-only")"
rb bash "$T/bin/rootbridge" voice start
check "nur Vorlesen: zweiter Start lässt diesen Server"   0 "$(calls '^pulseaudio --start')"
touch "$T/state/source"; mkdir -p "$T/home/.config/pulse"
printf '# my own\nload-module module-sles-source\n' > "$T/home/.config/pulse/default.pa"
rb bash "$T/bin/rootbridge" voice start
check "nur Vorlesen, eigene default.pa mit Mikrofon: Hinweis" 1 "$(count "$T/out.txt" 'eigene PulseAudio-Konfiguration lädt das Mikrofon')"
printf '# termux-rootbridge voice: ours\n' > "$T/home/.config/pulse/default.pa"
rb bash "$T/bin/rootbridge" voice start
check "nur Vorlesen, unsere default.pa und doch ein Mikrofon: Server beendet, Fehler" "1 1 1" \
      "$RC $(count "$T/out.txt" 'obwohl nur vorgelesen wird; beendet') $(calls '^pulseaudio --kill$')"
rb env STUB_LIST_FAIL=1 bash "$T/bin/rootbridge" voice start
check "nur Vorlesen: Abfrage scheitert, Hinweis"          1 "$(count "$T/out.txt" 'ließ sich nicht prüfen')"
rm -f "$T/home/.config/pulse/default.pa" "$T/state/source"
: > "$RBC"
rb bash "$T/bin/rootbridge" voice start
rb bash "$T/bin/rootbridge" voice stop
rb env STUB_PA_START_FAIL=1 bash "$T/bin/rootbridge" voice start
check "voice start: PulseAudio startet nicht, Fehler und Meldung" "1 1" "$RC $(count "$T/out.txt" 'PulseAudio startet nicht')"
rb bash "$T/bin/rootbridge" voice start
check "Spracheingabe wieder an: neuer Server mit Nachladen, die Datei weg" "1 nein" \
      "$(calls '^pulseaudio --start --exit-idle-time=-1$') $(has "$T/home/.cache/rootbridge-pulse-playback-only")"

rb bash "$T/bin/rootbridge" voice stop
check "voice stop: pulseaudio --kill"                     1 "$(calls '^pulseaudio --kill$')"
check "voice stop: auch die Apps der Agenten"              off "$(cat "$T/home/.cache/rootbridge-sound")"
# also a server without a pid file (--check does not know it) ends
reset_pa; spawn_pa; P1=$LAST_PA
rb bash "$T/bin/rootbridge" voice stop
check "voice stop: beendet auch Server ohne pid-Datei"     "0 0" "$RC $(alive "$P1")"
# a server that does not end: stop says so and fails; start then starts no further one
reset_pa; echo 999999999 > "$T/state/pa.stubborn"
rb bash "$T/bin/rootbridge" voice stop
check "voice stop: ein Server bleibt, Fehler mit Meldung"  "1 1" "$RC $(count "$T/out.txt" 'PulseAudio läuft noch.*999999999')"
rb bash "$T/bin/rootbridge" voice start
check "voice start: ein Server bleibt, Hinweis, Fehler (Exit 1)" "1 1" "$RC $(count "$T/out.txt" 'lassen sich nicht beenden')"
check "voice start: neben dem hartnäckigen Server startet kein weiterer" 0 "$(calls '^pulseaudio --start')"
# the status of a server cannot be read: stop does not claim success; a pid gone meanwhile (no /proc entry) is skipped
reset_pa; spawn_pa; P1=$LAST_PA
rb env STUB_NOSTATUS=1 bash "$T/bin/rootbridge" voice stop
check "voice stop: Status nicht lesbar, Fehler"            "1 1" "$RC $(alive "$P1")"
reset_pa; echo 999999999 > "$T/state/pa.stubborn"
rb env STUB_NOSTATUS=1 bash "$T/bin/rootbridge" voice stop
check "voice stop: Status nicht lesbar, aber Server schon weg: ok" 0 "$RC"
reset_pa; echo 999999999 > "$T/state/pa.stubborn"; mkdir -p "$T/proc/999999999"
rb env STUB_NOSTATUS=1 bash "$T/bin/rootbridge" voice stop
check "voice stop: Status nicht lesbar, Prozess noch da: Fehler" 1 "$RC"
# pgrep fails: stop does not claim success, start ends nothing and goes on as before
reset_pa
rb env STUB_PGREP_FAIL=1 bash "$T/bin/rootbridge" voice stop
check "voice stop: pgrep schlägt fehl, Fehler"             "1 1" "$RC $(count "$T/out.txt" 'pgrep schlug fehl')"
rb env STUB_PGREP_FAIL=1 bash "$T/bin/rootbridge" voice start
check "voice start: pgrep schlägt fehl, startet wie bisher" "0 1" "$RC $(calls '^pulseaudio --start')"

# more than one server, or one that --check does not know (its pid file is gone), keeps the microphone on: start ends them, then one
reset_pa; touch "$T/state/perm"
rb bash "$T/bin/rootbridge" voice start; P1="$(cat "$T/state/pa.running")"
spawn_pa; P2=$LAST_PA; spawn_pa; P3=$LAST_PA
rb bash "$T/bin/rootbridge" voice status
check "voice status: drei Server, Warnung"                1 "$(count "$T/out.txt" 'WARNUNG: *3 PulseAudio-Server laufen')"
rb bash "$T/bin/rootbridge" voice start
check "voice start bei drei Servern: beendet alle, startet einen" "0 1" "$(alive "$P1" "$P2" "$P3") $(calls '^pulseaudio --start')"
check "voice start bei drei Servern: danach keine Warnung" 0 "$(count "$T/out.txt" 'WARNUNG')"
reset_pa; touch "$T/state/perm"; spawn_pa; P1=$LAST_PA
rb bash "$T/bin/rootbridge" voice status
check "voice status: Server ohne pid-Datei wird gemeldet"  1 "$(count "$T/out.txt" 'läuft, aber ohne pid-Datei')"
rb bash "$T/bin/rootbridge" voice start
check "voice start bei einem Server ohne pid-Datei: neu gestartet, nicht daneben" "0 1" "$(alive "$P1") $(calls '^pulseaudio --start')"
P1="$(cat "$T/state/pa.running")"
rb bash "$T/bin/rootbridge" voice start
check "voice start bei einem erkannten Server: nichts beendet, nichts gestartet" "1 0" "$(alive "$P1") $(calls '^pulseaudio --start')"
# a PulseAudio in a proot guest (traced by proot) is not ours: it stays, and does not count
spawn_pa; PG=$LAST_PA; echo "$PG" > "$T/state/pa.guest"
rb bash "$T/bin/rootbridge" voice start
check "voice start: Server im Gast bleibt, unserer auch"   "1 1 0" "$(alive "$PG") $(alive "$P1") $(calls '^pulseaudio --start')"
rb bash "$T/bin/rootbridge" voice stop
check "voice stop: Server im Gast bleibt, unserer endet"   "0 1 0" "$RC $(alive "$PG") $(alive "$P1")"

reset_pa
rb env STUB_SU_FAIL=1 bash "$T/bin/rootbridge" voice grant
check "voice grant: su verweigert, Fehler und Hinweis"    "1 1" "$RC $(count "$T/out.txt" 'pm grant ist fehlgeschlagen')"
check "voice grant: Hinweis nennt Termux:API, beide Pakete versucht" "1 2" "$(count "$T/out.txt" 'Termux:API') $(calls '^su ')"
reset_pa
rb env STUB_SU_NOAPI=1 bash "$T/bin/rootbridge" voice grant
check "voice grant ohne Termux:API: Rückfall auf com.termux" "0 1 1" "$RC $(calls '^su -c pm grant com.termux android.permission.RECORD_AUDIO$') $(calls '^su -c pm grant com.termux.api ')"
reset_pa
rb env RB_SU="$T/gibt-es-nicht" bash "$T/bin/rootbridge" voice grant
check "voice grant ohne su: Fehler"                       1 "$RC"
# assistant: Termux push to talk as Android's digital assistant (root)
rb bash "$T/bin/rootbridge" voice assistant on
check "voice assistant on: su -c cmd role add-role-holder"  "0 1" "$RC $(calls '^su -c cmd role add-role-holder --user 0 android.app.role.ASSISTANT com.termux$')"
check "voice assistant on: Meldung"                       1 "$(count "$T/out.txt" 'jetzt der digitale Assistent')"
rb bash "$T/bin/rootbridge" voice assistant off
check "voice assistant off: su -c cmd role remove-role-holder" "0 1" "$RC $(calls '^su -c cmd role remove-role-holder --user 0 android.app.role.ASSISTANT com.termux$')"
rb env STUB_ASSISTANT=com.termux/.app.assist.PttVoiceInteractionService bash "$T/bin/rootbridge" voice assistant
check "voice assistant (status): Termux ist Assistent"    "0 1" "$RC $(count "$T/out.txt" 'Assistent: *Termux push to talk')"
check "voice assistant status: liest voice_interaction_service" 1 "$(calls '^su -c settings get secure voice_interaction_service$')"
rb env STUB_ASSISTANT= bash "$T/bin/rootbridge" voice assistant status
check "voice assistant status: keiner, mit Hinweis"       "0 1" "$RC $(count "$T/out.txt" 'Assistent: *keiner - rootbridge voice assistant on')"
rb env "STUB_ASSISTANT=com.google.android.googlequicksearchbox/com.google.android.voiceinteraction.GsaVoiceInteractionService" bash "$T/bin/rootbridge" voice assistant status
check "voice assistant status: ein anderer Assistent"     1 "$(count "$T/out.txt" 'Assistent: *com.google.android.googlequicksearchbox - rootbridge')"
rb env STUB_SU_FAIL=1 bash "$T/bin/rootbridge" voice assistant on
check "voice assistant on: su verweigert, Fehler"         "1 1" "$RC $(count "$T/out.txt" 'ließ sich nicht setzen')"
rb env RB_SU="$T/gibt-es-nicht" RB_AM_CMD=true bash "$T/bin/rootbridge" voice assistant on
check "voice assistant ohne Root: verweist auf die Einstellungen" "0 1" "$RC $(count "$T/out.txt" 'Standard-Apps')"
rb bash "$T/bin/rootbridge" voice headset
check "voice headset mit Root: verweist auf den Leser"    "1 1" "$RC $(count "$T/out.txt" 'install.sh --headset')"
# Android's phantom process killer (root)
: > "$STUB_LOG"
rb bash "$T/bin/rootbridge" phantom-killer off
check "phantom-killer off: Einstellung, device_config, Meldung" "0 1 1 1 1" "$RC $(calls 'settings put global settings_enable_monitor_phantom_procs false') $(calls '&& set_sync persistent') $(calls 'device_config put activity_manager max_phantom_processes 2147483647') $(count "$T/out.txt" 'Phantom Process Killer: aus')"
check "phantom-killer off: Marke neben der Konfig"         ja "$(has "$(dirname "$RBC")/phantom-killer-off")"
rb bash "$T/bin/rootbridge" phantom-killer on
check "phantom-killer on: Marke weg"                       nein "$(has "$(dirname "$RBC")/phantom-killer-off")"
check "phantom-killer on: Android-Standard zurück"        "0 1 1 1" "$RC $(calls 'settings delete global settings_enable_monitor_phantom_procs') $(calls 'device_config delete activity_manager max_phantom_processes') $(calls 'set_sync none || r=1')"
printf '#!/bin/sh\necho "${STUB_SDK:-34}"\n' > "$T/vstubs/getprop"; chmod +x "$T/vstubs/getprop"
rb env STUB_SDK=31 bash "$T/bin/rootbridge" phantom-killer off
check "phantom-killer off unter Android 12: Hinweis auf hohe Rechenlast" "0 1" "$RC $(count "$T/out.txt" 'Android 12 beendet sie bei hoher Rechenlast')"
rb bash "$T/bin/rootbridge" phantom-killer off
check "phantom-killer off ab Android 13: kein solcher Hinweis" "0 0" "$RC $(count "$T/out.txt" 'Android 12 beendet')"
rb bash "$T/bin/rootbridge" phantom-killer on
rb env STUB_PHANTOM=false bash "$T/bin/rootbridge" phantom-killer
check "phantom-killer status: aus"                        "0 1" "$RC $(count "$T/out.txt" 'Phantom Process Killer: aus')"
rb env STUB_PHANTOM=null bash "$T/bin/rootbridge" phantom-killer status
check "phantom-killer status: an, mit Hinweis"            1 "$(count "$T/out.txt" 'an - rootbridge phantom-killer off')"
check "phantom-killer status: ohne globale Einstellung die der Entwickleroption" 1 "$(calls 'getprop persist.sys.fflag.override.settings_enable_monitor_phantom_procs')"
cp "$RBC" "$T/rbc.saved"; printf 'VOICE=on\nPHANTOM_KILLER=off\n' > "$RBC"
rb bash "$T/bin/rootbridge" phantom-killer on
check "phantom-killer on von Hand: die Konfig sagt on, der Rest bleibt" "PHANTOM_KILLER=on VOICE=on" "$(grep -E '^(PHANTOM_KILLER|VOICE)=' "$RBC" | sort | tr '\n' ' ' | sed 's/ $//')"
rb bash "$T/bin/rootbridge" phantom-killer off
check "phantom-killer off von Hand: die Konfig sagt off"  PHANTOM_KILLER=off "$(grep '^PHANTOM_KILLER=' "$RBC")"
cp "$T/rbc.saved" "$RBC"
rb env STUB_SU_EXIT=3 bash "$T/bin/rootbridge" phantom-killer off
check "phantom-killer off: Werte nicht gesetzt, zurückgerollt, Marke weg" "1 1 nein" "$RC $(count "$T/out.txt" 'Android-Standard ist wiederhergestellt') $(has "$(dirname "$RBC")/phantom-killer-off")"
check "phantom-killer off: liest die Werte nach und rollt sonst zurück" "1 1 1" "$(calls 'max_phantom_processes)" = 2147483647') $(calls 'sync_mode)" = persistent') $(calls 'exit 3')"
rb bash "$T/bin/rootbridge" phantom-killer on
check "phantom-killer on: liest den Android-Standard nach" 1 "$(calls 'sync_mode)" = none')"
rb env STUB_SU_FAIL=1 bash "$T/bin/rootbridge" phantom-killer off
check "phantom-killer off: su verweigert, Fehler; die Marke bleibt für den Rückweg" "1 1 ja" "$RC $(count "$T/out.txt" 'ließ sich nicht abschalten') $(has "$(dirname "$RBC")/phantom-killer-off")"
rm -f "$(dirname "$RBC")/phantom-killer-off"; : > "$T/kein-ordner"
rb env ROOTBRIDGE_CONFIG="$T/kein-ordner/config" bash "$T/bin/rootbridge" phantom-killer off
check "phantom-killer off: ohne Marke nichts geändert"    "1 0" "$RC $(calls 'phantom')"
rb env RB_SU="$T/gibt-es-nicht" RB_AM_CMD=true bash "$T/bin/rootbridge" phantom-killer off
check "phantom-killer ohne Root: Hinweis auf die Entwickleroption" "0 1" "$RC $(count "$T/out.txt" 'untergeordnete Prozesse')"
rb bash "$T/bin/rootbridge" voice assistant nope
check "voice assistant: unbekannter Befehl"               "1 1" "$RC $(count "$T/out.txt" 'voice assistant: on')"
rb bash "$T/bin/rootbridge" voice nope
check "voice: unbekannter Befehl"                         "1 1" "$RC $(count "$T/out.txt" 'voice: start')"

# speak: the switch for reading aloud (the file speak-off in the bridge directory) and stopping the player of the guest
rm -rf "$BRIDGE_DIR"
# voice speak checks the player through the real /proc (RB_PROC_DIR is the fake one of the PulseAudio cases above)
rb env RB_PROC_DIR=/proc bash "$T/bin/rootbridge" voice speak
check "voice speak (status): standardmäßig an"            "0 Vorlesen: an" "$RC $(cat "$T/out.txt")"
rb env RB_PROC_DIR=/proc bash "$T/bin/rootbridge" voice speak off
check "voice speak off: Schalterdatei, Meldung"           "0 ja Vorlesen: aus" "$RC $(has "$BRIDGE_DIR/speak-off") $(cat "$T/out.txt")"
rb env RB_PROC_DIR=/proc bash "$T/bin/rootbridge" voice speak toggle
check "voice speak toggle (aus): wieder an"               "nein Vorlesen: an" "$(has "$BRIDGE_DIR/speak-off") $(cat "$T/out.txt")"
rb env RB_PROC_DIR=/proc bash "$T/bin/rootbridge" voice speak toggle
check "voice speak toggle (an): aus"                      "ja Vorlesen: aus" "$(has "$BRIDGE_DIR/speak-off") $(cat "$T/out.txt")"
rb env RB_PROC_DIR=/proc bash "$T/bin/rootbridge" voice speak status
check "voice speak status: aus"                           "Vorlesen: aus" "$(cat "$T/out.txt")"
rb bash "$T/bin/rootbridge" status
check "status zeigt den Schalter fürs Vorlesen"           1 "$(count "$T/out.txt" '^  Vorlesen: *aus$')"
rb env RB_PROC_DIR=/proc bash "$T/bin/rootbridge" voice speak on
check "voice speak on: Schalterdatei weg"                 "nein Vorlesen: an" "$(has "$BRIDGE_DIR/speak-off") $(cat "$T/out.txt")"
# the guest can write the bridge directory: a link there must not let `off` write into a file of Termux
echo wertvoll > "$T/termux-datei"; ln -s "$T/termux-datei" "$BRIDGE_DIR/speak-off"
rb env RB_PROC_DIR=/proc bash "$T/bin/rootbridge" voice speak off
check "voice speak off über einem Link: Ziel unberührt, Schalter ist eine eigene Datei" "0 wertvoll ja nein" \
    "$RC $(cat "$T/termux-datei") $([ -f "$BRIDGE_DIR/speak-off" ] && echo ja || echo nein) $([ -L "$BRIDGE_DIR/speak-off" ] && echo ja || echo nein)"
rb env RB_PROC_DIR=/proc bash "$T/bin/rootbridge" voice speak on
mkdir -p "$T/boot"; ln -s "$T/boot" "$BRIDGE_DIR/speak-off"
rb env RB_PROC_DIR=/proc bash "$T/bin/rootbridge" voice speak off
check "voice speak off über einem Link auf einen Ordner: nichts landet darin" "0 0 ja" \
    "$RC $(find "$T/boot" -mindepth 1 | wc -l | tr -d ' ') $([ -f "$BRIDGE_DIR/speak-off" ] && [ ! -L "$BRIDGE_DIR/speak-off" ] && echo ja || echo nein)"
rb env RB_PROC_DIR=/proc bash "$T/bin/rootbridge" voice speak on
# a FIFO in place of speak.pid must not hold up a stop (ptt start runs it before its key)
mkfifo "$BRIDGE_DIR/speak.pid"
s=$SECONDS; rb bash "$T/bin/rootbridge" voice speak stop
check "voice speak stop: eine FIFO als speak.pid hält nicht auf" "0 ja" "$RC $([ $((SECONDS - s)) -le 2 ] && echo ja || echo nein)"
rm -f "$BRIDGE_DIR/speak.pid"
rb env RB_PROC_DIR=/proc bash "$T/bin/rootbridge" voice speak nope
check "voice speak: unbekannter Befehl"                   "1 1" "$RC $(count "$T/out.txt" 'voice speak: on')"
# first | all: the scope (the file speak-first; the hook reads only the short version)
rb env RB_PROC_DIR=/proc bash "$T/bin/rootbridge" voice speak first
check "voice speak first: Schalterdatei, Meldung"          "0 ja Vorlesen: nur die Kurzfassung" "$RC $(has "$BRIDGE_DIR/speak-first") $(cat "$T/out.txt")"
rb env RB_PROC_DIR=/proc bash "$T/bin/rootbridge" voice speak status
check "voice speak status: an, nur die Kurzfassung"        "Vorlesen: an, nur die Kurzfassung" "$(cat "$T/out.txt")"
rb env RB_PROC_DIR=/proc bash "$T/bin/rootbridge" voice speak toggle
check "voice speak toggle: aus, der Umfang bleibt"         "ja Vorlesen: aus" "$(has "$BRIDGE_DIR/speak-first") $(cat "$T/out.txt")"
rb env RB_PROC_DIR=/proc bash "$T/bin/rootbridge" voice speak on
rb env RB_PROC_DIR=/proc bash "$T/bin/rootbridge" voice speak all
check "voice speak all: Schalterdatei weg, Meldung"        "0 nein Vorlesen: die ganze Antwort" "$RC $(has "$BRIDGE_DIR/speak-first") $(cat "$T/out.txt")"
ln -s "$T/wertvoll2" "$BRIDGE_DIR/speak-first"; echo wertvoll > "$T/wertvoll2"
rb env RB_PROC_DIR=/proc bash "$T/bin/rootbridge" voice speak first
check "voice speak first über einem Link: Ziel unberührt"  "0 wertvoll ja nein" \
    "$RC $(cat "$T/wertvoll2") $(has "$BRIDGE_DIR/speak-first") $([ -L "$BRIDGE_DIR/speak-first" ] && echo ja || echo nein)"
rb env RB_PROC_DIR=/proc bash "$T/bin/rootbridge" voice speak all
# a stand-in for the player of the guest: a process group leader whose command line says "speak.py --run"
player() {   # player <argv0>: starts it, its pid in $PLAYER
    setsid bash -c 'exec -a "$1" sleep 30' _ "$1" < /dev/null > /dev/null 2>&1 &
    PLAYER=$!
    sleep 0.3
}
alive() { kill -0 "$1" 2>/dev/null && echo läuft || echo beendet; }
player "python3 -I /usr/local/lib/termux-rootbridge/speak.py --run"
echo "$PLAYER" > "$BRIDGE_DIR/speak.pid"
rb env RB_PROC_DIR=/proc bash "$T/bin/rootbridge" voice speak stop
sleep 0.3
check "voice speak stop: beendet den Abspieler, Exit 0"  "0 beendet" "$RC $(alive "$PLAYER")"
check "voice speak stop: merkt den Stopp in speak-stopped" ja "$(has "$BRIDGE_DIR/speak-stopped")"
echo wertvoll > "$T/wertvoll3"; rm -f "$BRIDGE_DIR/speak-stopped"; ln -s "$T/wertvoll3" "$BRIDGE_DIR/speak-stopped"
rb env RB_PROC_DIR=/proc bash "$T/bin/rootbridge" voice speak stop
check "voice speak stop über einem Link: Ziel unberührt, eigene Datei" "0 wertvoll nein" \
    "$RC $(cat "$T/wertvoll3") $([ -L "$BRIDGE_DIR/speak-stopped" ] && echo ja || echo nein)"
player "sleep-ohne-kennung"
echo "$PLAYER" > "$BRIDGE_DIR/speak.pid"
rb env RB_PROC_DIR=/proc bash "$T/bin/rootbridge" voice speak stop
sleep 0.3
check "voice speak stop: ein fremder Prozess in speak.pid bleibt" "0 läuft" "$RC $(alive "$PLAYER")"
kill "$PLAYER" 2>/dev/null
echo "1; rm -rf /" > "$BRIDGE_DIR/speak.pid"
rb env RB_PROC_DIR=/proc bash "$T/bin/rootbridge" voice speak stop
check "voice speak stop: Unsinn in speak.pid ist harmlos" 0 "$RC"
rm -f "$BRIDGE_DIR/speak.pid"
rb env RB_PROC_DIR=/proc bash "$T/bin/rootbridge" voice speak stop
check "voice speak stop ohne Abspieler: Exit 0"           0 "$RC"
player "python3 -I /usr/local/lib/termux-rootbridge/speak.py --run"
echo "$PLAYER" > "$BRIDGE_DIR/speak.pid"
rb env RB_PROC_DIR=/proc bash "$T/bin/rootbridge" voice speak off
sleep 0.3
check "voice speak off: beendet auch, was gerade gelesen wird" beendet "$(alive "$PLAYER")"
rb env RB_PROC_DIR=/proc bash "$T/bin/rootbridge" voice speak on

# the audio focus while the guest reads (rb_speak_focus, every round of the daemon): a stand-in for our Termux:API that
# logs each call and answers from af.status / af.request
cat > "$T/fake-api" <<API
#!/bin/bash
echo "\$*" >> "$T/af.log"
case "\$*" in
    *"action request"*) cat "$T/af.request" ;;
    *"action release"*) cat "$T/af.release" ;;
    *) cat "$T/af.status" ;;
esac
API
chmod +x "$T/fake-api"; mkdir -p "$T/ftmp"
export RB_FOCUS_HOLD=0   # the tests below release at once; the hold between two texts has its own test
focus() {   # focus <rounds>: that many rounds of rb_speak_focus in one daemon; prints the state after each
    ( RB_PROC_DIR=/proc RB_ASK_CMD="$T/fake-api" TMPDIR="$T/ftmp"; . "$LIB"
      for _ in $(seq "$1"); do rb_speak_focus; printf '%s;' "${RB_SPEAK_FOCUS:-leer}"; done )
}
: > "$T/af.log"; echo none > "$T/af.status"; echo granted > "$T/af.request"; echo released > "$T/af.release"
check "Fokus: kein Vorlesen, keine Frage an Android"       "leer;leer;0" "$(focus 2)$(wc -l < "$T/af.log" | tr -d ' ')"
player "python3 -I /usr/local/lib/termux-rootbridge/speak.py --run"
echo "$PLAYER" > "$BRIDGE_DIR/speak.pid"
echo "$PLAYER" > "$BRIDGE_DIR/speak-ready"
: > "$T/af.log"
check "Fokus: der Gast liest, Termux holt den Fokus"       "held;" "$(focus 1)"
check "Fokus: erst status, dann request"                   "AudioFocus --es action status|AudioFocus --es action request" "$(paste -sd'|' "$T/af.log")"
check "Fokus: die Antwort für den Player in speak-focus"   "$PLAYER granted" "$(head -n 1 "$BRIDGE_DIR/speak-focus")"
echo held > "$T/af.status"; : > "$T/af.log"
check "Fokus: gehalten, kein zweiter request"              "held;held;0" "$(focus 2)$(grep -c request "$T/af.log")"
echo lost > "$T/af.status"; : > "$T/af.log"
check "Fokus: verloren (andere App), neu angefordert"      "held;1" "$(focus 1)$(grep -c request "$T/af.log")"
echo denied > "$T/af.request"; echo none > "$T/af.status"
check "Fokus: verweigert, es liest trotzdem (frei erst nach release)" "held;läuft" "$(focus 1)$(alive "$PLAYER")"
echo call > "$T/af.status"; rm -f "$BRIDGE_DIR/speak-stopped"
focus 1 >/dev/null; sleep 0.3
check "Fokus: ein Anruf beendet das Vorlesen"              "beendet ja" "$(alive "$PLAYER") $(has "$BRIDGE_DIR/speak-stopped")"
check "Fokus: der Player liest call in speak-focus"        "$PLAYER call" "$(head -n 1 "$BRIDGE_DIR/speak-focus")"
player "python3 -I /usr/local/lib/termux-rootbridge/speak.py --run"
echo "$PLAYER" > "$BRIDGE_DIR/speak.pid"
echo "$PLAYER" > "$BRIDGE_DIR/speak-ready"
echo none > "$T/af.status"; echo call > "$T/af.request"
focus 1 >/dev/null; sleep 0.3
check "Fokus: Anruf beim Anfordern beendet das Vorlesen"   beendet "$(alive "$PLAYER")"
player "python3 -I /usr/local/lib/termux-rootbridge/speak.py --run"
echo "$PLAYER" > "$BRIDGE_DIR/speak.pid"
echo "$PLAYER" > "$BRIDGE_DIR/speak-ready"
echo granted > "$T/af.request"
check "Fokus: Ende des Vorlesens gibt ihn frei"            "held;leer;1" "$( ( RB_PROC_DIR=/proc RB_ASK_CMD="$T/fake-api" TMPDIR="$T/ftmp"; . "$LIB"
    : > "$T/af.log"; rb_speak_focus; printf '%s;' "$RB_SPEAK_FOCUS"; kill "$PLAYER"; sleep 0.3
    rb_speak_focus; printf '%s;' "${RB_SPEAK_FOCUS:-leer}"; grep -c 'action release' "$T/af.log" ) )"
player "python3 -I /usr/local/lib/termux-rootbridge/speak.py --run"
echo "$PLAYER" > "$BRIDGE_DIR/speak.pid"
echo "$PLAYER" > "$BRIDGE_DIR/speak-ready"
echo granted > "$T/af.request"; echo failed > "$T/af.release"
check "Fokus: Freigabe ohne Bestätigung wird wiederholt"  "held;held;held;released;leer;" "$( ( RB_PROC_DIR=/proc RB_ASK_CMD="$T/fake-api" TMPDIR="$T/ftmp"; . "$LIB"
    rb_speak_focus; printf '%s;' "$RB_SPEAK_FOCUS"; kill "$PLAYER"; sleep 0.3
    rb_speak_focus; printf '%s;' "$RB_SPEAK_FOCUS"; rb_speak_focus; printf '%s;' "$RB_SPEAK_FOCUS"
    echo released > "$T/af.release"; printf 'released;'; rb_speak_focus; printf '%s;' "${RB_SPEAK_FOCUS:-leer}" ) )"
player "python3 -I /usr/local/lib/termux-rootbridge/speak.py --run"
echo "$PLAYER" > "$BRIDGE_DIR/speak.pid"
echo "$PLAYER" > "$BRIDGE_DIR/speak-ready"
: > "$T/af.status"; : > "$T/af.log"   # the stock Termux:API never answers AudioFocus
check "Fokus: Termux:API ohne AudioFocus, immer seltener gefragt" "leer;leer;leer;leer;leer;leer;leer;leer;3" "$(focus 8)$(wc -l < "$T/af.log" | tr -d ' ')"
check "Fokus: dann liest der Player off in speak-focus"    "$PLAYER off" "$(head -n 1 "$BRIDGE_DIR/speak-focus")"
echo none > "$T/af.request"
check "Fokus: antwortet die Termux:API wieder, wird wieder jede Runde gefragt" "leer;leer;held;held;" "$( ( RB_PROC_DIR=/proc RB_ASK_CMD="$T/fake-api" TMPDIR="$T/ftmp"; . "$LIB"
    : > "$T/af.status"; rb_speak_focus; printf '%s;' "${RB_SPEAK_FOCUS:-leer}"; echo held > "$T/af.status"
    for _ in 1 2 3; do rb_speak_focus; printf '%s;' "${RB_SPEAK_FOCUS:-leer}"; done ) )"
echo granted > "$T/af.request"; : > "$T/af.log"
check "Fokus: gehalten, eine Antwort fehlt: bleibt gehalten" "held;held;held;held;" "$( ( RB_PROC_DIR=/proc RB_ASK_CMD="$T/fake-api" TMPDIR="$T/ftmp"; . "$LIB"
    echo none > "$T/af.status"; rb_speak_focus; printf '%s;' "$RB_SPEAK_FOCUS"; : > "$T/af.status"
    for _ in 1 2 3; do rb_speak_focus; printf '%s;' "$RB_SPEAK_FOCUS"; done ) )"
player "python3 -I /usr/local/lib/termux-rootbridge/speak.py --run"
echo "$PLAYER" > "$BRIDGE_DIR/speak.pid"
echo "$PLAYER" > "$BRIDGE_DIR/speak-ready"
echo none > "$T/af.status"; : > "$T/af.request"; echo released > "$T/af.release"; rm -f "$T/ftmp/rootbridge-audio-focus"
check "Fokus: request ohne Antwort zählt als gehalten, wird gemerkt und freigegeben" "held;ja;held;leer;nein" "$( ( RB_PROC_DIR=/proc RB_ASK_CMD="$T/fake-api" TMPDIR="$T/ftmp"; . "$LIB"
    rb_speak_focus; printf '%s;%s;' "$RB_SPEAK_FOCUS" "$(has "$T/ftmp/rootbridge-audio-focus")"; kill "$PLAYER"; sleep 0.3
    : > "$T/af.release"; for _ in $(seq 20); do rb_speak_focus; done; printf '%s;' "$RB_SPEAK_FOCUS"
    echo released > "$T/af.release"; for _ in $(seq 64); do rb_speak_focus; done
    printf '%s;%s' "${RB_SPEAK_FOCUS:-leer}" "$(has "$T/ftmp/rootbridge-audio-focus")" ) )"
: > "$T/ftmp/rootbridge-audio-focus"; : > "$T/af.log"
# shellcheck disable=SC2034  # RB_ASK_CMD is read by rb_audio_focus in $LIB
check "Fokus: ein neuer Daemon gibt den Fokus eines beendeten frei" "held;leer;1" "$( ( RB_PROC_DIR=/proc RB_ASK_CMD="$T/fake-api" TMPDIR="$T/ftmp"; . "$LIB"
    rb_speak_focus_resume; printf '%s;' "$RB_SPEAK_FOCUS"; rb_speak_focus; printf '%s;' "${RB_SPEAK_FOCUS:-leer}"
    grep -c 'action release' "$T/af.log" ) )"
ln -s "$T/wertvoll4" "$BRIDGE_DIR/speak-focus" 2>/dev/null || { rm -f "$BRIDGE_DIR/speak-focus"; ln -s "$T/wertvoll4" "$BRIDGE_DIR/speak-focus"; }
echo wertvoll > "$T/wertvoll4"
player "python3 -I /usr/local/lib/termux-rootbridge/speak.py --run"
echo "$PLAYER" > "$BRIDGE_DIR/speak.pid"; echo "$PLAYER" > "$BRIDGE_DIR/speak-ready"; echo held > "$T/af.status"
focus 1 >/dev/null
check "Fokus: speak-focus über einem Link: Ziel unberührt, eigene Datei" "wertvoll nein $PLAYER granted" \
    "$(cat "$T/wertvoll4") $([ -L "$BRIDGE_DIR/speak-focus" ] && echo ja || echo nein) $(head -n 1 "$BRIDGE_DIR/speak-focus")"
kill "$PLAYER" 2>/dev/null; rm -f "$BRIDGE_DIR/speak.pid" "$BRIDGE_DIR/speak-stopped" "$BRIDGE_DIR/speak-focus"
# daemon.log names each change of the focus once, with what asked for it; a pid that is gone writes nothing
player "python3 -I /usr/local/lib/termux-rootbridge/speak.py --run"
echo "$PLAYER" > "$BRIDGE_DIR/speak.pid"; echo "$PLAYER" > "$BRIDGE_DIR/speak-ready"; echo none > "$T/af.status"; echo granted > "$T/af.request"; echo released > "$T/af.release"
( RB_PROC_DIR=/proc RB_ASK_CMD="$T/fake-api" TMPDIR="$T/ftmp"; . "$LIB"
  rb_speak_focus; echo held > "$T/af.status"; rb_speak_focus; rb_speak_focus; kill "$PLAYER"; sleep 0.3
  rb_speak_focus; rb_speak_focus ) 2> "$T/focus.err"
check "Fokus-Protokoll: angefordert mit Vorleser, einmal"  1 "$(grep -c "Audiofokus: für Vorleser $PLAYER: granted$" "$T/focus.err")"
check "Fokus-Protokoll: freigegeben, einmal; sonst nichts" "1 2" "$(grep -c 'Audiofokus: freigegeben$' "$T/focus.err") $(wc -l < "$T/focus.err" | tr -d ' ')"
# the music goes down only when the player has its first sound ready (speak-ready), not while the text is computed
player "python3 -I /usr/local/lib/termux-rootbridge/speak.py --run"
echo "$PLAYER" > "$BRIDGE_DIR/speak.pid"; rm -f "$BRIDGE_DIR/speak-ready"; echo none > "$T/af.status"; : > "$T/af.log"
check "Fokus: der Player rechnet noch, keine Frage an Android"  "leer;0" "$(focus 1)$(wc -l < "$T/af.log" | tr -d ' ')"
echo "$PLAYER" > "$BRIDGE_DIR/speak-ready"
check "Fokus: der Player meldet bereit, der Fokus kommt"        "held;" "$(focus 1)"
echo 1 > "$BRIDGE_DIR/speak-ready"
echo none > "$T/af.status"
check "Fokus: speak-ready eines anderen Players zählt nicht"    "leer;" "$(focus 1)"
# between two texts the focus is kept for RB_FOCUS_HOLD rounds, then released
echo "$PLAYER" > "$BRIDGE_DIR/speak-ready"; echo none > "$T/af.status"; echo released > "$T/af.release"
check "Fokus: zwischen zwei Texten bleibt er gehalten, danach frei" "held;held;held;held;leer;1" "$( ( RB_PROC_DIR=/proc RB_ASK_CMD="$T/fake-api" TMPDIR="$T/ftmp" RB_FOCUS_HOLD=4; . "$LIB"
    : > "$T/af.log"; rb_speak_focus; printf '%s;' "$RB_SPEAK_FOCUS"; kill "$PLAYER"; sleep 0.3; echo held > "$T/af.status"
    for _ in 1 2 3; do rb_speak_focus; printf '%s;' "$RB_SPEAK_FOCUS"; done
    rb_speak_focus; printf '%s;' "${RB_SPEAK_FOCUS:-leer}"; grep -c 'action release' "$T/af.log" ) )"
rm -f "$BRIDGE_DIR/speak.pid" "$BRIDGE_DIR/speak-ready" "$BRIDGE_DIR/speak-focus" "$T/ftmp/rootbridge-audio-focus"
# the next text after a release: Termux:API is known to answer, so the request goes out without a status before it
player "python3 -I /usr/local/lib/termux-rootbridge/speak.py --run"
echo "$PLAYER" > "$BRIDGE_DIR/speak.pid"; echo "$PLAYER" > "$BRIDGE_DIR/speak-ready"; echo none > "$T/af.status"
# shellcheck disable=SC2034  # RB_ASK_CMD is read by rb_audio_focus in $LIB
check "Fokus: beim nächsten Text gleich request" "leer;AudioFocus --es action request;held" "$( ( RB_PROC_DIR=/proc RB_ASK_CMD="$T/fake-api" TMPDIR="$T/ftmp"; . "$LIB"
    rb_speak_focus; rm "$BRIDGE_DIR/speak-ready"; rb_speak_focus; printf '%s;' "${RB_SPEAK_FOCUS:-leer}"
    echo "$PLAYER" > "$BRIDGE_DIR/speak-ready"; : > "$T/af.log"; rb_speak_focus; printf '%s;%s' "$(paste -sd'|' "$T/af.log")" "$RB_SPEAK_FOCUS" ) )"
kill "$PLAYER" 2>/dev/null
rm -f "$BRIDGE_DIR/speak.pid" "$BRIDGE_DIR/speak-ready" "$BRIDGE_DIR/speak-focus" "$T/ftmp/rootbridge-audio-focus"
# without RB_FOCUS_HOLD the hold is FOCUS_HOLD seconds (2 by default): four rounds of 0.5 s
focus_value() { ( unset RB_FOCUS_HOLD; [ -z "$1" ] || printf 'FOCUS_HOLD=%s\n' "$1" > "$T/focus.cfg"; export ROOTBRIDGE_CONFIG="$T/focus.cfg"
    . "$LIB"; rb_load_config 2>/dev/null; echo "$FOCUS_HOLD" ); }
: > "$T/focus.cfg"
check "FOCUS_HOLD: Standard 2 Sekunden" "2" "$(focus_value "")"
check "FOCUS_HOLD: aus der Konfiguration (5, 0, 07, 60)" "5 0 7 60" "$(focus_value 5) $(focus_value 0) $(focus_value 07) $(focus_value 60)"
check "FOCUS_HOLD: Unsinn bleibt bei 2 (61, abc, -1, leer)" "2 2 2 2" "$(focus_value 61) $(focus_value abc) $(focus_value -1) $(focus_value '')"
player "python3 -I /usr/local/lib/termux-rootbridge/speak.py --run"
echo "$PLAYER" > "$BRIDGE_DIR/speak.pid"; echo "$PLAYER" > "$BRIDGE_DIR/speak-ready"; echo none > "$T/af.status"; echo released > "$T/af.release"
check "Fokus: ohne RB_FOCUS_HOLD hält er FOCUS_HOLD=2 Sekunden (4 Runden)" "held;held;held;held;leer;1" "$( ( unset RB_FOCUS_HOLD; RB_PROC_DIR=/proc RB_ASK_CMD="$T/fake-api" TMPDIR="$T/ftmp"; . "$LIB"
    : > "$T/af.log"; rb_speak_focus; printf '%s;' "$RB_SPEAK_FOCUS"; kill "$PLAYER"; sleep 0.3; echo held > "$T/af.status"
    for _ in 1 2 3; do rb_speak_focus; printf '%s;' "$RB_SPEAK_FOCUS"; done
    rb_speak_focus; printf '%s;' "${RB_SPEAK_FOCUS:-leer}"; grep -c 'action release' "$T/af.log" ) )"
rm -f "$BRIDGE_DIR/speak.pid" "$BRIDGE_DIR/speak-ready" "$BRIDGE_DIR/speak-focus" "$T/ftmp/rootbridge-audio-focus"
echo 999999 > "$BRIDGE_DIR/speak.pid"
check "speak.pid mit einem beendeten Prozess: keine Fehlerzeile" "" "$( ( RB_PROC_DIR=/proc; . "$LIB"; rb_speak_player ) 2>&1 )"
rm -f "$BRIDGE_DIR/speak.pid" "$BRIDGE_DIR/speak-ready" "$BRIDGE_DIR/speak-focus" "$T/ftmp/rootbridge-audio-focus"

# the audio focus while Claude Code records for /voice (its recorder `rec ... --buffer 1024 -t raw`): music quieter as well
bash -c 'exec -a rec python3 -c "import time; time.sleep(30)" --buffer 1024 -t raw' & REC=$!
sleep 0.3
echo none > "$T/af.status"; echo granted > "$T/af.request"; echo released > "$T/af.release"; : > "$T/af.log"
check "Fokus: Claude Code nimmt auf, Termux holt den Fokus, ohne speak-focus" "held;1;nein" "$(focus 1)$(grep -c request "$T/af.log");$(has "$BRIDGE_DIR/speak-focus")"
# shellcheck disable=SC2034  # VOICE and RB_ASK_CMD are read by rb_speak_focus in $LIB
check "Fokus: bei VOICE=off nicht für die Aufnahme"        "leer;0" "$( ( RB_PROC_DIR=/proc RB_ASK_CMD="$T/fake-api" TMPDIR="$T/ftmp"; . "$LIB"
    VOICE=off; : > "$T/af.log"; rb_speak_focus; printf '%s;' "${RB_SPEAK_FOCUS:-leer}"; wc -l < "$T/af.log" | tr -d ' ' ) )"
: > "$T/af.log"
# shellcheck disable=SC2034  # VOICE and RB_ASK_CMD are read by rb_speak_focus in $LIB
check "Fokus: Ende der Aufnahme gibt ihn frei"             "held;leer;1" "$( ( RB_PROC_DIR=/proc RB_ASK_CMD="$T/fake-api" TMPDIR="$T/ftmp"; . "$LIB"
    rb_speak_focus; printf '%s;' "$RB_SPEAK_FOCUS"; kill "$REC"; wait "$REC" 2>/dev/null; sleep 0.3
    rb_speak_focus; printf '%s;' "${RB_SPEAK_FOCUS:-leer}"; grep -c 'action release' "$T/af.log" ) )"
kill "$REC" 2>/dev/null; rm -f "$T/ftmp/rootbridge-audio-focus"
# a recorder Claude Code left running counts no more after RB_REC_MAX seconds: the focus goes, rec-stale tells the guest
bash -c 'exec -a rec python3 -c "import time; time.sleep(30)" --buffer 1024 -t raw' & REC=$!
sleep 0.3; : > "$T/af.log"
# shellcheck disable=SC2034  # RB_ASK_CMD and RB_REC_MAX are read by rb_speak_focus in $LIB
check "Fokus: eine hängende Aufnahme zählt nach RB_REC_MAX nicht mehr" "held;leer;1;$REC;1" "$( ( RB_PROC_DIR=/proc RB_ASK_CMD="$T/fake-api" TMPDIR="$T/ftmp" RB_REC_MAX=1; . "$LIB"
    rb_speak_focus; printf '%s;' "$RB_SPEAK_FOCUS"; sleep 1.2
    rb_speak_focus 2> "$T/stale.err"; printf '%s;' "${RB_SPEAK_FOCUS:-leer}"; grep -c 'action release' "$T/af.log" | tr -d '\n'
    printf ';%s;' "$(cut -d' ' -f1 "$BRIDGE_DIR/rec-stale")"; grep -c 'zählt nicht mehr' "$T/stale.err" ) )"
check "Fokus: rec-stale nennt PID und Startzeit des Prozesses" 1 "$(grep -c "^$REC [0-9][0-9]*\$" "$BRIDGE_DIR/rec-stale")"
kill "$REC" 2>/dev/null; wait "$REC" 2>/dev/null
# shellcheck disable=SC2034
check "Fokus: ein neuer Daemon räumt ein altes rec-stale weg" nein "$( ( RB_PROC_DIR=/proc RB_ASK_CMD="$T/fake-api" TMPDIR="$T/ftmp"; . "$LIB"
    rb_speak_focus; has "$BRIDGE_DIR/rec-stale" ) )"
rm -f "$T/ftmp/rootbridge-audio-focus" "$BRIDGE_DIR/rec-stale"

# a sentence to stop or switch reading leaves the input line of Claude Code (Claude Code puts a blocked prompt back there)
cat > "$T/fake-tmux" <<'FT'
#!/bin/bash
case "$1" in
    list-panes) [ -e "$T_KEYS.lsfail" ] && exit 1; printf 'bash %%3\nclaude %%1\ncodex %%2\n' ;;
    capture-pane) case "$4" in %3|%2) echo "FEHLER" >> "$T_KEYS" ;; esac ;;&   # bash and Codex are never read
    capture-pane) [ "$4" = %1 ] || { echo "❯ "; exit; }; printf '│ Antwort\n─────\n❯\xc2\xa0%s  \n─────\n' "$(cat "$T_PANE")" ;;
    send-keys) [ -e "$T_KEYS.fail" ] && exit 1; echo "$*" >> "$T_KEYS" ;;
esac
FT
chmod +x "$T/fake-tmux"
clear_round() { ( export RB_TMUX="$T/fake-tmux" T_PANE="$T/pane" T_KEYS="$T/keys"; . "$LIB"; rb_prompt_clear ); }
: > "$T/keys"; echo "Stoppe die Sprachausgabe." > "$T/pane"; printf 'Stoppe die Sprachausgabe.' > "$BRIDGE_DIR/prompt-clear"
clear_round
check "Eingabezeile: der Satz wird im Fenster mit dem Satz geleert"       "send-keys -t %1 C-u;nein" "$(cat "$T/keys");$(has "$BRIDGE_DIR/prompt-clear")"
: > "$T/keys"; echo "Stoppe die Sprachausgabe und mehr" > "$T/pane"; printf 'Stoppe die Sprachausgabe.' > "$BRIDGE_DIR/prompt-clear"
clear_round
check "Eingabezeile: anderer Text bleibt, der Auftrag wartet" ";ja" "$(cat "$T/keys");$(has "$BRIDGE_DIR/prompt-clear")"
printf 'Stoppe die Sprachausgabe.\nzweite Zeile' > "$T/pane"; clear_round
check "Eingabezeile: ein Entwurf über mehrere Zeilen bleibt" ";ja" "$(cat "$T/keys");$(has "$BRIDGE_DIR/prompt-clear")"
echo "Stoppe die Sprachausgabe." > "$T/pane"; touch -d '-10 seconds' "$BRIDGE_DIR/prompt-clear"; clear_round 2> "$T/clear.err"
check "Eingabezeile: ein alter Auftrag geht ohne Taste, mit Log" ";nein;1" "$(cat "$T/keys");$(has "$BRIDGE_DIR/prompt-clear");$(count "$T/clear.err" 'keinem Claude-Code-Fenster')"
printf 'Stoppe die Sprachausgabe.' > "$BRIDGE_DIR/prompt-clear"; : > "$T/keys.lsfail"; clear_round 2> "$T/clear.err"
check "Eingabezeile: list-panes scheitert: Log, der Auftrag bleibt" "1;ja" "$(count "$T/clear.err" 'list-panes');$(has "$BRIDGE_DIR/prompt-clear")"
rm -f "$T/keys.lsfail"
echo "/speak off" > "$T/pane"; printf '/speak off' > "$BRIDGE_DIR/prompt-clear"; : > "$T/keys"; clear_round
check "Eingabezeile: ein getipptes /speak off wird geleert" "send-keys -t %1 C-u;nein" "$(cat "$T/keys");$(has "$BRIDGE_DIR/prompt-clear")"
for text in "/speak off und mehr" "/speaker on" "speak off"; do
    echo "$text" > "$T/pane"; printf '%s' "$text" > "$BRIDGE_DIR/prompt-clear"; : > "$T/keys"; clear_round 2> "$T/clear.err"
    check "Eingabezeile: '$text' leert nichts" ";1" "$(cat "$T/keys");$(count "$T/clear.err" 'kein Satz')"
done
printf 'Mein Entwurf' > "$BRIDGE_DIR/prompt-clear"; echo "Mein Entwurf" > "$T/pane"; : > "$T/keys"; clear_round 2> "$T/clear.err"
check "Eingabezeile: ein anderer Text vom Gast leert nichts" ";nein;1" "$(cat "$T/keys");$(has "$BRIDGE_DIR/prompt-clear");$(count "$T/clear.err" 'kein Satz')"
check "Eingabezeile: die Sätze in Termux und in speak.py sind dieselben" gleich "$( ( . "$LIB"; python3 -I - "$ROOT/guest/claude/speak.py" "${RB_SPEAK_SENTENCES[@]}" <<'PY'
import importlib.util, sys
spec = importlib.util.spec_from_file_location("speak", sys.argv[1])
speak = importlib.util.module_from_spec(spec)
spec.loader.exec_module(speak)
py = set().union(*(getattr(speak, name) for name in dir(speak) if name.endswith("_PHRASES")))
print("gleich" if py == set(sys.argv[2:]) and len(sys.argv[2:]) == len(py) else "anders: %s" % (py ^ set(sys.argv[2:])))
PY
) )"
echo "Stoppe die Sprachausgabe." > "$T/pane"; printf 'Stoppe die Sprachausgabe.' > "$BRIDGE_DIR/prompt-clear"; : > "$T/keys.fail"; clear_round 2> "$T/clear.err"
check "Eingabezeile: tmux scheitert: Log, der Auftrag bleibt" "1;ja" "$(count "$T/clear.err" 'nicht geleert');$(has "$BRIDGE_DIR/prompt-clear")"
rm -f "$T/keys.fail" "$BRIDGE_DIR/prompt-clear"

# the command line of `rootbridge help` and `status`
rb bash "$T/bin/rootbridge" help
check "help nennt voice start|stop|status|grant"          1 "$(count "$T/out.txt" 'rootbridge voice start|stop|status|grant')"
rb bash "$T/bin/rootbridge" status
check "status (VOICE on): zeigt den Abschnitt Sprache"    1 "$(count "$T/out.txt" '^Sprache (/voice, Vorlesen)$')"
printf 'VOICE=off\n' > "$RBC"
rb bash "$T/bin/rootbridge" status
check "status (VOICE off): nennt --no-voice"              1 "$(count "$T/out.txt" '--no-voice')"
: > "$RBC"

# =========================================================================== 3. start and attach start what runs next to the session
reset_pa
rb bash "$T/bin/rootbridge" attach
check "attach (VOICE on): PulseAudio gestartet, Wachsperre genommen" "1 1" "$(calls '^pulseaudio --start') $(calls '^termux-wake-lock$')"
sleep 0.3
check "attach (SIDEKEY off): kein Tasten-Leser"          "0 0" "$(calls '^sidekey-ptt') $(calls '^headset-ptt')"
reset_pa; printf 'SIDEKEY=on\n' > "$RBC"
rb bash "$T/bin/rootbridge" attach
sleep 0.3
check "attach (SIDEKEY on, HEADSET offen): die Headset-Taste folgt" "1 1" "$(calls '^sidekey-ptt') $(calls '^headset-ptt')"
reset_pa; printf 'SIDEKEY=on\nHEADSET=off\n' > "$RBC"
rb bash "$T/bin/rootbridge" attach
sleep 0.3
check "attach (SIDEKEY on, HEADSET=off): nur die Seitentaste" "1 0" "$(calls '^sidekey-ptt') $(calls '^headset-ptt')"
reset_pa; printf 'HEADSET=on\n' > "$RBC"
rb bash "$T/bin/rootbridge" attach
sleep 0.3
check "attach (HEADSET on): Leser nur für die Headset-Taste" "0 1" "$(calls '^sidekey-ptt') $(calls '^headset-ptt')"
reset_pa; printf 'SIDEKEY=on\nHEADSET=on\n' > "$RBC"
rb bash "$T/bin/rootbridge" attach
sleep 0.3
check "attach (beide): je ein Leser"                      "1 1" "$(calls '^sidekey-ptt') $(calls '^headset-ptt')"
reset_pa; printf 'VOICE=off\n' > "$RBC"
rb bash "$T/bin/rootbridge" start --no-attach
check "start (VOICE off): PulseAudio bleibt aus, keine Wachsperre" "0 0" "$(calls '^pulseaudio --start') $(calls '^termux-wake-lock$')"
reset_pa; printf 'SIDEKEY=on\n' > "$RBC"
rb bash "$T/bin/rootbridge" start --no-attach
sleep 0.3
check "start --no-attach: PulseAudio und Seitentaste"     "1 1" "$(calls '^pulseaudio --start') $(calls '^sidekey-ptt')"
rb bash "$T/bin/rootbridge" shell
check "shell: weder PulseAudio noch Seitentaste"          "0 0" "$(calls '^pulseaudio --start') $(calls '^sidekey-ptt')"
: > "$RBC"

# =========================================================================== 4. install.sh (Termux part)
H="$T/ih"; P="$T/ip"; GROOT="$P/var/lib/proot-distro/containers/ubuntu/rootfs"
mkdir -p "$H" "$P/bin" "$P/etc/pulse" "$GROOT/var/tmp" "$T/istubs"
ln -sf "$(command -v bash)" "$P/bin/bash"
cp "$ROOT/tests/stubs/proot-distro-guest-scripts" "$T/istubs/proot-distro"
printf '#!/bin/bash\nexit 0\n' > "$T/istubs/termux-reload-settings"
printf '#!/bin/bash\necho "rootbridge $*" >> "$STUB_LOG"\nexit 1\n' > "$T/istubs/rootbridge"
printf '#!/bin/bash\nexit 1\n' > "$T/istubs/tmux"   # no session: uninstall.sh must never end a real one
# the side key reader is a file: setsid "starts" it (never the real reader, it runs su), pkill ends it (unless STUB_READER_STAYS=1),
# pgrep -f <the reader> sees it (unless STUB_READER_DIES=1: it left right after the start)
cat > "$T/istubs/pkill" <<'EOF'
#!/bin/bash
echo "pkill $*" >> "$STUB_LOG"
[ "${STUB_READER_STAYS:-0}" = 1 ] || rm -f "$STUB_LOG.reader"
exit 1
EOF
printf '#!/bin/bash\necho "setsid $*" >> "$STUB_LOG"\n[ "${STUB_READER_DIES:-0}" = 1 ] || : > "$STUB_LOG.reader"\nexit 0\n' > "$T/istubs/setsid"
printf '#!/bin/bash\ncase "$*" in *-ptt*) [ -e "$STUB_LOG.reader" ] ;; *) exit 1 ;; esac\n' > "$T/istubs/pgrep"
# PulseAudio: the installer may end or start it (rootbridge voice stop|start); never the real one of the device
printf '#!/bin/bash\necho "pulseaudio $*" >> "$STUB_LOG"\n[ "$1" = --check ] && exit 1\nexit 0\n' > "$T/istubs/pulseaudio"
printf '#!/bin/bash\necho "pactl $*" >> "$STUB_LOG"\nexit 1\n' > "$T/istubs/pactl"
chmod +x "$T/istubs"/*
export STUB_GROOT="$GROOT" STUB_GUEST_ROOT="$T/iguest"
ILOG="$T/i.log"
irun() {   # irun [args...]: Termux part and guest part (staging root); HOME/PREFIX stay between runs
    rm -rf "$T/iguest"; : > "$ILOG"
    STUB_LOG="$ILOG" HOME="$H" PREFIX="$P" PATH="$T/istubs:$PATH" ROOTBRIDGE_ALLOW_GUEST=1 BRIDGE_DIR="$H/.rootbridge" \
        bash "$INSTALL" --no-boot --no-migrate --no-deps-check --no-extra-keys --no-colors --no-setup "$@" > "$T/install.log" 2>&1 < /dev/null
    IRC=$?
}
ICFG="$H/.config/termux-rootbridge/config"
iget() { sed -n "s/^$1=//p" "$ICFG" 2>/dev/null | tail -n 1; }
PA="$H/.config/pulse/default.pa"
guestargs() { grep 'install-guest.sh' "$ILOG" | tail -n 1; }

irun
check "install.sh ohne Option: läuft"                      0 "$IRC"
check "install.sh: Vorlesen beim ersten Mal nur die Kurzfassung, SPEAK_SHORT=set" "ja set" "$(has "$H/.rootbridge/speak-first") $(iget SPEAK_SHORT)"
rm -f "$H/.rootbridge/speak-first"   # as rootbridge voice speak all
irun
check "install.sh: danach bleibt die eigene Wahl (die ganze Antwort)" nein "$(has "$H/.rootbridge/speak-first")"
check "install.sh: default.pa angelegt"                    ja "$(has "$PA")"
check "install.sh: default.pa bindet Termux' eigene Datei ein (PREFIX eingesetzt)" 1 "$(count "$PA" "^\.include $P/etc/pulse/default.pa$")"
check "install.sh: default.pa: TCP nur auf 127.0.0.1 (listen)" 1 "$(count "$PA" '^load-module module-native-protocol-tcp listen=127.0.0.1$')"
check "install.sh: default.pa: kein anonymer Zugang, keine IP-Liste (beide umgehen das Cookie)" 0 "$(grep -v '^#' "$PA" | grep -c 'auth-anonymous\|auth-ip-acl')"
check "install.sh: default.pa lädt die Mikrofonquelle, 200 %" "1 1" "$(count "$PA" '^load-module module-sles-source$') $(count "$PA" '^set-source-volume OpenSL_ES_source 131072$')"
check "install.sh: default.pa: Fehler der Quelle stoppen PulseAudio nicht (.nofail)" 1 "$(count "$PA" '^\.nofail$')"
check "install.sh: kein @PREFIX@ mehr in default.pa"       0 "$(count "$PA" '@PREFIX@')"
check "install.sh: kein Seitentasten-Leser ohne --sidekey" nein "$(has "$P/bin/sidekey-ptt")"
check "install.sh: gibt --voice yes an den Gast"           1 "$(guestargs | grep -c -- '--voice yes')"
check "install.sh: Gast hat die Tastenbelegung"            1 "$(count "$T/iguest/root/.claude/keybindings.json" 'voice:pushToTalk')"
check "install.sh: nichts über VOICE/SIDEKEY gespeichert"  "" "$(iget VOICE)$(iget SIDEKEY)"
check "install.sh: nicht auf einem Terminal: Hinweis auf rootbridge voice grant" 1 "$(count "$T/install.log" 'rootbridge voice grant')"
check "install.sh: nicht auf einem Terminal: kein Root-Befehl" 0 "$(count "$ILOG" '^rootbridge voice')"
check "install.sh: Abschlussmeldung nennt /voice und ptt"  1 "$(count "$T/install.log" "^Sprache: /voice.*ptt start")"
check "install.sh: Abschlussmeldung nennt das Vorlesen"    1 "$(count "$T/install.log" "^Vorlesen: .*rootbridge voice speak")"
check "install.sh: Widgets Vorlesen und Stopp in tasks/ (Hintergrund)" "ja ja" "$(has "$H/.shortcuts/tasks/Vorlesen") $(has "$H/.shortcuts/tasks/Stopp")"
check "install.sh: Widget Vorlesen schaltet um, Stopp stoppt" "1 1" "$(count "$H/.shortcuts/tasks/Vorlesen" '^msg="$(rootbridge voice speak toggle') $(count "$H/.shortcuts/tasks/Stopp" '^exec rootbridge voice speak stop$')"
check "install.sh: Gast hat speak.py, die englischen Wörter, speak-server.py und rootbridge-speak" "ja ja ja ja" "$(has "$T/iguest/usr/local/lib/termux-rootbridge/speak.py") $(has "$T/iguest/usr/local/lib/termux-rootbridge/speak-english.txt") $(has "$T/iguest/usr/local/lib/termux-rootbridge/speak-server.py") $(has "$T/iguest/usr/local/bin/rootbridge-speak")"
check "install.sh: Gast-Hooks Stop (vorlesen), PreToolUse (Zwischenstand), kein Stopp beim Absenden" "1 1 0" "$(count "$T/iguest/etc/claude-code/managed-settings.json" 'speak.py --hook') $(count "$T/iguest/etc/claude-code/managed-settings.json" 'speak.py --progress') $(count "$T/iguest/etc/claude-code/managed-settings.json" 'speak.py --stop')"
irun --no-voice
check "install.sh --no-voice: Widgets Vorlesen und Stopp entfernt" "nein nein" "$(has "$H/.shortcuts/tasks/Vorlesen") $(has "$H/.shortcuts/tasks/Stopp")"
check "install.sh --no-voice: Gast ohne Vorlesen"          "nein nein nein nein 0" "$(has "$T/iguest/usr/local/lib/termux-rootbridge/speak.py") $(has "$T/iguest/usr/local/lib/termux-rootbridge/speak-english.txt") $(has "$T/iguest/usr/local/lib/termux-rootbridge/speak-server.py") $(has "$T/iguest/usr/local/bin/rootbridge-speak") $(count "$T/iguest/etc/claude-code/managed-settings.json" 'speak.py')"
printf '#!/bin/sh\necho mine\n' > "$H/.shortcuts/tasks/Stopp"
irun --no-voice
check "install.sh --no-voice: ein eigenes Widget Stopp bleibt" ja "$(has "$H/.shortcuts/tasks/Stopp")"
rm -f "$H/.shortcuts/tasks/Stopp"
rm -f "$H/.config/pulse"/default.pa.bak-*   # --no-voice above: neither, our default.pa went with a backup
irun --voice
check "install.sh --voice: Widgets wieder da"              "ja ja" "$(has "$H/.shortcuts/tasks/Vorlesen") $(has "$H/.shortcuts/tasks/Stopp")"
check "install.sh: keine Backup-Datei bei der ersten Installation" 0 "$(baks "$H/.config/pulse/*bak*")"

irun
check "install.sh zweimal: default.pa unverändert, kein Backup" 0 "$(baks "$H/.config/pulse/*bak*")"

# an older version of our file is replaced, with a backup; a file of the user stays
sed -i 's/131072/65536/' "$PA"
irun
check "install.sh: alte Fassung unserer default.pa wird ersetzt" 1 "$(count "$PA" '131072')"
check "install.sh: ... mit Backup"                         1 "$(baks "$H/.config/pulse/default.pa.bak*")"
rm -f "$H/.config/pulse"/default.pa.bak-*
printf '# my own pulse setup\nload-module module-null-sink\n' > "$PA"
irun
check "install.sh: eigene default.pa bleibt"               "# my own pulse setup" "$(head -n 1 "$PA")"
check "install.sh: eigene default.pa: Meldung"             1 "$(count "$T/install.log" 'deine eigene Datei')"
rm -f "$PA"

# --no-voice: stored, nothing of voice is set up, the guest hears it
irun --no-voice
check "--no-voice: läuft, VOICE=off gespeichert"           "0 off" "$IRC $(iget VOICE)"
check "--no-voice: keine default.pa"                       nein "$(has "$PA")"
check "--no-voice: gibt --voice no an den Gast"            1 "$(guestargs | grep -c -- '--voice no')"
check "--no-voice: Gast ohne Tastenbelegung"               nein "$(has "$T/iguest/root/.claude/keybindings.json")"
check "--no-voice: Meldung"                                1 "$(count "$T/install.log" 'übersprungen (--no-voice, --no-speak)')"
check "--no-voice ohne Vorlese-Wahl: Vorlesen folgt, an den Gast" 1 "$(guestargs | grep -c -- '--voice no --speak no')"
irun
check "ohne Option nach --no-voice: bleibt aus (Konfig)"   "0 nein" "$IRC $(has "$PA")"
check "ohne Option nach --no-voice: Meldung aus der Konfig" 1 "$(count "$T/install.log" 'Sprache: abgewählt')"
# reading aloud without dictation, and dictation without reading aloud
irun --no-voice --speak
check "nur Vorlesen: PulseAudio-Konfig, Widgets, an den Gast" "0 on ja ja 1" "$IRC $(iget SPEAK) $(has "$PA") $(has "$H/.shortcuts/tasks/Vorlesen") $(guestargs | grep -c -- '--voice no --speak yes')"
check "nur Vorlesen: keine Mikrofon-Berechtigung"          0 "$(count "$T/install.log" 'Mikrofon-Berechtigung')"
check "nur Vorlesen: default.pa ohne Mikrofonquelle, mit Marke" "0 1" "$(count "$PA" '^load-module module-sles-source\|OpenSL_ES_source') $(count "$PA" 'termux-rootbridge voice')"
check "nur Vorlesen: Quellen aus Termux' default.pa entladen, vor dem Zugang für den Gast" "ja" \
      "$(awk '/^unload-module module-sles-source$/ { u = NR } /^load-module module-native-protocol-tcp/ { l = NR } END { print (u && u < l) ? "ja" : "nein" }' "$PA")"
check "nur Vorlesen: daemon.conf sperrt das Nachladen von Modulen" 1 "$(count "$H/.config/pulse/daemon.conf" '^allow-module-loading = no$')"
irun --voice --no-speak
check "nur Spracheingabe: default.pa wieder mit Mikrofonquelle" 1 "$(count "$PA" '^load-module module-sles-source$')"
check "nur Spracheingabe: unsere daemon.conf weg, der Neustart meldet keinen Fehler" "nein 1 0" \
      "$(has "$H/.config/pulse/daemon.conf") $(count "$T/install.log" 'entfernt: .*daemon.conf') $(count "$T/install.log" 'nicht neu starten')"
irun --no-voice --speak
echo 'flat-volumes = no' >> "$H/.config/pulse/daemon.conf"
irun --no-voice --speak
check "nur Vorlesen zweimal: deine Zeile in unserer daemon.conf bleibt" "1 1" \
      "$(count "$H/.config/pulse/daemon.conf" '^flat-volumes = no$') $(count "$H/.config/pulse/daemon.conf" '^allow-module-loading = no$')"
irun --voice --no-speak
check "dann Spracheingabe: nur unsere Zeilen gehen, deine bleibt" "flat-volumes = no 0" \
      "$(cat "$H/.config/pulse/daemon.conf") $(count "$H/.config/pulse/daemon.conf" 'termux-rootbridge\|allow-module-loading')"
rm -f "$H/.config/pulse/daemon.conf" "$H/.config/pulse"/daemon.conf.bak-*
printf 'flat-volumes = no\n' > "$H/.config/pulse/daemon.conf"
irun --no-voice --speak
check "nur Vorlesen, eigene daemon.conf: deine Zeile bleibt, unsere Sperre kommt dazu" "1 1 1" \
      "$(count "$H/.config/pulse/daemon.conf" '^flat-volumes = no$') $(count "$H/.config/pulse/daemon.conf" '^allow-module-loading = no$') $(count "$H/.config/pulse/daemon.conf" 'termux-rootbridge voice')"
printf 'allow-module-loading = no\n' > "$H/.config/pulse/daemon.conf"   # yours already
irun --no-voice --speak
check "nur Vorlesen, eigene Sperre schon da: nichts dazu" "allow-module-loading = no" "$(cat "$H/.config/pulse/daemon.conf")"
irun --voice --no-speak
check "dann Spracheingabe: deine eigene Sperre bleibt"    "allow-module-loading = no" "$(cat "$H/.config/pulse/daemon.conf")"
rm -f "$H/.config/pulse/daemon.conf" "$H/.config/pulse"/daemon.conf.bak-*
irun --voice --no-speak
check "nur Spracheingabe: Widgets weg, an den Gast"        "0 off nein 1" "$IRC $(iget SPEAK) $(has "$H/.shortcuts/tasks/Vorlesen") $(guestargs | grep -c -- '--voice yes --speak no')"
check "nur Spracheingabe: Gast mit Tastenbelegung"          ja "$(has "$T/iguest/root/.claude/keybindings.json")"
irun --speak
irun --voice
check "--voice: wieder an, VOICE=on gespeichert"           "0 on ja" "$IRC $(iget VOICE) $(has "$PA")"
irun
check "ohne Option nach --voice: bleibt an"                ja "$(has "$PA")"

# neither reading aloud nor dictation: our default.pa goes, with a backup (you may have changed it)
rm -f "$H/.config/pulse"/default.pa.bak-*
printf '# termux-rootbridge voice: ours\n# changed by me\n' > "$PA"
irun --no-voice --no-speak
check "weder noch: unsere default.pa weg, mit Sicherung"   "nein 1" "$(has "$PA") $(grep -l 'changed by me' "$H/.config/pulse"/default.pa.bak-* 2>/dev/null | wc -l | tr -d ' ')"
rm -f "$H/.config/pulse"/default.pa.bak-*
irun --voice --speak

# without Claude Code there is no /voice
rm -f "$PA"
irun --no-claude
check "--no-claude: keine Sprachsteuerung (keine default.pa)" "0 nein" "$IRC $(has "$PA")"
check "--no-claude: gibt --voice no an den Gast"           1 "$(guestargs | grep -c -- '--voice no')"
irun --claude

# --sidekey
irun --sidekey
check "--sidekey: läuft, SIDEKEY=on gespeichert"           "0 on" "$IRC $(iget SIDEKEY)"
check "--sidekey: sidekey-ptt installiert, ausführbar"     "ja ja" "$(has "$P/bin/sidekey-ptt") $([ -x "$P/bin/sidekey-ptt" ] && echo ja || echo nein)"
check "--sidekey: Shebang zeigt auf das Python von Termux" "#!$P/bin/python3" "$(head -n 1 "$P/bin/sidekey-ptt")"
check "--sidekey: Meldung zum Langdruck 'Nothing'"         1 "$(count "$T/install.log" "Langdruck auf 'Nothing'")"
check "--sidekey (HEADSET offen: die Headset-Taste folgt wie bisher): beide Leser neu gestartet" "1 1 1 1" "$(count "$ILOG" "^pkill -f .*python.* $P/bin/sidekey-ptt") $(count "$ILOG" "^setsid nohup $P/bin/sidekey-ptt$") $(count "$ILOG" "^setsid nohup $P/bin/headset-ptt$") $(count "$T/install.log" 'Seitentaste: Leser gestartet')"
check "--sidekey: der gemeinsame Teil der Leser liegt bei der Bibliothek" ja "$(has "$P/lib/termux-rootbridge/keyreader.py")"
STUB_READER_STAYS=1 irun --sidekey
check "--sidekey: alter Leser endet nicht, kein zweiter, Meldung" "0 1" "$(count "$ILOG" '^setsid nohup .*sidekey-ptt') $(count "$T/install.log" 'Seitentaste: der alte Leser läuft noch')"
rm -f "$ILOG.reader"
STUB_READER_DIES=1 irun --sidekey
check "--sidekey: neuer Leser endet sofort, Meldung"        "1 1" "$(count "$ILOG" '^setsid nohup .*sidekey-ptt') $(count "$T/install.log" 'Seitentaste: Start fehlgeschlagen')"
irun
check "ohne Option nach --sidekey: bleibt installiert (Konfig)" "ja" "$(has "$P/bin/sidekey-ptt")"
check "ohne Option nach --sidekey: Meldung aus der Konfig" 1 "$(count "$T/install.log" 'Seitentaste: an (aus der Konfig')"
irun --no-sidekey
check "--no-sidekey: entfernt, SIDEKEY=off gespeichert"    "nein off" "$(has "$P/bin/sidekey-ptt") $(iget SIDEKEY)"
check "--no-sidekey: beendet einen laufenden Leser, startet keinen" "1 0" "$(count "$ILOG" "^pkill -f .*python.* $P/bin/sidekey-ptt") $(count "$ILOG" "^setsid nohup .*sidekey-ptt")"
irun
check "ohne Option nach --no-sidekey: bleibt aus"          nein "$(has "$P/bin/sidekey-ptt")"
irun --sidekey --no-voice
check "--sidekey --no-voice: abgelehnt (Exit 2)"           2 "$IRC"
irun --no-voice
irun --sidekey
check "--sidekey bei gespeichertem VOICE=off: kein Leser, Meldung" "nein 1" "$(has "$P/bin/sidekey-ptt") $(count "$T/install.log" 'Seitentaste: ohne die Sprachsteuerung nicht eingerichtet')"
irun --voice --no-sidekey

# --headset / --home-key: the headset key alone, both keys in one reader; the Home key needs a terminal for its root step
irun --headset
check "--headset: HEADSET=on, Leser nur für die Headset-Taste" "0 on 1 0" "$IRC $(iget HEADSET) $(count "$ILOG" "^setsid nohup $P/bin/headset-ptt$") $(count "$ILOG" "^setsid nohup .*sidekey-ptt")"
check "--headset: headset-ptt installiert, Shebang Termux-Python" "ja #!$P/bin/python3" "$(has "$P/bin/headset-ptt") $(head -n 1 "$P/bin/headset-ptt")"
check "--headset: Abschlussmeldung zur Headset-Taste"      1 "$(count "$T/install.log" '^Headset-Taste: Langdruck')"
irun --sidekey
check "--sidekey nach --headset: je ein Leser"              "1 1" "$(count "$ILOG" "^setsid nohup $P/bin/sidekey-ptt$") $(count "$ILOG" "^setsid nohup $P/bin/headset-ptt$")"
irun --no-sidekey --no-headset
check "--no-sidekey --no-headset: Leser entfernt"          "nein nein off off" "$(has "$P/bin/sidekey-ptt") $(has "$P/bin/headset-ptt") $(iget SIDEKEY) $(iget HEADSET)"
irun --home-key
check "--home-key: HOMEKEY=on, ohne Terminal nur der Hinweis" "0 on 1 0" "$IRC $(iget HOMEKEY) $(count "$T/install.log" 'rootbridge voice assistant on') $(count "$ILOG" '^rootbridge voice assistant')"
irun --no-home-key
check "--no-home-key nach --home-key: Hinweis zum Zurücknehmen" "off 1" "$(iget HOMEKEY) $(count "$T/install.log" 'rootbridge voice assistant off')"
irun
check "ohne Option nach --no-home-key: kein Hinweis mehr"  0 "$(count "$T/install.log" 'voice assistant')"
irun --home-key
irun --no-voice
check "--no-voice bei HOMEKEY=on: Rolle zurück (Hinweis), HOMEKEY bleibt on" "1 on" "$(count "$T/install.log" 'rootbridge voice assistant off') $(iget HOMEKEY)"
irun --no-voice
check "--no-voice wiederholt: kein Hinweis mehr"          0 "$(count "$T/install.log" 'voice assistant')"
irun --voice
check "--voice wieder an: die Rolle wird wieder gesetzt (Hinweis)" 1 "$(count "$T/install.log" 'rootbridge voice assistant on')"
irun --no-home-key
check "--no-home-key wiederholt: nimmt die Rolle trotzdem zurück (Hinweis)" 1 "$(count "$T/install.log" 'rootbridge voice assistant off')"
irun --no-voice --no-home-key
check "--no-home-key ohne Sprache: auch dann der Hinweis"   1 "$(count "$T/install.log" 'rootbridge voice assistant off')"
irun --voice
# a config from before HEADSET: SIDEKEY=on read the headset key as well, and an update keeps that
sed -i '/^HEADSET=/d; /^SIDEKEY=/d' "$ICFG"; echo SIDEKEY=on >> "$ICFG"
irun
check "alte Konfig mit SIDEKEY=on ohne HEADSET: beide Tasten werden weiter gelesen" "1 1" "$(count "$ILOG" "^setsid nohup $P/bin/sidekey-ptt$") $(count "$ILOG" "^setsid nohup $P/bin/headset-ptt$")"
irun --no-sidekey --no-headset

# a file of the user called sidekey-ptt is not ours: --no-sidekey leaves it
printf '#!/bin/sh\necho mine\n' > "$P/bin/sidekey-ptt"
irun --no-sidekey
check "--no-sidekey: ein fremdes Programm gleichen Namens bleibt" "ja" "$(has "$P/bin/sidekey-ptt")"
rm -f "$P/bin/sidekey-ptt"

# the root step on a terminal (ROOTBRIDGE_FORCE_INTERACTIVE stands in for one): only with --setup and only when the microphone is missing
# (an installed rootbridge needs a bash at $P/bin/bash: linked above)
SP="$T/sp"; SH="$T/sh"; rm -rf "$SP" "$SH"; mkdir -p "$SP/bin" "$SP/etc/pulse" "$SH" "$T/sstubs"
ln -sf "$(command -v bash)" "$SP/bin/bash"
for c in tmux proot-distro termux-open-url; do printf '#!/bin/bash\nexit 0\n' > "$T/sstubs/$c"; done
cat > "$T/sstubs/pkg" <<'EOF'
#!/bin/bash
echo "pkg $*" >> "$STUB_LOG"
# the package is "installed" when its program is in $PREFIX/bin
case "$*" in *pulseaudio*) printf '#!/bin/sh\n' > "$PREFIX/bin/pulseaudio"; chmod +x "$PREFIX/bin/pulseaudio" ;; esac
exit 0
EOF
cp "$T/vstubs/su" "$T/sstubs/su"
# install.sh runs `rootbridge voice start`, which ends PulseAudio servers it finds: pgrep must be the stub (it lists only the
# servers of this test), or the test ends the real PulseAudio of the device it runs on
cp "$T/vstubs/pgrep" "$T/vstubs/pkill" "$T/sstubs/"
chmod +x "$T/sstubs"/*
mkdir -p "$T/sbindir"
cp "$T/vstubs/pulseaudio" "$T/vstubs/pactl" "$T/sbindir/"   # the programs the voice code finds in the PATH: never the real ones
sinst() {   # sinst [env VAR=..] [args]: install.sh with real setup, no guest; the root step runs as on a terminal
    reset_pa; : > "$ILOG"; rm -f "$SP/bin/pulseaudio"
    env HOME="$SH" PREFIX="$SP" PATH="$T/sbindir:$T/sstubs:$PATH" ROOTBRIDGE_ALLOW_GUEST=1 BRIDGE_DIR="$SH/.rootbridge" \
        STUB_LOG="$ILOG" STUB_STATE="$T/state" RB_SU="$T/sstubs/su" \
        ROOTBRIDGE_FORCE_INTERACTIVE=1 "$@" > "$T/install.log" 2>&1 < /dev/null
    IRC=$?
}
sinst bash "$INSTALL" --no-guest --no-migrate --no-extra-keys --no-colors --no-boot
check "Setup: läuft"                                       0 "$IRC"
check "Setup: pkg install -y pulseaudio"                   1 "$(count "$ILOG" '^pkg install -y .*pulseaudio$')"
check "Setup: pulseaudio ohne empfohlene Pakete"          1 "$(count "$ILOG" '^pkg install -y .*-o APT::Install-Recommends=false pulseaudio$')"
check "Setup am Terminal: Mikrofon fehlt, su -c pm grant"  1 "$(count "$ILOG" '^su -c pm grant com.termux.api android.permission.RECORD_AUDIO$')"
check "Setup am Terminal: Quelle ist danach da"            ja "$(has "$T/state/source")"
sinst bash "$INSTALL" --no-guest --no-migrate --no-extra-keys --no-colors --no-boot --no-voice
check "Setup --no-voice: kein pulseaudio-Paket, kein su"   "0 0" "$(count "$ILOG" '^pkg install.*pulseaudio') $(count "$ILOG" '^su ')"
# the permission is there already (the source exists after the start): no root command
reset_pa; touch "$T/state/perm"
: > "$ILOG"; rm -f "$SP/bin/pulseaudio"
env HOME="$SH" PREFIX="$SP" PATH="$T/sbindir:$T/sstubs:$PATH" ROOTBRIDGE_ALLOW_GUEST=1 BRIDGE_DIR="$SH/.rootbridge" \
    STUB_LOG="$ILOG" STUB_STATE="$T/state" RB_SU="$T/sstubs/su" \
    ROOTBRIDGE_FORCE_INTERACTIVE=1 bash "$INSTALL" --no-guest --no-migrate --no-extra-keys --no-colors --no-boot --voice > "$T/install.log" 2>&1 < /dev/null
check "Setup mit Berechtigung: kein Root-Befehl"           0 "$(count "$ILOG" '^su ')"
check "Setup mit Berechtigung: Meldung 'Mikrofon: ok'"     1 "$(count "$T/install.log" 'Mikrofon: ok')"
sinst env PA_LIMIT=1 STUB_HANG=1 bash "$INSTALL" --no-guest --no-migrate --no-extra-keys --no-colors --no-boot --voice
check "Setup, PulseAudio hängt: sagt es, geht ohne Mikrofon weiter, kein Root-Befehl" "0 1 1 0" \
    "$IRC $(count "$T/install.log" 'PulseAudio läuft, antwortet aber nicht') $(count "$T/install.log" 'Es geht ohne Mikrofon weiter') $(count "$ILOG" '^su ')"
sinst env PA_LIMIT=4 STUB_HANG_LOAD=1 bash "$INSTALL" --no-guest --no-migrate --no-extra-keys --no-colors --no-boot --voice
check "Setup, PulseAudio hängt erst beim Laden des Mikrofons: ebenso" "0 1 1 0" \
    "$IRC $(count "$T/install.log" 'PulseAudio antwortet nicht') $(count "$T/install.log" 'Es geht ohne Mikrofon weiter') $(count "$ILOG" '^su ')"
# --no-setup never asks for root
sinst bash "$INSTALL" --no-guest --no-migrate --no-extra-keys --no-colors --no-boot --no-setup --voice
check "--no-setup: kein Root-Befehl"                       0 "$(count "$ILOG" '^su ')"
check "ohne Antwort am Terminal: keine Taste gefragt-gespeichert" "" "$(sed -n 's/^\(SIDEKEY\|HOMEKEY\|HEADSET\)=//p' "$SH/.config/termux-rootbridge/config")"
# the questions for the keys, answered on the terminal: n (side key), Enter (Home: yes), j (headset)
ainst() {   # ainst <answers> [args]: like sinst, with the answers on stdin; only the key questions are asked here
    local answers="$1" phantom=--phantom-killer-on; shift
    [[ " $* " == *" --phantom-killer-"* ]] || grep -qs '^PHANTOM_KILLER=' "$SCFG" && phantom=""
    reset_pa; : > "$ILOG"; rm -f "$SP/bin/pulseaudio"
    printf '%s' "$answers" | env HOME="$SH" PREFIX="$SP" PATH="$T/sbindir:$T/sstubs:$PATH" ROOTBRIDGE_ALLOW_GUEST=1 \
        BRIDGE_DIR="$SH/.rootbridge" STUB_LOG="$ILOG" STUB_STATE="$T/state" RB_SU="$T/sstubs/su" \
        ROOTBRIDGE_FORCE_INTERACTIVE=1 bash "$INSTALL" --no-guest --no-migrate --no-extra-keys --no-colors --no-boot \
        --claude --codex --no-opencode --no-mods --no-cross-session --speak --voice --language de ${phantom:+"$phantom"} "$@" > "$T/install.log" 2>&1
    IRC=$?
}
SCFG="$SH/.config/termux-rootbridge/config"
sget() { sed -n "s/^$1=//p" "$SCFG" | tail -n 1; }
ainst $'n\n\nj\n' --no-headset
check "Fragen: Seitentaste n, Home Enter (ja); Headset per Option, nicht gefragt" "0 off on off" "$IRC $(sget SIDEKEY) $(sget HOMEKEY) $(sget HEADSET)"
check "Fragen: zwei Fragen, keine zur Headset-Taste"      "1 1 0" "$(count "$T/install.log" 'Seitentaste als Push to Talk') $(count "$T/install.log" 'Langer Druck auf Home') $(count "$T/install.log" 'Kabel-Headsets')"
check "Home-Taste am Terminal: Assistenten-Rolle per su"   1 "$(count "$ILOG" '^su -c cmd role add-role-holder --user 0 android.app.role.ASSISTANT com.termux$')"
ainst ''
check "Fragen beantwortet: zweiter Lauf fragt nicht mehr, die Rolle wird erneut gesetzt" "0 0 1" \
      "$(count "$T/install.log" 'Seitentaste als Push to Talk') $(count "$T/install.log" 'Langer Druck auf Home') $(count "$ILOG" '^su -c cmd role add-role-holder')"
ainst '' --no-home-key
check "--no-home-key am Terminal: Rolle per su zurückgenommen" "off 1" "$(sget HOMEKEY) $(count "$ILOG" '^su -c cmd role remove-role-holder --user 0 android.app.role.ASSISTANT com.termux$')"
# Android's phantom process killer: off on every run; on again stays pending (restore) until it worked
ainst '' --phantom-killer-off
check "Phantom Killer aus: per su, gespeichert"           "off 1" "$(sget PHANTOM_KILLER) $(count "$ILOG" 'settings_enable_monitor_phantom_procs false')"
ainst ''
check "Phantom Killer: jeder Lauf schaltet ihn erneut aus" "off 1" "$(sget PHANTOM_KILLER) $(count "$ILOG" 'settings_enable_monitor_phantom_procs false')"
STUB_SU_FAIL=1 ainst '' --phantom-killer-on
check "Phantom Killer an, Root verweigert: bleibt vorgemerkt" "restore 1" "$(sget PHANTOM_KILLER) $(count "$T/install.log" 'rootbridge phantom-killer on')"
ainst ''
check "Phantom Killer: der nächste Lauf holt es nach"     "on 1" "$(sget PHANTOM_KILLER) $(count "$ILOG" 'settings delete global settings_enable_monitor_phantom_procs')"
ainst ''
check "Phantom Killer an: danach kein Root-Befehl mehr"   "on 0" "$(sget PHANTOM_KILLER) $(count "$ILOG" 'phantom')"
: > "$(dirname "$SCFG")/phantom-killer-off"   # rootbridge phantom-killer off by hand
ainst '' --phantom-killer-on
check "Phantom Killer von Hand aus, dann --phantom-killer-on: zurück zum Standard" "on 1" \
      "$(sget PHANTOM_KILLER) $(count "$ILOG" 'settings delete global settings_enable_monitor_phantom_procs')"

# =========================================================================== 5. install-guest.sh
GA="$T/ga"; rm -rf "$GA"; mkdir -p "$GA"
gi() {   # gi <root> [args]: the guest installer against a staging root
    local r="$1"; shift
    bash "$GUEST" --src "$ROOT/guest" --root "$r" "$@" > "$T/guest.log" 2>&1
    GRC=$?
}
kb() { python3 -I -c "import json,sys; d=json.load(open(sys.argv[1])); print(json.dumps(d,sort_keys=True))" "$1"; }
sv() { python3 -I -c "import json,sys; print(json.dumps(json.load(open(sys.argv[1])).get('voice'),sort_keys=True))" "$1/root/.claude/settings.json"; }

gi "$GA" --claude yes --codex no
check "Gast frisch: läuft"                                 0 "$GRC"
check "Gast frisch: keybindings.json mit meta+k"           '{"$schema": "https://www.schemastore.org/claude-code-keybindings.json", "bindings": [{"bindings": {"meta+k": "voice:pushToTalk"}, "context": "Chat"}]}' "$(kb "$GA/root/.claude/keybindings.json")"
check "Gast frisch: .bashrc setzt PULSE_COOKIE (Cookie im Termux-Home)" 1 "$(count "$GA/root/.bashrc" '^\[ -r /data/data/com.termux/files/home/.config/pulse/cookie \] && export PULSE_COOKIE=')"
check "Gast frisch: voice in settings.json"                '{"enabled": true, "mode": "tap"}' "$(sv "$GA")"
MS="$GA/etc/claude-code/managed-settings.json"
hookcmd() { python3 -I -c "import json,sys; print(' '.join(h['command'] for e in json.load(open(sys.argv[1])).get('hooks',{}).get(sys.argv[2],[]) for h in e['hooks'] if 'speak.py' in h['command']))" "$1" "$2"; }
check "Gast frisch: Stop-Hook liest vor (mit Marker für die Deinstallation)" "/usr/bin/python3 -I /usr/local/lib/termux-rootbridge/speak.py --hook" "$(hookcmd "$MS" Stop)"
check "Gast frisch: UserPromptSubmit nur für Stoppwörter (Absenden unterbricht sonst nicht)" "/usr/bin/python3 -I /usr/local/lib/termux-rootbridge/speak.py --command" "$(hookcmd "$MS" UserPromptSubmit)"
check "Gast frisch: speak.py und rootbridge-speak"         "ja ja" "$(has "$GA/usr/local/lib/termux-rootbridge/speak.py") $(has "$GA/usr/local/bin/rootbridge-speak")"
check "Gast frisch: rootbridge-speak mit dem Python des Gasts" 1 "$(count "$GA/usr/local/bin/rootbridge-speak" '^exec /usr/bin/python3 -I .*/usr/local/lib/termux-rootbridge/speak.py')"
check "Gast frisch: CLAUDE.md, ein Block mit Code Quality und dem Text fürs Vorlesen" "1 1 1" \
      "$(count "$GA/root/.claude/CLAUDE.md" '^<!-- >>> termux-rootbridge >>> -->$') $(count "$GA/root/.claude/CLAUDE.md" '^## Code quality requirements') $(count "$GA/root/.claude/CLAUDE.md" '^## Answers read aloud')"
SKILL=etc/claude-code/.claude/skills/speak/SKILL.md
check "Gast frisch: der Befehl /speak, nur für dich, lesbar für alle" "1 644" "$(count "$GA/$SKILL" '^disable-model-invocation: true$') $(stat -c %a "$GA/$SKILL")"
# reading aloud and dictation apart
GS="$T/gs"; rm -rf "$GS"; mkdir -p "$GS"
gi "$GS" --claude yes --codex no --voice no --speak yes
check "Gast nur Vorlesen: speak.py, Stop-Hook, Text in CLAUDE.md" "0 ja 1 1" \
      "$GRC $(has "$GS/usr/local/lib/termux-rootbridge/speak.py") $(hookcmd "$GS/etc/claude-code/managed-settings.json" Stop | grep -c speak.py) $(count "$GS/root/.claude/CLAUDE.md" '^## Answers read aloud')"
check "Gast nur Vorlesen: Marke no-microphone (keine Aufnahme der Stimme)" ja "$(has "$GS/usr/local/lib/termux-rootbridge/no-microphone")"
rm -f "$GS/usr/local/lib/termux-rootbridge/no-microphone"; echo fremd > "$T/fremd"
ln -s "$T/fremd" "$GS/usr/local/lib/termux-rootbridge/no-microphone"
gi "$GS" --claude yes --codex no --voice no --speak yes
check "Gast nur Vorlesen: die Marke ersetzt einen Link, die Datei dahinter bleibt" "fremd -" \
      "$(cat "$T/fremd") $(ls -l "$GS/usr/local/lib/termux-rootbridge/no-microphone" | cut -c1)"
check "Gast nur Vorlesen: keine Tastenbelegung, kein voice, Cookie in .bashrc" "nein null 1" \
      "$(has "$GS/root/.claude/keybindings.json") $(sv "$GS") $(count "$GS/root/.bashrc" 'export PULSE_COOKIE=')"
# the language: Claude Code's setting (written when chosen in this run, else only where none is set), the texts, speak.py
GL="$T/gl"; rm -rf "$GL"; mkdir -p "$GL"
gi "$GL" --claude yes --codex no --voice yes --speak yes --language en --set-language
check "Gast Englisch: language english, Text englisch, speak.py liest Englisch" "0 \"english\" 1 0 en" \
      "$GRC $(python3 -I -c 'import json,sys; print(json.dumps(json.load(open(sys.argv[1])).get("language")))' "$GL/root/.claude/settings.json") $(count "$GL/root/.claude/CLAUDE.md" '^## Answers read aloud') $(count "$GL/root/.claude/CLAUDE.md" '^## Antworten werden vorgelesen') $(cat "$GL/usr/local/lib/termux-rootbridge/language")"
gi "$GL" --claude yes --codex no --voice yes --speak yes
check "Gast ohne --language: die eingestellte Sprache bleibt" en "$(cat "$GL/usr/local/lib/termux-rootbridge/language")"
gi "$GL" --claude yes --codex no --voice yes --speak yes --language de
check "Gast Deutsch ohne neue Wahl: die Einstellung english bleibt, Text und Vorlesen deutsch" "\"english\" 1 de" \
      "$(python3 -I -c 'import json,sys; print(json.dumps(json.load(open(sys.argv[1])).get("language")))' "$GL/root/.claude/settings.json") $(count "$GL/root/.claude/CLAUDE.md" '^## Antworten werden vorgelesen') $(cat "$GL/usr/local/lib/termux-rootbridge/language")"
GV="$T/gv"; rm -rf "$GV"; mkdir -p "$GV"
gi "$GV" --claude yes --codex no --voice yes --speak no
check "Gast nur Spracheingabe: Tastenbelegung und voice" "0 ja 1" "$GRC $(has "$GV/root/.claude/keybindings.json") $(sv "$GV" | grep -c tap)"
gi "$GS" --claude yes --codex no --voice yes --speak yes
check "Gast Vorlesen und Spracheingabe: Marke no-microphone weg" nein "$(has "$GS/usr/local/lib/termux-rootbridge/no-microphone")"
check "Gast nur Spracheingabe: kein speak.py, kein Stop-Hook, kein Text fürs Vorlesen" "nein 0 0" \
      "$(has "$GV/usr/local/lib/termux-rootbridge/speak.py") $(hookcmd "$GV/etc/claude-code/managed-settings.json" Stop | grep -c speak.py) $(count "$GV/root/.claude/CLAUDE.md" '^## Answers read aloud')"
KBSUM="$(cksum < "$GA/root/.claude/keybindings.json")"; SSUM="$(cksum < "$GA/root/.claude/settings.json")"
gi "$GA" --claude yes --codex no
check "Gast zweimal: keybindings.json unverändert"         "$KBSUM" "$(cksum < "$GA/root/.claude/keybindings.json")"
check "Gast zweimal: settings.json unverändert"            "$SSUM" "$(cksum < "$GA/root/.claude/settings.json")"
check "Gast zweimal: kein Backup der Tastenbelegung"       0 "$(baks "$GA/root/.claude/keybindings.json.bak*")"
check "Gast zweimal: Meldung 'schon gesetzt'"              1 "$(count "$T/guest.log" 'meta+k = voice:pushToTalk ist schon gesetzt')"

# the user's choices stay
GB="$T/gb"; rm -rf "$GB"; mkdir -p "$GB/root/.claude"
echo '{"voice":{"enabled":false,"mode":"tap"}}' > "$GB/root/.claude/settings.json"
echo '{"bindings":[{"context":"Chat","bindings":{"ctrl+t":"voice:pushToTalk"}}]}' > "$GB/root/.claude/keybindings.json"
gi "$GB" --claude yes --codex no
check "Gast: eigenes voice in settings.json bleibt"        '{"enabled": false, "mode": "tap"}' "$(sv "$GB")"
check "Gast: schon belegtes voice:pushToTalk bleibt"       '{"bindings": [{"bindings": {"ctrl+t": "voice:pushToTalk"}, "context": "Chat"}]}' "$(kb "$GB/root/.claude/keybindings.json")"
check "Gast: Meldung 'schon belegt'"                       1 "$(count "$T/guest.log" 'voice:pushToTalk ist schon belegt')"
# an existing file with other bindings gets the binding added (and a backup)
GC="$T/gc"; rm -rf "$GC"; mkdir -p "$GC/root/.claude"
echo '{"bindings":[{"context":"Chat","bindings":{"ctrl+g":null}},{"context":"Global","bindings":{"ctrl+o":"app:toggleTranscript"}}]}' > "$GC/root/.claude/keybindings.json"
gi "$GC" --claude yes --codex no
check "Gast: meta+k kommt in den Chat-Block, der Rest bleibt" '{"bindings": [{"bindings": {"ctrl+g": null, "meta+k": "voice:pushToTalk"}, "context": "Chat"}, {"bindings": {"ctrl+o": "app:toggleTranscript"}, "context": "Global"}]}' "$(kb "$GC/root/.claude/keybindings.json")"
check "Gast: ... mit Backup"                               1 "$(baks "$GC/root/.claude/keybindings.json.bak*")"
# Claude Code answers in German: the German texts
GH="$T/gh"; rm -rf "$GH"; mkdir -p "$GH/root/.claude"
echo '{"language":"German"}' > "$GH/root/.claude/settings.json"
gi "$GH" --claude yes --codex no
check "Gast language=German: CLAUDE.md auf Deutsch"        "1 1 0 0" \
      "$(count "$GH/root/.claude/CLAUDE.md" '^## Anforderungen an die Codequalität') $(count "$GH/root/.claude/CLAUDE.md" '^## Antworten werden vorgelesen') $(count "$GH/root/.claude/CLAUDE.md" '^## Code quality requirements') $(count "$GH/root/.claude/CLAUDE.md" '^## Answers read aloud')"
check "Gast language=German: die Versionsnummern auch"     "1 0" "$(count "$GH/root/.claude/CLAUDE.md" '^## Versionsnummern') $(count "$GH/root/.claude/CLAUDE.md" '^## Version Numbers')"
# meta+k is taken by something else
GD="$T/gd"; rm -rf "$GD"; mkdir -p "$GD/root/.claude"
echo '{"bindings":[{"context":"Chat","bindings":{"meta+k":"chat:other"}}]}' > "$GD/root/.claude/keybindings.json"
gi "$GD" --claude yes --codex no
check "Gast: meta+k anders belegt: Datei bleibt"           '{"bindings": [{"bindings": {"meta+k": "chat:other"}, "context": "Chat"}]}' "$(kb "$GD/root/.claude/keybindings.json")"
check "Gast: meta+k anders belegt: Hinweis"                1 "$(count "$T/guest.log" 'meta+k ist anders belegt')"
# not JSON
GE="$T/ge"; rm -rf "$GE"; mkdir -p "$GE/root/.claude"
echo 'not json {' > "$GE/root/.claude/keybindings.json"
gi "$GE" --claude yes --codex no
check "Gast: kaputte Datei bleibt, Installer läuft durch"  "0 not json {" "$GRC $(cat "$GE/root/.claude/keybindings.json")"
# switched off
GF="$T/gf"; rm -rf "$GF"; mkdir -p "$GF"
gi "$GF" --claude yes --codex no --voice no
check "Gast --voice no: .bashrc ohne PULSE_COOKIE"         0 "$(count "$GF/root/.bashrc" 'PULSE_COOKIE')"
check "Gast --voice no: keine Tastenbelegung, kein voice" "nein null" "$(has "$GF/root/.claude/keybindings.json") $(sv "$GF")"
check "Gast --voice no: kein Vorlesen (Programm, Hooks)"   "nein nein 0" "$(has "$GF/usr/local/lib/termux-rootbridge/speak.py") $(has "$GF/usr/local/bin/rootbridge-speak") $(count "$GF/etc/claude-code/managed-settings.json" 'speak.py')"
gi "$GA" --claude yes --codex no --voice no
check "Gast erst mit, dann --voice no: Vorlesen wieder weg" "nein nein 0" "$(has "$GA/usr/local/lib/termux-rootbridge/speak.py") $(has "$GA/usr/local/bin/rootbridge-speak") $(count "$MS" 'speak.py')"
check "Gast erst mit, dann --voice no: /speak weg, ohne leere Ordner" nein "$(has "$GA/etc/claude-code/.claude")"
mkdir -p "$GA/${SKILL%/*}"; echo mine > "$GA/$SKILL"; gi "$GA" --claude yes --codex no --voice no
check "Gast --voice no: ein eigener Befehl /speak bleibt" mine "$(cat "$GA/$SKILL")"
check "Gast --voice no: Text fürs Vorlesen weg, Code Quality bleibt" "0 1" "$(count "$GA/root/.claude/CLAUDE.md" '^## Answers read aloud') $(count "$GA/root/.claude/CLAUDE.md" '^## Code quality requirements')"
gi "$GA" --claude yes --codex no --voice no --guidelines no
check "Gast ohne Sprache und Richtlinien: CLAUDE.md (nur unser Block) weg" nein "$(has "$GA/root/.claude/CLAUDE.md")"
gi "$GA" --claude yes --codex no --voice yes --guidelines no
check "Gast nur mit Sprache: der Block hat nur den Text fürs Vorlesen" "1 0" "$(count "$GA/root/.claude/CLAUDE.md" '^## Answers read aloud') $(count "$GA/root/.claude/CLAUDE.md" '^## Code quality requirements')"
gi "$GA" --claude yes --codex no --voice no --guidelines yes
check "Gast --voice no: die Hooks von rootbridge bleiben"  2 "$(count "$MS" 'rootbridge-hook.py')"
gi "$GA" --claude yes --codex no
gi "$GA" --uninstall
check "Gast deinstalliert: Vorlesen weg"                   "nein nein" "$(has "$GA/usr/local/lib/termux-rootbridge/speak.py") $(has "$GA/usr/local/bin/rootbridge-speak")"
GG="$T/gg"; rm -rf "$GG"; mkdir -p "$GG"
gi "$GG" --claude no --codex yes
check "Gast ohne Claude Code: keine Tastenbelegung"        nein "$(has "$GG/root/.claude/keybindings.json")"
check "Gast ohne Claude Code: .bashrc ohne PULSE_COOKIE"   0 "$(count "$GG/root/.bashrc" 'PULSE_COOKIE')"
gi "$GG" --claude yes --voice maybe
check "Gast: --voice maybe wird abgelehnt"                 2 "$GRC"

# =========================================================================== 6. setup-guest.sh: sox
mkdir -p "$T/gstubs" "$T/ghome"
cat > "$T/gstubs/apt-get" <<'EOF'
#!/bin/bash
echo "apt-get $*" >> "$STUB_LOG"
exit 0
EOF
for c in python3 curl ssh gh; do printf '#!/bin/bash\nexit 0\n' > "$T/gstubs/$c"; done
printf '#!/bin/bash\nexit 0\n' > "$T/gstubs/git"
chmod +x "$T/gstubs"/*
mkdir -p "$T/gbin"
for c in bash sh mktemp rm ls timeout cat sed tr head tail dirname basename env mkdir chmod mv; do
    p="$(command -v "$c")" && ln -sf "$p" "$T/gbin/$c"
done
mkdir -p "$T/ghome/.local/bin"; printf '#!/bin/bash\nexit 0\n' > "$T/ghome/.local/bin/claude"; chmod +x "$T/ghome/.local/bin/claude"
printf 'x' > "$T/ca.crt"
# Piper: present (a venv with piper and the voice) unless a test removes it; never the real /opt/piper
PIPER="$T/piper"
piper_present() {
    mkdir -p "$PIPER/bin" "$PIPER/voices"
    printf '#!/bin/bash\nexit 0\n' > "$PIPER/bin/piper"; chmod +x "$PIPER/bin/piper"
    echo x > "$PIPER/voices/de_DE-kerstin-medium.onnx"; echo x > "$PIPER/voices/de_DE-kerstin-medium.onnx.json"
}
piper_present
# Articulino: present (a venv with python3 and the model) unless a test removes it; never the real /opt/articulino
ART="$T/articulino"
articulino_present() {
    mkdir -p "$ART/bin" "$ART/model/int8"
    printf '#!/bin/bash\nexit 0\n' > "$ART/bin/python3"; chmod +x "$ART/bin/python3"
    echo x > "$ART/model/int8/voice.onnx"
}
articulino_present
gs() {   # gs [args]: setup-guest.sh with everything present except what the test removes
    : > "$ILOG"
    env -i PATH="$T/gstubs:$T/gbin" HOME="$T/ghome" ROOTBRIDGE_GUEST_HOME="$T/ghome" ROOTBRIDGE_CA_BUNDLE="$T/ca.crt" STUB_LOG="$ILOG" \
        PIPER_DIR="$PIPER" STUB_PIPER="$PIPER" ARTICULINO_DIR="$ART" STUB_NO_VENV="${STUB_NO_VENV:-}" STUB_PIP_RC="${STUB_PIP_RC:-0}" \
        STUB_VOICE_RC="${STUB_VOICE_RC:-0}" bash "$SETUP" "$@" > "$T/setup.log" 2>&1
    SRC_RC=$?
}
gs --codex no
check "setup-guest: Claude Code und Voice: apt-get install sox libsox-fmt-pulse" "0 1" "$SRC_RC $(count "$ILOG" '^apt-get install -y --no-install-recommends sox libsox-fmt-pulse$')"
gs --codex no --voice no
check "setup-guest --voice no: kein sox"                   "0 0" "$SRC_RC $(count "$ILOG" 'sox')"
gs --claude no --codex yes
check "setup-guest ohne Claude Code: kein sox"             0 "$(count "$ILOG" 'sox')"
printf '#!/bin/bash\nexit 0\n' > "$T/gstubs/rec"; chmod +x "$T/gstubs/rec"
gs --codex no
check "setup-guest: rec ist da, kein apt für sox"          0 "$(count "$ILOG" 'sox')"
rm -f "$T/gstubs/rec"
gs --codex no --voice maybe
check "setup-guest --voice maybe: abgelehnt"               1 "$SRC_RC"
printf '#!/bin/bash\nexit 0\n' > "$T/gstubs/rec"; chmod +x "$T/gstubs/rec"
# Piper only when Articulino is missing or you said "nie" to the recording: the tests of Piper with "nie"
NEVER="$T/ghome/.local/share/rootbridge/voice-never"; mkdir -p "${NEVER%/*}"; : > "$NEVER"
gs --codex no
check "setup-guest: Piper und Stimme da, nichts zu tun"   "0 0 1" "$SRC_RC $(count "$ILOG" '.') $(count "$T/setup.log" 'piper ist schon installiert')"
# no Piper: a venv, pip install piper-tts, then the voice. python3 is a stub: -m venv fails with STUB_NO_VENV, else makes pip and python3
cat > "$T/gstubs/python3" <<'EOF'
#!/bin/bash
echo "python3 $*" >> "$STUB_LOG"
case "$*" in
    "-m venv "*) [ -z "${STUB_NO_VENV:-}" ] || exit 1   # Debian without python3-venv: "ensurepip is not available"
        mkdir -p "$3/bin"
        printf '#!/bin/bash\necho "pip $*" >> "$STUB_LOG"\nprintf "#!/bin/bash\\n" > "$STUB_PIPER/bin/piper"; chmod +x "$STUB_PIPER/bin/piper"\nexit "${STUB_PIP_RC:-0}"\n' > "$3/bin/pip"
        cat > "$3/bin/python3" <<'VPY'
#!/bin/bash
echo "venv-python3 $*" >> "$STUB_LOG"
# the downloader: both files into --download-dir ($4), a partial model and no .json with STUB_VOICE_RC
if [ "$2" = piper.download_voices ]; then
    if [ "${STUB_VOICE_RC:-0}" = 0 ]; then echo model > "$4/$5.onnx"; echo '{"audio": {"sample_rate": 22050}}' > "$4/$5.onnx.json"
    else echo teil > "$4/$5.onnx"; exit 1; fi
fi
exit 0
VPY
        chmod +x "$3/bin/pip" "$3/bin/python3" ;;
esac
exit 0
EOF
chmod +x "$T/gstubs/python3"
rm -rf "$PIPER"
gs --codex no
check "setup-guest ohne Piper: venv, pip install piper-tts" "0 1 1" "$SRC_RC $(count "$ILOG" "^python3 -m venv $PIPER$") $(count "$ILOG" '^pip install -q piper-tts$')"
check "setup-guest ohne Piper: lädt die Stimme kerstin-medium in einen Zwischenordner" 1 "$(count "$ILOG" "^venv-python3 -m piper.download_voices --download-dir $PIPER/voices/.download de_DE-kerstin-medium$")"
check "setup-guest: die Stimme liegt danach an ihrem Platz, ohne Zwischenordner" "ja ja nein" "$(has "$PIPER/voices/de_DE-kerstin-medium.onnx") $(has "$PIPER/voices/de_DE-kerstin-medium.onnx.json") $(has "$PIPER/voices/.download")"
check "setup-guest: venv geht: kein apt"                    0 "$(count "$ILOG" '^apt-get')"
rm -rf "$PIPER"
gs --codex no --voice no
check "setup-guest --voice no: kein Piper"                 "0 0" "$SRC_RC $(count "$ILOG" 'venv')"
gs --claude no --codex yes
check "setup-guest ohne Claude Code: kein Piper"           0 "$(count "$ILOG" 'venv')"
STUB_NO_VENV=1 gs --codex no
check "setup-guest ohne venv (Debian): apt-get install python3-venv" 1 "$(count "$ILOG" '^apt-get install -y --no-install-recommends python3-venv$')"
rm -rf "$PIPER"
STUB_PIP_RC=1 gs --codex no
check "setup-guest: pip scheitert, Fehler mit Hinweis"     "1 1" "$SRC_RC $(count "$T/setup.log" 'Piper ließ sich nicht installieren')"
rm -rf "$PIPER"
STUB_VOICE_RC=1 gs --codex no
check "setup-guest: Stimme scheitert, Fehler mit Hinweis"  "1 1" "$SRC_RC $(count "$T/setup.log" 'Stimme de_DE-kerstin-medium ließ sich nicht laden')"
check "setup-guest: ein halber Download gilt nicht als Stimme" "nein nein" "$(has "$PIPER/voices/de_DE-kerstin-medium.onnx") $(has "$PIPER/voices/.download")"
piper_present
gs --codex no
check "setup-guest: Articulino da, nichts zu tun"          "0 1 0" "$SRC_RC $(count "$T/setup.log" 'Articulino ist schon installiert') $(count "$ILOG" 'articulino')"
# no Articulino: a venv, huggingface_hub, the download of the fixed revision; the stub downloads nothing, so the check of
# SHA256SUMS fails: a hint, no model, no staging folder, and the setup still succeeds (Piper reads)
rm -rf "$ART"
gs --codex no
check "setup-guest ohne Articulino: venv und huggingface_hub" "0 1 1" "$SRC_RC $(count "$ILOG" "^python3 -m venv $ART$") $(count "$ILOG" '^pip install -q huggingface_hub$')"
check "setup-guest ohne Articulino: lädt die feste Revision" 1 "$(count "$ILOG" " eigenhand/Articulino-DE-EN-Realtime-Stream-TTS-ONNX a760ce8d513534111c7679751869fa4c45ef0e54 $ART/.download$")"
check "setup-guest: Articulino scheitert, Hinweis, kein Modell, weiter mit Piper" "0 1 nein nein" "$SRC_RC $(count "$T/setup.log" 'Articulino ließ sich nicht installieren') $(has "$ART/model") $(has "$ART/.download")"
# Articulino there and no "nie" (also before the recording): no Piper
rm -f "$NEVER"; articulino_present; rm -rf "$PIPER"
gs --codex no
check "setup-guest mit Articulino, ohne nie: kein Piper"   "0 1 0 nein" "$SRC_RC $(count "$T/setup.log" 'Piper wird nicht gebraucht') $(count "$ILOG" 'venv') $(has "$PIPER/bin/piper")"
# ... reading only (no microphone, so no voice can be recorded): Piper reads
gs --codex no --voice no --speak yes
check "setup-guest nur Vorlesen, mit Articulino: Piper"    "0 1" "$SRC_RC $(count "$ILOG" "^python3 -m venv $PIPER$")"
rm -rf "$PIPER"
# ... or when you ask for it
gs --codex no --piper yes
check "setup-guest --piper yes, mit Articulino: Piper"      "0 1" "$SRC_RC $(count "$ILOG" "^python3 -m venv $PIPER$")"
gs --codex no --piper maybe
check "setup-guest --piper maybe: abgelehnt"               1 "$SRC_RC"
# ... a Piper that is there gets the voice of the language
gs --codex no --language en
check "setup-guest, Piper da, --language en: lädt die Stimme" "0 1" "$SRC_RC $(count "$ILOG" 'piper.download_voices .* en_US-lessac-medium$')"
rm -rf "$PIPER"
# ... but Articulino fails: Piper reads
rm -rf "$ART"
gs --codex no
check "setup-guest: Articulino scheitert, ohne nie: Piper" "0 1 1" "$SRC_RC $(count "$T/setup.log" 'Articulino ließ sich nicht installieren') $(count "$ILOG" "^python3 -m venv $PIPER$")"
rm -rf "$ART"
gs --codex no --voice no
check "setup-guest --voice no: kein Articulino"            "0 0" "$SRC_RC $(count "$ILOG" 'articulino')"
articulino_present
printf '#!/bin/bash\nexit 0\n' > "$T/gstubs/python3"; chmod +x "$T/gstubs/python3"
rm -f "$T/gstubs/rec"; piper_present

# =========================================================================== 7. uninstall.sh
H2="$T/uh"; P2="$T/up"; mkdir -p "$H2/.config/pulse" "$P2/bin"
printf '#!/bin/sh\n# sidekey-ptt\n' > "$P2/bin/sidekey-ptt"
printf '#!/bin/sh\n# headset-ptt\n' > "$P2/bin/headset-ptt"
printf '# termux-rootbridge voice: x\n' > "$H2/.config/pulse/default.pa"
printf '# termux-rootbridge voice: x\nallow-module-loading = no\nflat-volumes = no\n' > "$H2/.config/pulse/daemon.conf"
run_un() { : > "$ILOG"; STUB_LOG="$ILOG" HOME="$H2" PREFIX="$P2" PATH="$T/istubs:$PATH" bash "$UNINSTALL" --no-guest > "$T/uninstall.log" 2>&1; }
mkdir -p "$H2/.shortcuts/tasks"
cp "$ROOT/termux/shortcuts/speak" "$H2/.shortcuts/tasks/Vorlesen"; cp "$ROOT/termux/shortcuts/speak-stop" "$H2/.shortcuts/tasks/Stopp"
printf '#!/bin/bash\necho "rootbridge $*" >> "$STUB_LOG"\nexit 0\n' > "$P2/bin/rootbridge"; chmod +x "$P2/bin/rootbridge"
run_un
check "uninstall: unser PulseAudio beendet, solange rootbridge noch da ist" 1 "$(count "$ILOG" '^rootbridge voice stop$')"
check "uninstall: beide Leser weg und beendet"            "nein nein 1 1" "$(has "$P2/bin/sidekey-ptt") $(has "$P2/bin/headset-ptt") $(count "$ILOG" '^pkill -f sidekey-ptt') $(count "$ILOG" '^pkill -f headset-ptt')"
check "uninstall: Widgets Vorlesen und Stopp weg"          "nein nein" "$(has "$H2/.shortcuts/tasks/Vorlesen") $(has "$H2/.shortcuts/tasks/Stopp")"
printf '#!/bin/sh\necho mine\n' > "$H2/.shortcuts/tasks/Stopp"
run_un
check "uninstall: ein eigenes Widget Stopp bleibt"         ja "$(has "$H2/.shortcuts/tasks/Stopp")"
check "uninstall: unsere default.pa weg, aus daemon.conf nur unsere Zeilen" "nein flat-volumes = no" \
      "$(has "$H2/.config/pulse/default.pa") $(cat "$H2/.config/pulse/daemon.conf")"
printf '# termux-rootbridge voice: x\nallow-module-loading = no\n' > "$H2/.config/pulse/daemon.conf"
run_un
check "uninstall: unsere daemon.conf ohne eigene Zeilen geht ganz" nein "$(has "$H2/.config/pulse/daemon.conf")"
printf '# my own\n' > "$H2/.config/pulse/default.pa"
printf '#!/bin/sh\necho mine\n' > "$P2/bin/sidekey-ptt"
run_un
check "uninstall: eigene default.pa bleibt"                ja "$(has "$H2/.config/pulse/default.pa")"
check "uninstall: fremdes sidekey-ptt bleibt"              ja "$(has "$P2/bin/sidekey-ptt")"
mkdir -p "$H2/.config/termux-rootbridge"; echo HOMEKEY=on > "$H2/.config/termux-rootbridge/config"
run_un
check "uninstall mit HOMEKEY=on: ohne Terminal der su-Befehl, der danach noch geht" 1 "$(count "$T/uninstall.log" "su -c 'cmd role remove-role-holder --user 0 android.app.role.ASSISTANT com.termux'")"
echo HOMEKEY=off > "$H2/.config/termux-rootbridge/config"
run_un
check "uninstall mit HOMEKEY=off: der Hinweis auch (ein früheres Zurücknehmen kann gescheitert sein)" 1 "$(count "$T/uninstall.log" "remove-role-holder")"
rm -rf "$H2/.config/termux-rootbridge"
run_un
check "uninstall ohne HOMEKEY: kein Hinweis"               0 "$(count "$T/uninstall.log" "remove-role-holder")"
mkdir -p "$H2/.config/termux-rootbridge"
echo "PHANTOM_KILLER=off" > "$H2/.config/termux-rootbridge/config"
run_un
check "uninstall: nur gespeichert, nie umgeschaltet (keine Marke): kein Hinweis" 0 "$(count "$T/uninstall.log" "set_sync_disabled_for_tests")"
mkdir -p "$T/anderswo"; : > "$T/anderswo/phantom-killer-off"
: > "$ILOG"; STUB_LOG="$ILOG" HOME="$H2" PREFIX="$P2" PATH="$T/istubs:$PATH" ROOTBRIDGE_CONFIG="$T/anderswo/config" \
    bash "$UNINSTALL" --no-guest > "$T/uninstall.log" 2>&1
check "uninstall: die Marke neben ROOTBRIDGE_CONFIG zählt"  1 "$(count "$T/uninstall.log" "device_config set_sync_disabled_for_tests none")"
: > "$H2/.config/termux-rootbridge/phantom-killer-off"   # switched off by hand
run_un
check "uninstall nach phantom-killer off von Hand: der su-Befehl" 1 "$(count "$T/uninstall.log" "settings delete global settings_enable_monitor_phantom_procs")"

# =========================================================================== 8. rootbridge-claude and the PulseAudio cookie
CL="$ROOT/guest/bin/rootbridge-claude"
snip() { sed -n '/^pulse_cookie=/,/^\[ -r "\$pulse_cookie" \]/p' "$CL" | sed "s|^pulse_cookie=.*|pulse_cookie=$1|"; }
echo cookie > "$T/cookie"
check "rootbridge-claude: PULSE_COOKIE gesetzt, wenn das Cookie lesbar ist" "$T/cookie" "$(env -u PULSE_COOKIE bash -c "$(snip "$T/cookie"); echo \"\${PULSE_COOKIE:-leer}\"")"
check "rootbridge-claude: ohne Cookie bleibt PULSE_COOKIE leer"             leer "$(env -u PULSE_COOKIE bash -c "$(snip "$T/gibt-es-nicht"); echo \"\${PULSE_COOKIE:-leer}\"")"
check "rootbridge-claude: der Pfad ist das Termux-Home"                     1 "$(count "$CL" '^pulse_cookie=/data/data/com.termux/files/home/.config/pulse/cookie$')"

# =========================================================================== 9. the program itself
check "sidekey-ptt ist ausführbar"                         ja "$([ -x "$ROOT/termux/bin/sidekey-ptt" ] && echo ja || echo nein)"
check "sidekey-ptt kompiliert"                             0 "$(python3 -I -c "import sys; compile(open(sys.argv[1]).read(), 'x', 'exec')" "$ROOT/termux/bin/sidekey-ptt" >/dev/null 2>&1; echo $?)"
check "help von install.sh nennt --voice und --sidekey"    "1 1" "$(bash "$INSTALL" --help 2>&1 | grep -c -- '^--voice / --no-voice') $(bash "$INSTALL" --help 2>&1 | grep -c -- '^--sidekey / --no-sidekey')"

finish
