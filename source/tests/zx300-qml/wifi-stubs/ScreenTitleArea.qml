import QtQuick 2.3
// Stand-in for Sony's screen title bar, with the font weight Settings sets.
Item {
    property string titleText
    property bool visibleMusicLibraryTopicon
    property int fontWeight
    signal musicLibraryTopiconClicked
    width: 480
    height: 88
}
