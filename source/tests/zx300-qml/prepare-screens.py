"""build the tst_screens.qml fixture (patched list screens)"""
import hashlib, importlib.util, json, pathlib, shutil, sys

sys.dont_write_bytecode = True
HERE = pathlib.Path(__file__).resolve().parent
SRC = HERE.parent.parent
spec = importlib.util.spec_from_file_location('apply_player_patches', SRC / 'tools/apply-player-patches.py')
ap = importlib.util.module_from_spec(spec)
spec.loader.exec_module(ap)


def fixture(text, base='.'):
    """map qrc: folders to framework/ (base: its path from the file's folder)"""
    for old, new in (('"qrc:/framework/ContentsBrowseCommon.js"', '"ContentsBrowseCommon.js"'),
                     ('"qrc:/components"', f'"{base}"'), ('"qrc:/parts"', f'"{base}"'), ('"qrc:/framework"', f'"{base}"'),
                     ('import "qrc:/"', f'import "{base}"'),
                     ('"file:///system/vendor/sony-peq/ui/btrx/BtReceiverPanel.qml"', '"../btrx/BtReceiverPanel.qml"'),
                     ('"file:///system/vendor/sony-peq/ui/search/ListSearch.qml"', '"../search/ListSearch.qml"'),
                     ('"file:///system/vendor/sony-peq/ui/search"', '"../search"'),
                     ('"file:///system/vendor/sony-peq/ui/covers/CoverCache.qml"', '"../covers/CoverCache.qml"'),
                     ('"file:///system/vendor/sony-peq/ui/net/images/"', '"../net/images/"'),
                     ('"file:///system/vendor/sony-peq/ui/net/"', '"../net/"'),
                     # Settings (0x649c14) and its pages
                     ('"qrc:/framework/TransitFaderAnimation.qml"', f'"{base}/TransitFaderAnimation.qml"'),
                     ('"qrc:/sid_0520_usb_audio_connecting"', f'"{base}"'),
                     # Home tiles' slots (ui/net/LibraryTiles.qml) -> state/
                     ('"file:///data/sony-peq/runtime/home-tiles.json"', 'Qt.resolvedUrl("../state/home-tiles.json")'),
                     # Cassette tapes (Wampy's art is never in the tree, so these don't load)
                     ('"file:///system/vendor/sony-cassette/assets/"', '"../cassette/assets/"'),
                     ('"file:///system/vendor/sony-peq/ui/', '"../')):
        text = text.replace(old, new)
    assert 'import "qrc:' not in text and 'file:///system' not in text, 'unmapped import'
    return text


def main():
    player, out = pathlib.Path(sys.argv[1]), pathlib.Path(sys.argv[2])
    data = player.read_bytes()
    pj = json.loads((SRC / 'patches/player.json').read_text())
    assert hashlib.sha256(data).hexdigest() == pj['input_sha256'], 'not the supported Walkman One player'
    overlay = json.loads((SRC / 'targets/nw-zx300/overlay.json').read_text())
    patch = lambda p: json.loads((SRC / p).read_text())
    v151 = {r['offset']: r for r in pj['resources']}
    fw = out / 'framework'
    shutil.rmtree(out, ignore_errors=True)
    fw.mkdir(parents=True)
    for d in ('stubs', 'wifi-stubs', 'settings-stubs', 'player-stubs'):
        for f in (HERE / d).iterdir():
            shutil.copy(f, fw / f.name)
    names = {6539201: 'AlbumList.qml', 6561520: 'FolderListView.qml', 6571755: 'AllTrackView.qml', 6899457: 'BtReceiver.qml',
             6593556: 'SettingTop.qml', 6793876: 'UsbDacSetting.qml',   # USB DAC Settings (Direct Mode)
             6507410: 'MusicPlayerDefault.qml',   # Sony's standard player screen
             6258065: 'LibraryIcon.qml'}          # Home's library grid
    for r in overlay['player']['resources']:
        if r['offset'] not in names:
            continue
        text = ap.read(data, r['offset'], r['compressed'])
        if r['offset'] in v151:
            text = ap.edited(text, patch(v151[r['offset']]['patch']))
        (fw / names[r['offset']]).write_text(fixture(ap.edited(text, patch(r['patch']))))
    # Sony's TrackView (v1.5.1 edit), used as is by All Songs
    (fw / 'TrackView.qml').write_text(fixture(ap.edited(ap.read(data, 6568333), patch(v151[6568333]['patch']))))
    ext = {e['output']: e for e in pj['external']}['Artists.qml']
    artists = ap.edited(ap.read(data, ext['resource_offset']), patch(ext['patch']))
    (fw / 'Artists.qml').write_text(fixture(ap.edited(artists, patch(overlay['members']['photo-view']['patch']))))
    for n in overlay['new_members']:
        src = pathlib.Path(n['source'])
        if src.suffix not in ('.qml', '.js'):     # language tables (.js) too
            continue
        (out / src.parent.name).mkdir(exist_ok=True)
        (out / src.parent.name / src.name).write_text(fixture((SRC / src).read_text(), '../framework'))
    # Cover cache for the list screens (ui/covers)
    (out / 'covers').mkdir(exist_ok=True)
    for f in (SRC / 'targets/nw-zx300/ui/covers').iterdir():
        if f.suffix in ('.qml', '.js'):
            (out / 'covers' / f.name).write_text(fixture(f.read_text(), '../framework'))
    # Sony's transition component and Patchman's Settings pages
    (fw / 'TransitFaderAnimation.qml').write_text(fixture(ap.read(data, 0x613474)))
    (fw / 'FaderAnimation.qml').write_text(fixture(ap.read(data, 0x5fc45d)))
    (out / 'settings').mkdir(exist_ok=True)
    for f in (SRC / 'targets/nw-zx300/ui/settings').iterdir():
        if f.suffix in ('.qml', '.js'):
            (out / 'settings' / f.name).write_text(fixture(f.read_text(), '../framework'))
    # Port's own PEQ and sorting pages (in place of v1.5.1's)
    for name, member in (('PeqPanel.qml', 'panel'), ('SortingOptions.qml', 'sort-panel')):
        text = (SRC / overlay['members'][member]['source']).read_text(encoding='utf-8')
        (out / name).write_text(fixture(text, 'framework'), encoding='utf-8')
    # Home grid's AudioPathLabels.js (from sony-peq/ui), tile images, state/
    labels = overlay['members']['audio-path-labels']
    (out / 'AudioPathLabels.js').write_text(ap.edited((SRC / 'src/ui/AudioPathLabels.js').read_text(encoding='utf-8'),
                                                      patch(labels['patch'])), encoding='utf-8')
    shutil.copytree(SRC / 'targets/nw-zx300/ui/net/images', out / 'net' / 'images', dirs_exist_ok=True)
    (out / 'state').mkdir(exist_ok=True)
    shutil.copy(HERE / 'tst_screens.qml', out / 'tst_screens.qml')
    print(f'fixture written to {out}')


if __name__ == '__main__':
    main()
