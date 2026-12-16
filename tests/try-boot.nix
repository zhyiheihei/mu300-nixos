{
  pkgs,
  script ? ../pkgs/mu300-try-boot.sh,
}:
# mu300-try-boot is what puts the previous system back when a freshly deployed
# one resets before the 600 s watchdog can act. Its decisions are what keep the
# board bootable, so they are exercised here rather than left to a deployment:
# counting, the revert itself, the reboot only on the revert, a previous system
# that is gone, and a disk with nothing pending.
pkgs.runCommand "mu300-try-boot-test"
  {
    nativeBuildInputs = [
      pkgs.bash
      pkgs.coreutils
      pkgs.diffutils
    ];
  }
  ''
    set -eu
    mkdir -p $out
    run() { MU300_DISK=$D ${pkgs.bash}/bin/bash ${script} "$@"; }
    fresh() {
      rm -rf $D
      mkdir -p $D/.mu300 $D/nixosnew $D/nixosold
      printf 'nixosnew\n' > $D/.mu300/boot-os
      printf 'nixosold\n' > $D/.mu300/try-boot
    }

    # nothing pending: no count, no revert, boot-os untouched
    D=$PWD/d0; fresh; rm -f $D/.mu300/try-boot
    run
    [ ! -e $D/.mu300/try-tries ] || { echo "counted a boot with no try-boot" >&2; exit 1; }
    [ "$(cat $D/.mu300/boot-os)" = nixosnew ] || { echo "boot-os moved with no try-boot" >&2; exit 1; }

    # three attempts, then the revert; the reboot happens once, with the revert
    D=$PWD/d1; fresh
    for n in 1 2 3; do
      run ${pkgs.coreutils}/bin/touch $PWD/rebooted-$n
      [ "$(cat $D/.mu300/try-tries)" = $n ] || { echo "attempt $n not counted: $(cat $D/.mu300/try-tries)" >&2; exit 1; }
      [ "$(cat $D/.mu300/boot-os)" = nixosnew ] || { echo "reverted before the last attempt" >&2; exit 1; }
      if [ -e $PWD/rebooted-$n ]; then echo "rebooted on attempt $n" >&2; exit 1; fi
    done
    run ${pkgs.coreutils}/bin/touch $PWD/rebooted
    [ "$(cat $D/.mu300/boot-os)" = nixosold ] || { echo "no revert on the fourth boot: $(cat $D/.mu300/boot-os)" >&2; exit 1; }
    [ -e $PWD/rebooted ] || { echo "the revert did not reboot" >&2; exit 1; }
    [ ! -e $D/.mu300/try-boot ] || { echo "try-boot left behind after the revert" >&2; exit 1; }
    [ ! -e $D/.mu300/try-tries ] || { echo "count left behind after the revert" >&2; exit 1; }

    # the previous system is gone: never point boot-os at a directory that is not
    # there, and say so once the attempts are used up
    D=$PWD/d2; fresh; rm -rf $D/nixosold
    for n in 1 2 3; do
      run || { echo "boot $n failed before the last attempt" >&2; exit 1; }
    done
    run || { echo "missing previous system failed the boot instead of clearing the marker" >&2; exit 1; }
    [ "$(cat $D/.mu300/boot-os)" = nixosnew ] || { echo "boot-os points at a missing system" >&2; exit 1; }
    [ ! -e $D/.mu300/try-boot ] || { echo "try-boot kept after the previous system was found gone" >&2; exit 1; }
    [ ! -e $D/.mu300/try-tries ] || { echo "try-tries kept after the previous system was found gone" >&2; exit 1; }

    # an unusable name is refused instead of being copied into boot-os
    D=$PWD/d3; fresh; printf '../etc\n' > $D/.mu300/try-boot
    run
    [ "$(cat $D/.mu300/boot-os)" = nixosnew ] || { echo "boot-os taken from a path-ish try-boot" >&2; exit 1; }

    touch $out/ok
  ''
