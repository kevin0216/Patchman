import QtQuick 2.3
import QtTest 1.0
import "lyrics"
import "i18n/Tr.js" as Tr

// Host test for timed lyrics in Sony's player (r50, ui/lyrics): Display Lyrics as the network
// player's Lyrics page (SyncLyrics.qml: its opening from Sony's player screen and closing back, its
// header and play button, the line being sung growing in, Sony's index jump) and
// Look up lyrics (LyricsLookup.qml: the song to netplayd as lrc.N, its answer shown). Run from the
// fixture prepare-net.py writes, with QML_XHR_ALLOW_FILE_READ=1 and QML_XHR_ALLOW_FILE_WRITE=1;
// netplayd is played by files in state/.
Item {
    id: root
    width: 480
    height: 800
    readonly property string dir: Qt.resolvedUrl("state/")
    property QtObject viewstyle: QtObject {
        property string empty_string: ""
        property string font_family: ""
        property var textsize: ({ LL: 36, L: 30, M: 26, S: 22, SS: 18 })
        property var textcolor: ({ L1: "#ffffff", L2: "#b4b4b4", L3: "#646464", Y1: "#ffd200" })
        property var bgcolor: ({ D1: "#000000" })
    }
    function put(name, text) {
        var x = new XMLHttpRequest()
        x.open("PUT", dir + name)
        x.send(text)
    }
    property var files: ({})
    function fetch(name) {
        var x = new XMLHttpRequest()
        x.onreadystatechange = function () {
            if (x.readyState === XMLHttpRequest.DONE) { var f = files; f[name] = x.responseText; files = f }
        }
        x.open("GET", dir + name + "?r=" + Date.now())
        x.send()
    }
    function findAll(item, name, out) {
        out = out || []
        if (!item) return out
        if (item.objectName === name && out.indexOf(item) < 0) out.push(item)
        var kids = item.children || []
        for (var i = 0; i < kids.length; i++) findAll(kids[i], name, out)
        if (item.contentItem) findAll(item.contentItem, name, out)
        return out
    }

    // Sony's SyncLyricDisp as patched (0x635fb6) and as SyncLyrics.qml sees it: its lyrics (3 empty
    // lines at each end, as Sony's player gives them), the line it follows, its private p (with
    // Sony's words for no lyrics and for an unreadable file), the functions Sony's player calls as
    // the patch has them (only what they are told is kept: pm_state, pm_timed, the line, the jump)
    // and its signals; no popup of Sony's (the patch leaves it out); the page above its navigation
    // bar (56)
    Component {
        id: sonyPopup
        Item {
            id: disp
            width: 480
            height: 746
            property alias lyric_list: lyricList
            property int sync_lyric_current_index: 0
            property int target_current_index: 0
            property int pm_state: 0
            property bool pm_timed: false
            property int jumped: -1
            property int scrolls: 0
            property int backs: 0
            signal indexJump(int index)
            signal scrolled()
            signal backButtonClicked()
            onIndexJump: jumped = index
            onScrolled: scrolls++
            onBackButtonClicked: backs++
            property QtObject p: QtObject {
                property int line_spacing: 78
                property int line_buffer: 3
                property bool is_enable_index_jump: false
                property string no_lyric: "No lyrics data."
                property string invalid_lyric: "The lyrics file is not valid."
            }
            function pmShow(s, timed, jumps) {
                pm_state = s
                if (timed !== undefined) pm_timed = timed
                if (jumps !== undefined) p.is_enable_index_jump = jumps
                target_current_index = sync_lyric_current_index
            }
            function lyricDispEmpty() { pmShow(1, false, false) }
            function lyricDispInvalid() { pmShow(2, false, false) }
            function lyricDispInit() { pmShow(0, false, false) }
            function lyricDispScrollPositionReset() { pmShow(3, false, false) }
            function lyricDispNotScroll() { pmShow(3) }
            function lyricDispScrollAnimationOff() { pmShow(3, true, true) }
            function lyricDispScrollAnimationOn() { pmShow(3, true) }
            ListModel { id: lyricList }
            // the song's lyrics, from the top (as Sony's player shows lyrics that came)
            function fill(lines) {
                lyricList.clear()
                var rows = ["", "", ""].concat(lines).concat(["", "", ""])
                for (var i = 0; i < rows.length; i++) lyricList.append({ list_data: rows[i] })
                lyricDispScrollPositionReset()
            }
        }
    }
    // Sony's player screen (its song, its cover, its title and artist) and window (its play state
    // and transport buttons), where the page finds them
    Component {
        id: sonyScreen
        Item {
            width: 480
            height: 746
            property var meta_data: ({ play_title: "Song A", artist_name: "Artist", album_name: "Album" })
            property bool is_activated: true
            property var entry_id: 42
            property int update_db_counter: 3
            Item { y: 54; width: 480; height: 408
                Item { objectName: "sonyCover"; x: 90; y: 54; width: 300; height: 300
                       property string contents_id: "42"; property string loading_image_path: "x.png" } }
            // its metadata area (PlayerMetaDataArea): the time bar, then the title and artist
            Item {
                objectName: "sonyMeta"
                y: 420; width: 480; height: 140
                property string playTitle: "Song A"
                function resetScrubBarValue() {}
                Rectangle { objectName: "sonyTimeBar"; y: 20; width: 480; height: 4; color: "white" }
                Text { objectName: "sonyTitle"; y: 50; width: 480; height: 46; text: "Song A"; font.pixelSize: 36; horizontalAlignment: Text.AlignHCenter }
                Text { objectName: "sonyArtist"; y: 100; width: 480; height: 36; text: "Artist"; font.pixelSize: 30; horizontalAlignment: Text.AlignHCenter }
            }
        }
    }
    Component {
        id: sonyWindow
        Item {
            width: 480
            height: 746
            property var basicPlayerControls: ({ playState: true })
            property alias plays: controls.plays
            Item {
                id: controls
                y: 570; width: 480; height: 120
                // Sony's mode for its lyrics screen (the mini player's, 0) and the r39 switch (0x5ec469)
                property var properties: ({ dispMode: 0 })
                property bool pmEffect: false
                property int plays: 0
                signal playButtonClicked()
                signal nextButtonClicked()
                onPlayButtonClicked: plays++
                Item { objectName: "sonyPlay"; x: 185; y: 5; width: 110; height: 110
                       function getLoadImgSource() { return "" } }
            }
        }
    }
    Component {
        id: syncComponent
        SyncLyrics { width: 480; height: 746 - 56 }
    }
    Component {
        id: lookupComponent
        LyricsLookup { }
    }
    Component {
        id: markComponent
        LyricsMark { }
    }
    // Sony's player window with its navigation bar (0x5ef44c: option(int), optionMenuModel: Sony's rows)
    Component {
        id: navWindow
        Item {
            width: 480; height: 800
            property alias bar: bar
            Item {
                y: 728; width: 480; height: 72
                Item {
                    id: bar
                    objectName: "NavigationBar"
                    anchors.fill: parent
                    property int sent: 0
                    property int last: -1
                    signal option(int index)
                    onOption: { sent++; last = index }
                    property QtObject optionMenuModel: QtObject {
                        property var rows: [["ic_option_setting", 1, 0], ["ic_option_show_lyrics", 2, 9],
                                            ["ic_option_detail", 1, 4], ["ic_option_show_lyrics", 1, 5]]
                        function count() { return rows.length }
                        function level(i) { return rows[i][1] }
                        function coverIcon(i) { return "qrc:/assets/images/" + rows[i][0] + ".png" }
                        function listIndex(i) { return rows[i][2] }
                    }
                }
            }
        }
    }
    // the main window's Loader of the power menu (its lyricsSaved: Look up lyrics' saves so far)
    QtObject {
        id: pmPower
        property QtObject item: QtObject { property int lyricsSaved: 0 }
    }

    TestCase {
        name: "Lyrics"
        when: windowShown
        property var made: []
        function cleanup() {
            for (var i = 0; i < made.length; i++) if (made[i]) made[i].destroy()
            made = []
            Tr.force("")
        }
        function popup(lines, opts) {
            opts = opts || {}
            var screen = sonyScreen.createObject(root), win = sonyWindow.createObject(root)
            var d = sonyPopup.createObject(root)
            d.fill(lines)
            var s = syncComponent.createObject(d, { source: opts.noSony ? null : screen, playerWindow: opts.noSony ? null : win })
            s.attach(d, d.p)
            made.push(d, screen, win)
            tryVerify(function () { return findAll(s, "patchmanSyncLyricsLines")[0].height > 0 }, 1000)   // (laid out)
            return { disp: d, view: s, screen: screen, win: win }
        }
        function opened(t) { tryVerify(function () { return t.view.lp === 1 }, 1500) }   // (exactly: compare() is fuzzy)
        function lineItems(view) { return findAll(view, "patchmanSyncLyricsLine") }
        function sungTexts(view) { return findAll(view, "patchmanSyncLyricsLineSung").map(function (t) { return t.text }) }
        function near(a, b) { return Math.abs(a - b) < 1.5 }
        // the page halfway through its opening or closing (polled finely: about 60 ms of it)
        function halfway(view) {
            for (var i = 0; i < 300; i++) {
                if (view.lp > 0.3 && view.lp < 0.7) return true
                wait(5)
            }
            return false
        }

        function test_01_the_page_opens_from_sonys_player_screen() {
            var t = popup(["Line 0", "Line 1"])
            // the player screen on display, not the one the main window falls back to
            var hidden = { meta_data: {}, is_activated: false }, shown = { meta_data: {}, is_activated: true }
            compare(t.view.shownScreen(hidden, { MusicPlayer: hidden, MusicPlayerLevelMeter: shown }), shown)
            compare(t.view.shownScreen(shown, { MusicPlayer: hidden }), shown)
            compare(t.view.shownScreen(hidden, { MusicPlayer: hidden }), hidden)
            compare(t.view.shownScreen(null, null), null)
            compare(t.view.sonyState, 3)               // Sony's lines (its own popup is not made)
            compare(t.view.lp, 0)
            compare(t.view.pageTop, 54)                    // below the status bar: Sony's screen is at the top
            t.disp.y = 20
            t.view.attach(t.disp, t.disp.p)
            compare(t.view.pageTop, 34)
            t.disp.y = 0
            // where it starts: Sony's cover, title and play button, in the page's coordinates
            tryVerify(function () { return !!t.view.fromArt }, 1000)
            verify(near(t.view.fromArt.x, 90) && near(t.view.fromArt.y, 108) && t.view.fromArt.w === 300)
            verify(near(t.view.fromTitle.y, 470) && t.view.fromTitle.it.text === "Song A")
            verify(near(t.view.fromArtist.y, 520))
            verify(near(t.view.fromPlay.x, 185) && near(t.view.fromPlay.y, 575))
            verify(!!t.view.controls)
            // Sony's buttons kept as on its player screen (its lyrics screen would make them the mini player's)
            verify(t.win.children[0].pmEffect)
            verify(near(t.view.fromMeta.y, 420) && near(t.view.fromControls.y, 570) && t.view.pieces)
            // halfway: the cover between its place and the corner
            verify(halfway(t.view))
            var art = findAll(t.view, "patchmanSyncLyricsArt")[0]
            verify(art.width < 300 && art.width > 72 && art.x > 20 && art.x < 90)
            // the moving cover keeps Sony's size (Sony's CoverArt asks again at another), scaled;
            // the one at the header's size only at rest
            var moving = findAll(t.view, "patchmanSyncLyricsArtMoving")[0]
            var still = findAll(t.view, "patchmanSyncLyricsArtStill")[0]
            verify(moving.width === 300 && moving.height === 300 && near(moving.scale * 300, art.height))
            compare(moving.contents_id, "42")
            verify(!still.visible)
            opened(t)
            verify(near(art.x, 20) && near(art.y, 16) && near(art.width, 72) && near(art.height, 72))
            verify(moving.width === 300 && near(moving.scale * 300, 72))
            verify(still.visible && still.width === 72 && still.contents_id === "42" && still.loading_image_path === "")
            var play = findAll(t.view, "patchmanSyncLyricsPlay")[0]
            verify(near(play.x, 480 - 20 - 72) && near(play.y, 16) && near(play.width, 72))
            compare(findAll(t.view, "patchmanSyncLyricsHeadTitle")[0].text, "Song A")
            compare(findAll(t.view, "patchmanSyncLyricsHeadArtist")[0].text, "Artist")
            var words = findAll(t.view, "patchmanSyncLyricsWords")[0]
            compare(words.y, 104)
            compare(words.height, 746 - 56 - 104)
            compare(words.opacity, 1)
        }

        function test_01b_sonys_title_moves_into_the_header_and_its_buttons_sink() {
            var t = popup(["Line 0", "Line 1"])
            tryVerify(function () { return t.view.pieces }, 1000)
            verify(halfway(t.view))
            var lp = t.view.lp
            // black at once from the time bar down (Sony's pieces stand in there), above it fading
            compare(findAll(t.view, "patchmanSyncLyricsBackLow")[0].opacity, 1)
            compare(findAll(t.view, "patchmanSyncLyricsBackLow")[0].y, 420 - 8)
            verify(findAll(t.view, "patchmanSyncLyricsBackTop")[0].opacity > 0.5)
            // Sony's time bar and its buttons left and right of the play button, as stills, sinking and fading
            var sinking = findAll(t.view, "patchmanSyncLyricsSinking")[0]
            verify(sinking.visible && sinking.opacity < 1)
            var time = findAll(t.view, "patchmanSyncLyricsTimeBar")[0]
            verify(time.sourceItem !== null && time.y === 412 && time.height === 470 - 420 + 8)
            var buttons = findAll(t.view, "patchmanSyncLyricsButtons")
            compare(buttons.length, 2)
            verify(buttons[0].x === 0 && buttons[0].width === 185 && buttons[1].x === 295 && buttons[1].width === 185)
            verify(buttons[0].sourceItem === t.view.controls && buttons[0].y === 570)
            // Sony's title on its way into the header: between, shrinking, the header's not yet shown
            var moving = findAll(t.view, "patchmanSyncLyricsTravelling").filter(function (m) { return m.visible })
            compare(moving.length, 2)
            var title = moving[0], head = findAll(t.view, "patchmanSyncLyricsHeadTitle")[0]
            compare(title.text, "Song A")
            verify(title.scale < 1 && title.scale > head.font.pixelSize / 36)
            var mid = title.y + title.height * title.scale / 2
            verify(mid < 470 + 23 && mid > 37, "title's middle " + mid)
            compare(head.opacity, 0)
            // at rest: the header's own words where the moving ones ended; the stills let go
            opened(t)
            verify(!title.visible && head.opacity === 1)
            verify(!sinking.visible && time.sourceItem === null)
            // closing: the stills taken again, the words on their way back
            t.view.close()
            verify(halfway(t.view))
            verify(sinking.visible && time.sourceItem !== null && title.visible)
        }

        function test_02_untimed_lines_white_and_no_lyrics_in_sonys_words() {
            var lines = []
            for (var i = 0; i < 20; i++) lines.push("Line " + i)
            var t = popup(lines)
            opened(t)
            tryCompare(t.view, "current", 0)
            verify(!t.view.timed)
            var rows = lineItems(t.view)
            compare(rows.length, 26)
            compare(rows[0].height, 78)                // Sony's empty lines keep Sony's height
            compare(rows[3].text, "Line 0")
            var plain = findAll(t.view, "patchmanSyncLyricsLinePlain")
            compare(String(plain[3].color), "#ffffff") // untimed: every line white, as Sony's
            compare(sungTexts(t.view).length, 0)
            var none = findAll(t.view, "patchmanSyncLyricsNone")[0]
            verify(!none.visible)
            // a song without lyrics: Sony's words for it, the lines hidden
            t.disp.lyricDispEmpty()
            verify(!findAll(t.view, "patchmanSyncLyricsList")[0].visible)
            verify(none.visible)
            compare(none.text, "No lyrics data.")
            verify(findAll(t.view, "patchmanSyncLyricsHead")[0].visible)   // the header stays
            // an unreadable lyrics file: Sony's words for that
            t.disp.lyricDispInvalid()
            compare(none.text, "The lyrics file is not valid.")
            // between songs (Sony's Init): neither
            t.disp.lyricDispInit()
            verify(!none.visible && !findAll(t.view, "patchmanSyncLyricsList")[0].visible)
        }

        function test_02b_sonys_calls_say_timed_or_not() {
            var lines = []
            for (var i = 0; i < 20; i++) lines.push("Line " + i)
            var t = popup(lines)
            opened(t)
            verify(!t.view.timed)
            // Sony scrolls to the line it follows (a timed file opened mid-song, even paused):
            // timed at once, bold, and a tap may jump
            t.disp.sync_lyric_current_index = 8
            t.disp.lyricDispScrollAnimationOff()
            verify(t.view.timed && t.view.jumps)
            tryCompare(t.view, "current", 8)
            tryVerify(function () { return sungTexts(t.view).indexOf("Line 5") >= 0 }, 1000)
            // the next line, with Sony's animation; then one without scrolling (a finger on the words)
            t.disp.sync_lyric_current_index = 9
            t.disp.lyricDispScrollAnimationOn()
            tryCompare(t.view, "current", 9)
            t.disp.sync_lyric_current_index = 10
            t.disp.lyricDispNotScroll()
            tryCompare(t.view, "current", 10)
            verify(t.view.timed)
            // other lyrics from the top: untimed until Sony scrolls them, no jump
            t.disp.sync_lyric_current_index = 0
            t.disp.fill(["A", "B"])
            tryVerify(function () { return !t.view.timed && !t.view.jumps }, 1000)
            compare(sungTexts(t.view).length, 0)
        }

        function test_03_the_line_being_sung_grows_in_and_scrolls_to_the_middle() {
            var lines = []
            for (var i = 0; i < 30; i++) lines.push("Line " + i)
            var t = popup(lines)
            opened(t)
            wait(200)                                   // (after the lyrics came)
            t.disp.target_current_index = 3
            tryVerify(function () { return t.view.timed }, 1000)
            tryCompare(t.view, "current", 3)
            tryVerify(function () { return sungTexts(t.view).indexOf("Line 0") >= 0 }, 1000)
            var plain = findAll(t.view, "patchmanSyncLyricsLinePlain")
            compare(String(plain[5].color), "#646464") // the others in Sony's third colour
            var rows = lineItems(t.view)
            var flick = findAll(t.view, "patchmanSyncLyricsList")[0]
            var lines_ = findAll(t.view, "patchmanSyncLyricsLines")[0]
            function middleOf(r) { return lines_.y + rows[r].y + rows[r].height / 2 - flick.contentY }
            // the first line too comes to the middle (the room left above it)
            tryVerify(function () { return rows[3].k > 0.99 && Math.abs(middleOf(3) - flick.height / 2) < 2 }, 1500)
            // the next line: it grows, the one before shrinks, the words scroll to keep it in the middle
            t.disp.target_current_index = 20
            tryVerify(function () { return rows[20].k > 0.99 && rows[3].k < 0.01 }, 1500)
            tryVerify(function () { return Math.abs(middleOf(20) - flick.height / 2) < 2 }, 1500)
        }

        function test_04_a_tap_is_sonys_index_jump_where_sony_allows_it() {
            var lines = []
            for (var i = 0; i < 30; i++) lines.push("Line " + i)
            var t = popup(lines)
            opened(t)
            var rows = lineItems(t.view)
            var lines_ = findAll(t.view, "patchmanSyncLyricsLines")[0]
            function at(r) { return lines_.y + rows[r].y + 5 }
            // not allowed yet (Sony's is_enable_index_jump): nothing
            t.view.tapAt(at(5))
            compare(t.disp.jumped, -1)
            t.disp.p.is_enable_index_jump = true
            verify(t.view.timed)
            compare(t.view.lineAt(at(5)), 5)
            t.view.tapAt(at(5))
            compare(t.disp.jumped, 5)
            // Sony's empty lines at the ends: nothing
            t.disp.jumped = -1
            t.view.tapAt(at(1))
            t.view.tapAt(at(rows.length - 2))
            compare(t.disp.jumped, -1)
        }

        function test_05_a_finger_holds_the_words() {
            var lines = []
            for (var i = 0; i < 40; i++) lines.push("Line " + i)
            var t = popup(lines)
            opened(t)
            t.disp.p.is_enable_index_jump = true
            t.disp.target_current_index = 4
            var flick = findAll(t.view, "patchmanSyncLyricsList")[0]
            wait(500)
            mouseDrag(flick, 200, 400, 0, -250)
            tryVerify(function () { return t.view.held }, 1000)
            verify(t.disp.scrolls > 0)                 // Sony told, as its own list tells it
            tryVerify(function () { return !flick.moving }, 3000)
            var y = flick.contentY
            t.disp.target_current_index = 5
            wait(600)
            compare(flick.contentY, y)                 // held: not followed
            // a new song's lyrics: not held, at the top, untimed until Sony moves
            t.disp.p.is_enable_index_jump = false
            t.disp.fill(["New"])
            verify(!t.view.held)
            verify(!t.view.timed)
        }

        function test_06_the_play_button_is_sonys() {
            var t = popup(["Line 0"])
            opened(t)
            var play = findAll(t.view, "patchmanSyncLyricsPlay")[0]
            compare(play.glyph, "pause")
            verify(String(play.normalSource).indexOf("btn_audio_pause_normal.png") > 0)
            mouseClick(play)
            compare(t.win.plays, 1)
            t.win.basicPlayerControls = ({ playState: false })
            compare(play.glyph, "play")
        }

        function test_07_back_and_the_header_close_it_backwards() {
            var t = popup(["Line 0"])
            opened(t)
            t.view.close()
            verify(halfway(t.view))
            compare(t.disp.backs, 0)                   // Sony's Back only once it is back
            tryCompare(t.disp, "backs", 1, 1500)
            compare(t.view.lp, 0)
            wait(600)
            compare(t.disp.backs, 1)                   // (once)
            // a tap on the header
            var u = popup(["Line 0"])
            opened(u)
            mouseClick(findAll(u.view, "patchmanSyncLyricsHeadBack")[0], 60, 50)
            tryCompare(u.disp, "backs", 1, 1500)
        }

        function test_08_without_sonys_screen_the_header_fades_in_in_place() {
            var t = popup(["Line 0"], { noSony: true })
            opened(t)
            verify(!t.view.fromArt && !t.view.fromPlay)
            var art = findAll(t.view, "patchmanSyncLyricsArt")[0]
            verify(near(art.x, 20) && near(art.width, 72))
            compare(art.opacity, 1)
            compare(findAll(t.view, "patchmanSyncLyricsHeadTitle")[0].text, "")
        }

        function test_09_look_up_sends_the_song_and_shows_the_answer() {
            put("sonylyrics.json", "")
            var song = Qt.createQmlObject('import QtQuick 2.3; QtObject { property var meta_data: ({ play_title: "Song\\nA", artist_name: "Artist", album_name: "Album" }); property real total_playback_time: 228400.4; property var entry_id: "1252" }', root)
            var l = lookupComponent.createObject(root, { dir: root.dir, source: song })
            made.push(l, song)
            Tr.force("ja")
            verify(!l.visible)
            l.lookUp()
            verify(l.busy)
            verify(l.visible)
            compare(l.message, "歌詞を検索しています…")
            tryVerify(function () { fetch("lrc.0"); return !!files["lrc.0"] && files["lrc.0"].indexOf(l.askId) > 0 }, 2000)
            var c = files["lrc.0"].split("\n")
            compare(c[0], "sonylyrics")
            compare(c[1], l.askId)
            compare(c.slice(2), ["Song A", "Artist", "Album", "228400", "1252", ""])
            // another ask's answer, then still looking: nothing yet
            put("sonylyrics.json", JSON.stringify({ id: "other", st: "saved", lines: 3 }))
            wait(900)
            verify(l.busy)
            put("sonylyrics.json", JSON.stringify({ id: l.askId, st: "looking" }))
            wait(900)
            verify(l.busy)
            put("sonylyrics.json", JSON.stringify({ id: l.askId, st: "saved", lines: 42, file: "01 Song A.lrc" }))
            tryVerify(function () { return !l.busy }, 2000)
            compare(l.message, "同期歌詞を保存しました（42行）。「歌詞表示」で表示できます。")
            Tr.force("")
            compare(l.answerText({ st: "untimed" }), "YouTube Music has this song's lyrics only without timing. Nothing was saved.")
            compare(l.answerText({ st: "nofile" }), "This song's file was not found in the music library.")
            compare(l.answerText({ st: "error", msg: "write" }), "The lyrics file could not be saved.")
            compare(l.answerText({ st: "error", msg: "youtube" }), "YouTube Music did not answer. Try again later.")
            compare(l.answerText({ st: "offline" }), "Connect to Wi-Fi to look up lyrics.")
            // a tap closes the box
            mouseClick(findAll(l, "patchmanLyricsLookupBox")[0])
            verify(!l.visible)
        }

        function test_11_the_lyrics_mark_asks_netplayd_for_each_song() {
            put("lyricsmark.json", "")
            var screen = Qt.createQmlObject('import QtQuick 2.3; QtObject { property var entry_id: 268436707; property bool is_activated: false }', root)
            var m = markComponent.createObject(root, { dir: root.dir, screen: screen })
            made.push(m, screen)
            verify(!m.timed)
            compare(m.askId, "")                        // its screen not on display: nothing asked
            screen.is_activated = true
            verify(m.askId !== "")
            var name = "lrc." + (8 + m.sent % 2)
            tryVerify(function () { fetch(name); return !!files[name] && files[name].indexOf(m.askId) > 0 }, 2000)
            compare(files[name].split("\n"), ["lyricsmark", m.askId, "268436707", ""])
            // another ask's answer: nothing; this one's: the mark
            put("lyricsmark.json", JSON.stringify({ id: "other", entry: 268436707, timed: true }))
            wait(400)
            verify(!m.timed)
            put("lyricsmark.json", JSON.stringify({ id: m.askId, entry: 268436707, timed: true }))
            tryVerify(function () { return m.timed }, 2000)
            // another song: no mark, asked; its answer: none
            var first = m.askId
            screen.entry_id = 268436800
            verify(!m.timed && m.askId !== first)
            put("lyricsmark.json", JSON.stringify({ id: m.askId, entry: 268436800, timed: false }))
            tryVerify(function () { return m.known["268436800"] === false }, 2000)
            verify(!m.timed)
            // the first song again: its mark at once (asked again meanwhile)
            screen.entry_id = 268436707
            verify(m.timed)
            // Look up lyrics saved a song's lyrics: asked again, the mark kept meanwhile
            var sent = m.sent
            pmPower.item.lyricsSaved++
            verify(m.sent === sent + 1 && m.timed)
            // its screen hidden: nothing asked
            screen.is_activated = false
            screen.entry_id = 1
            verify(m.sent === sent + 1 && !m.timed)
        }

        function test_11b_a_tap_on_the_mark_opens_display_lyrics() {
            var win = navWindow.createObject(root)
            var icon = Qt.createQmlObject('import QtQuick 2.3; Rectangle { x: 12; y: 585; width: 40; height: 40 }', root)
            var m = markComponent.createObject(root, { dir: root.dir, icon: icon, playerWindow: win })
            made.push(m, icon, win)
            // the options' Display Lyrics row (level 1, its index), sent as the menu sends it
            mouseClick(icon)
            compare(win.bar.sent, 1)
            compare(win.bar.last, 5)
            compare(icon.opacity, 1)
            // one open per tap
            mouseClick(icon)
            compare(win.bar.sent, 1)
            wait(1600)
            // a little outside the mark still counts
            mouseClick(icon, -8, 20)
            compare(win.bar.sent, 2)
            // the mark hidden: no tap
            wait(1600)
            icon.visible = false
            mouseClick(root, 32, 605)
            compare(win.bar.sent, 2)
            // no Display Lyrics row, or no window: nothing sent
            win.bar.optionMenuModel.rows = [["ic_option_setting", 1, 0]]
            verify(!m.openLyrics())
            m.playerWindow = null
            verify(!m.openLyrics())
            compare(win.bar.sent, 2)
        }

        function test_10_no_song_and_no_answer() {
            var l = lookupComponent.createObject(root, { dir: root.dir, source: null, timeout: 1200 })
            made.push(l)
            l.lookUp()
            verify(!l.busy)
            compare(l.message, "No song is playing.")
            var song = Qt.createQmlObject('import QtQuick 2.3; QtObject { property var meta_data: ({ play_title: "B" }) }', root)
            made.push(song)
            l.source = song
            put("sonylyrics.json", "")
            l.lookUp()
            verify(l.busy)
            tryVerify(function () { fetch("lrc.0"); return !!files["lrc.0"] && files["lrc.0"].indexOf(l.askId) > 0 }, 2000)
            compare(files["lrc.0"].split("\n")[5], "0")    // (no length)
            compare(files["lrc.0"].split("\n")[6], "0")    // (no library id)
            tryVerify(function () { return !l.busy }, 3000)
            compare(l.message, "No answer. Try again.")
        }
    }
}
