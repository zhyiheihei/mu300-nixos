# The project's modem stack as NixOS units.
#
# The scripts are the project's own (/opt/mu300/bin, unpacked into the image at
# its fixed paths, with store shebangs); what this module adds is the unit
# wiring, the vendor account the Android daemons run as, and the tool set their
# PATH needs.
#
# On the 7.3 kernel the modem stack is not in the boot image at all: the
# initramfs loads the boot-critical modules only, and extra-modules loads the
# SIPC/modem stack from /lib/modules once userspace is up (a gadget created
# while those modules are loaded would transmit nothing the host ever sees, so
# it cannot happen before the initramfs binds the gadget).
{
  config,
  lib,
  pkgs,
  ...
}:

let
  cfg = config.lantian.mu300.modem;

  # What the project's scripts call by name. They run from /opt/mu300/bin with
  # their own PATH additions; a systemd unit's PATH is otherwise empty.
  tools = with pkgs; [
    bash
    coreutils
    findutils
    gawk
    gnugrep
    gnused
    iproute2
    jq
    kmod
    nftables
    procps
    util-linux
    (if builtins.elem "mount" pkgs.util-linux.outputs then pkgs.util-linux.mount else pkgs.util-linux)
    which
    ethtool
    systemd
  ];

  # One of the three is enough (systemd's `|` prefix): on mainline the driver is
  # in the initramfs but /dev/modem only appears seconds after sysinit starts.
  vendorCondition = [
    "|/sys/module/sprd_modem_loader"
    "|/dev/modem"
    "|/dev/pmsys"
  ];
in
{
  options.lantian.mu300.modem = {
    enable = lib.mkEnableOption "the project's modem stack (modem_control, AT channels, mobile data)";

    data = lib.mkOption {
      type = lib.types.bool;
      default = true;
      description = "Bring the mobile data call up at boot (mu300-mobile-data).";
    };
  };

  config = lib.mkIf cfg.enable {
    # android-run switches these daemons to mu300vnd when setpriv supports it;
    # ueventd-perms.sh assigns their device nodes to the same account.
    users.groups.mu300vnd = { };
    users.users.mu300vnd = {
      group = "mu300vnd";
      isSystemUser = true;
      description = "MU300 Android vendor daemons (modem_control, refnotify)";
    };

    systemd.services = {
      mu300-extra-modules = {
        description = "MU300 extra vendor drivers (modem stack on mainline, thermal, LEDs, SAR, SIM tray, DVFS)";
        after = [ "mu300-vendor.service" "systemd-modules-load.service" ];
        wantedBy = [ "multi-user.target" ];
        path = tools;
        serviceConfig = {
          Type = "oneshot";
          RemainAfterExit = true;
          ExecStartPre = "${pkgs.coreutils}/bin/sleep 20";
          ExecStart = "/opt/mu300/bin/extra-modules";
        };
      };

      mu300-vendor = {
        description = "MU300 Android vendor services (modem_control: PM/modem bring-up, disarms PM watchdog)";
        unitConfig = {
          DefaultDependencies = false;
          ConditionPathExists = vendorCondition;
        };
        after = [ "local-fs.target" "systemd-udevd.service" ];
        before = [ "sysinit.target" ];
        wantedBy = [ "sysinit.target" ];
        path = tools;
        serviceConfig = {
          Type = "simple";
          # the node appears a few seconds after sysinit starts on mainline
          ExecStartPre = "${pkgs.bash}/bin/sh -c 'for i in $(seq 1 60); do [ -e /dev/modem ] || [ -e /dev/pmsys ] && exit 0; sleep 1; done; echo \"no /dev/modem after 60 s\" >&2; exit 1'";
          ExecStart = "/opt/mu300/bin/android-vendor-start";
          # the power lamp follows the system, as the project's fixups unit does
          ExecStartPost = "/opt/mu300/bin/mu300-led power on";
          ExecStop = "/opt/mu300/bin/mu300-led power off";
          Restart = "on-failure";
          RestartSec = 3;
        };
      };

      mu300-cp_diskserver = {
        description = "MU300 Android vendor daemon cp_diskserver";
        unitConfig = {
          DefaultDependencies = false;
          ConditionPathExists = vendorCondition;
          Conflicts = [ "shutdown.target" ];
        };
        after = [ "local-fs.target" "systemd-udevd.service" ];
        before = [ "mu300-vendor.service" "shutdown.target" ];
        requires = [ "mu300-vendor.service" ];
        wantedBy = [ "multi-user.target" ];
        path = tools;
        serviceConfig = {
          ExecStart = "/opt/mu300/bin/android-run cp_diskserver";
          Restart = "on-failure";
          RestartSec = 5;
        };
      };

      mu300-refnotify = {
        description = "MU300 Android vendor daemon refnotify";
        unitConfig.ConditionPathExists = vendorCondition;
        after = [ "mu300-vendor.service" ];
        requires = [ "mu300-vendor.service" ];
        wantedBy = [ "multi-user.target" ];
        path = tools;
        serviceConfig = {
          # modem_control needs a few seconds to bring the modem up first
          ExecStartPre = "${pkgs.coreutils}/bin/sleep 12";
          ExecStart = "/opt/mu300/bin/android-run refnotify";
          Restart = "on-failure";
          RestartSec = 5;
        };
      };

      mu300-modem-log = {
        description = "MU300 modem log channel drain";
        after = [ "mu300-extra-modules.service" ];
        wants = [ "mu300-extra-modules.service" ];
        wantedBy = [ "multi-user.target" ];
        path = tools;
        serviceConfig = {
          ExecStart = "/opt/mu300/bin/modem-log-drain";
          Restart = "always";
          RestartSec = 10;
        };
      };

      mu300-atd = {
        description = "MU300 modem AT channel keeper (nr1)";
        unitConfig = {
          ConditionPathExists = [
            "|/dev/stty_nr1"
            "|/dev/stty_nr4"
          ];
          StartLimitIntervalSec = 0;
        };
        after = [ "mu300-vendor.service" ];
        wants = [ "mu300-vendor.service" ];
        wantedBy = [ "multi-user.target" ];
        path = tools;
        serviceConfig = {
          ExecStart = "/opt/mu300/bin/mu300-atd";
          Restart = "always";
          RestartSec = 10;
        };
      };

      mu300-atd2 = {
        description = "MU300 modem AT channel keeper, second channel (nr2) for mobile data";
        unitConfig = {
          ConditionPathExists = [
            "|/dev/stty_nr2"
            "|/dev/stty_nr5"
          ];
          StartLimitIntervalSec = 0;
        };
        after = [ "mu300-vendor.service" ];
        wants = [ "mu300-vendor.service" ];
        wantedBy = [ "multi-user.target" ];
        path = tools;
        environment = {
          MU300_AT_ROLE = "data";
          MU300_AT_DIR = "/run/mu300-at2";
          # no URC channel here, the nr1 daemon reads the URCs
          MU300_AT_URC_CHANNELS = "";
        };
        serviceConfig = {
          ExecStart = "/opt/mu300/bin/mu300-atd";
          Restart = "always";
          RestartSec = 10;
        };
      };

      mu300-mobile-data = lib.mkIf cfg.data {
        description = "MU300 mobile data (AT + sipa_eth0) with NAT for USB/Wi-Fi clients";
        unitConfig = {
          ConditionPathExists = vendorCondition ++ [ "!/run/mu300/charging-boot" ];
        };
        after = [
          "mu300-vendor.service"
          "mu300-atd.service"
        ];
        wants = [
          "mu300-vendor.service"
          "mu300-atd.service"
        ];
        wantedBy = [ "multi-user.target" ];
        path = tools;
        serviceConfig = {
          Type = "oneshot";
          RemainAfterExit = true;
          EnvironmentFile = "-/etc/mu300/mobile-data.conf";
          # the modem needs a little time after "Modem Alive" before the SIM answers
          ExecStartPre = "${pkgs.coreutils}/bin/sleep 15";
          ExecStart = "/opt/mu300/bin/mobile-data up";
          ExecStop = "/opt/mu300/bin/mobile-data down";
          # tearing the data call down talks to the modem; a reboot must not wait for that
          TimeoutStopSec = 15;
          Restart = "on-failure";
          RestartSec = 30;
        };
      };

      mu300-mobile-data-watch = lib.mkIf cfg.data {
        description = "MU300 mobile data watchdog (reconnect after modem resets)";
        unitConfig.ConditionPathExists = vendorCondition;
        after = [ "mu300-mobile-data.service" ];
        wants = [ "mu300-mobile-data.service" ];
        wantedBy = [ "multi-user.target" ];
        path = tools;
        serviceConfig = {
          Type = "simple";
          EnvironmentFile = "-/etc/mu300/mobile-data.conf";
          ExecStart = "/opt/mu300/bin/mobile-data watch";
          Restart = "always";
          RestartSec = 30;
        };
      };
    };

    # APN and PDP type, when the carrier needs them; absent is fine.
    environment.etc."mu300/mobile-data.conf" = lib.mkDefault {
      text = "";
      mode = "0600";
    };
  };
}
