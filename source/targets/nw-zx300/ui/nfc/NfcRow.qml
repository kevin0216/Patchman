import QtQuick 2.3
import "qrc:/components"
import "qrc:/parts"
import "qrc:/"
import "NfcText.js" as Tn

// NW-ZX300 port r43: Settings > Card emulator, one of Sony's own setting rows, right under Sony's
// NFC checkbox in the Bluetooth category. Loaded by one Loader line in the Settings screen
// (resource 0x649c14), which calls attach() with the screen, so the row takes part in its edge
// (overscroll) handling; a tap opens the card emulator page (NfcPanel.qml) as a panel, as the Wi-Fi
// row opens the Wi-Fi page. The description says which card is emulated, that NFC is off, or that
// the helper (pmnfc) is not running; the state is read only while Settings shows the row.
SettingItemNormal {
    id: row
    objectName: "patchmanNfcRow"
    title: Tn.t("Card emulator") + viewstyle.empty_string
    description: (!nfc.installed ? Tn.t("Card emulator unavailable")
                  : nfc.emulating ? Tn.t("Emulating %1", nfc.activeCard)
                  : nfc.radioOff ? Tn.t("NFC is off")
                  : Tn.t("Off")) + viewstyle.empty_string
    enable: nfc.installed
    property var page: null
    NfcState { id: nfc; active: row.visible; interval: 3000 }
    function attach(screen) { page = screen }
    function released() { if (page) page.onReleased() }
    onClicked: if (page && typeof page.openNfcPanel === "function") page.openNfcPanel()
    onEdgeReleased: released()
    onEdgeCanceled: released()
    onPressedYPosition: if (page) page.pressedYPosition(posY)
    onMovedYPosition: if (page) page.movingYPosition(posY)
}
