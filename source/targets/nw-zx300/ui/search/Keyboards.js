.pragma library
.import "../i18n/Tr.js" as Tr
// Patchman NW-ZX300 port (r42): the keyboards of Sony's text popup (qrc:/components/ImePanelPopup.qml).
//
// Settings > Device Settings > Text Input lists Sony's keyboards (its C++ model: English, Japanese,
// PinYin, Changjie, as Sony's language offers them) and Patchman's Zhuyin as checkboxes
// (KeyboardChoices.qml). The keyboards checked are kept in /data/sony-peq/runtime/keyboards.txt, one
// per line in the list's order: Sony's imeType names (ChineseCangjie, ChinesePinyin, English,
// Japanese) and "Zhuyin". Every text popup then opens with the keyboard used last
// (keyboard-last.txt) and, with two or more checked, has a globe key that goes to the next one
// (PopupKeyboards.qml). Without keyboards.txt nothing changes: Sony's own keyboard, as before.
// r42 (owner's report): the list applies in every language. Sony shows its Text Input row only
// in its Chinese languages; Device Settings now shows it in every language, and outside Chinese it
// opens Patchman's own page with the same list (KeyboardNames.qml), Sony's names for its keyboards
// being translated in all of Sony's languages.

var ZHUYIN = "Zhuyin"
var LIST_URL = "file:///data/sony-peq/runtime/keyboards.txt"
var LAST_URL = "file:///data/sony-peq/runtime/keyboard-last.txt"

// Sony's names for its keyboards (translation context QObject, as Sony's model and Device Settings use).
var SONY = { "990001": "English", "990002": "Japanese", "990003": "ChinesePinyin", "990004": "ChineseCangjie" }
// The list in Settings: Sony's four keyboards (in Sony's order), then Zhuyin.
var CODES = ["990001", "990002", "990003", "990004"]
var LIST = ["English", "Japanese", "ChinesePinyin", "ChineseCangjie", "Zhuyin"]
// Without keyboards.txt and without Sony's model: the keyboard Sony opens for a field that names none.
var SONY_DEFAULT = "Japanese"

var T = {}
T["Zhuyin"] = ["注音", "注音"]
T[", "] = ["、", "、"]

var forcedChinese = -1      // tests: forceChinese(true / false); forceChinese(-1) follows Sony again
function forceChinese(on) { forcedChinese = on === -1 ? -1 : on ? 1 : 0 }

function tr(code) {
    try { return typeof qsTranslate === "function" ? qsTranslate("QObject", code) : code } catch (e) { return code }
}

// Sony's UI is in one of its Chinese languages (its Text Input screen's "Keyboard" heading): the
// names are then Chinese.
function uiChinese() {
    if (forcedChinese !== -1) return forcedChinese === 1
    try {
        var k = typeof qsTranslate === "function" ? qsTranslate("IMESetting", "990007") : ""
        return k === "鍵盤" || k === "键盘"        // 鍵盤, 键盘
    } catch (e) {
        return false
    }
}

// The id of a row of Sony's list (its label), "item:<item_id>" when the label is none of Sony's four.
function idForLabel(label, itemId) {
    for (var code in SONY) {
        if (SONY.hasOwnProperty(code) && (label === tr(code) || label === code)) return SONY[code]
    }
    return "item:" + itemId
}

function isSony(id) { return id !== ZHUYIN }

// In Sony's Chinese languages (where Sony shows its Text Input setting) Chinese; otherwise
// Patchman's language (Tr.js: English, Japanese).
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

// A line "." ends the list: a file written over a longer one may keep the longer one's end
// (Qt's XMLHttpRequest PUT to a file does not always truncate it).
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

// The keyboard after `current` among `list` (the first when `current` is not in it).
function next(list, current) {
    if (!list.length) return ""
    var i = list.indexOf(current)
    return list[(i + 1) % list.length]
}

// Qt.InputMethodHints a field sets (Sony's inputPanelImh): fields for passwords, numbers,
// addresses and Latin text only. They open in the Zhuyin keyboard's English or number layout
// and have no globe key.
var HIDDEN = 0x1, SENSITIVE = 0x2, PREFER_LATIN = 0x200, DIGITS = 0x10000, FORMATTED = 0x20000
var UPPER = 0x40000, LOWER = 0x80000, DIALABLE = 0x100000, EMAIL = 0x200000, URL = 0x400000, LATIN = 0x800000
function latinField(imh) {
    return (imh & (HIDDEN | SENSITIVE | DIGITS | FORMATTED | UPPER | LOWER | DIALABLE | EMAIL | URL | LATIN)) !== 0
}
function numbersOnly(imh) {
    return (imh & (DIGITS | FORMATTED | DIALABLE)) !== 0 && (imh & LATIN) === 0
}
// The Zhuyin keyboard's first layout for a field.
function layoutFor(imh) {
    if (numbersOnly(imh)) return "symbols"
    if (latinField(imh) || (imh & PREFER_LATIN)) return "english"
    return "zhuyin"
}
