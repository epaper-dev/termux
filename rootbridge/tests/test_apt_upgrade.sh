#!/usr/bin/env bash
# Test: automatic apt-get update + upgrade after a tool has started.
#   1. guest/bin/rootbridge-apt with stub apt-get/apt-mark/dpkg/dpkg-query/timeout (real apt is
#      never started: the stubs stay in front of PATH, ROOTBRIDGE_APT_KEEP_PATH)
#   2. guest installer: script, config keys, --apt-upgrade, uninstall
#   3. install.sh with a fake HOME/PREFIX: --apt-upgrade / --no-apt-upgrade, stored in the Termux config
#   bash tests/test_apt_upgrade.sh
set -u

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
# shellcheck source=lib.sh
. "$ROOT/tests/lib.sh"
APT="$ROOT/guest/bin/rootbridge-apt"
GUEST="$ROOT/guest/install-guest.sh"
INSTALL="$ROOT/install.sh"

make_tmp
export ROOTBRIDGE_GUEST_HOME=/home/tester


# ------------------------------------------------ 1. rootbridge-apt with stubs
mkdir -p "$T/stubs" "$T/state"
cat > "$T/stubs/apt-get" <<'EOF'
#!/bin/bash
echo "apt-get $*" >> "$STUB_LOG"
echo "env DEBIAN_FRONTEND=${DEBIAN_FRONTEND:-} LISTCHANGES=${APT_LISTCHANGES_FRONTEND:-}" >> "$STUB_LOG"
echo "stdin $(readlink /proc/self/fd/0)" >> "$STUB_LOG"
echo "stub apt-get: $*"
for a in "$@"; do
    case "$a" in
        update) exit "${STUB_UPDATE_RC:-0}" ;;
        install) exit "${STUB_REPAIR_RC:-0}" ;;
        --download-only) exit "${STUB_DOWNLOAD_RC:-0}" ;;
    esac
done
for a in "$@"; do
    case "$a" in
        upgrade) exit "${STUB_UPGRADE_RC:-0}" ;;
    esac
done
exit 0
EOF
cat > "$T/stubs/apt-mark" <<'EOF'
#!/bin/bash
echo "apt-mark $*" >> "$STUB_LOG"
case "$1" in
    showhold) cat "$STUB_HOLDS" 2>/dev/null ;;
    hold)
        [ "${STUB_HOLD_RC:-0}" = 0 ] || { echo "hold failed" >&2; exit "$STUB_HOLD_RC"; }
        echo "$2" >> "$STUB_HOLDS" ;;
esac
exit 0
EOF
cat > "$T/stubs/dpkg-query" <<'EOF'
#!/bin/bash
pkg="${*: -1}"
case " ${STUB_INSTALLED:-} " in *" $pkg "*) printf 'ii ' ;; *) exit 1 ;; esac
EOF
cat > "$T/stubs/dpkg" <<'EOF'
#!/bin/bash
echo "dpkg $*" >> "$STUB_LOG"
[ "$1" = --audit ] && [ -n "${STUB_AUDIT:-}" ] && echo "$STUB_AUDIT"
exit 0
EOF
cat > "$T/stubs/timeout" <<'EOF'
#!/bin/bash
echo "timeout $1" >> "$STUB_LOG"
shift
exec "$@"
EOF
chmod +x "$T"/stubs/*
export STUB_LOG="$T/stub.log" STUB_HOLDS="$T/holds"
ALL_PKGS="rust-coreutils gnu-coreutils coreutils-from-uutils coreutils"
CONF="$T/conf"

mkconf() { printf '%s\n' "$@" > "$CONF"; }   # mkconf KEY=VALUE...
run_apt() {   # run_apt [VAR=value ...]: one run of rootbridge-apt; exit code in $RC, output in $T/out.txt
    : > "$STUB_LOG"
    env PATH="$T/stubs:$PATH" ROOTBRIDGE_APT_KEEP_PATH=1 ROOTBRIDGE_APT_ALLOW_NONROOT=1 \
        ROOTBRIDGE_CONF="$CONF" ROOTBRIDGE_APT_STATE_DIR="$T/state" ROOTBRIDGE_APT_LOG="$T/apt.log" \
        ROOTBRIDGE_APT_UU_DIR="${UU_DIR-$T}" STUB_INSTALLED="$ALL_PKGS" "$@" bash "$APT" > "$T/out.txt" 2>&1
    RC=$?
}
reset_state() { rm -rf "$T/state" "$T/apt.log" "$STUB_HOLDS"; mkdir -p "$T/state"; }
calls() { grep -c "$1" "$STUB_LOG" || true; }          # number of log lines matching a pattern
out_has() { grep -c "$1" "$T/out.txt" || true; }
stamp_exists() { [ -s "$T/state/apt-last-success" ] && echo ja || echo nein; }
line_of() { grep -n "$1" "$STUB_LOG" | head -n 1 | cut -d: -f1; }

# --- default: daily, no stamp yet
reset_state; mkconf "APT_UPGRADE=daily"
run_apt
check "daily ohne Stempel: Exit 0"                    0 "$RC"
check "update genau einmal"                           1 "$(calls 'apt-get .* update$')"
check "upgrade genau einmal"                          1 "$(calls 'apt-get .* upgrade$')"
check "update kommt vor upgrade"                      1 "$([ "$(line_of 'apt-get .* update$')" -lt "$(line_of 'apt-get .* upgrade$')" ] && echo 1 || echo 0)"
check "upgrade mit -y"                                1 "$(calls 'apt-get -y .* upgrade$')"
check "upgrade mit DPkg::Path inkl. /usr/local/bin"   1 "$(calls 'apt-get .*DPkg::Path=/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin .* upgrade$')"
check "upgrade mit --force-confold"                   1 "$(calls 'apt-get .*--force-confold .* upgrade$')"
check "noninteractive gesetzt"                        4 "$(calls '^env DEBIAN_FRONTEND=noninteractive LISTCHANGES=none')"
check "Netz-Timeouts beim update"                     1 "$(calls 'apt-get .*Acquire::http::Timeout=15 .* update$')"
check "Timeouts nur für update (120 s) und Download (600 s)" "timeout 120|timeout 600" "$(grep '^timeout ' "$STUB_LOG" | tr '\n' '|' | sed 's/|$//')"
check "Reparatur vor dem Download vor dem upgrade"     "dpkg --force-confold --force-confdef --configure -a|install|download|upgrade" \
    "$(sed -n 's/^dpkg .*--configure -a$/&/p; s/^apt-get .* -f install --no-remove$/install/p; s/^apt-get .* upgrade --download-only$/download/p; s/^apt-get .* upgrade$/upgrade/p' "$STUB_LOG" | paste -sd'|')"
check "kein Fehler-Vermerk nach Erfolg"               nein "$([ -e "$T/state/apt-last-failure" ] && echo ja || echo nein)"
check "vier coreutils-Pakete auf hold"                4 "$(calls '^apt-mark hold ')"
check "hold: rust-coreutils"                          1 "$(calls '^apt-mark hold rust-coreutils$')"
check "Stempel geschrieben"                           ja "$(stamp_exists)"
check "Stempel ist eine Zahl"                         1 "$([[ "$(cat "$T/state/apt-last-success")" =~ ^[0-9]{9,12}$ ]] && echo 1 || echo 0)"
reset_state; mkconf "APT_UPGRADE=daily"
run_apt < "$CONF"
check "apt-get liest nie vom Terminal (stdin /dev/null)" 4 "$(calls '^stdin /dev/null$')"
reset_state; mkconf "APT_UPGRADE=daily"
run_apt
check "Log: ein Lauf-Kopf"                            1 "$(grep -c '^=== .* apt (mode=daily)$' "$T/apt.log")"
check "Log: apt-Ausgabe steht drin"                   1 "$(grep -c '^stub apt-get: .*update$' "$T/apt.log")"
check "Log: hold-Meldung steht drin"                  1 "$(grep -c '^apt: rust-coreutils auf hold gesetzt' "$T/apt.log")"
check "Log: 'apt: fertig.' steht drin"                1 "$(grep -c '^apt: fertig\.$' "$T/apt.log")"
check "Log: Schlusszeile 'Ende: ok'"                  1 "$(grep -c '^=== .* Ende: ok$' "$T/apt.log")"
check "Log: Schlusszeile ist die letzte Zeile"        1 "$(tail -n 1 "$T/apt.log" | grep -c 'Ende: ok$')"
check "Ausgabe endet mit 'fertig'"                    1 "$(out_has 'apt: fertig')"

# --- daily with a fresh stamp: nothing runs
now="$(date +%s)"
printf '%s\n' "$((now - 3600))" > "$T/state/apt-last-success"
log_lines="$(wc -l < "$T/apt.log" | tr -d ' ')"
run_apt
check "daily, Stempel 1 h alt: Log unverändert"       "$log_lines" "$(wc -l < "$T/apt.log" | tr -d ' ')"
check "daily, Stempel 1 h alt: Exit 0"                0 "$RC"
check "daily, Stempel 1 h alt: kein apt-get"          0 "$(calls '^apt-get ')"
check "daily, Stempel 1 h alt: Hinweis 'übersprungen'" 1 "$(out_has 'übersprungen')"

# --- daily with an old / future / broken stamp: runs
for s in "$((now - 90000))" "$((now + 99999))" "abc" ""; do
    printf '%s\n' "$s" > "$T/state/apt-last-success"
    run_apt
    check "daily, Stempel '${s:0:10}': läuft"         "1 1" "$(calls 'apt-get .* update$') $(calls 'apt-get .* upgrade$')"
done

# --- always ignores the stamp
printf '%s\n' "$((now - 60))" > "$T/state/apt-last-success"
mkconf "APT_UPGRADE=always"
run_apt
check "always, frischer Stempel: läuft trotzdem"      "1 1" "$(calls 'apt-get .* update$') $(calls 'apt-get .* upgrade$')"

# --- off / unknown / missing mode
reset_state; mkconf "APT_UPGRADE=off"
run_apt
check "off: Exit 0"                                   0 "$RC"
check "off: kein apt-get"                             0 "$(calls '^apt-get ')"
check "off: keine Ausgabe"                            0 "$(wc -c < "$T/out.txt" | tr -d ' ')"
check "off: kein Stempel"                             nein "$(stamp_exists)"

mkconf "APT_UPGRADE=banana"
run_apt
check "unbekannter Wert: Exit 0"                      0 "$RC"
check "unbekannter Wert: kein apt-get"                0 "$(calls '^apt-get ')"
check "unbekannter Wert: Warnung"                     1 "$(out_has 'unbekannter Wert APT_UPGRADE=banana')"

mkconf "WORKDIR=/x"
run_apt
check "ohne APT_UPGRADE-Zeile: Standard daily, läuft" "1 1" "$(calls 'apt-get .* update$') $(calls 'apt-get .* upgrade$')"
reset_state; rm -f "$CONF"
run_apt
check "ohne Konfig-Datei: Standard daily, läuft"      "1 1" "$(calls 'apt-get .* update$') $(calls 'apt-get .* upgrade$')"

# --- interval: 6h is the default, <N>h sets the distance, daily = 24 h
H=3600
stamp_ago() { printf '%s\n' "$(( $(date +%s) - $1 ))" > "$T/state/apt-last-success"; }   # stamp_ago <seconds>
ran() { echo "$(calls 'apt-get .* update$') $(calls 'apt-get .* upgrade$')"; }              # "1 1" = it ran, "0 0" = skipped
reset_state; mkconf "APT_UPGRADE=6h"
stamp_ago $((5 * H)); run_apt
check "6h, Stempel 5 h alt: übersprungen"             "0 0" "$(ran)"
check "6h, Stempel 5 h alt: Hinweis nennt 6h"         1 "$(out_has 'übersprungen (APT_UPGRADE=6h)')"
stamp_ago $((7 * H)); run_apt
check "6h, Stempel 7 h alt: läuft"                    "1 1" "$(ran)"
mkconf "WORKDIR=/x"
stamp_ago $((5 * H)); run_apt
check "Standard ohne Zeile = 6h: Stempel 5 h alt übersprungen" "0 0" "$(ran)"
stamp_ago $((7 * H)); run_apt
check "Standard ohne Zeile = 6h: Stempel 7 h alt läuft" "1 1" "$(ran)"
mkconf "APT_UPGRADE=daily"
stamp_ago $((23 * H)); run_apt
check "daily, Stempel 23 h alt: übersprungen"         "0 0" "$(ran)"
stamp_ago $((25 * H)); run_apt
check "daily, Stempel 25 h alt: läuft"                "1 1" "$(ran)"
mkconf "APT_UPGRADE=12h"
stamp_ago $((11 * H)); run_apt
check "12h, Stempel 11 h alt: übersprungen"           "0 0" "$(ran)"
stamp_ago $((13 * H)); run_apt
check "12h, Stempel 13 h alt: läuft"                  "1 1" "$(ran)"
mkconf "APT_UPGRADE=1h"
stamp_ago 1800; run_apt
check "1h, Stempel 30 min alt: übersprungen"          "0 0" "$(ran)"
stamp_ago $((2 * H)); run_apt
check "1h, Stempel 2 h alt: läuft"                    "1 1" "$(ran)"
mkconf "APT_UPGRADE=6h"
stamp_ago -99999; run_apt
check "6h, Stempel in der Zukunft: läuft"             "1 1" "$(ran)"
printf 'abc\n' > "$T/state/apt-last-success"; run_apt
check "6h, kaputter Stempel: läuft"                   "1 1" "$(ran)"
reset_state; run_apt
check "6h, ohne Stempel: läuft"                       "1 1" "$(ran)"
check "6h: Log-Kopf nennt mode=6h"                    1 "$(grep -c '^=== .* apt (mode=6h)$' "$T/apt.log")"
for bad in 0h 6 h 1000h 6H 06h "6 h" -6h; do
    reset_state; mkconf "APT_UPGRADE=$bad"; run_apt
    check "ungültig '$bad': Exit 0, kein apt-get"     "0 0 0" "$RC $(ran | cut -d' ' -f1) $(calls '^apt-get ')"
    check "ungültig '$bad': Warnung"                  1 "$(out_has 'unbekannter Wert APT_UPGRADE=')"
done

# --- failures never stop the start and leave no stamp
reset_state; mkconf "APT_UPGRADE=daily"
run_apt STUB_UPDATE_RC=100
check "update schlägt fehl: Exit 0"                   0 "$RC"
check "update schlägt fehl: kein upgrade"             0 "$(calls 'apt-get .* upgrade$')"
check "update schlägt fehl: kein Stempel"             nein "$(stamp_exists)"
check "update schlägt fehl: Meldung"                  1 "$(out_has 'update fehlgeschlagen')"
check "update schlägt fehl: kein apt-mark hold"       0 "$(calls '^apt-mark hold')"
check "update schlägt fehl: Log-Meldung"              1 "$(grep -c '^apt: update fehlgeschlagen' "$T/apt.log")"
check "update schlägt fehl: Ende-Zeile mit Grund"     1 "$(grep -c '^=== .* Ende: update-fehlgeschlagen$' "$T/apt.log")"
check "update schlägt fehl: kein 'Ende: ok'"          0 "$(grep -c 'Ende: ok' "$T/apt.log")"

run_apt STUB_UPGRADE_RC=100
check "upgrade schlägt fehl: Exit 0"                  0 "$RC"
check "upgrade schlägt fehl: kein Stempel"            nein "$(stamp_exists)"
check "upgrade schlägt fehl: Meldung nennt das Log"   1 "$(out_has 'upgrade fehlgeschlagen')"
check "upgrade schlägt fehl: Log-Meldung"             1 "$(grep -c '^apt: upgrade fehlgeschlagen' "$T/apt.log")"
check "upgrade schlägt fehl: Ende-Zeile mit Grund"    1 "$(grep -c '^=== .* Ende: upgrade-fehlgeschlagen$' "$T/apt.log")"

check "upgrade schlägt fehl: Fehler-Vermerk"          upgrade-fehlgeschlagen "$(cat "$T/state/apt-last-failure")"

run_apt STUB_DOWNLOAD_RC=124
check "Download schlägt fehl: kein upgrade"           0 "$(calls 'apt-get .* upgrade$')"
check "Download schlägt fehl: Fehler-Vermerk"         download-fehlgeschlagen "$(cat "$T/state/apt-last-failure")"
run_apt STUB_REPAIR_RC=100
check "Reparatur schlägt fehl: kein Download, kein upgrade" 0 "$(calls 'apt-get .* upgrade')"
check "Reparatur schlägt fehl: Fehler-Vermerk"        reparatur-fehlgeschlagen "$(cat "$T/state/apt-last-failure")"
mkconf "APT_UPGRADE=off"; run_apt
check "off: der Fehler-Vermerk bleibt"                ja "$([ -e "$T/state/apt-last-failure" ] && echo ja || echo nein)"
mkconf "APT_UPGRADE=daily"

# --- --background waits first, but only when a run is due
printf '#!/bin/bash\necho "sleep $*" >> "$STUB_LOG"\n' > "$T/stubs/sleep"; chmod +x "$T/stubs/sleep"
background() {
    : > "$STUB_LOG"
    env PATH="$T/stubs:$PATH" ROOTBRIDGE_APT_KEEP_PATH=1 ROOTBRIDGE_APT_ALLOW_NONROOT=1 ROOTBRIDGE_CONF="$CONF" \
        ROOTBRIDGE_APT_STATE_DIR="$T/state" ROOTBRIDGE_APT_LOG="$T/apt.log" ROOTBRIDGE_APT_UU_DIR="$T" bash "$APT" --background > "$T/out.txt" 2>&1
}
reset_state; background
check "--background: wartet 120 s vor dem update"     "sleep 120" "$(grep -m 1 -E '^(sleep|apt-get)' "$STUB_LOG")"
background
check "--background, nicht fällig: wartet nicht"      0 "$(calls '^sleep ')"
rm "$T/stubs/sleep"
reset_state

run_apt "STUB_AUDIT=iF  foo  1.0  broken"
check "dpkg --audit meldet etwas: Exit 0"             0 "$RC"
check "dpkg --audit meldet etwas: kein Stempel"       nein "$(stamp_exists)"
check "dpkg --audit meldet etwas: Warnung"            1 "$(out_has 'WARNUNG')"
check "dpkg --audit meldet etwas: Log-Warnung"        1 "$(grep -c '^apt: WARNUNG' "$T/apt.log")"
check "dpkg --audit meldet etwas: Ende-Zeile mit Grund" 1 "$(grep -c '^=== .* Ende: dpkg-audit-warnung$' "$T/apt.log")"
check "Fehlläufe: nie 'Ende: ok'"                0 "$(grep -c 'Ende: ok' "$T/apt.log")"

# --- holds
reset_state; mkconf "APT_UPGRADE=daily"
run_apt STUB_HOLD_RC=1
check "hold schlägt fehl: Exit 0 (Sitzung startet weiter)" 0 "$RC"
check "hold schlägt fehl: kein upgrade"              0 "$(calls 'apt-get .* upgrade$')"
check "hold schlägt fehl: kein Stempel"              nein "$(stamp_exists)"
check "hold schlägt fehl: Warnung"                   1 "$(out_has 'hold für rust-coreutils fehlgeschlagen')"
check "hold schlägt fehl: Ende-Zeile mit Grund"       1 "$(grep -c '^=== .* Ende: hold-fehlgeschlagen$' "$T/apt.log")"
run_apt
check "hold nach Fehler: erneuter Versuch"           1 "$(calls '^apt-mark hold rust-coreutils$')"
check "hold nach Fehler: upgrade läuft"              1 "$(calls 'apt-get .* upgrade$')"
check "hold nach Fehler: Stempel geschrieben"        ja "$(stamp_exists)"

reset_state; mkconf "APT_UPGRADE=daily"
run_apt "STUB_INSTALLED=rust-coreutils coreutils"
check "nur installierte Pakete werden gehalten"       2 "$(calls '^apt-mark hold ')"
check "nicht installiert: kein hold für gnu-coreutils" 0 "$(calls '^apt-mark hold gnu-coreutils$')"

reset_state; printf '%s\n' rust-coreutils > "$STUB_HOLDS"
run_apt
check "schon auf hold: nicht doppelt gesetzt"         0 "$(calls '^apt-mark hold rust-coreutils$')"
check "schon auf hold: die anderen drei schon"        3 "$(calls '^apt-mark hold ')"

reset_state; mkconf "APT_UPGRADE=daily" "APT_HOLD="
run_apt
check "APT_HOLD leer: kein hold"                      0 "$(calls '^apt-mark hold')"
reset_state; mkconf "APT_UPGRADE=daily"
UU_DIR="$T/no-uutils" run_apt
check "Ohne uutils, ohne APT_HOLD (Debian): kein hold" 0 "$(calls '^apt-mark hold')"
check "APT_HOLD leer: upgrade läuft"                  1 "$(calls 'apt-get .* upgrade$')"

reset_state; mkconf "APT_UPGRADE=daily" 'APT_HOLD="foo bar"'
run_apt "STUB_INSTALLED=foo rust-coreutils"
check "APT_HOLD eigene Liste: nur foo (installiert)"  "apt-mark hold foo" "$(grep '^apt-mark hold ' "$STUB_LOG")"

reset_state; mkconf "APT_UPGRADE=daily" 'APT_HOLD=a;b $(id)'
run_apt
check "APT_HOLD mit Sonderzeichen: Standardliste"     4 "$(calls '^apt-mark hold ')"

# --- APT_TIMEOUT
for pair in "900:900" "60:60" "3600:3600" "5:600" "99999:600" "abc:600" "-1:600"; do
    reset_state; mkconf "APT_UPGRADE=daily" "APT_TIMEOUT=${pair%%:*}"
    run_apt
    check "APT_TIMEOUT=${pair%%:*} -> ${pair##*:} s"  "timeout 120|timeout ${pair##*:}" "$(grep '^timeout ' "$STUB_LOG" | tr '\n' '|' | sed 's/|$//')"
done

# --- log stays small
reset_state; mkconf "APT_UPGRADE=daily"
awk 'BEGIN { for (i = 0; i < 5000; i++) print "old log line " i " with some padding to make the file big enough, 0123456789" }' > "$T/apt.log"
size_before="$(wc -c < "$T/apt.log" | tr -d ' ')"
run_apt
check "Log > 256 KiB wird gekürzt"                    1 "$([ "$(wc -c < "$T/apt.log")" -lt "$size_before" ] && echo 1 || echo 0)"
check "Log: neuer Lauf steht drin"                    1 "$(grep -c '^=== .* apt (mode=' "$T/apt.log")"
check "Log: gekürzt, der neue Lauf ist vollständig"   1 "$(tail -n 1 "$T/apt.log" | grep -c 'Ende: ok$')"

# --- not root (only checkable when the tests do not run as root)
if [ "$(id -u)" -ne 0 ]; then
    reset_state; mkconf "APT_UPGRADE=daily"; : > "$STUB_LOG"
    env PATH="$T/stubs:$PATH" ROOTBRIDGE_APT_KEEP_PATH=1 ROOTBRIDGE_CONF="$CONF" \
        ROOTBRIDGE_APT_STATE_DIR="$T/state" ROOTBRIDGE_APT_LOG="$T/apt.log" bash "$APT" > "$T/out.txt" 2>&1
    check "ohne root: Exit 0"                         0 "$?"
    check "ohne root: kein apt-get"                   0 "$(calls '^apt-get ')"
    check "ohne root: Hinweis"                        1 "$(out_has 'braucht root')"
fi

# ------------------------------------------------------ 2. guest installer
gconf() { printf '%s' "$1/etc/termux-rootbridge.conf"; }
gval() { grep "^$2=" "$(gconf "$1")" 2>/dev/null || true; }
gcount() { grep -c "^$2=" "$(gconf "$1")" 2>/dev/null || true; }
ginstall() {  # ginstall <stage> [args...]
    local stage="$1"; shift
    bash "$GUEST" --root "$stage" --autonomous no "$@" > "$T/guest.log" 2>&1
}
cbak() { find "$1/etc" -name 'termux-rootbridge.conf.bak-*' 2>/dev/null | wc -l | tr -d ' '; }

S="$T/g1"
mkdir -p "$S/usr/lib/cargo/bin/coreutils"   # a guest with uutils (Ubuntu 26.04)
ginstall "$S"
check "Gast ohne Option: Installer läuft"             0 "$?"
check "Gast: APT_UPGRADE=6h als Standard"             "APT_UPGRADE=6h" "$(gval "$S" APT_UPGRADE)"
check "Gast: APT_TIMEOUT=600"                          "APT_TIMEOUT=600" "$(gval "$S" APT_TIMEOUT)"
check "Gast: kein APT_HOLD geschrieben (rootbridge-apt entscheidet)" "" "$(gval "$S" APT_HOLD)"
S0="$T/g0"
ginstall "$S0"
echo 'APT_HOLD=rust-coreutils gnu-coreutils coreutils-from-uutils coreutils' >> "$(gconf "$S0")"   # an earlier installer's
ginstall "$S0"
check "Gast: die frühere Standardliste geht"          "" "$(gval "$S0" APT_HOLD)"
echo 'APT_HOLD=foo' >> "$(gconf "$S0")"
ginstall "$S0"
check "Gast: eine eigene Liste bleibt"                "APT_HOLD=foo" "$(gval "$S0" APT_HOLD)"
check "Gast: rootbridge-apt installiert"              ja "$([ -x "$S/usr/local/bin/rootbridge-apt" ] && echo ja || echo nein)"
check "Gast: rootbridge-apt hat Gast-Shebang"         "#!/bin/bash" "$(head -n 1 "$S/usr/local/bin/rootbridge-apt")"
check "Gast: rootbridge-claude ruft run_maintenance"  1 "$(grep -c '^run_maintenance$' "$S/usr/local/bin/rootbridge-claude")"

before="$(cksum < "$(gconf "$S")")"; b0="$(cbak "$S")"
ginstall "$S"
check "Gast zweiter Lauf: Konfig unverändert"         "$before" "$(cksum < "$(gconf "$S")")"
check "Gast zweiter Lauf: keine neue Sicherung"       "$b0" "$(cbak "$S")"

ginstall "$S" --apt-upgrade off
check "Gast --apt-upgrade off"                        "APT_UPGRADE=off" "$(gval "$S" APT_UPGRADE)"
check "Gast --apt-upgrade off: genau eine Zeile"      1 "$(gcount "$S" APT_UPGRADE)"
check "Gast --apt-upgrade off: WORKDIR bleibt"        "WORKDIR=/root/work" "$(gval "$S" WORKDIR)"
before="$(cksum < "$(gconf "$S")")"; b0="$(cbak "$S")"
ginstall "$S" --apt-upgrade off
check "Gast --apt-upgrade off wiederholt: unverändert" "$before" "$(cksum < "$(gconf "$S")")"
check "Gast --apt-upgrade off wiederholt: keine Sicherung" "$b0" "$(cbak "$S")"
ginstall "$S"
check "Gast ohne Option: off bleibt"                  "APT_UPGRADE=off" "$(gval "$S" APT_UPGRADE)"
ginstall "$S" --apt-upgrade always
check "Gast --apt-upgrade always"                     "APT_UPGRADE=always" "$(gval "$S" APT_UPGRADE)"
ginstall "$S" --apt-upgrade daily
check "Gast --apt-upgrade daily"                      "APT_UPGRADE=daily" "$(gval "$S" APT_UPGRADE)"
ginstall "$S" --apt-upgrade 12h
check "Gast --apt-upgrade 12h"                        "APT_UPGRADE=12h" "$(gval "$S" APT_UPGRADE)"
ginstall "$S" --apt-upgrade 6h
check "Gast --apt-upgrade 6h"                         "APT_UPGRADE=6h" "$(gval "$S" APT_UPGRADE)"
check "Gast --apt-upgrade 6h: genau eine Zeile"       1 "$(gcount "$S" APT_UPGRADE)"

S="$T/old-timeout"; mkdir -p "$S/etc"
printf '%s\n' "APT_TIMEOUT=1800" > "$(gconf "$S")"
ginstall "$S"
check "Alter Standard: 1800 -> 600 Sekunden"           "APT_TIMEOUT=600" "$(gval "$S" APT_TIMEOUT)"
before="$(cksum < "$(gconf "$S")")"; b0="$(cbak "$S")"
ginstall "$S"
check "Timeout-Migration zweiter Lauf: unverändert"    "$before" "$(cksum < "$(gconf "$S")")"
check "Timeout-Migration zweiter Lauf: keine Sicherung" "$b0" "$(cbak "$S")"

S="$T/g2"; mkdir -p "$S/etc"; printf '%s\n' "WORKDIR=/srv/mine" "APT_UPGRADE=always" "APT_TIMEOUT=900" > "$(gconf "$S")"
ginstall "$S"
check "Eigene Werte bleiben: APT_UPGRADE"             "APT_UPGRADE=always" "$(gval "$S" APT_UPGRADE)"
check "Eigene Werte bleiben: APT_TIMEOUT"             "APT_TIMEOUT=900" "$(gval "$S" APT_TIMEOUT)"
check "Eigene Werte bleiben: WORKDIR"                 "WORKDIR=/srv/mine" "$(gval "$S" WORKDIR)"

for bad in "" Daily banana "on" "daily;id" "-x" 0h 6 h 1000h 6H 06h "6 h" -6h; do
    S="$T/bad"; rm -rf "$S"
    bash "$GUEST" --root "$S" --autonomous no --apt-upgrade "$bad" > /dev/null 2>&1
    code=$?
    check "ungültiger Modus '${bad:0:8}': Abbruch mit 2"  2 "$code"
    check "ungültiger Modus '${bad:0:8}': nichts geschrieben" nein "$([ -e "$S" ] && echo ja || echo nein)"
done
bash "$GUEST" --root "$T/bad" --apt-upgrade > /dev/null 2>&1
check "--apt-upgrade ohne Wert: Abbruch mit 2"        2 "$?"

S="$T/g3"; ginstall "$S"; mkdir -p "$S/var/lib/termux-rootbridge"; echo 1 > "$S/var/lib/termux-rootbridge/apt-last-success"
bash "$GUEST" --root "$S" --uninstall > "$T/guest.log" 2>&1
check "Deinstallation: rootbridge-apt entfernt"       nein "$([ -e "$S/usr/local/bin/rootbridge-apt" ] && echo ja || echo nein)"
check "Deinstallation: Stempel-Ordner entfernt"       nein "$([ -e "$S/var/lib/termux-rootbridge" ] && echo ja || echo nein)"

# ----------------------------------------------- 3. install.sh (fake Termux)
H="$T/home"; P="$T/prefix"; GROOT="$T/groot"; GUEST_ROOT="$T/guestroot"
mkdir -p "$H" "$P/bin" "$GROOT/var/tmp" "$P/var/lib/proot-distro/containers/ubuntu"
ln -s "$GROOT" "$P/var/lib/proot-distro/containers/ubuntu/rootfs"
cp "$ROOT/tests/stubs/proot-distro-guest-installer" "$T/stubs/proot-distro"
printf '#!/bin/bash\nexit 0\n' > "$T/stubs/termux-reload-settings"
chmod +x "$T/stubs/proot-distro" "$T/stubs/termux-reload-settings"
export PROOT_LOG="$T/proot.log" STUB_GROOT="$GROOT" STUB_GUEST_ROOT="$GUEST_ROOT"
: > "$PROOT_LOG"
[ -x "$T/stubs/proot-distro" ] && [ -d "$P/bin" ] || { echo "ABBRUCH: Testumgebung unvollständig" >&2; exit 1; }

rinstall() {  # rinstall <home> [args...]  (fake HOME/PREFIX, stub proot-distro, no migration, no deps check)
    local home="$1"; shift
    HOME="$home" PREFIX="$P" PATH="$T/stubs:$PATH" ROOTBRIDGE_ALLOW_GUEST=1 BRIDGE_DIR="$home/.rootbridge" \
        bash "$INSTALL" --no-boot --no-migrate --no-deps-check --no-extra-keys --no-setup --autonomous no "$@" > "$T/install.log" 2>&1
}
CFG="$H/.config/termux-rootbridge/config"
tval() { grep '^APT_UPGRADE=' "$CFG" 2>/dev/null || true; }
tcount() { grep -c '^APT_UPGRADE=' "$CFG" 2>/dev/null || true; }
gv() { grep '^APT_UPGRADE=' "$GUEST_ROOT/etc/termux-rootbridge.conf" 2>/dev/null || true; }
passed() { grep -c -- "--apt-upgrade $1" "$PROOT_LOG" || true; }

rinstall "$H" --no-apt-upgrade
check "install.sh --no-apt-upgrade: läuft durch"      0 "$?"
check "Termux-Konfig: APT_UPGRADE=off"                "APT_UPGRADE=off" "$(tval)"
check "Termux-Konfig: genau eine Zeile"               1 "$(tcount)"
check "Gast-Installer bekam --apt-upgrade off"        1 "$(passed off)"
check "Gast-Konfig: APT_UPGRADE=off"                  "APT_UPGRADE=off" "$(gv)"

cfg_before="$(cksum < "$CFG")"
rinstall "$H"
check "Zweiter Lauf ohne Option: läuft durch"         0 "$?"
check "Zweiter Lauf: Termux-Konfig unverändert"       "$cfg_before" "$(cksum < "$CFG")"
check "Zweiter Lauf: off aus der Konfig übernommen"   2 "$(passed off)"

rm -rf "$GUEST_ROOT"
rinstall "$H"
check "Frischer Gast: off kommt aus der Termux-Konfig" "APT_UPGRADE=off" "$(gv)"

rinstall "$H" --apt-upgrade always
check "--apt-upgrade always: Termux-Konfig"           "APT_UPGRADE=always" "$(tval)"
check "--apt-upgrade always: weiter eine Zeile"       1 "$(tcount)"
check "--apt-upgrade always: Gast-Konfig"             "APT_UPGRADE=always" "$(gv)"

rinstall "$H" --no-apt-upgrade --apt-upgrade daily
check "Letzte Option gewinnt (daily)"                 "APT_UPGRADE=daily" "$(tval)"

# hand-edited invalid value in the Termux config: ignored, nothing passed on
sed -i 's|^APT_UPGRADE=.*|APT_UPGRADE=banana|' "$CFG"
: > "$PROOT_LOG"
rinstall "$H"
check "Ungültiger Wert in der Konfig wird ignoriert"  0 "$(grep -c -- '--apt-upgrade' "$PROOT_LOG")"

# no config, no option: nothing passed on, the guest falls back to its default
H2="$T/home2"; mkdir -p "$H2"; : > "$PROOT_LOG"; rm -rf "$GUEST_ROOT"
rinstall "$H2"
check "Ohne Option und Konfig: Installer läuft"       0 "$?"
check "Ohne Option und Konfig: nichts an den Gast"    0 "$(grep -c -- '--apt-upgrade' "$PROOT_LOG")"
check "Ohne Option und Konfig: keine Zeile in Termux" 0 "$(grep -c '^APT_UPGRADE=' "$H2/.config/termux-rootbridge/config")"
check "Ohne Option und Konfig: Gast-Standard 6h"      "APT_UPGRADE=6h" "$(gv)"

# invalid option values: abort with 2 before anything is written
for bad in banana Daily "" "-x" 0h 1000h 6H; do
    H3="$T/home3"; rm -rf "$H3"; mkdir -p "$H3"
    HOME="$H3" PREFIX="$P" PATH="$T/stubs:$PATH" ROOTBRIDGE_ALLOW_GUEST=1 bash "$INSTALL" --no-deps-check --apt-upgrade "$bad" > /dev/null 2>&1
    check "install.sh --apt-upgrade '$bad': Abbruch mit 2" 2 "$?"
    check "install.sh --apt-upgrade '$bad': nichts geschrieben" nein "$([ -e "$H3/.config" ] && echo ja || echo nein)"
done
HOME="$H3" PREFIX="$P" PATH="$T/stubs:$PATH" ROOTBRIDGE_ALLOW_GUEST=1 bash "$INSTALL" --no-deps-check --apt-upgrade > /dev/null 2>&1
check "install.sh --apt-upgrade ohne Wert: Abbruch mit 2" 2 "$?"

# --no-guest: mode is stored, guest installer not called
H4="$T/home4"; mkdir -p "$H4"; : > "$PROOT_LOG"
rinstall "$H4" --no-guest --no-apt-upgrade
check "--no-guest: Modus gespeichert"                 "APT_UPGRADE=off" "$(grep '^APT_UPGRADE=' "$H4/.config/termux-rootbridge/config")"
check "--no-guest: Gast-Installer nicht aufgerufen"   0 "$(wc -l < "$PROOT_LOG" | tr -d ' ')"

# --help mentions the options
help_out="$(bash "$INSTALL" --help 2>&1)"
check "--help nennt --no-apt-upgrade"                 1 "$(printf '%s\n' "$help_out" | grep -c -- '--no-apt-upgrade\]')"

echo
finish
