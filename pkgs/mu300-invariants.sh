#!/usr/bin/env bash
# mu300-invariants: the invariants of a built MU300 rootfs that a boot depends
# on. Checked on the archive itself, so a change that breaks one fails here
# instead of on the device.
#   mu300-invariants ROOTFS   ROOTFS is a file (rootfs.tar.gz/.tar) or a
#                             directory holding rootfs.tar.gz
set -euo pipefail
src=${1:?usage: mu300-invariants ROOTFS}
if [ -d "$src" ]; then src=$src/rootfs.tar.gz; fi
[ -f "$src" ] || { echo "no $src" >&2; exit 1; }
work=$(mktemp -d)
# the archive carries the store's read-only permissions: make the copy
# writable so the cleanup can remove it (a build user cannot otherwise)
trap 'chmod -R u+w "$work" 2>/dev/null || true; rm -rf "$work"' EXIT
case $src in
    *.tar.gz|*.tgz) gzip -dc "$src" | tar -xpf - -C "$work" || { echo "unpacking $src failed" >&2; exit 1; } ;;
    *.tar) tar -xpf "$src" -C "$work" || { echo "unpacking $src failed" >&2; exit 1; } ;;
    *) echo "$src is neither .tar.gz nor .tar" >&2; exit 1 ;;
esac
cd "$work"

# the initramfs reads this file through /newroot: a symlink there resolves
# against the ramdisk and every boot would restore Android's slot in misc
[ ! -L etc/mu300/default-boot ] || { echo "etc/mu300/default-boot is a symlink" >&2; exit 1; }
[ -f etc/mu300/default-boot ] || { echo "etc/mu300/default-boot is not a regular file" >&2; exit 1; }
[ "$(cat etc/mu300/default-boot)" = linux ] || { echo "etc/mu300/default-boot is not 'linux'" >&2; exit 1; }

# no unauthenticated rescue unless an image is built to have one
[ ! -e etc/mu300/rescue ] || { echo "etc/mu300/rescue would open an unauthenticated root telnet" >&2; exit 1; }

# a system closure's init, and the sbin/init the initramfs actually execs
# (pkgs/mu300-rootfs.nix writes that one as a real file and tests it with
# `test -x`, so a missing or non-executable copy is a boot that never starts)
found=
for i in nix/store/*-nixos-system-*/init; do
    if [ -x "$i" ]; then found=$i; fi
done
[ -n "$found" ] || { echo "no executable nixos-system init in the archive" >&2; exit 1; }
if [ ! -f sbin/init ] || [ ! -x sbin/init ] || [ -L sbin/init ]; then
    echo "sbin/init is not an executable regular file" >&2
    exit 1
fi
# extra-modules loads the board's module tree from here
ls -d lib/modules/*/ >/dev/null 2>&1 || { echo "no lib/modules/<release> in the archive" >&2; exit 1; }

# vendor firmware matches the sums kept with it
[ -f lib/firmware/SHA256SUMS ] || { echo "no lib/firmware/SHA256SUMS" >&2; exit 1; }
( cd lib/firmware && sha256sum -c --quiet SHA256SUMS ) || { echo "firmware does not match SHA256SUMS" >&2; exit 1; }

# The card rule only ever names the card slot, never the eMMC (mmcblk0). The
# rules are not in the archive's own etc: NixOS builds that at activation, so
# they live in the system closure's etc, which is what a boot reads.
for f in nix/store/*-nixos-system-*/etc/udev/rules.d/*.rules; do
    [ -e "$f" ] || continue
    if grep -q 'mmcblk0' "$f"; then echo "$f names mmcblk0 (the internal disk)" >&2; exit 1; fi
done
