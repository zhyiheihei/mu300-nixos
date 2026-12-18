# The rest of the project's userland as NixOS units: Wi-Fi, the LAN bridge,
# the hotspot, the LEDs, traffic accounting, the toolkit's TTL/TCP settings and
# the firewall.
#
# The scripts are the project's; this module only supplies the units, the tool
# set their PATH needs, and the pieces NixOS would otherwise fight over (zram,
# the firewall, dnsmasq on br-lan).
{
  config,
  lib,
  pkgs,
  ...
}:

let
  cfg = config.lantian.mu300.router;

  tools = with pkgs; [
    bash
    busybox
    coreutils
    curl
    findutils
    gawk
    gnugrep
    gnused
    gnutar
    gzip
    hostapd
    i2c-tools
    iproute2
    iw
    iptables
    jq
    kmod
    msmtp
    nftables
    openssl
    procps
    shadow
    systemd
    util-linux
    (if builtins.elem "mount" pkgs.util-linux.outputs then pkgs.util-linux.mount else pkgs.util-linux)
    which
    wirelesstools
    wpa_supplicant
  ];
in
{
  options.lantian.mu300.router = {
    enable = lib.mkEnableOption "the project's Wi-Fi, LAN bridge and hotspot";

    wifi = lib.mkOption {
      type = lib.types.bool;
      default = true;
      description = "Load the WCN driver and bring the hotspot up at boot.";
    };
  };

  config = lib.mkIf cfg.enable {
    # networkd must not touch the WCN interface: joining IPv6 multicast on
    # wlan0 while its firmware is still asleep is a transmit, the driver logs
    # "iface_start_xmit … should not send this data" / "fw_awake = 0", re-inits
    # the firmware ("sprd_uninit_fw") and the board loses power ~1 s later —
    # every boot of the fleet image, before the AP was even started
    # (2026-12-14/15). hostapd owns this radio.
    #
    # This is not conditional on the hotspot: with the radio off the driver is
    # still loaded (extra-modules loads the vendor set), networkd finds a wlan0
    # nobody else claims, brings it up and wedges the chip — the fleet image did
    # exactly that and reset every two minutes.
    systemd.network.networks."05-mu300-wlan0" = {
      matchConfig.Name = "wlan0";
      linkConfig.Unmanaged = true;
    };

    # bluetoothd for the controller bluetooth-start attaches; the power key is
    # mu300-buttons' (logind would otherwise power the board off at a touch).
    hardware.bluetooth.enable = lib.mkDefault cfg.wifi;
    services.logind.settings.Login = {
      HandlePowerKey = "ignore";
      HandlePowerKeyLongPress = "ignore";
    };

    # Off by default: the pin's five presses switch the next boot to an Android
    # this board cannot mount, and the 10 s hold resets the settings.
    environment.etc."mu300/reset-pin" = {
      text = "off";
      mode = "0644";
    };

    # A card appearing or going away is the only trigger; the internal disk
    # (mmcblk0) never matches these rules.
    services.udev.extraRules = ''
      KERNEL=="mmcblk1p1", ACTION=="add", TAG+="systemd", ENV{SYSTEMD_WANTS}+="mu300-sdcard@%k.service"
      KERNEL=="mmcblk1p1", ACTION=="remove", TAG+="systemd", ENV{SYSTEMD_WANTS}+="mu300-sdcard-umount.service"
    '';

    systemd.services = lib.mkMerge [
      {
        mu300-modprobe-guard = {
          description = "MU300: rare protocols and filesystems not loaded on demand";
          unitConfig = {
            DefaultDependencies = false;
          };
          after = [
            "local-fs.target"
            "systemd-sysctl.service"
          ];
          before = [ "sysinit.target" ];
          wantedBy = [ "sysinit.target" ];
          path = tools;
          serviceConfig = {
            Type = "oneshot";
            RemainAfterExit = true;
            ExecStart = "/opt/mu300/bin/mu300-modprobe-guard --prepare";
          };
        };

        # modprobe reads modules.dep; the image has it (depmod runs in the build),
        # but the project's scripts also try insmod directly.
        mu300-wifi = lib.mkIf cfg.wifi {
          description = "MU300 Wi-Fi (SC2355/Marlin3 over PCIe)";
          after = [
            "mu300-vendor.service"
            "systemd-udevd.service"
          ];
          wants = [ "mu300-vendor.service" ];
          wantedBy = [ "multi-user.target" ];
          path = tools;
          serviceConfig = {
            Type = "oneshot";
            RemainAfterExit = true;
            ExecStart = "/opt/mu300/bin/wifi-start";
          };
        };

        mu300-hotspot = lib.mkIf cfg.wifi {
          description = "MU300 Wi-Fi hotspot";
          unitConfig.ConditionPathExists = [
            "/etc/mu300/hotspot.conf"
            "!/run/mu300/charging-boot"
            "!/run/mu300-wifi-client.active"
            "!/run/mu300-wifi-scan-mode"
          ];
          after = [
            "mu300-wifi.service"
            "mu300-wifi-client.service"
            "mu300-wifi-scan-mode.service"
            "systemd-networkd.service"
          ];
          requires = [ "mu300-wifi.service" ];
          conflicts = [ "wpa_supplicant.service" ];
          wantedBy = [ "multi-user.target" ];
          path = tools;
          serviceConfig = {
            # The open of the AP is what powers the SC2355 and loads its firmware:
            # with the chip asleep every write is dropped ("fw_awake = 0",
            # "CMD_RND_MAC ... EXEC_ERROR") and a regdomain set or a scan never
            # brings it up, so waiting for the country before hostapd (what this
            # unit used to do) blocked the AP forever. The project's OpenWrt
            # implementation does the opposite (openwrt/overlay/etc/hotplug.d/misc/
            # 10-mu300-wcn after kanoqwq): start the AP, and if it came up under the
            # world domain (hostapd reports the AP DISABLED) restart Wi-Fi once -
            # the second start has a live chip. Restart=on-failure with the post
            # step below is the same single retry.
            ExecStartPre = pkgs.writeShellScript "mu300-hotspot-pre" ''
              set -eu
              # mu300-wifi waits for the vendor stack, so wlan0 only shows up ~100 s
              # into the boot on the fleet image.
              for n in $(seq 1 180); do [ -e /sys/class/net/wlan0 ] && break; sleep 1; done
              [ -e /sys/class/net/wlan0 ] || { echo "wlan0 never appeared" >&2; exit 1; }
              ${pkgs.iproute2}/bin/ip link set wlan0 up || true
              # Best effort: the chip drops this while asleep and hostapd's own
              # COUNTRY_UPDATE lands it once the AP opens; the post step retries
              # it after the AP is up.
              c=$(sed -n "s/^COUNTRY=//p" /etc/mu300/hotspot.conf 2>/dev/null | head -1)
              c=''${c:-CN}
              ${pkgs.iw}/bin/iw reg set "$c" 2>/dev/null || true
            '';
            ExecStart = "/opt/mu300/bin/hotspot-start";
            # F50's Wi-Fi lamp is the PMIC keypad backlight; the network lamp is
            # driven by mobile-data itself.
            # Before the AP is up the WCN firmware is still powered off, so the
            # earlier `iw reg set` is dropped ("CMD_SET_REGDOM in case of power
            # off") and hostapd's own COUNTRY_UPDATE is what lands. Applying it
            # again here, once the radio is definitely on, is what makes a later
            # AP restart (band switch, wifi.set) safe: with the country already
            # set the restart completes, without it the driver re-inits its
            # firmware and the board loses power (2026-12-14).
            ExecStartPost = [
              (pkgs.writeShellScript "mu300-hotspot-regdom" ''
                c=$(sed -n "s/^COUNTRY=//p" /etc/mu300/hotspot.conf 2>/dev/null | head -1)
                c=''${c:-CN}
                for n in $(seq 1 10); do
                    ${pkgs.iw}/bin/iw reg get 2>/dev/null | grep -q "country $c:" && exit 0
                    ${pkgs.iw}/bin/iw reg set "$c" 2>/dev/null || true
                    sleep 1
                done
                echo "regdomain $c still not set after the AP came up" >&2
              '')
              "-/opt/mu300/bin/hotspot-verify"
              "/opt/mu300/bin/mu300-led wifi on"
            ];
            ExecStopPost = [
              "/opt/mu300/bin/hotspot-stop"
              "/opt/mu300/bin/mu300-led wifi off"
            ];
            Restart = "on-failure";
            # Failures before the AP opens (wlan0 missing, hostapd refused) restart
            # here; a restart is only safe once the country has landed, so let it
            # retry after the post step had time to set it.
            RestartSec = 30;
          };
        };

        # Off until /etc/mu300/sms-forward.conf exists, as on the project's own
        # image: forwarding moves messages off the SIM, which no default should do.
        mu300-sms-forward = {
          description = "MU300 SMS forwarding (new SIM messages to the configured target)";
          unitConfig.ConditionPathExists = [ "/etc/mu300/sms-forward.conf" ];
          after = [
            "mu300-atd.service"
            "mu300-mobile-data.service"
          ];
          wantedBy = [ "multi-user.target" ];
          path = tools;
          environment = {
            MU300_SMS_STATE = "/etc/mu300/sms-forward.d/watch";
            MU300_SMS_WATCH_FROM_NOW = "1";
            MU300_SMS_POOL = "/etc/mu300/sms-pool";
          };
          serviceConfig = {
            # Forwarding is off unless the panel/config says enabled=1; a
            # queued message from before a reboot is kicked before watching.
            ExecCondition = "${pkgs.gnugrep}/bin/grep -qsx enabled=1 /etc/mu300/sms-forward.conf";
            ExecStartPre = "-/opt/mu300/bin/mu300-sms-forward kick";
            ExecStart = "/opt/mu300/bin/sms watch /usr/libexec/unisoc-modem/forward-feed";
            StandardOutput = "null";
            StandardError = "journal";
            UMask = "0077";
            Restart = "on-failure";
            RestartSec = 30;
          };
        };

        # The SC2355 controller behind the WCN link: sprdbt_tty gives an H4 tty,
        # bluetooth-start uploads the vendor PSKey blocks and keeps btattach on
        # it. bluez's bluetoothd serves it over D-Bus. It only runs with the radio
        # (the tty comes from the WCN driver, and hardware.bluetooth.enable follows
        # cfg.wifi); with cfg.wifi off the unit stays installed but unstarted, so
        # nothing here may depend on a unit that does not exist.
        mu300-bluetooth = {
          description = "MU300 Bluetooth controller (sprdbt_tty + btattach)";
          enable = cfg.wifi;
          after = [
            "mu300-wifi.service"
            "bluetooth.service"
          ];
          wants = [ "bluetooth.service" ];
          wantedBy = [ "multi-user.target" ];
          path = tools ++ [
            pkgs.bluez
            pkgs.util-linux
            pkgs.kmod
          ];
          serviceConfig = {
            ExecStart = "/opt/mu300/bin/bluetooth-start";
            # bluetooth-start reads the PSKey blocks from /usr/lib/firmware; the
            # rootfs keeps them in /lib/firmware with the rest of the firmware.
            ExecStartPre = [
              "${pkgs.coreutils}/bin/mkdir -p /usr/lib"
              "${pkgs.coreutils}/bin/ln -sfn /lib/firmware /usr/lib/firmware"
            ];
            RuntimeDirectory = [ "mu300" ];
            StateDirectory = [ "mu300" ];
            Restart = "on-failure";
            RestartSec = 10;
          };
        };

        # Physical buttons (power, and the reset hole on KEY_VOLUMEUP). The pin's
        # Android switch and settings reset are off by default; see
        # /etc/mu300/reset-pin.
        mu300-buttons = {
          description = "MU300 buttons (power key, reset pin)";
          after = [ "mu300-vendor.service" ];
          wantedBy = [ "multi-user.target" ];
          path = tools;
          serviceConfig = {
            ExecStart = "/opt/mu300/bin/mu300-buttons";
            Restart = "on-failure";
            RestartSec = 10;
          };
        };

        # A hard reset (power cut, PMIC/PM co-processor watchdog) takes the journal
        # with it: the boots in the 2026-12-14 loop each left 933 lines and no
        # reason. This mirrors the kernel log to the disk and syncs it, so the last
        # lines before a reset survive.
        mu300-kmsg-disk = {
          description = "MU300 keep the kernel log on the disk across a hard reset";
          unitConfig.ConditionPathIsMountPoint = "/mnt/mu300-disk";
          after = [ "local-fs.target" ];
          wantedBy = [ "multi-user.target" ];
          path = [
            pkgs.coreutils
            pkgs.util-linux
          ];
          serviceConfig = {
            Type = "simple";
            Restart = "always";
            # the fleet policy refuses a shorter interval: systemd throttles at
            # 5 restarts in 10 s, so a tighter loop only delays the restart
            RestartSec = 5;
            ExecStart = pkgs.writeShellScript "mu300-kmsg-disk" ''
              set -eu
              F=/mnt/mu300-disk/.mu300/kmsg.log
              mkdir -p "$(dirname "$F")"
              if [ -f "$F" ]; then tail -n 3000 "$F" > "$F.tmp" && mv "$F.tmp" "$F"; else : > "$F"; fi
              exec ${pkgs.util-linux}/bin/dmesg --follow --level=emerg,alert,crit,err,warn |
                  ${pkgs.coreutils}/bin/tee -a "$F"
            '';
          };
        };

        mu300-kmsg-sync = {
          description = "MU300 flush the on-disk kernel log";
          unitConfig.ConditionPathIsMountPoint = "/mnt/mu300-disk";
          after = [ "mu300-kmsg-disk.service" ];
          wantedBy = [ "multi-user.target" ];
          path = [ pkgs.coreutils ];
          serviceConfig = {
            Type = "simple";
            Restart = "always";
            RestartSec = 5;
            ExecStart = pkgs.writeShellScript "mu300-kmsg-sync" ''
              while :; do
                  ${pkgs.coreutils}/bin/sync -f /mnt/mu300-disk/.mu300/kmsg.log 2>/dev/null || true
                  ${pkgs.coreutils}/bin/sleep 5
              done
            '';
          };
        };

        # The card slot (mmcblk1 on this board). Only mmcblk1p1 is ever mounted:
        # the eMMC is mmcblk0 and its partitions are off limits, so a widened
        # rule here would put a card-mount on the internal disk.
        "mu300-sdcard@" = {
          description = "MU300 SD card %I (first partition, removable card slot)";
          unitConfig = {
            DefaultDependencies = false;
            ConditionPathIsReadWrite = "/dev/%I";
          };
          serviceConfig = {
            Type = "oneshot";
            RemainAfterExit = true;
            ExecStartPre = [
              # The template unit takes an arbitrary %I: refuse anything but the
              # card slot's first partition, so it cannot mount an internal eMMC
              # partition under /mnt/sdcard.
              "${pkgs.bash}/bin/sh -c 'test \"$$1\" = mmcblk1p1 || { echo \"mu300-sdcard@ only mounts mmcblk1p1, not $$1\" >&2; exit 1; }' -- %I"
            ];
            ExecStart = [
              "${pkgs.coreutils}/bin/mkdir -p /mnt/sdcard"
              "${pkgs.busybox}/bin/mount -o noatime /dev/%I /mnt/sdcard"
            ];
            ExecStop = "${pkgs.busybox}/bin/umount -l /mnt/sdcard";
          };
        };

        mu300-sdcard-umount = {
          description = "MU300 SD card removed: drop the mount";
          serviceConfig = {
            Type = "oneshot";
            ExecStart = "${pkgs.busybox}/bin/umount -l /mnt/sdcard";
          };
        };

        mu300-toolkit = {
          description = "MU300 toolkit: performance profile, TTL and TCP congestion control";
          # "|" is systemd's OR: the toolkit applies whichever of the three
          # settings files exists (upstream's unit has exactly this, and with a
          # plain list systemd ANDs them, so nothing was ever applied).
          unitConfig.ConditionPathExists = [
            "|/etc/mu300/toolkit.conf"
            "|/etc/mu300/ttl.conf"
            "|/etc/mu300/tcp.conf"
          ];
          after = [
            "mu300-vendor.service"
            "mu300-firewall.service"
          ];
          wantedBy = [ "multi-user.target" ];
          path = tools;
          serviceConfig = {
            Type = "oneshot";
            RemainAfterExit = true;
            ExecStart = "/opt/mu300/bin/mu300-toolkit apply";
          };
        };

        mu300-traffic = {
          description = "MU300 mobile data count (per day, per billing cycle, the monthly cap)";
          after = [ "local-fs.target" ];
          wantedBy = [ "multi-user.target" ];
          path = tools;
          serviceConfig = {
            ExecStart = "/opt/mu300/bin/mu300-traffic run";
            TimeoutStopSec = 10;
            Restart = "always";
            RestartSec = 5;
          };
        };

        # The saved performance profile / cores / lowlatency must be applied at
        # boot as well as immediately by the panel.
        mu300-cpu = {
          description = "MU300 CPU: apply the saved performance profile";
          unitConfig.ConditionPathExists = "/etc/mu300/cpu.conf";
          after = [ "mu300-vendor.service" ];
          wantedBy = [ "multi-user.target" ];
          path = tools;
          serviceConfig = {
            Type = "oneshot";
            RemainAfterExit = true;
            ExecStart = "/opt/mu300/bin/mu300-cpu apply";
          };
        };

        # A clean shutdown keeps a trial voltage offset for the next boot; a
        # crash/power cut leaves the armed mark and initramfs drops it.
        mu300-cpu-voltage = {
          description = "MU300 CPU voltage offset (EXPERIMENTAL): keep the offset across a clean shutdown";
          unitConfig = {
            DefaultDependencies = false;
            RequiresMountsFor = "/mnt/mu300-disk";
            Before = [ "shutdown.target" ];
            Conflicts = [ "shutdown.target" ];
          };
          after = [ "local-fs.target" ];
          wantedBy = [ "multi-user.target" ];
          path = tools;
          serviceConfig = {
            Type = "oneshot";
            RemainAfterExit = true;
            ExecStart = "${pkgs.coreutils}/bin/true";
            ExecStop = "/opt/mu300/bin/mu300-cpu voltage shutdown";
          };
        };

        mu300-cpu-voltage-good = {
          description = "MU300 CPU voltage offset (EXPERIMENTAL): mark the offset of this boot good";
          path = tools;
          serviceConfig = {
            Type = "oneshot";
            ExecStart = "/opt/mu300/bin/mu300-cpu voltage mark-good";
          };
        };

        mu300-lock-replay = {
          description = "MU300 network locks: replay the saved ones";
          unitConfig.ConditionPathExists = "/usr/libexec/unisoc-modem/boot-replay";
          after = [ "mu300-atd.service" ];
          wantedBy = [ "multi-user.target" ];
          path = tools;
          serviceConfig = {
            Type = "oneshot";
            TimeoutStartSec = "120s";
            ExecStart = "/usr/libexec/unisoc-modem/boot-replay";
          };
        };

        # Saved Wi-Fi client is joined before the hotspot starts; the driver
        # cannot turn an AP interface back into a station without a reboot.
        mu300-wifi-client = lib.mkIf cfg.wifi {
          description = "MU300 join the saved Wi-Fi network (station mode)";
          unitConfig.ConditionPathExists = "/etc/mu300/wifi-client.conf";
          after = [
            "mu300-wifi.service"
            "systemd-networkd.service"
          ];
          wants = [ "mu300-wifi.service" ];
          before = [ "mu300-hotspot.service" ];
          wantedBy = [ "multi-user.target" ];
          path = tools;
          serviceConfig = {
            Type = "oneshot";
            RemainAfterExit = true;
            ExecStart = "/opt/mu300/bin/wifi-client up";
            ExecStop = "/opt/mu300/bin/wifi-client release";
          };
        };

        mu300-wifi-scan-mode = lib.mkIf cfg.wifi {
          description = "MU300 Wi-Fi scan mode for this boot (hotspot off for 10 minutes at most)";
          unitConfig.ConditionPathExists = "/etc/mu300/wifi-scan-mode";
          after = [ "mu300-wifi.service" ];
          wants = [ "mu300-wifi.service" ];
          before = [ "mu300-hotspot.service" ];
          wantedBy = [ "multi-user.target" ];
          path = tools;
          serviceConfig = {
            Type = "oneshot";
            ExecStart = "/opt/mu300/bin/wifi-client scan-mode boot";
          };
        };

        mu300-power = {
          description = "MU300 power profiles: idle radios when nobody is connected, charging boot";
          after = [
            "mu300-hotspot.service"
            "mu300-mobile-data.service"
            "mu300-buttons.service"
          ];
          wantedBy = [ "multi-user.target" ];
          path = tools;
          serviceConfig = {
            Type = "simple";
            ExecStart = "/opt/mu300/bin/mu300-power daemon";
            Restart = "always";
            RestartSec = 10;
            TimeoutStopSec = 150;
          };
        };

        mu300-thermal-guard = {
          description = "MU300 thermal guard (cpufreq capping on kernels without SoC trip points)";
          wantedBy = [ "multi-user.target" ];
          path = tools;
          serviceConfig = {
            ExecStart = "/opt/mu300/bin/thermal-guard";
            Restart = "on-failure";
            RestartSec = 5;
          };
        };
      }
      # cockpit-ws only serves /cockpit/<name>/ from $datadir/cockpit; the page
      # is a cockpit plugin linked into /etc/cockpit/share, so point the
      # instances at it. Only when the panel is on: the services are defined by
      # the cockpit module, and defining settings for a unit that does not exist
      # would create an empty one.
      (lib.mkIf config.lantian.mu300.panel {
        "cockpit-wsinstance-https@".environment.XDG_DATA_DIRS = "/etc/cockpit/share";
        "cockpit-wsinstance-http".environment.XDG_DATA_DIRS = "/etc/cockpit/share";
      })
    ];

    systemd.timers.mu300-cpu-voltage-good = {
      description = "MU300 CPU voltage offset (EXPERIMENTAL): mark the offset of this boot good after 10 minutes";
      wantedBy = [ "timers.target" ];
      timerConfig = {
        Unit = "mu300-cpu-voltage-good.service";
        OnBootSec = "10min";
        AccuracySec = "10s";
      };
    };
  };
}
