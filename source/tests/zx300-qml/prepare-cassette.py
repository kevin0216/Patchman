"""Write the ZX300 cassette screen and its Settings page (r45) into a fixture folder for tst_cassette.qml.

    python3 source/tests/zx300-qml/prepare-cassette.py OUT

Copies ui/cassette, ui/net/NetState.qml (with NetText.js) and ui/i18n; points Sony's qrc: imports and
images at the stand-ins (stubs/, wifi-stubs/, placeholder images), the installed paths at the
fixture (state/ for /data/sony-peq/runtime, state/net/ for netplayd's /tmp/patchman-net, assets/
for the tapes: placeholders of the same names, as Wampy's art is never in the tree).
Run: QML_XHR_ALLOW_FILE_READ=1 QML_XHR_ALLOW_FILE_WRITE=1 qmltestrunner -input OUT/tst_cassette.qml
"""
import pathlib, shutil, sys

sys.dont_write_bytecode = True
HERE = pathlib.Path(__file__).resolve().parent
UI = HERE.parent.parent / 'targets/nw-zx300/ui'
TAPES = ('tape.png', 'tape-ahf.png', 'tape-bhf.png', 'tape-chf.png', 'tape-duad.png', 'tape-jhf.png', 'tape-metal.png',
         'tape-metal_master.png', 'tape-ucx_s.png', 'reels.png', 'reels-chf.png', 'reels-metal_master.png')


def fixture(text):
    for old, new in (('"qrc:/ic_list_full_end_mask_', '"../images/list_end_mask_'),   # r45: Sony's edge glow images
                     ('"qrc:/components"', '"../framework"'), ('"qrc:/parts"', '"../framework"'),
                     ('"qrc:/framework"', '"../framework"'), ('import "qrc:/"', 'import "../framework"'),
                     ('"qrc:/list_full_pressed.png"', '"../images/list_pressed.png"'),
                     ('"qrc:/assets/images/separator_sub.png"', '"../images/sep_sub.png"'),
                     ('"qrc:/assets/images/separator_sub2.png"', '"../images/sep_sub2.png"'),
                     ('"qrc:/assets/images/stat_notify_hold_on.png"', '"../images/stat_notify_hold_on.png"'),   # r45: Sony's HOLD mark
                     ('"qrc:/btn_radio_"', '"../images/btn_radio_"'),
                     ('"file:///system/vendor/sony-peq/ui/cassette/Tapes.js"', '"Tapes.js"'),
                     ('"file:///system/vendor/sony-peq/ui/net"', '"../net"'),
                     ('"file:///system/vendor/sony-cassette/assets/"', 'Qt.resolvedUrl("assets/")'),
                     ('"file:///data/sony-peq/runtime/', '"../state/'),
                     ('"file:///sys/class/leds/lcd-backlight/brightness"', 'Qt.resolvedUrl("../state/brightness")'),
                     ('"file:///tmp/patchman-net/"', 'Qt.resolvedUrl("../state/net/")')):
        text = text.replace(old, new)
    # (state/ relative to the file: a string URL in a property is resolved against the file there)
    text = text.replace('"../state/cassette-enabled.txt"', 'Qt.resolvedUrl("../state/cassette-enabled.txt")')
    text = text.replace('"../state/cassette-skins.txt"', 'Qt.resolvedUrl("../state/cassette-skins.txt")')
    text = text.replace('diagnosticRoot: "../state/"', 'diagnosticRoot: Qt.resolvedUrl("../state/")')
    assert '"qrc:/' not in text and 'import "qrc:' not in text and 'file:///' not in text, 'unmapped path'
    return text


def main():
    out = pathlib.Path(sys.argv[1])
    shutil.rmtree(out, ignore_errors=True)
    fw = out / 'framework'
    fw.mkdir(parents=True)
    for d in ('stubs', 'wifi-stubs'):   # ScreenTitleArea, SCmnLabel, SCmnScrollIndicator, setting rows
        for f in (HERE / d).iterdir():
            if f.is_file():
                shutil.copy(f, fw / f.name)
    for sub in ('cassette', 'i18n', 'common'):   # r45: common, Sony's list edge glow
        (out / sub).mkdir()
        for f in (UI / sub).iterdir():
            if f.suffix in ('.qml', '.js'):
                (out / sub / f.name).write_text(fixture(f.read_text()))
            elif f.is_file():                   # (r50: ui/common/goto_icon.png) as it is
                shutil.copy(f, out / sub / f.name)
    (out / 'net').mkdir()
    for name in ('NetState.qml', 'NetText.js'):
        (out / 'net' / name).write_text(fixture((UI / 'net' / name).read_text()))
    (out / 'cassette' / 'assets').mkdir()
    for name in TAPES:
        shutil.copy(HERE / 'stub-btreceiver.png', out / 'cassette' / 'assets' / name)
    (out / 'images').mkdir()
    for name in ('list_pressed.png', 'sep_sub.png', 'sep_sub2.png', 'btn_radio_on_normal_88.png', 'btn_radio_off_normal_88.png',
                 'btn_radio_on_pressed_88.png', 'btn_radio_off_pressed_88.png', 'stat_notify_hold_on.png'):
        shutil.copy(HERE / 'stub-btreceiver.png', out / 'images' / name)
    (out / 'state' / 'net').mkdir(parents=True)
    shutil.copy(HERE / 'tst_cassette.qml', out / 'tst_cassette.qml')


if __name__ == '__main__':
    main()
