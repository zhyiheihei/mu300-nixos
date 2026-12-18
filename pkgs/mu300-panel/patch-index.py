#!/usr/bin/env python3
"""Add the localised boot catalog and studio script, and version every local
asset URL so a cached stylesheet or script cannot outlive a deployment."""
import hashlib
import io
import os
import re
import sys

page = sys.argv[1]
html = io.open(page, encoding="utf-8").read()
script = '<script src="mu300.js"></script>'
if script not in html:
    sys.exit("index.html: mu300.js script tag not found")
html = html.replace(script, '<script src="i18n-boot.js"></script>\n    ' + script, 1)
studio = '<script src="studio.js"></script>'
if studio not in html:
    html = html.replace(script, script + '\n    ' + studio, 1)

folder = os.path.dirname(os.path.abspath(page))


def bust(name):
    global html
    path = os.path.join(folder, name)
    if not os.path.exists(path):
        return
    with open(path, "rb") as fh:
        version = hashlib.sha256(fh.read()).hexdigest()[:12]
    pattern = re.compile(r'(["\'])' + re.escape(name) + r'(?:\?[^"\']*)?\1')
    html = pattern.sub(lambda m: m.group(1) + name + "?v=" + version + m.group(1), html)


for asset in ("mu300.css", "po.js", "po.zh_CN.js", "i18n-boot.js", "mu300.js", "studio.js"):
    bust(asset)

io.open(page, "w", encoding="utf-8").write(html)
