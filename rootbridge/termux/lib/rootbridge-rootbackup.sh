# shellcheck shell=sh
# rootbridge-rootbackup.sh - the backups of what root commands change. It runs as Android root: rootbridge-daemon and
# `rootbridge root-restore` hand this text to `su -c`. Only Android's own tools (toybox), never programs of Termux, which
# the Termux user (and so a guest that reached it) could have changed.
#
# stdin: the mode, the folder of the backups, then
#   save       the lines of rootbridge-rootbackup.py ("<kind> <path pattern>"), an empty line, the command
#              -> a line "rootbackup <id>", "rootbackup -" when none of the files is there (yet): the daemon runs the
#                 command only with this line. Before it "notsaved <path>" for each line with "?" whose files were too large:
#                 the path as the command names it, a link on the phone or a pattern may lead to others
#   list       -> one line per backup: id and the first line of the command
#   show       <id> -> the command and the saved files
#   restore    <id>: what is there now is saved first, then files, owners, modes and SELinux labels come back
# A backup is a folder with command, plan (the lines), files.tar (files: their names), owners (the saved "m" and "r"
# paths), meta (mode, owner, group, label and name of every file) and types (the kind of each of them, line by line beside
# meta: the first letter of ls -l).
[ ! -d /system/bin ] || PATH=/system/bin:/system/xbin   # on Android its own tools only (elsewhere: the tests)
export PATH
umask 077
set -f                  # patterns are expanded only where wanted
limit_kb=51200          # of one backup
keep_days=30
dir=""                  # the backup that is being written
literal=""              # set: the paths of the lines are names, not patterns
tab=$(printf '\t')
newline='
'
unwritten="Die Sicherung ließ sich nicht schreiben (Speicher voll?)"    # every write is checked before "rootbackup"
odd_name="Ein Dateiname mit Zeilenumbruch lässt sich nicht sichern"     # in the lists it would be two names
label=%C                # the SELinux label for stat; without SELinux (the tests) stat fails on it or says words, not a label
case $(stat -c %C / 2>/dev/null) in ''|'?'|*[[:space:]]*) label='?' ;; esac

fail() {
    echo "$*"
    [ -z "$dir" ] || rm -rf "$dir"
    exit 1
}

# add_content <path>: its content goes into the backup, named without links in its folders (a restore then writes where
# the file really is); a link is saved as a link, and with through=1 the file it points to as well
add_content() {
    folder=${1%/*}
    folder=$(readlink -f "${folder:-/}")
    path="${folder%/}/${1##*/}"
    case $path in *"$newline"*) fail "$odd_name: $path" ;; esac
    case "$base/" in "${path%/}"/*) fail "Die Sicherung würde sich selbst einschließen: $path" ;; esac
    case "$path/" in "$base"/*) fail "Der Befehl ändert die Sicherungen selbst: $path" ;; esac
    case $names in
        *"$newline$path$newline"*) ;;     # it is in there already: a file that two lines name counts once
        *)  names=$names$path$newline
            if [ -n "$extra" ]; then
                extra_fits || return 0
            else
                kb=$(du -sk "$path" 2>/dev/null)
                kb=${kb%%[!0-9]*}
                total=$((total + ${kb:-0}))
            fi
            found=1
            [ "$total" -le "$limit_kb" ] || fail "Mehr als $((limit_kb / 1024)) MB zu sichern (bei $path)"
            printf '%s\n' "${path#/}" >> "$dir/files" || fail "$unwritten" ;;
    esac
    if [ -n "$through" ] && [ -L "$path" ] && [ -f "$path" ]; then add_content "$(readlink -f "$path")"; fi
}

# archive_size: the bytes of an archive of the names on stdin, cut off behind the limit
archive_size() {
    cat > "$dir/sizing" || fail "$unwritten"
    tar -cf - -C / -T "$dir/sizing" 2>/dev/null | head -c $((limit_kb * 1024 + 1)) | wc -c
    rm "$dir/sizing"
}

# extra_fits: 1 when $path has no room in the archive any more; then $said counts as not saved
extra_fits() {
    if [ -d "$path" ] && [ ! -L "$path" ]; then
        size=$(printf '%s\n' "${path#/}" | archive_size) || fail "$unwritten"
    else
        size=$(stat -c %s "$path") || fail "Nicht lesbar: $path"
        [ ${#size} -le 9 ] || size=999999999            # the shell of Android counts with 32 bits
        size=$((size + 2048 + 4 * ${#path}))            # with its header, a long name and the rest of the last block
    fi
    if [ $((used + size)) -le $((limit_kb * 1024)) ]; then used=$((used + size)); return 0; fi
    case $newline$skipped in *"$newline$said$newline"*) ;; *) skipped=$skipped$said$newline ;; esac
    return 1
}

# add_meta <path> [-prune]: mode, owner, group and SELinux label of the path and (without -prune) of all below it, and its kind
add_meta() {
    [ -z "$(find "$@" -path "*$newline*" -print)" ] || fail "$odd_name (in $1)"
    find "$@" -exec stat -c "%A %a %u %g $label %n" {} + > "$dir/meta.new" || fail "Besitzer und Rechte nicht festgehalten: $1"
    cut -c1 "$dir/meta.new" >> "$dir/types" && cut -d' ' -f2- "$dir/meta.new" >> "$dir/meta" && rm "$dir/meta.new" \
        || fail "$unwritten"
}

# add_owners <m|r> <path> [-prune]: add_meta for a line that a restore needs again
add_owners() {
    found=1
    printf '%s %s\n' "$1" "$2" >> "$dir/owners" || fail "$unwritten"
    shift
    add_meta "$@"
}

# device <path>: its filesystem; of what the command only makes, the one of the nearest folder above it that is there
device() {
    near=$1
    while [ -n "$near" ] && [ ! -e "$near" ]; do near=${near%/*}; done
    stat -c %d "${near:-/}"
}

# save_file <kind> <file>: one file of a line (the kinds: rootbridge-rootbackup.py)
save_file() {
    f=$2
    if [ "$1" = v ]; then   # mv of $from to $f; to another filesystem it copies, and toybox then writes through a link
        [ ! -d "$f" ] || f=$f/${from##*/}
        [ -L "$f" ] && [ -f "$f" ] && [ "$(device "$from")" != "$(device "${f%/*}/")" ] || return 0
        add_content "$(readlink -f "$f")"
        return 0
    fi
    [ -e "$f" ] || [ -L "$f" ] || return 0          # not there (yet): nothing to save
    if [ "$1" = T ]; then copy_tree "$from" "$f"; return 0; fi
    case $f in */) f=$(readlink -f "$f") ;; esac    # name/: rm -r then removes what a link there points to
    case $1 in
        [nN]) [ ! -d "$f" ] || return 0 ;;                    # a folder as destination, also a link to one: the command writes into it
        [mr]) [ -e "$f" ] || return 0 ;;                      # a link to nothing has no owner or mode
        l) [ -L "$f" ] || return 0 ;;                         # ln -n: only a link there is replaced itself
    esac
    case $1 in [FNC]) through=1 ;; *) through="" ;; esac      # a capital: the command writes through a link
    case $1 in
        m) add_owners m "$(readlink -f "$f")" -prune ;;
        r) add_owners r "$(readlink -f "$f")" ;;
        *) add_content "$f" ;;
    esac
}

# copy_tree <source folder> <target>: cp -r merges the folder into one that is there: each file that it overwrites,
# also through a link there, and owner and mode of the folders
copy_tree() {
    [ -z "$(find "$1" -path "*$newline*" -print)" ] || fail "$odd_name (in $1)"
    tree=$(find "$1") || fail "Nicht lesbar: $1"
    top=$1
    target=$2
    IFS=$newline
    for inner in $tree; do
        t=$target${inner#"$top"}
        if [ ! -d "$inner" ] || [ -L "$inner" ]; then
            save_file C "$t"
        elif [ -d "$t" ]; then
            save_file m "$t"
        fi
    done
    unset IFS
}

# holds <condition> <path>: +d a folder is there, -d none is; +D and -D: a link to a folder is none; +e something is there,
# -e nothing is
holds() {
    there=-
    case $1 in
        ?e) if [ -e "$2" ] || [ -L "$2" ]; then there=+; fi ;;
        ?d) if [ -d "$2" ]; then there=+; fi ;;
        ?D) if [ -d "$2" ] && [ ! -L "$2" ]; then there=+; fi ;;
    esac
    [ "$1" = "$there${1#?}" ]
}

# save_matches <kind> <pattern>: save_file for each file that the pattern matches, else for the pattern itself
save_matches() {
    if [ -n "$literal" ]; then save_file "$1" "$2"; return; fi
    matched=$1
    wanted=$2
    set +f; IFS=
    set -- $wanted
    set -f; unset IFS
    [ "$1" = "$wanted" ] || [ ! -e "$wanted" ] || set -- "$wanted" "$@"    # a name with [ ] in it
    for match in "$@"; do save_file "$matched" "$match"; done
}

save() {
    mkdir -p "$base" || fail "Ordner für die Sicherungen nicht anzulegen: $base"
    base=$(readlink -f "$base")
    stamp=$(date +%Y%m%d-%H%M%S)-$$
    new="$base/.$stamp"     # in the making: list and restore see a backup only when it is complete
    mkdir "$new" || fail "Ordner für die Sicherung nicht anzulegen: $new"
    dir=$new
    : > "$dir/plan"
    : > "$dir/files"
    : > "$dir/owners"
    : > "$dir/meta"
    : > "$dir/types"
    while IFS= read -r line && [ -n "$line" ]; do printf '%s\n' "$line" >> "$dir/plan" || fail "$unwritten"; done
    cat > "$dir/command" || fail "$unwritten"
    total=0
    names=$newline      # the paths in "files"
    found=""            # something is saved
    skipped=""          # what was too large of the lines with "?"
    save_lines
    while IFS= read -r name; do add_meta "/$name"; done < "$dir/files"
    kb=$(du -sk "$dir/meta")
    [ $((total + ${kb%%[!0-9]*})) -le "$limit_kb" ] || fail "Mehr als $((limit_kb / 1024)) MB zu sichern"
    if grep -q "^?$tab" "$dir/plan"; then    # they get the room that is left
        cp "$dir/files" "$dir/before" || fail "$unwritten"
        used=10240                              # the end of an archive
        [ ! -s "$dir/files" ] || used=$(archive_size < "$dir/files") || fail "$unwritten"
        save_lines extra
        tail -n +$(($(wc -l < "$dir/before") + 1)) "$dir/files" > "$dir/added" || fail "$unwritten"
        while IFS= read -r name; do add_meta "/$name"; done < "$dir/added"
        rm "$dir/before" "$dir/added"
        [ -z "$skipped" ] || printf '%s' "$skipped" | sed 's/^/notsaved /; s/\[\([[*?]\)\]/\1/g'
    fi
    if [ -z "$found" ]; then
        rm -rf "$dir"
        echo "rootbackup -"
        return 0
    fi
    [ -s "$dir/meta" ] || fail "Besitzer und Rechte ließen sich nicht lesen"
    if [ -s "$dir/files" ]; then
        sort -u "$dir/files" -o "$dir/files" || fail "$unwritten"
        # cut off at the limit: a file with holes is small for du, but not in the archive
        max=$((limit_kb * 1024))
        { tar -cf - -C / -T "$dir/files" || : > "$dir/failed"; } | head -c $((max + 1)) > "$dir/files.tar" \
            || fail "$unwritten"
        [ "$(stat -c %s "$dir/files.tar")" -le "$max" ] || fail "Mehr als $((limit_kb / 1024)) MB zu sichern"
        [ ! -e "$dir/failed" ] || fail "tar ist gescheitert"
    fi
    mv "$dir" "$base/$stamp" || fail "$unwritten"
    echo "rootbackup $stamp"
}

# save_lines [extra]: the files of the lines without "?" (extra: of those with it)
save_lines() {
    extra=${1:-}
    while IFS= read -r line; do
        case $line in
            "?$tab"*) [ -n "$extra" ] || continue; line=${line#*"$tab"} ;;
            *) [ -z "$extra" ] || continue ;;
        esac
        while :; do     # the conditions in front of a line
            case $line in [-+][dDe]" "*) ;; *) break ;; esac
            pattern=${line%%"$tab"*}
            holds "${pattern%% *}" "${pattern#* }" || continue 2
            line=${line#*"$tab"}
        done
        kind=${line%% *}
        pattern=${line#* }
        said=${pattern%%"$tab"*}
        case $kind in
            [cCvVwW]) into=${pattern%%"$tab"*}            # "<destination> TAB <source>"
                   if [ "$kind" = V ] || [ "$kind" = W ]; then
                       pattern=${pattern#*"$tab"}
                       link_folder=${pattern%%"$tab"*}
                   fi
                   set +f; IFS=
                   set -- ${pattern#*"$tab"}            # the sources that match, else the pattern itself
                   set -f; unset IFS
                   for from in "$@"; do
                       name=${from##*/}
                       case $name in                            # the name of a file that is there is no pattern
                           *[[*?]*) if [ -e "$from" ]; then
                                        name=$(printf '%s\n' "$name" | sed 's/[[*?]/[&]/g')
                                    elif [ ! -L "$from" ] && [ -d "${from%/*}" ]; then
                                        continue        # a pattern that matches nothing in a folder that is there: cp copies nothing
                                    fi ;;
                       esac
                       case $kind in [vV]) [ -e "$from" ] || continue ;; esac    # mv has nothing to move
                       case $kind in
                           [vw]) save_matches v "$into" ;;
                           [VW]) [ "$(device "$from")" = "$(device "$link_folder/")" ] || case $into in
                                  */) save_matches N "$into$name" ;;
                                  *) save_matches N "$into" ;;
                              esac ;;
                           *) case $name in .|..) continue ;; esac      # .* matches these too
                              tree_kind=$kind                           # T: cp of a folder, file by file
                              if [ "$kind" = C ] && [ -d "$from" ]; then tree_kind=T; fi
                              save_matches "$tree_kind" "$into/$name" ;;    # what has its name in the destination
                       esac
                   done ;;
            *) save_matches "$kind" "$pattern" ;;
        esac
    done < "$dir/plan"
}

# load: reads the id and sets old to that backup
load() {
    IFS= read -r id
    case "$id" in ''|*[!0-9-]*) fail "Keine Sicherung: $id" ;; esac
    old="$base/$id"
    [ -f "$old/plan" ] || fail "Keine Sicherung: $id"
}

# in_files <name>: files.tar of the backup brings it back (it, or a folder above it, was saved with its content)
in_files() {
    rel=${1#/}
    while [ -n "$rel" ]; do
        grep -qxF -- "$rel" "$old/files" && return 0
        case $rel in */*) rel=${rel%/*} ;; *) rel="" ;; esac
    done
    return 1
}

restore() {
    load
    # a folder that was swapped for a link since would lead the writes of root somewhere else (of a folder that is gone,
    # the nearest one that is there counts)
    cut -d' ' -f5- "$old/meta" | sed 's|/[^/]*$||; s|^$|/|' | sort -u | while IFS= read -r folder; do
        case $folder in /*) ;; *) exit 1 ;; esac      # a name that is no path would never come to an end below
        while [ "$folder" != / ] && [ ! -e "$folder" ] && [ ! -L "$folder" ]; do folder=${folder%/*}; folder=${folder:-/}; done
        [ "$(readlink -f "$folder")" = "$folder" ] || exit 1
    done || fail "Nichts wiederhergestellt: ein Ordner von damals ist jetzt eine Verknüpfung"
    # a saved mode must not go onto a name of another kind now (0644 of a file onto the folder that stands there takes its
    # search right, 777 of a link onto a file). Only a link and a file may have swapped where files.tar brings the name back:
    # that is what it undoes. Backups made before there were types are restored without this check.
    if [ -s "$old/types" ]; then
        (
            while IFS= read -r line; do
                IFS= read -r kind <&3 || exit 1
                name=${line#* * * * }
                [ -e "$name" ] || [ -L "$name" ] || continue
                is=$(stat -c %A "$name" | cut -c1)
                [ "$is" = "$kind" ] || { [ "$is" != d ] && [ "$kind" != d ] && in_files "$name"; } || exit 1
            done
        ) < "$old/meta" 3< "$old/types" \
            || fail "Nichts wiederhergestellt: ein Name hat jetzt eine andere Art (Ordner statt Datei oder umgekehrt)"
    fi
    limit_kb=1048576        # what is there now may be large: the very mistake that is undone
    # exactly what is about to be written over, as it is now: the saved paths, not the patterns of the command
    now=$({ sed 's|^|f /|' "$old/files"; cat "$old/owners"; echo; echo "root-restore $id"; } | { literal=1; save; }) \
        || fail "Nichts wiederhergestellt, der jetzige Stand ließ sich nicht sichern: $now"
    undo=""
    if [ "$now" != "rootbackup -" ]; then
        echo "Jetziger Stand vorher gesichert: ${now##*rootbackup }"
        undo=" Was schon geschrieben ist, holt rootbridge root-restore ${now##*rootbackup } zurück."
    fi
    rc=0
    if [ -f "$old/files.tar" ]; then
        # before anything is written: a name that has another kind now (a folder where a file was, a file where a folder
        # was) makes the extraction fail half way, after it has written over the files before it
        tar -tf "$old/files.tar" | while IFS= read -r entry; do
            case $entry in
                */) [ ! -e "/${entry%/}" ] || [ -d "/${entry%/}" ] || exit 1 ;;
                *)  [ ! -d "/$entry" ] || [ -L "/$entry" ] || exit 1 ;;
            esac
        done || fail "Nichts wiederhergestellt: ein Name hat jetzt eine andere Art (Ordner statt Datei oder umgekehrt)"
        # when the extraction fails all the same, the saved owners and modes must not go onto what is there now
        tar -xpf "$old/files.tar" -C / --numeric-owner \
            || fail "Wiederherstellung abgebrochen: Entpacken gescheitert, Besitzer und Rechte wurden nicht gesetzt.$undo"
    fi
    while IFS= read -r line; do
        name=${line#* * * * }
        if [ -L "$name" ]; then     # a link has no mode of its own, but an owner and a label (chown -R, restorecon -R set them on it)
            set -- $line
            [ "$(stat -c %u:%g "$name")" = "$2:$3" ] || chown -h "$2:$3" "$name" || rc=1
            [ "$4" = "?" ] || [ "$(stat -c "$label" "$name")" = "$4" ] || chcon -h "$4" "$name" || rc=1
            continue
        fi
        if [ ! -e "$name" ]; then echo "Fehlt, nicht wiederhergestellt: $name"; rc=1; continue; fi
        # only where something differs: shared storage takes no owner or label, and need not
        [ "$(stat -c "%a %u %g $label" "$name")" != "${line%" $name"}" ] || continue
        set -- $line        # mode, owner, group, label
        # chown first: it clears setuid bits; only where owner or group differ: chown also clears file capabilities
        { [ "$(stat -c %u:%g "$name")" = "$2:$3" ] || chown "$2:$3" "$name"; } && chmod "$1" "$name" || rc=1
        [ "$4" = "?" ] || chcon "$4" "$name" || rc=1
    done < "$old/meta"
    [ "$rc" = 0 ] || fail "Wiederhergestellt, aber mit Fehlern (oben)"
    echo "Wiederhergestellt. Dateien, die es vorher nicht gab, bleiben."
}

IFS= read -r mode
IFS= read -r base
case $mode in
    save)   # the old ones go first: nothing comes after the line that confirms the backup
        find "$base" -mindepth 1 -maxdepth 1 -mtime +$keep_days -exec rm -rf {} + 2>/dev/null
        save ;;
    list)
        set +f
        for d in "$base"/*; do
            [ -f "$d/command" ] && printf '%s  %s\n' "${d##*/}" "$(head -n 1 "$d/command")"
        done | tr -d '\000-\010\013-\037' ;;     # nothing in a command or a name steers the terminal
    show)
        load
        {
            echo "Befehl:"
            cat "$old/command"
            echo
            echo "Gesichert:"
            cut -d' ' -f5- "$old/meta" | sort -u
        } | tr -d '\000-\010\013-\037' ;;
    restore) restore ;;
    *) fail "Unbekannt: $mode" ;;
esac
exit 0
