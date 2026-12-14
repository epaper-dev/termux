#!/usr/bin/env bash
# Test: messages of your other Claude Code sessions without asking (CROSS_SESSION: crossSessionInbound "accept" and
# isolatePeerMachines false in the guest's ~/.claude/settings.json).
#   1. guest installer (staging root): off by default; yes writes both; on before, only what is missing (a value you
#      changed stays); no after yes takes out only what is still exactly ours; values you set yourself before stay;
#      without Claude Code nothing; a wrong value is refused
#   2. install.sh (stub proot-distro, fake HOME/PREFIX): the option goes to the guest and is stored, off by default
#   bash tests/test_cross_session.sh
set -u

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
# shellcheck source=lib.sh
. "$ROOT/tests/lib.sh"
GUEST="$ROOT/guest/install-guest.sh"
INSTALL="$ROOT/install.sh"
make_tmp
export ROOTBRIDGE_GUEST_HOME=/home/tester

# =========================================================================== 1. guest installer
ginstall() {   # ginstall <stage> [args...]
    local stage="$1"; shift
    bash "$GUEST" --root "$stage" --autonomous no "$@" > "$T/guest.log" 2>&1
    GRC=$?
}
gval() {   # gval <stage> <key>: the value in the guest config, "-" when there is none
    local v
    v="$(sed -n "s/^$2=//p" "$1/etc/termux-rootbridge.conf" 2>/dev/null | tail -n 1)"
    printf '%s' "${v:--}"
}
cross() {   # cross <stage>: crossSessionInbound and isolatePeerMachines in settings.json as JSON, "-" where one is missing
    python3 -I - "$1/home/tester/.claude/settings.json" <<'PY'
import json, sys
try:
    d = json.load(open(sys.argv[1]))
except OSError:
    d = {}
print(" ".join(json.dumps(d[k]) if k in d else "-" for k in ("crossSessionInbound", "isolatePeerMachines")))
PY
}
setkey() {   # setkey <stage> <key> <json>: a value you set yourself in settings.json
    python3 -I - "$1/home/tester/.claude/settings.json" "$2" "$3" <<'PY'
import json, os, sys
path, key, raw = sys.argv[1:4]
try:
    d = json.load(open(path))
except OSError:
    d = {}
    os.makedirs(os.path.dirname(path), exist_ok=True)
d[key] = json.loads(raw)
json.dump(d, open(path, "w"))
PY
}
S="$T/stage"
ginstall "$S"
check "Gast ohne Option: aus, nichts in settings.json"     '0 off - -' "$GRC $(gval "$S" CROSS_SESSION) $(cross "$S")"
ginstall "$S" --cross-session yes
check "Gast --cross-session yes: beide Werte, gespeichert" '0 on "accept" false' "$GRC $(gval "$S" CROSS_SESSION) $(cross "$S")"
check "Gast --cross-session yes: beide gemeldet"           2 "$(grep -c 'settings.json: \(crossSessionInbound\|isolatePeerMachines\)=' "$T/guest.log")"
ginstall "$S"
check "Gast danach ohne Option: bleibt an"                 'on "accept" false' "$(gval "$S" CROSS_SESSION) $(cross "$S")"
# on before: only what is missing, so a value you changed stays
setkey "$S" crossSessionInbound '"hold"'
ginstall "$S" --cross-session yes
check "Gast schon an: dein hold bleibt"                    '"hold" false' "$(cross "$S")"
# off: only what is still exactly ours goes; your other keys stay
setkey "$S" model '"sonnet"'
ginstall "$S" --cross-session no
check "Gast --cross-session no: unseres weg, dein hold bleibt" 'off "hold" -' "$(gval "$S" CROSS_SESSION) $(cross "$S")"
check "Gast --cross-session no: Meldung"                   1 "$(grep -c 'settings.json: isolatePeerMachines entfernt' "$T/guest.log")"
check "Gast --cross-session no: andere Schlüssel bleiben"  '"sonnet"' "$(python3 -I -c 'import json, sys; print(json.dumps(json.load(open(sys.argv[1]))["model"]))' "$S/home/tester/.claude/settings.json")"
ginstall "$S" --cross-session no
check "Gast zweimal aus: nichts mehr zu tun"               0 "$(grep -c 'entfernt' "$T/guest.log")"
# switched on again in this run: both are written, also over your hold
ginstall "$S" --cross-session yes
check "Gast wieder an: beide geschrieben"                  'on "accept" false' "$(gval "$S" CROSS_SESSION) $(cross "$S")"
# a value you changed while it was on stays when it goes off
setkey "$S" isolatePeerMachines true
ginstall "$S" --cross-session no
check "Gast aus: dein isolatePeerMachines true bleibt"     '- true' "$(cross "$S")"

# values you set yourself before the installer ever wrote them stay (nothing of them was ours)
S2="$T/stage2"
setkey "$S2" crossSessionInbound '"accept"'
setkey "$S2" isolatePeerMachines false
ginstall "$S2"
check "Gast mit deinen Werten, ohne Option: bleiben"       '0 off "accept" false' "$GRC $(gval "$S2" CROSS_SESSION) $(cross "$S2")"
ginstall "$S2" --cross-session no
check "Gast mit deinen Werten, --cross-session no: bleiben" '"accept" false' "$(cross "$S2")"

# only exactly our false goes: 0 is no false
S3="$T/stage3"
ginstall "$S3" --cross-session yes
setkey "$S3" isolatePeerMachines 0
ginstall "$S3" --cross-session no
check "Gast aus: 0 ist nicht unser false"                  '- 0' "$(cross "$S3")"

# a settings.json that cannot be read: not recorded as off, so the next run takes the values out
S5="$T/stage5"
ginstall "$S5" --cross-session yes
cp "$S5/home/tester/.claude/settings.json" "$T/good.json"
echo kaputt > "$S5/home/tester/.claude/settings.json"
ginstall "$S5" --cross-session no
check "Gast aus, settings.json kaputt: weiter als an gemerkt" '0 on 1' \
      "$GRC $(gval "$S5" CROSS_SESSION) $(grep -c 'nicht geändert:' "$T/guest.log")"
cp "$T/good.json" "$S5/home/tester/.claude/settings.json"
ginstall "$S5" --cross-session no
check "Gast danach: entfernt und als aus gemerkt"          'off - -' "$(gval "$S5" CROSS_SESSION) $(cross "$S5")"

# without Claude Code: nothing written, nothing stored
S5="$T/stage5"
ginstall "$S5" --cross-session yes
ginstall "$S5" --uninstall
check "Gast Deinstallation: beide Werte wieder raus"       '0 - -' "$GRC $(cross "$S5")"
ginstall "$S5" --cross-session yes
setkey "$S5" crossSessionInbound '"ask"'
ginstall "$S5" --uninstall
check "Gast Deinstallation: ein geänderter Wert bleibt"    '"ask" -' "$(cross "$S5")"
S4="$T/stage4"
ginstall "$S4" --claude no --cross-session yes
check "Gast ohne Claude Code: nichts"                      '0 - - -' "$GRC $(gval "$S4" CROSS_SESSION) $(cross "$S4")"
ginstall "$S4" --cross-session vielleicht
check "Gast --cross-session vielleicht: abgelehnt"         2 "$GRC"
ginstall "$S4" --cross-session
check "Gast --cross-session ohne Wert: abgelehnt"          2 "$GRC"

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
check "install.sh ohne Option: aus an den Gast, nichts gespeichert" '0 1 - -' \
      "$IRC $(guestargs | grep -c -- '--cross-session no') $(cross "$T/iguest")$(iget CROSS_SESSION)"
irun --cross-session
check "install.sh --cross-session: an den Gast, gespeichert" '1 on' "$(guestargs | grep -c -- '--cross-session yes') $(iget CROSS_SESSION)"
check "install.sh --cross-session: der Gast hat beide Werte" '"accept" false' "$(cross "$T/iguest")"
irun
check "install.sh danach ohne Option: bleibt an"           1 "$(guestargs | grep -c -- '--cross-session yes')"
irun --no-cross-session
check "install.sh --no-cross-session: aus und gespeichert" '1 off' "$(guestargs | grep -c -- '--cross-session no') $(iget CROSS_SESSION)"

finish
