# shellcheck shell=sh
# rootbridge-protect.sh - the protected files of the guest of the separation: the hooks, their settings, the programs of the
# guest scripts and what the user added (rootbridge protect add). It runs as Android root: `rootbridge protect` hands this text
# to `su -c`. Only Android's own tools (toybox), never programs of Termux.
#
# stdin: the folder of the separation, the action, then one path of the guest per line (the list of the user)
#   on      each protected file: owner root, no write for group and others, and the immutable flag (chattr +i: even root cannot
#           change, rename or delete it until the flag is taken off); each folder above it: owner root, no write for group and
#           others; a folder that is in the list itself (not one that only lies above a file: /usr/local/bin is shared with other
#           programs) gets the flag too, so that it cannot be renamed, and nothing can be put into it or taken out
#   off     takes the flag off (for an update of the guest copy: rootbridge protect off, update, rootbridge protect on)
#   drop:<path>  takes the flag off the files and folders of one path that nothing in the list protects any more (the list on
#           stdin is the one WITHOUT that path); everything else keeps its flag, whatever the state of the protection is
#   list    prints the protected files (the paths in the guest), one per line
#   status  prints "protected=<n> immutable=<m>" and the files that are not immutable
# A folder in the list stands for every ordinary file below it (links are never followed or counted). A path that is not there is
# skipped. Where the file system does not take the immutable flag, owner and modes still protect (an agent has no root in the
# guest): `on` then says so.
[ ! -d /system/bin ] || PATH=/system/bin:/system/xbin   # on Android its own tools only (elsewhere: the tests)
export PATH
umask 077

die() { echo "$*" >&2; exit 1; }
plain_path() { case $1 in ''|*..*|*[!A-Za-z0-9._/-]*) return 1 ;; /*) return 0 ;; *) return 1 ;; esac; }

{ read -r top && read -r action; } || die "Eingabe unvollständig"
plain_path "$top" || die "unerwarteter Pfad"
drop=""
case $action in
    on|off|list|status) ;;
    drop:/*) drop=${action#drop:}; action=drop; plain_path "$drop" || die "unerwarteter Pfad: $drop" ;;
    *) die "unbekannte Aktion: $action" ;;
esac
extra=""
while IFS= read -r p || [ -n "$p" ]; do
    [ -n "$p" ] || continue
    plain_path "$p" || die "unerwarteter Pfad in der Liste: $p"
    # a session sees its own folders there (home, work folder, exchange folder, state, /dev, /proc, /sys), not the copy of the guest
    case $p in /root|/root/*|/dev|/dev/*|/proc|/proc/*|/sys|/sys/*|/var/lib/termux-rootbridge|/var/lib/termux-rootbridge/*) die "Pfad in einem eingebundenen Ordner: $p" ;; esac
    extra="$extra $p"
done

# what is protected without being asked (paths in the guest); install-guest.sh puts these there
builtin="/etc/claude-code /etc/codex /etc/termux-rootbridge.conf /usr/local/lib/termux-rootbridge
/usr/local/bin/androidsu /usr/local/bin/rootbridge-open /usr/local/bin/rootbridge-apt /usr/local/bin/rootbridge-update
/usr/local/bin/rootbridge-claude /usr/local/bin/rootbridge-codex /usr/local/bin/rootbridge-opencode
/usr/local/bin/rootbridge-speak /usr/local/bin/rootbridge-speak-play /usr/local/bin/rootbridge-ptt-watch"

[ -d "$top" ] && [ ! -L "$top" ] && [ "$(stat -c %u "$top")" = 0 ] || die "$top gehört nicht Root: rootbridge separation setup"
[ -e "$top/.complete" ] && [ -d "$top/guest" ] && [ ! -L "$top/guest" ] || die "Der Gast ist nicht eingerichtet: rootbridge separation setup"
g="$top/guest"

# real_path <path in the guest>: succeeds when every part of the path up to the end is a real folder or file (no link on the way
# that would send root out of the guest)
real_path() {
    q=$g; rest=${1#/}
    while [ -n "$rest" ]; do
        c=${rest%%/*}
        q=$q/$c
        [ ! -L "$q" ] && [ -e "$q" ] || return 1
        case $rest in */*) rest=${rest#*/} ;; *) rest= ;; esac
    done
}

# files <path in the guest>: its ordinary files, as paths in the guest
files() {
    real_path "$1" || return 0
    if [ -f "$g$1" ]; then echo "$1"
    elif [ -d "$g$1" ]; then find "$g$1" -type f | while IFS= read -r f; do echo "${f#"$g"}"; done
    fi
}
# a name with a space or an odd character cannot go through the lists below: it is said, and left to owner and modes
plain_files() {
    while IFS= read -r f; do
        if plain_path "$f"; then echo "$f"; else echo "Hinweis: nicht geschützt (ungewöhnlicher Name): $f" >&2; fi
    done
}

# dirs_of <path in the guest>: when it is a folder, itself and every real folder below it (a deeper one could be renamed, and the
# hooks with it), on one line
dirs_of() {
    real_path "$1" && [ -d "$g$1" ] || return 0
    find "$g$1" -type d | while IFS= read -r d; do echo "${d#"$g"}"; done | plain_files | sort -u | tr '\n' ' '
}

all=""; pdirs=""
for item in $(echo $builtin) $extra; do
    all="$all
$(files "$item" | plain_files)"
    pdirs="$pdirs $(dirs_of "$item")"
done
all=$(printf '%s\n' "$all" | sort -u | sed '/^$/d')

if [ "$action" = list ]; then printf '%s\n' "$all"; exit 0; fi

# immutable <path>: the flag is set (the fifth character of lsattr is not enough on every system: look for the i among the flags)
immutable() { lsattr -d "$g$1" 2>/dev/null | { read -r flags _; case $flags in *i*) exit 0 ;; *) exit 1 ;; esac; }; }

total=0
for f in $all $pdirs; do total=$((total + 1)); done

case $action in
drop)
    keep=" $(echo $all $pdirs) "
    gone=0; left=0
    for f in $(dirs_of "$drop") $(files "$drop" | plain_files); do
        case $keep in *" $f "*) continue ;; esac
        chattr -i "$g$f" 2>/dev/null
        if immutable "$f"; then left=$((left + 1)); echo "noch unveränderbar: $f" >&2; else gone=$((gone + 1)); fi
    done
    echo "released=$gone"
    [ "$left" -eq 0 ] || die "Bei $left Dateien ließ sich die Markierung nicht entfernen"
    ;;
status)
    set_n=0
    for f in $all $pdirs; do
        if immutable "$f"; then set_n=$((set_n + 1)); else echo "nicht unveränderbar: $f"; fi
    done
    echo "protected=$total immutable=$set_n"
    ;;
off)
    set_n=0
    for f in $pdirs $all; do
        chattr -i "$g$f" 2>/dev/null
        if immutable "$f"; then set_n=$((set_n + 1)); echo "noch unveränderbar: $f" >&2; fi
    done
    echo "protected=$total immutable=$set_n"
    [ "$set_n" -eq 0 ] || die "Bei $set_n Dateien ließ sich die Markierung nicht entfernen"
    ;;
on)
    # the folders of the list give way first (they may have the flag from an earlier run: no owner or mode change goes through it)
    for d in $pdirs; do chattr -i "$g$d" 2>/dev/null; done
    # the folders above (nobody but root may rename a file by changing the folder), then each file
    { echo "$all"; for d in $pdirs; do echo "$d/x"; done; } | while IFS= read -r f; do
        [ -n "$f" ] || continue
        d=${f%/*}
        while [ -n "$d" ]; do echo "$d"; d=${d%/*}; done
    done | sort -u > "$top/.protect-dirs"
    while IFS= read -r d; do
        [ -n "$d" ] && [ -d "$g$d" ] && [ ! -L "$g$d" ] || continue
        chown 0:0 "$g$d" && chmod go-w "$g$d" || die "$d ließ sich nicht schützen"
    done < "$top/.protect-dirs"
    rm -f "$top/.protect-dirs"
    set_n=0
    for f in $all; do
        [ -f "$g$f" ] && [ ! -L "$g$f" ] || continue
        chattr -i "$g$f" 2>/dev/null
        chown 0:0 "$g$f" && chmod go-w "$g$f" || die "$f ließ sich nicht schützen"
        if chattr +i "$g$f" 2>/dev/null && immutable "$f"; then set_n=$((set_n + 1)); fi
    done
    # the folders of the list last: with the flag nothing can be put into them or taken out
    for d in $pdirs; do
        if chattr +i "$g$d" 2>/dev/null && immutable "$d"; then set_n=$((set_n + 1)); fi
    done
    echo "protected=$total immutable=$set_n"
    [ "$set_n" -eq "$total" ] || echo "Hinweis: nicht alle Dateien ließen sich unveränderbar markieren (chattr +i); Besitzer Root und die Rechte schützen sie trotzdem"
    ;;
esac
