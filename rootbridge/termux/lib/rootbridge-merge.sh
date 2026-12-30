# shellcheck shell=sh disable=SC2154,SC2034  # owner: set by the caller; kept, failed: for the caller
# rootbridge-merge.sh - brings the files of one home into another one, for both directions between the shared guest and the separated ones
# (rootbridge-separation-end.sh back, rootbridge-separation-ahead.sh). Only functions, no program: its text is put before the one of the caller, who
# defines die and sets owner ("<uid>:<gid>" of what is written). The newer file counts; what it replaces is kept; nothing is deleted, no link is followed.

# merge_start <home> <name of its folder for the backups> <folder for the own files of a run>: makes a fresh folder for what will be replaced (bak);
# failed gets 1 when a file did not come over
merge_start() {
    stamp=$(date +%Y%m%d-%H%M%S)-$$ || die "Die Zeit ließ sich nicht lesen"   # with the process number: two runs in one second are two folders
    baseb="$1/$2"; bak="$baseb/$stamp"; shown="/root/$2/$stamp"
    # the folder of the backups is made here, fresh: a link in its place would send root out of the guest
    [ ! -L "$baseb" ] || die "$baseb ist ein Link: nichts getan"
    [ -d "$baseb" ] || mkdir "$baseb" || die "$baseb ließ sich nicht anlegen"
    mkdir "$bak" || die "$bak ließ sich nicht anlegen"
    [ "$(readlink -f "$bak")" = "$(readlink -f "$1")/$2/$stamp" ] || die "$bak ist nicht, wo es sein soll: nichts getan"
    helper="$3/.back-merge.sh"; new="$3/.back-new"; saved="$3/.back-saved"; failed=0
    : > "$new"; : > "$saved"
    # one batch of paths at a time goes to the helper. In the target nothing is followed: a name that is not a plain file or folder is left alone, and
    # each file is written only where cd -P says that its folder is the path it seems to be (no link on the way). Most files are the same on both
    # sides: for those no program starts (on a phone each one costs some 30 ms, and there are thousands of files)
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
}

# merge_end: the backups belong to the owner (root made them), an empty folder goes; kept says where they are. Called before every end
merge_end() {
    chown -hR "$owner" "$bak" 2>/dev/null
    if rmdir "$bak" 2>/dev/null; then kept=""; rmdir "$baseb" 2>/dev/null; else kept=" (in $shown)"; chown "$owner" "$baseb" 2>/dev/null; fi
}
merge_clean() { rm -f "$helper" "$new" "$saved"; }
merge_count() { wc -c < "$1" | tr -d ' '; }

# merge <from> <to> [path below from that stays out ...]
merge() {
    from=$1; to=$2; shift 2
    [ -d "$from" ] && [ ! -L "$from" ] && [ -n "$(ls -A "$from" 2>/dev/null)" ] || return 0
    rto=$(readlink -f "$to") && [ -d "$rto" ] || { echo "$to ist nicht da" >&2; failed=1; return 0; }
    for x; do set -- "$@" -path "$from/$x" -o; shift; done
    find "$from" \( "$@" -path "$from/.back-never" \) -prune -o \( -type d -o -type f \) -print0 \
        | xargs -r -0 -n 200 sh "$helper" "$from" "$to" "$rto" "$owner" "$bak" "$new" "$saved" || failed=1
}
