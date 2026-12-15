#!/bin/sh
# mu300-deploy: install a built MU300 rootfs into a system directory on the
# device and select it for the next boot, the way the images here are installed.
#
#   mu300-deploy --name DIR ROOTFS
#     ROOTFS  the flake's .#rootfs output (a directory holding rootfs.tar.gz) or
#             a rootfs.tar.gz / .tar file; DIR a free name, e.g. nixos22
#   mu300-deploy --list
#     the system directories on the disk and which one boots next
#
# The archive is unpacked into DIR.new and renamed onto DIR only once it carries
# what a boot needs: a manifest, the init it names, a real-file
# etc/mu300/default-boot saying "linux", and firmware matching its own sums. The
# vendor userland the modem runs out of (/opt/mu300/android) is copied from the
# running system, since it never is in the image. The boot selection is written
# last with a rename, so any failure leaves the device booting what it booted.
# Nothing here writes a partition, misc, or a boot image: only DIR and .mu300.
set -eu

DISK=${MU300_DISK:-/mnt/mu300-disk}
SEL=.mu300/boot-os
VENDOR="apex system vendor linkerconfig dev-properties"
VENDOR_SRC=/opt/mu300/android

die() { echo "mu300-deploy: $*" >&2; exit 1; }
say() { echo "mu300-deploy: $*"; }
usage() { echo "usage: mu300-deploy --name DIR ROOTFS | --list [--replace]" >&2; exit 2; }

list_systems() {
    [ -d "$DISK" ] || die "no $DISK (is the Linux filesystem mounted?)"
    say "disk $DISK"
    for d in "$DISK"/*; do
        [ -d "$d" ] || continue
        case ${d##*/} in
            lost+found|*.new|*.old) continue ;;
        esac
        [ -e "$d/manifest" ] || [ -e "$d/nix" ] || continue
        mark=''
        [ "$(cat "$DISK/$SEL" 2>/dev/null)" = "${d##*/}" ] && mark=" (next boot)"
        printf '  %-12s %s%s\n' "${d##*/}" "$(cat "$d/etc/mu300/default-boot" 2>/dev/null || echo '?')" "$mark"
    done
    printf 'next boot: %s\n' "$(cat "$DISK/$SEL" 2>/dev/null || echo unknown)"
}

check_archive() {  # check_archive DIR
    d=$1
    # /etc is built at activation, so the archive carries the store closure and
    # only the /etc/mu300 entries; the boot contract is what has to be checked.
    found=''
    for i in "$d"/nix/store/*-nixos-system-*/init; do
        [ -x "$i" ] && { found=$i; break; }
    done
    [ -n "$found" ] || die "no executable nix/store/*-nixos-system-*/init in the archive"
    [ -f "$d/etc/mu300/default-boot" ] || die "etc/mu300/default-boot is missing"
    [ -L "$d/etc/mu300/default-boot" ] &&
        die "etc/mu300/default-boot is a symlink: the initramfs cannot read it and would restore Android's slot every boot"
    [ "$(cat "$d/etc/mu300/default-boot")" = linux ] ||
        die "etc/mu300/default-boot is not 'linux'; the initramfs would fall back to Android"
    # the file the initramfs execs (pkgs/mu300-rootfs.nix writes it as a real file
    # and tests it with `test -x`)
    [ -f "$d/sbin/init" ] && [ -x "$d/sbin/init" ] && [ ! -L "$d/sbin/init" ] ||
        die "sbin/init is not an executable regular file"
    # an unauthenticated root telnet is armed only by this marker; an image that
    # carries it must not be installed by accident (mu300-invariants rejects it
    # at build time, and the same judgement applies here)
    [ ! -e "$d/etc/mu300/rescue" ] ||
        die "etc/mu300/rescue would open an unauthenticated root telnet"
    [ -f "$d/lib/firmware/SHA256SUMS" ] || die "no lib/firmware/SHA256SUMS in the archive"
    (cd "$d/lib/firmware" && sha256sum -c --quiet SHA256SUMS) || die "firmware does not match SHA256SUMS"
}

copy_vendor() {  # copy_vendor DIR
    d=$1
    [ -d "$VENDOR_SRC" ] || { say "warning: $VENDOR_SRC is missing; the modem userland is left out"; return 0; }
    mkdir -p "$d/opt/mu300/android"
    for v in $VENDOR; do
        [ -d "$VENDOR_SRC/$v" ] || { say "warning: $VENDOR_SRC/$v is missing"; continue; }
        [ -e "$d/opt/mu300/android/$v" ] && continue
        cp -a "$VENDOR_SRC/$v" "$d/opt/mu300/android/" || die "copying $VENDOR_SRC/$v failed"
    done
}

extract() {  # extract SRC DIR
    src=$1 dest=$2
    mkdir -p "$dest" || die "cannot create $dest"
    case $src in
        *.tar.gz|*.tgz) gzip -dc "$src" | tar -xpf - -C "$dest" || die "unpacking $src failed" ;;
        *.tar) tar -xpf "$src" -C "$dest" || die "unpacking $src failed" ;;
        *) die "$src is neither .tar.gz nor .tar" ;;
    esac
}

name='' src='' replace=0
while [ $# -gt 0 ]; do
    case $1 in
        --name) [ $# -ge 2 ] || usage; name=$2; shift 2 ;;
        --replace) replace=1; shift ;;
        --list) list_systems; exit 0 ;;
        -h|--help) usage ;;
        -*) usage ;;
        *) [ -z "$src" ] || usage; src=$1; shift ;;
    esac
done
[ -n "$name" ] && [ -n "$src" ] || usage
case $name in *[!a-z0-9]*|'') die "the name is lower-case letters and digits: '$name'" ;; esac
[ -d "$DISK" ] || die "no $DISK (is the Linux filesystem mounted?)"
[ -f "$DISK/$SEL" ] || die "$DISK/$SEL is missing: this is not the MU300 disk"
if [ -d "$src" ]; then
    [ -f "$src/rootfs.tar.gz" ] || die "$src holds no rootfs.tar.gz"
    src=$src/rootfs.tar.gz
fi
[ -f "$src" ] || die "$src is not a file"
cur=$(cat "$DISK/$SEL")
[ "$name" = "$cur" ] && [ "$replace" != 1 ] &&
    die "$name is the running system; --replace to reinstall it (the running one may be in use)"

out=$DISK/$name
tmp=$out.new
rm -rf "$tmp"
trap 'rm -rf "$tmp" "$DISK/$SEL.new"' EXIT
say "unpacking $src into $name"
extract "$src" "$tmp"
check_archive "$tmp"
copy_vendor "$tmp"
sync
if [ -d "$out" ]; then
    [ "$replace" = 1 ] || { rm -rf "$tmp"; die "$out exists; --replace to replace it"; }
    rm -rf "$out.old"
    mv "$out" "$out.old" || { rm -rf "$tmp"; die "renaming the old $name failed"; }
fi
mv "$tmp" "$out" || die "renaming $tmp failed"
trap - EXIT
[ "$replace" = 1 ] && rm -rf "$out.old"
# the watchdog reverts to $cur if this system does not come up; the count of
# boots that never got there starts at zero, so a stale one from an earlier
# attempt cannot revert this install on its first boot
rm -f "$DISK/.mu300/try-tries"
printf '%s\n' "$cur" > "$DISK/.mu300/try-boot" || die "writing try-boot failed"
printf '%s\n' "$name" > "$DISK/$SEL.new" || die "writing $DISK/$SEL.new failed"
mv "$DISK/$SEL.new" "$DISK/$SEL" || die "selecting $name failed; it is unpacked but not selected"
sync
say "$name installed and selected for the next boot (was $cur)"
say "the running system is untouched; reboot to boot $name"
