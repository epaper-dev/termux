# shellcheck shell=sh
# rootbridge-separation-end.sh - the way back from the separation. It runs as Android root: `rootbridge separation off|work|remove`
# hands this text to `su -c`. Only Android's own tools (toybox), never programs of Termux.
#
# stdin: the folder of the separation, the folder of the processes (/proc), the action, then
#   check   nothing more: exit 0 when no session runs (rootbridge separation off, before it takes the agents out of the separation)
#   agents  the name of the apps ("dev.epaper.rootbridge.agent"): the copy has to be finished (.complete); prints the agents whose app
#           still has the number the copy knows (rootbridge separation on, after no session ran)
#   work    the old guest (rootfs of proot-distro) and the owner of Termux ("<uid>:<gid>"): the work folder of each agent (what it
#           made in /root/work) is copied to /root/work-from-<agent> of the old guest, owned by Termux; the shared folder to
#           /root/share-from-separation and the old work that no agent took over yet (work/) to /root/work-from-unclaimed; nothing
#           there is overwritten
#   remove  1 when the work folders may be thrown away with the rest, else 0: the folder of the separation is deleted (the copy of the
#           guest, the homes, the work folders, the exchange folders), after the immutable flag is taken off; a work folder that
#           or the shared folder holds anything stops it unless 1
# No session may run: root sees them all. Nothing here follows a link out of the folder of the separation.
[ ! -d /system/bin ] || PATH=/system/bin:/system/xbin   # on Android its own tools only (elsewhere: the tests)
export PATH
umask 077

die() { echo "$*" >&2; exit 1; }
# empty_dir <folder>: nothing in it (a folder that is not there counts as empty)
empty_dir() { [ ! -d "$1" ] || [ -z "$(ls -A "$1" 2>/dev/null)" ]; }
plain_path() { case $1 in ''|*..*|*[!A-Za-z0-9._/-]*) return 1 ;; /*) return 0 ;; *) return 1 ;; esac; }

{ read -r top && read -r procdir && read -r action; } || die "Eingabe unvollständig"
plain_path "$top" && plain_path "$procdir" || die "unerwarteter Pfad"
case $top in /*/*/*) ;; *) die "unerwarteter Ordner der Trennung: $top" ;; esac
case $action in check|agents|work|remove) ;; *) die "unbekannte Aktion: $action" ;; esac
# nothing there (a setup that was cut off before it made the folder): nothing to do, rootbridge may forget its note
[ -e "$top" ] || [ -L "$top" ] || { echo "$top gibt es nicht: nichts zu tun"; exit 0; }
# the folder is what rootbridge separation setup made: root's, with its marks (nothing else is ever deleted)
[ -d "$top" ] && [ ! -L "$top" ] && [ "$(stat -c %u "$top")" = 0 ] || die "$top gehört nicht Root: nichts getan"
# its marks are .complete or .building (a setup that failed early, before any guest was copied, leaves only that), or the folder is empty
{ [ -f "$top/.complete" ] && [ ! -L "$top/.complete" ]; } || { [ -f "$top/.building" ] && [ ! -L "$top/.building" ]; } || empty_dir "$top" \
    || die "$top ist kein Ordner der Trennung: nichts getan"
for c in "$procdir"/[0-9]*/comm; do
    [ -r "$c" ] || continue
    read -r n < "$c" || continue
    [ "$n" != proot ] || die "Es laufen noch Sitzungen im Gast: rootbridge stop, dann alle Fenster schließen"
done

if [ "$action" = check ]; then echo "check: keine Sitzung läuft"; exit 0; fi
if [ "$action" = agents ]; then
    # the agents of a finished copy that still have their app under the number the copy knows: "<name>: Benutzernummer <uid>", the
    # lines rootbridge writes to its list of the agents
    read -r apps || die "Eingabe unvollständig"
    case $apps in ''|*[!A-Za-z0-9.]*) die "unerwarteter Name der Apps" ;; esac
    { [ -f "$top/.complete" ] && [ ! -L "$top/.complete" ] && [ -d "$top/guest" ] && [ -f "$top/agents" ] && [ ! -L "$top/agents" ]; } \
        || die "In $top liegt keine fertige Kopie: rootbridge separation setup (oder remove, wenn nichts darin gebraucht wird)"
    found=0
    while read -r name uid; do
        case $name in ''|*[!a-z]*) continue ;; esac
        case $uid in ''|*[!0-9]*) continue ;; esac
        now=$(pm list packages -U "$apps.$name" </dev/null 2>/dev/null | sed -n "s/^package:$apps\.$name uid:\([0-9]*\).*/\1/p" | head -n 1)
        if [ "$now" = "$uid" ]; then echo "$name: Benutzernummer $uid"; found=$((found + 1)); else echo "$name: App fehlt oder hat eine andere Nummer, übersprungen"; fi
    done < "$top/agents"
    [ "$found" -gt 0 ] || die "Kein Agent hat seine App unter der Nummer der Kopie: rootbridge agents-install"
    # the way in for the agents (a refused setup of an earlier version left the folder closed: 700)
    chmod 711 "$top" || die "$top ließ sich nicht öffnen"
    exit 0
fi
if [ "$action" = work ]; then
    { read -r src && read -r owner; } || die "Eingabe unvollständig"
    plain_path "$src" || die "unerwarteter Pfad"
    case $owner in *[!0-9:]*|''|:*|*:|*:*:*) die "unerwarteter Besitzer" ;; esac
    [ -d "$src" ] && [ ! -L "$src" ] && [ -d "$src/root" ] && [ ! -L "$src/root" ] || die "Der alte Gast ist nicht da: $src"
    found=0; skipped=0
    # export_dir <folder> <name in the old guest under /root>: a folder with something in it is copied there, if the name is free
    export_dir() {
        [ -d "$1" ] && [ ! -L "$1" ] || return 0
        empty_dir "$1" && return 0
        dest="$src/root/$2"
        if [ -e "$dest" ] || [ -L "$dest" ]; then   # nothing is overwritten; the others still go, and the end of the run says that one did not
            echo "$dest gibt es schon: $1 nicht kopiert (anderen Namen schaffen, dann noch einmal)" >&2
            skipped=$((skipped + 1)); return 0
        fi
        echo "Kopiere $1 nach /root/$2 im alten Gast ..."
        # in a folder of its own (one that this run made: no file that was there is touched), then moved to its name; a link stays a
        # link (cp -a never follows one), and nothing of it is followed by chown -h
        tmpd="$(mktemp -d "$src/root/.separation-export.XXXXXX")" || die "Der Zwischenordner ließ sich nicht anlegen"
        cp -a "$1" "$tmpd/x" && chown -hR "$owner" "$tmpd/x" && mv "$tmpd/x" "$dest" && rmdir "$tmpd" \
            || { rm -rf "$tmpd"; die "$1 ließ sich nicht kopieren"; }
        found=$((found + 1))
    }
    for d in "$top"/workdirs/*; do
        name=${d##*/}
        case $name in ''|*[!a-z]*) continue ;; esac
        export_dir "$d" "work-from-$name"
    done
    export_dir "$top/work" work-from-unclaimed
    export_dir "$top/share" share-from-separation
    echo "work: $found Ordner kopiert"
    [ "$skipped" = 0 ] || die "work: $skipped Ordner nicht kopiert, weil es den Namen im alten Gast schon gibt"
    exit 0
fi

# remove
{ read -r discard; } || die "Eingabe unvollständig"
case $discard in 0|1) ;; *) die "unerwartete Angabe" ;; esac
if [ "$discard" = 0 ]; then
    for d in "$top"/workdirs/*; do
        [ -e "$d" ] || [ -L "$d" ] || continue
        empty_dir "$d" || die "In ${d#"$top/"} liegt Arbeit des Agenten: rootbridge separation work holt sie in den alten Gast, oder mit --discard-work wird sie mit gelöscht"
    done
    empty_dir "$top/work" || die "In work/ liegt die alte Arbeit, die noch kein Agent übernommen hat: rootbridge separation work holt sie, oder --discard-work"
    empty_dir "$top/share" || die "In share/ liegen die gemeinsamen Dateien der Agenten: rootbridge separation work holt sie, oder --discard-work"
fi
# the immutable flag first (a folder or file with it cannot be deleted, not even by root). Nothing is deleted while one is left:
# a half deleted copy would be one that no retry recognizes
chattr -R -i "$top" 2>/dev/null; chrc=$?
if command -v lsattr >/dev/null 2>&1; then
    ! lsattr -Ra "$top" 2>/dev/null | grep -q '^[^ ]*i[^ ]* ' || die "In $top ist noch eine Datei unveränderbar markiert: nichts gelöscht (als Root: chattr -R -i $top)"
else
    [ "$chrc" = 0 ] || die "Die Markierung ließ sich nicht abnehmen: nichts gelöscht (als Root: chattr -R -i $top)"
fi
# the marks go last: what is left after a failure is still recognized as the folder of the separation, and a retry can go on
for e in "$top"/* "$top"/.[!.]* "$top"/..?*; do
    [ -e "$e" ] || [ -L "$e" ] || continue
    case ${e##*/} in .complete|.building) continue ;; esac
    rm -rf "$e"
done
empty_dir_but_marks() { for e in "$top"/* "$top"/.[!.]* "$top"/..?*; do [ -e "$e" ] || [ -L "$e" ] || continue; case ${e##*/} in .complete|.building) ;; *) return 1 ;; esac; done; }
empty_dir_but_marks || die "In $top blieb etwas stehen (rootbridge protect off, dann noch einmal): die Markierung bleibt, damit es erneut geht"
rm -f "$top/.complete" "$top/.building"
rmdir "$top" 2>/dev/null
[ ! -e "$top" ] || die "$top ließ sich nicht ganz entfernen (rootbridge protect off, dann noch einmal)"
echo "Entfernt: $top"
