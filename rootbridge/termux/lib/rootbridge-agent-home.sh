# shellcheck shell=sh disable=SC2154,SC2034  # name, guest, tpl and new: set by the caller; data_without: for the caller
# rootbridge-agent-home.sh - what the home of an agent gets from /root of the guest at its first start: the one list for both variants.
# Only functions, no program: with root its text is put before rootbridge-agent-start.sh, without root before what rootbridge separation
# setup runs in the shared guest. The caller defines die and sets
#   name   the agent (claude, codex, opencode)
#   guest  the folder of the guest, tpl its /root (the template), new the folder to fill, which has to be there and empty
# Not all of /root, only the paths of these lists: the GitHub login and the shell settings are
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

# data_paths: sets paths to what goes along into a home that is there already (rootbridge separation on): of the lists above only the data, not the
# programs and not what each home has for itself (SSH keys and settings of git of Codex and OpenCode)
data_paths() {
    case $name in
        claude) paths="$shared .ssh .gitconfig .config/git .config/gh .claude .claude.json .local/state/claude"
            # its reviewer OpenCode, which has folders of its own in the shared guest (rootbridge-separation-ahead.sh puts them in their place)
            paths="$paths .config/claude-reviewer/opencode .local/share/claude-reviewer/opencode .local/state/claude-reviewer/opencode" ;;
        codex) paths="$shared .codex" ;;
        opencode) paths="$shared .config/opencode .local/share/opencode .local/state/opencode" ;;
        *) die "unbekannter Agent: $name" ;;
    esac
}
# below them stays out: Codex's login (above), programs and caches
data_without=".codex/auth.json .codex/packages .claude/paste-cache .claude/shell-snapshots .claude/telemetry .claude/downloads .claude/cache .claude/session-env"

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

# read_reviewers: REVIEWERS of the config of the guest (read as data; codex when it says nothing): who reviews the commits of Claude
read_reviewers() {
    reviewers=codex
    conf="$guest/etc/termux-rootbridge.conf"
    if [ -d "$guest/etc" ] && [ ! -L "$guest/etc" ] && [ -f "$conf" ] && [ ! -L "$conf" ]; then
        while IFS= read -r line || [ -n "$line" ]; do
            case $line in REVIEWERS=*) reviewers=${line#REVIEWERS=} ;; esac
        done < "$conf"
    fi
    case $reviewers in *[!a-z,]*) reviewers="" ;; esac
    reviewers=$(echo "$reviewers" | tr ',' ' ')
}

# home_paths: sets paths to the ones of the lists that the agent gets (after read_reviewers)
home_paths() {
    case $name in
        claude)
            paths="$shared $claude_tool"
            case " $reviewers " in *" codex "*) paths="$paths $codex_review" ;; esac
            case " $reviewers " in *" opencode "*) paths="$paths $opencode_review" ;; esac ;;
        codex) paths="$shared $codex_tool" ;;
        opencode) paths="$shared $opencode_tool" ;;
        *) die "unbekannter Agent: $name" ;;
    esac
}

# fill_home: see above; the owner and the rights are the matter of the caller
fill_home() {
    home_paths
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
    skel="$guest/etc/skel"
    if [ -d "$guest/etc" ] && [ ! -L "$guest/etc" ] && [ -d "$skel" ] && [ ! -L "$skel" ]; then
        for f in .bashrc .profile .bash_logout; do
            if [ -f "$skel/$f" ] && [ ! -L "$skel/$f" ]; then cp "$skel/$f" "$new/$f" || die "$f ließ sich nicht kopieren"; fi
        done
    fi
    # but the one that the agent itself had, from a restored backup
    if [ -f "$tpl/.bashrc-$name" ] && [ ! -L "$tpl/.bashrc-$name" ]; then
        cp "$tpl/.bashrc-$name" "$new/.bashrc" && echo >> "$new/.bashrc" || die ".bashrc ließ sich nicht kopieren"
    fi
    printf '%s\n' 'export PATH="$HOME/.local/bin:$HOME/.opencode/bin:$PATH"' >> "$new/.bashrc" || die ".bashrc ließ sich nicht schreiben"
}
