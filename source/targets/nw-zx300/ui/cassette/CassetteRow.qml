import QtQuick 2.3
import "qrc:/components"
import "qrc:/parts"
import "qrc:/"
import "CassetteText.js" as Tc

// Settings > Cassette Screen row, opens CassettePanel.qml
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
