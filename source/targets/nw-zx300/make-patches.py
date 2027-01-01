"""regenerate the NW-ZX300 overlay patches from your own Walkman One player

    python3 source/targets/nw-zx300/make-patches.py HgrmMediaPlayerApp_n

HgrmMediaPlayerApp_n: Walkman One ZX300's /system/etc/.mod/HgrmMediaPlayerApp_n (see docs/ZX300-PORT.md)
Applies the v1.5.1 source patches plus the ZX300 string edits, writes line-edit JSON to patches/
"""
import difflib, hashlib, importlib.util, json, pathlib, re, sys

sys.dont_write_bytecode = True
HERE = pathlib.Path(__file__).resolve().parent          # source/targets/nw-zx300
SRC = HERE.parent.parent                                # source/
OUT = HERE / 'patches'
SHA = lambda s: hashlib.sha256(s.encode()).hexdigest()
spec = importlib.util.spec_from_file_location('apply_player_patches', SRC / 'tools/apply-player-patches.py')
ap = importlib.util.module_from_spec(spec)
spec.loader.exec_module(ap)

#########
# Hooks #
#########
SEARCH_URL = 'file:///system/vendor/sony-peq/ui/search/ListSearch.qml'
HOOK = 'Loader{anchors.fill:parent;source:"%s";onLoaded:item.attach(screen,listView,title_text)}\n' % SEARCH_URL
POWER_MENU_HOOK = ('Loader{\nanchors.fill:parent\nsource:"file:///system/vendor/sony-peq/ui/power/PowerMenu.qml"\n'
                   'onLoaded:item.dialog=Qt.binding(function(){return loader.item})\n}\n')
ALL_TRACKS_SHIM ='import "file:///system/vendor/sony-peq/ui/search" as Search\nSearch.AllTracks{}\n'
PM_TEXT = 'file:///system/vendor/sony-peq/ui/i18n/PatchmanText.js'


###########
# Helpers #
###########
def once(text, old, new):
    assert text.count(old) == 1, (old[:60], text.count(old))
    return text.replace(old, new)


def patch(before, after, desc):
    a = before.splitlines(keepends=True)
    b = after.splitlines(keepends=True)
    ops = difflib.SequenceMatcher(None, a, b, autojunk=False).get_opcodes()
    edits = [{'start': i1, 'delete': i2 - i1, 'insert': b[j1:j2]} for tag, i1, i2, j1, j2 in ops if tag != 'equal']
    return {'description': desc, 'before_sha256': SHA(before), 'after_sha256': SHA(after), 'edits': edits}


def write(name, before, after, desc):
    p = patch(before, after, desc)
    (OUT / name).write_text(json.dumps(p, indent=2, ensure_ascii=False))
    print(f'{name}: {len(p["edits"])} edits, after {p["after_sha256"][:12]}')


def drop_comment_lines(text):
    """drop whole-line comments and blank lines (code lines stay byte-identical)"""
    keep, block = [], False
    for line in text.splitlines(keepends=True):
        s = line.strip()
        if block:
            if '*/' in s:
                block = False
                assert s.endswith('*/'), line
            continue
        if s.startswith('/*'):
            if '*/' not in s:
                block = True
                continue
            assert s.endswith('*/'), line
            continue
        if s.startswith('//') or not s:
            continue
        keep.append(line)
    return ''.join(keep)


def drop_inline_comments(text):
    """drop_comment_lines plus comments after code (outside strings)"""
    out = []
    for line in drop_comment_lines(text).splitlines(keepends=True):
        body, nl = (line[:-1], '\n') if line.endswith('\n') else (line, '')
        res, i, quote = '', 0, None
        while i < len(body):
            c = body[i]
            if quote:
                res += c
                if c == '\\' and i + 1 < len(body):
                    res += body[i + 1]; i += 2; continue
                if c == quote: quote = None
            elif c in '"\'':
                quote = c; res += c
            elif body.startswith('//', i):
                break
            elif body.startswith('/*', i):
                end = body.find('*/', i + 2)
                assert end >= 0, line
                i = end + 2; continue
            else:
                res += c
            i += 1
        assert quote is None, line
        res = res.rstrip()
        if res.strip():
            out.append(res + nl)
    return ''.join(out)


def fit_settings_list(text):
    """settings list max height 612 -> 574 px (above the 72 px navigation bar)"""
    import re
    t, n = re.subn(r'(\b\w*[Ff]lickableAreaMaxHeight\s*:\s*)612\b', r'\g<1>574', text)
    assert n == 1, n
    return t


def with_line(text, line):
    """add line before the closing brace"""
    lines = text.splitlines(keepends=True)
    assert lines[-1].strip() == '}', lines[-1]
    return ''.join(lines[:-1]) + line + lines[-1]


def with_import(text, line):
    """add an import line after the last leading import"""
    lines = text.splitlines(keepends=True)
    last = max(i for i, l in enumerate(lines[:40]) if l.lstrip().startswith('import '))
    return ''.join(lines[:last + 1]) + line + ''.join(lines[last + 1:])


def translated(text, url, pairs):
    """import the ui/i18n table and wrap each text"""
    t = with_import(text, 'import "%s" as PmText\n' % url)
    for old, new in pairs:
        t = once(t, old, new)
    return t


def with_hook(text):
    lines = text.splitlines(keepends=True)
    assert lines[-1].strip() == '}', lines[-1]
    return ''.join(lines[:-1]) + HOOK + lines[-1]


def without_block(text, head, marker):
    """remove the handler starting at `head` through its matching brace"""
    lines = text.splitlines(keepends=True)
    first = [k for k, l in enumerate(lines) if l.strip() == head]
    assert len(first) == 1, (head, first)
    depth, opened = 0, False
    for end in range(first[0], len(lines)):
        depth += lines[end].count('{') - lines[end].count('}')
        opened = opened or '{' in lines[end]
        if opened and depth == 0:
            break
    assert opened and depth == 0 and marker in ''.join(lines[first[0]:end + 1]), head
    return ''.join(lines[:first[0]] + lines[end + 1:])


def one_cover(text):
    """album row asks for its cover once (All row id only, kind set before id)"""
    lines = text.splitlines(keepends=True)
    main = [k for k, l in enumerate(lines) if l.lstrip().startswith('main_contents_id_text = ')]
    kind = [k for k, l in enumerate(lines) if l.lstrip().startswith('is_coverart_visible = ')]
    assert len(main) == 1 and len(kind) == 1 and main[0] < kind[0] <= main[0] + 2, (main, kind)
    lines.insert(main[0], lines.pop(kind[0]))
    return once(''.join(lines), 'main_contents_id: contents.main_contents_id_text\n',
                'main_contents_id: contents.is_coverart_visible ? "" : contents.main_contents_id_text\n')


COVERS_HOOK = 'Loader{id:pmCovers;source:"file:///system/vendor/sony-peq/ui/covers/CoverCache.qml"}\n'


def with_covers(text):
    """load the cover cache as `pmCovers` (lives with the player, screens never unload)"""
    return with_line(text, COVERS_HOOK)

# Settings > Device information (0x65ba26)
INFO_UI = 'file:///system/vendor/sony-peq/ui/info/'
INFO_HEADER_HOOK = 'Loader{id:pmInfo;source:"%sInfoHeader.qml";onLoaded:item.attach(infoMain)}\n' % INFO_UI
INFO_CREDITS_HOOK = 'Loader{source:"%sInfoCredits.qml";onLoaded:item.attach(infoMain)}\n' % INFO_UI


def info_hooks(t):
    t = once(t, 'SettingItemInfo {\ntitle: qsTr("010009") + viewstyle.empty_string\ninfo: modelName\n',
             INFO_HEADER_HOOK + 'SettingItemInfo {\nvisible: !pmInfo.item\ntitle: qsTr("010009") + viewstyle.empty_string\ninfo: modelName\n')
    t = once(t, 'info: softwareVersion\ninfoLineTwo: copyright\n',
             'info: pmInfo.item ? pmInfo.item.firmware : softwareVersion\ninfoLineTwo: pmInfo.item ? "" : copyright\n')
    t = once(t, 'info: btAddress\nonEdgeReleased: infoMain.onReleased()\nonEdgeCanceled: infoMain.onReleased()\n'
                'onPressedYPosition: infoMain.pressedYPosition(posY)\nonMovedYPosition: infoMain.movingYPosition(posY)\n}\n}\n',
             'info: btAddress\nonEdgeReleased: infoMain.onReleased()\nonEdgeCanceled: infoMain.onReleased()\n'
             'onPressedYPosition: infoMain.pressedYPosition(posY)\nonMovedYPosition: infoMain.movingYPosition(posY)\n}\n'
             + INFO_CREDITS_HOOK + '}\n')
    return t


# Zhuyin keyboard and globe key in every text field (ui/search)
KEYBOARDS_UI = 'file:///system/vendor/sony-peq/ui/search/'
KEYBOARDS_ROW_DESC = (' r42: the Text Input row\'s description names the keyboards checked in Text Input '
                      '(ui/search/KeyboardNames.qml), Sony\'s own without Patchman\'s list; the row shows in every language '
                      '(Sony: only its Chinese ones), and where Sony has no Text Input screen it opens Patchman\'s page with the '
                      'same list, which Back closes; comments removed to fit the slot.')


def text_input_row(t):
    """Text Input row names the checked keyboards, opens our page without isAvailableIME"""
    t = drop_comment_lines(t)
    t = once(t, 'visible: isAvailableIME && isNotSettingForDac && is_not_setting_for_bt_receiver\n',
             'visible: isNotSettingForDac && is_not_setting_for_bt_receiver\n')
    t = once(t, 'description: selectedIMEName\n',
             'description: pmKbNames.item&&pmKbNames.item.names?pmKbNames.item.names:selectedIMEName\n')
    t = once(t, 'onClicked: imeSettingClicked()\n',
             'onClicked: if(isAvailableIME||!pmKbNames.item)imeSettingClicked();else pmKbNames.item.open()\n')
    return with_line(t, 'Loader{id:pmKbNames;source:"%sKeyboardNames.qml"}\n'
                        'function closePeqPanel(){return !!(pmKbNames.item&&pmKbNames.item.close())}\n' % KEYBOARDS_UI)


def keyboards(sony):
    # Sony's text popup (0x5f1db4) loads PopupKeyboards.qml
    before = sony(0x5f1db4)
    t = with_line(drop_comment_lines(before), 'Loader{source:"%sPopupKeyboards.qml"}\n' % KEYBOARDS_UI)
    write('5f1db4-text-popup.json', before, t,
          'NW-ZX300 r42: Sony\'s text popup loads ui/search/PopupKeyboards.qml: every text field opens with the keyboard '
          'used last among those checked in Text Input (Sony\'s, or Patchman\'s Zhuyin keyboard), with a globe key to the '
          'next one when two or more are checked; comments removed to fit the slot.')
    # Text Input (0x657078): checkboxes instead of Sony's radio list
    before = sony(0x657078, False)
    t = drop_comment_lines(before)
    t = once(t, '        visibleMusicLibraryTopicon: false\n', '')
    t = once(t, '        boundsBehavior: Flickable.StopAtBounds\n', '')
    t = with_line(t, 'Loader{source:"%sKeyboardChoices.qml";onLoaded:item.attach(base,keyboardSettingList)}\n' % KEYBOARDS_UI)
    assert len(t.encode()) <= 1196, len(t.encode())
    write('657078-text-input.json', before, t,
          'NW-ZX300 r42: Settings > Device Settings > Text Input lists Sony\'s keyboards and Zhuyin as checkboxes '
          '(ui/search/KeyboardChoices.qml): any number checked, never none; Sony\'s own choice stays one of Sony\'s '
          'keyboards checked; comments and two lines that change nothing removed to fit the slot.')


########
# Main #
########
def main():
    if len(sys.argv) != 2:
        raise SystemExit(__doc__)
    data = pathlib.Path(sys.argv[1]).read_bytes()
    spec_json = json.loads((SRC / 'patches/player.json').read_text())
    assert hashlib.sha256(data).hexdigest() == spec_json['input_sha256'], 'not the supported Walkman One player'
    res = {r['offset']: r for r in spec_json['resources']}
    sony = lambda off, compressed=True: ap.read(data, off, compressed)
    v151 = lambda off: ap.edited(sony(off, res[off]['compressed']), json.loads((SRC / res[off]['patch']).read_text()))
    OUT.mkdir(exist_ok=True)

    ##############
    # Status Bar #
    ##############
    # Status bar (0x5fefd6, on top of the v1.5.1 edit)
    before = v151(6287318)
    t = once(before, 'id: volumeBar\nobjectName: "removedVolumeBar"\nvisible: false\n', 'id: volumeBar\n')
    t = once(t, 'when: volumeDisplayType == "Numeric"\nPropertyChanges { target: volumeBar; visible: false }\n',
             'when: volumeDisplayType == "Numeric"\nPropertyChanges { target: volumeBar; visible: true }\n')
    # Badge moves to row 1 at 75% only while there is format text
    t = once(t, 'id: balanceIcon\nwidth: 114\n', 'id: balanceIcon\nx: soundQualityText.length ? 3 : 0\ny: soundQualityText.length ? -7 : 0\nscale: soundQualityText.length ? 0.75 : 1\ntransformOrigin: Item.TopLeft\nsmooth: true\nwidth: 114\n')
    t = once(t, 'anchors.leftMargin: outputType === "HeadPhone" ? 12 : 114\nanchors.verticalCenter: parent.verticalCenter\n',
             'anchors.leftMargin: outputType === "HeadPhone" ? 12 : 114\nanchors.verticalCenter: parent.verticalCenter\nanchors.verticalCenterOffset: visibleBalanceIcon ? 8 : 0\n')
    # Lite keeps Sony's own format text
    t = once(t, 'Rectangle{\nwidth: 480\nheight: 54\n', 'Rectangle{\nid: volumeRect\nreadonly property string qualityText: soundQualityText\nreadonly property bool qualityHiRes: isHighResolution\nwidth: 480\nheight: 54\n')
    t = once(t, 'x: soundQualityText.length ? 3 : 0\ny: soundQualityText.length ? -7 : 0\nscale: soundQualityText.length ? 0.75 : 1\n',
             'x: volumeRect.qualityText.length ? 3 : 0\ny: volumeRect.qualityText.length ? -7 : 0\nscale: volumeRect.qualityText.length ? 0.75 : 1\n')
    t = once(t, 'text: soundQualityText\ncolor: isHighResolution ? viewstyle.textcolor.Y1 : viewstyle.textcolor.L1\n',
             'text: volumeRect.qualityText\ncolor: volumeRect.qualityHiRes ? viewstyle.textcolor.Y1 : viewstyle.textcolor.L1\n')
    # Sony's BLUETOOTH / USB AUDIO label placed like the badge (row 1 at 75% with format text)
    t = once(t, 'id: outputTypeLabel\nwidth: 114\n', 'id: outputTypeLabel\nx: volumeRect.qualityText.length ? 3 : 0\ny: volumeRect.qualityText.length ? -7 : 0\nscale: volumeRect.qualityText.length ? 0.75 : 1\ntransformOrigin: Item.TopLeft\nsmooth: true\nwidth: 114\n')
    t = once(t, 'anchors.leftMargin: outputType === "HeadPhone" ? 12 : 114\nanchors.verticalCenter: parent.verticalCenter\nanchors.verticalCenterOffset: visibleBalanceIcon ? 8 : 0\n',
             'anchors.leftMargin: outputType === "HeadPhone" || outputTypeLabel.visible ? 12 : 114\nanchors.verticalCenter: parent.verticalCenter\nanchors.verticalCenterOffset: visibleBalanceIcon || outputTypeLabel.visible ? 8 : 0\n')
    # No DSEE logo in Lite
    write('5fefd6-status-bar.json', before, t,
          'NW-ZX300: restore Sony volume bar (Numeric mode); with the balanced jack and format text, BALANCED badge on row 1 at 75% and format text on row 2; without format text, the badge keeps Sony\'s position and size. r40: Sony\'s BLUETOOTH and USB AUDIO labels the same way.')

    #####################################
    # Navigation Bar and Player Screens #
    #####################################
    # Navigation bar (0x5ef44c) back to Sony's 72 px
    before = v151(6222924)
    t = once(before, 'id: navigationBar\ncolor: "black"\nwidth: parent.width\nheight: 40\n',
             'id: navigationBar\ncolor: "black"\nwidth: parent.width\nheight: 72\n')
    write('5ef44c-navigation-bar.json', before, t,
          'NW-ZX300 r39: Sony\'s navigation bar at Sony\'s own 72 px (v1.5.1 made it 40 px); Sony\'s screens size themselves to the space above it.')

    # Sound effect screens: mini player shows only buttons (dispMode 1)
    before = v151(6210665)
    t = once(before, 'property int dispMode: properties["dispMode"]\n',
             'property int dispMode: properties["dispMode"] === 0 && basicPlayerControls.pmEffect ? 1 : properties["dispMode"]\n')
    t = with_line(t, 'property bool pmEffect: false\n'
                     'Connections{target:screenController;ignoreUnknownSignals:true;'
                     'onScreenIDChanged:basicPlayerControls.pmEffect=/FromPlayer$/.test(String(screenController.screenID));'
                     'onUpdateScreen:basicPlayerControls.pmEffect=/FromPlayer$/.test(String(screenController.screenID))}\n')
    write('5ec469-mini-player.json', before, t,
          'NW-ZX300 r39: on Sony\'s sound effect screens the mini player shows only its buttons (Sony\'s dispMode 1), so their content fits above it with the 72 px navigation bar.')

    # Standard player screen (0x634b92): smaller cover above controls
    before = v151(6507410)
    t = once(before, 'property int coverArtDimension: 400\n',
             'property int coverArtDimension: Math.max(300, Math.min(400, musicPlayerDefault.height - coverArtTop - meta.height + 11))\n')
    write('634b92-player.json', before, t,
          'NW-ZX300 r41: Sony\'s standard player screen: the cover gives way to the time bar, title and artist (at most 400 px, 372 above the ZX300\'s playback controls and 72 px navigation bar), so the artist line no longer runs under the controls.')
    # Title at Sony's own size (34 px on a 47 px row) on every player screen
    before = v151(6493601)
    t = once(before, 'property int labelTitleHeight: base.compactMetadata ? 43 : 47\n', 'property int labelTitleHeight: 47\n')
    t = once(t, 'property int pixelSizeTitle: base.compactMetadata ? 30 : 34\n', 'property int pixelSizeTitle: 34\n')
    write('6315a1-player-title.json', before, t,
          'NW-ZX300 r41: the player screen\'s title at Sony\'s own size (34 px on a 47 px row, as on the digital level meter screen), also in v1.5.1\'s compact metadata.')

    ###########
    # USB DAC #
    ###########
    # USB DAC (0x679458): fit above the 72 px bar
    before = sony(6788184)
    t = drop_comment_lines(before)
    t = once(t, 'property int peakMeterAreaTopMargin: 12\n', 'property int peakMeterAreaTopMargin: 4\n')
    t = once(t, 'height: avls.height\n', 'height: avls.visible ? avls.height : 0\n')
    # llusbdac: Direct switch, format line and meter (UsbDacPage.qml)
    t = with_line(t, 'Loader{anchors.fill:parent;source:"file:///system/vendor/sony-peq/ui/usbdac/UsbDacPage.qml";'
                     'onLoaded:{item.page=dacScreenBase;item.titleItem=titleArea}}\n')
    # While llusbdac plays only we draw the meter (no flicker)
    t = once(t, '  function frameUpdate(arg_level_value, arg_peakhold)\n  {\n    peakMeter.frameUpdate(arg_level_value, arg_peakhold)\n  }\n',
             '  property bool pmMeter: false\n'
             '  function pmFrameUpdate(l,h){peakMeter.frameUpdate(l,h)}\n'
             '  function frameUpdate(arg_level_value, arg_peakhold)\n  {\n    if(!pmMeter)peakMeter.frameUpdate(arg_level_value, arg_peakhold)\n  }\n')
    write('679458-usb-dac.json', before, t,
          'NW-ZX300 r39: USB DAC screen fits above the 72 px navigation bar: the hidden AVLS mark takes no room and the level meter is 8 px higher; whole-line comments removed to fit the slot. r40: loads ui/usbdac/UsbDacPage.qml (llusbdac\'s Direct switch; Sony\'s format line and level meter while llusbdac plays). r41: while llusbdac plays, Sony\'s own meter updates are not drawn (pmMeter, pmFrameUpdate), so the meter does not flicker.')

    # Direct switch on sound settings pages (0x5fc962, UsbDacDirect.qml)
    before = sony(0x5fc962)
    t = drop_comment_lines(before)
    t = with_line(t, 'Loader{source:"file:///system/vendor/sony-peq/ui/usbdac/UsbDacDirect.qml";onLoaded:item.attach(base,directSound)}\n')
    write('5fc962-direct-switch.json', before, t,
          'NW-ZX300 r40: Sony\'s Direct switch on the sound settings pages shows on and cannot be changed while USB DAC mode plays through llusbdac (ui/usbdac/UsbDacDirect.qml); Sony\'s setting is untouched and shows again afterwards; comments removed to fit the slot.')

    # USB DAC Settings (0x67aa94): Direct Mode row (UsbDacSettingRow.qml)
    before = sony(0x67aa94, False)
    t = drop_comment_lines(before)
    t = once(t, '    Item {\n        id: dacConnectSettingItem\n', '    Column {\n        id: dacConnectSettingItem\n')
    t = once(t, '            onClicked: changeChargeMode()\n        }\n',
             '            onClicked: changeChargeMode()\n        }\n'
             '        Loader{source:"file:///system/vendor/sony-peq/ui/usbdac/UsbDacSettingRow.qml"}\n')
    assert len(t.encode()) <= 1110, len(t.encode())
    write('67aa94-usb-dac-settings.json', before, t,
          'NW-ZX300 r41: Settings > Function Settings > USB DAC Settings has Direct Mode (ui/usbdac/UsbDacSettingRow.qml, the USB DAC screen\'s Direct switch as a checkbox row with a description) under Sony\'s charge row; the rows stack in a Column; comments removed.')

    ##################
    # Settings Lists #
    ##################
    # Sony's lists 612 -> 574 px (above the 72 px bar)
    for off, name in [(0x65ad72, 'device-settings'), (0x66d09b, 'settings-list'),
                      (0x66db67, 'settings-list'), (0x66f4ba, 'settings-list'), (0x690cf7, 'settings-list')]:
        before = v151(off) if off in res else sony(off)
        t = fit_settings_list(before)
        desc = 'NW-ZX300 r40: the settings list fits above the 72 px navigation bar (at most 574 px, was 612).'
        if off == 0x65ad72:          # Text Input row also names the checked keyboards
            t, desc = text_input_row(t), desc + KEYBOARDS_ROW_DESC
        write('%x-%s.json' % (off, name), before, t, desc)
    keyboards(sony)                  # text popup keyboards and their Settings screen
    # Language Settings (0x658e32): 489 px list so Cancel / OK ends above the 72 px bar
    before = sony(0x658e32)
    write('658e32-language.json', before, once(before, '        height: 501\n', '        height: 489\n'),
          'NW-ZX300 r40: Language Settings fits above the 72 px navigation bar (its list 489 px, was 501, so Cancel and OK end above the bar).')

    ##################
    # Top Bar Glyphs #
    ##################
    # Play/pause glyph size (external top-bar file)
    before = (SRC / 'src/ui/topbar/PlaybackGlyph.qml').read_text()
    t = once(before, '    readonly property var metrics: Layout.playbackMetrics(nativeName)\n',
             '    readonly property var metrics: Layout.playbackMetrics(nativeName)\n'
             '    // NW-ZX300 port: play and pause keep Sony\'s own pixel size instead of 22 px.\n'
             '    readonly property bool nativeSize: nativeName === "stat_notify_audio_track_play.png" || nativeName === "stat_notify_audio_track_pause.png"\n')
    t = once(t, '        inkHeight: Math.min(22, 28 * inkRect.height / Math.max(1, inkRect.width))\n',
             '        inkHeight: playback.nativeSize ? inkRect.height : Math.min(22, 28 * inkRect.height / Math.max(1, inkRect.width))\n')
    write('PlaybackGlyph.json', before, t, 'NW-ZX300: draw the play/pause status glyphs at native size (pause 18 px instead of 22 px).')
    # Battery indicator is our own file (ui/topbar/BatteryIndicator.qml)

    #####################
    # Search and Covers #
    #####################
    # Search hooks (Album and Folder lists: comments removed, then a Loader line added)
    for off, name, what in ((6539201, '63c7c1-album-search.json', 'Album list'), (6561520, '641ef0-folder-search.json', 'Folder list (all eight levels)')):
        before = sony(off)
        album = off == 6539201      # album rows ask for their cover once
        t = with_hook(with_covers(drop_comment_lines(before)))      # both keep their covers
        write(name, before, one_cover(t) if album else t,
              f'NW-ZX300: {what} loads the search bar ({SEARCH_URL}); whole-line comments removed to fit the resource slot.'
              + (' r41: album rows ask for their cover once (CoverArtAll only on the All row).' if album else '')
              + ' r41: loads the cover cache (ui/covers/CoverCache.qml), so its covers are not read again at the next visit.')
    # All Songs (qrc:/framework/AllTrackView.qml, 91 bytes) imports the external AllTracks.qml
    before = sony(6571755, False)
    assert before.endswith('\nTrackView {\n  is_exist_initial_char: true\n}\n'), before
    write('6446eb-all-songs.json', before, ALL_TRACKS_SHIM,
          'NW-ZX300: All Songs is loaded from ui/search/AllTracks.qml (TrackView with the same setting, plus the search bar).')
    # Artist list: our external Artists.qml (photo view) gets the same Loader line
    ext = {e['output']: e for e in spec_json['external']}['Artists.qml']
    before = ap.edited(sony(ext['resource_offset']), json.loads((SRC / ext['patch']).read_text()))
    write('Artists-search.json', before, with_hook(with_covers(before)),       # with the cover cache
          'NW-ZX300: the Artist list (photo view) loads the search bar. r41: and the cover cache (ui/covers/CoverCache.qml).')
    # Our Artist > Albums (ArtistAlbums.qml) has Sony's album rows
    ext = {e['output']: e for e in spec_json['external']}['ArtistAlbums.qml']
    before = ap.edited(sony(ext['resource_offset']), json.loads((SRC / ext['patch']).read_text()))
    write('ArtistAlbums-covers.json', before, one_cover(with_covers(before)),
          'NW-ZX300 r41: Artist > Albums rows ask for their cover once (CoverArtAll only on the All row) and the screen loads the cover cache (ui/covers/CoverCache.qml).')

    # Keep list covers decoded between visits (ui/covers/CoverPins.js)
    before = sony(0x5f9c05, False)
    src = '    source:(base.height == 0 || contents_id == "") ? "" : "image://coverart/" + contents_id + "?" + base.height + "?" + base.update_db_counter\n'
    t = once(drop_comment_lines(before), src, src +
             '    onStatusChanged: if (status === Image.Ready && typeof pmCovers !== "undefined" && pmCovers.item) pmCovers.item.pin(coverImage)\n')
    write('5f9c05-covers.json', before, t,
          'NW-ZX300 r41: a list cover that is shown is handed to the screen\'s cover cache (pmCovers, ui/covers/CoverCache.qml) when the screen has one, so a later visit that shows it again gets it from Qt\'s cache instead of asking Sony\'s cover provider (which reads and decodes the music file\'s picture once it has left the provider\'s own 20 entries); whole-line comments removed to fit the slot.')
    before = sony(0x5e632b)
    t = drop_comment_lines(before)
    for part in ('sub2', 'sub1', 'main'):
        src = ('      source:(base.height == 0 || %s_contents_id == "") ? "" : "image://coverart-triple/" + %s_contents_id'
               ' + "?" + p.image_width + "?" + base.update_db_counter\n' % (part, part))
        t = once(t, src, src + '      onStatusChanged: base.pmPin(cover_image_%s)\n' % part)
    t = with_line(t, '  function pmPin(i) { if (i.status === Image.Ready && typeof pmCovers !== "undefined" && pmCovers.item) '
                     'pmCovers.item.pin(i) }\n')
    write('5e632b-covers.json', before, t,
          'NW-ZX300 r41: the All row\'s three covers are handed to the screen\'s cover cache (pmCovers, ui/covers/CoverCache.qml) once shown, like the other rows\' covers; whole-line comments removed.')

    # Sony's list base (0x5e9d71): one flick() at the start
    before = sony(0x5e9d71)
    t = without_block(drop_comment_lines(before), 'onContent_yChanged:', 'base.flick(0, flick_info.calc_velocity)')
    t = once(t, '  boundsBehavior: Flickable.StopAtBounds\n', '  boundsBehavior: Flickable.StopAtBounds\n  pixelAligned: true\n')
    t = with_line(t, '  property bool pm_reflick: false\n'
                     '  onFlickStarted: {\n'
                     '    if (pm_reflick || !base.flickingVertically) return\n'
                     '    var v = Math.min(Math.abs(base.verticalVelocity), base.maximumFlickVelocity)\n'
                     '    if (!(v >= 1)) return\n'
                     '    var T = base.stop_animation_duration > 100 ? base.stop_animation_duration : 2500\n'
                     '    pm_reflick = true\n'
                     '    base.flickDeceleration = 2000 * v / T\n'
                     '    base.flick(0, base.verticalVelocity > 0 ? -v : v)\n'
                     '    pm_reflick = false\n'
                     '  }\n')
    write('5e9d71-list-flick.json', before, t,
          'NW-ZX300 r41: Sony\'s list base glides on Flickable\'s own timeline (one flick() per flick with the deceleration that keeps Sony\'s distance, v0*T/4) instead of restarting flick() from JavaScript on every frame; lists with no stop duration of their own glide like the album list (2500 ms); content on whole pixels (pixelAligned); whole-line comments removed.')

    # Lite keeps Sony's Bluetooth receiver screen unchanged

    ############
    # Launcher #
    ############
    # Launcher starts the list search helper
    before = (SRC / 'src/runtime/player-launch.sh').read_text()
    listsearch = ('# NW-ZX300 port: list search through Sony\'s media store (one per boot).\n'
                  'if [ -x /system/vendor/patchman/listsearch ]; then\n    /system/vendor/patchman/listsearch </dev/null >/data/sony-peq/runtime/listsearch.log 2>&1 &\nfi\n')
    t = once(before, 'if [ -x /system/vendor/patchman/goto-target ]; then\n    /system/vendor/patchman/goto-target serve /db/MTPDB.dat /data/sony-peq/runtime </dev/null >/dev/null 2>&1 &\nfi\n',
             'if [ -x /system/vendor/patchman/goto-target ]; then\n    /system/vendor/patchman/goto-target serve /db/MTPDB.dat /data/sony-peq/runtime </dev/null >/dev/null 2>&1 &\nfi\n'
             + listsearch)
    # Export helper logs with our other diagnostics
    t = once(t, 'for file in battery-diagnostic.json ', 'for file in listsearch.log battery-diagnostic.json ')
    # Sony's own player when HOLD is on at start-up
    t = once(t, 'for node in /sys/class/android_usb/android0/state /sys/class/power_supply/usb/online /sys/class/power_supply/usb/present; do\n'
                '    [ -r "$node" ] || continue\n'
                '    case "$(cat "$node" 2>/dev/null)" in\n'
                '        CONFIGURED|CONNECTED|1) original usb "$@" ;;\n'
                '    esac\n'
                'done\n',
             '# NW-ZX300 port: Sony\'s own player when HOLD is on at start-up (wm_key: 0 = on).\n'
             'if [ "$(cat /sys/module/wm_key/parameters/hold_key_value 2>/dev/null)" = 0 ]; then\n'
             '    original hold "$@"\n'
             'fi\n')
    # Modified player only gets our hook (native/apphook.cpp)
    t = once(t, 'export LD_LIBRARY_PATH="/system/vendor/sony/lib:/system/lib:/usr/lib:/lib:$LD_LIBRARY_PATH"\n',
             'export LD_LIBRARY_PATH="/system/vendor/sony/lib:/system/lib:/usr/lib:/lib:$LD_LIBRARY_PATH"\n'
             '# NW-ZX300 port r28: the track hand-off and side-button hook (only the modified player gets it).\n'
             'if [ -r /system/vendor/patchman/libpm_apphook.so ]; then\n'
             '    export LD_PRELOAD="/system/vendor/patchman/libpm_apphook.so${LD_PRELOAD:+:$LD_PRELOAD}"\n'
             'fi\n'
             '# NW-ZX300 port r41: with /data/sony-peq/runtime/fixed-step-on, Qt advances animations by one 16 ms\n'
             '# step per frame instead of by the wall clock (modified player only; read at its start, so a reboot\n'
             '# applies a change). Opt-in until the on-device A/B (frame rate in flicks and fades, timers, screen off).\n'
             'if [ -e /data/sony-peq/runtime/fixed-step-on ]; then export QSG_FIXED_ANIMATION_STEP=1; fi\n')
    # llusbdac (setuid root): loads the USB DAC module once per boot with the saved route
    t = once(t, listsearch,
             listsearch +
             '# NW-ZX300 port r40: llusbdac, the low-latency USB DAC: loads its module once per boot (setuid root),\n'
             '# so Sony\'s USB DAC mode uses it. No interface; /data/sony-peq/runtime/llusbdac-off keeps Sony\'s own.\n'
             'if [ -x /system/vendor/patchman/llusbdac ]; then\n    /system/vendor/patchman/llusbdac </dev/null >/data/sony-peq/runtime/llusbdac.log 2>&1 &\nfi\n')
    t = once(t, 'for file in listsearch.log ', 'for file in listsearch.log llusbdac.log ')
    # Helper logs go to RAM (/tmp/patchman-log) unless debug is on
    t = once(t, '    if [ -r "/data/sony-peq/runtime/$file" ]; then\n',
             '    if [ "${PATCHMAN_DEBUG:-0}" = 1 ] && [ -r "/data/sony-peq/runtime/$file" ]; then\n')
    t = once(t, '# NW-ZX300 port: list search through Sony\'s media store (one per boot).\n',
             '# NW-ZX300 port r41: the helpers\' logs, in RAM unless debugging (log-policy.sh).\n'
             'PM_LOG=/tmp/patchman-log\n'
             'if [ "${PATCHMAN_DEBUG:-0}" = 1 ]; then\n'
             '    PM_LOG=/data/sony-peq/runtime\n'
             'else\n'
             '    (rm -f /data/sony-peq/runtime/btrx.log /data/sony-peq/runtime/listsearch.log /data/sony-peq/runtime/wifid.log /data/sony-peq/runtime/netplayd.log /data/sony-peq/runtime/llusbdac.log) 2>/dev/null\n'
             'fi\n'
             '(mkdir -p "$PM_LOG") 2>/dev/null\n'
             '# NW-ZX300 port: list search through Sony\'s media store (one per boot).\n')
    for name in ('listsearch', 'llusbdac'):
        t = once(t, f'/system/vendor/patchman/{name} </dev/null >/data/sony-peq/runtime/{name}.log 2>&1 &\n',
                 f'/system/vendor/patchman/{name} </dev/null >"$PM_LOG/{name}.log" 2>&1 &\n')
    # pmboost (setuid root, player's group only, drops root at once): CPU floor at max while touched
    t = once(t, '    /system/vendor/patchman/llusbdac </dev/null >"$PM_LOG/llusbdac.log" 2>&1 &\nfi\n',
             '    /system/vendor/patchman/llusbdac </dev/null >"$PM_LOG/llusbdac.log" 2>&1 &\nfi\n'
             '# NW-ZX300 port r42: pmboost, the CPU at its top speed while the screen is touched (setuid root,\n'
             '# leaves root at once; one per boot). /data/sony-peq/runtime/boost-off turns it off.\n'
             'if [ -x /system/vendor/patchman/pmboost ]; then\n    /system/vendor/patchman/pmboost </dev/null >"$PM_LOG/pmboost.log" 2>&1 &\nfi\n')
    t = once(t, 'for file in listsearch.log llusbdac.log ', 'for file in listsearch.log llusbdac.log pmboost.log ')
    t = once(t, '/data/sony-peq/runtime/llusbdac.log) 2>/dev/null', '/data/sony-peq/runtime/llusbdac.log /data/sony-peq/runtime/pmboost.log) 2>/dev/null')
    # pmkeep starts listsearch and pmboost, and starts one again when it dies
    for a, b in (('# NW-ZX300 port: list search through Sony', 'listsearch.log" 2>&1 &\nfi\n'),
                 ('# NW-ZX300 port r42: pmboost', 'pmboost.log" 2>&1 &\nfi\n')):
        i = t.index(a)
        t = t[:i] + t[t.index(b, i) + len(b):]
    t = once(t, '(mkdir -p "$PM_LOG") 2>/dev/null\n',
             '(mkdir -p "$PM_LOG") 2>/dev/null\n'
             '# NW-ZX300 port: list search and touch boost helpers (started again when one dies)\n'
             'if [ -x /system/vendor/patchman/pmkeep ]; then\n'
             '    for helper in listsearch pmboost; do (: > "$PM_LOG/$helper.log") 2>/dev/null; done\n'
             '    /system/vendor/patchman/pmkeep /system/vendor/patchman "$PM_LOG" listsearch pmboost </dev/null >/dev/null 2>&1 &\n'
             'fi\n')
    # The player's console log (qt.log) too
    t = once(t, 'for file in listsearch.log llusbdac.log pmboost.log ', 'for file in listsearch.log llusbdac.log pmboost.log qt.log qt.log.1 ')
    t = once(t, '/data/sony-peq/runtime/pmboost.log) 2>/dev/null', '/data/sony-peq/runtime/pmboost.log /data/sony-peq/runtime/qt.log /data/sony-peq/runtime/qt.log.1) 2>/dev/null')
    write('launcher-helpers.json', before, t, "NW-ZX300 Lite: start the list search helper (listsearch) with the modified player; export its log as sony_listsearch.log (r41: only with /contents/Patchman-debug or Nextman-debug; otherwise the logs are in RAM, /tmp/patchman-log, and nothing is exported); start Sony's own player when the HOLD switch is on at start-up instead of when USB is connected (r23); preload Patchman's hook into the modified player (r28; in Lite for the power menu's Restart); load llusbdac for Sony's USB DAC mode, its log exported as sony_llusbdac.log (r40); fixed 16 ms animation steps in the modified player (QSG_FIXED_ANIMATION_STEP=1) when /data/sony-peq/runtime/fixed-step-on exists (r41, opt-in until measured on the player); r42: pmboost, the CPU at its top speed while the screen is touched (setuid root, leaves root at once; /data/sony-peq/runtime/boost-off turns it off); pmkeep starts listsearch and pmboost, and starts one again when it dies; the player's own console log (libpm_apphook's qt.log), kept on the data partition while debugging, is exported as sony_qt.log and sony_qt.log.1, and removed with the others when not debugging.")

    # Release builds log nothing (/contents/Patchman-debug turns it on at next boot)
    before = (SRC / 'src/runtime/log-policy.sh').read_text()
    t = once(before, 'PATCHMAN_DEBUG=1\n# HeaderProbe1: use the existing capped stderr logger for this temporary test.\n'
                     '[ ! -f /contents/Patchman-debug ] || PATCHMAN_DEBUG=1\n',
             'PATCHMAN_DEBUG=0\n[ ! -f /contents/Patchman-debug ] || PATCHMAN_DEBUG=1\n[ ! -f /contents/Nextman-debug ] || PATCHMAN_DEBUG=1\n')
    write('log-policy.json', before, t, 'NW-ZX300 r41: the player\'s stderr capture is off by default (PATCHMAN_DEBUG=0); /contents/Patchman-debug or /contents/Nextman-debug turns it on at the next boot (and, through the launcher, the helpers\' logs on the data partition and their export).')

    ##############
    # Boot Guard #
    ##############
    # Guard pins the Cortex-A7 wrapper, shim and profile we ship
    before = (SRC / 'src/runtime/boot-guard.sh').read_text()
    members = json.loads((HERE / 'overlay.json').read_text())['members']
    pin = lambda pattern: re.search(pattern, before, re.M).group(1)
    old = {'wrapper': pin(r'^WRAPPER_SHA=([0-9a-f]{64})$'),
           'shim': pin(r'''^hash_is "\$ROOT/libsony_peq\.so" '([0-9a-f]{64})' \|\| rollback shim-checksum$'''),
           'profile': pin(r'''^hash_is "\$ROOT/sony-peq-profile" '([0-9a-f]{64})' \|\| rollback reader-checksum$''')}
    old_id = pin(r'^BUILD_ID=([0-9a-f]{64})$')
    new = {}
    for name, h in old.items():
        m = members.get(name, {})
        assert not m or m['input_sha256'] == h, f'overlay.json {name} does not start from the payload the guard pins'
        new[name] = hashlib.sha256((SRC / m['source']).read_bytes()).hexdigest() if 'source' in m else h
    build_id = old_id if new == old else SHA('Patchman NW-ZX300 PEQ backend\n' + ''.join(f'{k} {new[k]}\n' for k in old))
    t = once(before, f'WRAPPER_SHA={old["wrapper"]}\n', f'WRAPPER_SHA={new["wrapper"]}\n')
    t = once(t, f'BUILD_ID={old_id}\n', f'BUILD_ID={build_id}\n')
    t = once(t, f"""hash_is "$ROOT/libsony_peq.so" '{old["shim"]}'""", f"""hash_is "$ROOT/libsony_peq.so" '{new["shim"]}'""")
    t = once(t, f"""hash_is "$ROOT/sony-peq-profile" '{old["profile"]}'""", f"""hash_is "$ROOT/sony-peq-profile" '{new["profile"]}'""")
    # Guard also starts bin/kernel-tune.sh once /data is mounted
    t = once(t, 'album_mount_data >/dev/null 2>&1 || { restore_daemon recovery; mount -o remount,ro /system 2>/dev/null; exit 0; }\n',
             'album_mount_data >/dev/null 2>&1 || { restore_daemon recovery; mount -o remount,ro /system 2>/dev/null; exit 0; }\n'
             '# Nextman r44: kernel settings for the ZX300 (flash I/O), in the background.\n'
             '[ ! -x /system/vendor/patchman/kernel-tune.sh ] || /system/vendor/patchman/kernel-tune.sh </dev/null >/dev/null 2>&1 &\n')
    write('boot-guard.json', before, t, 'NW-ZX300 r41: the boot guard accepts the PEQ backend this package installs, the Cortex-A7 builds '
          'of the hagodaemon wrapper (WRAPPER_SHA), libsony_peq.so and sony-peq-profile (bin/upstream/), instead of rolling PEQ back '
          'on their v1.5.1 hashes; BUILD_ID is sha256 of "Patchman NW-ZX300 PEQ backend\\n" plus "wrapper|shim|profile <sha256>\\n" '
          'lines, so the first boot runs a new playback trial (no inherited confirmation for changed audio binaries). r44: it starts '
          '$PM/kernel-tune.sh (the ZX300 kernel settings) in the background once /data is mounted.')

    ############
    # Settings #
    ############
    # Settings (0x649c14): no Wi-Fi category or DSEE Ultimate row in Lite
    before = v151(6593556)
    t = once(before, 'SettingItemCategory{\nvisible:isNotSettingForDac\ntitle:qsTr("230000")',
             'SettingItemCategory{\nvisible:false\ntitle:qsTr("230000")')
    t = once(t, 'blueToothIconVisible:rootSetting.blueToothIconVisible && rootSetting.is_not_setting_for_bt_receiver\n',
             'blueToothIconVisible:false\n')
    # v1.5.1 Settings rows in Sony's language
    t = translated(t, PM_TEXT, [
        ('title:"Sorting Options"', 'title:PmText.t("Sorting Options")+viewstyle.empty_string'),
        ('description:"Album order inside an artist"', 'description:PmText.t("Album order inside an artist")+viewstyle.empty_string'),
        ('title:"Cassette Screen"', 'title:PmText.t("Cassette Screen")+viewstyle.empty_string'),
        ('description:rootSetting.modCassettePreferences?(rootSetting.modCassettePreferences.error.length?rootSetting.modCassettePreferences.error:"Show cassette while HOLD is on"):"Loading..."',
         'description:PmText.t(rootSetting.modCassettePreferences?(rootSetting.modCassettePreferences.error.length?rootSetting.modCassettePreferences.error:"Show cassette while HOLD is on"):"Loading...")+viewstyle.empty_string'),
        ('title:"Parametric EQ"', 'title:PmText.t("Parametric EQ")+viewstyle.empty_string'),
        ('description:"On / Off and .txt profiles"', 'description:PmText.t("On / Off and .txt profiles")+viewstyle.empty_string')])
    # While llusbdac plays, Direct Source row on and disabled
    t = once(t, 'checked:isSourceDirectOn\nenabled:!is_usb_audio_connect\ncheckboxHideWhenDisabled:true\n',
             'checked:isSourceDirectOn||pmLlOn\nenabled:!is_usb_audio_connect&&!pmLlOn\ncheckboxHideWhenDisabled:!pmLlOn\n')
    t = with_line(t, 'property bool pmLlOn:pmLl.item?pmLl.item.on:false\n'
                     'Loader{id:pmLl;source:"file:///system/vendor/sony-peq/ui/usbdac/UsbDacDirect.qml"}\n')
    t = fit_settings_list(t)       # the list fits above the 72 px navigation bar
    # Our pages open and close with Sony's Settings fade (PanelFade.qml)
    t = once(t, 'function closePeqPanel(){\n',
             'function pmOpen(l){if(pmFade.item)pmFade.item.open(l);else l.active=true}\n'
             'function pmClose(l){if(pmFade.item)pmFade.item.close(l);else l.active=false}\n'
             'function closePeqPanel(){\n')
    t = once(t, '!sortPanelLoader.item.saving)sortPanelLoader.active=false\n', '!sortPanelLoader.item.saving)pmClose(sortPanelLoader)\n')
    t = once(t, 'peqPanelLoader.active=false\nreturn true\n}\n', 'pmClose(peqPanelLoader)\nreturn true\n}\n')
    t = once(t, 'onClicked:sortPanelLoader.active = true\n', 'onClicked:pmOpen(sortPanelLoader)\n')
    t = once(t, 'onClicked:peqPanelLoader.active = true\n', 'onClicked:pmOpen(peqPanelLoader)\n')
    for close in ('peqPanelLoader.active = false', 'sortPanelLoader.active=false'):
        t = once(t, 'item.closed.connect(function(){%s})' % close, 'item.closed.connect(function(){pmClose(%s)})' % close.split('.')[0])
    t = with_line(t, 'Loader{id:pmFade;source:"file:///system/vendor/sony-peq/ui/settings/PanelFade.qml";onLoaded:item.attach(rootSetting,blindState,controller)}\n')
    write('649c14-settings.json', before, t,
          'NW-ZX300 Lite: Sony\'s Bluetooth category (Bluetooth and NFC) and quick Bluetooth button are hidden (Bluetooth and NFC are switched off by native/apphook.cpp); v1.5.1\'s rows follow Sony\'s language (ui/i18n, r36); Direct Source shows on and locked while USB DAC mode plays through llusbdac (ui/usbdac/UsbDacDirect.qml, r40). r41: the Sorting Options and Parametric EQ pages open and close with Sony\'s transition between its Settings screens (ui/settings/PanelFade.qml drives Sony\'s TransitFaderAnimation; Settings\' blind on Back).')

    ###########
    # Top Bar #
    ###########
    # Top bar cluster (src/ui/topbar/RightCluster.qml, v1.5.1's)
    before = (SRC / 'src/ui/topbar/RightCluster.qml').read_text()
    t = once(before, '            SpeakerGlyph { anchors.verticalCenter: parent.verticalCenter }\n',
             '            // NW-ZX300 port: at high gain (4.4 mm balanced), Sony\'s high-gain mark instead of the speaker, as in Sony\'s status bar.\n'
             '            SpeakerGlyph { anchors.verticalCenter: parent.verticalCenter; visible: !highGainMark.visible }\n'
             '            // r16: 25% larger and cropped to its ink (22x18 at x 4, y 3 of the 30x28 image).\n'
             '            Item {\n'
             '                id: highGainMark\n'
             '                objectName: "compactVolumeHighGain"\n'
             '                anchors.verticalCenter: parent.verticalCenter\n'
             '                visible: cluster.highGain && highGainImage.status === Image.Ready\n'
             '                width: visible ? 28 : 0\n'
             '                height: 23\n'
             '                clip: true\n'
             '                Image {\n'
             '                    id: highGainImage\n'
             '                    x: -5\n'
             '                    y: -4\n'
             '                    width: 38\n'
             '                    height: 35\n'
             '                    smooth: true\n'
             '                    source: cluster.highGain ? cluster.imagePath + "ic_volumebar_input_balance_high.png" : ""\n'
             '                }\n'
             '            }\n')
    # Compact cluster: 6 px between groups and wireless icons, 2 px either side of the volume
    t = once(t, '    spacing: 8\n    height: 28\n', '    spacing: 6\n    height: 28\n')
    t = once(t, '        height: cluster.height\n        spacing: 8\n', '        height: cluster.height\n        spacing: 6\n')
    t = once(t, '        width: Math.ceil(volumeContent.implicitWidth) + 12\n', '        width: Math.ceil(volumeContent.implicitWidth) + 4\n')
    # Sony's processing mark after the wireless icons (ActivityMark.qml)
    t = once(t, '                source: enabledIcon ? cluster.imagePath + "stat_sys_nfc.png" : ""\n            }\n        }\n    }\n',
             '                source: enabledIcon ? cluster.imagePath + "stat_sys_nfc.png" : ""\n            }\n        }\n    }\n'
             '    ActivityMark { statusModel: cluster.statusModel; imagePath: cluster.imagePath }\n')
    write('RightCluster.json', before, t, 'NW-ZX300: at high gain, the top bar shows Sony\'s high-gain volume mark (ic_volumebar_input_balance_high.png, 25% larger, cropped to its ink) instead of the speaker glyph, as Sony\'s status bar does; 6 px spacing and 2 px volume padding. r42: Sony\'s processing mark (ui/topbar/ActivityMark.qml) beside the other status icons while the library is updated.')
    # Sony's processing mark moves from its status row (0x5e7b36) to our cluster
    before = v151(6191926)
    t = once(before, '/^stat_sys_battery_[a-z0-9_]+\\.png$/.test(movedName))', '/^stat_sys_(battery_[a-z0-9_]+|processing_anim[0-9])\\.png$/.test(movedName))')
    write('5e7b36-status-row.json', before, t,
          'NW-ZX300 r42: Sony\'s processing mark (stat_sys_processing_anim1-8.png, the library being updated) is not drawn at the left of Sony\'s status row while the compact cluster is active: the cluster draws it beside the other status icons (ui/topbar/ActivityMark.qml).')

    ########
    # Home #
    ########
    # Library grid (0x5f7d91): Sony's tiles only in Lite
    before = v151(6258065)
    t = before
    # Page snap after a swipe: OutCubic, time scaled with distance left (snapTo, max 200 ms)
    t = once(t, 'base.page_movement_duration = Math.abs(diff) / 6\nsetPageIndex(pageIndex)\n', 'snapTo(pageIndex)\n')
    t = once(t, 'base.page_movement_duration = (base.width - Math.abs(diff)) / 6\n', '')
    # If a swipe starting mid-snap ends past the first or last page, then snap back
    t = once(t, 'if (pageIndex > 0) setPageIndex(pageIndex - 1)\n', 'snapTo(pageIndex > 0 ? pageIndex - 1 : pageIndex)\n')
    t = once(t, 'if (pageIndex < (pageCount - 1)) setPageIndex(pageIndex + 1)\n', 'snapTo(pageIndex < (pageCount - 1) ? pageIndex + 1 : pageIndex)\n')
    t = once(t, 'NumberAnimation { duration: base.page_movement_duration }\n',
             'NumberAnimation { duration: base.page_movement_duration; easing.type: Easing.OutCubic }\n')
    # stopSnap(): writing with the Behavior off stops its animation
    t = once(t, 'function setPageIndex(page) {\ncontentX = base.x + base.width * page\npageIndex = page\n}\n',
             'function setPageIndex(page) {\ncontentX = base.x + base.width * page\npageIndex = page\n}\n'
             'function stopSnap() {\nif (!pageAnim) return false\n'
             'pageAnimRunning.enabled = false; contentX = contentX; pageAnimRunning.enabled = true; pageAnim = false\nreturn true\n}\n'
             'function snapTo(page) {\nvar d = Math.abs(base.x + base.width * page - contentX)\n'
             'base.page_movement_duration = (page == pageIndex && d < base.width / 10) ? Math.min(140, d * 3) : Math.min(200, Math.max(Math.min(140, d * 1.5), d / 2))\n'
             'setPageIndex(page)\n}\n')
    # Press stops the snap
    t = once(t, 'onMovementStarted: {\n', 'onMovementStarted: {\nstopSnap()\n')
    t = once(t, 'property real pressedXPos: 0.0\n', 'property real pressedXPos: 0.0\nproperty bool resnap: false\n')
    t = once(t, 'index = checkIndex(mouseX, mouseY, 0)\n',
             'resnap = base.stopSnap()\nindex = resnap ? getIndexAt(mouseX, mouseY) : checkIndex(mouseX, mouseY, 0)\n')
    t = once(t, 'onPressAndHold: {\n', 'onPressAndHold: {\nif (resnap) { resnap = false; base.snapTo(pageIndex) }\n')
    t = once(t, 'onReleased: {\n', 'onReleased: {\nif (resnap) { resnap = false; base.snapTo(pageIndex) }\n')
    t = once(t, 'onCanceled: {\npressedId = -1\n}\n',
             'onCanceled: {\npressedId = -1\nif (resnap) { resnap = false; if (!base.moving) base.snapTo(pageIndex) }\n}\n')
    write('5f7d91-home-grid.json', before, t,
          'NW-ZX300 r41: the Home grid\'s page snap eases out (OutCubic) over a time scaled with the distance left (at most 200 ms, snap-backs short); a press stops a running snap where it is, so a second swipe does not jump back, and does not switch back a page; the snap resumes when the press ends without a drag.')

    # Screen swipe (FrameWork, 0x611889): OutCubic, 140-200 ms
    before = v151(6363273)
    t = once(before, 'id:scrollXAnim\ntarget:gridArea\neasing.type:Easing.OutCirc\n', 'id:scrollXAnim\ntarget:gridArea\neasing.type:Easing.OutCubic\n')
    t = once(t, 'id:scrollYAnim\ntarget:gridArea\neasing.type:Easing.OutCirc\n', 'id:scrollYAnim\ntarget:gridArea\neasing.type:Easing.OutCubic\n')
    t = once(t, 'var dur = Math.abs(gridArea.x - targetX)/ 3.1\n',
             'var d = Math.abs(gridArea.x - targetX); var dur = d < 2 ? 1 : Math.max(Math.min(140, d * 1.5), Math.min(200, d / 2.0))\n')
    t = once(t, 'var dur = Math.abs(gridArea.y - targetY)/ 3.9\n',
             'var d = Math.abs(gridArea.y - targetY); var dur = d < 2 ? 1 : Math.max(Math.min(140, d * 1.5), Math.min(200, d / 2.5))\n')
    # Power menu (ui/power/PowerMenu.qml) replaces the Power off? dialog
    t = once(t, 'Loader{\nanchors.fill:parent\nid:loader\nsource:"qrc:/framework/Dialog.qml"\nenabled:true\nvisible:true\n}\n',
             'Loader{\nanchors.fill:parent\nid:loader\nsource:"qrc:/framework/Dialog.qml"\nenabled:true\nvisible:true\n}\n' + POWER_MENU_HOOK)
    write('611889-swipe.json', before, t,
          'NW-ZX300 r41: Sony\'s screen swipes finish with OutCubic instead of OutCirc, over a time scaled with the distance left (140 ms floor above ~93 px, 200 ms at most); moves under 2 px still end at once. r42: Sony\'s main window loads the power menu (ui/power/PowerMenu.qml) over its dialog layer, so it works on every screen.')

    # No Bluetooth Receiver icon among Home's function icons in Lite
    before = sony(0x5fab69)
    t = once(drop_comment_lines(before), '            visible: is_available_bt_receiver\n', '            visible: false\n')
    write('5fab69-function-icons.json', before, t,
          'NW-ZX300 Lite: Home\'s function icons never show the Bluetooth Receiver icon (Lite has no Bluetooth).')

    ########
    # DSEE #
    ########
    # No DSEE HX page in Lite: its slot shows DC Phase Linearizer
    before = sony(0x678bb6)
    write('678bb6-dsee-slot.json', before,
          'import QtQuick 2.3\nimport "qrc:/sid_0511_dc_phase_linearizer"\n'
          '// Nextman Lite: DSEE HX\'s slot shows DC Phase Linearizer (its view model: Lite\'s screen table).\n'
          'DcPhaseLinearizer {}\n',
          'NW-ZX300 Lite: DSEE HX\'s page is Sony\'s DC Phase Linearizer page, for the slots Lite\'s screen table gives DC Phase Linearizer\'s view model.')
    # Sound page dots (0x5fdecc): four instead of five in Lite
    before = sony(0x5fdecc, False)
    # Dot i is Sony's page i, or i + 1 after DC Phase's slot (five dots)
    t = once(drop_comment_lines(before), '        return (index === properties["now_index"])\n',
             '        return (index+(index>1&&properties["mark_count"]===5) === properties["now_index"])\n')
    t = once(t, '            model: properties["mark_count"]\n', '            model: properties["mark_count"]-(properties["mark_count"]===5)\n')
    write('5fdecc-page-dots.json', before, t,
          'NW-ZX300 Lite: the sound pages\' five page dots are four (no dot for DC Phase Linearizer\'s own slot, which Lite\'s screen table no longer reaches).')

    # No DSEE in Lite: Sound Settings (0x66ee00) hides Sony's DSEE HX row
    before = sony(6745600)
    t = once(before, '              id: dseeHx\n              visible: !has_feature_dsee_ai\n',
             '              id: dseeHx\n              visible: false\n')
    write('66ee00-sound-settings.json', before, t,
          'NW-ZX300 Lite: Sound Settings hides Sony\'s DSEE HX row (DSEE HX never runs in Lite: native/dseeoff.cpp).')
    # Source Direct / ClearAudio+ message (0x670eb3, SrcDirectOrClearAudioDialog) centred
    before = sony(0x670eb3)
    write('670eb3-src-direct-dialog.json', before, once(before, 'horizontalAlignment: Text.AlignLeft\n', 'horizontalAlignment: Text.AlignHCenter\n'),
          'NW-ZX300 r40: the Source Direct / ClearAudio+ message on the sound settings pages is centred.')

    ###############
    # Translation #
    ###############
    # Patchman v1.5.1 text in Sony's language (ui/i18n/PatchmanText.js)
    for off, name, what, old, new in (
            (0x60db93, '60db93-i18n.json', 'menu item Audio Path',
             'menu_text:kind === 1 ? "Audio Path" : row.label', 'menu_text:kind === 1 ? PathLabels.tr("Audio Path") : row.label'),
            (0x60eaae, '60eaae-i18n.json', 'menu items Go to and Audio Path',
             'list_data: go ? "Go to" : nav ? "Audio Path" : label', 'list_data: go ? PathLabels.tr("Go to") : nav ? PathLabels.tr("Audio Path") : label')):
        before = v151(off)
        assert 'AudioPathLabels.js" as PathLabels' in before, hex(off)
        write(name, before, once(before, old, new), f'NW-ZX300: v1.5.1\'s {what} in Sony\'s language (AudioPathLabels.js tr(), ui/i18n, r36).')
    for off, name, what, pairs in (
            (0x631b5e, '631b5e-i18n.json', 'Audio Path title',
             [('text: "Audio Path" + viewstyle.empty_string', 'text: PmText.t("Audio Path") + viewstyle.empty_string')]),
            (0x83c118, '83c118-i18n.json', 'Audio Path screen title',
             [('property string screen_title: "Audio Path"', 'property string screen_title: PmText.t("Audio Path") + viewstyle.empty_string')]),
            (0x647534, '647534-i18n.json', 'cassette Remaining label',
             [('text:"Remaining · " + screen.modRemaining', 'text:PmText.t("Remaining · ") + viewstyle.empty_string + screen.modRemaining')]),
            (0x65ba26, '65ba26-i18n.json', 'Unit Information row Installed patch',
             [('title: "Installed patch"', 'title: PmText.t("Installed patch") + viewstyle.empty_string')])):
        before = v151(off)
        tight = off == 0x631b5e     # comments go to make room
        t = translated(drop_inline_comments(before) if tight else before, PM_TEXT, pairs)
        fit = off == 0x65ba26       # its list fits above the 72 px navigation bar
        if fit: t = fit_settings_list(t)
        if off == 0x65ba26: t = info_hooks(t)     # Device information
        write(name, before, t,
              f'NW-ZX300: v1.5.1\'s {what} in Sony\'s language (ui/i18n/PatchmanText.js, r36)'
              + ('; comments removed to fit the slot.' if tight else '.')
              + (' r40: the list fits above the 72 px navigation bar (at most 574 px, was 612).' if fit else '')
              + (' r41: the header (ui/info/InfoHeader.qml) in place of the Model row, the System software row without Sony\'s version and copyright, and the credits (ui/info/InfoCredits.qml) at the end.' if off == 0x65ba26 else ''))
    # Its own screens (payload files in sony-peq/ui, next to ui/i18n)
    local = 'i18n/PatchmanText.js'
    before = (SRC / 'src/ui/AudioPathLabels.js').read_text(encoding='utf-8')
    t = once(before, '.pragma library\n', '.pragma library\n.import "%s" as PmText\n' % local)
    t = once(t, 'kind(value,translated)===1 ? "Audio Path" :', 'kind(value,translated)===1 ? PmText.t("Audio Path") :')
    t += '// NW-ZX300 port (r36): Patchman text in Sony\'s language for the QML that imports this file.\nfunction tr(text) {\n    return PmText.t(text)\n}\n'
    write('AudioPathLabels-i18n.json', before, t, 'NW-ZX300: AudioPathLabels.js names the Audio Path menu item in Sony\'s language and gives its importers tr() (ui/i18n/PatchmanText.js, r36).')
    # Each binding also reads pmLang to follow Sony's translation
    LANG = '    readonly property string pmLang: typeof viewstyle !== "undefined" && viewstyle ? viewstyle.empty_string : ""\n'
    for src, name, pairs in (
            ('src/ui/PeqPanel.qml', 'PeqPanel-i18n.json', [
                ('    id: panel\n', '    id: panel\n' + LANG),
                ('text: "Parametric EQ"', 'text: PmText.t("Parametric EQ") + pmLang'),
                ('text: "Back"', 'text: PmText.t("Back") + pmLang'),
                ('text: panel.eqEnabled ? "PEQ On" : "PEQ Off"', 'text: (panel.eqEnabled ? PmText.t("PEQ On") : PmText.t("PEQ Off")) + pmLang'),
                ('text: panel.selected.length ? panel.selected : "No profile selected"', 'text: (panel.selected.length ? panel.selected : PmText.t("No profile selected")) + pmLang'),
                ('text: "Load profile (.txt)"', 'text: PmText.t("Load profile (.txt)") + pmLang'),
                ('text: "Refresh"', 'text: PmText.t("Refresh") + pmLang'),
                ('text: "No .txt profiles in PEQ"', 'text: PmText.t("No .txt profiles in PEQ") + pmLang'),
                ('text: panel.message.length ? panel.message : "Tap a profile to load and enable it."',
                 'text: (panel.message.length ? PmText.t(panel.message) : PmText.t("Tap a profile to load and enable it.")) + pmLang')]),
            ('src/ui/SortingOptions.qml', 'SortingOptions-i18n.json', [
                ('    id: panel\n', '    id: panel\n' + LANG),
                ('text: "Sorting Options"', 'text: PmText.t("Sorting Options") + pmLang'),
                ('text: "Albums inside an artist"', 'text: PmText.t("Albums inside an artist") + pmLang'),
                ('                    text: modelData\n', '                    text: PmText.t(modelData) + pmLang\n'),
                ('text: panel.message.length ? panel.message : "Albums without a year stay at the end of year order."',
                 'text: (panel.message.length ? PmText.t(panel.message) : PmText.t("Albums without a year stay at the end of year order.")) + pmLang'),
                ('text: "Back"', 'text: PmText.t("Back") + pmLang')]),
            ('src/ui/AudioPath.qml', 'AudioPath-i18n.json', [
                ('    id: panel\n', '    id: panel\n' + LANG),
                ('liveTitle || "No track information"', '(liveTitle || PmText.t("No track information")) + pmLang'),
                ('text: "Audio Path"', 'text: PmText.t("Audio Path") + pmLang'),
                ('text: modelData.label;', 'text: PmText.t(modelData.label) + pmLang;'),
                ('text: modelData.value;', 'text: PmText.value(modelData.value) + pmLang;'),
                ('text: "Format text is reported by Sony. Output stream format is not verified. PEQ status shows configuration, not proof of live processing."',
                 'text: PmText.t("Format text is reported by Sony. Output stream format is not verified. PEQ status shows configuration, not proof of live processing.") + pmLang')]),
            ('src/ui/GoToNavigator_v11.qml', 'GoToNavigator-i18n.json', [
                ('    id:nav\n', '    id:nav\n' + LANG),
                ('Text {text:"Go to";', 'Text {text:PmText.t("Go to")+nav.pmLang;'),
                ('text:modelData;color:"white";font.family:nav.fontFamily;font.pixelSize:23', 'text:PmText.t(modelData)+nav.pmLang;color:"white";font.family:nav.fontFamily;font.pixelSize:23'),
                ('text:nav.message || "Opening library...";', 'text:PmText.t(nav.message || "Opening library...")+nav.pmLang;'),
                ('text:"Cancel";', 'text:PmText.t("Cancel")+nav.pmLang;')])):
        before = (SRC / src).read_text(encoding='utf-8')
        write(name, before, translated(before, local, pairs), f'NW-ZX300: {src.split("/")[-1]} in Sony\'s language, following a change of language (ui/i18n/PatchmanText.js, r36, r37).')


if __name__ == '__main__':
    main()
