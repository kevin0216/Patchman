"""Write Sony's text popup and Text Input screen, with their ZX300 edits, into a fixture for tst_keyboards.

    python3 source/tests/zx300-qml/prepare-keyboards.py HgrmMediaPlayerApp_n OUT

r42: reads Sony's qrc:/components/ImePanelPopup.qml (0x5f1db4),
qrc:/sid_7202_ime_setting/IMESetting.qml (0x657078) and Device Settings (0x65ad72) from the Walkman One for ZX300 player, applies
the overlay's patches, and points Sony's imports at stand-ins (keyboard-stubs/: Sony's input proxy,
which records the calls Sony's popup makes, its buttons and rows) and the on-device ui/ path at this
checkout. OUT then holds framework/ (Sony's two files and the stand-ins), search/ and i18n/ (the
ZX300 QML; r45: settings/ and common/ for Device Settings' HOLD row) and tst_keyboards.qml. Run: qmltestrunner -input OUT/tst_keyboards.qml
"""
import hashlib, importlib.util, json, pathlib, shutil, sys

sys.dont_write_bytecode = True
HERE = pathlib.Path(__file__).resolve().parent
SRC = HERE.parent.parent


def load(name, path):
    spec = importlib.util.spec_from_file_location(name, path)
    module = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(module)
    return module


ap = load('apply_player_patches', SRC / 'tools/apply-player-patches.py')
screens = load('prepare_screens', HERE / 'prepare-screens.py')

FILES = {0x5f1db4: 'ImePanelPopup.qml', 0x657078: 'IMESetting.qml', 0x65ad72: 'DeviceSetting.qml'}


def main():
    player, out = pathlib.Path(sys.argv[1]), pathlib.Path(sys.argv[2])
    data = player.read_bytes()
    pj = json.loads((SRC / 'patches/player.json').read_text())
    assert hashlib.sha256(data).hexdigest() == pj['input_sha256'], 'not the supported Walkman One player'
    overlay = json.loads((SRC / 'targets/nw-zx300/overlay.json').read_text())
    shutil.rmtree(out, ignore_errors=True)
    fw = out / 'framework'
    fw.mkdir(parents=True)
    for d in ('keyboard-stubs', 'wifi-stubs', 'settings-stubs', 'stubs'):     # (r45: stubs/ for SCmnLabel)
        for f in (HERE / d).iterdir():
            if not (fw / f.name).exists():
                shutil.copy(f, fw / f.name)
    done = set()
    for r in overlay['player']['resources']:
        if r['offset'] not in FILES:
            continue
        text = ap.edited(ap.read(data, r['offset'], r['compressed']), json.loads((SRC / r['patch']).read_text()))
        text = text.replace('import ext.lib.inputcontextproxy 1.0\n', '')       # the stand-in proxy is in framework/
        (fw / FILES[r['offset']]).write_text(screens.fixture(text))
        done.add(r['offset'])
    assert done == set(FILES), 'overlay.json lacks ' + ', '.join(FILES[o] for o in set(FILES) - done)
    for folder in ('search', 'i18n', 'settings', 'common'):      # r45: settings/HoldKeys.qml and its rows
        (out / folder).mkdir()
        for f in (SRC / 'targets/nw-zx300/ui' / folder).iterdir():
            if f.suffix in ('.qml', '.js'):
                (out / folder / f.name).write_text(screens.fixture(f.read_text(), '../framework'))
    shutil.copytree(SRC / 'targets/nw-zx300/ui/search/images', out / 'search/images')      # the globe
    shutil.copy(HERE / 'tst_keyboards.qml', out / 'tst_keyboards.qml')
    print(f'fixture written to {out}')


if __name__ == '__main__':
    main()
