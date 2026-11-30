"""Write Sony's status bar as the ZX300 overlay makes it, and the DSEE logo (r41), into a fixture folder
for tst_dsee_badge.qml.

    python3 source/tests/zx300-qml/prepare-dsee-badge.py HgrmMediaPlayerApp_n OUT

Applies the v1.5.1 and ZX300 patches to the status bar (resource 0x5fefd6) of the Walkman One for
ZX300 player (HgrmMediaPlayerApp_n), points Sony's qrc:/parts import at the stand-ins in
statusbar-stubs/ and stubs/ and the on-device topbar folder at OUT/topbar (ui/topbar's DseeBadge.qml
and its three PNGs, and a stand-in RightCluster: the network player's format, Sony's status icons, the
play glyph). Sony's own images
(qrc:/assets) are not there: the badge and labels load nothing, which the test does not need.
Run: QML_XHR_ALLOW_FILE_READ=1 QML_XHR_ALLOW_FILE_WRITE=1 qmltestrunner -input OUT/tst_dsee_badge.qml
"""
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
