# ZTE F50 / MU300: a 5G pocket router that joins the fleet as a server.
#
# Phase 1 of the port: boot to a systemd system, reachable over the USB
# gadget, with mobile data and the LAN coming from the project's own scripts.
{
  config,
  lib,
  pkgs,
  ...
}:

{
  lantian.mu300 = {
    enable = true;
    modem.enable = true;
    router.enable = true;
    systemName = "nixos";
    # the project's Cockpit page on the LAN, the same one the Ubuntu image has
    panel = true;
    lockSlot = true;
    authorizedKeys = [ (builtins.readFile ./authorized_keys) ];
  };

  networking.hostName = "f50";
  time.timeZone = "Asia/Shanghai";

  # The gadget functions the initramfs binds: ECM (Linux/macOS) and RNDIS
  # (Windows), plus a second RNDIS function in "multi" mode. One bridge, one
  # dnsmasq, the LAN the project's lan-start builds - 192.168.77.1/24 on an F50.
  networking.useDHCP = false;
  services.resolved.enable = true;
  environment.etc."mu300/hotspot.conf" = {
    mode = "0600";
    text = ''
      SSID=moli-pocket-wifi
      PSK=88888888
      BAND=5
      CHANNEL=auto
      COUNTRY=CN
    '';
  };
  # The project's own scripts bring the network up (mobile data, br-lan) and
  # the mobile interface is not ready within any short wait-online timeout, so
  # the unit only failed and left the boot degraded. Cockpit's socket does not
  # need it.
  systemd.network.wait-online.enable = false;

  systemd.network = {
    enable = true;
    netdevs."10-br-lan".netdevConfig = {
      Kind = "bridge";
      Name = "br-lan";
    };
    networks."20-br-lan" = {
      matchConfig.Name = "br-lan";
      addresses = [ { Address = "192.168.77.1/24"; } ];
      networkConfig = {
        ConfigureWithoutCarrier = true;
        # mobile-data moves the carrier's /64 onto br-lan; dnsmasq advertises
        # it (enable-ra below). Keep networkd from also sending RAs or taking
        # addresses from them: its own RAs would fight dnsmasq's, and RAs heard
        # on br-lan must not give the router client addresses.
        IPv6SendRA = false;
        IPv6AcceptRA = false;
      };
      linkConfig.RequiredForOnline = "no";
    };
    networks."21-usb-lan" = {
      matchConfig.Name = "usb0 rndis0";
      networkConfig.Bridge = "br-lan";
      linkConfig.RequiredForOnline = "no";
    };
  };

  boot.kernel.sysctl = {
    "net.ipv4.ip_forward" = 1;
    "net.ipv6.conf.all.forwarding" = 1;
  };

  services.dnsmasq = {
    enable = true;
    settings = {
      interface = "br-lan";
      bind-dynamic = true;
      # The 5G bearer delegates a /64, which mobile-data puts on br-lan. Advertise
      # it with SLAAC and answer stateless DHCPv6 for DNS; the prefix is taken
      # from br-lan's current global address (constructor:) and changes on redial.
      enable-ra = true;
      dhcp-range = [
        "192.168.77.2,192.168.77.200,255.255.255.0,12h"
        "::,constructor:br-lan,ra-stateless"
      ];
      # mobile-data configures systemd-resolved via resolvectl.
      resolv-file = "/run/systemd/resolve/resolv.conf";
      no-resolv = false;
    };
  };

  # The web panel (Cockpit) authenticates against PAM, so it needs a real
  # account; root's password is locked and stays that way. The default
  # password is the one the user asked for and is in the store: change it with
  # `passwd admin` once the device is yours alone. wheel is what lets Cockpit's
  # "become administrator" run mu300-api as root.
  users.users.admin = lib.mkIf config.lantian.mu300.defaultAdmin {
    isNormalUser = true;
    description = "MU300 administrator";
    # a default password, applied only while the account has none
    initialPassword = "admin";
    extraGroups = [ "wheel" ];
    openssh.authorizedKeys.keys = config.lantian.mu300.authorizedKeys;
  };

  # SSH is the only way in: the USB gadget carries it, and later the mesh.
  services.openssh.ports = [ 2222 ];

  # A server in this fleet is deployed to over SSH; colmena needs the key to
  # land in /root. Keyboard-interactive goes through PAM, which would still
  # accept the admin password.
  services.openssh.settings = {
    PasswordAuthentication = false;
    KbdInteractiveAuthentication = false;
  };

  nix.settings = {
    experimental-features = [
      "nix-command"
      "flakes"
    ];
    trusted-users = [
      "root"
      "@wheel"
    ];
  };

  # Nothing graphical ever runs here; fontconfig only adds generated files to
  # the store.
  fonts.fontconfig.enable = false;

  # No daemon: the device never builds, and the daemon drags the NS wrapper
  # (a local-only build) into the closure.
  systemd.services.nix-daemon.enable = false;
  systemd.sockets.nix-daemon.enable = false;

  # Nix on 2 GiB: no local builds, ever.
  nix.settings.max-jobs = 0;
  nix.settings.cores = 0;

  swapDevices = [ ];
}
