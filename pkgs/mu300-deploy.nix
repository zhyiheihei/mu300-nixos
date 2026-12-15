{ pkgs, ... }:
pkgs.writeShellApplication {
  name = "mu300-deploy";
  runtimeInputs = with pkgs; [
    coreutils
    findutils
    gnutar
    gzip
    util-linux
  ];
  text = builtins.readFile ./mu300-deploy.sh;
}
