.pragma library
// NW-ZX300 port r40: state shared by every UsbDacDirect.qml in Sony's app (one .pragma library per
// engine): Sony's switch panel exists several times (the player window, the USB DAC window, the
// sound settings pages), and only one of them may save and restore the user's Direct Source.
//   loaded  the saved file has been read once (until then nothing is changed)
//   prev    null: Direct Source not forced; true/false: the user's setting before it was forced
//   last    when Sony was last asked to change it (ms), so a slow answer is not asked again at once
var loaded = false
var reading = false
var prev = null
var last = 0
