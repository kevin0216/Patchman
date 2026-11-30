.pragma library

// Patchman NW-ZX300 port: Zhuyin (Bopomofo) syllables for the search keyboard.
// A syllable is an initial, a medial and a final (each optional) and a tone.
// The code calls the final "rhyme": "final" is a reserved word in the
// player's older JavaScript engine (Qt 5.3).
// toPinyin() gives the toneless pinyin that Sony's Chinese input dictionary
// (ImePinYin.db) uses: ü is written "v" (lv, nve), ㄨㄥ is "ong", and syllables
// without an initial use y/w. ES5 only (the player's Qt 5.3).

var INITIALS = {
    "ㄅ": "b", "ㄆ": "p", "ㄇ": "m", "ㄈ": "f", "ㄉ": "d", "ㄊ": "t", "ㄋ": "n", "ㄌ": "l",
    "ㄍ": "g", "ㄎ": "k", "ㄏ": "h", "ㄐ": "j", "ㄑ": "q", "ㄒ": "x",
    "ㄓ": "zh", "ㄔ": "ch", "ㄕ": "sh", "ㄖ": "r", "ㄗ": "z", "ㄘ": "c", "ㄙ": "s"
}
var MEDIALS = { "ㄧ": "i", "ㄨ": "u", "ㄩ": "v" }
var FINALS = {
    "ㄚ": "a", "ㄛ": "o", "ㄜ": "e", "ㄝ": "e", "ㄞ": "ai", "ㄟ": "ei", "ㄠ": "ao", "ㄡ": "ou",
    "ㄢ": "an", "ㄣ": "en", "ㄤ": "ang", "ㄥ": "eng", "ㄦ": "er"
}
// ˉ (first tone, the space key) is not written in Zhuyin; the others are.
var TONES = { "ˉ": "", "ˊ": "ˊ", "ˇ": "ˇ", "ˋ": "ˋ", "˙": "˙" }

var WITH_I = { "": "i", "ㄚ": "ia", "ㄛ": "io", "ㄝ": "ie", "ㄞ": "iai", "ㄠ": "iao", "ㄡ": "iu",
               "ㄢ": "ian", "ㄣ": "in", "ㄤ": "iang", "ㄥ": "ing" }
var Y_I = { "i": "yi", "ia": "ya", "io": "yo", "ie": "ye", "iai": "yai", "iao": "yao", "iu": "you",
            "ian": "yan", "in": "yin", "iang": "yang", "ing": "ying" }
var WITH_U = { "": "u", "ㄚ": "ua", "ㄛ": "uo", "ㄞ": "uai", "ㄟ": "ui", "ㄢ": "uan", "ㄣ": "un",
               "ㄤ": "uang", "ㄥ": "ong" }
var W_U = { "u": "wu", "ua": "wa", "uo": "wo", "uai": "wai", "ui": "wei", "uan": "wan", "un": "wen",
            "uang": "wang", "ong": "weng" }
var WITH_V = { "": "v", "ㄝ": "ve", "ㄢ": "van", "ㄣ": "vn", "ㄥ": "iong" }
var Y_V = { "v": "yu", "ve": "yue", "van": "yuan", "vn": "yun", "iong": "yong" }

function kind(symbol) {
    if (INITIALS.hasOwnProperty(symbol)) return "initial"
    if (MEDIALS.hasOwnProperty(symbol)) return "medial"
    if (FINALS.hasOwnProperty(symbol)) return "final"
    if (TONES.hasOwnProperty(symbol)) return "tone"
    return ""
}

// "" when the parts do not form a syllable.
function toPinyin(initial, medial, rhyme) {
    initial = initial || ""; medial = medial || ""; rhyme = rhyme || ""
    if (!initial && !medial && !rhyme) return ""
    var i = initial ? INITIALS[initial] : ""
    if (initial && i === undefined) return ""
    var f
    if (!medial) {
        if (!rhyme) return /^(zh|ch|sh|r|z|c|s)$/.test(i) ? i + "i" : i
        f = FINALS[rhyme]
        if (f === undefined) return ""
        if (rhyme === "ㄦ" && i) return ""
        return i + f
    }
    if (medial === "ㄧ") {
        f = WITH_I[rhyme]
        if (f === undefined) return ""
        return i ? i + f : Y_I[f]
    }
    if (medial === "ㄨ") {
        f = WITH_U[rhyme]
        if (f === undefined) return ""
        return i ? i + f : W_U[f]
    }
    if (medial === "ㄩ") {
        f = WITH_V[rhyme]
        if (f === undefined) return ""
        if (!i) return Y_V[f]
        if (i === "j" || i === "q" || i === "x") return i + f.replace("v", "u")
        if ((i === "n" || i === "l") && (f === "v" || f === "ve")) return i + f
        return ""
    }
    return ""
}

// The keyboard rows: the layout of Taiwan's standard (Dachen) keyboard.
var ROWS = [
    ["ㄅ", "ㄉ", "ˇ", "ˋ", "ㄓ", "ˊ", "˙", "ㄚ", "ㄞ", "ㄢ", "ㄦ"],
    ["ㄆ", "ㄊ", "ㄍ", "ㄐ", "ㄔ", "ㄗ", "ㄧ", "ㄛ", "ㄟ", "ㄣ"],
    ["ㄇ", "ㄋ", "ㄎ", "ㄑ", "ㄕ", "ㄘ", "ㄨ", "ㄜ", "ㄠ", "ㄤ"],
    ["ㄈ", "ㄌ", "ㄏ", "ㄒ", "ㄖ", "ㄙ", "ㄩ", "ㄝ", "ㄡ", "ㄥ"]
]

// r42: the 26-key English layout (QWERTY; the third row starts with the shift key) and the
// numbers and symbols layout, ten keys a row.
var LETTERS = [
    ["q", "w", "e", "r", "t", "y", "u", "i", "o", "p"],
    ["a", "s", "d", "f", "g", "h", "j", "k", "l"],
    ["z", "x", "c", "v", "b", "n", "m", "'", "-"]
]
var SYMBOLS = [
    ["1", "2", "3", "4", "5", "6", "7", "8", "9", "0"],
    ["-", "/", ":", ";", "(", ")", "&", "@", "\"", "'"],
    [".", ",", "?", "!", "#", "%", "+", "=", "*", "_"]
]
