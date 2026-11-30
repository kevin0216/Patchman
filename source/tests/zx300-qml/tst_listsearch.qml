import QtQuick 2.3
import QtTest 1.0

// Host test for targets/nw-zx300/ui/search/ListSearch.qml with a stand-in list
// screen: same ids, signals and model roles as Sony's list screens.
Item {
    id: root
    width: 480
    height: 800
    property var controller: ({screenID: "AlbumList"})
    property var events: []

    ListModel {
        id: rowsModel
        ListElement { NameQstringRole: "ブルー・ライト"; AdditionalTextQstringRole: "Artist A"; IsExistContentsCacheRole: true; MainCoverArtRole: 2164260964 }
        ListElement { NameQstringRole: "Blue Train"; AdditionalTextQstringRole: "John Coltrane"; IsExistContentsCacheRole: true; MainCoverArtRole: 2164260965 }
        ListElement { NameQstringRole: "ＡＢＣ Ｓｏｎｇ"; AdditionalTextQstringRole: ""; IsExistContentsCacheRole: true; MainCoverArtRole: 2164260966 }
        ListElement { NameQstringRole: "ぶるーす"; AdditionalTextQstringRole: "x"; IsExistContentsCacheRole: true; MainCoverArtRole: 2164260967 }
        ListElement { NameQstringRole: "Beyoncé Live"; AdditionalTextQstringRole: ""; IsExistContentsCacheRole: true; MainCoverArtRole: 2164260968 }
        ListElement { NameQstringRole: "Lazy One"; AdditionalTextQstringRole: "Blue Note"; IsExistContentsCacheRole: false; MainCoverArtRole: 2164260969 }
        ListElement { NameQstringRole: ""; AdditionalTextQstringRole: ""; IsExistContentsCacheRole: true; MainCoverArtRole: 2164260970 }
        ListElement { NameQstringRole: "ｶﾞｰﾙｽﾞ"; AdditionalTextQstringRole: ""; IsExistContentsCacheRole: true; MainCoverArtRole: 2164260971 }
        ListElement { NameQstringRole: "ガールズ"; AdditionalTextQstringRole: ""; IsExistContentsCacheRole: true; MainCoverArtRole: 2164260972 }
    }
    // Sony's model fills a row some time after it is first read.
    Timer {
        id: lazyLoad
        interval: 120
        onTriggered: rowsModel.setProperty(5, "IsExistContentsCacheRole", true)
    }

    Item {
        id: screen
        anchors.fill: parent
        property var list: rowsModel
        property string title: "Albums"
        property bool isAllRowExists: false
        signal touchListAt(int index, string item_text)
        signal createContextMenu(int list_index, string contents_name)
        signal setScrollPositionResume
        onTouchListAt: root.events.push("touch " + index + " " + item_text)
        onCreateContextMenu: root.events.push("menu " + list_index + " " + contents_name)
        onSetScrollPositionResume: root.events.push("resume")
        Item {
            width: parent.width
            height: 89
            Text {
                id: title_text
                anchors.left: parent.left
                anchors.right: parent.right
                anchors.rightMargin: 20
                horizontalAlignment: Text.AlignLeft
                text: screen.title
            }
        }
        ListView {
            id: listView
            y: 89
            width: parent.width
            height: 600
            model: screen.list
            // Like Sony's rows: a tap or hold reports the row's own index.
            delegate: Item {
                width: listView.width
                height: 85
                MouseArea {
                    anchors.fill: parent
                    onClicked: screen.touchListAt(index, NameQstringRole)
                    onPressAndHold: {
                        screen.setScrollPositionResume()
                        screen.createContextMenu(index, NameQstringRole)
                    }
                }
            }
        }
        Loader {
            id: hook
            anchors.fill: parent
            source: "../../targets/nw-zx300/ui/search/ListSearch.qml"
            onLoaded: item.attach(screen, listView, title_text)
        }
    }

    TestCase {
        id: test
        name: "ListSearch"
        when: windowShown
        property var s: hook.item
        readonly property string dir: "file:///tmp/patchman-search-test"

        function child(name) { return findChild(s, name) }
        function rows() {
            var out = s.resultRows()
            compare(child("patchmanSearchResultList").count, out.length, "shown rows")
            return out
        }
        function search(q, expected) {
            s.setQuery(q)
            tryCompare(s, "scanning", false, 3000)
            compare(rows(), expected, "query " + q)
        }
        function readFile(url) {
            var xhr = new XMLHttpRequest()
            xhr.open("GET", url, false)
            xhr.send()
            return xhr.responseText
        }
        function writeFile(url, text) {
            var xhr = new XMLHttpRequest()
            xhr.open("PUT", url, false)
            xhr.send(text)
        }
        function id(row) { return 2164260864 + 100 + row }
        // The search bar's request as the helper reads it.
        function request() {
            var lines = []
            tryVerify(function () {
                lines = readFile(s.requestUrl + "." + (s.serviceSeq % 8)).split("\n")
                return lines[0] === String(s.serviceSeq)       // not an earlier test's request
            }, 2000, "request written")
            return lines
        }
        function answer(data) {
            data.version = 1
            data.seq = s.serviceSeq
            writeFile(s.resultUrl, JSON.stringify(data))
        }
        function useService() {
            s.serviceEnabled = true
            s.serviceTimeout = 1500
            s.requestUrl = dir + "-req"
            s.resultUrl = dir + "-result.json"
            writeFile(s.resultUrl, "{}")
        }
        function init() {
            root.events = []
            s.imeUrl = Qt.resolvedUrl("StubImePopup.qml")
            s.serviceEnabled = false                 // the scan engine unless a test asks
            s.serviceBroken = false
            s.nativeRowsEnabled = true
            s.closeKeyboard()
            s.keyboardModeUrl = dir + "-keyboard.txt"
            s.keyboardMode = "sony"
            s.clear()
            if (!rowsModel.get(5).IsExistContentsCacheRole) lazyLoad.restart()
        }

        function test_attach() {
            verify(s.ready)
            verify(child("patchmanSearchBar").visible)
            compare(title_text.anchors.rightMargin, child("patchmanSearchBar").width + 32)
            verify(!child("patchmanSearchResults").visible)
        }
        function test_normalization() {
            search("ﾌﾞﾙｰ", [0, 3])   // half-width katakana -> katakana and hiragana rows
            search("blue", [1, 5])                       // row 5 only after Sony's model loads it
            search("abc", [2])                            // full-width Latin
            search("beyonce", [4])                        // accent
            search("がーる", [7, 8])          // voiced half-width kana
            search("blue coltrane", [1])                  // all words must match
            search("  BLUE  ", [1, 5])
        }
        function test_lazy_rows_wait() {
            rowsModel.setProperty(5, "IsExistContentsCacheRole", false)
            lazyLoad.restart()
            s.setQuery("lazy")
            verify(s.scanning)
            tryCompare(s, "scanning", false, 3000)
            compare(rows(), [5])
        }
        function test_never_loaded_row_is_retried_later() {
            rowsModel.set(6, {NameQstringRole: "Blue Six", AdditionalTextQstringRole: "", IsExistContentsCacheRole: false})
            s.invalidate()
            var started = Date.now()
            s.setQuery("blue")
            tryCompare(s, "scanning", false, 6000)
            verify(Date.now() - started >= 2500, "waited for the row before skipping it")
            compare(rows(), [1, 5])                       // skipped after ~3 s, not cached
            rowsModel.setProperty(6, "IsExistContentsCacheRole", true)
            search("blue", [1, 5, 6])
            rowsModel.set(6, {NameQstringRole: "", AdditionalTextQstringRole: "", IsExistContentsCacheRole: true})
            s.invalidate()
        }
        function test_no_match_and_clear() {
            search("zzz", [])
            var status = child("patchmanSearchStatus")
            verify(status.visible)
            compare(status.text, "No matches")
            verify(child("patchmanSearchResults").visible)
            mouseClick(child("patchmanSearchClear"))
            verify(!s.active)
            verify(!child("patchmanSearchResults").visible)
        }
        function test_tap_and_hold_open_the_original_row() {
            search("blue", [1, 5])
            var list = child("patchmanSearchResultList")
            tryVerify(function () { return list.itemAt(100, 85 + 40) !== null }, 2000)
            mouseClick(list, 100, 85 + 40)
            compare(root.events, ["touch 5 Lazy One"])
            root.events = []
            mousePress(list, 100, 40)
            wait(900)
            mouseRelease(list, 100, 40)
            compare(root.events[0], "resume")
            compare(root.events[1], "menu 1 Blue Train")
        }
        function test_tap_responds_before_keyboard() {
            mouseClick(child("patchmanSearchBar"), 60, 25)
            verify(s.opening)
            verify(child("patchmanSearchResults").visible)     // panel shows at once
            compare(child("patchmanSearchStatus").text, "Type a search…")
            tryVerify(function () { return s.ime !== null }, 1000)
            s.ime.cancelButtonClicked()
            verify(!child("patchmanSearchResults").visible)
        }
        function test_plain_rows_without_sony_delegate() {
            s.nativeRowsEnabled = false
            search("blue", [1, 5])
            var list = child("patchmanSearchResultList")
            tryVerify(function () { return list.itemAt(100, 85 + 40) !== null }, 2000)
            mouseClick(list, 100, 85 + 40)
            compare(root.events, ["touch 5 Lazy One"])
            compare(list.itemAt(100, 40).width, list.width)
        }
        function test_zhuyin_keyboard_mode() {
            s.keyboardMode = "zhuyin"
            mouseClick(child("patchmanSearchBar"), 60, 25)
            tryVerify(function () { return s.zhuyin !== null }, 1000)
            compare(s.ime, null)
            compare(s.zhuyin.objectName, "patchmanZhuyinKeyboard")
            verify(child("patchmanSearchResults").visible)
            s.zhuyin.text = "藍"
            s.zhuyin.finish()
            compare(s.zhuyin, null)
            compare(s.query, "藍")
        }
        function test_switch_between_keyboards() {
            mouseClick(child("patchmanSearchBar"), 60, 25)
            tryVerify(function () { return s.ime !== null && s.imeToggle !== null }, 1000)
            compare(s.imeToggle.label, "注音")
            s.imeToggle.tapped()                              // Sony's keyboard -> Zhuyin
            compare(s.ime, null)
            verify(s.zhuyin !== null)
            compare(s.keyboardMode, "zhuyin")
            tryVerify(function () { return readFile(s.keyboardModeUrl) === "zhuyin\n" }, 2000, "mode saved")
            s.zhuyin.text = "A"
            s.zhuyin.sonyKeyboard("A")                        // and back
            compare(s.zhuyin, null)
            verify(s.ime !== null)
            compare(s.ime.initInputContent, "A")
            compare(s.keyboardMode, "sony")
            s.ime.cancelButtonClicked()
            compare(s.ime, null)
            compare(s.imeToggle, null)
        }
        function test_keyboard_flow() {
            mouseClick(child("patchmanSearchBar"), 60, 25)
            tryVerify(function () { return s.ime !== null }, 1000)
            var popup = s.ime
            compare(popup.inputTitle, "Search")
            compare(popup.hasVolumeBar, true)
            compare(popup.inputMaxLength, 64)
            verify(!findChild(popup, "stubNavigationBar").visible)   // Sony nav bar hidden
            popup.okButtonClicked("ブルー")
            compare(s.ime, null)
            compare(s.query, "ブルー")
            tryCompare(s, "scanning", false, 3000)
            compare(rows(), [0, 3])
            // Reopening shows the current query; Cancel keeps it.
            mouseClick(child("patchmanSearchBar"), 60, 25)
            tryVerify(function () { return s.ime !== null }, 1000)
            compare(s.ime.initInputContent, "ブルー")
            s.ime.cancelButtonClicked()
            compare(s.ime, null)
            compare(s.query, "ブルー")
        }
        function test_skips_all_row() {
            screen.isAllRowExists = true
            search("blue", [1, 5])
            search("ブルー", [3])
            screen.isAllRowExists = false
        }
        function test_model_reset_rescans() {
            search("blue", [1, 5])
            rowsModel.append({NameQstringRole: "Blue Moon", AdditionalTextQstringRole: "", IsExistContentsCacheRole: true})
            tryCompare(s, "scanning", false, 3000)
            compare(rows(), [1, 5, 9])
            rowsModel.remove(9)
            tryCompare(s, "scanning", false, 3000)
            compare(rows(), [1, 5])
        }
        function test_other_screens_hidden() {
            root.controller = {screenID: "AlbumTrackList"}
            verify(!s.ready)
            verify(!child("patchmanSearchBar").visible)
            root.controller = {screenID: "ThirdLayerFolderList"}
            verify(s.ready)
            root.controller = {screenID: "AlbumList"}
        }
        function test_discovers_list_and_title() {
            s.attach(screen, null, null)
            compare(s.listView, listView)
            compare(s.titleLabel, title_text)
        }
        function test_service_answer() {
            useService()
            s.setQuery("blue  note")
            compare(s.engine, "service")
            verify(s.scanning)
            compare(child("patchmanSearchStatus").text, "Searching…")
            var lines = request()
            compare(lines.slice(1, 5), ["album", "9", "0", "blue  note"])
            answer({ok: true, total: 2, rows: [1, 5], ids: [id(1), id(5)], names: ["Blue Train"]})
            tryCompare(s, "scanning", false, 2000)
            compare(s.engine, "service")
            compare(rows(), [1, 5])
            var list = child("patchmanSearchResultList")
            tryVerify(function () { return list.itemAt(100, 85 + 40) !== null }, 2000)
            mouseClick(list, 100, 85 + 40)                 // name from Sony's row when the helper sent none
            compare(root.events, ["touch 5 Lazy One"])
        }
        function test_service_all_row_and_artist_kind() {
            useService()
            root.controller = {screenID: "ArtistList"}
            screen.isAllRowExists = true
            s.setQuery("blue")
            var lines = request()
            compare(lines.slice(1, 4), ["artist", "9", "1"])
            answer({ok: true, total: 1, rows: [2], ids: [id(2)], names: ["ＡＢＣ Ｓｏｎｇ"]})
            tryCompare(s, "scanning", false, 2000)
            compare(rows(), [2])
            screen.isAllRowExists = false
            root.controller = {screenID: "AlbumList"}
        }
        function test_service_refusal_reads_rows() {
            useService()
            s.setQuery("blue")
            request()
            answer({ok: false, reason: "list-mismatch"})
            tryVerify(function () { return s.engine === "scan" }, 2000)
            verify(s.serviceBroken)
            compare(s.serviceReason, "list-mismatch")
            tryCompare(s, "scanning", false, 3000)
            compare(rows(), [1, 5])
            s.setQuery("abc")                              // this screen keeps reading its rows
            compare(s.engine, "scan")
        }
        function test_service_silent_reads_rows() {
            useService()
            s.serviceTimeout = 200
            s.setQuery("blue")
            tryVerify(function () { return s.engine === "scan" }, 2000)
            compare(s.serviceReason, "no answer")
            tryCompare(s, "scanning", false, 3000)
            compare(rows(), [1, 5])
        }
        function test_service_wrong_row_reads_rows() {
            useService()
            s.setQuery("blue")
            request()
            answer({ok: true, total: 2, rows: [1, 5], ids: [id(1), id(4)], names: ["Blue Train", "Lazy One"]})
            tryVerify(function () { return s.engine === "scan" }, 2000)
            compare(s.serviceReason, "row mismatch")
            tryCompare(s, "scanning", false, 3000)
            compare(rows(), [1, 5])
        }
        function test_folder_lists_read_rows() {
            useService()
            root.controller = {screenID: "ThirdLayerFolderList"}
            s.setQuery("blue")
            compare(s.engine, "scan")
            tryCompare(s, "scanning", false, 3000)
            compare(rows(), [1, 5])
            root.controller = {screenID: "AlbumList"}
        }
        function test_clear_button_is_drawn() {
            s.setQuery("blue")
            var clear = child("patchmanSearchClear")
            verify(clear.visible)
            compare(clear.children.length >= 2 && clear.children[0].rotation, 45)
            tryCompare(s, "scanning", false, 3000)
        }
        function test_title_set_after_attach() {
            screen.title = ""
            s.attach(screen, null, null)
            compare(s.titleLabel, null)
            screen.title = "Albums"
            compare(s.titleLabel, title_text)
            compare(title_text.anchors.rightMargin, child("patchmanSearchBar").width + 32)
            s.attach(screen, listView, title_text)
        }
    }
}
