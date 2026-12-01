.pragma library
.import "../i18n/Tr.js" as Tr
// NW-ZX300 port: the power menu's text (PowerMenu.qml), in Patchman's languages (Tr.js: English,
// Traditional Chinese, Japanese). Nextman keeps it with the network player's (ui/net/NetText.js);
// Nextman Lite has no network player.

var T = {
    "Power off or restart?": ["要關機或重新啟動嗎？", "電源オフ、または\n再起動しますか？"],
    "Restart": ["重新啟動", "再起動"],
    "Power off": ["關機", "電源オフ"],
    "Restarting…": ["正在重新啟動…", "再起動しています…"]
}

function t(s) { return Tr.pick.apply(null, [T].concat(Array.prototype.slice.call(arguments))) }
