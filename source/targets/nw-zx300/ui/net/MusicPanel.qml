import QtQuick 2.3
import "qrc:/components"
import "qrc:/parts"
import "qrc:/framework"
import "qrc:/"
import "NetText.js" as Tn
import "../common"
import "../common/ListEdges.js" as Edges
import "../common/OptionMarks.js" as Marks

// NW-ZX300 port r16: YouTube Music, in Sony's list style (r19: optionally signed in, see SignInView). netplayd reads YouTube
// Music's own page layout (home, search, albums, playlists, artists) and this page shows it as
// Sony's list: a category label per section ("Quick picks", "Albums", …) and rows with artwork,
// title and the line under it. A song plays (from an album or playlist, the rest of it follows;
// from Home or search, YouTube Music's radio of it); anything else opens its page. Search uses
// Sony's text popup, with the keyboards checked in Settings (r42: ui/search/PopupKeyboards.qml).
// Back: the keyboard, then a row's options, then Now Playing (its Up next first), then the
// sign-in view, then the page before, then this page.
// r24: Recently played, Favorites and search history (netplayd's library.rs) on Home; press and
// hold a row for Play next, Add to queue and favorites; pages slide in, Now Playing slides up.
// r45 (owner's request): from page to page with Sony's own transition, as between Sony's lists (level).
// r42: a search's results under "Search Result", the search pinned over them (searchField); Home at
// once from netplayd's cache, then its fresh versions in its place (arrived); the sign-in view made
// when it first opens.
// r46 (owner: "add a feature that can offline play, add an option to download music for offline
// listening"; "Download can be whole album download or single song download. If download as whole
// album, then make it have album view"): a row's options download its song, or an album's or
// playlist's songs as that album; an album or playlist page has a row to download it whole. Home's
// Downloads (netplayd's offline.rs, on the Walkman's storage) lists what is downloading, the albums
// and playlists (each opening its own page, as the album's: its artwork, title and artist over its
// songs) and the songs downloaded on their own; they play without the network. Without the network
// (owner: "add a entry that can access offline music above no internet notice"), Downloads is above
// NetNoWifi's notice and above a page's "did not answer" (DownloadsEntry).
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
        // r42: the sign-in view is made the first time it opens (signInLoader)
        if (showSignIn) { signInLoader.active = true; if (signInLoader.item) signInLoader.item.shown(); return }
        var view = signInLoader.item
        if (!view) return
        view.hidden()
        // signed in or out: Home is the owner's own now (or no longer)
        if (view.changed && pages.length && pages[0].kind === "home") { pages = []; load("home", "", "YouTube Music") }
    }

    function shown() {
        if (pages.length === 0) load("home", "", "YouTube Music")
        else if (reloadOnShow) refreshAll()
    }
    function back() {
        if (levelMoving) levelStop()         // r45: a change still fading in is made first
        if (ime) { closeKeyboard(); return false }
        if (options.open) { options.close(); return false }
        if (showNow) { if (nowPlaying.back()) showNow = false; return false }
        if (showSignIn) { showSignIn = false; return false }
        if (pages.length > 1) {
            level(function () {
                panel.pages = panel.pages.slice(0, panel.pages.length - 1)
                if (panel.page && panel.page.netStale) panel.refreshTop()   // r43: read again since the network changed
            })
            return false
        }
        return true
    }
    // r43: the network changed (NetHome.networkCheck: Wi-Fi connected again, or to another network
    // or address; netplayd saw a change or started again): the whole page is read again. Shown: at
    // once, the page in front in its place (its rows stay until the fresh version is in, as Home's
    // later versions do; one still waiting from before the change, or one that failed, is asked for
    // anew with "Loading…"), the pages under it when Back brings them back; Up next and Favorites
    // too if open. Hidden: all of it when the page is next shown. A refresh that fails leaves the
    // rows as they were, marked stale (read again once Wi-Fi is back: NetNoWifi).
    property bool reloadOnShow: false
    function networkChanged() {
        if (!pages.length) return
        if (!visible) { reloadOnShow = true; return }
        refreshAll()
    }
    function refreshAll() {
        reloadOnShow = false
        for (var i = 0; i < pages.length - 1; i++) pages[i].netStale = true
        refreshTop()
        if (typeof nowPlaying.refreshLists === "function") nowPlaying.refreshLists()
    }
    function refreshTop() {
        var pg = page
        if (!pg) return
        pg.netStale = false
        // (asked for since the change: its answer comes on the network as it is now)
        if (pg.loading && Date.now() - pg.asked < 10000) return
        var kind = pg.kind, arg = pg.arg, title = pg.title
        if (!kind) return
        if (pg.loading || pg.error) {
            pages = pages.slice(0, pages.length - 1)
            push(kind, arg, title)           // (in its place: no transition)
            return
        }
        var slot = pg.slot
        net.requestPage(kind, arg, function (result) { if (panel) panel.arrived(slot, result, kind, arg, title, false) })
    }
    // ---- page motion (r45, owner's request): from one page to another as Sony goes from one of its
    // library lists to the next (screens of one window: Sony's default effect, "fade"), with Sony's own
    // component (TransitFaderAnimation's faderScreenAnim, driven as FrameWork drives it): the page
    // leaving fades out over 100 ms (OutCirc), and the next one is shown whole at the end. The page's
    // parts (title, search field, list, scroll indicator, status) follow `levelHeld`, which Sony's
    // component fades out in the leaving page's place, and the change itself (`level(change)`) is made
    // at the end, so what fades is the page leaving. Touches wait meanwhile, as on Sony's. Without
    // Sony's component, or with nothing of the page on screen, the change is made at once. A page's
    // rows arriving show at once, as Sony's do. Before (r16): a new page came in from the right, Back
    // brought the one before from the left (x ±72 and a fade in, 200 ms), arriving rows faded in.
    property string faderUrl: "qrc:/framework/TransitFaderAnimation.qml"   // (tests: a stand-in)
    property var fader: null              // Sony's TransitFaderAnimation (false: not loadable)
    property var levelChange: null        // { run }: made when the page leaving has faded out
    readonly property bool levelMoving: levelChange !== null
    Item { id: levelHeld; objectName: "patchmanNetLevelHeld" }
    Item { id: levelNext }                // (Sony's screen arriving: the page's parts follow levelHeld)
    function levelFader() {
        if (fader !== null) return fader || null
        var c = Qt.createComponent(faderUrl)
        fader = c.status === Component.Ready ? c.createObject(panel) : null
        if (!fader) { fader = false; return null }
        fader.effect = "fade"
        fader.isSameWindow = true
        fader.runningChanged.connect(function () { if (!panel.fader.running) panel.levelEnded() })
        return fader
    }
    function level(change) {
        if (levelMoving) levelStop()
        var f = visible && opacity > 0 && page && !nowAlone && !showSignIn ? levelFader() : null
        if (!f || f.running) { change(); return }
        levelChange = { run: change }
        f.beforeScreen = levelHeld
        f.afterScreen = levelNext
        f.start()
        if (!f.running && levelChange) levelEnded()
    }
    // as FrameWork when Sony's transition ends: the next page, then both whole again
    function levelEnded() {
        var change = levelChange
        levelChange = null
        if (fader) { fader.beforeScreen = null; fader.afterScreen = null }
        if (change) change.run()
        levelHeld.opacity = 1
        levelNext.opacity = 1
    }
    // a change asked for meanwhile (Back again, another row): this one made at once first. Sony's
    // component has no stop of its own: its running animation is completed.
    function levelStop() {
        if (fader) {
            var r = fader.resources
            for (var i = 0; i < r.length; i++)
                if (r[i].running === true && typeof r[i].complete === "function") r[i].complete()
        }
        if (levelMoving) levelEnded()
    }
    MouseArea { objectName: "patchmanNetLevelMask"; anchors.fill: parent; z: 100; visible: panel.levelMoving }
    // r42: each page loaded has its own slot number, which the versions netplayd sends of it keep
    // (a row changed in place copies the page, slot and all: replaceItem)
    property int slots: 0
    // r42: NetHome writes these to its diagnostics (Home's versions and their times)
    signal note(string text)
    // a new page in front: by Sony's transition from the one shown (r45), at once when it is the first
    function load(kind, arg, title, keyboardIfEmpty) {
        if (!pages.length) { push(kind, arg, title, keyboardIfEmpty); return }
        level(function () { panel.push(kind, arg, title, keyboardIfEmpty) })
    }
    function push(kind, arg, title, keyboardIfEmpty) {
        var stub = { loading: true, title: title, kind: kind, arg: arg, sections: [], slot: ++slots, asked: Date.now() }
        var p = pages.slice(0)
        p.push(stub)
        pages = p
        net.requestPage(kind, arg, function (result) { if (panel) panel.arrived(stub.slot, result, kind, arg, title, keyboardIfEmpty) })
    }
    // What netplayd sent for the page in `slot` (if it is still on the stack), in its place: the
    // answer for the loading stub, or r42 a later version of a page it sent with `follow` (the page
    // file the next version goes to): Home from netplayd's cache at once, then the fresh Home, then
    // with all its artwork. A later version keeps the list where it is, and waits while the list
    // moves (`held`: a flick is not cut short); one that failed leaves the page as it is, marked
    // stale (read again once Wi-Fi is back: NetNoWifi).
    property var held: null
    function arrived(slot, result, kind, arg, title, keyboardIfEmpty) {
        var i = -1
        for (var k = 0; k < pages.length; k++) if (pages[k].slot === slot) i = k
        if (i < 0) return
        var later = !pages[i].loading
        if (result.asked === undefined) {
            result.asked = pages[i].asked
            if (kind === "home") note("home" + (result.error ? " failed" : result.cached ? " from netplayd's cache" : result.follow ? " (its first artwork)" : "")
                                      + " " + (Date.now() - result.asked) + " ms after it was asked for")
        }
        if (later && result.error) { pages[i].stale = true; return }
        if (later && i === pages.length - 1 && list.moving) { held = { slot: slot, result: result, kind: kind, arg: arg, title: title }; return }
        if (!result.title || kind === "home") result.title = title
        // (an answer that never came has no kind of its own: Try again asks for the same page)
        if (!result.kind) { result.kind = kind; result.arg = arg }
        result.slot = slot
        var q = pages.slice(0)
        q[i] = result
        // (onModelChanged takes keepY if the rows change; otherwise it is not left for another change)
        if (later) keepY = list.contentY
        pages = q
        keepY = -1
        if (result.follow && typeof net.awaitPage === "function")
            net.awaitPage(result.follow, function (next) { if (panel) panel.arrived(slot, next, kind, arg, title, false) })
        // the search history is empty: straight to the keyboard
        if (keyboardIfEmpty && i === q.length - 1 && !result.error && itemCount(result) === 0) openKeyboard()
    }
    function itemCount(pg) {
        var n = 0, secs = pg.sections || []
        for (var s = 0; s < secs.length; s++) n += (secs[s].items || []).length
        return n
    }
    function openSearch() { load("library", "searches", "Search", true) }
    // r46: the downloads' pages: Downloads, and an album or playlist downloaded ("offline:<id>")
    readonly property bool offlinePage: !!page && isOffline(page)
    function isOffline(pg) {
        return (pg.kind === "library" && pg.arg === "downloads") || (pg.kind === "browse" && String(pg.arg).indexOf("offline:") === 0)
    }
    function openDownloads() { if (!offlinePage || page.kind !== "library") openLibrary("downloads", "Downloads") }
    // an album's or playlist's page (YouTube Music's, or one downloaded): its id, else ""
    function albumOf(pg) {
        if (!pg || pg.kind !== "browse") return ""
        var a = String(pg.arg)
        if (a.indexOf("offline:") === 0) a = a.substring(8)
        return /^(MPREb_|VL|PL|OLAK)/.test(a) ? a : ""
    }
    function songsOf(pg) {
        var vs = [], secs = pg && pg.sections || []
        for (var s = 0; s < secs.length; s++)
            for (var i = 0; i < (secs[s].items || []).length; i++) if (secs[s].items[i].v) vs.push(secs[s].items[i].v)
        return vs
    }
    // the downloads' pages are read again as the downloads change (a song downloaded or removed)
    Connections {
        target: panel.net
        onOfflineVChanged: if (panel.offlinePage && !panel.page.loading && panel.visible) panel.refreshTop()
    }
    function openLibrary(which, title) { load("library", which, title) }
    // r41: a shelf's whole list (netplayd's "more" page: the artist's discography), titled as the shelf
    function showAll(si) {
        var sec = page && page.sections ? page.sections[si] : null
        if (sec && sec.more) load("more", sec.more, sec.title)
    }
    // r41: the search field over a search's results (r42: pinned, searchField): the keyboard with
    // that search in it, to change it and search again (the new search takes the place of this one)
    function editSearch() { if (page && page.kind === "search") openKeyboard(page.arg, true) }
    // r40: Try again. The failed page is read before it leaves the stack (taken off first, `page` was
    // the page under it, or nothing on Home: the button did nothing there)
    function reload() {
        var failed = page
        if (!failed || failed.loading) return
        pages = pages.slice(0, pages.length - 1)
        push(failed.kind, failed.arg, failed.title)     // (in its place: no transition)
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
            r.push({ type: "lib", key: "downloads", title: "Downloads" })     // r46
        }
        // r46: on Downloads, what downloads now (or why it waits), or how much is here
        if (page.kind === "library" && page.arg === "downloads") r.push({ type: "dlstate" })
        var searches = page.kind === "library" && page.arg === "searches"
        if (searches) r.push({ type: "newsearch" })
        // (r42: a search's results have the search itself pinned over them: searchField)
        if (page.kind === "browse" && (page.art || page.subtitle)) r.push({ type: "top" })
        // r46: an album's or playlist's page: download it whole, or how much of it is here
        if (albumOf(page) && songsOf(page).length) r.push({ type: "dlalbum" })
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
            var kept = String(it.b || "").indexOf("offline:") === 0
            if ((it.v || it.b) && !kept) opts.push({ label: Tn.t(it.fav ? "Remove from favorites" : "Add to favorites"), action: "fav", icon: "qrc:/ic_option_add_to_bookmark.png" })
            // r46: a song on its own, or an album or playlist whole (YouTube Music's row, or the
            // Downloads page's)
            if (net && typeof net.downloadState === "function") {
                if (it.v) {
                    var st = net.downloadState(it.v)
                    opts.push(st === "" ? { label: Tn.t("Download"), action: "dl", icon: Marks.download }
                              : { label: Tn.t(st === "done" ? "Remove download" : "Cancel download"), action: "dl-rm", icon: Marks.removeDownload })
                } else if (playable && it.b) {
                    opts.push(kept || net.albumDownloaded(it.b) ? { label: Tn.t("Remove download"), action: "dl-rm", icon: Marks.removeDownload }
                              : { label: Tn.t("Download"), action: "dl", icon: Marks.download })
                }
            }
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
        // r46: the album page's download row: the album or playlist removed (its own page goes)
        if (o.album) {
            if (action === "dl-rm") { net.removeDownload(o.album); options.close(); if (offlinePage && page.id === o.pageId) back() }
            return
        }
        var own = !!page && page.id === o.pageId
        var pg = own ? page : o.page
        var it = pg.sections[o.si].items[o.ii]
        if (action === "next" || action === "queue") net.rowQueue(pg.id, o.si, o.ii, action === "next")
        else if (action === "fav") net.rowFavorite(pg.id, o.si, o.ii)
        else if (action === "forget") net.forgetSearch(it.t)
        else if (action === "dl") net.rowDownload(pg.id, o.si, o.ii, it)
        else if (action === "dl-rm") net.removeDownload(it.v || it.b)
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
        } else if (action === "dl-rm" && offlinePage) {
            // (on the downloads' pages the row goes at once; netplayd's page follows)
            replaceItem(o.si, o.ii, null)
        }
    }
    // r46: the album page's download row tapped: downloaded (or downloading), its Remove download;
    // else the album or playlist downloaded whole
    function albumDownload() {
        var id = albumOf(page)
        if (!id) return
        if (offlinePage || net.albumDownloaded(id)) {
            optionsFor = { album: id, pageId: page.id }
            options.show(page.title || "", [{ label: Tn.t("Remove download"), action: "dl-rm", icon: Marks.removeDownload }])
        } else {
            net.downloadPage(page.id, id, songsOf(page))
        }
    }
    // r46: the Downloads page's first row: what downloads (its title from the page's rows), why
    // nothing does while songs wait, or how much is here
    function downloadStatus() {
        var d = net && net.dl || {}
        var n = d.n || 0
        var title = function (v) {
            var secs = page && page.sections || []
            for (var s = 0; s < secs.length; s++)
                for (var i = 0; i < (secs[s].items || []).length; i++) if (secs[s].items[i].v === v) return secs[s].items[i].t
            return ""
        }
        var waiting = n > 1 ? " · " + Tn.t("%1 waiting", n - 1) : ""
        if (n > 0 && d.v && !d.wait) {
            var pct = d.len > 0 ? Math.floor(100 * d.got / d.len) + "%" : ""
            return [Tn.t("Downloading…"), [title(d.v), pct].filter(function (x) { return !!x }).join(" · ") + waiting]
        }
        var why = { network: "Waiting for the Internet", busy: "Waiting while a song loads", signin: "Waiting for YouTube's sign-in",
                    refused: "YouTube asked to wait: going on later", memory: "Waiting for free memory", full: "Not enough free storage",
                    storage: "The storage is in use by a computer", failed: "Some songs could not be downloaded" }[d.wait]
        if (n > 0) return [Tn.t(why || "Waiting to download"), Tn.t(n === 1 ? "1 song waiting" : "%1 songs waiting", n)]
        var have = net ? net.offlineN : 0
        if (have === 0) return [Tn.t("No downloads yet"), Tn.t("Hold a song or an album, then choose Download.")]
        return [Tn.t("Downloaded"), Tn.t(have === 1 ? "1 song · %1 MB" : "%1 songs · %2 MB", have === 1 ? net.offlineMb : have, net.offlineMb)]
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
        opacity: levelHeld.opacity           // r45: the page leaving (level)
        z: 11
        // netplayd's page titles ("Home", "Recently played"…) are English: tm() translates them
        // (r42: a search's results are "Search Result", the search itself in the field under it;
        // Sony's translation has no such title, so it is the table's)
        titleText: (panel.showSignIn ? Tn.t(panel.signIn && panel.signIn.settled ? "YouTube account" : "YouTube Sign-in") : panel.page ? (panel.page.kind === "search" ? Tn.t("Search Result") : Tn.tm(panel.page.title) || Tn.t("YouTube Music")) : Tn.t("YouTube Music")) + viewstyle.empty_string
        // r39: no back button in the title (Sony's own Back, at the bottom, goes back)
        visibleMusicLibraryTopicon: false
        fontWeight: Font.Light
        visible: !panel.nowAlone        // r41
    }

    // r42: on a search's results, the search pinned under the title as a text field, the results
    // scrolling under it (r41 had it as the list's first row, which scrolled away with them). Drawn
    // as the field of Sony's text popup (ImePanelPopup: #dcdcdc, a 1 px #686868 border, the text in
    // black 20 px in), with the search row's magnifier, in a row of the list's 85 px; a tap opens the
    // keyboard with the search in it (editSearch), as before.
    Item {
        id: searchField
        objectName: "patchmanNetSearchField"
        opacity: levelHeld.opacity
        anchors.top: titleArea.bottom
        width: 480
        height: visible ? 85 : 0
        z: 10
        visible: !panel.nowAlone && !panel.showSignIn && !!panel.page && panel.page.kind === "search"
        Rectangle { anchors.fill: parent; color: viewstyle.bgcolor.D1 }
        Image { anchors.fill: parent; visible: fieldArea.pressed; source: "qrc:/list_full_pressed.png" }
        Rectangle {
            id: fieldBox
            x: 16
            y: 12
            width: parent.width - 32
            height: 61
            color: fieldArea.pressed ? "#c4c4c4" : "#dcdcdc"
            border { width: 1; color: "#686868" }
            Canvas {
                x: 14
                anchors.verticalCenter: parent.verticalCenter
                width: 30
                height: 30
                onPaint: {
                    var c = getContext("2d")
                    c.clearRect(0, 0, width, height)
                    c.strokeStyle = "#505050"
                    c.lineWidth = 3
                    c.beginPath(); c.arc(12, 12, 9, 0, Math.PI * 2, false); c.stroke()
                    c.beginPath(); c.moveTo(19, 19); c.lineTo(27, 27); c.stroke()
                }
            }
            SCmnLabel {
                objectName: "patchmanNetSearchFieldText"
                x: 56
                width: parent.width - x - 16
                height: parent.height
                verticalAlignment: Text.AlignVCenter
                elide: Text.ElideRight
                text: searchField.visible ? panel.page.arg : ""
                color: "#000000"
                font.pixelSize: viewstyle.textsize.M
            }
        }
        Rectangle { anchors.bottom: parent.bottom; width: parent.width; height: 1; color: "#333333" }
        MouseArea {
            id: fieldArea
            objectName: "patchmanNetEditSearch"
            anchors.fill: parent
            onClicked: panel.editSearch()
        }
    }

    ListView {
        id: list
        objectName: "patchmanNetMusicList"
        opacity: levelHeld.opacity
        anchors.top: searchField.bottom
        anchors.bottom: nowBar.visible ? nowBar.top : parent.bottom
        width: 480
        clip: true
        boundsBehavior: Flickable.StopAtBounds
        maximumFlickVelocity: 8000
        pixelAligned: true      // r41: rows on whole pixels as they move (no text shimmer)
        model: panel.rows
        visible: !panel.nowAlone && panel.page && !panel.page.loading && !panel.page.error
        // r42: a page's later version that waited for the list to stop (arrived)
        onMovementEnded: if (panel.held) { var h = panel.held; panel.held = null; panel.arrived(h.slot, h.result, h.kind, h.arg, h.title, false) }
        // a new page starts at its top; a row changed in place (favourite, removed) keeps the place
        onModelChanged: {
            if (panel.keepY >= 0) { contentY = Math.min(panel.keepY, Math.max(0, contentHeight - height)); panel.keepY = -1 }
            else positionViewAtBeginning()
        }
        delegate: Loader {
            width: 480
            sourceComponent: modelData.type === "top" ? topRow : modelData.type === "search" || modelData.type === "newsearch" ? searchRow
                : modelData.type === "account" ? accountRow : modelData.type === "lib" ? libRow : modelData.type === "clearsearch" ? clearRow
                : modelData.type === "more" ? moreRow : modelData.type === "dlstate" ? dlStateRow : modelData.type === "dlalbum" ? dlAlbumRow : itemRow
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
            // r46: downloaded or waiting (a song; an album or playlist downloaded whole)
            saved: row.type === "h" || !panel.net || typeof panel.net.downloadState !== "function" ? ""
                   : row.item.v ? panel.net.downloadState(row.item.v)
                   : String(row.item.b || "").indexOf("offline:") === 0 || panel.net.albumDownloaded(row.item.b) ? "done" : ""
        }
    }
    // r46: the Downloads page's status (downloadStatus), and an album page's download row
    Component {
        id: dlStateRow
        Item {
            width: 480
            height: 85
            readonly property var lines: panel.downloadStatus()
            DownloadMark { x: 26; anchors.verticalCenter: parent.verticalCenter; filled: !(panel.net && panel.net.dl && panel.net.dl.n > 0) }
            SCmnLabel {
                id: dlTitle
                objectName: "patchmanNetDownloadsState"
                x: 104; y: 8; width: 356; height: 36
                verticalAlignment: Text.AlignVCenter
                elide: Text.ElideRight
                text: parent.lines[0] + viewstyle.empty_string
                color: viewstyle.textcolor.L1
                font.pixelSize: viewstyle.textsize.L
                font.weight: Font.Light
            }
            SCmnLabel {
                objectName: "patchmanNetDownloadsStateLine"
                x: 104; anchors.top: dlTitle.bottom; width: 356; height: 32
                verticalAlignment: Text.AlignVCenter
                elide: Text.ElideRight
                text: parent.lines[1] + viewstyle.empty_string
                color: viewstyle.textcolor.L2
                font.pixelSize: viewstyle.textsize.S
                font.weight: Font.Light
            }
            Rectangle { anchors.bottom: parent.bottom; width: parent.width; height: 1; color: "#333333" }
        }
    }
    Component {
        id: dlAlbumRow
        Item {
            width: 480
            height: 85
            readonly property string id: panel.albumOf(panel.page)
            readonly property bool kept: panel.offlinePage || (!!panel.net && panel.net.albumDownloaded(id))
            readonly property var songs: panel.songsOf(panel.page)
            readonly property int here: {
                var n = 0
                for (var i = 0; i < songs.length; i++) if (panel.net && panel.net.downloadState(songs[i]) === "done") n++
                return n
            }
            Image { anchors.fill: parent; visible: dlAlbumArea.pressed; source: "qrc:/list_full_pressed.png" }
            DownloadMark { x: 26; anchors.verticalCenter: parent.verticalCenter; filled: !parent.kept || parent.here === parent.songs.length }
            SCmnLabel {
                id: dlAlbumTitle
                objectName: "patchmanNetAlbumDownloadText"
                x: 104; y: 8; width: 356; height: 36
                verticalAlignment: Text.AlignVCenter
                elide: Text.ElideRight
                text: Tn.t(!parent.kept ? (/^MPREb_/.test(parent.id) ? "Download album" : "Download playlist")
                           : parent.here === parent.songs.length ? "Downloaded" : "Downloading…") + viewstyle.empty_string
                color: viewstyle.textcolor.L1
                font.pixelSize: viewstyle.textsize.L
                font.weight: Font.Light
            }
            SCmnLabel {
                objectName: "patchmanNetAlbumDownloadLine"
                x: 104; anchors.top: dlAlbumTitle.bottom; width: 356; height: 32
                verticalAlignment: Text.AlignVCenter
                elide: Text.ElideRight
                text: (parent.kept ? Tn.t("%1 of %2 songs", parent.here, parent.songs.length)
                       : Tn.t(parent.songs.length === 1 ? "1 song, to listen without the Internet" : "%1 songs, to listen without the Internet", parent.songs.length)) + viewstyle.empty_string
                color: viewstyle.textcolor.L2
                font.pixelSize: viewstyle.textsize.S
                font.weight: Font.Light
            }
            Rectangle { anchors.bottom: parent.bottom; width: parent.width; height: 1; color: "#333333" }
            MouseArea { id: dlAlbumArea; objectName: "patchmanNetAlbumDownload"; anchors.fill: parent; onClicked: panel.albumDownload(); onPressed: Edges.press(dlAlbumArea, mouse.y); onPositionChanged: Edges.move(dlAlbumArea, mouse.y); onReleased: Edges.release(dlAlbumArea); onCanceled: Edges.release(dlAlbumArea) }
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
                    } else if (key === "downloads") {
                        // r46: an arrow down into a tray (DownloadMark's)
                        c.lineJoin = "round"
                        c.moveTo(17, 3); c.lineTo(17, 21); c.stroke()
                        c.beginPath(); c.moveTo(9, 13); c.lineTo(17, 21); c.lineTo(25, 13); c.stroke()
                        c.beginPath(); c.moveTo(4, 22); c.lineTo(4, 30); c.lineTo(30, 30); c.lineTo(30, 22); c.stroke()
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
            MouseArea { id: libArea; objectName: "patchmanNetLib_" + row.key; anchors.fill: parent; onClicked: panel.openLibrary(row.key, row.title); onPressed: Edges.press(libArea, mouse.y); onPositionChanged: Edges.move(libArea, mouse.y); onReleased: Edges.release(libArea); onCanceled: Edges.release(libArea) }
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
            MouseArea { id: clearArea; objectName: "patchmanNetClearSearches"; anchors.fill: parent; onClicked: panel.clearSearchHistory(); onPressed: Edges.press(clearArea, mouse.y); onPositionChanged: Edges.move(clearArea, mouse.y); onReleased: Edges.release(clearArea); onCanceled: Edges.release(clearArea) }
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
            MouseArea { id: moreArea; objectName: "patchmanNetShowAll_" + row.si; anchors.fill: parent; onClicked: panel.showAll(row.si); onPressed: Edges.press(moreArea, mouse.y); onPositionChanged: Edges.move(moreArea, mouse.y); onReleased: Edges.release(moreArea); onCanceled: Edges.release(moreArea) }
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
                text: Tn.t(row.type === "newsearch" ? "New search" : "Search") + viewstyle.empty_string
                color: viewstyle.textcolor.L1
                font.pixelSize: viewstyle.textsize.L
                font.weight: Font.Light
            }
            Rectangle { anchors.bottom: parent.bottom; width: parent.width; height: 1; color: "#333333" }
            MouseArea {
                id: searchArea
                // the finger, for the list's edge glow (ui/common)
                onPressed: Edges.press(searchArea, mouse.y)
                onPositionChanged: Edges.move(searchArea, mouse.y)
                onReleased: Edges.release(searchArea)
                onCanceled: Edges.release(searchArea)
                objectName: row.type === "newsearch" ? "patchmanNetNewSearch" : "patchmanNetSearch"
                anchors.fill: parent
                onClicked: if (row.type === "newsearch") panel.openKeyboard(); else panel.openSearch()
            }
        }
    }
    Component {
        id: accountRow
        Item {
            width: 480
            height: 85
            readonly property bool attention: !!panel.net && panel.net.signedIn && (panel.net.needPrepare || panel.net.signInRefused || panel.net.message.indexOf("updated its player") >= 0)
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
                    : panel.net.signInRefused ? "YouTube refused the sign-in: sign in again"
                    : parent.attention ? "YouTube updated its player: refresh" : "Signed in to YouTube") + viewstyle.empty_string
                color: parent.attention ? "#ff8a80" : viewstyle.textcolor.L2
                font.pixelSize: viewstyle.textsize.S
                font.weight: Font.Light
            }
            Rectangle { anchors.bottom: parent.bottom; width: parent.width; height: 1; color: "#333333" }
            MouseArea { id: accountArea; objectName: "patchmanNetAccount"; anchors.fill: parent; onClicked: panel.showSignIn = true; onPressed: Edges.press(accountArea, mouse.y); onPositionChanged: Edges.move(accountArea, mouse.y); onReleased: Edges.release(accountArea); onCanceled: Edges.release(accountArea) }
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
                // (r45: decoded at the tile's height: a video's thumbnail was decoded whole, up to
                // 1280x720, 3.5 MB, for this 128-pixel tile)
                Image { id: topCover; anchors.fill: parent; source: panel.page.art || ""; fillMode: Image.PreserveAspectCrop; asynchronous: true; smooth: true; sourceSize.height: 128 }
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
    // Sony's edge glow (ui/common/ListEdges.qml)
    ListEdges { list: list }
    SCmnScrollIndicator {
        anchors { top: list.top; bottom: list.bottom; right: list.right; rightMargin: 4 }
        z: 10
        flickable: list
        visible: list.visible && list.height < list.contentHeight
        opacity: levelHeld.opacity
    }

    // r46 (owner: "when Internet is not available, add a entry that can access offline music above
    // no internet notice"): Downloads at the top of a page that did not come (its message under it)
    DownloadsEntry {
        objectName: "patchmanNetDownloadsOnError"
        anchors.top: searchField.bottom
        opacity: levelHeld.opacity
        visible: !panel.nowAlone && !panel.showSignIn && !!panel.page && !!panel.page.error && !panel.offlinePage
        songs: panel.net ? panel.net.offlineN : 0
        mb: panel.net ? panel.net.offlineMb : 0
        onTapped: panel.openDownloads()
    }
    // loading, empty and error states
    Column {
        objectName: "patchmanNetMusicStatus"
        anchors.centerIn: list
        opacity: levelHeld.opacity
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
    // r42: made the first time it opens, then kept (most owners never open it: it was made, and
    // compiled, with every first open of the page)
    Loader {
        id: signInLoader
        anchors.top: titleArea.bottom
        anchors.bottom: parent.bottom
        width: parent.width
        z: 15
        active: false
        source: "SignInView.qml"
        visible: panel.showSignIn && !panel.nowAlone
        onLoaded: item.net = Qt.binding(function () { return panel.net })
    }
    readonly property var signIn: signInLoader.item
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
        // r41; r46: not over the downloads' pages (they play without the network), nor over the
        // bar of what plays (Now Playing from there)
        visible: shown && !panel.nowAlone && !panel.offlinePage
        downloads: true
        downloadsSongs: panel.net ? panel.net.offlineN : 0
        downloadsMb: panel.net ? panel.net.offlineMb : 0
        onOpenDownloads: panel.openDownloads()
        bottomInset: nowBar.visible ? nowBar.height : 0
        onOpenWifi: panel.openWifi()
        // (r42: or one shown from netplayd's cache whose fresh version failed: stale)
        onConnectedAgain: if (panel.page && (panel.page.error || panel.page.stale)) panel.reload()
    }
    RowOptions {
        id: options
        anchors.fill: parent
        z: 30
        onChosen: panel.chooseOption(action)
    }

    // ---- search keyboard: Sony's text popup --------------------------------------------------
    // r42: its keyboards (Sony's and Zhuyin, as checked in Settings > Device Settings > Text Input)
    // and the globe between them are the popup's own (ui/search/PopupKeyboards.qml), as in every
    // text field; the 注音 key this page added to Sony's keyboard is gone.
    property var ime: null
    property var imeComponent: null
    function windowRoot() {
        var root = panel
        while (root.parent) root = root.parent
        return root
    }
    // r41: the keyboards go beside the page (NetHome puts it on Sony's main window, the window's root;
    // keyboardZ places them among the page's neighbours)
    function keyboardHost() { return panel.parent || windowRoot() }
    // r41: `replace`: an edited search (editSearch) takes the place of the results it edits, so Back
    // goes to the page before them, not to the old results
    function search(text, replace) {
        var q = String(text).replace(/^\s+|\s+$/g, "")
        if (!q.length) return
        var edited = replace && page && page.kind === "search"
        level(function () {
            if (edited) panel.pages = panel.pages.slice(0, panel.pages.length - 1)
            panel.push("search", q, q)
        })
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
        if (ime) return
        editText = text || ""
        editing = !!replace
        openSony(editText)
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
    }
    // r41: the cursor of the first text field under `item` after its text
    function cursorToEnd(item, depth) {
        if (!item || depth > 6) return false
        if (item.cursorPosition !== undefined && typeof item.text === "string") { item.cursorPosition = item.text.length; return true }
        for (var i = 0; i < item.children.length; i++) if (cursorToEnd(item.children[i], depth + 1)) return true
        return false
    }
    function closeKeyboard() {
        var popup = ime
        ime = null
        editing = false
        editText = ""
        if (popup) popup.destroy()
    }
    Component.onDestruction: { closeKeyboard(); if (showSignIn && net) net.signInStop() }
    // the page closed or left (another screen): the sign-in page on the Wi-Fi closes with it
    onVisibleChanged: if (!visible && showSignIn) showSignIn = false
}
