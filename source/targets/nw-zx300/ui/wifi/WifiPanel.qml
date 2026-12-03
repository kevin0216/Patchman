import QtQuick 2.3
import "qrc:/components"
import "qrc:/parts"
import "qrc:/framework"
import "qrc:/"
import "WifiText.js" as Tw
import "../common"
import "../common/ListEdges.js" as Edges

// NW-ZX300 port: Settings ▸ Wi-Fi. Laid out as Sony's Bluetooth screen (resource 0x68a5fe) and built
// from the same parts: ScreenTitleArea, a setting row for the switch, the name/address labels, the
// 392 px GeneralSimpleButton with Sony's searching animation, the category label and separator, and
// list rows with Sony's pressed background and separator. Passwords are typed on Sony's own
// keyboard popup (qrc:/components/ImePanelPopup.qml), as Patchman's search bar does.
//
// Back: Sony's back key reaches Settings' closePeqPanel(), which calls close() here first (a popup
// or the keyboard closes before the page does).
Rectangle {
    id: page
    objectName: "patchmanWifiPanel"
    color: viewstyle.bgcolor.D1
    signal closed()
    property var ime: null
    property var imeComponent: null
    property var target: null           // the network a password is being typed for
    property var forgetTarget: null
    property string info: ""            // r42: why the network tapped cannot be joined (WifiText.js key)
    property string wifiDir: "file:///tmp/patchman-wifi/ui/"   // wifid's state and command files
    property string note: ""            // a hint of the page's own ("the password is too short")
    readonly property string shownMessage: note.length ? note : wifi.message
    readonly property int leftMargin: 20
    function say(text) { note = text; noteTimer.restart() }
    Timer { id: noteTimer; interval: 6000; onTriggered: page.note = "" }

    function close() {
        if (ime) { closeKeyboard(); return false }
        if (forgetTarget) { forgetTarget = null; return false }
        if (info.length) { info = ""; return false }
        return true
    }
    // r42: the security as wifid reads it from the scan (WPA2, WPA2/WPA3, "WPA3 (not supported)"...);
    // a saved network the driver cannot join (the router changed to WPA3 only) says so too
    function rowStatus(n) {
        if (n.current) return Tw.t("Connected")
        if (wifi.phase === "connecting" && wifi.hex === n.hex) return Tw.t("Connecting…")
        if (Tw.refusal(n.security, n.saved)) return Tw.securityLabel(n.security)
        if (n.saved) return Tw.t("Saved")
        return Tw.securityLabel(n.security)
    }
    // r42: one the driver cannot join opens the reason at once (no keyboard, nothing sent to wifid);
    // a WPA2/WPA3 mixed-mode network asks for its password as a WPA2 one does
    function choose(n) {
        if (n.current) { forgetTarget = n; return }
        var why = Tw.refusal(n.security, n.saved)
        if (why) { info = why; return }
        if (n.saved) { wifi.connectTo(n.hex); return }
        if (n.security === "open") { wifi.join(n.hex, ""); return }
        target = n
        openKeyboard(n.ssid)
    }

    // ---- Sony's keyboard -------------------------------------------------------------------
    function windowRoot() {
        var root = page
        while (root.parent) root = root.parent
        return root
    }
    function openKeyboard(title) {
        if (ime) return
        if (!imeComponent) {
            var c = Qt.createComponent("qrc:/components/ImePanelPopup.qml")
            if (c.status !== Component.Ready) { console.log("[PatchmanWifi] keyboard unavailable: " + c.errorString()); return }
            imeComponent = c
        }
        // r42: a password field (Latin only): with Zhuyin checked in Text Input it opens in the Zhuyin
        // keyboard's 26-key English layout, without the globe (ui/search/PopupKeyboards.qml)
        var popup = imeComponent.createObject(windowRoot(), {imeType: "English", inputPanelImh: Qt.ImhLatinOnly | Qt.ImhSensitiveData | Qt.ImhNoPredictiveText,
                                                             initInputContent: "", inputMaxLength: 63, hasVolumeBar: true})
        if (!popup) return
        ime = popup
        popup.z = 1000
        // Its navigation bar needs Sony's C++ object; the popup's own Cancel and OK are used instead.
        for (var i = 0; i < popup.children.length; i++)
            if ("properties" in popup.children[i]) popup.children[i].visible = false
        popup.inputTitle = title
        popup.okButtonClicked.connect(function (value) {
            var n = page.target
            page.closeKeyboard()
            if (!n) return
            if (value.length < 8 || value.length > 63) { page.say(Tw.t("A Wi-Fi password is 8 to 63 characters.")); return }
            wifi.join(n.hex, value)
        })
        popup.cancelButtonClicked.connect(function () { page.closeKeyboard() })
    }
    function closeKeyboard() {
        var popup = ime
        ime = null
        target = null
        if (popup) popup.destroy()
    }
    Component.onDestruction: closeKeyboard()

    WifiState { id: wifi; interval: 2000; stateUrl: page.wifiDir + "wifi.json"; commandUrl: page.wifiDir + "cmd" }
    // r45 (owner: "start scan WiFi when going to Wi-Fi settings"): every time the page opens, a scan,
    // once wifid's state says Wi-Fi is on (at once if it does; when it is turned on here otherwise),
    // the last scan's list shown meanwhile. (Before, the page scanned only when wifid had no list,
    // and wifid keeps the last one: opening the page showed the networks of the last scan.)
    property bool scannedOnOpen: false
    function scanOnOpen() {
        if (scannedOnOpen || !wifi.installed || !wifi.radioOn) return
        scannedOnOpen = true
        if (!wifi.scanning) wifi.scan()
    }
    Component.onCompleted: scanOnOpen()
    Connections {
        target: wifi
        onInstalledChanged: page.scanOnOpen()
        onRadioOnChanged: page.scanOnOpen()
    }

    MouseArea { anchors.fill: parent }   // taps never reach Settings underneath

    ScreenTitleArea {
        id: titleArea
        z: 11
        titleText: Tw.t("Wi-Fi") + viewstyle.empty_string
        visibleMusicLibraryTopicon: false
        fontWeight: Font.Light
    }

    Flickable {
        id: flick
        anchors.top: titleArea.bottom
        anchors.bottom: parent.bottom
        width: 480
        contentHeight: column.height
        interactive: contentHeight > height
        boundsBehavior: Flickable.StopAtBounds
        maximumFlickVelocity: 8000
        clip: true

        Column {
            id: column
            width: 480

            SettingItemCheckbox {
                id: wifiSwitch
                onPressedYPosition: Edges.press(wifiSwitch, posY)
                onMovedYPosition: Edges.move(wifiSwitch, posY)
                onEdgeReleased: Edges.release(wifiSwitch)
                onEdgeCanceled: Edges.release(wifiSwitch)
                objectName: "patchmanWifiSwitch"
                title: Tw.t("Wi-Fi") + viewstyle.empty_string
                // wifid's messages arrive in English: tm() translates the ones it knows
                description: (wifi.phase === "starting" ? Tw.t("Turning on…") : Tw.tm(page.shownMessage)) + viewstyle.empty_string
                checked: wifi.radioEnabled
                enabled: wifi.installed && wifi.phase !== "starting"
                onClicked: wifi.radioEnabled ? wifi.turnOff() : wifi.turnOn()
            }

            // The network the player is on, as Sony shows its own name and address.
            Item {
                width: 480
                height: wifi.connected ? connected.height + 24 : 0
                visible: wifi.connected
                Column {
                    id: connected
                    x: page.leftMargin
                    y: 12
                    SCmnLabel {
                        width: 440
                        text: wifi.ssid
                        elide: Text.ElideRight
                        color: viewstyle.textcolor.L1
                        font.pixelSize: viewstyle.textsize.L
                        font.weight: Font.Light
                    }
                    SCmnLabel {
                        width: 440
                        text: Tw.t("Connected") + (wifi.ip.length ? "  " + wifi.ip : "") + viewstyle.empty_string
                        color: viewstyle.textcolor.L2
                        font.pixelSize: viewstyle.textsize.S
                        font.weight: Font.Light
                    }
                }
            }

            // Search, as Sony's "search for devices" button.
            Item {
                width: 480
                visible: wifi.radioOn
                height: visible ? searchButton.height + 24 + 30 + listTitle.height + separator.implicitHeight : 0
                GeneralSimpleButton {
                    id: searchButton
                    objectName: "patchmanWifiSearch"
                    height: 58
                    anchors.top: parent.top
                    anchors.topMargin: 24
                    anchors.horizontalCenter: parent.horizontalCenter
                    enable: !wifi.scanning
                    minimum_width: 392
                    maximum_width: 392
                    text: wifi.scanning ? "" : Tw.t("Search networks") + viewstyle.empty_string
                    text_size: viewstyle.textsize.M
                    text_weight: Font.Light
                    onClicked: if (!wifi.scanning) wifi.scan()
                    Item {
                        anchors.fill: parent
                        visible: wifi.scanning
                        AnimationImageList {
                            id: searching
                            anchors.top: parent.top
                            anchors.left: parent.left
                            anchors.leftMargin: 16
                            sources: [
                                "qrc:/assets/images/bt_settings/ic_bt_device_searching_anim1.png",
                                "qrc:/assets/images/bt_settings/ic_bt_device_searching_anim2.png",
                                "qrc:/assets/images/bt_settings/ic_bt_device_searching_anim3.png",
                                "qrc:/assets/images/bt_settings/ic_bt_device_searching_anim4.png",
                                "qrc:/assets/images/bt_settings/ic_bt_device_searching_anim5.png",
                                "qrc:/assets/images/bt_settings/ic_bt_device_searching_anim6.png",
                                "qrc:/assets/images/bt_settings/ic_bt_device_searching_anim7.png",
                                "qrc:/assets/images/bt_settings/ic_bt_device_searching_anim8.png"
                            ]
                            interval: 250
                        }
                        SCmnLabel {
                            anchors.top: parent.top
                            anchors.bottom: parent.bottom
                            anchors.left: searching.right
                            anchors.right: parent.right
                            anchors.rightMargin: 16
                            text: Tw.t("Searching…") + viewstyle.empty_string
                            font.pixelSize: viewstyle.textsize.M
                            font.weight: Font.Light
                            color: viewstyle.textcolor.L3
                            verticalAlignment: Text.AlignVCenter
                            horizontalAlignment: Text.AlignHCenter
                        }
                    }
                }
                SCmnLabel {
                    id: listTitle
                    anchors.top: searchButton.bottom
                    anchors.topMargin: 30
                    x: page.leftMargin
                    width: 440
                    text: Tw.t("Networks") + viewstyle.empty_string
                    color: viewstyle.textcolor.L2
                    font.pixelSize: viewstyle.textsize.S
                    font.weight: Font.Normal
                }
                Image {
                    id: separator
                    anchors.top: listTitle.bottom
                    source: "qrc:/assets/images/separator_sub.png"
                }
            }

            Repeater {
                model: wifi.radioOn ? wifi.networks : []
                delegate: Item {
                    objectName: "patchmanWifiNetwork" + index
                    width: 480
                    height: 84
                    property bool held: false
                    Image {
                        anchors.fill: parent
                        visible: rowArea.pressed
                        source: "qrc:/list_full_pressed.png"
                    }
                    SCmnLabel {
                        id: name
                        anchors.left: parent.left
                        anchors.leftMargin: page.leftMargin
                        width: 360
                        height: parent.height / 2
                        text: modelData.ssid
                        elide: Text.ElideRight
                        color: viewstyle.textcolor.L1
                        verticalAlignment: Text.AlignBottom
                        font.pixelSize: viewstyle.textsize.L
                        font.weight: Font.Light
                    }
                    SCmnLabel {
                        anchors.left: parent.left
                        anchors.leftMargin: page.leftMargin
                        anchors.top: name.bottom
                        width: 360
                        height: parent.height / 2
                        text: page.rowStatus(modelData) + viewstyle.empty_string
                        color: viewstyle.textcolor.L2
                        verticalAlignment: Text.AlignTop
                        font.pixelSize: viewstyle.textsize.S
                        font.weight: Font.Light
                    }
                    Image {
                        anchors.right: parent.right
                        anchors.rightMargin: 24
                        anchors.verticalCenter: parent.verticalCenter
                        source: "qrc:/assets/images/stat_sys_wifi_active_signal_level_" + Math.max(1, Math.min(4, modelData.level)) + ".png"
                        // r40: the network connected on 5 GHz: its icon's "5" (the row's own
                        // background under it while pressed)
                        WifiFiveMark {
                            visible: !!modelData.current && wifi.fiveGHz
                            fontFamily: viewstyle.font_family
                            backing: rowArea.pressed ? "transparent" : viewstyle.bgcolor.D1
                        }
                    }
                    Image {
                        anchors.bottom: parent.bottom
                        source: "qrc:/assets/images/separator_sub2.png"
                    }
                    MouseArea {
                        id: rowArea
                        anchors.fill: parent
                        onClicked: if (!held) page.choose(modelData)
                        onPressed: { held = false; Edges.press(rowArea, mouse.y) }
                        // the finger, for the list's edge glow (ui/common)
                        onPositionChanged: Edges.move(rowArea, mouse.y)
                        onReleased: Edges.release(rowArea)
                        onCanceled: Edges.release(rowArea)
                        onPressAndHold: { held = true; if (modelData.saved) page.forgetTarget = modelData }
                    }
                }
            }

            SCmnLabel {
                x: page.leftMargin
                width: 440
                height: text.length ? implicitHeight + 40 : 0
                verticalAlignment: Text.AlignVCenter
                wrapMode: Text.WordWrap
                text: (!wifi.installed ? Tw.t("Wi-Fi is not available.")
                    : !wifi.radioOn ? (wifi.phase === "starting" ? "" : Tw.t("Turn on Wi-Fi to see the networks around you."))
                    : wifi.networks.length === 0 && !wifi.scanning ? Tw.t("No networks found.")
                    : wifi.networks.length ? Tw.t("Hold a saved network to forget it.") : "") + viewstyle.empty_string
                color: viewstyle.textcolor.L2
                font.pixelSize: viewstyle.textsize.S
                font.weight: Font.Light
            }
        }
    }
    // Sony's edge glow (ui/common/ListEdges.qml)
    ListEdges { list: flick }
    SCmnScrollIndicator {
        anchors { top: flick.top; bottom: flick.bottom; right: flick.right; rightMargin: 4 }
        z: 10
        flickable: flick
        visible: flick.height < flick.contentHeight
    }

    // Forget: Sony's popup look (black panel, white text, Sony's buttons).
    Rectangle {
        id: forgetPopup
        objectName: "patchmanWifiForget"
        anchors.fill: parent
        z: 100
        visible: page.forgetTarget !== null
        color: "#b3000000"
        MouseArea { anchors.fill: parent; onClicked: page.forgetTarget = null }
        Rectangle {
            anchors.centerIn: parent
            width: 440
            height: forgetText.height + 60 + 58 + 40
            color: "#000000"
            border.color: "#686868"
            border.width: 1
            MouseArea { anchors.fill: parent }
            SCmnLabel {
                id: forgetText
                x: 20; y: 30
                width: 400
                wrapMode: Text.WordWrap
                horizontalAlignment: Text.AlignHCenter
                text: (page.forgetTarget ? Tw.t("Forget %1?", page.forgetTarget.ssid) : "") + viewstyle.empty_string
                color: viewstyle.textcolor.L1
                font.pixelSize: viewstyle.textsize.M
                font.weight: Font.Light
            }
            Row {
                anchors.horizontalCenter: parent.horizontalCenter
                anchors.bottom: parent.bottom
                anchors.bottomMargin: 20
                spacing: 16
                GeneralSimpleButton {
                    height: 58
                    minimum_width: 190
                    maximum_width: 190
                    text: Tw.t("Cancel") + viewstyle.empty_string
                    text_size: viewstyle.textsize.M
                    text_weight: Font.Light
                    onClicked: page.forgetTarget = null
                }
                GeneralSimpleButton {
                    objectName: "patchmanWifiForgetOk"
                    height: 58
                    minimum_width: 190
                    maximum_width: 190
                    text: Tw.t("Forget") + viewstyle.empty_string
                    text_size: viewstyle.textsize.M
                    text_weight: Font.Light
                    onClicked: {
                        var n = page.forgetTarget
                        page.forgetTarget = null
                        if (n) wifi.forget(n.hex)
                    }
                }
            }
        }
    }

    // r42: why a network cannot be joined, in the Forget popup's look (the text wraps: Sony's
    // checkbox row under the title would draw it on one line); OK, a tap outside or Back closes it.
    Rectangle {
        id: infoPopup
        objectName: "patchmanWifiInfo"
        anchors.fill: parent
        z: 100
        visible: page.info.length > 0
        color: "#b3000000"
        MouseArea { anchors.fill: parent; onClicked: page.info = "" }
        Rectangle {
            anchors.centerIn: parent
            width: 440
            height: infoText.height + 60 + 58 + 40
            color: "#000000"
            border.color: "#686868"
            border.width: 1
            MouseArea { anchors.fill: parent }
            SCmnLabel {
                id: infoText
                objectName: "patchmanWifiInfoText"
                x: 20; y: 30
                width: 400
                wrapMode: Text.WordWrap
                horizontalAlignment: Text.AlignHCenter
                text: (page.info.length ? Tw.t(page.info) : "") + viewstyle.empty_string
                color: viewstyle.textcolor.L1
                font.pixelSize: viewstyle.textsize.M
                font.weight: Font.Light
            }
            GeneralSimpleButton {
                objectName: "patchmanWifiInfoOk"
                anchors.horizontalCenter: parent.horizontalCenter
                anchors.bottom: parent.bottom
                anchors.bottomMargin: 20
                height: 58
                minimum_width: 190
                maximum_width: 190
                text: Tw.t("OK") + viewstyle.empty_string
                text_size: viewstyle.textsize.M
                text_weight: Font.Light
                onClicked: page.info = ""
            }
        }
    }
}
