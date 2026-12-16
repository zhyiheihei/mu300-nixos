# Assembles the system directory the project's initramfs switch_roots into.
#
#   <out>/rootfs.tar.gz   the system directory: /nix/store, sbin/init,
#                         lib/modules, /opt/mu300, and the empty skeleton
#                         (/etc is filled by the activation script at boot)
#   <out>/manifest        size and sha256, to check the copy on the device
#
# The store closure is copied rather than symlinked: the image is written to a
# filesystem the device has no other view of, so every path has to be there.
# The kernel and its modules are left out - they come from the project's boot
# image, and a NixOS kernel is dead weight in a 12 GiB filesystem.
{
  lib,
  pkgs,
  mu300-linux,
  mu300-kernel,
  toplevel,
  systemName,
  lanAddress,
  sshPort,
}:

let
  userland = import ./mu300-userland.nix { inherit pkgs mu300-linux; };
  kernelModules = import ./mu300-kernel-modules.nix { inherit lib pkgs mu300-kernel; };
  inherit (kernelModules.passthru) kernelRelease;

  closure = pkgs.closureInfo { rootPaths = [ toplevel ]; };

  # The two helpers the project ships as static arm64 binaries: the button
  # reader (mu300-buttons is a shell script that reads its stdout), the
  # Bluetooth PSKey uploader bluetooth-start runs before btattach, and
  # liblog's sink.
  helpers =
    pkgs.runCommand "mu300-helpers"
      {
        # A fully static toolchain: the board's userland has glibc from the store,
        # but the helpers are run by shell scripts before /nix is worth trusting.
        nativeBuildInputs = [
          pkgs.pkgsStatic.stdenv.cc
        ];
      }
      ''
        mkdir -p $out/bin
        $CC -O2 -static -o $out/bin/mu300-keys ${mu300-linux}/tools/keys/mu300-keys.c
        $CC -O2 -static -o $out/bin/mu300-bt-init ${mu300-linux}/tools/bt-init/mu300-bt-init.c
        # liblog's sink: android-vendor-start starts it before the vendor daemons and
        # without it their output is lost (and the start script logs a missing file)
        $CC -O2 -static -o $out/bin/logdw ${mu300-linux}/tools/logdw/logdw.c
      '';

  # Directories the projects' scripts and systemd expect before activation
  # has ever run.
  skeleton = [
    "bin"
    "dev"
    "etc"
    "lib"
    "opt"
    "proc"
    "root"
    "run"
    "sbin"
    "sys"
    "tmp"
    "usr/bin"
    "usr/lib"
    "var/lib"
    "var/log"
    "var/tmp"
    "nix/var/nix/profiles"
    "nix/var/nix/gcroots"
    "nix/var/nix/db"
    "nix/var/nix/temproots"
  ];
in
pkgs.runCommand "mu300-rootfs-${systemName}"
  {
    # The build platform's tools: with a cross setup `pkgs` is the target's
    # package set, and using it here would cross-compile coreutils just to run
    # cp and tar.
    nativeBuildInputs = with pkgs.buildPackages; [
      coreutils
      findutils
      gnutar
      gzip
      bash
    ];
    passthru = {
      inherit kernelRelease systemName toplevel;
    };
  }
  ''
    set -euo pipefail
    root=$TMPDIR/${systemName}
    mkdir -p "$root/nix/store"

    for d in ${lib.concatStringsSep " " skeleton}; do
      mkdir -p "$root/$d"
    done
    chmod 1777 "$root/tmp"
    chmod 0700 "$root/root"

    echo "copying the store closure"
    copied=0
    while read -r path; do
      name=$(basename "$path")
      # The project's kernel is not a store object here: it lives in the boot
      # image and in lib/modules below. Match the kernel by its own name only:
      # `*-linux-[0-9]*` also matched util-linux-2.42.4-mount and silently
      # dropped the mount/mkswap outputs the units run.
      case "$name" in
        linux-[0-9]*|linux-modules-[0-9]*|linux-headers-[0-9]*) continue ;;
      esac
      cp -a "$path" "$root/nix/store/"
      copied=$((copied + 1))
    done < ${closure}/store-paths
    echo "copied $copied store paths"

    # The module tree of the project's kernel: the initramfs loads the boot
    # critical part, /opt/mu300/bin/extra-modules loads the rest from here.
    echo "installing kernel modules ${kernelRelease}"
    mkdir -p "$root/lib/modules"
    cp -a ${kernelModules}/lib/modules/${kernelRelease} "$root/lib/modules/"
    chmod -R u+w "$root/lib/modules/${kernelRelease}"

    # The project's userland at its fixed paths.
    cp -a ${userland}/opt/mu300 "$root/opt/mu300"
    chmod -R u+w "$root/opt/mu300"
    cp -a ${helpers}/bin/mu300-keys ${helpers}/bin/mu300-bt-init ${helpers}/bin/logdw "$root/opt/mu300/bin/"

    # Vendor firmware blobs (Wi-Fi board config, WCN modem, Bluetooth PSKey, GNSS,
    # the regulatory database) copied off the device's stock image. They lived
    # only in whatever system directory was deployed by hand before.
    mkdir -p "$root/lib/firmware"
    cp -a ${../firmware}/. "$root/lib/firmware/"
    cp -a ${userland}/usr/libexec "$root/usr/libexec"
    cp -a ${userland}/usr/share "$root/usr/share"

    # The initramfs runs <system>/sbin/init and checks it with `test -x`, which
    # does not follow a symlink whose target is not there yet: a real file.
    substitute ${./mu300-init.sh} "$root/sbin/init" \
      --subst-var-by bash "${pkgs.bash}/bin/bash" \
      --subst-var-by toplevel "${toplevel}" \
      --subst-var-by busybox "${pkgs.busybox}/bin/busybox" \
    --subst-var-by lanAddress "${lanAddress}" \
    --subst-var-by sshport "${lib.toUpper (lib.fixedWidthString 4 "0" (lib.toHexString sshPort))}"
    chmod 0755 "$root/sbin/init"

    # Read by the initramfs before switch_root: "linux" keeps it from restoring
    # Android's slot in misc on every boot.
    mkdir -p "$root/etc/mu300"
    echo linux > "$root/etc/mu300/default-boot"

    # Unauthenticated USB rescue requires an explicit marker on the installed system.

    echo "packing"
    cd "$root"
    # root:root in the archive: the build runs as nixbld, and sshd's StrictModes
    # refuses a key file under a directory it does not own.
    tar --hard-dereference --owner=0 --group=0 -czf "$out.tmp.tar.gz" .
    mkdir -p $out
    mv "$out.tmp.tar.gz" $out/rootfs.tar.gz
    {
      echo "systemName=${systemName}"
      echo "toplevel=${toplevel}"
      echo "kernelRelease=${kernelRelease}"
      echo "size=$(stat -c %s $out/rootfs.tar.gz)"
      echo "sha256=$(sha256sum $out/rootfs.tar.gz | cut -d' ' -f1)"
    } > $out/manifest
    cat $out/manifest
  ''
