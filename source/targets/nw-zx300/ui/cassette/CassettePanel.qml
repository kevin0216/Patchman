import QtQuick 2.3
import "qrc:/components"
import "qrc:/parts"
import "qrc:/framework"
import "CassetteText.js" as Tc
import "Tapes.js" as Tapes
import "../common"
import "../common/ListEdges.js" as Edges

// Nextman r45 (owner's request): Settings > Cassette Screen as a page, laid out as Sony's list
// screens from the same parts (ScreenTitleArea, Sony's setting row for the switch, the category
// label with Sony's sub separator, list rows with Sony's pressed background and separator):
//  - the switch: v1.5.1's Cassette Screen (shown while HOLD is on);
//  - the tape for each format, as Wampy chooses one (Tapes.js): a row per format with its tape's
//    picture; tapping one shows that tape and its reels and lists the tapes and the reels to choose
//    from (radio dots, Sony's), saved at once (CassettePreferences.qml, cassette-skins.txt);
//  - Reset to Wampy's choices.
// The choices are v1.5.1's cassetteSettings (the main window's CassettePreferences), reached from
// here as Settings reaches it. Back: Sony's back key reaches Settings' closePeqPanel(), which calls
// close() here first: a format's choices close first, then the page.
Rectangle {
    id: page
    objectName: "patchmanCassettePanel"
    color: viewstyle.bgcolor.D1
    signal closed()
    readonly property var prefs: typeof cassetteSettings !== "undefined" ? cassetteSettings : null
    property string assets: "file:///system/vendor/sony-cassette/assets/"
    property string choosing: ""         // the format whose tape is being chosen
    readonly property int leftMargin: 20
    function close() {
        if (choosing.length) { choosing = ""; return false }
        return true
    }
    function skinOf(format) {
        var v = prefs ? prefs.skinsVersion : 0
        return prefs ? prefs.skinFor(format) : Tapes.defaults()[format]
    }
    function describe(s) {
        return Tc.t("%1 tape, %2 reels", Tapes.tape(s.tape).name, Tc.t(Tapes.reel(s.reel).name))
    }
    readonly property var chosen: choosing.length ? skinOf(choosing) : null

    MouseArea { anchors.fill: parent }   // taps never reach Settings underneath

    ScreenTitleArea {
        id: titleArea
        objectName: "patchmanCassetteTitle"
        z: 11
        titleText: (page.choosing.length ? Tapes.format(page.choosing).label : Tc.t("Cassette Screen")) + viewstyle.empty_string
        visibleMusicLibraryTopicon: false
        fontWeight: Font.Light
    }

    // Sony's category label and sub separator
    Component {
        id: category
        Item {
            property string text
            width: 480
            height: 30 + label.height + sep.height
            SCmnLabel {
                id: label
                x: page.leftMargin
                y: 30
                width: 440
                text: parent.text
                color: viewstyle.textcolor.L2
                font.pixelSize: viewstyle.textsize.S
                font.weight: Font.Normal
            }
            Image { id: sep; anchors.top: label.bottom; source: "qrc:/assets/images/separator_sub.png" }
        }
    }

    Flickable {
        id: flick
        objectName: "patchmanCassetteList"
        visible: !page.choosing.length
        anchors.top: titleArea.bottom
        anchors.bottom: parent.bottom
        width: 480
        contentHeight: column.height
        interactive: contentHeight > height
        boundsBehavior: Flickable.StopAtBounds
        maximumFlickVelocity: 8000
        clip: true
        Column {
            id: column
            width: 480
            SettingItemCheckbox {
                id: cassetteSwitch
                objectName: "patchmanCassetteSwitch"
                onPressedYPosition: Edges.press(cassetteSwitch, posY)
                onMovedYPosition: Edges.move(cassetteSwitch, posY)
                onEdgeReleased: Edges.release(cassetteSwitch)
                onEdgeCanceled: Edges.release(cassetteSwitch)
                title: Tc.t("Cassette Screen") + viewstyle.empty_string
                description: (!page.prefs ? Tc.t("Loading...")
                              : page.prefs.error.length ? Tc.t(page.prefs.error)
                              : Tc.t("Show cassette while HOLD is on")) + viewstyle.empty_string
                checked: !!page.prefs && page.prefs.cassetteEnabled
                enabled: !!page.prefs && page.prefs.ready && !page.prefs.saving
                onClicked: page.prefs.saveCassetteEnabled(!page.prefs.cassetteEnabled)
            }
            Loader {
                sourceComponent: category
                onLoaded: item.text = Qt.binding(function () { return Tc.t("Tape for each format") + viewstyle.empty_string })
            }
            Repeater {
                model: Tapes.FORMATS
                delegate: TapeRow {
                    objectName: "patchmanCassetteFormat_" + modelData.key
                    readonly property var skin: page.skinOf(modelData.key)
                    title: modelData.label
                    value: page.describe(skin) + viewstyle.empty_string
                    picture: page.assets + Tapes.tape(skin.tape).file
                    onTapped: page.choosing = modelData.key
                }
            }
            TapeRow {
                objectName: "patchmanCassetteReset"
                title: Tc.t("Reset to Wampy's choices") + viewstyle.empty_string
                onTapped: if (page.prefs) page.prefs.resetSkins()
            }
            SCmnLabel {
                x: page.leftMargin
                width: 440
                height: implicitHeight + 40
                verticalAlignment: Text.AlignVCenter
                wrapMode: Text.WordWrap
                text: Tc.t("The tape follows the song's format, as in Wampy. MP3, AAC and other compressed songs go by bit rate; Hi-Res is above 44.1 kHz and 16 bit.") + viewstyle.empty_string
                color: viewstyle.textcolor.L2
                font.pixelSize: viewstyle.textsize.S
                font.weight: Font.Light
            }
        }
    }

    // One format's tape and reels: the cassette as it will look, then the tapes, then the reels
    Flickable {
        id: chooser
        objectName: "patchmanCassetteChooser"
        visible: page.choosing.length > 0
        anchors.top: titleArea.bottom
        anchors.bottom: parent.bottom
        width: 480
        contentHeight: choices.height
        interactive: contentHeight > height
        boundsBehavior: Flickable.StopAtBounds
        maximumFlickVelocity: 8000
        clip: true
        onVisibleChanged: contentY = 0
        Column {
            id: choices
            width: 480
            Item {
                id: preview
                objectName: "patchmanCassettePreview"
                width: 480
                height: 264 + 24
                readonly property real s: 440 / 800
                readonly property var info: Tapes.tape(page.chosen ? page.chosen.tape : "")
                Image {
                    x: page.leftMargin; y: 12
                    width: 440; height: 264
                    sourceSize: Qt.size(440, 264)
                    asynchronous: true
                    source: page.choosing.length ? page.assets + preview.info.file : ""
                }
                // the reels' first frame where this tape has them (Cassette.qml draws them so)
                Item {
                    x: page.leftMargin + preview.info.reels[0] * preview.s
                    y: 12 + preview.info.reels[1] * preview.s
                    width: 528 * preview.s; height: 116 * preview.s
                    clip: true
                    Image {
                        x: -4 * preview.s; y: -4 * preview.s
                        width: 2144 * preview.s; height: 1860 * preview.s
                        smooth: true
                        asynchronous: true
                        source: page.choosing.length ? page.assets + Tapes.reel(page.chosen ? page.chosen.reel : "").file : ""
                    }
                }
            }
            Loader {
                sourceComponent: category
                onLoaded: item.text = Qt.binding(function () { return Tc.t("Tape") + viewstyle.empty_string })
            }
            Repeater {
                model: Tapes.TAPES
                delegate: TapeRow {
                    objectName: "patchmanCassetteTape_" + modelData.key
                    radio: true
                    chosen: !!page.chosen && page.chosen.tape === modelData.key
                    title: modelData.name
                    picture: page.choosing.length ? page.assets + modelData.file : ""
                    onTapped: if (page.prefs) page.prefs.setSkin(page.choosing, modelData.key, page.chosen.reel)
                }
            }
            Loader {
                sourceComponent: category
                onLoaded: item.text = Qt.binding(function () { return Tc.t("Reels") + viewstyle.empty_string })
            }
            Repeater {
                model: Tapes.REELS
                delegate: TapeRow {
                    objectName: "patchmanCassetteReel_" + modelData.key
                    radio: true
                    chosen: !!page.chosen && page.chosen.reel === modelData.key
                    title: Tc.t(modelData.name) + viewstyle.empty_string
                    onTapped: if (page.prefs) page.prefs.setSkin(page.choosing, page.chosen.tape, modelData.key)
                }
            }
        }
    }
    // Sony's edge glow on both lists (ui/common/ListEdges.qml)
    ListEdges { list: flick }
    ListEdges { list: chooser }
    SCmnScrollIndicator {
        anchors { top: flick.top; bottom: flick.bottom; right: flick.right; rightMargin: 4 }
        z: 10
        flickable: page.choosing.length ? chooser : flick
        visible: (page.choosing.length ? chooser : flick).height < (page.choosing.length ? chooser : flick).contentHeight
    }
}
