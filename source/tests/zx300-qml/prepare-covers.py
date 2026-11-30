"""Write the ZX300 cover cache (r41) and the patched list screens into a fixture folder for tst_covers.qml.

    python3 source/tests/zx300-qml/prepare-covers.py HgrmMediaPlayerApp_n OUT

Applies the v1.5.1 and ZX300 patches to the Walkman One for ZX300 player (HgrmMediaPlayerApp_n)
and writes the patched Album list, Folder list, Artist list and Artist > Albums with Sony's real
CoverArt and CoverArtAll (patched), the stand-ins in stubs/ for Sony's other components (and for
the runtime's AlbumYearCache.js, which Artist > Albums imports), and ui/covers. Qt's
test runner has no cover provider, so the covers' image://coverart/ and image://coverart-triple/
become a local picture (framework/cover.png) with the same id, size and counter after "?": every
cover is still its own entry in Qt's picture cache and loads on Qt's image reader thread, as on
the player. Each cover Image also reports its status to framework/Probe.js, so the test counts
the covers that had to be loaded (status Loading) and the ones that were ready.
Run: QML_XHR_ALLOW_FILE_READ=1 QML_XHR_ALLOW_FILE_WRITE=1 qmltestrunner -input OUT/tst_covers.qml
"""
import hashlib, importlib.util, json, pathlib, re, shutil, struct, sys, zlib

sys.dont_write_bytecode = True
HERE = pathlib.Path(__file__).resolve().parent
SRC = HERE.parent.parent
spec = importlib.util.spec_from_file_location('apply_player_patches', SRC / 'tools/apply-player-patches.py')
ap = importlib.util.module_from_spec(spec)
spec.loader.exec_module(ap)

YEARS = '''.pragma library
// Test stand-in (prepare-covers.py) for the runtime's album year table (src/runtime, written on the player).
function year(title, id) { return "" }
'''

PROBE = '''.pragma library
// Test probe (prepare-covers.py): what the cover Images did.
var loads = 0, readies = 0, seen = ({})
function reset() { loads = 0; readies = 0; seen = ({}) }
function saw(status, url) {
    if (!url) return
    if (status === 2) { loads++; seen[url] = (seen[url] || 0) + 1 }      // Image.Loading
    if (status === 1) readies++                                         // Image.Ready
}
'''


def fixture(text, base='.'):
    """Sony's qrc: folders to framework/, Patchman's on-device paths to this fixture."""
    for old, new in (('"qrc:/framework/ContentsBrowseCommon.js"', '"ContentsBrowseCommon.js"'),
                     ('"qrc:/components"', f'"{base}"'), ('"qrc:/parts"', f'"{base}"'), ('"qrc:/framework"', f'"{base}"'),
                     ('"file:///system/vendor/sony-peq/ui/search/ListSearch.qml"', '""'),     # tst_screens covers it
                     ('"file:///system/vendor/sony-peq/ui/covers/CoverCache.qml"', '"../covers/CoverCache.qml"'),
                     ('"file:///data/sony-peq/runtime/cover-cache-off"', '"../runtime/cover-cache-off"'),
                     ('"file:///data/sony-peq/runtime/AlbumYearCache.js"', '"AlbumYearCache.js"')):
        text = text.replace(old, new)
    assert 'import "qrc:' not in text and 'file:///' not in text, 'unmapped path'
    return re.sub(r'"qrc:/[^"]*\.png"', '""', text)      # Sony's own pictures (not in the fixture; not covers)


def png(path, w, h):
    """A plain grey w x h PNG (no imaging library needed)."""
    row = b'\0' + b'\x80\x80\x80' * w
    chunk = lambda kind, data: struct.pack('>I', len(data)) + kind + data + struct.pack('>I', zlib.crc32(kind + data) & 0xffffffff)
    path.write_bytes(b'\x89PNG\r\n\x1a\n' + chunk(b'IHDR', struct.pack('>IIBBBBB', w, h, 8, 2, 0, 0, 0))
                     + chunk(b'IDAT', zlib.compress(row * h)) + chunk(b'IEND', b''))


def probed_cover(text):
    """CoverArt with the test picture and the probe (the patched status line keeps its code)."""
    text = text.replace('import QtQuick.Controls 1.2\n', 'import QtQuick.Controls 1.2\nimport "Probe.js" as Probe\n', 1)
    old = '"image://coverart/"'
    assert text.count(old) == 1
    text = text.replace(old, 'Qt.resolvedUrl("cover.png") + "?coverart/"')
    lines = text.splitlines(keepends=True)
    hook = [k for k, l in enumerate(lines) if l.lstrip().startswith('onStatusChanged: if (status === Image.Ready')]
    assert len(hook) == 1, 'patched CoverArt has no cover cache line'
    k = hook[0]
    lines[k] = lines[k].replace('onStatusChanged: if', 'onStatusChanged: { Probe.saw(status, String(source)); if').rstrip('\n') + ' }\n'
    return ''.join(lines)


def probed_triple(text):
    text = text.replace('import QtQuick.Controls 1.2\n', 'import QtQuick.Controls 1.2\nimport "Probe.js" as Probe\n', 1)
    old = '"image://coverart-triple/"'
    assert text.count(old) == 3
    text = text.replace(old, 'Qt.resolvedUrl("cover.png") + "?coverart-triple/"')
    for part in ('sub2', 'sub1', 'main'):
        old = 'onStatusChanged: base.pmPin(cover_image_%s)\n' % part
        assert text.count(old) == 1, 'patched CoverArtAll has no cover cache line'
        text = text.replace(old, 'onStatusChanged: { Probe.saw(cover_image_%s.status, String(cover_image_%s.source)); base.pmPin(cover_image_%s) }\n'
                            % (part, part, part))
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
    (out / 'runtime').mkdir()
    for f in (HERE / 'stubs').iterdir():
        shutil.copy(f, fw / f.name)
    # The patched screens (overlay.json entries, or the cover patches until packaging adds them).
    covers = {6265861: ('targets/nw-zx300/patches/5f9c05-covers.json', False, 'CoverArt.qml'),
              6185771: ('targets/nw-zx300/patches/5e632b-covers.json', True, 'CoverArtAll.qml')}
    screens = {6539201: 'AlbumList.qml', 6561520: 'FolderListView.qml'}
    for r in overlay['player']['resources']:
        if r['offset'] in covers:
            covers[r['offset']] = (r['patch'], r['compressed'], covers[r['offset']][2])
        if r['offset'] not in screens:
            continue
        text = ap.read(data, r['offset'], r['compressed'])
        if r['offset'] in v151:
            text = ap.edited(text, patch(v151[r['offset']]['patch']))
        (fw / screens[r['offset']]).write_text(fixture(ap.edited(text, patch(r['patch']))))
    for off, (p, compressed, name) in covers.items():
        text = ap.edited(ap.read(data, off, compressed), patch(p))
        (fw / name).write_text(fixture(probed_cover(text) if name == 'CoverArt.qml' else probed_triple(text)))
    ext = {e['output']: e for e in pj['external']}['Artists.qml']
    artists = ap.edited(ap.read(data, ext['resource_offset']), patch(ext['patch']))
    (fw / 'Artists.qml').write_text(fixture(ap.edited(artists, patch(overlay['members']['photo-view']['patch']))))
    ext = {e['output']: e for e in pj['external']}['ArtistAlbums.qml']
    albums = ap.edited(ap.read(data, ext['resource_offset']), patch(ext['patch']))
    (fw / 'ArtistAlbums.qml').write_text(fixture(ap.edited(albums, patch(overlay['members']['year-view']['patch']))))
    (fw / 'AlbumYearCache.js').write_text(YEARS)
    (fw / 'Probe.js').write_text(PROBE)
    png(fw / 'cover.png', 200, 200)
    (out / 'covers').mkdir()
    for f in (SRC / 'targets/nw-zx300/ui/covers').iterdir():
        if f.suffix in ('.qml', '.js'):
            (out / 'covers' / f.name).write_text(fixture(f.read_text()))
    shutil.copy(HERE / 'tst_covers.qml', out / 'tst_covers.qml')
    print(f'fixture written to {out}')


if __name__ == '__main__':
    main()
