import QtQuick 2.3
import "InfoText.js" as Ti
import "InfoVersion.js" as Build

// Top of Sony's Device Information, replacing its Model row
Item {
    id: header
    objectName: "patchmanInfoHeader"
    width: 480
    height: 297

    property var page: null     // Sony's page (infoMain), for its texts and edge-glow handlers
    readonly property string fontFamily: typeof viewstyle !== "undefined" && viewstyle ? viewstyle.font_family : ""
    readonly property color white: typeof viewstyle !== "undefined" && viewstyle ? viewstyle.textcolor.L1 : "#ffffff"
    readonly property string model: "NW\u2013ZX300"      // en dash
    readonly property string version: Build.version
    readonly property var parts: Ti.split(page ? page.softwareVersion : "", page ? page.copyright : "")
    readonly property string copyright: parts.copyright
    readonly property string firmware: parts.firmware      // System software row's text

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
        font.weight: Font.Light     // thin weight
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
    // Wordmark at 0.75 scale, baseline on y 270
    Image {
        id: word
        objectName: "patchmanInfoWordmark"
        readonly property real baseRow: 45      // baseline row (gen-info-art.py)
        source: "images/nextman_wordmark.png"
        x: 24
        y: 225
    }
    Text {
        id: by
        objectName: "patchmanInfoBy"
        text: "by Kevinowo"
        font.family: header.fontFamily
        font.pixelSize: 15
        color: header.white
        x: word.x + word.width + 12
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
        // Local build's longer version, smaller to fit
        width: rule.x + rule.width - x
        fontSizeMode: Text.HorizontalFit
        minimumPixelSize: 11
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

    // Report presses and moves for the edge glow, like Sony's rows
    MouseArea {
        anchors.fill: parent
        onPressed: if (header.page) header.page.pressedYPosition(mouse.y)
        onReleased: if (header.page) header.page.onReleased()
        onCanceled: if (header.page) header.page.onReleased()
        onMouseYChanged: if (header.page) header.page.movingYPosition(mouse.y)
    }
}
