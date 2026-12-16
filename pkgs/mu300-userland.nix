# The project's userland: /opt/mu300 (shell) and /usr/libexec/unisoc-modem
# (modem helpers). Shared by the rootfs image and the fleet activation, so both
# layouts install the same tree.
{ pkgs, mu300-linux }:
pkgs.runCommand "mu300-userland" {
  nativeBuildInputs = with pkgs.buildPackages; [
    bash
    coreutils
    findutils
  ];
  meta.platforms = pkgs.lib.platforms.linux;
  meta.description = "MU300 project userland (/opt/mu300, /usr/libexec/unisoc-modem)";
} ''
  mkdir -p $out
  cp -a ${mu300-linux}/rootfs/overlay/opt $out/opt
  cp -a ${mu300-linux}/rootfs/overlay/usr $out/usr
  chmod -R u+w $out
  # The scripts are #!/bin/sh and #!/bin/bash, and neither exists in the closure
  # (the rootfs activation links /bin/sh, the fleet activation has no /bin at
  # all): point every script at this system's bash. Written by hand instead of
  # patchShebangs, which picks the build platform's bash when cross-building.
  find $out -type f -print0 | while IFS= read -r -d "" f; do
    IFS= read -r first < "$f" || continue
    case "$first" in
      '#!/bin/sh'|'#!/bin/bash'|'#!/usr/bin/sh'|'#!/usr/bin/bash')
        { printf '#!%s/bin/bash\n' "${pkgs.bash}"; tail -n +2 "$f"; } > "$f.tmp"
        cat "$f.tmp" > "$f"
        rm -f "$f.tmp" ;;
    esac
  done
''
