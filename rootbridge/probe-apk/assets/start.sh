#!/bin/sh
# The main process of the guest: Python for the windows (this also tests packages and network), then a sign of life every 30 seconds.
# Without network it ends, and the next start tries again.
[ -e /root/ready ] || { apk add --no-cache python3 && python3 -c pass && touch /root/ready; } || exit 1
n=0
while :; do
    net=
    if [ $((n % 10)) = 0 ]; then
        wget -q -T 10 -O /dev/null https://dl-cdn.alpinelinux.org/alpine/ && net=online || net=offline
    fi
    echo "$(date +%s) $net" >> /root/heartbeat
    n=$((n + 1))
    sleep 30
done
