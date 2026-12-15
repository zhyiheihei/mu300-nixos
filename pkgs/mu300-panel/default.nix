{ pkgs, mu300-linux, lib ? pkgs.lib }:
# The project's Cockpit page with the pieces the Ubuntu image leaves to its
# packaging: translations and a phone-width stylesheet.
#
# Translations reach the page two ways. cockpit-ws answers /cockpit/<page>/po.js
# from the po.<lang>.js next to it, choosing the language by the CockpitLang
# cookie or the visitor's Accept-Language; and i18n-boot.js carries the same
# catalog so the page follows the browser even when it is opened directly. Both
# come from i18n/<lang>.json.
pkgs.runCommand "mu300-cockpit-page" {
  nativeBuildInputs = [ pkgs.python3 ];
} ''
  mkdir -p $out/share/cockpit/mu300
  cp -a ${mu300-linux}/rootfs/panel/cockpit/mu300/. $out/share/cockpit/mu300/
  chmod -R u+w $out/share/cockpit/mu300

  # the phone layout is an addition to the page's own stylesheet: it only
  # applies below 700px, so the desktop rendering is untouched
  cat ${./mobile.css} >> $out/share/cockpit/mu300/mu300.css

  ${pkgs.python3}/bin/python3 ${./mk-po.py} ${./i18n} zh_CN $out/share/cockpit/mu300
  ${pkgs.python3}/bin/python3 ${./patch-index.py} $out/share/cockpit/mu300/index.html
''
