import QtQuick 2.3

// Stand-in for Sony's SCmnMarquee (qrc:/parts or qrc:/components): a one-line title that scrolls
// when it is too long. Sony's mini player sets its text with setMainText().
Item {
    property int pixelSize: 20
    property color fontColor: "white"
    property int fontWeight: Font.Normal
    property bool isUseMarquee: false
    property string left_mask_image_path: ""
    property string right_mask_image_path: ""
    property string text: ""
    function setMainText(t) { text = t }
    Text { anchors.fill: parent; text: parent.text; color: parent.fontColor; font.pixelSize: parent.pixelSize; elide: Text.ElideRight }
}
