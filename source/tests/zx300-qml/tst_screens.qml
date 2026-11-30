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
        bgcolor: {L1: "#ffffff", D1: "#000000"},
        empty_string: "", font_family: ""})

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
    }
}
