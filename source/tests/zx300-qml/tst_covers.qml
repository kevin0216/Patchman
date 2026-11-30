import QtQuick 2.3
import QtQuick.Window 2.7
import QtTest 1.0
import "framework"
import "framework/Probe.js" as Probe
import "covers/CoverPins.js" as Pins

// r41 cover cache (ui/covers, written by prepare-covers.py). Loads the ZX300-patched list screens
// with Sony's real CoverArt and CoverArtAll (patched) and visits each one twice the way the player
// does: Sony keeps the screen and makes its rows again from a new list at every visit, and in
// between Qt 5.3 drops the pictures no Image uses (its 2 MB pool, a quarter every 30 s; here at
// once, with the window's releaseResources()). The second visit must load no cover: every row's
// cover is ready the moment the row is made. Without the cache (the off switch) the same second
// visit loads every cover again, which shows the test sees a reload when there is one. A list
// entered again opens at the top, so its top must still be there after scrolling far down it and
// after other lists; the recent covers serve the rest, within their bounds.
Item {
    id: root
    width: 480
    height: 800
    property var controller: ({screenID: "AlbumList"})
    property var screenController: ({properties: ({})})
    property var viewstyle: ({
        textsize: {LL: 36, L: 26, M: 24, S: 22, SS: 20, SSS: 18},
        textcolor: {L1: "#ffffff", L2: "#989898", L3: "#666666", D1: "#212121", Y1: "#c0a565"},
        bgcolor: {L1: "#ffffff", D1: "#000000"},
        empty_string: "", font_family: ""})

    Loader { id: screenLoader; anchors.fill: parent }
    Component { id: rowsComponent; ListModel {} }
    Component {
        id: jacketComponent
        // The player screen's jacket: CoverArt at 400 px with no cover cache in its scope.
        CoverArt { width: 400; height: 400 }
    }

    TestCase {
        name: "ZX300Covers"
        when: windowShown
        property var extra: []      // screens made besides screenLoader's (Sony keeps several alive)

        function load(file, screenId) {
            root.controller = {screenID: screenId}
            screenLoader.source = ""
            screenLoader.source = "framework/" + file
            compare(screenLoader.status, Loader.Ready, file + " loads")
            return ready(screenLoader.item, file)
        }
        // Another screen next to the loaded one, as Sony keeps every screen it has made.
        function make(file, screenId) {
            root.controller = {screenID: screenId}
            var c = Qt.createComponent("framework/" + file)
            compare(c.status, Component.Ready, file + " compiles")
            var screen = c.createObject(root, {width: root.width, height: root.height})
            verify(screen !== null, file + " made")
            extra.push(screen)
            return ready(screen, file)
        }
        function ready(screen, file) {
            screen.title = file
            tryVerify(function () { return front(screen) !== null }, 3000, file + " loads the cover cache")
            return screen
        }
        function front(screen) {
            return findChild(screen, "patchmanCoverCache")
        }
        // Sony's model for one visit: a new list whose rows fill in after the rows are made.
        function rows(n, first, allRow) {
            var m = rowsComponent.createObject(root)
            for (var i = 0; i < n; i++) {
                var id = String(first + i)
                var sub1 = allRow && i === 0 ? String(first + 1) : "", sub2 = allRow && i === 0 ? String(first + 2) : ""
                m.append({NameQstringRole: "Album " + id, AdditionalTextQstringRole: "Artist", IsExistContentsCacheRole: false,
                          MainCoverArtRole: id, SubCoverArtRole1: sub1, SubCoverArtRole2: sub2, ContentsNumUint32Role: 3,
                          MainCoverArtArtistRole: id, SubCoverArtArtistRole1: sub1, SubCoverArtArtistRole2: sub2,
                          FileMetaInformationRole: "", IsHighResolutionRole: false})
            }
            return m
        }
        // The cover Images in the screen's rows (not the cache's own hidden Images).
        function covers(item, out) {
            out = out || []
            for (var i = 0; i < item.children.length; i++) {
                var c = item.children[i]
                if (c.pmLive === true) continue
                if (c.status !== undefined && c.source !== undefined && String(c.source).indexOf("?coverart") >= 0) out.push(c)
                covers(c, out)
            }
            return out
        }
        function allReady(screen) {
            var list = covers(screen)
            if (list.length === 0) return false
            for (var i = 0; i < list.length; i++)
                if (list[i].status !== Image.Ready) return false
            return true
        }
        // The front settles the covers handed to it on the next turn of the event loop.
        function settled(screen) {
            var f = front(screen)
            tryVerify(function () { return f.shown.length === 0 }, 2000, "covers settled")
        }
        function enter(screen, n, allRow, first) {
            Probe.reset()
            var m = rows(n, first === undefined ? 100 : first, allRow)
            screen.list = m
            screen.state = "DataExists"
            wait(0)
            for (var i = 0; i < n; i++) m.setProperty(i, "IsExistContentsCacheRole", true)
            tryVerify(function () { return allReady(screen) }, 5000, "every cover shown")
            settled(screen)
            return m
        }
        // Qt drops every picture no Image uses (on the player: its 2 MB pool, a quarter every 30 s)
        function evict() {
            wait(50)                // Images being deleted (deleteLater) let go of their pictures first
            root.Window.window.releaseResources()
            wait(0)
        }
        function leave(screen, m) {
            screen.list = null
            m.destroy()
            evict()
        }
        function kept(screen) {
            return Pins.count() + Pins.topCount(front(screen))
        }
        // Six rows: all on screen, so both visits make the same rows.
        function revisit(file, screenId, allRow) {
            var screen = load(file, screenId)
            var m = enter(screen, 6, allRow)
            var shown = covers(screen).length
            verify(shown > 0)
            compare(Probe.loads, shown, file + ": first visit loads each cover once")
            var k = kept(screen)
            leave(screen, m)
            m = enter(screen, 6, allRow)
            compare(covers(screen).length, shown, file + ": same rows")
            var result = {screen: screen, shown: shown, loads: Probe.loads, kept: k, readies: Probe.readies}
            leave(screen, m)
            return result
        }
        function listOf(item) {
            for (var i = 0; i < item.children.length; i++) {
                var c = item.children[i]
                if (c.contentItem !== undefined && c.originY !== undefined && c.model !== undefined) return c
                var r = listOf(c)
                if (r) return r
            }
            return null
        }
        // Scrolls a list down by rowsDown rows of 85 px, two rows a step, each step's covers shown.
        function scrollDown(screen, rowsDown) {
            var lv = listOf(screen)
            verify(lv !== null, "list view found")
            for (var y = 170; y <= rowsDown * 85; y += 170) {
                lv.contentY = y
                wait(0)
                tryVerify(function () { return allReady(screen) }, 5000, "covers at " + y)
                settled(screen)
            }
        }

        function init() {
            Pins.setOff(false)
            Pins.clear()
            evict()
        }
        function cleanup() {
            // (also after a failure: no rows of this test hold covers into the next one)
            for (var i = 0; i < extra.length; i++) extra[i].destroy()
            extra = []
            screenLoader.source = ""
        }

        function test_0_off_switch() {
            // /data/sony-peq/runtime/cover-cache-off, read by the first library screen made
            var x = new XMLHttpRequest()
            x.open("PUT", Qt.resolvedUrl("runtime/cover-cache-off"))
            x.send("1")
            tryVerify(function () { return x.readyState === XMLHttpRequest.DONE }, 2000)
            verify(!Pins.off)
            var screen = load("AlbumList.qml", "AlbumList")
            tryVerify(function () { return Pins.off === true }, 2000, "the off switch is read")
            var m = enter(screen, 6, false)
            compare(kept(screen), 0, "off: nothing kept")
            leave(screen, m)
        }
        function test_1_album_list_second_visit_loads_nothing() {
            var r = revisit("AlbumList.qml", "AlbumList", false)
            compare(r.kept, r.shown, "every shown cover kept")
            compare(Pins.topCount(front(r.screen)), r.shown, "six rows at the top of the list: the top keeps them")
            compare(r.loads, 0, "second visit: no cover loaded")
            compare(r.readies, r.shown, "second visit: every cover ready at once")
        }
        function test_2_without_the_cache_every_cover_loads_again() {
            Pins.setOff(true)
            var r = revisit("AlbumList.qml", "AlbumList", false)
            compare(r.kept, 0)
            compare(r.loads, r.shown, "second visit loads every cover again")
        }
        function test_3_all_row_triple_cover() {
            var screen = load("AlbumList.qml", "AlbumList")
            screen.isAllRowExists = true
            var m = enter(screen, 6, true)
            var triple = 0
            var list = covers(screen)
            for (var i = 0; i < list.length; i++) if (String(list[i].source).indexOf("?coverart-triple/") >= 0) triple++
            compare(triple, 3, "All row: three covers")
            compare(Probe.loads, list.length)
            leave(screen, m)
            m = enter(screen, 6, true)
            compare(Probe.loads, 0, "second visit: the triple cover is not loaded either")
            leave(screen, m)
            screen.isAllRowExists = false
        }
        function test_4_folder_artist_and_artist_albums_lists() {
            var r = revisit("FolderListView.qml", "SecondLayerFolderList", false)
            compare(r.loads, 0, "folder list: second visit loads nothing")
            init()
            r = revisit("Artists.qml", "ArtistList", false)
            compare(r.loads, 0, "artist list: second visit loads nothing")
            init()
            // Artist > Albums (ArtistAlbums.qml, the year view): its row ids are live bindings
            r = revisit("ArtistAlbums.qml", "ArtistAlbumList", false)
            compare(r.kept, r.shown, "artist albums: every shown cover kept")
            compare(r.loads, 0, "artist albums: second visit loads nothing")
        }
        function test_5_at_most_32_recent_covers() {
            var screen = load("AlbumList.qml", "AlbumList")
            var f = front(screen)
            var url = function (k) { return Qt.resolvedUrl("framework/cover.png") + "?coverart/" + (1000 + k) + "?84?7" }
            for (var k = 0; k < 40; k++) Pins.pin(f, url(k), 84, 84)
            compare(Pins.count(), Pins.limit)
            compare(Pins.limit, 32)
            verify(!Pins.has(url(7), 84, 84), "the oldest went")
            verify(Pins.has(url(8), 84, 84) && Pins.has(url(39), 84, 84))
            verify(!Pins.pin(f, url(8), 84, 84), "already kept: shown again, not loaded")
            Pins.pin(f, url(40), 84, 84)
            verify(Pins.has(url(8), 84, 84), "a cover shown again is kept longest")
            verify(!Pins.has(url(9), 84, 84), "the next oldest went instead")
            var holders = 0
            for (var i = 0; i < f.children.length; i++) if (f.children[i].pmLive === true) holders++
            compare(holders, 32, "hidden Images reused, not added")
            verify(!Pins.pin(f, url(50), 400, 400), "a 400 px jacket is never kept")
            verify(!Pins.pinTop(f, 0, url(50), 400, 400), "not at the top either")
            verify(!Pins.pin(f, "", 84, 84))
            compare(Pins.count(), 32)
            Pins.clear()
            compare(Pins.count(), 0)
        }
        function test_6_player_jacket_untouched() {
            Probe.reset()
            var j = jacketComponent.createObject(root, {contents_id: "77", update_db_counter: 1})
            tryVerify(function () { return Probe.readies === 1 }, 3000, "the jacket is shown")
            compare(Pins.count(), 0, "no cache in its scope: nothing kept, no error")
            j.destroy()
        }
        function test_7_one_store_for_every_screen() {
            // The same albums in another screen (a Folder list next to the Album list, both kept
            // alive as on the player) are already kept by the Album list's visit.
            var albums = load("AlbumList.qml", "AlbumList")
            var m = enter(albums, 6, false)
            verify(Probe.loads > 0)
            leave(albums, m)
            var folders = make("FolderListView.qml", "SecondLayerFolderList")
            m = enter(folders, 6, false)
            compare(Probe.loads, 0, "the Folder list's covers were kept by the Album list's visit")
            leave(folders, m)
        }
        function test_8_top_survives_scrolling_far_down() {
            // The reported case: enter Albums, scroll far down (many more covers than the 32 recent
            // ones), leave, and enter again: the list opens at the top, whose covers must be there.
            var screen = load("AlbumList.qml", "AlbumList")
            var m = enter(screen, 200, false)
            var top = covers(screen).length
            compare(Probe.loads, top)
            compare(Pins.topCount(front(screen)), top, "the rows made at the top are its top")
            verify(top <= Pins.topLimit)
            var loads = Probe.loads
            Probe.reset()
            scrollDown(screen, 60)
            loads += Probe.loads
            verify(loads > Pins.limit + top, "more covers went by than the recent ones hold (" + loads + ")")
            compare(Pins.count(), Pins.limit, "the recent covers are full")
            compare(Pins.topCount(front(screen)), top, "scrolling does not touch the top")
            leave(screen, m)
            m = enter(screen, 200, false)
            compare(listOf(screen).contentY, 0, "a fresh entry opens at the top")
            compare(Probe.loads, 0, "entering again after scrolling: the top is not loaded again")
            // Back where it was left (as Sony's resume puts it): the recent covers hold those rows.
            Probe.reset()
            listOf(screen).contentY = 60 * 85
            wait(0)
            tryVerify(function () { return allReady(screen) }, 5000, "covers where it was left")
            compare(Probe.loads, 0, "back where it was left: nothing loaded")
            leave(screen, m)
        }
        function test_9_next_list_replaces_the_top() {
            // A Folder list shows one folder, then another: the second folder's top takes the
            // places, and the first folder's covers become recent ones, so it comes back at once.
            var screen = load("FolderListView.qml", "SecondLayerFolderList")
            var f = front(screen)
            var m = enter(screen, 6, false, 100)
            leave(screen, m)
            m = enter(screen, 6, false, 500)
            compare(Probe.loads, 6, "another folder: its covers load")
            compare(Pins.topCount(f), 6, "one cover a place: the top holds the second folder")
            compare(Pins.count(), 6, "the first folder's covers are recent ones")
            var u = covers(screen)[0]
            verify(Pins.hasTop(f, String(u.source), 84, 84))
            leave(screen, m)
            m = enter(screen, 6, false, 100)
            compare(Probe.loads, 0, "back to the first folder: nothing loaded")
            compare(Pins.topCount(f), 6)
            compare(Pins.count(), 6, "now the second folder's are the recent ones")
            leave(screen, m)
        }
        function test_10_tops_of_four_screens() {
            // At most four screens keep their top: the fifth to show its top lets the oldest go.
            compare(Pins.topScreens, 4)
            var screens = [load("AlbumList.qml", "AlbumList")]
            for (var s = 1; s < 5; s++) screens.push(make(s % 2 ? "FolderListView.qml" : "AlbumList.qml", "List" + s))
            for (s = 0; s < 5; s++) {
                var m = enter(screens[s], 6, false, 100 * (s + 1))
                compare(Pins.topCount(front(screens[s])), 6)
                leave(screens[s], m)
            }
            compare(Pins.topCount(front(screens[0])), 0, "the first screen's top went")
            for (s = 1; s < 5; s++) compare(Pins.topCount(front(screens[s])), 6, "screen " + s + " keeps its top")
            compare(Pins.count(), 0, "a top that goes does not fill the recent covers")
            m = enter(screens[0], 6, false, 100)
            compare(Probe.loads, 6, "the first screen loads its top again")
            compare(Pins.topCount(front(screens[1])), 0, "and now the second screen's went")
            leave(screens[0], m)
        }
    }
}
