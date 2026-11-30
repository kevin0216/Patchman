"""build the tst_topbar_source.qml fixture (top bar's right cluster with NetState)"""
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
