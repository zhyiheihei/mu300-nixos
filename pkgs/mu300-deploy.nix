{ pkgs, ... }:
pkgs.writeShellApplication {
  name = "mu300-deploy";
  runtimeInputs = with pkgs; [
    coreutils
    gnutar
    gzip
  ];
  text = builtins.readFile ./mu300-deploy.sh;
}
