# The project's module tree with its modules.dep, the same the rootfs builder
# installs to /lib/modules (the bundle ships the .ko files but not the index,
# and modprobe is useless without it). Shared by the rootfs image and the fleet
# activation.
{ lib, pkgs, mu300-kernel }:
let
  kernelRelease = lib.removeSuffix "\n" (builtins.readFile "${mu300-kernel}/kernel.release");
in
pkgs.runCommand "mu300-kernel-modules-${kernelRelease}" {
  passthru = { inherit kernelRelease; };
  meta.platforms = pkgs.lib.platforms.linux;
  meta.description = "MU300 kernel module tree with modules.dep (release ${kernelRelease})";
} ''
  mkdir -p $out/lib/modules/${kernelRelease}
  cp -a ${mu300-kernel}/modules/. $out/lib/modules/${kernelRelease}/
  chmod -R u+w $out
  for f in modules.builtin modules.builtin.modinfo modules.order modules.list devices features kernel.config; do
    [ -e "${mu300-kernel}/$f" ] && cp -a "${mu300-kernel}/$f" "$out/lib/modules/${kernelRelease}/"
  done
  # depmod -b expects <basedir>/lib/modules/<release>; its output is what modprobe reads.
  # The build platform's depmod: under cross pkgs.kmod is an aarch64 binary.
  ${pkgs.buildPackages.kmod}/bin/depmod -b $out ${kernelRelease}
''
