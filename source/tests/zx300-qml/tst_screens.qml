import QtQuick 2.3
import QtTest 1.0
import "i18n/Tr.js" as Tr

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

    // r42: Home's library grid (0x5f7d91, patched from the player) and the network tiles
    // (ui/net/LibraryTiles.qml). Sony's C++ list stands in as a ListModel with Sony's count() that
    // moves its rows on Sony's iconMove, as Sony's LibraryTopViewModel does (OnIconListMove); the
    // grid sits in a stand-in for Home's Contents.qml (openNetPanel, iconListInitialize).
    Component {
        id: homeModel
        ListModel { function count() { return rowCount() } }
    }
    Item {
        id: homeScreen
        z: 100
        width: 480
        height: 400
        property string opened: ""
        signal iconListInitialize()
        function openNetPanel(k) { opened = k }
    }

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
        function test_bt_receiver_screen() {
            root.controller = {screenID: "BtReceiver"}
            screenLoader.source = ""
            screenLoader.source = "framework/BtReceiver.qml"
            compare(screenLoader.status, Loader.Ready, "receiver screen loads")
            var screen = screenLoader.item
            screen.height = 692
            screen.state_type = 3
            screen.connected_device_name = "Pixel 9"
            screen.connection_codec_name = "LDAC"
            screen.main_button_title = "Disconnect"
            var panel = null
            tryVerify(function () { panel = findChild(screen, "patchmanBtReceiverPanel"); return panel !== null }, 3000, "panel loaded")
            verify(panel.titleArea !== null && panel.mainButton !== null && panel.mainImage !== null && panel.deviceLabel !== null, "found Sony's items")
            compare(panel.deviceLabel.text, "Pixel 9")
            verify(!panel.shown)
            panel.applyState({version: 1, avrcp: 2, play: 1, length: 1000, position: 0, volume: -1, track: 1,
                              title: "Song", artist: "Artist", album: "Album"})
            verify(panel.shown)
            compare(panel.mainButton.anchors.bottomMargin, panel.lowerHeight + 14)
            compare(panel.deviceLabel.anchors.topMargin, 8)
            verify(panel.deviceLabel.y + panel.deviceLabel.height <= panel.mainButton.y, "Sony's content in the upper half")
            compare(findChild(panel, "patchmanBtReceiverTitle").text, "Song")
            // While a phone is connected Sony hides its button: the picture
            // takes that room (up to its own size) and stays above the divider.
            var withButton = panel.imageRoom
            screen.main_button_title = ""
            compare(panel.imageRoom, withButton + 92)
            compare(panel.mainImage.height, panel.imageHeight)
            if (panel.mainImage.implicitHeight > 0) compare(panel.imageHeight, Math.min(panel.mainImage.implicitHeight, panel.imageRoom))
            verify(panel.deviceLabel.y + panel.deviceLabel.height <= panel.middle, "name above the divider")
            verify(panel.middle - (panel.deviceLabel.y + panel.deviceLabel.height) <= 40, "no large gap under the name")
            screen.main_button_title = "Disconnect"
            screen.state_type = 1
            compare(panel.mainButton.anchors.bottomMargin, 14)
            compare(panel.deviceLabel.anchors.topMargin, 40)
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
        function test_settings_pages_use_sony_transition() {
            var s = loadSettings()
            var blind = blindOf(s)
            tryCompare(blind, "opacity", 0, 1000)
            function row(title) { return walk(s, function (c) { return c.title === title && typeof c.clicked === "function" }) }
            // Sorting Options: Sony's back key (closePeqPanel)
            var l = opens(s, row("Sorting Options"), "SortingOptions.qml")
            closes(s, l, function () { verify(s.closePeqPanel()) })
            // Parametric EQ: its closed signal (v1.5.1's; r45's page has no Back button of its own)
            l = opens(s, row("Parametric EQ"), "PeqPanel.qml")
            closes(s, l, function () { l.item.closed() })
            // Wi-Fi (ui/wifi/WifiRows.qml): Sony's back key, after the page's own layers
            var wifiRow = null
            tryVerify(function () { wifiRow = findChild(s, "patchmanWifiRow"); return wifiRow !== null }, 3000)
            l = opens(s, wifiRow, "WifiPanel.qml")
            closes(s, l, function () { verify(s.closePeqPanel()) })
            // r45: Cassette Screen (ui/cassette/CassetteRow.qml, in v1.5.1's checkbox's place): Sony's
            // back key closes a format's choices first, then the page
            var cassetteRow = null
            tryVerify(function () { cassetteRow = findChild(s, "patchmanCassetteRow"); return cassetteRow !== null }, 3000)
            verify(walk(s, function (c) { return c.title === "Cassette Screen" && typeof c.checked === "boolean" }) === null,
                   "v1.5.1's checkbox is gone")
            l = opens(s, cassetteRow, "CassettePanel.qml")
            l.item.choosing = "dsd"
            verify(s.closePeqPanel())
            verify(l.active)
            compare(l.item.choosing, "")
            closes(s, l, function () { verify(s.closePeqPanel()) })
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

        // r45 (owner's request): Parametric EQ and Sorting Options laid out as Sony's list screens
        // (ui/PeqPanel.qml, ui/SortingOptions.qml): Sony's title, setting row, category and radio rows,
        // the edge glow, no Back button of their own (Sony's Back key: closePeqPanel); v1.5.1's requests
        // and files, as before
        function statePut(name, text) {
            var x = new XMLHttpRequest()
            x.open("PUT", Qt.resolvedUrl("state/" + name))
            x.send(text)
            wait(30)
        }
        function stateGot(name) {
            var x = new XMLHttpRequest(), done = false, text = ""
            x.onreadystatechange = function () { if (x.readyState === XMLHttpRequest.DONE) { text = x.responseText; done = true } }
            x.open("GET", Qt.resolvedUrl("state/" + name) + "?r=" + Date.now())
            x.send()
            tryVerify(function () { return done }, 2000)
            return text
        }
        function all(item, name) {
            var found = []
            walk(item, function (c) { if (c.objectName === name) found.push(c); return false })
            return found
        }
        function texts(item) {
            var found = []
            walk(item, function (c) { if (typeof c.text === "string" && c.visible) found.push(c.text); return false })
            return found
        }
        // the backend's answer to the page's request now in ui-command (`command` as the page wrote it)
        function answer(p, command, state) {
            var id = p.pendingId
            tryVerify(function () { return stateGot("ui-command") === id + "\n" + command }, 2000, "the request: " + command)
            state.requestId = id
            statePut("ui-state.json", JSON.stringify(state))
            tryCompare(p, "busy", false, 3000)
        }
        function test_settings_peq_and_sorting_sony_style() {
            var s = loadSettings()
            tryCompare(blindOf(s), "opacity", 0, 1000)
            function row(title) { return walk(s, function (c) { return c.title === title && typeof c.clicked === "function" }) }

            // Parametric EQ: Sony's parts
            var l = opens(s, row("Parametric EQ"), "PeqPanel.qml")
            var p = l.item
            compare(p.objectName, "patchmanPeqPanel")
            compare(findChild(p, "patchmanPeqTitle").titleText, "Parametric EQ")
            var sw = findChild(p, "patchmanPeqSwitch")
            compare(sw.title, "Parametric EQ")
            compare(typeof sw.checked, "boolean", "Sony's setting row with its switch")
            compare(findChild(p, "patchmanPeqCategory").text, "Load profile (.txt)")
            compare(findChild(p, "patchmanListEdges").list, findChild(p, "patchmanPeqList"), "Sony's edge glow")
            compare(texts(p).indexOf("Back"), -1, "no Back button of its own")
            compare(texts(p).indexOf("PEQ On"), -1)
            // (its first request, to the Walkman's runtime folder, cannot be written here)
            tryCompare(p, "busy", false, 7000)
            // v1.5.1's protocol: the request in ui-command, the backend's answer in ui-state.json
            p.runtimeUrl = Qt.resolvedUrl("state/")
            p.request("refresh", "")
            compare(findChild(p, "patchmanPeqMessage").text, "Applying...")
            answer(p, "refresh\n", {ok: true, enabled: false, backendReady: true, selected: "Harman.txt", profiles: ["Harman.txt", "Flat.txt"]})
            var rows = all(p, "patchmanPeqProfile")
            compare(rows.length, 2)
            compare(rows[0].title, "Harman.txt")
            verify(rows[0].radio && rows[0].chosen && !rows[1].chosen, "Sony's radio dot on the chosen profile")
            compare(findChild(rows[0], "choiceRowRadio").source.toString(), "qrc:/btn_radio_on_normal_88.png")
            compare(findChild(rows[1], "choiceRowRadio").source.toString(), "qrc:/btn_radio_off_normal_88.png")
            verify(!sw.checked && sw.enabled)
            compare(sw.description, "Harman.txt", "the profile chosen last, under the switch")
            verify(!findChild(p, "patchmanPeqEmpty").visible)
            compare(findChild(p, "patchmanPeqMessage").text, "Tap a profile to load and enable it.")
            // a profile tapped: loaded and on; the rows wait meanwhile, not dimmed
            rows[1].tapped()
            verify(p.busy && !rows[0].enabled)
            compare(rows[0].opacity, 1)
            rows[0].tapped()        // (one request at a time)
            answer(p, "load\nFlat.txt\n", {ok: true, enabled: true, backendReady: true, selected: "Flat.txt", profiles: ["Harman.txt", "Flat.txt"]})
            verify(rows[1].chosen && !rows[0].chosen)
            verify(sw.checked)
            compare(sw.description, "Flat.txt")
            // the switch: off, then on again with the profile chosen last
            sw.clicked()
            answer(p, "off\n", {ok: true, enabled: false, backendReady: true, selected: "Flat.txt", profiles: ["Harman.txt", "Flat.txt"]})
            verify(!sw.checked)
            sw.clicked()
            answer(p, "load\nFlat.txt\n", {ok: true, enabled: true, backendReady: true, selected: "Flat.txt", profiles: ["Harman.txt", "Flat.txt"]})
            verify(sw.checked)
            // the backend not running: the switch and the profiles dimmed, Refresh still there
            findChild(p, "patchmanPeqRefresh").tapped()
            answer(p, "refresh\n", {ok: true, enabled: false, backendReady: false, selected: "", profiles: []})
            verify(!sw.enabled)
            compare(sw.description, "No profile selected")
            verify(findChild(p, "patchmanPeqEmpty").visible)
            compare(findChild(p, "patchmanPeqMessage").text, "PEQ backend unavailable. Check the PEQ log.")
            verify(findChild(p, "patchmanPeqRefresh").enabled)
            compare(findChild(p, "patchmanPeqRefresh").opacity, 1)
            // Sony's Back key
            closes(s, l, function () { verify(s.closePeqPanel()) })

            // Sorting Options, in Japanese
            Tr.force("ja")
            l = opens(s, row("Sorting Options"), "SortingOptions.qml")
            p = l.item
            compare(findChild(p, "patchmanSortingTitle").titleText, "並べ替え")
            compare(findChild(p, "patchmanSortingCategory").text, "アーティスト内のアルバム")
            compare(findChild(p, "patchmanListEdges").list, findChild(p, "patchmanSortingList"))
            compare(texts(p).indexOf("戻る"), -1, "no Back button of its own")
            tryCompare(p, "ready", true, 4000)
            p.preferenceUrl = Qt.resolvedUrl("state/album-sort.txt")
            statePut("album-sort.txt", "az\n")
            p.load()
            tryCompare(p, "selected", "az", 2000)
            var choices = [findChild(p, "sortChoice0"), findChild(p, "sortChoice1"), findChild(p, "sortChoice2"), findChild(p, "sortChoice3")]
            compare(choices.map(function (c) { return c.title }).join("|"), "新しい順|古い順|A–Z|Z–A")
            verify(choices[2].chosen && !choices[0].chosen && choices[2].radio)
            compare(findChild(p, "patchmanSortingMessage").text, "年のないアルバムは年順の最後に表示されます。")
            choices[1].tapped()
            verify(p.saving && !choices[0].enabled)
            compare(choices[0].opacity, 1)
            verify(s.closePeqPanel())
            verify(l.active, "Back waits while a choice is saved (v1.5.1's)")
            tryCompare(p, "saving", false, 3000)
            verify(choices[1].chosen && !choices[2].chosen)
            compare(stateGot("album-sort.txt"), "oldest\n")
            compare(findChild(p, "patchmanSortingMessage").text, "保存しました。アーティストを開くとこの順番で表示されます。")
            Tr.force("")
            closes(s, l, function () { verify(s.closePeqPanel()) })
            screenLoader.source = ""
            root.controller = {screenID: ""}
        }

        // ---- r42: Home's tiles move, the network tiles too ------------------------------------
        SignalSpy { id: homeTouches; signalName: "touchAt" }
        SignalSpy { id: homeMoves; signalName: "iconMove" }
        SignalSpy { id: homeMoveEnds; signalName: "iconMoveEnd" }
        function homePut(text) {
            var x = new XMLHttpRequest()
            x.open("PUT", Qt.resolvedUrl("state/home-tiles.json"))
            x.send(text)
            wait(50)
        }
        function homeSaved() {
            var x = new XMLHttpRequest(), done = false, text = ""
            x.onreadystatechange = function () { if (x.readyState === XMLHttpRequest.DONE) { text = x.responseText; done = true } }
            x.open("GET", Qt.resolvedUrl("state/home-tiles.json") + "?r=" + Date.now())
            x.send()
            tryVerify(function () { return done }, 2000)
            return text
        }
        // Sony's list in the order Sony keeps (names), and the grid on it; the tiles once they read
        // home-tiles.json
        function makeHome(names) {
            screenLoader.source = ""
            root.controller = settingsController
            homeScreen.opened = ""
            var m = homeModel.createObject(homeScreen)
            for (var i = 0; i < names.length; i++)
                m.append({ id: ["All Songs", "Albums", "Artists", "Genres", "Playlists", "Folders", "Hi-Res", "Recent", "Podcasts"].indexOf(names[i]),
                           icon_name: names[i], file_name: "", pressed_file_name: "", selected_file_name: "", back_color: "#3a6ea5" })
            var c = Qt.createComponent("framework/LibraryIcon.qml")
            compare(c.status, Component.Ready, c.errorString())
            var g = c.createObject(homeScreen, { width: 480, height: 400, list: m })
            g.iconMove.connect(function (from, to) { m.move(from, to, 1) })
            settingsController.available()          // (Sony: the list is there)
            homeTouches.target = g; homeTouches.clear()
            homeMoves.target = g; homeMoves.clear()
            homeMoveEnds.target = g; homeMoveEnds.clear()
            var t = walk(g, function (c) { return c.objectName === "patchmanNetTiles" })
            verify(t !== null, "LibraryTiles loads")
            tryVerify(function () { return t.reader && t.reader.readyState === XMLHttpRequest.DONE }, 2000)
            compare(g.extraCount, 3)   // r43: and the card emulator
            compare(g.pageCount, Math.ceil((names.length + 3) / 8))
            return { grid: g, model: m, tiles: t }
        }
        function dropHome(h) { h.grid.destroy(); h.model.destroy(); wait(20) }
        // the cell (slot) a tile is drawn in on the page shown: Sony's by its label, ours by key
        function cellOf(h, name) {
            var g = h.grid, found = null
            walk(g, function (c) {
                if (c.pmS === undefined || !c.visible) return false
                for (var i = 0; i < c.children.length; i++) {
                    if (c.children[i].text !== name) continue
                    var p = c.mapToItem(g, 0, 0)
                    if (p.x > -1 && p.x < g.width - 1 && p.y > -1 && p.y < g.height - 1) { found = c; return true }
                }
                return false
            })
            if (!found) return -1
            var q = found.mapToItem(g, 0, 0)
            return g.pageIndex * 8 + Math.round(q.y / g.cellHeight) * 2 + Math.round(q.x / g.cellWidth)
        }
        function netCell(h, key) {
            var c = walk(h.tiles, function (c) { return c.objectName === "patchmanNetTile_" + key })
            if (!c.visible) return -1
            return Math.floor(c.x / h.grid.width) * 8 + Math.round(c.y / h.grid.cellHeight) * 2 + Math.round((c.x % h.grid.width) / h.grid.cellWidth)
        }
        function layoutOf(h, names) {
            var out = []
            for (var i = 0; i < names.length; i++)
                out.push(names[i] === "music" || names[i] === "dlna" || names[i] === "nfc" ? netCell(h, names[i]) : cellOf(h, names[i]))
            return out
        }
        // the centre of a cell of the page shown, in the grid
        function cx(slot) { return (slot % 2) * 240 + 120 }
        function cy(slot) { return Math.floor((slot % 8) / 2) * 100 + 50 }
        // Sony's gesture: a long press on a cell, a drag over the cells given, the drop
        function longDrag(h, from, path) {
            var g = h.grid
            mousePress(g, cx(from), cy(from))
            wait(1100)                              // (Qt's press-and-hold: 800 ms)
            verify(g.iconAnimation, "the tile is lifted")
            verify(g.swipeArea.currentId !== -1)
            var x = cx(from), y = cy(from)
            for (var i = 0; i < path.length; i++) {
                // Sony's hit test during a drag looks 50 px left of the finger (checkIndex's margin)
                x = cx(path[i]) + 50; y = cy(path[i])
                mouseMove(g, x, y, -1, Qt.LeftButton)
                wait(350)                           // (Sony's 300 ms slide)
            }
            mouseRelease(g, x, y)
            tryCompare(g, "iconAnimation", false, 2000)
            compare(g.delegateCurrentId, -1)
            wait(350)
        }

        function test_home_1_tiles_after_sony() {
            homePut("")
            var h = makeHome(["All Songs", "Albums", "Artists", "Genres", "Playlists"])
            compare(h.tiles.slots, [5, 6, 7])
            compare(layoutOf(h, ["All Songs", "Albums", "Artists", "Genres", "Playlists", "music", "dlna", "nfc"]), [0, 1, 2, 3, 4, 5, 6, 7])
            // taps: Sony's tiles go to Sony (touchListAt with Sony's row), ours open their pages
            mouseClick(h.grid, cx(1), cy(1))
            compare(homeTouches.count, 1)
            compare(homeTouches.signalArguments[0][0], 1)
            mouseClick(h.grid, cx(6), cy(6))
            compare(homeScreen.opened, "dlna")
            mouseClick(h.grid, cx(5), cy(5))
            compare(homeScreen.opened, "music")
            mouseClick(h.grid, cx(7), cy(7))
            compare(homeScreen.opened, "nfc", "r43: the card emulator's tile opens its page")
            compare(homeTouches.count, 1)
            // a press shows the pressed image, ours as Sony's
            mousePress(h.grid, cx(5), cy(5))
            compare(h.grid.swipeArea.pressedId, h.tiles.firstId)
            var music = walk(h.tiles, function (c) { return c.objectName === "patchmanNetTile_music" })
            verify(music.pressed)
            mouseRelease(h.grid, cx(5), cy(5))
            dropHome(h)
        }

        function test_home_2_move_network_tile() {
            homePut("")
            var h = makeHome(["All Songs", "Albums", "Artists", "Genres", "Playlists"])
            // YouTube Music, long-pressed and dragged to the first cell: Sony's tiles slide along,
            // Sony's order is unchanged (no iconMove), our slots are saved
            mousePress(h.grid, cx(5), cy(5))
            wait(1100)
            verify(h.grid.iconAnimation)
            compare(h.grid.delegateCurrentId, h.tiles.firstId, "YouTube Music lifted")
            compare(netCell(h, "music"), -1, "hidden under the lifted copy, as Sony's are")
            mouseMove(h.grid, cx(0) + 50, cy(0), -1, Qt.LeftButton)
            compare(h.tiles.slots, [0, 6, 7])
            wait(350)
            compare(layoutOf(h, ["All Songs", "Albums", "Artists", "Genres", "Playlists", "dlna", "nfc"]), [1, 2, 3, 4, 5, 6, 7])
            mouseRelease(h.grid, cx(0) + 50, cy(0))
            tryCompare(h.grid, "iconAnimation", false, 2000)
            wait(50)
            compare(netCell(h, "music"), 0)
            compare(homeMoves.count, 0)
            compare(homeMoveEnds.count, 0)
            tryVerify(function () { return h.tiles.writer && h.tiles.writer.readyState === XMLHttpRequest.DONE }, 2000)
            compare(JSON.parse(homeSaved()), { music: 0, dlna: 6, nfc: 7 })
            // taps follow: the first cell is YouTube Music, the second Sony's first row
            mouseClick(h.grid, cx(0), cy(0))
            compare(homeScreen.opened, "music")
            mouseClick(h.grid, cx(1), cy(1))
            compare(homeTouches.signalArguments[homeTouches.count - 1][0], 0)
            // one of Sony's tiles over YouTube Music: Sony's own move with Sony's rows, ours shifts
            longDrag(h, 5, [0])
            compare(homeMoves.count, 1)
            compare(homeMoves.signalArguments[0][0], 4)
            compare(homeMoves.signalArguments[0][1], 0)
            compare(homeMoveEnds.count, 1, "Sony saves its order")
            compare(h.model.get(0).icon_name, "Playlists")
            compare(h.tiles.slots, [1, 6, 7])
            compare(layoutOf(h, ["Playlists", "music", "All Songs", "Albums", "Artists", "Genres", "dlna", "nfc"]), [0, 1, 2, 3, 4, 5, 6, 7])
            tryCompare(h.tiles.writer, "readyState", XMLHttpRequest.DONE, 2000)
            compare(JSON.parse(homeSaved()), { music: 1, dlna: 6, nfc: 7 })
            // taps: Sony's row numbers in Sony's new order
            mouseClick(h.grid, cx(2), cy(2))
            compare(homeTouches.signalArguments[homeTouches.count - 1][0], 1)
            mouseClick(h.grid, cx(0), cy(0))
            compare(homeTouches.signalArguments[homeTouches.count - 1][0], 0)
            dropHome(h)
        }

        function test_home_3_restored_at_start() {
            // Sony's own order from Sony's settings, ours from home-tiles.json
            // (r43: a file saved before the card emulator's tile: it goes after Sony's, the others stay)
            homePut('{"music": 1, "dlna": 6}\n')
            var h = makeHome(["Playlists", "All Songs", "Albums", "Artists", "Genres"])
            compare(h.tiles.slots, [1, 6, 7])
            compare(layoutOf(h, ["Playlists", "music", "All Songs", "Albums", "Artists", "Genres", "dlna", "nfc"]), [0, 1, 2, 3, 4, 5, 6, 7])
            // Sony's tiles among Sony's: Sony's move, as without the network tiles
            longDrag(h, 4, [5])
            compare(homeMoves.count, 1)
            compare(homeMoves.signalArguments[0][0], 3)
            compare(homeMoves.signalArguments[0][1], 4)
            compare(homeMoveEnds.count, 1)
            compare(h.tiles.slots, [1, 6, 7])
            compare(layoutOf(h, ["Playlists", "music", "All Songs", "Albums", "Genres", "Artists", "dlna", "nfc"]), [0, 1, 2, 3, 4, 5, 6, 7])
            // DLNA dragged up over two of Sony's tiles: no Sony move
            longDrag(h, 6, [3, 2])
            compare(homeMoves.count, 1)
            compare(h.tiles.slots, [1, 2, 7])
            compare(layoutOf(h, ["Playlists", "music", "dlna", "All Songs", "Albums", "Genres", "Artists", "nfc"]), [0, 1, 2, 3, 4, 5, 6, 7])
            tryCompare(h.tiles.writer, "readyState", XMLHttpRequest.DONE, 2000)
            compare(JSON.parse(homeSaved()), { music: 1, dlna: 2, nfc: 7 })
            // fewer of Sony's tiles (Sony's Library icon settings): a slot past the end is the last
            dropHome(h)
            homePut('{"music": 0, "dlna": 9}\n')
            h = makeHome(["All Songs", "Albums", "Artists"])
            compare(h.tiles.slots, [0, 4, 5])
            // Sony's "initialize icon display": ours after Sony's again
            homeScreen.iconListInitialize()
            compare(h.tiles.slots, [3, 4, 5])
            tryCompare(h.tiles.writer, "readyState", XMLHttpRequest.DONE, 2000)
            compare(JSON.parse(homeSaved()), {})
            dropHome(h)
        }

        function test_home_4_across_pages() {
            // nine of Sony's tiles: ours on page 2 (slots 9, 10 and 11)
            homePut("")
            var names = ["All Songs", "Albums", "Artists", "Genres", "Playlists", "Folders", "Hi-Res", "Recent", "Podcasts"]
            var h = makeHome(names)
            var g = h.grid
            compare(h.tiles.slots, [9, 10, 11])
            compare(g.pageCount, 2)
            g.gridViewBinding(1)
            g.setPageIndex(1)
            compare(layoutOf(h, ["Podcasts", "music", "dlna", "nfc"]), [8, 9, 10, 11])
            // YouTube Music dragged to the left edge: the page turns, it takes the second cell of
            // page 1, and Sony's eighth tile is pushed to page 2 (Sony's flying copy)
            mousePress(g, cx(9), cy(9))
            wait(1100)
            verify(g.iconAnimation)
            mouseMove(g, 20, cy(1), -1, Qt.LeftButton)
            compare(g.pageIndex, 0)
            compare(h.tiles.slots, [1, 10, 11])
            compare(g.delegatePagingId, 7, "Recent flies to page 2")
            compare(homeMoves.count, 0)
            mouseRelease(g, 20, cy(1))
            tryCompare(g, "iconAnimation", false, 2000)
            tryCompare(g, "delegatePagingId", -1, 2000)
            tryCompare(g, "contentX", 0, 1000)
            wait(100)
            compare(layoutOf(h, ["All Songs", "music", "Albums", "Artists", "Genres", "Playlists", "Folders", "Hi-Res"]), [0, 1, 2, 3, 4, 5, 6, 7])
            g.gridViewBinding(1)
            g.setPageIndex(1)
            tryCompare(g, "contentX", 480, 1000)
            compare(layoutOf(h, ["Recent", "Podcasts", "dlna", "nfc"]), [8, 9, 10, 11])
            tryCompare(h.tiles.writer, "readyState", XMLHttpRequest.DONE, 2000)
            compare(JSON.parse(homeSaved()), { music: 1, dlna: 10, nfc: 11 })
            dropHome(h)
            root.controller = {screenID: ""}
        }
    }
}
