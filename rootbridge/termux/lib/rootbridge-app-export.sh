# shellcheck shell=sh disable=SC2154  # paths, data_without: of rootbridge-agent-home.sh
# rootbridge-app-export.sh - writes a part of the guest as a tar to the standard output, for the app of an agent (the separation without
# root); rootbridge separation on takes data and work also with root. rootbridge separation setup runs it inside the shared guest, behind the
# text of rootbridge-agent-home.sh: inside, a hard link of proot is an ordinary file, outside it would be a link into a folder of Termux; an app
# may not make hard links, so each name gets its file.
#   $1  guest: the system without /root (and without what belongs to a session: /tmp, /proc, ...), home: the home of the agent, as the list
#       of rootbridge-agent-home.sh says, work: /root/work for Claude, an empty folder for the others,
#       data: what goes along into a home that is there already (data_paths)
#   $2  the agent
#   $3  the user number of its app, the owner of all files in the tar: up to Android 10 the tar of the phone always sets the owner, and an app
#       may only name itself
# GUEST_ROOT: another folder than / (only for the tests)
umask 077
die() { echo "$*" >&2; exit 1; }
part=$1; name=$2; owner=$3; guest=${GUEST_ROOT:-}; tpl=$guest/root
new=$(mktemp -d "$guest/tmp/rootbridge-home.XXXXXX") || die "Der Zwischenordner ließ sich nicht anlegen"
trap 'rm -rf "${new:?}"' EXIT
pack() { tar --hard-dereference --numeric-owner --owner="$owner" --group="$owner" -cf - "$@"; }

case $part in
    guest)
        # the places for the bindings of proot hold nothing, and Termux may not even be allowed to read them: new ones for the three that
        # every guest has (without ./ in front, the patterns do not match them)
        mkdir -m 755 "$new/dev" "$new/proc" "$new/sys" || die "Der Zwischenordner ließ sich nicht füllen"
        pack --one-file-system --exclude='./root/*' --exclude='./tmp/*' --exclude=./proc --exclude=./sys --exclude=./dev \
            --exclude=./.l2s --exclude=./data --exclude=./sdcard --exclude=./storage -C "$guest/" . -C "$new" dev proc sys ;;
    home)
        read_reviewers
        fill_home
        pack -C "$new" . ;;
    work)
        if [ "$name" = claude ] && [ -d "$tpl/work" ]; then pack -C "$tpl/work" .; else pack --no-recursion -C "$tpl" .; fi ;;
    data)
        data_paths
        set --
        for p in $paths; do
            # every folder on the way must be a real one: a link could point out of /root
            [ -e "$tpl/$p" ] && [ ! -L "$tpl/$p" ] && [ "$(readlink -f "$tpl/$p")" = "$(readlink -f "$tpl")/$p" ] && set -- "$@" "$p"
        done
        # the folder itself is always in it, so that an agent without any data is no error. An option of tar counts for the names after it
        [ $# -eq 0 ] || set -- --recursion "$@"
        set -- --no-recursion . "$@"
        for p in $data_without; do set -- "--exclude=$p" "$@"; done
        pack -C "$tpl" --anchored "$@" ;;
    *) die "unbekannter Teil: $part" ;;
esac
