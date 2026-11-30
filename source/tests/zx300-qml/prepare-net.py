"""build the tst_net.qml and tst_lyrics.qml fixture (network-player QML)"""
import pathlib, re, shutil, sys

sys.dont_write_bytecode = True
HERE = pathlib.Path(__file__).resolve().parent
UI = HERE.parent.parent / 'targets/nw-zx300/ui'


def fixture(text):
    # Sony's spectrum analyzer -> stand-in in stubs/
    for old, new in (('"qrc:/ic_list_full_end_mask_', '"../images/list_end_mask_'),   # Sony's edge glow images
                     ('"qrc:/components/ImePanelPopup.qml"', '"../framework/ImePanelPopup.qml"'),
                     ('"qrc:/components/SpectrumAnalyzer.qml"', '"../framework/SpectrumAnalyzer.qml"'),
                     ('"qrc:/components"', '"../framework"'), ('"qrc:/parts"', '"../framework"'),
                     ('"qrc:/framework"', '"../framework"'), ('import "qrc:/"', 'import "../framework"')):
        text = text.replace(old, new)
    assert '"qrc:/components' not in text and 'import "qrc:' not in text, 'unmapped import'
    return text


# Sony's types and the qrc folder of each
SONY_TYPES = {'SCmnLabel': ('qrc:/parts',), 'SCmnMarquee': ('qrc:/parts', 'qrc:/components')}


def check_imports(path):
    text = path.read_text()
    for name, folders in SONY_TYPES.items():
        if not re.search(r'\b' + name + r'\s*\{', text):
            continue
        for folder in folders:
            if 'import "' + folder + '"' not in text:
                sys.exit(f'{path.name} uses {name} but does not import "{folder}"')


def main():
    out = pathlib.Path(sys.argv[1])
    shutil.rmtree(out, ignore_errors=True)
    fw = out / 'framework'
    fw.mkdir(parents=True)
    for d in ('stubs', 'wifi-stubs'):
        for f in (HERE / d).iterdir():
            shutil.copy(f, fw / f.name)
    shutil.copy(HERE / 'StubImePopup.qml', fw / 'ImePanelPopup.qml')
    for sub in ('net', 'btrx', 'search', 'i18n', 'common'):   # tables import ../i18n/Tr.js
        (out / sub).mkdir()
        for f in (UI / sub).iterdir():
            if f.suffix in ('.qml', '.js'):
                if f.suffix == '.qml':
                    check_imports(f)
                (out / sub / f.name).write_text(fixture(f.read_text()))
    (out / 'net' / 'images').mkdir()
    for f in (UI / 'net' / 'images').iterdir():
        shutil.copy(f, out / 'net' / 'images' / f.name)
    # Top bar as the overlay makes it
    import importlib.util, json
    spec = importlib.util.spec_from_file_location('ap', HERE.parent.parent / 'tools/apply-player-patches.py')
    ap = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(ap)
    top = HERE.parent.parent / 'src/ui/topbar'
    patches = HERE.parent.parent / 'targets/nw-zx300/patches'
    (out / 'topbar').mkdir()
    for f in top.iterdir():
        text = f.read_text()
        if (patches / (f.stem + '.json')).exists() and f.suffix == '.qml':
            text = ap.edited(text, json.loads((patches / (f.stem + '.json')).read_text()))
        (out / 'topbar' / f.name).write_text(fixture(text) if f.suffix == '.qml' else text)
    for name in ('WifiGlyph.qml', 'BatteryIndicator.qml', 'ActivityMark.qml'):
        (out / 'topbar' / name).write_text(fixture((UI / 'topbar' / name).read_text()))
    (out / 'wifi').mkdir()
    shutil.copy(UI / 'wifi' / 'WifiState.qml', out / 'wifi' / 'WifiState.qml')
    shutil.copy(UI / 'wifi' / 'WifiText.js', out / 'wifi' / 'WifiText.js')   # WifiState's text
    shutil.copy(UI / 'wifi' / 'WifiFiveMark.qml', out / 'wifi' / 'WifiFiveMark.qml')   # WifiGlyph's "5"
    # Card emulator mark (reads pmnfc's state via ui/nfc/NfcState.qml)
    (out / 'nfc' / 'images').mkdir(parents=True)
    shutil.copy(UI / 'nfc' / 'NfcState.qml', out / 'nfc' / 'NfcState.qml')
    shutil.copy(UI / 'nfc' / 'images' / 'stat_card_emu.png', out / 'nfc' / 'images' / 'stat_card_emu.png')
    # Card emulator splash (NfcSplash.qml and its parts)
    for name in ('NfcText.js', 'NfcTypes.js'):
        shutil.copy(UI / 'nfc' / name, out / 'nfc' / name)
    for f in (UI / 'nfc' / 'images').iterdir():
        if f.is_file():
            shutil.copy(f, out / 'nfc' / 'images' / f.name)
    (out / 'nfc' / 'NfcSplash.qml').write_text(fixture((UI / 'nfc' / 'NfcSplash.qml').read_text())
        .replace('"qrc:/btn_navi_back_pressed.png"', '"images/stat_card_emu.png"')
        .replace('"file:///sys/class/leds/lcd-backlight/brightness"', 'Qt.resolvedUrl("../state/brightness")'))
    # Stand-in card emulator page (for NetHome's Options button)
    (out / 'nfcstub').mkdir()
    (out / 'nfcstub' / 'NfcHomePage.qml').write_text(
        'import QtQuick 2.3\n'
        'Item {\n'
        '    objectName: "patchmanNfcHomePage"\n'
        '    property var net: null\n'
        '    property var dialogs: null\n'
        '    property int optionsShown: 0\n'
        '    signal closed()\n'
        '    function shown() {}\n'
        '    function back() { return true }\n'
        '    function showOptions() { optionsShown++ }\n'
        '}\n')
    # Timed lyrics (ui/lyrics) for tst_lyrics.qml
    (out / 'lyrics').mkdir()
    for f in (UI / 'lyrics').iterdir():
        if f.suffix == '.qml':
            check_imports(f)
            (out / 'lyrics' / f.name).write_text(fixture(f.read_text()))
        elif f.is_file():
            shutil.copy(f, out / 'lyrics' / f.name)
    (out / 'state').mkdir()
    shutil.copy(HERE / 'tst_net.qml', out / 'tst_net.qml')
    shutil.copy(HERE / 'tst_lyrics.qml', out / 'tst_lyrics.qml')


if __name__ == '__main__':
    main()
