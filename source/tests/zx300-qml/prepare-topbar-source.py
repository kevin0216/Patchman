"""Write the ZX300 top bar's right cluster (RightCluster and PlaybackGlyph as the overlay patches them,
with the network player's NetState) into a fixture folder for tst_topbar_source.qml (r41: the bar
shows the source that last started playing).

    python3 source/tests/zx300-qml/prepare-topbar-source.py OUT

The fixture is prepare-net.py's (the same top bar, stand-ins and state/ folder that plays netplayd),
with tst_topbar_source.qml added.
Run: QML_XHR_ALLOW_FILE_READ=1 QML_XHR_ALLOW_FILE_WRITE=1 qmltestrunner -input OUT/tst_topbar_source.qml
"""
import importlib.util, pathlib, shutil, sys

sys.dont_write_bytecode = True
HERE = pathlib.Path(__file__).resolve().parent


def main():
    out = pathlib.Path(sys.argv[1])
    spec = importlib.util.spec_from_file_location('prepare_net', HERE / 'prepare-net.py')
    net = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(net)
    sys.argv = [sys.argv[0], str(out)]
    net.main()
    shutil.copy(HERE / 'tst_topbar_source.qml', out / 'tst_topbar_source.qml')
    print(f'fixture written to {out}')


if __name__ == '__main__':
    main()
