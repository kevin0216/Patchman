import QtQuick 2.3
import "qrc:/components"
import "qrc:/parts"
import "qrc:/framework"
import "qrc:/"
import "NetText.js" as Tn

// NW-ZX300 port r16: YouTube Music, in Sony's list style (r19: optionally signed in, see SignInView). netplayd reads YouTube
// Music's own page layout (home, search, albums, playlists, artists) and this page shows it as
// Sony's list: a category label per section ("Quick picks", "Albums", …) and rows with artwork,
// title and the line under it. A song plays (from an album or playlist, the rest of it follows;
// from Home or search, YouTube Music's radio of it); anything else opens its page. Search uses
// Sony's keyboard, or Patchman's Zhuyin keyboard (the one the list search last used).
// Back: the keyboard, then a row's options, then Now Playing (its Up next first), then the
// sign-in view, then the page before, then this page.
// r24: Recently played, Favorites and search history (netplayd's library.rs) on Home; press and
// hold a row for Play next, Add to queue and favorites; pages slide in, Now Playing slides up.
Rectangle {
    id: panel
    objectName: "patchmanNetMusic"
    property var net: null
    signal closed()
    signal soundSettings()   // r39: Options ▸ Sound settings on Now Playing (NetHome opens them)
    signal soundDrag(real lift)                  // r39: Now Playing dragged up (NetHome: Sony's slide)
    property var dialogs: null                   // r39: Sony's dialog manager (Now Playing's options)
    signal systemSettings()                      // r39: Options ▸ Settings
    signal soundDragEnd(real lift, real speed)
    signal openWifi()                            // r40: the Wi-Fi page (NetHome opens it)
    function showPlayerOptions() { if (showNow) nowPlaying.showPlayerOptions() }
    // r39: the player options are open on Now Playing (NetHome gets Sony's player screen ready under
    // the page, so Sound settings slides in at once)
    readonly property bool soundMenuOpen: showNow && nowPlaying.soundMenuOpen
    // r39: Now Playing in front at once, without its own slide (Sony's swipe up from Home moves it)
    function showNowAtOnce() { nowPlaying.animate = false; showNow = true; settleNow.restart() }
    // r41: Now Playing alone over Sony's screen (NetHome.nowFromSony: Sony's go-to-player button with
    // the page closed). nowBelow(), before the page shows: Now Playing at the page's bottom edge, the
    // page see-through and its own parts hidden; nowUp(), once it shows: Now Playing slides up with
    // its own Behavior (240 ms OutCubic) over Sony's screen, and the page's parts are back under it
    // once it is up (or as soon as it goes down)
    property bool nowAlone: false
    function nowBelow() { settleNow.stop(); nowPlaying.animate = false; showNow = false; nowAlone = true }
    function nowUp() { nowPlaying.animate = true; showNow = true; if (nowPlaying.y <= 0) nowAlone = false }
    color: nowAlone ? "transparent" : viewstyle.bgcolor.D1
    // r39: nothing of the page over Sony's navigation bar under it (Now Playing slides up from the
    // page's bottom edge and is pulled down past it), as Sony's grid clips its own screens
    clip: true
    property var pages: []           // the stack: page JSON objects (or {loading} / {error})
    readonly property var page: pages.length ? pages[pages.length - 1] : null
    property bool showNow: false
    property bool showSignIn: false
    MouseArea { anchors.fill: parent }
    onShowSignInChanged: {
        if (showSignIn) { signIn.shown(); return }
        signIn.hidden()
        // signed in or out: Home is the owner's own now (or no longer)
        if (signIn.changed && pages.length && pages[0].kind === "home") { pages = []; load("home", "", "YouTube Music") }
    }

    function shown() {
        if (pages.length === 0) load("home", "", "YouTube Music")
    }
    function back() {
        if (ime || zhuyin) { closeKeyboard(); return false }
        if (options.open) { options.close(); return false }
        if (showNow) { if (nowPlaying.back()) showNow = false; return false }
        if (showSignIn) { showSignIn = false; return false }
        if (pages.length > 1) { var p = pages.slice(0, pages.length - 1); slide(-1); pages = p; return false }
        return true
    }
    // ---- page motion: a new page comes in from the right, Back brings the one before from the left
    property int slideFrom: 0
    function slide(dir) { slideFrom = dir; slideIn.restart() }
    ParallelAnimation {
        id: slideIn
        NumberAnimation { target: list; property: "x"; from: panel.slideFrom * 72; to: 0; duration: 200; easing.type: Easing.OutCubic }
        NumberAnimation { target: list; property: "opacity"; from: 0; to: 1; duration: 200; easing.type: Easing.OutQuad }
    }
    function load(kind, arg, title, keyboardIfEmpty) {
        var stub = { loading: true, title: title, kind: kind, arg: arg, sections: [] }
        var p = pages.slice(0)
        p.push(stub)
        if (p.length > 1) slide(1)
        pages = p
        net.requestPage(kind, arg, function (result) {
            // replace the stub (if it is still on the stack) with what arrived
            var i = panel.pages.indexOf(stub)
            if (i < 0) return
            if (!result.title || kind === "home") result.title = title
            // (an answer that never came has no kind of its own: Try again asks for the same page)
            if (!result.kind) { result.kind = kind; result.arg = arg }
            var q = panel.pages.slice(0)
            q[i] = result
            panel.pages = q
            if (i === q.length - 1) panel.slide(0)
            // the search history is empty: straight to the keyboard
            if (keyboardIfEmpty && i === q.length - 1 && !result.error && panel.itemCount(result) === 0) panel.openKeyboard()
        })
    }
    function itemCount(pg) {
        var n = 0, secs = pg.sections || []
        for (var s = 0; s < secs.length; s++) n += (secs[s].items || []).length
        return n
    }
    function openSearch() { load("library", "searches", "Search", true) }
    function openLibrary(which, title) { load("library", which, title) }
    // r41: a shelf's whole list (netplayd's "more" page: the artist's discography), titled as the shelf
    function showAll(si) {
        var sec = page && page.sections ? page.sections[si] : null
        if (sec && sec.more) load("more", sec.more, sec.title)
    }
    // r41: the search field over a search's results: the keyboard with that search in it, to change
    // it and search again (the new search takes the place of this one)
    function editSearch() { if (page && page.kind === "search") openKeyboard(page.arg, true) }
    // r40: Try again. The failed page is read before it leaves the stack (taken off first, `page` was
    // the page under it, or nothing on Home: the button did nothing there)
    function reload() {
        var failed = page
        if (!failed || failed.loading) return
        pages = pages.slice(0, pages.length - 1)
        load(failed.kind, failed.arg, failed.title)
    }
    function openItem(si, ii) {
        var it = page.sections[si].items[ii]
        if (it.k === "search") { load("search", it.t, it.t); return }
        if (it.v) {
            net.play(page.id, si, ii)
            showNow = true
            return
        }
        if (it.b) load("browse", it.b, it.t)
    }

    // The rows of the current page: [kind, …]: "top" (album/playlist header), "search", "h" (a
    // section's label), "i" (an item, with its section and index).
    readonly property var rows: {
        var r = []
        if (!page) return r
        if (page.kind === "home") {
            r.push({ type: "search" })
            r.push({ type: "account" })
            r.push({ type: "lib", key: "recent", title: "Recently played" })
            r.push({ type: "lib", key: "favorites", title: "Favorites" })
        }
        var searches = page.kind === "library" && page.arg === "searches"
        if (searches) r.push({ type: "newsearch" })
        // r41: a search's results start with the search itself, as a search field: a tap edits it
        if (page.kind === "search") r.push({ type: "query" })
        if (page.kind === "browse" && (page.art || page.subtitle)) r.push({ type: "top" })
        var secs = page.sections || []
        for (var s = 0; s < secs.length; s++) {
            if (secs[s].title) r.push({ type: "h", title: secs[s].title })
            var items = secs[s].items || []
            for (var i = 0; i < items.length; i++) r.push({ type: "i", si: s, ii: i, item: items[i] })
            // r41: an artist's Albums and Singles & EPs show YouTube's latest 10: Show all after them
            if (secs[s].more) r.push({ type: "more", si: s })
        }
        if (searches && itemCount(page) > 0) r.push({ type: "clearsearch" })
        return r
    }

    // ---- a row's options ------------------------------------------------------------------------
    // A row's options: Play next, Add to queue and favourites (r24); a search's: forget it.
    function optionsOf(it) {
        var opts = []
        if (!it) return opts
        if (it.k === "search") opts.push({ label: Tn.t("Remove from search history"), action: "forget", icon: "" })
        else {
            var playable = !!it.v || it.k === "album" || it.k === "single" || it.k === "ep" || it.k === "playlist"
            if (playable) {
                opts.push({ label: Tn.t("Play next"), action: "next", icon: "qrc:/ic_option_add_to_playlists.png" })
                opts.push({ label: Tn.t("Add to queue"), action: "queue", icon: "qrc:/ic_option_add_to_playlists.png" })
            }
            if (it.v || it.b) opts.push({ label: Tn.t(it.fav ? "Remove from favorites" : "Add to favorites"), action: "fav", icon: "qrc:/ic_option_add_to_bookmark.png" })
        }
        return opts
    }
    function showOptions(si, ii) { showOptionsFor(page, si, ii, null) }
    // r39: the options of a row of any page netplayd sent (this panel's, or Favorites beside Now
    // Playing); `done(action, item)` is told what was chosen when the page is not this panel's
    function showOptionsFor(pg, si, ii, done) {
        if (!pg || !pg.sections || !pg.sections[si]) return
        var it = pg.sections[si].items[ii]
        var opts = optionsOf(it)
        if (!opts.length) return
        optionsFor = { si: si, ii: ii, pageId: pg.id, page: pg, done: done }
        options.show(it.t, opts)
    }
    property var optionsFor: null
    function chooseOption(action) {
        var o = optionsFor
        if (!o) return
        var own = !!page && page.id === o.pageId
        var pg = own ? page : o.page
        var it = pg.sections[o.si].items[o.ii]
        if (action === "next" || action === "queue") net.rowQueue(pg.id, o.si, o.ii, action === "next")
        else if (action === "fav") net.rowFavorite(pg.id, o.si, o.ii)
        else if (action === "forget") net.forgetSearch(it.t)
        if (!own) {
            if (o.done) o.done(action, it)
            return
        }
        if (action === "fav") {
            // on the Favorites page a removed row goes; elsewhere the row remembers
            var onFavorites = page.kind === "library" && page.arg === "favorites"
            replaceItem(o.si, o.ii, onFavorites && it.fav ? null : mark(it, !it.fav))
        } else if (action === "forget") {
            replaceItem(o.si, o.ii, null)
        }
    }
    function mark(it, fav) { var c = {}; for (var k in it) c[k] = it[k]; c.fav = fav; return c }
    // a changed (or, with null, removed) row of the current page
    property real keepY: -1
    function replaceItem(si, ii, item) {
        keepY = list.contentY
        var pg = {}, k
        for (k in page) pg[k] = page[k]
        pg.sections = page.sections.slice(0)
        var sec = {}
        for (k in pg.sections[si]) sec[k] = pg.sections[si][k]
        sec.items = sec.items.slice(0)
        if (item) sec.items[ii] = item; else sec.items.splice(ii, 1)
        pg.sections[si] = sec
        var p = pages.slice(0)
        p[p.length - 1] = pg
        pages = p
    }
    function clearSearchHistory() {
        net.clearSearches()
        var pg = {}
        for (var k in page) pg[k] = page[k]
        pg.sections = []
        var p = pages.slice(0)
        p[p.length - 1] = pg
        pages = p
    }

    ScreenTitleArea {
        id: titleArea
        objectName: "patchmanNetMusicTitle"
        z: 11
        // netplayd's page titles ("Home", "Recently played"…) are English: tm() translates them
        titleText: (panel.showSignIn ? Tn.t("YouTube Sign-in") : panel.page ? (panel.page.kind === "search" ? "“" + panel.page.arg + "”" : Tn.tm(panel.page.title) || Tn.t("YouTube Music")) : Tn.t("YouTube Music")) + viewstyle.empty_string
        // r39: no back button in the title (Sony's own Back, at the bottom, goes back)
        visibleMusicLibraryTopicon: false
        fontWeight: Font.Light
        visible: !panel.nowAlone        // r41
    }

    ListView {
        id: list
        objectName: "patchmanNetMusicList"
        anchors.top: titleArea.bottom
        anchors.bottom: nowBar.visible ? nowBar.top : parent.bottom
        width: 480
        clip: true
        boundsBehavior: Flickable.StopAtBounds
        maximumFlickVelocity: 8000
        pixelAligned: true      // r41: rows on whole pixels as they move (no text shimmer)
        model: panel.rows
        visible: !panel.nowAlone && panel.page && !panel.page.loading && !panel.page.error
        // a new page starts at its top; a row changed in place (favourite, removed) keeps the place
        onModelChanged: {
            if (panel.keepY >= 0) { contentY = Math.min(panel.keepY, Math.max(0, contentHeight - height)); panel.keepY = -1 }
            else positionViewAtBeginning()
        }
        delegate: Loader {
            width: 480
            sourceComponent: modelData.type === "top" ? topRow : modelData.type === "search" || modelData.type === "newsearch" || modelData.type === "query" ? searchRow
                : modelData.type === "account" ? accountRow : modelData.type === "lib" ? libRow : modelData.type === "clearsearch" ? clearRow
                : modelData.type === "more" ? moreRow : itemRow
            property var row: modelData
        }
    }
    Component {
        id: itemRow
        NetRow {
            header: row.type === "h"
            // section labels: YouTube's own (in Sony's language), or netplayd's library ones (tm)
            title: row.type === "h" ? Tn.tm(row.title) + viewstyle.empty_string : (row.item.t || "")
            subtitle: row.type === "h" ? "" : (row.item.s || "")
            art: row.type === "h" ? "" : (row.item.art || "")
            kind: row.type === "h" ? "" : (row.item.k || "")
            onTapped: panel.openItem(row.si, row.ii)
            onHeld: panel.showOptions(row.si, row.ii)
            options: row.type !== "h" && panel.optionsOf(row.item).length > 0
            onContext: panel.showOptions(row.si, row.ii)
        }
    }
    Component {
        id: libRow
        Item {
            width: 480
            height: 85
            Image { anchors.fill: parent; visible: libArea.pressed; source: "qrc:/list_full_pressed.png" }
            // r39: drawn in the search and account rows' stroke. (r25 used Sony's images: its
            // library's Recently added filter is a 220 x 88 tile, mostly off the row, and its
            // "add to bookmark" option icon carries a plus.) Recently played: a clock with an arrow
            // turning back; Favorites: a heart.
            Canvas {
                objectName: "patchmanNetLibIcon_" + row.key
                x: 26
                anchors.verticalCenter: parent.verticalCenter
                width: 34
                height: 34
                property string key: row.key
                onPaint: {
                    var c = getContext("2d")
                    c.clearRect(0, 0, width, height)
                    c.strokeStyle = "white"
                    c.fillStyle = "white"
                    c.lineWidth = 3
                    c.lineCap = "round"
                    c.beginPath()
                    if (key === "recent") {
                        // the face, open at the upper left where the arrow comes round
                        c.arc(18, 18, 13, Math.PI * 1.15, Math.PI * 2.9, false); c.stroke()
                        c.beginPath(); c.moveTo(18, 11); c.lineTo(18, 18); c.lineTo(23, 22); c.stroke()
                        c.beginPath(); c.moveTo(2, 9); c.lineTo(10, 9); c.lineTo(5, 16); c.closePath(); c.fill()
                    } else {
                        // a heart: the classic curve (x = 16 sin³t, y = 13 cos t − 5 cos 2t − 2 cos 3t
                        // − cos 4t) as one closed outline (r25's four curves left a stroke down the middle)
                        c.lineJoin = "round"
                        for (var i = 0; i <= 60; i++) {
                            var t = i / 60 * Math.PI * 2
                            var hx = 16 * Math.pow(Math.sin(t), 3)
                            var hy = 13 * Math.cos(t) - 5 * Math.cos(2 * t) - 2 * Math.cos(3 * t) - Math.cos(4 * t)
                            var px = 17 + hx * 0.9, py = 15.5 - hy * 0.9
                            if (i === 0) c.moveTo(px, py); else c.lineTo(px, py)
                        }
                        c.closePath()
                        c.stroke()
                    }
                }
            }
            SCmnLabel {
                x: 104
                height: parent.height
                verticalAlignment: Text.AlignVCenter
                text: Tn.t(row.title) + viewstyle.empty_string
                color: viewstyle.textcolor.L1
                font.pixelSize: viewstyle.textsize.L
                font.weight: Font.Light
            }
            Rectangle { anchors.bottom: parent.bottom; width: parent.width; height: 1; color: "#333333" }
            MouseArea { id: libArea; objectName: "patchmanNetLib_" + row.key; anchors.fill: parent; onClicked: panel.openLibrary(row.key, row.title) }
        }
    }
    Component {
        id: clearRow
        Item {
            width: 480
            height: 85
            Image { anchors.fill: parent; visible: clearArea.pressed; source: "qrc:/list_full_pressed.png" }
            SCmnLabel {
                x: 104
                height: parent.height
                verticalAlignment: Text.AlignVCenter
                text: Tn.t("Clear search history") + viewstyle.empty_string
                color: viewstyle.textcolor.L2
                font.pixelSize: viewstyle.textsize.M
                font.weight: Font.Light
            }
            MouseArea { id: clearArea; objectName: "patchmanNetClearSearches"; anchors.fill: parent; onClicked: panel.clearSearchHistory() }
        }
    }
    // r41: Show all, after an artist shelf's rows (as Clear search history after the searches): its
    // whole list on a page of its own, in the same rows
    Component {
        id: moreRow
        Item {
            width: 480
            height: 85
            Image { anchors.fill: parent; visible: moreArea.pressed; source: "qrc:/list_full_pressed.png" }
            SCmnLabel {
                x: 104
                height: parent.height
                verticalAlignment: Text.AlignVCenter
                text: Tn.t("Show all") + viewstyle.empty_string
                color: viewstyle.textcolor.L2
                font.pixelSize: viewstyle.textsize.M
                font.weight: Font.Light
            }
            Rectangle { anchors.bottom: parent.bottom; width: parent.width; height: 1; color: "#333333" }
            MouseArea { id: moreArea; objectName: "patchmanNetShowAll_" + row.si; anchors.fill: parent; onClicked: panel.showAll(row.si) }
        }
    }
    Component {
        id: searchRow
        Item {
            width: 480
            height: 85
            Image { anchors.fill: parent; visible: searchArea.pressed; source: "qrc:/list_full_pressed.png" }
            Canvas {
                x: 26
                anchors.verticalCenter: parent.verticalCenter
                width: 34
                height: 34
                onPaint: {
                    var c = getContext("2d")
                    c.clearRect(0, 0, width, height)
                    c.strokeStyle = "white"
                    c.lineWidth = 3
                    c.beginPath(); c.arc(14, 14, 10, 0, Math.PI * 2, false); c.stroke()
                    c.beginPath(); c.moveTo(21.5, 21.5); c.lineTo(31, 31); c.stroke()
                }
            }
            SCmnLabel {
                x: 104
                width: 356
                height: parent.height
                verticalAlignment: Text.AlignVCenter
                elide: Text.ElideRight
                // r41: on a search's results, the search itself (YouTube's search field shows it)
                text: row.type === "query" ? (panel.page ? panel.page.arg : "")
                    : Tn.t(row.type === "newsearch" ? "New search" : "Search") + viewstyle.empty_string
                color: viewstyle.textcolor.L1
                font.pixelSize: viewstyle.textsize.L
                font.weight: Font.Light
            }
            Rectangle { anchors.bottom: parent.bottom; width: parent.width; height: 1; color: "#333333" }
            MouseArea {
                id: searchArea
                objectName: row.type === "newsearch" ? "patchmanNetNewSearch" : row.type === "query" ? "patchmanNetEditSearch" : "patchmanNetSearch"
                anchors.fill: parent
                onClicked: if (row.type === "newsearch") panel.openKeyboard(); else if (row.type === "query") panel.editSearch(); else panel.openSearch()
            }
        }
    }
    Component {
        id: accountRow
        Item {
            width: 480
            height: 85
            readonly property bool attention: !!panel.net && panel.net.signedIn && (panel.net.needPrepare || panel.net.message.indexOf("updated its player") >= 0)
            Image { anchors.fill: parent; visible: accountArea.pressed; source: "qrc:/list_full_pressed.png" }
            Canvas {
                // a person: head and shoulders, in the search row's stroke
                x: 26
                anchors.verticalCenter: parent.verticalCenter
                width: 34
                height: 34
                onPaint: {
                    var c = getContext("2d")
                    c.clearRect(0, 0, width, height)
                    c.strokeStyle = "white"
                    c.lineWidth = 3
                    c.beginPath(); c.arc(17, 11, 7, 0, Math.PI * 2, false); c.stroke()
                    c.beginPath(); c.arc(17, 34, 13, Math.PI * 1.05, Math.PI * 1.95, false); c.stroke()
                }
            }
            SCmnLabel {
                id: accountTitle
                x: 104
                y: 8
                width: 340
                height: 36
                verticalAlignment: Text.AlignVCenter
                elide: Text.ElideRight
                text: (!panel.net || !panel.net.signedIn ? Tn.t("Sign in")
                    : panel.net.account ? panel.net.account : Tn.t("Signed in")) + viewstyle.empty_string
                color: viewstyle.textcolor.L1
                font.pixelSize: viewstyle.textsize.L
                font.weight: Font.Light
            }
            SCmnLabel {
                x: 104
                anchors.top: accountTitle.bottom
                width: 340
                height: 32
                verticalAlignment: Text.AlignVCenter
                elide: Text.ElideRight
                text: Tn.t(!panel.net || !panel.net.signedIn ? "From your phone or computer"
                    : parent.attention ? "YouTube updated its player: refresh" : "Signed in to YouTube") + viewstyle.empty_string
                color: parent.attention ? "#ff8a80" : viewstyle.textcolor.L2
                font.pixelSize: viewstyle.textsize.S
                font.weight: Font.Light
            }
            Rectangle { anchors.bottom: parent.bottom; width: parent.width; height: 1; color: "#333333" }
            MouseArea { id: accountArea; objectName: "patchmanNetAccount"; anchors.fill: parent; onClicked: panel.showSignIn = true }
        }
    }
    Component {
        id: topRow
        Item {
            width: 480
            height: 156
            Item {
                x: 20
                y: 14
                width: 128
                height: 128
                clip: true
                Image { anchors.fill: parent; source: "qrc:/ic_music_library_list_substitute_jacket_picture.png"; visible: topCover.status !== Image.Ready }
                Image { id: topCover; anchors.fill: parent; source: panel.page.art || ""; fillMode: Image.PreserveAspectCrop; asynchronous: true; smooth: true }
            }
            Column {
                x: 166
                y: 14
                width: 296
                SCmnLabel {
                    width: parent.width
                    wrapMode: Text.WordWrap
                    maximumLineCount: 2
                    elide: Text.ElideRight
                    text: panel.page.title || ""
                    color: viewstyle.textcolor.L1
                    font.pixelSize: viewstyle.textsize.L
                    font.weight: Font.Light
                }
                SCmnLabel {
                    width: parent.width
                    wrapMode: Text.WordWrap
                    maximumLineCount: 3
                    elide: Text.ElideRight
                    text: panel.page.subtitle || ""
                    color: viewstyle.textcolor.L2
                    font.pixelSize: viewstyle.textsize.S
                    font.weight: Font.Light
                }
            }
            Image { anchors.bottom: parent.bottom; source: "qrc:/assets/images/separator_sub.png" }
        }
    }
    SCmnScrollIndicator {
        anchors { top: list.top; bottom: list.bottom; right: list.right; rightMargin: 4 }
        z: 10
        flickable: list
        visible: list.visible && list.height < list.contentHeight
    }

    // loading, empty and error states
    Column {
        anchors.centerIn: list
        spacing: 24
        visible: !panel.nowAlone && panel.page !== null && (panel.page.loading || !!panel.page.error || panel.rows.length === 0)
        SCmnLabel {
            width: 440
            horizontalAlignment: Text.AlignHCenter
            wrapMode: Text.WordWrap
            text: (!panel.page ? "" : Tn.t(panel.page.loading ? "Loading…"
                : panel.page.error ? (net.online ? "YouTube Music did not answer." : "Connect to Wi-Fi to use YouTube Music.")
                : "Nothing here.")) + viewstyle.empty_string
            color: viewstyle.textcolor.L2
            font.pixelSize: viewstyle.textsize.M
            font.weight: Font.Light
        }
        GeneralSimpleButton {
            objectName: "patchmanNetTryAgain"
            anchors.horizontalCenter: parent.horizontalCenter
            visible: panel.page !== null && !!panel.page.error
            height: 58
            minimum_width: 240
            maximum_width: 240
            text: Tn.t("Try again") + viewstyle.empty_string
            text_size: viewstyle.textsize.M
            text_weight: Font.Light
            onClicked: panel.reload()
        }
    }

    NowBar {
        id: nowBar
        anchors.bottom: parent.bottom
        net: panel.net
        visible: !!panel.net && panel.net.active && !panel.showNow
        onTapped: panel.showNow = true
    }
    // r39: Sony's line above the navigation bar, as on Sony's own lists (Albums, Songs, …)
    Image {
        objectName: "patchmanNetBottomSeparator"
        anchors.bottom: parent.bottom
        anchors.left: parent.left
        z: 16
        source: "qrc:/assets/images/separator_main.png"
        visible: !panel.nowAlone        // r41
    }
    SignInView {
        id: signIn
        anchors.top: titleArea.bottom
        anchors.bottom: parent.bottom
        width: parent.width
        z: 15
        net: panel.net
        visible: panel.showSignIn && !panel.nowAlone
    }
    NowPlaying {
        id: nowPlaying
        width: parent.width
        height: parent.height
        z: 20
        net: panel.net
        onDismissed: panel.showNow = false
        onSoundSettings: panel.soundSettings()
        onSoundDrag: panel.soundDrag(lift)
        dialogs: panel.dialogs
        onSystemSettings: panel.systemSettings()
        onSoundDragEnd: panel.soundDragEnd(lift, speed)
        // an album or playlist picked in Favorites beside Now Playing: open here
        onBrowse: { panel.showNow = false; panel.load("browse", id, title) }
        // r39: a Favorites row's options (its context button): read the list again after a change
        onRowOptions: panel.showOptionsFor(page, si, ii, function (action) { if (action === "fav") nowPlaying.refreshFavorites() })
        // opened again (even before the last dismissal finished sliding): from the top
        // (r41: going down, the page's parts are under it again)
        Connections { target: panel; onShowNowChanged: if (panel.showNow) nowPlaying.pull = 0; else panel.nowAlone = false }
        // slides up from the bottom, as Sony's player screen comes in
        y: panel.showNow ? 0 : height
        visible: y < height
        onYChanged: if (y <= 0 && panel.nowAlone) panel.nowAlone = false    // r41: up: the page under it
        // r39: placed at once when it gets its size (the page is made at height 0, then sized: the slide
        // showed it shrinking away as the page opened); it slides only after that
        property bool animate: false
        onHeightChanged: if (height > 0 && !animate) settleNow.start()
        Timer { id: settleNow; interval: 1; onTriggered: nowPlaying.animate = true }
        Behavior on y { enabled: nowPlaying.animate; NumberAnimation { duration: 240; easing.type: Easing.OutCubic } }
    }
    // r40: Wi-Fi off or not connected: the page says so, with a button to the Wi-Fi page; a page
    // that failed meanwhile is read again once Wi-Fi is back
    NetNoWifi {
        id: noWifi
        visible: shown && !panel.nowAlone   // r41
        onOpenWifi: panel.openWifi()
        onConnectedAgain: if (panel.page && panel.page.error) panel.reload()
    }
    RowOptions {
        id: options
        anchors.fill: parent
        z: 30
        onChosen: panel.chooseOption(action)
    }

    // ---- search keyboard: Sony's, or Patchman's Zhuyin (as the list search) -------------------
    property var ime: null
    property var imeToggle: null
    property var zhuyin: null
    property var imeComponent: null
    property var zhuyinComponent: null
    property var keyComponent: null
    property string keyboardMode: "sony"
    property string keyboardModeUrl: "file:///data/sony-peq/runtime/search-keyboard.txt"
    function windowRoot() {
        var root = panel
        while (root.parent) root = root.parent
        return root
    }
    // r41: the keyboards go beside the page (NetHome puts it on Sony's main window, the window's root;
    // keyboardZ places them among the page's neighbours)
    function keyboardHost() { return panel.parent || windowRoot() }
    function readKeyboardMode() {
        var x = new XMLHttpRequest()
        x.onreadystatechange = function () {
            if (x.readyState !== XMLHttpRequest.DONE) return
            var mode = String(x.responseText).replace(/\s+/g, "")
            if (mode === "zhuyin" || mode === "sony") panel.keyboardMode = mode
        }
        x.open("GET", keyboardModeUrl + "?r=" + Date.now())
        x.send()
    }
    function setKeyboardMode(mode) {
        keyboardMode = mode
        var x = new XMLHttpRequest()
        x.open("PUT", keyboardModeUrl)
        x.send(mode + "\n")
    }
    Component.onCompleted: readKeyboardMode()
    function prepareZhuyin() {
        if (zhuyinComponent && keyComponent) return true
        var c = Qt.createComponent(Qt.resolvedUrl("../search/ZhuyinKeyboard.qml"))
        var k = Qt.createComponent(Qt.resolvedUrl("../search/ZhuyinKey.qml"))
        if (c.status !== Component.Ready || k.status !== Component.Ready) return false
        zhuyinComponent = c
        keyComponent = k
        return true
    }
    // r41: `replace`: an edited search (editSearch) takes the place of the results it edits, so Back
    // goes to the page before them, not to the old results
    function search(text, replace) {
        var q = String(text).replace(/^\s+|\s+$/g, "")
        if (!q.length) return
        if (replace && page && page.kind === "search") pages = pages.slice(0, pages.length - 1)
        load("search", q, q)
    }
    // r41: the keyboard's OK, either keyboard (whether it edits a search is read before it closes)
    function accept(value) {
        var replace = editing
        closeKeyboard()
        search(value, replace)
    }
    // r41: the keyboard opens with `text` in it (an executed search to change: editSearch), the
    // cursor after it; empty for a new search
    property bool editing: false
    property string editText: ""
    // r41: the keyboards go on the window just above the page and its touch areas over Sony's
    // buttons (z + 0.5, NetHome), under Sony's popup, dialog and overlay layers (z 2, NetHome's
    // pageHost), so Sony's volume popup opens over them as over the page (z 1000 before)
    readonly property real keyboardZ: z + 0.9
    function openKeyboard(text, replace) {
        if (ime || zhuyin) return
        editText = text || ""
        editing = !!replace
        if (keyboardMode === "zhuyin" && prepareZhuyin()) openZhuyin(editText)
        else openSony(editText)
    }
    function openSony(text) {
        if (!imeComponent) {
            var c = Qt.createComponent("qrc:/components/ImePanelPopup.qml")
            if (c.status !== Component.Ready) { console.log("[PatchmanNet] keyboard unavailable: " + c.errorString()); return }
            imeComponent = c
        }
        var root = keyboardHost()
        var popup = imeComponent.createObject(root, { imeType: "", initInputContent: text, inputMaxLength: 64, hasVolumeBar: true })
        if (!popup) return
        ime = popup
        popup.z = keyboardZ
        for (var i = 0; i < popup.children.length; i++)
            if ("properties" in popup.children[i]) popup.children[i].visible = false
        popup.inputTitle = Tn.t("Search YouTube Music")
        // r41: Sony's input field (its TextInput, bound to initInputContent) with the cursor after the
        // search being edited (setting the title above starts Sony's input panel on that field)
        if (text) cursorToEnd(popup, 0)
        popup.okButtonClicked.connect(function (value) { panel.accept(value) })
        popup.cancelButtonClicked.connect(function () { panel.closeKeyboard() })
        if (prepareZhuyin()) {
            var origin = popup.mapToItem(null, 0, 0)
            var toggle = keyComponent.createObject(popup, { label: "注音", labelSize: 24, framed: true,
                                                            x: root.width - 152 - origin.x, y: 342 - origin.y, width: 144, height: 58 })
            if (toggle) {
                toggle.z = 1001
                toggle.tapped.connect(function () {
                    // (r41: an edited search goes along to the other keyboard)
                    var text = panel.editText, replace = panel.editing
                    panel.closeKeyboard()
                    panel.setKeyboardMode("zhuyin")
                    panel.editText = text
                    panel.editing = replace
                    panel.openZhuyin(text)
                })
                imeToggle = toggle
            }
        }
    }
    function openZhuyin(text) {
        var root = keyboardHost()
        var top = 54
        var z = zhuyinComponent.createObject(root, { text: text, x: 0, y: top, width: root.width, height: root.height - top })
        if (!z) { openSony(text); return }
        z.z = keyboardZ
        zhuyin = z
        z.accepted.connect(function (value) { panel.accept(value) })
        z.canceled.connect(function () { panel.closeKeyboard() })
        z.sonyKeyboard.connect(function (value) {
            var replace = panel.editing
            panel.closeKeyboard()
            panel.setKeyboardMode("sony")
            panel.editText = value
            panel.editing = replace
            panel.openSony(value)
        })
    }
    // r41: the cursor of the first text field under `item` after its text
    function cursorToEnd(item, depth) {
        if (!item || depth > 6) return false
        if (item.cursorPosition !== undefined && typeof item.text === "string") { item.cursorPosition = item.text.length; return true }
        for (var i = 0; i < item.children.length; i++) if (cursorToEnd(item.children[i], depth + 1)) return true
        return false
    }
    function closeKeyboard() {
        var popup = ime, toggle = imeToggle, z = zhuyin
        ime = null
        imeToggle = null
        zhuyin = null
        editing = false
        editText = ""
        if (toggle) toggle.destroy()
        if (popup) popup.destroy()
        if (z) z.destroy()
    }
    Component.onDestruction: { closeKeyboard(); if (showSignIn && net) net.signInStop() }
    // the page closed or left (another screen): the sign-in page on the Wi-Fi closes with it
    onVisibleChanged: if (!visible && showSignIn) showSignIn = false
}
