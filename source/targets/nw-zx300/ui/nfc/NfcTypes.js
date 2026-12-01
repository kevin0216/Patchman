.pragma library
// Card types for the card emulator page and text

var types = [
    { key: "felica", label: "FeliCa card", logo: "images/type_felica.png" }
]
var extraPage = ""   // local build's own page, over the card emulator's (NfcPanel.qml)
var T = {}      // types' own text: English -> [Traditional Chinese, Japanese]

function find(key) {
    for (var i = 0; i < types.length; i++)
        if (types[i].key === key) return types[i]
    return null
}
// card type label (English, for NfcText.js), "" for an unknown type
function label(key) { var t = find(key); return t ? t.label : "" }
// card type mark (an image beside ui/nfc), "" for none
function logo(key) { var t = find(key); return t ? t.logo : "" }
