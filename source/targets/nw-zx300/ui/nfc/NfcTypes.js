.pragma library
// NW-ZX300 port r43: the card types this build makes and shows, for the card emulator's page
// (NfcPanel.qml: a card's type line and its mark) and its text (NfcText.js adds `T`): here the one
// type pmnfc takes, a FeliCa (Lite-S) card. A local build may ship its own file in this one's place.

var types = [
    { key: "felica", label: "FeliCa card", logo: "images/type_felica.png" }
]
var extraPage = ""   // a page of a local build's own, over the card emulator's (NfcPanel.qml)
var T = {}      // the types' own text: English -> [Traditional Chinese, Japanese]

function find(key) {
    for (var i = 0; i < types.length; i++)
        if (types[i].key === key) return types[i]
    return null
}
// A card type's label (English, for NfcText.js), "" for a type this build does not know.
function label(key) { var t = find(key); return t ? t.label : "" }
// A card type's mark (an image beside ui/nfc), "" for none.
function logo(key) { var t = find(key); return t ? t.logo : "" }
