#!/usr/bin/env bash
# Test: `rootbridge update` installs the newest Rootbridge from main (curl is a stub, its release a folder here), brings the programs, hooks and settings from the shared guest into the copy of the guest of the separation
# (guest-sync.list), with the immutable flag taken off for it and set again, and runs apt in the copy as root. Nothing real is
# touched: `su` runs the script of root as a plain shell script, proot is a program that writes down what it was asked to run,
# chown/chattr/lsattr/stat are stubs (a test is not root).
#   bash tests/test_update.sh
set -u

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
# shellcheck source=lib.sh
. "$ROOT/tests/lib.sh"

make_tmp
P="$T/prefix"; DEST="$T/separation"; G="$DEST/guest"
OLD="$P/var/lib/proot-distro/containers/debian/rootfs"
CFG="$T/home/.config/termux-rootbridge"
mkdir -p "$T/bin" "$T/lib/termux-rootbridge" "$T/stubs" "$CFG" "$T/imm" "$T/proc/100" "$T/outside" "$DEST/bin" \
    "$G/etc/claude-code" "$G/usr/local/lib/termux-rootbridge" "$G/usr/local/bin" "$G/var/lib/termux-rootbridge" \
    "$OLD/etc/claude-code" "$OLD/usr/local/lib/termux-rootbridge" "$OLD/usr/local/bin" "$OLD/etc/codex"
printf 'DISTRO=debian\n' > "$CFG/config"; printf 'claude\ncodex\n' > "$CFG/separation"
sed "1s|^#!.*|#!$(command -v bash)|" "$ROOT/termux/bin/rootbridge" > "$T/bin/rootbridge"
cp "$ROOT/termux/lib/rootbridge-lib.sh" "$ROOT/termux/lib/rootbridge-protect.sh" "$ROOT/termux/lib/rootbridge-guest-update.sh" "$ROOT/termux/lib/rootbridge-separation-end.sh" \
    "$ROOT/termux/lib/guest-sync.list" "$T/lib/termux-rootbridge/"
: > "$DEST/.complete"
# the copy as it was made, and the shared guest as install.sh left it: new programs, a changed config, a removed hook
printf 'old-hook' > "$G/usr/local/lib/termux-rootbridge/rootbridge-hook.py"
printf 'gone' > "$G/usr/local/lib/termux-rootbridge/obsolete.py"
printf 'old-apt' > "$G/usr/local/bin/rootbridge-apt"; chmod 755 "$G/usr/local/bin/rootbridge-apt"
printf 'old-open' > "$G/usr/local/bin/rootbridge-open"; chmod 755 "$G/usr/local/bin/rootbridge-open"
printf 'mine' > "$G/usr/local/bin/other-program"
printf 'REVIEWERS=codex\n' > "$G/etc/termux-rootbridge.conf"
printf '{"old":1}' > "$G/etc/claude-code/managed-settings.json"
printf 'new-hook' > "$OLD/usr/local/lib/termux-rootbridge/rootbridge-hook.py"
printf 'new-lib' > "$OLD/usr/local/lib/termux-rootbridge/speak.py"; chmod 644 "$OLD/usr/local/lib/termux-rootbridge/speak.py"; printf 'older-lib' > "$G/usr/local/lib/termux-rootbridge/speak.py"; chmod 600 "$G/usr/local/lib/termux-rootbridge/speak.py"
printf '#!/bin/sh\nnew-apt\n' > "$OLD/usr/local/bin/rootbridge-apt"; chmod 755 "$OLD/usr/local/bin/rootbridge-apt"
printf 'new-speak-play' > "$OLD/usr/local/bin/rootbridge-speak-play"; chmod 755 "$OLD/usr/local/bin/rootbridge-speak-play"
ln -s "$T/outside/secret" "$OLD/usr/local/bin/rootbridge-open"          # a link in the shared guest: never followed
printf 'phone' > "$T/outside/secret"
printf 'REVIEWERS=codex,opencode\n' > "$OLD/etc/termux-rootbridge.conf"; chmod 600 "$OLD/etc/termux-rootbridge.conf"
printf '{"new":1}' > "$OLD/etc/claude-code/managed-settings.json"; chmod 664 "$OLD/etc/claude-code/managed-settings.json"
printf 'req' > "$OLD/etc/codex/requirements.toml"
SKILL=/etc/claude-code/.claude/skills/speak/SKILL.md
mkdir -p "$OLD${SKILL%/*}"; printf 'speak' > "$OLD$SKILL"
printf 'not-listed' > "$OLD/usr/local/bin/other-program"
cat > "$T/stubs/su" <<'STUB'
#!/bin/bash
[ "$1" = -c ] && shift
# STUB_HANG: the call that makes the file $T_HANG_AT (its name: the action in the script text) waits, to be ended by a signal
if [ -n "${T_HANG_ON:-}" ] && grep -q -- "$T_HANG_ON" <<< "$1" && [ -z "$(cat "$T_HANGING" 2>/dev/null)" ]; then
    echo "$$" > "$T_HANGING"; exec sleep 30
fi
exec sh -c "$1"
STUB
cat > "$T/stubs/chown" <<'STUB'
#!/bin/bash
echo "chown $*" >> "$STUB_LOG"
STUB
cat > "$T/stubs/chattr" <<'STUB'
#!/bin/bash
echo "chattr $*" >> "$STUB_LOG"
m="$T_IMM/$(echo "$2" | tr / _)"
case "$1" in +i) : > "$m" ;; -i) rm -f "$m" ;; esac
STUB
cat > "$T/stubs/lsattr" <<'STUB'
#!/bin/bash
if [ -e "$T_IMM/$(echo "$2" | tr / _)" ]; then echo "----i---------e------- $2"; else echo "--------------e------- $2"; fi
STUB
cat > "$T/stubs/stat" <<STUB
#!/bin/bash
if [ "\$1" = -c ] && [ "\$2 \$3" = "%u $DEST" ]; then echo 0; exit 0; fi
exec "$(command -v stat)" "\$@"
STUB
# proot: writes down what it was asked to run (here: rootbridge-apt of the copy)
cat > "$DEST/bin/proot" <<'STUB'
#!/bin/bash
echo "proot $*" >> "$STUB_LOG"
[ ! -e "$T_APT_FAILS" ] || exit 1
STUB
# curl: main and its release are the folder release; tmux: a session runs when the file session is in it
cat > "$T/stubs/curl" <<'STUB'
#!/bin/bash
case "$*" in
    */main/rootbridge/VERSION) cat "$T_RELEASE/VERSION" ;;
    *"/releases/download/rootbridge-$(cat "$T_RELEASE/VERSION")/rootbridge.tar.gz "*) cp "$T_RELEASE"/rootbridge.tar.gz* "$HOME/.cache/rootbridge-update/" ;;
    *) exit 22 ;;
esac 2>/dev/null
STUB
printf '#!/bin/bash\necho "tmux $*" >> "$STUB_LOG"; [ -e "$T_RELEASE/session" ]\n' > "$T/stubs/tmux"
mkdir -p "$T/release"; cp "$ROOT/VERSION" "$T/release/"; cp "$ROOT/VERSION" "$T/lib/termux-rootbridge/"
chmod +x "$T/bin/rootbridge" "$T/stubs/"* "$DEST/bin/proot"
export T_RELEASE="$T/release" STUB_LOG="$T/stub.log" T_IMM="$T/imm" T_APT_FAILS="$T/apt-fails" T_HANGING="$T/hanging"
: > "$STUB_LOG"

# the check for running sessions wants to be root
printf '#!/bin/bash\n[ "$*" = -u ] && { echo 0; exit 0; }\nexec "%s" "$@"\n' "$(command -v id)" > "$T/stubs/id"; chmod +x "$T/stubs/id"
# run <args...>: rootbridge update <args>; RC and $T/out.txt
run() { rb update "$@"; }
rb() {
    env HOME="$T/home" PREFIX="$P" PATH="$T/stubs:$PATH" RB_SU="$T/stubs/su" RB_PROC_DIR="$T/proc" RB_SEPARATION_DIR="$DEST" \
        timeout 120 bash "$T/bin/rootbridge" "$@" > "$T/out.txt" 2>&1 <<< "${ANSWER:-j}"
    RC=$?
}
imm() { if [ -e "$T_IMM/$(echo "$G$1" | tr / _)" ]; then echo 1; else echo 0; fi; }
printf 'stamp' > "$G/var/lib/termux-rootbridge/apt-last-success"
mkdir -p "$DEST/state/claude"; touch "$DEST/state/claude/plugin-update-last-success" "$DEST/state/claude/claude-update-last-success"

# --- a session is running: nothing happens
printf 'proot\n' > "$T/proc/100/comm"
run guest
check "Sitzung läuft: Fehler mit Hinweis" "1 1" "$RC $(grep -c 'rootbridge stop' "$T/out.txt")"
check "Sitzung läuft: nichts kopiert" "old-hook" "$(cat "$G/usr/local/lib/termux-rootbridge/rootbridge-hook.py")"
rm -f "$T/proc/100/comm"

# --- the protection was on (the flag stubs are files): the update takes it off for the copy and sets it again
env HOME="$T/home" PREFIX="$P" PATH="$T/stubs:$PATH" RB_SU="$T/stubs/su" RB_SEPARATION_DIR="$DEST" bash "$T/bin/rootbridge" protect on > /dev/null 2>&1
check "vorher: die Hook-Datei ist unveränderbar" 1 "$(imm /usr/local/lib/termux-rootbridge/rootbridge-hook.py)"
: > "$STUB_LOG"
run guest
check "guest: Erfolg" 0 "$RC"
check "guest: der nächste Start sieht nur nach den Plugins sofort" claude-update-last-success "$(ls "$DEST/state/claude")"
check "guest: die Hook-Datei ist neu" "new-hook" "$(cat "$G/usr/local/lib/termux-rootbridge/rootbridge-hook.py")"
check "guest: eine neue Datei im Ordner kommt dazu" "new-lib" "$(cat "$G/usr/local/lib/termux-rootbridge/speak.py")"
check "guest: was der gemeinsame Gast nicht mehr hat, geht aus dem Ordner" "nein" "$([ -e "$G/usr/local/lib/termux-rootbridge/obsolete.py" ] && echo ja || echo nein)"
check "guest: das Programm ist neu und ausführbar (755), Besitzer Root" "#!/bin/sh 755 1" \
    "$(head -n 1 "$G/usr/local/bin/rootbridge-apt") $(stat -c %a "$G/usr/local/bin/rootbridge-apt") $(grep -c "^chown 0:0 $G/usr/local/bin/rootbridge-apt\.[A-Za-z0-9]*$" "$STUB_LOG")"
check "guest: ein Programm, das es im Gast noch nicht gab, kommt dazu" "new-speak-play" "$(cat "$G/usr/local/bin/rootbridge-speak-play")"
check "guest: die Einstellungen und die Konfiguration sind neu" "{\"new\":1} REVIEWERS=codex,opencode" "$(cat "$G/etc/claude-code/managed-settings.json") $(cat "$G/etc/termux-rootbridge.conf")"
check "guest: der Befehl /speak kommt mit, samt Ordnern, und ist geschützt" "speak 755 1 1" \
    "$(cat "$G$SKILL") $(stat -c %a "$G/etc/claude-code/.claude") $(imm "$SKILL") $(imm /etc/claude-code/.claude/skills)"
check "guest: die Datei von Codex kommt mit" "req" "$(cat "$G/etc/codex/requirements.toml")"
check "guest: Rechte: privat bleibt privat (600), Schreibrecht für andere fällt weg (664 -> 644), ein engerer Gast-Bestand bleibt (600 gegen 644)" "600 644 600" \
    "$(stat -c %a "$G/etc/termux-rootbridge.conf") $(stat -c %a "$G/etc/claude-code/managed-settings.json") $(stat -c %a "$G/usr/local/lib/termux-rootbridge/speak.py")"
check "guest: ein Link im gemeinsamen Gast wird nicht gefolgt, die alte Datei bleibt" "old-open" "$(cat "$G/usr/local/bin/rootbridge-open")"
check "guest: was nicht in der Liste steht, bleibt wie es war" "mine" "$(cat "$G/usr/local/bin/other-program")"
check "guest: der Schutz ist danach wieder da" "1 1 1" "$(imm /usr/local/lib/termux-rootbridge/rootbridge-hook.py) $(imm /etc/claude-code/managed-settings.json) $(imm /usr/local/bin/rootbridge-speak-play)"
check "guest: apt lief nicht (nur guest verlangt)" 0 "$(grep -c '^proot ' "$STUB_LOG")"
check "guest: die Sperre für neue Sitzungen ist wieder weg" "nein" "$([ -e "$T/home/.cache/rootbridge-separation-running" ] && echo ja || echo nein)"

# --- the command is ended (Ctrl+C, kill) while the flag is off: the protection comes back first, then the lock goes
rm -f "$T_HANGING"
env HOME="$T/home" PREFIX="$P" PATH="$T/stubs:$PATH" RB_SU="$T/stubs/su" RB_PROC_DIR="$T/proc" RB_SEPARATION_DIR="$DEST" \
    T_HANG_ON="Dateien kopiert" bash "$T/bin/rootbridge" update guest > "$T/out.txt" 2>&1 < /dev/null &
rpid=$!
for _ in $(seq 1 100); do [ -s "$T_HANGING" ] && break; sleep 0.1; done
check "Abbruch: das Kopieren hing, der Schutz war ab" "1 0" "$([ -s "$T_HANGING" ] && echo 1 || echo 0) $(imm /usr/local/lib/termux-rootbridge/rootbridge-hook.py)"
kill -TERM "$rpid"; kill "$(cat "$T_HANGING")" 2>/dev/null
wait "$rpid"; rc=$?
check "Abbruch: beendet mit 143, Schutz wieder da, Sperre weg" "143 1 1 nein" \
    "$rc $(imm /usr/local/lib/termux-rootbridge/rootbridge-hook.py) $(imm /etc/claude-code) $([ -e "$T/home/.cache/rootbridge-separation-running" ] && echo ja || echo nein)"

# --- apt
: > "$STUB_LOG"
run apt
check "apt: Erfolg" 0 "$RC"
check "apt: rootbridge-apt läuft im Gast der Trennung unter proot" 1 "$(grep -c "^proot .* -r $G .*/usr/local/bin/rootbridge-apt" "$STUB_LOG")"
check "apt: der Zeitpunkt des letzten Laufs ist weg (die Anfrage gilt jetzt)" "nein" "$([ -e "$G/var/lib/termux-rootbridge/apt-last-success" ] && echo ja || echo nein)"
check "apt: nur wenige Geräte und /proc, kein /sys, kein ganzes /dev" "1 0 0" \
    "$(grep -c -e ' -b /dev/null ' -e ' -b /dev/urandom ' "$STUB_LOG" | sed 's/^[1-9][0-9]*$/1/') $(grep -c ' -b /sys' "$STUB_LOG") $(grep -c ' -b /dev ' "$STUB_LOG")"
check "apt: nichts aus dem gemeinsamen Gast kopiert, der Schutz bleibt" "0 1" "$(grep -c '^chattr' "$STUB_LOG") $(imm /usr/local/bin/rootbridge-speak-play)"
: > "$T/apt-fails"
run apt
check "apt scheitert: der Befehl scheitert" 1 "$RC"
rm -f "$T/apt-fails"

# --- apt asks first; no is nothing
: > "$STUB_LOG"
ANSWER=n run apt
check "apt: Antwort nein: nichts geändert, Erfolg" "0 0 1" "$RC $(grep -c '^proot ' "$STUB_LOG") $(grep -c 'Nichts geändert' "$T/out.txt")"
printf 'before' > "$G/usr/local/lib/termux-rootbridge/rootbridge-hook.py"
ANSWER=n run all
check "all: Antwort nein: auch die Programme bleiben (es wird vorher gefragt)" "0 0 before" "$RC $(grep -c '^proot ' "$STUB_LOG") $(cat "$G/usr/local/lib/termux-rootbridge/rootbridge-hook.py")"

# --- all: both, the programs first
: > "$STUB_LOG"
printf 'older' > "$G/usr/local/lib/termux-rootbridge/speak.py"
run
check "ohne Wort: beides, Erfolg" "0 new-lib 1" "$RC $(cat "$G/usr/local/lib/termux-rootbridge/speak.py") $(grep -c '^proot ' "$STUB_LOG")"

# --- Rootbridge itself. release <number> [exit code of its installer]: what main has; the new rootbridge only says how it was called
release() {
    mkdir -p "$T/made/rootbridge"; echo "$1" | tee "$T/made/rootbridge/VERSION" > "$T/release/VERSION"
    cat > "$T/made/rootbridge/install.sh" <<STUB
echo "install $1" >> "\$STUB_LOG"; echo "options \$*" >> "\$STUB_LOG"
mkdir -p "\$PREFIX/bin"; printf '#!/bin/bash\necho "new \$*" >> "\$STUB_LOG"\n[ "\$1" != daemon-start ] || [ ! -e "\$T_RELEASE/no-daemon" ]\n' > "\$PREFIX/bin/rootbridge"; chmod +x "\$PREFIX/bin/rootbridge"
exit ${2:-0}
STUB
    tar -czf "$T/release/rootbridge.tar.gz" -C "$T/made" rootbridge
    ( cd "$T/release" && sha256sum rootbridge.tar.gz > rootbridge.tar.gz.sha256 )
    : > "$STUB_LOG"
}
did() { grep '^install\|^new\|^proot' "$STUB_LOG" | cut -c1-16 | paste -sd'|'; }
INSTALLED="$T/lib/termux-rootbridge/VERSION"
echo 3.0.9 > "$INSTALLED"; release 3.0.10
run
check "eine neue Rootbridge: installiert, danach bringt die neue die Agenten und die Pakete auf Stand" "0 install 3.0.10|new daemon-start|new update guest|new update apt" "$RC $(did)"
KEEP="options --autonomous no --model none --no-colors"
check "eine neue Rootbridge: die Einstellungen von Claude Code bleiben, und was nicht installiert ist, kommt nicht dazu" \
    "$KEEP --no-boot --no-widgets --no-extra-keys" "$(grep '^options' "$STUB_LOG")"
check "eine neue Rootbridge: das Archiv ist danach weg" nein "$([ -e "$T/home/.cache/rootbridge-update" ] && echo ja || echo nein)"
release 3.0.10; run guest
check "update guest holt keine neue Rootbridge" "0 " "$RC $(did)"
release 3.0.10; : > "$T/release/session"; run; rm "$T/release/session"
check "ohne Terminal wird keine laufende Sitzung beendet: Fehler, nichts geändert" "1  1 0" \
    "$RC $(did) $(grep -c 'erst rootbridge stop' "$T/out.txt") $(grep -c 'tmux kill' "$STUB_LOG")"
release 3.0.10; : > "$T/release/no-daemon"; run; rm "$T/release/no-daemon"
check "der Daemon startet nicht: installiert, aber Fehler mit Hinweis" "1 install 3.0.10|new daemon-start 1" "$RC $(did) $(grep -c 'der Daemon startet nicht.*Erst: rootbridge daemon-start' "$T/out.txt")"
release 3.0.10 1; run
check "der Installer scheitert: Fehler, es geht nicht weiter" "1 install 3.0.10 1" "$RC $(did) $(grep -c 'noch einmal: rootbridge update' "$T/out.txt")"
release 3.0.10; echo x >> "$T/release/rootbridge.tar.gz"; run
check "die Prüfsumme stimmt nicht: nichts geändert" "1  1" "$RC $(did) $(grep -c 'nichts geändert' "$T/out.txt")"
release 3.0.10; rm "$T/release/rootbridge.tar.gz"; run
check "das Archiv fehlt noch: nichts geändert" "1  1" "$RC $(did) $(grep -c 'in ein paar Minuten' "$T/out.txt")"
release 3.0.8; run
check "main ist älter: bleibt, die Agenten kommen trotzdem auf Stand" "0 1 0" "$RC $(grep -c 'Rootbridge 3.0.9 ist aktuell' "$T/out.txt") $(grep -c '^install\|^new' "$STUB_LOG")"
release "<html>"; run
check "statt der Nummer kommt etwas anderes: nichts geändert" "1  1" "$RC $(did) $(grep -c 'nichts geändert' "$T/out.txt")"
mv "$CFG/separation" "$T/flag"
mkdir -p "$T/home/.termux/boot" "$T/home/.shortcuts"; : > "$T/home/.termux/boot/10-rootbridge.sh"; echo "rootbridge attach" > "$T/home/.shortcuts/Claude"
echo '# >>> termux-rootbridge >>>' > "$T/home/.termux/termux.properties"
release 3.0.10; run
check "ohne Trennung: nur Rootbridge, der Installer macht den Rest" "0 install 3.0.10|new daemon-start" "$RC $(did)"
check "was installiert ist, wird erneuert" "$KEEP" "$(grep '^options' "$STUB_LOG")"
release 3.0.9; run
check "ohne Trennung und aktuell: Erfolg, nichts zu tun" "0 " "$RC $(did)"
mv "$T/flag" "$CFG/separation"; cp "$ROOT/VERSION" "$INSTALLED"; cp "$ROOT/VERSION" "$T/release/"

# --- the emergency switches change the shared guest and bring it into the copy
GUARD=/etc/claude-code/managed-settings.json; GCONF=/etc/termux-rootbridge.conf
there() { local f; for f; do [ -e "$f" ] && echo ja || echo nein; done | paste -sd' '; }
printf 'proot\n' > "$T/proc/100/comm"
for c in review-off guard-off; do
    rb $c
    check "$c, eine Sitzung läuft: Fehler mit Hinweis, nichts geändert" "1 1 0 ja" \
        "$RC $(grep -c 'rootbridge stop' "$T/out.txt") $(grep -c CODEX_PRECOMMIT "$OLD$GCONF") $(there "$OLD$GUARD")"
done
rm -f "$T/proc/100/comm"
rb review-off
check "review-off: Schalter bei den Agenten, geschützt" "0 1 1" "$RC $(grep -cx 'CODEX_PRECOMMIT=off' "$G$GCONF") $(imm $GCONF)"
rb review-on
check "review-on: Schalter bei den Agenten weg, geschützt" "0 0 1" "$RC $(grep -c CODEX_PRECOMMIT "$G$GCONF") $(imm $GCONF)"
rb guard-off
check "guard-off: die Hooks sind bei den Agenten aus, der Ordner ist geschützt" "0 nein ja 1 1" "$RC $(there "$G$GUARD" "$G$GUARD.off") $(imm $GUARD.off) $(imm /etc/claude-code)"
rb guard-on
check "guard-on: die Hooks sind bei den Agenten wieder an, geschützt" "0 ja nein 1" "$RC $(there "$G$GUARD" "$G$GUARD.off") $(imm $GUARD)"
rb guard-on
check "guard-on zweimal: Fehler, nichts geändert" "1 1 ja" "$RC $(grep -c 'Nichts zum Einschalten' "$T/out.txt") $(there "$G$GUARD")"
# it breaks off halfway (a link where a file belongs): the flag was off by then
rm -f "$G/etc/codex/requirements.toml"; ln -s "$T/outside/secret" "$G/etc/codex/requirements.toml"; rm -f "$T_IMM/$(echo "$G/etc/codex/requirements.toml" | tr / _)"
rb guard-off
check "Das Kopieren bricht mittendrin ab: Fehler, der Schutz ist wieder da, die Sperre weg" "1 1 1 1 nein" \
    "$RC $(grep -c 'noch nicht angekommen: rootbridge update guest' "$T/out.txt") $(imm $GCONF) $(imm /usr/local/lib/termux-rootbridge/rootbridge-hook.py) $(there "$T/home/.cache/rootbridge-separation-running")"
rm "$G/etc/codex/requirements.toml"; rb guard-on
check "Danach geht es wieder" "0 ja nein" "$RC $(there "$G$GUARD" "$G$GUARD.off")"
mv "$T/lib/termux-rootbridge/guest-sync.list" "$T/list"
rb review-off
check "Das Kopieren scheitert: Fehler, der sagt, was fehlt" "1 1 0" "$RC $(grep -c 'noch nicht angekommen: rootbridge update guest' "$T/out.txt") $(grep -c CODEX_PRECOMMIT "$G$GCONF")"
mv "$T/list" "$T/lib/termux-rootbridge/guest-sync.list"; rb review-on

# --- not as it must be
run frob
check "unbekanntes Wort: Fehler" 1 "$RC"
run guest apt
check "zwei Wörter: Fehler" 1 "$RC"
rm -f "$CFG/separation"
run guest
check "ohne Trennung: Fehler mit Hinweis" "1 1" "$RC $(grep -c 'laufen nicht getrennt' "$T/out.txt")"
printf 'claude\n' > "$CFG/separation"
rm -f "$DEST/.complete"
run guest
check "Kopie nicht fertig: Fehler" 1 "$RC"
: > "$DEST/.complete"

# --- the list and the protected files agree: whatever rootbridge protect protects without being asked, update brings
for p in $(sed -n '/^builtin="/,/"$/p' "$ROOT/termux/lib/rootbridge-protect.sh" | tr '\n' ' ' | tr -d '"' | sed 's/^builtin=//'); do
    case $p in *.conf|/usr/local/bin/*) want="$p" ;; *) want="$p/" ;; esac
    check "Liste: $p steht in guest-sync.list" 1 "$(grep -cxF -- "$want" "$ROOT/termux/lib/guest-sync.list")"
done

finish
