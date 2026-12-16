{ pkgs }:
# The archive invariants have to reject every rootfs that breaks one of them,
# or they prove nothing. Build a good archive and one broken variant per
# invariant, and require each rejection reason to be the expected one.
pkgs.runCommand "mu300-check-rejects-broken"
  {
    nativeBuildInputs = with pkgs; [
      bash
      coreutils
      gnutar
      gzip
      gnugrep
    ];
  }
  ''
    set -euo pipefail
    mkbase() {
      rm -rf "src-$1"
      mkdir -p "src-$1/etc/mu300" "src-$1/nix/store/x-nixos-system-test/etc/udev/rules.d" \
        "src-$1/lib/modules/7.3.8" "src-$1/lib/firmware" "src-$1/sbin"
      printf '#!/bin/sh\n' > "src-$1/nix/store/x-nixos-system-test/init"
      chmod +x "src-$1/nix/store/x-nixos-system-test/init"
      printf 'SUBSYSTEM=="block", KERNEL=="mmcblk1p1"\n' \
        > "src-$1/nix/store/x-nixos-system-test/etc/udev/rules.d/99-card.rules"
      printf '#!/bin/sh\nexec /nix/store/x-nixos-system-test/init\n' > "src-$1/sbin/init"
      chmod +x "src-$1/sbin/init"
      printf 'linux\n' > "src-$1/etc/mu300/default-boot"
      printf 'vendor blob\n' > "src-$1/lib/firmware/wcnmodem.bin"
      (cd "src-$1/lib/firmware" && sha256sum wcnmodem.bin > SHA256SUMS)
    }
    pack() {
      mkdir -p "$2"
      tar -czf "$2/rootfs.tar.gz" -C "src-$1" .
    }
    reject() {  # reject NAME MESSAGE
      if ${pkgs.bash}/bin/bash ${../pkgs/mu300-invariants.sh} "$1/rootfs.tar.gz" > log 2>&1; then
        echo "the invariants accepted a rootfs with: $2" >&2
        exit 1
      fi
      grep -qF "$2" log || { echo "rejected for another reason (wanted: $2):" >&2; cat log >&2; exit 1; }
    }

    mkdir -p "$out"
    # the base archive has to pass
    mkbase good
    pack good "$out"
    ${pkgs.bash}/bin/bash ${../pkgs/mu300-invariants.sh} "$out/rootfs.tar.gz"

    mkbase-symlink() { mkbase "$1"; ln -sf /etc/static/mu300/default-boot "src-$1/etc/mu300/default-boot"; }
    mkbase-symlink symlink
    pack symlink r-symlink
    reject r-symlink "default-boot is a symlink"

    mkbase android
    printf 'android\n' > src-android/etc/mu300/default-boot
    pack android r-android
    reject r-android "not 'linux'"

    mkbase rescue
    printf 'rescue\n' > src-rescue/etc/mu300/rescue
    pack rescue r-rescue
    reject r-rescue "rescue"

    mkbase noinit
    chmod -x src-noinit/sbin/init
    pack noinit r-noinit
    reject r-noinit "sbin/init is not an executable regular file"

    mkbase nomods
    rm -rf src-nomods/lib/modules/7.3.8
    pack nomods r-nomods
    reject r-nomods "no lib/modules"

    mkbase nofw
    rm -f src-nofw/lib/firmware/SHA256SUMS
    pack nofw r-nofw
    reject r-nofw "no lib/firmware/SHA256SUMS"

    mkbase badfw
    printf 'corrupted\n' > src-badfw/lib/firmware/wcnmodem.bin
    pack badfw r-badfw
    reject r-badfw "firmware does not match SHA256SUMS"

    mkbase mmc
    printf 'SUBSYSTEM=="block", KERNEL=="mmcblk0p1"\n' \
      > src-mmc/nix/store/x-nixos-system-test/etc/udev/rules.d/99-card.rules
    pack mmc r-mmc
    reject r-mmc "names mmcblk0"

    touch "$out/ok"
  ''
