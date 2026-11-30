import QtQuick 2.3
import "CoverPins.js" as Pins

// Cover cache front for one library screen
Item {
    id: cache
    objectName: "patchmanCoverCache"
    visible: false
    property bool pmFront: true
    property var pmTops: []                 // top of this screen's list (CoverPins.js pinTop)
    property var shown: []                  // covers shown since the last settle
    property string offUrl: "file:///data/sony-peq/runtime/cover-cache-off"

    // Row's cover is Ready, settle next turn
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
            if (s.img.status !== Image.Ready || String(s.img.source) !== s.url) continue   // row went, or shows another cover
            var slot = topSlot(s.img)
            if (slot >= 0) Pins.pinTop(cache, slot, s.url, s.w, s.h)
            else Pins.pin(cache, s.url, s.w, s.h)
        }
    }
    // Cover's y from the list top (px), -1 when lower or not in a list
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
        // Same source, sourceSize and fillMode as the row (same cache entry)
        Image {
            property bool pmLive: true
            visible: false
            asynchronous: true
            fillMode: Image.PreserveAspectFit
            function hold(url, w, h) {
                source = ""                 // previous cover goes to Qt's pool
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
            if (x.readyState === XMLHttpRequest.HEADERS_RECEIVED) opened = true   // a missing file skips this
            if (x.readyState === XMLHttpRequest.DONE && (opened || x.responseText.length > 0)) Pins.setOff(true)
        }
        x.open("GET", offUrl)
        x.send()
    }
    Component.onDestruction: Pins.removeFront(cache)
}
