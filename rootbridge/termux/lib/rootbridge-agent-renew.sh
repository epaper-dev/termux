# shellcheck shell=sh
# rootbridge-agent-renew.sh - puts the current app of one agent in the place of the one that is installed and gives the files of the agent
# to its user number. It runs as Android root: `rootbridge agents-renew` hands this text to `su -c`. Only Android's own tools
# (toybox), never programs of Termux, apart from the app file that is copied.
#
# stdin: the folder of the separation, the agent (or "check"), the name of the apps (<name>.claude, ...), the folder of the processes
# (/proc), the app file, and the SHA-256 of the current apps (words <agent>:<sum> in one line; for an agent only its own)
# check: one line per agent, "<agent>: aktuell|veraltet|ohne App"; changes nothing.
# An agent: an app with the same signing key is updated in place and keeps its number. An app with another key has to go first, and
# Android gives the new one another number. Then everything that belongs to the old number goes to the new one: the file `agents`
# holds the old number until that is done, so a run that was cut off is carried on by the next one. Meanwhile the installed app lies in
# renew/<agent>.apk; as long as it is there the agent does not start (rootbridge-agent-start.sh). When the new app cannot be
# installed, the old one comes back, and the files go to the number that it gets. renew/<agent>.numbers holds every number that files
# were given to on the way, so that none of them is left behind when that run is cut off as well.
# The last line says how it ended: RB-FERTIG (the current app is there), RB-ALT (the old one is back) or anything else (an error).
[ ! -d /system/bin ] || PATH=/system/bin:/system/xbin   # on Android its own tools only (elsewhere: the tests)
export PATH
umask 077

die() { echo "$*" >&2; exit 1; }
plain_path() { case $1 in ''|*..*|*[!A-Za-z0-9._/-]*) return 1 ;; /*) return 0 ;; *) return 1 ;; esac; }
number_of() { pm list packages -U "$1" </dev/null 2>/dev/null | sed -n "s/^package:$1 uid:\([0-9]*\).*/\1/p" | head -n 1; }
sum_of() { sha256sum "$1" | cut -d' ' -f1; }
app_file() { pm path "$1" </dev/null 2>/dev/null | sed -n 's/^package://p' | head -n 1; }
current_sum() { for w in $sums; do [ "${w%%:*}" != "$1" ] || echo "${w##*:}"; done; }

{ read -r top && read -r name && read -r apps && read -r procdir && read -r apk && read -r sums; } || die "Eingabe unvollständig"
plain_path "$top" && plain_path "$procdir" && plain_path "$apk" || die "unerwarteter Pfad"
case $name in ''|*[!a-z]*) die "unerwarteter Name des Agenten" ;; esac
case $apps in ''|*[!A-Za-z0-9.]*) die "unerwarteter Name der Apps" ;; esac
case $sums in ''|*[!a-z0-9:\ ]*) die "unerwartete Prüfsumme" ;; esac
[ -d "$top" ] && [ ! -L "$top" ] && [ "$(stat -c %u "$top")" = 0 ] && [ -f "$top/agents" ] && [ ! -L "$top/agents" ] \
    || die "$top ist nicht eingerichtet: rootbridge separation setup"

if [ "$name" = check ]; then
    while read -r n _; do
        f=$(app_file "$apps.$n")
        if [ -z "$f" ]; then echo "$n: ohne App"
        elif [ "$(sum_of "$f")" = "$(current_sum "$n")" ]; then echo "$n: aktuell"
        else echo "$n: veraltet"; fi
    done < "$top/agents"
    echo RB-FERTIG
    exit 0
fi

pkg="$apps.$name"
sum=$(current_sum "$name")
old=$(sed -n "s/^$name \([0-9][0-9]*\)$/\1/p" "$top/agents" | head -n 1)
[ -n "$old" ] && [ "$old" -ge 10000 ] || die "$name hat keine Benutzernummer: rootbridge separation setup"
r="$top/renew"
mkdir -p "$r" && [ ! -L "$r" ] && chown 0:0 "$r" && chmod 700 "$r" || die "$r ließ sich nicht anlegen"
# 9>&9: the shell of Android hands a file of its own only to a command that names it
exec 9>"$r/.lock" && flock -n 9 9>&9 || die "Der Umstieg läuft schon"
for c in "$procdir"/[0-9]*/comm; do
    [ -r "$c" ] || continue
    read -r n < "$c" || continue
    [ "$n" != proot ] || die "Es laufen noch Sitzungen im Gast: rootbridge stop, dann alle Fenster schließen"
done
# the numbers that such a run has freed may still own files
for o in "$r"/*.apk; do
    case ${o##*/} in "$name.apk"|new.apk|'*.apk') ;; *) o=${o##*/}; die "Die App von ${o%.apk} ist halb erneuert: erst rootbridge agents-renew ${o%.apk}" ;; esac
done
saved="$r/$name.apk"
numbers="$r/$name.numbers"

# through a pipe: pm hands its input to a service of Android that may not read every file
install_app() { cat "$1" | pm install -r --pkg "$pkg" -S "$(stat -c %s "$1")" 2>&1; }

# the folders of the agent: closed to everybody but root while the old number is free (Android may give it to another app), and
# afterwards the owners and rights that rootbridge-agent-start.sh expects
each_folder() {
    for d in home workdirs state tmp bridge; do
        [ -d "$top/$d/$name" ] && [ ! -L "$top/$d/$name" ] || continue
        "$1" "$d" "$top/$d/$name" || die "$top/$d/$name ließ sich nicht herrichten"
    done
}
close_folder() { if [ "$1" = bridge ]; then chgrp -h 0 "$2"; else chown -h 0:0 "$2"; fi && chmod 700 "$2"; }
open_folder() {
    case $1 in
        bridge) chgrp -h "$uid" "$2" && chmod 2770 "$2" ;;
        tmp) chown -h "0:$uid" "$2" && chmod 710 "$2" ;;
        *) chown -h "$uid:$uid" "$2" && chmod 700 "$2" ;;
    esac
}

# renumber <user|group> <chown|chgrp> <number>: everything in the folder of the separation that belongs to that number goes to the
# current one (never through a link)
renumber() {
    l="$r/.paths"
    find "$top" "-$1" "$3" -print0 > "$l" && xargs -r -0 -n 200 "$2" -h "$uid" < "$l" || die "Die Dateien ließen sich nicht übertragen"
    rm -f "$l"
    [ -z "$(find "$top" "-$1" "$3" | head -n 1)" ] || die "Es gehören noch Dateien der alten Nummer $3"
}

# the file is copied where only root gets in, and compared there
new="$r/new.apk"
cp "$apk" "$new" && [ "$(sum_of "$new")" = "$sum" ] || die "Die Datei der App hat sich geändert oder ließ sich nicht kopieren"
trap 'rm -f "$new"' EXIT
trap '' HUP INT TERM PIPE    # it goes on when the window is closed: half way is the worst place to stop

f=$(app_file "$pkg")
have=""
[ -z "$f" ] || have=$(sum_of "$f") || die "Die installierte App ließ sich nicht lesen"
end=RB-FERTIG
fresh=0      # 1: Android took the app as a new one, without its permissions
if [ "$have" != "$sum" ]; then
    if [ -n "$have" ]; then
        out=$(install_app "$new")
        case $out in
            *Success*) have=$sum ;;
            *INSTALL_FAILED_UPDATE_INCOMPATIBLE*) ;;      # another key
            *) die "Die App ließ sich nicht erneuern, nichts geändert: $out" ;;
        esac
    fi
    if [ "$have" != "$sum" ]; then
        fresh=1
        if [ -n "$have" ]; then
            cp "$f" "$saved.part" && [ "$(sum_of "$saved.part")" = "$have" ] && mv -f "$saved.part" "$saved" || die "Die alte App ließ sich nicht aufheben"
            each_folder close_folder
            out=$(pm uninstall "$pkg" </dev/null 2>&1)
            case $out in *Success*) ;; *) echo "Die alte App ließ sich nicht entfernen: $out"; end=RB-ALT ;; esac
        fi
        [ "$end" = RB-ALT ] || out=$(install_app "$new")
        case $end:$out in
            RB-ALT:*|*Success*) ;;
            *)
                echo "Die neue App ließ sich nicht installieren: $out"
                [ -f "$saved" ] || die "Es gibt keine alte App, die zurückkommen könnte. Die Dateien von $name liegen unverändert da"
                out=$(install_app "$saved")
                case $out in *Success*) end=RB-ALT ;; *) die "Auch die alte App ließ sich nicht installieren: $out. Die Dateien von $name liegen unverändert da" ;; esac ;;
        esac
    fi
fi

uid=$(number_of "$pkg")
case $uid in ''|*[!0-9]*) die "Die neue Benutzernummer ließ sich nicht lesen" ;; esac
[ "$uid" -ge 10000 ] || die "unerwartete Benutzernummer $uid"
owner=$(sed -n "s/^\([a-z][a-z]*\) $uid$/\1/p" "$top/agents" | head -n 1)
[ -z "$owner" ] || [ "$owner" = "$name" ] || die "Die App hat die Nummer $uid, unter der die Dateien von $owner liegen: Dateien nicht übertragen"
if [ "$fresh" = 1 ] || [ "$uid" != "$old" ] || [ -e "$saved" ]; then
    # a new installation, or one that an earlier run did not finish: the battery exception (without it the network is closed) and, for the current app, the shared storage
    cmd deviceidle whitelist "+$pkg" </dev/null 2>&1 | grep -q '^Added:' || echo "ACHTUNG: die Akku-Ausnahme ist nicht bestätigt, ohne sie bleibt das Netz der App gesperrt"
    if [ "$end" = RB-FERTIG ]; then
        for p in READ WRITE; do
            pm grant "$pkg" "android.permission.${p}_EXTERNAL_STORAGE" </dev/null >/dev/null 2>&1 \
                || echo "ACHTUNG: der Zugriff auf den gemeinsamen Speicher ließ sich nicht erlauben (Android-Einstellungen, App Rootbridge $name)"
        done
    fi
    echo "$uid" >> "$numbers" || die "$numbers ließ sich nicht schreiben"
    for n in $old $(cat "$numbers"); do
        [ "$n" = "$uid" ] || { renumber user chown "$n"; renumber group chgrp "$n"; }
    done
    each_folder open_folder
    sed "s/^$name $old\$/$name $uid/" "$top/agents" > "$top/agents.new" && chmod 644 "$top/agents.new" && mv -f "$top/agents.new" "$top/agents" \
        || die "Die Liste der Agenten ließ sich nicht schreiben"
    rm -f "$numbers" "$saved"
fi
echo "Benutzernummer $uid (vorher $old)"
echo "$end"
