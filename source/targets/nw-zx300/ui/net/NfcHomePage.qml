import QtQuick 2.3
import "../nfc"

// Card emulator (ui/nfc/NfcPanel.qml) as a NetHome page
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
