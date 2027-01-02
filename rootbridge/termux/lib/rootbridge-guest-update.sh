# shellcheck shell=sh
# rootbridge-guest-update.sh - updates the copy of the guest of the separation. It runs as Android root: `rootbridge update` hands
# this text to `su -c`. Only Android's own tools (toybox), never programs of Termux.
#
# stdin: the folder of the separation, the shared guest (rootfs of proot-distro, where install.sh puts the new programs), the folder
# of the processes (/proc), the action, then (for sync) the lines of guest-sync.list
#   sync   the programs, hooks and settings of the list come from the shared guest into the copy: each file is made beside its place
#          and renamed into it, owned by root, with the modes of the source without write for group and others, and no more read
#          for group and others than a file that is there already had (a private setting stays private); a folder of the list is mirrored. A
#          path with a link on the way, in the shared guest or in the copy, is skipped. The files must not have the immutable flag
#          (rootbridge protect off first, protect on after: rootbridge update does it)
#   apt    rootbridge-apt in the copy, as root, now (its interval of APT_UPGRADE does not hold back a run that is asked for). The
#          maintainer scripts of the packages run as Android root under proot: that is no container. So the guest gets only the
#          devices that apt and dpkg use (null, zero, full, random, urandom, tty) and /proc, no /sys and no other part of /dev
#          (`rootbridge update apt` asks first)
# No session may run: root sees them all (Termux does not see the processes of the apps of the agents).
[ ! -d /system/bin ] || PATH=/system/bin:/system/xbin   # on Android its own tools only (elsewhere: the tests)
export PATH
umask 077

die() { echo "$*" >&2; exit 1; }
plain_path() { case $1 in ''|*..*|*[!A-Za-z0-9._/-]*) return 1 ;; /*) return 0 ;; *) return 1 ;; esac; }

{ read -r top && read -r src && read -r procdir && read -r action; } || die "Eingabe unvollständig"
plain_path "$top" && plain_path "$src" && plain_path "$procdir" || die "unerwarteter Pfad"
case $action in sync|apt) ;; *) die "unbekannte Aktion: $action" ;; esac
[ -d "$top" ] && [ ! -L "$top" ] && [ "$(stat -c %u "$top")" = 0 ] || die "$top gehört nicht Root: rootbridge separation setup"
[ -e "$top/.complete" ] && [ -d "$top/guest" ] && [ ! -L "$top/guest" ] || die "Der Gast ist nicht eingerichtet: rootbridge separation setup"
[ -d "$src" ] || die "Der gemeinsame Gast fehlt: $src"
g="$top/guest"
for c in "$procdir"/[0-9]*/comm; do
    [ -r "$c" ] || continue
    read -r n < "$c" || continue
    [ "$n" != proot ] || die "Es laufen noch Sitzungen im Gast: rootbridge stop, dann alle Fenster schließen"
done

# after an update that is asked for, the next start looks for new plugins at once (rootbridge-update)
rm -f "$top"/state/*/plugin-update-last-success

if [ "$action" = apt ]; then
    mkdir -p "$top/tmp/apt" || die "tmp/apt ließ sich nicht anlegen"
    rm -f "$g/var/lib/termux-rootbridge/apt-last-success"      # a run that is asked for is not held back by the interval
    cmd="umask 022 && LD_LIBRARY_PATH=$top/bin PROOT_LOADER=$top/bin/loader PROOT_TMP_DIR=$top/tmp/apt $top/bin/proot -0 -L --kill-on-exit"
    cmd="$cmd -r $g -b /dev/null -b /dev/zero -b /dev/full -b /dev/random -b /dev/urandom -b /dev/tty -b /proc/self/fd:/dev/fd -b /proc/self/fd/0:/dev/stdin -b /proc/self/fd/1:/dev/stdout -b /proc/self/fd/2:/dev/stderr -b /proc"
    cmd="$cmd -w /root /usr/bin/env -i HOME=/root USER=root LOGNAME=root LANG=C.UTF-8 TERM=dumb TMPDIR=/tmp"
    cmd="$cmd PATH=/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin /usr/local/bin/rootbridge-apt"
    [ -x "$g/usr/local/bin/rootbridge-apt" ] || die "rootbridge-apt fehlt im Gast: rootbridge update guest"
    sh -c "$cmd" < /dev/null
    exit $?
fi

# real_in <root> <path>: every part of the path below the root is a real folder or file (no link that would send root elsewhere)
real_in() {
    q=$1; rest=${2#/}
    while [ -n "$rest" ]; do
        c=${rest%%/*}
        q=$q/$c
        [ ! -L "$q" ] && [ -e "$q" ] || return 1
        case $rest in */*) rest=${rest#*/} ;; *) rest= ;; esac
    done
}
# dest_dir <path of a folder in the copy>: made when it is not there, real folders only, owned by root
dest_dir() {
    q=$g; rest=${1#/}
    while [ -n "$rest" ]; do
        c=${rest%%/*}
        q=$q/$c
        [ ! -L "$q" ] || return 1
        if [ ! -d "$q" ]; then mkdir "$q" && chown 0:0 "$q" && chmod 755 "$q" || return 1; fi
        case $rest in */*) rest=${rest#*/} ;; *) rest= ;; esac
    done
}
# oct2dec <octal digits>: the number, in decimal (a literal with a leading 0 is octal in one shell and decimal in another: mksh, the
# shell of Android, takes it as decimal, so the arithmetic below only ever has decimal numbers, 493 = 0755 and 36 = 044)
oct2dec() {
    v=0; s=$1
    while [ -n "$s" ]; do d=${s%"${s#?}"}; s=${s#?}; v=$((v * 8 + d)); done
    echo "$v"
}
# put_file <path in the guest>: the file of the shared guest into the copy
put_file() {
    real_in "$src" "$1" && [ -f "$src$1" ] || return 0
    dest_dir "${1%/*}" || die "Der Ordner von $1 ließ sich nicht anlegen"
    [ ! -L "$g$1" ] || die "$1 ist im Gast ein Link"
    t=$(mktemp "$g$1.XXXXXX") || die "$1 ließ sich nicht anlegen (rootbridge protect off?)"
    sm=$(stat -c %a "$src$1") && case $sm in ''|*[!0-7]*) false ;; esac || die "Die Rechte von $1 ließen sich nicht lesen"
    mode=$(( $(oct2dec "$sm") & 493 ))
    if [ -f "$g$1" ] && [ ! -L "$g$1" ]; then
        dm=$(stat -c %a "$g$1") && case $dm in ''|*[!0-7]*) false ;; esac || die "Die Rechte von $1 im Gast ließen sich nicht lesen"
        mode=$(( mode & ~(36 & ~$(oct2dec "$dm")) ))
    fi
    if cp "$src$1" "$t" && chown 0:0 "$t" && chmod "$(printf '%o' "$mode")" "$t" && mv -f "$t" "$g$1"; then
        n=$((n + 1))
    else
        rm -f "$t"; die "$1 ließ sich nicht kopieren (rootbridge protect off?)"
    fi
}

# inventory <root> <folder> <file>: the ordinary files below the folder, as paths in the guest, in <file>; fails when it is not whole
inventory() {
    find "$1$2" -type f > "$3.raw" || { rm -f "$3.raw" "$3"; return 1; }
    while IFS= read -r f; do echo "${f#"$1"}"; done < "$3.raw" > "$3" || { rm -f "$3.raw" "$3"; return 1; }
    rm -f "$3.raw"
}

n=0; gone=0
while IFS= read -r p || [ -n "$p" ]; do
    case $p in ''|'#'*) continue ;; esac
    plain_path "$p" || die "unerwarteter Pfad in der Liste: $p"
    case $p in
        */)
            d=${p%/}
            real_in "$src" "$d" && [ -d "$src$d" ] || continue
            # the files of the shared guest come over; what the copy has and the shared guest not any more goes, but only when both lists
            # were made whole (a list that was cut short would take files away that belong there)
            inventory "$src" "$d" "$top/.update-files" || die "Die Dateien von $d im gemeinsamen Gast ließen sich nicht auflisten"
            while IFS= read -r f; do plain_path "$f" && put_file "$f"; done < "$top/.update-files"
            if real_in "$g" "$d" && [ -d "$g$d" ]; then
                inventory "$g" "$d" "$top/.update-copy" || die "Die Dateien von $d in der Kopie ließen sich nicht auflisten"
                while IFS= read -r f; do
                    plain_path "$f" || continue
                    grep -qxF -- "$f" "$top/.update-files"
                    case $? in 0) continue ;; 1) ;; *) die "Der Vergleich der Dateien von $d ist fehlgeschlagen" ;; esac
                    rm -f "$g$f" && gone=$((gone + 1)) || die "$f ließ sich nicht entfernen"
                done < "$top/.update-copy"
            fi
            rm -f "$top/.update-files" "$top/.update-copy" ;;
        *) put_file "$p" ;;
    esac
done
echo "sync: $n Dateien kopiert, $gone entfernt"
