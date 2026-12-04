import QtQuick 2.3
import "file:///system/vendor/sony-peq/ui/cassette/Tapes.js" as Tapes
import "file:///system/vendor/sony-peq/ui/net" as Net

// Nextman r45: v1.5.1's cassette screen (shown while HOLD is on, over everything; the main window's
// cassetteLoader, with playerWindow and metadataSource bound), with Wampy's tape for each format
// (owner's request): the song's format picks a tape and reels (Tapes.classify, the choices in
// cassetteSettings: CassettePreferences.qml, Settings > Cassette Screen), and the title and artist go
// where that tape's label has them. The format comes from Sony's status bar text (the window header's
// soundQualityText, as the top bar shows it) or, when it has none, the player screen's (meta_data's
// sound_quality_string, as under its cover art); a song with no format yet keeps the tape it has.
// While the network player has the output (YouTube Music or DLNA: netplayd's owner "net", playing,
// loading or paused), its song is shown instead: its title, artist, format and play state, read from
// netplayd's state.json while the cassette shows and the screen is on (ui/net/NetState.qml).
// r45 (owner's report: the cassette flashed when a button HOLD locks was pressed): a key HOLD blocks
// makes Sony blink its status bar's HOLD icon for 2 s; on the Walkman (2026-12-03) the icon's slot
// then has an empty image for about half a second at a time, keeping its width (58), and with HOLD
// off it says undefined. The cassette took each empty frame for HOLD off and hid itself, showing
// Sony's screen (with its "Touch panel disabled" message) in flashes. An empty frame of the slot
// that had the HOLD icon now keeps the cassette, which shows Sony's own HOLD mark (the status bar's
// stat_notify_hold_on.png; owner: Sony's look, blinking on and off without fading, as Sony's does)
// at the tape's top-left corner instead (holdBlocked, blinkOn). HOLD is off once the slot says anything
// else, is gone, or stays empty longer than a blink's frame (holdGap).
Rectangle {
    id: tape
    color: "black"
    property var playerWindow: null
    property var metadataSource: null
    property var trackMetadata: metadataSource && metadataSource.meta_data ? metadataSource.meta_data : ({})
    readonly property var prefs: typeof cassetteSettings !== "undefined" ? cassetteSettings : null
    // r45: the network player's song while it has the output (as the top bar's RightCluster decides)
    readonly property bool netOwns: net.owner === "net" && net.active
    property string sonyTitle: trackMetadata.play_title || (supported && playerWindow.basicPlayerControls["playTitle"]) || ""
    property string trackTitle: netOwns ? net.title : sonyTitle
    property string trackArtist: netOwns ? net.artist : (trackMetadata.artist_name || "")
    // The song's format text: Sony's status bar text first (the window header's soundQualityText, what
    // the top bar shows and v1.5.1's AudioPath reads). On the Walkman the player screen's meta_data had
    // no sound_quality_string away from the player screen (2026-12-03: empty while the bar showed
    // "AIFF 48 kHz / 16 bit"), and a cached screen can hold another song's; its text only when the bar has none.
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
    // r45: the format of the song (Tapes.FORMATS), kept while none is known; its tape and reels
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
        // (only while it can be seen: no reads with the screen off)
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
            holdBlocked = true                 // Sony's blink: a key HOLD blocks
            badgeTime.restart()
            if (!holdGap.running) holdGap.start()
        } else {
            holdGap.stop()
            nativeHold = false
            holdBlocked = false
        }
        diagnostic.restart()
    }
    // an empty HOLD icon for longer than a blink's frame (about half a second): HOLD is off
    Timer { id: holdGap; interval: 1200; onTriggered: { tape.nativeHold = false; tape.holdBlocked = false; tape.scanHold() } }
    // the mark until a little after Sony's last empty frame (Sony blinks for 2 s after the key)
    Timer { id: badgeTime; interval: 900; onTriggered: tape.holdBlocked = false }
    // on and off as Sony's blink (about 0.45 s each on the Walkman)
    Timer { id: blink; interval: 450; repeat: true; running: tape.holdBlocked; onTriggered: tape.blinkOn = !tape.blinkOn }
    function saveDiagnostic() {
        var entries = []
        for (var i = 0; i < icons.count; i++) {
            var icon = icons.itemAt(i)
            if (icon) entries.push({image:icon.iconName,width:icon.iconWidth})
        }
        var xhr = new XMLHttpRequest()
        xhr.open("PUT", diagnosticRoot + "cassette-component.json")
        xhr.send(JSON.stringify({version:11,stage:"component",supported:supported,hold:holdActive,holdBlocked:holdBlocked,holdSlot:holdSlot,playing:playing,screenOn:screenOn,visible:visible,width:width,height:height,title:displayTitle,artist:displayArtist,net:netOwns,quality:qualityText,headerQuality:headerQuality,screenQuality:screenQuality,format:format,tape:tapeInfo.key,reels:reelInfo.key,metadataSource:String(metadataSource),icons:entries}))
    }
    Timer { id: diagnostic; interval:50; onTriggered:tape.saveDiagnostic() }
    // r48 (owner, 2026-12-05, after a hang and restart: the cassette made a new request for every
    // backlight read): one request object for every read, opened again each time, as NetState's
    // readers (r42: Qt 5.3 keeps every XMLHttpRequest whose read fails, for good). `readers`: request
    // objects made (tests)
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
    // Check the backlight only while HOLD is active. This also detects wakeup
    // when Sony leaves the application/window marked visible during screen-off.
    // r48: every second with the screen on (only to stop the reels once it goes off) and every half
    // second with it off (the reels move within half a second of waking); they were 0.5 and 0.15 s,
    // seven reads a second all the while the Walkman played in a pocket with HOLD on
    Timer { objectName: "cassetteDisplayPoll"; interval: tape.screenOn ? 1000 : 500; repeat: true; running: tape.visible; onTriggered: tape.readBrightness() }
    Item {
        width: 800; height: 480
        anchors.centerIn: parent
        rotation: 90
        scale: Math.min(tape.width / 480, tape.height / 800)
        // r45: the tape and its reels (5.4 MB decoded, as much again on the GPU) only while the
        // cassette shows: they were held all the time, HOLD off too (Sony's app memory, owner's report)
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
            // Keep one static, <= 2048-pixel texture. Avoid AnimatedSprite's
            // texture/shader lifecycle on Sony's old Qt / GPU driver.
            Image {
                objectName: "cassetteAtlasTexture"
                source: tape.visible ? "assets/" + tape.reelInfo.file : ""
                cache: false
                // 264x58 pixels per frame, with 2-pixel extruded edge padding.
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
        // r45: a key HOLD blocks (Sony's blink): Sony's HOLD mark at the tape's top-left, blinking
        Image {
            objectName: "cassetteHoldBadge"
            x: 18; y: 14
            source: "qrc:/assets/images/stat_notify_hold_on.png"
            visible: tape.holdBlocked && tape.blinkOn
        }
    }
    MouseArea { anchors.fill: parent }
}
