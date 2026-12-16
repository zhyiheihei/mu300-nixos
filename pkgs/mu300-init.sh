#!@bash@
# PID 1 of the NixOS system directory on a ZTE F50 / MU300.
#
# The project's initramfs mounts the system directory and switch_roots into
# this file. NixOS's stage-2 script does the rest, but it is a plain shell
# script that ends in `exec systemd`: when anything before that fails there is
# no console and no network to see why, and the board reboots into an Android
# that cannot mount its /data any more. So every step is logged to the disk and
# to kmsg, and a boot that does not come up gets a rescue shell on the USB
# gadget instead.

set -u

T="@toplevel@"
BB="@busybox@"
LOG=/mu300-init.log

say() {
    printf '%s mu300-init: %s\n' "$("$BB" cut -d' ' -f1 /proc/uptime 2>/dev/null || echo -)" "$*" >> "$LOG" 2>/dev/null
    printf '<6>mu300-init: %s\n' "$*" > /dev/kmsg 2>/dev/null
}

# A listening socket on port 2222, read from /proc: busybox netstat is not in
# the closure's applet set and printed nothing, which made every boot look
# like a boot without sshd.
sshd_listening() {
    "$BB" grep -qE ":@sshport@ [0-9A-F]{8}:0000 0A" /proc/net/tcp /proc/net/tcp6 2>/dev/null
}

# The initramfs moves /proc, /dev, /sys and /run into the new root; mount only
# what is missing, so nothing is stacked on top of it. Every external command
# goes through busybox: the initramfs PATH did not resolve `sleep`, and the
# watchdog below fired at once instead of after 180 s.
"$BB" mountpoint -q /proc || "$BB" mount -n -t proc proc /proc 2>/dev/null
"$BB" mountpoint -q /sys || "$BB" mount -n -t sysfs sysfs /sys 2>/dev/null
"$BB" mountpoint -q /dev || "$BB" mount -n -t devtmpfs devtmpfs /dev 2>/dev/null
"$BB" mountpoint -q /run || "$BB" mount -n -t tmpfs tmpfs /run 2>/dev/null
"$BB" mount -n -o remount,rw / 2>/dev/null

rescue() {
    say "rescue: $1"
    "$BB" ip link set usb0 up 2>/dev/null
    "$BB" ip addr replace @lanAddress@/24 dev usb0 2>/dev/null
    "$BB" telnetd -b @lanAddress@ -p 23 -l "@bash@" 2>/dev/null
    while :; do "$BB" sleep 3600; done
}

say "start root=$("$BB" awk '$2 == "/" { print $1 }' /proc/mounts 2>/dev/null)"

if [ ! -x "$T/init" ]; then
    if [ -f /etc/mu300/rescue ]; then
        rescue "no $T/init"
    fi
    say "no $T/init; unauthenticated rescue disabled"
    while :; do "$BB" sleep 3600; done
fi

# A boot that never opens sshd is a boot nobody can look at, and the board has
# no console. The shell is an unauthenticated root telnet on the USB gadget, so
# it is armed only while /etc/mu300/rescue exists in the image.
if [ -f /etc/mu300/rescue ]; then
    (
        "$BB" sleep 180
        if sshd_listening; then
            say "sshd is listening"
        else
            say "no sshd after 180 s"
            "$BB" ip link set usb0 up 2>/dev/null
            "$BB" ip addr replace @lanAddress@/24 dev usb0 2>/dev/null
            "$BB" telnetd -b @lanAddress@ -p 23 -l "@bash@" 2>/dev/null
        fi
    ) &
else
    say "rescue shell not armed"
fi

say "exec $T/init"
exec "$T/init"
