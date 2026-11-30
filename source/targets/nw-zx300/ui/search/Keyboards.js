.pragma library
.import "../i18n/Tr.js" as Tr
// Keyboards of Sony's text popup (ImePanelPopup.qml)

var ZHUYIN = "Zhuyin"
var LIST_URL = "file:///data/sony-peq/runtime/keyboards.txt"
var LAST_URL = "file:///data/sony-peq/runtime/keyboard-last.txt"

// Sony's keyboard names (translation context QObject)
var SONY = { "990001": "English", "990002": "Japanese", "990003": "ChinesePinyin", "990004": "ChineseCangjie" }
// Settings list: Sony's four keyboards (Sony's order), then Zhuyin
var CODES = ["990001", "990002", "990003", "990004"]
var LIST = ["English", "Japanese", "ChinesePinyin", "ChineseCangjie", "Zhuyin"]
// Default keyboard with no keyboards.txt and no Sony model
var SONY_DEFAULT = "Japanese"

var T = {}
T["Zhuyin"] = ["注音", "注音"]
T[", "] = ["、", "、"]

var forcedChinese = -1      // tests: forceChinese()
function forceChinese(on) { forcedChinese = on === -1 ? -1 : on ? 1 : 0 }

function tr(code) {
    try { return typeof qsTranslate === "function" ? qsTranslate("QObject", code) : code } catch (e) { return code }
}

// Sony's UI in one of its Chinese languages
function uiChinese() {
    if (forcedChinese !== -1) return forcedChinese === 1
    try {
        var k = typeof qsTranslate === "function" ? qsTranslate("IMESetting", "990007") : ""
        return k === "鍵盤" || k === "键盘"        // 鍵盤, 键盘
    } catch (e) {
        return false
    }
}

// id of a Sony list row (its label, else "item:<item_id>")
function idForLabel(label, itemId) {
    for (var code in SONY) {
        if (SONY.hasOwnProperty(code) && (label === tr(code) || label === code)) return SONY[code]
    }
    return "item:" + itemId
}

function isSony(id) { return id !== ZHUYIN }

// Chinese in Sony's Chinese languages, otherwise our language (Tr.js)
function name(id) {
    if (id === ZHUYIN) return uiChinese() ? T["Zhuyin"][0] : Tr.pick(T, "Zhuyin")
    for (var code in SONY) {
        if (SONY.hasOwnProperty(code) && SONY[code] === id) return tr(code)
    }
    return ""
}

function names(list) {
    var out = []
    for (var i = 0; i < list.length; i++) {
        var n = name(list[i])
        if (n.length) out.push(n)
    }
    return out.join(uiChinese() ? T[", "][0] : Tr.pick(T, ", "))
}

// A "." line ends the list (file PUT may not truncate)
function parse(text) {
    var lines = String(text || "").split(/\r?\n/), out = []
    for (var i = 0; i < lines.length; i++) {
        var id = lines[i].replace(/^\s+|\s+$/g, "")
        if (id === ".") break
        if (id.length && out.indexOf(id) < 0) out.push(id)
    }
    return out
}

function serialize(list) { return list.join("\n") + (list.length ? "\n" : "") + ".\n" }

// keyboard after current in list (the first when current isn't in it)
function next(list, current) {
    if (!list.length) return ""
    var i = list.indexOf(current)
    return list[(i + 1) % list.length]
}

// Password, number, address and Latin-only field hints
var HIDDEN = 0x1, SENSITIVE = 0x2, PREFER_LATIN = 0x200, DIGITS = 0x10000, FORMATTED = 0x20000
var UPPER = 0x40000, LOWER = 0x80000, DIALABLE = 0x100000, EMAIL = 0x200000, URL = 0x400000, LATIN = 0x800000
function latinField(imh) {
    return (imh & (HIDDEN | SENSITIVE | DIGITS | FORMATTED | UPPER | LOWER | DIALABLE | EMAIL | URL | LATIN)) !== 0
}
function numbersOnly(imh) {
    return (imh & (DIGITS | FORMATTED | DIALABLE)) !== 0 && (imh & LATIN) === 0
}
// Zhuyin keyboard's first layout for a field
function layoutFor(imh) {
    if (numbersOnly(imh)) return "symbols"
    if (latinField(imh) || (imh & PREFER_LATIN)) return "english"
    return "zhuyin"
}
