{
  pkgs,
  mu300-linux,
}:
# The panel shows Chinese to a browser whose preferred language is Chinese. Two
# things make that true: po.zh_CN.js next to the page (cockpit-ws answers
# po.js from it) and i18n-boot.js, which picks the catalog itself from
# navigator.languages. The picking is the part that breaks silently - a tag
# like zh-Hans-CN or cmn-Hans-CN has to land on zh_CN too - so it is exercised
# here against the file the image actually ships.
let
  page = import ../pkgs/mu300-panel { inherit pkgs mu300-linux; };
  # the catalog as the source of truth: mk-po.py drops the entries whose
  # translation is the string itself (APN, CPU, SIM …), and those are translated
  catalog = pkgs.writeText "zh_CN.json" (builtins.readFile ../pkgs/mu300-panel/i18n/zh_CN.json);
  # every string the page passes to _() has to be in the catalog, or a Chinese
  # browser reads a half-English page
  coverage = pkgs.writeText "panel-coverage.py" ''
    import json, re, sys
    page, catalog = sys.argv[1], sys.argv[2]
    src = open(page + "/mu300.js", encoding="utf-8").read()
    src += open(page + "/studio.js", encoding="utf-8").read()
    calls = re.findall(r'_\s*\(\s*"((?:[^"\\]|\\.){1,400}?)"\s*\)', src)
    calls += re.findall(r"_\s*\(\s*'((?:[^'\\]|\\.){1,400}?)'\s*\)", src)
    strings = {s.replace("\\'", "'").replace('\\"', '"') for s in calls}
    table = json.load(open(catalog, encoding="utf-8"))
    missing = sorted(s for s in strings if s not in table)
    print("%d strings, %d catalog entries" % (len(strings), len(table)))
    for s in missing[:20]:
        print("untranslated: " + repr(s))
    sys.exit(1 if missing else 0)
  '';
  picker = pkgs.writeText "panel-language-test.js" ''
    const fs = require("fs");
    const vm = require("vm");
    const dir = process.argv[2];
    const boot = fs.readFileSync(dir + "/i18n-boot.js", "utf8");

    function run(languages) {
        const state = { applied: "" };
        const sandbox = {
            navigator: { languages, language: languages[0] },
            document: { documentElement: { lang: "en" } },
            cockpit: { locale: (c) => { state.applied = c[""]["language"]; } },
        };
        sandbox.window = sandbox;
        vm.createContext(sandbox);
        vm.runInContext(boot, sandbox);
        state.lang = sandbox.document.documentElement.lang;
        return state;
    }

    const cases = [
        [["zh-CN", "zh", "en-US", "en"], "zh-CN"],
        [["zh"], "zh-CN"],
        [["zh-Hans-CN", "zh", "en"], "zh-CN"],
        [["zh-TW", "zh"], "zh-CN"],
        [["cmn-Hans-CN"], "zh-CN"],
        [["zh-cn"], "zh-CN"],
        [["en-US", "zh-CN"], "en"],
        [["en-US", "en"], "en"],
        [["ja-JP", "ja"], "en"],
        [["de"], "en"],
    ];
    let failed = 0;
    for (const [languages, want] of cases) {
        const got = run(languages);
        const applied = want === "en" ? "" : want.replace("-", "_");
        const ok = got.lang === want && got.applied === applied;
        if (!ok) failed++;
        console.log((ok ? "ok   " : "FAIL ") + JSON.stringify(languages) + " -> " + got.lang + " (" + (got.applied || "no catalog") + ")");
    }
    process.exit(failed ? 1 : 0);
  '';
in
pkgs.runCommand "mu300-panel-i18n-test"
  {
    nativeBuildInputs = [
      pkgs.nodejs
      pkgs.python3
      pkgs.gnugrep
      pkgs.coreutils
    ];
  }
  ''
    ${pkgs.nodejs}/bin/node ${picker} ${page}/share/cockpit/mu300
    ${pkgs.python3}/bin/python3 ${coverage} ${page}/share/cockpit/mu300 ${catalog}
    grep -q 'i18n-boot.js' ${page}/share/cockpit/mu300/index.html || {
      echo "i18n-boot.js is not loaded by index.html" >&2; exit 1; }
    grep -q 'cockpit.locale' ${page}/share/cockpit/mu300/po.zh_CN.js || {
      echo "po.zh_CN.js does not call cockpit.locale" >&2; exit 1; }
    touch $out
  ''
