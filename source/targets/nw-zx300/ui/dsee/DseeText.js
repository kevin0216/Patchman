.pragma library
.import "../i18n/Tr.js" as Tr
// NW-ZX300 port (r36): DSEE Ultimate's text, as the NW-ZX500 writes it (SoundEffectApp
// strings ID550038, the name, and ID550504, the description), in Traditional Chinese and Japanese.

var NAME = "DSEE Ultimate™"
var DESCRIPTION = "Reproduce the frequency responses and the dynamic range of the original sound source accurately using AI technology."

var T = {}
T[DESCRIPTION] = ["使用 AI 人工智慧技術精確重現原始音源的頻率響應及動態範圍。",
                  "圧縮により失われた音源本来の周波数特性とダイナミックレンジをAI技術で高精度に再現します。"]

// r40: Settings' row says what the switch does (the user's words): DSEE runs on DSEE Ultimate's
// model, which may use more battery. Sony's row description does not wrap (width 376, 22 px
// text), so the text carries its line breaks (measured with the player's fonts: at most 336, 275
// and 340 px in English, Chinese and Japanese).
var ROW = "Upgrades the model DSEE uses to\nDSEE Ultimate. It may use more\nbattery power."
T[ROW] = ["\u5c07 DSEE \u4f7f\u7528\u7684\u6a21\u578b\u5347\u7d1a\u70ba\nDSEE Ultimate\uff0c\u53ef\u80fd\u6703\u4f7f\u7528\n\u66f4\u591a\u96fb\u91cf",
          "DSEE\u306e\u30e2\u30c7\u30eb\u3092DSEE Ultimate\u306b\n\u30a2\u30c3\u30d7\u30b0\u30ec\u30fc\u30c9\u3057\u307e\u3059\u3002\u96fb\u6c60\u306e\n\u6d88\u8cbb\u304c\u5897\u3048\u308b\u3053\u3068\u304c\u3042\u308a\u307e\u3059\u3002"]

// r40: Settings > Sound > Bluetooth sound effects (ui/dsee/BtEffectsRow.qml), with Sony's names for
// its sound settings in each language
var BT_NAME = "Bluetooth sound effects"
T[BT_NAME] = ["藍牙音效處理", "Bluetoothのサウンド効果"]
var BT_ROW = "Bluetooth audio also goes through\nthe EQ, Vinyl Processor and\nDynamic Normalizer (not DSEE)."
T[BT_ROW] = ["\u85cd\u7259\u8f38\u51fa\u4e5f\u5957\u7528\u7b49\u5316\u5668\u3001\n\u9ed1\u81a0\u5531\u76e4\u8655\u7406\u5668\u53ca\u52d5\u614b\u6a19\u6e96\u5316\u5668\n\uff08DSEE \u9664\u5916\uff09\u3002",
             "Bluetooth\u51fa\u529b\u306b\u3082\u30a4\u30b3\u30e9\u30a4\u30b6\u30fc\u3001\n\u30d0\u30a4\u30ca\u30eb\u30d7\u30ed\u30bb\u30c3\u30b5\u30fc\u3001\n\u30c0\u30a4\u30ca\u30df\u30c3\u30af\u30ce\u30fc\u30de\u30e9\u30a4\u30b6\u30fc\u3092\n\u9069\u7528\u3057\u307e\u3059\uff08DSEE\u3092\u9664\u304f\uff09\u3002"]

// r40: the DSEE and DC Phase pages on Bluetooth (ui/dsee/BtUnavailable.qml)
var BT_UNAVAILABLE = "This feature is not available under Bluetooth."
T[BT_UNAVAILABLE] = ["\u4f7f\u7528\u85cd\u7259\u6642\u7121\u6cd5\u4f7f\u7528\u6b64\u529f\u80fd\u3002", "Bluetooth\u63a5\u7d9a\u4e2d\u306f\u3053\u306e\u6a5f\u80fd\u3092\u4f7f\u7528\u3067\u304d\u307e\u305b\u3093\u3002"]
// r40: Sound Settings' DSEE and DC Phase rows on Bluetooth (BtState.qml)
var BT_NOT_SUPPORTED = "Not Supported under Bluetooth Mode"
T[BT_NOT_SUPPORTED] = ["\u85cd\u7259\u6a21\u5f0f\u4e0b\u4e0d\u652f\u63f4", "Bluetooth\u30e2\u30fc\u30c9\u3067\u306f\u975e\u5bfe\u5fdc"]
var BT_ACTIVE = "Bluetooth Active"
T[BT_ACTIVE] = ["\u85cd\u7259\u4f7f\u7528\u4e2d", "Bluetooth\u4f7f\u7528\u4e2d"]

function t(english) { return Tr.pick.apply(null, [T].concat(Array.prototype.slice.call(arguments))) }
