.pragma library
.import "../i18n/Tr.js" as Tr
// NW-ZX300 port r36: Settings ▸ Wi-Fi in English, Traditional Chinese and Japanese (Tr.js picks
// by Sony's own language). Sony's own wording where its translation has the term: 開啟/關閉,
// オン/オフ, 取消/キャンセル. wifid's messages (wifi.json "message", native/wifid.c) are in the
// table too; tm() translates them as they arrive.

var T = {
    // Settings list and page
    "Wi-Fi": ["Wi-Fi", "Wi-Fi"],
    "Not available": ["無法使用", "利用できません"],
    "Turning on…": ["正在開啟…", "オンにしています…"],
    "Off": ["關閉", "オフ"],
    "Connecting to %1…": ["正在連接到 %1…", "%1 に接続中…"],
    "Connecting…": ["正在連接…", "接続中…"],
    "Not connected": ["未連接", "未接続"],
    "Connected": ["已連接", "接続済み"],
    "Connected  %1": ["已連接  %1", "接続済み  %1"],
    "Saved": ["已儲存", "保存済み"],
    "Open": ["開放", "オープン"],
    "Secured": ["已加密", "セキュリティ保護あり"],
    // r42: a network's security (WPA, WPA2, WPA2/WPA3, WPA3, WEP and Enhanced Open stay as they are),
    // and why one cannot be joined: the Wi-Fi page's popup, and wifid's refusal (the same text)
    "Enterprise": ["企業級", "エンタープライズ"],
    "%1 (not supported)": ["%1（不支援）", "%1（非対応）"],
    "Not supported": ["不支援", "非対応"],
    "OK": ["確定", "OK"],
    "WEP networks are not supported.": ["不支援 WEP 網路。", "WEP のネットワークには対応していません。"],
    "WPA3-only networks are not supported by this Walkman's Wi-Fi; set the router to WPA2/WPA3 mixed mode.":
        ["這台 Walkman 的 Wi-Fi 不支援僅限 WPA3 的網路；請將路由器設為 WPA2/WPA3 混合模式。",
         "この Walkman の Wi-Fi は WPA3 のみのネットワークに対応していません。ルーターを WPA2/WPA3 混在モードに設定してください。"],
    "Enhanced Open (OWE) networks are not supported by this Walkman's Wi-Fi.":
        ["這台 Walkman 的 Wi-Fi 不支援 Enhanced Open（OWE）網路。",
         "この Walkman の Wi-Fi は Enhanced Open（OWE）のネットワークに対応していません。"],
    "Enterprise (802.1X) networks, which need a user name, are not supported.":
        ["不支援需要使用者名稱的企業級（802.1X）網路。",
         "ユーザー名が必要なエンタープライズ（802.1X）ネットワークには対応していません。"],
    "This network's security is not supported by this Walkman's Wi-Fi.":
        ["這台 Walkman 的 Wi-Fi 不支援此網路的安全性類型。",
         "この Walkman の Wi-Fi は、このネットワークのセキュリティ方式に対応していません。"],
    "A Wi-Fi password is 8 to 63 characters.": ["Wi-Fi 密碼為 8 到 63 個字元。", "Wi-Fi のパスワードは 8～63 文字です。"],
    "Search networks": ["搜尋網路", "ネットワークを検索"],
    "Searching…": ["正在搜尋…", "検索中…"],
    "Networks": ["網路", "ネットワーク"],
    "Wi-Fi is not available.": ["無法使用 Wi-Fi。", "Wi-Fi を利用できません。"],
    "Turn on Wi-Fi to see the networks around you.": ["開啟 Wi-Fi 即可查看附近的網路。", "Wi-Fi をオンにすると、周辺のネットワークが表示されます。"],
    "No networks found.": ["找不到網路。", "ネットワークが見つかりません。"],
    "Hold a saved network to forget it.": ["長按已儲存的網路即可刪除。", "保存済みのネットワークを長押しすると削除できます。"],
    "Forget %1?": ["要刪除 %1 嗎？", "%1 を削除しますか？"],
    "Cancel": ["取消", "キャンセル"],
    "Forget": ["刪除", "削除"],
    // wifid (wifi.json "message")
    "Wi-Fi could not start (driver).": ["無法啟動 Wi-Fi（驅動程式）。", "Wi-Fi を開始できませんでした（ドライバー）。"],
    "Wi-Fi could not start (radio power).": ["無法啟動 Wi-Fi（無線電源）。", "Wi-Fi を開始できませんでした（無線の電源）。"],
    "Wi-Fi could not start (interface).": ["無法啟動 Wi-Fi（介面）。", "Wi-Fi を開始できませんでした（インターフェース）。"],
    "Wi-Fi could not start (saved networks).": ["無法啟動 Wi-Fi（已儲存的網路）。", "Wi-Fi を開始できませんでした（保存済みネットワーク）。"],
    "Wi-Fi could not start (wpa_supplicant).": ["無法啟動 Wi-Fi（wpa_supplicant）。", "Wi-Fi を開始できませんでした（wpa_supplicant）。"],
    "Connected, but the network gave no address.": ["已連接，但網路未提供位址。", "接続しましたが、ネットワークからアドレスが割り当てられませんでした。"],
    "Could not connect. Check the password.": ["無法連接。請檢查密碼。", "接続できませんでした。パスワードを確認してください。"],
    "Could not connect to the network.": ["無法連接到網路。", "ネットワークに接続できませんでした。"],
    "That network is not saved.": ["此網路未儲存。", "このネットワークは保存されていません。"],
    "That network name cannot be used.": ["無法使用此網路名稱。", "このネットワーク名は使用できません。"],
    "Too many saved networks.": ["已儲存的網路過多。", "保存済みのネットワークが多すぎます。"],
    "Could not save the network.": ["無法儲存網路。", "ネットワークを保存できませんでした。"]
}

// t("English", args...): this page's own text
function t(s) { return Tr.pick.apply(null, [T].concat(Array.prototype.slice.call(arguments))) }

// r42: wifid's "security" of a network (native/wifi_conf.h, wifi_sec_class). The ZX300's driver
// joins open, WPA and WPA2 personal networks, and a WPA2/WPA3 mixed-mode one over WPA2; not WPA3
// only, Enhanced Open, WEP, nor (from this page, which asks for no user name) enterprise.
var NAMES = { open: "Open", wpa: "WPA", wpa2: "WPA2", wpa2wpa3: "WPA2/WPA3", wpa3: "WPA3",
              owe: "Enhanced Open", eap: "Enterprise", wep: "WEP" }
var REFUSALS = {
    wpa3: "WPA3-only networks are not supported by this Walkman's Wi-Fi; set the router to WPA2/WPA3 mixed mode.",
    owe: "Enhanced Open (OWE) networks are not supported by this Walkman's Wi-Fi.",
    eap: "Enterprise (802.1X) networks, which need a user name, are not supported.",
    wep: "WEP networks are not supported.",
    other: "This network's security is not supported by this Walkman's Wi-Fi."
}
// refusal(security, saved): why such a network cannot be joined (English, the table's key; wifid
// refuses with the same text), or "". An enterprise network saved by hand may be connected to.
function refusal(security, saved) {
    if (saved && security === "eap") return ""
    return REFUSALS[security] || ""
}
// securityLabel(security): the row's second line, "WPA2/WPA3", "WPA3 (not supported)"...
function securityLabel(security) {
    var name = NAMES[security]
    if (!name) return t(security === "other" ? "Not supported" : "Secured")
    return refusal(security, false) ? t("%1 (not supported)", t(name)) : t(name)
}

// tm(message): a message wifid sent, translated when the table has it (as is, or as a key whose
// %1, %2 stand for the parts that change); anything else stays as sent
function tm(message) {
    if (!message) return ""
    if (T[message]) return t(message)
    for (var key in T) {
        if (key.indexOf("%1") < 0) continue
        var parts = key.split(/%[0-9]/)
        var pattern = "^" + parts.map(function (p) { return p.replace(/[.*+?^${}()|[\]\\]/g, "\\$&") }).join("(.+?)") + "$"
        var m = new RegExp(pattern).exec(message)
        if (m) return t.apply(null, [key].concat(m.slice(1)))
    }
    return message
}
