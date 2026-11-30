.pragma library
// Row reports the finger to its list's edge glow
function of(item) {
    for (var p = item; p && p.parent; p = p.parent) {
        if (typeof p.flickableDirection === "undefined") continue
        var near = p.parent.children
        for (var i = 0; i < near.length; i++)
            if (near[i].objectName === "patchmanListEdges" && near[i].list === p) return near[i]
    }
    return null
}
function press(item, y) {
    var e = of(item)
    if (e) e.press(item.mapToItem(e, 0, y).y)
}
function move(item, y) {
    var e = of(item)
    if (e) e.move(item.mapToItem(e, 0, y).y)
}
function release(item) {
    var e = of(item)
    if (e) e.release()
}
