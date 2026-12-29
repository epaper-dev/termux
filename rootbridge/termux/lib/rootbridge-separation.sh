# shellcheck shell=sh
# rootbridge-separation.sh - moves the guest to the place where the agents run, each under the user number of its own app. It
# runs as Android root: `rootbridge separation setup` hands this text to `su -c`. Only Android's own tools (toybox), never
# programs of Termux, apart from the files that are copied.
#
# stdin: the folder of the separation, the folder of the guest (rootfs of proot-distro), the prefix of Termux, the name of
# the apps (<name>.claude, ...), the agents (words in one line), the folder of the
# processes (/proc), 1 when the agents run in the copy already (0: not yet, or not any more)
# What is there afterwards, in the folder of the separation (root:root 711, nothing in it belongs to Termux):
#   guest/      a copy of the guest. Root owns all of it, so no agent can change a program, a hook or a setting. proot keeps a
#               hard link (git packs, pip) as a link into /.l2s, written with the path of the shared guest: each becomes a real
#               hard link again. /root is the template of the homes, /root/work is gone from it
#   work/       what was in /root/work, for root alone until the first start of Claude hands it over (rootbridge-agent-start.sh)
#   home/<a>/   the home of agent <a>: the user number of its app owns it, nobody else can enter
#   bin/        proot, its loader and the libraries that proot needs; the prefix of Termux is closed to other user numbers
#   agents      one line per agent: name and user number
# The shared guest stays where it is. Run again, it copies nothing a second time: it adds the homes of apps installed since and
# refreshes bin/.
[ ! -d /system/bin ] || PATH=/system/bin:/system/xbin   # on Android its own tools only (elsewhere: the tests)
export PATH
umask 077
reserve_kb=3000000      # that much stays free on /data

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

{ read -r top && read -r src && read -r prefix && read -r apps && read -r agents && read -r procdir && read -r active; } \
    || die "Eingabe unvollständig"
plain_path "$top" && plain_path "$src" && plain_path "$prefix" && plain_path "$procdir" || die "unerwarteter Pfad"
case $apps in ''|*[!A-Za-z0-9.]*) die "unerwarteter Name der Apps" ;; esac
case $agents in ''|*[!a-z\ ]*) die "unerwarteter Name eines Agenten" ;; esac
case $active in 0|1) ;; *) die "unerwartete Angabe zur Trennung" ;; esac
# no session may run, in the shared guest or in the new one: root sees them all (Termux does not see the processes of the apps
# of the agents), and the folder gets mode 700 below
for c in "$procdir"/[0-9]*/comm; do
    [ -r "$c" ] || continue
    read -r n < "$c" || continue
    [ "$n" != proot ] || die "Es laufen noch Sitzungen im Gast: rootbridge stop, dann alle Fenster schließen"
done
case $src in "$prefix"/*) ;; *) die "Der Gast liegt nicht im Termux-Ordner: $src" ;; esac
[ -d "$src" ] || die "Gast nicht gefunden: $src"
[ -x "$prefix/bin/proot" ] || die "proot fehlt: $prefix/bin/proot"
# the work folder of the separation is /root/work; another one in the config of the guest would be left behind in the template
if [ -d "$src/etc" ] && [ ! -L "$src/etc" ] && [ -f "$src/etc/termux-rootbridge.conf" ] && [ ! -L "$src/etc/termux-rootbridge.conf" ]; then
    while IFS= read -r line || [ -n "$line" ]; do
        case $line in WORKDIR=*) wd=${line#WORKDIR=}; wd=${wd#\"}; wd=${wd%\"}; [ "$wd" = /root/work ] || die "Der Arbeitsordner des Gastes ist $wd: die Trennung kennt nur /root/work" ;; esac
    done < "$src/etc/termux-rootbridge.conf"
fi

# the user numbers of the apps; an app that is not installed yet is skipped
found=""
for name in $agents; do
    uid=$(pm list packages -U "$apps.$name" </dev/null 2>/dev/null | sed -n "s/^package:$apps\.$name uid:\([0-9]*\).*/\1/p" | head -n 1)
    case $uid in ''|*[!0-9]*) echo "$name: App nicht installiert (rootbridge agents-install), übersprungen" ;; *) found="$found $name:$uid" ;; esac
done
[ -n "$found" ] || die "Keine App der Agenten ist installiert: rootbridge agents-install"
# an app that was installed again may have another number: what the agent has made (home, work folder) belongs to the old one and
# is closed to the new one, and chown over it would also follow what the agent put there. So this stops, before anything changes.
for entry in $found; do
    name=${entry%%:*}; uid=${entry##*:}
    [ -f "$top/agents" ] && [ ! -L "$top/agents" ] || continue
    old=$(sed -n "s/^$name \([0-9][0-9]*\)$/\1/p" "$top/agents" | head -n 1)
    [ -z "$old" ] || [ "$old" = "$uid" ] \
        || die "Die App $name hat jetzt die Nummer $uid, die Dateien des Agenten gehören der Nummer $old: nichts geändert. Die Dateien übertragen: rootbridge agents-renew $name"
    # the same for a number that Android gave to another agent after the app of the first was removed: the records of agents
    # without an app stay in agents (below), so that the number of their files is not forgotten
    owner=$(sed -n "s/^\([a-z][a-z]*\) $uid$/\1/p" "$top/agents" | head -n 1)
    [ -z "$owner" ] || [ "$owner" = "$name" ] \
        || die "Die App $name hat die Nummer $uid, unter der die Dateien von $owner liegen: nichts geändert. Erst die Dateien von $owner als Root sichern oder entfernen"
done

# nobody but root gets in while the folder is built
# (agents that run in an active copy keep the way to it: a run that fails must not shut them out, and neither does a run that
# refuses a finished copy that is not active: rootbridge separation on uses it again)
echo "Beginne in $top"   # rootbridge reads this: from here a copy may exist (and its note stays), before it nothing was made
mkdir -p "$top" && chown 0:0 "$top" && { [ "$active" = 1 ] || [ -e "$top/.complete" ] || chmod 700 "$top"; } || die "$top ließ sich nicht anlegen"
g="$top/guest.part"

# A copy is as old as the stop of the guest that it was made from: whoever worked in the shared guest since is not in it. So a copy
# is only ever activated in the run that made it. One that this script began and did not finish (.building is there) and that is
# not active was never used: it is made again.
# Any other that is not active (it was switched off, or an earlier version only copied) would roll the work back, and the work
# folders of the agents may hold work of their own: it is not touched, and nothing is activated.
if [ -d "$top/guest" ] && [ -e "$top/.building" ] && [ "$active" = 0 ]; then
    [ ! -e "$top/workdirs" ] || die "In $top liegt Arbeit der Agenten ohne fertige Kopie: nichts geändert"
    rm -rf "$top/guest" "$top/work" || die "Die unfertige Kopie ließ sich nicht entfernen"
fi
if [ -d "$top/guest" ] && [ "$active" = 0 ]; then
    die "In $top liegt eine fertige Kopie des Gastes, in der die Agenten nicht laufen: sie ist veraltet (der gemeinsame Gast wurde seither benutzt). Zurück in diese Kopie: rootbridge separation on. Zum neuen Anlegen erst rootbridge separation work (holt die Arbeit der Agenten in den gemeinsamen Gast), dann rootbridge separation remove"
fi
if [ ! -d "$top/guest" ]; then
    rm -f "$top/.complete"; : > "$top/.building" || die "Die Markierung ließ sich nicht schreiben"
    rm -rf "$g" "$top/work"          # what an earlier run that was cut off left: it is no part of the free space below
    # the guest, and in the worst case a second copy of everything in the work folder (a file with two names gets its own)
    need=$(du -sk "$src" | cut -f1)
    [ ! -d "$src/root/work" ] || need=$((need + $(du -sk "$src/root/work" | cut -f1)))
    # the fourth column of the last line of df (no awk on a stock Android 11)
    free=$(df -k "$top" | { read -r _; read -r _ _ _ avail _; printf '%s' "$avail"; })
    case $free in ''|*[!0-9]*) die "Der freie Platz auf $top ließ sich nicht lesen" ;; esac
    echo "Gast: $((need / 1024)) MB, frei: $((free / 1024)) MB"
    [ "$free" -gt $((need + reserve_kb)) ] \
        || die "Zu wenig Platz: es fehlen rund $(((need + reserve_kb - free) / 1024 + 1)) MB ($((reserve_kb / 1024)) MB müssen frei bleiben)"
    mkdir "$g" || die "$g ließ sich nicht anlegen"
    # whatever goes wrong from here on, a half built copy does not stay (the disk may be nearly full already)
    trap 'rm -rf "$g" "$top/work" "$top/.l2s-fix.sh" "$top/.work-unshare.sh" "$top/.l2s-ok" "$top"/.paths.*' EXIT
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
    links=$(mktemp "$top/.paths.XXXXXX") || die "Die Liste der Links ließ sich nicht anlegen"
    find "$g" -xdev -path "$g/.l2s" -prune -o -type l -print0 > "$links" \
        && xargs -r -0 -n 200 sh "$fix" "$g" "$top" < "$links" \
        && [ -e "$top/.l2s-ok" ] || die "Nicht alle Links des Gastes ließen sich auflösen (der Name steht oben)"
    rm -f "$fix" "$top/.l2s-ok" "$links"
    rm -rf "$g/.l2s"

    chown -hR 0:0 "$g" || die "Besitzer ließ sich nicht setzen"
    # the old work folder: root alone until an agent takes it over. Root moves and creates here, so /root and
    # /root/work of the copy must be what they seem: a link there would send root to a file of the phone. No chmod -R and no
    # chown through a link: find -type f and -type d never name a link.
    [ -d "$g/root" ] && [ ! -L "$g/root" ] || die "/root im Gast ist kein Ordner"
    [ ! -L "$g/root/work" ] || die "/root/work im Gast ist ein Link"
    if [ -d "$g/root/work" ]; then mv "$g/root/work" "$top/work"; else mkdir "$top/work"; fi
    mkdir "$g/root/work" && chmod 755 "$g/root/work" || die "/root/work im Gast ließ sich nicht anlegen"
    # no file there may be a name of a file of the guest (a hard link: one inode, one set of modes, and the agent that takes the
    # folder over gets other modes than the guest has), so each file that has more than one name gets a copy of its own. A failure stops at once, as above.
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
    each_path f "$top/work" sh "$unshare" "$top" \
        && [ -e "$top/.l2s-ok" ] || die "Eine Datei im Arbeitsordner ließ sich nicht vom Gast lösen (der Name steht oben)"
    rm -f "$unshare" "$top/.l2s-ok"
    chown -hR 0:0 "$top/work" \
        && each_path f "$top/work" chmod go-rwx && each_path d "$top/work" chmod u=rwx,go=,g-s \
        || die "Der Arbeitsordner ließ sich nicht herrichten"
    mv "$g" "$top/guest" || die "Der Gast ließ sich nicht an seinen Platz legen"
    trap - EXIT
fi

# a work folder that nobody has taken over yet is for root alone (an earlier run left it open to the group)
if [ -d "$top/work" ] && [ ! -L "$top/work" ]; then
    chown -hR 0:0 "$top/work" && each_path f "$top/work" chmod go-rwx \
        && each_path d "$top/work" chmod u=rwx,go=,g-s || die "Der Arbeitsordner ließ sich nicht schließen"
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
# an agent whose app is gone keeps its record: its home and work folder stay, owned by its number
if [ -f "$top/agents" ] && [ ! -L "$top/agents" ]; then
    while read -r name uid; do
        case $name:$uid in *[!a-z0-9:]*|:*|*:) continue ;; esac
        case " $found " in *" $name:"*) ;; *) echo "$name $uid" >> "$top/agents.new" ;; esac
    done < "$top/agents"
fi
chmod 644 "$top/agents.new" && mv "$top/agents.new" "$top/agents"

# proot and what it loads; the prefix of Termux is closed to another user number
rm -rf "$top/bin.new"; mkdir "$top/bin.new" || die "bin ließ sich nicht anlegen"
cp "$prefix/bin/proot" "$top/bin.new/proot" && cp "$prefix/libexec/proot/loader" "$top/bin.new/loader" \
    && cp -L "$prefix"/lib/libtalloc.so* "$prefix/lib/libandroid-shmem.so" "$top/bin.new/" \
    || die "proot und seine Bibliotheken ließen sich nicht kopieren"
chown -hR 0:0 "$top/bin.new" && chmod -R a+rX "$top/bin.new" || die "bin ließ sich nicht herrichten"
rm -rf "$top/bin.old"
if [ -d "$top/bin" ]; then mv "$top/bin" "$top/bin.old" || die "bin ließ sich nicht beiseite legen"; fi
mv "$top/bin.new" "$top/bin" || { [ ! -d "$top/bin.old" ] || mv "$top/bin.old" "$top/bin"; die "bin ließ sich nicht an seinen Platz legen"; }
rm -rf "$top/bin.old"

chmod 711 "$top" || die "$top ließ sich nicht öffnen"
: > "$top/.complete" && rm -f "$top/.building" || die "Die Fertig-Markierung ließ sich nicht schreiben"
echo "Fertig: $top"
