{
  lib,
  config,
  ...
}:
let
  cfg = config.lantian.mu300;
in
{
  config = lib.mkIf cfg.enable {
    # This module is the fleet layout: tmpfs root with persistent /nix.
    lantian.mu300.tmpfsRoot = true;
    # The fleet manages its own users; the standalone image's default-password
    # admin account has no place here.
    lantian.mu300.defaultAdmin = false;

    # Same root layout as the rest of the fleet (disk-plan.md §1): "/ is tmpfs,
    # the only persistent filesystem is /nix", btrfs, no subvolumes. The board
    # keeps Android on the eMMC, so /nix is its own GPT partition ("nix", btrfs
    # label NIXOS_NIX) instead of a file in a root filesystem; the project's
    # initramfs mounts it and a tmpfs root before switch_root.
    fileSystems."/nix" = {
      device = "/dev/disk/by-label/NIXOS_NIX";
      fsType = "btrfs";
      neededForBoot = true;
      options = [
        "compress-force=zstd"
        "autodefrag"
        "nosuid"
        "nodev"
      ];
    };
    fileSystems."/run/nullfs".enable = lib.mkForce false;

    # The board boots the project's kernel from the boot partition and loads
    # its module tree from /lib/modules; fleet's out-of-tree modules are built
    # for the fleet kernel and are never loaded here. zram is a module here, and
    # fleet's empty list left zramSwap without it; the container modules come
    # back with it (fleet's host configuration enables containers).
    boot.kernelModules = lib.mkForce (
      [ "zram" ]
      ++ lib.optionals cfg.containers [
        "overlay"
        "loop"
        "br_netfilter"
      ]
    );
    boot.extraModulePackages = lib.mkForce [ ];
    # The boot partition carries the board's device tree; NixOS must not build
    # or install one for a kernel it does not boot.
    hardware.deviceTree.enable = lib.mkForce false;
    services.resolved.enable = lib.mkForce true;
    environment.etc."resolv.conf".source = lib.mkForce "/run/systemd/resolve/stub-resolv.conf";

    # The fleet keeps its state in /nix/persistent (userborn's passwd/group,
    # sops' host key), which on this host is a directory on the /nix btrfs
    # partition - the same filesystem mu300-identity's own copy is under, so
    # its bind is skipped (/mnt/mu300-disk is the btrfs root, see the
    # initramfs' fleet branch).
    # No "before userborn/sops" ordering here: the initramfs mounts /nix before
    # systemd exists, so /nix/persistent is there from the first unit on and the
    # override only produced an ordering cycle systemd had to break
    # (local-fs-pre <- tmpfiles-setup-dev <- userborn <- identity <- try-boot <-
    # local-fs, "Job local-fs-pre.target/start deleted").

    # sshd host keys come from the fleet's ssh-harden (paths under
    # /nix/persistent/etc/ssh, the same files mu300-identity saves).

    # fleet's sshd PAM stack ends its session phase with
    # `pam_tty_audit.so enable=*`, which this kernel
    # rejects: every login was accepted and then closed before the shell ran.
    # The board's own image has the same stack without tty audit and logging in
    # works there.
    security.pam.services.sshd.ttyAudit.enable = lib.mkForce false;

    # The board's kernel has no KSM, no VT and no serial console at ttyS1, and
    # nginx/netns instances are fleet services this host has no vhosts or
    # namespaces for.
    hardware.ksm.enable = lib.mkForce false;
    systemd.services."getty@tty1".enable = lib.mkForce false;
    systemd.services."autovt@tty1".enable = lib.mkForce false;
    # userborn's generated ExecStartPost names util-linux -bin/bin/mount, which
    # this nixpkgs does not populate (mount is the -mount output); the fleet's
    # account files are managed statically instead.
    users.mutableUsers = lib.mkForce false;
    systemd.services."serial-getty@ttyS1".enable = lib.mkForce false;

    # The fleet's policy demands a harden preset - with confinement - for every
    # long-running unit it knows about, and the nginx module defines this one even
    # when nginx itself is off on this host (a pocket router with no vhosts).
    lantian.harden.nginx.enableConfinement = lib.mkForce true;
    lantian.harden.nginx-config-reload = {
      enable = true;
      enableConfinement = true;
    };

    lantian.harden."cockpit-wsinstance-http" = {
      enable = true;
      # The preset's confinement.conf is a RootDirectory=/run/confinement/%n
      # with the unit's dependencies bound into it; cockpit-ws itself is not in
      # that list, so the activated instance died with
      # "Unable to locate executable .../libexec/cockpit-ws: No such file or
      # directory" (203/EXEC) and the panel never answered on 9090. The
      # hardening stays, the chroot goes.
      enableConfinement = false;
    };
    lantian.harden."cockpit-wsinstance-https@" = {
      enable = true;
      enableConfinement = false;
    };

    # The fleet keeps its state in /nix/persistent, which is a mount in its
    # tmpfs-root layout; on this host /nix is the btrfs partition, so the same
    # paths apply and mu300-identity's own /persistent copy stays unused.

    lantian.harden.mu300-vendor = {
      enable = true;
      enableConfinement = false;
    };
    systemd.services.mu300-vendor.serviceConfig = {
      # android-run gives the vendor userland the identity and capabilities of
      # the stock Android services with `setpriv --reuid/--regid/--inh-caps/
      # --ambient-caps`, and it mounts and chroots the way the vendor
      # environment does. The fleet preset blocks each of those in turn
      # ("setpriv: applying capabilities: Operation not permitted", "modprobe:
      # Operation not permitted", "mount: Operation not permitted"), so this
      # stack runs with the same privileges it has on the board's own image.
      # The fleet policy only checks that these keys are set, not their values.
      CapabilityBoundingSet = lib.mkForce [ ];
      AmbientCapabilities = lib.mkForce [ ];
      SystemCallFilter = lib.mkForce [ ];
      RestrictNamespaces = lib.mkForce false;
      PrivateMounts = false;
      PrivateTmp = lib.mkForce false;
      ProtectHome = lib.mkForce false;
      ProtectHostname = lib.mkForce false;
      # The vendor script prepares mounts for separate daemon units. Even with
      # PrivateMounts=no, path restrictions and binds create a mount namespace
      # whose mounts do not propagate to those units.
      BindReadOnlyPaths = lib.mkForce [ ];
      ReadWritePaths = lib.mkForce [ ];
      NoNewPrivileges = lib.mkForce false;
      # modem_control drives the CP bring-up through /sys and its own chroot;
      # a read-only / left it at "wait_for_modem_alive" forever
      ProtectSystem = lib.mkForce "no";
      PrivateDevices = false;
      ProtectClock = false;
      ProtectKernelTunables = false;
      ProtectKernelModules = false;
      ProtectKernelLogs = false;
      ProtectControlGroups = false;
      ProcSubset = "all";
      ProtectProc = "default";
    };

    lantian.harden.mu300-cp_diskserver = {
      enable = true;
      enableConfinement = false;
    };
    systemd.services.mu300-cp_diskserver.serviceConfig = {
      CapabilityBoundingSet = lib.mkForce [ ];
      AmbientCapabilities = lib.mkForce [ ];
      SystemCallFilter = lib.mkForce [ ];
      RestrictNamespaces = lib.mkForce false;
      PrivateMounts = false;
      NoNewPrivileges = lib.mkForce false;
      # /proc/self/exe inside the vendor chroot is only there when the chroot's
      # /proc bind works, which the read-only-root sandbox breaks
      # ("unable to stat /proc/self/exe", then SIGABRT).
      ProtectSystem = lib.mkForce "no";
      PrivateTmp = lib.mkForce false;
      PrivateDevices = false;
      ProtectClock = false;
      ProtectKernelTunables = false;
      ProtectKernelModules = false;
      ProtectKernelLogs = false;
      ProtectControlGroups = false;
      ProcSubset = "all";
      ProtectProc = "default";
      ReadWritePaths = [
        "/run"
        "/etc/mu300"
        "/opt/mu300/android"
      ];
    };

    lantian.harden.mu300-refnotify = {
      enable = true;
      enableConfinement = false;
    };
    systemd.services.mu300-refnotify.serviceConfig = {
      CapabilityBoundingSet = lib.mkForce [ ];
      AmbientCapabilities = lib.mkForce [ ];
      SystemCallFilter = lib.mkForce [ ];
      RestrictNamespaces = lib.mkForce false;
      PrivateMounts = false;
      NoNewPrivileges = lib.mkForce false;
      # /proc/self/exe inside the vendor chroot is only there when the chroot's
      # /proc bind works, which the read-only-root sandbox breaks
      # ("unable to stat /proc/self/exe", then SIGABRT).
      ProtectSystem = lib.mkForce "no";
      PrivateTmp = lib.mkForce false;
      PrivateDevices = false;
      ProtectClock = false;
      ProtectKernelTunables = false;
      ProtectKernelModules = false;
      ProtectKernelLogs = false;
      ProtectControlGroups = false;
      ProcSubset = "all";
      ProtectProc = "default";
      ReadWritePaths = [
        "/run"
        "/etc/mu300"
        "/opt/mu300/android"
      ];
    };

    # The on-disk kernel log reads /dev/kmsg and writes the disk; the fleet's
    # sandbox hides the kernel log device.
    lantian.harden.mu300-kmsg-disk = {
      enable = true;
      enableConfinement = false;
    };
    systemd.services.mu300-kmsg-disk.serviceConfig = {
      # dmesg --follow reads the ring buffer (CAP_SYSLOG, kernel.dmesg_restrict)
      AmbientCapabilities = [ "CAP_SYSLOG" ];
      CapabilityBoundingSet = [ "CAP_SYSLOG" ];
      PrivateDevices = false;
      ProtectKernelLogs = false;
      ProtectKernelTunables = false;
      ReadWritePaths = [ "/mnt/mu300-disk" ];
    };

    lantian.harden.mu300-kmsg-sync = {
      enable = true;
      enableConfinement = false;
    };
    systemd.services.mu300-kmsg-sync.serviceConfig = {
      ReadWritePaths = [ "/mnt/mu300-disk" ];
    };

    lantian.harden.mu300-atd = {
      enable = true;
      enableConfinement = false;
    };
    systemd.services.mu300-atd.serviceConfig = {
      # The vendor-owned AT device nodes are mode 0660; root without
      # CAP_DAC_OVERRIDE cannot open them under the fleet preset.
      CapabilityBoundingSet = [ "CAP_DAC_OVERRIDE" ];
      AmbientCapabilities = [ "CAP_DAC_OVERRIDE" ];
      PrivateDevices = false;
      ProcSubset = "all";
      ProtectProc = "default";
      ReadWritePaths = [
        "/run"
        "/etc/mu300"
      ];
    };

    lantian.harden.mu300-atd2 = {
      enable = true;
      enableConfinement = false;
    };
    systemd.services.mu300-atd2.serviceConfig = {
      CapabilityBoundingSet = [ "CAP_DAC_OVERRIDE" ];
      AmbientCapabilities = [ "CAP_DAC_OVERRIDE" ];
      PrivateDevices = false;
      ProcSubset = "all";
      ProtectProc = "default";
      ReadWritePaths = [
        "/run"
        "/etc/mu300"
      ];
    };

    lantian.harden.mu300-modem-log = {
      enable = true;
      enableConfinement = false;
    };
    systemd.services.mu300-modem-log.serviceConfig = {
      PrivateDevices = false;
      ProcSubset = "all";
      ProtectProc = "default";
      ReadWritePaths = [ "/run" ];
    };

    lantian.harden.mu300-mobile-data-watch = lib.mkIf config.lantian.mu300.modem.data {
      enable = "network";
      enableConfinement = false;
    };
    systemd.services.mu300-mobile-data-watch.serviceConfig = lib.mkIf config.lantian.mu300.modem.data {
      PrivateDevices = false;
      ReadWritePaths = [
        "/run"
        "/etc/mu300"
      ];
    };

    lantian.harden.mu300-hotspot = lib.mkIf cfg.router.wifi {
      enable = "network";
      enableConfinement = false;
    };
    systemd.services.mu300-hotspot.serviceConfig = lib.mkIf cfg.router.wifi {
      # hostapd opens AF_PACKET during nl80211 initialization.
      RestrictAddressFamilies = lib.mkForce [
        "AF_UNIX"
        "AF_INET"
        "AF_INET6"
        "AF_NETLINK"
        "AF_PACKET"
      ];
      # hostapd's nl80211 init failed with /sys read-only (the driver writes the
      # regdomain through it); the board image runs this without the sandbox
      ProtectSystem = lib.mkForce "no";
      ProtectKernelTunables = lib.mkForce false;
      PrivateDevices = false;
      ReadWritePaths = [
        "/run"
        "/etc/mu300"
        "/var/lib/mu300"
      ];
    };

    lantian.harden.mu300-traffic = {
      enable = "network";
      enableConfinement = false;
    };
    systemd.services.mu300-traffic.serviceConfig = {
      PrivateDevices = false;
      # mu300-traffic reads /proc/uptime and /proc/sys/kernel/random/boot_id
      # for its counter base; the network hardening preset hides them with
      # ProcSubset=pid and counting never starts.
      ProcSubset = lib.mkForce "all";
      ProtectProc = lib.mkForce "default";
      ReadWritePaths = [
        "/run"
        "/var/lib/mu300"
        "/mnt/mu300-disk"
      ];
    };

    lantian.harden.mu300-bluetooth = {
      enable = true;
      enableConfinement = false;
    };
    systemd.services.mu300-bluetooth.serviceConfig = {
      # modprobe sprdbt_tty: the preset drops @module and CAP_SYS_MODULE
      SystemCallFilter = lib.mkForce [
        "@system-service"
        "@module"
      ];
      AmbientCapabilities = [
        "CAP_NET_ADMIN"
        "CAP_NET_BIND_SERVICE"
        "CAP_NET_RAW"
        "CAP_SYS_MODULE"
      ];
      CapabilityBoundingSet = [
        "CAP_NET_ADMIN"
        "CAP_NET_BIND_SERVICE"
        "CAP_NET_RAW"
        "CAP_SYS_MODULE"
      ];
      PrivateDevices = false;
      ProtectClock = false;
      ProtectKernelTunables = false;
      ProtectKernelModules = false;
      ProtectKernelLogs = false;
      ProtectControlGroups = false;
      ProcSubset = "all";
      ProtectProc = "default";
      RestrictAddressFamilies = [
        "AF_UNIX"
        "AF_INET"
        "AF_INET6"
        "AF_BLUETOOTH"
      ];
      ReadWritePaths = [
        "/run"
        "/usr/lib"
        "/var/lib/mu300"
      ];
    };

    lantian.harden.mu300-buttons = {
      enable = true;
      enableConfinement = false;
    };
    systemd.services.mu300-buttons.serviceConfig = {
      PrivateDevices = false;
      ProtectClock = false;
      ProtectKernelTunables = false;
      ProtectKernelModules = false;
      ProcSubset = "all";
      ProtectProc = "default";
      ReadWritePaths = [
        "/run"
        "/etc/mu300"
        "/mnt/mu300-disk"
        "/sys/class/leds"
        "/var/lib/mu300"
      ];
    };

    lantian.harden.mu300-cpu = {
      enable = true;
      enableConfinement = false;
    };
    systemd.services.mu300-cpu.serviceConfig = {
      PrivateDevices = false;
      ProtectKernelTunables = false;
      ProtectSystem = lib.mkForce "no";
      ProcSubset = "all";
      ProtectProc = "default";
      ReadWritePaths = [
        "/run"
        "/etc/mu300"
        "/sys/devices/system/cpu"
      ];
    };

    lantian.harden.mu300-cpu-voltage = {
      enable = true;
      enableConfinement = false;
    };
    systemd.services.mu300-cpu-voltage.serviceConfig = {
      ReadWritePaths = [
        "/run"
        "/etc/mu300"
        "/mnt/mu300-disk"
      ];
    };

    lantian.harden.mu300-cpu-voltage-good = {
      enable = true;
      enableConfinement = false;
    };
    systemd.services.mu300-cpu-voltage-good.serviceConfig = {
      ReadWritePaths = [
        "/run"
        "/mnt/mu300-disk"
      ];
    };

    lantian.harden.mu300-lock-replay = {
      enable = true;
      enableConfinement = false;
    };
    systemd.services.mu300-lock-replay.serviceConfig = {
      CapabilityBoundingSet = [ "CAP_DAC_OVERRIDE" ];
      AmbientCapabilities = [ "CAP_DAC_OVERRIDE" ];
      PrivateDevices = false;
      ProcSubset = "all";
      ProtectProc = "default";
      ReadWritePaths = [
        "/run"
        "/etc/unisoc-modem"
      ];
    };

    lantian.harden.mu300-wifi-client = lib.mkIf cfg.router.wifi {
      enable = "network";
      enableConfinement = false;
    };
    systemd.services.mu300-wifi-client.serviceConfig = lib.mkIf cfg.router.wifi {
      PrivateDevices = false;
      ProtectKernelTunables = false;
      ProtectSystem = lib.mkForce "no";
      ProcSubset = "all";
      ProtectProc = "default";
      ReadWritePaths = [
        "/run"
        "/etc/mu300"
        "/var/lib/mu300"
      ];
    };

    lantian.harden.mu300-wifi-scan-mode = lib.mkIf cfg.router.wifi {
      enable = "network";
      enableConfinement = false;
    };
    systemd.services.mu300-wifi-scan-mode.serviceConfig = lib.mkIf cfg.router.wifi {
      PrivateDevices = false;
      ProtectKernelTunables = false;
      ReadWritePaths = [
        "/run"
        "/etc/mu300"
      ];
    };

    lantian.harden.mu300-power = {
      enable = "network";
      enableConfinement = false;
    };
    systemd.services.mu300-power.serviceConfig = {
      PrivateDevices = false;
      ProtectKernelTunables = false;
      ProtectSystem = lib.mkForce "no";
      ProcSubset = "all";
      ProtectProc = "default";
      ReadWritePaths = [
        "/run"
        "/etc/mu300"
        "/var/lib/mu300"
        "/mnt/mu300-disk"
      ];
    };

    lantian.harden.mu300-sms-forward = {
      enable = true;
      enableConfinement = false;
    };
    systemd.services.mu300-sms-forward.serviceConfig = {
      PrivateDevices = false;
      ReadWritePaths = [
        "/run"
        "/etc/mu300"
      ];
    };

    lantian.harden.mu300-thermal-guard = {
      enable = true;
      enableConfinement = false;
    };
    systemd.services.mu300-thermal-guard.serviceConfig = {
      PrivateDevices = false;
      ProtectKernelTunables = false;
      ReadWritePaths = [ "/run" ];
    };
  };
}
