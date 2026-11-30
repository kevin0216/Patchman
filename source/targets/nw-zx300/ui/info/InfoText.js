.pragma library
.import "../i18n/Tr.js" as Tr
// Device Information header and credits text (Tr.js)

var T = {
    "Credits": ["致謝", "クレジット"]
}

function t(s) { return Tr.pick.apply(null, [T].concat(Array.prototype.slice.call(arguments))) }

// Split Sony's System software text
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
