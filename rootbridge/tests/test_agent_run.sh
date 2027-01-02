#!/usr/bin/env bash
# Test: with the guest of the separation, a session starts under the user number of its agent: root gets the home (filled once),
# the exchange folder and the cookie ready, then su starts proot under that number and the group of the work folder. Nothing
# real is touched: `su` runs the script of root as a plain shell script, or (with a user number) only writes down what it was
# asked to start; chown, chcon and the owner shown by stat are stubs (a test is not root).
#   bash tests/test_agent_run.sh
set -u

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
# shellcheck source=lib.sh
. "$ROOT/tests/lib.sh"

make_tmp
DEST="$T/separation"
CFG="$T/home/.config/termux-rootbridge"
mkdir -p "$T/bin" "$T/lib/termux-rootbridge" "$T/stubs" "$CFG" "$T/home/.rootbridge/.lock" \
    "$DEST/guest/root/.claude" "$DEST/guest/root/work" "$DEST/guest/usr/bin" "$DEST/work" "$DEST/bin" "$DEST/home/claude" "$DEST/home/codex"
printf 'DISTRO=debian\nVOICE=on\nTOOL_OPENCODE=on\nSIDEKEY=off\nHEADSET=off\nHOMEKEY=off\n' > "$CFG/config"
printf 'claude\ncodex\n' > "$CFG/separation"
sed "1s|^#!.*|#!$(command -v bash)|" "$ROOT/termux/bin/rootbridge" > "$T/bin/rootbridge"
cp "$ROOT/termux/lib/rootbridge-lib.sh" "$ROOT/termux/lib/rootbridge-agent-home.sh" "$ROOT/termux/lib/rootbridge-agent-start.sh" "$ROOT/termux/lib/rootbridge-separation.sh" \
    "$ROOT/termux/lib/rootbridge-protect.sh" "$ROOT/termux/lib/rootbridge-protect-check.sh" "$ROOT/termux/lib/rootbridge-theme-edit.sh" "$ROOT/termux/lib/rootbridge-apps.sh" "$T/lib/termux-rootbridge/"
printf 'proot' > "$DEST/bin/proot"; chmod +x "$DEST/bin/proot"
printf 'claude 10209\ncodex 10210\n' > "$DEST/agents"
# the template (/root of the guest): data of the three tools, shared files, and things that lie around
R="$DEST/guest/root"
mkdir -p "$R/.codex/sessions" "$R/.local/share/opencode/storage" "$R/.local/state/opencode" "$R/.config/opencode" "$R/.config/gh" \
    "$R/.claude/projects/p" "$R/.local/share/claude" "$R/.local/bin" "$R/.opencode/bin" "$R/.ssh" "$R/keys"
printf 'login-of-claude' > "$R/.claude/credentials"                 # a file of the settings, no login
printf 'claude-token' > "$R/.claude/.credentials.json"
printf 'claude-talk' > "$R/.claude/projects/p/s.jsonl"
printf 'claude-config' > "$R/.claude.json"
printf 'claude-binary' > "$R/.local/share/claude/v1"
printf 'codex-token' > "$R/.codex/auth.json"
printf 'codex-config' > "$R/.codex/config.toml"
printf 'codex-talk' > "$R/.codex/sessions/s1"
mkdir -p "$R/.codex/packages/standalone/current/bin" "$R/.config/gcloud"
printf 'codex-binary' > "$R/.codex/packages/standalone/current/bin/codex"
ln -s /root/.codex/packages/standalone/current/bin/codex "$R/.local/bin/codex"
ln -s /root/.local/share/claude/versions/1 "$R/.local/bin/claude"
printf 'google-login' > "$R/.config/gcloud/application_default_credentials.json"
printf 'opencode-token' > "$R/.local/share/opencode/auth.json"
printf 'opencode-mcp-token' > "$R/.local/share/opencode/mcp-auth.json"
printf 'opencode-talk' > "$R/.local/share/opencode/storage/s1"
printf 'opencode-model' > "$R/.local/state/opencode/model.json"
printf 'opencode-recent' > "$R/.local/state/opencode/kv.json"
printf 'opencode-settings' > "$R/.config/opencode/opencode.json"
printf 'opencode-binary' > "$R/.opencode/bin/opencode"
printf 'github-login\n    git_protocol: ssh\n' > "$R/.config/gh/hosts.yml"; printf 'export OWN=codex' > "$R/.bashrc-codex"; touch -d '4 days ago' "$R/.config/gh/hosts.yml"
printf 'ssh-key' > "$R/.ssh/id_ed25519"
printf '[core]\n\thooksPath = /root/evil\n[user]\n\tname = "Erika Muster" ; ich\n[alias]\n\tname = !evil\n' > "$R/.gitconfig"
printf 'aliases' > "$R/.config/gh/config.yml"; mkdir -p "$R/.config/git"; printf '[user]\n\tname = other\n\temail = e@example.org # privat\n[core]\n\tpager = evil\n' > "$R/.config/git/config"; printf 'new-login' > "$R/.config/git/credentials"
printf 'git-of-codex' > "$R/.gitconfig-codex"; mkdir -p "$R/.config/git-codex"; printf 'ignore-of-codex' > "$R/.config/git-codex/ignore"; printf 'old-login' > "$R/.config/git-codex/credentials"
mkdir -p "$R/.config/git-opencode"; printf '[user]\n\temail = first@example.org\n[user]\n\temail = own@example.org # privat\n[core]\n\temail = x\n' > "$R/.config/git-opencode/config"
mkdir -p "$R/.ssh-codex"; printf 'PRIVATE KEY 1' | tee "$R/.ssh/id_same" > "$R/.ssh-codex/id_same"; printf 'Host a' | tee "$R/.ssh/config" > "$R/.ssh-codex/config"; printf 'key-of-codex' > "$R/.ssh-codex/id_codex"   # from a restored backup
mkdir -p "$R/.local/share/rootbridge"; printf 'my-voice' > "$R/.local/share/rootbridge/voice.wav"
printf 'export ANTHROPIC_API_KEY=sk-private' > "$R/.bashrc"; printf 'export TOKEN=profile-secret' > "$R/.profile"
mkdir -p "$DEST/guest/usr/bin"; printf 'tool' > "$DEST/guest/usr/bin/tool"; mkdir -p "$DEST/guest/tmp"; ln "$DEST/guest/usr/bin/tool" "$DEST/guest/tmp/hardlink"
mkdir -p "$DEST/guest/tmp/claude-0"; printf 'conversation' > "$DEST/guest/tmp/claude-0/task.txt"
printf 'private-of-codex' > "$DEST/guest/tmp/codex-file"
python3 -c 'import socket,sys; s=socket.socket(socket.AF_UNIX); s.bind(sys.argv[1])' "$DEST/guest/tmp/dead.sock"   # a socket of a session that is over   # the /tmp of the shared guest, in the copy
mkdir -p "$DEST/guest/etc/skel"; printf 'skel-bashrc\n' > "$DEST/guest/etc/skel/.bashrc"; printf 'skel-profile' > "$DEST/guest/etc/skel/.profile"
mkdir -p "$DEST/guest/etc"; echo 'REVIEWERS=codex,opencode' > "$DEST/guest/etc/termux-rootbridge.conf"
printf 'history' > "$R/.bash_history"
printf 'signing-key' > "$R/keys/k"
mkdir -p "$DEST/work/repo/.git"; printf 'old-work' > "$DEST/work/repo/file"; printf 'cfg' > "$DEST/work/repo/.git/config"
chmod 2770 "$DEST/work" "$DEST/work/repo"; chmod 660 "$DEST/work/repo/file"
echo "$$" > "$T/home/.rootbridge/.lock/pid"             # a daemon that runs (this test): none is started

# su: with -c the script of root (a plain shell here); with a user number only the call is written down
cat > "$T/stubs/su" <<'STUB'
#!/bin/bash
if [ "$1" = -c ]; then shift; echo "su-root" >> "$STUB_LOG"; exec sh -c "$1"; fi
echo "su-agent $*" >> "$STUB_LOG"
echo "$PWD" >> "$STUB_LOG.folder"
if [ -n "${STUB_STATE:-}" ]; then   # what the status asks each agent for: that part of the text runs, with the home and the guest of the copy
    case $2 in 10209) home="$RB_SEPARATION_DIR/home/claude" ;; *) home="$RB_SEPARATION_DIR/home/codex" ;; esac
    tr ' ' '\n' <<< "${*: -1}" | tail -n 1 | base64 -d | sed '/^# shellcheck shell=sh/,$d' \
        | sed "s|\"\$2/root\"|\"$home\"|; s| /root/| $home/|g; s|\$[12]/etc|$RB_SEPARATION_DIR/guest/etc|g; s| /usr/local| $RB_SEPARATION_DIR/guest/usr/local|" | sh
fi
[ -z "${STUB_ANSWER:-}" ] || echo "$STUB_ANSWER"
[ -z "${STUB_STATUS:-}" ] || exit "$STUB_STATUS"
if [ -n "${STUB_MAGISK:-}" ]; then   # Magisk 27.0 on the A9: a pipe for the output and a terminal for the errors, and the output is lost
    if [ ! -t 1 ] && [ -t 2 ]; then echo lost; exit 1; fi
    if [ -t 1 ] && [ -t 2 ]; then echo "both on the terminal"; else echo "no terminal"; fi
    echo "an error of the agent" >&2
fi
[ -z "${STUB_READ_STDIN:-}" ] || echo "stdin of ${*:2:1}: $(cat)" >> "$STUB_LOG"
STUB
cat > "$T/stubs/chown" <<'STUB'
#!/bin/bash
echo "chown $*" >> "$STUB_LOG"
STUB
cat > "$T/stubs/chcon" <<'STUB'
#!/bin/bash
echo "chcon $*" >> "$STUB_LOG"
STUB
# stat: who owns what (root owns the folder of the separation, the apps' numbers the homes, the Termux user its home) and the
# SELinux label of ~/.rootbridge; everything else the real stat answers
cat > "$T/stubs/stat" <<STUB
#!/bin/bash
if [ "\$1" = -c ]; then
    case "\$2 \$3" in
        "%u $DEST") echo 0; exit 0 ;;
        "%u $DEST/home/claude") echo 10209; exit 0 ;;
        "%u $DEST/guest/tmp/codex-file") echo 10210; exit 0 ;;      # something Codex made in /tmp of the copy before it had its own
        "%u $DEST/home/codex") echo 10210; exit 0 ;;
        "%u $DEST/home/opencode") echo 10211; exit 0 ;;
        "%u $T/home") echo 10256; exit 0 ;;
        "%C $T/home/.rootbridge") echo "u:object_r:app_data_file:s0:c0,c257,c512,c768"; exit 0 ;;
    esac
fi
exec "$(command -v stat)" "\$@"
STUB
# pm: the apps that STUB_APPS names (words "name:uid") are installed
cat > "$T/stubs/pm" <<'STUB'
#!/bin/bash
[[ "$1" != grant && "$1" != revoke ]] || { echo "pm $*" >> "$STUB_LOG"; exit 0; }
for a in $STUB_APPS; do
    [ "${*: -1}" = "dev.epaper.rootbridge.agent.${a%%:*}" ] && echo "package:${*: -1} uid:${a##*:}"
done
exit 0
STUB
# dumpsys: the app that STUB_STORAGE names holds the permission for the shared storage
cat > "$T/stubs/dumpsys" <<'STUB'
#!/bin/bash
case " ${STUB_STORAGE:-} " in *" ${2##*.} "*) g=true ;; *) g=false ;; esac
echo "        android.permission.READ_EXTERNAL_STORAGE: granted=true, flags=[ USER_SET ]"
echo "        android.permission.WRITE_EXTERNAL_STORAGE: granted=$g, flags=[ USER_SET ]"
[ -z "${STUB_PROVIDER:-}" ] || echo "      [$2.pairing]:"
echo "        android.permission.RECORD_AUDIO: granted=${STUB_MIC:-false}, flags=[ ${STUB_MIC_FLAGS:-USER_SENSITIVE_WHEN_GRANTED|USER_SENSITIVE_WHEN_DENIED}]"
STUB
# content: the app takes the secret of the pairing
cat > "$T/stubs/content" <<'STUB'
#!/bin/bash
echo "content $*" >> "$STUB_LOG"
echo "Result: Bundle[{paired=true}]"
STUB
# tmux: a session exists once new-session made it, unless STUB_TMUX_DIES says it ends at once
cat > "$T/stubs/tmux" <<'STUB'
#!/bin/bash
echo "tmux $*" >> "$STUB_LOG"
case "$1" in
    new-session) [ -n "${STUB_TMUX_DIES:-}" ] || : > "$T_TMUX_SESSION" ;;
    has-session) [ -e "$T_TMUX_SESSION" ] || exit 1 ;;
    list-windows) [ -n "${STUB_WINDOW:-}" ] || exit 1; echo "$STUB_WINDOW" ;;
esac
exit 0
STUB
# pulseaudio --check (fails when $T/pa-down exists) and pactl list short modules (from $T/modules.txt): the inputs of default.pa
cat > "$T/stubs/pulseaudio" <<'STUB'
#!/bin/bash
[ ! -e "$T_PA_DOWN" ]
STUB
cat > "$T/stubs/pactl" <<'STUB'
#!/bin/bash
[ "$*" = "list short modules" ] && cat "$T_MODULES"
case $1 in *load-module) echo "pactl $*" >> "$STUB_LOG" ;; esac
exit 0
STUB
export T_PA_DOWN="$T/pa-down" T_MODULES="$T/modules.txt"
for port in 47080:8000 47160:16000 47220:22050 47240:24000; do
    printf '1%s\tmodule-simple-protocol-tcp\tport=%s listen=127.0.0.1 rate=%s format=s16le channels=1 playback=true record=false\n' "${port%%:*}" "${port%%:*}" "${port##*:}"
done > "$T/modules.txt"
mkdir -p "$DEST/guest/usr/local/bin"; printf '#!/bin/sh\n' > "$DEST/guest/usr/local/bin/rootbridge-speak-play"; chmod +x "$DEST/guest/usr/local/bin/rootbridge-speak-play"
chmod +x "$T/bin/rootbridge" "$T/stubs/"*
export T_DEST="$DEST" STUB_LOG="$T/stub.log" STUB_APPS="claude:10209 codex:10210 opencode:10211" T_TMUX_SESSION="$T/tmux-session"
: > "$STUB_LOG"

# run <args...>: rootbridge <args>; RC and $T/out.txt
run() {
    env HOME="$T/home" PREFIX="$T/prefix" PATH="$T/stubs:$PATH" RB_SU="$T/stubs/su" BRIDGE_DIR="$T/home/.rootbridge" \
        RB_SEPARATION_DIR="$DEST" RB_AGENT_GROUP=5700 TERM="${TERM_FOR_TEST:-tmux-256color}" \
        timeout 60 bash "$T/bin/rootbridge" "$@" > "$T/out.txt" 2>&1 <<< "${ANSWER:-}"
    RC=$?
}
agent_call() { grep '^su-agent' "$STUB_LOG" | tail -n 1; }
has() { case "$1" in *"$2"*) echo 1 ;; *) echo 0 ;; esac; }
exists() { if [ -e "$1" ] || [ -L "$1" ]; then echo ja; else echo nein; fi; }

# --- the first start of claude
run agent-run claude /usr/local/bin/rootbridge-claude
call="$(agent_call)"
check "Start: Erfolg" 0 "$RC"
check "Start: su mit Benutzernummer, Gruppe des Arbeitsordners und Internet" 1 "$(has "$call" 'su-agent -g 10209 -G 3003 -G 5700 10209 -c ')"
check "Start: umask 007 für den gemeinsamen Arbeitsordner" 1 "$(has "$call" ' -c umask 007 && LD_LIBRARY_PATH=')"
check "Start: proot aus dem Ordner der Trennung" 1 "$(has "$call" "LD_LIBRARY_PATH=$DEST/bin PROOT_LOADER=$DEST/bin/loader PROOT_TMP_DIR=$DEST/tmp/claude/proot $DEST/bin/proot -0 -L --kill-on-exit")"
check "Start: der Gast der Trennung ist die Wurzel" 1 "$(has "$call" " -r $DEST/guest ")"
check "Start: das Home des Agenten ist /root" 1 "$(has "$call" " -b $DEST/home/claude:/root ")"
check "Start: der eigene Arbeitsordner ist /root/work" 1 "$(has "$call" " -b $DEST/workdirs/claude:/root/work ")"
check "Start: /dev/fd und stdin/stdout/stderr wie bei proot-distro (Prozess-Ersetzung in Bash)" 4 \
    "$(printf '%s' "$call" | grep -o -e '-b /proc/self/fd:/dev/fd' -e '-b /proc/self/fd/0:/dev/stdin' -e '-b /proc/self/fd/1:/dev/stdout' -e '-b /proc/self/fd/2:/dev/stderr' | wc -l)"
check "Start: /proc steht vor den Bindungen von /proc/self/fd (sonst ist /proc/self ein Ordner nur mit fd)" 1 \
    "$(has "$call" " -b /proc -b /proc/self/fd:/dev/fd ")"
check "Start: su läuft in /, nicht im Ordner von Termux" "/" "$(tail -n 1 "$STUB_LOG.folder")"
check "Start: der gemeinsame Ordner ist /root/share" 1 "$(has "$call" " -b $DEST/share:/root/share ")"
check "Arbeitsordner: Claude übernimmt den alten, mit Inhalt" "old-work cfg" "$(cat "$DEST/workdirs/claude/repo/file") $(cat "$DEST/workdirs/claude/repo/.git/config")"
check "Arbeitsordner: der alte Ort ist leer geräumt (work/ ist weg)" nein "$(exists "$DEST/work")"
check "Arbeitsordner: dem Agenten übereignet" 1 "$(grep -c "^chown -hR 10209:10209 $DEST/workdirs/.new-claude" "$STUB_LOG")"
check "Arbeitsordner: für niemanden sonst zugänglich (Ordner 700, Dateien ohne Gruppenrechte)" "700 700 -rw-------" \
    "$(stat -c %a "$DEST/workdirs/claude") $(stat -c %a "$DEST/workdirs/claude/repo") $(stat -c %A "$DEST/workdirs/claude/repo/file")"
check "Arbeitsordner: keine Reste" 0 "$(find "$DEST/workdirs" -maxdepth 1 -name '.new-*' | wc -l)"
check "Gemeinsamer Ordner: 2770, Gruppe 5700" "2770 1" "$(stat -c %a "$DEST/share") $(grep -c "^chown 0:5700 $DEST/share$" "$STUB_LOG")"
check "Ablage des Daemons: Termux, Modus 700, mit dem Etikett des Austausch-Ordners" "1 700 1" \
    "$(grep -c "^chown 10256:10256 $DEST/stage" "$STUB_LOG") $(stat -c %a "$DEST/stage") $(grep -c "^chcon .* $DEST/stage" "$STUB_LOG")"
check "Start: der Austausch-Ordner liegt, wo der Gast die Brücke sucht" 1 "$(has "$call" " -b $DEST/bridge/claude:$T/home/.rootbridge ")"
check "Start: der Zustand der Gast-Skripte liegt im Ordner des Agenten" 1 "$(has "$call" " -b $DEST/state/claude:/var/lib/termux-rootbridge ")"
check "Zustand: dem Agenten übereignet, nur er kommt hinein" "1 700" "$(grep -c "^chown 10209:10209 $DEST/state/claude" "$STUB_LOG") $(stat -c %a "$DEST/state/claude")"
check "Start: kein Cookie, kein PulseAudio im Gast (der Ton geht über rootbridge-speak-play)" 0 "$(has "$call" 'pulse')"
check "Start: kein /sdcard (die App hat kein Recht darauf)" 0 "$(has "$call" 'sdcard')"
check "Start: Umgebung gesetzt, Programm am Ende" 1 "$(has "$call" '/usr/bin/env -i HOME=/root USER=root LOGNAME=root LANG=C.UTF-8 TERM=tmux-256color TMPDIR=/tmp RB_SPEAK_VOICE_SAMPLE=/usr/local/share/rootbridge-voice/voice.wav RB_SPEAK_OWN_VOICE=/root/.local/share/rootbridge/voice.wav RB_SPEAK_PLAY=/usr/local/bin/rootbridge-speak-play PATH=/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin /usr/local/bin/rootbridge-claude')"
check "Start: kein Zugriff auf die Dateien von Termux (nur die gebundenen Ordner)" 0 "$(has "$call" " -b $T/home ")"
check "Home: beim ersten Start aus der Vorlage gefüllt" login-of-claude "$(cat "$DEST/home/claude/.claude/credentials")"
check "Home: dem Agenten übereignet" 1 "$(grep -c "^chown -hR 10209:10209 $DEST/home/.fill-claude" "$STUB_LOG")"
check "Home: /root/work ist als Einhängepunkt da" ja "$(exists "$DEST/home/claude/work")"
check "Home: ... und leer" 0 "$(find "$DEST/home/claude/work" -mindepth 1 | wc -l)"
check "Home: 700" 700 "$(stat -c %a "$DEST/home/claude")"
check "Home: die Vorlage im Gast bleibt" login-of-claude "$(cat "$DEST/guest/root/.claude/credentials")"
check "Home: das Home von codex bleibt leer (nicht sein Start)" 0 "$(find "$DEST/home/codex" -mindepth 1 | wc -l)"
check "Home: keine Reste" 0 "$(find "$DEST/home" -maxdepth 1 -name '.fill-*' | wc -l)"
check "Austausch: Ordner von Termux mit der Gruppe des Agenten, 2770" "2770" "$(stat -c %a "$DEST/bridge/claude")"
check "Austausch: Besitzer Termux, Gruppe der Agent" 1 "$(grep -c "^chown 10256:10209 $DEST/bridge/claude" "$STUB_LOG")"
check "Austausch: das Etikett von Termux liegt auf dem Ordner der Trennung und dem Austausch-Ordner" 1 \
    "$(grep -c "^chcon u:object_r:app_data_file:s0:c0,c257,c512,c768 $DEST $DEST/bridge $DEST/bridge/claude" "$STUB_LOG")"
check "Home claude: die eigenen Daten und Anmeldungen" "login-of-claude claude-token claude-talk claude-config claude-binary" \
    "$(cd "$DEST/home/claude" && for f in .claude/credentials .claude/.credentials.json .claude/projects/p/s.jsonl .claude.json .local/share/claude/v1; do printf '%s ' "$(cat "$f")"; done | sed 's/ $//')"
check "Home claude: Einstellungen und Anmeldungen der Prüfer (sein Hook ruft Codex und OpenCode)" \
    "codex-binary opencode-model opencode-binary" \
    "$(cd "$DEST/home/claude" && for f in .codex/packages/standalone/current/bin/codex .local/state/opencode/model.json .opencode/bin/opencode; do printf '%s ' "$(cat "$f")"; done | sed 's/ $//')"
check "Home claude: die Programme sind verlinkt" "/root/.local/share/claude/versions/1 /root/.codex/packages/standalone/current/bin/codex" \
    "$(readlink "$DEST/home/claude/.local/bin/claude") $(readlink "$DEST/home/claude/.local/bin/codex")"
check "Home claude: nicht die Logins der Prüfer (ein erneuerter Schlüssel in einem Home würde den anderen ungültig machen) und nicht ihre Gespräche" "nein nein nein nein nein nein" \
    "$(exists "$DEST/home/claude/.local/share/opencode/auth.json") $(exists "$DEST/home/claude/.local/share/opencode/mcp-auth.json") $(exists "$DEST/home/claude/.codex/auth.json") $(exists "$DEST/home/claude/.codex/sessions") $(exists "$DEST/home/claude/.local/share/opencode/storage") $(exists "$DEST/home/claude/.local/state/opencode/kv.json")"
check "Home: GitHub-Login und SSH-Schlüssel für alle" "github-login ssh-key" \
    "$(cd "$DEST/home/claude" && for f in .config/gh/hosts.yml .ssh/id_ed25519; do printf '%s ' "$(head -n 1 "$f")"; done | sed 's/ $//')"
check "Home: die Shell-Dateien sind die Vorlage des Systems mit der PATH-Zeile, nicht die aus /root (dort kann ein Schlüssel stehen)" "skel-bashrc skel-profile 1 nein" \
    "$(cd "$DEST/home/claude" && printf '%s %s %s %s' "$(head -n 1 .bashrc)" "$(cat .profile)" "$(grep -c '^export PATH=.*\.opencode/bin' .bashrc)" "$(grep -rl 'sk-private\|profile-secret' "$DEST/home" 2>/dev/null | head -n 1 | grep -q . && echo ja || echo nein)")"
check "Home claude: nicht die Einstellungen von OpenCode und Codex (ein Anbieter oder Header kann einen Schlüssel darin haben)" "nein nein" "$(exists "$DEST/home/claude/.config/opencode") $(exists "$DEST/home/claude/.codex/config.toml")"
check "Home: was sonst in /root herumliegt, kommt nicht mit" "nein nein nein nein" "$(exists "$DEST/home/claude/.bash_history") $(exists "$DEST/home/claude/keys") $(exists "$DEST/home/claude/.local/share/rootbridge") $(exists "$DEST/home/claude/.config/gcloud")"
check "tmp/claude gehört Root, die Gruppe des Agenten darf nur hindurch (710); proot darin gehört dem Agenten (700)" "1 1 710 700" \
    "$(grep -c "^chown -h 0:10209 $DEST/tmp/claude$" "$STUB_LOG") $(grep -c "^chown -h 10209:10209 $DEST/tmp/claude/proot$" "$STUB_LOG") $(stat -c %a "$DEST/tmp/claude") $(stat -c %a "$DEST/tmp/claude/proot")"
check "Eigenes /tmp des Agenten: dem Agenten übereignet, offen wie /tmp (1777)" "1 1777" "$(grep -c "^chown -hR 10209:10209 $DEST/tmp/.new-claude$" "$STUB_LOG") $(stat -c %a "$DEST/tmp/claude/guest")"
check "Das /tmp der Kopie geht an Claude (das Gespräch geht weiter), in der Kopie bleibt nur die Datei von Codex, offen wie /tmp (1777)" "conversation 1 1777" \
    "$(cat "$DEST/tmp/claude/guest/claude-0/task.txt") $(find "$DEST/guest/tmp" -mindepth 1 | wc -l) $(stat -c %a "$DEST/guest/tmp")"
check "Das /tmp von Claude: was ein anderer Agent in /tmp der Kopie gemacht hat, geht nicht an Claude und bleibt in der Kopie" "nein private-of-codex" \
    "$([ -e "$DEST/tmp/claude/guest/codex-file" ] && echo ja || echo nein) $(cat "$DEST/guest/tmp/codex-file")"
check "Das /tmp von Claude: ein Socket aus einer beendeten Sitzung kommt nicht mit" nein "$([ -e "$DEST/tmp/claude/guest/dead.sock" ] && echo ja || echo nein)"
check "Das /tmp von Claude: ein Hardlink auf eine Datei des Gastes ist eine eigene Datei geworden (das chown trifft nicht den Gast)" "tool 0" \
    "$(cat "$DEST/tmp/claude/guest/hardlink") $([ "$DEST/tmp/claude/guest/hardlink" -ef "$DEST/guest/usr/bin/tool" ] && echo 1 || echo 0)"
check "Start: das /tmp des Agenten liegt über /tmp des Gastes (nicht das der Kopie)" 1 "$(has "$call" " -b $DEST/tmp/claude/guest:/tmp ")"

# --- the second start keeps what the agent changed in its home
printf 'changed' > "$DEST/home/claude/.claude/credentials"
run agent-run claude /usr/local/bin/rootbridge-claude
check "Zweiter Start: Erfolg" 0 "$RC"
check "Zweiter Start: das Home bleibt, wie der Agent es hat" changed "$(cat "$DEST/home/claude/.claude/credentials")"
export STUB_STORAGE="claude"
run agent-run claude /usr/local/bin/rootbridge-claude
call="$(agent_call)"
check "Die App hat das Recht auf den Speicher: /sdcard ist da, mit der Gruppe 9997" "0 1 1" \
    "$RC $(has "$call" 'su-agent -g 10209 -G 3003 -G 5700 -G 9997 10209 -c ') $(has "$call" ' -b /storage/emulated/0:/sdcard -b /storage/emulated/0 ')"
run agent-run codex /bin/true
check "Die App von Codex hat es nicht: kein /sdcard, keine Gruppe 9997" "0 0 0" "$RC $(has "$(agent_call)" sdcard) $(has "$(agent_call)" 9997)"
unset STUB_STORAGE

# --- an old work folder that a move of an earlier version left open to the group: the next start closes it (codex starts here)
mkdir -p "$DEST/work/open"; printf 'x' > "$DEST/work/open/f"; chmod 2770 "$DEST/work/open"; chmod 660 "$DEST/work/open/f"
# --- codex has its own number and its own home
run agent-run codex /usr/local/bin/rootbridge-codex
check "Alter Arbeitsordner, der der Gruppe offen war: geschlossen" "700 -rw-------" "$(stat -c %a "$DEST/work/open") $(stat -c %A "$DEST/work/open/f")"
rm -rf "$DEST/work"
call="$(agent_call)"
check "Codex: eigene Nummer" 1 "$(has "$call" 'su-agent -g 10210 -G 3003 -G 5700 10210 -c ')"
check "Codex: eigener, leerer Arbeitsordner" "1 0" "$(has "$call" " -b $DEST/workdirs/codex:/root/work ") $(find "$DEST/workdirs/codex" -mindepth 1 | wc -l)"
check "Codex: eigenes Home" 1 "$(has "$call" " -b $DEST/home/codex:/root ")"
check "Codex: eigener Austausch-Ordner" 1 "$(has "$call" " -b $DEST/bridge/codex:")"
check "Codex: die eigenen Daten, mit Anmeldung" "codex-token codex-config codex-talk" \
    "$(cd "$DEST/home/codex" && for f in .codex/auth.json .codex/config.toml .codex/sessions/s1; do printf '%s ' "$(cat "$f")"; done | sed 's/ $//')"
check "Codex: nichts von Claude und OpenCode" "nein nein nein nein nein nein" \
    "$(exists "$DEST/home/codex/.claude") $(exists "$DEST/home/codex/.claude.json") $(exists "$DEST/home/codex/.local/share/claude") $(exists "$DEST/home/codex/.config/opencode") $(exists "$DEST/home/codex/.local/share/opencode") $(exists "$DEST/home/codex/.opencode")"
check "Codex: sein Programm ist verlinkt, das von Claude nicht da" "/root/.codex/packages/standalone/current/bin/codex nein nein" \
    "$(readlink "$DEST/home/codex/.local/bin/codex") $(exists "$DEST/home/codex/.local/bin/claude") $(exists "$DEST/home/codex/.config/gcloud")"
check "Codex: der GitHub-Login ist da" "github-login" "$(head -n 1 "$DEST/home/codex/.config/gh/hosts.yml")"
check "Codex: nur seine eigenen SSH-Schlüssel, keine Kopie der von Claude, seine Konfiguration bleibt" "config id_codex key-of-codex" "$(ls "$DEST/home/codex/.ssh" | tr '\n' ' ')$(cat "$DEST/home/codex/.ssh/id_codex")"
check "Codex: seine eigenen Git-Einstellungen" "git-of-codex ignore-of-codex new-login" "$(head -n 1 "$DEST/home/codex/.gitconfig") $(cat "$DEST/home/codex/.config/git/ignore") $(cat "$DEST/home/codex/.config/git/credentials")"
check "Codex, ohne privaten Schlüssel: Git findet den Login, den seine eigene .gitconfig nicht nennt" 2 "$(grep -c '^.helper = ' "$DEST/home/codex/.gitconfig")"
check "Codex: keine Einstellungen von Git und gh aus dem Gast" "nein nein" "$(exists "$DEST/home/codex/.config/git/config") $(exists "$DEST/home/codex/.config/gh/config.yml")"
check "Claude: die Git-Einstellungen sind da" 1 "$(grep -c 'pager = evil' "$DEST/home/claude/.config/git/config")"
check "Claude: die Schlüssel von Codex sind nicht da" nein "$(exists "$DEST/home/claude/.ssh-codex")"

# --- OpenCode, once its app is there: its own login, nothing of Claude and Codex. In the template .local/state is a link out of
# it (the guest was root's to play with): nothing is copied through it, and nothing is touched on the other side
mkdir -p "$T/outside/claude"; printf 'phone' > "$T/outside/claude/x"; printf 'phone' > "$T/outside/opencode"
mv "$R/.local/state" "$T/state-moved"; ln -s "$T/outside" "$R/.local/state"
mkdir "$DEST/home/opencode"; printf 'claude 10209\ncodex 10210\nopencode 10211\n' > "$DEST/agents"; printf 'claude\ncodex\nopencode\n' > "$CFG/separation"
run agent-run opencode /usr/local/bin/rootbridge-opencode
check "gh ohne SSH-Schlüssel über https (OpenCode), mit Schlüssel wie bisher (Claude)" "1 1" \
    "$(grep -c 'git_protocol: https$' "$DEST/home/opencode/.config/gh/hosts.yml") $(grep -c 'git_protocol: ssh$' "$DEST/home/claude/.config/gh/hosts.yml")"
check "Codex: seine eigene .bashrc aus der Sicherung, mit der PATH-Zeile" "1 1" \
    "$(grep -cx 'export OWN=codex' "$DEST/home/codex/.bashrc") $(grep -c '^export PATH=.*opencode/bin' "$DEST/home/codex/.bashrc")"
check "gh über https: der Login behält sein Datum" "$(stat -c %Y "$R/.config/gh/hosts.yml")" "$(stat -c %Y "$DEST/home/opencode/.config/gh/hosts.yml")"
G="$DEST/home/opencode/.gitconfig"
check "OpenCode: ohne eigene .gitconfig nur Name, E-Mail (die eigene aus .config/git geht vor) und der Login" "Erika Muster own@example.org 4" \
    "$(git config -f "$G" user.name) $(git config -f "$G" user.email) $(git config -f "$G" --list | wc -l)"
gitcred() { env HOME="$T/githome" GIT_CONFIG_NOSYSTEM=1 GIT_TERMINAL_PROMPT=0 git credential "$1" 2>/dev/null; }
mkdir -p "$T/githome"; cp "$G" "$T/githome/.gitconfig"; echo 'https://u:geheim@example.org' > "$T/githome/.git-credentials"
printf 'protocol=https\nhost=other.org\nusername=u\npassword=neu\n\n' | gitcred approve
check "OpenCode: Git liest den kopierten Login und speichert keinen neuen" "1 0" \
    "$(printf 'protocol=https\nhost=example.org\n\n' | gitcred fill | grep -c '^password=geheim$') $(grep -c other.org "$T/githome/.git-credentials")"
check "OpenCode: eigene Nummer" 1 "$(has "$(agent_call)" 'su-agent -g 10211 -G 3003 -G 5700 10211 -c ')"
check "OpenCode: die eigenen Daten, mit Anmeldung" "opencode-token opencode-talk opencode-settings" \
    "$(cd "$DEST/home/opencode" && for f in .local/share/opencode/auth.json .local/share/opencode/storage/s1 .config/opencode/opencode.json; do printf '%s ' "$(cat "$f")"; done | sed 's/ $//')"
check "OpenCode: nichts durch den Link im Vorlagen-Ordner kopiert, die andere Seite unberührt" "nein phone phone" \
    "$(exists "$DEST/home/opencode/.local/state") $(cat "$T/outside/claude/x") $(cat "$T/outside/opencode")"
check "OpenCode: nichts von Claude und Codex" "nein nein nein" \
    "$(exists "$DEST/home/opencode/.claude") $(exists "$DEST/home/opencode/.codex") $(exists "$DEST/home/opencode/.local/share/claude")"
rm -rf "$DEST/home/opencode" "$DEST/home/.filled-opencode" "$DEST/bridge/opencode" "$DEST/tmp/opencode" "$DEST/workdirs/opencode" "$DEST/state/opencode"
rm "$R/.local/state"; mv "$T/state-moved" "$R/.local/state"
printf 'claude 10209\ncodex 10210\n' > "$DEST/agents"; printf 'claude\ncodex\n' > "$CFG/separation"

# --- REVIEWERS of the config of the guest decides what Claude's home gets of the reviewers
newhome() { rm -rf "$DEST/home/claude" "$DEST/home/.filled-claude"; mkdir "$DEST/home/claude"; run agent-run claude /bin/true; }
mkdir -p "$R/.rootbridge-vor-hinweg-claude/1/work" "$R/.rootbridge-vor-hinweg-codex"; printf 'replaced' > "$R/.rootbridge-vor-hinweg-claude/1/work/f"
newhome
check "erster Start: was separation on vorher ersetzt hat, kommt mit ins Home, nur das eigene" "replaced nein ja" \
    "$(cat "$DEST/home/claude/.rootbridge-vor-hinweg/1/work/f") $([ -e "$R/.rootbridge-vor-hinweg-claude" ] && echo ja || echo nein) $([ -d "$R/.rootbridge-vor-hinweg-codex" ] && echo ja || echo nein)"
rmdir "$R/.rootbridge-vor-hinweg-codex"
echo 'REVIEWERS=codex' > "$DEST/guest/etc/termux-rootbridge.conf"; newhome
check "REVIEWERS=codex: nichts von OpenCode in Claudes Home, Codex ist da" "0 nein nein nein ja" \
    "$RC $(exists "$DEST/home/claude/.local/share/opencode") $(exists "$DEST/home/claude/.config/opencode") $(exists "$DEST/home/claude/.opencode") $(exists "$DEST/home/claude/.codex/packages")"
echo 'REVIEWERS=opencode' > "$DEST/guest/etc/termux-rootbridge.conf"
mkdir -p "$R/.local/share/claude-reviewer/opencode" "$R/.local/state/claude-reviewer/opencode"
printf 'reviewer-login' > "$R/.local/share/claude-reviewer/opencode/auth.json"; printf 'reviewer-model' > "$R/.local/state/claude-reviewer/opencode/model.json"; newhome
check "Claude: die eigene Anmeldung und das Modell seines Prüfers OpenCode aus der Sicherung, nichts von OpenCode" "reviewer-login reviewer-model nein nein nein" \
    "$(cat "$DEST/home/claude/.local/share/opencode/auth.json") $(cat "$DEST/home/claude/.local/state/opencode/model.json") $(exists "$DEST/home/claude/.local/share/claude-reviewer") $(exists "$DEST/home/claude/.local/state/claude-reviewer") $(exists "$DEST/home/claude/.local/share/opencode/storage")"
rm -rf "$DEST/home/opencode" "$DEST/home/.filled-opencode" "$DEST/workdirs/opencode"; mkdir "$DEST/home/opencode"
printf 'claude 10209\ncodex 10210\nopencode 10211\n' > "$DEST/agents"; printf 'claude\ncodex\nopencode\n' > "$CFG/separation"
run agent-run opencode /usr/local/bin/rootbridge-opencode
check "OpenCode: die eigene Anmeldung, nichts von Claudes Prüfer" "0 opencode-token nein" \
    "$RC $(cat "$DEST/home/opencode/.local/share/opencode/auth.json") $(exists "$DEST/home/opencode/.local/share/claude-reviewer")"
rm -rf "$R/.local/share/claude-reviewer" "$R/.local/state/claude-reviewer"
printf 'claude 10209\ncodex 10210\n' > "$DEST/agents"; printf 'claude\ncodex\n' > "$CFG/separation"
rm -rf "$DEST/home/opencode" "$DEST/home/.filled-opencode" "$DEST/bridge/opencode" "$DEST/tmp/opencode" "$DEST/workdirs/opencode" "$DEST/state/opencode"
check "REVIEWERS=opencode: nichts von Codex in Claudes Home, OpenCode ist da" "0 nein ja" \
    "$RC $(exists "$DEST/home/claude/.codex") $(exists "$DEST/home/claude/.opencode")"
echo 'FOO=bar' > "$DEST/guest/etc/termux-rootbridge.conf"; newhome
check "Ohne REVIEWERS: Codex" "0 ja nein" "$RC $(exists "$DEST/home/claude/.codex/packages") $(exists "$DEST/home/claude/.config/opencode")"
echo 'REVIEWERS=codex,opencode' > "$DEST/guest/etc/termux-rootbridge.conf"

# --- the arguments of the command: quoted, and a strange TERM is not handed on
: > "$STUB_LOG"
TERM_FOR_TEST='x;rm -rf /' run agent-run claude bash -lc 'echo "$1"' _ 'a b;c'
call="$(agent_call)"
check "Argumente: mit Leerzeichen und Semikolon maskiert" 1 "$(has "$call" "bash -lc echo\\ \\\"\\\$1\\\" _ a\\ b\\;c")"
check "TERM: ein seltsamer Wert wird durch xterm-256color ersetzt" 1 "$(has "$call" 'TERM=xterm-256color ')"
check "TERM: das Seltsame kommt nicht in den Befehl" 0 "$(has "$call" 'rm -rf')"

# --- no agent, no start
: > "$STUB_LOG"
run agent-run opencode /usr/local/bin/rootbridge-opencode
check "Agent ohne App: Fehler" 1 "$RC"
check "Agent ohne App: der Grund steht in der Ausgabe" 1 "$(grep -c 'agents-install' "$T/out.txt")"
check "Agent ohne App: su nicht aufgerufen" 0 "$(grep -c '^su' "$STUB_LOG")"
run agent-run 'claude/../x' /bin/true
check "Seltsamer Name des Agenten: Fehler" 1 "$RC"
check "Seltsamer Name des Agenten: su nicht aufgerufen" 0 "$(grep -c '^su' "$STUB_LOG")"
mv "$CFG/separation" "$CFG/separation.off"
run agent-run claude /bin/true
check "Ohne die Liste der Agenten: Fehler" 1 "$RC"
check "Ohne die Liste der Agenten: su nicht aufgerufen" 0 "$(grep -c '^su' "$STUB_LOG")"
mv "$CFG/separation.off" "$CFG/separation"

# --- what root checks: the folder must be root's, the home must belong to the app
mv "$DEST/agents" "$DEST/agents.off"; printf 'claude 10209\n' > "$DEST/agents"
run agent-run codex /bin/true
check "Keine Nummer in agents: Fehler" 1 "$RC"
check "Keine Nummer in agents: der Grund steht in der Ausgabe" 1 "$(grep -c 'codex hat keine Benutzernummer' "$T/out.txt")"
mv -f "$DEST/agents.off" "$DEST/agents"
rm -rf "$DEST/home/codex"; ln -s "$T" "$DEST/home/codex"
: > "$STUB_LOG"
run agent-run codex /bin/true
check "Home ist ein Link: Fehler" 1 "$RC"
check "Home ist ein Link: su nicht für den Agenten aufgerufen" 0 "$(grep -c '^su-agent' "$STUB_LOG")"
rm -f "$DEST/home/codex"; mkdir "$DEST/home/codex"

# --- a home that is not empty is never overwritten before its first fill
rm -f "$DEST/home/.filled-codex"; printf 'mine' > "$DEST/home/codex/note"
run agent-run codex /bin/true
check "Home nicht leer vor dem ersten Füllen: Fehler" 1 "$RC"
check "Home nicht leer: nichts überschrieben" mine "$(cat "$DEST/home/codex/note")"
check "Home nicht leer: kein Rest" 0 "$(find "$DEST/home" -maxdepth 1 -name '.fill-*' | wc -l)"
rm -f "$DEST/home/codex/note"

# --- the sessions: rootbridge start puts the command of agent-run in tmux; apt does not start; a shell starts as an agent
: > "$STUB_LOG"; rm -f "$T_TMUX_SESSION"
run start --no-attach claude
check "start: Erfolg" 0 "$RC"
check "start: tmux startet agent-run für claude" 1 "$(grep -c "^tmux new-session -d -s ubuntu -n claude .*rootbridge agent-run claude /usr/local/bin/rootbridge-claude" "$STUB_LOG")"
check "start: kein Paket-Update im Gast der Trennung" 0 "$(grep -c 'ubuntu-apt' "$STUB_LOG")"
check "start: kein proot-distro" 0 "$(grep -c 'proot-distro' "$STUB_LOG")"
: > "$STUB_LOG"; rm -f "$T_TMUX_SESSION"
run new
check "new: tmux startet agent-run für claude mit --new" 1 "$(grep -c "^tmux new-session -d -s ubuntu -n claude .*rootbridge agent-run claude /usr/local/bin/rootbridge-claude --new$" "$STUB_LOG")"
run start --no-attach opencode
check "start ohne App: Fehler" 1 "$RC"
check "start ohne App: der Grund steht in der Ausgabe" 1 "$(grep -c 'agents-install' "$T/out.txt")"
: > "$STUB_LOG"
run shell
check "shell: Erfolg" 0 "$RC"
check "shell: als claude" 1 "$(has "$(agent_call)" 'su-agent -g 10209 -G 3003 -G 5700 10209 -c ')"
check "shell: mit der Shell des Gastes" 1 "$(has "$(agent_call)" ' /bin/bash -l')"
printf 'codex\n' > "$CFG/separation"
: > "$STUB_LOG"
run shell
check "shell: ohne App für das Standardprogramm als der erste Agent" 1 "$(has "$(agent_call)" 'su-agent -g 10210 -G 3003 -G 5700 10210 -c ')"
printf 'claude\ncodex\n' > "$CFG/separation"

# --- codex-login: in the home of Codex, and again in the home of Claude (its review hook calls Codex from there)
: > "$STUB_LOG"
run codex-login --device-auth
check "codex-login: Erfolg" 0 "$RC"
check "codex-login: zuerst als codex, dann als claude" "10210 10209" "$(grep '^su-agent' "$STUB_LOG" | sed 's/^su-agent -g \([0-9]*\) .*/\1/' | tr '\n' ' ' | sed 's/ $//')"
check "codex-login: beide mit dem Befehl codex login" 2 "$(grep -c 'codex\\ login' "$STUB_LOG")"
check "codex-login: der Hinweis auf das Home von Claude" 1 "$(grep -c 'Prüfung der Commits' "$T/out.txt")"
check "codex-login: sagt am Anfang, dass es zwei sind" 1 "$(grep -c '^Codex-Anmeldung 1 von 2: für Codex selbst' "$T/out.txt")"
# the command in the guest itself, with a codex that is logged in or not
mkdir -p "$T/loginhome/.local/bin"
printf '#!/bin/bash\n[ "$*" != "login status" ] || exit "$LOGGED_OUT"\necho "codex $*"\n' > "$T/loginhome/.local/bin/codex"; chmod +x "$T/loginhome/.local/bin/codex"
login_as() {   # <0 logged in, 1 not> <answer>
    ( eval "$(sed -n '/^codex_login_as()/,/^}/p' "$T/bin/rootbridge")"
      guest_login() { shift; env HOME="$T/loginhome" LOGGED_OUT="$logged_out" "$@"; }
      # shellcheck disable=SC2034   # codex_login_as reads them
      logged_out="$1" ask=1 withkey=0; codex_login_as codex --device-auth <<< "$2" 2>/dev/null )
}
check "codex-login im Gast: eine gespeicherte Anmeldung bleibt nur mit deinem Nein" \
    "Die Anmeldung bleibt.|codex login --device-auth|codex login --device-auth" "$(login_as 0 "")|$(login_as 0 j)|$(login_as 1 "")"
: > "$STUB_LOG"
printf 'sk-secret-key\n' | env STUB_READ_STDIN=1 HOME="$T/home" PREFIX="$T/prefix" PATH="$T/stubs:$PATH" RB_SU="$T/stubs/su" BRIDGE_DIR="$T/home/.rootbridge" \
    RB_SEPARATION_DIR="$DEST" RB_AGENT_GROUP=5700 timeout 60 bash "$T/bin/rootbridge" codex-login --with-api-key > "$T/out.txt" 2>&1
check "codex-login --with-api-key: beide Anmeldungen bekommen den Schlüssel" "stdin of 10210: sk-secret-key stdin of 10209: sk-secret-key" \
    "$(grep '^stdin of' "$STUB_LOG" | tr '\n' ' ' | sed 's/ $//')"
check "codex-login --with-api-key: der Schlüssel steht in keinem Befehl" 0 "$(grep -c '^su-agent.*sk-secret-key' "$STUB_LOG")"
: > "$STUB_LOG"
run login some-server
check "login: als claude" 1 "$(grep -c '^su-agent -g 10209 ' "$STUB_LOG")"

# --- REVIEWERS=opencode: Codex does not review, so Claude's home gets no Codex login, and no key
echo 'REVIEWERS=opencode' > "$DEST/guest/etc/termux-rootbridge.conf"
: > "$STUB_LOG"
printf 'sk-secret-key\n' | env STUB_READ_STDIN=1 HOME="$T/home" PREFIX="$T/prefix" PATH="$T/stubs:$PATH" RB_SU="$T/stubs/su" BRIDGE_DIR="$T/home/.rootbridge" \
    RB_SEPARATION_DIR="$DEST" RB_AGENT_GROUP=5700 timeout 60 bash "$T/bin/rootbridge" codex-login --with-api-key > "$T/out.txt" 2>&1
check "REVIEWERS=opencode: codex-login nur für Codex" "stdin of 10210: sk-secret-key" "$(grep '^stdin of' "$STUB_LOG" | tr '\n' ' ' | sed 's/ $//')"
check "REVIEWERS=opencode: der Hinweis, dass in Claude kein Login nötig ist" 1 "$(grep -c 'kein Login nötig' "$T/out.txt")"
echo 'REVIEWERS=codex,opencode' > "$DEST/guest/etc/termux-rootbridge.conf"

# --- only Claude's app and REVIEWERS=opencode: no home needs a Codex login, and that is said, not reported as done
echo 'REVIEWERS=opencode' > "$DEST/guest/etc/termux-rootbridge.conf"; printf 'claude\n' > "$CFG/separation"
run codex-login
check "Nur Claude und REVIEWERS=opencode: codex-login meldet, dass nichts zu tun war" "1 1" "$RC $(grep -c 'Kein Home braucht ein Codex-Login' "$T/out.txt")"
echo 'REVIEWERS=codex,opencode' > "$DEST/guest/etc/termux-rootbridge.conf"; printf 'claude\ncodex\n' > "$CFG/separation"

# --- only Claude's app: codex-login logs in Claude's home alone (the review hook calls Codex from there)
printf 'claude\n' > "$CFG/separation"
: > "$STUB_LOG"
run codex-login
check "codex-login nur mit Claudes App: Erfolg" 0 "$RC"
check "codex-login nur mit Claudes App: nur als claude" "10209" "$(grep '^su-agent' "$STUB_LOG" | sed 's/^su-agent -g \([0-9]*\) .*/\1/' | tr '\n' ' ' | sed 's/ $//')"
printf 'opencode\n' > "$CFG/separation"
run codex-login
check "codex-login ohne App für Codex und Claude: Fehler" 1 "$RC"
printf 'claude\ncodex\n' > "$CFG/separation"

# --- another work folder than /root/work: no start, no move
printf 'DISTRO=debian\nVOICE=on\nWORKDIR=/root/src\nSIDEKEY=off\nHEADSET=off\nHOMEKEY=off\n' > "$CFG/config"
: > "$STUB_LOG"
run agent-run claude /bin/true
check "Anderer Arbeitsordner: kein Start" "1 0" "$RC $(grep -c '^su' "$STUB_LOG")"
run separation setup
check "Anderer Arbeitsordner: kein Umzug" "1 1" "$RC $(grep -c 'kennt nur /root/work' "$T/out.txt")"
printf 'DISTRO=debian\nVOICE=on\nTOOL_OPENCODE=on\nSIDEKEY=off\nHEADSET=off\nHOMEKEY=off\n' > "$CFG/config"

# --- the session ends at once (su or proot failed): start says so
: > "$STUB_LOG"; rm -f "$T_TMUX_SESSION"
STUB_TMUX_DIES=1 run start --no-attach claude
check "Sitzung endet sofort: start meldet den Fehler" "1 1" "$RC $(grep -c 'endete sofort' "$T/out.txt")"
rm -f "$T_TMUX_SESSION"

# --- the app has another number than the one stored (Android gave it away): no start
STUB_APPS="claude:10300 codex:10210" run agent-run claude /bin/true
check "App hat eine andere Nummer: Fehler" "1 1" "$RC $(grep -c 'hat jetzt die Nummer 10300' "$T/out.txt")"
check "App hat eine andere Nummer: kein su für den Agenten" 0 "$(grep -c '^su-agent' "$STUB_LOG")"
STUB_APPS="codex:10210" run agent-run claude /bin/true
check "App ist weg: Fehler" "1 1" "$RC $(grep -c 'hat jetzt die Nummer keine' "$T/out.txt")"

# --- rootbridge agents-renew was cut off: the old app lies in renew/ until all files have the new number
mkdir -p "$DEST/renew"; : > "$DEST/renew/claude.apk"
run agent-run claude /bin/true
check "App halb erneuert: kein Start, der Weg steht da" "1 1" "$RC $(grep -c 'halb erneuert.*rootbridge agents-renew claude' "$T/out.txt")"
rm -r "$DEST/renew"

# --- the preparation fails: rootbridge start says so and makes no window
cp "$DEST/agents" "$DEST/agents.keep"; printf 'codex 10210\n' > "$DEST/agents"
: > "$STUB_LOG"
run start --no-attach claude
check "Vorbereitung scheitert: start meldet den Fehler" "1 1" "$RC $(grep -c 'keine Benutzernummer' "$T/out.txt")"
check "Vorbereitung scheitert: kein Fenster angelegt" 0 "$(grep -c '^tmux new-' "$STUB_LOG")"
: > "$T_TMUX_SESSION"; : > "$STUB_LOG"
STUB_WINDOW=claude ANSWER=j run new
check "Vorbereitung scheitert: new lässt das laufende Gespräch in Ruhe" "1 1 0" "$RC $(grep -c 'keine Benutzernummer' "$T/out.txt") $(grep -c '^tmux respawn' "$STUB_LOG")"
mv -f "$DEST/agents.keep" "$DEST/agents"
STUB_WINDOW=claude ANSWER=j run new
check "new bei laufendem Claude: agent-run mit --new im selben Fenster" "0 1" "$RC $(grep -c '^tmux respawn-window -k -t =ubuntu:claude .*rootbridge agent-run claude /usr/local/bin/rootbridge-claude --new$' "$STUB_LOG")"
rm -f "$T_TMUX_SESSION"

# --- sound: claude and codex play through rootbridge-speak-play (RB_SPEAK_PLAY), and get the recorded voice; no PulseAudio cookie
printf 'DISTRO=debian\nVOICE=on\nTOOL_OPENCODE=on\nSIDEKEY=off\nHEADSET=off\nHOMEKEY=off\n' > "$CFG/config"
guestvoice=/usr/local/share/rootbridge-voice/voice.wav
mkdir -p "$T/home/.config/pulse"; printf 'cookie-1' > "$T/home/.config/pulse/cookie"
rm -rf "$DEST/audio"
: > "$STUB_LOG"
run agent-run claude /bin/true
call="$(grep '^su-agent' "$STUB_LOG" | tail -n 1)"
check "Ton: Claude spielt über rootbridge-speak-play, auch mit Spracheingabe (VOICE=on)" 1 \
    "$(has "$call" " RB_SPEAK_PLAY=/usr/local/bin/rootbridge-speak-play")"
guestcookie=/data/data/com.termux/files/home/.config/pulse/cookie
check "Mikrofon: Claude bekommt mit VOICE=on den Cookie, als Kopie nur für die eigene Gruppe, gebunden auf den Termux-Pfad, mit Server und Cookie in der Umgebung" "1 1 cookie-1 1 0" \
    "$(has "$call" " -b $DEST/audio/cookie-claude:$guestcookie ") $(has "$call" " PULSE_SERVER=127.0.0.1 PULSE_COOKIE=$guestcookie ") $(cat "$DEST/audio/cookie-claude") $(grep -c "^chown 0:10209 $DEST/audio/cookie-claude.new" "$STUB_LOG") $(grep -c "^chown 0:5700 $DEST/audio/cookie" "$STUB_LOG")"
check "ptt: Claude bekommt den Wächter und das Piepen (Termux sieht die Aufnahme nicht)" "1 1" "$(has "$call" " RB_PTT_WATCH=on ") $(has "$call" " RB_PTT_BEEP=on ")"
printf 'DISTRO=debian\nVOICE=on\nPTT_BEEP=off\nTOOL_OPENCODE=on\nSIDEKEY=off\nHEADSET=off\nHOMEKEY=off\n' > "$CFG/config"
run agent-run claude /bin/true
call2="$(grep '^su-agent' "$STUB_LOG" | tail -n 1)"
check "ptt: PTT_BEEP=off: kein Piepen, der Wächter für die Tonabsenkung bleibt" "0 1" "$(has "$call2" "RB_PTT_BEEP") $(has "$call2" " RB_PTT_WATCH=on ")"
printf 'DISTRO=debian\nVOICE=on\nTOOL_OPENCODE=on\nSIDEKEY=off\nHEADSET=off\nHOMEKEY=off\n' > "$CFG/config"
run agent-run claude /bin/true
check "Mikrofon: der Einhängepunkt im Gast ist eine Datei, vom Root gemacht; nichts im Austausch-Ordner oder im Home" "ja nein nein" \
    "$(exists "$DEST/guest$guestcookie") $(exists "$DEST/bridge/claude/pulse-cookie") $(exists "$DEST/home/claude/.config/pulse/cookie")"
check "Ton: Claude bekommt auch die aufgenommene Stimme, gebunden und im Programm angegeben" "1 1" \
    "$(has "$call" " -b $DEST/audio/voice-claude.wav:$guestvoice ") $(has "$call" " RB_SPEAK_VOICE_SAMPLE=$guestvoice ")"
check "Ton: die Stimme ist die aus /root des Gastes, nur für die Gruppe dieses Agenten (nicht die gemeinsame)" "my-voice 1 0" \
    "$(cat "$DEST/audio/voice-claude.wav") $(grep -c "^chown 0:10209 $DEST/audio/voice-claude.wav.new" "$STUB_LOG") $(grep -c "^chown 0:5700 $DEST/audio/voice" "$STUB_LOG")"
check "Ton: Einhängepunkt der Stimme im Gast (Datei, vom Root gemacht, Ordner 755)" "ja 755" \
    "$(exists "$DEST/guest$guestvoice") $(stat -c %a "$DEST/guest/usr/local/share/rootbridge-voice")"
check "Ton: nichts davon im Home des Agenten" "nein" "$(exists "$DEST/home/claude/.local/share/rootbridge")"

cp "$DEST/agents" "$T/agents.keep3"; cp "$CFG/separation" "$T/flag.keep3"
echo "opencode 10211" >> "$DEST/agents"; echo opencode >> "$CFG/separation"; mkdir -p "$DEST/home/opencode"
run agent-run opencode /bin/true
call="$(grep '^su-agent' "$STUB_LOG" | tail -n 1)"
check "Ton: OpenCode liest nichts vor: weder Ton-Programm noch Stimme noch Mikrofon" "0 0 0 0" \
    "$(has "$call" "RB_SPEAK_PLAY") $(has "$call" "voice-") $(has "$call" "RB_SPEAK_VOICE_SAMPLE") $(has "$call" "cookie")"
cp "$T/agents.keep3" "$DEST/agents"; cp "$T/flag.keep3" "$CFG/separation"; rm -rf "$DEST/home/opencode" "$DEST/home/.filled-opencode" "$DEST/bridge/opencode" "$DEST/tmp/opencode" "$DEST/state/opencode" "$DEST/workdirs/opencode"

run agent-run codex /bin/true
call="$(grep '^su-agent' "$STUB_LOG" | tail -n 1)"
check "Ton: Codex ebenso wie Claude (Ton-Programm und eigene Stimme)" "1 1" \
    "$(has "$call" " RB_SPEAK_PLAY=/usr/local/bin/rootbridge-speak-play") $(has "$call" " -b $DEST/audio/voice-codex.wav:")"
check "Mikrofon: Codex bekommt weder den Wächter noch das Piepen von ptt" "0" "$(has "$call" "RB_PTT_")"
check "Mikrofon: Codex bekommt keinen Cookie, keinen Server, keine Kopie" "0 0 nein" \
    "$(has "$call" "cookie") $(has "$call" "PULSE_") $(exists "$DEST/audio/cookie-codex")"

# the player is only set when the guest has it and PulseAudio holds the four inputs itself
chmod -x "$DEST/guest/usr/local/bin/rootbridge-speak-play"
run agent-run claude /bin/true
call="$(grep '^su-agent' "$STUB_LOG" | tail -n 1)"
check "Ton: ein Gast ohne rootbridge-speak-play (Kopie von vor dem Programm): kein RB_SPEAK_PLAY (stattdessen /bin/false, nicht das play des Gastes)" "0 1" "$(has "$call" "RB_SPEAK_PLAY=/usr/local") $(has "$call" "RB_SPEAK_PLAY=/bin/false")"
chmod +x "$DEST/guest/usr/local/bin/rootbridge-speak-play"
cp "$T/modules.txt" "$T/modules.keep"; sed -i '/port=47220/d' "$T/modules.txt"
run agent-run claude /bin/true
call="$(grep '^su-agent' "$STUB_LOG" | tail -n 1)"
check "Ton: fehlt einer der vier Eingänge (Port von einer anderen App belegt): kein RB_SPEAK_PLAY (stattdessen /bin/false, nicht das play des Gastes)" "0 1" "$(has "$call" "RB_SPEAK_PLAY=/usr/local") $(has "$call" "RB_SPEAK_PLAY=/bin/false")"
cp "$T/modules.keep" "$T/modules.txt"; : > "$T/pa-down"
run agent-run claude /bin/true
call="$(grep '^su-agent' "$STUB_LOG" | tail -n 1)"
check "Ton: PulseAudio läuft nicht: kein RB_SPEAK_PLAY (stattdessen /bin/false, nicht das play des Gastes)" "0 1" "$(has "$call" "RB_SPEAK_PLAY=/usr/local") $(has "$call" "RB_SPEAK_PLAY=/bin/false")"
rm -f "$T/pa-down"
run agent-run claude /bin/true
call="$(grep '^su-agent' "$STUB_LOG" | tail -n 1)"
check "Ton: wieder alles da: RB_SPEAK_PLAY gesetzt" 1 "$(has "$call" "RB_SPEAK_PLAY")"

# the sound of the agent's app: it plays without PulseAudio and records for Claude, without the cookie
sound="$T/lib/termux-rootbridge/rootbridge-app-run.py" rec="$DEST/guest/usr/local/lib/termux-rootbridge/rec"
printf 'import sys\nassert sys.argv[1] == "sound" and int(sys.argv[5])\nprint("rootbridge.sound." + sys.argv[2].rsplit(".", 1)[1], sys.argv[4])\n' > "$sound"
: > "$STUB_LOG"; run agent-run claude /bin/true
check "App-Ton: eine App von vorher wird nicht gekoppelt" "0 nein" "$(grep -c '^content' "$STUB_LOG") $(exists "$CFG/app-secrets/claude")"
STUB_PROVIDER=1 run agent-run claude /bin/true; STUB_PROVIDER=1 run agent-run codex /bin/true
secret="$(cat "$CFG/app-secrets/claude")"
check "App-Ton: Root koppelt die App, das Geheimnis hat nur Termux" "1 64 600 0" \
    "$(grep -c "^content call --uri content://dev.epaper.rootbridge.agent.claude.pairing --method pair --arg $secret\$" "$STUB_LOG") ${#secret} $(stat -c %a "$CFG/app-secrets/claude") $(has "$(grep '^su-agent' "$STUB_LOG")" "RB_SOUND")"
: > "$STUB_LOG"; STUB_PROVIDER=1 run agent-run claude /bin/true
check "App-Ton: gekoppelt wird nur einmal" 0 "$(grep -c '^content' "$STUB_LOG")"
call="$(grep '^su-agent' "$STUB_LOG" | tail -n 1)"
check "App-Ton: ein Gast ohne rec (Kopie von vor dem Programm) bleibt bei PulseAudio und dem Cookie" "0 1 0" \
    "$(has "$call" "RB_SOUND") $(has "$call" " PULSE_COOKIE=$guestcookie ") $(grep -c '^pm grant' "$STUB_LOG")"
player="$DEST/guest/usr/local/bin/rootbridge-speak-play"; cp "$player" "$T/player.keep"; echo '# RB_SOUND' >> "$player"
run agent-run claude /bin/true
call="$(grep '^su-agent' "$STUB_LOG" | tail -n 1)"
check "App-Ton: ein Gast ohne rec spielt über die App und behält für das Mikrofon den Cookie" "1 0 1" \
    "$(has "$call" " RB_SOUND=rootbridge.sound.claude ") $(has "$call" "RB_SOUND_MIC") $(has "$call" " PULSE_COOKIE=$guestcookie ")"
mkdir -p "${rec%/*}"; printf '#!/bin/sh\n' > "$rec"; chmod +x "$rec"; : > "$T/pa-down"
: > "$STUB_LOG"; run agent-run claude /bin/true
check "App-Ton: nimmt Claude über die App auf, lässt PulseAudio das Mikrofon los" "1 0" \
    "$(grep -c '^pactl unload-module module-sles-source$' "$STUB_LOG") $(grep -c '^pactl load-module' "$STUB_LOG")"
call="$(grep '^su-agent' "$STUB_LOG" | tail -n 1)"
check "App-Ton: Claude spielt und nimmt über die App auf, auch ohne PulseAudio; kein Cookie, auch keine Kopie" "1 1 1 1 0 nein" \
    "$(has "$call" " RB_SOUND=rootbridge.sound.claude ") $(has "$call" " RB_SPEAK_PLAY=/usr/local/bin/rootbridge-speak-play") $(has "$call" " RB_SOUND_MIC=on RB_PTT_WATCH=on ") $(has "$call" " RB_PTT_BEEP=on ") $(has "$call" "cookie") $(exists "$DEST/audio/cookie-claude")"
run agent-run codex /bin/true
call="$(grep '^su-agent' "$STUB_LOG" | tail -n 1)"
check "App-Ton: Codex spielt nur" "1 0" "$(has "$call" " RB_SOUND=rootbridge.sound.codex ") $(has "$call" "RB_PTT_")"
rm -f "$T/pa-down"
printf 'print("rootbridge.sound.x off")\n' > "$sound"
: > "$STUB_LOG"; run agent-run claude /bin/true
check "App-Ton: eine App von vorher bekommt kein Mikrofonrecht, auch mit neuem Gast" 0 "$(grep -c '^pm grant' "$STUB_LOG")"
check "App-Ton: ohne Mikrofon der App nimmt PulseAudio wieder auf" "1 0" \
    "$(grep -c '^pactl load-module module-sles-source$' "$STUB_LOG") $(grep -c '^pactl unload-module' "$STUB_LOG")"
STUB_PROVIDER=1 run agent-run claude /bin/true
call="$(grep '^su-agent' "$STUB_LOG" | tail -n 1)"
check "App-Ton: darf die App noch nicht aufnehmen, bleibt es beim Cookie, und sie bekommt das Recht" "1 0 1 1" \
    "$(has "$call" " RB_SOUND=rootbridge.sound.x ") $(has "$call" "RB_SOUND_MIC") $(has "$call" " PULSE_COOKIE=$guestcookie ") $(grep -c '^pm grant dev.epaper.rootbridge.agent.claude android.permission.RECORD_AUDIO' "$STUB_LOG")"
: > "$STUB_LOG"; STUB_PROVIDER=1 STUB_MIC_FLAGS="USER_SET" run agent-run claude /bin/true
check "App-Ton: hat der Nutzer das Mikrofon selbst verboten, bleibt es dabei" 0 "$(grep -c '^pm grant' "$STUB_LOG")"
printf 'import sys; sys.exit(3)\n' > "$sound"; : > "$STUB_LOG"; STUB_PROVIDER=1 run agent-run claude /bin/true
check "App-Ton: nach voice stop kein neues Koppeln" 0 "$(grep -c '^content' "$STUB_LOG")"
printf 'import sys; sys.exit(1)\n' > "$sound"; STUB_PROVIDER=1 run agent-run claude /bin/true
check "App-Ton: antwortet die App nicht (neu installiert), wird sie neu gekoppelt" "1 nein" \
    "$(grep -c '^content' "$STUB_LOG") $([ "$secret" = "$(cat "$CFG/app-secrets/claude")" ] && echo ja || echo nein)"
rm "$rec"; cp "$CFG/config" "$T/config.keep"; echo VOICE=off >> "$CFG/config"
: > "$STUB_LOG"; STUB_MIC=true run agent-run claude /bin/true
check "App-Ton: mit VOICE=off nimmt Root das Mikrofonrecht wieder zurück, auch wenn rec schon weg ist" "0 1" "$RC $(grep -c '^pm revoke dev.epaper.rootbridge.agent.claude android.permission.RECORD_AUDIO' "$STUB_LOG")"
: > "$STUB_LOG"; STUB_MIC=true STUB_MIC_FLAGS=USER_SET run agent-run claude /bin/true
check "App-Ton: hat der Nutzer es selbst erlaubt, bleibt es" 0 "$(grep -c '^pm revoke' "$STUB_LOG")"
mv "$T/config.keep" "$CFG/config"
mv "$T/player.keep" "$player"; rm -rf "$sound" "$CFG/app-secrets"

# the voice assistant on but reading aloud off (VOICE=on, SPEAK=off): neither the player nor the recording of the voice
printf 'DISTRO=debian\nVOICE=on\nSPEAK=off\nTOOL_OPENCODE=on\nSIDEKEY=off\nHEADSET=off\nHOMEKEY=off\n' > "$CFG/config"
run agent-run claude /bin/true
call="$(grep '^su-agent' "$STUB_LOG" | tail -n 1)"
check "Ton: VOICE=on, aber SPEAK=off: kein Ton-Programm (false statt play), keine gespeicherte Stimme, die Kopie ist weg" "0 0 nein" \
    "$(has "$call" "RB_SPEAK_PLAY=/usr/local") $(has "$call" "voice-") $(exists "$DEST/audio/voice-claude.wav")"
check "Mikrofon: VOICE=on, SPEAK=off: /voice braucht das Vorlesen nicht, der Cookie, der Wächter und das Piepen von ptt bleiben" "1 1 1" "$(has "$call" " PULSE_COOKIE=$guestcookie ") $(has "$call" " RB_PTT_WATCH=on ") $(has "$call" " RB_PTT_BEEP=on ")"
printf 'DISTRO=debian\nVOICE=on\nTOOL_OPENCODE=on\nSIDEKEY=off\nHEADSET=off\nHOMEKEY=off\n' > "$CFG/config"
run agent-run claude /bin/true

# without reading aloud (SPEAK=off, VOICE=off) nothing of it, and what was copied goes
printf 'DISTRO=debian\nVOICE=off\nSPEAK=off\nTOOL_OPENCODE=on\nSIDEKEY=off\nHEADSET=off\nHOMEKEY=off\n' > "$CFG/config"
run agent-run claude /bin/true
call="$(grep '^su-agent' "$STUB_LOG" | tail -n 1)"
check "Ton: Vorlesen aus: kein Ton-Programm, keine Stimme, die Kopie ist weg" "0 0 nein" \
    "$(has "$call" "RB_SPEAK_PLAY=/usr/local") $(has "$call" "voice-") $(exists "$DEST/audio/voice-claude.wav")"
check "Mikrofon: VOICE=off: kein Cookie im Aufruf, die Kopie des Cookies ist weg" "0 nein" "$(has "$call" "cookie") $(exists "$DEST/audio/cookie-claude")"
printf 'DISTRO=debian\nVOICE=on\nTOOL_OPENCODE=on\nSIDEKEY=off\nHEADSET=off\nHOMEKEY=off\n' > "$CFG/config"
run agent-run claude /bin/true

# the switches set in Termux before the folder of an agent existed come along with its first start, and only then
mkdir -p "$T/home/.rootbridge"
rm -f "$T/home/.cache/rootbridge-speak-seeded-codex" "$DEST/bridge/codex/speak-off" "$DEST/bridge/codex/speak-first"
: > "$T/home/.rootbridge/speak-off"
run agent-run codex /bin/true
check "Schalter aus Termux: beim ersten Start in den Ordner übernommen (speak-off ja, speak-first nein)" "ja nein" \
    "$(exists "$DEST/bridge/codex/speak-off") $(exists "$DEST/bridge/codex/speak-first")"
rm -f "$T/home/.rootbridge/speak-off"
run agent-run codex /bin/true
check "Schalter: bei den nächsten Starts nicht mehr überschrieben (was der Gast selbst gesetzt hat, bleibt)" ja "$(exists "$DEST/bridge/codex/speak-off")"
rm -f "$DEST/bridge/codex/speak-off"

# --- the switches of reading aloud and the stop go to the exchange folder of each agent
: > "$STUB_LOG"
run voice speak off
check "Vorlesen aus: speak-off in beiden Austausch-Ordnern der Liste, nicht im ohne App" "ja ja" "$(exists "$DEST/bridge/claude/speak-off") $(exists "$DEST/bridge/codex/speak-off")"
check "Vorlesen aus: die Marke speak-stopped (Modus 666) in den Ordnern" "666 666" "$(stat -c %a "$DEST/bridge/claude/speak-stopped") $(stat -c %a "$DEST/bridge/codex/speak-stopped")"
run voice speak on
check "Vorlesen an: speak-off ist weg" "nein nein" "$(exists "$DEST/bridge/claude/speak-off") $(exists "$DEST/bridge/codex/speak-off")"
run voice speak first
check "Nur die Kurzfassung: speak-first in den Ordnern" "ja ja" "$(exists "$DEST/bridge/claude/speak-first") $(exists "$DEST/bridge/codex/speak-first")"
run voice speak all
check "Die ganze Antwort: speak-first ist weg" "nein nein" "$(exists "$DEST/bridge/claude/speak-first") $(exists "$DEST/bridge/codex/speak-first")"

# toggle and status read the state in the exchange folder of claude (the guest can switch there too)
: > "$DEST/bridge/claude/speak-off"; rm -f "$T/home/.rootbridge/speak-off"
run voice speak status
check "Vorlesen status: der Schalter in Claudes Ordner zählt (aus), auch wenn Termux ihn nicht hat" "Vorlesen: aus" "$(cat "$T/out.txt")"
run voice speak toggle
check "Vorlesen toggle: schaltet von aus auf an, in Termux und in den Ordnern" "Vorlesen: an nein nein nein" \
    "$(cat "$T/out.txt") $(exists "$T/home/.rootbridge/speak-off") $(exists "$DEST/bridge/claude/speak-off") $(exists "$DEST/bridge/codex/speak-off")"
run voice speak toggle
check "Vorlesen toggle: und wieder aus" "Vorlesen: aus ja ja" "$(cat "$T/out.txt") $(exists "$DEST/bridge/claude/speak-off") $(exists "$DEST/bridge/codex/speak-off")"
run voice speak on

# --- setup writes the list of the agents
rm -f "$CFG/separation"
mkdir -p "$T/prefix/bin" "$T/prefix/lib" "$T/prefix/libexec/proot" "$T/prefix/var/lib/proot-distro/containers/debian/rootfs/root" "$T/proc"
cat > "$T/stubs/su-setup" <<'STUB'
#!/bin/bash
cat > /dev/null
echo "claude: Benutzernummer 10209, Home /x/home/claude"
echo "opencode: App nicht installiert (rootbridge agents-install), übersprungen"
echo "codex: Benutzernummer 10210, Home /x/home/codex"
echo "Fertig: /x"
STUB
chmod +x "$T/stubs/su-setup"
# root says no (nothing of the script ran) or the script refuses before it made anything: no copy, so no note; after "Beginne in": the note stays
for mode in denied refused started; do
    cat > "$T/stubs/su-$mode" <<STUB
#!/bin/bash
cat > /dev/null
case $mode in denied) echo "su: Permission denied" ;; refused) echo "Es laufen noch Sitzungen im Gast" ;; started) echo "Beginne in $DEST"; echo "Kopieren scheiterte" ;; esac
exit 1
STUB
    chmod +x "$T/stubs/su-$mode"
    rm -f "$CFG/separation-copy"
    printf 'j\n' | env HOME="$T/home" PREFIX="$T/prefix" PATH="$T/stubs:$PATH" RB_SU="$T/stubs/su-$mode" BRIDGE_DIR="$T/home/.rootbridge" \
        RB_PROC_DIR="$T/proc" RB_SEPARATION_DIR="$DEST" timeout 60 bash "$T/bin/rootbridge" separation setup > "$T/out.txt" 2>&1
    rc=$?
    check "Umzug scheitert ($mode): Fehler, die Notiz über die Kopie nur nach 'Beginne in'" "1 $([ $mode = started ] && echo ja || echo nein)" \
        "$rc $([ -e "$CFG/separation-copy" ] && echo ja || echo nein)"
done
: > "$CFG/separation-copy"   # a note from an earlier setup (after separation off): a refused retry must not take it away
printf 'j\n' | env HOME="$T/home" PREFIX="$T/prefix" PATH="$T/stubs:$PATH" RB_SU="$T/stubs/su-denied" BRIDGE_DIR="$T/home/.rootbridge" \
    RB_PROC_DIR="$T/proc" RB_SEPARATION_DIR="$DEST" timeout 60 bash "$T/bin/rootbridge" separation setup > "$T/out.txt" 2>&1
check "Umzug verweigert, Notiz von früher: sie bleibt" ja "$([ -e "$CFG/separation-copy" ] && echo ja || echo nein)"
printf 'j\n' | env HOME="$T/home" PREFIX="$T/prefix" PATH="$T/stubs:$PATH" RB_SU="$T/stubs/su-setup" BRIDGE_DIR="$T/home/.rootbridge" \
    RB_PROC_DIR="$T/proc" RB_SEPARATION_DIR="$DEST" timeout 60 bash "$T/bin/rootbridge" separation setup > "$T/out.txt" 2>&1
check "Umzug: Erfolg" 0 "$?"
check "Umzug: die Liste nennt die Agenten mit Nummer" "claude codex" "$(tr '\n' ' ' < "$CFG/separation" | sed 's/ $//')"
check "Umzug: die Notiz, dass eine Kopie da sein kann, ist geschrieben" ja "$([ -e "$CFG/separation-copy" ] && echo ja || echo nein)"

# --- rootbridge theme: the change of epaper.json is made in the guest under the number of claude (its home is its own), not by Termux
printf 'DISTRO=debian\nVOICE=off\nTOOL_OPENCODE=on\nTHEME_FOLLOW=on\nSIDEKEY=off\nHEADSET=off\nHOMEKEY=off\n' > "$CFG/config"
: > "$STUB_LOG"
run theme dark
check "Theme: der Aufruf läuft im Gast unter der Nummer von claude, mit Wort und Datei als Argumente" "1 1 1" \
    "$(grep -c '^su-agent -g 10209 .* sh -c .*base64' "$STUB_LOG") $(grep -c "^su-agent -g 10209 .* dark /root/.claude/themes/epaper.json$" "$STUB_LOG") $(grep -c 'rootbridge-theme-edit\|epaper.json' "$STUB_LOG" | sed 's/^[1-9][0-9]*$/1/')"
: > "$STUB_LOG"
printf 'DISTRO=debian\nVOICE=off\nTOOL_OPENCODE=on\nTHEME_FOLLOW=off\nSIDEKEY=off\nHEADSET=off\nHOMEKEY=off\n' > "$CFG/config"
run theme dark
check "Theme: THEME_FOLLOW=off: kein Aufruf" 0 "$(grep -c '^su-agent' "$STUB_LOG")"
printf 'DISTRO=debian\nVOICE=off\nTOOL_OPENCODE=on\nSIDEKEY=off\nHEADSET=off\nHOMEKEY=off\n' > "$CFG/config"
run theme purple
check "Theme: unbekanntes Wort: Fehler" 1 "$RC"

# --- rootbridge protect check: the check script is the command itself (no file in the exchange folder that the agent could replace)
# and the list of the protected files comes on its standard input
: > "$DEST/.complete"
mkdir -p "$DEST/guest/etc/claude-code"
printf 'x' > "$DEST/guest/etc/claude-code/managed-settings.json"
: > "$STUB_LOG"
STUB_READ_STDIN=1 run protect check
check "Prüfung: Erfolg" 0 "$RC"
check "Prüfung: das Programm läuft im Gast unter der Nummer von claude, als Befehl (sh -c) mit base64" 1 "$(grep -c "^su-agent -g 10209 .* sh -c .*base64" "$STUB_LOG")"
check "Prüfung: und unter der Nummer von codex" 1 "$(grep -c "^su-agent -g 10210 .*base64" "$STUB_LOG")"
check "Prüfung: die Liste kommt auf der Standardeingabe (beide Agenten)" 2 "$(grep -c "^stdin of 102[01][09]: .*/etc/claude-code/managed-settings.json" "$STUB_LOG")"
check "Prüfung: nichts im Austausch-Ordner" "nein nein" "$(exists "$DEST/bridge/claude/protect-check.sh") $(exists "$DEST/bridge/claude/protect.list")"

# --- a backup reads the files of an agent through a pipe while the errors go to the terminal
# on_terminal <1|0>: agent-run with its errors on a terminal, and with 1 its output too; prints the output, then what the terminal showed
on_terminal() {
    env HOME="$T/home" PREFIX="$T/prefix" PATH="$T/stubs:$PATH" RB_SU="$T/stubs/su" BRIDGE_DIR="$T/home/.rootbridge" STUB_MAGISK=1 \
        RB_SEPARATION_DIR="$DEST" RB_AGENT_GROUP=5700 TERM=xterm timeout 60 python3 -I - "$1" bash "$T/bin/rootbridge" agent-run claude /bin/true <<'PY'
import os, pty, select, subprocess, sys
master, slave = pty.openpty()
r = subprocess.run(sys.argv[2:], stdin=subprocess.DEVNULL, stdout=slave if sys.argv[1] == "1" else subprocess.PIPE, stderr=slave)
shown = b""
while b"an error of the agent" not in shown and select.select([master], [], [], 5)[0]:
    shown += os.read(master, 4096)
print("out:", (r.stdout or b"").decode().strip())
print("terminal:", shown.decode().replace("\r", ""))
PY
}
on_terminal 0 > "$T/terminal.txt"
check "Pipe: die Ausgabe des Agenten kommt an, obwohl die Fehler am Terminal stehen" 1 "$(grep -c '^out: no terminal$' "$T/terminal.txt")"
check "Pipe: die Fehler des Agenten stehen im Terminal" 1 "$(grep -c 'an error of the agent' "$T/terminal.txt")"
on_terminal 1 > "$T/terminal.txt"
check "Sitzung: Ausgabe und Fehler bleiben ein Terminal" 1 "$(grep -c 'both on the terminal' "$T/terminal.txt")"

# an agent whose start cannot be prepared (no app, so no number) is not tested, and that is a failure, not a success
STUB_APPS="claude:10209" run protect check
check "Prüfung: Agent ohne App wird gemeldet, der Aufruf scheitert" "1 1" "$RC $(grep -c 'codex: nicht geprüft' "$T/out.txt")"

# --- rootbridge status: the separation, the check of the protected files for each agent, the shared guest as the source, what is to be done
STUB_ANSWER="ok: 12 Dateien" run status
check "Status: nennt die Trennung und ihre Agenten" 1 "$(grep -c '^  Trennung: *an (claude codex)$' "$T/out.txt")"
check "Status: der Gast von proot-distro heißt gemeinsamer Gast (Quelle für update)" "1 1" "$(grep -c '^Gemeinsamer Gast (debian)$' "$T/out.txt") $(grep -c '^  Vorlage für Updates: *vorhanden' "$T/out.txt")"
check "Status: die Prüfung der geschützten Dateien ist dabei, je Agent" "1 1" "$(grep -c '^  Schutz claude: *ok: 12 Dateien$' "$T/out.txt") $(grep -c '^  Schutz codex: *ok: 12 Dateien$' "$T/out.txt")"
STUB_ANSWER=$'FEHLER: umbenennbar: /etc/x\nFEHLER: Rechte änderbar: /etc/x' run status
check "Status: jede Lücke im Schutz ist markiert und steht am Ende noch einmal" "2 2" "$(grep -c '^! Schutz claude: *FEHLER: ' "$T/out.txt") $(grep -c '^! Schutz codex: *FEHLER: ' "$T/out.txt")"
check "Status: ein Agent, der nichts über sein Home sagt, ist markiert" "1 1" "$(grep -c '^! Home von claude: *NICHT geprüft$' "$T/out.txt") $(grep -c '^! Home von codex: *NICHT geprüft$' "$T/out.txt")"
# programs and logins: those of the home of each agent count, not those of the shared guest
row() { grep -c "^$1" "$T/out.txt"; }
H="$DEST/home"; mkdir -p "$H/claude/.local/bin" "$H/claude/.codex" "$H/codex/.local/bin" "$H/codex/.codex" "$DEST/guest/etc/claude-code" "$DEST/guest/usr/local/bin"
rm -rf "$H/claude/.claude/.credentials.json" "$H/claude/.local/share/opencode" "$H/claude/.local/share/claude-reviewer" "$H/claude/.codex/auth.json" "$H/codex/.codex/auth.json"
rm -f "$H/claude/.claude/settings.json" "$H/claude/.claude.json" "$H/codex/.local/bin/codex"
ln -sf /nowhere "$H/claude/.local/bin/claude"; printf 'x' > "$DEST/guest/usr/local/bin/androidsu"; chmod +x "$DEST/guest/usr/local/bin/androidsu"
echo '{"hooks":"codex-precommit-review.py"}' > "$DEST/guest/etc/claude-code/managed-settings.json"; echo 'REVIEWERS=codex,opencode' > "$DEST/guest/etc/termux-rootbridge.conf"
printf 'x' > "$R/.codex/auth.json"; printf 'x' > "$R/.claude/.credentials.json"
STUB_STATE=1 STUB_ANSWER="ok: 12 Dateien" run status
check "Status: was im Home eines Agenten fehlt, ist zu tun, auch wenn es im gemeinsamen Gast liegt" "1 1 1 1 1 1" \
    "$(row '  Claude Code: *ok$') $(row '! Claude-Login: *FEHLT (in Claude: /login)') $(row '! Codex: *FEHLT') $(row '! Codex-Login: *FEHLT (rootbridge codex-login)') $(row '! Prüfer Codex: *Login FEHLT bei Claude') $(row '  Prüfer OpenCode: *kein Login')"
check "Status: der Schutz bleibt daneben lesbar" "1 1" "$(row '  Schutz claude: *ok: 12 Dateien$') $(row '  Schutz codex: *ok: 12 Dateien$')"
for f in "$H/claude/.claude/.credentials.json" "$H/claude/.codex/auth.json" "$H/codex/.codex/auth.json" "$H/codex/.local/bin/codex"; do printf 'geheim' > "$f"; done
chmod +x "$H/codex/.local/bin/codex"; rm "$R/.codex/auth.json" "$R/.claude/.credentials.json"
STUB_STATE=1 STUB_ANSWER="ok: 12 Dateien" run status
check "Status: Logins in den Homes der Agenten zählen, ohne die des gemeinsamen Gastes" "1 1 1 1" \
    "$(row '  Claude-Login: *ok$') $(row '  Codex: *ok$') $(row '  Codex-Login: *ok$') $(row '  Prüfer Codex: *Login ok$')"
LC_ALL=C.UTF-8 STUB_STATE=1 STUB_ANSWER="ok: 12 Dateien" run status
check "Status: die Werte stehen untereinander, auch hinter einem Namen mit Umlaut" "  Claude Code:        ok|  Prüfer Codex:       Login ok" "$(grep '^  Claude Code:\|^  Prüfer Codex:' "$T/out.txt" | paste -sd'|')"
check "Status: der Inhalt eines Logins kommt nicht in die Ausgabe" 0 "$(grep -c geheim "$T/out.txt")"
rm "$H/claude/.claude/.credentials.json"; echo '{"env":{"ANTHROPIC_API_KEY":"geheim"}}' > "$H/claude/.claude/settings.json"
echo 'REVIEWERS=opencode' > "$DEST/guest/etc/termux-rootbridge.conf"; rm "$DEST/guest/usr/local/bin/androidsu"
STUB_STATE=1 STUB_ANSWER="ok: 12 Dateien" run status
check "Status: ein Schlüssel ersetzt das Login von Claude; OpenCode als einziger Prüfer braucht eins; androidsu fehlt" "1 1 0 1 0" \
    "$(row '  Claude-Login: *ok, über einen eigenen Schlüssel$') $(row '! Prüfer OpenCode: *Login FEHLT') $(row '. Prüfer Codex') $(row '! androidsu für claude: *FEHLT') $(grep -c geheim "$T/out.txt")"
run status
check "Status: keine Antwort eines Agenten zählt nicht als geschützt" 1 "$(grep -c '^! Schutz claude: *NICHT geprüft: keine Antwort$' "$T/out.txt")"
STUB_ANSWER="connection timed out" STUB_STATUS=1 run status
check "Status: eine gescheiterte Prüfung zählt, auch wenn ihre Meldung kein Warnwort hat" "1 1 0" \
    "$(grep -c '^! Schutz: *NICHT für alle Agenten bestätigt' "$T/out.txt") $(grep -c '[0-9]\. Schutz: NICHT für alle' "$T/out.txt") $(grep -c '^Alles in Ordnung' "$T/out.txt")"
RB_STATUS_LIMIT=0.01 run status
check "Status: eine Prüfung, die nicht fertig wird, zählt nicht als geschützt" "1 0" "$(grep -c '^! Schutz: *NICHT fertig geprüft' "$T/out.txt") $(grep -c '^Alles in Ordnung' "$T/out.txt")"
STUB_ANSWER="ok: 12 Dateien" run status
check "Status: eine bestandene Prüfung gibt keine Warnung" 0 "$(grep -c '^! Schutz' "$T/out.txt")"
mkdir -p "$T/home/.cache"; : > "$T/home/.cache/rootbridge-app-microphone"
run protect check; kept="$(exists "$T/home/.cache/rootbridge-app-microphone")"; run status; kept+=" $(exists "$T/home/.cache/rootbridge-app-microphone")"
run agent-run claude /usr/local/bin/rootbridge-claude
check "Prüfung und Status lassen, wer das Mikrofon hält; erst ein Start von Claude ändert es" "ja ja nein" "$kept $(exists "$T/home/.cache/rootbridge-app-microphone")"
STUB_APPS="claude:10209" run status
check "Status: ein Agent, der nicht geprüft ist, ist markiert und steht am Ende noch einmal" "0 1" "$RC $(grep -c '^! Schutz codex: *NICHT geprüft' "$T/out.txt")"
check "Status: auch mit Root nennt er die Apps, und eine, die fehlt, ist markiert" 1 "$(grep -c '^! Agenten-Apps: *claude ?, codex FEHLT' "$T/out.txt")"

finish
