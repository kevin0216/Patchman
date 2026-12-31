import QtQuick 2.3
import "../i18n/PatchmanText.js" as PmText

// Now Playing for Sony's Bluetooth receiver screen
Item {
    id: panel
    // Follow Sony's language change (read in each text, a property would keep "" and never tell)
    function pmLang() { return typeof viewstyle !== "undefined" && viewstyle ? viewstyle.empty_string : "" }
    objectName: "patchmanBtReceiverPanel"
    anchors.fill: parent

    property Item screen: null
    property Item titleArea: null
    property Item mainImage: null
    property Item deviceLabel: null
    property Item mainButton: null
    property string stateUrl: "file:///tmp/patchman-btrx/btrx.json"
    property string commandUrl: "file:///tmp/patchman-btrx/btrx-cmd"
    property string fontFamily: typeof viewstyle !== "undefined" ? viewstyle.font_family : ""
    property var info: ({})
    property double readAt: 0
    property double lastWatch: 0
    property bool screenLit: typeof pmPower === "undefined" || !pmPower || !pmPower.item || pmPower.item.lit !== false
    property int pendingPlay: -1            // optimistic play state after a tap
    property double now: Date.now()
    readonly property bool connected: screen !== null && screen.state_type === 3
    readonly property bool linked: info.avrcp === 2 && now - readAt < 5000
    readonly property bool shown: connected && linked
    readonly property bool playing: pendingPlay >= 0 ? pendingPlay === 1 : info.play === 1
    readonly property int length: Number(info.length) > 0 ? Number(info.length) : 0
    readonly property int position: {
        var p = Number(info.position) || 0
        if (info.play === 1 && readAt) p += now - readAt
        return length ? Math.max(0, Math.min(length, p)) : Math.max(0, p)
    }
    readonly property int volume: typeof info.volume === "number" ? info.volume : -1
    // Android sends "Not Provided" when the app gives no title
    readonly property string trackTitle: info.title && info.title !== "Not Provided" ? info.title : ""

    // Divider position: the phone's part gets its full height, the picture the rest
    readonly property real titleHeight: 54      // Sony's title row without the space around its button
    readonly property real contentTop: titleArea ? titleArea.y + titleHeight : titleHeight
    readonly property real bottomGap: 4
    readonly property real lowerContent: 316
    readonly property real minImageRoom: 48
    readonly property real middle: Math.round(Math.max(contentTop + belowImage + minImageRoom, height - bottomGap - lowerContent))
    readonly property real lowerHeight: height - middle
    // Room below the picture for Sony's codec, name and button
    readonly property real belowImage: 94 + (mainButton && mainButton.visible ? 92 : 0)
    readonly property real imageRoom: Math.max(minImageRoom, middle - contentTop - belowImage)

    // Show only the two bands of Sony's connected picture
    readonly property var bands: [[62, 228], [305, 368]]
    readonly property real bandGap: 10
    readonly property real bandsNatural: (bands[0][1] - bands[0][0]) + (bands[1][1] - bands[1][0])
    // Sizes from sourceSize, not implicit width
    readonly property real pictureWidth: mainImage ? mainImage.sourceSize.width : 0
    readonly property real pictureNatural: mainImage ? mainImage.sourceSize.height : 0
    readonly property bool bandMode: mainImage !== null && pictureWidth === 480 && pictureNatural === 378
    readonly property real maxBandScale: 0.8
    readonly property real bandScale: Math.max(0.2, Math.min(maxBandScale, (imageRoom - bandGap) / bandsNatural))
    readonly property real imageHeight: bandMode ? Math.round(bandsNatural * bandScale + bandGap)
                                      : pictureNatural > 0 ? Math.min(pictureNatural, imageRoom) : imageRoom
    readonly property real imageTopMargin: Math.max(0, Math.round((imageRoom - imageHeight) / 2))

    function attach(s) {
        screen = s
        for (var i = 0; i < s.children.length; i++) {
            var c = s.children[i]
            if (c === panel) continue
            if (!titleArea && ("titleText" in c)) titleArea = c
            else if (!mainButton && ("minimum_width" in c)) mainButton = c
            else if (!mainImage && ("fillMode" in c) && String(c.source).indexOf("btreceiver") >= 0) mainImage = c
            else if (!deviceLabel && ("elide" in c) && c.font && c.font.pixelSize === 32) deviceLabel = c
        }
    }

    // Move Sony's items only while shown, restore on hide
    property var saved: null
    function layoutSony() {
        if (!shown) { restoreSony(); return }
        if (!saved) saved = {
            titleHeight: titleArea ? titleArea.height : 0,
            fillMode: mainImage ? mainImage.fillMode : 0,
            opacity: mainImage ? mainImage.opacity : 1,
            imageMargin: mainImage ? mainImage.anchors.topMargin : 0,
            deviceMargin: deviceLabel ? deviceLabel.anchors.topMargin : 0,
            buttonMargin: mainButton ? mainButton.anchors.bottomMargin : 0
        }
        if (titleArea) titleArea.height = titleHeight
        if (mainImage) {
            mainImage.fillMode = Image.PreserveAspectFit
            mainImage.height = imageHeight
            mainImage.anchors.topMargin = imageTopMargin
            mainImage.opacity = bandMode ? 0 : saved.opacity
        }
        if (deviceLabel) deviceLabel.anchors.topMargin = 8
        if (mainButton) mainButton.anchors.bottomMargin = lowerHeight + 14
    }
    function restoreSony() {
        if (!saved) return
        var s = saved
        saved = null
        if (titleArea) titleArea.height = s.titleHeight
        if (mainImage) {
            var image = mainImage
            image.fillMode = s.fillMode
            image.opacity = s.opacity
            image.anchors.topMargin = s.imageMargin
            // Sony sets no size, so use the picture's own size
            image.width = Qt.binding(function () { return image.sourceSize.width })
            image.height = Qt.binding(function () { return image.sourceSize.height })
        }
        if (deviceLabel) deviceLabel.anchors.topMargin = s.deviceMargin
        if (mainButton) mainButton.anchors.bottomMargin = s.buttonMargin
    }
    onShownChanged: layoutSony()
    onImageHeightChanged: if (shown) layoutSony()
    onImageTopMarginChanged: if (shown) layoutSony()
    onBandModeChanged: if (shown) layoutSony()
    onLowerHeightChanged: if (shown) layoutSony()
    Component.onDestruction: restoreSony()

    Item {
        id: picture
        objectName: "patchmanBtReceiverPicture"
        visible: panel.shown && panel.bandMode
        x: 0
        y: panel.mainImage ? panel.mainImage.y : 0
        width: panel.width
        height: panel.imageHeight
        Repeater {
            model: 2
            Item {
                readonly property var band: panel.bands[index]
                y: index === 0 ? 0 : Math.round((panel.bands[0][1] - panel.bands[0][0]) * panel.bandScale + panel.bandGap)
                width: picture.width
                height: Math.round((band[1] - band[0]) * panel.bandScale)
                clip: true
                Image {
                    source: picture.visible && panel.mainImage ? panel.mainImage.source : ""
                    width: panel.pictureWidth * panel.bandScale
                    height: panel.pictureNatural * panel.bandScale
                    x: Math.round((parent.width - width) / 2)
                    y: -Math.round(parent.band[0] * panel.bandScale)
                    smooth: true
                }
            }
        }
    }

    ///////////////
    // Bridge IO //
    ///////////////

    // Play position (display only)
    readonly property int shownPosition: position

    function applyState(obj) {
        if (!obj || obj.version !== 1) return
        if (info.track !== obj.track || info.play !== obj.play) pendingPlay = -1
        // Position from when it was written to now
        var late = obj.play === 1 && obj.at > 0 ? Date.now() - obj.at : 0
        if (late > 0) obj.position = (Number(obj.position) || 0) + late
        info = obj
        readAt = Date.now()
        now = readAt
    }
    property var stateReader: null
    function readState() {
        // Qt 5.3 keeps every failed file:// request, so reuse one (a missing file may never answer)
        var xhr = stateReader || new XMLHttpRequest()
        stateReader = xhr
        xhr.onreadystatechange = function () {
            if (xhr.readyState !== XMLHttpRequest.DONE) return
            try { panel.applyState(JSON.parse(xhr.responseText)) } catch (error) {}
        }
        xhr.open("GET", stateUrl + "?r=" + Date.now())
        xhr.send()
    }
    // One command file at a time (btrx-cmd.0 .. .7)
    property var outbox: []
    property bool sending: false
    property int seq: 0
    readonly property bool bridgeAlive: readAt > 0 && now - readAt < 5000
    function send(command) {
        if (!bridgeAlive) return
        outbox.push(command)
        pump()
    }
    function pump() {
        if (sending || !outbox.length) return
        sending = true
        var command = outbox.shift()
        seq = (seq + 1) % 8
        var xhr = new XMLHttpRequest()
        xhr.onreadystatechange = function () {
            if (xhr.readyState !== XMLHttpRequest.DONE) return
            panel.sending = false
            panel.pump()
        }
        xhr.open("PUT", commandUrl + "." + seq)
        xhr.send(command + "\n")
    }
    function togglePlay() {
        var wasPlaying = playing
        pendingPlay = wasPlaying ? 2 : 1
        send(wasPlaying ? "pause" : "play")
    }
    Timer {
        interval: 1000
        repeat: true
        triggeredOnStart: true
        running: panel.connected && panel.visible && panel.screenLit
        onTriggered: {
            var t = Date.now()
            // If it stood still (screen off), then the last reading isn't old yet
            if (panel.readAt > 0 && t - panel.now > 3000) panel.readAt += t - panel.now
            panel.now = t
            panel.readState()
            // Ask the bridge to poll the play position while shown
            if (panel.bridgeAlive && panel.now - panel.lastWatch > 5000) {
                panel.lastWatch = panel.now
                panel.send("watch")
            }
        }
    }
    onConnectedChanged: if (!connected) { info = ({}); readAt = 0; pendingPlay = -1; lastWatch = 0 }

    function clock(ms) {
        var s = Math.floor(ms / 1000)
        var m = Math.floor(s / 60)
        s = s % 60
        if (m >= 60) return Math.floor(m / 60) + ":" + (m % 60 < 10 ? "0" : "") + (m % 60) + ":" + (s < 10 ? "0" : "") + s
        return m + ":" + (s < 10 ? "0" : "") + s
    }

    ////////////////////////////////
    // Lower part (phone's music) //
    ////////////////////////////////

    function styleSize(name, fallback) {
        return typeof viewstyle !== "undefined" && viewstyle.textsize && viewstyle.textsize[name] ? viewstyle.textsize[name] : fallback
    }
    function styleColor(name, fallback) {
        return typeof viewstyle !== "undefined" && viewstyle.textcolor && viewstyle.textcolor[name] ? viewstyle.textcolor[name] : fallback
    }
    readonly property int sizeL: styleSize("L", 26)
    readonly property int sizeM: styleSize("M", 24)
    readonly property int sizeS: styleSize("S", 22)
    readonly property int sizeSS: styleSize("SS", 20)
    readonly property color colorL1: styleColor("L1", "#ffffff")
    readonly property color colorL2: styleColor("L2", "#989898")
    property string themeDir: "file:/opt2/appresouce/"    // Walkman One's theme images
    property string sonyImages: "qrc:/"                   // Sony's own images (in the player)

    Item {
        id: lower
        objectName: "patchmanBtReceiverLower"
        visible: panel.shown
        x: 0
        y: panel.middle
        width: panel.width
        height: panel.lowerHeight
        // Designed for lowerContent, shrinks evenly if less
        readonly property real u: Math.min(1, (height - panel.bottomGap) / panel.lowerContent)

        Image {
            id: separator
            anchors { top: parent.top; left: parent.left }
            source: panel.sonyImages + "assets/images/separator_main.png"
        }
        Rectangle {
            anchors.top: parent.top
            width: parent.width
            height: 1
            visible: separator.status !== Image.Ready
            color: "#333333"
        }
        Text {
            id: title
            objectName: "patchmanBtReceiverTitle"
            anchors.horizontalCenter: parent.horizontalCenter
            y: 8 * lower.u
            width: 440
            height: 37
            horizontalAlignment: Text.AlignHCenter
            verticalAlignment: Text.AlignVCenter
            elide: Text.ElideRight
            text: (panel.trackTitle.length ? panel.trackTitle : PmText.t("No track information")) + pmLang()
            color: panel.trackTitle.length ? panel.colorL1 : panel.colorL2
            font.family: panel.fontFamily
            font.pixelSize: panel.trackTitle.length ? panel.sizeL : panel.sizeM
            font.weight: panel.trackTitle.length ? Font.Normal : Font.Light
        }
        Text {
            id: artist
            objectName: "patchmanBtReceiverArtist"
            anchors.horizontalCenter: parent.horizontalCenter
            anchors.top: title.bottom
            anchors.topMargin: 2 * lower.u
            width: 440
            height: 30
            horizontalAlignment: Text.AlignHCenter
            verticalAlignment: Text.AlignVCenter
            elide: Text.ElideRight
            text: [panel.info.artist, panel.info.album].filter(function (v) { return v }).join("  ·  ")
            color: panel.colorL2
            font.family: panel.fontFamily
            font.pixelSize: panel.sizeS
            font.weight: Font.Light
        }

        // Sony's seek bar
        Item {
            id: progress
            objectName: "patchmanBtReceiverProgress"
            visible: panel.length > 0
            x: 0
            y: 91 * lower.u
            width: parent.width
            height: 24 + 4 + 10
            Text {
                width: 75
                height: 24
                x: 40 - width / 2
                horizontalAlignment: Text.AlignHCenter
                verticalAlignment: Text.AlignVCenter
                text: panel.clock(panel.shownPosition)
                color: panel.colorL2
                font.family: panel.fontFamily
                font.pixelSize: panel.sizeM
                font.weight: Font.Light
            }
            Text {
                width: 75
                height: 24
                x: parent.width - 40 - width / 2
                horizontalAlignment: Text.AlignHCenter
                verticalAlignment: Text.AlignVCenter
                text: panel.clock(panel.length)
                color: panel.colorL2
                font.family: panel.fontFamily
                font.pixelSize: panel.sizeM
                font.weight: Font.Light
            }
            Item {
                id: groove
                x: 40
                y: 28
                width: parent.width - 80
                height: 10
                readonly property real done: panel.length ? width * Math.max(0, Math.min(panel.length, panel.shownPosition)) / panel.length : 0
                Image {
                    id: grooveBack
                    anchors.verticalCenter: parent.verticalCenter
                    width: parent.width
                    source: panel.sonyImages + "audio_play_track_seek_first" + ".png"
                    fillMode: Image.Stretch
                }
                Image {
                    anchors.verticalCenter: parent.verticalCenter
                    width: groove.done
                    height: grooveBack.height
                    visible: grooveBack.status === Image.Ready
                    source: panel.sonyImages + "audio_play_track_seek_complete" + ".png"
                    fillMode: Image.Stretch
                }
                Rectangle {
                    anchors.verticalCenter: parent.verticalCenter
                    width: parent.width
                    height: 4
                    radius: 2
                    visible: grooveBack.status !== Image.Ready
                    color: "#4d4d4d"
                    Rectangle { width: groove.done; height: parent.height; radius: 2; color: "white" }
                }
            }
        }

        Row {
            id: transport
            anchors.horizontalCenter: parent.horizontalCenter
            y: 139 * lower.u
            spacing: 10
            TransportButton {
                objectName: "patchmanBtReceiverPrev"
                size: 100 * lower.u
                glyph: "prev"
                normalSource: panel.themeDir + "btn_audio_previous_track_normal.png"
                pressedSource: panel.themeDir + "btn_audio_previous_track_pressed.png"
                onTapped: panel.send("prev")
            }
            TransportButton {
                objectName: "patchmanBtReceiverPlay"
                size: 100 * lower.u
                glyph: panel.playing ? "pause" : "play"
                normalSource: panel.themeDir + (panel.playing ? "btn_audio_pause_normal.png" : "btn_audio_play_normal.png")
                pressedSource: panel.themeDir + (panel.playing ? "btn_audio_pause_pressed.png" : "btn_audio_play_pressed.png")
                onTapped: panel.togglePlay()
            }
            TransportButton {
                objectName: "patchmanBtReceiverNext"
                size: 100 * lower.u
                glyph: "next"
                normalSource: panel.themeDir + "btn_audio_next_track_normal.png"
                pressedSource: panel.themeDir + "btn_audio_next_track_pressed.png"
                onTapped: panel.send("next")
            }
        }

        // Sony's volume dialog row
        Row {
            id: volumeRow
            objectName: "patchmanBtReceiverVolume"
            anchors.horizontalCenter: parent.horizontalCenter
            y: 240 * lower.u
            height: 76 * lower.u
            TransportButton {
                objectName: "patchmanBtReceiverVolDown"
                size: parent.height
                glyph: "minus"
                normalSource: panel.sonyImages + "btn_popup_volume_ctrl_volume_down_normal.png"
                pressedSource: panel.sonyImages + "btn_popup_volume_ctrl_volume_down_pressed.png"
                onTapped: panel.send("voldown")
            }
            Item {
                width: 180
                height: parent.height
                // If the phone never reports its volume, then only the label shows
                Text {
                    objectName: "patchmanBtReceiverVolumeLabel"
                    anchors.horizontalCenter: parent.horizontalCenter
                    anchors.verticalCenter: parent.verticalCenter
                    anchors.verticalCenterOffset: bar.visible ? -10 : 0
                    text: PmText.t("Phone volume") + pmLang()
                    color: panel.colorL1
                    font.family: panel.fontFamily
                    font.pixelSize: panel.sizeSS
                }
                Item {
                    id: bar
                    objectName: "patchmanBtReceiverVolumeBar"
                    visible: panel.volume >= 0
                    anchors.horizontalCenter: parent.horizontalCenter
                    anchors.verticalCenter: parent.verticalCenter
                    anchors.verticalCenterOffset: 14
                    width: 160
                    height: 10
                    Image {
                        id: volumeBack
                        anchors.verticalCenter: parent.verticalCenter
                        width: parent.width
                        source: panel.sonyImages + "audio_play_track_seek_first.png"
                        fillMode: Image.Stretch
                    }
                    Image {
                        anchors.verticalCenter: parent.verticalCenter
                        width: level.width
                        height: volumeBack.height
                        visible: volumeBack.status === Image.Ready
                        source: panel.sonyImages + "audio_play_track_seek_complete.png"
                        fillMode: Image.Stretch
                    }
                    Rectangle {
                        anchors.verticalCenter: parent.verticalCenter
                        width: parent.width
                        height: 4
                        radius: 2
                        visible: volumeBack.status !== Image.Ready
                        color: "#4d4d4d"
                    }
                    Rectangle {
                        id: level
                        objectName: "patchmanBtReceiverVolumeLevel"
                        anchors.verticalCenter: parent.verticalCenter
                        width: panel.volume >= 0 ? parent.width * panel.volume / 127 : 0
                        height: 4
                        radius: 2
                        visible: volumeBack.status !== Image.Ready
                        color: "white"
                    }
                }
            }
            TransportButton {
                objectName: "patchmanBtReceiverVolUp"
                size: parent.height
                glyph: "plus"
                normalSource: panel.sonyImages + "btn_popup_volume_ctrl_volume_up_normal.png"
                pressedSource: panel.sonyImages + "btn_popup_volume_ctrl_volume_up_pressed.png"
                onTapped: panel.send("volup")
            }
        }
    }
}
