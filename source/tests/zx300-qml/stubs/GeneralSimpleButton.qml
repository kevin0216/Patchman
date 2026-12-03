import QtQuick 2.3
// Stand-in for Sony's wide button.
Item {
    property bool enable
    property int minimum_width
    property int maximum_width
    property string text
    property int text_size
    property int text_weight
    property color pressed_text_color: "white"
    signal clicked
    signal pressed
    signal released
    signal edgeReleased
    signal edgeCanceled
    width: minimum_width
}
