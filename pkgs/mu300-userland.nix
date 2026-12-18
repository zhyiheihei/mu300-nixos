# The project's userland: /opt/mu300 (shell) and /usr/libexec/unisoc-modem
# (modem helpers). Shared by the rootfs image and the fleet activation, so both
# layouts install the same tree.
{ pkgs, mu300-linux }:
pkgs.runCommand "mu300-userland" {
  nativeBuildInputs = [
    # The project ships these as prebuilt static arm64 binaries; build the
    # same three from source with the cross static toolchain.
    pkgs.pkgsStatic.stdenv.cc
  ] ++ (with pkgs.buildPackages; [
    bash
    coreutils
    findutils
    python3
  ]);
  meta.platforms = pkgs.lib.platforms.linux;
  meta.description = "MU300 project userland (/opt/mu300, /usr/libexec/unisoc-modem)";
} ''
  mkdir -p $out
  cp -a ${mu300-linux}/rootfs/overlay/opt $out/opt
  cp -a ${mu300-linux}/rootfs/overlay/usr $out/usr
  chmod -R u+w $out
  mkdir -p $out/opt/mu300/bin
  $CC -O2 -static -o $out/opt/mu300/bin/mu300-keys ${mu300-linux}/tools/keys/mu300-keys.c
  $CC -O2 -static -o $out/opt/mu300/bin/mu300-bt-init ${mu300-linux}/tools/bt-init/mu300-bt-init.c
  $CC -O2 -static -o $out/opt/mu300/bin/logdw ${mu300-linux}/tools/logdw/logdw.c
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
  # NixOS has no image-version file and reaches podman's docker socket instead
  # of docker.service; the boot log also has no Ubuntu/OpenWrt system directory
  # for mu300-update to report on.
  ${pkgs.buildPackages.python3}/bin/python3 - "$out" "${pkgs.coreutils}/bin" "${pkgs.gawk}/bin" "${pkgs.gnused}/bin" "${pkgs.gnugrep}/bin" "${pkgs.findutils}/bin" "${pkgs.kmod}/bin" "${pkgs.busybox}/bin" <<'PYPATCH'
import pathlib, sys
root = pathlib.Path(sys.argv[1])
api = root / "opt/mu300/bin/mu300-api"
text = api.read_text()

def replace(old, new):
    global text
    if text.count(old) != 1:
        sys.exit(f"expected one match for {old!r}, got {text.count(old)}")
    text = text.replace(old, new, 1)

replace(
    'release() { first "$R/etc/mu300/image-version"; }',
    "release() { _r=$(first \"$R/etc/mu300/image-version\"); [ -n \"$_r\" ] || _r=$(os_name); printf '%s\\n' \"$_r\"; }",
)
replace(
    '    _act=$(systemctl is-active docker 2>/dev/null) || true\n',
    """    _act=$(systemctl is-active docker 2>/dev/null) || true
    # NixOS' podman has no docker.service: docker reaches the podman socket
    if [ "$_act" != active ] && { systemctl is-active --quiet podman.socket 2>/dev/null || [ -S /run/docker.sock ]; }; then
        _act=active
    fi
""",
)
replace(
    """        echo '--- mu300-update version'; timed 20 "$BIN/mu300-update" version 2>&1
""",
    """        if [ -d "$DISK/ubuntu" ] || [ -d "$DISK/openwrt" ] || [ -d "$DISK/openwrt-luci" ]; then
            echo '--- mu300-update version'; timed 20 "$BIN/mu300-update" version 2>&1
        else
            echo '--- system'; uname -a; sed -n 's/^PRETTY_NAME=//p' "$R/etc/os-release" 2>/dev/null | head -n 1
        fi
""",
)
replace(
    "# the radio readings, cached for 15 s: the AT channel is the modem's, the dial's watchdog uses it too\nsignal_json() {",
    r"""serving_signal() {
    [ -n "$1" ] || return 0
    printf '%s\n' "$1" | awk -v line="$1" '
        function norm(l, arr,   s, raw, n, i) {
            s = l; gsub(/\r/, "", s); gsub(/,-/, ",+", s); gsub(/--/, "-+", s); sub(/^-/, "+", s)
            n = split(s, raw, "-")
            for (i = 1; i <= n; i++) { arr[i-1] = raw[i]; gsub(/ /, "", arr[i-1]) }
            return n
        }
        function f(x,   v) { v = x; sub(/,.*/, "", v); gsub(/\+/, "-", v); return (v == "" || v == "NA" || v == "N/A") ? "" : v + 0 }
        BEGIN {
            n = norm(line, t)
            if (n < 5) exit
            band = f(t[0]); a = f(t[1]); p = f(t[2])
            if ((band == 0 || band == "") && a == 0 && p == 0) exit
            r = f(t[3]); q = f(t[4])
            if (r == "" || q == "") exit
            printf "%.1f %.1f", r/100, q/100
        }
    '
}
# the radio readings, cached for 15 s: the AT channel is the modem's, the dial's watchdog uses it too
signal_json() {""",
)
_q = chr(39) * 2
replace(
    "    _rsrp_dbm=null; _rsrq_db=null\n"
    "    case $_rsrp in " + _q + "|255|*[!0-9]*) ;; *) _rsrp_dbm=$((_rsrp - 140)) ;; esac\n"
    "    case $_rsrq in " + _q + "|255|*[!0-9]*) ;; *) _rsrq_db=$(awk -v i=\"$_rsrq\" 'BEGIN { printf \"%.1f\", -19.5 + i * 0.5 }') ;; esac\n",
    """    _rsrp_dbm=null; _rsrq_db=null
    # AT+CESQ leaves RSRP/RSRQ at 255 here (as AT+CSQ does at 99); Unisoc's
    # engineering mode has the serving cell readings the stock firmware shows.
    _eng=$(serving_signal "$(mu300_at 'AT+SPENGMD=0,14,1' | grep -v '^AT' | grep -- '-' | head -n1)")
    [ -n "$_eng" ] || _eng=$(serving_signal "$(mu300_at 'AT+SPENGMD=0,6,0' | grep -v '^AT' | grep -- '-' | head -n1)")
    case $_eng in *' '*) set -- $_eng; _rsrp_dbm=$1; _rsrq_db=$2 ;; esac
    if [ "$_rsrp_dbm" = null ]; then
        case $_rsrp in ""|255|*[!0-9]*) ;; *) _rsrp_dbm=$((_rsrp - 140)) ;; esac
        case $_rsrq in ""|255|*[!0-9]*) ;; *) _rsrq_db=$(awk -v i="$_rsrq" 'BEGIN { printf "%.1f", -19.5 + i * 0.5 }') ;; esac
    fi
""",
)
api.write_text(text)

replace(
    "\n# the radio readings, cached for 15 s: the AT channel is the modem's, the dial's watchdog uses it too\nsignal_json() {",
    r"""
# serving_cell_parts LINE: band ARFCN/EARFCN PCI from a SPENGMD serving line, empty when all zero
serving_cell_parts() {
    [ -n "$1" ] || return 0
    printf '%s\n' "$1" | awk -v line="$1" '
        function norm(l, arr,   s, raw, n, i) {
            s = l; gsub(/\r/, "", s); gsub(/,-/, ",+", s); gsub(/--/, "-+", s); sub(/^-/, "+", s)
            n = split(s, raw, "-")
            for (i = 1; i <= n; i++) { arr[i-1] = raw[i]; gsub(/ /, "", arr[i-1]) }
            return n
        }
        function f(x,   v) { v = x; sub(/,.*/, "", v); gsub(/\+/, "-", v); return (v == "" || v == "NA" || v == "N/A") ? "" : v + 0 }
        BEGIN {
            n = norm(line, t)
            if (n < 3) exit
            b = f(t[0]); a = f(t[1]); p = f(t[2])
            if ((b == "" || b == 0) && (a == "" || a == 0) && (p == "" || p == 0)) exit
            printf "%s %s %s\n", (b == "" ? 0 : b), (a == "" ? 0 : a), (p == "" ? 0 : p)
        }
    '
}
# serving_cell_cache: write /run/unisoc-modem/cell.json (the lock program's serving
# cell cache) from the engineering-mode serving-cell lines, for "Lock the serving cell"
serving_cell_cache() {
    _d=''${MU300_LOCK_RUN:-/var/run/unisoc-modem}
    mkdir -p "$_d" 2>/dev/null || return 0
    _nr=$(serving_cell_parts "$(mu300_at 'AT+SPENGMD=0,14,1' 2>/dev/null | grep -v '^AT' | grep -- '-' | head -n1)")
    _lte=$(serving_cell_parts "$(mu300_at 'AT+SPENGMD=0,6,0' 2>/dev/null | grep -v '^AT' | grep -- '-' | head -n1)")
    _o=
    set -- $_nr
    [ "$#" -eq 3 ] && _o="\"nr\":{\"band\":$(jn "$1"),\"arfcn\":$(jn "$2"),\"pci\":$(jn "$3")}"
    set -- $_lte
    [ "$#" -eq 3 ] && _o="''${_o:+$_o,}\"lte\":{\"band\":$(jn "$1"),\"earfcn\":$(jn "$2"),\"pci\":$(jn "$3")}"
    [ -n "$_o" ] || return 0
    printf '{%s}\n' "$_o" > "$_d/cell.json.tmp.$$" && chmod 600 "$_d/cell.json.tmp.$$" && mv "$_d/cell.json.tmp.$$" "$_d/cell.json"
}
# the radio readings, cached for 15 s: the AT channel is the modem's, the dial's watchdog uses it too
signal_json() {""",
)
replace(
    '    [ -x "$LOCKBIN" ] || refuse unsupported locks\n    _q=0; lock_busy && _q=1\n',
    '    [ -x "$LOCKBIN" ] || refuse unsupported locks\n    [ "$_k" != cell ] || [ "$V" != auto ] || serving_cell_cache\n    _q=0; lock_busy && _q=1\n',
)
api.write_text(text)

# NixOS on the fleet hosts keeps time with ntpd-rs, which does not create
# systemd-timesyncd's /run/systemd/timesync/synchronized marker; mu300-traffic
# otherwise waits six hours of uptime before counting. Ask systemd whether the
# clock is synchronised as one more way to know the time is right.
traffic = root / "opt/mu300/bin/mu300-traffic"
t = traffic.read_text()
old = "[ -e \"$R/run/systemd/timesync/synchronized\" ] ||"
new = (old + " [ \"$(timedatectl show -p NTPSynchronized --value 2>/dev/null)\" = yes ] ||\n"
       "        { [ -e \"$R/dev/rtc0\" ] && [ \"$(date +%Y 2>/dev/null || echo 0)\" -ge 2024 ]; } ||")
if t.count(old) != 1:
    sys.exit(f"expected one traffic clock check, got {t.count(old)}")
traffic.write_text(t.replace(old, new, 1))

# The status output hardcoded "reboot_required" even when active and the saved
# default are the same slot; report ready unless a reboot would switch slots.
sim = root / "opt/mu300/bin/mu300-sim"
stxt = sim.read_text()
old = '"result":"reboot_required"'
new = '"result":"%s"'
if stxt.count(old) != 1:
    sys.exit(f"expected one sim result field, got {stxt.count(old)}")
stxt = stxt.replace(old, new, 1)
old = '"$supported" "$([ "$supported" = 1 ]'
new = '"$supported" "$( [ "$old" = "$next" ] && echo ready || echo reboot_required )" "$([ "$supported" = 1 ]'
if stxt.count(old) != 1:
    sys.exit(f"expected one sim status printf args, got {stxt.count(old)}")
sim.write_text(stxt.replace(old, new, 1))

# NixOS has no /sbin/modprobe and the kernel calls the guard with an empty
# PATH: bake the store paths into the helper it executes.
coreutils, gawk, gnused, gnugrep, findutils, kmod, busybox = sys.argv[2:9]
guard = root / "opt/mu300/bin/mu300-modprobe-guard"
g = guard.read_text()
repls = [
    ('MODPROBE=''${MU300_MODPROBE:-/sbin/modprobe}', 'MODPROBE=''${MU300_MODPROBE:-' + kmod + '/modprobe}'),
    ('MODINFO=''${MU300_MODINFO:-modinfo}', 'MODINFO=''${MU300_MODINFO:-' + kmod + '/modinfo}'),
    ("PATH=/usr/sbin:/usr/bin:/sbin:/bin:$PATH",
     "PATH=" + ":".join([coreutils, gawk, gnused, gnugrep, findutils, kmod, busybox]) + ":/opt/mu300/bin:$PATH"),
]
for a, b in repls:
    if g.count(a) != 1:
        sys.exit(f"expected one match for {a!r}, got {g.count(a)}")
    g = g.replace(a, b, 1)
guard.write_text(g)

# The hotspot config may start as a store symlink: replace it atomically with
# a 0600 regular file instead of writing through the link.
for name in ("mu300-wifi-band", "mu300-wifi-country"):
    f = root / "opt/mu300/bin" / name
    t = f.read_text()
    old = """        for k in BAND CHANNEL; do grep -q "^$k=" "$CONF" || echo "$k=" >> "$CONF"; done
        new=$(sed -e "s/^BAND=.*/BAND=$1/" -e 's/^CHANNEL=.*/CHANNEL=auto/' "$CONF") && printf '%s\\n' "$new" > "$CONF"
""" if name == "mu300-wifi-band" else """        for k in COUNTRY BAND CHANNEL; do grep -q "^$k=" "$CONF" || echo "$k=" >> "$CONF"; done
        new=$(sed -e "s/^COUNTRY=.*/COUNTRY=$1/" -e "s/^BAND=.*/BAND=$b/" -e 's/^CHANNEL=.*/CHANNEL=auto/' "$CONF") &&
            printf '%s\\n' "$new" > "$CONF"
"""
    if t.count(old) != 1:
        sys.exit(f"expected one hotspot write block in {name}, got {t.count(old)}")
    if name == "mu300-wifi-band":
        new = """        new=$(sed -e "s/^BAND=.*/BAND=$1/" -e 's/^CHANNEL=.*/CHANNEL=auto/' "$CONF")
        for k in BAND CHANNEL; do printf '%s\\n' "$new" | grep -q "^$k=" || new="$new
$k="; done
        tmp=''${CONF}.new.$$
        (umask 077; printf '%s\\n' "$new" > "$tmp") && mv -f "$tmp" "$CONF" || exit 1
"""
    else:
        new = """        new=$(sed -e "s/^COUNTRY=.*/COUNTRY=$1/" -e "s/^BAND=.*/BAND=$b/" -e 's/^CHANNEL=.*/CHANNEL=auto/' "$CONF")
        for k in COUNTRY BAND CHANNEL; do printf '%s\\n' "$new" | grep -q "^$k=" || new="$new
$k="; done
        tmp=''${CONF}.new.$$
        (umask 077; printf '%s\\n' "$new" > "$tmp") && mv -f "$tmp" "$CONF" || exit 1
"""
    f.write_text(t.replace(old, new, 1))
PYPATCH
''
