.pragma library
.import "../i18n/Tr.js" as Tr
// NW-ZX300 port r36: the network player (YouTube Music, the DLNA receiver) in English,
// Traditional Chinese and Japanese (Tr.js picks by Sony's own language). Sony's wording where its
// translation has the term (關閉/オフ, 取消/キャンセル); YouTube Music's own app wording for its
// features (Up next 接下來播放/次の曲, Play next 接著播放/次に再生, Add to queue 加入播放佇列/
// キューに追加, Autoplay 自動播放/自動再生).
// netplayd's text arrives in English (page titles, its library's section names, playback errors,
// the sign-in status); tm() translates what this table has. YouTube's own text (its section
// titles, its error reasons) comes in Sony's language from YouTube itself: NetState tells netplayd
// the language ("lang"), which it passes on as YouTube's hl.

var T = {
    // Home tiles, pages
    "YouTube Music": ["YouTube Music", "YouTube Music"],
    "DLNA": ["DLNA", "DLNA"],
    "Card emulator": ["卡片模擬器", "カードエミュレーター"],   // r43: the card emulator's Home tile
    "Home": ["首頁", "ホーム"],
    "Search": ["搜尋", "検索"],
    "New search": ["新的搜尋", "新しい検索"],
    "Search YouTube Music": ["搜尋 YouTube Music", "YouTube Music を検索"],
    // r42: the title over a search's results (Sony's translation has no such title)
    "Search Result": ["搜尋結果", "検索結果"],
    "Clear search history": ["清除搜尋記錄", "検索履歴を消去"],
    "Recently played": ["最近播放", "最近再生した曲"],
    "Favorites": ["我的最愛", "お気に入り"],
    "Songs": ["歌曲", "曲"],
    "Albums": ["專輯", "アルバム"],
    "Playlists": ["播放清單", "プレイリスト"],
    "Artists": ["演出者", "アーティスト"],
    "Other": ["其他", "その他"],
    // r41: after an artist's Albums and Singles & EPs (YouTube Music's own wording)
    "Show all": ["顯示全部", "すべて表示"],
    "Loading…": ["正在載入…", "読み込み中…"],
    "YouTube Music did not answer.": ["YouTube Music 沒有回應。", "YouTube Music から応答がありません。"],
    // r40: the pages while Wi-Fi is off or not connected (NetNoWifi.qml)
    "This feature requires an Internet connection over Wi-Fi.": ["此功能需要透過 Wi-Fi 連線至網際網路。", "この機能を使うには、Wi-Fi でインターネットに接続してください。"],
    "Wi-Fi settings": ["Wi-Fi 設定", "Wi-Fi設定"],
    "Connect to Wi-Fi to use YouTube Music.": ["連接 Wi-Fi 後即可使用 YouTube Music。", "YouTube Music を使うには Wi-Fi に接続してください。"],
    "Nothing here.": ["這裡沒有內容。", "ここには何もありません。"],
    "Try again": ["重試", "再試行"],
    "The network did not answer.": ["網路沒有回應。", "ネットワークから応答がありません。"],
    // a row's options
    "Remove from search history": ["從搜尋記錄中移除", "検索履歴から削除"],
    "Play next": ["接著播放", "次に再生"],
    "Add to queue": ["加入播放佇列", "キューに追加"],
    "Add to favorites": ["加入我的最愛", "お気に入りに追加"],
    "Remove from favorites": ["從我的最愛中移除", "お気に入りから削除"],
    "In favorites": ["已在我的最愛", "お気に入り登録済み"],
    // Now Playing, Up next
    "Up next": ["接下來播放", "次の曲"],
    "Remove from Up next": ["從接下來播放中移除", "次の曲から削除"],
    "Autoplay": ["自動播放", "自動再生"],
    // r39: Sony's setting rows do not wrap; each language breaks the line itself
    "Similar songs play when\nthe queue ends": ["播放佇列結束後\n播放類似的歌曲", "キューの最後まで再生すると\n似た曲を再生します"],
    "Nothing queued.": ["播放佇列中沒有歌曲。", "キューに曲がありません。"],
    // r45 (owner: Now Playing's Lyrics, LyricsView.qml; YouTube Music's own word for its tab, 歌詞)
    "Lyrics": ["歌詞", "歌詞"],
    "No lyrics for this song.": ["這首歌曲沒有歌詞。", "この曲の歌詞はありません。"],
    // r42: Up next's switch for netplayd's cache of the queue's songs (cache.rs)
    "No favorites yet.": ["我的最愛中還沒有項目。", "お気に入りはまだありません。"],
    // r39: the player options (Sony's Options button on Now Playing); Sony's wording where its own
    // menus have the term (オプション, サウンド設定; 選項, 音效設定)
    "Options": ["選項", "オプション"],
    // r41: Sony's player's "Change Playback Screen" and its choices: Sony's own text (sony()), these
    // only where Sony's translation is not there (Sony's zh_HK and ja_JP wording)
    "Change Playback Screen": ["變更播放畫面", "再生画面表示切り替え"],
    "Standard": ["標準", "基本"],
    "Spectrum Analyzer": ["頻譜分析器", "スペクトラムアナライザー"],
    "Digital Peak Meter": ["數位峰值表", "デジタルピークメーター"],
    "Settings": ["設定", "設定"],
    "Power off or restart?": ["要關機或重新啟動嗎？", "電源オフ、または\n再起動しますか？"],
    "Restart": ["重新啟動", "再起動"],
    "Power off": ["關機", "電源オフ"],
    "Restarting…": ["正在重新啟動…", "再起動しています…"],
    "Sound settings": ["音效設定", "サウンド設定"],
    "Sony sound processing": ["Sony 音效處理", "ソニーの音質処理"],
    // signing in
    "YouTube Sign-in": ["YouTube 登入", "YouTube へのログイン"],
    "Sign in": ["登入", "ログイン"],
    "Signed in": ["已登入", "ログイン済み"],
    "Sign out": ["登出", "ログアウト"],
    "From your phone or computer": ["使用手機或電腦", "スマートフォンまたはパソコンから"],
    "Signed in to YouTube": ["已登入 YouTube", "YouTube にログイン済み"],
    "YouTube updated its player: refresh": ["YouTube 已更新播放器：請重新整理", "YouTube のプレーヤーが更新されました：更新してください"],
    "Signed in as %1.": ["已以 %1 的身分登入。", "%1 としてログインしています。"],
    "Signed in.": ["已登入。", "ログインしています。"],
    "YouTube updated its player: open the page below again to refresh it.": ["YouTube 已更新播放器：請再次開啟下方的網頁以重新整理。", "YouTube のプレーヤーが更新されました。下のページをもう一度開いて更新してください。"],
    "Sign in to YouTube so the Walkman can play when YouTube asks it to prove it is not a bot.": ["請登入 YouTube，這樣當 YouTube 要求證明不是機器人時，Walkman 仍可播放。", "YouTube にログインしておくと、YouTube からボットでないことの確認を求められても Walkman で再生できます。"],
    "On a phone or computer on the same Wi-Fi, open": ["在連接同一個 Wi-Fi 的手機或電腦上開啟", "同じ Wi-Fi に接続したスマートフォンまたはパソコンで次のページを開き"],
    "and enter this code": ["並輸入這組代碼", "このコードを入力してください"],
    "Connect to Wi-Fi to sign in.": ["連接 Wi-Fi 後即可登入。", "ログインするには Wi-Fi に接続してください。"],
    "Opening…": ["正在開啟…", "開いています…"],
    "Keep this screen open until the page says it is done.": ["請保持此畫面開啟，直到網頁顯示完成為止。", "ページに完了と表示されるまで、この画面を開いたままにしてください。"],
    "Open the page again": ["再次開啟網頁", "ページをもう一度開く"],
    // r45: the account while the sign-in works (no sign-in page then)
    "YouTube account": ["YouTube 帳號", "YouTube アカウント"],
    "To sign in with another account, sign out first.": ["要改用其他帳號登入，請先登出。", "別のアカウントでログインするには、先にログアウトしてください。"],
    "Open the sign-in page": ["開啟登入網頁", "ログインページを開く"],
    "YouTube refused this sign-in (it may have expired). Sign in again on the page below.": ["YouTube 拒絕了這個登入（可能已過期）。請在下方的網頁重新登入。", "YouTube がこのログインを拒否しました（期限切れの可能性があります）。下のページでもう一度ログインしてください。"],
    "YouTube refused the sign-in: sign in again": ["YouTube 拒絕了登入：請重新登入", "YouTube がログインを拒否しました：もう一度ログインしてください"],
    // the sign-in page's progress (netplayd pair.rs)
    "Waiting for your phone or computer…": ["正在等待手機或電腦…", "スマートフォンまたはパソコンを待っています…"],
    "The sign-in page closed after 15 minutes.": ["登入網頁已在 15 分鐘後關閉。", "ログインページは 15 分後に閉じられました。"],
    "Sign-in stopped after 5 wrong codes. Open it again to get a new code.": ["代碼輸入錯誤 5 次，已停止登入。請重新開啟以取得新代碼。", "コードを 5 回間違えたため、ログインを中止しました。もう一度開いて新しいコードを取得してください。"],
    "Your browser is getting YouTube's player…": ["瀏覽器正在取得 YouTube 的播放器…", "ブラウザーが YouTube のプレーヤーを取得しています…"],
    "Your browser is preparing YouTube's player…": ["瀏覽器正在準備 YouTube 的播放器…", "ブラウザーが YouTube のプレーヤーを準備しています…"],
    "Checking your sign-in with YouTube…": ["正在向 YouTube 確認登入…", "YouTube でログインを確認しています…"],
    "The sign-in could not be saved.": ["無法儲存登入資料。", "ログイン情報を保存できませんでした。"],
    "Signed in as %1. Your browser is preparing YouTube's player…": ["已以 %1 的身分登入。瀏覽器正在準備 YouTube 的播放器…", "%1 としてログインしました。ブラウザーが YouTube のプレーヤーを準備しています…"],
    "YouTube did not accept those cookies. Waiting for your phone or computer…": ["YouTube 不接受這些 Cookie。正在等待手機或電腦…", "YouTube がこの Cookie を受け付けませんでした。スマートフォンまたはパソコンを待っています…"],
    "YouTube could not be reached. Waiting for your phone or computer…": ["無法連線到 YouTube。正在等待手機或電腦…", "YouTube に接続できませんでした。スマートフォンまたはパソコンを待っています…"],
    "Checking the prepared player on the Walkman…": ["正在 Walkman 上檢查準備好的播放器…", "Walkman で準備されたプレーヤーを確認しています…"],
    "The player is ready, but the Walkman is not signed in yet.": ["播放器已就緒，但 Walkman 尚未登入。", "プレーヤーの準備はできましたが、Walkman はまだログインしていません。"],
    "Ready. YouTube Music plays signed in.": ["完成。YouTube Music 將以登入狀態播放。", "完了しました。YouTube Music はログインした状態で再生されます。"],
    "Ready. YouTube Music plays signed in as %1.": ["完成。YouTube Music 將以 %1 的身分播放。", "完了しました。YouTube Music は %1 としてログインした状態で再生されます。"],
    "The Walkman's check of the prepared player did not match.": ["Walkman 對準備好的播放器的檢查結果不一致。", "準備されたプレーヤーの Walkman での確認結果が一致しませんでした。"],
    "Connect the Walkman to Wi-Fi first.": ["請先將 Walkman 連接到 Wi-Fi。", "先に Walkman を Wi-Fi に接続してください。"],
    "The sign-in page could not be opened.": ["無法開啟登入網頁。", "ログインページを開けませんでした。"],
    // playback (netplayd player.rs, output.rs, jsc.rs, yt.rs)
    "The headphone output is busy.": ["耳機輸出正在使用中。", "ヘッドホン出力が使用中です。"],
    // r43: the network did not come back for a song (netplayd player.rs NETWORK_LOST)
    "The network connection was lost. Playback stopped.": ["網路連線已中斷，已停止播放。", "ネットワーク接続が切断されたため、再生を停止しました。"],
    "The Walkman is short of memory right now; try this song again in a moment.": ["Walkman 目前記憶體不足，請稍後再試一次這首歌。", "Walkman のメモリーが不足しています。しばらくしてからもう一度この曲を再生してください。"],
    "YouTube is asking this Walkman to sign in to prove it is not a bot. Playback stopped; sign in from YouTube Music ▸ Sign in, or try again later.": ["YouTube 要求這台 Walkman 登入以證明不是機器人。已停止播放；請從「YouTube Music ▸ 登入」登入，或稍後再試。", "YouTube がボットでないことを確認するため、この Walkman にログインを求めています。再生を停止しました。「YouTube Music ▸ ログイン」からログインするか、しばらくしてからお試しください。"],
    "YouTube refused this Walkman's sign-in (it may have expired). Playback stopped; sign in again from YouTube Music ▸ Sign in.": ["YouTube 拒絕了這台 Walkman 的登入（可能已過期）。已停止播放；請從「YouTube Music ▸ 登入」重新登入。", "YouTube がこの Walkman のログインを拒否しました（期限切れの可能性があります）。再生を停止しました。「YouTube Music ▸ ログイン」からもう一度ログインしてください。"],
    "YouTube updated its player. Open YouTube Music ▸ Sign in on the Walkman, then the page it shows on your phone or computer, to refresh it.": ["YouTube 已更新播放器。請在 Walkman 上開啟「YouTube Music ▸ 登入」，再於手機或電腦上開啟顯示的網頁以重新整理。", "YouTube のプレーヤーが更新されました。Walkman で「YouTube Music ▸ ログイン」を開き、表示されたページをスマートフォンまたはパソコンで開いて更新してください。"],
    // the DLNA receiver
    "DLNA receiver": ["DLNA 接收器", "DLNA レシーバー"],
    "Off": ["關閉", "オフ"],
    "Visible as “%1”": ["顯示為「%1」", "「%1」として表示中"],
    "Waiting for Wi-Fi": ["正在等待 Wi-Fi", "Wi-Fi を待っています"],
    "The network player is not running.": ["網路播放器未執行。", "ネットワークプレーヤーが動作していません。"],
    "Turn the receiver on to play from a phone or computer over Wi-Fi.": ["開啟接收器後，即可透過 Wi-Fi 從手機或電腦播放。", "レシーバーをオンにすると、Wi-Fi 経由でスマートフォンやパソコンから再生できます。"],
    "Connect to Wi-Fi in Settings ▸ Wi-Fi.": ["請在「設定 ▸ Wi-Fi」中連接 Wi-Fi。", "「設定 ▸ Wi-Fi」で Wi-Fi に接続してください。"],
    "In a DLNA or UPnP app on your phone or computer, choose “%1” as the player. FLAC, ALAC, WAV, MP3, AAC and Ogg Vorbis play; above 48 kHz is converted to 44.1 or 48 kHz.": ["在手機或電腦的 DLNA 或 UPnP 應用程式中，選擇「%1」作為播放器。可播放 FLAC、ALAC、WAV、MP3、AAC 及 Ogg Vorbis；高於 48 kHz 的音訊會轉換為 44.1 或 48 kHz。", "スマートフォンまたはパソコンの DLNA/UPnP アプリで、プレーヤーとして「%1」を選んでください。FLAC、ALAC、WAV、MP3、AAC、Ogg Vorbis を再生できます。48 kHz を超えるものは 44.1 kHz または 48 kHz に変換されます。"],
    "Now playing": ["正在播放", "再生中"],
    // r45 (owner: a song in a format the player does not play shows a dialog): Sony's OK dialog's text
    // (NetHome checkUnplayable), and netplayd's message under the song
    "This song can't be played: %1 audio is not supported.": ["無法播放這首歌曲：不支援 %1 音訊。", "この曲は再生できません：%1 の音声には対応していません。"],
    "This song can't be played: its format is not supported.": ["無法播放這首歌曲：不支援此音訊格式。", "この曲は再生できません：この形式には対応していません。"],
    "This song can't be played: it is DRM-protected.": ["無法播放這首歌曲：此歌曲受 DRM 保護。", "この曲は再生できません：DRM で保護されています。"],
    "Can't play DRM-protected audio": ["無法播放受 DRM 保護的音訊", "DRM で保護された音声は再生できません"],
    "Can't play %1 audio": ["無法播放 %1 音訊", "%1 の音声は再生できません"],
    // r46: downloads for offline listening (YouTube Music's app: 下載/ダウンロード, 已下載/ダウンロード済み)
    "Downloads": ["下載項目", "ダウンロード"],
    "Download": ["下載", "ダウンロード"],
    "Download album": ["下載專輯", "アルバムをダウンロード"],
    "Download playlist": ["下載播放清單", "プレイリストをダウンロード"],
    "Remove download": ["移除下載項目", "ダウンロードを削除"],
    "Cancel download": ["取消下載", "ダウンロードをキャンセル"],
    "Downloaded": ["已下載", "ダウンロード済み"],
    "Downloading…": ["正在下載…", "ダウンロード中…"],
    "Waiting to download": ["等待下載", "ダウンロード待ち"],
    "No downloads yet": ["尚未下載任何歌曲", "ダウンロードした曲はありません"],
    "Hold a song or an album, then choose Download.": ["按住歌曲或專輯，再選擇「下載」。", "曲やアルバムを長押しして「ダウンロード」を選びます。"],
    "1 song · %1 MB": ["1 首歌曲 · %1 MB", "1 曲 · %1 MB"],
    "%1 songs · %2 MB": ["%1 首歌曲 · %2 MB", "%1 曲 · %2 MB"],
    "%1 of %2 songs": ["%1/%2 首歌曲", "%1/%2 曲"],
    "1 song, to listen without the Internet": ["1 首歌曲，不需網路即可聆聽", "1 曲、インターネットなしで聴けます"],
    "%1 songs, to listen without the Internet": ["%1 首歌曲，不需網路即可聆聽", "%1 曲、インターネットなしで聴けます"],
    "1 song waiting": ["1 首歌曲等待中", "1 曲が待機中"],
    "%1 songs waiting": ["%1 首歌曲等待中", "%1 曲が待機中"],
    "%1 waiting": ["%1 首等待中", "%1 曲待機中"],
    "Waiting for the Internet": ["等待網際網路連線", "インターネット接続を待っています"],
    "Waiting while a song loads": ["歌曲載入時暫停", "曲の読み込み中は待機します"],
    "Waiting for YouTube's sign-in": ["等待 YouTube 登入", "YouTube のサインインを待っています"],
    "YouTube asked to wait: going on later": ["YouTube 要求稍候：稍後繼續", "YouTube の要求で待機中：後で再開します"],
    "Waiting for free memory": ["等待可用記憶體", "空きメモリを待っています"],
    "Not enough free storage": ["儲存空間不足", "ストレージの空きが足りません"],
    "The storage is in use by a computer": ["儲存空間正由電腦使用中", "ストレージはコンピューターで使用中です"],
    "Some songs could not be downloaded": ["部分歌曲無法下載", "一部の曲をダウンロードできませんでした"],
    // r47: Up next's Autoplay without the network
    "Off without the Internet": ["沒有網路時關閉", "インターネット未接続のためオフ"]
}

// t("English", args...): the player's own text
function t(s) { return Tr.pick.apply(null, [T].concat(Array.prototype.slice.call(arguments))) }

// tm(text): text netplayd sent, translated when the table has it (as is, or as a key whose %1,
// %2 stand for the parts that change); anything else (YouTube's own text) stays as sent
function tm(text) {
    if (!text) return ""
    if (T[text]) return t(text)
    for (var key in T) {
        if (key.indexOf("%1") < 0) continue
        var parts = key.split(/%[0-9]/)
        var pattern = "^" + parts.map(function (p) { return p.replace(/[.*+?^${}()|[\]\\]/g, "\\$&") }).join("(.+?)") + "$"
        var m = new RegExp(pattern).exec(text)
        if (m) return t.apply(null, [key].concat(m.slice(1)))
    }
    return text
}

// r41: sony(context, id, "English"): Sony's own text for a term of Sony's (its translation's context
// and id, as Tr.js reads Sony's "On"), on one line; the table's when Sony's translation does not
// have it (qsTranslate gives the id back)
function sony(context, id, english) {
    var s = ""
    try { if (typeof qsTranslate === "function") s = qsTranslate(context, id) } catch (e) { }
    if (!s || s === id) return t(english)
    // (Sony breaks some for its two-line places: "Digital\nPeak Meter", "スペクトラム\nアナライザー")
    return s.replace(/([A-Za-z])\n(?=[A-Za-z])/g, "$1 ").replace(/\n/g, "")
}

// YouTube's hl for Sony's language (netplayd's "lang" command)
function youtubeLanguage() {
    var l = Tr.lang()
    return l === "zh_TW" ? "zh-TW" : l === "ja" ? "ja" : "en"
}
