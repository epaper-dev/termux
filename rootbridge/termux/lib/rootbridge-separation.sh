# shellcheck shell=sh
# rootbridge-separation.sh - moves the guest to the place where the agents run, each under the user number of its own app. It
# runs as Android root: `rootbridge separation setup` hands this text to `su -c`. Only Android's own tools (toybox), never
# programs of Termux, apart from the files that are copied.
#
# stdin: the folder of the separation, the folder of the guest (rootfs of proot-distro), the prefix of Termux, the name of
# the apps (<name>.claude, ...), the group number of the shared work folder, the agents (words in one line)
# What is there afterwards, in the folder of the separation (root:root 711, nothing in it belongs to Termux):
#   guest/      a copy of the guest. Root owns all of it, so no agent can change a program, a hook or a setting. proot keeps a
#               hard link (git packs, pip) as a link into /.l2s, written with the path of the old guest: each becomes a real
#               hard link again. /root is the template of the homes, /root/work is gone from it
#   work/       the shared work folder (root:group, 2770); it takes the place of /root/work, which stays the path
#   home/<a>/   the home of agent <a>: the user number of its app owns it, nobody else can enter
#   bin/        proot, its loader and the libraries that proot needs; the prefix of Termux is closed to other user numbers
#   agents      one line per agent: name and user number
# The old guest stays where it is. Run again, it copies nothing a second time: it adds the homes of apps installed since and
# refreshes bin/.
[ ! -d /system/bin ] || PATH=/system/bin:/system/xbin   # on Android its own tools only (elsewhere: the tests)
export PATH
umask 077
reserve_kb=3000000      # that much stays free on /data

die() { echo "$*" >&2; exit 1; }
plain_path() { case $1 in ''|*..*|*[!A-Za-z0-9._/-]*) return 1 ;; /*) return 0 ;; *) return 1 ;; esac; }

{ read -r top && read -r src && read -r prefix && read -r apps && read -r group && read -r agents; } \
    || die "Eingabe unvollständig"
plain_path "$top" && plain_path "$src" && plain_path "$prefix" || die "unerwarteter Pfad"
case $apps in ''|*[!A-Za-z0-9.]*) die "unerwarteter Name der Apps" ;; esac
case $group in ''|*[!0-9]*) die "unerwartete Gruppennummer" ;; esac
case $agents in ''|*[!a-z\ ]*) die "unerwarteter Name eines Agenten" ;; esac
case $src in "$prefix"/*) ;; *) die "Der Gast liegt nicht im Termux-Ordner: $src" ;; esac
[ -d "$src" ] || die "Gast nicht gefunden: $src"
[ -x "$prefix/bin/proot" ] || die "proot fehlt: $prefix/bin/proot"

# the user numbers of the apps; an app that is not installed yet is skipped
found=""
for name in $agents; do
    uid=$(pm list packages -U "$apps.$name" </dev/null 2>/dev/null | sed -n "s/^package:$apps\.$name uid:\([0-9]*\).*/\1/p" | head -n 1)
    case $uid in ''|*[!0-9]*) echo "$name: App nicht installiert (rootbridge agents-install), übersprungen" ;; *) found="$found $name:$uid" ;; esac
done
[ -n "$found" ] || die "Keine App der Agenten ist installiert: rootbridge agents-install"

# nobody but root gets in while the folder is built
mkdir -p "$top" && chown 0:0 "$top" && chmod 700 "$top" || die "$top ließ sich nicht anlegen"
g="$top/guest.part"

if [ ! -d "$top/guest" ]; then
    rm -rf "$g" "$top/work"          # what an earlier run that was cut off left: it is no part of the free space below
    # the guest, and in the worst case a second copy of everything in the work folder (a file with two names gets its own)
    need=$(du -sk "$src" | cut -f1)
    [ ! -d "$src/root/work" ] || need=$((need + $(du -sk "$src/root/work" | cut -f1)))
    # the fourth column of the last line of df (no awk on a stock Android 11)
    free=$(df -k "$top" | { read -r _; read -r _ _ _ avail _; printf '%s' "$avail"; })
    case $free in ''|*[!0-9]*) die "Der freie Platz auf $top ließ sich nicht lesen" ;; esac
    echo "Gast: $((need / 1024)) MB, frei: $((free / 1024)) MB"
    [ "$free" -gt $((need + reserve_kb)) ] || die "Zu wenig Platz (es müssen $((reserve_kb / 1024)) MB frei bleiben)"
    mkdir "$g" || die "$g ließ sich nicht anlegen"
    # whatever goes wrong from here on, a half built copy does not stay (the disk may be nearly full already)
    trap 'rm -rf "$g" "$top/work" "$top/.l2s-fix.sh" "$top/.work-unshare.sh" "$top/.l2s-ok"' EXIT
    echo "Kopiere den Gast ..."
    cp -a "$src/." "$g/" || die "Kopieren fehlgeschlagen"

    echo "Löse die Hardlink-Nachbildung von proot auf ..."
    # a link in the copy of /.l2s is only followed when that is a folder of the copy, not a link out of it
    [ ! -L "$g/.l2s" ] || die "/.l2s im Gast ist ein Link"
    # find hands each path to the script as one argument (a name with a line break stays one name, and find never goes
    # through a link): a list of lines would let a name name a second path
    fix="$top/.l2s-fix.sh"
    cat > "$fix" <<'FIX'
g=$1; top=$2; shift 2
for link; do
    case $(readlink "$link") in *.l2s.*) ;; *) continue ;; esac
    f=$link; hops=0
    while [ -L "$f" ] && [ "$hops" -lt 4 ]; do        # always the name in the copy of /.l2s, whatever path the link has
        t=$(readlink "$f")
        case $t in *.l2s.*) f="$g/.l2s/${t##*/}" ;; *) break ;; esac
        hops=$((hops + 1))
    done
    # a hard link, as it was meant: no second copy of a pack that many clones share. A failure stops at once (the marker goes
    # away, which needs no free space, and the name goes to the error output)
    if [ -f "$f" ] && [ ! -L "$f" ] && rm -f "$link" && ln "$f" "$link"; then continue; fi
    rm -f "$top/.l2s-ok"; echo "${link#"$g"}" >&2; exit 1
done
FIX
    : > "$top/.l2s-ok"
    find "$g" -xdev -path "$g/.l2s" -prune -o -type l -exec sh "$fix" "$g" "$top" {} + \
        && [ -e "$top/.l2s-ok" ] || die "Nicht alle Links des Gastes ließen sich auflösen (der Name steht oben)"
    rm -f "$fix" "$top/.l2s-ok"
    rm -rf "$g/.l2s"

    chown -hR 0:0 "$g" || die "Besitzer ließ sich nicht setzen"
    # the shared work folder: the group reads and writes, others do not enter. Root moves and creates here, so /root and
    # /root/work of the copy must be what they seem: a link there would send root to a file of the phone. No chmod -R and no
    # chown through a link: find -type f and -type d never name a link.
    [ -d "$g/root" ] && [ ! -L "$g/root" ] || die "/root im Gast ist kein Ordner"
    [ ! -L "$g/root/work" ] || die "/root/work im Gast ist ein Link"
    if [ -d "$g/root/work" ]; then mv "$g/root/work" "$top/work"; else mkdir "$top/work"; fi
    mkdir "$g/root/work" && chmod 755 "$g/root/work" || die "/root/work im Gast ließ sich nicht anlegen"
    # the group may write in work: no file there may be a name of a file of the guest (a hard link: one inode, one set of
    # modes), so each file that has more than one name gets a copy of its own. A failure stops at once, as above.
    unshare="$top/.work-unshare.sh"
    cat > "$unshare" <<'UNSHARE'
top=$1; shift
for f; do
    n=$(stat -c %h "$f") || n=""
    case $n in ''|*[!0-9]*) ;; 1) continue ;; *)
        # a new file next to it (mktemp makes it, a link of that name cannot be followed), then renamed over the old one
        t=$(mktemp "$f.XXXXXX") && cp -p "$f" "$t" && mv -f "$t" "$f" && continue
        rm -f "$t" ;;
    esac
    rm -f "$top/.l2s-ok"; echo "$f" >&2; exit 1
done
UNSHARE
    : > "$top/.l2s-ok"
    find "$top/work" -type f -exec sh "$unshare" "$top" {} + \
        && [ -e "$top/.l2s-ok" ] || die "Eine Datei im Arbeitsordner ließ sich nicht vom Gast lösen (der Name steht oben)"
    rm -f "$unshare" "$top/.l2s-ok"
    chown -hR "0:$group" "$top/work" \
        && find "$top/work" -type f -exec chmod g+rwX,o-rwx {} + && find "$top/work" -type d -exec chmod 2770 {} + \
        || die "Der Arbeitsordner ließ sich nicht herrichten"
    mv "$g" "$top/guest" || die "Der Gast ließ sich nicht an seinen Platz legen"
    trap - EXIT
fi

mkdir -p "$top/home" && chown 0:0 "$top/home" && chmod 711 "$top/home" || die "$top/home ließ sich nicht anlegen"
: > "$top/agents.new"
for entry in $found; do
    name=${entry%%:*}; uid=${entry##*:}
    mkdir -p "$top/home/$name" && chown "$uid:$uid" "$top/home/$name" && chmod 700 "$top/home/$name" \
        || die "Das Home von $name ließ sich nicht anlegen"
    echo "$name $uid" >> "$top/agents.new"
    echo "$name: Benutzernummer $uid, Home $top/home/$name"
done
chmod 644 "$top/agents.new" && mv "$top/agents.new" "$top/agents"

# proot and what it loads; the prefix of Termux is closed to another user number
rm -rf "$top/bin.new"; mkdir "$top/bin.new" || die "bin ließ sich nicht anlegen"
cp "$prefix/bin/proot" "$top/bin.new/proot" && cp "$prefix/libexec/proot/loader" "$top/bin.new/loader" \
    && cp -L "$prefix"/lib/libtalloc.so* "$prefix/lib/libandroid-shmem.so" "$top/bin.new/" \
    || die "proot und seine Bibliotheken ließen sich nicht kopieren"
chown -hR 0:0 "$top/bin.new" && chmod -R a+rX "$top/bin.new" && rm -rf "${top:?}/bin" && mv "$top/bin.new" "$top/bin" \
    || die "bin ließ sich nicht herrichten"

chmod 711 "$top" || die "$top ließ sich nicht öffnen"
echo "Fertig: $top"
