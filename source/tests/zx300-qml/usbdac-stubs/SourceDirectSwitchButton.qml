import QtQuick 2.3
// Stand-in for Sony's "Direct" switch (88 x 78)
Item {
    property bool checked: false
    signal clicked()
    width: 88
    height: 78
}
