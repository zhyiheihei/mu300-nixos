{ pkgs, rootfs }:
# Runs the archive invariants (pkgs/mu300-invariants.sh) on a built rootfs.
pkgs.runCommand "mu300-rootfs-invariants" {
  nativeBuildInputs = with pkgs; [
    bash
    coreutils
    gnugrep
    gnutar
    gzip
  ];
} ''
  sh ${./mu300-invariants.sh} ${rootfs}/rootfs.tar.gz
  touch $out
''
