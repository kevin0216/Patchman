import QtQuick 2.3
// Stand-in for Sony's list view (a ListView with its extra members)
ListView {
    property bool need_edge_detect: false
    property bool is_flick_control: false
    property bool is_below_low_speed_threshold: true
    property int stop_animation_duration: 0
    signal modelChangedOrReset
    onModelChanged: modelChangedOrReset()
    function onReleasedEvent() {}
    function setFirstPressedYPosition(y) {}
    function movingYPosition(y) {}
}
