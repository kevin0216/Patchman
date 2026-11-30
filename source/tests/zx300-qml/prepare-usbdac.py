"""Write the ZX300 USB DAC screen part (r40, ui/usbdac) into a fixture folder for tst_usbdac.qml.

    python3 source/tests/zx300-qml/prepare-usbdac.py OUT

Copies ui/usbdac and ui/i18n, points Sony's qrc: imports at the stand-ins (stubs/, usbdac-stubs/).
Run: QML_XHR_ALLOW_FILE_READ=1 QML_XHR_ALLOW_FILE_WRITE=1 qmltestrunner -input OUT/tst_usbdac.qml
"""
import pathlib, shutil, sys

sys.dont_write_bytecode = True
HERE = pathlib.Path(__file__).resolve().parent
UI = HERE.parent.parent / 'targets/nw-zx300/ui'


def fixture(text):
    for old, new in (('"qrc:/components"', '"../framework"'), ('"qrc:/parts"', '"../framework"'),
                     ('"qrc:/framework"', '"../framework"'), ('import "qrc:/"', 'import "../framework"')):
        text = text.replace(old, new)
    assert 'import "qrc:' not in text, 'unmapped import'
    return text


def main():
    out = pathlib.Path(sys.argv[1])
    shutil.rmtree(out, ignore_errors=True)
    fw = out / 'framework'
    fw.mkdir(parents=True)
    for d in ('stubs', 'usbdac-stubs'):
        for f in (HERE / d).iterdir():
            shutil.copy(f, fw / f.name)
    # r41: Settings' checkbox row (UsbDacSettingRow.qml)
    shutil.copy(HERE / 'wifi-stubs/SettingItemCheckbox.qml', fw / 'SettingItemCheckbox.qml')
    for sub in ('usbdac', 'i18n'):
        (out / sub).mkdir()
        for f in (UI / sub).iterdir():
            (out / sub / f.name).write_text(fixture(f.read_text(encoding='utf-8')), encoding='utf-8')
    (out / 'state').mkdir()
    shutil.copy(HERE / 'tst_usbdac.qml', out / 'tst_usbdac.qml')


if __name__ == '__main__':
    main()
