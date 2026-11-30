"""build the tst_dsee_badge.qml fixture (patched status bar and the DSEE logo)"""
import hashlib, importlib.util, json, pathlib, shutil, sys

sys.dont_write_bytecode = True
HERE = pathlib.Path(__file__).resolve().parent
SRC = HERE.parent.parent
UI = SRC / 'targets/nw-zx300/ui'
spec = importlib.util.spec_from_file_location('apply_player_patches', SRC / 'tools/apply-player-patches.py')
ap = importlib.util.module_from_spec(spec)
spec.loader.exec_module(ap)
STATUS_BAR = 6287318


def main():
    player, out = pathlib.Path(sys.argv[1]), pathlib.Path(sys.argv[2])
    data = player.read_bytes()
    pj = json.loads((SRC / 'patches/player.json').read_text())
    assert hashlib.sha256(data).hexdigest() == pj['input_sha256'], 'not the supported Walkman One player'
    overlay = json.loads((SRC / 'targets/nw-zx300/overlay.json').read_text())
    patch = lambda p: json.loads((SRC / p).read_text())
    v151 = {r['offset']: r for r in pj['resources']}[STATUS_BAR]
    zx300 = {r['offset']: r for r in overlay['player']['resources']}[STATUS_BAR]
    text = ap.edited(ap.edited(ap.read(data, STATUS_BAR, v151['compressed']), patch(v151['patch'])), patch(zx300['patch']))
    for old, new in (('import "qrc:/parts"', 'import "."'),
                     ('"file:///system/vendor/sony-peq/ui/topbar/', '"../topbar/')):
        assert old in text, old
        text = text.replace(old, new)
    assert 'import "qrc:' not in text and 'file:///system' not in text, 'unmapped import'
    shutil.rmtree(out, ignore_errors=True)
    fw, top = out / 'framework', out / 'topbar'
    fw.mkdir(parents=True)
    top.mkdir()
    (fw / 'VolumeArea.qml').write_text(text)
    shutil.copy(HERE / 'stubs/SCmnLabel.qml', fw / 'SCmnLabel.qml')
    for f in (HERE / 'statusbar-stubs').iterdir():
        shutil.copy(f, (top if f.name == 'RightCluster.qml' else fw) / f.name)
    for name in ('DseeBadge.qml', 'dsee-hx.png', 'dsee-ultimate.png', 'dsee-ultimate-wide.png'):
        shutil.copy(UI / 'topbar' / name, top / name)
    (out / 'state').mkdir()
    shutil.copy(HERE / 'tst_dsee_badge.qml', out / 'tst_dsee_badge.qml')
    print(f'fixture written to {out}')


if __name__ == '__main__':
    main()
