import QtQuick 2.3
import "InfoText.js" as Ti
import "InfoVersion.js" as Build

// NW-ZX300 port r41: the top of Sony's Device Information (Unit Information, player 0x65ba26), in
// place of its Model row and above its System software row: a line drawing of the player
// (images/zx300_line.png, native/gen-info-art.py), the model, a rule, "Nextman by Kevinowo" with
// the package's build date and time (InfoVersion.js) and Sony's copyright line under it. The
// System software row then shows only what Walkman One adds (firmware, Ti.split). Laid out from the
// owner's picture, in Sony's font (viewstyle.font_family: SST UI): positions are from the top of
// the list, which starts under Sony's title (y 155).
Item {
    id: header
    objectName: "patchmanInfoHeader"
    width: 480
    height: 297

    property var page: null     // Sony's page (infoMain): its texts and its edge-glow handlers
    readonly property string fontFamily: typeof viewstyle !== "undefined" && viewstyle ? viewstyle.font_family : ""
    readonly property color white: typeof viewstyle !== "undefined" && viewstyle ? viewstyle.textcolor.L1 : "#ffffff"
    readonly property string model: "NW\u2013ZX300"      // (an en dash, as in the owner's picture)
    readonly property string version: Build.version
    readonly property var parts: Ti.split(page ? page.softwareVersion : "", page ? page.copyright : "")
    readonly property string copyright: parts.copyright
    readonly property string firmware: parts.firmware      // the System software row's text

    function attach(p) { page = p }

    Image {
        id: art
        objectName: "patchmanInfoArt"
        source: "images/zx300_line.png"
        x: Math.round((header.width - width) / 2)
        y: 31
    }
    Text {
        id: modelText
        objectName: "patchmanInfoModel"
        text: header.model
        font.family: header.fontFamily
        font.pixelSize: 34
        font.weight: Font.Light     // (the owner: the model in the thin weight)
        color: header.white
        x: Math.round((header.width - paintedWidth) / 2)
        y: 187 - baselineOffset
    }
    Rectangle {
        id: rule
        objectName: "patchmanInfoRule"
        x: 25
        y: 208
        width: 430
        height: 2
        color: header.white
    }
    Text {
        id: nameText
        objectName: "patchmanInfoName"
        text: "Nextman"
        font.family: header.fontFamily
        font.pixelSize: 40
        font.letterSpacing: 0.8
        color: header.white
        x: 24
        y: 270 - baselineOffset
        Text {      // (drawn again 1 px to the right: the picture's heavier weight, which the player has no font for)
            x: 1
            text: parent.text
            font: parent.font
            color: parent.color
        }
    }
    Text {
        id: by
        objectName: "patchmanInfoBy"
        text: "by Kevinowo"
        font.family: header.fontFamily
        font.pixelSize: 15
        color: header.white
        x: nameText.x + nameText.paintedWidth + 10
        y: 249 - baselineOffset
    }
    Text {
        id: versionText
        objectName: "patchmanInfoVersion"
        text: header.version
        font.family: header.fontFamily
        font.pixelSize: 20
        font.letterSpacing: -0.85
        color: header.white
        x: by.x
        y: 270 - baselineOffset
    }
    Text {
        id: copyrightText
        objectName: "patchmanInfoCopyright"
        text: header.copyright
        font.family: header.fontFamily
        font.pixelSize: 15
        font.weight: Font.Light
        color: header.white
        x: 24
        y: 292 - baselineOffset
    }

    // Sony's rows report presses and moves for the list's edge glow; so does the header
    MouseArea {
        anchors.fill: parent
        onPressed: if (header.page) header.page.pressedYPosition(mouse.y)
        onReleased: if (header.page) header.page.onReleased()
        onCanceled: if (header.page) header.page.onReleased()
        onMouseYChanged: if (header.page) header.page.movingYPosition(mouse.y)
    }
}
