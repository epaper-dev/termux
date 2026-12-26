# shellcheck shell=bash
# rootbridge-apps.sh - the separation without root: each agent has its guest in its own app (agents-apk/README.md), which starts the sessions.
# Read by rootbridge separation; app_ask, app_way and app_idle are in rootbridge itself. RB_SEPARATION_DIR is a folder of Termux here, with
# the exchange folders and, for the time of the way back, a copy of the homes and the work.
RB_APPS_RESERVE_KB=3000000      # that much stays free, as with root
RB_APPS_BACK_RESERVE_KB=500000  # and that much on the way back, which must not fail for a copy that is gone right after
# what of /root in the app does not come to Termux, for tar and du: folders of their own, and the caches and programs that
# rootbridge-separation-end.sh (merge) would leave out anyway
RB_APPS_NOT_IN_HOME=(--exclude='./work/*' --exclude='./share/*' --exclude=./.cache --exclude=./.npm --exclude=./.codex/packages
    --exclude=./.local/share/claude --exclude=./.local/bin --exclude=./.opencode/bin)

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

# app_new_agents: pairs the apps of the installed tools and sets NEW to the agents that need a guest
app_new_agents() {
    local agent tool
    NEW=()
    for agent in claude codex opencode; do
        tool="TOOL_${agent^^}"
        [ "${!tool}" = on ] || continue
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
        if app_has_guest "$agent"; then
            separated "$agent" || die "In der App von $agent liegt schon ein Gast, in dem der Agent nicht läuft: er ist veraltet. Zurück in ihn: rootbridge separation on. Für einen neuen erst rootbridge separation remove"
            echo "$agent: hat seinen Gast schon, er bleibt"
        else
            ! separated "$agent" || die "Der Gast in der App von $agent ist weg (Daten der App gelöscht?): erst rootbridge separation off, dann remove"
            NEW+=("$agent")
        fi
    done
}

# app_restart_daemon: a daemon that runs learns where the exchange folders are now
app_restart_daemon() { ! daemon_pid >/dev/null || { daemon_stop; daemon_start; }; }

# app_reviewers <the old guest>: REVIEWERS of its config, codex when it says nothing (as rootbridge-agent-home.sh reads it)
app_reviewers() {
    local conf="$1/etc/termux-rootbridge.conf"
    if grep -qs '^REVIEWERS=' "$conf"; then sed -n 's/^REVIEWERS=//p' "$conf" | tail -n 1; else echo codex; fi
}

# app_copy <agent>: the parts of the old guest go into the app. What an earlier run left there goes first: no session ever ran in it.
app_copy() {
    local agent="$1" script part
    script="$(cat "$RB_LIB_DIR/rootbridge-agent-home.sh" "$RB_LIB_DIR/rootbridge-app-export.sh")" || return 1
    app_ask "$agent" remove || return 1
    for part in home work guest; do
        app_ask "$agent" unpack "$part" -- proot-distro login "$DISTRO" --isolated -- sh -c "$script" sh "$part" "$agent" || return 1
    done
}

# app_kb <path>: its size in KB. What Termux may not read is not counted (places for bindings of proot, app_copy leaves them out)
app_kb() { [ -d "$1" ] || { echo 0; return; }; du -sk "$1" 2>/dev/null | cut -f1; }

# app_free_kb: what is free for Termux and the apps (one storage)
app_free_kb() { df -Pk "$HOME" | { read -r _; read -r _ _ _ free _; echo "$free"; }; }

# app_home_kb <agent> <the old guest>: the size of what its home gets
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

# app_setup <the old guest> <1: do not ask>
app_setup() {
    local src="$1" yes="$2" agent system home need=0 most=0 free answer
    local -a NEW
    app_way || { ! separated && [ ! -e "$RB_SEPARATION_COPY" ]; } \
        || die "Es gibt schon eine Kopie des Gastes, die Android-Root gehört: ohne Root lässt sich daran nichts ändern"
    app_new_agents
    if [ ${#NEW[@]} -eq 0 ]; then
        separated || die "Keine App eines Agenten ist da: erst die Apps installieren (agents-apk/README.md)"
        echo "Nichts zu tun."; return 0
    fi
    system=$(($(app_kb "$src") - $(app_kb "$src/root")))
    for agent in "${NEW[@]}"; do
        home="$(app_home_kb "$agent" "$src")"
        need=$((need + system + home))
        [ "$agent" != claude ] || need=$((need + $(app_kb "$src/root/work")))
        [ "$home" -le "$most" ] || most="$home"
    done
    need=$((need + most))      # a home is put together in /tmp of the old guest first
    free="$(app_free_kb)"
    echo "Jeder Agent bekommt in seiner App eine eigene Kopie des Gastes (${NEW[*]}): zusammen rund $((need / 1024)) MB, frei sind $((free / 1024)) MB."
    echo "Claude übernimmt den Arbeitsordner, jeder Agent bekommt ein eigenes Home. Der alte Gast bleibt unberührt."
    [ "$free" -gt $((need + RB_APPS_RESERVE_KB)) ] || die "Zu wenig Platz (es müssen $((RB_APPS_RESERVE_KB / 1024)) MB frei bleiben)"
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
            # run of the installer makes of the old guest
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

# app_room <home|workdirs> <agent...>: ends the command when there is no room for what app_fetch brings and for the copy of it in the old guest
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
        [ -z "$work" ] || die "Im Arbeitsordner von $agent liegt etwas: rootbridge separation work holt es in den alten Gast, oder mit --discard-work wird es mit gelöscht"
    done
    for agent in $(app_paired); do
        app_ask "$agent" remove || die "Der Gast in der App von $agent ließ sich nicht löschen"
        echo "$agent: gelöscht"
    done
    for name in bridge stage guest home workdirs; do rm -rf "${RB_SEPARATION_DIR:?}/$name"; done
    rm -f "$RB_SEPARATION_DIR/.complete" "$RB_SEPARATION_DIR/reviewers" "$RB_SEPARATION_DIR"/.back-* "$RB_SEPARATION_APPS"
    app_restart_daemon
    rmdir "$RB_SEPARATION_DIR" || die "In $RB_SEPARATION_DIR liegt noch etwas, das nicht von rootbridge ist"
}
