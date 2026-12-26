# shellcheck shell=sh
# rootbridge-agent-start.sh - gets everything ready that a session of one agent needs, before it starts under the user number
# of the agent's app. It runs as Android root: `rootbridge agent-run` hands this text to `su -c`. Only Android's own tools
# (toybox), never programs of Termux, apart from the one file that is copied (the recorded voice).
#
# stdin: the folder of the separation, the agent (claude, codex, opencode), the group number of the shared folder, the name of the
# apps (<name>.claude, ...), the home of Termux, and 1 when sound is on (0 when not: then nothing of it is handed to the guest)
# What it does (the folder of the separation is the one `rootbridge separation setup` built):
#   home/<agent>   filled once from the template (/root of the guest: the GitHub login, the shell settings, and the
#                  program, data and login of the agent's own tool; Claude's home also gets the SSH keys, the program, settings and logins of
#                  Codex and OpenCode, which its review hook calls), later starts leave it alone; the agent changes it, nobody
#                  else gets in
#   workdirs/<agent> the work folder of the agent (/root/work in its guest): nobody else gets in. The first start of Claude takes
#                  over what the move put in work/ (the old /root/work); the other agents start with an empty one
#   share/         the one folder all agents share (/root/share): root:group, 2770, the way to hand something to another agent
#   tmp/<agent>    root's (the agent only walks through it): proot is the temporary folder of proot, guest the /tmp of the agent in the guest
#   state/<agent>  /var/lib/termux-rootbridge of the guest scripts (locks, the stamps of the updates): the one of the guest is
#                  root's, and an update that cannot write its stamp would run at every start
#   stage/         where the daemon of Termux works on the requests of the agents and makes its answers before it puts them into a
#                  bridge/<agent>: owned by Termux (700), under the same folder as the exchange folders, so a move between them is a
#                  rename (no copy, whatever the encryption of the phone does with the folders of the apps)
#   bridge/<agent> the folder where the agent hands in requests (androidsu): Termux owns it, the agent's number is its group
#                  (2770), and it has the SELinux label of ~/.rootbridge of Termux, which the daemon needs to reach it
# It prints "reviewers=<words>" (REVIEWERS of the config of the guest, codex when it says nothing), "audio=<words>" (voice: the
# recorded voice for Articulino is there for the guest, readable by this agent only; play: the guest has rootbridge-speak-play;
# mic: Claude gets a copy of the PulseAudio cookie for /voice, readable by its group only) and, as its last line,
# "uid=<user number of the agent>".
[ ! -d /system/bin ] || PATH=/system/bin:/system/xbin   # on Android its own tools only (elsewhere: the tests)
export PATH
umask 077

die() { echo "$*" >&2; exit 1; }
# each_path <f|d> <folder> <command and fixed arguments...>: the command with the paths of that type under the folder, 200 at a
# time (a list from find -print0, so that any name stays one name). Not find ... -exec cmd {} +: the toybox find of Android hands the
# command more than execve takes in a tree of tens of thousands of files ("Argument list too long"). The status is find's, then the
# command's.
each_path() {
    t=$1; d=$2; shift 2
    l=$(mktemp "$top/.paths.XXXXXX") || return 1
    find "$d" -type "$t" -print0 > "$l" && xargs -r -0 -n 200 "$@" < "$l"; r=$?
    rm -f "$l"; return $r
}
plain_path() { case $1 in ''|*..*|*[!A-Za-z0-9._/-]*) return 1 ;; /*) return 0 ;; *) return 1 ;; esac; }

{ read -r top && read -r name && read -r group && read -r apps && read -r thome && read -r audio && read -r mic; } || die "Eingabe unvollständig"
plain_path "$top" && plain_path "$thome" || die "unerwarteter Pfad"
case $name in ''|*[!a-z]*) die "unerwarteter Name des Agenten" ;; esac
case $group in ''|*[!0-9]*) die "unerwartete Gruppennummer" ;; esac
case $audio in 0|1) ;; *) die "unerwartete Angabe zum Ton" ;; esac
case $mic in 0|1) ;; *) die "unerwartete Angabe zum Mikrofon" ;; esac
case $apps in ''|*[!A-Za-z0-9.]*) die "unerwarteter Name der Apps" ;; esac

# what separation setup built: the folder is root's, and the agent has a number
[ -d "$top" ] && [ ! -L "$top" ] && [ "$(stat -c %u "$top")" = 0 ] || die "$top gehört nicht Root: rootbridge separation setup"
[ -d "$top/guest" ] && [ -x "$top/bin/proot" ] || die "Der Gast ist nicht eingerichtet: rootbridge separation setup"
uid=""
while read -r n u; do
    if [ "$n" = "$name" ]; then uid=$u; break; fi
done < "$top/agents"
case $uid in ''|*[!0-9]*) die "$name hat keine Benutzernummer: rootbridge agents-install, dann rootbridge separation setup" ;; esac
[ ! -e "$top/renew/$name.apk" ] || die "Die App von $name ist halb erneuert, ihre Dateien liegen sicher da: rootbridge agents-renew $name"
# the app must still have that number: after an uninstall Android may give it to another app, and the home would be its own
now=$(pm list packages -U "$apps.$name" </dev/null 2>/dev/null | sed -n "s/^package:$apps\.$name uid:\([0-9]*\).*/\1/p" | head -n 1)
[ "$now" = "$uid" ] || die "Die App $apps.$name hat jetzt die Nummer ${now:-keine} (gespeichert: $uid): rootbridge agents-renew $name"
home="$top/home/$name"
[ -d "$home" ] && [ ! -L "$home" ] && [ "$(stat -c %u "$home")" = "$uid" ] \
    || die "Das Home von $name fehlt oder gehört nicht zur App: rootbridge separation setup"

# a work folder that nobody has taken over yet is for root alone (a move of an earlier version left it open to the group)
if [ -d "$top/work" ] && [ ! -L "$top/work" ]; then
    chown -hR 0:0 "$top/work" && each_path f "$top/work" chmod go-rwx \
        && each_path d "$top/work" chmod u=rwx,go=,g-s || die "Der alte Arbeitsordner ließ sich nicht schließen"
fi

# the home: the first start copies what the agent needs from the template, built beside it and put in place whole (no half
# filled home). Not all of /root, only the paths of these lists: the GitHub login and the shell settings are
# shared by all agents, the SSH keys are Claude's alone (they open servers, and most have no password), the program, the settings, the data and the login of a tool only go to the agent of that tool. Claude's
# home also gets the program and the settings of the reviewers that REVIEWERS in the config of the guest names, Codex and
# OpenCode (not their conversations, settings or logins: a provider setting or an authorization header may hold a key), which its review hook calls; Codex's login is not copied (one refresh token in two homes would let a refresh
# in one cancel the other: `rootbridge codex-login` logs in each home on its own). Nothing else of /root comes along (the shell history, the recorded voice, the other folders of .config and
# .local, keys and files that lie around there).
shared=".git-credentials .config/git/credentials .config/gh/hosts.yml"   # the logins, no settings: git runs programs that its settings name
claude_tool=".ssh .gitconfig .config/git .config/gh .claude .claude.json .local/share/claude .local/state/claude .local/bin/claude"
codex_tool=".codex .local/bin/codex"
opencode_tool=".opencode .config/opencode .local/share/opencode .local/state/opencode .local/share/opentui"
codex_review=".codex/packages .codex/AGENTS.md .local/bin/codex"
opencode_review=".opencode .local/state/opencode/model.json .local/share/opentui"

# copy_path <path below /root>: from the template into the new home, if it is there. Every folder on the way must be a real
# one (a link in the template could point out of it); the path itself is copied as it is, a link stays a link.
copy_path() {
    p=$tpl; q=$new; rest=${1%/*}
    if [ "$rest" != "$1" ]; then
        while [ -n "$rest" ]; do
            c=${rest%%/*}
            [ -d "$p/$c" ] && [ ! -L "$p/$c" ] || return 0
            p=$p/$c; q=$q/$c
            [ -d "$q" ] || mkdir "$q" || die "$q ließ sich nicht anlegen"
            case $rest in */*) rest=${rest#*/} ;; *) rest= ;; esac
        done
    fi
    leaf=${1##*/}
    if [ -e "$p/$leaf" ] || [ -L "$p/$leaf" ]; then cp -a "$p/$leaf" "$q/" || die "$1 ließ sich nicht kopieren"; fi
}

# REVIEWERS of the config of the guest (read as data; codex when it says nothing): who reviews the commits of Claude
reviewers=codex
conf="$top/guest/etc/termux-rootbridge.conf"
if [ -d "$top/guest/etc" ] && [ ! -L "$top/guest/etc" ] && [ -f "$conf" ] && [ ! -L "$conf" ]; then
    while IFS= read -r line || [ -n "$line" ]; do
        case $line in REVIEWERS=*) reviewers=${line#REVIEWERS=} ;; esac
    done < "$conf"
fi
case $reviewers in *[!a-z,]*) reviewers="" ;; esac
reviewers=$(echo "$reviewers" | tr ',' ' ')

if [ ! -e "$top/home/.filled-$name" ]; then
    tpl="$top/guest/root"
    new="$top/home/.fill-$name"
    [ -d "$tpl" ] && [ ! -L "$tpl" ] || die "/root im Gast ist kein Ordner"
    rm -rf "$new"
    trap 'rm -rf "$new"' EXIT
    mkdir "$new" && mkdir "$new/work" "$new/share" || die "Das Home von $name ließ sich nicht anlegen"
    case $name in
        claude)
            paths="$shared $claude_tool"
            case " $reviewers " in *" codex "*) paths="$paths $codex_review" ;; esac
            case " $reviewers " in *" opencode "*) paths="$paths $opencode_review" ;; esac ;;
        codex) paths="$shared $codex_tool" ;;
        opencode) paths="$shared $opencode_tool" ;;
        *) die "unbekannter Agent: $name" ;;
    esac
    for f in $paths; do copy_path "$f"; done
    # the login, the settings and the model of its own reviewer OpenCode, from a restored backup or an earlier separation (instead of
    # the model of OpenCode)
    if [ "$name" = claude ]; then
        for f in .config .local/share .local/state; do
            copy_path "$f/claude-reviewer/opencode"
            from="$new/$f/claude-reviewer"
            [ -d "$from" ] || continue
            if [ -d "$from/opencode" ] && [ ! -L "$from/opencode" ]; then
                rm -rf "${new:?}/$f/opencode" && mv "$from/opencode" "$new/$f/opencode" || die "$f/opencode ließ sich nicht kopieren"
            fi
            rm -rf "$from"
        done
    fi
    # SSH keys of its own that Codex or OpenCode had before (a restored backup, an earlier separation) wait in .ssh-<name>. A private
    # key that is the same in Claude's .ssh is a copy from when every home was filled with those keys: it stays out
    own="$tpl/.ssh-$name"
    if [ "$name" != claude ] && [ -d "$own" ] && [ ! -L "$own" ]; then
        cp -a "$own" "$new/.ssh" || die ".ssh ließ sich nicht kopieren"
        ( cd "$new/.ssh" && find . -type f -print ) | while IFS= read -r f; do
            if grep -q 'PRIVATE KEY' "$new/.ssh/$f" && cmp -s "$new/.ssh/$f" "$tpl/.ssh/$f"; then rm -f "$new/.ssh/$f"; fi
        done
    fi
    # the login of GitHub without an SSH key: gh then clones over https
    f="$new/.config/gh/hosts.yml"
    if [ "$name" != claude ] && ! grep -rqs 'PRIVATE KEY' "$new/.ssh" && [ -f "$f" ] && [ ! -L "$f" ]; then
        sed 's/^\([[:space:]]*git_protocol:[[:space:]]*\)ssh[[:space:]]*$/\1https/' "$f" > "$f.new" && touch -r "$f" "$f.new" && mv "$f.new" "$f" \
            || die "hosts.yml ließ sich nicht schreiben"
    fi
    # its settings of git: its own ones from a restored backup, else only who commits, and that the login is in .git-credentials
    if [ "$name" != claude ]; then
        # the login: in .git-credentials (only read: a new one is not written there), or gh has it (gh auth setup-git) and
        # answers for the hosts it knows
        git_login() {
            cat <<'GIT'
[credential]
	helper = "!f() { test \"$1\" = get && git credential-store get; }; f"
	helper = !command -v gh >/dev/null && gh auth git-credential
GIT
        }
        if [ -f "$tpl/.gitconfig-$name" ] && [ ! -L "$tpl/.gitconfig-$name" ]; then
            cp "$tpl/.gitconfig-$name" "$new/.gitconfig" || die ".gitconfig ließ sich nicht kopieren"
            # without an SSH key git needs the login, too
            if ! grep -rqs 'PRIVATE KEY' "$new/.ssh" && ! grep -qs 'helper[[:space:]]*=' "$new/.gitconfig" "$tpl/.config/git-$name/config"; then
                { echo; git_login; } >> "$new/.gitconfig" || die ".gitconfig ließ sich nicht schreiben"
            fi
        else
            # git_user <key>: from ~/.gitconfig, else from ~/.config/git/config, as git reads them; before both the one that the agent itself
            # had there (below), which this file would hide
            git_user() {
                for f in ".config/git-$name/config" .gitconfig .config/git/config; do
                    [ ! -L "$tpl/.config" ] && [ ! -L "$tpl/${f%/*}" ] && [ -f "$tpl/$f" ] && [ ! -L "$tpl/$f" ] || continue
                    # the last value below a [user]; the hold space keeps the line of the section
                    sed -n -e '/^\[/{h;d;}' -e x -e '/^\[user\]/{x;s/^[[:space:]]*'"$1"'[[:space:]]*=[[:space:]]*//p;x;}' -e x "$tpl/$f" | tail -n 1
                done | head -n 1 | sed -e 's/^"\([^"]*\)"[[:space:]]*$/\1/;t' -e 's/^"\([^"]*\)"[[:space:]]*[#;].*$/\1/;t' -e 's/[[:space:]]*[#;].*$//' -e 's/[[:space:]]*$//' | grep -v '["\\]'
            }
            {
                echo "[user]"
                for key in name email; do value=$(git_user "$key"); [ -z "$value" ] || printf '\t%s = "%s"\n' "$key" "$value"; done
                git_login
            } > "$new/.gitconfig" || die ".gitconfig ließ sich nicht schreiben"
        fi
    fi
    own="$tpl/.config/git-$name"
    if [ "$name" != claude ] && [ ! -L "$tpl/.config" ] && [ -d "$own" ] && [ ! -L "$own" ]; then
        mkdir -p "$new/.config/git" && cp -a "$own/." "$new/.config/git/" || die ".config/git ließ sich nicht kopieren"
        rm -f "$new/.config/git/credentials"; copy_path .config/git/credentials   # the shared login, not an old copy of it
    fi
    # the shell files are the template of the system and not the ones of /root: there a tool may keep its key in an export. The
    # programs of a tool are found through the PATH line.
    skel="$top/guest/etc/skel"
    if [ -d "$top/guest/etc" ] && [ ! -L "$top/guest/etc" ] && [ -d "$skel" ] && [ ! -L "$skel" ]; then
        for f in .bashrc .profile .bash_logout; do
            if [ -f "$skel/$f" ] && [ ! -L "$skel/$f" ]; then cp "$skel/$f" "$new/$f" || die "$f ließ sich nicht kopieren"; fi
        done
    fi
    # but the one that the agent itself had, from a restored backup
    if [ -f "$tpl/.bashrc-$name" ] && [ ! -L "$tpl/.bashrc-$name" ]; then
        cp "$tpl/.bashrc-$name" "$new/.bashrc" && echo >> "$new/.bashrc" || die ".bashrc ließ sich nicht kopieren"
    fi
    printf '%s\n' 'export PATH="$HOME/.local/bin:$HOME/.opencode/bin:$PATH"' >> "$new/.bashrc" || die ".bashrc ließ sich nicht schreiben"
    chown -hR "$uid:$uid" "$new" && chmod 700 "$new" || die "Das Home von $name ließ sich nicht füllen"
    # nobody has been in this home yet: it is empty (if it is not, nothing is deleted)
    rmdir "$home" || die "Das Home von $name ist nicht leer, es wird nichts überschrieben"
    mv "$new" "$home" || die "Das Home von $name ließ sich nicht an seinen Platz legen"
    trap - EXIT
    : > "$top/home/.filled-$name"
fi

# the work folder of the agent. The move left the old /root/work in work/ (root:group, with group rights): Claude takes it over,
# built beside the place and put there whole; no other agent keeps a right to it (not the group)
wd="$top/workdirs/$name"
if [ ! -e "$wd" ]; then
    new="$top/workdirs/.new-$name"
    mkdir -p "$top/workdirs" && chown 0:0 "$top/workdirs" && chmod 711 "$top/workdirs" || die "workdirs ließ sich nicht anlegen"
    if [ ! -e "$new" ]; then
        if [ "$name" = claude ] && [ -d "$top/work" ] && [ ! -L "$top/work" ]; then mv "$top/work" "$new"; else mkdir "$new"; fi \
            || die "Der Arbeitsordner von $name ließ sich nicht anlegen"
    fi
    chown -hR "$uid:$uid" "$new" \
        && each_path d "$new" chmod u=rwx,go=,g-s && each_path f "$new" chmod go-rwx \
        && mv "$new" "$wd" || die "Der Arbeitsordner von $name ließ sich nicht herrichten"
fi
[ -d "$wd" ] && [ ! -L "$wd" ] || die "Der Arbeitsordner von $name ist kein Ordner"
mkdir -p "$top/share" && chown "0:$group" "$top/share" && chmod 2770 "$top/share" || die "share ließ sich nicht anlegen"

# the folders of proot and of the guest scripts
mkdir -p "$top/state/$name" && chown 0:0 "$top/state" && chown "$uid:$uid" "$top/state/$name" \
    && chmod 711 "$top/state" && chmod 700 "$top/state/$name" || die "state/$name ließ sich nicht anlegen"
# tmp/<agent> is root's (the agent and root only walk through it: group = its number, 710), so the agent cannot rename or replace what
# is in it; in it the folder proot of the agent (its temporary files) and guest (its /tmp, below)
t="$top/tmp/$name"
mkdir -p "$t" && chown 0:0 "$top/tmp" && chmod 711 "$top/tmp" && chown -h "0:$uid" "$t" && chmod 710 "$t" || die "tmp/$name ließ sich nicht anlegen"
[ -d "$t/proot" ] && [ ! -L "$t/proot" ] || { rm -f "$t/proot" && mkdir "$t/proot"; } || die "tmp/$name/proot ließ sich nicht anlegen"
chown -h "$uid:$uid" "$t/proot" && chmod 700 "$t/proot" || die "tmp/$name/proot ließ sich nicht herrichten"

# the /tmp of the agent: its own (tmp/<agent>/guest, bound over /tmp of the guest). The /tmp of the copy is the one of the old guest,
# with what its sessions left there (for Claude Code the files of the conversations that go on), and it belongs to root: the first
# start of Claude takes it over (a copy with files of their own: a file of /tmp that is a hard link of a file of the guest must not
# become Claude's by the chown), the others start with an empty one
tg="$t/guest"
if [ ! -e "$tg" ] && [ ! -L "$tg" ]; then
    new="$top/tmp/.new-$name"        # in the folder of root's, not in the one of the agent
    ro=$(stat -c %u "$top/guest") || die "$top/guest ließ sich nicht lesen"      # the owner of the copy: root
    if [ ! -e "$new" ]; then
        rm -rf "$new.part"
        mkdir "$new.part" || die "Das /tmp von $name ließ sich nicht anlegen"
        if [ "$name" = claude ] && [ -d "$top/guest/tmp" ] && [ ! -L "$top/guest/tmp" ]; then
            # only what came from the old guest: it is owned by the owner of the copy (root). What an agent made in /tmp of the copy
            # before it had a /tmp of its own is not Claude's and stays where it is (in a folder of the old guest, with a file of
            # another number in it, the whole folder). The sockets of sessions that are over lead nowhere and cp cannot copy
            # them: they go. The rest has to be copied whole, or the start stops (nothing is deleted before the copy is in place).
            find "$top/guest/tmp" -type s -user "$ro" -delete || die "Die Sockets in /tmp der Kopie ließen sich nicht entfernen"
            for e in "$top/guest/tmp"/* "$top/guest/tmp"/.[!.]* "$top/guest/tmp"/..?*; do
                [ -e "$e" ] || [ -L "$e" ] || continue
                [ "$(stat -c %u "$e")" = "$ro" ] && [ -z "$(find "$e" ! -user "$ro" | head -n 1)" ] || continue
                cp -a "$e" "$new.part/" || die "Das /tmp der Kopie ließ sich nicht für $name kopieren (Platz?): nichts geändert, der nächste Start versucht es noch einmal"
            done
        fi
        mv -T "$new.part" "$new" || die "Das /tmp von $name ließ sich nicht anlegen"
    fi
    chown -hR "$uid:$uid" "$new" && chmod 1777 "$new" && mv -T "$new" "$tg" || die "Das /tmp von $name ließ sich nicht herrichten"
    # what went to Claude leaves the copy (only after the whole of it is Claude's); the folder stays, open like any /tmp
    if [ "$name" = claude ] && [ -d "$top/guest/tmp" ] && [ ! -L "$top/guest/tmp" ]; then
        for e in "$top/guest/tmp"/* "$top/guest/tmp"/.[!.]* "$top/guest/tmp"/..?*; do
            [ -e "$e" ] || [ -L "$e" ] || continue
            [ "$(stat -c %u "$e")" = "$ro" ] && [ -z "$(find "$e" ! -user "$ro" | head -n 1)" ] || continue
            rm -rf "$e" || die "/tmp der Kopie ließ sich nicht leeren"
        done
        chmod 1777 "$top/guest/tmp" || die "/tmp der Kopie ließ sich nicht herrichten"
    fi
fi
[ -d "$tg" ] && [ ! -L "$tg" ] || die "Das /tmp von $name ist kein Ordner"

# the exchange folder: Termux (its daemon) writes the answers, the agent its requests
tuid=$(stat -c %u "$thome") || die "$thome ließ sich nicht lesen"
case $tuid in ''|*[!0-9]*|0) die "unerwarteter Besitzer von $thome" ;; esac
bridge="$top/bridge/$name"
mkdir -p "$bridge" && chown 0:0 "$top/bridge" && chmod 711 "$top/bridge" \
    && chown "$tuid:$uid" "$bridge" && chmod 2770 "$bridge" || die "bridge/$name ließ sich nicht anlegen"
stage="$top/stage"
mkdir -p "$stage" && chown "$tuid:$tuid" "$stage" && chmod 700 "$stage" || die "stage ließ sich nicht anlegen"
label=$(stat -c %C "$thome/.rootbridge" 2>/dev/null)
case $label in ''|'?'|'(null)') ;; *) chcon "$label" "$top" "$top/bridge" "$bridge" "$stage" || echo "Warnung: das Etikett von $bridge ließ sich nicht setzen" >&2 ;; esac

# sound: a copy of the recorded voice for each agent that reads aloud, that only root and the group of that agent's own number
# can read. The guest gets it bound in over a file that root makes in the guest for it; nothing in the home of an agent is
# touched. (Sound itself goes through the playback-only inputs of PulseAudio, rootbridge-speak-play: no cookie.)
# copy_audio <source> <name> <max bytes> <group>: when the source is an ordinary file (every folder up to the home of Termux or
# the template a real one) and not too big, it becomes $top/audio/<name>, owned by root and that group (640), if it differs
copy_audio() {
    p=${1%/*}
    while [ "$p" != "$thome" ] && [ "$p" != "$tpl" ]; do
        [ -d "$p" ] && [ ! -L "$p" ] || return 1
        p=${p%/*}
        [ -n "$p" ] || return 1
    done
    [ -f "$1" ] && [ ! -L "$1" ] && [ "$(stat -c %s "$1")" -le "$3" ] || return 1
    mkdir -p "$top/audio" && chown 0:0 "$top/audio" && chmod 755 "$top/audio" || die "audio ließ sich nicht anlegen"
    if cmp -s "$1" "$top/audio/$2" && [ "$(stat -c %a "$top/audio/$2")" = 640 ]; then return 0; fi
    rm -f "$top/audio/$2.new"
    cp "$1" "$top/audio/$2.new" && chown "0:$4" "$top/audio/$2.new" && chmod 640 "$top/audio/$2.new" \
        && mv -f "$top/audio/$2.new" "$top/audio/$2" || die "$2 ließ sich nicht kopieren"
}
# mount_point <path in the guest>: the file the guest gets a sound file bound over (real folders only, in the copy of root's)
mount_point() {
    p=$top/guest; rest=${1#/}
    while [ "${rest#*/}" != "$rest" ]; do
        p=$p/${rest%%/*}; rest=${rest#*/}
        [ ! -L "$p" ] || return 1
        [ -d "$p" ] || ( umask 022; mkdir "$p" ) || return 1      # the agent has to be able to walk through it
    done
    p=$p/$rest
    [ ! -L "$p" ] || return 1
    [ -e "$p" ] || : > "$p"
}
tpl="$top/guest/root"
audio_out=
# only the agents that read aloud (claude, codex) get anything: opencode none, so it cannot record what the others say
case $name in claude|codex) ;; *) audio=0 ;; esac
if [ "$audio" = 1 ]; then
    case $name in claude|codex)
        # the voice only in the group of that agent alone (its own number): the group that all agents share must not read it
        if copy_audio "$tpl/.local/share/rootbridge/voice.wav" "voice-$name.wav" 100000000 "$uid" \
                && mount_point /usr/local/share/rootbridge-voice/voice.wav; then
            audio_out="$audio_out voice"
        fi ;;
    esac
fi
# the program that plays for the guest (rootbridge-speak-play): the guest is a copy from `rootbridge separation setup`; one made
# before this program existed does not have it, and then the agent gets no sound until setup is run again
case $name in claude|codex) [ "$audio" = 1 ] && [ -x "$top/guest/usr/local/bin/rootbridge-speak-play" ] && audio_out="$audio_out play" ;; esac
# the microphone (/voice of Claude Code): only Claude gets the cookie of PulseAudio, a copy of its own that only its group reads and that
# is bound over the placeholder of the Termux cookie in the guest. With it Claude can record whenever it likes, and play and control
# streams; the other agents get none (SECURITY.md).
if [ "$mic" = 1 ] && [ "$name" = claude ] \
        && copy_audio "$thome/.config/pulse/cookie" "cookie-$name" 4096 "$uid" \
        && mount_point /data/data/com.termux/files/home/.config/pulse/cookie; then
    audio_out="$audio_out mic"
fi
# what is not handed over any more goes
case " $audio_out " in *" voice "*) ;; *) rm -f "$top/audio/voice-$name.wav" ;; esac
case " $audio_out " in *" mic "*) ;; *) rm -f "$top/audio/cookie-$name" ;; esac

# the shared storage: Android opens it to the number of an app that holds the permission. It can be taken away in the settings of
# Android; an app of an earlier version does not ask for it. Without it the session starts without the folder.
storage=0
if dumpsys package "$apps.$name" </dev/null 2>/dev/null | grep -q 'android\.permission\.WRITE_EXTERNAL_STORAGE: granted=true'; then storage=1; fi

echo "storage=$storage"
echo "reviewers=$reviewers"
echo "audio=${audio_out# }"
echo "uid=$uid"
