import QtQuick 2.3
import "InfoText.js" as Ti

// NW-ZX300 port r41: the credits at the end of Sony's Device Information (player 0x65ba26), drawn
// as Sony's own info rows (SettingItemInfo): the title in grey at Sony's small size, then each
// project in white at Sony's large size with its author after it in grey.
Item {
    id: credits
    objectName: "patchmanInfoCredits"
    width: 480
    height: column.height

    property var page: null     // Sony's page (infoMain): its edge-glow handlers
    readonly property bool styled: typeof viewstyle !== "undefined" && !!viewstyle
    readonly property string fontFamily: styled ? viewstyle.font_family : ""
    readonly property string lang: styled ? viewstyle.empty_string : ""
    readonly property var projects: [
        { name: "Patchman", by: "farukuruc" },
        { name: "Wampy", by: "unknown321" },
        { name: "Cinder", by: "superwilso" },
        { name: "Rockbox nwztools", by: "Rockbox project" }
    ]

    function attach(p) { page = p }

    Column {
        id: column
        x: 20
        width: 440
        Item { width: 1; height: 12 }
        Text {
            objectName: "patchmanInfoCreditsTitle"
            text: Ti.t("Credits") + credits.lang
            font.family: credits.fontFamily
            font.pixelSize: credits.styled ? viewstyle.textsize.S : 22
            font.weight: Font.Light
            color: credits.styled ? viewstyle.textcolor.L2 : "#b4b4b4"
        }
        Repeater {
            model: credits.projects
            Item {
                objectName: "patchmanInfoCredit"
                width: 440
                height: name.height
                Text {
                    id: name
                    objectName: "patchmanInfoCreditName"
                    text: modelData.name
                    font.family: credits.fontFamily
                    font.pixelSize: credits.styled ? viewstyle.textsize.L : 30
                    font.weight: Font.Light
                    color: credits.styled ? viewstyle.textcolor.L1 : "#ffffff"
                }
                Text {
                    objectName: "patchmanInfoCreditBy"
                    text: modelData.by
                    font.family: credits.fontFamily
                    font.pixelSize: credits.styled ? viewstyle.textsize.SS : 18
                    font.weight: Font.Light
                    color: credits.styled ? viewstyle.textcolor.L2 : "#b4b4b4"
                    x: name.paintedWidth + 12
                    anchors.baseline: name.baseline
                }
            }
        }
        Item { width: 1; height: 12 }
    }

    MouseArea {
        anchors.fill: parent
        onPressed: if (credits.page) credits.page.pressedYPosition(mouse.y)
        onReleased: if (credits.page) credits.page.onReleased()
        onCanceled: if (credits.page) credits.page.onReleased()
        onMouseYChanged: if (credits.page) credits.page.movingYPosition(mouse.y)
    }
}
