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
        # nixpkgs puts help2man in sscg's buildInputs (the target's), so a
        # cross build cannot find it while configuring ("Program 'help2man' not
        # found"), and cockpit depends on sscg. Move it where a build-time tool
        # belongs; drop this once nixpkgs does.
        nixpkgs.overlays = [
          (final: prev: {
            sscg = prev.sscg.overrideAttrs (old: {
              nativeBuildInputs = (old.nativeBuildInputs or [ ]) ++ [ prev.buildPackages.help2man ];
              buildInputs = builtins.filter (x: (x.pname or x.name or "") != "help2man") (old.buildInputs or [ ]);
            });
            # cockpit lists pam as a native build input only, so a cross build
            # never sees security/pam_appl.h for the target.
            cockpit = prev.cockpit.overrideAttrs (old: {
              buildInputs = (old.buildInputs or [ ]) ++ [ prev.linux-pam ];
              # gdbus-codegen runs during the build: a target glib gives no such
              # tool, so the build platform's glib has to be in nativeBuildInputs.
              nativeBuildInputs = (old.nativeBuildInputs or [ ]) ++ [ prev.buildPackages.glib ];
              # cockpit's patchShebangs rewrites the bridge's `#!/usr/bin/env
              # python3` to the *build* platform's python, whose store path does
              # not exist on the device; cockpit-session then runs the file with
              # bash ("import: command not found") and every login fails with
              # status 2 after PAM has already accepted the password.
              # every python entry point, not just the bridge: cockpit-askpass
              # (sudo elevation) hit the same missing build-platform python.
              postFixup = (old.postFixup or "") + ''
                buildPy=${prev.buildPackages.python3}/bin/python3
                ${prev.buildPackages.gnugrep}/bin/grep -rlF "$buildPy" $out 2>/dev/null |
                  while read -r f; do
                    ${prev.buildPackages.gnused}/bin/sed -i \
                      '1s|^#!.*python3.*$|#!${prev.python3}/bin/python3|' "$f"
                  done
              '';
            });
          })
        ];
      };

      mkBoard =
        modules:
        lib.nixosSystem {
          inherit system;
          modules = [
            module
            cross
          ]
          ++ modules;
        };

      f50 = mkBoard [ ./hosts/f50/configuration.nix ];

      mkRootfs =
        cfg:
        import ./pkgs/mu300-rootfs.nix {
          inherit lib mu300-linux mu300-kernel;
          inherit (cfg.config.system.build) toplevel;
          inherit (cfg.config.lantian.mu300) systemName lanAddress sshPort;
          # the builder's own package set: the rootfs is assembled by the
          # build platform, the store paths it copies are the target's
          pkgs = cfg.pkgs;
        };

      rootfs = mkRootfs f50;
      # The checks run the python/shell scripts on the build host; the rootfs
      # itself is already a build-platform (cross) derivation.
      pkgsNative = nixpkgs.legacyPackages.x86_64-linux;
      mkChecks = p: {
        rootfs-invariants = import ./pkgs/mu300-check.nix {
          pkgs = p;
          inherit rootfs;
        };
        invariants-reject-broken = import ./tests/self-check.nix { pkgs = p; };
        try-boot = import ./tests/try-boot.nix { pkgs = p; };
        panel-i18n = import ./tests/panel-i18n.nix {
          pkgs = p;
          inherit mu300-linux;
        };
      };
    in
    {
      nixosModules.default = module;
      nixosModules.mu300 = module;
      # Self-contained: a caller importing only `fleet` still gets the board
      # options and the input args.
      nixosModules.fleet = {
        _module.args = {
          inherit mu300-linux mu300-kernel;
        };
        imports = [
          ./modules/mu300.nix
          ./modules/mu300-fleet.nix
        ];
      };

      nixosConfigurations.f50 = f50;

      # The derivation is an x86_64-linux one (cross), so it belongs under the
      # build platform's attribute; aarch64-linux is kept as an alias for
      # callers that think in target terms.
      packages.x86_64-linux = {
        default = rootfs;
        inherit rootfs;
      };
      packages.${system} = {
        default = rootfs;
        inherit rootfs;
      };

      checks.x86_64-linux = mkChecks pkgsNative;
      checks.${system} = mkChecks pkgs;

      formatter.x86_64-linux = pkgsNative.nixfmt;
      formatter.${system} = pkgs.nixfmt;
    };
}
