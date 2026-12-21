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
    # Stand-ins for Sony's volume marks (any 30x28-ish PNG)
    (out / 'sony-images').mkdir()
    stand_in = HERE.parent.parent / 'targets/nw-zx300/ui/topbar/dsee-hx.png'
    for name in ('ic_volumebar_volume_mark.png', 'ic_volumebar_input_balance_high.png'):
        shutil.copy(stand_in, out / 'sony-images' / name)
    print(f'fixture written to {out}')


if __name__ == '__main__':
    main()
