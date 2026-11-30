"""Write the ZX300 Device Information QML (r41) into a fixture folder for tst_info.qml.

    python3 source/tests/zx300-qml/prepare-info.py OUT

Copies ui/info (the header, the credits, their table and the drawing) and ui/i18n (Tr.js).
Run: qmltestrunner -input OUT/tst_info.qml
"""
import pathlib, shutil, sys

sys.dont_write_bytecode = True
HERE = pathlib.Path(__file__).resolve().parent
UI = HERE.parent.parent / 'targets/nw-zx300/ui'


def main():
    out = pathlib.Path(sys.argv[1])
    shutil.rmtree(out, ignore_errors=True)
    out.mkdir(parents=True)
    for sub in ('info', 'i18n'):
        shutil.copytree(UI / sub, out / sub)
    shutil.copy(HERE / 'tst_info.qml', out / 'tst_info.qml')


if __name__ == '__main__':
    main()
