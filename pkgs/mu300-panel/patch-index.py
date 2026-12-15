#!/usr/bin/env python3
"""Load the catalog before mu300.js so its `_` already knows the language."""
import io
import sys

page = sys.argv[1]
html = io.open(page, encoding="utf-8").read()
script = '<script src="mu300.js"></script>'
if script not in html:
    sys.exit("index.html: mu300.js script tag not found")
html = html.replace(script, '<script src="i18n-boot.js"></script>\n    ' + script, 1)
io.open(page, "w", encoding="utf-8").write(html)
