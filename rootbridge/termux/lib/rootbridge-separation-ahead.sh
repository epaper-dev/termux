# shellcheck shell=sh disable=SC2154,SC2034  # new, saved, kept, failed, stamp: of rootbridge-merge.sh; shown: for it
# rootbridge-separation-ahead.sh - the way ahead: what was made in the shared guest goes into the home and the work folder of one separated agent.
# `rootbridge separation on` runs it for each agent, behind the text of rootbridge-merge.sh: with root as Android root (the values on stdin, only
# Android's own tools), without root in the guest of its app (the first four as arguments). rootbridge-app-export.sh brought the files before, as the
# parts data and work: with root into a folder of Termux, without into .rootbridge-hinweg of the home, which goes at the end.
#   1 the agent   2 its home   3 its work folder   4 the work folder: replace (the one of the shared guest takes its place) or none
#   5 the folder with the parts   6 a folder for the own files of this run   7 the owner of the files, "<uid>:<gid>"
# The newer file counts; what it replaces is kept in <home>/.rootbridge-vor-hinweg/<time>/. Nothing is deleted, no link is followed. No session may run.
umask 077
# "work whole": it failed, and the work folder is as before (a run that was killed does not say so: rootbridge then does the replacing again)
whole=1
die() { echo "$*" >&2; [ "$whole" = 0 ] || echo "work whole"; exit 1; }
if [ $# -eq 0 ]; then
    [ ! -d /system/bin ] || PATH=/system/bin:/system/xbin   # on Android its own tools only (elsewhere: the tests)
    export PATH
    { read -r name && read -r home && read -r work && read -r workaction && read -r parts && read -r lists && read -r owner; } || die "Eingabe unvollständig"
    own=""
    [ -d "$home" ] && [ "$(stat -c %u "$home")" = "${owner%%:*}" ] || die "Das Home von $name fehlt oder gehört nicht zu seiner App: nichts geändert"
else
    name=$1; home=$2; work=$3; workaction=$4
    own="$home/.rootbridge-hinweg"; parts=$own; lists=$own; owner="$(id -u):$(id -g)"
fi
case $name in ''|*[!a-z]*) die "unerwarteter Name" ;; esac
case $owner in *[!0-9:]*|''|:*|*:|*:*:*) die "unerwarteter Besitzer" ;; esac
[ -d "$home" ] && [ ! -L "$home" ] && [ -d "$parts/data" ] || die "Das Home von $name ist nicht da: nichts geändert"

# move_all <from> <to>: all that is in a folder
move_all() {
    for e in "$1"/* "$1"/.[!.]* "$1"/..?*; do
        [ -e "$e" ] || [ -L "$e" ] || continue
        mv "$e" "$2/" || return 1
    done
}

near=""
trap '[ -z "$own" ] || rm -rf "$own"' EXIT
case $home in
    */guest/root)   # the copy, for an agent that never ran separated: its first start takes this folder along into its home
        merge_start "$home" ".rootbridge-vor-hinweg-$name" "$lists"; shown="/root/.rootbridge-vor-hinweg/$stamp" ;;
    *) merge_start "$home" .rootbridge-vor-hinweg "$lists" ;;
esac
trap 'merge_clean; [ -z "$near" ] || rm -rf "$near"; [ -z "$own" ] || rm -rf "$own"' EXIT
if [ "$workaction" = replace ]; then
    # a copy next to its place first: a long copy that is cut off leaves the work folder as it was
    [ -d "$work" ] && [ ! -L "$work" ] && [ -d "$parts/work" ] || { merge_end; die "Der Arbeitsordner von $name ist nicht da: nichts geändert"; }
    near=$(mktemp -d "$home/.work-hinweg.XXXXXX") && mkdir "$near/new" "$near/half" && cp -a "$parts/work/." "$near/new/" && chown -hR "$owner" "$near" \
        || { merge_end; die "Der Arbeitsordner ließ sich nicht kopieren: nichts geändert"; }
fi
# the login of GitHub without an SSH key: gh then clones over https (as in rootbridge-agent-home.sh). In what comes, before the merge: a file of the
# agent that is newer stays as it is
f="$parts/data/.config/gh/hosts.yml"
if [ "$name" != claude ] && [ -f "$f" ] && [ ! -L "$f" ] && [ "$(readlink -f "$f")" = "$(readlink -f "$parts/data")/.config/gh/hosts.yml" ] \
        && ! grep -rqs 'PRIVATE KEY' "$home/.ssh" && grep -q '^[[:space:]]*git_protocol:[[:space:]]*ssh[[:space:]]*$' "$f"; then
    t=$(mktemp "$f.XXXXXX") && sed 's/^\([[:space:]]*git_protocol:[[:space:]]*\)ssh[[:space:]]*$/\1https/' "$f" > "$t" && touch -r "$f" "$t" \
        && mv -f "$t" "$f" || { rm -f "$t"; failed=1; }
fi
# the reviewer OpenCode of Claude: in a home of its own its folders have the usual names (/root of the copy keeps them apart: the first start does this)
case $name$home in
    claude*/guest/root) ;;
    claude*)
        for f in .config .local/share .local/state; do
            from="$parts/data/$f/claude-reviewer"
            [ -d "$from/opencode" ] && [ "$(readlink -f "$from/opencode")" = "$(readlink -f "$parts/data")/$f/claude-reviewer/opencode" ] || continue
            mv "$from/opencode" "$parts/data/$f/opencode" && rmdir "$from" || failed=1
        done ;;
esac
merge "$parts/data" "$home"
[ "$failed" = 0 ] || { merge_end; die "Nicht alles ließ sich in das Home von $name bringen (die Zeilen oben): nichts ist verloren. Noch einmal versuchen"; }
# the work folder last: the old content into the backup, the new one in its place (the folder itself stays: in the app it is a place of its own)
if [ -n "$near" ]; then
    mkdir "$bak/work" || { merge_end; die "Die Sicherung des Arbeitsordners ließ sich nicht anlegen: nichts geändert"; }
    whole=0
    if ! move_all "$work" "$bak/work"; then
        move_all "$bak/work" "$work" && whole=1; rmdir "$bak/work"; merge_end
        die "Der Arbeitsordner ließ sich nicht in die Sicherung bringen"
    fi
    if ! move_all "$near/new" "$work"; then
        move_all "$work" "$near/half" && move_all "$bak/work" "$work" && whole=1; rmdir "$bak/work"; merge_end
        die "Der neue Arbeitsordner ließ sich nicht an seinen Platz bringen"
    fi
    rmdir "$bak/work" 2>/dev/null   # nothing was in it
    echo "$name: Der Arbeitsordner ist der aus dem gemeinsamen Gast."
fi
merge_end
echo "$name: $(merge_count "$new") Dateien übernommen, $(merge_count "$saved") ältere gesichert$kept"
