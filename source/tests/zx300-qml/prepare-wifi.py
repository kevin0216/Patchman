"""Write the ZX300 Wi-Fi QML (r14) into a fixture folder for tst_wifi.qml.

    python3 source/tests/zx300-qml/prepare-wifi.py OUT

Copies ui/wifi and the top-bar files, points Sony's qrc: imports and the keyboard popup
at the stand-ins (stubs/, wifi-stubs/), and puts placeholder images where Sony's Wi-Fi icons are.
Run: QML_XHR_ALLOW_FILE_READ=1 QML_XHR_ALLOW_FILE_WRITE=1 qmltestrunner -input OUT/tst_wifi.qml
"""
import pathlib, shutil, sys

sys.dont_write_bytecode = True
HERE = pathlib.Path(__file__).resolve().parent
UI = HERE.parent.parent / 'targets/nw-zx300/ui'


def fixture(text):
    for old, new in (('"qrc:/ic_list_full_end_mask_', '"../images/list_end_mask_'),   # r45: Sony's edge glow images
                     ('"qrc:/components/ImePanelPopup.qml"', '"../framework/ImePanelPopup.qml"'),
                     ('"qrc:/components"', '"../framework"'), ('"qrc:/parts"', '"../framework"'),
                     ('"qrc:/framework"', '"../framework"'), ('import "qrc:/"', 'import "../framework"')):
        text = text.replace(old, new)
    assert '"qrc:/components' not in text and 'import "qrc:' not in text, 'unmapped import'
    return text


def main():
    out = pathlib.Path(sys.argv[1])
    shutil.rmtree(out, ignore_errors=True)
    fw = out / 'framework'
    fw.mkdir(parents=True)
    for d in ('stubs', 'wifi-stubs'):
        for f in (HERE / d).iterdir():
            shutil.copy(f, fw / f.name)
    shutil.copy(HERE / 'StubImePopup.qml', fw / 'ImePanelPopup.qml')
    for sub in ('wifi', 'i18n', 'common'):   # r36: the tables import ../i18n/Tr.js
        (out / sub).mkdir()
        for f in (UI / sub).iterdir():
            if f.suffix in ('.qml', '.js'):
                (out / sub / f.name).write_text(fixture(f.read_text()))
            elif f.is_file():                   # (r50: ui/common/goto_icon.png) as it is
                shutil.copy(f, out / sub / f.name)
    (out / 'topbar').mkdir()
    for name in ('WifiGlyph.qml', 'BatteryIndicator.qml'):
        (out / 'topbar' / name).write_text(fixture((UI / 'topbar' / name).read_text()))
    (out / 'images').mkdir()
    for level in range(1, 5):
        shutil.copy(HERE / 'stub-btreceiver.png', out / 'images' / f'stat_sys_wifi_active_signal_level_{level}.png')
    (out / 'state').mkdir()
    shutil.copy(HERE / 'tst_wifi.qml', out / 'tst_wifi.qml')


if __name__ == '__main__':
    main()
