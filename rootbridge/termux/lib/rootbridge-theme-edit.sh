# shellcheck shell=sh
# rootbridge-theme-edit.sh <light|dark> <file> - sets the light or dark part of "base" in the custom theme "Auto epaper"
# (epaper.json), keeps the variant (-daltonized, -ansi) and the rest of the file. `rootbridge theme` runs it on the file of the
# shared guest from Termux, and for the separated guest IN the guest under the user number of Claude (the file is Claude's: nobody
# else touches a place that an agent controls).
# Exit: 0 the file was changed, 3 nothing to change (no file, no known base, already that base), 1 the change failed, 2 usage
want=${1:-}; f=${2:-}
case $want in light|dark) ;; *) exit 2 ;; esac
[ -n "$f" ] || exit 2
[ -f "$f" ] && [ ! -L "$f" ] || exit 3
cur="$(grep -o '"base"[[:space:]]*:[[:space:]]*"[a-z-]*"' "$f" | head -n 1 | sed 's/.*"\([a-z-]*\)"$/\1/')"
case "$cur" in
    light|dark|light-daltonized|dark-daltonized|light-ansi|dark-ansi) ;;
    *) exit 3 ;;
esac
variant="${cur#light}"; variant="${variant#dark}"   # "", -daltonized or -ansi
new="$want$variant"
[ "$new" != "$cur" ] || exit 3
tmp="$f.tmp.$$"
sed 's/\("base"[[:space:]]*:[[:space:]]*"\)'"$cur"'"/\1'"$new"'"/' "$f" > "$tmp" && mv -f "$tmp" "$f" || { rm -f "$tmp"; exit 1; }
