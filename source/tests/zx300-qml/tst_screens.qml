import QtQuick 2.3
import QtTest 1.0

// Loads each ZX300-patched list screen (written by prepare-screens.py, with
// stand-ins for Sony's C++ components) and checks that its search bar finds
// the screen's list and title, filters the screen's rows, and opens a result
// through the screen's own touchListAt signal.
Item {
    id: root
    width: 480
    height: 800
    property var controller: ({screenID: ""})
    property var screenController: ({properties: ({})})
    property var viewstyle: ({
        textsize: {LL: 36, L: 26, M: 24, S: 22, SS: 20, SSS: 18},
        textcolor: {L1: "#ffffff", L2: "#989898", L3: "#666666", D1: "#212121", Y1: "#c0a565"},
        bgcolor: {L1: "#ffffff", D1: "#000000", V1: "#000000"},
        empty_string: "", font_family: ""})
    // r41: Sony's controller of the Settings screen: Sony tells it it is available (shown) and not
    QtObject {
        id: settingsController
        property string screenID: "SettingTop"
        signal available()
        signal unavailable()
    }

    ListModel {
        id: rowsModel
        ListElement { NameQstringRole: "Blue Train"; AdditionalTextQstringRole: "John Coltrane"; IsExistContentsCacheRole: true; MainCoverArtRole: "1"; SubCoverArtRole1: ""; SubCoverArtRole2: ""; ContentsNumUint32Role: 6; FileMetaInformationRole: ""; IsHighResolutionRole: false; CodecUint32Role: "FLAC"; TrackDurationUint32Role: "10:43"; MainCoverArtArtistRole: "1" }
        ListElement { NameQstringRole: "Kind of Blue"; AdditionalTextQstringRole: "Miles Davis"; IsExistContentsCacheRole: true; MainCoverArtRole: "2"; SubCoverArtRole1: ""; SubCoverArtRole2: ""; ContentsNumUint32Role: 5; FileMetaInformationRole: ""; IsHighResolutionRole: true; CodecUint32Role: "FLAC"; TrackDurationUint32Role: "9:22"; MainCoverArtArtistRole: "2" }
        ListElement { NameQstringRole: "ブルー"; AdditionalTextQstringRole: ""; IsExistContentsCacheRole: true; MainCoverArtRole: "3"; SubCoverArtRole1: ""; SubCoverArtRole2: ""; ContentsNumUint32Role: 1; FileMetaInformationRole: ""; IsHighResolutionRole: false; CodecUint32Role: "MP3"; TrackDurationUint32Role: "3:01"; MainCoverArtArtistRole: "3" }
    }
    Loader { id: screenLoader; anchors.fill: parent }

    TestCase {
        name: "ZX300Screens"
        when: windowShown
        SignalSpy { id: touches; signalName: "touchListAt" }

        function load(file, screenId, title) {
            root.controller = {screenID: screenId}
            screenLoader.source = ""
            screenLoader.source = "framework/" + file
            compare(screenLoader.status, Loader.Ready, file + " loads")
            var screen = screenLoader.item
            screen.title = title
            screen.list = rowsModel
            screen.state = "DataExists"
            touches.target = screen
            touches.clear()
            var s = null
            tryVerify(function () { s = findChild(screen, "patchmanListSearch"); return s !== null }, 3000, file + " loads the search bar")
            s.serviceEnabled = false        // no listsearch helper here: the screen's rows (tst_listsearch covers the helper)
            return s
        }
        function check(file, screenId, title) {
            var s = load(file, screenId, title)
            verify(s.ready, file + ": enabled for " + screenId)
            verify(s.listView !== null && s.listView.model === rowsModel, file + ": found the list")
            verify(s.titleLabel !== null && s.titleLabel.text === title, file + ": found the title")
            verify(findChild(s, "patchmanSearchBar").visible, file + ": bar visible")
            s.setQuery("blue")
            tryCompare(s, "scanning", false, 3000)
            var list = findChild(s, "patchmanSearchResultList")
            compare(list.count, 2, file + ": two matches")
            // Row items are created on the next frame; tap once the second exists.
            tryVerify(function () { return list.itemAt(100, 85 + 40) !== null }, 2000)
            mouseClick(list, 100, 85 + 40)
            compare(touches.count, 1)
            compare(touches.signalArguments[0][0], 1)
            compare(touches.signalArguments[0][1], "Kind of Blue")
            s.setQuery("ぶるー")
            tryCompare(s, "scanning", false, 3000)
            compare(list.count, 1, file + ": kana match")
        }

        function test_album_list() { check("AlbumList.qml", "AlbumList", "Albums") }
        function test_artist_list() { check("Artists.qml", "ArtistList", "Artists") }
        function test_folder_list() { check("FolderListView.qml", "SecondLayerFolderList", "MUSIC") }
        function test_all_songs() { check("AllTrackView.qml", "AllTrackList", "All Songs") }
        function test_album_track_list_has_no_bar() {
            // AllTrackView is the only track list with the bar; album track lists use TrackView itself.
            root.controller = {screenID: "AlbumTrackList"}
            screenLoader.source = ""
            screenLoader.source = "framework/TrackView.qml"
            compare(screenLoader.status, Loader.Ready)
            compare(findChild(screenLoader.item, "patchmanListSearch"), null)
        }
        function test_folder_list_bar_hidden_on_other_screen_ids() {
            var s = load("FolderListView.qml", "StorageTopList", "Storage")
            verify(!s.ready)
            verify(!findChild(s, "patchmanSearchBar").visible)
        }

        // r41: Patchman's pages in Settings open and close with Sony's transition between its Settings
        // screens. The patched Settings screen (0x649c14) and Sony's own TransitFaderAnimation (0x613474)
        // come from the player: open, Settings fades out over 100 ms with OutCirc, the page held at 0,
        // then the page whole; Back (Sony's back key, or the page's own Back), the page fades out the
        // same way over Settings held black, then Settings is shown and its blind fades the list in, as
        // when Sony shows Settings again
        function walk(item, test) {
            if (!item) return null
            if (test(item)) return item
            var k = item.children || []
            for (var i = 0; i < k.length; i++) { var r = walk(k[i], test); if (r) return r }
            return null
        }
        function loaderOf(s, file) {
            return walk(s, function (c) { return c.sourceComponent !== undefined && String(c.source).indexOf(file) >= 0 })
        }
        // r41: Settings > Function Settings > USB DAC Settings (0x67aa94, patched from the player):
        // Patchman's Direct Mode row (ui/usbdac/UsbDacSettingRow.qml) under Sony's charge row; greyed
        // here, where there is no llusbdac.
        function test_usb_dac_settings_direct_mode() {
            screenLoader.source = ""
            screenLoader.source = "framework/UsbDacSetting.qml"
            compare(screenLoader.status, Loader.Ready, "UsbDacSetting.qml loads")
            var s = screenLoader.item
            var row = null
            tryVerify(function () { row = findChild(s, "patchmanUsbDacDirectMode"); return row !== null }, 3000, "Direct Mode row loads")
            var charge = walk(s, function (c) { return c.title === "200044" })
            verify(charge !== null, "Sony's charge row")
            var p = row.mapToItem(s, 0, 0), q = charge.mapToItem(s, 0, 0)
            compare(q.y, 88, "Sony's row under the title")
            compare(p.y, q.y + charge.height, "Direct Mode under Sony's row")
            compare(row.title, "Direct Mode")
            wait(300)
            compare(row.available, false)
            compare(row.enabled, false)
            compare(row.checked, false)
            screenLoader.source = ""
        }
        // r41: Sony's standard player screen (0x634b92, v1.5.1's edit and the ZX300's): on the ZX300 it
        // is 552 px tall above the playback controls (measured on the player: y 66 to 618); the cover
        // gives way so the time bar, title and artist end 6 px above them, and stays 400 where it fits.
        function test_player_screen_cover_gives_way() {
            root.controller = settingsController       // (Sony's controller: available, unavailable)
            screenLoader.source = ""
            screenLoader.source = "framework/MusicPlayerDefault.qml"
            compare(screenLoader.status, Loader.Ready, "MusicPlayerDefault.qml loads")
            var s = screenLoader.item
            var meta = walk(s, function (c) { return c.compactMetadata !== undefined })
            var cover = walk(s, function (c) { return c.contents_id !== undefined })
            verify(meta && cover)
            verify(meta.compactMetadata, "v1.5.1's compact metadata")
            s.height = 552
            compare(cover.width, 372)
            compare(cover.height, 372)
            var top = cover.mapToItem(s, 0, 0).y
            compare(top, 8)
            compare(meta.mapToItem(s, 0, 0).y, top + 372, "the metadata under the cover")
            compare(meta.mapToItem(s, 0, 0).y + meta.height - 17, 552 - 6, "the artist line ends 6 px above the controls")
            s.height = 800
            compare(cover.width, 400, "room enough: 400")
            s.height = 300
            compare(cover.width, 300, "never under 300")
            screenLoader.source = ""
            root.controller = {screenID: ""}
        }
        function loadSettings() {
            root.controller = settingsController
            screenLoader.source = ""
            screenLoader.source = "framework/SettingTop.qml"
            compare(screenLoader.status, Loader.Ready, "SettingTop.qml loads")
            var s = screenLoader.item
            s.width = 480
            s.height = 692
            settingsController.available()        // (Sony: Settings shown, its list fades in)
            tryVerify(function () { return findChild(s, "patchmanSettingsFade") !== null }, 3000, "PanelFade loads")
            return s
        }
        // the fade Sony's component runs (its same-window one: held at 0, then the fade out)
        function running(fader) {
            var r = fader.resources
            for (var i = 0; i < r.length; i++)
                if (r[i].running === true && r[i].animations !== undefined) return r[i].animations[1]
            return null
        }
        // Settings' blind (Sony's: a full-size Rectangle after its list, above it)
        function blindOf(s) {
            var k = s.children, n = 0
            for (var i = 0; i < k.length; i++) {
                if (k[i].objectName === "patchmanSettingsCover" || k[i].color === undefined || k[i].width !== s.width) continue
                if (++n === 2) return k[i]          // (the first is Settings' background)
            }
            return null
        }
        // the page opened by `row`: Sony's component as FrameWork runs it for Settings screens
        function opens(s, row, file) {
            var fade = findChild(s, "patchmanSettingsFade"), l = loaderOf(s, file)
            verify(l !== null, file)
            verify(!l.active)
            var t0 = Date.now(), samples = []
            row.clicked()
            verify(l.active && l.item !== null, file + " opens")
            verify(fade.moving && !fade.closing)
            verify(fade.fader !== null, "Sony's TransitFaderAnimation")
            compare(fade.fader.durationOfFade, 100)
            compare(fade.fader.effect, "fade")
            verify(fade.fader.isSameWindow)
            verify(fade.fader.beforeScreen === s && fade.fader.afterScreen === l.item)
            compare(l.item.opacity, 0, "the page held at 0")
            var a = running(fade.fader)
            verify(a.target === s, "Settings fades out")
            compare(a.duration, 100)
            compare(a.easing.type, Easing.OutCirc)
            tryVerify(function () { samples.push(s.opacity); return !fade.moving }, 1000)
            var took = Date.now() - t0
            verify(took >= 60 && took < 600, file + ": open after " + took + " ms")
            verify(samples.filter(function (o) { return o > 0 && o < 1 }).length > 0, file + ": Settings fades out")
            compare(s.opacity, 1)
            compare(l.item.opacity, 1)
            verify(l.item.visible)
            return l
        }
        // `back` closes the page: it fades out over Settings held black; then Settings and its blind
        function closes(s, l, back) {
            var fade = findChild(s, "patchmanSettingsFade"), cover = findChild(s, "patchmanSettingsCover")
            var blind = blindOf(s), page = l.item
            verify(blind !== null)
            compare(blind.opacity, 0)
            var t0 = Date.now(), mid = false
            back()
            verify(fade.moving && fade.closing)
            verify(l.active, "the page fades out first")
            verify(fade.fader.beforeScreen === page)
            var a = running(fade.fader)
            verify(a.target === page, "the page fades out")
            compare(a.duration, 100)
            compare(a.easing.type, Easing.OutCirc)
            compare(page.opacity, 1)
            compare(s.opacity, 1)
            // Settings held black: the cover over Settings' own parts (its title at z 11), under the page
            verify(cover.visible && cover.parent === s)
            compare(cover.opacity, 1)
            verify(cover.z > 11 && cover.z < l.z)
            verify(s.closePeqPanel(), "Back again meanwhile: taken")
            verify(fade.closing && l.active)
            tryVerify(function () { if (page && page.opacity > 0 && page.opacity < 1) mid = true; return !fade.moving }, 1000)
            var took = Date.now() - t0
            verify(mid, "the page fades out")
            verify(took >= 60 && took < 600, "close after " + took + " ms")
            verify(!l.active)
            verify(!cover.visible)
            compare(s.opacity, 1)
            // Settings shown again: its blind from black, Sony's FadeIn (200 ms OutCubic)
            compare(fade.blind.state, "FadeIn")
            var t1 = Date.now()
            verify(blind.opacity > 0, "the list fades in")
            tryCompare(blind, "opacity", 0, 1000)
            verify(Date.now() - t1 >= 80, "Sony's blind fade-in")
            verify(!s.closePeqPanel(), "nothing left: Sony's Back goes on")
        }
        // Nextman Lite: the quick bar's Bluetooth button is hidden (Bluetooth and NFC are switched off by
        // Patchman's hook in the player, native/apphook.cpp).
        function test_settings_has_no_quick_bluetooth_button() {
            var s = loadSettings()
            s.blueToothIconVisible = true
            var bar = walk(s, function (c) { return c !== s && c.hasOwnProperty("remoteControlIconVisible") && c.hasOwnProperty("blueToothIconVisible") })
            verify(bar !== null, "Sony's quick bar")
            verify(!bar.blueToothIconVisible, "no quick Bluetooth button")
        }
        // Nextman Lite: Home's function icons never show the Bluetooth Receiver icon; the others stay.
        function test_home_has_no_bluetooth_receiver_icon() {
            var c = Qt.createComponent("framework/FunctionIconArea.qml")
            compare(c.status, Component.Ready, "FunctionIconArea.qml loads")
            var a = c.createObject(root, {
                function_icon_info: {function_icon_width: 104, function_icon_space: 10, function_icon_area_margin: 0,
                                     dac_icon_normal: "dac", dac_icon_pressed: "dac-p",
                                     bt_receiver_icon_normal: "btrx", bt_receiver_icon_pressed: "btrx-p"},
                isAvailableDACMode: true, is_available_bt_receiver: true})
            var dac = walk(a, function (i) { return i.iconPath === "dac" })
            var btrx = walk(a, function (i) { return i.iconPath === "btrx" })
            verify(dac !== null && btrx !== null)
            verify(dac.visible, "USB DAC icon shown")
            verify(!btrx.visible, "Bluetooth Receiver icon hidden")
            a.destroy()
        }
        // Nextman Lite: the sound pages' five dots (equalizer, DSEE HX's slot showing DC Phase
        // Linearizer, DC Phase Linearizer's own slot, Dynamic Normalizer, Vinyl) are four; other counts stay.
        function test_sound_page_dots_are_four() {
            var c = Qt.createComponent("framework/PageIndicator.qml")
            compare(c.status, Component.Ready, "PageIndicator.qml loads")
            function focusOf(d) {
                var r = walk(d, function (i) { return i.hasOwnProperty("model") && i.hasOwnProperty("count") })
                var f = -1
                for (var i = 0; i < r.count; i++) if (String(r.itemAt(i).source).indexOf("focus") >= 0) f = i
                return [r.count, f]
            }
            var expect = [[0, 0], [1, 1], [3, 2], [4, 3]]
            for (var k = 0; k < expect.length; k++) {
                var d = c.createObject(root, {properties: {mark_count: 5, now_index: expect[k][0], preview: true, objectName: "dots"}})
                compare(focusOf(d), [4, expect[k][1]], "Sony's page " + expect[k][0])
                d.destroy()
            }
            d = c.createObject(root, {properties: {mark_count: 3, now_index: 2, preview: true, objectName: "dots"}})
            compare(focusOf(d), [3, 2], "other counts as Sony's")
            d.destroy()
        }
        function test_settings_pages_use_sony_transition() {
            var s = loadSettings()
            var blind = blindOf(s)
            tryCompare(blind, "opacity", 0, 1000)
            function row(title) { return walk(s, function (c) { return c.title === title && typeof c.clicked === "function" }) }
            // Sorting Options: Sony's back key (closePeqPanel)
            var l = opens(s, row("Sorting Options"), "SortingOptions.qml")
            closes(s, l, function () { verify(s.closePeqPanel()) })
            // Parametric EQ: the page's own Back
            l = opens(s, row("Parametric EQ"), "PeqPanel.qml")
            closes(s, l, function () { l.item.closed() })
            // Nextman Lite: no Wi-Fi page, and Sony's Bluetooth category (its Bluetooth rows and the NFC
            // switch, title 230000) is there but hidden
            wait(200)
            compare(findChild(s, "patchmanWifiRow"), null)
            var bt = walk(s, function (c) { return c.title === "230000" })
            verify(bt !== null, "Sony's Bluetooth category")
            verify(!bt.visible, "hidden")
            // Sony leaving Settings while a page opens: at once whole, Sony's own handler closes it
            var fade = findChild(s, "patchmanSettingsFade")
            l = loaderOf(s, "SortingOptions.qml")
            row("Sorting Options").clicked()
            verify(fade.moving)
            settingsController.unavailable()
            verify(!fade.moving)
            compare(s.opacity, 1)
            verify(!l.active)
            compare(fade.blind.state, "Invisible")    // (Sony's: it fades in when Sony shows Settings)
            settingsController.available()
            tryCompare(blind, "opacity", 0, 1000)
            // without PanelFade.qml: at once, as before
            loaderOf(s, "PanelFade.qml").source = ""
            row("Parametric EQ").clicked()
            l = loaderOf(s, "PeqPanel.qml")
            verify(l.active)
            compare(l.item.opacity, 1)
            compare(s.opacity, 1)
            verify(s.closePeqPanel())
            verify(!l.active)
            screenLoader.source = ""
            root.controller = {screenID: ""}
        }

    }
}
