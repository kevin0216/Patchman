<h1 align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="docs/logo/nextman-dark.svg">
    <img src="docs/logo/nextman.svg" alt="Nextman" width="340">
  </picture>
</h1>

<p align="center"><b>繁體中文</b> ｜ <a href="README-EN.md">English</a></p>
<div align="center">

***新世代的 Walkman，重新定義***<br/>
***致力於保留 Sony 風格的同時，實現各種想得到的功能***

</div>

**Nextman 是 Sony Walkman 的功能擴充套件**，從 [Patchman v1.5.1](https://github.com/farukuruc/Patchman)
分支而來，並以 MrWalkman 的 **Walkman One** 自訂韌體為基礎。它保留 Sony 原本的介面與操作方式，加入了 Wi-Fi、YouTube Music 與 DLNA 網路播放、DSEE Ultimate、注音輸入、清單搜尋等功能。

> Nextman 是社群專案，不是 Sony、MrWalkman 或 Patchman 原作者的官方版本。安裝前請先備份
> 內部儲存空間中的音樂與 `CFW` 資料夾。

## 支援機型

| 機型 | 狀態 |
| --- | --- |
| **NW-ZX300 / NW-ZX300A**（Walkman One for ZX300 01.10） | ✅ **功能完整**：所有功能都在實機上安裝並確認過 |
| **NW-A35/NW-A45/NW-A55**（Walkman One 3.02） | ⚠️ **部分支援**：沿用 Patchman v1.5.1 的功能，Nextman 新增的部分缺乏實機測試 |
| **NW-WM1A / NW-WM1Z** | ⏳ **尚待支援**：目前沒有實機可以測試 |

## Nextman 與 Nextman Lite

NW-ZX300／ZX300A 有兩個各自獨立的安裝包，請擇一安裝：

| | **Nextman** | **Nextman Lite** |
| --- | :---: | :---: |
| 安裝包 | `Nextman_NW-ZX300.zip` | `NextmanLite_NW-ZX300.zip` |
| 取向 | 完整功能 | 只聽本機音樂，以效能與續航為優先 |
| Wi-Fi、YouTube Music、DLNA、同步歌詞 | ✅ | － |
| DSEE Ultimate 與 Sony 的 DSEE HX | ✅ | －（DSEE HX 也會關閉） |
| 藍牙、NFC 與卡片模擬器 | ✅ | －（開機時自動關閉藍牙與 NFC） |
| 每種格式的卡帶、HOLD 按鍵選項 | ✅ | － |
| 注音鍵盤 | 連續輸入多個音節 | 一次一個音節 |
| Patchman 原有功能、清單搜尋、USB DAC Direct 模式 | ✅ | ✅ |
| 基礎系統（核心設定、休眠與記憶體處理、背景程式自動重啟） | ✅ | ✅ |

Nextman Lite 之後**只會同步基礎系統的變更**，不會加入 Nextman 的新功能。它可以直接安裝在 Nextman
之上（會移除 Lite 沒有的部分，包含已儲存的 Wi-Fi 網路與 YouTube 登入資料；音樂、下載的歌曲與卡片會保留）；
要換回 Nextman 時，請先移除 Lite。詳細說明見 [Nextman Lite 的說明文件](https://github.com/kevin0216/Patchman/blob/nextman-lite/README-ZX300.md)（英文），
原始碼在 [`nextman-lite` 分支](https://github.com/kevin0216/Patchman/tree/nextman-lite)。

## 截圖

| 首頁 | 注音連打 | 鍵盤選擇 |
| :---: | :---: | :---: |
| ![首頁：YouTube Music、DLNA 與卡片模擬器](docs/screenshots/home.png) | ![注音鍵盤](docs/screenshots/zhuyin.png) | ![文字輸入：英文、日文、注音](docs/screenshots/keyboards.png) |
| **聲音設定** | **Wi-Fi** | **USB DAC Direct 模式** |
| ![DSEE Ultimate 與藍牙音效處理](docs/screenshots/settings-sound.png) | ![Wi-Fi 設定頁](docs/screenshots/wifi.png) | ![USB DAC 低延遲 Direct 模式](docs/screenshots/usbdac.png) |

### YouTube Music

| 首頁 | 搜尋結果 | 專輯 |
| :---: | :---: | :---: |
| ![YouTube Music 首頁：搜尋、最近播放、我的最愛與下載項目](docs/screenshots/ytm-home.png) | ![YouTube Music 搜尋結果](docs/screenshots/ytm-search.png) | ![專輯頁面，可下載整張專輯](docs/screenshots/ytm-album.png) |
| **正在播放** | **接下來播放** | **沒有 Wi-Fi 時** |
| ![正在播放：AAC 256 kbps 與 DSEE Ultimate](docs/screenshots/ytm-playing.png) | ![待播清單與自動播放](docs/screenshots/ytm-queue.png) | ![沒有 Wi-Fi 時仍可播放下載項目](docs/screenshots/ytm-offline.png) |

### 狀態列

DSEE 標誌、音訊格式、NFC、Wi-Fi、Sony 原生音量圖示與電量百分比：

![狀態列](docs/screenshots/statusbar.png)

## Nextman 新增的功能

以下是 Nextman 在 Patchman v1.5.1 之上新增的功能（Patchman 原有的專輯資訊、參數等化器、排序選項、
卡帶畫面、Audio Path、前往專輯／專輯演出者等功能都保留，見 [README-Patchman.md](README-Patchman.md)）。

### 網路與播放

- **Wi-Fi**：在 Sony 的設定中新增 Wi-Fi 頁面，可搜尋、加入與刪除網路；支援 5 GHz 與藍牙同時使用。連線後會透過網路校正時鐘（時間錯誤會讓所有 HTTPS 連線失敗）。
- **YouTube Music**：首頁新增 YouTube Music，可從手機或電腦登入帳號、瀏覽首頁與搜尋、
  最近播放、收藏、播放清單與待播清單，並可**下載歌曲離線收聽**。
- **DLNA 接收端**：讓手機或電腦把音樂推送到 Walkman 播放。
- 網路播放同樣經過 **Sony 的音效處理**（DSEE HX、等化器等），並支援側邊按鍵與螢幕關閉後播放。
- **同步歌詞**：在 Sony 播放器的選項中新增「搜尋歌詞」，從 YouTube Music 取得時間軸歌詞，存成與歌曲同名的 `.lrc` 檔。

### 音質

- **DSEE Ultimate™**：移植 NW-ZX500 的 AI 升頻，可在設定中開關（高解析音源不套用）。
- **藍牙音效處理**：藍牙輸出也能套用等化器、黑膠唱盤處理器與動態標準化器。
- **USB DAC Direct 模式**：低延遲，電腦音訊直接送到 DAC，不經 Sony 的音效處理。

### 輸入與搜尋

- **清單搜尋**：各音樂清單上方的搜尋列，使用 Sony 自己的音樂庫搜尋，結果以 Sony 原生清單顯示。
- **注音鍵盤**：台灣標準（大千）排列，支援聲調篩選；可**連續輸入多個音節**（例如 ㄊㄧㄢㄑㄧ → 天氣、
  ㄊㄧㄢㄑㄧㄏㄣㄏㄠ → 天氣很好），聲調可省略。詞庫來自 McBopomofo，單字來自 Sony 內建字典。
- **鍵盤切換**：地球鍵切換注音、英文、日文；可在「文字輸入」中選擇要使用的鍵盤。

### 介面

- **繁體中文與日文介面**：Nextman 自己的頁面跟隨 Sony 的語言設定。
- **狀態列**：電量百分比、DSEE 標誌、Wi-Fi 圖示、Sony 原生音量／高增益圖示，並跟隨最後播放的來源。
- **首頁圖示顏色** 跟隨 Walkman One 的顏色設定。
- 清單邊緣的 Sony 光暈效果、Sony 風格的過場動畫、參數等化器與排序選項改用 Sony 的外觀。
- **HOLD 鎖定按鍵**：可選擇 HOLD 時鎖定全部、只鎖音量鍵或只鎖播放控制鍵。

### 其他

- **藍牙接收器**：Walkman 作為藍牙接收端時，顯示手機正在播放的歌曲、演出者、專輯與播放進度，
  並可控制播放／暫停、上一首、下一首與手機音量。
- **卡片模擬器**：讓 Walkman 透過 NFC 模擬你自己的 FeliCa Lite-S 卡片。
- **系統調校**：針對 ZX300 的核心設定（儲存排程器等）、Cortex-A7 最佳化編譯、記憶體與待機耗電改善。

## 安裝

需求：NW-ZX300／ZX300A、**Walkman One for ZX300 01.10**（一般播放器模式，`NP=0`），
以及 Windows 電腦，或安裝了 `adb` 的 macOS／Linux。

1. 備份內部儲存空間中的 `PEQ`、`ARTIST-PHOTOS`、`CFW` 等重要資料。
2. 將 `Nextman_NW-ZX300.zip`（或 `NextmanLite_NW-ZX300.zip`）**完整**解壓縮到新資料夾。
3. **Windows**：以 USB（大容量儲存）連接 Walkman，執行 `Install/FirmwareUpdateTool.exe`。
   工具可能把 Walkman 顯示為 NW-WM1A 或 NW-WM1Z，這是正常的。

   **macOS／Linux**：在 `CFW/settings.txt` 設定 `ADB=1` 並重新開機，關閉 USB 大容量儲存後連接，執行：

   ```bash
   sh nextman.sh install
   ```

4. 更新完成後拔除 USB、完全關機再開機，並在下次重新開機**之前**用有線耳機播放一首 PCM／FLAC 歌曲
   （完成一次性的等化器檢查）。
5. 在「播放機資訊」確認版本，並查看內部儲存空間的 `Patchman-install.log`。

**移除**：執行同一個 ZIP 中的 `Remove/FirmwareUpdateTool.exe`，或 `sh nextman.sh uninstall`。
音樂、等化器設定檔、Walkman One 與 Wampy 都會保留。

完整的英文說明、疑難排解與每項功能的細節請見 [README-ZX300.md](README-ZX300.md)（也隨安裝包附上）。

## 自行建置

建置需要 Walkman One for ZX300 的韌體檔與 Patchman v1.5.1 的原始套件，步驟見
[README-ZX300.md 的 Build the package yourself](README-ZX300.md#build-the-package-yourself)。
Sony 的韌體、程式與介面檔案不包含在本儲存庫中，建置時會從你自己的韌體取得並在原處修補。

## 致謝

- **[Patchman](https://github.com/farukuruc/Patchman)** 原作者：Nextman 的基礎。
- **MrWalkman**：Walkman One 自訂韌體，Nextman 必須在其上安裝。
- **Sony**：Walkman 硬體與原生軟體。
- **Wampy**：Walkman One 的研究成果；Nextman 與 Wampy 相容。
- **Cinder**：參數等化器與韌體相關的研究與工具。
- **Rockbox nwztools**：UPG 韌體格式。
- **McBopomofo（小麥注音）**：注音詞庫。**Unicode Unihan**：注音聲調資料。
- 其他開放原始碼元件見 [THIRD-PARTY-NOTICES.md](THIRD-PARTY-NOTICES.md)。

## 授權

Nextman 自己的程式碼採用 **GNU GPL 第 3 版或（由你選擇）任何更新版本** 授權，全文見 [LICENSE](LICENSE)。
以下部分維持各自的授權：Wi-Fi 核心模組、`llusbdac.ko` 與 `dhcp.sh` 為 GPL-2.0；
Patchman 原有的檔案屬於其原作者（上游 Patchman 沒有設定授權）。

Nextman 使用的第三方元件及其授權條款（PolyForm Noncommercial、GPL、LGPL、MPL、MIT、BSD、ISC、
Apache 2.0、Unicode 等）列於 [THIRD-PARTY-NOTICES.md](THIRD-PARTY-NOTICES.md)。

部分程式碼來自 Cinder，採 PolyForm Noncommercial 1.0.0 授權，**不得用於商業用途**。

### Sony 的檔案

本儲存庫不包含 Sony 的韌體、程式或介面檔案，但**發行的安裝包**含有下列 Sony 檔案：

| 檔案 | 內容 | 來源 |
| --- | --- | --- |
| `FirmwareUpdateTool.exe`、`WmFwUpdater.dll` | Windows 韌體更新工具 | Patchman v1.5.1 安裝包 |
| `HgrmMediaPlayerApp` | Walkman 播放器，介面經 Patchman 與 Nextman 修改 | Walkman One 韌體 |
| `hagodaemon`、`bootswitcher.sh` | 音訊常駐程式與開機指令碼 | Walkman One 韌體 |
| `audio.primary.icx1295.so`、`DseeAi.bin` | DSEE Ultimate 引擎與 AI 模型 | NW-ZX500 韌體 |
| `tape*.png`、`reels*.png` | 卡帶畫面的卡帶與轉軸圖片 | NW-A100 韌體，由 Wampy 擷取 |

Nextman Lite 的安裝包沒有 `audio.primary.icx1295.so` 與 `DseeAi.bin`，卡帶圖片也只有一組。

**這些檔案的著作權屬於 Sony，保留所有權利。** Sony 沒有以開放授權釋出它們，因此不適用 Nextman 的
GPL-3.0 或上述任何授權，Nextman 也無法授予你使用、修改或再散布它們的權利。
Sony 的規定見 [Notes on the software](https://helpguide.sony.net/dmp/nwzx300/v1/en/contents/TP0001449066.html)
與 Walkman 隨附的「重要資訊」（Important Information），逐項清單見
[THIRD-PARTY-NOTICES.md 第 7 節](THIRD-PARTY-NOTICES.md#7-not-covered-sony-walkman-one-microsoft-patchman)。

### 商標

Walkman、DSEE、DSEE HX、DSEE Ultimate 與 FeliCa 是 Sony 的商標或註冊商標。
YouTube 與 YouTube Music 是 Google LLC 的商標。其他名稱屬於各自的權利人，在此僅用於說明相容性與功能。
