#!/usr/bin/env bash
# Test: the way back from the separation. `separation off` takes the agents out of the separation (the flag file), `separation work`
# copies the work folders of the agents into the shared guest, `separation remove` deletes the folder of the separation, but not while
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
for f in lib separation-end separation-ahead merge agent-home app-export apps; do cp "$ROOT/termux/lib/rootbridge-$f.sh" "$T/lib/termux-rootbridge/"; done
: > "$DEST/.complete"; printf 'claude 10209\ncodex 10210\n' > "$DEST/agents"
printf 'work-of-claude' > "$DEST/workdirs/claude/proj/file.txt"
ln -s "$T/outside/secret" "$DEST/workdirs/claude/proj/link"            # a link in the work of an agent: copied as a link, never followed
printf 'phone' > "$T/outside/secret"
printf 'mine' > "$OLD/root/work/own.txt"
mkdir -p "$OLD/tmp"; printf 'old-work' > "$DEST/work/old.txt"; mkdir -p "$DEST/share"; printf 'shared' > "$DEST/share/s.txt"
cat > "$T/stubs/su" <<'STUB'
#!/bin/bash
[ "$1" = -c ] && shift
[ -z "${STUB_ROOT:-}" ] || export PATH="$STUB_ROOT:$PATH"   # root has another number than Termux
exec sh -c "$1"
STUB
mkdir -p "$T/root-stubs"; printf '#!/bin/bash\necho 0\n' > "$T/root-stubs/id"
cat > "$T/stubs/chcon" <<'STUB'
#!/bin/bash
echo "chcon $*" >> "$STUB_LOG"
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
if [ "\$1" = -c ] && [ "\$2 \$3" = "%u $DEST" ]; then echo "\${STUB_TOP_UID:-$(id -u)}"; exit 0; fi
[ "\$*" != "-c %C $OLD/root" ] || { echo "\${STUB_LABEL:-?}"; exit 0; }
case "\$*" in "-c %u $DEST/home/claude") echo 10209; exit 0 ;; "-c %u $DEST/home/codex") echo 10210; exit 0 ;; esac
exec "$(command -v stat)" "\$@"
STUB
# proot-distro login debian --isolated -- <command>: the script takes the shared guest from GUEST_ROOT
cat > "$T/stubs/proot-distro" <<STUB
#!/bin/bash
[ "\$1 \$2 \$3 \$4" = "login debian --isolated --" ] || exit 9
[ -z "\${STUB_EXPORT_FAIL:-}" ] || exit 1
shift 4
GUEST_ROOT="$OLD" exec "\$@"
STUB
cat > "$T/stubs/lsattr" <<'STUB'
#!/bin/bash
[ "${STUB_IMMUTABLE:-0}" = 1 ] && echo "----i---------e------- $2/stuck-file"
exit 0
STUB
chmod +x "$T/bin/rootbridge" "$T/stubs/"* "$T/root-stubs/id"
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
case "$*" in "has-session "*-apt) exit 1 ;; esac      # no package update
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

# --- restore with separated agents: root looks for sessions, and none may start until the files are back
cat > "$T/lib/termux-rootbridge/rootbridge-backup.py" <<'STUB'
import os, subprocess, time
print("restore für " + os.environ["RB_SEPARATED"])
env = {k: v for k, v in os.environ.items() if k != "RB_RESTORE_PID"}
for name, e in (("fremd", env), ("eigen", dict(os.environ))):   # a session of the user, and the helper of this restore
    r = subprocess.run(["bash", os.environ["RB_SELF"], "agent-run", "gibtesnicht", "true"], env=e, capture_output=True, text=True)
    print(name + ": " + ("gesperrt" if "gerade umgezogen" in r.stderr else "frei"))
os.kill(os.getppid(), 1)   # the window is closed: rootbridge waits, and the lock stays
time.sleep(0.5)
print("Fenster zu: " + ("gesperrt" if os.path.exists(os.environ["HOME"] + "/.cache/rootbridge-separation-running") else "frei"))
STUB
restore() {   # restore, or the words after it
    [ $# -gt 0 ] || set -- restore
    env HOME="$T/home" PREFIX="$P" PATH="$T/stubs:$PATH" RB_SU="$T/stubs/su" RB_PROC_DIR="$T/proc" RB_SEPARATION_DIR="$DEST" \
        timeout 60 bash "$T/bin/rootbridge" "$@" > "$T/out.txt" 2>&1
    RC=$?
}
restore
check "restore, ein proot läuft: Fehler, nichts zurückgespielt" "1 1 0" "$RC $(grep -c 'laufen noch Sitzungen' "$T/out.txt") $(grep -c '^restore für' "$T/out.txt")"
restore backup --work
check "backup --work, ein proot läuft: Fehler, nichts gesichert" "1 1 0" "$RC $(grep -c 'laufen noch Sitzungen' "$T/out.txt") $(grep -c '^restore für' "$T/out.txt")"
# rootbridge stop: comes back when the sessions that it ended are really gone, so that a backup right after it works
( sleep 2; rm -f "$T/proc/100/comm" ) &
STUB_HAS_SESSION=0 restore stop
check "stop: wartet, bis die Sitzung zu ist" "0 0 weg" "$RC $(grep -c 'laufen noch Sitzungen' "$T/out.txt") $([ -e "$T/proc/100/comm" ] && echo da || echo weg)"
wait
restore
check "restore, keine Sitzung: läuft, mit den Agenten"   "0 1" "$RC $(grep -c '^restore für claude codex' "$T/out.txt")"
check "restore: so lange startet keine Sitzung, nur der eigene Helfer" "1 1" "$(grep -c '^fremd: gesperrt' "$T/out.txt") $(grep -c '^eigen: frei' "$T/out.txt")"
check "restore: ein geschlossenes Fenster nimmt die Sperre nicht weg" 1 "$(grep -c '^Fenster zu: gesperrt' "$T/out.txt")"
check "restore: die Sperre ist danach weg"               nein "$([ -e "$T/home/.cache/rootbridge-separation-running" ] && echo ja || echo nein)"
restore backup --chats
check "backup --chats: auch so lange startet keine Sitzung" "1 1" "$(grep -c '^fremd: gesperrt' "$T/out.txt") $(grep -c '^eigen: frei' "$T/out.txt")"

run n off
check "off, Antwort nein: nichts geändert" "0 ja" "$RC $([ -s "$CFG/separation" ] && echo ja || echo nein)"
run j off --yes --bogus
check "off, unbekannte Option: Fehler mit Aufruf, nichts geändert" "1 1 ja" "$RC $(grep -c 'separation off \[--keep-work|--take-work\] \[--yes\]' "$T/out.txt") $([ -s "$CFG/separation" ] && echo ja || echo nein)"
run j off --keep-work --take-work
check "off, --keep-work und --take-work zusammen: Fehler mit Aufruf" "1 1" "$RC $(grep -c 'Aufruf: rootbridge separation off' "$T/out.txt")"
# the setup ended after the shared guest was last changed, and the agent changed its work folder after that
sleep 1; touch "$DEST/.complete"; sleep 1; printf 'work-of-claude' > "$DEST/workdirs/claude/proj/file.txt"
# what the agents made goes back into the shared guest before they leave (the homes into /root, the work of claude into /root/work)
H="$DEST/home"; mkdir -p "$H/claude/.claude/projects/-root-work" "$H/claude/.cache" "$H/claude/.codex/packages" "$H/claude/.local/share/claude" \
    "$H/codex/.codex" "$OLD/root/.claude/projects/-root-work" "$OLD/root/.codex" "$H/claude/.claude/projects/linkdir"
printf 'old' > "$OLD/root/.claude/projects/-root-work/conv.jsonl"; touch -d '2 days ago' "$OLD/root/.claude/projects/-root-work/conv.jsonl"
printf 'new-and-longer' > "$H/claude/.claude/projects/-root-work/conv.jsonl"
printf 'fresh' > "$H/claude/.claude/projects/-root-work/new.jsonl"
printf 'from-copy' > "$H/claude/.claude/settings.json"; touch -d '3 days ago' "$H/claude/.claude/settings.json"
printf 'old-guest-is-newer' > "$OLD/root/.claude/settings.json"
printf 'same' > "$H/claude/.claude/same.txt"; printf 'same' > "$OLD/root/.claude/same.txt"
printf 'cache' > "$H/claude/.cache/c"; printf 'big' > "$H/claude/.codex/packages/big"; printf 'bin' > "$H/claude/.local/share/claude/bin"
ln -s "$T/outside/secret" "$H/claude/.claude/link"
ln -s "$T/outside" "$OLD/root/.claude/projects/linkdir"; printf 'inner' > "$H/claude/.claude/projects/linkdir/inner.txt"
printf 'db-new' > "$H/codex/.codex/state.sqlite"; printf 'wal-new' > "$H/codex/.codex/state.sqlite-wal"
printf 'db-old' > "$OLD/root/.codex/state.sqlite"; printf 'shm-old' > "$OLD/root/.codex/state.sqlite-shm"; touch -d '2 days ago' "$OLD/root/.codex/state.sqlite"
# two homes with a database of the same path: the backup holds the original set (no journal), not the first home's
mkdir -p "$H/opencode/.codex"; printf 'db-from-claude' > "$H/claude/.twice.db"; printf 'wal-of-claude' > "$H/claude/.twice.db-wal"; touch -d '1 day ago' "$H/claude/.twice.db" "$H/claude/.twice.db-wal"
printf 'db-from-codex' > "$H/codex/.twice.db"; printf 'db-original' > "$OLD/root/.twice.db"; touch -d '5 days ago' "$OLD/root/.twice.db"
printf 'same-db' > "$H/codex/.codex/other.sqlite"; printf 'same-db' > "$OLD/root/.codex/other.sqlite"; touch -d '2 days ago' "$OLD/root/.codex/other.sqlite"           # the main file is the same, only the journal here is new
printf 'wal-only' > "$H/codex/.codex/other.sqlite-wal"
mkdir -p "$H/claude/.opencode/bin" "$H/claude/.local/bin"; printf 'x' > "$H/claude/.opencode/bin/opencode"; printf 'x' > "$H/claude/.local/bin/tool"
printf 'from-claude' > "$H/claude/.git-credentials"; printf 'from-codex' > "$H/codex/.git-credentials"; printf 'original' > "$OLD/root/.git-credentials"; touch -d '4 days ago' "$OLD/root/.git-credentials"
printf 'aliases' > "$OLD/root/.gitconfig"; touch -d '4 days ago' "$OLD/root/.gitconfig"; printf 'git-of-codex' > "$H/codex/.gitconfig"; mkdir -p "$H/claude/.local/share/opencode"; printf 'reviewer' > "$H/claude/.local/share/opencode/auth.json"
mkdir -p "$OLD/root/.local/share/opencode"; printf 'opencode' > "$OLD/root/.local/share/opencode/auth.json"; touch -d '4 days ago' "$OLD/root/.local/share/opencode/auth.json"; printf 'evil' > "$H/opencode/.gitconfig-codex"
mkdir -p "$H/codex/.config/gh" "$OLD/root/.config/gh" "$H/codex/.rootbridge-vor-wiederherstellung/1/root"; printf 'defaults' > "$H/codex/.config/gh/config.yml"; printf 'gh-login' > "$H/codex/.config/gh/hosts.yml"
printf 'gh-aliases' > "$OLD/root/.config/gh/config.yml"; touch -d '4 days ago' "$OLD/root/.config/gh/config.yml"; printf 'old-key' > "$H/codex/.rootbridge-vor-wiederherstellung/1/root/id"
 mkdir -p "$H/codex/.config/git"; printf 'x' > "$H/codex/.config/git/ignore"; printf 'new-login' > "$H/codex/.config/git/credentials"
mkdir -p "$OLD/root/.config/git"; printf 'old-login' > "$OLD/root/.config/git/credentials"; touch -d '4 days ago' "$OLD/root/.config/git/credentials"
touch -d '2 days ago' "$H/claude/.git-credentials"; touch -d '1 day ago' "$H/codex/.git-credentials"
printf 'x' > "$H/claude/.bash_profile"; printf 'x' > "$H/claude/.bash_login"
printf 'my-aliases' > "$OLD/root/.bashrc"; touch -d '2 days ago' "$OLD/root/.bashrc"
mkdir -p "$DEST/guest/etc/skel"; printf 'skel-copy\n' > "$DEST/guest/etc/skel/.bashrc"   # those of the agents, made at setup: must not replace the file of the user
for a in claude codex; do printf '%s\n' skel-copy 'export PATH="$HOME/.local/bin:$HOME/.opencode/bin:$PATH"' > "$H/$a/.bashrc"; done; printf 'export OWN=codex\n' >> "$H/codex/.bashrc"
mkdir -p "$H/claude/.ssh" "$H/codex/.ssh" "$OLD/root/.ssh-codex"; printf 'of-claude' > "$H/claude/.ssh/id"; printf 'of-codex' > "$H/codex/.ssh/id"
printf 'PRIVATE KEY 1' | tee "$H/claude/.ssh/id_same" > "$H/codex/.ssh/id_same"   # a copy, from an earlier version
python3 -c 'import os, socket, sys; os.chdir(sys.argv[1]); socket.socket(socket.AF_UNIX).bind("ctl")' "$H/codex/.ssh"   # ssh was killed
printf 'earlier' > "$OLD/root/.ssh-codex/id"; touch -d '2 days ago' "$OLD/root/.ssh-codex/id"
run j off
check "off: Erfolg, die Liste der Agenten ist weg, die Kopie bleibt, die Notiz über die Kopie ist da" "0 nein ja ja" "$RC $([ -e "$CFG/separation" ] && echo ja || echo nein) $([ -d "$DEST/guest" ] && echo ja || echo nein) $([ -e "$CFG/separation-copy" ] && echo ja || echo nein)"
check "off bringt zurück: ein neueres Gespräch ersetzt das alte, ein neues kommt dazu" "new-and-longer fresh" "$(cat "$OLD/root/.claude/projects/-root-work/conv.jsonl") $(cat "$OLD/root/.claude/projects/-root-work/new.jsonl")"
BAK="$(find "$OLD/root/.rootbridge-vor-rueckfuehrung" -mindepth 1 -maxdepth 1 -type d | head -n 1)"
check "off bringt zurück: die ersetzte Datei liegt gesichert, Pfad wie im Gast" "old" "$(cat "$BAK/.claude/projects/-root-work/conv.jsonl" 2>/dev/null)"
check "off bringt zurück: eine neuere Datei im gemeinsamen Gast bleibt, eine gleiche wird nicht angefasst" "old-guest-is-newer same" "$(cat "$OLD/root/.claude/settings.json") $(cat "$OLD/root/.claude/same.txt")"
check "off bringt zurück: die SSH-Schlüssel jedes Agenten bleiben für sich, Ersetztes ist gesichert" "of-claude of-codex earlier" \
    "$(cat "$OLD/root/.ssh/id") $(cat "$OLD/root/.ssh-codex/id") $(cat "$BAK/.ssh-codex/id")"
check "off: eine Kopie von Claudes Schlüssel kommt nicht als Schlüssel von Codex mit" "ja nein" \
    "$([ -e "$OLD/root/.ssh/id_same" ] && echo ja || echo nein) $([ -e "$OLD/root/.ssh-codex/id_same" ] && echo ja || echo nein)"
check "off bringt zurück: Zwischenspeicher und Programme kommen nicht mit" "nein nein nein" "$([ -e "$OLD/root/.cache/c" ] && echo ja || echo nein) $([ -e "$OLD/root/.codex/packages/big" ] && echo ja || echo nein) $([ -e "$OLD/root/.local/share/claude/bin" ] && echo ja || echo nein)"
check "off bringt zurück: ein Link im Home wird nicht kopiert" "nein" "$([ -e "$OLD/root/.claude/link" ] || [ -L "$OLD/root/.claude/link" ] && echo ja || echo nein)"
check "off bringt zurück: ein Link im gemeinsamen Gast wird nicht gefolgt (nichts landet dahinter)" "nein" "$([ -e "$T/outside/inner.txt" ] && echo ja || echo nein)"
check "off bringt zurück: die Datenbank kommt mit ihrem Journal, das alte Journal ist weg und gesichert" "db-new wal-new nein shm-old" \
    "$(cat "$OLD/root/.codex/state.sqlite") $(cat "$OLD/root/.codex/state.sqlite-wal") $([ -e "$OLD/root/.codex/state.sqlite-shm" ] && echo ja || echo nein) $(cat "$BAK/.codex/state.sqlite-shm" 2>/dev/null)"
check "off bringt zurück: zwei Homes, dieselbe Datenbank: die Sicherung hat das Original ohne fremdes Journal" "db-from-codex db-original nein" \
    "$(cat "$OLD/root/.twice.db") $(cat "$BAK/.twice.db") $([ -e "$BAK/.twice.db-wal" ] && echo ja || echo nein)"
check "off bringt zurück: ein neues Journal bei gleicher Datenbank kommt mit" "same-db wal-only" "$(cat "$OLD/root/.codex/other.sqlite") $(cat "$OLD/root/.codex/other.sqlite-wal")"
check "off bringt zurück: die Startdatei der Shell (.bashrc) wird nicht ersetzt" "my-aliases" "$(cat "$OLD/root/.bashrc")"
check "off bringt zurück: eine geänderte Startdatei der Shell liegt daneben (ohne die PATH-Zeile), eine unveränderte nicht" "skel-copy export OWN=codex nein" \
    "$(tr '\n' ' ' < "$OLD/root/.bashrc-codex")$([ -e "$OLD/root/.bashrc-claude" ] && echo ja || echo nein)"
check "off bringt zurück: kein Zwischenstand einer Datenbank bleibt liegen" "0" "$(find "$OLD/root/.codex" -name '*.sqlite*.??????' | wc -l)"
check "off bringt zurück: die Arbeit von claude liegt in /root/work, der bisherige Ordner ganz in der Sicherung" "work-of-claude mine nein" \
    "$(cat "$OLD/root/work/proj/file.txt") $(cat "$BAK/work/own.txt") $([ -e "$OLD/root/work/own.txt" ] && echo ja || echo nein)"
check "off bringt zurück: programme der Agenten (.opencode/bin, .local/bin) kommen nicht mit" "nein nein" "$([ -e "$OLD/root/.opencode/bin/opencode" ] && echo ja || echo nein) $([ -e "$OLD/root/.local/bin/tool" ] && echo ja || echo nein)"
check "off bringt zurück: zwei Homes mit derselben Datei: die neuere gewinnt, die Sicherung hat das Original" "from-codex original" "$(cat "$OLD/root/.git-credentials") $(cat "$BAK/.git-credentials")"
check "off bringt zurück: die Git-Einstellungen bleiben, die von Codex liegen daneben" "aliases git-of-codex x" \
    "$(cat "$OLD/root/.gitconfig") $(cat "$OLD/root/.gitconfig-codex") $(cat "$OLD/root/.config/git-codex/ignore")"
check "off bringt zurück: der neuere Git-Login kommt an seinen üblichen Platz" "new-login nein" \
    "$(cat "$OLD/root/.config/git/credentials") $([ -e "$OLD/root/.config/git-codex/credentials" ] && echo ja || echo nein)"
check "off bringt zurück: die Anmeldung von Claudes Prüfer OpenCode liegt neben der von OpenCode" "opencode reviewer" \
    "$(cat "$OLD/root/.local/share/opencode/auth.json") $(cat "$OLD/root/.local/share/claude-reviewer/opencode/auth.json")"
check "off bringt zurück: von gh kommt nur der Login eines Agenten, die Einstellungen bleiben" "gh-aliases gh-login" \
    "$(cat "$OLD/root/.config/gh/config.yml") $(cat "$OLD/root/.config/gh/hosts.yml")"
check "off bringt zurück: was eine Wiederherstellung ersetzt hat, bleibt im Home des Agenten" "nein" \
    "$([ -e "$OLD/root/.rootbridge-vor-wiederherstellung" ] && echo ja || echo nein)"
check "off bringt zurück: kein Zwischenordner bleibt liegen" 0 "$(find "$DEST" -maxdepth 1 -name '.back-own.*' | wc -l)"
check "off bringt zurück: die Sicherung gehört dem Benutzer von Termux" "ja" "$(grep -q "^chown -hR $(id -u):$(id -g) $BAK$" "$STUB_LOG" && echo ja || echo nein)"
check "off bringt zurück: der gemeinsame Ordner und die Ordner der anderen Agenten bleiben in der Kopie (dafür ist work)" "nein nein" \
    "$([ -e "$OLD/root/share-from-separation" ] && echo ja || echo nein) $([ -e "$OLD/root/work-from-claude/proj" ] && echo ja || echo nein)"
check "off bringt zurück: dem Benutzer von Termux übereignet" "ja" "$(grep -q "^chown $(id -u):$(id -g) .*conv.jsonl" "$STUB_LOG" && echo ja || echo nein)"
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
# both sides changed the work since: nothing is done, the agents stay separated
sleep 1; printf 'old-guest' > "$OLD/root/work/changed-there.txt"; printf 'agent' > "$DEST/workdirs/claude/proj/changed-here.txt"
# put back from an archive: the modification times are old, only the time of the change is new
touch -d '9 days ago' "$OLD/root/work/changed-there.txt" "$OLD/root/work"
printf 'probe' > "$H/claude/.claude/conflict-probe.txt"
run j off
check "off, Arbeit auf beiden Seiten geändert: auch die Homes sind nicht angefasst (erst prüfen, dann schreiben)" "nein" "$([ -e "$OLD/root/.claude/conflict-probe.txt" ] && echo ja || echo nein)"
check "off, Arbeit auf beiden Seiten geändert: Fehler, nichts getan, die Liste bleibt" "1 nein ja" "$RC $([ -e "$OLD/root/work/proj/changed-here.txt" ] && echo ja || echo nein) $([ -s "$CFG/separation" ] && echo ja || echo nein)"
check "off, Arbeit auf beiden Seiten geändert: der Grund steht in der Ausgabe" "1" "$(grep -c 'hat sich geändert' "$T/out.txt")"
ref_before=$(stat -c %Y "$DEST/.back-done" 2>/dev/null || echo none)
run n off --keep-work --yes
check "off --keep-work: die Bezugszeit rückt nicht vor (die nächste Änderung in der Kopie ist wieder ein Konflikt)" "$ref_before" "$(stat -c %Y "$DEST/.back-done" 2>/dev/null || echo none)"
check "off --keep-work (nach dem Abgleichen von Hand): Erfolg, /root/work bleibt, die Liste ist weg" "0 old-guest nein" "$RC $(cat "$OLD/root/work/changed-there.txt") $([ -e "$CFG/separation" ] && echo ja || echo nein)"
# nothing changed since the user's decision: going on and off again is no conflict (the folder of the agent counts from the decision)
printf 'SEPARATION=on\n' >> "$CFG/config"
sleep 1; run j on
check "on: SEPARATION=on in der Konfiguration (einmal), die übrigen Zeilen bleiben" "1 DISTRO=debian" "$(grep -c '^SEPARATION=on$' "$CFG/config") $(grep '^DISTRO=' "$CFG/config")"
run j off
check "off nach --keep-work, nichts geändert: Erfolg, kein erneuter Konflikt" "0 1" "$RC $(grep -c 'seit dem letzten Mal unverändert' "$T/out.txt")"
check "off: SEPARATION=off in der Konfiguration (ein Installer-Lauf richtet sie nicht wieder ein), die übrigen Zeilen bleiben" "SEPARATION=off DISTRO=debian" "$(grep '^SEPARATION=' "$CFG/config") $(grep '^DISTRO=' "$CFG/config")"
run j on
rm -f "$OLD/root/work/changed-there.txt"; sleep 1; rm -f "$DEST/.back-keep"; : > "$DEST/.back-done"; : > "$DEST/.back-seen"; sleep 1
printf 'agent' > "$DEST/workdirs/claude/proj/changed-here.txt"
mv "$OLD/root" "$OLD/root.real"; mkdir -p "$OLD/root"; ln -s "$T/outside" "$OLD/root/work"; touch "$DEST/workdirs/claude/proj/changed-here.txt"
run j off
check "off, /root/work im gemeinsamen Gast ist ein Link: Fehler, nichts dahinter geschrieben" "1 nein" "$RC $([ -e "$T/outside/proj" ] && echo ja || echo nein)"
rm -rf "$OLD/root"; mv "$OLD/root.real" "$OLD/root"
run j off
check "off danach wieder: Erfolg (der weitere Test geht von aus aus)" "0 nein" "$RC $([ -e "$CFG/separation" ] && echo ja || echo nein)"
check "off, danach: die Arbeit von claude (geändert in der Kopie) liegt in /root/work, die vom gemeinsamen Gast ist in der Sicherung" "agent" "$(cat "$OLD/root/work/proj/changed-here.txt")"
run j on; run j off
check "off, nochmal ohne Änderung (in derselben Sekunde): nichts Neues, nichts gesichert, die Arbeit unverändert gemeldet" "1 1" "$(grep -c 'zurück: 0 Dateien übernommen, 0 ältere' "$T/out.txt") $(grep -c 'seit dem letzten Mal unverändert' "$T/out.txt")" || cat "$T/out.txt"
# only the shared guest changed the work: it stays, and the reference does not move (a later change of the agent is a conflict)
before=$(stat -c %Y "$DEST/.back-done"); sleep 1; run j on; printf 'only-here' > "$OLD/root/work/only-old.txt"; run j off
check "off, nur der gemeinsame Gast hat die Arbeit geändert: sie bleibt, die Bezugszeit rückt nicht vor" "0 only-here $before" "$RC $(cat "$OLD/root/work/only-old.txt") $(stat -c %Y "$DEST/.back-done")"
check "off, Sicherungsordner gehört dem Benutzer von Termux (auch der darüber)" "ja" "$(grep -q "^chown $(id -u):$(id -g) .*\.rootbridge-vor-rueckfuehrung$" "$STUB_LOG" && echo ja || echo nein)"
# Claude has not taken the work over yet (no folder of its own): nothing is compared, the reference stays
mv "$DEST/workdirs/claude" "$DEST/workdirs/claude.away"
before=$(stat -c %Y "$DEST/.back-done"); sleep 1; run j on; run j off
check "off, Claude hat die Arbeit noch nicht übernommen: Erfolg, die Bezugszeit rückt nicht vor" "0 $before" "$RC $(stat -c %Y "$DEST/.back-done")"
mv "$DEST/workdirs/claude.away" "$DEST/workdirs/claude"
check "off bringt zurück: .bash_profile und .bash_login kommen nicht mit" "nein nein" "$([ -e "$OLD/root/.bash_profile" ] && echo ja || echo nein) $([ -e "$OLD/root/.bash_login" ] && echo ja || echo nein)"
# the user kept /root/work without editing it: a later change of the agent is a conflict, not a replacement; --take-work decides the other way
sleep 1; run j on; sleep 1; run j off --keep-work; sleep 1; run j on; sleep 1
printf 'later2' > "$DEST/workdirs/claude/proj/later2.txt"
mv "$DEST/.back-seen" "$DEST/.back-keep"; touch -d '1 minute ago' "$DEST/.back-keep"; : > "$DEST/.back-seen"; touch -d '1 minute ago' "$DEST/.back-seen"     # as an earlier version left it, whose on brought nothing along
run j off
check "off nach --keep-work (/root/work nicht geändert), der Agent ändert danach: Konflikt, nichts ersetzt" "1 nein ja" "$RC $([ -e "$OLD/root/work/proj/later2.txt" ] && echo ja || echo nein) $([ -e "$DEST/.back-keep" ] && echo ja || echo nein)"
run j off --take-work
check "off --take-work: Erfolg, die Arbeit des Agenten liegt in /root/work, die Entscheidung ist weg" "0 later2 nein" "$RC $(cat "$OLD/root/work/proj/later2.txt") $([ -e "$DEST/.back-keep" ] && echo ja || echo nein)"

# the app of Claude recorded, so PulseAudio had to leave the microphone alone: it gets it back with the way back
run j on; mkdir -p "$T/home/.cache"; : > "$T/home/.cache/rootbridge-app-microphone"; echo VOICE=on >> "$CFG/config"
printf '#!/bin/bash\nexit 0\n' > "$T/stubs/pulseaudio"
cat > "$T/stubs/pactl" <<'STUB'
#!/bin/bash
# the source can be loaded only with the permission of Android
case "$*" in
    "load-module module-sles-source") [ -n "${STUB_MIC:-}" ] && : > "$STUB_LOG.source" ;;
    "list short sources") [ ! -e "$STUB_LOG.source" ] || echo "1 OpenSL_ES_source" ;;
esac
STUB
chmod +x "$T/stubs/pulseaudio" "$T/stubs/pactl"
STUB_MIC=1 run j off
check "off: PulseAudio bekommt das Mikrofon zurück" "0 ja 0" "$RC $([ -e "$STUB_LOG.source" ] && echo ja || echo nein) $(grep -c 'Mikrofon fehlt' "$T/out.txt")"
run j on; rm "$STUB_LOG.source"; : > "$T/home/.cache/rootbridge-app-microphone"
run j off
check "off, Termux darf nicht aufnehmen: Erfolg, mit Hinweis" "0 1" "$RC $(grep -c 'Mikrofon fehlt Termux noch: rootbridge voice grant' "$T/out.txt")"
rm "$T/stubs/pulseaudio" "$T/stubs/pactl"; sed -i '/^VOICE=on$/d' "$CFG/config"

# a link in place of the reviewer's login is not followed (root would copy what it points to)
login="$OLD/root/.local/share/claude-reviewer/opencode/auth.json"
rm -f "$login" "$DEST/home/claude/.local/share/opencode/auth.json"
printf 'secret' > "$T/outside/login"; ln -s "$T/outside/login" "$DEST/home/claude/.local/share/opencode/auth.json"; run j on; run j off
check "off, ein Link statt der Anmeldung des Prüfers: nicht gefolgt" "0 nein" "$RC $([ -e "$login" ] && echo ja || echo nein)"
rm -f "$DEST/home/claude/.local/share/opencode/auth.json"
# OpenCode itself has settings, but no login: what is Claude's reviewer's stays in its own folders
rm -f "$OLD/root/.local/share/opencode/auth.json"; mkdir -p "$OLD/root/.config/opencode" "$DEST/home/claude/.config/opencode" "$DEST/home/opencode/.local/share/claude-reviewer/opencode"
printf 'settings' > "$OLD/root/.config/opencode/opencode.json"; printf 'evil' > "$DEST/home/opencode/.local/share/claude-reviewer/opencode/evil"
sleep 1; printf 'reviewer2' > "$DEST/home/claude/.local/share/opencode/auth.json"; printf 'of-the-reviewer' > "$DEST/home/claude/.config/opencode/opencode.json"
run j on; run j off
check "off: Anmeldung und Einstellungen des Prüfers liegen für sich, OpenCode behält seine" "reviewer2 of-the-reviewer settings nein" \
    "$(cat "$login") $(cat "$OLD/root/.config/claude-reviewer/opencode/opencode.json") $(cat "$OLD/root/.config/opencode/opencode.json") $([ -e "$OLD/root/.local/share/opencode/auth.json" ] && echo ja || echo nein)"
check "off: ein anderer Agent legt dem Prüfer nichts in seine Ordner" "nein" "$([ -e "${login%/*}/evil" ] && echo ja || echo nein)"

# a linked .config in a home: the keys come all the same, what lies behind the link is named and stays
mv "$DEST/home/codex/.config" "$DEST/home/codex/elsewhere"; ln -s elsewhere "$DEST/home/codex/.config"; sleep 1; printf 'newer-key' > "$DEST/home/codex/.ssh/id"
run j on; run j off
check "off, .config von Codex ist ein Link: die SSH-Schlüssel kommen trotzdem, das andere wird genannt" "newer-key 1" \
    "$(cat "$OLD/root/.ssh-codex/id") $(grep -c 'bleibt im Home von codex: .config/git' "$T/out.txt")"

# --- on brings along what was made in the shared guest since
: > "$DEST/home/.filled-claude"; : > "$DEST/home/.filled-codex"
printf '#!/bin/bash\ncase "$*" in *agent.claude*) echo "package:dev.epaper.rootbridge.agent.claude uid:10209" ;; *agent.codex*) echo "package:dev.epaper.rootbridge.agent.codex uid:10210" ;; esac\n' > "$T/stubs/pm"
rm -f "$H/codex/.config"; mv "$H/codex/elsewhere" "$H/codex/.config"
W="$DEST/workdirs/claude"; S="$OLD/root"; LOGIN=.config/gh/hosts.yml
sleep 1
printf 'said-in-the-shared-guest' > "$S/.claude/projects/-root-work/conv.jsonl"; printf 'talk-of-codex' > "$S/.codex/talk.jsonl"
printf 'login-of-the-shared-guest' > "$S/.codex/auth.json"; printf 'login-of-its-own' > "$H/codex/.codex/auth.json"; touch -d '1 hour ago' "$H/codex/.codex/auth.json"
printf 'github.com:\n    git_protocol: ssh\n' > "$S/$LOGIN"; mkdir -p "$S/.codex/packages" "$S/.claude/cache"; printf 'x' > "$S/.codex/packages/new"; printf 'x' > "$S/.claude/cache/new"
printf 'reviewer-login-of-the-shared-guest' > "$login"; printf 'git-of-the-user' > "$S/.gitconfig"; rm -f "$H/codex/.ssh/id" "$H/codex/.ssh/id_same"
printf 'newer-in-the-home' > "$H/claude/.claude/mine.txt"; printf 'older' > "$S/.claude/mine.txt"; touch -d '1 hour ago' "$S/.claude/mine.txt"
ln -sfn "$T/outside" "$H/claude/.claude/way"; mkdir -p "$S/.claude/way"; printf 'x' > "$S/.claude/way/inner2.txt"      # a link in the home is not followed
printf 'made-there' > "$S/work/there.txt"; ln -s there.txt "$S/work/a-link"; printf 'x' > "$S/work/.hidden"; rm -f "$S/work/proj/changed-here.txt"
STUB_EXPORT_FAIL=1 run j on
check "on, der gemeinsame Gast gibt nicht alles heraus: Fehler, nicht getrennt, nichts geändert, kein Rest" "1 nein nein 0" \
    "$RC $([ -e "$CFG/separation" ] && echo ja || echo nein) $([ -e "$W/there.txt" ] && echo ja || echo nein) $(find "$T/home/.cache" -name 'rootbridge-hinweg*' | wc -l)"
run j on
AB="$(find "$H/claude/.rootbridge-vor-hinweg" -mindepth 1 -maxdepth 1 -type d 2>/dev/null | tail -n 1)"
check "on bringt mit: das Gespräch jedes Agenten kommt in sein Home, das ersetzte ist gesichert" "0 said-in-the-shared-guest talk-of-codex new-and-longer nein" \
    "$RC $(cat "$H/claude/.claude/projects/-root-work/conv.jsonl") $(cat "$H/codex/.codex/talk.jsonl") $(cat "$AB/.claude/projects/-root-work/conv.jsonl") $([ -e "$H/claude/.codex/talk.jsonl" ] && echo ja || echo nein)"
check "on bringt mit: was im Home neuer ist, bleibt" newer-in-the-home "$(cat "$H/claude/.claude/mine.txt")"
check "on: Codex behält seine Anmeldung und seine Git-Einstellungen" "login-of-its-own git-of-codex" "$(cat "$H/codex/.codex/auth.json") $(cat "$H/codex/.gitconfig")"
check "on: der Login von GitHub kommt mit, ohne SSH-Schlüssel über https" "git_protocol: https git_protocol: ssh" "$(tail -n 1 "$H/codex/$LOGIN" | sed 's/^ *//') $(tail -n 1 "$H/claude/$LOGIN" | sed 's/^ *//')"
check "on: die Anmeldung von Claudes Prüfer OpenCode kommt an ihren Platz, nur bei Claude" "reviewer-login-of-the-shared-guest nein nein" \
    "$(cat "$H/claude/.local/share/opencode/auth.json") $([ -e "$H/claude/.local/share/claude-reviewer" ] && echo ja || echo nein) $([ -e "$H/codex/.local/share/opencode" ] && echo ja || echo nein)"
check "on: Programme und Zwischenspeicher kommen nicht mit" "nein nein" "$([ -e "$H/codex/.codex/packages/new" ] && echo ja || echo nein) $([ -e "$H/claude/.claude/cache/new" ] && echo ja || echo nein)"
check "on: ein Link im Home wird nicht gefolgt" nein "$([ -e "$T/outside/inner2.txt" ] && echo ja || echo nein)"
check "on: der Arbeitsordner ist der aus dem gemeinsamen Gast, mit Links und versteckten Dateien, der bisherige ist gesichert" "made-there there.txt ja nein agent" \
    "$(cat "$W/there.txt") $(readlink "$W/a-link") $([ -e "$W/.hidden" ] && echo ja || echo nein) $([ -e "$W/proj/changed-here.txt" ] && echo ja || echo nein) $(cat "$AB/work/proj/changed-here.txt")"
check "on: die Dateien gehören dem Agenten" "ja ja" "$(grep -q '^chown 10209:10209 .*conv.jsonl' "$STUB_LOG" && echo ja || echo nein) $(grep -q '^chown 10210:10210 .*talk.jsonl' "$STUB_LOG" && echo ja || echo nein)"
check "on: kein Zwischenordner bleibt" "0 0" "$(find "$DEST" "$H/claude" -maxdepth 1 \( -name '.back-merge*' -o -name '.back-new' -o -name '.work-hinweg*' \) | wc -l) $(find "$T/home/.cache" -name 'rootbridge-hinweg*' | wc -l)"
run j off; run j on
check "off und on ohne Änderung: nichts übernommen, der Arbeitsordner unverändert" "0 2 1" "$RC $(grep -c ': 0 Dateien übernommen, 0 ältere' "$T/out.txt") $(grep -c '/root/work im gemeinsamen Gast ist seit dem letzten Mal unverändert' "$T/out.txt")"
check "off nimmt die Sicherung des Hinwegs nicht mit" nein "$([ -e "$S/.rootbridge-vor-hinweg" ] && echo ja || echo nein)"
# both sides changed the work: on does nothing until the user decides
run j off; sleep 1; printf 'there2' > "$S/work/there2.txt"; printf 'here2' > "$W/here2.txt"; printf 'probe2' > "$S/.claude/probe2.txt"
run j on
check "on, Arbeit auf beiden Seiten geändert: Fehler mit den beiden Wegen, nichts angefasst" "1 1 nein nein" \
    "$RC $(grep -c 'on --take-work.*on --keep-work' "$T/out.txt") $([ -e "$CFG/separation" ] && echo ja || echo nein) $([ -e "$H/claude/.claude/probe2.txt" ] && echo ja || echo nein)"
run n on --keep-work --yes
check "on --keep-work: der Arbeitsordner bleibt, die Gespräche kommen mit" "0 here2 nein probe2" "$RC $(cat "$W/here2.txt") $([ -e "$W/there2.txt" ] && echo ja || echo nein) $(cat "$H/claude/.claude/probe2.txt")"
run j off
check "off danach: die behaltene Arbeit gilt, ohne neuen Konflikt" "0 here2 nein" "$RC $(cat "$S/work/here2.txt") $([ -e "$S/work/there2.txt" ] && echo ja || echo nein)"
sleep 1; printf 'there3' > "$S/work/there3.txt"; printf 'here3' > "$W/here3.txt"
run n on --take-work --yes
check "on --take-work: der Ordner aus dem gemeinsamen Gast ersetzt ihn" "0 there3 nein" "$RC $(cat "$W/there3.txt") $([ -e "$W/here3.txt" ] && echo ja || echo nein)"
# what the agent has newer stays word for word, and an empty folder of the shared guest counts when the user says so
printf 'github.com:\n    user: own\n    git_protocol: ssh\n' > "$H/codex/$LOGIN"; touch -d '+1 minute' "$H/codex/$LOGIN"
run j off; mv "$S/work" "$S/work.full"; mkdir "$S/work"; touch -d '1 hour ago' "$S/$LOGIN"; run j on --take-work
check "on: ein neuerer GitHub-Login des Agenten bleibt, wie er ist" "git_protocol: ssh" "$(tail -n 1 "$H/codex/$LOGIN" | sed 's/^ *//')"
check "on --take-work, /root/work ist leer: auch das gilt, der bisherige ist gesichert" "0 nein there3" \
    "$RC $([ -e "$W/there3.txt" ] && echo ja || echo nein) $(cat "$H"/claude/.rootbridge-vor-hinweg/*/work/there3.txt | tail -n 1)"
run j off; rmdir "$S/work"; mv "$S/work.full" "$S/work"; run j on --take-work
# off --keep-work: /root/work of the shared guest counts, on takes it
sleep 1; printf 'here4' > "$W/here4.txt"; run j off --keep-work; run j on
check "on nach off --keep-work: /root/work gilt, ohne Konflikt" "0 there3 nein" "$RC $(cat "$W/there3.txt") $([ -e "$W/here4.txt" ] && echo ja || echo nein)"
# an agent that never ran separated: its first start takes the home from the copy of the guest, so that is brought up to date
FT="$DEST/guest/root"; mkdir -p "$FT"
rm "$DEST/home/.filled-codex"; run j off; sleep 1; printf 'later' > "$S/.codex/later.jsonl"; run j on
check "on, Codex lief noch nie getrennt: das Neue liegt dort, wo der erste Start es holt" "0 later nein" "$RC $(cat "$FT/.codex/later.jsonl") $([ -e "$H/codex/.codex/later.jsonl" ] && echo ja || echo nein)"
run j off; rm "$DEST/home/.filled-claude"; mv "$W" "$W.away"; mv "$DEST/work" "$DEST/work.away"; mkdir "$DEST/work"; printf 'of-the-setup' > "$DEST/work/setup.txt"
sleep 1; printf 'before-the-first-start' > "$S/work/first.txt"; run j on
check "on, Claude lief noch nie getrennt: auch die Arbeit liegt dort, ohne Konflikt" "0 before-the-first-start nein" \
    "$RC $(cat "$DEST/work/first.txt") $([ -e "$DEST/work/setup.txt" ] && echo ja || echo nein)"
check "on, Claude lief noch nie getrennt: die Sicherung liegt für seinen ersten Start bereit" of-the-setup "$(cat "$FT"/.rootbridge-vor-hinweg-claude/*/work/setup.txt)"
run j off; rm -r "$DEST/work"; mv "$DEST/work.away" "$DEST/work"; mv "$W.away" "$W"; : > "$DEST/home/.filled-claude"; : > "$DEST/home/.filled-codex"; run j on --take-work
# the app of Claude is not there: its work folder is not marked as brought over
run j off; sleep 1; printf 'there4' > "$S/work/there4.txt"; cp "$T/stubs/pm" "$T/pm.both"; before=$(stat -c %Y "$DEST/.back-done")
printf '#!/bin/bash\ncase "$*" in *agent.codex*) echo "package:dev.epaper.rootbridge.agent.codex uid:10210" ;; esac\n' > "$T/stubs/pm"; run j on
check "on, die App von Claude fehlt: ihr Arbeitsordner gilt nicht als abgeglichen" "0 nein $before" "$RC $([ -e "$W/there4.txt" ] && echo ja || echo nein) $(stat -c %Y "$DEST/.back-done")"
cp "$T/pm.both" "$T/stubs/pm"; rm "$CFG/separation"
# a run that was killed while the work folder was being replaced: the next one does it again, and the half folder never counts
rm "$W/there3.txt"; : > "$DEST/.ahead-half"
run j on --keep-work
check "on --keep-work nach einem Abbruch mitten im Ersetzen: abgelehnt" "1 1" "$RC $(grep -c 'nicht fertig ersetzt' "$T/out.txt")"
run j on
check "on nach einem Abbruch mitten im Ersetzen: kein Konflikt, der Ordner ist ganz da" "0 there3 there4 nein" \
    "$RC $(cat "$W/there3.txt") $(cat "$W/there4.txt") $([ -e "$DEST/.ahead-half" ] && echo ja || echo nein)"
# an agent that made nothing in the shared guest at all
run j off; mkdir "$T/away"; for x in .codex .git-credentials .config; do mv "$S/$x" "$T/away/"; done
run j on
check "on, Codex hat im gemeinsamen Gast gar nichts: Erfolg" "0 1" "$RC $(grep -c 'codex: 0 Dateien übernommen' "$T/out.txt")"
run j off; for x in .codex .git-credentials .config; do rm -rf "${S:?}/$x"; mv "$T/away/$x" "$S/"; done; run j on --take-work
# the work folder cannot be put in its place: it is as before
run j off; sleep 1; printf 'there5' > "$S/work/there5.txt"; mkdir -p "$T/mvstub"
printf '#!/bin/bash\ncase "$1" in */.work-hinweg*/new/there5.txt) exit 1 ;; esac\nexec "%s" "$@"\n' "$(command -v mv)" > "$T/mvstub/mv"; chmod +x "$T/mvstub/mv"
PATH="$T/mvstub:$PATH" run j on
check "on, der neue Arbeitsordner lässt sich nicht hinlegen: Fehler, er ist wie vorher, nicht getrennt" "1 there3 nein nein" \
    "$RC $(cat "$W/there3.txt") $([ -e "$W/there5.txt" ] && echo ja || echo nein) $([ -e "$CFG/separation" ] && echo ja || echo nein)"
check "... gilt nicht als halb ersetzt, die interne Meldung bleibt weg" "nein 0" "$([ -e "$DEST/.ahead-half" ] && echo ja || echo nein) $(grep -c 'work whole' "$T/out.txt")"
: > "$DEST/.ahead-half"; PATH="$T/mvstub:$PATH" run j on
check "... aber wenn schon ein früherer Lauf mittendrin abbrach, bleibt es dabei" "1 ja" "$RC $([ -e "$DEST/.ahead-half" ] && echo ja || echo nein)"
rm "$DEST/.ahead-half"; run j on --keep-work
check "... danach geht auch --keep-work" "0 nein" "$RC $([ -e "$W/there5.txt" ] && echo ja || echo nein)"
run j off --keep-work; run j on --take-work; run j off

# --- as root: Android lets Termux read a link only with the label of Termux, and what root makes has another one
LABEL=u:object_r:app_data_file:s0:c0,c257,c512,c768
as_root() { STUB_ROOT="$T/root-stubs" STUB_TOP_UID=0 STUB_LABEL="$LABEL" run "$@"; }
labels() { grep -c "^chcon $1$" "$STUB_LOG"; }
: > "$STUB_LOG"; run j on; run j off --take-work
check "off ohne Root: Termux legt alles selbst an, kein Etikett wird gesetzt" "0 0" "$RC $(labels '.*')"
as_root j on; printf 'x' > "$W/for-the-label.txt"; ln -sfn there.txt "$W/a-link"; : > "$STUB_LOG"
as_root j off --take-work
check "off mit Root: die Arbeit bekommt das Etikett des gemeinsamen Gastes, bevor sie an ihren Platz kommt" "0 1 ja" \
    "$RC $(labels "-hR $LABEL $S/.work-zurueck\.[^/]*" ) $([ -L "$S/work/a-link" ] && echo ja || echo nein)"
sleep 1; printf 'x' > "$S/work/from-there.txt"; : > "$STUB_LOG"
as_root j on
check "on mit Root: Links, die ein früherer Rückweg gesperrt hat, bekommen vorher das Etikett; nur die Links" "0 1 ja" \
    "$RC $(grep "^chcon " "$STUB_LOG" | grep -c "^chcon -h $LABEL .*$S/work/a-link") $(grep -q '^chcon.*from-there' "$STUB_LOG" && echo nein || echo ja)"
: > "$STUB_LOG"; as_root j off; as_root j on
check "on mit Root, /root/work unverändert: an den Links wird nichts gesetzt (es wäre eine Änderung)" "0 0" "$RC $(labels "-h .*")"
STUB_LABEL='?' STUB_ROOT="$T/root-stubs" STUB_TOP_UID=0 run j off --take-work
check "off mit Root, kein Etikett zu lesen: ohne chcon weiter" "0 0" "$RC $(labels '-hR ? .*')"

# --- work: the work of the agent goes into the shared guest, owned by Termux; the empty folder of codex is skipped; nothing overwritten
as_root j work
check "work: Erfolg" 0 "$RC"
check "work mit Root: jeder der drei Ordner bekommt das Etikett des gemeinsamen Gastes" 3 "$(labels "-hR $LABEL .*separation-export\.[^/]*/x")"
check "work: ein vorhandener Ordner mit dem Namen .part wird nicht angefasst, kein Zwischenordner bleibt" "keep 0" "$(cat "$OLD/root/work-from-claude.part/f") $(find "$OLD/root" -maxdepth 1 -name '.separation-export*' | wc -l)"
check "work: die Arbeit von claude liegt im gemeinsamen Gast" "work-of-claude" "$(cat "$OLD/root/work-from-claude/proj/file.txt" 2>/dev/null)"
check "work: ein Link bleibt ein Link (nicht gefolgt)" "ja" "$([ -L "$OLD/root/work-from-claude/proj/link" ] && echo ja || echo nein)"
check "work: der leere Ordner von codex wird nicht kopiert, die gesicherte eigene Datei bleibt" "nein mine" "$([ -e "$OLD/root/work-from-codex" ] && echo ja || echo nein) $(cat "$BAK/work/own.txt")"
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
find "$DEST/workdirs/claude" -mindepth 1 -delete; rm "$DEST/work/old.txt"
run j remove
check "remove, nur in der Sicherung des Hinwegs liegt noch Arbeit: Fehler, nichts gelöscht" "1 ja 1" "$RC $([ -d "$DEST" ] && echo ja || echo nein) $(grep -c 'die separation on ersetzt hat' "$T/out.txt")"
rm -r "$DEST"/home/claude/.rootbridge-vor-hinweg "$DEST"/guest/root/.rootbridge-vor-hinweg-*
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
check "remove: die Arbeit im gemeinsamen Gast und das Telefon bleiben unberührt" "work-of-claude phone" "$(cat "$OLD/root/work-from-claude/proj/file.txt") $(cat "$T/outside/secret")"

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

# --- on Android root uses only the tools of Android, never the programs of Termux in its PATH
mkdir -p "$T/android" "$DEST/guest"; : > "$DEST/.complete"
sed "s|/system/bin|$T/android|g" "$ROOT/termux/lib/rootbridge-separation-end.sh" > "$T/end.sh"
printf '#!/bin/sh\necho termux >> "%s/used"\nexec "%s" "$@"\n' "$T" "$(command -v stat)" > "$T/stubs/stat"
tools_of() {   # tools_of <uid>: whose tools the script takes under this user number
    printf '#!/bin/sh\necho %s\n' "$1" > "$T/android/id"; chmod +x "$T/android/id"; rm -f "$T/used"
    printf '%s\n' "$DEST" "$T/proc" check | PATH="$T/stubs:$PATH" sh "$T/end.sh" > /dev/null 2>&1
    [ -e "$T/used" ] && echo termux || echo android
}
check "Die Werkzeuge: als Root nur die von Android, sonst die von Termux" "android termux" "$(tools_of 0) $(tools_of 1000)"

# --- unknown word
run j frob
check "unbekanntes Wort: Fehler mit Aufruf" "1 1" "$RC $(grep -c 'setup \[--yes\]|off|on|work|remove' "$T/out.txt")"

finish
