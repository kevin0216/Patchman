import QtQuick 2.3
import "DseeText.js" as Text

// DSEE HX page with DSEE Ultimate on
Item {
    id: patch
    property Item dsee: DseeState {}
    property Item bt: BtUnavailable {}
    // inside the screen, so state reads only while it's visible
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
