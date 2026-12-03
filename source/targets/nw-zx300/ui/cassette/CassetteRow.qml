import QtQuick 2.3
import "qrc:/components"
import "qrc:/parts"
import "qrc:/"
import "CassetteText.js" as Tc

// Nextman r45 (owner's request): Settings > Cassette Screen is a row that opens its page
// (CassettePanel.qml: the switch and the tape for each format), where v1.5.1 had an On/Off checkbox.
// Loaded by one Loader line in the Settings screen (resource 0x649c14) where v1.5.1's checkbox was;
// attach() gives it the screen, for Sony's edge handling and v1.5.1's modCassettePreferences (the
// main window's cassetteSettings). The description says On or Off, or v1.5.1's error.
SettingItemNormal {
    id: row
    objectName: "patchmanCassetteRow"
    property var page: null
    readonly property var prefs: page && page.modCassettePreferences ? page.modCassettePreferences : null
    title: Tc.t("Cassette Screen") + viewstyle.empty_string
    description: (!prefs ? Tc.t("Loading...")
                  : prefs.error.length ? Tc.t(prefs.error)
                  : prefs.cassetteEnabled ? Tc.t("On") : Tc.t("Off")) + viewstyle.empty_string
    function attach(screen) { page = screen }
    function released() { if (page) page.onReleased() }
    onClicked: if (page && typeof page.openCassettePanel === "function") page.openCassettePanel()
    onEdgeReleased: released()
    onEdgeCanceled: released()
    onPressedYPosition: if (page) page.pressedYPosition(posY)
    onMovedYPosition: if (page) page.movingYPosition(posY)
}
