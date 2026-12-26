#!/usr/bin/env bash
# make-guest-files.sh <folder> - the hooks, settings and programs of Rootbridge for the guest in an app, which the agent must not change.
#
# Android unpacks only files with a name like lib*.so, into a folder that the app itself cannot write. So each file gets such a name there, and
# librbfiles.so says where it belongs: one line per file, "<name> <path in the guest> <variant>". A file with the variant - is always there; of the
# others Termux names the ones for a start (rootbridge, app_files), Guest.java puts them over their places in the guest.
#
# The files are the ones that guest/install-guest.sh installs, made by itself in an empty folder. The settings of Claude Code depend on
# four switches: there is one file for each combination that can be.
set -euo pipefail

here=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
out=${1:?"usage: make-guest-files.sh <folder>"}
guest="$here/../guest"
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
: > "$out/librbfiles.so"

# add <file> <path in the guest> <variant>
add() {
    local name
    name="librbf-$(basename "$2").so"
    [ "$3" = - ] || name="librbf-$3-$(basename "$2").so"
    [ ! -e "$out/$name" ] || { echo "two files with the name $name" >&2; exit 1; }
    cp "$1" "$out/$name"
    echo "$name $2 $3" >> "$out/librbfiles.so"
}

# install <folder> <codex> <review> <mods> <speak> (yes or no), each one whole
install() {
    local root="$1"
    mkdir -p "$root/usr/bin" "$root/root"
    ln -s "$(command -v python3)" "$root/usr/bin/python3"      # the settings name the Python of the guest
    # OpenCode reviews here, or nobody does: so the hook does not depend on the switch for Codex
    HOME="$root/root" bash "$guest/install-guest.sh" --src "$guest" --root "$root" --autonomous no --claude yes --codex "$2" --opencode "$3" \
        --reviewers opencode --mods "$4" --voice yes --speak "$5" --language de < /dev/null > "$work/log" 2>&1 || { cat "$work/log" >&2; exit 1; }
}

for codex in yes no; do for review in yes no; do for mods in yes no; do for speak in yes no; do
    [ "$codex $review" != "yes no" ] || continue       # with Codex the commits are always reviewed (install-guest.sh)
    name=settings
    for switch in codex review mods speak; do [ "${!switch}" = no ] || name+="-$switch"; done
    install "$work/$name" "$codex" "$review" "$mods" "$speak"
    add "$work/$name/etc/claude-code/managed-settings.json" /etc/claude-code/managed-settings.json "$name"
done; done; done; done

all="$work/settings-codex-review-mods-speak"
for language in de en; do
    echo "$language" > "$work/language"
    add "$work/language" /usr/local/lib/termux-rootbridge/language "language-$language"
done
: > "$work/empty"
add "$work/empty" /usr/local/lib/termux-rootbridge/no-microphone no-microphone
# everything else of the list for `rootbridge update`, but the configuration (it comes with each start) and your voice
while IFS= read -r path; do
    case $path in ''|'#'*|/etc/termux-rootbridge.conf|/root/*) continue ;; esac
    [ -e "$all$path" ] || { echo "$path is in guest-sync.list, but install-guest.sh did not make it" >&2; exit 1; }
    while IFS= read -r file; do
        case ${file#"$all"} in */managed-settings.json|*/termux-rootbridge/language) continue ;; esac
        add "$file" "${file#"$all"}" -
    done < <(find "$all${path%/}" -type f | sort)
done < "$here/../termux/lib/guest-sync.list"
echo "$(wc -l < "$out/librbfiles.so") files for the guest"
