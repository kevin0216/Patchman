import QtQuick 2.3
import "qrc:/framework"

// Patchman NW-ZX300 port: Sony's All Songs screen (qrc:/framework/AllTrackView.qml
// is "TrackView { is_exist_initial_char: true }"), plus the search bar. The
// player's AllTrackView resource only imports this file. Album track lists keep
// using Sony's TrackView directly and are unchanged.
TrackView {
    id: allTracks
    is_exist_initial_char: true
    Loader {
        anchors.fill: parent
        source: "ListSearch.qml"
        onLoaded: item.attach(allTracks, null, null)
    }
}
