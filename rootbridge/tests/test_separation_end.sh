#!/usr/bin/env bash
# Test: the way back from the separation. `separation off` takes the agents out of the separation (the flag file), `separation work`
# copies the work folders of the agents into the old guest, `separation remove` deletes the folder of the separation, but not while
# an agent's work lies in it (unless --discard-work) and not while the agents run in it. Nothing real is touched: `su` runs the
# script of root as a plain shell script, chown/chattr/stat are stubs (a test is not root).
#   bash tests/test_separation_end.sh
set -u

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
# shellcheck source=lib.sh
. "$ROOT/tests/lib.sh"

make_tmp
P="$T/prefix"; DEST="$T/sub/dir/separation"
OLD="$P/var/lib/proot-distro/containers/debian/rootfs"
CFG="$T/home/.config/termux-rootbridge"
mkdir -p "$T/bin" "$T/lib/termux-rootbridge" "$T/stubs" "$CFG" "$T/proc/100" "$T/outside" "$OLD/root/work" \
    "$DEST/guest/etc" "$DEST/workdirs/claude/proj" "$DEST/workdirs/codex" "$DEST/work" "$DEST/bridge/claude"
printf 'DISTRO=debian\n' > "$CFG/config"; printf 'claude\ncodex\n' > "$CFG/separation"
sed "1s|^#!.*|#!$(command -v bash)|" "$ROOT/termux/bin/rootbridge" > "$T/bin/rootbridge"
cp "$ROOT/termux/lib/rootbridge-lib.sh" "$ROOT/termux/lib/rootbridge-separation-end.sh" "$T/lib/termux-rootbridge/"
: > "$DEST/.complete"; printf 'claude 10209\ncodex 10210\n' > "$DEST/agents"
printf 'work-of-claude' > "$DEST/workdirs/claude/proj/file.txt"
ln -s "$T/outside/secret" "$DEST/workdirs/claude/proj/link"            # a link in the work of an agent: copied as a link, never followed
printf 'phone' > "$T/outside/secret"
printf 'mine' > "$OLD/root/work/own.txt"
printf 'old-work' > "$DEST/work/old.txt"; mkdir -p "$DEST/share"; printf 'shared' > "$DEST/share/s.txt"
cat > "$T/stubs/su" <<'STUB'
#!/bin/bash
[ "$1" = -c ] && shift
exec sh -c "$1"
STUB
cat > "$T/stubs/chown" <<'STUB'
#!/bin/bash
echo "chown $*" >> "$STUB_LOG"
STUB
cat > "$T/stubs/chattr" <<'STUB'
#!/bin/bash
echo "chattr $*" >> "$STUB_LOG"
STUB
cat > "$T/stubs/stat" <<STUB
#!/bin/bash
if [ "\$1" = -c ] && [ "\$2 \$3" = "%u $DEST" ]; then echo "\${STUB_TOP_UID:-0}"; exit 0; fi
exec "$(command -v stat)" "\$@"
STUB
cat > "$T/stubs/lsattr" <<'STUB'
#!/bin/bash
[ "${STUB_IMMUTABLE:-0}" = 1 ] && echo "----i---------e------- $2/stuck-file"
exit 0
STUB
chmod +x "$T/bin/rootbridge" "$T/stubs/"*
export STUB_LOG="$T/stub.log"
: > "$STUB_LOG"

# run <answer> <args...>: rootbridge separation <args>; RC and $T/out.txt
run() {
    local answer="$1"; shift
    printf '%s\n' "$answer" | env HOME="$T/home" PREFIX="$P" PATH="$T/stubs:$PATH" RB_SU="$T/stubs/su" RB_PROC_DIR="$T/proc" RB_SEPARATION_DIR="$DEST" \
        timeout 60 bash "$T/bin/rootbridge" separation "$@" > "$T/out.txt" 2>&1
    RC=$?
}

mkdir -p "$OLD/root/work-from-claude.part"; printf 'keep' > "$OLD/root/work-from-claude.part/f"   # a folder of the user that has a name like a temporary one
: > "$CFG/separation-copy"
# --- remove while the agents are separated: refused
run j remove
check "remove, solange getrennt: Fehler mit Hinweis" "1 1 ja" "$RC $(grep -c 'separation off' "$T/out.txt") $([ -d "$DEST" ] && echo ja || echo nein)"

# --- off: asks, then the agents are out of the separation, the copy stays; the note about the copy is there before the flag goes
rm -f "$CFG/separation-copy"
cat > "$T/stubs/tmux" <<'STUB'
#!/bin/bash
[ "$1" = has-session ] && exit "${STUB_HAS_SESSION:-1}"
exit 0
STUB
chmod +x "$T/stubs/tmux"
STUB_HAS_SESSION=0 run j off
check "off, eine Sitzung läuft: Fehler, die Liste der Agenten bleibt" "1 ja" "$RC $([ -s "$CFG/separation" ] && echo ja || echo nein)"
printf 'proot\n' > "$T/proc/100/comm"
run j off
check "off, ein proot läuft: Fehler, die Liste der Agenten bleibt" "1 ja" "$RC $([ -s "$CFG/separation" ] && echo ja || echo nein)"
check "off, ein proot läuft: die Sperre ist wieder weg" nein "$([ -e "$T/home/.cache/rootbridge-separation-running" ] && echo ja || echo nein)"
rm -f "$T/proc/100/comm"
run n off
check "off, Antwort nein: nichts geändert" "0 ja" "$RC $([ -s "$CFG/separation" ] && echo ja || echo nein)"
run j off
check "off: Erfolg, die Liste der Agenten ist weg, die Kopie bleibt, die Notiz über die Kopie ist da" "0 nein ja ja" "$RC $([ -e "$CFG/separation" ] && echo ja || echo nein) $([ -d "$DEST/guest" ] && echo ja || echo nein) $([ -e "$CFG/separation-copy" ] && echo ja || echo nein)"
run j off
check "off, schon aus: Fehler" 1 "$RC"

# --- on: back into the copy (root checks that it is finished and which agents still have their app)
run n on
check "on, Antwort nein: nichts geändert" "0 nein" "$RC $([ -e "$CFG/separation" ] && echo ja || echo nein)"
STUB_HAS_SESSION=0 run j on
check "on, eine Sitzung läuft: Fehler, keine Liste" "1 nein" "$RC $([ -e "$CFG/separation" ] && echo ja || echo nein)"
run j on
check "on, keine App hat ihre Nummer: Fehler, keine Liste" "1 nein" "$RC $([ -e "$CFG/separation" ] && echo ja || echo nein)"
cat > "$T/stubs/pm" <<'STUB'
#!/bin/bash
# only the app of claude is installed (codex has none)
case "$*" in *agent.claude*) echo "package:dev.epaper.rootbridge.agent.claude uid:10209" ;; esac
STUB
chmod +x "$T/stubs/pm"
mv "$DEST/.complete" "$DEST/.complete.away"
run j on
check "on, die Kopie ist nicht fertig (.complete fehlt): Fehler, keine Liste" "1 nein" "$RC $([ -e "$CFG/separation" ] && echo ja || echo nein)"
mv "$DEST/.complete.away" "$DEST/.complete"
chmod 700 "$DEST"      # an earlier setup that was refused left it closed
run j on
check "on: der Ordner der Kopie ist wieder offen für die Agenten (711)" 711 "$(stat -c %a "$DEST")"
check "on: Erfolg, die Liste nennt nur die Agenten mit App (claude), die Sperre ist weg" "0 claude nein" "$RC $(tr '\n' ' ' < "$CFG/separation" | sed 's/ $//') $([ -e "$T/home/.cache/rootbridge-separation-running" ] && echo ja || echo nein)"
run j on
check "on, schon getrennt: Fehler" 1 "$RC"
run j off
check "off danach wieder: Erfolg (der weitere Test geht von aus aus)" "0 nein" "$RC $([ -e "$CFG/separation" ] && echo ja || echo nein)"

# --- work: the work of the agent goes into the old guest, owned by Termux; the empty folder of codex is skipped; nothing overwritten
run j work
check "work: Erfolg" 0 "$RC"
check "work: ein vorhandener Ordner mit dem Namen .part wird nicht angefasst, kein Zwischenordner bleibt" "keep 0" "$(cat "$OLD/root/work-from-claude.part/f") $(find "$OLD/root" -maxdepth 1 -name '.separation-export*' | wc -l)"
check "work: die Arbeit von claude liegt im alten Gast" "work-of-claude" "$(cat "$OLD/root/work-from-claude/proj/file.txt" 2>/dev/null)"
check "work: ein Link bleibt ein Link (nicht gefolgt)" "ja" "$([ -L "$OLD/root/work-from-claude/proj/link" ] && echo ja || echo nein)"
check "work: der leere Ordner von codex wird nicht kopiert, die eigene Datei bleibt" "nein mine" "$([ -e "$OLD/root/work-from-codex" ] && echo ja || echo nein) $(cat "$OLD/root/work/own.txt")"
check "work: dem Benutzer von Termux übereignet (ohne Link zu folgen: -h), drei Ordner" 3 "$(grep -c "^chown -hR $(id -u):$(id -g) .*separation-export\.[^/]*/x$" "$STUB_LOG")"
check "work: die noch nicht übernommene Arbeit und der gemeinsame Ordner kommen mit" "old-work shared" "$(cat "$OLD/root/work-from-unclaimed/old.txt") $(cat "$OLD/root/share-from-separation/s.txt")"
run j work
check "work, zweites Mal: nichts überschrieben, Fehler" "1 work-of-claude" "$RC $(cat "$OLD/root/work-from-claude/proj/file.txt")"
rm -rf "$OLD/root/work-from-claude" "$OLD/root/share-from-separation"
printf 'other' > "$OLD/root/work-from-unclaimed/o.txt"   # one destination is taken, the others are free
run j work
check "work, ein Name belegt: die freien Ziele werden trotzdem kopiert, am Ende Fehler" "1 work-of-claude shared" "$RC $(cat "$OLD/root/work-from-claude/proj/file.txt") $(cat "$OLD/root/share-from-separation/s.txt")"
check "work, ein Name belegt: die vorhandene Datei bleibt, der Grund steht in der Ausgabe" "other 2" "$(cat "$OLD/root/work-from-unclaimed/o.txt") $(grep -c 'nicht kopiert' "$T/out.txt")"

# --- remove: the work of an agent is still in the copy
run n remove
check "remove, Antwort nein: nichts gelöscht, die Markierung bleibt" "0 ja ja" "$RC $([ -d "$DEST" ] && echo ja || echo nein) $([ -e "$CFG/separation-copy" ] && echo ja || echo nein)"
run j remove
check "remove mit Arbeit der Agenten im Ordner: Fehler, nichts gelöscht" "1 ja 1" "$RC $([ -d "$DEST" ] && echo ja || echo nein) $(grep -c 'Arbeit des Agenten' "$T/out.txt")"
printf 'proot\n' > "$T/proc/100/comm"
run j remove --discard-work
check "remove, Sitzung läuft: Fehler, nichts gelöscht" "1 ja" "$RC $([ -d "$DEST" ] && echo ja || echo nein)"
rm -f "$T/proc/100/comm"
rm -rf "$DEST/workdirs/claude/proj" "$DEST/work/old.txt"
run j remove
check "remove mit Dateien im gemeinsamen Ordner: Fehler, nichts gelöscht" "1 ja 1" "$RC $([ -d "$DEST" ] && echo ja || echo nein) $(grep -c 'share/' "$T/out.txt")"
mkdir -p "$DEST/workdirs/claude/proj"; printf 'work-of-claude' > "$DEST/workdirs/claude/proj/file.txt"; printf 'old-work' > "$DEST/work/old.txt"
STUB_TOP_UID=10256 run j remove --discard-work
check "remove, Ordner gehört nicht Root: Fehler, nichts gelöscht" "1 ja" "$RC $([ -d "$DEST" ] && echo ja || echo nein)"
run j remove --frob
check "remove, unbekannte Option: Fehler" 1 "$RC"
: > "$STUB_LOG"
run j remove --discard-work
check "remove --discard-work: Erfolg, der Ordner ist weg, die Markierung wurde vorher abgenommen" "0 nein 1" "$RC $([ -d "$DEST" ] && echo ja || echo nein) $(grep -c "^chattr -R -i $DEST$" "$STUB_LOG")"
check "remove: erst nach dem Erfolg verschwindet die Notiz, dass eine Kopie da sein kann" nein "$([ -e "$CFG/separation-copy" ] && echo ja || echo nein)"
: > "$CFG/separation-copy"
run j remove
check "remove, wenn es den Ordner nicht (mehr) gibt: nichts zu tun, die Notiz geht" "0 nein" "$RC $([ -e "$CFG/separation-copy" ] && echo ja || echo nein)"
check "remove: die Arbeit im alten Gast und das Telefon bleiben unberührt" "work-of-claude phone" "$(cat "$OLD/root/work-from-claude/proj/file.txt") $(cat "$T/outside/secret")"

# --- remove of a folder that is not one of the separation: nothing is deleted
mkdir -p "$T/sub/dir/other"; printf 'x' > "$T/sub/dir/other/file"
DEST_SAVE="$DEST"; DEST="$T/sub/dir/other"
run j remove --discard-work
check "remove eines fremden Ordners (ohne Marken): Fehler, nichts gelöscht" "1 x" "$RC $(cat "$T/sub/dir/other/file")"
DEST="$DEST_SAVE"

# --- an immutable mark that cannot be taken off: nothing is deleted
mkdir -p "$DEST/guest" "$DEST/workdirs/claude"; : > "$DEST/.complete"; printf 'x' > "$DEST/guest/f"
STUB_IMMUTABLE=1 run j remove --discard-work
check "remove, Markierung bleibt: Fehler, nichts gelöscht" "1 x ja" "$RC $(cat "$DEST/guest/f") $([ -e "$DEST/.complete" ] && echo ja || echo nein)"
rm -rf "$DEST"
# --- a setup that failed early left only .building (no guest, no agents file): remove accepts it
mkdir -p "$DEST"; : > "$DEST/.building"
run j remove
check "remove nach früh gescheitertem setup (nur .building): Erfolg, Ordner weg" "0 nein" "$RC $([ -d "$DEST" ] && echo ja || echo nein)"
mkdir -p "$DEST"
run j remove
check "remove eines leeren Ordners: Erfolg" "0 nein" "$RC $([ -d "$DEST" ] && echo ja || echo nein)"

# --- something survives the deletion (rm fails): the mark stays, so that the retry is accepted
mkdir -p "$DEST/stuck" "$T/rmstub"; : > "$DEST/.complete"
cat > "$T/rmstub/rm" <<STUB
#!/bin/bash
for a in "\$@"; do case "\$a" in */stuck) exit 1 ;; esac; done
exec "$(command -v rm)" "\$@"
STUB
chmod +x "$T/rmstub/rm"
PATH="$T/rmstub:$PATH" run j remove --discard-work
check "remove, ein Eintrag lässt sich nicht löschen: Fehler, .complete bleibt" "1 ja" "$RC $([ -e "$DEST/.complete" ] && echo ja || echo nein)"
run j remove --discard-work
check "remove, zweiter Anlauf: Erfolg, Ordner weg" "0 nein" "$RC $([ -d "$DEST" ] && echo ja || echo nein)"

# --- remove with no work in it: no --discard-work needed
mkdir -p "$DEST/guest" "$DEST/workdirs/claude" "$DEST/work"; : > "$DEST/.complete"; printf 'claude 10209\n' > "$DEST/agents"
run j remove
check "remove ohne Arbeit im Ordner: Erfolg ohne --discard-work" "0 nein" "$RC $([ -d "$DEST" ] && echo ja || echo nein)"

# --- unknown word
run j frob
check "unbekanntes Wort: Fehler mit Aufruf" "1 1" "$RC $(grep -c 'setup|off|on|work|remove' "$T/out.txt")"

finish
