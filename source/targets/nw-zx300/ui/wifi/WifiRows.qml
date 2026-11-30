import QtQuick 2.3
import "qrc:/components"
import "qrc:/parts"
import "qrc:/"
import "WifiText.js" as Tw

// NW-ZX300 port: the Wi-Fi category in Sony's Settings list, built from Sony's own setting rows.
// Loaded by one Loader line in the Settings screen (resource 0x649c14), which calls attach() with
// the screen, so the rows take part in its edge (overscroll) handling and open the Wi-Fi page.
SettingItemCategory {
    id: rows
    objectName: "patchmanWifiCategory"
    title: Tw.t("Wi-Fi") + viewstyle.empty_string
    property var page: null
    property string wifiDir: "file:///tmp/patchman-wifi/ui/"
    function attach(screen) { page = screen }
    function released() { if (page) page.onReleased() }
    function pressedAt(y) { if (page) page.pressedYPosition(y) }
    function movedTo(y) { if (page) page.movingYPosition(y) }
    onEdgeReleased: released()
    onEdgeCanceled: released()
    onPressedYPosition: pressedAt(posY)
    onMovedYPosition: movedTo(posY)

    // read only while Settings shows the rows (shown again: read at once)
    WifiState { id: wifi; active: rows.visible; interval: 3000; stateUrl: rows.wifiDir + "wifi.json"; commandUrl: rows.wifiDir + "cmd" }

    SettingItemNormal {
        objectName: "patchmanWifiRow"
        title: Tw.t("Wi-Fi") + viewstyle.empty_string
        description: (wifi.installed ? wifi.summary : Tw.t("Not available")) + viewstyle.empty_string
        enable: wifi.installed
        onClicked: if (rows.page && typeof rows.page.openWifiPanel === "function") rows.page.openWifiPanel()
        onEdgeReleased: rows.released()
        onEdgeCanceled: rows.released()
        onPressedYPosition: rows.pressedAt(posY)
        onMovedYPosition: rows.movedTo(posY)
    }
}
