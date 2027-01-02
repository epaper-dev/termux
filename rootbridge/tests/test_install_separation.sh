#!/usr/bin/env bash
# Test: install.sh and the separation of the agents in one go: the question (asked once, default no), --separation, --no-separation,
# what is called in which order (agents-install --yes, then separation setup --yes), a run that
# is cut off is carried on by the next one, and nothing happens when the agents run separated already.
# Nothing real is touched: fake HOME/PREFIX; proot-distro is a stub, and so is every call of rootbridge (through the bash of the fake
# PREFIX, the interpreter of the installed rootbridge).
#   bash tests/test_install_separation.sh
set -u

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
# shellcheck source=lib.sh
. "$ROOT/tests/lib.sh"
INSTALL="$ROOT/install.sh"
make_tmp

P="$T/prefix"; LOG="$T/calls.log"
mkdir -p "$P/bin" "$T/stubs" "$T/storage"
cat > "$T/stubs/proot-distro" <<'EOF2'
#!/bin/bash
echo "proot-distro $*" >> "$STUB_LOG"
case "$1" in
    install) mkdir -p "$PREFIX/var/lib/proot-distro/containers/$2/rootfs/root" ;;
esac
exit 0
EOF2
cat > "$P/bin/bash" <<EOF2
#!$(command -v bash)
# the installed rootbridge runs here: its commands are logged, the rest is the real bash
case "\${2:-}" in
    agents-install|agents-renew|separation|protect|stop|daemon-start|daemon-stop|voice|phantom-killer)
        echo "rootbridge \${*:2}" | sed "s|\$STUB_REPO|REPO|" >> "\$STUB_LOG"
        case "\${2:-}" in
            agents-renew) printf 'claude: erneuert\ncodex: veraltet\nopencode: veraltet\n' ;;
            agents-install) [ -z "\${STUB_APPS_FAIL:-}" ] ;;
            stop) [ -z "\${STUB_STOP_NO:-}" ] || { echo 'Nichts beendet, alles läuft weiter' >&2; exit 3; } ;;
            separation) case "\${3:-}" in
                setup) if [ "\${4:-}" = --check ]; then
                           [ -z "\${STUB_ROOM_FAIL:-}" ] || { echo 'rootbridge: Zu wenig Platz: es fehlen rund 7 MB' >&2; exit 1; }
                           exit 0
                       fi
                       [ -n "\${STUB_SETUP_FAIL:-}" ] && { printf 'rootbridge: Gast: 9 MB\nZu wenig Platz: es fehlen rund 7 MB\n' >&2; exit 1; }
                       if [ -n "\${STUB_NOROOT:-}" ]; then echo claude > "\$HOME/.config/termux-rootbridge/separation"; : > "\$HOME/.config/termux-rootbridge/separation-apps"; exit 0; fi
                       printf 'claude\ncodex\nopencode\n' > "\$HOME/.config/termux-rootbridge/separation" ;;
                on) [ -z "\${STUB_ON_FAIL:-}" ] || { echo "rootbridge: \$STUB_ON_FAIL" >&2; exit 1; }
                    printf 'claude\ncodex\nopencode\n' > "\$HOME/.config/termux-rootbridge/separation" ;;
                off) [ -n "\${STUB_OFF_FAIL:-}" ] && exit 1; rm -f "\$HOME/.config/termux-rootbridge/separation" ;;
            esac ;;
            *) exit 0 ;;
        esac ;;
    *) exec $(command -v bash) "\$@" ;;
esac
EOF2
printf '#!/bin/bash\nexit 0\n' > "$T/stubs/termux-reload-settings"
chmod +x "$T/stubs"/* "$P/bin/bash"

# the checkout the installer runs from: a copy
REPOCOPY="$T/repo"; mkdir -p "$REPOCOPY"; cp -r "$ROOT/." "$REPOCOPY/"; rm -rf "$REPOCOPY/.git"
INSTALL="$REPOCOPY/install.sh"

dinst() {   # dinst <answers> [args]: install.sh with the guest in place, answers on stdin as on a terminal
    local answers="$1"; shift
    : > "$LOG"
    printf '%s' "$answers" | env HOME="$H" PREFIX="$P" PATH="$T/stubs:$PATH" ROOTBRIDGE_ALLOW_GUEST=1 BRIDGE_DIR="$H/.rootbridge" \
        ROOTBRIDGE_FORCE_INTERACTIVE=1 STUB_LOG="$LOG" STUB_REPO="$REPOCOPY" RB_BACKUP_DIR="$T/backup" RB_STORAGE_CHECK="$T/storage" \
        bash "$INSTALL" --no-deps-check --no-migrate --no-boot --no-extra-keys --no-colors --autonomous no --distro ubuntu \
        --claude --no-codex --no-opencode --no-mods --no-cross-session --phantom-killer-on --language de --no-voice --no-speak --remote-name x "$@" > "$T/install.log" 2>&1
    IRC=$?
}
cget() { sed -n "s/^$1=//p" "$H/.config/termux-rootbridge/config" 2>/dev/null | tail -n 1; }
calls() { grep -c -- "$1" "$LOG" || true; }
line_of() { grep -n -- "$1" "$LOG" | head -n 1 | cut -d: -f1; }
separated_now() { [ -s "$H/.config/termux-rootbridge/separation" ] && echo ja || echo nein; }

# --- no option, the answer is no (also what Enter does): nothing, stored as off, not asked again
H="$T/h1"; mkdir -p "$H"
dinst $'n\n'
check "Frage mit nein: Installer läuft"             0 "$IRC"
check "Frage mit nein: gefragt"                     1 "$(grep -c 'getrennt laufen lassen' "$T/install.log")"
check "Frage mit nein: nichts aufgerufen, aus gespeichert" "0 0 off" "$(calls 'agents-install') $(calls 'separation setup') $(cget SEPARATION)"
dinst ''
check "danach: nicht noch einmal gefragt"           "0 0" "$(grep -c 'getrennt laufen lassen' "$T/install.log") $(calls 'separation')"

# --- the answer is yes: the apps, the move, in this order
H="$T/h2"; mkdir -p "$H"
dinst $'j\n'
check "Frage mit ja: Installer läuft, an gespeichert" "0 on" "$IRC $(cget SEPARATION)"
check "Frage mit ja: erst die Apps ohne zweite Frage, dann die Sitzungen beenden, dann der Umzug ohne zweite Frage" \
      "agents-install --yes|stop|separation setup --yes" \
      "$(grep -E 'agents-install|^rootbridge stop|separation setup' "$LOG" | sed 's|^rootbridge ||' | paste -sd'|')"
check "Frage mit ja: getrennt, gemeldet"            "ja 1" "$(separated_now) $(grep -c 'Trennung eingerichtet' "$T/install.log")"
check "Frage mit ja: am Ende einfach fertig"        "1 0" "$(grep -c '^Fertig\. Weiter' "$T/install.log") $(grep -c WICHTIG "$T/install.log")"
dinst ''
check "danach ohne Option: schon getrennt, keine Apps mehr, Schutz noch einmal gesetzt" "0 1 1" "$(calls 'agents-install') $(grep -c 'laufen schon getrennt' "$T/install.log") $(calls 'protect on')"
check "danach ohne Option: erneuert Apps mit gleichem Schlüssel und nennt die anderen" "1 1 1" "$(calls '^rootbridge agents-renew --update$') $(grep -c 'Apps der Agenten erneuert: claude$' "$T/install.log") $(grep -c 'Neue Apps gibt es für: codex opencode\.' "$T/install.log")"
check "installiert: welche Apps dazugehören" "ja ja" \
      "$(for f in RELEASE SHA256SUMS; do cmp -s "$ROOT/agents-apk/prebuilt/$f" "$P/lib/termux-rootbridge/agents-apk/$f" && echo ja; done | paste -sd' ')"

# --- separated with one agent only (setup ran when only one app was there): the others get their apps and a second setup
H="$T/h2b"; mkdir -p "$H/.config/termux-rootbridge"; printf 'claude\n' > "$H/.config/termux-rootbridge/separation"
dinst '' --separation
check "nur claude getrennt: Apps und zweiter Umzug" "1 1 1" "$(calls 'agents-install') $(calls 'separation setup --yes') $(grep -c 'Es fehlen: codex opencode' "$T/install.log")"
check "nur claude getrennt: danach alle drei in der Liste" "claude codex opencode" "$(paste -sd' ' "$H/.config/termux-rootbridge/separation")"

# --- --separation without a question; the first run is cut off (setup fails), the next one goes on without an option
H="$T/h3"; mkdir -p "$H"
echo 1.0.0 > "$P/lib/termux-rootbridge/VERSION"
STUB_SETUP_FAIL=1 dinst '' --separation
check "--separation, Umzug scheitert: Installer macht weiter und endet mit Fehler" "1 nein" "$IRC $(separated_now)"
check "... und die Nummer bleibt die alte: rootbridge update installiert noch einmal" 1.0.0 "$(cat "$P/lib/termux-rootbridge/VERSION")"
check "--separation: keine Frage, Meldung, gespeichert" "0 1 on" "$(grep -c 'getrennt laufen lassen' "$T/install.log") $(grep -c '^Trennung nicht abgeschlossen' "$T/install.log") $(cget SEPARATION)"
check "--separation, Umzug scheitert: kein bloßes Fertig, der Grund steht in der letzten Zeile" \
      "0 1 WICHTIG: Trennung nicht abgeschlossen: Zu wenig Platz: es fehlen rund 7 MB. Noch einmal: bash install.sh" \
      "$(grep -c '^Fertig\. Weiter' "$T/install.log") $(grep -c '^Fertig, aber nicht alles' "$T/install.log") $(tail -n 1 "$T/install.log")"
dinst ''
check "nächster Lauf ohne Option: macht weiter" "1 ja" "$(calls 'separation setup --yes') $(separated_now)"

# --- the apps cannot be installed: no move
H="$T/h4"; mkdir -p "$H"
STUB_APPS_FAIL=1 dinst '' --separation
check "Apps scheitern: kein Umzug, Meldung, Fehlerstatus" "0 1 nein 1" "$(calls 'separation setup') $(grep -c '^Trennung nicht abgeschlossen' "$T/install.log") $(separated_now) $IRC"

# --- --no-separation: the way back, once; without separation nothing is called
H="$T/h6"; mkdir -p "$H"
dinst '' --separation
check "vor dem Zurück: getrennt" ja "$(separated_now)"
STUB_OFF_FAIL=1 dinst '' --no-separation
check "--no-separation, Rückweg scheitert (Sitzung läuft): Fehler, noch getrennt, an bleibt gespeichert, Meldung" "1 ja on 1" "$IRC $(separated_now) $(cget SEPARATION) $(grep -c '^Die Agenten laufen noch getrennt' "$T/install.log")"
dinst '' --no-separation
check "--no-separation: separation off --yes aufgerufen, nicht mehr getrennt, aus gespeichert, Erfolg" "1 nein off 0" "$(calls 'separation off --yes') $(separated_now) $(cget SEPARATION) $IRC"
check "alles hat geklappt: die neue Nummer" "$(cat "$ROOT/VERSION")" "$(cat "$P/lib/termux-rootbridge/VERSION")"
dinst '' --no-separation
check "--no-separation ohne Trennung: nichts aufgerufen" "0" "$(calls 'separation')"

# --- --separation after a way back: into the separated guest that is there, no new one
: > "$H/.config/termux-rootbridge/separation-copy"
STUB_ON_FAIL='Die Arbeit hat sich auf beiden Seiten geändert' dinst '' --separation
check "--separation nach dem Rückweg, on scheitert: kein neues Einrichten, der Grund steht in der letzten Zeile" \
      "1 0 nein WICHTIG: Die Agenten laufen noch im gemeinsamen Gast: Die Arbeit hat sich auf beiden Seiten geändert" "$IRC $(calls 'separation setup') $(separated_now) $(tail -n 1 "$T/install.log")"
STUB_ON_FAIL='In x liegt keine fertige Kopie: rootbridge separation setup' dinst ''
check "--separation, die Kopie wurde nie fertig: das Einrichten geht weiter" "0 1 ja" "$IRC $(calls 'separation setup --yes') $(separated_now)"
rm "$H/.config/termux-rootbridge/separation"
dinst ''
check "--separation nach dem Rückweg: erst die Sitzungen beenden, dann on" "0 0 stop|separation on --yes ja" \
      "$IRC $(calls 'separation setup') $(grep -E '^rootbridge (stop|separation)' "$LOG" | sed 's|^rootbridge ||' | paste -sd'|') $(separated_now)"

# --- without root: the same steps, each agent in its app; only claude is installed here, so only it counts
H="$T/h7"; mkdir -p "$H"
dinst $'n\n' --no-root
check "ohne Root, Frage mit nein: eigene Frage, nichts aufgerufen, aus gespeichert" "0 1 0 0 off" \
      "$IRC $(grep -c 'Android fragt bei jeder App' "$T/install.log") $(grep -c 'getrennt laufen lassen.*Braucht Root' "$T/install.log") $(calls 'agents-install') $(cget SEPARATION)"
H="$T/h8a"; mkdir -p "$H"
STUB_ROOM_FAIL=1 dinst '' --no-root --separation
check "ohne Root, zu wenig Platz: keine App, der Grund steht in der letzten Zeile" "1 0 0 WICHTIG: Trennung nicht abgeschlossen: Zu wenig Platz: es fehlen rund 7 MB. Noch einmal: bash install.sh" \
      "$IRC $(calls 'agents-install') $(calls 'separation setup --yes') $(tail -n 1 "$T/install.log")"
H="$T/h9"; mkdir -p "$H"
STUB_STOP_NO=1 dinst $'j\n'
check "Sitzungen nicht beenden: kein Umzug, der Grund steht in der letzten Zeile" \
      "1 0 WICHTIG: Trennung nicht abgeschlossen: Nichts beendet, alles läuft weiter. Noch einmal: bash install.sh" \
      "$IRC $(calls 'separation setup --yes') $(tail -n 1 "$T/install.log")"
H="$T/h8"; mkdir -p "$H"
STUB_NOROOT=1 dinst $'j\n' --no-root
check "ohne Root, Frage mit ja: erst der Platz, dann dieselben Schritte" "0 on separation setup --check|agents-install --yes|stop|separation setup --yes" \
      "$IRC $(cget SEPARATION) $(grep -E 'agents-install|^rootbridge stop|separation setup' "$LOG" | sed 's|^rootbridge ||' | paste -sd'|')"
STUB_NOROOT=1 dinst '' --codex
check "ohne Root, Codex wurde nicht gekoppelt: Fehler, in der letzten Zeile" "1 WICHTIG: Noch nicht getrennt: codex (siehe oben). Noch einmal: bash install.sh" "$IRC $(tail -n 1 "$T/install.log")"
STUB_NOROOT=1 dinst ''
check "ohne Root, danach: Codex und OpenCode sind nicht dabei und fehlen nicht" "0 0 1" "$IRC $(calls 'agents-install') $(grep -c 'laufen schon getrennt' "$T/install.log")"
check "ohne Root, danach: was agents-renew sagt, ist gleich zu sehen" "1 1" "$(calls '^rootbridge agents-renew --update$') $(grep -c '^claude: erneuert$' "$T/install.log")"
dinst '' --no-separation
check "ohne Root, --no-separation: der Rückweg" "0 1 nein off" "$IRC $(calls 'separation off --yes') $(separated_now) $(cget SEPARATION)"
H="$T/h9"; mkdir -p "$H/.config/termux-rootbridge"; echo claude > "$H/.config/termux-rootbridge/separation"; printf 'PHONE_ROOT=off\nSEPARATION=on\n' > "$H/.config/termux-rootbridge/config"
dinst ''
check "ohne Root, eine Trennung mit Root: nicht angefasst, die Wahl bleibt" "0 0 0 on" "$IRC $(calls 'separation') $(calls 'agents-renew') $(cget SEPARATION)"

# --- --no-guest: not asked, nothing
H="$T/h7"; mkdir -p "$H"
dinst $'j\n' --no-guest
check "--no-guest: keine Frage, nichts aufgerufen"   "0 0" "$(grep -c 'getrennt laufen lassen' "$T/install.log") $(calls 'agents-install')"

# --- uninstall.sh: without a terminal it asks nothing and names the command for the apps; without the note it says nothing about them
H="$T/h8"; mkdir -p "$H/.config/termux-rootbridge" "$P/bin"
uninst() {
    : > "$LOG"
    env HOME="$H" PREFIX="$P" PATH="$T/stubs:$PATH" STUB_LOG="$LOG" bash "$REPOCOPY/uninstall.sh" --no-guest < /dev/null > "$T/uninstall.log" 2>&1
    URC=$?
}
uninst
check "uninstall.sh ohne Notiz: nichts über die Apps" "0 0" "$URC $(grep -c 'Apps der Agenten' "$T/uninstall.log")"
printf 'claude\ncodex\n' > "$H/.config/termux-rootbridge/agent-apps"
uninst
check "uninstall.sh mit Notiz, ohne Terminal: Hinweis mit dem Befehl, nichts gefragt" "0 1 1 0" \
      "$URC $(grep -c 'Apps der Agenten sind noch da' "$T/uninstall.log") $(grep -c 'pm uninstall dev.epaper.rootbridge.agent' "$T/uninstall.log") $(calls 'agents-uninstall')"
printf '#!/bin/bash\nexit "$STUB_STOP"\n' > "$REPOCOPY/termux/bin/rootbridge"
printf '#!/bin/bash\n' > "$T/stubs/rootbridge"; chmod +x "$T/stubs/rootbridge"   # the installed one: an older version
STUB_STOP=3 uninst
check "uninstall.sh, stop mit nein beantwortet: nichts deinstalliert" "1 Nichts deinstalliert." "$URC $(cat "$T/uninstall.log")"
STUB_STOP=1 uninst
check "uninstall.sh, rootbridge selbst ist kaputt: es geht weiter" "0 0" "$URC $(grep -c 'Nichts deinstalliert' "$T/uninstall.log")"

finish
