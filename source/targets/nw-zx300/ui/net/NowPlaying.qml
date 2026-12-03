import QtQuick 2.3
import "qrc:/components"
import "qrc:/parts"
import "../btrx"
import "NetText.js" as Tn
import "Swipe.js" as Swipe
import "../common/OptionMarks.js" as Marks

// NW-ZX300 port r16: what the network player plays, laid out as Sony's Now Playing
// (sid_0201_player/MusicPlayerDefault.qml and PlayerMetaDataArea.qml): the artwork, the title,
// artist and album, Sony's seek bar images and the theme's transport buttons (as the Bluetooth
// receiver page draws them), and the stream's format. Drawn over its page; Back closes it.
// r24: Add to favorites and Up next (the queue, with Autoplay) for YouTube Music.
// r33: shuffle and repeat; the controls answer a tap at once (NetState.patch).
// r39: swipe right for Up next (from the left), left for Favorites (from the right), as on Sony's
// player screen; the buttons stay.
// r41: Options ▸ Change Playback Screen, as on Sony's player: Standard (the artwork), Spectrum
// Analyzer (Sony's own, in the artwork's place: SpectrumView.qml) or Digital Peak Meter (above a
// smaller artwork: DigitalMeter.qml); netplayd keeps the choice.
// r45 (owner: "adding lyrics function for YouTube Music player UI (add Lyrics button between add to
// favorite and Up Next)"): Lyrics between them (LyricsView.qml, in from the left as Up next).
// r45 (owner: "Open lyrics page, it should have transition that make song info slide to top with
// layout ([album photo] song name [play button]), and bottom will be lyrics, back will reverse the
// transition"): Lyrics no longer slides in over the page; the page turns into it. `lp` goes from 0
// (Now Playing) to 1 (Lyrics) in 380 ms and back on Back: the artwork shrinks into the top left
// corner (72 px), the play button flies to the top right, the title and artist slide up and fade
// as the header's (the song's title and artist beside the artwork) fade in, the seek bar and the
// other buttons fade and sink, and the lyrics rise into the rest of the screen. The level meter and
// the spectrum analyzer are gone during the slide (they cost frames on the Walkman). A tap on the
// header's artwork or words goes back too. (owner: "if lyrics is not available for this song,
// disable the lyrics button, if lyrics UI is active, then close it up"): netplayd says whether the
// song has lyrics (state.json lyricsNow, looked up as each song plays); Lyrics is Sony's disabled
// button for one without, and Lyrics closes when the song playing turns out to have none.
Rectangle {
    id: np
    objectName: "patchmanNetNowPlaying"
    property var net: null
    property string themeDir: "file:/opt2/appresouce/"
    property bool dragging: false
    property real dragPosition: 0
    // r25: after a seek, the bar stays where it was let go until playback gets there (the seek
    // waits for the stream from there; the bar sprang back for a second or two)
    property real seekTarget: -1
    readonly property real shownPosition: dragging ? dragPosition : seekTarget >= 0 ? seekTarget : (net ? net.pos : 0)
    readonly property real reportedPosition: net ? net.pos : 0
    onReportedPositionChanged: if (seekTarget >= 0 && Math.abs(reportedPosition - seekTarget) < 1.5) seekTarget = -1
    Timer { id: seekHold; interval: 5000; onTriggered: np.seekTarget = -1 }
    readonly property real length: net ? net.dur : 0
    color: viewstyle.bgcolor.D1
    // r25: drag the page down to dismiss it, as in YouTube Music's app (it follows the finger; let
    // go past a fifth of its height, or flick down, and it goes)
    signal dismissed()
    property real pull: 0
    transform: Translate { y: np.pull }
    onVisibleChanged: if (!visible) pull = 0
    NumberAnimation { id: pullBack; target: np; property: "pull"; to: 0; duration: 180; easing.type: Easing.OutCubic }
    NumberAnimation {
        id: pullAway
        target: np; property: "pull"; to: np.height; duration: 160; easing.type: Easing.InQuad
        onStopped: np.dismissed()
    }
    // r39: a sideways swipe brings in the panels beside it, as on Sony's player screen: to the right,
    // Up next from the left; to the left, Favorites from the right (YouTube Music only). Swipe.js
    // decides which way the drag goes and whether it was a swipe; down still dismisses the page.
    signal browse(string id, string title)
    signal rowOptions(var page, int si, int ii)   // r39: a Favorites row's context button
    // r39: Sony's sound settings: from the player options, or Now Playing dragged up as Sony's player
    // screen is (NetHome moves Sony's screens with the finger: soundDrag, how far up; soundDragEnd,
    // how far and how fast up, px/ms, when let go)
    signal soundSettings()
    signal soundDrag(real lift)
    signal soundDragEnd(real lift, real speed)
    function refreshFavorites() { favorites.refresh() }
    // r43: the network changed (MusicPanel.networkChanged): Up next and Favorites read again if open
    function refreshLists() {
        if (queue.open) queue.refresh()
        if (favorites.open) favorites.refresh()
        lyrics.retry()   // r45: asked again if YouTube had not answered
    }
    // r45 (owner: the lyrics layout): 0 Now Playing, 1 Lyrics; the header's places
    property real lp: lyrics.open ? 1 : 0
    Behavior on lp { NumberAnimation { duration: 380; easing.type: Easing.InOutCubic } }
    readonly property real headHeight: 104
    readonly property real headArt: 72
    function mix(a, b) { return a + (b - a) * lp }
    // (what fades out fades in the first part of the slide, what fades in in the last)
    readonly property real fadeOut: Math.max(0, 1 - lp * 1.6)
    readonly property real fadeIn: Math.max(0, lp * 1.6 - 0.6)
    // r45 (owner: "when lyrics animation played, stop spectrum or digital meter when transitioning"):
    // the level meter and the spectrum analyzer go at once as Lyrics starts opening (nothing of
    // theirs read or drawn during the slide), and fade back in (150 ms) once Now Playing is back
    readonly property bool instruments: lp === 0
    // r45 (owner): whether the song has lyrics; Lyrics closes when it turns out to have none
    readonly property bool lyricsAvailable: (!net || net.lyricsNow !== "no") && !lyrics.none
    onLyricsAvailableChanged: if (!lyricsAvailable && lyrics.open) lyrics.open = false
    MouseArea {
        id: dragArea
        objectName: "patchmanNetNowPlayingDrag"
        anchors.fill: parent
        enabled: np.lp === 0   // r45: not with Lyrics
        property real x0: 0
        property real y0: 0
        property real lastY: 0
        property real lastT: 0
        property real speed: 0     // px per ms, down positive (the pull)
        property var track: []     // recent sideways positions (Swipe.js)
        property int axis: 0       // 0 not yet known, 1 sideways, 2 up or down
        property bool lifting: false   // dragged up (sound settings) rather than down (dismiss)
        function sideways(dx) {
            queue.peek = Math.max(0, dx)
            favorites.peek = Math.max(0, -dx)
        }
        // r39: the finger on the screen, not on the page: the page moves with the pull, and measured
        // on the page each move of it moved the finger back (the page shook as it was pulled)
        function onScreen(mouse) { return mapToItem(null, mouse.x, mouse.y) }
        onPressed: {
            var p = onScreen(mouse)
            x0 = p.x; y0 = p.y; lastY = p.y; lastT = Date.now(); speed = 0; axis = 0
            track = Swipe.add([], p.x)
            pullBack.stop(); pullAway.stop()
        }
        onPositionChanged: {
            var p = onScreen(mouse)
            var dx = p.x - x0, dy = p.y - y0
            if (axis === 0) {
                axis = Swipe.lock(dx, dy)
                if (axis === 1 && !np.youtube) axis = 2   // nothing beside it (DLNA): only the pull
                if (axis === 1) { queue.tracking = true; favorites.tracking = true }
            }
            var now = Date.now()
            if (axis === 1) {
                track = Swipe.add(track, p.x)
                sideways(dx)
            } else if (axis === 2) {
                if (now > lastT) speed = (p.y - lastY) / (now - lastT)
                if (dy < -Swipe.LOCK) lifting = true
                np.pull = lifting ? 0 : Math.max(0, dy)
                if (lifting) np.soundDrag(Math.max(0, -dy))
            }
            lastY = p.y
            lastT = now
        }
        onReleased: {
            var p = onScreen(mouse)
            if (axis === 1) {
                var dir = Swipe.decide(p.x - x0, Swipe.speed(Swipe.add(track, p.x)), np.width)
                queue.tracking = false
                favorites.tracking = false
                sideways(0)
                if (dir > 0) queue.open = true
                else if (dir < 0) favorites.open = true
            } else if (lifting) {
                np.soundDragEnd(Math.max(0, y0 - p.y), -speed)
            } else if (np.pull > np.height / 5 || (np.pull > 30 && speed > 0.8)) pullAway.restart()
            else pullBack.restart()
            axis = 0
            lifting = false
        }
        onCanceled: {
            if (lifting) np.soundDragEnd(0, 0)
            lifting = false
            queue.tracking = false
            favorites.tracking = false
            sideways(0)
            axis = 0
            pullBack.restart()
        }
    }
    readonly property bool youtube: !!net && net.src === "yt"
    // Back: the player options, Up next, Lyrics (r45) or Favorites first, then Now Playing (false
    // while something of its own was closed)
    function back() {
        if (playerOptions.open) { playerOptions.close(); return false }
        if (queue.open) { queue.open = false; return false }
        if (lyrics.open) { lyrics.open = false; return false }
        if (favorites.open) { favorites.open = false; return false }
        return true
    }

    // r41: the room the artwork has: from its top down to the buttons at the bottom (less 8 px),
    // less the lines, the seek bar, the transport buttons and a playback error under it. Sony's player
    // screen keeps room for three lines; r40 kept the artwork's size, and the album's line (a third
    // line) pushed the seek bar and the transport buttons down onto Add to favorites and Up next.
    readonly property real jacketRoom: (actions.visible ? actions.y : height) - 8
        - (jacketSlot.y + meta.anchors.topMargin + meta.height + seek.anchors.topMargin + seek.height + transport.anchors.topMargin + transport.height
           + (message.visible ? message.anchors.topMargin + message.height : 0))
    // r41: what shows in the artwork's place (Options ▸ Change Playback Screen)
    readonly property string display: net ? net.display : "cover"
    readonly property bool meterShown: display === "meter"
    readonly property bool spectrumShown: display === "spectrum"
    // the artwork's place on Now Playing (r45: the artwork leaves it for Lyrics' header)
    Item {
        id: jacketSlot
        // r39: bigger (300 before), as the format line under the buttons is gone; with the level
        // meter above it, smaller by the meter's height (what is under it stays where it is)
        // r41: no bigger than its room: with the album's line it is 300 (222 under the meter), and
        // the seek bar and the buttons stay where they are with one, two or three lines
        // r41: with the spectrum analyzer, its place from the top (338 high where the artwork is 330
        // from 8 px down): the lines under it stay where they are
        width: np.spectrumShown ? np.width : Math.max(120, Math.min(np.meterShown ? 252 : 330, np.jacketRoom))
        height: np.spectrumShown ? Math.max(120, Math.min(338, np.jacketRoom)) : width
        anchors.horizontalCenter: parent.horizontalCenter
        y: np.meterShown ? 86 : np.spectrumShown ? 0 : 8
    }
    Item {
        id: jacket
        objectName: "patchmanNetNowJacket"
        // r45: from its place to Lyrics' header (with the spectrum analyzer in its place, it only
        // fades in there); above the lyrics as they rise
        readonly property bool fromSlot: !np.spectrumShown
        x: fromSlot ? np.mix(jacketSlot.x, 20) : 20
        y: fromSlot ? np.mix(jacketSlot.y, (np.headHeight - np.headArt) / 2) : (np.headHeight - np.headArt) / 2
        width: fromSlot ? np.mix(jacketSlot.width, np.headArt) : np.headArt
        height: fromSlot ? np.mix(jacketSlot.height, np.headArt) : np.headArt
        z: np.lp > 0 ? 6 : 0
        opacity: fromSlot ? 1 : np.lp
        visible: fromSlot || np.lp > 0
        Image {
            anchors.fill: parent
            source: "qrc:/ic_audio_play_substitute_jacket_picture.png"
            visible: cover.status !== Image.Ready
            fillMode: Image.PreserveAspectFit
        }
        Image {
            id: cover
            anchors.fill: parent
            source: np.net ? np.net.art : ""
            fillMode: Image.PreserveAspectCrop
            asynchronous: true
            smooth: true
            clip: true
            // r42: decoded at the size shown (its height: art is square, a video's thumbnail wide and
            // cropped to a square), not at the file's: a 1280 x 720 thumbnail was 3.6 MB decoded,
            // and Sony's app decoded each song's cover just as netplayd started the next song's solve
            sourceSize.height: 340
        }
    }
    // r39: the digital level meter, a player option (Options ▸ Digital level meter)
    DigitalMeter {
        y: 8
        net: np.net
        visible: !!np.net && np.meterShown && np.instruments
        opacity: np.instruments ? 1 : 0
        Behavior on opacity { enabled: !lyrics.open; NumberAnimation { duration: 150 } }   // (only back)
    }
    // r41: Sony's spectrum analyzer in the artwork's place
    SpectrumView {
        id: spectrum
        x: 0
        y: jacketSlot.y
        room: jacketSlot.height
        net: np.net
        visible: !!np.net && np.spectrumShown && np.instruments
        opacity: np.instruments ? 1 : 0
        Behavior on opacity { enabled: !lyrics.open; NumberAnimation { duration: 150 } }   // (only back)
        frozen: np.moving
    }
    // r41: something here moving or over the spectrum: Up next or Favorites (coming, over it, going;
    // r45: Lyrics too), a finger dragging Now Playing (down, up or sideways) and its slide back or away, Now Playing
    // sliding in or out, the page disabled (its picture in Sony's grid, its fade to Sony's player).
    // The spectrum stays still meanwhile (drawn on every frame of a slide it made the slides stutter).
    readonly property bool moving: queue.visible || favorites.visible || lp > 0 || dragArea.axis !== 0 || pull !== 0
                                   || pullBack.running || pullAway.running || y !== 0 || !enabled
    // r39: the title in Sony's largest size, the artist and the album on lines of their own (as
    // Sony's player screen has them)
    Column {
        id: meta
        anchors.top: jacketSlot.bottom
        anchors.topMargin: 8
        x: 20
        width: 440
        // r45: up towards Lyrics' header, fading
        visible: np.lp < 1
        opacity: np.fadeOut
        transform: Translate { y: np.lp * (np.headHeight / 2 - meta.y) }
        SCmnLabel {
            objectName: "patchmanNetNowTitle"
            width: parent.width
            height: 46
            horizontalAlignment: Text.AlignHCenter
            verticalAlignment: Text.AlignVCenter
            elide: Text.ElideRight
            text: (np.net ? (np.net.title || (np.net.st === "loading" ? Tn.t("Loading…") : "")) : "") + viewstyle.empty_string
            color: viewstyle.textcolor.L1
            font.pixelSize: viewstyle.textsize.LL || (viewstyle.textsize.L + 6)
            font.weight: Font.Light
        }
        SCmnLabel {
            objectName: "patchmanNetNowArtist"
            width: parent.width
            height: 36
            horizontalAlignment: Text.AlignHCenter
            verticalAlignment: Text.AlignVCenter
            elide: Text.ElideRight
            text: np.net ? np.net.artist : ""
            color: viewstyle.textcolor.L2
            font.pixelSize: viewstyle.textsize.L
            font.weight: Font.Light
        }
        // r41: a music video has no album: netplayd took its like count for one in Chinese and
        // Japanese ("1161萬 人表示喜歡", "高評価 1161万 件"; player.rs is_count) and this line showed it;
        // now it is empty and the line takes no room (the artwork has it, np.jacketRoom)
        SCmnLabel {
            objectName: "patchmanNetNowAlbum"
            width: parent.width
            height: 30
            visible: !!np.net && np.net.album !== ""
            horizontalAlignment: Text.AlignHCenter
            verticalAlignment: Text.AlignVCenter
            elide: Text.ElideRight
            text: np.net ? np.net.album : ""
            color: viewstyle.textcolor.L2
            font.pixelSize: viewstyle.textsize.M
            font.weight: Font.Light
        }
    }
    Item {
        id: seek
        objectName: "patchmanNetNowSeekBar"
        visible: np.lp < 1   // r45: fading and sinking for Lyrics
        opacity: np.fadeOut
        transform: Translate { y: np.lp * 60 }
        anchors.top: meta.bottom
        anchors.topMargin: 6
        width: parent.width
        height: 56
        Item {
            id: groove
            x: 40
            y: 8
            width: parent.width - 80
            height: 10
            readonly property real done: np.length > 0 ? width * Math.max(0, Math.min(np.length, np.shownPosition)) / np.length : 0
            readonly property string state_: np.dragging ? "_pressed" : ""
            Image {
                id: grooveBack
                anchors.verticalCenter: parent.verticalCenter
                width: parent.width
                source: "qrc:/audio_play_track_seek_first" + groove.state_ + ".png"
                fillMode: Image.Stretch
            }
            Image {
                anchors.verticalCenter: parent.verticalCenter
                width: groove.done
                height: grooveBack.height
                visible: grooveBack.status === Image.Ready
                source: "qrc:/audio_play_track_seek_complete" + groove.state_ + ".png"
                fillMode: Image.Stretch
            }
            Image {
                x: groove.done - Math.round(width / 2)
                anchors.verticalCenter: parent.verticalCenter
                visible: grooveBack.status === Image.Ready && np.length > 0
                source: "qrc:/btn_audio_play_seekbar_current_point" + (np.dragging ? "_pressed" : "_normal") + ".png"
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
            MouseArea {
                objectName: "patchmanNetSeek"
                x: -20
                y: -20
                width: parent.width + 40
                height: parent.height + 40
                enabled: np.length > 0 && np.net && np.net.active
                preventStealing: true
                function at(mx) { return Math.max(0, Math.min(1, (mx - 20) / groove.width)) * np.length }
                onPressed: { np.dragging = true; np.dragPosition = at(mouse.x) }
                onPositionChanged: if (pressed) np.dragPosition = at(mouse.x)
                onReleased: { np.dragPosition = at(mouse.x); np.seekTarget = np.dragPosition; seekHold.restart(); np.dragging = false; np.net.seek(np.dragPosition) }
                onCanceled: np.dragging = false
            }
        }
        SCmnLabel {
            x: 40
            anchors.top: groove.bottom
            anchors.topMargin: 8
            text: np.net ? np.net.clock(np.shownPosition) : ""
            color: viewstyle.textcolor.L2
            font.pixelSize: viewstyle.textsize.S
            font.weight: Font.Light
        }
        SCmnLabel {
            anchors.right: parent.right
            anchors.rightMargin: 40
            anchors.top: groove.bottom
            anchors.topMargin: 8
            text: np.net && np.length > 0 ? np.net.clock(np.length) : ""
            color: viewstyle.textcolor.L2
            font.pixelSize: viewstyle.textsize.S
            font.weight: Font.Light
        }
    }
    Row {
        id: transport
        visible: np.lp < 1   // r45: fading and sinking for Lyrics (its play button flies to the header)
        transform: Translate { y: np.lp * 60 }
        anchors.top: seek.bottom
        // r41: 6 (4 before): shuffle and repeat (110 px high, centred on these) reached 1 px into the
        // seek bar's times
        anchors.topMargin: 6
        anchors.horizontalCenter: parent.horizontalCenter
        spacing: 10
        TransportButton {
            objectName: "patchmanNetPrev"
            opacity: np.fadeOut
            size: 100
            glyph: "prev"
            normalSource: np.themeDir + "btn_audio_previous_track_normal.png"
            pressedSource: np.themeDir + "btn_audio_previous_track_pressed.png"
            onTapped: np.net.prev()
        }
        TransportButton {
            id: playButton
            objectName: "patchmanNetPlay"
            size: 100
            opacity: np.lp > 0 ? 0 : 1   // r45: Lyrics' header's (headPlay) in its place meanwhile
            glyph: np.net && np.net.playing ? "pause" : "play"
            normalSource: np.themeDir + (np.net && np.net.playing ? "btn_audio_pause_normal.png" : "btn_audio_play_normal.png")
            pressedSource: np.themeDir + (np.net && np.net.playing ? "btn_audio_pause_pressed.png" : "btn_audio_play_pressed.png")
            onTapped: np.net.toggle()
            // r39: while a song loads, a spinner (NetLoadingMark.qml)
            NetLoadingMark {
                objectName: "patchmanNetLoading"
                anchors.centerIn: parent
                net: np.net
            }
        }
        TransportButton {
            objectName: "patchmanNetNext"
            opacity: np.fadeOut
            size: 100
            glyph: "next"
            normalSource: np.themeDir + "btn_audio_next_track_normal.png"
            pressedSource: np.themeDir + "btn_audio_next_track_pressed.png"
            onTapped: np.net.next()
        }
    }
    // r33: shuffle and repeat beside the transport buttons, drawn as Patchman draws them on Sony's
    // player screen (NetShuffleButton.qml, NetRepeatButton.qml)
    NetShuffleButton {
        id: shuffleButton
        objectName: "patchmanNetShuffle"
        visible: np.youtube && np.lp < 1
        opacity: np.fadeOut
        transform: Translate { y: np.lp * 60 }
        x: 6
        anchors.verticalCenter: transport.verticalCenter
        net: np.net
    }
    NetRepeatButton {
        id: repeatButton
        objectName: "patchmanNetRepeat"
        visible: np.youtube && np.lp < 1
        opacity: np.fadeOut
        transform: Translate { y: np.lp * 60 }
        anchors.right: parent.right
        anchors.rightMargin: 6
        anchors.verticalCenter: transport.verticalCenter
        net: np.net
    }
    SCmnLabel {
        id: message
        anchors.top: transport.bottom
        anchors.topMargin: 6
        x: 20
        width: 440
        horizontalAlignment: Text.AlignHCenter
        wrapMode: Text.WordWrap
        maximumLineCount: 3
        elide: Text.ElideRight
        // r26 said the format and when Sony's sound processing applies; r39: only a playback error
        // (Sony's top bar shows the format)
        objectName: "patchmanNetNowMessage"
        visible: !!np.net && np.net.st === "error" && np.lp < 1
        opacity: np.fadeOut
        transform: Translate { y: np.lp * 60 }
        text: (np.net && np.net.st === "error" ? Tn.tm(np.net.message) : "") + viewstyle.empty_string
        color: viewstyle.textcolor.L3
        font.pixelSize: viewstyle.textsize.S
        font.weight: Font.Light
    }
    // r45: Add to favorites, Lyrics and Up next, each as wide as its longest text needs in English,
    // Chinese and Japanese with Sony's fonts at Sony's small size (22 px: Add to favorites up to 198,
    // お気に入り登録済み; Up next up to 110, 接下來播放; Lyrics up to 54) and Sony's button frame
    // around it: 212 (as before), 100 and 132, 8 apart (16 before), 460 of the 480. Sony's
    // GeneralSimpleButton is a button of variable length (its text decides, between its minimum and
    // maximum width); three of one width do not fit, and Add to favorites does not fit narrower.
    Row {
        id: actions
        anchors.bottom: parent.bottom
        anchors.bottomMargin: 12
        anchors.horizontalCenter: parent.horizontalCenter
        spacing: 8
        // (r45: its place counts for the artwork's room with Lyrics too: opacity, not visible)
        visible: np.youtube
        enabled: np.lp === 0
        opacity: np.fadeOut
        transform: Translate { y: np.lp * 60 }
        GeneralSimpleButton {
            id: favButton
            objectName: "patchmanNetFavoriteNow"
            height: 58
            minimum_width: 212
            maximum_width: 212
            text: Tn.t(np.net && np.net.favNow ? "In favorites" : "Add to favorites") + viewstyle.empty_string
            text_size: viewstyle.textsize.S
            text_weight: Font.Light
            onClicked: np.net.toggleFavoriteNow()
            // r45 (owner): a song in favorites shows it: the button white with black text. Sony's
            // button can only change its text colour (its face is an image), so a white face goes
            // over it; it takes no taps (Sony's button under it does), and is grey while pressed.
            readonly property bool fav: !!(np.net && np.net.favNow)
            property bool down: false
            onPressed: down = true
            onReleased: down = false
            onEdgeReleased: down = false
            onEdgeCanceled: down = false
            Rectangle {
                objectName: "patchmanNetFavoriteOn"
                anchors.fill: parent
                radius: 6
                visible: favButton.fav
                color: favButton.down ? viewstyle.textcolor.L2 : "white"
                Text {
                    // r45: 6 from each side (10 before cut お気に入り登録済み, 198 of Sony's 22 px, to
                    // お気に入り登録… in the 192 left)
                    objectName: "patchmanNetFavoriteOnText"
                    anchors.fill: parent
                    anchors.leftMargin: 6
                    anchors.rightMargin: 6
                    horizontalAlignment: Text.AlignHCenter
                    verticalAlignment: Text.AlignVCenter
                    text: favButton.text
                    color: "black"
                    font.family: viewstyle.font_family
                    font.pixelSize: favButton.text_size
                    font.weight: favButton.text_weight
                    elide: Text.ElideRight
                    textFormat: Text.PlainText
                }
            }
        }
        GeneralSimpleButton {
            objectName: "patchmanNetLyricsButton"
            height: 58
            minimum_width: 100
            maximum_width: 100
            text: Tn.t("Lyrics") + viewstyle.empty_string
            text_size: viewstyle.textsize.S
            text_weight: Font.Light
            // r45 (owner): Sony's disabled button for a song without lyrics
            enable: np.lyricsAvailable
            onClicked: if (np.lyricsAvailable) lyrics.open = true
        }
        GeneralSimpleButton {
            objectName: "patchmanNetUpNext"
            height: 58
            minimum_width: 132
            maximum_width: 132
            text: Tn.t("Up next") + viewstyle.empty_string
            text_size: viewstyle.textsize.S
            text_weight: Font.Light
            onClicked: queue.open = true
        }
    }
    QueueView {
        id: queue
        width: parent.width
        height: parent.height
        z: 5
        net: np.net
        onRowOptions: np.showQueueOptions(i, item)
    }
    // r45: the song's lyrics under the header (Lyrics; Back or a tap on the header closes them),
    // rising and fading in
    LyricsView {
        id: lyrics
        y: np.headHeight
        width: parent.width
        height: parent.height - np.headHeight
        z: 5
        net: np.net
        visible: np.lp > 0
        opacity: Math.min(1, np.lp * 1.4)
        transform: Translate { y: (1 - np.lp) * 160 }
    }
    // r45 (owner: "[album photo] song name [play button]"): Lyrics' header, the artwork (jacket, in
    // the corner) and the song's title and artist beside it, the play button at the right
    Item {
        id: head
        objectName: "patchmanNetLyricsHead"
        width: parent.width
        height: np.headHeight
        z: 6
        visible: np.lp > 0
        Column {
            x: 20 + np.headArt + 16
            width: headPlay.endX - 12 - x
            anchors.verticalCenter: parent.verticalCenter
            opacity: np.fadeIn
            transform: Translate { y: (1 - np.lp) * 24 }
            SCmnLabel {
                objectName: "patchmanNetLyricsHeadTitle"
                width: parent.width
                height: 38
                verticalAlignment: Text.AlignVCenter
                elide: Text.ElideRight
                textFormat: Text.PlainText
                text: np.net ? np.net.title : ""
                color: viewstyle.textcolor.L1
                font.pixelSize: viewstyle.textsize.M
                font.weight: Font.Normal
            }
            SCmnLabel {
                objectName: "patchmanNetLyricsHeadArtist"
                width: parent.width
                height: 30
                visible: text !== ""
                verticalAlignment: Text.AlignVCenter
                elide: Text.ElideRight
                textFormat: Text.PlainText
                text: np.net ? np.net.artist : ""
                color: viewstyle.textcolor.L2
                font.pixelSize: viewstyle.textsize.S
                font.weight: Font.Light
            }
        }
        // back to Now Playing: a tap on the artwork or the words
        MouseArea {
            objectName: "patchmanNetLyricsHeadBack"
            width: headPlay.endX - 4
            height: parent.height
            enabled: np.lp === 1
            onClicked: lyrics.open = false
        }
        // the play button, from its place among the transport buttons
        TransportButton {
            id: headPlay
            objectName: "patchmanNetLyricsPlay"
            readonly property real endX: np.width - 20 - np.headArt
            x: np.mix(transport.x + playButton.x, endX)
            y: np.mix(transport.y + playButton.y, (np.headHeight - np.headArt) / 2)
            size: np.mix(playButton.size, np.headArt)
            glyph: playButton.glyph
            normalSource: playButton.normalSource
            pressedSource: playButton.pressedSource
            onTapped: np.net.toggle()
            NetLoadingMark {
                anchors.centerIn: parent
                scale: parent.size / 100
                net: np.net
            }
        }
    }
    // r39: an Up next row's options, in the same menu
    property int queueRow: -1
    property var queueItem: null
    function showQueueOptions(i, it) {
        var o = queue.optionsOf(i, it)
        if (!o.length) return
        playerMenu = false
        queueRow = i
        queueItem = it
        for (var k = 0; k < o.length; k++) o[k].action = "q-" + o[k].action
        playerOptions.show(it.t || "", o)
    }
    // r39: the player's options (Sony's Options button, while Now Playing is in front)
    // r39: the menu shows the player options (not an Up next row's)
    property bool playerMenu: false
    readonly property bool soundMenuOpen: (playerOptions.open && playerMenu) || sonyMenuOpen
    function showPlayerOptions() {
        if (!net) return
        // (Sony's option menu is narrow, one line a row: short labels)
        // (r41: Sony's own row and icon for the choice of what shows, "Change Playback Screen")
        var rows = [
            { label: Tn.t("Sound settings"), action: "sound", icon: soundIcon },
            { label: Tn.sony(playerText, "020255", "Change Playback Screen"), action: "display",
              icon: "qrc:/ic_option_select_player_style.png" },
            { label: Tn.t("Settings"), action: "settings", icon: "qrc:/ic_option_settings.png" }
        ]
        // r46 (owner: downloads for offline listening): the song playing downloaded, or removed
        var dl = net.downloadNowState
        if (dl !== "-")
            rows.splice(2, 0, dl === "" ? { label: Tn.t("Download"), action: "dl-now", icon: Marks.download }
                                        : { label: Tn.t(dl === "done" ? "Remove download" : "Cancel download"), action: "dl-rm-now", icon: Marks.removeDownload })
        if (openSonyMenu(rows)) return
        playerMenu = true
        playerOptions.show(Tn.t("Options"), rows)
    }
    // r41: the choices of Sony's "Change Playback Screen" the network player has, in Sony's words
    // (its player's text, dmpapp::MusicPlayerViewModelBase), the one shown with a radio mark on.
    // The marks are Patchman's, drawn as Sony's radio buttons are (a grey ring, a white dot) at the
    // size of Sony's option icons (66 x 88): Sony's option menu stretches an icon to that, and its
    // 84 x 84 radio buttons came out oval. (r45: in ui/common/OptionMarks.js, the card emulator's too.)
    readonly property string playerText: "dmpapp::MusicPlayerViewModelBase"
    readonly property string radioOn: Marks.radioOn
    readonly property string radioOff: Marks.radioOff
    function showDisplayOptions() {
        if (!net) return
        var d = net.display
        var radio = function (k) { return d === k ? radioOn : radioOff }
        var rows = [
            { label: Tn.sony(playerText, "020027", "Standard"), action: "display-cover", icon: radio("cover") },
            { label: Tn.sony(playerText, "020028", "Spectrum Analyzer"), action: "display-spectrum", icon: radio("spectrum") },
            { label: Tn.sony(playerText, "020333", "Digital Peak Meter"), action: "display-meter", icon: radio("meter") }
        ]
        if (openSonyMenu(rows)) return
        playerMenu = true
        playerOptions.show(Tn.sony(playerText, "020255", "Change Playback Screen"), rows)
    }
    // (Sony's option menu closes after its choice: the next opens once it has gone)
    Timer { id: displayMenuLater; interval: 250; onTriggered: np.showDisplayOptions() }
    function playerOption(action) {
        if (action === "display") showDisplayOptions()
        else if (action.indexOf("display-") === 0) np.net.setDisplay(action.substring(8))
        else if (action === "sound") np.soundSettings()
        else if (action === "settings") np.systemSettings()
        else if (action === "dl-now") np.net.downloadNow()
        else if (action === "dl-rm-now") np.net.removeDownloadNow()
    }
    // r39: Sony has no sound icon for its option menu: equalizer sliders, drawn as Sony's option icons
    // are (white, 66 x 88), as Patchman's own "Go to" row has its own
    readonly property string soundIcon: "data:image/png;base64,iVBORw0KGgoAAAANSUhEUgAAAEIAAABYCAYAAABBGSEVAAABAklEQVR42u3ZQQqDMBAFUBcepMfKvTyaB0pdWBBKUdSYTvICs1FXDzIzH4ec86DyAAEECBAgQIAAAQIECBAgQIAAAQIECBAgQIAAAQIECBAgQOzW59T8NgzEuFTafJvWZ11BvJaa8/eZ13ddQIw/ELYYYw8QKe+f1APEdABiAtERhKuhWRqfFqq71+YzaM1BnL1GTUFcaaxNQVwZtVUh7m6AV5avahAlRmI4iFJLUrirUWptDtcsSwapUOOzdKIMs1A9lSj/fsV+KlGGyBpPJMowoat0ouw+fYIA0QiEn8AgQIAAAQIECBAgQIBQIECAAAECBAgQIECAAAECBAgQIOrVGzDRB7QM8NtxAAAAAElFTkSuQmCC"
    signal systemSettings()   // r39: Options ▸ Settings (Sony's, NetHome opens them)
    // r39: in Sony's own option menu, as Sony's navigation bar opens its player's options (its dialog
    // kMid9211, "OptionMenu", over the page; Sony's Back and Options close it): Sony's OptionMenu
    // reads its rows through these methods (count, level, listData, listIndex, parentIndex, type,
    // coverIcon: the app's OptionMenuModelList; Patchman's patch of it, patches/qml/60eaae.json,
    // reads them too) and answers with the row's listIndex (from 100: Patchman's "Go to" row is 3)
    property var dialogs: (typeof dialogManager !== "undefined") ? dialogManager : null
    property bool sonyMenuOpen: false
    QtObject {
        id: sonyMenuModel
        property var rows: []
        function count() { return rows.length }
        function level(i) { return 1 }
        function listData(i) { return rows[i] ? rows[i].label : "" }
        function listIndex(i) { return 100 + i }
        function parentIndex(i) { return -1 }
        function type(i) { return 0 }
        function coverIcon(i) { return rows[i] ? rows[i].icon : "" }
    }
    function openSonyMenu(rows) {
        if (!dialogs || typeof dialogs.open !== "function") return false
        sonyMenuModel.rows = rows
        var shown = dialogs.open("kMid9211", "", "", sonyMenuModel)
        if (!shown || shown === "NoneDialog") return false
        sonyMenuOpen = true
        dialogs.selected.connect(sonySelected)
        dialogs.closed.connect(sonyClosed)
        dialogs.accepted.connect(sonyClosed)
        dialogs.rejected.connect(sonyClosed)
        return true
    }
    function sonySelected(id) {
        var row = sonyMenuModel.rows[parseInt(id) - 100]
        sonyClosed()
        if (row && row.action === "display") displayMenuLater.restart()
        else if (row) playerOption(row.action)
    }
    function sonyClosed() {
        if (!sonyMenuOpen) return
        sonyMenuOpen = false
        dialogs.selected.disconnect(sonySelected)
        dialogs.closed.disconnect(sonyClosed)
        dialogs.accepted.disconnect(sonyClosed)
        dialogs.rejected.disconnect(sonyClosed)
    }
    RowOptions {
        id: playerOptions
        objectName: "patchmanNetPlayerOptions"
        anchors.fill: parent
        z: 40
        onChosen: {
            if (action === "display" || action.indexOf("display-") === 0 || action === "sound" || action === "settings" || action === "dl-now" || action === "dl-rm-now") np.playerOption(action)
            else if (action.indexOf("q-") === 0) {
                queue.choose(np.queueRow, np.queueItem, action.substring(2))
                if (action === "q-fav") favorites.refresh()
            }
        }
    }
    FavoritesView {
        id: favorites
        width: parent.width
        height: parent.height
        z: 5
        net: np.net
        onBrowse: np.browse(id, title)
        onRowOptions: np.rowOptions(page, si, ii)
    }
}
