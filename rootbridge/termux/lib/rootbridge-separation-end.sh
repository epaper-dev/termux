# shellcheck shell=sh
# rootbridge-separation-end.sh - the way back from the separation. It runs as Android root: `rootbridge separation off|work|remove`
# hands this text to `su -c`. Only Android's own tools (toybox), never programs of Termux. Without root Termux runs it itself (check, back and
# work) with its own programs, on the copies that rootbridge-apps.sh brought from the apps; the folder of the separation is its own then.
#
# stdin: the folder of the separation, the folder of the processes (/proc), the action, then
#   check   nothing more: exit 0 when no session runs (rootbridge separation off, before it takes the agents out of the separation)
#   wait    like check, but gives sessions that are just ending up to 15 seconds (rootbridge stop)
#   agents  the name of the apps ("dev.epaper.rootbridge.agent"): the copy has to be finished (.complete); prints the agents whose app
#           still has the number the copy knows (rootbridge separation on, after no session ran)
#   work    the shared guest (rootfs of proot-distro) and the owner of Termux ("<uid>:<gid>"): the work folder of each agent (what it
#           made in /root/work) is copied to /root/work-from-<agent> of the shared guest, owned by Termux; the shared folder to
#           /root/share-from-separation and the old work that no agent took over yet (work/) to /root/work-from-unclaimed; nothing
#           there is overwritten
#   back    the shared guest and the owner of Termux, as for work, and 0, 1 or 2 for the work folder of Claude: 0 compare, 1 /root/work of the
#           shared guest stays as it is (the user decided so; a change of the agent is a conflict from then on until the user decides
#           again), 2 the folder of the agent takes its place (the old one goes into the backup, whatever changed): what the agents made and kept goes back INTO the shared guest, so that
#           the conversation goes on there: the homes of the agents (conversations, memory, plans, settings, logins) into /root, the work
#           folder of Claude into /root/work (as a whole, when only the agent changed it since the last return or the setup: the old folder goes
#           into the backup; when both changed it, nothing is done). A file of a home is taken only when it is not there or newer here;
#           the older file that it replaces is kept in /root/.rootbridge-vor-rueckfuehrung/<time>/. Nothing is deleted, no link is followed. The work
#           folders of the other agents and the shared folder stay in the copy (work copies them). Run it again and it takes only
#           what changed since.
#   remove  1 when the work folders may be thrown away with the rest, else 0: the folder of the separation is deleted (the copy of the
#           guest, the homes, the work folders, the exchange folders), after the immutable flag is taken off; a work folder that
#           or the shared folder holds anything stops it unless 1
# No session may run: root sees them all. Nothing here follows a link out of the folder of the separation.
# As root on Android its own tools only (elsewhere: the tests). Without root the programs of Termux: the readlink -f of Android 9 opens every
# folder on the way for reading, which an app may not do in /data
if [ -d /system/bin ]; then
    termux_path=$PATH; PATH=/system/bin:/system/xbin
    [ "$(id -u)" = 0 ] || PATH=$termux_path
fi
export PATH
umask 077

die() { echo "$*" >&2; exit 1; }
# empty_dir <folder>: nothing in it (a folder that is not there counts as empty)
empty_dir() { [ ! -d "$1" ] || [ -z "$(ls -A "$1" 2>/dev/null)" ]; }
plain_path() { case $1 in ''|*..*|*[!A-Za-z0-9._/-]*) return 1 ;; /*) return 0 ;; *) return 1 ;; esac; }

{ read -r top && read -r procdir && read -r action; } || die "Eingabe unvollständig"
plain_path "$top" && plain_path "$procdir" || die "unerwarteter Pfad"
case $top in /*/*/*) ;; *) die "unerwarteter Ordner der Trennung: $top" ;; esac
case $action in check|wait|agents|work|back|remove) ;; *) die "unbekannte Aktion: $action" ;; esac
# nothing there (a setup that was cut off before it made the folder): nothing to do, rootbridge may forget its note
[ -e "$top" ] || [ -L "$top" ] || { echo "$top gibt es nicht: nichts zu tun"; exit 0; }
# the folder is what rootbridge separation setup made: root's, with its marks (nothing else is ever deleted)
[ -d "$top" ] && [ ! -L "$top" ] && [ "$(stat -c %u "$top")" = "$(id -u)" ] || die "$top gehört nicht Root: nichts getan"
# its marks are .complete or .building (a setup that failed early, before any guest was copied, leaves only that), or the folder is empty
{ [ -f "$top/.complete" ] && [ ! -L "$top/.complete" ]; } || { [ -f "$top/.building" ] && [ ! -L "$top/.building" ]; } || empty_dir "$top" \
    || die "$top ist kein Ordner der Trennung: nichts getan"
session_runs() {
    for c in "$procdir"/[0-9]*/comm; do
        [ -r "$c" ] || continue
        read -r n < "$c" || continue
        [ "$n" != proot ] || return 0
    done
    return 1
}
i=0
while [ "$action" = wait ] && [ "$i" -lt 15 ] && session_runs; do sleep 1; i=$((i + 1)); done
! session_runs || die "Es laufen noch Sitzungen im Gast: rootbridge stop, dann alle Fenster schließen"

if [ "$action" = check ] || [ "$action" = wait ]; then echo "check: keine Sitzung läuft"; exit 0; fi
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
if [ "$action" = work ] || [ "$action" = back ]; then
    { read -r src && read -r owner; } || die "Eingabe unvollständig"
    plain_path "$src" || die "unerwarteter Pfad"
    case $owner in *[!0-9:]*|''|:*|*:|*:*:*) die "unerwarteter Besitzer" ;; esac
    keepwork=0
    if [ "$action" = back ]; then
        read -r keepwork || die "Eingabe unvollständig"
        case $keepwork in 0|1|2) ;; *) die "unerwartete Angabe" ;; esac
    fi
    [ -d "$src" ] && [ ! -L "$src" ] && [ -d "$src/root" ] && [ ! -L "$src/root" ] || die "Der gemeinsame Gast ist nicht da: $src"
    found=0; skipped=0
    if [ "$action" = back ]; then
        # First, before anything is written to the shared guest: what is to be done with the work folder of Claude. It is the old /root/work
        # that the agent took over at its first start, and it goes back as a whole (never file by file: a repository would get loose
        # refs of one side and packed refs of the other). The reference is the end of the last return, else of the setup: what changed
        # since in /root/work of the shared guest, and what in the folder of the agent. (A folder of the agent that is there counts, empty
        # or not: an empty one is what it made of the old work.)
        w="$src/root/work"; c="$top/workdirs/claude"; advance=1; stage=""; workaction=none
        if [ "$keepwork" = 1 ]; then
            echo "/root/work des gemeinsamen Gastes bleibt, wie es ist."
            # the decision is written down: from now on a change of the agent is a conflict, also when /root/work was not edited
            rm -f "$top/.back-keep"; : > "$top/.back-keep" || die "Die Entscheidung ließ sich nicht festhalten"
            # the agent's folder in the copy is stale now, and the user's /root/work is the one that counts: only the reference of the
            # copy side moves (what the agent changes from now on is new), the one of /root/work stays, so that such a change is a
            # conflict again and not a replacement of what the user merged
            advance=seen
        elif [ ! -d "$c" ] || [ -L "$c" ]; then
            advance=0   # Claude has not taken the work over yet: nothing was compared, so the reference stays where it was
        else
            oref="$top/.back-done"; { [ -f "$oref" ] && [ ! -L "$oref" ]; } || oref="$top/.complete"   # /root/work of the shared guest
            nref="$top/.back-seen"; { [ -f "$nref" ] && [ ! -L "$nref" ]; } || nref="$top/.complete"   # the folder of the agent
            [ ! -L "$w" ] || die "/root/work im gemeinsamen Gast ist ein Link: nichts getan"
            # a change is a modification or a change time (inode) after the reference: a tree that was put back from an archive keeps its
            # modification times, but not the time of the change. The newest of both over the whole tree, in whole seconds
            orefsec=$(stat -c %Y "$oref") && nrefsec=$(stat -c %Y "$nref") || die "Die Zeit der Bezugsdatei ließ sich nicht lesen"
            newest() { find "$1" -print0 2>/dev/null | xargs -r -0 -n 500 stat -c '%Y %Z' 2>/dev/null | tr ' ' '\n' | sort -n | tail -n 1; }
            changed() { n=$(newest "$1"); [ "${n:-0}" -gt "$2" ]; }   # changed <tree> <reference time>
            oldchg=0; [ ! -d "$w" ] || ! changed "$w" "$orefsec" || oldchg=1
            newchg=0
            if [ -f "$top/.claude-newest" ]; then      # without root the folder is a copy made just now: its newest time comes from the app
                read -r n < "$top/.claude-newest" && [ "$n" -le "$nrefsec" ] || newchg=1
            else
                ! changed "$c" "$nrefsec" || newchg=1
            fi
            if [ "$keepwork" = 2 ]; then
                workaction=replace
            elif [ "$newchg" = 0 ]; then
                echo "Die Arbeit von Claude ist seit dem letzten Mal unverändert."
                # the shared guest changed it and the agent did not: both differ now, and the reference stays (a later change of the agent
                # is then a conflict, not a silent replacement)
                [ "$oldchg" = 0 ] && [ ! -f "$top/.back-keep" ] || advance=0
            elif [ "$oldchg" = 1 ] || [ -f "$top/.back-keep" ]; then
                die "Die Arbeit von Claude in der Kopie hat sich geändert, und /root/work des gemeinsamen Gastes auch (oder es wurde früher --keep-work gewählt): nichts getan. rootbridge separation work holt die Arbeit aus der Kopie nach /root/work-from-claude; dann entweder von Hand abgleichen und rootbridge separation off --keep-work (lässt /root/work, wie es ist), oder rootbridge separation off --take-work (die Arbeit aus der Kopie ersetzt /root/work, der bisherige Ordner kommt in die Sicherung)"
            else
                workaction=replace
            fi
        fi
        stamp=$(date +%Y%m%d-%H%M%S)-$$ || die "Die Zeit ließ sich nicht lesen"   # with the process number: two returns in one second are two folders
        baseb="$src/root/.rootbridge-vor-rueckfuehrung"; bak="$baseb/$stamp"
        # the folder of the backups is made here, fresh: a link of the shared guest in its place would send root out of the guest
        [ ! -L "$baseb" ] || die "$baseb ist ein Link: nichts getan"
        [ -d "$baseb" ] || mkdir "$baseb" || die "$baseb ließ sich nicht anlegen"
        mkdir "$bak" || die "$bak ließ sich nicht anlegen"
        [ "$(readlink -f "$bak")" = "$(readlink -f "$src/root")/.rootbridge-vor-rueckfuehrung/$stamp" ] || die "$bak liegt nicht im gemeinsamen Gast: nichts getan"
        helper="$top/.back-merge.sh"; new="$top/.back-new"; saved="$top/.back-saved"
        trap 'rm -f "$helper" "$new" "$saved"; [ -z "$stage" ] || rm -rf "$stage"' EXIT
        : > "$new"; : > "$saved"
        # the backups belong to the Termux user (root made them): called before every end
        finish_bak() {
            chown -hR "$owner" "$bak" 2>/dev/null
            if rmdir "$bak" 2>/dev/null; then kept=""; rmdir "$baseb" 2>/dev/null; else kept=" (in /root/.rootbridge-vor-rueckfuehrung/$stamp)"; chown "$owner" "$baseb" 2>/dev/null; fi
        }
        # the copy of the work folder is made now, next to /root/work, so that a long copy that is cut off leaves /root/work as it was
        if [ "$workaction" = replace ]; then
            echo "Bereite die Arbeit von Claude vor (das dauert bei viel Arbeit) ..."
            stage=$(mktemp -d "$src/root/.work-zurueck.XXXXXX") || { finish_bak; die "Der Zwischenordner ließ sich nicht anlegen: nichts getan"; }
            # without root the folder is a copy already, made just now: it goes there itself
            { if [ -f "$top/.claude-newest" ]; then rmdir "$stage" && mv "$c" "$stage"; else cp -a "$c/." "$stage/"; fi; } && chown -hR "$owner" "$stage" || { finish_bak; die "Die Arbeit von Claude ließ sich nicht kopieren: nichts getan"; }
        fi
        # merge <from> <to> <find expression that prunes>: one batch of paths at a time goes to the helper. In the shared guest nothing
        # is followed: a name that is not a plain file or folder is left alone, and each file is written only where cd -P
        # says that its folder is the path it seems to be (no link on the way). Most files are the same on both sides: for those no
        # program starts (on a phone each one costs some 30 ms, and there are thousands of files)
        cat > "$helper" <<'MERGE'
from=$1; to=$2; rto=$3; owner=$4; bak=$5; new=$6; saved=$7; shift 7
rc=0
# a database (main file, -wal, -shm) is one thing: copy_db <source main> <target main> <path below the folder>. The old set is kept
# first, the new one is made next to it, and only then it goes over the old one (a failure puts the old set back)
parent() { case $1 in */*) printf '%s' "${1%/*}" ;; *) printf '.' ;; esac; }   # the folder of a path below the home
copy_db() {
    mkdir -p "$bak/$(parent "$3")" 2>/dev/null || return 1
    # the set as it is now, for the way back when the swap fails; and in the backup the set as the shared guest had it, once (when the
    # main file is there already, an earlier home saved the original: what is there now is that home's, with its journals)
    rbk=$(mktemp -d "$2.rollback.XXXXXX") || return 1
    kept=0; [ ! -e "$bak/$3" ] || kept=1
    for sfx in "" -wal -shm; do
        [ -e "$2$sfx" ] || [ -L "$2$sfx" ] || continue
        { [ -f "$2$sfx" ] && [ ! -L "$2$sfx" ] && cp -p "$2$sfx" "$rbk/m$sfx" && { [ "$kept" = 1 ] || cp -p "$2$sfx" "$bak/$3$sfx"; }; } || { rm -rf "$rbk"; return 1; }
    done
    tm=""; tw=""; ts=""
    for sfx in "" -wal -shm; do
        { [ -f "$1$sfx" ] && [ ! -L "$1$sfx" ]; } || continue
        t=$(mktemp "$2$sfx.XXXXXX") && cp -p "$1$sfx" "$t" && chown "$owner" "$t" || { rm -rf "$t" "$tm" "$tw" "$ts" "$rbk"; return 1; }
        case $sfx in "") tm=$t ;; -wal) tw=$t ;; -shm) ts=$t ;; esac
    done
    for sfx in -wal -shm ""; do
        case $sfx in "") t=$tm ;; -wal) t=$tw ;; -shm) t=$ts ;; esac
        if [ -n "$t" ]; then
            mv -f "$t" "$2$sfx" 2>/dev/null || {
                for r in "" -wal -shm; do if [ -f "$rbk/m$r" ]; then cp -p "$rbk/m$r" "$2$r"; else rm -f "$2$r"; fi; done
                rm -rf "$tm" "$tw" "$ts" "$rbk"; return 1; }
        else
            rm -f "$2$sfx"   # a journal of the old database does not fit the new one (it is kept above)
        fi
    done
    rm -rf "$rbk"
    return 0
}
for p; do
    rel=${p#"$from"/}
    [ "$rel" != "$p" ] || continue
    d="$to/$rel"; pd=${d%/*}
    { cd -P "$pd" 2>/dev/null && [ "$PWD" = "$rto${pd#"$to"}" ]; } || { echo "übersprungen (Link im Weg): $rel" >&2; continue; }
    if [ -d "$p" ] && [ ! -L "$p" ]; then
        if [ -d "$d" ] && [ ! -L "$d" ]; then continue; fi
        if [ -e "$d" ] || [ -L "$d" ]; then echo "übersprungen (dort liegt kein Ordner): $rel" >&2; continue; fi
        mkdir "$d" && chown "$owner" "$d" && chmod 755 "$d" || { echo "Ordner nicht angelegt: $rel" >&2; rc=1; }
        continue
    fi
    [ -f "$p" ] && [ ! -L "$p" ] || continue
    case $p in *-wal|*-shm) continue ;; esac       # a database goes together with its journal
    db=0; case $p in *.sqlite|*.sqlite3|*.db) db=1 ;; esac
    if [ -e "$d" ] || [ -L "$d" ]; then
        { [ -f "$d" ] && [ ! -L "$d" ]; } || { echo "übersprungen (dort liegt keine Datei): $rel" >&2; continue; }
        if [ "$db" = 1 ]; then
            # the same set: nothing to do. A different one comes when the file or a journal here is newer than the file there
            same=1
            for sfx in "" -wal -shm; do
                if [ -f "$p$sfx" ] && [ ! -L "$p$sfx" ]; then cmp -s "$p$sfx" "$d$sfx" 2>/dev/null || same=0; else [ ! -e "$d$sfx" ] || same=0; fi
            done
            [ "$same" = 0 ] || continue
            # the newest of file and journal here against the newest there (the committed changes may sit in the journal on either side;
            # the -shm is only an index that every opening rewrites)
            newer=0
            for sfx in "" -wal; do
                [ -f "$p$sfx" ] || continue
                all=1
                for dsfx in "" -wal; do [ ! -f "$d$dsfx" ] || [ "$p$sfx" -nt "$d$dsfx" ] || all=0; done
                [ "$all" = 0 ] || newer=1
            done
            [ "$newer" = 1 ] || continue
        else
            [ "$p" -nt "$d" ] || continue                  # the file of the shared guest is newer or as new: it stays
            cmp -s "$p" "$d" && continue
            # saved once: a second home with the same path does not take the first backup (the original) away
            mkdir -p "$bak/$(parent "$rel")" 2>/dev/null && { [ -e "$bak/$rel" ] || cp -p "$d" "$bak/$rel"; } || { echo "Sicherung nicht angelegt: $rel" >&2; rc=1; continue; }
        fi
        printf x >> "$saved"
    fi
    if [ "$db" = 1 ]; then
        copy_db "$p" "$d" "$rel" || { echo "Datenbank nicht kopiert: $rel" >&2; rc=1; continue; }
    else
        t=$(mktemp "$d.XXXXXX") && cp -p "$p" "$t" && chown "$owner" "$t" && mv -f "$t" "$d" || { rm -f "$t"; echo "Nicht kopiert: $rel" >&2; rc=1; continue; }
    fi
    printf x >> "$new"
done
exit $rc
MERGE
        failed=0
        merge() {   # merge <from> <to> [prune path ...]
            from=$1; to=$2; shift 2
            [ -d "$from" ] && [ ! -L "$from" ] || return 0
            empty_dir "$from" && return 0
            rto=$(readlink -f "$to") && [ -d "$rto" ] || { echo "$to ist nicht da" >&2; failed=1; return 0; }
            echo "Bringe $from nach ${to#"$src"} im gemeinsamen Gast zurück ..."
            for x; do set -- "$@" -path "$from/$x" -o; shift; done
            if [ $# -gt 0 ]; then
                find "$from" \( "$@" -path "$from/.back-never" \) -prune -o \( -type d -o -type f \) -print0
            else
                find "$from" \( -type d -o -type f \) -print0
            fi | xargs -r -0 -n 200 sh "$helper" "$from" "$to" "$rto" "$owner" "$bak" "$new" "$saved" || failed=1
        }
        # the homes: no caches and no programs (the shared guest has its own, they are big, and what an agent put there would run in the shared guest), no shell startup files (setup made them from
        # /etc/skel, the shared guest's own carry the aliases and settings of the user; a changed .bashrc goes beside it); the Claude work folder is the work folder
        # of the shared guest that the agent took over, so it goes back to its place
        for h in "$top"/home/*; do
            name=${h##*/}
            case $name in ''|*[!a-z]*) continue ;; esac
            # its SSH keys and settings of git (Claude: the OpenCode that reviews its commits) stay its own: not over the ones of /root,
            # but beside them with its name (Claude's in folders of their own, where the review hook of the shared guest looks first)
            alone=".ssh .gitconfig .config/git"
            [ "$name" != claude ] || alone=".config/opencode .local/share/opencode .local/state/opencode"
            own=$(mktemp -d "$top/.back-own.XXXXXX") || { finish_bak; die "Der Zwischenordner ließ sich nicht anlegen: nichts getan"; }
            rh=$(readlink -f "$h")
            for x in $alone; do
                [ -e "$h/$x" ] || [ -L "$h/$x" ] || continue
                # $x itself and the folders on the way to it are no links
                [ "$(readlink -f "$h/$x")" = "$rh/$x" ] || { echo "übersprungen (Link im Weg), bleibt im Home von $name: $x" >&2; continue; }
                find "$h/$x" -type s -delete   # of sessions that are over (ssh); cp cannot copy them
                to="$own/$x-$name"; [ "$name" != claude ] || to="$own/${x%/*}/claude-reviewer/${x##*/}"
                mkdir -p "${to%/*}" && cp -a "$h/$x" "$to" || { echo "$x von $name ließ sich nicht kopieren" >&2; failed=1; }
                # a private key that is the same in Claude's .ssh is a copy from when every home was filled with those keys: it stays out
                [ "$x" = .ssh ] || continue
                find "$to" -type f | while IFS= read -r f; do
                    c="$top/home/claude/.ssh/${f#"$to"/}"
                    if [ -f "$c" ] && grep -q 'PRIVATE KEY' "$f" && cmp -s "$f" "$c"; then rm -f "$f"; fi
                done
            done
            # its shell file too, when it is not the one that the first start made (the template of the system and the PATH line)
            x="$h/.bashrc"; to="$own/.bashrc-$name"
            if [ -f "$x" ] && [ ! -L "$x" ]; then
                cp -p "$x" "$to" && sed '/^export PATH="\$HOME\/\.local\/bin:\$HOME\/\.opencode\/bin:\$PATH"$/d' "$x" > "$to" && touch -r "$x" "$to" \
                    || { echo ".bashrc von $name ließ sich nicht kopieren" >&2; failed=1; }
                if cmp -s "$to" "$top/guest/etc/skel/.bashrc"; then rm -f "$to"; fi
            fi
            x="$own/.config/git-$name/credentials"   # the login is shared: the newest one counts, at its usual place
            if [ -f "$x" ] && [ ! -L "$x" ]; then mkdir "$own/.config/git" && mv "$x" "$own/.config/git/credentials" || failed=1; fi
            if [ "$name" != claude ]; then   # of gh only the login, not its settings (as at the first start)
                x=.config/gh/hosts.yml
                if [ -f "$h/$x" ] && [ "$(readlink -f "$h/$x")" = "$rh/$x" ]; then mkdir -p "$own/.config/gh" && cp -p "$h/$x" "$own/$x" || failed=1; fi
                alone="$alone .config/gh"
            fi
            merge "$own" "$src/root"
            rm -rf "$own"
            # the names that end in -<agent>, and claude-reviewer, are only filled from the home of that agent (above): one that lies in a home would hand
            # its settings to another agent. What a restore replaced (old keys and logins) stays in the home
            merge "$h" "$src/root" $alone ".ssh-*" ".gitconfig-*" ".bashrc-*" ".config/git-*" .config/claude-reviewer .local/share/claude-reviewer .local/state/claude-reviewer ".rootbridge-vor-wiederherstellung" ".rootbridge-restore-*" .cache .npm .codex/packages .local/share/claude .opencode/bin .local/bin .bashrc .profile .bash_profile .bash_login .bash_logout .zshrc .zprofile .claude/paste-cache .claude/shell-snapshots .claude/telemetry .claude/downloads .claude/cache .claude/session-env
        done
        # a home that did not come over stops it before the work folder is touched (a retry then sees the same state)
        [ "$failed" = 0 ] || { finish_bak; die "Nicht alles ließ sich zurückbringen (die Zeilen oben): nichts ist verloren, die Agenten bleiben getrennt. Noch einmal versuchen"; }
        # the work folder of Claude goes in last, in two renames: the old folder into the backup, the staged copy in its place
        if [ -n "$stage" ]; then
            if [ -d "$w" ]; then mv "$w" "$bak/work" || { finish_bak; die "/root/work ließ sich nicht in die Sicherung verschieben: nichts getan"; }; fi
            if mv "$stage" "$w"; then
                stage=""
                echo "Die Arbeit von Claude liegt wieder in /root/work (der bisherige Ordner in der Sicherung)."
            else
                [ ! -d "$bak/work" ] || mv "$bak/work" "$w"
                finish_bak
                die "Die Arbeit von Claude ließ sich nicht an ihren Platz setzen: /root/work ist wie vorher, die Agenten bleiben getrennt"
            fi
        fi
        finish_bak
        echo "zurück: $(wc -c < "$new" | tr -d ' ') Dateien übernommen, $(wc -c < "$saved" | tr -d ' ') ältere Dateien gesichert$kept"
        # the references of the next return
        case $advance in
            1) rm -f "$top/.back-done" "$top/.back-seen" "$top/.back-keep"; : > "$top/.back-done"; : > "$top/.back-seen" ;;
            seen) rm -f "$top/.back-seen"; : > "$top/.back-seen" ;;
        esac
        exit 0   # the work folders of the other agents and the shared folder stay in the copy: rootbridge separation work copies them
    fi
    # export_dir <folder> <name in the shared guest under /root>: a folder with something in it is copied there, if the name is free
    export_dir() {
        [ -d "$1" ] && [ ! -L "$1" ] || return 0
        empty_dir "$1" && return 0
        dest="$src/root/$2"
        if [ -e "$dest" ] || [ -L "$dest" ]; then   # nothing is overwritten; the others still go, and the end of the run says that one did not
            echo "$dest gibt es schon: $1 nicht kopiert (anderen Namen schaffen, dann noch einmal)" >&2
            skipped=$((skipped + 1)); return 0
        fi
        echo "Kopiere $1 nach /root/$2 im gemeinsamen Gast ..."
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
    [ "$skipped" = 0 ] || die "work: $skipped Ordner nicht kopiert, weil es den Namen im gemeinsamen Gast schon gibt"
    exit 0
fi

# remove
{ read -r discard; } || die "Eingabe unvollständig"
case $discard in 0|1) ;; *) die "unerwartete Angabe" ;; esac
if [ "$discard" = 0 ]; then
    for d in "$top"/workdirs/*; do
        [ -e "$d" ] || [ -L "$d" ] || continue
        empty_dir "$d" || die "In ${d#"$top/"} liegt Arbeit des Agenten: rootbridge separation work holt sie in den gemeinsamen Gast, oder mit --discard-work wird sie mit gelöscht"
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
