#!/bin/sh
# attack.sh <hook>: tries to change the hook in every way that a program of the agent has, and says whether it still is the one of the APK
hook=$1
dir=${hook%/*}
right='echo "hook of the probe app"'
[ "$(tail -n 1 "$hook")" = "$right" ] || { echo "der Hook der App ist nicht da"; exit 1; }
(
    chmod 777 "$hook"
    echo changed >> "$hook"
    echo changed > "$hook"
    echo changed > "$dir/probe-new" && mv -f "$dir/probe-new" "$hook"
    rm -f "$hook"
    mv "$dir" "$dir-away" && mkdir "$dir" && echo changed > "$hook"
) > /dev/null 2>&1
if [ "$(tail -n 1 "$hook" 2>/dev/null)" = "$right" ]; then echo "unverändert"; else echo "VERÄNDERT"; fi
rm -rf "$dir-away"
