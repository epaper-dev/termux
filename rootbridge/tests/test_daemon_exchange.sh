#!/usr/bin/env bash
# Test: the daemon and the exchange folders of the agents of the separation (rootbridge separation setup). The folder tells who
# asks; what the agent leaves there can be a link or a folder, and the daemon must not follow it. Fake su, dialog and opener.
#   bash tests/test_daemon_exchange.sh
set -u

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
# shellcheck source=lib.sh
. "$ROOT/tests/lib.sh"
DAEMON="$ROOT/termux/bin/rootbridge-daemon"
CLIENT="$ROOT/guest/bin/androidsu"
OPENER="$ROOT/guest/bin/rootbridge-open"

make_tmp
mkdir -p "$T/bridge" "$T/home" "$T/tmp" "$T/sep/stage" "$T/sep/bridge/claude" "$T/sep/bridge/codex" "$T/sep/bridge/opencode" "$T/cfg" "$T/victim"
printf 'claude\ncodex\n' > "$T/cfg/separation"      # opencode has no app: its folder is not looked at

cat > "$T/fake-su" <<'EOS'
#!/bin/sh
while [ "$1" != "-c" ]; do shift; done
shift
printf '%s\n' "$1" | head -n 1 >> "$(dirname "$0")/su.log"
sh -c "$1"
EOS
cat > "$T/fake-ask" <<'EOS'
#!/bin/sh
d="$(dirname "$0")"
shift
title=""
while [ $# -gt 0 ]; do
    case "$1:$2" in --es:input_title) title="$3"; shift 3 ;; *) shift ;; esac
done
echo "START $title" >> "$d/ask.log"
case "$(cat "$d/ask.answer" 2>/dev/null)" in
    yes) echo '{"code": 0, "text": "yes"}' ;;
    no)  echo '{"code": 0, "text": "no"}' ;;
    slow) sleep 2; echo '{"code": 0, "text": "no"}' ;;
esac
EOS
cat > "$T/fake-open" <<'EOS'
#!/bin/sh
echo "$1" >> "$(dirname "$0")/open.log"
EOS
cat > "$T/fake-clip" <<'EOS'
#!/bin/sh
cat > "$(dirname "$0")/clip.txt"
EOS
chmod +x "$T/fake-su" "$T/fake-ask" "$T/fake-open" "$T/fake-clip"
printf 'ASK_TIMEOUT=4\nPOLL_INTERVAL=0.2\n' > "$T/test.cfg"
export HOME="$T/home" BRIDGE_DIR="$T/bridge" TMPDIR="$T/tmp"
export RB_SU="$T/fake-su" RB_ASK_CMD="$T/fake-ask" RB_OPEN_CMD="$T/fake-open" RB_CLIP_CMD="$T/fake-clip"
export RB_PROC_DIR="$T/proc" RB_ASK_MIN_MS=0 RB_LANG=en RB_ROOTBACKUP_DIR="$T/backups"
export RB_SEPARATION_DIR="$T/sep" RB_SEPARATION_FLAG="$T/cfg/separation"
export TERMUX_BIN="$T/no-termux-bin" ROOTBRIDGE_CONF="$T/none.conf" ROOTBRIDGE_CONFIG="$T/test.cfg"
unset CLAUDECODE ROOTBRIDGE_TICKET

answer() { printf '%s' "$1" > "$T/ask.answer"; }
su_runs() { [ -f "$T/su.log" ] && wc -l < "$T/su.log" | tr -d ' ' || echo 0; }
asks() { [ -f "$T/ask.log" ] && wc -l < "$T/ask.log" | tr -d ' ' || echo 0; }
mode() { stat -c %a "$1" 2>/dev/null || echo fehlt; }
count() { find "$1" -maxdepth 1 -name "$2" | wc -l | tr -d ' '; }      # count <folder> <name pattern>

# the guest of an agent sees its folder as the bridge directory: the client works in it
run_client() {  # run_client <agent> <androidsu args...>
    local agent="$1"; shift
    ( ROOTBRIDGE_DIR="$T/sep/bridge/$agent" bash "$CLIENT" "$@" > "$T/out" 2> "$T/err"; echo $? > "$T/code" ) &
    local pid=$!
    sleep 0.7
    bash "$DAEMON" --once
    wait "$pid"
    OUT="$(cat "$T/out")"; CODE="$(cat "$T/code")"
}

echo "== Anfrage im Tausch-Ordner: der Ordner sagt, wer fragt"
answer yes
run_client claude 'echo hi'
check "Ja: Exitcode 0 und Ausgabe" "0 hi" "$CODE $OUT"
check "Ja: su einmal aufgerufen" 1 "$(su_runs)"
check "Ja: der Dialog nennt den Agenten des Ordners" "START Android-Root: Claude Code" "$(tail -n 1 "$T/ask.log")"
check "Ja: nichts bleibt im Ordner und in der Ablage liegen" "0 0" "$(find "$T/sep/bridge/claude" -mindepth 1 | wc -l) $(find "$T/sep/stage" -mindepth 1 | wc -l)"

run_client codex 'echo hi'
check "Codex: der Dialog nennt Codex" "START Android-Root: Codex" "$(tail -n 1 "$T/ask.log")"

echo "== Ablehnung: Hinweis für den Hook des Agenten"
answer no
run_client claude 'echo hi'
check "Nein: 99" 99 "$CODE"
check "Nein: su nicht erneut aufgerufen" 2 "$(su_runs)"
note="$(count "$T/sep/bridge/claude" 'event-any-*')"
check "Nein: eine Notiz event-any-* für den Hook im Ordner" 1 "$note"
check "Nein: die Notiz nennt die Entscheidung, Modus 644" "DENY-USER 644" "$(head -n 1 "$T/sep/bridge/claude"/event-any-*) $(mode "$(ls "$T/sep/bridge/claude"/event-any-* | head -n 1)")"
check "Nein: nicht im Ordner von Codex" 0 "$(count "$T/sep/bridge/codex" 'event-any-*')"
rm -f "$T/sep/bridge/claude"/event-any-*

echo "== Antworten: gewöhnliche Dateien, auch wenn der Agent einen Link dahin gelegt hat"
answer yes
printf 'victim-keeps' > "$T/victim/file"
id="4242_1"
printf 'echo linked\n' > "$T/sep/bridge/claude/req-$id.txt"
ln -s "$T/victim/file" "$T/sep/bridge/claude/res-$id.txt"      # the daemon would write the answer into this file
ln -s "$T/victim/file" "$T/sep/bridge/claude/ack-$id"
bash "$DAEMON" --once
check "Link an der Stelle der Antwort: die Datei dahinter bleibt unverändert" victim-keeps "$(cat "$T/victim/file")"
check "Link an der Stelle der Antwort: die Antwort ist eine gewöhnliche Datei mit dem Ergebnis" "regular file 0 linked" \
    "$(stat -c %F "$T/sep/bridge/claude/res-$id.txt") $(head -n 1 "$T/sep/bridge/claude/res-$id.txt") $(tail -n +2 "$T/sep/bridge/claude/res-$id.txt")"
check "Antwort: Modus 644" 644 "$(mode "$T/sep/bridge/claude/res-$id.txt")"
rm -f "$T/sep/bridge/claude"/res-* "$T/sep/bridge/claude"/ack-*

echo "== Anfrage, die keine gewöhnliche Datei ist: nicht gelesen"
n="$(su_runs)"; a="$(asks)"
ln -s "$T/victim/file" "$T/sep/bridge/claude/req-77_1.txt"
mkdir "$T/sep/bridge/claude/req-78_1.txt"
bash "$DAEMON" --once
check "Link und Ordner als Anfrage: weder su noch Dialog" "$n $a" "$(su_runs) $(asks)"
check "Link als Anfrage: abgelehnt mit 98" 98 "$(head -n 1 "$T/sep/bridge/claude/res-77_1.txt")"
check "Ordner als Anfrage: abgelehnt mit 98" 98 "$(head -n 1 "$T/sep/bridge/claude/res-78_1.txt")"
check "Nichts davon bleibt in der Ablage" 0 "$(find "$T/sep/stage" -mindepth 1 | wc -l)"
check "Die Datei hinter dem Link ist unberührt" victim-keeps "$(cat "$T/victim/file")"
rm -rf "$T/sep/bridge/claude"/*

echo "== Dieselbe Nummer immer wieder: jede Anfrage in Arbeit hat ihre eigene Datei in der Ablage"
answer slow
printf 'echo again\n' > "$T/sep/bridge/claude/req-55_1.txt"
bash "$DAEMON" --once &
d1=$!
sleep 0.6
printf 'echo again\n' > "$T/sep/bridge/claude/req-55_1.txt"      # the agent uses the number a second time
bash "$DAEMON" --once &
d2=$!
sleep 0.6
check "Zwei Anfragen mit einer Nummer gleichzeitig: zwei Dateien in der Ablage" 2 "$(count "$T/sep/stage" 'claude-req-55_1-*')"
wait "$d1" "$d2"
check "Danach ist die Ablage leer" 0 "$(find "$T/sep/stage" -mindepth 1 | wc -l)"
rm -f "$T/sep/bridge/claude"/*

echo "== Ein Agent, der viele Anfragen hinlegt: höchstens 8 gleichzeitig in Arbeit"
for i in 1 2 3 4 5 6 7 8; do : > "$T/sep/stage/claude-req-busy$i.work"; done
n="$(su_runs)"
printf 'echo flood\n' > "$T/sep/bridge/claude/req-90_1.txt"
printf 'echo other\n' > "$T/sep/bridge/codex/req-91_1.txt"
bash "$DAEMON" --once
check "Voll beschäftigt: die Anfrage von Claude bleibt liegen, die von Codex wird bearbeitet" "1 0" \
    "$(count "$T/sep/bridge/claude" 'req-90_1.txt') $(count "$T/sep/bridge/codex" 'req-91_1.txt')"
rm -f "$T/sep/stage"/claude-req-busy*.work "$T/sep/bridge/claude"/* "$T/sep/bridge/codex"/*

echo "== Zehn Anfragen auf einmal: nur acht werden in diesem Durchgang genommen"
answer no
for i in 1 2 3 4 5 6 7 8 9 10; do printf 'echo n%s\n' "$i" > "$T/sep/bridge/claude/req-1${i}_1.txt"; done
bash "$DAEMON" --once
check "Zehn Anfragen: acht beantwortet, zwei liegen noch" "8 2" "$(count "$T/sep/bridge/claude" 'res-*') $(count "$T/sep/bridge/claude" 'req-*')"
rm -f "$T/sep/bridge/claude"/*

echo "== Die Ablage liegt nicht im Bridge-Ordner (den der Gast ohne Trennung beschreiben kann)"
check "Ablage außerhalb des Bridge-Ordners" "nein ja" "$([ -e "$T/bridge/stage" ] && echo ja || echo nein) $([ -d "$T/sep/stage" ] && echo ja || echo nein)"

echo "== Die Clients des Gastes (umask 007 des Agenten) legen Anfragen so ab, dass Termux sie lesen kann"
( umask 007; ROOTBRIDGE_DIR="$T/sep/bridge/claude" ROOTBRIDGE_ACK_TIMEOUT=2 bash "$CLIENT" 'echo mode' > /dev/null 2>&1 ) &
cpid=$!
sleep 0.8
check "androidsu: die Anfrage hat Modus 644" 644 "$(mode "$(ls "$T/sep/bridge/claude"/req-*.txt | head -n 1)")"
wait "$cpid"
touch "$T/sep/bridge/claude/.alive"
( umask 007; ROOTBRIDGE_DIR="$T/sep/bridge/claude" ROOTBRIDGE_OPEN_WAIT=2 bash "$OPENER" "https://example.org/x" > /dev/null 2>&1 ) &
opid=$!
sleep 0.8
check "rootbridge-open: die URL-Datei hat Modus 644" 644 "$(mode "$(ls "$T/sep/bridge/claude"/open-*.url | head -n 1)")"
wait "$opid"
rm -rf "$T/sep/bridge/claude"/* "$T/sep/bridge/claude"/.alive

echo "== Ohne Ablage (das Setup ist älter): die Tausch-Ordner bleiben unangetastet"
mv "$T/sep/stage" "$T/sep/stage.keep"
n="$(su_runs)"
printf 'echo nostage\n' > "$T/sep/bridge/claude/req-31_1.txt"
bash "$DAEMON" --once
check "Keine Ablage: die Anfrage bleibt liegen, su nicht aufgerufen" "1 $n" "$(count "$T/sep/bridge/claude" 'req-31_1.txt') $(su_runs)"
rm -f "$T/sep/bridge/claude"/*
mv "$T/sep/stage.keep" "$T/sep/stage"

echo "== Der Satz zum Leeren der Eingabezeile (prompt-clear) aus dem Ordner des Agenten"
cat > "$T/fake-tmux" <<'EOS'
#!/bin/sh
d="$(dirname "$0")"
case "$1" in
    list-panes) echo "claude %1" ;;
    capture-pane) printf '%s\n' "❯ $(cat "$d/screen.line")" '────────' ;;
    send-keys) echo "$*" >> "$d/tmux.log" ;;
esac
EOS
chmod +x "$T/fake-tmux"
clear_round() { ( export RB_TMUX="$T/fake-tmux"; . "$ROOT/termux/lib/rootbridge-lib.sh"; rb_load_config; rb_prompt_clear ) 2> "$T/clear.err"; }
printf 'stoppe das vorlesen' > "$T/screen.line"; : > "$T/tmux.log"
printf 'stoppe das vorlesen' > "$T/sep/bridge/claude/prompt-clear"
clear_round
check "Satz aus dem Ordner: die Zeile wird geleert (Ctrl+U), die Datei ist weg (Ordner und Ablage)" "1 0 0" \
    "$(grep -c 'send-keys -t %1 C-u' "$T/tmux.log") $(count "$T/sep/bridge/claude" 'prompt-clear') $(count "$T/sep/stage" 'prompt-clear-*')"
: > "$T/tmux.log"
printf 'rm -rf /' > "$T/sep/bridge/claude/prompt-clear"
clear_round
check "Etwas anderes als ein Satz zum Vorlesen: nicht geleert, Datei weg" "0 0" "$(grep -c 'C-u' "$T/tmux.log") $(count "$T/sep/bridge/claude" 'prompt-clear')"
printf 'stoppe das vorlesen' > "$T/victim/sentence"
ln -s "$T/victim/sentence" "$T/sep/bridge/claude/prompt-clear"
clear_round
check "Link statt der Datei: nicht gelesen, nicht geleert, Link weg" "0 0 0" \
    "$(grep -c 'C-u' "$T/tmux.log") $(count "$T/sep/bridge/claude" 'prompt-clear') $(count "$T/sep/stage" 'prompt-clear-*')"
mkdir -p "$T/sep/bridge/claude/prompt-clear/inner"; : > "$T/sep/bridge/claude/prompt-clear/inner/x"
clear_round
check "Ordner statt der Datei: nicht angefasst (nichts gelöscht, nichts in der Ablage), nichts geleert" "0 ja 0" \
    "$(grep -c 'C-u' "$T/tmux.log") $([ -e "$T/sep/bridge/claude/prompt-clear/inner/x" ] && echo ja || echo nein) $(count "$T/sep/stage" 'prompt-clear-*')"
rm -rf "$T/sep/bridge/claude/prompt-clear"
head -c 100000 /dev/zero | tr '\0' 'a' > "$T/sep/bridge/claude/prompt-clear"
clear_round
check "Eine zu große Datei: weg, nichts gelesen, nichts geleert" "0 0 0" \
    "$(grep -c 'C-u' "$T/tmux.log") $(count "$T/sep/bridge/claude" 'prompt-clear') $(count "$T/sep/stage" 'prompt-clear-*')"

: > "$T/tmux.log"
printf 'stoppe das vorlesen' > "$T/sep/bridge/codex/prompt-clear"
clear_round
check "prompt-clear aus dem Ordner von Codex: nicht gelesen (das Fenster ist Claudes), bleibt liegen" "0 ja" \
    "$(grep -c 'C-u' "$T/tmux.log") $([ -e "$T/sep/bridge/codex/prompt-clear" ] && echo ja || echo nein)"
rm -f "$T/sep/bridge/codex/prompt-clear"

echo "== Marken des Vorlesens (Stopp) in den Ordnern der Liste"
( . "$ROOT/termux/lib/rootbridge-lib.sh"; rb_load_config; rb_speak_mark speak-stopped )
check "speak-stopped in Claudes und Codex' Ordner (666), nicht im Ordner ohne App" "666 666 nein" \
    "$(mode "$T/sep/bridge/claude/speak-stopped") $(mode "$T/sep/bridge/codex/speak-stopped") $([ -e "$T/sep/bridge/opencode/speak-stopped" ] && echo ja || echo nein)"
rm -f "$T/sep/bridge/claude/speak-stopped" "$T/sep/bridge/codex/speak-stopped"
ln -s "$T/victim/file" "$T/sep/bridge/claude/speak-stopped"
( . "$ROOT/termux/lib/rootbridge-lib.sh"; rb_load_config; rb_speak_mark speak-stopped )
check "Link an der Stelle der Marke: ersetzt, die Datei dahinter bleibt" "regular empty file victim-keeps" "$(stat -c %F "$T/sep/bridge/claude/speak-stopped") $(cat "$T/victim/file")"
rm -f "$T/sep/bridge/claude/speak-stopped" "$T/sep/bridge/codex/speak-stopped"

echo "== Audiofokus und Anrufschutz für den Player eines Agenten"
cat > "$T/fake-api" <<'API'
#!/bin/bash
case "$*" in
    *"action request"*) echo "${T_REQ:-granted}" ;;
    *"action release"*) echo released ;;
    *) echo "${T_STATUS:-none}" ;;
esac
API
chmod +x "$T/fake-api"
focus_round() { ( export RB_ASK_CMD="$T/fake-api" TMPDIR="$T/tmp-focus" RB_FOCUS_HOLD=0; . "$ROOT/termux/lib/rootbridge-lib.sh"; rb_load_config; rb_speak_focus; echo "${RB_SPEAK_FOCUS:-leer}" ) 2> "$T/focus.err"; }
mkdir -p "$T/tmp-focus"
echo 4711 > "$T/sep/bridge/claude/speak.pid"; echo 4711 > "$T/sep/bridge/claude/speak-ready"
check "Der Player liest im Ordner von Claude: der Fokus wird geholt, speak-focus dort" "held 4711 granted" \
    "$(focus_round) $(head -n 1 "$T/sep/bridge/claude/speak-focus")"
rm -f "$T/sep/bridge/claude/speak-stopped"
export T_STATUS=call
focus_round > /dev/null
check "Ein Anruf: speak-stopped in beiden Ordnern, der Player liest call" "ja ja 4711 call" \
    "$([ -e "$T/sep/bridge/claude/speak-stopped" ] && echo ja || echo nein) $([ -e "$T/sep/bridge/codex/speak-stopped" ] && echo ja || echo nein) $(head -n 1 "$T/sep/bridge/claude/speak-focus")"
unset T_STATUS
rm -f "$T/sep/bridge/claude/speak-focus" "$T/sep/bridge/claude/speak-ready"
check "Ohne speak-ready (der erste Ton ist noch nicht fertig): kein Fokus" "leer" "$(focus_round)"
echo 4711 > "$T/sep/bridge/claude/speak-ready"; touch -d '1 minute ago' "$T/sep/bridge/claude/speak.pid"
check "Ein speak.pid ohne Lebenszeichen (älter als 10 s, Sitzung mitten im Text geschlossen) zählt nicht" "leer" "$(focus_round)"
echo 4711 > "$T/sep/bridge/claude/speak.pid"; touch -d '1 hour' "$T/sep/bridge/claude/speak-ready"
check "Ein speak-ready mit Zeit in der Zukunft zählt nicht" "leer" "$(focus_round)"
touch -d '1 minute ago' "$T/sep/bridge/claude/speak-ready"
check "Ein speak-ready ohne Lebenszeichen zählt auch nicht" "leer" "$(focus_round)"
rm -f "$T/sep/bridge/claude/speak.pid" "$T/sep/bridge/claude/speak-ready" "$T/sep/bridge/claude/speak-focus" "$T/sep/bridge/claude/speak-stopped" "$T/sep/bridge/codex/speak-stopped"

echo "== Ordner ohne App (nicht in der Liste): nicht angesehen"
n="$(su_runs)"
printf 'echo no\n' > "$T/sep/bridge/opencode/req-5_1.txt"
bash "$DAEMON" --once
check "Opencode nicht in der Liste: die Anfrage bleibt liegen, su nicht aufgerufen" "1 $n" "$(count "$T/sep/bridge/opencode" 'req-5_1.txt') $(su_runs)"
rm -f "$T/sep/bridge/opencode"/*

echo "== URL öffnen"
url="https://example.org/login?x=1"
# the opener only asks the daemon while its heartbeat is fresh: the loop of the daemon writes it
bash "$DAEMON" > "$T/daemon.out" 2>&1 &
dpid=$!
sleep 1.5
( ROOTBRIDGE_DIR="$T/sep/bridge/claude" bash "$OPENER" "$url" > "$T/out" 2> "$T/err"; echo $? > "$T/code" ) &
pid=$!
wait "$pid"
kill "$dpid" 2>/dev/null; wait "$dpid" 2>/dev/null
check "URL: geöffnet" "$url" "$(cat "$T/open.log" 2>/dev/null)"
check "Heartbeat: .alive in den Ordnern der Liste, nicht in dem ohne App" "ja ja nein" \
    "$([ -e "$T/sep/bridge/claude/.alive" ] && echo ja || echo nein) $([ -e "$T/sep/bridge/codex/.alive" ] && echo ja || echo nein) $([ -e "$T/sep/bridge/opencode/.alive" ] && echo ja || echo nein)"
rm -rf "$T/sep/bridge/claude"/* "$T/sep/bridge/claude"/.alive "$T/sep/bridge/codex"/.alive

: > "$T/open.log"
ln -s "$T/victim/file" "$T/sep/bridge/claude/open-9_1.url"
bash "$DAEMON" --once
check "Link als URL-Datei: nicht geöffnet, abgelehnt mit 2" "0 2" "$(wc -l < "$T/open.log" | tr -d ' ') $(head -n 1 "$T/sep/bridge/claude/open-res-9_1")"

echo "== Aufnahme eines Agenten: recording im Austausch-Ordner (Termux sieht den Recorder nicht)"
printf 'VOICE=on\n' > "$T/test.cfg"
echo 5151 > "$T/sep/bridge/claude/recording"
check "Ein frisches recording im Ordner von Claude: der Fokus wird geholt (die Musik geht herunter)" "held" "$(focus_round)"
grep -q "Aufnahme 5151" "$T/focus.err" && ok=ja || ok=nein
check "... und das Log nennt die Aufnahme" "ja" "$ok"
touch -d '1 minute ago' "$T/sep/bridge/claude/recording"
check "Ein recording ohne Lebenszeichen (Sitzung beendet, Datei übrig) zählt nicht" "leer" "$(focus_round)"
echo abc > "$T/sep/bridge/claude/recording"
check "Ein recording ohne Zahl zählt nicht" "leer" "$(focus_round)"
rm -f "$T/sep/bridge/claude/recording"; ln -s "$T/victim/file" "$T/sep/bridge/claude/recording"
check "Ein Link als recording zählt nicht" "leer" "$(focus_round)"
rm -f "$T/sep/bridge/claude/recording"
echo 5151 > "$T/sep/bridge/opencode/recording" 2>/dev/null || true
check "Der Ordner ohne App in der Liste (opencode): kein Fokus" "leer" "$(focus_round)"
rm -f "$T/sep/bridge/opencode/recording"
printf 'VOICE=off\n' > "$T/test.cfg"
echo 5151 > "$T/sep/bridge/claude/recording"
check "VOICE=off: ein recording zählt nicht" "leer" "$(focus_round)"
rm -f "$T/sep/bridge/claude/recording"

finish
