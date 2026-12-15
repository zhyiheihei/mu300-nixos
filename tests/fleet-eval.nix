# Evaluates this BSP inside the real fleet configuration, for agents checking
# that the board still fits the `nixos-config` server role. It is not part of
# any shipped system: the F50 image is built from flake.nix directly, and the
# fleet image is built in the fleet repository.
#
#   FLEET_DIR=$PWD/../nixos/nixos-config BSP_DIR=$PWD \
#     nix eval --impure --file tests/fleet-eval.nix
#
# The host is the fleet's own server profile with the fleet's own F50 metadata
# (hosts/f50), so the hostname, the SSH key and the disabled services are the
# same ones the deployed fleet image uses.
let
  fleetPath = builtins.getEnv "FLEET_DIR";
  # the fleet's f50-mu300 input is this repository, so the modules come in
  # through the fleet's own host file; fetching the BSP here as well would put
  # two copies of the same module in the evaluation
  fleet = builtins.getFlake ("path:" + fleetPath);
  inputs = fleet.inputs;
  lib = inputs.nixpkgs.lib;
  system = "aarch64-linux";
  pkgs = fleet.allSystems.${system}._module.args.pkgs;
  pkgsWithCuda = fleet.allSystems.${system}._module.args.pkgsWithCuda;
  patchedNixpkgs = fleet.packages.${system}.pkgs-patched;
  cfg = import (patchedNixpkgs + "/nixos/lib/eval-config.nix") {
    inherit system pkgs;
    specialArgs = {
      self = fleet;
      inherit inputs pkgsWithCuda;
      LT =
        let
          real = import (fleetPath + "/helpers") {
            inherit lib inputs pkgs;
            self = fleet;
            config = cfg.config;
          };
        in
        real // { this = real.hosts.f50; };
    };
    modules = [
      {
        system.stateVersion = "25.11";
        _module.args.pkgs = lib.mkForce pkgs;
      }
      (inputs.srvos + "/shared/common/update-diff.nix")
      (inputs.srvos + "/shared/common/well-known-hosts.nix")
      inputs.colmena.nixosModules.deploymentOptions
      inputs.honkai-railway-grub-theme.nixosModules.${system}.default
      inputs.nix-gaming.nixosModules.platformOptimizations
      inputs.nur-xddxdd.nixosModules.nix-cache-attic
      inputs.nur-xddxdd.nixosModules.openssl-conf
      inputs.nur-xddxdd.nixosModules.openssl-oqs-provider
      inputs.nur-xddxdd.nixosModules.qemu-user-static-binfmt
      inputs.nur-xddxdd.nixosModules.wireguard-remove-lingering-links
      inputs.preservation.nixosModules.preservation
      inputs.proxmox-nixos.nixosModules.proxmox-ve
      inputs.sops-nix.nixosModules.sops
      inputs.srvos.nixosModules.mixins-terminfo
      inputs.stylix.nixosModules.stylix
      (fleetPath + "/nixos/server.nix")
      # the fleet's own host file: it imports the BSP's modules and its
      # hosts/f50/configuration.nix, and turns off the fleet services this
      # board has no use for
      (fleetPath + "/hosts/f50/configuration.nix")
    ];
  };
in
{
  toplevel = cfg.config.system.build.toplevel.drvPath;
  rootfs = cfg.config.system.build.mu300Rootfs.drvPath;
  failedAssertions = map (a: a.message) (lib.filter (a: !a.assertion) cfg.config.assertions);
}
