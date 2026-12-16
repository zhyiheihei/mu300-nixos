#!/bin/sh
# mu300-try-boot: a system installed by mu300-deploy that does not survive
# counting boots goes back to the one it replaced.
#
# mu300-boot-watchdog covers the case where the new system comes up and stays
# up but is never reachable: it waits 600 s and then reverts. It cannot cover a
# system that resets before those 600 s are over - the board powers off on the
# Wi-Fi chip's first AP bring-up often enough (docs/RECOVERY.md) that a bad
# image turns into a reset loop in which the watchdog never gets to run. The
# initramfs' own backstop (.mu300/boot-tries) is disabled on this board: both
# the misc slot is marked successful and .mu300/boot-lock exists, so LK never
# falls back to Android and nothing counts.
#
# So this runs as early as userspace exists, once per boot, and reverts on the
# boot after the last allowed attempt. The count is cleared by mu300-reachable
# as soon as the system is up, the same way it clears try-boot.
#
# Environment (the test uses these; the unit does not set them):
#   MU300_DISK              the Linux filesystem, default /mnt/mu300-disk
#   MU300_TRY_ATTEMPTS      boots a new system gets before it is reverted
# Arguments, when the system is reverted: the reboot command to run (the unit
# passes "systemctl reboot"). Without arguments nothing is rebooted.
set -euo pipefail
D=${MU300_DISK:-/mnt/mu300-disk}
T=$D/.mu300
[ -f "$T/try-boot" ] || exit 0
prev=$(cat "$T/try-boot")
case $prev in '' | *[!a-z0-9]*) echo "mu300-try-boot: unusable previous system '$prev'" >&2; exit 0 ;; esac
max=${MU300_TRY_ATTEMPTS:-$(cat "$T/try-attempts" 2>/dev/null || echo 3)}
case $max in '' | *[!0-9]*) max=3 ;; esac
n=$(cat "$T/try-tries" 2>/dev/null || echo 0)
case $n in '' | *[!0-9]*) n=0 ;; esac
n=$((n + 1))
printf '%s\n' "$n" > "$T/try-tries"
sync
if [ "$n" -le "$max" ]; then
    echo "mu300-try-boot: $n of $max boots with $prev waiting in .mu300/try-boot"
    exit 0
fi
# The system this one replaced has to still be there: reverting to a directory
# that does not exist would leave the board with nothing to boot at all.
if [ ! -d "$D/$prev" ]; then
    echo "mu300-try-boot: $prev is gone, clearing try-boot and leaving boot-os alone" >&2
    rm -f "$T/try-tries" "$T/try-boot"
    exit 0
fi
echo "mu300-try-boot: $n boots and this system never came up, going back to $prev" >&2
printf '%s\n' "$prev" > "$T/boot-os.new"
mv "$T/boot-os.new" "$T/boot-os"
rm -f "$T/try-boot" "$T/try-tries"
sync
if [ $# -gt 0 ]; then
    exec "$@"
fi
exit 0
