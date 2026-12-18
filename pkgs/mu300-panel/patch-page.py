#!/usr/bin/env python3
"""NixOS page fixes applied to the upstream mu300.js at build time.

Mobile data and APN saves take a while to come back (about half a minute for
an APN change); the upstream page only refreshes once after 3 seconds, so the
card kept showing the old state. Poll for a while after those actions.
"""
import pathlib
import sys

path = pathlib.Path(sys.argv[1])
text = path.read_text()

replacements = [
    (
        "act(b, 'data.power', { state: up ? 'off' : 'on' }, { done: function () { setTimeout(refresh, 3000); },",
        "act(b, 'data.power', { state: up ? 'off' : 'on' }, { done: function () { [1500, 5000, 10000, 16000, 24000, 34000].forEach(function (ms) { setTimeout(refresh, ms); }); },",
    ),
    (
        "done: function () { pw.value = ''; setTimeout(refresh, 3000); }",
        "done: function () { pw.value = ''; [3000, 10000, 20000, 30000, 45000].forEach(function (ms) { setTimeout(refresh, ms); }); }",
    ),
    (
        "act(p, 'wifi.power', { state: o.enabled ? 'off' : 'on' }, { done: function () { setTimeout(refresh, 4000); },",
        "act(p, 'wifi.power', { state: o.enabled ? 'off' : 'on' }, { done: function () { [2000, 5000, 10000, 18000].forEach(function (ms) { setTimeout(refresh, ms); }); },",
    ),
    (
        "done: function () { psk.value = ''; setTimeout(refresh, 5000); }",
        "done: function () { psk.value = ''; [3000, 8000, 15000, 25000].forEach(function (ms) { setTimeout(refresh, ms); }); }",
    ),
    (
        "api('ussd.send', { code: c }).then(function (r) { busy(us, false); out.textContent = r.text || ''; },",
        "api('ussd.send', { code: c }).then(function (r) { busy(us, false); out.textContent = r.text || _('The network ended the USSD session without text.'); },",
    ),
    (
        "        body.appendChild(row(_('RSRP'), s.rsrp === null || s.rsrp === undefined ? null : s.rsrp + ' dBm'));\n"
        "        body.appendChild(row(_('RSRQ'), s.rsrq === null || s.rsrq === undefined ? null : s.rsrq + ' dB'));",
        "        body.appendChild(row(_('RSRP'), s.rsrp === null || s.rsrp === undefined ? _('Not reported') : s.rsrp + ' dBm'));\n"
        "        body.appendChild(row(_('RSRQ'), s.rsrq === null || s.rsrq === undefined ? _('Not reported') : s.rsrq + ' dB'));",
    ),
    (
        "if (!mail) fb.appendChild(note(_('E-mail needs msmtp, which this system does not have (sudo apt install msmtp).')));",
        "if (!mail) fb.appendChild(note(_('E-mail needs msmtp, which this system does not have (install it in the NixOS configuration).')));",
    ),
]
for old, new in replacements:
    if text.count(old) != 1:
        sys.exit(f"expected one match for {old!r}, got {text.count(old)}")
    text = text.replace(old, new, 1)
path.write_text(text)
