import QtQuick 2.3
import "../nfc"

// NW-ZX300 port r43 (owner's request): the card emulator opened from its Home tile (LibraryTiles.qml,
// key "nfc"), as NetHome opens the YouTube Music and DLNA pages. NetHome's page contract around the
// same page Settings > Card emulator opens (ui/nfc/NfcPanel.qml): `net` and `dialogs` given at
// creation, shown(), back() true when the page may close (the Add a card form closes first), and
// `closed` for Library. No Now Playing (no showNow): NetHome's player buttons pass it by.
// r45: showOptions(), Sony's Options button on the page (NetHome's catcher): the page's options.
Item {
    id: page
    objectName: "patchmanNfcHomePage"
    property var net: null
    property var dialogs: null
    signal closed()
    function shown() {}
    function back() { return card.close() }
    function showOptions() { card.showOptions() }
    NfcPanel { id: card; anchors.fill: parent; dialogs: page.dialogs }
}
