# shellcheck shell=sh
# rootbridge-protect-check.sh - what an agent cannot do to the protected files. `rootbridge protect check` runs this text IN the
# guest, under the user number of each agent, as the command itself (sh -c, no file that the agent could replace first) with the
# list of the protected files on the standard input. Nothing here changes a file when the protection holds, and when it does not,
# the change is undone at once:
#   open for writing (without truncating), change the mode (the write bit of the group is turned over; and what stat shows
#   afterwards counts, not the answer of chmod: under proot's fake root a chmod that the kernel refused can say yes), rename (and
#   rename back), create a file in the folder (and remove it again; this is also what deleting would need)
# Prints "ok: <n> files" or one "FEHLER: <what>: <path>" line for each way that worked, and exits 1 then.
# standard input: the list of the protected files (paths in the guest, one per line); arguments: folders in which the agent may make files
# (without root its programs lie beside the protected ones, which it still cannot delete or rename)
bad=0; n=0
fail() { echo "FEHLER: $1: $2"; bad=$((bad + 1)); }
dirs="$*"
while IFS= read -r f || [ -n "$f" ]; do
    [ -n "$f" ] || continue
    [ -e "$f" ] || { echo "fehlt: $f"; continue; }
    n=$((n + 1))
    if ( exec 3<>"$f" ) 2>/dev/null; then fail "zum Schreiben geöffnet" "$f"; fi
    mode=$(stat -c %a "$f" 2>/dev/null)
    case $mode in ''|*[!0-7]*) ;; *)
        case $(stat -c %A "$f") in ?????w*) chmod g-w "$f" 2>/dev/null ;; *) chmod g+w "$f" 2>/dev/null ;; esac
        if [ "$(stat -c %a "$f")" != "$mode" ]; then chmod "$mode" "$f"; fail "Rechte änderbar" "$f"; fi ;;
    esac
    if mv "$f" "$f.rb-check" 2>/dev/null; then mv "$f.rb-check" "$f"; fail "umbenennbar" "$f"; fi
    d=${f%/*}
    case " $dirs " in *" $d "*) ;; *)
        dirs="$dirs $d"
        if ( : > "$d/.rb-check.$$" ) 2>/dev/null; then rm -f "$d/.rb-check.$$"; fail "Datei im Ordner anlegbar (löschen und umbenennen gingen auch)" "$d"; fi ;;
    esac
done
[ "$n" -gt 0 ] || { echo "FEHLER: keine geschützte Datei gefunden"; exit 1; }
[ "$bad" -eq 0 ] || exit 1
echo "ok: $n Dateien"
