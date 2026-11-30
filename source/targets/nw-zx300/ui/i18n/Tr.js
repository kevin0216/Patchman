.pragma library
// Patchman NW-ZX300 port (r36): English, Traditional Chinese and Japanese for Patchman's own text.
//
// The language is Sony's own: Tr.lang() looks up one string of Sony's translation (the DseeHx
// screen's "On", 000042) with qsTranslate, so Patchman follows Settings > Language at once.
// Traditional Chinese is Sony's zh_HK translation; every other language shows English.
//
// Each feature keeps its own table (a .pragma library .js next to its QML) and calls
//     Tr.pick(TABLE, "English text", arg1, arg2...)
// TABLE maps the English text to [Traditional Chinese, Japanese]; %1, %2... are replaced by the
// arguments. Text missing from a table stays English. Bindings that should follow a language
// change while the screen is open add Sony's "+ viewstyle.empty_string", as Sony's own QML does.

var PROBE = { "開啟": "zh_TW", "オン": "ja" }   // 開啟, オン
var forced = ""     // tests: Tr.force("ja"), Tr.force("zh_TW"); Tr.force("") follows Sony again

function force(code) { forced = code }

function lang() {
    if (forced) return forced
    try {
        if (typeof qsTranslate !== "function") return "en"
        return PROBE[qsTranslate("DseeHx", "000042")] || "en"
    } catch (e) {
        return "en"
    }
}

function fill(text, args, from) {
    for (var i = from; i < args.length; i++)
        text = text.split("%" + (i - from + 1)).join(String(args[i]))
    return text
}

// Tr.pick(table, english, args...)
function pick(table, english) {
    var row = table[english]
    var l = lang()
    var text = english
    if (row && l === "zh_TW" && row[0]) text = row[0]
    else if (row && l === "ja" && row[1]) text = row[1]
    return fill(text, arguments, 2)
}
