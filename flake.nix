{
  description = "NixOS board support for the ZTE F50 / MU300 (Unisoc UMS9620)";

  inputs = {
    # Same revision as the fleet, so the aarch64 binary cache is shared.
    nixpkgs.url = "github:NixOS/nixpkgs/c555305170f8bdcc9d420912c04cdf3d6d61d08c";

    # The project this board is reverse-engineered from: the initramfs, the
    # installer, /opt/mu300 and the systemd units come from its tag.
    mu300-linux = {
      url = "github:dikeckaan/mu300-linux/v2026.12.09.1";
      flake = false;
    };

    # Kernel bundle of that release: Image, the module tree of the project's
    # 7.3 kernel and its generic ramdisk.
    mu300-kernel = {
      url = "https://github.com/dikeckaan/mu300-linux/releases/download/v2026.12.09.1/mu300-kernel-7.3.tar.gz";
      flake = false;
    };
  };

  outputs =
    {
      self,
      nixpkgs,
      mu300-linux,
      mu300-kernel,
    }:
    let
      system = "aarch64-linux";
      lib = nixpkgs.lib;
      pkgs = nixpkgs.legacyPackages.${system};

      # Consumers get the module without having to know about the inputs:
      # _module.args carries the project tree and the kernel bundle into it.
      module = {
        _module.args = {
          inherit mu300-linux mu300-kernel;
        };
        imports = [ ./modules/mu300.nix ];
      };

      # Cross-compiled: the board is aarch64, but nothing here should be built
      # on an 8-core ARM board when the fleet has x86_64 builders. Every
      # derivation gets buildPlatform x86_64-linux, so the builders pick it up.
      cross = {
        nixpkgs.buildPlatform = lib.mkDefault "x86_64-linux";
        nixpkgs.hostPlatform = lib.mkDefault system;
      };

      mkBoard =
        modules:
        lib.nixosSystem {
          inherit system;
          modules = [ module cross ] ++ modules;
        };

      f50 = mkBoard [ ./hosts/f50/configuration.nix ];

      mkRootfs =
        cfg:
        import ./pkgs/mu300-rootfs.nix {
          inherit lib mu300-linux mu300-kernel;
          inherit (cfg.config.system.build) toplevel;
          inherit (cfg.config.lantian.mu300) systemName;
          # the builder's own package set: the rootfs is assembled by the
          # build platform, the store paths it copies are the target's
          pkgs = cfg.pkgs;
        };
    in
    {
      nixosModules.default = module;
      nixosModules.mu300 = module;

      nixosConfigurations.f50 = f50;

      # The derivation is an x86_64-linux one (cross), so it belongs under the
      # build platform's attribute; aarch64-linux is kept as an alias for
      # callers that think in target terms.
      packages.x86_64-linux = {
        default = mkRootfs f50;
        rootfs = mkRootfs f50;
      };
      packages.${system} = {
        default = mkRootfs f50;
        rootfs = mkRootfs f50;
      };

      formatter.${system} = pkgs.nixfmt;
    };
}
