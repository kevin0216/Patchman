import QtQuick 2.3
import "qrc:/components"
import "qrc:/parts"
import "qrc:/framework"
import "qrc:/"
import "../btrx"

// Display Lyrics in Sony's player, like the network player's lyrics
Item {
    id: page
    objectName: "patchmanSyncLyrics"
    property var disp: null      // Sony's SyncLyricDisp
    property var priv: null      // its private p (line_buffer, line_spacing, is_enable_index_jump)
    // Page top below the status bar (54 px)
    property real pageTop: 0
    // Sony's player screen with the song and its window (tests set them)
    property var source: shownScreen(typeof cassetteMainWindow !== "undefined" && cassetteMainWindow ? cassetteMainWindow.cassetteMetadataSource : null,
                                     typeof gridArea !== "undefined" && gridArea ? gridArea.cache : null)
    // Player screen on display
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
    // Keep Sony's buttons in player-screen form while the page is up
    function holdControls() {
        var c = findIn(playerWindow, function (it) { return typeof it.playButtonClicked === "function" && typeof it.nextButtonClicked === "function" })
        var mode = c && c.properties ? c.properties.dispMode : undefined
        console.log("patchman: lyrics page: Sony's buttons in mode " + mode + ", " + (c ? c.height : "-") + " px, screen "
                    + (typeof screenController !== "undefined" && screenController ? screenController.screenID : "-"))
        if (c && c.pmEffect !== undefined && !c.pmEffect) c.pmEffect = true
    }

    /////////////////////////////
    // Page and opening motion //
    /////////////////////////////
    readonly property real headHeight: 104
    readonly property real headArt: 72
    property real lp: 0
    Behavior on lp { NumberAnimation { id: lpAnim; duration: 380; easing.type: Easing.InOutCubic } }
    function mix(a, b) { return a + (b - a) * lp }
    readonly property real fadeOut: Math.max(0, 1 - lp * 1.6)
    readonly property real fadeIn: Math.max(0, lp * 1.6 - 0.6)
    // Sony's cover, title, artist and play button spots (page coords)
    property var fromArt: null
    // Fixed at Sony's cover size, so it comes from Qt's cache
    property int artSize: 0
    readonly property var songEntry: source && source.is_activated ? source.entry_id : ""
    readonly property int dbCounter: source ? source.update_db_counter || 0 : 0
    property var fromTitle: null
    property var fromArtist: null
    property var fromPlay: null
    property var controls: null   // Sony's transport buttons (BasicPlayerControls)
    property var fromControls: null
    property var fromMeta: null   // Sony's time bar, title and artist (PlayerMetaDataArea)
    // Stills of Sony's pieces to animate
    readonly property bool pieces: !!fromMeta && !!fromTitle && !!fromControls && !!fromPlay
    // stills taken while the page moves
    readonly property bool snap: lp > 0 && lp < 1
    // a frame later, once sizes and positions are set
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
    // Back or header tap: backwards, then Sony's own Back
    function close() {
        if (closing) return
        closing = true
        findSony()
        lp = 0
        closed.restart()
    }
    Timer { id: closed; interval: 420; onTriggered: if (page.disp) page.disp.backButtonClicked() }
    onLpChanged: if (closing && lp === 0 && closed.running) { closed.stop(); if (disp) disp.backButtonClicked() }

    // first visible item under root that test accepts (depth first, bounded)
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
    // Header: Sony's song and play state
    readonly property var meta: source && source.meta_data ? source.meta_data : null
    readonly property bool playing: !!(playerWindow && playerWindow.basicPlayerControls && playerWindow.basicPlayerControls["playState"])

    // Block taps through, sized from the page itself
    MouseArea { width: page.width; height: page.height }
    // Sony's screen going black under what moves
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
    // Sony's time bar and side buttons as stills, sinking and fading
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
            readonly property real above: 8   // from where the black starts (the knob reaches above)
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
            // [x from, x to] of Sony's buttons, in its own coords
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
                live: false   // taken when it gets its item (scheduleUpdate)
                onSourceItemChanged: if (sourceItem) scheduleUpdate()
            }
        }
    }
    // Sony's title and artist moving and shrinking into the header
    readonly property real handOver: lp < 0.8 ? 1 : Math.max(0, (1 - lp) / 0.2)
    Repeater {
        model: [[page.fromTitle, headTitle], [page.fromArtist, headArtist]]
        SCmnLabel {
            readonly property var from: modelData[0]
            readonly property Item to: modelData[1]
            readonly property real fromSize: from && from.it.font ? from.it.font.pixelSize : to.font.pixelSize
            readonly property real k: page.mix(1, to.font.pixelSize / fromSize)
            // Sony's centred in its row, the header's from its left
            readonly property real startWidth: Math.min(implicitWidth, page.width - 16)
            readonly property real startLeft: from ? (from.w > page.width ? page.width / 2 : from.x + from.w / 2) - startWidth / 2 : 0
            // header label spot (its column, at rest)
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

    ///////////
    // Lines //
    ///////////
    readonly property var lyricModel: disp ? disp.lyric_list : null
    readonly property int sonyIndex: disp ? disp.target_current_index : -1
    readonly property bool jumps: !!priv && !!priv.is_enable_index_jump
    readonly property int buffer: priv && priv.line_buffer !== undefined ? priv.line_buffer : 3
    // Sony's empty lines keep Sony's height
    readonly property int blankHeight: priv && priv.line_spacing ? priv.line_spacing : 78
    // what Sony's lyricDisp* calls said last
    readonly property int sonyState: disp && disp.pm_state !== undefined ? disp.pm_state : -1
    readonly property bool sonyTimed: !!disp && !!disp.pm_timed
    onSonyStateChanged: console.log("patchman: lyrics page: Sony's state " + sonyState + ", timed " + sonyTimed)
    onSonyTimedChanged: console.log("patchman: lyrics page: Sony's state " + sonyState + ", timed " + sonyTimed)
    readonly property bool hasLines: sonyState === 3
    readonly property string noneText: !priv ? "" : sonyState === 1 ? String(priv.no_lyric || "")
                                       : sonyState === 2 ? String(priv.invalid_lyric || "") : ""
    // timed: Sony scrolls, allows jumps, or moved its line since they came
    property bool moved: false
    readonly property bool timed: sonyTimed || jumps || moved
    property int current: -1
    readonly property int lineSize: viewstyle.textsize.M
    readonly property int currentSize: viewstyle.textsize.LL || (viewstyle.textsize.L + 6)
    readonly property real grow: currentSize / lineSize

    // New lyrics: untimed and at the top until Sony moves its line
    property double cameAt: 0
    function reset() { moved = false; cameAt = Date.now(); current = sonyIndex; held = false; hold.stop(); scroll.stop(); flick.contentY = 0; place.restart() }
    onLyricModelChanged: reset()
    onSonyIndexChanged: {
        if (sonyIndex !== current && current >= 0 && lyricModel && Date.now() - cameAt > 500) moved = true
        current = sonyIndex
    }
    // after the lines take the change
    onCurrentChanged: if (!held) soon.restart()
    onTimedChanged: place.restart()
    onHasLinesChanged: if (hasLines) place.restart()
    Timer { id: soon; interval: 1; onTriggered: page.scrollToCurrent(false) }
    Timer { id: place; interval: 50; onTriggered: page.scrollToCurrent(true) }

    // keep the sung line in the middle, at its settled position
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
        // If out of sight or far, then place at once
        if (now || Math.abs(y - flick.contentY) > flick.height) { flick.contentY = y; return }
        if (Math.abs(y - flick.contentY) < 1) return
        scroll.to = y
        scroll.start()
    }
    NumberAnimation { id: scroll; target: flick; property: "contentY"; duration: 400; easing.type: Easing.InOutQuad }
    property bool held: false
    Timer { id: hold; interval: 4000; onTriggered: { page.held = false; page.scrollToCurrent(false) } }
    // tap on a line (content y): Sony's index jump, if allowed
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

    // Lines under the header, rising and fading in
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
            // Half a view empty at both ends, so any line can reach the middle
            readonly property real pad: Math.max(0, height / 2 - page.buffer * page.blankHeight)
            contentHeight: lineColumn.height + 2 * pad
            interactive: contentHeight > height
            boundsBehavior: Flickable.StopAtBounds
            clip: true
            onMovementStarted: { scroll.stop(); page.held = true; hold.stop(); if (page.disp) page.disp.scrolled() }
            onMovementEnded: if (page.held) hold.restart()
            // not while a line grows or shrinks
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
                        // 0 a line, 1 the sung line, in between while animating
                        property real k: sung ? 1 : 0
                        Behavior on k { NumberAnimation { duration: 320; easing.type: Easing.OutCubic } }
                        readonly property real boldHeight: bold.item ? bold.item.height : plain.height
                        height: blank ? page.blankHeight : plain.height + (boldHeight - plain.height) * k
                        // settled height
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
                        // bold text, only for the sung line and one shrinking back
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
            // tap on a line: Sony's index jump (a drag scrolls)
            MouseArea {
                parent: flick.contentItem
                width: flick.width
                height: Math.max(flick.contentHeight, flick.height)
                onClicked: page.tapAt(mouse.y)
            }
        }
        // Sony's edge fades and scroll indicator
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
        // no lyrics, or a file Sony couldn't read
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

    ////////////
    // Header //
    ////////////
    // Sony's cover, moving from the player screen to the corner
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
        // moving: at Sony's size, scaled
        CoverArt {
            objectName: "patchmanSyncLyricsArtMoving"
            width: page.artSize
            height: page.artSize
            scale: page.artSize > 0 ? art.height / page.artSize : 1
            transformOrigin: Item.TopLeft
            smooth: true
            loading_image_path: "qrc:/ic_audio_play_loading_jacket_picture.png"
            // as Sony's player screen gives it
            contents_id: page.artSize > 0 ? page.songEntry : ""
            update_db_counter: page.dbCounter
        }
        // at rest: one at the header's size over it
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
            // only words not moved from Sony's rise into place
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
        // tap on the cover or words: back to Sony's player screen
        MouseArea {
            objectName: "patchmanSyncLyricsHeadBack"
            width: headPlay.endX - 4
            height: page.headHeight
            enabled: page.lp > 0.99 && !page.closing   // open (a tap in the last frame counts)
            onClicked: page.close()
        }
    }
    // Play button, flying from Sony's buttons to the header's right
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
