# shellcheck shell=bash
# rootbridge-apps.sh - the separation without root: each agent has its guest in its own app (agents-apk/README.md), which starts the sessions.
# Read by rootbridge separation; app_ask, app_way and app_idle are in rootbridge itself. RB_SEPARATION_DIR is a folder of Termux here, with
# the exchange folders and, for the time of the way back, a copy of the homes and the work.
RB_APPS_RESERVE_KB=1500000      # that much stays free; a part of the copies is only there for a while and is free again after it
RB_APPS_BACK_RESERVE_KB=500000  # and that much on the way back, which must not fail for a copy that is gone right after
# what of /root in the app does not come to Termux, for tar and du: folders of their own, and the caches and programs that
# rootbridge-separation-end.sh (merge) would leave out anyway
RB_APPS_NOT_IN_HOME=(--exclude='./work/*' --exclude='./share/*' --exclude=./.cache --exclude=./.npm --exclude=./.codex/packages
    --exclude=./.local/share/claude --exclude=./.local/bin --exclude=./.opencode/bin
    --exclude=./.rootbridge-vor-hinweg --exclude=./.rootbridge-hinweg)

# app_paired: the agents whose app is paired with this Termux
app_paired() {
    local agent
    for agent in claude codex opencode; do [ ! -s "$RB_APP_SECRETS/$agent" ] || echo "$agent"; done
}

# app_has_guest <agent>: 0 yes, 1 no; without an answer of the app the command ends
app_has_guest() {
    local info
    info="$(app_ask "$1" info)" || die "Die App von $1 hat nicht geantwortet: nichts geändert"
    [[ "$info" == *'"guest":true'* ]]
}

# app_file <package>: the file of an installed app. Android lets every app read it, so nobody has to believe what the app says about itself.
app_file() { pm path "$1" < /dev/null 2>/dev/null | sed -n 's/^package://p' | head -n 1; }

# app_version <app file>: its number (versionCode); nothing when the file cannot be read
app_version() {
    python3 -I - "$1" 2>/dev/null <<'PY'
import struct, sys, zipfile
data = zipfile.ZipFile(sys.argv[1]).read("AndroidManifest.xml")     # compiled: parts with kind, size of the head, size
at, ids = 8, ()
while True:
    kind, head, size = struct.unpack_from("<HHI", data, at)
    if kind == 0x180:       # the numbers of the attribute names
        ids = struct.unpack_from("<%dI" % ((size - head) // 4), data, at + head)
    if kind == 0x102:       # the first element: <manifest>
        break
    at += size
first, step, count = struct.unpack_from("<HHH", data, at + head + 8)
attributes = [struct.unpack_from("<IIIHBBI", data, at + head + first + step * i) for i in range(count)]
version, = [a[6] for a in attributes if a[1] < len(ids) and ids[a[1]] == 0x0101021B]     # android:versionCode
print(version)
PY
}

# app_newer <app file>: its number is higher than the one of our release (RELEASE: agent-apps-5). Android puts no older app over it
RB_APP_NEWER="neuer als die von dieser Rootbridge, sie bleibt"
app_newer() {
    local release
    release="$(cat "$RB_LIB_DIR/agents-apk/RELEASE")"
    [ "$(app_version "$1")" -gt "${release##*-}" ] 2>/dev/null
}

# app_state <agent> <SHA-256 of the current app>: aktuell, neuer, veraltet, ohne App or fremd (signed with another key: Android takes no update for it)
app_state() {
    local file sum cert
    file="$(app_file "$RB_AGENT_PACKAGE.$1")"
    if [ -z "$file" ]; then echo "ohne App"; return; fi
    read -r sum cert <<< "$(python3 -I "$RB_LIB_DIR/rootbridge-apkcert.py" "$file" 2>/dev/null)"
    if [ "$cert" != "$RB_AGENT_CERT" ]; then echo fremd
    elif [ "$sum" = "$2" ]; then echo aktuell
    elif app_newer "$file"; then echo neuer
    else echo veraltet; fi
}

# app_protected <app file>: the files that this app puts over the ones of its guest (agents-apk/make-guest-files.sh). An app that starts no guest has none
app_protected() {
    python3 -I - "$1" 2>/dev/null <<'PY'
import sys, zipfile
index = zipfile.ZipFile(sys.argv[1]).read("lib/arm64-v8a/librbfiles.so").decode()
files = [line.split(" ") for line in index.splitlines()]
print("\n".join(sorted({path for _, path, variant in files if variant != "no-microphone"})))    # that one is not there while the app records
PY
}

# app_is <app file> <package>: its manifest names this package. All apps have one key, and Android would take the one of another agent as an update
app_is() {
    python3 -I - "$1" "$2" 2>/dev/null <<'PY'
import sys, zipfile
manifest = zipfile.ZipFile(sys.argv[1]).read("AndroidManifest.xml")
name = sys.argv[2] + "\0"
sys.exit(not any(name.encode(kind) in manifest for kind in ("utf-8", "utf-16-le")))     # the two ways a compiled manifest keeps its texts
PY
}

# termux_installs: this Termux hands an APK to the installer of Android (termux-open); others need allow-external-apps for it
termux_installs() {
    python3 -I - "$(app_file com.termux)" 2>/dev/null <<'PY'
import sys, zipfile
apk = zipfile.ZipFile(sys.argv[1])
sys.exit(not any(b"Lcom/termux/app/ApkInstaller;" in apk.read(name) for name in apk.namelist() if name.endswith(".dex")))
PY
}

# app_put <agent> <app file> <its SHA-256>: Android asks in its window; waits until just this file is installed. The file goes to where only Termux
# writes, is compared there and handed over from there. Never through the shared storage: another app could swap it there
app_put() {
    local agent="$1" sum="$3" try apk="$HOME/.cache/rootbridge-app/rootbridge-agent-$1.apk"
    termux_installs || die "Dieses Termux kann keine Apps installieren. Nötig ist das Termux aus https://github.com/epaper-dev/termux"
    ( umask 077; mkdir -p "${apk%/*}" && cp "$2" "$apk" ) && [ "$(apk_sum "$apk")" = "$sum" ] || die "$agent: die Datei der App hat sich geändert oder ließ sich nicht kopieren"
    app_is "$apk" "$RB_AGENT_PACKAGE.$agent" || die "$agent: in der Datei steckt eine andere App: nichts installiert"
    app_protected "$apk" > /dev/null || die "$agent: diese Fassung der App kann ohne Root keinen Gast starten: nichts installiert"
    termux-open "$apk" || die "$agent: Termux konnte die Datei nicht an Android geben"
    echo "$agent: Android fragt jetzt, ob die App installiert werden soll. Bitte bestätigen, dann hierher zurück."
    echo "Warte bis zu 5 Minuten (Enter bricht ab) ..."
    for ((try = 0; try < 150; try++)); do
        if [ "$(app_state "$agent" "$sum")" = aktuell ]; then rm -f "$apk"; return 0; fi
        read -r -t 2 _
        case $? in 0) break ;; 1) sleep 2 ;; esac       # 1: no terminal to wait at
    done
    rm -f "$apk"
    echo "$agent: die App ist nicht installiert worden"
    return 1
}

# app_install <agent> <app file> <its SHA-256>: rootbridge agents-install for one app. One that is there stays (app_renew brings a new one).
app_install() {
    case "$(app_state "$1" "$3")" in
        "ohne App") app_put "$@" || { rb_audit AGENTS-INSTALL 1 "$1"; return 1; } ;;
        fremd) die "$1: eine App mit diesem Namen ist da, aber mit einem anderen Schlüssel signiert. Läuft ein Agent darin: rootbridge separation off, dann remove. Danach in den Einstellungen von Android deinstallieren" ;;
        *) echo "$1: bereits installiert"; return 0 ;;
    esac
    rb_audit AGENTS-INSTALL 0 "$1"
    mkdir -p "${RB_AGENT_APPS_NOTE%/*}" && { grep -qxF "$1" "$RB_AGENT_APPS_NOTE" 2>/dev/null || echo "$1" >> "$RB_AGENT_APPS_NOTE"; }
    echo "$1: installiert. Weiter mit: rootbridge separation setup"
}

# app_renew <agent|--check|--update>: rootbridge agents-renew. The update keeps the guest in the app, and brings the hooks of this version
app_renew() {
    local agent sum state rc=0
    while read -r agent; do
        case $1 in --*|"$agent") ;; *) continue ;; esac
        sum="$(current_app_sum "$agent")" || exit 1
        state="$(app_state "$agent" "$sum")"
        if [ "$state" = fremd ]; then
            echo "$agent: veraltet, und mit einem anderen Schlüssel signiert. Sie lässt sich nicht erneuern: rootbridge separation off, dann remove, die App in den Einstellungen von Android deinstallieren und neu einrichten"
        elif [ "$state" = veraltet ] && [ "$1" != --check ]; then
            ( load_agent_app "$agent" ) || { rc=1; continue; }
            # the update ends what runs in the app
            app_idle check "$agent" <&3 && app_put "$agent" "$RB_LIB_DIR/agents-apk/rootbridge-agent-$agent.apk" "$sum" <&3 || { rb_audit AGENTS-RENEW 1 "$agent"; rc=1; continue; }
            rb_audit AGENTS-RENEW 0 "$agent"
            echo "$agent: erneuert"
        elif [ "$state" = neuer ]; then
            echo "$agent: $RB_APP_NEWER"
        else
            echo "$agent: $state"
        fi
    done 3<&0 < "$RB_SEPARATION_FLAG"
    return "$rc"
}

# app_update <guest|apt|all>: rootbridge update. The programs, hooks and settings of Rootbridge come with the apps; the packages belong to the
# guest of each agent, which brings them up to date itself, now (the interval of APT_UPGRADE does not hold back a run that is asked for)
app_update() {
    local agent rc=0
    if [ "$1" != apt ]; then app_renew --update || return 1; fi
    # the next start of Claude Code looks for new plugins at once (rootbridge-update)
    ! separated claude || ( agent_run claude rm -f /var/lib/termux-rootbridge/plugin-update-last-success ) < /dev/null || rc=1
    [ "$1" != guest ] || return "$rc"
    while read -r agent; do
        echo "$agent: Pakete ..."
        ( agent_run "$agent" sh -c 'rm -f /var/lib/termux-rootbridge/apt-last-success; exec /usr/local/bin/rootbridge-apt' ) < /dev/null || rc=1
        rb_audit UPDATE-APT "$rc" "$agent"
    done < "$RB_SEPARATION_FLAG"
    return "$rc"
}

# app_new_agents: pairs the apps of the installed tools and sets NEW to the agents that need a guest
app_new_agents() {
    local agent tool state
    NEW=()
    for agent in claude codex opencode; do
        tool="TOOL_${agent^^}"
        [ "${!tool}" = on ] || continue
        # it gets a guest with your logins: only an app of the release set
        state="$(app_state "$agent" "")"
        [ "$state" != fremd ] || die "Die App von $agent ist nicht mit dem Schlüssel der Rootbridge signiert: sie bekommt nichts"
        # an app that was installed again does not know the pairing of before: it does not answer, so it is asked anew
        echo "$agent: warte auf die App (bis zu 30 Sekunden)"
        if ! app_ask "$agent" info > /dev/null 2>&1; then
            echo "$agent: die App fragt gleich, ob dieses Termux sie benutzen darf. Dort auch die Rechte erlauben, dann hierher zurück."
            app_ask "$agent" pair || {
                # one that was paired before may hold a guest, and separation remove asks it
                [ ! -s "$RB_APP_SECRETS/$agent" ] || die "Die App von $agent war gekoppelt und antwortet nicht (gelöscht?): nichts geändert"
                echo "$agent: übersprungen"
                continue
            }
        fi
        [ "$state" != "ohne App" ] || die "Die Signatur der App von $agent ließ sich nicht prüfen: sie bekommt nichts"
        if app_has_guest "$agent"; then
            separated "$agent" || die "In der App von $agent liegt schon ein Gast, in dem der Agent nicht läuft. Wieder darin laufen, mit dem Neuen aus dem gemeinsamen Gast: rootbridge separation on. Für einen ganz neuen erst rootbridge separation remove"
            echo "$agent: hat seinen Gast schon, er bleibt"
        else
            ! separated "$agent" || die "Der Gast in der App von $agent ist weg (Daten der App gelöscht?): erst rootbridge separation off, dann remove"
            NEW+=("$agent")
        fi
    done
}

# app_restart_daemon: a daemon that runs learns where the exchange folders are now
app_restart_daemon() { ! daemon_pid >/dev/null || { daemon_stop; daemon_start; }; }

# app_copy <agent>: the parts of the shared guest go into the app. What an earlier run left there goes first: no session ever ran in it.
app_copy() {
    local agent="$1" script part uid
    script="$(cat "$RB_LIB_DIR/rootbridge-agent-home.sh" "$RB_LIB_DIR/rootbridge-app-export.sh")" || return 1
    app_ask "$agent" remove || return 1
    uid="$(app_ask "$agent" info | sed -n 's/.*"uid":\([0-9]*\).*/\1/p')"
    for part in home work guest; do
        app_ask "$agent" unpack "$part" -- proot-distro login "$DISTRO" --isolated -- sh -c "$script" sh "$part" "$agent" "${uid:-0}" || return 1
    done
}

# app_kb <path>: its size in KB. What Termux may not read is not counted (places for bindings of proot, app_copy leaves them out)
app_kb() { [ -d "$1" ] || { echo 0; return; }; du -sk "$1" 2>/dev/null | cut -f1; }

# app_free_kb: what is free for Termux and the apps (one storage)
app_free_kb() { df -Pk "$HOME" | { read -r _; read -r _ _ _ free _; echo "$free"; }; }

# app_home_kb <agent> <the shared guest>: the size of what its home gets
app_home_kb() (
    # shellcheck disable=SC2034  # for rootbridge-agent-home.sh
    name="$1" guest="$2" tpl="$2/root"
    # shellcheck source=rootbridge-agent-home.sh
    . "$RB_LIB_DIR/rootbridge-agent-home.sh"
    read_reviewers
    home_paths
    # shellcheck disable=SC2154  # set by home_paths
    cd "$tpl" && du -skc $paths 2>/dev/null | tail -n 1 | cut -f1
)

# app_data_kb <agent> <the shared guest>: the size of what goes along into its home later (separation on)
app_data_kb() (
    # shellcheck disable=SC2034  # for rootbridge-agent-home.sh
    name="$1" tpl="$2/root"
    # shellcheck source=rootbridge-agent-home.sh
    . "$RB_LIB_DIR/rootbridge-agent-home.sh"
    data_paths
    # shellcheck disable=SC2154  # set by data_paths
    cd "$tpl" && du -skc --exclude=.codex/packages $paths 2>/dev/null | tail -n 1 | cut -f1
)

# app_copy_room <the shared guest> <agent...>: says how much their copies need, and ends the command when there is not enough room
app_copy_room() {
    local src="$1" agent system home need=0 most=0 free short
    shift
    system=$(($(app_kb "$src") - $(app_kb "$src/root")))
    for agent in "$@"; do
        home="$(app_home_kb "$agent" "$src")"
        need=$((need + system + home))
        [ "$agent" != claude ] || need=$((need + $(app_kb "$src/root/work")))
        [ "$home" -le "$most" ] || most="$home"
    done
    need=$((need + most))      # a home is put together in /tmp of the shared guest first
    free="$(app_free_kb)"
    echo "Jeder Agent bekommt in seiner App eine eigene Kopie des Gastes ($*): zusammen rund $((need / 1024)) MB, frei sind $((free / 1024)) MB."
    short=$((need + RB_APPS_RESERVE_KB - free))
    [ "$short" -lt 0 ] || die "Zu wenig Platz: es fehlen rund $((short / 1024 + 1)) MB ($((RB_APPS_RESERVE_KB / 1024)) MB müssen frei bleiben)"
}

# app_copy_room_first (separation setup --check): the same before Android asks for the apps, for the agents that do not run in one yet. Not after separation off: their guests
# are in the apps already
app_copy_room_first() {
    local agent tool src
    local -a new=()
    separated || [ ! -e "$RB_SEPARATION_COPY" ] || return 0
    src="$(guest_root)" || return 0
    for agent in claude codex opencode; do
        tool="TOOL_${agent^^}"
        [ "${!tool}" != on ] || separated "$agent" || new+=("$agent")
    done
    [ ${#new[@]} -eq 0 ] || app_copy_room "$src" "${new[@]}"
}

# app_setup <the shared guest> <1: do not ask>
app_setup() {
    local src="$1" yes="$2" agent answer
    local -a NEW
    app_way || { ! separated && [ ! -e "$RB_SEPARATION_COPY" ]; } \
        || die "Es gibt schon eine Kopie des Gastes, die Android-Root gehört: ohne Root lässt sich daran nichts ändern"
    app_new_agents
    if [ ${#NEW[@]} -eq 0 ]; then
        separated || die "Keine App eines Agenten ist da: erst die Apps installieren (agents-apk/README.md)"
        echo "Nichts zu tun."; return 0
    fi
    app_own_policy "$src"
    app_copy_room "$src" "${NEW[@]}"
    case " ${NEW[*]} " in *" claude "*) echo "Claude übernimmt den Arbeitsordner." ;; esac
    echo "Jeder Agent bekommt ein eigenes Home. Der gemeinsame Gast bleibt unberührt."
    if [ "$yes" = 0 ]; then
        read -r -p "Jetzt umziehen? [j/N] " answer || answer=""
        case "$answer" in j|J|y|Y) ;; *) echo "Nichts geändert."; return 0 ;; esac
    fi
    separation_lock
    ! grep -qlx proot "$RB_PROC_DIR"/[0-9]*/comm 2>/dev/null || die "Es laufen Sitzungen im Gast: rootbridge stop, dann alle Fenster schließen"
    RB_SEPARATION_DIR="$RB_APPS_DIR"
    # what the way back needs: .complete is the time since when /root/work counts as changed, the shell file tells which ones are unchanged
    mkdir -p "${RB_SEPARATION_COPY%/*}" && : > "$RB_SEPARATION_COPY" && : > "$RB_SEPARATION_APPS" \
        && ( umask 077; mkdir -p "$RB_SEPARATION_DIR/guest/etc/skel" ) && { [ -e "$RB_SEPARATION_DIR/.complete" ] || : > "$RB_SEPARATION_DIR/.complete"; } \
        || die "Der Ordner $RB_SEPARATION_DIR ließ sich nicht anlegen"
    [ ! -f "$src/etc/skel/.bashrc" ] || cp "$src/etc/skel/.bashrc" "$RB_SEPARATION_DIR/guest/etc/skel/" || die "Die Vorlage der Shell ließ sich nicht kopieren"
    app_restart_daemon      # before the first agent: a copy that fails later leaves the ones before it active
    for agent in "${NEW[@]}"; do
        echo "$agent: der Gast wird in die App kopiert (einige Minuten) ..."
        if ! app_copy "$agent"; then
            app_ask "$agent" remove
            rb_audit SEPARATION-SETUP 1 "$agent"
            die "Der Gast ließ sich nicht in die App von $agent kopieren. Nach dem Beheben noch einmal: rootbridge separation setup"
        fi
        if [ "$agent" = claude ]; then
            # from now on: the copy in the app is newer than the start of this run. The reviewers are the ones of this copy, whatever a later
            # run of the installer makes of the shared guest
            touch "$RB_SEPARATION_DIR/.complete" && app_reviewers "$src" > "$RB_SEPARATION_DIR/reviewers" || die "In $RB_SEPARATION_DIR ließ sich nicht schreiben"
        fi
        echo "$agent" >> "$RB_SEPARATION_FLAG" || die "Die Liste der Agenten ($RB_SEPARATION_FLAG) ließ sich nicht schreiben"
        rb_audit SEPARATION-SETUP 0 "$agent"
    done
    separation_choice on
    echo "Fertig: ${NEW[*]} laufen jetzt in ihren Apps."
    [ "$TOOL_CODEX" != on ] || echo "Als Nächstes: rootbridge codex-login (jedes Home bekommt sein eigenes Codex-Login)."
}

# app_fetch <home|workdirs> <agent...>: copies of /root or /root/work of the agents in RB_SEPARATION_DIR, where rootbridge-separation-end.sh
# looks for them. app_forget deletes them again.
app_fetch() {
    local kind="$1" agent to path=/root
    local -a without=("${RB_APPS_NOT_IN_HOME[@]}")
    [ "$kind" = home ] || { path=/root/work; without=(); }
    shift
    for agent; do
        to="${RB_SEPARATION_DIR:?}/$kind/$agent"
        echo "Hole $path von $agent aus der App ..."
        ( umask 077; rm -rf "${to:?}" "${to:?}.part" && mkdir -p "$to.part" ) || return 1
        app_ask "$agent" run PATH=/usr/bin:/bin -- tar --hard-dereference "${without[@]}" -C "$path" -cf - . < /dev/null | tar -xf - -C "$to.part"
        [ "${PIPESTATUS[*]}" = "0 0" ] && mv "$to.part" "$to" || return 1
    done
}
app_forget() { ! app_way || rm -rf "${RB_SEPARATION_DIR:?}/home" "${RB_SEPARATION_DIR:?}/workdirs" "${RB_SEPARATION_DIR:?}/.claude-newest"; }

# app_size <home|workdirs> <agent>: the size in KB of what app_fetch brings
app_size() {
    local size
    local -a args=(/root/work)
    [ "$1" != home ] || args=(/root "${RB_APPS_NOT_IN_HOME[@]}")
    # shellcheck disable=SC2016  # for the shell in the guest
    size="$(app_ask "$2" run PATH=/usr/bin:/bin -- sh -c 'cd "$1" && shift && du -sk "$@" . | cut -f1' sh "${args[@]}" < /dev/null)" \
        && [[ "$size" =~ ^[0-9]+$ ]] && echo "$size"
}

# app_room <home|workdirs> <agent...>: ends the command when there is no room for what app_fetch brings and for the copy of it in the shared guest
# (the work of Claude at home is not copied again, it is moved there)
app_room() {
    local kind="$1" agent size need=0 free
    shift
    echo "Messe, wie viel Platz das braucht ..."
    for agent; do
        size="$(app_size "$kind" "$agent")" || die "Die Größe der Daten von $agent ließ sich nicht lesen: nichts geändert"
        need=$((need + 2 * size))
        [ "$kind $agent" = "home claude" ] || continue
        size="$(app_size workdirs claude)" || die "Die Größe der Arbeit von claude ließ sich nicht lesen: nichts geändert"
        need=$((need + size))
    done
    free="$(app_free_kb)"
    [ "$free" -gt $((need + RB_APPS_BACK_RESERVE_KB)) ] \
        || die "Zu wenig Platz für das Zurückholen: rund $((need / 1024)) MB und $((RB_APPS_BACK_RESERVE_KB / 1024)) MB Reserve, frei sind $((free / 1024)) MB. Nichts geändert"
}

# app_fetch_back: what separation off brings back: the homes, and the work of Claude with the time of its newest change (the copy here has
# the time of the copying)
app_fetch_back() {
    # shellcheck disable=SC2046  # names of agents
    app_room home $(rb_separated_agents)
    # shellcheck disable=SC2046
    app_fetch home $(rb_separated_agents) || return 1
    separated claude || return 0
    app_fetch workdirs claude || return 1
    app_claude_newest
}

# app_claude_newest: the time of the newest change in the work folder of Claude, for rootbridge-separation-end.sh
app_claude_newest() {
    # shellcheck disable=SC2016  # for the shell in the guest
    app_ask claude run PATH=/usr/bin:/bin -- sh -c 'find "$1" -print0 | xargs -0 -n 500 stat -c "%Y %Z" | tr " " "\n" | sort -n | tail -n 1' sh /root/work \
        < /dev/null > "$RB_SEPARATION_DIR/.claude-newest" && grep -qx '[0-9][0-9]*' "$RB_SEPARATION_DIR/.claude-newest"
}

# app_remove <1: also with work in it>: the guests in the apps and what Termux keeps for them go; the pairing stays
app_remove() {
    local agent work name
    for agent in $(app_paired); do
        app_has_guest "$agent" && [ "$1" = 0 ] || continue
        work="$(app_ask "$agent" run PATH=/usr/bin:/bin -- ls -A /root/work < /dev/null)" || die "Der Arbeitsordner von $agent ließ sich nicht lesen: nichts gelöscht"
        [ -z "$work" ] || die "Im Arbeitsordner von $agent liegt etwas: rootbridge separation work holt es in den gemeinsamen Gast, oder mit --discard-work wird es mit gelöscht"
        # what separation on replaced may be there only once
        # shellcheck disable=SC2016  # for the shell in the guest
        work="$(app_ask "$agent" run PATH=/usr/bin:/bin -- sh -c 'ls -d "$1"/.rootbridge-vor-hinweg/*/work 2>/dev/null || true' sh /root < /dev/null)" \
            || die "Die Sicherungen von $agent ließen sich nicht lesen: nichts gelöscht"
        [ -z "$work" ] || die "In der App von $agent liegt Arbeit, die separation on ersetzt hat: nach rootbridge separation on steht sie im Gast unter /root/.rootbridge-vor-hinweg, oder mit --discard-work wird sie mit gelöscht"
    done
    for agent in $(app_paired); do
        app_ask "$agent" remove || die "Der Gast in der App von $agent ließ sich nicht löschen"
        echo "$agent: gelöscht"
    done
    for name in bridge stage guest home workdirs; do rm -rf "${RB_SEPARATION_DIR:?}/$name"; done
    rm -f "$RB_SEPARATION_DIR/.complete" "$RB_SEPARATION_DIR/reviewers" "$RB_SEPARATION_DIR"/guest-*.conf "$RB_SEPARATION_DIR"/.back-* "$RB_SEPARATION_DIR"/.ahead-* "$RB_SEPARATION_APPS"
    app_restart_daemon
    rmdir "$RB_SEPARATION_DIR" || die "In $RB_SEPARATION_DIR liegt noch etwas, das nicht von rootbridge ist"
}
