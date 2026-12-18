# Board support for the ZTE F50 / MU300 (Unisoc UMS9620, "ums9620_2h10_feimao").
#
# The device boots through github.com/dikeckaan/mu300-linux: LK → Android boot
# image (slot A or B) → project initramfs. Kernel, module tree and firmware are
# the project's, not NixOS's; nothing in the store touches the hardware.
#
# Two layouts share this module:
#   - standalone (tmpfsRoot = false): the initramfs mounts an ext4 system
#     directory, reads <fs>/.mu300/boot-os and switch_roots into
#     <fs>/<name>/sbin/init. nixosConfigurations.f50 and mu300Rootfs build this.
#   - fleet (tmpfsRoot = true): mu300-fleet.nix mounts a tmpfs root plus the
#     btrfs /nix partition and switches into /nix/var/nix/profiles/system.
# Either way there is no initrd of our own: boot.initrd.enable = false gives the
# stage-2 script NixOS builds (mount /proc /dev /sys, activation, exec systemd).
{
  config,
  lib,
  pkgs,
  mu300-linux,
  mu300-kernel,
  ...
}:

let
  cfg = config.lantian.mu300;

  # The project's userland: /opt/mu300 (shell) and /usr/libexec/unisoc-modem
  # (modem helpers). The scripts are #!/bin/bash and #!/bin/sh; patchShebangs
  # rewrites them to store paths.
  # util-linux splits mount/umount into their own output in current nixpkgs
  utilLinuxMount =
    if builtins.elem "mount" pkgs.util-linux.outputs then pkgs.util-linux.mount else pkgs.util-linux;

  userland = import ../pkgs/mu300-userland.nix { inherit pkgs mu300-linux; };
  kernelModules = import ../pkgs/mu300-kernel-modules.nix { inherit lib pkgs mu300-kernel; };
  inherit (kernelModules.passthru) kernelRelease;

  # The mutable settings live in /etc/mu300 and /etc/unisoc-modem on the tmpfs
  # root; this snapshot on the disk is what mu300-identity restores before the
  # first unit. It must mirror the trees (files and state directories, no
  # generated store symlinks), and run whenever the panel or a script changes
  # them, not only once at boot.
  saveMu300State = pkgs.writeShellScript "mu300-save-state" ''
    set -eu
    exec 8>/run/mu300-save-state.lock
    ${pkgs.util-linux}/bin/flock 8
    root=/mnt/mu300-disk/.mu300/identity
    mkdir -p "$root/etc"
    save_one() {
      src=$1 dst=$2 tmp=$3
      rm -rf "$tmp"
      mkdir -p "$tmp"
      if [ -d "$src" ]; then
        for item in "$src"/* "$src"/.[!.]* "$src"/..?*; do
          [ -e "$item" ] || continue
          [ ! -L "$item" ] || continue
          ${pkgs.coreutils}/bin/cp -a "$item" "$tmp/"
        done
      fi
      if [ -d "$dst" ] && ${pkgs.diffutils}/bin/diff -r -q "$tmp" "$dst" >/dev/null 2>&1; then
        rm -rf "$tmp"
        return 0
      fi
      rm -rf "$dst"
      mv "$tmp" "$dst"
    }
    save_one /etc/mu300 "$root/etc/mu300" "$root/etc/mu300.new"
    save_one /etc/unisoc-modem "$root/etc/unisoc-modem" "$root/etc/unisoc-modem.new"
  '';
in
{
  imports = [
    ./mu300-modem.nix
    ./mu300-units.nix
  ];

  options.lantian.mu300 = {
    enable = lib.mkEnableOption "board support for the ZTE F50 / MU300";

    authorizedKeys = lib.mkOption {
      type = lib.types.listOf lib.types.str;
      default = [ ];
      example = [ "ssh-ed25519 AAAA..." ];
      description = ''
        Public keys allowed to log in as root over SSH. There is no console on
        the board, so without one the installed system is unreachable.
      '';
    };

    lanInterface = lib.mkOption {
      type = lib.types.str;
      default = "br-lan";
      example = "br0";
      description = ''
        The LAN bridge the board's network scripts build. Both the reachability
        check and the watchdog look for the LAN address on this interface.
      '';
    };

    lanAddress = lib.mkOption {
      type = lib.types.str;
      default = "192.168.77.1";
      example = "192.168.1.1";
      description = ''
        The IPv4 address of the LAN interface. Together with lanInterface it is
        the reachability predicate that clears the boot fallback counters.
      '';
    };

    sshPort = lib.mkOption {
      type = lib.types.port;
      default = 2222;
      description = ''
        TCP port sshd listens on; the init script polls this port in /proc/net/tcp
        to decide whether the boot came up with a way in.
      '';
    };

    defaultAdmin = lib.mkOption {
      type = lib.types.bool;
      default = true;
      description = ''
        Create the `admin` account the standalone image's Cockpit panel logins
        use (with a known default password). Fleet hosts have their own user
        management and turn this off.
      '';
    };

    tmpfsRoot = lib.mkOption {
      type = lib.types.bool;
      default = false;
      description = ''
        Whether this system boots with a tmpfs root and a persistent /nix (the
        fleet layout, set by the fleet adapter) instead of a rootfs image. The
        userland, module tree and firmware are then copied into place by an
        activation script rather than shipped in the image.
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

    panel = lib.mkEnableOption ''
      the project's Cockpit page (rootfs/panel/cockpit/mu300) and Cockpit
      itself, so the same MU300 page the Ubuntu image serves is reachable on the
      LAN. The page drives mu300-api with cockpit.spawn; it is the upstream
      panel, not a reimplementation
    '';

    lockSlot = lib.mkOption {
      type = lib.types.bool;
      default = false;
      description = ''
        Run mu300-next-boot lock once the system is up. It writes the same
        32-byte block with this slot marked successful, after which the
        bootloader stops counting tries down and never falls back to Android on
        its own; without it every boot rewrites misc and a few failed boots end
        up in Android. Off by default: it is a write to the device's boot
        control. Mutually exclusive with rearmSlot.
      '';
    };

    containers = lib.mkOption {
      type = lib.types.bool;
      default = false;
      description = ''
        Install podman, so containers can be run the way the project's own
        images do it. Off by default: the board has 2 GiB and a store on an
        eMMC, and a router does not need a container runtime until it does.
        Only supported for native aarch64 builds (crun links criu, which does
        not cross-build).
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
    system.build.mu300Rootfs = import ../pkgs/mu300-rootfs.nix {
      inherit
        lib
        pkgs
        mu300-linux
        mu300-kernel
        ;
      inherit (config.system.build) toplevel;
      inherit (cfg) systemName lanAddress sshPort;
    };

    boot.initrd.enable = false;
    # The board has no kernel of its own in the store: the project's boot
    # image carries one, and its module tree is installed next to it. Upstream
    # treats this the way containers are treated - "they boot directly into
    # stage 2" - which is also what switch_root does here.
    boot.kernel.enable = false;

    boot.loader.grub.enable = lib.mkForce false;
    # The upstream Cockpit page for the MU300: four static files that drive
    # mu300-api over cockpit.spawn. Cockpit serves whatever is under
    # share/cockpit in the system profile.
    services.cockpit = lib.mkIf cfg.panel {
      enable = true;
      # The page ships as a cockpit plugin: the module links every plugin's
      # /share/cockpit into /etc/cockpit/share, which cockpit-ws reads through
      # XDG_DATA_DIRS below (the stock datadir has no /cockpit/<page>/).
      plugins = [ (import ../pkgs/mu300-panel { inherit pkgs mu300-linux; }) ];
      allowed-origins = [
        "https://${cfg.lanAddress}:9090"
        "https://localhost:9090"
      ];
    };

    # Cockpit 372 picks up site branding from /etc/cockpit/branding; the shell
    # and login page load it automatically, which is the only place outside
    # the page's iframe where the sidebar and top bar can be restyled.
    environment.etc."cockpit/branding/branding.css" = lib.mkIf cfg.panel {
      source = ../pkgs/mu300-panel/branding.css;
    };

    # cockpit-ws only serves /cockpit/<name>/ from $datadir/cockpit; point it at
    # the plugin directory. Defined in mu300-units.nix where systemd.services
    # already exists as one attrset; leaving settings on a non-existent unit
    # would create an empty one, so it is guarded there.

    # The project's host firewall: nothing on the cellular side may open a
    # connection to the device or the LAN; br-lan and loopback stay open. It is
    # an nftables table of its own, so the NAT rules mobile-data makes are
    # untouched. Without this unit the upstream config file was never shipped
    # and mu300-toolkit ordered after a unit that did not exist.
    environment.etc."mu300/firewall.nft".source =
      "${mu300-linux}/rootfs/overlay/etc/mu300/firewall.nft";
    systemd.services.mu300-firewall = {
      description = "MU300 host firewall (block connections from the cellular network)";
      unitConfig.DefaultDependencies = false;
      before = [
        "network-pre.target"
        "mu300-mobile-data.service"
      ];
      wants = [ "network-pre.target" ];
      wantedBy = [ "sysinit.target" ];
      serviceConfig = {
        Type = "oneshot";
        RemainAfterExit = true;
        ExecStart = "${pkgs.nftables}/bin/nft -f /etc/mu300/firewall.nft";
      };
    };

    # Identity that must survive a deploy: each system directory has its own
    # /etc and /var, so without this every new system changed the SSH host keys
    # (clients see a new host) and the Bluetooth address (derived from
    # machine-id, which activation regenerates). The keys live on the disk's
    # .mu300 and are restored before sshd and the Bluetooth controller start;
    # keys made on this boot (sshd-keygen runs after us) are adopted once the
    # system is up, by mu300-identity-save.

    # LK leaves the PMIC watchdog running with a 60 s timeout
    # ("ump9620-wdt ... LK ctrl 0xa, running with 60 s timeout") and nothing
    # feeds it until the vendor stack disarms the PM co-processor watchdog. When
    # modem_control is slow the box loses power ~37 s after LK, over and over
    # (21 boots in 15 minutes, wtmp marks it a crash). PID1 pings it from early
    # boot, which is systemd's own watchdog support and stops the loop without
    # touching the vendor stack.
    # The PMIC watchdog has a 60 s timeout; 45 s leaves room for one missed ping.
    systemd.settings.Manager.RuntimeWatchdogSec = lib.mkForce "45s";

    # A deploy can leave the box unbootable and it has no keyboard or console:
    # the watchdog puts the previous system back when the new one does not come
    # up, and mu300-boot-ok is what says it did.
    systemd.services.mu300-boot-watchdog = {
      description = "MU300 revert to the previous system if this one does not come up";
      unitConfig = {
        DefaultDependencies = false;
        ConditionPathIsMountPoint = "/mnt/mu300-disk";
      };
      after = [ "local-fs.target" ];
      wantedBy = [ "multi-user.target" ];
      serviceConfig = {
        Type = "oneshot";
        TimeoutStartSec = "20min";
        ExecStart = pkgs.writeShellScript "mu300-boot-watchdog" (
          builtins.readFile ../pkgs/mu300-boot-watchdog.sh
        );
      };
    };

    systemd.services.mu300-reachable = {
      description = "MU300 this boot is reachable: keep it";
      unitConfig.ConditionPathIsMountPoint = "/mnt/mu300-disk";
      after = [
        "sshd.service"
        "systemd-networkd.service"
      ];
      wantedBy = [ "multi-user.target" ];
      serviceConfig = {
        Type = "oneshot";
        # 540 s, inside mu300-boot-watchdog's 600 s so a system that comes up
        # late still marks itself reachable before the watchdog reverts it.
        ExecStart = pkgs.writeShellScript "mu300-boot-ok" ''
          set -eu
          i=0
          while [ "$i" -lt 540 ]; do
              if ${pkgs.systemd}/bin/systemctl is-active --quiet sshd.service &&
                 ${pkgs.iproute2}/bin/ip -4 -o addr show ${cfg.lanInterface} 2>/dev/null |
                   ${pkgs.gnugrep}/bin/grep -q "inet ${cfg.lanAddress}/"; then
                  ${pkgs.coreutils}/bin/touch /run/mu300-boot-ok
                  # a system that is reachable is this board's system: the
                  # revert in mu300-try-boot no longer applies, and neither
                  # does the count that leads to it
                  ${pkgs.coreutils}/bin/rm -f /mnt/mu300-disk/.mu300/try-boot \
                      /mnt/mu300-disk/.mu300/try-tries
                  exit 0
              fi
              ${pkgs.coreutils}/bin/sleep 5
              i=$((i + 5))
          done
          exit 1
        '';
      };
    };

    # mu300-boot-watchdog reverts a system that comes up but never becomes
    # reachable; it needs 600 s of running userspace to do it. The board powers
    # off on the Wi-Fi chip's first AP bring-up often enough that a bad image
    # becomes a reset loop in minutes, and the initramfs' own boot-tries
    # backstop never runs here (the misc slot is marked successful and
    # .mu300/boot-lock is on the disk, so it says "boot-locked (no backstop)").
    # This counts the boots of a freshly deployed system from early userspace
    # and reverts on the boot after the last attempt.
    systemd.services.mu300-try-boot = {
      description = "MU300 count boots of a new system and revert it when it never comes up";
      unitConfig = {
        DefaultDependencies = false;
        ConditionPathIsMountPoint = "/mnt/mu300-disk";
      };
      after = [ "local-fs.target" ];
      before = [
        "mu300-identity.service"
        "mu300-vendor.service"
        "mu300-mobile-data.service"
      ];
      wantedBy = [ "sysinit.target" ];
      serviceConfig = {
        Type = "oneshot";
        RemainAfterExit = true;
        # the reboot is the unit's argument, not a hardcoded path: the test
        # that exercises this script substitutes its own command
        ExecStart = "${pkgs.writeShellScript "mu300-try-boot" (builtins.readFile ../pkgs/mu300-try-boot.sh)} ${pkgs.systemd}/bin/systemctl reboot";
      };
    };

    systemd.services.mu300-identity = {
      description = "MU300 restore SSH host keys and the Bluetooth address from the disk";
      unitConfig = {
        DefaultDependencies = false;
        ConditionPathIsMountPoint = "/mnt/mu300-disk";
      };
      after = [ "local-fs.target" ];
      before = [
        "sshd-keygen.service"
        "sshd.service"
        "mu300-bluetooth.service"
        "mu300-firewall.service"
        "mu300-mobile-data.service"
      ];
      wantedBy = [ "multi-user.target" ];
      serviceConfig = {
        Type = "oneshot";
        RemainAfterExit = true;
        ExecStart = pkgs.writeShellScript "mu300-identity" ''
          set -eu
          I=/mnt/mu300-disk/.mu300/identity
          mkdir -p "$I/ssh" /var/lib/mu300
          # A boot that dies before journald flushes leaves no record; this line
          # is written in early userspace and stays on the disk, so a reboot
          # loop shows up as repeated entries with the time and the slot.
          H=/mnt/mu300-disk/.mu300/boot-history
          ${pkgs.coreutils}/bin/printf '%s boot=%s uptime=%s slot=%s\n' \
              "$(${pkgs.coreutils}/bin/date -Is)" \
              "$(${pkgs.coreutils}/bin/cat /proc/sys/kernel/random/boot_id)" \
              "$(${pkgs.coreutils}/bin/cut -d" " -f1 /proc/uptime)" \
              "$(${pkgs.coreutils}/bin/cat /run/mu300/linux-slot 2>/dev/null || echo -)" >> "$H"
          ${pkgs.coreutils}/bin/tail -n 200 "$H" > "$H.tmp" && ${pkgs.coreutils}/bin/mv "$H.tmp" "$H"
          for f in "$I"/ssh/ssh_host_*; do
              [ -e "$f" ] || continue
              ${pkgs.coreutils}/bin/cp -a "$f" "/etc/ssh/''${f##*/}"
          done
          if [ -s "$I/bdaddr" ]; then
              ${pkgs.coreutils}/bin/cp -a "$I/bdaddr" /var/lib/mu300/bdaddr
          fi
          # the fleet's state directory: a bind mount, so units that expect
          # /nix/persistent (userborn, sops) find it on the disk
          if [ -d /mnt/mu300-disk ]; then
              ${pkgs.coreutils}/bin/mkdir -p /mnt/mu300-disk/persistent /nix/persistent
              ${utilLinuxMount}/bin/mountpoint -q /nix/persistent ||
                  ${utilLinuxMount}/bin/mount --bind /mnt/mu300-disk/persistent /nix/persistent || true
          fi
          # settings the API and the scripts write belong to the device, not
          # to one image: /etc/mu300 (hotspot, APN, TTL/TCP, LED, power, CPU,
          # SMS forwarding, VPN, ...) and /etc/unisoc-modem (lock state)
          restore_tree() {
              [ -d "$1" ] || return 0
              ${pkgs.coreutils}/bin/mkdir -p "$2"
              for item in "$1"/* "$1"/.[!.]* "$1"/..?*; do
                  [ -e "$item" ] || continue
                  name=''${item##*/}
                  # The NixOS etc entries are store symlinks; restore the saved
                  # regular file over them without ever following the link.
                  ${pkgs.coreutils}/bin/rm -rf "$2/$name"
                  ${pkgs.coreutils}/bin/cp -a "$item" "$2/"
              done
          }
          restore_tree "$I/etc/mu300" /etc/mu300
          restore_tree "$I/etc/unisoc-modem" /etc/unisoc-modem
        '';
      };
    };

    systemd.services.mu300-identity-save = {
      description = "MU300 keep this system's SSH host keys and Bluetooth address on the disk";
      unitConfig = {
        DefaultDependencies = false;
        ConditionPathIsMountPoint = "/mnt/mu300-disk";
      };
      after = [
        "sshd.service"
        "mu300-bluetooth.service"
      ];
      wantedBy = [ "multi-user.target" ];
      serviceConfig = {
        Type = "oneshot";
        RemainAfterExit = true;
        # mu300-bluetooth is Type=simple: "after" it only means its exec, and
        # bluetooth-start writes the address a moment later.
        ExecStartPre = "${pkgs.coreutils}/bin/sleep 20";
        ExecStart = pkgs.writeShellScript "mu300-identity-save" ''
          set -eu
          I=/mnt/mu300-disk/.mu300/identity
          mkdir -p "$I/ssh"
          for f in /etc/ssh/ssh_host_*_key /etc/ssh/ssh_host_*_key.pub; do
              [ -e "$f" ] || continue
              ${pkgs.coreutils}/bin/cp -a "$f" "$I/ssh/''${f##*/}"
          done
          ${pkgs.coreutils}/bin/chmod 600 "$I"/ssh/ssh_host_*_key 2>/dev/null || true
          [ -s /var/lib/mu300/bdaddr ] && ${pkgs.coreutils}/bin/cp -a /var/lib/mu300/bdaddr "$I/bdaddr" || true
          ${saveMu300State}
        '';
      };
    };

    systemd.services.mu300-settings-save = {
      description = "MU300 mirror /etc/mu300 and /etc/unisoc-modem onto the disk";
      unitConfig = {
        DefaultDependencies = false;
        ConditionPathIsMountPoint = "/mnt/mu300-disk";
      };
      after = [
        "local-fs.target"
        "mu300-identity.service"
      ];
      serviceConfig = {
        Type = "oneshot";
        ExecStart = "${saveMu300State}";
      };
    };

    systemd.timers.mu300-settings-save = {
      description = "MU300 keep settings saved while the system runs";
      wantedBy = [ "multi-user.target" ];
      timerConfig = {
        Unit = "mu300-settings-save.service";
        OnBootSec = "25s";
        OnUnitActiveSec = "15s";
        AccuracySec = "5s";
      };
    };

    systemd.paths.mu300-settings-save = {
      description = "MU300 save settings as soon as they change";
      wantedBy = [ "multi-user.target" ];
      pathConfig = {
        Unit = "mu300-settings-save.service";
        PathModified = [ "/etc/mu300" "/etc/unisoc-modem" "/etc/unisoc-modem/lock-state.d" ];
      };
    };

    boot.loader.systemd-boot.enable = false;
    boot.loader.generic-extlinux-compatible.enable = false;
    boot.loader.efi.canTouchEfiVariables = false;

    # 2 GiB of RAM on the board, ~1.47 GiB usable after the modem firmware
    # reservation.
    zramSwap.enable = lib.mkDefault true;
    zramSwap.memoryPercent = lib.mkDefault 50;

    # Containers, the way the project's own images run them: the kernel's
    # namespaces, cgroups, overlay and seccomp are what podman needs and the
    # board's kernel bundle has them. dockerCompat gives the panel's docker.*
    # methods and the docker CLI an answer on the same socket.
    virtualisation.podman = lib.mkIf cfg.containers {
      enable = true;
      dockerCompat = true;
    };
    boot.kernelModules =
      lib.optionals cfg.containers [
        "overlay"
        "loop"
        "br_netfilter"
      ]
      ++ lib.optional config.zramSwap.enable "zram";

    # No screen, no console, no keyboard: SSH over the USB gadget interface or
    # nothing at all.
    users.users.root.openssh.authorizedKeys.keys = cfg.authorizedKeys;
    services.openssh = {
      enable = lib.mkDefault true;
      settings.PermitRootLogin = lib.mkDefault "prohibit-password";
    };
    # The project's API reads and toggles ssh.socket/ssh.service, the names its
    # Ubuntu image uses. NixOS calls the unit sshd.service; `aliases` installs
    # the ssh.service symlink so the API's answer and its enable/disable act on
    # the real daemon (unitConfig.Alias alone left no name to resolve).
    systemd.services.sshd.aliases = [ "ssh.service" ];
    networking.firewall.enable = lib.mkDefault false;

    # The initramfs reads <system>/etc/mu300/default-boot before switch_root:
    # "linux" is what keeps it from restoring Android's slot in misc on every
    # boot. It must be a real file, not a store symlink - the initramfs reads it
    # through /newroot, and an absolute symlink target resolves against the
    # ramdisk's own root, so the read fails and Android's slot comes back.
    # tmpfiles creates and refreshes it after activation has run.
    environment.etc."mu300/default-boot".enable = false;

    # The overlay /etc (erofs metadata + overlayfs) needs mount machinery the
    # project's initramfs does not set up; the classic copy is enough here.

    systemd.tmpfiles.rules = [
      "d /var/lib/mu300 0755 root root -"
      "d /run/mu300 0755 root root -"
      "d /etc/mu300 0755 root root -"
      "f+ /etc/mu300/default-boot 0644 root root - linux"
      # NixOS' etc activation can leave an empty /etc/resolv.conf on the tmpfs
      # root; without the stub symlink resolved is "foreign" and every lookup
      # (rsync-nix-sync-servers, apt-like tools, curl by name) fails.
      "L+ /etc/resolv.conf - - - - /run/systemd/resolve/stub-resolv.conf"
      # journald keeps the log on the disk when this directory exists, which is
      # the only way to read a boot that never brought up the network
      "d /var/log/journal 0755 root systemd-journal - -"
    ];

    environment.systemPackages =
      with pkgs;
      [
        bash
        busybox
        coreutils
        curl
        dnsmasq
        e2fsprogs
        gawk
        gnugrep
        gnused
        hostapd
        i2c-tools
        iproute2
        iptables
        jq
        kmod
        msmtp
        nftables
        openssl
        procps
        usbutils
        util-linux
        wirelesstools
        wpa_supplicant
        # util-linux splits mount/umount/mkswap into their own outputs; unit and
        # nixpkgs-generated paths name them, so they have to be in the closure
      ]
      ++ lib.optional (builtins.elem "mount" pkgs.util-linux.outputs) pkgs.util-linux.mount
      ++ lib.optional (builtins.elem "swap" pkgs.util-linux.outputs) pkgs.util-linux.swap
      ++ [
        wireguard-tools
        zerotierone
        (import ../pkgs/mu300-deploy.nix { inherit pkgs; })
      ];

    # /opt/mu300 is where every project script looks; the rootfs builder puts
    # the tree in the image. On the fleet's tmpfs root there is no image to carry
    # it, so the activation script puts it in place: stage-2 runs it before the
    # first unit and every board unit starts in sysinit. The Android vendor tree
    # is not part of the store - the daemons write into it (the chroot's mount
    # points) - so it lives on the persistent partition and is symlinked in.
    system.activationScripts.mu300-userland = lib.mkIf cfg.tmpfsRoot {
      text = ''
        echo "MU300 userland into /opt/mu300" >&2
        ${pkgs.coreutils}/bin/mkdir -p /opt /usr/lib /usr/libexec /usr/share /nix/persistent/opt/mu300
        ${pkgs.coreutils}/bin/rm -rf /opt/mu300 /usr/libexec/unisoc-modem /usr/share/unisoc-modem
        ${pkgs.coreutils}/bin/cp -a ${userland}/opt/mu300 /opt/mu300
        ${pkgs.coreutils}/bin/cp -a ${userland}/usr/libexec/. /usr/libexec/
        ${pkgs.coreutils}/bin/cp -a ${userland}/usr/share/. /usr/share/
        ${pkgs.coreutils}/bin/ln -sfn /nix/persistent/opt/mu300/android /opt/mu300/android

        # The module tree and the firmware are in the rootfs image there. depmod (wifi-start, extra-modules) writes
        # into the tree, so it is a copy on the persistent partition, refreshed when the bundle changes, and not a
        # symlink into the store.
        echo "MU300 kernel modules ${kernelRelease} into /lib/modules" >&2
        ${pkgs.coreutils}/bin/mkdir -p /lib /nix/persistent/lib/modules
        if [ "$(${pkgs.coreutils}/bin/cat /nix/persistent/lib/modules/.version 2>/dev/null)" != "${kernelModules}" ]; then
          ${pkgs.coreutils}/bin/rm -rf "/nix/persistent/lib/modules/${kernelRelease}"
          ${pkgs.coreutils}/bin/cp -a ${kernelModules}/lib/modules/${kernelRelease} /nix/persistent/lib/modules/
          echo "${kernelModules}" > /nix/persistent/lib/modules/.version
        fi
        ${pkgs.coreutils}/bin/ln -sfn /nix/persistent/lib/modules /lib/modules
        ${pkgs.coreutils}/bin/rm -rf /lib/firmware
        ${pkgs.coreutils}/bin/cp -a ${../firmware} /lib/firmware
      '';
      deps = [ ];
      supportsDryActivation = false;
    };

    # The running kernel is the project's, not NixOS's. NixOS derives
    # vm.mmap_rnd_bits from its own kernel config (33, for a 48-bit VA); this
    # SoC has a 39-bit VA, the write is rejected and systemd-sysctl fails,
    # which leaves the system degraded. Disable the file rather than forcing an
    # empty one, so other modules keep their etc entries.
    environment.etc."sysctl.d/55-nixos-aslr-entropy.conf".enable = false;

    assertions = [
      {
        assertion = !(cfg.rearmSlot && cfg.lockSlot);
        message = "lantian.mu300.rearmSlot and lockSlot both write the misc slot block and cannot be enabled together";
      }
      {
        assertion = !cfg.containers || pkgs.stdenv.hostPlatform.system == pkgs.stdenv.buildPlatform.system;
        message = "lantian.mu300.containers requires a native aarch64 build: crun links criu, which does not cross-build";
      }
    ];

    systemd.services.mu300-boot-ok = lib.mkIf cfg.rearmSlot {
      description = "MU300 mark Linux boot successful (re-arm the Linux slot)";
      after = [
        "network.target"
        "sshd.service"
      ];
      wantedBy = [ "multi-user.target" ];
      path = with pkgs; [
        coreutils
        gzip
        gnugrep
        iproute2
        util-linux
      ];
      serviceConfig = {
        Type = "oneshot";
        RemainAfterExit = true;
        ExecStartPre = "${pkgs.coreutils}/bin/sleep 30";
        ExecStart = "/opt/mu300/bin/mu300-next-boot --rearm";
      };
    };

    # LK drops the successful bit of a slot it has not seen boot and counts its
    # tries down; when they run out it boots Android, whose /data this device
    # cannot mount, so the board ends up in a USB enumeration loop. The slot in
    # this device's misc is not one mu300-next-boot can rebuild (its arithmetic
    # assumes the initramfs' tries=2 block), so the block is written here byte
    # for byte: the 32 verified bytes with slot b marked successful.
    systemd.services.mu300-lock-slot = lib.mkIf cfg.lockSlot {
      description = "MU300 lock the Linux boot slot (no fallback to Android)";
      after = [
        "network.target"
        "sshd.service"
      ];
      wantedBy = [ "multi-user.target" ];
      serviceConfig = {
        Type = "oneshot";
        RemainAfterExit = true;
        ExecStartPre = "${pkgs.coreutils}/bin/sleep 30";
        ExecStart = pkgs.writeShellScript "mu300-lock-slot" ''
          set -eu
          # A store symlink here is unreadable from the initramfs (its absolute
          # target resolves against the ramdisk), and the boot then rewrites
          # Android's slot into misc; keep it a real file.
          conf=/etc/mu300/default-boot
          if [ -L "$conf" ] || [ "$(cat "$conf" 2>/dev/null || true)" != linux ]; then
              rm -f "$conf"
              printf 'linux\n' > "$conf"
              echo "wrote $conf as a real file"
          fi
          slot=$(cat /run/mu300/linux-slot 2>/dev/null || true)
          if [ "$slot" != b ]; then
              echo "linux slot is $slot: nothing to lock"
              exit 0
          fi
          misc=$(cat /run/mu300/misc-dev 2>/dev/null || true)
          if [ -z "$misc" ] || [ ! -b "$misc" ]; then
              echo "misc device unknown; left alone"
              exit 1
          fi
          # The only block the bootloader control lives in is the misc partition:
          # check the partition name before writing anything, so a stale or wrong
          # /run/mu300/misc-dev cannot put 32 bytes at offset 2048 of another disk.
          partname=$(${pkgs.coreutils}/bin/cat "/sys/class/block/$(${pkgs.coreutils}/bin/basename "$(${pkgs.coreutils}/bin/readlink -f "$misc")")/uevent" 2>/dev/null | ${pkgs.gnused}/bin/sed -n 's/^PARTNAME=//p')
          if [ "$partname" != misc ]; then
              echo "$misc is not the misc partition (PARTNAME=${"partname:-unknown"}); refusing to write"
              exit 1
          fi
          want=5f62000042434142010200009e00ff00000000000000000000000000e4dc2cc9
          read_block() { ${pkgs.coreutils}/bin/dd if=$misc bs=1 skip=2048 count=32 2>/dev/null | ${pkgs.coreutils}/bin/od -An -tx1 -v | ${pkgs.coreutils}/bin/tr -d ' \n'; }
          cur=$(read_block)
          if [ "$cur" = "$want" ]; then
              echo "slot b is already locked"
              exit 0
          fi
          if [ "$(${pkgs.coreutils}/bin/dd if=$misc bs=1 skip=2052 count=4 2>/dev/null)" != BCAB ]; then
              echo "misc has no bootloader_control block; left alone"
              exit 1
          fi
          printf '%s' "$want" | ${pkgs.gnused}/bin/sed 's/../\\x&/g' > /run/mu300-lock.block
          printf '%s' "$cur" | ${pkgs.gnused}/bin/sed 's/../\\x&/g' > /run/mu300-lock.old
          ${pkgs.coreutils}/bin/dd if=/run/mu300-lock.block of=$misc bs=1 seek=2048 conv=notrunc 2>/dev/null
          sync
          if [ "$(read_block)" != "$want" ]; then
              # put the old block back and say whether that worked
              ${pkgs.coreutils}/bin/dd if=/run/mu300-lock.old of=$misc bs=1 seek=2048 conv=notrunc 2>/dev/null
              sync
              if [ "$(read_block)" = "$cur" ]; then
                  echo "the write did not verify; restored the original block"
              else
                  echo "the write did not verify and the restore did not either; misc needs attention"
              fi
              ${pkgs.coreutils}/bin/rm -f /run/mu300-lock.block /run/mu300-lock.old
              exit 1
          fi
          ${pkgs.coreutils}/bin/rm -f /run/mu300-lock.block /run/mu300-lock.old
          echo "slot b marked successful: the bootloader no longer falls back to Android"
        '';
      };
    };
  };
}
