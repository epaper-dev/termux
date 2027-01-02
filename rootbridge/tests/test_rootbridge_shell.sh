#!/usr/bin/env bash
# Test: `rootbridge shell` is a plain guest shell - it must NOT create the tmux session / start Claude
# Code in the background (it used to: session_create ran rootbridge-claude, and leaving the shell with
# `exit` dropped the user into the Claude window). `rootbridge attach` still creates the session.
# Nothing real is touched: `rootbridge` and its lib are copied next to a stub daemon, `tmux` and
# `proot-distro` are stubs that only write a log line, fake HOME/PREFIX/BRIDGE_DIR.
#   bash tests/test_rootbridge_shell.sh
set -u

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
# shellcheck source=lib.sh
. "$ROOT/tests/lib.sh"

T="$(mktemp -d)"
# the stub daemon sleeps: stop exactly that process (by pid, never by name) and clean up
cleanup() {
    local p
    p="$(cat "$T/bridge/.lock/pid" 2>/dev/null)"
    [ -n "$p" ] && kill "$p" 2>/dev/null
    rm -rf "$T"
}
trap cleanup EXIT


mkdir -p "$T/bin" "$T/lib/termux-rootbridge" "$T/stubs" "$T/home" "$T/prefix/bin"
# like install.sh: point the shebang at the real bash (`#!/usr/bin/env bash` does not work everywhere,
# e.g. /usr/bin/env of this proot guest is broken); the widget runs `rootbridge` directly
sed "1s|^#!.*|#!$(command -v bash)|" "$ROOT/termux/bin/rootbridge" > "$T/bin/rootbridge"
cp "$ROOT/termux/lib/rootbridge-lib.sh" "$T/lib/termux-rootbridge/rootbridge-lib.sh"
cat > "$T/bin/rootbridge-daemon" <<'EOF'
#!/bin/bash
# stub daemon: records its start, publishes pid and "alive" marker like the real one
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
[ "$1" != list-windows ] || echo "${STUB_WINDOW:-}"
[ "$1" != respawn-window ] || exit "${STUB_RESPAWN:-0}"
if [ "$1" = list-clients ]; then
    [ -z "${STUB_LIST_FAIL:-}" ] || { echo "no server running" >&2; exit 1; }
    [ -z "${STUB_CLIENTS:-}" ] || echo "0 /dev/pts/9"
    [ -z "${STUB_CONTROL:-}" ] || echo "1 /dev/pts/ctl"
fi
exit 0
EOF
cat > "$T/stubs/proot-distro" <<'EOF'
#!/bin/bash
echo "proot-distro $*" >> "$STUB_LOG"
[ -n "${STUB_STAY:-}" ] || exit 0
# a shell that stays open: proot itself takes no notice of signals, the shell in it only of HUP
trap : TERM HUP
bash -c 'trap "" TERM; echo $$ > "$STUB_STAY"; while :; do sleep 0.2; done' &
while kill -0 $! 2>/dev/null; do wait $!; done
EOF
printf '#!/bin/bash\nexit 0\n' > "$T/stubs/termux-reload-settings"   # the widget calls it: never the real one
# attach runs `rootbridge voice start`, which ends PulseAudio servers it does not know: on a machine with PulseAudio (Termux) the
# real programs would end (or start) the real server, so pulseaudio, pgrep and pkill are stubs that do nothing here
for c in pulseaudio pgrep pkill; do printf '#!/bin/bash\nexit 1\n' > "$T/stubs/$c"; done
printf '#!/bin/bash\n[ "$1" = -P ] && exec "%s" "$@"\nexit 1\n' "$(command -v pgrep)" > "$T/stubs/pgrep"   # the children of a process: the real one
chmod +x "$T/bin/rootbridge" "$T/bin/rootbridge-daemon" "$T/stubs/tmux" "$T/stubs/proot-distro" "$T/stubs/termux-reload-settings" "$T/stubs/pulseaudio" "$T/stubs/pgrep" "$T/stubs/pkill"
export STUB_LOG="$T/stub.log" BRIDGE_DIR="$T/bridge"
export RB_STORAGE_DIR="$T/no-storage"   # the shared storage of the machine must not change what the tests expect
# guest sessions are isolated by default: nothing of Termux but the bridge directory (GUEST_ISOLATE)
ISO="--isolated --bind $T/bridge:$T/bridge"
: > "$STUB_LOG"

rb() {   # rb <args...> [with env STUB_HAS_SESSION]: run the copied rootbridge; exit code in $RC
    : > "$STUB_LOG"
    env HOME="$T/home" PREFIX="$T/prefix" PATH="$T/stubs:$PATH" "$@" > "$T/out.txt" 2>&1
    RC=$?
}
calls() { grep -c "$1" "$STUB_LOG" || true; }

# --- shell, daemon not running yet
rb bash "$T/bin/rootbridge" shell
check "shell: Exit 0"                                  0 "$RC"
check "shell: Daemon wird gestartet (für androidsu)"   1 "$(calls '^daemon-start$')"
check "shell: proot-distro login ubuntu (isoliert), sonst nichts" "proot-distro login ubuntu $ISO" "$(grep '^proot-distro ' "$STUB_LOG")"
check "shell: kein Befehl hinter 'login ubuntu'"       0 "$(calls '^proot-distro login ubuntu.* -- ')"
check "shell: tmux wird nie aufgerufen"                0 "$(calls '^tmux ')"
check "shell: rootbridge-claude wird nie gestartet"    0 "$(calls 'rootbridge-claude')"

# --- shell again, daemon already running: not started twice
rb bash "$T/bin/rootbridge" shell
check "shell (Daemon läuft): kein zweiter Daemon"      0 "$(calls '^daemon-start$')"
check "shell (Daemon läuft): proot-distro login"       1 "$(calls '^proot-distro login ubuntu '"$ISO"'$')"
check "shell (Daemon läuft): tmux nie aufgerufen"      0 "$(calls '^tmux ')"

# --- shell while a Claude session is running: it stays untouched (no new window, no attach)
rb env STUB_HAS_SESSION=0 bash "$T/bin/rootbridge" shell
check "shell bei laufender Sitzung: tmux nie aufgerufen" 0 "$(calls '^tmux ')"
check "shell bei laufender Sitzung: eigene Shell"      1 "$(calls '^proot-distro login ubuntu '"$ISO"'$')"

# --- stop with an open shell or a running agent: on a terminal it asks, and ends them only after a yes
stop_on_terminal() {   # stop_on_terminal <answer> [--yes]: rootbridge stop on a pseudo-terminal, what it shows in $T/out.txt (STUB_ERR: stderr into this file)
    : > "$STUB_LOG"
    env HOME="$T/home" PREFIX="$T/prefix" PATH="$T/stubs:$PATH" timeout 60 python3 -I - "$1" bash "$T/bin/rootbridge" stop "${@:2}" > "$T/out.txt" <<'PY'
import os, pty, sys
pid, master = pty.fork()
if pid == 0:
    if os.environ.get("STUB_ERR"):
        os.dup2(os.open(os.environ["STUB_ERR"], os.O_WRONLY | os.O_CREAT | os.O_TRUNC), 2)
    os.execvp(sys.argv[2], sys.argv[2:])
os.write(master, sys.argv[1].encode() + b"\n")
shown = b""
while True:
    try:
        part = os.read(master, 4096)
    except OSError:
        break
    if not part:
        break
    shown += part
print(shown.decode().replace("\r", ""))
sys.exit(os.waitstatus_to_exitcode(os.waitpid(pid, 0)[1]))
PY
    RC=$?
}
state() { if kill -0 "$1" 2>/dev/null; then echo offen; else echo zu; fi; }
said() { grep -c "$1" "$T/out.txt"; }
notes() { find "$T/home/.cache/rootbridge-shells" -type f | wc -l; }
env HOME="$T/home" PREFIX="$T/prefix" PATH="$T/stubs:$PATH" STUB_STAY="$T/shell.pid" bash "$T/bin/rootbridge" shell > /dev/null 2>&1 &
WINDOW=$!
for _ in $(seq 100); do [ ! -s "$T/shell.pid" ] || break; sleep 0.1; done
SHELL_PID="$(cat "$T/shell.pid")"
rb bash "$T/bin/rootbridge" stop
check "stop ohne Terminal: nennt die offene Shell, lässt sie laufen" "0 1 0 offen" "$RC $(said 'Noch offen: 1 Fenster') $(said 'Alles beenden') $(state "$SHELL_PID")"
stop_on_terminal n
check "stop, Antwort nein: die Shell bleibt offen" "3 1 1 offen" "$RC $(said 'Shell des Gastes (1 Fenster)') $(said 'Nichts beendet') $(state "$SHELL_PID")"
sleep 60 & OTHER=$!
echo 1 > "$T/home/.cache/rootbridge-shells/$OTHER"   # the number of a shell that is long gone, another process has it now
stop_on_terminal j
for _ in $(seq 50); do [ "$(state "$WINDOW")" = offen ] || break; sleep 0.1; done
check "stop, Antwort ja: die Shell und ihr Fenster sind zu" "0 1 zu zu" "$RC $(said 'Shell des Gastes (1 Fenster)') $(state "$SHELL_PID") $(state "$WINDOW")"
check "stop: ein fremder Prozess mit alter Nummer bleibt" offen "$(state "$OTHER")"
kill "$OTHER"
rb bash "$T/bin/rootbridge" stop
check "stop ohne offene Shell: kein Wort davon, keine Notiz mehr" "0 0 0" "$RC $(said 'Noch offen') $(notes)"
stop_on_terminal n
check "stop, nichts läuft: keine Frage" "0 0 1" "$RC $(said 'Alles beenden') $(said 'Session und Daemon gestoppt')"
# running agents (the stub of tmux knows the sessions of all three)
rb bash "$T/bin/rootbridge" shell   # starts the daemon
DAEMON="$(cat "$T/bridge/.lock/pid")"
STUB_HAS_SESSION=0 stop_on_terminal n
check "stop, Agenten laufen, Antwort nein: nennt sie, alles läuft weiter, auch der Daemon" "3 3 0 offen" \
    "$RC $(grep -cE '^  (claude|codex|opencode)$' "$T/out.txt") $(calls '^tmux kill-session') $(state "$DAEMON")"
STUB_HAS_SESSION=0 STUB_ERR="$T/err.txt" stop_on_terminal n
check "stop wie aus dem Installer (Fehler in eine Datei): fragt trotzdem, der Grund steht in der Datei" "3 1 0 Nichts beendet, alles läuft weiter" \
    "$RC $(said 'Alles beenden') $(calls '^tmux kill-session') $(cat "$T/err.txt")"
STUB_HAS_SESSION=0 stop_on_terminal j
check "stop, Agenten laufen, Antwort ja: beendet sie und den Daemon" "0 3 zu" "$RC $(calls '^tmux kill-session') $(state "$DAEMON")"
STUB_HAS_SESSION=0 stop_on_terminal n --yes
check "stop --yes: keine Frage" "0 0 3" "$RC $(said 'Alles beenden') $(calls '^tmux kill-session')"
rb env STUB_HAS_SESSION=0 bash "$T/bin/rootbridge" stop
check "stop ohne Terminal: beendet die Agenten ohne Frage" "0 0 3" "$RC $(said 'Alles beenden') $(calls '^tmux kill-session')"
rb bash "$T/bin/rootbridge" stop --unbekannt
check "stop, unbekannte Option: Fehler mit Aufruf" "1 1" "$RC $(said 'Aufruf: rootbridge stop')"

# --- the session list of Termux: a typed command gives the terminal a name and the folder, and takes them back; a widget has a name already
titles() {   # titles [VAR=value...] -- <args of rootbridge>: the names (1) and titles (2) set on a pseudo-terminal, in order
    : > "$STUB_LOG"
    env -u TMUX -u SHELL_CMD__SHELL_NAME HOME="$T/home" PREFIX="$T/prefix" PATH="$T/stubs:$PATH" STUB_HAS_SESSION=0 \
        timeout 60 python3 -I - "$T/bin/rootbridge" "$@" <<'PY'
import os, pty, re, sys
split = sys.argv.index("--")
env = dict(os.environ, **dict(a.split("=", 1) for a in sys.argv[2:split]))
pid, master = pty.fork()
if pid == 0:
    os.execvpe("bash", ["bash", sys.argv[1], *sys.argv[split + 1:]], env)
out = b""
while True:
    try:
        data = os.read(master, 4096)
    except OSError:     # the terminal is closed: the program ended
        break
    if not data:
        break
    out += data
os.waitpid(pid, 0)
print("".join("[%s]" % t.decode() for t in re.findall(rb"\x1b\]([12];[^\x07]*)\x07", out)))
PY
}
check "attach getippt: Ordner und Name in der Termux-Übersicht, danach wieder leer" "[2;~/work][1;Claude][2;][1;]" "$(titles -- attach)"
check "attach codex getippt: Name Codex"               "[2;~/work][1;Codex][2;][1;]" "$(titles -- attach codex)"
check "attach aus dem Widget: kein zweiter Name, aber der Ordner" "[2;~/work][2;]" "$(titles SHELL_CMD__SHELL_NAME=Claude -- attach)"
check "attach in tmux: kein Eintrag"                   "" "$(titles TMUX=x -- attach)"
check "shell getippt: Name des Gasts, danach wieder leer" "[2;][1;Ubuntu][2;][1;]" "$(titles -- shell)"
rb env STUB_HAS_SESSION=0 bash "$T/bin/rootbridge" attach
check "attach ohne Terminal: kein Eintrag in der Ausgabe" 0 "$(grep -c $'\033\][12];' "$T/out.txt")"

# --- shell with the name of a guest: the other one when it is installed
rb bash "$T/bin/rootbridge" shell debian
check "shell debian, nicht installiert: sagt es, öffnet Ubuntu" "0 1 1" "$RC $(said 'Debian ist nicht installiert, das ist Ubuntu') $(calls '^proot-distro login ubuntu ')"
mkdir -p "$T/prefix/var/lib/proot-distro/containers/debian/rootfs"
rb bash "$T/bin/rootbridge" shell debian
check "shell debian, installiert: öffnet Debian"       "0 1 0" "$RC $(calls "^proot-distro login debian $ISO\$") $(calls '^proot-distro login ubuntu')"
check "shell debian getippt: Name Debian"              "[2;][1;Debian][2;][1;]" "$(titles -- shell debian)"
rm -rf "$T/prefix/var/lib/proot-distro"
rb bash "$T/bin/rootbridge" shell ubuntu
check "shell ubuntu: der eigene Gast"                  "0 1" "$RC $(calls "^proot-distro login ubuntu $ISO\$")"
rb bash "$T/bin/rootbridge" shell fedora
check "shell mit unbekanntem Gast: Fehler"             "1 1 0" "$RC $(said 'unbekannter Gast: fedora') $(calls '^proot-distro')"

# --- attach still creates the session (with Claude) and attaches
rb bash "$T/bin/rootbridge" attach
check "attach: Exit 0"                                 0 "$RC"
check "attach: legt die Sitzung mit rootbridge-claude an" 1 "$(calls '^tmux new-session -d -s ubuntu -n claude proot-distro login ubuntu '"$ISO"' -- /usr/local/bin/rootbridge-claude$')"
check "attach: hängt sich an"                          1 "$(calls '^tmux attach -t =ubuntu$')"

rb env STUB_HAS_SESSION=0 bash "$T/bin/rootbridge" attach
check "attach bei laufender Sitzung: keine neue Sitzung" 0 "$(calls '^tmux new-session')"
check "attach bei laufender Sitzung: hängt sich an"    1 "$(calls '^tmux attach -t =ubuntu$')"

# --- a Termux session already shows the tmux session: the widget's new one takes over, the old one is detached
rb env STUB_HAS_SESSION=0 STUB_CLIENTS=1 STUB_CONTROL=1 bash "$T/bin/rootbridge" attach
check "attach, schon angehängt: Exit 0"                0 "$RC"
check "attach, schon angehängt: erst anhängen, dann das alte Fenster trennen" 1 "$(calls '^tmux attach -t =ubuntu ; detach-client -t /dev/pts/9$')"
check "attach, schon angehängt: der Steuer-Client bleibt" 0 "$(calls 'detach-client -t /dev/pts/ctl')"
check "attach, schon angehängt: kein getrenntes Fenster vor dem attach" 0 "$(calls '^tmux detach-client')"
rb env STUB_HAS_SESSION=0 STUB_CLIENTS=1 bash "$T/bin/rootbridge" attach codex
check "attach codex, schon angehängt: nur die Codex-Sitzung" 1 "$(calls '^tmux attach -t =ubuntu-codex ; detach-client -t /dev/pts/9$')"
check "attach codex: Claudes Sitzung wird nicht angefasst"    0 "$(calls '^tmux .*-t =ubuntu\($\|:\)')"
rb env STUB_HAS_SESSION=0 STUB_CONTROL=1 bash "$T/bin/rootbridge" attach
check "attach, nur ein Steuer-Client: nichts getrennt"  0 "$(calls 'detach-client')"
check "attach, nur ein Steuer-Client: hängt sich an"    1 "$(calls '^tmux attach -t =ubuntu$')"

rb env STUB_HAS_SESSION=0 STUB_LIST_FAIL=1 bash "$T/bin/rootbridge" attach
check "attach, Clients nicht lesbar: nichts getrennt, hängt sich an" 1 "$(calls '^tmux attach -t =ubuntu$')"
check "attach, Clients nicht lesbar: Warnung"          1 "$(grep -c 'Clients der Sitzung sind nicht lesbar' "$T/out.txt")"

# --- new: a new conversation in place of the running one, asked first
NEW="proot-distro login ubuntu $ISO -- /usr/local/bin/rootbridge-claude --new"
rb bash "$T/bin/rootbridge" new < /dev/null
check "new ohne Sitzung: startet Claude frisch, ohne Frage" "0 1 0" "$RC $(calls "^tmux new-session -d -s ubuntu -n claude $NEW\$") $(grep -c 'j/N' "$T/out.txt")"
check "new ohne Sitzung: hängt sich an"                1 "$(calls '^tmux attach -t =ubuntu$')"
rb env STUB_HAS_SESSION=0 bash "$T/bin/rootbridge" new < /dev/null
check "new, Sitzung ohne Fenster von Claude: Fenster mit frischem Claude" "0 1 0" "$RC $(calls "^tmux new-window -d -t =ubuntu: -n claude $NEW\$") $(calls '^tmux respawn-window')"
rb env STUB_HAS_SESSION=0 STUB_WINDOW=claude bash "$T/bin/rootbridge" new <<< j
check "new bei laufendem Claude, ja: dasselbe Fenster, frisch" "0 1" "$RC $(calls "^tmux respawn-window -k -t =ubuntu:claude $NEW\$")"
check "new bei laufendem Claude, ja: kein zweites Fenster, hängt sich an" "0 0 1" "$(calls '^tmux new-window') $(calls '^tmux new-session') $(calls '^tmux attach -t =ubuntu$')"
for a in n ""; do
    rb env STUB_HAS_SESSION=0 STUB_WINDOW=claude bash "$T/bin/rootbridge" new <<< "$a"
    check "new bei laufendem Claude, Antwort '$a': nichts geändert" "0 1 0 0" "$RC $(grep -c 'Nichts geändert' "$T/out.txt") $(calls '^tmux respawn-window') $(calls '^tmux attach')"
done
rb env STUB_HAS_SESSION=0 STUB_WINDOW=claude bash "$T/bin/rootbridge" new < /dev/null
check "new bei laufendem Claude, keine Antwort möglich: nichts geändert" "0 0" "$RC $(calls '^tmux respawn-window')"
rb env STUB_HAS_SESSION=0 STUB_WINDOW=claude STUB_RESPAWN=1 bash "$T/bin/rootbridge" new <<< j
check "new, tmux scheitert: Meldung, Exit 1"           "1 1" "$RC $(grep -c 'ließ sich nicht neu starten' "$T/out.txt")"
rb bash "$T/bin/rootbridge" new codex
check "new mit Angabe: abgelehnt, nichts gestartet"    "1 0" "$RC $(calls '^tmux ')"
rb env STUB_HAS_SESSION=0 STUB_WINDOW=claude bash "$T/bin/rootbridge" attach
check "attach danach: kein --new"                      0 "$(calls ' --new')"

# --- help text and widget
check "help nennt: shell startet Claude Code nicht"    1 "$(bash "$T/bin/rootbridge" help 2>&1 | grep -c 'does not start Claude Code')"
# the widget runs `exec rootbridge shell` through PATH: put the copy under test in front of any installed one
rb env PATH="$T/bin:$T/stubs:$PATH" bash "$ROOT/termux/shortcuts/ubuntu"
check "Widget 'ubuntu': nur proot-distro login"     "proot-distro login ubuntu $ISO" "$(grep '^proot-distro ' "$STUB_LOG")"
check "Widget 'ubuntu': tmux nie aufgerufen"        0 "$(calls '^tmux ')"



echo
finish
