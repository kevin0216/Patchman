import QtQuick 2.3
import "file:///system/vendor/sony-peq/ui/cassette/Tapes.js" as Tapes
import "file:///system/vendor/sony-peq/ui/net" as Net
import "file:///system/vendor/sony-peq/ui/topbar/BatteryHistory.js" as BatteryHistory

// Cassette screen shown while HOLD is on
Rectangle {
    id: tape
    color: "black"
    property var playerWindow: null
    property var metadataSource: null
    property var trackMetadata: metadataSource && metadataSource.meta_data ? metadataSource.meta_data : ({})
    readonly property var prefs: typeof cassetteSettings !== "undefined" ? cassetteSettings : null
    // Network player's song while it owns the output
    readonly property bool netOwns: net.owner === "net" && net.active
    property string sonyTitle: trackMetadata.play_title || (supported && playerWindow.basicPlayerControls["playTitle"]) || ""
    property string trackTitle: netOwns ? net.title : sonyTitle
    property string trackArtist: netOwns ? net.artist : (trackMetadata.artist_name || "")
    // Format text: Sony's status bar first
    readonly property var header: playerWindow && playerWindow.headerArea ? playerWindow.headerArea : null
    readonly property string headerQuality: header && header.soundQualityText ? String(header.soundQualityText) : ""
    readonly property string screenQuality: String(trackMetadata.sound_quality_string || "")
    readonly property string qualityText: netOwns ? net.format : (headerQuality || screenQuality)
    property string displayTitle: trackTitle.toUpperCase()
    property string displayArtist: trackArtist.toUpperCase()
    property string fontFamily: typeof viewstyle !== "undefined" ? viewstyle.font_family : ""
    property bool nativeHold: false
    property int holdSlot: -1
    property bool holdBlocked: false
    property bool blinkOn: true
    onHoldBlockedChanged: { blinkOn = true; if (holdBlocked) blink.restart() }
    property bool screenOn: false
    property bool readPending: false
    property bool brightnessWarned: false
    property string brightnessUrl: "file:///sys/class/leds/lcd-backlight/brightness"
    property string diagnosticRoot: "file:///data/sony-peq/runtime/"
    property var statusModel: playerWindow && playerWindow.headerArea ? playerWindow.headerArea["stateIconList"] : null
    property bool supported: !!(playerWindow && playerWindow.basicPlayerControls)
    property bool holdActive: nativeHold
    property bool playing: netOwns ? net.playing : !!(supported && playerWindow.basicPlayerControls["playState"])
    property bool displayAwake: screenOn
    property bool animating: visible && displayAwake && playing
    // song format (Tapes.FORMATS), kept while none is known
    property string format: Tapes.FIRST
    readonly property var skin: {
        var v = prefs ? prefs.skinsVersion : 0
        return prefs ? prefs.skinFor(format) : Tapes.defaults()[format]
    }
    readonly property var tapeInfo: Tapes.tape(skin ? skin.tape : "")
    readonly property var reelInfo: Tapes.reel(skin ? skin.reel : "")
    function classify() {
        var f = Tapes.classify(qualityText)
        if (f.length) format = f
    }
    onQualityTextChanged: { classify(); diagnostic.restart() }
    visible: supported && holdActive
    onVisibleChanged: { if (visible) readBrightness() }

    Net.NetState {
        id: net
        // read only while visible (no reads with the screen off)
        polling: tape.visible && tape.displayAwake
    }

    function scanHold() {
        var found = -1
        for (var i = 0; i < icons.count; i++) {
            var icon = icons.itemAt(i)
            if (icon && icon.iconName.indexOf("hold") >= 0 && icon.iconWidth > 0) found = i
        }
        var slot = holdSlot >= 0 && holdSlot < icons.count ? icons.itemAt(holdSlot) : null
        if (found >= 0) {
            holdSlot = found
            holdGap.stop()
            nativeHold = true
        } else if (nativeHold && slot && slot.iconName === "" && slot.iconWidth > 0) {
            holdBlocked = true                 // Sony's blink: a key blocked by HOLD
            badgeTime.restart()
            if (!holdGap.running) holdGap.start()
        } else {
            holdGap.stop()
            nativeHold = false
            holdBlocked = false
        }
        diagnostic.restart()
    }
    // HOLD icon empty longer than a blink frame (~0.5 s), so HOLD is off
    Timer { id: holdGap; interval: 1200; onTriggered: { tape.nativeHold = false; tape.holdBlocked = false; tape.scanHold() } }
    // Keep the mark a little after Sony's last empty frame
    Timer { id: badgeTime; interval: 900; onTriggered: tape.holdBlocked = false }
    // blink on and off like Sony (~0.45 s each)
    Timer { id: blink; interval: 450; repeat: true; running: tape.holdBlocked; onTriggered: tape.blinkOn = !tape.blinkOn }
    // only while debugging (flag read by the top bar)
    property bool debugging: false          // tests
    property string savedDiagnostic: ""
    function saveDiagnostic() {
        if (!debugging && BatteryHistory.io.debug !== 1) return
        var entries = []
        for (var i = 0; i < icons.count; i++) {
            var icon = icons.itemAt(i)
            if (icon) entries.push({image:icon.iconName,width:icon.iconWidth})
        }
        var text = diagnosticText(entries)
        if (text === savedDiagnostic) return
        savedDiagnostic = text
        var xhr = new XMLHttpRequest()
        xhr.open("PUT", diagnosticRoot + "cassette-component.json")
        xhr.send(text)
    }
    function diagnosticText(entries) {
        return JSON.stringify({version:11,stage:"component",supported:supported,hold:holdActive,holdBlocked:holdBlocked,holdSlot:holdSlot,playing:playing,screenOn:screenOn,visible:visible,width:width,height:height,title:displayTitle,artist:displayArtist,net:netOwns,quality:qualityText,headerQuality:headerQuality,screenQuality:screenQuality,format:format,tape:tapeInfo.key,reels:reelInfo.key,metadataSource:String(metadataSource),icons:entries})
    }
    Timer { id: diagnostic; interval:50; onTriggered:tape.saveDiagnostic() }
    // Qt 5.3 keeps every failed request, so reuse one
    property var brightnessReader: null
    property int readers: 0
    function readBrightness() {
        if (readPending || !visible) return
        readPending = true
        if (!brightnessReader) { readers++; brightnessReader = new XMLHttpRequest() }
        var xhr = brightnessReader
        xhr.onreadystatechange = function() {
            if (xhr.readyState !== XMLHttpRequest.DONE) return
            tape.readPending = false
            var value = xhr.responseText.replace(/^\s+|\s+$/g, "")
            if (!/^\d+$/.test(value)) {
                tape.screenOn = false
                if (!tape.brightnessWarned) console.log("sony-cassette: brightness unavailable")
                tape.brightnessWarned = true
                return
            }
            tape.screenOn = Number(value) > 0
            tape.brightnessWarned = false
        }
        xhr.open("GET", brightnessUrl + "?r=" + Date.now())
        xhr.send()
    }
    onHoldActiveChanged: { console.log("sony-cassette: hold=" + holdActive); diagnostic.restart() }
    onPlayingChanged: { console.log("sony-cassette: playing=" + playing); diagnostic.restart() }
    onDisplayAwakeChanged: { console.log("sony-cassette: display=" + displayAwake); diagnostic.restart() }
    onSupportedChanged: { console.log("sony-cassette: supported=" + supported); diagnostic.restart() }
    onTrackTitleChanged: diagnostic.restart()
    onTrackArtistChanged: diagnostic.restart()
    onTapeInfoChanged: diagnostic.restart()
    onNetOwnsChanged: diagnostic.restart()
    Component.onCompleted: { classify(); console.log("sony-cassette: native overlay loaded; supported=" + supported); diagnostic.restart() }
    Timer { id: scan; interval: 0; onTriggered: tape.scanHold() }
    Item {
        visible: false
        Repeater {
            id: icons
            model: tape.statusModel
            onItemAdded: scan.restart()
            onItemRemoved: scan.restart()
            delegate: Item {
                property string iconName: String(ParamAnimationImageRole)
                property int iconWidth: ParamIntFrameSize
                onIconNameChanged: scan.restart()
                onIconWidthChanged: scan.restart()
            }
        }
    }
    // Backlight checked only while HOLD is on
    Timer { objectName: "cassetteDisplayPoll"; interval: tape.screenOn ? 1000 : 500; repeat: true; running: tape.visible; onTriggered: tape.readBrightness() }
    Item {
        width: 800; height: 480
        anchors.centerIn: parent
        rotation: 90
        scale: Math.min(tape.width / 480, tape.height / 800)
        // tape and reels (5.4 MB decoded) loaded only while shown
        Image { objectName: "cassetteTape"; anchors.fill: parent; cache: false; source: tape.visible ? "assets/" + tape.tapeInfo.file : "" }
        Text {
            objectName: "cassetteTitle"
            x: tape.tapeInfo.title[0]; y: tape.tapeInfo.title[1]; width: tape.tapeInfo.width; height: 30
            text: tape.displayTitle; color: "black"
            font.family: tape.fontFamily; font.pixelSize: 24
            elide: Text.ElideRight; textFormat: Text.PlainText
        }
        Text {
            objectName: "cassetteArtist"
            visible: !!tape.tapeInfo.artist
            x: visible ? tape.tapeInfo.artist[0] : 0; y: visible ? tape.tapeInfo.artist[1] : 0
            width: tape.tapeInfo.width; height: 28
            text: tape.displayArtist; color: "black"
            font.family: tape.fontFamily; font.pixelSize: 22
            elide: Text.ElideRight; textFormat: Text.PlainText
        }
        Item {
            id: reels
            objectName: "cassetteReels"
            x: tape.tapeInfo.reels[0]; y: tape.tapeInfo.reels[1]; width: 528; height: 116
            clip: true
            property int frame: 0
            property bool running: tape.visible && tape.displayAwake
            property bool paused: !tape.playing
            // One static texture, never AnimatedSprite (unsafe on Sony's GPU)
            Image {
                objectName: "cassetteAtlasTexture"
                source: tape.visible ? "assets/" + tape.reelInfo.file : ""
                cache: false
                // frame 264x58 px, with 2 px edge padding
                x: -((reels.frame % 4) * 268 + 2) * 2
                y: -(Math.floor(reels.frame / 4) * 62 + 2) * 2
                width: 2144; height: 1860
                asynchronous: false
                smooth: true
            }
            Timer {
                interval: 55; repeat: true
                running: reels.running && !reels.paused
                onTriggered: reels.frame = (reels.frame + 1) % 57
            }
        }
        // HOLD mark at the tape's top-left, blinking when a key is blocked
        Image {
            objectName: "cassetteHoldBadge"
            x: 18; y: 14
            source: "qrc:/assets/images/stat_notify_hold_on.png"
            visible: tape.holdBlocked && tape.blinkOn
        }
    }
    MouseArea { anchors.fill: parent }
}
