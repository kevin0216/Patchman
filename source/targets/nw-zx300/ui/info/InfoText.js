.pragma library
.import "../i18n/Tr.js" as Tr
// NW-ZX300 port r41: Device Information's header and credits (InfoHeader.qml, InfoCredits.qml) in
// English, Traditional Chinese and Japanese (Tr.js picks by Sony's own language).

var T = {
    "Credits": ["致謝", "クレジット"]
}

function t(s) { return Tr.pick.apply(null, [T].concat(Array.prototype.slice.call(arguments))) }

// split(softwareVersion, copyright): Sony's two texts of the System software row, taken apart for
// the header. Sony gives the version ("3.02") and its copyright ("©2016-2021 Sony Corporation");
// Walkman One adds its own lines (its name, its author, its mode) after them, with empty lines
// between. The version goes (the header shows Nextman's), the Sony line moves to the header,
// and Walkman One's lines stay in the row, without the empty lines. With nothing after Sony's
// (no Walkman One), the row keeps the version.
function split(version, copyright) {
    var v = String(version || "").split(/\r?\n/)
    var rest = v.slice(1).concat(String(copyright || "").split(/\r?\n/))
    var sony = "", lines = []
    for (var i = 0; i < rest.length; i++) {
        var line = rest[i].replace(/\s+$/, "")
        if (!line.replace(/\s/g, "").length) continue
        if (!sony && (line.indexOf("©") >= 0 || /Sony Corporation/i.test(line))) {
            sony = line.replace(/^\s+/, "")
            continue
        }
        lines.push(line)
    }
    return { copyright: sony, firmware: lines.length ? lines.join("\n") : v[0] }
}
