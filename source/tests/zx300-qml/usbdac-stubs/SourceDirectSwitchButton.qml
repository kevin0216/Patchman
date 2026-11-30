import QtQuick 2.3
// Stand-in for Sony's SourceDirectSwitchButton (the "Direct" switch of its sound settings pages):
// 88 x 78, checked, clicked().
Item {
    property bool checked: false
    signal clicked()
    width: 88
    height: 78
}
