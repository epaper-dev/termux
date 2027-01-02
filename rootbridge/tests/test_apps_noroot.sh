#!/usr/bin/env bash
# Test: the apps of the agents without root: agents-install, agents-renew, update and protect. Android is a stub: `pm path` names the file in
# $INST, and termux-open "installs" what it is given (or not, when the user says no). Sessions run in a stub of rootbridge-app-run.py.
#   bash tests/test_apps_noroot.sh
set -u

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
# shellcheck source=lib.sh
. "$ROOT/tests/lib.sh"

make_tmp
P="$T/prefix"; H="$T/home"; CFG="$H/.config/termux-rootbridge"; LIB="$T/lib/termux-rootbridge"; LOG="$T/calls.log"; INST="$T/inst"; SD="$T/sdcard"
OLD="$P/var/lib/proot-distro/containers/debian/rootfs"; PKG=dev.epaper.rootbridge.agent
mkdir -p "$T/bin" "$T/stubs" "$CFG" "$T/proc" "$INST" "$SD/Download" "$OLD/etc" "$LIB/policy" "$LIB/agents-apk" "$H/.rootbridge-agents" "$T/dl"
printf 'DISTRO=debian\nPHONE_ROOT=off\nTOOL_CLAUDE=on\nTOOL_CODEX=on\n' > "$CFG/config"
echo 'REVIEWERS=codex' > "$OLD/etc/termux-rootbridge.conf"
sed "1s|^#!.*|#!$(command -v bash)|" "$ROOT/termux/bin/rootbridge" > "$T/bin/rootbridge"
for f in rootbridge-lib.sh rootbridge-apps.sh rootbridge-own-policy.py rootbridge-apkcert.py rootbridge-protect-check.sh; do cp "$ROOT/termux/lib/$f" "$LIB/"; done
cp "$ROOT"/guest/claude/*.template.* "$LIB/policy/"

# apk <file> <content> <certificate>: an app that starts a guest (its index names two files, one of them for two variants); its package has the last
# word of the content
apk() {
    python3 -I - "$ROOT/tests" "$@" <<'PY'
import io, sys, zipfile
sys.path.insert(0, sys.argv[1])
import fake_apk
data = io.BytesIO()
with zipfile.ZipFile(data, "w") as made:
    made.writestr("AndroidManifest.xml", ("manifest\0dev.epaper.rootbridge.agent.%s\0" % sys.argv[3].split()[-1]).encode("utf-16-le"))
    made.writestr("content", sys.argv[3])
    if not sys.argv[3].startswith("empty"):
        made.writestr("lib/arm64-v8a/librbfiles.so", "a /etc/x v1\nb /etc/x v2\nc /usr/local/bin/y -\nd /usr/local/lib/no-microphone no-microphone\n")
open(sys.argv[2], "wb").write(fake_apk.signed_zip(data.getvalue(), sys.argv[4].encode()))
PY
}
cp "$ROOT/VERSION" "$LIB/"
for n in claude codex; do apk "$LIB/agents-apk/rootbridge-agent-$n.apk" "new $n" ours; done
cp "$LIB/agents-apk/rootbridge-agent-claude.apk" "$T/dl/"
echo apps-9 > "$LIB/agents-apk/RELEASE"; (cd "$LIB/agents-apk" && sha256sum -- *.apk > SHA256SUMS)
printf '#!/bin/bash\n[[ "$*" == */main/rootbridge/VERSION ]] && cat "%s/VERSION"\n' "$ROOT" > "$T/stubs/curl"     # nothing else can be loaded
# termux_apk <name of a class>: the Termux that is installed
termux_apk() { python3 -c 'import sys, zipfile; zipfile.ZipFile(sys.argv[1], "w").writestr("classes2.dex", "Lcom/termux/app/%s;" % sys.argv[2])' "$INST/com.termux" "$1"; }
termux_apk ApkInstaller

cat > "$LIB/rootbridge-app-run.py" <<'PY'
import os, sys
action, package, secret, *rest = sys.argv[1:]
agent = package.rsplit(".", 1)[1]
with open(os.environ["LOG"], "a") as fh:
    fh.write("%s %s %s\n" % (agent, action, " ".join(rest)[-200:].replace("\n", " ")))
if action == "info":
    print('{"guest":true,"sessions":%d}' % os.path.exists(os.environ["INST"] + "/busy"))
elif action == "run":
    with open(os.environ["LOG"], "a") as fh:
        fh.write("".join("input %s\n" % line.strip() for line in sys.stdin))
    print(os.environ.get("STATE", "") + "ok: gelaufen")
PY
printf '#!/bin/bash\n[ "$1" = path ] && [ -e "$INST/$2" ] && echo "package:$INST/$2"\n' > "$T/stubs/pm"
printf '#!/bin/bash\necho "open $1" >> "$LOG"\nn=${1##*-}; [ -e "$INST/no" ] || cp "$1" "$INST/%s.${n%%.apk}"\n' "$PKG" > "$T/stubs/termux-open"
printf '#!/bin/bash\necho "su $*" >> "$LOG"\nexit 1\n' > "$T/stubs/su"
printf '#!/bin/bash\nexit 1\n' > "$T/stubs/tmux"
chmod +x "$T/bin/"* "$T/stubs/"*

# rb <args...>: an empty line is the answer (while it waits for Android: stop)
rb() {
    : > "$LOG"
    echo | env HOME="$H" PREFIX="$P" PATH="$T/stubs:$PATH" RB_SU="$T/stubs/su" RB_PROC_DIR="$T/proc" LOG="$LOG" INST="$INST" RB_STORAGE_DIR="$SD" \
        RB_AGENT_CERT="$(printf ours | sha256sum | cut -d' ' -f1)" timeout 60 bash "$T/bin/rootbridge" "$@" > "$T/out.txt" 2>&1
    RC=$?
}
said() { grep -c -- "$1" "$T/out.txt"; }
called() { grep -c -- "$1" "$LOG"; }
new() { cmp -s "$INST/$PKG.$1" "$LIB/agents-apk/rootbridge-agent-$1.apk" && echo ja || echo nein; }

# --- agents-install
rb agents-install "$T/dl"
check "agents-install: Android bekommt die Datei, kein su"  "0 1 ja 0" "$RC $(called "^open $H/.cache/rootbridge-app/rootbridge-agent-claude.apk") $(new claude) $(called '^su')"
check "agents-install: nennt den nächsten Schritt"          "1 claude" "$(said 'rootbridge separation setup') $(cat "$CFG/agent-apps")"
rb agents-install "$T/dl"
check "agents-install: eine App, die da ist, bleibt"        "0 1 0" "$RC $(said 'claude: bereits installiert') $(called '^open')"
rm "$INST/$PKG.claude"; touch "$INST/no"; rb agents-install "$T/dl"; rm "$INST/no"
check "agents-install, in Android abgelehnt: Meldung"       "1 1" "$RC $(said 'nicht installiert worden')"
rm -f "$INST/$PKG.codex"; rb agents-install --yes
check "agents-install ohne Ordner: nur die Apps der eingeschalteten Agenten" "0 ja ja 0" "$RC $(new claude) $(new codex) $(said opencode)"
rm "$INST/$PKG.claude"
# separation setup --check: the room for the copies, before Android asks for an app; not for an agent that runs in its app, nor after
# separation off. The apps alone need no room
printf '#!/bin/bash\necho Filesystem; echo "x 9 9 1000000 9%% /"\n' > "$T/stubs/df"; chmod +x "$T/stubs/df"
rb separation setup --check
check "setup --check, zu wenig Platz: wie viel fehlt, keine App gefragt" "1 1 0" "$RC $(said 'Zu wenig Platz: es fehlen rund [0-9]* MB') $(grep -c . "$LOG")"
printf 'claude\ncodex\n' > "$CFG/separation"; : > "$CFG/separation-apps"; rb separation setup --check; rm "$CFG/separation" "$CFG/separation-apps"
check "setup --check: ohne neue Kopie egal" "0 0" "$RC $(said Platz)"
: > "$CFG/separation-copy"; rb separation setup --check; rm "$CFG/separation-copy"
check "setup --check: nach separation off liegen die Kopien schon in den Apps" "0 0" "$RC $(said Platz)"
rb agents-install --yes; rm "$INST/$PKG.claude" "$T/stubs/df"
check "agents-install, zu wenig Platz für Kopien: die Apps allein gehen" "0 1" "$RC $(called '^open')"
rb separation setup --check
check "setup --check, genug Platz: Status 0, sonst nichts getan" "0 0 0" "$RC $(said 'Zu wenig') $(grep -c . "$LOG")"
termux_apk Other; rb agents-install "$T/dl"
check "Ein anderes Termux: nennt das richtige, nichts liegt offen" "1 0 1 0" \
      "$RC $(called '^open') $(said 'Nötig ist das Termux aus') $(find "$SD" "$H/.cache" -name '*.apk' | wc -l)"
termux_apk ApkInstaller
apk "$T/dl/rootbridge-agent-claude.apk" "new codex" ours; rb agents-install "$T/dl"
check "Eine falsch benannte Datei: die App eines anderen Agenten geht nicht an Android" "1 1 0" "$RC $(said 'steckt eine andere App') $(called '^open')"
apk "$T/dl/rootbridge-agent-claude.apk" "empty claude" ours; rb agents-install "$T/dl"
check "Eine App, die keinen Gast startet, geht nicht an Android" "1 1 0" "$RC $(said 'kann ohne Root keinen Gast starten') $(called '^open')"
apk "$T/dl/rootbridge-agent-claude.apk" "new claude" other; rb agents-install "$T/dl"
check "agents-install: fremder Schlüssel in der Datei, nichts geht an Android" "1 1 0" "$RC $(said 'nicht mit dem Schlüssel der Rootbridge signiert') $(called '^open')"

rb agents-uninstall claude
check "agents-uninstall: nennt den Weg in Android, kein su"  "1 1 0" "$RC $(said 'Android entfernt die Apps in seinen Einstellungen') $(called '^su')"

# an app that is not ours gets nothing
apk "$INST/$PKG.claude" "x" other; rb separation setup --yes
check "separation setup: sie wird nicht gekoppelt"          "1 1 0" "$RC $(said 'sie bekommt nichts') $(called '^claude ')"

# --- agents-renew and update
printf 'claude\ncodex\n' > "$CFG/separation"; : > "$CFG/separation-apps"; echo codex > "$H/.rootbridge-agents/reviewers"
apk "$INST/$PKG.claude" "old claude" ours; cp "$LIB/agents-apk/rootbridge-agent-codex.apk" "$INST/$PKG.codex"
rb agents-renew --check
check "agents-renew --check: nennt nur"                     "0 1 1 0" "$RC $(said '^claude: veraltet$') $(said '^codex: aktuell$') $(called '^open')"
python3 -I "$ROOT/tests/fake_apk.py" "$INST/$PKG.claude" "newer claude" ours 10; rb agents-renew --update
check "agents-renew: eine neuere App bleibt, Android bekommt keine ältere" "0 1 0" "$RC $(said '^claude: neuer als') $(called '^open')"
check "RELEASE endet mit der Fassung der Apps (app_newer)"  3 "$(grep -c "versionCode=\"$(sed 's/.*-//' "$ROOT/agents-apk/prebuilt/RELEASE")\"" "$ROOT/agents-apk/prebuilt/CONTENTS.md")"
apk "$INST/$PKG.claude" "old claude" ours
touch "$INST/busy"; rb agents-renew claude
check "agents-renew: eine Sitzung läuft"                    "1 1 0" "$RC $(said 'läuft noch eine Sitzung von claude') $(called '^open')"
rm "$INST/busy"; rb agents-renew codex
check "agents-renew NAME: nur diese App"                    "0 1 0 nein" "$RC $(said '^codex: aktuell$') $(said claude) $(new claude)"
rb update guest
check "update guest: die neue App bringt die Hooks, kein su, die Plugins sind fällig" "0 1 ja 0 1 1" \
    "$RC $(said '^claude: erneuert$') $(new claude) $(called '^su') $(called ' run ') $(called '^claude run .*rm -f .*plugin-update-last-success')"
apk "$INST/$PKG.claude" "old claude" ours; touch "$INST/no"; rb update; rm "$INST/no"
check "update, in Android abgelehnt: keine Pakete"          "1 0" "$RC $(called ' run ')"
apk "$INST/$PKG.claude" "old claude" other; rb agents-renew --update
check "agents-renew: ein anderer Schlüssel lässt sich nicht erneuern" "0 1 0" "$RC $(said '^claude: veraltet, und mit einem anderen Schlüssel') $(called '^open')"
mv "$LIB/agents-apk/rootbridge-agent-claude.apk" "$T/good"; apk "$INST/$PKG.claude" "mine" ours; rb update guest
check "Die neue App ist noch nicht geladen, kein Netz: Meldung, die installierte bleibt" "1 1 0" \
      "$RC $(said 'rootbridge-agent-claude.apk ließ sich nicht laden') $(called '^open')"
rb agents-renew --check
check "agents-renew --check braucht kein Netz" "0 1 1" "$RC $(said '^claude: veraltet') $(said '^codex: aktuell$')"
cp "$T/good" "$INST/$PKG.claude"; rb update guest
check "Alle Apps sind aktuell: update guest braucht sie nicht zu laden" "0 1" "$RC $(said '^claude: aktuell$')"
mv "$T/good" "$LIB/agents-apk/rootbridge-agent-claude.apk"
rm "$INST/$PKG.claude"; rb agents-renew --check
check "agents-renew --check: die App ist weg"               1 "$(said '^claude: ohne App$')"
rb update apt
check "update apt: jeder Agent in seinem Gast, sofort, kein su" "0 1 1 0" \
      "$RC $(called '^claude run .*rm -f .*apt-last-success; exec /usr/local/bin/rootbridge-apt') $(called '^codex run .*rootbridge-apt') $(called '^su')"

rb agents-uninstall claude
check "agents-uninstall: der Agent läuft in der App: erst zurückholen" "1 1" "$RC $(said 'claude läuft noch getrennt')"
mv "$CFG/separation" "$T/flag"; rb agents-uninstall claude; mv "$T/flag" "$CFG/separation"
check "agents-uninstall: die App hat noch einen Gast"       "1 1" "$RC $(said 'erst rootbridge separation remove')"

# --- protect
for n in claude codex; do cp "$LIB/agents-apk/rootbridge-agent-$n.apk" "$INST/$PKG.$n"; done
rb protect check
check "protect check: die Liste kommt aus der App, jede Datei einmal" "0 2 2 4" "$RC $(called '^input /etc/x$') $(called '^input /usr/local/bin/y$') $(called '^input ')"
check "protect check: nennt den Ordner, der dem Agenten gehört" 2 "$(called 'run .* /usr/local/bin$')"
rb status
check "status: prüft den Schutz auch ohne Root, in jeder App" "0 1 1 0" \
    "$RC $(said '^  Schutz claude: *ok: gelaufen$') $(said '^  Schutz codex: *ok: gelaufen$') $(said 'Unveränderbar')"
export STATE=$'@ Claude-Login: ok\n@ Codex-Login: FEHLT (rootbridge codex-login)\n'; rb status; unset STATE
check "status: auch ohne Root zählen die Logins im Home jedes Agenten" "2 2 1" \
    "$(said '^  Claude-Login: *ok$') $(said '^! Codex-Login: *FEHLT (rootbridge codex-login)$') $(said '^  Schutz codex: *ok: gelaufen$')"
check "status: die Apps sind die dieser Rootbridge" 1 "$(said '^  Agenten-Apps: *claude ?, codex ? (aktuell)$')"    # these files name no number
numbered() { python3 -I "$ROOT/tests/fake_apk.py" "$INST/$PKG.claude" "other claude" ours "$1"; }
numbered 8; rb status
check "status: eine ältere App ist markiert und steht am Ende noch einmal" "1 1" \
    "$(said '^! Agenten-Apps: *claude 8, codex ? (NICHT aktuell: claude. Erneuern: rootbridge agents-renew --update)$') $(said '[0-9]\. Agenten-Apps: ')"
numbered 10; rb status
check "status: eine neuere App ist in Ordnung" 1 "$(said '^  Agenten-Apps: *claude 10, codex ? (neuer als die dieser Rootbridge)$')"
rm "$INST/$PKG.claude"; rb status
check "status: eine App, die weg ist, ist markiert" 1 "$(said '^! Agenten-Apps: *claude FEHLT, codex ? (aktuell)$')"
cp "$LIB/agents-apk/rootbridge-agent-claude.apk" "$INST/$PKG.claude"
rm "$INST/$PKG.codex"; rb protect check
check "protect check: eine App ohne Liste ist ein Fehler"   "1 1" "$RC $(said 'codex: nicht geprüft')"
rb status
check "status: eine App ohne Liste ist nicht geprüft und zu tun" "0 1 1" "$RC $(said '^! Schutz codex: *NICHT geprüft') $(said '[0-9]\. Schutz codex: NICHT geprüft')"
rb protect
check "protect: sagt, wo die Dateien liegen"                "0 1" "$RC $(said 'in den Apps der Agenten')"
rb protect off
check "protect off: gibt es ohne Root nicht"                "1 0" "$RC $(called '^su')"
finish
