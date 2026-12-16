#!/bin/sh
# mu300-boot-watchdog: if the system just installed does not come up, go back
# to the one that did. The deploy tool writes the previous system's name into
# <disk>/.mu300/try-boot; mu300-boot-ok removes it once the box is reachable
# (sshd running and the LAN addressed). A device like this has no keyboard and
# no console, so a bad image otherwise means opening the case.
set -euo pipefail
D=${MU300_DISK:-/mnt/mu300-disk}
WAIT=${MU300_WATCHDOG_SECONDS:-600}
[ -f "$D/.mu300/try-boot" ] || exit 0
prev=$(cat "$D/.mu300/try-boot")
case $prev in ''|*[!a-z0-9]*) echo "mu300-boot-watchdog: bad previous system '$prev'" >&2; exit 0 ;; esac
i=0
while [ "$i" -lt "$WAIT" ]; do
    [ -e /run/mu300-boot-ok ] && exit 0
    sleep 5
    i=$((i + 5))
done
[ -e /run/mu300-boot-ok ] && exit 0
# The previous system's directory is removable (reclaiming space on the disk is
# a normal thing to do): reverting to a name that is no longer there would leave
# the board with nothing to boot, and no backstop below this one.
[ -d "$D/$prev" ] || {
    echo "mu300-boot-watchdog: $prev is gone, clearing try-boot and leaving boot-os alone" >&2
    rm -f "$D/.mu300/try-tries" "$D/.mu300/try-boot"
    exit 0
}
echo "mu300-boot-watchdog: $WAIT s without boot-ok, going back to $prev" >&2
printf '%s\n' "$prev" > "$D/.mu300/boot-os.new"
mv "$D/.mu300/boot-os.new" "$D/.mu300/boot-os"
rm -f "$D/.mu300/try-boot"
sync
systemctl reboot
