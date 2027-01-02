#!/usr/bin/env bash
# Test: `rootbridge protect` marks the hooks, their settings and the programs of the guest scripts in the copy of the guest of the
# separation (owner root, no write for others, immutable) and the files the user added; `off` takes the flag away again;
# links are never followed. rootbridge-protect-check.sh finds the ways that still work. Nothing real is touched: `su` runs the
# script of root as a plain shell script, chown/chattr/lsattr/stat are stubs (a test is not root; the immutable flag is a file).
#   bash tests/test_protect.sh
set -u

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
# shellcheck source=lib.sh
. "$ROOT/tests/lib.sh"

make_tmp
DEST="$T/separation"; G="$DEST/guest"
CFG="$T/home/.config/termux-rootbridge"
mkdir -p "$T/bin" "$T/lib/termux-rootbridge" "$T/stubs" "$CFG" "$T/imm" \
    "$G/etc/claude-code" "$G/etc/codex" "$G/usr/local/lib/termux-rootbridge" "$G/usr/local/bin" "$G/opt/mine" "$T/outside"
printf 'DISTRO=debian\n' > "$CFG/config"; printf 'claude\ncodex\n' > "$CFG/separation"
sed "1s|^#!.*|#!$(command -v bash)|" "$ROOT/termux/bin/rootbridge" > "$T/bin/rootbridge"
cp "$ROOT/termux/lib/rootbridge-lib.sh" "$ROOT/termux/lib/rootbridge-protect.sh" "$ROOT/termux/lib/rootbridge-protect-check.sh" "$T/lib/termux-rootbridge/"
: > "$DEST/.complete"
for f in etc/claude-code/managed-settings.json etc/codex/requirements.toml etc/termux-rootbridge.conf usr/local/lib/termux-rootbridge/rootbridge-hook.py \
         usr/local/lib/termux-rootbridge/codex-precommit-review.py usr/local/bin/androidsu usr/local/bin/rootbridge-claude opt/mine/file; do
    printf 'x' > "$G/$f"; chmod 664 "$G/$f"
done
chmod 775 "$G/etc/claude-code" "$G/usr/local/bin"
mkdir -p "$G/usr/local/lib/termux-rootbridge/deep/er"; printf 'x' > "$G/usr/local/lib/termux-rootbridge/deep/er/hook.py"; chmod 775 "$G/usr/local/lib/termux-rootbridge/deep"
ln -s "$T/outside" "$G/usr/local/bin/rootbridge-codex"            # a link where a program should be: never followed
printf 'phone' > "$T/outside/secret"
cat > "$T/stubs/su" <<'STUB'
#!/bin/bash
[ "$1" = -c ] && shift
exec sh -c "$1"
STUB
cat > "$T/stubs/chown" <<'STUB'
#!/bin/bash
echo "chown $*" >> "$STUB_LOG"
STUB
# the immutable flag is a file in $T/imm (the name is the path); STUB_NO_CHATTR: the file system does not take it
cat > "$T/stubs/chattr" <<'STUB'
#!/bin/bash
echo "chattr $*" >> "$STUB_LOG"
[ -z "${STUB_NO_CHATTR:-}" ] || exit 1
m="$T_IMM/$(echo "$2" | tr / _)"
case "$1" in +i) : > "$m" ;; -i) rm -f "$m" ;; esac
STUB
cat > "$T/stubs/lsattr" <<'STUB'
#!/bin/bash
if [ -e "$T_IMM/$(echo "$2" | tr / _)" ]; then echo "----i---------e------- $2"; else echo "--------------e------- $2"; fi
STUB
cat > "$T/stubs/stat" <<STUB
#!/bin/bash
if [ "\$1" = -c ] && [ "\$2 \$3" = "%u $DEST" ]; then echo "\${STUB_TOP_UID:-0}"; exit 0; fi
exec "$(command -v stat)" "\$@"
STUB
chmod +x "$T/bin/rootbridge" "$T/stubs/"*
export STUB_LOG="$T/stub.log" T_IMM="$T/imm"
: > "$STUB_LOG"

# run <args...>: rootbridge protect <args>; RC and $T/out.txt
run() {
    env HOME="$T/home" PREFIX="$T/prefix" PATH="$T/stubs:$PATH" RB_SU="$T/stubs/su" RB_SEPARATION_DIR="$DEST" \
        timeout 60 bash "$T/bin/rootbridge" protect "$@" > "$T/out.txt" 2>&1 < /dev/null
    RC=$?
}
imm() { if [ -e "$T_IMM/$(echo "$G$1" | tr / _)" ]; then echo 1; else echo 0; fi; }

# --- the list: what is protected without being asked
run list
check "list: Erfolg" 0 "$RC"
check "list: Hooks, Einstellungen und Programme stehen drin" 8 "$(grep -c -e deep/er/hook.py -e managed-settings -e requirements.toml -e termux-rootbridge.conf -e rootbridge-hook -e codex-precommit -e androidsu -e rootbridge-claude "$T/out.txt")"
check "list: die eigene Datei des Nutzers noch nicht" 0 "$(grep -c '/opt/mine' "$T/out.txt")"
check "list: ein Link an der Stelle eines Programms ist nicht dabei" 0 "$(grep -c 'rootbridge-codex' "$T/out.txt")"

# --- on
run on
check "on: Erfolg" 0 "$RC"
check "on: gemeldet, was geschützt ist" "protected=13 immutable=13" "$(grep '^protected=' "$T/out.txt")"
check "on: die Hook-Datei ist unveränderbar" 1 "$(imm /usr/local/lib/termux-rootbridge/rootbridge-hook.py)"
check "on: die Einstellungen sind unveränderbar" 1 "$(imm /etc/claude-code/managed-settings.json)"
check "on: die Ordner der Hooks und Einstellungen tragen die Markierung auch (nicht umbenennbar)" "1 1 1" \
    "$(imm /etc/claude-code) $(imm /etc/codex) $(imm /usr/local/lib/termux-rootbridge)"
check "on: auch die tieferen Ordner (nicht umbenennbar), geschlossen für andere" "1 1 755" \
    "$(imm /usr/local/lib/termux-rootbridge/deep) $(imm /usr/local/lib/termux-rootbridge/deep/er) $(stat -c %a "$G/usr/local/lib/termux-rootbridge/deep")"
check "on: der gemeinsame Ordner /usr/local/bin nicht (andere Programme brauchen ihn)" 0 "$(imm /usr/local/bin)"
check "on: die Datei des Nutzers (noch nicht aufgenommen) nicht" 0 "$(imm /opt/mine/file)"
check "on: kein Schreibrecht für Gruppe und andere" "664>644" "664>$(stat -c %a "$G/etc/claude-code/managed-settings.json")"
check "on: auch der Ordner darüber nicht beschreibbar" 755 "$(stat -c %a "$G/etc/claude-code")"
check "on: Besitzer Root gesetzt" 1 "$(grep -c "^chown 0:0 $G/etc/claude-code/managed-settings.json$" "$STUB_LOG")"
check "on: dem Link wurde nichts getan" "phone" "$(cat "$T/outside/secret")"
check "on: chattr nicht auf den Link" 0 "$(grep -c "chattr .* $G/usr/local/bin/rootbridge-codex" "$STUB_LOG")"

# --- status
run status
check "status: alles unveränderbar" "protected=13 immutable=13" "$(grep '^protected=' "$T/out.txt")"
rm -f "$T_IMM/$(echo "$G/usr/local/bin/androidsu" | tr / _)"
run status
check "status: eine Datei ohne Markierung wird genannt" "1 protected=13 immutable=12" "$(grep -c 'nicht unveränderbar: /usr/local/bin/androidsu' "$T/out.txt") $(grep '^protected=' "$T/out.txt")"

# --- off
run off
check "off: Erfolg" 0 "$RC"
check "off: die Markierung ist weg" "0 protected=13 immutable=0" "$(imm /usr/local/lib/termux-rootbridge/rootbridge-hook.py) $(grep '^protected=' "$T/out.txt")"

# --- off that cannot take the flag away is an error (a stub that keeps it)
cat > "$T/stubs/chattr-stuck" <<'STUB'
#!/bin/bash
[ "$1" = -i ] && exit 1
exec "$T_REAL_CHATTR" "$@"
STUB
chmod +x "$T/stubs/chattr-stuck"
run on
cp "$T/stubs/chattr" "$T/stubs/chattr-real"
cp "$T/stubs/chattr-stuck" "$T/stubs/chattr"; sed -i "s|\"\$T_REAL_CHATTR\"|$T/stubs/chattr-real|" "$T/stubs/chattr"
run off
check "off: die Markierung bleibt: Fehler mit Zahl" "1 1" "$RC $(grep -c 'ließ sich die Markierung nicht entfernen' "$T/out.txt")"
cp "$T/stubs/chattr-real" "$T/stubs/chattr"
run off
check "off danach: wieder Erfolg" 0 "$RC"

# --- a file of the user
run add /opt/mine/file
check "add: Erfolg" 0 "$RC"
check "add: steht in der Liste des Nutzers" "/opt/mine/file" "$(cat "$CFG/protect.list")"
run add /opt/mine/file
check "add: zweimal ergibt eine Zeile" 1 "$(grep -c . "$CFG/protect.list")"
run on
check "on: mit der Datei des Nutzers" "protected=14 immutable=14" "$(grep '^protected=' "$T/out.txt")"
check "on: die Datei des Nutzers ist unveränderbar" 1 "$(imm /opt/mine/file)"
if [ "$(id -u)" != 0 ]; then
    chmod 444 "$CFG/protect.list"
    run add /opt/other
    check "add: die Liste lässt sich nicht beschreiben: Fehler, kein Erfolgstext" "1 0" "$RC $(grep -c 'Aufgenommen' "$T/out.txt")"
    chmod 000 "$CFG/protect.list"
    run on
    check "on: die Liste ist da, ließ sich nicht lesen: Fehler (nicht eine leere Liste)" "1 1" "$RC $(grep -c 'ließ sich nicht lesen' "$T/out.txt")"
fi
chmod 644 "$CFG/protect.list"
run add "/opt/mine file"
check "add: Pfad mit Leerzeichen abgelehnt" 1 "$RC"
run add /opt/../etc/passwd
check "add: Pfad mit .. abgelehnt" 1 "$RC"
run add /root/work/hook.py
check "add: Pfad im Home oder Arbeitsordner (wird je Sitzung eingebunden) abgelehnt" 1 "$RC"
run add /var/lib/termux-rootbridge/x
check "add: Pfad im Zustandsordner abgelehnt" 1 "$RC"
run add relativ/pfad
check "add: Pfad ohne / am Anfang abgelehnt" 1 "$RC"
run remove /opt/mine/file
check "remove: Erfolg, nicht mehr in der Liste" "0 0" "$RC $(grep -c . "$CFG/protect.list")"
check "remove: die Datei ist nicht mehr unveränderbar, die übrigen schon" "0 1" "$(imm /opt/mine/file) $(imm /etc/claude-code/managed-settings.json)"
run off
run add /opt/mine/file
run remove /opt/mine/file
check "remove nach off: schaltet den Schutz der übrigen nicht wieder ein" "0 0" "$(imm /etc/claude-code/managed-settings.json) $(imm /opt/mine/file)"
run on

# --- a link as a folder of the list: root is not sent out of the guest
rm -rf "$G/opt/mine"; ln -s "$T/outside" "$G/opt/mine"
run add /opt/mine/secret
run on
check "Link als Ordner: das Ziel wird nicht angefasst" "0 0" "$(grep -c "outside" "$STUB_LOG") $(imm /opt/mine/secret)"

# --- no immutable flag on this file system: owner and modes still protect, and it is said
STUB_NO_CHATTR=1 run on
check "ohne chattr: Erfolg, mit Hinweis" "0 1" "$RC $(grep -c 'nicht alle Dateien ließen sich unveränderbar markieren' "$T/out.txt")"

# --- what is not as it must be
STUB_TOP_UID=10256 run on
check "Ordner der Trennung gehört nicht Root: Fehler" 1 "$RC"
rm -f "$DEST/.complete"
run on
check "Kopie nicht fertig: Fehler" 1 "$RC"
: > "$DEST/.complete"
run frob
check "unbekannte Aktion: Fehler" 1 "$RC"
rm -f "$CFG/separation"
run status
check "ohne Trennung: Fehler mit Hinweis" "1 1" "$RC $(grep -c 'separation setup' "$T/out.txt")"

# --- the check script: what still works (as a user that is not root; root would be allowed everything)
C="$T/check"; mkdir -p "$C/bad"
printf 'x' > "$C/bad/g"; chmod 644 "$C/bad/g"
printf '%s\n' "$C/bad/g" > "$C/list-bad"
sh "$ROOT/termux/lib/rootbridge-protect-check.sh" < "$C/list-bad" > "$T/out.txt" 2>&1
check "Prüfung: offene Datei: Fehler" 1 "$?"
check "Prüfung: alle vier Wege gemeldet" "1 1 1 1" "$(grep -c 'zum Schreiben geöffnet' "$T/out.txt") $(grep -c 'Rechte änderbar' "$T/out.txt") $(grep -c 'umbenennbar' "$T/out.txt") $(grep -c 'Datei im Ordner anlegbar' "$T/out.txt")"
sh "$ROOT/termux/lib/rootbridge-protect-check.sh" "$C/bad" < "$C/list-bad" > "$T/out.txt" 2>&1
check "Prüfung: der Ordner gehört dem Agenten: nur die Datei zählt" "1 0" "$(grep -c 'umbenennbar' "$T/out.txt") $(grep -c 'Datei im Ordner anlegbar' "$T/out.txt")"
check "Prüfung: nichts blieb zurück (Name, Inhalt, Rechte)" "g x 644" "$(ls "$C/bad") $(cat "$C/bad/g") $(stat -c %a "$C/bad/g")"
# a chmod that says yes and changes nothing (proot's fake root) is not a way in
mkdir -p "$T/fake"; printf '#!/bin/sh\nexit 0\n' > "$T/fake/chmod"; chmod +x "$T/fake/chmod"
printf 'y' > "$C/bad/h"; chmod 444 "$C/bad/h"; chmod 555 "$C/bad"
printf '%s\n' "$C/bad/h" > "$C/list-fake"
PATH="$T/fake:$PATH" sh "$ROOT/termux/lib/rootbridge-protect-check.sh" < "$C/list-fake" > "$T/out.txt" 2>&1
check "Prüfung: chmod, das ja sagt und nichts ändert, zählt nicht" 0 "$(grep -c 'Rechte änderbar' "$T/out.txt")"
chmod 755 "$C/bad"
# a file that root owns, in a folder that root owns: nothing works for a user that is not root (the owner of a file may always
# change its mode, so not one of ours)
if [ "$(id -u)" = 0 ]; then
    echo "skip  die Prüfung einer geschützten Datei braucht einen Benutzer ohne Root"
else
    printf '/etc/passwd\n' > "$C/list-ok"
    sh "$ROOT/termux/lib/rootbridge-protect-check.sh" < "$C/list-ok" > "$T/out.txt" 2>&1
    check "Prüfung: geschützte Datei in geschütztem Ordner: ok" "0 ok: 1 Dateien" "$? $(cat "$T/out.txt")"
fi
# a folder that refuses the new file (dash ends the shell when the redirection of a special builtin fails: the probe must go on to
# the end and say something about every file)
printf '/proc/version\n/proc/uptime\n' > "$C/list-proc"
sh "$ROOT/termux/lib/rootbridge-protect-check.sh" < "$C/list-proc" > "$T/out.txt" 2>&1
check "Prüfung: ein Ordner, der die neue Datei ablehnt, beendet die Prüfung nicht" 1 "$(grep -c -e '^ok: 2 Dateien$' -e 'FEHLER' "$T/out.txt" | sed 's/^[1-9][0-9]*$/1/')"
printf '' > "$T/empty"
sh "$ROOT/termux/lib/rootbridge-protect-check.sh" < "$T/empty" > "$T/out.txt" 2>&1
check "Prüfung: leere Liste ist ein Fehler" 1 "$?"

finish
