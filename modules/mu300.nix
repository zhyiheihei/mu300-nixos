# Board support for the ZTE F50 / MU300 (Unisoc UMS9620, "ums9620_2h10_feimao").
#
# The device does not boot NixOS the way a PC does. Its boot chain is the one
# from github.com/dikeckaan/mu300-linux: a stock Unisoc LK picks an Android
# boot image (slot A or B), that image's initramfs mounts an ext4 filesystem in
# the unpartitioned tail of the eMMC, reads <fs>/.mu300/boot-os and
# switch_roots into <fs>/<name>, whose sbin/init or lib/systemd/systemd it
# requires. Kernel, module tree and firmware are the project's, not NixOS':
# /lib/modules/<release> is filled from the project's kernel bundle and nothing
# in the store touches the hardware.
#
# So what this module has to get right is that the system directory works as a
# switch_root target: no initrd of its own, and an init that is the stage-2
# script NixOS builds when boot.initrd.enable is off. That script mounts /proc,
# /dev and /sys, remounts / read-write, runs the activation script and execs
# systemd - which is what is needed after switch_root, where the filesystem is
# already mounted and no other setup step exists.
{
  config,
  lib,
  pkgs,
  mu300-linux,
  ...
}:

let
  cfg = config.lantian.mu300;

  # The project's userland: /opt/mu300 (shell) and /usr/libexec/unisoc-modem
  # (modem helpers). The scripts are #!/bin/bash and #!/bin/sh; patchShebangs
  # rewrites them to store paths.
  userland = pkgs.runCommand "mu300-userland" { nativeBuildInputs = [ pkgs.bash ]; } ''
    mkdir -p $out
    cp -a ${mu300-linux}/rootfs/overlay/opt $out/opt
    cp -a ${mu300-linux}/rootfs/overlay/usr $out/usr
    patchShebangs $out
  '';
in
{
  imports = [ ./mu300-modem.nix ];

  options.lantian.mu300 = {
    enable = lib.mkEnableOption "board support for the ZTE F50 / MU300";

    authorizedKeys = lib.mkOption {
      type = lib.types.listOf lib.types.str;
      default = [ ];
      description = ''
        Public keys allowed to log in as root over SSH. There is no console on
        the board, so without one the installed system is unreachable.
      '';
    };

    rearmSlot = lib.mkOption {
      type = lib.types.bool;
      default = false;
      description = ''
        Run the project's mu300-next-boot --rearm once the system is up, which
        writes the 32-byte bootloader_control block in the misc partition and
        keeps Linux the default boot. Off by default: it is a write to the
        device's boot control.
      '';
    };

    systemName = lib.mkOption {
      type = lib.types.strMatching "[A-Za-z0-9_-]+";
      default = "nixos";
      description = ''
        Directory name of this system inside the Linux filesystem. The
        initramfs refuses names with a dot and switch_roots into
        <fs>/<systemName>; `mu300-os <systemName>` selects it at boot.
      '';
    };
  };

  config = lib.mkIf cfg.enable {
    # No initrd stage: the project's initramfs has already mounted the
    # filesystem and switched root when our init runs. With this off,
    # system.build.toplevel/init is the stage-2 script (see top-level.nix),
    # which is what sbin/init points at.
    boot.initrd.enable = false;

    # The board has no kernel of its own in the store: the project's boot
    # image carries one, and its module tree is installed next to it. Upstream
    # treats this the way containers are treated - "they boot directly into
    # stage 2" - which is also what switch_root does here.
    boot.kernel.enable = false;

    boot.loader.grub.enable = false;
    boot.loader.systemd-boot.enable = false;
    boot.loader.generic-extlinux-compatible.enable = false;
    boot.loader.efi.canTouchEfiVariables = false;

    # 2 GiB of RAM on the board, ~1.47 GiB usable after the modem firmware
    # reservation.
    zramSwap.enable = lib.mkDefault true;
    zramSwap.memoryPercent = lib.mkDefault 50;

    # No screen, no console, no keyboard: SSH over the USB gadget interface or
    # nothing at all.
    users.users.root.openssh.authorizedKeys.keys = cfg.authorizedKeys;
    services.openssh = {
      enable = lib.mkDefault true;
      settings.PermitRootLogin = lib.mkDefault "prohibit-password";
    };
    networking.firewall.enable = lib.mkDefault false;

    # The initramfs reads <system>/etc/mu300/default-boot before switch_root, and
    # mu300-next-boot reads it again to decide whether to re-arm the Linux slot:
    # without it every boot restores Android's slot in misc.
    environment.etc."mu300/default-boot".text = "linux";

    # The overlay /etc (erofs metadata + overlayfs) needs mount machinery the
    # project's initramfs does not set up; the classic copy is enough here.
    system.etc.overlay.enable = lib.mkDefault false;

    systemd.tmpfiles.rules = [
      "d /var/lib/mu300 0755 root root -"
      "d /run/mu300 0755 root root -"
      "d /etc/mu300 0755 root root -"
      "f /etc/mu300/default-boot 0644 root root - linux"
      # journald keeps the log on the disk when this directory exists, which is
      # the only way to read a boot that never brought up the network
      "d /var/log/journal 0755 root systemd-journal - -"
    ];

    environment.systemPackages = with pkgs; [
      bash
      busybox
      coreutils
      curl
      dnsmasq
      e2fsprogs
      iproute2
      iptables
      kmod
      nftables
      procps
      usbutils
      util-linux
      wireguard-tools
      zerotierone
    ];

    # /opt/mu300 is where every project script looks; the rootfs builder puts
    # the tree there (it is part of the image, not of /etc).
    environment.variables.MU300_USERLAND = "${userland}";

    # The running kernel is the project's, not NixOS's. NixOS derives
    # vm.mmap_rnd_bits from its own kernel config (33, for a 48-bit VA); this
    # SoC has a 39-bit VA, the write is rejected and systemd-sysctl fails,
    # which leaves the system degraded. Leave the kernel's own value alone.
    environment.etc."sysctl.d/55-nixos-aslr-entropy.conf" = lib.mkForce {
      text = "";
    };

    systemd.services.mu300-boot-ok = lib.mkIf cfg.rearmSlot {
      description = "MU300 mark Linux boot successful (re-arm the Linux slot)";
      after = [ "network.target" "sshd.service" ];
      wantedBy = [ "multi-user.target" ];
      serviceConfig = {
        Type = "oneshot";
        RemainAfterExit = true;
        ExecStartPre = "${pkgs.coreutils}/bin/sleep 30";
        ExecStart = "${userland}/opt/mu300/bin/mu300-next-boot --rearm";
      };
    };
  };
}
