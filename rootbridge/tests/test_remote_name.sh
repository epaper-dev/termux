#!/usr/bin/env bash
# Test: Remote Control name (install.sh --remote-name / guest install-guest.sh --remote-name).
#   1. guest installer against a staging root (--root)
#   2. install.sh with a fake HOME/PREFIX; `proot-distro` is replaced by a stub that runs the
#      real guest installer against a staging root, so the whole path
#      Termux config -> install.sh -> guest config -> claude() can be checked,
#      including "guest is fresh, Termux config stays".
# Nothing real is touched: no real HOME, no real proot, no pkill/tmux (--no-migrate).
#   bash tests/test_remote_name.sh
set -u

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
# shellcheck source=lib.sh
. "$ROOT/tests/lib.sh"
GUEST="$ROOT/guest/install-guest.sh"
INSTALL="$ROOT/install.sh"

make_tmp
export ROOTBRIDGE_GUEST_HOME=/home/tester


# ------------------------------------------------------------ 1. guest installer
gconf() { printf '%s' "$1/etc/termux-rootbridge.conf"; }
gline() { grep '^CLAUDE_ARGS=' "$(gconf "$1")" 2>/dev/null || true; }
gcount() { grep -c '^CLAUDE_ARGS=' "$(gconf "$1")" 2>/dev/null || true; }
ginstall() {  # ginstall <stage> [args...]  (quiet)
    local stage="$1"; shift
    bash "$GUEST" --root "$stage" --autonomous no "$@" > "$T/guest.log" 2>&1
}
# pre <stage> <conf line>: stage a guest root that already has a config line
pre() { mkdir -p "$1/etc"; printf '%s\n' "WORKDIR=/srv/mine" "$2" > "$(gconf "$1")"; }

S="$T/g1"
ginstall "$S" --remote-name android
check "Gast neu: Installer läuft"                     0 "$?"
check "Gast neu: CLAUDE_ARGS mit Name und --continue" 'CLAUDE_ARGS="--remote-control android --continue"' "$(gline "$S")"
check "Gast neu: genau eine CLAUDE_ARGS-Zeile"        1 "$(gcount "$S")"
check "Gast neu: remoteControlAtStartup=true"         1 "$(grep -c '"remoteControlAtStartup": *true' "$S"/home/tester/.claude/settings.json 2>/dev/null || true)"

before="$(cksum < "$(gconf "$S")")"
baks() { find "$S/etc" -name 'termux-rootbridge.conf.bak-*' | wc -l | tr -d ' '; }
b0="$(baks)"
ginstall "$S" --remote-name android
check "Gast zweiter Lauf: Konfig unverändert"         "$before" "$(cksum < "$(gconf "$S")")"
check "Gast zweiter Lauf: keine neue Sicherung"       "$b0" "$(baks)"

ginstall "$S" --remote-name pixel
check "Gast Name wechseln"                            'CLAUDE_ARGS="--remote-control pixel --continue"' "$(gline "$S")"
check "Gast Name wechseln: weiter eine Zeile"         1 "$(gcount "$S")"

ginstall "$S"
check "Gast ohne Option: Zeile bleibt"                'CLAUDE_ARGS="--remote-control pixel --continue"' "$(gline "$S")"

S="$T/g2"; pre "$S" 'CLAUDE_ARGS="--remote-control old --verbose"'
ginstall "$S" --remote-name android
check "Andere Argumente bleiben, Name ersetzt"        'CLAUDE_ARGS="--remote-control android --verbose"' "$(gline "$S")"
check "Andere Schlüssel bleiben (WORKDIR)"            "WORKDIR=/srv/mine" "$(grep '^WORKDIR=' "$(gconf "$S")")"
S="$T/g2b"; pre "$S" 'CLAUDE_ARGS="--remote-control old --verbose"'; printf 'MODS=off\nCROSS_SESSION=off\n' >> "$(gconf "$S")"
ginstall "$S" --remote-name android --mods yes --cross-session yes
check "mehrere Änderungen in einem Lauf: alle da"     "--remote-control android --verbose on on" \
      "$(sed -n 's/^CLAUDE_ARGS="\(.*\)"$/\1/p; s/^MODS=//p; s/^CROSS_SESSION=//p' "$(gconf "$S")" | paste -sd' ')"
check "mehrere Änderungen in einem Lauf: die Sicherung hat alle alten Werte" "1 --remote-control old --verbose off off" \
      "$(baks) $(sed -n 's/^CLAUDE_ARGS="\(.*\)"$/\1/p; s/^MODS=//p; s/^CROSS_SESSION=//p' "$(gconf "$S")".bak-* | paste -sd' ')"

S="$T/g3"; pre "$S" 'CLAUDE_ARGS=--continue'
ginstall "$S" --remote-name android
check "Zeile ohne Name und ohne Anführungszeichen"    'CLAUDE_ARGS="--remote-control android --continue"' "$(gline "$S")"

S="$T/g4"; pre "$S" 'CLAUDE_ARGS="--remote-control --continue"'
ginstall "$S" --remote-name android
check "--remote-control ohne Namen wird ersetzt"      'CLAUDE_ARGS="--remote-control android --continue"' "$(gline "$S")"

S="$T/g5"; pre "$S" 'CLAUDE_ARGS="--remote-control=old --continue"'
ginstall "$S" --remote-name android
check "--remote-control=name wird ersetzt"            'CLAUDE_ARGS="--remote-control android --continue"' "$(gline "$S")"

S="$T/g5a"; pre "$S" 'CLAUDE_ARGS="--remote-control old --name foo --continue"'
ginstall "$S" --remote-name android
check "eigenes --name bleibt erhalten"                'CLAUDE_ARGS="--remote-control android --name foo --continue"' "$(gline "$S")"

S="$T/g5b"; pre "$S" 'CLAUDE_ARGS="--continue --model opus"'
ginstall "$S" --remote-name android
check "Neue Zeile enthält kein --name"                0 "$(gline "$S" | grep -c -- '--name')"

S="$T/g6"; pre "$S" 'CLAUDE_ARGS="--continue --model opus"'
ginstall "$S"
check "Ohne --remote-name bleibt die Zeile"           'CLAUDE_ARGS="--continue --model opus"' "$(gline "$S")"

for bad in "" "-x" "--evil" "a b" 'x;y' 'a$(id)' "$(printf 'a%.0s' $(seq 1 65))"; do
    S="$T/bad"; rm -rf "$S"
    bash "$GUEST" --root "$S" --autonomous no --remote-name "$bad" > /dev/null 2>&1
    code=$?
    check "ungültiger Name '${bad:0:12}': Abbruch mit 2"  2 "$code"
    check "ungültiger Name '${bad:0:12}': nichts installiert" nein "$([ -e "$S" ] && echo ja || echo nein)"
done
bash "$GUEST" --root "$T/bad" --remote-name > /dev/null 2>&1
check "--remote-name ohne Wert: Abbruch mit 2"        2 "$?"

# wrapper picks the name up (stubbed `command`/`claude`, the real Claude Code can not start)
S="$T/g1"; BLOCK="$(sed -n '/# >>> termux-rootbridge >>>/,/# <<< termux-rootbridge <<</p' "$S$ROOTBRIDGE_GUEST_HOME/.bashrc" 2>/dev/null)"; export BLOCK
if [ -z "$BLOCK" ]; then echo "ABBRUCH: kein claude()-Block im Staging-.bashrc" >&2; exit 1; fi
ginstall "$S" --remote-name android
got="$(ROOTBRIDGE_CONF="$(gconf "$S")" bash -c 'command() { printf "%s" "$*"; }; claude() { printf "BLOCK-FEHLT"; }; eval "$BLOCK"; claude' _)"
check "claude() nutzt den installierten Namen"        "claude --allow-dangerously-skip-permissions --remote-control android" "$got"

# --------------------------------------------------- 2. install.sh (fake Termux)
H="$T/home"; P="$T/prefix"; GROOT="$T/groot"; GUEST_ROOT="$T/guestroot"
CFG="$H/.config/termux-rootbridge/config"
mkdir -p "$H" "$P/bin" "$GROOT/var/tmp" "$T/stubs" "$P/var/lib/proot-distro/containers/ubuntu"
ln -s "$GROOT" "$P/var/lib/proot-distro/containers/ubuntu/rootfs"
cp "$ROOT/tests/stubs/proot-distro-guest-installer" "$T/stubs/proot-distro"
# install.sh reloads the Termux settings after writing colors.properties: never the real one
printf '#!/bin/bash\nexit 0\n' > "$T/stubs/termux-reload-settings"
# PulseAudio: the installer may end or start it (rootbridge voice stop|start); never the real one of the device
printf '#!/bin/bash\n[ "$1" = --check ] && exit 1\nexit 0\n' > "$T/stubs/pulseaudio"
printf '#!/bin/bash\nexit 1\n' > "$T/stubs/pactl"
printf '#!/bin/bash\ncase "$*" in *pulseaudio*) exit 1 ;; esac\nexec %s "$@"\n' "$(command -v pgrep || echo false)" > "$T/stubs/pgrep"
chmod +x "$T/stubs/proot-distro" "$T/stubs/termux-reload-settings" "$T/stubs/pulseaudio" "$T/stubs/pactl" "$T/stubs/pgrep"
export STUB_LOG="$T/proot.log" STUB_GROOT="$GROOT" STUB_GUEST_ROOT="$GUEST_ROOT"
: > "$STUB_LOG"
[ -x "$T/stubs/proot-distro" ] && [ -d "$P/bin" ] || { echo "ABBRUCH: Testumgebung unvollständig" >&2; exit 1; }

rinstall() {  # rinstall [args...]  (fake HOME/PREFIX, stub proot-distro, no migration, no deps check)
    HOME="$H" PREFIX="$P" PATH="$T/stubs:$PATH" ROOTBRIDGE_ALLOW_GUEST=1 BRIDGE_DIR="$H/.rootbridge" \
        bash "$INSTALL" --no-boot --no-migrate --no-deps-check --no-extra-keys --no-setup --autonomous no "$@" > "$T/install.log" 2>&1
}
tcount() { grep -c '^REMOTE_NAME=' "$CFG" 2>/dev/null || true; }
gline2() { grep '^CLAUDE_ARGS=' "$GUEST_ROOT/etc/termux-rootbridge.conf" 2>/dev/null || true; }

rinstall --remote-name android
check "install.sh --remote-name: läuft durch"         0 "$?"
check "Name steht in der Termux-Konfig"               "REMOTE_NAME=android" "$(grep '^REMOTE_NAME=' "$CFG")"
check "Termux-Konfig: genau eine Zeile"               1 "$(tcount)"
check "Gast-Installer bekam --remote-name"            1 "$(grep -c -- '--remote-name android' "$STUB_LOG")"
check "Gast-Konfig: CLAUDE_ARGS gesetzt"              'CLAUDE_ARGS="--remote-control android --continue"' "$(gline2)"

cfg_before="$(cksum < "$CFG")"
rinstall
check "Zweiter Lauf ohne Option: läuft durch"         0 "$?"
check "Zweiter Lauf: Termux-Konfig unverändert"       "$cfg_before" "$(cksum < "$CFG")"
check "Zweiter Lauf: Name aus der Konfig übernommen"  2 "$(grep -c -- '--remote-name android' "$STUB_LOG")"

# the point of it all: guest is gone/fresh, Termux config stays -> name is back
rm -rf "$GUEST_ROOT"
rinstall
check "Frischer Gast: Name kommt aus der Termux-Konfig zurück" 'CLAUDE_ARGS="--remote-control android --continue"' "$(gline2)"

rinstall --remote-name pixel
check "Name ändern: Termux-Konfig"                    "REMOTE_NAME=pixel" "$(grep '^REMOTE_NAME=' "$CFG")"
check "Name ändern: weiter eine Zeile"                1 "$(tcount)"
check "Name ändern: Gast-Konfig"                      'CLAUDE_ARGS="--remote-control pixel --continue"' "$(gline2)"

# hand-edited config: invalid value is ignored, nothing passed on
sed -i 's|^REMOTE_NAME=.*|REMOTE_NAME="bad name"|' "$CFG"
: > "$STUB_LOG"
rinstall
check "Ungültiger Wert in der Konfig wird ignoriert"  0 "$(grep -c -- 'bad' "$STUB_LOG")"
check "Ungültiger Wert: Standard android stattdessen" 1 "$(grep -c -- '--remote-name android' "$STUB_LOG")"

# no config, no option: the default name "android" is passed on, but not stored as REMOTE_NAME
H2="$T/home2"; mkdir -p "$H2"
: > "$STUB_LOG"; rm -rf "$GUEST_ROOT"
HOME="$H2" PREFIX="$P" PATH="$T/stubs:$PATH" ROOTBRIDGE_ALLOW_GUEST=1 BRIDGE_DIR="$H2/.rootbridge" \
    bash "$INSTALL" --no-boot --no-migrate --no-deps-check --no-extra-keys --no-setup --autonomous no > "$T/install.log" 2>&1
check "Ohne Name: Installer läuft"                    0 "$?"
check "Ohne Name: Standard android an den Gast"       1 "$(grep -c -- '--remote-name android' "$STUB_LOG")"
check "Ohne Name: keine REMOTE_NAME-Zeile"            0 "$(grep -c '^REMOTE_NAME=' "$H2/.config/termux-rootbridge/config")"
check "Ohne Name: CLAUDE_ARGS mit android im Gast"    'CLAUDE_ARGS="--remote-control android --continue"' "$(grep '^CLAUDE_ARGS=' "$GUEST_ROOT/etc/termux-rootbridge.conf")"

# invalid option value: abort before anything is written
H3="$T/home3"; mkdir -p "$H3"
HOME="$H3" PREFIX="$P" PATH="$T/stubs:$PATH" ROOTBRIDGE_ALLOW_GUEST=1 bash "$INSTALL" --no-deps-check --remote-name '--evil' > /dev/null 2>&1
check "install.sh: ungültiger Name bricht mit 2 ab"   2 "$?"
check "install.sh: dabei nichts geschrieben"          nein "$([ -e "$H3/.config" ] && echo ja || echo nein)"

# --no-guest: name is stored, guest installer not called
H4="$T/home4"; mkdir -p "$H4"; : > "$STUB_LOG"
HOME="$H4" PREFIX="$P" PATH="$T/stubs:$PATH" ROOTBRIDGE_ALLOW_GUEST=1 BRIDGE_DIR="$H4/.rootbridge" \
    bash "$INSTALL" --no-boot --no-migrate --no-deps-check --no-extra-keys --no-guest --remote-name android > /dev/null 2>&1
check "--no-guest: Name gespeichert"                  "REMOTE_NAME=android" "$(grep '^REMOTE_NAME=' "$H4/.config/termux-rootbridge/config")"
check "--no-guest: Gast-Installer nicht aufgerufen"   0 "$(wc -l < "$STUB_LOG" | tr -d ' ')"

# Actual pseudo-terminal: exercise read/validation and the full Termux -> guest name transfer.
rinstall_tty() {
    local answers="$1"; shift
    python3 -I - "$INSTALL" "$H" "$P" "$T/stubs:$PATH" "$T/prompt.log" "$answers" "$@" <<'PYTEST'
import errno, os, pty, select, signal, sys, time
installer, home, prefix, path, log, answers, *options = sys.argv[1:]
pid, master = pty.fork()
if pid == 0:
    env = os.environ.copy()
    env.update(HOME=home, PREFIX=prefix, PATH=path, ROOTBRIDGE_ALLOW_GUEST="1", BRIDGE_DIR=home+"/.rootbridge")
    os.execvpe("bash", ["bash", installer, "--no-boot", "--no-migrate", "--no-deps-check", "--no-extra-keys", "--no-setup", "--autonomous", "no",
               "--no-sidekey", "--no-home-key", "--no-headset", "--no-separation", *(options or ["--claude", "--codex", "--no-opencode", "--no-mods", "--no-cross-session", "--phantom-killer-on", "--language", "de", "--speak", "--voice"])],
              env)   # the key questions: test_voice.sh; the other questions: below, with options of their own
if answers:
    os.write(master, answers.encode())
output = bytearray()
deadline = time.monotonic()+60
while True:
    if time.monotonic() > deadline:
        os.kill(pid, signal.SIGKILL)
        os.waitpid(pid, 0)
        raise SystemExit("Installer did not finish in pseudo-terminal")
    if select.select([master], [], [], 0.2)[0]:
        try:
            data = os.read(master, 65536)
        except OSError as e:
            if e.errno == errno.EIO: break
            raise
        if not data: break
        output.extend(data)
_, status = os.waitpid(pid, 0)
os.close(master)
with open(log, "wb") as stream:
    stream.write(output.replace(b"\r\n", b"\n"))
sys.exit(os.waitstatus_to_exitcode(status))
PYTEST
}
H="$T/prompt-home"; mkdir -p "$H"
CFG="$H/.config/termux-rootbridge/config"
rinstall_tty $'bad name\nboox-max-lumi\n'
check "Namensabfrage: Installer erfolgreich" 0 "$?"
check "Namensabfrage: ungültiger Name wird abgewiesen" 1 "$(grep -c 'Ungültiger Gerätename' "$T/prompt.log")"
check "Namensabfrage: gültiger Name gespeichert" 'REMOTE_NAME=boox-max-lumi' "$(grep '^REMOTE_NAME=' "$CFG")"
check "Namensabfrage: Name erreicht den Gast" 'CLAUDE_ARGS="--remote-control boox-max-lumi --continue"' "$(gline2)"
before="$(cksum < "$CFG")"
rinstall_tty ''
check "Gespeicherter Name: keine zweite Abfrage" 0 "$(grep -c 'Gerätename \[' "$T/prompt.log")"
check "Gespeicherter Name: wird genannt" 1 "$(grep -c 'Remote-Control-Name: boox-max-lumi (aus der Konfig' "$T/prompt.log")"
check "Gespeicherter Name: Konfiguration unverändert" "$before" "$(cksum < "$CFG")"
rinstall_tty '' --claude --codex --no-opencode --no-mods --no-cross-session --phantom-killer-on --no-separation --remote-name boox-lumi
check "Expliziter Name: keine Abfrage am Terminal" 0 "$(grep -c 'Gerätename \[' "$T/prompt.log")"
check "Expliziter Name: neuer Name gespeichert" 'REMOTE_NAME=boox-lumi' "$(grep '^REMOTE_NAME=' "$CFG")"
rinstall_tty '' --no-claude --codex --no-opencode --phantom-killer-on --no-separation
check "Codex allein: keine Claude-Namensabfrage" 0 "$(grep -c 'Gerätename \[' "$T/prompt.log")"

# the question block: all questions before anything is installed, each answer stored, asked only once
H="$T/questions-home"; mkdir -p "$H"
CFG="$H/.config/termux-rootbridge/config"
rinstall_tty $'\nn\n\nj\nj\nn\ne\n\nn\nlumi\n\n' --no-sidekey   # Claude Enter, Codex n, OpenCode Enter (nein), Plugins j, Nachrichten j, Phantom n, Englisch, Vorlesen Enter, Spracheingabe n, Name, Trennung Enter (nein)
check "Fragen: Installer erfolgreich" 0 "$?"
check "Fragen: Claude Code, Codex, OpenCode, Phantom Killer gespeichert" "on off off on" \
    "$(for k in TOOL_CLAUDE TOOL_CODEX TOOL_OPENCODE PHANTOM_KILLER; do sed -n "s/^$k=//p" "$CFG"; done | tr '\n' ' ' | sed 's/ $//')"
check "Fragen: Gerätename gespeichert" 'REMOTE_NAME=lumi' "$(grep '^REMOTE_NAME=' "$CFG")"
check "Fragen: Vorlesen an, Spracheingabe aus" "on off" "$(for k in SPEAK VOICE; do sed -n "s/^$k=//p" "$CFG"; done | tr '\n' ' ' | sed 's/ $//')"
check "Fragen: Vorlesen ohne Spracheingabe an den Gast" 1 "$(grep -c -- '--voice no --speak yes' "$STUB_LOG")"
check "Fragen: Englisch gespeichert, an den Gast, als Wahl dieses Laufs" "LANGUAGE=en 1" \
      "$(grep '^LANGUAGE=' "$CFG") $(grep 'install-guest.sh' "$STUB_LOG" | grep -- '--language en' | grep -c -- '--set-language')"
q_line="$(grep -n 'Codex installieren' "$T/prompt.log" | head -1 | cut -d: -f1)"
p_line="$(grep -n '== 1/5 Programme' "$T/prompt.log" | head -1 | cut -d: -f1)"
check "Fragen: kommen vor der Installation" ja "$([ -n "$q_line" ] && [ -n "$p_line" ] && [ "$q_line" -lt "$p_line" ] && echo ja || echo nein)"
check "Fragen: Codex abgewählt, nicht an den Gast" 1 "$(grep -c -- '--codex no' "$STUB_LOG")"
check "Fragen: Plugins gespeichert und an den Gast" "MODS=on 1" \
      "$(grep '^MODS=' "$CFG") $(grep 'install-guest.sh' "$STUB_LOG" | grep -c -- '--mods yes')"
check "Fragen: Nachrichten anderer Sitzungen gespeichert und an den Gast" "CROSS_SESSION=on 1" \
      "$(grep '^CROSS_SESSION=' "$CFG") $(grep 'install-guest.sh' "$STUB_LOG" | grep -c -- '--cross-session yes')"
rinstall_tty '' --no-sidekey
check "Fragen: zweiter Lauf fragt nichts" 0 "$(grep -c 'installieren?\|Phantom Process Killer von Android abschalten\|Gerätename \[\|Vorlesen: Claudes Antworten vorlesen lassen\|Spracheingabe: Claude\|Deutsch oder Englisch\|ohne Rückfrage annehmen' "$T/prompt.log")"
check "Fragen: zweiter Lauf, Sprache aus der Konfig, ohne neue Wahl" "1 0" \
      "$(grep 'install-guest.sh' "$STUB_LOG" | tail -n 1 | grep -c -- '--language en') $(grep 'install-guest.sh' "$STUB_LOG" | tail -n 1 | grep -c -- '--set-language')"
check "Fragen: zweiter Lauf behält Codex abgewählt" 'TOOL_CODEX=off' "$(grep '^TOOL_CODEX=' "$CFG")"

# a backup on a fresh installation (no guest yet): asked with the other questions, restored at the end by rootbridge restore
# (nothing from the backup folder runs; this fake one is incomplete, so restore says so and the installer goes on)
mkdir -p "$T/backup"; : > "$T/backup/a.tgz"; : > "$T/backup/work-claude.enc"
printf '#!/bin/sh\necho planted >> "%s/planted.log"\n' "$T" > "$T/backup/restore"
H="$T/restore-home"; mkdir -p "$H"
export RB_BACKUP_DIR="$T/backup"
rinstall_tty $'\n' --claude --codex --no-opencode --no-mods --no-cross-session --phantom-killer-on --language de --speak --voice --remote-name x --no-sidekey --no-separation
check "Sicherung: Frage am Anfang, Enter stellt am Ende mit rootbridge restore wieder her" "1 1" \
      "$(grep -c 'Sicherung gefunden' "$T/prompt.log") $(grep -c '== Sicherung wiederherstellen' "$T/prompt.log")"
check "Sicherung: Arbeitsordner darin, der Weg steht am Ende" 1 "$(grep -c 'rootbridge restore .* --chats --work' "$T/prompt.log")"
check "Sicherung: nichts aus dem Ordner ausgeführt"     nein "$([ -e "$T/planted.log" ] && echo ja || echo nein)"
q_line="$(grep -n 'Sicherung gefunden' "$T/prompt.log" | head -1 | cut -d: -f1)"
r_line="$(grep -n '== Sicherung wiederherstellen' "$T/prompt.log" | head -1 | cut -d: -f1)"
g_line="$(grep -n '== 5/5 Gast' "$T/prompt.log" | head -1 | cut -d: -f1)"
check "Sicherung: gefragt vor, wiederhergestellt nach dem Gast" ja \
      "$([ -n "$q_line" ] && [ -n "$r_line" ] && [ "$q_line" -lt "$g_line" ] && [ "$g_line" -lt "$r_line" ] && echo ja || echo nein)"
rinstall_tty $'n\n' --claude --codex --no-opencode --no-mods --no-cross-session --phantom-killer-on --language de --speak --voice --remote-name x --no-sidekey --no-separation
check "Sicherung: n stellt nichts wieder her"            "0 0" "$(grep -c '== Sicherung wiederherstellen' "$T/prompt.log") $(grep -c -- '--chats --work' "$T/prompt.log")"
unset RB_BACKUP_DIR

echo
finish
