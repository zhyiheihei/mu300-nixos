{ pkgs, mu300-linux, lib ? pkgs.lib }:
# The project's Cockpit page with the pieces the Ubuntu image leaves to its
# packaging: translations and this repository's dashboard theme stylesheet.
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

  # Replace the upstream plain stylesheet with the themed one. The page's DOM
  # classes stay untouched, so the panel's logic and i18n tests do not depend on
  # which stylesheet is installed.
  cp ${./theme.css} $out/share/cockpit/mu300/mu300.css
  cat ${./studio.css} >> $out/share/cockpit/mu300/mu300.css
  cat ${./paper.css} >> $out/share/cockpit/mu300/mu300.css
  cp ${./paper-doodles.svg} $out/share/cockpit/mu300/paper-doodles.svg
  cp ${./studio.js} $out/share/cockpit/mu300/studio.js

  ${pkgs.python3}/bin/python3 ${./mk-po.py} ${./i18n} zh_CN $out/share/cockpit/mu300
  ${pkgs.python3}/bin/python3 ${./patch-page.py} $out/share/cockpit/mu300/mu300.js
  ${pkgs.python3}/bin/python3 ${./patch-index.py} $out/share/cockpit/mu300/index.html
''
