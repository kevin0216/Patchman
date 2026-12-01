.pragma library
.import "../i18n/Tr.js" as Tr
.import "NfcTypes.js" as Ty
// Card emulator text (Tr.js), plus the card types' own (NfcTypes.js)

var T = {
    "Card emulator": ["卡片模擬器", "カードエミュレーター"],
    "Off": ["關閉", "オフ"],
    "Cards": ["卡片", "カード"],
    "No cards": ["沒有卡片", "カードがありません"],
    "Add a card from a computer": ["從電腦新增卡片", "パソコンからカードを追加"],
    "Hold the reader to the N mark": ["將讀卡機靠近 N 標記", "リーダーを N マークに近づけてください"],
    "Emulating %1": ["正在模擬 %1", "%1 をエミュレート中"],
    "Emulating": ["正在模擬", "エミュレート中"],
    // NfcSplash.qml says "Card read" too
    "NFC is off": ["NFC 已關閉", "NFC がオフです"],
    "Turn on NFC in Settings": ["在設定中開啟 NFC", "設定で NFC をオンにしてください"],
    // Read from a card (Add a card)
    "Read from a card": ["從卡片讀取", "カードから読み取る"],
    "Card key": ["卡片金鑰", "カードキー"],
    "32 hex digits": ["32 位十六進位數字", "16進数32桁"],
    "A card key is 32 hex digits": ["卡片金鑰為 32 位十六進位數字", "カードキーは16進数32桁です"],
    "Reading a card…": ["正在讀取卡片…", "カードを読み取り中…"],
    "Hold the card to the N mark": ["請將卡片靠近 N 標誌", "カードをNマークにかざしてください"],
    "Hold a card to the N mark to fill this in": ["將卡片靠近 N 標誌即可自動填入", "カードをNマークにかざすと自動で入力されます"],
    "Turn on NFC to read a card": ["請先開啟 NFC 才能讀取卡片", "カードを読み取るにはNFCをオンにしてください"],
    "Card read": ["已讀取卡片", "カードを読み取りました"],
    "No card was held to the N mark": ["沒有偵測到卡片", "カードが検出されませんでした"],
    "Could not read the card": ["無法讀取卡片", "カードを読み取れませんでした"],
    // NFC-off panel (NfcOffNotice.qml), Sony's own words for the switch
    "The card emulator needs NFC.": ["卡片模擬器需要使用 NFC。", "カードエミュレーターにはNFCが必要です。"],
    "Turn on NFC": ["開啟 NFC", "NFCをオンにする"],
    "Turning on NFC…": ["正在開啟 NFC…", "NFCをオンにしています…"],
    "Turn on NFC in Settings, under Bluetooth": ["請在「設定」的 Bluetooth 項目下開啟 NFC", "設定の「Bluetooth」にあるNFCをオンにしてください"],
    "FeliCa card": ["FeliCa 卡", "FeliCa カード"],
    "Card emulator unavailable": ["無法使用卡片模擬器", "カードエミュレーターを使用できません"],
    "Not a valid card file": ["不是有效的卡片檔案", "有効なカードファイルではありません"],
    // pmnfc stopped the card as USB mass storage came on
    "Stopped for USB mass storage": ["已因 USB 大型儲存裝置停止", "USBマスストレージのため停止しました"],
    "Could not start the card": ["無法啟動卡片", "カードを開始できませんでした"],
    "Card not found": ["找不到卡片", "カードが見つかりません"],
    // page Options menu, Sony's word for it
    "Options": ["選項", "オプション"],
    "Emulate with screen off": ["螢幕關閉時繼續模擬", "画面オフ中もエミュレート"],
    // cards added on the Walkman (NfcAddCard.qml) and pmnfc's answers
    "Add a card": ["新增卡片", "カードを追加"],
    "Card": ["卡片", "カード"],
    "Card ID": ["卡片 ID", "カード ID"],
    "Name": ["名稱", "名前"],
    "Not set": ["未設定", "未設定"],
    "Optional": ["選填", "任意"],
    "Save": ["儲存", "保存"],
    "Saving…": ["正在儲存…", "保存中…"],
    "Generate an ID": ["產生一組 ID", "IDを生成する"],
    "Generated · tap to change": ["已產生・點擊可更換", "生成済み・タップで変更"],
    "Type or read an ID": ["輸入或讀取 ID", "IDを入力または読み取る"],
    "Card added": ["已新增卡片", "カードを追加しました"],
    // card menu (press and hold) and the edit form
    "Edit": ["編輯", "編集"],
    "Remove": ["移除", "削除"],
    "Cancel": ["取消", "キャンセル"],
    "Remove %1?": ["要移除「%1」嗎？", "「%1」を削除しますか？"],
    "Edit card": ["編輯卡片", "カードを編集"],
    "Card saved": ["已儲存卡片", "カードを保存しました"],
    "Card removed": ["已移除卡片", "カードを削除しました"],
    "Could not remove the card": ["無法移除卡片", "カードを削除できませんでした"],
    "16 hex digits": ["16 位十六進位數字", "16 桁の 16 進数"],
    "Enter the card's ID": ["請輸入卡片 ID", "カード ID を入力してください"],
    "Not a valid card": ["不是有效的卡片", "有効なカードではありません"],
    "Not a valid card name": ["不是有效的卡片名稱", "有効なカード名ではありません"],
    "A card with this name already exists": ["已有同名的卡片", "同じ名前のカードがあります"],
    "Could not save the card": ["無法儲存卡片", "カードを保存できませんでした"],
    "A card ID is 16 hex digits": ["卡片 ID 為 16 位十六進位數字", "カード ID は 16 桁の 16 進数です"]
}

// red for errors (Sony's viewstyle has no R1, its colours come from C++)
var errorColor = "#ff5a5a"

var all = null
function t(s) {
    if (!all) {
        all = {}
        for (var k in T) all[k] = T[k]
        for (var k2 in Ty.T) all[k2] = Ty.T[k2]
    }
    return Tr.pick.apply(null, [all].concat(Array.prototype.slice.call(arguments)))
}
