# shellcheck shell=bash
# shellcheck disable=SC2034  # the settings below are read by the scripts that source this file
# rootbridge-lib.sh - shared helpers of termux-rootbridge (sourced, not run).
# Used by rootbridge-daemon and the rootbridge CLI inside Termux.

# --- defaults ---------------------------------------------------------------
RB_LIB_DIR="${BASH_SOURCE[0]%/*}"   # this file and the scripts that lie next to it
BRIDGE_DIR="${BRIDGE_DIR:-$HOME/.rootbridge}"
RB_CONFIG="${ROOTBRIDGE_CONFIG:-$HOME/.config/termux-rootbridge/config}"

DISTRO="ubuntu"
WORKDIR="/root/work"
SESSION="ubuntu"
STALE_TIMEOUT=70        # requests older than this were abandoned by androidsu
ASK_TIMEOUT=120         # seconds the Android dialog waits for your answer (no answer = refused)
ASK_SOUND="on"          # on | off: the notification sound of the phone when that dialog appears
POLL_INTERVAL=0.5
SU_ARGS="-c"            # "-mm -c" = global mount namespace (Magisk)
PHONE_ROOT="auto"       # auto | on | off: does the phone have root? auto looks for su (rb_have_root); install.sh --root / --no-root
AUTH_OPEN="auto"        # auto | copy | off   (used by the Claude hook)
CLAUDE_ARGS=""
TOOL_CLAUDE="on"        # on | off: Claude Code is part of this installation (install.sh --no-claude sets off)
TOOL_CODEX="on"         # on | off: Codex is part of this installation (install.sh --no-codex sets off)
TOOL_OPENCODE="off"     # on | off: OpenCode is part of this installation (install.sh --opencode sets on)
VOICE="on"              # on | off: voice dictation for Claude Code (sox, PulseAudio, microphone); install.sh --no-voice sets off
SPEAK=""                # on | off: reading Claude's answers aloud (PulseAudio plays it); install.sh --no-speak sets off;
                        # empty (a config from before it): follows VOICE, as it was part of it
SIDEKEY="off"           # on | off: side key of the Hisense A9 as push to talk (sidekey-ptt); install.sh --sidekey sets on
HEADSET=""              # on | off: long press on the key of a wired headset toggles push to talk (headset-ptt); install.sh --headset sets on;
                        # empty (not decided, a config from before it): follows SIDEKEY, as the reader always read both keys
HOMEKEY="off"           # on | off: long press on Home toggles push to talk (Termux as the assistant, set by install.sh --home-key)
AUTOSTART_DELAY=3
PTT_TARGET=""           # tmux target that `ptt` presses its key in (empty = "<SESSION>:claude")
PTT_KEY="M-k"           # tmux key name; Claude Code: "voice:pushToTalk" bound to meta+k in ~/.claude/keybindings.json
PTT_MODE="auto"         # auto | hold | tap: the mode of Claude Code's /voice (auto reads it from the settings of the guest); hold: `ptt start` repeats the key until `ptt stop`, tap: it presses the key once
PTT_INTERVAL=50         # milliseconds between the repeats of hold mode
PTT_WARMUP=1200         # milliseconds between the first key and the repeats of hold mode (Claude Code starts its recorder with the first key; under 2000)
PTT_MAX=120             # seconds after which hold mode / tap mode stop waiting for `ptt stop`
FOCUS_HOLD=2           # seconds the music stays down after the last text or recording (two rounds of the daemon each; 0 = up at once)
PTT_BEEP="on"           # on | off: a high beep when the recorder of Claude Code runs after `ptt start` (speak now), a low one when it ends
THEME_FOLLOW="on"       # on | off: "Auto epaper" follows light/dark (rootbridge theme)
THEME_RESTART="off"     # on | off: fallback, restart Claude Code (--continue) after a change
GUEST_ISOLATE="on"      # on | off: guest sessions see nothing of Termux but the bridge directory (proot-distro --isolated)

# Test hooks / binaries. Taken from the environment only, never from the
# config file, because the config file lies in a directory the guest can write.
RB_SU="${RB_SU:-su}"
# where the su script of Termux looks for the real one (termux-tools), so this list has to be the same
RB_SU_PATHS="${RB_SU_PATHS:-/debug_ramdisk/su /sbin/su /system/sbin/su /system/bin/su /system/xbin/su /su/bin/su /magisk/.core/bin/su}"
RB_TMUX="${RB_TMUX:-tmux}"
RB_OPEN_CMD="${RB_OPEN_CMD:-termux-open-url}"
RB_CLIP_CMD="${RB_CLIP_CMD:-termux-clipboard-set}"
RB_ASK_CMD="${RB_ASK_CMD:-${PREFIX:-/data/data/com.termux/files/usr}/libexec/termux-api}"   # the client behind termux-dialog
RB_ASK_MIN_MS="${RB_ASK_MIN_MS:-1000}"   # a Yes sooner than this after the dialog appeared does not count
RB_PROC_DIR="${RB_PROC_DIR:-/proc}"
RB_STORAGE_DIR="${RB_STORAGE_DIR:-/storage/self/primary}"
# of the files that root commands change (RB_BACKUP_DIR is install.sh's folder for the settings): only root gets in
RB_ROOTBACKUP_DIR="${RB_ROOTBACKUP_DIR:-/data/adb/rootbridge/backups}"
RB_AGENT_PACKAGE="${RB_AGENT_PACKAGE:-dev.epaper.rootbridge.agent}"   # the apps of rootbridge/agents-apk: <this>.claude, .codex, .opencode
RB_AGENT_CERT="${RB_AGENT_CERT:-4c689d55c5fc72eff11b211c28f650c0d2e332c39a0360935fb350565f924b62}"   # SHA-256 of their signing certificate, the one of the release set
RB_AGENT_STAGE="${RB_AGENT_STAGE:-/data/adb/rootbridge}"              # where root copies an APK to check it (only root reaches it)
RB_APP_SECRETS="${RB_APP_SECRETS:-${RB_CONFIG%/*}/app-secrets}"   # for each paired app of an agent a file with the secret that Termux shows it
RB_SEPARATION_APPS="${RB_SEPARATION_APPS:-${RB_CONFIG%/*}/separation-apps}"   # while it is there the separation is the one without root: each agent runs in its app
RB_APPS_DIR="${RB_APPS_DIR:-${HOME:-/data/data/com.termux/files/home}/.rootbridge-agents}"   # RB_SEPARATION_DIR of that separation: the exchange folders
if [ -e "$RB_SEPARATION_APPS" ]; then RB_SEPARATION_DIR="${RB_SEPARATION_DIR:-$RB_APPS_DIR}"; fi
RB_SEPARATION_DIR="${RB_SEPARATION_DIR:-/data/local/rootbridge}"      # the guest of the separation, the homes of the agents (rootbridge separation)
RB_SEPARATION_LOCK="${RB_SEPARATION_LOCK:-${HOME:-/data/data/com.termux/files/home}/.cache/rootbridge-separation-running}"   # holds the pid of rootbridge separation setup while it copies
RB_AGENT_GROUP="${RB_AGENT_GROUP:-5700}"                              # group number of the shared work folder (OEM range of Android)
RB_GUEST_COOKIE=/data/data/com.termux/files/home/.config/pulse/cookie   # where the guest looks for the PulseAudio cookie (the Termux path; for Claude with the microphone, bound in from $RB_SEPARATION_DIR/audio/cookie-claude)
RB_GUEST_VOICE=/usr/local/share/rootbridge-voice/voice.wav   # where the guest of an agent finds the recorded voice (Articulino), bound in from $RB_SEPARATION_DIR/audio/voice-<agent>.wav
RB_GUEST_OWN_VOICE=/root/.local/share/rootbridge/voice.wav   # where an agent keeps its own new recording: that one belongs to root
RB_STAGE_DIR="${RB_STAGE_DIR:-$RB_SEPARATION_DIR/stage}"      # where the daemon works on requests of the agents (made by rootbridge-agent-start.sh)
RB_PROTECT_LIST="${RB_PROTECT_LIST:-${RB_CONFIG%/*}/protect.list}"   # the files the user added to the protected ones (rootbridge protect add), paths in the guest
RB_SEPARATION_FLAG="${RB_SEPARATION_FLAG:-${RB_CONFIG%/*}/separation}"   # the agents of rootbridge separation setup, one name per line: while it is there they start under the user number of their app

RB_SEPARATION_COPY="${RB_SEPARATION_COPY:-${RB_CONFIG%/*}/separation-copy}"   # there from the start of a separation setup until rootbridge separation remove: Termux cannot see inside the folder of root, this says that a copy may be there
RB_AGENT_APPS_NOTE="${RB_AGENT_APPS_NOTE:-${RB_CONFIG%/*}/agent-apps}"   # the names of the agent apps that rootbridge agents-install put on the phone (one per line)

# --- config (parsed as data, never sourced) ---------------------------------
rb_load_config() {
    local line key val
    [ -r "$RB_CONFIG" ] || return 0
    while IFS= read -r line || [ -n "$line" ]; do
        case "$line" in ''|'#'*) continue ;; esac
        key="${line%%=*}"
        val="${line#*=}"
        val="${val%\"}"; val="${val#\"}"; val="${val%\'}"; val="${val#\'}"
        case "$key" in
            DISTRO|SESSION)
                [[ "$val" =~ ^[A-Za-z0-9._-]+$ ]] && printf -v "$key" '%s' "$val" ;;
            WORKDIR)
                [[ "$val" =~ ^/[A-Za-z0-9._/-]*$ ]] && WORKDIR="$val" ;;
            STALE_TIMEOUT|ASK_TIMEOUT|AUTOSTART_DELAY)
                [[ "$val" =~ ^[0-9]{1,6}$ ]] && printf -v "$key" '%s' "$val" ;;
            POLL_INTERVAL)
                [[ "$val" =~ ^[0-9]{1,2}(\.[0-9]{1,3})?$ ]] && POLL_INTERVAL="$val" ;;
            SU_ARGS)
                case "$val" in "-c"|"-mm -c") SU_ARGS="$val" ;; esac ;;
            PHONE_ROOT)
                case "$val" in auto|on|off) PHONE_ROOT="$val" ;; esac ;;
            AUTH_OPEN)
                case "$val" in auto|copy|off) AUTH_OPEN="$val" ;; esac ;;
            PTT_TARGET)
                [[ "$val" =~ ^[A-Za-z0-9._:@%=-]{1,64}$ ]] && PTT_TARGET="$val" ;;
            PTT_KEY)
                [[ "$val" =~ ^[A-Za-z0-9-]{1,16}$ ]] && PTT_KEY="$val" ;;
            PTT_MODE)
                case "$val" in auto|hold|tap) PTT_MODE="$val" ;; esac ;;
            PTT_INTERVAL)
                [[ "$val" =~ ^[0-9]{2,4}$ ]] && [ "$val" -ge 20 ] && PTT_INTERVAL="$val" ;;
            PTT_WARMUP)
                [[ "$val" =~ ^[0-9]{1,4}$ ]] && [ "$val" -le 1500 ] && PTT_WARMUP="$val" ;;
            PTT_MAX)
                [[ "$val" =~ ^[0-9]{1,4}$ ]] && [ "$val" -ge 1 ] && PTT_MAX="$val" ;;
            FOCUS_HOLD)
                [[ "$val" =~ ^[0-9]{1,2}$ ]] && [ "$((10#$val))" -le 60 ] && FOCUS_HOLD="$((10#$val))" ;;
            THEME_FOLLOW|THEME_RESTART|GUEST_ISOLATE|TOOL_CLAUDE|TOOL_CODEX|TOOL_OPENCODE|VOICE|SPEAK|SIDEKEY|HEADSET|HOMEKEY|PTT_BEEP|ASK_SOUND)
                case "$val" in on|off) printf -v "$key" '%s' "$val" ;; esac ;;
            CLAUDE_ARGS)
                [[ "$val" =~ ^[A-Za-z0-9._\ =:/,-]*$ ]] && CLAUDE_ARGS="$val" ;;
        esac
    done < "$RB_CONFIG"
}

# --- small helpers ----------------------------------------------------------
# rb_have_root: does this phone have root? Never starts su (the root manager would ask). Termux always brings a su of its own, a
# script that only looks for the real one: finding that script says nothing, the real one has to be there. A root manager that
# hides su from apps without the grant (KernelSU) needs PHONE_ROOT=on.
rb_have_root() {
    local su path
    case "$PHONE_ROOT" in on) return 0 ;; off) return 1 ;; esac
    su="$(command -v "$RB_SU" 2>/dev/null)" || return 1
    [ "$su" = "${PREFIX:-/data/data/com.termux/files/usr}/bin/su" ] || return 0
    for path in $RB_SU_PATHS; do [ -x "$path" ] && return 0; done
    return 1
}

rb_valid_id() { [[ "$1" =~ ^[A-Za-z0-9_]+$ ]]; }

# Appends one tab separated line: time, decision, exit code, command.
rb_audit() {
    local decision="$1" code="$2" detail="$3"
    mkdir -p "$BRIDGE_DIR"
    printf '%s\t%s\t%s\t%s\n' "$(date -Is)" "$decision" "$code" "$detail" \
        >> "$BRIDGE_DIR/audit.log"
}

# Atomic file write: rb_write_atomic <file> <line1> <rest...>
rb_write_atomic() {
    local file="$1" first="$2" rest="${3-}" tmp
    tmp="$file.tmp.$$"
    printf '%s\n%s\n' "$first" "$rest" > "$tmp" && mv -f "$tmp" "$file"
}

# --- guest sessions ----------------------------------------------------------
# rb_login_opts: the options of every `proot-distro login` that opens a guest session (agents and shells), as one
# string. proot-distro hands the guest the Termux home and usr by default, and with them the daemon, the su wrapper and
# the files Termux runs at its next start. --isolated takes all of that away; only the bridge directory (the requests
# and refusals), the shared storage (/sdcard: your files, nothing of Termux) and, for voice, the PulseAudio cookie are
# bound in. The installer logins do not use this.
# rb_audio: PulseAudio is needed, for the microphone (VOICE) or for reading aloud (SPEAK, empty: as VOICE)
rb_audio() { [ "$VOICE" = on ] || [ "${SPEAK:-$VOICE}" = on ]; }

# rb_playback_verified: the PulseAudio server that runs is the one voice_start started for reading aloud only (voice_pids,
# from the rootbridge command, against the note voice_start wrote)
rb_playback_verified() {
    local note="$HOME/.cache/rootbridge-pulse-playback-only" running
    [ -s "$note" ] && declare -F voice_pids >/dev/null || return 1
    running="$(voice_pids)" && [ -n "$running" ] && [ "$running" = "$(cat "$note" 2>/dev/null)" ]
}

rb_login_opts() {
    local opts cookie="$HOME/.config/pulse/cookie"
    [ "$GUEST_ISOLATE" = on ] || return 0
    mkdir -p "$BRIDGE_DIR"
    opts="--isolated --bind $BRIDGE_DIR:$BRIDGE_DIR"
    if [ -d "$RB_STORAGE_DIR" ]; then opts="$opts --bind $RB_STORAGE_DIR:/sdcard --bind $RB_STORAGE_DIR:/storage/emulated/0"; fi
    # the cookie lets the guest into PulseAudio; for reading aloud only just while the server voice_start started with
    # module loading shut runs (its pid in the note in ~/.cache is the one running), so the guest cannot load a microphone.
    # Known and accepted (2026-11-23): with the cookie the guest can listen to the monitor of the output, i.e. to what
    # Termux programs play through this PulseAudio (in practice our own reading aloud; Android apps do not play through it).
    if rb_audio && [ -r "$cookie" ] && { [ "$VOICE" = on ] || rb_playback_verified; }; then
        opts="$opts --bind $cookie:$cookie"
    fi
    printf '%s' "$opts"
}

# --- who asks, and your answer -------------------------------------------------
# rb_requester <request id>: sets RB_AGENT ("Claude Code", "Codex", "OpenCode" or "") and RB_AGENT_PID (not for OpenCode:
# it has no hook that reads the notes, they would pile up). The id starts with the pid of
# the androidsu that wrote the request (no pid namespace under proot); its ancestors show the agent, by process name
# (comm: from outside proot /proc/<pid>/exe is not the program). Only a hint for the dialog and for the event file,
# never a reason to allow anything.
rb_requester() {
    local pid="${1%%_*}" i
    RB_AGENT=""; RB_AGENT_PID=""
    for i in 1 2 3 4 5 6 7 8 9 10 11 12 13 14 15 16; do
        [[ "$pid" =~ ^[0-9]+$ ]] && [ "$pid" -gt 1 ] || return 0
        case "$(cat "$RB_PROC_DIR/$pid/comm" 2>/dev/null)" in
            claude) RB_AGENT="Claude Code" ;;
            codex) RB_AGENT="Codex" ;;
            opencode) RB_AGENT="OpenCode"; return 0 ;;
        esac
        if [ -n "$RB_AGENT" ]; then RB_AGENT_PID="$pid"; return 0; fi
        pid="$(sed -n 's/^PPid:[[:space:]]*//p' "$RB_PROC_DIR/$pid/status" 2>/dev/null)"
    done
}

# rb_ask_texts: the words of the dialog in the language of the phone (RB_LANG overrides: de, es, en; anything else is English)
rb_ask_texts() {
    local lang="${RB_LANG:-}"
    [ -n "$lang" ] || lang="$(getprop persist.sys.locale 2>/dev/null)"
    [ -n "$lang" ] || lang="$(getprop ro.product.locale 2>/dev/null)"
    [ -n "$lang" ] || lang="$(getprop persist.sys.language 2>/dev/null)"
    lang="${lang%%[-_]*}"
    case "${lang,,}" in
        de) RB_T_YES="Ja";  RB_T_NO="Nein"; RB_T_LEFT="noch %d s"
            RB_T_SAVES="Sicherung vorher:"
            RB_T_PARTLY="ACHTUNG, nicht jede Änderung ist erkennbar. Sicherung nur von:"
            RB_T_LINKED="Dateien hinter einem neuen Link nur bis 50 MB"
            RB_T_UNSEEN="ACHTUNG, nicht erkennbar, was sich ändert: keine Sicherung." ;;
        es) RB_T_YES="Sí";  RB_T_NO="No";   RB_T_LEFT="quedan %d s"
            RB_T_SAVES="Copia antes de:"
            RB_T_PARTLY="ATENCIÓN, no se ven todos los cambios. Copia solo de:"
            RB_T_LINKED="archivos detrás de un enlace nuevo, solo hasta 50 MB"
            RB_T_UNSEEN="ATENCIÓN, no se ve qué cambia: sin copia." ;;
        *)  RB_T_YES="Yes"; RB_T_NO="No";   RB_T_LEFT="%d s left"
            RB_T_SAVES="Backup first:"
            RB_T_PARTLY="WARNING, not every change can be seen. Backup only of:"
            RB_T_LINKED="files behind a new link only up to 50 MB"
            RB_T_UNSEEN="WARNING, cannot see what changes: no backup." ;;
    esac
}

# rb_backup_note <plan>: what the dialog says about the backup, from the output of rootbridge-rootbackup.py (nothing when
# nothing is to be saved and nothing is unclear). It names at most 5 paths, not those of the "c", "C", "v", "V", "w" and "W" lines, and
# stays short, so the command below it stays in sight.
rb_backup_note() {
    local paths
    paths="$(awk '{ while (/^([-+][dDe] |\?\t)/) sub(/^[^\t]*\t/, "") }     # the conditions
                  NR > 1 && $1 !~ /^[cCvVwW]$/ { sub(/^. /, ""); gsub(/\[\[\]/, "["); gsub(/\[\*\]/, "*"); gsub(/\[\?\]/, "?"); if (!seen[$0]++ && ++n <= 5) list = list (n > 1 ? ", " : "") $0 }
                  END { if (length(list) > 200) list = substr(list, 1, 200) "…"
                        if (n > 5) list = list ", +" n - 5
                        print list }' <<< "$1")"
    # such a file does not stop the command when it is too large (the "?" lines)
    if [ -n "$paths" ] && [[ "$1" == *$'\n?\t'* ]]; then paths="$paths ($RB_T_LINKED)"; fi
    if [ "${1%%$'\n'*}" = unclear ]; then
        if [ -n "$paths" ]; then printf '%s %s' "$RB_T_PARTLY" "$paths"; else printf '%s' "$RB_T_UNSEEN"; fi
    elif [ -n "$paths" ]; then
        printf '%s %s' "$RB_T_SAVES" "$paths"
    fi
}

# rb_root_backup <mode> <line>...: rootbridge-rootbackup.sh as Android root, the lines are its input
rb_root_backup() {
    local -a su_args
    local script limit=120
    [ "$1" != restore ] || limit=0      # started at the terminal; a large state to save first must not be cut off
    read -r -a su_args <<< "$SU_ARGS"
    # a missing script must not run as an empty one that succeeds
    script="$(cat "$RB_LIB_DIR/rootbridge-rootbackup.sh" 2>&1)" || { echo "$script"; return 1; }
    printf '%s\n' "$1" "$RB_ROOTBACKUP_DIR" "${@:2}" | timeout "$limit" "$RB_SU" "${su_args[@]}" "$script" 2>&1
}

# rb_ask <who> <command> [<plan>]: you decide in an Android dialog; the answer is the output of the dialog itself, not a
# file the guest could write. <plan> (see rb_backup_note) is said above the command. Returns 0 = yes, 1 = no,
# 2 = no answer in time, 3 = dialog failed (termux-api missing, ...).
# The dialog is asked through the termux-api client with a few extras that our Termux:API build understands: the buttons in
# the language of the phone, a title that counts down to ASK_TIMEOUT (the dialog closes itself then), a dialog that only
# a tap on Yes or No answers, and the notification sound of the phone (ASK_SOUND; only the first time a request is shown).
# The stock Termux:API ignores the extras: English buttons, no countdown, no sound, and a dismissed dialog
# (a tap outside, the keyboard, another app) shows again until ASK_TIMEOUT; a Yes within RB_ASK_MIN_MS of the dialog
# appearing is a slip while typing and is asked again.
# One dialog at a time: flock on a file in the private tmp directory of Termux (not in the bridge directory). The lock
# goes away with the process, also when it is killed; a mkdir lock is not atomic everywhere (not under proot). A lock that
# cannot be opened or taken (no flock, no writable tmp directory) means no dialog: result 3, the request is refused.
rb_ask() {
    local who="$1" cmd="$2" plan="${3-}" note out rc start deadline left ms sound=false result=3
    { exec 9>"${TMPDIR:-/tmp}/rootbridge-ask.flock"; } 2>/dev/null || return 3     # no lock, no dialog
    if ! flock 9 2>/dev/null; then exec 9>&-; return 3; fi
    rb_ask_texts
    # before the command: nothing in the command can stand in its place
    note="$(rb_backup_note "$plan" | tr -d '\000-\010\013-\037')"
    [ -z "$note" ] || cmd="$note"$'\n\n'"$cmd"
    deadline=$(( $(date +%s) + ASK_TIMEOUT ))
    [ "$ASK_SOUND" != on ] || sound=true
    while :; do
        left=$(( deadline - $(date +%s) ))
        if [ "$left" -le 0 ]; then result=2; break; fi
        start="$(date +%s%N)"
        out="$(timeout "$left" "$RB_ASK_CMD" Dialog --es input_method confirm \
                  --es input_title "Android-Root: ${who:-Shell}" --es input_hint "$cmd" \
                  --es input_yes "$RB_T_YES" --es input_no "$RB_T_NO" \
                  --ei input_timeout "$left" --es input_timeout_text "$RB_T_LEFT" --ez input_modal true \
                  --ez input_sound "$sound" 2>/dev/null < /dev/null 9>&-)"
        rc=$?
        sound=false
        ms=$(( ($(date +%s%N) - start) / 1000000 ))
        if [ "$rc" -eq 124 ]; then result=2; break; fi
        if [ "$rc" -ne 0 ]; then result=3; break; fi
        case "$out" in
            *'"text": "yes"'*|*'"text":"yes"'*)
                if [ "$ms" -ge "$RB_ASK_MIN_MS" ]; then result=0; break; fi ;;
            *'"text": "no"'*|*'"text":"no"'*) result=1; break ;;
            *'"code"'*) ;;
            *) result=3; break ;;
        esac
        sleep 1                    # dismissed or slipped: show it again
    done
    exec 9>&-
    return "$result"
}

# rb_event <agent pid> <decision> <command>: a note for the hook of that agent (events/<pid>-<ns>: line 1 the decision,
# line 2 the command). Only informative: a forged note can mislead the agent but gives it no rights. For an agent of the
# separation (RB_XDIR is its exchange folder) the pid is not known to Termux: the note is event-any-<ns> in that folder.
rb_event() {
    [ -n "$1" ] || return 0
    if [ -n "${RB_XDIR:-}" ]; then
        printf '%s\n%s\n' "$2" "$(printf '%s' "$3" | head -c 300 | tr '\n' ' ')" | rb_exchange_put "$RB_XDIR" "event-any-$(date +%s%N)"
        return
    fi
    mkdir -p "$BRIDGE_DIR/events"
    rb_write_atomic "$BRIDGE_DIR/events/$1-$(date +%s%N)" "$2" "$(printf '%s' "$3" | head -c 300 | tr '\n' ' ')"
}

# --- the exchange folders of the agents (after rootbridge separation setup) --------------------------------------------
# Each agent has a folder $RB_SEPARATION_DIR/bridge/<agent>, which its guest sees as the bridge directory: Termux owns it, the
# user number of the agent is its group (2770). So the folder tells who asks, and what the agent writes there is its own;
# but the agent can also put links and other things there. Termux therefore never creates a file there by name (that would
# follow a link): rb_exchange_put makes it in the stage ($RB_STAGE_DIR) and moves it over with mv -T, and a request is moved
# out of the folder into the stage before it is read (rb_exchange_plain).
# rb_separated_agents: the names of the agents of the flag file, one per line
rb_separated_agents() {
    local line
    [ -f "$RB_SEPARATION_FLAG" ] && [ ! -L "$RB_SEPARATION_FLAG" ] || return 0
    while IFS= read -r line || [ -n "$line" ]; do
        [[ "$line" =~ ^[a-z]+$ ]] && printf '%s\n' "$line"
    done < "$RB_SEPARATION_FLAG"
    return 0
}

# rb_exchange_ready: the stage is there and is ours; without it the exchange folders are left alone
rb_exchange_ready() { [ -d "$RB_STAGE_DIR" ] && [ ! -L "$RB_STAGE_DIR" ] && [ -O "$RB_STAGE_DIR" ]; }

# rb_exchange_flag_set|clear <name> <exchange folder>: a switch file of reading aloud (speak-off, speak-first) in an exchange folder
rb_exchange_flag_set() { rb_exchange_put "$2" "$1" < /dev/null; }
rb_exchange_flag_clear() { rm -f "$2/$1"; }

# rb_exchange_each <command...>: the command for the exchange folder of each agent of the separation, as its last argument
rb_exchange_each() { rb_exchange_each_of "" "$@"; }

# rb_exchange_each_of <agent|""> <command...>: the same for that agent only (empty: for all)
rb_exchange_each_of() {
    local only="$1" agent xdir
    shift
    rb_exchange_ready || return 0
    for agent in $(rb_separated_agents); do
        [ -z "$only" ] || [ "$agent" = "$only" ] || continue
        xdir="$RB_SEPARATION_DIR/bridge/$agent"
        [ -d "$xdir" ] && [ ! -L "$xdir" ] || continue
        "$@" "$xdir" || true
    done
}

# rb_agent_label <agent>: the name in the dialog
rb_agent_label() {
    case "$1" in claude) echo "Claude Code" ;; codex) echo "Codex" ;; opencode) echo "OpenCode" ;; esac
}

# rb_exchange_put <folder> <name>: the standard input becomes the file <folder>/<name> (mode 644: only Termux and the agent
# can reach the folder at all). It is made in the stage, which lies under the same folder: the move is a rename, and the file
# is there whole or not at all (a move between folders of different encryption would copy it into place)
rb_exchange_put() {
    local tmp
    tmp="$(mktemp "$RB_STAGE_DIR/put.XXXXXX" 2>/dev/null)" || return 1
    cat > "$tmp" && chmod "${3:-644}" "$tmp" && mv -fT "$tmp" "$1/$2" 2>/dev/null && return 0
    rm -f "$tmp"
    return 1
}

# rb_exchange_plain <file>: <file> (already moved out of the folder, stat does not follow a link) is an ordinary file: not a
# link, not a folder, not a pipe (the same in every language, unlike the text of stat)
rb_exchange_plain() {
    [ -f "$1" ] && [ ! -L "$1" ]
}

# --- URLs -------------------------------------------------------------------
# Only plain https URLs, no whitespace/control/quote characters, <= 8 KiB.
# The same URL rule as the regex in guest/bin/rootbridge-open and VALID_RE in guest/claude/auth-url-hook.py (the guest
# checks, and this daemon checks again): change all three together.
RB_URL_RE='^https://[A-Za-z0-9]([A-Za-z0-9.-]*[A-Za-z0-9])?(:[0-9]{1,5})?([/?#][^[:space:][:cntrl:]"'"'"'<>`\\]*)?$'
rb_valid_url() {
    [ "${#1}" -le 8192 ] && [[ "$1" =~ $RB_URL_RE ]]
}
rb_url_host() {
    local h="${1#https://}"
    h="${h%%[/?#]*}"
    printf '%s' "${h%%:*}"
}

# --- speech output (guest/claude/speak.py) -------------------------------------
# rb_speak_mark <name>: a new file <name> in the bridge directory (its mtime tells the guest when). Made in the own temp folder
# of Termux and moved with mv -T (replaces a link instead of following it), like the switches of reading aloud.
rb_speak_mark() {
    local tmp
    # the agents of the separation: the same mark in each exchange folder (mode 666: the guest touches speak-stopped itself)
    rb_exchange_each rb_speak_mark_in "$1"
    tmp="$(mktemp 2>/dev/null)" || return 1
    mv -fT "$tmp" "$BRIDGE_DIR/$1" 2>/dev/null && return 0
    rm -f "$tmp"
    return 1
}
rb_speak_mark_in() { rb_exchange_put "$2" "$1" 666 < /dev/null; }       # rb_speak_mark_in <name> <exchange folder>

# rb_speak_stop: end what the guest is reading aloud. Its player writes the id of its process group to speak.pid in the
# bridge directory (no pid namespace under proot). The guest can write there, so the pid only counts when that process is
# really the player ("speak.py --run"); the same check as player_pid() in speak.py. Only a regular file, read with a time
# limit: a FIFO there must not hold up a caller. It also puts a new speak-stopped in place: the texts that wait for their
# turn, and a --progress hook of the guest that is still waiting for its note, then do not start reading after the stop.
rb_speak_stop() {
    local pid
    rb_speak_mark speak-stopped || true
    pid="$(rb_speak_player)" || return 0
    kill -TERM -- "-$pid" 2>/dev/null || true
}

# rb_speak_hold: the guest pauses its reading for a few seconds (speak-hold), until the recorder of Claude Code runs, which
# keeps it paused; afterwards it goes on where it stopped. ptt calls it before its key, so nothing is read into the start of
# the recording. What is already on its way (the player looks every 0.1 s; its pipe and SoX hold 4 KiB each, PulseAudio
# 200 ms; see speak.py) is heard while Claude Code starts its recorder, which takes half a second or more after the key.
# (A stop signal does not hold a process under proot, so the player holds itself.) Without speak-hold, or with a player of
# an older guest (it does not know speak-hold: no "pauses" at the end of its command line), the reading ends as before.
rb_speak_hold() {
    local pid
    if rb_speak_mark speak-hold; then
        pid="$(rb_speak_player)" || return 0
        tr '\0' ' ' 2>/dev/null < "$RB_PROC_DIR/$pid/cmdline" | grep -qE 'speak\.py --run [0-9]{20} [0-9-]+ pauses ' && return 0
    fi
    rb_speak_stop
}

# the sentences that speak.py --command keeps from Claude (STOP_PHRASES, OFF_PHRASES, ON_PHRASES, RESUME_PHRASES,
# REPEAT_SENTENCE_PHRASES, REPEAT_TEXT_PHRASES, WHOLE_PHRASES,
# ALL_PHRASES, SHORT_PHRASES, HELP_PHRASES there; written the same way:
# lower case, marks out): only these leave the input line (rb_prompt_clear). tests/test_voice.sh checks that both lists match.
RB_SPEAK_SENTENCES=(
    "beende die sprachausgabe" "stoppe die sprachausgabe" "stopp die sprachausgabe" "beende die sprachansage"
    "stoppe die sprachansage" "stoppe jetzt die sprachansage" "hör auf zu reden" "höre auf zu reden" "beende das vorlesen"
    "hör auf zu sprechen" "höre auf zu sprechen" "hör auf zu lesen" "höre auf zu lesen" "hör auf vorzulesen"
    "höre auf vorzulesen" "stoppe das vorlesen" "stopp das vorlesen" "stop reading aloud" "stop the speech" "stop talking now"
    "schalte die sprachausgabe aus" "schalte das vorlesen aus" "schalte die sprachausgabe ab" "schalte das vorlesen ab"
    "sprachausgabe dauerhaft aus" "turn speech off" "turn reading off" "switch speech off"
    "schalte die sprachausgabe ein" "schalte die sprachausgabe an" "schalte das vorlesen ein" "schalte das vorlesen an"
    "starte die sprachausgabe" "starte das vorlesen" "turn speech on" "turn reading on" "switch speech on"
    "fahre mit dem vorlesen fort" "lies den text weiter" "lies weiter vor" "lese weiter vor" "lies bitte weiter vor"
    "continue reading aloud"
    "wiederhole den letzten satz" "lies den letzten satz nochmal" "lies den letzten satz noch mal" "repeat the last sentence"
    "wiederhole den text nochmal" "wiederhole den text noch mal" "lies das nochmal vor" "lies das noch mal vor"
    "wiederhole die letzte ausgabe" "repeat the last text" "wiederhole den text" "lies es nochmal vor"
    "lese es nochmal vor" "lies es noch mal vor" "lese es noch mal vor" "lies nochmal vor"
    "lese nochmal vor" "lies noch mal vor" "lese noch mal vor"
    "lies alles vor" "lese alles vor" "lies mir alles vor" "lese mir alles vor" "lies die ganze antwort vor"
    "lies mir die ganze antwort vor" "lies den gesamten text vor" "lies mir den gesamten text vor"
    "lese mir den gesamten text vor" "read everything aloud" "read the whole answer"
    "lese den kompletten text" "lies den kompletten text" "lese den kompletten text vor" "lies den kompletten text vor"
    "lese den ganzen text" "lies den ganzen text" "lese den ganzen text vor" "lies den ganzen text vor"
    "lies mir den ganzen text vor" "lies die komplette antwort vor" "read the whole text"
    "lies immer alles vor"
    "lies mir immer alles vor" "lese immer alles vor" "lies ab jetzt alles vor" "lies ab jetzt immer alles vor"
    "always read everything" "always read the whole answer" "lies nur die kurzfassung vor"
    "lies immer nur die kurzfassung vor" "lies ab jetzt nur die kurzfassung vor" "lies die kurzfassung vor"
    "lies mir die kurzfassung vor" "lese mir die kurzfassung vor" "lies nur die zusammenfassung vor"
    "lies nur das wichtigste vor" "read only the summary" "read only the short version" "always read only the summary"
    "welche sprachbefehle gibt es" "zeige die sprachbefehle" "zeig mir die sprachbefehle" "zeige mir die sprachbefehle"
    "show the speech commands"
)

# rb_prompt_clear: called by the daemon every round. Claude Code puts a prompt that a hook blocked back into its input line,
# also the sentences that stop reading or switch it (speak.py --command); speak.py writes such a sentence to prompt-clear.
# A line is emptied (Ctrl+U) only while it still holds just that sentence, so nothing typed since is lost. Claude Code may
# put it back a little later, and a failed tmux call is logged: tried again each round for a few seconds, then the file goes.
rb_prompt_clear() {
    rb_prompt_clear_file "$BRIDGE_DIR/prompt-clear"
    # only the exchange folder of claude: the line that is emptied is in its window, nobody else may touch it
    case " $(rb_separated_agents | tr '\n' ' ') " in *" claude "*) rb_exchange_each_of claude rb_prompt_clear_agent ;; esac
}

# rb_prompt_clear_agent <exchange folder>: the same for an agent of the separation. What it leaves in its folder is moved into
# the stage first (a link or a folder there is not read), and stays there for the rounds that the line needs.
rb_prompt_clear_agent() {
    local staged="$RB_STAGE_DIR/prompt-clear-${1##*/}" f="$1/prompt-clear"
    if [ ! -e "$staged" ] && [ ! -L "$staged" ]; then
        [ -e "$f" ] || [ -L "$f" ] || return 0
        # only a small ordinary file is taken; a link goes, a folder or anything else is left alone (never walked into)
        if [ -L "$f" ]; then rm -f "$f"; return 0; fi
        if [ ! -f "$f" ] || [ "$(stat -c %s "$f" 2>/dev/null || echo 99999)" -gt 4096 ]; then
            [ ! -f "$f" ] || rm -f "$f"
            return 0
        fi
        mv -fT "$f" "$staged" 2>/dev/null || return 0
    fi
    # what the move brought is not a file after all (the folder changed in between): taken away without walking into it
    [ -f "$staged" ] && [ ! -L "$staged" ] || { rm -f "$staged" 2>/dev/null; rmdir "$staged" 2>/dev/null; return 0; }
    rb_prompt_clear_file "$staged"
}

rb_prompt_clear_file() {
    local f="$1" want sentence panes pane screen line cleared=0 failed=0
    [ -e "$f" ] || [ -L "$f" ] || return 0
    if [ ! -f "$f" ] || [ -L "$f" ] || [ $(( $(date +%s) - $(stat -c %Y "$f" 2>/dev/null || echo 0) )) -gt 3 ]; then
        [ -f "$f" ] && [ ! -L "$f" ] && echo "$(date '+%F %T') Eingabezeile nicht geleert: der Satz kam in keinem Claude-Code-Fenster an" >&2
        rm -f "$f"
        return 0
    fi
    want="$(timeout 1 head -c 512 "$f" 2>/dev/null)"
    # the guest can write anything there: only one of our sentences is taken (written as speak.py writes it to compare), or /speak <word>
    sentence="$(python3 -I -c 'import re, sys; print(" ".join(re.sub(r"[\W_]+", " ", sys.argv[1].lower()).split()))' \
        "$want" 2>/dev/null)"
    if [[ ! ${want,,} =~ ^/speak(\ [a-z]+)?$ ]] && [[ -z $want || $'\n'"$(printf '%s\n' "${RB_SPEAK_SENTENCES[@]}")"$'\n' != *$'\n'"$sentence"$'\n'* ]]; then
        echo "$(date '+%F %T') Eingabezeile nicht geleert: kein Satz zum Vorlesen in prompt-clear" >&2
        rm -f "$f"
        return 0
    fi
    # each pane of the Claude Code window of the session (claude; PTT_TARGET when set): its input box, from the last row with the prompt sign to the frame below it; a draft of more
    # rows is not ours. tmux cannot read and press in one step: what is typed in the few milliseconds between goes as well.
    if ! panes="$("$RB_TMUX" list-panes -s -t "$SESSION" -F '#{window_name} #{pane_id}' 2>/dev/null)"; then
        echo "$(date '+%F %T') Eingabezeile: tmux list-panes -t $SESSION gescheitert" >&2
        return 0                                                  # next round
    fi
    for pane in $(awk -v t="${PTT_TARGET#*:}" '$1 == "claude" || $1 == t { print $2 }' <<< "$panes"); do
        if ! screen="$("$RB_TMUX" capture-pane -p -t "$pane" 2>/dev/null)"; then
            echo "$(date '+%F %T') Eingabezeile: tmux capture-pane -t $pane gescheitert" >&2
            failed=1
            continue
        fi
        line="$(awk '/^❯/ { box = $0; n = 1; open = 1; next } open && /^─/ { open = 0; next } open { box = box "\n" $0; n++ }
                     END { if (n == 1) print box }' <<< "$screen")"
        line="${line#❯}"
        line="${line#$'\xc2\xa0'}"                              # the NBSP after the prompt sign
        line="${line#"${line%%[![:space:]]*}"}"
        line="${line%"${line##*[![:space:]]}"}"
        [ "$line" = "$want" ] || continue
        if "$RB_TMUX" send-keys -t "$pane" C-u 2>/dev/null; then
            cleared=1
        else
            echo "$(date '+%F %T') Eingabezeile von $pane nicht geleert (tmux send-keys)" >&2
            failed=1
        fi
    done
    [ "$cleared" = 1 ] && [ "$failed" = 0 ] || return 0      # not (yet) back in a line, or tmux failed: next round
    rm -f "$f"
}

# rb_speak_player: prints the pid in speak.pid when that process is the player of the guest (see rb_speak_stop), else fails.
rb_speak_player() {
    local pid f="$BRIDGE_DIR/speak.pid"
    [ -f "$f" ] && [ ! -L "$f" ] || return 1
    pid="$(timeout 1 head -c 16 "$f" 2>/dev/null | tr -d '[:space:]')"
    [[ "$pid" =~ ^[0-9]{1,9}$ ]] || return 1
    # 2> before <: a pid that is gone fails at the redirection, which `< file 2>/dev/null` would still report (every round)
    tr '\0' ' ' 2>/dev/null < "$RB_PROC_DIR/$pid/cmdline" | grep -q 'speak\.py --run' || return 1
    printf '%s\n' "$pid"
}

# rb_exchange_fresh <file>: changed in the last RB_SPEAK_FRESH seconds (10); a time in the future (the guest can set it) is not fresh
rb_exchange_fresh() {
    local t age
    t="$(stat -c %Y "$1" 2>/dev/null)" && [[ "$t" =~ ^[0-9]+$ ]] || return 1
    age=$(( $(date +%s) - t ))
    [ "$age" -ge 0 ] && [ "$age" -le "${RB_SPEAK_FRESH:-10}" ]
}

# rb_exchange_speaker: "<exchange folder> <pid>" of a player of an agent of the separation whose first sound is ready, else
# fails. Its process lies in /proc of another user number, which Termux does not see: speak.pid and speak-ready (the guest can
# write there) have to do, and they count only while they are fresh (the player touches them every 2 s, speak.py keep_fresh;
# a session that was closed in the middle of a text leaves them behind). The worst a made-up file does is the music turned
# down or the reading stopped.
rb_exchange_speaker() {
    local agent xdir f pid
    rb_exchange_ready || return 1
    for agent in $(rb_separated_agents); do
        xdir="$RB_SEPARATION_DIR/bridge/$agent"; f="$xdir/speak.pid"
        [ -d "$xdir" ] && [ ! -L "$xdir" ] && [ -f "$f" ] && [ ! -L "$f" ] || continue
        rb_exchange_fresh "$f" && rb_exchange_fresh "$xdir/speak-ready" || continue
        pid="$(timeout 1 head -c 16 "$f" 2>/dev/null | tr -d '[:space:]')"
        [[ "$pid" =~ ^[0-9]{1,9}$ ]] && rb_speak_ready "$pid" "$xdir" || continue
        printf '%s %s\n' "$xdir" "$pid"
        return 0
    done
    return 1
}

# rb_exchange_recorders: adds to REC_PIDS the recorder of each agent of the separation. Its process lies in /proc of another user
# number, which Termux does not see: the guest (rootbridge-ptt-watch) writes its pid into `recording` of the exchange folder and
# touches the file every second while it runs; it counts only while it is fresh. The worst a made-up file does is the music turned down.
rb_exchange_recorders() {
    local agent xdir f pid
    rb_exchange_ready || return 0
    for agent in $(rb_separated_agents); do
        xdir="$RB_SEPARATION_DIR/bridge/$agent"; f="$xdir/recording"
        [ -d "$xdir" ] && [ ! -L "$xdir" ] && [ -f "$f" ] && [ ! -L "$f" ] && rb_exchange_fresh "$f" || continue
        pid="$(timeout 1 head -c 16 "$f" 2>/dev/null | tr -d '[:space:]')"
        [[ "$pid" =~ ^[0-9]{1,9}$ ]] && REC_PIDS+=("$pid")
    done
    return 0
}

# rb_speak_ready <pid> [folder]: the player has said that its first sound is ready (speak-ready names its pid): the music is turned
# down from then on, not while the text is still being computed
rb_speak_ready() {
    local f="${2:-$BRIDGE_DIR}/speak-ready"
    [ -f "$f" ] && [ ! -L "$f" ] || return 1
    [ "$(timeout 1 head -c 16 "$f" 2>/dev/null | tr -d '[:space:]')" = "$1" ]
}

# rb_find_recorders <proc dir>: REC_PIDS = the running recorders of Claude Code's /voice (SoX: `rec ... --buffer 1024 -t raw ...`),
# read from the proc dir without starting a process
rb_find_recorders() {
    local d args
    REC_PIDS=()
    for d in "$1"/[0-9]*; do
        mapfile -d '' -t args 2>/dev/null < "$d/cmdline" || continue   # 2> first: a process can be gone by now
        if [[ ${args[0]-} == *rec && " ${args[*]} " == *" --buffer 1024 -t raw "* ]]; then REC_PIDS+=("${d##*/}"); fi
    done
}

# rb_fresh_recorders: drop from REC_PIDS the recorders the daemon has seen for RB_REC_MAX seconds (300) or longer: Claude Code
# sometimes leaves one running, and it would keep the music down and the reading paused for good. The pid is remembered from
# the round it was first seen (the age of a process is not to be trusted under proot); the recorder itself is left alone.
# The recorders that count no more go to rec-stale in the bridge directory, one "<pid> <start time>" per line (the start
# time from /proc/<pid>/stat, so a pid used again later is not taken for it), and the reading in the guest does not wait for
# them either (speak.py recording()). A file left by an earlier daemon goes in the first round.
declare -gA RB_REC_SEEN=()   # recorder pid: $SECONDS of the round it was first seen, "old" once it counts no more
rb_fresh_recorders() {
    local pid stale tmp fresh=() max="${RB_REC_MAX:-300}"
    local -A seen=()
    for pid in "${REC_PIDS[@]}"; do
        seen[$pid]="${RB_REC_SEEN[$pid]:-$SECONDS}"
        if [ "${seen[$pid]}" != old ] && (( SECONDS - seen[$pid] >= max )); then
            echo "$(date '+%F %T') Aufnahme $pid läuft seit $max s: zählt nicht mehr (Musik wieder laut)" >&2
            seen[$pid]=old
        fi
        [ "${seen[$pid]}" = old ] || fresh+=("$pid")
    done
    RB_REC_SEEN=()
    stale=""
    for pid in "${!seen[@]}"; do
        RB_REC_SEEN[$pid]="${seen[$pid]}"
        [ "${seen[$pid]}" != old ] || stale+="$pid $(rb_proc_start "$pid")"$'\n'
    done
    REC_PIDS=("${fresh[@]}")
    # written only when it changes; never through a path in the bridge (the guest can put a link there): a private temp
    # file moved over it, like rb_speak_focus_tell
    if [ "$stale" != "$RB_REC_STALE" ]; then
        if [ -z "$stale" ]; then
            rm -f "$BRIDGE_DIR/rec-stale" && { RB_REC_STALE=""; return 0; }
        elif tmp="$(mktemp 2>/dev/null)"; then
            if printf '%s' "$stale" > "$tmp" && mv -fT "$tmp" "$BRIDGE_DIR/rec-stale" 2>/dev/null; then
                RB_REC_STALE="$stale"
                return 0
            fi
            rm -f "$tmp"
        fi
        echo "$(date '+%F %T') $BRIDGE_DIR/rec-stale nicht geschrieben: das Vorlesen wartet weiter auf die Aufnahme" >&2
    fi
}
RB_REC_STALE="?"   # not known yet: the first round writes or removes the file

# rb_proc_start <pid>: the start time of the process (field 22 of /proc/<pid>/stat, after the name in parentheses)
rb_proc_start() {
    local stat fields
    stat="$(< "$RB_PROC_DIR/$1/stat")" 2>/dev/null || return 0
    read -r -a fields <<< "${stat##*) }"
    printf '%s' "${fields[19]-}"
}

# rb_speak_focus: called by the daemon every round. While the guest reads aloud (a live player in speak.pid whose first sound is
# ready, speak-ready) or Claude Code
# records for /voice (a recorder, rb_find_recorders), our
# Termux:API holds the audio focus for speech (AudioFocus): Android turns music down, like for a navigation app, and
# lets it up again FOCUS_HOLD seconds (twice that many rounds) after the player and the recorder are gone (the music stays down between two texts). A phone call (or the focus lost to one) ends the reading: PulseAudio would
# play right into it. The answer for a new player goes to speak-focus ("<pid> <answer>"); the player waits for it before
# it plays, and does not play during a call.
# Once asked for, the focus counts as held until Android confirms the release (a request without an answer in time may
# have been granted); the held state is also kept in a file in the private temp folder of Termux, so a daemon started
# after one that was killed releases it too (rb_speak_focus_resume).
# When Termux:API does not answer (the stock one never answers AudioFocus), the daemon asks less and less often (after
# 2, 4, ... up to 128 rounds) and tells the player "off" meanwhile; once it answers again, every round.
# Each change goes to daemon.log once (rb_focus_log): what asked for the focus (the player or the recorders, with their
# pids) and Android's answer, the release, and when Termux:API does not answer.
RB_SPEAK_FOCUS=""        # "" or held
RB_SPEAK_FOCUS_PID=""    # the player that speak-focus answers
# RB_FOCUS_HOLD (environment, for tests): the rounds to hold, instead of 2 * FOCUS_HOLD (a round is 0.5 s)
rb_focus_idle=0          # rounds in a row without a player or recorder
RB_FOCUS_HELD="${TMPDIR:-/tmp}/rootbridge-audio-focus"
rb_focus_miss=0          # questions in a row without an answer
rb_focus_skip=0          # rounds left before the next question
rb_focus_answers=no      # yes: Termux:API knows AudioFocus (it answered last time)
rb_focus_state() {   # rb_focus_state <""|held>
    RB_SPEAK_FOCUS="$1"
    if [ "$1" = held ]; then : > "$RB_FOCUS_HELD" 2>/dev/null; else rm -f "$RB_FOCUS_HELD" 2>/dev/null; fi
    return 0
}
rb_speak_focus_resume() {
    [ ! -e "$RB_FOCUS_HELD" ] || RB_SPEAK_FOCUS=held
}
rb_focus_last=""         # the last line about the focus in daemon.log
rb_focus_log() {   # rb_focus_log <text>: a line in daemon.log (stderr of the daemon), not again while it stays the same
    [ "$1" != "$rb_focus_last" ] || return 0
    rb_focus_last="$1"
    echo "$(date '+%F %T') Audiofokus: $1" >&2
}
rb_focus_missed() {
    rb_focus_answers=no
    rb_focus_miss=$((rb_focus_miss + 1))
    rb_focus_skip=$((1 << (rb_focus_miss < 7 ? rb_focus_miss : 7)))
}
rb_speak_focus() {
    local pid answer why fdir="$BRIDGE_DIR" sep=""
    [ "$rb_focus_skip" -eq 0 ] || rb_focus_skip=$((rb_focus_skip - 1))
    REC_PIDS=()
    if [ "$VOICE" = on ]; then rb_find_recorders "$RB_PROC_DIR"; rb_exchange_recorders; fi
    rb_fresh_recorders
    pid="$(rb_speak_player)" && rb_speak_ready "$pid" || pid=""
    # a player of an agent of the separation counts like the one in the guest: the music goes down, a call stops it
    if [ -z "$pid" ] && sep="$(rb_exchange_speaker)"; then fdir="${sep% *}"; pid="${sep##* }"; fi
    if [ -n "$pid" ] || [ "${#REC_PIDS[@]}" -gt 0 ]; then
        rb_focus_idle=0
        why="Vorleser $pid"; [ -n "$pid" ] || why="Aufnahme ${REC_PIDS[*]}"
        if [ "$rb_focus_skip" -gt 0 ]; then answer=off
        else
            # not held: the request alone, it knows a call too; each question takes about half a second, and the player waits
            if [ "$RB_SPEAK_FOCUS" != held ] && [ "$rb_focus_answers" = yes ]; then answer=none
            else answer="$(rb_audio_focus status)"; fi
            case "$answer" in
                none|lost) rb_focus_state held   # until a release is confirmed: Android may hold an earlier request
                           answer="$(rb_audio_focus request)" ;;
            esac
            case "$answer" in
                held|granted) rb_focus_state held; answer=granted ;;
                call) rb_speak_stop ;;
                denied) ;;                      # someone else holds it: read anyway, the next round asks again
                *) rb_focus_missed; answer=off ;;
            esac
            [ "$answer" = off ] || { rb_focus_miss=0; rb_focus_answers=yes; }
        fi
        case "$answer" in
            off) rb_focus_log "für $why: Termux:API antwortet nicht auf AudioFocus (die Musik bleibt laut)" ;;
            *) rb_focus_log "für $why: $answer" ;;
        esac
        if [ -n "$pid" ] && [ "$fdir:$pid" != "$RB_SPEAK_FOCUS_PID" ]; then
            rb_speak_focus_tell "$pid $answer" "$fdir" && RB_SPEAK_FOCUS_PID="$fdir:$pid"
        fi
    elif [ "$RB_SPEAK_FOCUS" = held ] && [ "$rb_focus_skip" -eq 0 ] && [ "$((rb_focus_idle += 1))" -ge "${RB_FOCUS_HOLD:-$((FOCUS_HOLD * 2))}" ]; then
        case "$(rb_audio_focus release)" in
            released) rb_focus_state ""; rb_focus_miss=0; rb_focus_log "freigegeben" ;;
            failed) rb_focus_miss=0; rb_focus_log "Freigabe abgelehnt, die nächste Runde fragt wieder" ;;   # Android keeps it
            *) rb_focus_missed; rb_focus_log "keine Antwort auf die Freigabe, sie wird wiederholt (die Musik kann leise bleiben)" ;;
        esac
    fi
}

# rb_speak_focus_tell <line> [exchange folder]: speak-focus for the player; made in the own temp folder of Termux and moved with mv -T
# (replaces a link of the guest instead of following it)
rb_speak_focus_tell() {
    local tmp dir="${2:-$BRIDGE_DIR}"
    # an exchange folder of the separation: put in place by rb_exchange_put (through the stage)
    [ "$dir" = "$BRIDGE_DIR" ] || { printf '%s\n' "$1" | rb_exchange_put "$dir" speak-focus; return; }
    tmp="$(mktemp 2>/dev/null)" || return 1
    if printf '%s\n' "$1" > "$tmp" && mv -fT "$tmp" "$BRIDGE_DIR/speak-focus" 2>/dev/null; then return 0; fi
    rm -f "$tmp"
    return 1
}

# rb_audio_focus <request|release|status>: one word from AudioFocus of our Termux:API (empty when it does not answer)
rb_audio_focus() {
    timeout 2 "$RB_ASK_CMD" AudioFocus --es action "$1" 2>/dev/null < /dev/null | head -n 1 | tr -d '[:space:]'
}

# rb_perf: what this device has and whether that suits what needs computing power on it: reading aloud (Piper and
# Articulino, about 230 MB of models), the S1 router (a 183 MB ONNX classifier; 14-26 ms on server CPUs, its model card)
# and Skejja (voice commands; about 200 MB of memory and 0.2 s on a Raspberry Pi 4, its model card). Prints KEY=VALUE lines:
# CORES (online), MHZ (the highest clock), MEM_MB, FREE_MB (memory available), DISK_MB (free under $PREFIX), DOTPROD (yes|no:
# the int8 dot product of the CPU), SCORE (a count in bash per millisecond; the Hisense A9 makes about 140), SUMMARY, and per
# use FIT_<USE> (yes | tight | no) and TEXT_<USE> (the verdict in words, with the reason). A value that cannot be read is
# left out of the verdict. Bash only: install.sh measures before python3 is there.
# Test hooks (environment): RB_PROC_DIR, RB_SYS_DIR, RB_PERF_SCORE (instead of the count).
rb_perf() {
    local cpu="${RB_SYS_DIR:-/sys}/devices/system/cpu" cores=0 mhz=0 mem=0 free=0 disk=0 dot=no score="" f k v x part i t0 t1
    if read -r v 2>/dev/null < "$cpu/online"; then
        for part in ${v//,/ }; do
            [[ "$part" =~ ^([0-9]+)(-([0-9]+))?$ ]] || continue
            cores=$((cores + ${BASH_REMATCH[3]:-${BASH_REMATCH[1]}} - BASH_REMATCH[1] + 1))
        done
    fi
    [ "$cores" -gt 0 ] || { cores="$(nproc 2>/dev/null)" && [[ "$cores" =~ ^[0-9]+$ ]]; } || cores=0
    for f in "$cpu"/cpu[0-9]*/cpufreq/cpuinfo_max_freq; do
        if read -r v 2>/dev/null < "$f" && [[ "$v" =~ ^[0-9]+$ ]] && [ $((v / 1000)) -gt "$mhz" ]; then mhz=$((v / 1000)); fi
    done
    if [ -r "$RB_PROC_DIR/meminfo" ]; then
        while read -r k v x; do
            [[ "$v" =~ ^[0-9]+$ ]] || continue
            case "$k" in MemTotal:) mem=$((v / 1024)) ;; MemAvailable:) free=$((v / 1024)) ;; esac
        done < "$RB_PROC_DIR/meminfo"
    fi
    { read -r x; read -r x x x v x; } < <(df -Pk "${PREFIX:-/}" 2>/dev/null) && [[ "${v:-}" =~ ^[0-9]+$ ]] && disk=$((v / 1024))
    grep -qw asimddp "$RB_PROC_DIR/cpuinfo" 2>/dev/null && dot=yes
    score="${RB_PERF_SCORE:-}"
    if [ -z "$score" ] && [ -n "${EPOCHREALTIME:-}" ]; then
        t0="${EPOCHREALTIME//[!0-9]/}"
        for ((i = 0; i < 50000; i++)); do :; done
        t1="${EPOCHREALTIME//[!0-9]/}"
        if [ "$t1" -gt "$t0" ]; then score=$((50000 * 1000 / (t1 - t0))); fi
    fi
    printf 'CORES=%s\nMHZ=%s\nMEM_MB=%s\nFREE_MB=%s\nDISK_MB=%s\nDOTPROD=%s\nSCORE=%s\n' \
        "$cores" "$mhz" "$mem" "$free" "$disk" "$dot" "$score"
    v=""
    [ "$cores" -gt 0 ] && v+="$cores Kerne"
    [ "$mhz" -gt 0 ] && v+=" bis $((mhz / 1000)),$((mhz % 1000 / 100)) GHz"
    [ "$mem" -gt 0 ] && v+="${v:+, }$(rb_gb "$mem") GB RAM"
    [ "$free" -gt 0 ] && v+=" ($(rb_gb "$free") GB frei)"
    [ "$disk" -gt 0 ] && v+="${v:+, }$(rb_gb "$disk") GB Platz"
    [ -n "$score" ] && v+="${v:+, }Rechentest $score"
    printf 'SUMMARY=%s\n' "${v:-nicht messbar}"
    #           use    cores  free MB  disk MB  score (0: not judged)
    rb_perf_fit SPEAK  4      1024     1024     60
    rb_perf_fit S1     4      1024     512      60
    rb_perf_fit SKEJJA 2      512      512      0
}

# rb_gb <MB>: gigabytes with one decimal, German style (2,3)
rb_gb() { printf '%d,%d' $(($1 / 1024)) $(($1 % 1024 * 10 / 1024)); }

# rb_perf_fit <use> <cores> <free MB> <disk MB> <score>: the verdict of rb_perf for one use (reads its measured values). Below
# a value: tight; below half the cores or the memory, or below the space: no.
rb_perf_fit() {
    local why="" fit=yes text
    if [ "$cores" -gt 0 ] && [ "$cores" -lt "$2" ]; then
        why+="${why:+, }$cores Kerne (empfohlen $2)"; [ $((cores * 2)) -ge "$2" ] || fit=no
    fi
    if [ "$free" -gt 0 ] && [ "$free" -lt "$3" ]; then
        why+="${why:+, }$(rb_gb "$free") GB RAM frei (empfohlen $(rb_gb "$3"))"; [ $((free * 2)) -ge "$3" ] || fit=no
    fi
    if [ "$disk" -gt 0 ] && [ "$disk" -lt "$4" ]; then
        why+="${why:+, }$(rb_gb "$disk") GB Platz (empfohlen $(rb_gb "$4"))"; fit=no
    fi
    if [ "$5" -gt 0 ] && [ -n "$score" ] && [ "$score" -lt "$5" ]; then
        why+="${why:+, }langsam (Rechentest $score, empfohlen $5)"
    fi
    if [ "$fit" = yes ] && [ -n "$why" ]; then fit=tight; fi
    case "$fit" in
        yes) text=geeignet ;;
        tight) text="knapp: $why" ;;
        *) text="nicht geeignet: $why" ;;
    esac
    printf 'FIT_%s=%s\nTEXT_%s=%s\n' "$1" "$fit" "$1" "$text"
}
