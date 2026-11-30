import QtQuick 2.3
import QtTest 1.0
import "dsee"
import "i18n/Tr.js" as Tr
import "i18n/PatchmanText.js" as PmText
import "dsee/DseeText.js" as DseeText

// DSEE Ultimate Settings row, DSEE HX page and text test
Item {
    id: root
    width: 480
    height: 800
    readonly property string dir: Qt.resolvedUrl("state/")
    property QtObject viewstyle: QtObject {
        property string empty_string: ""
        property var bgcolor: ({ D1: "#000000" })
        property var textcolor: ({ L1: "#ffffff", L2: "#989898" })
        property var textsize: ({ LL: 36, L: 26, S: 22 })
    }

    function put(name, text) { var x = new XMLHttpRequest(); x.open("PUT", dir + name); x.send(text) }
    property var files: ({})
    function fetch(name) {
        var x = new XMLHttpRequest()
        x.onreadystatechange = function() {
            if (x.readyState === XMLHttpRequest.DONE) { var f = files; f[name] = x.responseText; files = f }
        }
        x.open("GET", dir + name + "?r=" + Date.now())
        x.send()
    }

    // Stand-ins for the DSEE HX page's items (resource 0x678bb6).
    Item {
        id: page
        property string title: "DSEE HX"
        property bool is_available_dseehx_custom: true
        property bool usb_connect: false
        property bool is_source_direct: false
        property bool is_clear_audio_plus: false
        property string dsee_hx_explanation: "Sony's explanation"
    }
    Item { id: header; property string title: "" }
    Item { id: pullDown }
    Item { id: heading }
    Image { id: image }
    Text { id: explanation }

    DseeRow { id: row }
    DseePage { id: pagePatch }
    BtEffectsRow { id: btRow }
    // Stand-ins for Patchman's main window and the DC Phase page
    QtObject { id: playerHeader; property string outputType: "HeadPhone" }
    Item { id: playerWin; property var headerArea: playerHeader }
    Item { id: cassetteMainWindow; property var cassettePlayerWindow: playerWin }
    Item {
        id: dcPage
        width: 480; height: 706
        property bool usb_connect: false
        property bool is_source_direct: false
        property bool is_clear_audio_plus: false
        Item { id: dcHeader; height: 100; width: 480 }
        Item { id: dcSwitch; enabled: true }
        Item { id: dcPullDown; property string dialogTitle: "Type"; property var listData: [] }
    }
    BtUnavailable { id: dcBt }

    TestCase {
        name: "DseeUltimate"
        when: windowShown

        function cleanup() { Tr.force("") }

        // Text per language
        function test_language() {
            compare(Tr.lang(), "en", "no Sony translator: English")
            compare(PmText.t("Search"), "Search")
            Tr.force("zh_TW")
            compare(PmText.t("Search"), "搜尋")
            compare(PmText.t("Searching… %1 / %2", 3, 9), "正在搜尋… 3 / 9")
            compare(PmText.t("A profile.txt"), "A profile.txt", "text outside the table is unchanged")
            Tr.force("ja")
            compare(PmText.t("Album Artist"), "アルバムアーティスト")
            compare(PmText.value("-3.5 dB (profile)"), "-3.5 dB (プロファイル)")
            compare(PmText.value("Unknown"), "不明")
        }

        // ZX500 text
        function test_zx500_text() {
            compare(DseeText.NAME, "DSEE Ultimate™")
            compare(DseeText.t(DseeText.DESCRIPTION), DseeText.DESCRIPTION)
            Tr.force("zh_TW")
            compare(DseeText.t(DseeText.DESCRIPTION), "使用 AI 人工智慧技術精確重現原始音源的頻率響應及動態範圍。")
            Tr.force("ja")
            compare(DseeText.t(DseeText.DESCRIPTION), "圧縮により失われた音源本来の周波数特性とダイナミックレンジをAI技術で高精度に再現します。")
        }

        // Change made on another screen must show (Sony keeps screens alive)
        function test_follows_other_screens() {
            pagePatch.dsee.url = dir + "dsee-ultimate.txt"
            pagePatch.attach(page, header, pullDown, heading, image, explanation)
            put("dsee-ultimate.txt", "1\n")
            wait(200)
            pagePatch.visible = false
            pagePatch.visible = true            // shown again
            tryCompare(header, "title", "DSEE Ultimate™")
            put("dsee-ultimate.txt", "0\n")    // changed elsewhere
            tryCompare(header, "title", "DSEE HX", 3000)
            compare(pullDown.visible, true)
            pagePatch.visible = false
            wait(1500)
            put("dsee-ultimate.txt", "1\n")
            wait(1500)
            compare(header.title, "DSEE HX", "hidden: no reading")
            pagePatch.visible = true
            tryCompare(header, "title", "DSEE Ultimate™")
            put("dsee-ultimate.txt", "0\n")
            tryCompare(header, "title", "DSEE HX", 3000)
        }

        // Text follows Sony's language change (viewstyle.empty_string)
        function test_language_change() {
            compare(row.description, DseeText.ROW)
            Tr.force("ja")
            compare(row.description, DseeText.ROW, "no change signal yet")
            root.viewstyle.empty_string = " "
            compare(row.description, "DSEEのモデルをDSEE Ultimateに\nアップグレードします。電池の\n消費が増えることがあります。 ")
            Tr.force("")
            root.viewstyle.empty_string = ""
            compare(row.description, DseeText.ROW)
        }

        // Bluetooth sound effects row: on unless the file says "0" (missing: on)
        function test_bt_effects_row() {
            btRow.bt.url = dir + "bt-effects-missing.txt"
            btRow.bt.read()
            tryCompare(btRow.bt.reader, "readyState", XMLHttpRequest.DONE)
            compare(btRow.checked, true, "no file yet: on")
            compare(btRow.title, DseeText.BT_NAME)
            compare(btRow.description, DseeText.BT_ROW)
            btRow.bt.url = dir + "bt-effects.txt"
            put("bt-effects.txt", "0\n")
            tryVerify(function() { btRow.bt.read(); return btRow.checked === false }, 3000, "\"0\": off")
            tryCompare(btRow.bt.reader, "readyState", XMLHttpRequest.DONE)
            btRow.clicked()
            compare(btRow.checked, true)
            tryVerify(function() { fetch("bt-effects.txt"); return root.files["bt-effects.txt"] === "1\n" })
            btRow.clicked()
            tryVerify(function() { fetch("bt-effects.txt"); return root.files["bt-effects.txt"] === "0\n" })
            Tr.force("ja")
            btRow.bt.url = dir + "bt-effects.txt"
            compare(DseeText.t(DseeText.BT_NAME), "Bluetooth\u306e\u30b5\u30a6\u30f3\u30c9\u52b9\u679c")
        }

        // On Bluetooth, DSEE and DC Phase switch off and say why
        function test_bt_unavailable() {
            dcBt.attach(dcPage, dcHeader, dcSwitch)
            compare(dcBt.statusBar, playerHeader, "the player window's header (cassetteMainWindow)")
            playerHeader.outputType = "HeadPhone"
            verify(dcSwitch.enabled)
            verify(!dcBt.shown)
            playerHeader.outputType = "Bluetooth"
            verify(!dcSwitch.enabled)
            verify(!dcPullDown.enabled, "the type pull-down found on the page and disabled")
            verify(dcBt.shown)
            // No touch area of its own: Sony's swipes reach the screen under it
            var areas = 0
            var walk = function(it) { if (it.pressed !== undefined && it.acceptedButtons !== undefined) areas++; for (var i = 0; i < it.children.length; i++) walk(it.children[i]) }
            walk(dcBt)
            compare(areas, 0)
            var panel = findChild(dcBt, "patchmanBtUnavailablePanel")
            tryCompare(panel, "opacity", 1.0, 1000)
            compare(findChild(dcBt, "patchmanBtUnavailableText").text, "This feature is not available under Bluetooth.")
            compare(findChild(dcBt, "patchmanBtUnavailableHeading").text, "Bluetooth Active")
            compare(findChild(dcBt, "patchmanBtUnavailableText").horizontalAlignment, Text.AlignHCenter)
            compare(dcBt.y, dcHeader.height, "under the page's header")
            dcPage.is_source_direct = true
            verify(!dcBt.shown, "Sony's Source Direct message instead")
            verify(!dcSwitch.enabled)
            dcPage.is_source_direct = false
            Tr.force("ja")
            root.viewstyle.empty_string = " "             // (Sony's language change signal)
            compare(findChild(dcBt, "patchmanBtUnavailableText").text, "Bluetooth\u63a5\u7d9a\u4e2d\u306f\u3053\u306e\u6a5f\u80fd\u3092\u4f7f\u7528\u3067\u304d\u307e\u305b\u3093\u3002 ")
            Tr.force("")
            root.viewstyle.empty_string = ""
            playerHeader.outputType = "HeadPhone"
            verify(dcSwitch.enabled)
            verify(dcPullDown.enabled)
            tryCompare(panel, "visible", false, 1000)
            // DSEE page passes its switch on through DseePage
            var sw = Qt.createQmlObject('import QtQuick 2.3; Item { enabled: true }', root)
            pagePatch.attach(page, header, pullDown, heading, image, explanation, sw)
            playerHeader.outputType = "Bluetooth"
            verify(!sw.enabled)
            playerHeader.outputType = "HeadPhone"
            verify(sw.enabled)
            sw.destroy()
        }

        // Row and page
        function test_row_and_page() {
            row.dsee.url = dir + "dsee-ultimate.txt"
            pagePatch.dsee.url = dir + "dsee-ultimate.txt"
            put("dsee-ultimate.txt", "0\n")
            row.dsee.read(); pagePatch.dsee.read()
            tryCompare(row.dsee.reader, "readyState", XMLHttpRequest.DONE)
            tryCompare(pagePatch.dsee.reader, "readyState", XMLHttpRequest.DONE)
            compare(row.dsee.known, true)
            compare(row.title, "DSEE Ultimate™")
            compare(row.description, DseeText.ROW, "the row has Sony-style line breaks")
            compare(row.description.replace(/\n/g, " "), "Upgrades the model DSEE uses to DSEE Ultimate. It may use more battery power.")
            compare(row.checked, false)
            pagePatch.attach(page, header, pullDown, heading, image, explanation)
            compare(header.title, "DSEE HX", "off: Sony's page")
            compare(pullDown.visible, true)
            compare(heading.visible, true)
            compare(String(image.source), "qrc:/ic_se_setting_dsee_hx_tutorial.png")
            compare(explanation.text, "Sony's explanation")

            row.dsee.read()                 // still in flight when the row is tapped
            row.clicked()
            compare(row.checked, true)
            tryCompare(row.dsee.reader, "readyState", XMLHttpRequest.DONE)
            compare(row.checked, true, "the stale read does not undo the tap")
            tryVerify(function() { fetch("dsee-ultimate.txt"); return root.files["dsee-ultimate.txt"] === "1\n" })
            pagePatch.dsee.read()
            tryCompare(header, "title", "DSEE Ultimate™")
            compare(pullDown.visible, false, "on: no type selection")
            compare(heading.visible, false)
            compare(String(image.source), "qrc:/ic_se_setting_dsee_AI_tutorial.png")
            compare(explanation.text, DseeText.DESCRIPTION)
            page.usb_connect = true
            compare(pullDown.visible, false)

            row.clicked()
            tryVerify(function() { fetch("dsee-ultimate.txt"); return root.files["dsee-ultimate.txt"] === "0\n" })
            pagePatch.dsee.read()
            tryCompare(header, "title", "DSEE HX")
            page.usb_connect = false
            compare(pullDown.visible, true, "off again: Sony's conditions")
        }
    }
}
