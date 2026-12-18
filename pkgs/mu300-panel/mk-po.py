#!/usr/bin/env python3
"""Generate the page's translation files from i18n/<lang>.json.

Two consumers:
  po.<lang>.js  - cockpit-ws answers /cockpit/<page>/po.js from it, choosing the
                  language by the CockpitLang cookie or Accept-Language.
  i18n-boot.js  - the same catalog, embedded so the page follows the browser
                  even when it is served without cockpit-ws. Loaded before
                  mu300.js, it calls cockpit.locale().

usage: mk-po.py I18N_DIR LANG PAGE_DIR
"""
import json
import os
import sys

BOOT_JS = """(function () {
    var wanted = (navigator.languages && navigator.languages.length)
        ? navigator.languages : [navigator.language || "en"];
    var have = Object.keys(window.mu300_catalogs);
    var index = {};
    for (var i = 0; i < have.length; i++) index[String(have[i]).toLowerCase()] = have[i];
    // Chinese is sent as zh-CN, zh-Hans-CN, zh-TW, cmn-Hans-CN or yue-HK
    // depending on the browser; one catalog serves all of them.
    var chinese = { zh: 1, cmn: 1, yue: 1 };
    // Walk a tag down to its base (zh_Hans_CN -> zh_Hans -> zh) and accept a
    // catalog of the same base language, so a Chinese browser gets the Chinese
    // page even when the region does not match the catalog shipped here.
    function match(tag) {
        var parts = String(tag || "").toLowerCase().split(/[-_]/);
        while (parts.length) {
            var cand = index[parts.join("_")];
            if (cand) return cand;
            parts.pop();
        }
        var base = String(tag || "").toLowerCase().split(/[-_]/)[0];
        for (var i = 0; i < have.length; i++) {
            var other = String(have[i]).toLowerCase().split("_")[0];
            if (other === base || (chinese[base] && chinese[other])) return have[i];
        }
        return "";
    }
    var pick = "";
    for (var i = 0; i < wanted.length; i++) {
        var tag = String(wanted[i] || "").toLowerCase().split(/[-_]/)[0];
        if (tag === "en") { pick = "en"; break; }
        var hit = match(wanted[i]);
        if (hit) { pick = hit; break; }
    }
    if (!pick || pick === "en") return;
    var cat = window.mu300_catalogs[pick];
    document.documentElement.lang = pick.replace(/_/g, "-");
    if (window.cockpit && window.cockpit.locale) window.cockpit.locale(cat);
    else window.cockpit_po = cat;
})();
"""


def js(obj):
    return json.dumps(obj, ensure_ascii=False, indent=1, sort_keys=True)


def catalog_for(table, lang):
    catalog = {"": {"language": lang, "plural-forms": None,
                    "language-direction": "ltr"}}
    for english, translated in table.items():
        if not translated or translated == english:
            continue
        catalog[english] = [None, translated]
    return catalog


def main():
    i18n_dir, lang, page_dir = sys.argv[1:4]
    with open(os.path.join(i18n_dir, lang + ".json"), encoding="utf-8") as f:
        table = json.load(f)
    catalog = catalog_for(table, lang)
    # ((n) => 0) like cockpit's own catalogs: one plural form per language
    body = js(catalog).replace('"plural-forms": null,',
                               '"plural-forms": ((n) => 0),')
    count = len(catalog) - 1

    boot = os.path.join(page_dir, "i18n-boot.js")
    with open(boot, "w", encoding="utf-8") as f:
        f.write("/* generated from i18n/%s.json: pick the catalog by the "
                "visitor's language */\n" % lang)
        f.write("window.mu300_catalogs = window.mu300_catalogs || {};\n")
        f.write("window.mu300_catalogs[%s] = %s;\n" % (js(lang), body))
        f.write(BOOT_JS)

    po = os.path.join(page_dir, "po.%s.js" % lang)
    with open(po, "w", encoding="utf-8") as f:
        f.write("/* %s: generated from i18n/%s.json, %d strings */\n"
                % (os.path.basename(po), lang, count))
        f.write("(function () { var catalog = %s;\n" % body)
        f.write("if (window.cockpit && window.cockpit.locale) window.cockpit.locale(catalog);\n")
        f.write("else window.cockpit_po = catalog; })();\n")
    print("%s: %d translated strings" % (po, count))


if __name__ == "__main__":
    main()
