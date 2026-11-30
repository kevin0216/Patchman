.pragma library
// English, Traditional Chinese and Japanese for Patchman's own text

var PROBE = { "開啟": "zh_TW", "オン": "ja" }   // 開啟, オン
var forced = ""     // tests: Tr.force()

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
