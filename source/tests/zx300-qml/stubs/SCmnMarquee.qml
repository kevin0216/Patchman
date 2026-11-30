import QtQuick 2.3

// Stand-in for Sony's SCmnMarquee (scrolls a too-long title)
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
