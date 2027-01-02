#!/usr/bin/env bash
# Test: the plugins AutoMode and Brewmod (MODS, declared in the managed settings, Claude Code loads them at startup).
#   1. guest installer (staging root): --mods yes declares both plugins and their marketplaces (git over https: the guest
#      knows no SSH host key of github.com, no auto update), next to the Codex plugin; no and --claude no take only ours
#      out; a declaration of yours stays; the leftovers of the old effort-router go; the choice is stored; a wrong value is refused
#   2. install.sh (stub proot-distro, fake HOME/PREFIX): the option goes to the guest and is stored, off by default
#   3. rootbridge status names it
#   bash tests/test_mods.sh
set -u

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
# shellcheck source=lib.sh
. "$ROOT/tests/lib.sh"
GUEST="$ROOT/guest/install-guest.sh"
INSTALL="$ROOT/install.sh"
make_tmp
export ROOTBRIDGE_GUEST_HOME=/home/tester
BOTH="automode@automode brewmod-plan-effort@claude-brewcode codex@openai-codex"
MARKETS="automode claude-brewcode openai-codex"

# =========================================================================== 1. guest installer
ginstall() {   # ginstall <stage> [args...]
    local stage="$1"; shift
    bash "$GUEST" --root "$stage" --autonomous no "$@" > "$T/guest.log" 2>&1
    GRC=$?
}
gval() { sed -n "s/^$2=//p" "$1/etc/termux-rootbridge.conf" | tail -n 1; }
plugins() {   # plugins <stage>: the enabled plugins, the marketplaces and the source of each marketplace of ours
    python3 -I - "$1/etc/claude-code/managed-settings.json" <<'PY'
import json, sys
try:
    d = json.load(open(sys.argv[1]))
except OSError:
    print("keine Datei")
    sys.exit()
markets = d.get("extraKnownMarketplaces", {})
src = []
for name in ("automode", "claude-brewcode"):
    if name in markets:
        m = markets[name]
        src.append("%s=%s %s autoUpdate=%s" % (name, m["source"]["source"], m["source"].get("url", "-"), m.get("autoUpdate")))
print("%s | %s | %s" % (" ".join(sorted(d.get("enabledPlugins", {}))), " ".join(sorted(markets)), "; ".join(src) or "-"))
PY
}
last() {   # last <stage>: the plugins that run after all others
    python3 -I -c 'import json, sys; print(json.load(open(sys.argv[1])).get("appendPlugins", "-"))' "$1/etc/claude-code/managed-settings.json"
}
S="$T/stage"
ginstall "$S"
check "Gast ohne Option: aus"                              "0 off" "$GRC $(gval "$S" MODS)"
check "Gast ohne Option: nur das Codex-Plugin"             "codex@openai-codex | openai-codex | -" "$(plugins "$S")"
ginstall "$S" --mods yes
check "Gast --mods yes: gespeichert"                       on "$(gval "$S" MODS)"
check "Gast --mods yes: beide Plugins, über https, ohne Auto-Update" \
      "$BOTH | $MARKETS | automode=git https://github.com/mralexivy/AutoMode.git autoUpdate=False; claude-brewcode=git https://github.com/kochetkov-ma/claude-brewcode.git autoUpdate=False" "$(plugins "$S")"
check "Gast --mods yes: Brewmod läuft als letztes"         "['brewmod-plan-effort@claude-brewcode']" "$(last "$S")"
check "Gast --mods yes: Meldung"                           1 "$(grep -c 'Plugins: Claude Code lädt AutoMode und Brewmod' "$T/guest.log")"
ginstall "$S"
check "Gast danach ohne Option: bleibt an"                 "on 2" "$(gval "$S" MODS) $(plugins "$S" | grep -o 'automode@automode\|brewmod-plan-effort@claude-brewcode' | wc -l | tr -d ' ')"
# a plugin of yours in the managed settings stays when ours goes
python3 -I - "$S/etc/claude-code/managed-settings.json" <<'PY'
import json, sys
d = json.load(open(sys.argv[1]))
d["enabledPlugins"]["mine@elsewhere"] = True
json.dump(d, open(sys.argv[1], "w"))
PY
ginstall "$S" --mods no
check "Gast --mods no: nur unseres geht"                   "codex@openai-codex mine@elsewhere | openai-codex | -" "$(plugins "$S")"
check "Gast --mods no: nichts läuft mehr als letztes"       - "$(last "$S")"
check "Gast --mods no: gespeichert"                        off "$(gval "$S" MODS)"
ginstall "$S" --mods yes --codex no
check "Gast ohne Codex: die beiden Plugins bleiben"        "automode@automode brewmod-plan-effort@claude-brewcode mine@elsewhere | automode claude-brewcode | automode=git https://github.com/mralexivy/AutoMode.git autoUpdate=False; claude-brewcode=git https://github.com/kochetkov-ma/claude-brewcode.git autoUpdate=False" "$(plugins "$S")"
ginstall "$S" --uninstall
check "Gast --uninstall: unsere Plugins weg, deines bleibt" "mine@elsewhere |  | -" "$(plugins "$S")"
check "Gast --uninstall: nichts läuft mehr als letztes"     - "$(last "$S")"
# an entry of yours there: only ours comes and goes
python3 -I - "$S/etc/claude-code/managed-settings.json" <<'PY'
import json, sys
d = json.load(open(sys.argv[1]))
d["appendPlugins"] = ["last@elsewhere"]
json.dump(d, open(sys.argv[1], "w"))
PY
ginstall "$S" --mods yes; ginstall "$S" --mods yes
check "Gast --mods yes: dein Eintrag bleibt, unserer dahinter, nur einmal" \
      "['last@elsewhere', 'brewmod-plan-effort@claude-brewcode']" "$(last "$S")"
ginstall "$S" --mods no
check "Gast --mods no: nur dein Eintrag"                   "['last@elsewhere']" "$(last "$S")"
ginstall "$S" --mods yes; ginstall "$S" --uninstall
check "Gast --uninstall: nur dein Eintrag"                 "['last@elsewhere']" "$(last "$S")"
ginstall "$S" --mods immer
check "Gast --mods immer: abgelehnt"                       2 "$GRC"
# the settings of the plugins (pluginConfigs of settings.json): written with --mods yes where none are set, yours stay
pcfg() {   # pcfg <stage>: AutoMode mode, its option count, Brewmod planEffort
    python3 -I - "$1/home/tester/.claude/settings.json" <<'PY'
import json, sys
try:
    c = json.load(open(sys.argv[1])).get("pluginConfigs", {})
except OSError:
    c = {}
a = c.get("automode@automode", {}).get("options", {})
b = c.get("brewmod-plan-effort@claude-brewcode", {}).get("options", {})
print(a.get("mode"), len(a), b.get("planEffort"))
PY
}
C="$T/cfg"
ginstall "$C" --mods no
check "Gast --mods no: keine Plugin-Einstellungen"         "None 0 None" "$(pcfg "$C")"
ginstall "$C" --mods yes
check "Gast --mods yes: Einstellungen beider Plugins"      "auto 27 xhigh" "$(pcfg "$C")"
python3 -I - "$C/home/tester/.claude/settings.json" <<'PY'
import json, sys
d = json.load(open(sys.argv[1]))
d["pluginConfigs"]["automode@automode"]["options"]["mode"] = "manual"
d["pluginConfigs"]["brewmod-plan-effort@claude-brewcode"]["options"]["planEffort"] = "low"
json.dump(d, open(sys.argv[1], "w"))
PY
ginstall "$C" --mods yes
check "Gast: geänderte Plugin-Einstellungen bleiben"       "manual 27 low" "$(pcfg "$C")"

# what the old effort option left: its plugin, its marketplace and its config line go with the next install
O="$T/old"
ginstall "$O" --mods no
python3 -I - "$O/etc/claude-code/managed-settings.json" <<'PY'
import json, sys
d = json.load(open(sys.argv[1]))
d["enabledPlugins"]["effort-router@rootbridge-effort"] = True
d["extraKnownMarketplaces"]["rootbridge-effort"] = {"source": {"source": "settings", "name": "rootbridge-effort", "plugins": []}}
json.dump(d, open(sys.argv[1], "w"))
PY
printf 'EFFORT_AUTO=effort-router\n' >> "$O/etc/termux-rootbridge.conf"
ginstall "$O" --mods yes
check "Gast: effort-router der alten Version geht"         "$BOTH | $MARKETS" "$(plugins "$O" | cut -d'|' -f1,2 | sed 's/ *$//')"
check "Gast: EFFORT_AUTO der alten Version geht"           "0 on" "$(grep -c '^EFFORT_AUTO=' "$O/etc/termux-rootbridge.conf") $(gval "$O" MODS)"

# =========================================================================== 2. install.sh
H="$T/ih"; P="$T/ip"; GROOT="$P/var/lib/proot-distro/containers/ubuntu/rootfs"
mkdir -p "$H" "$P/bin" "$GROOT/var/tmp" "$T/istubs"
cp "$ROOT/tests/stubs/proot-distro-guest-scripts" "$T/istubs/proot-distro"
printf '#!/bin/bash\nexit 0\n' > "$T/istubs/termux-reload-settings"
printf '#!/bin/bash\nexit 1\n' > "$T/istubs/rootbridge"
printf '#!/bin/bash\n[ "$1" = --check ] && exit 1\nexit 0\n' > "$T/istubs/pulseaudio"
printf '#!/bin/bash\nexit 1\n' > "$T/istubs/pactl"
printf '#!/bin/bash\ncase "$*" in *pulseaudio*) exit 1 ;; esac\nexec %s "$@"\n' "$(command -v pgrep || echo false)" > "$T/istubs/pgrep"
chmod +x "$T/istubs"/*
export STUB_GROOT="$GROOT" STUB_GUEST_ROOT="$T/iguest"
ILOG="$T/i.log"
irun() {   # irun [args...]: a fresh guest, HOME/PREFIX stay
    rm -rf "$T/iguest"; : > "$ILOG"
    STUB_LOG="$ILOG" HOME="$H" PREFIX="$P" PATH="$T/istubs:$PATH" ROOTBRIDGE_ALLOW_GUEST=1 BRIDGE_DIR="$H/.rootbridge" \
        bash "$INSTALL" --no-boot --no-migrate --no-deps-check --no-extra-keys --no-colors --no-setup "$@" > "$T/install.log" 2>&1
    IRC=$?
}
iget() { sed -n "s/^$1=//p" "$H/.config/termux-rootbridge/config" 2>/dev/null | tail -n 1; }
guestargs() { grep 'install-guest.sh' "$ILOG" | tail -n 1; }
irun
check "install.sh ohne Option: aus, nichts gespeichert"    "0 1 " "$IRC $(guestargs | grep -c -- '--mods no') $(iget MODS)"
irun --mods
check "install.sh --mods: an den Gast"                     1 "$(guestargs | grep -c -- '--mods yes')"
check "install.sh --mods: gespeichert"                     on "$(iget MODS)"
check "install.sh --mods: Gast hat beide Plugins"          1 "$(plugins "$T/iguest" | grep -c 'automode@automode brewmod-plan-effort@claude-brewcode')"
irun
check "install.sh danach ohne Option: bleibt an"           1 "$(guestargs | grep -c -- '--mods yes')"
irun --no-mods
check "install.sh --no-mods: aus und gespeichert"          "1 off" "$(guestargs | grep -c -- '--mods no') $(iget MODS)"
irun --effort-auto effort-router
check "install.sh --effort-auto gibt es nicht mehr"        2 "$IRC"

# =========================================================================== 3. rootbridge status
mkdir -p "$T/bin" "$T/lib/termux-rootbridge" "$T/stubs" "$T/home/.config/termux-rootbridge"
sed "1s|^#!.*|#!$(command -v bash)|" "$ROOT/termux/bin/rootbridge" > "$T/bin/rootbridge"
cp "$ROOT/termux/lib/rootbridge-lib.sh" "$T/lib/termux-rootbridge/rootbridge-lib.sh"
for c in tmux pulseaudio pgrep pkill; do printf '#!/bin/bash\nexit 1\n' > "$T/stubs/$c"; done
chmod +x "$T/bin/rootbridge" "$T/stubs"/*
G="$T/prefix/var/lib/proot-distro/containers/ubuntu/rootfs"
mkdir -p "$G/etc"
: > "$T/home/.config/termux-rootbridge/config"
printf 'MODS=on\n' > "$G/etc/termux-rootbridge.conf"
status() {
    env HOME="$T/home" PREFIX="$T/prefix" PATH="$T/stubs:$PATH" BRIDGE_DIR="$T/bridge" RB_STORAGE_DIR="$T/no-storage" TZ=UTC \
        bash "$T/bin/rootbridge" status > "$T/out.txt" 2>&1
}
status
check "status: nennt AutoMode und Brewmod"                 1 "$(grep -c 'Plugins: *AutoMode, Brewmod' "$T/out.txt")"
check "status: Plugins noch nie aktualisiert"              1 "$(grep -c 'Plugin-Update: *beim nächsten Start$' "$T/out.txt")"
mkdir -p "$G/root/.claude/plugins" "$G/var/lib/termux-rootbridge"
python3 -I -c 'import json; print(json.dumps({"version": 2, "plugins": {"one@m": [{"scope": "user", "version": "1.2"}], "two@m": [{"scope": "user", "version": "3.4"}]}}, indent=2))' \
    > "$G/root/.claude/plugins/installed_plugins.json"
echo 1767225600 > "$G/var/lib/termux-rootbridge/plugin-update-last-success"
status
check "status: Plugins mit Version und letztem Erfolg"     1 "$(grep -c 'Plugin-Update: *01\.01\. 00:00 (one 1\.2, two 3\.4)$' "$T/out.txt")"
printf 'PLUGIN_UPDATE=off\n' >> "$G/etc/termux-rootbridge.conf"; status
check "status: Plugin-Update abgeschaltet"                 1 "$(grep -c 'Plugin-Update: *aus (PLUGIN_UPDATE)$' "$T/out.txt")"

finish
