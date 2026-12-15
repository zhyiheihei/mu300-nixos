{ pkgs }:
# The archive invariants have to reject a rootfs that breaks them, or they
# prove nothing. Build a deliberately broken archive and require the failure,
# with the reason the archive contains.
pkgs.runCommand "mu300-check-rejects-broken" {
  nativeBuildInputs = with pkgs; [
    bash
    coreutils
    gnutar
    gzip
    gnugrep
  ];
} ''
  mkdir -p src/etc/mu300 src/nix/store/x-nixos-system-test src/etc/udev/rules.d
  printf '#!/bin/sh\n' > src/nix/store/x-nixos-system-test/init
  chmod +x src/nix/store/x-nixos-system-test/init
  ln -s /etc/static/mu300/default-boot src/etc/mu300/default-boot
  mkdir -p $out
  tar -czf $out/rootfs.tar.gz -C src .

  if sh ${../pkgs/mu300-invariants.sh} $out/rootfs.tar.gz > log 2>&1; then
    echo "the invariants accepted a rootfs with a symlinked default-boot" >&2
    exit 1
  fi
  grep -q 'default-boot is a symlink' log || { echo "rejected for another reason:" >&2; cat log >&2; exit 1; }
  touch $out/ok
''
