#!/usr/bin/env bash
# Test: `rootbridge agents-renew`: the current app of an agent takes the place of the installed one, and the files of the agent go to the
# new user number. Nothing real is touched: a small fake Android (stub su / pm / cmd) installs, removes and numbers the apps, and the
# owners of the files stand in a list, because a test is not root (stub chown / chgrp / stat / find).
#   bash tests/test_agent_renew.sh
set -u

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
# shellcheck source=lib.sh
. "$ROOT/tests/lib.sh"

make_tmp
L="$T/lib/termux-rootbridge"
# phone <name>: the folder of a fake phone of its own (two of them can work at the same time)
phone() {
    D="$T/$1"; TOP="$D/separation"; A="$D/android"
    export STUB_ANDROID="$A" STUB_LOG="$D/stub.log"
    mkdir -p "$D/home/.config/termux-rootbridge" "$D/proc"
}
phone one
mkdir -p "$T/bin" "$T/stubs" "$L/agents-apk"
sed "1s|^#!.*|#!$(command -v bash)|" "$ROOT/termux/bin/rootbridge" > "$T/bin/rootbridge"
cp "$ROOT/termux/lib/rootbridge-lib.sh" "$ROOT/termux/lib/rootbridge-agent-renew.sh" "$ROOT/termux/lib/rootbridge-apkcert.py" "$ROOT/termux/lib/rootbridge-apps.sh" "$L/"
CERT="$(printf release | sha256sum | cut -d' ' -f1)"
for n in claude codex opencode; do python3 -I "$ROOT/tests/fake_apk.py" "$L/agents-apk/rootbridge-agent-$n.apk" "new $n" release; done
echo apps-9 > "$L/agents-apk/RELEASE"; (cd "$L/agents-apk" && sha256sum -- *.apk > SHA256SUMS)
printf '#!/bin/bash\nexit 1\n' > "$T/stubs/curl"; chmod +x "$T/stubs/curl"      # no network: every app is there
python3 -I "$ROOT/tests/fake_apk.py" "$T/old.apk" "old" throwaway
python3 -I "$ROOT/tests/fake_apk.py" "$T/earlier.apk" "earlier" release

cat > "$T/stubs/su" <<'STUB'
#!/bin/bash
[ "$1" = -c ] && shift
echo "$$" > "$STUB_ANDROID/script.pid"
exec sh -c "$1"
STUB
# Every command that changes something counts; the one with the number STUB_KILL_AT ends the script (kill -9) before it does its work.
# The stubs start as few processes as they can: the script runs about a hundred times here.
cat > "$T/stubs/step.sh" <<'STUB'
read -r n 2>/dev/null < "$STUB_ANDROID/steps" || n=0
n=$((n + 1)); echo "$n" > "$STUB_ANDROID/steps"
[ "$n" != "${STUB_KILL_AT:-0}" ] || { kill -9 "$(<"$STUB_ANDROID/script.pid")"; exit 1; }
STUB
for c in mv rm cp; do printf '#!/bin/bash\n. "%s/stubs/step.sh"\nexec %s "$@"\n' "$T" "$(command -v $c)" > "$T/stubs/$c"; done
cat > "$T/stubs/pm" <<'STUB'
#!/bin/bash
# apps/<package>/{base.apk,uid,grants}; next: the number that the next new app gets
d="$STUB_ANDROID/apps"
fail() { echo "Failure [$1]"; exit 1; }
key() { [[ "$(<"$1")" == *throwaway* ]] 2>/dev/null && echo throwaway || echo release; }
case "$1" in
    list) [ ! -d "$d/$4" ] || echo "package:$4 uid:$(<"$d/$4/uid")"; exit ;;
    path) [ ! -d "$d/$2" ] || echo "package:$d/$2/base.apk"; exit ;;
esac
echo "pm $*" >> "$STUB_LOG"
. "${0%/*}/step.sh"
case "$1" in
    install)
        pkg="$4"; in="$STUB_ANDROID/in.apk"; cat > "$in"
        [ "$2 $3 $5" = "-r --pkg -S" ] && [ "$(stat -c %s "$in")" = "$6" ] || fail "bad call"
        if [ -d "$d/$pkg" ]; then
            [ "$(key "$in")" = "$(key "$d/$pkg/base.apk")" ] || fail "INSTALL_FAILED_UPDATE_INCOMPATIBLE: signatures"
            [ "${STUB_FAIL:-}" != update ] || fail "INSTALL_FAILED_VERSION_DOWNGRADE"
        else
            [ "${STUB_FAIL:-}" != all ] && [ "${STUB_FAIL:-}:$(key "$in")" != new:release ] || fail "no space"
            mkdir -p "$d/$pkg"; n=$(<"$STUB_ANDROID/next"); echo "$n" > "$d/$pkg/uid"; echo $((n + 1)) > "$STUB_ANDROID/next"; : > "$d/$pkg/grants"
        fi 2>/dev/null
        /bin/mv "$in" "$d/$pkg/base.apk"; echo Success ;;
    uninstall)
        [ "${STUB_FAIL:-}" != uninstall ] || fail DELETE_FAILED
        /bin/rm -r "${d:?}/$2"; echo Success ;;
    grant) [ -d "$d/$2" ] && echo "$3" >> "$d/$2/grants" ;;
esac
STUB
printf '#!/bin/bash\necho "cmd $*" >> "$STUB_LOG"; echo "Added: ${*: -1}"\n' > "$T/stubs/cmd"
# owners: lines "<uid> <gid> <path>"; a path that is not in it belongs to root. Without -h the target of a link would change.
cat > "$T/stubs/owners.py" <<'STUB'
import os
import sys
db = os.path.join(os.environ["STUB_ANDROID"], "owners")
with open(db, encoding="utf-8") as fh:
    owners = {line.split(" ", 2)[2].rstrip("\n").replace("\\n", "\n"): line.split(" ")[:2] for line in fh}
what, args = sys.argv[1], sys.argv[2:]
if what == "stat":
    print(owners.get(args[2], ["0", "0"])[0])
elif what == "find":
    column = {"-user": 0, "-group": 1}[args[1]]
    end = "\0" if args[3:] == ["-print0"] else "\n"
    for path, owner in owners.items():
        if path.startswith(args[0] + "/") and owner[column] == args[2]:
            sys.stdout.write(path + end)
else:
    link = args[0] == "-h"
    uid, _, gid = args[1 if link else 0].partition(":")
    if what == "chgrp":
        uid, gid = "", uid
    for path in args[2 if link else 1:]:
        path = path if link else os.path.realpath(path)
        old = owners.get(path, ["0", "0"])
        owners[path] = [uid or old[0], gid or old[1]]
    with open(db + ".new", "w", encoding="utf-8") as fh:
        for path, owner in owners.items():
            fh.write("%s %s %s\n" % (*owner, path.replace("\n", "\\n")))
    os.replace(db + ".new", db)
STUB
for c in chown chgrp; do printf '#!/bin/bash\n. "%s/stubs/step.sh"\nexec python3 -I -S "%s/stubs/owners.py" %s "$@"\n' "$T" "$T" "$c" > "$T/stubs/$c"; done
printf '#!/bin/bash\nexec python3 -I -S "%s/stubs/owners.py" find "$@"\n' "$T" > "$T/stubs/find"
printf '#!/bin/bash\n[ "$2" = %%u ] || exec %s "$@"\nexec python3 -I -S "%s/stubs/owners.py" stat "$@"\n' "$(command -v stat)" "$T" > "$T/stubs/stat"
chmod +x "$T/stubs"/*

P=dev.epaper.rootbridge.agent
own() { printf '%s %s %s\n' "$1" "$2" "${3//$'\n'/\\n}" >> "$A/owners"; }
owner() {   # owner <path>: "<uid>:<gid>" as the list has it
    local u g p
    while read -r u g p; do if [ "$p" = "$1" ]; then echo "$u:$g"; return; fi; done < "$A/owners"
}
app() {   # app <agent> <apk> <number>
    mkdir -p "$A/apps/$P.$1"; cp "$2" "$A/apps/$P.$1/base.apk"; echo "$3" > "$A/apps/$P.$1/uid"; : > "$A/apps/$P.$1/grants"
}
# fresh: a separated phone with the old apps; codex 10232 and its files, among them a link out of the folder, a name with a line
# break, a file in the shared folder and one of root with the group of codex
fresh() {
    rm -rf "$A" "$TOP" "$D/outside"; mkdir -p "$A/apps" "$D/outside" "$D/proc"
    cp "$T/old.apk" "$A/old.apk"; echo 10250 > "$A/next"; : > "$A/owners"; : > "$STUB_LOG"
    printf 'claude\ncodex\nopencode\n' > "$D/home/.config/termux-rootbridge/separation"
    app claude "$T/old.apk" 10209; app codex "$T/old.apk" 10232; app opencode "$T/old.apk" 10233
    mkdir -p "$TOP/share" "$TOP/audio" "$TOP/home/claude"
    for d in home workdirs state tmp bridge; do mkdir -p "$TOP/$d/codex"; done
    chmod 700 "$TOP/home/codex" "$TOP/workdirs/codex" "$TOP/state/codex"; chmod 710 "$TOP/tmp/codex"; chmod 2770 "$TOP/bridge/codex"
    printf 'claude 10209\ncodex 10232\nopencode 10233\n' > "$TOP/agents"
    echo secret > "$TOP/home/codex/file"; echo x > "$TOP/workdirs/codex/line
break"; echo x > "$TOP/share/codex"; echo x > "$TOP/share/claude"; echo x > "$TOP/audio/voice-codex.wav"; echo x > "$TOP/home/codex/root"
    echo phone > "$D/outside/target"; ln -s "$D/outside/target" "$TOP/home/codex/link"
    own 10232 10232 "$TOP/home/codex"; own 10232 10232 "$TOP/workdirs/codex"; own 10232 10232 "$TOP/state/codex"
    own 0 10232 "$TOP/tmp/codex"; own 10100 10232 "$TOP/bridge/codex"
    own 10232 10232 "$TOP/home/codex/file"; own 10232 10232 "$TOP/home/codex/link"; own 10232 10232 "$TOP/workdirs/codex/line
break"
    own 10232 5700 "$TOP/share/codex"; own 10209 5700 "$TOP/share/claude"; own 0 10232 "$TOP/audio/voice-codex.wav"; own 0 0 "$TOP/home/codex/root"
    own 10209 10209 "$TOP/home/claude"; own 10232 10232 "$D/outside/target"
}
run() {   # run <answer> <args...>: rootbridge agents-renew; RC and $D/out.txt
    local answer="$1"; shift
    rm -f "$A/steps"
    printf '%s\n' "$answer" | env HOME="$D/home" PREFIX="$T" PATH="$T/stubs:$PATH" RB_SU="$T/stubs/su" RB_PROC_DIR="$D/proc" \
        RB_SEPARATION_DIR="$TOP" RB_LIB_DIR="$L" RB_AGENT_CERT="$CERT" RB_AGENT_GROUP=5700 "${ENVS[@]}" \
        timeout 60 bash "$T/bin/rootbridge" agents-renew "$@" > "$D/out.txt" 2>&1
    RC=$?
}
# root_part <sum>: the script of the root part alone, as su would run it; RC and out.txt
root_part() {
    rm -f "$A/steps"
    printf '%s\n' "$TOP" codex "$P" "$D/proc" "$NEW" "codex:$1" > "$D/in.txt"
    ( echo "$BASHPID" > "$A/script.pid"; exec env PATH="$T/stubs:$PATH" "${ENVS[@]}" sh "$L/rootbridge-agent-renew.sh" < "$D/in.txt" > "$D/out.txt" 2>&1 )
    RC=$?
}
ENVS=(X=1)
said() { grep -c -- "$1" "$D/out.txt"; }
number() { cat "$A/apps/$P.$1/uid" 2>/dev/null; }
# state <number>: "gut" when every file of codex belongs to that number and all the others are as before, else what is wrong
state() {
    local u="$1" bad="" f
    for f in "$TOP/home/codex" "$TOP/workdirs/codex" "$TOP/state/codex" "$TOP/home/codex/file" "$TOP/home/codex/link" "$TOP/workdirs/codex/line
break"; do
        [ "$(owner "${f//$'\n'/\\n}")" = "$u:$u" ] || bad="$bad ${f#"$TOP"/}"
    done
    [ "$(owner "$TOP/tmp/codex") $(owner "$TOP/bridge/codex")" = "0:$u 10100:$u" ] || bad="$bad tmp/bridge"
    [ "$(owner "$TOP/share/codex") $(owner "$TOP/audio/voice-codex.wav")" = "$u:5700 0:$u" ] || bad="$bad share/audio"
    [ "$(owner "$TOP/share/claude") $(owner "$TOP/home/claude") $(owner "$TOP/home/codex/root")" = "10209:5700 10209:10209 0:0" ] || bad="$bad fremde"
    [ "$(owner "$D/outside/target")" = 10232:10232 ] || bad="$bad Linkziel"
    [ "$(cat "$TOP/home/codex/file")" = secret ] || bad="$bad Inhalt"
    [ "$(stat -c %a "$TOP/home/codex" "$TOP/workdirs/codex" "$TOP/state/codex" "$TOP/tmp/codex" "$TOP/bridge/codex" | paste -sd' ')" = "700 700 700 710 2770" ] || bad="$bad Rechte"
    [ "$(cat "$TOP/agents")" = "$(printf 'claude 10209\ncodex %s\nopencode 10233' "$u")" ] || bad="$bad agents"
    [ -z "$(compgen -G "$TOP/renew/*")" ] || bad="$bad renew"
    echo "${bad:-gut}"
}
installed() { cmp -s "$A/apps/$P.codex/base.apk" "$1" && echo ja || echo nein; }
NEW="$L/agents-apk/rootbridge-agent-codex.apk"
SUM="$(sha256sum "$NEW" | cut -d' ' -f1)"

# --- which apps are out of date
fresh; app claude "$L/agents-apk/rootbridge-agent-claude.apk" 10209; rm -r "$A/apps/$P.opencode"
run '' --check
check "--check: sagt je Agent, wie es steht" "0 claude: aktuell codex: veraltet opencode: ohne App" "$RC $(paste -sd' ' "$D/out.txt")"
check "--check: ändert nichts" "0 nein" "$(grep -cE 'pm (install|uninstall|grant)' "$STUB_LOG") $([ -e "$TOP/renew" ] && echo ja || echo nein)"
mv "$NEW" "$T/away"; run '' --check
check "--check: braucht die neuen Apps nicht" "0 claude: aktuell codex: veraltet opencode: ohne App" "$RC $(paste -sd' ' "$D/out.txt")"
run '' --update
check "--update ohne die neue App und ohne Netz: Meldung, nichts geändert" "1 1 0" "$RC $(said 'rootbridge-agent-codex.apk ließ sich nicht laden') $(grep -c 'pm install' "$STUB_LOG")"
cp "$T/earlier.apk" "$A/apps/$P.claude/base.apk"; run '' --update
check "--update, eine App lässt sich nicht laden: die andere wird erneuert" "1 1 1" "$RC $(said 'claude: erneuert') $(said 'codex: veraltet')"
cp "$T/away" "$A/apps/$P.codex/base.apk"; run '' --update
check "--update, alle aktuell: nichts zu laden" "0 claude: aktuell codex: aktuell opencode: ohne App" "$RC $(paste -sd' ' "$D/out.txt")"
mv "$T/away" "$NEW"

# --- an app that is newer than the release of this Rootbridge (apps-9)
for v in 9 10; do python3 -I "$ROOT/tests/fake_apk.py" "$T/v$v.apk" "other" release "$v"; done
python3 -I "$ROOT/tests/fake_apk.py" "$T/v10-throwaway.apk" "other" throwaway 10
fresh; app claude "$T/v10.apk" 10209; app codex "$T/v10-throwaway.apk" 10232; app opencode "$T/v9.apk" 10233
run '' --check
check "--check: eine neuere App heißt nicht veraltet, mit anderem Schlüssel oder gleicher Fassung schon" \
    "0 claude: neuer als die von dieser Rootbridge, sie bleibt codex: veraltet opencode: veraltet" "$RC $(paste -sd' ' "$D/out.txt")"
run '' --update
check "--update: die neuere App bleibt, Android bekommt keine ältere" "0 1 1 0" \
    "$RC $(said 'claude: neuer') $(said 'opencode: erneuert') $(grep -c "pm install.*$P.claude" "$STUB_LOG")"
run j claude
check "agents-renew NAME: die neuere App bleibt" "1 1 0" "$RC $(said 'claude: neuer') $(grep -c . <(grep claude "$STUB_LOG"))"

# --- --update: only the apps with the same key, their numbers and files stay
updates() { grep -c 'pm install' "$STUB_LOG"; }
fresh; app claude "$T/earlier.apk" 10209; app opencode "$L/agents-apk/rootbridge-agent-opencode.apk" 10233
mkdir -p "$D/proc/5"; echo proot > "$D/proc/5/comm"
run '' --update; rm -r "$D/proc/5"
check "--update, eine Sitzung läuft: nur genannt" "0 claude: veraltet codex: veraltet opencode: aktuell 0" "$RC $(paste -sd' ' "$D/out.txt") $(updates)"
ENVS=(STUB_FAIL=update); run '' --update
check "--update, Android lehnt ab: der Grund steht da" "0 1" "$RC $(said 'claude: nicht erneuert: Failure .INSTALL_FAILED_VERSION_DOWNGRADE')"
ENVS=(X=1); run '' --update
check "--update: gleicher Schlüssel erneuert, anderer nur genannt" "0 claude: erneuert codex: veraltet opencode: aktuell" "$RC $(paste -sd' ' "$D/out.txt")"
check "--update: Nummern, Dateien und die alte App bleiben" "10209 gut ja 0" "$(number claude) $(state 10232) $(installed "$T/old.apk") $(grep -c 'pm uninstall' "$STUB_LOG")"
run '' --update
check "--update noch einmal: Claude ist aktuell" 1 "$(said 'claude: aktuell')"

# --- refused, nothing changed
fresh
run n codex;            check "Nein: nichts geändert" "0 1 0" "$RC $(said 'Nichts geändert') $(grep -c . "$STUB_LOG")"
run j;                  check "Ohne Namen: der Aufruf steht da" "1 1" "$RC $(said 'Aufruf: rootbridge agents-renew')"
run j codex opencode;   check "Zwei Namen: der Aufruf steht da" "1 1" "$RC $(said 'Aufruf: rootbridge agents-renew')"
mkdir -p "$D/proc/5"; echo proot > "$D/proc/5/comm"
run j codex;            check "Sitzung läuft: abgelehnt" "1 1 0" "$RC $(said 'laufen noch Sitzungen') $(grep -c . "$STUB_LOG")"
root_part "$SUM"
check "Sitzung nur für Root sichtbar: abgelehnt" "1 1 0" "$RC $(said 'laufen noch Sitzungen') $(grep -c 'pm install' "$STUB_LOG")"
rm -r "$D/proc/5"
root_part "$CERT"
check "Datei nach der Prüfung ausgetauscht: abgelehnt" "1 1 0" "$RC $(said 'hat sich geändert') $(grep -c 'pm install' "$STUB_LOG")"
cp "$NEW" "$T/keep.apk"; cp "$L/agents-apk/SHA256SUMS" "$T/keep.sums"; cp "$T/old.apk" "$NEW"
sed -i "s/^$SUM/$(sha256sum "$NEW" | cut -d' ' -f1)/" "$L/agents-apk/SHA256SUMS"      # even when its checksum is in the list
run j codex;            check "Fremde Signatur: abgelehnt" "1 1 0" "$RC $(said 'nicht mit dem Schlüssel') $(grep -c 'pm install' "$STUB_LOG")"
python3 -I "$ROOT/tests/fake_apk.py" "$T/older.apk" "older" throwaway; app codex "$T/older.apk" 10232
run '' --update
check "Fremde Signatur wie die installierte: --update nimmt sie auch nicht" "1 1 1 ja" \
    "$RC $(said 'nicht mit dem Schlüssel') $(said 'codex: veraltet') $(installed "$T/older.apk")"
cp "$T/keep.sums" "$L/agents-apk/SHA256SUMS"
cp "$T/keep.apk" "$NEW"
mv "$D/home/.config/termux-rootbridge/separation" "$T/flag"
run j codex;            check "Nicht getrennt: abgelehnt" "1 1" "$RC $(said 'laufen nicht getrennt')"
mv "$T/flag" "$D/home/.config/termux-rootbridge/separation"

# --- another key: the app is replaced, the files go to the new number
fresh; run j codex
check "Anderer Schlüssel: fertig, neue Nummer" "0 1 1 10250" "$RC $(said 'die aktuelle App ist da') $(said 'Benutzernummer 10250 (vorher 10232)') $(number codex)"
check "Anderer Schlüssel: Dateien, Rechte und Liste stimmen" "gut ja" "$(state 10250) $(installed "$NEW")"
check "Anderer Schlüssel: Speicher erlaubt, Akku-Ausnahme gesetzt" "2 1" "$(grep -c EXTERNAL_STORAGE "$A/apps/$P.codex/grants") $(grep -c "^cmd deviceidle whitelist +$P.codex" "$STUB_LOG")"
check "Anderer Schlüssel: die Sperre ist weg" nein "$([ -e "$D/home/.cache/rootbridge-separation-running" ] && echo ja || echo nein)"
: > "$STUB_LOG"; run j codex
check "Noch einmal: nichts zu tun" "0 gut 0" "$RC $(state 10250) $(grep -cE 'pm (install|uninstall|grant)' "$STUB_LOG")"

# --- the same key: updated in place
fresh; app codex "$T/earlier.apk" 10232; run j codex
check "Gleicher Schlüssel: Nummer bleibt, nichts entfernt" "0 10232 ja 0" "$RC $(number codex) $(installed "$NEW") $(grep -c 'pm uninstall' "$STUB_LOG")"

# --- something fails
fresh; ENVS=(STUB_FAIL=new); run j codex
check "Neue App scheitert: die alte ist wieder da, die Dateien gehören ihr" "1 1 gut ja" "$RC $(said 'die alte App ist wieder da') $(state 10250) $(installed "$T/old.apk")"
fresh; ENVS=(STUB_FAIL=uninstall); run j codex
check "Alte App lässt sich nicht entfernen: alles wie vorher" "1 1 gut ja" "$RC $(said 'ließ sich nicht entfernen') $(state 10232) $(installed "$T/old.apk")"
fresh; ENVS=(STUB_FAIL=all); run j codex
check "Beide Apps scheitern: Fehler, die alte ist aufgehoben" "1 1 ja" "$RC $(said 'Auch die alte App') $(cmp -s "$TOP/renew/codex.apk" "$T/old.apk" && echo ja)"
ENVS=(X=1); run j opencode
check "Ein anderer Agent halb erneuert: erst der" "1 1" "$RC $(said 'erst rootbridge agents-renew codex')"
run j codex
check "Beide Apps gescheitert, danach geht es weiter" "0 gut ja" "$RC $(state 10250) $(installed "$NEW")"
fresh; echo 10209 > "$A/next"; run j codex
check "Die neue Nummer gehört einem anderen Agenten: Dateien bleiben" "1 1 10209:10209" "$RC $(said 'unter der die Dateien von claude liegen') $(owner "$TOP/home/claude")"

# --- cut off before every step (which is also: after the one before), then once more: always whole. The same while the old app comes back.
cut_at_every_step() {   # cut_at_every_step [STUB_FAIL=new]
    local n=0 bad="" cuts=0
    while [ "$n" -lt 80 ]; do
        n=$((n + 1)); fresh
        ENVS=("STUB_KILL_AT=$n" "$@"); root_part "$SUM"
        [ "$(cat "$A/steps")" -ge "$n" ] || break    # there was no such step any more
        cuts=$((cuts + 1))
        ENVS=(X=1); root_part "$SUM"
        [ "$RC $(state "$(number codex)") $(installed "$NEW")" = "0 gut ja" ] || bad="$bad $n:$(state "$(number codex)")"
    done
    [ "$cuts" -ge 15 ] && [ "$n" -lt 80 ] || bad="$bad nur $cuts Abbrüche"
    echo "${bad:-gut}"
}
( phone two; cut_at_every_step X=1 > "$T/cut-new" ) &
( phone three; cut_at_every_step STUB_FAIL=new > "$T/cut-old" ) &
wait
check "Abbruch bei jedem Schritt: der nächste Lauf bringt es zu Ende" gut "$(cat "$T/cut-new")"
check "Abbruch bei jedem Schritt, während die alte App zurückkommt: ebenso" gut "$(cat "$T/cut-old")"

finish
