.pragma library
.import "Tr.js" as Tr
// Patchman NW-ZX300 port (r36): Traditional Chinese and Japanese for Patchman's own screens
// (v1.5.1's PEQ, Audio Path, Go to, sorting and cassette text, its menu and Settings rows in
// Sony's screens) and the port's search and Bluetooth receiver. Sony's own words are used where
// Sony has the term (its zh_HK and ja_JP translations): 演出者/アーティスト, 專輯/アルバム,
// 程式庫/ライブラリー, 均衡器/イコライザー, 播放設定/再生設定, 取消/キャンセル, 確定/OK.
// Wi-Fi and the network player keep their own tables (ui/wifi, ui/net); DSEE Ultimate uses the
// NW-ZX500's own text (ui/dsee/DseeText.js).
//
// PmText.t("English", args...) gives the text in Sony's current language (Tr.js); text that is
// not in the table (a profile name, Sony's format text) comes back unchanged.

var T = {
    // Search (ui/search)
    "Search": ["搜尋", "検索"],
    "Type a search…": ["輸入要搜尋的文字…", "検索する文字を入力…"],
    "Searching…": ["正在搜尋…", "検索しています…"],
    "Searching… %1 / %2": ["正在搜尋… %1 / %2", "検索しています… %1 / %2"],
    "No matches": ["沒有符合的項目", "該当する項目はありません"],
    "Dictionary unavailable": ["無法使用字典", "辞書を利用できません"],
    "Cancel": ["取消", "キャンセル"],
    "OK": ["確定", "OK"],

    // r50: Look up lyrics for Sony's player (its options, ui/lyrics/LyricsLookup.qml); Sony's
    // Display Lyrics is 顯示歌詞 / 歌詞表示
    "Look up lyrics": ["搜尋歌詞", "歌詞を検索"],
    "Looking up lyrics…": ["正在搜尋歌詞…", "歌詞を検索しています…"],
    "No song is playing.": ["沒有正在播放的歌曲。", "再生中の曲がありません。"],
    "Timed lyrics saved (%1 lines). Display Lyrics shows them.": ["已儲存同步歌詞（%1 行）。可在「顯示歌詞」中查看。", "同期歌詞を保存しました（%1行）。「歌詞表示」で表示できます。"],
    "YouTube Music has this song's lyrics only without timing. Nothing was saved.": ["YouTube Music 只有此歌曲未同步的歌詞，沒有儲存。", "YouTube Music にはこの曲の同期していない歌詞しかありません。保存していません。"],
    "YouTube Music has no lyrics for this song.": ["YouTube Music 沒有此歌曲的歌詞。", "YouTube Music にこの曲の歌詞はありません。"],
    "This song was not found on YouTube Music.": ["在 YouTube Music 上找不到此歌曲。", "YouTube Music でこの曲が見つかりませんでした。"],
    "This song already has a lyrics file. It was kept as it is.": ["此歌曲已有歌詞檔案，已保留原檔。", "この曲にはすでに歌詞ファイルがあります。そのまま残しました。"],
    "This song's file was not found in the music library.": ["在音樂庫中找不到此歌曲的檔案。", "ミュージックライブラリにこの曲のファイルが見つかりません。"],
    "Connect to Wi-Fi to look up lyrics.": ["請連線至 Wi-Fi 以搜尋歌詞。", "歌詞を検索するには Wi-Fi に接続してください。"],
    "The lyrics file could not be saved.": ["無法儲存歌詞檔案。", "歌詞ファイルを保存できませんでした。"],
    "YouTube Music did not answer. Try again later.": ["YouTube Music 沒有回應，請稍後再試。", "YouTube Music から応答がありません。後でもう一度お試しください。"],
    "No answer. Try again.": ["沒有回應，請再試一次。", "応答がありません。もう一度お試しください。"],

    // Bluetooth receiver (ui/btrx)
    "No track information": ["沒有歌曲資訊", "曲の情報がありません"],
    "This app can't seek": ["此應用程式無法調整播放位置", "このアプリは再生位置を変更できません"],
    "Phone volume": ["手機音量", "スマートフォンの音量"],

    // Audio Path (v1.5.1 AudioPath.qml, menus and title)
    "Audio Path": ["音訊路徑", "オーディオパス"],
    "Unknown": ["未知", "不明"],
    "ON": ["開啟", "オン"],
    "OFF": ["關閉", "オフ"],
    "Wired headphones": ["有線耳機", "有線ヘッドホン"],
    "USB audio": ["USB 音訊", "USBオーディオ"],
    "Line out": ["線路輸出", "ライン出力"],
    "None (PEQ off)": ["無 (PEQ 關閉)", "なし (PEQ オフ)"],
    "ON (configured)": ["開啟 (已設定)", "オン (設定済み)"],
    "%1 dB (profile)": ["%1 dB (設定檔)", "%1 dB (プロファイル)"],
    "Not specified (profile)": ["未指定 (設定檔)", "指定なし (プロファイル)"],
    "SONY FORMAT INFO": ["SONY 格式資訊", "SONY フォーマット情報"],
    "DIRECT SOURCE": ["DIRECT SOURCE", "ダイレクトソース"],
    "PARAMETRIC EQ": ["參數均衡器", "パラメトリックEQ"],
    "SELECTED PROFILE": ["選取的設定檔", "選択中のプロファイル"],
    "PROFILE PREAMP": ["設定檔前級增益", "プロファイルのプリアンプ"],
    "OUTPUT CONNECTION": ["輸出連接", "出力先"],
    "Format text is reported by Sony. Output stream format is not verified. PEQ status shows configuration, not proof of live processing.":
        ["格式資訊由 Sony 提供，輸出串流的格式未經驗證。PEQ 狀態只顯示設定，不代表正在即時處理。",
         "フォーマット表示は Sony によるもので、出力ストリームの形式は確認していません。PEQ の状態は設定内容で、実際に処理中であることを示すものではありません。"],

    // Parametric EQ (ui/PeqPanel.qml, r45 in place of v1.5.1's; Settings row, PEQ helper messages)
    "Parametric EQ": ["參數均衡器", "パラメトリックEQ"],
    "On / Off and .txt profiles": ["開啟／關閉及 .txt 設定檔", "オン／オフと .txt プロファイル"],
    "No profile selected": ["未選取設定檔", "プロファイルが選択されていません"],
    "Load profile (.txt)": ["載入設定檔 (.txt)", "プロファイルを読み込む (.txt)"],
    "Refresh": ["重新整理", "更新"],
    "No .txt profiles in PEQ": ["PEQ 資料夾中沒有 .txt 設定檔", "PEQ フォルダーに .txt プロファイルがありません"],
    "Tap a profile to load and enable it.": ["點選設定檔即可載入並啟用。", "プロファイルをタップすると読み込んで有効にします。"],
    "Choose a .txt profile below.": ["請在下方選擇 .txt 設定檔。", "下の .txt プロファイルを選んでください。"],
    "Applying...": ["正在套用...", "適用しています..."],
    "Cannot write PEQ request. Refresh and try again.": ["無法寫入 PEQ 要求。請重新整理後再試一次。", "PEQ の要求を書き込めません。更新してからもう一度お試しください。"],
    "PEQ backend unavailable. Check the PEQ log.": ["無法使用 PEQ 處理程式。請查看 PEQ 記錄。", "PEQ の処理を利用できません。PEQ のログを確認してください。"],
    "No response. Refresh to check the current setting.": ["沒有回應。請重新整理以確認目前的設定。", "応答がありません。更新して現在の設定を確認してください。"],
    "More than 128 profiles; reduce the PEQ folder": ["設定檔超過 128 個，請減少 PEQ 資料夾中的檔案", "プロファイルが 128 個を超えています。PEQ フォルダーのファイルを減らしてください"],
    "Invalid profile filename": ["設定檔名稱無效", "プロファイルのファイル名が無効です"],
    "Profile is not a regular file": ["設定檔不是一般檔案", "プロファイルが通常のファイルではありません"],
    "Invalid PEQ request": ["PEQ 要求無效", "PEQ の要求が無効です"],
    "Invalid request ID": ["要求 ID 無效", "要求 ID が無効です"],

    // Sorting Options (ui/SortingOptions.qml, r45 in place of v1.5.1's; Settings row)
    "Sorting Options": ["排序選項", "並べ替え"],
    "Album order inside an artist": ["演出者內的專輯順序", "アーティスト内のアルバムの順番"],
    "Albums inside an artist": ["演出者內的專輯", "アーティスト内のアルバム"],
    "Newest first": ["最新的優先", "新しい順"],
    "Oldest first": ["最舊的優先", "古い順"],
    "Albums without a year stay at the end of year order.": ["沒有年份的專輯在依年份排序時會排在最後。", "年のないアルバムは年順の最後に表示されます。"],
    "Saved. Open an artist to use this order.": ["已儲存。開啟演出者即可使用此順序。", "保存しました。アーティストを開くとこの順番で表示されます。"],
    "Could not save. Please try again.": ["無法儲存。請再試一次。", "保存できませんでした。もう一度お試しください。"],
    "Setting timed out. Please try again.": ["設定逾時。請再試一次。", "設定がタイムアウトしました。もう一度お試しください。"],

    // Buttons Locked by HOLD (ui/settings/HoldKeys.qml, r45; Device Settings row)
    "Buttons Locked by HOLD": ["HOLD 鎖定的按鈕", "HOLDでロックするボタン"],
    "While HOLD is on, lock": ["HOLD 開啟時鎖定", "HOLD中にロックする"],
    "All": ["全部", "すべて"],
    "Volumes": ["音量鍵", "音量ボタン"],
    "Play Controls": ["播放控制鍵", "再生操作ボタン"],
    "Touch Screen Only": ["僅觸控螢幕", "タッチパネルのみ"],
    "Every button (Sony's HOLD)": ["所有按鈕 (Sony 原本的 HOLD)", "すべてのボタン (ソニーのHOLD)"],
    "Play controls still work": ["仍可使用播放控制鍵", "再生操作ボタンは使えます"],
    "Volume still works": ["仍可調整音量", "音量は変えられます"],
    "Every button still works": ["所有按鈕仍可使用", "すべてのボタンが使えます"],
    "Touch Screen Only locks just the touch screen: also turn on the touch screen setting above, or HOLD locks nothing.":
        ["「僅觸控螢幕」只鎖定觸控螢幕：請一併開啟上方的觸控螢幕設定，否則 HOLD 不會鎖定任何東西。",
         "「タッチパネルのみ」はタッチパネルだけをロックします。上のタッチパネルの設定もオンにしてください。オフのままだと HOLD は何もロックしません。"],
    "Except with All, holding the power button opens the power menu. The touch screen follows the setting above.":
        ["除了「全部」以外，長按電源鍵會開啟電源選單。觸控螢幕依照上方的設定。",
         "「すべて」以外では、電源ボタンの長押しで電源メニューが開きます。タッチパネルは上の設定に従います。"],

    // Cassette Screen (v1.5.1 Settings row and CassettePreferences.qml)
    "Cassette Screen": ["卡帶畫面", "カセット画面"],
    "Show cassette while HOLD is on": ["HOLD 開啟時顯示卡帶", "HOLD 中にカセットを表示"],
    "Loading...": ["正在載入...", "読み込んでいます..."],
    "Could not save cassette setting. Try again.": ["無法儲存卡帶設定。請再試一次。", "カセットの設定を保存できませんでした。もう一度お試しください。"],
    "Cassette setting timed out. Choose On or Off to retry.": ["卡帶設定逾時。請再次選擇開啟或關閉。", "カセットの設定がタイムアウトしました。オンかオフを選び直してください。"],
    "Remaining · ": ["剩餘 · ", "残り · "],

    // Unit information (v1.5.1 row)
    "Installed patch": ["已安裝的修補程式", "インストール済みのパッチ"],

    // Go to (v1.5.1 GoToNavigator_v11.qml, GoToLogic_v11.js, menu)
    "Go to": ["前往", "移動"],
    "Album": ["專輯", "アルバム"],
    "Album Artist": ["專輯演出者", "アルバムアーティスト"],
    "Opening library...": ["正在開啟程式庫...", "ライブラリーを開いています..."],
    "Playing track information is unavailable.": ["無法取得正在播放的歌曲資訊。", "再生中の曲の情報を取得できません。"],
    "The playing track changed. Open Go to again.": ["正在播放的歌曲已變更。請再次開啟「前往」。", "再生中の曲が変わりました。もう一度「移動」を開いてください。"],
    "Library metadata does not match the playing track.": ["程式庫資料與正在播放的歌曲不符。", "ライブラリーの情報が再生中の曲と一致しません。"],
    "Library list is too large for this trial.": ["程式庫清單過大，無法使用此功能。", "ライブラリーのリストが大きすぎるため利用できません。"],
    "Opening the library timed out. Please try again.": ["開啟程式庫逾時。請再試一次。", "ライブラリーを開く操作がタイムアウトしました。もう一度お試しください。"],
    "Artist library icon is ambiguous.": ["無法辨識演出者的程式庫圖示。", "アーティストのライブラリーアイコンを特定できません。"],
    "Enable the Artist icon in the music library first.": ["請先在音樂程式庫中啟用演出者圖示。", "先に音楽ライブラリーでアーティストのアイコンを表示してください。"],
    "Cannot open the Artist list.": ["無法開啟演出者清單。", "アーティストのリストを開けません。"],
    "Cannot open the Album Artist.": ["無法開啟專輯演出者。", "アルバムアーティストを開けません。"],
    "Cannot open the album.": ["無法開啟專輯。", "アルバムを開けません。"],
    "Native library navigation is unavailable.": ["無法使用程式庫瀏覽功能。", "ライブラリーの移動機能を利用できません。"],
    "Native row index is unavailable.": ["無法取得清單中的位置。", "リスト内の位置を取得できません。"],
    "More than one native row matches this record.": ["有多個項目符合此資料。", "この情報に一致する項目が複数あります。"],
    "Album Artist not found. Check Playback Settings > Artist list display.": ["找不到專輯演出者。請檢查「播放設定 > 演出者清單顯示」。", "アルバムアーティストが見つかりません。「再生設定 > アーティストリストの表示切り替え」を確認してください。"],
    "The matching native library record was not found.": ["找不到對應的程式庫資料。", "一致するライブラリーの情報が見つかりません。"]
}

function t(english) { return Tr.pick.apply(null, [T].concat(Array.prototype.slice.call(arguments))) }

// Audio Path values: fixed text, or "N dB (profile)".
function value(v) {
    var s = String(v)
    var m = /^(-?[0-9.]+) dB \(profile\)$/.exec(s)
    return m ? t("%1 dB (profile)", m[1]) : t(s)
}
