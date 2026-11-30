import QtQuick 2.3
import QtQml.Models 2.1
import "../i18n/PatchmanText.js" as PmText

// Patchman NW-ZX300 port: search bar for Sony's Album, Artist, All Songs and
// Folder lists. Each list screen loads this file with one Loader line, so a
// failure here only hides the bar. A result opens through the screen's own
// touchListAt/createContextMenu signals, exactly like a tap on that row.
//
// Album, Artist and All Songs ask Patchman's listsearch helper, which asks
// Sony's MediaStoreService (its own keyword search) for the matching entries
// and their rows. Folder lists, and any answer that does not fit the screen,
// read the screen's own rows instead (the "scan" engine).
// Written for the player's Qt 5.3 (ES5 JavaScript only).
Item {
    id: search
    // r37: follows a change of Sony's language (its own "+ viewstyle.empty_string" pattern).
    readonly property string pmLang: typeof viewstyle !== "undefined" && viewstyle ? viewstyle.empty_string : ""
    objectName: "patchmanListSearch"
    anchors.fill: parent

    property Item screen: null
    property Item listView: null
    property Item titleLabel: null
    property string imeUrl: "qrc:/components/ImePanelPopup.qml"
    property string fontFamily: typeof viewstyle !== "undefined" ? viewstyle.font_family : ""
    // Sony's text sizes and colours (viewstyle), as Sony's list screens use them.
    function styleSize(name, fallback) {
        return typeof viewstyle !== "undefined" && viewstyle.textsize && viewstyle.textsize[name] ? viewstyle.textsize[name] : fallback
    }
    function styleColor(name, fallback) {
        return typeof viewstyle !== "undefined" && viewstyle.textcolor && viewstyle.textcolor[name] ? viewstyle.textcolor[name] : fallback
    }
    readonly property int sizeL: styleSize("L", 26)
    readonly property int sizeM: styleSize("M", 24)
    readonly property int sizeS: styleSize("S", 22)
    readonly property int sizeSS: styleSize("SS", 20)
    readonly property color colorL1: styleColor("L1", "#ffffff")
    readonly property color colorL2: styleColor("L2", "#989898")
    readonly property string screenId: typeof controller !== "undefined" && controller ? String(controller.screenID) : ""
    readonly property bool wanted: /^(AllTrackList|AlbumList|ArtistList|(First|Second|Third|Fourth|Fifth|Sixth|Seventh|Eighth)LayerFolderList)$/.test(screenId)
    readonly property bool ready: wanted && screen !== null && listView !== null
    property string query: ""
    property var terms: []
    readonly property bool active: terms.length > 0
    property var hay: []
    property var label: []
    property int cursor: 0
    property int passes: 0
    property bool scanning: false
    property int total: 0
    property var ime: null
    property string engine: ""              // "service" or "scan" for the current search

    // ---- wiring ---------------------------------------------------------

    // Ids are passed by Sony's screens; All Songs (a TrackView subtype) cannot
    // name them, so they are found: the screen's list view, and the label
    // showing the screen title (looked up again when the player sets title).
    property bool findTitleLater: false
    function attach(s, lv, title) {
        screen = s
        listView = lv ? lv : findList(s)
        findTitleLater = !title
        titleLabel = title ? title : findTitle(s)
        fitTitle()
    }
    Connections {
        target: search.findTitleLater ? search.screen : null
        ignoreUnknownSignals: true
        onTitleChanged: {
            search.titleLabel = search.findTitle(search.screen)
            search.fitTitle()
        }
    }
    function findList(s) {
        if (!s) return null
        var fallback = null
        for (var i = 0; i < s.children.length; i++) {
            var c = s.children[i]
            if (c === search || !("contentY" in c) || !("model" in c)) continue
            if (c.model && c.model === s.list) return c
            if (!fallback) fallback = c
        }
        return fallback
    }
    function findTitle(s) {
        if (!s || !("title" in s)) return null
        var queue = [s], depth = 0
        while (queue.length && depth < 4) {
            var next = []
            for (var i = 0; i < queue.length; i++) {
                var kids = queue[i].children
                for (var k = 0; k < kids.length; k++) {
                    var c = kids[k]
                    if (c === search) continue
                    if (("horizontalAlignment" in c) && ("text" in c) && c.text === s.title && String(s.title).length) return c
                    next.push(c)
                }
            }
            queue = next
            depth++
        }
        return null
    }
    // Keep a long title from running under the bar.
    function fitTitle() {
        if (titleLabel && ready) titleLabel.anchors.rightMargin = bar.width + 32
    }
    onReadyChanged: {
        fitTitle()
        if (ready) readKeyboardMode()
    }

    // ---- matching -------------------------------------------------------

    // Half-width katakana U+FF66..U+FF9D as hiragana.
    readonly property string halfKana: "をぁぃぅぇぉゃゅょっーあいうえおかきくけこさしすせそたちつてとなにぬねのはひふへほまみむめもやゆよらりるれろわん"
    readonly property string latinFrom: "àáâãäåçèéêëìíîïñòóôõöøùúûüýÿ"
    readonly property string latinTo: "aaaaaaceeeeiiiinoooooouuuuyy"

    // Case, full/half width, hiragana/katakana and common accents are ignored.
    function norm(value) {
        var s = String(value).toLowerCase()
        var out = []
        for (var i = 0; i < s.length; i++) {
            var c = s.charCodeAt(i)
            if (c >= 0xff01 && c <= 0xff5e) {
                c -= 0xfee0
                if (c >= 0x41 && c <= 0x5a) c += 0x20
            } else if (c === 0x3000) {
                c = 0x20
            } else if (c >= 0x30a1 && c <= 0x30f6) {
                c -= 0x60
            } else if (c >= 0xff66 && c <= 0xff9d) {
                c = halfKana.charCodeAt(c - 0xff66)
            } else if (c === 0xff9e || c === 0xff9f || c === 0x3099 || c === 0x309a || c === 0x309b || c === 0x309c) {
                var semi = c === 0xff9f || c === 0x309a || c === 0x309c
                if (out.length) {
                    var v = voiced(out[out.length - 1], semi)
                    if (v) out[out.length - 1] = v
                }
                continue
            } else if (c >= 0xe0 && c <= 0xff) {
                var at = latinFrom.indexOf(String.fromCharCode(c))
                if (at >= 0) c = latinTo.charCodeAt(at)
            }
            out.push(c)
        }
        return String.fromCharCode.apply(null, out)
    }
    // Combine a hiragana base with a separate (half-width) voicing mark.
    function voiced(base, semi) {
        var ch = String.fromCharCode(base)
        if (semi) return "はひふへほ".indexOf(ch) >= 0 ? base + 2 : 0
        if (ch === "う") return 0x3094
        return "かきくけこさしすせそたちつてとはひふへほ".indexOf(ch) >= 0 ? base + 1 : 0
    }
    function splitTerms(text) {
        var words = norm(text).split(/\s+/), out = []
        for (var i = 0; i < words.length; i++) if (words[i].length) out.push(words[i])
        return out
    }
    function matches(h) {
        for (var i = 0; i < terms.length; i++) if (h.indexOf(terms[i]) < 0) return false
        return true
    }
    function text(v) { return v === undefined || v === null ? "" : String(v) }

    // ---- scanning the screen's list ------------------------------------

    DelegateModel {
        id: rows
        model: search.active && search.ready ? search.screen.list : null
        delegate: Item {}
    }
    Connections {
        target: search.active && search.ready ? search.screen.list : null
        ignoreUnknownSignals: true
        onModelReset: search.invalidate()
        onRowsInserted: search.invalidate()
        onRowsRemoved: search.invalidate()
        onLayoutChanged: search.invalidate()
        onDataChanged: search.rowsChanged(topLeft, bottomRight)
    }
    Timer {
        id: scanTimer
        interval: 15
        repeat: true
        onTriggered: search.step()
    }
    ListModel { id: results }
    // Results are drawn with the screen's own row delegate (Sony's rows: cover
    // art, counts, the "…" menu, tap and hold), through a DelegateModel that
    // shows only the matching rows. Sony's delegate keeps `index` as the row in
    // the whole list, so its own tap opens the right entry. Without a delegate
    // Patchman's plain rows are used.
    property bool nativeRowsEnabled: true
    readonly property bool nativeRows: nativeRowsEnabled && listView !== null && listView.delegate !== null && listView.delegate !== undefined
    DelegateModel {
        id: shown
        model: search.nativeRows && search.active && search.ready ? search.screen.list : null
        delegate: search.nativeRows ? search.listView.delegate : null
        groups: [ DelegateModelGroup { name: "match" } ]
        filterOnGroup: "match"
    }
    function clearResults() {
        results.clear()
        if (shown.items.count) shown.items.removeGroups(0, shown.items.count, "match")
    }
    function addResult(row, title, detail, id) {
        results.append({rowIndex: row, title: title, detail: detail, entryId: id})
        if (nativeRows && row >= 0 && row < shown.items.count) shown.items.addGroups(row, 1, "match")
    }
    function resultRows() {
        var out = []
        for (var i = 0; i < results.count; i++) out.push(results.get(i).rowIndex)
        return out
    }

    function setQuery(value) {
        var q = text(value).replace(/^\s+|\s+$/g, "")
        terms = splitTerms(q)
        query = terms.length ? q : ""
        restart()
    }
    function clear() { setQuery("") }
    // A row already read whose text changed in place is read again. Sony
    // reloading a row with the same text changes nothing. Where QModelIndex
    // has no row number in QML, a model reset still refreshes everything.
    function rowsChanged(first, last) {
        if (!first || !last || typeof first.row !== "number" || typeof last.row !== "number") return
        var stale = false
        for (var i = Math.max(0, first.row); i <= last.row && i < hay.length; i++) {
            if (hay[i] === undefined) continue
            var r = rows.items.get(i).model
            if (!r.IsExistContentsCacheRole) continue
            if (label[i][0] !== text(r.NameQstringRole) || label[i][1] !== text(r.AdditionalTextQstringRole)) {
                hay[i] = undefined
                stale = true
            }
        }
        if (stale) restart()
    }
    function invalidate() {
        hay = []
        label = []
        restart()
    }
    function restart() {
        cursor = 0
        passes = 0
        clearResults()
        scanTimer.stop()
        serviceTimer.stop()
        total = active ? rows.count : 0
        scanning = active && ready
        engine = !scanning ? "" : serviceEnabled && serviceKind.length && !serviceBroken ? "service" : "scan"
        if (engine === "service") askService()
        else if (engine === "scan") scanTimer.restart()
    }
    // Reads up to ~240 cached rows per tick. A row Sony has not loaded yet
    // (IsExistContentsCacheRole false) is retried until it arrives; reading
    // its roles asks Sony's model to fetch that block.
    function step() {
        if (!active || !ready || engine !== "scan") { scanTimer.stop(); scanning = false; return }
        var n = rows.count
        if (n !== total) {
            if (total && n < total) { invalidate(); return }
            total = n
        }
        var skipAll = screen.isAllRowExists === true
        var budget = 240, waiting = false
        var i = cursor
        while (i < n && budget > 0) {
            if (i === 0 && skipAll) { i++; continue }
            var h = hay[i]
            if (h === undefined) {
                var r = rows.items.get(i).model
                if (!r.IsExistContentsCacheRole) {
                    var touch = r.NameQstringRole
                    waiting = true
                    break
                }
                var name = text(r.NameQstringRole), sub = text(r.AdditionalTextQstringRole)
                h = norm(name + "\n" + sub)
                hay[i] = h
                label[i] = [name, sub]
                budget -= 6
            } else {
                budget--
            }
            if (matches(h)) addResult(i, label[i][0], label[i][1], 0)
            i++
        }
        cursor = i
        if (waiting) {
            // A row that does not load within ~3 s is skipped for this search
            // only; it stays unread, so the next search tries it again.
            if (++passes > 200) {
                cursor++
                passes = 0
            }
            return
        }
        passes = 0
        if (cursor >= n) { scanTimer.stop(); scanning = false }
    }

    // ---- Sony's search, through the listsearch helper ----------------------
    //
    // One request file per search (search-req.0 .. .7), one answer file. The
    // answer's rows are checked against the screen: the row count must be the
    // screen's (the helper refuses otherwise), and a result row Sony has
    // already loaded must show the same entry ID (MainCoverArtRole). Anything
    // else, or no answer in time, switches this screen to reading its rows.

    property bool serviceEnabled: true
    property string requestUrl: "file:///data/sony-peq/runtime/search-req"
    property string resultUrl: "file:///data/sony-peq/runtime/search-result.json"
    property int serviceTimeout: 1500
    readonly property string serviceKind: screenId === "AlbumList" ? "album" : screenId === "ArtistList" ? "artist" : screenId === "AllTrackList" ? "track" : ""
    property bool serviceBroken: false
    property string serviceReason: ""
    property double serviceSeq: 0
    property double serviceAsked: 0
    property bool serviceReading: false
    Timer {
        id: serviceTimer
        interval: 40
        repeat: true
        onTriggered: search.pollService()
    }
    function askService() {
        var seq = Date.now() % 1000000000
        serviceSeq = seq === serviceSeq ? seq + 1 : seq
        serviceAsked = Date.now()
        var count = listView ? listView.count : 0
        var body = serviceSeq + "\n" + serviceKind + "\n" + count + "\n" + (screen.isAllRowExists === true ? 1 : 0) + "\n" + query + "\n"
        var xhr = new XMLHttpRequest()
        xhr.open("PUT", requestUrl + "." + (serviceSeq % 8))
        xhr.send(body)
        serviceTimer.restart()
    }
    function pollService() {
        if (engine !== "service" || !scanning) { serviceTimer.stop(); return }
        if (Date.now() - serviceAsked > serviceTimeout) { serviceFailed("no answer"); return }
        if (serviceReading) return
        serviceReading = true
        var xhr = new XMLHttpRequest()
        xhr.onreadystatechange = function () {
            if (xhr.readyState !== XMLHttpRequest.DONE) return
            search.serviceReading = false
            var data = null
            try { data = JSON.parse(xhr.responseText) } catch (error) {}
            if (data && data.version === 1 && data.seq === search.serviceSeq) search.acceptService(data)
        }
        xhr.open("GET", resultUrl + "?r=" + Date.now())
        xhr.send()
    }
    function acceptService(data) {
        if (engine !== "service" || !scanning) return
        serviceTimer.stop()
        if (!data.ok || !data.rows || !data.ids || data.rows.length !== data.ids.length) {
            serviceFailed(data.reason ? String(data.reason) : "bad answer")
            return
        }
        var names = data.names || []
        clearResults()
        for (var k = 0; k < data.rows.length; k++)
            addResult(Number(data.rows[k]), k < names.length ? text(names[k]) : "", "", Number(data.ids[k]))
        scanning = false
        for (k = 0; k < results.count && k < 8; k++) {
            var r = results.get(k)
            if (!rowShows(r.rowIndex, r.entryId)) { serviceFailed("row mismatch"); return }
        }
    }
    // False only when Sony has loaded the row and it is another entry.
    function rowShows(row, id) {
        if (!id || row < 0 || row >= rows.count) return row >= 0 && row < rows.count
        var cover = Number(rows.items.get(row).model.MainCoverArtRole)
        return !isFinite(cover) || cover <= 0 || cover === id
    }
    function serviceFailed(reason) {
        console.log("[PatchmanSearch] " + screenId + ": reading rows instead (" + reason + ")")
        serviceBroken = true
        serviceReason = reason
        restart()
    }

    // ---- actions ---------------------------------------------------------

    function checked(row, id) {
        if (engine !== "service" || rowShows(row, id)) return true
        serviceFailed("row mismatch")
        return false
    }
    function open(row, name, id) {
        if (screen && checked(row, id)) screen.touchListAt(row, name)
    }
    function menu(row, name, id) {
        if (!screen || !checked(row, id)) return
        if (typeof screen.setScrollPositionResume === "function") screen.setScrollPositionResume()
        screen.createContextMenu(row, name)
    }
    // Sony's own text popup: the player's 12-key keyboard with kana-kanji
    // conversion. Its navigation bar needs Sony's C++ object, so it is hidden;
    // the popup's Cancel and OK buttons are used instead.
    //
    // Responsiveness: the popup is compiled once, in the background, shortly
    // after the list opens. A tap shows the search panel at once and creates
    // the popup on the next frame, so the tap is never left without a response.
    property var imeComponent: null
    property bool opening: false
    onImeUrlChanged: imeComponent = null
    function prepareKeyboard() {
        if (imeComponent) return true
        var c = Qt.createComponent(imeUrl)
        if (c.status !== Component.Ready) {
            console.log("[PatchmanSearch] keyboard unavailable: " + c.errorString())
            return false
        }
        imeComponent = c
        return true
    }
    Timer {
        id: warmup
        interval: 700
        running: search.ready && (search.imeComponent === null || search.zhuyinComponent === null)
        onTriggered: {
            search.prepareKeyboard()
            search.prepareZhuyin()
        }
    }
    Timer {
        id: openLater
        interval: 16
        onTriggered: search.createKeyboard()
    }
    function openKeyboard() {
        if (ime || zhuyin || opening) return
        opening = true
        openLater.restart()
    }
    function windowRoot() {
        var root = search
        while (root.parent) root = root.parent
        return root
    }
    function createKeyboard() {
        if (keyboardMode === "zhuyin") { createZhuyin(query); return }
        createSonyKeyboard(query)
    }
    function createSonyKeyboard(text) {
        var root = windowRoot()
        if (!prepareKeyboard()) { opening = false; return }
        var popup = imeComponent.createObject(root, {imeType: "", initInputContent: text, inputMaxLength: 64, hasVolumeBar: true})
        opening = false
        if (!popup) return
        ime = popup
        popup.z = 1000
        for (var i = 0; i < popup.children.length; i++)
            if ("properties" in popup.children[i]) popup.children[i].visible = false
        popup.okButtonClicked.connect(function (value) {
            search.setQuery(value)
            search.closeKeyboard()
        })
        popup.cancelButtonClicked.connect(function () { search.closeKeyboard() })
        popup.inputTitle = PmText.t("Search")
        // "注音" switches to Patchman's Zhuyin keyboard. It sits in the strip
        // where Sony's (hidden) navigation bar would be, between Sony's
        // Cancel/OK row and the keys (y 342 on the 800 px screen). It is a
        // child of Sony's popup, so it is drawn in the popup's own layer.
        if (prepareZhuyin()) {
            var origin = popup.mapToItem(null, 0, 0)
            var toggle = keyComponent.createObject(popup, {label: "注音", labelSize: 24, framed: true,
                                                           x: root.width - 152 - origin.x, y: 342 - origin.y, width: 144, height: 58})
            if (toggle) {
                toggle.z = 1001
                toggle.objectName = "patchmanZhuyinToggle"
                toggle.tapped.connect(function () {
                    search.closeKeyboard()
                    search.setKeyboardMode("zhuyin")
                    search.createZhuyin(search.query)
                })
                imeToggle = toggle
            }
        }
    }
    function closeKeyboard() {
        var popup = ime, toggle = imeToggle, z = zhuyin
        ime = null
        imeToggle = null
        zhuyin = null
        if (toggle) toggle.destroy()
        if (popup) popup.destroy()
        if (z) z.destroy()
    }

    // ---- Patchman's Zhuyin keyboard ---------------------------------------
    //
    // ZhuyinKeyboard.qml (same folder). The keyboard last used is kept in
    // search-keyboard.txt ("sony" or "zhuyin") for the next search.
    property var zhuyin: null
    property var imeToggle: null
    property var zhuyinComponent: null
    property var keyComponent: null
    property string keyboardMode: "sony"
    property string keyboardModeUrl: "file:///data/sony-peq/runtime/search-keyboard.txt"
    property string diagnosticUrl: "file:///data/sony-peq/runtime/search-diag.txt"
    function prepareZhuyin() {
        if (zhuyinComponent && keyComponent) return true
        var c = Qt.createComponent(Qt.resolvedUrl("ZhuyinKeyboard.qml"))
        var k = Qt.createComponent(Qt.resolvedUrl("ZhuyinKey.qml"))
        if (c.status !== Component.Ready || k.status !== Component.Ready) {
            // The player's console output is not logged: keep the reason in a file.
            var why = "Zhuyin keyboard unavailable: " + c.errorString() + k.errorString()
            console.log("[PatchmanSearch] " + why)
            var xhr = new XMLHttpRequest()
            xhr.open("PUT", diagnosticUrl)
            xhr.send(why + "\n")
            return false
        }
        zhuyinComponent = c
        keyComponent = k
        return true
    }
    function createZhuyin(text) {
        var root = windowRoot()
        if (!prepareZhuyin()) { opening = false; createSonyKeyboard(text); return }
        var top = 54                                   // Sony's status bar stays visible
        var z = zhuyinComponent.createObject(root, {text: text, x: 0, y: top, width: root.width, height: root.height - top})
        opening = false
        if (!z) return
        z.z = 1000
        zhuyin = z
        z.accepted.connect(function (value) {
            search.setQuery(value)
            search.closeKeyboard()
        })
        z.canceled.connect(function () { search.closeKeyboard() })
        z.sonyKeyboard.connect(function (value) {
            search.closeKeyboard()
            search.setKeyboardMode("sony")
            search.opening = true
            search.createSonyKeyboard(value)
        })
    }
    function setKeyboardMode(mode) {
        keyboardMode = mode
        var xhr = new XMLHttpRequest()
        xhr.open("PUT", keyboardModeUrl)
        xhr.send(mode + "\n")
    }
    function readKeyboardMode() {
        var xhr = new XMLHttpRequest()
        xhr.onreadystatechange = function () {
            if (xhr.readyState !== XMLHttpRequest.DONE) return
            var mode = String(xhr.responseText).replace(/\s+/g, "")
            if (mode === "zhuyin" || mode === "sony") search.keyboardMode = mode
        }
        xhr.open("GET", keyboardModeUrl + "?r=" + Date.now())
        xhr.send()
    }

    Component.onDestruction: closeKeyboard()

    // ---- results (over the list area) ------------------------------------

    Rectangle {
        id: panel
        objectName: "patchmanSearchResults"
        visible: search.ready && (search.active || search.opening || search.ime !== null || search.zhuyin !== null)
        x: search.listView ? search.listView.x : 0
        y: search.listView ? search.listView.y : 0
        width: search.listView ? search.listView.width : 0
        height: search.listView ? search.listView.height : 0
        color: typeof viewstyle !== "undefined" && viewstyle.bgcolor ? viewstyle.bgcolor.D1 : "black"
        MouseArea { anchors.fill: parent }
        // Sony's rows. A separate view from the plain one: a ListView that has
        // shown an external DelegateModel loses its own delegate.
        ListView {
            id: nativeView
            objectName: search.nativeRows ? "patchmanSearchResultList" : ""
            visible: search.nativeRows
            anchors.fill: parent
            clip: true
            model: shown
            boundsBehavior: Flickable.StopAtBounds
        }
        ListView {
            id: resultView
            objectName: search.nativeRows ? "" : "patchmanSearchResultList"
            visible: !search.nativeRows
            anchors.fill: parent
            clip: true
            model: results
            boundsBehavior: Flickable.StopAtBounds
            delegate: Item {
                id: resultRow
                width: resultView.width
                height: 85
                // Service results carry the name; the second line comes from
                // Sony's row (reading it asks Sony to load that row).
                property var row: search.engine === "service" && model.rowIndex < rows.count ? rows.items.get(model.rowIndex).model : null
                readonly property string shownTitle: search.text(model.title).length ? search.text(model.title) : row ? search.text(row.NameQstringRole) : ""
                readonly property string shownDetail: search.text(model.detail).length ? search.text(model.detail) : row ? search.text(row.AdditionalTextQstringRole) : ""
                // Sony's pressed row image, as in Sony's lists.
                Image {
                    anchors { top: parent.top; left: parent.left }
                    visible: rowArea.pressed
                    source: rowArea.pressed ? "qrc:/list_full_pressed.png" : ""
                }
                Text {
                    x: 20
                    y: resultRow.shownDetail.length ? 8 : 0
                    width: parent.width - 40
                    height: resultRow.shownDetail.length ? 36 : 84
                    verticalAlignment: Text.AlignVCenter
                    elide: Text.ElideRight
                    text: resultRow.shownTitle.length ? resultRow.shownTitle : "–"
                    color: search.colorL1
                    font.family: search.fontFamily
                    font.pixelSize: search.sizeL
                    font.weight: Font.Light
                }
                Text {
                    x: 20
                    y: 44
                    width: parent.width - 40
                    height: 32
                    visible: resultRow.shownDetail.length > 0
                    verticalAlignment: Text.AlignVCenter
                    elide: Text.ElideRight
                    text: resultRow.shownDetail
                    color: search.colorL2
                    font.family: search.fontFamily
                    font.pixelSize: search.sizeS
                    font.weight: Font.Light
                }
                Rectangle {
                    anchors.bottom: parent.bottom
                    width: parent.width
                    height: 1
                    color: "#333333"
                }
                MouseArea {
                    id: rowArea
                    anchors.fill: parent
                    onClicked: search.open(model.rowIndex, resultRow.shownTitle, model.entryId)
                    onPressAndHold: search.menu(model.rowIndex, resultRow.shownTitle, model.entryId)
                }
            }
        }
        Text {
            objectName: "patchmanSearchStatus"
            anchors.centerIn: parent
            visible: results.count === 0
            text: (!search.active ? PmText.t("Type a search…") : search.scanning ? PmText.t("Searching…") : PmText.t("No matches")) + pmLang
            color: search.colorL2
            font.family: search.fontFamily
            font.pixelSize: search.sizeM
            font.weight: Font.Light
        }
        Rectangle {
            anchors.bottom: parent.bottom
            width: parent.width
            height: 32
            visible: search.engine === "scan" && search.scanning && results.count > 0
            color: "#cc000000"
            Text {
                anchors.centerIn: parent
                text: PmText.t("Searching… %1 / %2", search.cursor, search.total) + pmLang
                color: search.colorL2
                font.family: search.fontFamily
                font.pixelSize: search.sizeSS
                font.weight: Font.Light
            }
        }
    }

    // ---- the bar (right side of the title area) -------------------------
    //
    // Drawn as Sony's standard button (GeneralSimpleButton: the btn_default
    // images, 10 px borders) with Sony's text size and colours. Without those
    // images (a test run) a plain frame of the same shape is drawn.

    Item {
        id: bar
        objectName: "patchmanSearchBar"
        visible: search.ready && (search.active || (search.listView !== null && search.listView.count > 0))
        width: 176
        height: 56
        x: search.width - width - 16
        y: search.listView ? Math.max(0, Math.round((search.listView.y - height) / 2)) : 16
        readonly property bool pressed: pill.pressed || clearArea.pressed
        BorderImage {
            id: frame
            anchors.fill: parent
            source: bar.pressed ? "qrc:/btn_default_pressed.png" : "qrc:/btn_default_normal.png"
            border { left: 10; top: 10; right: 10; bottom: 10 }
            horizontalTileMode: BorderImage.Stretch
            verticalTileMode: BorderImage.Stretch
        }
        Rectangle {
            anchors.fill: parent
            visible: frame.status !== BorderImage.Ready
            radius: 6
            color: bar.pressed ? "#333333" : "#1a1a1a"
            border.width: 1
            border.color: "#4d4d4d"
        }
        Canvas {
            id: glass
            x: 14
            width: 22
            height: 22
            anchors.verticalCenter: parent.verticalCenter
            property color tint: search.active ? search.colorL1 : search.colorL2
            onTintChanged: requestPaint()
            onPaint: {
                var g = getContext("2d")
                g.clearRect(0, 0, width, height)
                g.strokeStyle = tint
                g.lineWidth = 2
                g.beginPath()
                g.arc(9, 9, 7, 0, Math.PI * 2, false)
                g.stroke()
                g.beginPath()
                g.moveTo(14, 14)
                g.lineTo(20, 20)
                g.stroke()
            }
        }
        Text {
            id: barText
            x: 44
            width: parent.width - x - (clearButton.visible ? clearButton.width : 14)
            anchors.verticalCenter: parent.verticalCenter
            elide: Text.ElideRight
            text: (search.active ? search.query : PmText.t("Search")) + pmLang
            color: search.active ? search.colorL1 : search.colorL2
            font.family: search.fontFamily
            font.pixelSize: search.sizeM
            font.weight: Font.Light
        }
        MouseArea {
            id: pill
            anchors.fill: parent
            onClicked: search.openKeyboard()
        }
        Item {
            id: clearButton
            objectName: "patchmanSearchClear"
            visible: search.active
            width: 44
            height: parent.height
            anchors.right: parent.right
            // Drawn: the player's font has no "×" glyph.
            Rectangle {
                anchors.centerIn: parent
                width: 18
                height: 2
                radius: 1
                rotation: 45
                color: search.colorL2
                antialiasing: true
            }
            Rectangle {
                anchors.centerIn: parent
                width: 18
                height: 2
                radius: 1
                rotation: -45
                color: search.colorL2
                antialiasing: true
            }
            MouseArea {
                id: clearArea
                anchors.fill: parent
                onClicked: search.clear()
            }
        }
    }
}
