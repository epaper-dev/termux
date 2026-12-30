#!/usr/bin/env bash
# Test: `rootbridge separation setup` copies the guest to the folder of the separation: links of proot become files, the work
# folder moves out of /root, each installed app gets a home, proot and its libraries are copied. Nothing real is touched:
# the guest is a small fake one, `su` runs the script it is given, `pm` and `chown` are stubs (a test is not root).
#   bash tests/test_separation.sh
set -u

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
# shellcheck source=lib.sh
. "$ROOT/tests/lib.sh"

make_tmp
P="$T/prefix"                                   # the fake Termux prefix
OLD="$P/var/lib/proot-distro/containers/debian/rootfs"
DEST="$T/separation"
mkdir -p "$T/home/.config/termux-rootbridge"; echo "DISTRO=debian" > "$T/home/.config/termux-rootbridge/config"
mkdir -p "$T/bin" "$T/lib/termux-rootbridge" "$T/stubs" "$T/home" "$T/proc/100" "$P/bin" "$P/lib" "$P/libexec/proot" \
    "$OLD/usr/bin" "$OLD/root/work/repo/.git" "$OLD/.l2s" "$OLD/etc"
sed "1s|^#!.*|#!$(command -v bash)|" "$ROOT/termux/bin/rootbridge" > "$T/bin/rootbridge"
cp "$ROOT/termux/lib/rootbridge-lib.sh" "$ROOT/termux/lib/rootbridge-separation.sh" "$ROOT/termux/lib/rootbridge-protect.sh" "$T/lib/termux-rootbridge/"
printf 'proot' > "$P/bin/proot"; chmod +x "$P/bin/proot"
printf 'loader' > "$P/libexec/proot/loader"
printf 'talloc' > "$P/lib/libtalloc.so.2.4.2"; ln -s libtalloc.so.2.4.2 "$P/lib/libtalloc.so.2"
printf 'shmem' > "$P/lib/libandroid-shmem.so"
# the guest: a program, a work folder with a repository, and two hard links as proot makes them (links into /.l2s, written
# with the path of the shared guest: a link that points to a link that points to the file)
mkdir -p "$OLD/tmp/claude-0"; printf 'private' > "$OLD/tmp/claude-0/session.txt"   # what a session of the shared guest left in /tmp
printf 'git' > "$OLD/usr/bin/git"; printf 'config' > "$OLD/root/work/repo/.git/config"
printf '#!/bin/sh\n' > "$OLD/root/work/run.sh"; chmod 700 "$OLD/root/work/run.sh"
# a file with two names, one in the guest and one in the work folder (a clone with hard links)
printf 'shared' > "$OLD/usr/bin/shared"; ln "$OLD/usr/bin/shared" "$OLD/root/work/shared"
ln -s "$T/outside/secret" "$OLD/root/work/shared.unshared"      # the name a copy would take if it were predictable
# many files (the paths go to the commands in batches of 200; Android's find cannot hand over tens of thousands at once), one of them
# with a line break in its name, and a folder with a space
mkdir -p "$OLD/root/work/many dir"
for i in $(seq 1 450); do printf 'x' > "$OLD/root/work/many dir/file-$i"; done
printf 'x' > "$OLD/root/work/many dir/line
break"
printf 'pack-content' > "$OLD/.l2s/.l2s.pack0001.0001"
ln -s "$OLD/.l2s/.l2s.pack0001.0001" "$OLD/.l2s/.l2s.pack0001"
ln -s "$OLD/.l2s/.l2s.pack0001" "$OLD/root/work/repo/.git/pack"
ln -s "$OLD/.l2s/.l2s.pack0001" "$OLD/usr/bin/pack-link"
ln -s "$OLD/.l2s/.l2s.pack0001" "$OLD/usr/bin/pack-link2"
ln -s /etc/hostname "$OLD/etc/hostname-link"                # an ordinary link stays one
mkdir -p "$T/outside"; printf 'phone' > "$T/outside/secret"
cat > "$T/stubs/su" <<'STUB'
#!/bin/bash
# su -c <script>: runs the script as a shell script (no root here); its standard input goes on
[ "$1" = -c ] && shift
# the protection of the files (rootbridge-protect.sh) is tested in test_protect.sh: here it only answers
case "$1" in *.protect-dirs*) cat > /dev/null; echo "protected=0 immutable=0"; exit "${STUB_PROTECT_RC:-0}" ;; esac
exec sh -c "$1"
STUB
cat > "$T/stubs/pm" <<'STUB'
#!/bin/bash
# pm list packages -U <package>: the apps that STUB_APPS names (words "name:uid") are installed
echo "pm $*" >> "$STUB_LOG"
for a in $STUB_APPS; do
    [ "${*: -1}" = "dev.epaper.rootbridge.agent.${a%%:*}" ] && echo "package:${*: -1} uid:${a##*:}"
done
exit 0
STUB
cat > "$T/stubs/chown" <<'STUB'
#!/bin/bash
echo "chown $*" >> "$STUB_LOG"
STUB
chmod +x "$T/bin/rootbridge" "$T/stubs/su" "$T/stubs/pm" "$T/stubs/chown"
export STUB_LOG="$T/stub.log" BRIDGE_DIR="$T/bridge" STUB_APPS="claude:10209 codex:10210"
: > "$STUB_LOG"

# run <answer>: rootbridge separation setup; RC and $T/out.txt
run() {
    printf '%s\n' "$1" | env HOME="$T/home" PREFIX="$P" PATH="$T/stubs:$PATH" RB_SU="$T/stubs/su" RB_PROC_DIR="$T/proc" \
        RB_SEPARATION_DIR="$DEST" RB_AGENT_GROUP=5700 \
        timeout 120 bash "$T/bin/rootbridge" separation setup ${SETUP_ARGS:-} > "$T/out.txt" 2>&1
    RC=$?
}
calls() { grep -c -- "$1" "$STUB_LOG"; }

# --- sessions are running: nothing happens
printf 'proot\n' > "$T/proc/100/comm"
run j
check "Sitzung läuft: Fehler" 1 "$RC"
check "Sitzung läuft: der Grund steht in der Ausgabe" 1 "$(grep -c 'rootbridge stop' "$T/out.txt")"
check "Sitzung läuft: nichts angelegt" 0 "$([ -e "$DEST" ] && echo 1 || echo 0)"
rm -f "$T/proc/100/comm"

# --- a copy runs already: no second one, and no session starts (the lock holds a pid that lives)
mkdir -p "$T/home/.cache"; echo "$$" > "$T/home/.cache/rootbridge-separation-running"
run j
check "Sperre: Fehler" 1 "$RC"
check "Sperre: der Grund steht in der Ausgabe" 1 "$(grep -c 'wird gerade umgezogen' "$T/out.txt")"
check "Sperre: nichts angelegt" 0 "$([ -e "$DEST" ] && echo 1 || echo 0)"
env HOME="$T/home" PREFIX="$P" PATH="$T/stubs:$PATH" bash "$T/bin/rootbridge" shell > "$T/out.txt" 2>&1; RC=$?
check "Sperre: rootbridge shell startet nicht" 1 "$RC"
check "Sperre: rootbridge shell nennt den Grund" 1 "$(grep -c 'wird gerade umgezogen' "$T/out.txt")"
env HOME="$T/home" PREFIX="$P" PATH="$T/stubs:$PATH" bash "$T/bin/rootbridge" start --no-attach > "$T/out.txt" 2>&1; RC=$?
check "Sperre: rootbridge start startet nicht" 1 "$RC"
env HOME="$T/home" PREFIX="$P" PATH="$T/stubs:$PATH" bash "$T/bin/rootbridge" attach claude > "$T/out.txt" 2>&1; RC=$?
check "Sperre: rootbridge attach startet nicht" 1 "$RC"
check "Sperre: rootbridge attach nennt den Grund" 1 "$(grep -c 'wird gerade umgezogen' "$T/out.txt")"
echo 2147483646 > "$T/home/.cache/rootbridge-separation-running"      # a pid that does not live: the lock is stale
run n
check "Sperre mit totem Prozess: gilt nicht" 0 "$RC"
rm -f "$T/home/.cache/rootbridge-separation-running"

# --- no
run n
check "Nein: kein Fehler" 0 "$RC"
check "Nein: nichts angelegt" 0 "$([ -e "$DEST" ] && echo 1 || echo 0)"
check "Nein: es steht, dass nichts geändert wurde" 1 "$(grep -c 'Nichts geändert' "$T/out.txt")"

# --- a session of an agent runs, which Termux does not see (the processes of other apps are hidden from it): root stops the move
# before it changes anything. The script alone, with a made-up /proc.
mkdir -p "$T/rootproc/200"; printf 'proot\n' > "$T/rootproc/200/comm"
printf '%s\n' "$DEST" "$OLD" "$P" dev.epaper.rootbridge.agent "claude codex" "$T/rootproc" 0 \
    | env PATH="$T/stubs:$PATH" STUB_LOG="$STUB_LOG" STUB_APPS="$STUB_APPS" sh "$T/lib/termux-rootbridge/rootbridge-separation.sh" > "$T/out.txt" 2>&1
check "Sitzung nur für Root sichtbar: Fehler" 1 "$?"
check "Sitzung nur für Root sichtbar: der Grund steht in der Ausgabe" 1 "$(grep -c 'rootbridge stop' "$T/out.txt")"
check "Sitzung nur für Root sichtbar: nichts angelegt" 0 "$([ -e "$DEST" ] && echo 1 || echo 0)"

# --- another work folder than /root/work in the config of the guest: it would stay behind in the template
echo 'WORKDIR=/root/src' > "$OLD/etc/termux-rootbridge.conf"
run j
check "Anderer Arbeitsordner im Gast: Fehler" 1 "$RC"
check "Anderer Arbeitsordner im Gast: der Grund steht in der Ausgabe" 1 "$(grep -c 'kennt nur /root/work' "$T/out.txt")"
check "Anderer Arbeitsordner im Gast: nichts kopiert" 0 "$([ -e "$DEST/guest" ] || [ -e "$DEST/guest.part" ] && echo 1 || echo 0)"
echo 'WORKDIR=/root/work' > "$OLD/etc/termux-rootbridge.conf"; rm -rf "$DEST"

# --- an option that does not exist
SETUP_ARGS="--vielleicht" run j
check "Unbekannte Option: Aufruf, nichts angelegt" "1 1 0" "$RC $(grep -c 'Aufruf: rootbridge separation setup' "$T/out.txt") $([ -e "$DEST" ] && echo 1 || echo 0)"

# --- yes (--yes: no question, as when the installer has asked before)
SETUP_ARGS="--yes" run ""
check "Ja: ohne Rückfrage" 0 "$(grep -c 'Jetzt umziehen' "$T/out.txt")"
check "Ja: Erfolg" 0 "$RC"
check "Ja: Programm im Gast kopiert" git "$(cat "$DEST/guest/usr/bin/git")"
check "Ja: Hardlink im Arbeitsordner ist eine Datei mit Inhalt" pack-content "$(cat "$DEST/work/repo/.git/pack")"
check "Ja: der Link ist keiner mehr" 0 "$([ -L "$DEST/work/repo/.git/pack" ] && echo 1 || echo 0)"
check "Ja: Hardlink im System ist eine Datei mit Inhalt" pack-content "$(cat "$DEST/guest/usr/bin/pack-link")"
check "Ja: zwei Links im Gast sind wieder ein Hardlink derselben Datei (kein zweites Exemplar)" "$(stat -c %i "$DEST/guest/usr/bin/pack-link")" "$(stat -c %i "$DEST/guest/usr/bin/pack-link2")"
check "Ja: der Link im Arbeitsordner hat eine eigene Datei" 0 "$([ "$DEST/work/repo/.git/pack" -ef "$DEST/guest/usr/bin/pack-link" ] && echo 1 || echo 0)"
check "Ja: der Link ist keiner mehr (System)" 0 "$([ -L "$DEST/guest/usr/bin/pack-link" ] && echo 1 || echo 0)"
check "Ja: ein gewöhnlicher Link bleibt ein Link" /etc/hostname "$(readlink "$DEST/guest/etc/hostname-link")"
check "Ja: /tmp der Kopie kommt mit (Claude übernimmt es beim ersten Start)" private "$(cat "$DEST/guest/tmp/claude-0/session.txt")"
check "Ja: der Ordner /.l2s ist weg" 0 "$([ -e "$DEST/guest/.l2s" ] && echo 1 || echo 0)"
check "Ja: der Arbeitsordner ist aus /root heraus" 1 "$([ -d "$DEST/work/repo" ] && [ ! -e "$DEST/guest/root/work/repo" ] && echo 1 || echo 0)"
check "Ja: /root/work im Gast bleibt als leerer Ordner" 0 "$(find "$DEST/guest/root/work" -mindepth 1 | wc -l)"
check "Ja: die Datei mit zwei Namen hat im Arbeitsordner eine eigene Kopie" shared "$(cat "$DEST/work/shared")"
check "Ja: ... das Ziel eines Links mit dem Namen einer Kopie bleibt unberührt" phone "$(cat "$T/outside/secret")"
check "Ja: ... und nicht dieselbe Datei wie im Gast" 0 "$([ "$DEST/work/shared" -ef "$DEST/guest/usr/bin/shared" ] && echo 1 || echo 0)"
check "Ja: ... die Datei im Gast behält ihre Rechte" 1 "$(stat -c %A "$DEST/guest/usr/bin/shared" | grep -c '^-rw-------\|^-rw-r--r--')"
check "Ja: ... die im Arbeitsordner ist nur für Root" -rw------- "$(stat -c %A "$DEST/work/shared")"
check "Ja: ein Skript des Arbeitsordners bleibt für Root ausführbar" -rwx------ "$(stat -c %A "$DEST/work/run.sh")"
check "Ja: viele Dateien (mehrere Stapel) sind alle nur für Root, auch eine mit Zeilenumbruch im Namen" "451 0" \
    "$(find "$DEST/work/many dir" -type f -print0 | tr -cd '\0' | wc -c) $(find "$DEST/work/many dir" -type f ! -perm 600 -print0 | tr -cd '\0' | wc -c)"
check "Ja: Arbeitsordner nur für Root (keine Gruppe, kein setgid)" 700 "$(stat -c %a "$DEST/work/repo")"
check "Ja: Dateien im Arbeitsordner ohne Gruppenrechte" -rw------- "$(stat -c %A "$DEST/work/repo/.git/config")"
check "Ja: Besitzer des Gastes Root, der Arbeitsordner Root (beim Bauen und noch einmal beim Schließen)" "1 2" "$(calls 'chown -hR 0:0 .*/guest.part') $(calls 'chown -hR 0:0 .*/work')"
check "Ja: Home von claude mit der Nummer der App" 1 "$(calls "chown 10209:10209 $DEST/home/claude")"
check "Ja: Home von codex mit der Nummer der App" 1 "$(calls "chown 10210:10210 $DEST/home/codex")"
check "Ja: Home von claude ist 700" 700 "$(stat -c %a "$DEST/home/claude")"
check "Ja: kein Home für die App, die fehlt" 0 "$([ -e "$DEST/home/opencode" ] && echo 1 || echo 0)"
check "Ja: Hinweis auf die fehlende App" 1 "$(grep -c 'opencode: App nicht installiert' "$T/out.txt")"
check "Ja: agents nennt die Apps" "claude 10209 codex 10210" "$(tr '\n' ' ' < "$DEST/agents" | sed 's/ $//')"
check "Ja: proot kopiert" proot "$(cat "$DEST/bin/proot")"
check "Ja: Loader kopiert" loader "$(cat "$DEST/bin/loader")"
check "Ja: Bibliothek mit ihrem Link kopiert als Datei" talloc "$(cat "$DEST/bin/libtalloc.so.2")"
check "Ja: Bibliothek der Gemeinschaftsspeicher kopiert" shmem "$(cat "$DEST/bin/libandroid-shmem.so")"
check "Ja: der Ordner der Trennung ist 711" 711 "$(stat -c %a "$DEST")"
check "Ja: keine Reste" 0 "$(find "$DEST" -maxdepth 1 \( -name '*.part' -o -name '*.new' -o -name '.l2s-list' \) | wc -l)"
check "Ja: der gemeinsame Gast ist unberührt (Hardlink-Nachbildung noch da)" 1 "$([ -L "$OLD/usr/bin/pack-link" ] && [ -d "$OLD/root/work/repo" ] && echo 1 || echo 0)"
check "Ja: die Sperre ist wieder weg" 0 "$([ -e "$T/home/.cache/rootbridge-separation-running" ] && echo 1 || echo 0)"
check "Ja: Audit-Zeile" 1 "$(grep -c "SEPARATION-SETUP	0" "$BRIDGE_DIR/audit.log")"

# --- again: a third app is there, nothing is copied a second time
printf 'changed' > "$OLD/usr/bin/git"
export STUB_APPS="claude:10209 codex:10210 opencode:10211"
run j
check "Nochmal: Erfolg" 0 "$RC"
check "Nochmal: der Gast wird nicht erneut kopiert" git "$(cat "$DEST/guest/usr/bin/git")"
check "Nochmal: Home von opencode" 700 "$(stat -c %a "$DEST/home/opencode")"
check "Nochmal: agents mit drei Apps" "claude 10209 codex 10210 opencode 10211" "$(tr '\n' ' ' < "$DEST/agents" | sed 's/ $//')"

# --- a run that fails while the agents already run in the copy: the way to the copy stays open, the old programs stay
mv "$P/libexec/proot/loader" "$P/libexec/proot/loader.keep"
run j
check "Nochmal, proot nicht kopierbar: Fehler" 1 "$RC"
check "Nochmal, proot nicht kopierbar: der Ordner bleibt 711, die alten Programme bleiben" "711 talloc" "$(stat -c %a "$DEST") $(cat "$DEST/bin/libtalloc.so.2")"
mv "$P/libexec/proot/loader.keep" "$P/libexec/proot/loader"

# --- an interrupted copy is started again, with the work folder it left
rm -rf "$DEST/guest"; mkdir -p "$DEST/guest.part/leftover" "$DEST/work/old"
printf 'git' > "$OLD/usr/bin/git"
run j
check "Abgebrochen: Erfolg" 0 "$RC"
check "Abgebrochen: der Rest ist weg" 0 "$([ -e "$DEST/guest/leftover" ] || [ -e "$DEST/work/old" ] && echo 1 || echo 0)"
check "Abgebrochen: der Gast ist da" git "$(cat "$DEST/guest/usr/bin/git")"

# --- a finished copy in which the agents do not run (switched off, or never activated) is old: nothing is activated, nothing is lost
FLAG="$T/home/.config/termux-rootbridge/separation"
cp "$FLAG" "$T/flag.keep"; rm -f "$FLAG"
printf 'newer' > "$OLD/usr/bin/git"
run j
check "Fertige, nicht aktive Kopie: Fehler" 1 "$RC"
check "Fertige, nicht aktive Kopie: der Grund steht in der Ausgabe" 1 "$(grep -c 'rootbridge separation on' "$T/out.txt")"
check "Fertige, nicht aktive Kopie: nichts überschrieben, keine Trennung eingeschaltet" "git 0" "$(cat "$DEST/guest/usr/bin/git") $([ -e "$FLAG" ] && echo 1 || echo 0)"
check "Fertige, nicht aktive Kopie: der Ordner bleibt offen für die Agenten (711, nicht auf 700 gesperrt)" 711 "$(stat -c %a "$DEST")"

# --- a finished copy of an earlier version (no .complete, no .building) that is not active is old as well: it is kept
rm -f "$DEST/.complete" "$DEST/.building"
run j
check "Kopie der früheren Version, nicht aktiv: Fehler, nichts überschrieben" "1 git" "$RC $(cat "$DEST/guest/usr/bin/git")"

# --- a copy that this script began and no run finished (.building) and that nobody uses is made again from the shared guest
: > "$DEST/.building"; rm -rf "$DEST/workdirs"
run j
check "Unfertige Kopie: neu gebaut" "0 newer" "$RC $(cat "$DEST/guest/usr/bin/git")"
check "Unfertige Kopie: danach fertig markiert, ohne .building" "1 0" "$([ -e "$DEST/.complete" ] && echo 1 || echo 0) $([ -e "$DEST/.building" ] && echo 1 || echo 0)"

# --- ... unless the agents' work lies in it already: then nothing is touched
cp "$FLAG" "$T/flag.new"; rm -f "$FLAG"; rm -f "$DEST/.complete"; : > "$DEST/.building"; mkdir -p "$DEST/workdirs/claude"; printf 'w' > "$DEST/workdirs/claude/f"
printf 'newest' > "$OLD/usr/bin/git"
run j
check "Unfertige Kopie mit Arbeit der Agenten: Fehler, nichts verändert" "1 newer w" "$RC $(cat "$DEST/guest/usr/bin/git") $(cat "$DEST/workdirs/claude/f")"
rm -rf "$DEST/workdirs"; rm -f "$DEST/.building"; touch "$DEST/.complete"; mkdir -p "$(dirname "$FLAG")"; cp "$T/flag.new" "$FLAG"; printf 'git' > "$OLD/usr/bin/git"

# --- an active copy of an earlier version (no markers) is kept as it is
rm -f "$DEST/.complete" "$DEST/.building"
run j
check "Aktive Kopie ohne Markierung: bleibt, Erfolg" "0 newer" "$RC $(cat "$DEST/guest/usr/bin/git")"

# --- an app that was installed again with another number: nothing changes, the reason is said
cp "$DEST/agents" "$T/agents.keep"
STUB_APPS="claude:10300 codex:10210 opencode:10211" run j
check "App mit neuer Nummer: Fehler" "1 1" "$RC $(grep -c 'hat jetzt die Nummer 10300, die Dateien des Agenten gehören der Nummer 10209' "$T/out.txt")"
check "App mit neuer Nummer: agents unverändert, Home bei der alten Nummer" "1 0" "$(cmp -s "$DEST/agents" "$T/agents.keep" && echo 1 || echo 0) $(calls 'chown 10300')"

# --- the app of an agent is gone and Android gives its number to another agent: stop; the record of the gone one is kept otherwise
grep -v '^codex ' "$DEST/agents" > "$T/agents.new" && cat "$T/agents.new" > "$DEST/agents"    # codex had no record yet
STUB_APPS="claude:10209 codex:10211" run j
check "Nummer von Android neu vergeben: Fehler" "1 1" "$RC $(grep -c 'Nummer 10211, unter der die Dateien von opencode liegen' "$T/out.txt")"
cp "$T/agents.keep" "$DEST/agents"
STUB_APPS="claude:10209 codex:10210" run j
check "App eines Agenten weg: Erfolg" 0 "$RC"
check "App eines Agenten weg: sein Eintrag bleibt in agents" "claude 10209 codex 10210 opencode 10211" "$(tr '\n' ' ' < "$DEST/agents" | sed 's/ $//')"

# --- no app is installed: nothing is built
rm -rf "$DEST"; export STUB_APPS=""; : > "$BRIDGE_DIR/audit.log"
run j
check "Keine App: Fehler" 1 "$RC"
check "Keine App: der Grund steht in der Ausgabe" 1 "$(grep -c 'Keine App der Agenten' "$T/out.txt")"
check "Keine App: nichts angelegt" 0 "$([ -e "$DEST/guest" ] && echo 1 || echo 0)"
check "Keine App: Audit mit Fehlercode" 1 "$(grep -c "SEPARATION-SETUP	1" "$BRIDGE_DIR/audit.log")"

# --- a link that points nowhere inside the copy of /.l2s stops the move
export STUB_APPS="claude:10209"; rm -rf "$DEST"
ln -s "$OLD/.l2s/.l2s.gone0001" "$OLD/usr/bin/broken-link"
run j
check "Kaputter Link: Fehler" 1 "$RC"
check "Kaputter Link: kein halber Gast bleibt" 0 "$(find "$DEST" -maxdepth 1 \( -name 'guest.part' -o -name work -o -name '.l2s-*' \) | wc -l)"
check "Kaputter Link: der Name steht in der Ausgabe" 1 "$(grep -c 'usr/bin/broken-link' "$T/out.txt")"
check "Kaputter Link: der Gast steht nicht an seinem Platz" 0 "$([ -e "$DEST/guest" ] && echo 1 || echo 0)"
rm -f "$OLD/usr/bin/broken-link"

# --- a link whose name has a line break: its second line names a link of the shared guest, which must stay what it is; the
# link itself is a link like any other, and a file in the copy afterwards
rm -rf "$DEST"
evil="$OLD/usr/bin/evil
$OLD/usr/bin/pack-link"
mkdir -p "${evil%/*}"                    # the folder "evil<line break>" holds the path of the second line
ln -s "$OLD/.l2s/.l2s.pack0001" "$evil"
run j
check "Zeilenumbruch im Namen: Erfolg" 0 "$RC"
check "Zeilenumbruch im Namen: der gemeinsame Gast ist unberührt" 1 "$([ -L "$OLD/usr/bin/pack-link" ] && [ -L "$evil" ] && echo 1 || echo 0)"
check "Zeilenumbruch im Namen: der Link ist in der Kopie eine Datei" pack-content "$(cat "${DEST}/guest${evil#"$OLD"}")"
rm -rf "$OLD/usr/bin/evil"*

# --- links in the copy that would send root out of it stop the move
export STUB_APPS="claude:10209"
for odd in root work .l2s; do
    rm -rf "$DEST"
    case $odd in
        root) mv "$OLD/root" "$OLD/root.keep"; ln -s "$T/outside" "$OLD/root" ;;
        work) mv "$OLD/root/work" "$OLD/root/work.keep"; ln -s "$T/outside" "$OLD/root/work" ;;
        .l2s) mv "$OLD/.l2s" "$OLD/.l2s.keep"; ln -s "$T/outside" "$OLD/.l2s" ;;
    esac
    mkdir -p "$T/outside"; printf 'phone' > "$T/outside/secret"
    run j
    check "Link bei $odd: Fehler" 1 "$RC"
    check "Link bei $odd: der Gast steht nicht an seinem Platz" 0 "$([ -e "$DEST/guest" ] && echo 1 || echo 0)"
    check "Link bei $odd: die Datei draußen ist unberührt" phone "$(cat "$T/outside/secret")"
    rm -f "$OLD/$odd" "$OLD/root/$odd"
    case $odd in
        root) mv "$OLD/root.keep" "$OLD/root" ;;
        work) mv "$OLD/root/work.keep" "$OLD/root/work" ;;
        .l2s) mv "$OLD/.l2s.keep" "$OLD/.l2s" ;;
    esac
done

# the protection of the files fails: the copy stays and is listed, but the run fails and says what to do (the installer sets it again)
STUB_PROTECT_RC=1 SETUP_ARGS="--yes" run ""
check "Schutz scheitert: Fehler mit Hinweis, die Liste der Agenten steht" "1 1 ja" "$RC $(grep -c 'Der Schutz der Dateien ließ sich nicht setzen' "$T/out.txt") $([ -s "$T/home/.config/termux-rootbridge/separation" ] && echo ja || echo nein)"

finish
