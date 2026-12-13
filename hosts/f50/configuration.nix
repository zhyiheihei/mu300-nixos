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
    systemName = "nixos";
    authorizedKeys = [ (builtins.readFile ./authorized_keys) ];
  };

  networking.hostName = "f50";
  time.timeZone = "Asia/Shanghai";
  system.stateVersion = "25.11";

  # The gadget functions the initramfs binds: ECM (Linux/macOS) and RNDIS
  # (Windows), plus a second RNDIS function in "multi" mode. One bridge, one
  # dnsmasq, the LAN the project's lan-start builds - 192.168.77.1/24 on an F50.
  systemd.network = {
    netdevs."10-br-lan".netdevConfig = {
      Kind = "bridge";
      Name = "br-lan";
    };
    networks."20-br-lan" = {
      matchConfig.Name = "br-lan";
      addresses = [ { Address = "192.168.77.1/24"; } ];
      networkConfig = {
        ConfigureWithoutCarrier = true;
        IPv6SendRA = true;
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
      dhcp-range = "192.168.77.2,192.168.77.200,255.255.255.0,12h";
      # the uplink's resolver is written by the project's mobile-data script
      resolv-file = "/run/mu300/resolv.conf";
      no-resolv = false;
    };
  };

  # SSH is the only way in: the USB gadget carries it, and later the mesh.
  services.openssh.ports = [ 2222 ];

  # A server in this fleet is deployed to over SSH; colmena needs the key to
  # land in /root.
  services.openssh.settings.PasswordAuthentication = false;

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
