.pragma library
// State shared by every UsbDacDirect.qml, only one saves/restores
var loaded = false
var reading = false
var prev = null
var last = 0
