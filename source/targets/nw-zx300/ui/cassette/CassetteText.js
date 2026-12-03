.pragma library
.import "../i18n/Tr.js" as Tr
// Nextman r45: the Cassette Screen page's text (CassetteRow.qml, CassettePanel.qml) in English,
// Traditional Chinese and Japanese (Tr.js picks by Sony's own language). v1.5.1's own cassette text
// is in ../i18n/PatchmanText.js; its words are repeated here, the same. The formats' names (MP3,
// FLAC, Hi-Res …) and the tapes' (UCX, METALLIC …) stay as the tapes print them.

var T = {
    "Cassette Screen": ["卡帶畫面", "カセット画面"],
    "Show cassette while HOLD is on": ["HOLD 開啟時顯示卡帶", "HOLD 中にカセットを表示"],
    "Loading...": ["正在載入...", "読み込んでいます..."],
    "On": ["開啟", "オン"],
    "Off": ["關閉", "オフ"],
    "Cannot read cassette setting. Choose On or Off to save it.": ["無法讀取卡帶設定。請選擇開啟或關閉以儲存。", "カセットの設定を読み込めません。オンかオフを選んで保存してください。"],
    "Could not save cassette setting. Try again.": ["無法儲存卡帶設定。請再試一次。", "カセットの設定を保存できませんでした。もう一度お試しください。"],
    "Cassette setting timed out. Choose On or Off to retry.": ["卡帶設定逾時。請再次選擇開啟或關閉。", "カセットの設定がタイムアウトしました。オンかオフを選び直してください。"],
    "Could not save the tapes. Try again.": ["無法儲存卡帶選擇。請再試一次。", "テープの設定を保存できませんでした。もう一度お試しください。"],
    "Tape for each format": ["各格式的卡帶", "フォーマットごとのテープ"],
    "The tape follows the song's format, as in Wampy. MP3, AAC and other compressed songs go by bit rate; Hi-Res is above 44.1 kHz and 16 bit.":
        ["卡帶依歌曲的格式而定，與 Wampy 相同。MP3、AAC 等壓縮格式依位元率區分；高於 44.1 kHz、16 bit 的為 Hi-Res。",
         "テープは曲のフォーマットで決まります（Wampy と同じ）。MP3、AAC などの圧縮フォーマットはビットレートで分かれ、44.1 kHz・16 bit を超えるものは Hi-Res です。"],
    "Reset to Wampy's choices": ["恢復 Wampy 的預設", "Wampy の設定に戻す"],
    "Tape": ["卡帶", "テープ"],
    "Reels": ["捲盤", "リール"],
    "Standard": ["標準", "標準"],
    "%1 tape": ["%1 卡帶", "%1 テープ"],
    "%1 tape, %2 reels": ["%1 卡帶、%2 捲盤", "%1 テープ、%2 リール"]
}

function t(s) { return Tr.pick.apply(null, [T].concat(Array.prototype.slice.call(arguments))) }
