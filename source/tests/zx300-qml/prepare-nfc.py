"""Write the ZX300 card-emulator QML (r43) into a fixture folder for tst_nfc.qml.

    python3 source/tests/zx300-qml/prepare-nfc.py OUT

Copies ui/nfc and ui/i18n, points Sony's qrc: imports and images at the stand-ins (stubs/,
wifi-stubs/, placeholder images), as prepare-wifi.py does for the Wi-Fi screen.
Run: QML_XHR_ALLOW_FILE_READ=1 QML_XHR_ALLOW_FILE_WRITE=1 qmltestrunner -input OUT/tst_nfc.qml
"""
import pathlib, shutil, sys

sys.dont_write_bytecode = True
HERE = pathlib.Path(__file__).resolve().parent
UI = HERE.parent.parent / 'targets/nw-zx300/ui'


def fixture(text):
    for old, new in (('"qrc:/ic_list_full_end_mask_', '"../images/list_end_mask_'),   # r45: Sony's edge glow images
                     ('"qrc:/components"', '"../framework"'), ('"qrc:/parts"', '"../framework"'),
                     ('"qrc:/framework"', '"../framework"'), ('import "qrc:/"', 'import "../framework"'),
                     ('"qrc:/list_full_pressed.png"', '"images/list_pressed.png"'),
                     ('"qrc:/assets/images/separator_sub.png"', '"images/sep_sub.png"'),
                     ('"qrc:/assets/images/separator_sub2.png"', '"images/sep_sub2.png"'),
                     # r43: Add a card's radio dots and Sony's keyboard popup (not in the fixture: the test
                     # sets the fields as the popup's OK does)
                     ('"qrc:/btn_radio_"', '"images/btn_radio_"'),
                     # r45: the splash's pressed Back image (Sony's)
                     ('"qrc:/btn_navi_back_pressed.png"', '"../images/list_pressed.png"'),
                     ('"file:///sys/class/leds/lcd-backlight/brightness"', 'Qt.resolvedUrl("../state/brightness")'),
                     ('"qrc:/components/ImePanelPopup.qml"', '"../framework/ImePanelPopup.qml"'),
                     # the helper's files: the fixture's state/ folder from the start (the panel sends
                     # `refresh` as it loads, before the test could point it anywhere)
                     ('"file:///tmp/patchman-nfc/ui/state.json"', 'Qt.resolvedUrl("../state/state.json")'),
                     ('"file:///tmp/patchman-nfc/ui/cmd"', 'Qt.resolvedUrl("../state/cmd")')):
        text = text.replace(old, new)
    assert '"qrc:/' not in text and 'import "qrc:' not in text, 'unmapped qrc reference'
    return text


def main():
    out = pathlib.Path(sys.argv[1])
    shutil.rmtree(out, ignore_errors=True)
    fw = out / 'framework'
    fw.mkdir(parents=True)
    for d in ('stubs', 'wifi-stubs'):   # ScreenTitleArea, SCmnLabel, SCmnScrollIndicator
        for f in (HERE / d).iterdir():
            if f.is_file():
                shutil.copy(f, fw / f.name)
    for sub in ('nfc', 'i18n', 'common'):   # r45: common, Sony's list edge glow
        (out / sub).mkdir()
        for f in (UI / sub).iterdir():
            if f.is_dir():                  # ui/nfc/images (r43: the NFC-off mark): as it is
                shutil.copytree(f, out / sub / f.name)
            elif f.suffix in ('.qml', '.js'):
                (out / sub / f.name).write_text(fixture(f.read_text()))
            else:                           # (r50: ui/common/goto_icon.png) as it is
                shutil.copy(f, out / sub / f.name)
    # r43: the card menu is the network player's row options (NfcPanel imports ../net as Net)
    (out / 'net').mkdir()
    (out / 'net' / 'RowOptions.qml').write_text(fixture((UI / 'net/RowOptions.qml').read_text()))
    (out / 'images').mkdir()
    for name in ('list_pressed.png', 'sep_sub.png', 'sep_sub2.png'):
        shutil.copy(HERE / 'stub-btreceiver.png', out / 'images' / name)
    (out / 'state').mkdir()
    shutil.copy(HERE / 'tst_nfc.qml', out / 'tst_nfc.qml')


if __name__ == '__main__':
    main()
