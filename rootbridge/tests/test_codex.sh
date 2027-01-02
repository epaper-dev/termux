#!/usr/bin/env bash
# Test: Codex next to Claude Code (and Claude Code or Codex alone).
#   1. guest installer (staging root): Codex hook in the managed settings, scripts, config keys, bashrc block;
#      --codex no, --claude no (Codex only), both off, --codex-update, a second run changes nothing, uninstall,
#      --codex-bypass (the flag, own arguments stay; the managed notice hook in requirements.toml, an own one stays untouched),
#      --guidelines (code quality block in CLAUDE.md / AGENTS.md, own text stays, off, uninstall)
#   2. rootbridge-update with stub claude / codex: what runs, in which order, the stamps, the modes, tools that
#      are off or missing, a failing step never stops the rest, two runs at once do the work once
#   3. rootbridge-codex with stubs: apt and the update come before Codex, working directory, CODEX_ARGS, exit
#   4. rootbridge-claude hands the update to rootbridge-update and passes the emergency switch on
#   5. the rootbridge command (stub tmux / proot-distro): windows, default tool, codex-login, codex-off / codex-on,
#      status
#   6. install.sh (stub proot-distro, fake HOME/PREFIX): --no-claude / --no-codex / --codex-update, the choice is
#      stored, the Codex widget, switching a tool off removes its widget
# The hook script itself is tested in test_codex_precommit.py. Nothing real is touched: never the real claude or
# codex (their paths are set through ROOTBRIDGE_*_BIN and the PATH of the stubs holds only symlinks to basic tools).
#   bash tests/test_codex.sh
set -u

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
# shellcheck source=lib.sh
. "$ROOT/tests/lib.sh"
GUEST="$ROOT/guest/install-guest.sh"
UPDATE="$ROOT/guest/bin/rootbridge-update"
CODEXBIN="$ROOT/guest/bin/rootbridge-codex"
CLAUDEBIN="$ROOT/guest/bin/rootbridge-claude"
INSTALL="$ROOT/install.sh"
UNINSTALL="$ROOT/uninstall.sh"

T="$(mktemp -d)"
cleanup() {
    local p
    p="$(cat "$T/bridge/.lock/pid" 2>/dev/null)"
    [ -n "$p" ] && kill "$p" 2>/dev/null
    rm -rf "$T"
}
trap cleanup EXIT
export ROOTBRIDGE_GUEST_HOME=/home/tester

count() { local n; n="$(grep -c -- "$2" "$1" 2>/dev/null)"; echo "${n:-0}"; }   # count <file> <text>: lines containing it (0 if the file is gone)
has() { [ -e "$1" ] && echo ja || echo nein; }

for f in "$UPDATE" "$CODEXBIN" "$CLAUDEBIN" "$GUEST" "$INSTALL" "$ROOT/termux/bin/rootbridge" "$ROOT/termux/shortcuts/codex"; do
    bash -n "$f" 2>/dev/null
    check "Syntax in Ordnung: ${f#"$ROOT"/}" 0 "$?"
done

# =========================================================================== 1. guest installer
ginstall() {   # ginstall <stage> [args...]
    local stage="$1"; shift
    bash "$GUEST" --root "$stage" --autonomous no "$@" > "$T/guest.log" 2>&1
}
gconf() { printf '%s' "$1/etc/termux-rootbridge.conf"; }
gval() { sed -n "s/^$2=//p" "$(gconf "$1")" | tail -n 1; }
msum() {   # one line about the managed settings of a stage
    python3 -I - "$1/etc/claude-code/managed-settings.json" <<'PY'
import json, sys
try:
    d = json.load(open(sys.argv[1]))
except OSError:
    print("keine Datei")
    sys.exit()
# the hooks of reading aloud (voice, test_voice.sh) are not counted here
pre = [e for e in d.get("hooks", {}).get("PreToolUse", []) if not any("speak.py" in h.get("command", "") for h in e.get("hooks", []))]
cmds = [h for e in pre for h in e.get("hooks", [])]
codex = [h for h in cmds if "codex-precommit-review.py" in h.get("command", "")]
hooks = d.get("hooks", {})
notice = [h for event in hooks.values() for e in event for h in e.get("hooks", []) if "rootbridge-hook.py" in h.get("command", "")]
prompt = [e for e in hooks.get("UserPromptSubmit", []) if not any("speak.py" in h.get("command", "") for h in e.get("hooks", []))]
print("pre=%d codex=%d notice=%d post=%d prompt=%d timeout=%s onFailure=%s" % (
    len(pre), len(codex), len(notice), len(hooks.get("PostToolUse", [])), len(prompt),
    codex[0].get("timeout") if codex else "-", codex[0].get("onFailure") if codex else "-"))
PY
}
bashrc() { printf '%s' "$1/home/tester/.bashrc"; }
plugins() {
    python3 -I - "$1/etc/claude-code/managed-settings.json" <<'PY'
import json, sys
try:
    d = json.load(open(sys.argv[1]))
except FileNotFoundError:
    d = {}
m = d.get("extraKnownMarketplaces", {}).get("openai-codex", {})
foreign = (d.get("enabledPlugins", {}).get("other@team") is False
           and d.get("extraKnownMarketplaces", {}).get("team") == {"source": {"source": "directory", "path": "/opt/team"}})
print(d.get("enabledPlugins", {}).get("codex@openai-codex"), m.get("source", {}).get("url", "-"), m.get("autoUpdate", "-"), foreign)
PY
}

S="$T/g1"
mkdir -p "$S/etc/claude-code"
cat > "$S/etc/claude-code/managed-settings.json" <<'EOF'
{"enabledPlugins":{"other@team":false},"extraKnownMarketplaces":{"team":{"source":{"source":"directory","path":"/opt/team"}}}}
EOF
ginstall "$S"
check "Gast ohne Option: Installer läuft"                  0 "$?"
check "Gast: TOOL_CLAUDE=on"                               on "$(gval "$S" TOOL_CLAUDE)"
check "Gast: TOOL_CODEX=on"                                on "$(gval "$S" TOOL_CODEX)"
check "Gast: CODEX_UPDATE=6h als Standard"                 6h "$(gval "$S" CODEX_UPDATE)"
check "Gast: Hooks der Managed Settings"                   "pre=1 codex=1 notice=2 post=2 prompt=1 timeout=1560 onFailure=block" "$(msum "$S")"
check "Gast: Plugin für Claude-Start deklariert, andere Einträge bleiben" "True https://github.com/openai/codex-plugin-cc.git False True" "$(plugins "$S")"
for f in usr/local/bin/rootbridge-codex usr/local/bin/rootbridge-update usr/local/bin/rootbridge-claude \
         usr/local/lib/termux-rootbridge/codex-precommit-review.py usr/local/lib/termux-rootbridge/rootbridge-hook.py; do
    check "Gast: $f installiert"                           ja "$(has "$S/$f")"
done
check "Gast: Unterhaltungsprüfung installiert" ja "$(has "$S/usr/local/lib/termux-rootbridge/claude-conversation.py")"
check "Gast: rootbridge-codex hat den Gast-Shebang"        "#!/bin/bash" "$(head -n 1 "$S/usr/local/bin/rootbridge-codex")"
# put() rewrites only the shebang line for the guest: the rest is the script of the repo, byte for byte
check "Gast: Hook-Skript ist das aus dem Repo (ab Zeile 2)" 0 "$(cmp -s <(tail -n +2 "$ROOT/guest/claude/codex-precommit-review.py") <(tail -n +2 "$S/usr/local/lib/termux-rootbridge/codex-precommit-review.py"); echo $?)"
check "Gast: bashrc hat claude()"                          1 "$(count "$(bashrc "$S")" '^claude() {')"
check "Gast: bashrc hat codex()"                           1 "$(count "$(bashrc "$S")" '^codex() { BROWSER=')"
check "Gast: Hook-Befehl hat den Marker (Deinstallation findet ihn)" 1 "$(count "$S/etc/claude-code/managed-settings.json" 'termux-rootbridge/codex-precommit-review.py')"

before="$(cksum < "$(gconf "$S")")$(cksum < "$S/etc/claude-code/managed-settings.json")"
ginstall "$S"
check "Gast zweiter Lauf: Konfig und Managed Settings unverändert" "$before" "$(cksum < "$(gconf "$S")")$(cksum < "$S/etc/claude-code/managed-settings.json")"
check "Gast zweiter Lauf: Hook genau einmal"               "pre=1 codex=1 notice=2 post=2 prompt=1 timeout=1560 onFailure=block" "$(msum "$S")"

# --- --codex no
ginstall "$S" --codex no
check "Gast --codex no: Installer läuft"                   0 "$?"
check "Gast --codex no: TOOL_CODEX=off"                    off "$(gval "$S" TOOL_CODEX)"
check "Gast --codex no: kein Codex-Hook, Melde-Hook bleibt"     "pre=0 codex=0 notice=2 post=2 prompt=1 timeout=- onFailure=-" "$(msum "$S")"
check "Gast --codex no: eigene Plugin-Deklaration weg, andere bleiben" "None - - True" "$(plugins "$S")"
check "Gast --codex no: rootbridge-codex entfernt"         nein "$(has "$S/usr/local/bin/rootbridge-codex")"
check "Gast --codex no: Hook-Skript entfernt"              nein "$(has "$S/usr/local/lib/termux-rootbridge/codex-precommit-review.py")"
check "Gast --codex no: kein codex() in der bashrc"        0 "$(count "$(bashrc "$S")" '^codex()')"
check "Gast --codex no: claude() bleibt"                   1 "$(count "$(bashrc "$S")" '^claude() {')"
ginstall "$S"
check "Gast ohne Option danach: die Wahl bleibt (aus)"     off "$(gval "$S" TOOL_CODEX)"
check "Gast ohne Option danach: weiter kein Codex-Hook"    "pre=0 codex=0 notice=2 post=2 prompt=1 timeout=- onFailure=-" "$(msum "$S")"
ginstall "$S" --codex yes
check "Gast --codex yes: Hook wieder da"                   "pre=1 codex=1 notice=2 post=2 prompt=1 timeout=1560 onFailure=block" "$(msum "$S")"
check "Gast --codex yes: TOOL_CODEX=on"                    on "$(gval "$S" TOOL_CODEX)"
check "Gast --codex yes: Plugin-Deklaration wieder da" "True https://github.com/openai/codex-plugin-cc.git False True" "$(plugins "$S")"

# --- Codex only
S2="$T/g2"
ginstall "$S2" --autonomous yes --claude no
check "Gast --claude no: Installer läuft"                  0 "$?"
check "Gast --claude no: TOOL_CLAUDE=off"                  off "$(gval "$S2" TOOL_CLAUDE)"
check "Gast --claude no: Codex bleibt"                     on "$(gval "$S2" TOOL_CODEX)"
check "Gast --claude no: keine Managed Settings"           "keine Datei" "$(msum "$S2")"
check "Gast --claude no: keine Plugin-Deklaration" "None - - False" "$(plugins "$S2")"
check "Gast --claude no: kein rootbridge-claude"           nein "$(has "$S2/usr/local/bin/rootbridge-claude")"
# the notice hook stays with Codex alone (it hands the refusals of the daemon to Codex)
check "Gast --claude no: Melde-Hook bleibt, kein Login-Hook, kein Codex-Hook" "ja nein nein" \
      "$(has "$S2/usr/local/lib/termux-rootbridge/rootbridge-hook.py") $(has "$S2/usr/local/lib/termux-rootbridge/auth-url-hook.py") $(has "$S2/usr/local/lib/termux-rootbridge/codex-precommit-review.py")"
check "Gast --claude no: rootbridge-codex und -update da"  "ja ja" "$(has "$S2/usr/local/bin/rootbridge-codex") $(has "$S2/usr/local/bin/rootbridge-update")"
check "Gast --claude no: keine Claude-Einstellungen"       nein "$(has "$S2/home/tester/.claude/settings.json")"
check "Gast --claude no: bashrc nur mit codex()"           "0 1" "$(count "$(bashrc "$S2")" '^claude()') $(count "$(bashrc "$S2")" '^codex()')"
check "Gast --claude no: PATH-Zeile in der bashrc"         1 "$(count "$(bashrc "$S2")" '^case ":\$PATH:" in .*local/bin')"
check "Gast --claude no: keine CLAUDE_ARGS"                0 "$(count "$(gconf "$S2")" '^CLAUDE_ARGS=')"
check "Gast --claude no: Arbeitsordner trotzdem da"        ja "$(has "$S2/root/work")"
ginstall "$S2" --claude yes
check "Gast --claude yes danach: Managed Settings mit beiden Hooks" "pre=1 codex=1 notice=2 post=2 prompt=1 timeout=1560 onFailure=block" "$(msum "$S2")"
ginstall "$S2" --claude no
check "Gast --claude no nach beiden Tools: Plugin-Deklaration entfernt" "None - - False" "$(plugins "$S2")"

# --- both off, option values
ginstall "$T/g3" --claude no --codex no
check "Gast beides aus: Code 2"                            2 "$?"
check "Gast beides aus: Meldung"                           1 "$(count "$T/guest.log" 'Mindestens eines')"
ginstall "$T/g3" --codex maybe
check "Gast --codex maybe: Code 2"                         2 "$?"
ginstall "$T/g4" --codex-update daily
check "Gast --codex-update daily: CODEX_UPDATE=daily"      daily "$(gval "$T/g4" CODEX_UPDATE)"
ginstall "$T/g4" --codex-update bogus
check "Gast --codex-update bogus: Code 2"                  2 "$?"
ginstall "$T/g4"
check "Gast ohne Option: CODEX_UPDATE bleibt"              daily "$(gval "$T/g4" CODEX_UPDATE)"

# --- Codex without its own sandbox (--codex-bypass): the flag, and the managed notice hook of Codex (requirements.toml)
BYP="$T/gbyp"; BREQ="$BYP/etc/codex/requirements.toml"; BFLAG="--dangerously-bypass-approvals-and-sandbox"
ginstall "$BYP" --codex yes
check "Bypass Standard: Installer läuft"                   0 "$?"
check "Bypass Standard: CODEX_ARGS mit dem Flag"           "\"$BFLAG\"" "$(gval "$BYP" CODEX_ARGS)"
check "Bypass Standard: Melde-Hook installiert, die alten Wächter nicht" "ja nein nein" "$(has "$BYP/usr/local/lib/termux-rootbridge/rootbridge-hook.py") $(has "$BYP/usr/local/lib/termux-rootbridge/android-root-guard.py") $(has "$BYP/usr/local/lib/termux-rootbridge/codex-root-guard.py")"
check "Bypass Standard: requirements.toml mit managed_dir, PostToolUse und UserPromptSubmit" "1 1 1 2" \
      "$(count "$BREQ" '^managed_dir = "/usr/local/lib/termux-rootbridge"') $(count "$BREQ" '^\[\[hooks.PostToolUse\]\]') $(count "$BREQ" '^\[\[hooks.UserPromptSubmit\]\]') $(count "$BREQ" 'rootbridge-hook.py"$')"
check "Bypass Standard: requirements.toml ist gültiges TOML" "ok" "$(python3 -I -c "import sys,tomllib;d=tomllib.load(open(sys.argv[1],'rb'))['hooks'];print('ok' if d['PostToolUse'][0]['matcher']=='Bash' and d['UserPromptSubmit'][0]['hooks'][0]['timeout']==15 else 'falsch')" "$BREQ" 2>&1 | tail -n 1)"
ginstall "$BYP" --codex yes
check "Bypass zweiter Lauf: CODEX_ARGS bleibt einmal"      1 "$(count "$(gconf "$BYP")" '^CODEX_ARGS=')"
check "Bypass zweiter Lauf: keine Sicherung der requirements.toml" nein "$(has "$BYP/etc/codex/requirements.toml.bak-"*)"
# the user's own arguments stay, the flag is added once and taken out again
printf 'CODEX_ARGS="--model gpt-test"\n' >> "$(gconf "$BYP")"
sed -i '/^CODEX_ARGS="--dangerously/d' "$(gconf "$BYP")"
ginstall "$BYP" --codex yes
check "Bypass mit eigenen Argumenten: beide stehen da"     "\"--model gpt-test $BFLAG\"" "$(gval "$BYP" CODEX_ARGS)"
ginstall "$BYP" --codex yes --codex-bypass no
check "--codex-bypass no: nur das Flag geht"               "\"--model gpt-test\"" "$(gval "$BYP" CODEX_ARGS)"
check "--codex-bypass no: CODEX_BYPASS=off"                off "$(gval "$BYP" CODEX_BYPASS)"
check "--codex-bypass no: der Melde-Hook bleibt (er hängt nicht am Flag)" "ja ja" "$(has "$BYP/usr/local/lib/termux-rootbridge/rootbridge-hook.py") $(has "$BREQ")"
ginstall "$BYP" --codex yes
check "Bypass ohne Option danach: die Wahl bleibt (aus)"   "\"--model gpt-test\"" "$(gval "$BYP" CODEX_ARGS)"
ginstall "$BYP" --codex yes --codex-bypass yes
check "--codex-bypass yes: das Flag ist wieder da"         "\"--model gpt-test $BFLAG\"" "$(gval "$BYP" CODEX_ARGS)"
ginstall "$BYP" --codex-bypass maybe
check "--codex-bypass maybe: Code 2"                       2 "$?"
# a requirements.toml of your own is never touched (the flag does not depend on it)
OWN="$T/gown"; mkdir -p "$OWN/etc/codex"; printf '[features]\nhooks = true\n' > "$OWN/etc/codex/requirements.toml"
ginstall "$OWN" --codex yes
check "Eigene requirements.toml: bleibt unverändert"       "[features] hooks = true" "$(tr '\n' ' ' < "$OWN/etc/codex/requirements.toml" | sed 's/ $//')"
check "Eigene requirements.toml: Hinweis in der Ausgabe"   1 "$(count "$T/guest.log" 'enthält eigene Einstellungen')"
check "Eigene requirements.toml: das Flag wird trotzdem gesetzt" "\"$BFLAG\"" "$(gval "$OWN" CODEX_ARGS)"
# no Codex: no flag, no requirements.toml
ginstall "$T/gnocodex" --codex no
check "--codex no: keine requirements.toml, kein Flag"     "nein " "$(has "$T/gnocodex/etc/codex/requirements.toml") $(gval "$T/gnocodex" CODEX_ARGS)"

# --- code quality guidelines (--guidelines): a marked block in ~/.claude/CLAUDE.md and ~/.codex/AGENTS.md (without voice: its text would share the block, see test_voice.sh)
GL="$T/ggl"; GLC="$GL/home/tester/.claude/CLAUDE.md"; GLA="$GL/home/tester/.codex/AGENTS.md"
GLB='<!-- >>> termux-rootbridge >>> -->'
ginstall "$GL" --voice no
check "Richtlinien Standard: Installer läuft"              0 "$?"
check "Richtlinien Standard: beide Dateien mit Block"      "1 1" "$(count "$GLC" "$GLB") $(count "$GLA" "$GLB")"
check "Richtlinien Standard: Claude-Text in CLAUDE.md, Codex-Text in AGENTS.md" "1 0 1 0" \
      "$(count "$GLC" '^## Code quality requirements') $(count "$GLC" '^## Code Quality') $(count "$GLA" '^## Code Quality') $(count "$GLA" '^## Code quality requirements')"
check "Richtlinien Standard: die Versionsnummern auch, in beiden" "1 1" "$(count "$GLC" '^## Version Numbers') $(count "$GLA" '^## Version Numbers')"
cp "$GLC" "$T/gl.before"
ginstall "$GL" --voice no
check "Richtlinien zweiter Lauf: Datei unverändert, keine Sicherung" "ja nein" "$(cmp -s "$GLC" "$T/gl.before" && echo ja || echo nein) $(has "$GLC.bak-"*)"
{ printf '# Mein Text\nbleibt\n\n'; cat "$GLC"; } > "$T/gl.mine" && cp "$T/gl.mine" "$GLC"
ginstall "$GL" --voice no
check "Richtlinien mit eigenem Text: der bleibt, der Block einmal" "1 1" "$(count "$GLC" '^# Mein Text') $(count "$GLC" "$GLB")"
ginstall "$GL" --voice no --guidelines no
check "--guidelines no: Block aus CLAUDE.md weg, eigener Text bleibt" "0 1" "$(count "$GLC" "$GLB") $(count "$GLC" '^# Mein Text')"
check "--guidelines no: AGENTS.md (nur unser Block) ganz weg" nein "$(has "$GLA")"
check "--guidelines no: GUIDELINES=off"                    off "$(gval "$GL" GUIDELINES)"
ginstall "$GL" --voice no
check "Richtlinien ohne Option danach: die Wahl bleibt (aus)" "0 nein" "$(count "$GLC" "$GLB") $(has "$GLA")"
ginstall "$GL" --voice no --guidelines yes --codex no
check "--guidelines yes --codex no: nur der Claude-Block"  "1 nein" "$(count "$GLC" "$GLB") $(has "$GLA")"
ginstall "$GL" --voice no --guidelines maybe
check "--guidelines maybe: Code 2"                         2 "$?"
bash "$GUEST" --root "$GL" --uninstall > "$T/guest.log" 2>&1
check "Richtlinien Deinstallation: Block weg, eigener Text bleibt" "0 1" "$(count "$GLC" "$GLB") $(count "$GLC" '^# Mein Text')"

# --- uninstall
bash "$GUEST" --root "$S" --uninstall > "$T/guest.log" 2>&1
check "Gast Deinstallation: läuft"                         0 "$?"
check "Gast Deinstallation: rootbridge-codex und -update weg" "nein nein" "$(has "$S/usr/local/bin/rootbridge-codex") $(has "$S/usr/local/bin/rootbridge-update")"
check "Gast Deinstallation: kein Codex-Hook mehr"          0 "$(count "$S/etc/claude-code/managed-settings.json" 'codex-precommit-review')"
check "Gast Deinstallation: eigene Plugin-Deklaration weg, andere bleiben" "None - - True" "$(plugins "$S")"
check "Gast Deinstallation: Hook-Skript weg"               nein "$(has "$S/usr/local/lib/termux-rootbridge/codex-precommit-review.py")"
check "Gast Deinstallation: requirements.toml und /etc/codex weg" "nein nein" "$(has "$S/etc/codex/requirements.toml") $(has "$S/etc/codex")"

# =========================================================================== 2. rootbridge-update
UB="$T/ubin"; mkdir -p "$UB"
for c in bash sed date head tail flock mkdir dirname cat tr sleep env rm; do
    r="$(command -v "$c")" && ln -sf "$r" "$UB/$c"
done
cat > "$UB/timeout" <<'EOF'
#!/bin/bash
shift
exec "$@"
EOF
chmod +x "$UB/timeout"
cat > "$UB/claude" <<'EOF'
#!/bin/bash
echo "claude $*" >> "$STUB_LOG"
case "$*" in
    update) [ -z "${STUB_CLAUDE_FAIL:-}" ] || exit 1 ;;
    *) exit 99 ;;
esac
exit 0
EOF
cat > "$UB/codex" <<'EOF'
#!/bin/bash
echo "codex $*" >> "$STUB_LOG"
[ -z "${STUB_SLEEP:-}" ] || sleep "$STUB_SLEEP"
[ -z "${STUB_CODEX_FAIL:-}" ] || exit 1
exit 0
EOF
chmod +x "$UB/claude" "$UB/codex"
USTATE="$T/ustate"; UCONF="$T/u.conf"; ULOG="$T/u.log"
mkdir -p "$T/update-home"
ureset() { rm -rf "$USTATE"; : > "$ULOG"; printf '%s\n' "$@" > "$UCONF"; }
urun() {   # urun [VAR=value ...]: one run of the real rootbridge-update with the stubs; output in $T/u.out
    env -i HOME="$T/update-home" PATH="$UB" ROOTBRIDGE_UPDATE_KEEP_PATH=1 ROOTBRIDGE_CONF="$UCONF" ROOTBRIDGE_GUEST_LIB="$ROOTBRIDGE_GUEST_LIB" ROOTBRIDGE_STATE_DIR="$USTATE" \
        ROOTBRIDGE_CLAUDE_BIN="$UB/claude" ROOTBRIDGE_CODEX_BIN="$UB/codex" STUB_LOG="$ULOG" "$@" \
        "$(command -v bash)" "$UPDATE" > "$T/u.out" 2>&1
    URC=$?
}
stamps() { ( cd "$USTATE" 2>/dev/null && ls *-update-last-success 2>/dev/null | sed 's/-update-last-success//' | tr '\n' ' ' ); }
runs() { count "$ULOG" "^$1"; }

ureset ""
urun
check "update: Exit 0"                                     0 "$URC"
check "update: claude update läuft"                        1 "$(runs 'claude update$')"
check "update: codex update läuft"                         1 "$(runs 'codex update$')"
check "update: keine Plugin-Befehle beim Start"             0 "$(runs 'claude plugin ')"
check "update: Reihenfolge claude, codex"                   "claude update|codex update" "$(paste -sd'|' "$ULOG")"
check "update: zwei Stempel"                               "claude codex " "$(stamps)"
check "update: kein Plugin-Update-Log"                      nein "$(has "$USTATE/codex-plugin-update.log")"
: > "$ULOG"; urun
check "update zweiter Lauf: nichts läuft"                  0 "$(wc -l < "$ULOG" | tr -d ' ')"
check "update zweiter Lauf: zwei Hinweise 'übersprungen'"  2 "$(count "$T/u.out" 'übersprungen')"

# Each CLI keeps its own six-hour window.
for tool in claude codex; do
    for age in 21540 21660; do
        ureset ""; urun
        printf '%s\n' "$(( $(date +%s) - age ))" > "$USTATE/$tool-update-last-success"
        : > "$ULOG"; urun
        expected=0; [ "$age" -lt 21600 ] || expected=1
        check "$tool nach $age Sekunden: Sechs-Stunden-Fenster" "$expected" "$(runs "$tool update$")"
        check "$tool nach $age Sekunden: nur fälliges Update" "$expected" "$(wc -l < "$ULOG" | tr -d ' ')"
    done
done

# Existing installations may retain a plugin stamp; it must not trigger plugin management even in always mode.
for age in 0 21660; do
    ureset "CLAUDE_UPDATE=always" "CODEX_UPDATE=always"
    mkdir -p "$USTATE"
    old_stamp="$(( $(date +%s) - age ))"
    printf '%s\n' "$old_stamp" > "$USTATE/codex-plugin-update-last-success"
    urun
    check "Alter Plugin-Stempel ($age Sekunden): nur CLI-Updates" "claude update|codex update" "$(paste -sd'|' "$ULOG")"
    check "Alter Plugin-Stempel ($age Sekunden): unverändert" "$old_stamp" "$(cat "$USTATE/codex-plugin-update-last-success")"
    check "Alter Plugin-Stempel ($age Sekunden): kein Plugin-Log" nein "$(has "$USTATE/codex-plugin-update.log")"
done

ureset "CODEX_UPDATE=off"; urun
check "update CODEX_UPDATE=off: nur claude update"         "claude update" "$(paste -sd'|' "$ULOG")"
ureset "CLAUDE_UPDATE=off" "CODEX_UPDATE=always"; urun
check "update CLAUDE_UPDATE=off: nur codex update"           "codex update" "$(paste -sd'|' "$ULOG")"
: > "$ULOG"; urun
check "update CODEX_UPDATE=always: läuft jedes Mal"        1 "$(wc -l < "$ULOG" | tr -d ' ')"
ureset "TOOL_CODEX=off"; urun
check "update TOOL_CODEX=off: nur claude update, kein Plugin" "claude update" "$(paste -sd'|' "$ULOG")"
ureset "TOOL_CLAUDE=off"; urun
check "update TOOL_CLAUDE=off: nur codex update, kein Plugin" "codex update" "$(paste -sd'|' "$ULOG")"
ureset "CODEX_UPDATE=3h"; urun
check "update CODEX_UPDATE=3h: läuft"                      2 "$(count "$ULOG" '^claude\|^codex')"
ureset "CODEX_UPDATE=bogus"; urun
check "update CODEX_UPDATE=bogus: Hinweis, claude läuft"   "claude update" "$(paste -sd'|' "$ULOG")"
check "update CODEX_UPDATE=bogus: Meldung"                 1 "$(count "$T/u.out" 'unbekannter Wert CODEX_UPDATE=bogus')"
check "update CODEX_UPDATE=bogus: Exit 0"                  0 "$URC"

ureset ""; urun STUB_CODEX_FAIL=1
check "update codex schlägt fehl: Exit 0, Rest läuft"      "0 2" "$URC $(wc -l < "$ULOG" | tr -d ' ')"
check "update codex schlägt fehl: kein Stempel für codex"  "claude " "$(stamps)"
check "update codex schlägt fehl: Meldung"                 1 "$(count "$T/u.out" 'Update fehlgeschlagen')"
ureset ""; urun STUB_CLAUDE_FAIL=1
check "update claude schlägt fehl: codex läuft trotzdem"   1 "$(runs 'codex update$')"
check "update claude schlägt fehl: kein claude-Stempel"    "codex " "$(stamps)"

mv "$UB/codex" "$UB/codex.off"
ureset ""; urun
check "update ohne codex-Programm: nur claude update"      "claude update" "$(paste -sd'|' "$ULOG")"
mv "$UB/codex.off" "$UB/codex"; mv "$UB/claude" "$UB/claude.off"
ureset ""; urun
check "update ohne claude-Programm: nur codex update"      "codex update" "$(paste -sd'|' "$ULOG")"
mv "$UB/claude.off" "$UB/claude"

# two sessions start at once (both widgets): the work is done once, the second one waits for the first
ureset ""
( urun STUB_SLEEP=2 ) & p1=$!
sleep 0.5
URC2=0; env -i HOME="$T/update-home" PATH="$UB" ROOTBRIDGE_UPDATE_KEEP_PATH=1 ROOTBRIDGE_CONF="$UCONF" ROOTBRIDGE_GUEST_LIB="$ROOTBRIDGE_GUEST_LIB" ROOTBRIDGE_STATE_DIR="$USTATE" \
    ROOTBRIDGE_CLAUDE_BIN="$UB/claude" ROOTBRIDGE_CODEX_BIN="$UB/codex" STUB_LOG="$ULOG" \
    "$(command -v bash)" "$UPDATE" > "$T/u2.out" 2>&1 || URC2=$?
wait "$p1"
check "update gleichzeitig: Exit 0 beider"                 0 "$URC2"
check "update gleichzeitig: codex update nur einmal"       1 "$(runs 'codex update$')"
check "update gleichzeitig: claude update nur einmal"      1 "$(runs 'claude update$')"
check "update gleichzeitig: der zweite wartet"             1 "$(count "$T/u2.out" 'Warte auf ein laufendes Update')"

# the functions stay cut-out-able for tests (the main part does not run when sourced)
check "update: Funktionen ohne Hauptteil ladbar"           ok "$(bash -c '. "$1"; type update_due update_claude update_codex >/dev/null 2>&1 && echo ok' _ "$UPDATE")"

# An expired lock wait must not start a second updater without the lock.
mv "$UB/flock" "$UB/flock.real"
printf '#!/bin/bash\nexit 1\n' > "$UB/flock"; chmod +x "$UB/flock"
ureset ""; urun
check "update Sperre bleibt belegt: Exit 0" 0 "$URC"
check "update Sperre bleibt belegt: keine Tool-Updates" 0 "$(wc -l < "$ULOG" | tr -d ' ')"
check "update Sperre bleibt belegt: Hinweis" 1 "$(count "$T/u.out" 'Update-Sperre weiterhin belegt')"
mv -f "$UB/flock.real" "$UB/flock"

# =========================================================================== 3. rootbridge-codex
CB="$T/cbin"; mkdir -p "$CB" "$T/cwork"
for c in bash sed tail cat env; do r="$(command -v "$c")" && ln -sf "$r" "$CB/$c"; done
printf '#!/bin/bash\necho "update" >> "$STUB_LOG"\nexit "${STUB_UPD_RC:-0}"\n' > "$CB/rootbridge-update"
cat > "$CB/codex" <<'EOF'
#!/bin/bash
echo "codex $* | cwd=$PWD | BROWSER=${BROWSER:-}" >> "$STUB_LOG"
exit "${STUB_CODEX_RC:-0}"
EOF
printf '#!/bin/bash\necho "bash $*" >> "$STUB_LOG"\nexit 0\n' > "$CB/bashstub"   # `exec bash -l` after an error
chmod +x "$CB/rootbridge-update" "$CB/codex" "$CB/bashstub"
mkdir -p "$T/cpath"; ln -sf "$CB/bashstub" "$T/cpath/bash"
CLOG="$T/c.log"; CCONF="$T/c.conf"
crun() {   # crun [VAR=value ...]
    : > "$CLOG"
    env -i PATH="$T/cpath:$CB" CODEX_HOME="$T/chome" ROOTBRIDGE_CODEX_KEEP_PATH=1 ROOTBRIDGE_CONF="$CCONF" ROOTBRIDGE_GUEST_LIB="$ROOTBRIDGE_GUEST_LIB" ROOTBRIDGE_CODEX_BIN="$CB/codex" STUB_LOG="$CLOG" "$@" \
        "$(command -v bash)" "$CODEXBIN" > "$T/c.out" 2>&1
    CRC=$?
}
printf 'WORKDIR=%s\nCODEX_ARGS="--model gpt-test"\n' "$T/cwork" > "$CCONF"
crun
check "rootbridge-codex: Exit 0 nach sauberem Ende"        0 "$CRC"
check "rootbridge-codex: erster Start ohne Unterhaltung: Codex ohne resume" "update|codex --model gpt-test | cwd=$T/cwork | BROWSER=/usr/local/bin/rootbridge-open" "$(paste -sd'|' "$CLOG")"
mkdir -p "$T/chome/sessions/2026/11/24"; : > "$T/chome/sessions/2026/11/24/rollout-2026-11-24T10-00-00-abc.jsonl"
crun
check "rootbridge-codex: mit früherer Unterhaltung: Codex macht dort weiter" "update|codex resume --last --model gpt-test | cwd=$T/cwork | BROWSER=/usr/local/bin/rootbridge-open" "$(paste -sd'|' "$CLOG")"
check "rootbridge-codex: kein 'bash -l' nach sauberem Ende" 0 "$(count "$CLOG" '^bash')"
crun STUB_CODEX_RC=130
check "rootbridge-codex: Ctrl+C beendet das Fenster"       "0 0" "$CRC $(count "$CLOG" '^bash')"
crun STUB_CODEX_RC=3
check "rootbridge-codex: Fehler lässt die Shell offen"     "1" "$(count "$CLOG" '^bash -l')"
crun STUB_UPD_RC=1
check "rootbridge-codex: Fehler von update egal, Codex startet" 1 "$(count "$CLOG" '^codex')"
# the fallback is the guest's /root; a CI runner has none, or one it may not enter
if [ -d /root ] && [ -x /root ]; then
    printf 'WORKDIR=/gibt/es/nicht\n' > "$CCONF"; crun
    check "rootbridge-codex: fehlender Arbeitsordner: Rückfall auf /root" "ja" "$(grep -q '^codex' "$CLOG" && echo ja || echo nein)"
fi
printf 'WORKDIR=%s\n' "$T/cwork" > "$CCONF"
check "rootbridge-codex: Codex-Argumente leer ohne CODEX_ARGS" "codex resume --last | cwd=$T/cwork | BROWSER=/usr/local/bin/rootbridge-open" "$(crun; grep '^codex' "$CLOG")"
mv "$CB/codex" "$CB/codex.off"; crun ROOTBRIDGE_CODEX_BIN="$CB/gibt-es-nicht"
check "rootbridge-codex ohne codex: Hinweis und Shell"     "1 1" "$(count "$T/c.out" 'codex nicht gefunden') $(count "$CLOG" '^bash -l')"
mv "$CB/codex.off" "$CB/codex"

# =========================================================================== 4. rootbridge-claude
check "run_maintenance ruft rootbridge-update" 1 "$(count "$ROOTBRIDGE_GUEST_LIB" '^    if command -v rootbridge-update .*rootbridge-update || true; fi$')"
ru="$(grep -n 'rootbridge-update ||' "$ROOTBRIDGE_GUEST_LIB" | head -n 1 | cut -d: -f1)"
rm_="$(grep -n '^run_maintenance$' "$CLAUDEBIN" | head -n 1 | cut -d: -f1)"
rl="$(grep -n 'exec "\$claude_bin" --allow-dangerously-skip-permissions' "$CLAUDEBIN" | head -n 1 | cut -d: -f1)"
check "rootbridge-claude: update (run_maintenance) < Start von Claude" ja "$([ -n "$ru" ] && [ -n "$rm_" ] && [ -n "$rl" ] && [ "$rm_" -lt "$rl" ] && echo ja || echo nein)"
check "rootbridge-claude: update_claude steckt nicht mehr darin" 0 "$(count "$CLAUDEBIN" '^update_claude')"
FUNCS="$(cat "$ROOTBRIDGE_GUEST_LIB")"; EXPORT_LINE="$(grep 'export CODEX_PRECOMMIT=off' "$CLAUDEBIN")"
printf 'CODEX_PRECOMMIT=off\n' > "$T/cl.conf"
check "rootbridge-claude: CODEX_PRECOMMIT=off aus der Konfig kommt im Hook an" off \
      "$(env -u CODEX_PRECOMMIT bash -c 'eval "$2"; CONF="$1"; eval "$3"; echo "${CODEX_PRECOMMIT:-leer}"' _ "$T/cl.conf" "$FUNCS" "$EXPORT_LINE")"
printf 'CODEX_PRECOMMIT=on\n' > "$T/cl.conf"
check "rootbridge-claude: ein anderer Wert wird nicht weitergegeben" leer \
      "$(env -u CODEX_PRECOMMIT bash -c 'eval "$2"; CONF="$1"; eval "$3"; echo "${CODEX_PRECOMMIT:-leer}"' _ "$T/cl.conf" "$FUNCS" "$EXPORT_LINE")"
: > "$T/cl.conf"
check "rootbridge-claude: ohne Eintrag bleibt die Variable leer" leer \
      "$(env -u CODEX_PRECOMMIT bash -c 'eval "$2"; CONF="$1"; eval "$3"; echo "${CODEX_PRECOMMIT:-leer}"' _ "$T/cl.conf" "$FUNCS" "$EXPORT_LINE")"

# =========================================================================== 5. the rootbridge command
mkdir -p "$T/bin" "$T/lib/termux-rootbridge" "$T/stubs" "$T/home/.config/termux-rootbridge" "$T/prefix/bin"
sed "1s|^#!.*|#!$(command -v bash)|" "$ROOT/termux/bin/rootbridge" > "$T/bin/rootbridge"
cp "$ROOT/termux/lib/rootbridge-lib.sh" "$T/lib/termux-rootbridge/rootbridge-lib.sh"
cat > "$T/bin/rootbridge-daemon" <<'EOF'
#!/bin/bash
echo "daemon-start" >> "$STUB_LOG"
mkdir -p "$BRIDGE_DIR/.lock"
echo $$ > "$BRIDGE_DIR/.lock/pid"
touch "$BRIDGE_DIR/.alive"
sleep 60
EOF
cat > "$T/stubs/tmux" <<'EOF'
#!/bin/bash
echo "tmux $*" >> "$STUB_LOG"
if [ "$1" = has-session ]; then   # STUB_HAS_ONLY=<name>: only that session runs
    [ -z "${STUB_HAS_ONLY:-}" ] || { [ "$3" = "=$STUB_HAS_ONLY" ] && exit 0 || exit 1; }
    exit "${STUB_HAS_SESSION:-1}"
fi
[ "$1" = list-windows ] && { printf '%s\n' ${STUB_WINDOWS:-}; exit 0; }
exit 0
EOF
cat > "$T/stubs/proot-distro" <<'EOF'
#!/bin/bash
echo "proot-distro $*" >> "$STUB_LOG"
exit 0
EOF
# attach runs `rootbridge voice start`, which ends PulseAudio servers it does not know: on a machine with PulseAudio (Termux) the
# real programs would end (or start) the real server, so pulseaudio, pgrep and pkill are stubs that do nothing here
for c in pulseaudio pgrep pkill; do printf '#!/bin/bash\nexit 1\n' > "$T/stubs/$c"; done
chmod +x "$T/bin/rootbridge" "$T/bin/rootbridge-daemon" "$T/stubs/tmux" "$T/stubs/proot-distro" "$T/stubs/pulseaudio" "$T/stubs/pgrep" "$T/stubs/pkill"
export STUB_LOG="$T/stub.log" BRIDGE_DIR="$T/bridge"
export RB_STORAGE_DIR="$T/no-storage"   # the shared storage of the machine must not change what the tests expect
RBC="$T/home/.config/termux-rootbridge/config"
rb() {   # rb [env VAR=..] <args...>: the copied rootbridge; exit code in $RC
    : > "$STUB_LOG"
    env HOME="$T/home" PREFIX="$T/prefix" PATH="$T/stubs:$PATH" "$@" > "$T/out.txt" 2>&1
    RC=$?
}
calls() { grep -c -- "$1" "$STUB_LOG" || true; }
: > "$RBC"
# guest sessions are isolated by default: nothing of Termux but the bridge directory (GUEST_ISOLATE)
ISO="--isolated --bind $T/bridge:$T/bridge"

rb bash "$T/bin/rootbridge" attach
check "attach (beide Tools): Standard ist Claude Code"     1 "$(calls '^tmux new-session -d -s ubuntu -n claude proot-distro login ubuntu '"$ISO"' -- /usr/local/bin/rootbridge-claude$')"
rb bash "$T/bin/rootbridge" attach codex
check "attach codex ohne Sitzung: erstes Fenster ist Codex" 1 "$(calls '^tmux new-session -d -s ubuntu-codex -n codex proot-distro login ubuntu '"$ISO"' -- /usr/local/bin/rootbridge-codex$')"
check "attach codex ohne Sitzung: hängt sich an die eigene Sitzung an" 1 "$(calls '^tmux attach -t =ubuntu-codex$')"
check "attach codex ohne Sitzung: Claudes Sitzung bleibt unberührt" 0 "$(calls 'tmux .*-t =ubuntu\($\|:\)')"
rb env STUB_HAS_SESSION=0 STUB_WINDOWS=claude bash "$T/bin/rootbridge" attach codex
check "attach codex bei laufender Sitzung: neues Fenster"  1 "$(calls '^tmux new-window -d -t =ubuntu-codex: -n codex proot-distro login ubuntu '"$ISO"' -- /usr/local/bin/rootbridge-codex$')"
check "attach codex bei laufender Sitzung: keine neue Sitzung" 0 "$(calls '^tmux new-session')"
check "attach codex bei laufender Sitzung: Fenster wird gewählt" 1 "$(calls '^tmux select-window -t =ubuntu-codex:codex$')"
rb env STUB_HAS_ONLY=ubuntu STUB_WINDOWS="claude codex" bash "$T/bin/rootbridge" attach codex
check "attach codex: ein Codex-Fenster der alten Installation bleibt, wo es läuft" 1 "$(calls '^tmux select-window -t =ubuntu:codex$')"
check "attach codex (alte Installation): keine neue Sitzung" 0 "$(calls '^tmux new-session')"
rb env STUB_HAS_ONLY=ubuntu-codex STUB_WINDOWS="claude" bash "$T/bin/rootbridge" attach claude
check "attach claude: läuft nur ubuntu-codex, bekommt Claude eine eigene Sitzung" 1 "$(calls '^tmux new-session -d -s ubuntu -n claude ')"
rb env STUB_HAS_SESSION=0 STUB_WINDOWS="claude codex" bash "$T/bin/rootbridge" attach codex
check "attach codex: Fenster da, kein zweites"             0 "$(calls '^tmux new-window')"
rb env STUB_HAS_SESSION=0 STUB_WINDOWS=codex bash "$T/bin/rootbridge" attach claude
check "attach claude: fehlendes Claude-Fenster kommt dazu" 1 "$(calls '^tmux new-window -d -t =ubuntu: -n claude proot-distro login ubuntu '"$ISO"' -- /usr/local/bin/rootbridge-claude$')"
rb bash "$T/bin/rootbridge" attach vim
check "attach vim: Fehler"                                 1 "$RC"
check "attach vim: Meldung"                                1 "$(grep -c 'unbekanntes Programm' "$T/out.txt")"
rb bash "$T/bin/rootbridge" start --no-attach codex
check "start --no-attach codex: Sitzung mit Codex"         1 "$(calls '^tmux new-session -d -s ubuntu-codex -n codex ')"

printf 'TOOL_CODEX=off\n' > "$RBC"
rb bash "$T/bin/rootbridge" attach codex
check "TOOL_CODEX=off: attach codex lehnt ab"              1 "$RC"
check "TOOL_CODEX=off: Meldung nennt --no-codex"           1 "$(grep -c -- '--no-codex' "$T/out.txt")"
check "TOOL_CODEX=off: tmux nicht angefasst"               0 "$(calls '^tmux ')"
rb bash "$T/bin/rootbridge" codex-login
check "TOOL_CODEX=off: codex-login lehnt ab"               1 "$RC"
printf 'TOOL_CLAUDE=off\n' > "$RBC"
rb bash "$T/bin/rootbridge" attach
check "TOOL_CLAUDE=off: attach ohne Argument öffnet Codex" 1 "$(calls '^tmux new-session -d -s ubuntu-codex -n codex ')"
rb bash "$T/bin/rootbridge" attach claude
check "TOOL_CLAUDE=off: attach claude lehnt ab"            1 "$RC"
rb bash "$T/bin/rootbridge" start --no-attach
check "TOOL_CLAUDE=off: start startet Codex"               1 "$(calls '^tmux new-session -d -s ubuntu-codex -n codex ')"
: > "$RBC"

rb bash "$T/bin/rootbridge" codex-login
check "codex-login: Exit 0"                                0 "$RC"
check "codex-login: Daemon läuft schon, kein zweiter"       0 "$(calls '^daemon-start$')"
check "codex-login: proot-distro login ... codex login"    1 "$(calls '^proot-distro login ubuntu '"$ISO"' -- bash -lc .*codex login "\$@" _$')"
check "codex-login: Browser-Übergabe gesetzt"              1 "$(calls 'BROWSER=/usr/local/bin/rootbridge-open')"
rb bash "$T/bin/rootbridge" codex-login --device-auth
check "codex-login --device-auth: wird weitergereicht"     1 "$(calls 'codex login "\$@" _ --device-auth$')"

# --- the guest sessions see nothing of Termux but the bridge directory (GUEST_ISOLATE, proot-distro --isolated)
rm -rf "$T/bridge"
rb bash "$T/bin/rootbridge" shell
check "shell: isoliert, nur der Bridge-Ordner gebunden"    1 "$(calls '^proot-distro login ubuntu '"$ISO"'$')"
check "shell: der Bridge-Ordner wird angelegt"             ja "$([ -d "$T/bridge" ] && echo ja || echo nein)"
mkdir -p "$T/home/.config/pulse"; : > "$T/home/.config/pulse/cookie"
COOKIE="$T/home/.config/pulse/cookie"
rb bash "$T/bin/rootbridge" attach
check "Voice an: das PulseAudio-Cookie kommt dazu"         1 "$(calls '^tmux new-session -d -s ubuntu -n claude proot-distro login ubuntu '"$ISO"' --bind '"$COOKIE:$COOKIE"' -- ')"
mkdir -p "$T/storage"
rb env RB_STORAGE_DIR="$T/storage" bash "$T/bin/rootbridge" attach
check "Gemeinsamer Speicher: /sdcard und /storage/emulated/0 sind da" 1 "$(calls '^tmux new-session -d -s ubuntu -n claude proot-distro login ubuntu '"$ISO"' --bind '"$T/storage:/sdcard --bind $T/storage:/storage/emulated/0"' --bind '"$COOKIE:$COOKIE"' -- ')"
printf 'VOICE=off\n' > "$RBC"
rb bash "$T/bin/rootbridge" attach
check "Voice aus: kein Cookie im Gast"                     1 "$(calls '^tmux new-session -d -s ubuntu -n claude proot-distro login ubuntu '"$ISO"' -- ')"
printf 'VOICE=off\nSPEAK=on\n' > "$RBC"
rb bash "$T/bin/rootbridge" attach
check "Nur Vorlesen, Server ohne Sperre nicht bestätigt: kein Cookie" 1 "$(calls '^tmux new-session -d -s ubuntu -n claude proot-distro login ubuntu '"$ISO"' -- ')"
# a PulseAudio server of Termux with pid 4711 (pgrep and its status in a fake /proc), noted as started for reading aloud only
mkdir -p "$T/home/.cache" "$T/pstubs" "$T/fproc/4711"; printf 'TracerPid:\t0\n' > "$T/fproc/4711/status"
printf '#!/bin/bash\n[ "$*" = "-x pulseaudio" ] && { echo 4711; exit 0; }\nexit 1\n' > "$T/pstubs/pgrep"
printf '#!/bin/bash\n[ "$1" = --check ]\n' > "$T/pstubs/pulseaudio"; chmod +x "$T/pstubs"/*
echo 4711 > "$T/home/.cache/rootbridge-pulse-playback-only"
rb env PATH="$T/pstubs:$T/stubs:$PATH" RB_PROC_DIR="$T/fproc" bash "$T/bin/rootbridge" attach
check "Nur Vorlesen, der Server mit Sperre läuft: das Cookie kommt dazu" 1 "$(calls '^tmux new-session -d -s ubuntu -n claude proot-distro login ubuntu '"$ISO"' --bind '"$COOKIE:$COOKIE"' -- ')"
echo 4712 > "$T/home/.cache/rootbridge-pulse-playback-only"
rb env PATH="$T/pstubs:$T/stubs:$PATH" RB_PROC_DIR="$T/fproc" bash "$T/bin/rootbridge" attach
check "Nur Vorlesen, ein anderer Server läuft: kein Cookie" 1 "$(calls '^tmux new-session -d -s ubuntu -n claude proot-distro login ubuntu '"$ISO"' -- ')"
rm -f "$T/home/.cache/rootbridge-pulse-playback-only"
printf 'GUEST_ISOLATE=off\n' > "$RBC"
rb bash "$T/bin/rootbridge" attach
check "GUEST_ISOLATE=off: Gast wie bisher, ohne Optionen"  1 "$(calls '^tmux new-session -d -s ubuntu -n claude proot-distro login ubuntu  -- /usr/local/bin/rootbridge-claude$')"
printf 'GUEST_ISOLATE=maybe\n' > "$RBC"; rm -f "$COOKIE"
rb bash "$T/bin/rootbridge" attach
check "GUEST_ISOLATE mit unzulässigem Wert: bleibt an"     1 "$(calls '^tmux new-session -d -s ubuntu -n claude proot-distro login ubuntu '"$ISO"' -- ')"
: > "$RBC"
rb bash "$T/bin/rootbridge" codex-login '; rm -rf /'
check "codex-login: Schrott als Argument wird abgelehnt"   1 "$RC"
check "codex-login: nichts ausgeführt"                     0 "$(calls '^proot-distro ')"

# codex-off / codex-on / status against a fake guest
G="$T/prefix/var/lib/proot-distro/containers/ubuntu/rootfs"
mkdir -p "$G/etc/claude-code" "$G/root/.local/bin" "$G/root/.codex" "$G/root/.claude/plugins/cache/openai-codex/codex/1.0.6" "$G/usr/local/bin"
printf 'WORKDIR=/root/work\nTICKET_TTL=1800\n' > "$G/etc/termux-rootbridge.conf"; chmod 644 "$G/etc/termux-rootbridge.conf"
rb bash "$T/bin/rootbridge" codex-off
check "codex-off: Exit 0"                                  0 "$RC"
check "codex-off: Zeile in der Gast-Konfig"                1 "$(grep -c '^CODEX_PRECOMMIT=off$' "$G/etc/termux-rootbridge.conf")"
check "codex-off: andere Zeilen bleiben"                   2 "$(grep -c '^WORKDIR=\|^TICKET_TTL=' "$G/etc/termux-rootbridge.conf")"
check "codex-off: Dateirechte bleiben"                     644 "$(stat -c '%a' "$G/etc/termux-rootbridge.conf")"
rb bash "$T/bin/rootbridge" codex-off
check "codex-off zweimal: weiter genau eine Zeile"         1 "$(grep -c '^CODEX_PRECOMMIT=' "$G/etc/termux-rootbridge.conf")"
check "codex-off zweimal: zwei Einträge im Audit-Log"      2 "$(grep -c 'CODEX-PRECOMMIT-off' "$T/bridge/audit.log")"
rb bash "$T/bin/rootbridge" codex-on
check "codex-on: Zeile weg"                                0 "$(grep -c '^CODEX_PRECOMMIT=' "$G/etc/termux-rootbridge.conf")"
check "codex-on: andere Zeilen bleiben"                    2 "$(grep -c '^WORKDIR=\|^TICKET_TTL=' "$G/etc/termux-rootbridge.conf")"

ln -s /root/.codex/packages/standalone/current/bin/codex "$G/root/.local/bin/codex"   # target exists only inside the guest
ln -s /nonexistent "$G/root/.local/bin/claude"
printf '#!/bin/bash\n' > "$G/usr/local/bin/androidsu"; chmod +x "$G/usr/local/bin/androidsu"
rb bash "$T/bin/rootbridge" status
check "status: Codex ok (Link mit Ziel im Gast zählt)"     1 "$(grep -c '^  Codex: *ok' "$T/out.txt")"
check "status: Claude-Login fehlt"                         1 "$(grep -c '^! Claude-Login: *FEHLT (in Claude: /login)' "$T/out.txt")"
check "status: Codex-Login fehlt"                          1 "$(grep -c '^! Codex-Login: *FEHLT' "$T/out.txt")"
check "status: was fehlt, ist markiert und steht am Ende noch einmal" "1 1 0" \
    "$(grep -c '^! Codex-Login: *FEHLT' "$T/out.txt") $(sed -n '/^Zu tun:/,$p' "$T/out.txt" | grep -c '[0-9]\. Codex-Login: FEHLT (rootbridge codex-login)$') $(grep -c '^Alles in Ordnung' "$T/out.txt")"
check "status: Plugin ok"                                  1 "$(grep -c 'Codex-Plugin: *ok' "$T/out.txt")"
check "status: Pre-Commit-Review fehlt ohne Hook"          1 "$(grep -c '^! Pre-Commit-Review: *FEHLT' "$T/out.txt")"
echo '{"hooks":{"PreToolUse":[{"hooks":[{"command":"x /usr/local/lib/termux-rootbridge/codex-precommit-review.py"}]}]}}' > "$G/etc/claude-code/managed-settings.json"
echo '{}' > "$G/root/.codex/auth.json"
rb bash "$T/bin/rootbridge" status
check "status: Login ok mit auth.json"                     1 "$(grep -c 'Codex-Login: *ok' "$T/out.txt")"
check "status: Pre-Commit-Review aktiv"                    1 "$(grep -c 'Pre-Commit-Review: *aktiv' "$T/out.txt")"
rb bash "$T/bin/rootbridge" codex-off; rb bash "$T/bin/rootbridge" status
check "status nach codex-off: AUSGESCHALTET"               1 "$(grep -c '^! Pre-Commit-Review: *AUSGESCHALTET (review-off)' "$T/out.txt")"
mv "$G/etc/claude-code/managed-settings.json" "$G/etc/claude-code/managed-settings.json.off"
rb bash "$T/bin/rootbridge" status
check "status nach guard-off: AUSGESCHALTET (guard-off)"   1 "$(grep -c '^! Pre-Commit-Review: *AUSGESCHALTET (guard-off)' "$T/out.txt")"
printf 'TOOL_CODEX=off\n' > "$RBC"; rb bash "$T/bin/rootbridge" status
check "status ohne Codex: nennt --no-codex"                1 "$(grep -c 'Codex: *nicht Teil der Installation (--no-codex)' "$T/out.txt")"
printf 'TOOL_CLAUDE=off\n' > "$RBC"; rb bash "$T/bin/rootbridge" status
check "status ohne Claude Code: nennt --no-claude"         1 "$(grep -c 'Claude Code: *nicht Teil der Installation (--no-claude)' "$T/out.txt")"
check "status ohne Claude Code: keine Plugin-Zeile"        0 "$(grep -c 'Codex-Plugin' "$T/out.txt")"
: > "$RBC"
rb bash "$T/bin/rootbridge" help
check "help: nennt codex-login, review-off und attach [claude|codex|opencode]" 3 "$(grep -c 'codex-login\|review-off\|attach \[claude|codex|opencode\]' "$T/out.txt")"

# =========================================================================== 6. install.sh
H="$T/ih"; P="$T/ip"; GROOT="$P/var/lib/proot-distro/containers/ubuntu/rootfs"
mkdir -p "$H" "$P/bin" "$GROOT/var/tmp" "$T/istubs"
cp "$ROOT/tests/stubs/proot-distro-guest-scripts" "$T/istubs/proot-distro"
printf '#!/bin/bash\nexit 0\n' > "$T/istubs/termux-reload-settings"
printf '#!/bin/bash\necho "rootbridge $*" >> "$STUB_LOG"\nexit 1\n' > "$T/istubs/rootbridge"
printf '#!/bin/bash\nexit 1\n' > "$T/istubs/tmux"   # no session: uninstall.sh must never end a real one
# PulseAudio: the installer may end or start it (rootbridge voice stop|start); never the real one of the device
printf '#!/bin/bash\n[ "$1" = --check ] && exit 1\nexit 0\n' > "$T/istubs/pulseaudio"
printf '#!/bin/bash\nexit 1\n' > "$T/istubs/pactl"
printf '#!/bin/bash\ncase "$*" in *pulseaudio*) exit 1 ;; esac\nexec %s "$@"\n' "$(command -v pgrep || echo false)" > "$T/istubs/pgrep"
chmod +x "$T/istubs"/*
export STUB_GROOT="$GROOT" STUB_GUEST_ROOT="$T/iguest"
ILOG="$T/i.log"
irun() {   # irun [args...]; fresh guest unless KEEP_GUEST=1, HOME/PREFIX stay
    [ "${KEEP_GUEST:-0}" = 1 ] || rm -rf "$T/iguest"
    : > "$ILOG"
    STUB_LOG="$ILOG" HOME="$H" PREFIX="$P" PATH="$T/istubs:$PATH" ROOTBRIDGE_ALLOW_GUEST=1 BRIDGE_DIR="$H/.rootbridge" \
        bash "$INSTALL" --no-boot --no-migrate --no-deps-check --no-extra-keys --no-colors --no-setup "$@" > "$T/install.log" 2>&1
    IRC=$?
}
ICFG="$H/.config/termux-rootbridge/config"
iget() { sed -n "s/^$1=//p" "$ICFG" 2>/dev/null | tail -n 1; }
guestargs() { grep 'install-guest.sh' "$ILOG" | tail -n 1; }

irun
check "install.sh ohne Option: läuft"                      0 "$IRC"
check "install.sh: Widgets Claude, Codex, Ubuntu"          "ja ja ja" "$(has "$H/.shortcuts/Claude") $(has "$H/.shortcuts/Codex") $(has "$H/.shortcuts/Ubuntu")"
check "install.sh: Codex-Widget startet das Codex-Fenster" 1 "$(count "$H/.shortcuts/Codex" '^exec rootbridge attach codex$')"
check "install.sh: Codex-Widget ist ausführbar"            ja "$([ -x "$H/.shortcuts/Codex" ] && echo ja || echo nein)"
check "install.sh: Codex-Widget hat das Standard-Icon"     0 "$(cmp -s "$ROOT/termux/shortcuts/icons/widget.png" "$H/.shortcuts/icons/Codex.png"; echo $?)"
check "install.sh: gibt --claude yes --codex yes an den Gast" 1 "$(guestargs | grep -c -- '--claude yes --codex yes')"
check "install.sh: Gast hat beide Hooks"                   "pre=1 codex=1 notice=2 post=2 prompt=1 timeout=1560 onFailure=block" "$(msum "$T/iguest")"
check "install.sh: Abschlussmeldung nennt rootbridge codex-login" 1 "$(count "$T/install.log" 'rootbridge codex-login')"
for entry in "ubuntu:Ubuntu-Shell" "claude:Claude-Code-Sitzung" "codex:Codex-Sitzung"; do
    check "install.sh: Abschlussmeldung erklärt ${entry%%:*}" 1 "$(count "$T/install.log" "^  ${entry%%:*} .*${entry#*:}")"
done
check "install.sh: ohne Option nichts in der Termux-Konfig gespeichert" "" "$(iget TOOL_CODEX)$(iget TOOL_CLAUDE)"

irun --no-codex
check "install.sh --no-codex: läuft"                       0 "$IRC"
check "install.sh --no-codex: kein Codex-Widget"           nein "$(has "$H/.shortcuts/Codex")"
check "install.sh --no-codex: Claude-Widget bleibt"        ja "$(has "$H/.shortcuts/Claude")"
check "install.sh --no-codex: Gast bekommt --codex no"     1 "$(guestargs | grep -c -- '--claude yes --codex no')"
check "install.sh --no-codex: Wahl in der Termux-Konfig"   off "$(iget TOOL_CODEX)"
check "install.sh --no-codex: kein Codex-Hook im Gast"     "pre=0 codex=0 notice=2 post=2 prompt=1 timeout=- onFailure=-" "$(msum "$T/iguest")"
check "install.sh --no-codex: Abschluss ohne Codex-Login-Satz" 0 "$(count "$T/install.log" 'rootbridge codex-login')"

KEEP_GUEST=1 irun
check "install.sh danach ohne Option: läuft"               0 "$IRC"
check "install.sh danach ohne Option: Codex bleibt abgewählt" nein "$(has "$H/.shortcuts/Codex")"
check "install.sh danach: gespeicherte Codex-Abwahl genannt" 1 "$(count "$T/install.log" 'Codex: abgewählt (aus der Konfig')"
check "install.sh danach: Gast bekommt --codex no"        1 "$(guestargs | grep -c -- '--codex no')"
check "install.sh danach: Termux-Konfig bleibt off"       off "$(iget TOOL_CODEX)"
KEEP_GUEST=1 irun --no-codex
check "install.sh erneutes --no-codex: Widget wieder entfernt" nein "$(has "$H/.shortcuts/Codex")"
check "install.sh erneutes --no-codex: Review-Hook wieder entfernt" "pre=0 codex=0 notice=2 post=2 prompt=1 timeout=- onFailure=-" "$(msum "$T/iguest")"
irun --codex
check "install.sh --codex: Codex-Widget wieder da"         ja "$(has "$H/.shortcuts/Codex")"
check "install.sh --codex: Wahl in der Konfig on"          on "$(iget TOOL_CODEX)"
check "install.sh --codex: Gast bekommt --codex yes"       1 "$(guestargs | grep -c -- '--codex yes')"
check "install.sh --codex: bestehende Gast-Konfig wieder on" on "$(sed -n 's/^TOOL_CODEX=//p' "$T/iguest/etc/termux-rootbridge.conf")"
check "install.sh --codex: Review-Hook wieder vorhanden" "pre=1 codex=1 notice=2 post=2 prompt=1 timeout=1560 onFailure=block" "$(msum "$T/iguest")"
check "install.sh --codex: Codex-Kurzbefehl nach source verfügbar" "alias codex='rootbridge attach codex'" \
      "$(env -i HOME="$H" PATH=/usr/bin:/bin bash --noprofile --norc -c 'source "$HOME/.bashrc"; alias codex')"

irun --no-claude
check "install.sh --no-claude: läuft"                      0 "$IRC"
check "install.sh --no-claude: Claude-Widgets entfernt"    "nein nein" "$(has "$H/.shortcuts/Claude") $(has "$H/.shortcuts/Claude neu")"
check "install.sh --no-claude: Kopie des alten Widgets in backups" 1 "$(ls "$H/.rootbridge/backups"/Claude.old-* 2>/dev/null | wc -l | tr -d ' ')"
check "install.sh --no-claude: Codex-Widget und Ubuntu bleiben" "ja ja" "$(has "$H/.shortcuts/Codex") $(has "$H/.shortcuts/Ubuntu")"
check "install.sh --no-claude: Gast bekommt --claude no"   1 "$(guestargs | grep -c -- '--claude no --codex yes')"
check "install.sh --no-claude: keine Managed Settings im Gast" "keine Datei" "$(msum "$T/iguest")"
check "install.sh --no-claude: Wahl in der Konfig off"     off "$(iget TOOL_CLAUDE)"
check "install.sh --no-claude: Abschluss nennt den Bypass-Modus nicht" 0 "$(count "$T/install.log" 'Bypass-Modus im Ordner')"
check "install.sh --no-claude: Abschluss nennt keine Managed Settings" 0 "$(count "$T/install.log" 'Managed Settings gelten')"
irun --claude
check "install.sh --claude: Claude-Widget wieder da"       ja "$(has "$H/.shortcuts/Claude")"

irun --no-claude --no-codex
check "install.sh beides aus: Code 2"                      2 "$IRC"
check "install.sh beides aus: Gast nicht angefasst"        0 "$(wc -c < "$ILOG" | tr -d ' ')"
irun --no-claude
irun --no-codex
check "install.sh gespeichertes --no-claude + neues --no-codex: Fehler" 1 "$IRC"
check "install.sh abgelehnte Kombination: Konfig bleibt (Codex weiter on)" "on off" "$(iget TOOL_CODEX) $(iget TOOL_CLAUDE)"
irun --claude --codex
check "install.sh --claude --codex: zurück auf beide"      0 "$IRC"

irun --codex-update daily
check "install.sh --codex-update daily: an den Gast"       1 "$(guestargs | grep -c -- '--codex-update daily')"
check "install.sh --codex-update daily: gespeichert"       daily "$(iget CODEX_UPDATE)"
check "install.sh --codex-update daily: im Gast"           daily "$(sed -n 's/^CODEX_UPDATE=//p' "$T/iguest/etc/termux-rootbridge.conf")"
irun
check "install.sh danach ohne Option: Modus aus der Konfig" 1 "$(guestargs | grep -c -- '--codex-update daily')"
irun --no-codex-update
check "install.sh --no-codex-update: off"                  off "$(iget CODEX_UPDATE)"
irun --codex-update bogus
check "install.sh --codex-update bogus: Code 2"            2 "$IRC"
check "install.sh --codex-update bogus: Gast nicht angefasst" 0 "$(wc -c < "$ILOG" | tr -d ' ')"

# Readiness checks prerequisites; the plugin cache is populated later by Claude Code itself.
mkdir -p "$GROOT/usr/bin" "$GROOT/etc/ssl/certs" "$GROOT/root/.local/bin"
for b in python3 curl ssh gh; do printf '#!/bin/bash\n' > "$GROOT/usr/bin/$b"; done
echo cert > "$GROOT/etc/ssl/certs/ca-certificates.crt"
printf '#!/bin/bash\n' > "$GROOT/root/.local/bin/claude"; chmod +x "$GROOT/root/.local/bin/claude"
rm -f "$H/.config/termux-rootbridge/config"
ROOTBRIDGE_GUEST_HOME=/root irun --no-codex
check "Gast mit Claude Code, --no-codex: setup-guest.sh läuft nicht" 0 "$(grep -c 'setup-guest.sh' "$ILOG" | head -n 1)"
rm -f "$H/.config/termux-rootbridge/config"
ROOTBRIDGE_GUEST_HOME=/root irun --setup
check "Gast mit Claude Code, Codex fehlt: setup-guest.sh läuft" 1 "$(grep -c 'setup-guest.sh' "$ILOG" | head -n 1)"
check "Gast mit Claude Code, Codex fehlt: mit --claude yes --codex yes" 1 "$(grep 'setup-guest.sh' "$ILOG" | grep -c -- '--claude yes --codex yes')"
printf '#!/bin/bash\n' > "$GROOT/usr/bin/git"; printf '#!/bin/bash\n' > "$GROOT/usr/bin/node"
ln -s /root/.codex/packages/standalone/current/bin/codex "$GROOT/root/.local/bin/codex"
rm -f "$H/.config/termux-rootbridge/config"
ROOTBRIDGE_GUEST_HOME=/root irun --setup --no-voice
check "Gast mit Codex, git, node, aber ohne bwrap: setup-guest.sh läuft" 1 "$(grep -c 'setup-guest.sh' "$ILOG" | head -n 1)"
printf '#!/bin/bash\n' > "$GROOT/usr/bin/bwrap"
rm -f "$H/.config/termux-rootbridge/config"
ROOTBRIDGE_GUEST_HOME=/root irun --setup --no-voice
check "Gast mit allen Voraussetzungen, ohne Plugin: setup-guest.sh läuft nicht" 0 "$(grep -c 'setup-guest.sh' "$ILOG" | head -n 1)"
rm -f "$H/.config/termux-rootbridge/config"
ROOTBRIDGE_GUEST_HOME=/root irun --setup
check "Gast ohne sox (rec), Voice an: setup-guest.sh läuft, mit --voice yes" "1 1" "$(grep -c 'setup-guest.sh' "$ILOG" | head -n 1) $(grep 'setup-guest.sh' "$ILOG" | grep -c -- '--voice yes')"
rm -f "$H/.config/termux-rootbridge/config"
ROOTBRIDGE_GUEST_HOME=/root irun --setup --no-voice
check "Gast ohne sox, --no-voice: setup-guest.sh läuft nicht" 0 "$(grep -c 'setup-guest.sh' "$ILOG" | head -n 1)"
printf '#!/bin/bash\n' > "$GROOT/usr/bin/rec"
rm -f "$H/.config/termux-rootbridge/config"
ROOTBRIDGE_GUEST_HOME=/root irun --setup
check "Gast ohne Piper und Articulino: setup-guest.sh läuft" 1 "$(grep -c 'setup-guest.sh' "$ILOG" | head -n 1)"
mkdir -p "$GROOT/opt/piper/bin" "$GROOT/opt/piper/voices"
printf '#!/bin/bash\n' > "$GROOT/opt/piper/bin/piper"
echo x > "$GROOT/opt/piper/voices/de_DE-kerstin-medium.onnx"
echo x > "$GROOT/opt/piper/voices/de_DE-kerstin-medium.onnx.json"
rm -f "$H/.config/termux-rootbridge/config"
ROOTBRIDGE_GUEST_HOME=/root irun --setup
check "Gast ohne Articulino, Voice an: setup-guest.sh läuft" 1 "$(grep -c 'setup-guest.sh' "$ILOG" | head -n 1)"
mkdir -p "$GROOT/opt/articulino/model/int8"
echo x > "$GROOT/opt/articulino/model/int8/voice.onnx"
rm -f "$H/.config/termux-rootbridge/config"
ROOTBRIDGE_GUEST_HOME=/root irun --setup
check "Gast komplett: setup-guest.sh läuft nicht"          0 "$(grep -c 'setup-guest.sh' "$ILOG" | head -n 1)"
# Articulino there: Piper is not needed (also before the recording), unless you said "nie" to it
rm -rf "${GROOT:?}/opt/piper"
rm -f "$H/.config/termux-rootbridge/config"
ROOTBRIDGE_GUEST_HOME=/root irun --setup
check "Gast mit Articulino, ohne Piper: setup-guest.sh läuft nicht" 0 "$(grep -c 'setup-guest.sh' "$ILOG" | head -n 1)"
rm -f "$H/.config/termux-rootbridge/config"
ROOTBRIDGE_GUEST_HOME=/root irun --setup --piper
check "Gast mit Articulino, ohne Piper, --piper: setup-guest.sh läuft mit --piper yes" 1 "$(grep 'setup-guest.sh' "$ILOG" | grep -c -- '--piper yes')"
mkdir -p "$GROOT/opt/piper/bin"; printf '#!/bin/bash\n' > "$GROOT/opt/piper/bin/piper"
rm -f "$H/.config/termux-rootbridge/config"
ROOTBRIDGE_GUEST_HOME=/root irun --setup --language en
check "Gast mit Piper ohne englische Stimme, --language en: setup-guest.sh läuft" 1 "$(grep -c 'setup-guest.sh' "$ILOG" | head -n 1)"
rm -rf "${GROOT:?}/opt/piper"
mkdir -p "$GROOT/root/.local/share/rootbridge"; : > "$GROOT/root/.local/share/rootbridge/voice-never"
rm -f "$H/.config/termux-rootbridge/config"
ROOTBRIDGE_GUEST_HOME=/root irun --setup
check "Gast mit nie zur Aufnahme, ohne Piper: setup-guest.sh läuft" 1 "$(grep -c 'setup-guest.sh' "$ILOG" | head -n 1)"
rm -rf "${GROOT:?}/usr/bin" "${GROOT:?}/root"

# The widget "Claude Neu" gave way to "Claude neu": ours of an earlier install is removed (with a copy), a script of the user stays.
irun --claude --codex
printf '#!/usr/bin/env bash\nexec rootbridge attach claude --new\n' > "$H/.shortcuts/Claude Neu"
irun --claude --codex
check "Claude Neu: das alte Widget wird entfernt" nein "$(has "$H/.shortcuts/Claude Neu")"
check "Claude Neu: Kopie in den Sicherungen" 1 "$(ls "$H/.rootbridge/backups"/"Claude Neu".old-* 2>/dev/null | wc -l | tr -d ' ')"
check "Claude Neu: kein neues Widget" nein "$(has "$H/.shortcuts/Claude Neu")"
printf '#!/bin/sh\necho mein eigenes\n' > "$H/.shortcuts/Claude Neu"
irun --claude --codex
check "Claude Neu: ein eigenes Skript des Nutzers bleibt" ja "$(has "$H/.shortcuts/Claude Neu")"
rm -f "$H/.shortcuts/Claude Neu"

# uninstall: the Codex widget and its default icon go (tmux is a stub: uninstall.sh calls `rootbridge stop`)
irun --claude --codex
check "uninstall: vorher Codex-Widget und Icon da"         "ja ja" "$(has "$H/.shortcuts/Codex") $(has "$H/.shortcuts/icons/Codex.png")"
STUB_LOG="$ILOG" HOME="$H" PREFIX="$P" PATH="$T/istubs:$PATH" bash "$UNINSTALL" --no-guest > "$T/uninstall.log" 2>&1
check "uninstall: läuft"                                   0 "$?"
check "uninstall: Codex-Widget und sein Standard-Icon weg" "nein nein" "$(has "$H/.shortcuts/Codex") $(has "$H/.shortcuts/icons/Codex.png")"

echo
finish
