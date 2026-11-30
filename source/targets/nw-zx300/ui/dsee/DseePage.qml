import QtQuick 2.3
import "DseeText.js" as Text

// NW-ZX300 port: with DSEE Ultimate on (r36), Sony's DSEE HX page (resource 0x678bb6) is titled
// DSEE Ultimate™, explains it in the NW-ZX500's words, shows Sony's DSEE AI picture and has no
// type selection; with it off, the page is exactly Sony's. Loaded by one Loader line in that page,
// which calls attach() with its items; the bindings repeat Sony's own conditions plus the switch.
// r40: on Bluetooth the switch is off and the page says DSEE is not available (BtUnavailable.qml).
Item {
    id: patch
    property Item dsee: DseeState {}
    property Item bt: BtUnavailable {}
    // Inside the screen, so the state reads only while the screen is visible (r37).
    Component.onCompleted: dsee.parent = patch
    function attach(page, header, pullDown, heading, image, explanation, switchButton) {
        if (switchButton) bt.attach(page, header, switchButton, pullDown)
        header.title = Qt.binding(function() { return dsee.on ? Text.NAME : page.title })
        pullDown.visible = Qt.binding(function() {
            return !dsee.on && page.is_available_dseehx_custom
                   && (!page.usb_connect ? !(page.is_source_direct || page.is_clear_audio_plus) : false)
        })
        heading.visible = Qt.binding(function() { return !dsee.on && page.is_available_dseehx_custom })
        image.source = Qt.binding(function() {
            return dsee.on ? "qrc:/ic_se_setting_dsee_AI_tutorial.png" : "qrc:/ic_se_setting_dsee_hx_tutorial.png"
        })
        explanation.text = Qt.binding(function() {
            return dsee.on ? Text.t(Text.DESCRIPTION) + viewstyle.empty_string : page.dsee_hx_explanation
        })
    }
}
