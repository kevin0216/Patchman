"""build the tst_usbdac.qml fixture (USB DAC screen part)"""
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
    # Settings checkbox row (UsbDacSettingRow.qml)
    shutil.copy(HERE / 'wifi-stubs/SettingItemCheckbox.qml', fw / 'SettingItemCheckbox.qml')
    for sub in ('usbdac', 'i18n'):
        (out / sub).mkdir()
        for f in (UI / sub).iterdir():
            (out / sub / f.name).write_text(fixture(f.read_text(encoding='utf-8')), encoding='utf-8')
    (out / 'state').mkdir()
    shutil.copy(HERE / 'tst_usbdac.qml', out / 'tst_usbdac.qml')


if __name__ == '__main__':
    main()
