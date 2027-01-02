#!/usr/bin/env bash
# Test: the separation without root (rootbridge-apps.sh): setup copies the shared guest into the app of each agent, sessions start there, off
# brings the homes and the work back, work, on and remove. Nothing real is touched: a stub of rootbridge-app-run.py stands for the apps
# (their folders are $T/apps/<agent>/{guest,home,work}), a stub of proot-distro for the shared guest.
#   bash tests/test_separation_apps.sh
set -u

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
# shellcheck source=lib.sh
. "$ROOT/tests/lib.sh"

make_tmp
P="$T/prefix"; H="$T/home"; CFG="$H/.config/termux-rootbridge"; APPS="$T/apps"; LIB="$T/lib/termux-rootbridge"; LOG="$T/calls.log"
OLD="$P/var/lib/proot-distro/containers/debian/rootfs"
mkdir -p "$T/bin" "$LIB" "$T/stubs" "$CFG" "$T/proc" "$APPS" "$OLD"/{etc/skel,usr/bin,tmp,proc,dev,.l2s,root/work/proj,root/.claude,root/.codex,root/.ssh}
printf 'DISTRO=debian\nPHONE_ROOT=off\nTOOL_CLAUDE=on\nTOOL_CODEX=on\nTOOL_OPENCODE=off\n' > "$CFG/config"
sed "1s|^#!.*|#!$(command -v bash)|" "$ROOT/termux/bin/rootbridge" > "$T/bin/rootbridge"
for f in rootbridge-lib.sh rootbridge-separation-end.sh rootbridge-separation-ahead.sh rootbridge-merge.sh rootbridge-agent-home.sh rootbridge-app-export.sh rootbridge-apps.sh rootbridge-own-policy.py rootbridge-apkcert.py rootbridge-backup.py rootbridge_stream.py backup.list; do cp "$ROOT/termux/lib/$f" "$LIB/"; done
mkdir "$LIB/policy"; cp "$ROOT"/guest/claude/*.template.* "$LIB/policy/"
# the phone has tools of Android, and the ones of Android 9 cannot resolve a path in the folder of an app: the way back must not use them here
mkdir "$T/android"; printf '#!/bin/sh\necho 1000\n' > "$T/android/id"; printf '#!/bin/sh\nexit 1\n' > "$T/android/readlink"; chmod +x "$T/android/"*
sed -i "s|/system/bin|$T/android|g" "$LIB/rootbridge-separation-end.sh"
echo tool > "$OLD/usr/bin/tool"; echo half > "$OLD/tmp/left"; echo link > "$OLD/.l2s/x"; echo 'REVIEWERS=codex' > "$OLD/etc/termux-rootbridge.conf"
echo skel > "$OLD/etc/skel/.bashrc"
echo talk > "$OLD/root/.claude/talk"; echo login > "$OLD/root/.codex/auth.json"; echo key > "$OLD/root/.ssh/id"; echo private > "$OLD/root/.bash_history"
mkdir -m 000 "$OLD/sdcard"; chmod 000 "$OLD/dev"      # places of bindings that Termux may not read
echo one > "$OLD/root/work/proj/a"; ln "$OLD/root/work/proj/a" "$OLD/root/work/proj/b"

# the app: info, pair, unpack, remove, and run with /root and /root/work in its folders
cat > "$LIB/rootbridge-app-run.py" <<'PY'
import json, os, shutil, subprocess, sys, tarfile
action, package, secret, *rest = sys.argv[1:]
agent = package.rsplit(".", 1)[1]
app = os.path.join(os.environ["APPS"], agent)
if action == "sound":
    if not os.path.exists(app + ".sound"):
        sys.exit("no sound")
    print("rootbridge.sound.%s %s" % (agent, rest[0]))
    sys.exit()
with open(os.environ["LOG"], "a") as fh:
    fh.write("%s %s %s\n" % (agent, action, " ".join(rest)[-300:].replace("\n", " ")))
    if action == "run" and "RB_APP_VARIANTS" in os.environ:
        fh.write("variants %s conf %s\n" % (os.environ["RB_APP_VARIANTS"], open(os.environ["RB_GUEST_CONF"]).read().replace("\n", " ")))
if os.path.exists(app + ".missing"):
    sys.exit("no answer")
part = lambda name: os.path.join(app, name)
if action == "pair":
    os.makedirs(os.path.dirname(secret), exist_ok=True)
    for name in (secret, app + ".secret"):
        open(name, "w").write("secret\n")
elif not (os.path.exists(secret) and os.path.exists(app + ".secret")):
    sys.exit("not paired")
elif action == "info":
    print(json.dumps({"guest": all(os.path.isdir(part(n)) for n in ("guest", "home", "work")), "sessions": int(os.path.exists(app + ".busy")), "uid": 10274},
                     separators=(",", ":")))
elif action == "remove":
    shutil.rmtree(app, ignore_errors=True)
elif action == "unpack":
    if os.path.exists(app + ".full") and rest[0] == "guest":
        sys.exit("no space")
    os.makedirs(part(rest[0]))
    maker = subprocess.Popen(rest[2:], stdin=subprocess.DEVNULL, stdout=subprocess.PIPE)
    # the owners in the tar: the one of Android 10 sets them, and the app may only name itself
    data = tarfile.open(fileobj=maker.stdout, mode="r|")
    owners = set()
    for member in data:
        owners.add("%d:%d:%s%s" % (member.uid, member.gid, member.uname, member.gname))
        data.extract(member, part(rest[0]), filter="fully_trusted")
    with open(app + ".owners", "a") as fh:
        fh.write("%s %s\n" % (rest[0], " ".join(sorted(owners))))
    sys.exit(maker.wait())
elif action == "run":
    split = rest.index("--")
    names = {"/root": part("home"), "/root/work": part("work")}
    env = dict((item.split("=", 1) for item in rest[:split]), PATH=os.environ["PATH"])
    command = [names.get(a, a) for a in rest[split + 1:]]
    helper = next((i for i, a in enumerate(command) if a.startswith("/usr/local/lib/termux-rootbridge/")), None)
    if helper is None:
        sys.exit(subprocess.run(command, env=env).returncode)
    # a program of the backup: it finds the home and the work where the guest has them, below RB_FILES_ROOT
    command[helper] = os.path.join(os.environ["GUEST_LIB"], os.path.basename(command[helper]))
    os.makedirs(part("fs"), exist_ok=True)
    os.rename(part("home"), part("fs/root"))
    os.makedirs(part("fs/root/work"), exist_ok=True)
    os.rename(part("work"), part("fs/root/work"))
    try:
        status = subprocess.run(command, env=dict(env, RB_FILES_ROOT=part("fs"))).returncode
    finally:
        os.rename(part("fs/root/work"), part("work"))
        os.rename(part("fs/root"), part("home"))
    sys.exit(status)
PY
# proot-distro login debian --isolated -- <command>: the scripts take the shared guest from GUEST_ROOT
cat > "$T/stubs/proot-distro" <<EOF2
#!/bin/bash
[ "\$1 \$2 \$3 \$4" = "login debian --isolated --" ] || exit 9
shift 4
GUEST_ROOT="$OLD" exec "\$@"
EOF2
printf '#!/bin/bash\necho "su $*" >> "$LOG"\nexit 1\n' > "$T/stubs/su"
python3 "$ROOT/tests/fake_apk.py" "$T/app.apk" app ours
printf '#!/bin/bash\n[ -e "%s" ] && echo "package:%s"\n' "$T/app.apk" "$T/app.apk" > "$T/stubs/pm"
printf '#!/bin/bash\nexit 1\n' > "$T/stubs/tmux"
printf '#!/bin/bash\nexit 0\n' > "$T/stubs/codex"
# the daemon: only notes where it looks for the exchange folders
cat > "$T/bin/rootbridge-daemon" <<EOF2
#!$(command -v bash)
. "$LIB/rootbridge-lib.sh"
echo "\$RB_SEPARATION_DIR" >> "$T/daemon.log"
mkdir -p "\$BRIDGE_DIR/.lock"; echo \$\$ > "\$BRIDGE_DIR/.lock/pid"; : > "\$BRIDGE_DIR/.alive"
exec sleep 1000
EOF2
trap 'kill "$(cat "$H/.rootbridge/.lock/pid")" 2>/dev/null; rm -rf "${T:?}"' EXIT
printf '%s\n' '#!/bin/bash' 'echo x' 'echo "x 9999999999 1 ${FREE:-99999999} 1 /"' > "$T/stubs/df"
chmod +x "$T/bin/"* "$T/stubs/"*

# rb <answer> <args...>
rb() {
    local answer="$1"; shift
    : > "$LOG"
    printf '%s\n' "$answer" | env HOME="$H" PREFIX="$P" PATH="$T/stubs:$PATH" RB_SU="$T/stubs/su" RB_PROC_DIR="$T/proc" APPS="$APPS" LOG="$LOG" GUEST_LIB="$ROOT/guest/lib" \
        RB_AGENT_CERT="$(printf ours | sha256sum | cut -d' ' -f1)" FREE="${FREE:-}" timeout 60 bash "$T/bin/rootbridge" "$@" > "$T/out.txt" 2>&1
    RC=$?
}
said() { grep -c -- "$1" "$T/out.txt"; }
called() { grep -c -- "$1" "$LOG"; }
there() { local f r=""; for f; do [ -e "$f" ] && r+="ja " || r+="nein "; done; echo "${r% }"; }

# --- setup
head -c 30000000 /dev/zero > "$OLD/root/other"; head -c 5500000 /dev/zero > "$OLD/root/work/big"
FREE=1520000 rb n separation setup      # what no agent gets does not count, the work counts once
check "Der Platz reicht: es wird gefragt"                  "0 1" "$RC $(said 'zusammen rund 5 MB')"
rm "$OLD/root/other" "$OLD/root/work/big"
mkdir "$OLD/etc/codex"; echo 'allowed_sandbox_modes = ["read-only"]' > "$OLD/etc/codex/requirements.toml"
rb j separation setup
check "Eigene Richtlinien: das Einrichten nennt sie und kopiert nichts" "1 1 0" "$RC $(said 'requirements.toml: Zeile 1') $(called unpack)"
rm -r "$OLD/etc/codex"
FREE=1000 rb j separation setup
check "Zu wenig Platz: Meldung, nichts kopiert"            "1 1 0" "$RC $(said 'Zu wenig Platz') $(called unpack)"
rb n separation setup
check "Nein: nichts kopiert, keine Markierung"             "0 1 0 nein" "$RC $(said 'Nichts geändert') $(called unpack) $(there "$CFG/separation-apps")"
rb "" daemon-start
rb j separation setup
check "Ein Daemon, der lief, kennt danach die neuen Austauschordner" "$H/.rootbridge-agents" "$(tail -n 1 "$T/daemon.log")"
check "Ja: Claude und Codex, OpenCode ist nicht installiert" "0 claude,codex" "$RC $(paste -sd, "$CFG/separation")"
check "su wird nie gestartet"                              0 "$(called '^su')"
check "Alles gehört der Nummer der App" "home 10274:10274:,work 10274:10274:,guest 10274:10274:" "$(paste -sd, "$APPS/claude.owners")"
check "Der Gast ohne /root, /tmp und die Links von proot"  "ja ja nein nein nein" \
      "$(there "$APPS/codex/guest/usr/bin/tool" "$APPS/codex/guest/tmp" "$APPS/codex/guest/tmp/left" "$APPS/codex/guest/root/.claude" "$APPS/codex/guest/.l2s")"
check "Was Termux nicht lesen darf, bleibt weg, /dev kommt leer neu" "nein 755 755 755" \
      "$(there "$APPS/codex/guest/sdcard") $(cd "$APPS/codex/guest" && stat -c %a dev proc sys | paste -sd ' ')"
check "Claude: Gespräche, Schlüssel, keine Shell-Historie, kein Codex-Login" "ja ja nein nein" \
      "$(there "$APPS/claude/home/.claude/talk" "$APPS/claude/home/.ssh/id" "$APPS/claude/home/.bash_history" "$APPS/claude/home/.codex/auth.json")"
check "Codex: sein Login, keine Schlüssel, nichts von Claude" "ja nein nein" \
      "$(there "$APPS/codex/home/.codex/auth.json" "$APPS/codex/home/.ssh/id" "$APPS/codex/home/.claude")"
check "Die Arbeit hat nur Claude, jeder Name eine eigene Datei" "one 1 0" \
      "$(cat "$APPS/claude/work/proj/b") $(stat -c %h "$APPS/claude/work/proj/b") $(find "$APPS/codex/work" -mindepth 1 | wc -l)"
check "Nichts bleibt in /tmp des gemeinsamen Gastes"             0 "$(find "$OLD/tmp" -name 'rootbridge-home*' | wc -l)"
check "Die Wahl steht in der Konfiguration"                on "$(sed -n 's/^SEPARATION=//p' "$CFG/config")"
rb j separation setup
check "Noch einmal: nichts zu tun"                         "0 1 0" "$RC $(said 'Nichts zu tun') $(called unpack)"

# --- a session
rb "" agent-run codex cat /root
check "Eine Sitzung läuft in der App"                      "1 1" "$(called '^codex run HOME=/root .*TERM=.* -- cat /root') $(called '^codex run .* RB_SPEAK_PLAY=/bin/false ')"
check "Der Austauschordner gehört nur Termux"              700 "$(stat -c %a "$H/.rootbridge-agents/bridge/codex")"
check "Die Konfiguration des gemeinsamen Gastes und die Einstellungen kommen mit" 1 \
      "$(called "^variants settings-codex-review-speak,language-de,no-microphone conf REVIEWERS=codex \$")"
mv "$T/stubs/tmux" "$T/tmux.keep"
printf '#!/bin/bash\necho "tmux $*" >> "$LOG"\n[ "$1" != list-windows ] || echo claude\n' > "$T/stubs/tmux"; chmod +x "$T/stubs/tmux"
rb j new
check "new: Claude frisch im selben Fenster, in seiner App, ohne su" "0 1 0" "$RC $(called '^tmux respawn-window -k -t =[^ ]*:claude .*agent-run claude .*/rootbridge-claude --new$') $(called '^su')"
mv "$T/tmux.keep" "$T/stubs/tmux"
cp "$CFG/config" "$T/config.keep"; echo VOICE=on >> "$CFG/config"; touch "$APPS/codex.sound" "$APPS/claude.sound"
rb "" agent-run codex true
check "Ton über die App"                                   "1 0" \
      "$(called '^codex run .* RB_SPEAK_PLAY=/usr/local/bin/rootbridge-speak-play RB_SOUND=rootbridge.sound.codex ') $(called '^codex run .*RB_PTT')"
rb "" agent-run claude true
check "Claude bekommt auch das Mikrofon, und das Vorlesen darf die Stimme aufnehmen" "1 0" "$(called '^claude run .* RB_SOUND=rootbridge.sound.claude RB_SOUND_MIC=on RB_PTT_WATCH=on RB_PTT_BEEP=on ') $(called '^variants .*no-microphone')"
mv "$T/config.keep" "$CFG/config"; rm "$APPS/codex.sound" "$APPS/claude.sound"
cp "$OLD/etc/termux-rootbridge.conf" "$T/conf"; cp "$CFG/config" "$T/config"
printf 'TOOL_CODEX=off\nTOOL_OPENCODE="on"\nREVIEWERS=opencode\nMODS=on\nPLUGIN_UPDATE=off\n# CLAUDE_ARGS=t0\nCLAUDE_ARGS=t1\nCODEX_ARGS=t2\nOPENCODE_ARGS=t3\n' > "$OLD/etc/termux-rootbridge.conf"; echo SPEAK=off >> "$CFG/config"
mkdir -p "$OLD/usr/local/lib/termux-rootbridge"; echo en > "$OLD/usr/local/lib/termux-rootbridge/language"
rb "" agent-run codex true
check "Andere Schalter: andere Einstellungen, die Prüfer bleiben die vom Einrichten" 1 \
      "$(called '^variants settings-review-mods,language-en,no-microphone conf TOOL_CODEX=off TOOL_OPENCODE="on" MODS=on PLUGIN_UPDATE=off CODEX_ARGS=t2 REVIEWERS=codex $')"
printf 'TOOL_CODEX=off\n' > "$OLD/etc/termux-rootbridge.conf"; cp "$T/config" "$CFG/config"
rb "" agent-run codex true
check "Codex aus, aber Prüfer in der App: der Hook bleibt" 1 "$(called '^variants settings-review-speak,')"
cp "$H/.rootbridge-agents/reviewers" "$T/reviewers"; echo > "$H/.rootbridge-agents/reviewers"
rb "" agent-run codex true
check "Kein Prüfer in der App: ohne den Hook dafür"        1 "$(called '^variants settings-speak,')"
rm "$H/.rootbridge-agents/reviewers"; rb "" agent-run codex true
check "Die Liste fehlt, kein Werkzeug zum Prüfen: kein Hook, der jeden Commit aufhielte" 1 "$(called '^variants settings-speak,')"
printf 'TOOL_CODEX=off\nTOOL_OPENCODE=on\nREVIEWERS=opencode\n' > "$OLD/etc/termux-rootbridge.conf"; rb "" agent-run codex true
check "Die Liste fehlt: die Prüfer des gemeinsamen Gastes"       1 "$(called '^variants settings-review-speak,.* REVIEWERS=opencode $')"
cp "$T/reviewers" "$H/.rootbridge-agents/reviewers"
mkdir -p "$OLD/etc/claude-code"; echo '{"permissions": {"deny": ["WebFetch"]}}' > "$OLD/etc/claude-code/managed-settings.json"
rb "" agent-run codex true
check "Eigene Richtlinien fielen weg: keine Sitzung, sondern eine Meldung" "1 0 1" "$RC $(called ' run ') $(said 'managed-settings.json: permissions')"
rm "$OLD/etc/claude-code/managed-settings.json"
mkdir -p "$OLD/etc/claude-code/.claude/skills/speak"; cp "$ROOT/guest/claude/speak-skill.md" "$OLD/etc/claude-code/.claude/skills/speak/SKILL.md"
rb "" agent-run codex true
check "Der Befehl /speak ist keine eigene Richtlinie: die Sitzung läuft" "0 1" "$RC $(called ' run ')"
rm -r "$OLD/etc/claude-code"
rm "$OLD/etc/termux-rootbridge.conf"; rb "" agent-run codex true
check "Ohne die Konfiguration startet nichts"              "1 0" "$RC $(called ' run ')"
cp "$T/conf" "$OLD/etc/termux-rootbridge.conf"
# the emergency switches: the review is in the configuration that each start brings along, the hooks lie in the app
rb "" review-off
check "review-off: ohne su und ohne Kopieren"              "0 0 0" "$RC $(called '^su') $(called unpack)"
rb "" agent-run claude true
check "review-off: gilt ab dem nächsten Start"             1 "$(called '^variants .* CODEX_PRECOMMIT=off ')"
rb "" review-on; rb "" agent-run claude true
check "review-on: gilt ab dem nächsten Start"              "1 0" "$(called '^variants ') $(called 'CODEX_PRECOMMIT')"
for c in guard-off guard-on; do
    rb "" $c
    check "$c: die Hooks liegen in der App, nennt review-off" "1 1 0" "$RC $(said 'fest in den Apps.*rootbridge review-off') $(called '^su')"
done
rb "" agent-run opencode true
check "Ein Agent ohne App: Meldung"                        "1 0" "$RC $(called ' run ')"
rb "" status
check "status nennt die Trennung ohne Root"                "1 1" "$(said '^  Root: *keins gefunden') $(said '^  Trennung: *an (claude')"

echo 'REVIEWERS=opencode' > "$OLD/etc/termux-rootbridge.conf"; sleep 1
rb "" codex-login --device-auth
check "codex-login: auch für Claude, dessen App noch Codex zur Prüfung hat" "1 1" "$(called '^codex run .*--device-auth') $(called '^claude run .*--device-auth')"

# --- the way back
echo mine > "$OLD/root/work/old-guest"
rb "" separation off --yes
check "off ohne Arbeit in der App: kein Konflikt, /root/work bleibt" "0 1 mine" "$RC $(said 'seit dem letzten Mal unverändert') $(cat "$OLD/root/work/old-guest")"
rb j separation on
rb "" separation off --yes --take-work
rb j separation on; sleep 1
# --- backup and restore: the programs of the backup run in the apps
mkdir -p "$APPS/claude/home/.claude/projects/p" "$APPS/codex/home/.codex/sessions"
echo '{"a": 1}' > "$APPS/claude/home/.claude/settings.json"; echo said > "$APPS/claude/home/.claude/projects/p/s.jsonl"
echo said > "$APPS/codex/home/.codex/sessions/s.jsonl"; echo made > "$APPS/claude/work/proj/d"
BKPW="test" rb "" backup "$T/backup" --chats --work
check "backup über die Apps, ohne su"                      "0 0" "$RC $(called '^su')"
check "Die Logins liegen nicht offen in der Sicherung"     0 "$(grep -rl login "$T/backup" | wc -l)"
echo '{"a": 2}' > "$APPS/claude/home/.claude/settings.json"; echo other > "$APPS/codex/home/.codex/auth.json"
rm "$APPS/claude/home/.claude/projects/p/s.jsonl" "$APPS/codex/home/.codex/sessions/s.jsonl"; rm -r "$APPS/claude/work/proj"
touch "$APPS/codex.busy"
BKPW="test" rb "" restore "$T/backup" --yes
check "restore, eine Sitzung läuft: nichts zurückgespielt" "1 1 other" "$RC $(said 'läuft noch eine Sitzung von codex') $(cat "$APPS/codex/home/.codex/auth.json")"
rm "$APPS/codex.busy"
BKPW="test" rb "" restore "$T/backup" --yes
check "restore: Einstellungen und Logins sind zurück"      '0 {"a": 1} login' \
      "$RC $(cat "$APPS/claude/home/.claude/settings.json") $(cat "$APPS/codex/home/.codex/auth.json")"
check "restore: Gespräche und Arbeit sind zurück"          "said said made" \
      "$(cat "$APPS/claude/home/.claude/projects/p/s.jsonl" "$APPS/codex/home/.codex/sessions/s.jsonl" "$APPS/claude/work/proj/d" 2>&1 | paste -sd ' ')"
check "Nach restore geht wieder eine Sitzung"              nein "$(there "$CFG/separation.lock")"

head -c 5500000 /dev/zero > "$APPS/claude/work/big"
mkdir -p "$APPS/claude/home/.local/share/claude" && head -c 5500000 /dev/zero > "$APPS/claude/home/.local/share/claude/program"     # does not count
FREE=500000 rb "" separation off --yes
check "off, zu wenig Platz: nichts geholt, die Trennung bleibt" "1 1 0 ja" \
      "$RC $(said 'Zu wenig Platz für das Zurückholen: rund 5 MB') $(called ' tar ') $(there "$CFG/separation")"
rm "$APPS/claude/work/big"
echo new > "$APPS/claude/work/proj/c"; echo later > "$APPS/claude/home/.claude/talk"; touch -d '+1 minute' "$APPS/claude/home/.claude/talk"
touch "$APPS/codex.busy"
rb "" separation off --yes
check "Eine Sitzung läuft: off ändert nichts"              "1 1 ja" "$RC $(said 'läuft noch eine Sitzung von codex') $(there "$CFG/separation")"
rm "$APPS/codex.busy"; touch "$APPS/codex.missing"
rb "" separation off --yes
check "Eine App antwortet nicht: off ändert nichts"        "1 ja" "$RC $(there "$CFG/separation")"
rm "$APPS/codex.missing"
rb "" separation off --yes
check "off: Arbeit und Gespräche sind zurück"              "0 new later nein" "$RC $(cat "$OLD/root/work/proj/c") $(cat "$OLD/root/.claude/talk") $(there "$CFG/separation")"
check "off: die Programme des Agenten bleiben in der App"  nein "$(there "$OLD/root/.local/share/claude")"
check "off: in Termux bleibt keine Kopie der Homes"        "nein nein" "$(there "$H/.rootbridge-agents/home" "$H/.rootbridge-agents/workdirs")"
check "off: die Shell-Datei, die keiner änderte, kommt nicht mit" nein "$(there "$OLD/root/.bashrc-codex")"
rb j separation setup
check "Nach off: kein neues Einrichten, on führt zurück" "1 1 0" "$RC $(said 'rootbridge separation on') $(called unpack)"
rb j separation on
check "on: beide laufen wieder in ihren Apps"              "0 claude,codex" "$RC $(paste -sd, "$CFG/separation")"
check "on ohne Änderung: der Arbeitsordner bleibt, nichts übernommen" "1 2" "$(said 'seit dem letzten Mal unverändert') $(said ': 0 Dateien übernommen, 0 ältere')"
rb "" separation off --yes; sleep 1
echo there > "$OLD/root/.claude/talk"; touch -d '+2 minutes' "$OLD/root/.claude/talk"; echo there > "$OLD/root/.codex/s.jsonl"; echo other-login > "$OLD/root/.codex/auth.json"; echo there > "$OLD/root/work/proj/e"; rm "$OLD/root/work/proj/c"
echo old > "$OLD/root/other-file"; mkdir -p "$OLD/root/.codex/packages"; echo x > "$OLD/root/.codex/packages/p"
FREE=500000 rb j separation on
check "on, zu wenig Platz: nichts geändert, nicht getrennt" "1 1 later nein" "$RC $(said 'Zu wenig Platz') $(cat "$APPS/claude/home/.claude/talk") $(there "$CFG/separation")"
rb n separation on
check "on, Antwort nein: nichts geändert"                  "0 nein 0" "$RC $(there "$CFG/separation") $(called ' run ')"
rb j separation on
check "on: Gespräche jedes Agenten kommen in seine App, ohne su" "0 there there 0" "$RC $(cat "$APPS/claude/home/.claude/talk") $(cat "$APPS/codex/home/.codex/s.jsonl") $(called '^su')"
check "on: Codex behält seine Anmeldung, Programme und Fremdes bleiben draußen" "login nein nein nein" \
      "$(cat "$APPS/codex/home/.codex/auth.json") $(there "$APPS/codex/home/.codex/packages/p" "$APPS/claude/home/other-file" "$APPS/claude/home/.codex/s.jsonl")"
check "on: die Arbeit ist die aus dem gemeinsamen Gast, die bisherige gesichert" "there nein new" \
      "$(cat "$APPS/claude/work/proj/e") $(there "$APPS/claude/work/proj/c") $(cat "$APPS"/claude/home/.rootbridge-vor-hinweg/*/work/proj/c)"
check "on: kein Zwischenordner bleibt, auch nicht in Termux" "nein nein nein" "$(there "$APPS/claude/home/.rootbridge-hinweg" "$APPS/codex/home/.rootbridge-hinweg" "$H/.rootbridge-agents/.claude-newest")"
echo new > "$APPS/claude/work/proj/c"
rb "" separation off --yes; sleep 1; echo here > "$APPS/claude/work/proj/f"; echo there > "$OLD/root/work/proj/g"
check "off danach: die Sicherung des Hinwegs bleibt in der App" "0 nein" "$RC $(there "$OLD/root/.rootbridge-vor-hinweg")"
rb "" separation on --yes
check "on, beide Seiten geändert: Fehler, nicht getrennt"  "1 1 nein" "$RC $(said 'on --keep-work') $(there "$CFG/separation")"
rb "" separation on --yes --keep-work
check "on --keep-work: die Arbeit in der App bleibt"       "0 here nein" "$RC $(cat "$APPS/claude/work/proj/f") $(there "$APPS/claude/work/proj/g")"
rm "$APPS/claude/work/proj/f"
rb j separation remove
check "remove, solange sie getrennt laufen: abgelehnt"     "1 0" "$RC $(called ' remove ')"
echo mine > "$APPS/codex/work/m"; touch "$APPS/codex.busy"
rb "" separation work
check "work, eine Sitzung läuft: nichts kopiert"           "1 nein" "$RC $(there "$OLD/root/work-from-claude")"
rm "$APPS/codex.busy"
FREE=500000 rb "" separation work
check "work, zu wenig Platz: nichts kopiert"               "1 1 nein" "$RC $(said 'Zu wenig Platz') $(there "$OLD/root/work-from-claude")"
rb "" separation work
check "work: die Ordner beider Agenten im gemeinsamen Gast"      "0 new mine" "$RC $(cat "$OLD/root/work-from-claude/proj/c") $(cat "$OLD/root/work-from-codex/m")"
rb "" separation off --yes --take-work
rb j separation remove
check "remove mit Arbeit darin: abgelehnt"                 "1 1 ja" "$RC $(said 'discard-work') $(there "$APPS/codex/work/m")"
mkdir "$T/live"; for a in claude codex; do mv "$APPS/$a/work" "$T/live/$a"; mkdir "$APPS/$a/work"; done
rb j separation remove
check "remove, nur in der Sicherung des Hinwegs liegt noch Arbeit: abgelehnt" "1 1 0" "$RC $(said 'die separation on ersetzt hat') $(called ' remove ')"
for a in claude codex; do rmdir "$APPS/$a/work"; mv "$T/live/$a" "$APPS/$a/work"; done
rb j separation remove --discard-work
check "remove --discard-work: Apps leer, Markierungen weg" "0 nein nein nein nein nein" \
      "$RC $(there "$APPS/claude" "$APPS/codex" "$H/.rootbridge-agents" "$CFG/separation-apps" "$CFG/separation-copy")"

# --- a copy that fails
rm "$APPS/claude.secret"
rb n separation setup
check "Eine neu installierte App wird neu gekoppelt, die andere nicht" "0 1 0" "$RC $(called '^claude pair') $(called '^codex pair')"
touch "$APPS/codex.missing"; rb j separation setup
check "Eine App, die gekoppelt war, antwortet nicht: nichts kopiert" "1 1 0" "$RC $(said 'war gekoppelt und antwortet nicht') $(called unpack)"
rm "$CFG/app-secrets/codex"; rb n separation setup
check "Eine App, die nie gekoppelt war, antwortet nicht: übersprungen" "0 1 1" "$RC $(said 'codex: übersprungen') $(said 'Gastes (claude)')"
rm "$APPS/codex.missing"
touch "$APPS/codex.full"; echo old > "$T/daemon.log"
cp "$OLD/etc/termux-rootbridge.conf" "$T/conf"; echo 'TOOL_CODEX=off' > "$OLD/etc/termux-rootbridge.conf"      # an installation with Claude alone
rb j separation setup
check "Codex passt nicht: der Daemon kennt trotzdem die Ordner von Claude" "$H/.rootbridge-agents" "$(tail -n 1 "$T/daemon.log")"
check "Codex passt nicht: Claude läuft getrennt, in der App von Codex bleibt nichts" "1 claude nein" "$RC $(paste -sd, "$CFG/separation") $(there "$APPS/codex")"
check "Kein Werkzeug zum Prüfen beim Einrichten: niemand prüft" "ja 0" "$(there "$H/.rootbridge-agents/reviewers") $(grep -c . "$H/.rootbridge-agents/reviewers")"
cp "$T/conf" "$OLD/etc/termux-rootbridge.conf"
rm "$APPS/codex.full"
rb j separation setup
check "Der nächste Lauf holt Codex nach"                   "0 claude,codex 0" "$RC $(paste -sd, "$CFG/separation") $(called '^claude unpack')"

mv "$T/app.apk" "$T/away.apk"; rb j separation setup; mv "$T/away.apk" "$T/app.apk"
check "Die Signatur der App lässt sich nicht prüfen: Abbruch" "1 1 0" "$RC $(said 'ließ sich nicht prüfen') $(called unpack)"

# --- a copy of root is there
rm "$CFG/separation-apps"
rb j separation setup
check "Eine Kopie von Root: ohne Root nichts"              "1 1 0" "$RC $(said 'Android-Root gehört') $(called unpack)"
finish
