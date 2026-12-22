import QtQuick 2.3
import QtTest 1.0
import "net"
import "topbar"
import "i18n/Tr.js" as Tr
import "net/NetText.js" as NetText
import "net/Swipe.js" as Swipe
import "net/Spectrum.js" as Sp

// Network player QML test (NetState, pages, Home tiles, hand-off)
Item {
    id: root
    width: 480
    height: 800
    // ================================================================================================= //
    //   Fixture helpers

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
    function clearCmds() { for (var i = 0; i < 8; i++) put("cmd." + i, ""); files = ({}) }
    function cmd(i) { fetch("cmd." + i); return files["cmd." + i] }
    // Collect every item named `name` under `item`
    function findAll(item, name, out) {
        out = out || []
        if (!item) return out
        if (item.objectName === name && out.indexOf(item) < 0) out.push(item)
        var kids = item.children || []
        for (var i = 0; i < kids.length; i++) findAll(kids[i], name, out)
        if (item.contentItem) findAll(item.contentItem, name, out)
        return out
    }
    // Fake Sony swipe grid (gridArea) with cells for the screens
    function makeGrid() {
        var area = Qt.createQmlObject('import QtQuick 2.3; Item { clip: true; y: 54; width: 480; height: 706 }', root)
        var grid = Qt.createQmlObject('import QtQuick 2.3; Item { x: -480; y: -706; property var cache: ({}); property real baseY: -706; function deployScreen() {} }', area)
        var c = {}
        var names = ["MusicPlayerTop", "MusicPlayer", "SixBandEqualizerFromPlayer", "DseeHXFromPlayer"]
        for (var i = 0; i < names.length; i++)
            c[names[i]] = Qt.createQmlObject('import QtQuick 2.3; Item { x: 480; y: 706; width: 480; height: 706 }', grid)
        grid.cache = c
        return grid
    }
    function sent(text) { for (var i = 0; i < 8; i++) if (cmd(i) === text) return true; return false }
    // Newest "page <id> library favorites" request id, or ""
    function lastFavorites() {
        var best = "", serial = -1
        for (var i = 0; i < 8; i++) {
            var c = cmd(i)
            if (!c || c.indexOf("page\n") !== 0 || c.indexOf("\nlibrary\nfavorites\n") < 0) continue
            var id = c.split("\n")[1], n = parseInt(id.split("x")[1])
            if (n > serial) { serial = n; best = id }
        }
        return best
    }
    function stateJson(extra) {
        var s = { st: "playing", src: "yt", t: "Song A", a: "Artist A", al: "Album A", artf: "", pos: 12.5, dur: 200,
                  idx: 0, qlen: 3, msg: "", fmt: "AAC 16-bit 44.1 kHz", want: 1, vol: 100, mute: false, uri: "", seq: 1,
                  dlna: true, dlnaName: "Walkman NW-ZX300", net: true }
        for (var k in extra) s[k] = extra[k]
        return JSON.stringify(s)
    }
    function homePage(id) {
        return JSON.stringify({ id: id, kind: "home", arg: "", title: "Home", subtitle: "", th: "", art: "",
            sections: [
                { title: "Quick picks", items: [
                    { k: "song", t: "Song A", s: "Artist A • Album A", th: "", art: "", v: "vidA" },
                    { k: "song", t: "Song B", s: "Artist B", th: "", art: "", v: "vidB" } ] },
                { title: "Albums for you", items: [
                    { k: "album", t: "Album C", s: "Album • Artist C", th: "", art: "", b: "MPREb_C" } ] } ] })
    }

    Component { id: stateComponent; NetState { interval: 150 } }
    Component { id: musicComponent; MusicPanel { width: 480; height: 674 } }
    Component { id: receiverComponent; ReceiverPanel { width: 480; height: 674 } }
    Component { id: tilesComponent; LibraryTiles { imageDir: Qt.resolvedUrl("net/images/") } }
    Component { id: homeComponent; NetHome { } }
    Component { id: clusterComponent; RightCluster { } }
    // ================================================================================================= //
    //   Sony stand-ins

    QtObject {
        id: fakeDialogs
        signal dialogOpen()
        signal closed()
        signal accepted()
        signal rejected()
        signal dialogInitialize()
    }
    QtObject {
        id: fakeScreens
        property string screenID: "MusicPlayerTop"
        signal updateScreen()
        // Sony screen actions by name (NetHome.screenActionOverride)
        property var actions: []
        property QtObject upperController: QtObject { property string screenID: "" }
        property QtObject lowerController: QtObject { property string screenID: "MusicPlayer" }
        // Sony swipes: direction, released or not
        signal startedSwipe(int direction, string effect)
        signal changedSwipeDirection(int direction)
        signal finishedSwipeAction(bool completed)
        property string playerFrom: "MusicPlayerTop"   // where SwipeDown on the player goes back to
        function doAction(a) {
            actions = actions.concat([a])
            if (screenID === "AlbumList" && a === "NowPlaying") playerFrom = "AlbumList"
            if (screenID === "MusicPlayerTop" && a === "SwipeUp") playerFrom = "MusicPlayerTop"
            var next = { "MusicPlayerTop/SwipeUp": "MusicPlayer",
                         "AlbumList/NowPlaying": "MusicPlayer",
                         "MusicPlayer/SwipeUp": "SixBandEqualizerFromPlayer",
                         "SixBandEqualizerFromPlayer/SwipeDown": "MusicPlayer",
                         "DseeHXFromPlayer/SwipeDown": "MusicPlayer",
                         "MusicPlayer/SwipeDown": playerFrom }[screenID + "/" + a]
            if (next) { screenID = next; updateScreen() }
        }
    }
    ListModel {
        id: sonyStatus
        ListElement { QmlIntRole: 1; ParamAnimationImageRole: "stat_notify_audio_track_pause.png"; ParamIntFrameSize: 1; ParamQvariantRole: 0 }
    }
    QtObject {
        id: fakeHeader
        property var stateIconList: sonyStatus
        property int volume: 30
        property string volumeDisplayType: "Numeric"
        property bool isVolPopupOpen: false
        property bool visibleVolumeChange: false
        property bool isChgPlusVolume: false
        property bool isHighGain: false
    }

    // Fake Sony library grid (tst_screens has the real one)
    Item {
        id: fakeGrid
        width: 480
        height: 400
        property int extraCount: 0
        property int baseCount: 0
        property int bound: 0
        signal touchAt(int index)
        signal iconMove(int from, int to)
        signal iconMoveEnd()
        property bool iconAnimation: false
        property int pageIndex: 0
        property int delegateCurrentId: -1
        property int delegatePagingId: -1
        property QtObject swipeArea: QtObject { property int pressedId: -1 }
        readonly property int icon_move_duration: 300
        readonly property int columnCount: 2
        readonly property int rowCount: 4
        readonly property int iconCountPerPage: 8
        readonly property int cellWidth: 240
        readonly property int cellHeight: 100
        readonly property real icon_label_width: 156
        readonly property real icon_leftside_left_margin: 12
        readonly property real icon_rightside_left_margin: 8
        readonly property real color_parts_margin: 3
        readonly property int icon_label_pixel_size: 26
        readonly property real icon_label_line_spacing: 33
        readonly property color icon_label_color: "#ffffff"
        property int icon_image_top_margin: 0
        property var list: QtObject {
            function count() { return 5 }
            function get(i) { return { back_color: "#d0d0d0", id: i } }
        }
        function bindingOnListChanged() { bound++; baseCount = list.count() }
        property string opened: ""
        function openNetPanel(k) { opened = k }
    }
    // Fake Sony player window: basicPlayerControls map and mini player
    Item {
        id: fakeWindow
        width: 480
        height: 800
        property var basicPlayerControls: ({ playState: true })
        Item {
            id: fakeControls
            property bool playState: true
            property int presses: 0
            function playButtonClicked() { presses++ }
        }
    }

    TestCase {
        name: "Net"
        when: windowShown

        // ================================================================================================= //
        //   Pages and Home tiles

        // NetState reads state.json
        function test_1_state() {
            put("state.json", stateJson({}))
            var s = stateComponent.createObject(root, { dir: dir })
            tryCompare(s, "installed", true, 3000)
            compare(s.title, "Song A")
            verify(s.playing)
            verify(s.active)
            compare(s.clock(125), "2:05")
            compare(s.clock(3725), "1:02:05")
            put("state.json", stateJson({ st: "paused" }))
            tryCompare(s, "st", "paused", 3000)
            verify(!s.playing)
            verify(s.active)
            s.destroy()
        }

        // Music page rows, playing a song and opening an album
        function test_2_music_page() {
            clearCmds()
            put("state.json", stateJson({ st: "stopped" }))
            var p = musicComponent.createObject(root, { net: stateComponent.createObject(root, { dir: dir }) })
            p.net.sent = 0
            p.shown()
            verify(p.page.loading)
            // netplayd answer to "page <id> home"
            tryVerify(function () { var c = cmd(0); return c !== undefined && c.indexOf("page\n") === 0 }, 3000)
            var id = files["cmd.0"].split("\n")[1]
            compare(files["cmd.0"], "page\n" + id + "\nhome\n\n")
            put("page-" + id + ".json", homePage(id))
            tryVerify(function () { return p.page && !p.page.loading }, 4000)
            // Search, account, three shelves, labels, songs, an album
            compare(p.rows.length, 10)
            compare(p.rows[0].type, "search")
            compare(p.rows[1].type, "account")
            compare(p.rows[2].type, "lib")
            compare(p.rows[2].key, "recent")
            compare(p.rows[3].key, "favorites")
            compare(p.rows[4].key, "downloads")
            compare(findChild(p, "patchmanNetMusicTitle").visibleMusicLibraryTopicon, false)
            compare(p.rows[5].type, "h")
            compare(p.rows[5].title, "Quick picks")
            compare(p.rows[7].item.t, "Song B")
            // Song plays (radio of it, from Home) and Now Playing opens
            p.openItem(0, 1)
            tryVerify(function () { return cmd(1) === "play\n" + id + "\n0\n1\n" }, 3000)
            verify(p.showNow)
            verify(!p.back())
            verify(!p.showNow)
            // Album opens its page, Back returns to Home, then closes
            p.openItem(1, 0)
            compare(p.pages.length, 2)
            tryVerify(function () { var c = cmd(2); return c !== undefined && c.indexOf("page\n") === 0 }, 3000)
            verify(files["cmd.2"].indexOf("\nbrowse\nMPREb_C\n") > 0)
            verify(!p.back())
            compare(p.pages.length, 1)
            verify(p.back())
            p.destroy()
        }

        // Page error and Try again
        function test_3_page_error() {
            clearCmds()
            var p = musicComponent.createObject(root, { net: stateComponent.createObject(root, { dir: dir }) })
            p.net.sent = 0
            p.shown()
            tryVerify(function () { var c = cmd(0); return c !== undefined && c.indexOf("page\n") === 0 }, 3000)
            var id = files["cmd.0"].split("\n")[1]
            put("page-" + id + ".json", JSON.stringify({ id: id, kind: "home", error: "timed out" }))
            tryVerify(function () { return p.page && !!p.page.error }, 4000)
            compare(p.rows.length, 5)   // the five fixed rows only
            // Try again asks for the same page again
            var again = findChild(p, "patchmanNetTryAgain")
            verify(again.visible)
            again.clicked()
            compare(p.pages.length, 1)
            verify(p.page.loading)
            tryVerify(function () { var c = cmd(1); return c !== undefined && c.indexOf("page\n") === 0 }, 3000)
            var id2 = files["cmd.1"].split("\n")[1]
            compare(files["cmd.1"], "page\n" + id2 + "\nhome\n\n")
            // Error without a kind (panel time-out), same page
            put("page-" + id2 + ".json", JSON.stringify({ id: id2, error: "The network did not answer." }))
            tryVerify(function () { return p.page && !!p.page.error }, 4000)
            compare(p.page.kind, "home")
            findChild(p, "patchmanNetTryAgain").clicked()
            tryVerify(function () { var c = cmd(2); return c !== undefined && c.indexOf("\nhome\n") > 0 }, 3000)
            compare(p.pages.length, 1)
            p.destroy()
        }

        // Wi-Fi off notice; failed page read again once Wi-Fi is back
        function test_39_needs_wifi() {
            clearCmds()
            put("wifi.json", JSON.stringify({ installed: true, enabled: true, state: "on" }))
            var p = musicComponent.createObject(root, { net: stateComponent.createObject(root, { dir: dir }), width: 480, height: 674 })
            var cover = findChild(p, "patchmanNetNoWifi")
            cover.wifi.stateUrl = dir + "wifi.json"
            cover.wifi.interval = 200
            p.net.sent = 0
            p.shown()
            tryVerify(function () { return cover.visible }, 3000)
            compare(findChild(cover, "patchmanNetNoWifiText").text, "This feature requires an Internet connection over Wi-Fi.")
            // Wi-Fi mark above the heading, centred
            var icon = findChild(cover, "patchmanNetNoWifiIcon")
            tryCompare(icon, "status", Image.Ready, 2000)
            compare(icon.width, 112)
            // under the Downloads entry: 85 px, then 32
            verify(icon.y >= 85 + 8 && icon.y <= 85 + 32)
            compare(icon.x + icon.width / 2, cover.width / 2)
            verify(icon.y + icon.height + 24 <= findChild(cover, "patchmanNetNoWifiText").y - 28)
            compare(cover.y, findChild(p, "patchmanNetMusicTitle").y + findChild(p, "patchmanNetMusicTitle").height)
            compare(cover.height, p.height - cover.y - cover.bottomInset)   // (the bar of what plays uncovered)
            // Button asks NetHome for the Wi-Fi page
            var asked = 0
            p.openWifi.connect(function () { asked++ })
            findChild(cover, "patchmanNetNoWifiButton").clicked()
            compare(asked, 1)
            // If Home failed and Wi-Fi comes back, then Home is asked again
            tryVerify(function () { var c = cmd(0); return c !== undefined && c.indexOf("page\n") === 0 }, 3000)
            var id = files["cmd.0"].split("\n")[1]
            put("page-" + id + ".json", JSON.stringify({ id: id, kind: "home", error: "no network" }))
            tryVerify(function () { return p.page && !!p.page.error }, 4000)
            put("wifi.json", JSON.stringify({ installed: true, enabled: true, state: "connected", ssid: "x", ip: "10.0.0.2" }))
            tryVerify(function () { return !cover.visible }, 3000)
            tryVerify(function () { var c = cmd(1); return c !== undefined && c.indexOf("\nhome\n") > 0 }, 3000)
            verify(p.page.loading)
            // No wifid state, nothing covered
            put("wifi.json", "")
            tryVerify(function () { return !cover.wifi.installed }, 3000)
            verify(!cover.visible)
            p.destroy()
        }

        // DLNA receiver page
        function test_4_receiver() {
            clearCmds()
            put("state.json", stateJson({ st: "stopped", dlna: true }))
            var net = stateComponent.createObject(root, { dir: dir })
            net.sent = 0
            var p = receiverComponent.createObject(root, { net: net })
            tryCompare(net, "installed", true, 3000)
            var sw = findChild(p, "patchmanNetDlnaSwitch")
            verify(sw.checked)
            sw.clicked()
            tryVerify(function () { return cmd(0) === "dlna\noff\n" }, 3000)
            verify(!net.dlnaOn)          // shown at once, before netplayd answers
            verify(p.back())
            p.destroy()
        }

        // Home tiles on Sony's library grid
        function test_5_tiles() {
            put("home-tiles.json", "")
            var t = tilesComponent.createObject(fakeGrid, { stateUrl: dir + "home-tiles.json" })
            t.attach(fakeGrid)
            compare(fakeGrid.extraCount, 3)   // and the card emulator
            verify(fakeGrid.bound > 0)
            tryCompare(t, "backColor", "#d0d0d0", 2000)
            tryVerify(function () { return t.reader.readyState === XMLHttpRequest.DONE }, 2000)
            var music = findChild(t, "patchmanNetTile_music")
            var dlna = findChild(t, "patchmanNetTile_dlna")
            // After Sony's five tiles: cells 5, 6 and 7 of the first page
            compare(t.slots, [5, 6, 7])
            compare(music.x, 240)
            compare(music.y, 200)
            compare(dlna.x, 0)
            compare(dlna.y, 300)
            // Sony grid asks the tiles what is in each cell
            compare(t.at(250, 210), 5)
            compare(t.at(10, 450), -1)
            compare(t.get(6).id, t.firstId + 1)
            compare(t.get(6).selected_file_name, t.imageDir + "net_receiver_pressed.png")
            compare(t.get(2).id, 2)
            t.touch(6)
            compare(fakeGrid.opened, "dlna")
            // Card emulator tile in cell 7: icon, label, opens its page
            var card = findChild(t, "patchmanNetTile_nfc")
            compare(card.x, 240)
            compare(card.y, 300)
            compare(t.get(7).id, t.firstId + 2)
            compare(t.get(7).selected_file_name, t.imageDir + "net_card_pressed.png")
            compare(t.get(7).icon_name, "Card emulator")
            t.touch(7)
            compare(fakeGrid.opened, "nfc")
            var touched = -1
            var f = function (i) { touched = i }
            fakeGrid.touchAt.connect(f)
            t.touch(2)
            compare(touched, 2)
            // Pressed: Sony's press on the cell; lifted: hidden
            fakeGrid.swipeArea.pressedId = t.firstId
            verify(music.pressed)
            fakeGrid.swipeArea.pressedId = -1
            fakeGrid.delegateCurrentId = t.firstId + 1
            verify(!dlna.visible)
            // YouTube Music to the first cell, Sony's tiles keep their order
            var moves = []
            var mv = function (a, b) { moves.push([a, b]) }
            fakeGrid.iconMove.connect(mv)
            t.move(5, 0)
            compare(t.slots, [0, 6, 7])
            compare(t.slotOf(0), 1)
            compare(t.slotOf(4), 5)
            compare(t.sonyIndex(1), 0)
            compare(moves.length, 0)
            // Sony's fifth tile over it: Sony's move, row 4 to 0
            t.move(5, 0)
            compare(moves, [[4, 0]])
            compare(t.slots, [1, 6, 7])
            t.touch(2)
            compare(touched, 1)
            t.moveEnd()
            fakeGrid.delegateCurrentId = -1
            tryVerify(function () { return t.writer && t.writer.readyState === XMLHttpRequest.DONE }, 2000)
            fakeGrid.touchAt.disconnect(f)
            fakeGrid.iconMove.disconnect(mv)
            t.destroy()
            // Next start reads them back
            t = tilesComponent.createObject(fakeGrid, { stateUrl: dir + "home-tiles.json" })
            t.attach(fakeGrid)
            tryCompare(t, "slots", [1, 6, 7], 2000)
            t.destroy()
        }

        // Top bar play glyph and format
        function test_7_top_bar() {
            put("state.json", stateJson({ st: "playing", fmt: "FLAC 96kHz/24bit", hires: true }))
            var c = clusterComponent.createObject(root, { headerValues: fakeHeader, imagePath: Qt.resolvedUrl("net/images/") })
            var n = findChild(c, "compactNetState")
            n.dir = dir
            var glyph = findChild(c, "compactPlaybackGlyph")
            // Network player plays: its play glyph and format
            tryCompare(glyph, "nativeName", "stat_notify_audio_track_play.png", 4000)
            compare(c.netFormat, "FLAC 96kHz/24bit")
            verify(c.netHiRes)
            put("state.json", stateJson({ st: "paused", fmt: "AAC 128kbps", hires: false }))
            tryCompare(glyph, "nativeName", "stat_notify_audio_track_pause.png", 4000)
            tryCompare(c, "netFormat", "AAC 128kbps", 4000)
            // Stopped: Sony's own state and format again
            put("state.json", stateJson({ st: "stopped" }))
            tryCompare(c, "netFormat", "", 5000)
            tryCompare(glyph, "nativeName", "stat_notify_audio_track_pause.png", 4000)
            c.destroy()
        }

        // Card emulator mark replaces Sony's NFC mark while a card is emulated
        function test_7c_nfc_mark() {
            sonyStatus.append({ QmlIntRole: 1, ParamAnimationImageRole: "stat_sys_nfc.png", ParamIntFrameSize: 1, ParamQvariantRole: 0 })
            put("nfc-state.json", '{"nfc":"idle","active":"","cards":[]}')
            var c = clusterComponent.createObject(root, { headerValues: fakeHeader, imagePath: Qt.resolvedUrl("net/images/") })
            var s = findChild(c, "compactNfcState")
            verify(s !== null && !s.refreshOnStart, "the top bar's state sends no refresh")
            s.stateUrl = dir + "nfc-state.json"
            s.interval = 50
            function nfcGlyph(item) {
                if (item.objectName === "compactNfc" && item.enabledIcon) return item
                for (var i = 0; i < item.children.length; i++) { var r = nfcGlyph(item.children[i]); if (r) return r }
                return null
            }
            var g = null
            for (var i = 0; i < 40 && !g; i++) { g = nfcGlyph(c); if (!g) wait(25) }
            verify(g !== null)
            tryCompare(s, "installed", true, 3000)
            verify(String(g.source).indexOf("stat_sys_nfc.png") >= 0, String(g.source))
            put("nfc-state.json", '{"nfc":"emulating","active":"Lite","cards":[{"name":"Lite","type":"felica","id":"0101"}]}')
            tryCompare(s, "emulating", true, 3000)
            verify(String(g.source).indexOf("nfc/images/stat_card_emu.png") >= 0, String(g.source))
            verify(g.width > 0)
            put("nfc-state.json", '{"nfc":"idle","active":"","cards":[]}')
            tryCompare(s, "emulating", false, 3000)
            verify(String(g.source).indexOf("stat_sys_nfc.png") >= 0)
            c.destroy()
            sonyStatus.remove(sonyStatus.count - 1)
        }

        // Page opens on the window's top-most item
        function test_8_open_page() {
            put("state.json", stateJson({ st: "stopped" }))
            // diagnostics state lines only with diagOn
            var h = homeComponent.createObject(root, { uiDir: Qt.resolvedUrl("net/"), diagUrl: dir + "net-diag.txt", diagOn: true })
            h.netState.dir = dir
            h.openPanel("dlna")
            verify(h.isOpen)
            var p = h.panel
            compare(p.objectName, "patchmanNetReceiver")
            // On the top-most item, under the status bar, above the navigation bar
            var top = h
            while (top.parent) top = top.parent
            verify(p.parent === top)
            compare(p.y, 54)
            compare(p.height, top.height - 54 - 72)
            verify(p.z > 0)
            tryVerify(function () { fetch("net-diag.txt"); return files["net-diag.txt"] !== undefined && files["net-diag.txt"].indexOf("open dlna") === 0 }, 3000)
            verify(h.back())          // closes the page
            verify(!h.isOpen)
            verify(!h.back())         // nothing open: Sony's Back goes on as usual
            h.openPanel("music")
            compare(h.panel.objectName, "patchmanNetMusic")
            verify(h.isOpen)
            h.destroy()
        }

        // ================================================================================================= //
        //   Navigation, sign-in and rows

        // Back and Sony leaving Home close the page
        function test_9_back_and_leaving_home() {
            put("state.json", stateJson({ st: "stopped" }))
            fakeScreens.screenID = "MusicPlayerTop"
            var h = homeComponent.createObject(root, { uiDir: Qt.resolvedUrl("net/"), diagUrl: dir + "net-diag.txt", screenControllerOverride: fakeScreens })
            h.netState.dir = dir
            // Back over Sony's Back button: up a level, then the page closes
            h.openPanel("music")
            var top = h
            while (top.parent) top = top.parent
            var catcher = h.backCatcher
            verify(catcher !== null)
            verify(catcher.visible)
            compare(catcher.y, top.height - 72)
            compare(catcher.width, 120)
            h.panel.showNow = true
            mouseClick(catcher, 60, 36)
            verify(h.isOpen)               // Now Playing closed first
            verify(!h.panel.showNow)
            mouseClick(catcher, 60, 36)
            verify(!h.isOpen)              // then the page
            verify(!catcher.visible)       // and Sony's Back is Sony's again
            // Sony leaves Home (Now Playing, Library, ...), the page closes
            h.openPanel("dlna")
            verify(h.isOpen)
            fakeScreens.screenID = "MusicPlayer"
            fakeScreens.updateScreen()
            verify(!h.isOpen)
            verify(!catcher.visible)
            fakeScreens.screenID = "MusicPlayerTop"
            h.destroy()
        }

        // Sign-in view and pairing page
        function test_10_sign_in() {
            // Account row opens the sign-in view and the pairing page
            clearCmds()
            put("state.json", stateJson({ st: "stopped", signedIn: false, pair: { active: false, url: "", code: "", step: "", status: "" } }))
            var net = stateComponent.createObject(root, { dir: dir })
            var p = musicComponent.createObject(root, { net: net })
            leftovers = [p, net]
            tryCompare(net, "installed", true, 3000)
            net.sent = 0
            p.shown()
            tryVerify(function () { var c = cmd(0); return c !== undefined && c.indexOf("page\n") === 0 }, 3000)
            var id = files["cmd.0"].split("\n")[1]
            put("page-" + id + ".json", homePage(id))
            tryVerify(function () { return p.page && !p.page.loading }, 4000)
            var account = findChild(p, "patchmanNetAccount")
            verify(account !== null)
            account.clicked(null)
            verify(p.showSignIn)
            tryVerify(function () { return cmd(1) === "signin\n" }, 3000)
            put("state.json", stateJson({ st: "stopped", signedIn: false, pair: { active: true, url: "http://192.168.1.20:49500/", code: "123456", step: "waiting", status: "Waiting for your phone or computer…" } }))
            var code = findChild(p, "patchmanNetSignInCode")
            tryCompare(code, "text", "123 456", 3000)
            compare(findChild(p, "patchmanNetSignInUrl").text, "http://192.168.1.20:49500/")
            verify(!findChild(p, "patchmanNetSignOut").visible)
            // Signed in on the phone: Back closes view and page, Home reloads
            put("state.json", stateJson({ st: "stopped", signedIn: true, account: "Test Account", needPrepare: false, pair: { active: true, url: "http://192.168.1.20:49500/", code: "123456", step: "done", status: "Ready." } }))
            tryCompare(net, "signedIn", true, 3000)
            verify(findChild(p, "patchmanNetSignOut").visible)
            verify(!p.back())
            verify(!p.showSignIn)
            tryVerify(function () { return cmd(2) === "signin-stop\n" }, 3000)
            verify(p.page.loading)
            tryVerify(function () { var c = cmd(3); return c !== undefined && c.indexOf("page\n") === 0 && c.indexOf("\nhome\n") > 0 }, 3000)
            // If YouTube's player changed, then the account row asks to refresh
            put("state.json", stateJson({ st: "stopped", signedIn: true, account: "Test Account", needPrepare: true, pair: { active: false, url: "", code: "", step: "done", status: "" } }))
            tryCompare(net, "needPrepare", true, 3000)
            // Sign out
            p.showSignIn = true
            tryVerify(function () { return cmd(4) === "signin\n" }, 3000)
            findChild(p, "patchmanNetSignOut").clicked()
            tryVerify(function () { return cmd(5) === "signout\n" }, 3000)
            put("state.json", stateJson({ st: "stopped", signedIn: false, account: "", needPrepare: false, pair: { active: false, url: "", code: "", step: "", status: "" } }))
            tryCompare(net, "signedIn", false, 3000)
            verify(!findChild(p, "patchmanNetSignOut").visible)
            // Page closing (another screen) closes the sign-in page too
            p.visible = false
            verify(!p.showSignIn)
            tryVerify(function () { return cmd(6) === "signin-stop\n" }, 3000)
        }

        // Clean up whatever a half-failed test left
        property var leftovers: []
        function cleanup() {
            for (var i = 0; i < leftovers.length; i++) leftovers[i].destroy()
            leftovers = []
            Tr.force("")
        }

        // Languages: own text, netplayd text (tm), YouTube text as is
        function test_17_languages() {
            Tr.force("ja")
            clearCmds()
            put("state.json", stateJson({ st: "playing", src: "yt" }))   // no "lang": netplayd is on English
            var net = stateComponent.createObject(root, { dir: dir })
            var p = musicComponent.createObject(root, { net: net })
            leftovers = [p, net]
            tryCompare(net, "installed", true, 3000)
            tryVerify(function () { for (var k = 0; k < 8; k++) if (cmd(k) === "lang\nja\n") return true; return false }, 3000)
            p.showNow = true
            compare(findChild(p, "patchmanNetUpNext").text, "次の曲")
            compare(findChild(p, "patchmanNetFavoriteNow").text, "お気に入りに追加")
            compare(NetText.tm("Signed in as Kevin."), "Kevin としてログインしています。")
            compare(NetText.tm("The headphone output is busy."), "ヘッドホン出力が使用中です。")
            compare(NetText.tm("Quick picks"), "Quick picks")   // YouTube's own text stays as sent
            compare(NetText.youtubeLanguage(), "ja")
            compare(NetText.t("No favorites yet."), "お気に入りはまだありません。")
            Tr.force("zh_TW")
            compare(NetText.t("Up next"), "接下來播放")
            compare(NetText.tm("Visible as “Walkman NW-ZX300”"), "顯示為「Walkman NW-ZX300」")
            compare(NetText.youtubeLanguage(), "zh-TW")
            Tr.force("")
            compare(NetText.t("Up next"), "Up next")
        }

        // Row options: Play next, Add to queue, favourites
        function test_11_row_options() {
            clearCmds()
            put("state.json", stateJson({ st: "stopped" }))
            var net = stateComponent.createObject(root, { dir: dir })
            var p = musicComponent.createObject(root, { net: net })
            leftovers = [p, net]
            tryCompare(net, "installed", true, 3000)
            net.sent = 0
            p.shown()
            tryVerify(function () { var c = cmd(0); return c !== undefined && c.indexOf("page\n") === 0 }, 3000)
            var id = files["cmd.0"].split("\n")[1]
            put("page-" + id + ".json", homePage(id))
            tryVerify(function () { return p.page && !p.page.loading }, 4000)
            var menu = findChild(p, "patchmanNetRowOptions")
            p.showOptions(0, 1)
            verify(menu.open)
            compare(menu.options.length, 4)
            compare(menu.options[0].label, "Play next")
            compare(menu.options[2].label, "Add to favorites")
            compare(menu.options[3].label, "Download")
            p.chooseOption("fav")
            tryVerify(function () { return cmd(1) === "fav\n" + id + "\n0\n1\n" }, 3000)
            verify(p.page.sections[0].items[1].fav)
            p.showOptions(0, 1)
            compare(menu.options[2].label, "Remove from favorites")
            verify(!p.back())
            verify(!menu.open)
            p.showOptions(0, 1)
            p.chooseOption("next")
            tryVerify(function () { return cmd(2) === "queue-add\n" + id + "\n0\n1\nnext\n" }, 3000)
            // Album: its songs get queued
            p.showOptions(1, 0)
            compare(menu.options.length, 4)     // (and Download)
            p.chooseOption("queue")
            tryVerify(function () { return cmd(3) === "queue-add\n" + id + "\n1\n0\nend\n" }, 3000)
            verify(!p.back())
            // Sony's context button on a row opens the same options
            var list = findChild(p, "patchmanNetMusicList")
            function songB(item) {   // the row of Song B, wherever its loader put it
                for (var k = 0; k < item.children.length; k++) {
                    var r = item.children[k]
                    if (r.hasOwnProperty("options") && r.title === "Song B") return r
                    var deeper = songB(r)
                    if (deeper) return deeper
                }
                return null
            }
            // scrolled into view first
            list.positionViewAtIndex(7, ListView.Contain)
            tryVerify(function () { var r = songB(list.contentItem); return r !== null && r.options }, 3000)
            var ctx = findChild(songB(list.contentItem), "patchmanNetRowContext")
            verify(ctx.visible)
            tryCompare(menu, "visible", false, 1000)   // the closed menu fades out first
            mouseClick(ctx)
            verify(menu.open)
            compare(menu.title, "Song B")
            compare(menu.options[0].label, "Play next")
        }

        // Search history, or the keyboard at once when there is none
        function test_12_search_history() {
            clearCmds()
            put("state.json", stateJson({ st: "stopped" }))
            var net = stateComponent.createObject(root, { dir: dir })
            var p = musicComponent.createObject(root, { net: net })
            leftovers = [p, net]
            tryCompare(net, "installed", true, 3000)
            net.sent = 0
            p.shown()
            tryVerify(function () { var c = cmd(0); return c !== undefined && c.indexOf("page\n") === 0 }, 3000)
            var id = files["cmd.0"].split("\n")[1]
            put("page-" + id + ".json", homePage(id))
            tryVerify(function () { return p.page && !p.page.loading }, 4000)
            p.openSearch()
            tryVerify(function () { var c = cmd(1); return c !== undefined && c.indexOf("\nlibrary\nsearches\n") > 0 }, 3000)
            var sid = files["cmd.1"].split("\n")[1]
            put("page-" + sid + ".json", JSON.stringify({ id: sid, kind: "library", arg: "searches", title: "Search", sections: [{ title: "", items: [] }] }))
            tryVerify(function () { return p.ime !== null }, 4000)
            p.closeKeyboard()
            verify(!p.back())
            compare(p.page.kind, "home")
            p.openSearch()
            tryVerify(function () { var c = cmd(2); return c !== undefined && c.indexOf("\nlibrary\nsearches\n") > 0 }, 3000)
            sid = files["cmd.2"].split("\n")[1]
            put("page-" + sid + ".json", JSON.stringify({ id: sid, kind: "library", arg: "searches", title: "Search",
                sections: [{ title: "", items: [{ k: "search", t: "abc" }, { k: "search", t: "def" }] }] }))
            tryVerify(function () { return p.page && !p.page.loading && p.page.arg === "searches" }, 4000)
            verify(p.ime === null)
            compare(p.rows.length, 4)
            compare(p.rows[0].type, "newsearch")
            compare(p.rows[3].type, "clearsearch")
            p.openItem(0, 0)
            tryVerify(function () { var c = cmd(3); return c !== undefined && c.indexOf("\nsearch\nabc\n") > 0 }, 3000)
            verify(!p.back())
            compare(p.page.arg, "searches")
            var menu = findChild(p, "patchmanNetRowOptions")
            p.showOptions(0, 1)
            compare(menu.options[0].action, "forget")
            p.chooseOption("forget")
            tryVerify(function () { return cmd(4) === "search-forget\ndef\n" }, 3000)
            compare(p.rows.length, 3)
        }

        // ================================================================================================= //
        //   Now Playing

        // Up next (queue, Autoplay) and favourite
        function test_13_up_next() {
            clearCmds()
            put("state.json", stateJson({ st: "playing", src: "yt", autoplay: true, favNow: false, idx: 1, qlen: 2 }))
            var net = stateComponent.createObject(root, { dir: dir })
            var p = musicComponent.createObject(root, { net: net })
            leftovers = [p, net]
            tryCompare(net, "installed", true, 3000)
            net.sent = 0
            p.showNow = true
            var fav = findChild(p, "patchmanNetFavoriteNow"), on = findChild(p, "patchmanNetFavoriteOn")
            verify(!on.visible, "not in favorites: Sony's button as it is")
            fav.clicked()
            tryVerify(function () { return cmd(0) === "fav-now\n" }, 3000)
            verify(net.favNow)
            // In favorites: white button with black text
            verify(on.visible)
            compare(String(on.color), "#ffffff")
            compare(on.children[0].text, fav.text)
            compare(String(on.children[0].color), "#000000")
            fav.pressed()
            compare(String(on.color), "#b4b4b4")                           // pressed: Sony's L2 grey
            fav.released()
            compare(String(on.color), "#ffffff")
            findChild(p, "patchmanNetUpNext").clicked()
            var q = findChild(p, "patchmanNetQueue")
            verify(q.open)
            tryVerify(function () { return cmd(1) === "queue\n" }, 3000)
            put("queue.json", JSON.stringify({ idx: 1, items: [{ t: "One", a: "A" }, { t: "Two", a: "B", al: "C" }] }))
            tryCompare(findChild(p, "patchmanNetQueueList"), "count", 2, 4000)
            findChild(p, "patchmanNetAutoplay").clicked()
            verify(!net.autoplay)   // at once
            tryVerify(function () { return sent("autoplay\noff\n") }, 3000)
            verify(!p.back())      // Up next closes first
            verify(!q.open)
            verify(p.showNow)
            verify(!p.back())
            verify(!p.showNow)
        }

        // Go-to-player opens Now Playing when the network player played last
        function test_14_navigation() {
            put("state.json", stateJson({ st: "playing", src: "yt" }))
            fakeScreens.screenID = "MusicPlayerTop"
            var h = homeComponent.createObject(root, { uiDir: Qt.resolvedUrl("net/"), diagUrl: dir + "net-diag.txt",
                                                        screenControllerOverride: fakeScreens, dialogManagerOverride: fakeDialogs })
            leftovers = [h]
            h.netState.dir = dir
            tryCompare(h.netState, "playing", true, 3000)
            compare(h.lastSource, "net")
            tryVerify(function () { return h.playerCatcher !== null && h.playerCatcher.visible }, 3000)
            compare(h.playerCatcher.x, 120)
            compare(h.playerCatcher.normalImage, "qrc:/btn_audio_navi_player_normal.png")
            h.playerCatcher.tappedButton()
            verify(h.isOpen)
            compare(h.panel.objectName, "patchmanNetMusic")
            verify(h.panel.showNow)
            // Now Playing in front: go-to-player greyed and does nothing
            verify(!h.playerCatcher.active)
            compare(h.playerCatcher.disabledImage, "qrc:/btn_audio_navi_player_disable.png")
            mouseClick(h.playerCatcher)
            verify(h.isOpen && h.panel.showNow)
            h.panel.showNow = false
            verify(h.playerCatcher.active)
            // Library (grey on Home) is enabled while the page is open over Home
            verify(h.libraryCatcher !== null && h.libraryCatcher.visible)
            compare(h.libraryCatcher.x, 240)
            compare(h.libraryCatcher.normalImage, "qrc:/btn_audio_navi_library_normal.png")
            compare(h.backCatcher.normalImage, "qrc:/btn_navi_back_normal.png")
            verify(h.panel.z < 2)
            fakeDialogs.dialogOpen()
            verify(h.panel.visible)            // the page stays under Sony's dialog
            verify(!h.backCatcher.enabled)     // Sony's Back closes the dialog
            verify(!h.libraryCatcher.enabled)
            verify(!h.playerCatcher.visible)
            fakeDialogs.closed()
            verify(h.backCatcher.enabled)
            verify(h.libraryCatcher.enabled)
            // Library tap closes the page with Sony's 100 ms fade
            verify(h.panel.clip)                // (nothing of it over Sony's navigation bar)
            mouseClick(h.libraryCatcher)
            verify(!h.isOpen)
            verify(!h.libraryCatcher.visible)
            verify(h.panel.visible && !h.panel.enabled)
            tryVerify(function () { return h.panel.opacity < 1 }, 500)
            tryVerify(function () { return !h.panel.visible }, 1000)
            compare(h.panel.opacity, 1)
            verify(h.panel.enabled)
            h.playerCatcher.tappedButton()
            verify(h.isOpen)
            verify(h.libraryCatcher.visible)    // a page opened again (it was hidden, not new)
            // Choice that changes the screen (Settings) closes the page
            fakeDialogs.dialogOpen()
            fakeScreens.screenID = "SettingTop"
            fakeScreens.updateScreen()
            fakeDialogs.accepted()
            verify(!h.isOpen)
            // No navigation bar on this screen, no catcher
            tryVerify(function () { return !h.playerCatcher.visible }, 2000)
            fakeScreens.screenID = "MusicPlayerTop"
            fakeScreens.updateScreen()
            tryVerify(function () { return h.playerCatcher.visible }, 2000)
            // Sony's player plays, its button is Sony's again
            put("state.json", stateJson({ st: "stopped", src: "yt" }))
            tryCompare(h.netState, "playing", false, 3000)
            verify(h.playerCatcher.visible)    // the network player still played last
        }

        // Seek holds the bar; drag down dismisses Now Playing
        function test_15_now_playing_gestures() {
            clearCmds()
            put("state.json", stateJson({ st: "playing", src: "yt", pos: 10, dur: 200 }))
            var net = stateComponent.createObject(root, { dir: dir })
            var p = musicComponent.createObject(root, { net: net })
            leftovers = [p, net]
            tryCompare(net, "installed", true, 3000)
            net.sent = 0
            p.showNow = true
            var np = findChild(p, "patchmanNetNowPlaying")
            tryCompare(np, "y", 0, 2000)
            var bar = findChild(p, "patchmanNetSeek")
            // Released at the middle of the bar: 100 s
            var mid = bar.width / 2
            mousePress(bar, mid, bar.height / 2)
            mouseRelease(bar, mid, bar.height / 2)
            tryVerify(function () { var c = cmd(0); return c !== undefined && c.indexOf("seek\n") === 0 }, 3000)
            var target = np.seekTarget
            verify(target > 90 && target < 110)
            compare(np.shownPosition, target)          // not back at 10 s
            put("state.json", stateJson({ st: "playing", src: "yt", pos: target + 0.3, dur: 200 }))
            tryCompare(np, "seekTarget", -1, 3000)     // playback got there
            // Dragged down past a fifth of its height: it goes
            var drag = findChild(p, "patchmanNetNowPlayingDrag")
            mousePress(drag, 240, 100)
            mouseMove(drag, 240, 200)
            mouseMove(drag, 240, 320)
            mouseRelease(drag, 240, 320)
            tryVerify(function () { return !p.showNow }, 2000)
            // Short drag springs back
            p.showNow = true
            tryCompare(np, "y", 0, 2000)
            tryCompare(np, "pull", 0, 2000)
            mousePress(drag, 240, 100)
            mouseMove(drag, 240, 130)
            mouseRelease(drag, 240, 130)
            tryCompare(np, "pull", 0, 2000)
            verify(p.showNow)
            // Page follows the finger
            mousePress(p, 240, 100)
            mouseMove(p, 240, 140)
            compare(np.pull, 40)
            for (var k = 1; k <= 4; k++) {
                mouseMove(p, 240, 140 + 10 * k)
                compare(np.pull, 40 + 10 * k)
            }
            // held still before release, or it reads as a flick down
            wait(60)
            mouseMove(p, 240, 180)
            mouseRelease(p, 240, 180)
            tryCompare(np, "pull", 0, 2000)
            verify(p.showNow)
        }

        // Controls answer a tap at once; shuffle, repeat, Up next
        function test_16_controls_shuffle_repeat_list() {
            clearCmds()
            put("state.json", stateJson({ st: "playing", src: "yt", idx: 1, qlen: 3, shuffle: false, repeat: 0 }))
            var net = stateComponent.createObject(root, { dir: dir })
            var p = musicComponent.createObject(root, { net: net })
            leftovers = [p, net]
            tryCompare(net, "installed", true, 3000)
            net.sent = 0
            p.showNow = true
            var np = findChild(p, "patchmanNetNowPlaying")
            tryCompare(np, "y", 0, 2000)
            // Play/pause: paused at once, still paused while state.json says playing
            mouseClick(findChild(p, "patchmanNetPlay"))
            compare(net.st, "paused")
            tryVerify(function () { return cmd(0) === "toggle\n" }, 3000)
            wait(400)
            compare(net.st, "paused")
            put("state.json", stateJson({ st: "paused", src: "yt", idx: 1, qlen: 3, shuffle: false, repeat: 0 }))
            tryVerify(function () { return net.pending === null }, 3000)
            // Shuffle and repeat (off -> all -> one)
            var shuffle = findChild(p, "patchmanNetShuffle")
            var repeat = findChild(p, "patchmanNetRepeat")
            verify(shuffle.visible && repeat.visible)
            mouseClick(shuffle)
            verify(net.shuffle)
            tryVerify(function () { return cmd(1) === "shuffle\non\n" }, 3000)
            mouseClick(repeat)
            compare(net.repeatMode, 2)
            tryVerify(function () { return cmd(2) === "repeat\nall\n" }, 3000)
            put("state.json", stateJson({ st: "paused", src: "yt", idx: 1, qlen: 3, shuffle: true, repeat: 2 }))
            tryVerify(function () { return net.pending === null }, 3000)
            mouseClick(repeat)
            compare(net.repeatMode, 1)
            tryVerify(function () { return cmd(3) === "repeat\none\n" }, 3000)
            put("state.json", stateJson({ st: "paused", src: "yt", idx: 1, qlen: 3, shuffle: true, repeat: 1 }))
            tryVerify(function () { return net.pending === null }, 3000)
            // Up next: Sony's playing list rows, a tap plays a song
            findChild(p, "patchmanNetUpNext").clicked()
            var q = findChild(p, "patchmanNetQueue")
            tryVerify(function () { return cmd(4) === "queue\n" }, 3000)
            put("queue.json", JSON.stringify({ idx: 1, items: [{ t: "One", a: "A", d: 200 }, { t: "Two", a: "B", d: 65 }, { t: "Three", a: "C" }] }))
            var list = findChild(p, "patchmanNetQueueList")
            tryCompare(list, "count", 3, 4000)
            compare(findChild(p, "patchmanNetQueueTitle").titleText, "Up next")
            var rows = []
            for (var i = 0; i < list.contentItem.children.length; i++) {
                var c = list.contentItem.children[i]
                if (c.hasOwnProperty("current")) rows.push(c)
            }
            compare(rows.length, 3)
            var current = rows.filter(function (r) { return r.current })
            compare(current.length, 1)
            tryCompare(q, "x", 0, 2000)
            var after = rows.filter(function (r) { return r.y > current[0].y })[0]   // the song after the current one
            mouseClick(after)
            compare(net.st, "loading")   // at once (not kept: netplayd's next reading decides)
            compare(net.queueIndex, 2)
            // Up next may ask for the queue again, so look in every slot
            tryVerify(function () { for (var k = 0; k < 8; k++) if (cmd(k) === "playq\n2\n") return true; return false }, 3000)
            verify(!p.back())
            verify(!q.open)
        }

        // Side panels: right brings Up next, left brings Favorites
        function test_18_side_panels() {
            clearCmds()
            put("state.json", stateJson({ st: "playing", src: "yt", t: "Fav B", idx: 0, qlen: 1 }))
            var net = stateComponent.createObject(root, { dir: dir })
            var p = musicComponent.createObject(root, { net: net })
            leftovers = [p, net]
            tryCompare(net, "installed", true, 3000)
            p.showNow = true
            var np = findChild(p, "patchmanNetNowPlaying")
            tryCompare(np, "y", 0, 2000)
            var drag = findChild(p, "patchmanNetNowPlayingDrag")
            var q = findChild(p, "patchmanNetQueue")
            var fav = findChild(p, "patchmanNetFavorites")
            verify(!q.visible && !fav.visible)
            // To the right: Up next, following the finger
            mousePress(drag, 60, 100)
            mouseMove(drag, 90, 102)
            mouseMove(drag, 200, 104)
            verify(q.visible)
            verify(q.x > -480 && q.x < 0)
            mouseMove(drag, 300, 104)
            mouseRelease(drag, 300, 104)
            verify(q.open)
            tryCompare(q, "x", 0, 2000)
            compare(np.pull, 0)                            // not dragged down
            // Swipe left on it takes it away
            var qrow = findChild(p, "patchmanNetQueue")
            mousePress(qrow, 400, 400)
            mouseMove(qrow, 370, 401)
            mouseMove(qrow, 150, 402)
            mouseRelease(qrow, 150, 402)
            verify(!q.open)
            tryCompare(q, "x", -480, 2000)
            verify(p.showNow)
            // Short slow swipe springs back (a quick one is a flick and opens it)
            mousePress(drag, 60, 100)
            mouseMove(drag, 90, 100, 100)
            mouseMove(drag, 110, 100, 100)
            mouseRelease(drag, 110, 100, Qt.LeftButton, Qt.NoModifier, 100)
            verify(!q.open)
            tryCompare(q, "x", -480, 2000)
            // To the left: Favorites, read from netplayd's library
            mousePress(drag, 420, 100)
            mouseMove(drag, 390, 101)
            mouseMove(drag, 120, 102)
            mouseRelease(drag, 120, 102)
            verify(fav.open)
            tryCompare(fav, "x", 0, 2000)
            tryVerify(function () { return lastFavorites() !== "" }, 3000)
            var fid = lastFavorites()
            compare(findChild(p, "patchmanNetFavoritesEmpty").text, "Loading…")
            put("page-" + fid + ".json", JSON.stringify({ id: fid, kind: "library", arg: "favorites", title: "Favorites",
                sections: [{ title: "", items: [
                    { k: "song", t: "Fav A", s: "Artist A", v: "vA", d: 185 },
                    { k: "song", t: "Fav B", s: "Artist B", v: "vB" },
                    { k: "album", t: "Album C", s: "Album • Artist C", b: "MPREb_C" } ] }] }))
            var flist = findChild(p, "patchmanNetFavoritesList")
            tryCompare(flist, "count", 3, 4000)
            verify(!findChild(p, "patchmanNetFavoritesEmpty").visible)
            compare(findChild(p, "patchmanNetFavoritesTitle").titleText, "Favorites")
            var rows = []
            for (var i = 0; i < flist.contentItem.children.length; i++) {
                var ch = flist.contentItem.children[i]
                if (ch.hasOwnProperty("current")) rows.push(ch)
            }
            rows.sort(function (a, b) { return a.y - b.y })
            compare(rows.length, 3)
            verify(!rows[0].current)
            verify(rows[1].current)                       // the song playing now
            // Swipe right on a row takes it away, without playing it
            mousePress(rows[0], 60, 40)
            mouseMove(rows[0], 90, 41)
            mouseMove(rows[0], 330, 42)
            mouseRelease(rows[0], 330, 42)
            verify(!fav.open)
            verify(!sent("play\n" + fid + "\n0\n0\n"))
            tryCompare(fav, "x", 480, 2000)
            // Again, and Back takes it away
            mousePress(drag, 420, 100)
            mouseMove(drag, 390, 100)
            mouseMove(drag, 150, 100)
            mouseRelease(drag, 150, 100)
            verify(fav.open)
            verify(!p.back())
            verify(!fav.open)
            verify(p.showNow)
            // Tap a song plays it and goes back to Now Playing
            var before = lastFavorites()   // answer the newest
            fav.open = true
            tryVerify(function () { var f = lastFavorites(); return f !== "" && f !== before }, 3000)
            fid = lastFavorites()
            put("page-" + fid + ".json", JSON.stringify({ id: fid, kind: "library", arg: "favorites", title: "Favorites",
                sections: [{ title: "", items: [
                    { k: "song", t: "Fav A", s: "Artist A", v: "vA", d: 185 },
                    { k: "album", t: "Album C", s: "Album • Artist C", b: "MPREb_C" } ] }] }))
            tryCompare(flist, "count", 2, 4000)
            tryCompare(fav, "x", 0, 2000)
            rows = []
            for (i = 0; i < flist.contentItem.children.length; i++) {
                ch = flist.contentItem.children[i]
                if (ch.hasOwnProperty("current")) rows.push(ch)
            }
            rows.sort(function (a, b) { return a.y - b.y })
            mouseClick(rows[0])
            tryVerify(function () { return sent("play\n" + fid + "\n0\n0\n") }, 3000)
            verify(!fav.open)
            verify(p.showNow)
            // Row context button opens options over Now Playing
            fav.open = true
            tryCompare(fav, "x", 0, 2000)
            var menu = findChild(p, "patchmanNetRowOptions")
            var ctx = findChild(rows[0], "patchmanNetFavoritesContext")
            var before2 = lastFavorites()
            mouseClick(ctx)
            verify(menu.open)
            compare(menu.title, "Fav A")
            p.chooseOption("fav")
            tryVerify(function () { return sent("fav\n" + fid + "\n0\n0\n") }, 3000)
            tryVerify(function () { var f = lastFavorites(); return f !== "" && f !== before2 }, 3000)
            verify(!p.back())      // the menu closes first
            verify(!menu.open)
            tryCompare(menu, "visible", false, 1000)
            // Album opens on the YouTube Music page
            fav.open = true
            tryCompare(fav, "x", 0, 2000)
            mouseClick(rows[1])
            verify(!p.showNow)
            compare(p.pages.length, 1)
            compare(p.page.kind, "browse")
            compare(p.page.arg, "MPREb_C")
        }

        // DLNA has no side panels, sideways drag does nothing
        function test_19_side_panels_dlna() {
            clearCmds()
            put("state.json", stateJson({ st: "playing", src: "dlna" }))
            var net = stateComponent.createObject(root, { dir: dir })
            var p = musicComponent.createObject(root, { net: net })
            leftovers = [p, net]
            tryCompare(net, "installed", true, 3000)
            p.showNow = true
            var np = findChild(p, "patchmanNetNowPlaying")
            tryCompare(np, "y", 0, 2000)
            var drag = findChild(p, "patchmanNetNowPlayingDrag")
            mousePress(drag, 60, 100)
            mouseMove(drag, 90, 100)
            mouseMove(drag, 300, 100)
            mouseRelease(drag, 300, 100)
            verify(!findChild(p, "patchmanNetQueue").open)
            verify(!findChild(p, "patchmanNetFavorites").open)
            verify(p.showNow)
        }

        // Spinner on Play/Pause only while loading
        function test_20_loading_mark() {
            clearCmds()
            put("state.json", stateJson({ st: "loading", src: "yt" }))
            var net = stateComponent.createObject(root, { dir: dir })
            var p = musicComponent.createObject(root, { net: net })
            leftovers = [p, net]
            tryCompare(net, "installed", true, 3000)
            p.showNow = true
            var mark = findChild(p, "patchmanNetLoading")
            tryCompare(mark, "visible", true, 3000)
            put("state.json", stateJson({ st: "playing", src: "yt" }))
            tryCompare(mark, "visible", false, 3000)
            put("state.json", stateJson({ st: "paused", src: "yt" }))
            wait(400)
            verify(!mark.visible)
        }

        // Drifting swipe still counts once sideways (Swipe.js rules)
        function test_21_swipe_drift() {
            compare(Swipe.lock(11, 3), 1)
            compare(Swipe.lock(5, 12), 2)
            compare(Swipe.lock(6, 6), 0)
            compare(Swipe.decide(90, 0, 480), 1)        // past a sixth
            compare(Swipe.decide(-60, -0.5, 480), -1)   // a flick
            compare(Swipe.decide(60, 0.1, 480), 0)      // short and slow
            clearCmds()
            put("state.json", stateJson({ st: "playing", src: "yt", idx: 0, qlen: 12 }))
            var items = []
            for (var i = 0; i < 12; i++) items.push({ t: "Song " + i, a: "A", d: 100 })
            put("queue.json", JSON.stringify({ idx: 0, items: items }))
            var net = stateComponent.createObject(root, { dir: dir })
            var p = musicComponent.createObject(root, { net: net })
            leftovers = [p, net]
            tryCompare(net, "installed", true, 3000)
            p.showNow = true
            var q = findChild(p, "patchmanNetQueue")
            q.open = true
            var list = findChild(p, "patchmanNetQueueList")
            tryCompare(list, "count", 12, 4000)
            tryCompare(q, "x", 0, 2000)
            verify(list.contentHeight > list.height)    // it scrolls
            var row = null
            for (var k = 0; k < list.contentItem.children.length; k++) {
                var c = list.contentItem.children[k]
                if (c.hasOwnProperty("current") && c.y === 85) row = c
            }
            verify(row !== null)
            mousePress(row, 400, 40)
            mouseMove(row, 385, 43)       // sideways first
            mouseMove(row, 330, 55)       // then drifting down
            mouseMove(row, 260, 65)
            mouseRelease(row, 260, 65)
            verify(!q.open)
            compare(list.contentY, 0)     // the list did not scroll
            // Autoplay sits above the list, not in it
            var bar = findChild(p, "patchmanNetAutoplay")
            verify(bar.mapToItem(q, 0, 0).y < list.y)
        }

        // ================================================================================================= //
        //   Options, settings and Sony's screens

        // Player options: level meter, Sony's sound settings
        function test_22_player_options_meter() {
            clearCmds()
            put("level", "-100.0 -100.0\n")
            put("level-dsp", "")
            put("state.json", stateJson({ st: "playing", src: "yt" }))
            var net = stateComponent.createObject(root, { dir: dir })
            var p = musicComponent.createObject(root, { net: net })
            leftovers = [p, net]
            tryCompare(net, "installed", true, 3000)
            p.showNow = true
            var np = findChild(p, "patchmanNetNowPlaying")
            var meter = findChild(p, "patchmanNetMeter")
            verify(!meter.visible)
            p.showPlayerOptions()
            var menu = findChild(p, "patchmanNetPlayerOptions")
            verify(menu.open)
            compare(menu.options.length, 3)
            compare(menu.options[0].label, "Sound settings")
            compare(menu.options[1].label, "Change Playback Screen")
            compare(menu.options[2].label, "Settings")
            menu.chosen("display")
            verify(menu.open)                       // its choices
            compare(menu.title, "Change Playback Screen")
            compare(menu.options.length, 3)
            compare(menu.options[2].label, "Digital Peak Meter")
            compare(menu.options[0].icon, np.radioOn)                       // (the artwork now)
            menu.chosen("display-meter")
            verify(net.meter)                       // at once
            compare(net.display, "meter")
            tryVerify(function () { return sent("display\nmeter\n") }, 3000)
            verify(meter.visible)
            // netplayd levels light the bars (they fall 20 dB a second)
            put("level", "-6.0 -12.0\n")
            tryVerify(function () { return Math.abs(meter.levelLeft + 6) < 0.5 && Math.abs(meter.levelRight + 12) < 0.5 }, 3000)
            compare(meter.source, "level")
            // pmlevel levels come first while there are any
            put("level-dsp", "-3.0 -4.0\n")
            tryVerify(function () { return Math.abs(meter.levelLeft + 3) < 0.5 && Math.abs(meter.levelRight + 4) < 0.5 }, 3000)
            compare(meter.source, "level-dsp")
            put("level-dsp", "")
            tryCompare(meter, "source", "level", 3000)
            verify(meter.position(-6) > meter.position(-12))
            compare(meter.position(-100), meter.x0)
            compare(meter.position(0), meter.x0 + meter.span)
            compare(meter.position(-20), meter.x0 + meter.span / 2)
            verify(!p.back())                       // the menu closes first
            verify(!menu.open)
            tryCompare(menu, "visible", false, 1000)
            // Sony's sound settings, asked of the page
            var spy = Qt.createQmlObject('import QtTest 1.0; SignalSpy { signalName: "soundSettings" }', root)
            spy.target = p
            p.showPlayerOptions()
            menu.chosen("display")
            compare(menu.options[2].icon, np.radioOn)                       // the meter now
            compare(menu.options[0].icon, np.radioOff)
            menu.close()
            p.showPlayerOptions()
            menu.chosen("sound")
            compare(spy.count, 1)
            spy.destroy()
            var settingsSpy = Qt.createQmlObject('import QtTest 1.0; SignalSpy { signalName: "systemSettings" }', root)
            settingsSpy.target = p
            p.showPlayerOptions()
            menu.chosen("settings")
            compare(settingsSpy.count, 1)
            settingsSpy.destroy()
        }

        // Sony's Options button on the card emulator page
        function test_23b_options_button_card_emulator() {
            put("state.json", stateJson({ st: "stopped" }))
            fakeScreens.screenID = "MusicPlayerTop"
            var grid = makeGrid()
            var h = homeComponent.createObject(root, { uiDir: Qt.resolvedUrl("nfcstub/"), diagUrl: dir + "net-diag.txt",
                                                        screenControllerOverride: fakeScreens, dialogManagerOverride: fakeDialogs })
            leftovers = [h, grid.parent]
            h.netState.dir = dir
            h.openPanel("nfc")
            verify(h.isOpen)
            compare(h.panel.objectName, "patchmanNfcHomePage")
            verify(h.panel.dialogs === fakeDialogs)
            verify(h.nfcShown)
            tryVerify(function () { return h.optionCatcher !== null && h.optionCatcher.visible }, 2000)
            compare(h.optionCatcher.x, 360)
            mouseClick(h.optionCatcher)
            compare(h.panel.optionsShown, 1)
            // Sony dialog open over the page: catcher stands aside
            fakeDialogs.dialogOpen()
            tryVerify(function () { return !h.optionCatcher.visible }, 2000)
            fakeDialogs.closed()
            tryVerify(function () { return h.optionCatcher.visible }, 2000)
            verify(h.back())
            verify(!h.isOpen)
            tryVerify(function () { return !h.optionCatcher.visible }, 2000)
            h.optionTapped()                         // (the page gone: nothing of its)
            compare(fakeScreens.screenID, "MusicPlayerTop")
        }

        // Sound settings from Now Playing and back
        function test_23_options_button_sound_settings() {
            put("state.json", stateJson({ st: "playing", src: "yt" }))
            fakeScreens.screenID = "MusicPlayerTop"
            fakeScreens.playerFrom = "MusicPlayerTop"
            fakeScreens.actions = []
            var grid = makeGrid()
            var h = homeComponent.createObject(root, { uiDir: Qt.resolvedUrl("net/"), diagUrl: dir + "net-diag.txt",
                                                        screenControllerOverride: fakeScreens, dialogManagerOverride: fakeDialogs })
            leftovers = [h, grid.parent]
            h.screenActionOverride = function (a) { fakeScreens.doAction(a) }
            h.netState.dir = dir
            tryCompare(h.netState, "playing", true, 3000)
            tryVerify(function () { return h.playerCatcher !== null && h.playerCatcher.visible }, 3000)
            h.playerCatcher.tappedButton()
            verify(h.isOpen && h.panel.showNow)
            compare(h.soundStage, "")
            tryCompare(h, "soundStage", "ready", 2000)       // Sony on its player screen, under it
            compare(fakeScreens.actions[0], "SwipeUp")
            compare(fakeScreens.screenID, "MusicPlayer")
            verify(h.isOpen && h.panel.enabled && h.panel.showNow)
            verify(!grid.cache["MusicPlayer"].visible)       // not drawn while it waits
            grid.cache["MusicPlayer"].visible = true         // (Sony shows it as it lays its screens out)
            h.placePlayerCatcher()
            verify(!grid.cache["MusicPlayer"].visible)
            tryVerify(function () { return h.optionCatcher.visible && h.backCatcher.visible && h.libraryCatcher.visible }, 2000)
            compare(h.optionCatcher.x, 360)
            // Options closed without Sound settings: Sony stays
            mouseClick(h.optionCatcher)
            var menu = findChild(h.panel, "patchmanNetPlayerOptions")
            verify(menu.open)
            verify(!h.panel.back())
            verify(!menu.open)
            wait(400)
            compare(h.soundStage, "ready")
            compare(fakeScreens.screenID, "MusicPlayer")
            // Sound settings: Sony's slide at once
            tryCompare(menu, "visible", false, 1000)
            mouseClick(h.optionCatcher)
            menu.close()
            menu.chosen("sound")
            verify(h.standing && !h.isOpen)          // the page's picture in Sony's player screen
            compare(h.picture.parent, grid.cache["MusicPlayer"])
            verify(h.picture.visible)
            verify(grid.cache["MusicPlayer"].visible)
            compare(h.picture.y, 0)                  // where the page is, in the screen
            compare(fakeScreens.actions[1], "SwipeUp")
            compare(fakeScreens.screenID, "SixBandEqualizerFromPlayer")
            compare(h.soundStage, "shown")
            fakeScreens.screenID = "DseeHXFromPlayer" // swiped to the next effect, in Sony's screens
            fakeScreens.updateScreen()
            compare(h.soundStage, "shown")
            // Back on the effect: Sony slides down onto Now Playing
            verify(h.back())
            compare(fakeScreens.actions[2], "SwipeDown")
            compare(fakeScreens.screenID, "MusicPlayer")
            compare(h.soundStage, "ready")
            verify(!h.standing && !h.picture.visible)
            verify(h.isOpen && h.panel.showNow && h.panel.enabled)
            // Now Playing goes (list in front): Sony back to Home under the page
            h.panel.showNow = false
            tryCompare(fakeScreens, "screenID", "MusicPlayerTop", 2000)
            compare(fakeScreens.actions[3], "SwipeDown")
            compare(h.soundStage, "")
            verify(h.isOpen)
            compare(h.openedOn, "MusicPlayerTop")
            verify(!h.optionCatcher.visible)        // only over Now Playing
            verify(grid.cache["MusicPlayer"].visible)
            wait(600)
            verify(h.isOpen)                        // the page is Home's
            // Library while Sony waits: slide down to Home
            h.panel.showNow = true
            tryCompare(h, "soundStage", "ready", 2000)
            tryVerify(function () { return h.libraryCatcher.visible }, 2000)
            var moved = []
            h.screenActionOverride = function (a) {
                moved.push({ a: a, standing: h.standing, cell: h.picture ? h.picture.parent : null })
                fakeScreens.doAction(a)
            }
            h.libraryCatcher.tappedButton()
            compare(moved.length, 1)
            compare(moved[0].a, "SwipeDown")
            verify(moved[0].standing)
            compare(moved[0].cell, grid.cache["MusicPlayer"])
            compare(fakeScreens.screenID, "MusicPlayerTop")
            verify(!h.isOpen && !h.standing)
            compare(h.soundStage, "")
            compare(h.openedOn, "MusicPlayerTop")
        }

        // Home read when the catchers are placed
        function test_24_home_read_late() {
            put("state.json", stateJson({ st: "playing", src: "yt" }))
            var quiet = { screenID: "UsbMassStorage" }    // a plain object: no change signals
            var h = homeComponent.createObject(root, { uiDir: Qt.resolvedUrl("net/"), diagUrl: dir + "net-diag.txt",
                                                        screenControllerOverride: quiet, dialogManagerOverride: fakeDialogs })
            leftovers = [h]
            h.netState.dir = dir
            tryCompare(h.netState, "playing", true, 3000)
            quiet.screenID = "MusicPlayerTop"             // Home now, unannounced
            h.openPanel("music")
            verify(h.isOpen)
            verify(h.onHome)
            verify(h.libraryCatcher !== null && h.libraryCatcher.visible)
        }

        // Page made at height 0 then sized, parts don't slide
        function test_25_no_slide_on_open() {
            clearCmds()
            put("state.json", stateJson({ st: "stopped", src: "yt" }))
            var net = stateComponent.createObject(root, { dir: dir })
            var p = musicComponent.createObject(root, { net: net, width: 0, height: 0 })
            leftovers = [p, net]
            p.width = 480
            p.height = 674
            var np = findChild(p, "patchmanNetNowPlaying")
            compare(np.y, np.height)
            verify(!np.visible)
            wait(50)
            verify(!np.visible)
            verify(!findChild(p, "patchmanNetQueue").visible)
            verify(!findChild(p, "patchmanNetFavorites").visible)
            // Opening it still slides
            p.showNow = true
            verify(np.y > 0)
            tryCompare(np, "y", 0, 2000)
        }

        // Now Playing dragged up moves Sony's grid
        function test_26_drag_up_and_home_swipe() {
            put("state.json", stateJson({ st: "playing", src: "yt" }))
            fakeScreens.screenID = "MusicPlayerTop"
            fakeScreens.playerFrom = "MusicPlayerTop"
            fakeScreens.actions = []
            var grid = makeGrid()
            var h = homeComponent.createObject(root, { uiDir: Qt.resolvedUrl("net/"), diagUrl: dir + "net-diag.txt",
                                                        screenControllerOverride: fakeScreens, dialogManagerOverride: fakeDialogs })
            leftovers = [h, grid.parent]
            h.screenActionOverride = function (a) { fakeScreens.doAction(a) }
            h.netState.dir = dir
            tryCompare(h.netState, "playing", true, 3000)
            tryVerify(function () { return h.netOwns }, 3000)
            function go(screen) { fakeScreens.screenID = screen; fakeScreens.updateScreen() }
            h.goToNowPlaying()
            tryCompare(h, "soundStage", "ready", 2000)
            var drag = findChild(h.panel, "patchmanNetNowPlayingDrag")
            // A little: grid follows the finger, released short it slides back
            mousePress(drag, 240, 300)
            mouseMove(drag, 240, 285, 100)           // (slowly: not a flick)
            mouseMove(drag, 240, 230, 150)
            compare(h.soundStage, "drag")
            verify(h.standing)
            compare(h.picture.parent, grid.cache["MusicPlayer"])
            compare(grid.y, grid.baseY - 70)
            verify(h.panel.enabled)                  // (the finger still on it)
            mouseMove(drag, 240, 230, 150)
            mouseRelease(drag, 240, 230, Qt.LeftButton, Qt.NoModifier, 50)
            tryCompare(grid, "y", grid.baseY, 1000)
            tryCompare(h, "soundStage", "ready", 1000)
            verify(!h.standing && h.isOpen && h.panel.enabled)
            compare(fakeScreens.screenID, "MusicPlayer")
            // Far enough: Sony's slide from where the grid is
            mousePress(drag, 240, 300)
            mouseMove(drag, 240, 285)
            mouseMove(drag, 240, 150)
            mouseMove(drag, 240, 30)
            mouseRelease(drag, 240, 30)
            compare(fakeScreens.screenID, "SixBandEqualizerFromPlayer")
            compare(h.soundStage, "shown")
            verify(h.standing)
            // Effect dragged down by the finger: Now Playing in its place
            go("MusicPlayer")
            compare(h.soundStage, "ready")
            verify(h.isOpen && h.panel.showNow && !h.standing)
            // Go-to-player on the effect: same as Back
            h.openSoundSettings()
            compare(h.soundStage, "shown")
            h.goToNowPlaying()
            compare(fakeScreens.screenID, "MusicPlayer")
            compare(h.soundStage, "ready")
            // Sony leaves the effect elsewhere (Library): page not there
            h.openSoundSettings()
            compare(h.soundStage, "shown")
            go("MusicPlayerTop")
            compare(h.soundStage, "")
            verify(!h.isOpen && !h.standing && !h.picture.visible)
            verify(!h.panel.visible)
            wait(700)
            verify(!h.isOpen)
            compare(h.soundStage, "")
            // Home swiped up while the network player has the output
            fakeScreens.startedSwipe(2, "swipe")
            compare(h.soundStage, "up")
            verify(h.standing && !h.isOpen)
            compare(h.picture.parent, grid.cache["MusicPlayer"])
            verify(h.panel.showNow)
            fakeScreens.finishedSwipeAction(false)
            compare(h.soundStage, "")
            verify(!h.standing && !h.panel.visible)
            // All the way: Now Playing on the player screen, Sony under it
            fakeScreens.startedSwipe(2, "swipe")
            fakeScreens.finishedSwipeAction(true)
            go("MusicPlayer")
            compare(h.soundStage, "ready")
            verify(h.isOpen && h.panel.showNow && h.panel.enabled && !h.standing)
            compare(h.openedOn, "MusicPlayerTop")
            // List in front: Sony back to Home under the page
            h.panel.showNow = false
            tryCompare(fakeScreens, "screenID", "MusicPlayerTop", 2000)
            compare(h.soundStage, "")
            verify(h.isOpen)
            // Not while the page is open
            fakeScreens.startedSwipe(2, "swipe")
            compare(h.soundStage, "")
            fakeScreens.screenID = "MusicPlayerTop"
        }

        // Up next row options: Play next, Remove, favorites
        function test_27_up_next_row_options() {
            clearCmds()
            put("state.json", stateJson({ st: "playing", src: "yt", idx: 1, qlen: 3, qv: 0 }))
            var net = stateComponent.createObject(root, { dir: dir })
            var p = musicComponent.createObject(root, { net: net })
            leftovers = [p, net]
            tryCompare(net, "installed", true, 3000)
            p.showNow = true
            findChild(p, "patchmanNetUpNext").clicked()
            var q = findChild(p, "patchmanNetQueue")
            put("queue.json", JSON.stringify({ idx: 1, items: [{ src: "yt", v: "aaa", t: "One", fav: true },
                                                              { src: "yt", v: "bbb", t: "Two" },
                                                              { src: "yt", v: "ccc", t: "Three" }] }))
            tryCompare(findChild(p, "patchmanNetQueueList"), "count", 3, 4000)
            tryCompare(q, "x", 0, 2000)
            var more = {}
            var all = findAll(q, "patchmanNetQueueContext")
            for (var i = 0; i < all.length; i++) more[all[i].rowIndex] = all[i]
            verify(more[0].visible && more[1].visible && more[2].visible)
            var menu = findChild(p, "patchmanNetPlayerOptions")
            function close() { menu.close(); tryCompare(menu, "visible", false, 1000) }
            // Song after the current one
            mouseClick(more[2])
            verify(menu.open)
            compare(menu.title, "Three")
            compare(menu.options.length, 3)
            compare(menu.options[0].label, "Play next")
            compare(menu.options[1].label, "Remove from Up next")
            compare(menu.options[2].label, "Add to favorites")
            menu.chosen("q-next")
            close()
            tryVerify(function () { return sent("queue-edit\n2\nccc\nnext\n") }, 3000)
            // One before it, a favourite
            mouseClick(more[0])
            compare(menu.options[1].label, "Remove from Up next")
            compare(menu.options[2].label, "Remove from favorites")
            menu.chosen("q-remove")
            close()
            tryVerify(function () { return sent("queue-edit\n0\naaa\nremove\n") }, 3000)
            mouseClick(more[0])
            menu.chosen("q-fav")
            close()
            tryVerify(function () { return sent("fav-q\n0\naaa\n") }, 3000)
            // Song playing now: favourites only
            mouseClick(more[1])
            compare(menu.title, "Two")
            compare(menu.options.length, 1)
            compare(menu.options[0].label, "Add to favorites")
            verify(!p.back())                       // the menu closes first
            tryCompare(menu, "visible", false, 1000)
            verify(q.open)
            // netplayd moved a song: Up next reads the queue again
            clearCmds()
            put("state.json", stateJson({ st: "playing", src: "yt", idx: 1, qlen: 3, qv: 1 }))
            tryVerify(function () { return sent("queue\n") }, 4000)
        }

        // Up next drag and drop
        function test_28_up_next_drag_and_drop() {
            clearCmds()
            put("state.json", stateJson({ st: "playing", src: "yt", idx: 1, qlen: 4, qv: 0 }))
            var net = stateComponent.createObject(root, { dir: dir })
            var p = musicComponent.createObject(root, { net: net })
            leftovers = [p, net]
            tryCompare(net, "installed", true, 3000)
            p.showNow = true
            findChild(p, "patchmanNetUpNext").clicked()
            var q = findChild(p, "patchmanNetQueue")
            put("queue.json", JSON.stringify({ idx: 1, items: [{ src: "yt", v: "aaa", t: "One" }, { src: "yt", v: "bbb", t: "Two" },
                                                              { src: "yt", v: "ccc", t: "Three" }, { src: "yt", v: "ddd", t: "Four" }] }))
            var list = findChild(p, "patchmanNetQueueList")
            tryCompare(list, "count", 4, 4000)
            tryCompare(q, "x", 0, 2000)
            net.sent = 0
            // Quick press is still a tap (plays it)
            mouseClick(list, 200, 85 * 2 + 42)
            tryVerify(function () { return sent("playq\n2\n") }, 3000)
            // "One" held, dragged down past two rows, released
            mousePress(list, 200, 42)
            wait(600)
            compare(q.dragFrom, 0)
            verify(!list.interactive)
            // Floating: raised on a lighter surface, others dimmed
            var lifted = findAll(q, "patchmanNetQueueLifted").filter(function (r) { return r.visible })
            compare(lifted.length, 1)
            tryCompare(lifted[0].parent, "scale", 1.04, 1000)
            mouseMove(list, 200, 42 + 60)
            mouseMove(list, 200, 42 + 120)
            mouseMove(list, 200, 42 + 175)
            compare(q.dragTo, 2)
            mouseRelease(list, 200, 42 + 175)
            compare(q.dragFrom, -1)
            verify(list.interactive)
            var order = q.queue.items.map(function (it) { return it.t }).join(" ")
            compare(order, "Two Three One Four")
            compare(q.queue.idx, 0)                  // "Two" plays on, now first
            tryVerify(function () { return sent("queue-edit\n0\naaa\nmove\n2\n") }, 3000)
            // Released where it was: nothing
            clearCmds()
            mousePress(list, 200, 85 * 3 + 42)
            wait(600)
            mouseMove(list, 200, 85 * 3 + 50)
            mouseRelease(list, 200, 85 * 3 + 50)
            compare(q.queue.items.map(function (it) { return it.t }).join(" "), "Two Three One Four")
            wait(300)
            verify(!sent("queue-edit\n3\nddd\nmove\n3\n"))
        }

        // Sony's mini player shows the network player's song
        function test_29_mini_player() {
            clearCmds()
            put("state.json", stateJson({ st: "playing", src: "yt", t: "Net Song", shuffle: false, repeat: 0 }))
            fakeScreens.screenID = "MusicPlayerTop"
            var sonyBar = Qt.createQmlObject('import QtQuick 2.3; Item { y: 602; width: 480; height: 158; property var properties: ({ playTitle: "Sony Song" }); '
                                             + 'signal prevButtonClicked(); signal playButtonClicked(); signal nextButtonClicked(); '
                                             + 'signal shuffleButtonClicked(); signal repeatButtonClicked(); '
                                             + 'property int sonyTaps: 0; MouseArea { anchors.fill: parent; onClicked: parent.sonyTaps++ } }', root)
            var h = homeComponent.createObject(root, { uiDir: Qt.resolvedUrl("net/"), diagUrl: dir + "net-diag.txt",
                                                        screenControllerOverride: fakeScreens, dialogManagerOverride: fakeDialogs })
            leftovers = [h, sonyBar]
            h.netState.dir = dir
            tryCompare(h.netState, "playing", true, 3000)
            tryVerify(function () { return h.netOwns }, 3000)
            fakeScreens.screenID = "VinylProcessorFromPlayer"
            fakeScreens.updateScreen()
            tryVerify(function () { return h.miniBars.length === 1 }, 2000)
            var bar = h.miniBars[0]
            compare(bar.parent, sonyBar)
            verify(bar.visible)
            compare(bar.width, 480)
            compare(bar.height, 158)
            compare(findChild(bar, "patchmanNetMiniTitle").text, "Net Song")
            verify(findChild(bar, "patchmanNetMiniShuffle").visible)
            // Its buttons are the network player's, Sony's under it takes nothing
            h.netState.sent = 0
            mouseClick(findChild(bar, "patchmanNetMiniPlay"))
            tryVerify(function () { return sent("toggle\n") }, 3000)
            mouseClick(findChild(bar, "patchmanNetMiniNext"))
            tryVerify(function () { return sent("next\n") }, 3000)
            mouseClick(bar, 240, 20)
            compare(sonyBar.sonyTaps, 0)
            // Song changes
            put("state.json", stateJson({ st: "playing", src: "yt", t: "Next Song" }))
            tryCompare(findChild(bar, "patchmanNetMiniTitle"), "text", "Next Song", 3000)
            // Sony's bar at 110 px (no title): buttons only
            sonyBar.height = 110
            compare(bar.height, 110)
            verify(!findChild(bar, "patchmanNetMiniTitle").visible)
            // On Home too: swipe up goes to the player screen
            fakeScreens.screenID = "MusicPlayerTop"
            fakeScreens.updateScreen()
            verify(bar.visible)
            sonyBar.height = 158
            fakeScreens.actions = []
            h.screenActionOverride = function (a) { fakeScreens.actions = fakeScreens.actions.concat([a]) }
            var area = findChild(bar, "patchmanNetMiniArea")
            mousePress(area, 240, 110)              // on the play button: still a swipe
            mouseMove(area, 240, 95)
            mouseMove(area, 240, 60)
            mouseMove(area, 240, 20)
            mouseRelease(area, 240, 20)
            compare(fakeScreens.actions[0], "SwipeUp")
            mouseClick(area, 240, 20)
            compare(fakeScreens.actions[1], "SwipeUp")
            // Elsewhere (Sony's player playing): Sony's own
            fakeScreens.screenID = "AlbumList"
            fakeScreens.updateScreen()
            verify(!bar.visible)
            fakeScreens.screenID = "VinylProcessorFromPlayer"
            fakeScreens.updateScreen()
            verify(bar.visible)
            h.lastSource = "sony"
            put("state.json", stateJson({ st: "stopped", src: "yt", t: "Next Song" }))
            tryVerify(function () { return !h.netOwns }, 3000)
            verify(!bar.visible)
            compare(h.miniBars.length, 1)                     // made once
            fakeScreens.screenID = "MusicPlayerTop"
        }

        // Now Playing options in Sony's option menu (kMid9211)
        function test_30_sony_option_menu() {
            clearCmds()
            put("state.json", stateJson({ st: "playing", src: "yt", meter: false }))
            var sony = Qt.createQmlObject('import QtQuick 2.3; QtObject { signal selected(var item_id); signal closed(); signal accepted(); signal rejected(); '
                                          + 'property string lastName: ""; property var lastModel: null; '
                                          + 'function open(name, top, bottom, model) { lastName = name; lastModel = model; return "OptionMenu" } }', root)
            var net = stateComponent.createObject(root, { dir: dir })
            var p = musicComponent.createObject(root, { net: net, dialogs: sony })
            leftovers = [p, net, sony]
            tryCompare(net, "installed", true, 3000)
            p.showNow = true
            var spy = Qt.createQmlObject('import QtTest 1.0; SignalSpy { signalName: "soundSettings" }', root)
            spy.target = p
            leftovers.push(spy)
            p.showPlayerOptions()
            compare(sony.lastName, "kMid9211")
            var m = sony.lastModel
            compare(m.count(), 3)
            compare(m.level(0), 1)
            compare(m.listData(0), "Sound settings")
            compare(m.listData(1), "Change Playback Screen")
            compare(m.listData(2), "Settings")
            compare(m.listIndex(0), 100)
            compare(m.parentIndex(1), -1)
            verify(m.coverIcon(0).indexOf("data:image/png;base64,") === 0)
            compare(m.coverIcon(2), "qrc:/ic_option_settings.png")
            verify(!findChild(p, "patchmanNetPlayerOptions").open)   // (not Patchman's own menu)
            sony.selected(100)
            sony.accepted()
            compare(spy.count, 1)
            // Closed without a choice: nothing more taken from the dialog manager
            p.showPlayerOptions()
            sony.closed()
            sony.selected(101)
            wait(300)
            verify(!net.meter)
            compare(spy.count, 1)
            // Change Playback Screen: its choices in Sony's menu again
            p.showPlayerOptions()
            sony.selected(101)
            sony.accepted()
            compare(m.listData(0), "Sound settings")       // (not at once)
            tryVerify(function () { return m.listData(0) === "Standard" }, 2000)
            compare(sony.lastName, "kMid9211")
            var d = sony.lastModel
            compare(d.count(), 3)
            compare(d.listData(0), "Standard")
            compare(d.listData(1), "Spectrum Analyzer")
            compare(d.listData(2), "Digital Peak Meter")
            // radio marks at Sony's option icon size 66 x 88
            var np = findChild(p, "patchmanNetNowPlaying")
            compare(d.coverIcon(0), np.radioOn)
            compare(d.coverIcon(1), np.radioOff)
            verify(np.radioOn.indexOf("data:image/png;base64,") === 0)
            var mark = Qt.createQmlObject('import QtQuick 2.3; Image { }', root)
            leftovers.push(mark)
            mark.source = np.radioOn
            tryCompare(mark, "status", Image.Ready, 2000)
            compare(mark.sourceSize.width, 66)
            compare(mark.sourceSize.height, 88)
            sony.selected(102)
            verify(net.meter)
            compare(net.display, "meter")
        }

        // Options > Settings: SettingTop over the player screen
        function test_31_system_settings() {
            put("state.json", stateJson({ st: "playing", src: "yt" }))
            fakeScreens.screenID = "MusicPlayerTop"
            fakeScreens.playerFrom = "MusicPlayerTop"
            fakeScreens.actions = []
            var grid = makeGrid()
            var sony = Qt.createQmlObject('import QtQuick 2.3; QtObject { signal selected(var item_id); signal closed(); signal accepted(); signal rejected(); '
                                          + 'signal dialogOpen(); signal dialogInitialize(); '
                                          + 'property var lastModel: null; '
                                          + 'function open(name, top, bottom, model) { lastModel = model; return "OptionMenu" } }', root)
            var h = homeComponent.createObject(root, { uiDir: Qt.resolvedUrl("net/"), diagUrl: dir + "net-diag.txt",
                                                        screenControllerOverride: fakeScreens, dialogManagerOverride: sony })
            leftovers = [h, grid.parent, sony]
            function go(screen) { fakeScreens.screenID = screen; fakeScreens.updateScreen() }
            h.screenActionOverride = function (a) {
                fakeScreens.actions = fakeScreens.actions.concat([a])
                if (a === "SettingTop" && h.isPlayerScreen(fakeScreens.screenID)) go("SettingTop")
                else fakeScreens.doAction(a)
            }
            h.netState.dir = dir
            tryCompare(h.netState, "playing", true, 3000)
            h.goToNowPlaying()
            tryCompare(h, "soundStage", "ready", 2000)
            // From Now Playing
            h.openSystemSettings()
            compare(fakeScreens.actions[fakeScreens.actions.length - 1], "SettingTop")
            compare(fakeScreens.screenID, "SettingTop")
            compare(h.soundStage, "settings")
            verify(h.standing && !h.isOpen)
            compare(h.picture.parent, grid.cache["MusicPlayer"])
            // Sony's settings window hides its player screen, so does the page
            grid.cache["MusicPlayer"].visible = false
            verify(h.picture.sourceItem === h.panel)
            verify(h.picture.hideSource)
            go("PlaySetting")                        // deeper in Sony's settings
            compare(h.soundStage, "settings")
            go("SettingTop")
            grid.cache["MusicPlayer"].visible = true
            go("MusicPlayer")                        // Sony's Back: the player screen, Now Playing again
            compare(h.soundStage, "ready")
            verify(h.isOpen && h.panel.showNow && !h.standing)
            // From an effect: down to the player screen first, then on
            h.openSoundSettings()
            compare(h.soundStage, "shown")
            h.openSystemSettings()
            tryCompare(fakeScreens, "screenID", "SettingTop", 2000)
            compare(h.soundStage, "settings")
            verify(h.standing)
            // Library from the settings: page goes
            go("MusicPlayerTop")
            compare(h.soundStage, "")
            verify(!h.isOpen && !h.standing)
            // Effect's Options: Sony's rows and Settings
            h.goToNowPlaying()
            tryCompare(h, "soundStage", "ready", 2000)
            h.openSoundSettings()
            compare(h.soundStage, "shown")
            h.optionTapped()
            var m = sony.lastModel
            compare(m.count(), 1)                    // (no navigation bar of Sony's here: Settings alone)
            compare(m.listData(0), "Settings")
            compare(m.listIndex(0), 200)
            sony.selected(200)
            tryCompare(fakeScreens, "screenID", "SettingTop", 2000)
            compare(h.soundStage, "settings")
            go("MusicPlayer")
            compare(h.soundStage, "ready")
            fakeScreens.screenID = "MusicPlayerTop"
        }

        // Sony's own sound settings: Options has Settings too
        function test_36_sony_player_settings() {
            put("state.json", stateJson({ st: "stopped", src: "yt" }))
            fakeScreens.actions = []
            var sony = Qt.createQmlObject('import QtQuick 2.3; QtObject { signal selected(var item_id); signal closed(); signal accepted(); signal rejected(); '
                                          + 'signal dialogOpen(); signal dialogInitialize(); '
                                          + 'property var lastModel: null; '
                                          + 'function open(name, top, bottom, model) { lastModel = model; return "OptionMenu" } }', root)
            var h = homeComponent.createObject(root, { uiDir: Qt.resolvedUrl("net/"), diagUrl: dir + "net-diag.txt",
                                                        screenControllerOverride: fakeScreens, dialogManagerOverride: sony })
            leftovers = [h, sony]
            function go(screen) { fakeScreens.screenID = screen; fakeScreens.updateScreen() }
            go("SixBandEqualizerFromPlayer")
            compare(h.soundStage, "")
            verify(!h.isOpen)
            h.optionTapped()
            var m = sony.lastModel
            verify(m !== null, "the effect's menu, with Settings")
            compare(m.listData(m.count() - 1), "Settings")
            // Patchman screen table: SettingTop straight from the effect
            var direct = true
            h.screenActionOverride = function (a) {
                fakeScreens.actions = fakeScreens.actions.concat([a])
                if (a === "SettingTop" && (direct || h.isPlayerScreen(fakeScreens.screenID))) go("SettingTop")
                else if (a === "SwipeDown" && h.isEffectScreen(fakeScreens.screenID)) go("MusicPlayer")
            }
            sony.selected(200)
            compare(fakeScreens.actions, ["SettingTop"])
            compare(fakeScreens.screenID, "SettingTop")
            wait(900)
            compare(fakeScreens.actions, ["SettingTop"], "no slide down")
            // Sony's own table: Sony stays, then via its player screen
            direct = false
            fakeScreens.actions = []
            go("SixBandEqualizerFromPlayer")
            h.optionTapped()
            sony.selected(200)
            compare(fakeScreens.actions, ["SettingTop"])
            tryCompare(fakeScreens, "screenID", "SettingTop", 3000)
            compare(fakeScreens.actions, ["SettingTop", "SwipeDown", "SettingTop"])
            compare(h.soundStage, "")
            verify(!h.isOpen)
            fakeScreens.screenID = "MusicPlayerTop"
        }

        // Bluetooth output tells wifid to prefer 5 GHz
        function test_37_bluetooth_tells_wifi() {
            var header = Qt.createQmlObject('import QtQuick 2.3; QtObject { property string outputType: "HeadPhone" }', root)
            var win = Qt.createQmlObject('import QtQuick 2.3; Item { property var headerArea: null; property var basicPlayerControls: ({ playState: false }) }', root)
            win.headerArea = header
            var h = homeComponent.createObject(root, { uiDir: Qt.resolvedUrl("net/"), diagUrl: dir + "net-diag.txt", wifiCommandUrl: dir + "wifi-cmd.9" })
            leftovers = [h, win, header]
            put("wifi-cmd.9", "")
            h.windowOverride = win
            verify(!h.bluetoothOut)
            header.outputType = "Bluetooth"
            verify(h.bluetoothOut)
            tryVerify(function () { fetch("wifi-cmd.9"); return files["wifi-cmd.9"] === "bluetooth\n1\n" }, 3000)
            header.outputType = "HeadPhone"
            tryVerify(function () { fetch("wifi-cmd.9"); return files["wifi-cmd.9"] === "bluetooth\n0\n" }, 3000)
        }

        // Power menu replaces Sony's "Power off?" dialog
        function test_32_power_menu() {
            var host = Qt.createQmlObject('import QtQuick 2.3\nItem {\nwidth: 480; height: 800\nsignal accepted()\nsignal rejected()\n'
                                          + 'property string top_message: ""\nproperty string bottom_message: ""\nstate: "NoneDialog"\n'
                                          + 'states: [State { name: "NoneDialog" }, State { name: "OkCancelDialog" }]\n'
                                          + 'Item {\nproperty string source: "qrc:/components/dialog/OkCancelDialog.qml"\n'
                                          + 'property var item: sonyBox\nItem { id: sonyBox; objectName: "sonyBox"; anchors.fill: parent }\n}\n}\n', root)
            host.z = 1000                            // over earlier tests
            var comp = Qt.createComponent(Qt.resolvedUrl("net/PowerMenu.qml"))
            compare(comp.status, Component.Ready)
            var menu = comp.createObject(host, { dialog: host, powerText: "Power off? (Sony's text)", hookCmd: dir + "hook-cmd" })
            leftovers = [host]
            var sonyBox = findChild(host, "sonyBox")
            verify(!menu.visible)
            // Screen on or off, from the backlight
            put("brightness", "0\n")
            menu.brightnessUrl = dir + "brightness"
            menu.readLit()
            tryCompare(menu, "lit", false, 4000)
            put("brightness", "120\n")
            tryCompare(menu, "lit", true, 3000)
            menu.brightnessUrl = dir + "no-such-file"
            menu.readLit()
            wait(200)
            verify(menu.lit, "unreadable counts as on")
            // Another Sony OK/Cancel dialog: left alone
            host.bottom_message = "Something else?"
            host.state = "OkCancelDialog"
            verify(!menu.visible)
            verify(sonyBox.visible)
            host.state = "NoneDialog"
            // Power dialog: menu in its place, Sony's box hidden
            host.bottom_message = "Power off? (Sony's text)"
            host.state = "OkCancelDialog"
            verify(menu.visible)
            verify(!sonyBox.visible)
            var spy = Qt.createQmlObject('import QtTest 1.0; SignalSpy { signalName: "accepted" }', root)
            spy.target = host
            leftovers.push(spy)
            // buttons' own clicked() (earlier tests can leave the mouse grabbed)
            findChild(menu, "patchmanPowerMenu_off").clicked(null)
            compare(spy.count, 1)                    // Sony's own OK: power off
            put("hook-cmd", "")
            findChild(menu, "patchmanPowerMenu_restart").clicked(null)
            verify(menu.restarting)
            // Sony's power-off screen saying "Restarting"
            var screen = findChild(root, "patchmanRestartScreen") || findChild(menu.topItem(), "patchmanRestartScreen")
            verify(screen !== null)
            verify(screen.visible)
            compare(screen.parent, menu.topItem())
            compare(screen.width, menu.topItem().width)
            compare(findChild(screen, "patchmanRestartLogo").source.toString(), "qrc:/sys_shutdown_logo.png")
            var label = findChild(screen, "patchmanRestartText")
            compare(label.text, "Restarting")
            compare(Math.round(label.mapToItem(screen, 0, label.baselineOffset).y), 556 + Math.round((screen.height - 800) / 2))
            tryVerify(function () { fetch("hook-cmd"); return files["hook-cmd"] === "reboot\n" }, 3000)
            compare(spy.count, 1)
            host.state = "NoneDialog"                // Sony's Back
            verify(!menu.visible)
            verify(screen.visible)                   // (still restarting)
            screen.destroy()
        }

        // Power menu is system wide (Sony's main window 0x611889)
        function test_33_power_menu_system_wide() {
            var win = Qt.createQmlObject('import QtQuick 2.3\nItem {\nwidth: 480; height: 800\nz: 1000\n'
                + 'Loader {\nid: loader\nobjectName: "dialogLayer"\nanchors.fill: parent\nsourceComponent: Component {\nItem {\n'
                + 'signal accepted()\nsignal rejected()\nproperty string top_message: ""\nproperty string bottom_message: ""\n'
                + 'state: "NoneDialog"\nstates: [State { name: "NoneDialog" }, State { name: "OkCancelDialog" }]\n'
                + 'Item {\nproperty string source: "qrc:/components/dialog/OkCancelDialog.qml"\nproperty var item: sonyBox\n'
                + 'Item { id: sonyBox; objectName: "sonyBox"; anchors.fill: parent }\n}\n}\n}\n}\n'
                + 'Loader {\nobjectName: "powerMenuLoader"\nanchors.fill: parent\nsource: "' + Qt.resolvedUrl("net/PowerMenu.qml") + '"\n'
                + 'onLoaded: item.dialog = Qt.binding(function () { return loader.item })\n}\n}\n', root)
            leftovers = [win]
            var host = findChild(win, "dialogLayer").item
            var menu = findChild(win, "powerMenuLoader").item
            verify(host !== null && menu !== null)
            // Card emulator splash loads beside the menu
            var splash = findChild(win, "patchmanNfcSplash")
            verify(splash !== null, "the splash is loaded with the power menu")
            verify(!menu.visible)
            compare(splash.width, 480)
            compare(splash.height, 800)
            put("brightness", "120\n")
            put("splash-state.json", '{"nfc":"emulating","active":"Card","cards":[{"name":"Card","type":"felica"}],"reads":0}')
            splash.nfcState.stateUrl = dir + "splash-state.json"
            splash.nfcState.commandUrl = dir + "splash-cmd"
            splash.nfcState.interval = 50
            tryCompare(splash, "seen", 0, 3000)
            put("splash-state.json", '{"nfc":"emulating","active":"Card","cards":[{"name":"Card","type":"felica"}],"reads":1}')
            tryCompare(splash, "shown", true, 3000)
            var panel = findChild(splash, "patchmanNfcSplashPanel")
            tryCompare(panel, "opacity", 1, 1000)
            verify(panel.visible)
            var p = panel.mapToItem(win, 0, 0)
            compare(p.y, 54)
            splash.dismiss()
            compare(menu.dialog, host)
            compare(menu.width, 480)
            compare(menu.height, 800)
            menu.powerText = "Power off? (Sony's text)"
            menu.hookCmd = dir + "hook-cmd"
            var sonyBox = findChild(host, "sonyBox")
            host.bottom_message = "Something else?"
            host.state = "OkCancelDialog"
            verify(!menu.visible)
            verify(sonyBox.visible)
            host.state = "NoneDialog"
            host.top_message = "Power off? (Sony's text)"
            host.bottom_message = ""
            host.state = "OkCancelDialog"
            verify(menu.visible)
            verify(!sonyBox.visible)
            var spy = Qt.createQmlObject('import QtTest 1.0; SignalSpy { signalName: "accepted" }', root)
            spy.target = host
            leftovers.push(spy)
            findChild(menu, "patchmanPowerMenu_off").clicked(null)
            compare(spy.count, 1)
            put("hook-cmd", "")
            findChild(menu, "patchmanPowerMenu_restart").clicked(null)
            tryVerify(function () { fetch("hook-cmd"); return files["hook-cmd"] === "reboot\n" }, 3000)
            host.state = "NoneDialog"
            verify(!menu.visible)
            verify(sonyBox.visible)
        }

        // Library from the page over Home: fade to black, then Home
        function test_35_library_fade_to_home() {
            put("state.json", stateJson({ st: "playing", src: "yt" }))
            fakeScreens.screenID = "MusicPlayerTop"
            var grid = makeGrid()
            var h = homeComponent.createObject(root, { uiDir: Qt.resolvedUrl("net/"), diagUrl: dir + "net-diag.txt",
                                                        screenControllerOverride: fakeScreens, dialogManagerOverride: fakeDialogs })
            leftovers = [h, grid.parent]
            h.netState.dir = dir
            tryCompare(h.netState, "playing", true, 3000)
            h.openPanel("music")
            verify(h.isOpen && !h.panel.showNow)
            tryVerify(function () { return h.libraryCatcher !== null && h.libraryCatcher.visible }, 2000)
            var cell = grid.cache["MusicPlayerTop"]
            var curtain = findChild(h, "patchmanNetCurtain")
            verify(curtain !== null && !curtain.visible)
            var t0 = Date.now()
            h.libraryCatcher.tappedButton()
            verify(!h.isOpen && h.leaving)
            verify(!h.libraryCatcher.visible)
            verify(h.panel.visible && !h.panel.enabled)
            // The black: over Home, under the page, where the page is
            verify(curtain.visible)
            compare(curtain.parent, h.panel.parent)
            compare(curtain.y, h.panel.y)
            compare(curtain.height, h.panel.height)
            verify(curtain.z < h.panel.z)
            tryVerify(function () { return h.panel.opacity === 0 }, 500)
            verify(h.panel.visible && curtain.visible)          // black for a while
            compare(cell.opacity, 1)                            // (Sony's Home screen left alone)
            tryVerify(function () { return !h.panel.visible }, 1000)
            var took = Date.now() - t0
            verify(took >= 200 && took < 600, "Home after " + took + " ms")
            verify(!curtain.visible)
            compare(h.panel.opacity, 1)
            verify(h.panel.enabled && !h.leaving)
            // Opened again while fading: whole at once, no black
            h.openPanel("music")
            verify(h.isOpen)
            h.libraryCatcher.tappedButton()
            verify(h.leaving && curtain.visible)
            h.openPanel("music")
            verify(!h.leaving && h.isOpen && h.panel.enabled)
            verify(!curtain.visible)
            tryCompare(h.panel, "opacity", 1, 1000)
            wait(300)
            verify(h.panel.visible)
            // Sony's Back on the page's first level: same fade to Home
            verify(h.back())
            verify(h.leaving && curtain.visible)
            tryVerify(function () { return !h.panel.visible }, 1000)
            verify(!curtain.visible && !h.leaving)
            compare(h.panel.opacity, 1)
        }

        // From Sony's settings back to the page, then Home
        function test_38_settings_then_home() {
            put("state.json", stateJson({ st: "playing", src: "yt" }))
            fakeScreens.screenID = "MusicPlayerTop"
            fakeScreens.playerFrom = "MusicPlayerTop"
            fakeScreens.actions = []
            var grid = makeGrid()
            var h = homeComponent.createObject(root, { uiDir: Qt.resolvedUrl("net/"), diagUrl: dir + "net-diag.txt",
                                                        screenControllerOverride: fakeScreens, dialogManagerOverride: fakeDialogs })
            leftovers = [h, grid.parent]
            function go(screen) { fakeScreens.screenID = screen; fakeScreens.updateScreen() }
            var slow = false                         // Sony's slide down still on its way
            h.screenActionOverride = function (a) {
                if (a === "SettingTop" && h.isPlayerScreen(fakeScreens.screenID)) { fakeScreens.actions = fakeScreens.actions.concat([a]); go("SettingTop") }
                else if (a === "SwipeDown" && slow) fakeScreens.actions = fakeScreens.actions.concat([a])
                else fakeScreens.doAction(a)
            }
            h.netState.dir = dir
            tryCompare(h.netState, "playing", true, 3000)
            var curtain = findChild(h, "patchmanNetCurtain")
            for (var round = 0; round < 2; round++) {
                var byLibrary = round === 1
                h.openPanel("music")
                h.goToNowPlaying()
                tryCompare(h, "soundStage", "ready", 2000)
                h.openSystemSettings()
                compare(fakeScreens.screenID, "SettingTop")
                go("MusicPlayer")                    // Sony's Back: Now Playing again
                compare(h.soundStage, "ready")
                verify(h.isOpen && h.panel.showNow)
                // Now Playing down, and at once to Home
                slow = true
                fakeScreens.actions = []
                verify(h.back())
                verify(!h.panel.showNow && h.isOpen)
                if (byLibrary) h.libraryTapped()
                else verify(h.back())
                verify(h.leaving && curtain.visible, "the fade, round " + round)
                verify(!h.standing, "no slide of the page's picture")
                compare(fakeScreens.actions, ["SwipeDown"])
                compare(h.soundStage, "unprep")
                tryVerify(function () { return h.panel.opacity === 0 }, 500)
                wait(400)                            // (past the fade: the black held for Sony)
                verify(h.panel.visible && curtain.visible && h.leaving)
                slow = false
                go("MusicPlayerTop")                 // Sony on Home under it
                verify(!h.panel.visible && !curtain.visible && !h.leaving)
                compare(h.soundStage, "")
                compare(h.panel.opacity, 1)
            }
            // If Sony's slide doesn't come, then don't stay black forever
            h.openPanel("music")
            h.goToNowPlaying()
            tryCompare(h, "soundStage", "ready", 2000)
            slow = true
            verify(h.back())
            verify(h.back())
            verify(h.leaving)
            tryVerify(function () { return !h.leaving && !curtain.visible }, 4000)
            slow = false
            go("MusicPlayerTop")
        }

        // ================================================================================================= //
        //   Polling and placement checks

        // state.json read once; tap state expires
        function test_40_state_read_once() {
            clearCmds()
            put("state.json", stateJson({ st: "paused" }))
            var n = stateComponent.createObject(root, { dir: dir })
            leftovers = [n]
            tryCompare(n, "installed", true, 3000)
            tryCompare(n, "st", "paused", 3000)
            var s0 = n.s, published = 0
            n.sChanged.connect(function () { published++ })
            wait(700)                                   // (four or five reads at 150 ms)
            verify(n.s === s0)
            compare(published, 0)
            // Not read while polling is off
            n.polling = false
            put("state.json", stateJson({ st: "stopped" }))
            wait(600)
            compare(n.st, "paused")
            n.interval = 5000                           // (only the read on resuming can be quick)
            n.polling = true
            tryCompare(n, "st", "stopped", 1000)
            n.interval = 150
            put("state.json", stateJson({ st: "paused" }))
            tryCompare(n, "st", "paused", 2000)
            // Local change replaced by netplayd's state at the next reading
            published = 0
            n.setAutoplay(false)
            verify(!n.autoplay)
            tryCompare(n, "autoplay", true, 2000)
            compare(published, 2)                       // (the change, then the reading)
            // Tap state kept over the unchanged file for 2 s, then the file's again
            wait(1000)                                  // (the command's quick reads over)
            n.toggle()
            compare(n.st, "playing")
            wait(1000)
            compare(n.st, "playing")
            tryCompare(n, "st", "paused", 3000)
            // Changed file is published
            put("state.json", stateJson({ st: "playing", t: "Song B" }))
            tryCompare(n, "title", "Song B", 2000)
        }

        // 1.5 s check walks Sony's item tree only on change
        function test_41_placement_check() {
            put("state.json", stateJson({ st: "playing", src: "yt" }))
            fakeScreens.screenID = "MusicPlayerTop"
            var barText = 'import QtQuick 2.3; Item { y: 728; width: 480; height: 72; property var properties: ({}); function library() {} function play() {}'
                + ' Item { objectName: "sonyPlayerImage"; x: 160; y: 16; width: 40; height: 40; property string source: "qrc:/btn_audio_navi_player_disable.png" }'
                + ' Item { objectName: "sonyLibraryImage"; x: 280; y: 16; width: 40; height: 40; property string source: "qrc:/btn_audio_navi_library_disable.png" } }'
            var bar = Qt.createQmlObject(barText, root)
            var h = homeComponent.createObject(root, { uiDir: Qt.resolvedUrl("net/"), diagUrl: dir + "net-diag.txt",
                                                        screenControllerOverride: fakeScreens, dialogManagerOverride: fakeDialogs })
            leftovers = [h, bar]
            h.netState.dir = dir
            tryCompare(h.netState, "playing", true, 3000)
            tryVerify(function () { return h.playerCatcher !== null && h.playerCatcher.visible }, 3000)
            var img = findChild(bar, "sonyPlayerImage")
            compare(h.playerImage, img)
            compare(img.opacity, 0)
            compare(h.playerCatcher.x, 120)             // (over Sony's image: 160 + 20 - 60)
            compare(h.playerCatcher.y, 728)
            compare(h.playerCatcher.imageX, 40)
            compare(h.playerCatcher.imageY, 16)
            // A pass: one walk, nothing changed, nothing set
            var c = h.playerCatcher, moves = 0
            var count = function () { moves++ }
            c.xChanged.connect(count); c.yChanged.connect(count); c.heightChanged.connect(count)
            c.imageXChanged.connect(count); c.imageYChanged.connect(count)
            var walks = h.navWalks
            h.placePlayerCatcher()
            compare(h.navWalks - walks, 1)
            compare(moves, 0)
            // Nothing kept between passes: a call outside one walks each time
            compare(h.navPassDepth, 0)
            verify(!h.navMemoSet)
            walks = h.navWalks
            verify(h.currentNavigationBar() === bar && h.currentNavigationBar() === bar)
            compare(h.navWalks, walks + 2)
            // Check: no walk while nothing changed
            walks = h.navWalks
            h.checkPlacement(false)
            h.checkPlacement(false)
            compare(h.navWalks, walks)
            verify(c.visible)
            // Sony's screen changed without a signal: still a full pass
            fakeScreens.screenID = "AlbumList"
            h.readHome()
            h.checkPlacement(false)
            compare(h.navWalks, walks + 1)
            compare(h.placedScreen, "AlbumList")
            fakeScreens.screenID = "MusicPlayerTop"
            h.readHome()
            h.checkPlacement(false)
            compare(h.navWalks, walks + 2)
            h.checkPlacement(false)
            compare(h.navWalks, walks + 2)
            walks = h.navWalks
            // Bar moves: full pass, catcher follows
            bar.y = 700
            h.checkPlacement(false)
            compare(h.navWalks, walks + 1)
            compare(c.y, 700)
            // Sony shows its image again: full pass hides it again
            walks = h.navWalks
            img.opacity = 1
            h.checkPlacement(false)
            compare(h.navWalks, walks + 1)
            compare(img.opacity, 0)
            // Every 4th tick: full pass anyway
            h.checkPlacement(true)
            compare(h.navWalks, walks + 2)
            // Lower bar: next pass walks again
            var bar2 = Qt.createQmlObject(barText.replace("y: 728", "y: 740"), root)
            leftovers = [h, bar, bar2]
            h.placePlayerCatcher()
            compare(c.y, 740)
            compare(h.playerImage, findChild(bar2, "sonyPlayerImage"))
            compare(img.opacity, 1)                     // (Sony's own again, on the bar left behind)
            bar2.visible = false
            h.checkPlacement(false)                     // (the bar used is gone: a full pass)
            compare(c.y, 700)
            compare(h.playerImage, img)
            // Page open, Now Playing in front: still one walk a pass, check none
            c.tappedButton()
            verify(h.isOpen && h.panel.showNow)
            compare(h.libraryCatcher.x, 240)
            compare(h.libraryImage, findChild(bar, "sonyLibraryImage"))
            walks = h.navWalks
            h.placePlayerCatcher()
            compare(h.navWalks - walks, 1)
            walks = h.navWalks
            h.checkPlacement(false)
            compare(h.navWalks, walks)
            var top = h
            while (top.parent) top = top.parent
            compare(h.panel.height, top.height - 54 - 72)
        }

        // Without net-debug only errors go to net-diag.txt
        function test_42_diag_flag() {
            put("diag-quiet.txt", "")
            put("net-debug", "1\n")
            put("net-debug-empty", "")
            put("state.json", stateJson({ st: "stopped" }))
            var h = homeComponent.createObject(root, { uiDir: Qt.resolvedUrl("net/"), diagUrl: dir + "diag-quiet.txt", diagFlagUrl: dir + "no-net-debug" })
            leftovers = [h]
            h.netState.dir = dir
            wait(100)
            verify(!h.diagOn)
            h.openPanel("dlna")
            verify(h.isOpen)
            wait(1200)                                  // (past "open+1s")
            delete files["diag-quiet.txt"]
            tryVerify(function () { fetch("diag-quiet.txt"); return files["diag-quiet.txt"] !== undefined }, 2000)
            compare(files["diag-quiet.txt"], "")
            // Page that can't be made is logged anyway
            h.uiDir = dir                               // (no pages there)
            h.openPanel("music")
            verify(!h.isOpen)
            tryVerify(function () { fetch("diag-quiet.txt"); return files["diag-quiet.txt"].indexOf("cannot open MusicPanel.qml") === 0 }, 3000)
            // Flag file (any, even empty) turns the state lines on
            var g = homeComponent.createObject(root, { uiDir: Qt.resolvedUrl("net/"), diagUrl: dir + "diag-quiet.txt", diagFlagUrl: dir + "net-debug" })
            var e = homeComponent.createObject(root, { uiDir: Qt.resolvedUrl("net/"), diagUrl: dir + "diag-quiet.txt", diagFlagUrl: dir + "net-debug-empty" })
            leftovers = [h, g, e]
            tryCompare(g, "diagOn", true, 2000)
            tryCompare(e, "diagOn", true, 2000)
        }

        // Walk enters only the visible screen of Sony's swipe grid
        function test_43_walk_current_screen_only() {
            put("state.json", stateJson({ st: "playing", src: "yt" }))
            fakeScreens.screenID = "MusicPlayerTop"
            var grid = makeGrid()
            var bar = Qt.createQmlObject('import QtQuick 2.3; Item { y: 728; width: 480; height: 72; property var properties: ({});'
                + ' function library() {} function play() {}'
                + ' Item { x: 160; y: 16; width: 40; height: 40; property string source: "qrc:/btn_audio_navi_player_disable.png" } }', root)
            var h = homeComponent.createObject(root, { uiDir: Qt.resolvedUrl("net/"), diagUrl: dir + "net-diag.txt",
                                                        screenControllerOverride: fakeScreens, dialogManagerOverride: fakeDialogs })
            leftovers = [h, bar, grid.parent]
            h.netState.dir = dir
            tryCompare(h.netState, "playing", true, 3000)
            tryVerify(function () { return h.playerCatcher !== null && h.playerCatcher.visible }, 3000)
            var home = grid.cache["MusicPlayerTop"], lower = grid.cache["MusicPlayer"]
            lower.y = 1412                              // (deployScreen(lower, width, height * 2))
            verify(h.currentNavigationBar() === bar)
            var items = h.navWalkItems
            for (var i = 0; i < 30; i++) Qt.createQmlObject('import QtQuick 2.3; Item { width: 10; height: 10 }', lower)
            var lowBar = Qt.createQmlObject('import QtQuick 2.3; Item { y: 690; width: 480; height: 16; property var properties: ({});'
                + ' function library() {} function play() {} }', lower)
            verify(lowBar.mapToItem(null, 0, 0).y > 728)    // (lower than the window's: the old walk took it)
            verify(h.currentNavigationBar() === bar)
            compare(h.navWalkItems, items)
            h.placePlayerCatcher()
            compare(h.playerCatcher.y, 728)
            // Sony's player screen visible: walked, its bar taken
            fakeScreens.screenID = "MusicPlayer"
            home.y = 0
            lower.y = 706
            verify(h.currentNavigationBar() === lowBar)
            verify(h.navWalkItems >= items + 31)
            fakeScreens.screenID = "MusicPlayerTop"
        }

        // ================================================================================================= //
        //   Go-to-player and owner

        // Go-to-player from Library, page closed: Now Playing alone
        function test_44_now_playing_slides_up_from_library() {
            put("state.json", stateJson({ st: "playing", src: "yt" }))
            fakeScreens.screenID = "MusicPlayerTop"
            fakeScreens.playerFrom = "MusicPlayerTop"
            fakeScreens.actions = []
            var grid = makeGrid()
            // Sony's navigation bar with its go-to-player image
            var bar = Qt.createQmlObject('import QtQuick 2.3; Item { y: 728; width: 480; height: 72; property var properties: ({});'
                + ' function library() {} function play() {}'
                + ' Item { x: 160; y: 16; width: 40; height: 40; property string source: "qrc:/btn_audio_navi_player_normal.png" } }', root)
            var h = homeComponent.createObject(root, { uiDir: Qt.resolvedUrl("net/"), diagUrl: dir + "net-diag.txt",
                                                        screenControllerOverride: fakeScreens, dialogManagerOverride: fakeDialogs })
            leftovers = [h, bar, grid.parent]
            h.screenActionOverride = function (a) { fakeScreens.doAction(a) }
            h.netState.dir = dir
            tryCompare(h.netState, "playing", true, 3000)
            function go(screen) { fakeScreens.screenID = screen; fakeScreens.updateScreen() }
            // Tapped with the page closed: Now Playing over Sony's screen
            function slideUp(from, title) {
                tryVerify(function () { return h.playerCatcher !== null && h.playerCatcher.visible && h.playerCatcher.active }, 3000, from + ": catcher")
                verify(!h.isOpen)
                var t0 = Date.now()
                mouseClick(h.playerCatcher)
                verify(h.isOpen, from + ": open")
                var p = h.panel, np = findChild(p, "patchmanNetNowPlaying")
                compare(h.openedOn, from)
                compare(p.x, 0, from + ": not from the right")
                compare(p.opacity, 1, from + ": not faded in")
                verify(p.showNow && p.nowAlone, from + ": Now Playing alone")
                compare(p.color.a, 0, from + ": Sony's screen seen under it")
                verify(!findChild(p, title).visible, from + ": the page's title hidden")
                verify(np.y > np.height * 0.85, from + ": from the bottom (" + np.y + " of " + np.height + ")")
                var mid = false
                tryVerify(function () { if (np.visible && np.y > 0 && np.y < np.height * 0.85) mid = true; return np.y === 0 }, 2000)
                var took = Date.now() - t0
                verify(mid, from + ": it slides")
                verify(took >= 150 && took < 900, from + ": up after " + took + " ms")
                verify(!p.nowAlone, from + ": the page under it again")
                compare(p.color.a, 1)
                verify(findChild(p, title).visible)
                return p
            }
            // Back: Now Playing down onto the page, Back again closes it
            function slideDown(from) {
                var np = findChild(h.panel, "patchmanNetNowPlaying")
                verify(h.back())
                verify(h.isOpen && !h.panel.showNow && !h.panel.nowAlone)
                verify(np.y < np.height, from + ": slides down")
                tryCompare(np, "y", np.height, 2000)
                tryCompare(fakeScreens, "screenID", from, 3000)    // (Sony back where it was, under the page)
                tryCompare(h, "soundStage", "", 2000)
                verify(h.isOpen)
                verify(h.back())
                tryVerify(function () { return !h.isOpen && !h.panel.visible }, 2000, from + ": the page closes")
                compare(fakeScreens.screenID, from)
            }
            // From Home (tiles on Sony's library grid)
            slideUp("MusicPlayerTop", "patchmanNetMusicTitle")
            tryCompare(h, "soundStage", "ready", 2000)      // Sony on its player screen under it
            slideDown("MusicPlayerTop")
            // Inside the page: Now Playing slides up over the page
            h.openPanel("music")
            var p = h.panel, np = findChild(p, "patchmanNetNowPlaying")
            verify(!p.showNow && np.y === np.height)
            tryVerify(function () { return h.playerCatcher.visible && h.playerCatcher.active }, 3000)
            mouseClick(h.playerCatcher)
            verify(p.showNow && !p.nowAlone)
            compare(p.color.a, 1)
            verify(findChild(p, "patchmanNetMusicTitle").visible)
            verify(np.y > 0)
            tryCompare(np, "y", 0, 2000)
            slideDown("MusicPlayerTop")
            // From one of Sony's lists
            go("AlbumList")
            fakeScreens.playerFrom = "AlbumList"
            slideUp("AlbumList", "patchmanNetMusicTitle")
            tryCompare(h, "soundStage", "ready", 2000)
            compare(fakeScreens.screenID, "MusicPlayer")
            slideDown("AlbumList")
            // Page closed with Now Playing in front: from the bottom again
            go("MusicPlayerTop")
            fakeScreens.playerFrom = "MusicPlayerTop"
            h.openPanel("music")
            h.panel.showNow = true
            tryCompare(findChild(h.panel, "patchmanNetNowPlaying"), "y", 0, 2000)
            h.closePanel()
            verify(!h.isOpen && h.panel.showNow)
            tryCompare(h, "soundStage", "", 3000)
            tryCompare(fakeScreens, "screenID", "MusicPlayerTop", 3000)
            slideUp("MusicPlayerTop", "patchmanNetMusicTitle")
            slideDown("MusicPlayerTop")
            // DLNA receiver played last: its page's Now Playing, same way
            put("state.json", stateJson({ st: "playing", src: "url" }))
            tryCompare(h.netState, "src", "url", 3000)
            p = slideUp("MusicPlayerTop", "patchmanNetReceiverTitle")
            compare(p.objectName, "patchmanNetReceiver")
            fakeScreens.screenID = "MusicPlayerTop"
        }

        // Player owner from netplayd's `owner` drives the UI
        function test_45_owner() {
            clearCmds()
            // state.json kept the same length
            function putState(o) { var text = stateJson(o); while (text.length < 700) text += " "; put("state.json", text) }
            // Command NetState sent as its `n`th (0 first), read from its slot
            function cmdNo(n) { return cmd(n % 8) }
            fakeScreens.screenID = "MusicPlayerTop"
            fakeScreens.playerFrom = "MusicPlayerTop"
            fakeScreens.actions = []
            var grid = makeGrid()
            var nav = Qt.createQmlObject('import QtQuick 2.3; Item { y: 728; width: 480; height: 72; property var properties: ({});'
                + ' function library() {} function play() {}'
                + ' Item { x: 160; y: 16; width: 40; height: 40; property string source: "qrc:/btn_audio_navi_player_normal.png" } }', root)
            var sonyImage = nav.children[0]
            var sonyBar = Qt.createQmlObject('import QtQuick 2.3; Item { y: 556; width: 480; height: 158; property var properties: ({ playTitle: "Sony Song" }); '
                                             + 'signal prevButtonClicked(); signal playButtonClicked(); signal nextButtonClicked(); '
                                             + 'signal shuffleButtonClicked(); signal repeatButtonClicked(); '
                                             + 'property int sonyTaps: 0; MouseArea { anchors.fill: parent; onClicked: parent.sonyTaps++ } }', root)
            // Sony's player window: its player playing or paused
            var win = Qt.createQmlObject('import QtQuick 2.3; Item { property var basicPlayerControls: ({ playState: false }) }', root)
            putState({ st: "paused", src: "yt", t: "Net Song", owner: "sony" })
            var h = homeComponent.createObject(root, { uiDir: Qt.resolvedUrl("net/"), diagUrl: dir + "net-diag.txt", windowOverride: win,
                                                        screenControllerOverride: fakeScreens, dialogManagerOverride: fakeDialogs })
            leftovers = [h, nav, sonyBar, win, grid.parent]
            h.screenActionOverride = function (a) { fakeScreens.doAction(a) }
            h.netState.dir = dir
            tryCompare(h.netState, "owner", "sony", 3000)
            verify(h.netState.active && !h.netState.playing)      // (a track paused here)
            function sonys(why) {
                tryVerify(function () { return !h.netOwns }, 3000, why)
                verify(!h.takesPlayerButton, why)
                compare(h.playedLast, "sony", why)
                h.placePlayerCatcher()
                // Go-to-player is Sony's own: no catcher, Sony's image drawn
                verify(!h.playerCatcher || !h.playerCatcher.visible, why + ": go-to-player")
                compare(sonyImage.opacity, 1, why + ": Sony's button")
                // Sony's mini player shows Sony's song and takes the touches
                compare(h.miniBars.length, 1, why)
                verify(!h.miniBars[0].visible, why + ": mini bar")
                var taps = sonyBar.sonyTaps
                mouseClick(sonyBar, 240, 20)
                compare(sonyBar.sonyTaps, taps + 1, why + ": Sony's bar")
                // Swipe up on Home: Sony's own (player screen), not Now Playing
                fakeScreens.startedSwipe(2, "swipe")
                compare(h.soundStage, "", why + ": swipe up")
                verify(!h.standing && !h.isOpen, why)
                fakeScreens.finishedSwipeAction(false)
            }
            function nets(why) {
                tryVerify(function () { return h.netOwns }, 3000, why)
                verify(h.takesPlayerButton, why)
                compare(h.playedLast, "net", why)
                h.placePlayerCatcher()
                verify(h.playerCatcher.visible && h.playerCatcher.active, why + ": go-to-player")
                compare(sonyImage.opacity, 0, why + ": the catcher's image instead")
                verify(h.miniBars[0].visible, why + ": mini bar")
                compare(findChild(h.miniBars[0], "patchmanNetMiniTitle").text, "Net Song")
                // Its bar takes the touches
                var taps = sonyBar.sonyTaps, acts = fakeScreens.actions.length
                mouseClick(sonyBar, 240, 20)
                compare(sonyBar.sonyTaps, taps, why + ": the network player's bar")
                compare(fakeScreens.actions[acts], "SwipeUp", why + ": its title")
                fakeScreens.screenID = "MusicPlayerTop"
                fakeScreens.updateScreen()
                fakeScreens.startedSwipe(2, "swipe")
                compare(h.soundStage, "up", why + ": swipe up")
                verify(h.standing, why)
                fakeScreens.finishedSwipeAction(false)
                compare(h.soundStage, "")
                verify(!h.standing)
            }
            sonys("owner sony, a track paused here, Sony's paused")
            // Sony's player plays, then pauses: still Sony's (not told again)
            var n = h.netState.sent
            win.basicPlayerControls = { playState: true }
            compare(h.netState.sent, n, "nothing sent")
            sonys("Sony's playing")
            win.basicPlayerControls = { playState: false }
            sonys("Sony's paused again")
            // Network player starts: netplayd says "net"
            putState({ st: "playing", src: "yt", t: "Net Song", owner: "net" })
            nets("owner net, playing")
            // Its go-to-player button opens its Now Playing
            mouseClick(h.playerCatcher)
            verify(h.isOpen && h.panel.showNow)
            h.closePanel()
            tryCompare(h, "soundStage", "", 3000)
            tryCompare(fakeScreens, "screenID", "MusicPlayerTop", 3000)
            // Paused: still the network player's
            putState({ st: "paused", src: "yt", t: "Net Song", owner: "net" })
            tryCompare(h.netState, "playing", false, 3000)
            nets("owner net, paused")
            // Sony's player starts while ours is paused: netplayd told
            n = h.netState.sent
            win.basicPlayerControls = { playState: true }
            compare(h.netState.owner, "sony")
            verify(!h.netOwns)
            compare(h.netState.sent, n + 1, "one command")
            tryVerify(function () { return cmdNo(n) === "sony\n" }, 3000, "sony sent")
            compare(h.netState.st, "paused")
            putState({ st: "paused", src: "yt", t: "Net Song", owner: "sony" })
            tryCompare(h.netState, "owner", "sony", 3000)
            win.basicPlayerControls = { playState: false }
            sonys("Sony's played and paused, a track still paused here")
            // Play pressed here: network player's turn at once, as netplayd will say
            h.netState.toggle()
            compare(h.netState.owner, "net")
            verify(h.netOwns)
            putState({ st: "playing", src: "yt", t: "Net Song", owner: "net" })
            nets("resumed here")
            // Sony's player starts while ours plays: output let go
            n = h.netState.sent
            win.basicPlayerControls = { playState: true }
            compare(h.netState.owner, "sony")
            compare(h.netState.sent, n + 1, "one command")
            tryVerify(function () { return cmdNo(n) === "yield\n" }, 3000, "yield sent")
            putState({ st: "paused", src: "yt", t: "Net Song", owner: "sony" })
            win.basicPlayerControls = { playState: false }
            sonys("Sony's after the yield")
            // Sony's USB DAC mode (owner "usbdac") counts as Sony's turn
            putState({ st: "paused", src: "yt", t: "Net Song", owner: "usbdac" })
            tryCompare(h.netState, "usbDac", true, 3000)
            compare(h.netState.owner, "sony")
            sonys("owner usbdac, a track paused here")
            n = h.netState.sent
            win.basicPlayerControls = { playState: true }
            sonys("owner usbdac, Sony's playing")
            compare(h.netState.sent, n, "nothing sent")
            win.basicPlayerControls = { playState: false }
            putState({ st: "paused", src: "yt", t: "Net Song", owner: "sony" })
            tryCompare(h.netState, "usbDac", false, 3000)
            sonys("USB DAC mode ended: owner sony")
            putState({ st: "paused", src: "yt", t: "Net Song", owner: "usbdac" })
            tryCompare(h.netState, "usbDac", true, 3000)
            n = h.netState.sent
            h.netState.toggle()
            compare(h.netState.owner, "net")
            verify(!h.netState.usbDac && h.netOwns)
            tryVerify(function () { return cmdNo(n) === "toggle\n" }, 3000, "toggle sent")
            putState({ st: "playing", src: "yt", t: "Net Song", owner: "net" })
            nets("played here during USB DAC mode")
            // Sony's Bluetooth receiver (owner "btrx"), same way
            putState({ st: "paused", src: "yt", t: "Net Song", owner: "btrx" })
            tryCompare(h.netState, "btReceiver", true, 3000)
            compare(h.netState.owner, "sony")
            verify(!h.netState.usbDac)
            sonys("owner btrx, a track paused here")
            n = h.netState.sent
            win.basicPlayerControls = { playState: true }
            sonys("owner btrx, Sony's playing")
            compare(h.netState.sent, n, "nothing sent (btrx)")
            win.basicPlayerControls = { playState: false }
            putState({ st: "paused", src: "yt", t: "Net Song", owner: "sony" })
            tryCompare(h.netState, "btReceiver", false, 3000)
            sonys("the Bluetooth receiver ended: owner sony")
            putState({ st: "paused", src: "yt", t: "Net Song", owner: "btrx" })
            tryCompare(h.netState, "btReceiver", true, 3000)
            n = h.netState.sent
            h.netState.toggle()
            compare(h.netState.owner, "net")
            verify(!h.netState.btReceiver && h.netOwns)
            tryVerify(function () { return cmdNo(n) === "toggle\n" }, 3000, "toggle sent (btrx)")
            putState({ st: "playing", src: "yt", t: "Net Song", owner: "net" })
            nets("played here during the Bluetooth receiver")
            // No owner field: a track paused here counts as the network player's
            h.lastSource = "sony"
            putState({ st: "paused", src: "yt", t: "Net Song" })
            tryCompare(h.netState, "owner", "", 3000)
            tryVerify(function () { return h.netOwns }, 3000)
            compare(h.playedLast, "sony")
            fakeScreens.screenID = "MusicPlayerTop"
        }

        // Go-to-player opens the owner's player
        function test_46_player_button_on_player_screens() {
            clearCmds()
            function putState(o) { var text = stateJson(o); while (text.length < 700) text += " "; put("state.json", text) }
            function go(screen) { fakeScreens.screenID = screen; fakeScreens.updateScreen() }
            fakeScreens.playerFrom = "MusicPlayerTop"
            fakeScreens.actions = []
            var grid = makeGrid(), cell = grid.cache["MusicPlayer"]
            // Sony's nav bar on its player screen: go-to-player greyed
            var nav = Qt.createQmlObject('import QtQuick 2.3; Item { y: 728; width: 480; height: 72; property var properties: ({});'
                + ' function library() {} function play() {}'
                + ' Item { x: 160; y: 16; width: 40; height: 40; property string source: "qrc:/btn_audio_navi_player_disable.png" } }', root)
            var sonyImage = nav.children[0]
            var win = Qt.createQmlObject('import QtQuick 2.3; Item { property var basicPlayerControls: ({ playState: false }) }', root)
            putState({ st: "paused", src: "yt", t: "Net Song", owner: "sony" })
            fakeScreens.screenID = "MusicPlayer"
            var h = homeComponent.createObject(root, { uiDir: Qt.resolvedUrl("net/"), diagUrl: dir + "net-diag.txt", windowOverride: win,
                                                        faderUrl: Qt.resolvedUrl("framework/TransitFaderAnimation.qml"),
                                                        screenControllerOverride: fakeScreens, dialogManagerOverride: fakeDialogs })
            leftovers = [h, nav, win, grid.parent]
            h.screenActionOverride = function (a) { fakeScreens.doAction(a) }
            h.netState.dir = dir
            tryCompare(h.netState, "owner", "sony", 3000)
            function drawn() { return String(h.playerCatcher.children[0].source) }
            // 1. Owner "sony": Sony's own greyed button, untouched
            h.placePlayerCatcher()
            verify(!h.takesPlayerButton)
            verify(!h.playerCatcher || !h.playerCatcher.visible)
            compare(sonyImage.opacity, 1)
            // 2. Owner turns "net": enabled at once
            putState({ st: "paused", src: "yt", t: "Net Song", owner: "net" })
            tryVerify(function () { return h.playerCatcher !== null && h.playerCatcher.visible && h.playerCatcher.active }, 3000, "enabled")
            compare(sonyImage.opacity, 0)
            compare(drawn(), "qrc:/btn_audio_navi_player_normal.png")
            // Tap: network Now Playing slides up over Sony's player screen
            mouseClick(h.playerCatcher)
            var p = h.panel, np = findChild(p, "patchmanNetNowPlaying")
            verify(h.isOpen && p.showNow && p.nowAlone)
            tryCompare(np, "y", 0, 2000)
            tryCompare(h, "soundStage", "ready", 2000)
            compare(fakeScreens.screenID, "MusicPlayer")
            compare(fakeScreens.actions.length, 0)
            // 3. Network Now Playing, owner "net": greyed, tap does nothing
            tryVerify(function () { return h.playerCatcher.visible && !h.playerCatcher.active }, 3000, "greyed")
            compare(drawn(), "qrc:/btn_audio_navi_player_disable.png")
            mouseClick(h.playerCatcher)
            verify(h.isOpen && p.showNow)
            compare(h.soundStage, "ready")
            // 4. Now Playing, owner turns "sony": enabled at once
            putState({ st: "paused", src: "yt", t: "Net Song", owner: "sony" })
            tryVerify(function () { return h.playerCatcher.visible && h.playerCatcher.active }, 3000, "enabled on Now Playing")
            compare(drawn(), "qrc:/btn_audio_navi_player_normal.png")
            verify(!cell.visible)                               // (Sony's waiting player screen, not drawn)
            // Tap: Sony's player screen by Sony's fade
            var t0 = Date.now(), slid = false, faded = false
            mouseClick(h.playerCatcher)
            compare(h.soundStage, "sony")
            verify(h.fader && h.fader.running)
            compare(h.fader.effect, "fade")
            verify(h.fader.isSameWindow)
            compare(h.fader.durationOfFade, 100)
            verify(h.fader.beforeScreen === p && h.fader.afterScreen === cell)
            verify(cell.visible)
            compare(cell.opacity, 0, "Sony's player screen held at 0")
            verify(!p.enabled)
            tryVerify(function () {
                if (np.y !== 0) slid = true
                if (p.visible && p.opacity > 0 && p.opacity < 1) faded = true
                return !p.visible }, 1000)
            var took = Date.now() - t0
            verify(faded, "the page fades out")
            verify(!slid, "Now Playing does not slide down (the page under it never shows)")
            verify(took >= 60 && took < 600, "Sony's player after " + took + " ms")
            verify(!h.isOpen)
            compare(h.soundStage, "")
            compare(p.opacity, 1)
            verify(cell.visible)
            compare(cell.opacity, 1)
            // Sony stays on its player screen with its greyed button
            wait(700)
            compare(fakeScreens.screenID, "MusicPlayer")
            compare(fakeScreens.actions.length, 0)
            compare(h.soundStage, "")
            tryVerify(function () { return !h.playerCatcher.visible }, 2000)
            compare(sonyImage.opacity, 1)
            // 5. Now Playing opened from Home on Sony's turn
            go("MusicPlayerTop")
            h.openPanel("music")
            h.panel.showNow = true
            tryVerify(function () { return h.playerCatcher.visible && h.playerCatcher.active }, 3000)
            compare(h.soundStage, "")
            mouseClick(h.playerCatcher)
            tryVerify(function () { return !h.isOpen && h.soundStage === "" }, 3000, "Sony's player")
            compare(fakeScreens.screenID, "MusicPlayer")
            compare(fakeScreens.actions[fakeScreens.actions.length - 1], "SwipeUp")
            verify(cell.visible)
            compare(cell.opacity, 1)
            compare(h.panel.opacity, 1)
            // 6. Same with owner "usbdac"
            go("MusicPlayerTop")
            putState({ st: "paused", src: "yt", t: "Net Song", owner: "usbdac" })
            tryCompare(h.netState, "usbDac", true, 3000)
            h.openPanel("music")
            h.panel.showNow = true
            tryVerify(function () { return h.playerCatcher.visible && h.playerCatcher.active }, 3000, "enabled with owner usbdac")
            compare(drawn(), "qrc:/btn_audio_navi_player_normal.png")
            var acts = fakeScreens.actions.length
            mouseClick(h.playerCatcher)
            tryVerify(function () { return !h.isOpen && h.soundStage === "" }, 3000, "Sony's player (usbdac)")
            compare(fakeScreens.screenID, "MusicPlayer")
            verify(fakeScreens.actions.length > acts)
            compare(fakeScreens.actions[fakeScreens.actions.length - 1], "SwipeUp")
            // 7. Same with owner "btrx"
            go("MusicPlayerTop")
            putState({ st: "paused", src: "yt", t: "Net Song", owner: "btrx" })
            tryCompare(h.netState, "btReceiver", true, 3000)
            h.openPanel("music")
            h.panel.showNow = true
            tryVerify(function () { return h.playerCatcher.visible && h.playerCatcher.active }, 3000, "enabled with owner btrx")
            compare(drawn(), "qrc:/btn_audio_navi_player_normal.png")
            acts = fakeScreens.actions.length
            mouseClick(h.playerCatcher)
            tryVerify(function () { return !h.isOpen && h.soundStage === "" }, 3000, "Sony's player (btrx)")
            compare(fakeScreens.screenID, "MusicPlayer")
            verify(fakeScreens.actions.length > acts)
            compare(fakeScreens.actions[fakeScreens.actions.length - 1], "SwipeUp")
            fakeScreens.screenID = "MusicPlayerTop"
        }

        // ================================================================================================= //
        //   Search, volume popup and Show all

        // Search field on results
        function test_60_search_edit() {
            clearCmds()
            put("state.json", stateJson({ st: "stopped" }))
            var net = stateComponent.createObject(root, { dir: dir })
            var p = musicComponent.createObject(root, { net: net })
            leftovers = [p, net]
            tryCompare(net, "installed", true, 3000)
            net.sent = 0
            p.shown()
            tryVerify(function () { var c = cmd(0); return c !== undefined && c.indexOf("page\n") === 0 }, 3000)
            var id = files["cmd.0"].split("\n")[1]
            put("page-" + id + ".json", homePage(id))
            tryVerify(function () { return p.page && !p.page.loading }, 4000)
            var answer = function (slot, kind, arg, sections) {
                var c = cmd(slot), pid = c.split("\n")[1]
                put("page-" + pid + ".json", JSON.stringify({ id: pid, kind: kind, arg: arg, title: arg, sections: sections }))
                tryVerify(function () { return p.page && !p.page.loading && p.page.kind === kind && p.page.arg === arg }, 4000)
            }
            var results = [{ title: "Songs", items: [{ k: "song", t: "Blinding Lights", s: "The Weeknd", v: "J7p4bzqLvCw" }] }]
            // Search: history first, no keyboard
            p.openSearch()
            tryVerify(function () { var c = cmd(1); return c !== undefined && c.indexOf("\nlibrary\nsearches\n") > 0 }, 3000)
            answer(1, "library", "searches", [{ title: "", items: [{ k: "search", t: "blinding lights" }] }])
            verify(p.ime === null)
            compare(p.rows[0].type, "newsearch")
            // Search from the history: results, the search itself on top
            p.openItem(0, 0)
            tryVerify(function () { var c = cmd(2); return c !== undefined && c.indexOf("\nsearch\nblinding lights\n") > 0 }, 3000)
            answer(2, "search", "blinding lights", results)
            compare(p.pages.length, 3)
            // search pinned over the results (see test_68)
            compare(p.rows[0].type, "h")
            var field = findAll(p, "patchmanNetEditSearch")[0]
            verify(field !== undefined)
            field.clicked(null)
            verify(p.ime !== null)
            verify(p.editing)
            compare(p.ime.initInputContent, "blinding lights")
            var input = findChild(p.ime, "stubImeInput")
            compare(input.text, "blinding lights")
            compare(input.cursorPosition, "blinding lights".length)
            // Cancel: nothing changes
            p.ime.cancelButtonClicked()
            verify(p.ime === null)
            verify(!p.editing)
            compare(p.page.arg, "blinding lights")
            // Changed and searched again: new results in the old ones' place
            p.editSearch()
            p.ime.okButtonClicked("blinding lights live")
            verify(p.ime === null)
            tryVerify(function () { var c = cmd(3); return c !== undefined && c.indexOf("\nsearch\nblinding lights live\n") > 0 }, 3000)
            compare(p.pages.length, 3)
            answer(3, "search", "blinding lights live", results)
            // Again (whichever keyboard Sony's popup shows)
            p.editSearch()
            verify(p.ime !== null)
            compare(p.ime.initInputContent, "blinding lights live")
            p.ime.okButtonClicked("blinding lights")
            verify(p.ime === null)
            tryVerify(function () { var c = cmd(4); return c !== undefined && c.indexOf("\nsearch\nblinding lights\n") > 0 }, 3000)
            compare(p.pages.length, 3)
            answer(4, "search", "blinding lights", results)
            // Back: history, not the earlier results
            verify(!p.back())
            compare(p.page.arg, "searches")
            // New search there: empty keyboard, results after the history
            findAll(p, "patchmanNetNewSearch")[0].clicked(null)
            verify(p.ime !== null)
            compare(p.ime.initInputContent, "")
            verify(!p.editing)
            p.ime.okButtonClicked("x")
            tryVerify(function () { var c = cmd(5); return c !== undefined && c.indexOf("\nsearch\nx\n") > 0 }, 3000)
            compare(p.pages.length, 3)
            compare(p.pages[1].arg, "searches")
        }

        // Sony's volume popup layer over pages and keyboard
        function test_61_volume_popup_over_pages() {
            put("state.json", stateJson({ st: "playing", src: "yt" }))
            fakeScreens.screenID = "MusicPlayerTop"
            var bar = 'y: 728; width: 480; height: 72; property var properties: ({}); function library() {} function play() {}'
            var main = Qt.createQmlObject('import QtQuick 2.3\nItem {\nwidth: 480; height: 800\n'
                + 'Item { objectName: "fakeDummy" }\n'
                + 'Item { objectName: "fakeSwipe"; anchors.fill: parent\n'
                + '  Item { objectName: "fakeWindowBar"; ' + bar + '\n'
                + '    Item { x: 160; y: 16; width: 40; height: 40; property string source: "qrc:/btn_audio_navi_player_disable.png" } } }\n'
                + 'Item { objectName: "ScreenFader"; anchors.fill: parent; visible: false }\n'
                + 'Item { objectName: "fakePopupParent"; anchors.fill: parent\n'
                + '  Repeater { objectName: "fakePopups"; signal doAction(string action); signal close(string name); model: 0\n'
                + '    delegate: Rectangle { objectName: "fakeVolumePopup"; width: 480; height: 800; color: "#ff0000"\n'
                + '      MouseArea { anchors.fill: parent }\n'
                + '      Item { objectName: "fakePopupBar"; ' + bar + ' } } } }\n'
                + 'Item { objectName: "fakeFader"; anchors.fill: parent; visible: false }\n'
                + 'Item { objectName: "fakeDialogLayer"; property string source: "qrc:/framework/Dialog.qml"; anchors.fill: parent }\n'
                + 'Item { objectName: "fakeOverlay"; anchors.fill: parent }\n'
                + 'Item { objectName: "fakeTouchMask"; anchors.fill: parent }\n}\n', root)
            main.z = 1000                               // over earlier tests
            var swipe = findChild(main, "fakeSwipe"), popups = findChild(main, "fakePopupParent")
            var repeater = findChild(main, "fakePopups"), windowBar = findChild(main, "fakeWindowBar")
            var h = homeComponent.createObject(swipe, { uiDir: Qt.resolvedUrl("net/"), diagUrl: dir + "net-diag.txt",
                                                         screenControllerOverride: fakeScreens, dialogManagerOverride: fakeDialogs })
            leftovers = [h, main]
            h.netState.dir = dir
            tryCompare(h.netState, "playing", true, 3000)
            verify(h.sonyMain() === main)
            verify(h.popupLayer(main) === popups)
            h.openPanel("music")
            verify(h.isOpen)
            verify(h.panel.parent === main)
            compare(h.panel.z, 1)
            // Sony's layers over page and catchers in Sony's order
            var names = ["fakeDummy", "fakeSwipe", "ScreenFader", "fakePopupParent", "fakeFader", "fakeDialogLayer", "fakeOverlay", "fakeTouchMask"]
            var zs = names.map(function (n) { return findChild(main, n).z })
            compare(zs, [0, 0, 0, 2, 2, 2, 2, 2])
            // drawn over: children paint by z, then order
            var over = function (a, b) {
                var chain = function (x) { var c = []; while (x) { c.unshift(x); x = x.parent } return c }
                var ca = chain(a), cb = chain(b), i = 0
                while (i < ca.length && i < cb.length && ca[i] === cb[i]) i++
                if (i >= ca.length) return false
                if (i >= cb.length) return true
                if (ca[i].z !== cb[i].z) return ca[i].z > cb[i].z
                var k = ca[i - 1].children
                for (var j = 0; j < k.length; j++) { if (k[j] === ca[i]) return false; if (k[j] === cb[i]) return true }
                return false
            }
            var popup = function () { return findChild(main, "fakeVolumePopup") }
            var shown = function (yes) { repeater.model = yes ? 1 : 0; compare(popup() !== null, yes) }
            // Sony's volume popup over page and catchers
            shown(true)
            verify(popup().visible && popup().width === main.width && popup().height === main.height)
            verify(over(popup(), h.panel))
            verify(over(popup(), findChild(h.panel, "patchmanNetMusicList")))
            verify(over(popup(), h.backCatcher) && over(popup(), h.playerCatcher) && over(popup(), h.libraryCatcher))
            verify(over(findChild(main, "fakePopupBar"), h.backCatcher))
            verify(!over(h.panel, popup()))
            verify(h.currentNavigationBar() === windowBar)
            windowBar.visible = false
            verify(h.currentNavigationBar() !== findChild(main, "fakePopupBar"))
            windowBar.visible = true
            shown(false)
            // Over Now Playing
            h.panel.showNow = true
            var np = findChild(h.panel, "patchmanNetNowPlaying")
            tryCompare(np, "y", 0, 2000)
            shown(true)
            verify(over(popup(), np) && over(popup(), findChild(np, "patchmanNetPlay")))
            shown(false)
            h.panel.showNow = false
            // Over the search keyboard: under Sony's popup layer
            h.panel.openKeyboard()
            var ime = h.panel.ime
            verify(ime !== null)
            verify(ime.parent === main)
            verify(over(ime, h.panel) && over(ime, h.backCatcher))
            shown(true)
            verify(over(popup(), ime) && over(popup(), findChild(ime, "stubImeInput")))
            shown(false)
            h.panel.closeKeyboard()
            // Over the DLNA page
            h.openPanel("dlna")
            compare(h.panel.objectName, "patchmanNetReceiver")
            shown(true)
            verify(over(popup(), h.panel))
            shown(false)
            // Page closed (Sony's screens): layers stay in Sony's order
            h.closePanel()
            compare(names.map(function (n) { return findChild(main, n).z }), [0, 0, 0, 2, 2, 2, 2, 2])
        }

        // Artist shelves end with Show all
        function test_62_show_all() {
            clearCmds()
            put("state.json", stateJson({ st: "stopped" }))
            var net = stateComponent.createObject(root, { dir: dir })
            var p = musicComponent.createObject(root, { net: net })
            leftovers = [p, net]
            tryCompare(net, "installed", true, 3000)
            net.sent = 0
            var album = function (n) { return { k: "album", t: "Album " + n, s: "Album • " + (2000 + n), b: "MPREb_" + n, th: "", art: "" } }
            var albums = [], all = []
            for (var i = 0; i < 10; i++) albums.push(album(i))
            for (i = 0; i < 32; i++) all.push(album(i))
            p.load("browse", "UCartist", "Artist")
            tryVerify(function () { var c = cmd(0); return c !== undefined && c.indexOf("\nbrowse\nUCartist\n") > 0 }, 3000)
            var aid = files["cmd.0"].split("\n")[1]
            put("page-" + aid + ".json", JSON.stringify({ id: aid, kind: "browse", arg: "UCartist", title: "Artist", subtitle: "", art: "",
                sections: [{ title: "Albums", items: albums, more: "MPADUCartist ggMIegYIARoCAQI%3D" },
                           { title: "Videos", items: [{ k: "video", t: "Video", s: "Artist", v: "vid1" }] }] }))
            tryVerify(function () { return p.page && !p.page.loading && p.page.kind === "browse" }, 4000)
            var types = p.rows.map(function (r) { return r.type })
            compare(types.join(","), "h," + new Array(11).join("i,") + "more,h,i")
            compare(p.rows[11].si, 0)
            var list = findChild(p, "patchmanNetMusicList")
            list.positionViewAtIndex(11, ListView.End)
            var showAll = findAll(p, "patchmanNetShowAll_0")[0]
            verify(showAll !== undefined)
            showAll.clicked(null)
            tryVerify(function () { var c = cmd(1); return c !== undefined && c === "page\n" + c.split("\n")[1] + "\nmore\nMPADUCartist ggMIegYIARoCAQI%3D\n" }, 3000)
            compare(p.page.title, "Albums")
            var mid = files["cmd.1"].split("\n")[1]
            put("page-" + mid + ".json", JSON.stringify({ id: mid, kind: "more", arg: "MPADUCartist ggMIegYIARoCAQI%3D", title: "", subtitle: "",
                sections: [{ title: "", items: all }] }))
            tryVerify(function () { return p.page && !p.page.loading && p.page.kind === "more" }, 4000)
            compare(p.page.title, "Albums")
            compare(findChild(p, "patchmanNetMusicTitle").titleText, "Albums")
            compare(p.rows.length, 32)
            verify(p.rows.every(function (r) { return r.type === "i" }))
            // Same rows (NetRow: title, line under it, row options)
            tryVerify(function () { return list.count === 32 }, 2000)
            compare(p.optionsOf(p.rows[0].item).length, 4)   // (and Download)
            // Row opens its album, Back returns to the whole list, then the artist
            p.openItem(0, 31)
            tryVerify(function () { var c = cmd(2); return c !== undefined && c.indexOf("\nbrowse\nMPREb_31\n") > 0 }, 3000)
            verify(!p.back())
            compare(p.page.kind, "more")
            verify(!p.back())
            compare(p.page.kind, "browse")
            compare(p.rows[11].type, "more")
            // Show all in Sony's language
            Tr.force("ja")
            compare(NetText.t("Show all"), "すべて表示")
            Tr.force("zh_TW")
            compare(NetText.t("Show all"), "顯示全部")
        }

        // ================================================================================================= //
        //   Now Playing layout and spectrum

        // Now Playing fits between status bar and nav bar
        function test_63_now_playing_lines_fit() {
            put("state.json", stateJson({ st: "playing", src: "yt", t: "Love me forever!", a: "", al: "" }))
            var net = stateComponent.createObject(root, { dir: dir })
            var p = musicComponent.createObject(root, { net: net, y: 54 })   // (under the status bar, as NetHome places it)
            leftovers = [p, net]
            compare(p.height, 800 - 54 - 72)
            tryCompare(net, "installed", true, 3000)
            p.showNow = true
            var np = findChild(p, "patchmanNetNowPlaying")
            tryCompare(np, "y", 0, 2000)
            var names = ["patchmanNetMeter", "patchmanNetSpectrum", "patchmanNetNowJacket", "patchmanNetNowTitle", "patchmanNetNowArtist", "patchmanNetNowAlbum",
                         "patchmanNetNowSeekBar", "patchmanNetPrev", "patchmanNetPlay", "patchmanNetNext", "patchmanNetShuffle",
                         "patchmanNetRepeat", "patchmanNetNowMessage", "patchmanNetFavoriteNow", "patchmanNetLyricsButton", "patchmanNetUpNext"]
            var shown = function (item) { for (var x = item; x && x !== np; x = x.parent) if (!x.visible) return false; return true }
            var rects = function () {
                var out = []
                for (var i = 0; i < names.length; i++) {
                    var it = findChild(np, names[i])
                    verify(it !== null, names[i])
                    if (!shown(it)) continue
                    var g = it.mapToItem(root, 0, 0)
                    out.push({ name: names[i], x: g.x, y: g.y, w: it.width, h: it.height })
                }
                return out
            }
            var sizes = {}
            var check = function (what, state) {
                put("state.json", stateJson(state))
                tryVerify(function () {
                    return net.title === state.t && net.artist === (state.a || "") && net.album === (state.al || "") && net.meter === !!state.meter
                        && net.display === (state.display || (state.meter ? "meter" : "cover"))
                        && net.st === state.st && (net.st !== "error" || net.message === state.msg)
                }, 3000, what)
                wait(50)                                // layout before the next frame
                var r = rects()
                var count = 0
                for (var i = 0; i < r.length; i++) {
                    var a = r[i]
                    if (a.name === "patchmanNetNowTitle" || a.name === "patchmanNetNowArtist" || a.name === "patchmanNetNowAlbum") count++
                    verify(a.y >= 54 && a.y + a.h <= 800 - 72, what + ": " + a.name + " at " + a.y + "+" + a.h + " outside 54..728")
                    verify(a.x >= 0 && a.x + a.w <= 480, what + ": " + a.name + " beside the screen")
                    for (var j = i + 1; j < r.length; j++) {
                        var b = r[j]
                        var overlap = Math.min(a.x + a.w, b.x + b.w) > Math.max(a.x, b.x) && Math.min(a.y + a.h, b.y + b.h) > Math.max(a.y, b.y)
                        verify(!overlap, what + ": " + a.name + " (" + a.y + "+" + a.h + ") overlaps " + b.name + " (" + b.y + "+" + b.h + ")")
                    }
                    // Controls keep their size in every case
                    if (/Prev|Play$|Next$|Shuffle|Repeat|FavoriteNow|LyricsButton|UpNext/.test(a.name)) {
                        if (sizes[a.name] === undefined) sizes[a.name] = a.w + "x" + a.h
                        compare(a.w + "x" + a.h, sizes[a.name], what + ": " + a.name)
                    }
                }
                compare(count, state.al ? 3 : 2, what + ": the text lines")   // title and artist take their line
                return r
            }
            var at = function (r, name) { for (var i = 0; i < r.length; i++) if (r[i].name === name) return r[i]; return null }
            var one = check("title only", { st: "playing", src: "yt", t: "Love me forever!", a: "", al: "" })
            var two = check("title and artist", { st: "playing", src: "yt", t: "Love me forever!", a: "Ado", al: "" })
            var three = check("title, artist and album", { st: "playing", src: "yt", t: "Love me forever!", a: "Ado", al: "Love me forever!" })
            verify(at(three, "patchmanNetNowAlbum") !== null)
            verify(at(two, "patchmanNetNowAlbum") === null)
            // One to three lines: artwork gives way (330, then 300)
            compare(at(one, "patchmanNetPlay").y, at(three, "patchmanNetPlay").y)
            compare(at(two, "patchmanNetNowSeekBar").y, at(three, "patchmanNetNowSeekBar").y)
            compare(at(two, "patchmanNetNowJacket").w, 330)
            compare(at(three, "patchmanNetNowJacket").w, 300)
            // Long title: one line, elided
            var longTitle = "Love me forever! Love me forever! Love me forever! Love me forever! (Extended Version)"
            check("a long title", { st: "playing", src: "yt", t: longTitle, a: "Ado", al: "Love me forever! (Deluxe Edition)" })
            var title = findChild(np, "patchmanNetNowTitle")
            verify(title.truncated)
            compare(title.lineCount, 1)
            // Level meter over the artwork, three lines
            var meter = check("the level meter", { st: "playing", src: "yt", t: "Love me forever!", a: "Ado", al: "Love me forever!", meter: true })
            compare(at(meter, "patchmanNetNowJacket").w, 222)
            compare(at(meter, "patchmanNetPlay").y, at(three, "patchmanNetPlay").y)
            // Spectrum analyzer in the artwork's place
            var spec2 = check("the spectrum, two lines", { st: "playing", src: "yt", t: "Love me forever!", a: "Ado", al: "", display: "spectrum" })
            verify(at(spec2, "patchmanNetNowJacket") === null)
            compare(at(spec2, "patchmanNetSpectrum").y, 54)
            compare(at(spec2, "patchmanNetSpectrum").h, 338)
            compare(findChild(np, "patchmanNetSpectrum").fit, 1)
            compare(at(spec2, "patchmanNetNowTitle").y, at(two, "patchmanNetNowTitle").y)
            compare(at(spec2, "patchmanNetPlay").y, at(two, "patchmanNetPlay").y)
            var spec3 = check("the spectrum, three lines", { st: "playing", src: "yt", t: "Love me forever!", a: "Ado", al: "Love me forever!", display: "spectrum" })
            compare(at(spec3, "patchmanNetSpectrum").h, 308)
            verify(Math.abs(findChild(np, "patchmanNetSpectrum").fit - 308 / 334) < 0.001)
            compare(at(spec3, "patchmanNetNowAlbum").y, at(three, "patchmanNetNowAlbum").y)
            compare(at(spec3, "patchmanNetPlay").y, at(three, "patchmanNetPlay").y)
            check("the spectrum, DLNA", { st: "playing", src: "url", t: "Love me forever!", a: "Ado", al: "Love me forever!", display: "spectrum" })
            // Playback error under the buttons: artwork makes room for it too
            check("a playback error", { st: "error", src: "yt", t: "Love me forever!", a: "Ado", al: "Love me forever!",
                                        msg: "YouTube is asking this Walkman to sign in to prove it is not a bot. Playback stopped; sign in from YouTube Music \u25b8 Sign in, or try again later." })
            // DLNA receiver Now Playing: no bottom buttons, artwork at its size
            var dlna = check("DLNA", { st: "playing", src: "url", t: "Love me forever!", a: "Ado", al: "Love me forever!" })
            compare(at(dlna, "patchmanNetNowJacket").w, 330)
            verify(at(dlna, "patchmanNetFavoriteNow") === null)
            verify(at(dlna, "patchmanNetLyricsButton") === null)
        }

        // Spectrum Analyzer screen fed every 21 ms
        function test_64_spectrum_analyzer() {
            clearCmds()
            put("spectrum", "")
            put("spectrum-dsp", "")
            put("state.json", stateJson({ st: "playing", src: "yt" }))
            var net = stateComponent.createObject(root, { dir: dir })
            var p = musicComponent.createObject(root, { net: net })
            leftovers = [p, net]
            tryCompare(net, "installed", true, 3000)
            compare(net.display, "cover")
            p.showNow = true
            var np = findChild(p, "patchmanNetNowPlaying")
            var view = findChild(p, "patchmanNetSpectrum")
            var jacket = findChild(p, "patchmanNetNowJacket")
            tryVerify(function () { return np.visible }, 2000)
            verify(!view.visible)
            verify(jacket.visible)
            wait(200)
            verify(!sent("spectrum\non\n"))
            // The choice
            p.showPlayerOptions()
            var menu = findChild(p, "patchmanNetPlayerOptions")
            menu.chosen("display")
            compare(menu.options[1].label, "Spectrum Analyzer")
            menu.chosen("display-spectrum")
            compare(net.display, "spectrum")                // at once
            verify(view.visible)
            verify(!jacket.visible)
            tryVerify(function () { return sent("display\nspectrum\n") }, 3000)
            tryVerify(function () { return sent("spectrum\non\n") }, 3000)
            // Sony's component, made in its place and fed
            verify(view.analyzer !== null && view.analyzer !== false)
            compare(view.analyzer.width, 480)
            var a = view.analyzer
            // netplayd levels (no pmlevel): 0 dB ... -81 dB
            put("spectrum", "5 -3 -10 -20 -30 -40 -50 -60 -70 -80 -81 -81 -81\n")
            tryVerify(function () { return a.peakholdIndexList[0] === 0 }, 3000)
            compare(view.source, "spectrum")
            var first = null
            for (var i = 0; i < a.history.length && !first; i++) if (a.history[i].peaks[0] === 0) first = a.history[i]
            compare(first.peaks, [0, 2, 7, 12, 17, 22, 26, 29, 31, 31, 31, 31])
            // Each bar one segment below its peak (Sony draws that segment once)
            compare(first.bars, [1, 3, 8, 13, 18, 23, 27, 30, 32, 32, 32, 32])
            // No new frame: bars fall 2 dB a frame, peaks stay
            tryVerify(function () { return a.spectrumIndexList[2] > 9 }, 1000)
            compare(a.peakholdIndexList[2], 7)
            // Sony's own levels while pmlevel gives them
            put("spectrum-dsp", "77 -81 -81 -81 -81 -81 -81 -81 -81 -81 -81 -81 -1\n")
            tryCompare(view, "source", "spectrum-dsp", 3000)
            tryVerify(function () { return a.peakholdIndexList[11] === 0 }, 3000)
            put("spectrum-dsp", "")
            tryCompare(view, "source", "spectrum", 3000)
            // Paused: netplayd stops measuring, bars fall away, frames stop
            clearCmds()
            put("state.json", stateJson({ st: "paused", src: "yt", display: "spectrum" }))
            tryVerify(function () { return sent("spectrum\noff\n") }, 3000)
            tryVerify(function () { return a.peakholdIndexList[0] === 31 && a.spectrumIndexList[0] === 32 }, 3000)
            tryCompare(view, "resting", true, 3000)
            var frames = a.frames
            wait(300)
            compare(a.frames, frames)
            // Playing again, then Standard: artwork back, netplayd told
            clearCmds()
            put("state.json", stateJson({ st: "playing", src: "yt", display: "spectrum" }))
            tryVerify(function () { return sent("spectrum\non\n") }, 3000)
            clearCmds()
            p.showPlayerOptions()
            menu.chosen("display")
            compare(menu.options[1].icon, np.radioOn)
            menu.chosen("display-cover")
            verify(!view.visible)
            verify(jacket.visible)
            tryVerify(function () { return sent("spectrum\noff\n") }, 3000)
            tryVerify(function () { return sent("display\ncover\n") }, 3000)
            // Shown, then Now Playing goes (page closed): netplayd told too
            put("state.json", stateJson({ st: "playing", src: "yt", display: "spectrum" }))
            tryCompare(net, "display", "spectrum", 5000)
            tryVerify(function () { return view.visible && view.told }, 3000)
            clearCmds()
            p.destroy()
            leftovers = [net]
            tryVerify(function () { return sent("spectrum\noff\n") }, 3000)
        }

        // Spectrum frames (Spectrum.js) and the choice's text
        function test_65_spectrum_frames() {
            // segment scale: 0 = all 31 lit ... 31 = none
            var expect = { 0: 0, 3: 0, 4: 1, 7: 1, 8: 2, 13: 3, 14: 4, 16: 5, 57: 25, 58: 26, 63: 27, 64: 28, 71: 29, 72: 30, 76: 30, 77: 31, 81: 31 }
            for (var x in expect) compare(Sp.segment(parseInt(x)), expect[x], x + " dB down")
            compare(Sp.segment(-3), 0)
            compare(Sp.TICK_MS, 21)
            var st = Sp.create()
            verify(Sp.atRest(st))
            var loud = [0, -20, -81, -81, -81, -81, -81, -81, -81, -81, -81, -81]
            var f = Sp.step(st, [loud])
            compare(f.peaks[0], 0)
            compare(f.bars[0], 1)                       // (on its peak: one lower)
            compare(f.peaks[1], Sp.segment(20))
            compare(f.bars[2], 32)                      // nothing
            compare(f.peaks[2], 31)
            verify(!Sp.atRest(st))
            // Falls 2 dB a frame: 20 dB down after 10 frames
            for (var i = 0; i < 10; i++) f = Sp.step(st, [])
            compare(st.level[0], 20)
            compare(f.bars[0], Sp.segment(20))
            compare(f.peaks[0], 0)                      // the peak held
            // Held 57 frames from when set, then gone
            for (i = 11; i < 57; i++) f = Sp.step(st, [])
            compare(f.peaks[0], 0)
            f = Sp.step(st, [])
            compare(f.peaks[0], 31)
            // Fall towards a lower level is 2 dB a frame too, a rise is instant
            st = Sp.create()
            Sp.step(st, [loud])
            f = Sp.step(st, [[-30, -20, -81, -81, -81, -81, -81, -81, -81, -81, -81, -81]])
            compare(st.level[0], 2)
            f = Sp.step(st, [[-1, -20, -81, -81, -81, -81, -81, -81, -81, -81, -81, -81]])
            compare(st.level[0], 1)
            // Two frames since the last: each band's lowest
            f = Sp.step(st, [[-1, -10, -81, -81, -81, -81, -81, -81, -81, -81, -81, -81],
                             [-1, -40, -81, -81, -81, -81, -81, -81, -81, -81, -81, -81]])
            compare(st.level[1], 22)
            // Back to rest: all fallen, peaks gone
            for (i = 0; i < 60; i++) Sp.step(st, [])
            verify(Sp.atRest(st))
            // At ~30 fps fall and hold go by time
            st = Sp.create()
            Sp.step(st, [loud], 33)
            for (i = 0; i < 10; i++) f = Sp.step(st, [], 33)
            verify(Math.abs(st.level[0] - 20 * 33 / 21) < 0.001, st.level[0])
            for (i = 10; i < 36; i++) f = Sp.step(st, [], 33)
            compare(f.peaks[0], 0)                      // 1.19 s
            f = Sp.step(st, [], 33)
            compare(f.peaks[0], 31)                     // 1.22 s
            // Menu text: Sony's own where its translation has it, else these
            compare(NetText.sony("dmpapp::MusicPlayerViewModelBase", "020028", "Spectrum Analyzer"), "Spectrum Analyzer")
            Tr.force("ja")
            compare(NetText.sony("dmpapp::MusicPlayerViewModelBase", "020028", "Spectrum Analyzer"), "スペクトラムアナライザー")
            compare(NetText.sony("dmpapp::MusicPlayerViewModelBase", "020255", "Change Playback Screen"), "再生画面表示切り替え")
            Tr.force("zh_TW")
            compare(NetText.sony("dmpapp::MusicPlayerViewModelBase", "020333", "Digital Peak Meter"), "數位峰值表")
            compare(NetText.sony("dmpapp::MusicPlayerViewModelBase", "020027", "Standard"), "標準")
            Tr.force("")
        }

        // Spectrum idle while things move
        function test_66_spectrum_still_while_moving() {
            clearCmds()
            put("spectrum-dsp", "")
            put("spectrum", "")
            put("state.json", stateJson({ st: "playing", src: "yt", display: "spectrum" }))
            var net = stateComponent.createObject(root, { dir: dir })
            var p = musicComponent.createObject(root, { net: net })
            leftovers = [p, net]
            tryCompare(net, "installed", true, 3000)
            p.showNow = true
            var np = findChild(p, "patchmanNetNowPlaying")
            tryCompare(np, "y", 0, 2000)
            var view = findChild(p, "patchmanNetSpectrum")
            tryVerify(function () { return view.visible && view.analyzer && !view.frozen }, 3000)
            // netplayd levels, 30 a second
            var seq = 100
            var feeder = Qt.createQmlObject('import QtQuick 2.3; Timer { interval: 33; repeat: true }', root)
            leftovers.push(feeder)
            feeder.triggered.connect(function () {
                seq++
                put("spectrum", seq + " " + (seq % 2 ? "-10" : "-30") + " -20 -20 -20 -20 -20 -20 -20 -20 -20 -20 -81\n")
            })
            feeder.start()
            wait(400)
            var t0 = view.ticks, r0 = view.reads, u0 = view.updates
            wait(1000)
            var ticks = view.ticks - t0, reads = view.reads - r0, ups = view.updates - u0
            console.log("spectrum, steady, 1 s: " + ticks + " frames, " + reads + " reads, " + ups + " frameUpdate calls")
            verify(ticks >= 20 && ticks <= 35, ticks + " frames")
            verify(reads <= ticks + 1, reads + " reads")
            verify(ups <= ticks && ups >= 10, ups + " frameUpdate calls")
            // Up next pulled in by a swipe and released: nothing at all meanwhile
            var queue = findChild(p, "patchmanNetQueue")
            queue.peek = 120
            tryVerify(function () { return view.frozen }, 1000)         // (as soon as it shows)
            t0 = view.ticks; r0 = view.reads; u0 = view.updates
            wait(500)
            compare(view.ticks - t0, 0)
            compare(view.reads - r0, 0)
            compare(view.updates - u0, 0)
            queue.peek = 0
            tryVerify(function () { return !view.frozen }, 2000)      // (once it has slid out)
            tryVerify(function () { return view.updates > u0 }, 2000)
            // Now Playing dragged down, and back
            np.pull = 60
            verify(view.frozen)
            np.pull = 0
            verify(!view.frozen)
            // Page sliding: nothing read or drawn
            var slide = Qt.createQmlObject('import QtQuick 2.3; NumberAnimation { property: "x"; from: 0; to: 64; duration: 500 }', root)
            leftovers.push(slide)
            slide.target = p
            wait(100)
            t0 = view.ticks; r0 = view.reads; u0 = view.updates
            slide.start()
            wait(400)
            var during = { ticks: view.ticks - t0, reads: view.reads - r0, ups: view.updates - u0 }
            console.log("spectrum, page sliding, 0.4 s: " + during.ticks + " frames looked at, " + during.reads + " reads, " + during.ups + " frameUpdate calls")
            verify(during.ticks >= 5)
            verify(during.reads <= 1 && during.ups <= 1)
            tryVerify(function () { return !slide.running }, 1000)
            u0 = view.updates
            tryVerify(function () { return view.updates > u0 + 1 }, 2000)    // again once still
            p.x = 0
            // Covered for long: netplayd stops measuring after 3 s
            clearCmds()
            queue.open = true
            tryVerify(function () { return view.frozen }, 1000)
            wait(1000)
            verify(!sent("spectrum\noff\n"))
            tryVerify(function () { return sent("spectrum\noff\n") }, 4000)
            clearCmds()
            queue.open = false
            tryVerify(function () { return sent("spectrum\non\n") }, 3000)
            feeder.stop()
        }

        // Spectrum and level meter show levels as they come (meterGain ignored)
        function test_67_meter_levels_as_they_come() {
            clearCmds()
            put("spectrum", "")
            put("spectrum-dsp", "")
            put("level-dsp", "")
            put("level", "-6.0 -12.0\n")
            put("state.json", stateJson({ st: "playing", src: "yt", display: "spectrum", meterGain: -7.2 }))
            var net = stateComponent.createObject(root, { dir: dir })
            var p = musicComponent.createObject(root, { net: net })
            leftovers = [p, net]
            tryCompare(net, "installed", true, 3000)
            p.showNow = true
            var np = findChild(p, "patchmanNetNowPlaying")
            tryCompare(np, "y", 0, 2000)
            var view = findChild(p, "patchmanNetSpectrum")
            tryVerify(function () { return view.visible && view.analyzer }, 3000)
            var a = view.analyzer
            put("spectrum-dsp", "11 -3 -81 -10 -81 -81 -81 -81 -81 -81 -81 -81 -81\n")
            tryVerify(function () { return a.peakholdIndexList[0] === Sp.segment(3) }, 3000)    // -3 dB as it is
            compare(a.peakholdIndexList[1], 31)                 // nothing stays nothing
            compare(a.peakholdIndexList[2], Sp.segment(10))
            // Digital level meter the same
            put("state.json", stateJson({ st: "playing", src: "yt", display: "meter", meterGain: -7.2 }))
            var meter = findChild(p, "patchmanNetMeter")
            tryVerify(function () { return meter.visible }, 3000)
            tryVerify(function () { return Math.abs(meter.levelLeft + 6) < 0.3 && Math.abs(meter.levelRight + 12) < 0.3 }, 3000)
            put("level", "-100.0 -100.0\n")
            tryVerify(function () { return meter.levelLeft <= -99.9 && meter.levelRight <= -99.9 }, 5000)
            // Screen off (netplayd "lit" false): meter stops reading until lit again
            put("level", "-6.0 -12.0\n")
            tryVerify(function () { return Math.abs(meter.levelLeft + 6) < 0.3 }, 3000)
            put("state.json", stateJson({ st: "playing", src: "yt", display: "meter", meterGain: -7.2, lit: false }))
            tryVerify(function () { return !net.lit && !meter.reading }, 3000)
            compare(meter.levelLeft, -100)
            put("state.json", stateJson({ st: "playing", src: "yt", display: "meter", meterGain: -7.2, lit: true }))
            tryVerify(function () { return meter.reading && Math.abs(meter.levelLeft + 6) < 0.3 }, 3000)
            // And the spectrum rests
            put("state.json", stateJson({ st: "playing", src: "yt", display: "spectrum", meterGain: -7.2, lit: false }))
            tryVerify(function () { return view.visible && !view.playing && !view.reading }, 3000)
            put("state.json", stateJson({ st: "playing", src: "yt", display: "spectrum", meterGain: -7.2 }))
            tryVerify(function () { return view.playing && view.reading }, 3000)   // (no "lit": an older netplayd)
        }

        // ================================================================================================= //
        //   Page loading and sign-in state

        // Fake netplayd page with `rows` songs in one section
        function songsPage(id, kind, arg, rows, extra) {
            var items = []
            for (var i = 0; i < rows; i++) items.push({ k: "song", t: "Song " + i, s: "Artist " + i, th: "", art: "", v: "vid" + i })
            var pg = { id: id, kind: kind, arg: arg, title: arg, sections: [{ title: "Songs", items: items }] }
            for (var k in extra) pg[k] = extra[k]
            return JSON.stringify(pg)
        }

        // Search pinned over its results as a text field
        function test_68_search_field_pinned() {
            clearCmds()
            put("state.json", stateJson({ st: "stopped" }))
            var net = stateComponent.createObject(root, { dir: dir })
            var p = musicComponent.createObject(root, { net: net })
            leftovers = [p, net]
            tryCompare(net, "installed", true, 3000)
            net.sent = 0
            p.shown()
            tryVerify(function () { var c = cmd(0); return c !== undefined && c.indexOf("page\n") === 0 }, 3000)
            var id = files["cmd.0"].split("\n")[1]
            put("page-" + id + ".json", homePage(id))
            tryVerify(function () { return p.page && !p.page.loading }, 4000)
            var title = findChild(p, "patchmanNetMusicTitle")
            var field = findChild(p, "patchmanNetSearchField")
            var list = findChild(p, "patchmanNetMusicList")
            verify(!field.visible)
            compare(list.y, title.y + title.height)
            p.search("blinding lights")
            tryVerify(function () { var c = cmd(1); return c !== undefined && c.indexOf("\nsearch\nblinding lights\n") > 0 }, 3000)
            var sid = files["cmd.1"].split("\n")[1]
            // field is there while the results load too
            verify(field.visible)
            put("page-" + sid + ".json", songsPage(sid, "search", "blinding lights", 20))
            tryVerify(function () { return p.page && !p.page.loading && p.page.kind === "search" }, 4000)
            compare(title.titleText, "Search Result")
            compare(findChild(p, "patchmanNetSearchFieldText").text, "blinding lights")
            verify(field.visible)
            compare(field.y, title.y + title.height)
            compare(list.y, field.y + field.height)
            // Results start with their first label, under the field
            compare(p.rows[0].type, "h")
            verify(list.contentHeight > list.height)
            var at = field.mapToItem(p, 0, 0).y
            list.contentY = 600
            wait(50)
            compare(field.mapToItem(p, 0, 0).y, at)
            verify(field.visible)
            verify(field.z > list.z)
            // Flicked by a finger too
            mouseDrag(list, 240, 400, 0, -300)
            tryVerify(function () { return !list.moving }, 3000)
            compare(field.mapToItem(p, 0, 0).y, at)
            // Tap: keyboard with the search in it
            mouseClick(field, 240, 40)
            verify(p.ime !== null)
            verify(p.editing)
            compare(p.ime.initInputContent, "blinding lights")
            p.ime.cancelButtonClicked()
            verify(p.ime === null)
            // Titles: Sony's translation has no such title
            Tr.force("zh_TW")
            compare(NetText.t("Search Result"), "搜尋結果")
            Tr.force("ja")
            compare(NetText.t("Search Result"), "検索結果")
            Tr.force("")
            // Back: Home, no field
            verify(!p.back())
            compare(p.page.kind, "home")
            verify(!field.visible)
            compare(list.y, title.y + title.height)
        }

        // Home at once from netplayd's cache, then fresh versions
        function test_69_home_follow_ups() {
            clearCmds()
            put("state.json", stateJson({ st: "stopped" }))
            var net = stateComponent.createObject(root, { dir: dir })
            var p = musicComponent.createObject(root, { net: net })
            leftovers = [p, net]
            tryCompare(net, "installed", true, 3000)
            compare(findChild(p, "patchmanNetSignIn"), null)
            net.sent = 0
            p.shown()
            tryVerify(function () { var c = cmd(0); return c !== undefined && c.indexOf("page\n") === 0 }, 3000)
            var id = files["cmd.0"].split("\n")[1]
            put("page-" + id + ".json", songsPage(id, "home", "", 12, { cached: true, follow: id + "n" }))
            tryVerify(function () { return p.page && !p.page.loading }, 4000)
            verify(p.page.cached)
            compare(p.page.title, "YouTube Music")
            compare(p.pages.length, 1)
            var list = findChild(p, "patchmanNetMusicList")
            list.contentY = 250
            // Row favourite changed meanwhile (page copied in place)
            p.showOptions(0, 0)
            p.chooseOption("fav")
            verify(p.page.sections[0].items[0].fav)
            // Fresh Home, first artwork: in place, list where it was
            put("page-" + id + "n.json", songsPage(id + "n", "home", "", 14, { follow: id + "nn" }))
            tryVerify(function () { return p.page.id === id + "n" }, 4000)
            compare(p.pages.length, 1)
            verify(!p.page.cached)
            compare(p.page.title, "YouTube Music")
            compare(p.rows.length, 5 + 1 + 14)
            compare(list.contentY, 250)
            // If a version comes while flicked, then wait for the list to stop
            list.contentY = 0
            list.flick(0, -4000)
            verify(list.moving)
            put("page-" + id + "nn.json", songsPage(id + "nn", "home", "", 60, { follow: id + "nnn" }))
            tryVerify(function () { return p.held !== null }, 2000)
            compare(p.page.id, id + "n")
            verify(list.moving)
            tryVerify(function () { return !list.moving }, 8000)
            compare(p.page.id, id + "nn")
            compare(p.held, null)
            var stopped = list.contentY
            verify(stopped > 0)
            // Album open over Home: Home replaced underneath
            p.load("browse", "MPREb_X", "Album X")
            compare(p.pages.length, 2)
            put("page-" + id + "nnn.json", songsPage(id + "nnn", "home", "", 60, { follow: id + "nnnn" }))
            tryVerify(function () { return p.pages[0].id === id + "nnn" }, 4000)
            compare(p.pages.length, 2)
            verify(p.page.loading)
            compare(p.page.arg, "MPREb_X")
            // Later version that failed: Home stays, marked stale
            put("page-" + id + "nnnn.json", JSON.stringify({ id: id + "nnnn", kind: "home", error: "timed out" }))
            tryVerify(function () { return p.pages[0].stale === true }, 4000)
            compare(p.pages[0].id, id + "nnn")
            verify(!p.pages[0].error)
            // Sign-in view: made now
            p.showSignIn = true
            verify(findChild(p, "patchmanNetSignIn") !== null)
            verify(findChild(p, "patchmanNetSignIn").visible)
            compare(findChild(p, "patchmanNetSignIn").net, net)
            p.showSignIn = false
            verify(!findChild(p, "patchmanNetSignIn").visible)
        }

        // Page compiles in the background; a tap opens it when ready
        function test_70_page_compiled_before_the_tap() {
            put("state.json", stateJson({ st: "stopped" }))
            fakeScreens.screenID = "MusicPlayerTop"
            put("net-diag-70.txt", "")
            var h = homeComponent.createObject(root, { uiDir: Qt.resolvedUrl("net/"), diagUrl: dir + "net-diag-70.txt",
                                                       screenControllerOverride: fakeScreens, warmDelay: 0, diagOn: true })
            leftovers = [h]
            compare(h.compiled["MusicPanel.qml"], undefined)
            h.warm("MusicPanel.qml")
            var c = h.compiled["MusicPanel.qml"]
            verify(c !== undefined)
            tryCompare(c, "status", Component.Ready, 3000)
            // Tap makes it from the kept component
            h.openPanel("music")
            verify(h.isOpen)
            compare(h.panel.objectName, "patchmanNetMusic")
            compare(h.compiled["MusicPanel.qml"], c)
            h.closePanel()
            verify(!h.isOpen)
            // Tapped while compiling: nothing yet, then the page once ready
            var compiling = Qt.createQmlObject('import QtQuick 2.3; QtObject { property int status: Component.Loading }', root)
            h.openedOn = "MusicPlayerTop"
            h.openWhenReady("music", false, compiling)
            verify(!h.isOpen)
            compiling.status = Component.Ready
            verify(h.isOpen)
            // open timings in the diagnostics
            tryVerify(function () { fetch("net-diag-70.txt"); var d = files["net-diag-70.txt"] || ""
                                    return d.indexOf("open music (made in ") >= 0 && d.indexOf("open music: waited ") >= 0 }, 3000)
            h.closePanel()
            // If Sony went elsewhere meanwhile, then don't open over it
            compiling.status = Component.Loading
            h.openedOn = "MusicPlayerTop"
            h.openWhenReady("music", false, compiling)
            fakeScreens.screenID = "AlbumList"
            compiling.status = Component.Ready
            verify(!h.isOpen)
            fakeScreens.screenID = "MusicPlayerTop"
            compiling.destroy()
        }

        // Output hand-off with Sony's player
        function test_6_handoff() {
            clearCmds()
            put("state.json", stateJson({ st: "playing", want: 1 }))
            var h = homeComponent.createObject(fakeWindow)
            h.netState.dir = dir
            h.netState.sent = 0
            h.windowOverride = fakeWindow
            tryCompare(h.netState, "installed", true, 3000)
            tryCompare(h, "lastWant", 1, 3000)
            verify(h.sonyPlaying)
            // netplayd wants the output: Sony's play button pressed (a pause)
            put("state.json", stateJson({ st: "loading", want: 2 }))
            tryCompare(fakeControls, "presses", 1, 3000)
            // Sony's player starts while the network player plays: netplayd lets go
            fakeWindow.basicPlayerControls = ({ playState: false })
            fakeWindow.basicPlayerControls = ({ playState: true })
            tryVerify(function () { return cmd(0) === "yield\n" }, 3000)
            h.destroy()
        }

        // Account row while the sign-in works
        function test_76_account_while_the_sign_in_works() {
            // Account and Sign out only, no sign-in page asked
            clearCmds()
            put("state.json", stateJson({ st: "stopped", signedIn: true, signInValid: true, account: "Test Account", needPrepare: false,
                                          pair: { active: false, url: "", code: "", step: "done", status: "Ready. YouTube Music plays signed in as Test Account." } }))
            var net = stateComponent.createObject(root, { dir: dir })
            var p = musicComponent.createObject(root, { net: net })
            leftovers = [p, net]
            tryCompare(net, "signInValid", true, 3000)
            net.sent = 0
            p.shown()
            tryVerify(function () { var c = cmd(0); return c !== undefined && c.indexOf("page\n") === 0 }, 3000)
            var id = files["cmd.0"].split("\n")[1]
            put("page-" + id + ".json", homePage(id))
            tryVerify(function () { return p.page && !p.page.loading }, 4000)
            findChild(p, "patchmanNetAccount").clicked(null)
            verify(p.showSignIn)
            var v = findChild(p, "patchmanNetSignIn")
            tryVerify(function () { return v !== null && v.visible }, 3000)
            verify(v.settled)
            compare(findChild(p, "patchmanNetMusicTitle").titleText, "YouTube account")
            verify(findChild(p, "patchmanNetSignInSettled").visible)
            verify(!findChild(p, "patchmanNetSignInStatus").visible)
            verify(!findChild(p, "patchmanNetSignInCode").parent.visible)
            verify(!findChild(p, "patchmanNetSignInAgain").visible)
            verify(findChild(p, "patchmanNetSignOut").visible)
            wait(400)
            verify(!cmd(1))
            // YouTube updated its player: page offered again, for the player only
            put("state.json", stateJson({ st: "stopped", signedIn: true, signInValid: true, account: "Test Account", needPrepare: true,
                                          pair: { active: false, url: "", code: "", step: "", status: "" } }))
            tryCompare(v, "settled", false, 3000)
            compare(findChild(p, "patchmanNetMusicTitle").titleText, "YouTube Sign-in")
            var again = findChild(p, "patchmanNetSignInAgain")
            verify(again.visible)
            compare(again.text, "Open the sign-in page")
            again.clicked()
            tryVerify(function () { return cmd(1) === "signin\n" }, 3000)
            verify(!p.back())
            tryVerify(function () { return cmd(2) === "signin-stop\n" }, 3000)
            // YouTube refused the session: account row says so
            put("state.json", stateJson({ st: "stopped", signedIn: true, signInValid: false, signInRefused: true, account: "Test Account",
                                          needPrepare: false, pair: { active: false, url: "", code: "", step: "", status: "" } }))
            tryCompare(net, "signInRefused", true, 3000)
            var rows = findAll(p, "patchmanNetAccount")
            verify(rows.length > 0 && rows[0].parent.attention)
            p.showSignIn = true
            tryVerify(function () { return cmd(3) === "signin\n" }, 3000)
            verify(!v.settled)
            // Sign out: nothing asked of netplayd until the page opens
            findChild(p, "patchmanNetSignOut").clicked()
            tryVerify(function () { return cmd(4) === "signout\n" }, 3000)
            put("state.json", stateJson({ st: "stopped", signedIn: false, signInValid: false, signInRefused: false, account: "",
                                          needPrepare: false, pair: { active: false, url: "", code: "", step: "", status: "" } }))
            tryVerify(function () { return !net.signedIn && !net.signInValid && !net.signInRefused }, 3000)
            verify(!v.settled)
            compare(findChild(p, "patchmanNetSignInAgain").text, "Open the page again")
        }

        // ================================================================================================= //
        //   Page transitions

        // Page open/close with Sony's fade
        function test_74_pages_open_with_sony_transition() {
            put("state.json", stateJson({ st: "stopped" }))
            fakeScreens.screenID = "MusicPlayerTop"
            var grid = makeGrid(), cell = grid.cache["MusicPlayerTop"]
            var fader = Qt.resolvedUrl("framework/TransitFaderAnimation.qml")
            var h = homeComponent.createObject(root, { uiDir: Qt.resolvedUrl("net/"), diagUrl: dir + "net-diag.txt", faderUrl: fader,
                                                        screenControllerOverride: fakeScreens, dialogManagerOverride: fakeDialogs })
            leftovers = [h, grid.parent]
            h.netState.dir = dir
            var curtain = findChild(h, "patchmanNetCurtain"), held = findChild(h, "patchmanNetHomeHeld")
            // Open
            var t0 = Date.now(), dark = false, slid = false
            h.openPanel("dlna")
            verify(h.isOpen)
            var p = h.panel
            verify(h.fader && h.fader.running, "Sony's component")
            compare(h.fader.effect, "fade")
            verify(h.fader.isSameWindow)
            compare(h.fader.durationOfFade, 100)
            verify(h.fader.beforeScreen === held && h.fader.afterScreen === p)
            compare(p.opacity, 0, "the page held at 0")
            compare(p.x, 0)
            verify(curtain.visible && curtain.parent === p.parent && curtain.z < p.z)
            compare(curtain.y, p.y)
            compare(curtain.height, p.height)
            tryVerify(function () {
                if (curtain.opacity > 0 && curtain.opacity < 1) dark = true
                if (p.x !== 0) slid = true
                return !h.fader.running }, 1000)
            var took = Date.now() - t0
            verify(dark, "Home fades out")
            verify(!slid, "the page does not slide")
            verify(took >= 60 && took < 600, "the page after " + took + " ms")
            compare(p.opacity, 1)
            compare(held.opacity, 1)
            verify(!curtain.visible)
            compare(cell.opacity, 1, "Sony's Home screen left alone")
            compare(h.move, "")
            // Back on the first level: page fades out over black, then Home
            t0 = Date.now()
            var faded = false
            verify(h.back())
            verify(h.leaving && curtain.visible)
            compare(curtain.opacity, 1)
            verify(h.fader.running && h.fader.beforeScreen === p && h.fader.afterScreen === held)
            tryVerify(function () { if (p.visible && p.opacity > 0 && p.opacity < 1) faded = true; return !p.visible }, 1000)
            verify(faded, "the page fades out")
            verify(curtain.visible && h.leaving, "black for a while")
            tryVerify(function () { return !h.leaving }, 1000)
            took = Date.now() - t0
            verify(took >= 200 && took < 700, "Home after " + took + " ms")
            verify(!curtain.visible)
            compare(p.opacity, 1)
            verify(p.enabled)
            compare(cell.opacity, 1)
            // Back while it comes in: whole at once, then out
            h.openPanel("dlna")
            compare(h.move, "open")
            verify(h.back())
            compare(h.move, "close")
            verify(!curtain.visible || curtain.opacity === 1)
            tryVerify(function () { return !h.leaving }, 1000)
            verify(!p.visible && !curtain.visible)
            compare(p.opacity, 1)
            compare(held.opacity, 1)
            // Opened again while it goes: whole at once
            h.openPanel("dlna")
            tryVerify(function () { return !h.fader.running }, 1000)
            verify(h.back())
            verify(h.leaving)
            h.openPanel("dlna")
            verify(h.isOpen && !h.leaving)
            compare(h.move, "")
            compare(p.opacity, 1)
            verify(!curtain.visible)
            // Sony leaving Home while the page comes in
            verify(h.back())
            tryVerify(function () { return !h.leaving }, 1000)
            h.openPanel("dlna")
            compare(h.move, "open")
            h.closePanel()
            compare(h.move, "")
            verify(!p.visible && !curtain.visible)
            compare(p.opacity, 1)
            compare(held.opacity, 1)
            // Card emulator page: same
            var n = homeComponent.createObject(root, { uiDir: Qt.resolvedUrl("nfcstub/"), diagUrl: dir + "net-diag.txt", faderUrl: fader,
                                                        screenControllerOverride: fakeScreens, dialogManagerOverride: fakeDialogs })
            leftovers.push(n)
            n.netState.dir = dir
            n.openPanel("nfc")
            compare(n.panel.objectName, "patchmanNfcHomePage")
            verify(n.fader.running && n.fader.afterScreen === n.panel)
            compare(n.panel.opacity, 0)
            tryVerify(function () { return !n.fader.running }, 1000)
            compare(n.panel.opacity, 1)
            // Without Sony's component: whole at once
            var w = homeComponent.createObject(root, { uiDir: Qt.resolvedUrl("net/"), diagUrl: dir + "net-diag.txt",
                                                        faderUrl: Qt.resolvedUrl("framework/NoSuchFader.qml"),
                                                        screenControllerOverride: fakeScreens, dialogManagerOverride: fakeDialogs })
            leftovers.push(w)
            w.netState.dir = dir
            w.openPanel("dlna")
            verify(w.isOpen)
            compare(w.panel.opacity, 1)
            compare(w.panel.x, 0)
            verify(!findChild(w, "patchmanNetCurtain").visible)
        }

        // Page to page with Sony's fade
        function test_75_music_pages_with_sony_transition() {
            clearCmds()
            put("state.json", stateJson({ st: "stopped" }))
            var p = musicComponent.createObject(root, { net: stateComponent.createObject(root, { dir: dir }),
                                                        faderUrl: Qt.resolvedUrl("framework/TransitFaderAnimation.qml") })
            leftovers = [p]
            p.net.sent = 0
            p.shown()
            verify(!p.levelMoving, "the first page at once")
            tryVerify(function () { var c = cmd(0); return c !== undefined && c.indexOf("page\n") === 0 }, 3000)
            var id = files["cmd.0"].split("\n")[1]
            put("page-" + id + ".json", homePage(id))
            tryVerify(function () { return p.page && !p.page.loading }, 4000)
            var list = findChild(p, "patchmanNetMusicList"), title = findChild(p, "patchmanNetMusicTitle")
            var held = findChild(p, "patchmanNetLevelHeld"), mask = findChild(p, "patchmanNetLevelMask")
            compare(list.opacity, 1)
            // Album: Home fades out, then the album page
            var t0 = Date.now(), mid = false, slid = false
            p.openItem(1, 0)
            verify(p.levelMoving)
            compare(p.pages.length, 1, "Home still, fading out")
            verify(p.fader.running && p.fader.beforeScreen === held)
            compare(p.fader.effect, "fade")
            verify(p.fader.isSameWindow)
            verify(mask.visible, "touches wait")
            tryVerify(function () {
                if (list.opacity > 0 && list.opacity < 1 && title.opacity === list.opacity) mid = true
                if (list.x !== 0) slid = true
                return !p.levelMoving }, 1000)
            var took = Date.now() - t0
            verify(mid, "Home's list and title fade out")
            verify(!slid)
            verify(took >= 60 && took < 600, "the album's page after " + took + " ms")
            compare(p.pages.length, 2)
            verify(p.page.loading)
            compare(list.opacity, 1)
            compare(title.opacity, 1)
            verify(!mask.visible)
            tryVerify(function () { var c = cmd(1); return c !== undefined && c.indexOf("\nbrowse\nMPREb_C\n") > 0 }, 3000)
            // Its answer: in place at once
            var id2 = files["cmd.1"].split("\n")[1]
            put("page-" + id2 + ".json", JSON.stringify({ id: id2, kind: "browse", error: "timed out" }))
            tryVerify(function () { return !!p.page.error }, 4000)
            verify(!p.levelMoving)
            compare(findChild(p, "patchmanNetMusicStatus").opacity, 1)
            // Back: Sony's fade to Home; Back again: Home at once
            verify(!p.back())
            verify(p.levelMoving)
            compare(p.pages.length, 2)
            verify(p.back(), "Back again: Home was made at once, and the page closes")
            compare(p.pages.length, 1)
            verify(!p.levelMoving)
            compare(list.opacity, 1)
            compare(held.opacity, 1)
            // Page hidden: at once
            p.visible = false
            p.openLibrary("recent", "Recently played")
            verify(!p.levelMoving)
            compare(p.pages.length, 2)
        }

        // ================================================================================================= //
        //   netplayd requests and network changes

        // One XMLHttpRequest per reader (Qt 5.3 leaks one whose read fails)
        function test_70_one_request_object_per_reader() {
            var missing = Qt.resolvedUrl("no-such-folder/")
            var net = stateComponent.createObject(root, { dir: missing })   // (polls every 150 ms)
            leftovers = [net]
            wait(1200)
            verify(!net.installed)
            compare(net.readers, 1, "every poll of a missing state.json on one object")
            var got = null
            net.requestPage("home", "", function (p) { got = p })
            wait(1500)                                    // (tried every 100 ms, then every 400 ms)
            compare(got, null)
            compare(net.readers, 2, "one more for the page, for all its tries")
            var fake = Qt.createQmlObject('import QtQuick 2.3; QtObject { property string dir: "' + missing
                + '"; property bool playing: true; property real meterGain: 0; property int told: 0; function setSpectrum(on) { told++ } }', root)
            var meter = Qt.createQmlObject('import QtQuick 2.3; import "net"; DigitalMeter { }', root)
            meter.net = fake
            var spectrum = Qt.createQmlObject('import QtQuick 2.3; import "net"; SpectrumView { }', root)
            spectrum.net = fake
            leftovers = [net, meter, spectrum, fake]
            wait(1500)
            verify(spectrum.reads > 10, "read again and again: " + spectrum.reads)
            verify(meter.readers <= 2 && meter.readers > 0, "the meter's level-dsp and level: " + meter.readers)
            verify(spectrum.readers <= 2 && spectrum.readers > 0, "the spectrum's two files: " + spectrum.readers)
        }

        // Sony's OK dialog once per song netplayd couldn't play
        function test_75_unplayable_format_dialog() {
            put("state.json", stateJson({ st: "stopped", run: "100-1", unplayableSeq: 2, unplayable: "WMA" }))
            var sony = Qt.createQmlObject('import QtQuick 2.3; QtObject { signal dialogOpen(); signal closed(); signal accepted(); signal rejected(); signal dialogInitialize(); '
                                          + 'property var opened: []; '
                                          + 'function open(name, top, bottom, interval) { opened = opened.concat([name + "|" + top + "|" + bottom]); return "OkDialog" } }', root)
            var h = homeComponent.createObject(root, { uiDir: Qt.resolvedUrl("nfcstub/"), diagUrl: dir + "net-diag.txt",
                                                        screenControllerOverride: fakeScreens, dialogManagerOverride: sony })
            leftovers = [h, sony]
            h.netState.dir = dir
            tryCompare(h.netState, "run", "100-1", 3000)
            wait(300)
            compare(sony.opened.length, 0, "a count from before the page read it: " + sony.opened)
            put("state.json", stateJson({ st: "error", src: "url", run: "100-1", unplayableSeq: 3, unplayable: "Dolby Digital Plus (E-AC-3)",
                                          msg: "Can't play Dolby Digital Plus (E-AC-3) audio" }))
            tryVerify(function () { return sony.opened.length === 1 }, 3000, "dialogs: " + sony.opened)
            compare(sony.opened[0], "kMid0017||This song can't be played: Dolby Digital Plus (E-AC-3) audio is not supported.")
            put("state.json", stateJson({ st: "error", src: "url", run: "100-1", unplayableSeq: 3, unplayable: "Dolby Digital Plus (E-AC-3)", pos: 0 }))
            wait(300)
            compare(sony.opened.length, 1, "once for each song")
            put("state.json", stateJson({ st: "error", src: "url", run: "100-1", unplayableSeq: 4, unplayable: "" }))
            tryVerify(function () { return sony.opened.length === 2 }, 3000, "dialogs: " + sony.opened)
            compare(sony.opened[1], "kMid0017||This song can't be played: its format is not supported.")
            put("state.json", stateJson({ st: "error", src: "url", run: "100-1", unplayableSeq: 5, unplayable: "DRM-protected" }))
            tryVerify(function () { return sony.opened.length === 3 }, 3000, "dialogs: " + sony.opened)
            compare(sony.opened[2], "kMid0017||This song can't be played: it is DRM-protected.")
            // netplayd restarted: count from 0, earlier ones not shown
            put("state.json", stateJson({ st: "error", src: "url", run: "200-1", unplayableSeq: 1, unplayable: "APE" }))
            tryCompare(h.netState, "run", "200-1", 3000)
            wait(300)
            compare(sony.opened.length, 3)
            put("state.json", stateJson({ st: "error", src: "url", run: "200-1", unplayableSeq: 2, unplayable: "APE" }))
            tryVerify(function () { return sony.opened.length === 4 }, 3000, "dialogs: " + sony.opened)
            compare(sony.opened[3], "kMid0017||This song can't be played: APE audio is not supported.")
            // And the message under the song, translated like netplayd's text
            compare(NetText.tm("Can't play Dolby Digital Plus (E-AC-3) audio"), "Can't play Dolby Digital Plus (E-AC-3) audio")
        }

        // Up next has Autoplay only, nothing sent to netplayd
        function test_71_up_next_no_cache_switch() {
            clearCmds()
            put("state.json", stateJson({ st: "playing", src: "yt", autoplay: true, idx: 0, qlen: 1 }))
            var net = stateComponent.createObject(root, { dir: dir })
            var p = musicComponent.createObject(root, { net: net })
            leftovers = [p, net]
            tryCompare(net, "installed", true, 3000)
            p.showNow = true
            findChild(p, "patchmanNetUpNext").clicked()
            var auto = findChild(p, "patchmanNetAutoplay")
            verify(auto !== null)
            compare(findChild(p, "patchmanNetCache"), null)
            var list = findChild(p, "patchmanNetQueueList")
            compare(list.mapToItem(auto.parent, 0, 0).y, auto.height, "the list right under Autoplay")
            verify(net.cacheOn === undefined && net.setCache === undefined)
        }

        // Ids of new page requests of `kind`
        property var seenPages: []
        function newPage(kind) {
            for (var i = 0; i < 8; i++) {
                var c = cmd(i)
                if (!c || c.indexOf("page\n") !== 0) continue
                var parts = c.split("\n")
                if (parts[2] !== kind || seenPages.indexOf(parts[1]) >= 0) continue
                seenPages = seenPages.concat([parts[1]])
                return parts[1]
            }
            return ""
        }
        // No page request of `kind` since the last look
        function noNewPage(kind) {
            for (var i = 0; i < 8; i++) cmd(i)
            wait(300)
            return newPage(kind) === ""
        }
        // tryVerify runs its function once more, so take the id once
        function waitPage(kind) {
            var id = ""
            tryVerify(function () { if (id === "") id = newPage(kind); return id !== "" }, 3000, "a request for a " + kind + " page")
            return id
        }
        function albumPage(id, n) {
            var items = []
            for (var i = 0; i < n; i++) items.push({ k: "song", t: "Track " + (i + 1), s: "Artist C", th: "", art: "", v: "vidC" + i })
            return JSON.stringify({ id: id, kind: "browse", arg: "MPREb_C", title: "Album C", subtitle: "", th: "", art: "",
                                    sections: [{ title: "", items: items }] })
        }

        // Network change while hidden: netplayd told
        function test_73_network_change_reads_the_page_again() {
            clearCmds()
            seenPages = []
            var wifi = function (o) {
                var w = { installed: true, enabled: true, state: "connected", ssid: "Home", hex: "486f6d65", ip: "192.168.0.58", freq: 2412 }
                for (var k in o) w[k] = o[k]
                put("wifi-73.json", JSON.stringify(w))
            }
            put("state.json", stateJson({ st: "stopped", netEpoch: 0, run: "r1" }))
            wifi({})
            fakeScreens.screenID = "MusicPlayerTop"
            var h = homeComponent.createObject(root, { uiDir: Qt.resolvedUrl("net/"), diagUrl: dir + "net-diag.txt", screenControllerOverride: fakeScreens,
                                                       wifiStateUrl: dir + "wifi-73.json", wifiInterval: 150, netSettle: 1000, netQuiet: 0, warmDelay: 0 })
            leftovers = [h]
            h.netState.dir = dir
            h.openPanel("music")
            var p = h.panel
            var id = waitPage("home")
            put("page-" + id + ".json", homePage(id))
            tryVerify(function () { return p.page && !p.page.loading }, 4000)
            p.openItem(1, 0)                       // Album C over Home
            var aid = waitPage("browse")
            put("page-" + aid + ".json", albumPage(aid, 2))
            tryVerify(function () { return p.pages.length === 2 && !p.page.loading }, 4000)
            // Watcher's first look
            tryVerify(function () { return h.netSeen !== null && h.netSeen.wifi === "c|486f6d65|192.168.0.58" && h.netSeen.run === "r1" }, 5000)
            // Page goes to the background (another Sony screen)
            h.closePanel()
            verify(!p.visible)
            // Roaming: another AP of the same network, same address: nothing
            wifi({ freq: 5180 })
            wait(1200)
            compare(h.netChanges, 0)
            // Moment without Wi-Fi, shorter than netSettle: nothing
            wifi({ state: "on" })
            wait(300)
            wifi({})
            wait(1600)
            compare(h.netChanges, 0)
            verify(!p.reloadOnShow)
            // Another network: netplayd told, hidden page read again only when shown
            clearCmds()
            wifi({ ssid: "Office", hex: "4f6666696365", ip: "10.0.0.7" })
            tryCompare(h, "netChanges", 1, 4000)
            tryVerify(function () { return sent("netchange\n") }, 3000)
            verify(p.reloadOnShow)
            verify(noNewPage("browse"))
            h.openPanel("music")
            verify(!p.reloadOnShow)
            var aid2 = waitPage("browse")
            verify(!p.page.loading, "the album's rows stay while it is read again")
            compare(p.rows.length, 1 + 2)       // (its download row, then its songs)
            put("page-" + aid2 + ".json", albumPage(aid2, 3))
            tryVerify(function () { return p.page.id === aid2 && p.rows.length === 1 + 3 }, 4000)
            compare(p.pages.length, 2)
            // Back: Home, read again in place
            verify(p.pages[0].netStale)
            verify(!p.back())
            compare(p.pages.length, 1)
            var hid = waitPage("home")
            verify(!p.page.loading)
            put("page-" + hid + ".json", homePage(hid))
            tryVerify(function () { return p.page.id === hid }, 4000)
            // netplayd saw a change while shown: read again, not told
            clearCmds()
            put("state.json", stateJson({ st: "stopped", netEpoch: 1, run: "r1" }))
            tryCompare(h, "netChanges", 2, 4000)
            hid = waitPage("home")
            verify(!sent("netchange\n"))
            // Failed refresh keeps the rows, marked stale
            put("page-" + hid + ".json", JSON.stringify({ id: hid, kind: "home", error: "timed out" }))
            tryVerify(function () { return p.page.stale === true }, 4000)
            verify(!p.page.error)
            compare(p.rows.length, 10)
            // netplayd restarted (its pages are gone): read again
            put("state.json", stateJson({ st: "stopped", netEpoch: 0, run: "r2" }))
            tryCompare(h, "netChanges", 3, 4000)
            hid = waitPage("home")
            put("page-" + hid + ".json", homePage(hid))
            tryVerify(function () { return p.page.id === hid }, 4000)
            // Wi-Fi lost for a while, then back: a change, netplayd told
            clearCmds()
            wifi({ ssid: "Office", hex: "4f6666696365", ip: "10.0.0.7", state: "on" })
            tryCompare(h, "netChanges", 4, 4000)
            verify(noNewPage("home"))
            wifi({ ssid: "Office", hex: "4f6666696365", ip: "10.0.0.7" })
            tryCompare(h, "netChanges", 5, 4000)
            tryVerify(function () { return sent("netchange\n") }, 3000)
            hid = waitPage("home")
            // Page still loading from before the change: asked anew
            put("page-" + hid + ".json", homePage(hid))
            tryVerify(function () { return p.page.id === hid }, 4000)
            p.load("search", "abc", "abc")
            var sid = waitPage("search")
            p.page.asked = Date.now() - 20000
            clearCmds()
            wifi({ ssid: "Home", hex: "486f6d65", ip: "192.168.0.58" })
            tryCompare(h, "netChanges", 6, 4000)
            var sid2 = waitPage("search")
            verify(p.page.loading)
            compare(p.page.arg, "abc")
            compare(p.pages.length, 2)
            // Old answer goes nowhere; the new one takes the page
            put("page-" + sid + ".json", JSON.stringify({ id: sid, kind: "search", arg: "abc", title: "abc", sections: [] }))
            put("page-" + sid2 + ".json", JSON.stringify({ id: sid2, kind: "search", arg: "abc", title: "abc",
                                                           sections: [{ title: "Songs", items: [{ k: "song", t: "Song S", s: "", th: "", art: "", v: "vidS" }] }] }))
            tryVerify(function () { return !p.page.loading && p.page.id === sid2 }, 4000)
            compare(p.pages.length, 2)
            // One change, one reading
            h.netQuiet = 10000
            clearCmds()
            wifi({ ssid: "Office", hex: "4f6666696365", ip: "10.0.0.7" })
            tryCompare(h, "netChanges", 7, 4000)
            sid = waitPage("search")
            put("state.json", stateJson({ st: "stopped", netEpoch: 1, run: "r2" }))
            tryCompare(h, "netChanges", 8, 4000)
            wait(500)
            verify(noNewPage("search"))
            verify(noNewPage("home"))
            h.destroy()
            leftovers = []
        }

        // Cover decoded at its shown size, spinner while buffering
        function test_72_cover_size_and_buffering() {
            put("state.json", stateJson({ st: "playing", src: "yt", buffering: false }))
            var net = stateComponent.createObject(root, { dir: dir })
            var p = musicComponent.createObject(root, { net: net })
            leftovers = [p, net]
            tryCompare(net, "installed", true, 3000)
            p.showNow = true
            var jacket = findChild(p, "patchmanNetNowJacket")
            var cover = null
            for (var i = 0; i < jacket.children.length; i++) if (jacket.children[i].asynchronous) cover = jacket.children[i]
            verify(cover !== null)
            compare(cover.sourceSize.height, 340)
            var mark = findChild(p, "patchmanNetLoading")
            verify(!mark.visible)
            put("state.json", stateJson({ st: "playing", src: "yt", buffering: true }))
            tryCompare(mark, "visible", true, 3000)
            put("state.json", stateJson({ st: "playing", src: "yt", buffering: false }))
            tryCompare(mark, "visible", false, 3000)
        }

        // ================================================================================================= //
        //   Lyrics

        // Lyrics button; netplayd asked only on open
        function test_77_lyrics_between_favorites_and_up_next() {
            clearCmds()
            put("lyrics.json", "")
            put("state.json", stateJson({ st: "playing", src: "yt", t: "Song A", a: "Artist A", idx: 0 }))
            var net = stateComponent.createObject(root, { dir: dir })
            var p = musicComponent.createObject(root, { net: net, y: 54 })   // (under the status bar, as NetHome places it)
            leftovers = [p, net]
            tryCompare(net, "installed", true, 3000)
            p.showNow = true
            var np = findChild(p, "patchmanNetNowPlaying")
            tryCompare(np, "y", 0, 2000)
            var fav = findChild(np, "patchmanNetFavoriteNow"), btn = findChild(np, "patchmanNetLyricsButton"), up = findChild(np, "patchmanNetUpNext")
            verify(fav && btn && up)
            compare(btn.text, "Lyrics")
            // One row, Lyrics between the two, all on screen and apart
            var at = function (it) { var g = it.mapToItem(root, 0, 0); return { x: g.x, y: g.y, r: g.x + it.width } }
            var f = at(fav), l = at(btn), u = at(up)
            compare(f.y, l.y)
            compare(l.y, u.y)
            verify(f.x >= 0 && f.r < l.x && l.r < u.x && u.r <= 480, f.x + "-" + f.r + " " + l.x + "-" + l.r + " " + u.x + "-" + u.r)
            compare(fav.width, 212)
            compare(btn.width, 100)
            compare(up.width, 132)
            var view = findChild(np, "patchmanNetLyrics")
            verify(!view.open && !view.visible)
            wait(400)
            verify(net.lyricsWait === null)
            for (var i = 0; i < 8; i++) verify(!cmd(i) || cmd(i).indexOf("lyrics\n") !== 0, "not asked before Lyrics opens")
            btn.clicked()
            verify(view.open)
            var message = findChild(view, "patchmanNetLyricsMessage")
            compare(message.text, "Loading…")
            var id = net.lyricsWait.id
            tryVerify(function () { return sent("lyrics\n" + id + "\n") }, 3000)
            // netplayd "loading", then another ask's answer: still loading
            put("lyrics.json", JSON.stringify({ id: id, v: "vidA", st: "loading" }))
            wait(400)
            put("lyrics.json", JSON.stringify({ id: "l1x0", v: "vidZ", st: "ok", text: "Not this one", source: "" }))
            wait(400)
            compare(message.text, "Loading…")
            verify(!findChild(view, "patchmanNetLyricsList").visible)
            // Answer: words as plain text (markup shown as is), then the source
            var words = "Paper lanterns on the water\nCounting ferries till the morning\n\n<b>Hum</b> the tune & keep it\n\nPaper lanterns on the water"
            put("lyrics.json", JSON.stringify({ id: id, v: "vidA", st: "ok", text: words, source: "Source: Musixmatch" }))
            tryVerify(function () { return view.found }, 3000)
            var text = findChild(view, "patchmanNetLyricsText"), source = findChild(view, "patchmanNetLyricsSource")
            compare(text.text, words)
            compare(text.textFormat, Text.PlainText)
            compare(source.text, "Source: Musixmatch")
            verify(source.visible)
            verify(findChild(view, "patchmanNetLyricsList").visible)
            verify(!findChild(view, "patchmanNetLyricsStatus").visible)
            verify(!view.timed && !findChild(view, "patchmanNetLyricsLines").visible, "untimed: one text")
            verify(net.lyricsWait === null, "no more reading once answered")
            // Column lays out before the next frame
            tryVerify(function () { return np.lp === 1 }, 2000)
            wait(50)
            verify(source.mapToItem(root, 0, 0).y >= text.mapToItem(root, 0, 0).y + text.height - 1, "the source under the words")
            // Back: Lyrics closes first, then Now Playing
            verify(!p.back())
            verify(!view.open)
            verify(p.showNow)
            tryCompare(view, "visible", false, 2000)
            // Opened again on the same song: words at once, netplayd not asked
            clearCmds()
            btn.clicked()
            verify(view.open && view.found)
            wait(400)
            verify(net.lyricsWait === null)
            for (i = 0; i < 8; i++) verify(!cmd(i) || cmd(i).indexOf("lyrics\n") !== 0, "asked again")
            verify(!p.back())
            verify(!view.open)
            verify(!p.back())
            verify(!p.showNow)
        }

        // No lyrics, song change, no answer, closing while loading
        function test_78_lyrics_none_song_change_and_error() {
            Tr.force("ja")
            clearCmds()
            put("lyrics.json", "")
            put("state.json", stateJson({ st: "playing", src: "yt", t: "Song A", a: "Artist A", idx: 0, net: true }))
            var net = stateComponent.createObject(root, { dir: dir })
            var p = musicComponent.createObject(root, { net: net })
            leftovers = [p, net]
            tryCompare(net, "installed", true, 3000)
            p.showNow = true
            var btn = findChild(p, "patchmanNetLyricsButton"), view = findChild(p, "patchmanNetLyrics")
            compare(btn.text, "歌詞")
            btn.clicked()
            var message = findChild(view, "patchmanNetLyricsMessage"), again = findChild(view, "patchmanNetLyricsTryAgain")
            compare(message.text, "読み込み中…")
            var id = net.lyricsWait.id
            // None for the song: closed, Lyrics disabled until the next
            put("lyrics.json", JSON.stringify({ id: id, v: "vidA", st: "none" }))
            tryCompare(view, "open", false, 3000)
            compare(message.text, "この曲の歌詞はありません。")
            verify(!again.visible)
            verify(!btn.enable)
            btn.clicked()
            verify(!view.open, "disabled")
            tryCompare(view, "visible", false, 2000)
            // Next song: Lyrics again; song change while open asks for its lyrics
            put("state.json", stateJson({ st: "playing", src: "yt", t: "Song A2", a: "Artist A", idx: 3, net: true }))
            tryVerify(function () { return btn.enable }, 3000)
            btn.clicked()
            verify(view.open)
            id = net.lyricsWait.id
            put("state.json", stateJson({ st: "playing", src: "yt", t: "Song B", a: "Artist B", idx: 1, net: true }))
            tryVerify(function () { return net.lyricsWait && net.lyricsWait.id !== id }, 3000)
            compare(message.text, "読み込み中…")
            var id2 = net.lyricsWait.id
            tryVerify(function () { return sent("lyrics\n" + id2 + "\n") }, 3000)
            // YouTube didn't answer: said, with Try again, which asks again
            put("lyrics.json", JSON.stringify({ id: id2, v: "vidB", st: "error" }))
            tryCompare(message, "text", "YouTube Music から応答がありません。", 3000)
            verify(again.visible)
            compare(again.text, "再試行")
            again.clicked()
            compare(message.text, "読み込み中…")
            var id3 = net.lyricsWait.id
            verify(id3 !== id2)
            put("lyrics.json", JSON.stringify({ id: id3, v: "vidB", st: "ok", text: "歌のない夜に\n灯りをひとつ", source: "出典: Musixmatch" }))
            tryVerify(function () { return view.found }, 3000)
            compare(findChild(view, "patchmanNetLyricsText").text, "歌のない夜に\n灯りをひとつ")
            compare(findChild(view, "patchmanNetLyricsSource").text, "出典: Musixmatch")
            // Nothing asked until Lyrics opens; closing stops the read
            verify(!p.back())
            put("state.json", stateJson({ st: "playing", src: "yt", t: "Song C", a: "Artist C", idx: 2, net: true }))
            tryCompare(net, "title", "Song C", 3000)
            wait(300)
            verify(net.lyricsWait === null, "not asked while closed")
            btn.clicked()
            verify(net.lyricsWait !== null, "asked for song C on opening")
            verify(!p.back())
            verify(net.lyricsWait === null, "closing stops the reading")
            Tr.force("zh_TW")
            compare(NetText.t("Lyrics"), "歌詞")
            compare(NetText.t("No lyrics for this song."), "這首歌曲沒有歌詞。")
            Tr.force("")
            compare(NetText.t("Lyrics"), "Lyrics")
        }

        // Made-up timed lines, netplayd format [[ms, "words"], ...]
        function timedLines(n) {
            var l = []
            for (var i = 0; i < n; i++)
                l.push([i * 1000, "Harbour line " + i + (i % 7 === 3 ? ", where the ferries turn and the lanterns keep on burning" : "")])
            return l
        }
        function openTimed(lines, extra) {
            function putState(o) { var text = stateJson(o); while (text.length < 700) text += " "; put("state.json", text) }
            // page opened before in the same test goes first
            for (var j = 0; j < leftovers.length; j++) leftovers[j].destroy()
            leftovers = []
            wait(50)
            clearCmds()
            put("lyrics.json", "")
            var o = { st: "playing", src: "yt", t: "Song A", a: "Artist A", idx: 0, pos: 0 }
            for (var k in extra) o[k] = extra[k]
            putState(o)
            var net = stateComponent.createObject(root, { dir: dir })
            var p = musicComponent.createObject(root, { net: net })
            leftovers = [p, net]
            tryCompare(net, "installed", true, 3000)
            p.showNow = true
            var view = findChild(p, "patchmanNetLyrics")
            findChild(p, "patchmanNetLyricsButton").clicked()
            var id = net.lyricsWait.id
            put("lyrics.json", JSON.stringify({ id: id, v: "vidA", st: "ok", source: "Source: Musixmatch", lines: lines,
                                                text: lines.map(function (l) { return l[1] }).join("\n") }))
            tryVerify(function () { return view.timed }, 3000)
            var npg = findChild(p, "patchmanNetNowPlaying")
            tryVerify(function () { return npg.lp === 1 }, 2000)
            var items = findAll(view, "patchmanNetLyricsLine")
            return { net: net, p: p, view: view, flick: findChild(view, "patchmanNetLyricsList"), putState: putState,
                     line: function (i) { for (var k = 0; k < items.length; k++) if (items[k].text === lines[i][1]) return items[k]; return null },
                     count: items.length }
        }
        // Sung line centred in the words' area
        function placed(t, i) {
            var it = t.line(i), c = it.mapToItem(t.flick, 0, it.height / 2).y
            return Math.abs(c - t.flick.height * 0.5) < 3
        }
        // Sung line bold, size 36, white; others plain, size 26, L3
        function sung(line) {
            var b = findChild(line, "patchmanNetLyricsLineSung"), pl = findChild(line, "patchmanNetLyricsLinePlain")
            return line.k === 1 && !!b && b.font.bold && b.font.pixelSize === 36 && String(b.color) === "#ffffff"
                && b.parent.opacity === 1 && !pl.visible
        }
        function plain(line) {
            var pl = findChild(line, "patchmanNetLyricsLinePlain")
            return line.k === 0 && !findChild(line, "patchmanNetLyricsLineSung") && pl.visible && pl.opacity === 1
                && pl.font.pixelSize === 26 && !pl.font.bold && String(pl.color) === "#646464"
        }

        // Timed lyrics: sung line follows the clock
        function test_79_timed_lyrics_follow_the_song() {
            var lines = timedLines(40)
            var t = openTimed(lines, {})
            var view = t.view, flick = t.flick
            compare(t.count, 40)
            verify(findChild(view, "patchmanNetLyricsLines").visible)
            verify(!findChild(view, "patchmanNetLyricsText").visible)
            compare(findChild(view, "patchmanNetLyricsText").text, "")
            compare(findChild(view, "patchmanNetLyricsSource").text, "Source: Musixmatch")
            // At the start: first line bold, centred; others plain
            tryCompare(view, "current", 0, 2000)
            tryVerify(function () { return sung(t.line(0)) }, 1000)
            verify(plain(t.line(1)))
            tryVerify(function () { return placed(t, 0) }, 1000)
            verify(flick.contentY < 60)
            // No reading for 2 s: clock runs on
            tryCompare(view, "current", 1, 2500)
            var grew = false, h0 = t.line(1).height
            for (var g = 0; g < 20 && !grew; g++) { wait(16); grew = t.line(1).k > 0 && t.line(1).k < 1 && t.line(1).height > h0 && t.line(1).height < 68 }
            verify(grew, "grows over a few frames")
            tryCompare(view, "current", 2, 2500)
            tryVerify(function () { return sung(t.line(2)) }, 1000)
            tryVerify(function () { return plain(t.line(1)) && plain(t.line(0)) }, 1000)
            compare(t.line(2).height, 68)
            compare(t.line(1).height, 52)
            // A reading: from it, line scrolled a little above the middle
            t.putState({ st: "playing", src: "yt", t: "Song A", a: "Artist A", idx: 0, pos: 20.0 })
            tryCompare(view, "current", 20, 3000)
            tryVerify(function () { return placed(t, 20) }, 2000)
            verify(flick.contentY > 0)
            // Paused: stays on the paused reading's line
            t.putState({ st: "paused", src: "yt", t: "Song A", a: "Artist A", idx: 0, pos: 25.5 })
            tryCompare(view, "current", 25, 3000)
            wait(1500)
            compare(view.current, 25)
            // Playing again; a flick holds the words until following resumes
            t.putState({ st: "playing", src: "yt", t: "Song A", a: "Artist A", idx: 0, pos: 26.0 })
            tryCompare(view, "running", true, 3000)
            tryVerify(function () { return placed(t, view.current) }, 2000)
            flick.flick(0, 3000)
            tryVerify(function () { return view.held }, 1000)
            tryVerify(function () { return !flick.moving }, 5000)
            var y = flick.contentY
            t.putState({ st: "playing", src: "yt", t: "Song A", a: "Artist A", idx: 0, pos: 30.0 })
            tryCompare(view, "current", 30, 3000)
            wait(500)
            compare(flick.contentY, y, "not followed while held")
            tryVerify(function () { return !view.held }, 6000)
            tryVerify(function () { return placed(t, view.current) }, 2000)
            // Before the first line's time: no line sung
            var late = timedLines(10).map(function (l) { return [l[0] + 60000, l[1]] })
            var u = openTimed(late, { pos: 3 })
            tryCompare(u.view, "current", -1, 1000)
            wait(300)
            compare(u.view.current, -1)
            verify(plain(u.line(0)))
            verify(placed(u, 0))
        }

        // Tap a line to seek there
        function test_80_timed_lyrics_tap_to_seek() {
            var lines = timedLines(40)
            var t = openTimed(lines, { pos: 0 })
            var view = t.view, flick = t.flick, net = t.net
            tryCompare(view, "current", 0, 2000)
            tryVerify(function () { return placed(t, 0) }, 2000)
            // a line shown under the one sung
            function tapLine(k) {
                var it = t.line(k), c = it.mapToItem(flick, 240, it.height / 2)
                verify(c.y > 0 && c.y < flick.height, "line " + k + " shown: " + c.y)
                mouseClick(flick, c.x, c.y)
            }
            clearCmds()
            var k = view.current + 3
            tapLine(k)
            tryVerify(function () { return sent("seek\n" + k + ".00\n") }, 3000)
            compare(view.current, k)
            verify(t.line(k).sung)
            // Reading from before the seek: not taken; the seek's own: taken
            t.putState({ st: "playing", src: "yt", t: "Song A", a: "Artist A", idx: 0, pos: 1.2 })
            wait(700)
            compare(view.current, k)
            t.putState({ st: "playing", src: "yt", t: "Song A", a: "Artist A", idx: 0, pos: k + 0.4 })
            tryCompare(view, "current", k + 1, 2500)
            // Paused: tap seeks too, line at once
            t.putState({ st: "paused", src: "yt", t: "Song A", a: "Artist A", idx: 0, pos: k + 1.5 })
            tryCompare(view, "running", false, 3000)
            tryCompare(view, "current", k + 1, 2000)
            tryVerify(function () { return placed(t, k + 1) }, 2000)
            clearCmds()
            var k2 = k + 3
            tapLine(k2)
            tryVerify(function () { return sent("seek\n" + k2 + ".00\n") }, 3000)
            compare(view.current, k2)
            wait(1200)
            compare(view.current, k2)
            // Tap above the lines (room above the first): nothing
            clearCmds()
            flick.contentY = 0
            mouseClick(flick, 240, 20)
            wait(400)
            for (var i = 0; i < 8; i++) verify(!cmd(i) || cmd(i).indexOf("seek") !== 0, "no seek")
            // Next song: asked again, no line
            t.putState({ st: "playing", src: "yt", t: "Song B", a: "Artist B", idx: 1, pos: 0 })
            tryVerify(function () { return !view.timed }, 3000)
            compare(view.current, -1)
            compare(findChild(view, "patchmanNetLyricsMessage").text, "Loading…")
            // Opened mid-song: on the sung line, placed at once
            var m = openTimed(lines, { pos: 31.5 })
            tryCompare(m.view, "current", 31, 2000)
            tryVerify(function () { return placed(m, 31) }, 1000)
        }

        // Lyrics slides the song info into a header
        function test_81_lyrics_layout_and_no_lyrics() {
            clearCmds()
            put("lyrics.json", "")
            put("state.json", stateJson({ st: "playing", src: "yt", t: "Song A", a: "Artist A", idx: 0, lyricsNow: "no" }))
            var net = stateComponent.createObject(root, { dir: dir })
            var p = musicComponent.createObject(root, { net: net })
            leftovers = [p, net]
            tryCompare(net, "installed", true, 3000)
            p.showNow = true
            var np = findChild(p, "patchmanNetNowPlaying")
            tryCompare(np, "y", 0, 2000)
            var btn = findChild(np, "patchmanNetLyricsButton"), view = findChild(np, "patchmanNetLyrics")
            // netplayd says the song has none: Sony's disabled button, opens nothing
            compare(net.lyricsNow, "no")
            verify(!btn.enable)
            btn.clicked()
            verify(!view.open)
            wait(300)
            verify(net.lyricsWait === null)
            put("state.json", stateJson({ st: "playing", src: "yt", t: "Song A", a: "Artist A", idx: 0, lyricsNow: "yes" }))
            tryVerify(function () { return btn.enable }, 3000)
            var jacket = findChild(np, "patchmanNetNowJacket"), play = findChild(np, "patchmanNetPlay")
            var headPlay = findChild(np, "patchmanNetLyricsPlay"), head = findChild(np, "patchmanNetLyricsHead")
            var seek = findChild(np, "patchmanNetNowSeekBar"), title = findChild(np, "patchmanNetNowTitle")
            var big = { x: jacket.x, y: jacket.y, w: jacket.width }
            verify(big.w >= 250, "the artwork at its size: " + big.w)
            verify(!head.visible && !view.visible)
            // Opened: in 380 ms, not at once
            btn.clicked()
            verify(view.open)
            wait(120)
            verify(np.lp > 0 && np.lp < 1, "sliding: " + np.lp)
            verify(jacket.width < big.w && jacket.width > 72, "the artwork shrinking: " + jacket.width)
            verify(head.visible && view.visible)
            tryVerify(function () { return np.lp === 1 }, 1000)
            // Header: artwork, song, play button
            compare(jacket.x, 20)
            compare(jacket.y, 16)
            compare(jacket.width, 72)
            compare(jacket.height, 72)
            compare(headPlay.x, 480 - 20 - 72)
            compare(headPlay.y, 16)
            compare(headPlay.width, 72)
            compare(findChild(head, "patchmanNetLyricsHeadTitle").text, "Song A")
            compare(findChild(head, "patchmanNetLyricsHeadArtist").text, "Artist A")
            var ht = findChild(head, "patchmanNetLyricsHeadTitle").mapToItem(np, 0, 0)
            verify(ht.x >= 20 + 72 && ht.y >= 0 && ht.y < 104, ht.x + "," + ht.y)
            // Lyrics under it, rest of Now Playing gone
            compare(view.y, 104)
            compare(view.height, np.height - 104)
            verify(!seek.visible && !title.visible)
            compare(play.opacity, 0)
            // Header play button plays and pauses
            clearCmds()
            mouseClick(headPlay, 36, 36)
            tryVerify(function () { return sent("toggle\n") }, 3000)
            // Back: the way it came
            verify(!p.back())
            verify(!view.open && p.showNow)
            wait(120)
            verify(np.lp > 0 && np.lp < 1, "sliding back: " + np.lp)
            tryVerify(function () { return np.lp === 0 }, 1000)
            compare(jacket.x, big.x)
            compare(jacket.y, big.y)
            compare(jacket.width, big.w)
            verify(seek.visible && title.visible && !head.visible && !view.visible)
            compare(play.opacity, 1)
            // Header tap goes back too
            btn.clicked()
            tryVerify(function () { return np.lp === 1 }, 1000)
            mouseClick(head, 200, 50)
            verify(!view.open)
            tryVerify(function () { return np.lp === 0 }, 1000)
            // If netplayd finds no lyrics while open, then close and disable
            btn.clicked()
            tryVerify(function () { return np.lp === 1 }, 1000)
            put("state.json", stateJson({ st: "playing", src: "yt", t: "Song A", a: "Artist A", idx: 0, lyricsNow: "no" }))
            tryCompare(view, "open", false, 3000)
            verify(!btn.enable)
            tryVerify(function () { return np.lp === 0 }, 1000)
            verify(p.showNow, "Now Playing stays")
            // Level meter and spectrum hide during the slide
            for (var d = 0; d < 2; d++) {
                var kind = d === 0 ? "meter" : "spectrum", inst = findChild(np, d === 0 ? "patchmanNetMeter" : "patchmanNetSpectrum")
                put("state.json", stateJson({ st: "playing", src: "yt", t: "Song A", a: "Artist A", idx: 0, lyricsNow: "yes", display: kind }))
                tryVerify(function () { return btn.enable && net.display === kind && inst.visible && inst.opacity === 1 }, 3000)
                btn.clicked()
                tryVerify(function () { return np.lp > 0 }, 300)
                verify(np.lp < 1)
                verify(!inst.visible, kind + " gone at once")
                tryVerify(function () { return np.lp === 1 }, 1000)
                verify(!p.back())
                wait(120)
                verify(np.lp > 0 && !inst.visible, kind + " not back during the slide")
                tryVerify(function () { return np.lp === 0 }, 1000)
                verify(inst.visible, kind + " back")
                verify(inst.opacity < 1, kind + " fading in")
                tryCompare(inst, "opacity", 1, 1000)
            }
        }

        // ================================================================================================= //
        //   Downloads

        // Fake Downloads page (offline play): single songs and whole albums
        function downloadsPage(id) {
            return JSON.stringify({ id: id, kind: "library", arg: "downloads", title: "Downloads", subtitle: "", th: "", art: "",
                sections: [
                    { title: "Waiting to download", items: [ { k: "song", t: "Song W", s: "Artist W", th: "", art: "", v: "vidW" } ] },
                    { title: "Albums", items: [ { k: "album", t: "Album K", s: "Artist K", th: "", art: "", b: "offline:MPREb_K" } ] },
                    { title: "Songs", items: [ { k: "song", t: "Song D", s: "Artist D", th: "", art: "", v: "vidD" } ] } ] })
        }
        function offlineState(extra) {
            var o = { st: "stopped", offlineV: 5, offlineN: 4, offlineMb: 31, dl: { n: 1, v: "vidW", got: 524288, len: 1048576, wait: "" } }
            for (var k in extra) o[k] = extra[k]
            var text = stateJson(o)
            while (text.length < 700) text += " "
            return text
        }
        function labels(opts) { return opts.map(function (o) { return o.label }).join(", ") }
        // Downloads of songs and albums, their page and marks
        function test_82_downloads() {
            clearCmds()
            put("offline.json", JSON.stringify({ v: 5, done: ["vidD", "vidK1", "vidK2", "vidA"], wait: ["vidW"], albums: ["MPREb_K"] }))
            put("state.json", offlineState({}))
            var net = stateComponent.createObject(root, { dir: dir })
            var p = musicComponent.createObject(root, { net: net })
            leftovers = [p, net]
            tryCompare(net, "installed", true, 3000)
            tryVerify(function () { return net.downloadState("vidD") === "done" }, 3000)
            compare(net.downloadState("vidW"), "wait")
            compare(net.downloadState("vidB"), "")
            verify(net.albumDownloaded("MPREb_K") && net.albumDownloaded("offline:MPREb_K") && !net.albumDownloaded("MPREb_C"))
            // Home: its Downloads row; song options: Download, or Remove download
            p.shown()
            var id = waitPage("home")
            put("page-" + id + ".json", homePage(id))
            tryVerify(function () { return p.page && !p.page.loading }, 4000)
            compare(p.rows[4].key, "downloads")
            var menu = findChild(p, "patchmanNetRowOptions")
            p.showOptions(0, 1)                  // Song B
            compare(labels(menu.options), "Play next, Add to queue, Add to favorites, Download")
            p.chooseOption("dl")
            tryVerify(function () { return sent("dl\n" + id + "\n0\n1\n") }, 3000)
            compare(net.downloadState("vidB"), "wait")    // (marked at once)
            p.showOptions(0, 1)
            compare(menu.options[3].label, "Cancel download")
            menu.close()
            p.showOptions(0, 0)                  // Song A: downloaded
            compare(menu.options[3].label, "Remove download")
            p.chooseOption("dl-rm")
            tryVerify(function () { return sent("dl-rm\nvidA\n") }, 3000)
            compare(net.downloadState("vidA"), "")
            // Album row: Download, the whole album
            p.showOptions(1, 0)
            compare(menu.options[3].label, "Download")
            p.chooseOption("dl")
            tryVerify(function () { return sent("dl\n" + id + "\n1\n0\n") }, 3000)
            verify(net.albumDownloaded("MPREb_C"))
            // Downloads (Home's row): what downloads, albums, songs on their own
            findChild(p, "patchmanNetLib_downloads").clicked(null)
            var did = waitPage("library")
            verify(sent("page\n" + did + "\nlibrary\ndownloads\n"))
            put("page-" + did + ".json", downloadsPage(did))
            tryVerify(function () { return p.page.id === did }, 4000)
            verify(p.offlinePage)
            compare(NetText.tm(p.page.title), "Downloads")
            compare(p.rows.length, 1 + 2 + 2 + 2)
            compare(p.rows[0].type, "dlstate")
            compare(p.rows[1].title, "Waiting to download")
            compare(p.rows[3].title, "Albums")
            var state = findChild(p, "patchmanNetDownloadsState")
            tryCompare(state, "text", "Downloading…", 2000)
            compare(findChild(p, "patchmanNetDownloadsStateLine").text, "Song W · 50%")
            // Why nothing downloads; how much is here
            put("state.json", offlineState({ dl: { n: 2, v: "vidW", got: 0, len: 0, wait: "network" } }))
            tryCompare(state, "text", "Waiting for the Internet", 3000)
            compare(findChild(p, "patchmanNetDownloadsStateLine").text, "2 songs waiting")
            put("state.json", offlineState({ dl: { n: 0, v: "", got: 0, len: 0, wait: "" } }))
            tryCompare(state, "text", "Downloaded", 3000)
            compare(findChild(p, "patchmanNetDownloadsStateLine").text, "4 songs · 31 MB")
            // Row marks: downloaded (whole), waiting (dimmed)
            var marks = findAll(findChild(p, "patchmanNetMusicList"), "patchmanNetRowSaved").filter(function (l) { return l.active })
            compare(marks.length, 3)
            compare(marks.filter(function (l) { return l.item.filled }).length, 2)
            // Downloaded album: no favourites, Remove download
            compare(labels(p.optionsOf(p.page.sections[1].items[0])), "Play next, Add to queue, Remove download")
            // Song removed: row goes at once, netplayd told
            p.showOptions(2, 0)
            p.chooseOption("dl-rm")
            tryVerify(function () { return sent("dl-rm\nvidD\n") }, 3000)
            compare(p.page.sections[2].items.length, 0)
            // List changed (offlineV): page read again in place
            put("offline.json", JSON.stringify({ v: 6, done: ["vidK1", "vidK2"], wait: ["vidW"], albums: ["MPREb_K"] }))
            put("state.json", offlineState({ offlineV: 6, offlineN: 2, dl: { n: 1, v: "vidW", got: 0, len: 0, wait: "" } }))
            var did2 = waitPage("library")
            put("page-" + did2 + ".json", downloadsPage(did2))
            tryVerify(function () { return p.page.id === did2 }, 4000)
            compare(p.pages.length, 2)
            tryVerify(function () { return !net.albumDownloaded("MPREb_C") }, 3000)   // (netplayd's list now)
            // Album opens its own page like an album: header, download row, songs
            p.openItem(1, 0)
            var aid = waitPage("browse")
            verify(sent("page\n" + aid + "\nbrowse\noffline:MPREb_K\n"))
            var songs = []
            for (var i = 1; i <= 3; i++) songs.push({ k: "song", t: "K" + i, s: "Artist K", th: "", art: "", v: "vidK" + i })
            put("page-" + aid + ".json", JSON.stringify({ id: aid, kind: "browse", arg: "offline:MPREb_K", title: "Album K", subtitle: "Artist K",
                                                         th: "", art: "", sections: [{ title: "", items: songs }] }))
            tryVerify(function () { return p.page.id === aid }, 4000)
            compare(p.rows[0].type, "top")
            compare(p.rows[1].type, "dlalbum")
            compare(p.rows.length, 2 + 3)
            verify(p.offlinePage)
            tryCompare(findChild(p, "patchmanNetAlbumDownloadText"), "text", "Downloading…", 2000)   // (2 of 3 here)
            compare(findChild(p, "patchmanNetAlbumDownloadLine").text, "2 of 3 songs")
            // Its song plays from the page (netplayd plays it from the Walkman)
            p.openItem(0, 0)
            tryVerify(function () { return sent("play\n" + aid + "\n0\n0\n") }, 3000)
            p.showNow = false
            // Remove download: asked first, then removed
            p.albumDownload()
            verify(menu.open)
            compare(labels(menu.options), "Remove download")
            p.chooseOption("dl-rm")
            tryVerify(function () { return sent("dl-rm\nMPREb_K\n") }, 3000)
            tryVerify(function () { return p.pages.length === 2 && p.page.arg === "downloads" }, 3000)
            verify(!net.albumDownloaded("MPREb_K"))
            // YouTube Music album page: Download album
            p.load("browse", "MPREb_C", "Album C")
            var cid = waitPage("browse")
            put("page-" + cid + ".json", albumPage(cid, 3))
            tryVerify(function () { return p.page.id === cid }, 4000)
            compare(p.rows[0].type, "dlalbum")
            var text = findChild(p, "patchmanNetAlbumDownloadText")
            tryCompare(text, "text", "Download album", 2000)
            compare(findChild(p, "patchmanNetAlbumDownloadLine").text, "3 songs, to listen without the Internet")
            p.albumDownload()
            tryVerify(function () { return sent("dl-page\n" + cid + "\n") }, 3000)
            verify(!menu.open)
            tryCompare(text, "text", "Downloading…", 2000)
            compare(findChild(p, "patchmanNetAlbumDownloadLine").text, "0 of 3 songs")
            compare(net.downloadState("vidC2"), "wait")
        }

        // Offline: Downloads above the no-network notice
        function test_83_downloads_without_the_network() {
            clearCmds()
            put("wifi.json", JSON.stringify({ installed: true, enabled: true, state: "on" }))
            put("offline.json", JSON.stringify({ v: 5, done: ["vidD", "vidK1", "vidK2", "vidA"], wait: [], albums: [] }))
            put("state.json", offlineState({ st: "playing", dlNow: "", dl: { n: 0, v: "", got: 0, len: 0, wait: "" } }))
            var net = stateComponent.createObject(root, { dir: dir })
            var p = musicComponent.createObject(root, { net: net })
            leftovers = [p, net]
            var cover = findChild(p, "patchmanNetNoWifi")
            cover.wifi.stateUrl = dir + "wifi.json"
            cover.wifi.interval = 200
            tryCompare(net, "installed", true, 3000)
            p.shown()
            tryVerify(function () { return cover.visible }, 3000)
            // Entry above the notice: its songs and their size
            var entry = findChild(cover, "patchmanNetNoWifiDownloads")
            verify(entry.visible)
            compare(entry.y, 0)
            tryCompare(findChild(entry, "patchmanNetDownloadsEntryCount"), "text", "4 songs · 31 MB", 3000)
            var icon = findChild(cover, "patchmanNetNoWifiIcon")
            verify(icon.y >= entry.height)
            // Now-playing bar stays uncovered, notice button above it
            var bar = findChild(p, "patchmanNetNowBar")
            verify(bar.visible)
            compare(cover.height, p.height - cover.y - bar.height)
            var button = findChild(cover, "patchmanNetNoWifiButton")
            verify(button.y + button.height <= cover.height, "the Wi-Fi button above the bar: " + (button.y + button.height) + " > " + cover.height)
            // Downloads: its page over the notice; Back: notice again
            var home = waitPage("home")
            put("page-" + home + ".json", JSON.stringify({ id: home, kind: "home", error: "no network" }))
            tryVerify(function () { return p.page && !!p.page.error }, 4000)
            entry.tapped()
            var did = waitPage("library")
            verify(sent("page\n" + did + "\nlibrary\ndownloads\n"))
            verify(!cover.visible)
            put("page-" + did + ".json", downloadsPage(did))
            tryVerify(function () { return p.page.id === did }, 4000)
            verify(!cover.visible)
            entry.tapped()                         // (already there: not again)
            verify(noNewPage("library"))
            verify(!p.back())
            compare(p.pages.length, 1)
            verify(cover.visible)
            // Wi-Fi connected but the page didn't come: Downloads above its message
            put("wifi.json", JSON.stringify({ installed: true, enabled: true, state: "connected", ssid: "x", ip: "10.0.0.2" }))
            tryVerify(function () { return !cover.visible }, 3000)
            tryVerify(function () { return p.page && p.page.loading }, 3000)     // (read again: connectedAgain)
            tryVerify(function () {
                var nid = newPage("home")
                if (nid) put("page-" + nid + ".json", JSON.stringify({ id: nid, kind: "home", error: "timed out" }))
                return p.page && !p.page.loading && !!p.page.error
            }, 5000)
            var onError = findChild(p, "patchmanNetDownloadsOnError")
            verify(onError.visible)
            var status = findChild(p, "patchmanNetMusicStatus")
            verify(onError.y + onError.height <= status.y)
            compare(findChild(onError, "patchmanNetDownloadsEntryCount").text, "4 songs · 31 MB")
            onError.tapped()
            var did2 = waitPage("library")
            put("page-" + did2 + ".json", downloadsPage(did2))
            tryVerify(function () { return p.page.id === did2 }, 4000)
            verify(!onError.visible)
            // Now Playing Options: Download the song playing, then Cancel download
            p.showNow = true
            p.showPlayerOptions()
            var menu = findChild(p, "patchmanNetPlayerOptions")
            verify(menu.open)
            compare(labels(menu.options), "Sound settings, Change Playback Screen, Download, Settings")
            menu.chosen("dl-now")
            tryVerify(function () { return sent("dl-now\n") }, 3000)
            compare(net.downloadNowState, "wait")
            menu.close()
            p.showPlayerOptions()
            compare(menu.options[2].label, "Cancel download")
            menu.chosen("dl-rm-now")
            tryVerify(function () { return sent("dl-now\nrm\n") }, 3000)
            menu.close()
            // Not YouTube's (DLNA): none
            put("state.json", offlineState({ st: "playing", src: "url", dlNow: "-" }))
            tryVerify(function () { return net.downloadNowState === "-" }, 4000)
            p.showPlayerOptions()
            compare(labels(menu.options), "Sound settings, Change Playback Screen, Settings")
            menu.close()
            // Offline, Up next's Autoplay is greyed and off
            put("state.json", offlineState({ st: "playing", src: "yt", dlNow: "", net: false }))
            tryVerify(function () { return !net.online }, 4000)
            findChild(p, "patchmanNetUpNext").clicked()
            verify(findChild(p, "patchmanNetQueue").open)
            var auto = findChild(p, "patchmanNetAutoplay")
            verify(!auto.enabled)
            verify(!auto.checked)
            compare(auto.description, "Off without the Internet")
            auto.clicked()
            wait(300)
            verify(net.autoplay, "the choice is kept")
            verify(!sent("autoplay\noff\n") && !sent("autoplay\non\n"))
            put("state.json", offlineState({ st: "playing", src: "yt", dlNow: "", net: true }))
            tryVerify(function () { return auto.enabled }, 4000)
            verify(auto.checked)
            compare(auto.description, "Similar songs play when\nthe queue ends")
        }

        // Slower reads while paused, stopped or dark; nothing placed on a dark screen
        function test_84_quiet_in_the_dark() {
            put("state.json", stateJson({ st: "playing", src: "yt", t: "Song A", owner: "net", net: true }))
            var h = homeComponent.createObject(root, { uiDir: Qt.resolvedUrl("net/"), diagUrl: dir + "net-diag.txt" })
            leftovers = [h]
            var net = h.netState
            net.dir = dir
            net.poll()
            tryCompare(net, "playing", true, 3000)
            compare(net.interval, 500)
            net.screenLit = false
            compare(net.interval, 1000)
            net.screenLit = true
            put("state.json", stateJson({ st: "paused", src: "yt", t: "Song A", owner: "net", net: true }))
            tryCompare(net, "st", "paused", 3000)
            compare(net.interval, 1000)
        }

        // Lyrics on a dark screen: next song's asked only once it is lit
        function test_85_lyrics_unseen() {
            var lines = [[0, "One"], [400, "Two"], [800, "Three"], [900000, "Four"]]
            put("state.json", stateJson({ st: "playing", src: "yt", t: "Song A", a: "Artist A", idx: 0, pos: 0, net: true }))
            var net = stateComponent.createObject(root, { dir: dir })
            var p = musicComponent.createObject(root, { net: net })
            leftovers = [p, net]
            tryCompare(net, "installed", true, 3000)
            p.showNow = true
            var view = findChild(p, "patchmanNetLyrics")
            findChild(p, "patchmanNetLyricsButton").clicked()
            var id = net.lyricsWait.id
            put("lyrics.json", JSON.stringify({ id: id, v: "vidA", st: "ok", source: "", lines: lines, text: "One" }))
            tryVerify(function () { return view.timed && view.running }, 3000)
            compare(net.lyricsSerial, 1)
            view.screenLit = false
            verify(!view.running)
            put("state.json", stateJson({ st: "playing", src: "yt", t: "Song B", a: "Artist A", idx: 1, pos: 0, net: true }))
            tryCompare(net, "title", "Song B", 3000)
            wait(100)
            compare(net.lyricsSerial, 1)
            view.screenLit = true
            compare(net.lyricsSerial, 2)
        }
    }
}
