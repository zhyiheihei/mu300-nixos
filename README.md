# mu300-nixos

NixOS board support for the ZTE F50 / MU300 5G pocket router (Unisoc UMS9620).

The board boots through the project's own boot chain (github.com/dikeckaan/mu300-linux):
LK → Android boot image → project initramfs → a system directory or, on the
fleet layout, a tmpfs root with a persistent btrfs `/nix`.

## What is here

- `flake.nix` — `nixosModules.default` / `nixosModules.fleet`, the standalone
  `nixosConfigurations.f50` (`.#rootfs`), and `checks` (archive invariants,
  broken-archive rejection, boot fallback, panel i18n).
- `modules/` — `mu300.nix` (options `lantian.mu300.*`, boot contract, identity,
  watchdog, rootfs builder hook), `mu300-units.nix` (project units: wifi,
  hotspot, bridge, LEDs, traffic, sdcard), `mu300-modem.nix` (modem stack),
  `mu300-fleet.nix` (tmpfs-root + btrfs `/nix` adapter for `nixos-config`).
- `pkgs/` — rootfs builder, deploy tool, invariants, init script, panel.
- `firmware/` — blobs read off the device's stock image, checked by
  `SHA256SUMS`.
- `tests/` — check harnesses for the invariants and the boot fallback.
- `docs/RECOVERY.md` — device identification, history and recovery limits;
  read it before touching the device.
- `AGENTS.md` — operating rules for this repository (device safety, build and
  deploy workflow).

## Build

On a machine that must not build itself, use the remote builders:

```
nix build --max-jobs 0 .#rootfs          # nixosConfigurations.f50 rootfs.tar.gz
nix build --max-jobs 0 .#checks.x86_64-linux.invariants-reject-broken
nix build --max-jobs 0 .#checks.x86_64-linux.try-boot
```

## Deploy

Standalone image (ext4 system directory on the eMMC):

```
mu300-deploy --name nixosNN <rootfs.tar.gz>
```

Fleet server (this is what `nixos-config/hosts/f50` uses):

```
cd ../nixos/nixos-config && nix run .#colmena -- apply --on f50
```

The device keeps Android on eMMC and boots Linux from its own misc slot; never
write any partition other than the allowed misc slot block (see `AGENTS.md`).
