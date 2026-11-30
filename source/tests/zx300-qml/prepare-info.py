"""build the tst_info.qml fixture (Device Information QML)"""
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
