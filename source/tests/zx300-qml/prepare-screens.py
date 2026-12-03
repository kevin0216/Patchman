"""Write the ZX300-patched list screens into a fixture folder for tst_screens.qml.

    python3 source/tests/zx300-qml/prepare-screens.py HgrmMediaPlayerApp_n OUT

Applies the v1.5.1 and ZX300 patches to the Walkman One for ZX300 player
(HgrmMediaPlayerApp_n), then points Sony's qrc: imports at the stand-ins in
stubs/ and the on-device search path at this checkout. OUT then holds:
framework/ (screens + stand-ins), search/ and btrx/ (the ZX300 QML files) and
tst_screens.qml. r41: also Settings (0x649c14) with Sony's transition component
read from the player and Patchman's Settings pages, for the page transitions.
r42: also Home's library grid (0x5f7d91) with ui/net/LibraryTiles.qml, and state/
for the tiles' saved slots.
Run: QML_XHR_ALLOW_FILE_READ=1 QML_XHR_ALLOW_FILE_WRITE=1 qmltestrunner -input OUT/tst_screens.qml
"""
import hashlib, importlib.util, json, pathlib, shutil, sys

sys.dont_write_bytecode = True
HERE = pathlib.Path(__file__).resolve().parent
SRC = HERE.parent.parent
spec = importlib.util.spec_from_file_location('apply_player_patches', SRC / 'tools/apply-player-patches.py')
ap = importlib.util.module_from_spec(spec)
spec.loader.exec_module(ap)


def fixture(text, base='.'):
    """Map Sony's qrc: folders to framework/ (base is its path from the file's folder)."""
    for old, new in (('"qrc:/framework/ContentsBrowseCommon.js"', '"ContentsBrowseCommon.js"'),
                     ('"qrc:/components"', f'"{base}"'), ('"qrc:/parts"', f'"{base}"'), ('"qrc:/framework"', f'"{base}"'),
                     ('import "qrc:/"', f'import "{base}"'),
                     ('"file:///system/vendor/sony-peq/ui/btrx/BtReceiverPanel.qml"', '"../btrx/BtReceiverPanel.qml"'),
                     ('"file:///system/vendor/sony-peq/ui/search/ListSearch.qml"', '"../search/ListSearch.qml"'),
                     ('"file:///system/vendor/sony-peq/ui/search"', '"../search"'),
                     ('"file:///system/vendor/sony-peq/ui/covers/CoverCache.qml"', '"../covers/CoverCache.qml"'),   # r41
                     ('"file:///system/vendor/sony-peq/ui/net/images/"', '"../net/images/"'),
                     ('"file:///system/vendor/sony-peq/ui/net/"', '"../net/"'),
                     # r41: Settings (0x649c14) and its pages: Sony's transition component, the import
                     # Sony's Settings has, and Patchman's files under sony-peq/ui (the fixture's root)
                     ('"qrc:/framework/TransitFaderAnimation.qml"', f'"{base}/TransitFaderAnimation.qml"'),
                     ('"qrc:/sid_0520_usb_audio_connecting"', f'"{base}"'),
                     # r42: the Home tiles' slots (ui/net/LibraryTiles.qml), in the fixture's state/
                     ('"file:///data/sony-peq/runtime/home-tiles.json"', 'Qt.resolvedUrl("../state/home-tiles.json")'),
                     # r45: the cassette's tapes (Wampy's art is never in the tree: these do not load)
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
    for d in ('stubs', 'wifi-stubs', 'settings-stubs', 'player-stubs'):     # r41: Settings' rows and parts, the player screen's
        for f in (HERE / d).iterdir():
            shutil.copy(f, fw / f.name)
    names = {6539201: 'AlbumList.qml', 6561520: 'FolderListView.qml', 6571755: 'AllTrackView.qml', 6899457: 'BtReceiver.qml',
             6593556: 'SettingTop.qml', 6793876: 'UsbDacSetting.qml',   # r41: USB DAC Settings (Direct Mode)
             6507410: 'MusicPlayerDefault.qml',   # r41: Sony's standard player screen
             6258065: 'LibraryIcon.qml'}          # r42: Home's library grid (with ui/net/LibraryTiles.qml)
    for r in overlay['player']['resources']:
        if r['offset'] not in names:
            continue
        text = ap.read(data, r['offset'], r['compressed'])
        if r['offset'] in v151:
            text = ap.edited(text, patch(v151[r['offset']]['patch']))
        (fw / names[r['offset']]).write_text(fixture(ap.edited(text, patch(r['patch']))))
    # Sony's TrackView (v1.5.1 edit) is used unchanged by the All Songs file.
    (fw / 'TrackView.qml').write_text(fixture(ap.edited(ap.read(data, 6568333), patch(v151[6568333]['patch']))))
    ext = {e['output']: e for e in pj['external']}['Artists.qml']
    artists = ap.edited(ap.read(data, ext['resource_offset']), patch(ext['patch']))
    (fw / 'Artists.qml').write_text(fixture(ap.edited(artists, patch(overlay['members']['photo-view']['patch']))))
    for n in overlay['new_members']:
        src = pathlib.Path(n['source'])
        if src.suffix not in ('.qml', '.js'):     # r36: the language tables (.js) too
            continue
        (out / src.parent.name).mkdir(exist_ok=True)
        (out / src.parent.name / src.name).write_text(fixture((SRC / src).read_text(), '../framework'))
    # r41: the cover cache the list screens load (ui/covers), also before overlay.json lists it.
    (out / 'covers').mkdir(exist_ok=True)
    for f in (SRC / 'targets/nw-zx300/ui/covers').iterdir():
        if f.suffix in ('.qml', '.js'):
            (out / 'covers' / f.name).write_text(fixture(f.read_text(), '../framework'))
    # r41: Sony's own transition component (qrc:/framework/TransitFaderAnimation.qml, 0x613474, and
    # the FaderAnimation it holds, 0x5fc45d), read from the player as it is; Patchman's Settings pages
    # (ui/settings, the PEQ and sorting panels) for Settings to open
    (fw / 'TransitFaderAnimation.qml').write_text(fixture(ap.read(data, 0x613474)))
    (fw / 'FaderAnimation.qml').write_text(fixture(ap.read(data, 0x5fc45d)))
    (out / 'settings').mkdir(exist_ok=True)
    for f in (SRC / 'targets/nw-zx300/ui/settings').iterdir():
        if f.suffix in ('.qml', '.js'):
            (out / 'settings' / f.name).write_text(fixture(f.read_text(), '../framework'))
    # r45: the PEQ and sorting pages are the port's own (ui/PeqPanel.qml, ui/SortingOptions.qml, in
    # Sony's style), in place of v1.5.1's with their ZX300 edits
    for name, member in (('PeqPanel.qml', 'panel'), ('SortingOptions.qml', 'sort-panel')):
        text = (SRC / overlay['members'][member]['source']).read_text(encoding='utf-8')
        (out / name).write_text(fixture(text, 'framework'), encoding='utf-8')
    # r42: Home's grid imports v1.5.1's AudioPathLabels.js (with its ZX300 edit) from sony-peq/ui;
    # the network tiles' images; state/ for the tiles' saved slots
    labels = overlay['members']['audio-path-labels']
    (out / 'AudioPathLabels.js').write_text(ap.edited((SRC / 'src/ui/AudioPathLabels.js').read_text(encoding='utf-8'),
                                                      patch(labels['patch'])), encoding='utf-8')
    shutil.copytree(SRC / 'targets/nw-zx300/ui/net/images', out / 'net' / 'images', dirs_exist_ok=True)
    (out / 'state').mkdir(exist_ok=True)
    shutil.copy(HERE / 'tst_screens.qml', out / 'tst_screens.qml')
    print(f'fixture written to {out}')


if __name__ == '__main__':
    main()
