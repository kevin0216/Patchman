import QtQuick 2.3
import "CoverPins.js" as Pins

// NW-ZX300 port r41: the cover cache in one library screen. Loaded by the screen's `pmCovers`
// Loader (Album list, Folder lists, Artist list, Artist > Albums; make-patches.py with_covers()).
// Sony's CoverArt and CoverArtAll find pmCovers from inside the rows and hand pin() each cover
// Image once it is shown. The covers are kept by CoverPins.js, one store shared by every screen
// (see there for what is kept and the memory): the covers at the top of this screen's list, where
// a list opens when it is entered, and the covers shown most recently. This front tells which a
// cover is and makes the hidden Images the store keeps them with. Sony never unloads a screen, so
// they live as long as the player.
//
// /data/sony-peq/runtime/cover-cache-off turns the cache off. It is read once, when the first
// library screen is made, so it takes effect at the next start of the player.
Item {
    id: cache
    objectName: "patchmanCoverCache"
    visible: false
    property bool pmFront: true
    property var pmTops: []                 // the top of this screen's list (CoverPins.js pinTop)
    property var shown: []                  // covers shown since the last settle
    property string offUrl: "file:///data/sony-peq/runtime/cover-cache-off"

    // A row's cover Image is Ready. Where its row is, is known once the list has placed the row:
    // a row made from a cached cover is Ready while it is still being made, so this settles on the
    // next turn of the event loop.
    function pin(img) {
        if (Pins.off || !img) return
        shown.push({img: img, url: String(img.source), w: img.sourceSize.width, h: img.sourceSize.height})
        settle.restart()
    }
    function settled() {
        var list = shown
        shown = []
        for (var i = 0; i < list.length; i++) {
            var s = list[i]
            if (s.img.status !== Image.Ready || String(s.img.source) !== s.url) continue   // the row went, or shows another cover
            var slot = topSlot(s.img)
            if (slot >= 0) Pins.pinTop(cache, slot, s.url, s.w, s.h)
            else Pins.pin(cache, s.url, s.w, s.h)
        }
    }
    // The cover's place from the top of its list (px), when the list makes its row as it opens at
    // the top (the list's height, its display margin and Qt's cache buffer); -1 when lower, or
    // when no list holds it. The list is the outermost Flickable between the cover and the screen
    // (this front's Loader is a child of the screen's root item).
    function topSlot(img) {
        var screen = parent ? parent.parent : null
        var view = null
        for (var it = img.parent; it && it !== screen; it = it.parent)
            if (it.parent && it.parent.contentItem === it && it.parent.originY !== undefined) view = it.parent
        if (!view) return -1
        var y = view.contentItem.mapFromItem(img, 0, 0).y - view.originY
        var span = view.height + (view.displayMarginEnd || 0) + (view.cacheBuffer || 0)
        return y >= 0 && y < span ? Math.round(y) : -1
    }
    function newPin() {
        return holder.createObject(cache)
    }

    Timer {
        id: settle
        interval: 0
        onTriggered: cache.settled()
    }

    Component {
        id: holder
        // The row's own source, sourceSize and fillMode: the same entry in Qt's picture cache, so
        // keeping it needs no request (the picture is ready when the row hands it over).
        Image {
            property bool pmLive: true
            visible: false
            asynchronous: true
            fillMode: Image.PreserveAspectFit
            function hold(url, w, h) {
                source = ""                 // the previous cover goes to Qt's own pool
                sourceSize.width = w
                sourceSize.height = h
                source = url
            }
            function release() {
                source = ""
            }
        }
    }

    Component.onCompleted: {
        Pins.addFront(cache)
        if (!Pins.claimFlag()) return
        var x = new XMLHttpRequest(), opened = false
        x.onreadystatechange = function () {
            if (x.readyState === XMLHttpRequest.HEADERS_RECEIVED) opened = true   // (a missing file skips it)
            if (x.readyState === XMLHttpRequest.DONE && (opened || x.responseText.length > 0)) Pins.setOff(true)
        }
        x.open("GET", offUrl)
        x.send()
    }
    Component.onDestruction: Pins.removeFront(cache)
}
