"""Write the ZX300 DSEE Ultimate and translation QML (r36) into a fixture folder for tst_dsee.qml.

    python3 source/tests/zx300-qml/prepare-dsee.py OUT

Copies ui/dsee and ui/i18n, points Sony's qrc: imports at the stand-ins (stubs/, wifi-stubs/).
Run: QML_XHR_ALLOW_FILE_READ=1 QML_XHR_ALLOW_FILE_WRITE=1 qmltestrunner -input OUT/tst_dsee.qml
"""
import pathlib, shutil, sys

sys.dont_write_bytecode = True
HERE = pathlib.Path(__file__).resolve().parent
UI = HERE.parent.parent / 'targets/nw-zx300/ui'


def fixture(text):
    for old, new in (('"qrc:/components"', '"../framework"'), ('"qrc:/parts"', '"../framework"'),
                     ('import "qrc:/"', 'import "../framework"')):
        text = text.replace(old, new)
    assert 'import "qrc:' not in text, 'unmapped import'
    return text


def main():
    out = pathlib.Path(sys.argv[1])
    shutil.rmtree(out, ignore_errors=True)
    fw = out / 'framework'
    fw.mkdir(parents=True)
    for d in ('stubs', 'wifi-stubs'):
        for f in (HERE / d).iterdir():
            shutil.copy(f, fw / f.name)
    for sub in ('dsee', 'i18n'):
        (out / sub).mkdir()
        for f in (UI / sub).iterdir():
            (out / sub / f.name).write_text(fixture(f.read_text(encoding='utf-8')), encoding='utf-8')
    (out / 'state').mkdir()
    shutil.copy(HERE / 'tst_dsee.qml', out / 'tst_dsee.qml')


if __name__ == '__main__':
    main()
