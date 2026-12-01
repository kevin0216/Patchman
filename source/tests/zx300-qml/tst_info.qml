import QtQuick 2.3
import QtTest 1.0
import "i18n/Tr.js" as Tr
import "info/InfoText.js" as Ti
import "info/InfoVersion.js" as Build

// Host test for the ZX300 Device Information header and credits (r41, ui/info): Sony's texts taken
// apart for the header, the header's layout from the owner's picture, the credits, and the edge
// glow reports to Sony's page. Run from the fixture prepare-info.py writes.
Item {
    id: root
    width: 480
    height: 800
    // Sony's window gives every screen this object (resource 0x611889).
    property QtObject viewstyle: QtObject {
        property string empty_string: ""
        property string font_family: ""
        property var textsize: ({ LL: 36, L: 30, M: 26, S: 22, SS: 18 })
        property var textcolor: ({ L1: "#ffffff", L2: "#b4b4b4", L3: "#646464" })
        property var bgcolor: ({ D1: "#000000" })
    }
    // Sony's page (infoMain): the two texts of its System software row and its edge-glow handlers
    QtObject {
        id: page
        property string softwareVersion: "3.02"
        property string copyright: "©2016-2021 Sony Corporation\n\nWalkman One (WM1Z)\nFirmware mod by MrWalkman\n\nPlus v2 mode"
        property int pressed: 0
        property int moved: 0
        property int released: 0
        function pressedYPosition(y) { pressed++ }
        function movingYPosition(y) { moved++ }
        function onReleased() { released++ }
    }
    Column {
        id: list
        width: 480
        Loader { id: header; source: "info/InfoHeader.qml"; onLoaded: item.attach(page) }
        Loader { id: credits; source: "info/InfoCredits.qml"; onLoaded: item.attach(page) }
    }

    function find(item, name) {
        if (!item) return null
        if (item.objectName === name) return item
        for (var i = 0; i < item.children.length; i++) {
            var r = find(item.children[i], name)
            if (r) return r
        }
        return null
    }
    function findAll(item, name, out) {
        out = out || []
        if (!item) return out
        if (item.objectName === name) out.push(item)
        for (var i = 0; i < item.children.length; i++) findAll(item.children[i], name, out)
        return out
    }
    function baselineOf(t) { return t.y + t.baselineOffset }

    TestCase {
        name: "info"
        when: windowShown

        function init() {
            Tr.force("")
            page.softwareVersion = "3.02"
            page.copyright = "©2016-2021 Sony Corporation\n\nWalkman One (WM1Z)\nFirmware mod by MrWalkman\n\nPlus v2 mode"
            page.pressed = page.moved = page.released = 0
        }

        function test_1_split() {
            var s = Ti.split("3.02", "©2016-2021 Sony Corporation\n\nWalkman One (WM1Z)\nFirmware mod by MrWalkman\n\nPlus v2 mode")
            compare(s.copyright, "©2016-2021 Sony Corporation")
            compare(s.firmware, "Walkman One (WM1Z)\nFirmware mod by MrWalkman\nPlus v2 mode")
            // the same lines when they come with the version
            s = Ti.split("3.02\n©2016-2021 Sony Corporation\n\nWalkman One (WM1Z)\r\nFirmware mod by MrWalkman  \n\nPlus v2 mode\n", "")
            compare(s.copyright, "©2016-2021 Sony Corporation")
            compare(s.firmware, "Walkman One (WM1Z)\nFirmware mod by MrWalkman\nPlus v2 mode")
            // no Walkman One: the row keeps the version
            s = Ti.split("3.02", "©2016-2021 Sony Corporation")
            compare(s.copyright, "©2016-2021 Sony Corporation")
            compare(s.firmware, "3.02")
            s = Ti.split("", "")
            compare(s.copyright, "")
            compare(s.firmware, "")
            // a copyright line without the sign is still Sony's
            compare(Ti.split("3.02", "2016-2021 Sony Corporation\nWalkman One").copyright, "2016-2021 Sony Corporation")
        }

        function test_2_header() {
            var h = header.item
            verify(h)
            compare(h.width, 480)
            compare(h.firmware, "Walkman One (WM1Z)\nFirmware mod by MrWalkman\nPlus v2 mode")
            page.copyright = "©2016-2021 Sony Corporation"
            compare(h.firmware, "3.02")
            compare(h.copyright, "©2016-2021 Sony Corporation")

            var art = find(h, "patchmanInfoArt"), model = find(h, "patchmanInfoModel"), rule = find(h, "patchmanInfoRule")
            var word = find(h, "patchmanInfoWordmark"), by = find(h, "patchmanInfoBy"), ver = find(h, "patchmanInfoVersion")
            var copy = find(h, "patchmanInfoCopyright")
            verify(art && model && rule && word && by && ver && copy)
            verify(!find(h, "patchmanInfoPowered"))     // (the owner: no POWERED BY on this page)
            // the drawing, centred above the model
            compare(art.status, Image.Ready)
            verify(art.width >= 36 && art.width <= 48, art.width)
            verify(art.height >= 100 && art.height <= 124, art.height)
            verify(Math.abs(art.x + art.width / 2 - 240) <= 1)
            compare(art.y, 31)
            verify(art.y + art.height < root.baselineOf(model) - 22)
            // the model in the thin weight, centred, on y 187 (342 on the screen)
            compare(model.text, "NW–ZX300")
            compare(model.font.weight, Font.Light)
            compare(model.font.pixelSize, 34)
            verify(Math.abs(model.x + model.paintedWidth / 2 - 240) <= 1)
            compare(root.baselineOf(model), 187)
            // the rule
            compare(rule.x, 25); compare(rule.width, 430); compare(rule.y, 208); compare(rule.height, 2)
            // the wordmark, its baseline on y 270
            compare(word.status, Image.Ready)
            compare(word.width, 255); compare(word.height, 46)
            compare(word.x, 24)
            verify(Math.abs(word.y + word.baseRow - 270) <= 0.5)
            verify(word.y > rule.y + rule.height + 12)
            // "by Kevinowo" over the version beside it
            compare(by.text, "by Kevinowo")
            compare(by.x, word.x + word.width + 12)
            compare(root.baselineOf(by), 249)
            compare(ver.text, Build.version)
            verify(/^\d{4}\.\d{2}\.\d{2}\.\d{4}(\.[a-z]+-[0-9a-f]{8})?$/.test(ver.text), ver.text)
            verify(ver.x + ver.contentWidth <= 480, "the version fits the screen (a local build's tag too)")
            compare(ver.x, by.x)
            compare(root.baselineOf(ver), 270)
            verify(ver.x + ver.paintedWidth <= rule.x + rule.width)
            // Sony's copyright under them
            compare(copy.text, "©2016-2021 Sony Corporation")
            compare(copy.x, 24)
            compare(root.baselineOf(copy), 292)
            verify(copy.y + copy.height <= h.height + 2)
        }

        function test_3_credits() {
            var c = credits.item
            verify(c)
            compare(credits.y, header.item.height)
            var rows = findAll(c, "patchmanInfoCredit")
            compare(rows.length, 4)
            var want = [["Patchman", "farukuruc"], ["Wampy", "unknown321"], ["Cinder", "superwilso"], ["Rockbox nwztools", "Rockbox project"]]
            for (var i = 0; i < 4; i++) {
                var n = find(rows[i], "patchmanInfoCreditName"), b = find(rows[i], "patchmanInfoCreditBy")
                compare(n.text, want[i][0])
                compare(b.text, want[i][1])
                compare(n.font.pixelSize, 30)
                compare(b.font.pixelSize, 18)
                verify(b.x >= n.paintedWidth + 12)
                verify(b.x + b.paintedWidth <= 440)
                compare(b.y + b.baselineOffset, n.y + n.baselineOffset)
                if (i) verify(rows[i].y > rows[i - 1].y)
            }
            var title = find(c, "patchmanInfoCreditsTitle")
            compare(title.text, "Credits")
            compare(title.font.pixelSize, 22)
            compare(String(title.color), "#b4b4b4")
            verify(c.height > title.height + 4 * 30)
        }

        function test_4_credits_language() {
            Tr.force("zh_TW")
            credits.active = false; credits.active = true
            compare(find(credits.item, "patchmanInfoCreditsTitle").text, "致謝")
            Tr.force("ja")
            credits.active = false; credits.active = true
            compare(find(credits.item, "patchmanInfoCreditsTitle").text, "クレジット")
            Tr.force("")
            credits.active = false; credits.active = true
            compare(find(credits.item, "patchmanInfoCreditsTitle").text, "Credits")
        }

        function test_5_edge_glow() {
            // presses and drags on the header and the credits reach Sony's page, as its rows' do
            mousePress(header.item, 240, 100)
            mouseMove(header.item, 240, 120)
            mouseRelease(header.item, 240, 120)
            compare(page.pressed, 1)
            verify(page.moved >= 1)
            compare(page.released, 1)
            mousePress(credits.item, 100, 40)
            mouseRelease(credits.item, 100, 40)
            compare(page.pressed, 2)
            compare(page.released, 2)
        }
    }
}
