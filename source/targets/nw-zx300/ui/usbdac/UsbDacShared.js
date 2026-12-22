.pragma library
// State shared by every UsbDacDirect.qml, only one saves/restores
var loaded = false
var reading = false
var prev = null
var last = 0
// Instance that keeps watching while hidden (one is enough)
var attached = []
function attach(item) {
    if (attached.indexOf(item) < 0) attached.push(item)
    choose()
}
function release(item) {
    var i = attached.indexOf(item)
    if (i >= 0) attached.splice(i, 1)
    choose()
}
function choose() {
    for (var i = 0; i < attached.length; i++) attached[i].keeps = i === 0
}
