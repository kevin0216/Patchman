import QtQuick 2.3
import "qrc:/components"
import "qrc:/parts"
import "qrc:/framework"
import "qrc:/"
import "../btrx"

// NW-ZX300 port r50 (owner, 2026-12-05: "port netplay's timed lyrics and animation to Sony's
// Player"; "Don't make it as pop up like original, make it like how NetPlay player works"): Display
// Lyrics in Sony's player opens as the network player's Lyrics does (ui/net/NowPlaying.qml with
// LyricsView.qml), not as Sony's popup. Sony's lyrics screen (SyncLyricDisp, 0x635fb6: a popup
// screen over the player, its own navigation bar at the bottom) loads this above that bar, and its
// popup (frame, list of the lines, masks, "no lyrics" box, close button) is not made at all (owner,
// asked whether Sony's parts could be left out: "Go ahead"). Sony's player drives the page through
// what the screen keeps: the lyrics (lyric_list), the line it follows (target_current_index), and
// what its lyricDisp* calls said (pm_state: 0 none yet, 1 no lyrics, 2 an unreadable file, 3
// lines; pm_timed: it scrolls them; p.is_enable_index_jump: a tap may jump).
//
// The page: a header (Sony's cover of the song, 72 px, in the corner; its title and artist beside
// it; the play button at the right) and the song's lines under it. Opening (`lp` 0 to 1, 380 ms):
// the cover shrinks from its place on Sony's player screen into the corner, the play button flies
// there from Sony's, Sony's title and artist move into the header's places, shrinking to its sizes
// (the header's own take over in the last fifth), Sony's time bar and other buttons (stills) sink
// 60 px and fade as the network player's do, the screen above them fades to black, and the lines
// rise (owner, 2026-12-06: the transition "not that natural (especially for player control and song
// title)": the title used to rise and fade as the header's faded in, the buttons went black at
// once). Back (Sony's navigation bar, which the patch sends here) or a tap on the header's cover or
// words plays it backwards and then asks Sony's player to close (its own Back). Where Sony's cover,
// title, time bar or buttons are is read from Sony's player screen and window as the page opens and
// as it closes (cassetteMainWindow's cassetteMetadataSource and cassettePlayerWindow); without them
// Sony's screen fades to black under what moves, and words not found fade in in the header. While
// the page is up Sony's buttons keep their player-screen form (holdControls).
//
// The lines, as the network player's timed lyrics: the line being sung bold, in Sony's largest
// size, white; the others in Sony's middle size and third colour. As the next line comes it grows
// into that (320 ms: its plain text grows and fades as its bold one fades in from the smaller size,
// and its room grows with it) while the one before shrinks back, and the words scroll (400 ms) to
// keep it in the middle (half the view is left empty above the first line and below the last for
// that); a line out of sight (a seek) is placed at once. Sony's player keeps the timing: the line it
// follows (target_current_index, which each of its lyricDisp* calls sets) is the one sung, and a tap
// on a line is Sony's index jump when Sony allows one (is_enable_index_jump; not the empty lines
// Sony puts at each end, line_buffer). Until Sony scrolls them (pm_timed), allows jumps, or has
// moved its line once, the lyrics count as untimed and show as Sony's untimed ones do: every line
// white, in the middle size. A finger moving the words stops the following for 4 s after they stop
// (Sony is told, as its own list told it: scrolled()). A song without lyrics (or with an unreadable
// file): Sony's own words for it (p.no_lyric, p.invalid_lyric) in the middle, in its second colour.
Item {
    id: page
    objectName: "patchmanSyncLyrics"
    property var disp: null      // Sony's SyncLyricDisp
    property var priv: null      // its private QtObject p (line_buffer, line_spacing, is_enable_index_jump)
    // Where the page starts below Sony's screen (the Loader's top margin, 0x635fb6): below the status
    // bar, 54 px from the top of the screen, as the network player's panel (NetHome.placePanel).
    // Sony's lyrics screen covers the whole screen; each player window draws its own status bar.
    property real pageTop: 0
    // Sony's player screen with the song and its window (tests set them)
    property var source: shownScreen(typeof cassetteMainWindow !== "undefined" && cassetteMainWindow ? cassetteMainWindow.cassetteMetadataSource : null,
                                     typeof gridArea !== "undefined" && gridArea ? gridArea.cache : null)
    // The player screen on display: the main window's cassetteMetadataSource when it is (Sony's
    // is_activated), else the one of the four player screens that is. (With Sony's lyrics screen
    // open the main window's active screen has no meta_data, and it gives the first player screen
    // made, not always the one shown: after a restart, the default screen behind the level meter's;
    // its cover was then not loaded and its title not found.)
    function shownScreen(given, cache) {
        if (given && given.is_activated) return given
        var names = ["MusicPlayer", "MusicPlayerSpectrum", "MusicPlayerLevelMeter", "MusicPlayerDigitalLevelMeter"]
        for (var i = 0; cache && i < names.length; i++) {
            var c = cache[names[i]]
            if (c && c.meta_data && c.is_activated) return c
        }
        return given || null
    }
    property var playerWindow: typeof cassetteMainWindow !== "undefined" && cassetteMainWindow ? cassetteMainWindow.cassettePlayerWindow : null
    function attach(d, p) {
        disp = d
        pageTop = d ? Math.max(0, 54 - d.mapToItem(null, 0, 0).y) : 0
        priv = p
        holdControls()
        reset()
        opening.restart()
    }
    // Sony's transport buttons as on its player screen while the page is up. For its lyrics screen
    // (a popup) Sony's player turns them into the mini player (its dispMode 0: the title over the
    // buttons, 158 px rather than 110), and its player screen, sized to the room above them, is laid
    // out again: under the page its title and buttons moved as the page opened and moved back once it
    // had closed, and the page started from where they had gone. The r39 switch for Sony's sound
    // effect screens (pmEffect, 0x5ec469: dispMode 0 shown as 1) keeps them as they were; Sony's
    // next screen sets it again (its screenID).
    function holdControls() {
        var c = findIn(playerWindow, function (it) { return typeof it.playButtonClicked === "function" && typeof it.nextButtonClicked === "function" })
        var mode = c && c.properties ? c.properties.dispMode : undefined
        console.log("patchman: lyrics page: Sony's buttons in mode " + mode + ", " + (c ? c.height : "-") + " px, screen "
                    + (typeof screenController !== "undefined" && screenController ? screenController.screenID : "-"))
        if (c && c.pmEffect !== undefined && !c.pmEffect) c.pmEffect = true
    }

    // ---- the page and its opening -----------------------------------------------------------
    readonly property real headHeight: 104
    readonly property real headArt: 72
    property real lp: 0
    Behavior on lp { NumberAnimation { id: lpAnim; duration: 380; easing.type: Easing.InOutCubic } }
    function mix(a, b) { return a + (b - a) * lp }
    readonly property real fadeOut: Math.max(0, 1 - lp * 1.6)
    readonly property real fadeIn: Math.max(0, lp * 1.6 - 0.6)
    // where Sony's cover, title, artist and play button are on its player screen (page coordinates;
    // null: not found)
    property var fromArt: null
    // The moving cover's size: Sony's cover's, set once. Sony's CoverArt asks for the cover at its
    // height ("image://coverart/ID?HEIGHT?COUNTER") and shows its loading picture until it comes,
    // so one that changed size as it moved showed the loading picture all the way; at Sony's own
    // size it is the picture Sony's screen has just shown (Qt's cache), only scaled.
    property int artSize: 0
    readonly property var songEntry: source && source.is_activated ? source.entry_id : ""
    readonly property int dbCounter: source ? source.update_db_counter || 0 : 0
    property var fromTitle: null
    property var fromArtist: null
    property var fromPlay: null
    property var controls: null   // Sony's transport buttons (BasicPlayerControls)
    property var fromControls: null
    property var fromMeta: null   // Sony's time bar, title and artist (PlayerMetaDataArea)
    // Sony's buttons and time bar as pictures, sinking and fading as the network player's do, its
    // title and artist moving into the header, over black from the time bar down at once; without
    // them (one not found) Sony's screen fades to black under what moves, as before
    readonly property bool pieces: !!fromMeta && !!fromTitle && !!fromControls && !!fromPlay
    // the pictures, taken as the page starts moving (and let go once it is still)
    readonly property bool snap: lp > 0 && lp < 1
    // (a frame after the page is made, so that it has its size and Sony's screen is where it is)
    Timer {
        id: opening
        interval: 16
        onTriggered: {
            page.findSony()
            if (!page.artSize) page.artSize = page.fromArt ? Math.max(1, Math.round(page.fromArt.h)) : page.headArt
            page.lp = 1
            console.log("patchman: lyrics page: from Sony's cover " + !!page.fromArt + ", title " + !!page.fromTitle
                        + ", artist " + !!page.fromArtist + ", play " + !!page.fromPlay + ", controls " + !!page.controls)
        }
    }
    property bool closing: false
    // Back or a tap on the header: backwards, then Sony's own Back (its player closes the screen)
    function close() {
        if (closing) return
        closing = true
        findSony()
        lp = 0
        closed.restart()
    }
    Timer { id: closed; interval: 420; onTriggered: if (page.disp) page.disp.backButtonClicked() }
    onLpChanged: if (closing && lp === 0 && closed.running) { closed.stop(); if (disp) disp.backButtonClicked() }

    // the first visible item under `root` that `test` takes (depth first; bounded)
    function findIn(root, test) {
        var stack = root ? [root] : [], seen = 0
        while (stack.length && seen < 3000) {
            var it = stack.pop()
            seen++
            if (!it || it.visible === false) continue
            if (it !== root && test(it)) return it
            var kids = it.children || []
            for (var i = kids.length - 1; i >= 0; i--) stack.push(kids[i])
        }
        return null
    }
    function rectOf(it) {
        if (!it || !it.width || !it.height) return null
        var o = page.mapFromItem(it, 0, 0)
        return { x: o.x, y: o.y, w: it.width, h: it.height, it: it }
    }
    function findSony() {
        var m = source && source.meta_data ? source.meta_data : null
        var title = m ? String(m.play_title || "") : "", artist = m ? String(m.artist_name || "") : ""
        fromArt = rectOf(findIn(source, function (it) { return it.contents_id !== undefined && it.loading_image_path !== undefined && it.width > 60 }))
        fromTitle = title ? rectOf(findIn(source, function (it) { return it.text === title && it.font !== undefined })) : null
        fromArtist = artist ? rectOf(findIn(source, function (it) { return it.text === artist && it.font !== undefined })) : null
        controls = findIn(playerWindow, function (it) { return typeof it.playButtonClicked === "function" && typeof it.nextButtonClicked === "function" })
        fromControls = rectOf(controls)
        fromPlay = rectOf(findIn(controls, function (it) { return typeof it.getLoadImgSource === "function" }))
        fromMeta = rectOf(findIn(source, function (it) { return it.playTitle !== undefined && typeof it.resetScrubBarValue === "function" }))
        console.log("patchman: lyrics page: Sony's title at " + (fromTitle ? Math.round(fromTitle.y) : "-") + ", buttons at "
                    + (fromControls ? Math.round(fromControls.y) + " (" + Math.round(fromControls.h) + " px)" : "-")
                    + ", time bar at " + (fromMeta ? Math.round(fromMeta.y) : "-"))
    }
    // what the header shows: Sony's song and play state
    readonly property var meta: source && source.meta_data ? source.meta_data : null
    readonly property bool playing: !!(playerWindow && playerWindow.basicPlayerControls && playerWindow.basicPlayerControls["playState"])

    // everything under the page and Sony's screen behind it: no taps through
    // (sizes from the page itself, not `parent`: Sony's player destroys the page as it closes)
    MouseArea { width: page.width; height: page.height }
    // Sony's player screen going black under what moves: above its time bar as before (the cover
    // leaves it), from the time bar down at once when its pieces stand in for it there
    readonly property real cut: pieces ? Math.max(0, Math.min(page.height, fromMeta.y - 8)) : page.height
    Rectangle {
        objectName: "patchmanSyncLyricsBackTop"
        width: page.width
        height: page.cut
        color: viewstyle.bgcolor && viewstyle.bgcolor.D1 ? viewstyle.bgcolor.D1 : "#000000"
        opacity: Math.min(1, page.lp * (page.pieces ? 2.5 : 4))
    }
    Rectangle {
        objectName: "patchmanSyncLyricsBackLow"
        y: page.cut
        width: page.width
        height: page.height - page.cut
        color: viewstyle.bgcolor && viewstyle.bgcolor.D1 ? viewstyle.bgcolor.D1 : "#000000"
        opacity: page.pieces ? (page.lp > 0 ? 1 : 0) : Math.min(1, page.lp * 4)
    }
    // Sony's time bar (its metadata area down to the title) and its buttons left and right of the
    // play button (which flies to the header), as stills, sinking 60 px and fading, as the network
    // player's time bar and buttons do (NowPlaying.qml)
    Item {
        objectName: "patchmanSyncLyricsSinking"
        width: page.width
        height: page.height
        visible: page.pieces && page.snap
        opacity: page.fadeOut
        transform: Translate { y: page.lp * 60 }
        ShaderEffectSource {
            objectName: "patchmanSyncLyricsTimeBar"
            readonly property var r: page.fromMeta
            readonly property real above: 8   // (from where the black starts: the time bar's knob reaches above)
            x: r ? r.x : 0
            y: r ? r.y - above : 0
            width: r ? r.w : 0
            height: r && page.fromTitle ? Math.max(1, page.fromTitle.y - r.y + above) : 0
            sourceItem: page.pieces && page.snap ? r.it : null
            sourceRect: Qt.rect(0, -above, width, height)
            live: false
            onSourceItemChanged: if (sourceItem) scheduleUpdate()
        }
        Repeater {
            // [x from, x to] of Sony's buttons, in its own coordinates
            model: page.pieces ? [[0, page.fromPlay.x - page.fromControls.x],
                                  [page.fromPlay.x - page.fromControls.x + page.fromPlay.w, page.fromControls.w]] : []
            ShaderEffectSource {
                objectName: "patchmanSyncLyricsButtons"
                x: page.fromControls.x + modelData[0]
                y: page.fromControls.y
                width: Math.max(1, modelData[1] - modelData[0])
                height: page.fromControls.h
                sourceItem: page.pieces && page.snap ? page.controls : null
                sourceRect: Qt.rect(modelData[0], 0, width, height)
                live: false   // (taken when it gets its item: scheduleUpdate)
                onSourceItemChanged: if (sourceItem) scheduleUpdate()
            }
        }
    }
    // Sony's title and artist moving from their places into the header's, shrinking to its sizes
    // (Sony's words at Sony's size, scaled), then giving way to the header's own in the last fifth
    // (lp 0.8 to 1: handOver)
    readonly property real handOver: lp < 0.8 ? 1 : Math.max(0, (1 - lp) / 0.2)
    Repeater {
        model: [[page.fromTitle, headTitle], [page.fromArtist, headArtist]]
        SCmnLabel {
            readonly property var from: modelData[0]
            readonly property Item to: modelData[1]
            readonly property real fromSize: from && from.it.font ? from.it.font.pixelSize : to.font.pixelSize
            readonly property real k: page.mix(1, to.font.pixelSize / fromSize)
            // Sony's centred in its row (as wide as the screen at most), the header's from its left
            readonly property real startWidth: Math.min(implicitWidth, page.width - 16)
            readonly property real startLeft: from ? (from.w > page.width ? page.width / 2 : from.x + from.w / 2) - startWidth / 2 : 0
            // where the header's label is (its column, at rest)
            readonly property real endX: headWords.x + to.x
            readonly property real endY: headWords.y + to.y
            objectName: "patchmanSyncLyricsTravelling"
            visible: !!from && to.text !== "" && page.lp > 0 && page.lp < 1
            text: to.text
            font.pixelSize: fromSize
            font.weight: from && from.it.font ? from.it.font.weight : to.font.weight
            color: from && from.it.color !== undefined ? from.it.color : to.color
            width: Math.min(implicitWidth, page.mix(page.width - 16, to.width) / k)
            height: implicitHeight
            elide: Text.ElideRight
            textFormat: Text.PlainText
            scale: k
            transformOrigin: Item.TopLeft
            x: page.mix(startLeft, endX)
            y: page.mix(from ? from.y + from.h / 2 : 0, endY + to.height / 2) - height * k / 2
            opacity: page.handOver
        }
    }

    // ---- the lines --------------------------------------------------------------------------
    readonly property var lyricModel: disp ? disp.lyric_list : null
    readonly property int sonyIndex: disp ? disp.target_current_index : -1
    readonly property bool jumps: !!priv && !!priv.is_enable_index_jump
    readonly property int buffer: priv && priv.line_buffer !== undefined ? priv.line_buffer : 3
    // Sony's empty lines (at each end, and between verses) keep Sony's height
    readonly property int blankHeight: priv && priv.line_spacing ? priv.line_spacing : 78
    // what Sony's player said last (its lyricDisp* calls): the lines, or Sony's words for none
    readonly property int sonyState: disp && disp.pm_state !== undefined ? disp.pm_state : -1
    readonly property bool sonyTimed: !!disp && !!disp.pm_timed
    onSonyStateChanged: console.log("patchman: lyrics page: Sony's state " + sonyState + ", timed " + sonyTimed)
    onSonyTimedChanged: console.log("patchman: lyrics page: Sony's state " + sonyState + ", timed " + sonyTimed)
    readonly property bool hasLines: sonyState === 3
    readonly property string noneText: !priv ? "" : sonyState === 1 ? String(priv.no_lyric || "")
                                       : sonyState === 2 ? String(priv.invalid_lyric || "") : ""
    // timed: Sony scrolls the lines, allows jumps, or moved the line it follows since they came
    property bool moved: false
    readonly property bool timed: sonyTimed || jumps || moved
    property int current: -1
    readonly property int lineSize: viewstyle.textsize.M
    readonly property int currentSize: viewstyle.textsize.LL || (viewstyle.textsize.L + 6)
    readonly property real grow: currentSize / lineSize

    // a song's lyrics came (a new model, or Sony's filled again: its count changed): untimed until
    // Sony moves its line, at the top. (Sony sets its line again as they come: a change in the first
    // half second is not a move.)
    property double cameAt: 0
    function reset() { moved = false; cameAt = Date.now(); current = sonyIndex; held = false; hold.stop(); scroll.stop(); flick.contentY = 0; place.restart() }
    onLyricModelChanged: reset()
    onSonyIndexChanged: {
        if (sonyIndex !== current && current >= 0 && lyricModel && Date.now() - cameAt > 500) moved = true
        current = sonyIndex
    }
    // (after the lines have taken the change: which one is bold, and so the room each will take)
    onCurrentChanged: if (!held) soon.restart()
    onTimedChanged: place.restart()
    onHasLinesChanged: if (hasLines) place.restart()
    Timer { id: soon; interval: 1; onTriggered: page.scrollToCurrent(false) }
    Timer { id: place; interval: 50; onTriggered: page.scrollToCurrent(true) }

    // the line being sung in the middle: where it will be once the lines growing and shrinking
    // have done so (their settled room)
    function settledMiddle(i) {
        var y = 0, it = lineRepeater.itemAt(i)
        for (var j = 0; j < i; j++) { var r = lineRepeater.itemAt(j); if (r) y += r.settled }
        return lineColumn.y + y + (it ? it.settled / 2 : 0)
    }
    function scrollToCurrent(now) {
        if (!timed || held || flick.dragging || flick.flicking || current < 0) return
        var y = settledMiddle(current) - flick.height / 2
        y = Math.max(0, Math.min(y, flick.contentHeight - flick.height))
        scroll.stop()
        // (out of sight, or far: a seek or a jump; placed at once, as Sony's own list did)
        if (now || Math.abs(y - flick.contentY) > flick.height) { flick.contentY = y; return }
        if (Math.abs(y - flick.contentY) < 1) return
        scroll.to = y
        scroll.start()
    }
    NumberAnimation { id: scroll; target: flick; property: "contentY"; duration: 400; easing.type: Easing.InOutQuad }
    property bool held: false
    Timer { id: hold; interval: 4000; onTriggered: { page.held = false; page.scrollToCurrent(false) } }
    // a tap on a line (content y): Sony's index jump, as Sony's own list allowed it
    function lineAt(y) {
        var cy = y - lineColumn.y
        if (cy < 0 || cy >= lineColumn.height) return -1
        var lo = 0, hi = lineRepeater.count - 1, i = -1
        while (lo <= hi) {
            var mid = (lo + hi) >> 1, it = lineRepeater.itemAt(mid)
            if (it && it.y <= cy) { i = mid; lo = mid + 1 } else hi = mid - 1
        }
        return i
    }
    function tapAt(y) {
        var i = lineAt(y)
        if (!disp || !jumps || i < buffer || i >= lineRepeater.count - buffer) return
        held = false
        hold.stop()
        disp.indexJump(i)
    }

    // the lines under the header, rising and fading in
    Item {
        id: words
        objectName: "patchmanSyncLyricsWords"
        y: page.headHeight
        width: page.width
        height: page.height - page.headHeight
        opacity: Math.min(1, page.lp * 1.4)
        transform: Translate { y: (1 - page.lp) * 160 }
        Flickable {
            id: flick
            objectName: "patchmanSyncLyricsList"
            anchors.fill: parent
            visible: page.hasLines
            // half the view empty above the first line and below the last (less Sony's own empty
            // lines there), so that each can come to the middle
            readonly property real pad: Math.max(0, height / 2 - page.buffer * page.blankHeight)
            contentHeight: lineColumn.height + 2 * pad
            interactive: contentHeight > height
            boundsBehavior: Flickable.StopAtBounds
            clip: true
            onMovementStarted: { scroll.stop(); page.held = true; hold.stop(); if (page.disp) page.disp.scrolled() }
            onMovementEnded: if (page.held) hold.restart()
            // (not while a line grows or shrinks: its place is where it will settle)
            onContentHeightChanged: if (page.timed && !scroll.running) page.scrollToCurrent(true)
            Column {
                id: lineColumn
                objectName: "patchmanSyncLyricsLines"
                y: flick.pad
                width: flick.width
                Repeater {
                    id: lineRepeater
                    model: page.lyricModel
                    onCountChanged: page.reset()
                    Item {
                        id: row
                        objectName: "patchmanSyncLyricsLine"
                        width: lineColumn.width
                        readonly property string text: model.list_data !== undefined && model.list_data !== null ? String(model.list_data) : ""
                        readonly property bool blank: text === ""
                        readonly property bool sung: page.timed && index === page.current && !blank
                        // 0 a line, 1 the line being sung; in between while it grows or shrinks
                        property real k: sung ? 1 : 0
                        Behavior on k { NumberAnimation { duration: 320; easing.type: Easing.OutCubic } }
                        readonly property real boldHeight: bold.item ? bold.item.height : plain.height
                        height: blank ? page.blankHeight : plain.height + (boldHeight - plain.height) * k
                        // the room it will take once it has grown or shrunk
                        readonly property real settled: blank ? page.blankHeight : (sung ? boldHeight : plain.height)
                        SCmnLabel {
                            id: plain
                            objectName: "patchmanSyncLyricsLinePlain"
                            x: 40
                            y: (row.height - height) / 2
                            width: row.width - 80
                            visible: !row.blank && row.k < 1
                            opacity: Math.max(0, 1 - row.k * 1.6)
                            scale: 1 + (page.grow - 1) * row.k
                            horizontalAlignment: Text.AlignHCenter
                            wrapMode: Text.Wrap
                            textFormat: Text.PlainText
                            lineHeightMode: Text.FixedHeight
                            lineHeight: 52
                            text: row.text
                            color: page.timed ? viewstyle.textcolor.L3 : viewstyle.textcolor.L1
                            font.pixelSize: page.lineSize
                            font.weight: Font.Light
                        }
                        // the bold text, only for the line being sung and while one shrinks back
                        Loader {
                            id: bold
                            x: 40
                            y: (row.height - height) / 2
                            active: row.sung || row.k > 0
                            opacity: Math.min(1, row.k * 1.6)
                            scale: 1 / page.grow + (1 - 1 / page.grow) * row.k
                            sourceComponent: SCmnLabel {
                                objectName: "patchmanSyncLyricsLineSung"
                                width: row.width - 80
                                horizontalAlignment: Text.AlignHCenter
                                wrapMode: Text.Wrap
                                textFormat: Text.PlainText
                                lineHeightMode: Text.FixedHeight
                                lineHeight: 68
                                text: row.text
                                color: viewstyle.textcolor.L1
                                font.pixelSize: page.currentSize
                                font.weight: Font.Bold
                            }
                        }
                    }
                }
            }
            // a tap on a line: Sony's index jump (a drag scrolls)
            MouseArea {
                parent: flick.contentItem
                width: flick.width
                height: Math.max(flick.contentHeight, flick.height)
                onClicked: page.tapAt(mouse.y)
            }
        }
        // Sony's own fades at the edges of a list, and its scroll indicator
        Image {
            anchors { left: flick.left; top: flick.top }
            visible: flick.visible && !flick.atYBeginning
            source: "qrc:/ic_audio_play_popup_mask_upper_40.png"
        }
        Image {
            anchors { left: flick.left; bottom: flick.bottom }
            visible: flick.visible && !flick.atYEnd
            source: "qrc:/ic_audio_play_popup_mask_lower_40.png"
        }
        SCmnScrollIndicator {
            anchors { top: flick.top; bottom: flick.bottom; right: flick.right; rightMargin: 8 }
            flickable: flick
            visible: flick.visible && flick.height < flick.contentHeight
        }
        // no lyrics, or a file Sony could not read: Sony's own words for it
        SCmnLabel {
            objectName: "patchmanSyncLyricsNone"
            x: (words.width - width) / 2
            y: (words.height - height) / 2
            width: 440
            visible: !page.hasLines && page.noneText !== ""
            horizontalAlignment: Text.AlignHCenter
            wrapMode: Text.Wrap
            textFormat: Text.PlainText
            text: page.noneText
            color: viewstyle.textcolor.L2
            font.pixelSize: viewstyle.textsize.M
        }
    }

    // ---- the header -------------------------------------------------------------------------
    // Sony's cover of the song, from its place on Sony's player screen to the corner
    Item {
        id: art
        objectName: "patchmanSyncLyricsArt"
        readonly property var from: page.fromArt
        x: from ? page.mix(from.x, 20) : 20
        y: from ? page.mix(from.y, (page.headHeight - page.headArt) / 2) : (page.headHeight - page.headArt) / 2
        width: from ? page.mix(from.w, page.headArt) : page.headArt
        height: from ? page.mix(from.h, page.headArt) : page.headArt
        opacity: from ? 1 : page.lp
        visible: page.lp > 0
        // moving: at Sony's size, scaled (with Sony's loading picture for a song without a cover)
        CoverArt {
            objectName: "patchmanSyncLyricsArtMoving"
            width: page.artSize
            height: page.artSize
            scale: page.artSize > 0 ? art.height / page.artSize : 1
            transformOrigin: Item.TopLeft
            smooth: true
            loading_image_path: "qrc:/ic_audio_play_loading_jacket_picture.png"
            // (as Sony's player screen gives its own: the song's entry while it is active)
            contents_id: page.artSize > 0 ? page.songEntry : ""
            update_db_counter: page.dbCounter
        }
        // at rest: one at the header's size over it (nothing shown until it has come)
        CoverArt {
            objectName: "patchmanSyncLyricsArtStill"
            width: page.headArt
            height: page.headArt
            visible: page.lp === 1
            loading_image_path: ""
            contents_id: page.songEntry
            update_db_counter: page.dbCounter
        }
    }
    Item {
        id: head
        objectName: "patchmanSyncLyricsHead"
        width: page.width
        height: page.headHeight
        visible: page.lp > 0
        Column {
            id: headWords
            x: 20 + page.headArt + 16
            y: (page.headHeight - height) / 2
            width: headPlay.endX - 12 - x
            // (rising into place as they fade in: only words that do not move here from Sony's)
            transform: Translate { y: page.fromTitle || page.fromArtist ? 0 : (1 - page.lp) * 24 }
            SCmnLabel {
                id: headTitle
                objectName: "patchmanSyncLyricsHeadTitle"
                opacity: page.fromTitle ? 1 - page.handOver : page.fadeIn
                width: headPlay.endX - 12 - 20 - page.headArt - 16
                height: 38
                verticalAlignment: Text.AlignVCenter
                elide: Text.ElideRight
                textFormat: Text.PlainText
                text: page.meta ? String(page.meta.play_title || "") : ""
                color: viewstyle.textcolor.L1
                font.pixelSize: viewstyle.textsize.M
                font.weight: Font.Normal
            }
            SCmnLabel {
                id: headArtist
                objectName: "patchmanSyncLyricsHeadArtist"
                opacity: page.fromArtist ? 1 - page.handOver : page.fadeIn
                width: headPlay.endX - 12 - 20 - page.headArt - 16
                height: 30
                visible: text !== ""
                verticalAlignment: Text.AlignVCenter
                elide: Text.ElideRight
                textFormat: Text.PlainText
                text: page.meta ? String(page.meta.artist_name || "") : ""
                color: viewstyle.textcolor.L2
                font.pixelSize: viewstyle.textsize.S
                font.weight: Font.Light
            }
        }
        // back to Sony's player screen: a tap on the cover or the words
        MouseArea {
            objectName: "patchmanSyncLyricsHeadBack"
            width: headPlay.endX - 4
            height: page.headHeight
            enabled: page.lp > 0.99 && !page.closing   // (open: a tap in the last frame counts)
            onClicked: page.close()
        }
    }
    // the play button, from its place among Sony's transport buttons to the header's right
    TransportButton {
        id: headPlay
        objectName: "patchmanSyncLyricsPlay"
        readonly property var from: page.fromPlay
        readonly property real endX: page.width - 20 - page.headArt
        x: from ? page.mix(from.x, endX) : endX
        y: from ? page.mix(from.y, (page.headHeight - page.headArt) / 2) : (page.headHeight - page.headArt) / 2
        size: from ? page.mix(Math.min(from.w, from.h), page.headArt) : page.headArt
        opacity: from ? 1 : page.lp
        visible: page.lp > 0
        glyph: page.playing ? "pause" : "play"
        normalSource: "file:/opt2/appresouce/" + (page.playing ? "btn_audio_pause_normal.png" : "btn_audio_play_normal.png")
        pressedSource: "file:/opt2/appresouce/" + (page.playing ? "btn_audio_pause_pressed.png" : "btn_audio_play_pressed.png")
        onTapped: {
            if (!page.controls) page.findSony()
            if (page.controls) page.controls.playButtonClicked()
        }
    }
}
